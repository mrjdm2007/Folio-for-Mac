import SwiftUI
import Security
import CryptoKit

// Sync through Supabase, used only as a temporary mailbox (same protocol as the Android app).
// A change is uploaded as an event addressed to your other devices. They download it, save it, and only then delete it from
// Supabase. Attachments travel through a private storage bucket and are deleted once downloaded. Nothing stays on the server.

enum SyncError: LocalizedError {
    case msg(String)
    var errorDescription: String? { if case .msg(let m) = self { return m }; return nil }
}

enum SyncKeychain {
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.folio.app.sync", kSecAttrAccount as String: account]
    }
    static func save(_ value: String, _ account: String) {
        SecItemDelete(query(account) as CFDictionary)
        guard !value.isEmpty else { return }
        var q = query(account); q[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }
    static func load(_ account: String) -> String {
        var q = query(account); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }
}

@MainActor
final class SyncEngine: ObservableObject {
    @Published var status = "Not set up yet"
    @Published var busy = false
    @Published var lastSync: Date?
    @Published var paused = false
    @Published var url: String
    @Published var anon: String
    @Published var email: String

    private weak var store: Store?
    private var access = ""
    private var refresh = ""
    private var expiresAt = Date.distantPast
    private var userId = ""
    let deviceId: String
    private var hashes: [String: String] = [:]
    private var processed: Set<Int> = []
    private var filesSent: Set<String> = []
    private var allowMassDelete = false
    private var running = false
    private var debounce: Task<Void, Never>?
    private let stateURL: URL
    private let enc: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]; return e }()

    var configured: Bool { !url.isEmpty && !anon.isEmpty && !refresh.isEmpty }
    private var base: String { url.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }

    init(store: Store) {
        self.store = store
        let d = UserDefaults.standard
        url = d.string(forKey: "sync.url") ?? ""
        anon = d.string(forKey: "sync.anon") ?? ""
        email = d.string(forKey: "sync.email") ?? ""
        if let existing = d.string(forKey: "sync.device") { deviceId = existing } else { let n = uid(); d.set(n, forKey: "sync.device"); deviceId = n }
        userId = d.string(forKey: "sync.uid") ?? ""
        refresh = SyncKeychain.load("refresh")
        stateURL = store.dir.appendingPathComponent("sync_state.json")
        loadState()
        if !refresh.isEmpty { status = "Ready" }
    }

    // MARK: bookkeeping
    private func sha(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined() }
    private func js<T: Encodable>(_ x: T) -> String { String(data: (try? enc.encode(x)) ?? Data(), encoding: .utf8) ?? "{}" }
    private func jv(_ x: Any) -> String { String(data: (try? JSONSerialization.data(withJSONObject: ["v": x], options: [.sortedKeys])) ?? Data(), encoding: .utf8) ?? "{}" }

    private func loadState() {
        guard let raw = try? Data(contentsOf: stateURL), let o = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { return }
        hashes = (o["hashes"] as? [String: String]) ?? [:]
        processed = Set((o["processed"] as? [Int]) ?? [])
        filesSent = Set((o["filesSent"] as? [String]) ?? [])
    }
    private func saveState() {
        let o: [String: Any] = ["hashes": hashes, "processed": Array(processed), "filesSent": Array(filesSent)]
        if let d = try? JSONSerialization.data(withJSONObject: o) { try? d.write(to: stateURL, options: .atomic) }
    }

    /// Scroll position and revision history stay on each device, so they never trigger a send.
    private func syncForm(_ n: Node) -> Node { var y = n; y.history = []; y.readPos = 0; return y }
    private var keepDirty: Set<String> = []
    private var applying = false

    /// Every syncable item in the notebook, as key to JSON text.
    private func entities(_ d: Notebook) -> [String: String] {
        var m: [String: String] = [:]
        for x in d.nodes { m["node|\(x.id)"] = js(syncForm(x)) }
        for x in d.cards { m["card|\(x.id)"] = js(x) }
        for x in d.questions { m["question|\(x.id)"] = js(x) }
        for x in d.exams { m["exam|\(x.id)"] = js(x) }
        for x in d.formulas { m["formula|\(x.id)"] = js(x) }
        for x in d.todos { m["todo|\(x.id)"] = js(x) }
        for x in d.annotations { m["ann|\(x.id)"] = js(x) }
        for x in d.sessions { m["session|\(x.time)|\(x.subject)|\(x.minutes)"] = js(x) }
        for g in d.graphs { m["graph|\(g)"] = jv(g) }
        for (k, t) in d.texts { m["text|\(k)"] = jv(t) }
        for (k, n) in d.reviewLog { m["log|\(k)"] = jv(n) }
        let s: [String: Any] = ["dailyGoal": d.dailyGoal, "userName": d.userName, "nameAsked": d.nameAsked]
        m["settings|app"] = String(data: (try? JSONSerialization.data(withJSONObject: s, options: [.sortedKeys])) ?? Data(), encoding: .utf8) ?? "{}"
        return m
    }

    // MARK: HTTP
    private func call(_ method: String, _ path: String, body: Data? = nil, extra: [String: String] = [:], auth: Bool = true) async throws -> (Int, Data) {
        guard let u = URL(string: base + path) else { throw SyncError.msg("The project URL is not valid.") }
        var r = URLRequest(url: u); r.httpMethod = method; r.timeoutInterval = 60
        r.setValue(anon, forHTTPHeaderField: "apikey")
        if auth { r.setValue("Bearer " + (try await token()), forHTTPHeaderField: "Authorization") }
        for (k, v) in extra { r.setValue(v, forHTTPHeaderField: k) }
        if let body { r.httpBody = body; r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, resp) = try await URLSession.shared.data(for: r)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, data)
    }
    private func token() async throws -> String {
        if !access.isEmpty && Date() < expiresAt.addingTimeInterval(-60) { return access }
        let body = try JSONSerialization.data(withJSONObject: ["refresh_token": refresh])
        let (code, data) = try await call("POST", "/auth/v1/token?grant_type=refresh_token", body: body, auth: false)
        guard (200..<300).contains(code), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SyncError.msg("Your sync session expired. Sign in again in Sync.")
        }
        saveTokens(o)
        return access
    }
    private func saveTokens(_ o: [String: Any]) {
        access = o["access_token"] as? String ?? access
        refresh = o["refresh_token"] as? String ?? refresh
        expiresAt = Date().addingTimeInterval(Double(o["expires_in"] as? Int ?? 3600))
        SyncKeychain.save(refresh, "refresh")
        if let u = (o["user"] as? [String: Any])?["id"] as? String { userId = u; UserDefaults.standard.set(u, forKey: "sync.uid") }
    }
    private func failure(_ code: Int, _ data: Data) -> String {
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let msg = (o?["message"] as? String) ?? (o?["error_description"] as? String) ?? (o?["msg"] as? String) ?? ""
        return "HTTP \(code)" + (msg.isEmpty ? "" : ": \(msg)")
    }
    private func upload(_ path: String, file: URL) async throws -> Bool {
        guard let u = URL(string: base + "/storage/v1/object/buffer/" + path) else { return false }
        var r = URLRequest(url: u); r.httpMethod = "POST"
        r.setValue(anon, forHTTPHeaderField: "apikey"); r.setValue("Bearer " + (try await token()), forHTTPHeaderField: "Authorization")
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type"); r.setValue("true", forHTTPHeaderField: "x-upsert")
        let (_, resp) = try await URLSession.shared.upload(for: r, fromFile: file)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0) < 300
    }
    private func download(_ path: String, to dest: URL) async throws -> Int {
        guard let u = URL(string: base + "/storage/v1/object/authenticated/buffer/" + path) else { return 0 }
        var r = URLRequest(url: u)
        r.setValue(anon, forHTTPHeaderField: "apikey"); r.setValue("Bearer " + (try await token()), forHTTPHeaderField: "Authorization")
        let (tmp, resp) = try await URLSession.shared.download(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(code) { try? FileManager.default.removeItem(at: dest); try FileManager.default.moveItem(at: tmp, to: dest) }
        return code
    }

    // MARK: sign in
    /// Returns an error message, or nil on success.
    func signIn(url u: String, anon a: String, email e: String, password: String) async -> String? {
        url = u.trimmingCharacters(in: .whitespaces); anon = a.trimmingCharacters(in: .whitespaces); email = e.trimmingCharacters(in: .whitespaces)
        let d = UserDefaults.standard; d.set(url, forKey: "sync.url"); d.set(anon, forKey: "sync.anon"); d.set(email, forKey: "sync.email")
        do {
            let body = try JSONSerialization.data(withJSONObject: ["email": email, "password": password])
            let (code, data) = try await call("POST", "/auth/v1/token?grant_type=password", body: body, auth: false)
            guard (200..<300).contains(code), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "Sign-in failed (\(failure(code, data)))" }
            saveTokens(o)
            let reg = try JSONSerialization.data(withJSONObject: ["device_id": deviceId, "name": "Mac (\(Host.current().localizedName ?? "this Mac"))"])
            let (c2, r2) = try await call("POST", "/rest/v1/devices?on_conflict=user_id,device_id", body: reg, extra: ["Prefer": "resolution=merge-duplicates,return=minimal"])
            guard (200..<300).contains(c2) else { return "Signed in, but the database is not set up yet (\(failure(c2, r2))). Run the setup SQL first." }
            if let s = store { hashes = entities(s.data).mapValues { sha($0) } }       // current notes count as already in step
            processed = []; saveState()
            status = "Signed in"; return nil
        } catch { return "Could not connect: \(error.localizedDescription)" }
    }
    func signOut() { access = ""; refresh = ""; SyncKeychain.save("", "refresh"); status = "Signed out" }

    // MARK: scheduling
    func start() {
        Task { while true { try? await Task.sleep(nanoseconds: 30_000_000_000); if configured && !paused { await syncNow() } } }
    }
    func changed() {
        guard configured, !paused, !applying else { return }
        debounce?.cancel()
        // the sync runs in its own task, so a new edit can never cancel a sync that is already in progress
        debounce = Task { try? await Task.sleep(nanoseconds: 4_000_000_000); if !Task.isCancelled { Task { await syncNow() } } }
    }
    func syncNow(seed: Bool = false) async {
        guard configured, !running else { return }
        running = true; busy = true
        defer { running = false; busy = false }
        do {
            let got = try await pull()
            let sent = try await push(seed: seed)
            lastSync = Date()
            if !paused { status = (got == 0 && sent == 0) ? "Up to date" : "Synced · received \(got), sent \(sent)" }
        } catch let e as URLError {
            status = (e.code == .notConnectedToInternet || e.code == .networkConnectionLost) ? "Offline. Changes will be sent when you are back online." : "Network problem: \(e.localizedDescription)"
        } catch { status = "Sync problem: \(error.localizedDescription)" }
    }
    func sendEverything() async { await syncNow(seed: true) }
    func resumeAfterPause() { allowMassDelete = true; paused = false; Task { await syncNow() } }
    func clearBuffer() async -> String {
        do { let (c, d) = try await call("DELETE", "/rest/v1/sync_events?seq=gt.0"); return (200..<300).contains(c) ? "Buffer cleared" : "Could not clear it (\(failure(c, d)))" }
        catch { return "Could not clear it: \(error.localizedDescription)" }
    }

    // MARK: receive
    private func upsert<T: Identifiable>(_ arr: inout [T], _ x: T) where T.ID == String {
        if let i = arr.firstIndex(where: { $0.id == x.id }) { arr[i] = x } else { arr.append(x) }
    }
    private func applyPut(_ d: inout Notebook, _ kind: String, _ id: String, _ p: [String: Any]) {
        guard let raw = try? JSONSerialization.data(withJSONObject: p) else { return }
        let dec = JSONDecoder()
        switch kind {
        case "node":
            guard let inc0 = try? dec.decode(Node.self, from: raw) else { return }
            if let i = d.nodes.firstIndex(where: { $0.id == inc0.id }) {
                let local = d.nodes[i]
                var inc = inc0; inc.history = local.history; inc.readPos = local.readPos      // keep my own history and position
                let mine = js(syncForm(local))
                if mine == js(syncForm(inc)) { return }
                if hashes["node|\(inc.id)"] == sha(mine) {                           // I have no unsent edits: take theirs unless it is older
                    if inc.updated >= local.updated { d.nodes[i] = inc }
                } else if local.updated >= inc.updated {                             // both sides edited it: the newer stays, the older is kept as a copy
                    keepDirty.insert("node|\(inc.id)")                                // my version has still not been sent
                    var c = inc0; c.id = uid(); c.title += " (conflict copy)"; d.nodes.append(c)
                } else {
                    var c = local; c.id = uid(); c.title += " (conflict copy)"
                    d.nodes[i] = inc; d.nodes.append(c)
                }
            } else { d.nodes.append(inc0) }
        case "card": if let x = try? dec.decode(Flash.self, from: raw) { upsert(&d.cards, x) }
        case "question": if let x = try? dec.decode(Question.self, from: raw) { upsert(&d.questions, x) }
        case "exam": if let x = try? dec.decode(Exam.self, from: raw) { upsert(&d.exams, x) }
        case "formula": if let x = try? dec.decode(Formula.self, from: raw) { upsert(&d.formulas, x) }
        case "todo": if let x = try? dec.decode(Todo.self, from: raw) { upsert(&d.todos, x) }
        case "ann": if let x = try? dec.decode(Ann.self, from: raw) { upsert(&d.annotations, x) }
        case "session": if let x = try? dec.decode(Session.self, from: raw), !d.sessions.contains(x) { d.sessions.append(x) }
        case "graph": if let g = p["v"] as? String, !d.graphs.contains(g) { d.graphs.append(g) }
        case "text": if let t = p["v"] as? String { d.texts[id] = t }
        case "log": if let n = p["v"] as? Int { d.reviewLog[id] = max(n, d.reviewLog[id] ?? 0) }
        case "settings":
            if let n = p["dailyGoal"] as? Int { d.dailyGoal = n }
            if let s = p["userName"] as? String { d.userName = s }
            if let b = p["nameAsked"] as? Bool { d.nameAsked = b }
        default: break
        }
    }
    private func applyDelete(_ d: inout Notebook, _ kind: String, _ id: String) {
        switch kind {
        case "node": d.nodes.removeAll { $0.id == id }
        case "card": d.cards.removeAll { $0.id == id }
        case "question": d.questions.removeAll { $0.id == id }
        case "exam": d.exams.removeAll { $0.id == id }
        case "formula": d.formulas.removeAll { $0.id == id }
        case "todo": d.todos.removeAll { $0.id == id }
        case "ann": d.annotations.removeAll { $0.id == id }
        case "session": d.sessions.removeAll { "\($0.time)|\($0.subject)|\($0.minutes)" == id }
        case "graph": d.graphs.removeAll { $0 == id }
        case "text": d.texts.removeValue(forKey: id)
        case "log": d.reviewLog.removeValue(forKey: id)
        default: break
        }
    }

    private func pull() async throws -> Int {
        guard let store else { return 0 }
        var total = 0
        for _ in 0..<40 {
            let (code, data) = try await call("GET", "/rest/v1/sync_events?to_device=eq.\(deviceId)&order=seq.asc&limit=60&select=seq,kind,op,entity_id,payload,file_path")
            guard (200..<300).contains(code), let evs = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw SyncError.msg(failure(code, data)) }
            if evs.isEmpty { return total }
            for e in evs where (e["kind"] as? String) == "file" && (e["op"] as? String) == "put" {      // attachments first
                guard let seq = e["seq"] as? Int, !processed.contains(seq), let name = e["entity_id"] as? String, let path = e["file_path"] as? String else { continue }
                let c = try await download(path, to: store.attachmentURL(name.replacingOccurrences(of: "/", with: "_")))
                if (200..<300).contains(c) || c == 404 { _ = try? await call("DELETE", "/storage/v1/object/buffer/" + path) }
                else { throw SyncError.msg("Could not download a file (HTTP \(c))") }
            }
            var newest: [String: [String: Any]] = [:]          // only the newest change per item matters
            var order: [String] = []
            for e in evs {
                guard let seq = e["seq"] as? Int, !processed.contains(seq), let kind = e["kind"] as? String, kind != "file", let id = e["entity_id"] as? String else { continue }
                let key = "\(kind)|\(id)"
                if newest[key] == nil { order.append(key) }
                newest[key] = e
            }
            var touched: [String] = []
            applying = true
            store.mutate { d in
                for key in order {
                    guard let e = newest[key], let kind = e["kind"] as? String, let id = e["entity_id"] as? String else { continue }
                    if (e["op"] as? String) == "del" { applyDelete(&d, kind, id) }
                    else if let p = e["payload"] as? [String: Any] { applyPut(&d, kind, id, p) }
                    touched.append(key)
                }
                let ents = entities(d)
                for k in touched where !keepDirty.contains(k) { if let v = ents[k] { hashes[k] = sha(v) } else { hashes.removeValue(forKey: k) } }
                keepDirty.removeAll()
            }
            applying = false
            let seqs = evs.compactMap { $0["seq"] as? Int }
            processed.formUnion(seqs); saveState()
            store.flush()                                   // safely on disk before anything is removed from the server
            let (dc, dd) = try await call("DELETE", "/rest/v1/sync_events?seq=in.(\(seqs.map(String.init).joined(separator: ",")))")
            guard (200..<300).contains(dc) else { throw SyncError.msg(failure(dc, dd)) }
            processed.subtract(seqs); saveState()
            total += evs.count
        }
        return total
    }

    // MARK: send
    private func event(_ to: String, _ kind: String, _ op: String, _ id: String, _ payload: [String: Any]?, _ path: String?) -> [String: Any] {
        ["from_device": deviceId, "to_device": to, "kind": kind, "op": op, "entity_id": id, "payload": payload ?? NSNull(), "file_path": path ?? NSNull()]
    }

    private func push(seed: Bool) async throws -> Int {
        guard let store else { return 0 }
        let (tc, td) = try await call("GET", "/rest/v1/devices?select=device_id")
        guard (200..<300).contains(tc), let rows = try? JSONSerialization.jsonObject(with: td) as? [[String: Any]] else { throw SyncError.msg(failure(tc, td)) }
        let targets = rows.compactMap { $0["device_id"] as? String }.filter { $0 != deviceId }
        if targets.isEmpty { if !paused { status = "Signed in. Sign in on your other device to start syncing." }; return 0 }
        let snap = store.data
        let cur = entities(snap)
        let changed = cur.filter { seed || hashes[$0.key] != sha($0.value) }
        let removed = seed ? [] : hashes.keys.filter { cur[$0] == nil }
        if changed.isEmpty && removed.isEmpty { return 0 }
        if !allowMassDelete && removed.count > 20 && Double(removed.count) > Double(hashes.count) * 0.3 {
            paused = true
            status = "Paused: \(removed.count) items look deleted. If that is right, tap Resume. Otherwise restore them first."
            return 0
        }
        allowMassDelete = false
        var names = Set<String>()
        for node in snap.nodes {
            guard changed["node|\(node.id)"] != nil else { continue }
            for block in node.blocks where block.type == "image" || block.type == "file" {
                names.insert(block.text)
            }
        }
        var events: [[String: Any]] = []
        for name in names {
            if !seed && filesSent.contains(name) { continue }
            let f = store.attachmentURL(name); guard FileManager.default.fileExists(atPath: f.path) else { continue }
            var ok = true
            for t in targets {
                let path = "\(userId)/\(t)/\(name)"
                if try await upload(path, file: f) { events.append(event(t, "file", "put", name, nil, path)) } else { ok = false }
            }
            if ok { filesSent.insert(name) }
        }
        for (k, v) in changed {
            let payload = (try? JSONSerialization.jsonObject(with: Data(v.utf8))) as? [String: Any]
            let kind = String(k.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)[0])
            let id = String(k.dropFirst(kind.count + 1))
            for t in targets { events.append(event(t, kind, "put", id, payload, nil)) }
        }
        for k in removed {
            let kind = String(k.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)[0])
            let id = String(k.dropFirst(kind.count + 1))
            for t in targets { events.append(event(t, kind, "del", id, nil, nil)) }
        }
        var i = 0
        while i < events.count {
            let chunk = Array(events[i..<min(i + 40, events.count)]); i += 40
            let body = try JSONSerialization.data(withJSONObject: chunk)
            let (c, d) = try await call("POST", "/rest/v1/sync_events", body: body, extra: ["Prefer": "return=minimal"])
            guard (200..<300).contains(c) else { throw SyncError.msg(failure(c, d)) }
        }
        for (k, v) in changed { hashes[k] = sha(v) }
        for k in removed { hashes.removeValue(forKey: k) }
        saveState()
        return changed.count + removed.count
    }
}

