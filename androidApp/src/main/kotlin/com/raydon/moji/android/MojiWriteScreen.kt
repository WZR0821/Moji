@file:OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class, androidx.compose.foundation.layout.ExperimentalLayoutApi::class)

package com.raydon.moji.android

import android.speech.RecognizerIntent
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.focus.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.input.pointer.*
import androidx.compose.ui.layout.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.raydon.moji.android.ai.*
import com.raydon.moji.android.data.*
import com.raydon.moji.core.*
import java.time.*
import java.util.Locale
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.*

private fun MemoItem.article() = mode == "checklist" || '\n' in content || (title.isNotBlank() && content.isNotBlank()) || content.length>80
internal fun MemoItem.writingTitle() = title.ifBlank { content.substringBefore('\n').take(120).ifBlank { checklistItems.firstOrNull()?.text ?: "清单" } }
private fun String.localDay() = Instant.parse(this).atZone(ZoneId.systemDefault()).toLocalDate()
private data class WritingUndo(val memo:String?=null,val plan:RemovedPlan?=null)

private data class WashedLine(val id:String,val title:String,val at:Offset,val undo:Boolean=false)
private class WriteInk(val first:Boolean){
    val rows=mutableMapOf<String,Offset>()
    var opened by mutableStateOf<String?>(null)
    var openedBounds: androidx.compose.ui.geometry.Rect? = null
    var source=Offset.Zero
    var origin=Offset.Zero
    var enter by mutableStateOf(first)
    var wash by mutableStateOf<WashedLine?>(null)
    var restoreId by mutableStateOf<String?>(null)
    var flight by mutableStateOf<WriteBatch?>(null)
    var anchor by mutableFloatStateOf(.5f)
    var height=1f
    fun erase(id:String,title:String){
        val point=rows[id] ?: return
        wash=WashedLine(id,title,point-origin)
    }
    fun focus(id:String){
        anchor=(((rows[id] ?: source).y-origin.y)/max(1f,height)).coerceIn(0f,1f)
    }
}
private val LocalWriteInk=staticCompositionLocalOf {WriteInk(false)}

