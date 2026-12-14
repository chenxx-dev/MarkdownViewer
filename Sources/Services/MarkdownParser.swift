// * Copyright © 2026  CHENXX & CHENXX.ORG. All rights reserved.
// * CHENXX.ORG 版权所有，全球范围内保留所有权利。
// * 项目名称：MarkdownViewer（墨阅）
// * 开发人员：Chen Xinxing（陈新兴）
// * 创建日期：2026
// *
// * Licensed under the MIT License.
// * See the LICENSE file in the project root for full license text.

import Foundation
import Markdown

/// 基于 CommonMark/GFM AST 将 Markdown 安全转换为预览 HTML。
///
/// 公式并非 CommonMark/GFM 标准的一部分，因此会先由保护式扫描器提取，再交给
/// Markdown 解析器，避免 TeX 中的下划线、星号等字符被误判为 Markdown 语法。
nonisolated final class MarkdownParser: Sendable {

    /// 一次完整解析的输出。
    struct ParseResult: Sendable {
        let html: String
        let characterCount: Int
        let lineCount: Int
        let headings: [Heading]
    }

    /// 文档标题及其预览锚点。
    struct Heading: Identifiable, Sendable {
        let level: Int
        let markdownText: String
        let text: String
        let anchorID: String

        /// SwiftUI 列表使用的稳定标识，与预览中的锚点保持一致。
        var id: String { anchorID }
    }

    /// 解析完整 Markdown 文本。
    func parse(_ markdown: String) -> ParseResult {
        let frontMatter = extractFrontMatter(from: markdown)
        let normalizedMarkdown = normalizePageBreaks(in: frontMatter.markdown)
        let math = MathPreprocessor.process(normalizedMarkdown)
        let document = Document(
            parsing: math.markdown,
            options: [.disableSmartOpts, .disableSourcePosOpts]
        )

        var renderer = SafeHTMLRenderer(mathTokens: math.tokens)
        renderer.visit(document)

        var lineCount = 0
        markdown.enumerateLines { _, _ in lineCount += 1 }
        let metadataHTML = frontMatter.content.map(renderFrontMatter) ?? ""
        return ParseResult(
            html: metadataHTML + renderer.result,
            characterCount: markdown.count,
            lineCount: lineCount,
            headings: renderer.headings
        )
    }

    // MARK: - Page Break Normalization

    /// 统一将常见的分页符标记（---page-break---、[pagebreak]、\newpage、<!-- pagebreak -->）
    /// 转换为标准的 HTML 注释块，供 HTMLRenderer 渲染为实体分页元素。
    /// 具有代码围栏感知（Code Fence Aware）能力，绝不改写代码块内的文本。
    private func normalizePageBreaks(in markdown: String) -> String {
        let lines = markdown.components(separatedBy: "\n")
        var output: [String] = []
        output.reserveCapacity(lines.count)

        var activeFenceChar: Character?
        var activeFenceCount = 0

        let pageBreakPattern = #"^(?:\s*---\s*page-?break\s*---|\s*\[pagebreak\]|\s*\\newpage)\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pageBreakPattern, options: [.caseInsensitive]) else {
            return markdown
        }

        for line in lines {
            let trimmedLeading = line.drop(while: { $0 == " " })
            let leadingSpaceCount = line.count - trimmedLeading.count

            if leadingSpaceCount <= 3, let firstChar = trimmedLeading.first, firstChar == "`" || firstChar == "~" {
                let markerCount = trimmedLeading.prefix(while: { $0 == firstChar }).count
                if markerCount >= 3 {
                    if let currentFence = activeFenceChar {
                        if firstChar == currentFence && markerCount >= activeFenceCount {
                            let rest = trimmedLeading.dropFirst(markerCount).trimmingCharacters(in: .whitespaces)
                            if rest.isEmpty {
                                activeFenceChar = nil
                                activeFenceCount = 0
                            }
                        }
                    } else {
                        let rest = trimmedLeading.dropFirst(markerCount).trimmingCharacters(in: .whitespaces)
                        if firstChar == "~" || !rest.contains("`") {
                            activeFenceChar = firstChar
                            activeFenceCount = markerCount
                        }
                    }
                    output.append(line)
                    continue
                }
            }

            if activeFenceChar != nil {
                output.append(line)
            } else {
                let range = NSRange(line.startIndex..., in: line)
                if regex.firstMatch(in: line, range: range) != nil {
                    output.append("<!-- pagebreak -->")
                } else {
                    output.append(line)
                }
            }
        }

        return output.joined(separator: "\n")
    }

    // MARK: - Front Matter

    /// 只提取具有闭合分隔符的文件头，防止未闭合元数据吞掉整篇文档。
    private func extractFrontMatter(from markdown: String) -> (content: String?, markdown: String) {
        let lines = markdown.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return (nil, markdown)
        }

        guard let closingIndex = lines.indices.dropFirst().first(where: {
            let delimiter = lines[$0].trimmingCharacters(in: .whitespaces)
            return delimiter == "---" || delimiter == "..."
        }) else {
            return (nil, markdown)
        }

        let content = lines[1..<closingIndex].joined(separator: "\n")
        let bodyStart = lines.index(after: closingIndex)
        let body = bodyStart < lines.endIndex ? lines[bodyStart...].joined(separator: "\n") : ""
        return (content.isEmpty ? nil : content, body)
    }

    /// 将 Front Matter 作为可折叠的纯文本元数据显示。
    private func renderFrontMatter(_ content: String) -> String {
        """
        <details class="front-matter">
        <summary>\(String.appLocalized("parser.metadata.summary"))</summary>
        <pre>\(HTML.escape(content))</pre>
        </details>
        """
    }
}

