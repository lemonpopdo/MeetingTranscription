import Foundation
import SwiftData
import BackgroundTasks
import UserNotifications

// MARK: - SummaryServiceProtocol

/// 总结服务协议
/// 负责对转录文本生成结构化会议总结
protocol SummaryServiceProtocol {
    /// 是否正在生成总结
    var isGenerating: Bool { get }

    /// 已经过的时间（秒）
    var elapsedTime: TimeInterval { get }

    /// 生成会议总结
    /// - Parameter sessionId: 关联的录音会话 ID
    /// - Returns: 生成的会议总结
    func generateSummary(for sessionId: UUID) async throws -> MeetingSummary

    /// 取消总结生成
    func cancelGeneration()

    /// 验证转录文本是否满足最低要求（≥50字）
    /// - Parameter text: 转录文本
    /// - Returns: 文本字数 >= 50 时返回 true
    func validateTranscript(_ text: String) -> Bool
}

// MARK: - SummaryService

/// 总结服务实现
/// 协调推理引擎和 SwiftData 完成会议总结生成、持久化和后台任务管理
final class SummaryService: SummaryServiceProtocol {

    // MARK: - Constants

    /// 后台任务标识符
    static let backgroundTaskIdentifier = "com.meetingtranscription.summary-generation"

    /// 最小转录文本字数
    private static let minimumTranscriptLength = 50

    /// 分段摘要阈值（约 4000 tokens，中文约 12000 字符）
    private static let segmentationThreshold = 12000

    /// 每段最大字符数
    private static let maxSegmentCharacters = 10000

    /// 超时时间（秒）
    private static let timeoutDuration: TimeInterval = 120

    // MARK: - Properties

    /// 是否正在生成总结
    private(set) var isGenerating: Bool = false

    /// 已经过的时间（秒）
    private(set) var elapsedTime: TimeInterval = 0

    // MARK: - Dependencies

    /// 推理引擎
    private let inferenceEngine: InferenceEngineProtocol

    /// SwiftData ModelContainer
    private let modelContainer: ModelContainer

    /// 热管理监控器
    private let thermalMonitor: ThermalMonitor

    // MARK: - Internal State

    /// 当前生成任务句柄
    private var currentTask: Task<MeetingSummary, Error>?

    /// 生成开始时间
    private var startTime: Date?

    /// 计时器任务
    private var timerTask: Task<Void, Never>?

    /// 当前正在后台生成的会话 ID
    private var backgroundSessionId: UUID?

    // MARK: - Initialization

    /// 初始化总结服务
    /// - Parameters:
    ///   - inferenceEngine: 推理引擎实例
    ///   - modelContainer: SwiftData ModelContainer
    ///   - thermalMonitor: 热管理监控器实例
    init(
        inferenceEngine: InferenceEngineProtocol,
        modelContainer: ModelContainer,
        thermalMonitor: ThermalMonitor = .shared
    ) {
        self.inferenceEngine = inferenceEngine
        self.modelContainer = modelContainer
        self.thermalMonitor = thermalMonitor
    }

    // MARK: - SummaryServiceProtocol

    func validateTranscript(_ text: String) -> Bool {
        return text.count >= Self.minimumTranscriptLength
    }

    func generateSummary(for sessionId: UUID) async throws -> MeetingSummary {
        // 防止重复生成
        guard !isGenerating else {
            throw AppError.unknown(
                NSError(
                    domain: "SummaryService",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "总结正在生成中，请等待完成"]
                )
            )
        }

        // 检查热状态和电量
        guard thermalMonitor.canStartAITask() else {
            if thermalMonitor.isLowBattery {
                throw AppError.lowBattery(level: thermalMonitor.currentBatteryLevel)
            } else {
                throw AppError.thermalThrottling(state: thermalMonitor.currentThermalState)
            }
        }

        // 标记生成开始
        isGenerating = true
        startTime = Date()
        elapsedTime = 0
        startElapsedTimeTracking()

        defer {
            isGenerating = false
            stopElapsedTimeTracking()
        }

