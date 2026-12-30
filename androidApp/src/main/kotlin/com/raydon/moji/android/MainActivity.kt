package com.raydon.moji.android

import android.Manifest
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.getValue
import androidx.compose.runtime.SideEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import com.raydon.moji.ui.MojiTheme

class MainActivity : ComponentActivity() {
    private val viewModel: MojiViewModel by viewModels()
    private var attached = false

    private fun afterStartup(block: () -> Unit) {
        lifecycleScope.launch {
            (application as MojiApplication).awaitStartup()
            block()
        }
    }

    private val exportBackup = registerForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
        uri ?: return@registerForActivityResult
        afterStartup { viewModel.exportBackup(uri) }
    }
    private val importBackup = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) afterStartup { viewModel.prepareRestore(uri) }
    }
    private val backupFolder = registerForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri != null) afterStartup { viewModel.setBackupTree(uri) }
    }
    private val restoreFolder = registerForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri != null) afterStartup { viewModel.prepareRestoreFolder(uri) }
    }
    private val permissions = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { grants ->
        afterStartup { viewModel.message.value = if (grants.values.any { it }) "权限已更新" else "未授予权限，本地功能仍可使用" }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        lifecycleScope.launch {
            (application as MojiApplication).awaitStartup()
            if (BuildConfig.DEBUG) configureFixture()
            // onNewIntent may have replaced the launch intent while suspended.
            handleNavigationIntent(intent)
            attached = true
            showMoji()
            if (lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) foreground()
        }
    }

    private suspend fun configureFixture() {
        if (!com.raydon.moji.android.BuildConfig.DEBUG) return
        com.raydon.moji.android.ai.AIQAFixture.activate(
            intent.getStringExtra("moji_qa_ai"), intent.getStringExtra("moji_qa_ai_delay")?.toDoubleOrNull(), intent.getStringExtra("moji_qa_ai_page"),
            intent.getStringExtra("moji_qa_route"))
        val route = intent.getStringExtra("moji_qa_route")
        if (!route.isNullOrBlank()) withContext(Dispatchers.IO) { clearShareInboxForQa(route) }
    }

    private fun showMoji() {
        if (BuildConfig.DEBUG && intent.getBooleanExtra("moji_qa_seed", false)) viewModel.seedVisualQa(intent.getStringExtra("moji_qa_route").orEmpty())
        // Debug builds open on 计划; the today, today-todo, today-finished, today-typed and today-running
        // routes open on 今天 (iOS MOJI_QA_TAB=today, MOJI_QA_TODAY=todo|finished|typed|running), with or without seeding.
        if (BuildConfig.DEBUG) intent.getStringExtra("moji_qa_route")?.takeIf { it == "today" || it.startsWith("today-") }?.let { route ->
            viewModel.openToday()
            if (!intent.getBooleanExtra("moji_qa_seed", false)) viewModel.visualQaRoute.value = route
        }
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.auto(0xFFF7F4ED.toInt(), 0xFF11100E.toInt()),
            navigationBarStyle = SystemBarStyle.auto(0xFFF7F4ED.toInt(), 0xFF11100E.toInt()),
        )
        setContent {
            val systemDark = isSystemInDarkTheme()
            val appearance by viewModel.appearanceMode.collectAsStateWithLifecycle()
            val dark = when (appearance) {
                "dark" -> true
                "light" -> false
                else -> systemDark
            }
            SideEffect {
                val lightSurface = 0xFFF7F4ED.toInt()
                val darkSurface = 0xFF11100E.toInt()
                enableEdgeToEdge(
                    statusBarStyle = if (dark) SystemBarStyle.dark(darkSurface) else SystemBarStyle.light(lightSurface, lightSurface),
                    navigationBarStyle = if (dark) SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
                        else SystemBarStyle.light(android.graphics.Color.TRANSPARENT, darkSurface),
                )
                if (android.os.Build.VERSION.SDK_INT >= 29) window.isNavigationBarContrastEnforced = false
            }
            MojiTheme(dark) {
                // iOS draws body text in the system label colour (pure black / white);
                // icons, tints and ink artwork keep the graphite palette.
                Surface(color = MaterialTheme.colorScheme.background, contentColor = if (dark) androidx.compose.ui.graphics.Color.White else androidx.compose.ui.graphics.Color.Black) {
                    MojiApp(
                        viewModel = viewModel,
                        onExportBackup = { exportBackup.launch("Moji-${java.time.LocalDate.now()}.mojibackup") },
                        onImportBackup = { importBackup.launch(arrayOf("application/json", "text/plain", "*/*")) },
                        onChooseBackupFolder = { backupFolder.launch(null) },
                        onRestoreBackupFolder = { restoreFolder.launch(null) },
                        onRequestPermissions = {
                            permissions.launch(
                                buildList {
                                    if (android.os.Build.VERSION.SDK_INT >= 33) add(Manifest.permission.POST_NOTIFICATIONS)
                                    add(Manifest.permission.READ_CALENDAR)
                                    add(Manifest.permission.WRITE_CALENDAR)
                                }.toTypedArray()
                            )
                        },
                    )
                }
            }
        }
    }

    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (attached) handleNavigationIntent(intent)
    }

    override fun onStart() {
        super.onStart()
        if (attached) foreground()
    }

    private fun foreground() {
        viewModel.resumeMemoDeletions()
        weeklyLetterCheck()
    }

    override fun onStop() {
        if (attached) {
            viewModel.flushMemoEdits()
            weeklyLetterCheck()
        }
        super.onStop()
    }

    /**
     * 本周来信 on coming back and on going to the background: Sunday afternoon the
     * letter is written ahead so the 20:00 notification can carry its title, and
     * the notification follows the switches and the permission.
     */
    private fun weeklyLetterCheck() {
        com.raydon.moji.android.ai.AIWeeklyLetterState.shared.prepareIfNeeded(viewModel.snapshot.value, com.raydon.moji.android.ai.AIClock.now())
        com.raydon.moji.android.platform.AIWeeklyLetterNotifier.reschedule(this)
    }

    /**
     * The share inbox outlives a launch, so what ai-share-off left behind would be picked
     * up by the next scenario's plan page. Every debug scenario other than the two share
     * ones starts with it empty (the fixture's scratch folder and files/share_inbox).
     */
    private fun clearShareInboxForQa(route: String?) {
        if (!com.raydon.moji.android.BuildConfig.DEBUG) return
        if (route.isNullOrBlank() || route == "ai-share" || route == "ai-share-off") return
        com.raydon.moji.android.ai.ShareInbox.of(this).clear()
        com.raydon.moji.android.ai.ShareInbox(java.io.File(filesDir, com.raydon.moji.android.ai.ShareInbox.folderName)).clear()
    }

    private fun handleNavigationIntent(intent: android.content.Intent) {
        when (intent.data?.host) {
            "pomodoro", "focus" -> viewModel.openFocus()
            "plan" -> intent.data?.getQueryParameter("id")?.let(viewModel::openPlanEditor) ?: viewModel.openPlans()
            "memos", "notes","memo" -> {
                val id=intent.data?.getQueryParameter("id")
                if(id==null) viewModel.openMemos() else {
                    viewModel.openToday();viewModel.writeTarget.value=WriteTarget("memo",id)
                }
            }
            "countdowns", "days" -> {
                val id = intent.data?.getQueryParameter("id")
                viewModel.requestedPlan.value=null
                viewModel.requestedEvent.value = id
                viewModel.requestedDay.value = null
                viewModel.openMoments()
            }
            "plans","checklist" -> viewModel.openPlans()
            "today" -> viewModel.openToday()
            // 说一句添加: the quick-settings tile, the launcher shortcut and the link itself.
            "say" -> viewModel.startSaying()
            // 分享: ShareReceiverActivity has put something into the inbox.
            "share" -> viewModel.checkShareInbox()
            // The 本周来信 notification.
            "review", "records", "profile" -> {
                val week=intent.data?.getQueryParameter("week")
                val id=intent.data?.getQueryParameter("id")
                val date=runCatching { java.time.LocalDate.parse(week) }.getOrNull()
                viewModel.reviewWeek.value=date!=null
                viewModel.reviewTarget.value=date ?: viewModel.snapshot.value.records.find{it.id==id}?.let{
                    java.time.Instant.parse(it.startDate).atZone(java.time.ZoneId.systemDefault()).toLocalDate()
                }
                viewModel.openReview()
            }
        }
    }
}
