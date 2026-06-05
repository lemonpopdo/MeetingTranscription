import Foundation
import UIKit
import SwiftData

// MARK: - Export Types

/// 导出格式
enum ExportFormat: String, CaseIterable {
    case pdf
    case docx
    case markdown
    case plainText

    /// 文件扩展名
    var fileExtension: String {
        switch self {
        case .pdf: return "pdf"
        case .docx: return "docx"
        case .markdown: return "md"
        case .plainText: return "txt"
        }
    }

    /// 显示名称
    var displayName: String {
        switch self {
        case .pdf: return "PDF"
        case .docx: return "Word (.docx)"
        case .markdown: return "Markdown (.md)"
        case .plainText: return "纯文本 (.txt)"
        }
    }
}

/// 导出内容范围
enum ExportScope: String, CaseIterable {
    case summaryOnly       // 仅总结
    case transcriptOnly    // 仅转录
    case fullReport        // 完整报告

    /// 显示名称
    var displayName: String {
        switch self {
        case .summaryOnly: return "仅总结"
        case .transcriptOnly: return "仅转录"
        case .fullReport: return "完整报告"
        }
    }
}

/// 导出元数据
struct ExportMetadata {
    let title: String
    let recordingDate: Date
    let duration: TimeInterval
    let exportDate: Date
}


// MARK: - ExportServiceProtocol

/// 导出服务协议
/// 负责将转录文本和会议总结导出为多种文件格式并支持系统分享
protocol ExportServiceProtocol {
    /// 生成导出文件
    /// - Parameters:
    ///   - sessionId: 录音会话 ID
    ///   - format: 导出格式
    ///   - scope: 导出内容范围
    /// - Returns: 生成的文件 URL
    func export(
        sessionId: UUID,
        format: ExportFormat,
        scope: ExportScope
    ) async throws -> URL

    /// 通过系统分享面板分享文件
    /// - Parameters:
    ///   - fileURL: 要分享的文件 URL
    ///   - viewController: 呈现分享面板的视图控制器
    func share(fileURL: URL, from viewController: UIViewController)
}

// MARK: - ExportService

/// 导出服务实现
/// 支持 PDF、DocX、Markdown、纯文本四种格式的文件导出和系统分享
final class ExportService: ExportServiceProtocol {

    // MARK: - Dependencies

    /// SwiftData ModelContainer
    private let modelContainer: ModelContainer

    // MARK: - Initialization

    /// 初始化导出服务
    /// - Parameter modelContainer: SwiftData ModelContainer
    init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
    }

    // MARK: - ExportServiceProtocol

    func export(
        sessionId: UUID,
        format: ExportFormat,
        scope: ExportScope
    ) async throws -> URL {
        // 1. 从 SwiftData 获取会话数据
        let (metadata, content) = try await fetchExportData(sessionId: sessionId, scope: scope)

        // 2. 根据格式生成文件
        let fileURL: URL
        switch format {
        case .pdf:
            fileURL = try generatePDF(metadata: metadata, content: content)
        case .docx:
            fileURL = try generateDocX(metadata: metadata, content: content)
        case .markdown:
            fileURL = try generateMarkdown(metadata: metadata, content: content)
        case .plainText:
            fileURL = try generatePlainText(metadata: metadata, content: content)
        }

        return fileURL
    }

    func share(fileURL: URL, from viewController: UIViewController) {
        let activityViewController = UIActivityViewController(
            activityItems: [fileURL],
            applicationActivities: nil
        )

        // iPad 需要设置 popoverPresentationController
        if let popover = activityViewController.popoverPresentationController {
            popover.sourceView = viewController.view
            popover.sourceRect = CGRect(
                x: viewController.view.bounds.midX,
                y: viewController.view.bounds.midY,
                width: 0,
                height: 0
            )
        }

        viewController.present(activityViewController, animated: true)
    }
}


// MARK: - Data Fetching

extension ExportService {

