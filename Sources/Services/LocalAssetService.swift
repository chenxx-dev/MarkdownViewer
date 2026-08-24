// * Copyright © 2026  CHENXX & CHENXX.ORG. All rights reserved.
// * CHENXX.ORG 版权所有，全球范围内保留所有权利。
// * 项目名称：MarkdownViewer（墨阅）
// * 开发人员：Chen Xinxing（陈新兴）
// * 创建日期：2026
// *
// * Licensed under the MIT License.
// * See the LICENSE file in the project root for full license text.

import Foundation

/// 将 Markdown 相邻目录中的本地图片转换为受控的预览资源地址。
///
/// 资源解析始终以当前文档目录为根，拒绝绝对路径、目录穿越和符号链接越界。
nonisolated enum LocalAssetService {
    static let scheme = "markdownviewer-asset"
    static let host = "document"
    static let maximumAssetBytes = 8_000_000

    private static let imageSourceRegex = try! NSRegularExpression(
        pattern: #"<img\s+([^>]*?\s+)?src="([^"]+)"([^>]*)>"#,
        options: .caseInsensitive
    )

    /// 将合法的相对图片路径改写为短自定义协议 URL。
    static func rewriteImageSources(in html: String, relativeTo documentDirectory: URL?) -> String {
        guard let documentDirectory, html.contains("<img") else { return html }

        return replacingImageSources(in: html) { source in
            if let sourceProtocol = sourceScheme(source) {
                if ["data", "http", "https"].contains(sourceProtocol) {
                    return source
                }
                return fallbackDataURL(filename: source, message: "Asset Blocked")
            }
            guard let fileURL = fileURL(forAssetPath: source, relativeTo: documentDirectory),
                  let assetURL = assetURL(for: fileURL, relativeTo: documentDirectory) else {
                return fallbackDataURL(filename: source, message: "Asset Blocked")
            }
            return assetURL.absoluteString
        }
    }

    /// 为 DOCX 导出内联受控本地图片，并移除所有外部图片引用。
    static func prepareImageSourcesForExport(in html: String, relativeTo documentDirectory: URL?) -> String {
        replacingImageSources(in: html) { source in
            let sourceProtocol = sourceScheme(source)
            if sourceProtocol == "data" {
                return source
            }

            if sourceProtocol == scheme,
               let documentDirectory,
               let assetURL = URL(string: unescapeHTMLAttribute(source)),
               let fileURL = fileURL(forAssetURL: assetURL, relativeTo: documentDirectory),
               let dataURL = dataURL(for: fileURL) {
                return dataURL
            }

            return fallbackDataURL(filename: source, message: "External Asset Omitted")
        }
    }

    /// 从 Markdown 图片路径解析位于文档目录内的真实文件。
    static func fileURL(forAssetPath path: String, relativeTo documentDirectory: URL) -> URL? {
        let unescaped = unescapeHTMLAttribute(path)
        let decoded = unescaped.removingPercentEncoding ?? unescaped
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/"), sourceScheme(trimmed) == nil else {
            return nil
        }

        let root = documentDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = root
            .appendingPathComponent(trimmed)
            .standardizedFileURL
            .resolvingSymlinksInPath()
        guard isContained(candidate, in: root),
              let values = try? candidate.resourceValues(forKeys: [.isRegularFileKey]),
              values.isRegularFile == true,
              supportedImageExtensions.contains(candidate.pathExtension.lowercased()) else {
            return nil
        }
        return candidate
    }

    /// 将自定义协议请求重新映射为文档目录内的真实文件。
    static func fileURL(forAssetURL assetURL: URL, relativeTo documentDirectory: URL) -> URL? {
        guard assetURL.scheme == scheme, assetURL.host == host else { return nil }
        let relativePath = assetURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return fileURL(forAssetPath: relativePath, relativeTo: documentDirectory)
    }

    /// 在读取前检查类型和大小，避免超大文件先完整进入内存。
    static func loadAssetData(at fileURL: URL) throws -> Data {
        let values = try fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true else {
            throw URLError(.fileDoesNotExist)
        }

        let expectedSize = values.fileSize ?? 0
        guard expectedSize > 0 else {
            throw NSError(
                domain: "MarkdownViewer",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "empty file"]
            )
        }
        guard expectedSize <= maximumAssetBytes else {
            throw NSError(
                domain: "MarkdownViewer",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "asset exceeds 8 MB limit"]
            )
        }

        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        guard !data.isEmpty, data.count <= maximumAssetBytes else {
            throw NSError(
                domain: "MarkdownViewer",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "asset exceeds 8 MB limit"]
            )
        }
        return data
    }

    static func mimeType(for fileURL: URL) -> String {
        switch fileURL.pathExtension.lowercased() {
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        default: return "application/octet-stream"
        }
    }

    static func fallbackDataURL(filename: String, message: String) -> String {
        let safeFilename = xmlEscape(URL(fileURLWithPath: unescapeHTMLAttribute(filename)).lastPathComponent)
        let safeMessage = xmlEscape(message)
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="350" height="90" viewBox="0 0 350 90">
          <rect width="100%" height="100%" fill="#fff3cd" stroke="#ffeeba" stroke-width="2" rx="6"/>
          <text x="50%" y="38%" dominant-baseline="middle" text-anchor="middle" font-family="-apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif" font-size="13" fill="#856404" font-weight="bold">⚠️ \(safeMessage)</text>
          <text x="50%" y="68%" dominant-baseline="middle" text-anchor="middle" font-family="-apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif" font-size="11" fill="#856404">\(safeFilename)</text>
        </svg>
        """
        return "data:image/svg+xml;base64,\(Data(svg.utf8).base64EncodedString())"
    }

    private static func replacingImageSources(
        in html: String,
        transform: (String) -> String
    ) -> String {
        let sourceHTML = html as NSString
        let matches = imageSourceRegex.matches(
            in: html,
            range: NSRange(location: 0, length: sourceHTML.length)
        )
        guard !matches.isEmpty else { return html }

        let result = NSMutableString(string: html)
        for match in matches.reversed() where match.numberOfRanges > 2 {
            let sourceRange = match.range(at: 2)
            let source = sourceHTML.substring(with: sourceRange)
            result.replaceCharacters(in: sourceRange, with: escapeHTMLAttribute(transform(source)))
        }
        return result as String
    }

    private static func assetURL(for fileURL: URL, relativeTo documentDirectory: URL) -> URL? {
        let root = documentDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let file = fileURL.standardizedFileURL.resolvingSymlinksInPath()
        guard isContained(file, in: root) else { return nil }

        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let relativePath = String(file.path.dropFirst(prefix.count))
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.path = "/" + relativePath
        return components.url
    }

    private static func dataURL(for fileURL: URL) -> String? {
        do {
            let data = try loadAssetData(at: fileURL)
            return "data:\(mimeType(for: fileURL));base64,\(data.base64EncodedString())"
        } catch {
            return fallbackDataURL(filename: fileURL.lastPathComponent, message: "Asset Load Failed")
        }
    }

    private static func isContained(_ fileURL: URL, in documentDirectory: URL) -> Bool {
        let rootPath = documentDirectory.path.hasSuffix("/")
            ? documentDirectory.path
            : documentDirectory.path + "/"
        return fileURL.path.hasPrefix(rootPath)
    }

    private static func sourceScheme(_ source: String) -> String? {
        let decoded = unescapeHTMLAttribute(source)
        guard let separator = decoded.firstIndex(of: ":") else { return nil }
        let candidate = decoded[..<separator]
        guard !candidate.isEmpty,
              candidate.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "." }),
              candidate.first?.isLetter == true else {
            return nil
        }
        return candidate.lowercased()
    }

    private static let supportedImageExtensions: Set<String> = [
        "gif", "jpeg", "jpg", "png", "svg", "webp"
    ]

    private static func escapeHTMLAttribute(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func unescapeHTMLAttribute(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func xmlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
