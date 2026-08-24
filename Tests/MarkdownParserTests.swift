import XCTest
@testable import MarkdownViewer

final class MarkdownParserTests: XCTestCase {
    private let parser = MarkdownParser()

    func testCommonMarkHeadingsAndStableAnchors() {
        let result = parser.parse("""
        标题 *一*
        =========

        # 标题 *一*
        """)

        XCTAssertTrue(result.html.contains("<h1 id=\"标题-一\">标题 <em>一</em></h1>"))
        XCTAssertTrue(result.html.contains("<h1 id=\"标题-一-1\">标题 <em>一</em></h1>"))
        XCTAssertEqual(result.headings.map(\.text), ["标题 一", "标题 一"])
        XCTAssertEqual(result.headings.map(\.anchorID), ["标题-一", "标题-一-1"])
    }

    func testCommonMarkLineBreaksFencesAndNestedBlocks() {
        let hardBreak = "hard  \nbreak"
        let result = parser.parse("""
        soft
        break

        \(hardBreak)

        ~~~swift
        let value = 1 < 2
        ~~~

        > quoted
        >
        > - nested
        """)

        XCTAssertTrue(result.html.contains("<p>soft\nbreak</p>"))
        XCTAssertTrue(result.html.contains("<p>hard<br />\nbreak</p>"))
        XCTAssertTrue(result.html.contains("<pre><code class=\"language-swift\">let value = 1 &lt; 2\n</code></pre>"))
        XCTAssertTrue(result.html.contains("<blockquote>"))
        XCTAssertTrue(result.html.contains("<ul>"))
        XCTAssertTrue(result.html.contains("<li><p>nested</p>"))
    }

    func testSafeHTMLLineBreakTagsRenderWithoutAllowingAttributes() {
        let result = parser.parse("""
        | 项目 | 内容 |
        | --- | --- |
        | 运行软件环境 | Linux；<br>Java 21；<br/>MySQL 8；<br />Spring Boot 3.5；<BR>Flowable 8<br onclick="alert(1)">unsafe |
        """)

        XCTAssertTrue(result.html.contains("Linux；<br />Java 21；<br />MySQL 8；<br />Spring Boot 3.5；<br />Flowable 8"))
        XCTAssertTrue(result.html.contains("&lt;br onclick=&quot;alert(1)&quot;&gt;unsafe"))
        XCTAssertFalse(result.html.contains("<br onclick="))
    }

    func testGFMExtensionsAndReferenceSyntax() {
        let result = parser.parse("""
        Name | Score
        :--- | ---:
        Alice | 10

        - [X] complete

        ~~removed~~ and <https://example.com> and [reference][id].

        [id]: https://example.com/docs "Docs"
        """)

        XCTAssertTrue(result.html.contains("<table>"))
        XCTAssertTrue(result.html.contains("<th align=\"left\">Name</th>"))
        XCTAssertTrue(result.html.contains("<th align=\"right\">Score</th>"))
        XCTAssertTrue(result.html.contains("class=\"task-list-item\""))
        XCTAssertTrue(result.html.contains("checked=\"\""))
        XCTAssertTrue(result.html.contains("<del>removed</del>"))
        XCTAssertTrue(result.html.contains("href=\"https://example.com\""))
        XCTAssertTrue(result.html.contains("href=\"https://example.com/docs\""))
        XCTAssertTrue(result.html.contains("title=\"Docs\""))
    }

    func testInlineCodeEscapingEntitiesAndSafeURLs() {
        let result = parser.parse("""
        ``a ` b`` &amp; <tag>

        [unsafe](javascript:alert(1))

        [parameter](https://example.com/$id$ "value $id$")

        ![asset](images/$id$.png)
        ![blocked](file:///etc/passwd)

        <script>alert('xss')</script>
        <span data-id="$id$">value</span>
        """)

        XCTAssertTrue(result.html.contains("<code>a ` b</code> &amp; &lt;tag&gt;"))
        XCTAssertFalse(result.html.contains("href=\"javascript:"))
        XCTAssertTrue(result.html.contains("href=\"https://example.com/$id$\""))
        XCTAssertTrue(result.html.contains("title=\"value $id$\""))
        XCTAssertTrue(result.html.contains("src=\"images/$id$.png\""))
        XCTAssertFalse(result.html.contains("src=\"file:"))
        XCTAssertFalse(result.html.contains("<script>"))
        XCTAssertTrue(result.html.contains("&lt;script&gt;"))
        XCTAssertTrue(result.html.contains("data-id=&quot;$id$&quot;"))
        XCTAssertFalse(result.html.contains("MARKDOWNVIEWERMATHTOKEN"))
    }

