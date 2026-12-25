@testable import FastdiveKit
import Foundation
import Testing

struct PaperTests {
    @Test func readsMarkdown() {
        let html = Paper.body("# Flights to *Goa*\n\nThe **cheapest** is IndiGo [1](https://a.b/c?d=1&e=2).\n\n2. two\n   - in it\n3. three\n\n> said\n\n---\n\n```sh\nls <x>\n```")
        #expect(html.contains("<h1>Flights to <em>Goa</em></h1>"))
        #expect(html.contains(#"<p>The <strong>cheapest</strong> is IndiGo <a class="n" href="https://a.b/c?d=1&amp;e=2" rel="noreferrer">1</a>.</p>"#))
        #expect(html.contains("<ol><li value=\"2\"><p>two</p>\n<ul><li><p>in it</p>\n</li>\n</ul>\n</li>\n<li value=\"3\"><p>three</p>\n</li>\n</ol>"))
        #expect(html.contains("<blockquote><p>said</p>\n</blockquote>") && html.contains("<hr>") && !html.contains("⸻"))
        #expect(html.contains("<pre><code>ls &lt;x&gt;\n</code></pre>"))
    }

    @Test func emptyCellsKeepTheirPlace() {
        let html = Paper.body("| Airline | Price | Note |\n|---|--:|---|\n| | 3,900 | |\n| Air | | ok |").replacingOccurrences(of: "\n", with: "")
        #expect(html.contains(#"<thead><tr><th>Airline</th><th class="r">Price</th><th>Note</th></tr></thead>"#))
        #expect(html.contains(#"<tr><td></td><td class="r">3,900</td><td></td></tr>"#))
        #expect(html.contains(#"<tr><td>Air</td><td class="r"></td><td>ok</td></tr></table>"#))
    }

    /// The text comes from the web in part.
    @Test func nothingInItCanRunOrLoad() {
        let html = Paper.page("""
        # Hi <script>alert(1)</script>

        <script src="https://evil.example/x.js"></script>

        A <b onclick="x()">word</b>, [bad](javascript:alert(1)), [file](file:///etc/passwd), ![pic](https://evil.example/p.png) and `</code><script>`.

        <img src=x onerror=alert(1)>
        """, title: "</title><script>", foot: "<script>")
        #expect(!html.contains("<script") && !html.contains("<img") && !html.contains("<b ") && !html.contains(#"href="javascript"#) && !html.contains(#"href="file"#))
        #expect(html.contains(#"<a href="https://evil.example/p.png" rel="noreferrer">pic</a>"#))
        #expect(html.contains("default-src 'none'"))
    }

    @Test func pagesStandInForMissingSources() {
        #expect(Paper.page("# Hi", title: "Hi", foot: "", pages: ["https://a.b/c"]).contains(#"href="https://a.b/c""#))
        #expect(!Paper.page("# Hi [1](https://x.y)", title: "Hi", foot: "", pages: ["https://a.b/c"]).contains("https://a.b/c"))
    }

    @Test func plainWords() {
        #expect(Paper.plain("# Goa\n\nThe **cheapest** is\n[IndiGo](https://a.b).") == "Goa The cheapest is IndiGo.")
    }
}
