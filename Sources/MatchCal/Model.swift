import AppKit
import CoreGraphics
import Foundation

struct Preset: Codable, Identifiable, Hashable {
    var name: String
    var x: Double
    var y: Double
    var white: Double
    var curve: ToneCurve
    var id: String { name }
}

@MainActor
final class Model: ObservableObject {
    @Published var displays: [Choice] = []
    @Published var instruments: [Choice] = []
    @Published var modes: [Choice] = []
    @Published var instrument = "1"

    @Published var refDisplay = "" { didSet { if refDisplay != oldValue { refMode = suggestedMode(refDisplay) } } }
    @Published var refMode = ""
    @Published var refX = 0.3127
    @Published var refY = 0.3290
    @Published var refWhite = 120.0
    @Published var refBlack: Double?
    @Published var curve: ToneCurve = .gamma22

    @Published var targetDisplay = "" {
        didSet {
            loadInstalled()
            if targetDisplay != oldValue { targetMode = suggestedMode(targetDisplay) }
        }
    }
    @Published var targetMode = ""
    @Published var adjustOSD = true
    @Published var profileName = "Match"
    @Published var lastProfile: URL?
    @Published var targetReading: Reading?

    @Published var presets: [Preset] = []
    @Published var presetName = ""

    @Published var log: [String] = [""]
    @Published var task: String?
    @Published var waitingForKey = false
    @Published var phase: Phase = .idle
    @Published var liveWhite: LiveWhite?
    @Published var liveBright: LiveBright?
    /// Counts live readings so the UI can show they're still arriving.
    @Published var liveCount = 0
    @Published var lastCheck: CheckResult?
    @Published var progress: Progress?
    @Published var progressStart: Date?
    /// Display the running dispcal is measuring, for "put the sensor on X".
    @Published var activeDisplay = ""
    enum RunKind { case reference, calibrate, install, verify }
    @Published var lastRun: RunKind?

    @Published var installedProfile: URL?
    @Published var trimmedProfile: URL?
    @Published var trimActive = false
    @Published var trimR = 1.0 { didSet { applyTrim() } }
    @Published var trimG = 1.0 { didSet { applyTrim() } }
    @Published var trimB = 1.0 { didSet { applyTrim() } }
    @Published var trimMessage: String?
    private var trimBase: CalCurves?
    private var trimDisplay: CGDirectDisplayID?

    private let runner = PTYRunner()
    private var runText = ""
    /// Phase markers before this UTF-8 offset are stale: a key was sent after them.
    private var scanFrom = 0
    /// Printed once per adjustment step, then scrolled away by live lines; keep it.
    private var whiteTarget: (br: Double, x: Double, y: Double)?
    private var brightTarget: Double?
    private var pendingCR = false

