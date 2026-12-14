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
import PDFKit
import WebKit

private final class PDFPrintDelegate: NSObject, @unchecked Sendable {
    private let continuation: CheckedContinuation<Bool, Never>

    init(_ continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    @objc nonisolated func finished(_ operation: NSPrintOperation, success: Bool, context: UnsafeMutableRawPointer?) {
        continuation.resume(returning: success)
    }
}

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
        private var pdfPrintDelegate: PDFPrintDelegate?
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
            case preparationFailed
            case printFailed

            var errorDescription: String? {
                switch self {
                case .exportInProgress:
                    return "PDF 导出正在进行，请稍后再试。"
                case .webViewUnavailable:
                    return "预览视图尚未准备好，无法导出 PDF。"
                case .preparationFailed:
                    return "PDF 排版准备失败，请重试。"
                case .printFailed:
                    return "PDF 生成失败，原文件未更改。"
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
        private var observers: [any NSObjectProtocol] = []
        var hasRegisteredNotifications: Bool { !observers.isEmpty }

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
            guard observers.isEmpty else { return }

            let center = NotificationCenter.default
            observers.append(center.addObserver(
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
            })

            observers.append(center.addObserver(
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
            })

            observers.append(center.addObserver(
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
            })

            observers.append(center.addObserver(
                forName: .exportPDFRequest,
                object: commandScope,
                queue: .main
            ) { [weak self] notification in
                guard let userInfo = notification.userInfo,
                      let url = userInfo["url"] as? URL else { return }

                let options = (userInfo["options"] as? PDFExportOptions) ?? PDFExportOptions()

                Task { @MainActor in
                    guard let self else { return }
                    do {
                        try await self.exportPDF(to: url, options: options)
                        self.postExportResult(success: true, url: url)
                    } catch {
                        self.postExportResult(success: false, error: error)
                    }
                }
            })

            observers.append(center.addObserver(
                forName: .printDocumentRequest,
                object: commandScope,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.printDocument()
                }
            })

            observers.append(center.addObserver(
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
                        self.postExportResult(success: true, url: url)
                    } catch {
                        self.postExportResult(success: false, error: error)
                    }
                }
            })
        }

        private func postExportResult(success: Bool, url: URL? = nil, error: (any Error)? = nil) {
            var userInfo: [String: Any] = ["success": success]
            if let url { userInfo["url"] = url }
            if let error {
                if let nsError = error as NSError?, let jsMsg = nsError.userInfo["WKJavaScriptExceptionMessage"] as? String {
                    userInfo["error"] = "\(error.localizedDescription) (\(jsMsg))"
                } else {
                    userInfo["error"] = error.localizedDescription
                }
            }
            NotificationCenter.default.post(name: .exportDidFinish, object: commandScope, userInfo: userInfo)
        }

        @MainActor
        private func exportPDF(to url: URL, options: PDFExportOptions) async throws {
            guard !isExportingPDF else { throw PDFExportError.exportInProgress }
            guard let webView, let window = webView.window else { throw PDFExportError.webViewUnavailable }

            isExportingPDF = true
            defer { isExportingPDF = false }

            do {
                let tocTitle = String(localized: "outline.title", bundle: .appResources)
                let tocHTML = options.includeTOC
                    ? WebPreview.buildExportTOCHTML(
                        headings: viewModel?.headings ?? [],
                        tocTitle: tocTitle
                    )
                    : ""

                let prepared = try await webView.evaluateJavaScript(
                    WebPreview.jsPreparePDFExport(options: options, tocInnerHTML: tocHTML)
                )
                guard prepared as? Bool == true else { throw PDFExportError.preparationFailed }
                try await WebPreview.waitForExportLayout(in: webView)

                let temporaryURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("markdownviewer-\(UUID().uuidString).pdf")
                defer { try? FileManager.default.removeItem(at: temporaryURL) }

                // 优先使用 WebKit 原生矢量打印管线生成真正的无损分页 PDF
                let printInfo = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
                printInfo.paperSize = options.paperSize.sizePoints
                printInfo.orientation = options.orientation == .landscape ? .landscape : .portrait
                printInfo.topMargin = options.margin
                printInfo.bottomMargin = options.margin
                printInfo.leftMargin = options.margin
                printInfo.rightMargin = options.margin
                printInfo.isHorizontallyCentered = true
                printInfo.isVerticallyCentered = false
                printInfo.horizontalPagination = .fit
                printInfo.verticalPagination = .automatic
                printInfo.jobDisposition = .save
                printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = temporaryURL

                let printOperation = webView.printOperation(with: printInfo)
                printOperation.showsPrintPanel = false
                printOperation.showsProgressPanel = false

                printOperation.canSpawnSeparateThread = true
                let printSuccess: Bool = await withCheckedContinuation { continuation in
                    let delegate = PDFPrintDelegate(continuation)
                    pdfPrintDelegate = delegate
                    printOperation.runModal(for: window, delegate: delegate,
                        didRun: #selector(PDFPrintDelegate.finished(_:success:context:)), contextInfo: nil)
                }
                pdfPrintDelegate = nil
                _ = try? await webView.evaluateJavaScript(WebPreview.jsCleanupPDFExport())

                guard printSuccess else { throw PDFExportError.printFailed }
                try await Task.detached(priority: .userInitiated) {
                    guard let document = PDFDocument(url: temporaryURL), document.pageCount > 0 else {
                        throw PDFExportError.printFailed
                    }
                    let data = try Data(contentsOf: temporaryURL, options: .mappedIfSafe)
                    guard !data.isEmpty else { throw PDFExportError.printFailed }
                    try data.write(to: url, options: .atomic)
                }.value
            } catch {
                _ = try? await webView.evaluateJavaScript(WebPreview.jsCleanupPDFExport())
                throw error
            }
        }

        @MainActor
        func printDocument() {
            guard let webView, let window = webView.window else { return }
            let printInfo = NSPrintInfo.shared.copy() as! NSPrintInfo
            printInfo.isHorizontallyCentered = true
            printInfo.isVerticallyCentered = false
            let printOperation = webView.printOperation(with: printInfo)
            printOperation.showsPrintPanel = true
            printOperation.showsProgressPanel = true
            printOperation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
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
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers.removeAll()
        }

        deinit {
            remoteScrollResetTask?.cancel()
            scrollApplyTask?.cancel()
            previewUpdateTask?.cancel()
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
