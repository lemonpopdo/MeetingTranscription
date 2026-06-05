import Foundation
import Darwin
#if canImport(UIKit)
import UIKit
#endif

// MARK: - ModelState

/// 模型状态枚举，表示模型生命周期中的各个阶段
enum ModelState: Equatable {
    /// 模型文件未下载
    case notDownloaded
    /// 模型文件正在下载中
    case downloading(progress: Double)
    /// 模型文件已就绪（已下载但未加载到内存）
    case ready
    /// 模型正在加载到内存中
    case loading
    /// 模型已加载到内存，可以进行推理
    case loaded
    /// 模型加载或运行过程中发生错误
    case error(Error)
    
    static func == (lhs: ModelState, rhs: ModelState) -> Bool {
        switch (lhs, rhs) {
        case (.notDownloaded, .notDownloaded):
            return true
        case (.downloading(let p1), .downloading(let p2)):
            return p1 == p2
        case (.ready, .ready):
            return true
        case (.loading, .loading):
            return true
        case (.loaded, .loaded):
            return true
        case (.error, .error):
            return true
        default:
            return false
        }
    }
}

// MARK: - ModelManagerProtocol

/// 模型管理协议
/// 负责模型文件管理、加载/卸载、内存监控
protocol ModelManagerProtocol: AnyObject {
    /// 当前模型状态
    var modelState: ModelState { get }
    
    /// 当前模型内存占用（字节）
    var memoryUsage: UInt64 { get }
    
    /// 加载模型到内存
    /// - Throws: AppError.modelNotFound 或 AppError.modelLoadFailed
    func loadModel() async throws
    
    /// 卸载模型释放内存
    func unloadModel()
    
    /// 检查模型文件是否存在
    /// - Returns: 模型文件是否可用
    func isModelAvailable() -> Bool
    
    /// 获取模型文件大小（字节）
    /// - Returns: 文件大小，文件不存在时返回 0
    func modelFileSize() -> UInt64
    
    /// 开始内存压力监控，必要时自动卸载模型
    func startMemoryMonitoring()
}

// MARK: - ModelManager Implementation

/// 模型管理器实现
/// 管理 Gemma 4 E4B-it 模型的生命周期，包括文件检查、加载、卸载和内存监控
final class ModelManager: ModelManagerProtocol {
    
    // MARK: - Constants
    
    /// 模型文件名
    static let modelFileName = "gemma-4-e4b-it.task"
    
    /// 模型存储目录名
    static let modelDirectoryName = "Models"
    
    /// 应用支持目录名
    static let appSupportDirectoryName = "MeetingTranscription"
    
    /// 加载模型所需的最小可用内存（2.5GB）
    static let minimumMemoryForLoading: UInt64 = 2_500_000_000
    
    /// 拒绝新推理任务的内存阈值（500MB）
    static let memoryWarningThreshold: UInt64 = 500_000_000
    
    /// 空闲自动卸载时间（60 秒）
    static let idleUnloadInterval: TimeInterval = 60.0
    
    // MARK: - Properties
    
    /// 当前模型状态
    private(set) var modelState: ModelState = .notDownloaded
    
    /// 当前模型内存占用（字节）
    private(set) var memoryUsage: UInt64 = 0
    
    /// 模型文件完整路径
    private let modelFilePath: String
    
    /// 内存监控定时器
    private var memoryMonitorTimer: Timer?
    
    /// 空闲卸载定时器
    private var idleUnloadTimer: Timer?
    
    /// 标记模型是否正在被使用（推理中）
    private var isInferring: Bool = false
    
    /// 标记内存监控是否已启动
    private var isMemoryMonitoringActive: Bool = false
    
    /// 内存不足标记，当可用内存 < 500MB 时为 true
    private(set) var isMemoryConstrained: Bool = false
    
    /// 文件管理器（可注入用于测试）
    private let fileManager: FileManager
    
