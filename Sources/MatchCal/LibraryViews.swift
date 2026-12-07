import SwiftUI
import UniformTypeIdentifiers

struct TargetsView: View {
    @EnvironmentObject var m: Model
    @State private var renaming: Target?
    @State private var newName = ""
    @State private var message: String?

    var body: some View {
        List {
            Section {
                ForEach(Target.builtIns) { row($0) }
            } header: {
                Text("Standards")
            } footer: {
                Text("Built in. Every studio Mac running MatchCal has the same ones.")
            }
            Section {
                if m.userTargets.isEmpty {
                    Text("None yet. Save one from a monitor's page, under \"Match another screen or enter values\", or import a file from another Mac.")
                        .foregroundStyle(.secondary)
                }
                ForEach(m.userTargets) { t in
                    row(t).contextMenu {
                        Button("Rename…") { newName = t.name; renaming = t }
                        Button("Delete", role: .destructive) { m.deleteTarget(t) }
                    }
                }
            } header: {
                Text("Saved")
            } footer: {
                if let message { Text(message) }
            }
        }
        .navigationTitle("Targets")
        .toolbar {
            Button("Import…") { importFile() }
            Button("Export…") { exportFile() }.disabled(m.userTargets.isEmpty)
        }
        .sheet(item: $renaming) { t in
            VStack(alignment: .leading, spacing: 12) {
                Text("Rename \(t.name)").font(.headline)
                TextField("Name", text: $newName).frame(width: 280)
                HStack {
                    Spacer()
                    Button("Cancel") { renaming = nil }.keyboardShortcut(.cancelAction)
                    Button("Rename") { m.renameTarget(t, to: newName); renaming = nil }
                        .keyboardShortcut(.defaultAction)
                        .disabled(m.allTargets.contains { $0.name == newName.trimmingCharacters(in: .whitespaces) })
                }
            }
            .padding(20)
        }
    }

    private func row(_ t: Target) -> some View {
        HStack(alignment: .top) {
            Image(systemName: t.builtIn ? "lock.fill" : "scope").foregroundStyle(.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.name).font(.headline)
                Text(t.summary).font(.callout.monospacedDigit())
                if !t.note.isEmpty { Text(t.note).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer()
            Menu("Use on") {
                ForEach(m.displays) { d in Button(d.label) { m.update(d.id) { $0.target = t.name }; m.pane = .display(d.id) } }
            }
            .fixedSize()
            if !t.builtIn {
                Button { newName = t.name; renaming = t } label: { Image(systemName: "pencil") }
                    .buttonStyle(.borderless).help("Rename")
                Button { m.deleteTarget(t) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).help("Delete")
            }
        }
        .padding(.vertical, 4)
    }

    private func importFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        guard p.runModal() == .OK, let u = p.url else { return }
        do { message = "Imported \(try m.importTargets(from: u)) target(s)." }
        catch { message = "Couldn't read that file. It should be a MatchCal targets export." }
    }

    private func exportFile() {
        let p = NSSavePanel()
        p.allowedContentTypes = [.json]
        p.nameFieldStringValue = "MatchCal targets.json"
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try m.exportTargets(to: u); message = "Exported \(m.userTargets.count) target(s)." }
        catch { message = error.localizedDescription }
    }
}

struct ProfilesView: View {
    @EnvironmentObject var m: Model
    @State private var selection: ProfileRecord.ID?
    @State private var confirmTrash: ProfileRecord?

    var selected: ProfileRecord? { m.profiles.first { $0.id == selection } }

