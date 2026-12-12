import AppKit
import NTFSBuddyCore
import SwiftUI

final class NTFSBuddyAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Keep app strictly as a clean menu-bar accessory (no clutter in Dock)
        NSApp.setActivationPolicy(.accessory)
    }
}

@main
struct NTFSBuddyApp: App {
    @NSApplicationDelegateAdaptor(NTFSBuddyAppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(appState: appState)
        } label: {
            Label("NTFSBuddy", systemImage: appState.menuBarSymbolName)
        }
        .menuBarExtraStyle(.window)

        Window("NTFSBuddy 设置", id: "settings") {
            SettingsWindowView(appState: appState)
        }
        .windowResizability(.contentSize)
    }
}