// MARK: - Math Protection

private extension MarkdownParser {
    /// 被保护的 TeX 公式。
    struct MathToken: Sendable {
        enum Kind: Sendable {
            case inline
            case display
        }

        let placeholder: String
        let tex: String
        let kind: Kind
    }

    /// 公式预处理结果。
    struct MathPreprocessResult: Sendable {
        let markdown: String
        let tokens: [String: MathToken]
    }

    /// 在 CommonMark 解析前识别公式，并跳过普通代码围栏与行内代码。
    struct MathPreprocessor {
        private var tokens: [String: MathToken] = [:]
        private var tokenPrefix: String

        private init(source: String) {
            var prefix = "MARKDOWNVIEWERMATHTOKEN"
            while source.contains(prefix) {
                prefix += "X"
            }
            tokenPrefix = prefix
        }

        static func process(_ source: String) -> MathPreprocessResult {
            var processor = MathPreprocessor(source: source)
            return processor.process(source)
        }

        private mutating func process(_ source: String) -> MathPreprocessResult {
            let lines = source.components(separatedBy: "\n")
            var output: [String] = []
            output.reserveCapacity(lines.count)
            var index = 0

            while index < lines.count {
                if let fence = fenceDescriptor(for: lines[index]) {
                    let end = closingFenceIndex(in: lines, after: index, opener: fence)
                    let language = fence.info
                        .split(whereSeparator: \.isWhitespace)
                        .first?
                        .lowercased() ?? ""

                    if ["math", "latex", "tex"].contains(language), let end {
                        let code = lines[(index + 1)..<end]
                            .compactMap(fence.prefix.stripping)
                            .joined(separator: "\n")
                        output.append(fence.prefix.outputPrefix + blockPlaceholder(for: code))
                        index = end + 1
                        continue
                    }

                    let finalIndex = end ?? unclosedFenceEnd(
                        in: lines,
                        after: index,
                        prefix: fence.prefix
                    )
                    output.append(contentsOf: lines[index...finalIndex])
                    index = finalIndex + 1
                    continue
                }

                if let display = displayMath(in: lines, at: index) {
                    output.append(display.outputPrefix + blockPlaceholder(for: display.tex))
                    index = display.nextIndex
                    continue
                }

                output.append(protectInlineMath(in: lines[index]))
                index += 1
            }

            return MathPreprocessResult(markdown: output.joined(separator: "\n"), tokens: tokens)
        }

        private struct Fence {
            let marker: Character
            let count: Int
            let info: String
            let prefix: ContainerPrefix
        }

