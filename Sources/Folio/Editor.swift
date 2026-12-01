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

/// Shared by the editor and the Blocks menu: which paragraphs are selected and which one was last being typed in.
@MainActor
final class EditorState: ObservableObject {
    @Published var nodeID: String?
    @Published var selected: [String] = []
    @Published var lastFocused: String?
}

private struct BlockFramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

struct EditorView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var editor: EditorState
    let id: String
    @Binding var sel: Dest?
    @State private var tagText = ""
    @State private var importing = false
    @State private var importKind = "file"
    @State private var frames: [String: CGRect] = [:]
    @State private var dragAnchor: String?
    @State private var dragBase: Set<String> = []
    @FocusState private var focus: String?

    var body: some View {
        if let n = store.node(id) {
            let ids = n.blocks.map { $0.id }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.path(id).components(separatedBy: " › ").dropLast().joined(separator: " › ")).font(.caption).foregroundStyle(Color.gold)
                    TextField("Untitled", text: Binding(get: { n.title }, set: { v in store.edit(id) { $0.title = v } }))
                        .textFieldStyle(.plain).font(.system(size: 34, weight: .bold, design: .serif))
                        .onSubmit { if let first = ids.first { focus = first } }
                    TextField("Add tags, separated by commas", text: Binding(
                        get: { tagText.isEmpty && !n.tags.isEmpty ? n.tags.joined(separator: ", ") : tagText },
                        set: { v in tagText = v; store.edit(id) { $0.tags = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } } }
                    )).textFieldStyle(.plain).foregroundStyle(Color.gold).font(.callout).padding(.bottom, 10)
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(n.blocks) { b in
                            BlockRow(nodeID: id, blockID: b.id, sel: $sel, focus: $focus,
                                     isSelected: editor.selected.contains(b.id), anySelected: !editor.selected.isEmpty)
                        }
                    }
                    .coordinateSpace(name: "blocks")
                    .onPreferenceChange(BlockFramesKey.self) { frames = $0 }
                    .overlay(alignment: .leading) {      // drag down this strip to select several paragraphs
                        Color.clear.frame(width: 36).contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("blocks"))
                                .onChanged { dragChanged($0, ids) }.onEnded { dragEnded($0, ids) })
                            .help("Drag here to select several paragraphs. Shift or ⌘ adds to the selection.")
                    }
                    addBar
                }
                .padding(.horizontal, 28).padding(.vertical, 20)
                .frame(maxWidth: 860, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onExitCommand { editor.selected = [] }
            .safeAreaInset(edge: .bottom) { if !editor.selected.isEmpty { BulkBar(nodeID: id) } }
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                for p in providers { _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { store.attachBlock(to: id, url: url) } }
                } }
                return true
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: importKind == "image" ? [.image] : [.item]) { result in
                if case .success(let url) = result { store.attachBlock(to: id, url: url) }
            }
            .onAppear { editor.nodeID = id; editor.selected = [] }
            .onChange(of: id) { _, new in tagText = ""; editor.nodeID = new; editor.selected = [] }
            .onChange(of: focus) { _, f in
                if let f { editor.lastFocused = f; if !editor.selected.isEmpty { editor.selected = [] } }
            }
        }
    }

    // MARK: selecting several paragraphs by dragging in the left margin
    private func idAt(_ y: CGFloat, _ ids: [String]) -> String? {
        var best: (String, CGFloat)?
        for bid in ids {
            guard let f = frames[bid] else { continue }
            if y >= f.minY && y <= f.maxY { return bid }
            let d = min(abs(y - f.minY), abs(y - f.maxY))
            if best == nil || d < best!.1 { best = (bid, d) }
        }
        return best?.0
    }
    private func dragChanged(_ g: DragGesture.Value, _ ids: [String]) {
        if dragAnchor == nil {
            guard let a = idAt(g.startLocation.y, ids) else { return }
            let mods = NSEvent.modifierFlags
            if mods.contains(.shift), let last = editor.selected.last { dragAnchor = last; dragBase = [] }
            else { dragAnchor = a; dragBase = mods.contains(.command) ? Set(editor.selected) : [] }
            focus = nil
        }
        guard let a = dragAnchor, let c = idAt(g.location.y, ids), let ai = ids.firstIndex(of: a), let ci = ids.firstIndex(of: c) else { return }
        let all = dragBase.union(Set(ids[min(ai, ci)...max(ai, ci)]))
        editor.selected = ids.filter { all.contains($0) }
    }
    private func dragEnded(_ g: DragGesture.Value, _ ids: [String]) {
        if abs(g.translation.height) < 3, NSEvent.modifierFlags.contains(.command), let a = idAt(g.startLocation.y, ids), dragBase.contains(a) {
            editor.selected.removeAll { $0 == a }          // ⌘-click on a selected paragraph turns it off again
        }
        dragAnchor = nil; dragBase = []
    }

    private var addBar: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(BLOCK_TYPES, id: \.0) { t in Button(t.1) { store.addBlock(id, Block(type: t.0)) } }
            } label: {
                Label("Add block", systemImage: "plus").font(.system(size: 14, weight: .medium)).padding(.horizontal, 16).padding(.vertical, 9)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            Button { importKind = "image"; importing = true } label: { Label("Image", systemImage: "photo") }
            Button { importKind = "file"; importing = true } label: { Label("File / PDF", systemImage: "paperclip") }
            Button { store.pasteClipboard(into: id) } label: { Label("Paste", systemImage: "doc.on.clipboard") }
            Spacer()
        }.padding(.top, 12).buttonStyle(.folio)
    }
}

