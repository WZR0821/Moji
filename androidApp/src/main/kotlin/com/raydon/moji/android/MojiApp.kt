package com.raydon.moji.android

import androidx.activity.compose.BackHandler
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.geometry.Offset
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.runtime.produceState
import androidx.compose.runtime.mutableStateOf
import com.raydon.moji.android.data.MojiDates
import java.time.*
import java.time.temporal.TemporalAdjusters
import kotlinx.coroutines.delay
import androidx.compose.foundation.clickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.ime
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalView
import android.view.HapticFeedbackConstants
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle

@Composable
fun MojiApp(
    viewModel: MojiViewModel,
    onExportBackup: () -> Unit,
    onImportBackup: () -> Unit,
    onChooseBackupFolder: () -> Unit,
    onRestoreBackupFolder: () -> Unit,
    onRequestPermissions: () -> Unit,
) {
    val selected by viewModel.selectedTab.collectAsStateWithLifecycle()
    val preview by viewModel.pendingBackup.collectAsStateWithLifecycle()
    val backupBusy by viewModel.backupBusy.collectAsStateWithLifecycle()
    val backupNotice by viewModel.backupNotice.collectAsStateWithLifecycle()
    val storageError by viewModel.storageError.collectAsStateWithLifecycle()
    val revision = viewModel.settingsRevision.collectAsStateWithLifecycle().value
    val view = LocalView.current
    val message by viewModel.message.collectAsStateWithLifecycle()
    val snackbar = remember { SnackbarHostState() }
    LaunchedEffect(storageError) { storageError?.let { snackbar.showSnackbar(it) } }
    LaunchedEffect(message) {
        message?.takeUnless { it.startsWith("操作未完成：") }?.let {
            snackbar.showSnackbar(it)
            viewModel.clearMessage()
        }
    }
    if (message?.startsWith("操作未完成：") == true) AlertDialog(
        onDismissRequest = { viewModel.clearMessage() }, title = { Text("操作未完成") },
        text = { Text(message.orEmpty().removePrefix("操作未完成：")) },
        confirmButton = { TextButton(onClick = { viewModel.clearMessage() }) { Text("好") } },
    )
    val context = view.context
    val prefs = remember(context) { context.getSharedPreferences("moji.review", 0) }
    var seen by remember { mutableStateOf(prefs.getString("seen", "")) }
    var pulse by remember { mutableIntStateOf(0) }
    val primary = if (selected == 0 || selected == 1) 4 else selected
    val fullClock = androidx.compose.runtime.saveable.rememberSaveable(primary) { mutableStateOf(false) }
    val state by viewModel.snapshot.collectAsStateWithLifecycle()
    val up by viewModel.countUp.collectAsStateWithLifecycle()
    val texture = remember(revision) { viewModel.paperTextureEnabled }
    val reduced = !android.animation.ValueAnimator.areAnimatorsEnabled()
    val motion = if(reduced) "off" else viewModel.inkMotionLevel
    val keyboard = WindowInsets.ime.getBottom(LocalDensity.current)>0
    CompositionLocalProvider(LocalPaperTexture provides texture, LocalMojiMotion provides motion) {
    val timer by viewModel.pomodoro.collectAsStateWithLifecycle()
    val today by produceState(LocalDate.now()) {
        while (true) { value = LocalDate.now(); delay(1000) }
    }
    val dates = remember(state.countdowns,today) { MojiDates(state.countdowns, Instant.now()) }
    val monday = today.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY))
    val unread = remember(monday,state,seen) {
        val start = monday.atStartOfDay(ZoneId.systemDefault()).toInstant()
        seen != monday.toString() && (state.records.any { Instant.parse(it.startDate) < start } ||
            state.checkInItems.any { it.status == "completed" && it.kind == "planned" && it.isArchived != true && Instant.parse(it.completedAt ?: it.scheduledStart) < start } ||
            state.weeklyGoals.any { it.weekStart < monday.toString() } ||
            state.weeklyReflections.any { it.weekStart < monday.toString() })
    }
    val label by produceState("时间",timer,up) {
        do {
            val seconds = up?.seconds(Instant.now())?.toInt() ?: if (timer.pendingNextPhase == null &&
                (timer.running || timer.remainingSeconds < timer.phaseDurationSeconds)) viewModel.remainingSeconds(timer) else null
            value = MojiDates.timerLabel(seconds, !(up?.running ?: timer.running))
            if (up?.running != true && !timer.running) break
            delay(1000)
        } while (true)
    }
    val landing by viewModel.landing.collectAsStateWithLifecycle()
    LaunchedEffect(landing) {if(landing){delay(145);viewModel.landing.value=false}}
    val tabs = listOf(Triple("写", "字", 4), Triple(dates.label, "日", 2), Triple(label, "时", 3))
    androidx.compose.runtime.SideEffect { view.keepScreenOn = viewModel.keepScreenAwake && (timer.running || up?.running == true) }
    androidx.compose.runtime.DisposableEffect(view) { onDispose { view.keepScreenOn = false } }
    MojiPaperRoot {
    val page = rememberPaperBackdrop()
    Scaffold(
        // Share the side insets with the tabs. In landscape the three system
        // buttons can sit over Sunday's column on either edge of the screen.
        modifier = Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal)),
        containerColor = androidx.compose.ui.graphics.Color.Transparent,
        snackbarHost = { SnackbarHost(snackbar) },
        bottomBar = {
            if(!keyboard && !(primary == 3 && fullClock.value)) Box(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 24.dp,vertical = 6.dp), contentAlignment = Alignment.Center) {
                // 276 × 64 at the standard phone text size, like the three native tabs.
                val width = if (LocalDensity.current.fontScale > 1.3f) 340.dp else 276.dp
                MojiPaperControl(Modifier.widthIn(max = width).fillMaxWidth(), page, 36.dp) {
                Row(Modifier.fillMaxWidth().padding(5.dp)) {
                    tabs.forEach { (caption, glyph, index) ->
                        val active = primary == index
                        val spoken = when(index) {
                            2 -> dates.spoken
                            3 -> (if (caption == "时间") "时间" else "时间，$caption") + if (unread) "，上周回顾未读" else ""
                            else -> caption
                        }
                        Column(Modifier.weight(1f).heightIn(min = 54.dp).clip(RoundedCornerShape(30.dp))
                            .background(MaterialTheme.colorScheme.onSurface.copy(alpha = if (active) .09f else 0f))
                            .semantics { this.selected = active; contentDescription = spoken }
                            .clickable(role = Role.Tab) {
                                if (viewModel.hapticsEnabled) view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
                                if (active) pulse++
                                viewModel.selectedTab.value = index
                            }, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                            val ink = MaterialTheme.colorScheme.onSurface.copy(alpha = if (active) 1f else .73f)
                            Box {
                                Box(Modifier.size(28.dp),contentAlignment=Alignment.Center) {
                                    InkAsset(when(glyph){"字"->"InkTabZi";"日"->"InkTabRi";else->"InkTabShi"},
                                        Modifier.size(if(index==2 && landing)28.dp else 26.dp),ink)
                                }
                                if (index == 3 && unread) Box(Modifier.align(Alignment.TopEnd).offset(x = 4.dp).size(7.dp).background(mojiRed()))
                            }
                            Text(caption,fontSize = 11.sp,lineHeight = 15.sp,fontWeight = FontWeight.Medium,
                                style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),color = ink)
                        }
                    }
                }
                }
            }
        },
    ) { padding ->
        // Keep all three scrolling pages behind the floating bar, including
        // the opaque accessibility fallback. Reserve the inset at list end.
        val bottom = padding.calculateBottomPadding()
        val inset = PaddingValues(top = padding.calculateTopPadding())
        Box(Modifier.fillMaxSize().padding(inset).clipToBounds()) {
            CompositionLocalProvider(MojiBarInset provides bottom) {
            // The calendar and its subpages use different paper colours.
            val pageArea = Modifier.fillMaxSize().recordPaper(page)
            Box(if (primary == 2) pageArea else pageArea.navigationButtonPaper()) {
            when (selected) {
                2 -> MojiDaysScreen(viewModel,today,pulse)
                3 -> MojiTimeScreen(viewModel,today,pulse,unread,fullClock,
                    onRead = { seen = monday.toString(); prefs.edit().putString("seen",seen).apply() },
                    settings = { close -> SettingsDialog(viewModel,onExportBackup,onImportBackup,onChooseBackupFolder,onRestoreBackupFolder,onRequestPermissions,close) })
                else -> MojiWriteScreen(viewModel,today,pulse)
            }
            }
            }
            if (backupBusy) LinearProgressIndicator(Modifier.fillMaxWidth().align(Alignment.TopCenter))
            // iOS sits the toast 58pt above the safe-area bottom, which is 9pt above its tab bar.
            DraftUndoToast(viewModel, bottomPadding = bottom + 9.dp, source = page)
            // The AI introduction, opened from any entry point while no model is set up.
            AIIntroHost()
        }
    }
    }
    }
    preview?.let { backup ->
        AlertDialog(
            containerColor = MaterialTheme.colorScheme.background,
            onDismissRequest = viewModel::cancelRestore,
            title = { Text("恢复这份备份？") },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    val data = backup.snapshot
                    Text("计划 ${data.checkInItems.size} 项 · 记录 ${data.records.size} 条\n时刻 ${data.countdowns.size} 项 · 备忘 ${data.memos.size} 条")
                    Text("这会替换当前数据和备份中的设置。恢复前会先在本机保存一份副本。", modifier = Modifier.padding(top = 16.dp))
                    if (data.checkInItems.isEmpty() && data.records.isEmpty() && data.countdowns.isEmpty() && data.memos.isEmpty()) {
                        Text("这是一份空备份，恢复后当前内容会被清空。", color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(top = 12.dp))
                    }
                    if (backupBusy) LinearProgressIndicator(Modifier.fillMaxWidth().padding(top = 16.dp))
                }
            },
            confirmButton = { TextButton(onClick = viewModel::confirmRestore, enabled = !backupBusy) { Text(if (backupBusy) "正在恢复…" else "替换并恢复") } },
            dismissButton = { TextButton(onClick = viewModel::cancelRestore, enabled = !backupBusy) { Text("取消") } },
        )
    }

    backupNotice?.let { notice ->
        AlertDialog(
            containerColor = MaterialTheme.colorScheme.background,
            onDismissRequest = { viewModel.backupNotice.value = null },
            title = { Text("数据备份") },
            text = { Text(notice) },
            confirmButton = { TextButton(onClick = { viewModel.backupNotice.value = null }) { Text("好") } },
        )
    }

}


