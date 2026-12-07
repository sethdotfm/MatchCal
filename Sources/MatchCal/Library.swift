import Foundation

/// What a monitor is calibrated to: white point, brightness and tone curve.
struct Target: Codable, Hashable, Identifiable {
    var name: String
    var x: Double
    var y: Double
    var nits: Double
    var curve: ToneCurve
    var note = ""
    var builtIn = false
    var id: String { name }

    init(name: String, x: Double, y: Double, nits: Double, curve: ToneCurve, note: String = "", builtIn: Bool = false) {
        self.name = name; self.x = x; self.y = y; self.nits = nits; self.curve = curve
        self.note = note; self.builtIn = builtIn
    }

    enum CodingKeys: String, CodingKey { case name, x, y, nits, white, curve, note }
    // "white" is the 0.1 key.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        nits = try c.decodeIfPresent(Double.self, forKey: .nits) ?? c.decode(Double.self, forKey: .white)
        curve = try c.decode(ToneCurve.self, forKey: .curve)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    }
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name); try c.encode(x, forKey: .x); try c.encode(y, forKey: .y)
        try c.encode(nits, forKey: .nits); try c.encode(curve, forKey: .curve); try c.encode(note, forKey: .note)
    }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && (0.2...0.5).contains(x) && (0.2...0.5).contains(y) && (10...1000).contains(nits)
    }

    var whiteName: String {
        if abs(x - 0.3127) < 0.0005 && abs(y - 0.3290) < 0.0005 { return "D65" }
        if abs(x - 0.3457) < 0.0005 && abs(y - 0.3585) < 0.0005 { return "D50" }
        return String(format: "x %.4f y %.4f", x, y)
    }
    var summary: String { "\(whiteName) · \(Int(nits.rounded())) nits · \(curve.short)" }

    static let d65 = (x: 0.3127, y: 0.3290)
    static let builtIns: [Target] = [
        Target(name: "Rec.709 broadcast", x: d65.x, y: d65.y, nits: 100, curve: .bt1886,
               note: "The HD broadcast standard. Sony BVM and PVM monitors use it.", builtIn: true),
        Target(name: "Rec.709 bright room", x: d65.x, y: d65.y, nits: 120, curve: .bt1886,
               note: "For rooms with the lights on.", builtIn: true),
        Target(name: "Gamma 2.4 grading", x: d65.x, y: d65.y, nits: 100, curve: .gamma24,
               note: "A pure 2.4 power curve. Some grading rooms use it.", builtIn: true),
        Target(name: "sRGB web", x: d65.x, y: d65.y, nits: 80, curve: .srgb,
               note: "The sRGB standard for web and graphics.", builtIn: true),
        Target(name: "sRGB office", x: d65.x, y: d65.y, nits: 120, curve: .srgb,
               note: "For office light.", builtIn: true),
        Target(name: "Mac desktop", x: d65.x, y: d65.y, nits: 120, curve: .gamma22,
               note: "Similar to a Mac screen. For general work.", builtIn: true),
        Target(name: "Print proofing", x: 0.3457, y: 0.3585, nits: 120, curve: .gamma22,
               note: "D50 white. Use it to compare the screen with prints in a D50 booth.", builtIn: true),
    ]
}

enum Grade: String, Codable {
    case pass = "Pass", usable = "Usable", fail = "Fail"
}

/// Common desktop display QC limits. ΔE is CIEDE2000; brightness is percent of target.
enum Tolerance {
    static let whiteDE = 2.0
    static let brightnessPass = 5.0
    static let brightnessUsable = 10.0
    /// While adjusting: a little high is fine, as the Mac can decrease brightness but not increase it.
    static let brightnessAdjust = -2.0...6.0
}

/// Written next to each profile as <name>.json so the library can say what it was made for.
struct ProfileInfo: Codable {
    var display: String
    var target: Target
    var mode: String
    var adjustOSD: Bool
    var ccmx: String?
    var created: Date
    var trim: [Double]?
}

struct ProfileRecord: Identifiable, Hashable {
    var url: URL
    var info: ProfileInfo?
    var modified: Date
    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
    static func == (a: Self, b: Self) -> Bool { a.url == b.url && a.modified == b.modified }
    func hash(into h: inout Hasher) { h.combine(url) }
}

