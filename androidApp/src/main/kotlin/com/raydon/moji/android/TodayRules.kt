package com.raydon.moji.android

import com.raydon.moji.core.CheckInItem
import com.raydon.moji.core.ChecklistPolicy
import com.raydon.moji.core.CountdownEvent
import com.raydon.moji.core.CountdownPolicy
import com.raydon.moji.core.MemoItem
import java.time.Instant
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale

// The rules behind 今天 (iOS TodayView), kept free of Compose so they can be
// tested on the JVM. The page keeps nothing of its own: a line written there is
// a memo (墨点) or one of today's plans (圆圈), the same records 备忘 and 计划 show.

/** What a line written on 今天 becomes: 随手记 (a memo) or 今天要做 (a plan for today). */
enum class TodayEntryKind(val raw: String) {
    Jot("jot"),
    Todo("todo");

    companion object {
        /** The stored value; anything unknown reads as 随手记, as on iOS. */
        fun of(raw: String?): TodayEntryKind = entries.firstOrNull { it.raw == raw } ?: Jot
    }
}

/**
 * iOS TodayMotion: the ink motion setting (full / reduced / off) and the system's
 * reduce-motion switch, which on Android is an animator duration scale of 0.
 */
data class TodayMotion(val level: String, val reduceMotion: Boolean) {
    val isOff: Boolean get() = level == "off" || reduceMotion
    /** An unknown setting reads as 完整, as InkMotionLevel(rawValue:) ?? .full does. */
    val isFull: Boolean get() = level != "reduced" && level != "off" && !reduceMotion
}

data class TodayCountdown(val id: String, val title: String, val days: Int)

/** A day of the Chinese calendar: [month] 1…12, [day] 1…30. */
data class LunarDay(val month: Int, val day: Int, val isLeap: Boolean)

/** iOS InkVariant: a stable spin, scale, mirror and weight for one piece of ink artwork. */
data class TodayInkVariant(val rotation: Float, val scale: Float, val flipsHorizontally: Boolean, val opacityScale: Float) {
    companion object {
        fun of(seed: Int, spread: Double = 1.0): TodayInkVariant {
            // Swift: UInt64(bitPattern: Int64(seed &* 2_654_435_761)), then the same integer hash.
            var hash = (seed.toLong() * 2_654_435_761L).toULong()
            hash = hash xor (hash shr 13)
            hash *= 0x9E3779B97F4A7C15uL
            hash = hash xor (hash shr 7)
            val angleUnit = (hash and 0xFFuL).toDouble() / 255.0
            val scaleUnit = ((hash shr 8) and 0xFFuL).toDouble() / 255.0
            val opacityUnit = ((hash shr 16) and 0xFFuL).toDouble() / 255.0
            return TodayInkVariant(
                rotation = ((angleUnit * 2 - 1) * 26 * spread).toFloat(),
                scale = (1 + (scaleUnit * 2 - 1) * 0.11 * spread).toFloat(),
                flipsHorizontally = ((hash shr 24) and 1uL) == 1uL,
                opacityScale = (1 + (opacityUnit * 2 - 1) * 0.16 * spread).toFloat(),
            )
        }
    }
}

object TodayRules {
    /** Jots listed on the page; the rest are counted in a line that opens 备忘. */
    const val visibleJotLimit = 6

    /**
     * Memos started today (not merely edited), newest first. A memo already turned
     * into a plan as a whole shows as that plan instead, so the same line is never
     * listed twice; one with only a checklist row turned into a plan still shows.
     */
    fun jots(memos: List<MemoItem>, plans: List<CheckInItem>, today: LocalDate, zone: ZoneId): List<MemoItem> {
        val converted = plans.filter { it.sourceMemoChecklistItemID == null }.mapNotNull { it.sourceMemoID }.toSet()
        return memos
            .filter { memo -> instant(memo.createdAt)?.atZone(zone)?.toLocalDate() == today && memo.id !in converted }
            .sortedByDescending { instant(it.createdAt) ?: Instant.EPOCH }
    }

    /** The same open plans as 计划's 今日计划 (PlanScreen's schedulePending), in time order. */
    fun pendingPlans(plans: List<CheckInItem>, now: Instant, carriesOver: Boolean, zone: ZoneId): List<CheckInItem> =
        plans.filter {
            it.kind == "planned" && it.isArchived != true && it.status in listOf("planned", "inProgress") &&
                ChecklistPolicy.isVisible(it.scheduledStart, it.status, now.toString(), carriesOver, zone.id)
        }.sortedWith(compareBy<CheckInItem> { it.scheduledStart }.thenBy { it.createdAt })

    /** Finished or skipped today, as 计划's 今日已结束 counts them, the latest first. */
    fun finishedPlans(plans: List<CheckInItem>, today: LocalDate, zone: ZoneId): List<CheckInItem> =
        plans.filter {
            it.kind == "planned" && it.isArchived != true && it.status in listOf("completed", "skipped") &&
                instant(it.completedAt ?: it.scheduledStart)?.atZone(zone)?.toLocalDate() == today
        }.sortedByDescending { it.completedAt ?: it.createdAt }

