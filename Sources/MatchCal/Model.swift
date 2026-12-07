import AppKit
import CoreGraphics
import Foundation

enum Pane: Hashable {
    case display(String)   // Argyll display number
    case targets, profiles, history
}

@MainActor
final class Model: ObservableObject {
    @Published var displays: [Choice] = []
    @Published var instruments: [Choice] = []
    @Published var modes: [Choice] = []
    @Published var instrument = "1"
    @Published var pane: Pane?

    @Published var userTargets: [Target] = []
    @Published var settings: [String: DisplaySettings] = [:]
    @Published var profiles: [ProfileRecord] = []
    @Published var history: [HistoryEntry] = []

    // The run pane stays open after the tool exits, until closeRun().
    @Published var log: [String] = [""]
    @Published var task: String?
    @Published var runOpen = false
    @Published var runOK: Bool?
    @Published var phase: Phase = .idle
    @Published var liveWhite: LiveWhite?
    @Published var liveBright: LiveBright?
    /// Counts live readings so the UI can show they're still arriving.
    @Published var liveCount = 0
    @Published var lastCheck: CheckResult?
    /// The run has asked for the sensor on the screen, so later work is measuring.
    @Published var sawPlacement = false
    @Published var progress: Progress?
    @Published var progressStart: Date?
    /// Display the running tool is measuring.
    @Published var activeDisplay = ""
    enum RunKind { case measure, calibrate, install, quick, gray }
    @Published var lastRun: RunKind?
    @Published var runTarget: Target?
    @Published var lastProfile: URL?
    @Published var lastEntry: HistoryEntry?
    @Published var measured: Reading?

    @Published var trimActive = false
    @Published var trimR = 1.0 { didSet { applyTrim() } }
    @Published var trimG = 1.0 { didSet { applyTrim() } }
    @Published var trimB = 1.0 { didSet { applyTrim() } }
    @Published var trimMessage: String?
    @Published var trimDisplayID = ""
    private var trimBase: CalCurves?
    private var trimSource: URL?

    private let runner = PTYRunner()
    private var runText = ""
    /// Phase markers before this UTF-8 offset are stale: a key was sent after them.
    private var scanFrom = 0
    /// Printed once per adjustment step, then scrolled away by live lines; keep it.
    private var whiteTarget: (br: Double, x: Double, y: Double)?
    private var brightTarget: Double?
    private var pendingCR = false

    static var outDir: URL { Env.dataDir }

    var argyllMissing: Bool { Argyll.binDir == nil }
    var busy: Bool { task != nil }
    var allTargets: [Target] { Target.builtIns + userTargets }

    init() {
        userTargets = Store.load("presets.json", as: [Target].self) ?? []
        settings = Store.load("displays.json", as: [String: DisplaySettings].self) ?? [:]
        history = Store.load("history.json", as: [HistoryEntry].self) ?? []
        refresh()
        loadProfiles()
        if let s = Env.demoScene { Demo.apply(s, to: self) }
    }

    func refresh() {
        let found = Argyll.discover()
        // Two monitors of one model get one label from Argyll; settings are keyed by label.
        var count: [String: Int] = [:]
        displays = found.displays.map { d in
            count[d.label, default: 0] += 1
            let n = count[d.label]!
            return n == 1 ? d : Choice(id: d.id, label: "\(d.label) (\(n))", bounds: d.bounds)
        }
        instruments = found.instruments.filter { !$0.label.hasPrefix("/dev/") }
        var seen = Set<String>()
        modes = found.modes.filter { seen.insert($0.id).inserted }.map { Choice(id: $0.id, label: Self.modeLabel($0)) }
        if !instruments.contains(where: { $0.id == instrument }) { instrument = instruments.first?.id ?? "1" }
        if case .display(let id) = pane, displays.contains(where: { $0.id == id }) { return }
        if [.targets, .profiles, .history].contains(pane) { return }
        // Start on an external monitor: that's what gets calibrated.
        pane = (displays.first { !$0.label.hasPrefix("Built-in") } ?? displays.first).map { .display($0.id) }
    }

    var sensorName: String? {
        guard let c = instruments.first(where: { $0.id == instrument }) ?? instruments.first else { return nil }
        return c.label.firstMatch(of: /\((.+)\)/).map { String($0.1) } ?? c.label
    }