struct HistoryEntry: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case quick = "Quick check", gray = "Grayscale check" }
    var id = UUID()
    var date: Date
    var display: String
    var kind: Kind
    var target: Target
    var profile: String?
    var reading: Reading?
    var gray: GrayCheck?
    var grade: Grade

    var whiteDE: Double? {
        if let g = gray { return g.whiteDE }
        return reading.map { ColorMath.whiteDE(x: $0.x, y: $0.y, tx: target.x, ty: target.y) }
    }
    var brightnessError: Double? { reading.map { ($0.white - target.nits) / target.nits * 100 } }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    static func grade(_ r: Reading, against t: Target) -> Grade {
        let de = ColorMath.whiteDE(x: r.x, y: r.y, tx: t.x, ty: t.y)
        let br = abs(r.white - t.nits) / t.nits * 100
        if de < Tolerance.whiteDE && br <= Tolerance.brightnessPass { return .pass }
        if de < Tolerance.whiteDE * 2 && br <= Tolerance.brightnessUsable { return .usable }
        return .fail
    }

    static let csvHeader = "date,display,check,target,target_x,target_y,target_nits,curve,profile,x,y,nits,black_nits,gamma,white_de2000,brightness_error_pct,gray_avg_de,gray_max_de,result"
    var csvRow: String {
        func f(_ v: Double?, _ fmt: String) -> String { v.map { String(format: fmt, $0) } ?? "" }
        // A leading = + - @ makes a spreadsheet run the cell as a formula.
        func q(_ s: String) -> String {
            let safe = s.first.map { "=+-@".contains($0) } == true ? "'" + s : s
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let d = ISO8601DateFormatter().string(from: date)
        return [d, q(display), kind.rawValue, q(target.name), f(target.x, "%.4f"), f(target.y, "%.4f"),
                f(target.nits, "%.1f"), q(target.curve.short), q(profile ?? ""),
                f(reading?.x, "%.4f"), f(reading?.y, "%.4f"), f(reading?.white, "%.2f"),
                f(reading?.black, "%.4f"), f(reading?.gamma, "%.2f"), f(whiteDE, "%.2f"),
                f(brightnessError, "%.1f"), f(gray?.avgDE, "%.2f"), f(gray?.maxDE, "%.2f"), grade.rawValue]
            .joined(separator: ",")
    }
}

enum ColorMath {
    /// Tint only: both whites at equal luminance, Lab relative to the target white.
    static func whiteDE(x: Double, y: Double, tx: Double, ty: Double) -> Double {
        guard y > 0, ty > 0 else { return 0 }
        let w = (X: tx / ty, Y: 1.0, Z: (1 - tx - ty) / ty)
        let m = (X: x / y, Y: 1.0, Z: (1 - x - y) / y)
        func f(_ t: Double) -> Double { t > 216.0 / 24389 ? cbrt(t) : (24389.0 / 27 * t + 16) / 116 }
        let fx = f(m.X / w.X), fy = f(m.Y / w.Y), fz = f(m.Z / w.Z)
        return de2000((100, 0, 0), (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz)))
    }

    static func de2000(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        let (L1, a1, b1) = a, (L2, a2, b2) = b
        let rad = Double.pi / 180
        let C1 = hypot(a1, b1), C2 = hypot(a2, b2), Cb = (C1 + C2) / 2
        let G = 0.5 * (1 - sqrt(pow(Cb, 7) / (pow(Cb, 7) + pow(25, 7))))
        let a1p = (1 + G) * a1, a2p = (1 + G) * a2
        let C1p = hypot(a1p, b1), C2p = hypot(a2p, b2)
        func h(_ b: Double, _ a: Double) -> Double {
            if a == 0 && b == 0 { return 0 }
            let v = atan2(b, a) / rad
            return v < 0 ? v + 360 : v
        }
        let h1 = h(b1, a1p), h2 = h(b2, a2p)
        let dL = L2 - L1, dC = C2p - C1p
        var dh = 0.0
        if C1p * C2p != 0 { dh = h2 - h1; if dh > 180 { dh -= 360 } else if dh < -180 { dh += 360 } }
        let dH = 2 * sqrt(C1p * C2p) * sin(dh / 2 * rad)
        let Lb = (L1 + L2) / 2, Cbp = (C1p + C2p) / 2
        var hb = h1 + h2
        if C1p * C2p != 0 {
            hb = abs(h1 - h2) > 180 ? (h1 + h2 < 360 ? (h1 + h2 + 360) / 2 : (h1 + h2 - 360) / 2) : (h1 + h2) / 2
        }
        let T = 1 - 0.17 * cos((hb - 30) * rad) + 0.24 * cos(2 * hb * rad)
            + 0.32 * cos((3 * hb + 6) * rad) - 0.20 * cos((4 * hb - 63) * rad)
        let dTheta = 30 * exp(-pow((hb - 275) / 25, 2))
        let Rc = 2 * sqrt(pow(Cbp, 7) / (pow(Cbp, 7) + pow(25, 7)))
        let Sl = 1 + 0.015 * pow(Lb - 50, 2) / sqrt(20 + pow(Lb - 50, 2))
        let Sc = 1 + 0.045 * Cbp, Sh = 1 + 0.015 * Cbp * T
        let Rt = -sin(2 * dTheta * rad) * Rc
        return sqrt(pow(dL / Sl, 2) + pow(dC / Sc, 2) + pow(dH / Sh, 2) + Rt * (dC / Sc) * (dH / Sh))
    }
}

enum Store {
    /// A file that does not decode moves aside, so the next save cannot erase it.
    static func load<T: Decodable>(_ name: String, as: T.Type) -> T? {
        let url = Env.supportDir.appendingPathComponent(name)
        guard let d = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        if let v = try? dec.decode(T.self, from: d) { return v }
        try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))"))
        return nil
    }
    static func save<T: Encodable>(_ v: T, _ name: String) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(v).write(to: Env.supportDir.appendingPathComponent(name), options: .atomic)
    }
}

/// What MatchCal remembers about each monitor, keyed by its display name.
struct DisplaySettings: Codable, Equatable {
    var mode: String?
    var target: String?
    var adjustOSD = true
    var ccmx: String?
}
