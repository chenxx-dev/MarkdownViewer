// * Copyright © 2026  CHENXX & CHENXX.ORG. All rights reserved.
// * CHENXX.ORG 版权所有，全球范围内保留所有权利。
// * 项目名称：MarkdownViewer（墨阅）
// * 开发人员：Chen Xinxing（陈新兴）
// * 创建日期：2026
// *
// * Licensed under the MIT License.
// * See the LICENSE file in the project root for full license text.

import Foundation
import UniformTypeIdentifiers

struct DocumentExportOptions {
    let includeTOC: Bool
    let applyCSS: Bool
}

enum DocumentExportService {
    static func docxContentType() -> UTType? {
        if let type = UTType(filenameExtension: "docx") {
            return type
        }
        return UTType("org.openxmlformats.wordprocessingml.document")
    }

    @MainActor
    static func exportDocx(
        viewModel: DocumentViewModel,
        to url: URL,
        options: DocumentExportOptions,
        renderedBodyHTML: String? = nil
    ) async throws {
        let bodyHTML = renderedBodyHTML ?? viewModel.renderedHTML
        let themeVars = switch UserDefaults.standard.string(forKey: "previewTheme") ?? "light" {
        case "dark": PreviewThemes.darkVars
        case "sepia": PreviewThemes.sepiaVars
        case "ocean": PreviewThemes.oceanVars
        default: PreviewThemes.lightVars
        }

        let fontFamily = UserDefaults.standard.string(forKey: "editorFontFamily") ?? "SF Pro"
        let fontSize = UserDefaults.standard.double(forKey: "editorFontSize")
        let editorFontSize = fontSize > 0 ? fontSize : 15.0
        let lineHeight = UserDefaults.standard.double(forKey: "editorLineHeight")
        let editorLineHeight = lineHeight > 0 ? lineHeight : 1.6

        let fontFamilyCSS = switch fontFamily {
        case "SF Mono": "ui-monospace, monospace"
        case "New York": "Georgia, serif"
        default: "system-ui, -apple-system, sans-serif"
        }

        var rules = themeVars.map { "\($0.key): \($0.value);" }.joined(separator: " ")
        rules += " --font-family-base: \(fontFamilyCSS);"
        rules += " --font-size-base: \(editorFontSize)px;"
        rules += " --line-height-base: \(editorLineHeight);"

        let cssString = options.applyCSS ? cssForDocumentExport(viewModel.previewCSS) : ""
        let tocTitle = String(localized: "outline.title", bundle: .appResources)
        let tocHTML = options.includeTOC
            ? WebPreview.buildExportTOCHTML(
                headings: viewModel.headings,
                fallbackHTML: bodyHTML,
                tocTitle: tocTitle
            )
            : ""
        let tocSection = tocHTML.isEmpty ? "" : "<nav class=\"export-toc\">\(tocHTML)</nav>"

        let exportHTML = """
        <!DOCTYPE html>
        <html>
        <head>
            <meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline';">
            <style>
            :root { \(rules) }
            body {
                font-family: var(--font-family-base) !important;
                font-size: var(--font-size-base) !important;
                line-height: var(--line-height-base) !important;
                color: var(--text-primary) !important;
                background-color: var(--bg-primary) !important;
                padding: 2em;
                max-width: 800px;
                margin: 0 auto;
            }
            .export-toc {
                margin-bottom: 2em;
                page-break-after: always;
            }
            .export-toc ul {
                list-style: none;
                padding-left: 0;
                margin: 0;
            }
            .export-toc li {
                line-height: 1.6;
            }
            .export-toc a {
                color: inherit;
                text-decoration: none;
            }
            blockquote {
                border-left: 3px solid #d2d2d7 !important;
                margin-left: 12pt !important;
                padding-left: 10pt !important;
                color: #6e6e73 !important;
                mso-border-left-alt: 3.0pt solid #d2d2d7 !important;
            }
            table {
                border-collapse: collapse !important;
                mso-table-lspace: 2.25pt !important;
                mso-table-rspace: 2.25pt !important;
            }
            th, td {
                border: 1px solid #d2d2d7 !important;
                padding: 6pt !important;
            }
            \(cssString)
            </style>
        </head>
        <body>
            <article class="markdown-body">
            \(tocSection)
            \(bodyHTML)
            </article>
        </body>
        </html>
        """

        try await Task.detached(priority: .utility) {
            try convertHTMLToDocx(exportHTML, destinationURL: url)
        }.value
    }

    /// 使用系统自带转换器在子进程中完成 HTML → DOCX，避免 AppKit HTML 导入器阻塞主线程。
    nonisolated private static func convertHTMLToDocx(
        _ html: String,
        destinationURL: URL
    ) throws {
        guard let htmlData = html.data(using: .utf8) else {
            throw ExportError.invalidHTML
        }

        let temporaryURL = destinationURL
            .deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString).docx")
        defer { try? FileManager.default.removeItem(at: temporaryURL) }

        let process = Process()
        let standardInput = Pipe()
        let standardError = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
        process.arguments = [
            "-convert", "docx",
            "-format", "html",
            "-encoding", "UTF-8",
            "-stdin",
            "-output", temporaryURL.path
        ]
        process.standardInput = standardInput
        process.standardOutput = FileHandle.nullDevice
        process.standardError = standardError

        try process.run()
        standardInput.fileHandleForWriting.write(htmlData)
        try standardInput.fileHandleForWriting.close()
        let errorData = standardError.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0,
              FileManager.default.fileExists(atPath: temporaryURL.path) else {
            let detail = String(data: errorData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw ExportError.conversionFailed(detail ?? "textutil exited with status \(process.terminationStatus)")
        }

        let data = try Data(contentsOf: temporaryURL, options: .mappedIfSafe)
        try data.write(to: destinationURL, options: .atomic)
    }

    /// 阻止自定义 CSS 突破 style 节点，并禁止导出器同步访问外部资源。
    nonisolated static func cssForDocumentExport(_ css: String) -> String {
        let withoutComments = css.replacingOccurrences(
            of: #"/\*[\s\S]*?\*/"#,
            with: "",
            options: .regularExpression
        )
        let withoutImports = withoutComments.replacingOccurrences(
            of: #"@import\s+[^;]+;"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        let withoutURLs = withoutImports.replacingOccurrences(
            of: #"url\s*\([^)]*\)"#,
            with: "none",
            options: [.regularExpression, .caseInsensitive]
        )
        return withoutURLs.replacingOccurrences(
            of: "</style",
            with: #"<\/style"#,
            options: .caseInsensitive
        )
    }

    enum ExportError: LocalizedError {
        case invalidHTML
        case unsupportedFormat
        case conversionFailed(String)

        var errorDescription: String? {
            switch self {
            case .invalidHTML:
                return String(localized: "export.failed", bundle: .appResources)
            case .unsupportedFormat:
                return String(localized: "export.failed", bundle: .appResources)
            case .conversionFailed(let detail):
                return String(localized: "export.failed", bundle: .appResources) + ": " + detail
            }
        }
    }
}
