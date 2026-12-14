// * Copyright © 2026  CHENXX & CHENXX.ORG. All rights reserved.
// * CHENXX.ORG 版权所有，全球范围内保留所有权利。
// * 项目名称：MarkdownViewer（墨阅）
// * 开发人员：Chen Xinxing（陈新兴）
// * 创建日期：2026
// *
// * Licensed under the MIT License.
// * See the LICENSE file in the project root for full license text.

import AppKit
import Foundation
import SwiftUI

// MARK: - Preview Themes

/// 专业出版级主题预设（灵感源自 nocokit 等专业排版与排版设计系统）
public struct PreviewThemeDefinition: Identifiable, Sendable {
    public let id: String
    public let nameZh: String
    public let nameEn: String
    public let primaryColor: String
    public let primaryLight: String
    public let primaryDark: String
    public let secondaryColor: String
    public let accentColor: String
    public let bgPage: String
    public let textColor: String
    public let headingColor: String
    public let borderColor: String
    public let codeBg: String
    public let isDark: Bool

    public var displayName: String {
        Locale.current.language.languageCode?.identifier.starts(with: "zh") == true ? nameZh : nameEn
    }

    public var previewColor: Color {
        Color(hex: primaryColor)
    }

    public var cssVariables: [String: String] {
        [
            "--text-primary": textColor,
            "--text-secondary": secondaryColor,
            "--bg-primary": bgPage,
            "--bg-code": codeBg,
            "--bg-blockquote": primaryLight,
            "--border-color": borderColor,
            "--accent-color": primaryColor,
            "--accent-hover": primaryDark,
            "--heading-color": headingColor,
            "--code-color": primaryDark,
            "--link-color": primaryColor,
            "--theme-primary": primaryColor,
            "--theme-primary-light": primaryLight,
            "--theme-primary-dark": primaryDark,
            "--theme-secondary": secondaryColor,
            "--theme-accent": accentColor
        ]
    }
}

public enum PreviewThemes {
    public static let allThemes: [PreviewThemeDefinition] = [
        PreviewThemeDefinition(
            id: "emerald",
            nameZh: "翡翠林境",
            nameEn: "Emerald Forest",
            primaryColor: "#059669",
            primaryLight: "#ecfdf5",
            primaryDark: "#047857",
            secondaryColor: "#10b981",
            accentColor: "#0d9488",
            bgPage: "#ffffff",
            textColor: "#1e293b",
            headingColor: "#0f172a",
            borderColor: "#e2e8f0",
            codeBg: "#f8fafc",
            isDark: false
        ),
        PreviewThemeDefinition(
            id: "slate",
            nameZh: "商务行政",
            nameEn: "Executive Slate",
            primaryColor: "#1e293b",
            primaryLight: "#f1f5f9",
            primaryDark: "#0f172a",
            secondaryColor: "#475569",
            accentColor: "#2563eb",
            bgPage: "#ffffff",
            textColor: "#334155",
            headingColor: "#0f172a",
            borderColor: "#e2e8f0",
            codeBg: "#f8fafc",
            isDark: false
        ),
        PreviewThemeDefinition(
            id: "royal-blue",
            nameZh: "皇家宝蓝",
            nameEn: "Royal Cobalt",
            primaryColor: "#2563eb",
            primaryLight: "#eff6ff",
            primaryDark: "#1d4ed8",
            secondaryColor: "#3b82f6",
            accentColor: "#0284c7",
            bgPage: "#ffffff",
            textColor: "#1e293b",
            headingColor: "#1e3a8a",
            borderColor: "#e2e8f0",
            codeBg: "#f0f7ff",
            isDark: false
        ),
        PreviewThemeDefinition(
            id: "amber",
            nameZh: "暖调琥珀",
            nameEn: "Warm Amber",
            primaryColor: "#b45309",
            primaryLight: "#fffbeb",
            primaryDark: "#92400e",
            secondaryColor: "#d97706",
            accentColor: "#78350f",
            bgPage: "#ffffff",
            textColor: "#292524",
            headingColor: "#451a03",
            borderColor: "#e7e5e4",
            codeBg: "#fafaf9",
            isDark: false
        ),
        PreviewThemeDefinition(
            id: "crimson",
            nameZh: "绯红晚霞",
            nameEn: "Crimson Wine",
            primaryColor: "#e11d48",
            primaryLight: "#fff1f2",
            primaryDark: "#be123c",
            secondaryColor: "#f43f5e",
            accentColor: "#881337",
            bgPage: "#ffffff",
            textColor: "#1f2937",
            headingColor: "#881337",
            borderColor: "#fecdd3",
            codeBg: "#fff1f2",
            isDark: false
        ),
        PreviewThemeDefinition(
            id: "teal",
            nameZh: "幽谷深青",
            nameEn: "Deep Teal",
            primaryColor: "#0f766e",
            primaryLight: "#f0fdfa",
            primaryDark: "#115e59",
            secondaryColor: "#14b8a6",
            accentColor: "#042f2e",
            bgPage: "#ffffff",
            textColor: "#1e293b",
            headingColor: "#134e4a",
            borderColor: "#ccfbf1",
            codeBg: "#f0fdfa",
            isDark: false
        ),
        PreviewThemeDefinition(
            id: "indigo",
            nameZh: "现代靛青",
            nameEn: "Modern Indigo",
            primaryColor: "#4f46e5",
            primaryLight: "#eef2ff",
            primaryDark: "#4338ca",
            secondaryColor: "#6366f1",
            accentColor: "#312e81",
            bgPage: "#ffffff",
            textColor: "#1e293b",
            headingColor: "#312e81",
            borderColor: "#e0e7ff",
            codeBg: "#f5f7ff",
            isDark: false
        ),
        PreviewThemeDefinition(
            id: "monochrome",
            nameZh: "极简素黑",
            nameEn: "Pure Monochrome",
            primaryColor: "#18181b",
            primaryLight: "#f4f4f5",
            primaryDark: "#09090b",
            secondaryColor: "#52525b",
            accentColor: "#27272a",
            bgPage: "#ffffff",
            textColor: "#27272a",
            headingColor: "#09090b",
            borderColor: "#e4e4e7",
            codeBg: "#f4f4f5",
            isDark: false
        ),
        PreviewThemeDefinition(
            id: "dark",
            nameZh: "极夜深黑",
            nameEn: "Midnight Dark",
            primaryColor: "#38bdf8",
            primaryLight: "#1e293b",
            primaryDark: "#0284c7",
            secondaryColor: "#94a3b8",
            accentColor: "#22d3ee",
            bgPage: "#0f172a",
            textColor: "#f1f5f9",
            headingColor: "#f8fafc",
            borderColor: "#334155",
            codeBg: "#1e293b",
            isDark: true
        )
    ]

