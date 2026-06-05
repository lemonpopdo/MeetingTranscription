import Foundation
import SwiftData

/// 行动项结构
struct ActionItem: Codable {
    let description: String
    let assignee: String?
    let deadline: String?
}

/// 会议总结实体模型
/// 存储 AI 生成的结构化会议总结，JSON 字段用于存储数组数据
@Model
final class MeetingSummaryEntity {
    @Attribute(.unique) var id: UUID
    var overview: String
    var keyPointsJSON: String
    var actionItemsJSON: String
    var conclusionsJSON: String
    var generatedAt: Date
    var language: String

    var session: RecordingSession?

    init(overview: String, keyPoints: [String], actionItems: [ActionItem], conclusions: [String], language: String) {
        self.id = UUID()
        self.overview = overview
        self.keyPointsJSON = (try? JSONEncoder().encode(keyPoints))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        self.actionItemsJSON = (try? JSONEncoder().encode(actionItems))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        self.conclusionsJSON = (try? JSONEncoder().encode(conclusions))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        self.generatedAt = Date()
        self.language = language
    }

    // MARK: - Computed Properties

    /// 解码关键要点数组
    var keyPoints: [String] {
        guard let data = keyPointsJSON.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    /// 解码行动项数组
    var actionItems: [ActionItem] {
        guard let data = actionItemsJSON.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([ActionItem].self, from: data)) ?? []
    }

    /// 解码结论数组
    var conclusions: [String] {
        guard let data = conclusionsJSON.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }
}
