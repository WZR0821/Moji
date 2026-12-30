package com.raydon.moji.android

import androidx.lifecycle.viewModelScope
import com.raydon.moji.core.CheckInItem
import com.raydon.moji.core.MojiJson
import com.raydon.moji.core.WeeklyReflection
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Debug screenshots only (today-running): move a running focus's start back, as iOS
 *  `start(at:)` does for MOJI_QA_TODAY=running, so the ensō shows time gone. */
internal fun MojiViewModel.qaShiftRunningFocus(seconds: Int) {
    val app = getApplication<MojiApplication>()
    val current = pomodoro.value
    if (!current.running) return
    app.settings.updatePomodoro(current.copy(targetEpochMillis = current.targetEpochMillis - seconds * 1000L))
}

/** Debug screenshots only (today routes): the sample has no memo written today; three short
 *  ones, newest last written, with the same ids and words as iOS (TodayView.seedQAJots). */
internal fun MojiViewModel.qaSeedTodayJots() {
    val app = getApplication<MojiApplication>()
    launchMutation {
        val now = Instant.now()
        val lines = listOf("取件码 6-2-7108", "周末买：牛奶、鸡蛋、抹布", "想看《置身事内》")
        lines.forEachIndexed { index, line ->
            val id = "00001110-0000-4000-8000-%012d".format(index + 1)
            app.repository.saveMemo(TodayRules.jotMemo(id, line, now.minusSeconds((lines.size - index) * 60L)))
        }
    }
}

/** ai-memo-original's memo, the same id as on iOS. */
internal val MojiViewModel.qaOriginalMemoId: String get() = "00000309-0000-4000-8000-000000000000"

