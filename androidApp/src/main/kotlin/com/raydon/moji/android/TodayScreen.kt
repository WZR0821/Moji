package com.raydon.moji.android

import android.view.HapticFeedbackConstants
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.AnimationSpec
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.EaseInOut
import androidx.compose.animation.core.EaseOut
import androidx.compose.animation.core.Easing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.raydon.moji.android.data.PomodoroState
import com.raydon.moji.core.CheckInItem
import com.raydon.moji.core.MemoItem
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

// 今天 (iOS TodayView): the first tab. A line written here is a memo (墨点) or one of
// today's plans (圆圈), the same records 备忘 and 计划 show; the ensō is the one pomodoro
// timer. Rows and insets follow the iOS List: 20pt sides, the 36pt mark column, 44pt rows.

/** The column the dot, the circle and the kind switch share (TodayLayout.markWidth). */
private val todayMarkWidth = 36.dp

@Composable
fun TodayScreen(viewModel: MojiViewModel) {
    val snapshot by viewModel.snapshot.collectAsStateWithLifecycle()
    val timer by viewModel.pomodoro.collectAsStateWithLifecycle()
    val tick by viewModel.tickMillis.collectAsStateWithLifecycle()
    val revision by viewModel.settingsRevision.collectAsStateWithLifecycle()
    val qaRoute by viewModel.visualQaRoute.collectAsStateWithLifecycle()
    val entranceShown by viewModel.todayEntranceShown.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    // The system's reduce-motion switch: on Android, animations removed (animator scale 0).
    val reduceMotion = remember(context) {
        runCatching {
            android.provider.Settings.Global.getFloat(context.contentResolver, android.provider.Settings.Global.ANIMATOR_DURATION_SCALE, 1f)
        }.getOrDefault(1f) == 0f
    }
    val motion = remember(revision, reduceMotion) { TodayMotion(viewModel.inkMotionLevel, reduceMotion) }
    val haptics = remember(revision) { viewModel.hapticsEnabled }
    val focusMinutes = remember(revision) { viewModel.defaultFocusMinutes }
    val carriesOver = remember(revision) { viewModel.carriesOver }
    val zone = ZoneId.systemDefault()
    val today = Instant.ofEpochMilli(tick).atZone(zone).toLocalDate()

    val jots = remember(snapshot, today) { TodayRules.jots(snapshot.memos, snapshot.checkInItems, today, zone) }
    val shownJots = jots.take(TodayRules.visibleJotLimit)
    val plans = remember(snapshot, today, carriesOver) { TodayRules.pendingPlans(snapshot.checkInItems, Instant.now(), carriesOver, zone) }
    val finished = remember(snapshot, today) { TodayRules.finishedPlans(snapshot.checkInItems, today, zone) }
    val countdowns = remember(snapshot, today) { TodayRules.upcomingCountdowns(snapshot.countdowns, today, zone) }
    val dateLine = remember(today) { TodayDateText.line(today, TodayDateText.lunarDay(System.currentTimeMillis())) }

    var kind by remember { mutableStateOf(TodayEntryKind.of(viewModel.todayEntryKind)) }
    var text by remember { mutableStateOf(viewModel.todayDraft) }
    var isFocused by remember { mutableStateOf(false) }
    val focus = remember { FocusRequester() }
    val freshIds = remember { mutableStateListOf<String>() }
    var editingMemo by remember { mutableStateOf<MemoItem?>(null) }
    var deletingMemo by remember { mutableStateOf<MemoItem?>(null) }
    var showsFinished by remember { mutableStateOf(false) }
    // Rows fade in on the first showing only; the view model remembers it for the launch.
    val entranceEnabled = !entranceShown
    LaunchedEffect(Unit) { viewModel.noteTodayShown() }

    fun setText(value: String) { text = value; viewModel.todayDraft = value }
    fun markFresh(id: String) {
        if (motion.isOff) return
        freshIds += id
        scope.launch { delay(1_600); freshIds.remove(id) }
    }
    fun toggleKind() {
        kind = if (kind == TodayEntryKind.Jot) TodayEntryKind.Todo else TodayEntryKind.Jot
        viewModel.todayEntryKind = kind.raw
    }
    fun save() {
        val clean = text.trim()
        if (clean.isEmpty()) return
        val id = UUID.randomUUID().toString()
        when (kind) {
            TodayEntryKind.Jot -> viewModel.addTodayJot(id, clean)
            TodayEntryKind.Todo -> viewModel.addTodayTodo(id, clean)
        }
        // The field keeps its focus, ready for the next line.
        setText("")
        if (haptics) view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
        markFresh(id)
    }
    /** The memo stays in 备忘; today gets a plan made from it, which then stands in for it here. */
    fun schedule(memo: MemoItem) {
        val planId = UUID.randomUUID().toString()
        viewModel.convertMemo(memo.id, null, LocalDate.now(zone), viewModel.defaultCategory, planId)
        markFresh(planId)
    }

    // QA: today-todo | today-finished | today-typed set up what the screenshots need (iOS MOJI_QA_TODAY).
    var didQA by remember { mutableStateOf(false) }
    val keyboard = LocalSoftwareKeyboardController.current
    LaunchedEffect(qaRoute) {
        if (!BuildConfig.DEBUG || didQA || !(qaRoute == "today" || qaRoute.startsWith("today-"))) return@LaunchedEffect
        didQA = true
        viewModel.qaSeedTodayJots()
        when (qaRoute) {
            "today-todo" -> { kind = TodayEntryKind.Todo; viewModel.todayEntryKind = kind.raw }
            "today-finished" -> showsFinished = true
            "today-typed" -> {
                setText("周五前把材料寄出去")
                delay(300)
                runCatching { focus.requestFocus() }
                keyboard?.show()
            }
            // A focus seven minutes in (iOS MOJI_QA_TODAY=running).
            "today-running" -> if (!timer.running) {
                viewModel.startTodayFocus(null)
                // The start is written after the sample memos; wait until it has landed.
                withTimeoutOrNull(8_000) { viewModel.pomodoro.first { it.running } }
                viewModel.qaShiftRunningFocus(7 * 60)
            }
        }
        // As on iOS, every other state starts from 随手记 so an earlier
        // today-todo shot does not carry over.
        if (qaRoute != "today-todo") { kind = TodayEntryKind.Jot; viewModel.todayEntryKind = kind.raw }
    }

    MojiScreen {
        LazyColumn(Modifier.fillMaxSize()) {
            item(key = "header") {
                TodayHeader(dateLine, Modifier.todayRow(top = 18.dp, bottom = 6.dp).todayEntrance(0, motion, entranceEnabled)) {
                    TodayEnsoButton(viewModel, timer, tick, focusMinutes, motion, haptics)
                }
            }
            if (countdowns.isNotEmpty()) item(key = "countdowns") {
                TodayCountdownLine(countdowns, { viewModel.openMoments() },
                    Modifier.todayRow(top = 4.dp, bottom = 10.dp).todayEntrance(1, motion, entranceEnabled))
            }
            item(key = "entry") {
                TodayEntryField(
                    kind = kind, text = text, onText = ::setText, isFocused = isFocused, onFocus = { isFocused = it }, focus = focus,
                    motion = motion, toggleKind = ::toggleKind, submit = ::save,
                    modifier = Modifier.todayRow(top = 6.dp, bottom = 10.dp).todayEntrance(2, motion, entranceEnabled),
                )
            }
            itemsIndexed(shownJots, key = { _, memo -> "jot-" + memo.id }) { index, memo ->
                TodayJotRow(
                    memo, isFresh = memo.id in freshIds, motion = motion,
                    open = { editingMemo = memo }, schedule = { schedule(memo) },
                    togglePin = { viewModel.toggleMemoPin(memo.id) }, delete = { deletingMemo = memo },
                    modifier = todayItemMotion(motion).todayRow().todayEntrance(3 + index, motion, entranceEnabled),
                )
            }
            if (jots.size > shownJots.size) item(key = "more") {
                Box(Modifier.todayRow().heightIn(min = 36.dp).clickable(role = Role.Button) { viewModel.openMemos() }.padding(start = todayMarkWidth),
                    contentAlignment = Alignment.CenterStart) {
                    Text("今天还记了 ${jots.size - shownJots.size} 条，在备忘里", fontSize = 13.sp, color = MaterialTheme.colorScheme.secondary)
                }
            }
            if (shownJots.isNotEmpty()) item(key = "divider") {
                InkDivider(Modifier.todayRow(top = 10.dp, bottom = 6.dp).height(12.dp), opacity = 0.55f, seed = 7)
            }
            itemsIndexed(plans, key = { _, plan -> "plan-" + plan.id }) { index, item ->
                TodayPlanRow(
                    item, motion = motion, isFresh = item.id in freshIds, haptics = haptics,
                    canFocus = !timer.hasActiveFocus(), scope = scope,
                    complete = { viewModel.togglePlan(item.id) },
                    open = { viewModel.openPlanEditor(item.id) },
                    postpone = { viewModel.postponePlan(item.id) },
                    focus = { viewModel.focusOn(item) },
                    modifier = todayItemMotion(motion).todayRow().todayEntrance(4 + shownJots.size + index, motion, entranceEnabled),
                )
            }
            if (plans.isEmpty() && finished.isEmpty() && shownJots.isEmpty()) item(key = "empty") {
                TodayNote("今天留白。写下的会留在这里。", Modifier.todayRow(top = 4.dp))
            } else if (plans.isEmpty() && finished.isEmpty()) item(key = "empty") {
                TodayNote("今天没有要做的事", Modifier.todayRow())
            }
            if (finished.isNotEmpty()) {
                item(key = "finished-toggle") {
                    TodayFinishedToggle(finished.size, showsFinished, motion, Modifier.todayRow(top = 2.dp)) { showsFinished = !showsFinished }
                }
                if (showsFinished) items(finished, key = { "finished-" + it.id }) { item ->
                    TodayFinishedRow(item, { viewModel.togglePlan(item.id) }, todayItemMotion(motion).todayRow())
                }
            }
            item(key = "bottom") { Spacer(Modifier.height(40.dp)) }
        }
    }

    editingMemo?.let { memo -> MemoEditorDialog(memo, viewModel) { editingMemo = null } }
    deletingMemo?.let { memo ->
        AlertDialog(onDismissRequest = { deletingMemo = null },
            title = { Text("删除这则备忘？") }, text = { Text("删除后无法撤销。") },
            confirmButton = { TextButton(onClick = { viewModel.deleteMemo(memo.id); deletingMemo = null }) { Text("删除") } },
            dismissButton = { TextButton(onClick = { deletingMemo = null }) { Text("取消") } })
    }
}

