// * Copyright © 2026  CHENXX & CHENXX.ORG. All rights reserved.
// * CHENXX.ORG 版权所有，全球范围内保留所有权利。
// * 项目名称：MarkdownViewer（墨阅）
// * 开发人员：Chen Xinxing（陈新兴）
// * 创建日期：2026
// *
// * Licensed under the MIT License.
// * See the LICENSE file in the project root for full license text.

import AppKit
import CoreGraphics
import Foundation
import WebKit

extension WebPreview {
    // MARK: - Coordinator

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler, @unchecked Sendable {
        private let commandScope: WindowCommandScope
        let mathJaxResourceHandler = MathJaxResourceSchemeHandler()
        let localAssetResourceHandler = LocalAssetSchemeHandler()
        weak var viewModel: DocumentViewModel?
        var lastBody: String = ""
        var lastCSS: String = ""
        var lastDocumentBaseURL: URL?
        var lastScrollSessionKey: String?
        var lastAppTheme: AppTheme?

        // Cache for typography
        var lastFontSize: Double = -1
        var lastFontFamily: String = ""
        var lastLineHeight: Double = -1
        var lastPreviewTheme: String = ""
        var lastAllowsRemoteImages = false

        weak var webView: WKWebView?
        var onScroll: ((Double) -> Void)?
        private var isApplyingRemoteScroll = false
        private var remoteScrollResetTask: Task<Void, Never>?
        private var lastAppliedScrollSequence: Int?
        /// Latest editor scroll percent; reapplied after each preview HTML load finishes.
        private var pendingEditorScrollPercent: Double?
        private var isPageReady = false
        private var scrollApplyTask: Task<Void, Never>?
        private var previewUpdateTask: Task<Void, Never>?
        private var previewUpdateGeneration = 0
        private var lastAppliedLiveScrollPercent: Double = -1
        private var isExportingPDF = false
        private var isExportingDOCX = false

        private struct PendingPreviewUpdate {
            var bodyHTML: String?
            var customCSS: String
            var themeCSS: String
            var searchQuery: String
        }

        private var pendingPreviewUpdate: PendingPreviewUpdate?

        private enum PDFExportError: LocalizedError {
            case exportInProgress
            case webViewUnavailable
            case emptyData

            var errorDescription: String? {
                switch self {
                case .exportInProgress:
                    return "PDF 导出正在进行，请稍后再试。"
                case .webViewUnavailable:
                    return "预览视图尚未准备好，无法导出 PDF。"
                case .emptyData:
                    return "PDF 生成结果为空。"
                }
            }
        }

        private enum DOCXExportError: LocalizedError {
            case exportInProgress
            case webViewUnavailable
            case emptyHTML

            var errorDescription: String? {
                switch self {
                case .exportInProgress:
                    return "DOCX 导出正在进行，请稍后再试。"
                case .webViewUnavailable:
                    return "预览视图尚未准备好，无法导出 DOCX。"
                case .emptyHTML:
                    return "DOCX 导出内容为空。"
                }
            }
        }

        /// Load preview HTML. Local images resolve through the constrained asset scheme; `baseURL` resolves links.
        func loadPreview(html: String, in webView: WKWebView, baseURL: URL?) {
            isPageReady = false
            previewUpdateGeneration += 1
            previewUpdateTask?.cancel()
            previewUpdateTask = nil
            pendingPreviewUpdate = nil
            viewModel?.updateSearchMatchesCount(0)
            webView.loadHTMLString(html, baseURL: baseURL)
        }

        /// 在常驻页面内合并并应用最新内容，避免每次编辑都触发 WKWebView 整页导航。
        func updatePreview(
            bodyHTML: String?,
            customCSS: String,
            themeCSS: String,
            searchQuery: String,
            in webView: WKWebView
        ) {
            if var pendingPreviewUpdate {
                pendingPreviewUpdate.bodyHTML = bodyHTML ?? pendingPreviewUpdate.bodyHTML
                pendingPreviewUpdate.customCSS = customCSS
                pendingPreviewUpdate.themeCSS = themeCSS
                pendingPreviewUpdate.searchQuery = searchQuery
                self.pendingPreviewUpdate = pendingPreviewUpdate
            } else {
                pendingPreviewUpdate = PendingPreviewUpdate(
                    bodyHTML: bodyHTML,
                    customCSS: customCSS,
                    themeCSS: themeCSS,
                    searchQuery: searchQuery
                )
            }
            drainPreviewUpdatesIfPossible(in: webView)
        }

        private func drainPreviewUpdatesIfPossible(in webView: WKWebView) {
            guard isPageReady, !webView.isLoading, previewUpdateTask == nil else { return }

            previewUpdateGeneration += 1
            let generation = previewUpdateGeneration
            previewUpdateTask = Task { @MainActor [weak self] in
                guard let self else { return }
                defer {
                    if previewUpdateGeneration == generation {
                        previewUpdateTask = nil
                        if let webView = self.webView, pendingPreviewUpdate != nil {
                            drainPreviewUpdatesIfPossible(in: webView)
                        }
                    }
                }

                while !Task.isCancelled, let update = pendingPreviewUpdate {
                    pendingPreviewUpdate = nil
                    let hasBody = update.bodyHTML != nil
                    let appliedSearchQuery = viewModel?.searchQuery ?? update.searchQuery
                    do {
                        let value = try await webView.callAsyncJavaScript(
                            """
                            return await mdviewerUpdatePreview(
                                hasBody,
                                bodyHTML,
                                customCSS,
                                themeCSS,
                                searchQuery
                            );
                            """,
                            arguments: [
                                "hasBody": hasBody,
                                "bodyHTML": update.bodyHTML ?? "",
                                "customCSS": update.customCSS,
                                "themeCSS": update.themeCSS,
                                "searchQuery": appliedSearchQuery,
                            ],
                            in: nil,
                            contentWorld: .page
                        )
                        if let errors = value as? [String: Any] {
                            let updateError = errors["updateError"] as? String ?? ""
                            let mathError = errors["mathError"] as? String ?? ""
                            let mermaidError = errors["mermaidError"] as? String ?? ""
                            if !updateError.isEmpty {
                                AppLog.preview.error("Preview update failed: \(updateError, privacy: .public)")
                            }
                            if !mathError.isEmpty {
                                AppLog.preview.error("MathJax update failed: \(mathError, privacy: .public)")
                            }
                            if !mermaidError.isEmpty {
                                AppLog.preview.error("Mermaid update failed: \(mermaidError, privacy: .public)")
                            }
                        }
                    } catch {
                        AppLog.preview.error("Preview update JavaScript failed: \(error.localizedDescription, privacy: .public)")
                    }

                    if pendingPreviewUpdate == nil {
                        let latestSearchQuery = viewModel?.searchQuery ?? ""
                        if latestSearchQuery != appliedSearchQuery {
                            _ = try? await webView.callAsyncJavaScript(
                                "highlightSearchKeyword(query);",
                                arguments: ["query": latestSearchQuery],
                                in: nil,
                                contentWorld: .page
                            )
                        }
                    }

                    if pendingPreviewUpdate == nil,
                       let percent = pendingEditorScrollPercent {
                        applyLiveEditorScroll(percent, in: webView)
                    }
                }
            }
        }
        nonisolated(unsafe) var scrollObserver: (any NSObjectProtocol)?
        nonisolated(unsafe) var searchUpdateObserver: (any NSObjectProtocol)?
        nonisolated(unsafe) var searchNavigateObserver: (any NSObjectProtocol)?
        nonisolated(unsafe) var exportObserver: (any NSObjectProtocol)?
        nonisolated(unsafe) var docxExportObserver: (any NSObjectProtocol)?

        init(commandScope: WindowCommandScope, viewModel: DocumentViewModel) {
            self.commandScope = commandScope
            self.viewModel = viewModel
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "headingInView", let anchorID = message.body as? String {
                NotificationCenter.default.post(
                    name: .didDetectHeading,
                    object: commandScope,
                    userInfo: ["anchorID": anchorID]
                )
            }
            if message.name == "previewScroll", let percent = message.body as? Double {
                guard !isApplyingRemoteScroll else { return }
                onScroll?(percent)
            }
            if message.name == "searchMatchesCount", let count = message.body as? Int {
                Task { @MainActor in
                    viewModel?.updateSearchMatchesCount(count)
                }
            }
        }

        func setupNotifications() {
            guard scrollObserver == nil else { return }

            scrollObserver = NotificationCenter.default.addObserver(
                forName: .executeScrollJS,
                object: commandScope,
                queue: .main
            ) { [weak self] notification in
                if let anchorID = notification.userInfo?["anchorID"] as? String {
                    Task { @MainActor in
                        _ = try? await self?.webView?.callAsyncJavaScript(
                            "scrollToAnchor(anchorID);",
                            arguments: ["anchorID": anchorID],
                            in: nil,
                            contentWorld: .page
                        )
                    }
                }
            }

            searchUpdateObserver = NotificationCenter.default.addObserver(
                forName: .didUpdateSearchQuery,
                object: viewModel,
                queue: .main
            ) { [weak self] notification in
                let query = notification.userInfo?["query"] as? String ?? ""
                Task { @MainActor in
                    guard let self = self, let webView = self.webView else { return }
                    _ = try? await webView.callAsyncJavaScript(
                        "highlightSearchKeyword(query);",
                        arguments: ["query": query],
                        in: nil,
                        contentWorld: .page
                    )
                }
            }

            searchNavigateObserver = NotificationCenter.default.addObserver(
                forName: .didNavigateSearchMatch,
                object: viewModel,
                queue: .main
            ) { [weak self] notification in
                let index = notification.userInfo?["index"] as? Int ?? 0
                Task { @MainActor in
                    guard let self = self, let webView = self.webView else { return }
                    _ = try? await webView.callAsyncJavaScript(
                        "selectSearchMatch(index);",
                        arguments: ["index": index],
                        in: nil,
                        contentWorld: .page
                    )
                }
            }

            exportObserver = NotificationCenter.default.addObserver(
                forName: .exportPDFRequest,
                object: commandScope,
                queue: .main
            ) { [weak self] notification in
                guard let userInfo = notification.userInfo,
                      let url = userInfo["url"] as? URL,
                      let margin = userInfo["margin"] as? Double else { return }
                let includeTOC = userInfo["includeTOC"] as? Bool ?? false

                Task { @MainActor in
                    guard let self = self else { return }
                    do {
                        try await self.exportPDF(to: url, margin: margin, includeTOC: includeTOC)
                        NotificationCenter.default.post(
                            name: .exportDidFinish,
                            object: self.commandScope,
                            userInfo: ["success": true, "url": url]
                        )
                    } catch {
                        NotificationCenter.default.post(
                            name: .exportDidFinish,
                            object: self.commandScope,
                            userInfo: ["success": false, "error": error.localizedDescription]
                        )
                    }
                }
            }

            docxExportObserver = NotificationCenter.default.addObserver(
                forName: .exportDOCXRequest,
                object: commandScope,
                queue: .main
            ) { [weak self] notification in
                guard let userInfo = notification.userInfo,
                      let url = userInfo["url"] as? URL else { return }
                let includeTOC = userInfo["includeTOC"] as? Bool ?? false
                let applyCSS = userInfo["applyCSS"] as? Bool ?? true

                Task { @MainActor in
                    guard let self else { return }
                    do {
                        try await self.exportDOCX(
                            to: url,
                            options: DocumentExportOptions(
                                includeTOC: includeTOC,
                                applyCSS: applyCSS
                            )
                        )
                        NotificationCenter.default.post(
                            name: .exportDidFinish,
                            object: self.commandScope,
                            userInfo: ["success": true, "url": url]
                        )
                    } catch {
                        NotificationCenter.default.post(
                            name: .exportDidFinish,
                            object: self.commandScope,
                            userInfo: ["success": false, "error": error.localizedDescription]
                        )
                    }
                }
            }
        }

        @MainActor
        private func exportPDF(to url: URL, margin: Double, includeTOC: Bool) async throws {
            guard !isExportingPDF else { throw PDFExportError.exportInProgress }
            guard let webView else { throw PDFExportError.webViewUnavailable }

            isExportingPDF = true
            defer { isExportingPDF = false }

            do {
                let tocTitle = String(localized: "outline.title", bundle: .appResources)
                let tocHTML = includeTOC
                    ? WebPreview.buildExportTOCHTML(
                        headings: viewModel?.headings ?? [],
                        fallbackHTML: viewModel?.renderedHTML ?? "",
                        tocTitle: tocTitle
                    )
                    : ""

                _ = try await webView.evaluateJavaScript(
                    WebPreview.jsPreparePDFExport(margin: margin, tocInnerHTML: tocHTML, tocTitle: tocTitle)
                )
                try await WebPreview.waitForExportLayout(in: webView)

                let pageCount = try await WebPreview.pdfPageCount(for: webView, margin: margin)
                let pdfData = try await createPaginatedPDFData(from: webView, pageCount: pageCount, margin: margin)
                guard !pdfData.isEmpty else { throw PDFExportError.emptyData }

                try await Task.detached(priority: .userInitiated) {
                    try pdfData.write(to: url, options: .atomic)
                }.value

                _ = try? await webView.evaluateJavaScript(WebPreview.jsCleanupPDFExport())
            } catch {
                _ = try? await webView.evaluateJavaScript(WebPreview.jsCleanupPDFExport())
                throw error
            }
        }

        @MainActor
        private func exportDOCX(to url: URL, options: DocumentExportOptions) async throws {
            guard !isExportingDOCX else { throw DOCXExportError.exportInProgress }
            guard let webView, let viewModel else { throw DOCXExportError.webViewUnavailable }

            isExportingDOCX = true
            defer { isExportingDOCX = false }

            try await WebPreview.waitForExportLayout(in: webView)
            let value = try await webView.callAsyncJavaScript(
                "return await \(WebPreview.jsRenderedHTMLForDOCX());",
                arguments: [:],
                in: nil,
                contentWorld: .page
            )
            guard let renderedHTML = value as? String, !renderedHTML.isEmpty else {
                throw DOCXExportError.emptyHTML
            }

            let documentDirectory = viewModel.resolveRenderingBase()
            let exportBodyHTML = await Task.detached(priority: .userInitiated) {
                LocalAssetService.prepareImageSourcesForExport(
                    in: renderedHTML,
                    relativeTo: documentDirectory
                )
            }.value

            try await DocumentExportService.exportDocx(
                viewModel: viewModel,
                to: url,
                options: options,
                renderedBodyHTML: exportBodyHTML
            )
        }

        @MainActor
        private func createPDFData(from webView: WKWebView, configuration: WKPDFConfiguration) async throws -> Data {
            try await withCheckedThrowingContinuation { continuation in
                webView.createPDF(configuration: configuration) { result in
                    continuation.resume(with: result)
                }
            }
        }

        @MainActor
        private func createPaginatedPDFData(from webView: WKWebView, pageCount: Int, margin: Double) async throws -> Data {
            let outputData = NSMutableData()
            var mediaBox = CGRect(origin: .zero, size: WebPreview.a4PageSize)
            guard let consumer = CGDataConsumer(data: outputData as CFMutableData),
                  let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
                throw PDFExportError.emptyData
            }

            for pageIndex in 0..<pageCount {
                let configuration = WebPreview.pdfConfiguration(pageIndex: pageIndex, margin: margin)
                let pageData = try await createPDFData(from: webView, configuration: configuration)
                guard let provider = CGDataProvider(data: pageData as CFData),
                      let document = CGPDFDocument(provider),
                      let page = document.page(at: 1) else {
                    throw PDFExportError.emptyData
                }

                context.beginPDFPage(nil)
                context.setFillColor(NSColor.white.cgColor)
                context.fill(mediaBox)
                context.saveGState()
                context.translateBy(x: margin, y: margin)
                context.drawPDFPage(page)
                context.restoreGState()
                context.endPDFPage()
            }

            context.closePDF()
            let data = outputData as Data
            guard !data.isEmpty else {
                throw PDFExportError.emptyData
            }
            return data
        }

