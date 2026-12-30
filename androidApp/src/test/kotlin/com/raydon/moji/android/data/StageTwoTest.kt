package com.raydon.moji.android.data

import com.raydon.moji.core.ActiveSession
import com.raydon.moji.core.CheckInItem
import com.raydon.moji.core.MemoChecklistItem
import com.raydon.moji.core.MemoItem
import com.raydon.moji.core.PlanSnapshot
import java.nio.file.Files
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class PlanAgendaTest {
    private val tokyo = ZoneId.of("Asia/Tokyo")
    private val now = Instant.parse("2026-12-26T03:00:00Z")
    private val today = LocalDate.parse("2026-12-26")

    private fun plan(name: String, start: String, kind: String? = "exactTime", status: String = "planned") =
        CheckInItem(name, name, scheduledStart = start, createdAt = now.toString(), scheduleKind = kind, status = status)

    @Test fun eveningUsesKindAndLocalTimeIncludingLegacySchedules() {
        val items = listOf(
            plan("old", "2026-12-26T14:59:59Z", null),
            plan("18", "2026-12-26T09:00:00Z"),
            plan("17", "2026-12-26T08:59:59Z"),
            plan("flag", "2026-12-25T15:00:00Z", "evening"),
            plan("all", "2026-12-26T10:00:00Z", "allDay"),
        )
        val day = PlanAgenda(items, now, true, tokyo).today
        assertEquals(listOf("17", "all"), day.daytime.map { it.title })
        assertEquals(listOf("flag", "18", "old"), day.evening.map { it.title })
        assertEquals(5, day.count)
    }

    @Test fun carryOverDefersOnlyIdlePlansStartingDayThree() {
        val two = plan("two", "2026-12-24T04:00:00Z")
        val three = plan("three", "2026-12-23T14:59:59Z")
        val live = plan("live", "2026-12-18T05:00:00Z", status = "inProgress")
        val items = listOf(two, three, live)
        val agenda = PlanAgenda(items, now, true, tokyo)
        assertEquals(listOf(three), agenda.held)
        assertEquals(listOf(live, two), agenda.today.daytime)
        assertEquals(2, agenda.pendingCounts[today])
        val off = PlanAgenda(items, now, false, tokyo)
        assertEquals(listOf(three, two), off.held)
        assertEquals(listOf(live), off.today.daytime)
        val focused = PlanAgenda(items, now, true, tokyo, focusedId = three.id)
        assertTrue(focused.held.isEmpty())
        assertEquals(listOf(three), focused.today.evening)
    }

    @Test fun completionDayExcludesLogsAndArchivedItems() {
        val done = plan("done", "2026-12-10T03:00:00Z", status = "completed").copy(completedAt = now.toString())
        val skip = plan("skip", "2026-12-27T02:00:00Z", status = "skipped").copy(completedAt = now.minusSeconds(30).toString())
        val archived = plan("archive", "2026-12-20T03:00:00Z").copy(isArchived = true)
        val log = plan("log", "2026-12-28T03:00:00Z").copy(kind = "completedLog")
        val agenda = PlanAgenda(listOf(archived, done, skip, log), now, true, tokyo)
        assertEquals(listOf(done, skip), agenda.finished)
        assertEquals(0, agenda.today.count)
        assertTrue(agenda.held.isEmpty() && agenda.future.isEmpty())
    }

    @Test fun futureGroupsUseInstantsAndCondenseEmptyDays() {
        val a = plan("a", "2026-12-28T00:00:00+09:00").copy(createdAt = now.minusSeconds(10).toString())
        val b = plan("b", "2026-12-27T15:00:00Z")
        val last = plan("last", "2026-12-31T09:00:00Z")
        val agenda = PlanAgenda(listOf(last, b, a, plan("today", "2026-12-26T02:00:00Z")), now, true, tokyo)
        assertEquals(listOf(
            PlanAgenda.Section.Empty(today.plusDays(1), today.plusDays(1)),
            PlanAgenda.Section.Plans(PlanAgenda.Day(today.plusDays(2), listOf(a, b), emptyList())),
            PlanAgenda.Section.Empty(today.plusDays(3), today.plusDays(4)),
            PlanAgenda.Section.Plans(PlanAgenda.Day(today.plusDays(5), emptyList(), listOf(last))),
        ), agenda.future)
        assertEquals(2, agenda.pendingCounts[today.plusDays(2)])
    }

    @Test fun heldActionsKeepHistoryAndRejectInvalidOrBlockedTargets() {
        val item = plan("read", "2026-12-21T10:12:00Z", "evening").copy(repeatRule = "weekly", sourceMemoID = "src")
        val original = PlanSnapshot(checkInItems = listOf(item))
        fun apply(decision: PlanAgenda.Decision, snapshot: PlanSnapshot = original,
                  blocked: String? = null, enabled: Boolean = true) =
            PlanAgenda.resolve(snapshot, item.id, decision, now, enabled, blocked, tokyo)
        assertEquals(original, apply(PlanAgenda.Decision.Later(today)))
        assertEquals(original, apply(PlanAgenda.Decision.Archive, blocked = item.id))
        assertEquals(apply(PlanAgenda.Decision.Today), apply(PlanAgenda.Decision.Today, enabled = false))
        val busy = original.copy(activeSession = ActiveSession("a", "read", startedAt = now.toString(), checkInItemID = item.id))
        assertEquals(busy, apply(PlanAgenda.Decision.Archive, busy))
        val moved = apply(PlanAgenda.Decision.Today)
        assertEquals(item.copy(scheduledStart = "2026-12-26T10:12:00Z"), moved.checkInItems.single())
        assertEquals(moved, apply(PlanAgenda.Decision.Archive, moved))
        assertEquals(item.copy(scheduledStart = "2027-01-01T10:12:00Z"),
            apply(PlanAgenda.Decision.Later(LocalDate.parse("2027-01-01"))).checkInItems.single())
        assertEquals(item.copy(isArchived = true), apply(PlanAgenda.Decision.Archive).checkInItems.single())
    }

    @Test fun calendarDayThresholdAndWallTimeAcrossDST() {
        val item = plan("spring", "2026-03-06T04:30:00Z")
        val result = PlanAgenda.resolve(PlanSnapshot(checkInItems = listOf(item)), item.id,
            PlanAgenda.Decision.Today, Instant.parse("2026-03-08T07:15:00Z"), true, zone = ZoneId.of("America/New_York"))
        assertEquals("2026-03-09T03:30:00Z", result.checkInItems.single().scheduledStart)
    }
}

