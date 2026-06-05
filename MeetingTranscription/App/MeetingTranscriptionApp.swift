import SwiftUI
import SwiftData

/// 会议录音与 AI 助手应用入口
/// 使用 SwiftUI lifecycle，目标平台 iOS 16.0+
///
/// 职责：
/// - 配置 ModelContainer（SwiftData 加密存储）
/// - 注册后台任务（SummaryService）
/// - 启动热管理监控
/// - 设备兼容性检查（A14 Bionic 以上）
/// - 首次启动模型下载引导
/// - 冷启动优化（3 秒内显示主界面）
@main
struct MeetingTranscriptionApp: App {
    let modelContainer: ModelContainer

    /// 模型管理器（延迟初始化，不阻塞启动）
    private let modelManager = ModelManager()

    init() {
        // 配置 ModelContainer（使用 NSFileProtectionComplete 加密）
        do {
            modelContainer = try ModelContainerConfig.createContainer()
        } catch {
            fatalError("Failed to create ModelContainer: \(error.localizedDescription)")
        }

        // 注册后台任务（总结生成）
        SummaryService.registerBackgroundTask()

        // 启动热管理和电量监控
        ThermalMonitor.shared.startMonitoring()
    }

    var body: some Scene {
        WindowGroup {
            RootView(modelManager: modelManager)
        }
        .modelContainer(modelContainer)
    }
}

// MARK: - RootView

/// 根视图：负责设备兼容性检查和模型下载引导
/// 确保冷启动 3 秒内显示主界面（模型加载延迟到使用时）
struct RootView: View {

    let modelManager: ModelManager

    /// 设备是否兼容（arm64 + 足够存储）
    @State private var isDeviceCompatible: Bool = true

    /// 不兼容原因
    @State private var incompatibilityReason: String = ""

    /// 是否需要显示模型下载引导
    @State private var showModelDownload: Bool = false

    /// 是否已完成首次兼容性检查
    @State private var hasCheckedCompatibility: Bool = false

    var body: some View {
        Group {
            if !hasCheckedCompatibility {
                // 启动占位（极短暂，几乎不可见）
                launchPlaceholder
            } else if !isDeviceCompatible {
                // 设备不兼容提示
                DeviceIncompatibleView(reason: incompatibilityReason)
            } else if showModelDownload {
                // 模型下载引导
                ModelDownloadView(
                    modelManager: modelManager,
                    onDismiss: { showModelDownload = false }
                )
            } else {
                // 主界面 TabView
                MainTabView()
            }
        }
        .task {
            performCompatibilityCheck()
        }
    }

    /// 启动占位视图（保证冷启动快速显示）
    private var launchPlaceholder: some View {
        VStack(spacing: 16) {
            Image(systemName: "mic.circle.fill")
                .font(.system(size: 64))
                .foregroundColor(.accentColor)
            Text("会议录音助手")
                .font(.title2)
                .fontWeight(.medium)
        }
    }