        private func fenceDescriptor(for line: String) -> Fence? {
            guard let opener = displayOpener(for: line) else { return nil }
            let leadingSpaces = opener.content.prefix(while: { $0 == " " }).count
            guard leadingSpaces <= 3 else { return nil }
            let content = opener.content.dropFirst(leadingSpaces)
            guard let marker = content.first, marker == "`" || marker == "~" else { return nil }
            let count = content.prefix(while: { $0 == marker }).count
            guard count >= 3 else { return nil }

            let info = String(content.dropFirst(count)).trimmingCharacters(in: .whitespaces)
            if marker == "`", info.contains("`") { return nil }
            return Fence(marker: marker, count: count, info: info, prefix: opener.prefix)
        }

        private func closingFenceIndex(in lines: [String], after openerIndex: Int, opener: Fence) -> Int? {
            guard openerIndex + 1 < lines.count else { return nil }

            for index in (openerIndex + 1)..<lines.count {
                guard let line = opener.prefix.stripping(from: lines[index]) else { return nil }
                let leadingSpaces = line.prefix(while: { $0 == " " }).count
                guard leadingSpaces <= 3 else { continue }
                let content = line.dropFirst(leadingSpaces)
                let markerCount = content.prefix(while: { $0 == opener.marker }).count
                guard markerCount >= opener.count else { continue }
                if content.dropFirst(markerCount).allSatisfy({ $0.isWhitespace }) {
                    return index
                }
            }
            return nil
        }

        /// 容器中的未闭合围栏只消费当前引用块或列表项，避免误吞后续顶层文档。
        private func unclosedFenceEnd(
            in lines: [String],
            after openerIndex: Int,
            prefix: ContainerPrefix
        ) -> Int {
            guard prefix.quoteDepth > 0 || prefix.continuationIndent > 0 else {
                return lines.count - 1
            }

            var end = openerIndex
            for index in (openerIndex + 1)..<lines.count {
                guard prefix.stripping(from: lines[index]) != nil else { break }
                end = index
            }
            return end
        }

        private struct DisplayMath {
            let tex: String
            let nextIndex: Int
            let outputPrefix: String
        }

        /// CommonMark 容器前缀，用于支持引用块及列表项中的独立公式块。
        private struct ContainerPrefix {
            let outputPrefix: String
            let outerIndent: Int
            let quoteDepth: Int
            let continuationIndent: Int

            func stripping(from line: String) -> String? {
                var cursor = line.startIndex
                var consumedOuterIndent = 0
                while cursor < line.endIndex, line[cursor] == " ", consumedOuterIndent < outerIndent {
                    cursor = line.index(after: cursor)
                    consumedOuterIndent += 1
                }
                guard consumedOuterIndent == outerIndent else { return nil }

                for _ in 0..<quoteDepth {
                    guard cursor < line.endIndex, line[cursor] == ">" else { return nil }
                    cursor = line.index(after: cursor)
                    if cursor < line.endIndex, line[cursor] == " " {
                        cursor = line.index(after: cursor)
                    }
                }

                if continuationIndent > 0 {
                    var consumed = 0
                    while cursor < line.endIndex, line[cursor] == " ", consumed < continuationIndent {
                        cursor = line.index(after: cursor)
                        consumed += 1
                    }
                    guard consumed == continuationIndent || cursor == line.endIndex else { return nil }
                }
                return String(line[cursor...])
            }
        }

        private func displayMath(in lines: [String], at index: Int) -> DisplayMath? {
            guard let opener = displayOpener(for: lines[index]) else { return nil }
            let content = opener.content.trimmingCharacters(in: .whitespaces)

            for delimiters in [(open: "$$", close: "$$"), (open: "\\[", close: "\\]")] {
                guard content.hasPrefix(delimiters.open) else { continue }

                if content.count > delimiters.open.count + delimiters.close.count,
                   content.hasSuffix(delimiters.close) {
                    let tex = String(content
                        .dropFirst(delimiters.open.count)
                        .dropLast(delimiters.close.count))
                    return normalizedDisplay(
                        tex,
                        nextIndex: index + 1,
                        outputPrefix: opener.prefix.outputPrefix
                    )
                }

                guard content == delimiters.open, index + 1 < lines.count else { continue }
                var body: [String] = []
                for closingIndex in (index + 1)..<lines.count {
                    guard let stripped = opener.prefix.stripping(from: lines[closingIndex]) else { break }
                    if stripped.trimmingCharacters(in: .whitespaces) == delimiters.close {
                        return normalizedDisplay(
                            body.joined(separator: "\n"),
                            nextIndex: closingIndex + 1,
                            outputPrefix: opener.prefix.outputPrefix
                        )
                    }
                    body.append(stripped)
                }
            }

            return nil
        }

