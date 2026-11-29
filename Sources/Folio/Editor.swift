import SwiftUI
import AppKit
import UniformTypeIdentifiers

let BLOCK_TYPES: [(String, String)] = [
    ("text", "Text"), ("h1", "Title"), ("h2", "Heading"), ("bullet", "Bullets"), ("number", "Numbers"), ("check", "Checklist"),
    ("quote", "Quote"), ("code", "Code"), ("latex", "Equation"), ("table", "Table"), ("quiz", "Question"), ("cloze", "Fill blank"), ("flash", "Flashcard")
]

/// A page with an Edit / Read switch and the page menu.
struct DocPage: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var ai: AIModel
    let id: String
    @Binding var sel: Dest?
    @State private var reading = false
    @State private var showHistory = false

    var body: some View {
        Group {
            if reading { ReaderView(id: id, sel: $sel) } else { EditorView(id: id, sel: $sel) }
        }
        .toolbar {
            ToolbarItemGroup {
                Picker("Mode", selection: $reading) { Text("Edit").tag(false); Text("Read").tag(true) }.pickerStyle(.segmented)
                Menu {
                    Button("Save snapshot") { store.snapshot(id) }
                    Button("Revision history…") { showHistory = true }
                    Button("Merge with next page") { store.mergeNext(id) }
                    Divider()
                    Button(store.node(id)?.revDue == 0 ? "Start revising this topic" : "Mark as revised") { store.markRevised(id) }
                    Button("Ask Folio AI about this page") { ai.pinned = id; sel = .ai }
                    Divider()
                    Button("Export as PDF…") { PageExporter.exportPDFDialog(store: store, id: id) }
                    Button("Export as Markdown…") { PageExporter.exportMarkdownDialog(store: store, id: id) }
                } label: { Label("Page", systemImage: "ellipsis.circle") }
            }
        }
        .sheet(isPresented: $showHistory) { HistorySheet(id: id) }
        .navigationTitle(store.node(id)?.title ?? "")
    }
}

struct HistorySheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let id: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Revision history").font(.title2)
            let snaps = store.node(id)?.history ?? []
            if snaps.isEmpty { Text("No snapshots yet. Choose Save snapshot in the page menu to keep a version.").foregroundStyle(.secondary) }
            List(Array(snaps.reversed().enumerated()), id: \.offset) { _, s in
                HStack { Text("\(fmtDate(s.time)) · \(s.title)"); Spacer(); Button("Restore") { store.restoreSnap(id, s); dismiss() } }
            }
            HStack { Spacer(); Button("Close") { dismiss() } }
        }.padding(20).frame(width: 480, height: 360)
    }
}

struct EditorView: View {
    @EnvironmentObject var store: Store
    let id: String
    @Binding var sel: Dest?
    @State private var tagText = ""
    @State private var importing = false
    @State private var importKind = "file"

    var body: some View {
        if let n = store.node(id) {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.path(id).components(separatedBy: " › ").dropLast().joined(separator: " › ")).font(.caption).foregroundStyle(Color.gold)
                    TextField("Untitled", text: Binding(get: { n.title }, set: { v in store.edit(id) { $0.title = v } }))
                        .textFieldStyle(.plain).font(.system(size: 34, weight: .bold, design: .serif))
                    TextField("Add tags, separated by commas", text: Binding(
                        get: { tagText.isEmpty && !n.tags.isEmpty ? n.tags.joined(separator: ", ") : tagText },
                        set: { v in tagText = v; store.edit(id) { $0.tags = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } } }
                    )).textFieldStyle(.plain).foregroundStyle(Color.gold).font(.callout).padding(.bottom, 8)
                    ForEach(n.blocks) { b in BlockRow(nodeID: id, blockID: b.id, sel: $sel) }
                    addBar
                }
                .padding(.horizontal, 28).padding(.vertical, 20)
                .frame(maxWidth: 840, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                for p in providers { _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { store.attachBlock(to: id, url: url) } }
                } }
                return true
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: importKind == "image" ? [.image] : [.item]) { result in
                if case .success(let url) = result { store.attachBlock(to: id, url: url) }
            }
            .onChange(of: id) { _, _ in tagText = "" }
        }
    }

    private var addBar: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(BLOCK_TYPES, id: \.0) { t in Button(t.1) { store.addBlock(id, Block(type: t.0)) } }
            } label: { Label("Add block", systemImage: "plus") }
            Button { importKind = "image"; importing = true } label: { Label("Image", systemImage: "photo") }
            Button { importKind = "file"; importing = true } label: { Label("File / PDF", systemImage: "paperclip") }
            Button { store.pasteClipboard(into: id) } label: { Label("Paste", systemImage: "doc.on.clipboard") }
            Spacer()
        }.padding(.top, 12).buttonStyle(.bordered)
    }
}

