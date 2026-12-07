import SwiftUI

struct RunView: View {
    @EnvironmentObject var m: Model
    @State private var showLog = false
    @State private var keyText = ""
    @State private var confirmStop = false

    var screen: String { m.name(m.activeDisplay) }

    var steps: [String] {
        switch m.lastRun {
        case .calibrate: return m.settings(m.activeDisplay).adjustOSD
            ? ["Prepare", "Adjust monitor", "Measure", "Install"] : ["Prepare", "Measure", "Install"]
        case .install: return ["Install", "Done"]
        default: return ["Prepare", "Measure", "Result"]
        }
    }

    var stepIndex: Int {
        if m.phase == .finished { return steps.count - 1 }
        if m.lastRun == .install { return 0 }
        let adjusting: Set<Phase> = [.menu, .whiteAdjust, .brightAdjust, .blackAdjust]
        if adjusting.contains(m.phase) { return 1 }
        if m.progress != nil || (m.phase == .working && m.lastRun != .calibrate && m.sawPlacement) { return steps.count - 2 }
        return 0
    }

    var working: Bool { m.busy && [.working, .whiteAdjust, .brightAdjust].contains(m.phase) }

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
        .confirmationDialog("Stop?", isPresented: $confirmStop) {
            Button("Stop", role: .destructive) { m.cancel() }
        } message: {
            Text("The monitor stays as it was.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(screen).font(.title2.bold())
                if working { ProgressView().controlSize(.small) }
                Spacer()
                if let t = m.runTarget, m.lastRun != .install {
                    Text("\(t.name) · \(t.summary)").font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 6) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    if i > 0 { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
                    HStack(spacing: 4) {
                        if i < stepIndex { Image(systemName: "checkmark").font(.caption.bold()) }
                        Text(s)
                    }
                    .font(.callout.weight(i == stepIndex ? .semibold : .regular))
                    .foregroundStyle(i == stepIndex ? Color.accentColor : i < stepIndex ? Color.primary : Color.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(i == stepIndex ? Color.accentColor.opacity(0.12) : .clear, in: Capsule())
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Button { showLog.toggle() } label: {
                Label("Argyll log", systemImage: showLog ? "chevron.down" : "chevron.right")
            }
            .buttonStyle(.borderless)
            Spacer()
            if m.busy {
                Button("Stop", role: .destructive) { confirmStop = true }
            } else if m.lastRun == .calibrate && m.lastProfile != nil {
                Button("Close without installing") { m.closeRun() }
            } else {
                Button("Close") { m.closeRun() }.keyboardShortcut(.cancelAction)
            }
        }
    }

    private var technical: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Key", text: $keyText).frame(width: 50)
                    .onSubmit { m.send(keyText); keyText = "" }
                Button("Send key") { m.send(keyText); keyText = "" }.disabled(!m.busy || keyText.isEmpty)
            }
            LogView().frame(height: 200)
        }
    }

    @ViewBuilder private var content: some View {
        switch m.phase {
        case .idle, .working:
            if m.lastRun == .install {
                Step(title: "Installing the profile")
            } else if m.progress == nil && !m.sawPlacement {
                Step(title: "Starting the sensor")
            } else {
                Step(title: "Measuring", body: "Do not touch the sensor, the screen or the monitor buttons.")
                if let p = m.progress { ProgressPanel(p: p) }
            }
        case .darkCal:
            Step(title: "Cover the sensor",
                 body: "Remove the cap. Put the sensor face down on a dark, matte surface.",
                 more: "The sensor measures darkness for some seconds to set its zero point.")
            primary("Continue")
        case .placeSensor:
            SensorPlacement()
            Step(title: "Put the sensor on \(screen)",
                 body: "Put it on the white square, flat against the glass. Hang the weight behind the screen.",
                 more: "Tilt the screen back a little. Keep the cable in the same direction on all monitors. The sensor reads LCD screens differently when you turn it.")
            primary("Continue")
        case .readFailed:
            Label("No reading", systemImage: "exclamationmark.triangle.fill")
                .font(.title3.bold()).foregroundStyle(.orange)
            SensorPlacement()
            Step(body: "Put the sensor in the center of the square on \(screen), flat against the glass.",
                 more: "If it fails again: stop, disconnect the sensor, connect it again, then start again.")
            primary("Try again")
        case .menu:
            AdjustMenu()
        case .whiteAdjust:
            WhiteCoach()
        case .brightAdjust:
            BrightCoach()
        case .blackAdjust:
            Step(title: "Black level", body: "LCD monitors do not need this step.")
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
    var title: String?
    var text: String?
    var more: String?
    init(title: String? = nil, body: String? = nil, more: String? = nil) { self.title = title; self.text = body; self.more = more }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.title3.bold()) }
            if let text { Text(text).fixedSize(horizontal: false, vertical: true) }
            if let more {
                DisclosureGroup("More") { Hint(more).padding(.top, 4) }.font(.callout)
            }
        }
    }
}