    static let outDir: URL = {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MatchCal")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private static let presetFile: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MatchCal")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("presets.json")
    }()

    var argyllMissing: Bool { Argyll.binDir == nil }

    init() {
        loadPresets()
        refresh()
        loadInstalled()
    }

    /// Picks up a profile installed in an earlier session, so trim works after a relaunch.
    private func loadInstalled() {
        guard !trimActive else { return }
        installedProfile = UserDefaults.standard.string(forKey: "installed." + label(targetDisplay))
            .map { URL(fileURLWithPath: $0) }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    func refresh() {
        let found = Argyll.discover()
        displays = found.displays
        instruments = found.instruments.filter { !$0.label.hasPrefix("/dev/") }
        var seen = Set<String>()
        modes = found.modes.filter { seen.insert($0.id).inserted }.map { Choice(id: $0.id, label: Self.modeLabel($0)) }
        if !instruments.contains(where: { $0.id == instrument }) { instrument = instruments.first?.id ?? "1" }
        if !displays.contains(where: { $0.id == refDisplay }) { refDisplay = displays.last?.id ?? "" }
        if !displays.contains(where: { $0.id == targetDisplay }) { targetDisplay = displays.first?.id ?? "" }
        if !modes.contains(where: { $0.id == refMode }) { refMode = suggestedMode(refDisplay) }
        if !modes.contains(where: { $0.id == targetMode }) { targetMode = suggestedMode(targetDisplay) }
    }

    /// SpyderX display selections, described as in Argyll's instruments.html.
    static func modeLabel(_ c: Choice) -> String {
        switch c.id {
        case "l": return "General (old CCFL-backlit LCD)"
        case "e": return "Standard LED (white-LED LCD, most sRGB monitors)"
        case "b": return "Wide Gamut LED (RGB-LED backlight, rare)"
        case "i": return "GB LED (wide-gamut LCD, e.g. P3 Mac screens)"
        default: return c.label
        }
    }

    /// Best guess for a modern screen. General is for CCFL backlights, which almost nothing uses now.
    /// Recent built-in Mac screens are wide-gamut phosphor LCDs; other monitors default to white LED.
    func suggestedMode(_ display: String) -> String {
        let want = label(display).hasPrefix("Built-in") ? "i" : "e"
        return modes.contains { $0.id == want } ? want : (modes.first?.id ?? "")
    }

    func label(_ id: String) -> String { displays.first { $0.id == id }?.label ?? "Display \(id)" }

    // MARK: Steps

    func measureReference() {
        activeDisplay = refDisplay
        lastRun = .reference
        run("Measuring reference", "dispcal",
            ["-v", "-d", refDisplay, "-c", instrument, "-y", refMode, "-r"]) { [self] ok in
            guard ok, let r = Reading.parse(runText) else { return appendLine("✗ No reading found, reference values unchanged") }
            refX = r.x; refY = r.y; refWhite = r.white; refBlack = r.black
        }
    }

    func calibrateTarget() {
        let name = safeName
        var args = ["-v", "-d", targetDisplay, "-c", instrument, "-y", targetMode,
                    "-w", String(format: "%.4f,%.4f", refX, refY),
                    "-b", String(format: "%.1f", refWhite)]
        args += curve.args
        if !adjustOSD { args.append("-m") }
        args += ["-q", "m", "-o", "-O", "\(name) (\(label(targetDisplay)))", name]
        lastProfile = nil
        targetReading = nil
        activeDisplay = targetDisplay
        lastRun = .calibrate
        run("Calibrating \(label(targetDisplay))", "dispcal", args) { [self] ok in
            let icc = Self.outDir.appendingPathComponent(name + ".icc")
            if ok, FileManager.default.fileExists(atPath: icc.path) { lastProfile = icc }
        }
    }

    func installProfile(_ icc: URL? = nil) {
        guard let icc = icc ?? lastProfile else { return }
        // dispwin copies into this folder and fails if it's missing, which it is on a fresh account.
        let userProfiles = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/ColorSync/Profiles")
        try? FileManager.default.createDirectory(at: userProfiles, withIntermediateDirectories: true)
        lastRun = .install
        run("Installing profile", "dispwin", ["-d", targetDisplay, "-I", icc.path]) { [self] ok in
            if ok {
                installedProfile = icc
                UserDefaults.standard.set(icc.path, forKey: "installed." + label(targetDisplay))
            }
        }
    }

    func verifyTarget() {
        activeDisplay = targetDisplay
        lastRun = .verify
        run("Measuring \(label(targetDisplay))", "dispcal",
            ["-v", "-d", targetDisplay, "-c", instrument, "-y", targetMode, "-r"]) { [self] ok in
            targetReading = ok ? Reading.parse(runText) : nil
            if targetReading == nil { appendLine("✗ No reading found") }
        }
    }

    func continueKey() { send(" ") }
    func send(_ s: String) {
        guard task != nil, !s.isEmpty else { return }
        scanFrom = runText.utf8.count
        whiteTarget = nil
        brightTarget = nil
        phase = .working
        liveWhite = nil
        liveBright = nil
        lastCheck = nil
        runner.send(s)
    }
    func cancel() {
        runner.stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { CGDisplayRestoreColorSyncSettings() }
    }

    /// Called on quit: stop any Argyll run and put every display back on its installed profile.
    func shutdown() {
        runner.stopNow()
        CGDisplayRestoreColorSyncSettings()
        repairBlankScreens()
    }

    /// Argyll 3.5 on this Mac can leave an all-zero LUT in the window server's cached copy of
    /// the display profile when dispcal exits. Re-assigning the profile rebuilds that cache;
    /// dispwin is the fallback if the screen is still blank.
    @discardableResult
    func repairBlankScreens(also extra: String? = nil) -> [String] {
        var fixed: [String] = []
        for d in displays {
            guard let id = Displays.cgID(for: d.bounds) else { continue }
            let blank = Displays.lutIsBlank(id)
            guard blank || d.id == extra else { continue }
            Displays.reassertProfile(id)
            if Displays.lutIsBlank(id) { reloadLUT(d) }
            if blank { fixed.append(d.label) }
        }
        return fixed
    }

    /// Resets the display's LUT to linear, then loads the calibration MatchCal last installed on it.
    private func reloadLUT(_ d: Choice) {
        runTool("dispwin", ["-d", d.id, "-c"])
        if let path = UserDefaults.standard.string(forKey: "installed." + d.label),
           FileManager.default.fileExists(atPath: path) {
            runTool("dispwin", ["-d", d.id, path])
        }
    }

    func restoreScreens() {
        for d in displays {
            guard let id = Displays.cgID(for: d.bounds) else { continue }
            Displays.reassertProfile(id)
            if Displays.lutIsBlank(id) { reloadLUT(d) }
        }
        appendLine("Reloaded every screen's profile.")
    }
    func openFolder() { NSWorkspace.shared.open(Self.outDir) }

    var safeName: String {
        let n = profileName.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "[^A-Za-z0-9_-]+", with: "_", options: .regularExpression)
        return n.isEmpty ? "Match" : n
    }

    // MARK: Presets

    func savePreset() {
        let name = presetName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        presets.removeAll { $0.name == name }
        presets.append(Preset(name: name, x: refX, y: refY, white: refWhite, curve: curve))
        presets.sort { $0.name < $1.name }
        if let d = try? JSONEncoder().encode(presets) { try? d.write(to: Self.presetFile) }
    }

    func apply(_ p: Preset) {
        refX = p.x; refY = p.y; refWhite = p.white; curve = p.curve; presetName = p.name
        refBlack = nil
    }

    private func loadPresets() {
        if let d = try? Data(contentsOf: Self.presetFile),
           let p = try? JSONDecoder().decode([Preset].self, from: d) { presets = p }
    }

    // MARK: Visual trim

    /// Trims on top of the installed profile's own curves, so preview and saved file agree.
    func startTrim() {
        guard let icc = installedProfile else { return }
        let base = Self.outDir.appendingPathComponent(safeName + "_base.cal")
        let (code, out) = runTool("iccvcgt", ["-x", icc.path, base.path])
        guard code == 0, let text = try? String(contentsOf: base, encoding: .utf8),
              let cal = CalCurves(text: text) else {
            trimMessage = "Couldn't read the profile's calibration curves. \(out)"
            return
        }
        guard let id = Displays.cgID(for: displays.first { $0.id == targetDisplay }?.bounds) else {
            trimMessage = "Couldn't match the target display to macOS. Click Refresh devices."
            return
        }
        trimBase = cal
        trimDisplay = id
        trimActive = true
        trimMessage = nil
        trimR = 1; trimG = 1; trimB = 1
        applyTrim()
    }

    private func applyTrim() {
        guard trimActive, let base = trimBase, let id = trimDisplay else { return }
        if !base.scaled(trimR, trimG, trimB).apply(to: id) { trimMessage = "macOS refused the LUT change." }
    }

    func resetTrim() {
        trimActive = false
        trimR = 1; trimG = 1; trimB = 1
        CGDisplayRestoreColorSyncSettings()
    }

    func saveTrim() {
        guard let base = trimBase, let icc = installedProfile else { return }
        let cal = Self.outDir.appendingPathComponent(safeName + "_trim.cal")
        let out = Self.outDir.appendingPathComponent(safeName + "_trim.icc")
        do { try base.scaled(trimR, trimG, trimB).text.write(to: cal, atomically: true, encoding: .utf8) }
        catch { trimMessage = error.localizedDescription; return }
        let (code, msg) = runTool("iccvcgt", ["-i", icc.path, cal.path, out.path])
        if code == 0 {
            trimmedProfile = out
            trimMessage = "Saved \(out.lastPathComponent). Install it to keep the trim after sleep or restart."
        } else {
            trimMessage = "Saving failed: \(msg)"
        }
    }

    func installTrimmed() {
        guard let p = trimmedProfile else { return }
        trimActive = false
        installProfile(p)
    }

    // MARK: Process plumbing

    private func run(_ title: String, _ tool: String, _ args: [String],
                     done: @escaping (Bool) -> Void) {
        guard task == nil, let path = Argyll.tool(tool) else { return }
        if trimActive { resetTrim() }   // dispcal must measure without a live trim on the LUT
        task = title
        runText = ""
        scanFrom = 0
        progress = nil
        progressStart = nil
        whiteTarget = nil
        brightTarget = nil
        phase = .working
        liveWhite = nil
        liveBright = nil
        appendLine("")
        appendLine("$ \(tool) \(args.joined(separator: " "))")
        do {
            try runner.run(path, args, cwd: Self.outDir,
                           onOutput: { s in MainActor.assumeIsolated { self.ingest(s) } },
                           onExit: { code in MainActor.assumeIsolated {
                               // Always rebuild the measured display's cached LUT: dispcal may have
                               // poisoned it even if the screen happens to look fine right now.
                               for name in self.repairBlankScreens(also: tool == "dispcal" ? self.activeDisplay : nil) {
                                   self.appendLine("⚠ Argyll left \(name) blacked out. MatchCal restored it.")
                               }
                               self.appendLine(code == 0 ? "✓ Finished" : "✗ Exited with code \(code)")
                               self.task = nil
                               self.waitingForKey = false
                               self.phase = code == 0 ? .finished : .idle
                               self.liveWhite = nil
                               self.liveBright = nil
                               done(code == 0)
                           } })
        } catch {
            appendLine("✗ \(error.localizedDescription)")
            task = nil
        }
    }

    func appendLine(_ s: String) {
        if log.last == "" { log[log.count - 1] = s } else { log.append(s) }
        log.append("")
    }

    /// Minimal terminal emulation: dispcal redraws its live readings with bare \r.
    private func ingest(_ s: String) {
        runText += s
        // Scalars, not Characters: Swift folds "\r\n" into one Character.
        for c in s.unicodeScalars {
            switch c {
            case "\n": log.append(""); pendingCR = false
            case "\r": pendingCR = true
            default:
                if pendingCR { log[log.count - 1] = ""; pendingCR = false }
                log[log.count - 1].unicodeScalars.append(c)
            }
        }
        if log.count > 4000 { log.removeFirst(log.count - 4000) }
        let lastLine = log.last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        let last = lastLine.lowercased()
        waitingForKey = ["any other key", "select a number", "hit esc", "or q to", "press 1 .."].contains { last.contains($0) }

        // A live reading line identifies its step by itself, even after a stray key
        // press has hidden the step's heading from the marker scan.
        let recent = runText.suffix(20000)
        if var w = Coach.white(line: lastLine) {
            phase = .whiteAdjust
            if whiteTarget == nil { whiteTarget = Coach.whiteTarget(in: recent) }
            w.targetBr = whiteTarget?.br; w.tx = whiteTarget?.x; w.ty = whiteTarget?.y
            liveWhite = w
            liveCount += 1
            return
        }
        if var b = Coach.bright(line: lastLine) {
            phase = .brightAdjust
            if brightTarget == nil { brightTarget = Coach.brightTarget(in: recent) }
            b.target = brightTarget
            liveBright = b
            liveCount += 1
            return
        }
        if let p = Progress.parse(recent.suffix(600), previous: progress), p != progress {
            if progressStart == nil { progressStart = Date() }
            progress = p
        }
        let fresh = String(runText.utf8.dropFirst(scanFrom)) ?? ""
        if let p = Coach.phase(in: fresh.suffix(6000)) { phase = p }
        if phase == .menu, let c = Coach.check(in: fresh[...]) { lastCheck = c }
    }
}
