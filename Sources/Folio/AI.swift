import SwiftUI
import Security

// Folio AI for the Mac: same idea as the Android app. It searches your notes, then Wikipedia, web results and links you paste,
// and answers inside the app. Works with Gemini, Groq, OpenRouter or any OpenAI-compatible provider.

struct AiCfg: Equatable {
    var provider = "Gemini"
    var model = ""
    var base = ""
    var web = true
}
struct NoteSrc: Identifiable { let id: String; let path: String; let text: String }
struct WebSrc: Identifiable { let id = UUID(); let title: String; let url: String; let text: String }
struct AiMsg: Identifiable {
    let id = UUID()
    let role: String
    let text: String
    var notes: [NoteSrc] = []
    var web: [WebSrc] = []
    var mode = ""
    var question = ""
}

enum AiError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
}

/// The API key is kept in the macOS Keychain, not in the notebook file or backups.
enum Keychain {
    static func save(_ key: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.folio.app.ai", kSecAttrAccount as String: "apikey"]
        SecItemDelete(q as CFDictionary)
        guard !key.isEmpty else { return }
        var add = q; add[kSecValueData as String] = Data(key.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
    static func load() -> String {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.folio.app.ai", kSecAttrAccount as String: "apikey",
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }
}

@MainActor
final class AIModel: ObservableObject {
    @Published var cfg = AiCfg()
    @Published var key = ""
    @Published var messages: [AiMsg] = []
    @Published var busy = false
    @Published var error = ""
    @Published var pinned: String?
    @Published var models: [String] = []
    @Published var status = ""

    init() {
        let d = UserDefaults.standard
        cfg = AiCfg(provider: d.string(forKey: "ai.provider") ?? "Gemini", model: d.string(forKey: "ai.model") ?? "", base: d.string(forKey: "ai.base") ?? "",
                    web: d.object(forKey: "ai.web") as? Bool ?? true)
        key = Keychain.load()
    }
    func save() {
        let d = UserDefaults.standard
        d.set(cfg.provider, forKey: "ai.provider"); d.set(cfg.model, forKey: "ai.model"); d.set(cfg.base, forKey: "ai.base"); d.set(cfg.web, forKey: "ai.web")
        Keychain.save(key)
    }
    func newChat() { messages = []; error = ""; busy = false }

    func fetchModels() async {
        status = "Fetching models…"
        do {
            let l = try await AiClient.models(cfg, key: key)
            models = l
            if cfg.model.isEmpty { cfg.model = l.first { $0.contains("flash") && !$0.contains("lite") && !$0.contains("image") && !$0.contains("tts") && !$0.contains("live") } ?? l.first ?? "" }
            status = "\(l.count) models found. Pick one."
        } catch { status = error.localizedDescription }
    }
    func test() async {
        status = "Testing…"
        do { let r = try await AiClient.chat(cfg, key: key, messages: [["role": "user", "content": "Reply with the single word OK."]]); status = "It works. The model replied: \(r.prefix(40))" }
        catch { status = error.localizedDescription }
    }

    func ask(_ question: String, mode: String, store: Store) {
        guard !question.isEmpty, !busy else { return }
        guard !key.isEmpty, !cfg.model.isEmpty else { error = "Open Setup, enter your API key and choose a model first."; return }
        error = ""; busy = true
        let history = messages.suffix(6).map { ["role": $0.role, "content": String($0.text.prefix(3000))] }
        messages.append(AiMsg(role: "user", text: question, mode: mode))
        let cfg = self.cfg, key = self.key, pinned = self.pinned
        let snapshot = store.data
        Task {
            do {
                let notes = retrieveNotes(snapshot, question: question, pinned: pinned)
                let web = cfg.web ? await gatherWeb(question) : []
                var ctx = ""
                if !notes.isEmpty { ctx += "NOTES FROM THE STUDENT'S NOTEBOOK:\n"; for (i, n) in notes.enumerated() { ctx += "[N\(i + 1)] \(n.path)\n\(n.text)\n\n" } }
                if !web.isEmpty { ctx += "WEB SOURCES:\n"; for (i, w) in web.enumerated() { ctx += "[W\(i + 1)] \(w.title) (\(w.url))\n\(w.text)\n\n" } }
                let system = "You are Folio AI, the study assistant built into the student's notes app, Folio. The student is an engineering student. "
                    + "Answer using the NOTES first, then the WEB sources, then your own knowledge. Cite sources inline like [N1] or [W2] when you use them, and never invent sources. "
                    + "If the notes do not cover something, say so briefly and then answer from general knowledge. Be accurate and say when you are unsure. "
                    + "Format as simple Markdown: short paragraphs, '- ' bullets, **bold** key terms. Write equations in plain text such as V = I*R, not LaTeX. "
                    + (AiModes.all.first { $0.0 == mode }?.1 ?? "")
                var msgs: [[String: String]] = [["role": "system", "content": system]]
                msgs += history
                msgs.append(["role": "user", "content": ctx + "QUESTION: " + question])
                let reply = try await AiClient.chat(cfg, key: key, messages: msgs)
                messages.append(AiMsg(role: "assistant", text: reply, notes: notes, web: web, mode: mode, question: question))
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

enum AiModes {
    static let all: [(String, String)] = [
        ("Explain", "Explain clearly and simply, building up from the basics, with one short worked example where it helps."),
        ("Summarise", "Summarise the relevant material as concise bullet points a student can revise from."),
        ("Quiz me", "Write 5 multiple-choice questions on the topic in EXACTLY this format: a question line, then 4 option lines (put * at the start of the correct option), then a line starting with 'Why:' explaining the answer. Separate questions with a blank line. No numbering and no other text."),
        ("Flashcards", "Write 8 flashcards, one per line, in EXACTLY this format: question | answer. No numbering and no other text."),
        ("Exam answer", "Write a well structured exam-style answer with short headings, key formulas, and a brief conclusion.")
    ]
}

enum AiClient {
    static func base(_ c: AiCfg) -> String {
        let b: String
        switch c.provider {
        case "Gemini": b = "https://generativelanguage.googleapis.com/v1beta/openai"
        case "Groq": b = "https://api.groq.com/openai/v1"
        case "OpenRouter": b = "https://openrouter.ai/api/v1"
        default: b = c.base
        }
        var s = b.trimmingCharacters(in: .whitespaces); while s.hasSuffix("/") { s.removeLast() }; return s
    }
    private static func request(_ url: String, method: String = "GET", key: String, body: Data? = nil, timeout: TimeInterval = 60) async throws -> Data {
        guard let u = URL(string: url) else { throw AiError.message("Enter the provider's base URL in Setup.") }
        var r = URLRequest(url: u); r.httpMethod = method; r.timeoutInterval = timeout
        r.setValue("Bearer \(key.trimmingCharacters(in: .whitespaces))", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = body
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if !(200..<300).contains(code) {
            var detail = ""
            if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let e = j["error"] as? [String: Any] { detail = e["message"] as? String ?? "" }
            let head: String
            switch code {
            case 401, 403: head = "The provider rejected your API key (HTTP \(code))."
            case 404: head = "Model or address not found. Use Fetch models and pick one."
            case 429: head = "Rate limit reached. Wait a minute, or switch model or provider."
            default: head = "The provider returned an error (HTTP \(code))."
            }
            throw AiError.message(detail.isEmpty ? head : "\(head) \(detail.prefix(200))")
        }
        return data
    }
    static func chat(_ c: AiCfg, key: String, messages: [[String: String]]) async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["model": c.model.trimmingCharacters(in: .whitespaces), "messages": messages] as [String: Any])
        let data = try await request(base(c) + "/chat/completions", method: "POST", key: key, body: body, timeout: 90)
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any], let ch = (j["choices"] as? [[String: Any]])?.first,
              let m = ch["message"] as? [String: Any], let text = (m["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { throw AiError.message("The model sent an empty answer. Try again or choose another model.") }
        return text
    }
    static func models(_ c: AiCfg, key: String) async throws -> [String] {
        let data = try await request(base(c) + "/models", key: key)
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var out: [String] = []
        for m in (j["data"] as? [[String: Any]]) ?? [] { if let id = m["id"] as? String { out.append(id) } }
        for m in (j["models"] as? [[String: Any]]) ?? [] { if let id = m["name"] as? String { out.append(id) } }
        let cleaned = out.map { $0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0 }.filter { !$0.isEmpty && !$0.lowercased().contains("embed") }
        return Array(Set(cleaned)).sorted()
    }
}

// MARK: notes retrieval and internet sources
let aiStop: Set<String> = ["the", "and", "for", "with", "what", "how", "why", "when", "where", "which", "who", "does", "did", "can", "could", "would", "should", "explain", "tell", "about",
    "give", "show", "make", "please", "this", "that", "these", "those", "from", "into", "than", "then", "are", "was", "were", "its", "you", "your", "using", "use", "notes", "note", "page", "summarise", "summarize", "quiz"]

func keywords(_ q: String) -> [String] {
    var seen = Set<String>()
    return q.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 3 && !aiStop.contains($0) && seen.insert($0).inserted }
}

func retrieveNotes(_ d: Notebook, question: String, pinned: String?, k: Int = 4) -> [NoteSrc] {
    let kw = keywords(question)
    func path(_ id: String) -> String {
        var out: [String] = []; var n = d.nodes.first { $0.id == id }
        while let x = n { out.insert(x.title, at: 0); n = x.parentId.flatMap { p in d.nodes.first { $0.id == p } } }
        return out.joined(separator: " › ")
    }
    func pdf(_ n: Node) -> String { n.blocks.filter { $0.type == "file" }.compactMap { d.texts[$0.text] }.joined(separator: "\n") }
    let scored: [(Node, Int)] = d.nodes.filter { n in !n.deleted && n.blocks.contains { !$0.text.isEmpty || $0.type == "file" } }.map { n in
        let title = n.title.lowercased(), tags = n.tags.joined(separator: " ").lowercased()
        let body = (n.blocks.map { $0.text + " " + $0.extra }.joined(separator: "\n") + " " + pdf(n)).lowercased()
        var sc = 0
        for w in kw {
            if title.contains(w) { sc += 5 }
            if tags.contains(w) { sc += 3 }
            sc += min(8, body.components(separatedBy: w).count - 1)
        }
        if n.id == pinned { sc += 1000 }
        return (n, sc)
    }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
    return scored.prefix(k).map { (n, _) in
        let limit = n.id == pinned ? 4500 : 2200
        let extra = String(pdf(n).prefix(1500))
        return NoteSrc(id: n.id, path: path(n.id), text: String(PageExporter.markdown(n).prefix(limit)) + (extra.isEmpty ? "" : "\n\n[Text from an attached PDF]\n\(extra)"))
    }
}

private func plainText(_ html: String) -> String {
    guard let d = html.data(using: .utf8), let a = try? NSAttributedString(data: d, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
    else { return html }
    return a.string
}

private func fetchString(_ url: String, maxBytes: Int = 400_000) async -> String? {
    guard let u = URL(string: url) else { return nil }
    var r = URLRequest(url: u); r.timeoutInterval = 20
    r.setValue("Mozilla/5.0 (Macintosh) FolioApp/0.9", forHTTPHeaderField: "User-Agent")
    guard let (data, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
    return String(decoding: data.prefix(maxBytes), as: UTF8.self)
}

func wikipedia(_ query: String) async -> [WebSrc] {
    let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
    guard let body = await fetchString("https://en.wikipedia.org/w/api.php?action=query&list=search&srlimit=3&format=json&srsearch=\(q)"),
          let j = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any], let hits = ((j["query"] as? [String: Any])?["search"] as? [[String: Any]]) else { return [] }
    var out: [WebSrc] = []
    for h in hits {
        guard let title = h["title"] as? String, let enc = title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let b2 = await fetchString("https://en.wikipedia.org/w/api.php?action=query&prop=extracts&exintro=1&explaintext=1&redirects=1&format=json&titles=\(enc)"),
              let j2 = try? JSONSerialization.jsonObject(with: Data(b2.utf8)) as? [String: Any],
              let pages = (j2["query"] as? [String: Any])?["pages"] as? [String: Any], let page = pages.values.first as? [String: Any],
              let text = (page["extract"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
        out.append(WebSrc(title: "\(title) (Wikipedia)", url: "https://en.wikipedia.org/wiki/" + title.replacingOccurrences(of: " ", with: "_"), text: String(text.prefix(1500))))
    }
    return out
}

/// General web results from DuckDuckGo's plain page. Best effort: it can be blocked or change layout.
func duckSearch(_ query: String) async -> [WebSrc] {
    let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
    guard let html = await fetchString("https://html.duckduckgo.com/html/?q=\(q)", maxBytes: 300_000),
          let rx = try? NSRegularExpression(pattern: "class=\"result__a\"[^>]*href=\"([^\"]+)\"[^>]*>(.*?)</a>.*?class=\"result__snippet\"[^>]*>(.*?)</a>", options: .dotMatchesLineSeparators) else { return [] }
    let ns = html as NSString
    return rx.matches(in: html, range: NSRange(location: 0, length: ns.length)).prefix(4).compactMap { m in
        var url = ns.substring(with: m.range(at: 1))
        if let r = url.range(of: "uddg=") { url = String(url[r.upperBound...]).components(separatedBy: "&")[0].removingPercentEncoding ?? url }
        if url.hasPrefix("//") { url = "https:" + url }
        let text = plainText(ns.substring(with: m.range(at: 3))).trimmingCharacters(in: .whitespacesAndNewlines)
        guard url.hasPrefix("http"), !text.isEmpty else { return nil }
        return WebSrc(title: plainText(ns.substring(with: m.range(at: 2))).trimmingCharacters(in: .whitespacesAndNewlines), url: url, text: text)
    }
}

func fetchPage(_ url: String) async -> WebSrc? {
    guard url.hasPrefix("http"), let html = await fetchString(url) else { return nil }
    var body = html
    for tag in ["script", "style", "noscript", "svg", "nav", "footer", "header"] {
        body = body.replacingOccurrences(of: "<\(tag)[^>]*>[\\s\\S]*?</\(tag)>", with: " ", options: [.regularExpression, .caseInsensitive])
    }
    let title = html.range(of: "<title[^>]*>[\\s\\S]*?</title>", options: [.regularExpression, .caseInsensitive]).map { plainText(String(html[$0])).trimmingCharacters(in: .whitespacesAndNewlines) } ?? url
    let text = plainText(body).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    return WebSrc(title: String(title.prefix(120)), url: url, text: String(text.prefix(5000)))
}

func gatherWeb(_ q: String) async -> [WebSrc] {
    var out: [WebSrc] = []
    for word in q.split(separator: " ") where word.hasPrefix("http") {
        if out.count >= 2 { break }
        if let p = await fetchPage(String(word).trimmingCharacters(in: CharacterSet(charactersIn: ".,;)"))) { out.append(p) }
    }
    let kw = keywords(q).prefix(8).joined(separator: " ")
    if !kw.isEmpty { out += (await wikipedia(kw)).prefix(2); out += (await duckSearch(kw)).prefix(3) }
    var seen = Set<String>()
    return Array(out.filter { seen.insert($0.url).inserted }.prefix(6))
}

// MARK: the screen
struct AIView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var ai: AIModel
    @Binding var sel: Dest?
    @State private var mode = "Explain"
    @State private var input = ""
    @State private var showSetup = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Mode", selection: $mode) { ForEach(AiModes.all, id: \.0) { Text($0.0).tag($0.0) } }.pickerStyle(.segmented).frame(maxWidth: 560)
                Spacer()
                if let id = ai.pinned, let n = store.node(id) { Button("Asking about: \(n.title)  ✕") { ai.pinned = nil } }
                Button("Setup") { showSetup.toggle() }
                Button("New chat") { ai.newChat() }
            }.padding(10)
            if showSetup || ai.key.isEmpty || ai.cfg.model.isEmpty { setup }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if ai.messages.isEmpty {
                            Text("Ask anything. I look through your notes first, then the internet, and answer here.\n\nTry: “Explain Newton's law of cooling using my notes”, or “Quiz me on skin depth”.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(ai.messages) { m in bubble(m).id(m.id) }
                        if ai.busy { Text("Reading your notes and the web…").foregroundStyle(Color.gold) }
                        if !ai.error.isEmpty { Text(ai.error).foregroundStyle(.red) }
                    }.padding(16).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity)
                }
                .onChange(of: ai.messages.count) { _, _ in if let last = ai.messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } } }
            }
            HStack(alignment: .bottom) {
                TextField("Ask about your notes or any topic…", text: $input, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...5).onSubmit(send)
                Button { send() } label: { Image(systemName: "paperplane.fill") }.buttonStyle(.borderedProminent).disabled(ai.busy)
            }.padding(12)
        }
        .navigationTitle("Folio AI")
    }

