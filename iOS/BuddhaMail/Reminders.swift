import EventKit
import SwiftUI
import UIKit

private struct MessageTaskSource {
    var title: String
    var context: String

    init(_ message: Message) {
        title = message.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { title = "Email follow-up" }
        var lines = [title, "From \(message.address)"]
        if message.date != .distantPast { lines.append(message.date.formatted()) }
        if !message.mid.isEmpty { lines.append("Message-ID \(message.mid)") }
        context = lines.joined(separator: "\n")
    }
}

struct MessageNotesShare: View {
    let message: Message

    var body: some View {
        let context = MessageTaskSource(message).context
        let excerpt = String(message.body.prefix(12_000))
        ShareLink(item: excerpt.isEmpty ? context : context + "\n\n" + excerpt) {
            Label("Share to Notes", systemImage: "square.and.arrow.up")
        }
    }
}

private struct ReminderRow: Identifiable {
    let id: String
    let title: String
    let notes: String
    let listID: String
    let due: Date?
    let hasDueTime: Bool
    let completed: Bool

    init(_ reminder: EKReminder) {
        id = reminder.calendarItemIdentifier
        title = reminder.title ?? ""
        notes = reminder.notes ?? ""
        listID = reminder.calendar.calendarIdentifier
        due = reminder.dueDateComponents.flatMap {
            ($0.calendar ?? Calendar.current).date(from: $0)
        }
        hasDueTime = reminder.dueDateComponents?.hour != nil
        completed = reminder.isCompleted
    }
}

private struct ReminderDraft: Identifiable {
    let id = UUID()
    var existing: ReminderRow?
    var listID: String
    var title: String
    var notes: String
    var useDueDate: Bool
    var dueDate: Date

    init(listID: String, source: MessageTaskSource? = nil, existing: ReminderRow? = nil) {
        self.existing = existing
        self.listID = existing?.listID ?? listID
        title = existing?.title ?? source?.title ?? ""
        notes = existing?.notes ?? source?.context ?? ""
        useDueDate = existing?.due != nil
        dueDate = existing?.due ?? Date.now.addingTimeInterval(3600)
    }

    var validTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var selectedDueDate: Date? { useDueDate ? dueDate : nil }
}

private enum ReminderIssue: LocalizedError {
    case permission, listUnavailable, reminderUnavailable, loadFailed, emptyTitle

    var errorDescription: String? {
        switch self {
        case .permission: "Allow Buddha Mail to access Reminders in Settings."
        case .listUnavailable: "Choose an editable Reminders list."
        case .reminderUnavailable: "This reminder moved or is no longer available. Refresh the list."
        case .loadFailed: "Reminders could not be loaded. Try refreshing."
        case .emptyTitle: "Enter a reminder title."
        }
    }
}

@MainActor
private final class ReminderAccess: ObservableObject {
    private let eventStore = EKEventStore()
    @Published private(set) var authorization = EKEventStore.authorizationStatus(for: .reminder)
    @Published private(set) var lists: [EKCalendar] = []

    var writableLists: [EKCalendar] { lists.filter(\.allowsContentModifications) }

    func refreshLists() {
        authorization = EKEventStore.authorizationStatus(for: .reminder)
        lists = authorization == .fullAccess ? eventStore.calendars(for: .reminder).sorted {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        } : []
    }

    func requestAccess() async throws {
        defer { refreshLists() }
        _ = try await eventStore.requestFullAccessToReminders()
    }