@Composable
internal fun MojiWriteScreen(vm:MojiViewModel,today:LocalDate,pulse:Int) {
    val motion=LocalMojiMotion.current
    val inkState=remember {WriteInk(MojiEntrance.first("write") && motion=="full")}
    LaunchedEffect(inkState.enter){if(inkState.enter){delay(350);inkState.enter=false}}
    val state by vm.snapshot.collectAsStateWithLifecycle()
    val watch by vm.countUp.collectAsStateWithLifecycle()
    val hidden by vm.pendingMemoDeletions.collectAsStateWithLifecycle()
    val revision by vm.settingsRevision.collectAsStateWithLifecycle()
    val index = remember(state,today,hidden,revision,watch) {
        MojiIndex(state,Instant.now(),vm.carriesOver,watch?.planId,hidden=hidden)
    }
    val context=LocalContext.current
    val focus=LocalFocusManager.current
    val list=rememberLazyListState()
    LaunchedEffect(list) {
        snapshotFlow { list.isScrollInProgress }.collect { if (it) inkState.opened = null }
    }
    val scope=rememberCoroutineScope()
    val prefs=remember { context.getSharedPreferences("moji.entry",0) }
    val request by vm.writeTarget.collectAsStateWithLifecycle()
    val saving by vm.writing.collectAsStateWithLifecycle()
    val receipt by vm.receipt.collectAsStateWithLifecycle()
    val failure by vm.memoFailure.collectAsStateWithLifecycle()
    val say by vm.sayRequested.collectAsStateWithLifecycle()
    val shares by vm.shareRequests.collectAsStateWithLifecycle()
    var draft by remember { mutableStateOf(MojiWriting(text=prefs.getString("draft","").orEmpty(),preference=vm.todayEntryKind=="todo")) }
    var limit by rememberSaveable { mutableIntStateOf(30) }
    var all by rememberSaveable { mutableStateOf(false) }
    var folded by rememberSaveable { mutableStateOf(false) }
    var selected by remember { mutableStateOf<Set<String>?>(null) }
    var editing by rememberSaveable { mutableStateOf<String?>(null) }
    var article by remember { mutableStateOf<MemoItem?>(null) }
    var find by rememberSaveable { mutableStateOf(false) }
    var page by remember { mutableStateOf("") }
    var shared by remember { mutableStateOf<ShareInboxItem?>(null) }
    var undo by remember { mutableStateOf<WritingUndo?>(null) }
    var recent by remember { mutableStateOf<String?>(null) }
    var destination by remember { mutableStateOf<LocalDate?>(null) }
    var destinationNonce by remember { mutableIntStateOf(0) }
    var expanded by remember { mutableStateOf(false) }
    var stayed by remember { mutableStateOf(false) }
    var writing by remember { mutableStateOf(false) }
    var pendingId by remember { mutableStateOf<String?>(null) }
    val input=remember { FocusRequester() }
    val notes=remember(index,limit) { index.noteRows(limit=limit) }
    val info=remember(draft,today,revision) { draft.suggestion(draft.lines.firstOrNull().orEmpty(),ZonedDateTime.now(),vm.defaultCategory) }
    val task=draft.asTask(info)
    val ime=WindowInsets.isImeVisible
    val inset=if(ime) 0.dp else MojiBarInset.current
    val density=LocalDensity.current
    val half=with(density){ (LocalConfiguration.current.screenHeightDp.dp/2).toPx() }
    val contrast = LocalPaperSettings.current.contrast
    val lifecycle=androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    val phase by lifecycle.currentStateFlow.collectAsState()
    fun close() {
        val id=editing
        editing=null
        if(id!=null && state.memos.any{it.id==id}) vm.finishMemoEditing(id)
    }
    fun open(id:String) {
        focus.clearFocus()
        val ids=selected
        if(ids!=null) {selected=if(id in ids) ids-id else ids+id;return}
        val previous=editing;close()
        if(previous!=id) editing=id
    }
    fun toggleKind() {
        vm.todayEntryKind=if(task) "jot" else "todo"
        draft=draft.copy(preference=!task,forcePlan=!task,checklist=false)
    }
    fun submit() {
        if(!saving && draft.text.isNotBlank()) {
            val category=vm.defaultCategory
            vm.writeBatch(draft.batch(ZonedDateTime.now(),category,vm.historyMinutes(category) ?: 25))
        }
    }
    fun date(day:LocalDate,plan:String?=null,event:String?=null) {
        vm.requestedDay.value=day;vm.requestedPlan.value=plan;vm.requestedEvent.value=event;vm.openMoments()
    }
    fun accept(target:WriteTarget) {
        close();focus.clearFocus()
        when(target.kind) {
            "plan" -> state.checkInItems.find { it.id==target.id }?.let { p ->
                when(index.home(p)) {
                    MojiHome.DAYS -> date(p.scheduledStart.localDay(),p.id)
                    MojiHome.TIME -> {vm.reviewTarget.value=(p.completedAt?:p.scheduledStart).localDay();vm.openReview()}
                    MojiHome.WRITE -> if(p.isArchived==true) page="edit/"+p.id else {
                        all=true;folded=true;editing=p.id;pendingId=p.id
                    }
                }
            }
            "memo" -> state.memos.find{it.id==target.id}?.let { m ->
                if(m.article() || (m.isPinned && m !in index.pinned.take(3))) article=m
                else { limit=max(limit,index.notes.indexOf(m)+5);editing=m.id;pendingId=m.id }
            }
            "memos" -> pendingId="notes"
            "search" -> find=true
            "template" -> page="template"
            "event" -> index.dates.entries.find{it.event.id==target.id}?.let { date(it.date,event=it.event.id) }
            "time","week" -> { vm.reviewTarget.value=LocalDate.parse(target.id);vm.reviewWeek.value=target.kind=="week";vm.openReview() }
        }
    }
    val launcher=rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        result.data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()?.let { draft=draft.copy(text=draft.text+it) }
    }
    fun speak() {
        if(speechAvailable(context)) runCatching { launcher.launch(speechIntent()) }.onFailure { vm.message.value="未能打开语音识别" }
        else vm.message.value="这台设备未启用语音识别"
    }
    LaunchedEffect(say) { if(say) { vm.sayRequested.value=false;list.scrollToItem(0);input.requestFocus();speak() } }
    LaunchedEffect(shares,phase) {
        if(phase!=androidx.lifecycle.Lifecycle.State.RESUMED || page.isNotEmpty()) return@LaunchedEffect
        val items=kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            ShareInbox.of(context).items()
        }
        if(AISettingsStore.shared.isReady) items.firstOrNull()?.let { shared=it;page="import" }
        else {
            val proactive=AIProactiveStore.shared
            proactive.shareToIntroduce(items.map{it.id})?.let {proactive.markShareIntroduced(it);AIIntro.open(forShare=true)}
        }
    }
    val currentEditing by rememberUpdatedState(editing)
    val currentDraft by rememberUpdatedState(draft)
    val activeMemo by rememberUpdatedState(state.memos.any{it.id==editing})
    val currentArticle by rememberUpdatedState(article)
    DisposableEffect(Unit) {
        onDispose {
            if(activeMemo)currentEditing?.let {vm.finishMemoEditing(it)}
            currentArticle?.let {vm.finishMemoEditing(it.id)}
            prefs.edit().putString("draft",currentDraft.text).apply()
        }
    }
    LaunchedEffect(draft.text,phase) {
        if(phase==androidx.lifecycle.Lifecycle.State.RESUMED) delay(300)
        prefs.edit().putString("draft",draft.text).apply()
    }
    LaunchedEffect(failure) { failure?.let {vm.message.value=it} }
    var known by remember {mutableStateOf(hidden)}
    LaunchedEffect(hidden) {
        (hidden-known).firstOrNull()?.let {id->
            undo=WritingUndo(memo=id)
            inkState.erase(id,state.memos.find{it.id==id}?.writingTitle().orEmpty())
        };known=hidden
    }
    LaunchedEffect(undo) { if(undo!=null){delay(5000);undo=null} }
    LaunchedEffect(destination,destinationNonce) { if(destination!=null){delay(2600);destination=null} }
    LaunchedEffect(recent) { if(recent!=null){delay(490);recent=null} }
    LaunchedEffect(request,state) {
        val target=request ?: return@LaunchedEffect
        if(target.kind=="plan" && state.checkInItems.none {it.id==target.id}) return@LaunchedEffect
        if(target.kind=="memo" && state.memos.none {it.id==target.id}) return@LaunchedEffect
        vm.writeTarget.value=null;accept(target)
    }
    LaunchedEffect(receipt,index) {
        val batch=receipt ?: return@LaunchedEffect
        if(!batch.exists(state)) return@LaunchedEffect
        vm.receipt.value=null
        if(page=="template") page="" else {
            if(draft.checklist) article=batch.notes.firstOrNull()
            draft=MojiWriting(preference=vm.todayEntryKind=="todo")
            prefs.edit().remove("draft").apply()
            expanded=false;stayed=false
        }
        destinationNonce++
        destination=batch.plans.map {it.scheduledStart.localDay()}.filter{it>today}.minOrNull()
        if(destination!=null && motion=="full") inkState.flight=batch
        if(index.expandsToday(batch.ids)) {
            all=true
            pendingId=index.tasks.drop(5).first{it.id in batch.ids}.id
        }
        recent=pendingId ?: index.tasks.firstOrNull{it.id in batch.ids}?.id ?: batch.notes.firstOrNull()?.id
    }
    val tasks=if(all) index.tasks else index.shownTasks
    val rows=tasks+if(folded) index.foldedTasks else emptyList()
    LaunchedEffect(pulse) { if(pulse>0) list.scrollToItem(0) }
    LaunchedEffect(pendingId,rows.size,notes.size) {
        val id=pendingId ?: return@LaunchedEffect
        withFrameNanos { }
        val taskIndex=rows.indexOfFirst{it.id==id}
        val memoIndex=notes.indexOfFirst{it.memo.id==id}
        val header=2+rows.size+1+1
        val at=when {
            id=="notes" -> header
            taskIndex>=0 -> 2+taskIndex+if(taskIndex>=tasks.size) 1 else 0
            memoIndex>=0 -> header+1+memoIndex
            else -> return@LaunchedEffect
        }
        list.scrollToItem(at,-with(density){66.dp.roundToPx()})
        pendingId=null
    }
    val keyboard=LocalSoftwareKeyboardController.current
    var resumeKeyboard by remember { mutableStateOf(false) }
    fun showEntryDialog(name: String) {
        // In landscape the IME can cover the dialog's actions while the
        // window changes. Ask it to leave before handing off focus.
        resumeKeyboard = writing && ime
        if (resumeKeyboard) keyboard?.hide()
        page = name
    }
    if (resumeKeyboard && page.isEmpty() && LocalWindowInfo.current.isWindowFocused) {
        LaunchedEffect(Unit) {
            if (writing) keyboard?.show()
            resumeKeyboard = false
        }
    }
    fun newChecklist() {
        if(draft.text.isBlank()) {
            val now=Instant.now().toString();focus.clearFocus()
            article=MemoItem(newId(),mode="checklist",createdAt=now,updatedAt=now)
        } else {draft=draft.copy(checklist=true);submit()}
    }
    val leading: @Composable (Boolean) -> Unit = { toolbar ->
        Box(Modifier.size(if (toolbar) 44.dp else 36.dp,46.dp).clickable {toggleKind()}.semantics {contentDescription=if(task)"改为随手记" else "改为要做的事"},contentAlignment=Alignment.Center) {
            WritingMark(task,0)
        }
    }
    val chip:@Composable ()->Unit = {
        if(draft.lines.isNotEmpty()) {
            val d=info.day?:today
            val day=when(d) { today -> "今天";today.plusDays(1)->"明天";else-> if(d.isAfter(today) && d<today.plusDays(7)) "周"+d.mojiWeekday() else d.mojiShort() }
            val clock=if(info.scheduleKind=="exactTime") String.format(Locale.ROOT," %d:%02d",info.hour,info.minute) else ""
            Row(verticalAlignment=Alignment.CenterVertically) {
                DestinationChip(if(task) "放到"+day+clock+(if(d>today)"，在日子里" else "")+" ⌄" else "记成随手记 ⌄") { showEntryDialog("destination") }
                if(draft.lines.size>1) TextButton(onClick={draft=draft.copy(combine=!draft.combine)}) {Text(if(draft.combine)"合成一条" else "记成 ${draft.lines.size} 条")}
            }
        } else destination?.let { d ->
            DestinationChip("已放到 ${d.mojiShort()} · 去看", sent = true) { destination=null; date(d) }
        }
    }
    val field:@Composable (Modifier)->Unit={mod->
        BasicTextField(draft.text,{ value ->
            if(!saving) {
                if(!expanded && value==draft.text+"\n") submit()
                else draft=if(value.isEmpty()) MojiWriting(preference=vm.todayEntryKind=="todo") else draft.copy(text=value)
            }
        },mod.focusRequester(input).onFocusChanged { writing=it.isFocused;if(writing) close() }
            .onSizeChanged {if(!expanded && !stayed && it.height>half && draft.text.isNotBlank()) expanded=true},
            textStyle=TextStyle(color=MaterialTheme.colorScheme.onSurface,fontSize=21.sp,lineHeight=30.sp),
            cursorBrush=SolidColor(MaterialTheme.colorScheme.onSurface),
            keyboardOptions=KeyboardOptions(imeAction=if(expanded) ImeAction.Default else ImeAction.Done),
            keyboardActions=KeyboardActions(onDone={submit()}),
            decorationBox={ body -> Box { if(draft.text.isBlank()) Text("写点什么",fontSize=21.sp,color=MaterialTheme.colorScheme.onSurface.copy(alpha=.64f));body() } })
    }


    @Composable fun planRow(p:CheckInItem) {
        val action=index.leadingAction(p)
        val label=when(action) {MojiIndex.RowAction.RESTORE->"放回";MojiIndex.RowAction.TODAY->"今天做";else->"明天"}
        fun perform() {
            close()
            when(action) {
                MojiIndex.RowAction.RESTORE->vm.togglePlan(p.id)
                MojiIndex.RowAction.TODAY->{all=true;vm.resolveHeldPlan(p.id,PlanAgenda.Decision.Today)}
                else->vm.quickUpdatePlan(p.id,PlanQuickChange.Date(today.plusDays(1))) {}
            }
        }
        fun remove(){close();vm.removeForWriting(p.id){inkState.erase(p.id,p.title);undo=WritingUndo(plan=it)}}
        if(editing!=p.id || selected!=null) WritingLine(p.id,p.title,"",index.taskLabel(p),true,p.status=="completed",0,selected?.contains(p.id),
            label,{open(p.id)},{if(selected!=null) open(p.id) else {close();vm.togglePlan(p.id)}},{perform()},{remove()},recent==p.id,vm.hapticsEnabled)
        else {
            Row(Modifier.fillMaxWidth()) {
                Box(Modifier.size(26.dp,46.dp).clickable {close(); vm.togglePlan(p.id)}.semantics {
                    contentDescription=if(p.status=="completed") "放回" else "划掉"
                },contentAlignment=Alignment.Center) { WritingMark(true,p.id.hashCode()) }
                InlinePlan(vm,p,index.taskLabel(p))
            }
            Row(Modifier.padding(start=26.dp).horizontalScroll(rememberScrollState())) {
                if(p.status=="planned") Action("计时"){
                    close()
                    if(watch==null && state.activeSession==null && !vm.pomodoro.value.hasActiveFocus()) {
                        if(context.getSharedPreferences("moji.time",0).getBoolean("up",false)) vm.startCountUp(p.id)
                        else {vm.focusOn(p);vm.startPomodoro()}
                    }
                    vm.openFocus()
                }
                Action(label){ perform() }
                var menu by remember {mutableStateOf(false)}
                Box {
                    Action("更多"){menu=true}
                    DropdownMenu(menu,{menu=false}) {
                        fun route(name:String){menu=false;close();page=name+"/"+p.id}
                        DropdownMenuItem({Text("详细编辑")},{route("edit")})
                        DropdownMenuItem({Text("拆成步骤")},{menu=false;aiEntry {route("split")}})
                        DropdownMenuItem({Text("复制")},{route("copy")})
                        DropdownMenuItem({Text("存为模板")},{menu=false;vm.saveTemplate(p.id)})
                        DropdownMenuItem({Text("多选")},{menu=false;close();selected=setOf(p.id)})
                        if(action==MojiIndex.RowAction.TOMORROW) DropdownMenuItem({Text("归档")},{menu=false;close();vm.batchPlans(setOf(p.id),archived=true)})
                    }
                }
                Action("删除",true){remove()}
                Action("收起"){close()}
            }
        }
    }
    @Composable fun memoRow(row:MojiIndex.NoteRow) {
        val m=row.memo
        fun pin(){close();vm.toggleMemoPin(m.id)}
        fun enter(){if(m.article()) {focus.clearFocus();close();article=m} else open(m.id)}
        fun remove(){editing=null;vm.requestMemoDeletion(m.id)}
        if(editing!=m.id) WritingLine(m.id,m.writingTitle(),if(m.article()) row.detail else "",row.label,false,false,if(contrast) 0 else row.depth,
            null,if(m.isPinned) "取消留着" else "留着",{enter()},{enter()},{pin()},{remove()},recent==m.id,vm.hapticsEnabled)
        else {
            val title=remember {m.title.isNotEmpty()}
            var text by remember { mutableStateOf(if(title)m.title else m.content) }
            fun copy()=if(title)m.copy(title=text) else m.copy(content=text)
            Row(Modifier.fillMaxWidth()) {
                Box(Modifier.size(26.dp,46.dp).clickable {close()}.semantics { contentDescription="收起" },
                    contentAlignment=Alignment.Center) { WritingMark(false,m.id.hashCode()) }
                WritingColumns(row.label,Modifier.weight(1f).padding(start=10.dp),editing=true) {
                    WritingText(text,{ text=it;vm.editMemo(copy()) },"随手记",Modifier.fillMaxWidth())
                }
            }
            Row(Modifier.padding(start=26.dp).horizontalScroll(rememberScrollState())) {
                Action(if(m.isPinned)"取消留着" else "留着"){pin()}
                Action("整页"){close();article=copy()}
                Action("转计划"){close();page="convert/"+m.id}
                Action("删除",true){remove()}
                Action("收起"){close()}
            }
        }
    }
    val ink=MaterialTheme.colorScheme.onSurface
    val paper=MaterialTheme.colorScheme.background
    val counts=listOfNotNull(index.finished.size.takeIf{it>0}?.let{"划掉 $it"},index.held.size.takeIf{it>0}?.let{"搁着 $it"}).joinToString(" · ")
    val workflow by vm.workflowUndo.collectAsStateWithLifecycle()
    val dateText=remember(today) {TodayDateText.line(today, TodayDateText.lunarDay(System.currentTimeMillis())).replace("星期","周")}
    CompositionLocalProvider(LocalWriteInk provides inkState){
    Box(Modifier.fillMaxSize().background(paper).imePadding().pointerInput(inkState) {
        awaitEachGesture {
            val down = awaitFirstDown(false, PointerEventPass.Initial)
            if (inkState.openedBounds?.contains(down.position + inkState.origin) != true) inkState.opened = null
        }
    }.onGloballyPositioned{
        inkState.origin=it.positionInRoot();inkState.height=it.size.height.toFloat()
    },contentAlignment=Alignment.TopCenter){
        val hasTools = undo != null || selected != null || (writing && ime)
        val listPaper = rememberPaperBackdrop(hasTools)
        var toolsHeight by remember { mutableIntStateOf(0) }
        val toolsInset = if (hasTools) with(density) { toolsHeight.toDp() } else 0.dp
        BoxWithConstraints(Modifier.widthIn(max=620.dp).fillMaxSize()) {
            // A landscape IME may leave only 155dp. Share the rule's space
            // with the row margins and keep the chip above the tool buttons.
            val compactEntry = writing && ime && maxHeight < 192.dp
            val reserved = if (compactEntry) toolsInset else 0.dp
            LazyColumn(Modifier.fillMaxSize().padding(bottom = reserved).recordPaper(listPaper),state=list,
                contentPadding=PaddingValues(start=26.dp,end=26.dp,top=if (compactEntry) 0.dp else 12.dp,
                    bottom=24.dp+inset+toolsInset-reserved)) {
                item("input") {
                    Column(Modifier.padding(bottom=10.dp)) {
                        Box {
                            Row(Modifier.padding(bottom = if (compactEntry) 0.dp else 9.dp)
                                .heightIn(min=48.dp).onGloballyPositioned{inkState.source=it.positionInRoot()},verticalAlignment=Alignment.CenterVertically){
                                leading(false)
                                if(!expanded) field(Modifier.weight(1f)) else Spacer(Modifier.weight(1f))
                                if(draft.text.isNotEmpty()) Action("记下"){submit()}
                            }
                            InkAsset("InkRule",Modifier.align(Alignment.BottomCenter)
                                .offset(y = if (compactEntry) 4.dp else 0.dp).fillMaxWidth().height(9.dp),
                                ink.copy(alpha=.72f),androidx.compose.ui.layout.ContentScale.FillBounds)
                        }
                        chip()
                    }
                }
                item("today") {
                    Column(Modifier.fillMaxWidth().heightIn(min=44.dp),verticalArrangement=Arrangement.Center) {
                        val stacked = density.fontScale > 1.15f || LocalConfiguration.current.screenWidthDp < 360
                        Row(verticalAlignment=Alignment.CenterVertically) {
                            Text("今天",fontSize=17.sp,fontWeight=FontWeight.SemiBold)
                            if (!stacked) Text(dateText,Modifier.weight(1f).padding(horizontal=7.dp),fontSize=13.sp,color=ink.copy(alpha=.73f))
                            if (!stacked && counts.isNotEmpty()) Text(counts,Modifier.clickable {close();folded=!folded}.padding(vertical=12.dp),fontSize=13.sp,color=ink.copy(alpha=.73f))
                        }
                        if (stacked) {
                            Text(dateText,fontSize=13.sp,color=ink.copy(alpha=.73f))
                            if(counts.isNotEmpty()) Text(counts,Modifier.clickable {close();folded=!folded}.padding(vertical=10.dp),fontSize=13.sp,color=ink.copy(alpha=.73f))
                        }
                    }
                }
                items(tasks,key={it.id}) {p-> Column{planRow(p)} }
                item("expand") {
                    if(index.extraTasks>0) Box(Modifier.padding(start=26.dp)) {Action(if(all)"收起" else "还有 ${index.extraTasks} 件"){close();all=!all}}
                }
                if(folded) items(index.foldedTasks,key={it.id}) {p-> Column{planRow(p)} }
                item("summary") {
                    Column{
                        state.activeSession?.let { session ->
                            Action("结束「${session.title}」的计时"){ vm.stopLegacySession() }
                        }
                        WritingSummary(vm)
                        if(workflow!=null) Action("撤销整理"){vm.undoWorkflow()}
                        Spacer(Modifier.height(31.dp))
                    }
                }
                stickyHeader(key="notes") {
                    Row(Modifier.fillMaxWidth().background(paper).padding(bottom=8.dp).heightIn(min=44.dp),verticalAlignment=Alignment.CenterVertically){
                        Text("记下的",Modifier.weight(1f),fontSize=17.sp,fontWeight=FontWeight.SemiBold)
                        Text("找",Modifier.clickable {focus.clearFocus();close();find=true}.padding(start=24.dp,top=11.dp,bottom=11.dp),fontSize=16.sp,fontWeight=FontWeight.SemiBold)
                    }
                }
                items(notes,key={it.memo.id}) {row->
                    Column{memoRow(row)}
                    if(row.memo.id==notes.last().memo.id && notes.size==limit) LaunchedEffect(limit){limit+=30}
                }
            }
            if (hasTools) Column(
                Modifier.align(Alignment.BottomCenter).padding(bottom = inset)
                    .onSizeChanged { toolsHeight = it.height }.padding(horizontal = 12.dp, vertical = if (compactEntry) 0.dp else 4.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                undo?.let { u ->
                    WritingTools(listPaper, 48.dp) {
                        Text("已删除", Modifier.weight(1f).padding(start = 8.dp))
                        ToolAction("撤销") {
                            u.memo?.let { vm.undoMemoDeletion(it) }
                            u.plan?.let { vm.restoreForWriting(it) }
                            recent = u.memo ?: u.plan?.item?.id
                            inkState.restoreId = recent; inkState.wash = null; undo = null
                        }
                    }
                }
                val ids = selected
                if (ids != null) WritingTools(listPaper) {
                    ToolAction("取消") { selected = null }
                    Text("已选 ${ids.size}")
                    ToolAction("整理", enabled = ids.isNotEmpty()) { page = "batch" }
                } else if (writing && ime) {
                    val mic: @Composable () -> Unit = {
                        IconButton(onClick = { speak() }, modifier = Modifier.semantics { contentDescription = "说一句添加" }) {
                            MojiLineIcon(MojiIcon.Mic, 22.dp, ink)
                        }
                    }
                    MojiPaperControl(Modifier.fillMaxWidth(), listPaper) {
                        BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = 12.dp)) {
                            val textWidth = with(density) { 34.sp.toDp().coerceAtLeast(44.dp) }
                            if (maxWidth >= 108.dp + textWidth * 3) {
                                ToolRow {
                                    leading(true)
                                    ToolAction("时间") { showEntryDialog("destination") }
                                    ToolAction("清单") { newChecklist() }
                                    ToolAction("模板") { showEntryDialog("template") }
                                    mic()
                                }
                            } else {
                                Column {
                                    ToolRow { leading(true); ToolAction("时间") { showEntryDialog("destination") }; mic() }
                                    ToolRow { ToolAction("清单") { newChecklist() }; ToolAction("模板") { showEntryDialog("template") } }
                                }
                            }
                        }
                    }
                }
            }
        }
        if(expanded) {
            BackHandler{stayed=true;expanded=false}
            Column(Modifier.fillMaxSize().background(paper).padding(20.dp)) {
                Row {Action("收起"){stayed=true;expanded=false};Spacer(Modifier.weight(1f));Action("记下"){submit()}}
                field(Modifier.weight(1f).fillMaxWidth());chip()
            }
        }
        val duration=when(motion){"full"->320;"reduced"->135;else->0}
        var displayed by remember {mutableStateOf<MemoItem?>(null)}
        LaunchedEffect(article) {
            if(article!=null){inkState.focus(article!!.id);displayed=article}
            else {delay(duration.toLong());displayed=null}
        }
        val pivot=TransformOrigin(.5f,inkState.anchor)
        androidx.compose.animation.AnimatedVisibility(visible=article!=null,
            enter=androidx.compose.animation.fadeIn(tween(duration))+androidx.compose.animation.scaleIn(tween(duration),if(motion=="full").10f else 1f,pivot),
            exit=androidx.compose.animation.fadeOut(tween(duration))+androidx.compose.animation.scaleOut(tween(duration),if(motion=="full").10f else 1f,pivot)) {
            displayed?.let{m-> WritingArticle(vm,m,inset,convert={
                val job=vm.finishMemoEditing(m.id);article=null
                scope.launch{job.join();page="convert/"+m.id}
            }){vm.finishMemoEditing(m.id);article=null} }
        }
        if(motion=="full") WriteEffects(inkState,vm)

        if(find) WritingFind(vm,index,inset){chosen->find=false;if(chosen!=null) accept(chosen)}
    }
    }
    fun dismiss(){page="";shared=null}
    when(page) {
        "destination"-> WritingDestination(info.day?:today,if(info.scheduleKind=="exactTime") LocalTime.of(info.hour,info.minute) else null,{dismiss()}){d,t->
            draft=draft.copy(date=d,time=t,forcePlan=d!=null,checklist=false);dismiss()
        }
        "template"-> WritingTemplates(state.planTemplates,vm,today,{dismiss()},{resumeKeyboard=false;page="import"})
        "batch"->PlanBatchDialog(selected.orEmpty(),vm){selected=null;dismiss()}
        "import"->PlanImportDialog(vm,shared){dismiss()}
        else-> if('/' in page) {
            val id=page.substringAfter('/')
            val p=state.checkInItems.firstOrNull {it.id==id}
            when(page.substringBefore('/')) {
                "convert" -> state.memos.firstOrNull{it.id==id}?.let {MemoConversionDialog(it,vm){dismiss()}}
                "copy" -> p?.let {PlanCopyDialog(it,vm){dismiss()}}
                "edit" -> p?.let {PlanEditorScreenDialog(it,today,vm){dismiss()}}
                "split" -> p?.let {item->PlanDraftSheet(vm,"拆成步骤",item.title,waitingText="正在拆步骤",planNote="拆自：${item.title}",showsDates=false,
                    source=item,archivesSourceByDefault=true,origin=AIWriteText.splitOrigin(item.title),
                    summary={n,a->AIWriteText.breakdown(n,item.title,a)},load={AIAssistant.shared.breakDown(item,aiCategories(vm))}){dismiss()}}
            }
        }
    }
    LaunchedEffect(expanded) { if(expanded){input.requestFocus();keyboard?.show()} }
    BackHandler(!find && article==null && !expanded && (selected!=null || editing!=null)) {close();selected=null}
}

