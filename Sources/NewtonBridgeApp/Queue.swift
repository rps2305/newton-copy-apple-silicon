import SwiftUI
import NewtonCore

/// Changes are made in the app first (and shown at once); they are written at the next connection.
extension AppModel {
    var pendingFile: URL { currentFolder.deletingLastPathComponent().appendingPathComponent("pending.json") }

    func loadPending() {
        pending = FileManager.default.contents(atPath: pendingFile.path).flatMap { try? JSONDecoder().decode([PendingChange].self, from: $0) } ?? []
    }

    func savePending() {
        do {
            try FileManager.default.createDirectory(at: pendingFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(pending).write(to: pendingFile, options: .atomic)
        } catch { errorMessage = "The waiting changes could not be saved: \(error.localizedDescription)" }
    }

    /// `old` is the entry as shown now (nil for a new one). Repeated edits of one entry stay one change.
    func queue(soup: String, old: NSOFValue?, new: NSOFValue) {
        if let old, let i = pending.firstIndex(where: { $0.soup == soup && $0.newValue == old }) {
            pending[i].new = NSOFEncoder.encode(new); pending[i].problem = nil
        } else {
            pending.append(PendingChange(soup: soup, original: old, new: new))
        }
        savePending()
        if let old { replace(old, with: new, soup: soup) } else { show(new, soup: soup) }
        statusDetail = "Saved in the app. Send it to the Newton when you are ready."
    }

    /// Adds a new entry to the lists on screen.
    func show(_ v: NSOFValue, soup: String) {
        let folder = runFolder
        runFolder = nil
        addEntry(soup: soup, value: v, raw: Data())
        runFolder = folder
    }

    /// Lays the waiting changes over freshly loaded data.
    func applyPending() {
        for c in pending {
            if let old = c.originalValue { replace(old, with: c.newValue, soup: c.soup) } else { show(c.newValue, soup: c.soup) }
        }
    }

    /// Drops a waiting change and shows what the Newton had.
    func discard(_ c: PendingChange) {
        guard !state.isBusy else { return }
        pending.removeAll { $0.id == c.id }
        savePending()
        if let old = c.originalValue { replace(c.newValue, with: old, soup: c.soup) } else { remove(c.newValue, soup: c.soup) }
    }

    private func remove(_ v: NSOFValue, soup: String) {
        switch soup {
        case "Names": if let i = contacts.lastIndex(where: { $0.raw == v }) { contacts.remove(at: i) }
        case "Calendar": if let i = appointments.lastIndex(where: { $0.raw == v }) { appointments.remove(at: i) }
        case "Notes": if let i = notes.lastIndex(where: { $0.raw == v }) { notes.remove(at: i) }
        case "To Do List": if let i = todoEntries.lastIndex(of: v) { todoEntries.remove(at: i); rebuildTodos() }
        default: break
        }
    }

    func retry(_ c: PendingChange) {
        if let i = pending.firstIndex(where: { $0.id == c.id }) { pending[i].uncertain = false; pending[i].problem = nil; savePending() }
    }

    func sendPending() {
        guard !state.isBusy, pending.contains(where: { !$0.uncertain }), let serials = serialsAllowedToWrite() else { return }
        let sender = QueueSender(pending)
        var inFlight: UUID?
        let task = WriteTask(start: sender.start, handle: { [weak self] p in
            let r = sender.handle(p)
            var sending = false, outcome: Result<Void, RunnerError>?
            for e in r.events {
                switch e {
                case .sending(let id):
                    sending = true; inFlight = id
                    // Marked before the answer: if the connection drops now, it is not resent by itself.
                    DispatchQueue.main.async { self?.mark(id, uncertain: true, problem: "Sent, but not confirmed. Check on the Newton before sending again.") }
                case .done(let id, let written):
                    inFlight = nil
                    DispatchQueue.main.async { self?.sent(id, written: written) }
                case .failed(let id, let m):
                    let unsure = inFlight == id && (m.contains("check") || m.contains("Check"))
                    inFlight = nil
                    DispatchQueue.main.async { self?.mark(id, uncertain: unsure, problem: m) }
                case .finished: outcome = .success(())
                }
            }
            return (r.send, sending, outcome)
        })
        write(task, allowed: serials, success: "Sending finished.") { [weak self] in
            guard let self else { return }
            self.statusDetail = self.pending.isEmpty ? "All changes are on the Newton." : "\(self.pending.count) change(s) could not be written: see the list."
        }
    }

    private func mark(_ id: UUID, uncertain: Bool, problem: String) {
        if let i = pending.firstIndex(where: { $0.id == id }) { pending[i].uncertain = uncertain; pending[i].problem = problem; savePending() }
    }

    func sent(_ id: UUID, written: NSOFValue) {
        guard let c = pending.first(where: { $0.id == id }) else { return }
        pending.removeAll { $0.id == id }
        savePending()
        if let old = c.originalValue {
            replace(c.newValue, with: written, soup: c.soup)
            updateKept(old, with: written, soup: c.soup)
        } else {
            appendKept(written, soup: c.soup)
        }
    }

    func appendKept(_ v: NSOFValue, soup: String) {
        let dir = currentFolder.appendingPathComponent(soup)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try NSOFEncoder.encode(v).write(to: dir.appendingPathComponent("entry-added-\(UUID().uuidString.prefix(8)).nsof"))
        } catch { errorMessage = error.localizedDescription }
    }
}

/// Sidebar box: what is waiting, and the button that sends it.
struct PendingBox: View {
    @EnvironmentObject var model: AppModel
    @State private var showList = false
    var body: some View {
        if !model.pending.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button("\(model.pending.count) change(s) waiting") { showList = true }.buttonStyle(.link)
                    .popover(isPresented: $showList) { PendingList().frame(width: 360, height: 260) }
                Button("Send to Newton") { model.sendPending() }.buttonStyle(.borderedProminent)
                    .disabled(model.state.isBusy || !model.pending.contains { !$0.uncertain })
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
        }
    }
}

struct PendingList: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        List(model.pending) { c in
            VStack(alignment: .leading, spacing: 3) {
                Text("\(c.original == nil ? "New" : "Edited") · \(c.soup) · \(title(c))")
                if let p = c.problem { Text(p).font(.caption).foregroundStyle(.orange) }
                HStack {
                    if c.uncertain { Button("Send again") { model.retry(c) } }
                    Button("Discard") { model.discard(c) }
                }.disabled(model.state.isBusy)
            }
        }
    }
    private func title(_ c: PendingChange) -> String {
        let v = c.newValue
        switch c.soup {
        case "Names": return Contact(v)?.displayName ?? ""
        case "Calendar": return CalendarItem(v)?.title ?? ""
        case "Notes": return NewtonNote(v)?.displayTitle ?? ""
        default: return TodoItem.items(from: v).first?.text ?? ""
        }
    }
}