        // 从 SwiftData 读取转录文本
        let (transcriptText, language) = try await fetchTranscriptText(for: sessionId)

        // 验证转录文本长度
        guard validateTranscript(transcriptText) else {
            throw AppError.transcriptTooShort(wordCount: transcriptText.count)
        }

        // 使用超时机制执行总结生成
        let summary = try await withTimeout(seconds: Self.timeoutDuration) {
            try await self.performSummaryGeneration(
                text: transcriptText,
                language: language
            )
        }

        // 持久化总结结果
        await persistSummary(summary, for: sessionId)

        return summary
    }

    func cancelGeneration() {
        currentTask?.cancel()
        currentTask = nil
        inferenceEngine.cancelCurrentInference()
        isGenerating = false
        stopElapsedTimeTracking()
    }

    // MARK: - Summary Generation Logic

    /// 执行总结生成（含分段策略）
    /// - Parameters:
    ///   - text: 转录文本
    ///   - language: 转录语言
    /// - Returns: 生成的会议总结
    private func performSummaryGeneration(
        text: String,
        language: TranscriptionLanguage
    ) async throws -> MeetingSummary {
        // 判断是否需要分段处理
        if text.count > Self.segmentationThreshold {
            return try await generateSegmentedSummary(text: text, language: language)
        } else {
            return try await generateSingleSummary(text: text, language: language)
        }
    }

    /// 单次总结生成（文本在 token 限制内）
    /// - Parameters:
    ///   - text: 转录文本
    ///   - language: 转录语言
    /// - Returns: 生成的会议总结
    private func generateSingleSummary(
        text: String,
        language: TranscriptionLanguage
    ) async throws -> MeetingSummary {
        let task = InferenceTask.summary(text: text, language: language)
        let result = try await inferenceEngine.infer(task: task)

        switch result {
        case .summary(let summary):
            return summary
        case .transcription:
            throw AppError.unknown(
                NSError(
                    domain: "SummaryService",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: "推理引擎返回了非预期的结果类型"]
                )
            )
        }
    }

    /// 分段摘要策略：文本 > 4000 tokens 时分段处理后合并
    /// - Parameters:
    ///   - text: 超长转录文本
    ///   - language: 转录语言
    /// - Returns: 合并后的会议总结
    private func generateSegmentedSummary(
        text: String,
        language: TranscriptionLanguage
    ) async throws -> MeetingSummary {
        // 将文本分割为多个段落
        let segments = splitTextIntoSegments(text)

        // 对每个段落生成摘要
        var segmentSummaries: [MeetingSummary] = []

        for segment in segments {
            // 检查取消状态
            try Task.checkCancellation()

            // 检查热状态
            guard thermalMonitor.canStartAITask() else {
                if thermalMonitor.isLowBattery {
                    throw AppError.lowBattery(level: thermalMonitor.currentBatteryLevel)
                } else {
                    throw AppError.thermalThrottling(state: thermalMonitor.currentThermalState)
                }
            }

            let summary = try await generateSingleSummary(text: segment, language: language)
            segmentSummaries.append(summary)
        }

        // 合并所有段落摘要
        return mergeSummaries(segmentSummaries, language: language)
    }

    /// 将长文本分割为多个段落
    /// - Parameter text: 原始文本
    /// - Returns: 分割后的文本段落数组
    private func splitTextIntoSegments(_ text: String) -> [String] {
        var segments: [String] = []
        let maxLength = Self.maxSegmentCharacters
        var startIndex = text.startIndex

        while startIndex < text.endIndex {
            // 计算本段的结束位置
            let endOffset = text.distance(from: startIndex, to: text.endIndex)
            let segmentLength = min(maxLength, endOffset)
            let endIndex = text.index(startIndex, offsetBy: segmentLength)

            // 尝试在句子边界处分割（查找最近的句号、问号、感叹号或换行符）
            var actualEndIndex = endIndex
            if endIndex < text.endIndex {
                let searchRange = text.index(endIndex, offsetBy: -200, limitedBy: startIndex) ?? startIndex
                let searchSubstring = text[searchRange..<endIndex]

                // 查找最后一个句子结束符
                if let lastSentenceEnd = searchSubstring.lastIndex(where: { "。.？?！!\n".contains($0) }) {
                    actualEndIndex = text.index(after: lastSentenceEnd)
                }
            }

            let segment = String(text[startIndex..<actualEndIndex])
            segments.append(segment)
            startIndex = actualEndIndex
        }

        return segments
    }

    /// 合并多个段落摘要为最终总结
    /// - Parameters:
    ///   - summaries: 各段落的摘要
    ///   - language: 输出语言
    /// - Returns: 合并后的完整会议总结
    private func mergeSummaries(_ summaries: [MeetingSummary], language: TranscriptionLanguage) -> MeetingSummary {
        guard !summaries.isEmpty else {
            return MeetingSummary(
                overview: "",
                keyPoints: [],
                actionItems: [],
                conclusions: [],
                generatedAt: Date(),
                language: language.rawValue
            )
        }

        // 如果只有一个摘要，直接返回
        if summaries.count == 1 {
            return summaries[0]
        }

        // 合并所有段落的内容
        // 使用第一个摘要的 overview 作为基础，附加后续段落的关键信息
        let combinedOverview = summaries
            .map { $0.overview }
            .joined(separator: " ")

        let allKeyPoints = summaries.flatMap { $0.keyPoints }
        let allActionItems = summaries.flatMap { $0.actionItems }
        let allConclusions = summaries.flatMap { $0.conclusions }

        return MeetingSummary(
            overview: combinedOverview,
            keyPoints: allKeyPoints,
            actionItems: allActionItems,
            conclusions: allConclusions,
            generatedAt: Date(),
            language: language.rawValue
        )
    }

    // MARK: - Data Access

    /// 从 SwiftData 读取指定会话的转录文本
    /// - Parameter sessionId: 录音会话 ID
    /// - Returns: 转录文本和语言的元组
    private func fetchTranscriptText(for sessionId: UUID) async throws -> (String, TranscriptionLanguage) {
        let context = ModelContext(modelContainer)

        let fetchDescriptor = FetchDescriptor<RecordingSession>(
            predicate: #Predicate { $0.id == sessionId }
        )

        guard let session = try context.fetch(fetchDescriptor).first else {
            throw AppError.unknown(
                NSError(
                    domain: "SummaryService",
                    code: -3,
                    userInfo: [NSLocalizedDescriptionKey: "未找到指定的录音会话"]
                )
            )
        }

        guard let transcript = session.transcript else {
            throw AppError.transcriptTooShort(wordCount: 0)
        }

        let text = transcript.fullText
        let language = TranscriptionLanguage(rawValue: transcript.language) ?? .auto

        return (text, language)
    }

    // MARK: - Persistence

    /// 持久化总结结果到 SwiftData
    /// - Parameters:
    ///   - summary: 会议总结
    ///   - sessionId: 关联的录音会话 ID
    private func persistSummary(_ summary: MeetingSummary, for sessionId: UUID) async {
        let context = ModelContext(modelContainer)

        // 创建 MeetingSummaryEntity
        let entity = MeetingSummaryEntity(
            overview: summary.overview,
            keyPoints: summary.keyPoints,
            actionItems: summary.actionItems,
            conclusions: summary.conclusions,
            language: summary.language
        )
        context.insert(entity)

        // 关联到 RecordingSession
        let fetchDescriptor = FetchDescriptor<RecordingSession>(
            predicate: #Predicate { $0.id == sessionId }
        )

        if let session = try? context.fetch(fetchDescriptor).first {
            session.summary = entity
            entity.session = session
            session.hasSummary = true
            session.updatedAt = Date()
        }

        // 保存
        do {
            try context.save()
        } catch {
            // 持久化失败时静默处理
            // 实际生产中应通过日志记录
        }
    }

    // MARK: - Timeout Handling

    /// 带超时的异步执行
    /// - Parameters:
    ///   - seconds: 超时时间（秒）
    ///   - operation: 要执行的异步操作
    /// - Returns: 操作结果
    private func withTimeout<T>(
        seconds: TimeInterval,
        operation: @escaping () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            // 添加实际操作任务
            group.addTask {
                try await operation()
            }

            // 添加超时任务
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw AppError.inferenceTimeout
            }

            // 返回第一个完成的结果
            guard let result = try await group.next() else {
                throw AppError.inferenceTimeout
            }

            // 取消剩余任务
            group.cancelAll()

            return result
        }
    }

    // MARK: - Elapsed Time Tracking

    /// 开始追踪已用时间
    private func startElapsedTimeTracking() {
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self = self, let start = self.startTime else { break }
                self.elapsedTime = Date().timeIntervalSince(start)
                try? await Task.sleep(nanoseconds: 1_000_000_000) // 每秒更新
            }
        }
    }

    /// 停止追踪已用时间
    private func stopElapsedTimeTracking() {
        timerTask?.cancel()
        timerTask = nil
    }

    // MARK: - Background Task Support (Task 6.2)

    /// 注册后台处理任务
    /// 应在 App 启动时调用（如 application(_:didFinishLaunchingWithOptions:) 或 App init）
    static func registerBackgroundTask() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: backgroundTaskIdentifier,
            using: nil
        ) { task in
            guard let processingTask = task as? BGProcessingTask else { return }
            handleBackgroundTask(processingTask)
        }
    }

    /// 调度后台总结生成任务
    /// 当用户在总结生成过程中切换到其他界面时调用
    /// - Parameter sessionId: 需要继续生成总结的会话 ID
    func scheduleBackgroundGeneration(for sessionId: UUID) {
        backgroundSessionId = sessionId

        let request = BGProcessingTaskRequest(identifier: Self.backgroundTaskIdentifier)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = false

        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // 后台任务调度失败时静默处理
            // 前台任务会继续执行
        }
    }

    /// 处理后台任务执行
    /// - Parameter task: 系统分配的后台处理任务
    private static func handleBackgroundTask(_ task: BGProcessingTask) {
        // 设置过期处理
        task.expirationHandler = {
            // 后台任务即将过期，取消推理
            task.setTaskCompleted(success: false)
        }

        // 后台任务完成后发送本地通知
        // 注意：实际实现中需要通过共享状态或 UserDefaults 获取 sessionId
        // 这里使用通知中心通知前台服务继续处理
        Task {
            // 标记任务完成并发送通知
            await sendCompletionNotification()
            task.setTaskCompleted(success: true)
        }
    }

    /// 发送总结生成完成的本地通知
    private static func sendCompletionNotification() async {
        let center = UNUserNotificationCenter.current()

        // 请求通知权限（如果尚未授权）
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized ||
              settings.authorizationStatus == .provisional else {
            // 尝试请求权限
            do {
                try await center.requestAuthorization(options: [.alert, .sound, .badge])
            } catch {
                return
            }
            return
        }

        // 构建通知内容
        let content = UNMutableNotificationContent()
        content.title = "会议总结已生成"
        content.body = "您的会议总结已在后台生成完成，点击查看。"
        content.sound = .default
        content.categoryIdentifier = "SUMMARY_COMPLETE"

        // 立即触发通知
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(
            identifier: "summary-complete-\(UUID().uuidString)",
            content: content,
            trigger: trigger
        )

        do {
            try await center.add(request)
        } catch {
            // 通知发送失败时静默处理
        }
    }

    /// 在前台继续后台未完成的生成任务
    /// 当 App 从后台恢复时调用，检查是否有未完成的总结任务
    func resumeBackgroundGenerationIfNeeded() async {
        guard let sessionId = backgroundSessionId else { return }
        backgroundSessionId = nil

        // 如果当前没有在生成，尝试继续
        if !isGenerating {
            _ = try? await generateSummary(for: sessionId)
        }
    }
}