struct BlockRow: View {
    @EnvironmentObject var store: Store
    let nodeID: String
    let blockID: String
    @Binding var sel: Dest?
    @State private var hover = false

    private var block: Binding<Block> {
        Binding(get: { store.block(nodeID, blockID) ?? Block() }, set: { store.setBlock(nodeID, $0) })
    }

    var body: some View {
        let b = block.wrappedValue
        let n = store.node(nodeID)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                content(b, index: n?.blocks.firstIndex { $0.id == blockID } ?? 0, blocks: n?.blocks ?? [])
                    .padding(.leading, CGFloat(b.indent) * 22)
                if hover { controls(b).transition(.opacity) }
            }
        }
        .padding(.vertical, 3).padding(.horizontal, 6)
        .background(hover ? Color.white.opacity(0.04) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        .onHover { hover = $0 }
    }

    @ViewBuilder private func content(_ b: Block, index: Int, blocks: [Block]) -> some View {
        switch b.type {
        case "h1": field("Title", block.text, font: .system(size: 26, weight: .bold, design: .serif))
        case "h2": field("Heading", block.text, font: .system(size: 20, weight: .semibold, design: .serif))
        case "bullet": HStack(alignment: .top) { Text("•").foregroundStyle(Color.gold); field("List item", block.text) }
        case "number": HStack(alignment: .top) { Text("\(numberOf(blocks, index)).").foregroundStyle(Color.gold); field("List item", block.text) }
        case "check":
            HStack(alignment: .top) { Toggle("", isOn: block.checked).toggleStyle(.checkbox).labelsHidden(); field("To-do", block.text) }
        case "quote":
            HStack(alignment: .top) { Rectangle().fill(Color.gold).frame(width: 3); field("Quote", block.text, font: .system(.body, design: .serif).italic()) }
        case "code":
            field("Code", block.text, font: .system(.body, design: .monospaced))
                .padding(10).background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        case "latex":
            VStack(alignment: .leading) {
                field("LaTeX, for example \\nabla \\times E = -\\partial B / \\partial t", block.text, font: .system(.body, design: .monospaced))
                if !b.text.isEmpty { MathBlock(latex: b.text, dark: true) }
            }
        case "table":
            VStack(alignment: .leading) {
                field("Header 1 | Header 2\nvalue | value", block.text, font: .system(.body, design: .monospaced))
                if !b.text.isEmpty { TablePreview(text: b.text) }
            }
        case "quiz":
            VStack(alignment: .leading, spacing: 6) {
                Text("QUESTION").font(.caption2).foregroundStyle(Color.gold)
                field("Question", block.text)
                field("Options, one per line. Put * before the correct one", block.extra)
                Button("Save to question bank") { if let q = quizToQuestion(b, subject: n(nodeID)) { store.data.questions.append(q) } }.buttonStyle(.bordered)
            }.padding(10).background(Color(red: 0.14, green: 0.16, blue: 0.19), in: RoundedRectangle(cornerRadius: 10))
        case "cloze":
            VStack(alignment: .leading) {
                field("Text with {{hidden}} parts, for example A {{capacitor}} stores charge", block.text)
                Button("Save as flashcards") { addClozeCards(store: store, deck: n(nodeID), text: b.text) }.buttonStyle(.bordered)
            }
        case "flash":
            VStack(alignment: .leading, spacing: 6) {
                Text("FLASHCARD").font(.caption2).foregroundStyle(Color.gold)
                field("Front / question", block.text)
                field("Back / answer", block.extra)
                Button("Save to deck") { store.addCard(n(nodeID), b.text, b.extra) }.buttonStyle(.bordered)
            }.padding(10).background(Color(red: 0.17, green: 0.16, blue: 0.15), in: RoundedRectangle(cornerRadius: 10))
        case "image":
            VStack(alignment: .leading) {
                if let img = NSImage(contentsOf: store.attachmentURL(b.text)) { Image(nsImage: img).resizable().scaledToFit().frame(maxWidth: 700) }
                else { Text("⚠ Image file is missing").foregroundStyle(Color.gold) }
                field("Caption", block.extra, font: .caption)
            }
        case "file":
            HStack { Image(systemName: "paperclip"); Text(b.extra); Spacer(); Button("Open") { sel = .file(b.text, b.extra) } }
        default: field("Write something…", block.text)
        }
    }

    private func n(_ id: String) -> String { store.node(id)?.title ?? "General" }

    private func field(_ prompt: String, _ text: Binding<String>, font: Font = .body) -> some View {
        TextField(prompt, text: text, axis: .vertical).textFieldStyle(.plain).font(font).lineLimit(1...200)
    }

    private func controls(_ b: Block) -> some View {
        HStack(spacing: 2) {
            Menu {
                ForEach(BLOCK_TYPES, id: \.0) { t in Button(t.1) { var x = b; x.type = t.0; store.setBlock(nodeID, x) } }
            } label: { Image(systemName: "textformat") }.menuStyle(.borderlessButton).frame(width: 28)
            Button { store.moveBlock(nodeID, blockID, -1) } label: { Image(systemName: "arrow.up") }
            Button { store.moveBlock(nodeID, blockID, 1) } label: { Image(systemName: "arrow.down") }
            Button { var x = b; x.indent = max(0, x.indent - 1); store.setBlock(nodeID, x) } label: { Image(systemName: "decrease.indent") }
            Button { var x = b; x.indent = min(4, x.indent + 1); store.setBlock(nodeID, x) } label: { Image(systemName: "increase.indent") }
            Button { store.duplicateBlock(nodeID, blockID) } label: { Image(systemName: "plus.square.on.square") }
            Button { store.removeBlock(nodeID, blockID) } label: { Image(systemName: "trash") }.foregroundStyle(.red)
        }.buttonStyle(.borderless)
    }
}

