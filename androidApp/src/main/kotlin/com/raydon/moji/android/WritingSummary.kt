package com.raydon.moji.android

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.foundation.Canvas
import androidx.compose.ui.graphics.luminance
import androidx.compose.material3.LocalContentColor
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import kotlinx.coroutines.launch
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.raydon.moji.core.CheckInItem
import com.raydon.moji.core.ChecklistPolicy
import com.raydon.moji.ui.InkCard
import java.time.*
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale

@Composable
internal fun WritingSummary(viewModel:MojiViewModel) {
    val snapshot by viewModel.snapshot.collectAsStateWithLifecycle()
    val tick by viewModel.tickMillis.collectAsStateWithLifecycle()
    val aiReady = rememberAIReady()
    var breakdown by remember { mutableStateOf<Pair<CheckInItem, Boolean>?>(null) }
    val aiSettings by com.raydon.moji.android.ai.AISettingsStore.shared.settings.collectAsStateWithLifecycle()
    val proactive = com.raydon.moji.android.ai.AIProactiveStore.shared
    val briefCache by proactive.brief.collectAsStateWithLifecycle()
    val briefDismissedDay by proactive.dismissedDay.collectAsStateWithLifecycle()
    val todayOrder by proactive.todayOrder.collectAsStateWithLifecycle()
    val briefLoading by proactive.loading.collectAsStateWithLifecycle()
    // 晚间收尾: the evening's arrangement and the evenings it was closed or carried out; 今天的整理 for its count.
    val wrap = com.raydon.moji.android.ai.AIEveningWrapState.shared
    val wrapSaved by wrap.saved.collectAsStateWithLifecycle()
    val wrapLoading by wrap.loading.collectAsStateWithLifecycle()
    val wrapDismissedDay by wrap.dismissedDay.collectAsStateWithLifecycle()
    val wrapAppliedDay by wrap.appliedDay.collectAsStateWithLifecycle()
    val writeEntries by com.raydon.moji.android.ai.AIWriteLog.shared.entries.collectAsStateWithLifecycle()
    // 逐条改: what was picked in the menus, until 照此处理. Never saved.
    val wrapEdits = remember { mutableStateMapOf<String, com.raydon.moji.android.ai.WrapAction>() }
    var isEditingWrap by remember { mutableStateOf(false) }
    var showsWrites by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val qaRoute by viewModel.visualQaRoute.collectAsStateWithLifecycle()
    val now = Instant.ofEpochMilli(tick)
    val zone = ZoneId.systemDefault()
    val today = now.atZone(zone).toLocalDate()
    val nowZoned = now.atZone(zone)
    val todayKey = com.raydon.moji.android.ai.AIDailyBrief.dayKey(today)
    // Today's open plans in time order: what 今日提要 reads, and the order 恢复原顺序 goes back to.
    val schedulePending = snapshot.checkInItems.filter {
        it.kind == "planned" && it.isArchived != true && it.status in listOf("planned", "inProgress") &&
            ChecklistPolicy.isVisible(it.scheduledStart, it.status, now.toString(), viewModel.carriesOver, zone.id)
    }.sortedWith(compareBy<CheckInItem> { it.scheduledStart }.thenBy { it.createdAt })
    // After 按建议排序 the list keeps that order for the day; plans not in it follow in their own order.
    // Only while the brief itself can show (B6): no card, no order taken from it.
    val suggestedOrder = todayOrder?.takeIf { it.day == todayKey && aiSettings.dailyBrief && aiReady }?.ids
    val pending = if (suggestedOrder != null) com.raydon.moji.android.ai.AIDailyBrief.sorted(schedulePending, suggestedOrder) else schedulePending
    // 晚间收尾 takes the place of 今日提要 from 21:00 on (a photographed run stands the clock at 21:30).
    val wrapNow = com.raydon.moji.android.ai.AIClock.now()
    val wrapDay = wrapNow.toLocalDate()
    val wrapDayKey = com.raydon.moji.android.ai.AIDailyBrief.dayKey(wrapDay)
    val wrapFacts = com.raydon.moji.android.ai.AIEveningWrap.facts(snapshot.checkInItems, snapshot.records, today, zone)
    // 收尾 and 提要 appear only once a model is set up (B6); the entry points still show without one.
    val showsWrap = aiSettings.eveningWrap && aiReady && com.raydon.moji.android.ai.AIEveningWrap.isEvening(wrapNow) &&
        wrapDismissedDay != wrapDayKey && com.raydon.moji.android.ai.AIEveningWrap.shouldShow(wrapFacts, pending.size)
    val showsBrief = !showsWrap && aiSettings.dailyBrief && aiReady && briefDismissedDay != todayKey &&
        com.raydon.moji.android.ai.AIDailyBrief.shouldShow(schedulePending, snapshot.countdowns, nowZoned)

    var open by remember(today,showsWrap) { mutableStateOf(false) }
    if (!showsWrap && !showsBrief) return
    TextButton(onClick={ open = !open }) {
        Text((if (showsWrap) "晚间收尾" else "今日提要") + if(open) "  ⌃" else "  ⌄",
            fontSize=14.sp,color=MaterialTheme.colorScheme.onSurface.copy(alpha=.75f))
    }
    if (!open) return
    val lifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    val lifecycleState by lifecycle.currentStateFlow.collectAsState()
    val resumed = lifecycleState.isAtLeast(androidx.lifecycle.Lifecycle.State.RESUMED)
    val briefPlans by rememberUpdatedState(schedulePending)
    val briefEvents by rememberUpdatedState(snapshot.countdowns)
    LaunchedEffect(resumed, showsBrief) {
        if (resumed && showsBrief) proactive.refreshIfNeeded(briefPlans, briefEvents, ZonedDateTime.now())
    }
    val completed = snapshot.checkInItems.filter {
        it.kind == "planned" && it.isArchived != true && it.status in listOf("completed", "skipped") &&
            Instant.parse(it.completedAt ?: it.scheduledStart).atZone(zone).toLocalDate() == today
    }.sortedByDescending { it.completedAt ?: it.createdAt }
    // Asked for once an evening while 收尾 is on screen; the store keeps the rest of the rules.
    // A photographed run waits for its sample data, which lands just after the first frame.
    val waitsForQaSeed = BuildConfig.DEBUG && com.raydon.moji.android.ai.AIQAFixture.scenario.isNotEmpty() && qaRoute.isEmpty()
    val wrapDone by rememberUpdatedState(completed.filter { it.status == "completed" })
    LaunchedEffect(resumed, showsWrap, waitsForQaSeed) {
        if (resumed && showsWrap && !waitsForQaSeed) wrap.refreshIfNeeded(wrapDone, briefPlans, briefEvents, com.raydon.moji.android.ai.AIClock.now())
    }
    fun applyWrap(plans: List<CheckInItem>, saved: Map<String, com.raydon.moji.android.ai.AIEveningWrapState.Entry>) {
        val day = com.raydon.moji.android.ai.AIClock.now().toLocalDate()
        val chosen = plans.mapIndexed { index, item ->
            val action = if (index >= com.raydon.moji.android.ai.AIEveningWrap.maximumRows) com.raydon.moji.android.ai.WrapAction.Tomorrow
                else wrapEdits[item.id] ?: saved[item.id]?.action ?: com.raydon.moji.android.ai.WrapAction.Tomorrow
            item to action
        }
        val outcome = com.raydon.moji.android.ai.AIEveningWrap.apply(chosen, day, zone)
        if (outcome.changed.isNotEmpty()) viewModel.commitDrafts(changed = outcome.changed, notice = "已照此安排，可撤销", summary = outcome.summary)
        wrap.markApplied(day)
        isEditingWrap = false
        wrapEdits.clear()
        outcome.firstSplit?.let { id ->
            scope.launch {
                kotlinx.coroutines.delay(450)
                viewModel.snapshot.value.checkInItems.firstOrNull { it.id == id }?.let { item -> aiEntry { breakdown = item to true } }
            }
        }
    }
            if (showsWrap) {
                val applied = wrapAppliedDay == wrapDayKey
                // Only a model's answer for this evening counts, and only while one is set up.
                val saved = if (aiReady && wrapSaved?.day == wrapDayKey) wrap.arrangement(wrapDay) else emptyMap()
                val arranged = !applied && pending.any { it.id in saved }
                val rows = if (!arranged) emptyList() else pending.take(com.raydon.moji.android.ai.AIEveningWrap.maximumRows).map { item ->
                    val model = saved[item.id]?.action ?: com.raydon.moji.android.ai.WrapAction.Tomorrow
                    val action = wrapEdits[item.id] ?: model
                    EveningWrapRow(item.id, item.title, action, if (action == model) saved[item.id]?.note else null)
                }
                EveningWrapCard(
                    factsLine = com.raydon.moji.android.ai.AIEveningWrap.factsLine(wrapFacts),
                    secondLine = com.raydon.moji.android.ai.AIEveningWrap.secondLine(applied, pending.size, arranged),
                    isReady = aiReady,
                    modifier = Modifier,
                    rows = rows,
                    hiddenCount = if (arranged) maxOf(0, pending.size - com.raydon.moji.android.ai.AIEveningWrap.maximumRows) else 0,
                    isLoading = wrapLoading && !applied,
                    isEditing = isEditingWrap,
                    writesCount = com.raydon.moji.android.ai.AIWriteLog.activeCount(writeEntries, wrapDay, zone),
                    choose = { id, action -> wrapEdits[id] = action },
                    apply = { applyWrap(pending, saved) },
                    toggleEditing = { isEditingWrap = !isEditingWrap },
                    openIntro = { AIIntro.open() },
                    openWrites = { showsWrites = true },
                    dismiss = { wrap.dismiss(wrapDay) },
                )
            } else if (showsBrief) {
                val cache = briefCache?.takeIf { it.day == todayKey }
                // The longest carried plan, for 拆小顺延那件; only while it is still to do.
                val longest = com.raydon.moji.android.ai.AIDailyBrief.carried(schedulePending, nowZoned).firstOrNull()
                DailyBriefCard(
                    factsLine = com.raydon.moji.android.ai.AIDailyBrief.firstLine(schedulePending, snapshot.countdowns, nowZoned),
                    advice = if (aiReady) com.raydon.moji.android.ai.AIDailyBrief.secondLine(cache, pending, today) else null,
                    isReady = aiReady,
                    modifier = Modifier,
                    isLoading = briefLoading,
                    isOrdered = todayOrder?.day == todayKey,
                    canBreakDown = longest?.plan?.status == "planned",
                    sort = { cache?.let { proactive.saveTodayOrder(com.raydon.moji.android.ai.AIProactiveStore.TodayOrder(todayKey, it.order)) } },
                    restore = { proactive.saveTodayOrder(null) },
                    breakDown = { longest?.let { carried -> aiEntry { breakdown = carried.plan to true } } },
                    openIntro = { AIIntro.open() },
                    dismiss = { proactive.dismissBrief(todayKey) },
                )
            }
    if (showsWrites) AIWritesSheet(viewModel) { showsWrites = false }
    breakdown?.let { (item, replaces) ->
        PlanDraftSheet(viewModel, "拆成步骤", item.title, waitingText = "正在拆步骤", planNote = "拆自：${item.title}", showsDates = false,
            source = item, archivesSourceByDefault = replaces,
            origin = com.raydon.moji.android.ai.AIWriteText.splitOrigin(item.title),
            summary = { count, archived -> com.raydon.moji.android.ai.AIWriteText.breakdown(count, item.title, archived) },
            load = { com.raydon.moji.android.ai.AIAssistant.shared.breakDown(item, aiCategories(viewModel)) }) { breakdown = null }
    }
}
