import Foundation

/// Seeds the UI into one state for screenshots and UX review. Values are typical of a real run.
@MainActor
enum Demo {
    static func apply(_ scene: String, to m: Model) {
        let asus = m.displays.first { !$0.label.hasPrefix("Built-in") }?.id ?? "1"
        m.pane = .display(asus)
        seedLibrary(m, asus)

        let white = LiveWhite(targetBr: 100, tx: 0.3127, ty: 0.3290, br: 98.4, x: 0.3151, y: 0.3302, de: 2.6,
                              hints: [GainHint(channel: "Red", dir: .down, strongest: true),
                                      GainHint(channel: "Green", dir: .up, strongest: false),
                                      GainHint(channel: "Blue", dir: .ok, strongest: false)])
        func running(_ phase: Phase, _ kind: Model.RunKind = .calibrate) {
            m.activeDisplay = asus
            m.lastRun = kind
            m.runTarget = m.target(asus)
            m.task = kind == .calibrate ? "Calibrating \(m.label(asus))" : "Checking \(m.label(asus))"
            m.runOpen = true
            m.phase = phase
        }
        switch scene {
        case "darkCal": running(.darkCal)
        case "placeSensor": running(.placeSensor)
        case "readFailed": running(.readFailed)
        case "menu":
            running(.menu)
            m.lastCheck = CheckResult(brTarget: 100, brCurrent: 101.2, brError: 1.2, whiteDE: 2.84, x: 0.3135, y: 0.3281)
        case "white": running(.whiteAdjust); m.liveWhite = white; m.liveCount = 14
        case "bright": running(.brightAdjust); m.liveBright = LiveBright(target: 100, current: 112.6, dir: .down); m.liveCount = 9
        case "working":
            running(.working); m.sawPlacement = true
            m.progress = Progress(pass: 2, passes: 3, patch: 11, patches: 16)
            m.progressStart = Date().addingTimeInterval(-240)
        case "calibrated":
            running(.finished); m.task = nil; m.runOK = true
            m.lastProfile = m.profiles.first?.url
        case "checked":
            running(.finished, .quick); m.task = nil; m.runOK = true
            m.lastEntry = m.history.last
        case "trim":
            m.startTrim(asus); m.trimR = 0.953; m.trimG = 0.971
        case "auto-calibrate": autopilot(m) { m.calibrate(asus) }
        case "auto-gray": autopilot(m) { m.grayCheck(asus) }
        case "targets": m.pane = .targets
        case "profiles": m.pane = .profiles
        case "history": m.pane = .history
        case "empty":
            m.history = []
            Env.defaults.removeObject(forKey: "installed." + m.label(asus))
        default: break
        }
        m.log = ["$ dispcal -v -d 1 -c 1 -y e -w 0.3127,0.3290 -b 100.0 -G2.4 -f0 -q m -o -O Match Match",
                 "Setting up the instrument", "Place instrument on test window.", ""]
    }

    /// Answers the stand-in dispcal like a user would, then prints AUTOPILOT OK or FAIL for Tests/e2e.sh.
    private static func autopilot(_ m: Model, start: @escaping () -> Void) {
        var menuVisits = 0
        var whiteReads = 0
        var installed = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { start() }
        Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { timer in
            MainActor.assumeIsolated {
                switch m.phase {
                case .darkCal, .placeSensor: m.continueKey()
                case .menu:
                    menuVisits += 1
                    m.send(menuVisits == 1 ? "5" : menuVisits == 2 ? "2" : "7")
                case .whiteAdjust:
                    whiteReads += 1
                    if whiteReads > 3 { m.continueKey() }
                case .finished where m.lastRun == .calibrate && !installed:
                    guard let icc = m.lastProfile else { return finish(timer, "FAIL no profile") }
                    installed = true
                    m.install(icc, on: m.activeDisplay) { m.quickCheck(m.activeDisplay) }
                case .finished where m.lastRun == .quick || m.lastRun == .gray:
                    guard let e = m.lastEntry else { return finish(timer, "FAIL no check result") }
                    finish(timer, "OK \(e.kind.rawValue) \(e.grade.rawValue)")
                default: break
                }
            }
        }
    }

    private static func finish(_ t: Timer, _ msg: String) {
        t.invalidate()
        print("AUTOPILOT \(msg)")
        fflush(stdout)
    }

    /// A couple of profiles and checks, written to the demo data folder only.
    private static func seedLibrary(_ m: Model, _ asus: String) {
        let t = Target.builtIns[0]
        let day: TimeInterval = 86400
        for (i, name) in ["ASUS_PA279CV_Rec_709_broadcast_2026-12-06_2210", "ASUS_PA279CV_Rec_709_broadcast_2026-11-20_0915"].enumerated() {
            let icc = Model.outDir.appendingPathComponent(name + ".icc")
            try? Data("demo".utf8).write(to: icc)
            let info = ProfileInfo(display: m.label(asus), target: t, mode: "e", adjustOSD: true, ccmx: nil,
                                   created: Date().addingTimeInterval(-7200 - Double(i) * 16 * day))
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
            try? enc.encode(info).write(to: icc.deletingPathExtension().appendingPathExtension("json"))
            if i == 0 { Env.defaults.set(icc.path, forKey: "installed." + m.label(asus)) }
        }
        m.loadProfiles()
        m.history = [
            HistoryEntry(date: Date().addingTimeInterval(-16 * day), display: m.label(asus), kind: .quick, target: t,
                         profile: nil, reading: Reading(x: 0.3148, y: 0.3168, white: 352.9), gray: nil, grade: .fail),
            HistoryEntry(date: Date().addingTimeInterval(-3600), display: m.label(asus), kind: .gray, target: t,
                         profile: nil, reading: nil,
                         gray: GrayCheck(whiteDE: 0.61, maxDE: 1.48, maxAt: 0.25, avgDE: 0.73), grade: .pass),
            HistoryEntry(date: Date().addingTimeInterval(-60), display: m.label(asus), kind: .quick, target: t,
                         profile: nil, reading: Reading(x: 0.3131, y: 0.3285, white: 98.6, black: 0.17, gamma: 2.38),
                         gray: nil, grade: .pass),
        ]
    }
}
