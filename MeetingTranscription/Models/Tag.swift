import Foundation
import SwiftData

/// 标签模型
/// 用于对录音会话进行分类管理
@Model
final class Tag {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date

    @Relationship(inverse: \RecordingSession.tags)
    var sessions: [RecordingSession]

    init(name: String) {
        self.id = UUID()
        self.name = name
        self.createdAt = Date()
        self.sessions = []
    }
}
