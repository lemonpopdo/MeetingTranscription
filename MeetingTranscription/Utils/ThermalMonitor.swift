import Foundation
import Combine
#if canImport(UIKit)
import UIKit
#endif

// MARK: - ThermalMonitor

/// 热管理和电量监控类
/// 监控设备温度状态和电池电量，动态调整 AI 推理频率
/// - 温度过高时降低推理频率或暂停推理
/// - 电量低于 10% 时暂停 AI 任务并发出警告
final class ThermalMonitor {

    // MARK: - Singleton

    /// 共享实例
    static let shared = ThermalMonitor()

    // MARK: - Publishers

    /// 热状态变化 Publisher
    var thermalStatePublisher: AnyPublisher<ProcessInfo.ThermalState, Never> {
        thermalStateSubject.eraseToAnyPublisher()
    }

    /// 低电量警告 Publisher
    var lowBatteryWarningPublisher: AnyPublisher<Float, Never> {
        lowBatteryWarningSubject.eraseToAnyPublisher()
    }

    private let thermalStateSubject = PassthroughSubject<ProcessInfo.ThermalState, Never>()
    private let lowBatteryWarningSubject = PassthroughSubject<Float, Never>()

    // MARK: - Properties

    /// 当前热状态
    private(set) var currentThermalState: ProcessInfo.ThermalState = .nominal

    /// 当前电池电量 (0.0 - 1.0)
    private(set) var currentBatteryLevel: Float = 1.0

    /// 低电量阈值
    static let lowBatteryThreshold: Float = 0.1

    /// 是否正在监控
    private(set) var isMonitoring: Bool = false

    /// 订阅存储
    private var cancellables = Set<AnyCancellable>()

    // MARK: - QoS Configuration

    /// 转录任务 QoS
    static let transcriptionQoS: DispatchQoS = .userInitiated

    /// 总结任务 QoS
    static let summaryQoS: DispatchQoS = .utility

    // MARK: - Initialization

    init() {
        currentThermalState = ProcessInfo.processInfo.thermalState
    }

    // MARK: - Public Methods

    /// 开始监控热状态和电量
    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true

        // 监控热状态变化
        NotificationCenter.default.publisher(
            for: ProcessInfo.thermalStateDidChangeNotification
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            self?.handleThermalStateChange()
        }
        .store(in: &cancellables)

        // 启用电池监控
        #if canImport(UIKit)
        UIDevice.current.isBatteryMonitoringEnabled = true
        currentBatteryLevel = UIDevice.current.batteryLevel

        // 监控电量变化
        NotificationCenter.default.publisher(
            for: UIDevice.batteryLevelDidChangeNotification
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            self?.handleBatteryLevelChange()
        }
        .store(in: &cancellables)
        #endif

        // 初始化当前热状态
        currentThermalState = ProcessInfo.processInfo.thermalState
    }

    /// 停止监控
    func stopMonitoring() {
        isMonitoring = false
        cancellables.removeAll()

        #if canImport(UIKit)
        UIDevice.current.isBatteryMonitoringEnabled = false
        #endif
    }

    /// 根据热状态调整推理频率
    /// - Parameter state: 当前热状态
    /// - Returns: 推荐的推理间隔（秒）。返回 `.infinity` 表示应暂停推理
    func adjustInferenceFrequency(for state: ProcessInfo.ThermalState) -> TimeInterval {
        switch state {
        case .nominal:
            return 5.0    // 正常：每 5 秒推理一次
        case .fair:
            return 7.0    // 轻微发热：每 7 秒
        case .serious:
            return 15.0   // 严重发热：每 15 秒 + 警告用户
        case .critical:
            return .infinity  // 临界：暂停推理
        @unknown default:
            return 10.0
        }
    }

    /// 是否应暂停推理（热状态为 critical 或电量过低）
    var shouldPauseInference: Bool {
        return currentThermalState == .critical || isLowBattery
    }

    /// 当前是否低电量（< 10%）
    var isLowBattery: Bool {
        return currentBatteryLevel >= 0 && currentBatteryLevel < Self.lowBatteryThreshold
    }

    /// 获取当前推荐的推理间隔
    var currentInferenceInterval: TimeInterval {
        return adjustInferenceFrequency(for: currentThermalState)
    }

    /// 检查是否可以开始 AI 任务
    /// - Returns: 如果热状态和电量允许则返回 true
    func canStartAITask() -> Bool {
        return !shouldPauseInference
    }

    /// 获取转录任务的 DispatchQueue
    /// - Returns: 配置了 userInitiated QoS 的队列
    static func transcriptionQueue() -> DispatchQueue {
        return DispatchQueue(
            label: "com.meetingtranscription.transcription",
            qos: .userInitiated
        )
    }

    /// 获取总结任务的 DispatchQueue
    /// - Returns: 配置了 utility QoS 的队列
    static func summaryQueue() -> DispatchQueue {
        return DispatchQueue(
            label: "com.meetingtranscription.summary",
            qos: .utility
        )
    }

    // MARK: - Private Methods

    /// 处理热状态变化
    private func handleThermalStateChange() {
        let newState = ProcessInfo.processInfo.thermalState
        currentThermalState = newState
        thermalStateSubject.send(newState)
    }

    /// 处理电量变化
    private func handleBatteryLevelChange() {
        #if canImport(UIKit)
        let newLevel = UIDevice.current.batteryLevel
        currentBatteryLevel = newLevel

        // 电量低于阈值时发出警告
        if isLowBattery {
            lowBatteryWarningSubject.send(newLevel)
        }
        #endif
    }
}
