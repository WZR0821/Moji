package com.raydon.moji.android.data

import com.raydon.moji.core.*
import com.raydon.moji.android.ai.WeeklyLetter
import java.time.*
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.time.temporal.TemporalAdjusters
import java.util.Locale

internal enum class MojiHome { WRITE, DAYS, TIME }

internal class MojiDates(events: List<CountdownEvent>, now: Instant, zone: ZoneId = ZoneId.systemDefault()) {
    data class Entry(val event: CountdownEvent, val date: LocalDate, val days: Int)
    private val today = now.atZone(zone).toLocalDate()
    val entries = events.map { e ->
        val origin = Instant.parse(e.targetDate).atZone(zone).toLocalDate()
        val occurrence = CountdownPolicy.nextOccurrenceDate(kotlinx.datetime.LocalDate.parse(origin.toString()),
            e.repeatRule ?: "never", kotlinx.datetime.LocalDate.parse(today.toString()))
        val day = LocalDate.parse(occurrence.toString())
        val raw = ChronoUnit.DAYS.between(today, day).toInt()
        Entry(e, day, raw + if (e.includesToday == true) raw.compareTo(0) else 0)
    }.sortedWith(compareByDescending<Entry> { it.event.isPinned }.thenBy { it.days < 0 }
        .thenBy { kotlin.math.abs(ChronoUnit.DAYS.between(today, it.date)) }
        .thenBy { it.event.sortOrder ?: Int.MAX_VALUE }.thenBy { it.event.id.uppercase() })
    val next = entries.firstOrNull { it.days >= 0 }
    val label = next?.let { if (it.days == 0) "今天" else "${it.days} 天" } ?: "日子"
    val spoken = next?.let { "日子，${it.event.title}" + if (it.days == 0) "，今天" else "还有 $label" } ?: label
    companion object {
        fun timerLabel(seconds: Int?, paused: Boolean) = when {
            seconds == null -> "时间"
            paused -> "停着"
            else -> "${seconds.coerceAtLeast(0) / 60} 分"
        }
    }
}

