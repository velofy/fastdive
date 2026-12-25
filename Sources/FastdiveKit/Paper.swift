import Foundation

/// Turns the Markdown of a job into a page that reads well, on the screen and on paper. The words
/// come from the web in part, so nothing in them can run, load or call home: they are only text,
/// and a link only leads to a website.
public enum Paper {
    /// `foot` says where the page comes from. `pages` are listed as sources if the text names none.
    public static func page(_ markdown: String, title: String, foot: String, pages: [String] = []) -> String {
        var markdown = markdown
        if !pages.isEmpty, !markdown.contains("](http") {
            markdown += "\n\n## Pages it read\n\n" + pages.map { "- <\($0)>" }.joined(separator: "\n")
        }
        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
        <meta name="referrer" content="no-referrer">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(safe(title))</title>
        <style>\(style)</style>
        </head>
        <body>
        <main dir="auto">
        \(body(markdown))
        </main>
        <footer>\(mark)<p>\(safe(foot))</p></footer>
        </body>
        </html>

        """
    }

    /// Only the words, for the voice.
    public static func plain(_ markdown: String) -> String {
        guard let text = parse(markdown) else { return markdown }
        var (out, last) = ("", 0)
        for run in text.runs {
            let block = run.presentationIntent?.components.first?.identity ?? 0
            if block != last, !out.isEmpty { out += " " }
            last = block
            out += String(text[run.range].characters)
        }
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func parse(_ markdown: String) -> AttributedString? {
        try? AttributedString(markdown: markdown, options: .init(allowsExtendedAttributes: false, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible))
    }

    // MARK: HTML

    /// Foundation reads the Markdown. Each run of text says in which blocks it stands, so blocks
    /// open and close where that changes.
    static func body(_ markdown: String) -> String {
        guard let text = parse(markdown) else { return "<pre>\(safe(markdown))</pre>" }
        var out = ""
        var open: [(id: Int, end: String)] = []
        /// The columns of the table that is open, and how many cells its row has by now.
        var (columns, cells) = ([PresentationIntent.TableColumn](), 0)
        func cell(_ i: Int, head: Bool) -> (String, String) {
            let side = columns.indices.contains(i) ? columns[i].alignment : .left
            return ("<\(head ? "th" : "td")\(side == .right ? " class=\"r\"" : side == .center ? " class=\"c\"" : "")>", head ? "</th>" : "</td>")
        }
        func close(to count: Int) {
            while open.count > count {
                let last = open.removeLast()
                // Empty cells at the end of a row have no text, so nothing told of them.
                if last.end.hasPrefix("</tr>") {
                    while cells < columns.count {
                        let (from, to) = cell(cells, head: last.end != "</tr>")
                        out += from + to
                        cells += 1
                    }
                }
                out += last.end + "\n"
            }
        }
        for run in text.runs {
            let blocks = (run.presentationIntent?.components ?? []).reversed().map { $0 }
            let same = zip(open, blocks).prefix { $0.id == $1.identity }.count
            close(to: same)
            var head = open.last?.end == "</tr></thead>"
            for block in blocks.dropFirst(same) {
                let (from, to): (String, String)
                switch block.kind {
                case .paragraph: (from, to) = ("<p>", "</p>")
                case .header(let level): (from, to) = ("<h\(min(max(level, 1), 6))>", "</h\(min(max(level, 1), 6))>")
                case .orderedList: (from, to) = ("<ol>", "</ol>")
                case .unorderedList: (from, to) = ("<ul>", "</ul>")
                case .listItem(let n): (from, to) = (open.last?.end == "</ol>" ? "<li value=\"\(n)\">" : "<li>", "</li>")
                case .codeBlock: (from, to) = ("<pre><code>", "</code></pre>")
                case .blockQuote: (from, to) = ("<blockquote>", "</blockquote>")
                case .thematicBreak: (from, to) = ("<hr>", "")
                case .table(let all):
                    columns = all
                    (from, to) = ("<div class=\"t\"><table>", "</table></div>")
                case .tableHeaderRow, .tableRow:
                    if case .tableHeaderRow = block.kind { head = true } else { head = false }
                    cells = 0
                    (from, to) = head ? ("<thead><tr>", "</tr></thead>") : ("<tr>", "</tr>")
                case .tableCell(let i):
                    while cells < i {
                        let (from, to) = cell(cells, head: head)
                        out += from + to
                        cells += 1
                    }
                    cells = i + 1
                    (from, to) = cell(i, head: head)
                @unknown default: (from, to) = ("<div>", "</div>")
                }
                out += from
                open.append((block.identity, to))
            }
            if case .thematicBreak? = blocks.last?.kind { continue }
            out += words(String(text[run.range].characters), run)
        }
        close(to: 0)
        return out
    }

    private static func words(_ text: String, _ run: AttributedString.Runs.Run) -> String {
        let how = run.inlinePresentationIntent ?? []
        if how.contains(.lineBreak) { return "<br>" }
        var out = safe(text)
        if how.contains(.code) { out = "<code>\(out)</code>" }
        if how.contains(.emphasized) { out = "<em>\(out)</em>" }
        if how.contains(.stronglyEmphasized) { out = "<strong>\(out)</strong>" }
        if how.contains(.strikethrough) { out = "<s>\(out)</s>" }
        // A picture would tell its website that somebody opened the page, so it is a link too.
        guard let url = run.link ?? run.imageURL, ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil else { return out }
        let number = !text.isEmpty && text.allSatisfy(\.isNumber)
        return "<a\(number ? " class=\"n\"" : "") href=\"\(safe(url.absoluteString))\" rel=\"noreferrer\">\(out)</a>"
    }

    static func safe(_ text: String) -> String {
        [("&", "&amp;"), ("<", "&lt;"), (">", "&gt;"), ("\"", "&quot;"), ("'", "&#39;")].reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    // MARK: Looks

    /// The mascot, as in the logo.
    private static let mark = """
    <svg viewBox="4 1 32 39" width="19" height="23" aria-hidden="true"><path fill="#e4572f" d="M4.87 5.87A4.07 4.07 0 0 1 11.56 2.56L34.26 21.76A3.52 3.52 0 0 1 31.99 27.95L23.73 27.95A7.03 7.03 0 0 0 18.2 30.64L13.23 36.98A3.88 3.88 0 0 1 6.3 34.77Z"/><g fill="none" stroke="#fff" stroke-linecap="round"><path stroke-width="2.97" d="M13.52 15.75l.81 3.8"/><path stroke-width="2.43" d="M20.94 14.16l.81 3.8"/><path stroke-width="1.1" d="M16.99 23.14Q19.05 23.8 20.79 22.33"/></g></svg>
    """

    /// The first paragraph is the answer, so it is the largest. All else stays out of the way.
    private static let style = """

    :root { color-scheme: light dark; --ground: #fbfbfa; --ink: #18181a; --soft: #5c5d61; --line: #dfdfdd; --fill: #f0f0ee; --link: #1d5b63 }
    @media (prefers-color-scheme: dark) { :root { --ground: #18181a; --ink: #ececea; --soft: #a2a3a8; --line: #36363a; --fill: #232326; --link: #93c6cb } }
    * { box-sizing: border-box }
    body { margin: 0; padding: 88px 24px 64px; background: var(--ground); color: var(--ink); font: 17px/1.6 -apple-system, system-ui, sans-serif; -webkit-font-smoothing: antialiased; overflow-wrap: break-word }
    main, footer { max-width: 680px; margin: 0 auto }
    h1, h2, h3, h4, h5, h6 { font-family: ui-rounded, "SF Pro Rounded", system-ui, sans-serif; line-height: 1.25; text-wrap: balance; break-after: avoid }
    h1 { font-size: 40px; line-height: 1.12; letter-spacing: -.018em; margin: 0 0 20px }
    h2 { font-size: 24px; letter-spacing: -.01em; margin: 56px 0 12px }
    h3 { font-size: 18px; margin: 36px 0 8px }
    h4, h5, h6 { font-size: 17px; margin: 28px 0 6px }
    p, ul, ol, pre, blockquote, .t { margin: 0 0 18px }
    p { text-wrap: pretty }
    h1 + p { font-size: 21px; line-height: 1.5; margin-bottom: 28px }
    strong { font-weight: 600 }
    ul, ol { padding-inline-start: 24px }
    li { margin: 0 0 8px }
    li > p, li > ul, li > ol, blockquote > p { margin-bottom: 6px }
    li::marker { color: var(--soft); font-variant-numeric: tabular-nums }
    a { color: var(--link); text-decoration-thickness: 1px; text-underline-offset: 3px; text-decoration-color: color-mix(in srgb, var(--link) 40%, transparent) }
    a:hover { text-decoration-color: currentColor }
    a:focus-visible { outline: 2px solid var(--link); outline-offset: 3px; border-radius: 3px }
    a.n { font-size: 11px; font-weight: 600; font-variant-numeric: tabular-nums; line-height: 1; padding: 2px 5px; margin-inline-start: 1px; border-radius: 5px; background: var(--fill); text-decoration: none; vertical-align: 3px }
    a.n:hover { background: var(--line) }
    blockquote { padding-inline-start: 18px; border-inline-start: 2px solid var(--line); color: var(--soft) }
    hr { border: 0; border-top: 1px solid var(--line); margin: 40px 0 }
    code { font: .88em ui-monospace, Menlo, monospace; background: var(--fill); padding: 2px 5px; border-radius: 5px }
    pre { background: var(--fill); padding: 16px 18px; border-radius: 10px; overflow-x: auto; line-height: 1.5 }
    pre code { background: none; padding: 0 }
    .t { overflow-x: auto; margin: 24px 0 28px }
    table { border-collapse: collapse; width: 100%; font-size: 15px; line-height: 1.45; font-variant-numeric: tabular-nums }
    th, td { text-align: start; vertical-align: top; padding: 10px 20px 10px 0; border-bottom: 1px solid var(--line); overflow-wrap: normal }
    th { font-weight: 600; color: var(--soft); vertical-align: bottom }
    th:last-child, td:last-child { padding-inline-end: 0 }
    .r { text-align: end }
    .c { text-align: center }
    footer { display: flex; align-items: center; gap: 12px; margin-top: 72px; padding-top: 20px; border-top: 1px solid var(--line); font-size: 14px; line-height: 1.45; color: var(--soft) }
    footer svg { flex: none }
    footer p { margin: 0 }
    @media (max-width: 560px) { body { padding-top: 56px } h1 { font-size: 32px } h1 + p { font-size: 19px } }
    @media print {
      :root { color-scheme: light; --ground: #fff; --ink: #000; --soft: #55565a; --line: #cfcfcd; --fill: #f1f1ef; --link: #000 }
      @page { margin: 20mm 18mm }
      body { padding: 0; font-size: 11pt }
      main, footer { max-width: none }
      h1 { font-size: 25pt } h1 + p { font-size: 13.5pt } h2 { font-size: 16pt; margin-top: 26pt } table { font-size: 10pt }
      .t { overflow: visible } pre { white-space: pre-wrap }
      a.n { padding: 0; margin: 0; background: none }
      tr, li, pre, blockquote, footer { break-inside: avoid }
      li a:not(.n)::after { content: " " attr(href); font-size: 8.5pt; color: var(--soft); overflow-wrap: anywhere }
      footer { margin-top: 32pt }
    }

    """
}
