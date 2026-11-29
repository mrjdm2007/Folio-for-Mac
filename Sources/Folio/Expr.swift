import Foundation

// Expression evaluator for the calculator and graph plotter (same grammar as the Android app).
struct ExprParser {
    enum ParseError: Error { case bad(String) }
    private let s: [Character]
    private var i = 0
    private let x: Double

    init(_ src: String, x: Double) {
        self.s = Array(src.lowercased().filter { !$0.isWhitespace })
        self.x = x
    }
    private func peek() -> Character? { i < s.count ? s[i] : nil }

    mutating func parse() throws -> Double {
        let v = try expr()
        if i < s.count { throw ParseError.bad("unexpected \(s[i])") }
        return v
    }
    private mutating func expr() throws -> Double {
        var v = try term()
        while let c = peek(), c == "+" || c == "-" {
            i += 1; let t = try term(); v = (c == "+") ? v + t : v - t
        }
        return v
    }
    private mutating func term() throws -> Double {
        var v = try unary()
        while let c = peek() {
            if c == "*" || c == "/" { i += 1; let t = try unary(); v = (c == "*") ? v * t : v / t }
            else if c.isLetter || c == "(" { v *= try unary() }     // implicit multiplication: 2x, 3sin(x)
            else { break }
        }
        return v
    }
    private mutating func unary() throws -> Double {
        if peek() == "-" { i += 1; return -(try unary()) }
        if peek() == "+" { i += 1; return try unary() }
        return try power()
    }
    private mutating func power() throws -> Double {
        let b = try atom()
        if peek() == "^" { i += 1; return pow(b, try unary()) }
        return b
    }
    private mutating func atom() throws -> Double {
        guard let c = peek() else { throw ParseError.bad("unexpected end") }
        if c == "(" {
            i += 1; let v = try expr()
            guard peek() == ")" else { throw ParseError.bad("expected )") }
            i += 1; return v
        }
        if c.isNumber || c == "." {
            let st = i
            while let d = peek(), d.isNumber || d == "." { i += 1 }
            guard let v = Double(String(s[st..<i])) else { throw ParseError.bad("bad number") }
            return v
        }
        if c.isLetter {
            let st = i
            while let d = peek(), d.isLetter { i += 1 }
            let name = String(s[st..<i])
            if peek() == "(" {
                i += 1; let a = try expr()
                guard peek() == ")" else { throw ParseError.bad("expected )") }
                i += 1
                switch name {
                case "sin": return sin(a); case "cos": return cos(a); case "tan": return tan(a)
                case "asin": return asin(a); case "acos": return acos(a); case "atan": return atan(a)
                case "sinh": return sinh(a); case "cosh": return cosh(a); case "tanh": return tanh(a)
                case "sqrt": return sqrt(a); case "abs": return abs(a); case "ln": return log(a); case "log": return log10(a)
                case "exp": return exp(a); case "floor": return floor(a); case "ceil": return ceil(a)
                default: throw ParseError.bad("unknown function \(name)")
                }
            }
            switch name {
            case "x": return x
            case "pi": return Double.pi
            case "e": return M_E
            case "deg": return Double.pi / 180
            default: throw ParseError.bad("unknown name \(name)")
            }
        }
        throw ParseError.bad("unexpected \(c)")
    }
}

func evalExpr(_ src: String, x: Double = 0) throws -> Double {
    var p = ExprParser(src, x: x)
    return try p.parse()
}

func fmtNum(_ x: Double) -> String {
    if x == 0 || x.isNaN || x.isInfinite { return "\(x)" }
    return String(format: "%.8g", x)
}

