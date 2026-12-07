import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: Model?
    // Closing the window must quit, so a running dispcal can't be left behind.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { model?.shutdown() }
    }
}

@main
struct MatchCalApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = Model()

    init() {
        // Needed when launched as a bare executable rather than from the .app bundle.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("MatchCal") {
            ContentView().environmentObject(model)
                .frame(minWidth: 1100, minHeight: 760)
                .onAppear { delegate.model = model }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var m: Model
    @State private var keyText = ""

    var busy: Bool { m.task != nil }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    referenceBox
                    targetBox
                    trimBox
                }
                .padding(.trailing, 4)
            }
            .frame(width: 520)

            VStack(alignment: .leading, spacing: 10) {
                CoachView()
                Text("Argyll output").font(.headline).padding(.top, 4)
                manualKeys
                logView.frame(maxHeight: .infinity)
            }
        }
        .padding()
    }

    // MARK: Left column

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            if m.argyllMissing {
                Text("ArgyllCMS not found. Install it with: brew install argyll-cms").foregroundStyle(.red)
            }
            HStack {
                Picker("Instrument", selection: $m.instrument) {
                    ForEach(m.instruments) { Text($0.label).tag($0.id) }
                }
                Button("Refresh devices") { m.refresh() }.disabled(busy)
                Button("Restore screens") { m.restoreScreens() }
                    .help("Puts every display back on its installed profile. Use it if a screen goes black or gray.")
            }
        }
    }

    private var referenceBox: some View {
        GroupBox("1. Reference: the screen everything should match") {
            VStack(alignment: .leading, spacing: 8) {
                displayPicker($m.refDisplay)
                modePicker($m.refMode)
                HStack {
                    Button("Measure reference") { m.measureReference() }
                        .buttonStyle(.borderedProminent).disabled(busy)
                    Text("Fills in the values below.").foregroundStyle(.secondary).font(.callout)
                }
                HStack(spacing: 10) {
                    numField("x", $m.refX, 4)
                    numField("y", $m.refY, 4)
                    numField("cd/m²", $m.refWhite, 1)
                }
                if let b = m.refBlack {
                    Text(String(format: "Black %.3f cd/m²", b)).foregroundStyle(.secondary).font(.callout)
                }
                Picker("Tone curve", selection: $m.curve) {
                    ForEach(ToneCurve.allCases) { Text($0.rawValue).tag($0) }
                }
                HStack {
                    Menu("Load preset") {
                        ForEach(m.presets) { p in Button(p.name) { m.apply(p) } }
                    }
                    .frame(width: 120)
                    .disabled(m.presets.isEmpty)
                    TextField("Preset name", text: $m.presetName)
                    Button("Save preset") { m.savePreset() }
                        .disabled(m.presetName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(6)
        }
    }

    private var targetBox: some View {
        GroupBox("2. Target: the screen to calibrate") {
            VStack(alignment: .leading, spacing: 8) {
                displayPicker($m.targetDisplay)
                modePicker($m.targetMode)
                TextField("Profile name", text: $m.profileName)
                Picker("White point", selection: $m.adjustOSD) {
                    Text("Monitor menu first, then software").tag(true)
                    Text("Software only (Mac output)").tag(false)
                }
                Text(m.adjustOSD
                     ? "You set the monitor's RGB gain and brightness with live guidance, then the Mac's output LUT corrects what's left. Keeps the smoothest gradients."
                     : "The Mac's output LUT does all of the correction, in steps far finer than the monitor menu. Large corrections cost some gradient smoothness.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Calibrate & profile") { m.calibrateTarget() }
                        .buttonStyle(.borderedProminent).disabled(busy || m.targetDisplay.isEmpty)
                    Button("Install") { m.installProfile() }.disabled(busy || m.lastProfile == nil)
                    Button("Verify") { m.verifyTarget() }.disabled(busy)
                    Button("Show files") { m.openFolder() }
                }
                if let t = m.targetReading { comparison(t) }
            }
            .padding(6)
        }
    }

    private var trimBox: some View {
        GroupBox("3. Visual trim (optional)") {
            VStack(alignment: .leading, spacing: 8) {
                Text("For when the screens measure the same but still look different side by side. The sliders turn each channel down in the Mac's output, live, on top of the installed profile.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !m.trimActive {
                    Button("Start trim") { m.startTrim() }
                        .disabled(busy || m.installedProfile == nil)
                    if m.installedProfile == nil {
                        Text("Calibrate and install a profile first.").font(.callout).foregroundStyle(.secondary)
                    }
                } else {
                    trimSlider("Red", $m.trimR, .red)
                    trimSlider("Green", $m.trimG, .green)
                    trimSlider("Blue", $m.trimB, .blue)
                    Text("Too warm: lower Red. Too cool: lower Blue. Magenta: lower Red and Blue a little. Green: lower Green.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Reset") { m.resetTrim() }
                        Button("Save trimmed profile") { m.saveTrim() }.buttonStyle(.borderedProminent)
                        Button("Install trimmed") { m.installTrimmed() }.disabled(m.trimmedProfile == nil || busy)
                    }
                }
                if let msg = m.trimMessage {
                    Text(msg).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(6)
        }
    }

    private func trimSlider(_ name: String, _ v: Binding<Double>, _ c: Color) -> some View {
        HStack {
            Text(name).frame(width: 46, alignment: .leading)
            Slider(value: v, in: 0.85...1.0).tint(c)
            Text(String(format: "%.1f%%", v.wrappedValue * 100))
                .font(.system(.body, design: .monospaced)).frame(width: 64, alignment: .trailing)
            Stepper("", value: v, in: 0.85...1.0, step: 0.001).labelsHidden()
        }
    }

    private func displayPicker(_ sel: Binding<String>) -> some View {
        Picker("Display", selection: sel) {
            ForEach(m.displays) { Text($0.label).tag($0.id) }
        }
    }

    private func modePicker(_ sel: Binding<String>) -> some View {
        Picker("Sensor mode", selection: sel) {
            ForEach(m.modes) { Text($0.label).tag($0.id) }
        }
    }

    private func numField(_ title: String, _ v: Binding<Double>, _ digits: Int) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            TextField(title, value: v, format: .number.precision(.fractionLength(digits))).frame(width: 76)
        }
    }

    private func comparison(_ t: Reading) -> some View {
        let dxy = ((t.x - m.refX) * (t.x - m.refX) + (t.y - m.refY) * (t.y - m.refY)).squareRoot()
        let dl = (t.white - m.refWhite) / m.refWhite * 100
        return VStack(alignment: .leading, spacing: 2) {
            Text(String(format: "Target     x %.4f  y %.4f  %6.1f cd/m²", t.x, t.y, t.white))
            Text(String(format: "Reference  x %.4f  y %.4f  %6.1f cd/m²", m.refX, m.refY, m.refWhite))
            Text(String(format: "Difference Δxy %.4f   brightness %+.1f%%", dxy, dl)).bold()
        }
        .font(.system(.callout, design: .monospaced))
    }

    // MARK: Right column

    private var manualKeys: some View {
        HStack {
            Text("Manual keys").foregroundStyle(.secondary).font(.callout)
            TextField("Key", text: $keyText).frame(width: 50)
                .onSubmit { m.send(keyText); keyText = "" }
            Button("Send") { m.send(keyText); keyText = "" }.disabled(!busy || keyText.isEmpty)
            Spacer()
            Button("Cancel run", role: .destructive) { m.cancel() }.disabled(!busy)
        }
    }

    private var logView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(m.log.suffix(500).joined(separator: "\n"))
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(6)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .border(Color.secondary.opacity(0.3))
            .onChange(of: m.log) { proxy.scrollTo("end", anchor: .bottom) }
        }
    }
}

