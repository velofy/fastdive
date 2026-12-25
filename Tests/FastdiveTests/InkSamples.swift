import AppKit
@testable import Fastdive
import FastdiveKit
import SwiftUI
import Testing

/// Pictures of what the pen draws, over windows that look like real ones. They are for eyes, so
/// they are made only on request:
///
///   FASTDIVE_INK=<folder> swift test --filter InkSamples
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["FASTDIVE_INK"] != nil))
struct InkSamples {
    private static let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FASTDIVE_INK"] ?? "/tmp")
    private static let only = ProcessInfo.processInfo.environment["FASTDIVE_INK_ONLY"]
    static let size = CGSize(width: 1180, height: 740)

    /// What Claude would send for a scene, and the screen that it is for.
    struct Scene: CustomTestStringConvertible {
        let name: String
        var nodes: [(name: String, frame: CGRect)] = []
        let back: AnyView
        let items: String
        /// Parts of the drawing time to make pictures of. 1 is the end.
        var moments: [Double] = [1]
        var testDescription: String { name }
    }

    @Test(arguments: Scene.all) func draws(_ scene: Scene) async throws {
        if let only = Self.only, !scene.name.contains(only) { return }
        let ink = Ink()
        let back = ZStack(alignment: .topLeading) { scene.back }.frame(width: Self.size.width, height: Self.size.height)
        let under = try #require(Self.image(back, scale: 1))
        Self.know(ink, under)
        let work = ContinuousClock().measure { Self.play(scene, on: ink) }
        #expect(!ink.isEmpty)
        let (start, end) = (ink.drawings[0].start, ink.drawings.map(\.end).max()!)
        for moment in scene.moments {
            let time = moment >= 1 ? .infinity : start + (end - start) * moment
            let sheet = ZStack(alignment: .topLeading) {
                back
                ForEach([true, false], id: \.self) { edge in
                    ForEach(ink.drawings) { DrawingView(drawing: $0, time: min(time, $0.end), edge: edge) }
                }
            }.frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
            let image = try #require(Self.image(sheet, scale: 2))
            let name = moment >= 1 ? scene.name : "\(scene.name)-\(Int(moment * 100))"
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: Self.folder.appending(path: name + ".png"))
        }
        print("\(scene.name): \(String(format: "%.1f", end - start)) s to draw, \(work.formatted(.units(allowed: [.milliseconds]))) to work out")
    }

    private static func know(_ ink: Ink, _ image: CGImage) { ink.ground = Ground(image, width: size.width) }

    private static func image(_ view: some View, scale: CGFloat) -> CGImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        return renderer.cgImage
    }

    /// Sends the items through the engine, as Claude's call would go.
    static func play(_ scene: Scene, on ink: Ink) {
        let (engine, mac) = (Engine(), Trial())
        var look: Int?
        mac.screen = ["app": "Notes", "bundle": "com.apple.Notes", "window": "Notes", "w": size.width, "h": size.height, "pw": size.width, "nodes": scene.nodes.enumerated().map { i, n in
            ["i": i + 1, "r": "AXButton", "n": n.name, "x": n.frame.minX, "y": n.frame.minY, "w": n.frame.width, "h": n.frame.height] as [String: Any]
        }]
        engine.onLine = { mac.send($0) }
        mac.onLine = { engine.line($0) }
        engine.onCommand = { c in
            switch c.do {
            case "spawn": mac.start(arguments: [], environment: [:])
            case "see": look = c.n
            case "draw": ink.add(c, on: CGRect(origin: .zero, size: size))
            default: break
            }
        }
        engine.event("start")
        engine.event("ask", ["text": "explain this", "show": false])
        engine.event("screen", mac.screen.merging(["n": look ?? 0]) { $1 })
        mac.calls("scribble", "{\"items\":\(scene.items)}")
    }
}

// MARK: Windows to draw on

private let light = (page: Color(white: 1), bar: Color(red: 0.965, green: 0.965, blue: 0.97), text: Color(white: 0.13), dim: Color(white: 0.5), line: Color(white: 0.88))
private let dark = (page: Color(red: 0.118, green: 0.118, blue: 0.128), bar: Color(red: 0.165, green: 0.165, blue: 0.178), text: Color(white: 0.88), dim: Color(white: 0.56), line: Color(white: 0.24))