    /// 导出内容结构
    struct ExportContent {
        let transcriptSegments: [ExportSegment]?
        let transcriptFullText: String?
        let summary: SummaryContent?
    }

    /// 总结内容
    struct SummaryContent {
        let overview: String
        let keyPoints: [String]
        let actionItems: [ActionItemContent]
        let conclusions: [String]
    }

    /// 行动项内容
    struct ActionItemContent {
        let description: String
        let assignee: String?
        let deadline: String?
    }

    /// 转录片段数据（用于导出，避免直接依赖 SwiftData 对象）
    struct ExportSegment {
        let text: String
        let startTime: TimeInterval
        let endTime: TimeInterval
        let speakerLabel: String
        let orderIndex: Int
    }

    /// 从 SwiftData 获取导出所需数据
    /// - Parameters:
    ///   - sessionId: 录音会话 ID
    ///   - scope: 导出范围
    /// - Returns: 元数据和内容的元组
    private func fetchExportData(
        sessionId: UUID,
        scope: ExportScope
    ) async throws -> (ExportMetadata, ExportContent) {
        let context = ModelContext(modelContainer)

        let fetchDescriptor = FetchDescriptor<RecordingSession>(
            predicate: #Predicate { $0.id == sessionId }
        )

        guard let session = try context.fetch(fetchDescriptor).first else {
            throw AppError.exportFailed(reason: "未找到指定的录音会话")
        }

        // 构建元数据
        let metadata = ExportMetadata(
            title: session.title,
            recordingDate: session.createdAt,
            duration: session.duration,
            exportDate: Date()
        )

        // 根据 scope 获取内容
        var transcriptSegments: [ExportSegment]?
        var transcriptFullText: String?
        var summaryContent: SummaryContent?

        if scope == .transcriptOnly || scope == .fullReport {
            if let transcript = session.transcript {
                transcriptFullText = transcript.fullText
                transcriptSegments = transcript.segments
                    .sorted { $0.orderIndex < $1.orderIndex }
                    .map { segment in
                        ExportSegment(
                            text: segment.text,
                            startTime: segment.startTime,
                            endTime: segment.endTime,
                            speakerLabel: segment.speakerLabel,
                            orderIndex: segment.orderIndex
                        )
                    }
            }
        }

        if scope == .summaryOnly || scope == .fullReport {
            if let summary = session.summary {
                let actionItems: [ActionItemContent] = summary.actionItems.map {
                    ActionItemContent(
                        description: $0.description,
                        assignee: $0.assignee,
                        deadline: $0.deadline
                    )
                }
                summaryContent = SummaryContent(
                    overview: summary.overview,
                    keyPoints: summary.keyPoints,
                    actionItems: actionItems,
                    conclusions: summary.conclusions
                )
            }
        }

        let content = ExportContent(
            transcriptSegments: transcriptSegments,
            transcriptFullText: transcriptFullText,
            summary: summaryContent
        )

        return (metadata, content)
    }
}


// MARK: - Formatting Helpers

extension ExportService {

    /// 格式化时长为 HH:MM:SS
    private func formatDuration(_ duration: TimeInterval) -> String {
        let hours = Int(duration) / 3600
        let minutes = (Int(duration) % 3600) / 60
        let seconds = Int(duration) % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
        } else {
            return String(format: "%02d:%02d", minutes, seconds)
        }
    }

    /// 格式化日期
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter.string(from: date)
    }

    /// 格式化时间戳为 MM:SS
    private func formatTimestamp(_ time: TimeInterval) -> String {
        let minutes = Int(time) / 60
        let seconds = Int(time) % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    /// 生成临时文件 URL
    private func tempFileURL(title: String, extension ext: String) -> URL {
        let sanitizedTitle = title
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .prefix(50)
        let fileName = "\(sanitizedTitle)_\(Int(Date().timeIntervalSince1970)).\(ext)"
        return FileManager.default.temporaryDirectory.appendingPathComponent(String(fileName))
    }
}


