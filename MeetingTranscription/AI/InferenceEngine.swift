import Foundation

// MARK: - InferenceTask

/// 推理任务类型
enum InferenceTask {
    /// 音频转录任务
    case transcription(audio: AudioChunk, language: TranscriptionLanguage)
    /// 文本总结任务
    case summary(text: String, language: TranscriptionLanguage)
}

// MARK: - InferenceResult

/// 推理结果
enum InferenceResult {
    /// 转录结果
    case transcription(TranscriptionSegment)
    /// 总结结果
    case summary(MeetingSummary)
}

// MARK: - TranscriptionSegment

/// 转录片段（AI 输出结构体，非 SwiftData 模型）
struct TranscriptionSegment {
    /// 转录文本
    let text: String
    /// 片段起始时间（秒）
    let startTime: TimeInterval
    /// 片段结束时间（秒）
    let endTime: TimeInterval
    /// 说话人标签（如 "发言者 1"）
    let speakerLabel: String?
    /// 置信度 (0.0 - 1.0)
    let confidence: Float
}

// MARK: - MeetingSummary

/// 会议总结结构体
struct MeetingSummary: Codable {
    /// 概述
    let overview: String
    /// 关键要点
    let keyPoints: [String]
    /// 行动项
    let actionItems: [ActionItem]
    /// 结论
    let conclusions: [String]
    /// 生成时间
    let generatedAt: Date
    /// 总结语言
    let language: String
}

// MARK: - InferenceEngineProtocol

/// 推理引擎协议
protocol InferenceEngineProtocol {
    /// 执行单次推理
    /// - Parameter task: 推理任务
    /// - Returns: 推理结果
    func infer(task: InferenceTask) async throws -> InferenceResult

    /// 流式推理（用于实时转录，逐 Token 输出）
    /// - Parameter task: 推理任务
    /// - Returns: 异步 Token 流
    func inferStream(task: InferenceTask) -> AsyncThrowingStream<String, Error>

    /// 取消当前推理任务
    func cancelCurrentInference()

    /// 当前是否正在推理
    var isProcessing: Bool { get }
}

// MARK: - GemmaModelWrapper

/// Gemma 模型封装类
/// 封装 LiteRT-LM 引擎调用，提供转录和总结推理能力
final class GemmaModelWrapper {

    // MARK: - ModelConfig

    /// 模型推理配置
    struct ModelConfig {
        /// 温度参数（ASR 任务使用低温度以获得确定性输出）
        let temperature: Float
        /// Top-K 采样（1 = 贪心解码）
        let topK: Int
        /// Top-P 采样
        let topP: Float
        /// 最大输出 Token 数
        let maxOutputTokens: Int
        /// 是否启用 Multi-Token Prediction 加速
        let enableMTP: Bool

        /// ASR 转录默认配置
        static let transcription = ModelConfig(
            temperature: 0.1,
            topK: 1,
            topP: 0.95,
            maxOutputTokens: 2048,
            enableMTP: true
        )

        /// 总结生成默认配置
        static let summary = ModelConfig(
            temperature: 0.3,
            topK: 40,
            topP: 0.95,
            maxOutputTokens: 4096,
            enableMTP: true
        )
    }

    // MARK: - Properties

    /// 模型管理器引用
    private let modelManager: ModelManager

    /// 当前推理任务（用于取消）
    private var currentTask: Task<Void, Never>?

    /// 标记是否已取消
    private var isCancelled: Bool = false

    // MARK: - Initialization

    /// 初始化 Gemma 模型封装
    /// - Parameter modelManager: 模型管理器实例
    init(modelManager: ModelManager) {
        self.modelManager = modelManager
    }

    // MARK: - Public Methods

