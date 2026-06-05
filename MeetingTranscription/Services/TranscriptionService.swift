import AVFoundation
import Combine
import Foundation
import SwiftData

// MARK: - TranscriptionMode

/// 转录模式
enum TranscriptionMode {
    /// 实时转录（边录边转）
    case realtime
    /// 离线转录（录后转）
    case offline
}

// MARK: - TranscriptionProgress

/// 转录进度
struct TranscriptionProgress {
    /// 已处理的音频片段数
    let processedChunks: Int
    /// 总音频片段数
    let totalChunks: Int
    /// 进度百分比 (0.0 - 1.0)
    let percentage: Double
}

// MARK: - TranscriptionServiceProtocol

/// 转录服务协议
protocol TranscriptionServiceProtocol {
    /// 转录进度 Publisher
    var progressPublisher: AnyPublisher<TranscriptionProgress, Never> { get }
    /// 新转录片段 Publisher
    var segmentPublisher: AnyPublisher<TranscriptionSegment, Never> { get }

    /// 开始实时转录
    /// - Parameters:
    ///   - sessionId: 关联的录音会话 ID
    ///   - language: 转录语言
    func startRealtimeTranscription(sessionId: UUID, language: TranscriptionLanguage) async throws

    /// 停止实时转录
    func stopRealtimeTranscription() async

    /// 执行离线转录
    /// - Parameters:
    ///   - audioURL: 音频文件路径
    ///   - sessionId: 关联的录音会话 ID
    ///   - language: 转录语言
    /// - Returns: 转录结果片段数组
    func transcribeOffline(audioURL: URL, sessionId: UUID, language: TranscriptionLanguage) async throws -> [TranscriptionSegment]

    /// 获取设备温度状态
    func checkThermalState() -> ProcessInfo.ThermalState
}

// MARK: - TranscriptionService

/// 转录服务实现
/// 协调音频采集、预处理、推理引擎和数据持久化，完成实时和离线转录
final class TranscriptionService: TranscriptionServiceProtocol {

    // MARK: - Publishers

    var progressPublisher: AnyPublisher<TranscriptionProgress, Never> {
        progressSubject.eraseToAnyPublisher()
    }

    var segmentPublisher: AnyPublisher<TranscriptionSegment, Never> {
        segmentSubject.eraseToAnyPublisher()
    }

    private let progressSubject = PassthroughSubject<TranscriptionProgress, Never>()
    private let segmentSubject = PassthroughSubject<TranscriptionSegment, Never>()

    // MARK: - Dependencies

    /// 推理引擎
    private let inferenceEngine: InferenceEngineProtocol

    /// 音频预处理器
    private let audioPreprocessor: AudioPreprocessorProtocol

    /// 音频服务（用于订阅实时音频缓冲区）
    private weak var audioService: AudioService?

    /// 热管理监控器
    private let thermalMonitor: ThermalMonitor

    /// SwiftData ModelContainer
    private let modelContainer: ModelContainer

    // MARK: - Realtime Transcription State

    /// 实时转录是否正在运行
    private(set) var isRealtimeActive: Bool = false

    /// 当前会话 ID
    private var currentSessionId: UUID?

    /// 当前转录语言
    private var currentLanguage: TranscriptionLanguage = .auto

    /// 音频缓冲区订阅
    private var bufferSubscription: AnyCancellable?

    /// 累积的音频样本（用于收集 30 秒 chunk）
    private var accumulatedSamples: [Float] = []

    /// 累积音频的起始时间
    private var accumulatedStartTime: TimeInterval = 0

    /// 当前录音时间偏移（用于计算 chunk 起始时间）
    private var currentTimeOffset: TimeInterval = 0

    /// 目标采样率
    private let targetSampleRate: Int = 16000

    /// 每个 chunk 的目标样本数（30 秒 × 16000 Hz）
    private let samplesPerChunk: Int = 30 * 16000

    /// 实时转录任务句柄
    private var realtimeTask: Task<Void, Never>?

    /// 已产生的所有转录片段（用于去重）
    private var allSegments: [TranscriptionSegment] = []

    /// 片段排序索引计数器
    private var segmentOrderIndex: Int = 0

    // MARK: - Initialization

