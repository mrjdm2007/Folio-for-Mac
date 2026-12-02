import SwiftUI
import AppKit

struct TreeItem: Identifiable {
    let id: String
    let title: String
    let kind: String
    let children: [TreeItem]?
}

@MainActor
final class Store: ObservableObject {
    @Published var data = Notebook() { didSet { if !loading { scheduleSave() } } }
    private var loading = false
    let dir: URL
    let attachDir: URL
    var fileURL: URL { dir.appendingPathComponent("folio.json") }
    private var saveTask: Task<Void, Never>?

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Folio")
        dir = base
        attachDir = base.appendingPathComponent("attachments")
        try? FileManager.default.createDirectory(at: attachDir, withIntermediateDirectories: true)
        load()
        sync.start()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }

    // MARK: saving
    private func load() {
        guard let raw = try? Data(contentsOf: fileURL) else { return }
        loading = true; defer { loading = false }
        if let n = try? JSONDecoder().decode(Notebook.self, from: raw) { data = n }
        else { try? raw.write(to: dir.appendingPathComponent("folio.corrupt-\(nowMs()).json")) }   // never overwrite a file we couldn't read
    }
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { try? await Task.sleep(nanoseconds: 400_000_000); if !Task.isCancelled { writeNow() } }
        sync.changed()
    }
    lazy var sync: SyncEngine = SyncEngine(store: self)
    func writeNow() {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        if let d = try? e.encode(data) { try? d.write(to: fileURL, options: .atomic) }
    }
    func flush() { saveTask?.cancel(); writeNow() }
    func mutate(_ f: (inout Notebook) -> Void) { var d = data; f(&d); data = d }

    // MARK: tree
    func node(_ id: String) -> Node? { data.nodes.first { $0.id == id } }
    func children(_ parent: String?) -> [Node] { data.nodes.filter { $0.parentId == parent && !$0.deleted } }
    func path(_ id: String) -> String {
        var out: [String] = []; var n = node(id)
        while let x = n { out.insert(x.title, at: 0); n = x.parentId.flatMap { node($0) } }
        return out.joined(separator: " › ")
    }
    func tree() -> [TreeItem] { build(nil) }
    private func build(_ parent: String?) -> [TreeItem] {
        children(parent).map { n in
            let kids = build(n.id)
            return TreeItem(id: n.id, title: n.title, kind: n.kind, children: (n.isDoc && kids.isEmpty) ? nil : kids)
        }
    }
    @discardableResult
    func add(parent: String?, kind: String, title: String) -> String {
        let n = Node(parentId: parent, kind: kind, title: title.isEmpty ? "Untitled" : title, blocks: (kind == "topic" || kind == "page") ? [Block()] : [])
        data.nodes.append(n)
        return n.id
    }
    func edit(_ id: String, touch: Bool = true, _ f: (inout Node) -> Void) {
        mutate { d in
            guard let i = d.nodes.firstIndex(where: { $0.id == id }) else { return }
            f(&d.nodes[i]); if touch { d.nodes[i].updated = nowMs() }
        }
    }
    func descendants(_ id: String) -> Set<String> {
        var out: Set<String> = [id]; var changed = true
        while changed {
            changed = false
            for n in data.nodes { if let p = n.parentId, out.contains(p), !out.contains(n.id) { out.insert(n.id); changed = true } }
        }
        return out
    }
    func trash(_ id: String) {
        let ids = descendants(id)
        mutate { d in for i in d.nodes.indices where ids.contains(d.nodes[i].id) { d.nodes[i].deleted = true } }
    }
    func restore(_ id: String) {
        var ids = descendants(id); var p = node(id)?.parentId
        while let x = p { ids.insert(x); p = node(x)?.parentId }
        mutate { d in for i in d.nodes.indices where ids.contains(d.nodes[i].id) { d.nodes[i].deleted = false } }
    }
    func purge(_ id: String) { let ids = descendants(id); mutate { $0.nodes.removeAll { ids.contains($0.id) } } }
    func duplicate(_ id: String) {
        let ids = descendants(id); var map: [String: String] = [:]
        for i in ids { map[i] = uid() }
        mutate { d in
            let copies: [Node] = d.nodes.filter { ids.contains($0.id) }.map { n in
                var c = n; c.id = map[n.id] ?? uid()
                c.parentId = (n.id == id) ? n.parentId : n.parentId.flatMap { map[$0] }
                if n.id == id { c.title += " (copy)" }
                c.updated = nowMs(); return c
            }
            d.nodes.append(contentsOf: copies)
        }
    }
    func move(_ id: String, up: Bool) {
        mutate { d in
            guard let n = d.nodes.first(where: { $0.id == id }) else { return }
            let sib = d.nodes.filter { $0.parentId == n.parentId && !$0.deleted }
            guard let i = sib.firstIndex(where: { $0.id == id }) else { return }
            let j = up ? i - 1 : i + 1
            guard j >= 0, j < sib.count, let a = d.nodes.firstIndex(where: { $0.id == id }), let b = d.nodes.firstIndex(where: { $0.id == sib[j].id }) else { return }
            d.nodes.swapAt(a, b)
        }
    }
    func rename(_ id: String, _ title: String) { edit(id) { $0.title = title } }
    func toggleBookmark(_ id: String) { edit(id, touch: false) { $0.bookmarked.toggle() } }

    // MARK: blocks
    func block(_ nid: String, _ bid: String) -> Block? { node(nid)?.blocks.first { $0.id == bid } }
    func setBlock(_ nid: String, _ b: Block) { edit(nid) { n in if let i = n.blocks.firstIndex(where: { $0.id == b.id }) { n.blocks[i] = b } } }
    func addBlock(_ nid: String, _ b: Block, after: String? = nil) {
        edit(nid) { n in
            if let a = after, let i = n.blocks.firstIndex(where: { $0.id == a }) { n.blocks.insert(b, at: i + 1) } else { n.blocks.append(b) }
        }
    }
    func removeBlock(_ nid: String, _ bid: String) { edit(nid) { $0.blocks.removeAll { $0.id == bid } } }
    func moveBlock(_ nid: String, _ bid: String, _ delta: Int) {
        edit(nid) { n in
            guard let i = n.blocks.firstIndex(where: { $0.id == bid }), n.blocks.indices.contains(i + delta) else { return }
            n.blocks.swapAt(i, i + delta)
        }
    }
    func duplicateBlock(_ nid: String, _ bid: String) {
        guard var b = block(nid, bid) else { return }
        b.id = uid(); addBlock(nid, b, after: bid)
    }
    // group operations for several selected paragraphs
    func setType(_ nid: String, _ ids: [String], _ type: String) {
        guard !ids.isEmpty else { return }
        edit(nid) { n in
            for i in n.blocks.indices where ids.contains(n.blocks[i].id) {
                n.blocks[i].type = type
                if type == "text" || type == "h1" || type == "h2" { n.blocks[i].indent = 0 }
            }
        }
    }
    func shiftIndent(_ nid: String, _ ids: [String], _ delta: Int) {
        edit(nid) { n in for i in n.blocks.indices where ids.contains(n.blocks[i].id) { n.blocks[i].indent = max(0, min(4, n.blocks[i].indent + delta)) } }
    }
    func removeBlocks(_ nid: String, _ ids: [String]) {
        edit(nid) { n in n.blocks.removeAll { ids.contains($0.id) }; if n.blocks.isEmpty { n.blocks = [Block()] } }
    }
    func duplicateBlocks(_ nid: String, _ ids: [String]) {
        edit(nid) { n in
            let group = n.blocks.filter { ids.contains($0.id) }.map { b -> Block in var c = b; c.id = uid(); return c }
            if let last = n.blocks.lastIndex(where: { ids.contains($0.id) }) { n.blocks.insert(contentsOf: group, at: last + 1) }
        }
    }
    func snapshot(_ nid: String) {
        edit(nid, touch: false) { n in n.history.append(Snap(time: nowMs(), title: n.title, blocks: n.blocks)); if n.history.count > 30 { n.history.removeFirst() } }
    }
    func restoreSnap(_ nid: String, _ s: Snap) { edit(nid) { $0.title = s.title; $0.blocks = s.blocks } }
    func mergeNext(_ nid: String) {
        mutate { d in
            guard let n = d.nodes.first(where: { $0.id == nid }) else { return }
            let sib = d.nodes.filter { $0.parentId == n.parentId && !$0.deleted && $0.isDoc }
            guard let i = sib.firstIndex(where: { $0.id == nid }), i + 1 < sib.count else { return }
            let nx = sib[i + 1]
            if let a = d.nodes.firstIndex(where: { $0.id == nid }), let b = d.nodes.firstIndex(where: { $0.id == nx.id }) {
                d.nodes[a].blocks += nx.blocks; d.nodes[a].updated = nowMs(); d.nodes[b].deleted = true
            }
        }
    }

    // MARK: search and tags
    func allTags() -> [(String, Int)] {
        var counts: [String: Int] = [:]
        for n in data.nodes where !n.deleted { for t in n.tags { counts[t, default: 0] += 1 } }
        return counts.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    }
    func renameTag(_ old: String, _ new: String) {
        let t = new.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: ""); if t.isEmpty { return }
        mutate { d in for i in d.nodes.indices where d.nodes[i].tags.contains(old) {
            var seen = Set<String>(); d.nodes[i].tags = d.nodes[i].tags.map { $0 == old ? t : $0 }.filter { seen.insert($0).inserted }
        } }
    }
    func deleteTag(_ tag: String) { mutate { d in for i in d.nodes.indices { d.nodes[i].tags.removeAll { $0 == tag } } } }
    func pdfText(_ n: Node) -> String { n.blocks.filter { $0.type == "file" }.compactMap { data.texts[$0.text] }.joined(separator: "\n") }
    func search(_ q: String) -> [Node] {
        let query = q.trimmingCharacters(in: .whitespaces); if query.isEmpty { return [] }
        return data.nodes.filter { n in
            guard n.isDoc, !n.deleted else { return false }
            if query.hasPrefix("#") { let t = String(query.dropFirst()); return n.tags.contains { $0.localizedCaseInsensitiveContains(t) } }
            return n.title.localizedCaseInsensitiveContains(query) || n.tags.contains { $0.localizedCaseInsensitiveContains(query) }
                || n.blocks.contains { $0.text.localizedCaseInsensitiveContains(query) || $0.extra.localizedCaseInsensitiveContains(query) }
                || pdfText(n).localizedCaseInsensitiveContains(query)
        }.sorted { $0.updated > $1.updated }
    }
    func recent(_ n: Int) -> [Node] {
        Array(data.nodes.filter { $0.isDoc && !$0.deleted && $0.blocks.contains { !$0.text.isEmpty || $0.type == "image" } }.sorted { $0.updated > $1.updated }.prefix(n))
    }

    // MARK: attachments
    func attachmentURL(_ stored: String) -> URL { attachDir.appendingPathComponent(stored) }
    func attach(_ url: URL) -> (stored: String, name: String)? {
        let ext = url.pathExtension.lowercased()
        let stored = uid() + (ext.isEmpty ? "" : "." + ext)
        let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do { try FileManager.default.copyItem(at: url, to: attachmentURL(stored)); return (stored, url.lastPathComponent) } catch { return nil }
    }
    func attachBlock(to nid: String, url: URL) {
        guard let r = attach(url) else { return }
        let img = ["png", "jpg", "jpeg", "gif", "heic", "webp", "tiff", "bmp"].contains(url.pathExtension.lowercased())
        addBlock(nid, Block(type: img ? "image" : "file", text: r.stored, extra: r.name))
    }
    func pasteClipboard(into nid: String) {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            urls.forEach { attachBlock(to: nid, url: $0) }; return
        }
        if let img = NSImage(pasteboard: pb), let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            let stored = uid() + ".png"
            try? png.write(to: attachmentURL(stored))
            addBlock(nid, Block(type: "image", text: stored, extra: "Pasted image")); return
        }
        if let s = pb.string(forType: .string) { addBlock(nid, Block(text: s)) }
    }

    // MARK: backup (same format as Android)
    func exportBackup(to url: URL) throws {
        var files: [String: String] = [:]
        for b in data.nodes.flatMap({ $0.blocks }) where b.type == "image" || b.type == "file" {
            if let d = try? Data(contentsOf: attachmentURL(b.text)) { files[b.text] = d.base64EncodedString() }
        }
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try e.encode(BackupFile(data: data, files: files)).write(to: url, options: .atomic)
    }
    func importBackup(from url: URL) -> Bool {
        guard let raw = try? Data(contentsOf: url), String(data: raw, encoding: .utf8)?.contains("\"schema\"") == true else { return false }
        let dec = JSONDecoder()
        if let bf = try? dec.decode(BackupFile.self, from: raw) {
            for (name, b64) in bf.files { if let d = Data(base64Encoded: b64) { try? d.write(to: attachmentURL(name)) } }
            data = bf.data; return true
        }
        if let nb = try? dec.decode(Notebook.self, from: raw) { data = nb; return true }
        return false
    }
    func exportBackupDialog() {
        let p = NSSavePanel(); p.nameFieldStringValue = "folio-backup.json"
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try exportBackup(to: u) } catch { NSAlert(error: error).runModal() }
    }
    func importBackupDialog() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.json]; p.allowsMultipleSelection = false
        guard p.runModal() == .OK, let u = p.url else { return }
        let a = NSAlert()
        if importBackup(from: u) { a.messageText = "Backup restored" } else { a.messageText = "That file is not a valid Folio backup" }
        a.runModal()
    }

    // MARK: flashcards (same scheduling as Android)
    func addCard(_ deck: String, _ front: String, _ back: String) {
        let dk = deck.isEmpty ? "Default" : deck
        if front.isEmpty || data.cards.contains(where: { $0.deck == dk && $0.front == front }) { return }
        data.cards.append(Flash(deck: dk, front: front, back: back))
    }
    func rate(_ id: String, _ r: Int) {
        mutate { d in
            let day = isoDay(); d.reviewLog[day, default: 0] += 1
            guard let i = d.cards.firstIndex(where: { $0.id == id }) else { return }
            var c = d.cards[i]; let now = nowMs()
            switch r {
            case 0: c.interval = 0; c.reps = 0; c.ease = max(1.3, c.ease - 0.2); c.due = now + 10 * 60_000
            case 1:
                let n = max(1, Int(Double(max(c.interval, 1)) * 1.2)); c.interval = n; c.reps += 1; c.ease = max(1.3, c.ease - 0.15); c.due = now + n * DAY
            case 2:
                let n = c.reps == 0 ? 1 : c.reps == 1 ? 3 : Int(Double(c.interval) * c.ease); c.interval = n; c.reps += 1; c.due = now + n * DAY
            default:
                let n = c.reps == 0 ? 4 : c.reps == 1 ? 7 : Int(Double(c.interval) * c.ease * 1.3); c.interval = n; c.reps += 1; c.ease += 0.15; c.due = now + n * DAY
            }
            c.last = now; if r == 0 { c.lapses += 1 }
            d.cards[i] = c
        }
    }
    func recordAnswer(_ qid: String, ok: Bool) {
        mutate { d in if let i = d.questions.firstIndex(where: { $0.id == qid }) { if ok { d.questions[i].right += 1 } else { d.questions[i].wrong += 1 } } }
    }

    // MARK: topic revision schedule: 1, 3, 7, 14, 30, then 60 days
    private let revSteps = [1, 3, 7, 14, 30, 60]
    func nextRevisionDays(_ n: Node) -> Int { revSteps[min(n.revStep, revSteps.count - 1)] }
    func markRevised(_ id: String) { if let n = node(id) { let days = nextRevisionDays(n); edit(id, touch: false) { $0.revStep += 1; $0.revDue = nowMs() + days * DAY } } }
    func dueRevisions() -> [Node] { data.nodes.filter { !$0.deleted && $0.revDue > 0 && $0.revDue <= nowMs() }.sorted { $0.revDue < $1.revDue } }

    // MARK: focus timer
    @Published var timerMinutes = 25
    @Published var timerLeft = 25 * 60
    @Published var timerRunning = false
    @Published var timerSubject = ""
    private var timerEnd = Date()
    private var ticker: Timer?
    func setTimerMinutes(_ m: Int) { if !timerRunning { timerMinutes = m; timerLeft = m * 60 } }
    func timerToggle() {
        if timerRunning { ticker?.invalidate(); timerRunning = false; return }
        timerEnd = Date().addingTimeInterval(Double(timerLeft)); timerRunning = true
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    }
    private func tick() {
        timerLeft = max(0, Int(ceil(timerEnd.timeIntervalSinceNow)))
        if timerLeft <= 0 {
            ticker?.invalidate(); timerRunning = false
            data.sessions.append(Session(time: nowMs(), subject: timerSubject, minutes: timerMinutes))
            NSSound.beep(); timerLeft = timerMinutes * 60
        }
    }
    func timerReset() { ticker?.invalidate(); timerRunning = false; timerLeft = timerMinutes * 60 }

    // MARK: study statistics
    private func day(of ms: Int) -> Date { Calendar.current.startOfDay(for: Date(timeIntervalSince1970: Double(ms) / 1000)) }
    func minutes(on date: Date) -> Int { let d = Calendar.current.startOfDay(for: date); return data.sessions.filter { day(of: $0.time) == d }.reduce(0) { $0 + $1.minutes } }
    func weekMinutes() -> Int {
        let calendar = Calendar.current
        let today = Date()
        return (0..<7).reduce(0) { total, offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return total }
            return total + minutes(on: date)
        }
    }
    func streak() -> Int {
        let calendar = Calendar.current
        let days = Set(data.sessions.map { day(of: $0.time) })
        var date = calendar.startOfDay(for: Date())
        if !days.contains(date) {
            guard let previous = calendar.date(byAdding: .day, value: -1, to: date) else { return 0 }
            date = previous
        }
        var count = 0
        while days.contains(date) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: date) else { break }
            date = previous
        }
        return count
    }
}