// MARK: - PDF Export

extension ExportService {

    /// 生成 PDF 文件
    /// 使用 UIGraphicsPDFRenderer 生成格式化 PDF（标题、段落分隔、说话人标注）
    private func generatePDF(metadata: ExportMetadata, content: ExportContent) throws -> URL {
        let fileURL = tempFileURL(title: metadata.title, extension: "pdf")

        let pageWidth: CGFloat = 612  // US Letter width in points
        let pageHeight: CGFloat = 792 // US Letter height in points
        let margin: CGFloat = 50
        let contentWidth = pageWidth - margin * 2

        let pageRect = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)

        let data = renderer.pdfData { context in
            var currentY: CGFloat = 0

            // 标题字体和样式
            let titleFont = UIFont.boldSystemFont(ofSize: 22)
            let headingFont = UIFont.boldSystemFont(ofSize: 16)
            let speakerFont = UIFont.boldSystemFont(ofSize: 12)
            let bodyFont = UIFont.systemFont(ofSize: 12)
            let metadataFont = UIFont.systemFont(ofSize: 10)

            let titleAttributes: [NSAttributedString.Key: Any] = [
                .font: titleFont,
                .foregroundColor: UIColor.black
            ]
            let headingAttributes: [NSAttributedString.Key: Any] = [
                .font: headingFont,
                .foregroundColor: UIColor.darkGray
            ]
            let speakerAttributes: [NSAttributedString.Key: Any] = [
                .font: speakerFont,
                .foregroundColor: UIColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1.0)
            ]
            let bodyAttributes: [NSAttributedString.Key: Any] = [
                .font: bodyFont,
                .foregroundColor: UIColor.black
            ]
            let metadataAttributes: [NSAttributedString.Key: Any] = [
                .font: metadataFont,
                .foregroundColor: UIColor.gray
            ]

            /// 开始新页面
            func beginNewPage() {
                context.beginPage()
                currentY = margin
            }

            /// 检查是否需要换页
            func checkPageBreak(neededHeight: CGFloat) {
                if currentY + neededHeight > pageHeight - margin {
                    beginNewPage()
                }
            }

