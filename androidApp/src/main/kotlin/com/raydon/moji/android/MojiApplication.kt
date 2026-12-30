package com.raydon.moji.android

import android.app.Application
import com.raydon.moji.android.data.AndroidSettings
import com.raydon.moji.android.data.MemoDraftJournal
import com.raydon.moji.android.data.MemoEditing
import com.raydon.moji.android.data.MojiDatabase
import com.raydon.moji.android.data.MojiRepository
import com.raydon.moji.android.platform.BackupScheduler
import com.raydon.moji.android.platform.NotificationChannels
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.async
import kotlinx.coroutines.Deferred

class MojiApplication : Application() {
    private val io = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    // Workers may be the first client of the process. They can use the same
    // synchronized lazy values without ever observing an unset lateinit property.
    val repository by lazy { MojiRepository(MojiDatabase.get(this)) }
    val settings by lazy { AndroidSettings(this) }
    internal val memoEditing by lazy {
        MemoEditing(repository, MemoDraftJournal(noBackupFilesDir.resolve("MemoDrafts")),
            CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)).also { it.recover() }
    }
    private lateinit var startup: Deferred<Unit>
    internal suspend fun awaitStartup() = startup.await()

    override fun onCreate() {
        super.onCreate()
        startup = io.async {
            // recover() enters the serial writer before its first suspension.
            // Later editing and backup operations queue behind it as before.
            memoEditing
            settings
            com.raydon.moji.android.ai.AISettingsStore.install(this@MojiApplication)
            NotificationChannels.create(this@MojiApplication)
        }
        io.launch {
            awaitStartup()
            BackupScheduler.schedule(this@MojiApplication)
            repository.ensureInitialized()
        }
    }
}
