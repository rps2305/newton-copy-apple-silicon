import SwiftUI
import NewtonCore

struct DashboardView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ScreenHeader("NewtonBridge", "Classic Apple Newton devices on a modern Mac")
                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 16) {
                            Image(systemName: "pencil.and.scribble").font(.system(size: 34)).foregroundStyle(Color.newtonGreen)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(model.loadedFromBackup ? "Backup on disk" : (model.owner.map { "Newton of \($0)" } ?? "No Newton read yet")).font(.title3.weight(.medium))
                                if let name = model.hardware?.modelName { Text(name).font(.callout).foregroundStyle(Color.newtonGreen) }
                                Text(model.statusDetail).foregroundStyle(.secondary).font(.callout)
                            }
                            Spacer()
                            if model.state.isBusy && model.state != .installing { Button("Cancel") { model.cancel() } }
                        }
                        if !model.state.isBusy {
                            HStack(spacing: 10) {
                                Button("Read from Newton") { model.connectAndRead() }.buttonStyle(.borderedProminent).controlSize(.large)
                                Button("Quick read") { model.connectAndRead(quick: true) }.help("Contacts, calendar and to-dos only (skips notes)")
                                Button("Full backup") { model.connectAndRead(fullBackup: true) }
                                    .help("Saves every soup, including packages and system data. Read-only; can take several minutes.")
                                Spacer()
                                Button("Load backup…") { model.chooseBackup() }
                                Button("Export all…") { model.exportAll() }
                                    .disabled(model.contacts.isEmpty && model.appointments.isEmpty && model.todos.isEmpty && model.notes.isEmpty && model.documents.isEmpty && model.backupSources.count < 2)
                            }
                        }
                    }.padding(6)
                }
                if model.loadedFromBackup && model.backupSources.count > 1 && !model.state.isBusy {
                    Picker("Show from backup", selection: Binding(get: { model.backupSource }, set: { s in
                        if let f = model.lastBackupFolder { model.loadBackup(f, source: s) } })) {
                        ForEach(model.backupSources) { Text($0.title).tag($0) }
                    }.fixedSize()
                }
                if let r = model.backupReport { BackupReportBox(report: r) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                    Stat(title: "Contacts", value: model.contacts.count, symbol: "person.2")
                    Stat(title: "Appointments", value: model.appointments.count, symbol: "calendar")
                    Stat(title: "To-dos", value: model.todos.count, symbol: "checklist")
                    Stat(title: "Checklists", value: model.notes.filter { $0.hasChecklist }.count, symbol: "checklist.checked")
                    Stat(title: "Notes", value: model.notes.count, symbol: "note.text")
                    Stat(title: "Stores", value: model.stores.count, symbol: "internaldrive")
                }
                GroupBox("About this app") {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Reading and backup never change the Newton. Only ‘New note…’ (Notes), ‘Import vCard…’ (Contacts) and ‘Install package…’ (Storage) write to it, when you ask. Nothing is ever deleted.", systemImage: "lock.shield")
                        Text("Not done yet: NewtWorks and other compressed data, handwriting, restore, setting the Newton's clock, removing packages.")
                            .font(.callout).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                }
                if let f = model.lastBackupFolder, model.lastReadDate != nil {
                    GroupBox("Last read") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(model.lastReadDate!.formatted(date: .abbreviated, time: .shortened) + (model.lastReadSeconds.map { String(format: " · read in %.0f s", $0) } ?? ""))
                            if model.clockCheck != nil, model.lastReadSeconds != nil {
                                Label("Clock check: see Device Information", systemImage: "clock").font(.caption).foregroundStyle(.secondary)
                            }
                            HStack(spacing: 6) {
                                Text("Original entries saved in").font(.caption).foregroundStyle(.secondary)
                                Button(f.lastPathComponent) { NSWorkspace.shared.activateFileViewerSelecting([f]) }.buttonStyle(.link).font(.caption)
                                    .help(f.path)
                            }
                            if model.undecodableEntries > 0 {
                                Label("\(model.undecodableEntries) entries could not be decoded; originals are kept.", systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.orange)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                    }
                }
            }.padding(24)
        }
        .navigationTitle("Dashboard")
    }
}

