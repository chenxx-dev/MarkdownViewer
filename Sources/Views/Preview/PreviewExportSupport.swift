// * Copyright © 2026  CHENXX & CHENXX.ORG. All rights reserved.
// * CHENXX.ORG 版权所有，全球范围内保留所有权利。
// * 项目名称：MarkdownViewer（墨阅）
// * 开发人员：Chen Xinxing（陈新兴）
// * 创建日期：2026
// *
// * Licensed under the MIT License.
// * See the LICENSE file in the project root for full license text.

import CoreGraphics
import Foundation
import WebKit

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

    static func buildExportTOCHTML(headings: [MarkdownParser.Heading], fallbackHTML: String, tocTitle: String) -> String {
        let headingTOC = buildExportTOCHTML(headings: headings, tocTitle: tocTitle)
        if !headingTOC.isEmpty { return headingTOC }
        return buildExportTOCHTML(fromHTML: fallbackHTML, tocTitle: tocTitle)
    }

    private static func buildExportTOCHTML(fromHTML html: String, tocTitle: String) -> String {
        let pattern = #"<h([1-6])\b([^>]*)>(.*?)</h\1>"#
        let idPattern = #"id="([^"]+)""#
        let tagPattern = #"<[^>]+>"#
        guard let headingRegex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let idRegex = try? NSRegularExpression(pattern: idPattern, options: [.caseInsensitive]),
              let tagRegex = try? NSRegularExpression(pattern: tagPattern, options: [.caseInsensitive]) else {
            return ""
        }

        let range = NSRange(html.startIndex..., in: html)
        let matches = headingRegex.matches(in: html, range: range)
        guard !matches.isEmpty else { return "" }

        var result = "<h2>\(htmlEscape(tocTitle))</h2><ul>"
        for (index, match) in matches.enumerated() {
            guard let levelRange = Range(match.range(at: 1), in: html),
                  let attributesRange = Range(match.range(at: 2), in: html),
                  let innerRange = Range(match.range(at: 3), in: html) else { continue }

            let level = Int(html[levelRange]) ?? 1
            let attributes = String(html[attributesRange])
            let idMatch = idRegex.firstMatch(in: attributes, range: NSRange(attributes.startIndex..., in: attributes))
            let anchorID: String
            if let idMatch, let idRange = Range(idMatch.range(at: 1), in: attributes) {
                anchorID = String(attributes[idRange])
            } else {
                anchorID = "export-heading-\(index)"
            }

            let rawInner = String(html[innerRange])
            let plainRange = NSRange(rawInner.startIndex..., in: rawInner)
            let plainText = tagRegex.stringByReplacingMatches(in: rawInner, range: plainRange, withTemplate: "")
            let indent = max(0, level - 1) * 16
            result += exportTOCLink(anchorID: anchorID, text: htmlDecoded(plainText), indent: indent)
        }
        result += "</ul>"
        return result
    }

    private static func htmlDecoded(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    static func jsPreparePDFExport(margin: Double, tocInnerHTML: String, tocTitle: String) -> String {
        let tocLiteral = tocInnerHTML.isEmpty ? "null" : "'\(jsStringLiteral(tocInnerHTML))'"
        let tocTitleLiteral = "'\(jsStringLiteral(tocTitle))'"
        let pageWidth = a4PageSize.width
        let contentWidth = max(1, pageWidth - margin * 2)
        return """
        (function() {
            document.getElementById('pdf-export-style')?.remove();
            document.getElementById('pdf-export-toc')?.remove();
            document.getElementById('pdf-margin-style')?.remove();

            const style = document.createElement('style');
            style.id = 'pdf-export-style';
            style.textContent = 'html.pdf-exporting, html.pdf-exporting body { width: \(pageWidth)px !important; min-width: \(pageWidth)px !important; height: auto !important; margin: 0 !important; padding: 0 !important; overflow: visible !important; background: #ffffff !important; -webkit-print-color-adjust: exact; print-color-adjust: exact; } \
                html.pdf-exporting #content, html.pdf-exporting .markdown-body { box-sizing: border-box !important; width: \(pageWidth)px !important; max-width: \(pageWidth)px !important; min-height: 100vh !important; margin: 0 !important; padding: \(margin)px !important; } \
                html.pdf-exporting #content > * { max-width: \(contentWidth)px !important; } \
                @media print { \
                @page { size: A4; margin: \(margin)pt; } \
                html, body { height: auto !important; overflow: visible !important; -webkit-print-color-adjust: exact; print-color-adjust: exact; } \
                #content, .markdown-body { max-width: none !important; width: auto !important; margin: 0 !important; padding: 0 !important; } \
                pre, blockquote, table, figure, img, .mermaid, .math-display, mjx-container { break-inside: avoid-page; page-break-inside: avoid; } \
                h1, h2, h3, h4, h5, h6 { break-after: avoid-page; page-break-after: avoid; } \
                .export-toc { break-after: page; page-break-after: always; margin-bottom: 2em; } \
                .export-toc ul { list-style: none; padding-left: 0; margin: 0; } \
                .export-toc li { line-height: 1.6; } \
                .export-toc a { color: inherit; text-decoration: none; } \
            }';
            document.head.appendChild(style);
            document.documentElement.classList.add('pdf-exporting');

            const escapeHTML = function(value) {
                return String(value).replace(/[&<>"']/g, function(ch) {
                    return ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[ch];
                });
            };
            const buildTOCFromDOM = function(container) {
                const headings = Array.from(container.querySelectorAll('h1, h2, h3, h4, h5, h6'))
                    .filter(function(heading) { return heading.textContent.trim().length > 0; });
                if (headings.length === 0) return '';
                let html = '<h2>' + escapeHTML(\(tocTitleLiteral)) + '</h2><ul>';
                headings.forEach(function(heading, index) {
                    if (!heading.id) heading.id = 'export-heading-' + index;
                    const level = Math.max(1, Math.min(6, Number(heading.tagName.substring(1)) || 1));
                    const indent = Math.max(0, level - 1) * 16;
                    html += '<li style="padding-left:' + indent + 'px"><a href="#' + escapeHTML(heading.id) + '">' + escapeHTML(heading.textContent.trim()) + '</a></li>';
                });
                html += '</ul>';
                return html;
            };
            let tocHTML = \(tocLiteral);
            if (tocHTML) {
                const container = document.getElementById('content');
                if (container) {
                    const nav = document.createElement('nav');
                    nav.id = 'pdf-export-toc';
                    nav.className = 'export-toc';
                    nav.innerHTML = tocHTML;
                    container.prepend(nav);
                }
            } else {
                const container = document.getElementById('content');
                const generatedTOC = container ? buildTOCFromDOM(container) : '';
                if (generatedTOC) {
                    const nav = document.createElement('nav');
                    nav.id = 'pdf-export-toc';
                    nav.className = 'export-toc';
                    nav.innerHTML = generatedTOC;
                    container.prepend(nav);
                }
            }
        })();
        """
    }

    static func jsCleanupPDFExport() -> String {
        """
        (function() {
            document.getElementById('pdf-export-style')?.remove();
            document.getElementById('pdf-export-toc')?.remove();
            document.getElementById('pdf-margin-style')?.remove();
            document.documentElement.classList.remove('pdf-exporting');
        })();
        """
    }

    /// 等待字体、图片、Mermaid 与 MathJax 完成布局后再测量或冻结导出内容。
    static func jsWaitForExportReady() -> String {
        """
        (function() {
            return new Promise(function(resolve, reject) {
                var settled = false;
                var timer = setTimeout(function() {
                    if (settled) return;
                    settled = true;
                    reject(new Error('Preview layout timed out'));
                }, 10000);

                function finish(value) {
                    if (settled) return;
                    settled = true;
                    clearTimeout(timer);
                    resolve(value);
                }

                function fail(error) {
                    if (settled) return;
                    settled = true;
                    clearTimeout(timer);
                    reject(error instanceof Error ? error : new Error(String(error)));
                }

                function imagesReady() {
                    var images = Array.from(document.images || []);
                    return Promise.all(images.map(function(img) {
                        if (img.complete) return Promise.resolve(true);
                        return new Promise(function(done) {
                            img.addEventListener('load', function() { done(true); }, { once: true });
                            img.addEventListener('error', function() { done(false); }, { once: true });
                        });
                    }));
                }

                function nextFrame() {
                    return new Promise(function(done) { requestAnimationFrame(function() { done(true); }); });
                }

                Promise.resolve(window.__mdviewerCodePromise || true)
                    .then(function() { return Promise.resolve(window.__mdviewerMathPromise || true); })
                    .then(function(mathReady) {
                        if (document.querySelector('.math-inline, .math-display') &&
                            (mathReady !== true || window.__mdviewerMathError)) {
                            throw new Error(window.__mdviewerMathError || 'MathJax rendering failed');
                        }
                        return Promise.resolve(window.__mdviewerMermaidPromise || true);
                    })
                    .then(function(mermaidReady) {
                        if (document.querySelector('.mermaid, pre code.language-mermaid') &&
                            (mermaidReady !== true || window.__mdviewerMermaidError)) {
                            throw new Error(window.__mdviewerMermaidError || 'Mermaid rendering failed');
                        }
                        return true;
                    })
                    .then(function() { return document.fonts ? document.fonts.ready : true; })
                    .then(imagesReady)
                    .then(nextFrame)
                    .then(nextFrame)
                    .then(function() { finish(true); })
                    .catch(fail);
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

    static func pdfPageCount(for webView: WKWebView, margin: Double) async throws -> Int {
        let sizeScript = """
        (function() {
            const content = document.getElementById('content');
            if (content) return Math.max(content.scrollHeight, content.offsetHeight);
            return Math.max(document.body.scrollHeight, document.documentElement.scrollHeight);
        })();
        """
        let contentHeight = try await webView.evaluateJavaScript(sizeScript) as? Double
        let drawableHeight = max(1, a4PageSize.height - margin * 2)
        let height = max((contentHeight ?? a4PageSize.height) - margin * 2, drawableHeight)
        return max(1, Int(ceil(height / drawableHeight)))
    }

    static func pdfConfiguration(pageIndex: Int, margin: Double) -> WKPDFConfiguration {
        let drawableWidth = max(1, a4PageSize.width - margin * 2)
        let drawableHeight = max(1, a4PageSize.height - margin * 2)
        let config = WKPDFConfiguration()
        config.rect = CGRect(
            x: margin,
            y: margin + CGFloat(pageIndex) * drawableHeight,
            width: drawableWidth,
            height: drawableHeight
        )
        return config
    }

}