        private func displayOpener(for line: String) -> (prefix: ContainerPrefix, content: String)? {
            var cursor = line.startIndex
            let leadingSpaces = line[cursor...].prefix(while: { $0 == " " }).count
            guard leadingSpaces <= 3 else { return nil }
            cursor = line.index(cursor, offsetBy: leadingSpaces)

            var quoteDepth = 0
            while cursor < line.endIndex, line[cursor] == ">" {
                quoteDepth += 1
                cursor = line.index(after: cursor)
                if cursor < line.endIndex, line[cursor] == " " {
                    cursor = line.index(after: cursor)
                }
            }

            var continuationIndent = 0
            if let markerEnd = listMarkerEnd(in: line, from: cursor) {
                continuationIndent = line.distance(from: cursor, to: markerEnd)
                cursor = markerEnd
            }

            return (
                ContainerPrefix(
                    outputPrefix: String(line[..<cursor]),
                    outerIndent: leadingSpaces,
                    quoteDepth: quoteDepth,
                    continuationIndent: continuationIndent
                ),
                String(line[cursor...])
            )
        }

        private func listMarkerEnd(in line: String, from start: String.Index) -> String.Index? {
            guard start < line.endIndex else { return nil }
            var cursor = start

            if "-+*".contains(line[cursor]) {
                cursor = line.index(after: cursor)
            } else {
                let digitStart = cursor
                while cursor < line.endIndex, line[cursor].isNumber,
                      line.distance(from: digitStart, to: cursor) < 9 {
                    cursor = line.index(after: cursor)
                }
                guard cursor > digitStart, cursor < line.endIndex,
                      line[cursor] == "." || line[cursor] == ")" else { return nil }
                cursor = line.index(after: cursor)
            }

            let whitespaceStart = cursor
            while cursor < line.endIndex, line[cursor] == " ",
                  line.distance(from: whitespaceStart, to: cursor) < 4 {
                cursor = line.index(after: cursor)
            }
            guard cursor > whitespaceStart else { return nil }
            return cursor
        }

        private func normalizedDisplay(
            _ tex: String,
            nextIndex: Int,
            outputPrefix: String
        ) -> DisplayMath? {
            let normalized = tex.trimmingCharacters(in: .whitespacesAndNewlines)
            return normalized.isEmpty ? nil : DisplayMath(
                tex: normalized,
                nextIndex: nextIndex,
                outputPrefix: outputPrefix
            )
        }

        private mutating func blockPlaceholder(for tex: String) -> String {
            let token = makeToken(tex: tex.trimmingCharacters(in: .whitespacesAndNewlines), kind: .display)
            return "<div data-markdown-viewer-math=\"\(token.placeholder)\"></div>"
        }

        private mutating func protectInlineMath(in line: String) -> String {
            guard line.contains("$") || line.contains("\\(") else { return line }

            var result = ""
            var index = line.startIndex

            while index < line.endIndex {
                if line[index] == "`" {
                    let runEnd = line[index...].firstIndex(where: { $0 != "`" }) ?? line.endIndex
                    let runLength = line.distance(from: index, to: runEnd)
                    if let closingEnd = closingCodeSpan(
                        runLength: runLength,
                        in: line,
                        after: runEnd
                    ) {
                        result += line[index..<closingEnd]
                        index = closingEnd
                    } else {
                        result += line[index..<runEnd]
                        index = runEnd
                    }
                    continue
                }

                if line[index...].hasPrefix("\\("), !isEscaped(index, in: line),
                   let close = findUnescaped("\\)", in: line, after: line.index(index, offsetBy: 2)) {
                    let contentStart = line.index(index, offsetBy: 2)
                    let tex = String(line[contentStart..<close.lowerBound])
                    if appendInlineToken(tex, to: &result) {
                        index = close.upperBound
                        continue
                    }
                }

                if line[index] == "$", !isEscaped(index, in: line) {
                    let next = line.index(after: index)
                    if next < line.endIndex, line[next] != "$",
                       let close = findClosingDollar(in: line, after: next) {
                        let tex = String(line[next..<close])
                        if isValidInlineMath(tex, closingDollar: close, in: line),
                           appendInlineToken(tex, to: &result) {
                            index = line.index(after: close)
                            continue
                        }
                    }
                }

                result.append(line[index])
                index = line.index(after: index)
            }

            return result
        }

