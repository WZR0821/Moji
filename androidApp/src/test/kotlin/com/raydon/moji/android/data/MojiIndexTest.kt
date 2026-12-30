package com.raydon.moji.android.data

import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsConfiguration
import androidx.compose.ui.semantics.SemanticsModifier
import androidx.compose.ui.semantics.SemanticsProperties
import com.raydon.moji.core.*
import androidx.compose.ui.unit.dp
import com.raydon.moji.android.DayLandscape
import com.raydon.moji.android.DayHeaderDrag
import com.raydon.moji.android.DayHeroFrames
import com.raydon.moji.android.DayHeroSemantics
import com.raydon.moji.android.DayPaperDrag
import com.raydon.moji.android.DayReturnTarget
import androidx.compose.ui.geometry.Rect
import com.raydon.moji.android.ai.WeeklyLetter
import java.time.*
import org.junit.Assert.*
import org.junit.Test

class MojiIndexTest {
    private val zone = ZoneOffset.UTC
    private val now = Instant.parse("2026-12-26T12:00:00Z")
    private val today = LocalDate.parse("2026-12-26")
    private fun item(start: String, kind: String = "exactTime") =
        CheckInItem(start, "计划", scheduledStart = start + ":00Z", createdAt = now.toString(), scheduleKind = kind)
    private fun index(state: PlanSnapshot) = MojiIndex(state, now, true, zone = zone)
    @Test fun landscapeReservesTheAgendaBesideTwoToSixCalendarRows() {
        assertNull(DayLandscape.forWindow(393.dp, 752.dp))
        assertNull(DayLandscape.forWindow(1024.dp, 680.dp))
        for ((w, h) in listOf(804 to 293, 667 to 248, 568 to 240)) {
            val layout = requireNotNull(DayLandscape.forWindow(w.dp, h.dp))
            assertTrue(w.dp - layout.hero - layout.calendar - 29.dp > 150.dp)
            assertTrue(layout.travel + 30.dp + 24.dp + layout.rowHeight(2) * 2 <= h.dp)
            for (rows in 4..6) {
                assertTrue(30.dp + 48.dp + 24.dp + layout.rowHeight(rows) * rows <= h.dp + .01.dp)
            }
        }
    }

    @Test fun dayHeaderUsesReleasePositionForSparseMoves() {
        // 480 dpi. The last MOVE was only 77.4 px left, but UP was 270 px left.
        val drag = DayHeaderDrag(Offset(590f, 277f), 24f)
        drag.update(Offset(568.4f, 277f))
        drag.update(Offset(512.6f, 277f))
        assertNull(drag.step(120f))
        drag.update(Offset(320f, 277f))
        assertTrue(drag.claimed)
        assertEquals(1, drag.step(120f))
        val right = DayHeaderDrag(Offset(590f, 277f), 24f)
        right.update(Offset(860f, 277f))
        assertEquals(-1, right.step(120f))
    }

    @Test fun dayHeaderShortReleaseAndReversalCancelClickButAllowNextTap() {
        val start = Offset(590f, 277f)
        val drag = DayHeaderDrag(start, 24f)
        drag.update(Offset(578f, 277f))
        assertFalse(drag.claimed)
        drag.update(Offset(500f, 277f))
        assertTrue(drag.claimed)
        assertNull(drag.step(120f))
        drag.update(Offset(320f, 277f))
        drag.update(start)
        assertTrue(drag.claimed)
        assertNull(drag.step(120f))
        val tap = DayHeaderDrag(start, 24f)
        tap.update(start)
        assertFalse(tap.claimed)
    }

    @Test fun dayHeaderKeepsPostSlopAndDirectionThresholds() {
        val drag = DayHeaderDrag(Offset.Zero, 24f)
        drag.update(Offset(144f, 0f))
        assertNull(drag.step(120f))
        drag.update(Offset(145f, 0f))
        assertEquals(-1, drag.step(120f))
        drag.update(Offset(200f, 144f))
        assertNull(drag.step(120f))
    }

    @Test fun dayHeaderTouchTargetsStaySeparate() {
        for ((width, height) in listOf(320f to 176f, 360f to 216f, 375f to 243f, 393f to 352f, 620f to 156f, 512f to 660f)) {
            for (count in listOf("5", "17", "196", "1827", "今天")) {
                val slots = DayHeroFrames(width, height, count)
                val buttons = listOf(slots.title, slots.all, slots.value, slots.date)
                val context = "${width}x$height $count"
                for ((index, area) in buttons.withIndex()) {
                    assertTrue(context, area.width >= 47.99f && area.height >= 47.99f)
                    assertTrue(context, area.left >= 0 && area.right <= width && area.top >= 0 && area.bottom <= height)
                    for (other in buttons.drop(index + 1)) assertFalse(context, area.overlaps(other))
                }
            }
        }
    }

