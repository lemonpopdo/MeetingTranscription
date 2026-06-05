import SwiftUI
import Combine

// MARK: - SummaryViewModel

/// 总结界面 ViewModel
/// 桥接 SummaryService 到 SwiftUI 视图，管理总结生成状态和展示
@MainActor
final class SummaryViewModel: ObservableObject {

    // MARK: - Published State

    /// 是否正在生成总结
    @Published var isGenerating: Bool = false

    /// 已等待时长（秒）
    @Published var elapsedTime: TimeInterval = 0

    /// 生成的会议总结
    @Published var summary: MeetingSummary?

    /// 是否显示转录过短提示
    @Published var showTranscriptTooShort: Bool = false

    /// 错误信息
    @Published var errorMessage: String?

    /// 是否显示错误
    @Published var showError: Bool = false

    // MARK: - Dependencies

    private var summaryService: SummaryService?
    private var elapsedTimer: Timer?

    /// 关联的录音会话 ID
    var sessionId: UUID?

    // MARK: - Initialization

    init(summaryService: SummaryService? = nil, sessionId: UUID? = nil) {
        self.summaryService = summaryService
        self.sessionId = sessionId
    }

    // MARK: - Actions

    /// 生成总结
    func generateSummary() {
        guard let sessionId = sessionId else { return }

        isGenerating = true
        elapsedTime = 0
        startElapsedTimer()

        Task {
            do {
                let result = try await summaryService?.generateSummary(for: sessionId)
                summary = result
                isGenerating = false
                stopElapsedTimer()
            } catch let error as AppError {
                isGenerating = false
                stopElapsedTimer()

                switch error {
                case .transcriptTooShort:
                    showTranscriptTooShort = true
                default:
                    errorMessage = error.localizedDescription
                    showError = true
                }
            } catch {
                isGenerating = false
                stopElapsedTimer()
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }

    /// 取消生成
    func cancelGeneration() {
        summaryService?.cancelGeneration()
        isGenerating = false
        stopElapsedTimer()
    }

    // MARK: - Timer

    private func startElapsedTimer() {
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.elapsedTime += 1
            }
        }
    }

    private func stopElapsedTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
    }

    // MARK: - Helpers

    /// 格式化等待时长
    var formattedElapsedTime: String {
        let minutes = Int(elapsedTime) / 60
        let seconds = Int(elapsedTime) % 60
        if minutes > 0 {
            return "\(minutes)分\(seconds)秒"
        }
        return "\(seconds)秒"
    }
}

// MARK: - SummaryView

/// 总结界面
/// 展示 AI 生成的结构化会议总结，包含概述、关键要点、行动项和结论
struct SummaryView: View {

