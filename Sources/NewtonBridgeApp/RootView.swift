import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @State private var selection: NavItem? = .dashboard

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(NavItem.allCases) { s in
                    Label(s.rawValue, systemImage: s.symbol).tag(s)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) { VStack(spacing: 8) { PendingBox(); StatusPill().padding(10) } }
        } detail: {
            switch selection ?? .dashboard {
            case .dashboard: DashboardView()
            case .connection: ConnectionView()
            case .device: DeviceView()
            case .storage: StorageView().modifier(InstallPackageAction()).navigationTitle("Storage")
            case .contacts: ContactsView().modifier(ImportContactAction()).modifier(EditSheet()).navigationTitle("Contacts")
            case .calendar: CalendarView().modifier(CalendarActions()).navigationTitle("Calendar")
            case .tasks: TasksView().modifier(TaskActions()).navigationTitle("Tasks")
            case .notes: NotesView().modifier(NewNoteAction()).modifier(EditSheet()).navigationTitle("Notes")
            case .documents: DocumentsView()
            case .checklists: ChecklistsView()
            case .diagnostics: DiagnosticsView()
            case .settings: SettingsView()
            }
        }
        .onAppear {
            let a = CommandLine.arguments
            model.loadPending()
            if !a.contains(where: { $0.hasPrefix("--auto") || $0 == "--load-backup" }) && model.contacts.isEmpty && !model.state.isBusy { model.loadSaved() }
            if a.contains("--auto-read") { model.connectAndRead() }
            if a.contains("--auto-full-backup") { model.connectAndRead(fullBackup: true) }
            if a.contains("--auto-quick-read") { model.connectAndRead(quick: true) }
            if let i = a.firstIndex(of: "--screen"), i + 1 < a.count, let n = NavItem(rawValue: a[i + 1]) { selection = n }
            if let i = a.firstIndex(of: "--load-backup"), i + 1 < a.count { model.loadBackup(URL(fileURLWithPath: a[i + 1])) }
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }
}

struct StatusPill: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(model.state.color).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.state.label).font(.callout.weight(.medium))
                Text(model.statusDetail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct ScreenHeader: View {
    let title: String, subtitle: String?
    init(_ t: String, _ s: String? = nil) { title = t; subtitle = s }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.largeTitle.weight(.semibold))
            if let subtitle { Text(subtitle).foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct EmptyHint: View {
    let symbol: String, text: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 38)).foregroundStyle(.tertiary)
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
