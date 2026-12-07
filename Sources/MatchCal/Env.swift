import Foundation

/// Launch-time switches. Demo mode must never change a real screen; see AGENTS.md.
enum Env {
    static let demoScene: String? = ProcessInfo.processInfo.environment["MATCHCAL_DEMO"]
    static var hardware: Bool { demoScene == nil }

    /// Profiles, reports and run logs.
    static let dataDir: URL = make(demoRoot?.appendingPathComponent("Documents")
        ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MatchCal"))

    /// Presets and history.
    static let supportDir: URL = make(demoRoot?.appendingPathComponent("Support")
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MatchCal"))

    static let defaults: UserDefaults = {
        guard hardware else {
            let d = UserDefaults(suiteName: "local.matchcal.demo")!
            d.removePersistentDomain(forName: "local.matchcal.demo")
            return d
        }
        return .standard
    }()

    private static let demoRoot: URL? = demoScene.map { _ in
        FileManager.default.temporaryDirectory.appendingPathComponent("MatchCalDemo")
    }

    private static func make(_ u: URL) -> URL {
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}