    func rows(listID: String) async throws -> [ReminderRow] {
        guard let list = lists.first(where: { $0.calendarIdentifier == listID }) else { return [] }
        let predicate = eventStore.predicateForReminders(in: [list])
        let items: [ReminderRow]? = await withCheckedContinuation { continuation in
            eventStore.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: reminders?.map(ReminderRow.init))
            }
        }
        guard let items else { throw ReminderIssue.loadFailed }
        return items.sorted {
            if $0.completed != $1.completed { return !$0.completed }
            if $0.due != $1.due { return ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    func save(_ draft: ReminderDraft) throws {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            throw ReminderIssue.permission
        }
        guard let list = eventStore.calendar(withIdentifier: draft.listID),
              list.allowsContentModifications else { throw ReminderIssue.listUnavailable }
        guard !draft.validTitle.isEmpty else { throw ReminderIssue.emptyTitle }

        let reminder = try draft.existing.map(find) ?? EKReminder(eventStore: eventStore)
        reminder.calendar = list
        reminder.title = draft.validTitle
        reminder.notes = draft.notes.isEmpty ? nil : draft.notes
        if draft.selectedDueDate != draft.existing?.due {
            let locationAlarms = reminder.alarms?.filter { $0.structuredLocation != nil } ?? []
            if let date = draft.selectedDueDate {
                let components = Calendar.current.dateComponents(
                    [.calendar, .timeZone, .year, .month, .day, .hour, .minute], from: date
                )
                reminder.dueDateComponents = components
                if reminder.startDateComponents == nil { reminder.startDateComponents = components }
                reminder.alarms = locationAlarms + [EKAlarm(absoluteDate: date)]
            } else {
                reminder.dueDateComponents = nil
                reminder.alarms = locationAlarms
            }
        }
        try eventStore.save(reminder, commit: true)
    }

    func toggle(_ row: ReminderRow) throws {
        let reminder = try find(row)
        reminder.isCompleted.toggle()
        try eventStore.save(reminder, commit: true)
    }

    private func find(_ row: ReminderRow) throws -> EKReminder {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            throw ReminderIssue.permission
        }
        guard let reminder = eventStore.calendarItem(withIdentifier: row.id) as? EKReminder,
              reminder.calendar.calendarIdentifier == row.listID else {
            throw ReminderIssue.reminderUnavailable
        }
        guard reminder.calendar.allowsContentModifications else { throw ReminderIssue.listUnavailable }
        return reminder
    }
}

struct RemindersView: View {
    private let source: MessageTaskSource?
    @StateObject private var access = ReminderAccess()
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var listID = ""
    @State private var rows: [ReminderRow] = []
    @State private var rowsListID = ""
    @State private var draft: ReminderDraft?
    @State private var error: String?
    @State private var loading = false
    @State private var requesting = false
    @State private var showCompleted = false
    @State private var revision = 0

    init() { source = nil }
    init(message: Message) { source = MessageTaskSource(message) }

    var body: some View {
        Group {
            if access.authorization == .fullAccess {
                if let source {
                    if let list = access.writableLists.first {
                        ReminderEditor(
                            draft: ReminderDraft(listID: list.calendarIdentifier, source: source),
                            access: access,
                            close: { dismiss() }
                        )
                    } else {
                        noWritableLists
                    }
                } else {
                    listView
                }
            } else {
                permissionView
            }
        }
        .navigationTitle(source == nil ? "Tasks & Reminders" : "Add reminder")
        .toolbar {
            if source != nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .task { refresh() }
        .task(id: LoadKey(list: listID, revision: revision)) {
            guard source == nil, access.authorization == .fullAccess else { return }
            let requestedList = listID
            loading = true
            do {
                let updated = try await access.rows(listID: requestedList)
                guard !Task.isCancelled else { return }
                rows = updated
                rowsListID = requestedList
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            loading = false
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
        .sheet(item: $draft) { value in
            NavigationStack {
                ReminderEditor(draft: value, access: access) {
                    draft = nil
                    refresh()
                }
                .navigationTitle(value.existing == nil ? "Add reminder" : "Edit reminder")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { draft = nil }
                    }
                }
            }
        }
        .alert("Reminders", isPresented: Binding(get: { error != nil }, set: {
            if !$0 { error = nil }
        })) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(verbatim: error ?? "")
        }
    }

    private struct LoadKey: Equatable {
        let list: String
        let revision: Int
    }