/// Plain-language instructions for whatever dispcal is waiting on.
struct CoachView: View {
    @EnvironmentObject var m: Model
    @AppStorage("lowerOnly") private var lowerOnly = true

    var screen: String { m.label(m.activeDisplay) }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        } label: {
            HStack {
                Text("What to do now").font(.headline)
                if let t = m.task { ProgressView().controlSize(.small); Text(t).foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch m.phase {
        case .idle:
            step("Get ready",
                 "Turn off True Tone, Night Shift and auto-brightness on the Mac. Put each monitor in a user or custom mode where RGB gain is adjustable, and turn off dynamic contrast and eco modes. Let the screens warm up for 30 minutes.",
                 "Then pick the reference screen on the left and click Measure reference.")
            step("Handling the SpyderX",
                 "Pick the sensor mode that matches each screen's backlight; the wrong mode tints the result. Hang the sensor the same way up on every screen (it reads LCDs differently when rotated), and let it sit on the screen for 10 to 15 minutes before the first reading so its black level settles.")
        case .darkCal:
            step("Dark reading",
                 "The SpyderX needs a zero reading. Put it face down on something dark and matte: a closed laptop lid, a mouse pad, or the desk with your hand cupped over it.")
            continueButton("Sensor is face down, continue")
        case .placeSensor:
            step("Place the sensor on \(screen)",
                 "Hang it over the test square in the middle of \(screen). Tilt the screen back slightly so the sensor sits flat against the glass, and move the counterweight behind the screen.")
            continueButton("Sensor is in place, continue")
        case .readFailed:
            step("The sensor couldn't get a reading",
                 "Usually it has slipped or isn't flat on the glass. Check that it's centered on the test square on \(screen) and sitting flat, then retry. If it keeps failing, unplug and replug the SpyderX and start the step again.")
            HStack {
                continueButton("Retry the reading")
                Button("Give up", role: .destructive) { m.cancel() }
            }
        case .menu:
            step("Adjust the monitor",
                 "Brightness first, then white point: on this kind of panel the backlight level shifts the color, and the gains shift the brightness. Go back and forth once or twice, then click Update result. Close is enough. The calibration step fixes the rest.")
            if let c = m.lastCheck { checkSummary(c) }
            HStack {
                Button("1. Brightness") { m.send("3") }
                Button("2. White point") { m.send("2") }
                Button("Update result") { m.send("5") }
            }
            Button("4. Done adjusting, start calibration") { m.send("7") }.buttonStyle(.borderedProminent)
        case .whiteAdjust:
            whiteCoach
        case .brightAdjust:
            brightCoach
        case .blackAdjust:
            step("Black level", "LCD monitors don't need this step.")
            continueButton("Skip")
        case .working:
            step("Measuring",
                 "Leave the sensor where it is and don't touch the screen or the monitor controls. The test square changes color as it goes.")
            if let p = m.progress { progressView(p) }
        case .finished:
            step("Finished", nextHint)
        }
    }

    private var nextHint: String {
        if m.trimActive { return "Trim is live. Save it when the screens look right." }
        switch m.lastRun {
        case .reference:
            return "Check the values on the left. Next, move the sensor to the target screen and click Calibrate & profile."
        case .calibrate:
            return m.lastProfile != nil
                ? "Calibration done. Click Install to apply the profile to \(m.label(m.targetDisplay))."
                : "Calibration ended without a profile. Check the Argyll output for the reason."
        case .install:
            return "Installed. Click Verify to measure the result, or use Visual trim if the screens still look different."
        case .verify:
            return "Compare the numbers under Target. Δxy under about 0.003 and brightness within a few percent is a close match."
        case nil:
            return ""
        }
    }

    private func checkSummary(_ c: CheckResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Last check").font(.headline)
            HStack(spacing: 18) {
                if let de = c.whiteDE { deBadge(de) }
                VStack(alignment: .leading, spacing: 2) {
                    if let t = c.brTarget, let cur = c.brCurrent, let e = c.brError {
                        Text(String(format: "Brightness %.1f of %.1f cd/m²  (%+.1f%%)", cur, t, e))
                    }
                    if let x = c.x, let y = c.y { Text(String(format: "White x %.4f  y %.4f", x, y)) }
                }
                .font(.system(.callout, design: .monospaced))
            }
        }
        .padding(8)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func progressView(_ p: Progress) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: p.fraction)
                HStack {
                    Text("Pass \(p.pass) of \(p.passes)" + (p.patches > 0 ? " · patch \(p.patch) of \(p.patches)" : ""))
                    Spacer()
                    Text(eta(p, now: ctx.date))
                }
                .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func eta(_ p: Progress, now: Date) -> String {
        guard let start = m.progressStart, p.fraction > 0.03 else { return "Estimating time…" }
        let elapsed = now.timeIntervalSince(start)
        let left = max(0, elapsed * (1 - p.fraction) / p.fraction)
        return left < 90 ? "About a minute left" : "About \(Int((left / 60).rounded())) min left"
    }

    private var liveTag: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            Text("Live · reading \(m.liveCount). Updates by itself about once a second.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func step(_ title: String, _ body: String, _ extra: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.title3).bold()
            Text(body).fixedSize(horizontal: false, vertical: true)
            if let extra { Text(extra).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func continueButton(_ title: String) -> some View {
        Button(title) { m.continueKey() }.buttonStyle(.borderedProminent).controlSize(.large)
    }

    @ViewBuilder private var whiteCoach: some View {
        step("White point: monitor RGB gain",
             "Open the monitor's on-screen menu and find the Red, Green and Blue gain controls. Start with all three at the monitor's neutral setting (often 50 or 100). Move each one the way its arrow points, a click or two at a time, and wait a second for the reading to update. Start with the channel marked \"biggest effect\".",
             "Gains above neutral clip white: the reading stops changing while the rest of the screen keeps shifting color. Under about 2 is close enough; the calibration step corrects the rest in software.")
        Toggle("Only lower gains, never raise past neutral", isOn: $lowerOnly)
        if let w = m.liveWhite {
            HStack(spacing: 10) {
                ForEach(lowerOnly ? GainHint.lowerOnly(w.hints) : w.hints, id: \.channel) { h in channelTile(h) }
            }
            HStack(spacing: 18) {
                deBadge(w.de)
                VStack(alignment: .leading) {
                    if let tx = w.tx, let ty = w.ty {
                        Text(String(format: "Target  x %.4f  y %.4f", tx, ty))
                    }
                    Text(String(format: "Now     x %.4f  y %.4f", w.x, w.y))
                    Text(String(format: "Brightness %.1f cd/m²", w.br)).foregroundStyle(.secondary)
                }
                .font(.system(.callout, design: .monospaced))
            }
            liveTag
        } else {
            Text("Waiting for the first reading…").foregroundStyle(.secondary)
        }
        continueButton("White point is close enough")
    }

    @ViewBuilder private var brightCoach: some View {
        step("Brightness: monitor backlight",
             "In the monitor's menu, change Brightness (the backlight), not Contrast. Aim at the target or a few percent above it: software can lower brightness later but can't raise it. If it's at maximum and still short, the target is brighter than this monitor can go: lower the reference screen's brightness and measure it again.")
        if let b = m.liveBright {
            HStack(spacing: 18) {
                arrow(b.dir, big: true)
                VStack(alignment: .leading) {
                    if let t = b.target { Text(String(format: "Target %.1f cd/m²", t)) }
                    Text(String(format: "Now    %.1f cd/m²", b.current)).bold()
                    if let t = b.target, t > 0 {
                        Text(String(format: "%+.1f%%", (b.current - t) / t * 100)).foregroundStyle(.secondary)
                    }
                }
                .font(.system(.title3, design: .monospaced))
            }
            liveTag
        } else {
            Text("Waiting for the first reading…").foregroundStyle(.secondary)
        }
        continueButton("Brightness is close enough")
    }

    private func channelTile(_ h: GainHint) -> some View {
        let color: Color = h.channel == "Red" ? .red : h.channel == "Green" ? .green : .blue
        return VStack(spacing: 4) {
            Text(h.channel).bold().foregroundStyle(color)
            arrow(h.dir, big: h.strongest)
            Text(h.holdAtNeutral ? "keep at neutral" : h.dir == .up ? "raise" : h.dir == .down ? "lower" : "leave")
                .font(.callout)
            Text(h.strongest ? "biggest effect" : " ").font(.caption).foregroundStyle(.orange)
        }
        .frame(width: 110, height: 110)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(h.strongest ? .orange : .clear, lineWidth: 2))
    }

    private func arrow(_ d: GainHint.Dir?, big: Bool) -> some View {
        let name = d == .up ? "arrow.up.circle.fill" : d == .down ? "arrow.down.circle.fill" : "checkmark.circle.fill"
        return Image(systemName: name)
            .font(.system(size: big ? 34 : 24))
            .foregroundStyle(d == .up || d == .down ? Color.primary : Color.green)
    }

    private func deBadge(_ de: Double) -> some View {
        let c: Color = de < 2 ? .green : de < 4 ? .orange : .red
        return VStack {
            Text(String(format: "%.1f", de)).font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(c)
            Text("ΔE · under 2 is fine").font(.caption).foregroundStyle(.secondary)
        }
    }
}