        func applyScrollCommandIfNeeded(_ command: ScrollSyncCommand, in webView: WKWebView) {
            guard command.source == .editor else { return }
            guard lastAppliedScrollSequence != command.sequence else { return }
            lastAppliedScrollSequence = command.sequence
            pendingEditorScrollPercent = command.percent

            if !isPageReady && !webView.isLoading {
                isPageReady = true
            }
            if webView.isLoading || !isPageReady {
                return
            }
            applyLiveEditorScroll(command.percent, in: webView)
        }

        @MainActor func cleanup() {
            remoteScrollResetTask?.cancel()
            scrollApplyTask?.cancel()
            previewUpdateTask?.cancel()
            if let observer = scrollObserver {
                NotificationCenter.default.removeObserver(observer)
                scrollObserver = nil
            }
            if let observer = searchUpdateObserver {
                NotificationCenter.default.removeObserver(observer)
                searchUpdateObserver = nil
            }
            if let observer = searchNavigateObserver {
                NotificationCenter.default.removeObserver(observer)
                searchNavigateObserver = nil
            }
            if let observer = exportObserver {
                NotificationCenter.default.removeObserver(observer)
                exportObserver = nil
            }
            if let observer = docxExportObserver {
                NotificationCenter.default.removeObserver(observer)
                docxExportObserver = nil
            }
        }