class MemoChangesTest {
    private val now = Instant.parse("2026-12-26T03:00:00Z")
    private fun memo(id: String) = MemoItem(id, content = id, createdAt = now.toString(), updatedAt = now.toString())

    @Test fun typingCoalescesByIdAndFlushDoesNotWaitForIdle() {
        val q = MemoChanges()
        val a = memo("a")
        val b = memo("b")
        val revised = a.copy(content = "changed")
        q.edit(a, now, 0)
        q.edit(b, now, 100)
        q.edit(revised, now, 400)
        assertTrue(q.due(599).isEmpty)
        val first = q.due(600)
        assertEquals(listOf(b), first.saves)
        q.committed(first)
        assertTrue(q.due(899).isEmpty)
        assertEquals(listOf(revised), q.due(900).saves)
        val flush = q.due(700, flushEdits = true)
        assertEquals(listOf(revised), flush.saves)
        q.committed(flush)
        assertNull(q.nextDeadline)
    }

    @Test fun emptyDraftIsIgnoredAndChecklistKeepsIdentityAndSource() {
        val q = MemoChanges()
        val m = memo("a")
        q.edit(m, now, 0)
        q.edit(m.copy(content = "  \n"), now, 10)
        assertTrue(q.drafts.isEmpty())
        val item = MemoChecklistItem("one", "keep", true)
        q.edit(m.copy(mode = "checklist", checklistItems = listOf(MemoChecklistItem("empty", "  "), item),
            content = "原文"), now, 25)
        val stored = m.copy(isPinned = true, createdAt = now.minusSeconds(100).toString())
        val result = q.due(525).applyTo(PlanSnapshot(memos = listOf(stored)))
        assertEquals(stored.copy(mode = "checklist", checklistItems = listOf(item), content = "原文"), result.memos.single())
    }