        /// CommonMark 代码跨度只允许由数量完全相同的反引号闭合。
        private func closingCodeSpan(
            runLength: Int,
            in source: String,
            after start: String.Index
        ) -> String.Index? {
            var cursor = start
            while cursor < source.endIndex {
                guard source[cursor] == "`" else {
                    cursor = source.index(after: cursor)
                    continue
                }

                let runEnd = source[cursor...].firstIndex(where: { $0 != "`" }) ?? source.endIndex
                if source.distance(from: cursor, to: runEnd) == runLength {
                    return runEnd
                }
                cursor = runEnd
            }
            return nil
        }

        private func findUnescaped(_ delimiter: String, in source: String, after start: String.Index) -> Range<String.Index>? {
            var searchStart = start
            while searchStart < source.endIndex,
                  let range = source.range(of: delimiter, range: searchStart..<source.endIndex) {
                if !isEscaped(range.lowerBound, in: source) {
                    return range
                }
                searchStart = range.upperBound
            }
            return nil
        }

        private func findClosingDollar(in source: String, after start: String.Index) -> String.Index? {
            var index = start
            while index < source.endIndex {
                if source[index] == "$", !isEscaped(index, in: source) {
                    let previousIsDollar = index > source.startIndex && source[source.index(before: index)] == "$"
                    let next = source.index(after: index)
                    if !previousIsDollar, next == source.endIndex || source[next] != "$" {
                        return index
                    }
                }
                index = source.index(after: index)
            }
            return nil
        }

        private func isEscaped(_ index: String.Index, in source: String) -> Bool {
            var slashCount = 0
            var cursor = index
            while cursor > source.startIndex {
                let previous = source.index(before: cursor)
                guard source[previous] == "\\" else { break }
                slashCount += 1
                cursor = previous
            }
            return slashCount.isMultiple(of: 2) == false
        }

        private func isValidInlineMath(_ tex: String, closingDollar: String.Index, in source: String) -> Bool {
            guard let first = tex.first, let last = tex.last,
                  !first.isWhitespace, !last.isWhitespace else { return false }

            let afterClosing = source.index(after: closingDollar)
            if afterClosing < source.endIndex, source[afterClosing].isNumber {
                return false
            }
            return true
        }

        private mutating func appendInlineToken(_ tex: String, to result: inout String) -> Bool {
            guard !tex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            let token = makeToken(tex: tex, kind: .inline)
            result += token.placeholder
            return true
        }

        private mutating func makeToken(tex: String, kind: MathToken.Kind) -> MathToken {
            let placeholder = "\(tokenPrefix)\(tokens.count)END"
            let token = MathToken(placeholder: placeholder, tex: tex, kind: kind)
            tokens[placeholder] = token
            return token
        }
    }
}

// MARK: - Safe HTML Renderer

private extension MarkdownParser {
    /// 将 AST 转换为经过转义和 URL 协议过滤的 HTML。
    struct SafeHTMLRenderer: MarkupWalker {
        private(set) var result = ""
        private(set) var headings: [Heading] = []

        private let mathTokens: [String: MathToken]
        private let mathTokenMarker = "MARKDOWNVIEWERMATHTOKEN"
        private var slugCounts: [String: Int] = [:]
        private var inTableHead = false
        private var tableColumnAlignments: [Table.ColumnAlignment?]?
        private var currentTableColumn = 0

        init(mathTokens: [String: MathToken]) {
            self.mathTokens = mathTokens
        }

        // MARK: Block Nodes

        mutating func visitBlockQuote(_ blockQuote: BlockQuote) {
            result += "<blockquote>\n"
            descendInto(blockQuote)
            result += "</blockquote>\n"
        }

