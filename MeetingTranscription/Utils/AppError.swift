import Foundation

/// 统一错误类型，涵盖应用中所有可能的错误场景
enum AppError: LocalizedError {
    /// AI 模型文件未找到
    case modelNotFound
    /// 模型加载失败（内存不足等）
    case modelLoadFailed(underlying: Error)
    /// 存储空间不足
    case insufficientStorage(available: UInt64)
    /// 音频文件损坏或无法解码
    case audioCorrupted(reason: String)
    /// 转录文本过短，无法生成总结
    case transcriptTooShort(wordCount: Int)
    /// 设备温度过高，已降低处理速度
    case thermalThrottling(state: ProcessInfo.ThermalState)
    /// 电量不足，AI 处理已暂停
    case lowBattery(level: Float)
    /// 导出过程中发生错误
    case exportFailed(reason: String)
    /// AI 推理超时
    case inferenceTimeout
    /// 未知错误
    case unknown(Error)

    // MARK: - LocalizedError

    var errorDescription: String? {
        switch self {
        case .modelNotFound:
            return "AI 模型文件未找到，请重新下载"
        case .modelLoadFailed(let error):
            return "模型加载失败：\(error.localizedDescription)"
        case .insufficientStorage(let available):
            return "存储空间不足，当前可用：\(available / 1_000_000)MB"
        case .audioCorrupted(let reason):
            return "音频文件损坏：\(reason)"
        case .transcriptTooShort(let count):
            return "转录内容过短（\(count)字），至少需要 50 字才能生成总结"
        case .thermalThrottling:
            return "设备温度过高，已降低处理速度"
        case .lowBattery(let level):
            return "电量不足（\(Int(level * 100))%），AI 处理已暂停"
        case .exportFailed(let reason):
            return "导出失败：\(reason)"
        case .inferenceTimeout:
            return "AI 处理超时，请稍后重试"
        case .unknown(let error):
            return "未知错误：\(error.localizedDescription)"
        }
    }

    // MARK: - Retryable

    /// 标识该错误是否可以通过重试解决
    var isRetryable: Bool {
        switch self {
        case .modelLoadFailed, .exportFailed, .inferenceTimeout, .unknown:
            return true
        case .modelNotFound, .insufficientStorage, .audioCorrupted,
             .transcriptTooShort, .thermalThrottling, .lowBattery:
            return false
        }
    }
}