    @Test fun staleBatchCannotClearFreshTypingOrOverwriteNewerStorage() {
        val q = MemoChanges()
        val m = memo("a")
        q.edit(m, now, 0)
        val due = q.due(500)
        val fresh = m.copy(content = "fresh", updatedAt = now.plusSeconds(1).toString())
        q.edit(fresh, now.plusSeconds(1), 510)
        q.committed(due)
        assertEquals(listOf(fresh), q.drafts)
        assertEquals(listOf(fresh), due.applyTo(PlanSnapshot(memos = listOf(fresh))).memos)
    }

    @Test fun independentDeletesLeaveStorageIntactThroughoutUndoWindow() {
        val q = MemoChanges()
        val a = memo("a")
        val b = memo("b")
        val state = PlanSnapshot(memos = listOf(a, b))
        q.requestDelete(a, 0)
        q.requestDelete(b, 500)
        q.requestDelete(a, 1_000)
        assertEquals(state, q.due(4_999, flushEdits = true).applyTo(state))
        assertTrue(q.drafts.isEmpty())
        assertFalse(q.undo(a.id, 5_000))
        assertTrue(q.undo(b.id, 5_000))
        val batch = q.due(5_000)
        assertEquals(listOf(b), batch.applyTo(state).memos)
        q.committed(batch)
        assertNull(q.nextDeadline)
    }

    @Test fun deleteDoesNotRaceDraftOrDifferentRevision() {
        val q = MemoChanges()
        val a = memo("a")
        q.edit(a, now, 0)
        q.requestDelete(a, 100)
        assertTrue(q.hiddenIds.isEmpty())
        q.committed(q.due(100, flushEdits = true))
        q.requestDelete(a, 100)
        val changed = PlanSnapshot(memos = listOf(a.copy(content = "changed within same second")))
        assertEquals(changed, q.due(5_100).applyTo(changed))
    }

    @Test fun journalSurvivesProcessDeathGrowthInterruptedWriteAndCleanup() {
        val folder = Files.createTempDirectory("moji-memo-test").toFile()
        try {
            val journal = MemoDraftJournal(folder)
            val a = memo("one")
            val b = a.copy(content = "墨".repeat(40_000))
            assertTrue(journal.recover().isEmpty())
            journal.publish(listOf(a))
            journal.publish(listOf(b))
            journal.publish(listOf(b, memo("two")))
            assertEquals(2, MemoDraftJournal(folder).recover().size)
            folder.resolve("draft-1").writeBytes(byteArrayOf(0))
            val restarted = MemoDraftJournal(folder)
            assertEquals(listOf(b), restarted.recover())
            restarted.publish(emptyList())
            assertTrue(MemoDraftJournal(folder).recover().isEmpty())
        } finally { folder.deleteRecursively() }
    }
}

class CountUpSessionTest {
    private val start = Instant.parse("2026-12-26T03:00:00Z")
    private val plan = CheckInItem("p", "read", category = "work", scheduledStart = start.toString(),
        createdAt = start.toString(), repeatRule = "daily")

