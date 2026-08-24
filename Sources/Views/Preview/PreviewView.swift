// * Copyright © 2026  CHENXX & CHENXX.ORG. All rights reserved.
// * CHENXX.ORG 版权所有，全球范围内保留所有权利。
// * 项目名称：MarkdownViewer（墨阅）
// * 开发人员：Chen Xinxing（陈新兴）
// * 创建日期：2026
// *
// * Licensed under the MIT License.
// * See the LICENSE file in the project root for full license text.

import SwiftUI
import WebKit
import Foundation
import CoreGraphics

/// Renders Markdown as styled HTML in a WKWebView with CSS support.
struct PreviewView: View {
    @Bindable var viewModel: DocumentViewModel
    let commandScope: WindowCommandScope
    let scrollSyncCommand: ScrollSyncCommand?
    let onScroll: ((Double) -> Void)?
    @AppStorage("appTheme") private var appTheme: AppTheme = .system

    // Typography settings
    @AppStorage("editorFontSize") private var editorFontSize: Double = 15.0
    @AppStorage("editorFontFamily") private var editorFontFamily: String = "SF Pro"
    @AppStorage("editorLineHeight") private var editorLineHeight: Double = 1.6
    @AppStorage("previewTheme") private var previewTheme: String = "light"
    @AppStorage("allowRemoteImages") private var allowRemoteImages = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            WebPreview(
                viewModel: viewModel,
                html: viewModel.renderedHTML,
                css: viewModel.previewCSS,
                baseURL: viewModel.resolveRenderingBase(),
                scrollSessionKey: viewModel.fileURL?.path ?? "__default__",
                appTheme: appTheme,
                commandScope: commandScope,
                scrollSyncCommand: scrollSyncCommand,
                onScroll: onScroll,
                editorFontSize: editorFontSize,
                editorFontFamily: editorFontFamily,
                editorLineHeight: editorLineHeight,
                previewTheme: previewTheme,
                allowRemoteImages: allowRemoteImages
            )

            if viewModel.isRendering {
                ProgressView()
                    .scaleEffect(0.6)
                    .padding(8)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
                    .padding(12)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: viewModel.isRendering)
        .onReceive(NotificationCenter.default.publisher(for: .didDetectHeading)) { notification in
            if notification.object as? WindowCommandScope === commandScope,
               let anchorID = notification.userInfo?["anchorID"] as? String {
                viewModel.activeHeadingID = anchorID
            }
        }
    }
}

// MARK: - WKWebView Wrapper

struct WebPreview: NSViewRepresentable {
    static let a4PageSize = CGSize(width: 595.28, height: 841.89)

    let viewModel: DocumentViewModel
    let html: String
    let css: String
    let baseURL: URL?
    let scrollSessionKey: String
    let appTheme: AppTheme
    let commandScope: WindowCommandScope
    let scrollSyncCommand: ScrollSyncCommand?
    let onScroll: ((Double) -> Void)?

    // Typography properties
    let editorFontSize: Double
    let editorFontFamily: String
    let editorLineHeight: Double
    let previewTheme: String
    let allowRemoteImages: Bool

    /// `mermaid.min.js` loaded once and injected as a `WKUserScript` (saves ~3 MB of string allocation per reload).
    /// Lives on the configuration so it's shared by every navigation in the web view.
    private static let mermaidUserScript: WKUserScript? = {
        guard let url = Bundle.appResources.url(forResource: "mermaid", withExtension: "min.js"),
              let source = try? String(contentsOf: url, encoding: .utf8), !source.isEmpty else { return nil }
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }()

