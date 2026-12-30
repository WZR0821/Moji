package com.raydon.moji.android

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.layout.*
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.raydon.moji.android.data.MojiHistory
import com.raydon.moji.android.data.MojiIndex
import com.raydon.moji.core.CheckInItem
import com.raydon.moji.core.TimeRecord
import java.time.*
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlin.math.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

private class TimeInk {
    var ring by mutableStateOf(Offset.Zero)
    var bar by mutableStateOf(Offset.Zero)
    var origin by mutableStateOf(Offset.Zero)
    var finish by mutableIntStateOf(0)
    var stamp by mutableIntStateOf(0)
    var active by mutableStateOf(false)
}
private val LocalTimeInk=staticCompositionLocalOf {TimeInk()}

@Composable
internal fun MojiTimeScreen(
    vm: MojiViewModel, today: LocalDate, pulse: Int, unread: Boolean, aloneState: MutableState<Boolean>,
    onRead: () -> Unit, settings: @Composable (() -> Unit) -> Unit,
) {
    val state by vm.snapshot.collectAsStateWithLifecycle()
    val motion=LocalMojiMotion.current
    val ink=remember {TimeInk()}
    val revision by vm.settingsRevision.collectAsStateWithLifecycle()
    val focus by vm.showFocus.collectAsStateWithLifecycle()
    val zone = ZoneId.systemDefault()
    val monday = workflowWeek(today)
    val history = remember(state,today,zone) { MojiHistory(state,today.atStartOfDay(zone).toInstant(),zone) }
    val choices = remember(state,today,revision,zone) {
        MojiIndex(state,today.atStartOfDay(zone).toInstant(),vm.carriesOver).tasks.filter { it.status == "planned" }
    }
    var limit by rememberSaveable { mutableIntStateOf(13) }
    var expanded by rememberSaveable { mutableStateOf<LocalDate?>(null) }
    var review by rememberSaveable { mutableStateOf<LocalDate?>(null) }
    var openWeek by rememberSaveable { mutableStateOf<LocalDate?>(null) }
    val count = maxOf(openWeek?.let { ChronoUnit.WEEKS.between(it,monday).toInt()+1 } ?: 0, if (unread) 2 else 1, ChronoUnit.WEEKS.between(history.firstWeek,monday).toInt() + 1)
    var reviewPage by rememberSaveable { mutableStateOf("trend") }
    fun toggleReview(start: LocalDate) {
        expanded = null
        openWeek = if (openWeek == start) null else start
    }
    var editDay by rememberSaveable { mutableStateOf<LocalDate?>(null) }
    var recordId by rememberSaveable { mutableStateOf<String?>(null) }
    var preferences by rememberSaveable { mutableStateOf(false) }
    var alone by aloneState
    val list = rememberLazyListState()
    val scope = rememberCoroutineScope()
    val mark by rememberUpdatedState(onRead)
    var headerHeight by remember(monday) { mutableIntStateOf(0) }
    val topPadding = with(androidx.compose.ui.platform.LocalDensity.current) { 18.dp.roundToPx() }
    val insetPx = with(androidx.compose.ui.platform.LocalDensity.current) { MojiBarInset.current.roundToPx() }
    BackHandler(alone) { alone = false }
    LaunchedEffect(pulse, focus) {
        if (focus) vm.showFocus.value = false
        list.scrollToItem(0)
    }
    LaunchedEffect(unread,monday,alone,insetPx,topPadding) {
        if (unread && !alone) {
            snapshotFlow {
                val layout = list.layoutInfo
                layout.visibleItemsInfo.any {
                    it.key == "week1" && it.offset + it.size > layout.viewportStartOffset &&
                        headerHeight > 0 && it.offset + headerHeight + topPadding < layout.viewportEndOffset - insetPx
                }
            }.first { it }
            mark()
            if(motion=="full")ink.stamp++
        }
    }

    var countBefore by remember {mutableIntStateOf(state.records.size)}
    LaunchedEffect(state.records.size){
        if(state.records.size>countBefore && editDay==null && ink.active && motion=="full"){
            ink.active=false;alone=false;ink.finish++
        }
        countBefore=state.records.size
    }
    BoxWithConstraints(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).onGloballyPositioned{ink.origin=it.positionInRoot()}, contentAlignment = Alignment.TopCenter) {
        val wide = maxWidth >= 700.dp && maxWidth > maxHeight && !alone
        val target by vm.reviewTarget.collectAsStateWithLifecycle()
        LaunchedEffect(target) {
            val day=target ?: return@LaunchedEffect
            alone=false
            if(vm.reviewWeek.value) { expanded=null;openWeek=workflowWeek(day) }
            else { openWeek=null;expanded=day }
            if (vm.reviewWeek.value || workflowWeek(day) >= history.firstWeek) {
                val n=ChronoUnit.WEEKS.between(workflowWeek(day),monday).toInt().coerceAtLeast(0)
                limit=max(limit,n+1)
                withFrameNanos { }
                list.scrollToItem(n+if(wide)0 else 1)
            }
            vm.reviewWeek.value=false;vm.reviewTarget.value=null
        }
        val pane = minOf(620.dp, if (wide) maxWidth / 2 else maxWidth)
        val height = maxHeight - MojiBarInset.current
        val clock: @Composable () -> Unit = {
            MojiClock(vm,choices,pane,height,alone,{ alone = it },{ preferences = true })
        }
        CompositionLocalProvider(LocalTimeInk provides ink) {
        Row(Modifier.fillMaxHeight()) {
            if (wide) Column(Modifier.width(pane).verticalScroll(rememberScrollState())
                .padding(bottom = MojiBarInset.current)) { clock() }
            LazyColumn(Modifier.width(pane).fillMaxHeight(), state = list, contentPadding = PaddingValues(bottom = MojiBarInset.current)) {
                if (!wide) item("clock") { clock() }
                if (!alone) {
                    items(count = min(count,limit),key = { "week$it" }) { n ->
                        val start = monday.minusWeeks(n.toLong())
                        val data = remember(history,start) { history.week(start) }
                        Column(Modifier.fillMaxWidth().padding(horizontal = 22.dp, vertical = 12.dp)) {
                            MojiWeek(data,today,n == 0,unread,expanded,
                                measureHeader = { if (n == 1) headerHeight = it },
                                review = { toggleReview(start) },
                                previous = { scope.launch { if(motion=="full")list.animateScrollToItem(if(wide)1 else 2) else list.scrollToItem(if(wide)1 else 2) } },
                                choose = { openWeek = null; expanded = if (it == expanded) null else it })
                            Row(Modifier.fillMaxWidth().heightIn(min=44.dp).clickable { toggleReview(start) },
                                verticalAlignment=Alignment.CenterVertically) {
                                val gray=MaterialTheme.colorScheme.onSurface.copy(alpha=.74f)
                                if (n > 0) Text(String.format(Locale.ROOT,"专注 %d:%02d   划掉 %d 件",
                                    data.seconds/3600, data.seconds/60%60, data.count), Modifier.weight(1f),fontSize=13.sp,color=gray)
                                else Spacer(Modifier.weight(1f))
                                Text(if (openWeek == start) "收起" else "周回顾 ›",fontSize=13.sp,color=gray)
                            }
                            if (openWeek == start) WeekReviewRows(vm,start,data,history.week(start.minusWeeks(1))) {
                                reviewPage = it
                                review = start
                            }
                            data.days.firstOrNull { it.date == expanded }?.let { day ->
                                DayDetails(day) { record -> recordId = record?.id; editDay = day.date }
                            }
                            data.days.filter { it.date <= today && it.date.dayOfMonth == it.date.lengthOfMonth() }.forEach { day ->
                                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable {
                                    reviewPage = "monthly"; review = day.date
                                }, verticalAlignment = Alignment.CenterVertically) {
                                    Text("${day.date.monthValue} 月总结",Modifier.weight(1f))
                                    Text("›")
                                }
                            }
                            Spacer(Modifier.height(12.dp))
                            HorizontalDivider()
                        }
                    }
                    if (limit < count) item("more") {
                        LaunchedEffect(limit) { limit = min(count, limit + 13) }
                        Spacer(Modifier.height(44.dp))
                    }
                }
            }
        }
        }
        if(ink.finish>0 && motion=="full"){
            val t=remember(ink.finish){Animatable(0f)}
            LaunchedEffect(t) {
                t.animateTo(1f,tween(900,easing=LinearEasing))
                ink.finish=0
            }
            Box(Modifier.fillMaxSize().pointerInput(t){detectTapGestures{ink.finish=0}}){
                val u=(t.value/.8f).coerceAtMost(1f)
                if(u<1 && ink.bar!=Offset.Zero) InkAsset("InkBrushTip",Modifier.width(15.dp).height((18+44*sin(PI*u)).dp).graphicsLayer {
                    translationX=ink.ring.x-ink.origin.x+(ink.bar.x-ink.ring.x)*u*(2-u)-size.width/2
                    translationY=ink.ring.y-ink.origin.y+(ink.bar.y-ink.ring.y)*u*u-size.height/2
                })
            }
        }
    }
    if (preferences) settings { preferences = false }
    review?.let { anchor ->
        ReviewSecondaryDialog(reviewPage,vm,anchor) { review = null }
    }
    editDay?.let { day ->
        val record = state.records.firstOrNull { it.id == recordId }
        if (recordId == null || record != null) RecordEditorScreenDialog(record,vm,day) { editDay = null }
        else LaunchedEffect(recordId) { editDay = null }
    }
}