    /// 音频转录推理
    /// - Parameters:
    ///   - audioChunk: 音频片段
    ///   - language: 转录语言
    /// - Returns: 转录文本结果
    func transcribe(audioChunk: AudioChunk, language: TranscriptionLanguage) async throws -> String {
        // 验证模型已加载
        guard modelManager.modelState == .loaded else {
            throw AppError.modelLoadFailed(
                underlying: NSError(
                    domain: "GemmaModelWrapper",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "模型未加载，请先调用 loadModel()"]
                )
            )
        }

        // 检查取消状态
        guard !Task.isCancelled, !isCancelled else {
            throw CancellationError()
        }

        // 标记推理开始
        modelManager.markInferenceStarted()
        defer { modelManager.markInferenceEnded() }

        // 构建 Prompt
        let prompt = PromptTemplates.asrPrompt(language: language)

        // 占位实现：实际需要调用 LiteRT-LM C API
        // 真实实现流程：
        // 1. 将 audioChunk.samples 编码为模型输入 tokens（25 tokens/秒）
        // 2. 将 prompt 文本 tokenize
        // 3. 拼接 audio tokens + text tokens
        // 4. 调用 engine.generate(tokens, config: .transcription)
        // 5. 解码输出 tokens 为文本

        // 检查取消状态
        guard !Task.isCancelled, !isCancelled else {
            throw CancellationError()
        }

        // 占位返回：模拟转录结果
        let placeholderResult = "[Speaker 1] [\(formatTimestamp(audioChunk.startTime))] Placeholder transcription for audio chunk starting at \(audioChunk.startTime)s with duration \(audioChunk.duration)s. Language: \(language.rawValue)."