    @Test fun pauseResumeAndRepeatedFinishBankOnlyNetTime() {
        val timer = CountUpSession.start(start, plan)
        assertEquals(0L, timer.seconds(start))
        val paused = timer.pause(start.plusMillis(22_500)).pause(start.plusSeconds(50))
        assertEquals(22L, paused.seconds(start.plusSeconds(500)))
        val resumed = paused.resume(start.plusSeconds(60)).resume(start.plusSeconds(70))
        val state = resumed.finish(PlanSnapshot(checkInItems = listOf(plan)), start.plusMillis(100_500))
        assertEquals(state, resumed.finish(state, start.plusSeconds(200)))
        val entry = state.records.single()
        assertEquals(63L, java.time.Duration.between(Instant.parse(entry.startDate), Instant.parse(entry.endDate)).seconds)
        assertEquals("p", entry.checkInItemID)
        assertEquals("work", entry.category)
        assertEquals(listOf(plan), state.checkInItems)
        assertEquals(13, state.schemaVersion)
    }

    @Test fun pausedStopEndsAtPauseAndMissingLinkStaysDetached() {
        val timer = CountUpSession.start(start, plan).pause(start.plusSeconds(7))
        val record = timer.finish(PlanSnapshot(), start.plusSeconds(300)).records.single()
        assertEquals(start.plusSeconds(7).toString(), record.endDate)
        assertEquals(start.toString(), record.startDate)
        assertNull(record.checkInItemID)
    }

    @Test fun zeroAndBackwardsClockCannotWriteInvalidIntervals() {
        val timer = CountUpSession.start(start)
        assertTrue(timer.finish(PlanSnapshot(), start.minusSeconds(1)).records.isEmpty())
        assertTrue(timer.finish(PlanSnapshot(), start).records.isEmpty())
        val record = timer.finish(PlanSnapshot(), start.plusSeconds(86_401)).records.single()
        assertEquals("专注记录", record.title)
        assertEquals(start.toString(), record.startDate)
        assertEquals(start.plusSeconds(86_401).toString(), record.endDate)
    }
}

class MemoEditingTest {
    private class TestDao : SnapshotDao {
        private val row = MutableStateFlow<SnapshotEntity?>(null)
        var writes = 0
        var full = false
        override fun observe() = row
        override suspend fun get() = row.value
        override suspend fun put(entity: SnapshotEntity) {
            if (full) error("storage full")
            row.value = entity
            writes++
        }
    }

    /** Restart cancels all pending timer jobs and starts with fresh process
     * state. The Room row and the files in the private directory survive. */
    private class ProcessFixture {
        val folder = Files.createTempDirectory("moji-deletions").toFile()
        val dao = TestDao()
        val repository = MojiRepository(dao)
        val now = Instant.parse("2026-12-26T01:00:00Z")
        val note = MemoItem("saved", content = "原文", isPinned = true, createdAt = now.toString(), updatedAt = now.toString())
        var wall = now.toEpochMilli()
        var tick = 0L
        private var owner = Job()
        lateinit var editor: MemoEditing

        suspend fun restart() {
            owner.cancelAndJoin()
            owner = Job()
            tick = 0L
            editor = MemoEditing(repository, MemoDraftJournal(folder), CoroutineScope(currentCoroutineContext() + owner),
                wallMillis = { wall }, tick = { tick })
            editor.recover().join()
        }

        suspend fun close() {
            owner.cancelAndJoin()
            folder.deleteRecursively()
        }

        suspend fun stored() = repository.freshSnapshot().memos
        fun requests() = MemoDraftJournal(folder).recoverDeletions()
    }

    private fun lifecycle(seed: Boolean = true, body: suspend ProcessFixture.() -> Unit) = runBlocking<Unit> {
        val fixture = ProcessFixture()
        try {
            if (seed) fixture.repository.saveMemo(fixture.note)
            fixture.restart()
            fixture.body()
        } finally {
            fixture.close()
        }
    }

    @Test fun immediatelyBackgroundThenRestartAfterExpiryRemovesMemoOnce() = lifecycle {
        editor.requestDelete(note.id).join()
        assertEquals(wall + 5_000, requests().single().expiresAtMillis)
        editor.flush().join()
        assertEquals(listOf(note), stored())
        wall += 5_000
        restart()
        assertTrue(stored().isEmpty())
        assertTrue(requests().isEmpty())
        assertTrue(editor.hiddenIds.value.isEmpty())
        val writes = dao.writes
        restart()
        assertEquals(writes, dao.writes)
        assertTrue(stored().isEmpty())
    }