/// The bar that appears when paragraphs are selected: change all of them at once.
struct BulkBar: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var editor: EditorState
    let nodeID: String

    private func quick(_ title: String, _ type: String) -> some View {
        Button(title) { store.setType(nodeID, editor.selected, type) }.buttonStyle(.folio)
    }
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text("\(editor.selected.count) selected").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.gold).padding(.trailing, 4)
                quick("Title", "h1"); quick("Heading", "h2"); quick("Text", "text"); quick("Bullets", "bullet"); quick("Numbers", "number"); quick("Checklist", "check"); quick("Quote", "quote")
                Menu {
                    ForEach(BLOCK_TYPES, id: \.0) { t in Button(t.1) { store.setType(nodeID, editor.selected, t.0) } }
                } label: {
                    Label("More", systemImage: "ellipsis").font(.system(size: 14, weight: .medium)).padding(.horizontal, 16).padding(.vertical, 9)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                IconBtn(systemName: "decrease.indent", help: "Outdent") { store.shiftIndent(nodeID, editor.selected, -1) }
                IconBtn(systemName: "increase.indent", help: "Indent") { store.shiftIndent(nodeID, editor.selected, 1) }
                IconBtn(systemName: "plus.square.on.square", help: "Duplicate") { store.duplicateBlocks(nodeID, editor.selected) }
                IconBtn(systemName: "trash", help: "Delete", tint: Color.red) { store.removeBlocks(nodeID, editor.selected); editor.selected = [] }
                Button("Done") { editor.selected = [] }.buttonStyle(.folioProminent)
            }.padding(10)
        }
        .frame(maxWidth: 820)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.12)))
        .shadow(color: Color.black.opacity(0.3), radius: 10, y: 4)
        .padding(.bottom, 14).padding(.horizontal, 20)
    }
}

struct BlockRow: View {
    @EnvironmentObject var store: Store
    let nodeID: String
    let blockID: String
    @Binding var sel: Dest?
    var focus: FocusState<String?>.Binding
    let isSelected: Bool
    let anySelected: Bool
    @State private var hover = false

    private var block: Binding<Block> {
        Binding(get: { store.block(nodeID, blockID) ?? Block() }, set: { store.setBlock(nodeID, $0) })
    }
    private static let multiline: Set<String> = ["code", "latex", "table"]
    private static let lists: Set<String> = ["bullet", "number", "check"]
    private static let simple: Set<String> = ["text", "h1", "h2", "bullet", "number", "check", "quote", "code"]