    /// SpyderX display selections, described as in Argyll's instruments.html.
    static func modeLabel(_ c: Choice) -> String {
        switch c.id {
        case "l": return "Older LCD (CCFL backlight)"
        case "e": return "Standard LED (most office and edit monitors)"
        case "b": return "Wide gamut RGB LED (rare)"
        case "i": return "Wide gamut GB LED (P3 Mac screens, many wide gamut monitors)"
        default: return c.label
        }
    }

    func label(_ id: String) -> String { displays.first { $0.id == id }?.label ?? "Display \(id)" }
    func name(_ id: String) -> String { label(id).replacingOccurrences(of: "Built-in Retina Display", with: "Built-in display") }
    func isBuiltIn(_ id: String) -> Bool { label(id).hasPrefix("Built-in") }

    // MARK: Per-display memory

    func settings(_ id: String) -> DisplaySettings { settings[label(id)] ?? DisplaySettings() }
    func update(_ id: String, _ change: (inout DisplaySettings) -> Void) {
        var s = settings(id)
        change(&s)
        settings[label(id)] = s
        Store.save(settings, "displays.json")
    }

    /// Recent built-in Mac screens are GB-LED wide-gamut LCDs; other monitors are usually white LED.
    func mode(_ id: String) -> String {
        if let m = settings(id).mode, modes.contains(where: { $0.id == m }) { return m }
        let want = isBuiltIn(id) ? "i" : "e"
        return modes.contains { $0.id == want } ? want : (modes.first?.id ?? "")
    }

    func target(_ id: String) -> Target {
        let name = settings(id).target
        return allTargets.first { $0.name == name } ?? Target.builtIns[0]
    }

    /// Keeps a copy, so the original can move.
    func setCCMX(_ id: String, _ src: URL) {
        let dir = Env.supportDir.appendingPathComponent("ccmx")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = dir.appendingPathComponent(label(id) + " " + src.lastPathComponent)
        if src.standardizedFileURL != dst.standardizedFileURL {
            try? FileManager.default.removeItem(at: dst)
            guard (try? FileManager.default.copyItem(at: src, to: dst)) != nil else { return }
        }
        update(id) { $0.ccmx = dst.path }
    }

    private func baseArgs(_ id: String, mode: String? = nil) -> [String] {
        ["-v", "-d", id, "-c", instrument, "-y", mode ?? self.mode(id)] + ccmxArgs(id)
    }

    private static func targetArgs(_ t: Target) -> [String] {
        ["-w", String(format: "%.4f,%.4f", t.x, t.y), "-b", String(format: "%.1f", t.nits)] + t.curve.args
    }

    func ccmxArgs(_ id: String) -> [String] {
        guard let p = settings(id).ccmx, FileManager.default.fileExists(atPath: p) else { return [] }
        return ["-X", p]
    }