// MARK: the screen
struct SyncView: View {
    @EnvironmentObject var store: Store
    var body: some View { SyncPanel(sync: store.sync) }
}

struct SyncPanel: View {
    @ObservedObject var sync: SyncEngine
    @State private var url = ""
    @State private var anon = ""
    @State private var email = ""
    @State private var password = ""
    @State private var msg = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Sync keeps your Mac and phone in step. Supabase is only a mailbox: a change is uploaded, your other device downloads it, and it is then deleted from Supabase. Nothing stays there.")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(sync.status).foregroundStyle(Color.gold)
                    if let t = sync.lastSync { Text("Last sync: \(t.formatted(date: .abbreviated, time: .standard))").font(.caption).foregroundStyle(.secondary) }
                    if sync.busy { ProgressView().controlSize(.small) }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading).glassCard(12)
                if !sync.configured {
                    TextField("Supabase project URL", text: $url).textFieldStyle(.roundedBorder)
                    TextField("Supabase anon (public) key", text: $anon).textFieldStyle(.roundedBorder)
                    TextField("Email", text: $email).textFieldStyle(.roundedBorder)
                    SecureField("Password", text: $password).textFieldStyle(.roundedBorder)
                    Button("Sign in") {
                        Task { msg = "Signing in…"; msg = await sync.signIn(url: url, anon: anon, email: email, password: password) ?? "Signed in. Sync starts automatically."; password = "" }
                    }.buttonStyle(.folioProminent)
                } else {
                    Text("Signed in as \(sync.email)")
                    HStack {
                        Button("Sync now") { Task { await sync.syncNow() } }
                        Button("Send everything to my other device") { Task { msg = "Sending…"; await sync.sendEverything(); msg = "" } }
                        Button("Clear server buffer") { Task { msg = await sync.clearBuffer() } }
                        Button("Sign out") { sync.signOut() }
                    }
                    if sync.paused { Button("Resume sync") { sync.resumeAfterPause() }.buttonStyle(.folioProminent) }
                    Text("Setting up a second device? Sign in there, then use “Send everything to my other device” here once. Your Mac and phone are the only permanent copies, so keep making backups.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !msg.isEmpty { Text(msg).foregroundStyle(msg.hasPrefix("Sign-in failed") || msg.hasPrefix("Could not") ? Color.red : Color.gold) }
            }
            .padding(24).frame(maxWidth: 640, alignment: .leading)
        }
        .onAppear { url = sync.url; anon = sync.anon; email = sync.email }
        .navigationTitle("Sync")
    }
}