        deinit {
            remoteScrollResetTask?.cancel()
            scrollApplyTask?.cancel()
            previewUpdateTask?.cancel()
            if let observer = scrollObserver {
                NotificationCenter.default.removeObserver(observer)
            }
            if let observer = searchUpdateObserver {
                NotificationCenter.default.removeObserver(observer)
            }
            if let observer = searchNavigateObserver {
                NotificationCenter.default.removeObserver(observer)
            }
            if let observer = exportObserver {
                NotificationCenter.default.removeObserver(observer)
            }
            if let observer = docxExportObserver {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isPageReady = true
            applyScrollAfterNavigation(in: webView)
            if pendingPreviewUpdate != nil {
                drainPreviewUpdatesIfPossible(in: webView)
                return
            }
            let query = viewModel?.searchQuery ?? ""
            guard !query.isEmpty else { return }
            Task { @MainActor in
                _ = try? await webView.callAsyncJavaScript(
                    """
                    await Promise.all([
                        window.__mdviewerCodePromise || true,
                        window.__mdviewerMathPromise || true,
                        window.__mdviewerMermaidPromise || true
                    ]);
                    highlightSearchKeyword(query);
                    """,
                    arguments: ["query": query],
                    in: nil,
                    contentWorld: .page
                )
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }

        private func scheduleRemoteScrollReset() {
            remoteScrollResetTask?.cancel()
            remoteScrollResetTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(ScrollSync.remoteScrollGuardMs))
                self?.isApplyingRemoteScroll = false
            }
        }