    func installedProfile(_ id: String) -> URL? {
        Env.defaults.string(forKey: "installed." + label(id))
            .map { URL(fileURLWithPath: $0) }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    /// Only checks of the profile in use count.
    func latestEntry(_ id: String) -> HistoryEntry? {
        guard let stem = installedProfile(id)?.deletingPathExtension().lastPathComponent else { return nil }
        return history.last { $0.display == label(id) && $0.profile == stem }
    }

    enum Status { case notCalibrated, unchecked, due, pass, usable, fail }
    /// Monitors drift; a monthly check is common practice.
    static let checkInterval: TimeInterval = 30 * 86400
    func status(_ id: String) -> Status {
        if let e = latestEntry(id) {
            if Date().timeIntervalSince(e.date) > Self.checkInterval { return .due }
            switch e.grade { case .pass: return .pass; case .usable: return .usable; case .fail: return .fail }
        }
        return installedProfile(id) == nil ? .notCalibrated : .unchecked
    }

    // MARK: Steps

    func measureScreen(_ source: String, mode: String, for targetDisplay: String) {
        guard !busy else { return }
        lastRun = .measure
        activeDisplay = source
        measured = nil
        runTarget = nil
        let curve = target(targetDisplay).curve
        run("Measuring \(label(source))", "dispcal",
            baseArgs(source, mode: mode) + ["-r"]) { [self] ok in
            guard ok, let r = Reading.parse(runText) else { return appendLine("✗ No reading found") }
            measured = r
            let t = Target(name: "Match \(label(source))", x: r.x, y: r.y, nits: (r.white * 10).rounded() / 10, curve: curve,
                           note: "Measured \(Self.dateText(Date())) with the sensor set to \(Self.modeLabel(Choice(id: mode, label: mode))).")
            saveTarget(t)
            runTarget = t
            update(targetDisplay) { $0.target = t.name }
        }
    }

    func calibrate(_ id: String) {
        guard !busy else { return }
        let t = target(id)
        let s = settings(id)
        let name = profileName(id, t)
        var args = baseArgs(id) + Self.targetArgs(t)
        if !s.adjustOSD { args.append("-m") }
        args += ["-q", "m", "-o", "-O", "\(label(id)) \(t.name) \(Self.dateText(Date()))", name]
        lastProfile = nil
        activeDisplay = id
        lastRun = .calibrate
        runTarget = t
        run("Calibrating \(label(id))", "dispcal", args) { [self] ok in
            let icc = Self.outDir.appendingPathComponent(name + ".icc")
            guard ok, FileManager.default.fileExists(atPath: icc.path) else { return }
            lastProfile = icc
            let info = ProfileInfo(display: label(id), target: t, mode: mode(id), adjustOSD: s.adjustOSD,
                                   ccmx: s.ccmx, created: Date())
            writeInfo(info, for: icc)
            loadProfiles()
        }
    }

    func install(_ icc: URL, on id: String, then next: (() -> Void)? = nil) {
        guard !busy else { return }
        // dispwin copies into this folder and fails if it's missing, which it is on a fresh account.
        let userProfiles = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/ColorSync/Profiles")
        if Env.hardware { try? FileManager.default.createDirectory(at: userProfiles, withIntermediateDirectories: true) }
        lastRun = .install
        activeDisplay = id
        run("Installing \(icc.deletingPathExtension().lastPathComponent)", "dispwin", ["-d", id, "-I", icc.path]) { [self] ok in
            guard ok else { return }
            Env.defaults.set(icc.path, forKey: "installed." + label(id))
            loadProfiles()
            next?()
        }
    }

    /// Target the display's installed profile was made for, else the one picked now.
    func checkTarget(_ id: String) -> Target {
        installedProfile(id).flatMap(readInfo)?.target ?? target(id)
    }

    func quickCheck(_ id: String) {
        guard !busy else { return }
        let t = checkTarget(id)
        activeDisplay = id
        lastRun = .quick
        runTarget = t
        lastEntry = nil
        run("Checking \(label(id))", "dispcal",
            baseArgs(id) + ["-r"]) { [self] ok in
            guard ok, let r = Reading.parse(runText) else { return appendLine("✗ No reading found") }
            record(HistoryEntry(date: Date(), display: label(id), kind: .quick, target: t,
                                profile: installedProfile(id)?.deletingPathExtension().lastPathComponent,
                                reading: r, gray: nil, grade: HistoryEntry.grade(r, against: t)))
        }
    }

    /// dispcal -z measures a gray ramp through the installed calibration and compares it with the target.
    func grayCheck(_ id: String) {
        guard !busy else { return }
        let t = checkTarget(id)
        activeDisplay = id
        lastRun = .gray
        runTarget = t
        lastEntry = nil
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("matchcal_verify").path
        let args = baseArgs(id) + Self.targetArgs(t) + ["-m", "-z", scratch]
        run("Grayscale check on \(label(id))", "dispcal", args) { [self] ok in
            guard ok, let g = GrayCheck.parse(runText) else { return appendLine("✗ No verify result found") }
            record(HistoryEntry(date: Date(), display: label(id), kind: .gray, target: t,
                                profile: installedProfile(id)?.deletingPathExtension().lastPathComponent,
                                reading: Reading.parse(runText), gray: g, grade: g.grade))
        }
    }

    private func record(_ e: HistoryEntry) {
        lastEntry = e
        history.append(e)
        Store.save(history, "history.json")
    }

    func revertToFactory(_ id: String) {
        guard !busy else { return }
        guard let cg = Displays.cgID(for: displays.first { $0.id == id }?.bounds) else {
            return appendLine("✗ MatchCal cannot find \(label(id)). Select Screens › Refresh.")
        }
        if trimActive && trimDisplayID == id { resetTrim() }
        guard Displays.revertToFactory(cg) else { return appendLine("✗ macOS refused the factory profile for \(label(id)).") }
        Env.defaults.removeObject(forKey: "installed." + label(id))
        appendLine("\(label(id)) uses its factory profile.")
        objectWillChange.send()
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in if !busy { Displays.restoreColorSync() } }
    }
    func closeRun() {
        guard !busy else { return }
        runOpen = false
        phase = .idle
    }

