import Foundation

extension Tests {
    @MainActor static func verifyArchiveEngine() async throws {
        let old = try JSONDecoder().decode(Preferences.self, from: Data(#"{"left":"Archive","right":"Delete","smart":false}"#.utf8))
        try check(old.left == .trash && old.right == .archive && old.showSwipeMigrationNotice && !old.smart,
                  "Old default right Delete becomes Archive with notice and other settings intact")
        let custom = try JSONDecoder().decode(Preferences.self, from: Data(#"{"left":"Pin / unpin","right":"Off"}"#.utf8))
        try check(custom.left == .pin && custom.right == .off && !custom.showSwipeMigrationNotice, "Deliberate swipe choices survive migration")
        var modern = Preferences()
        modern.right = .trash
        let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(modern))
        try check(restored.right == .trash && !restored.showSwipeMigrationNotice, "A newly chosen tap-only Delete survives a restart")

        let store = InboxStore(moveDelay: 2)
        store.preview()
        let template = store.visible[0]
        let rows = (1...20).map { i -> Message in
            var m = template
            m.uid = i
            m.mid = "<sample-\(i)@example.com>"
            m.subject = "Rapid swipe #\(i)"
            m.date = template.date.addingTimeInterval(-Double(i))
            return m
        }
        store.mail = rows
        store.busy = true
        for (i,m) in rows.enumerated() {
            store.move([m], to: .archive)
            guard store.visible.count == rows.count - i - 1, store.archiveUndos.count == i + 1 else {
                throw BrokenTest(label: "Lost or delayed archive at row \(i + 1)")
            }
            if i < 4 { try await Task.sleep(for:.milliseconds(100)) }
        }
        store.busy = false
        try check(store.archiveUndos.count == 20 && Set(store.archiveUndos.map(\.id)).count == 20 && !store.showInboxZero,
                  "Accepted 5 actions 100 ms apart then 15 more during refresh, each with immediate removal and independent Undo")
        store.move([rows[3]],to:.archive)
        try check(store.archiveUndos.count == 20 && store.notice == nil, "A duplicate swipe cannot queue a second move")
        guard let chosen = store.archiveUndos.first(where: { $0.title.hasSuffix("#4") }) else { throw BrokenTest(label:"Missing individual Undo") }
        store.undoArchive(chosen.id)
        try check(store.visible.map(\.id) == [rows[3].id] && store.archiveUndos.count == 19, "Undo restores only the selected row")
        store.query = "Rapid swipe"
        try check(store.visible.count == 1, "Search cannot resurrect a pending archive")
        store.query = ""
        try await waitForState("the rapid archive batch to commit") {
            store.archiveUndos.isEmpty && store.mail.filter(\.isInbox).map(\.id) == [rows[3].id]
        }
        try check(store.visible.map(\.id) == [rows[3].id] && store.archiveUndos.isEmpty, "Separate archive deadlines drain without blocking the restored message")
        await store.choose(.archive)
        try check(store.visible.count == 19 && Set(store.visible.map(\.mid)).count == 19 && store.visible.allSatisfy(\.read),
                  "Archive contains exactly the other 19 messages once each")
        store.disconnect()

        let changed = InboxStore()
        changed.preview()
        let initial = changed.visible[0]
        changed.move([initial],to:.archive)
        var replacement = initial
        replacement.validity += 1
        changed.accept(Page(rows:[replacement],before:nil,validity:replacement.validity),box:.inbox,older:false,name:nil)
        try check(changed.archiveNeedsReview && changed.archiveUndos.isEmpty && changed.visible.map(\.id) == [replacement.id],
                  "An Inbox epoch change retains the old action for review and leaves a reused UID visible")
        changed.dismissUncertainArchives()
        try check(!changed.archiveNeedsReview && changed.visible.count == 1, "Dismissing a stale action does not move replacement mail")
        changed.disconnect()

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let url = try ArchiveJournal.url(account:"ONE@example.com",root:folder)
        let sameURL = try ArchiveJournal.url(account:" one@example.com ",root:folder)
        let otherURL = try ArchiveJournal.url(account:"two@example.com",root:folder)
        try check(url == sameURL && url != otherURL && !url.path.contains("@"), "Archive files are scoped to a normalized account")
        let now = Date(), group = UUID()
        let a = ArchiveEntry(rows[0],group:group,deadline:now.addingTimeInterval(4),markRead:false,completeStep:false)
        let b = ArchiveEntry(rows[1],group:group,deadline:a.deadline,markRead:false,completeStep:false)
        var c = ArchiveEntry(rows[2],group:UUID(),deadline:now,markRead:true,completeStep:true)
        c.phase = .checking
        c.destination = "Archive"
        var journal: ArchiveJournal? = try ArchiveJournal(file:url)
        try journal?.write([a,b,c])
        journal = nil
        let reopened = try ArchiveJournal(file:url)
        let separate = try ArchiveJournal(file:otherURL)
        try check(reopened.entries.count == 3 && separate.entries.isEmpty, "Restart restores actions without leaking pending UIDs between accounts")
        try check(reopened.ready(at:now) == [c] && reopened.ready(at:a.deadline).count == 3, "Interrupted requests need verification while Undo windows survive restart")
        try check(try !reopened.cancel(group,now:a.deadline), "An expired Undo cannot cancel a dispatched batch")
        try check(try reopened.cancel(group,now:now) && reopened.entries.count == 1, "One bulk Undo cancels the whole group atomically")
        var newEpoch = rows[2]; newEpoch.validity += 1
        var otherPath = rows[2]; otherPath.sourceServerPath = "Other"
        try check(c.matches(rows[2]) && !c.matches(newEpoch) && !c.matches(otherPath), "Stale UID epochs and unrelated paths never match")
        c.phase = .review
        try reopened.write([c])
        try check(reopened.ready(at:a.deadline).isEmpty, "Ambiguous moves wait for manual review")
        c.phase = .confirmed
        try reopened.write([c])
        let afterAck = try ArchiveJournal(file:url)
        try check(afterAck.entries[c.id] == c && afterAck.ready(at:a.deadline).isEmpty, "A saved receipt prevents another move after relaunch")
        try afterAck.write(removing:[c.id])
        try check(try ArchiveJournal(file:url).entries.isEmpty, "Acknowledged receipts can be retired durably")
    }
}