/// 0.0047 and "F" become "4.7 mF".
func fmtEng(_ x: Double, _ unit: String) -> String {
    if x == 0 || x.isNaN || x.isInfinite { return "\(x) \(unit)" }
    let a = abs(x)
    var div = 1e-12; var p = "p"
    if a >= 1e9 { div = 1e9; p = "G" }
    else if a >= 1e6 { div = 1e6; p = "M" }
    else if a >= 1e3 { div = 1e3; p = "k" }
    else if a >= 1 { div = 1; p = "" }
    else if a >= 1e-3 { div = 1e-3; p = "m" }
    else if a >= 1e-6 { div = 1e-6; p = "µ" }
    else if a >= 1e-9 { div = 1e-9; p = "n" }
    return fmtNum(x / div) + " " + p + unit
}

/// "4.7k", "100n", "2.2u", "10M", "20mA" become numbers in base units.
func parseEng(_ raw: String) -> Double? {
    var s = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "Ω", with: "").replacingOccurrences(of: "Hz", with: "").replacingOccurrences(of: ",", with: ".")
    while let l = s.last, "VAFHWs ".contains(l) { s.removeLast() }
    var mult = 1.0
    if let l = s.last {
        switch l {
        case "p": mult = 1e-12; case "n": mult = 1e-9; case "u", "µ": mult = 1e-6; case "m": mult = 1e-3
        case "k", "K": mult = 1e3; case "M": mult = 1e6; case "G": mult = 1e9
        default: break
        }
        if mult != 1.0 { s.removeLast() }
    }
    return Double(s.trimmingCharacters(in: .whitespaces)).map { $0 * mult }
}

let UNITS: [(String, [(String, Double)])] = [
    ("Temperature", [("°C", 1), ("°F", 1), ("K", 1)]),
    ("Length", [("m", 1), ("km", 1000), ("cm", 0.01), ("mm", 0.001), ("mile", 1609.344), ("ft", 0.3048), ("in", 0.0254)]),
    ("Mass", [("kg", 1), ("g", 0.001), ("mg", 1e-6), ("lb", 0.45359237), ("oz", 0.0283495)]),
    ("Time", [("s", 1), ("min", 60), ("h", 3600), ("day", 86400)]),
    ("Energy", [("J", 1), ("kJ", 1000), ("cal", 4.184), ("kWh", 3.6e6), ("eV", 1.602176634e-19)]),
    ("Frequency", [("Hz", 1), ("kHz", 1e3), ("MHz", 1e6), ("GHz", 1e9)]),
    ("Pressure", [("Pa", 1), ("kPa", 1e3), ("bar", 1e5), ("atm", 101325)]),
    ("Speed", [("m/s", 1), ("km/h", 0.277778), ("mph", 0.44704)]),
    ("Voltage", [("V", 1), ("mV", 1e-3), ("µV", 1e-6), ("kV", 1e3)]),
    ("Current", [("A", 1), ("mA", 1e-3), ("µA", 1e-6), ("kA", 1e3)]),
    ("Resistance", [("Ω", 1), ("kΩ", 1e3), ("MΩ", 1e6), ("mΩ", 1e-3)]),
    ("Capacitance", [("F", 1), ("mF", 1e-3), ("µF", 1e-6), ("nF", 1e-9), ("pF", 1e-12)]),
    ("Inductance", [("H", 1), ("mH", 1e-3), ("µH", 1e-6), ("nH", 1e-9)]),
    ("Power", [("W", 1), ("mW", 1e-3), ("kW", 1e3), ("hp", 745.7)]),
    ("Angle", [("deg", 1), ("rad", 57.29577951308232), ("grad", 0.9)]),
    ("Data", [("B", 1), ("KB", 1e3), ("MB", 1e6), ("GB", 1e9), ("KiB", 1024), ("MiB", 1048576)])
]

func convertUnit(_ cat: String, from: Int, to: Int, _ v: Double) -> Double {
    guard let units = UNITS.first(where: { $0.0 == cat })?.1 else { return v }
    if cat == "Temperature" {
        let c = from == 0 ? v : from == 1 ? (v - 32) * 5 / 9 : v - 273.15
        return to == 0 ? c : to == 1 ? c * 9 / 5 + 32 : c + 273.15
    }
    return v * units[from].1 / units[to].1
}