@Composable private fun Action(label:String,red:Boolean=false,perform:()->Unit) {
    Text(label,Modifier.clickable(onClick=perform).padding(horizontal=9.dp,vertical=13.dp),
        fontSize=14.sp,color=if(red)MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface)
}

@Composable private fun DestinationChip(label: String, sent: Boolean = false, action: () -> Unit) {
    MojiPaperControl(Modifier.padding(vertical = 5.dp)) {
        Box(Modifier.clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = action)
            .heightIn(min = if (sent) 51.dp else 48.dp).padding(horizontal = 20.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
            Text(label, fontSize = if (sent) 17.sp else 15.sp, color = MaterialTheme.colorScheme.onSurface)
        }
    }
}

@Composable private fun ToolAction(label: String, enabled: Boolean = true, action: () -> Unit) {
    Box(Modifier.clickable(enabled = enabled, role = androidx.compose.ui.semantics.Role.Button, onClick = action)
        .sizeIn(minWidth = 44.dp, minHeight = 44.dp), contentAlignment = Alignment.Center) {
        Text(label, fontSize = 17.sp, color = MaterialTheme.colorScheme.onSurface.copy(alpha = if (enabled) 1f else .5f))
    }
}

@Composable private fun ToolRow(height: Dp = 50.dp, body: @Composable RowScope.() -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = height), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween, content = body)
}