        return placeholderResult
    }

    /// 文本总结推理
    /// - Parameters:
    ///   - text: 待总结的转录文本
    ///   - language: 输出语言
    /// - Returns: JSON 格式的总结文本
    func summarize(text: String, language: TranscriptionLanguage) async throws -> String {
        // 验证模型已加载
        guard modelManager.modelState == .loaded else {
            throw AppError.modelLoadFailed(
                underlying: NSError(
                    domain: "GemmaModelWrapper",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "模型未加载，请先调用 loadModel()"]
                )
            )
        }

        // 检查取消状态
        guard !Task.isCancelled, !isCancelled else {
            throw CancellationError()
        }

        // 标记推理开始
        modelManager.markInferenceStarted()
        defer { modelManager.markInferenceEnded() }

        // 构建 Prompt
        _ = PromptTemplates.summaryPrompt(text: text, language: language)

        // 占位实现：实际需要调用 LiteRT-LM C API
        // 真实实现流程：
        // 1. 将 prompt tokenize
        // 2. 调用 engine.generate(tokens, config: .summary)
        // 3. 解码输出 tokens 为 JSON 文本

        // 检查取消状态
        guard !Task.isCancelled, !isCancelled else {
            throw CancellationError()
        }

        // 占位返回：模拟 JSON 总结结果
        let placeholderJSON = """
        {
            "overview": "This is a placeholder meeting summary.",
            "keyPoints": ["Key point 1", "Key point 2"],
            "actionItems": [{"description": "Follow up on discussion", "assignee": null, "deadline": null}],
            "conclusions": ["Conclusion 1"]
        }
        """

        return placeholderJSON
    }

    /// 取消当前推理
    func cancel() {
        isCancelled = true
        currentTask?.cancel()
        currentTask = nil
    }

    /// 重置取消状态
    func resetCancellation() {
        isCancelled = false
    }

    // MARK: - Private Helpers

    /// 格式化时间戳为 MM:SS 格式
    private func formatTimestamp(_ time: TimeInterval) -> String {
        let minutes = Int(time) / 60
        let seconds = Int(time) % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

// MARK: - InferenceEngine

/// 推理引擎实现
/// 协调 GemmaModelWrapper 执行转录和总结推理任务
final class InferenceEngine: InferenceEngineProtocol {

    // MARK: - Properties

    /// Gemma 模型封装
    private let modelWrapper: GemmaModelWrapper

    /// 模型管理器
    private let modelManager: ModelManager

    /// 当前推理任务句柄
    private var currentInferenceTask: Task<InferenceResult, Error>?

    /// 当前是否正在推理
    private(set) var isProcessing: Bool = false

    // MARK: - Initialization

    /// 初始化推理引擎
    /// - Parameter modelManager: 模型管理器实例
    init(modelManager: ModelManager) {
        self.modelManager = modelManager
        self.modelWrapper = GemmaModelWrapper(modelManager: modelManager)
    }

    // MARK: - InferenceEngineProtocol

    func infer(task: InferenceTask) async throws -> InferenceResult {
        // 检查模型是否可以接受新任务
        guard modelManager.canAcceptInferenceTask() else {
            if modelManager.modelState != .loaded {
                throw AppError.modelLoadFailed(
                    underlying: NSError(
                        domain: "InferenceEngine",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "模型未加载"]
                    )
                )
            } else {
                // 内存受限
                throw AppError.modelLoadFailed(
                    underlying: NSError(
                        domain: "InferenceEngine",
                        code: -2,
                        userInfo: [NSLocalizedDescriptionKey: "内存不足，无法执行推理任务"]
                    )
                )
            }
        }

        isProcessing = true
        modelWrapper.resetCancellation()
        defer { isProcessing = false }

        switch task {
        case .transcription(let audio, let language):
            let text = try await modelWrapper.transcribe(audioChunk: audio, language: language)
            let segment = parseTranscriptionResult(text, audioChunk: audio)
            return .transcription(segment)

        case .summary(let text, let language):
            let jsonString = try await modelWrapper.summarize(text: text, language: language)
            let summary = try parseSummaryResult(jsonString, language: language)
            return .summary(summary)
        }
    }

    func inferStream(task: InferenceTask) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let streamTask = Task {
                do {
                    // 检查模型是否可以接受新任务
                    guard self.modelManager.canAcceptInferenceTask() else {
                        continuation.finish(throwing: AppError.modelLoadFailed(
                            underlying: NSError(
                                domain: "InferenceEngine",
                                code: -1,
                                userInfo: [NSLocalizedDescriptionKey: "模型未加载或内存不足"]
                            )
                        ))
                        return
                    }

                    self.isProcessing = true
                    self.modelWrapper.resetCancellation()
                    self.modelManager.markInferenceStarted()

                    defer {
                        self.isProcessing = false
                        self.modelManager.markInferenceEnded()
                    }

                    // 占位实现：模拟流式 Token 输出
                    // 真实实现需要调用 LiteRT-LM 的流式生成 API
                    let placeholderTokens: [String]

                    switch task {
                    case .transcription(let audio, let language):
                        let prompt = PromptTemplates.asrPrompt(language: language)
                        _ = prompt // 实际使用时传入引擎
                        placeholderTokens = [
                            "[Speaker 1]",
                            " [\(self.formatTimestamp(audio.startTime))]",
                            " Placeholder",
                            " streaming",
                            " transcription",
                            " output."
                        ]

                    case .summary(let text, let language):
                        let prompt = PromptTemplates.summaryPrompt(text: text, language: language)
                        _ = prompt // 实际使用时传入引擎
                        placeholderTokens = [
                            "{",
                            "\"overview\":",
                            " \"Placeholder",
                            " summary\",",
                            " \"keyPoints\":",
                            " [\"Point 1\"],",
                            " \"actionItems\":",
                            " [],",
                            " \"conclusions\":",
                            " [\"Done\"]",
                            "}"
                        ]
                    }

                    // 模拟逐 Token 输出
                    for token in placeholderTokens {
                        // 检查取消
                        guard !Task.isCancelled else {
                            continuation.finish(throwing: CancellationError())
                            return
                        }

                        continuation.yield(token)

                        // 模拟 Token 生成延迟（实际由引擎速度决定）
                        try await Task.sleep(nanoseconds: 50_000_000) // 50ms
                    }

                    continuation.finish()

                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { @Sendable _ in
                streamTask.cancel()
            }
        }
    }

    func cancelCurrentInference() {
        modelWrapper.cancel()
        currentInferenceTask?.cancel()
        currentInferenceTask = nil
        isProcessing = false
    }

    // MARK: - Result Parsing

    /// 解析转录结果文本为 TranscriptionSegment
    private func parseTranscriptionResult(_ text: String, audioChunk: AudioChunk) -> TranscriptionSegment {
        // 从转录文本中提取说话人标签
        let speakerLabel = extractSpeakerLabel(from: text)

        // 清理文本（移除时间戳和说话人标记）
        let cleanedText = cleanTranscriptionText(text)

        return TranscriptionSegment(
            text: cleanedText,
            startTime: audioChunk.startTime,
            endTime: audioChunk.startTime + audioChunk.duration,
            speakerLabel: speakerLabel,
            confidence: 0.85 // 占位置信度，实际由模型输出的 logprobs 计算
        )
    }

    /// 解析 JSON 总结结果为 MeetingSummary
    private func parseSummaryResult(_ jsonString: String, language: TranscriptionLanguage) throws -> MeetingSummary {
        guard let data = jsonString.data(using: .utf8) else {
            throw AppError.unknown(
                NSError(
                    domain: "InferenceEngine",
                    code: -3,
                    userInfo: [NSLocalizedDescriptionKey: "总结结果编码失败"]
                )
            )
        }

        // 解析 JSON 为中间结构
        let decoded = try JSONDecoder().decode(SummaryJSON.self, from: data)

        // 转换为 MeetingSummary
        let actionItems = decoded.actionItems.map { item in
            ActionItem(
                description: item.description,
                assignee: item.assignee,
                deadline: item.deadline
            )
        }

        return MeetingSummary(
            overview: decoded.overview,
            keyPoints: decoded.keyPoints,
            actionItems: actionItems,
            conclusions: decoded.conclusions,
            generatedAt: Date(),
            language: language.rawValue
        )
    }

    /// 从转录文本中提取说话人标签
    private func extractSpeakerLabel(from text: String) -> String? {
        // 匹配 [Speaker N] 格式
        let pattern = #"\[Speaker (\d+)\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        let speakerNumber = text[range]
        return "发言者 \(speakerNumber)"
    }

    /// 清理转录文本（移除时间戳和说话人标记）
    private func cleanTranscriptionText(_ text: String) -> String {
        var cleaned = text
        // 移除 [Speaker N] 标记
        let speakerPattern = #"\[Speaker \d+\]\s*"#
        if let regex = try? NSRegularExpression(pattern: speakerPattern) {
            cleaned = regex.stringByReplacingMatches(
                in: cleaned,
                range: NSRange(cleaned.startIndex..., in: cleaned),
                withTemplate: ""
            )
        }
        // 移除 [MM:SS] 时间戳
        let timestampPattern = #"\[\d{2}:\d{2}\]\s*"#
        if let regex = try? NSRegularExpression(pattern: timestampPattern) {
            cleaned = regex.stringByReplacingMatches(
                in: cleaned,
                range: NSRange(cleaned.startIndex..., in: cleaned),
                withTemplate: ""
            )
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 格式化时间戳为 MM:SS 格式
    private func formatTimestamp(_ time: TimeInterval) -> String {
        let minutes = Int(time) / 60
        let seconds = Int(time) % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

// MARK: - SummaryJSON (Internal Decoding Helper)

/// 用于解析模型输出 JSON 的中间结构
private struct SummaryJSON: Codable {
    let overview: String
    let keyPoints: [String]
    let actionItems: [ActionItemJSON]
    let conclusions: [String]
}

/// 行动项 JSON 解析结构
private struct ActionItemJSON: Codable {
    let description: String
    let assignee: String?
    let deadline: String?
}