    /// 初始化转录服务
    /// - Parameters:
    ///   - inferenceEngine: 推理引擎实例
    ///   - audioPreprocessor: 音频预处理器实例
    ///   - audioService: 音频采集服务实例
    ///   - thermalMonitor: 热管理监控器实例
    ///   - modelContainer: SwiftData ModelContainer
    init(
        inferenceEngine: InferenceEngineProtocol,
        audioPreprocessor: AudioPreprocessorProtocol,
        audioService: AudioService?,
        thermalMonitor: ThermalMonitor = .shared,
        modelContainer: ModelContainer
    ) {
        self.inferenceEngine = inferenceEngine
        self.audioPreprocessor = audioPreprocessor
        self.audioService = audioService
        self.thermalMonitor = thermalMonitor
        self.modelContainer = modelContainer
    }

    // MARK: - TranscriptionServiceProtocol

    func startRealtimeTranscription(sessionId: UUID, language: TranscriptionLanguage) async throws {
        guard !isRealtimeActive else { return }

        // 检查热状态和电量
        guard thermalMonitor.canStartAITask() else {
            if thermalMonitor.isLowBattery {
                throw AppError.lowBattery(level: thermalMonitor.currentBatteryLevel)
            } else {
                throw AppError.thermalThrottling(state: thermalMonitor.currentThermalState)
            }
        }

        isRealtimeActive = true
        currentSessionId = sessionId
        currentLanguage = language
        accumulatedSamples = []
        accumulatedStartTime = 0
        currentTimeOffset = 0
        allSegments = []
        segmentOrderIndex = 0

        // 启动热管理监控
        thermalMonitor.startMonitoring()

        // 订阅音频缓冲区
        guard let audioService = audioService else { return }

        bufferSubscription = audioService.audioBufferPublisher
            .receive(on: DispatchQueue(
                label: "com.meetingtranscription.transcription.buffer",
                qos: .userInitiated
            ))
            .sink { [weak self] buffer in
                self?.handleAudioBuffer(buffer)
            }
    }

    func stopRealtimeTranscription() async {
        guard isRealtimeActive else { return }

        isRealtimeActive = false

        // 取消缓冲区订阅
        bufferSubscription?.cancel()
        bufferSubscription = nil

        // 取消正在进行的推理
        inferenceEngine.cancelCurrentInference()

        // 取消实时任务
        realtimeTask?.cancel()
        realtimeTask = nil

        // 处理剩余的累积样本（如果有足够数据）
        if !accumulatedSamples.isEmpty {
            let remainingChunk = AudioChunk(
                samples: accumulatedSamples,
                sampleRate: targetSampleRate,
                startTime: accumulatedStartTime,
                duration: Double(accumulatedSamples.count) / Double(targetSampleRate)
            )
            // 异步处理最后一个 chunk
            await processChunk(remainingChunk, language: currentLanguage)
        }

        // 持久化转录结果
        if let sessionId = currentSessionId {
            await persistTranscriptionResults(sessionId: sessionId, language: currentLanguage)
        }

        // 清理状态
        accumulatedSamples = []
        currentSessionId = nil
    }

    func transcribeOffline(
        audioURL: URL,
        sessionId: UUID,
        language: TranscriptionLanguage
    ) async throws -> [TranscriptionSegment] {
        // 检查热状态和电量
        guard thermalMonitor.canStartAITask() else {
            if thermalMonitor.isLowBattery {
                throw AppError.lowBattery(level: thermalMonitor.currentBatteryLevel)
            } else {
                throw AppError.thermalThrottling(state: thermalMonitor.currentThermalState)
            }
        }

        // 启动热管理监控
        thermalMonitor.startMonitoring()

        // 分片音频文件
        let chunks = try await audioPreprocessor.splitAudioFile(at: audioURL)

        guard !chunks.isEmpty else {
            throw AppError.audioCorrupted(reason: "音频文件为空或无法解码")
        }

        let totalChunks = chunks.count
        var results: [TranscriptionSegment] = []
        segmentOrderIndex = 0

        // 报告初始进度
        progressSubject.send(TranscriptionProgress(
            processedChunks: 0,
            totalChunks: totalChunks,
            percentage: 0.0
        ))

        // 串行处理每个 chunk
        for (index, chunk) in chunks.enumerated() {
            // 检查取消
            try Task.checkCancellation()

            // 检查热状态，必要时等待
            await waitForThermalRecovery()

            // 检查电量
            if thermalMonitor.isLowBattery {
                throw AppError.lowBattery(level: thermalMonitor.currentBatteryLevel)
            }

            // 执行推理
            let segment = try await transcribeChunk(chunk, language: language)

            // 去重处理
            let deduplicatedSegment = deduplicateSegment(segment, existingSegments: results)

            if let validSegment = deduplicatedSegment {
                results.append(validSegment)
                segmentSubject.send(validSegment)
            }

            // 报告进度
            let progress = TranscriptionProgress(
                processedChunks: index + 1,
                totalChunks: totalChunks,
                percentage: Double(index + 1) / Double(totalChunks)
            )
            progressSubject.send(progress)

            // 根据热状态调整推理间隔
            let interval = thermalMonitor.currentInferenceInterval
            if interval.isFinite && interval > 0 {
                try await Task.sleep(nanoseconds: UInt64(interval * 100_000_000)) // 使用间隔的 1/10 作为 chunk 间延迟
            }
        }

        // 持久化结果
        await persistTranscriptionResults(
            sessionId: sessionId,
            language: language,
            segments: results
        )

        return results
    }