    // MARK: - Initialization
    
    /// 初始化模型管理器
    /// - Parameter fileManager: 文件管理器实例，默认使用系统默认实例
    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.modelFilePath = Self.resolveModelFilePath(fileManager: fileManager)
        
        // 根据模型文件是否存在设置初始状态
        if fileManager.fileExists(atPath: modelFilePath) {
            modelState = .ready
        } else {
            modelState = .notDownloaded
        }
    }
    
    // MARK: - ModelManagerProtocol
    
    func isModelAvailable() -> Bool {
        return fileManager.fileExists(atPath: modelFilePath)
    }
    
    func modelFileSize() -> UInt64 {
        guard let attributes = try? fileManager.attributesOfItem(atPath: modelFilePath),
              let fileSize = attributes[.size] as? UInt64 else {
            return 0
        }
        return fileSize
    }
    
    func loadModel() async throws {
        // 1. 验证模型文件存在
        guard isModelAvailable() else {
            modelState = .error(AppError.modelNotFound)
            throw AppError.modelNotFound
        }
        
        // 2. 检查可用内存（需要至少 2.5GB 空闲）
        let availableMemory = Self.availableMemory()
        guard availableMemory >= Self.minimumMemoryForLoading else {
            let error = AppError.modelLoadFailed(
                underlying: NSError(
                    domain: "ModelManager",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "可用内存不足，需要至少 2.5GB，当前可用 \(availableMemory / 1_000_000_000)GB"]
                )
            )
            modelState = .error(error)
            throw error
        }
        
        // 3. 更新状态为加载中
        modelState = .loading
        
        do {
            // 4. 通过 LiteRT-LM C API 初始化引擎（占位实现）
            // 注意：实际 LiteRT-LM SDK 不可用时，此处为协议占位
            // 真实实现需要调用 LiteRT-LM C API 加载 .task 文件
            try await initializeEngine()
            
            // 5. 更新状态和内存占用
            modelState = .loaded
            memoryUsage = estimateModelMemoryUsage()
            
            // 6. 重置空闲计时器
            resetIdleTimer()
            
        } catch {
            let loadError = AppError.modelLoadFailed(underlying: error)
            modelState = .error(loadError)
            throw loadError
        }
    }
    
    func unloadModel() {
        guard modelState == .loaded || modelState == .loading else {
            return
        }
        
        // 释放引擎资源（占位实现）
        releaseEngine()
        
        // 更新状态
        modelState = .ready
        memoryUsage = 0
        isInferring = false
        
        // 停止空闲计时器
        invalidateIdleTimer()
    }
    
    func startMemoryMonitoring() {
        guard !isMemoryMonitoringActive else { return }
        isMemoryMonitoringActive = true
        
        // 注册内存警告通知
        #if canImport(UIKit)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(didReceiveMemoryWarning),
            name: UIApplication.didReceiveMemoryWarningNotification,
            object: nil
        )
        #endif
        
        // 启动定期内存检查定时器（每 5 秒检查一次）
        memoryMonitorTimer = Timer.scheduledTimer(
            withTimeInterval: 5.0,
            repeats: true
        ) { [weak self] _ in
            self?.checkMemoryPressure()
        }
    }
    
    // MARK: - Inference Lifecycle
    
    /// 标记推理开始，重置空闲计时器
    func markInferenceStarted() {
        isInferring = true
        invalidateIdleTimer()
    }
    
    /// 标记推理结束，启动空闲计时器
    func markInferenceEnded() {
        isInferring = false
        resetIdleTimer()
    }
    
    /// 检查当前是否可以接受新的推理任务
    /// - Returns: 如果内存充足且模型已加载则返回 true
    func canAcceptInferenceTask() -> Bool {
        guard modelState == .loaded else { return false }
        return !isMemoryConstrained
    }
    
    // MARK: - Memory Monitoring
    
    /// 获取当前系统可用内存
    /// 使用 Darwin 的 os_proc_available_memory() 获取精确的可用内存值
    static func availableMemory() -> UInt64 {
        return os_proc_available_memory()
    }
    
    /// 检查内存压力状态
    private func checkMemoryPressure() {
        let available = Self.availableMemory()
        isMemoryConstrained = available < Self.memoryWarningThreshold
        
        // 如果可用内存极低且模型已加载且不在推理中，自动卸载
        if isMemoryConstrained && modelState == .loaded && !isInferring {
            unloadModel()
        }
    }
    
    /// 收到系统内存警告时的处理
    @objc private func didReceiveMemoryWarning() {
        // 收到内存警告时立即卸载模型（无论是否在推理中）
        if modelState == .loaded {
            unloadModel()
        }
    }
    
    // MARK: - Idle Timer
    
    /// 重置空闲卸载计时器
    private func resetIdleTimer() {
        invalidateIdleTimer()
        
        idleUnloadTimer = Timer.scheduledTimer(
            withTimeInterval: Self.idleUnloadInterval,
            repeats: false
        ) { [weak self] _ in
            self?.handleIdleTimeout()
        }
    }
    
    /// 停止空闲卸载计时器
    private func invalidateIdleTimer() {
        idleUnloadTimer?.invalidate()
        idleUnloadTimer = nil
    }
    
    /// 空闲超时处理：自动卸载模型
    private func handleIdleTimeout() {
        guard modelState == .loaded, !isInferring else { return }
        unloadModel()
    }
    
    // MARK: - Engine Management (Placeholder)
    
    /// 初始化 LiteRT-LM 引擎（占位实现）
    /// 实际实现需要调用 LiteRT-LM C API 加载 .task 模型文件
    private func initializeEngine() async throws {
        // 占位：模拟模型加载过程
        // 真实实现示例：
        // let engine = try LiteRTLMEngine(modelPath: modelFilePath, config: .default)
        // self.engine = engine
        
        // 验证模型文件可读
        guard fileManager.isReadableFile(atPath: modelFilePath) else {
            throw NSError(
                domain: "ModelManager",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "模型文件不可读"]
            )
        }
    }
    
    /// 释放 LiteRT-LM 引擎资源（占位实现）
    private func releaseEngine() {
        // 占位：释放引擎资源
        // 真实实现示例：
        // engine?.close()
        // engine = nil
    }
    
    /// 估算模型加载后的内存占用
    /// - Returns: 估算的内存占用字节数
    private func estimateModelMemoryUsage() -> UInt64 {
        // 模型文件大小约等于内存占用（INT4 量化模型）
        // 实际运行时还需要额外的推理缓冲区内存
        let fileSize = modelFileSize()
        // 估算额外 20% 的推理缓冲区开销
        return fileSize + (fileSize / 5)
    }
    
    // MARK: - Path Resolution
    
    /// 解析模型文件的完整路径
    /// 模型存储在 Application Support/MeetingTranscription/Models/ 目录下
    private static func resolveModelFilePath(fileManager: FileManager) -> String {
        let appSupportURL: URL
        
        if let url = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            appSupportURL = url
        } else {
            // Fallback: 使用 Documents 目录
            appSupportURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        }
        
        let modelDirectoryURL = appSupportURL
            .appendingPathComponent(appSupportDirectoryName)
            .appendingPathComponent(modelDirectoryName)
        
        // 确保目录存在
        try? fileManager.createDirectory(
            at: modelDirectoryURL,
            withIntermediateDirectories: true,
            attributes: nil
        )
        
        return modelDirectoryURL
            .appendingPathComponent(modelFileName)
            .path
    }
    
    // MARK: - Cleanup
    
    deinit {
        memoryMonitorTimer?.invalidate()
        idleUnloadTimer?.invalidate()
        
        #if canImport(UIKit)
        NotificationCenter.default.removeObserver(self)
        #endif
    }
}
