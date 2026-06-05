import AVFoundation
import Combine
import Foundation

// MARK: - RecordingState

/// 录音状态枚举
enum RecordingState: Equatable {
    case idle
    case recording
    case paused
    case stopping
}

// MARK: - AudioLevelSample

/// 音频电平数据，用于 UI 波形显示
struct AudioLevelSample {
    /// 采样时间戳（相对于录音开始）
    let timestamp: TimeInterval
    /// 平均功率 (dB)
    let averagePower: Float
    /// 峰值功率 (dB)
    let peakPower: Float
}

// MARK: - AudioServiceProtocol

/// 音频采集服务协议
protocol AudioServiceProtocol: AnyObject {
    /// 当前录音状态
    var state: RecordingState { get }
    /// 当前录音时长（秒）
    var currentDuration: TimeInterval { get }
    /// 实时音频电平 Publisher
    var audioLevelPublisher: AnyPublisher<AudioLevelSample, Never> { get }
    /// 实时音频缓冲区 Publisher（供转录模块消费）
    var audioBufferPublisher: AnyPublisher<AVAudioPCMBuffer, Never> { get }

    /// 开始录音
    /// - Parameter sessionId: 关联的录音会话 ID
    func startRecording(sessionId: UUID) async throws
    /// 暂停录音
    func pauseRecording()
    /// 恢复录音
    func resumeRecording()
    /// 停止录音并返回音频文件 URL
    func stopRecording() async throws -> URL

    /// 检查存储空间是否满足录音要求（≥100MB）
    func checkStorageAvailability() -> Bool
    /// 配置后台音频会话
    func configureBackgroundAudio() throws
}

// MARK: - AudioService

/// 音频采集服务实现
/// 使用 AVAudioEngine tap 机制获取实时音频缓冲区，写入 CAF 文件
/// 支持后台录音、来电中断处理、存储空间监控、4小时以上长时间录音
final class AudioService: AudioServiceProtocol {

    // MARK: - Published State

    /// 当前录音状态
    private(set) var state: RecordingState = .idle

    /// 当前录音时长（秒），暂停期间不累加
    private(set) var currentDuration: TimeInterval = 0

    // MARK: - Combine Publishers

    /// 实时音频电平 Publisher
    var audioLevelPublisher: AnyPublisher<AudioLevelSample, Never> {
        audioLevelSubject.eraseToAnyPublisher()
    }

    /// 实时音频缓冲区 Publisher
    var audioBufferPublisher: AnyPublisher<AVAudioPCMBuffer, Never> {
        audioBufferSubject.eraseToAnyPublisher()
    }

    private let audioLevelSubject = PassthroughSubject<AudioLevelSample, Never>()
    private let audioBufferSubject = PassthroughSubject<AVAudioPCMBuffer, Never>()

    // MARK: - Audio Engine

    private let audioEngine = AVAudioEngine()
    private var audioFile: AVAudioFile?
    private var currentSessionId: UUID?

    // MARK: - Recording Format

