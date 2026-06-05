import Foundation
import SwiftData

// MARK: - NoteServiceProtocol

/// 笔记管理服务协议
/// 负责录音会话的 CRUD 操作、搜索、标签管理和级联删除
protocol NoteServiceProtocol {
    /// 获取所有录音会话（按日期倒序）
    func fetchAllSessions() async -> [RecordingSession]

    /// 搜索（全文搜索转录和总结）
    /// - Parameter keyword: 搜索关键词
    /// - Returns: 匹配的录音会话列表
    func search(keyword: String) async -> [RecordingSession]

    /// 按标签筛选
    /// - Parameter tag: 标签名称
    /// - Returns: 包含该标签的录音会话列表
    func filterByTag(_ tag: String) async -> [RecordingSession]

    /// 更新会话标题
    /// - Parameters:
    ///   - sessionId: 录音会话 ID
    ///   - newTitle: 新标题
    func updateTitle(sessionId: UUID, newTitle: String) async throws

    /// 更新转录文本
    /// - Parameters:
    ///   - sessionId: 录音会话 ID
    ///   - newText: 新的转录文本
    func updateTranscript(sessionId: UUID, newText: String) async throws

    /// 添加标签
    /// - Parameters:
    ///   - sessionId: 录音会话 ID
    ///   - tag: 标签名称
    func addTag(sessionId: UUID, tag: String) async throws

    /// 移除标签
    /// - Parameters:
    ///   - sessionId: 录音会话 ID
    ///   - tag: 标签名称
    func removeTag(sessionId: UUID, tag: String) async throws

    /// 删除会话（含关联数据和音频文件）
    /// - Parameter sessionId: 录音会话 ID
    func deleteSession(sessionId: UUID) async throws
}

// MARK: - NoteService

/// 笔记管理服务实现
/// 使用 SwiftData ModelContext 执行所有 CRUD 操作，
/// 通过 FetchDescriptor 配合 predicates 和 sort descriptors 进行查询
final class NoteService: NoteServiceProtocol {

    // MARK: - Dependencies

    /// SwiftData ModelContainer
    private let modelContainer: ModelContainer

    /// 文件管理器（用于删除音频文件）
    private let fileManager: FileManager

    // MARK: - Initialization

    /// 初始化笔记管理服务
    /// - Parameters:
    ///   - modelContainer: SwiftData ModelContainer
    ///   - fileManager: 文件管理器，默认使用系统默认实例
    init(modelContainer: ModelContainer, fileManager: FileManager = .default) {
        self.modelContainer = modelContainer
        self.fileManager = fileManager
    }

    // MARK: - Fetch All Sessions

    func fetchAllSessions() async -> [RecordingSession] {
        let context = ModelContext(modelContainer)

        var fetchDescriptor = FetchDescriptor<RecordingSession>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        fetchDescriptor.includePendingChanges = true

        do {
            return try context.fetch(fetchDescriptor)
        } catch {
            return []
        }
    }

    // MARK: - Search

    func search(keyword: String) async -> [RecordingSession] {
        guard !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return await fetchAllSessions()
        }

        let context = ModelContext(modelContainer)
        let lowercasedKeyword = keyword.lowercased()

        // 搜索策略：获取所有会话，然后在内存中过滤
        // SwiftData 的 #Predicate 对跨关系的复杂字符串搜索支持有限，
        // 因此先获取所有会话再进行内存过滤
        var fetchDescriptor = FetchDescriptor<RecordingSession>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        fetchDescriptor.includePendingChanges = true

