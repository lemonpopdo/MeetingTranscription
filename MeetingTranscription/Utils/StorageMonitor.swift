import Foundation

/// 存储空间监控工具类，用于检查设备可用存储空间
final class StorageMonitor {

    /// 录音所需最低存储空间：100MB
    static let minimumStorageForRecording: UInt64 = 100 * 1_000_000

    /// 通用操作所需最低存储空间：500MB
    static let minimumStorageGeneral: UInt64 = 500 * 1_000_000

    // MARK: - Public Methods

    /// 获取当前设备可用存储空间（字节）
    /// - Returns: 可用存储空间（字节），获取失败时返回 0
    static func availableStorageBytes() -> UInt64 {
        let fileManager = FileManager.default
        guard let homeURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return 0
        }

        do {
            let values = try homeURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            if let available = values.volumeAvailableCapacityForImportantUsage {
                return UInt64(max(available, 0))
            }
        } catch {
            // 回退到旧 API
            do {
                let attributes = try fileManager.attributesOfFileSystem(forPath: homeURL.path)
                if let freeSize = attributes[.systemFreeSize] as? UInt64 {
                    return freeSize
                }
            } catch {
                return 0
            }
        }

        return 0
    }

    /// 检查是否有足够的存储空间用于录音（≥100MB）
    /// - Returns: 如果可用空间 ≥ 100MB 返回 true
    static func hasMinimumStorageForRecording() -> Bool {
        return availableStorageBytes() >= minimumStorageForRecording
    }

    /// 检查是否有足够的通用存储空间（≥500MB）
    /// - Returns: 如果可用空间 ≥ 500MB 返回 true
    static func hasMinimumStorageGeneral() -> Bool {
        return availableStorageBytes() >= minimumStorageGeneral
    }

    /// 检查可用存储空间是否满足指定的最低要求
    /// - Parameter minimumBytes: 所需最低字节数
    /// - Returns: 如果可用空间 ≥ minimumBytes 返回 true
    static func hasAvailableStorage(minimum minimumBytes: UInt64) -> Bool {
        return availableStorageBytes() >= minimumBytes
    }
}
