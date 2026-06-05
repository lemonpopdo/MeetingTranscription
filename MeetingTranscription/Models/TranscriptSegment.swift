import Foundation
import SwiftData

/// 转录片段模型
/// 存储单个转录片段的文本、时间戳和说话人信息
@Model
final class TranscriptSegment {
    @Attribute(.unique) var id: UUID
    var text: String
    var startTime: TimeInterval
    var endTime: TimeInterval
    var speakerLabel: String
    var orderIndex: Int

    var transcript: Transcript?

    init(text: String, startTime: TimeInterval, endTime: TimeInterval, speakerLabel: String, orderIndex: Int) {
        self.id = UUID()
        self.text = text
        self.startTime = startTime
        self.endTime = endTime
        self.speakerLabel = speakerLabel
        self.orderIndex = orderIndex
    }
}