    /// 执行设备兼容性检查
    private func performCompatibilityCheck() {
        // 检查 arm64 架构（A14 Bionic 及以上）
        #if !targetEnvironment(simulator)
        var systemInfo = utsname()
        uname(&systemInfo)
        let machine = withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                String(cString: $0)
            }
        }

        // iPhone 12 系列及以上（iPhone13,x 对应 iPhone 12 系列）
        // 简化检查：arm64 设备 + iOS 16+ 基本满足要求
        // 实际生产中可通过 machine identifier 精确判断
        if !isARM64Device(machine: machine) {
            isDeviceCompatible = false
            incompatibilityReason = "当前设备不支持。本应用需要 iPhone 12 或更新机型（搭载 A14 Bionic 及以上芯片）。"
            hasCheckedCompatibility = true
            return
        }
        #endif

        // 检查可用存储空间（至少 3GB 用于模型文件）
        let availableStorage = getAvailableStorageSpace()
        let minimumStorage: UInt64 = 3_000_000_000 // 3GB

        if availableStorage < minimumStorage && !modelManager.isModelAvailable() {
            isDeviceCompatible = false
            incompatibilityReason = "存储空间不足。本应用需要至少 3GB 可用空间存放 AI 模型文件。当前可用空间：\(availableStorage / 1_000_000_000)GB。"
            hasCheckedCompatibility = true
            return
        }

        // 设备兼容，检查模型是否需要下载
        isDeviceCompatible = true
        showModelDownload = !modelManager.isModelAvailable()
        hasCheckedCompatibility = true
    }

    /// 检查是否为 arm64 设备（iPhone 12+ 对应 A14 Bionic）
    private func isARM64Device(machine: String) -> Bool {
        // arm64 架构检查 - 所有 A14+ 设备都是 arm64
        // iPhone12 = iPhone13,x; iPhone13 = iPhone14,x; etc.
        // 通过检查 machine identifier 的数字部分判断
        if machine.hasPrefix("iPhone") {
            let numberPart = machine.replacingOccurrences(of: "iPhone", with: "")
            let components = numberPart.split(separator: ",")
            if let majorVersion = components.first, let major = Int(majorVersion) {
                // iPhone13,x = iPhone 12 系列 (A14 Bionic)
                return major >= 13
            }
        }
        // 模拟器或无法识别的设备，允许通过
        return true
    }

    /// 获取设备可用存储空间（字节）
    private func getAvailableStorageSpace() -> UInt64 {
        do {
            let homeURL = URL(fileURLWithPath: NSHomeDirectory())
            let values = try homeURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            if let available = values.volumeAvailableCapacityForImportantUsage {
                return UInt64(available)
            }
        } catch {
            // 无法获取时返回一个较大值，不阻止启动
        }
        return UInt64.max
    }
}

// MARK: - MainTabView

/// 主导航 TabView
/// 4 个 Tab：录音、笔记列表、转录、导出
struct MainTabView: View {

    @State private var selectedTab: Int = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            RecordingView()
                .tabItem {
                    Label("录音", systemImage: "mic.circle.fill")
                }
                .tag(0)

            NoteListView()
                .tabItem {
                    Label("笔记", systemImage: "list.bullet.rectangle")
                }
                .tag(1)

            TranscriptView()
                .tabItem {
                    Label("转录", systemImage: "text.bubble")
                }
                .tag(2)

            ExportView()
                .tabItem {
                    Label("导出", systemImage: "square.and.arrow.up")
                }
                .tag(3)
        }
    }
}

// MARK: - DeviceIncompatibleView

/// 设备不兼容提示界面
/// 当设备不满足最低硬件要求时显示
struct DeviceIncompatibleView: View {

    let reason: String

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 56))
                .foregroundColor(.orange)

            Text("设备不兼容")
                .font(.title)
                .fontWeight(.bold)

            Text(reason)
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            VStack(alignment: .leading, spacing: 8) {
                Text("最低设备要求：")
                    .font(.headline)

                HStack(spacing: 8) {
                    Image(systemName: "cpu")
                    Text("iPhone 12 或更新机型（A14 Bionic+）")
                }
                .font(.subheadline)

                HStack(spacing: 8) {
                    Image(systemName: "internaldrive")
                    Text("3GB 以上可用存储空间")
                }
                .font(.subheadline)

                HStack(spacing: 8) {
                    Image(systemName: "gear")
                    Text("iOS 16.0 或更高版本")
                }
                .font(.subheadline)
            }
            .padding()
            .background(Color(.systemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 32)

            Spacer()
        }
    }
}

// MARK: - Preview

#Preview("Main Tab View") {
    MainTabView()
}

#Preview("Device Incompatible") {
    DeviceIncompatibleView(reason: "当前设备不支持。本应用需要 iPhone 12 或更新机型。")
}
