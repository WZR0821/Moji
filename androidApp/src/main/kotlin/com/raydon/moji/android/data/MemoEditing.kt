package com.raydon.moji.android.data

import android.os.SystemClock
import com.raydon.moji.core.MemoItem
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/** One application-scoped writer. Neither a tab change nor Activity recreation
 * cancels an in-flight Room transaction. The timer only wakes this writer. */
internal class MemoEditing(
    private val repository: MojiRepository,
    private val journal: MemoDraftJournal,
    private val scope: CoroutineScope,
    private val wallMillis: () -> Long = { System.currentTimeMillis() },
    private val tick: () -> Long = { SystemClock.elapsedRealtime() },
) {
    private val serial = Mutex()
    private var changes = MemoChanges()
    private var wakeup: Job? = null
    private val pending = MutableStateFlow<Set<String>>(emptySet())
    private val commits = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
    private val failure = MutableStateFlow<String?>(null)
    val hiddenIds: StateFlow<Set<String>> = pending
    val onCommit: SharedFlow<Unit> = commits
    val writeError: StateFlow<String?> = failure

    fun recover() = submit {
        val drafts = withContext(Dispatchers.IO) { journal.recover() }
        for (draft in drafts) changes.edit(draft, Instant.parse(draft.updatedAt), tick())
        val requests = withContext(Dispatchers.IO) { journal.recoverDeletions() }
        if (requests.isNotEmpty()) {
            val stored = repository.freshSnapshot().memos
            changes.resumeDeletions(requests, stored, wallMillis(), tick())
            if (changes.deletionRequests != requests) saveDeletions(changes)
        }
        commit(flushEdits = true)
    }

    /** Android delay can sleep through an entire undo window while suspended. */
    fun onForeground() = submit {
        val requests = changes.deletionRequests
        if (requests.isNotEmpty()) {
            val stored = repository.freshSnapshot().memos
            updateDeletions { resumeDeletions(requests, stored, wallMillis(), tick()) }
            commit(flushEdits = false)
        }
    }

    fun edit(input: MemoItem, now: Instant = Instant.now()): Job {
        val at = tick()
        return submit {
            changes.edit(input, now, at)
            checkpoint()
        }
    }

    /** A background flush never treats a temporarily empty editor as closed. */
    fun flush() = submit { commit(flushEdits = true) }

    fun finishEditing(id: String) = submit {
        commit(flushEdits = true)
        if (!changes.isCleared(id)) return@submit
        val stored = repository.freshSnapshot().memos.firstOrNull { it.id == id }
        checkpoint(required = true)
        updateDeletions { finishEditing(id, stored, tick(), wallMillis()) }
    }

    fun requestDelete(id: String) = submit {
        commit(flushEdits = true)
        val stored = repository.freshSnapshot().memos.firstOrNull { it.id == id } ?: return@submit
        checkpoint(required = true)
        updateDeletions { requestDelete(stored, tick(), wallMillis()) }
    }

    fun undo(id: String): Job {
        val at = tick()
        return submit { updateDeletions { undo(id, at) } }
    }

    private suspend fun saveDeletions(next: MemoChanges) = withContext(Dispatchers.IO) {
        journal.saveDeletions(next.deletionRequests)
    }

    // Do not publish a new hidden/visible state until the change survives a restart.
    private suspend fun updateDeletions(update: MemoChanges.() -> Unit) {
        val next = changes.copyForUpdate().apply(update)
        if (next.deletionRequests != changes.deletionRequests) saveDeletions(next)
        changes = next
    }

    /** Old explicit save/delete wins over any scheduled edit for this id. */
    suspend fun explicitChange(id: String, write: suspend () -> Unit) = serial.withLock {
        write()
        if (id in changes.hiddenIds || changes.isCleared(id) || changes.drafts.any { it.id == id }) {
            updateDeletions { forget(id) }
            checkpoint()
            reschedule()
        }
    }

    suspend fun flushBeforeRead() = serial.withLock {
        commit(flushEdits = true)
        reschedule()
    }

    suspend fun restoreBackup(restore: suspend () -> Unit) = serial.withLock {
        commit(flushEdits = true)
        // Invalidate before replacement, even if the backup has the exact
        // same ids, text and timestamps. A process kill after replace is safe.
        withContext(Dispatchers.IO) {
            journal.publish(emptyList())
            journal.saveDeletions(emptyList())
        }
        changes = MemoChanges()
        reschedule()
        restore()
    }

    // Called under serial. The repository reads the latest row under its own mutex.
    private suspend fun commit(flushEdits: Boolean) {
        val batch = changes.due(tick(), flushEdits)
        if (batch.isEmpty) return
        var applied = false
        repository.mutate {
            applied = true
            batch.applyTo(it)
        }
        check(applied) { "不支持此数据版本，请更新 App" }
        changes.committed(batch)
        failure.value = null
        if (batch.deletes.isNotEmpty()) {
            // The Room write is already durable. A stale file is safe to replay:
            // missing or changed memos are never reinserted or removed.
            try {
                saveDeletions(changes)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                failure.value = "待删除记录暂时无法清理"
            }
        }
        checkpoint()
        commits.tryEmit(Unit)
    }

    private suspend fun checkpoint(required: Boolean = false) {
        try {
            withContext(Dispatchers.IO) { journal.publish(changes.drafts) }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            // Keep the in-memory edit scheduled even if the recovery file is unavailable.
            failure.value = "备忘草稿暂时无法写入"
            if (required) throw error
        }
    }

    private fun submit(action: suspend () -> Unit): Job = scope.launch(start = CoroutineStart.UNDISPATCHED) {
        serial.withLock {
            try {
                action()
                reschedule()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                val due = changes.due(tick())
                if (due.isEmpty && changes.hiddenIds.isNotEmpty()) {
                    // A second failed request must not cancel another memo's timer.
                    reschedule()
                } else {
                    // No retry loop on a failed snapshot write. Keep the original visible.
                    wakeup?.cancel()
                    pending.value = changes.hiddenIds - due.deletes.keys
                }
                failure.value = error.message ?: "备忘未能保存，请检查可用空间和数据版本"
            }
        }
    }

    private fun reschedule() {
        pending.value = changes.hiddenIds
        wakeup?.cancel()
        val deadline = changes.nextDeadline ?: return
        wakeup = scope.launch {
            delay((deadline - tick()).coerceAtLeast(0L))
            // Independent job: cancelling a wakeup never cancels an ongoing commit.
            submit { commit(flushEdits = false) }
        }
    }
}