    /// 录音格式：16kHz，单声道，32-bit float（匹配 Gemma 4 输入要求）
    private let recordingFormat: AVAudioFormat = {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16000,
            channels: 1,
            interleaved: false
        ) else {
            fatalError("Failed to create recording audio format (16kHz, mono, Float32)")
        }
        return format
    }()

    // MARK: - Duration Tracking

    private var durationTimer: Timer?
    private var recordingStartTime: Date?
    private var accumulatedDuration: TimeInterval = 0

    // MARK: - Storage Monitoring

    /// 存储空间检查间隔（秒）
    private let storageCheckInterval: TimeInterval = 10
    private var storageCheckTimer: Timer?

    // MARK: - Interruption Handling

    private var cancellables = Set<AnyCancellable>()

    // MARK: - File Management

    /// 录音文件存储目录
    private var recordingsDirectory: URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!
        return appSupport.appendingPathComponent("Recordings", isDirectory: true)
    }

    // MARK: - Initialization

    init() {
        setupInterruptionObserver()
    }

    deinit {
        stopTimers()
        cancellables.removeAll()
    }

    // MARK: - AudioServiceProtocol

    func startRecording(sessionId: UUID) async throws {
        guard state == .idle else { return }

        // 检查存储空间
        guard checkStorageAvailability() else {
            throw AppError.insufficientStorage(available: StorageMonitor.availableStorageBytes())
        }

        // 配置音频会话
        try configureBackgroundAudio()

        // 准备录音文件
        let fileURL = try prepareAudioFile(sessionId: sessionId)

        // 安装 tap 并启动引擎
        try installTapAndStartEngine()

        // 更新状态
        currentSessionId = sessionId
        state = .recording
        accumulatedDuration = 0
        currentDuration = 0
        recordingStartTime = Date()

        // 启动计时器
        startDurationTimer()
        startStorageMonitorTimer()
    }

    func pauseRecording() {
        guard state == .recording else { return }

        // 累加已录制时长
        if let startTime = recordingStartTime {
            accumulatedDuration += Date().timeIntervalSince(startTime)
        }
        recordingStartTime = nil

        // 停止引擎（暂停 tap）
        audioEngine.pause()

        // 停止计时器
        stopTimers()

        state = .paused
    }

    func resumeRecording() {
        guard state == .paused else { return }

        // 重新启动引擎
        do {
            try audioEngine.start()
        } catch {
            // 如果恢复失败，保持暂停状态
            return
        }

        // 恢复计时
        recordingStartTime = Date()
        startDurationTimer()
        startStorageMonitorTimer()

        state = .recording
    }

    func stopRecording() async throws -> URL {
        guard state == .recording || state == .paused else {
            throw AppError.audioCorrupted(reason: "录音未在进行中，无法停止")
        }

        state = .stopping

        // 计算最终时长
        if let startTime = recordingStartTime {
            accumulatedDuration += Date().timeIntervalSince(startTime)
        }
        currentDuration = accumulatedDuration

        // 停止引擎和 tap
        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()

        // 停止计时器
        stopTimers()

        // 关闭音频文件
        guard let audioFile = audioFile else {
            state = .idle
            throw AppError.audioCorrupted(reason: "音频文件未创建")
        }

        let fileURL = audioFile.url
        self.audioFile = nil

        // 设置文件保护属性
        try setFileProtection(for: fileURL)

        // 重置状态
        state = .idle
        recordingStartTime = nil
        currentSessionId = nil

        return fileURL
    }

    func checkStorageAvailability() -> Bool {
        return StorageMonitor.hasMinimumStorageForRecording()
    }

    func configureBackgroundAudio() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.defaultToSpeaker, .allowBluetooth]
        )
        try session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Private Methods

    /// 准备音频文件（CAF 格式，无损）
    private func prepareAudioFile(sessionId: UUID) throws -> URL {
        // 确保录音目录存在
        try FileManager.default.createDirectory(
            at: recordingsDirectory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete]
        )

        let fileName = "\(sessionId.uuidString).caf"
        let fileURL = recordingsDirectory.appendingPathComponent(fileName)

        // 创建音频文件
        audioFile = try AVAudioFile(
            forWriting: fileURL,
            settings: recordingFormat.settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )

        return fileURL
    }

    /// 安装 tap 并启动音频引擎
    private func installTapAndStartEngine() throws {
        let inputNode = audioEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        // 安装格式转换器（如果输入格式与目标格式不同）
        let converter: AVAudioConverter?
        if inputFormat.sampleRate != recordingFormat.sampleRate ||
            inputFormat.channelCount != recordingFormat.channelCount {
            converter = AVAudioConverter(from: inputFormat, to: recordingFormat)
        } else {
            converter = nil
        }

        // 计算 tap 缓冲区大小：基于输入格式的采样率，约 100ms 的数据
        let bufferSize = AVAudioFrameCount(inputFormat.sampleRate * 0.1)

        inputNode.installTap(onBus: 0, bufferSize: bufferSize, format: inputFormat) {
            [weak self] buffer, time in
            guard let self = self, self.state == .recording else { return }

            // 转换格式（如果需要）
            let processedBuffer: AVAudioPCMBuffer
            if let converter = converter {
                guard let convertedBuffer = self.convertBuffer(buffer, using: converter) else {
                    return
                }
                processedBuffer = convertedBuffer
            } else {
                processedBuffer = buffer
            }

            // 写入文件
            self.writeBufferToFile(processedBuffer)

            // 计算音频电平
            self.publishAudioLevel(from: processedBuffer)

            // 推送缓冲区给转录模块
            self.audioBufferSubject.send(processedBuffer)
        }

        // 准备并启动引擎
        audioEngine.prepare()
        try audioEngine.start()
    }

    /// 将缓冲区从输入格式转换为录音格式
    private func convertBuffer(
        _ inputBuffer: AVAudioPCMBuffer,
        using converter: AVAudioConverter
    ) -> AVAudioPCMBuffer? {
        // 计算输出帧数
        let ratio = recordingFormat.sampleRate / converter.inputFormat.sampleRate
        let outputFrameCount = AVAudioFrameCount(
            Double(inputBuffer.frameLength) * ratio
        )

        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: recordingFormat,
            frameCapacity: outputFrameCount
        ) else {
            return nil
        }

        var error: NSError?
        var inputBufferConsumed = false

        converter.convert(to: outputBuffer, error: &error) { _, outStatus in
            if inputBufferConsumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            outStatus.pointee = .haveData
            inputBufferConsumed = true
            return inputBuffer
        }

        if error != nil {
            return nil
        }

        return outputBuffer
    }

    /// 将缓冲区写入音频文件
    private func writeBufferToFile(_ buffer: AVAudioPCMBuffer) {
        guard let audioFile = audioFile else { return }
        do {
            try audioFile.write(from: buffer)
        } catch {
            // 写入失败时静默处理，避免中断录音
            // 实际生产中可以通过日志记录
        }
    }

    /// 计算并发布音频电平数据
    private func publishAudioLevel(from buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return }

        var sumOfSquares: Float = 0
        var peak: Float = 0

        for i in 0..<frameLength {
            let sample = channelData[i]
            let absSample = abs(sample)
            sumOfSquares += sample * sample
            if absSample > peak {
                peak = absSample
            }
        }

        // RMS → dB
        let rms = sqrt(sumOfSquares / Float(frameLength))
        let averagePower = 20 * log10(max(rms, 1e-7))
        let peakPower = 20 * log10(max(peak, 1e-7))

        let sample = AudioLevelSample(
            timestamp: currentDuration,
            averagePower: averagePower,
            peakPower: peakPower
        )

        audioLevelSubject.send(sample)
    }

    // MARK: - Timer Management

    /// 启动录音时长计时器（每 0.1 秒更新）
    private func startDurationTimer() {
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) {
            [weak self] _ in
            guard let self = self, let startTime = self.recordingStartTime else { return }
            self.currentDuration = self.accumulatedDuration + Date().timeIntervalSince(startTime)
        }
    }

    /// 启动存储空间监控计时器（每 10 秒检查一次）
    private func startStorageMonitorTimer() {
        storageCheckTimer = Timer.scheduledTimer(
            withTimeInterval: storageCheckInterval,
            repeats: true
        ) { [weak self] _ in
            self?.checkStorageDuringRecording()
        }
    }

    /// 停止所有计时器
    private func stopTimers() {
        durationTimer?.invalidate()
        durationTimer = nil
        storageCheckTimer?.invalidate()
        storageCheckTimer = nil
    }

    // MARK: - Storage Monitoring During Recording

    /// 录音中检查存储空间，<100MB 时自动保存并停止
    private func checkStorageDuringRecording() {
        guard state == .recording || state == .paused else { return }

        if !StorageMonitor.hasMinimumStorageForRecording() {
            // 存储空间不足，自动停止录音并保存
            Task { @MainActor in
                _ = try? await self.stopRecording()
                // 发送通知告知用户存储空间不足
                NotificationCenter.default.post(
                    name: .audioServiceStorageInsufficient,
                    object: nil,
                    userInfo: [
                        "availableBytes": StorageMonitor.availableStorageBytes()
                    ]
                )
            }
        }
    }

    // MARK: - Interruption Handling

    /// 设置来电中断监听
    private func setupInterruptionObserver() {
        NotificationCenter.default.publisher(
            for: AVAudioSession.interruptionNotification
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] notification in
            self?.handleInterruption(notification)
        }
        .store(in: &cancellables)
    }

    /// 处理音频会话中断（来电等）
    private func handleInterruption(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue)
        else { return }

        switch type {
        case .began:
            // 中断开始：暂停录音
            if state == .recording {
                pauseRecording()
                // 发送通知告知 UI 层
                NotificationCenter.default.post(
                    name: .audioServiceInterruptionBegan,
                    object: nil
                )
            }

        case .ended:
            // 中断结束：通知用户可以恢复
            guard let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt else {
                return
            }
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
            if options.contains(.shouldResume) {
                // 通知 UI 层可以恢复录音
                NotificationCenter.default.post(
                    name: .audioServiceInterruptionEnded,
                    object: nil,
                    userInfo: ["shouldResume": true]
                )
            }

        @unknown default:
            break
        }
    }

    // MARK: - File Protection

    /// 设置文件保护属性为 NSFileProtectionComplete
    private func setFileProtection(for url: URL) throws {
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: url.path
        )
    }
}

// MARK: - Notification Names

extension Notification.Name {
    /// 录音中存储空间不足通知
    static let audioServiceStorageInsufficient = Notification.Name(
        "audioServiceStorageInsufficient"
    )
    /// 音频会话中断开始（来电等）
    static let audioServiceInterruptionBegan = Notification.Name(
        "audioServiceInterruptionBegan"
    )
    /// 音频会话中断结束
    static let audioServiceInterruptionEnded = Notification.Name(
        "audioServiceInterruptionEnded"
    )
}
