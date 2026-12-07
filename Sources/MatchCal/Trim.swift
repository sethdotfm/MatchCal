import ColorSync
import CoreGraphics
import Foundation

/// An Argyll .cal file (CGATS): RGB_I RGB_R RGB_G RGB_B rows, values 0...1.
struct CalCurves {
    var header: String   // everything up to and including BEGIN_DATA
    var rows: [[Double]]

    init?(text: String) {
        guard let b = text.range(of: "BEGIN_DATA\n"),
              let e = text.range(of: "END_DATA", range: b.upperBound..<text.endIndex) else { return nil }
        header = String(text[..<b.upperBound])
        rows = text[b.upperBound..<e.lowerBound].split(separator: "\n").compactMap { line in
            let v = line.split(separator: " ").compactMap { Double($0) }
            return v.count == 4 ? v : nil
        }
        if rows.count < 2 { return nil }
    }

    func scaled(_ r: Double, _ g: Double, _ b: Double) -> CalCurves {
        var c = self
        c.rows = rows.map { [$0[0], $0[1] * r, $0[2] * g, $0[3] * b] }
        return c
    }

    var text: String {
        header + rows.map { $0.map { String(format: "%.6f", $0) }.joined(separator: " ") + " " }
            .joined(separator: "\n") + "\nEND_DATA\n"
    }

    /// Loads the curves into the GPU output LUT now. Not persistent: ColorSync
    /// reloads the installed profile on sleep, display changes or logout.
    func apply(to display: CGDirectDisplayID) -> Bool {
        guard Env.hardware else { return true }
        let r = rows.map { CGGammaValue($0[1]) }
        let g = rows.map { CGGammaValue($0[2]) }
        let b = rows.map { CGGammaValue($0[3]) }
        return CGSetDisplayTransferByTable(display, UInt32(rows.count), r, g, b) == .success
    }
}

enum Displays {
    /// True when the display's output LUT tops out near zero, i.e. the screen is blacked out.
    static func lutIsBlank(_ id: CGDirectDisplayID) -> Bool {
        guard Env.hardware else { return false }
        var r = [CGGammaValue](repeating: 0, count: 1024), g = r, b = r
        var n: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, 1024, &r, &g, &b, &n) == .success, n > 0 else { return false }
        let i = Int(n) - 1
        return max(r[i], g[i], b[i]) < 0.05
    }

    private static func profiles(_ id: CGDirectDisplayID) -> (uuid: CFUUID, factory: URL, custom: URL?)? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        let cls = kColorSyncDisplayDeviceClass.takeUnretainedValue()
        guard let info = ColorSyncDeviceCopyDeviceInfo(cls, uuid)?.takeRetainedValue() as? [String: Any],
              let factory = (info["FactoryProfiles"] as? [String: Any]).flatMap({ f -> URL? in
                  let def = f["DeviceDefaultProfileID"].map { "\($0)" } ?? "1"
                  return (f[def] as? [String: Any])?["DeviceProfileURL"] as? URL
              }) else { return nil }
        return (uuid, factory, (info["CustomProfiles"] as? [String: Any])?.values.first as? URL)
    }

    private static func assign(_ u: URL, _ uuid: CFUUID) -> Bool {
        let d: [String: Any] = [
            kColorSyncDeviceDefaultProfileID.takeUnretainedValue() as String: u,
            kColorSyncProfileUserScope.takeUnretainedValue() as String: kCFPreferencesCurrentUser,
        ]
        return ColorSyncDeviceSetCustomProfiles(kColorSyncDisplayDeviceClass.takeUnretainedValue(), uuid, d as CFDictionary)
    }

    /// Re-assigns the display's current profile (factory, then back) so the window server
    /// rebuilds its cached LUT. dispcal can leave that cache all-zero on exit, and every later
    /// LUT reset (any process exiting, CGDisplayRestoreColorSyncSettings) then blacks the screen.
    @discardableResult
    static func reassertProfile(_ id: CGDirectDisplayID) -> Bool {
        guard Env.hardware else { return true }
        guard let p = profiles(id), assign(p.factory, p.uuid) else { return false }
        usleep(300_000)
        return assign(p.custom ?? p.factory, p.uuid)
    }

    /// Puts the display back on the profile macOS shipped for it.
    @discardableResult
    static func revertToFactory(_ id: CGDirectDisplayID) -> Bool {
        guard Env.hardware else { return true }
        guard let p = profiles(id) else { return false }
        return assign(p.factory, p.uuid)
    }

    /// File name of the profile macOS is using for the display now.
    static func currentProfileName(_ id: CGDirectDisplayID) -> String? {
        guard Env.hardware else { return nil }
        guard let p = profiles(id) else { return nil }
        return (p.custom ?? p.factory).deletingPathExtension().lastPathComponent
    }

    /// Drops every app-set LUT and reloads the installed profiles.
    static func restoreColorSync() {
        if Env.hardware { CGDisplayRestoreColorSyncSettings() }
    }

    /// Argyll numbers displays itself; match its reported bounds to CoreGraphics.
    static func cgID(for bounds: CGRect?) -> CGDirectDisplayID? {
        guard let bounds else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &n) == .success else { return nil }
        return ids.prefix(Int(n)).first { CGDisplayBounds($0).integral == bounds.integral }
    }
}

/// Runs a short Argyll tool to completion and returns its exit status and output.
@discardableResult
func runTool(_ name: String, _ args: [String]) -> (Int32, String) {
    guard let path = Argyll.tool(name) else { return (-1, "\(name) not found") }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run() } catch { return (-1, error.localizedDescription) }
    let d = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: d, as: UTF8.self))
}