@Composable private fun WritingTools(source: PaperBackdrop?, height: Dp = 50.dp, body: @Composable RowScope.() -> Unit) {
    MojiPaperControl(Modifier.fillMaxWidth(), source) {
        Box(Modifier.padding(horizontal = 12.dp)) { ToolRow(height, body) }
    }
}

@Composable private fun WritingMark(task:Boolean,seed:Int){
    if(task) Box(Modifier.size(18.dp).border(1.6.dp,MaterialTheme.colorScheme.onSurface,CircleShape))
    else InkAsset(listOf("InkDrop","InkDrop2","InkDrop3")[Math.floorMod(seed,3)],Modifier.size(13.dp))
}

@Composable internal fun WritingText(value:String,update:(String)->Unit,hint:String,modifier:Modifier=Modifier,size:Int=17) {
    val ink=MaterialTheme.colorScheme.onSurface
    BasicTextField(value,update,modifier.padding(vertical=8.dp),textStyle=TextStyle(color=ink,fontSize=size.sp,lineHeight=(size+8).sp),cursorBrush=SolidColor(ink),
        decorationBox={body->Box{if(value.isEmpty())Text(hint,fontSize=size.sp,color=ink.copy(alpha=.6f));body()}})
}


@Composable private fun WritingLine(
    id:String,title:String,detail:String,label:String,task:Boolean,done:Boolean,depth:Int,selected:Boolean?,
    action:String,tap:()->Unit,mark:()->Unit,perform:()->Unit,delete:()->Unit,fresh:Boolean,haptics:Boolean
) {
    val density=LocalDensity.current
    val scope=rememberCoroutineScope()
    val view=LocalView.current
    val motion=LocalMojiMotion.current
    val inkState=LocalWriteInk.current
    val revealed=inkState.opened==id
    var bounds by remember(id) { mutableStateOf<androidx.compose.ui.geometry.Rect?>(null) }
    DisposableEffect(id) {
        onDispose { if (inkState.opened == id) inkState.opened = null }
    }
    var x by remember(id){mutableFloatStateOf(0f)}
    val start=with(density){156.dp.toPx()}
    val full=with(density){170.dp.toPx()}
    val progress=remember(id){Animatable(0f)}
    val offset=((if(revealed) -start else 0f)+x).coerceIn(-start,0f)
    val strike=if(done)1f else if(!task || motion=="off" || revealed)0f else max(progress.value,(x/full).coerceIn(0f,1f))
    val restoring=remember(id,fresh){fresh && inkState.restoreId==id}
    val travel=remember(id){Animatable(0f)}
    val fade=remember(id){Animatable(if(inkState.enter || fresh)0f else 1f)}
    LaunchedEffect(id,fresh,motion) {
        if(motion=="off") {fade.snapTo(1f);travel.snapTo(0f);return@LaunchedEffect}
        withFrameNanos{}
        val y=inkState.rows[id]?.y?:inkState.source.y
        if(fresh && !restoring && motion=="full"){
            val distance=(inkState.source.y-y).coerceAtMost(0f)
            travel.snapTo(distance)
            launch {travel.animateTo(0f,tween(285))}
        }
        if(inkState.enter)delay(((y-inkState.origin.y)/density.density*.20f).toLong().coerceIn(0L,155L))
        fade.animateTo(1f,tween(if(motion=="full") (if(restoring)400 else 185) else 120))
        if(restoring && inkState.restoreId==id) inkState.restoreId=null
    }
    val latest by rememberUpdatedState(mark)
    fun complete() {
        if(!task || done || selected!=null) { latest();return }
        if(progress.isRunning) return
        scope.launch {
            if(motion!="off") {progress.snapTo(strike);progress.animateTo(1f,tween(120))}
            if(haptics) view.performHapticFeedback(android.view.HapticFeedbackConstants.CLOCK_TICK)
            latest();progress.snapTo(0f)
        }
    }
    val completeNow by rememberUpdatedState({complete()})
    val ink=MaterialTheme.colorScheme.onSurface
    Box(Modifier.fillMaxWidth().onGloballyPositioned{
            inkState.rows[id]=it.positionInRoot()
            bounds=it.boundsInRoot()
            if (revealed) inkState.openedBounds=bounds
        }
        .graphicsLayer{translationY=travel.value;alpha=fade.value}
        .then(if(restoring && motion=="full")Modifier.blur(((1-fade.value)*5).dp) else Modifier)
        .clipToBounds().semantics {
        customActions=listOf(CustomAccessibilityAction(action){perform();true},CustomAccessibilityAction("删除"){delete();true})
    }.pointerInput(id,task,done,selected){
        awaitEachGesture {
            val down=awaitFirstDown(requireUnconsumed=false)
            var horizontal=false
            try {
                while(true){
                    val event=awaitPointerEvent()
                    val c=event.changes.firstOrNull{it.id==down.id} ?: break
                    val delta=c.position-down.position
                    if(c.isConsumed) break
                    if(!horizontal && delta.getDistance()>viewConfiguration.touchSlop) {
                        if(!writingHorizontal(delta.x,delta.y)) break
                        horizontal=true
                    }
                    if(horizontal){
                        c.consume()
                        x=delta.x
                        if(!c.pressed){
                            if(task && inkState.opened!=id && x>full*.6f) completeNow()
                            else if(abs(x)>30.dp.toPx()) {
                                inkState.openedBounds = bounds
                                inkState.opened = if (x<0) id else null
                            }
                        }
                    }
                    if(!c.pressed) break
                }
            } finally {x=0f}
        }
    },contentAlignment=Alignment.CenterEnd){
        if(offset<0) Row(Modifier.width(156.dp),horizontalArrangement=Arrangement.SpaceEvenly){
            Action(action){inkState.opened=null;perform()};Action("删除",true){inkState.opened=null;delete()}
        }
        Row(Modifier.fillMaxWidth().offset{IntOffset(offset.roundToInt(),0)}.background(MaterialTheme.colorScheme.background)
            .clickable {if(revealed) inkState.opened=null else tap()}.heightIn(min=46.dp).alpha(if(done).76f else 1f)) {
            Box(Modifier.size(26.dp,46.dp).clickable {complete()}.semantics {contentDescription=if(task) if(done)"放回" else "划掉" else "编辑"},contentAlignment=Alignment.Center){
                if(selected!=null) Checkbox(selected,null) else WritingMark(task,id.hashCode())
            }
            Column(Modifier.weight(1f).padding(horizontal=10.dp,vertical=10.dp)) {
                Box(contentAlignment=Alignment.CenterStart) {
                    Text(title,fontSize=if(task)20.sp else 17.sp,lineHeight=if(task)27.sp else 24.sp,maxLines=if(task)3 else 2,
                        fontWeight=if(detail.isEmpty()) FontWeight.Normal else FontWeight.SemiBold,
                        overflow=TextOverflow.Ellipsis,color=ink.copy(alpha=1f-depth*.084f))
                    if(strike>0) Box(Modifier.matchParentSize(),contentAlignment=Alignment.CenterStart) {
                        InkAsset("InkStrikeLong",Modifier.fillMaxWidth().height(9.dp).drawWithContent{
                            clipRect(right=size.width*strike) {this@drawWithContent.drawContent()}
                        },ink,androidx.compose.ui.layout.ContentScale.FillBounds)
                    }
                }
                if(detail.isNotBlank()) Text(detail,fontSize=14.sp,maxLines=1,color=ink.copy(alpha=.72f),overflow=TextOverflow.Ellipsis)
            }
            Text(label,Modifier.padding(top=14.dp),fontSize=13.sp,maxLines=1,color=ink.copy(alpha=.73f))
        }
    }
}

