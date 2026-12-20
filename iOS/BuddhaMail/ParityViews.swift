import SwiftUI

struct MoveTargets: View {
    @EnvironmentObject var store: InboxStore
    var select: (Mailbox, String?) -> Void

    var body: some View {
        ForEach([Mailbox.inbox, .archive, .trash, .sent]) { box in
            Button(box.rawValue, systemImage: box.systemName) { select(box, nil) }
        }
        if !store.customFolders.isEmpty { Divider() }
        ForEach(store.customFolders, id: \.self) { name in
            Button(IMAP.folderName(name), systemImage: "folder") { select(.inbox, name) }
        }
    }
}

struct DomainReviewView: View {
    @EnvironmentObject var store: InboxStore
    @Environment(\.dismiss) private var dismiss
    @State private var decision: DomainDecision = .pending

    var body: some View {
        List {
            Picker("Status", selection: $decision) {
                Text("Pending").tag(DomainDecision.pending)
                Text("Allowed").tag(DomainDecision.allowed)
                Text("Declined").tag(DomainDecision.declined)
            }.pickerStyle(.segmented)
            let domains = store.reviewDomains(decision)
            if domains.isEmpty {
                ContentUnavailableView("No domains", systemImage: "person.crop.rectangle")
            }
            ForEach(domains, id: \.self) { domain in
                Section {
                    ForEach(store.reviewMessages(domain)) { message in
                        NavigationLink {
                            ReaderView(id: message.id)
                        } label: {
                            MessageRow(m: message)
                        }
                    }
                    HStack {
                        if decision != .allowed { Button("Allow") { store.decide(domain, .allowed) } }
                        if decision != .declined { Button("Decline", role: .destructive) { store.decide(domain, .declined) } }
                        if decision != .pending { Button("Review again") { store.decide(domain, .pending) } }
                    }.buttonStyle(.bordered)
                } header: { Text(verbatim: domain) }
            }
            if let warning = store.reviewSyncWarning {
                SenderSyncWarningRow(reason: warning)
            }
            Text(store.demo ? "Sample choices clear when you exit preview."
                 : "Allow, Decline and Review again sync through this iCloud Mail account. Declined mail stays here. Offline choices sync when you reconnect.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .navigationTitle("Sender Review")
        .refreshable { await store.syncSenderDecisions() }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            if store.canUndoReview {
                ToolbarItem(placement: .primaryAction) { Button("Undo") { store.undoSenderDecision() } }
            }
        }
    }
}

struct SenderSyncWarningRow: View {
    @EnvironmentObject private var store: InboxStore
    let reason: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Label("Sender choices haven’t synced yet.", systemImage: "icloud.slash")
                Text(reason).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if store.canRetrySenderSync {
                Button { Task { await store.syncSenderDecisions() } } label: {
                    Text("Retry").frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.borderless)
                .disabled(store.syncingReview)
                .accessibilityLabel("Retry sender sync")
            }
        }
        .font(.footnote)
    }
}
