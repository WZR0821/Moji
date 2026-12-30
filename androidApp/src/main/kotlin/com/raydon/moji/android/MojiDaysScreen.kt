package com.raydon.moji.android

import androidx.activity.compose.BackHandler
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.alpha
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.raydon.moji.android.data.MojiDates
import com.raydon.moji.android.data.MojiIndex
import com.raydon.moji.android.data.PlanQuickChange
import com.raydon.moji.core.CheckInItem
import java.time.*
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt

internal fun LocalDate.mojiShort() = "${monthValue}月${dayOfMonth}日"
internal fun LocalDate.mojiWeekday() = "一二三四五六日"[dayOfWeek.value-1].toString()
private fun LocalDate.startMonday(): LocalDate = minusDays(dayOfWeek.value - 1L)
internal fun Modifier.mojiSwipe(key: Any?, onEnd: (Float,Float) -> Unit) = pointerInput(key) {
    var dx = 0f
    var dy = 0f
    detectDragGestures(onDragStart = { dx = 0f; dy = 0f }, onDragEnd = {
        if (maxOf(abs(dx),abs(dy)) >= 32.dp.toPx()) onEnd(dx,dy)
    }) { change,delta -> dx += delta.x; dy += delta.y; change.consume() }
}

// The last segment can arrive only on UP. Once the touch leaves the slop
// area, a return to the starting point must still cancel the child's click.
internal class DayHeaderDrag(private val origin: Offset, private val slop: Float) {
    var claimed = false
        private set
    private var delta = Offset.Zero

    fun update(point: Offset) {
        val distance = point - origin
        val length = distance.getDistance()
        if (length > slop) claimed = true
        delta = if (length > slop) distance - distance * (slop / length) else Offset.Zero
    }

    val horizontal: Float get() = if (abs(delta.x) > 1.5f * abs(delta.y)) delta.x else 0f

    fun step(threshold: Float): Int? = when {
        horizontal < -threshold -> 1
        horizontal > threshold -> -1
        else -> null
    }
}

// Keep the original button under a quick second tap while the paper returns.
// A real new drag still belongs to the normal recognizer.
internal data class DayReturnTarget(val rect: Rect, val date: LocalDate?) {
    companion object {
        fun at(point: Offset, handle: Rect, cells: Map<LocalDate, Rect>): DayReturnTarget? {
            if (handle.contains(point)) return DayReturnTarget(handle, null)
            return cells.entries.firstOrNull { it.value.contains(point) }?.let { DayReturnTarget(it.value, it.key) }
        }
    }
}

private class DayPaperFrames {
    var root = Offset.Zero
    var column = Offset.Zero
    var handle = Rect.Zero
    var returning: DayReturnTarget? = null
}

internal class DayPaperDrag(private val touchSlop: Float) {
    var translation = Offset.Zero
        private set
    private var slop: Offset? = null
    val claimed: Boolean get() = slop != null
    val afterSlop: Offset get() = slop?.let { translation - it } ?: Offset.Zero

    fun moveBy(delta: Offset) {
        // Both endpoints are in the current local space, excluding movement of the paper.
        translation += delta
        if (!claimed) {
            val distance = translation.getDistance()
            // Deduct slop once, along the first crossing, even if the finger turns back.
            if (distance > touchSlop) slop = translation * (touchSlop / distance)
        }
    }

    fun monthStep(threshold: Float): Int? {
        val d = afterSlop
        if (abs(d.x) <= maxOf(abs(d.y), threshold)) return null
        return if (d.x < 0f) 1 else -1
    }

    fun expanded(travel: Float): Boolean? =
        if (travel > 0f && abs(translation.y) > travel / 3f) translation.y < 0f else null

    companion object {
        fun fraction(full: Boolean, vertical: Float, travel: Float): Float =
            if (travel > 0f) ((if (full) 1f else 0f) - vertical / travel).coerceIn(0f, 1f) else 0f
    }
}

// In a short window the agenda needs its own scroll viewport, above the
// floating tabs. Keep the grid visible as a drop target even in a six-week month.
internal class DayLandscape private constructor(width: Dp, private val height: Dp) {
    val hero = width * .26f
    val calendar = maxOf(236.dp, width * .41f)
    val travel = maxOf(1.dp, (height - 30.dp - 24.dp - 88.dp) / 2)
    fun rowHeight(rows: Int) = ((height - 30.dp - 48.dp - 24.dp) / rows).coerceIn(22.dp, 44.dp)

