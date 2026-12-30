import Foundation
import XCTest
@testable import Moji

final class PlanAgendaTests: XCTestCase {
    private var tokyo: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }
    private func date(_ raw: String) -> Date { ISO8601DateFormatter().date(from: raw)! }
    private var now: Date { date("2026-12-26T03:00:00Z") }
    private func plan(_ title: String, _ start: String, _ kind: ScheduleKind = .exactTime,
                      _ status: CheckInStatus = .planned) -> CheckInItem {
        CheckInItem(title: title, category: .study, scheduledStart: date(start),
                    plannedMinutes: 25, status: status, createdAt: now, scheduleKind: kind)
    }

    func testEveningUsesScheduleKindAndLocalClock() {
        var legacy = plan("old", "2026-12-26T14:59:59Z")
        legacy.scheduleKind = nil
        let items = [legacy, plan("18", "2026-12-26T09:00:00Z"),
                     plan("17", "2026-12-26T08:59:59Z"), plan("flag", "2026-12-25T15:00:00Z", .evening),
                     plan("all", "2026-12-26T10:00:00Z", .allDay)]
        let agenda = PlanAgenda(items, now: now, carriesOver: true, calendar: tokyo)
        XCTAssertEqual(agenda.today.daytime.map(\.title), ["17", "all"])
        XCTAssertEqual(agenda.today.evening.map(\.title), ["flag", "18", "old"])
        XCTAssertEqual(agenda.today.count, 5)
    }

    func testCarryOverDefersOnlyIdlePlansStartingDayThree() {
        let two = plan("two", "2026-12-24T04:00:00Z")
        let three = plan("three", "2026-12-23T14:59:59Z")
        let live = plan("live", "2026-12-18T05:00:00Z", .exactTime, .inProgress)
        let items = [two, three, live]
        let agenda = PlanAgenda(items, now: now, carriesOver: true, calendar: tokyo)
        XCTAssertEqual(agenda.held, [three])
        XCTAssertEqual(agenda.today.daytime, [live, two])
        XCTAssertEqual(agenda.pendingCounts[tokyo.startOfDay(for: now)], 2)
        let off = PlanAgenda(items, now: now, carriesOver: false, calendar: tokyo)
        XCTAssertEqual(off.today.daytime, [live])
        XCTAssertEqual(off.held, [three, two])
        let focused = PlanAgenda(items, now: now, carriesOver: true, calendar: tokyo, focusedID: three.id)
        XCTAssertTrue(focused.held.isEmpty)
        XCTAssertEqual(focused.today.evening, [three])
    }

    func testFinishedAndSkippedUseCompletionDayAndExcludeArchivedAndLogs() {
        var done = plan("done", "2026-12-10T03:00:00Z", .allDay, .completed)
        done.completedAt = now
        var skipped = plan("skip", "2026-12-27T02:00:00Z", .allDay, .skipped)
        skipped.completedAt = now.addingTimeInterval(-30)
        var archived = plan("archive", "2026-12-20T03:00:00Z")
        archived.isArchived = true
        var log = plan("log", "2026-12-28T03:00:00Z")
        log.kind = .completedLog
        let agenda = PlanAgenda([done, skipped, archived, log], now: now, carriesOver: true, calendar: tokyo)
        XCTAssertEqual(agenda.finished, [done, skipped])
        XCTAssertEqual(agenda.today.count, 0)
        XCTAssertTrue(agenda.held.isEmpty && agenda.future.isEmpty)
    }

    func testUpcomingUsesCreationOrderAndMergesConsecutiveEmptyDays() {
        var a = plan("a", "2026-12-27T15:00:00Z")
        a.createdAt = now.addingTimeInterval(-10)
        let b = plan("b", "2026-12-27T15:00:00Z")
        let last = plan("last", "2026-12-31T09:00:00Z")
        let agenda = PlanAgenda([last, b, a, plan("today", "2026-12-26T02:00:00Z")],
                                now: now, carriesOver: true, calendar: tokyo)
        XCTAssertEqual(agenda.future.count, 4)
        guard agenda.future.count == 4,
              case let .empty(one, end) = agenda.future[0],
              case let .plans(first) = agenda.future[1],
              case let .empty(from, through) = agenda.future[2],
              case let .plans(final) = agenda.future[3] else { return XCTFail("Unexpected agenda") }
        XCTAssertEqual(one, date("2026-12-26T15:00:00Z"))
        XCTAssertEqual(end, one)
        XCTAssertEqual(first.daytime, [a, b])
        XCTAssertEqual(agenda.pendingCounts[first.date], 2)
        XCTAssertEqual(from, date("2026-12-28T15:00:00Z"))
        XCTAssertEqual(through, date("2026-12-29T15:00:00Z"))
        XCTAssertEqual(final.evening, [last])
    }

    func testHeldActionsKeepHistoryAndRejectInvalidOrBlockedTargets() {
        var item = plan("read", "2026-12-21T10:12:00Z", .evening)
        item.repeatRule = .weekly
        item.sourceMemoID = UUID()
        let original = PlanSnapshot(checkInItems: [item])
        var state = original
        func apply(_ action: PlanAgenda.Decision, blocked: UUID? = nil, enabled: Bool = true) -> Bool {
            PlanAgenda.resolve(item.id, as: action, in: &state, now: now, carriesOver: enabled,
                               blockedID: blocked, calendar: tokyo)
        }
        XCTAssertFalse(apply(.later(now)))
        XCTAssertFalse(apply(.archive, blocked: item.id))
        XCTAssertEqual(state, original)
        XCTAssertTrue(apply(.today, enabled: false))
        state = original
        state.activeSession = ActiveSession(title: "read", category: .study, checkInItemID: item.id)
        XCTAssertFalse(apply(.archive))
        state = original
        XCTAssertTrue(apply(.today))
        var expected = item
        expected.scheduledStart = date("2026-12-26T10:12:00Z")
        XCTAssertEqual(state.checkInItems, [expected])
        XCTAssertFalse(apply(.archive))
        state = original
        XCTAssertTrue(apply(.later(date("2027-01-01T02:00:00Z"))))
        expected.scheduledStart = date("2027-01-01T10:12:00Z")
        XCTAssertEqual(state.checkInItems, [expected])
        state = original
        XCTAssertTrue(apply(.archive))
        expected = item
        expected.isArchived = true
        XCTAssertEqual(state.checkInItems, [expected])
    }

    func testDayThresholdAndWallTimeAcrossDST() {
        var zone = tokyo
        zone.timeZone = TimeZone(identifier: "America/New_York")!
        let item = plan("spring", "2026-03-06T04:30:00Z") // Mar 5, 23:30 local
        let today = date("2026-03-08T07:15:00Z")
        var state = PlanSnapshot(checkInItems: [item])
        XCTAssertTrue(PlanAgenda.resolve(item.id, as: .today, in: &state, now: today,
                                         carriesOver: true, calendar: zone))
        XCTAssertEqual(state.checkInItems.first?.scheduledStart, date("2026-03-09T03:30:00Z"))
    }
}