        mutating func visitCodeBlock(_ codeBlock: CodeBlock) {
            let language = sanitizedLanguage(codeBlock.language)
            let languageAttribute = language.map { " class=\"language-\($0)\"" } ?? ""
            let restoredCode = restoreMathAsMarkdown(in: codeBlock.code)
            result += "<pre><code\(languageAttribute)>\(HTML.escape(restoredCode))</code></pre>\n"
        }

        mutating func visitHeading(_ heading: Markdown.Heading) {
            let rawText = plainText(of: heading)
            let text = restoreMathAsPlainText(in: rawText)
            let anchorID = uniqueSlug(for: text)

            var formatter = MarkupFormatter()
            for child in heading.children {
                formatter.visit(child)
            }
            let markdownText = restoreMathAsMarkdown(in: formatter.result)

            headings.append(Heading(
                level: heading.level,
                markdownText: markdownText,
                text: text,
                anchorID: anchorID
            ))

            result += "<h\(heading.level) id=\"\(HTML.escapeAttribute(anchorID))\">"
            descendInto(heading)
            result += "</h\(heading.level)>\n"
        }

        mutating func visitThematicBreak(_ thematicBreak: ThematicBreak) {
            result += "<hr />\n"
        }

        mutating func visitHTMLBlock(_ html: HTMLBlock) {
            let raw = html.rawHTML
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if isPageBreakComment(trimmed) {
                result += "<div class=\"pdf-page-break-indicator\" data-page-break=\"true\"><span class=\"pdf-page-break-label\">PAGE BREAK</span></div>\n"
                return
            }
            if let token = mathToken(inGeneratedBlock: raw) {
                result += renderedMath(token)
            } else {
                result += HTML.escape(restoreMathAsMarkdown(in: raw))
            }
        }

        private func isPageBreakComment(_ text: String) -> Bool {
            guard text.hasPrefix("<!--") && text.hasSuffix("-->") else { return false }
            let inner = text.dropFirst(4).dropLast(3).trimmingCharacters(in: .whitespaces)
            return inner == "pagebreak" || inner == "page-break"
        }

        mutating func visitListItem(_ listItem: ListItem) {
            let taskClass = listItem.checkbox == nil ? "" : " class=\"task-list-item\""
            result += "<li\(taskClass)>"
            if let checkbox = listItem.checkbox {
                result += "<input type=\"checkbox\" disabled=\"\""
                if checkbox == .checked {
                    result += " checked=\"\""
                }
                result += " /> "
            }
            descendInto(listItem)
            result += "</li>\n"
        }

        mutating func visitOrderedList(_ orderedList: OrderedList) {
            let start = orderedList.startIndex == 1 ? "" : " start=\"\(orderedList.startIndex)\""
            result += "<ol\(start)>\n"
            descendInto(orderedList)
            result += "</ol>\n"
        }

        mutating func visitUnorderedList(_ unorderedList: UnorderedList) {
            result += "<ul>\n"
            descendInto(unorderedList)
            result += "</ul>\n"
        }

        mutating func visitParagraph(_ paragraph: Paragraph) {
            result += "<p>"
            descendInto(paragraph)
            result += "</p>\n"
        }

        mutating func visitTable(_ table: Table) {
            result += "<table>\n"
            tableColumnAlignments = table.columnAlignments
            descendInto(table)
            tableColumnAlignments = nil
            result += "</table>\n"
        }

        mutating func visitTableHead(_ tableHead: Table.Head) {
            result += "<thead>\n<tr>\n"
            inTableHead = true
            currentTableColumn = 0
            descendInto(tableHead)
            inTableHead = false
            result += "</tr>\n</thead>\n"
        }

        mutating func visitTableBody(_ tableBody: Table.Body) {
            guard !tableBody.isEmpty else { return }
            result += "<tbody>\n"
            descendInto(tableBody)
            result += "</tbody>\n"
        }

        mutating func visitTableRow(_ tableRow: Table.Row) {
            result += "<tr>\n"
            currentTableColumn = 0
            descendInto(tableRow)
            result += "</tr>\n"
        }