    public static func theme(for id: String) -> PreviewThemeDefinition {
        // 兼容原有的 light / sepia / ocean 等历史配置
        switch id {
        case "light":
            return allThemes.first { $0.id == "slate" }!
        case "sepia":
            return allThemes.first { $0.id == "amber" }!
        case "ocean":
            return allThemes.first { $0.id == "teal" }!
        default:
            return allThemes.first { $0.id == id } ?? allThemes[0]
        }
    }

    /// 统一生成排版主题、字体与字号行高的注入 CSS（供 Preview 与 DOCX 导出共享）
    public static func typographyCSS(themeID: String, fontFamily: String, fontSize: Double, lineHeight: Double) -> String {
        let themeDef = theme(for: themeID)
        let fontFamilyCSS = switch fontFamily {
        case "SF Mono", "JetBrains Mono":
            "\"JetBrains Mono\", \"SF Mono\", Menlo, monospace"
        case "New York", "Serif":
            "\"New York\", \"Songti SC\", Georgia, serif"
        default:
            "system-ui, -apple-system, BlinkMacSystemFont, \"SF Pro Text\", sans-serif"
        }

        var rules = themeDef.cssVariables.map { "\($0.key): \($0.value);" }.joined(separator: " ")
        rules += " --font-family-base: \(fontFamilyCSS);"
        rules += " --font-size-base: \(fontSize)px;"
        rules += " --line-height-base: \(lineHeight);"

        return """
        :root { \(rules) }
        body {
            font-family: var(--font-family-base) !important;
            font-size: var(--font-size-base) !important;
            line-height: var(--line-height-base) !important;
            color: var(--text-primary) !important;
            background-color: var(--bg-primary) !important;
        }
        """
    }
}

private extension Color {
    init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&int)
        let r, g, b: UInt64
        switch clean.count {
        case 3: // RGB (12-bit)
            (r, g, b) = ((int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: // RGB (24-bit)
            (r, g, b) = (int >> 16, int >> 8 & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (0, 0, 0)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: 1
        )
    }
}
