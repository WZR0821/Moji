package com.raydon.moji.android

import com.raydon.moji.android.ai.EntrySuggestion
import com.raydon.moji.android.ai.QuickEntryParser
import com.raydon.moji.core.*
import java.time.*
import java.util.UUID

internal data class WriteBatch(val plans: List<CheckInItem> = emptyList(), val notes: List<MemoItem> = emptyList()) {
    val ids = (plans.map { it.id } + notes.map { it.id }).toSet()
    fun exists(state: PlanSnapshot): Boolean {
        val present = state.checkInItems.mapTo(hashSetOf()) { it.id }
        state.memos.mapTo(present) { it.id }
        return ids.isNotEmpty() && present.containsAll(ids)
    }
}

internal fun writingHorizontal(x: Float, y: Float) = kotlin.math.abs(x) > 1.5f * kotlin.math.abs(y)

internal data class MojiWriting(
    val text: String = "", val preference: Boolean = false, val forcePlan: Boolean? = null,
    val date: LocalDate? = null, val time: LocalTime? = null, val combine: Boolean = false,
    val checklist: Boolean = false,
) {
    val lines get() = text.lines().map { it.trim() }.filter { it.isNotEmpty() }
    fun suggestion(line: String, now: ZonedDateTime, category: String): EntrySuggestion {
        val tokens = QuickEntryParser.tokens(line, now, emptyList(), category)
        val parsed = QuickEntryParser.suggestion(line,tokens,tokens.map { it.id }.toSet()) ?: EntrySuggestion()
        return if (date == null) parsed else parsed.copy(day = date, scheduleKind = if (time == null) "allDay" else "exactTime",
            hour = time?.hour ?: 0, minute = time?.minute ?: 0)
    }
    fun asTask(info: EntrySuggestion) = !checklist && (forcePlan ?: (preference || info.day != null ||
        info.scheduleKind != null || info.repeatRule != null))

    fun batch(now: ZonedDateTime, category: String, minutes: Int = 25): WriteBatch {
        val stamp = now.toInstant().toString()
        val values = lines
        if (values.isEmpty()) return WriteBatch()
        if (checklist) return WriteBatch(notes = listOf(MemoItem(newId(), values.first(), mode = "checklist",
            checklistItems = values.drop(1).map { MemoChecklistItem(newId(),it) },createdAt = stamp,updatedAt = stamp)))
        val plans = mutableListOf<CheckInItem>()
        val notes = mutableListOf<MemoItem>()
        for (line in if (combine) listOf(text.trim()) else values) {
            val info = suggestion(line,now,category)
            if (asTask(info)) {
                val item = CheckInItem(newId(),line,category,scheduledStart = now.toLocalDate().atStartOfDay(now.zone).toInstant().toString(),
                    plannedMinutes = minutes, createdAt = stamp,scheduleKind = "allDay",plannedDurationEnabled = false)
                plans += info.applied(item,now.zone) ?: item
            } else notes += MemoItem(newId(),content = line,createdAt = stamp,updatedAt = stamp)
        }
        return WriteBatch(plans,notes)
    }
}
internal fun newId() = UUID.randomUUID().toString()
internal data class RemovedPlan(val item: CheckInItem,val records: List<TimeRecord>)
internal data class WriteTarget(val kind: String, val id: String = "")
