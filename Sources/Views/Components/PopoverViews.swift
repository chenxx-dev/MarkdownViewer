// * Copyright © 2026  CHENXX & CHENXX.ORG. All rights reserved.
// * CHENXX.ORG 版权所有，全球范围内保留所有权利。
// * 项目名称：MarkdownViewer（墨阅）
// * 开发人员：Chen Xinxing（陈新兴）
// * 创建日期：2026
// *
// * Licensed under the MIT License.
// * See the LICENSE file in the project root for full license text.

import SwiftUI
import AppKit

/// 专业排版与字体微调弹窗（对齐出版级与 nocokit 排版理念）
struct TypographyPopoverView: View {
    @AppStorage("editorFontSize") private var editorFontSize: Double = 15.0
    @AppStorage("editorFontFamily") private var editorFontFamily: String = "SF Pro"
    @AppStorage("editorLineHeight") private var editorLineHeight: Double = 1.6
    @AppStorage("previewTheme") private var previewTheme: String = "emerald"

    private let themes = PreviewThemes.allThemes

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(String(localized: "typography.title", bundle: .appResources))
                    .font(.headline)
                Spacer()
                Text(selectedThemeName)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(.accentColor)
            }
            .padding(.bottom, 2)

            // Themes Grid (8+1 款专业出版级主题)
            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "typography.theme", bundle: .appResources))
                    .font(.caption)
                    .foregroundColor(.secondary)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(themes) { item in
                        ThemeButton(
                            theme: item,
                            isSelected: previewTheme == item.id,
                            onSelect: {
                                previewTheme = item.id
                            }
                        )
                    }
                }
                .padding(.vertical, 4)
            }

            Divider()

            // Font Family
            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "typography.font", bundle: .appResources))
                    .font(.caption)
                    .foregroundColor(.secondary)

                Picker("", selection: $editorFontFamily) {
                    Text(String(localized: "typography.font.sfPro", bundle: .appResources)).tag("SF Pro")
                    Text(String(localized: "typography.font.newYork", bundle: .appResources)).tag("New York")
                    Text(String(localized: "typography.font.sfMono", bundle: .appResources)).tag("SF Mono")
                    Text(String(localized: "typography.font.jetbrains", bundle: .appResources)).tag("JetBrains Mono")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            // Font Size
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(String(localized: "typography.fontSize", bundle: .appResources))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(Int(editorFontSize)) px")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(.secondary)
                }

                Slider(value: $editorFontSize, in: 12...24, step: 1.0)
            }

            // Line Height
            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "typography.lineHeight", bundle: .appResources))
                    .font(.caption)
                    .foregroundColor(.secondary)

                Picker("", selection: $editorLineHeight) {
                    Text(String(localized: "typography.lineHeight.compact", bundle: .appResources)).tag(1.4)
                    Text(String(localized: "typography.lineHeight.normal", bundle: .appResources)).tag(1.6)
                    Text(String(localized: "typography.lineHeight.loose", bundle: .appResources)).tag(1.8)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        }
        .padding(16)
        .frame(width: 310)
    }

    private var selectedThemeName: String {
        themes.first { $0.id == previewTheme }?.displayName ?? "翡翠林境"
    }
}

private struct ThemeButton: View {
    let theme: PreviewThemeDefinition
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 4) {
                ZStack {
                    Circle()
                        .fill(theme.previewColor)
                        .frame(width: 26, height: 26)
                        .shadow(color: Color.black.opacity(0.12), radius: 2, x: 0, y: 1)

                    if isSelected {
                        Circle()
                            .stroke(Color.white, lineWidth: 2)
                            .frame(width: 22, height: 22)
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white)
                    }
                }
                .overlay(
                    Circle()
                        .stroke(theme.previewColor, lineWidth: isSelected ? 2.5 : 0)
                        .padding(-3)
                )

                Text(theme.displayName.split(separator: " ").first.map(String.init) ?? theme.displayName)
                    .font(.system(size: 10))
                    .foregroundColor(isSelected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }
}