final class MemoChangesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_200_000)
    private let origin = ContinuousClock().now
    private func tick(_ milliseconds: Int) -> ContinuousClock.Instant {
        origin.advanced(by: .milliseconds(milliseconds))
    }
    private func memo(_ text: String) -> MemoItem {
        MemoItem(content: text, createdAt: now, updatedAt: now)
    }

    func testTypingCoalescesByIDAndFlushDoesNotWaitForIdle() {
        var q = MemoChanges()
        var a = memo("first")
        let b = memo("second")
        q.edit(a, at: now, tick: tick(0))
        q.edit(b, at: now, tick: tick(100))
        a.content = "first revised"
        q.edit(a, at: now, tick: tick(400))
        XCTAssertTrue(q.due(at: tick(599)).isEmpty)
        let first = q.due(at: tick(600))
        XCTAssertEqual(first.saves, [b])
        q.committed(first)
        XCTAssertTrue(q.due(at: tick(899)).isEmpty)
        XCTAssertEqual(q.due(at: tick(900)).saves, [a])
        let flush = q.due(at: tick(700), flushEdits: true)
        XCTAssertEqual(flush.saves, [a])
        q.committed(flush)
        XCTAssertNil(q.nextDeadline)
    }

    func testEmptyDraftIsIgnoredAndChecklistKeepsIdentityAndOriginalText() {
        var q = MemoChanges()
        var m = memo("body")
        q.edit(m, at: now, tick: tick(0))
        m.content = " \n "
        q.edit(m, at: now, tick: tick(10))
        XCTAssertTrue(q.drafts.isEmpty)
        let item = MemoChecklistItem(text: "keep", isCompleted: true)
        m.mode = .checklist
        m.checklistItems = [MemoChecklistItem(text: "  "), item]
        m.content = "原文"
        q.edit(m, at: now, tick: tick(25))
        var stored = m
        stored.isPinned = true
        stored.createdAt = now.addingTimeInterval(-100)
        var state = PlanSnapshot(memos: [stored])
        q.due(at: tick(525)).apply(to: &state)
        XCTAssertEqual(state.memos.first?.checklistItems, [item])
        XCTAssertEqual(state.memos.first?.content, "原文")
        XCTAssertEqual(state.memos.first?.isPinned, true)
        XCTAssertEqual(state.memos.first?.createdAt, stored.createdAt)
    }

    func testStaleBatchCannotClearFreshTypingOrOverwriteNewerStorage() {
        var q = MemoChanges()
        var note = memo("old")
        q.edit(note, at: now, tick: tick(0))
        let due = q.due(at: tick(500))
        note.content = "latest"
        note.updatedAt = now.addingTimeInterval(1)
        q.edit(note, at: note.updatedAt, tick: tick(510))
        q.committed(due)
        XCTAssertEqual(q.drafts, [note])
        var state = PlanSnapshot(memos: [note])
        due.apply(to: &state)
        XCTAssertEqual(state.memos, [note])
    }

    func testDeleteLeavesStorageIntactUntilDeadlineAndUndoIsIndependent() {
        let a = memo("one"), b = memo("two")
        var state = PlanSnapshot(memos: [a, b])
        var q = MemoChanges()
        q.requestDelete(a, tick: tick(0))
        q.requestDelete(b, tick: tick(500))
        q.requestDelete(a, tick: tick(1_000))
        q.due(at: tick(4_999), flushEdits: true).apply(to: &state)
        XCTAssertEqual(state.memos, [a, b])
        XCTAssertTrue(q.drafts.isEmpty) // requests are stored separately from drafts
        XCTAssertFalse(q.undo(a.id, tick: tick(5_000)))
        XCTAssertTrue(q.undo(b.id, tick: tick(5_000)))
        let due = q.due(at: tick(5_000))
        due.apply(to: &state)
        q.committed(due)
        XCTAssertEqual(state.memos, [b])
        XCTAssertNil(q.nextDeadline)
    }

    func testDeleteDoesNotRaceDraftOrDifferentRevision() {
        var q = MemoChanges()
        let a = memo("latest")
        q.edit(a, at: now, tick: tick(0))
        q.requestDelete(a, tick: tick(100))
        XCTAssertTrue(q.deletions.isEmpty)
        var state = PlanSnapshot()
        let saved = q.due(at: tick(100), flushEdits: true)
        saved.apply(to: &state)
        q.committed(saved)
        q.requestDelete(a, tick: tick(100))
        state.memos[0].content = "changed within same second"
        q.due(at: tick(5_100)).apply(to: &state)
        XCTAssertEqual(state.memos.first?.content, "changed within same second")
    }

    func testDeleteMatchesWholeSecondStorageAndExplicitSaveCancelsPendingWork() {
        var q = MemoChanges()
        var a = memo("pending")
        a.updatedAt = now.addingTimeInterval(0.75)
        let b = memo("saved explicitly")
        var state = PlanSnapshot(memos: [SharedPersistence.roundTrip(a), b])
        q.requestDelete(a, tick: tick(0))
        q.edit(b, at: now, tick: tick(10))
        q.forget(b.id)
        let due = q.due(at: tick(5_000))
        XCTAssertTrue(due.saves.isEmpty)
        due.apply(to: &state)
        XCTAssertEqual(state.memos, [b])
    }

    private func withJournal(_ body: (URL, MemoDraftJournal) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = MemoDraftJournal(directory: folder)
        _ = try journal.recover()
        try body(folder, journal)
    }

    /// A new process has no old timer. Only the snapshot and the local files survive.
    private func restart(_ folder: URL, _ memos: [MemoItem], after seconds: TimeInterval) throws -> MemoChanges {
        var changes = MemoChanges()
        let journal = MemoDraftJournal(directory: folder)
        XCTAssertTrue(try journal.recover().isEmpty)
        try journal.recoverDeletions(&changes, matching: memos, now: now.addingTimeInterval(seconds), tick: tick(0))
        return changes
    }

    func testDeleteImmediatelyBackgroundThenRestartAfterExpiry() throws {
        try withJournal { folder, journal in
            let a = memo("原文")
            var q = MemoChanges()
            var state = PlanSnapshot(memos: [a])
            try journal.updateDeletions(&q) { $0.requestDelete(a, tick: tick(0), now: now) }
            q.due(at: tick(1), flushEdits: true).apply(to: &state)
            XCTAssertEqual(state.memos, [a])
            let cold = try restart(folder, state.memos, after: 5)
            cold.due(at: tick(0), flushEdits: true).apply(to: &state)
            XCTAssertTrue(state.memos.isEmpty)
            // A second kill between the snapshot commit and clearing the request.
            let again = try restart(folder, state.memos, after: 6)
            XCTAssertTrue(again.deletions.isEmpty)
            XCTAssertTrue(try restart(folder, [a], after: 7).deletions.isEmpty)
        }
    }

    func testRestartKeepsRemainingTimeAndUndoSurvivesAnotherRestart() throws {
        try withJournal { folder, journal in
            let a = memo("one"), b = memo("two")
            var q = MemoChanges()
            try journal.updateDeletions(&q) { $0.requestDelete(a, tick: tick(0), now: now) }
            try journal.updateDeletions(&q) { $0.requestDelete(b, tick: tick(1_000), now: now.addingTimeInterval(1)) }
            var cold = try restart(folder, [a, b], after: 3)
            XCTAssertEqual(cold.nextDeadline, tick(2_000))
            XCTAssertTrue(cold.due(at: tick(1_999)).isEmpty)
            let reopened = MemoDraftJournal(directory: folder)
            try reopened.updateDeletions(&cold) { XCTAssertTrue($0.undo(a.id, tick: tick(1_999))) }
            XCTAssertEqual(cold.nextDeadline, tick(3_000))
            var state = PlanSnapshot(memos: [a, b])
            try restart(folder, state.memos, after: 6).due(at: tick(0)).apply(to: &state)
            XCTAssertEqual(state.memos, [a])
        }
    }

    func testExpiredRequestCannotDeleteChangedContentOnRestart() throws {
        try withJournal { folder, journal in
            let original = memo("第一版")
            var revised = original
            revised.content = "同一秒内改过"
            var q = MemoChanges()
            try journal.updateDeletions(&q) { $0.requestDelete(original, tick: tick(0), now: now) }
            let cold = try restart(folder, [revised], after: 10)
            XCTAssertTrue(cold.deletions.isEmpty)
            XCTAssertTrue(try restart(folder, [original], after: 11).deletions.isEmpty)
        }
    }

    func testRestoreInvalidatesDeletionEvenForIdenticalMemo() throws {
        try withJournal { folder, journal in
            let a = memo("same id, content and timestamp")
            var q = MemoChanges()
            try journal.updateDeletions(&q) { $0.requestDelete(a, tick: tick(0), now: now) }
            try journal.invalidateForRestore(&q)
            XCTAssertNil(q.nextDeadline)
            let cold = try restart(folder, [a], after: 60)
            XCTAssertTrue(cold.deletions.isEmpty)
        }
    }

    func testClearStoredMemoOnlyStartsUndoAtEditorExit() throws {
        try withJournal { folder, journal in
            var a = memo("原文")
            a.isPinned = true
            var blank = a
            blank.content = " \n "
            blank.checklistItems = [MemoChecklistItem(text: "  ")]
            var q = MemoChanges()
            q.edit(blank, at: now, tick: tick(0))
            XCTAssertNil(q.nextDeadline)
            XCTAssertTrue(q.due(at: tick(9_000), flushEdits: true).isEmpty)
            XCTAssertTrue(try restart(folder, [a], after: 9).deletions.isEmpty)
            try journal.updateDeletions(&q) {
                $0.finishEditing(a.id, stored: a, tick: tick(9_000), now: now.addingTimeInterval(9))
            }
            XCTAssertEqual(q.nextDeadline, tick(14_000))
            XCTAssertEqual(q.deletionRequests.first?.memo, a)
            try journal.updateDeletions(&q) { XCTAssertTrue($0.undo(a.id, tick: tick(13_999))) }
            XCTAssertTrue(try restart(folder, [a], after: 15).deletions.isEmpty)
        }
    }

    func testClearingThenRetypingCancelsExitDeletion() {
        let a = memo("旧字")
        var draft = a
        var q = MemoChanges()
        draft.content = ""
        q.edit(draft, at: now, tick: tick(0))
        draft.content = "重新写"
        q.edit(draft, at: now.addingTimeInterval(1), tick: tick(1_000))
        var state = PlanSnapshot(memos: [a])
        let batch = q.due(at: tick(1_001), flushEdits: true)
        batch.apply(to: &state)
        q.committed(batch)
        q.finishEditing(a.id, stored: state.memos.first, tick: tick(1_001))
        XCTAssertNil(q.nextDeadline)
        XCTAssertEqual(state.memos.first?.content, "重新写")
    }

    func testNeverSavedBlankDraftLeavesNoPendingRequestOrRecoveryCopy() throws {
        try withJournal { folder, journal in
            var draft = memo("短暂输入")
            var q = MemoChanges()
            q.edit(draft, at: now, tick: tick(0))
            try journal.publish(q.drafts)
            draft.content = "\n\t "
            q.edit(draft, at: now, tick: tick(100))
            try journal.publish(q.drafts)
            try journal.updateDeletions(&q) { $0.finishEditing(draft.id, stored: nil, tick: tick(200)) }
            XCTAssertTrue(q.cleared.isEmpty)
            XCTAssertNil(q.nextDeadline)
            XCTAssertTrue(try restart(folder, [], after: 20).drafts.isEmpty)
        }
    }

    func testForegroundSettlesExpiredRequestEvenIfWakeupDidNotFire() {
        let a = memo("expired")
        var q = MemoChanges()
        q.requestDelete(a, tick: tick(0), now: now)
        let requests = q.deletionRequests
        q.resumeDeletions(requests, matching: [a], now: now.addingTimeInterval(6), tick: tick(5))
        XCTAssertEqual(q.due(at: tick(5)).deletes[a.id], a)
        XCTAssertFalse(q.undo(a.id, tick: tick(5)))
    }

    func testRequestWriteFailureLeavesOriginalVisibleAndUnscheduled() throws {
        try withJournal { folder, journal in
            try Data([1]).write(to: URL(fileURLWithPath: folder.path, isDirectory: false))
            var q = MemoChanges()
            let a = memo("保留")
            XCTAssertThrowsError(try journal.updateDeletions(&q) { $0.requestDelete(a, tick: tick(0), now: now) })
            XCTAssertTrue(q.deletions.isEmpty)
            var state = PlanSnapshot(memos: [a])
            q.due(at: tick(6_000)).apply(to: &state)
            XCTAssertEqual(state.memos, [a])
        }
    }

    func testFailedExpiredSnapshotWriteRetainsOriginalAndDurableRequest() throws {
        try withJournal { folder, journal in
            let a = memo("仍在磁盘上")
            var q = MemoChanges()
            try journal.updateDeletions(&q) { $0.requestDelete(a, tick: tick(0), now: now) }
            var stored = PlanSnapshot(memos: [a])
            var uncommitted = stored
            let batch = q.due(at: tick(5_000))
            batch.apply(to: &uncommitted)
            XCTAssertTrue(uncommitted.memos.isEmpty)
            // The snapshot writer rejected the candidate, so no commit acknowledgement.
            XCTAssertEqual(stored.memos, [a])
            var retry = try restart(folder, stored.memos, after: 7)
            let due = retry.due(at: tick(0))
            XCTAssertEqual(due.deletes[a.id], a)
            due.apply(to: &stored)
            retry.committed(due)
            try journal.saveDeletions(retry.deletionRequests)
            XCTAssertTrue(stored.memos.isEmpty)
            XCTAssertTrue(try restart(folder, [a], after: 8).deletions.isEmpty)
        }
    }

    func testJournalRestartGrowthTornWriteAndCleanup() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = memo("一")
        var b = a
        b.content = String(repeating: "墨", count: 40_000)
        let journal = MemoDraftJournal(directory: folder)
        XCTAssertTrue(try journal.recover().isEmpty)
        try journal.publish([a])
        try journal.publish([b])
        try journal.publish([b, memo("二")])
        XCTAssertEqual(try MemoDraftJournal(directory: folder).recover().count, 2)
        // Simulate an interrupted last copy, leaving the previous slot intact.
        try Data([0]).write(to: folder.appendingPathComponent("draft-1"), options: .atomic)
        let restarted = MemoDraftJournal(directory: folder)
        XCTAssertEqual(try restarted.recover(), [b])
        try restarted.publish([])
        XCTAssertTrue(try MemoDraftJournal(directory: folder).recover().isEmpty)
    }
}

