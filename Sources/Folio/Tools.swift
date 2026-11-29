import SwiftUI
import Charts

struct ResultBox<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 4) { content }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 12))
    }
}

func engField(_ label: String, _ text: Binding<String>) -> some View {
    TextField(label, text: text).textFieldStyle(.roundedBorder).frame(maxWidth: 320)
}

// MARK: Unit converter
struct ConverterView: View {
    @State private var cat = "Temperature"
    @State private var from = 0
    @State private var to = 1
    @State private var input = "100"
    var body: some View {
        let units = UNITS.first { $0.0 == cat }?.1 ?? []
        Form {
            Picker("Type", selection: $cat) { ForEach(UNITS.map { $0.0 }, id: \.self) { Text($0).tag($0) } }
                .onChange(of: cat) { _, _ in from = 0; to = 1 }
            TextField("Value", text: $input)
            Picker("From", selection: $from) { ForEach(Array(units.enumerated()), id: \.offset) { (idx: Int, u: (String, Double)) in Text(u.0).tag(idx) } }
            Picker("To", selection: $to) { ForEach(Array(units.enumerated()), id: \.offset) { (idx: Int, u: (String, Double)) in Text(u.0).tag(idx) } }
            if let v = Double(input), from < units.count, to < units.count {
                Text("\(fmtNum(convertUnit(cat, from: from, to: to, v))) \(units[to].0)").font(.system(size: 30, design: .serif)).foregroundStyle(Color.gold)
            }
        }.formStyle(.grouped).padding().navigationTitle("Converter")
    }
}

// MARK: Graph plotter
struct GraphView: View {
    @EnvironmentObject var store: Store
    @State private var expr = "sin(x)"
    @State private var range = 10.0
    var body: some View {
        let ok = (try? evalExpr(expr, x: 1)) != nil
        let pts: [(Double, Double)] = ok ? stride(from: -range, through: range, by: range / 200).compactMap { (x: Double) -> (Double, Double)? in
            guard let y = try? evalExpr(expr, x: x), y.isFinite, abs(y) < range * 6 else { return nil }
            return (x, y)
        } : []
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("y = f(x), for example 2x^2 - sqrt(abs(x))", text: $expr).textFieldStyle(.roundedBorder)
                Button("Save graph") { if ok, !store.data.graphs.contains(expr) { store.data.graphs.append(expr) } }
            }
            HStack {
                Text("x from −\(Int(range)) to \(Int(range))")
                Slider(value: $range, in: 1...200).frame(width: 220)
            }
            if !ok { Text("Can't read that expression").foregroundStyle(.red) }
            Chart {
                ForEach(Array(pts.enumerated()), id: \.offset) { _, p in LineMark(x: .value("x", p.0), y: .value("y", p.1)) }
                    .foregroundStyle(Color.gold)
            }
            .chartXScale(domain: -range...range).chartYScale(domain: -range...range).frame(minHeight: 340)
            if !store.data.graphs.isEmpty {
                SectionLabel("Saved graphs")
                ForEach(store.data.graphs, id: \.self) { g in
                    HStack {
                        Button { expr = g } label: { Text(g).font(.system(.body, design: .monospaced)) }.buttonStyle(.plain)
                        Spacer(); Button("Remove") { store.data.graphs.removeAll { $0 == g } }
                    }
                }
            }
        }.padding(20).navigationTitle("Graph")
    }
}

// MARK: Calculator
struct CalculatorView: View {
    @State private var expr = ""
    @State private var history: [(String, String)] = []
    @State private var ans = 0.0
    @State private var error = ""
    private func run() {
        let src = expr.trimmingCharacters(in: .whitespaces); if src.isEmpty { return }
        do {
            let v = try evalExpr(src.replacingOccurrences(of: "ans", with: "(\(ans))"))
            if v.isNaN || v.isInfinite { error = "Undefined result (division by zero?)"; return }
            ans = v; error = ""; history.insert((src, fmtNum(v)), at: 0); history = Array(history.prefix(30)); expr = ""
        } catch { self.error = "Can't read that expression" }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Expression, for example sin(30*deg) + 2^8", text: $expr).textFieldStyle(.roundedBorder).onSubmit(run)
            HStack { ForEach(["sin(", "cos(", "tan(", "asin(", "acos(", "atan(", "sqrt(", "ln(", "log(", "exp(", "abs(", "^", "pi", "e", "deg", "ans", "(", ")"], id: \.self) { t in
                Button(t) { expr += t }
            } }.buttonStyle(.bordered)
            HStack { Button("=") { run() }.buttonStyle(.borderedProminent); Button("Clear") { expr = ""; error = "" }; Button("Clear history") { history = [] } }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            Text("Angles are in radians. Multiply by deg to use degrees. ans is the last result.").font(.caption).foregroundStyle(.secondary)
            List(Array(history.enumerated()), id: \.offset) { _, h in
                VStack(alignment: .leading) { Text(h.0).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary); Text("= \(h.1)").font(.title2).foregroundStyle(Color.gold) }
                    .onTapGesture { expr += h.1 }
            }
        }.padding(20).navigationTitle("Calculator")
    }
}