internal fun MojiViewModel.seedVisualQa(route: String = "") {
    val app = getApplication<MojiApplication>()
    viewModelScope.launch(mutationErrors) {
        val json = withContext(Dispatchers.IO) {
            app.assets.open("workflow-1.6.json").bufferedReader(Charsets.UTF_8).use { it.readText() }
        }
        var seeded = withContext(Dispatchers.Default) { MojiJson.decodeBackupOrSnapshot(json).first }
        val zone = ZoneId.systemDefault()
        if (route in listOf("ai-brief", "ai-brief-off", "ai-carry-note", "ai-wrap", "ai-wrap-edit", "ai-wrap-off", "ai-writes", "ai-review-next-carry")) {
            // 今日提要, 顺延旁批 and 晚间收尾 need a plan carried over for three days.
            seeded = seeded.copy(checkInItems = seeded.checkInItems.map { item ->
                if (item.title != "归纳昨日待办") item else runCatching {
                    val start = Instant.parse(item.scheduledStart).atZone(zone)
                    item.copy(scheduledStart = start.with(LocalDate.now(zone).minusDays(3)).toInstant().toString())
                }.getOrDefault(item)
            })
        }
        // 晚间收尾 and 今天的整理: three writes from earlier today, one of them taken back.
        // The changed plan is 「归纳昨日待办」, the first plan in the iOS store.
        if (route in listOf("ai-wrap", "ai-wrap-edit", "ai-wrap-off", "ai-writes")) {
            val plans = seeded.checkInItems.filter { it.kind == "planned" }.sortedBy { it.title != "归纳昨日待办" }
            com.raydon.moji.android.ai.AIWriteLog.shared.seedForQA(plans, com.raydon.moji.android.ai.AIClock.now())
        }
        if (route == "ai-origin") {
            // Two steps 墨记 split off 「准备季度汇报」, today at 16:00 and 17:00.
            val today = LocalDate.now(zone)
            val created = Instant.now().toString()
            val steps = listOf("列出汇报的三个要点" to 15, "找齐三个月的数据" to 30).mapIndexed { index, (title, minutes) ->
                CheckInItem(id = UUID.randomUUID().toString(), title = title, category = "work",
                    scheduledStart = today.atTime(16 + index, 0).atZone(zone).toInstant().toString(), plannedMinutes = minutes,
                    createdAt = created, scheduleKind = "exactTime", detailsConfigured = true, plannedDurationEnabled = true,
                    aiOrigin = com.raydon.moji.android.ai.AIWriteText.splitOrigin("准备季度汇报"))
            }
            seeded = seeded.copy(checkInItems = seeded.checkInItems + steps)
        }
        // 1.10.0 screens (spec D).
        if (route == "ai-plan-template-hint") {
            // 「背单词」 written by hand two and four days ago (as on iOS); the third, typed on the page, brings the hint.
            seeded = seeded.copy(checkInItems = seeded.checkInItems + listOf(2L, 4L).map { days ->
                val start = LocalDate.now(zone).minusDays(days).atTime(7, 30).atZone(zone).toInstant()
                CheckInItem(id = UUID.randomUUID().toString(), title = "背单词", category = "study",
                    scheduledStart = start.toString(), plannedMinutes = 30, createdAt = start.minusSeconds(3_600).toString(),
                    status = "completed", completedAt = start.plusSeconds(1_800).toString(), scheduleKind = "exactTime",
                    detailsConfigured = true, plannedDurationEnabled = true)
            })
        }
        if (route == "ai-memo-original") {
            // A checklist made by 整理成清单 that kept the text it came from (the same memo as iOS's QA screen).
            val now = Instant.now()
            val memo = com.raydon.moji.android.ai.MemoEditState(false,
                "下周六考试，前一天把准考证打印出来，查好去考场的路线和要多久，笔带两支黑色签字笔。\n" +
                    "还想再过一遍损害保险的三个判例，尤其是保险利益那一个。\n考完那天晚上和室友去吃火锅。", emptyList())
                .usingChecklistDraft(listOf("打印准考证", "确认考场路线和到达时间", "准备黑色签字笔两支", "复习损害保险的三个判例"))
                .memo(qaOriginalMemoId, "考前准备", false, now.minusSeconds(3_600).toString(), now.minusSeconds(600).toString())
            seeded = seeded.copy(memos = seeded.memos.filterNot { it.id == memo.id } + memo)
        }
        if (route == "ai-nextweek-offer") {
            // This week's 周复盘 saved, so the 下周 offer sits under its card.
            val week = LocalDate.now(zone).with(java.time.temporal.TemporalAdjusters.previousOrSame(java.time.DayOfWeek.MONDAY)).toString()
            if (seeded.weeklyReflections.none { it.weekStart == week && it.nextFocus.isNotEmpty() }) seeded = seeded.copy(
                weeklyReflections = seeded.weeklyReflections.filterNot { it.weekStart == week } +
                    WeeklyReflection(UUID.randomUUID().toString(), week, "前半周按计划完成，周四起两件大事一直顺延。",
                        "先把大事拆出能马上开始的第一步。", Instant.now().toString()))
        }
        // 本周来信: the sample week moved so it ends on this week's Sunday, where the clock stands.
        if (route.startsWith("ai-letter")) seeded = com.raydon.moji.android.ai.AIQAFixture.shifted(seeded, com.raydon.moji.android.ai.AIQAFixture.letterShiftDays, zone)
        // 分享: one shared sentence waiting in the inbox (a scratch folder while the fixture is on).
        if (route == "ai-share" || route == "ai-share-off") withContext(Dispatchers.IO) {
            val inbox = com.raydon.moji.android.ai.ShareInbox.of(app)
            inbox.clear()
            inbox.add("周五前交季度报告，周三下午和小王对一下数据，明天上午订会议室", null)
        }
        app.repository.replace(seeded)
        app.settings.customCategories = listOf("生活")
        app.settings.appearance = "system"
        appearanceMode.value = "system"
        resetPomodoro()
        visualQaRoute.value = route
        selectedTab.value = when {
            // 今天 and its states (iOS MOJI_QA_TAB=today with MOJI_QA_TODAY=todo|finished|typed).
            route == "today" || route.startsWith("today-") -> 4
            route.startsWith("ai-memo") -> 1
            route.startsWith("ai-preparation") -> 2
            route == "ai" || route.startsWith("ai:") || route.startsWith("ai-reflection") || route == "ai-next-week" || route.startsWith("ai-letter") ||
                route == "ai-settings-help" || route == "ai-nextweek-offer" || route == "ai-review-next-carry" -> 3
            route.startsWith("ai-") -> 0
            route.startsWith("memo") -> 1
            route.startsWith("moment") || route.startsWith("focus") -> 2
            route.startsWith("review") || route.startsWith("settings") || route in listOf("goal", "reflection", "next-week", "record-editor", "record-untimed") -> 3
            else -> 0
        }
        if (route.startsWith("focus")) openFocus()
    }
}