            /// 绘制文本并返回使用的高度
            @discardableResult
            func drawText(_ text: String, attributes: [NSAttributedString.Key: Any], maxWidth: CGFloat) -> CGFloat {
                let attributedString = NSAttributedString(string: text, attributes: attributes)
                let boundingRect = attributedString.boundingRect(
                    with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
                let height = ceil(boundingRect.height)
                checkPageBreak(neededHeight: height)
                attributedString.draw(in: CGRect(x: margin, y: currentY, width: maxWidth, height: height))
                currentY += height
                return height
            }

            // 开始第一页
            beginNewPage()

            // 绘制标题
            drawText(metadata.title, attributes: titleAttributes, maxWidth: contentWidth)
            currentY += 10

            // 绘制元数据
            let metadataText = "录音日期: \(formatDate(metadata.recordingDate))  |  时长: \(formatDuration(metadata.duration))  |  导出时间: \(formatDate(metadata.exportDate))"
            drawText(metadataText, attributes: metadataAttributes, maxWidth: contentWidth)
            currentY += 20

            // 绘制分隔线
            func drawSeparator() {
                checkPageBreak(neededHeight: 10)
                let path = UIBezierPath()
                path.move(to: CGPoint(x: margin, y: currentY))
                path.addLine(to: CGPoint(x: pageWidth - margin, y: currentY))
                UIColor.lightGray.setStroke()
                path.lineWidth = 0.5
                path.stroke()
                currentY += 15
            }

            drawSeparator()

            // 绘制总结部分
            if let summary = content.summary {
                drawText("会议总结", attributes: headingAttributes, maxWidth: contentWidth)
                currentY += 10

                // 概述
                drawText("概述", attributes: speakerAttributes, maxWidth: contentWidth)
                currentY += 5
                drawText(summary.overview, attributes: bodyAttributes, maxWidth: contentWidth)
                currentY += 15

                // 关键要点
                if !summary.keyPoints.isEmpty {
                    drawText("关键要点", attributes: speakerAttributes, maxWidth: contentWidth)
                    currentY += 5
                    for point in summary.keyPoints {
                        drawText("• \(point)", attributes: bodyAttributes, maxWidth: contentWidth - 10)
                        currentY += 3
                    }
                    currentY += 10
                }

                // 行动项
                if !summary.actionItems.isEmpty {
                    drawText("行动项", attributes: speakerAttributes, maxWidth: contentWidth)
                    currentY += 5
                    for item in summary.actionItems {
                        var itemText = "• \(item.description)"
                        if let assignee = item.assignee, !assignee.isEmpty {
                            itemText += " [负责人: \(assignee)]"
                        }
                        if let deadline = item.deadline, !deadline.isEmpty {
                            itemText += " [截止: \(deadline)]"
                        }
                        drawText(itemText, attributes: bodyAttributes, maxWidth: contentWidth - 10)
                        currentY += 3
                    }
                    currentY += 10
                }

                // 结论
                if !summary.conclusions.isEmpty {
                    drawText("结论", attributes: speakerAttributes, maxWidth: contentWidth)
                    currentY += 5
                    for conclusion in summary.conclusions {
                        drawText("• \(conclusion)", attributes: bodyAttributes, maxWidth: contentWidth - 10)
                        currentY += 3
                    }
                    currentY += 10
                }

                drawSeparator()
            }

            // 绘制转录部分
            if let segments = content.transcriptSegments, !segments.isEmpty {
                drawText("转录记录", attributes: headingAttributes, maxWidth: contentWidth)
                currentY += 10

                var lastSpeaker = ""
                for segment in segments {
                    // 说话人标注（仅在说话人变化时显示）
                    if segment.speakerLabel != lastSpeaker {
                        currentY += 8
                        let speakerText = "[\(formatTimestamp(segment.startTime))] \(segment.speakerLabel)"
                        drawText(speakerText, attributes: speakerAttributes, maxWidth: contentWidth)
                        currentY += 3
                        lastSpeaker = segment.speakerLabel
                    }

                    // 转录文本
                    drawText(segment.text, attributes: bodyAttributes, maxWidth: contentWidth)
                    currentY += 5
                }
            } else if let fullText = content.transcriptFullText, !fullText.isEmpty {
                drawText("转录记录", attributes: headingAttributes, maxWidth: contentWidth)
                currentY += 10
                drawText(fullText, attributes: bodyAttributes, maxWidth: contentWidth)
            }
        }

        try data.write(to: fileURL)
        return fileURL
    }
}


// MARK: - Markdown Export

extension ExportService {

