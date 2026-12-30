package com.raydon.moji.android.data

import com.raydon.moji.core.CheckInItem
import com.raydon.moji.core.PlanSnapshot
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/** Read model only. Neither carrying nor folding changes a stored date. */
internal class PlanAgenda(
    plans: List<CheckInItem>,
    now: Instant,
    carriesOver: Boolean,
    zone: ZoneId = ZoneId.systemDefault(),
    focusedId: String? = null,
) {
    data class Day(val date: LocalDate, val daytime: List<CheckInItem>, val evening: List<CheckInItem>) {
        val count get() = daytime.size + evening.size
    }

    sealed interface Section {
        data class Plans(val day: Day) : Section
        /** Both dates are inclusive. */
        data class Empty(val from: LocalDate, val through: LocalDate) : Section
    }

    val today: Day
    val held: List<CheckInItem>
    val finished: List<CheckInItem>
    val future: List<Section>
    val pendingCounts: Map<LocalDate, Int>

    init {
        val start = now.atZone(zone).toLocalDate()
        val days = sortedMapOf<LocalDate, MutableList<CheckInItem>>()
        val waiting = mutableListOf<CheckInItem>()
        val ended = mutableListOf<CheckInItem>()
        val order = compareBy<CheckInItem> { Instant.parse(it.scheduledStart) }
            .thenBy { Instant.parse(it.createdAt) }.thenBy { it.id.uppercase() }
        for (item in plans) {
            if (item.kind != "planned" || item.isArchived == true) continue
            if (item.status == "completed" || item.status == "skipped") {
                if (Instant.parse(item.completedAt ?: item.scheduledStart).atZone(zone).toLocalDate() == start) ended += item
                continue
            }
            val date = Instant.parse(item.scheduledStart).atZone(zone).toLocalDate()
            val key = when {
                item.status == "inProgress" || item.id == focusedId -> start
                item.status != "planned" -> continue
                date >= start -> date
                isHeld(item, start, zone, carriesOver) -> {
                    waiting += item
                    continue
                }
                else -> start
            }
            days.getOrPut(key) { mutableListOf() } += item
        }
        fun group(date: LocalDate, items: List<CheckInItem>): Day {
            val (evening, normal) = items.sortedWith(order).partition {
                it.scheduleKind == "evening" || ((it.scheduleKind ?: "exactTime") == "exactTime" &&
                    Instant.parse(it.scheduledStart).atZone(zone).hour >= 18)
            }
            return Day(date, normal, evening)
        }
        held = waiting.sortedWith(order)
        finished = ended.sortedWith(compareByDescending<CheckInItem> { Instant.parse(it.completedAt ?: it.createdAt) }
            .thenBy { it.id.uppercase() })
        today = group(start, days.remove(start).orEmpty())
        pendingCounts = days.mapValues { it.value.size } + (start to today.count)
        future = buildList {
            var previous = start
            for ((date, items) in days) {
                if (previous.plusDays(1) < date) add(Section.Empty(previous.plusDays(1), date.minusDays(1)))
                add(Section.Plans(group(date, items)))
                previous = date
            }
        }
    }

    sealed interface Decision {
        data object Today : Decision
        data class Later(val date: LocalDate) : Decision
        data object Archive : Decision
    }

    companion object {
        private fun isHeld(item: CheckInItem, today: LocalDate, zone: ZoneId, carriesOver: Boolean): Boolean =
            item.kind == "planned" && item.status == "planned" && item.isArchived != true &&
                ChronoUnit.DAYS.between(Instant.parse(item.scheduledStart).atZone(zone).toLocalDate(), today) >= (if (carriesOver) 3L else 1L)

        /** Apply to the latest snapshot inside the repository mutex. */
        fun resolve(
            state: PlanSnapshot, id: String, decision: Decision, now: Instant, carriesOver: Boolean,
            blockedId: String? = null, zone: ZoneId = ZoneId.systemDefault(),
        ): PlanSnapshot {
            if (id == blockedId || id == state.activeSession?.checkInItemID) return state
            val today = now.atZone(zone).toLocalDate()
            val item = state.checkInItems.firstOrNull { it.id == id && isHeld(it, today, zone, carriesOver) } ?: return state
            val changed = if (decision == Decision.Archive) item.copy(isArchived = true) else {
                val target = if (decision is Decision.Later) {
                    if (decision.date <= today) return state
                    decision.date
                } else today
                val time = Instant.parse(item.scheduledStart).atZone(zone).toLocalTime()
                item.copy(scheduledStart = target.atTime(time).atZone(zone).toInstant().toString())
            }
            return state.copy(checkInItems = state.checkInItems.map { if (it.id == id) changed else it })
        }
    }
}