/// Toolbar buttons that write to the Newton, each on the screen it belongs to. Progress shows in the sidebar status.
struct NewNoteAction: ViewModifier {
    @EnvironmentObject var model: AppModel
    @State private var writing = false
    func body(content: Content) -> some View {
        content
            .toolbar {
                Button { writing = true } label: { Label("New note…", systemImage: "square.and.pencil") }
                    .labelStyle(.titleAndIcon).disabled(model.state.isBusy).help("Adds a new note on the Newton")
            }
            .sheet(isPresented: $writing) { NewNoteSheet() }
    }
}

struct InstallPackageAction: ViewModifier {
    @EnvironmentObject var model: AppModel
    func body(content: Content) -> some View {
        content.toolbar {
            Button { model.chooseAndInstallPackage() } label: { Label("Install package…", systemImage: "shippingbox") }
                .labelStyle(.titleAndIcon).disabled(model.state.isBusy).help("Writes a .pkg to the Newton, after a confirmation")
        }
    }
}

struct ImportContactAction: ViewModifier {
    @EnvironmentObject var model: AppModel
    func body(content: Content) -> some View {
        content
            .toolbar {
                Button { model.chooseVCard() } label: { Label("Import vCard…", systemImage: "person.badge.plus") }
                    .labelStyle(.titleAndIcon).disabled(model.state.isBusy).help("Adds a contact from a .vcf file to the Newton")
            }
            .sheet(isPresented: Binding(get: { !model.importCandidates.isEmpty }, set: { if !$0 { model.importCandidates = [] } })) { ImportContactSheet() }
    }
}

struct ImportContactSheet: View {
    @EnvironmentObject var model: AppModel
    @State private var selected = 0
    private var chosen: VCardContact? { model.importCandidates.indices.contains(selected) ? model.importCandidates[selected] : nil }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add a contact to the Newton").font(.headline)
            List(model.importCandidates.indices, id: \.self, selection: Binding(get: { selected }, set: { selected = $0 ?? selected })) {
                Text(model.importCandidates[$0].displayName)
            }.frame(width: 420, height: 160)
            if let c = chosen {
                Text(([c.company, c.title] + c.phones.map(\.number) + [c.email, c.street, c.postalCode, c.city, c.region, c.country])
                    .filter { !$0.isEmpty }.joined(separator: "\n")).font(.callout).textSelection(.enabled)
                if model.contacts.contains(where: { $0.displayName.caseInsensitiveCompare(c.displayName) == .orderedSame }) {
                    Label("A contact with this name is already in the list shown; adding makes a duplicate.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Text("One contact at a time, added to internal memory. Photos, notes, birthdays and further e-mail or street addresses are left out.")
                .font(.caption).foregroundStyle(.secondary).frame(width: 420, alignment: .leading)
            HStack {
                Spacer()
                Button("Cancel") { model.importCandidates = [] }.keyboardShortcut(.cancelAction)
                Button("Add to Newton") {
                    guard let c = chosen else { return }
                    model.importCandidates = []
                    DispatchQueue.main.async { model.addContact(c) }
                }.buttonStyle(.borderedProminent).disabled(chosen == nil)
            }
        }.padding(20)
    }
}

struct NewNoteSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New note on the Newton").font(.headline)
            TextEditor(text: $text).font(.body).frame(width: 420, height: 220).border(.quaternary)
            Text("Plain text, added to Notes in internal memory. Existing notes are not changed. \(text.utf16.count) of \(EntryWriter.maxCharacters) characters.")
                .font(.caption).foregroundStyle(.secondary).frame(width: 420, alignment: .leading)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add to Newton") { let t = text; dismiss(); DispatchQueue.main.async { model.addNote(t) } }
                    .buttonStyle(.borderedProminent).disabled(EntryWriter.clean(text) == nil)
            }
        }.padding(20)
    }
}