@Composable
private fun DayDetails(day: MojiHistory.Day, edit: (TimeRecord?) -> Unit) {
    val fmt = remember { DateTimeFormatter.ofPattern("H:mm").withZone(ZoneId.systemDefault()) }
    Row(Modifier.fillMaxWidth(),verticalAlignment = Alignment.CenterVertically) {
        Text(day.date.mojiShort(),Modifier.weight(1f),fontWeight = FontWeight.SemiBold)
        TextButton(onClick = { edit(null) }) { Text("补记") }
    }
    day.records.forEach { r ->
        val range = if (r.scheduleKind == "allDay") "全天" else
            "${fmt.format(Instant.parse(r.startDate))}–${fmt.format(Instant.parse(r.endDate))}"
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable { edit(r) }, verticalAlignment = Alignment.CenterVertically) {
            Text(range,fontSize = 14.sp)
            Text(r.title,Modifier.weight(1f).padding(horizontal = 10.dp),maxLines = 2,overflow = TextOverflow.Ellipsis)
            Text("›")
        }
    }
    if (day.records.isEmpty()) Text("这天还没记时间",color = MaterialTheme.colorScheme.onSurfaceVariant)
    if (day.completed.isNotEmpty()) {
        Text("划掉 ${day.completed.size} 件",Modifier.padding(top = 12.dp),color = MaterialTheme.colorScheme.onSurfaceVariant)
        day.completed.forEach { Text(it.title,Modifier.padding(vertical = 5.dp)) }
    }
}

