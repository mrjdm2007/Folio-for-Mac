import SwiftUI
import AppKit

/// Export a page as Markdown or as a PDF.
@MainActor
enum PageExporter {
    nonisolated static func markdown(_ n: Node) -> String {
        var sb = "# \(n.title)\n\n"
        if !n.tags.isEmpty { sb += n.tags.map { "#\($0)" }.joined(separator: " ") + "\n\n" }
        for (i, b) in n.blocks.enumerated() {
            let pad = String(repeating: "  ", count: b.indent)
            var line: String
            switch b.type {
            case "h1": line = "## \(b.text)"
            case "h2": line = "### \(b.text)"
            case "bullet": line = "\(pad)- \(b.text)"
            case "number": line = "\(pad)\(numberOf(n.blocks, i)). \(b.text)"
            case "check": line = "\(pad)- [\(b.checked ? "x" : " ")] \(b.text)"
            case "quote": line = b.text.split(separator: "\n", omittingEmptySubsequences: false).map { "> \($0)" }.joined(separator: "\n")
            case "code": line = "```\n\(b.text)\n```"
            case "latex": line = "$$\n\(b.text)\n$$"
            case "table": line = b.text
            case "image": line = "![\(b.extra)](attachments/\(b.text))"
            case "file": line = "[\(b.extra)](attachments/\(b.text))"
            case "cloze": line = b.text.replacingOccurrences(of: "{{", with: "**").replacingOccurrences(of: "}}", with: "**")
            case "flash": line = "**Q:** \(b.text)\n\n**A:** \(b.extra)"
            case "quiz": line = "**Question:** \(b.text)\n\n" + b.extra.split(separator: "\n").map { "- " + $0.replacingOccurrences(of: "*", with: "") }.joined(separator: "\n")
            default: line = b.text
            }
            let tight = ["bullet", "number", "check"].contains(b.type) && i + 1 < n.blocks.count && n.blocks[i + 1].type == b.type
            sb += line + (tight ? "\n" : "\n\n")
        }
        return sb
    }

    static func exportMarkdownDialog(store: Store, id: String) {
        guard let n = store.node(id) else { return }
        let p = NSSavePanel(); p.nameFieldStringValue = (n.title.isEmpty ? "page" : n.title) + ".md"
        if p.runModal() == .OK, let u = p.url { try? markdown(n).write(to: u, atomically: true, encoding: .utf8) }
    }

    static func attributed(_ n: Node, store: Store) -> NSAttributedString {
        let out = NSMutableAttributedString()
        func add(_ s: String, size: CGFloat = 12, bold: Bool = false, italic: Bool = false, mono: Bool = false, indent: CGFloat = 0) {
            var font: NSFont = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular) : NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
            if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            let ps = NSMutableParagraphStyle(); ps.headIndent = indent; ps.firstLineHeadIndent = indent; ps.paragraphSpacing = 6
            out.append(NSAttributedString(string: s + "\n", attributes: [.font: font, .foregroundColor: NSColor.black, .paragraphStyle: ps]))
        }
        add(n.title, size: 24, bold: true)
        for (i, b) in n.blocks.enumerated() {
            let ind = CGFloat(b.indent) * 16
            switch b.type {
            case "h1": add(b.text, size: 20, bold: true)
            case "h2": add(b.text, size: 16, bold: true)
            case "bullet": add("• " + b.text, indent: 12 + ind)
            case "number": add("\(numberOf(n.blocks, i)). " + b.text, indent: 12 + ind)
            case "check": add((b.checked ? "[x] " : "[ ] ") + b.text, indent: 12 + ind)
            case "quote": add(b.text, italic: true, indent: 20)
            case "code": add(b.text, size: 10, mono: true, indent: 8)
            case "latex": add("$$ " + b.text + " $$", size: 11, mono: true, indent: 8)
            case "table": add(b.text.replacingOccurrences(of: "|", with: "  |  "), size: 11, mono: true, indent: 8)
            case "cloze": add(b.text.replacingOccurrences(of: "{{", with: "").replacingOccurrences(of: "}}", with: ""))
            case "flash": add("Q: \(b.text)\nA: \(b.extra)", bold: true)
            case "quiz": add("Q: \(b.text)\n" + b.extra.replacingOccurrences(of: "*", with: ""), bold: true)
            case "file": add("[Attachment] \(b.extra)", size: 11, italic: true)
            case "image":
                if let img = NSImage(contentsOf: store.attachmentURL(b.text)) {
                    let w = min(500, img.size.width); let h = w * img.size.height / max(1, img.size.width)
                    let att = NSTextAttachment(); att.image = img; att.bounds = CGRect(x: 0, y: 0, width: w, height: h)
                    out.append(NSAttributedString(attachment: att)); out.append(NSAttributedString(string: "\n"))
                    if !b.extra.isEmpty { add(b.extra, size: 10, italic: true) }
                }
            default: add(b.text)
            }
        }
        return out
    }

    static func exportPDFDialog(store: Store, id: String) {
        guard let n = store.node(id) else { return }
        let p = NSSavePanel(); p.nameFieldStringValue = (n.title.isEmpty ? "page" : n.title) + ".pdf"
        guard p.runModal() == .OK, let url = p.url else { return }
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 515, height: 10))
        tv.textContainer?.containerSize = NSSize(width: 515, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true; tv.isHorizontallyResizable = false
        tv.textStorage?.setAttributedString(attributed(n, store: store))
        tv.sizeToFit()
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 595, height: 842)
        info.topMargin = 40; info.bottomMargin = 40; info.leftMargin = 40; info.rightMargin = 40
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        let op = NSPrintOperation(view: tv, printInfo: info)
        op.showsPrintPanel = false; op.showsProgressPanel = false
        op.run()
    }
}
