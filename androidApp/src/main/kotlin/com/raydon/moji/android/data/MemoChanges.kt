package com.raydon.moji.android.data

import com.raydon.moji.core.MemoItem
import com.raydon.moji.core.PlanSnapshot
import java.time.Instant

/** Monotonic timers in process. Persist the original expiration across restarts. */
internal class MemoChanges {
    private data class Pending(val memo: MemoItem, val deadline: Long)
    data class Deletion(val memo: MemoItem, val expiresAtMillis: Long)
    private data class PendingDeletion(val request: Deletion, val deadline: Long)
    private val edits = mutableMapOf<String, Pending>()
    private val deletions = mutableMapOf<String, PendingDeletion>()
    private val cleared = mutableSetOf<String>()

    val nextDeadline get() = (edits.values.map { it.deadline } + deletions.values.map { it.deadline }).minOrNull()
    val drafts get() = edits.values.map { it.memo }
    val hiddenIds get() = deletions.keys.toSet()
    val deletionRequests get() = deletions.values.map { it.request }
    fun isCleared(id: String) = id in cleared

    /** Publish this candidate to the editor only after its journal write succeeds. */
    fun copyForUpdate() = MemoChanges().also {
        it.edits.putAll(edits)
        it.deletions.putAll(deletions)
        it.cleared.addAll(cleared)
    }

    fun edit(input: MemoItem, now: Instant, tick: Long) {
        if (input.id in deletions) return
        val items = input.checklistItems.filter { it.text.isNotBlank() }
        if (input.title.isBlank() && input.content.isBlank() && items.isEmpty()) {
            edits.remove(input.id)
            cleared.add(input.id)
            return
        }
        cleared.remove(input.id)
        val memo = input.copy(checklistItems = items, updatedAt = now.toString())
        edits[memo.id] = Pending(memo, tick + 500)
    }

    fun forget(id: String) {
        edits.remove(id)
        deletions.remove(id)
        cleared.remove(id)
    }

    /** The caller flushes the draft first. Repeating a request never extends it. */
    fun requestDelete(stored: MemoItem, tick: Long, nowMillis: Long = System.currentTimeMillis()) {
        if (stored.id in edits || stored.id in deletions) return
        cleared.remove(stored.id)
        deletions[stored.id] = PendingDeletion(Deletion(stored, nowMillis + 5_000), tick + 5_000)
    }

    fun finishEditing(id: String, stored: MemoItem?, tick: Long, nowMillis: Long) {
        if (!cleared.remove(id) || stored == null || stored.id != id) return
        requestDelete(stored, tick, nowMillis)
    }

    fun resumeDeletions(requests: List<Deletion>, memos: List<MemoItem>, nowMillis: Long, tick: Long) {
        val previous = deletions.toMap()
        deletions.clear()
        if (requests.isEmpty()) return
        val current = memos.associateBy { it.id }
        for (request in requests) {
            val id = request.memo.id
            if (id in edits || current[id] != request.memo) continue
            val remaining = (request.expiresAtMillis - nowMillis).coerceIn(0L, 5_000L)
            val deadline = minOf(tick + remaining, previous[id]?.deadline ?: Long.MAX_VALUE)
            deletions[id] = PendingDeletion(request, deadline)
        }
    }

    fun undo(id: String, tick: Long): Boolean {
        val pending = deletions[id] ?: return false
        if (tick >= pending.deadline) return false
        deletions.remove(id)
        return true
    }

    data class Batch(val saves: List<MemoItem>, val deletes: Map<String, MemoItem>) {
        val isEmpty get() = saves.isEmpty() && deletes.isEmpty()

        fun applyTo(state: PlanSnapshot): PlanSnapshot {
            val memos = state.memos.associateByTo(linkedMapOf()) { it.id }
            for (memo in saves) {
                val stored = memos[memo.id]
                if (stored == null) memos[memo.id] = memo
                else if (!Instant.parse(stored.updatedAt).isAfter(Instant.parse(memo.updatedAt))) {
                    memos[memo.id] = memo.copy(createdAt = stored.createdAt, isPinned = stored.isPinned)
                }
            }
            for ((id, expected) in deletes) if (memos[id] == expected) memos.remove(id)
            return state.copy(memos = memos.values.toList())
        }
    }

    fun due(tick: Long, flushEdits: Boolean = false) = Batch(
        edits.values.filter { flushEdits || it.deadline <= tick }.map { it.memo },
        deletions.filterValues { it.deadline <= tick }.mapValues { it.value.request.memo },
    )

    fun committed(batch: Batch) {
        for (memo in batch.saves) if (edits[memo.id]?.memo == memo) edits.remove(memo.id)
        for ((id, memo) in batch.deletes) if (deletions[id]?.request?.memo == memo) deletions.remove(id)
    }
}