    private func send() { let q = input.trimmingCharacters(in: .whitespacesAndNewlines); if !q.isEmpty { ai.ask(q, mode: mode, store: store); input = "" } }

    @ViewBuilder private func bubble(_ m: AiMsg) -> some View {
        if m.role == "user" {
            HStack { Spacer(); Text(m.text).padding(10).background(Color.gold.opacity(0.18), in: RoundedRectangle(cornerRadius: 14)).frame(maxWidth: 560, alignment: .trailing) }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(md(m.text)).textSelection(.enabled).lineSpacing(4)
                if !m.notes.isEmpty {
                    SectionLabel("From your notes")
                    ForEach(Array(m.notes.enumerated()), id: \.offset) { i, n in Button { sel = .page(n.id) } label: { Text("N\(i + 1) · \(n.path)") }.buttonStyle(.link) }
                }
                if !m.web.isEmpty {
                    SectionLabel("From the internet")
                    ForEach(Array(m.web.enumerated()), id: \.offset) { i, w in Text("W\(i + 1) · \(w.title)\n\(w.url)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                }
                HStack {
                    if m.mode == "Flashcards" { let c = parseCards(m.text); if !c.isEmpty { Button("Save \(c.count) flashcards") { c.forEach { store.addCard("Folio AI", $0.0, $0.1) } } } }
                    if m.mode == "Quiz me" {
                        let qs = parseQuestions(m.text, subject: String(m.question.prefix(40)))
                        if !qs.isEmpty { Button("Save \(qs.count) questions") { store.data.questions.append(contentsOf: qs.filter { q in !store.data.questions.contains { $0.text == q.text } }) } }
                    }
                    Button("Save as note") { saveAnswer(m) }
                }.buttonStyle(.bordered)
            }
            .padding(12).background(Color.panel, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private func saveAnswer(_ m: AiMsg) {
        let course = store.data.nodes.first { $0.kind == "course" && $0.title == "Folio AI" && !$0.deleted }?.id ?? store.add(parent: nil, kind: "course", title: "Folio AI")
        let chapter = store.data.nodes.first { $0.kind == "chapter" && $0.parentId == course && !$0.deleted }?.id ?? store.add(parent: course, kind: "chapter", title: "Saved answers")
        let id = store.add(parent: chapter, kind: "topic", title: String((m.question.isEmpty ? "AI answer" : m.question).prefix(60)))
        var blocks: [Block] = m.text.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { s in
            if s.hasPrefix("#") { return Block(type: "h2", text: s.trimmingCharacters(in: CharacterSet(charactersIn: "# "))) }
            if s.hasPrefix("- ") || s.hasPrefix("* ") { return Block(type: "bullet", text: String(s.dropFirst(2))) }
            return Block(text: s)
        }
        let sources = (m.notes.map { "Note: " + $0.path } + m.web.map { "Web: \($0.title) \($0.url)" }).joined(separator: "\n")
        if !sources.isEmpty { blocks += [Block(type: "h2", text: "Sources"), Block(text: sources)] }
        store.edit(id) { $0.blocks = blocks }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Provider", selection: $ai.cfg.provider) { ForEach(["Gemini", "Groq", "OpenRouter", "Custom"], id: \.self) { Text($0).tag($0) } }.pickerStyle(.segmented).frame(maxWidth: 420)
            if ai.cfg.provider == "Custom" { TextField("Base URL, for example https://host/v1", text: $ai.cfg.base).textFieldStyle(.roundedBorder) }
            SecureField("API key", text: $ai.key).textFieldStyle(.roundedBorder)
            TextField("Model", text: $ai.cfg.model).textFieldStyle(.roundedBorder)
            HStack {
                Button("Fetch models") { Task { await ai.fetchModels() } }
                Button("Test") { Task { await ai.test() } }
                if !ai.models.isEmpty { Menu("Choose model") { ForEach(ai.models.prefix(60), id: \.self) { m in Button(m) { ai.cfg.model = m } } } }
                Toggle("Use the internet", isOn: $ai.cfg.web)
                Button("Save") { ai.save(); showSetup = false }.buttonStyle(.borderedProminent)
            }
            if !ai.status.isEmpty { Text(ai.status).font(.caption).foregroundStyle(Color.gold) }
            Text("Your key is stored in the macOS Keychain and is not part of backups. Your question and the note excerpts it uses are sent to the provider you choose.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(12).background(Color.panel, in: RoundedRectangle(cornerRadius: 12)).padding(.horizontal, 12)
    }
}