@Composable private fun InlinePlan(vm:MojiViewModel,p:CheckInItem,stamp:String){
    var title by remember(p.id){mutableStateOf(p.title)}
    var note by remember(p.id){mutableStateOf(p.note)}
    val last by rememberUpdatedState(p)
    fun flush() {
        if(title.isNotBlank() && (title.trim()!=last.title || note.trim()!=last.note))
            vm.saveWritingText(p.id,title,note)
    }
    LaunchedEffect(title,note){delay(440);flush()}
    DisposableEffect(p.id){onDispose{flush()}}
    val at=Instant.parse(p.scheduledStart).atZone(ZoneId.systemDefault()).toLocalTime()
    fun schedule(time:LocalTime?) {
        vm.quickUpdatePlan(p.id,PlanQuickChange.Schedule(if(time==null)"allDay" else "exactTime",time?:LocalTime.MIDNIGHT,
            p.plannedMinutes.takeIf{p.plannedDurationEnabled==true})) {}
    }
    val picker=rememberTimePicker {schedule(it)}
    Column(Modifier.padding(start=10.dp)){
        WritingColumns(stamp,Modifier.fillMaxWidth(),editing=true) {
            WritingText(title,{title=it},"计划",Modifier.fillMaxWidth(),20)
        }
        WritingText(note,{note=it},"备注",Modifier.fillMaxWidth())
        if(p.status=="planned") Row {
            Action(if(p.scheduleKind=="exactTime")at.toString().take(5) else "时间"){picker(at)}
            Action("全天"){schedule(null)}
            Box {
                var show by remember {mutableStateOf(false)}
                val rules=mapOf("never" to "不重复","daily" to "每天","weekdays" to "工作日","weekly" to "每周","monthly" to "每月")
                Action(rules[p.repeatRule]?:"自定义重复"){show=true}
                DropdownMenu(show,{show=false}){
                    rules.forEach{(key,value)->DropdownMenuItem({Text(value)},{show=false;vm.quickUpdatePlan(p.id,PlanQuickChange.Recurrence(key,emptySet())) {}})}
                }
            }
        }
    }
}