/// Sensor on a screen, with the counterweight behind.
struct SensorPlacement: View {
    var body: some View {
        HStack(alignment: .bottom, spacing: 32) {
            figure("Front") {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).stroke(.secondary, lineWidth: 2).frame(width: 150, height: 92)
                    Rectangle().fill(.white).frame(width: 40, height: 40)
                    Circle().fill(.gray).frame(width: 30, height: 30).overlay(Circle().stroke(.black.opacity(0.5), lineWidth: 2))
                    Rectangle().fill(.secondary).frame(width: 2, height: 31).offset(y: -30.5)
                }
            }
            figure("Side") {
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(.secondary).frame(width: 6, height: 92).offset(x: 12)
                    RoundedRectangle(cornerRadius: 3).fill(.gray).frame(width: 10, height: 26).offset(x: 2, y: 33)
                    Rectangle().fill(.secondary).frame(width: 22, height: 2).offset(x: 6, y: 0)
                    RoundedRectangle(cornerRadius: 3).fill(.gray).frame(width: 8, height: 18).offset(x: 26, y: 2)
                }
                .frame(width: 40, height: 92, alignment: .topLeading)
            }
        }
        .accessibilityHidden(true)
    }

    private func figure<V: View>(_ name: String, @ViewBuilder _ v: () -> V) -> some View {
        VStack(spacing: 6) {
            v()
            Text(name).font(.caption).foregroundStyle(.secondary)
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
                    Text("Round \(p.pass) of \(p.passes)" + (p.patches > 0 ? " · color \(p.patch) of \(p.patches)" : ""))
                    Spacer()
                    Text(eta(now: ctx.date))
                }
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    private func eta(now: Date) -> String {
        guard let start = m.progressStart, p.fraction > 0.03 else { return "Calculating time" }
        let left = max(0, now.timeIntervalSince(start) * (1 - p.fraction) / p.fraction)
        return left < 90 ? "1 min" : "\(Int((left / 60).rounded())) min"
    }
}

// MARK: Adjustment

struct AdjustMenu: View {
    @EnvironmentObject var m: Model

    var brightOK: Bool? { m.lastCheck?.brError.map { Tolerance.brightnessAdjust.contains($0) } }
    var whiteOK: Bool? { m.lastCheck?.whiteDE.map { $0 < Tolerance.whiteDE } }
    var allOK: Bool { brightOK == true && whiteOK == true }

    var body: some View {
        Step(title: "Adjust the monitor", body: "Do brightness first, then white. Then measure both again.")
        VStack(spacing: 0) {
            row("Brightness", status: brightStatus, ok: brightOK, key: "3")
            Divider().padding(.leading, 48)
            row("White", status: whiteStatus, ok: whiteOK, key: "2")
        }
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        HStack {
            Button("Measure both") { m.send("5") }
            Spacer()
            if allOK {
                Button("Start calibration") { m.send("7") }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            } else {
                Button("Start calibration anyway") { m.send("7") }
            }
        }
    }

