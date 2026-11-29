import SwiftUI
import AppKit

extension Color {
    static let gold = Color(red: 0.83, green: 0.70, blue: 0.41)
    static let graphite = Color(red: 0.09, green: 0.10, blue: 0.11)
    static let panel = Color(red: 0.14, green: 0.15, blue: 0.17)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)      // needed when the app is started from a Swift package
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct FolioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = Store()
    @StateObject private var ai = AIModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(ai)
                .frame(minWidth: 960, minHeight: 620)
                .preferredColorScheme(.dark)
                .tint(Color.gold)
        }
        .commands {
            CommandGroup(after: .newItem) {
                Divider()
                Button("Import Backup…") { store.importBackupDialog() }.keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Export Backup…") { store.exportBackupDialog() }.keyboardShortcut("e", modifiers: [.command, .shift])
            }
        }
    }
}