@Composable private fun WritingDestination(day:LocalDate,time:LocalTime?,dismiss:()->Unit,apply:(LocalDate?,LocalTime?)->Unit){
    var d by remember {mutableStateOf(day)}
    var t by remember {mutableStateOf(time)}
    val date=rememberDatePicker {if(!it.isBefore(LocalDate.now()))d=it}
    val clock=rememberTimePicker {t=it}
    AlertDialog(onDismissRequest=dismiss,title={Text("去处")},text={
        Column{
            Action("改成随手记"){apply(null,null)}
            Action("放到 "+d.mojiShort()){date(d)}
            Row {Action(t?.toString()?.take(5)?:"指定时间"){clock(t?:LocalTime.of(9,0))};Action("全天"){t=null}}
        }
    },dismissButton={Action("取消"){dismiss()}},confirmButton={Action("确定"){apply(d,t)}})
}

@Composable private fun WritingTemplates(templates:List<PlanTemplate>,vm:MojiViewModel,today:LocalDate,dismiss:()->Unit,load:()->Unit){
    var ids by remember {mutableStateOf(setOf<String>())}
    AlertDialog(onDismissRequest=dismiss,title={Text("模板")},text={
        LazyColumn {
            item{Action("导入文字、图片或文件"){load()}}
            if(templates.isEmpty()) item{Text("展开计划，在「更多」里存为模板。")}
            items(templates,key={it.id}) {t->
                Row(verticalAlignment=Alignment.CenterVertically){
                    Row(Modifier.weight(1f).clickable {ids=if(t.id in ids)ids-t.id else ids+t.id},verticalAlignment=Alignment.CenterVertically){
                        Checkbox(t.id in ids,null);Text(t.title,Modifier.padding(start=8.dp))
                    }
                    Action("删除",true){ids=ids-t.id;vm.deleteTemplate(t.id)}
                }
            }
        }
    },dismissButton={Action("返回"){dismiss()}},confirmButton={Action("添加 ${ids.size} 条"){
        val plans=templates.filter{it.id in ids}.map {t->CheckInItem(newId(),t.title,t.category,
            scheduledStart=today.atTime(t.hour,t.minute).atZone(ZoneId.systemDefault()).toInstant().toString(),
            plannedMinutes=t.plannedMinutes,note=t.note,createdAt=Instant.now().toString(),scheduleKind=t.scheduleKind,
            plannedDurationEnabled=t.plannedDurationEnabled,reminderMinutesBefore=t.reminderMinutesBefore)}
        if(plans.isNotEmpty()) vm.writeBatch(WriteBatch(plans))
    }})
}