    @Test fun restartKeepsOnlyRemainingTimeAndUndoSurvivesNextRestart() = lifecycle {
        val second = note.copy(id = "second", content = "第二条")
        repository.saveMemo(second)
        editor.requestDelete(note.id).join()
        tick += 1_000
        wall += 1_000
        editor.requestDelete(second.id).join()
        wall += 2_000
        restart()
        assertEquals(setOf(note.id, second.id), editor.hiddenIds.value)
        assertEquals(listOf(2_000L, 3_000L), requests().map { it.expiresAtMillis - wall })
        tick = 1_999
        wall += 1_999
        editor.undo(note.id).join()
        assertEquals(setOf(second.id), editor.hiddenIds.value)
        tick = 3_000
        wall += 1_001
        editor.flush().join()
        assertEquals(listOf(note), stored())
        restart()
        assertEquals(listOf(note), stored())
        assertTrue(requests().isEmpty())
    }

    @Test fun expiredRequestCannotRemoveChangedContentEvenWithSameTimestamp() = lifecycle {
        editor.requestDelete(note.id).join()
        val newer = note.copy(content = "同一秒改过")
        repository.saveMemo(newer)
        wall += 6_000
        restart()
        assertEquals(listOf(newer), stored())
        assertTrue(editor.hiddenIds.value.isEmpty())
        assertTrue(requests().isEmpty())
        repository.saveMemo(note)
        restart()
        assertEquals(listOf(note), stored())
    }

    @Test fun restoreInvalidatesEvenAnIdenticalRequestBeforeReplacingData() = lifecycle {
        editor.requestDelete(note.id).join()
        editor.restoreBackup {
            assertTrue(requests().isEmpty())
            repository.replace(PlanSnapshot(memos = listOf(note)))
        }
        assertTrue(editor.hiddenIds.value.isEmpty())
        wall += 6_000
        restart()
        assertEquals(listOf(note), stored())
        assertTrue(requests().isEmpty())
    }

    @Test fun clearedExistingMemoStartsUndoOnlyWhenItsEditorCloses() = lifecycle {
        editor.edit(note.copy(content = " \n", checklistItems = listOf(MemoChecklistItem("blank", " "))), now).join()
        tick = 9_000
        wall += 9_000
        editor.flush().join()
        editor.finishEditing("another").join()
        assertTrue(requests().isEmpty())
        assertEquals(listOf(note), stored())
        editor.finishEditing(note.id).join()
        assertEquals(setOf(note.id), editor.hiddenIds.value)
        assertEquals(wall + 5_000, requests().single().expiresAtMillis)
        assertEquals(note, requests().single().memo)
        tick += 4_999
        wall += 4_999
        editor.undo(note.id).join()
        assertTrue(editor.hiddenIds.value.isEmpty())
        wall += 20_000
        restart()
        assertEquals(listOf(note), stored())
        assertTrue(requests().isEmpty())
    }

    @Test fun clearThenRetypeSavesNewTextAndDoesNotDelete() = lifecycle {
        editor.edit(note.copy(content = ""), now).join()
        editor.edit(note.copy(content = "重新写"), now.plusSeconds(1)).join()
        editor.finishEditing(note.id).join()
        assertTrue(requests().isEmpty())
        wall += 8_000
        restart()
        assertEquals("重新写", stored().single().content)
        assertTrue(editor.hiddenIds.value.isEmpty())
    }

    @Test fun neverSavedBlankDraftCreatesNeitherRowNorRequest() = lifecycle(seed = false) {
        editor.edit(note, now).join()
        editor.edit(note.copy(content = "\n\t "), now).join()
        editor.finishEditing(note.id).join()
        assertTrue(requests().isEmpty())
        assertTrue(MemoDraftJournal(folder).recover().isEmpty())
        wall += 6_000
        restart()
        assertEquals(0, dao.writes)
        assertTrue(stored().isEmpty())
    }

