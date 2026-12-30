package com.raydon.moji.android.data

import com.raydon.moji.core.CheckInItem
import com.raydon.moji.core.PlanSnapshot
import com.raydon.moji.core.TimeRecord
import java.time.Duration
import java.time.Instant
import java.util.UUID

/** Local stopwatch, never a new phase in the portable pomodoro state. */
internal data class CountUpSession(
    val id: String,
    val title: String,
    val category: String,
    val planId: String?,
    val anchor: Instant,
    val running: Boolean = true,
    val bankedMillis: Long = 0L,
) {
    companion object {
        fun start(now: Instant, plan: CheckInItem? = null) = CountUpSession(
            UUID.randomUUID().toString(), plan?.title ?: "专注记录", plan?.category ?: "study", plan?.id, now,
        )
    }

    private fun elapsedMillis(now: Instant): Long = bankedMillis +
        if (running) Duration.between(anchor, now).toMillis().coerceAtLeast(0) else 0L

    fun seconds(now: Instant): Long = elapsedMillis(now) / 1000L

    fun pause(now: Instant): CountUpSession = if (!running) this else
        copy(anchor = maxOf(anchor, now), running = false, bankedMillis = elapsedMillis(now))

    fun resume(now: Instant): CountUpSession = if (running) this else copy(anchor = now, running = true)

    /** As in pomodoro, bank net time as one interval ending at the last running instant. */
    fun finish(state: PlanSnapshot, now: Instant): PlanSnapshot {
        val duration = seconds(now)
        if (duration <= 0 || state.records.any { it.id == id }) return state
        val end = if (running) maxOf(anchor, now) else anchor
        val link = planId?.takeIf { id -> state.checkInItems.any { it.id == id } }
        val record = TimeRecord(id = id, title = title, category = category, checkInItemID = link,
            startDate = end.minusSeconds(duration).toString(), endDate = end.toString())
        return state.copy(records = state.records + record)
    }
}