    var brightStatus: String {
        guard let c = m.lastCheck, let t = c.brTarget, let cur = c.brCurrent, let e = c.brError else { return "Not measured" }
        return String(format: "%.0f of %.0f nits, %@", cur, t, Fmt.pct(e))
    }
    var whiteStatus: String {
        guard let de = m.lastCheck?.whiteDE else { return "Not measured" }
        return String(format: "Color error %.1f, goal less than %.0f", de, Tolerance.whiteDE)
    }

    private func row(_ name: String, status: String, ok: Bool?, key: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: ok == true ? "checkmark.circle.fill" : ok == false ? "exclamationmark.circle.fill" : "circle.dashed")
                .foregroundStyle(ok == true ? .green : ok == false ? .orange : .secondary)
                .font(.title2).frame(width: 24)
            VStack(alignment: .leading) {
                Text(name).font(.headline)
                Text(status).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer()
            if ok == true {
                Button("Adjust again") { m.send(key) }
            } else {
                Button("Adjust") { m.send(key) }.buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
    }
}

struct WhiteCoach: View {
    @EnvironmentObject var m: Model
    @AppStorage("lowerOnly", store: Env.defaults) private var lowerOnly = true

    var body: some View {
        Step(title: "White",
             body: "Open the monitor menu. Find the red, green and blue gain. Change each one as shown, one or two steps at a time.",
             more: "Start with all three at the neutral value, usually 50 or 100. A gain above neutral cuts off white: the reading stops but the picture keeps changing. Thus MatchCal only tells you to decrease gains.")
        if let w = m.liveWhite {
            HStack(alignment: .top, spacing: 12) {
                ForEach(lowerOnly ? GainHint.lowerOnly(w.hints) : w.hints, id: \.channel) { ChannelTile(h: $0) }
            }
            HStack(alignment: .center, spacing: 24) {
                ErrorGauge(value: w.de, goal: Tolerance.whiteDE)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "%.0f nits", w.br)).monospacedDigit()
                    if let tx = w.tx, let ty = w.ty {
                        Text(String(format: "x %.4f  y %.4f\ngoal x %.4f  y %.4f", w.x, w.y, tx, ty))
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
            LiveTag()
            if w.de < Tolerance.whiteDE {
                Button("Done") { m.continueKey() }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            } else {
                Button("Stop adjusting") { m.continueKey() }
            }
        } else {
            Text("Waiting for a reading").foregroundStyle(.secondary)
        }
        Toggle("Only decrease gains (safer)", isOn: $lowerOnly).font(.callout)
    }
}

struct BrightCoach: View {
    @EnvironmentObject var m: Model