    @StateObject private var viewModel = SummaryViewModel()

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isGenerating {
                    generatingView
                } else if let summary = viewModel.summary {
                    summaryContentView(summary: summary)
                } else {
                    emptyStateView
                }
            }
            .navigationTitle("会议总结")
            .navigationBarTitleDisplayMode(.inline)
            .alert("转录内容过短", isPresented: $viewModel.showTranscriptTooShort) {
                Button("确定", role: .cancel) {}
            } message: {
                Text("转录内容不足 50 字，无法生成有效总结。请确保录音时长足够。")
            }
            .alert("错误", isPresented: $viewModel.showError) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "未知错误")
            }
        }
    }

    // MARK: - Subviews

    /// 空状态 - 触发生成按钮
    private var emptyStateView: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 56))
                .foregroundColor(.secondary.opacity(0.5))

            Text("尚未生成总结")
                .font(.headline)
                .foregroundColor(.secondary)

            Text("基于转录内容，AI 将生成结构化的会议总结，包含概述、关键要点、行动项和结论。")
                .font(.subheadline)
                .foregroundColor(.secondary.opacity(0.8))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)

            Button(action: viewModel.generateSummary) {
                Label("生成总结", systemImage: "sparkles")
                    .font(.headline)
                    .foregroundColor(.white)
                    .padding(.horizontal, 32)
                    .padding(.vertical, 14)
                    .background(Color.accentColor)
                    .clipShape(Capsule())
            }
            .padding(.top, 8)

            Spacer()
        }
    }

    /// 生成中 - 加载动画和等待时长
    private var generatingView: some View {
        VStack(spacing: 24) {
            Spacer()

            // 加载动画
            ProgressView()
                .scaleEffect(1.5)
                .padding(.bottom, 8)

            Text("正在生成总结...")
                .font(.headline)
                .foregroundColor(.primary)

            Text("已等待 \(viewModel.formattedElapsedTime)")
                .font(.subheadline)
                .foregroundColor(.secondary)

            if viewModel.elapsedTime > 30 {
                Text("总结生成可能需要较长时间，请耐心等待")
                    .font(.caption)
                    .foregroundColor(.secondary.opacity(0.8))
            }

            Button("取消") {
                viewModel.cancelGeneration()
            }
            .font(.subheadline)
            .foregroundColor(.red)
            .padding(.top, 16)

            Spacer()
        }
    }

    /// 总结内容展示
    private func summaryContentView(summary: MeetingSummary) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // 概述
                SummarySectionView(
                    title: "概述",
                    icon: "doc.text",
                    content: {
                        Text(summary.overview)
                            .font(.body)
                            .foregroundColor(.primary)
                    }
                )

                // 关键要点
                if !summary.keyPoints.isEmpty {
                    SummarySectionView(
                        title: "关键要点",
                        icon: "list.bullet.circle",
                        content: {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(summary.keyPoints, id: \.self) { point in
                                    HStack(alignment: .top, spacing: 8) {
                                        Image(systemName: "circle.fill")
                                            .font(.system(size: 6))
                                            .foregroundColor(.accentColor)
                                            .padding(.top, 6)
                                        Text(point)
                                            .font(.body)
                                            .foregroundColor(.primary)
                                    }
                                }
                            }
                        }
                    )
                }

                // 行动项
                if !summary.actionItems.isEmpty {
                    SummarySectionView(
                        title: "行动项",
                        icon: "checkmark.circle",
                        content: {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(Array(summary.actionItems.enumerated()), id: \.offset) { _, item in
                                    ActionItemRow(item: item)
                                }
                            }
                        }
                    )
                }

                // 结论
                if !summary.conclusions.isEmpty {
                    SummarySectionView(
                        title: "结论",
                        icon: "flag.circle",
                        content: {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(summary.conclusions, id: \.self) { conclusion in
                                    HStack(alignment: .top, spacing: 8) {
                                        Image(systemName: "arrow.right.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundColor(.green)
                                            .padding(.top, 3)
                                        Text(conclusion)
                                            .font(.body)
                                            .foregroundColor(.primary)
                                    }
                                }
                            }
                        }
                    )
                }

                // 重新生成按钮
                Button(action: viewModel.generateSummary) {
                    Label("重新生成", systemImage: "arrow.clockwise")
                        .font(.subheadline)
                        .foregroundColor(.accentColor)
                }
                .padding(.top, 8)
            }
            .padding()
        }
    }
}

// MARK: - SummarySectionView

/// 总结章节视图
struct SummarySectionView<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 章节标题
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.subheadline)
                    .foregroundColor(.accentColor)
                Text(title)
                    .font(.headline)
                    .foregroundColor(.primary)
            }

            // 章节内容
            content()
                .padding(.leading, 4)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - ActionItemRow

/// 行动项行视图
struct ActionItemRow: View {
    let item: ActionItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "square")
                    .font(.system(size: 14))
                    .foregroundColor(.orange)
                    .padding(.top, 2)
                Text(item.description)
                    .font(.body)
                    .foregroundColor(.primary)
            }

            HStack(spacing: 12) {
                if let assignee = item.assignee, !assignee.isEmpty {
                    Label(assignee, systemImage: "person.fill")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                if let deadline = item.deadline, !deadline.isEmpty {
                    Label(deadline, systemImage: "calendar")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .padding(.leading, 22)
        }
    }
}

// MARK: - Preview

#Preview {
    SummaryView()
}