    /// 生成 Markdown 文件
    /// 使用标准 Markdown 语法：# 标题、- 列表、**粗体** 说话人标注
    private func generateMarkdown(metadata: ExportMetadata, content: ExportContent) throws -> URL {
        let fileURL = tempFileURL(title: metadata.title, extension: "md")

        var md = ""

        // 标题
        md += "# \(metadata.title)\n\n"

        // 元数据
        md += "- 录音日期: \(formatDate(metadata.recordingDate))\n"
        md += "- 时长: \(formatDuration(metadata.duration))\n"
        md += "- 导出时间: \(formatDate(metadata.exportDate))\n\n"
        md += "---\n\n"

        // 总结部分
        if let summary = content.summary {
            md += "## 会议总结\n\n"

            // 概述
            md += "### 概述\n\n"
            md += "\(summary.overview)\n\n"

            // 关键要点
            if !summary.keyPoints.isEmpty {
                md += "### 关键要点\n\n"
                for point in summary.keyPoints {
                    md += "- \(point)\n"
                }
                md += "\n"
            }

            // 行动项
            if !summary.actionItems.isEmpty {
                md += "### 行动项\n\n"
                for item in summary.actionItems {
                    var itemText = "- \(item.description)"
                    if let assignee = item.assignee, !assignee.isEmpty {
                        itemText += " (负责人: \(assignee))"
                    }
                    if let deadline = item.deadline, !deadline.isEmpty {
                        itemText += " (截止: \(deadline))"
                    }
                    md += "\(itemText)\n"
                }
                md += "\n"
            }

            // 结论
            if !summary.conclusions.isEmpty {
                md += "### 结论\n\n"
                for conclusion in summary.conclusions {
                    md += "- \(conclusion)\n"
                }
                md += "\n"
            }

            md += "---\n\n"
        }

        // 转录部分
        if let segments = content.transcriptSegments, !segments.isEmpty {
            md += "## 转录记录\n\n"

            var lastSpeaker = ""
            for segment in segments {
                if segment.speakerLabel != lastSpeaker {
                    md += "\n**\(segment.speakerLabel)** [\(formatTimestamp(segment.startTime))]\n\n"
                    lastSpeaker = segment.speakerLabel
                }
                md += "\(segment.text)\n"
            }
        } else if let fullText = content.transcriptFullText, !fullText.isEmpty {
            md += "## 转录记录\n\n"
            md += "\(fullText)\n"
        }

        try md.write(to: fileURL, atomically: true, encoding: .utf8)
        return fileURL
    }
}


// MARK: - DocX Export

extension ExportService {

    /// 生成 DocX 文件
    /// DocX 是一个 ZIP 文件，包含 XML 文件。使用最小化的 XML 结构生成有效的 .docx 文件
    private func generateDocX(metadata: ExportMetadata, content: ExportContent) throws -> URL {
        let fileURL = tempFileURL(title: metadata.title, extension: "docx")

        // 构建 document.xml 内容
        let documentXML = buildDocumentXML(metadata: metadata, content: content)

        // 构建 .docx ZIP 包
        let zipData = try buildDocXZip(documentXML: documentXML)
        try zipData.write(to: fileURL)

        return fileURL
    }

