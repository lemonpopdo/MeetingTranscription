import Foundation
import SwiftData

/// 转录文本模型
/// 存储语音识别后的完整转录文本及其分段信息
@Model
final class Transcript {
    @Attribute(.unique) var id: UUID
    var fullText: String
    var createdAt: Date
    var updatedAt: Date
    var language: String

    @Relationship(deleteRule: .cascade, inverse: \TranscriptSegment.transcript)
    var segments: [TranscriptSegment]

    var session: RecordingSession?

    init(fullText: String, language: String) {
        self.id = UUID()
        self.fullText = fullText
        self.createdAt = Date()
        self.updatedAt = Date()
        self.language = language
        self.segments = []
    }
}