    @Test fun foregroundSettlesElapsedWallTimeWithoutWaitingForTimer() = lifecycle {
        editor.requestDelete(note.id).join()
        editor.flush().join()
        wall += 6_000
        editor.onForeground().join()
        assertTrue(stored().isEmpty())
        assertTrue(editor.hiddenIds.value.isEmpty())
        assertTrue(requests().isEmpty())
    }

    @Test fun unwritableJournalDoesNotHideOrDeleteOriginal() = lifecycle {
        check(folder.delete())
        folder.writeText("a file instead of a directory")
        editor.requestDelete(note.id).join()
        assertNotNull(editor.writeError.value)
        assertTrue(editor.hiddenIds.value.isEmpty())
        tick += 6_000
        editor.flush().join()
        assertEquals(listOf(note), stored())
    }

    @Test fun failedExpiredWriteLeavesOriginalAndCanRetryFromDisk() = lifecycle {
        editor.requestDelete(note.id).join()
        dao.full = true
        wall += 6_000
        restart()
        assertNotNull(editor.writeError.value)
        assertEquals(listOf(note), stored())
        assertTrue(editor.hiddenIds.value.isEmpty())
        assertEquals(note, requests().single().memo)
        dao.full = false
        restart()
        assertTrue(stored().isEmpty())
        assertTrue(requests().isEmpty())
    }

    @Test fun exitCoalescesWritesAndDeletionFlushesLatestContentBeforeHiding() = runBlocking {
        val folder = Files.createTempDirectory("moji-commit-test").toFile()
        try {
            val dao = TestDao()
            val repository = MojiRepository(dao)
            var tick = 0L
            val editor = MemoEditing(repository, MemoDraftJournal(folder), this) { tick }
            val now = Instant.parse("2026-12-26T03:00:00Z")
            val note = MemoItem("memo", content = "first", createdAt = now.toString(), updatedAt = now.toString())
            editor.recover().join()
            editor.edit(note, now).join()
            editor.edit(note.copy(content = "latest"), now).join()
            assertEquals(0, dao.writes)
            editor.requestDelete(note.id).join()
            assertEquals(setOf(note.id), editor.hiddenIds.value)
            assertEquals(1, dao.writes)
            assertEquals("latest", repository.freshSnapshot().memos.single().content)
            assertTrue(MemoDraftJournal(folder).recover().isEmpty())
            tick = 4_999L
            editor.flush().join()
            editor.undo(note.id).join()
            assertTrue(editor.hiddenIds.value.isEmpty())
            assertEquals(1, dao.writes)
            editor.requestDelete(note.id).join()
            tick += 5_000L
            editor.flush().join()
            assertEquals(2, dao.writes)
            assertTrue(repository.freshSnapshot().memos.isEmpty())
        } finally { folder.deleteRecursively() }
    }

    @Test fun failedWriteKeepsRecoveryCopyAndRestartReplaysDraftExactlyOnce() = runBlocking {
        val folder = Files.createTempDirectory("moji-recovery-test").toFile()
        try {
            val dao = TestDao()
            val repository = MojiRepository(dao)
            val editor = MemoEditing(repository, MemoDraftJournal(folder), this) { 0L }
            val now = Instant.parse("2026-12-26T03:00:00Z")
            val note = MemoItem("memo", content = "ink", createdAt = now.toString(), updatedAt = now.toString())
            editor.recover().join()
            editor.edit(note, now).join()
            dao.full = true
            editor.flush().join()
            assertNotNull(editor.writeError.value)
            assertEquals(listOf(note), MemoDraftJournal(folder).recover())
            dao.full = false
            val restarted = MemoEditing(repository, MemoDraftJournal(folder), this) { 0L }
            restarted.recover().join()
            assertEquals(listOf(note), repository.freshSnapshot().memos)
            assertTrue(MemoDraftJournal(folder).recover().isEmpty())
            assertEquals(1, dao.writes)
        } finally { folder.deleteRecursively() }
    }
}
