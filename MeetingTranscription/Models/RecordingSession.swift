import Foundation
import SwiftData

/// 录音会话模型
/// 代表一次完整的录音会话，包含录音元数据和关联的转录、总结、标签
@Model
final class RecordingSession {
    @Attribute(.unique) var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var duration: TimeInterval
    var audioFilePath: String
    var hasTranscript: Bool
    var hasSummary: Bool

    @Relationship(deleteRule: .cascade)
    var transcript: Transcript?

    @Relationship(deleteRule: .cascade)
    var summary: MeetingSummaryEntity?

    @Relationship
    var tags: [Tag]

    init(title: String, audioFilePath: String, duration: TimeInterval) {
        self.id = UUID()
        self.title = title
        self.createdAt = Date()
        self.updatedAt = Date()
        self.duration = duration
        self.audioFilePath = audioFilePath
        self.hasTranscript = false
        self.hasSummary = false
        self.tags = []
    }
}