/** A projection at a civil-day boundary. Never serialized into PlanSnapshot. */
internal class MojiIndex(
    val state: PlanSnapshot, now: Instant, carriesOver: Boolean, focusedId: String? = null,
    val zone: ZoneId = ZoneId.systemDefault(), hidden: Set<String> = emptySet(),
) {
    private fun stamp(raw: String) = Instant.parse(raw).atZone(zone)
    val today: LocalDate = now.atZone(zone).toLocalDate()
    val dates = MojiDates(state.countdowns, now, zone)
    val agenda = PlanAgenda(state.checkInItems, now, carriesOver, zone, focusedId ?: state.activeSession?.checkInItemID)
    val tasks = ordered(agenda.today)
    val held = agenda.held
    val finished = agenda.finished.filter { it.status == "completed" }
    val future = agenda.future.filterIsInstance<PlanAgenda.Section.Plans>().map { it.day }
    private val pending = (tasks + held).mapTo(mutableSetOf()) { it.id }
    val shownTasks get() = tasks.take(5)
    enum class RowAction { TOMORROW, RESTORE, TODAY }
    val foldedTasks get() = finished + held
    fun leadingAction(item: CheckInItem) = when {
        item.status == "completed" -> RowAction.RESTORE
        held.any { it.id == item.id } -> RowAction.TODAY
        else -> RowAction.TOMORROW
    }
    fun expandsToday(ids: Set<String>) = tasks.indices.any { it >= 5 && tasks[it].id in ids }
    val extraTasks get() = (tasks.size - 5).coerceAtLeast(0)
    private val sorted = state.memos.filterNot { it.id in hidden }
        .sortedWith(compareByDescending<MemoItem> { Instant.parse(it.createdAt) })
    val pinned = sorted.filter { it.isPinned }
    val notes = sorted.filterNot { it.isPinned }
    private val feed = pinned.take(3) + notes
    private val clock = DateTimeFormatter.ofPattern("H:mm", Locale.ROOT)
    fun shortDate(day: LocalDate) = "${day.monthValue}月${day.dayOfMonth}日"
    private fun age(day: LocalDate) = ChronoUnit.DAYS.between(day, today).toInt()
    private fun relative(day: LocalDate) = when (age(day)) {
        1 -> "昨天"
        in 2..6 -> "周" + "一二三四五六日"[day.dayOfWeek.value - 1]
        else -> shortDate(day)
    }
    fun ordered(day: PlanAgenda.Day): List<CheckInItem> {
        fun rank(x: CheckInItem) = when {
            stamp(x.scheduledStart).toLocalDate() < day.date -> 2
            (x.scheduleKind ?: "exactTime") == "exactTime" -> 0
            else -> 1
        }
        return (day.daytime + day.evening).sortedWith(compareBy<CheckInItem> { rank(it) }
            .thenBy { if (rank(it) != 1) Instant.parse(it.scheduledStart) else Instant.EPOCH }
            .thenBy { Instant.parse(it.createdAt) }.thenBy { it.id.uppercase() })
    }
    fun taskLabel(x: CheckInItem): String {
        val at = stamp(x.scheduledStart)
        val d = at.toLocalDate()
        return when {
            x.status == "completed" -> x.completedAt?.let { stamp(it).format(clock) }.orEmpty()
            held.any { it.id == x.id } -> shortDate(d)
            d < today -> relative(d) + "留下的"
            (x.scheduleKind ?: "exactTime") == "exactTime" -> at.format(clock)
            else -> ""
        }
    }
    data class NoteRow(val memo: MemoItem, val label: String, val depth: Int) {
        val detail: String get() = if (memo.mode == "checklist") {
            "${memo.checklistItems.size} 项，划掉 ${memo.checklistItems.count { it.isCompleted }}"
        } else memo.content.lineSequence().filter { it.isNotEmpty() }.drop(if (memo.title.isEmpty()) 1 else 0).firstOrNull().orEmpty()
    }
    fun noteRows(offset: Int = 0, limit: Int = 30): List<NoteRow> {
        val first = offset.coerceIn(0, feed.size)
        return (first until first + limit.coerceIn(0, feed.size - first)).map { i ->
            val m = feed[i]
            val at = stamp(m.createdAt)
            val d = at.toLocalDate()
            val label = when {
                m.isPinned -> "留着"
                d == today -> at.format(clock)
                i > 0 && !feed[i-1].isPinned && stamp(feed[i-1].createdAt).toLocalDate() == d -> ""
                else -> relative(d)
            }
            NoteRow(m, label, if (m.isPinned) 0 else age(d).coerceIn(0, 3))
        }
    }
    fun home(x: CheckInItem): MojiHome = when {
        x.isArchived == true -> MojiHome.WRITE
        x.kind != "planned" -> MojiHome.TIME
        x.status == "completed" -> if (stamp(x.completedAt ?: x.scheduledStart).toLocalDate() == today) MojiHome.WRITE else MojiHome.TIME
        x.status == "skipped" -> MojiHome.TIME
        x.id in pending || stamp(x.scheduledStart).toLocalDate() <= today -> MojiHome.WRITE
        else -> MojiHome.DAYS
    }
    enum class Kind { PLAN, MEMO, EVENT, RECORD, TEMPLATE, GOAL, REFLECTION, LETTER, SESSION }
    data class Hit(val id: String, val kind: Kind, val home: MojiHome, val date: Instant, val title: String)
    fun search(query: String, letters: List<WeeklyLetter> = emptyList()): List<Hit> {
        val key = query.trim()
        if (key.isEmpty()) return pinned.map { Hit(it.id, Kind.MEMO, MojiHome.WRITE, Instant.parse(it.createdAt), it.title.ifEmpty { it.content }) }
        val hits = mutableListOf<Hit>()
        fun add(id: String, kind: Kind, page: MojiHome, date: Instant, title: String, body: String = "") {
            if ("$title $body ${shortDate(date.atZone(zone).toLocalDate())}".contains(key, ignoreCase = true))
                hits += Hit(id, kind, page, date, title.ifEmpty { body })
        }
        for (m in sorted) add(m.id, Kind.MEMO, MojiHome.WRITE, Instant.parse(m.createdAt), m.title,
            m.content + " " + m.checklistItems.joinToString(" ") { it.text })
        for (x in state.checkInItems) add(x.id, Kind.PLAN, home(x), Instant.parse(x.completedAt ?: x.scheduledStart),
            x.title, x.note + " " + x.aiOrigin.orEmpty() + " " + shortDate(stamp(x.scheduledStart).toLocalDate()))
        for (e in dates.entries) add(e.event.id, Kind.EVENT, MojiHome.DAYS, e.date.atStartOfDay(zone).toInstant(),
            e.event.title, shortDate(stamp(e.event.targetDate).toLocalDate()))
        for (r in state.records) add(r.id, Kind.RECORD, MojiHome.TIME, Instant.parse(r.startDate), r.title, r.note)
        for (t in state.planTemplates) add(t.id, Kind.TEMPLATE, MojiHome.WRITE, Instant.parse(t.createdAt), t.title, t.note)
        fun week(key: String, fallback: String) = runCatching { LocalDate.parse(key).atStartOfDay(zone).toInstant() }.getOrElse { Instant.parse(fallback) }
        for (g in state.weeklyGoals) add(g.id, Kind.GOAL, MojiHome.TIME, week(g.weekStart,g.updatedAt), "周目标",
            "${g.weekStart} ${g.category.orEmpty()} ${g.targetCount ?: 0} 件 ${g.targetMinutes ?: 0} 分钟")
        for (l in state.weeklyReflections) add(l.id, Kind.REFLECTION, MojiHome.TIME, week(l.weekStart,l.updatedAt), "周回顾",
            "${l.weekStart} ${l.note} ${l.nextFocus}")
        for (letter in letters) {
            val parts = listOf(letter.week,letter.body,letter.nextFocus,letter.facts) +
                letter.evidence.flatMap { listOf(it.point) + it.plans }
            add(letter.week, Kind.LETTER, MojiHome.TIME, week(letter.week,Instant.ofEpochSecond(letter.createdAt.toLong()).toString()),
                letter.title,parts.joinToString(" "))
        }
        state.activeSession?.let { add(it.id, Kind.SESSION, MojiHome.TIME, Instant.parse(it.startedAt), it.title) }
        return hits.sortedWith(compareByDescending<Hit> { it.date }.thenBy { it.id.uppercase() })
    }
}

