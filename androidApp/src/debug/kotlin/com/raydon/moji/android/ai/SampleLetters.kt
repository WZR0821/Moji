package com.raydon.moji.android.ai

import java.time.ZonedDateTime

/** Three earlier letters for the photographed archive. */
fun AIWeeklyLetterState.seedArchiveForQA(now: ZonedDateTime) {
    val current = AIWeeklyLetter.letterWeek(now)
    val samples = listOf(
        listOf("顺延集中在周四", "这周完成 10/14，专注 6 小时 50 分钟，比上周少 15 分钟。", "周一到周三按计划推进；周四的三件都挪到了周末，周日补完两件。"),
        listOf("前紧后松", "这周完成 11/13，专注 7 小时 5 分钟，比上周多 1 小时 45 分钟。", "周一到周三排得很满，周末留了空；顺延的只有一件。"),
        listOf("复习按天排开", "这周完成 8/12，专注 5 小时 20 分钟，比上周少 40 分钟。", "复习按天排开后每天都有进展；周五的两件挪到了周末。"),
    )
    samples.forEachIndexed { index, (title, facts, body) ->
        val monday = current.minusDays(7L * (index + 1))
        store(WeeklyLetter(AIWeeklyLetter.weekKey(monday), title, body, "先把大事拆出能马上开始的第一步。", facts,
            listOf(WeeklyLetter.Evidence("「归纳上周待办」一直顺延", listOf("归纳上周待办")),
                WeeklyLetter.Evidence("大事还没开始", listOf("准备季度汇报"))),
            monday.atStartOfDay(now.zone).toInstant().toEpochMilli() / 1000.0 + 6 * 86_400 + 20 * 3_600))
    }
}