struct TablePreview: View {
    let text: String
    var fg: Color = .primary
    var body: some View {
        let rows = text.split(separator: "\n").map { String($0) }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && $0.range(of: "^[\\s|:\\-]+$", options: .regularExpression) == nil }
            .map { $0.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) } }
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { r, cells in
                HStack(spacing: 0) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { _, c in
                        Text(c).fontWeight(r == 0 ? .bold : .regular).foregroundStyle(fg).padding(6).frame(maxWidth: .infinity, alignment: .leading)
                            .border(fg.opacity(0.25), width: 0.5)
                    }
                }
            }
        }
    }
}

/// One question from a quiz block: options one per line, * marks the correct one.
func quizToQuestion(_ b: Block, subject: String) -> Question? {
    let lines = b.extra.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    if b.text.isEmpty || lines.count < 2 { return nil }
    let correct = max(0, lines.firstIndex { $0.hasPrefix("*") } ?? 0)
    return Question(subject: subject, text: b.text, options: lines.map { $0.hasPrefix("*") ? String($0.dropFirst()).trimmingCharacters(in: .whitespaces) : $0 }, correct: correct)
}

/// One card per {{hidden}} part.
@MainActor func addClozeCards(store: Store, deck: String, text: String) {
    guard let rx = try? NSRegularExpression(pattern: "\\{\\{(.+?)\\}\\}") else { return }
    let ns = text as NSString
    let ms = rx.matches(in: text, range: NSRange(location: 0, length: ns.length))
    for (k, m) in ms.enumerated() {
        var idx = -1; var front = ""; var last = 0
        for m2 in ms {
            idx += 1
            front += ns.substring(with: NSRange(location: last, length: m2.range.location - last))
            front += (idx == k) ? "[…]" : ns.substring(with: m2.range(at: 1))
            last = m2.range.location + m2.range.length
        }
        front += ns.substring(from: last)
        store.addCard(deck, front, ns.substring(with: m.range(at: 1)))
    }
}
