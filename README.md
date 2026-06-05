# MeetingTranscription - 会议录音与 AI 助手

一款纯 iPhone 端会议录音与 AI 助手应用（iOS 原生，Swift/SwiftUI）。

## 功能特性

- 一键录音，支持后台录音
- 基于 Gemma 4 E4B-it 模型的设备端实时转录
- AI 智能会议总结（结构化输出）
- 说话人识别
- 多格式导出（PDF/DocX/Markdown/纯文本）
- 全部 AI 处理在 iPhone 本地离线完成

## 系统要求

- iPhone 12 或更新机型（A14 Bionic 及以上芯片）
- iOS 16.0+
- 3GB 以上可用存储空间（用于 AI 模型文件）

## 项目结构

```
MeetingTranscription/
├── MeetingTranscription.xcodeproj/    # Xcode 项目文件
├── MeetingTranscription/              # 主应用源码
│   ├── App/                           # 应用入口
│   ├── Models/                        # SwiftData 数据模型
│   ├── Services/                      # 业务服务层
│   ├── Views/                         # SwiftUI 视图
│   ├── AI/                            # AI 引擎层
│   ├── Utils/                         # 工具类
│   └── Resources/                     # 资源文件（Info.plist, Assets）
├── MeetingTranscriptionTests/         # 单元测试和属性测试
└── Package.swift                      # SPM 依赖配置（SwiftCheck）
```

## 依赖

- **SwiftCheck** (0.12.0+) - 属性测试框架，通过 Swift Package Manager 集成

## 开发环境

- Xcode 15.0+
- Swift 5.9+
- iOS 16.0 Deployment Target

## 开始使用

1. 在 macOS 上使用 Xcode 打开 `MeetingTranscription.xcodeproj`
2. 等待 SPM 自动解析 SwiftCheck 依赖
3. 选择 iPhone 模拟器或真机目标
4. 按 Cmd+R 运行项目

## 权限说明

- **麦克风权限**：用于录制会议音频
- **后台音频**：支持 App 在后台时继续录音
- **后台处理**：支持后台执行 AI 转录和总结任务