    func shutdown() {
        runner.stopNow()
        Displays.restoreColorSync()
        repairBlankScreens()
    }

    /// dispcal can exit with the window server's cached LUT all zero. See Displays.reassertProfile.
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

    private func reloadLUT(_ d: Choice) {
        guard Env.hardware else { return }
        runTool("dispwin", ["-d", d.id, "-c"])
        if let path = Env.defaults.string(forKey: "installed." + d.label),
           FileManager.default.fileExists(atPath: path) {
            runTool("dispwin", ["-d", d.id, path])
        }
    }

    func restoreScreens() {
        if trimActive { resetTrim() }
        for d in displays {
            guard let id = Displays.cgID(for: d.bounds) else { continue }
            Displays.reassertProfile(id)
            if Displays.lutIsBlank(id) { reloadLUT(d) }
        }
        appendLine("Reloaded every screen's profile.")
    }

    func reveal(_ url: URL? = nil) {
        if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) } else { NSWorkspace.shared.open(Self.outDir) }
    }

    static func dateText(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"; return f.string(from: d)
    }

    /// "ASUS_PA279CV_Rec_709_broadcast_2026-12-07_0930": unique per run, sorts by date.
    func profileName(_ id: String, _ t: Target) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd_HHmmss"
        let raw = "\(label(id).replacingOccurrences(of: "Built-in Retina Display", with: "Built-in")) \(t.name) \(f.string(from: Date()))"
        return raw.replacingOccurrences(of: "[^A-Za-z0-9_-]+", with: "_", options: .regularExpression)
    }

    // MARK: Targets

    func saveTarget(_ t: Target) {
        var t = t
        t.builtIn = false
        userTargets.removeAll { $0.name == t.name }
        userTargets.append(t)
        userTargets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        Store.save(userTargets, "presets.json")
    }

    func deleteTarget(_ t: Target) {
        userTargets.removeAll { $0.name == t.name }
        Store.save(userTargets, "presets.json")
        for (k, v) in settings where v.target == t.name { settings[k]?.target = nil }
        Store.save(settings, "displays.json")
    }

    func renameTarget(_ t: Target, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !allTargets.contains(where: { $0.name == name }) else { return }
        let users = settings.filter { $0.value.target == t.name }.map(\.key)
        deleteTarget(t)
        var n = t; n.name = name
        saveTarget(n)
        for k in users { settings[k]?.target = name }
        Store.save(settings, "displays.json")
    }

    func exportTargets(to url: URL) throws {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(userTargets).write(to: url, options: .atomic)
    }

    func importTargets(from url: URL) throws -> Int {
        let list = try JSONDecoder().decode([Target].self, from: Data(contentsOf: url))
        let usable = list.map { t -> Target in
            var t = t; t.name = t.name.trimmingCharacters(in: .whitespaces); return t
        }
        .filter { t in !Target.builtIns.contains { $0.name == t.name } && t.isValid }
        usable.forEach(saveTarget)
        return usable.count
    }

    // MARK: Profiles

    func loadProfiles() {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: Self.outDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        profiles = urls.filter { $0.pathExtension.lowercased() == "icc" }.map { u in
            let mod = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return ProfileRecord(url: u, info: Self.loadInfo(u), modified: mod)
        }
        .sorted { ($0.info?.created ?? $0.modified) > ($1.info?.created ?? $1.modified) }
    }

    /// Views call this on every render, so use the library's copy when it has one.
    func readInfo(_ icc: URL) -> ProfileInfo? {
        if let r = profiles.first(where: { $0.url.lastPathComponent == icc.lastPathComponent }), r.info != nil { return r.info }
        return Self.loadInfo(icc)
    }

    static func loadInfo(_ icc: URL) -> ProfileInfo? {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: icc.deletingPathExtension().appendingPathExtension("json")))
            .flatMap { try? dec.decode(ProfileInfo.self, from: $0) }
    }

    private func writeInfo(_ info: ProfileInfo, for icc: URL) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(info).write(to: icc.deletingPathExtension().appendingPathExtension("json"))
    }

    func installedOn(_ p: ProfileRecord) -> [String] {
        let path = p.url.resolvingSymlinksInPath().path
        return displays.filter { installedProfile($0.id)?.resolvingSymlinksInPath().path == path }.map(\.label)
    }

    func trash(_ p: ProfileRecord) {
        let base = p.url.deletingPathExtension()
        for ext in ["icc", "cal", "json", "ti3"] {
            let u = base.appendingPathExtension(ext)
            if FileManager.default.fileExists(atPath: u.path) { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) }
        }
        loadProfiles()
    }

    // MARK: History

    func exportHistory(to url: URL) throws {
        let rows = [HistoryEntry.csvHeader] + history.map(\.csvRow)
        try (rows.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    func deleteHistory(_ ids: Set<UUID>) {
        history.removeAll { ids.contains($0.id) }
        Store.save(history, "history.json")
    }

    // MARK: Visual trim

    func startTrim(_ id: String) {
        guard let icc = installedProfile(id) else { return }
        guard Env.hardware else {
            trimSource = icc; trimDisplayID = id; trimActive = true; trimMessage = nil
            return
        }
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("matchcal_trim_base.cal")
        let (code, out) = runTool("iccvcgt", ["-x", icc.path, base.path])
        guard code == 0, let text = try? String(contentsOf: base, encoding: .utf8),
              let cal = CalCurves(text: text) else {
            trimMessage = "MatchCal cannot read the calibration curves. \(out)"
            return
        }
        guard Displays.cgID(for: displays.first { $0.id == id }?.bounds) != nil else {
            trimMessage = "MatchCal cannot find this monitor. Select Screens › Refresh."
            return
        }
        trimBase = cal
        trimSource = icc
        trimDisplayID = id
        trimActive = true
        trimMessage = nil
        trimR = 1; trimG = 1; trimB = 1
        applyTrim()
    }

    private func applyTrim() {
        guard trimActive, let base = trimBase,
              let cg = Displays.cgID(for: displays.first { $0.id == trimDisplayID }?.bounds) else { return }
        if !base.scaled(trimR, trimG, trimB).apply(to: cg) { trimMessage = "macOS refused the change." }
    }

    func resetTrim() {
        trimActive = false
        trimR = 1; trimG = 1; trimB = 1
        Displays.restoreColorSync()
    }

    func saveTrim() {
        guard let base = trimBase, let icc = trimSource else { return }
        let stem = icc.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "_trim_[0-9]+$", with: "", options: .regularExpression)
        let f = DateFormatter(); f.dateFormat = "HHmmss"
        let name = "\(stem)_trim_\(f.string(from: Date()))"
        let cal = Self.outDir.appendingPathComponent(name + ".cal")
        let out = Self.outDir.appendingPathComponent(name + ".icc")
        do { try base.scaled(trimR, trimG, trimB).text.write(to: cal, atomically: true, encoding: .utf8) }
        catch { trimMessage = error.localizedDescription; return }
        let (code, msg) = runTool("iccvcgt", ["-i", icc.path, cal.path, out.path])
        guard code == 0 else { trimMessage = "Saving failed: \(msg)"; return }
        if var info = readInfo(icc) {
            info.trim = [trimR, trimG, trimB]
            info.created = Date()
            writeInfo(info, for: out)
        }
        let id = trimDisplayID
        trimActive = false
        trimMessage = "Saved \(out.lastPathComponent)."
        install(out, on: id)
    }

    // MARK: Process plumbing

    private func run(_ title: String, _ tool: String, _ args: [String], done: @escaping (Bool) -> Void) {
        guard task == nil, let path = Argyll.tool(tool) else { return }
        if trimActive { resetTrim() }   // dispcal must measure without a live trim on the LUT
        task = title
        runOpen = true
        runOK = nil
        runText = ""
        scanFrom = 0
        progress = nil
        progressStart = nil
        whiteTarget = nil
        brightTarget = nil
        lastCheck = nil
        sawPlacement = false
        liveCount = 0
        pendingCR = false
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
                               self.phase = .finished
                               self.runOK = code == 0
                               self.liveWhite = nil
                               self.liveBright = nil
                               done(code == 0)
                           } })
        } catch {
            appendLine("✗ \(error.localizedDescription)")
            task = nil
            runOK = false
            phase = .finished
            done(false)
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

        // A live line names its step even when a stray key hid the step heading.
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
        if phase == .placeSensor { sawPlacement = true }
        if phase == .menu, let c = Coach.check(in: fresh[...]) { lastCheck = c }
    }
}
