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
    @State private var approvalDomain: String?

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
                    ViewThatFits(in: .horizontal) {
                        HStack { actions(for: domain) }
                        VStack(alignment: .leading) { actions(for: domain) }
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
        .senderDomainApproval(domain: $approvalDomain)
        .refreshable { await store.syncSenderDecisions() }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            if store.canUndoReview {
                ToolbarItem(placement: .primaryAction) { Button("Undo") { store.undoSenderDecision() } }
            }
        }
    }

    @ViewBuilder private func actions(for domain: String) -> some View {
        if decision != .allowed { Button("Allow domain…") { approvalDomain = domain } }
        if decision != .declined { Button("Decline", role: .destructive) { store.decide(domain, .declined) } }
        if decision != .pending { Button("Review again") { store.decide(domain, .pending) } }
    }
}

extension View {
    func senderDomainApproval(domain: Binding<String?>) -> some View {
        modifier(SenderDomainApproval(domain: domain))
    }
}

private struct SenderDomainApproval: ViewModifier {
    @EnvironmentObject private var store: InboxStore
    @Binding var domain: String?

    func body(content: Content) -> some View {
        content.alert("Allow mail from \(domain ?? "this domain")?", isPresented: Binding(
            get: { domain != nil }, set: { if !$0 { domain = nil } }
        ), presenting: domain) { name in
            Button("Allow domain") { store.decide(name, .allowed) }
            Button("Cancel", role: .cancel) { }
        } message: { _ in
            Text(store.demo
                 ? "Mail from this domain goes to your Inbox. When you open formatted mail in the Inbox online, remote images load automatically. This can tell the sender you’ve opened the message. Preview choices clear when you leave."
                 : "Mail from this domain goes to your Inbox. When you open formatted mail in the Inbox online, remote images load automatically. This can tell the sender you’ve opened the message. Your choice syncs through iCloud Mail.")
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