    companion object {
        fun forWindow(width: Dp, height: Dp): DayLandscape? =
            if (width > height && width >= 540.dp && height < 500.dp) DayLandscape(width, height) else null
    }
}

@Composable
private fun DayPaperLayout(
    modifier: Modifier,
    side: DayLandscape?,
    fraction: Float,
    calendar: @Composable () -> Unit,
    agenda: @Composable (Modifier) -> Unit,
) {
    if (side != null) {
        Row(modifier) {
            Box(Modifier.width(side.calendar).fillMaxHeight().clipToBounds()
                .padding(horizontal = 10.dp).offset(y = side.travel * (1f - fraction))) {
                calendar()
            }
            VerticalDivider(Modifier.padding(vertical = 14.dp), color = MaterialTheme.colorScheme.onSurface.copy(alpha = .12f))
            agenda(Modifier.weight(1f).fillMaxHeight().padding(horizontal = 14.dp).padding(top = 14.dp))
        }
    } else {
        Column(modifier.navigationButtonPaper(MaterialTheme.colorScheme.surface).padding(horizontal = 20.dp)) {
            calendar()
            HorizontalDivider(Modifier.padding(vertical = 8.dp), color = MaterialTheme.colorScheme.onSurface.copy(alpha = .12f))
            agenda(Modifier.weight(1f))
        }
    }
}

// Positions and sizes are in dp. Keep text line boxes (especially the large
// number) independent from their touch rectangles, including on short screens.
internal class DayHeroFrames(width: Float, height: Float, count: String) {
    val landscape = minOf(width * (380f / 1800f), height * .20f)
    private val target = 48f
    private val gap = 2f
    private val dateY = maxOf(1.5f * target + gap, height - landscape - 19f)
    private val columns = dateY < 3.5f * target + 3 * gap
    private val column = if (columns) width / 2 else width
    private val limit = column * .88f
    private val left = column / 2
    private val right = width - left
    private fun rect(x: Float, y: Float, w: Float, h: Float = target) =
        Rect(x - w / 2, y - h / 2, x + w / 2, y + h / 2)

    val title = rect(left, if (columns) dateY - target - gap else target / 2, limit)
    val all = rect(left, title.center.y + target + gap, minOf(limit, 144f))
    val date = rect(right, dateY, minOf(limit, 188f))
    private val top = if (columns) 0f else all.bottom + gap
    private val bottom = date.top - gap
    private val header = minOf(80f, height * .24f)
    private val inkHeight = if (count == "今天") 1.05f else .76f
    private val advance = count.length * if (count == "今天") 1f else .60f
    val font = minOf(
        when { count == "今天" -> 104f; count.length <= 2 -> 210f; count.length == 3 -> 150f; else -> 112f },
        maxOf(110f, (dateY - 14f - header) * 1.04f), (bottom - top) / inkHeight, limit / advance,
    )
    private val ink = maxOf(target, font * inkHeight)
    private val preferred = if (columns) bottom / 2 else (header + dateY - 14f) / 2
    private val center = minOf(bottom - ink / 2, maxOf(top + ink / 2, preferred))
    val value = rect(right, center, maxOf(target, font * advance), ink)
}

// Keep reading order independent of painting order and the two-column layout.
internal object DayHeroSemantics {
    val title = Modifier.semantics { traversalIndex = 0f }
    val all = Modifier.semantics { traversalIndex = 1f }

    // Applied after clickable, before the unbounded animation. Only the fixed
    // touch target is announced, never the incoming or outgoing glyphs.
    fun number(title: String, days: Int) = Modifier.clearAndSetSemantics {
        traversalIndex = 2f
        contentDescription = title + when {
            days == 0 -> "，今天"
            days > 0 -> "，还有 $days 天"
            else -> "，已经 ${abs(days)} 天"
        }
    }

    val date = Modifier.semantics { traversalIndex = 3f }
}

