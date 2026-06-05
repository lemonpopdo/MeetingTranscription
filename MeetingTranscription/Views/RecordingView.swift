import SwiftUI
import Combine

// MARK: - RecordingViewModel

/// 录音界面 ViewModel
/// 桥接 AudioService 和 TranscriptionService 到 SwiftUI 视图
@MainActor
final class RecordingViewModel: ObservableObject {

    // MARK: - Published State

    /// 当前录音状态
    @Published var recordingState: RecordingState = .idle

    /// 当前录音时长（秒）
    @Published var currentDuration: TimeInterval = 0

    /// 当前音频电平样本（用于波形动画）
    @Published var audioLevels: [Float] = Array(repeating: -60, count: 30)

    /// 是否显示存储空间不足警告
    @Published var showStorageWarning: Bool = false

    /// 可用存储空间（字节）
    @Published var availableStorage: UInt64 = 0

    /// 选择的转录语言
    @Published var selectedLanguage: TranscriptionLanguage = .auto

    /// 实时转录开关
    @Published var isRealtimeTranscriptionEnabled: Bool = true

    /// 错误信息
    @Published var errorMessage: String?

    /// 是否显示错误弹窗
    @Published var showError: Bool = false

    // MARK: - Dependencies

    private var audioService: AudioService?
    private var transcriptionService: TranscriptionService?
    private var cancellables = Set<AnyCancellable>()
    private var durationTimer: Timer?

    // MARK: - Initialization

    init(audioService: AudioService? = nil, transcriptionService: TranscriptionService? = nil) {
        self.audioService = audioService
        self.transcriptionService = transcriptionService
        setupBindings()
    }

    // MARK: - Bindings

