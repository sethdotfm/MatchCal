import SwiftUI
import UniformTypeIdentifiers

/// One monitor: what it's calibrated to, how it last checked out, and the buttons to change that.
struct DisplayView: View {
    @EnvironmentObject var m: Model
    let id: String
    @State private var showMore = false
    @State private var showAdvanced = false
    @State private var matchSource = ""
    @State private var matchMode = ""
    @State private var custom = Target(name: "", x: 0.3127, y: 0.3290, nits: 100, curve: .bt1886)
    @State private var confirmRevert = false

    var target: Target { m.target(id) }
    var installed: URL? { m.installedProfile(id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                targetCard
                calibrateCard
                checkCard
                profileCard
            }
            .padding(20)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onAppear {
            matchSource = m.displays.first { $0.id != id }?.id ?? ""
            matchMode = matchSource.isEmpty ? "" : m.mode(matchSource)
            custom = Target(name: "", x: target.x, y: target.y, nits: target.nits, curve: target.curve)
        }
        .confirmationDialog("Put \(m.label(id)) back on its factory profile?", isPresented: $confirmRevert) {
            Button("Revert to factory", role: .destructive) { m.revertToFactory(id) }
        } message: {
            Text("MatchCal's calibration stops applying to this monitor. The profile stays in the library, so you can install it again.")
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(m.label(id)).font(.largeTitle.bold())
                Text(statusLine).foregroundStyle(.secondary)
            }
            Spacer()
            if let e = m.latestEntry(id) {
                VStack(alignment: .trailing, spacing: 4) {
                    GradeBadge(grade: e.grade)
                    Text("Last check \(Fmt.date(e.date))").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var statusLine: String {
        guard let p = installed else { return "Not calibrated with MatchCal yet." }
        let info = m.readInfo(p)
        return "Calibrated to \(info?.target.name ?? "a custom target")" + (info.map { " on \(Fmt.date($0.created))" } ?? "") + "."
    }

    // MARK: Target

    private var targetCard: some View {
        Card(title: "1. Target", systemImage: "scope") {
            Hint("The standard this monitor should hit. Reference monitors in the studio use Rec.709 broadcast.")
            Picker("Target", selection: Binding(get: { target.name }, set: { n in m.update(id) { $0.target = n } })) {
                Section("Standards") { ForEach(Target.builtIns) { Text($0.name).tag($0.name) } }
                if !m.userTargets.isEmpty {
                    Section("Saved") { ForEach(m.userTargets) { Text($0.name).tag($0.name) } }
                }
            }
            .labelsHidden()
            .frame(maxWidth: 320)
            HStack(spacing: 18) {
                spec("White", target.whiteName)
                spec("Brightness", "\(Int(target.nits.rounded())) nits")
                spec("Tone curve", target.curve.short)
            }
            if !target.note.isEmpty { Hint(target.note) }

            DisclosureGroup("Match another screen or enter values", isExpanded: $showMore) {
                VStack(alignment: .leading, spacing: 14) {
                    matchScreen
                    Divider()
                    customValues
                }
                .padding(.top, 8)
            }
        }
    }

    private func spec(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k).font(.caption).foregroundStyle(.secondary)
            Text(v).font(.title3.weight(.medium))
        }
    }

    private var matchScreen: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Match another screen").font(.subheadline.bold())
            Hint("Measures another screen's white and brightness and saves them as a target. The sensor misreads some screens, the MacBook's XDR display among them, so prefer a standard when you can.")
            HStack {
                Picker("Screen", selection: $matchSource) {
                    ForEach(m.displays.filter { $0.id != id }) { Text($0.label).tag($0.id) }
                }
                .frame(maxWidth: 280)
                .onChange(of: matchSource) { matchMode = m.mode(matchSource) }
                Button("Measure") { m.measureScreen(matchSource, mode: matchMode, for: id) }
                    .disabled(m.busy || matchSource.isEmpty)
            }
            Picker("Its screen type", selection: $matchMode) {
                ForEach(m.modes) { Text($0.label).tag($0.id) }
            }
            .frame(maxWidth: 480)
        }
    }

    private var customValues: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Enter values").font(.subheadline.bold())
            HStack(spacing: 12) {
                num("White x", $custom.x, 4)
                num("y", $custom.y, 4)
                num("Nits", $custom.nits, 1)
            }
            Picker("Tone curve", selection: $custom.curve) {
                ForEach(ToneCurve.allCases) { Text($0.rawValue).tag($0) }
            }
            .frame(maxWidth: 360)
            HStack {
                TextField("Name, for example Edit bay 3", text: $custom.name).frame(maxWidth: 260)
                Button("Save and use") {
                    m.saveTarget(custom)
                    m.update(id) { $0.target = custom.name.trimmingCharacters(in: .whitespaces) }
                }
                .disabled(customInvalid)
            }
            if Target.builtIns.contains(where: { $0.name == custom.name }) {
                Hint("That name belongs to a standard. Pick another.")
            }
        }
    }

    private var customInvalid: Bool {
        let n = custom.name.trimmingCharacters(in: .whitespaces)
        return n.isEmpty || Target.builtIns.contains { $0.name == n }
            || !(0.2...0.5).contains(custom.x) || !(0.2...0.5).contains(custom.y) || !(10...1000).contains(custom.nits)
    }

    private func num(_ title: String, _ v: Binding<Double>, _ digits: Int) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            TextField(title, value: v, format: .number.precision(.fractionLength(digits))).frame(width: 72)
        }
    }

    // MARK: Calibrate

    private var calibrateCard: some View {
        Card(title: "2. Calibrate", systemImage: "slider.horizontal.3") {
            Hint("About 15 minutes. You'll need the sensor and the monitor's own menu buttons. MatchCal tells you what to do at each step.")
            Button {
                m.calibrate(id)
            } label: {
                Label("Calibrate to \(target.name)", systemImage: "play.fill").padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(m.busy || m.argyllMissing || m.sensorName == nil)
            if m.sensorName == nil && !m.argyllMissing {
                Hint("Plug in the sensor, then click the refresh button at the bottom of the sidebar.")
            }
            DisclosureGroup("Advanced", isExpanded: $showAdvanced) { advanced.padding(.top, 8) }
        }
    }

    private var advanced: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Screen type", selection: Binding(get: { m.mode(id) }, set: { v in m.update(id) { $0.mode = v } })) {
                ForEach(m.modes) { Text($0.label).tag($0.id) }
            }
            .frame(maxWidth: 520)
            Hint("Tells the sensor what kind of backlight this monitor has. The wrong type tints the result.")
            Picker("Method", selection: Binding(get: { m.settings(id).adjustOSD }, set: { v in m.update(id) { $0.adjustOSD = v } })) {
                Text("Adjust the monitor's menu first, then the Mac corrects the rest").tag(true)
                Text("Mac only, don't touch the monitor").tag(false)
            }
            .frame(maxWidth: 520)
            Hint("Adjusting the monitor first keeps gradients smoothest. Use Mac only when the monitor has no color controls.")
            HStack {
                Text("Correction file")
                Text(m.settings(id).ccmx.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "None")
                    .foregroundStyle(.secondary)
                Button("Choose…") { chooseCCMX() }
                if m.settings(id).ccmx != nil { Button("Clear") { m.update(id) { $0.ccmx = nil } } }
            }
            Hint("A .ccmx file corrects the sensor for one monitor model. Make one with a spectrophotometer, or download one for your sensor and monitor.")
        }
    }

    private func chooseCCMX() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [UTType(filenameExtension: "ccmx") ?? .data]
        if p.runModal() == .OK, let u = p.url { m.update(id) { $0.ccmx = u.path } }
    }

    // MARK: Check

    private var checkCard: some View {
        Card(title: "3. Check", systemImage: "checkmark.seal") {
            Hint("Measures the monitor as it is now and compares it with \(m.checkTarget(id).name). Run it after calibrating, and every few weeks to catch drift.")
            HStack {
                Button("Quick check") { m.quickCheck(id) }
                    .help("White and brightness. About a minute.")
                Button("Grayscale check") { m.grayCheck(id) }
                    .help("A ramp from black to white. A few minutes.")
                    .disabled(installed == nil)
            }
            .disabled(m.busy || m.argyllMissing || m.sensorName == nil)
            if let e = m.latestEntry(id) { ResultSummary(entry: e, compact: true) }
        }
    }

    // MARK: Profile

    private var profileCard: some View {
        Card(title: "Profile", systemImage: "doc.badge.gearshape") {
            if let p = installed {
                Text(p.deletingPathExtension().lastPathComponent).font(.callout.monospaced()).textSelection(.enabled)
                HStack {
                    Button("Show in library") { m.pane = .profiles }
                    Button("Revert to factory…") { confirmRevert = true }
                }
                .disabled(m.busy)
                Divider()
                TrimPanel(id: id)
            } else {
                Hint("No MatchCal profile installed. Calibrate, or install one from the profile library.")
                Button("Open profile library") { m.pane = .profiles }
            }
        }
    }
}