    var body: some View {
        VStack(spacing: 0) {
            if m.profiles.isEmpty {
                ContentUnavailableView("No profiles yet", systemImage: "doc.on.doc",
                                       description: Text("Profiles appear here after you calibrate a monitor."))
            } else {
                Table(m.profiles, selection: $selection) {
                    TableColumn("Profile") { p in
                        HStack {
                            if !m.installedOn(p).isEmpty { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                            Text(p.name).lineLimit(1)
                        }
                    }
                    .width(min: 220, ideal: 300)
                    TableColumn("Monitor") { p in Text(p.info?.display ?? "Unknown") }
                    TableColumn("Target") { p in Text(p.info.map { $0.target.name + ($0.trim != nil ? ", trimmed" : "") } ?? "Unknown") }
                    TableColumn("Made") { p in Text(Fmt.date(p.info?.created ?? p.modified)) }
                    TableColumn("In use on") { p in Text(m.installedOn(p).joined(separator: ", ")) }
                }
                .contextMenu(forSelectionType: ProfileRecord.ID.self) { ids in
                    if let p = m.profiles.first(where: { ids.contains($0.id) }) { actions(p) }
                }
            }
            Divider()
            HStack {
                if let p = selected {
                    Menu("Install on") {
                        ForEach(m.displays) { d in Button(d.label) { m.install(p.url, on: d.id) } }
                    }
                    .fixedSize()
                    .disabled(m.busy)
                    Button("Show in Finder") { m.reveal(p.url) }
                    Button("Move to Trash…", role: .destructive) { confirmTrash = p }
                } else {
                    Text("Select a profile to install it, show it in Finder or delete it.").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open folder") { m.reveal() }
            }
            .padding(10)
        }
        .navigationTitle("Profiles")
        .onAppear { m.loadProfiles() }
        .confirmationDialog("Move \(confirmTrash?.name ?? "") to the Trash?", isPresented: Binding(
            get: { confirmTrash != nil }, set: { if !$0 { confirmTrash = nil } })) {
            Button("Move to Trash", role: .destructive) { if let p = confirmTrash { m.trash(p) }; selection = nil }
        } message: {
            Text("A monitor using it keeps its current colors until you install another profile or revert it to factory.")
        }
    }

    @ViewBuilder private func actions(_ p: ProfileRecord) -> some View {
        Menu("Install on") { ForEach(m.displays) { d in Button(d.label) { m.install(p.url, on: d.id) } } }
        Button("Show in Finder") { m.reveal(p.url) }
        Divider()
        Button("Move to Trash…", role: .destructive) { confirmTrash = p }
    }
}

struct HistoryView: View {
    @EnvironmentObject var m: Model
    @State private var selection = Set<HistoryEntry.ID>()
    @State private var message: String?

    var rows: [HistoryEntry] { m.history.reversed() }

    var body: some View {
        VStack(spacing: 0) {
            if m.history.isEmpty {
                ContentUnavailableView("No checks yet", systemImage: "list.bullet.clipboard",
                                       description: Text("Run a quick check or grayscale check from a monitor's page. Results land here."))
            } else {
                Table(rows, selection: $selection) {
                    TableColumn("Date") { e in Text(Fmt.date(e.date)) }
                    TableColumn("Monitor") { e in Text(e.display) }
                    TableColumn("Check") { e in Text(e.kind.rawValue) }
                    TableColumn("Target") { e in Text(e.target.name) }
                    TableColumn("Color error") { e in
                        Text(e.gray.map { String(format: "avg %.1f, worst %.1f", $0.avgDE, $0.maxDE) }
                             ?? e.whiteDE.map { String(format: "%.1f", $0) } ?? "")
                            .monospacedDigit()
                    }
                    TableColumn("Brightness") { e in
                        Text(e.reading.map { String(format: "%.0f nits", $0.white) + (e.brightnessError.map { " (\(Fmt.pct($0)))" } ?? "") } ?? "")
                            .monospacedDigit()
                    }
                    TableColumn("Result") { e in GradeBadge(grade: e.grade, small: true) }
                        .width(70)
                }
            }
            Divider()
            HStack {
                Text("Color error is ΔE2000: under 2 is hard to see side by side.").font(.callout).foregroundStyle(.secondary)
                if let message { Text(message).font(.callout) }
                Spacer()
                Button("Delete selected") { m.deleteHistory(selection); selection = [] }.disabled(selection.isEmpty)
                Button("Export CSV…") { export() }.disabled(m.history.isEmpty)
            }
            .padding(10)
        }
        .navigationTitle("Check history")
    }

    private func export() {
        let p = NSSavePanel()
        p.allowedContentTypes = [.commaSeparatedText]
        p.nameFieldStringValue = "MatchCal checks \(Date().formatted(.iso8601.year().month().day())).csv"
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try m.exportHistory(to: u); message = "Exported." } catch { message = error.localizedDescription }
    }
}