        do {
            let allSessions = try context.fetch(fetchDescriptor)

            return allSessions.filter { session in
                // 搜索转录文本
                if let transcript = session.transcript {
                    if transcript.fullText.lowercased().contains(lowercasedKeyword) {
                        return true
                    }
                }

                // 搜索会议总结字段
                if let summary = session.summary {
                    if summary.overview.lowercased().contains(lowercasedKeyword) {
                        return true
                    }
                    if summary.keyPointsJSON.lowercased().contains(lowercasedKeyword) {
                        return true
                    }
                    if summary.actionItemsJSON.lowercased().contains(lowercasedKeyword) {
                        return true
                    }
                    if summary.conclusionsJSON.lowercased().contains(lowercasedKeyword) {
                        return true
                    }
                }

                // 搜索标题
                if session.title.lowercased().contains(lowercasedKeyword) {
                    return true
                }

                return false
            }
        } catch {
            return []
        }
    }

    // MARK: - Filter By Tag

    func filterByTag(_ tag: String) async -> [RecordingSession] {
        let context = ModelContext(modelContainer)

        // 获取所有会话并在内存中按标签过滤
        var fetchDescriptor = FetchDescriptor<RecordingSession>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        fetchDescriptor.includePendingChanges = true

        do {
            let allSessions = try context.fetch(fetchDescriptor)

            return allSessions.filter { session in
                session.tags.contains { $0.name == tag }
            }
        } catch {
            return []
        }
    }

    // MARK: - Update Title

    func updateTitle(sessionId: UUID, newTitle: String) async throws {
        let context = ModelContext(modelContainer)

        let session = try fetchSession(by: sessionId, in: context)
        session.title = newTitle
        session.updatedAt = Date()

        try context.save()
    }

    // MARK: - Update Transcript

    func updateTranscript(sessionId: UUID, newText: String) async throws {
        let context = ModelContext(modelContainer)

        let session = try fetchSession(by: sessionId, in: context)

        guard let transcript = session.transcript else {
            throw AppError.unknown(
                NSError(
                    domain: "NoteService",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: "该会话没有关联的转录文本"]
                )
            )
        }

        transcript.fullText = newText
        transcript.updatedAt = Date()
        session.updatedAt = Date()

        try context.save()
    }

    // MARK: - Add Tag

    func addTag(sessionId: UUID, tag: String) async throws {
        let context = ModelContext(modelContainer)

        let session = try fetchSession(by: sessionId, in: context)

        // 检查标签是否已存在于该会话
        let alreadyHasTag = session.tags.contains { $0.name == tag }
        guard !alreadyHasTag else {
            return // 标签已存在，无需重复添加
        }

        // 查找或创建标签
        let tagEntity = try findOrCreateTag(named: tag, in: context)

        // 建立关联
        session.tags.append(tagEntity)
        session.updatedAt = Date()

        try context.save()
    }

    // MARK: - Remove Tag

    func removeTag(sessionId: UUID, tag: String) async throws {
        let context = ModelContext(modelContainer)

        let session = try fetchSession(by: sessionId, in: context)

        // 查找要移除的标签
        guard let tagIndex = session.tags.firstIndex(where: { $0.name == tag }) else {
            return // 标签不存在于该会话，无需操作
        }

        session.tags.remove(at: tagIndex)
        session.updatedAt = Date()

        try context.save()
    }

    // MARK: - Delete Session

    func deleteSession(sessionId: UUID) async throws {
        let context = ModelContext(modelContainer)

        let session = try fetchSession(by: sessionId, in: context)

        // 删除关联的音频文件
        let audioFilePath = session.audioFilePath
        if !audioFilePath.isEmpty {
            deleteAudioFile(at: audioFilePath)
        }

        // SwiftData 的 cascade delete rule 会自动删除关联的 Transcript 和 MeetingSummaryEntity
        // 但需要手动处理 Tag 关系（多对多关系不级联删除）
        session.tags.removeAll()

        // 删除会话实体
        context.delete(session)

        try context.save()
    }

    // MARK: - Private Helpers

    /// 根据 ID 获取录音会话
    /// - Parameters:
    ///   - sessionId: 录音会话 ID
    ///   - context: ModelContext
    /// - Returns: 找到的录音会话
    /// - Throws: 如果未找到会话则抛出错误
    private func fetchSession(by sessionId: UUID, in context: ModelContext) throws -> RecordingSession {
        let fetchDescriptor = FetchDescriptor<RecordingSession>(
            predicate: #Predicate { $0.id == sessionId }
        )

        guard let session = try context.fetch(fetchDescriptor).first else {
            throw AppError.unknown(
                NSError(
                    domain: "NoteService",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "未找到指定的录音会话（ID: \(sessionId)）"]
                )
            )
        }

        return session
    }

    /// 查找或创建标签
    /// - Parameters:
    ///   - name: 标签名称
    ///   - context: ModelContext
    /// - Returns: 已存在或新创建的标签实体
    private func findOrCreateTag(named name: String, in context: ModelContext) throws -> Tag {
        let fetchDescriptor = FetchDescriptor<Tag>(
            predicate: #Predicate { $0.name == name }
        )

        if let existingTag = try context.fetch(fetchDescriptor).first {
            return existingTag
        }

        // 创建新标签
        let newTag = Tag(name: name)
        context.insert(newTag)
        return newTag
    }

    /// 删除音频文件
    /// - Parameter path: 音频文件路径
    private func deleteAudioFile(at path: String) {
        let fileURL: URL
        if path.hasPrefix("/") {
            fileURL = URL(fileURLWithPath: path)
        } else {
            // 相对路径，基于 Application Support/Recordings/ 目录
            guard let appSupportURL = fileManager.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first else {
                return
            }
            fileURL = appSupportURL
                .appendingPathComponent("Recordings")
                .appendingPathComponent(path)
        }

        if fileManager.fileExists(atPath: fileURL.path) {
            try? fileManager.removeItem(at: fileURL)
        }
    }
}