internal class MojiHistory(state: PlanSnapshot, now: Instant, zone: ZoneId = ZoneId.systemDefault()) {
    class Day(val date: LocalDate) {
        val records = mutableListOf<TimeRecord>()
        val completed = mutableListOf<CheckInItem>()
        var millis = 0L
        val seconds get() = millis / 1000L
        val strokes get() = completed.size.coerceAtMost(10)
    }
    class Period(val days: List<Day>) {
        val seconds = days.sumOf { it.millis } / 1000L
        val count = days.sumOf { it.completed.size }
    }
    private val days = mutableMapOf<LocalDate, Day>()
    val today: LocalDate = now.atZone(zone).toLocalDate()
    val firstWeek: LocalDate
    init {
        for (r in state.records.sortedBy { Instant.parse(it.startDate) }) {
            var t = Instant.parse(r.startDate)
            val end = Instant.parse(r.endDate)
            while (t < end) {
                val date = t.atZone(zone).toLocalDate()
                val stop = minOf(end, date.plusDays(1).atStartOfDay(zone).toInstant())
                if (stop <= t) break
                val day = days.getOrPut(date) { Day(date) }
                day.millis += Duration.between(t, stop).toMillis()
                day.records += r
                t = stop
            }
        }
        for (x in state.checkInItems) if (x.kind == "planned" && x.status == "completed" && x.isArchived != true) {
            val d = Instant.parse(x.completedAt ?: x.scheduledStart).atZone(zone).toLocalDate()
            days.getOrPut(d) { Day(d) }.completed += x
        }
        val weeks = (state.weeklyGoals.map { it.weekStart } + state.weeklyReflections.map { it.weekStart })
            .mapNotNull { runCatching { LocalDate.parse(it) }.getOrNull() }
        firstWeek = monday(minOf(today, days.keys.minOrNull() ?: today, weeks.minOrNull() ?: today))
    }
    fun day(d: LocalDate) = days[d] ?: Day(d)
    private fun monday(d: LocalDate): LocalDate = d.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY))
    fun week(d: LocalDate): Period {
        val start = monday(d)
        return Period((0L..6L).map { day(start.plusDays(it)) })
    }
    fun month(d: LocalDate) = Period((1..d.lengthOfMonth()).map { day(d.withDayOfMonth(it)) })
}