    var body: some View {
        Step(title: "Brightness",
             body: "Open the monitor menu. Change Brightness, not Contrast.",
             more: "Set it to the goal or a little higher. The Mac can decrease brightness, but it cannot increase it. If the monitor is at maximum and still too dark, use a target with fewer nits.")
        if let b = m.liveBright {
            let err = b.target.map { (b.current - $0) / $0 * 100 }
            let ok = err.map { Tolerance.brightnessAdjust.contains($0) } ?? false
            HStack(spacing: 20) {
                Image(systemName: ok ? "checkmark" : b.dir == .up ? "arrow.up" : "arrow.down")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(ok ? Color.green : Color.primary)
                    .frame(width: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ok ? "Correct" : b.dir == .up ? "Increase" : "Decrease").font(.title3.bold())
                    Text(String(format: "%.0f nits", b.current)).font(.title3.monospacedDigit())
                    if let t = b.target {
                        Text(String(format: "goal %.0f to %.0f nits", t * (1 + Tolerance.brightnessAdjust.lowerBound / 100),
                                    t * (1 + Tolerance.brightnessAdjust.upperBound / 100)))
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            LiveTag()
            if ok {
                Button("Done") { m.continueKey() }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            } else {
                Button("Stop adjusting") { m.continueKey() }
            }
        } else {
            Text("Waiting for a reading").foregroundStyle(.secondary)
        }
    }
}

struct ChannelTile: View {
    let h: GainHint
    var color: Color { h.channel == "Red" ? .red : h.channel == "Green" ? .green : .blue }
    var action: String {
        if h.holdAtNeutral { return "Do not change" }
        switch h.dir { case .up: return "Increase"; case .down: return "Decrease"; case .ok: return "Correct" }
    }

    var body: some View {
        VStack(spacing: 8) {
            Text(h.channel).font(.headline).foregroundStyle(color)
            Image(systemName: h.dir == .up ? "arrow.up" : h.dir == .down ? "arrow.down" : "equal")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(h.dir == .ok ? Color.secondary : Color.primary)
                .frame(height: 36)
            Text(action).font(.callout.weight(.medium))
            Text("First").font(.caption.bold()).foregroundStyle(.orange).opacity(h.strongest ? 1 : 0)
        }
        .padding(.top, 14)
        .frame(width: 130, height: 132, alignment: .top)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(h.strongest ? Color.orange : .clear, lineWidth: 2))
        .accessibilityElement(children: .combine)
    }
}

struct ErrorGauge: View {
    let value: Double
    let goal: Double
    var body: some View {
        let c: Color = value < goal ? .green : value < goal * 2 ? .orange : .red
        VStack(spacing: 0) {
            Text(String(format: "%.1f", value)).font(.system(size: 34, weight: .bold, design: .rounded)).foregroundStyle(c)
            Text(String(format: "color error, goal < %.0f", goal)).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct LiveTag: View {
    @EnvironmentObject var m: Model
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(.green).frame(width: 7, height: 7).opacity(m.liveCount % 2 == 0 ? 1 : 0.3)
            Text("Live").font(.caption).foregroundStyle(.secondary)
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
                Step(title: "Install the new profile",
                     body: "The new profile is not in use yet. Keep the sensor on the screen. MatchCal checks the monitor after it installs the profile.")
                Text("New profile · \(m.readInfo(icc).map { Fmt.date($0.created) } ?? icc.lastPathComponent)")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Install and check") { m.install(icc, on: id) { m.quickCheck(id) } }
                        .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                    Button("Install only") { m.install(icc, on: id) }
                }
            } else {
                failed("Calibration stopped", "No profile. The monitor did not change.")
            }
        case .install:
            if m.runOK == true {
                Label("Installed", systemImage: "checkmark.circle.fill").font(.title3.bold()).foregroundStyle(.green)
                Button("Quick check") { m.quickCheck(id) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            } else {
                failed("Install failed", "macOS did not accept the profile. Open the Argyll log for the cause.")
            }
        case .quick, .gray:
            if let e = m.lastEntry {
                ResultSummary(entry: e)
                Hint(next(e.grade))
            } else {
                failed("Check stopped", "No result.")
            }
        case .measure:
            if let r = m.measured, let t = m.runTarget {
                Label("Saved as \"\(t.name)\"", systemImage: "checkmark.circle.fill").font(.title3.bold()).foregroundStyle(.green)
                Text(String(format: "x %.4f  y %.4f  %.0f nits", r.x, r.y, r.white)).font(.callout.monospaced())
            } else {
                failed("Measurement stopped", "No result.")
            }
        case nil:
            EmptyView()
        }
    }

    private func next(_ g: Grade) -> String {
        switch g {
        case .pass: return "Remove the sensor."
        case .usable: return "Satisfactory for most work. For a closer result, calibrate again or fine-tune by eye."
        case .fail: return "Calibrate again. If it fails again, check the screen type in Advanced."
        }
    }

    @ViewBuilder private func failed(_ title: String, _ body: String) -> some View {
        Label(title, systemImage: "xmark.octagon.fill").font(.title3.bold()).foregroundStyle(.red)
        Text(body)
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