    @Test fun dayHeaderAnnouncesOneNumberBetweenAllAndDate() {
        fun config(modifier: Modifier) = modifier.foldIn(mutableListOf<SemanticsConfiguration>()) { list, element ->
            if (element is SemanticsModifier) list.add(element.semanticsConfiguration)
            list
        }.single()

        for ((days, expected) in listOf(5 to "还有 5 天", 17 to "还有 17 天", -1827 to "已经 1827 天", 0 to "今天")) {
            val number = config(DayHeroSemantics.number("妈妈生日", days))
            assertTrue(number.isClearingSemantics)
            assertEquals(listOf("妈妈生日，$expected"), number[SemanticsProperties.ContentDescription])
            val order = listOf(config(DayHeroSemantics.title), config(DayHeroSemantics.all),
                number, config(DayHeroSemantics.date)).map { it[SemanticsProperties.TraversalIndex] }
            assertTrue(order.zipWithNext().all { (first, next) -> first < next })
        }
    }

    @Test fun calendarUsesFullFingerTravelIncludingTouchSlop() {
        // 352dp header minus 52dp when open, 3px per dp. Even 101dp must
        // cross the 100dp threshold although only 93dp is beyond touch slop.
        val travel = 900f
        for (full in listOf(false, true)) {
            val drag = DayPaperDrag(24f)
            val sign = if (full) 1f else -1f
            val first = Offset(0f, 36f * sign)
            val overSlop = Offset(0f, 12f * sign)
            drag.moveBy(first)
            assertEquals(first, drag.translation)
            assertEquals(overSlop, drag.afterSlop)
            var last = 36f
            for (distance in listOf(240f, 300f, 303f, 450f, 450f, 960f, 450f, 240f, 0f)) {
                drag.moveBy(Offset(0f, (distance - last) * sign))
                last = distance
                assertEquals(sign * distance, drag.translation.y, 0.001f)
                val fraction = DayPaperDrag.fraction(full, drag.translation.y, travel)
                val moved = (if (full) 1f - fraction else fraction) * travel
                assertEquals(minOf(distance, travel), moved, 0.001f)
                if (distance <= 300f) assertNull(drag.expanded(travel))
                else assertEquals(!full, drag.expanded(travel))
            }
        }
    }

    @Test fun returningPaperPreservesTheOriginalTarget() {
        val date = LocalDate.of(2026, 12, 29)
        val handle = Rect(0f, 400f, 375f, 430f)
        val first = Rect(70f, 454f, 120f, 498f)
        val cells = mutableMapOf(date to first, date.plusDays(7) to first.translate(0f, 44f))
        val down = Offset(88f, 476f)
        val captured = DayReturnTarget.at(down, handle, cells)
        cells.replaceAll { _, r -> r.translate(0f, -60f) }
        assertEquals(date.plusDays(7), DayReturnTarget.at(down, handle, cells)?.date)
        assertEquals(date, captured?.date)
        assertEquals(first, captured?.rect)
        assertEquals(handle, DayReturnTarget.at(Offset(88f, 415f), handle, cells)?.rect)
        assertEquals(null, DayReturnTarget.at(Offset(0f, 0f), handle, cells))
    }

    @Test fun calendarKeepsMonthSwipeDistanceAfterSlop() {
        val drag = DayPaperDrag(8f)
        drag.moveBy(Offset(-10f, 0f))
        drag.moveBy(Offset(-30f, 0f))
        assertEquals(-32f, drag.afterSlop.x, 0f)
        assertEquals(-40f, drag.translation.x, 0f)
        assertNull(drag.expanded(300f))
    }

    @Test fun calendarCountsTheLastSegmentBeforeChoosingAMonth() {
        for (sign in listOf(-1f, 1f)) {
            val drag = DayPaperDrag(24f)
            // 3 px/dp. The 174 ms trace ends with a jump from 685.4 to 860 on UP.
            var previous = 590f
            for (x in listOf(608f, 635f, 685.4f)) {
                drag.moveBy(Offset((x - previous) * sign, 0f))
                previous = x
            }
            assertEquals(23.8f * sign, drag.afterSlop.x / 3f, 0.001f)
            assertNull(drag.monthStep(96f))
            drag.moveBy(Offset((860f - previous) * sign, 0f))
            assertEquals(82f * sign, drag.afterSlop.x / 3f, 0.001f)
            assertEquals(-sign.toInt(), drag.monthStep(96f))
        }
    }