@Composable
private fun MojiWeek(
    data: MojiHistory.Period, today: LocalDate, current: Boolean, unread: Boolean,
    expanded: LocalDate?, measureHeader: (Int) -> Unit, review: () -> Unit, previous: () -> Unit, choose: (LocalDate) -> Unit,
) {
    val a = data.days.first().date
    val b = data.days.last().date
    val year = if (a.year != today.year) "${a.year}年" else ""
    val date = if (current) "这一周" else year + a.mojiShort() + " — " +
        if (a.month == b.month) "${b.dayOfMonth}日" else b.mojiShort()
    val ink = MaterialTheme.colorScheme.onSurface
    val high = max(60L,data.days.maxOf { it.seconds })
    val height = if (current) 94.dp else 47.dp
    val marks=LocalTimeInk.current
    val motion=LocalMojiMotion.current
    val stamp=if(!current && a==workflowWeek(today).minusWeeks(1))marks.stamp else 0
    val pulse=if(current)marks.finish else 0
    val pressure=remember {Animatable(1f)}
    val bars=remember {Animatable(1f)}
    val fresh=remember {Animatable(1f)}
    LaunchedEffect(pulse,motion){
        if(pulse!=0 && motion=="full"){
            fresh.snapTo(.65f);delay(675);fresh.animateTo(1f,tween(220))
        } else fresh.snapTo(1f)
    }
    LaunchedEffect(stamp,motion) {
        if(stamp!=0 && motion=="full"){
            bars.snapTo(0f);pressure.snapTo(1.6f)
            bars.animateTo(1f,tween(760,easing=LinearEasing))
            pressure.animateTo(.85f,tween(220))
            pressure.animateTo(1f,tween(185))
            marks.stamp=0
        } else { bars.snapTo(1f);pressure.snapTo(1f) }
    }
    val seal:@Composable ()->Unit={
        val red=mojiRed()
        Box(Modifier.size(22.dp).graphicsLayer{scaleX=pressure.value;scaleY=pressure.value;alpha=if(pressure.value>1.35f)0f else 1f},contentAlignment=Alignment.Center) {
            InkAsset("InkSeal",Modifier.fillMaxSize(),red)
            InkAsset("InkSealGrain",Modifier.fillMaxSize(),red.copy(alpha=.21f))
            InkAsset("InkSealBi",Modifier.size(18.dp),red)
        }
    }
    Row(Modifier.fillMaxWidth().onSizeChanged { measureHeader(it.height) },verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).heightIn(min = 48.dp).clickable(onClickLabel = "打开周回顾", onClick = review),
            verticalAlignment = Alignment.CenterVertically) {
            Text(date,Modifier.weight(1f),fontWeight = FontWeight.Medium,fontSize = if (current) 18.sp else 15.sp)
            if (!current) seal()
            else if (!unread) Text(String.format(Locale.ROOT,"专注 %d:%02d   划掉 %d 件",
                data.seconds / 3600,data.seconds / 60 % 60,data.count), fontSize = 12.sp)
        }
        if (current && unread) Row(Modifier.heightIn(min = 48.dp).clickable(onClick = previous),
            verticalAlignment = Alignment.CenterVertically) {
            Text("上周 ›  ")
            seal()
        }
    }
    Row(Modifier.fillMaxWidth(),verticalAlignment = Alignment.Bottom) {
        data.days.forEachIndexed {i,day ->
            val future = day.date > today
            val picked = expanded == day.date
            val label = "${day.date.mojiShort()}，周${day.date.mojiWeekday()}，专注 ${day.seconds/60} 分钟，划掉 ${day.completed.size} 件"
            Column(Modifier.weight(1f).background(ink.copy(alpha = if (picked) .08f else 0f),RoundedCornerShape(6.dp))
                .clickable(enabled = !future) { choose(day.date) }.semantics {
                    contentDescription = label; selected = picked
                }.padding(vertical = 6.dp),horizontalAlignment = Alignment.CenterHorizontally) {
                Box(Modifier.height(height).onGloballyPositioned {
                    if(day.date==today)marks.bar=it.positionInRoot()+Offset(it.size.width/2f,0f)
                },contentAlignment = Alignment.BottomCenter) {
                    if(!future && day.seconds>0) InkAsset("InkBar"+(i%4+1),
                        Modifier.width(if(current)17.dp else 13.dp).height(maxOf(6.dp,height*(day.seconds.toFloat()/high)))
                            .graphicsLayer {
                                transformOrigin=TransformOrigin(.5f,1f)
                                scaleY=((bars.value*760-i*70)/340).coerceIn(0f,1f)*(if(day.date==today)fresh.value else 1f)
                            },ink,ContentScale.FillBounds)
                    Box(Modifier.size(24.dp,1.dp).background(ink.copy(alpha = if (future) .28f else .52f)))
                }
                Spacer(Modifier.height(6.dp))
                val strokes = if (future) 0 else day.strokes
                Box(Modifier.size(33.dp,16.dp)) {
                    repeat(strokes){n->
                        val x=if(strokes<=5)9.5f else n/5*18+.5f
                        val pos=when(n%5){
                            0->Triple(7f,2f,12);1->Triple(7f,8f,12);2->Triple(10f,7f,6)
                            3->Triple(2f,10.5f,7);else->Triple(7f,14f,14)
                        }
                        InkAsset("InkTally",Modifier.offset((x+pos.first-pos.third/2f).dp,(pos.second-1.3f).dp)
                            .size(pos.third.dp,2.6.dp).rotate(if(n%5==1 || n%5==3)90f else 0f),ink,ContentScale.FillBounds)
                    }
                }
                Spacer(Modifier.height(6.dp))
                Text(if (future) " " else if (day.date == today) "今天" else day.date.mojiWeekday(),fontSize = 12.sp,
                    fontWeight = if (day.date == today) FontWeight.Bold else FontWeight.Normal)
            }
        }
    }
}

