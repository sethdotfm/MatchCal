import SwiftUI

/// Full-pane view while Argyll runs: a step bar, plain instructions for whatever dispcal is
/// waiting on, the result when it finishes, and the raw log tucked away.
struct RunView: View {
    @EnvironmentObject var m: Model
    @State private var showLog = false
    @State private var keyText = ""
    @State private var confirmStop = false

    var screen: String { m.label(m.activeDisplay) }

    var steps: [String] {
        switch m.lastRun {
        case .calibrate: return m.settings(m.activeDisplay).adjustOSD
            ? ["Prepare", "Adjust monitor", "Measure", "Result"] : ["Prepare", "Measure", "Result"]
        case .install: return ["Install", "Result"]
        default: return ["Prepare", "Measure", "Result"]
        }
    }

    var stepIndex: Int {
        if m.phase == .finished { return steps.count - 1 }
        if m.lastRun == .install { return 0 }
        let adjusting: Set<Phase> = [.menu, .whiteAdjust, .brightAdjust, .blackAdjust]
        if adjusting.contains(m.phase) { return 1 }
        if m.progress != nil || (m.phase == .working && m.lastRun != .calibrate && m.liveCount == 0 && sensorPlaced) {
            return steps.count - 2
        }
        return 0
    }
    // Checks have no adjust step; once the sensor is placed they're measuring.
    private var sensorPlaced: Bool { m.sawPlacement }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { content }
                    .padding(20)
                    .frame(maxWidth: 760, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
            if showLog {
                Divider()
                technical.padding(.horizontal, 20).padding(.top, 10)
            }
            Divider()
            footer.padding(.horizontal, 20).padding(.vertical, 12)
        }
        .confirmationDialog("Stop now?", isPresented: $confirmStop) {
            Button("Stop", role: .destructive) { m.cancel() }
        } message: {
            Text("Nothing is changed on this monitor. You can start again any time.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(m.task ?? title).font(.title2.bold())
                if m.busy { ProgressView().controlSize(.small) }
            }
            HStack(spacing: 6) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    if i > 0 { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
                    Text(s)
                        .font(.callout.weight(i == stepIndex ? .semibold : .regular))
                        .foregroundStyle(i == stepIndex ? Color.accentColor : i < stepIndex ? Color.primary : Color.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(i == stepIndex ? Color.accentColor.opacity(0.12) : .clear, in: Capsule())
                }
            }
            if let t = m.runTarget, m.lastRun != .install {
                Text("Target: \(t.name), \(t.summary)").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var title: String {
        switch m.lastRun {
        case .calibrate: return "Calibration"
        case .install: return "Install"
        case .quick, .gray: return "Check"
        case .measure: return "Measure"
        case nil: return ""
        }
    }

    private var footer: some View {
        HStack {
            Button { showLog.toggle() } label: {
                Label("Technical details", systemImage: showLog ? "chevron.down" : "chevron.right")
            }
            .buttonStyle(.borderless)
            Spacer()
            if m.busy {
                Button("Stop", role: .destructive) { confirmStop = true }
            } else {
                Button("Done") { m.closeRun() }.keyboardShortcut(.cancelAction)
            }
        }
    }

    private var technical: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Send a key to Argyll").foregroundStyle(.secondary).font(.callout)
                TextField("Key", text: $keyText).frame(width: 50)
                    .onSubmit { m.send(keyText); keyText = "" }
                Button("Send") { m.send(keyText); keyText = "" }.disabled(!m.busy || keyText.isEmpty)
            }
            LogView().frame(height: 200)
        }
    }

    // MARK: Phase content

    @ViewBuilder private var content: some View {
        switch m.phase {
        case .idle, .working:
            if m.lastRun == .install {
                Step(title: "Installing", body: "Setting the new profile as this monitor's color profile in macOS.")
            } else if m.progress == nil && !sensorPlaced {
                Step(title: "Starting the sensor", body: "This takes a few seconds.")
            } else {
                Step(title: "Measuring \(screen)",
                     body: "Leave the sensor where it is and don't touch the screen or the monitor's buttons. The square under the sensor changes color as it goes.")
                if let p = m.progress { ProgressPanel(p: p) }
            }
        case .darkCal:
            Step(title: "Cover the sensor",
                 body: "Put the sensor face down on something dark and matte, like a mouse pad or a closed laptop lid. It takes a zero reading.")
            primary("The sensor is face down, continue")
        case .placeSensor:
            Step(title: "Hang the sensor on \(screen)",
                 body: "Place it over the white square in the middle of \(screen), flat against the glass. Hang the counterweight over the back of the screen.",
                 more: "Tilt the screen back a little so the sensor sits flat. Keep the cable pointing the same way on every monitor: the sensor reads LCDs slightly differently when rotated.")
            primary("The sensor is in place, continue")
        case .readFailed:
            Step(title: "The sensor couldn't get a reading",
                 body: "It has usually slipped or isn't flat on the glass. Center it on the square on \(screen) and try again.",
                 more: "If it keeps failing, stop, unplug the sensor and plug it back in, then start again.")
            primary("Try again")
        case .menu:
            AdjustMenu()
        case .whiteAdjust:
            WhiteCoach()
        case .brightAdjust:
            BrightCoach()
        case .blackAdjust:
            Step(title: "Black level", body: "LCD monitors don't need this step.")
            primary("Skip")
        case .finished:
            ResultPanel()
        }
    }

    private func primary(_ title: String) -> some View {
        Button(title) { m.continueKey() }.buttonStyle(.borderedProminent).controlSize(.large)
            .keyboardShortcut(.defaultAction)
    }
}