    @Test fun calendarCanFirstCrossSlopOnRelease() {
        for (sign in listOf(-1f, 1f)) {
            val horizontal = DayPaperDrag(24f)
            horizontal.moveBy(Offset(12f * sign, 0f))
            assertFalse(horizontal.claimed)
            horizontal.moveBy(Offset(258f * sign, 0f))
            assertTrue(horizontal.claimed)
            assertEquals(-sign.toInt(), horizontal.monthStep(96f))

            val vertical = DayPaperDrag(24f)
            vertical.moveBy(Offset(0f, 303f * sign))
            assertNull(vertical.monthStep(96f))
            assertEquals(sign < 0, vertical.expanded(900f))
        }
    }

    @Test fun calendarShortDragAndReturnCancelTapWithoutTurning() {
        val drag = DayPaperDrag(24f)
        drag.moveBy(Offset(90f, 0f))
        assertTrue(drag.claimed)
        assertNull(drag.monthStep(96f))
        drag.moveBy(Offset(180f, 0f))
        assertEquals(-1, drag.monthStep(96f))
        drag.moveBy(Offset(-270f, 0f))
        assertTrue(drag.claimed)
        assertEquals(Offset.Zero, drag.translation)
        assertNull(drag.monthStep(96f))
        assertNull(drag.expanded(900f))
        val tap = DayPaperDrag(24f)
        tap.moveBy(Offset(3f, 4f))
        assertFalse(tap.claimed)
    }

    @Test fun calendarUsesStrictDistanceAndFinalDirection() {
        val drag = DayPaperDrag(24f)
        drag.moveBy(Offset(120f, 0f))
        assertNull(drag.monthStep(96f))
        drag.moveBy(Offset(1f, 0f))
        assertEquals(-1, drag.monthStep(96f))
        drag.moveBy(Offset(0f, 97f))
        assertNull(drag.monthStep(96f))
        drag.moveBy(Offset(0f, 206f))
        assertNull(drag.monthStep(96f))
        assertEquals(false, drag.expanded(900f))
    }