        /// Live editor drag: single JS apply, no retry sleeps, no native double-scroll.
        private func applyLiveEditorScroll(_ percent: Double, in webView: WKWebView) {
            let clamped = min(1.0, max(0.0, percent))
            guard abs(clamped - lastAppliedLiveScrollPercent) >= ScrollSync.minPercentDelta else { return }

            scrollApplyTask?.cancel()
            isApplyingRemoteScroll = true
            scheduleRemoteScrollReset()

            scrollApplyTask = Task { @MainActor [webView] in
                if let metrics = await runJavaScriptScroll(clamped, in: webView),
                   metrics.maxScroll > 1 {
                    lastAppliedLiveScrollPercent = clamped
                    return
                }
                applyNativeScroll(clamped, in: webView)
                lastAppliedLiveScrollPercent = clamped
            }
        }

        /// After HTML reload: layout may settle late — retry a few times only here.
        private func applyScrollAfterNavigation(in webView: WKWebView) {
            guard let percent = pendingEditorScrollPercent else { return }

            scrollApplyTask?.cancel()
            scrollApplyTask = Task { @MainActor [webView] in
                isApplyingRemoteScroll = true
                defer { scheduleRemoteScrollReset() }

                let clamped = min(1.0, max(0.0, percent))
                for attempt in 1...4 {
                    if Task.isCancelled { return }

                    if let metrics = await runJavaScriptScroll(clamped, in: webView),
                       metrics.maxScroll > 1 {
                        lastAppliedLiveScrollPercent = clamped
                        return
                    }

                    if attempt < 4 {
                        try? await Task.sleep(for: .milliseconds(attempt == 1 ? 16 : 48))
                    }
                }

                applyNativeScroll(clamped, in: webView)
                lastAppliedLiveScrollPercent = clamped
            }
        }