private struct Pane<Inside: View>: View {
    let title: String
    var night = false
    @ViewBuilder let inside: Inside

    var body: some View {
        let look = night ? dark : light
        VStack(spacing: 0) {
            ZStack {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(look.text.opacity(0.85))
                HStack(spacing: 8) {
                    ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.78, blue: 0.25)], id: \.self) { Circle().fill($0).frame(width: 12, height: 12) }
                    Spacer()
                }.padding(.leading, 14)
            }
            .frame(height: 38).background(look.bar)
            Rectangle().fill(look.line).frame(height: 1)
            inside.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(look.page)
        }
        .clipShape(.rect(cornerRadius: 12))
        .compositingGroup()
        .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
        .padding(.horizontal, 36).padding(.vertical, 30)
    }
}

/// A picture with light, dark, calm and busy parts.
private struct Photo: View {
    var body: some View {
        Canvas { c, size in
            let all = CGRect(origin: .zero, size: size)
            c.fill(Path(all), with: .linearGradient(Gradient(colors: [Color(red: 0.27, green: 0.45, blue: 0.62), Color(red: 0.93, green: 0.72, blue: 0.55), Color(red: 0.98, green: 0.88, blue: 0.74)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height * 0.62)))
            var random = Wobble(seed: 5)
            for layer in 0..<5 {
                let depth = Double(layer) / 4, base = size.height * (0.46 + 0.12 * Double(layer))
                var ridge = Path()
                ridge.move(to: CGPoint(x: 0, y: size.height))
                var y = base
                for x in stride(from: 0.0, through: size.width + 8, by: 7) {
                    y += random.next() * (5 + 5 * depth) + (base - y) * 0.03
                    ridge.addLine(to: CGPoint(x: x, y: y))
                }
                ridge.addLine(to: CGPoint(x: size.width, y: size.height))
                c.fill(ridge, with: .color(Color(red: 0.42 - 0.36 * depth, green: 0.47 - 0.33 * depth, blue: 0.52 - 0.40 * depth)))
            }
            for _ in 0..<2600 {
                let (x, y) = ((random.next() + 1) / 2 * size.width, size.height * (0.8 + 0.2 * (random.next() + 1) / 2))
                c.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 7 + 5 * random.next(), height: 5)), with: .color(Color(red: 0.30 + 0.22 * random.next(), green: 0.38 + 0.22 * random.next(), blue: 0.10 + 0.08 * random.next()).opacity(0.9)))
            }
        }
    }
}