/// Live R, G and B trim on top of the installed calibration, for screens that measure right but look wrong.
struct TrimPanel: View {
    @EnvironmentObject var m: Model
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Visual trim").font(.subheadline.bold())
            if m.trimActive && m.trimDisplayID == id {
                slider("Red", $m.trimR, .red)
                slider("Green", $m.trimG, .green)
                slider("Blue", $m.trimB, .blue)
                Hint("Too warm or orange: lower Red. Too blue: lower Blue. Pink: lower Red and Blue a little. Green: lower Green.")
                HStack {
                    Button("Cancel") { m.resetTrim() }
                    Button("Save and install") { m.saveTrim() }.buttonStyle(.borderedProminent)
                }
            } else {
                Hint("If this monitor checks out but still looks different from the reference beside it, nudge it by eye. Changes show live.")
                Button("Start visual trim") { m.startTrim(id) }.disabled(m.busy || m.trimActive)
            }
            if let msg = m.trimMessage { Hint(msg) }
        }
    }

    private func slider(_ name: String, _ v: Binding<Double>, _ c: Color) -> some View {
        HStack {
            Text(name).frame(width: 46, alignment: .leading)
            Slider(value: v, in: 0.85...1.0).tint(c)
            Text(String(format: "%.1f%%", v.wrappedValue * 100))
                .font(.body.monospacedDigit()).frame(width: 56, alignment: .trailing)
            Stepper("", value: v, in: 0.85...1.0, step: 0.001).labelsHidden()
        }
    }
}