@Composable private fun WritingArticle(vm:MojiViewModel,original:MemoItem,bottom:Dp,convert:()->Unit,close:()->Unit) {
    var m by remember(original.id) {mutableStateOf(original)}
    fun edit(value:MemoItem){m=value;vm.editMemo(value)}
    BackHandler {close()}
    Column(Modifier.widthIn(max=620.dp).fillMaxSize().background(MaterialTheme.colorScheme.background).padding(horizontal=24.dp).padding(bottom=bottom)) {
        Row(verticalAlignment=Alignment.CenterVertically) {
            Action("‹ 写"){close()};Spacer(Modifier.weight(1f))
            Action(if(m.isPinned)"取消留着" else "留着"){edit(m.copy(isPinned=!m.isPinned))}
            Box {
                var show by remember {mutableStateOf(false)}
                Action("更多"){show=true}
                DropdownMenu(show,{show=false}){
                    DropdownMenuItem({Text("转计划")},{show=false;convert()})
                    DropdownMenuItem({Text(if(m.mode=="checklist") "转长文" else "转清单")},{
                        show=false
                        edit(com.raydon.moji.android.ai.MemoTextRules.switchMode(m))
                    })
                    DropdownMenuItem({Text("删除",color=MaterialTheme.colorScheme.error)},{edit(m.copy(title="",content="",checklistItems=emptyList()));close()})
                }
            }
        }
        WritingText(m.title,{edit(m.copy(title=it))},"标题",Modifier.fillMaxWidth(),23)
        if(m.mode=="checklist") LazyColumn {
            items(m.checklistItems,key={it.id}) {line->
                fun change(item:MemoChecklistItem){edit(m.copy(checklistItems=m.checklistItems.map{if(it.id==line.id)item else it}))}
                Row(verticalAlignment=Alignment.CenterVertically) {
                    Checkbox(line.isCompleted,{change(line.copy(isCompleted=it))})
                    WritingText(line.text,{change(line.copy(text=it))},"一项",Modifier.weight(1f))
                    Action("移除"){edit(m.copy(checklistItems=m.checklistItems.filterNot{it.id==line.id}))}
                }
            }
            item {Action("再添一项"){edit(m.copy(checklistItems=m.checklistItems+MemoChecklistItem(newId())))}}
            item {WritingText(m.content,{edit(m.copy(content=it))},"说明",Modifier.fillMaxWidth())}
        } else WritingText(m.content,{edit(m.copy(content=it))},"正文",Modifier.weight(1f).fillMaxWidth(),18)
    }
}


