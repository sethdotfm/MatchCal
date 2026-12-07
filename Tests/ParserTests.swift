// Parser checks against dispcal 3.5 output. Run with Tests/run-tests.sh.
import Foundation

@main
struct ParserTests {
    static var failures = 0
    static func check(_ ok: Bool, _ what: String, line: Int = #line) {
        if !ok { failures += 1; print("FAIL line \(line): \(what)") }
    }

    static func main() {
        // dispcal -r report
        let report = """
        Black level = 0.1712 cd/m^2
        50%  level = 21.84 cd/m^2
        White level = 98.62 cd/m^2
        Aprox. gamma = 2.38
        Contrast ratio = 576:1
        White chromaticity coordinates 0.3131, 0.3285
        """
        let r = Reading.parse(report)
        check(r?.x == 0.3131 && r?.y == 0.3285, "report xy")
        check(r?.white == 98.62 && r?.black == 0.1712 && r?.gamma == 2.38, "report levels")
        check(Reading.parse("nothing") == nil, "report rejects junk")

        // dispcal -z verify pass
        let z = "Doing verify pass 1/1 with 12 sample points\nWhite point error = 0.612345 deltaE\nMaximum neutral error (@ 0.250000) = 1.481234 deltaE\nAverage neutral error = 0.734512 deltaE\n"
        let g = GrayCheck.parse(z)
        check(g?.avgDE == 0.734512 && g?.maxDE == 1.481234 && g?.maxAt == 0.25 && g?.whiteDE == 0.612345, "gray check")
        check(g?.grade == .pass, "gray grade")

        // Live white point line: "%c%c Current Br %.2f, x %.4f%c, y %.4f%c  DE %4.1f  R%c%c G%c%c B%c%c "
        let w = Coach.white(line: "/ Current Br 98.50, x 0.3150+, y 0.3301-  DE  2.6  R-  G+  B-- ")
        check(w?.x == 0.3150 && w?.y == 0.3301 && w?.de == 2.6 && w?.br == 98.5, "live white values")
        check(w?.hints.map(\.dir) == [.down, .up, .down], "live white dirs")
        check(w?.hints.map(\.strongest) == [false, false, true], "live white strongest")
        let lo = GainHint.lowerOnly(w!.hints)
        check(lo[1].holdAtNeutral && lo[0].dir == .down && lo[2].strongest, "lower-only mapping")

        // Live brightness line: "%c%c Current %.2f  %c"
        let b = Coach.bright(line: "\\ Current 112.60  -")
        check(b?.current == 112.6 && b?.dir == .down, "live brightness")

        // Targets and phases
        check(Coach.whiteTarget(in: "   Target Br 100.00, x 0.3127 , y 0.3290 \n")?.x == 0.3127, "white target")
        check(Coach.brightTarget(in: "Adjust ...\n   Target 100.00\n") == 100, "bright target")
        check(Coach.phase(in: "Place instrument on test window.\nInstrument read failed\nHit Esc or Q to give up, any other key to retry:") == .readFailed, "read failed phase")
        check(Coach.phase(in: "Display adjustment menu:\nPress 1 .. 7\n") == .menu, "menu phase")

        // Check all
        let c = Coach.check(in: "  Target Brightness = 100.000, Current = 101.200, error =  1.2%\n  Target white = x 0.3127, y 0.3290, Current = x 0.3135, y 0.3281, error =  0.84 DE\n")
        check(c?.brError == 1.2 && c?.whiteDE == 0.84 && c?.x == 0.3135, "check all")

        // Progress across passes
        var p = Progress.parse("Doing iteration 1/3 with 8 sample points\npatch 8 of 8", previous: nil)
        check(p?.pass == 1 && p?.patch == 8, "progress pass 1")
        p = Progress.parse("patch 8 of 8\nDoing iteration 2/3 with 16 sample points\n", previous: p)
        check(p?.pass == 2 && p?.patch == 0, "progress resets per pass")

        // CIEDE2000 against Sharma, Wu and Dalal's published test pairs.
        check(abs(ColorMath.de2000((50, 2.6772, -79.7751), (50, 0, -82.7485)) - 2.0425) < 0.0001, "de2000 pair 1")
        check(abs(ColorMath.de2000((50, 2.5, 0), (73, 25, -18)) - 27.1492) < 0.0001, "de2000 pair 18")
        check(ColorMath.whiteDE(x: 0.3127, y: 0.3290, tx: 0.3127, ty: 0.3290) < 1e-9, "white de zero")
        check(ColorMath.whiteDE(x: 0.3148, y: 0.3168, tx: 0.3127, ty: 0.3290) > 4, "MacBook misread is clearly off")

        // Grades and 0.1 preset files
        let rec = Target.builtIns[0]
        check(HistoryEntry.grade(Reading(x: 0.3131, y: 0.3285, white: 98.6), against: rec) == .pass, "grade pass")
        check(HistoryEntry.grade(Reading(x: 0.3131, y: 0.3285, white: 120), against: rec) == .fail, "grade bright fail")
        let old = #"[{"name":"Old","x":0.31,"y":0.32,"white":120,"curve":"sRGB"}]"#
        let decoded = try? JSONDecoder().decode([Target].self, from: Data(old.utf8))
        check(decoded?.first?.nits == 120 && decoded?.first?.curve == .srgb, "decode 0.1 preset")

        check(HistoryEntry.grade(Reading(x: 0.3131, y: 0.3285, white: 108), against: rec) == .usable, "grade usable")

        // CSV quotes text fields and keeps one row per entry.
        let e = HistoryEntry(date: Date(timeIntervalSince1970: 0), display: "ASUS \"PA\"", kind: .quick, target: rec,
                             profile: nil, reading: Reading(x: 0.3131, y: 0.3285, white: 98.6), gray: nil, grade: .pass)
        check(e.csvRow.split(separator: ",", omittingEmptySubsequences: false).count == HistoryEntry.csvHeader.split(separator: ",").count, "csv columns")
        check(e.csvRow.contains("\"ASUS \"\"PA\"\"\"") && e.csvRow.hasSuffix("Pass"), "csv quoting")

        var evil = e; evil.display = "=HYPERLINK(1)"
        check(evil.csvRow.contains("\"'=HYPERLINK(1)\""), "csv formula guard")

        // .cal round trip keeps the header and scales channels.
        let cal = "CAL\n\nBEGIN_DATA_FORMAT\nRGB_I RGB_R RGB_G RGB_B\nEND_DATA_FORMAT\n\nNUMBER_OF_SETS 2\nBEGIN_DATA\n0.0 0.0 0.0 0.0\n1.0 1.0 0.9 0.8\nEND_DATA\n"
        let c1 = CalCurves(text: cal)?.scaled(0.5, 1, 1)
        check(c1?.rows.last == [1, 0.5, 0.9, 0.8], "cal scale")
        check(CalCurves(text: c1?.text ?? "")?.rows.count == 2, "cal round trip")

        print(failures == 0 ? "All parser tests passed" : "\(failures) failure(s)")
        exit(failures == 0 ? 0 : 1)
    }
}