    func checkThermalState() -> ProcessInfo.ThermalState {
        return ProcessInfo.processInfo.thermalState
    }

    // MARK: - Realtime Buffer Handling

    /// 处理来自 AudioService 的实时音频缓冲区
    private func handleAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        guard isRealtimeActive else { return }

        // 提取样本数据
        guard let channelData = buffer.floatChannelData else { return }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return }

        let samples = Array(UnsafeBufferPointer(start: channelData[0], count: frameCount))

        // 如果是第一批样本，记录起始时间
        if accumulatedSamples.isEmpty {
            accumulatedStartTime = currentTimeOffset
        }

        // 累积样本
        accumulatedSamples.append(contentsOf: samples)

        // 更新时间偏移
        currentTimeOffset += Double(frameCount) / Double(targetSampleRate)

        // 当累积到 30 秒时，触发推理
        if accumulatedSamples.count >= samplesPerChunk {
            let chunkSamples = Array(accumulatedSamples.prefix(samplesPerChunk))
            let chunk = AudioChunk(
                samples: chunkSamples,
                sampleRate: targetSampleRate,
                startTime: accumulatedStartTime,
                duration: 30.0
            )

            // 保留 2 秒重叠区域的样本用于下一个 chunk
            let overlapSamples = 2 * targetSampleRate  // 2 秒重叠
            if accumulatedSamples.count > samplesPerChunk {
                let overlapStart = samplesPerChunk - overlapSamples
                accumulatedSamples = Array(accumulatedSamples.suffix(from: overlapStart))
                accumulatedStartTime = currentTimeOffset - Double(accumulatedSamples.count) / Double(targetSampleRate)
            } else {
                // 保留最后 2 秒
                let keepCount = min(overlapSamples, accumulatedSamples.count)
                accumulatedSamples = Array(accumulatedSamples.suffix(keepCount))
                accumulatedStartTime = currentTimeOffset - Double(keepCount) / Double(targetSampleRate)
            }

            // 异步处理 chunk
            realtimeTask = Task { [weak self] in
                guard let self = self else { return }
                await self.processChunk(chunk, language: self.currentLanguage)
            }
        }
    }

    /// 处理单个音频 chunk（实时模式）
    private func processChunk(_ chunk: AudioChunk, language: TranscriptionLanguage) async {
        // 检查热状态
        guard thermalMonitor.canStartAITask() else { return }

        do {
            let segment = try await transcribeChunk(chunk, language: language)

            // 去重处理
            let deduplicatedSegment = deduplicateSegment(segment, existingSegments: allSegments)

            if let validSegment = deduplicatedSegment {
                allSegments.append(validSegment)
                segmentSubject.send(validSegment)
            }
        } catch {
            // 实时模式下推理失败不中断流程，静默跳过
        }
    }

    // MARK: - Inference

    /// 对单个 AudioChunk 执行转录推理
    /// - Parameters:
    ///   - chunk: 音频片段
    ///   - language: 转录语言
    /// - Returns: 转录结果片段
    private func transcribeChunk(_ chunk: AudioChunk, language: TranscriptionLanguage) async throws -> TranscriptionSegment {
        let task = InferenceTask.transcription(audio: chunk, language: language)
        let result = try await inferenceEngine.infer(task: task)

        switch result {
        case .transcription(let segment):
            return segment
        case .summary:
            throw AppError.unknown(
                NSError(
                    domain: "TranscriptionService",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "推理引擎返回了非预期的结果类型"]
                )
            )
        }
    }

    // MARK: - Deduplication

    /// 转录结果去重逻辑
    /// 基于 2 秒重叠区域的时间戳对齐，移除重复内容
    /// - Parameters:
    ///   - newSegment: 新产生的转录片段
    ///   - existingSegments: 已有的转录片段列表
    /// - Returns: 去重后的片段，如果完全重复则返回 nil
    private func deduplicateSegment(
        _ newSegment: TranscriptionSegment,
        existingSegments: [TranscriptionSegment]
    ) -> TranscriptionSegment? {
        guard let lastSegment = existingSegments.last else {
            // 没有已有片段，直接返回
            return newSegment
        }

        // 计算重叠区域：新片段的起始时间与上一个片段的结束时间之间的重叠
        let overlapDuration: TimeInterval = 2.0  // 2 秒重叠窗口
        let overlapStart = lastSegment.endTime - overlapDuration
        let overlapEnd = lastSegment.endTime

        // 如果新片段的起始时间在重叠区域内
        if newSegment.startTime >= overlapStart && newSegment.startTime <= overlapEnd {
            // 调整新片段的起始时间为上一个片段的结束时间，避免时间戳重叠
            let adjustedStartTime = lastSegment.endTime

            // 如果调整后起始时间 >= 结束时间，说明完全在重叠区域内，丢弃
            if adjustedStartTime >= newSegment.endTime {
                return nil
            }

            // 创建调整后的片段
            return TranscriptionSegment(
                text: newSegment.text,
                startTime: adjustedStartTime,
                endTime: newSegment.endTime,
                speakerLabel: newSegment.speakerLabel,
                confidence: newSegment.confidence
            )
        }

        // 如果新片段完全在上一个片段之后（无重叠），直接返回
        return newSegment
    }

    // MARK: - Thermal Management

    /// 等待热状态恢复到可接受水平
    private func waitForThermalRecovery() async {
        while thermalMonitor.currentThermalState == .critical {
            try? await Task.sleep(nanoseconds: 5_000_000_000) // 等待 5 秒后重新检查
        }
    }

    // MARK: - Persistence

    /// 持久化转录结果到 SwiftData
    /// - Parameters:
    ///   - sessionId: 录音会话 ID
    ///   - language: 转录语言
    ///   - segments: 转录片段（离线模式传入，实时模式使用 allSegments）
    private func persistTranscriptionResults(
        sessionId: UUID,
        language: TranscriptionLanguage,
        segments: [TranscriptionSegment]? = nil
    ) async {
        let segmentsToSave = segments ?? allSegments

        guard !segmentsToSave.isEmpty else { return }

        let context = ModelContext(modelContainer)

        // 合并所有片段文本为完整转录文本
        let fullText = segmentsToSave
            .map { segment in
                let speakerPrefix = segment.speakerLabel.map { "[\($0)] " } ?? ""
                return "\(speakerPrefix)\(segment.text)"
            }
            .joined(separator: "\n")

        // 创建 Transcript 实体
        let transcript = Transcript(fullText: fullText, language: language.rawValue)
        context.insert(transcript)

        // 创建 TranscriptSegment 实体
        for (index, segment) in segmentsToSave.enumerated() {
            let segmentEntity = TranscriptSegment(
                text: segment.text,
                startTime: segment.startTime,
                endTime: segment.endTime,
                speakerLabel: segment.speakerLabel ?? "发言者 1",
                orderIndex: index
            )
            segmentEntity.transcript = transcript
            transcript.segments.append(segmentEntity)
            context.insert(segmentEntity)
        }

        // 关联到 RecordingSession
        let fetchDescriptor = FetchDescriptor<RecordingSession>(
            predicate: #Predicate { $0.id == sessionId }
        )

        if let session = try? context.fetch(fetchDescriptor).first {
            session.transcript = transcript
            transcript.session = session
            session.hasTranscript = true
            session.updatedAt = Date()
        }

        // 保存
        do {
            try context.save()
        } catch {
            // 持久化失败时静默处理，避免中断转录流程
            // 实际生产中应通过日志记录
        }
    }
}