@Composable
internal fun mojiRed() = if (MaterialTheme.colorScheme.background.luminance() < .5f)
    androidx.compose.ui.graphics.Color(0xffdd8474) else androidx.compose.ui.graphics.Color(0xff97362d)

internal val MojiBarInset = compositionLocalOf { 0.dp }

// Leave the floating tab bar translucent. Only the system buttons get solid
// paper. Gesture navigation has no tappable inset, including on tall screens.
@Composable
internal fun Modifier.navigationButtonPaper(paper: Color = MaterialTheme.colorScheme.background): Modifier {
    val taps = WindowInsets.tappableElement
    val navigation = WindowInsets.navigationBars
    return drawWithCache {
        val buttons = navigation.getBottom(this).toFloat().coerceAtMost(size.height)
        if (taps.getBottom(this) == 0 || buttons <= 0f) {
            onDrawWithContent { drawContent() }
        } else {
            val edge = size.height - buttons
            val fade = minOf(6.dp.toPx(), edge)
            val wash = Brush.verticalGradient(
                listOf(paper.copy(alpha = 0f), paper), startY = edge - fade, endY = edge
            )
            onDrawWithContent {
                drawContent()
                if (fade > 0f) drawRect(wash, Offset(0f, edge - fade), Size(size.width, fade))
                drawRect(paper, Offset(0f, edge), Size(size.width, buttons))
            }
        }
    }
}

internal val LocalMojiMotion = compositionLocalOf { "full" }