    func testInlineAndDisplayMathAreProtectedFromMarkdownParsing() {
        let result = parser.parse("""
        Inline $a_b^2 + *c*$ and \\(x_1 + y_2\\).

        $$
        \\sum_{i=1}^{n} i
        $$

        \\[
        \\frac{1}{2}
        \\]

        ```math
        E = mc^2
        ```
        """)

        XCTAssertTrue(result.html.contains("<span class=\"math-inline\">\\(a_b^2 + *c*\\)</span>"))
        XCTAssertTrue(result.html.contains("<span class=\"math-inline\">\\(x_1 + y_2\\)</span>"))
        XCTAssertTrue(result.html.contains("<div class=\"math-display\">\\[\\sum_{i=1}^{n} i\\]</div>"))
        XCTAssertTrue(result.html.contains("<div class=\"math-display\">\\[\\frac{1}{2}\\]</div>"))
        XCTAssertTrue(result.html.contains("<div class=\"math-display\">\\[E = mc^2\\]</div>"))
        XCTAssertFalse(result.html.contains("<em>c</em>"))
    }

    func testCodeAndMermaidFencesAreNotTreatedAsMath() {
        let result = parser.parse("""
        `` ` $inline_code$ ` ``

        `unclosed code marker followed by $x_1$

            $indented_code$

        ```text
        $not_math$
        ```

        ```mermaid
        graph TD
          A --> B
        ```
        """)

        XCTAssertTrue(result.html.contains("$not_math$"))
        XCTAssertTrue(result.html.contains("<pre><code>$indented_code$\n</code></pre>"))
        XCTAssertTrue(result.html.contains("<code>` $inline_code$ `</code>"))
        XCTAssertTrue(result.html.contains("<span class=\"math-inline\">\\(x_1\\)</span>"))
        XCTAssertTrue(result.html.contains("class=\"language-mermaid\""))
        XCTAssertEqual(result.html.components(separatedBy: "class=\"math-inline\"").count - 1, 1)
    }

    func testMathInContainersEscapesAndCurrency() {
        let result = parser.parse("""
        > $$
        > x_1 + y_2
        > $$

        - $$
          \\int_0^1 x\\,dx
          $$

        > ~~~math
        > \\mathbf{v}
        > ~~~

        - ~~~tex
          \\alpha + \\beta
          ~~~

        > ~~~math
        > unclosed fence

        Outside $z_1$ remains formula.

        Price is $5 and the next item is $10.
        Escaped \\$not_math\\$ and unmatched $value remain text.
        Mixed delimiter $value$$ remains text.
        """)

        XCTAssertEqual(result.html.components(separatedBy: "class=\"math-display\"").count - 1, 4)
        XCTAssertTrue(result.html.contains("\\[x_1 + y_2\\]"))
        XCTAssertTrue(result.html.contains("\\[\\int_0^1 x\\,dx\\]"))
        XCTAssertTrue(result.html.contains("\\[\\mathbf{v}\\]"))
        XCTAssertTrue(result.html.contains("\\[\\alpha + \\beta\\]"))
        XCTAssertTrue(result.html.contains("<span class=\"math-inline\">\\(z_1\\)</span>"))
        XCTAssertTrue(result.html.contains("class=\"language-math\""))
        XCTAssertTrue(result.html.contains("Price is $5 and the next item is $10."))
        XCTAssertTrue(result.html.contains("$not_math$"))
        XCTAssertTrue(result.html.contains("unmatched $value remain text"))
        XCTAssertTrue(result.html.contains("Mixed delimiter $value$$ remains text."))
    }

    func testFrontMatterRequiresClosingDelimiter() {
        let closed = parser.parse("""
        ---
        title: Example
        ---
        # Content
        """)
        XCTAssertTrue(closed.html.contains(String.appLocalized("parser.metadata.summary")))
        XCTAssertTrue(closed.html.contains("<h1 id=\"content\">Content</h1>"))

        let unclosed = parser.parse("""
        ---
        title: Example
        # Content
        """)
        XCTAssertFalse(unclosed.html.contains(String.appLocalized("parser.metadata.summary")))
        XCTAssertTrue(unclosed.html.contains("<hr />"))
        XCTAssertTrue(unclosed.html.contains("<h1 id=\"content\">Content</h1>"))
    }

    func testLineCountIsProducedDuringParsing() {
        XCTAssertEqual(parser.parse("").lineCount, 0)
        XCTAssertEqual(parser.parse("one").lineCount, 1)
        XCTAssertEqual(parser.parse("one\ntwo\nthree").lineCount, 3)
        XCTAssertEqual(parser.parse("one\n").lineCount, 1)
    }
}
