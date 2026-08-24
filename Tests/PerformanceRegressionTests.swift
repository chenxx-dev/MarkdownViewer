import XCTest
@testable import MarkdownViewer

final class PerformanceRegressionTests: XCTestCase {
    @MainActor
    func testPreviewTemplateProvidesInPlaceContentUpdates() {
        let preview = WebPreview(
            viewModel: DocumentViewModel(),
            html: "<p>preview</p>",
            css: "",
            baseURL: nil,
            scrollSessionKey: "__test__",
            appTheme: .system,
            commandScope: WindowCommandScope(),
            scrollSyncCommand: nil,
            onScroll: nil,
            editorFontSize: 15,
            editorFontFamily: "SF Pro",
            editorLineHeight: 1.6,
            previewTheme: "light",
            allowRemoteImages: false
        )

        let html = preview.wrapInHTMLTemplate(
            body: "<p>preview</p>",
            css: "",
            documentBaseURL: nil,
            scrollSessionKey: "__test__"
        )

        XCTAssertTrue(html.contains("function mdviewerUpdatePreview"))
        XCTAssertTrue(html.contains("window.MathJax.typesetClear([content])"))
        XCTAssertTrue(html.contains("mathJax.typesetPromise([content])"))
        XCTAssertTrue(html.contains("mathJax.typeset([content])"))
        XCTAssertTrue(html.contains("window.__mdviewerHeadingObserver = new IntersectionObserver"))
        XCTAssertTrue(html.contains("id=\"preview-theme-style\""))
    }
}