        mutating func visitTableCell(_ tableCell: Table.Cell) {
            guard tableCell.colspan > 0, tableCell.rowspan > 0 else { return }
            let element = inTableHead ? "th" : "td"
            result += "<\(element)"

            if let alignments = tableColumnAlignments, currentTableColumn < alignments.count,
               let alignment = alignments[currentTableColumn] {
                let value: String
                switch alignment {
                case .left: value = "left"
                case .center: value = "center"
                case .right: value = "right"
                }
                result += " align=\"\(value)\""
            }
            currentTableColumn += 1

            if tableCell.rowspan > 1 {
                result += " rowspan=\"\(tableCell.rowspan)\""
            }
            if tableCell.colspan > 1 {
                result += " colspan=\"\(tableCell.colspan)\""
            }

            result += ">"
            descendInto(tableCell)
            result += "</\(element)>\n"
        }

        // MARK: Inline Nodes

        mutating func visitInlineCode(_ inlineCode: InlineCode) {
            result += "<code>\(HTML.escape(inlineCode.code))</code>"
        }

        mutating func visitEmphasis(_ emphasis: Emphasis) {
            renderInline(tag: "em", content: emphasis)
        }

        mutating func visitStrong(_ strong: Strong) {
            renderInline(tag: "strong", content: strong)
        }

        mutating func visitStrikethrough(_ strikethrough: Strikethrough) {
            renderInline(tag: "del", content: strikethrough)
        }

        mutating func visitImage(_ image: Image) {
            result += "<img"
            if let source = image.source,
               let safeSource = SafeURL.value(restoreMathAsMarkdown(in: source), purpose: .image) {
                result += " src=\"\(HTML.escapeAttribute(safeSource))\""
            }
            let alt = restoreMathAsPlainText(in: plainText(of: image))
            result += " alt=\"\(HTML.escapeAttribute(alt))\""
            if let title = image.title, !title.isEmpty {
                result += " title=\"\(HTML.escapeAttribute(restoreMathAsMarkdown(in: title)))\""
            }
            result += " />"
        }

        mutating func visitInlineHTML(_ inlineHTML: InlineHTML) {
            let rawHTML = restoreMathAsMarkdown(in: inlineHTML.rawHTML)
            let isLineBreak = rawHTML.range(
                of: #"(?i)^<br\s*/?>$"#,
                options: .regularExpression
            ) != nil
            result += isLineBreak ? "<br />" : HTML.escape(rawHTML)
        }

        mutating func visitLineBreak(_ lineBreak: LineBreak) {
            result += "<br />\n"
        }

        mutating func visitSoftBreak(_ softBreak: SoftBreak) {
            result += "\n"
        }

        mutating func visitLink(_ link: Link) {
            if let destination = link.destination,
               let safeDestination = SafeURL.value(
                   restoreMathAsMarkdown(in: destination),
                   purpose: .link
               ) {
                result += "<a href=\"\(HTML.escapeAttribute(safeDestination))\""
                if let title = link.title, !title.isEmpty {
                    result += " title=\"\(HTML.escapeAttribute(restoreMathAsMarkdown(in: title)))\""
                }
                result += " rel=\"noopener noreferrer\">"
                descendInto(link)
                result += "</a>"
            } else {
                descendInto(link)
            }
        }

        mutating func visitText(_ text: Text) {
            result += renderedText(text.string)
        }

        // MARK: Helpers

        private mutating func renderInline(tag: String, content: Markup) {
            result += "<\(tag)>"
            descendInto(content)
            result += "</\(tag)>"
        }

        private func renderedText(_ text: String) -> String {
            guard text.contains(mathTokenMarker) else { return HTML.escape(text) }

            var output = ""
            var cursor = text.startIndex
            while cursor < text.endIndex,
                  let markerRange = text.range(of: mathTokenMarker, range: cursor..<text.endIndex),
                  let endRange = text.range(of: "END", range: markerRange.upperBound..<text.endIndex) {
                output += HTML.escape(String(text[cursor..<markerRange.lowerBound]))
                let placeholder = String(text[markerRange.lowerBound..<endRange.upperBound])
                guard let token = mathTokens[placeholder], token.kind == .inline else {
                    output += HTML.escape(String(text[markerRange.lowerBound..<markerRange.upperBound]))
                    cursor = markerRange.upperBound
                    continue
                }
                output += renderedMath(token)
                cursor = endRange.upperBound
            }
            output += HTML.escape(String(text[cursor...]))
            return output
        }

