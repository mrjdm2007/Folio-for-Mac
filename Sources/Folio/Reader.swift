import SwiftUI
import WebKit

func md(_ s: String) -> AttributedString {
    (try? AttributedString(markdown: s, options: .init(allowsExtendedAttributes: false, interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
}

/// Text with {{hidden}} parts shown as […] or revealed.
func clozeText(_ s: String, show: Bool) -> Text {
    guard let rx = try? NSRegularExpression(pattern: "\\{\\{(.+?)\\}\\}") else { return Text(s) }
    let ns = s as NSString; var out = Text(""); var last = 0
    for m in rx.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
        out = out + Text(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
        let hidden = ns.substring(with: m.range(at: 1))
        out = out + (show ? Text(hidden).bold().foregroundColor(Color.gold) : Text("  […]  ").foregroundColor(Color.gold.opacity(0.6)))
        last = m.range.location + m.range.length
    }
    return out + Text(ns.substring(from: last))
}

struct ReaderView: View {
    @EnvironmentObject var store: Store
    let id: String
    @Binding var sel: Dest?
    @AppStorage("readerSize") private var size = 19.0
    @AppStorage("readerWidth") private var width = 700.0
    @AppStorage("readerTheme") private var theme = 0
    @State private var showSettings = false
    @State private var revealed: Set<String> = []

    private var bg: Color { theme == 1 ? Color(red: 0.91, green: 0.87, blue: 0.76) : theme == 2 ? Color(red: 0.09, green: 0.10, blue: 0.11) : Color(red: 0.96, green: 0.95, blue: 0.91) }
    private var fg: Color { theme == 1 ? Color(red: 0.23, green: 0.18, blue: 0.11) : theme == 2 ? Color(red: 0.90, green: 0.88, blue: 0.84) : Color(red: 0.17, green: 0.16, blue: 0.16) }
    private var fgHex: String { theme == 1 ? "#3A2E1C" : theme == 2 ? "#E6E1D6" : "#2B2A28" }

    var body: some View {
        if let n = store.node(id) {
            let words = n.blocks.reduce(0) { $0 + $1.text.split(separator: " ").count }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(store.path(id).components(separatedBy: " › ").dropLast().joined(separator: " › ")).font(.caption).foregroundStyle(Color.gold)
                    Text(n.title).font(.system(size: size * 1.9, weight: .bold, design: .serif)).foregroundStyle(fg)
                    Text("\(max(1, words / 200)) min read").font(.caption).foregroundStyle(fg.opacity(0.6))
                    ForEach(Array(n.blocks.enumerated()), id: \.element.id) { i, b in render(b, i, n.blocks).padding(.leading, CGFloat(b.indent) * 22) }
                }
                .padding(.horizontal, 36).padding(.vertical, 30)
                .frame(maxWidth: width, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(bg)
            .overlay(alignment: .topTrailing) {
                Button { showSettings.toggle() } label: { Image(systemName: "textformat.size") }
                    .padding(12).buttonStyle(.borderless)
                    .popover(isPresented: $showSettings) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Font size"); Slider(value: $size, in: 14...30)
                            Text("Reading width"); Slider(value: $width, in: 400...1000)
                            Picker("Paper", selection: $theme) { Text("Paper").tag(0); Text("Sepia").tag(1); Text("Night").tag(2) }.pickerStyle(.segmented)
                        }.padding(16).frame(width: 260)
                    }
            }
        }
    }

    private var serif: Font { .system(size: size, design: .serif) }

    @ViewBuilder private func render(_ b: Block, _ i: Int, _ all: [Block]) -> some View {
        switch b.type {
        case "h1": Text(b.text).font(.system(size: size * 1.6, weight: .bold, design: .serif)).foregroundStyle(fg)
        case "h2": Text(b.text).font(.system(size: size * 1.3, weight: .semibold, design: .serif)).foregroundStyle(fg)
        case "bullet": Text(md("•  " + b.text)).font(serif).foregroundStyle(fg)
        case "number": Text(md("\(numberOf(all, i)).  " + b.text)).font(serif).foregroundStyle(fg)
        case "check": Text(md((b.checked ? "☑  " : "☐  ") + b.text)).font(serif).foregroundStyle(fg)
        case "quote":
            HStack { Rectangle().fill(Color.gold).frame(width: 3); Text(md(b.text)).font(serif.italic()).foregroundStyle(fg) }
        case "code":
            Text(b.text).font(.system(size: size * 0.85, design: .monospaced)).foregroundStyle(fg).padding(10)
                .frame(maxWidth: .infinity, alignment: .leading).background(fg.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        case "latex": MathBlock(latex: b.text, dark: theme == 2, fgHex: fgHex)
        case "table": TablePreview(text: b.text, fg: fg)
        case "image":
            VStack(alignment: .leading) {
                if let img = NSImage(contentsOf: store.attachmentURL(b.text)) { Image(nsImage: img).resizable().scaledToFit() }
                if !b.extra.isEmpty { Text(b.extra).font(.caption).italic().foregroundStyle(fg.opacity(0.7)) }
            }
        case "file": Button { sel = .file(b.text, b.extra) } label: { Label("\(b.extra) — open", systemImage: "paperclip") }.buttonStyle(.link)
        case "cloze":
            clozeText(b.text, show: revealed.contains(b.id)).font(serif).foregroundStyle(fg)
                .padding(8).background(fg.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                .onTapGesture { if revealed.contains(b.id) { revealed.remove(b.id) } else { revealed.insert(b.id) } }
        case "quiz": QuizReaderView(b: b, fg: fg, size: size)
        case "flash": Text("Q: \(b.text)\nA: \(b.extra)").font(serif).fontWeight(.medium).foregroundStyle(fg)
        default: Text(md(b.text)).font(serif).lineSpacing(size * 0.45).foregroundStyle(fg)
        }
    }
}

struct QuizReaderView: View {
    let b: Block; let fg: Color; let size: Double
    @State private var show = false
    var body: some View {
        let lines = b.extra.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let ok = max(0, lines.firstIndex { $0.hasPrefix("*") } ?? 0)
        VStack(alignment: .leading, spacing: 4) {
            Text(b.text).font(.system(size: size, weight: .semibold, design: .serif))
            ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                let t = l.hasPrefix("*") ? String(l.dropFirst()).trimmingCharacters(in: .whitespaces) : l
                let letter = String(UnicodeScalar(UInt8(65 + min(i, 25))))
                Text("\(letter).  \(t)" + (show && i == ok ? "   ✓" : ""))
                    .font(.system(size: size, design: .serif)).foregroundStyle(show && i == ok ? Color.gold : fg)
            }
            Text(show ? "Click to hide the answer" : "Click to reveal the answer").font(.caption).foregroundStyle(fg.opacity(0.5))
        }
        .foregroundStyle(fg).padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(fg.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .onTapGesture { show.toggle() }
    }
}

// MARK: LaTeX rendering with KaTeX in a web view (needs internet the first time; shows the source if offline)
struct MathBlock: View {
    let latex: String
    var dark = true
    var fgHex: String? = nil
    @State private var h: CGFloat = 50
    var body: some View {
        MathWeb(latex: latex, color: fgHex ?? (dark ? "#ECE6D8" : "#2B2A28"), height: $h).frame(height: h)
    }
}

struct MathWeb: NSViewRepresentable {
    let latex: String
    let color: String
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(context.coordinator, name: "h")
        let v = WKWebView(frame: .zero, configuration: cfg)
        v.setValue(false, forKey: "drawsBackground")
        return v
    }
    func updateNSView(_ v: WKWebView, context: Context) {
        context.coordinator.parent = self
        let html = MathWeb.page(latex, color)
        if context.coordinator.last != html {
            context.coordinator.last = html
            v.loadHTMLString(html, baseURL: URL(string: "https://folio.local/"))
        }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var parent: MathWeb
        var last = ""
        init(_ p: MathWeb) { parent = p }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            let v = (m.body as? Double) ?? (m.body as? Int).map(Double.init) ?? 50
            DispatchQueue.main.async { self.parent.height = CGFloat(v) + 12 }
        }
    }

    static func page(_ latex: String, _ color: String) -> String {
        let quoted = (try? String(data: JSONEncoder().encode(latex), encoding: .utf8)) ?? "\"\""
        return """
        <html><head><meta name='viewport' content='width=device-width,initial-scale=1'>
        <link rel='stylesheet' href='https://cdn.jsdelivr.net/npm/katex@0.16.9/dist/katex.min.css'>
        <script src='https://cdn.jsdelivr.net/npm/katex@0.16.9/dist/katex.min.js'></script></head>
        <body style='margin:0;color:\(color);background:transparent'>
        <div id='m' style='font-size:1.25em;padding:6px 0;overflow-x:auto'></div>
        <script>var s=\(quoted);var m=document.getElementById('m');
        try{katex.render(s,m,{displayMode:true,throwOnError:false})}catch(e){m.style.fontFamily='monospace';m.textContent=s}
        window.webkit.messageHandlers.h.postMessage(m.scrollHeight);</script></body></html>
        """
    }
}
