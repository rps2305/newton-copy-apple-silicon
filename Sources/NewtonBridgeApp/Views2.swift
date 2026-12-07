import SwiftUI
import NewtonCore

struct ContactsView: View {
    @EnvironmentObject var model: AppModel
    @State private var selection: Contact.ID?
    @State private var search = ""
    var filtered: [Contact] {
        let s = search.lowercased()
        return model.contacts.filter { s.isEmpty || $0.displayName.lowercased().contains(s) || $0.phones.contains { $0.contains(s) } }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }
    var body: some View {
        Group {
            if model.contacts.isEmpty { EmptyHint(symbol: "person.crop.rectangle.stack", text: "No contacts yet. Read from the Newton first.") }
            else {
                HSplitView {
                    List(filtered, selection: $selection) { c in
                        VStack(alignment: .leading) { Text(c.displayName); Text(c.kind).font(.caption).foregroundStyle(.secondary) }.tag(c.id)
                    }.frame(minWidth: 240, idealWidth: 280)
                    Group {
                        if let c = model.contacts.first(where: { $0.id == selection }) { ContactDetail(c: c) }
                        else { EmptyHint(symbol: "person", text: "Select a contact") }
                    }.frame(minWidth: 320)
                }
            }
        }
        .searchable(text: $search)
        .toolbar {
            ToolbarItemGroup {
                Button("Export vCard") { model.exportContacts(vcard: true) }.disabled(model.contacts.isEmpty)
                Button("Export CSV") { model.exportContacts(vcard: false) }.disabled(model.contacts.isEmpty)
            }
        }
        .navigationTitle("Contacts")
    }
}

struct ContactDetail: View {
    let c: Contact
    var body: some View {
        Form {
            Section { HStack { Text(c.displayName).font(.title2.weight(.semibold)); Spacer(); EditButton(soup: "Names", original: c.raw) }; if !c.company.isEmpty && c.company != c.displayName { Text(c.company) } }
            if !c.phones.isEmpty { Section("Phone") { ForEach(c.phones, id: \.self) { Text($0).textSelection(.enabled) } } }
            if let e = c.email { Section("Email") { Text(e).textSelection(.enabled) } }
            let addr = [c.address, [c.postalCode, c.city].compactMap { $0 }.joined(separator: " "), c.region, c.country].compactMap { $0 }.filter { !$0.isEmpty }
            if !addr.isEmpty { Section("Address") { Text(addr.joined(separator: "\n")).textSelection(.enabled) } }
            if let b = c.birthday { Section("Birthday") { Text(b.formatted(newtonStyle(.long, .omitted))) } }
            if let n = c.notes { Section("Notes") { Text(n) } }
        }.formStyle(.grouped)
    }
}

struct CalendarView: View {
    @EnvironmentObject var model: AppModel
    @State private var search = ""
    private var items: [CalendarItem] {
        let s = search.lowercased()
        return model.appointments.sorted { $0.start < $1.start }.filter { s.isEmpty || $0.title.lowercased().contains(s) || ($0.location ?? "").lowercased().contains(s) }
    }
    var body: some View {
        Group {
            if model.appointments.isEmpty { EmptyHint(symbol: "calendar", text: "No appointments yet. Read from the Newton first.") }
            else {
                List(items) { a in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack { Text(a.title).font(.headline); Spacer(); EditButton(soup: "Calendar", original: a.raw) }
                        Text("\(a.start.formatted(newtonStyle(.abbreviated, .shortened))) – \(a.end.formatted(newtonStyle(.omitted, .shortened)))")
                            .foregroundStyle(.secondary)
                        if let l = a.location { Label(l, systemImage: "mappin").font(.caption).foregroundStyle(.secondary) }
                    }.padding(.vertical, 3)
                }
                .safeAreaInset(edge: .bottom) {
                    Text("Times are shown as stored by the Newton (no time zone).").font(.caption).foregroundStyle(.secondary).padding(8)
                }
            }
        }
        .searchable(text: $search)
        .toolbar { Button("Export iCalendar") { model.exportCalendar() }.disabled(model.appointments.isEmpty) }
        .navigationTitle("Calendar")
    }
}

