import SwiftUI
import NewtonCore

/// Adds the edit sheet to a screen.
struct EditSheet: ViewModifier {
    @EnvironmentObject var model: AppModel
    func body(content: Content) -> some View { content.sheet(item: $model.editing) { EditEntryView(entry: $0) } }
}

/// Button that opens the editor, if the entry has anything that can be edited.
struct EditButton: View {
    @EnvironmentObject var model: AppModel
    let soup: String, original: NSOFValue
    var body: some View {
        if !EntryEdit.fields(of: original, soup: soup).isEmpty {
            Button("Edit…") { model.editing = .init(soup: soup, original: original) }.disabled(model.state.isBusy)
        }
    }
}

struct EditEntryView: View {
    @EnvironmentObject var model: AppModel
    let entry: AppModel.Editing
    @State private var fields: [EditField]
    init(entry: AppModel.Editing) { self.entry = entry; _fields = State(initialValue: EntryEdit.fields(of: entry.original, soup: entry.soup)) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit and write back to the Newton").font(.headline)
            Form {
                ForEach($fields) { $f in
                    switch f.kind {
                    case .yesNo: Toggle(f.label, isOn: Binding(get: { f.value == "yes" }, set: { f.value = $0 ? "yes" : "no" }))
                    case .multiline: TextEditor(text: $f.value).frame(minHeight: 120)
                    default: TextField(f.label, text: $f.value)
                    }
                }
            }.formStyle(.grouped).frame(width: 440, height: 320)
            Text("This overwrites the entry on the Newton. It is refused if the Newton's copy differs from what you see. There is no undo; your backup keeps the old version.")
                .font(.caption).foregroundStyle(.secondary).frame(width: 440, alignment: .leading)
            HStack {
                Spacer()
                Button("Cancel") { model.editing = nil }.keyboardShortcut(.cancelAction)
                Button("Write to Newton") {
                    let e = entry, f = fields
                    model.editing = nil
                    DispatchQueue.main.async { model.saveEdit(e, fields: f) }
                }.buttonStyle(.borderedProminent).disabled(EntryEdit.apply(fields, to: entry.original, soup: entry.soup) == nil)
            }
        }.padding(20)
    }
}

struct CalendarActions: ViewModifier {
    @EnvironmentObject var model: AppModel
    func body(content: Content) -> some View {
        content
            .toolbar {
                Button { model.chooseICS() } label: { Label("Import .ics…", systemImage: "calendar.badge.plus") }
                    .labelStyle(.titleAndIcon).disabled(model.state.isBusy)
            }
            .sheet(isPresented: Binding(get: { !model.eventCandidates.isEmpty }, set: { if !$0 { model.eventCandidates = [] } })) { ImportEventSheet() }
            .modifier(EditSheet())
    }
}

struct ImportEventSheet: View {
    @EnvironmentObject var model: AppModel
    @State private var selected = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add an event to the Newton").font(.headline)
            List(model.eventCandidates.indices, id: \.self, selection: Binding(get: { selected }, set: { selected = $0 ?? selected })) { i in
                let e = model.eventCandidates[i]
                Text("\(EntryEdit.dateText(e.startMinutes)) · \(e.duration) min · \(e.title)")
            }.frame(width: 460, height: 200)
            Text("One event at a time. Location, notes, invitees and alarms are left out.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { model.eventCandidates = [] }.keyboardShortcut(.cancelAction)
                Button("Add to Newton") {
                    guard model.eventCandidates.indices.contains(selected) else { return }
                    let e = model.eventCandidates[selected]
                    model.eventCandidates = []
                    DispatchQueue.main.async { model.addEvent(title: e.title, startMinutes: e.startMinutes, duration: e.duration) }
                }.buttonStyle(.borderedProminent)
            }
        }.padding(20)
    }
}

struct TaskActions: ViewModifier {
    @EnvironmentObject var model: AppModel
    @State private var adding = false
    @State private var text = ""
    @State private var day = Date()
    func body(content: Content) -> some View {
        content
            .toolbar {
                Button { text = ""; day = Date(); adding = true } label: { Label("New to-do…", systemImage: "plus") }
                    .labelStyle(.titleAndIcon).disabled(model.state.isBusy)
            }
            .sheet(isPresented: $adding) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("New to-do on the Newton").font(.headline)
                    TextField("What", text: $text).frame(width: 380)
                    DatePicker("Day", selection: $day, displayedComponents: .date)
                    HStack {
                        Spacer()
                        Button("Cancel") { adding = false }.keyboardShortcut(.cancelAction)
                        Button("Add to Newton") {
                            let t = text.trimmingCharacters(in: .whitespacesAndNewlines), d = day
                            adding = false
                            DispatchQueue.main.async { model.addTodo(t, day: d) }
                        }.buttonStyle(.borderedProminent).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }.padding(20)
            }
            .modifier(EditSheet())
    }
}
