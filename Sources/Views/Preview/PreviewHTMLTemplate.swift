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
import WebKit

extension WebPreview {
    // MARK: - HTML Template

    /// `file://` base for resolving relative links in the preview.
    private func documentBaseHref(for documentBaseURL: URL?) -> String {
        guard let documentBaseURL else { return "" }
        var href = documentBaseURL.absoluteString
        if !href.hasSuffix("/") { href += "/" }
        return href.replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func jsStringLiteral(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "<", with: "\\x3C")
            .replacingOccurrences(of: ">", with: "\\x3E")
            .replacingOccurrences(of: "&", with: "\\x26")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    /// 通过 base64 将 CSS 作为纯文本写入 style 节点，禁止 CSS 内容突破 HTML 边界。
    static func customCSSBootstrapHTML(css: String, nonce: String) -> String {
        let encodedCSS = Data(css.utf8).base64EncodedString()
        return """
        <style id="document-custom-style"></style>
        <script nonce="\(nonce)">
        (function() {
          const encoded = '\(encodedCSS)';
          const bytes = Uint8Array.from(atob(encoded), function(value) { return value.charCodeAt(0); });
          document.getElementById('document-custom-style').textContent = new TextDecoder().decode(bytes);
        })();
        </script>
        """
    }

    func wrapInHTMLTemplate(
        body: String,
        css: String,
        documentBaseURL: URL?,
        scrollSessionKey: String
    ) -> String {
        let baseHref = documentBaseHref(for: documentBaseURL)
        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let remoteImageSources = allowRemoteImages ? " https: http:" : ""
        let mmThemeString = switch appTheme {
            case .dark: "dark"
            case .light: "default"
            case .system: "auto"
        }
        return """
        <!DOCTYPE html>
        <html>
        <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data: \(LocalAssetService.scheme):\(remoteImageSources); style-src 'unsafe-inline'; script-src 'nonce-\(nonce)' \(MathJaxResourceSchemeHandler.scheme):; object-src 'none'; frame-src 'none';">
            <base href="\(baseHref)">
            <link rel="icon" href="data:,">
            \(Self.mathJaxBootstrapHTML(nonce: nonce))
            \(Self.customCSSBootstrapHTML(css: css, nonce: nonce))
            <style>
            html { scroll-behavior: smooth; }
            .markdown-body > :first-child { margin-top: 0 !important; }

            /* Syntax Highlighting */
            .hl-keyword  { color: #d73a49; font-weight: 600; }
            .hl-string   { color: #032f62; }
            .hl-comment  { color: #6a737d; font-style: italic; }
            .hl-number   { color: #005cc5; }
            .hl-type     { color: #6f42c1; }
            .hl-func     { color: #6f42c1; }
            .hl-builtin  { color: #005cc5; }
            @media (prefers-color-scheme: dark) {
                .hl-keyword  { color: #ff7b72; }
                .hl-string   { color: #a5d6ff; }
                .hl-comment  { color: #8b949e; }
                .hl-number   { color: #79c0ff; }
                .hl-type     { color: #d2a8ff; }
                .hl-func     { color: #d2a8ff; }
                .hl-builtin  { color: #79c0ff; }
            }

            /* Search Highlights */
            mark.search-match {
                background-color: rgba(255, 235, 59, 0.4);
                color: inherit;
                border-radius: 2px;
                padding: 0 1px;
                transition: background-color 0.2s, outline 0.2s;
            }
            mark.search-match.active-match {
                background-color: #ff9800 !important;
                color: #000000 !important;
                outline: 2px solid #e65100;
            }

            /* Mermaid */
            .mermaid { text-align: center; margin: 1.2em 0; overflow-x: auto; }
            .mermaid svg { max-width: 100%; height: auto; }

            /* MathJax */
            .math-inline { white-space: nowrap; }
            .math-display { margin: 1.2em 0; overflow-x: auto; overflow-y: hidden; text-align: center; }
            .math-display mjx-container[display="true"] { margin: 0; }
            mjx-container { max-width: 100%; }
            mjx-container svg { max-width: 100%; height: auto; }
            .math-render-error { color: #d73a49; font-family: ui-monospace, monospace; }
            </style>
            \(themeOverrideStyle())
        </head>
        <body>
            <article id="content" class="markdown-body">
            \(body)
            </article>
            <script nonce="\(nonce)">
            function scrollToAnchor(id) {
                const el = document.getElementById(id);
                if (el) {
                    const offset = el.getBoundingClientRect().top + window.pageYOffset - 20;
                    window.scrollTo({ top: offset, behavior: 'auto' });
                }
            }

            /// Editor→preview scroll sync (called from Swift).
            function mdviewerScrollToPercent(pct) {
                const p = Math.min(1, Math.max(0, Number(pct) || 0));
                const scroller = document.scrollingElement || document.documentElement || document.body;
                const maxScroll = Math.max(0, scroller.scrollHeight - scroller.clientHeight);
                const target = maxScroll * p;
                scroller.scrollTop = target;
                window.scrollTo(0, target);
                return { maxScroll: maxScroll };
            }

            /// Apply editor-driven scroll without echoing back to Swift.
            function mdviewerApplyRemoteScroll(pct) {
                window.__mdviewerSuppressScrollReport = true;
                const result = mdviewerScrollToPercent(pct);
                requestAnimationFrame(function() {
                    window.__mdviewerSuppressScrollReport = false;
                });
                return result;
            }

            // Search implementation
            window.__searchMatches = [];
            window.__activeSearchIndex = -1;

            function escapeRegExp(string) {
                return string.replace(/[.*+?^${}()|[\\]\\\\]/g, '\\\\$&');
            }

            function clearSearchHighlights() {
                const marks = document.querySelectorAll('mark.search-match');
                marks.forEach(mark => {
                    const parent = mark.parentNode;
                    if (parent) {
                        parent.replaceChild(document.createTextNode(mark.textContent), mark);
                        parent.normalize();
                    }
                });
                window.__searchMatches = [];
                window.__activeSearchIndex = -1;
            }

            function highlightSearchKeyword(keyword) {
                clearSearchHighlights();
                if (!keyword || keyword.trim() === '') {
                    window.webkit.messageHandlers.searchMatchesCount.postMessage(0);
                    return;
                }

                const escaped = escapeRegExp(keyword);
                const regex = new RegExp(escaped, 'gi');
                const container = document.getElementById('content');
                if (!container) {
                    window.webkit.messageHandlers.searchMatchesCount.postMessage(0);
                    return;
                }

                const textNodes = [];
                const walk = document.createTreeWalker(
                    container,
                    NodeFilter.SHOW_TEXT,
                    {
                        acceptNode: function(node) {
                            const parent = node.parentElement;
                            if (!parent) return NodeFilter.FILTER_REJECT;
                            const parentTag = parent.tagName.toLowerCase();
                            if (parentTag === 'script' || parentTag === 'style' || parentTag === 'noscript') {
                                return NodeFilter.FILTER_REJECT;
                            }
                            if (parent.closest('mjx-container, .math-inline, .math-display, .mermaid')) {
                                return NodeFilter.FILTER_REJECT;
                            }
                            return NodeFilter.FILTER_ACCEPT;
                        }
                    }
                );

                let currentNode;
                while (currentNode = walk.nextNode()) {
                    textNodes.push(currentNode);
                }

                const matches = [];
                textNodes.forEach(node => {
                    const text = node.nodeValue;
                    if (!regex.test(text)) return;

                    regex.lastIndex = 0;
                    const parent = node.parentNode;
                    if (!parent) return;

                    const fragments = document.createDocumentFragment();
                    let lastIndex = 0;
                    let match;

                    while ((match = regex.exec(text)) !== null) {
                        if (match.index > lastIndex) {
                            fragments.appendChild(document.createTextNode(text.substring(lastIndex, match.index)));
                        }

                        const mark = document.createElement('mark');
                        mark.className = 'search-match';
                        mark.textContent = match[0];
                        fragments.appendChild(mark);
                        matches.push(mark);

                        lastIndex = regex.lastIndex;
                    }

                    if (lastIndex < text.length) {
                        fragments.appendChild(document.createTextNode(text.substring(lastIndex)));
                    }

                    parent.replaceChild(fragments, node);
                });

                window.__searchMatches = matches;
                window.webkit.messageHandlers.searchMatchesCount.postMessage(matches.length);
                if (matches.length > 0) selectSearchMatch(0);
            }

            function selectSearchMatch(index) {
                if (window.__searchMatches.length === 0) return;

                if (window.__activeSearchIndex >= 0 && window.__activeSearchIndex < window.__searchMatches.length) {
                    window.__searchMatches[window.__activeSearchIndex].classList.remove('active-match');
                }

                window.__activeSearchIndex = index;
                if (index >= 0 && index < window.__searchMatches.length) {
                    const match = window.__searchMatches[index];
                    match.classList.add('active-match');
                    match.scrollIntoView({ behavior: 'smooth', block: 'center' });
                }
            }

            // Preserve scroll position across updates (per document)
            var scrollKey = 'mdviewer_scroll_\(Self.jsStringLiteral(scrollSessionKey))';
            var saved = sessionStorage.getItem(scrollKey);
            if (saved) window.scrollTo(0, parseInt(saved));
            var lastReportedPreviewPct = -1;
            var previewScrollReportScheduled = false;
            window.addEventListener('scroll', function() {
                const scroller = document.scrollingElement || document.documentElement || document.body;
                sessionStorage.setItem(scrollKey, String(scroller.scrollTop));
                if (window.__mdviewerSuppressScrollReport) return;
                if (previewScrollReportScheduled) return;
                previewScrollReportScheduled = true;
                requestAnimationFrame(function() {
                    previewScrollReportScheduled = false;
                    if (window.__mdviewerSuppressScrollReport) return;
                    const maxScroll = Math.max(0, scroller.scrollHeight - scroller.clientHeight);
                    const pct = maxScroll > 0 ? scroller.scrollTop / maxScroll : 0;
                    if (!Number.isFinite(pct)) return;
                    if (Math.abs(pct - lastReportedPreviewPct) < \(ScrollSync.minPercentDelta)) return;
                    lastReportedPreviewPct = pct;
                    window.webkit.messageHandlers.previewScroll.postMessage(pct);
                });
            }, { passive: true });

            // Intersection Observer for heading tracking
            const observerOptions = { root: null, rootMargin: '-10% 0px -85% 0px', threshold: 0 };
            window.__mdviewerLastHeadingId = '';
            window.__mdviewerHeadingObserver = new IntersectionObserver((entries) => {
                entries.forEach(entry => {
                    if (entry.isIntersecting &&
                        entry.target.id &&
                        entry.target.id !== window.__mdviewerLastHeadingId) {
                        window.__mdviewerLastHeadingId = entry.target.id;
                        window.webkit.messageHandlers.headingInView.postMessage(entry.target.id);
                    }
                });
            }, observerOptions);

            function observeHeadings() {
                const observer = window.__mdviewerHeadingObserver;
                if (!observer) return;
                observer.disconnect();
                window.__mdviewerLastHeadingId = '';
                document.querySelectorAll('h1, h2, h3, h4, h5, h6').forEach(h => {
                    if (h.id) observer.observe(h);
                });
            }
            observeHeadings();

            // Mermaid diagram support (mermaid.min.js is injected by WKUserScript before document start)
            var mmTheme = '\(mmThemeString)';
            if (mmTheme === 'auto') {
                mmTheme = window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'default';
            }
            if (window.mermaid) {
                window.mermaid.initialize({ startOnLoad: false, theme: mmTheme, securityLevel: 'strict' });
            }

            function renderMath(synchronous) {
                const content = document.getElementById('content');
                const mathNodes = content ? content.querySelectorAll('.math-inline, .math-display') : [];
                if (!content || mathNodes.length === 0) return Promise.resolve(true);
                const mathJax = window.MathJax;
                if (!mathJax ||
                    typeof mathJax.typeset !== 'function' ||
                    typeof mathJax.typesetPromise !== 'function') {
                    mathNodes.forEach(node => node.classList.add('math-render-error'));
                    window.__mdviewerMathError = 'MathJax runtime unavailable';
                    return Promise.resolve(false);
                }

                if (synchronous) {
                    try {
                        mathJax.typeset([content]);
                        window.__mdviewerMathError = null;
                        return Promise.resolve(true);
                    } catch (error) {
                        window.__mdviewerMathError = String(error && error.message ? error.message : error);
                        mathNodes.forEach(node => node.classList.add('math-render-error'));
                        console.error('MathJax render error:', error);
                        return Promise.resolve(false);
                    }
                }

                return Promise.resolve(mathJax.typesetPromise([content]))
                    .then(function() {
                        window.__mdviewerMathError = null;
                        return true;
                    })
                    .catch(function(error) {
                        window.__mdviewerMathError = String(error && error.message ? error.message : error);
                        mathNodes.forEach(node => node.classList.add('math-render-error'));
                        console.error('MathJax render error:', error);
                        return false;
                    });
            }

            // Lightweight syntax highlighter
            function highlightCode() {
                const keywords = ['func', 'var', 'let', 'const', 'if', 'else', 'for', 'while',
                    'return', 'class', 'struct', 'enum', 'import', 'export', 'def', 'async', 'await',
                    'try', 'catch', 'throw', 'switch', 'case', 'break', 'continue', 'guard',
                    'public', 'private', 'static', 'final', 'override', 'extension', 'protocol',
                    'where', 'in', 'is', 'as', 'true', 'false', 'nil', 'null', 'undefined', 'self', 'this'];
                const types = ['String', 'Int', 'Bool', 'Double', 'Float', 'Void', 'Any', 'Object',
                    'Array', 'Dictionary', 'Set', 'Optional', 'Result', 'Error', 'URL', 'Data'];
                const builtins = ['print', 'fatalError', 'Precondition', 'assert', 'map', 'filter',
                    'reduce', 'forEach', 'compactMap', 'flatMap', 'sorted', 'contains', 'console.log'];

                document.querySelectorAll('pre code[class*="language-"]').forEach(function(block) {
                    if (block.className.includes('language-mermaid')) return;
                    var lang = block.className.match(/language-(\\w+)/);
                    if (!lang) return;
                    var code = block.innerHTML;
                    var highlighted = '';
                    var i = 0;
                    while (i < code.length) {
                        // Comments
                        if (code[i] === '/' && code[i+1] === '/') {
                            var end = code.indexOf('\\n', i);
                            if (end === -1) end = code.length;
                            highlighted += '<span class="hl-comment">' + code.slice(i, end) + '</span>';
                            i = end;
                            continue;
                        }
                        if (code[i] === '/' && code[i+1] === '*') {
                            var end = code.indexOf('*/', i+2);
                            if (end === -1) end = code.length - 2;
                            highlighted += '<span class="hl-comment">' + code.slice(i, end+2) + '</span>';
                            i = end + 2;
                            continue;
                        }
                        // Strings
                        if (code[i] === '"' || code[i] === "'") {
                            var q = code[i], end = i + 1;
                            while (end < code.length && code[end] !== q) {
                                if (code[end] === '\\\\') end++;
                                end++;
                            }
                            end = Math.min(end + 1, code.length);
                            highlighted += '<span class="hl-string">' + code.slice(i, end) + '</span>';
                            i = end;
                            continue;
                        }
                        // Numbers
                        if (/[0-9]/.test(code[i]) && (i === 0 || /[\\s(\\[{=+\\-*\\/<>!?:;,|&^%]/.test(code[i-1]))) {
                            var end = i;
                            while (end < code.length && /[0-9.x_]/i.test(code[end])) end++;
                            highlighted += '<span class="hl-number">' + code.slice(i, end) + '</span>';
                            i = end;
                            continue;
                        }
                        // Words
                        if (/[a-zA-Z_]/.test(code[i])) {
                            var end = i + 1;
                            while (end < code.length && /[a-zA-Z0-9_]/.test(code[end])) end++;
                            var word = code.slice(i, end);
                            if (keywords.indexOf(word) !== -1) {
                                highlighted += '<span class="hl-keyword">' + word + '</span>';
                            } else if (types.indexOf(word) !== -1) {
                                highlighted += '<span class="hl-type">' + word + '</span>';
                            } else if (builtins.indexOf(word) !== -1) {
                                highlighted += '<span class="hl-builtin">' + word + '</span>';
                            } else if (code[end] === '(') {
                                highlighted += '<span class="hl-func">' + word + '</span>';
                            } else {
                                highlighted += word;
                            }
                            i = end;
                            continue;
                        }
                        highlighted += code[i];
                        i++;
                    }
                    block.innerHTML = highlighted;
                });
            }
            function renderMermaid() {
                const sources = document.querySelectorAll('pre code.language-mermaid');
                const mermaidRuntime = window.mermaid;
                if (!mermaidRuntime) {
                    if (sources.length > 0) {
                        window.__mdviewerMermaidError = 'Mermaid runtime unavailable';
                        return Promise.resolve(false);
                    }
                    return Promise.resolve(true);
                }
                sources.forEach(function(block) {
                    var pre = block.parentElement;
                    var div = document.createElement('div');
                    div.className = 'mermaid';
                    div.textContent = block.textContent;
                    pre.parentElement.replaceChild(div, pre);
                });
                if (document.querySelectorAll('.mermaid').length > 0) {
                    return Promise.resolve(mermaidRuntime.run({ querySelector: '.mermaid' }))
                        .then(function() {
                            window.__mdviewerMermaidError = null;
                            return true;
                        })
                        .catch(function(error) {
                            window.__mdviewerMermaidError = String(error && error.message ? error.message : error);
                            console.error('Mermaid render error:', error);
                            return false;
                        });
                }
                return Promise.resolve(true);
            }

            function renderPreviewContent(synchronousMath) {
                window.__mdviewerCodePromise = new Promise(function(resolve) {
                    requestAnimationFrame(function() {
                        highlightCode();
                        resolve(true);
                    });
                });
                window.__mdviewerMermaidPromise = renderMermaid();
                window.__mdviewerMathPromise = renderMath(Boolean(synchronousMath));
                return Promise.all([
                    window.__mdviewerCodePromise,
                    window.__mdviewerMermaidPromise,
                    window.__mdviewerMathPromise
                ]);
            }

            function applyPreviewStyles(customCSS, themeCSS) {
                if (typeof customCSS === 'string') {
                    document.getElementById('document-custom-style').textContent = customCSS;
                }
                if (typeof themeCSS === 'string') {
                    document.getElementById('preview-theme-style').textContent = themeCSS;
                }
            }

            async function mdviewerUpdatePreview(
                hasBody,
                bodyHTML,
                customCSS,
                themeCSS,
                searchQuery
            ) {
                let stage = 'prepare';
                try {
                    const content = document.getElementById('content');
                    if (!content) throw new Error('Preview content node unavailable');

                    const scroller = document.scrollingElement || document.documentElement || document.body;
                    const oldMaxScroll = Math.max(0, scroller.scrollHeight - scroller.clientHeight);
                    const oldScrollPercent = oldMaxScroll > 0 ? scroller.scrollTop / oldMaxScroll : 0;
                    applyPreviewStyles(customCSS, themeCSS);

                    if (hasBody) {
                        stage = 'clear';
                        clearSearchHighlights();
                        if (window.MathJax && typeof window.MathJax.typesetClear === 'function') {
                            window.MathJax.typesetClear([content]);
                        }
                        stage = 'replace';
                        content.innerHTML = bodyHTML;
                        observeHeadings();
                        stage = 'render';
                        window.__mdviewerRenderPromise = renderPreviewContent(true);
                        await window.__mdviewerRenderPromise;
                    }

                    stage = 'search';
                    highlightSearchKeyword(searchQuery || '');
                    if (hasBody) {
                        requestAnimationFrame(function() {
                            mdviewerApplyRemoteScroll(oldScrollPercent);
                        });
                    }
                    return {
                        updateError: '',
                        mathError: window.__mdviewerMathError || '',
                        mermaidError: window.__mdviewerMermaidError || ''
                    };
                } catch (error) {
                    return {
                        updateError: stage + ': ' + String(error && error.message ? error.message : error),
                        mathError: window.__mdviewerMathError || '',
                        mermaidError: window.__mdviewerMermaidError || ''
                    };
                }
            }

            window.__mdviewerRenderPromise = renderPreviewContent(false);
            </script>
        </body>
        </html>
        """
    }

    func applyPreviewAppearance(to webView: WKWebView) {
        if previewTheme == "dark" || previewTheme == "ocean" {
            webView.appearance = NSAppearance(named: .darkAqua)
        } else {
            webView.appearance = NSAppearance(named: .aqua)
        }
    }

    /// 当前预览主题、字体与行高对应的纯 CSS。
    func previewThemeCSS() -> String {
        let vars: [String: String]
        switch previewTheme {
        case "dark": vars = PreviewThemes.darkVars
        case "sepia": vars = PreviewThemes.sepiaVars
        case "ocean": vars = PreviewThemes.oceanVars
        default: vars = PreviewThemes.lightVars
        }

        let fontFamilyCSS = switch editorFontFamily {
        case "SF Mono": "ui-monospace, monospace"
        case "New York": "Georgia, serif"
        default: "system-ui, -apple-system, sans-serif"
        }

        var rules = vars.map { "\($0.key): \($0.value);" }.joined(separator: " ")
        rules += " --font-family-base: \(fontFamilyCSS);"
        rules += " --font-size-base: \(editorFontSize)px;"
        rules += " --line-height-base: \(editorLineHeight);"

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

    /// 首次导航时创建可原位更新的主题样式节点。
    private func themeOverrideStyle() -> String {
        "<style id=\"preview-theme-style\">\(previewThemeCSS())</style>"
    }

}
