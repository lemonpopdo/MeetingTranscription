import Foundation
import SwiftData

/// SwiftData ModelContainer 配置
/// 配置数据存储路径和 NSFileProtectionComplete 加密
enum ModelContainerConfig {

    /// 所有 SwiftData 模型类型
    static let modelTypes: [any PersistentModel.Type] = [
        RecordingSession.self,
        Transcript.self,
        TranscriptSegment.self,
        MeetingSummaryEntity.self,
        Tag.self
    ]

    /// 创建配置了 NSFileProtectionComplete 加密的 ModelContainer
    /// - Parameter inMemory: 是否使用内存存储（用于测试）
    /// - Returns: 配置好的 ModelContainer
    static func createContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(modelTypes)

        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: true
            )
        } else {
            // 使用 Application Support 目录存储数据库
            let storeURL = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first!
                .appendingPathComponent("MeetingTranscription")
                .appendingPathComponent("MeetingData.store")

            // 确保目录存在
            let directoryURL = storeURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true
            )

            // 设置目录的文件保护级别为 NSFileProtectionComplete
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.complete],
                ofItemAtPath: directoryURL.path
            )

            configuration = ModelConfiguration(
                schema: schema,
                url: storeURL
            )
        }

        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// 录音文件存储目录
    /// 位于 Library/Application Support/Recordings/
    static var recordingsDirectory: URL {
        let url = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first!
            .appendingPathComponent("Recordings")

        // 确保目录存在并设置加密保护
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: true
            )
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.complete],
                ofItemAtPath: url.path
            )
        }

        return url
    }

    /// 为指定文件路径设置 NSFileProtectionComplete 加密
    /// - Parameter path: 文件路径
    static func setFileProtection(at path: String) throws {
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: path
        )
    }

    /// 为指定 URL 设置 NSFileProtectionComplete 加密
    /// - Parameter url: 文件 URL
    static func setFileProtection(at url: URL) throws {
        try setFileProtection(at: url.path)
    }
}