        private func renderedMath(_ token: MathToken) -> String {
            let tex = HTML.escape(token.tex)
            switch token.kind {
            case .inline:
                return "<span class=\"math-inline\">\\(\(tex)\\)</span>"
            case .display:
                return "<div class=\"math-display\">\\[\(tex)\\]</div>\n"
            }
        }

        private func mathToken(inGeneratedBlock rawHTML: String) -> MathToken? {
            let prefix = "data-markdown-viewer-math=\""
            guard let start = rawHTML.range(of: prefix)?.upperBound,
                  let end = rawHTML[start...].firstIndex(of: "\"") else { return nil }
            let placeholder = String(rawHTML[start..<end])
            guard let token = mathTokens[placeholder], token.kind == .display else { return nil }
            return token
        }

        private func plainText(of markup: Markup) -> String {
            if let text = markup as? Text { return text.string }
            if let code = markup as? InlineCode { return code.code }
            if markup is SoftBreak || markup is LineBreak { return " " }
            return markup.children.map(plainText).joined()
        }

        private func restoreMathAsPlainText(in text: String) -> String {
            guard text.contains(mathTokenMarker) else { return text }
            return mathTokens.values.reduce(text) { partial, token in
                partial.replacingOccurrences(of: token.placeholder, with: token.tex)
            }
        }

        private func restoreMathAsMarkdown(in text: String) -> String {
            guard text.contains(mathTokenMarker) else { return text }
            return mathTokens.values.reduce(text) { partial, token in
                let source = token.kind == .inline ? "$\(token.tex)$" : "$$\n\(token.tex)\n$$"
                return partial.replacingOccurrences(of: token.placeholder, with: source)
            }
        }

        private mutating func uniqueSlug(for text: String) -> String {
            var base = ""
            var lastWasSeparator = false

            for character in text.lowercased() {
                if character.isLetter || character.isNumber {
                    base.append(character)
                    lastWasSeparator = false
                } else if character.isWhitespace || character == "-" {
                    if !base.isEmpty, !lastWasSeparator {
                        base.append("-")
                        lastWasSeparator = true
                    }
                }
            }

            base = base.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            if base.isEmpty { base = "heading" }

            let count = slugCounts[base, default: 0]
            slugCounts[base] = count + 1
            return count == 0 ? base : "\(base)-\(count)"
        }

        private func sanitizedLanguage(_ language: String?) -> String? {
            guard let language else { return nil }
            let first = language.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
            let safe = first.filter { $0.isLetter || $0.isNumber || "_+.-".contains($0) }
            return safe.isEmpty ? nil : safe
        }
    }
}

// MARK: - Security Helpers

private enum HTML {
    static func escape(_ text: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(text.count + 16)
        for character in text {
            switch character {
            case "&": escaped += "&amp;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            case "\"": escaped += "&quot;"
            default: escaped.append(character)
            }
        }
        return escaped
    }

    static func escapeAttribute(_ text: String) -> String {
        escape(text).replacingOccurrences(of: "'", with: "&#39;")
    }
}

private enum SafeURL {
    enum Purpose {
        case link
        case image
    }

    static func value(_ rawValue: String, purpose: Purpose) -> String? {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        let compactPrefix = value
            .prefix(32)
            .filter { character in
                let isControl = character.asciiValue.map { $0 < 0x20 } ?? false
                return !character.isWhitespace && !character.isNewline && !isControl
            }
            .lowercased()

        let scheme = compactPrefix.split(separator: ":", maxSplits: 1).first.map(String.init)
        let hasExplicitScheme = compactPrefix.contains(":") && scheme?.allSatisfy({
            $0.isLetter || $0.isNumber || "+-.".contains($0)
        }) == true

        guard hasExplicitScheme else { return value }
        guard let scheme else { return nil }

        switch purpose {
        case .link:
            return ["http", "https", "mailto", "tel", "file"].contains(scheme) ? value : nil
        case .image:
            if ["http", "https"].contains(scheme) { return value }
            if scheme == "data", compactPrefix.hasPrefix("data:image/") { return value }
            return nil
        }
    }
}
