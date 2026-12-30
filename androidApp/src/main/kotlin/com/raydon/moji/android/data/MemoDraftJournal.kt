package com.raydon.moji.android.data

import com.raydon.moji.core.MemoItem
import com.raydon.moji.core.MojiJson
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.MappedByteBuffer
import java.nio.channels.FileChannel
import java.nio.file.Files
import java.nio.file.NoSuchFileException
import java.nio.file.StandardCopyOption
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.PairSerializer
import kotlinx.serialization.builtins.serializer

/**
 * Short-lived process-death protection, outside Room and portable backups.
 * Alternate two mapped slots. Typing only copies dirty drafts to shared pages;
 * publishing the generation last leaves a complete copy even if a copy stops.
 */
internal class MemoDraftJournal(private val directory: File) {
    private val slots = List(2) { Slot(File(directory, "draft-$it")) }
    private val deletionsFile = File(directory, "pending-deletions.json")
    private val deletionSerializer = ListSerializer(PairSerializer(MemoItem.serializer(), Long.serializer()))
    private var generation = 0L
    private var loaded = false
    private val serializer = ListSerializer(MemoItem.serializer())

    // Separate from the rotating draft slots: falling back to an older draft
    // must never bring back a cancelled or invalidated deletion.
    fun recoverDeletions(): List<MemoChanges.Deletion> {
        val bytes = try {
            Files.readAllBytes(deletionsFile.toPath())
        } catch (_: NoSuchFileException) {
            return emptyList()
        }
        return MojiJson.codec.decodeFromString(deletionSerializer, bytes.decodeToString())
            .map { (memo, expires) -> MemoChanges.Deletion(memo, expires) }
    }

    fun saveDeletions(requests: List<MemoChanges.Deletion>) {
        val path = deletionsFile.toPath()
        if (requests.isEmpty()) {
            Files.deleteIfExists(path)
            return
        }
        val bytes = MojiJson.codec.encodeToString(deletionSerializer, requests.map { it.memo to it.expiresAtMillis })
            .encodeToByteArray()
        val temp = path.resolveSibling("pending-deletions.tmp")
        Files.createDirectories(directory.toPath())
        try {
            FileOutputStream(temp.toFile()).use {
                it.write(bytes)
                it.fd.sync()
            }
            Files.move(temp, path, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        } catch (error: Exception) {
            // A successful rename is the last operation that can fail.
            temp.toFile().delete()
            throw error
        }
    }

    fun recover(): List<MemoItem> {
        var result = emptyList<MemoItem>()
        for (slot in slots) {
            val (version, bytes) = slot.read() ?: continue
            if (version <= generation || version == Long.MAX_VALUE) continue
            val memos = runCatching {
                MojiJson.codec.decodeFromString(serializer, bytes.decodeToString())
            }.getOrNull() ?: continue
            generation = version
            result = memos
        }
        loaded = true
        return result
    }

    fun publish(drafts: List<MemoItem>) {
        check(loaded)
        if (drafts.isEmpty()) {
            if (generation == 0L) return
            slots[((generation + 1) % 2).toInt()].clear()
            slots[(generation % 2).toInt()].clear()
            generation = 0L
            return
        }
        val next = generation + 1
        val data = MojiJson.codec.encodeToString(serializer, drafts).encodeToByteArray()
        slots[(next % 2).toInt()].write(data, next)
        generation = next
    }

    private class Slot(val file: File) {
        private var mapping: MappedByteBuffer? = null

        fun read(): Pair<Long, ByteArray>? {
            if (!file.exists()) return null
            return RandomAccessFile(file, "r").use {
                if (it.length() < HEADER) return null
                val version = it.readLong()
                val size = it.readLong()
                if (version <= 0 || size <= 0 || size > it.length() - HEADER || size > Int.MAX_VALUE) return null
                val data = ByteArray(size.toInt())
                it.readFully(data)
                version to data
            }
        }

        fun write(data: ByteArray, version: Long) {
            val needed = Math.addExact(data.size, HEADER)
            val buffer = mapping?.takeIf { it.capacity() >= needed } ?: allocate(needed)
            buffer.putLong(0, 0L)
            buffer.position(HEADER)
            buffer.put(data)
            buffer.putLong(8, data.size.toLong())
            buffer.putLong(0, version)
        }

        private fun allocate(needed: Int): MappedByteBuffer {
            file.parentFile?.mkdirs()
            val length = maxOf(65_536, Math.multiplyExact(needed, 2))
            // Grow only the inactive slot. Keep the previous mapping until this one is ready.
            return RandomAccessFile(file, "rw").use {
                it.write(ByteArray(length))
                it.channel.map(FileChannel.MapMode.READ_WRITE, 0, length.toLong())
            }.also { mapping = it }
        }

        fun clear() {
            val buffer = mapping
            if (buffer != null) {
                buffer.position(0)
                val zeros = ByteArray(4096)
                while (buffer.hasRemaining()) buffer.put(zeros, 0, minOf(zeros.size, buffer.remaining()))
            } else if (file.exists()) {
                check(file.delete())
            }
        }

        private companion object { const val HEADER = 16 }
    }
}