@Composable
private fun MojiClock(
    vm: MojiViewModel, choices: List<CheckInItem>, width: Dp, height: Dp, alone: Boolean,
    isolate: (Boolean) -> Unit, settings: () -> Unit,
) {
    val timer by vm.pomodoro.collectAsStateWithLifecycle()
    val watch by vm.countUp.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val prefs = remember(context) { context.getSharedPreferences("moji.time",0) }
    var up by remember { mutableStateOf(prefs.getBoolean("up",false)) }
    var choose by remember { mutableStateOf(false) }
    var setup by rememberSaveable { mutableStateOf(false) }
    var ending by rememberSaveable { mutableStateOf(false) }
    val handoff = timer.pendingNextPhase
    val running = watch?.running ?: timer.running
    val active = watch != null || (handoff == null && (timer.running || timer.accumulatedSeconds > 0 ||
        timer.remainingSeconds < timer.phaseDurationSeconds))
    val editable = !active && handoff == null
    val countingUp = watch != null || (up && editable && timer.phase == "focus")
    val title = watch?.title ?: when (timer.phase) {
        "shortBreak" -> "短休息"
        "longBreak" -> "长休息"
        else -> if (timer.linkedPlanId.isBlank()) "专注" else timer.title
    }
    val action = when {
        running -> "停一下"
        active -> "继续"
        handoff == "shortBreak" -> "开始短休息"
        handoff == "longBreak" -> "开始长休息"
        handoff == "focus" -> "开始专注"
        else -> "开始"
    }
    fun toggle() {
        when {
            watch?.running == true -> vm.pauseCountUp()
            watch != null -> vm.resumeCountUp()
            countingUp -> vm.startCountUp(timer.linkedPlanId.ifBlank { null })
            timer.running -> vm.pausePomodoro()
            else -> vm.startPomodoro()
        }
    }
    LaunchedEffect(running) { if (!running && alone) isolate(false) }
    Column(Modifier.fillMaxWidth().heightIn(min = if (alone) height else 0.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        if (!alone) Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp),verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f)) {
                Text(title + (if (editable && timer.phase == "focus") "  ⌄" else ""),
                    Modifier.clickable(enabled = editable && timer.phase == "focus") { choose = true }.padding(9.dp,14.dp),
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                DropdownMenu(expanded = choose,onDismissRequest = { choose = false }) {
                    DropdownMenuItem(text = { Text("不选，直接专注") }, onClick = { vm.linkPomodoro(null); choose = false })
                    choices.forEach { item ->
                        DropdownMenuItem(text = { Text(item.title) }, onClick = { vm.linkPomodoro(item); choose = false })
                    }
                }
            }
            TextButton(onClick = settings) { Text("设置",color = MaterialTheme.colorScheme.onSurface) }
        }
        val short = !alone && height < 420.dp
        val normal = minOf(380.dp, width * .7f, height * .5f).coerceAtLeast(180.dp)
        val size = if (short) minOf(normal, height - 170.dp).coerceAtLeast(120.dp) else normal
        Spacer(Modifier.height(if (short) 3.dp else 14.dp))
        ClockDial(vm,size,editable && !countingUp,countingUp,active,running,action) {
            if (running) isolate(!alone) else toggle()
        }
        Spacer(Modifier.height(if (short) 3.dp else 22.dp))
        if (alone) Text(title)
        else {
            TextButton(onClick = { setup = true }) {
                Text(if (countingUp) "正着数  ⌄" else "倒着数 · ${timer.phaseDurationSeconds/60} 分 · 休息 ${vm.shortBreakMinutes} 分  ⌄",
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Spacer(Modifier.height(if (short) 4.dp else 8.dp))
            if (androidx.compose.ui.platform.LocalDensity.current.fontScale > 1.5f && width < 380.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    FloatingTimeAction(action, ::toggle)
                    if (!editable) FloatingTimeAction("结束") { ending = true }
                }
            } else {
                Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    FloatingTimeAction(action, ::toggle)
                    if (!editable) FloatingTimeAction("结束") { ending = true }
                }
            }
        }
    }
    if (ending) AlertDialog(onDismissRequest = { ending = false },title = { Text("结束这次计时？") },
        confirmButton = {
            val save = watch != null || (timer.phase == "focus" && handoff == null)
            TextButton(onClick = {
                if (watch != null) vm.finishCountUp() else vm.finishPomodoro(save)
                ending = false
            }) { Text(if (save) "结束并记录" else "结束") }
        }, dismissButton = {
            Row {
                if (watch == null && timer.phase == "focus" && handoff == null) {
                    TextButton(onClick = { vm.finishPomodoro(false); ending = false }) { Text("不记录") }
                }
                TextButton(onClick = { ending = false }) { Text("取消") }
            }
        })
    if (setup) Dialog(onDismissRequest = { setup = false },
        properties = DialogProperties(usePlatformDefaultWidth = false,decorFitsSystemWindows = false)) {
        MojiScreen {
            Column(Modifier.fillMaxSize()) {
                MojiSheetBar("计时","","完成",{ setup = false },{ setup = false })
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) {
                    listOf(false,true).forEach { value ->
                        FilterChip(selected = up == value,enabled = editable,onClick = {
                            up = value
                            prefs.edit().putBoolean("up",value).apply()
                            if (value && timer.phase != "focus") vm.selectPomodoroPhase("focus")
                        }, label = { Text(if (value) "正着数" else "倒着数") },
                            modifier = Modifier.padding(horizontal = 6.dp),
                            colors = FilterChipDefaults.filterChipColors(
                                selectedContainerColor = MaterialTheme.colorScheme.onSurface.copy(
                                    alpha = if (LocalPaperSettings.current.contrast) .22f else .12f
                                )
                            )
                        )
                    }
                }
                if (!up) Row(Modifier.fillMaxWidth(),horizontalArrangement = Arrangement.Center) {
                    listOf("focus" to "专注","shortBreak" to "短休息","longBreak" to "长休息").forEach { (id,name) ->
                        if (id != "longBreak" || vm.longBreakEnabled) {
                            TextButton(enabled = editable, onClick = { vm.selectPomodoroPhase(id) }) {
                                Text(name,fontWeight = if (timer.phase == id) FontWeight.Bold else FontWeight.Normal)
                            }
                        }
                    }
                }
                Box(Modifier.weight(1f)) { PomodoroSettingsPage(vm) }
            }
        }
    }
}

