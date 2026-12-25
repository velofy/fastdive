import AppKit
import FastdiveKit
import Observation
import ServiceManagement
import SwiftUI

/// Which Fastdive this is, how it starts, and how to start anew.
struct AboutPane: View {
    let dive: Dive
    @Bindable var login: Login
    let reset: () -> Void

    var body: some View {
        PanelGroup {
            HStack(spacing: 14) {
                Image(nsImage: NSApp?.applicationIconImage ?? NSImage()).resizable().frame(width: 52, height: 52).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Fastdive \(Self.version)").font(.system(size: 15, weight: .semibold, design: .rounded))
                    PanelNote("Open source. Made by Velofy.")
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 12)
                HStack(spacing: 8) {
                    Button("Website") { NSWorkspace.shared.open(URL(string: "https://fastdive.velofy.co")!) }
                    Button("Licence") { NSWorkspace.shared.open(URL(string: "https://github.com/velofy/fastdive/blob/main/LICENSE")!) }
                }
                .fixedSize()
                .buttonStyle(PanelButtons())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        PanelGroup {
            PanelSwitch("Open at Login", login.waits ? "macOS wants your okay first. Allow Fastdive under Login Items." : login.problem ?? "It is there when you turn on your Mac.", on: $login.on)
            if login.waits { PanelRow("Login Items", "In System Settings.") { Button("Open…") { SMAppService.openSystemSettingsLoginItems() } } }
        }
        PanelGroup("Start Anew") {
            PanelRow("Start Over", "It forgets this conversation. All else stays.") { Button("Start Over") { dive.forget() } }
            PanelRow("Reset the Settings", "Every switch and choice goes back to how it came.") { Button("Reset…") { login.asks = true } }
        }
        .confirmationDialog("Put all settings back to how they came?", isPresented: $login.asks) {
            Button("Reset", role: .destructive, action: reset)
        } message: {
            Text(Reset.words)
        }
    }

    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
}

/// Whether the app opens by itself after a login. macOS keeps that, and the person can change it
/// in System Settings too.
@MainActor
@Observable
final class Login {
    /// What macOS knows about it. A test plays it.
    struct Mac {
        var status: () -> SMAppService.Status = { SMAppService.mainApp.status }
        var turn: (Bool) throws -> Void = { $0 ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
    }

    private(set) var status: SMAppService.Status
    private(set) var problem: String?
    /// The person wants to reset the settings, and is asked whether that is so.
    var asks = false
    @ObservationIgnored private let mac: Mac

    init(_ mac: Mac = Mac()) { (self.mac, status) = (mac, mac.status()) }

    func look() { status = mac.status() }

    var waits: Bool { status == .requiresApproval }

    var on: Bool {
        get { status == .enabled || waits }
        set {
            problem = nil
            guard newValue != on else { return }
            do { try mac.turn(newValue) } catch { problem = "macOS did not change that: \(error.localizedDescription)" }
            look()
        }
    }
}
