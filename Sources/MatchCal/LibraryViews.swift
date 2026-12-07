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
            }
            Section {
                if m.userTargets.isEmpty {
                    Text("None. Make one on a monitor page in Other targets, or import a file.")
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
            if !m.userTargets.isEmpty { Button("Export…") { exportFile() } }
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
            Menu("Use on monitor") {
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
        do { message = "Imported \(try m.importTargets(from: u))." }
        catch { message = "MatchCal cannot read this file." }
    }

    private func exportFile() {
        let p = NSSavePanel()
        p.allowedContentTypes = [.json]
        p.nameFieldStringValue = "MatchCal targets.json"
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try m.exportTargets(to: u); message = "Exported \(m.userTargets.count)." }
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
                ContentUnavailableView("No profiles", systemImage: "doc.on.doc",
                                       description: Text("Calibrate a monitor to make a profile."))
            } else {
                Table(m.profiles, selection: $selection) {
                    TableColumn("Monitor") { p in
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                .opacity(m.installedOn(p).isEmpty ? 0 : 1)
                            Text(p.info?.display ?? p.name).lineLimit(1)
                        }
                        .help(p.name)
                    }
                    .width(min: 160, ideal: 200)
                    TableColumn("Target") { p in Text(p.info.map { $0.target.name + ($0.trim != nil ? " (trimmed)" : "") } ?? "Unknown") }
                        .width(min: 140, ideal: 180)
                    TableColumn("Made") { p in Text(Fmt.date(p.info?.created ?? p.modified)).monospacedDigit() }
                        .width(min: 110, ideal: 120)
                    TableColumn("In use") { p in Text(m.installedOn(p).joined(separator: ", ")) }
                        .width(min: 120, ideal: 160)
                }
                .alternatingRowBackgrounds(.disabled)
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
                    Text("Select a profile.").foregroundStyle(.secondary)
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
            if let p = confirmTrash, !m.installedOn(p).isEmpty {
                Text("\(m.installedOn(p).joined(separator: ", ")) uses this profile. The monitor keeps its colors, but MatchCal cannot fine-tune or check against it.")
            } else {
                Text("You can get it back from the Trash.")
            }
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
                ContentUnavailableView("No checks", systemImage: "list.bullet.clipboard",
                                       description: Text("Do a check on a monitor page."))
            } else {
                Table(rows, selection: $selection) {
                    TableColumn("Date") { e in Text(Fmt.date(e.date)).monospacedDigit() }.width(min: 110, ideal: 120)
                    TableColumn("Monitor") { e in Text(e.display) }.width(min: 120, ideal: 160)
                    TableColumn("Check") { e in Text(e.kind == .gray ? "Grayscale" : "Quick") }.width(min: 70, ideal: 80)
                    TableColumn("Target") { e in Text(e.target.name) }.width(min: 120, ideal: 150)
                    TableColumn("Color error") { e in
                        Text(e.gray.map { String(format: "%.1f avg, %.1f max", $0.avgDE, $0.maxDE) }
                             ?? e.whiteDE.map { String(format: "%.1f", $0) } ?? "").monospacedDigit()
                    }
                    .width(min: 110, ideal: 130)
                    TableColumn("Brightness") { e in
                        Text(e.reading.map { String(format: "%.0f nits", $0.white) + (e.brightnessError.map { ", \(Fmt.pct($0))" } ?? "") } ?? "")
                            .monospacedDigit()
                    }
                    .width(min: 120, ideal: 140)
                    TableColumn("Result") { e in GradeBadge(grade: e.grade, small: true) }.width(64)
                }
                .alternatingRowBackgrounds(.disabled)
            }
            Divider()
            HStack {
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
