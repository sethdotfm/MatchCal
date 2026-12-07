import SwiftUI
import UniformTypeIdentifiers

struct DisplayView: View {
    @EnvironmentObject var m: Model
    let id: String
    @State private var showMore = Env.demoScene == "expanded"
    @State private var showAdvanced = Env.demoScene == "expanded"
    @State private var matchSource = ""
    @State private var matchMode = ""
    @State private var custom = Target(name: "", x: 0.3127, y: 0.3290, nits: 100, curve: .bt1886)
    @State private var confirmRevert = false
    @State private var preflight = Env.demoScene == "preflight"

    var target: Target { m.target(id) }
    var installed: URL? { m.installedProfile(id) }
    var status: Model.Status { m.status(id) }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    targetCard
                    calibrateCard
                    checkCard(scroll)
                    profileCard.id("profile")
                }
                .padding(20)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onAppear { if Env.demoScene == "trim" { scroll.scrollTo("profile", anchor: .bottom) } }
        }
        .onAppear {
            matchSource = m.displays.first { $0.id != id }?.id ?? ""
            matchMode = matchSource.isEmpty ? "" : m.mode(matchSource)
            custom = Target(name: "", x: target.x, y: target.y, nits: target.nits, curve: target.curve)
        }
        .sheet(isPresented: $preflight) {
            Preflight(builtIn: m.isBuiltIn(id), adjustOSD: m.settings(id).adjustOSD) {
                preflight = false
                m.calibrate(id)
            } cancel: { preflight = false }
        }
        .confirmationDialog("Revert \(m.label(id)) to the factory profile?", isPresented: $confirmRevert) {
            Button("Revert", role: .destructive) { m.revertToFactory(id) }
        } message: {
            Text("The MatchCal profile stays in the library.")
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(m.name(id)).font(.largeTitle.bold())
                if let p = installed {
                    let info = m.readInfo(p)
                    Text("\(info?.target.name ?? "Custom target") · \(info.map { Fmt.date($0.created) } ?? p.lastPathComponent)")
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            StatusBadge(status: status)
        }
    }

    // MARK: Target

    private var targetCard: some View {
        Card(title: "Target", systemImage: "scope") {
            Picker("Target", selection: Binding(get: { target.name }, set: { n in m.update(id) { $0.target = n } })) {
                Section("Standards") { ForEach(Target.builtIns) { Text($0.name).tag($0.name) } }
                if !m.userTargets.isEmpty {
                    Section("Saved") { ForEach(m.userTargets) { Text($0.name).tag($0.name) } }
                }
            }
            .labelsHidden()
            .fixedSize()
            Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 2) {
                GridRow {
                    Text("White"); Text("Brightness"); Text("Tone curve")
                }
                .font(.caption).foregroundStyle(.secondary)
                GridRow {
                    Text(target.whiteName); Text("\(Int(target.nits.rounded())) nits"); Text(target.curve.short)
                }
                .font(.title3.weight(.medium))
            }
            if !target.note.isEmpty { Hint(target.note) }

            DisclosureGroup("Other targets", isExpanded: $showMore) {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                    matchScreen
                    GridRow { Divider().gridCellColumns(2) }.padding(.vertical, 6)
                    customValues
                }
                .padding(.top, 8)
            }
        }
    }

    @ViewBuilder private var matchScreen: some View {
            GridRow { Text("Match a screen").font(.subheadline.bold()).gridCellColumns(2) }
                FormRow("Screen") {
                    Picker("Screen", selection: $matchSource) {
                        ForEach(m.displays.filter { $0.id != id }) { Text(m.name($0.id)).tag($0.id) }
                    }
                    .labelsHidden().fixedSize()
                    .onChange(of: matchSource) { matchMode = m.mode(matchSource) }
                }
                FormRow("Screen type") {
                    Picker("Screen type", selection: $matchMode) { ForEach(m.modes) { Text($0.label).tag($0.id) } }
                        .labelsHidden().fixedSize()
                }
                FormRow("") {
                    HStack {
                        Button("Measure") { m.measureScreen(matchSource, mode: matchMode, for: id) }
                            .disabled(m.busy || matchSource.isEmpty)
                        Hint("The sensor can misread some screens, for example the MacBook XDR.")
                    }
                }
    }

    @ViewBuilder private var customValues: some View {
            GridRow { Text("Enter values").font(.subheadline.bold()).gridCellColumns(2) }
                FormRow("White") {
                    HStack(spacing: 6) {
                        Text("x").foregroundStyle(.secondary); num($custom.x, 4)
                        Text("y").foregroundStyle(.secondary); num($custom.y, 4)
                    }
                }
                FormRow("Brightness") {
                    HStack(spacing: 6) { num($custom.nits, 1); Text("nits").foregroundStyle(.secondary) }
                }
                FormRow("Tone curve") {
                    Picker("Tone curve", selection: $custom.curve) { ForEach(ToneCurve.allCases) { Text($0.rawValue).tag($0) } }
                        .labelsHidden().fixedSize()
                }
                FormRow("Name") {
                    TextField("Name", text: $custom.name, prompt: Text("Edit bay 3")).labelsHidden().frame(width: 220)
                }
                FormRow("") {
                    Button("Save and use") {
                        var t = custom
                        t.name = t.name.trimmingCharacters(in: .whitespaces)
                        m.saveTarget(t)
                        m.update(id) { $0.target = t.name }
                    }
                    .disabled(customInvalid)
                }
    }

    private var customInvalid: Bool {
        let n = custom.name.trimmingCharacters(in: .whitespaces)
        return !custom.isValid || Target.builtIns.contains { $0.name == n }
    }

    private func num(_ v: Binding<Double>, _ digits: Int) -> some View {
        TextField("", value: v, format: .number.precision(.fractionLength(digits))).labelsHidden().frame(width: 72)
    }

    // MARK: Calibrate

    private var calibrateCard: some View {
        Card(title: "Calibrate", systemImage: "slider.horizontal.3") {
            Hint("Approximately 15 minutes. You need the sensor and the monitor buttons.")
            Group {
                if status == .pass {
                    Button("Calibrate again") { preflight = true }
                } else {
                    Button { preflight = true } label: { Label("Calibrate to \(target.name)", systemImage: "play.fill") }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                }
            }
            .disabled(m.busy || m.argyllMissing || m.sensorName == nil)
            if m.sensorName == nil && !m.argyllMissing {
                Label("Connect the sensor.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            DisclosureGroup("Advanced", isExpanded: $showAdvanced) { advanced.padding(.top, 8) }
        }
    }

    private var advanced: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
            FormRow("Screen type") {
                Picker("Screen type", selection: Binding(get: { m.mode(id) }, set: { v in m.update(id) { $0.mode = v } })) {
                    ForEach(m.modes) { Text($0.label).tag($0.id) }
                }
                .labelsHidden().fixedSize()
            }
            FormRow("Method") {
                Picker("Method", selection: Binding(get: { m.settings(id).adjustOSD }, set: { v in m.update(id) { $0.adjustOSD = v } })) {
                    Text("Monitor buttons, then Mac").tag(true)
                    Text("Mac only").tag(false)
                }
                .labelsHidden().pickerStyle(.radioGroup)
            }
            FormRow("Correction") {
                HStack {
                    Text(m.settings(id).ccmx.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "None")
                        .foregroundStyle(.secondary)
                    Button("Choose…") { chooseCCMX() }
                    if m.settings(id).ccmx != nil { Button("Clear") { m.update(id) { $0.ccmx = nil } } }
                }
                .help("A .ccmx file corrects the sensor for one monitor model.")
            }
        }
    }

    private func chooseCCMX() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [UTType(filenameExtension: "ccmx") ?? .data]
        if p.runModal() == .OK, let u = p.url { m.setCCMX(id, u) }
    }

    // MARK: Check

    private func checkCard(_ scroll: ScrollViewProxy) -> some View {
        Card(title: "Check", systemImage: "checkmark.seal") {
            HStack {
                if status == .unchecked || status == .usable || status == .fail {
                    Button("Quick check") { m.quickCheck(id) }.buttonStyle(.borderedProminent)
                } else {
                    Button("Quick check") { m.quickCheck(id) }
                }
                Button("Grayscale check") { m.grayCheck(id) }.disabled(installed == nil)
                    .help(installed == nil ? "Calibrate first." : "Approximately 3 minutes.")
            }
            .disabled(m.busy || m.argyllMissing || m.sensorName == nil)
            if let e = m.latestEntry(id) {
                ResultSummary(entry: e, compact: true)
                if e.grade != .pass && installed != nil {
                    Button("Fine-tune by eye") { withAnimation { scroll.scrollTo("profile", anchor: .top) } }
                        .buttonStyle(.link)
                }
            }
        }
    }

    // MARK: Profile

    private var profileCard: some View {
        Card(title: "Profile", systemImage: "doc.badge.gearshape") {
            if installed != nil {
                HStack {
                    Button("Show in library") { m.pane = .profiles }
                    Button("Revert to factory…") { confirmRevert = true }
                }
                .disabled(m.busy)
                Divider()
                TrimPanel(id: id)
            } else {
                HStack {
                    Text("No MatchCal profile.").foregroundStyle(.secondary)
                    Button("Open library") { m.pane = .profiles }
                }
            }
        }
    }
}