struct Step: View {
    let title: String
    let body_: String
    var more: String?
    init(title: String, body: String, more: String? = nil) { self.title = title; self.body_ = body; self.more = more }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.title3.bold())
            Text(body_).fixedSize(horizontal: false, vertical: true)
            if let more {
                DisclosureGroup("Why and more detail") { Hint(more).padding(.top, 4) }
                    .font(.callout)
            }
        }
    }
}

struct ProgressPanel: View {
    @EnvironmentObject var m: Model
    let p: Progress

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: p.fraction)
                HStack {
                    Text("Pass \(p.pass) of \(p.passes)" + (p.patches > 0 ? " · patch \(p.patch) of \(p.patches)" : ""))
                    Spacer()
                    Text(eta(now: ctx.date))
                }
                .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func eta(now: Date) -> String {
        guard let start = m.progressStart, p.fraction > 0.03 else { return "Estimating time…" }
        let elapsed = now.timeIntervalSince(start)
        let left = max(0, elapsed * (1 - p.fraction) / p.fraction)
        return left < 90 ? "About a minute left" : "About \(Int((left / 60).rounded())) min left"
    }
}

// MARK: Adjustment

/// dispcal's adjustment menu as two rows with status, plus "start calibration".
struct AdjustMenu: View {
    @EnvironmentObject var m: Model

    var body: some View {
        Step(title: "Adjust the monitor",
             body: "Set brightness first, then white. Each one changes the other a little, so check both again before you go on. Close is enough: the calibration fixes the rest.")
        VStack(spacing: 0) {
            row("Brightness", status: brightStatus, ok: brightOK, key: "3")
            Divider()
            row("White", status: whiteStatus, ok: whiteOK, key: "2")
        }
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        HStack {
            Button("Measure both again") { m.send("5") }
            Spacer()
            Button("Start calibration") { m.send("7") }
                .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
        }
    }

    var brightOK: Bool? { m.lastCheck?.brError.map { (-2...6).contains($0) } }
    var whiteOK: Bool? { m.lastCheck?.whiteDE.map { $0 < 2 } }
    var brightStatus: String {
        guard let c = m.lastCheck, let t = c.brTarget, let cur = c.brCurrent, let e = c.brError else { return "Not measured yet" }
        return String(format: "%.0f of %.0f nits (%@)", cur, t, Fmt.pct(e))
    }
    var whiteStatus: String {
        guard let de = m.lastCheck?.whiteDE else { return "Not measured yet" }
        return String(format: "Color error %.1f (under 2 is good)", de)
    }

