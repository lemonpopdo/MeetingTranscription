import SwiftUI
import Combine

// MARK: - ExportViewModel

/// 导出界面 ViewModel
/// 桥接 ExportService 到 SwiftUI 视图，管理导出格式选择、进度和分享
@MainActor
final class ExportViewModel: ObservableObject {

    // MARK: - Published State

    /// 选择的导出格式
    @Published var selectedFormat: ExportFormat = .pdf

    /// 选择的导出范围
    @Published var selectedScope: ExportScope = .fullReport

    /// 是否正在导出
    @Published var isExporting: Bool = false

    /// 导出是否完成
    @Published var exportCompleted: Bool = false

    /// 导出的文件 URL
    @Published var exportedFileURL: URL?

    /// 错误信息
    @Published var errorMessage: String?

    /// 是否显示错误
    @Published var showError: Bool = false

    /// 是否显示分享面板
    @Published var showShareSheet: Bool = false

    // MARK: - Dependencies

    private var exportService: ExportService?

    /// 关联的录音会话 ID
    var sessionId: UUID?

    // MARK: - Initialization

    init(exportService: ExportService? = nil, sessionId: UUID? = nil) {
        self.exportService = exportService
        self.sessionId = sessionId
    }

    // MARK: - Actions

    /// 执行导出
    func performExport() {
        guard let sessionId = sessionId else { return }

        isExporting = true
        exportCompleted = false
        errorMessage = nil

        Task {
            do {
                let fileURL = try await exportService?.export(
                    sessionId: sessionId,
                    format: selectedFormat,
                    scope: selectedScope
                )
                exportedFileURL = fileURL
                exportCompleted = true
                isExporting = false

                // 自动弹出分享面板
                if fileURL != nil {
                    showShareSheet = true
                }
            } catch {
                isExporting = false
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }

    /// 重试导出
    func retryExport() {
        showError = false
        errorMessage = nil
        performExport()
    }

    /// 重置状态
    func reset() {
        exportCompleted = false
        exportedFileURL = nil
        errorMessage = nil
    }
}

// MARK: - ExportView

/// 导出界面
/// 提供格式选择、内容范围选择、导出进度和系统分享面板
struct ExportView: View {

    @StateObject private var viewModel = ExportViewModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                // 格式选择
                formatSelectionView

                // 内容范围选择
                scopeSelectionView

                Spacer()

                // 导出状态/按钮
                exportActionView
            }
            .padding()
            .navigationTitle("导出")
            .navigationBarTitleDisplayMode(.inline)
            .alert("导出失败", isPresented: $viewModel.showError) {
                Button("重试") {
                    viewModel.retryExport()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "未知错误，请重试")
            }
            .sheet(isPresented: $viewModel.showShareSheet) {
                if let fileURL = viewModel.exportedFileURL {
                    ShareSheet(activityItems: [fileURL])
                }
            }
        }
    }

    // MARK: - Subviews

    /// 格式选择
    private var formatSelectionView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("导出格式")
                .font(.headline)

            VStack(spacing: 0) {
                ForEach(ExportFormat.allCases, id: \.rawValue) { format in
                    FormatOptionRow(
                        format: format,
                        isSelected: viewModel.selectedFormat == format,
                        action: { viewModel.selectedFormat = format }
                    )

                    if format != ExportFormat.allCases.last {
                        Divider()
                            .padding(.leading, 44)
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .disabled(viewModel.isExporting)
    }

    /// 内容范围选择
    private var scopeSelectionView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("导出内容")
                .font(.headline)

            VStack(spacing: 0) {
                ForEach(ExportScope.allCases, id: \.rawValue) { scope in
                    ScopeOptionRow(
                        scope: scope,
                        isSelected: viewModel.selectedScope == scope,
                        action: { viewModel.selectedScope = scope }
                    )

                    if scope != ExportScope.allCases.last {
                        Divider()
                            .padding(.leading, 44)
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .disabled(viewModel.isExporting)
    }

    /// 导出操作区域
    private var exportActionView: some View {
        VStack(spacing: 16) {
            if viewModel.isExporting {
                // 导出进度
                VStack(spacing: 12) {
                    ProgressView()
                        .scaleEffect(1.2)
                    Text("正在生成文件...")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            } else if viewModel.exportCompleted {
                // 导出完成
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 40))
                        .foregroundColor(.green)

                    Text("导出完成")
                        .font(.headline)

                    HStack(spacing: 16) {
                        Button("重新导出") {
                            viewModel.reset()
                        }
                        .font(.subheadline)
                        .foregroundColor(.secondary)

                        Button {
                            viewModel.showShareSheet = true
                        } label: {
                            Label("分享", systemImage: "square.and.arrow.up")
                                .font(.headline)
                                .foregroundColor(.white)
                                .padding(.horizontal, 24)
                                .padding(.vertical, 12)
                                .background(Color.accentColor)
                                .clipShape(Capsule())
                        }
                    }
                }
            } else {
                // 导出按钮
                Button(action: viewModel.performExport) {
                    HStack {
                        Image(systemName: "square.and.arrow.up")
                        Text("导出文件")
                    }
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.accentColor)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .padding(.bottom, 20)
    }
}

// MARK: - FormatOptionRow

/// 格式选项行
struct FormatOptionRow: View {
    let format: ExportFormat
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: formatIcon)
                    .font(.title3)
                    .foregroundColor(.accentColor)
                    .frame(width: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text(format.displayName)
                        .font(.body)
                        .foregroundColor(.primary)
                    Text(formatDescription)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.accentColor)
                } else {
                    Image(systemName: "circle")
                        .foregroundColor(.secondary.opacity(0.3))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var formatIcon: String {
        switch format {
        case .pdf: return "doc.richtext"
        case .docx: return "doc.text"
        case .markdown: return "text.alignleft"
        case .plainText: return "doc.plaintext"
        }
    }

    private var formatDescription: String {
        switch format {
        case .pdf: return "格式化文档，适合打印和分享"
        case .docx: return "Word 文档，可编辑"
        case .markdown: return "轻量标记语言，适合技术文档"
        case .plainText: return "纯文本，兼容性最好"
        }
    }
}

// MARK: - ScopeOptionRow

/// 内容范围选项行
struct ScopeOptionRow: View {
    let scope: ExportScope
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: scopeIcon)
                    .font(.title3)
                    .foregroundColor(.orange)
                    .frame(width: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text(scope.displayName)
                        .font(.body)
                        .foregroundColor(.primary)
                    Text(scopeDescription)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.accentColor)
                } else {
                    Image(systemName: "circle")
                        .foregroundColor(.secondary.opacity(0.3))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var scopeIcon: String {
        switch scope {
        case .summaryOnly: return "doc.text.magnifyingglass"
        case .transcriptOnly: return "text.bubble"
        case .fullReport: return "doc.on.doc"
        }
    }

    private var scopeDescription: String {
        switch scope {
        case .summaryOnly: return "仅包含 AI 生成的会议总结"
        case .transcriptOnly: return "仅包含完整转录文本"
        case .fullReport: return "包含总结和完整转录"
        }
    }
}

// MARK: - ShareSheet

/// 系统分享面板封装
struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(
            activityItems: activityItems,
            applicationActivities: nil
        )
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Preview

#Preview {
    ExportView()
}