struct TasksView: View {
    @EnvironmentObject var model: AppModel
    @State private var search = ""
    private var items: [TodoItem] { let s = search.lowercased(); return model.todos.filter { s.isEmpty || $0.text.lowercased().contains(s) } }
    var body: some View {
        Group {
            if model.todos.isEmpty { EmptyHint(symbol: "checklist", text: "No tasks yet. Read from the Newton first.") }
            else {
                List(items) { t in
                    HStack {
                        Image(systemName: t.done ? "checkmark.circle.fill" : "circle").foregroundStyle(t.done ? Color.newtonGreen : .secondary)
                        VStack(alignment: .leading) {
                            Text(t.text)
                            if let d = t.date { Text(d.formatted(newtonStyle(.abbreviated, .omitted))).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if t.priority > 0 { Text("P\(t.priority)").font(.caption).padding(.horizontal, 6).background(.quaternary, in: Capsule()) }
                        // The id is "<position of the day entry>-<entry id>-<topic>".
                        if let n = Int(t.id.prefix { $0 != "-" }), model.todoEntries.indices.contains(n) { EditButton(soup: "To Do List", original: model.todoEntries[n]) }
                    }
                }
            }
        }
        .searchable(text: $search)
        .toolbar { Button("Export Markdown") { model.exportTodos() }.disabled(model.todos.isEmpty) }
        .navigationTitle("Tasks")
    }
}

struct DiagnosticsView: View {
    @EnvironmentObject var model: AppModel
    @State private var showBytes = true
    var body: some View {
        VStack(spacing: 0) {
            Toggle("Show raw RX/TX bytes", isOn: $showBytes).padding(8).frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            if model.log.isEmpty { EmptyHint(symbol: "waveform.path.ecg", text: "The live serial monitor shows traffic during a session.") }
            else {
                ScrollViewReader { proxy in
                    List(model.log.filter { showBytes || ($0.kind != .rx && $0.kind != .tx) }) { e in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(String(format: "%7.2f", e.time)).foregroundStyle(.secondary)
                            Text(e.kind.rawValue).foregroundStyle(color(e.kind)).frame(width: 36, alignment: .leading)
                            if e.bytes.isEmpty { Text(e.note) } else { Text(e.hex); Text(e.ascii).foregroundStyle(.secondary) }
                        }.font(.system(.caption, design: .monospaced)).id(e.id)
                    }
                    .onChange(of: model.log.count) { _ in if let last = model.log.last { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
        }
        .toolbar { Button("Export session log") { model.exportLog() }.disabled(model.log.isEmpty) }
        .navigationTitle("Diagnostics")
    }
    func color(_ k: LogEntry.Kind) -> Color { k == .rx ? .blue : k == .tx ? .orange : k == .error ? .red : .secondary }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmWipe = false
    var body: some View {
        Form {
            Section("Serial") {
                Picker("Baud rate", selection: model.$baud) { ForEach([9600, 19200, 38400, 57600, 115200], id: \.self) { Text("\($0)").tag($0) } }
                Text("The speed must match the Newton's Dock speed. 38400 is verified with an eMate 300; 57600 and 115200 are available but unverified.").font(.caption).foregroundStyle(.secondary)
            }
            Section("What to read") {
                Toggle("Contacts (Names)", isOn: model.$readNames)
                Toggle("Calendar", isOn: model.$readCalendar)
                Toggle("To Do List", isOn: model.$readTodo)
                Toggle("Notes and checklists", isOn: model.$readNotes)
                Text("Fewer soups means a shorter read. “Quick read” on the Dashboard always skips notes.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Other soups") {
                Toggle("Also save all other soups raw (full read only)", isOn: model.$saveOtherSoups)
                Text("Calls, Cities, Prefs and others in the internal store are saved byte-for-byte in the backup folder. Apps and extensions (Packages), System data, caches and the card are skipped. Nothing is decoded; it makes the full read longer. Read-only.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Clock check") {
                Stepper("Newton clock is set \(model.clockYearOffset) years behind this Mac", value: $model.clockYearOffset, in: 0...40)
                Text("Newton OS 2.x does not accept recent years. Example: set the Newton to 6 Dec 2009 and enter 17 here. This only changes how the app compares; nothing is written to the Newton.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Card slot") {
                Toggle("Also read the PC card slot", isOn: model.$includeCard)
                Text("Off by default: selecting an empty slot made an eMate drop the connection. Turn on when a card is inserted.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Fresh start") {
                Button("Wipe app data…", role: .destructive) { confirmWipe = true }.disabled(model.state.isBusy)
                    .confirmationDialog("Wipe the data shown in the app?", isPresented: $confirmWipe) {
                        Button("Wipe", role: .destructive) { model.wipeKept() }
                    } message: { Text("Contacts, calendar, to-dos, notes and documents are removed from the app. Changes still waiting to be sent are discarded too. Your backups and the Newton are not touched.") }
                Text("Removes only the app's kept copy of the last read. Backups stay on disk.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Adapter firmware") {
                TextField("Path to usa28x.fw", text: model.$firmwarePath)
                Text("The Keyspan USA-28X needs its firmware loaded after every plug-in. The file is GPL-licensed and not bundled; it can be taken from the linux-firmware project.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped).navigationTitle("Settings")
    }
}


/// The Newton stores wall-clock minutes without a time zone; show them exactly as stored (UTC, no local shift).
func newtonStyle(_ d: Date.FormatStyle.DateStyle, _ t: Date.FormatStyle.TimeStyle) -> Date.FormatStyle {
    Date.FormatStyle(date: d, time: t, timeZone: TimeZone(identifier: "UTC")!)
}

struct NotesView: View {
    @EnvironmentObject var model: AppModel
    @State private var selected: Int?
    @State private var search = ""
    private var items: [NewtonNote] {
        let s = search.lowercased()
        return model.notes.filter { s.isEmpty || $0.displayTitle.lowercased().contains(s) || $0.body.lowercased().contains(s) }
    }
    var body: some View {
        Group {
            if model.notes.isEmpty { EmptyHint(symbol: "note.text", text: "No notes yet. Read from the Newton first.") }
            else {
                HSplitView {
                    List(items, selection: $selected) { n in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(n.displayTitle)
                                if let m = n.modified { Text(m.formatted(newtonStyle(.abbreviated, .omitted))).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            if !n.shapes.isEmpty || n.inkItems > 0 { Image(systemName: "scribble").foregroundStyle(.secondary) }
                        }.tag(n.id)
                    }.frame(minWidth: 220, idealWidth: 260)
                    Group {
                        if let n = model.notes.first(where: { $0.id == selected }) {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack { Text(n.displayTitle).font(.title2.bold()); Spacer(); EditButton(soup: "Notes", original: n.raw) }
                                    Text(n.body.isEmpty ? "(no text)" : n.body).textSelection(.enabled)
                                    if !n.shapes.isEmpty { ShapesView(shapes: n.shapes).frame(maxWidth: .infinity, alignment: .leading) }
                                    if n.inkItems > 0 { Label("\(n.inkItems) handwriting/ink item(s) are kept in the backup but cannot be drawn yet (format not documented).", systemImage: "scribble").font(.caption).foregroundStyle(.secondary) }
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
                            }
                        } else { EmptyHint(symbol: "note.text", text: "Select a note") }
                    }.frame(minWidth: 300)
                }
            }
        }
        .searchable(text: $search)
        .toolbar { Button("Export Markdown") { model.exportNotes() }.disabled(model.notes.isEmpty) }
        .navigationTitle("Notes")
    }
}

/// Draws note shapes at their stored positions (scaled down to fit the available width).
struct ShapesView: View {
    let shapes: [NoteShape]
    var body: some View {
        let minX = shapes.map { $0.left }.min() ?? 0, maxX = shapes.map { $0.right }.max() ?? 1
        let minY = shapes.map { $0.top }.min() ?? 0, maxY = shapes.map { $0.bottom }.max() ?? 1
        let w = CGFloat(max(maxX - minX, 1)), h = CGFloat(max(maxY - minY, 1))
        Canvas { ctx, size in
            let k = min(size.width / w, size.height / h)
            for s in shapes {
                var p = Path()
                for (i, pt) in s.points.enumerated() {
                    let q = CGPoint(x: CGFloat(s.left - minX + pt.x) * k, y: CGFloat(s.top - minY + pt.y) * k)
                    if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
                ctx.stroke(p, with: .color(.primary), lineWidth: 1.5)
            }
        }
        .aspectRatio(w / h, contentMode: .fit).frame(maxWidth: 420)
        .padding(8).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct Row: Identifiable { let id: String; let line: NoteLine }

struct ChecklistsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let lists = model.notes.filter { $0.hasChecklist }
        Group {
            if lists.isEmpty { EmptyHint(symbol: "checklist.checked", text: "No checklists yet. Read from the Newton first.") }
            else {
                List(lists) { n in
                    Section {
                        ForEach(n.lines.enumerated().map { Row(id: "\(n.id)-\($0.offset)", line: $0.element) }) { row in
                            let l = row.line
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                if let d = l.done { Image(systemName: d ? "checkmark.square.fill" : "square").foregroundStyle(d ? Color.newtonGreen : .secondary) }
                                else { Image(systemName: "circle.fill").font(.system(size: 4)).foregroundStyle(.secondary) }
                                Text(l.text).strikethrough(l.done == true)
                            }.padding(.leading, CGFloat(l.level) * 18)
                        }
                    } header: {
                        let c = n.checklistItems
                        Text("\(n.displayTitle) — \(c.filter { $0.done == true }.count) of \(c.count) done")
                    }
                }
            }
        }
        .toolbar { Button("Export Markdown") { model.exportChecklists() }.disabled(lists.isEmpty) }
        .navigationTitle("Checklists")
    }
}

struct DocumentsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if model.documents.isEmpty {
            EmptyHint(symbol: "doc.text", text: "No NewtWorks documents. Load a full backup, or turn on ‘Also save all other soups’ and read from the Newton.")
        } else {
            List(model.documents, id: \.id) { d in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(d.title).font(.headline)
                        Spacer()
                        if d.kind == .database { Button("Export CSV…") { model.exportDatabase(d) } }
                    }
                    Text(d.kind.rawValue + (d.modified.map { " · " + $0.formatted(newtonStyle(.abbreviated, .shortened)) } ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                    if d.kind == .database {
                        ScrollView(.horizontal) {
                            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                                GridRow { ForEach(d.columns.indices, id: \.self) { Text(d.columns[$0]).bold() } }
                                ForEach(d.rows.indices, id: \.self) { r in
                                    GridRow { ForEach(d.rows[r].indices, id: \.self) { Text(d.rows[r][$0]) } }
                                }
                            }.font(.callout)
                        }
                    } else {
                        Text("Contents are not decoded; the original is kept in the backup.").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 6)
            }.navigationTitle("Documents")
        }
    }
}
