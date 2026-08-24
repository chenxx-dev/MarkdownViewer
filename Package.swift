// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "MarkdownViewer",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(
            url: "https://github.com/swiftlang/swift-markdown.git",
            .upToNextMinor(from: "0.8.0")
        )
    ],
    targets: [
        .executableTarget(
            name: "MarkdownViewer",
            dependencies: [
                .product(name: "Markdown", package: "swift-markdown")
            ],
            path: "Sources",
            resources: [
                .process("Resources/default.css"),
                .process("Resources/mermaid.min.js"),
                .process("Resources/README.md"),
                .process("Resources/en.lproj"),
                .process("Resources/zh-Hans.lproj"),
                .copy("Resources/mathjax"),
                .copy("Resources/licenses")
            ]
        ),
        .testTarget(
            name: "MarkdownViewerTests",
            dependencies: ["MarkdownViewer"],
            path: "Tests"
        )
    ]
)
