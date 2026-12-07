import Foundation

/// What dispcal is doing right now, read from its output so the UI can say what to do.
enum Phase: Equatable {
    case idle, darkCal, placeSensor, readFailed, menu, whiteAdjust, brightAdjust, blackAdjust, working, finished
}

struct GainHint: Equatable {
    enum Dir { case up, down, ok }
    let channel: String
    let dir: Dir
    let strongest: Bool   // dispcal doubles the symbol for the channel with the most effect
    var holdAtNeutral = false

    /// Monitor gains above neutral clip full white: the test patch stops changing while
    /// darker tones keep shifting. So turn "raise X" into "keep X at neutral, lower the others",
    /// which moves the white point the same way at the cost of a little brightness.
    static func lowerOnly(_ hints: [GainHint]) -> [GainHint] {
        guard hints.contains(where: { $0.dir == .up }) else { return hints }
        return hints.map { h in
            if h.dir == .up {
                var n = GainHint(channel: h.channel, dir: .ok, strongest: false)
                n.holdAtNeutral = true
                return n
            }
            return GainHint(channel: h.channel, dir: .down, strongest: h.strongest && h.dir == .down)
        }
    }
}

struct LiveWhite: Equatable {
    var targetBr: Double?, tx: Double?, ty: Double?
    var br: Double, x: Double, y: Double, de: Double
    var hints: [GainHint]
}

struct LiveBright: Equatable {
    var target: Double?
    var current: Double
    var dir: GainHint.Dir?
}

enum Coach {
    // Latest marker wins. Strings come from `strings dispcal`; keep in step with Argyll 3.5.
    private static let markers: [(String, Phase)] = [
        ("dark surface", .darkCal),
        ("Place instrument on test window", .placeSensor),
        ("Place instrument back on test window", .placeSensor),
        // Instrument read failed; dispcal holds the test patch up until it gets a key.
        ("any other key to retry", .readFailed),
        ("Press 1 .. 7", .menu),
        ("Adjust R,G & B gain", .whiteAdjust),
        ("Brightness to get target level", .brightAdjust),
        ("Brightness to desired level", .brightAdjust),
        ("Adjust R,G & B offsets", .blackAdjust),
        ("Adjust CRT brightness", .blackAdjust),
        ("Doing some initial measurements", .working),
        ("Doing check measurements", .working),
        ("Commencing display calibration", .working),
        ("Commencing display verification", .working),
        ("Creating initial calibration curves", .working),
    ]

    static func phase(in text: Substring) -> Phase? {
        var best: (String.Index, Phase)?
        for (m, p) in markers {
            if let r = text.range(of: m, options: .backwards), best == nil || r.lowerBound > best!.0 {
                best = (r.lowerBound, p)
            }
        }
        return best?.1
    }

    private static func dir(_ c: Substring) -> GainHint.Dir {
        c == "+" ? .up : c == "-" ? .down : .ok
    }

    /// "   Target Br %.2f, x %.4f , y %.4f " printed once when the white point step starts.
    static func whiteTarget(in text: Substring) -> (br: Double, x: Double, y: Double)? {
        guard let t = text.matches(of: /Target Br? ([\d.]+), x ([\d.]+) , y ([\d.]+)/).last,
              let br = Double(t.1), let x = Double(t.2), let y = Double(t.3) else { return nil }
        return (br, x, y)
    }

    /// "   Target %.2f" (or "  Initial %.2f" with no target) printed once when the brightness step starts.
    static func brightTarget(in text: Substring) -> Double? {
        text.matches(of: /(?m)^\s*(?:Target|Initial) ([\d.]+)\s*$/).last.flatMap { Double($0.1) }
    }

    /// Format: "%c%c Current Br %.2f, x %.4f%c, y %.4f%c  DE %4.1f  R%c%c G%c%c B%c%c "
    static func white(line: String) -> LiveWhite? {
        guard let m = line.firstMatch(of:
            /Current Br? ([\d.]+), x ([\d.]+).?, y ([\d.]+).?\s+DE\s+([\d.]+)\s+R([-+= ])([-+= ]) G([-+= ])([-+= ]) B([-+= ])([-+= ])/)
        else { return nil }
        func hint(_ ch: String, _ a: Substring, _ b: Substring) -> GainHint {
            GainHint(channel: ch, dir: dir(a), strongest: a == b && a != "=")
        }
        return LiveWhite(
            targetBr: nil, tx: nil, ty: nil,
            br: Double(m.1) ?? 0, x: Double(m.2) ?? 0, y: Double(m.3) ?? 0, de: Double(m.4) ?? 0,
            hints: [hint("Red", m.5, m.6), hint("Green", m.7, m.8), hint("Blue", m.9, m.10)])
    }

    /// Format: "%c%c Current %.2f  %c"
    static func bright(line: String) -> LiveBright? {
        guard let m = line.firstMatch(of: /Current ([\d.]+)\s*([-+=])?\s*$/) else { return nil }
        return LiveBright(target: nil, current: Double(m.1) ?? 0, dir: m.2.map { dir($0) })
    }

    /// Output of menu item 5 ("Check all"):
    /// "  Target Brightness = %.3f, Current = %.3f, error = % .1f%%"
    /// "  Target white = x %.4f, y %.4f, Current = x %.4f, y %.4f, error = %5.2f DE"
    static func check(in text: Substring) -> CheckResult? {
        let b = text.matches(of: /Target Brightness = ([\d.]+), Current = ([\d.]+), error = *(-?[\d.]+)%/).last
        let w = text.matches(of: /Target white = x ([\d.]+), y ([\d.]+), Current = x ([\d.]+), y ([\d.]+), error = *([\d.]+) DE/).last
        if b == nil && w == nil { return nil }
        return CheckResult(
            brTarget: b.flatMap { Double($0.1) }, brCurrent: b.flatMap { Double($0.2) }, brError: b.flatMap { Double($0.3) },
            whiteDE: w.flatMap { Double($0.5) }, x: w.flatMap { Double($0.3) }, y: w.flatMap { Double($0.4) })
    }
}

struct CheckResult: Equatable {
    var brTarget, brCurrent, brError: Double?   // cd/m², cd/m², %
    var whiteDE, x, y: Double?
}

struct Progress: Equatable {
    var pass = 1, passes = 1, patch = 0, patches = 0
    /// Passes grow in size, so this runs a little fast early on; good enough for an ETA.
    var fraction: Double {
        let inPass = patches > 0 ? Double(patch) / Double(patches) : 0
        return min(1, (Double(pass - 1) + inPass) / Double(max(passes, 1)))
    }

    // "Doing iteration %d/%d with %d sample points ..." / "Doing verify pass %d/%d ..." / "%cpatch %d of %d"
    static func parse(_ text: Substring, previous: Progress?) -> Progress? {
        var p = previous ?? Progress()
        var found = false
        var rest = text
        if let m = text.matches(of: /Doing (?:iteration|verify pass) (\d+)\/(\d+)/).last,
           let a = Int(m.1), let b = Int(m.2) {
            if a != p.pass || b != p.passes { p.patch = 0; p.patches = 0 }
            p.pass = a; p.passes = b; found = true
            rest = text[m.range.upperBound...]   // patch counts before this header belong to the last pass
        }
        if let m = rest.matches(of: /patch (\d+) of (\d+)/).last, let a = Int(m.1), let b = Int(m.2) {
            p.patch = a; p.patches = b; found = true
        }
        return found ? p : previous
    }
}