/// 专业文档导出与打印配置弹窗（全方位对齐 nocokit 排版与矢量 PDF 导出标准）
struct ExportPopoverView: View {
    let commandScope: WindowCommandScope

    @State private var format: String = "pdf"
    @State private var paperSize: PDFExportOptions.PaperSize = .a4
    @State private var orientation: PDFExportOptions.Orientation = .portrait
    @State private var margin: Double = 36.0
    @State private var includeTOC: Bool = true
    @State private var applyCSS: Bool = true

    // 页眉与页脚
    @State private var showHeaderFooter: Bool = false
    @State private var headerText: String = ""
    @State private var footerText: String = ""

    // 背景水印
    @State private var enableWatermark: Bool = false
    @State private var watermarkText: String = "CONFIDENTIAL"
    @State private var watermarkOpacity: Double = 0.12

    @State private var isExporting: Bool = false
    @State private var scrollContentHeight: CGFloat = 0

    /// 导出回调：format, options, applyCSS
    let onGenerate: (String, PDFExportOptions, Bool) -> Void
    /// 原生打印回调
    let onPrint: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // 1. 顶部标题栏与格式切换
            HStack {
                Text(String(localized: "export.title", bundle: .appResources))
                    .font(.headline)
                Spacer()
                Picker("", selection: $format) {
                    Text(String(localized: "export.format.pdfVector", bundle: .appResources)).tag("pdf")
                    Text(String(localized: "export.format.docxWord", bundle: .appResources)).tag("docx")
                }
                .pickerStyle(.segmented)
                .frame(width: 140)
                .labelsHidden()
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider()

            // 2. 中间可自适应扩展与滚动设置项（绝不溢出截断）
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if format == "pdf" {
                        // 纸张尺寸与方向
                        VStack(alignment: .leading, spacing: 6) {
                            Text(String(localized: "export.paperAndOrientation", bundle: .appResources))
                                .font(.caption)
                                .foregroundColor(.secondary)

                            HStack(spacing: 8) {
                                Picker(String(localized: "export.paper", bundle: .appResources), selection: $paperSize) {
                                    ForEach(PDFExportOptions.PaperSize.allCases, id: \.self) { size in
                                        Text(size.localizedName).tag(size)
                                    }
                                }
                                .labelsHidden()

                                Picker(String(localized: "export.orientation", bundle: .appResources), selection: $orientation) {
                                    ForEach(PDFExportOptions.Orientation.allCases, id: \.self) { o in
                                        Text(o.localizedName).tag(o)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 85)
                            }
                        }

                        // 页边距
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(String(localized: "export.margin", bundle: .appResources))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text("\(Int(margin)) pt (\(Int(margin * 0.3527)) mm)")
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }

                            HStack(spacing: 6) {
                                Slider(value: $margin, in: 12...72, step: 2.0)

                                Button(String(localized: "export.margin.compact", bundle: .appResources)) { margin = 24.0 }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                Button(String(localized: "export.margin.standard", bundle: .appResources)) { margin = 36.0 }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                            }
                        }

                        // 文档开头与结尾文字（可折叠）
                        DisclosureGroup(String(localized: "export.headerFooterSection", bundle: .appResources), isExpanded: $showHeaderFooter) {
                            VStack(spacing: 6) {
                                TextField(String(localized: "export.headerTextPlaceholder", bundle: .appResources), text: $headerText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11))

                                TextField(String(localized: "export.footerTextPlaceholder", bundle: .appResources), text: $footerText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11))
                            }
                            .padding(.top, 4)
                        }
                        .font(.caption)

                        // 背景水印设置
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle(String(localized: "export.watermarkToggle", bundle: .appResources), isOn: $enableWatermark)
                                .toggleStyle(.checkbox)
                                .font(.caption)

                            if enableWatermark {
                                HStack(spacing: 8) {
                                    TextField(String(localized: "export.watermarkPlaceholder", bundle: .appResources), text: $watermarkText)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: 11))

                                    HStack(spacing: 2) {
                                        Text("\(Int(watermarkOpacity * 100))%")
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundColor(.secondary)
                                            .frame(width: 28)
                                        Slider(value: $watermarkOpacity, in: 0.05...0.4, step: 0.01)
                                            .frame(width: 50)
                                    }
                                }
                            }
                        }
                    }

                    // 通用选项
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(String(localized: "export.includeTOC", bundle: .appResources), isOn: $includeTOC)
                        if format == "docx" {
                            Toggle(String(localized: "export.applyCSS", bundle: .appResources), isOn: $applyCSS)
                        }
                    }
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                }
                .padding(16)
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear {
                                scrollContentHeight = geo.size.height
                            }
                            .onChange(of: geo.size.height) { _, newH in
                                scrollContentHeight = newH
                            }
                    }
                )
            }
            .frame(height: scrollContentHeight > 0 ? min(scrollContentHeight, 430) : nil)

            Divider()

            // 3. 固定吸底操作按钮栏（永远位于弹窗底部，绝不被截断）
            HStack(spacing: 8) {
                if format == "pdf" {
                    // 系统打印按钮
                    Button {
                        onPrint()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "printer.fill")
                            Text(String(localized: "export.printButton", bundle: .appResources))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }

                // 导出生成按钮
                Button {
                    isExporting = true
                    let options = PDFExportOptions(
                        paperSize: paperSize,
                        orientation: orientation,
                        margin: margin,
                        includeTOC: includeTOC,
                        headerText: headerText,
                        footerText: footerText,
                        enableWatermark: enableWatermark,
                        watermarkText: watermarkText,
                        watermarkOpacity: watermarkOpacity
                    )
                    onGenerate(format, options, applyCSS)
                } label: {
                    HStack(spacing: 4) {
                        if isExporting {
                            ProgressView()
                                .scaleEffect(0.6)
                                .frame(width: 14, height: 14)
                        } else {
                            Image(systemName: "arrow.down.doc.fill")
                        }
                        Text(format == "pdf" ? String(localized: "export.generatePDF", bundle: .appResources) : String(localized: "export.generate", bundle: .appResources))
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .foregroundColor(.white)
                    .padding(.vertical, 7)
                    .background(Color.accentColor)
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)
                .disabled(isExporting)
            }
            .padding(14)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
        }
        .frame(width: 330)
        .dynamicPopoverWindowResize()
        .onReceive(NotificationCenter.default.publisher(for: .exportDidFinish)) { notification in
            guard notification.object as? WindowCommandScope === commandScope else { return }
            isExporting = false
        }
    }
}

// MARK: - 动态弹窗窗口自适应扩展 (针对 macOS NSPopover 内容动态展开不自动扩展的系统性优化)
extension View {
    func dynamicPopoverWindowResize() -> some View {
        background(
            GeometryReader { geo in
                PopoverWindowResizeHelper(targetHeight: geo.size.height)
            }
        )
    }
}

private struct PopoverWindowResizeHelper: NSViewRepresentable {
    let targetHeight: CGFloat

    func makeNSView(context: Context) -> ResizeHelperNSView { ResizeHelperNSView() }
    func updateNSView(_ nsView: ResizeHelperNSView, context: Context) {
        nsView.adjust(to: targetHeight)
    }

    final class ResizeHelperNSView: NSView {
        private var lastHeight: CGFloat = 0

        func adjust(to height: CGFloat) {
            guard height > 100, abs(height - lastHeight) > 1.0 else { return }
            let previous = lastHeight
            lastHeight = height
            guard previous > 100 else { return }

            DispatchQueue.main.async { [weak self] in
                guard let window = self?.window else { return }
                let delta = height - previous
                var frame = window.frame
                frame.size.height += delta
                frame.origin.y -= delta
                window.setFrame(frame, display: true, animate: true)
            }
        }
    }
}
