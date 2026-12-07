import CoreGraphics
import Foundation

struct Choice: Identifiable, Hashable {
    let id: String   // the value Argyll takes on the command line
    let label: String
    var bounds: CGRect? = nil   // displays only, in global points
}

struct Reading: Codable, Equatable {
    var x: Double
    var y: Double
    var white: Double   // cd/m²
    var black: Double?  // cd/m²
    var gamma: Double?

    // Formats from dispcal's -r report; see `strings dispcal`.
    static func parse(_ text: String) -> Reading? {
        func num(_ pattern: String, _ group: Int = 1) -> Double? {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
                  let r = Range(m.range(at: group), in: text) else { return nil }
            return Double(text[r])
        }
        let xy = #"White chromaticity coordinates ([\d.]+), ([\d.]+)"#
        guard let x = num(xy, 1), let y = num(xy, 2),
              let white = num(#"White level = ([\d.]+)"#) else { return nil }
        return Reading(x: x, y: y, white: white,
                       black: num(#"Black level = ([\d.]+)"#),
                       gamma: num(#"Aprox\. gamma = ([\d.]+)"#))
    }
}

/// Result of a dispcal -z verify pass: how closely the grayscale tracks the target.
struct GrayCheck: Codable, Equatable {
    var whiteDE: Double
    var maxDE: Double
    var maxAt: Double   // input level 0...1 of the worst patch
    var avgDE: Double

    // "White point error = %f deltaE", "Maximum neutral error (@ %f) = %f deltaE",
    // "Average neutral error = %f deltaE"
    static func parse(_ text: String) -> GrayCheck? {
        guard let w = text.matches(of: /White point error = ([\d.]+) deltaE/).last.flatMap({ Double($0.1) }),
              let mx = text.matches(of: /Maximum neutral error \(@ ([\d.]+)\) = ([\d.]+) deltaE/).last,
              let at = Double(mx.1), let maxDE = Double(mx.2),
              let avg = text.matches(of: /Average neutral error = ([\d.]+) deltaE/).last.flatMap({ Double($0.1) })
        else { return nil }
        return GrayCheck(whiteDE: w, maxDE: maxDE, maxAt: at, avgDE: avg)
    }

    /// Common display-QC limits: average under 1 and worst under 2 is a pass, up to 2 and 4 is usable.
    var grade: Grade { avgDE < 1 && maxDE < 2 ? .pass : avgDE < 2 && maxDE < 4 ? .usable : .fail }
}

enum ToneCurve: String, CaseIterable, Codable, Identifiable {
    // Raw values are stored in presets.json; don't change them.
    case bt1886 = "BT.1886 (broadcast reference)"
    case gamma24 = "Gamma 2.4 (pure power)"
    case gamma22 = "Gamma 2.2 (Mac / desktop)"
    case srgb = "sRGB"
    var id: String { rawValue }
    var short: String {
        switch self {
        case .bt1886: return "BT.1886"
        case .gamma24: return "gamma 2.4"
        case .gamma22: return "gamma 2.2"
        case .srgb: return "sRGB curve"
        }
    }
    var args: [String] {
        switch self {
        case .bt1886: return ["-G2.4", "-f0"]
        case .gamma24: return ["-G2.4"]   // default -f1: black via output offset keeps a pure power shape
        case .gamma22: return ["-g2.2"]
        case .srgb: return ["-gs"]
        }
    }
}

enum Argyll {
    // A Finder-launched app doesn't get Homebrew's PATH.
    // MATCHCAL_ARGYLL_DIR points at stand-in tools for testing the UI without a sensor.
    // Demo mode never falls back to the real tools.
    static let binDir: String? = ([ProcessInfo.processInfo.environment["MATCHCAL_ARGYLL_DIR"] ?? ""]
        + (Env.hardware ? ["/opt/homebrew/opt/argyll-cms/bin", "/opt/homebrew/bin", "/usr/local/bin"] : []))
        .first { FileManager.default.isExecutableFile(atPath: $0 + "/dispcal") }

    static func tool(_ name: String) -> String? { binDir.map { $0 + "/" + name } }

    /// dispcal with no args prints usage with the live display, instrument and -y mode lists.
    static func discover() -> (displays: [Choice], instruments: [Choice], modes: [Choice]) {
        guard let dispcal = tool("dispcal") else { return ([], [], []) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: dispcal)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try? p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\n")

        func listAfter(_ flag: String) -> [Choice] {
            guard let start = lines.firstIndex(where: { $0.hasPrefix(" \(flag) ") }) else { return [] }
            var out: [Choice] = []
            for line in lines[(start + 1)...] {
                guard let m = line.firstMatch(of: /^\s+(\d+) = '(.+)'$/) else { break }
                out.append(Choice(id: String(m.1), label: String(m.2)))
            }
            return out
        }

        var modes: [Choice] = []
        if let start = lines.firstIndex(where: { $0.hasPrefix(" -y ") }) {
            for (i, line) in lines[start...].enumerated() {
                if i > 0 && line.hasPrefix(" -") { break }
                if let m = line.firstMatch(of: /^\s+(?:-y )?([a-z])(?:\|[a-z])?\s{2,}(.+)$/) {
                    modes.append(Choice(id: String(m.1), label: String(m.2).replacingOccurrences(of: " [Default,CB1]", with: "")))
                }
            }
        }
        let displays = listAfter("-d n").map { c -> Choice in
            var b: CGRect?
            if let m = c.label.firstMatch(of: /, at (-?\d+), (-?\d+), width (\d+), height (\d+)/),
               let x = Double(m.1), let y = Double(m.2), let w = Double(m.3), let h = Double(m.4) {
                b = CGRect(x: x, y: y, width: w, height: h)
            }
            return Choice(id: c.id, label: c.label.components(separatedBy: ", at ").first ?? c.label, bounds: b)
        }
        return (displays, listAfter("-c listno"), modes)
    }
}

/// Runs an Argyll tool on a pseudo-terminal: dispcal reads single keypresses
/// ("any other key to continue", the adjustment menu) and needs a tty for that.
final class PTYRunner {
    private var process: Process?
    private var masterFD: Int32 = -1
    private var source: DispatchSourceRead?

    var isRunning: Bool { process?.isRunning ?? false }

    /// Callbacks arrive on the main queue in order; onExit comes after the last output.
    func run(_ path: String, _ args: [String], cwd: URL,
             onOutput: @escaping (String) -> Void,
             onExit: @escaping (Int32) -> Void) throws {
        var m: Int32 = 0, s: Int32 = 0
        guard openpty(&m, &s, nil, nil, nil) == 0 else {
            throw NSError(domain: "MatchCal", code: 1, userInfo: [NSLocalizedDescriptionKey: "openpty failed"])
        }
        let slave = FileHandle(fileDescriptor: s, closeOnDealloc: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.currentDirectoryURL = cwd
        p.standardInput = slave
        p.standardOutput = slave
        p.standardError = slave

        // Plain read() on the master: once the child exits it returns 0 or EIO,
        // which marks the end. FileHandle.availableData would raise there instead.
        do { try p.run() } catch { close(m); try? slave.close(); throw error }
        try? slave.close()
        let src = DispatchSource.makeReadSource(fileDescriptor: m, queue: .main)
        src.setEventHandler { [weak self] in
            var buf = [UInt8](repeating: 0, count: 8192)
            let n = read(m, &buf, buf.count)
            if n > 0 {
                onOutput(String(decoding: buf[0..<n], as: UTF8.self))
            } else if n == 0 || (errno != EAGAIN && errno != EINTR) {
                self?.source?.cancel()
            }
        }
        src.setCancelHandler {
            close(m)
            p.waitUntilExit()
            onExit(p.terminationStatus)
        }
        process = p
        masterFD = m
        source = src
        src.resume()
    }

    func send(_ text: String) {
        guard masterFD >= 0, isRunning else { return }
        _ = text.utf8CString.withUnsafeBufferPointer { write(masterFD, $0.baseAddress, $0.count - 1) }
    }

    func stop() {
        send("q")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if self?.process?.isRunning == true { self?.process?.terminate() }
        }
    }

    /// For app quit: the child would otherwise outlive us with its test window and LUT
    /// changes in place. "q" lets dispcal restore the LUT itself before we force it.
    func stopNow() {
        guard let p = process, p.isRunning else { return }
        send("q")
        let deadline = Date().addingTimeInterval(2)
        while p.isRunning && Date() < deadline { usleep(50_000) }
        if p.isRunning { p.terminate() }
    }
}
