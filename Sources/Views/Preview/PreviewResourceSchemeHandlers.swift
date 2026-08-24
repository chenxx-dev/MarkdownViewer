// * Copyright © 2026  CHENXX & CHENXX.ORG. All rights reserved.
// * CHENXX.ORG 版权所有，全球范围内保留所有权利。
// * 项目名称：MarkdownViewer（墨阅）
// * 开发人员：Chen Xinxing（陈新兴）
// * 创建日期：2026
// *
// * Licensed under the MIT License.
// * See the LICENSE file in the project root for full license text.

import Foundation
import WebKit

private final class URLSchemeTaskBox: @unchecked Sendable {
    let task: WKURLSchemeTask
    private let lock = NSLock()
    private var cancelled = false

    init(_ task: WKURLSchemeTask) {
        self.task = task
    }

    var isCancelled: Bool {
        lock.withLock { cancelled }
    }

    func cancel() {
        lock.withLock { cancelled = true }
    }
}

/// 仅向预览页面暴露随应用打包的 MathJax 资源。
nonisolated final class MathJaxResourceSchemeHandler: NSObject, WKURLSchemeHandler, @unchecked Sendable {
    static let scheme = "markdownviewer-mathjax"
    static let origin = "\(scheme)://bundle"

    private let resourceCache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let requestURL = urlSchemeTask.request.url,
              requestURL.scheme == Self.scheme,
              requestURL.host == "bundle",
              let resourceRoot = Bundle.appResources.resourceURL else {
            fail(urlSchemeTask, code: .badURL)
            return
        }

        let relativePath = requestURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard relativePath == "tex-svg.js" || relativePath.hasPrefix("fonts/") else {
            fail(urlSchemeTask, code: .noPermissionsToReadFile)
            return
        }

        let mathJaxRoot = resourceRoot
            .appendingPathComponent("mathjax", isDirectory: true)
            .standardizedFileURL
        let targetURL = mathJaxRoot.appendingPathComponent(relativePath).standardizedFileURL
        let allowedPrefix = mathJaxRoot.path.hasSuffix("/") ? mathJaxRoot.path : mathJaxRoot.path + "/"
        guard targetURL.path.hasPrefix(allowedPrefix) else {
            fail(urlSchemeTask, code: .fileDoesNotExist)
            return
        }

        let cacheKey = targetURL.path as NSString
        let data: Data
        if let cached = resourceCache.object(forKey: cacheKey) {
            data = cached as Data
        } else if let loaded = try? Data(contentsOf: targetURL, options: .mappedIfSafe) {
            data = loaded
            resourceCache.setObject(loaded as NSData, forKey: cacheKey, cost: loaded.count)
        } else {
            fail(urlSchemeTask, code: .fileDoesNotExist)
            return
        }

        let response = URLResponse(
            url: requestURL,
            mimeType: "application/javascript",
            expectedContentLength: data.count,
            textEncodingName: "utf-8"
        )
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    private func fail(_ task: WKURLSchemeTask, code: URLError.Code) {
        task.didFailWithError(URLError(code))
    }
}

/// 按当前文档目录提供本地图片，避免将图片 base64 内容复制进整页 HTML。
nonisolated final class LocalAssetSchemeHandler: NSObject, WKURLSchemeHandler, @unchecked Sendable {
    private let lock = NSLock()
    private var documentDirectory: URL?
    private var tasks: [ObjectIdentifier: URLSchemeTaskBox] = [:]

    func setDocumentDirectory(_ directory: URL?) {
        lock.withLock {
            documentDirectory = directory?.standardizedFileURL.resolvingSymlinksInPath()
        }
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let taskBox = URLSchemeTaskBox(urlSchemeTask)
        let identifier = ObjectIdentifier(taskBox.task as AnyObject)
        let directory = lock.withLock { documentDirectory }
        guard let requestURL = taskBox.task.request.url,
              let directory,
              let fileURL = LocalAssetService.fileURL(
                forAssetURL: requestURL,
                relativeTo: directory
              ) else {
            taskBox.task.didFailWithError(URLError(.noPermissionsToReadFile))
            return
        }

        lock.withLock {
            tasks[identifier] = taskBox
        }

        Task.detached(priority: .utility) { [weak self] in
            defer {
                self?.lock.withLock {
                    if self?.tasks[identifier] === taskBox {
                        self?.tasks[identifier] = nil
                    }
                }
            }

            do {
                let data = try LocalAssetService.loadAssetData(at: fileURL)
                guard !taskBox.isCancelled else { return }
                let response = HTTPURLResponse(
            url: requestURL,
            statusCode: 200,
            httpVersion: nil,
            headerFields: [
                "Content-Type": LocalAssetService.mimeType(for: fileURL),
                "Content-Length": String(data.count),
                "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; sandbox"
            ]
        )!
                taskBox.task.didReceive(response)
                taskBox.task.didReceive(data)
                taskBox.task.didFinish()
            } catch {
                guard !taskBox.isCancelled else { return }
                taskBox.task.didFailWithError(error)
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        let identifier = ObjectIdentifier(urlSchemeTask as AnyObject)
        lock.withLock {
            tasks.removeValue(forKey: identifier)?.cancel()
        }
    }

    deinit {
        lock.withLock {
            tasks.values.forEach { $0.cancel() }
            tasks.removeAll()
        }
    }
}
