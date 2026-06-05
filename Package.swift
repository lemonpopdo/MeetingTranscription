// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift Package Manager required to build this package.

import PackageDescription

let package = Package(
    name: "MeetingTranscription",
    platforms: [
        .iOS(.v16)
    ],
    products: [
        .library(
            name: "MeetingTranscription",
            targets: ["MeetingTranscription"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/typelift/SwiftCheck.git", from: "0.12.0"),
    ],
    targets: [
        .target(
            name: "MeetingTranscription",
            dependencies: [],
            path: "MeetingTranscription",
            exclude: [
                "Resources/Info.plist",
                "Resources/Assets.xcassets",
                "App/MeetingTranscriptionApp.swift",
            ]
        ),
        .testTarget(
            name: "MeetingTranscriptionTests",
            dependencies: [
                "MeetingTranscription",
                "SwiftCheck",
            ],
            path: "MeetingTranscriptionTests"
        ),
    ]
)