// MARK: - Header

@Composable
private fun TodayHeader(dateLine: String, modifier: Modifier, enso: @Composable () -> Unit) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text("今天", Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineLarge, color = MaterialTheme.colorScheme.primary)
            Text(dateLine, fontSize = 13.sp, lineHeight = 18.sp, color = MaterialTheme.colorScheme.secondary)
        }
        // HStack(spacing: 12) with Spacer(minLength: 8) between the words and the ensō.
        Spacer(Modifier.width(32.dp))
        enso()
    }
}

/** One line for the two nearest dates: the first with its day count large, the second quieter. */
@Composable
private fun TodayCountdownLine(items: List<TodayCountdown>, open: () -> Unit, modifier: Modifier) {
    val primary = MaterialTheme.colorScheme.primary
    val secondary = MaterialTheme.colorScheme.secondary
    val digits = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
    val spoken = items.joinToString("；") { if (it.days == 0) "${it.title}，今天" else "${it.title}，还有 ${it.days} 天" }
    Row(modifier.clickable(role = Role.Button, onClick = open).semantics(mergeDescendants = true) { contentDescription = "$spoken。打开时刻" },
        horizontalArrangement = Arrangement.spacedBy(18.dp)) {
        items.firstOrNull()?.let { first ->
            // The label is grey and the value ink; vermilion only inside three days.
            val tint = if (TodayRules.isNear(first.days)) mojiVermilion else primary
            Row(Modifier.alignByBaseline(), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                Text(first.title, Modifier.weight(1f, fill = false).alignByBaseline(), fontSize = 15.sp, color = secondary,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (first.days == 0) {
                    Text("今天", Modifier.alignByBaseline(), fontSize = 22.sp, fontWeight = FontWeight.SemiBold, color = tint, maxLines = 1)
                } else {
                    Text("${first.days}", Modifier.alignByBaseline(), style = digits, fontSize = 28.sp, fontWeight = FontWeight.SemiBold, color = tint, maxLines = 1)
                    Text("天", Modifier.alignByBaseline(), fontSize = 15.sp, color = secondary, maxLines = 1)
                }
            }
        }
        items.getOrNull(1)?.let { second ->
            Text(if (second.days == 0) "${second.title} 今天" else "${second.title} ${second.days} 天",
                Modifier.weight(1f, fill = false).alignByBaseline(), style = digits, fontSize = 15.sp, color = secondary,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

// MARK: - Writing

@Composable
private fun TodayEntryField(
    kind: TodayEntryKind, text: String, onText: (String) -> Unit, isFocused: Boolean, onFocus: (Boolean) -> Unit,
    focus: FocusRequester, motion: TodayMotion, toggleKind: () -> Unit, submit: () -> Unit, modifier: Modifier,
) {
    val label = LocalContentColor.current
    Column(modifier) {
        Box(Modifier.fillMaxWidth().height(44.dp)) {
            Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(todayMarkWidth, 44.dp).clickable(role = Role.Button, onClick = toggleKind).semantics {
                    contentDescription = if (kind == TodayEntryKind.Jot) "现在记成随手记，轻点改成今天要做" else "现在记成今天要做，轻点改成随手记"
                }, contentAlignment = Alignment.Center) { TodayKindMark(kind, motion) }
                // Like 计划's quick field: a String field whose Done comes after the IME has committed,
                // and which keeps its focus when the line is saved.
                BasicTextField(
                    text, onText,
                    Modifier.weight(1f).focusRequester(focus).onFocusChanged { onFocus(it.isFocused) },
                    singleLine = true,
                    textStyle = MaterialTheme.typography.bodyLarge.copy(fontSize = 20.sp, color = label),
                    cursorBrush = SolidColor(label),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { submit() }),
                    decorationBox = { inner ->
                        Box(contentAlignment = Alignment.CenterStart) {
                            if (text.isEmpty()) Text(if (kind == TodayEntryKind.Jot) "写点什么" else "写一件今天要做的事",
                                fontSize = 20.sp, color = iosTertiaryLabel, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            inner()
                        }
                    },
                )
            }
            // overlay(alignment: .bottom) { underline.frame(height: 14).offset(y: 8) }
            TodayBrushUnderline(isFocused, motion, Modifier.align(Alignment.BottomStart).offset(y = 8.dp).fillMaxWidth().height(14.dp))
        }
        Spacer(Modifier.height(6.dp))
    }
}

/** The switch in front of the field: 墨点 for 随手记, 圆圈 for 今天要做. */
@Composable
private fun TodayKindMark(kind: TodayEntryKind, motion: TodayMotion) {
    val todo by animateFloatAsState(if (kind == TodayEntryKind.Todo) 1f else 0f,
        if (motion.isOff) snap<Float>() else iosSpring<Float>(0.34f, 0.62f), label = "today-kind")
    Box(contentAlignment = Alignment.Center) {
        TodayBlot(seed = 3, opacity = 0.8f, modifier = Modifier.size(10.dp).graphicsLayer {
            val scale = mix(1f, 0.2f, todo); scaleX = scale; scaleY = scale; alpha = (1f - todo).coerceIn(0f, 1f)
        })
        Box(Modifier.graphicsLayer { val scale = mix(0.3f, 1f, todo); scaleX = scale; scaleY = scale; alpha = todo.coerceIn(0f, 1f) }) {
            MojiLineIcon(MojiIcon.Circle, 23.dp, MaterialTheme.colorScheme.secondary)
        }
    }
}

/** The brush stroke under the field: drawn in from the left when focused, lighter at rest. */
@Composable
private fun TodayBrushUnderline(isActive: Boolean, motion: TodayMotion, modifier: Modifier) {
    val drawn = remember { Animatable(1f) }
    val weight by animateFloatAsState(if (isActive) 0.72f else 0.3f,
        if (motion.isOff) snap<Float>() else tween<Float>(300, easing = EaseOut), label = "today-underline")
    LaunchedEffect(isActive) {
        if (!isActive || motion.isOff) return@LaunchedEffect
        drawn.snapTo(0f)
        drawn.animateTo(1f, tween(if (motion.isFull) 700 else 350, easing = CubicBezierEasing(0.3f, 0.6f, 0.2f, 1f)))
    }
    InkAsset("InkDividerSweep",
        modifier.drawWithContent { clipRect(right = size.width * drawn.value) { this@drawWithContent.drawContent() } },
        MaterialTheme.colorScheme.primary.copy(alpha = weight), contentScale = ContentScale.FillBounds)
}

// MARK: - Rows

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun TodayJotRow(
    memo: MemoItem, isFresh: Boolean, motion: TodayMotion, open: () -> Unit, schedule: () -> Unit,
    togglePin: () -> Unit, delete: () -> Unit, modifier: Modifier,
) {
    var menu by remember { mutableStateOf(false) }
    val text = TodayRules.jotText(memo)
    Box(modifier) {
        Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).combinedClickable(onClick = open, onLongClick = { menu = true })
            .semantics(mergeDescendants = true) { contentDescription = "随手记：$text" }, verticalAlignment = Alignment.CenterVertically) {
            TodayJotDot(TodayRules.seed(memo.id), isFresh, motion, Modifier.size(todayMarkWidth, 24.dp))
            Text(text, Modifier.todayWriteIn(isFresh, motion), fontSize = 17.sp, color = MaterialTheme.colorScheme.primary,
                maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        DropdownMenu(menu, { menu = false }) {
            DropdownMenuItem({ Text("排进今天") }, { menu = false; schedule() })
            DropdownMenuItem({ Text(if (memo.isPinned) "取消置顶" else "置顶") }, { menu = false; togglePin() })
            DropdownMenuItem({ Text("删除", color = mojiVermilion) }, { menu = false; delete() })
        }
    }
}

/** The dot in front of a memo. A fresh one lands as a drop and spreads. */
@Composable
private fun TodayJotDot(seed: Int, isFresh: Boolean, motion: TodayMotion, modifier: Modifier) {
    val landed = remember { Animatable(if (isFresh && !motion.isOff) 0f else 1f) }
    LaunchedEffect(Unit) { if (landed.value < 1f) landed.animateTo(1f, iosSpring(0.5f, 0.55f)) }
    val progress = landed.value
    Box(modifier, contentAlignment = Alignment.Center) {
        if (motion.isFull && isFresh) InkAsset("InkFocusBloom", Modifier.requiredSize(40.dp).graphicsLayer {
            val scale = mix(0.3f, 1.5f, progress); scaleX = scale; scaleY = scale; alpha = (0.14f * (1f - progress)).coerceIn(0f, 1f)
        }, MaterialTheme.colorScheme.primary)
        val blurred = motion.isFull && progress < 1f
        TodayBlot(seed, 0.8f, Modifier.size(10.dp).graphicsLayer {
            val scale = mix(0.2f, 1f, progress); scaleX = scale; scaleY = scale; alpha = progress.coerceIn(0f, 1f)
        }.then(if (blurred) Modifier.blur(((1f - progress).coerceIn(0f, 1f) * 2.5f).dp) else Modifier))
    }
}

/** InkStatusBlotView: the blot artwork, each one spun and scaled into its own splash. */
@Composable
private fun TodayBlot(seed: Int, opacity: Float, modifier: Modifier) {
    val variant = remember(seed) { TodayInkVariant.of(seed, 2.2) }
    Box(modifier) {
        InkAsset("InkStatusBlot", Modifier.fillMaxSize().graphicsLayer {
            rotationZ = variant.rotation
            scaleX = variant.scale * if (variant.flipsHorizontally) -1f else 1f
            scaleY = variant.scale
        }, MaterialTheme.colorScheme.primary.copy(alpha = (opacity * variant.opacityScale).coerceIn(0f, 1f)))
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun TodayPlanRow(
    item: CheckInItem, motion: TodayMotion, isFresh: Boolean, haptics: Boolean, canFocus: Boolean, scope: CoroutineScope,
    complete: () -> Unit, open: () -> Unit, postpone: () -> Unit, focus: () -> Unit, modifier: Modifier,
) {
    val view = LocalView.current
    val primary = MaterialTheme.colorScheme.primary
    val secondary = MaterialTheme.colorScheme.secondary
    val ink = remember { Animatable(0f) }
    var committing by remember { mutableStateOf(false) }
    val circleShown = remember { Animatable(if (isFresh && !motion.isOff) 0f else 1f) }
    LaunchedEffect(Unit) { if (circleShown.value < 1f) circleShown.animateTo(1f, iosSpring(0.46f, 0.6f)) }
    var menu by remember { mutableStateOf(false) }
    val zone = ZoneId.systemDefault()
    val daysLate = com.raydon.moji.android.ai.AIDrafting.daysLate(item.scheduledStart, ZonedDateTime.now(zone))
    val time = if (daysLate == null) todayScheduleText(item, zone) else null

    /** One brush stroke across the title, then the row leaves for 已划掉. */
    fun completeWithInk() {
        if (committing) return
        if (haptics) view.performHapticFeedback(confirmHaptic())
        if (motion.isOff) { complete(); return }
        committing = true
        val stroke = if (motion.isFull) 560 else 300
        // The screen's scope: the toggle still lands if the row scrolls away meanwhile.
        scope.launch {
            ink.animateTo(1f, tween(stroke, easing = EaseOut))
            // The ink is left to dry for a moment before the row is folded away.
            delay(if (motion.isFull) 420L else 120L)
            complete()
            committing = false
        }
    }

    val progress = ink.value
    Box(modifier) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(todayMarkWidth, 44.dp)
                .combinedClickable(enabled = !committing, role = Role.Button, onClick = { completeWithInk() }, onLongClick = { menu = true })
                .semantics { contentDescription = "完成：${item.title}" }, contentAlignment = Alignment.Center) {
                Box(Modifier.graphicsLayer {
                    val shown = circleShown.value
                    val scale = mix(0.3f, 1f, shown); scaleX = scale; scaleY = scale
                    alpha = ((1f - progress * 0.6f) * shown.coerceIn(0f, 1f)).coerceIn(0f, 1f)
                }) { MojiLineIcon(MojiIcon.Circle, 23.dp, secondary) }
                if (progress > 0f) TodayCompletionBurst(progress, Modifier.requiredSize(48.dp))
            }
            Row(Modifier.weight(1f).heightIn(min = 44.dp).combinedClickable(onClick = open, onLongClick = { menu = true })
                .semantics(mergeDescendants = true) {
                    contentDescription = listOfNotNull(item.title, daysLate?.let { "顺延 $it 天" }, time).joinToString("，") + "。在计划里打开"
                }, verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) {
                    Box(Modifier.todayWriteIn(isFresh, motion)) {
                        Text(item.title, fontSize = 17.sp, color = if (progress > 0.5f) secondary else primary, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        if (progress > 0f) Box(Modifier.matchParentSize(), contentAlignment = Alignment.Center) {
                            TodayStrike(progress, 0.72f, Modifier.fillMaxWidth().height(11.dp).offset(y = 1.dp))
                        }
                    }
                }
                // HStack(spacing: 8) { title; Spacer(minLength: 8); trailing }
                Spacer(Modifier.width(if (daysLate != null || time != null) 24.dp else 16.dp))
                if (daysLate != null) TodayCarrySeal(daysLate, motion)
                else if (time != null) Text(time, style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum"), fontSize = 13.sp, color = secondary, maxLines = 1)
            }
        }
        DropdownMenu(menu, { menu = false }) {
            DropdownMenuItem({ Text("在计划里打开") }, { menu = false; open() })
            DropdownMenuItem({ Text("推到明天") }, { menu = false; postpone() })
            if (canFocus) DropdownMenuItem({ Text("带去专注") }, { menu = false; focus() })
        }
    }
}

/** The time a plan that is not all-day shows: its clock time, or 上午 / 下午 / 晚上. */
private fun todayScheduleText(item: CheckInItem, zone: ZoneId): String? {
    val kind = item.scheduleKind ?: "exactTime"
    if (kind == "allDay") return null
    if (kind != "exactTime") return scheduleOptions.firstOrNull { it.first == kind }?.second
    return TodayRules.instant(item.scheduledStart)?.atZone(zone)?.format(DateTimeFormatter.ofPattern("HH:mm"))
}

/** CarryOverDaySeal at 24: the square seal with Arabic digits, stamped on as it appears. */
@Composable
private fun TodayCarrySeal(daysLate: Int, motion: TodayMotion) {
    val stamped = remember { Animatable(if (motion.isOff) 1f else 0f) }
    LaunchedEffect(Unit) { if (stamped.value < 1f) stamped.animateTo(1f, iosSpring(0.34f, 0.62f)) }
    Box(Modifier.graphicsLayer {
        val scale = 0.7f + 0.3f * stamped.value; scaleX = scale; scaleY = scale; alpha = stamped.value.coerceIn(0f, 1f)
    }.semantics { contentDescription = "顺延 $daysLate 天" }) {
        InkSeal(if (daysLate > 99) "99+" else daysLate.toString(), 24)
    }
}

/** InkCompletionBurst: a bloom, the loop and the check drawn in as [progress] goes to 1. */
@Composable
private fun TodayCompletionBurst(progress: Float, modifier: Modifier) {
    val primary = MaterialTheme.colorScheme.primary
    Box(modifier, contentAlignment = Alignment.Center) {
        InkAsset("InkFocusBloom", Modifier.fillMaxSize().graphicsLayer {
            val scale = 0.25f + progress * 1.65f; scaleX = scale; scaleY = scale; alpha = (0.12f * (1f - progress)).coerceIn(0f, 1f)
        }.blur((1f + 5f * progress.coerceIn(0f, 1f)).dp), primary)
        InkAsset("InkIconLoop", Modifier.fillMaxSize().graphicsLayer {
            val scale = 0.44f + progress * 0.56f; scaleX = scale; scaleY = scale; alpha = progress.coerceIn(0f, 1f)
        }, primary.copy(alpha = 0.78f))
        InkAsset("InkCheckMark", Modifier.size(20.dp, 17.dp).drawWithContent {
            clipRect(right = size.width * progress.coerceIn(0f, 1f)) { this@drawWithContent.drawContent() }
        }, primary)
    }
}

/** InkBrushStrike: the task strike, revealed from the left. */
@Composable
private fun TodayStrike(progress: Float, opacity: Float, modifier: Modifier) {
    InkAsset("InkTaskStrike", modifier.drawWithContent {
        clipRect(right = size.width * progress.coerceIn(0f, 1f)) { this@drawWithContent.drawContent() }
    }, MaterialTheme.colorScheme.primary.copy(alpha = opacity))
}

@Composable
private fun TodayNote(text: String, modifier: Modifier) {
    Box(modifier.heightIn(min = 44.dp).padding(start = todayMarkWidth), contentAlignment = Alignment.CenterStart) {
        Text(text, fontSize = 15.sp, color = MaterialTheme.colorScheme.secondary)
    }
}

@Composable
private fun TodayFinishedToggle(count: Int, expanded: Boolean, motion: TodayMotion, modifier: Modifier, toggle: () -> Unit) {
    val secondary = MaterialTheme.colorScheme.secondary
    val angle by animateFloatAsState(if (expanded) 180f else 0f,
        if (motion.isOff) snap<Float>() else tween<Float>(240, easing = EaseInOut), label = "today-fold")
    Row(modifier.heightIn(min = 40.dp).clickable(role = Role.Button, onClick = toggle).padding(start = todayMarkWidth)
        .semantics(mergeDescendants = true) { contentDescription = if (expanded) "收起今天已划掉的 $count 件" else "展开今天已划掉的 $count 件" },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Text("已划掉 $count 件", style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum"), fontSize = 13.sp, color = secondary)
        Box(Modifier.width(10.dp).graphicsLayer { rotationZ = angle }, contentAlignment = Alignment.Center) {
            MojiChevronDown(false, 10f, secondary)
        }
    }
}

@Composable
private fun TodayFinishedRow(item: CheckInItem, restore: () -> Unit, modifier: Modifier) {
    val secondary = MaterialTheme.colorScheme.secondary
    val paper = MaterialTheme.colorScheme.background
    Row(modifier.heightIn(min = 40.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(todayMarkWidth, 40.dp).clickable(role = Role.Button, onClick = restore)
            .semantics { contentDescription = "恢复：${item.title}" }, contentAlignment = Alignment.Center) {
            if (item.status == "completed") MojiLineIcon(MojiIcon.CheckCircleFill, 23.dp, secondary, cutoutColor = paper)
            else ForwardEndCircleFill(secondary, paper, 23.dp)
        }
        Box {
            Text(item.title, fontSize = 15.sp, color = secondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Box(Modifier.matchParentSize(), contentAlignment = Alignment.Center) {
                TodayStrike(1f, 0.42f, Modifier.fillMaxWidth().height(9.dp).offset(y = 1.dp))
            }
        }
    }
}

/** SF "forward.end.circle.fill" (a skipped plan), on the same 28-unit box as the other look-alikes. */
@Composable
private fun ForwardEndCircleFill(color: Color, cutout: Color, size: Dp) {
    Canvas(Modifier.size(size)) {
        val u = this.size.width / 28f
        drawCircle(color, 11.5f * u, Offset(14f * u, 14f * u))
        val triangle = Path().apply {
            moveTo(10.3f * u, 9.6f * u); lineTo(16.4f * u, 14f * u); lineTo(10.3f * u, 18.4f * u); close()
        }
        drawPath(triangle, cutout)
        drawRect(cutout, Offset(17.2f * u, 9.6f * u), androidx.compose.ui.geometry.Size(1.9f * u, 8.8f * u))
    }
}

// MARK: - Ensō timer

/**
 * The one pomodoro timer, as a small ensō. Tap to start a focus at the usual length;
 * while it runs, waits paused or has finished, a tap opens 时刻's 专注. Hold for other lengths.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun TodayEnsoButton(viewModel: MojiViewModel, timer: PomodoroState, tick: Long, focusMinutes: Int, motion: TodayMotion, haptics: Boolean) {
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val drawn = remember { Animatable(1f) }
    val bloom = remember { Animatable(1f) }
    var menu by remember { mutableStateOf(false) }
    val awaiting = !timer.running && timer.pendingNextPhase != null
    val paused = !timer.running && !awaiting && timer.remainingSeconds < timer.phaseDurationSeconds
    val idle = !timer.running && !awaiting && !paused
    // How much of the ring is still to go: full when idle, shrinking as it runs (read once a tick).
    val remainingFraction = if (idle || awaiting) 1f else {
        val total = timer.phaseDurationSeconds.coerceAtLeast(1)
        val left = if (timer.running) ((timer.targetEpochMillis - maxOf(tick, System.currentTimeMillis())) / 1000f).coerceAtLeast(0f)
            else timer.remainingSeconds.toFloat()
        (left / total).coerceIn(0f, 1f)
    }
    val seconds = viewModel.remainingSeconds(timer)
    val clock = "%02d:%02d".format(seconds / 60, seconds % 60)

    fun start(minutes: Int?) {
        viewModel.startTodayFocus(minutes)
        if (haptics) view.performHapticFeedback(confirmHaptic())
        if (motion.isOff) return
        // The ring is drawn in as one stroke, with a faint bloom on full motion.
        scope.launch { drawn.snapTo(0f); drawn.animateTo(1f, tween(if (motion.isFull) 1_000 else 500, easing = easeOutCubic)) }
        if (motion.isFull) scope.launch { bloom.snapTo(0f); bloom.animateTo(1f, tween(1_100, easing = LinearEasing)) }
    }
    fun tap() { if (idle) start(null) else viewModel.openFocus() }

    val spoken = when {
        idle -> "开始专注 $focusMinutes 分钟"
        awaiting -> "${phaseName(timer.completedPhase ?: timer.phase)}已结束，打开专注页"
        else -> "${phaseName(timer.phase)}${if (timer.running) "进行中" else "已暂停"}，还剩 $clock，打开专注页"
    }
    Box(Modifier.size(72.dp), contentAlignment = Alignment.Center) {
        val bloomProgress = bloom.value
        if (motion.isFull && bloomProgress < 1f) InkAsset("InkFocusBloom", Modifier.requiredSize(64.dp * 1.9f).graphicsLayer {
            val scale = 0.3f + bloomProgress * 0.9f; scaleX = scale; scaleY = scale; alpha = (0.2f * (1f - bloomProgress)).coerceIn(0f, 1f)
        }, MaterialTheme.colorScheme.primary)
        PomodoroInkRing(minOf(drawn.value, remainingFraction), active = true, dryFibers = false, modifier = Modifier.size(64.dp),
            trackAlpha = 0.1f, minMaskWidth = 20.dp)
        when {
            idle -> Row(horizontalArrangement = Arrangement.spacedBy(1.dp)) {
                Text("$focusMinutes", Modifier.alignByBaseline(), style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum"),
                    fontSize = 19.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.primary, maxLines = 1)
                Text("分", Modifier.alignByBaseline(), fontSize = 10.sp, fontWeight = FontWeight.Medium, color = MaterialTheme.colorScheme.secondary, maxLines = 1)
            }
            awaiting -> Text("完成", fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.primary, maxLines = 1)
            // Minutes left, rounded up, the way the idle label gives the length; the last minute
            // counts seconds. A clock (17:49) is wider than the inside of the ring.
            else -> Row(horizontalArrangement = Arrangement.spacedBy(1.dp)) {
                Text("${if (seconds >= 60) (seconds + 59) / 60 else seconds}", Modifier.alignByBaseline(),
                    style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum"), fontSize = 19.sp, fontWeight = FontWeight.SemiBold,
                    color = if (timer.running && timer.phase == "focus") mojiVermilion else MaterialTheme.colorScheme.secondary, maxLines = 1)
                Text(if (seconds >= 60) "分" else "秒", Modifier.alignByBaseline(), fontSize = 10.sp, fontWeight = FontWeight.Medium,
                    color = MaterialTheme.colorScheme.secondary, maxLines = 1)
            }
        }
        Box(Modifier.matchParentSize().clip(CircleShape)
            .combinedClickable(role = Role.Button, onClick = { tap() }, onLongClick = { menu = true })
            .semantics { contentDescription = spoken })
        DropdownMenu(menu, { menu = false }) {
            if (idle) listOf(15, 25, 30, 45, 60).forEach { minutes ->
                DropdownMenuItem({ Text("专注 $minutes 分钟") }, { menu = false; start(minutes) })
            }
            DropdownMenuItem({ Text("打开专注页") }, { menu = false; viewModel.openFocus() },
                leadingIcon = { MojiLineIcon(MojiIcon.TimerSF, 22.dp, LocalContentColor.current) })
        }
    }
}

// MARK: - Motion helpers

/** Insertions and removals in the list move as the iOS List animates them; none when motion is off. */
private fun LazyItemScope.todayItemMotion(motion: TodayMotion): Modifier =
    if (motion.isOff) Modifier else Modifier.animateItem(fadeInSpec = null, fadeOutSpec = tween(320, easing = EaseInOut))

/** listRowInsets(top:leading: 20:bottom:trailing: 20). */
private fun Modifier.todayRow(top: Dp = 0.dp, bottom: Dp = 0.dp): Modifier =
    this.fillMaxWidth().padding(start = 20.dp, end = 20.dp, top = top, bottom = bottom)

/** Rows rise out of the paper one after another on the first showing (iOS TodayEntrance). */
@Composable
private fun Modifier.todayEntrance(order: Int, motion: TodayMotion, enabled: Boolean): Modifier {
    val shown = remember { Animatable(if (enabled && !motion.isOff) 0f else 1f) }
    LaunchedEffect(Unit) {
        if (shown.value < 1f) shown.animateTo(1f, tween(if (motion.isFull) 480 else 300, delayMillis = minOf(order, 10) * 60, easing = EaseOut))
    }
    val full = motion.isFull
    val progress = shown.value
    return this.graphicsLayer {
        alpha = progress
        translationY = if (full) (1f - progress) * 9.dp.toPx() else 0f
    }.then(if (full && progress < 1f) Modifier.blur(((1f - progress) * 2.5f).dp) else Modifier)
}

/** New text is brushed in from the left rather than faded: a soft-edged mask slides across it. */
@Composable
private fun Modifier.todayWriteIn(isFresh: Boolean, motion: TodayMotion): Modifier {
    val revealed = remember { Animatable(if (isFresh && !motion.isOff) 0f else 1f) }
    LaunchedEffect(Unit) {
        if (revealed.value < 1f) revealed.animateTo(1f,
            tween(if (motion.isFull) 740 else 400, delayMillis = 140, easing = CubicBezierEasing(0.3f, 0.5f, 0.3f, 1f)))
    }
    if (revealed.value >= 1f) return this
    return this.graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithContent {
        drawContent()
        val edge = 28.dp.toPx()
        val width = size.width
        // The mask is the text's width of ink then a 28pt fade, slid in from -(width + edge).
        val solidEnd = -(width + edge) * (1f - revealed.value) + width
        drawRect(Brush.horizontalGradient(0f to Color.Black, 1f to Color.Transparent, startX = solidEnd, endX = solidEnd + edge),
            blendMode = BlendMode.DstIn)
    }
}

/** SwiftUI .spring(response:dampingFraction:) as a Compose spring. */
private fun <T> iosSpring(response: Float, damping: Float): AnimationSpec<T> {
    val omega = 2.0 * Math.PI / response
    return spring(dampingRatio = damping, stiffness = (omega * omega).toFloat())
}

/** 1 − (1 − t)³, the ensō's draw-in. */
private val easeOutCubic = Easing { t -> 1f - (1f - t) * (1f - t) * (1f - t) }

private fun mix(from: Float, to: Float, t: Float): Float = from + (to - from) * t

/** iOS .success / .start: CONFIRM where the phone has it. */
private fun confirmHaptic(): Int =
    if (android.os.Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.VIRTUAL_KEY