    private func row(_ name: String, status: String, ok: Bool?, key: String) -> some View {
        HStack {
            Image(systemName: ok == true ? "checkmark.circle.fill" : ok == false ? "exclamationmark.circle.fill" : "circle.dashed")
                .foregroundStyle(ok == true ? .green : ok == false ? .orange : .secondary)
                .font(.title2)
            VStack(alignment: .leading) {
                Text(name).font(.headline)
                Text(status).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Adjust") { m.send(key) }
        }
        .padding(12)
    }
}

struct WhiteCoach: View {
    @EnvironmentObject var m: Model
    @AppStorage("lowerOnly", store: Env.defaults) private var lowerOnly = true

    var body: some View {
        Step(title: "White: the monitor's red, green and blue",
             body: "In the monitor's own menu, find the Red, Green and Blue gain (sometimes under Color temperature, User mode). Change each one the way MatchCal shows, a click or two at a time.",
             more: "Start with all three at the menu's neutral value, often 50 or 100. Raising a gain past neutral clips white: the reading stops changing while the rest of the picture keeps shifting, so MatchCal only asks you to lower gains. Turn this off below if your monitor's gains start low.")
        if let w = m.liveWhite {
            HStack(spacing: 12) {
                ForEach(lowerOnly ? GainHint.lowerOnly(w.hints) : w.hints, id: \.channel) { ChannelTile(h: $0) }
            }
            HStack(spacing: 20) {
                ErrorGauge(value: w.de, good: 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "Brightness %.0f nits", w.br))
                    DisclosureGroup("Numbers") {
                        VStack(alignment: .leading) {
                            if let tx = w.tx, let ty = w.ty { Text(String(format: "Target x %.4f  y %.4f", tx, ty)) }
                            Text(String(format: "Now    x %.4f  y %.4f", w.x, w.y))
                        }
                        .font(.callout.monospaced())
                    }
                }
            }
            LiveTag()
            continueButton(ok: w.de < 2, warn: "White is still off by \(String(format: "%.1f", w.de)). The calibration can fix this, at some cost to smooth gradients.")
        } else {
            Text("Waiting for the first reading…").foregroundStyle(.secondary)
        }
        Toggle("Only ask me to lower gains", isOn: $lowerOnly).font(.callout)
    }

    @ViewBuilder private func continueButton(ok: Bool, warn: String) -> some View {
        if ok {
            Button("Looks good, continue") { m.continueKey() }
                .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
        } else {
            Hint(warn)
            Button("Continue anyway") { m.continueKey() }
        }
    }
}

struct BrightCoach: View {
    @EnvironmentObject var m: Model

    var body: some View {
        Step(title: "Brightness: the monitor's backlight",
             body: "In the monitor's menu, change Brightness, not Contrast. Aim for the target or a little above it.",
             more: "The Mac can lower brightness later, but it can't raise it. If the monitor is at maximum and still short, pick a dimmer target for it, like sRGB web at 80 nits.")
        if let b = m.liveBright {
            let err = b.target.map { (b.current - $0) / $0 * 100 }
            HStack(spacing: 20) {
                Image(systemName: b.dir == .up ? "arrow.up" : b.dir == .down ? "arrow.down" : "checkmark")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(b.dir == .up || b.dir == .down ? Color.primary : Color.green)
                    .frame(width: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(b.dir == .up ? "Raise brightness" : b.dir == .down ? "Lower brightness" : "Brightness is right")
                        .font(.title3.bold())
                    Text(String(format: "%.0f nits now", b.current) + (b.target.map { String(format: ", target %.0f", $0) } ?? ""))
                        .font(.body.monospacedDigit())
                    if let err { Text(Fmt.pct(err)).foregroundStyle(.secondary).font(.callout.monospacedDigit()) }
                }
            }
            LiveTag()
            if let err, (-2...6).contains(err) {
                Button("Looks good, continue") { m.continueKey() }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            } else {
                Button("Continue anyway") { m.continueKey() }
            }
        } else {
            Text("Waiting for the first reading…").foregroundStyle(.secondary)
        }
    }
}