struct BackupReportBox: View {
    @EnvironmentObject var model: AppModel
    let report: BackupReport
    var body: some View {
        GroupBox("Full backup") {
            VStack(alignment: .leading, spacing: 6) {
                Label(report.isComplete ? (report.skippedStores.isEmpty ? "Complete" : "Complete, except skipped stores") : "Incomplete",
                      systemImage: report.isComplete && report.skippedStores.isEmpty ? "checkmark.seal" : "exclamationmark.triangle")
                    .foregroundStyle(report.isComplete && report.skippedStores.isEmpty ? Color.newtonGreen : Color.orange)
                Text("\(report.savedSoups) of \(report.soups.count) soups · \(report.savedEntries) entries saved")
                ForEach(report.skippedStores.keys.sorted(), id: \.self) { s in
                    Text("Skipped \(s): \(report.skippedStores[s] ?? "")").font(.caption)
                }
                ForEach(Array(report.problems.enumerated()), id: \.offset) { _, p in
                    Text("\(p.store) › \(p.soup): " + (p.writeFailures > 0 ? "\(p.writeFailures) entries not written" : p.status == .notRead ? "not read" : p.message ?? "failed"))
                        .font(.caption)
                }
                if !report.isComplete && !model.state.isBusy {
                    Button("Continue backup") { model.continueBackup() }.buttonStyle(.borderedProminent)
                    Text("Reads only what is missing. If the Newton reported a memory error, restart it first.").font(.caption)
                }
                Text("Restore is not implemented: this keeps the original entries on your Mac.").font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
        }
    }
}

struct Stat: View {
    let title: String, value: Int, symbol: String
    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: symbol).font(.callout).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                Text("\(value)").font(.system(size: 32, weight: .semibold, design: .rounded))
            }.frame(maxWidth: .infinity, minHeight: 64, alignment: .leading).padding(4)
        }
    }
}

