import Foundation

/// 音频片段结构体，用于送入 AI 模型进行推理
/// 包含归一化到 [-1, 1] 的 Float32 样本数据
struct AudioChunk {
    /// 归一化到 [-1, 1] 的音频样本数据
    let samples: [Float]
    
    /// 采样率（目标为 16000 Hz）
    let sampleRate: Int
    
    /// 该片段在原始音频中的起始时间（秒）
    let startTime: TimeInterval
    
    /// 该片段的持续时长（秒），最大 30 秒
    let duration: TimeInterval
}