struct Preflight: View {
    let builtIn: Bool
    let adjustOSD: Bool
    let start: () -> Void
    let cancel: () -> Void
    @State private var done: Set<Int> = []

    var items: [(String, String)] {
        var list = [("power", "The monitor is on for 30 minutes or more.")]
        if builtIn {
            list.append(("sun.max", "True Tone, Night Shift and automatic brightness are off."))
        } else {
            list.append(("slider.horizontal.3", "The monitor is in its User or Custom color mode."))
            list.append(("bolt.slash", "Dynamic contrast, eco mode and HDR are off."))
            if adjustOSD { list.append(("hand.point.up", "You can reach the monitor menu buttons.")) }
        }
        list.append(("lightbulb.slash", "No bright light falls on the screen."))
        list.append(("sensor", "The sensor is connected and on the screen for 10 minutes or more."))
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Before you start").font(.title2.bold())
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                Toggle(isOn: Binding(get: { done.contains(i) }, set: { if $0 { done.insert(i) } else { done.remove(i) } })) {
                    HStack(spacing: 8) {
                        Image(systemName: item.0).frame(width: 22).foregroundStyle(.secondary)
                        Text(item.1)
                    }
                }
                .toggleStyle(.checkbox)
            }
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Start", action: start)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(done.count < items.count)
            }
        }
        .padding(24)
        .frame(width: 520)
    }
}