private struct Desk: View {
    var night = false
    var body: some View {
        LinearGradient(colors: night ? [Color(red: 0.10, green: 0.13, blue: 0.17), Color(red: 0.17, green: 0.15, blue: 0.20)] : [Color(red: 0.70, green: 0.76, blue: 0.79), Color(red: 0.84, green: 0.81, blue: 0.76)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

private struct Mail: View {
    var night = false
    var hindi = false
    var body: some View {
        let look = night ? dark : light
        Pane(title: "Rent agreement", night: night) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Rent agreement for the flat in Indiranagar").font(.system(size: 22, weight: .bold)).foregroundStyle(look.text).padding(.top, 26)
                Text("Meera Rao, yesterday at 18:42").font(.system(size: 13)).foregroundStyle(look.dim).padding(.top, 6)
                VStack(alignment: .leading, spacing: 17) {
                    Text("Hi, here are the points that we talked about on the phone.")
                    Text("The rent is ₹42,000 a month and is due on the 5th.")
                    Text("The deposit is three months of rent and comes back within 30 days.")
                    Text("You can leave after a notice of two months.")
                    Text("Painting costs ₹15,000 when you move out, unless you stay for two years.")
                    Text("Please sign by Friday, so that I can give you the keys on Sunday.")
                }.font(.system(size: 15)).foregroundStyle(look.text).padding(.top, 28)
            }.padding(.leading, 44)
        }
    }

    /// Where the lines of the mail are. Accessibility gives such rows the whole width.
    static let rows: [(String, CGRect)] = ["Hi", "Rent", "Deposit", "Notice", "Painting", "Sign"].enumerated().map { ($1, CGRect(x: 80, y: 180 + CGFloat($0) * 35, width: 1000, height: 18)) }
}

private struct Chart: View {
    var night = false
    static let heights: [CGFloat] = [120, 138, 131, 164, 188, 96, 172, 214, 236, 251, 240, 282]
    var body: some View {
        let look = night ? dark : light
        Pane(title: "Savings 2026", night: night) {
            ZStack(alignment: .topLeading) {
                Text("Savings").font(.system(size: 22, weight: .bold)).foregroundStyle(look.text).offset(x: 44, y: 24)
                Text("₹4,18,200 this year").font(.system(size: 14)).foregroundStyle(look.dim).offset(x: 44, y: 54)
                ForEach(0..<5) { i in
                    Rectangle().fill(look.line).frame(width: 980, height: 1).offset(x: 64, y: 190 + CGFloat(i) * 85)
                    Text("\(80 - i * 20)k").font(.system(size: 11)).foregroundStyle(look.dim).offset(x: 34, y: 183 + CGFloat(i) * 85)
                }
                ForEach(0..<12) { i in
                    UnevenRoundedRectangle(topLeadingRadius: 5, topTrailingRadius: 5).fill(Color(red: 0.30, green: 0.52, blue: 0.62).opacity(night ? 0.85 : 0.75))
                        .frame(width: 42, height: Self.heights[i]).offset(x: 88 + CGFloat(i) * 80, y: 530 - Self.heights[i])
                    Text(["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][i]).font(.system(size: 11)).foregroundStyle(look.dim).offset(x: 98 + CGFloat(i) * 80, y: 538)
                }
            }
        }
    }

    static let bars: [(String, CGRect)] = heights.enumerated().map { ("Bar \($0 + 1)", CGRect(x: 124 + CGFloat($0) * 80, y: 599 - $1, width: 42, height: $1)) }
}

private struct Code: View {
    static let lines = ["func total(of cart: [Item]) -> Decimal {", "    var sum = Decimal.zero", "    for item in cart {", "        sum += item.price", "    }", "    return sum", "}", "", "let cart = try await store.cart(for: user)", "let price = total(of: cart)", "guard price < limit else { throw Failure.tooMuch }", "try await pay(price, with: card)"]
    var body: some View {
        Pane(title: "Cart.swift", night: true) {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(Self.lines.indices, id: \.self) { i in
                    HStack(spacing: 18) {
                        Text("\(i + 1)").foregroundStyle(Color(white: 0.4)).frame(width: 22, alignment: .trailing)
                        Text(Self.colored(Self.lines[i]))
                    }.font(.system(size: 14.5, design: .monospaced)).frame(height: 18)
                }
            }.padding(.top, 22).padding(.leading, 18)
        }
    }

    private static func colored(_ line: String) -> AttributedString {
        var all = AttributedString(line)
        all.foregroundColor = Color(red: 0.84, green: 0.86, blue: 0.89)
        for word in ["func", "var", "for", "in ", "return", "let", "try", "await", "guard", "else", "throw"] {
            if let r = all.range(of: word) { all[r].foregroundColor = Color(red: 0.93, green: 0.49, blue: 0.61) }
        }
        return all
    }

    static let rows: [(String, CGRect)] = lines.indices.map { ("Line \($0 + 1)", CGRect(x: 94, y: 91 + CGFloat($0) * 27, width: 1000, height: 18)) }
}

private struct Sheet: View {
    var night = false
    var body: some View { Rectangle().fill(night ? dark.page : light.page) }
}

extension InkSamples.Scene {
    static let all: [InkSamples.Scene] = [
        .init(name: "chart", nodes: Chart.bars, back: AnyView(ZStack { Desk(); Chart() }), items: """
        [{"kind":"circle","id":6,"color":"red"},{"kind":"arrow","x":640,"y":215,"to_id":6,"text":"new laptop!","color":"red"},
         {"kind":"path","points":[700,372,790,340,880,318,1010,276],"color":"green"},{"kind":"write","x":820,"y":205,"text":"back on track","color":"green","size":32},
         {"kind":"box","id":12,"color":"blue","text":"best month"}]
        """, moments: [0.35, 0.7, 1]),
        .init(name: "chart-night", nodes: Chart.bars, back: AnyView(ZStack { Desk(night: true); Chart(night: true) }), items: """
        [{"kind":"circle","id":6,"color":"red"},{"kind":"arrow","x":640,"y":215,"to_id":6,"text":"new laptop!","color":"red"},
         {"kind":"path","points":[700,372,790,340,880,318,1010,276],"color":"green"},{"kind":"write","x":820,"y":205,"text":"back on track","color":"green","size":32},
         {"kind":"box","id":12,"color":"yellow","text":"best month"}]
        """),
        .init(name: "mail", nodes: Mail.rows, back: AnyView(ZStack { Desk(); Mail() }), items: """
        [{"kind":"underline","id":3,"color":"red"},{"kind":"circle","x":396,"y":209,"to_x":425,"to_y":238,"color":"red"},
         {"kind":"arrow","x":660,"y":420,"to_id":5,"color":"blue","text":"ask her to drop this one"},
         {"kind":"write","x":90,"y":470,"to_x":700,"text":"In short: 42,000 a month, 1,26,000 to begin with,\\nand 2 months to leave. Sounds fair to me!","color":"black","size":30}]
        """, moments: [0.5, 1]),
        .init(name: "mail-hindi", nodes: Mail.rows, back: AnyView(ZStack { Desk(); Mail() }), items: """
        [{"kind":"underline","id":3,"color":"red"},{"kind":"arrow","x":720,"y":420,"to_id":5,"color":"blue","text":"इस पर बात करो"},
         {"kind":"write","x":90,"y":460,"to_x":760,"text":"किराया हर महीने ₹42,000 है, और\\nतीन महीने का deposit वापस मिलेगा।","color":"black","size":34}]
        """, moments: [0.5, 1]),
        .init(name: "code", nodes: Code.rows, back: AnyView(ZStack { Desk(night: true); Code() }), items: """
        [{"kind":"box","x":118,"y":140,"to_x":330,"to_y":226,"color":"yellow"},{"kind":"arrow","x":560,"y":170,"to_x":336,"to_y":182,"color":"yellow","text":"adds up every price"},
         {"kind":"underline","id":11,"color":"red"},{"kind":"write","x":130,"y":450,"text":"What if the cart is empty?\\nThen price is 0, and we pay nothing.","color":"white","size":28},
         {"kind":"circle","x":118,"y":388,"to_x":300,"to_y":412,"color":"green","text":"only now money moves"}]
        """),
        .init(name: "photo", back: AnyView(Photo()), items: """
        [{"kind":"card","x":90,"y":120,"to_x":300,"to_y":200,"text":"You ask","color":"white"},{"kind":"arrow","x":305,"y":160,"to_x":430,"to_y":160,"color":"white"},
         {"kind":"card","x":440,"y":120,"to_x":650,"to_y":200,"text":"Claude thinks","color":"yellow"},{"kind":"arrow","x":655,"y":160,"to_x":780,"to_y":160,"color":"white"},
         {"kind":"card","x":790,"y":120,"to_x":1020,"to_y":200,"text":"Your Mac does it","color":"white"},
         {"kind":"circle","x":420,"y":330,"to_x":600,"to_y":430,"color":"red","text":"the pass, 2,400 m"},
         {"kind":"write","x":120,"y":600,"to_x":700,"text":"We start here at six in the morning, walk along the river, and are up there before the sun is hot.","color":"white","size":28},
         {"kind":"write","x":690,"y":676,"to_x":1120,"text":"All of this is the old forest. Look for the two white stones.","color":"green"}]
        """),
        .init(name: "marks", nodes: Mail.rows, back: AnyView(ZStack { Desk(); Mail() }), items: """
        [{"kind":"highlight","id":2},{"kind":"number","id":4,"text":"1 ask for one month","color":"blue"},{"kind":"number","id":6,"text":"2 then sign","color":"blue"},
         {"kind":"underline","id":5,"style":"wavy","color":"red"},{"kind":"bracket","x":80,"y":180,"to_x":560,"to_y":268,"text":"all of this is\nnormal in Bangalore","color":"green"},
         {"kind":"circle","x":96,"y":244,"to_x":150,"to_y":260,"style":"dashed","color":"red"},{"kind":"star","x":760,"y":120,"size":46,"color":"yellow"},{"kind":"check","x":840,"y":120,"size":46,"color":"green"},{"kind":"cross","x":900,"y":100,"to_x":940,"to_y":140,"color":"red"},
         {"kind":"underline","x":80,"y":126,"to_x":500,"to_y":126,"style":"double","color":"orange"},{"kind":"arrow","x":900,"y":560,"to_x":700,"to_y":440,"style":"dashed","color":"pink","text":"here is the space for your own ideas, and they can be long"}]
        """, moments: [0.45, 1]),
        .init(name: "marks-night", nodes: Mail.rows, back: AnyView(ZStack { Desk(night: true); Mail(night: true) }), items: """
        [{"kind":"highlight","id":2},{"kind":"highlight","x":84,"y":252,"to_x":330,"to_y":266,"color":"pink"},{"kind":"number","id":4,"text":"1 ask for one month","color":"blue"},{"kind":"number","id":6,"text":"2 then sign","color":"blue"},
         {"kind":"underline","id":5,"style":"wavy","color":"red"},{"kind":"bracket","x":80,"y":180,"to_x":560,"to_y":268,"text":"all of this is\nnormal in Bangalore","color":"green"},
         {"kind":"star","x":760,"y":120,"size":46,"color":"yellow"},{"kind":"check","x":840,"y":120,"size":46,"color":"green"},{"kind":"cross","x":900,"y":100,"to_x":940,"to_y":140,"color":"red"},
         {"kind":"underline","x":80,"y":126,"to_x":500,"to_y":126,"style":"double","color":"orange"},{"kind":"write","x":100,"y":300,"text":"It says two months here, but one month is usual, so ask her.","color":"white"}]
        """),
        .init(name: "maths", back: AnyView(Sheet()), items: """
        [{"kind":"write","x":80,"y":50,"text":"(x + 3)² = x² + 6x + 9","color":"blue","size":54},{"kind":"write","x":80,"y":150,"text":"3x - 7 = 11\\n3x = 18\\nx = 6","color":"black","size":44},
         {"kind":"lines","points":[620,480,620,180],"color":"black"},{"kind":"lines","points":[620,480,1040,480],"color":"black"},{"kind":"path","points":[640,460,720,452,800,410,880,320,960,200],"color":"red"},
         {"kind":"write","x":900,"y":490,"text":"time","color":"black"},{"kind":"write","x":640,"y":170,"text":"growth","color":"black"},
         {"kind":"write","x":80,"y":400,"text":"half of 128 is 64\\n25% of 80 = 20\\nQ1: why? & how much: $19.99","color":"green","size":34}]
        """),
        .init(name: "letters", back: AnyView(Sheet()), items: """
        [{"kind":"write","x":40,"y":24,"text":"The quick brown fox jumps over the lazy dog","color":"black","size":48},{"kind":"write","x":40,"y":92,"text":"ABCDEFGHIJKLMNOPQRSTUVWXYZ","color":"blue","size":48},
         {"kind":"write","x":40,"y":160,"text":"abcdefghijklmnopqrstuvwxyz 0123456789","color":"red","size":48},{"kind":"write","x":40,"y":228,"text":"Hello, letter! (little coffee) aeiou... see all? 'It is' \\"ok\\"","color":"black","size":40},
         {"kind":"write","x":40,"y":290,"text":"+ - × ÷ = < > / % & @ # $ € £ ₹ * ° → ← ✓ : ; [ ] { } ~ ^ _ |","color":"black","size":40},{"kind":"write","x":40,"y":350,"text":"Größe, café, señor, garçon, naïve, Łódź, Ångström, žluťoučký kůň","color":"green","size":36},
         {"kind":"write","x":40,"y":410,"text":"Small words are read as easily as large ones, also when there are many of them in a row and nobody waits.","color":"black","size":20},{"kind":"write","x":40,"y":440,"text":"Tiny notes at sixteen points should still look like somebody wrote them with care.","color":"red","size":16},
         {"kind":"write","x":40,"y":470,"text":"Привет, как дела? Γειά σου","color":"blue","size":36},{"kind":"write","x":40,"y":520,"text":"नमस्ते, यह हिंदी में लिखा हुआ है। क्या आप पढ़ सकते हैं?","color":"red","size":36},{"kind":"write","x":40,"y":580,"text":"வணக்கம்  నమస్కారం  مرحبا  こんにちは  你好  안녕","color":"black","size":36},
         {"kind":"write","x":40,"y":640,"text":"minimum","color":"black","size":80},{"kind":"write","x":420,"y":640,"text":"Good job","color":"orange","size":80}]
        """),
    ]
}