    /// 构建 document.xml 的内容
    private func buildDocumentXML(metadata: ExportMetadata, content: ExportContent) -> String {
        var paragraphs = ""

        // 标题
        paragraphs += docxParagraph(text: metadata.title, style: "Title")

        // 元数据
        let metaText = "录音日期: \(formatDate(metadata.recordingDate)) | 时长: \(formatDuration(metadata.duration)) | 导出时间: \(formatDate(metadata.exportDate))"
        paragraphs += docxParagraph(text: metaText, style: "Subtitle")

        // 总结部分
        if let summary = content.summary {
            paragraphs += docxParagraph(text: "会议总结", style: "Heading1")

            paragraphs += docxParagraph(text: "概述", style: "Heading2")
            paragraphs += docxParagraph(text: summary.overview, style: "Normal")

            if !summary.keyPoints.isEmpty {
                paragraphs += docxParagraph(text: "关键要点", style: "Heading2")
                for point in summary.keyPoints {
                    paragraphs += docxParagraph(text: "• \(point)", style: "ListBullet")
                }
            }

            if !summary.actionItems.isEmpty {
                paragraphs += docxParagraph(text: "行动项", style: "Heading2")
                for item in summary.actionItems {
                    var itemText = "• \(item.description)"
                    if let assignee = item.assignee, !assignee.isEmpty {
                        itemText += " [负责人: \(assignee)]"
                    }
                    if let deadline = item.deadline, !deadline.isEmpty {
                        itemText += " [截止: \(deadline)]"
                    }
                    paragraphs += docxParagraph(text: itemText, style: "ListBullet")
                }
            }

            if !summary.conclusions.isEmpty {
                paragraphs += docxParagraph(text: "结论", style: "Heading2")
                for conclusion in summary.conclusions {
                    paragraphs += docxParagraph(text: "• \(conclusion)", style: "ListBullet")
                }
            }
        }

        // 转录部分
        if let segments = content.transcriptSegments, !segments.isEmpty {
            paragraphs += docxParagraph(text: "转录记录", style: "Heading1")

            var lastSpeaker = ""
            for segment in segments {
                if segment.speakerLabel != lastSpeaker {
                    let speakerText = "[\(formatTimestamp(segment.startTime))] \(segment.speakerLabel)"
                    paragraphs += docxParagraphBold(text: speakerText)
                    lastSpeaker = segment.speakerLabel
                }
                paragraphs += docxParagraph(text: segment.text, style: "Normal")
            }
        } else if let fullText = content.transcriptFullText, !fullText.isEmpty {
            paragraphs += docxParagraph(text: "转录记录", style: "Heading1")
            // 按换行分段
            let lines = fullText.components(separatedBy: .newlines)
            for line in lines where !line.isEmpty {
                paragraphs += docxParagraph(text: line, style: "Normal")
            }
        }

        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:wpc="http://schemas.microsoft.com/office/word/2010/wordprocessingCanvas"
                    xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006"
                    xmlns:o="urn:schemas-microsoft-com:office:office"
                    xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"
                    xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math"
                    xmlns:v="urn:schemas-microsoft-com:vml"
                    xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"
                    xmlns:w10="urn:schemas-microsoft-com:office:word"
                    xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
                    xmlns:w14="http://schemas.microsoft.com/office/word/2010/wordml"
                    xmlns:wpg="http://schemas.microsoft.com/office/word/2010/wordprocessingGroup"
                    xmlns:wpi="http://schemas.microsoft.com/office/word/2010/wordprocessingInk"
                    xmlns:wne="http://schemas.microsoft.com/office/word/2006/wordml"
                    xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape"
                    mc:Ignorable="w14 wp14">
          <w:body>
            \(paragraphs)
            <w:sectPr>
              <w:pgSz w:w="12240" w:h="15840"/>
              <w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="720" w:footer="720" w:gutter="0"/>
            </w:sectPr>
          </w:body>
        </w:document>
        """
    }

    /// 生成普通段落 XML
    private func docxParagraph(text: String, style: String) -> String {
        let escapedText = escapeXML(text)
        let fontSize: String
        switch style {
        case "Title": fontSize = "44"
        case "Subtitle": fontSize = "20"
        case "Heading1": fontSize = "32"
        case "Heading2": fontSize = "28"
        default: fontSize = "24"
        }

        let bold = (style == "Title" || style == "Heading1" || style == "Heading2") ? "<w:b/>" : ""

        return """
            <w:p>
              <w:pPr><w:pStyle w:val="\(style)"/></w:pPr>
              <w:r>
                <w:rPr>\(bold)<w:sz w:val="\(fontSize)"/></w:rPr>
                <w:t xml:space="preserve">\(escapedText)</w:t>
              </w:r>
            </w:p>
        """
    }

    /// 生成粗体段落 XML（用于说话人标注）
    private func docxParagraphBold(text: String) -> String {
        let escapedText = escapeXML(text)
        return """
            <w:p>
              <w:pPr><w:pStyle w:val="Normal"/></w:pPr>
              <w:r>
                <w:rPr><w:b/><w:sz w:val="24"/><w:color w:val="2E5CB8"/></w:rPr>
                <w:t xml:space="preserve">\(escapedText)</w:t>
              </w:r>
            </w:p>
        """
    }

    /// XML 特殊字符转义
    private func escapeXML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}


// MARK: - DocX ZIP Packaging

extension ExportService {

    /// 构建 .docx ZIP 包
    /// .docx 文件本质上是一个 ZIP 文件，包含以下必要文件：
    /// - [Content_Types].xml
    /// - _rels/.rels
    /// - word/document.xml
    /// - word/_rels/document.xml.rels
    private func buildDocXZip(documentXML: String) throws -> Data {
        // 使用 Foundation 的 Archive API 或手动构建 ZIP
        // 由于 iOS 没有内置的 ZIP 创建 API，我们手动构建最小 ZIP 文件

        let contentTypesXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
        </Types>
        """

        let relsXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
        </Relationships>
        """

        let documentRelsXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        </Relationships>
        """

        // 构建 ZIP 文件
        let files: [(path: String, data: Data)] = [
            ("[Content_Types].xml", Data(contentTypesXML.utf8)),
            ("_rels/.rels", Data(relsXML.utf8)),
            ("word/document.xml", Data(documentXML.utf8)),
            ("word/_rels/document.xml.rels", Data(documentRelsXML.utf8))
        ]

        return try buildMinimalZip(files: files)
    }

