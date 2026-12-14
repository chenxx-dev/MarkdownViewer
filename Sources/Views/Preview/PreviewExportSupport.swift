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

// MARK: - PDF Export Options

public struct PDFExportOptions: Sendable {
    public enum PaperSize: String, CaseIterable, Sendable {
        case a4 = "a4"
        case letter = "letter"
        case a5 = "a5"

        public var localizedName: String {
            switch self {
            case .a4: return String(localized: "export.paper.a4", bundle: .appResources)
            case .letter: return String(localized: "export.paper.letter", bundle: .appResources)
            case .a5: return String(localized: "export.paper.a5", bundle: .appResources)
            }
        }

        public var displayNameZh: String { localizedName }

        public var sizePoints: CGSize {
            switch self {
            case .a4: return CGSize(width: 595.28, height: 841.89)
            case .letter: return CGSize(width: 612.0, height: 792.0)
            case .a5: return CGSize(width: 419.53, height: 595.28)
            }
        }

        public var cssSizeName: String {
            switch self {
            case .a4: return "A4"
            case .letter: return "letter"
            case .a5: return "A5"
            }
        }
    }

    public enum Orientation: String, CaseIterable, Sendable {
        case portrait = "portrait"
        case landscape = "landscape"

        public var localizedName: String {
            switch self {
            case .portrait: return String(localized: "export.orientation.portrait", bundle: .appResources)
            case .landscape: return String(localized: "export.orientation.landscape", bundle: .appResources)
            }
        }

        public var displayNameZh: String { localizedName }
    }

    public var paperSize: PaperSize = .a4
    public var orientation: Orientation = .portrait
    public var margin: Double = 36.0 // points (约 12.7mm)
    public var includeTOC: Bool = true
    public var headerText: String = ""
    public var footerText: String = ""
    public var enableWatermark: Bool = false
    public var watermarkText: String = ""
    public var watermarkOpacity: Double = 0.12

    public init(
        paperSize: PaperSize = .a4,
        orientation: Orientation = .portrait,
        margin: Double = 36.0,
        includeTOC: Bool = true,
        headerText: String = "",
        footerText: String = "",
        enableWatermark: Bool = false,
        watermarkText: String = "",
        watermarkOpacity: Double = 0.12
    ) {
        self.paperSize = paperSize
        self.orientation = orientation
        self.margin = margin
        self.includeTOC = includeTOC
        self.headerText = headerText
        self.footerText = footerText
        self.enableWatermark = enableWatermark
        self.watermarkText = watermarkText
        self.watermarkOpacity = watermarkOpacity
    }
}

extension WebPreview {
    // MARK: - Export Support