    private var permissionView: some View {
        ContentUnavailableView {
            Label("Reminders access", systemImage: "checklist")
        } description: {
            Text("Allow full access to view and manage your Reminders lists in Buddha Mail.")
        } actions: {
            if requesting {
                ProgressView()
            } else if access.authorization == .notDetermined {
                Button("Allow Access") {
                    requesting = true
                    Task {
                        do { try await access.requestAccess() }
                        catch { self.error = error.localizedDescription }
                        requesting = false
                        refresh()
                    }
                }.buttonStyle(.borderedProminent)
            } else if let settings = URL(string: UIApplication.openSettingsURLString) {
                Button("Open Settings") { openURL(settings) }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private var noWritableLists: some View {
        ContentUnavailableView {
            Label("No editable lists", systemImage: "checklist")
        } description: {
            Text("Create a list in Apple Reminders, then refresh.")
        } actions: {
            Button("Refresh", action: refresh)
        }
    }

    private var listView: some View {
        List {
            if access.lists.isEmpty {
                noWritableLists
            } else {
                Picker("List", selection: $listID) {
                    ForEach(access.lists, id: \.calendarIdentifier) { list in
                        Text(verbatim: list.title).tag(list.calendarIdentifier)
                    }
                }
                if loading || rowsListID != listID {
                    ProgressView("Loading reminders…")
                } else if rows.isEmpty {
                    Text("This list has no reminders.").foregroundStyle(.secondary)
                } else {
                    Section("Scheduled reminders") {
                        ForEach(rows.filter { $0.due != nil && !$0.completed }, content: rowView)
                    }
                    Section("Tasks") {
                        ForEach(rows.filter { $0.due == nil && !$0.completed }, content: rowView)
                    }
                    if rows.allSatisfy({ $0.completed }) {
                        Text("No active tasks or reminders.").foregroundStyle(.secondary)
                    }
                    if rows.contains(where: { $0.completed }) {
                        Button(showCompleted ? "Hide completed" : "Show completed") { showCompleted.toggle() }
                        if showCompleted {
                            Section("Completed") {
                                ForEach(rows.filter { $0.completed }, content: rowView)
                            }
                        }
                    }
                }
            }
        }
        .refreshable { refresh() }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(action: refresh) {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                if let destination = access.writableLists.first(where: { $0.calendarIdentifier == listID })
                    ?? access.writableLists.first {
                    Menu {
                        Button("New task") { draft = ReminderDraft(listID: destination.calendarIdentifier) }
                        Button("New reminder") {
                            var value = ReminderDraft(listID: destination.calendarIdentifier)
                            value.useDueDate = true
                            draft = value
                        }
                    } label: { Label("Add", systemImage: "plus") }
                }
            }
        }
    }

    private func rowView(_ row: ReminderRow) -> some View {
        let writable = access.writableLists.contains { $0.calendarIdentifier == row.listID }
        return HStack(alignment: .top, spacing: 14) {
            Button {
                do {
                    try access.toggle(row)
                    refresh()
                } catch { self.error = error.localizedDescription }
            } label: {
                Image(systemName: row.completed ? "checkmark.circle.fill" : "circle")
                    .imageScale(.large)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(row.completed ? "Reopen reminder" : "Complete reminder")
            .disabled(!writable)

            Button {
                draft = ReminderDraft(listID: row.listID, existing: row)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: row.title).strikethrough(row.completed)
                    if let due = row.due {
                        Text(due.formatted(date: .abbreviated, time: row.hasDueTime ? .shortened : .omitted))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if !row.notes.isEmpty {
                        Text(verbatim: row.notes).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!writable)
        }
    }

    private func refresh() {
        access.refreshLists()
        if !access.lists.contains(where: { $0.calendarIdentifier == listID }) {
            listID = access.lists.first?.calendarIdentifier ?? ""
        }
        revision += 1
    }
}

private struct ReminderEditor: View {
    @State var draft: ReminderDraft
    @ObservedObject var access: ReminderAccess
    let close: () -> Void
    @State private var error: String?

    var body: some View {
        Form {
            Picker("List", selection: $draft.listID) {
                ForEach(access.writableLists, id: \.calendarIdentifier) { list in
                    Text(verbatim: list.title).tag(list.calendarIdentifier)
                }
            }
            TextField("Title", text: $draft.title)
            TextField("Notes", text: $draft.notes, axis: .vertical).lineLimit(3...10)
            Toggle("Due date", isOn: $draft.useDueDate)
            if draft.useDueDate {
                DatePicker("Date and time", selection: $draft.dueDate)
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    do {
                        try access.save(draft)
                        close()
                    } catch { self.error = error.localizedDescription }
                }.disabled(draft.validTitle.isEmpty)
            }
        }
        .alert("Couldn’t save reminder", isPresented: Binding(get: { error != nil }, set: {
            if !$0 { error = nil }
        })) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(verbatim: error ?? "")
        }
    }
}