@Composable private fun WritingFind(vm:MojiViewModel,index:MojiIndex,bottom:Dp,done:(WriteTarget?)->Unit) {
    var q by rememberSaveable {mutableStateOf("")}
    var filter by rememberSaveable {mutableStateOf("")}
    val letters by AIWeeklyLetterState.shared.letters.collectAsStateWithLifecycle()
    val focus=LocalFocusManager.current
    val requester = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    LaunchedEffect(filter) {
        if (filter.isEmpty()) {
            withFrameNanos { }
            requester.requestFocus()
            keyboard?.show()
        }
    }
    val hits=remember(index,q,filter,letters) {
        when(filter) {
            "清单"->(index.pinned+index.notes).filter{it.mode=="checklist"}.map{MojiIndex.Hit(it.id,MojiIndex.Kind.MEMO,MojiHome.WRITE,Instant.parse(it.createdAt),it.writingTitle())}
            "归档"->index.state.checkInItems.filter{it.isArchived==true}.sortedByDescending{it.scheduledStart}.map{MojiIndex.Hit(it.id,MojiIndex.Kind.PLAN,MojiHome.WRITE,Instant.parse(it.scheduledStart),it.title)}
            else->index.search(q,letters)
        }
    }
    fun exit(){if(filter.isEmpty())done(null) else filter=""}
    BackHandler{exit()}
    Column(Modifier.widthIn(max=620.dp).fillMaxSize().background(MaterialTheme.colorScheme.background).padding(horizontal=24.dp).padding(bottom=bottom)) {
        Row(Modifier.heightIn(min=56.dp),verticalAlignment=Alignment.CenterVertically){
            if(filter.isEmpty()) {
                WritingText(q,{q=it},"找",Modifier.weight(1f).focusRequester(requester),24)
                if(q.isNotEmpty())Action("清空"){q=""}
            } else {Action("‹ $filter"){exit()};Spacer(Modifier.weight(1f))}
            Action("返回"){done(null)}
        }
        HorizontalDivider()
        LazyColumn {
            items(hits){h->
                val d=h.date.atZone(index.zone).toLocalDate()
                Row(Modifier.fillMaxWidth().heightIn(min=54.dp).clickable{
                    val target=when(h.kind){
                        MojiIndex.Kind.RECORD,MojiIndex.Kind.SESSION -> WriteTarget("time",d.toString())
                        MojiIndex.Kind.GOAL,MojiIndex.Kind.LETTER,MojiIndex.Kind.REFLECTION -> WriteTarget("week",d.toString())
                        else->WriteTarget(h.kind.name.lowercase(Locale.ROOT),h.id)
                    }
                    done(target)
                },verticalAlignment=Alignment.CenterVertically) {
                    val stamp = (if (d.year == index.today.year) "" else "${d.year}年") + d.mojiShort()
                    WritingColumns(stamp,Modifier.weight(1f).padding(vertical=8.dp)) {
                        Text(h.title.ifBlank{"清单"},fontSize=17.sp)
                    }
                    if(filter=="归档") Action("放回"){vm.batchPlans(setOf(h.id),archived=false)}
                }
            }
            if(q.isBlank() && filter.isEmpty()) items(listOf("清单","归档")){name->
                Text(name,Modifier.fillMaxWidth().clickable {focus.clearFocus();filter=name}.padding(vertical=17.dp),fontSize=23.sp)
            } else if(hits.isEmpty())item {Text(if(filter.isEmpty()) "没找到" else "还没有$filter",Modifier.padding(top=24.dp))}
        }
    }
}


@Composable private fun WriteEffects(state:WriteInk,vm:MojiViewModel){
    state.flight?.let{batch->
        val t=remember(batch){Animatable(0f)}
        LaunchedEffect(batch){
            t.animateTo(1f,tween(420,easing=LinearEasing))
            vm.landing.value=true
            state.flight=null
        }
        BoxWithConstraints(Modifier.fillMaxSize()){
            val w=constraints.maxWidth
            val start=state.source-state.origin
            val u=t.value
            val shrink=max(0f,1-u*3)
            Text(batch.plans.firstOrNull()?.title.orEmpty(),Modifier.graphicsLayer{
                translationX=start.x+32.dp.toPx();translationY=start.y+12.dp.toPx()
                transformOrigin=TransformOrigin(0f,.5f);scaleX=shrink;scaleY=shrink;alpha=shrink
            },maxLines=1)
            Box(Modifier.size(18.dp).graphicsLayer{
                translationX=start.x+(w/2-start.x)*u+42.dp.toPx()*sin(PI*u).toFloat()
                translationY=start.y+12.dp.toPx()+(state.height-start.y-32.dp.toPx())*u*u
            }.border(1.8.dp,MaterialTheme.colorScheme.onSurface,CircleShape))
        }
    }
    state.wash?.let {row->
        val p=remember(row){Animatable(0f)}
        LaunchedEffect(row){p.animateTo(1f,tween(400));state.wash=null}
        Box(Modifier.fillMaxWidth().graphicsLayer{
            translationX=row.at.x;translationY=row.at.y;alpha=1-p.value;compositingStrategy=CompositingStrategy.Offscreen
        }.blur((p.value*5).dp)){
            Text(row.title,Modifier.padding(horizontal=36.dp,vertical=10.dp),fontSize=18.sp,maxLines=2)
            InkAsset("InkWash",Modifier.matchParentSize().graphicsLayer {
                blendMode=BlendMode.DstOut;scaleX=.5f+p.value*2;scaleY=scaleX;alpha=p.value
            },contentScale=ContentScale.FillBounds)
        }
    }
}


// Measure the date at the user's text scale before deciding whether to put it below.
@Composable
private fun WritingColumns(label: String, modifier: Modifier, editing: Boolean = false, body: @Composable () -> Unit) {
    val ink = MaterialTheme.colorScheme.onSurface
    Layout(content = {
        Box { body() }
        Box {
            if (label.isNotEmpty()) Text(label, fontSize = 13.sp, color = ink.copy(alpha = .73f))
        }
    }, modifier = modifier) { children, constraints ->
        val free = constraints.copy(minWidth = 0, minHeight = 0)
        val date = children[1].measure(free)
        val gap = if (date.width == 0) 0 else 6.dp.roundToPx()
        val w = constraints.maxWidth
        val stacked = date.width > 0 && w - date.width - gap < 136.sp.roundToPx()
        val text = children[0].measure(free.copy(maxWidth = if (stacked) w else w - date.width - gap))
        val y = if (stacked) text.height + 4.dp.roundToPx() else if (gap == 0) 0 else if (editing) 11.dp.roundToPx() else 2.dp.roundToPx()
        layout(w, max(text.height, y + date.height)) {
            text.placeRelative(0, 0)
            date.placeRelative(if (stacked) 0 else w - date.width, y)
        }
    }
}