    @Test fun taskOrderAndLimit() {
        val items = listOf(item("2026-12-25T08:00"),item("2026-12-26T00:00","allDay"),item("2026-12-26T20:00"),
            item("2026-12-26T10:30"),item("2026-12-26T14:00"),item("2026-12-26T17:00"),item("2026-12-27T10:00"))
        val i = index(PlanSnapshot(checkInItems = items))
        assertEquals(listOf("10:30","14:00","17:00","20:00","","昨天留下的"),i.tasks.map(i::taskLabel))
        assertEquals(5, i.shownTasks.size)
        assertEquals(1, i.extraTasks)
        assertEquals(1, i.future.size)
        assertEquals(MojiHome.DAYS, i.home(items[6]))
    }
    @Test fun disabledCarryAndInvisibleMemos() {
        val p = item("2026-12-25T01:00")
        val m = MemoItem("m","隐藏",createdAt = now.toString(),updatedAt = now.toString())
        val i = MojiIndex(PlanSnapshot(checkInItems = listOf(p), memos = listOf(m)),now,false,zone = zone,hidden = setOf("m"))
        assertEquals(listOf(p), i.held)
        assertEquals("12月25日",i.taskLabel(p))
        assertEquals(MojiHome.WRITE,i.search("12月25日").single().home)
        assertTrue(i.search("隐藏").isEmpty())
    }
    @Test fun memoPagesKeepDateOnlyOnceAndUseCreationTime() {
        val pinned = List(4) { MemoItem(it.toString(),isPinned = true,createdAt = now.toString(),updatedAt = now.toString()) }
        val notes = listOf("2026-12-25T03:00","2026-12-25T04:00","2026-12-26T10:15","2026-12-19T20:00").map {
            MemoItem(it,it,createdAt = "$it:00Z",updatedAt = now.toString())
        }
        val i = index(PlanSnapshot(memos = pinned + notes))
        assertEquals(listOf("留着","留着","留着","10:15","昨天","","12月19日"),i.noteRows().map { it.label })
        assertEquals("",i.noteRows(offset = 5).first().label)
        assertEquals(3,i.noteRows().last().depth)
        assertEquals(4,i.search("").size)
    }
    @Test fun tabs() {
        val old = CountdownEvent("a","过去","2026-12-20T12:00:00Z",isPinned = true,createdAt = now.toString())
        val current = old.copy(id = "b",targetDate = now.toString(),isPinned = false)
        val pin = old.copy(id = "c",targetDate = "2027-01-01T08:00:00Z")
        assertEquals("日子",MojiDates(listOf(old),now,zone).label)
        assertEquals("今天",MojiDates(listOf(old,current),now,zone).label)
        assertEquals("6 天",MojiDates(listOf(current,pin),now,zone).label)
        assertEquals("时间",MojiDates.timerLabel(null,false))
        assertEquals("18 分",MojiDates.timerLabel(1122,false))
        assertEquals("停着",MojiDates.timerLabel(1,true))
    }
    @Test fun recurrenceAndInclusiveDate() {
        val m = CountdownEvent("m","月底","2026-01-31T00:00:00Z",createdAt = now.toString(),repeatRule = "monthly",includesToday = true)
        val d = MojiDates(listOf(m),Instant.parse("2026-02-25T00:00:00Z"),zone)
        assertEquals("4 天",d.label)
        assertEquals(LocalDate.parse("2026-02-28"),d.next?.date)
        assertEquals("31 天",MojiDates(listOf(m),Instant.parse("2026-03-01T00:00:00Z"),zone).label)
    }
    @Test fun midnightWeekMonthAndCompletions() {
        val r = TimeRecord("r","读",startDate = "2026-11-30T23:50:00Z",endDate = "2026-12-01T00:20:00Z")
        val p = item("2026-12-01T14:00").copy(status = "completed", completedAt = now.toString())
        val state = PlanSnapshot(records = listOf(r), checkInItems = listOf(p,p.copy(id = "s",status = "skipped")))
        val h = MojiHistory(state,now,zone)
        assertEquals(1200L,h.month(today).seconds)
        assertEquals(1800L,h.week(LocalDate.parse("2026-11-30")).seconds)
        assertEquals(600L,h.day(LocalDate.parse("2026-11-30")).seconds)
        assertEquals(1,h.week(today).count)
        assertEquals(MojiHome.WRITE,index(state).home(p))
        assertEquals(MojiHome.TIME,MojiIndex(state,now.plusSeconds(86400),true,zone = zone).home(p))
    }
    @Test fun searchIncludesChecklistAndHistory() {
        val m = MemoItem("m",mode = "checklist",checklistItems = listOf(MemoChecklistItem("i","Tea")),
            createdAt = now.toString(),updatedAt = now.toString())
        val e = CountdownEvent("e","TEA",now.toString(),createdAt = now.toString())
        val r = TimeRecord("r","茶",startDate = now.toString(),endDate = now.toString(),note = "tea")
        val i = index(PlanSnapshot(records = listOf(r),countdowns = listOf(e),memos = listOf(m)))
        assertEquals(setOf(MojiHome.WRITE,MojiHome.DAYS,MojiHome.TIME),i.search("tea").map { it.home }.toSet())
        assertEquals("1 项，划掉 0",i.noteRows().first().detail)
    }
    @Test fun localLetterKeepsArchiveKeyAndEvidence() {
        val letter = WeeklyLetter("2026-12-21","读书的一周","整理书架","归档","",
            listOf(WeeklyLetter.Evidence("阅读",listOf("找书签"))),0.0)
        val hit = index(PlanSnapshot()).search("书签",listOf(letter)).single()
        assertEquals(MojiIndex.Kind.LETTER,hit.kind)
        assertEquals(letter.week,hit.id)
        assertEquals(MojiHome.TIME,hit.home)
        assertEquals(Instant.parse("2026-12-21T00:00:00Z"),hit.date)
    }
    @Test fun foldedPlansUseCompletionClockAndOriginalDate() {
        val held = item("2026-12-21T09:10")
        val done = item("2026-12-25T09:10").copy(status="completed",completedAt=now.toString())
        val i = index(PlanSnapshot(checkInItems=listOf(held,done)))
        assertEquals(listOf("12:00","12月21日"),i.foldedTasks.map(i::taskLabel))
        assertEquals(listOf(MojiIndex.RowAction.RESTORE,MojiIndex.RowAction.TODAY),i.foldedTasks.map(i::leadingAction))
        val tasks = (10..15).map { item("2026-12-26T$it:00") }
        val today = index(PlanSnapshot(checkInItems=tasks))
        assertTrue(today.expandsToday(setOf(tasks.last().id)))
        assertFalse(today.expandsToday(setOf(tasks.first().id)))
    }
}
