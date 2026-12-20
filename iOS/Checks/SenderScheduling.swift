import Foundation

extension Tests {
    @MainActor static func verifySenderScheduling() throws {
        var schedule = SenderSyncSchedule()
        try check(!schedule.shouldWarn && schedule.nextDelay == .seconds(15),
                  "Sender sync polls independently every 15 seconds when healthy")
        let retryDelays = [2, 5, 15, 30, 60, 60]
        for (index, seconds) in retryDelays.enumerated() {
            schedule.finish(success: false)
            try check(schedule.nextDelay == .seconds(seconds) && schedule.shouldWarn == (index >= 2),
                      "Sender failure \(index + 1): retry after \(seconds) seconds, warn after the third failure")
        }
        schedule.finish(success: true)
        try check(schedule.failures == 0 && !schedule.shouldWarn && schedule.nextDelay == .seconds(15),
                  "Successful sender sync clears warnings and restores the poll interval")
        let limitedAt = ContinuousClock.now
        schedule.throttle(now: limitedAt)
        try check(!schedule.resumeIfReady(now: limitedAt.advanced(by: .seconds(299))) &&
                  schedule.resumeIfReady(now: limitedAt.advanced(by: .seconds(300))),
                  "A rate limit prevents new sender sign-ins for five minutes")
        schedule.rejectLogin()
        var updatedSignIn = SenderSyncSchedule()
        try check(!schedule.resumeIfReady(now: limitedAt.advanced(by: .seconds(900))) && updatedSignIn.resumeIfReady(),
                  "A rejected password prevents retries until sign-in is updated")

        let phone = InboxStore()
        phone.preview()
        defer { phone.disconnect() }
        guard let sample = phone.visible.first, let domain = phone.reviewDomain(of: sample) else {
            throw BrokenTest(label: "Sample sender missing")
        }
        phone.move([sample], to: .trash)
        phone.unread = true
        phone.busy = true
        phone.decide(domain, .declined)
        phone.busy = false
        try check(phone.reviewStatus(sample) == .declined && phone.canUndoReview && phone.undoTitle != nil && phone.unread,
                  "Sender choices apply during mailbox activity and preserve the unread filter")
        phone.undoSenderDecision()
        try check(phone.reviewStatus(sample) == .allowed && !phone.canUndoReview && phone.undoTitle != nil,
                  "Undoing a sender choice leaves the pending move intact")
        phone.undo()
        try check(phone.undoTitle == nil && phone.visible.contains(where: { $0.id == sample.id }),
                  "The pending move retains its own Undo")
    }
}