final class CountUpSessionTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1_798_200_000)
    func testLocalRecoveryProtectsPausedTimerAndIgnoresAnAlreadyBankedID() throws {
        let suite = "com.raydon.moji.count-up.\(UUID().uuidString)"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        var timer = CountUpSession(at: t)
        timer.pause(at: t.addingTimeInterval(12))
        prefs.set(try JSONEncoder().encode(timer), forKey: PomodoroStorageKeys.countUp)
        var state = PlanSnapshot()
        XCTAssertEqual(CountUpSession.restore(from: prefs, snapshot: state), timer)
        XCTAssertFalse(PomodoroSharedState.toggle(at: t, defaults: prefs).isRunning)
        timer.finish(in: &state, at: t.addingTimeInterval(100))
        XCTAssertNil(CountUpSession.restore(from: prefs, snapshot: state))
        XCTAssertNil(prefs.data(forKey: PomodoroStorageKeys.countUp))
    }

    func testPauseResumeAndRepeatedFinishBankOnlyNetTime() throws {
        let item = CheckInItem(title: "read", category: .work, scheduledStart: t,
                               plannedMinutes: 25, repeatRule: .daily)
        var timer = CountUpSession(at: t, plan: item)
        XCTAssertEqual(timer.seconds(at: t), 0)
        timer.pause(at: t.addingTimeInterval(22.5))
        timer.pause(at: t.addingTimeInterval(50))
        XCTAssertEqual(timer.seconds(at: t.addingTimeInterval(500)), 22)
        timer = try JSONDecoder().decode(CountUpSession.self, from: JSONEncoder().encode(timer))
        timer.resume(at: t.addingTimeInterval(60))
        timer.resume(at: t.addingTimeInterval(70))
        var state = PlanSnapshot(checkInItems: [item])
        timer.finish(in: &state, at: t.addingTimeInterval(100.5))
        timer.finish(in: &state, at: t.addingTimeInterval(200))
        XCTAssertEqual(state.records.count, 1)
        let entry = try XCTUnwrap(state.records.first)
        XCTAssertEqual(entry.duration, 63)
        XCTAssertEqual(entry.checkInItemID, item.id)
        XCTAssertEqual(entry.category, .work)
        XCTAssertEqual(state.checkInItems, [item])
        XCTAssertEqual(state.schemaVersion, 13)
    }

    func testPausedStopEndsAtPauseAndMissingLinkStaysDetached() {
        let item = CheckInItem(title: "gone", category: .study, scheduledStart: t, plannedMinutes: 25)
        var timer = CountUpSession(at: t, plan: item)
        var state = PlanSnapshot()
        timer.pause(at: t.addingTimeInterval(7))
        timer.finish(in: &state, at: t.addingTimeInterval(300))
        XCTAssertEqual(state.records.first?.endDate, t.addingTimeInterval(7))
        XCTAssertEqual(state.records.first?.duration, 7)
        XCTAssertNil(state.records.first?.checkInItemID)
    }

    func testZeroAndBackwardsClockCannotWriteInvalidIntervals() {
        let timer = CountUpSession(at: t)
        var state = PlanSnapshot()
        timer.finish(in: &state, at: t.addingTimeInterval(-1))
        timer.finish(in: &state, at: t)
        XCTAssertTrue(state.records.isEmpty)
        timer.finish(in: &state, at: t.addingTimeInterval(86_401))
        XCTAssertEqual(state.records.first?.duration, 86_401)
        XCTAssertEqual(state.records.first?.title, "专注记录")
    }
}