    private func setupBindings() {
        // 订阅音频电平
        audioService?.audioLevelPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] sample in
                guard let self = self else { return }
                self.audioLevels.append(sample.averagePower)
                if self.audioLevels.count > 30 {
                    self.audioLevels.removeFirst()
                }
            }
            .store(in: &cancellables)

        // 订阅存储空间不足通知
        NotificationCenter.default.publisher(for: .audioServiceStorageInsufficient)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let self = self else { return }
                if let bytes = notification.userInfo?["availableBytes"] as? UInt64 {
                    self.availableStorage = bytes
                }
                self.showStorageWarning = true
            }
            .store(in: &cancellables)
    }

    // MARK: - Actions

    /// 开始录音
    func startRecording() {
        Task {
            do {
                let sessionId = UUID()
                try await audioService?.startRecording(sessionId: sessionId)
                recordingState = .recording
                startDurationTracking()

                // 如果启用了实时转录
                if isRealtimeTranscriptionEnabled {
                    try await transcriptionService?.startRealtimeTranscription(
                        sessionId: sessionId,
                        language: selectedLanguage
                    )
                }
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }

    /// 暂停录音
    func pauseRecording() {
        audioService?.pauseRecording()
        recordingState = .paused
        stopDurationTracking()
    }

    /// 恢复录音
    func resumeRecording() {
        audioService?.resumeRecording()
        recordingState = .recording
        startDurationTracking()
    }

    /// 停止录音
    func stopRecording() {
        Task {
            do {
                _ = try await audioService?.stopRecording()
                recordingState = .idle
                stopDurationTracking()

                if isRealtimeTranscriptionEnabled {
                    await transcriptionService?.stopRealtimeTranscription()
                }
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }

    // MARK: - Duration Tracking

    private func startDurationTracking() {
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                self.currentDuration = self.audioService?.currentDuration ?? 0
            }
        }
    }

    private func stopDurationTracking() {
        durationTimer?.invalidate()
        durationTimer = nil
    }

    // MARK: - Helpers

    /// 格式化时长为 HH:MM:SS
    var formattedDuration: String {
        let hours = Int(currentDuration) / 3600
        let minutes = (Int(currentDuration) % 3600) / 60
        let seconds = Int(currentDuration) % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
    }
}

// MARK: - RecordingView

/// 录音界面
/// 提供录音控制（开始/暂停/恢复/停止）、时长显示、音频波形和状态指示
struct RecordingView: View {

    @StateObject private var viewModel = RecordingViewModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 32) {
                Spacer()

                // 录音状态指示
                recordingStatusView

                // 录音时长显示
                durationView

                // 音频电平波形
                audioWaveformView

                Spacer()

                // 语言选择和实时转录开关
                settingsSection

                // 录音控制按钮
                controlButtonsView

                Spacer().frame(height: 40)
            }
            .padding(.horizontal, 24)
            .navigationTitle("录音")
            .navigationBarTitleDisplayMode(.inline)
            .alert("存储空间不足", isPresented: $viewModel.showStorageWarning) {
                Button("确定", role: .cancel) {}
            } message: {
                Text("设备存储空间不足（剩余 \(viewModel.availableStorage / 1_000_000) MB），录音已自动保存。")
            }
            .alert("错误", isPresented: $viewModel.showError) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "未知错误")
            }
        }
    }

    // MARK: - Subviews

    /// 录音状态指示
    private var recordingStatusView: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 12, height: 12)
                .opacity(viewModel.recordingState == .recording ? 1 : 0.6)
                .animation(
                    viewModel.recordingState == .recording
                        ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true)
                        : .default,
                    value: viewModel.recordingState
                )

            Text(statusText)
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
    }

    /// 录音时长显示
    private var durationView: some View {
        Text(viewModel.formattedDuration)
            .font(.system(size: 56, weight: .light, design: .monospaced))
            .foregroundColor(.primary)
    }

    /// 音频电平波形动画
    private var audioWaveformView: some View {
        HStack(spacing: 3) {
            ForEach(0..<viewModel.audioLevels.count, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor.opacity(0.8))
                    .frame(width: 4, height: waveformHeight(for: viewModel.audioLevels[index]))
                    .animation(.easeInOut(duration: 0.1), value: viewModel.audioLevels[index])
            }
        }
        .frame(height: 60)
    }

    /// 设置区域（语言选择 + 实时转录开关）
    private var settingsSection: some View {
        VStack(spacing: 12) {
            // 语言选择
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

            // 实时转录开关
            Toggle("实时转录", isOn: $viewModel.isRealtimeTranscriptionEnabled)
                .font(.subheadline)
                .tint(.accentColor)
        }
        .padding(.horizontal, 8)
        .disabled(viewModel.recordingState != .idle)
    }

    /// 录音控制按钮
    private var controlButtonsView: some View {
        HStack(spacing: 40) {
            switch viewModel.recordingState {
            case .idle:
                // 开始录音按钮
                Button(action: viewModel.startRecording) {
                    ZStack {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 72, height: 72)
                        Circle()
                            .stroke(Color.red.opacity(0.3), lineWidth: 4)
                            .frame(width: 84, height: 84)
                    }
                }
                .accessibilityLabel("开始录音")

            case .recording:
                // 暂停按钮
                Button(action: viewModel.pauseRecording) {
                    ZStack {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 60, height: 60)
                        Image(systemName: "pause.fill")
                            .font(.title2)
                            .foregroundColor(.white)
                    }
                }
                .accessibilityLabel("暂停录音")

                // 停止按钮
                Button(action: viewModel.stopRecording) {
                    ZStack {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 60, height: 60)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.white)
                            .frame(width: 20, height: 20)
                    }
                }
                .accessibilityLabel("停止录音")

            case .paused:
                // 恢复按钮
                Button(action: viewModel.resumeRecording) {
                    ZStack {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 60, height: 60)
                        Image(systemName: "play.fill")
                            .font(.title2)
                            .foregroundColor(.white)
                    }
                }
                .accessibilityLabel("恢复录音")

                // 停止按钮
                Button(action: viewModel.stopRecording) {
                    ZStack {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 60, height: 60)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.white)
                            .frame(width: 20, height: 20)
                    }
                }
                .accessibilityLabel("停止录音")

            case .stopping:
                ProgressView()
                    .frame(width: 60, height: 60)
            }
        }
    }

    // MARK: - Helpers

    /// 状态颜色
    private var statusColor: Color {
        switch viewModel.recordingState {
        case .idle: return .gray
        case .recording: return .red
        case .paused: return .orange
        case .stopping: return .gray
        }
    }

    /// 状态文本
    private var statusText: String {
        switch viewModel.recordingState {
        case .idle: return "准备就绪"
        case .recording: return "录音中"
        case .paused: return "已暂停"
        case .stopping: return "正在停止..."
        }
    }

    /// 将 dB 值转换为波形高度
    private func waveformHeight(for power: Float) -> CGFloat {
        // power 范围约 -60 到 0 dB
        let normalized = max(0, (power + 60) / 60) // 归一化到 0-1
        let minHeight: CGFloat = 4
        let maxHeight: CGFloat = 56
        return minHeight + CGFloat(normalized) * (maxHeight - minHeight)
    }
}

// MARK: - Preview

#Preview {
    RecordingView()
}
