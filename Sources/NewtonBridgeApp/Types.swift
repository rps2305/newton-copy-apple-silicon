import Foundation
import SwiftUI

enum ConnectionState: Equatable {
    case idle, preparingAdapter, waitingForNewton, connected, reading, installing, done, failed

    var label: String {
        switch self {
        case .idle: return "Not connected"
        case .preparingAdapter: return "Preparing adapter…"
        case .waitingForNewton: return "Waiting for Newton"
        case .connected: return "Connected"
        case .reading: return "Reading (read-only)…"
        case .installing: return "Installing (writes to the Newton)…"
        case .done: return "Finished"
        case .failed: return "Failed"
        }
    }
    var isBusy: Bool { [.preparingAdapter, .waitingForNewton, .connected, .reading, .installing].contains(self) }
    var color: Color {
        switch self {
        case .connected, .reading, .done: return .green
        case .failed: return .red
        case .installing: return .orange
        case .waitingForNewton, .preparingAdapter: return .orange
        case .idle: return .secondary
        }
    }
}

struct LogEntry: Identifiable {
    enum Kind: String { case rx = "RX", tx = "TX", info = "INFO", error = "ERR" }
    let id = UUID()
    let time: TimeInterval
    let kind: Kind
    let bytes: Data
    let note: String

    var hex: String { bytes.prefix(48).map { String(format: "%02x", $0) }.joined(separator: " ") + (bytes.count > 48 ? " …" : "") }
    var ascii: String { String(bytes.prefix(48).map { $0 >= 32 && $0 < 127 ? Character(UnicodeScalar($0)) : "." }) }
}

enum NavItem: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard", connection = "Connection", device = "Device Information", storage = "Storage"
    case contacts = "Contacts", calendar = "Calendar", tasks = "Tasks", notes = "Notes", documents = "Documents", checklists = "Checklists", diagnostics = "Diagnostics", settings = "Settings"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .dashboard: return "square.grid.2x2"
        case .connection: return "cable.connector"
        case .device: return "info.circle"
        case .storage: return "internaldrive"
        case .contacts: return "person.crop.rectangle.stack"
        case .calendar: return "calendar"
        case .tasks: return "checklist"
        case .notes: return "note.text"
        case .documents: return "doc.text"
        case .checklists: return "checklist.checked"
        case .diagnostics: return "waveform.path.ecg"
        case .settings: return "gearshape"
        }
    }
}

extension Color {
    /// Muted green reminiscent of the Newton MessagePad's LCD/casing accents.
    static let newtonGreen = Color(red: 0.30, green: 0.46, blue: 0.38)
}
