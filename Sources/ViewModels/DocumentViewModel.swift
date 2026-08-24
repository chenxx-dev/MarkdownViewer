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
import UniformTypeIdentifiers

/// 串行执行文档写入，并丢弃晚到的旧保存请求。
private actor DocumentWriter {
    private var latestSequence = 0

    func write(_ text: String, to url: URL, sequence: Int) throws -> Bool {
        guard sequence >= latestSequence else { return false }
        try text.write(to: url, atomically: true, encoding: .utf8)
        latestSequence = sequence
        return true
    }
}

/// 串行执行 Markdown 解析；等待中的旧任务被取消后会在进入解析前直接退出。
private actor MarkdownParsePipeline {
    struct Output: Sendable {
        let html: String
        let characterCount: Int
        let lineCount: Int
        let headings: [MarkdownParser.Heading]
    }

    private let parser = MarkdownParser()

    func parse(_ markdown: String, relativeTo directory: URL?) -> Output? {
        guard !Task.isCancelled else { return nil }

        let result = parser.parse(markdown)
        guard !Task.isCancelled else { return nil }

        return Output(
            html: LocalAssetService.rewriteImageSources(
                in: result.html,
                relativeTo: directory
            ),
            characterCount: result.characterCount,
            lineCount: result.lineCount,
            headings: result.headings
        )
    }
}

/// Core ViewModel managing file state, editing mode, and preview rendering.
@Observable
@MainActor
final class DocumentViewModel {
    // MARK: - Content State

    /// The markdown source text
    var text: String = ""

    /// Rendered HTML for the WKWebView preview
    private(set) var renderedHTML: String = ""
    private(set) var previewCSS: String = ""
    private(set) var characterCount: Int = 0
    private(set) var lineCount: Int = 0
    private(set) var headings: [MarkdownParser.Heading] = []
    private(set) var isRendering = false

    /// 当前正在阅读的标题 ID（用于侧边栏高亮）
    var activeHeadingID: String?

    // MARK: - Search State

    /// Whether the search overlay is presented
    var isSearchPresented: Bool = false {
        didSet {
            if !isSearchPresented {
                searchQuery = ""
            }
        }
    }

    /// Current active search term
    var searchQuery: String = "" {
        didSet {
            currentSearchMatchIndex = 0
            totalSearchMatchesCount = 0
            NotificationCenter.default.post(
                name: .didUpdateSearchQuery,
                object: self,
                userInfo: ["query": searchQuery]
            )
        }
    }

    /// 0-based index of the currently highlighted match
    var currentSearchMatchIndex: Int = 0

    /// Total count of keyword matches found
    var totalSearchMatchesCount: Int = 0

    /// Jump to the next match
    func searchNext() {
        guard totalSearchMatchesCount > 0 else { return }
        currentSearchMatchIndex = (currentSearchMatchIndex + 1) % totalSearchMatchesCount
        NotificationCenter.default.post(
            name: .didNavigateSearchMatch,
            object: self,
            userInfo: ["index": currentSearchMatchIndex]
        )
    }

    /// Jump to the previous match
    func searchPrev() {
        guard totalSearchMatchesCount > 0 else { return }
        currentSearchMatchIndex = (currentSearchMatchIndex - 1 + totalSearchMatchesCount) % totalSearchMatchesCount
        NotificationCenter.default.post(
            name: .didNavigateSearchMatch,
            object: self,
            userInfo: ["index": currentSearchMatchIndex]
        )
    }

    /// Invoked when the web page reports the match count
    func updateSearchMatchesCount(_ count: Int) {
        totalSearchMatchesCount = count
        if totalSearchMatchesCount > 0 && currentSearchMatchIndex >= totalSearchMatchesCount {
            currentSearchMatchIndex = totalSearchMatchesCount - 1
        }
    }

    // MARK: - File State

    /// Currently opened file URL; nil when showing default README
    var fileURL: URL? {
        didSet {
            updateWindowTitle()
            _cachedCSS = nil
            _cachedBaseURL = nil
            Task { await refreshCSS() }
        }
    }

    /// Whether the document has unsaved changes
    private(set) var isDirty = false

    /// Error message for user-facing alerts; nil when no error
    var errorMessage: String?

    // MARK: - View State

