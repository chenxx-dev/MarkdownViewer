import Foundation
import JavaScriptCore
import XCTest
@testable import MarkdownViewer

final class SecurityRegressionTests: XCTestCase {
    func testPDFPreparationScriptIsValidJavaScript() throws {
        let context = try XCTUnwrap(JSContext())
        let script = WebPreview.jsPreparePDFExport(
            options: PDFExportOptions(headerText: "O'Reilly\n标题", watermarkText: "水印"),
            tocInnerHTML: "<p>目录</p>"
        )
        context.setObject(script, forKeyedSubscript: "source" as NSString)
        context.evaluateScript("new Function(source)")
        XCTAssertNil(context.exception, "\(String(describing: context.exception))")
    }
    func testLocalAssetResolutionStaysInsideDocumentDirectory() throws {
        let fileManager = FileManager.default
        let parent = fileManager.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let documentDirectory = parent.appendingPathComponent("document", isDirectory: true)
        let outsideURL = parent.appendingPathComponent("outside.png")
        try fileManager.createDirectory(at: documentDirectory, withIntermediateDirectories: true)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(
            to: documentDirectory.appendingPathComponent("inside.png")
        )
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: outsideURL)
        defer { try? fileManager.removeItem(at: parent) }

        let inside = try XCTUnwrap(
            LocalAssetService.fileURL(forAssetPath: "inside.png", relativeTo: documentDirectory)
        )
        XCTAssertEqual(inside.lastPathComponent, "inside.png")
        XCTAssertNil(
            LocalAssetService.fileURL(forAssetPath: "../outside.png", relativeTo: documentDirectory)
        )
        XCTAssertNil(
            LocalAssetService.fileURL(forAssetPath: outsideURL.path, relativeTo: documentDirectory)
        )

        let symlinkURL = documentDirectory.appendingPathComponent("linked.png")
        try fileManager.createSymbolicLink(at: symlinkURL, withDestinationURL: outsideURL)
        XCTAssertNil(
            LocalAssetService.fileURL(forAssetPath: "linked.png", relativeTo: documentDirectory)
        )
    }

    func testLocalAssetHTMLUsesShortURLsAndBlocksExternalSources() throws {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(
            to: directory.appendingPathComponent("inside.png")
        )
        defer { try? fileManager.removeItem(at: directory) }

        let rewritten = LocalAssetService.rewriteImageSources(
            in: #"<img src="inside.png"><img src="../secret.png"><img src="file:///etc/passwd">"#,
            relativeTo: directory
        )
        XCTAssertTrue(rewritten.contains("markdownviewer-asset://document/inside.png"))
        XCTAssertFalse(rewritten.contains("../secret.png"))
        XCTAssertFalse(rewritten.contains("file:///"))

        let exported = LocalAssetService.prepareImageSourcesForExport(
            in: rewritten + #"<img src="https://example.com/tracker.png">"#,
            relativeTo: directory
        )
        XCTAssertFalse(exported.contains("markdownviewer-asset:"))
        XCTAssertFalse(exported.contains("https://"))
        XCTAssertTrue(exported.contains("data:image/png;base64,"))
    }

    func testOversizedAssetIsRejectedBeforeRead() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).png")
        try Data(count: LocalAssetService.maximumAssetBytes + 1).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertThrowsError(try LocalAssetService.loadAssetData(at: url))
    }

    func testCSSAndJavaScriptCannotBreakOutOfTemplateBoundaries() {
        let maliciousCSS = "body{} </style><script>alert(1)</script> @import 'https://x'; a{background:url(https://x)}"
        let bootstrap = WebPreview.customCSSBootstrapHTML(css: maliciousCSS, nonce: "nonce")
        XCTAssertFalse(bootstrap.contains(maliciousCSS))
        XCTAssertFalse(bootstrap.contains("</style><script>"))

        let exportCSS = DocumentExportService.cssForDocumentExport(maliciousCSS)
        XCTAssertFalse(exportCSS.lowercased().contains("</style"))
        XCTAssertFalse(exportCSS.lowercased().contains("@import"))
        XCTAssertFalse(exportCSS.lowercased().contains("url("))

        let obfuscatedCSS = DocumentExportService.cssForDocumentExport(
            "@im/**/port 'https://x'; a{background:u/**/rl(https://x)}"
        )
        XCTAssertFalse(obfuscatedCSS.lowercased().contains("https://"))

        let scriptLiteral = WebPreview.jsStringLiteral("</script><script>alert(1)</script>")
        XCTAssertFalse(scriptLiteral.lowercased().contains("</script>"))
    }
}
