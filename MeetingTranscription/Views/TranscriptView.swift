import SwiftUI
import Combine

// MARK: - TranscriptViewModel

/// 转录界面 ViewModel
/// 桥接 TranscriptionService 到 SwiftUI 视图，管理实时转录和离线转录状态
@MainActor
final class TranscriptViewModel: ObservableObject {

    // MARK: - Published State

    /// 转录片段列表
    @Published var segments: [TranscriptDisplaySegment] = []

    /// 转录进度（离线模式，0.0 - 1.0）
    @Published var progress: Double = 0

    /// 是否正在转录
    @Published var isTranscribing: Bool = false

    /// 转录模式
    @Published var mode: TranscriptionMode = .realtime

    /// 选择的转录语言
    @Published var selectedLanguage: TranscriptionLanguage = .auto

    /// 是否处于编辑模式
    @Published var isEditing: Bool = false

    /// 编辑中的文本
    @Published var editingText: String = ""

    /// 错误信息
    @Published var errorMessage: String?

    /// 是否显示错误
    @Published var showError: Bool = false

    // MARK: - Dependencies

    private var transcriptionService: TranscriptionService?
    private var cancellables = Set<AnyCancellable>()

    /// 关联的录音会话 ID
    var sessionId: UUID?

    // MARK: - Initialization

    init(transcriptionService: TranscriptionService? = nil, sessionId: UUID? = nil) {
        self.transcriptionService = transcriptionService
        self.sessionId = sessionId
        setupBindings()
    }

    // MARK: - Bindings