/// Verdict, a plain sentence, then the numbers.
struct ResultSummary: View {
    let entry: HistoryEntry
    var compact = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            GradeBadge(grade: entry.grade, small: compact)
            VStack(alignment: .leading, spacing: 4) {
                Text(sentence).fixedSize(horizontal: false, vertical: true)
                Text(numbers).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                if !compact {
                    Text("\(entry.kind.rawValue) · \(Fmt.date(entry.date)) · target \(entry.target.name)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    var sentence: String {
        var parts: [String] = []
        if let g = entry.gray {
            parts.append(g.avgDE < 1 ? "Grays track the target closely." : g.avgDE < 2 ? "Grays are close to the target." : "Grays are visibly off the target.")
        }
        if let de = entry.whiteDE {
            parts.append(de < 1 ? "White matches." : de < 2 ? "White is very close." : de < 4 ? "White is slightly tinted." : "White is clearly tinted.")
        }
        if let b = entry.brightnessError {
            parts.append(abs(b) <= 5 ? "Brightness is on target." : "Brightness is \(Int(abs(b).rounded()))% \(b < 0 ? "low" : "high").")
        }
        return parts.joined(separator: " ")
    }

    var numbers: String {
        var parts: [String] = []
        if let de = entry.whiteDE { parts.append(String(format: "white error %.1f", de)) }
        if let g = entry.gray { parts.append(String(format: "gray error avg %.1f, worst %.1f", g.avgDE, g.maxDE)) }
        if let r = entry.reading { parts.append(String(format: "%.1f of %.0f nits", r.white, entry.target.nits)) }
        return parts.joined(separator: " · ")
    }
}