    /// 构建最小 ZIP 文件
    /// 实现 ZIP 文件格式的最小子集（无压缩，仅存储）
    private func buildMinimalZip(files: [(path: String, data: Data)]) throws -> Data {
        var zipData = Data()
        var centralDirectory = Data()
        var fileOffsets: [UInt32] = []

        for (path, fileData) in files {
            let offset = UInt32(zipData.count)
            fileOffsets.append(offset)

            let pathData = Data(path.utf8)
            let crc = crc32Checksum(fileData)

            // Local file header
            var localHeader = Data()
            localHeader.append(contentsOf: [0x50, 0x4B, 0x03, 0x04]) // signature
            localHeader.append(littleEndian: UInt16(20))               // version needed
            localHeader.append(littleEndian: UInt16(0))                // flags
            localHeader.append(littleEndian: UInt16(0))                // compression (store)
            localHeader.append(littleEndian: UInt16(0))                // mod time
            localHeader.append(littleEndian: UInt16(0))                // mod date
            localHeader.append(littleEndian: crc)                      // crc32
            localHeader.append(littleEndian: UInt32(fileData.count))   // compressed size
            localHeader.append(littleEndian: UInt32(fileData.count))   // uncompressed size
            localHeader.append(littleEndian: UInt16(pathData.count))   // filename length
            localHeader.append(littleEndian: UInt16(0))                // extra field length
            localHeader.append(pathData)                                // filename

            zipData.append(localHeader)
            zipData.append(fileData)

            // Central directory entry
            var cdEntry = Data()
            cdEntry.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])     // signature
            cdEntry.append(littleEndian: UInt16(20))                   // version made by
            cdEntry.append(littleEndian: UInt16(20))                   // version needed
            cdEntry.append(littleEndian: UInt16(0))                    // flags
            cdEntry.append(littleEndian: UInt16(0))                    // compression
            cdEntry.append(littleEndian: UInt16(0))                    // mod time
            cdEntry.append(littleEndian: UInt16(0))                    // mod date
            cdEntry.append(littleEndian: crc)                          // crc32
            cdEntry.append(littleEndian: UInt32(fileData.count))       // compressed size
            cdEntry.append(littleEndian: UInt32(fileData.count))       // uncompressed size
            cdEntry.append(littleEndian: UInt16(pathData.count))       // filename length
            cdEntry.append(littleEndian: UInt16(0))                    // extra field length
            cdEntry.append(littleEndian: UInt16(0))                    // comment length
            cdEntry.append(littleEndian: UInt16(0))                    // disk number start
            cdEntry.append(littleEndian: UInt16(0))                    // internal attributes
            cdEntry.append(littleEndian: UInt32(0))                    // external attributes
            cdEntry.append(littleEndian: offset)                       // local header offset
            cdEntry.append(pathData)                                    // filename

