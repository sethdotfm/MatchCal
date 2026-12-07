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
            RootView().environmentObject(model)
                .frame(minWidth: 980, minHeight: 680)
                .onAppear { delegate.model = model }
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Show Profiles Folder") { model.reveal() }
            }
            CommandMenu("Screens") {
                Button("Fix a Black or Gray Screen") { model.restoreScreens() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Refresh Monitors and Sensor") { model.refresh() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(model.busy)
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var m: Model

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
        } detail: {
            Group {
                if m.runOpen {
                    RunView()
                } else {
                    switch m.pane {
                    case .display(let id): DisplayView(id: id).id(id)
                    case .targets: TargetsView()
                    case .profiles: ProfilesView()
                    case .history: HistoryView()
                    case nil: ContentUnavailableView("No monitors", systemImage: "display",
                                                     description: Text("Connect a monitor. Then select Screens › Refresh."))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: m.pane) { m.closeRun() }
    }
}

struct Sidebar: View {
    @EnvironmentObject var m: Model

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $m.pane) {
                Section("Monitors") {
                    ForEach(m.displays) { d in
                        MonitorRow(id: d.id).tag(Pane.display(d.id))
                    }
                }
                Section("Library") {
                    Label("Targets", systemImage: "scope").tag(Pane.targets)
                    Label("Profiles", systemImage: "doc.on.doc").tag(Pane.profiles)
                    Label("Check history", systemImage: "list.bullet.clipboard").tag(Pane.history)
                }
            }
            .disabled(m.busy)
            Divider()
            sensorStatus.padding(10)
        }
    }

    private var sensorStatus: some View {
        VStack(alignment: .leading, spacing: 6) {
            if m.argyllMissing {
                Label("ArgyllCMS is missing", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("brew install argyll-cms").font(.caption.monospaced()).textSelection(.enabled)
            } else {
                HStack(spacing: 6) {
                    Circle().fill(m.sensorName == nil ? Color.orange : Color.green).frame(width: 8, height: 8)
                    Text(m.sensorName ?? "No sensor").lineLimit(1)
                    Spacer()
                    Button { m.refresh() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).help("Refresh")
                        .disabled(m.busy)
                }
                .font(.callout)
                if m.instruments.count > 1 {
                    Picker("Sensor", selection: $m.instrument) {
                        ForEach(m.instruments) { Text($0.label).tag($0.id) }
                    }
                    .labelsHidden()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MonitorRow: View {
    @EnvironmentObject var m: Model
    let id: String

    var body: some View {
        HStack {
            Image(systemName: m.isBuiltIn(id) ? "laptopcomputer" : "display").frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(m.name(id)).lineLimit(1)
                Text(m.target(id).name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            StatusBadge(status: m.status(id), small: true)
        }
    }
}


struct GradeBadge: View {
    let grade: Grade
    var small = false
    var color: Color { grade == .pass ? .green : grade == .usable ? .orange : .red }
    var body: some View {
        Text(grade.rawValue)
            .font(small ? .caption.bold() : .headline)
            .padding(.horizontal, small ? 6 : 10).padding(.vertical, small ? 1 : 4)
            .foregroundStyle(.white)
            .background(color, in: Capsule())
    }
}

struct StatusBadge: View {
    let status: Model.Status
    var small = false
    var body: some View {
        switch status {
        case .pass: GradeBadge(grade: .pass, small: small)
        case .usable: GradeBadge(grade: .usable, small: small)
        case .fail: GradeBadge(grade: .fail, small: small)
        case .unchecked: Pill(text: "Not checked", color: .secondary, small: small)
        case .due: Pill(text: "Check due", color: .orange, small: small)
        case .notCalibrated: Pill(text: "Not calibrated", color: .secondary, small: small)
        }
    }
}

struct Pill: View {
    let text: String
    let color: Color
    var small = false
    var body: some View {
        Text(text)
            .font(small ? .caption.bold() : .headline)
            .padding(.horizontal, small ? 6 : 10).padding(.vertical, small ? 1 : 4)
            .foregroundStyle(color)
            .overlay(Capsule().stroke(color.opacity(0.6)))
    }
}

struct Card<Content: View>: View {
    let title: String
    var systemImage: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let systemImage { Image(systemName: systemImage).frame(width: 20) }
                Text(title)
            }
            .font(.headline)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

enum Fmt {
    static func date(_ d: Date) -> String { d.formatted(.dateTime.month(.abbreviated).day().hour().minute()) }
    static func pct(_ v: Double) -> String { String(format: "%+.1f%%", v) }
}