@Composable
private fun FloatingTimeAction(label: String, action: () -> Unit) {
    val ink = MaterialTheme.colorScheme.onSurface
    MojiPaperControl {
        Box(Modifier.clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = action)
            .heightIn(min = 51.dp).padding(horizontal = 20.dp, vertical = 8.dp),
            contentAlignment = Alignment.Center) {
            Text(label, fontSize = 17.sp, color = ink)
        }
    }
}

@Composable
private fun ClockDial(
    vm: MojiViewModel, diameter: Dp, editable: Boolean, up: Boolean, active: Boolean, running: Boolean,
    action: String, center: () -> Unit,
) {
    val timer by vm.pomodoro.collectAsStateWithLifecycle()
    val watch by vm.countUp.collectAsStateWithLifecycle()
    fun currentSeconds() = if (up) watch?.seconds(Instant.now()) ?: 0L else vm.remainingSeconds(timer).toLong()
    val seconds by produceState(currentSeconds(),timer,watch,up) {
        do {
            value = currentSeconds()
            if (!running) break
            delay(1000)
        } while (true)
    }
    val ink = MaterialTheme.colorScheme.onSurface
    val haptics = LocalHapticFeedback.current
    val minutes = timer.phaseDurationSeconds / 60
    val maximum = when (timer.phase) { "shortBreak" -> 30; "longBreak" -> 60; else -> 120 }
    var draft by remember(timer.phase,minutes,editable) { mutableStateOf<Int?>(null) }
    val positions=LocalTimeInk.current
    val motion=LocalMojiMotion.current
    val trace=remember {Animatable(if(MojiEntrance.first("time") && motion=="full")0f else 1f)}
    LaunchedEffect(motion){if(motion=="full") trace.animateTo(1f,tween(340)) else trace.snapTo(1f)}
    LaunchedEffect(active) {if(active)positions.active=true}
    var angleAt by remember {mutableFloatStateOf(0f)}
    val displayed = draft?.times(60L) ?: seconds
    val fraction = if (!active || up) 1f else (seconds.toFloat()/max(1,timer.phaseDurationSeconds)).coerceIn(0f,1f)
    val ring = if (!editable) Modifier else Modifier
        .semantics {
            contentDescription = "计时分钟"
            progressBarRangeInfo = ProgressBarRangeInfo(minutes.toFloat(),1f..maximum.toFloat(),maximum-2)
            setProgress { value -> vm.setPhaseMinutes(timer.phase,value.roundToInt(),announce=false); true }
        }
        .pointerInput(timer.phase,minutes,maximum) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false)
                val origin = Offset(size.width / 2f,size.height / 2f)
                if (abs((down.position-origin).getDistance()-size.width / 2f) > 26.dp.toPx()) return@awaitEachGesture
                fun theta(p: Offset) = atan2(p.y - origin.y,p.x - origin.x)
                var angle = theta(down.position)
                var value = minutes.toFloat()
                var dragged = false
                try {
                    while (true) {
                        val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                        if (change.isConsumed) break
                        if (!change.pressed) {
                            if (dragged && value.roundToInt() > 0) vm.setPhaseMinutes(timer.phase,value.roundToInt(),announce=false)
                            break
                        }
                        if (!dragged && (change.position-down.position).getDistance() < 8.dp.toPx()) continue
                        dragged = true
                        change.consume()
                        val next = theta(change.position)
                        val delta = next - angle
                        angle = next;angleAt=next
                        value = (value + atan2(sin(delta),cos(delta)) * 30f / PI.toFloat()).coerceIn(0f,maximum.toFloat())
                        val new = value.roundToInt()
                        if (new != draft && new % 5 == 0 && vm.hapticsEnabled) {
                            haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        }
                        draft = new
                    }
                } finally { draft = null }
            }
        }
    Box(Modifier.size(diameter),contentAlignment = Alignment.Center) {
        Box(Modifier.fillMaxSize().then(ring).onGloballyPositioned{
            positions.ring=it.positionInRoot()+Offset(it.size.width/2f,it.size.height*.96f)
        },contentAlignment=Alignment.Center) {
            InkAsset("InkTimerRingV2",Modifier.fillMaxSize(),ink.copy(alpha=.12f))
            InkAsset("InkTimerRingV2",Modifier.fillMaxSize().drawWithContent {
                val pivot = Offset(size.width / 2f, size.height / 2f)
                val arcBounds = androidx.compose.ui.geometry.Rect(center = pivot, radius = size.width)
                val path = Path().apply {
                    moveTo(pivot.x, pivot.y)
                    arcTo(arcBounds, -90f, 359.999f * fraction * trace.value, false)
                    close()
                }
                clipPath(path) { this@drawWithContent.drawContent() }
            },ink)
            if(draft!=null) InkAsset("InkBrushTip",Modifier.size(22.dp).graphicsLayer{
                translationX=cos(angleAt)*diameter.toPx()*.461f;translationY=sin(angleAt)*diameter.toPx()*.461f
            })
        }
        Box(Modifier.size(diameter * .72f).clickable(onClickLabel = if (running) "切换全屏计时" else action, onClick = center),
            contentAlignment = Alignment.Center) {
            val text = String.format(Locale.ROOT,"%02d:%02d",displayed/60,displayed%60)
            val clockSize = with(LocalDensity.current) { min(58f,diameter.value * 1.05f / text.length).dp.toSp() }
            Text(text,style=LocalTextStyle.current.copy(fontFeatureSettings="tnum"),fontWeight=FontWeight.Light,
                fontSize=clockSize,lineHeight=clockSize,maxLines=1)
        }
    }
}

