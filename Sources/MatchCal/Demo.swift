import Foundation

/// Seeds the UI into one state for screenshots and UX review. Values are typical of a real run.
@MainActor
enum Demo {
    static func apply(_ scene: String, to m: Model) {
        let white = LiveWhite(targetBr: 100, tx: 0.3127, ty: 0.3290, br: 98.4, x: 0.3151, y: 0.3302, de: 2.6,
                              hints: [GainHint(channel: "Red", dir: .down, strongest: true),
                                      GainHint(channel: "Green", dir: .up, strongest: false),
                                      GainHint(channel: "Blue", dir: .ok, strongest: false)])
        m.activeDisplay = m.targetDisplay
        switch scene {
        case "darkCal": m.task = "Calibrating ASUS PA279CV"; m.phase = .darkCal
        case "placeSensor": m.task = "Calibrating ASUS PA279CV"; m.phase = .placeSensor
        case "readFailed": m.task = "Calibrating ASUS PA279CV"; m.phase = .readFailed
        case "menu":
            m.task = "Calibrating ASUS PA279CV"; m.phase = .menu
            m.lastCheck = CheckResult(brTarget: 100, brCurrent: 101.2, brError: 1.2, whiteDE: 0.84, x: 0.3135, y: 0.3281)
        case "white": m.task = "Calibrating ASUS PA279CV"; m.phase = .whiteAdjust; m.liveWhite = white; m.liveCount = 14
        case "bright":
            m.task = "Calibrating ASUS PA279CV"; m.phase = .brightAdjust
            m.liveBright = LiveBright(target: 100, current: 112.6, dir: .down); m.liveCount = 9
        case "working":
            m.task = "Calibrating ASUS PA279CV"; m.phase = .working
            m.progress = Progress(pass: 2, passes: 3, patch: 11, patches: 16)
            m.progressStart = Date().addingTimeInterval(-240)
        case "verified":
            m.phase = .finished; m.lastRun = .verify
            m.targetReading = Reading(x: 0.3131, y: 0.3285, white: 98.6, black: 0.17, gamma: 2.38)
        case "trim":
            m.installedProfile = Model.outDir.appendingPathComponent("Match.icc")
            m.trimActive = true; m.trimR = 0.953; m.trimG = 0.971
        default: break
        }
        m.log = ["$ dispcal -v -d 1 -c 1 -y e -w 0.3127,0.3290 -b 100.0 -G2.4 -f0 -q m -o -O Match Match",
                 "Setting up the instrument", "Place instrument on test window.", ""]
    }
}