// MARK: Electronics
struct ElectronicsView: View {
    @State private var tab = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $tab) { Text("Ohm's law").tag(0); Text("Series / parallel").tag(1); Text("RC / RL").tag(2); Text("dB").tag(3) }.pickerStyle(.segmented).frame(maxWidth: 520)
            Text("Type values with suffixes p n µ(u) m k M G, for example 4.7k, 100n, 20m.").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                switch tab { case 0: OhmView(); case 1: SeriesParallelView(); case 2: RcRlView(); default: DecibelView() }
            }
        }.padding(20).navigationTitle("Electronics")
    }
}

struct OhmView: View {
    @State private var v = ""; @State private var i = ""; @State private var r = ""; @State private var p = ""
    var body: some View {
        let V = parseEng(v), I = parseEng(i), R = parseEng(r), P = parseEng(p)
        var res: [Double]? = nil
        if let V, let I { res = [V, I, V / I, V * I] }
        else if let V, let R { res = [V, V / R, R, V * V / R] }
        else if let V, let P { res = [V, P / V, V * V / P, P] }
        else if let I, let R { res = [I * R, I, R, I * I * R] }
        else if let I, let P { res = [P / I, I, P / (I * I), P] }
        else if let R, let P { res = [sqrt(P * R), sqrt(P / R), R, P] }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Fill in any two values and the rest are worked out.")
            engField("Voltage V", $v); engField("Current I", $i); engField("Resistance R", $r); engField("Power P", $p)
            if let res {
                ResultBox {
                    Text("V = \(fmtEng(res[0], "V"))"); Text("I = \(fmtEng(res[1], "A"))"); Text("R = \(fmtEng(res[2], "Ω"))"); Text("P = \(fmtEng(res[3], "W"))")
                }.foregroundStyle(Color.gold)
            } else { Text("Waiting for two values…").foregroundStyle(.secondary) }
            Button("Clear") { v = ""; i = ""; r = ""; p = "" }
        }
    }
}

struct SeriesParallelView: View {
    @State private var cap = false
    @State private var input = "100, 220, 330"
    var body: some View {
        let vals = input.split(whereSeparator: { ", ;".contains($0) }).map { parseEng(String($0)) }
        let ok = !vals.isEmpty && vals.allSatisfy { ($0 ?? 0) > 0 }
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $cap) { Text("Resistors").tag(false); Text("Capacitors").tag(true) }.pickerStyle(.segmented).frame(width: 260)
            engField("Values separated by commas", $input)
            if ok {
                let v = vals.compactMap { $0 }
                let sum = v.reduce(0, +); let rec = 1 / v.reduce(0) { $0 + 1 / $1 }
                let unit = cap ? "F" : "Ω"
                ResultBox {
                    Text("In series: \(fmtEng(cap ? rec : sum, unit))"); Text("In parallel: \(fmtEng(cap ? sum : rec, unit))")
                }.foregroundStyle(Color.gold)
            } else { Text("Enter positive values, for example 100, 4.7k, 330.").foregroundStyle(.secondary) }
        }
    }
}