    /**
     * The two nearest dates still to come, a marked one first: iOS
     * CountdownOrdering.sorted(mode: .date) over the dates that have not passed,
     * with the day count the 时刻 list shows (今天 counts as 0).
     */
    fun upcomingCountdowns(events: List<CountdownEvent>, today: LocalDate, zone: ZoneId): List<TodayCountdown> =
        events.mapNotNull { event ->
            val origin = instant(event.targetDate)?.atZone(zone)?.toLocalDate() ?: return@mapNotNull null
            val next = CountdownPolicy.nextOccurrenceDate(kotlinDate(origin), event.repeatRule ?: "never", kotlinDate(today))
            val raw = ChronoUnit.DAYS.between(today, LocalDate.parse(next.toString()))
            if (raw < 0) return@mapNotNull null
            val days = if (event.includesToday == true && raw > 0) raw + 1 else raw
            event to days
        }.sortedWith(
            compareBy<Pair<CountdownEvent, Long>> { !it.first.isPinned }
                .thenBy { it.second }
                .thenBy { instant(it.first.createdAt) ?: Instant.EPOCH }
        ).take(2).map { (event, days) -> TodayCountdown(event.id, event.title, days.toInt()) }

    /** The day number is ink, and vermilion inside three days, as the 倒数日 list marks them. */
    fun isNear(days: Int): Boolean = days <= 3

    /** 随手记: a memo whose text is what was written, with no title. */
    fun jotMemo(id: String, text: String, now: Instant): MemoItem =
        MemoItem(id = id, title = "", content = text, mode = "note", createdAt = now.toString(), updatedAt = now.toString())

    /**
     * 今天要做: an all-day plan for today of the default type, its length the usual one
     * for that type ([typicalMinutes], MojiLocalRules.typicalMinutes on iOS) or 25.
     */
    fun todoPlan(id: String, title: String, category: String, today: LocalDate, zone: ZoneId, now: Instant, typicalMinutes: Int?): CheckInItem =
        CheckInItem(
            id = id, title = title, category = category,
            scheduledStart = today.atStartOfDay(zone).toInstant().toString(),
            plannedMinutes = maxOf(1, typicalMinutes ?: 25),
            createdAt = now.toString(), scheduleKind = "allDay", detailsConfigured = false,
        )

    /**
     * iOS TodayLayout.seed: a seed that stays the same across launches, from the
     * UUID's bytes 0, 1 and 15. An id that is not a UUID falls back to its hash.
     */
    fun seed(id: String): Int {
        val hex = id.replace("-", "")
        if (hex.length != 32 || hex.any { it.digitToIntOrNull(16) == null }) return id.hashCode()
        fun byte(index: Int) = hex.substring(index * 2, index * 2 + 2).toInt(16)
        return byte(0) * 31 + byte(1) * 7 + byte(15)
    }

    /** What a memo row reads: its title, or else its first line (iOS TodayText.jot). */
    fun jotText(memo: MemoItem): String {
        val title = memo.title.trim()
        if (title.isNotEmpty()) return title
        val lines = if (memo.mode == "checklist") memo.checklistItems.map { it.text } else memo.content.lines()
        return lines.map { it.trim() }.firstOrNull { it.isNotEmpty() } ?: "无标题备忘"
    }

    /** Stored dates are ISO instants, sometimes with an offset instead of Z. */
    fun instant(text: String?): Instant? {
        if (text == null) return null
        return runCatching { Instant.parse(text) }.getOrNull()
            ?: runCatching { OffsetDateTime.parse(text).toInstant() }.getOrNull()
    }

    private fun kotlinDate(date: LocalDate) = kotlinx.datetime.LocalDate(date.year, date.monthValue, date.dayOfMonth)
}

/** 12月3日 星期四 · 十月廿五: the Gregorian date, then the Chinese calendar day. */
object TodayDateText {
    fun line(date: LocalDate, lunar: LunarDay?): String {
        val solar = solarText(date)
        return if (lunar == null) solar else "$solar · ${lunarText(lunar)}"
    }

    fun solarText(date: LocalDate): String = date.format(DateTimeFormatter.ofPattern("M月d日 EEEE", Locale.SIMPLIFIED_CHINESE))

    fun lunarText(lunar: LunarDay): String = (if (lunar.isLeap) "闰" else "") + monthName(lunar.month) + dayName(lunar.day)

    fun monthName(month: Int): String = when (month) {
        1 -> "正月"
        11 -> "冬月"
        12 -> "腊月"
        else -> digit(month) + "月"
    }

    fun dayName(day: Int): String = when (day) {
        in 1..10 -> "初" + digit(day)
        in 11..19 -> "十" + digit(day - 10)
        20 -> "二十"
        in 21..29 -> "廿" + digit(day - 20)
        30 -> "三十"
        else -> ""
    }

    /** ICU's fields as they come: MONTH counts from 0, IS_LEAP_MONTH is 0 or 1. */
    fun fromIcu(month: Int, day: Int, isLeapMonth: Int): LunarDay = LunarDay(month + 1, day, isLeapMonth == 1)

    /**
     * The Chinese calendar day of [millis] in the device's time zone, from
     * android.icu (API 24+). The one call plain JVM tests cannot make; null if
     * the calendar is unavailable, and then the line shows the Gregorian date only.
     */
    fun lunarDay(millis: Long): LunarDay? = runCatching {
        val calendar = android.icu.util.ChineseCalendar()
        calendar.timeInMillis = millis
        fromIcu(
            calendar.get(android.icu.util.Calendar.MONTH),
            calendar.get(android.icu.util.Calendar.DAY_OF_MONTH),
            calendar.get(android.icu.util.Calendar.IS_LEAP_MONTH),
        )
    }.getOrNull()

    private fun digit(value: Int): String {
        val names = listOf("", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十")
        return if (value in names.indices) names[value] else value.toString()
    }
}