    var body: some View {
        let b = block.wrappedValue
        let blocks = store.node(nodeID)?.blocks ?? []
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 15)).foregroundStyle(isSelected ? Color.gold : Color.secondary.opacity(0.6))
                .frame(width: 28, height: 28).opacity(hover || anySelected ? 1 : 0)
            content(b, index: blocks.firstIndex { $0.id == blockID } ?? 0, blocks: blocks)
                .padding(.leading, CGFloat(b.indent) * 22)
        }
        .padding(.vertical, 5).padding(.horizontal, 6)
        .frame(minHeight: 44, alignment: .topLeading)
        .background(isSelected ? Color.gold.opacity(0.16) : (hover ? Color.white.opacity(0.05) : Color.clear), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(isSelected ? Color.gold.opacity(0.5) : Color.clear))
        .overlay(alignment: .topTrailing) {
            if hover && !anySelected {
                controls(b).padding(5).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: Color.black.opacity(0.25), radius: 6, y: 2).padding(6).transition(.opacity)
            }
        }
        .background(GeometryReader { geo in Color.clear.preference(key: BlockFramesKey.self, value: [blockID: geo.frame(in: .named("blocks"))]) })
        .animation(.easeOut(duration: 0.12), value: hover)
        .onHover { hover = $0 }
    }

    // MARK: typing behaviour
    private func focusSoon(_ id: String) { DispatchQueue.main.async { focus.wrappedValue = id } }

    /// Enter starts the next paragraph. Lists carry on; an empty list item ends the list.
    private func enter() {
        var b = block.wrappedValue
        if BlockRow.multiline.contains(b.type) { b.text += "\n"; store.setBlock(nodeID, b); return }
        if b.text.isEmpty && (BlockRow.lists.contains(b.type) || b.type == "quote") {
            b.type = "text"; b.indent = 0; store.setBlock(nodeID, b); focusSoon(blockID); return
        }
        var nb = Block(type: BlockRow.lists.contains(b.type) ? b.type : "text")
        nb.indent = b.indent
        store.addBlock(nodeID, nb, after: blockID); focusSoon(nb.id)
    }
    /// Backspace in an empty paragraph: first back to plain text, then remove it and go up one.
    private func backspace() -> KeyPress.Result {
        let b = block.wrappedValue
        guard b.text.isEmpty else { return .ignored }
        if b.type != "text" || b.indent > 0 { var x = b; x.type = "text"; x.indent = 0; store.setBlock(nodeID, x); focusSoon(blockID); return .handled }
        guard let blocks = store.node(nodeID)?.blocks, let i = blocks.firstIndex(where: { $0.id == blockID }), i > 0 else { return .ignored }
        let prev = blocks[i - 1].id
        store.removeBlock(nodeID, blockID); focusSoon(prev)
        return .handled
    }
    /// "# " becomes a title, "## " a heading, "- " a bullet, "1. " a numbered item, "[] " a checklist item, "> " a quote.
    private func shortcut(_ v: String) -> (String, String)? {
        if v.hasPrefix("## ") { return ("h2", String(v.dropFirst(3))) }
        if v.hasPrefix("# ") { return ("h1", String(v.dropFirst(2))) }
        if v.hasPrefix("- ") || v.hasPrefix("* ") { return ("bullet", String(v.dropFirst(2))) }
        if v.hasPrefix("[] ") { return ("check", String(v.dropFirst(3))) }
        if v.hasPrefix("[ ] ") { return ("check", String(v.dropFirst(4))) }
        if v.hasPrefix("> ") { return ("quote", String(v.dropFirst(2))) }
        if let r = v.range(of: "^[0-9]+[.)] ", options: .regularExpression) { return ("number", String(v[r.upperBound...])) }
        return nil
    }
    /// Pasted or typed line breaks become separate paragraphs, so a whole pasted page can be styled in one go.
    private func textChanged(_ v: String) {
        var b = block.wrappedValue
        if !BlockRow.multiline.contains(b.type), v.contains("\n") {
            let parts = v.components(separatedBy: "\n")
            let nextType = BlockRow.lists.contains(b.type) ? b.type : "text"
            b.text = parts[0]; store.setBlock(nodeID, b)
            var after = blockID; var lastID = blockID
            for p in parts.dropFirst() {
                var nb = Block(type: nextType, text: p); nb.indent = b.indent
                store.addBlock(nodeID, nb, after: after); after = nb.id; lastID = nb.id
            }
            focusSoon(lastID); return
        }
        if b.type == "text", let (type, rest) = shortcut(v) { b.type = type; b.text = rest; store.setBlock(nodeID, b); focusSoon(blockID); return }
        b.text = v; store.setBlock(nodeID, b)
    }
    private var textBinding: Binding<String> { Binding(get: { block.wrappedValue.text }, set: { textChanged($0) }) }

    // MARK: content
    private func fontFor(_ type: String) -> Font {
        switch type {
        case "h1": return .system(size: 26, weight: .bold, design: .serif)
        case "h2": return .system(size: 20, weight: .semibold, design: .serif)
        case "quote": return .system(.body, design: .serif).italic()
        case "code": return .system(.body, design: .monospaced)
        default: return .body
        }
    }
    private func promptFor(_ type: String) -> String {
        switch type {
        case "h1": return "Title"; case "h2": return "Heading"; case "check": return "To-do"; case "quote": return "Quote"; case "code": return "Code"
        case "bullet", "number": return "List item"
        default: return "Write, or type # for a title, - for a bullet…"
        }
    }

    @ViewBuilder private func content(_ b: Block, index: Int, blocks: [Block]) -> some View {
        if BlockRow.simple.contains(b.type) {
            HStack(alignment: .top, spacing: 8) {
                switch b.type {
                case "bullet": Text("•").foregroundStyle(Color.gold)
                case "number": Text("\(numberOf(blocks, index)).").foregroundStyle(Color.gold)
                case "check": Toggle("", isOn: block.checked).toggleStyle(.checkbox).labelsHidden()
                case "quote": Rectangle().fill(Color.gold).frame(width: 3)
                default: EmptyView()
                }
                TextField(promptFor(b.type), text: textBinding, axis: .vertical)
                    .textFieldStyle(.plain).font(fontFor(b.type)).lineLimit(1...200)
                    .strikethrough(b.type == "check" && b.checked)
                    .focused(focus, equals: blockID)
                    .onSubmit { enter() }
                    .onKeyPress(.delete) { backspace() }
            }
            .padding(b.type == "code" ? 10 : 0)
            .background(b.type == "code" ? Color.black.opacity(0.35) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        } else {
            other(b)
        }
    }

    @ViewBuilder private func other(_ b: Block) -> some View {
        switch b.type {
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
                Button("Save to question bank") { if let q = quizToQuestion(b, subject: title()) { store.data.questions.append(q) } }.buttonStyle(.folio)
            }.padding(10).background(Color(red: 0.14, green: 0.16, blue: 0.19), in: RoundedRectangle(cornerRadius: 10))
        case "cloze":
            VStack(alignment: .leading) {
                field("Text with {{hidden}} parts, for example A {{capacitor}} stores charge", block.text)
                Button("Save as flashcards") { addClozeCards(store: store, deck: title(), text: b.text) }.buttonStyle(.folio)
            }
        case "flash":
            VStack(alignment: .leading, spacing: 6) {
                Text("FLASHCARD").font(.caption2).foregroundStyle(Color.gold)
                field("Front / question", block.text)
                field("Back / answer", block.extra)
                Button("Save to deck") { store.addCard(title(), b.text, b.extra) }.buttonStyle(.folio)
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

    private func title() -> String { store.node(nodeID)?.title ?? "General" }

    private func field(_ prompt: String, _ text: Binding<String>, font: Font = .body) -> some View {
        TextField(prompt, text: text, axis: .vertical).textFieldStyle(.plain).font(font).lineLimit(1...200).focused(focus, equals: blockID)
    }

    private func controls(_ b: Block) -> some View {
        HStack(spacing: 4) {
            Menu {
                ForEach(BLOCK_TYPES, id: \.0) { t in Button(t.1) { var x = b; x.type = t.0; store.setBlock(nodeID, x) } }
            } label: {
                Image(systemName: "textformat").font(.system(size: 15, weight: .medium)).frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Change block type")
            IconBtn(systemName: "arrow.up", help: "Move up") { store.moveBlock(nodeID, blockID, -1) }
            IconBtn(systemName: "arrow.down", help: "Move down") { store.moveBlock(nodeID, blockID, 1) }
            IconBtn(systemName: "decrease.indent", help: "Outdent") { var x = b; x.indent = max(0, x.indent - 1); store.setBlock(nodeID, x) }
            IconBtn(systemName: "increase.indent", help: "Indent") { var x = b; x.indent = min(4, x.indent + 1); store.setBlock(nodeID, x) }
            IconBtn(systemName: "plus.square.on.square", help: "Duplicate") { store.duplicateBlock(nodeID, blockID) }
            IconBtn(systemName: "trash", help: "Delete block", tint: Color.red) { store.removeBlock(nodeID, blockID) }
        }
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