    /// MathJax 在 HTML 解析阶段同步启动；字体分片通过受限自定义协议按需加载。
    static func mathJaxBootstrapHTML(nonce: String) -> String {
        let origin = MathJaxResourceSchemeHandler.origin
        return """
        <script nonce="\(nonce)">
        window.MathJax = {
          loader: {
            paths: {
              mathjax: '\(origin)',
              'mathjax-newcm': '\(origin)/fonts/mathjax-newcm-font'
            },
            failed: function(error) {
              window.__mdviewerMathError = String(error && error.message ? error.message : error);
              console.error('MathJax loader error:', error);
            }
          },
          tex: {
            inlineMath: [['\\\\(', '\\\\)']],
            displayMath: [['\\\\[', '\\\\]']],
            processEscapes: true,
            processEnvironments: true
          },
          svg: { fontCache: 'local' },
          options: {
            enableMenu: false,
            skipHtmlTags: ['script', 'noscript', 'style', 'textarea', 'pre', 'code']
          },
          startup: { typeset: false }
        };
        </script>
        <script nonce="\(nonce)" src="\(origin)/tex-svg.js"></script>
        """
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "headingInView")
        config.userContentController.add(context.coordinator, name: "previewScroll")
        config.userContentController.add(context.coordinator, name: "searchMatchesCount")
        if let mermaid = Self.mermaidUserScript {
            config.userContentController.addUserScript(mermaid)
        }
        config.setURLSchemeHandler(context.coordinator.mathJaxResourceHandler, forURLScheme: MathJaxResourceSchemeHandler.scheme)
        config.setURLSchemeHandler(context.coordinator.localAssetResourceHandler, forURLScheme: LocalAssetService.scheme)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
#if DEBUG
        webView.isInspectable = true
#endif

        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.webView = webView
        context.coordinator.onScroll = onScroll
        context.coordinator.viewModel = viewModel
        context.coordinator.localAssetResourceHandler.setDocumentDirectory(baseURL)
        applyPreviewAppearance(to: webView)

        let bodyChanged = context.coordinator.lastBody != html
        let styleChanged = context.coordinator.lastCSS != css
                           || context.coordinator.lastFontSize != editorFontSize
                           || context.coordinator.lastFontFamily != editorFontFamily
                           || context.coordinator.lastLineHeight != editorLineHeight
                           || context.coordinator.lastPreviewTheme != previewTheme
        let needsNavigation = context.coordinator.lastScrollSessionKey == nil
                              || context.coordinator.lastDocumentBaseURL != baseURL
                              || context.coordinator.lastScrollSessionKey != scrollSessionKey
                              || context.coordinator.lastAppTheme != appTheme
                              || context.coordinator.lastAllowsRemoteImages != allowRemoteImages

        context.coordinator.lastCSS = css
        context.coordinator.lastDocumentBaseURL = baseURL
        context.coordinator.lastScrollSessionKey = scrollSessionKey
        context.coordinator.lastAppTheme = appTheme
        context.coordinator.lastBody = html
        context.coordinator.lastFontSize = editorFontSize
        context.coordinator.lastFontFamily = editorFontFamily
        context.coordinator.lastLineHeight = editorLineHeight
        context.coordinator.lastPreviewTheme = previewTheme
        context.coordinator.lastAllowsRemoteImages = allowRemoteImages

        if needsNavigation {
            let fullHTML = wrapInHTMLTemplate(
                body: html,
                css: css,
                documentBaseURL: baseURL,
                scrollSessionKey: scrollSessionKey
            )
            context.coordinator.loadPreview(html: fullHTML, in: webView, baseURL: baseURL)
        } else if bodyChanged || styleChanged {
            context.coordinator.updatePreview(
                bodyHTML: bodyChanged ? html : nil,
                customCSS: css,
                themeCSS: previewThemeCSS(),
                searchQuery: viewModel.searchQuery,
                in: webView
            )
        }

        if context.coordinator.scrollObserver == nil {
            context.coordinator.setupNotifications()
        }

        if let scrollSyncCommand {
            context.coordinator.applyScrollCommandIfNeeded(scrollSyncCommand, in: webView)
        }
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "headingInView")
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "previewScroll")
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "searchMatchesCount")
        coordinator.cleanup()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(commandScope: commandScope, viewModel: viewModel)
    }

}