    static func htmlEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Restrict anchor IDs used in export TOC links to safe fragment characters.
    static func exportSafeAnchorID(_ id: String) -> String {
        let filtered = id.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_"
        }
        let safe = String(String.UnicodeScalarView(filtered))
        return safe.isEmpty ? "heading" : safe
    }

    private static func exportTOCLink(anchorID: String, text: String, indent: Int) -> String {
        let safeID = exportSafeAnchorID(anchorID)
        return "<li style=\"padding-left:\(indent)px\"><a href=\"#\(safeID)\">\(htmlEscape(text))</a></li>"
    }

    static func buildExportTOCHTML(headings: [MarkdownParser.Heading], tocTitle: String) -> String {
        guard !headings.isEmpty else { return "" }
        var html = "<h2>\(htmlEscape(tocTitle))</h2><ul>"
        for heading in headings {
            let indent = max(0, heading.level - 1) * 16
            html += exportTOCLink(anchorID: heading.anchorID, text: heading.text, indent: indent)
        }
        html += "</ul>"
        return html
    }

    /// 注入针对专业 PDF 导出与打印的高级样式（包括防截断规则、纸张规格、水印与目录）。
    static func jsPreparePDFExport(options: PDFExportOptions, tocInnerHTML: String) -> String {
        let tocLiteral = tocInnerHTML.isEmpty ? "null" : "'\(jsStringLiteral(tocInnerHTML))'"
        let headerTextLiteral = "'\(jsStringLiteral(options.headerText))'"
        let footerTextLiteral = "'\(jsStringLiteral(options.footerText))'"
        let watermarkTextLiteral = "'\(jsStringLiteral(options.watermarkText))'"
        let enableWatermark = options.enableWatermark && !options.watermarkText.isEmpty
        let watermarkOpacity = options.watermarkOpacity
        let margin = options.margin
        let paperSizeCSS = options.paperSize.cssSizeName
        let orientationCSS = options.orientation.rawValue

        return """
        (function() {
          try {
            document.getElementById('pdf-export-style')?.remove();
            document.getElementById('pdf-export-toc')?.remove();
            document.getElementById('pdf-export-header')?.remove();
            document.getElementById('pdf-export-footer')?.remove();
            document.getElementById('pdf-export-watermark')?.remove();

            const style = document.createElement('style');
            style.id = 'pdf-export-style';
            style.textContent = `
                @media print {
                    @page {
                        size: \(paperSizeCSS) \(orientationCSS);
                        margin: \(margin)pt;
                    }
                    html, body {
                        width: 100% !important;
                        height: auto !important;
                        margin: 0 !important;
                        padding: 0 !important;
                        background: #ffffff !important;
                        color: #1e293b !important;
                        -webkit-print-color-adjust: exact !important;
                        print-color-adjust: exact !important;
                    }
                    #content, .markdown-body {
                        box-sizing: border-box !important;
                        width: 100% !important;
                        max-width: none !important;
                        margin: 0 !important;
                        padding: 0 !important;
                    }
                    /* 防截断保护 */
                    pre, blockquote, table, figure, img, .mermaid, .math-display, mjx-container, .katex-display, .katex-display-block {
                        break-inside: avoid !important;
                        page-break-inside: avoid !important;
                    }
                    h1, h2, h3, h4, h5, h6 {
                        break-after: avoid !important;
                        page-break-after: avoid !important;
                    }
                    table thead {
                        display: table-header-group !important;
                    }
                    table tr {
                        break-inside: avoid !important;
                        page-break-inside: avoid !important;
                    }
                    .export-toc {
                        break-after: page !important;
                        page-break-after: always !important;
                        margin-bottom: 2.5em !important;
                        padding: 1.5em !important;
                        background: #f8fafc !important;
                        border-radius: 8px !important;
                        border: 1px solid #e2e8f0 !important;
                    }
                    .export-toc h2 {
                        margin-top: 0 !important;
                        padding-bottom: 0.4em !important;
                        border-bottom: 1.5px solid #cbd5e1 !important;
                    }
                    .export-toc ul {
                        list-style: none !important;
                        padding-left: 0 !important;
                        margin: 0 !important;
                    }
                    .export-toc li {
                        line-height: 1.8 !important;
                        margin-bottom: 0.2em !important;
                    }
                    .export-toc a {
                        color: #1e293b !important;
                        text-decoration: none !important;
                    }
                    .pdf-page-break-indicator {
                        page-break-after: always !important;
                        break-after: page !important;
                        height: 0 !important;
                        margin: 0 !important;
                        padding: 0 !important;
                        border: none !important;
                        visibility: hidden !important;
                    }
                }
            `;
            document.head.appendChild(style);
            document.documentElement.classList.add('pdf-exporting');

            const escapeHTML = function(value) {
                return String(value).replace(/[&<>"']/g, function(ch) {
                    return ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[ch];
                });
            };

            const container = document.getElementById('content');
            if (container) {
                // 1. 注入目录 (TOC)
                let tocHTML = \(tocLiteral);
                if (tocHTML) {
                    const nav = document.createElement('nav');
                    nav.id = 'pdf-export-toc';
                    nav.className = 'export-toc';
                    nav.innerHTML = tocHTML;
                    container.prepend(nav);
                }

                // 2. 注入页眉条 (Header)
                const headerText = \(headerTextLiteral);
                if (headerText && headerText.trim().length > 0) {
                    const headerEl = document.createElement('div');
                    headerEl.id = 'pdf-export-header';
                    headerEl.style.cssText = 'padding-bottom: 10px; margin-bottom: 24px; border-bottom: 1px solid #cbd5e1; font-size: 11px; color: #64748b; font-family: system-ui, sans-serif; display: flex; justify-content: space-between; align-items: center;';
                    headerEl.innerHTML = '<span>' + escapeHTML(headerText.trim()) + '</span><span>MarkdownViewer 墨阅</span>';
                    container.prepend(headerEl);
                }

                // 3. 注入页脚条 (Footer)
                const footerText = \(footerTextLiteral);
                if (footerText && footerText.trim().length > 0) {
                    const footerEl = document.createElement('div');
                    footerEl.id = 'pdf-export-footer';
                    footerEl.style.cssText = 'padding-top: 14px; margin-top: 32px; border-top: 1px solid #e2e8f0; font-size: 11px; color: #94a3b8; font-family: system-ui, sans-serif; text-align: center;';
                    footerEl.textContent = footerText.trim();
                    container.appendChild(footerEl);
                }
            }

            // 4. 注入半透明背景水印 (Watermark)
            if (\(enableWatermark)) {
                const wm = document.createElement('div');
                wm.id = 'pdf-export-watermark';
                wm.style.cssText = 'position: fixed; inset: 0; width: 100%; height: 100%; pointer-events: none; z-index: 99999; overflow: hidden; opacity: \(watermarkOpacity);';
                const wmText = escapeHTML(\(watermarkTextLiteral));
                wm.innerHTML = '<svg width="100%" height="100%" xmlns="http://www.w3.org/2000/svg"><defs><pattern id="mdviewer-wm-pat" width="280" height="200" patternUnits="userSpaceOnUse" patternTransform="rotate(-30)"><text x="20" y="100" fill="#475569" font-size="20" font-family="system-ui, -apple-system, sans-serif" font-weight="700">' + wmText + '</text></pattern></defs><rect width="100%" height="100%" fill="url(#mdviewer-wm-pat)" /></svg>';
                document.body.appendChild(wm);
            }
            return true;
        } catch (e) {
            console.warn('PDF export prep warning:', e);
            return false;
        }
    })();
    """
    }

    static func jsCleanupPDFExport() -> String {
        """
        (function() {
            try {
                document.getElementById('pdf-export-style')?.remove();
                document.getElementById('pdf-export-toc')?.remove();
                document.getElementById('pdf-export-header')?.remove();
                document.getElementById('pdf-export-footer')?.remove();
                document.getElementById('pdf-export-watermark')?.remove();
                document.documentElement.classList.remove('pdf-exporting');
            } catch (e) {}
        })();
        """
    }

    /// 等待字体、图片、Mermaid 与 MathJax 完成布局后再测量或冻结导出内容（带安全超时与非阻塞降级）。
    static func jsWaitForExportReady() -> String {
        """
        (function() {
            return new Promise(function(resolve) {
                var timer = setTimeout(function() {
                    resolve(true);
                }, 1500);

                function safeFinish() {
                    clearTimeout(timer);
                    resolve(true);
                }

                try {
                    var waitList = [];
                    if (window.__mdviewerCodePromise) waitList.push(Promise.resolve(window.__mdviewerCodePromise).catch(function() { return true; }));
                    if (window.__mdviewerMathPromise) waitList.push(Promise.resolve(window.__mdviewerMathPromise).catch(function() { return true; }));
                    if (window.__mdviewerMermaidPromise) waitList.push(Promise.resolve(window.__mdviewerMermaidPromise).catch(function() { return true; }));
                    if (document.fonts && document.fonts.ready) waitList.push(Promise.resolve(document.fonts.ready).catch(function() { return true; }));
                    Array.from(document.images).forEach(function(image) {
                        if (!image.complete) waitList.push(new Promise(function(done) {
                            image.addEventListener('load', done, { once: true });
                            image.addEventListener('error', done, { once: true });
                        }));
                    });

                    Promise.all(waitList).then(function() {
                        setTimeout(safeFinish, 80);
                    }).catch(safeFinish);
                } catch (e) {
                    safeFinish();
                }
            });
        })();
        """
    }

    static func waitForExportLayout(in webView: WKWebView) async throws {
        _ = try await webView.callAsyncJavaScript(
            "return await \(jsWaitForExportReady());",
            arguments: [:],
            in: nil,
            contentWorld: .page
        )
    }

    /// 克隆当前已排版 DOM，并将公式与 Mermaid SVG 转为内嵌 PNG，供 DOCX HTML 导入器使用。
    static func jsRenderedHTMLForDOCX() -> String {
        """
        (async function() {
            const source = document.getElementById('content');
            if (!source) throw new Error('Preview content is unavailable');
            const clone = source.cloneNode(true);

            clone.querySelectorAll('mark.search-match').forEach(function(mark) {
                mark.replaceWith(document.createTextNode(mark.textContent || ''));
            });

            const liveSVGs = Array.from(source.querySelectorAll('mjx-container svg, .mermaid svg'));
            const clonedSVGs = Array.from(clone.querySelectorAll('mjx-container svg, .mermaid svg'));
            if (liveSVGs.length !== clonedSVGs.length) {
                throw new Error('Rendered preview snapshot is inconsistent');
            }

            async function svgToPNG(svg) {
                const copy = svg.cloneNode(true);
                if (!copy.getAttribute('xmlns')) copy.setAttribute('xmlns', 'http://www.w3.org/2000/svg');
                const rect = svg.getBoundingClientRect();
                const width = Math.max(1, Math.ceil(rect.width || Number(svg.getAttribute('width')) || 1));
                const height = Math.max(1, Math.ceil(rect.height || Number(svg.getAttribute('height')) || 1));
                const scale = Math.max(1, Math.min(2, 4096 / Math.max(width, height)));
                const blob = new Blob([new XMLSerializer().serializeToString(copy)], { type: 'image/svg+xml' });
                const objectURL = URL.createObjectURL(blob);

                try {
                    const image = await new Promise(function(resolve, reject) {
                        const value = new Image();
                        value.onload = function() { resolve(value); };
                        value.onerror = reject;
                        value.src = objectURL;
                    });
                    const canvas = document.createElement('canvas');
                    canvas.width = Math.max(1, Math.ceil(width * scale));
                    canvas.height = Math.max(1, Math.ceil(height * scale));
                    const context = canvas.getContext('2d');
                    if (!context) throw new Error('Canvas context is unavailable');
                    context.scale(scale, scale);
                    context.drawImage(image, 0, 0, width, height);
                    return { dataURL: canvas.toDataURL('image/png'), width: width, height: height };
                } finally {
                    URL.revokeObjectURL(objectURL);
                }
            }

            for (let index = 0; index < liveSVGs.length; index++) {
                const liveSVG = liveSVGs[index];
                const clonedSVG = clonedSVGs[index];
                const liveWrapper = liveSVG.closest('mjx-container, .mermaid');
                const clonedWrapper = clonedSVG.closest('mjx-container, .mermaid');
                if (!liveWrapper || !clonedWrapper) {
                    throw new Error('Rendered SVG wrapper is unavailable');
                }

                const rendered = await svgToPNG(liveSVG);
                const image = document.createElement('img');
                image.src = rendered.dataURL;
                image.width = rendered.width;
                image.height = rendered.height;
                image.alt = liveWrapper.getAttribute('aria-label') || 'Rendered expression';
                image.style.maxWidth = '100%';
                if (liveWrapper.matches('mjx-container:not([display="true"])')) {
                    image.style.verticalAlign = 'middle';
                } else {
                    image.style.display = 'block';
                    image.style.margin = '12pt auto';
                }
                clonedWrapper.replaceWith(image);
            }

            return clone.innerHTML;
        })();
        """
    }

}