@Composable
internal fun MojiDaysScreen(vm: MojiViewModel, today: LocalDate, pulse: Int) {
    val snapshot by vm.snapshot.collectAsStateWithLifecycle()
    val countUp by vm.countUp.collectAsStateWithLifecycle()
    val revision by vm.settingsRevision.collectAsStateWithLifecycle()
    val model = remember(snapshot,today,countUp?.planId,revision) {
        MojiIndex(snapshot,today.atStartOfDay(ZoneId.systemDefault()).toInstant(),vm.carriesOver,countUp?.planId)
    }
    val events = model.dates.entries
    var eventId by rememberSaveable { mutableStateOf(events.firstOrNull()?.event?.id) }
    var chosen by rememberSaveable { mutableStateOf(events.firstOrNull()?.date ?: today) }
    var blank by rememberSaveable { mutableStateOf(events.isEmpty()) }
    var agendaDay by rememberSaveable { mutableStateOf<LocalDate?>(null) }
    var month by rememberSaveable { mutableStateOf(chosen.withDayOfMonth(1)) }
    val motion=LocalMojiMotion.current
    var visible by remember {mutableStateOf(!MojiEntrance.first("days") || motion!="full")}
    LaunchedEffect(Unit){visible=true}
    var pulling by remember {mutableFloatStateOf(0f)}
    var sliding by remember {mutableFloatStateOf(0f)}
    var dragging by remember {mutableStateOf(false)}
    var full by rememberSaveable { mutableStateOf(false) }
    var editing by remember { mutableStateOf(false) }
    var listing by remember { mutableStateOf(false) }
    var repeats by remember { mutableStateOf(false) }
    var adding by remember { mutableStateOf(false) }
    var plan by remember { mutableStateOf<CheckInItem?>(null) }
    var hover by remember { mutableStateOf<LocalDate?>(null) }
    val bounds = remember { mutableMapOf<LocalDate,Rect>() }
    val frames = remember { DayPaperFrames() }
    val scroll = rememberLazyListState()
    val event = events.firstOrNull { it.event.id == eventId }
    fun choose(day: LocalDate, id: String? = null, jump: Boolean = true) {
        chosen = day
        month = day.withDayOfMonth(1)
        eventId = id ?: events.firstOrNull { it.date == day }?.event?.id
        blank = false
        if (jump) agendaDay = day
    }
    fun browse(delta: Int) {
        val i = if (blank) events.size else events.indexOfFirst { it.event.id == eventId }
        val next = events.getOrNull((i + delta).coerceIn(0,events.size))
        if (next == null) { blank = true; eventId = null } else choose(next.date,next.event.id,false)
    }
    val request by vm.requestedDay.collectAsStateWithLifecycle()
    val requestedPlan by vm.requestedPlan.collectAsStateWithLifecycle()
    val requestedEvent by vm.requestedEvent.collectAsStateWithLifecycle()
    LaunchedEffect(request,requestedPlan,requestedEvent,snapshot) {
        requestedEvent?.let { id ->
            events.firstOrNull { it.event.id.equals(id, true) }?.let {
                choose(it.date, it.event.id)
                vm.requestedEvent.value = null
            }
        }
        request?.let { choose(it); vm.requestedDay.value = null }
        requestedPlan?.let { id ->
            snapshot.checkInItems.firstOrNull { it.id == id }?.let { plan = it; vm.requestedPlan.value = null }
        }
    }
    LaunchedEffect(events) {
        if (requestedEvent != null || request != null) return@LaunchedEffect
        if (event != null) {
            if (event.date != chosen) choose(event.date,event.event.id,agendaDay == chosen)
        } else if (eventId != null || blank) {
            val first = events.firstOrNull()
            if (first == null) { blank = true; eventId = null } else choose(first.date,first.event.id,false)
        }
    }
    LaunchedEffect(agendaDay) { scroll.scrollToItem(0) }
    var lastPulse by remember { mutableIntStateOf(pulse) }
    LaunchedEffect(pulse) {
        if (pulse != lastPulse) { lastPulse = pulse; full = false; agendaDay = null; scroll.scrollToItem(0) }
    }
    val repeatItems = remember(snapshot.checkInItems) {
        snapshot.checkInItems.filter { it.kind == "planned" && it.status == "planned" && it.isArchived != true && (it.repeatRule ?: "never") != "never" }
    }
    if (listing) {
        AllMojiDates(events, vm, { listing = false }, { e ->
            listing = false; full = false
            if (e == null) { blank = true; eventId = null; editing = true } else choose(e.date,e.event.id)
        })
    } else if (repeats) {
        BackHandler { repeats = false }
        LazyColumn(Modifier.fillMaxSize().navigationButtonPaper().padding(horizontal = 24.dp), contentPadding = PaddingValues(bottom = MojiBarInset.current)) {
            item { TextButton(onClick = { repeats = false }) { Text("‹ 回日子") } }
            item { Text("重复的事",style = MaterialTheme.typography.headlineMedium) }
            items(repeatItems,key = { it.id }) { p ->
                Text(p.title,Modifier.fillMaxWidth().clickable { repeats = false; plan = p }.padding(vertical = 15.dp))
            }
        }
    } else {
        BackHandler(enabled = full || agendaDay != null) { if (full) full = false else agendaDay = null }
        val n = event?.days ?: ChronoUnit.DAYS.between(today,chosen).toInt()
        val title = event?.event?.title ?: when { n == 0 -> "今天的事"; n > 0 -> "还有"; else -> "已经过去" }
        val count = if (n == 0) "今天" else abs(n).toString()
        val ink = MaterialTheme.colorScheme.onSurface
        val tint = if (n > 0 && event != null) mojiRed() else ink
        val chooseAgain by rememberUpdatedState<(LocalDate) -> Unit>({ choose(it) })
        BoxWithConstraints(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)
            .onGloballyPositioned { frames.root = it.positionInRoot() }
            .pointerInput(frames) {
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                    val target = frames.returning ?: return@awaitEachGesture
                    if (!target.rect.contains(down.position + frames.root)) return@awaitEachGesture
                    val up = waitForUpOrCancellation(pass = PointerEventPass.Initial) ?: return@awaitEachGesture
                    if ((up.position - down.position).getDistance() > viewConfiguration.touchSlop) return@awaitEachGesture
                    up.consume()
                    frames.returning = null
                    if (target.date == null) { full = !full; month = chosen.withDayOfMonth(1) }
                    else chooseAgain(target.date)
                }
            }, contentAlignment = Alignment.TopCenter) {
            val usable = maxHeight - MojiBarInset.current
            val side = DayLandscape.forWindow(maxWidth, usable)
            val split = side == null && maxWidth >= 720.dp && maxWidth > maxHeight
            val expanded = full || split
            val large = if (split || side != null) usable else minOf(usable*.5f,maxOf(176.dp,usable-276.dp))
            val travel = with(LocalDensity.current) { (side?.travel ?: (large - 52.dp)).toPx().coerceAtLeast(1f) }
            val duration=when(motion){"off"->0;"reduced"->135;else->300}
            val targetFraction = if (split) 0f else DayPaperDrag.fraction(full, pulling, travel)
            val settledFraction by animateFloatAsState(
                targetFraction, if (dragging) snap() else tween(duration), label = "月历高度"
            )
            val paperFraction = if (dragging) targetFraction else settledFraction
            val fraction = if (side == null) paperFraction else 0f
            SideEffect {
                if (dragging || duration == 0 || split || settledFraction == targetFraction) frames.returning = null
            }
            val hero=large-(large-52.dp)*fraction
            val pan by animateFloatAsState(if(motion=="full")sliding*.5f else 0f,tween(if(dragging)0 else duration),label="山水横移")
            val width = side?.hero ?: minOf(if (split) maxWidth * .5f else maxWidth,620.dp)
            val paperHeight = if (side != null) usable else if (split) maxHeight else maxHeight - hero
            val heroAlignment = if (side != null) Alignment.TopStart else if (split) Alignment.CenterStart else Alignment.TopCenter
            Box(Modifier.align(heroAlignment).width(width).height(hero).clipToBounds()
                .pointerInput(eventId, blank, events) {
                    awaitEachGesture {
                        // Observe UP before clickable, including a swipe with no MOVE past slop.
                        val down = awaitFirstDown(pass = PointerEventPass.Initial)
                        val drag = DayHeaderDrag(down.position, viewConfiguration.touchSlop)
                        try {
                            while (true) {
                                val changes = awaitPointerEvent(PointerEventPass.Initial).changes
                                if (changes.size != 1) {
                                    changes.forEach { it.consume() }
                                    break
                                }
                                val change = changes.first()
                                if (change.id != down.id || change.isConsumed) break
                                drag.update(change.position)
                                if (drag.claimed) {
                                    change.consume()
                                    if (!change.pressed) {
                                        drag.step(40.dp.toPx())?.let { browse(it) }
                                        break
                                    }
                                    dragging = true
                                    sliding = drag.horizontal
                                }
                                if (!change.pressed) break
                            }
                        } finally {
                            if (drag.claimed) {
                                dragging = false
                                sliding = 0f
                            }
                        }
                    }
                }.semantics {
                    isTraversalGroup = true
                    customActions = listOf(
                        CustomAccessibilityAction("上一个日子") { browse(-1); true },
                        CustomAccessibilityAction("下一个日子") { browse(1); true }
                    )
                },
                contentAlignment=Alignment.Center) {
                if(blank) Text("记一个日子",Modifier.clickable{editing=true}.padding(12.dp),fontSize=22.sp)
                else if (fraction > .83f) {
                    val compactScale = minOf(1f, 1.2f / LocalDensity.current.fontScale)
                    Row(Modifier.fillMaxWidth().padding(horizontal = 22.dp),
                        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                        Text(title, Modifier.weight(1f, fill = false).clickable { editing = true }.padding(vertical = 9.dp),
                            fontSize = (18 * compactScale).sp, fontWeight = FontWeight.SemiBold,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Spacer(Modifier.width(12.dp))
                        Text(if (n == 0) count else "$count 天", Modifier.clickable { full = false }
                            .padding(vertical = 9.dp).then(DayHeroSemantics.number(title, n)),
                            color = tint, fontSize = (20 * compactScale).sp, maxLines = 1)
                    }
                } else {
                    val frames = remember(width, large, count) { DayHeroFrames(width.value, large.value, count) }
                    val landscape = frames.landscape.dp
                    val captionScale = minOf(1f, 1.35f / LocalDensity.current.fontScale)
                    val fontSp = with(LocalDensity.current) { (frames.font * (1 - fraction) + 20f * fraction).dp.toSp() }
                    fun target(bounds: Rect, endX: Dp = 0.dp) = Modifier
                        .offset(x = (bounds.center.x.dp - width / 2) * (1 - fraction) + endX * fraction,
                                y = (bounds.center.y.dp - large / 2) * (1 - fraction))
                        .size(bounds.width.dp, bounds.height.dp)
                    Crossfade(chosen.monthValue,Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(landscape*2)
                        .alpha((1f-fraction)*.88f),animationSpec=tween(duration),label="一年"){monthValue->
                        Box(Modifier.fillMaxSize()){
                            for(delta in -1..1) if(delta==0 || pan!=0f) {
                                val m=(monthValue+delta+11)%12+1
                                InkAsset("InkYear"+m.toString().padStart(2,'0'),Modifier.fillMaxSize().graphicsLayer{translationX=delta*size.width+pan},
                                    ink,androidx.compose.ui.layout.ContentScale.FillBounds)
                            }
                        }
                    }
                    Box(target(frames.title, -width * .135f).clickable(enabled = fraction == 0f) { editing = true }
                        .then(DayHeroSemantics.title),
                        contentAlignment = Alignment.Center) {
                        Text(title, Modifier.offset(y = 4.dp * (1 - fraction)), fontSize = ((22 - 3 * fraction) * captionScale).sp,
                            fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    Box(target(frames.all).alpha(1 - fraction).clickable(enabled = fraction == 0f) { listing = true }
                        .then(DayHeroSemantics.all),
                        contentAlignment = Alignment.Center) {
                        Text("全部 ${events.size} 个 ›", Modifier.offset(y = (-6).dp),
                            fontSize = (14 * captionScale).sp, color = ink.copy(alpha = .78f))
                    }
                    Box(target(frames.date).alpha(1 - fraction).clickable(enabled = fraction == 0f) {
                        if (chosen == today && event == null) vm.openToday() else editing = true
                    }.then(DayHeroSemantics.date), contentAlignment = Alignment.Center) {
                        Text(if (event == null && chosen != today) "记成日子" else chosen.mojiShort() + if (n < 0) "起" else " 周" + chosen.mojiWeekday(),
                            color = ink.copy(alpha = .78f), fontSize = (14 * captionScale).sp)
                    }
                    // Measure the animated type at its natural height, but only the outer box receives taps.
                    Row(target(frames.value, width * .18f).clickable(enabled = fraction == 0f) { editing = true }
                        .then(DayHeroSemantics.number(title, n))
                        .wrapContentSize(unbounded = true), verticalAlignment = Alignment.CenterVertically) {
                        val value=if(visible)count else "0"
                        value.forEachIndexed { i,ch->
                            key(value.length-i) {
                                AnimatedContent(ch,transitionSpec={
                                    val ms=if(motion=="full")330 else 0
                                    (slideInVertically(tween(ms)){it}+fadeIn(tween(ms))) togetherWith (slideOutVertically(tween(ms)){-it}+fadeOut(tween(ms)))
                                },label="天数"){v-> Text(v.toString(),color=tint,fontSize=fontSp,lineHeight=fontSp,fontWeight=FontWeight.Medium,maxLines=1)}
                            }
                        }
                    }
                }
            }
            val paperAlignment = if (side != null) Alignment.TopEnd else if (split) Alignment.CenterEnd else Alignment.BottomCenter
            val monday = today.startMonday()
            val start = if (expanded) month.startMonday() else if (chosen in monday..monday.plusDays(13)) monday else chosen.startMonday()
            val rows = if (expanded) (month.dayOfWeek.value - 1 + month.lengthOfMonth() + 6)/7 else 2
            DayPaperLayout(
                Modifier.align(paperAlignment).width(if (side == null) width else maxWidth - width)
                    .height(paperHeight).clipToBounds().background(MaterialTheme.colorScheme.surface,
                        if (side != null) RoundedCornerShape(24.dp) else RoundedCornerShape(topStart = 24.dp,topEnd = 24.dp)),
                side, paperFraction, calendar = {
                val rowH = side?.rowHeight(rows) ?:
                    ((paperHeight - MojiBarInset.current - if (expanded) 204.dp else 156.dp) / rows).coerceIn(36.dp,44.dp)
                // Leave room for both digits and the selection ring, even at
                // the largest system text size. The agenda scales separately.
                val dayDiameter = minOf(28.dp, rowH - 8.dp)
                val dayTextSize = with(LocalDensity.current) {
                    minOf(15.sp.toDp(), dayDiameter * .68f).toSp()
                }
                Column(Modifier.onGloballyPositioned { frames.column = it.positionInRoot() }
                    .pointerInput(month, expanded, split, travel) {
                        awaitEachGesture {
                            val down = awaitFirstDown(pass = PointerEventPass.Initial)
                            val drag = DayPaperDrag(viewConfiguration.touchSlop)
                            val origin = DayReturnTarget.at(down.position + frames.column, frames.handle, bounds)
                            try {
                                while (true) {
                                    val changes = awaitPointerEvent(PointerEventPass.Initial).changes
                                    if (changes.size != 1) {
                                        changes.forEach { it.consume() }
                                        break
                                    }
                                    val change = changes.first()
                                    if (change.id != down.id || change.isConsumed) break
                                    // UP can be the first event past slop. Account for it before
                                    // either decision and before the date button handles a tap.
                                    drag.moveBy(change.position - change.previousPosition)
                                    if (!drag.claimed) {
                                        if (!change.pressed) break
                                        continue
                                    }
                                    change.consume()
                                    frames.returning = null
                                    if (!change.pressed) {
                                        val step = if (expanded) drag.monthStep(32.dp.toPx()) else null
                                        if (step != null) month = month.plusMonths(step.toLong())
                                        else if (!split) {
                                            val next = drag.expanded(travel)
                                            if (next != null) full = next
                                            else if (pulling != 0f) frames.returning = origin
                                        }
                                        break
                                    }
                                    dragging = true
                                    val d = drag.translation
                                    if (!split && (pulling != 0f || abs(d.y) > abs(d.x))) pulling = d.y
                                }
                            } finally {
                                if (drag.claimed) {
                                    pulling = 0f
                                    dragging = false
                                }
                            }
                        }
                    }) {
                    if (!split) Box(Modifier.fillMaxWidth().height(30.dp)
                        .onGloballyPositioned { frames.handle = it.boundsInRoot() }.semantics { contentDescription = if (full) "收回月历" else "展开整月" }
                        .clickable { full = !full; month = chosen.withDayOfMonth(1) },contentAlignment = Alignment.Center) {
                        Box(Modifier.size(36.dp,4.dp).background(ink.copy(alpha=.3f),CircleShape))
                    }
                    if (expanded) Row(Modifier.fillMaxWidth().then(if (side != null) Modifier.height(48.dp) else Modifier),
                        verticalAlignment = Alignment.CenterVertically) {
                        Text("${month.year}年${month.monthValue}月",Modifier.weight(1f),fontWeight = FontWeight.SemiBold,
                            maxLines = 1, fontSize = if (side == null) TextUnit.Unspecified
                                else with(LocalDensity.current) { minOf(16.sp.toDp(), 18.dp).toSp() })
                        TextButton(onClick = { choose(today) }) { Text("今天") }
                        Text("‹",Modifier.clickable { month = month.minusMonths(1) }.padding(11.dp),fontSize=20.sp)
                        Text("›",Modifier.clickable { month = month.plusMonths(1) }.padding(11.dp),fontSize=20.sp)
                    }
                    Row { for (ch in "一二三四五六日") Box(Modifier.weight(1f).height(24.dp),contentAlignment = Alignment.Center) {
                        Text(ch.toString(),fontSize = 12.sp,color = ink.copy(alpha = .75f))
                    } }
                    repeat(rows) { r -> Row {
                        repeat(7) { col ->
                            val d = start.plusDays((r*7+col).toLong())
                            val e = events.firstOrNull { it.date == d }
                            val tasks = if (d < today) 0 else model.agenda.pendingCounts[d] ?: 0
                            val color = when {
                                d > today && e != null -> mojiRed()
                                d < today || expanded && d.month != month.month -> ink.copy(alpha = .72f)
                                else -> ink
                            }
                            val marked = !blank && d == chosen
                            DisposableEffect(d) { onDispose { bounds.remove(d) } }
                            Column(Modifier.weight(1f).height(rowH).onGloballyPositioned { bounds[d] = it.boundsInRoot() }
                                .clickable { choose(d) }.semantics {
                                    contentDescription = d.mojiShort()+" 周"+d.mojiWeekday()+" "+e?.event?.title.orEmpty()+"，$tasks 件"
                                    this.selected = marked
                                },horizontalAlignment = Alignment.CenterHorizontally,verticalArrangement = Arrangement.Center) {
                                Box(Modifier.size(dayDiameter)
                                    .then(if(marked && d >= today) Modifier.border(1.dp,color,CircleShape) else Modifier)
                                    .background(if(hover==d) ink.copy(alpha=.17f) else Color.Transparent,CircleShape),
                                    contentAlignment = Alignment.Center) {
                                    Text(d.dayOfMonth.toString(),color=color,fontWeight=if(d==today) FontWeight.Bold else FontWeight.Normal,
                                        fontSize=dayTextSize, lineHeight=dayTextSize * 1.2f, maxLines=1, softWrap=false)
                                }
                                Spacer(Modifier.height(3.dp))
                                Row(Modifier.height(5.dp),horizontalArrangement=Arrangement.spacedBy(2.dp)) {
                                    repeat(tasks.coerceAtMost(3)) { Box(Modifier.size(4.dp).border(0.7.dp,ink,CircleShape)) }
                                }
                            }
                        }
                    } }
                }
            }) { viewport ->
                val inset = if (side == null) MojiBarInset.current else 0.dp
                LazyColumn(viewport, state = scroll, contentPadding = PaddingValues(bottom = inset + 24.dp)) {
                    fun plans(entries: List<CheckInItem>) {
                        items(entries,key={ it.id }) { p ->
                            var pos by remember { mutableStateOf(Offset.Zero) }
                            val stamp = model.taskLabel(p)
                            Row(Modifier.fillMaxWidth().heightIn(min=44.dp).onGloballyPositioned { pos = it.positionInRoot() }
                                .pointerInput(p.id,start,rows) {
                                    var finger = Offset.Zero
                                    detectDragGesturesAfterLongPress(onDragStart = { finger = pos+it },
                                        onDragCancel = { hover = null },onDragEnd = {
                                            val day = hover
                                            hover = null
                                            if (day != null && day >= today && !vm.isBeingFocused(p.id)) {
                                                vm.quickUpdatePlan(p.id,PlanQuickChange.Date(day)) { choose(day) }
                                            }
                                        }) { change,delta ->
                                            finger += delta
                                            hover = bounds.entries.firstOrNull { it.key >= today && it.value.contains(finger) }?.key
                                            change.consume()
                                        }
                                }.clickable { plan = p },verticalAlignment=Alignment.CenterVertically) {
                                Box(Modifier.size(17.dp).border(1.dp,ink,CircleShape))
                                Text(p.title,Modifier.weight(1f).padding(horizontal=10.dp),fontSize=17.sp)
                                Text(stamp,fontSize=13.sp,color=ink.copy(alpha=.77f))
                            }
                        }
                    }
                    val day = agendaDay
                    if (day != null) {
                        item { Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically) {
                            Text(day.mojiShort()+" 周"+day.mojiWeekday(),Modifier.weight(1f),fontWeight=FontWeight.SemiBold)
                            TextButton(onClick={ agendaDay=null }) { Text("接下来 ›") }
                        } }
                        if (day == today) item { TextButton(onClick=vm::openToday) { Text("${model.tasks.size} 件，在写那边 ›") } }
                        else if (day > today) {
                            model.future.firstOrNull { it.date == day }?.let { plans(model.ordered(it)) }
                            item { TextButton(onClick={ adding=true }) { Text("给这天添一件") } }
                        } else item { Text("这一天已经过去",fontSize=14.sp) }
                    } else item { Text("接下来",fontSize=14.sp,color=ink.copy(alpha=.78f)) }
                    for (group in model.future) if (group.date != day) {
                        item(key=group.date.toString()) {
                            val d=group.date
                            val name=if (d==today.plusDays(1)) "明天" else d.mojiShort()+" 周"+d.mojiWeekday()
                            Text("$name    ${group.count} 件",Modifier.padding(top=14.dp,bottom=5.dp),fontWeight=FontWeight.SemiBold)
                        }
                        plans(model.ordered(group))
                    }
                    item { TextButton(onClick={ repeats=true }) { Text("重复的事 ${repeatItems.size} 件 ›") } }
                }
            }
        }
    }
    if (editing) CountdownEditorScreenDialog(event?.event,vm,initialDate = if(blank) null else chosen,
        onCreated = { e -> choose(Instant.parse(e.targetDate).atZone(ZoneId.systemDefault()).toLocalDate(),e.id,false) }) { editing=false }
    if (plan != null || adding) PlanEditorScreenDialog(plan,agendaDay ?: chosen,vm) { plan=null; adding=false }
}