    /// false = preview-only (default); true = dual-pane editing
    var isEditing: Bool = false

    /// Split direction in editing mode
    var splitOrientation: SplitOrientation = .horizontal

    /// Settings 窗口写入 UserDefaults 后同步到当前文档窗口。
    @ObservationIgnored
    private var customCSSPath = UserDefaults.standard.string(forKey: "userCustomCSSPath") ?? ""

    /// Window title
    private(set) var windowTitle: String = "README.md"

    /// Title shown in the window chrome; appends * when there are unsaved changes.
    var displayedWindowTitle: String {
        isDirty ? "\(windowTitle)*" : windowTitle
    }

    var canReuseForExternalOpen: Bool {
        fileURL == nil && !isDirty
    }

    // MARK: - Types

    enum SplitOrientation: String, CaseIterable, Identifiable {
        case horizontal = "horizontal"
        case vertical = "vertical"

        var displayName: String {
            switch self {
            case .horizontal: return String(localized: "split.horizontal", bundle: .appResources)
            case .vertical: return String(localized: "split.vertical", bundle: .appResources)
            }
        }
        
        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .horizontal: return "rectangle.split.2x1"
            case .vertical: return "rectangle.split.1x2"
            }
        }
    }

    // MARK: - Private

    private let parsePipeline = MarkdownParsePipeline()
    private var debounceTask: Task<Void, Never>?
    private var pendingOpenURL: URL?
    private var _cachedCSS: String?
    private var _cachedBaseURL: URL?
    private var originalText: String = ""
    private var parseRevision = 0
    private let documentWriter = DocumentWriter()
    private var saveSequence = 0
    @ObservationIgnored weak var documentWindow: NSWindow?
    /// Bumps on each `openFile` so stale async loads cannot overwrite the current document.
    private var openGeneration = 0

    // MARK: - Lifecycle

    /// Load default content on init. Called once.
    func loadInitialContent() async {
        // If a file was already opened, don't overwrite it.
        if fileURL != nil { return }

        if let url = Self.lastQueuedOpenURL() {
            openFile(url)
            return
        }

        // Check command line arguments for a file path
        let args = CommandLine.arguments
        if args.count > 1 {
            let path = args[1]
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: url.path) {
                openFile(url)
                return
            }
        }

        // Give Launch Services a short window to deliver file-open events before falling back.
        try? await Task.sleep(for: .milliseconds(250))
        guard fileURL == nil else { return }

        if let url = Self.lastQueuedOpenURL() {
            openFile(url)
            return
        }

        // Only use README as filler when no external URL/file input exists.
        loadDefaultReadme()
    }

    // MARK: - File Operations

    /// Load the bundled README.md
    func loadDefaultReadme() {
        if let url = Bundle.appResources.url(forResource: "README", withExtension: "md"),
           let content = try? String(contentsOf: url, encoding: .utf8) {
            text = content
        } else {
            text = String.appLocalized("fallback.readme")
        }
        fileURL = nil
        originalText = text
        isDirty = false
        isRendering = true
        parseRevision += 1
        Task { await parseProgressive() }
    }

    /// Open a file from URL
    func openFile(_ url: URL) {
        let target = url.standardized
        if fileURL?.standardized == target { return }
        if pendingOpenURL == target { return }

        debounceTask?.cancel()
        parseRevision += 1
        openGeneration += 1
        let generation = openGeneration
        pendingOpenURL = target

        Task {
            do {
                defer {
                    if pendingOpenURL == target { pendingOpenURL = nil }
                }

                let content = try await Task.detached(priority: .userInitiated) {
                    try String(contentsOf: target, encoding: .utf8)
                }.value

                guard generation == openGeneration else { return }

                self.text = content
                self.fileURL = target
                self.originalText = content
                self.isDirty = false
                self.isRendering = true
                self.characterCount = content.count

                let revision = nextParseRevision()
                await runAsyncParse(content, revision: revision)
            } catch {
                guard generation == openGeneration else { return }
                isRendering = false
                errorMessage = String(localized: "error.open", bundle: .appResources) + ": " + error.localizedDescription
            }
        }
    }

    /// Show open panel and open selected file
    func openFilePanel() {
        Task {
            guard let url = await chooseOpenURL() else { return }
            if fileURL?.standardized == url.standardized { return }
            guard await prepareForDestructiveAction() else { return }
            openFile(url)
        }
    }

    /// Save current content to file
    func saveFile() {
        guard let url = fileURL else {
            saveFileAs()
            return
        }

        Task {
            _ = await saveCurrentContent(to: url, adoptingURL: false)
        }
    }

    /// Save As: prompt for new location
    func saveFileAs() {
        Task {
            guard let url = await chooseSaveURL() else { return }
            _ = await saveCurrentContent(to: url, adoptingURL: true)
        }
    }

    /// 在打开其他文件、关闭窗口或退出应用前完成保存／放弃／取消决策。
    func prepareForDestructiveAction() async -> Bool {
        guard isDirty else { return true }

        let alert = NSAlert()
        alert.messageText = String(localized: "document.unsaved.title", bundle: .appResources)
        alert.informativeText = String(
            format: String(localized: "document.unsaved.message", bundle: .appResources),
            windowTitle
        )
        alert.alertStyle = .warning
        alert.addButton(withTitle: String(localized: "document.unsaved.save", bundle: .appResources))
        alert.addButton(withTitle: String(localized: "document.unsaved.discard", bundle: .appResources))
        alert.addButton(withTitle: String(localized: "document.unsaved.cancel", bundle: .appResources))

        let response = await modalResponse(for: alert)
        switch response {
        case .alertFirstButtonReturn:
            let targetURL: URL
            if let fileURL {
                targetURL = fileURL
            } else {
                guard let selectedURL = await chooseSaveURL() else { return false }
                targetURL = selectedURL
            }
            return await saveCurrentContent(to: targetURL, adoptingURL: fileURL == nil)
        case .alertSecondButtonReturn:
            text = originalText
            isDirty = false
            Task { await parseProgressive() }
            return true
        default:
            return false
        }
    }

    // MARK: - Text Change Handling

    /// Called when the editor text changes. Debounces by 80ms before a full parse.
    func textDidChange(_ newText: String) {
        text = newText
        isDirty = (text != originalText)

        debounceTask?.cancel()
        debounceTask = Task {
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let revision = nextParseRevision()
            isRendering = true
            await runAsyncParse(text, revision: revision)
        }
    }

    /// Single async parse path. Parsing and local-image URL rewriting run off-main.
    private func parseProgressive() async {
        characterCount = text.count
        isRendering = true
        let revision = nextParseRevision()
        await runAsyncParse(text, revision: revision)
    }

    private func runAsyncParse(_ markdown: String, revision: Int) async {
        let directory = fileURL?.deletingLastPathComponent()
        guard let output = await parsePipeline.parse(markdown, relativeTo: directory) else {
            return
        }

        guard revision == parseRevision else { return }
        renderedHTML = output.html
        characterCount = output.characterCount
        lineCount = output.lineCount
        headings = output.headings
        isRendering = false
    }
    // MARK: - View Toggles

    func toggleEditing() {
        withAnimation(.spring(duration: 0.3)) {
            isEditing.toggle()
        }
    }

    func toggleSplitOrientation() {
        withAnimation(.spring(duration: 0.3)) {
            splitOrientation = (splitOrientation == .horizontal) ? .vertical : .horizontal
        }
    }

    // MARK: - Navigation

    /// Request a scroll to a specific heading in the preview.
    func scrollToHeading(_ heading: MarkdownParser.Heading, scope: WindowCommandScope) {
        NotificationCenter.default.post(
            name: .executeScrollJS,
            object: scope,
            userInfo: ["anchorID": heading.anchorID]
        )
    }

    // MARK: - CSS Resolution

    /// 响应 SettingsView 通过独立 `@AppStorage` 实例写入的 CSS 路径变更。
    func userDefaultsDidChange() {
        let updatedPath = UserDefaults.standard.string(forKey: "userCustomCSSPath") ?? ""
        guard updatedPath != customCSSPath else { return }
        customCSSPath = updatedPath
        _cachedCSS = nil
        Task { await refreshCSS() }
    }

    /// Resolve the CSS to use for preview: per-file CSS → settings CSS → default
    private func refreshCSS() async {
        if let cached = _cachedCSS {
            previewCSS = cached
            return
        }

        let fileURL = self.fileURL
        let customCSSPath = self.customCSSPath
        let css = await Task.detached(priority: .utility) {
            Self.loadCSS(fileURL: fileURL, customCSSPath: customCSSPath)
        }.value

        guard self.fileURL == fileURL, self.customCSSPath == customCSSPath else { return }
        if !css.isEmpty {
            _cachedCSS = css
        }
        previewCSS = css
    }

    nonisolated private static func loadCSS(fileURL: URL?, customCSSPath: String) -> String {
        // 1. Per-file CSS (same basename, .css extension, same directory)
        if let fileURL = fileURL {
            let cssURL = fileURL.deletingPathExtension().appendingPathExtension("css")
            if let perFileCSS = try? String(contentsOf: cssURL, encoding: .utf8) {
                return perFileCSS
            }
        }
        // 2. User-configured custom CSS path
        if !customCSSPath.isEmpty,
           let userCSS = try? String(contentsOf: URL(fileURLWithPath: customCSSPath), encoding: .utf8) {
            return userCSS
        }
        // 3. Bundled default
        if let url = Bundle.appResources.url(forResource: "default", withExtension: "css"),
           let defaultCSS = try? String(contentsOf: url, encoding: .utf8) {
            return defaultCSS
        }
        // Don't cache empty CSS — allows retry on next call
        return ""
    }

    // MARK: - Base URL Resolution for Preview

    /// `file://` directory of the open document, used as WKWebView `baseURL`. `nil` for the default README.
    func resolveRenderingBase() -> URL? {
        if let cached = _cachedBaseURL { return cached }
        guard let fileURL else { return nil }
        let base = fileURL.deletingLastPathComponent().standardized
        _cachedBaseURL = base
        return base
    }

    // MARK: - Private Helpers

    private func updateWindowTitle() {
        if let url = fileURL {
            windowTitle = url.lastPathComponent
        } else {
            windowTitle = "README.md"
        }
    }

    private func nextParseRevision() -> Int {
        parseRevision += 1
        return parseRevision
    }

    private func saveCurrentContent(to url: URL, adoptingURL: Bool) async -> Bool {
        let snapshot = text
        saveSequence += 1
        let sequence = saveSequence

        do {
            let didWrite = try await documentWriter.write(snapshot, to: url, sequence: sequence)
            guard didWrite, sequence == saveSequence else { return true }

            if adoptingURL {
                fileURL = url
            }
            originalText = snapshot
            isDirty = (text != snapshot)

            if adoptingURL {
                let revision = nextParseRevision()
                isRendering = true
                await runAsyncParse(text, revision: revision)
            }
            return true
        } catch {
            guard sequence == saveSequence else { return false }
            let key = adoptingURL ? "error.saveAs" : "error.save"
            errorMessage = String(localized: String.LocalizationValue(key), bundle: .appResources)
                + ": " + error.localizedDescription
            return false
        }
    }

    private func chooseOpenURL() async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.markdown]
        panel.message = String(localized: "dialog.openFile", bundle: .appResources)
        return await selectedURL(from: panel)
    }

    private func chooseSaveURL() async -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.markdown]
        panel.nameFieldStringValue = fileURL?.lastPathComponent ?? "Untitled.md"
        return await selectedURL(from: panel)
    }

    private func selectedURL(from panel: NSSavePanel) async -> URL? {
        guard let documentWindow else {
            return panel.runModal() == .OK ? panel.url : nil
        }
        return await withCheckedContinuation { continuation in
            panel.beginSheetModal(for: documentWindow) { response in
                continuation.resume(returning: response == .OK ? panel.url : nil)
            }
        }
    }

    private func modalResponse(for alert: NSAlert) async -> NSApplication.ModalResponse {
        guard let documentWindow else { return alert.runModal() }
        return await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: documentWindow) { response in
                continuation.resume(returning: response)
            }
        }
    }

    /// Drains Launch Services queue; returns the last URL when multiple files were queued.
    private static func lastQueuedOpenURL() -> URL? {
        var last: URL?
        while let url = AppDelegate.consumeQueuedOpenURL() {
            last = url
        }
        return last
    }

}

extension UTType {
    static let markdown = UTType(importedAs: "net.daringfireball.markdown")
}