struct ChannelTile: View {
    let h: GainHint
    var color: Color { h.channel == "Red" ? .red : h.channel == "Green" ? .green : .blue }
    var action: String {
        if h.holdAtNeutral { return "Keep at neutral" }
        switch h.dir { case .up: return "Raise"; case .down: return "Lower"; case .ok: return "Leave" }
    }

    var body: some View {
        VStack(spacing: 6) {
            Text(h.channel).font(.headline).foregroundStyle(color)
            Image(systemName: h.dir == .up ? "arrow.up" : h.dir == .down ? "arrow.down" : "equal")
                .font(.system(size: h.strongest ? 34 : 26, weight: .bold))
                .foregroundStyle(h.dir == .ok ? Color.secondary : Color.primary)
            Text(action).font(.callout.weight(.medium))
            Text(h.strongest ? "Start here" : " ").font(.caption.bold()).foregroundStyle(.orange)
        }
        .frame(width: 130, height: 128)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(h.strongest ? Color.orange : .clear, lineWidth: 2))
        .accessibilityElement(children: .combine)
    }
}

struct ErrorGauge: View {
    let value: Double
    let good: Double
    var body: some View {
        let c: Color = value < good ? .green : value < good * 2 ? .orange : .red
        VStack(spacing: 0) {
            Text(String(format: "%.1f", value)).font(.system(size: 34, weight: .bold, design: .rounded)).foregroundStyle(c)
            Text("color error").font(.caption).foregroundStyle(.secondary)
            Text(String(format: "under %.0f is good", good)).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct LiveTag: View {
    @EnvironmentObject var m: Model
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(.red).frame(width: 7, height: 7).opacity(m.liveCount % 2 == 0 ? 1 : 0.4)
            Text("Live. Updates about once a second.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: Result

struct ResultPanel: View {
    @EnvironmentObject var m: Model

    var id: String { m.activeDisplay }

    var body: some View {
        switch m.lastRun {
        case .calibrate:
            if let icc = m.lastProfile {
                Step(title: "Calibration finished",
                     body: "The new profile isn't in use yet. Install it, and MatchCal checks the result straight away, so leave the sensor on the screen.")
                Text(icc.deletingPathExtension().lastPathComponent).font(.callout.monospaced()).foregroundStyle(.secondary)
                HStack {
                    Button("Install and check") { m.install(icc, on: id) { m.quickCheck(id) } }
                        .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                    Button("Install only") { m.install(icc, on: id) }
                }
            } else {
                stopped("Calibration stopped", "No profile was made. The monitor is as it was.")
            }
        case .install:
            if m.runOK == true {
                Step(title: "Installed", body: "\(m.label(id)) now uses the new profile.")
                Button("Run a quick check") { m.quickCheck(id) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            } else {
                stopped("Install failed", "macOS didn't accept the profile. Technical details below has the reason.")
            }
        case .quick, .gray:
            if let e = m.lastEntry {
                ResultSummary(entry: e)
                nextAfterCheck(e)
            } else {
                stopped("Check stopped", "No measurement was saved.")
            }
        case .measure:
            if let r = m.measured, let t = m.runTarget {
                Step(title: "Measured \(m.label(id))",
                     body: String(format: "White x %.4f, y %.4f at %.0f nits. Saved as the target \"%@\".", r.x, r.y, r.white, t.name))
            } else {
                stopped("Measurement stopped", "Nothing was saved.")
            }
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder private func nextAfterCheck(_ e: HistoryEntry) -> some View {
        switch e.grade {
        case .pass:
            Hint("Saved to check history. Move the sensor off the screen.")
        case .usable:
            Hint("Fine for most work. For a closer match, calibrate again, or use visual trim on the monitor's page.")
        case .fail:
            Hint("Calibrate this monitor again. If it fails again right after calibrating, check the screen type under Advanced.")
        }
    }

    private func stopped(_ title: String, _ body: String) -> some View {
        Step(title: title, body: body)
    }
}

struct LogView: View {
    @EnvironmentObject var m: Model
    var body: some View {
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
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .onChange(of: m.log) { proxy.scrollTo("end", anchor: .bottom) }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
    }
}