@Composable
private fun WeekReviewRows(vm: MojiViewModel, start: LocalDate, data: MojiHistory.Period,
                           previous: MojiHistory.Period, show: (String) -> Unit) {
    val snapshot by vm.snapshot.collectAsStateWithLifecycle()
    val letters = com.raydon.moji.android.ai.AIWeeklyLetterState.shared
    val received by letters.letters.collectAsStateWithLifecycle()
    val hidden by letters.dismissedWeek.collectAsStateWithLifecycle()
    val ai = com.raydon.moji.android.ai.AISettingsStore.shared
    val settings by ai.settings.collectAsStateWithLifecycle()
    val key = start.toString()
    val weekLetter = if (rememberAIReady() && settings.weeklyLetter && hidden != key)
        received.firstOrNull { it.week == key }?.body else null
    val goals = snapshot.weeklyGoals.filter { it.weekStart == key }
    val goal = goals.firstOrNull { it.category == null }
    fun clock(m: Number) = String.format(Locale.ROOT,"%d:%02d", m.toLong()/60, m.toLong()%60)
    val progress = workflowSummary(snapshot, start)
    val goalText = when {
        goal?.targetMinutes != null -> clock(progress.actualMinutes) + " / " + clock(requireNotNull(goal.targetMinutes))
        goal?.targetCount != null -> "${progress.completed.size} / ${goal.targetCount} 件"
        goals.isNotEmpty() -> "${goals.size} 个目标"
        else -> "设置目标"
    }
    val best = data.days.maxByOrNull { it.seconds }
    val delta = data.seconds/60 - previous.seconds/60
    val compare = if (delta == 0L) "和前一周一样" else "比前一周" + (if (delta > 0) "多" else "少") + "了 ${abs(delta)} 分钟"
    val trend = if (best == null || best.seconds == 0L) "这周还没有专注记录。" else
        "周${best.date.mojiWeekday()}专注最久，${clock(best.seconds/60)}。本周$compare。"
    val focus = snapshot.weeklyReflections.firstOrNull { it.weekStart == key }?.nextFocus.orEmpty()
    @Composable fun entry(route: String, title: String, label: String, preview: String? = null) {
        Column(Modifier.fillMaxWidth().heightIn(min=46.dp).clickable { show(route) }.padding(vertical=13.dp)) {
            Row(verticalAlignment=Alignment.CenterVertically) {
                Text(title, Modifier.weight(1f),fontSize=15.sp,fontWeight=FontWeight.SemiBold)
                Text("$label  ›",fontSize=13.sp,color=MaterialTheme.colorScheme.onSurface.copy(alpha=.74f))
            }
            if (!preview.isNullOrBlank()) Text(preview, Modifier.padding(top=7.dp),fontSize=16.sp,lineHeight=25.sp,
                maxLines=3,overflow=TextOverflow.Ellipsis)
        }
    }
    entry("trend","每日趋势","",trend)
    HorizontalDivider()
    entry("goals","周目标",goalText)
    HorizontalDivider()
    entry("letter","给自己的信","往期来信",weekLetter)
    HorizontalDivider()
    entry("draft","下周草稿",if(focus.isEmpty()) "写个开头" else "查看",focus)
}