struct ConnectionView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Form {
            Section {
                LabeledContent("Status") { HStack { Circle().fill(model.state.color).frame(width: 9, height: 9); Text(model.state.label) } }
                LabeledContent("Detail") { Text(model.statusDetail).foregroundStyle(.secondary) }
                LabeledContent("Port") { Text("Keyspan USA-28X, port 1 (user-space driver)") }
                LabeledContent("Line settings") { Text("\(model.baud) baud, 8N1, no flow control") }
            }
            Section("Steps") {
                Label("Connect the Newton to port 1 of the Keyspan adapter", systemImage: "1.circle")
                Label("Press ‘Read from Newton’", systemImage: "2.circle")
                Label("On the Newton: Extras › Dock › Serial › Connect", systemImage: "3.circle")
            }
            Section {
                HStack {
                    if model.state == .installing { Text("Writing: cannot be interrupted.") }
                    else if model.state.isBusy { Button("Cancel") { model.cancel() } }
                    else { Button("Read from Newton") { model.connectAndRead() }.buttonStyle(.borderedProminent) }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Connection")
    }
}

struct DeviceView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Form {
            Section("Reported by the Newton") {
                LabeledContent("Owner") { Text(model.owner ?? "—") }
                LabeledContent("Dock protocol version") { Text(model.dockProtocolVersion.map(String.init) ?? "—") }
                ForEach(model.stores) { s in
                    LabeledContent(s.name) { Text("\(s.kind) · \(ByteCountFormatter.string(fromByteCount: Int64(s.usedSize), countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: Int64(s.totalSize), countStyle: .file)) used") }
                }
            }
            Section("Clock check (read-only)") {
                if let c = model.clockCheck {
                    LabeledContent("Newest change on the Newton") { Text("\(c.newest.formatted(newtonStyle(.abbreviated, .shortened))) · \(c.soup)") }
                    LabeledContent("This Mac now") { Text(Date().formatted(date: .abbreviated, time: .shortened)) }
                    Text(c.verdict).foregroundStyle(.secondary)
                    ForEach(model.latestCreated.keys.sorted(), id: \.self) { k in
                        if let l = model.latestCreated[k] {
                            LabeledContent("Latest created in \(k)") {
                                Text("\(l.newest.formatted(newtonStyle(.abbreviated, .shortened))) · \(abs(l.ageSeconds) / 86_400) days \(l.ageSeconds >= 0 ? "before" : "after") this Mac")
                                    .foregroundStyle(abs(l.ageSeconds) > 172_800 ? Color.orange : Color.secondary)
                            }
                        }
                    }
                    Text("If you created the latest item just now, its time is the Newton's clock at that moment. A difference of days or years means the Newton's date is wrong; check Date & Time on the Newton.").font(.caption).foregroundStyle(.secondary)
                } else { Text("Read from the Newton first. Tip: create a new item on the Newton just before reading; its time stamp shows the Newton's clock.").foregroundStyle(.secondary) }
                Text("Checked automatically after every read. The clock cannot be read or set directly: the Dock call for it was rejected by the Newton (error −48006).").font(.caption).foregroundStyle(.secondary)
            }
            Section("Hardware (from the Newton's ‘name’ packet)") {
                if let h = model.hardware {
                    LabeledContent("Model") { Text(h.modelName ?? String(format: "unknown type 0x%08X", h.machineType)) }
                    LabeledContent("Machine type code") { Text(String(format: "0x%08X", h.machineType)) }
                    if let m = h.manufacturerName { LabeledContent("Manufacturer") { Text(m) } }
                    LabeledContent("ROM version (raw)") { Text(String(format: "0x%08X", h.romVersion)) }
                    LabeledContent("Patch version (raw)") { Text("\(h.patchVersion)") }
                    LabeledContent("RAM") { Text(ByteCountFormatter.string(fromByteCount: Int64(h.ramSize), countStyle: .memory)) }
                    LabeledContent("Screen") { Text("\(h.screenWidth) × \(h.screenHeight), \(h.screenDepth) bit") }
                    LabeledContent("Serial number") { Text(h.serialHex) }
                    Text("Model names come from NewtonKit's machine-type list (it calls this code ‘MessagePad 2000’; the 2100 may report the same code, so check the label); a code not in that list is shown as unknown. ROM and patch version are raw values: Apple's documentation for their meaning was not checked here, so check the system patch level on the Newton itself (Extras › Memory Info) before installing any patch.").font(.caption).foregroundStyle(.secondary)
                } else { Text("Read from the Newton first.").foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Device Information")
    }
}

struct StorageView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if model.stores.isEmpty && !model.installedPackages.isEmpty { PackagesList() }
        else if model.stores.isEmpty { EmptyHint(symbol: "internaldrive", text: "No storage information yet. Read from the Newton first.") }
        else {
            List {
                ForEach(model.stores) { s in
                    Section(s.name) {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: Double(s.usedSize), total: Double(max(s.totalSize, 1)))
                            Text("\(s.kind) · \(ByteCountFormatter.string(fromByteCount: Int64(s.usedSize), countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: Int64(s.totalSize), countStyle: .file)) used")
                                .font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 4)
                        ForEach(model.soups[s.name] ?? [], id: \.self) { name in
                            Label(model.savedCounts[s.name == "Internal" ? name : "\(s.name)/\(name)"].map { "\(name) · \($0) saved" } ?? name, systemImage: "cylinder")
                        }
                    }
                }
                if !model.installedPackages.isEmpty { PackagesSection() }
            }.navigationTitle("Storage")
        }
    }
}


private struct PackagesSection: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Section("Installed packages (from the backup's Packages soup)") {
            ForEach(model.installedPackages) { p in
                HStack { Label(p.name, systemImage: "shippingbox"); Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: Int64(p.size), countStyle: .file)).font(.caption).foregroundStyle(.secondary) }
            }
            Text("Names only; packages are stored compressed and are not decoded. Applies to the time of that backup.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct PackagesList: View {
    var body: some View { List { PackagesSection() }.navigationTitle("Storage") }
}