/// Label column right-aligned, so controls line up.
struct FormRow<C: View>: View {
    let label: String
    @ViewBuilder var content: C
    init(_ label: String, @ViewBuilder content: () -> C) { self.label = label; self.content = content() }
    var body: some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            content
        }
    }
}

struct TrimPanel: View {
    @EnvironmentObject var m: Model
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Fine-tune by eye").font(.subheadline.bold())
            if m.trimActive && m.trimDisplayID == id {
                Grid(alignment: .leading, verticalSpacing: 6) {
                    slider("Red", $m.trimR, .red)
                    slider("Green", $m.trimG, .green)
                    slider("Blue", $m.trimB, .blue)
                }
                Hint("Too warm: decrease red. Too blue: decrease blue. Pink: decrease red and blue. Green: decrease green.")
                HStack {
                    Button("Cancel") { m.resetTrim() }
                    Button("Save and install") { m.saveTrim() }.buttonStyle(.borderedProminent)
                }
            } else {
                HStack {
                    Button("Start") { m.startTrim(id) }.disabled(m.busy || m.trimActive)
                    Hint("Use this if the check passes but the monitor looks different from the reference.")
                }
            }
            if let msg = m.trimMessage { Hint(msg) }
        }
    }

    private func slider(_ name: String, _ v: Binding<Double>, _ c: Color) -> some View {
        GridRow {
            Text(name)
            Slider(value: v, in: 0.85...1.0).tint(c)
            Text(String(format: "%.1f%%", v.wrappedValue * 100)).monospacedDigit()
                .gridColumnAlignment(.trailing)
            Stepper("", value: v, in: 0.85...1.0, step: 0.001).labelsHidden()
        }
    }
}

struct ResultSummary: View {
    let entry: HistoryEntry
    var compact = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            GradeBadge(grade: entry.grade, small: compact)
            VStack(alignment: .leading, spacing: 4) {
                Text(sentence)
                Text(numbers).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Text("\(entry.kind.rawValue) · \(Fmt.date(entry.date))").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    var sentence: String {
        var parts: [String] = []
        if let g = entry.gray { parts.append(g.grade == .pass ? "Grays are correct." : "Grays are not correct.") }
        if let de = entry.whiteDE { parts.append(de < Tolerance.whiteDE ? "White is correct." : "White has a tint.") }
        if let b = entry.brightnessError {
            parts.append(abs(b) <= Tolerance.brightnessPass ? "Brightness is correct." : "Brightness is \(Int(abs(b).rounded()))% too \(b < 0 ? "low" : "high").")
        }
        return parts.joined(separator: " ")
    }

    var numbers: String {
        var parts: [String] = []
        if let g = entry.gray { parts.append(String(format: "gray error %.1f avg, %.1f max", g.avgDE, g.maxDE)) }
        else if let de = entry.whiteDE { parts.append(String(format: "color error %.1f", de)) }
        if let r = entry.reading { parts.append(String(format: "%.0f of %.0f nits", r.white, entry.target.nits)) }
        return parts.joined(separator: " · ")
    }
}