            centralDirectory.append(cdEntry)
        }

        let cdOffset = UInt32(zipData.count)
        zipData.append(centralDirectory)

        // End of central directory record
        var eocd = Data()
        eocd.append(contentsOf: [0x50, 0x4B, 0x05, 0x06])            // signature
        eocd.append(littleEndian: UInt16(0))                           // disk number
        eocd.append(littleEndian: UInt16(0))                           // disk with CD
        eocd.append(littleEndian: UInt16(files.count))                 // entries on disk
        eocd.append(littleEndian: UInt16(files.count))                 // total entries
        eocd.append(littleEndian: UInt32(centralDirectory.count))      // CD size
        eocd.append(littleEndian: cdOffset)                            // CD offset
        eocd.append(littleEndian: UInt16(0))                           // comment length

        zipData.append(eocd)

        return zipData
    }

    /// 计算 CRC32 校验和
    private func crc32Checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                if crc & 1 == 1 {
                    crc = (crc >> 1) ^ 0xEDB88320
                } else {
                    crc >>= 1
                }
            }
        }
        return crc ^ 0xFFFFFFFF
    }
}

// MARK: - Data Extension for ZIP Building

private extension Data {
    mutating func append(littleEndian value: UInt16) {
        var v = value.littleEndian
        append(Data(bytes: &v, count: 2))
    }

    mutating func append(littleEndian value: UInt32) {
        var v = value.littleEndian
        append(Data(bytes: &v, count: 4))
    }
}


// MARK: - Plain Text Export

extension ExportService {

    /// 生成纯文本文件
    /// 简单文本格式，包含元数据头和内容
    private func generatePlainText(metadata: ExportMetadata, content: ExportContent) throws -> URL {
        let fileURL = tempFileURL(title: metadata.title, extension: "txt")

        var text = ""

        // 标题
        text += "\(metadata.title)\n"
        text += String(repeating: "=", count: min(metadata.title.count * 2, 60)) + "\n\n"

        // 元数据
        text += "录音日期: \(formatDate(metadata.recordingDate))\n"
        text += "时长: \(formatDuration(metadata.duration))\n"
        text += "导出时间: \(formatDate(metadata.exportDate))\n\n"
        text += String(repeating: "-", count: 40) + "\n\n"

        // 总结部分
        if let summary = content.summary {
            text += "【会议总结】\n\n"

            text += "[概述]\n"
            text += "\(summary.overview)\n\n"

            if !summary.keyPoints.isEmpty {
                text += "[关键要点]\n"
                for (index, point) in summary.keyPoints.enumerated() {
                    text += "\(index + 1). \(point)\n"
                }
                text += "\n"
            }

            if !summary.actionItems.isEmpty {
                text += "[行动项]\n"
                for (index, item) in summary.actionItems.enumerated() {
                    var itemText = "\(index + 1). \(item.description)"
                    if let assignee = item.assignee, !assignee.isEmpty {
                        itemText += " (负责人: \(assignee))"
                    }
                    if let deadline = item.deadline, !deadline.isEmpty {
                        itemText += " (截止: \(deadline))"
                    }
                    text += "\(itemText)\n"
                }
                text += "\n"
            }

            if !summary.conclusions.isEmpty {
                text += "[结论]\n"
                for (index, conclusion) in summary.conclusions.enumerated() {
                    text += "\(index + 1). \(conclusion)\n"
                }
                text += "\n"
            }

            text += String(repeating: "-", count: 40) + "\n\n"
        }

        // 转录部分
        if let segments = content.transcriptSegments, !segments.isEmpty {
            text += "【转录记录】\n\n"

            var lastSpeaker = ""
            for segment in segments {
                if segment.speakerLabel != lastSpeaker {
                    text += "\n[\(formatTimestamp(segment.startTime))] \(segment.speakerLabel):\n"
                    lastSpeaker = segment.speakerLabel
                }
                text += "\(segment.text)\n"
            }
        } else if let fullText = content.transcriptFullText, !fullText.isEmpty {
            text += "【转录记录】\n\n"
            text += "\(fullText)\n"
        }

        try text.write(to: fileURL, atomically: true, encoding: .utf8)
        return fileURL
    }
}