@Composable
private fun AllMojiDates(entries: List<MojiDates.Entry>, vm: MojiViewModel, back: () -> Unit, select: (MojiDates.Entry?) -> Unit) {
    BackHandler(onBack=back)
    val sorted = remember(entries) { entries.sortedBy { it.event.sortOrder ?: Int.MAX_VALUE } }
    var order by remember(sorted) { mutableStateOf(sorted) }
    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).navigationButtonPaper().padding(horizontal=23.dp)) {
        Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically) {
            Text("所有日子",Modifier.weight(1f),style=MaterialTheme.typography.headlineMedium)
            TextButton(onClick=back) { Text("回日子") }
        }
        LazyColumn(contentPadding = PaddingValues(bottom = MojiBarInset.current)) {
            items(order,key={ it.event.id }) { e ->
                val name = e.event.title
                Row(Modifier.fillMaxWidth().heightIn(min=62.dp),verticalAlignment=Alignment.CenterVertically) {
                    Column(Modifier.weight(1f).clickable { select(e) }) {
                        Text(name,fontSize=18.sp,fontWeight=FontWeight.SemiBold)
                        val date = "${e.date.year}年" + e.date.mojiShort() + (if(e.days<0) "起" else "")
                        Text(date + if(e.event.isPinned) "　置顶" else "",fontSize=13.sp,color=MaterialTheme.colorScheme.onSurface.copy(alpha=.74f))
                    }
                    Text(if(e.days==0) "今天" else "${abs(e.days)} 天",fontSize=20.sp,color=if(e.days>0) mojiRed() else MaterialTheme.colorScheme.onSurface)
                    Text("≡",Modifier.padding(start=8.dp).semantics { contentDescription="按住拖动，调整$name 的顺序" }
                        .pointerInput(e.event.id,sorted) {
                            var distance = 0f
                            val step = 62.dp.toPx()
                            detectDragGestures(onDragStart={distance=0f},onDragEnd={vm.reorderCountdowns(order.map { it.event.id })},
                                onDragCancel={ order=sorted }) { change,delta ->
                                change.consume(); distance += delta.y
                                val from = order.indexOf(e)
                                val to = (from + (distance / step).roundToInt()).coerceIn(0,order.lastIndex)
                                if(from>=0 && to!=from) {
                                    order=order.toMutableList().apply { add(to,removeAt(from)) }
                                    distance -= (to-from)*step
                                }
                            }
                        }.padding(12.dp),fontSize=20.sp)
                }
                HorizontalDivider(color=MaterialTheme.colorScheme.onSurface.copy(alpha=.12f))
            }
            item { TextButton(onClick={select(null)}) { Text("记一个日子") } }
        }
    }
}
