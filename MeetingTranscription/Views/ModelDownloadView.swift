import SwiftUI

// MARK: - ModelDownloadView

/// 模型下载引导界面
/// 当 Gemma 4 E4B 模型未下载时显示，引导用户下载模型
///
/// 功能：
/// - 说明模型用途和大小（约 2-3GB）
/// - 提供"下载模型"按钮
/// - 显示下载进度
/// - 允许用户跳过（稍后下载）
struct ModelDownloadView: View {

    let modelManager: ModelManager
    let onDismiss: () -> Void

    /// 下载状态
    @State private var downloadState: DownloadState = .idle

    /// 下载进度 (0.0 - 1.0)
    @State private var downloadProgress: Double = 0

    /// 错误信息
    @State private var errorMessage: String?

    /// 是否显示错误
    @State private var showError: Bool = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 32) {
                Spacer()

                // 图标
                modelIconView

                // 标题和说明
                descriptionSection

                // 下载状态/按钮
                downloadActionSection

                Spacer()

                // 跳过按钮
                skipButton
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
            .navigationTitle("AI 模型设置")
            .navigationBarTitleDisplayMode(.inline)
            .alert("下载失败", isPresented: $showError) {
                Button("重试") {
                    startDownload()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "未知错误，请检查网络连接后重试")
            }
        }
    }

    // MARK: - Subviews

    /// 模型图标
    private var modelIconView: some View {
        ZStack {
            Circle()
                .fill(Color.accentColor.opacity(0.1))
                .frame(width: 120, height: 120)

            Image(systemName: "brain")
                .font(.system(size: 48))
                .foregroundColor(.accentColor)
        }
    }

    /// 描述区域
    private var descriptionSection: some View {
        VStack(spacing: 16) {
            Text("下载 AI 模型")
                .font(.title2)
                .fontWeight(.bold)

            Text("本应用使用 Gemma 4 E4B 模型在设备端完成语音识别和会议总结，全程离线运行，无需网络连接。")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            // 模型信息卡片
            modelInfoCard
        }
    }

    /// 模型信息卡片
    private var modelInfoCard: some View {
        VStack(spacing: 12) {
            InfoRow(icon: "internaldrive", title: "模型大小", value: "约 2-3 GB")
            InfoRow(icon: "lock.shield", title: "隐私保护", value: "全部数据本地处理")
            InfoRow(icon: "wifi.slash", title: "离线运行", value: "下载后无需网络")
            InfoRow(icon: "cpu", title: "设备要求", value: "iPhone 12 及以上")
        }
        .padding()
        .background(Color(.systemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// 下载操作区域
    private var downloadActionSection: some View {
        VStack(spacing: 16) {
            switch downloadState {
            case .idle:
                // 下载按钮
                Button(action: startDownload) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle.fill")
                        Text("下载模型")
                    }
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Color.accentColor)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }

            case .downloading:
                // 下载进度
                VStack(spacing: 12) {
                    ProgressView(value: downloadProgress)
                        .progressViewStyle(.linear)
                        .tint(.accentColor)

                    HStack {
                        Text("正在下载...")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("\(Int(downloadProgress * 100))%")
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .foregroundColor(.accentColor)
                    }
                }
                .padding(.horizontal, 8)

            case .completed:
                // 下载完成
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 40))
                        .foregroundColor(.green)

                    Text("模型下载完成")
                        .font(.headline)
                        .foregroundColor(.green)

                    Button(action: onDismiss) {
                        Text("开始使用")
                            .font(.headline)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(Color.accentColor)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
        }
    }

    /// 跳过按钮
    private var skipButton: some View {
        Group {
            if downloadState != .completed {
                Button(action: onDismiss) {
                    Text("稍后下载")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .padding(.bottom, 16)
            }
        }
    }

    // MARK: - Actions

    /// 开始下载模型（占位实现）
    private func startDownload() {
        downloadState = .downloading
        downloadProgress = 0

        // 占位：模拟下载进度
        // 实际实现需要通过 URLSession 下载模型文件
        // 或引导用户通过 AI Edge Gallery 安装模型
        Task {
            // 模拟下载进度（实际实现中替换为真实下载逻辑）
            for i in 1...100 {
                try? await Task.sleep(nanoseconds: 50_000_000) // 50ms per step
                await MainActor.run {
                    downloadProgress = Double(i) / 100.0
                }
            }
            await MainActor.run {
                downloadState = .completed
            }
        }
    }
}

// MARK: - DownloadState

/// 下载状态
private enum DownloadState {
    case idle
    case downloading
    case completed
}

// MARK: - InfoRow

/// 信息行组件
private struct InfoRow: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.body)
                .foregroundColor(.accentColor)
                .frame(width: 24)

            Text(title)
                .font(.subheadline)
                .foregroundColor(.secondary)

            Spacer()

            Text(value)
                .font(.subheadline)
                .fontWeight(.medium)
        }
    }
}

// MARK: - Preview

#Preview {
    ModelDownloadView(
        modelManager: ModelManager(),
        onDismiss: {}
    )
}
