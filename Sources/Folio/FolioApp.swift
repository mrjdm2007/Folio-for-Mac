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
        if let url = Bundle.module.url(forResource: "AppIcon", withExtension: "png"), let img = NSImage(contentsOf: url) { NSApp.applicationIconImage = img }
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct FolioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = Store()
    @StateObject private var ai = AIModel()
    @StateObject private var editor = EditorState()

    /// Applies a block type to the selected paragraphs, or to the one being typed in.
    private func applyBlockType(_ type: String) {
        guard let nid = editor.nodeID else { return }
        let ids = editor.selected.isEmpty ? (editor.lastFocused.map { [$0] } ?? []) : editor.selected
        store.setType(nid, ids, type)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(ai)
                .environmentObject(editor)
                .frame(minWidth: 960, minHeight: 620)
                .preferredColorScheme(.dark)
                .tint(Color.gold)
                .controlSize(.large)
                .buttonStyle(.folio)
        }
        .commands {
            CommandGroup(after: .newItem) {
                Divider()
                Button("Import Backup…") { store.importBackupDialog() }.keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Export Backup…") { store.exportBackupDialog() }.keyboardShortcut("e", modifiers: [.command, .shift])
            }
            CommandMenu("Blocks") {
                ForEach([("Title", "h1", "1"), ("Heading", "h2", "2"), ("Bullets", "bullet", "3"), ("Numbers", "number", "4"),
                         ("Checklist", "check", "5"), ("Quote", "quote", "6"), ("Code", "code", "7"), ("Plain text", "text", "0")], id: \.1) { item in
                    Button("Turn into \(item.0)") { applyBlockType(item.1) }.keyboardShortcut(KeyEquivalent(Character(item.2)), modifiers: [.command, .option])
                }
                Divider()
                Button("Select All Blocks") { if let nid = editor.nodeID { editor.selected = store.node(nid)?.blocks.map { $0.id } ?? [] } }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                Button("Clear Selection") { editor.selected = [] }
            }
        }
    }
}