    private func setupBindings() {
        // 订阅新转录片段
        transcriptionService?.segmentPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] segment in
                guard let self = self else { return }
                let displaySegment = TranscriptDisplaySegment(
                    id: UUID(),
                    text: segment.text,
                    startTime: segment.startTime,
                    endTime: segment.endTime,
                    speakerLabel: segment.speakerLabel ?? "发言者 1",
                    confidence: segment.confidence
                )
                self.segments.append(displaySegment)
            }
            .store(in: &cancellables)

        // 订阅转录进度
        transcriptionService?.progressPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] progressData in
                self?.progress = progressData.percentage
            }
            .store(in: &cancellables)
    }

    // MARK: - Actions

    /// 开始离线转录
    func startOfflineTranscription(audioURL: URL) {
        guard let sessionId = sessionId else { return }
        isTranscribing = true
        progress = 0

        Task {
            do {
                let results = try await transcriptionService?.transcribeOffline(
                    audioURL: audioURL,
                    sessionId: sessionId,
                    language: selectedLanguage
                )
                // 转录完成
                if let results = results {
                    segments = results.enumerated().map { index, segment in
                        TranscriptDisplaySegment(
                            id: UUID(),
                            text: segment.text,
                            startTime: segment.startTime,
                            endTime: segment.endTime,
                            speakerLabel: segment.speakerLabel ?? "发言者 1",
                            confidence: segment.confidence
                        )
                    }
                }
                isTranscribing = false
            } catch {
                isTranscribing = false
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }

    /// 进入编辑模式
    func enterEditMode() {
        editingText = segments.map { segment in
            "[\(segment.speakerLabel)] \(segment.text)"
        }.joined(separator: "\n")
        isEditing = true
    }

    /// 保存编辑
    func saveEdit() {
        // 实际保存逻辑通过 NoteService 完成
        isEditing = false
    }

    /// 取消编辑
    func cancelEdit() {
        isEditing = false
        editingText = ""
    }

    // MARK: - Helpers

    /// 格式化时间戳为 MM:SS
    func formatTimestamp(_ time: TimeInterval) -> String {
        let minutes = Int(time) / 60
        let seconds = Int(time) % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    /// 完整转录文本
    var fullText: String {
        segments.map { $0.text }.joined(separator: "\n")
    }
}

// MARK: - TranscriptDisplaySegment

/// 用于 UI 展示的转录片段
struct TranscriptDisplaySegment: Identifiable {
    let id: UUID
    let text: String
    let startTime: TimeInterval
    let endTime: TimeInterval
    let speakerLabel: String
    let confidence: Float
}

// MARK: - TranscriptView

/// 转录界面
/// 展示实时转录文字、说话人标注、时间戳，支持离线转录进度和文本编辑
struct TranscriptView: View {

    @StateObject private var viewModel = TranscriptViewModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 语言选择
                languagePickerView
                    .padding(.horizontal)
                    .padding(.vertical, 8)

                Divider()

                // 转录进度条（离线模式）
                if viewModel.isTranscribing && viewModel.mode == .offline {
                    progressView
                }

                // 转录内容
                if viewModel.isEditing {
                    editingView
                } else {
                    transcriptContentView
                }
            }
            .navigationTitle("转录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if viewModel.isEditing {
                        HStack(spacing: 12) {
                            Button("取消") {
                                viewModel.cancelEdit()
                            }
                            Button("保存") {
                                viewModel.saveEdit()
                            }
                            .fontWeight(.semibold)
                        }
                    } else if !viewModel.segments.isEmpty {
                        Button("编辑") {
                            viewModel.enterEditMode()
                        }
                    }
                }
            }
            .alert("错误", isPresented: $viewModel.showError) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "未知错误")
            }
        }
    }

    // MARK: - Subviews

    /// 语言选择器
    private var languagePickerView: some View {
        HStack {
            Text("转录语言")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Spacer()
            Picker("语言", selection: $viewModel.selectedLanguage) {
                Text("自动").tag(TranscriptionLanguage.auto)
                Text("中文").tag(TranscriptionLanguage.chinese)
                Text("英文").tag(TranscriptionLanguage.english)
            }
            .pickerStyle(.segmented)
            .frame(width: 200)
        }
        .disabled(viewModel.isTranscribing)
    }

    /// 转录进度条
    private var progressView: some View {
        VStack(spacing: 4) {
            ProgressView(value: viewModel.progress)
                .progressViewStyle(.linear)
                .tint(.accentColor)

            Text("转录进度：\(Int(viewModel.progress * 100))%")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    /// 转录内容列表
    private var transcriptContentView: some View {
        Group {
            if viewModel.segments.isEmpty {
                emptyStateView
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(viewModel.segments) { segment in
                                TranscriptSegmentRow(
                                    segment: segment,
                                    formatTimestamp: viewModel.formatTimestamp
                                )
                                .id(segment.id)
                            }
                        }
                        .padding()
                    }
                    .onChange(of: viewModel.segments.count) { _, _ in
                        // 自动滚动到最新内容
                        if let lastSegment = viewModel.segments.last {
                            withAnimation(.easeOut(duration: 0.3)) {
                                proxy.scrollTo(lastSegment.id, anchor: .bottom)
                            }
                        }
                    }
                }
            }
        }
    }

    /// 编辑视图
    private var editingView: some View {
        TextEditor(text: $viewModel.editingText)
            .font(.body)
            .padding()
            .scrollContentBackground(.hidden)
            .background(Color(.systemGroupedBackground))
    }

    /// 空状态视图
    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "text.bubble")
                .font(.system(size: 48))
                .foregroundColor(.secondary.opacity(0.5))
            Text("暂无转录内容")
                .font(.headline)
                .foregroundColor(.secondary)
            Text("开始录音并启用实时转录，或选择已录制的音频进行离线转录")
                .font(.subheadline)
                .foregroundColor(.secondary.opacity(0.8))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Spacer()
        }
    }
}

// MARK: - TranscriptSegmentRow

/// 单个转录片段行
struct TranscriptSegmentRow: View {
    let segment: TranscriptDisplaySegment
    let formatTimestamp: (TimeInterval) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // 说话人标注和时间戳
            HStack(spacing: 6) {
                Text(segment.speakerLabel)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(.accentColor)

                Text(formatTimestamp(segment.startTime))
                    .font(.caption2)
                    .foregroundColor(.secondary)

                Spacer()
            }

            // 转录文本
            Text(segment.text)
                .font(.body)
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Preview

#Preview {
    TranscriptView()
}