        private struct JSScrollMetrics {
            let maxScroll: Double
        }

        private func runJavaScriptScroll(
            _ percent: Double,
            in webView: WKWebView
        ) async -> JSScrollMetrics? {
            do {
                let value = try await webView.evaluateJavaScript("mdviewerApplyRemoteScroll(\(percent))")
                guard let dict = value as? [String: Any] else { return nil }
                let maxScroll = (dict["maxScroll"] as? NSNumber)?.doubleValue ?? 0
                return JSScrollMetrics(maxScroll: maxScroll)
            } catch {
                return nil
            }
        }

        /// Fallback when DOM scroll does not move the AppKit scroller (AX-visible).
        private func applyNativeScroll(_ percent: Double, in webView: WKWebView) {
            guard let scrollView = Self.bestScrollView(in: webView) else {
                AppLog.scroll.debug("PreviewView native scroll skipped: no usable NSScrollView in WKWebView tree")
                return
            }

            let visibleHeight = scrollView.contentView.bounds.height
            let documentHeight = scrollView.documentView?.frame.height
                ?? scrollView.documentView?.bounds.height
                ?? scrollView.contentView.documentRect.height
            let scrollableHeight = max(0, documentHeight - visibleHeight)
            guard scrollableHeight > 1 else {
                AppLog.scroll.debug("PreviewView native scroll skipped: scrollableHeight=\(scrollableHeight, privacy: .public)")
                return
            }

            let targetY = CGFloat(min(1.0, max(0.0, percent))) * scrollableHeight

            AppLog.scroll.debug("PreviewView native scroll targetY=\(targetY, privacy: .public) scrollableHeight=\(scrollableHeight, privacy: .public)")
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        /// Pick the scroll view with the largest scrollable document (not merely the first subview).
        private static func bestScrollView(in root: NSView) -> NSScrollView? {
            var best: NSScrollView?
            var bestScrollable: CGFloat = 0

            func visit(_ view: NSView) {
                if let scrollView = view as? NSScrollView {
                    let visible = scrollView.contentView.bounds.height
                    let documentHeight = scrollView.documentView?.frame.height
                        ?? scrollView.documentView?.bounds.height
                        ?? scrollView.contentView.documentRect.height
                    let scrollable = max(0, documentHeight - visible)
                    if scrollable > bestScrollable {
                        bestScrollable = scrollable
                        best = scrollView
                    }
                }
                for subview in view.subviews {
                    visit(subview)
                }
            }

            visit(root)
            return best
        }
    }
}
