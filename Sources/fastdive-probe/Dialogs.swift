import AppKit
import WebKit

/// Dialogs of an app, for the tests to read and press. They are far off the screen and clear, and
/// they never take the focus. Each press is printed. A line on the input closes or changes them.
@MainActor
final class Stand: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    private let kind: String
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 300), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private var alert: NSAlert?
    private var web: WKWebView?

    init(_ kind: String) { self.kind = kind }

    func applicationDidFinishLaunching(_ note: Notification) {
        window.title = "Stand"
        hide(window)
        switch kind {
        case "alert": ask("Delete “Milk”?", "This cannot be undone.", ["Delete", "Cancel"])
        case "plain": ask("Show the ruler?", "You can hide it again.", ["OK", "Cancel"])
        case "secret":
            ask("Unlock the notes", "Enter the code.", ["OK", "Cancel"], field: NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24)))
        case "form": ask("Name the folder", "", ["Create", "Cancel"], field: NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24)))
        case "files":
            let panel = NSOpenPanel()
            panel.alphaValue = 0
            panel.beginSheetModal(for: window) { _ in }
        case "page", "site":
            let web = WKWebView(frame: window.contentView!.bounds)
            web.navigationDelegate = self
            window.contentView?.addSubview(web)
            self.web = web
            let dialog = """
            <div role="alertdialog" aria-modal="true" aria-label="Confirm payment"><h2>Confirm payment</h2><p>You will be charged 499 rupees.</p>
            <button onclick="document.title='Cancel'">Cancel</button> <button onclick="document.title='Confirm'">Confirm</button></div>
            """
            let page = "<h1>Shop</h1><button>Buy</button><iframe srcdoc='<button>Ad</button>'></iframe>\(kind == "page" ? dialog : "")"
            web.loadHTMLString("<!doctype html><title>Shop</title>\(page)", baseURL: URL(string: "https://www.shop.example/cart")!)
        default: button("OK", at: 20)
            button("Cancel", at: 140)
        }
        window.orderBack(nil)
        if kind != "page", kind != "site" { say("open") }
        // A test that dies must not leave this behind.
        DispatchQueue.main.asyncAfter(deadline: .now() + 40) { exit(3) }
        Thread.detachNewThread { [self] in
            while let line = readLine() { DispatchQueue.main.async { MainActor.assumeIsolated { self.hear(line) } } }
            exit(0)
        }
    }

    private func hide(_ window: NSWindow) {
        window.alphaValue = 0
        window.setFrameOrigin(NSPoint(x: -9000, y: -9000))
    }

    private func ask(_ title: String, _ text: String, _ names: [String], field: NSView? = nil) {
        let alert = NSAlert()
        (alert.messageText, alert.informativeText, alert.accessoryView) = (title, text, field)
        names.forEach { alert.addButton(withTitle: $0) }
        alert.window.alphaValue = 0
        alert.beginSheetModal(for: window) { [self] answer in
            let n = answer.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            say(names.indices.contains(n) ? names[n] : "closed")
        }
        self.alert = alert
    }

    private func button(_ name: String, at x: CGFloat) {
        let button = NSButton(title: name, target: nil, action: nil)
        button.setFrameOrigin(NSPoint(x: x, y: 20))
        window.contentView?.addSubview(button)
    }

    private func hear(_ line: String) {
        guard let alert else { return }
        switch line {
        case "close": window.endSheet(alert.window)
        case "again":
            window.endSheet(alert.window)
            ask("Delete “Bread”?", "This cannot be undone.", ["Delete", "Cancel"])
        default: break
        }
    }

    func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
        say("open")
        Task {
            while web.title == "Shop" || web.title?.isEmpty != false { try? await Task.sleep(for: .milliseconds(50)) }
            say(web.title ?? "")
        }
    }

    private func say(_ text: String) {
        print(text)
        fflush(stdout)
    }
}