struct RcRlView: View {
    @State private var rl = false
    @State private var rS = ""; @State private var xS = ""; @State private var fS = ""
    var body: some View {
        let r = parseEng(rS), x = parseEng(xS), f = parseEng(fS)
        var lines: [String] = []
        if !rl {
            if let r, let x { lines = ["Cut-off: \(fmtEng(1 / (2 * .pi * r * x), "Hz"))", "Time constant τ = \(fmtEng(r * x, "s"))"] }
            else if let r, let f { lines = ["C = \(fmtEng(1 / (2 * .pi * r * f), "F"))"] }
            else if let x, let f { lines = ["R = \(fmtEng(1 / (2 * .pi * x * f), "Ω"))"] }
        } else {
            if let r, let x { lines = ["Cut-off: \(fmtEng(r / (2 * .pi * x), "Hz"))", "Time constant τ = \(fmtEng(x / r, "s"))"] }
            else if let r, let f { lines = ["L = \(fmtEng(r / (2 * .pi * f), "H"))"] }
            else if let x, let f { lines = ["R = \(fmtEng(2 * .pi * f * x, "Ω"))"] }
        }
        return VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $rl) { Text("RC filter").tag(false); Text("RL filter").tag(true) }.pickerStyle(.segmented).frame(width: 260)
            Text("Fill in any two values.")
            engField("Resistance R (Ω)", $rS); engField(rl ? "Inductance L (H)" : "Capacitance C (F)", $xS); engField("Cut-off frequency (Hz)", $fS)
            if lines.isEmpty { Text("Waiting for two values…").foregroundStyle(.secondary) }
            else { ResultBox { ForEach(lines, id: \.self) { Text($0) } }.foregroundStyle(Color.gold) }
        }
    }
}

struct DecibelView: View {
    @State private var power = false
    @State private var ratio = ""; @State private var db = ""; @State private var pw = ""; @State private var dbm = ""
    var body: some View {
        let k = power ? 10.0 : 20.0
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $power) { Text("Voltage ratio (20 log)").tag(false); Text("Power ratio (10 log)").tag(true) }.pickerStyle(.segmented).frame(width: 380)
            engField("Ratio (output / input)", Binding(get: { ratio }, set: { ratio = $0; db = "" }))
            engField("Decibels (dB)", Binding(get: { db }, set: { db = $0; ratio = "" }))
            if let rr = Double(ratio), rr > 0 { Text("= \(fmtNum(k * log10(rr))) dB").foregroundStyle(Color.gold) }
            if let dd = Double(db) { Text("= ratio of \(fmtNum(pow(10, dd / k)))").foregroundStyle(Color.gold) }
            SectionLabel("dBm (relative to 1 mW)")
            engField("Power, for example 5m for 5 mW", Binding(get: { pw }, set: { pw = $0; dbm = "" }))
            engField("Level (dBm)", Binding(get: { dbm }, set: { dbm = $0; pw = "" }))
            if let p = parseEng(pw), p > 0 { Text("= \(fmtNum(10 * log10(p / 1e-3))) dBm").foregroundStyle(Color.gold) }
            if let dm = Double(dbm) { Text("= \(fmtEng(1e-3 * pow(10, dm / 10), "W"))").foregroundStyle(Color.gold) }
        }
    }
}

// MARK: Formula library
struct FormulasView: View {
    @EnvironmentObject var store: Store
    @State private var name = ""
    @State private var src = ""
    @State private var query = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("Formula composer")
                TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                TextField("LaTeX source, for example \\frac{V}{R}", text: $src, axis: .vertical).textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced))
                HStack { ForEach(["\\frac{}{}", "\\sqrt{}", "^{}", "_{}", "\\int_{}^{}", "\\sum_{}^{}", "\\partial", "\\nabla", "\\vec{}", "\\omega", "\\epsilon_0", "\\mu_0", "\\pi", "\\theta"], id: \.self) { t in
                    Button(t) { src += t }.font(.caption)
                } }
                if !src.isEmpty { MathBlock(latex: src) }
                Button("Save to library") {
                    if !src.isEmpty { store.data.formulas.append(Formula(name: name.isEmpty ? "Formula" : name, latex: src)); name = ""; src = "" }
                }.buttonStyle(.borderedProminent)
                SectionLabel("Library")
                TextField("Search formulas", text: $query).textFieldStyle(.roundedBorder)
                ForEach(store.data.formulas.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.latex.localizedCaseInsensitiveContains(query) }) { f in
                    VStack(alignment: .leading) {
                        HStack { Text(f.name).fontWeight(.medium); Spacer(); Button("Delete", role: .destructive) { store.data.formulas.removeAll { $0.id == f.id } } }
                        MathBlock(latex: f.latex)
                    }.padding(10).background(Color.panel, in: RoundedRectangle(cornerRadius: 10))
                }
            }.padding(20)
        }.navigationTitle("Formulas")
    }
}
