package com.raydon.moji.android

import com.raydon.moji.core.CheckInItem
import com.raydon.moji.core.CountdownEvent
import com.raydon.moji.core.MemoChecklistItem
import com.raydon.moji.core.MemoItem
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TodayRulesTest {
    private val zone = ZoneId.of("Asia/Shanghai")
    private val today = LocalDate.of(2026, 12, 3)
    private fun at(date: LocalDate, hour: Int = 9, minute: Int = 0) = date.atTime(hour, minute).atZone(zone).toInstant().toString()

    // MARK: - Date line (ICU itself is not on the JVM; its fields go through fromIcu)

    @Test fun monthNamesFollowTheChineseCalendar() {
        assertEquals(listOf("正月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "冬月", "腊月"),
            (1..12).map(TodayDateText::monthName))
    }

    @Test fun dayNames() {
        val expected = mapOf(1 to "初一", 9 to "初九", 10 to "初十", 11 to "十一", 15 to "十五", 19 to "十九", 20 to "二十",
            21 to "廿一", 25 to "廿五", 29 to "廿九", 30 to "三十")
        expected.forEach { (day, name) -> assertEquals(name, TodayDateText.dayName(day)) }
        assertEquals("", TodayDateText.dayName(31))
    }

    @Test fun icuFieldsCountMonthsFromZero() {
        assertEquals(LunarDay(10, 25, false), TodayDateText.fromIcu(9, 25, 0))
        assertEquals(LunarDay(6, 1, true), TodayDateText.fromIcu(5, 1, 1))
    }

    /** The days checked against Foundation's Chinese calendar on the Mac (the iOS logic). */
    @Test fun linesForKnownDays() {
        assertEquals("12月3日 星期四 · 十月廿五", TodayDateText.line(LocalDate.of(2026, 12, 3), LunarDay(10, 25, false)))
        assertEquals("2月17日 星期二 · 正月初一", TodayDateText.line(LocalDate.of(2026, 2, 17), LunarDay(1, 1, false)))
        assertEquals("2月16日 星期一 · 腊月廿九", TodayDateText.line(LocalDate.of(2026, 2, 16), LunarDay(12, 29, false)))
        assertEquals("7月25日 星期五 · 闰六月初一", TodayDateText.line(LocalDate.of(2025, 7, 25), LunarDay(6, 1, true)))
        assertEquals("9月25日 星期五 · 八月十五", TodayDateText.line(LocalDate.of(2026, 9, 25), LunarDay(8, 15, false)))
        assertEquals("1月29日 星期三 · 正月初一", TodayDateText.line(LocalDate.of(2025, 1, 29), LunarDay(1, 1, false)))
    }

    @Test fun lineWithoutChineseCalendarIsTheGregorianDate() {
        assertEquals("2月10日 星期六", TodayDateText.line(LocalDate.of(2024, 2, 10), null))
    }

    // MARK: - Jots

    private fun memo(id: String, created: String, updated: String = created, title: String = "", content: String = "一句话") =
        MemoItem(id = id, title = title, content = content, createdAt = created, updatedAt = updated)

    @Test fun jotsAreMemosStartedTodayNewestFirst() {
        val memos = listOf(
            memo("a", at(today, 8)), memo("b", at(today, 12)),
            memo("old", at(today.minusDays(1), 23, 59), updated = at(today, 10)),
            memo("tomorrow", at(today.plusDays(1), 0, 1)),
        )
        assertEquals(listOf("b", "a"), TodayRules.jots(memos, emptyList(), today, zone).map { it.id })
    }

    @Test fun aMemoTurnedWholeIntoAPlanShowsAsThePlan() {
        val memos = listOf(memo("whole", at(today, 8)), memo("row", at(today, 9)))
        val plans = listOf(
            CheckInItem(id = "p1", title = "x", scheduledStart = at(today), createdAt = at(today), sourceMemoID = "whole"),
            CheckInItem(id = "p2", title = "y", scheduledStart = at(today), createdAt = at(today), sourceMemoID = "row", sourceMemoChecklistItemID = "item"),
        )
        assertEquals(listOf("row"), TodayRules.jots(memos, plans, today, zone).map { it.id })
    }

    @Test fun jotTextIsTheTitleOrTheFirstLine() {
        assertEquals("标题", TodayRules.jotText(memo("a", at(today), title = " 标题 ")))
        assertEquals("第一行", TodayRules.jotText(memo("a", at(today), content = "\n  第一行\n第二行")))
        assertEquals("买菜", TodayRules.jotText(MemoItem(id = "c", mode = "checklist", createdAt = at(today), updatedAt = at(today),
            checklistItems = listOf(MemoChecklistItem("1", " "), MemoChecklistItem("2", "买菜")))))
        assertEquals("无标题备忘", TodayRules.jotText(memo("a", at(today), content = " \n ")))
    }

    // MARK: - Plans

    private fun plan(id: String, start: String, status: String = "planned", completedAt: String? = null, archived: Boolean = false, created: String = start) =
        CheckInItem(id = id, title = id, scheduledStart = start, status = status, completedAt = completedAt, isArchived = archived, createdAt = created)

    @Test fun openPlansAreTodaysAndCarriedOnesInTimeOrder() {
        val plans = listOf(
            plan("later", at(today, 15)), plan("early", at(today, 8)), plan("late", at(today.minusDays(2), 10)),
            plan("tomorrow", at(today.plusDays(1), 8)), plan("done", at(today, 7), status = "completed", completedAt = at(today, 7, 30)),
            plan("archived", at(today, 9), archived = true),
        )
        val now = today.atTime(12, 0).atZone(zone).toInstant()
        assertEquals(listOf("late", "early", "later"), TodayRules.pendingPlans(plans, now, carriesOver = true, zone = zone).map { it.id })
        assertEquals(listOf("early", "later"), TodayRules.pendingPlans(plans, now, carriesOver = false, zone = zone).map { it.id })
    }

    @Test fun finishedPlansAreTodaysCompletedAndSkippedLatestFirst() {
        val plans = listOf(
            plan("first", at(today, 8), status = "completed", completedAt = at(today, 8, 30)),
            plan("second", at(today, 9), status = "completed", completedAt = at(today, 11)),
            plan("skipped", at(today, 10), status = "skipped"),
            plan("yesterday", at(today.minusDays(1), 9), status = "completed", completedAt = at(today.minusDays(1), 10)),
            plan("open", at(today, 9)),
        )
        // completedAt, or for a skipped plan its createdAt (10:00), newest first.
        assertEquals(listOf("second", "skipped", "first"), TodayRules.finishedPlans(plans, today, zone).map { it.id })
    }

    @Test fun todoIsAnAllDayPlanForTodayWithTheUsualLength() {
        val now = Instant.parse("2026-12-03T04:00:00Z")
        val plan = TodayRules.todoPlan("id", "寄材料", "work", today, zone, now, typicalMinutes = 40)
        assertEquals("2026-12-02T16:00:00Z", plan.scheduledStart)
        assertEquals("allDay", plan.scheduleKind)
        assertEquals(false, plan.detailsConfigured)
        assertNull(plan.plannedDurationEnabled)
        assertEquals(40, plan.plannedMinutes)
        assertEquals("work", plan.category)
        assertEquals("planned", plan.status)
        assertEquals(25, TodayRules.todoPlan("id", "x", "study", today, zone, now, null).plannedMinutes)
    }

    @Test fun jotIsAMemoWithTheTextAndNoTitle() {
        val now = Instant.parse("2026-12-03T04:00:00Z")
        val memo = TodayRules.jotMemo("m", "想到一件事", now)
        assertEquals("", memo.title)
        assertEquals("想到一件事", memo.content)
        assertEquals("note", memo.mode)
        assertEquals(now.toString(), memo.createdAt)
        assertEquals(now.toString(), memo.updatedAt)
    }

    // MARK: - Countdowns

    private fun event(id: String, date: LocalDate, pinned: Boolean = false, includesToday: Boolean? = false, repeat: String = "never", created: String = "2026-01-01T00:00:00Z") =
        CountdownEvent(id = id, title = id, targetDate = date.atStartOfDay(zone).toInstant().toString(), isPinned = pinned,
            includesToday = includesToday, repeatRule = repeat, createdAt = created)

    @Test fun twoNearestUpcomingDatesMarkedFirst() {
        val events = listOf(
            event("far", today.plusDays(40), pinned = true), event("near", today.plusDays(2)),
            event("mid", today.plusDays(10)), event("past", today.minusDays(1)),
        )
        assertEquals(listOf(TodayCountdown("far", "far", 40), TodayCountdown("near", "near", 2)),
            TodayRules.upcomingCountdowns(events, today, zone))
    }

    @Test fun todayCountsZeroAndIncludingTodayAddsOne() {
        val events = listOf(event("today", today), event("counted", today.plusDays(5), includesToday = true))
        assertEquals(listOf(0, 6), TodayRules.upcomingCountdowns(events, today, zone).map { it.days })
    }

    @Test fun yearlyDatesCountToTheNextOccurrence() {
        val events = listOf(event("birthday", LocalDate.of(1990, 12, 10), repeat = "yearly"))
        assertEquals(listOf(7), TodayRules.upcomingCountdowns(events, today, zone).map { it.days })
    }

    @Test fun equalDistancesKeepTheOlderFirst() {
        val events = listOf(event("newer", today.plusDays(3), created = "2026-05-01T00:00:00Z"), event("older", today.plusDays(3), created = "2026-02-01T00:00:00Z"))
        assertEquals(listOf("older", "newer"), TodayRules.upcomingCountdowns(events, today, zone).map { it.id })
    }

    @Test fun dayNumberTurnsVermilionInsideThreeDays() {
        assertTrue(TodayRules.isNear(0))
        assertTrue(TodayRules.isNear(3))
        assertFalse(TodayRules.isNear(4))
    }

    // MARK: - Small things

    @Test fun seedMatchesTheIOSUUIDBytes() {
        assertEquals(17 * 31 + 17 * 7 + 17, TodayRules.seed("11111111-1111-1111-1111-111111111111"))
        assertEquals(0xAB * 31 + 0xFF, TodayRules.seed("ab000000-0000-0000-0000-0000000000FF"))
        assertEquals("not-a-uuid".hashCode(), TodayRules.seed("not-a-uuid"))
    }

    @Test fun inkVariantOfSeedZero() {
        val variant = TodayInkVariant.of(0, 2.2)
        assertEquals(-26 * 2.2f, variant.rotation, 0.001f)
        assertEquals(1 - 0.11f * 2.2f, variant.scale, 0.001f)
        assertFalse(variant.flipsHorizontally)
        assertEquals(1 - 0.16f * 2.2f, variant.opacityScale, 0.001f)
        assertEquals(TodayInkVariant.of(663, 2.2), TodayInkVariant.of(663, 2.2))
    }

    @Test fun motionFollowsTheSettingAndTheSystem() {
        assertTrue(TodayMotion("full", false).isFull)
        assertFalse(TodayMotion("full", false).isOff)
        assertFalse(TodayMotion("reduced", false).isFull)
        assertFalse(TodayMotion("reduced", false).isOff)
        assertTrue(TodayMotion("off", false).isOff)
        assertTrue(TodayMotion("full", true).isOff)
        assertFalse(TodayMotion("full", true).isFull)
    }

    @Test fun entryKindReadsUnknownAsJot() {
        assertEquals(TodayEntryKind.Todo, TodayEntryKind.of("todo"))
        assertEquals(TodayEntryKind.Jot, TodayEntryKind.of("jot"))
        assertEquals(TodayEntryKind.Jot, TodayEntryKind.of(null))
        assertEquals(TodayEntryKind.Jot, TodayEntryKind.of("other"))
    }
}
