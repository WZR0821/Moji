package com.raydon.moji.android.data

import com.raydon.moji.android.MojiWriting
import com.raydon.moji.android.writingHorizontal
import com.raydon.moji.android.ai.MemoTextRules
import com.raydon.moji.core.*
import java.time.*
import org.junit.Assert.*
import org.junit.Test

class MojiWritingTest {
    private val now=ZonedDateTime.parse("2026-12-26T12:00:00Z")
    @Test fun onlyClearHorizontalMotionOpensRow() {
        assertFalse(writingHorizontal(0f,-90f))
        assertFalse(writingHorizontal(10f,10f))
        assertFalse(writingHorizontal(-15f,10f))
        assertTrue(writingHorizontal(-16f,10f))
        assertTrue(writingHorizontal(60f,-5f))
    }

    @Test fun todayNextToClockIsNotPartOfTitle() {
        val batch = MojiWriting("今天16:00取快递\n今日 16:00 看书\n今天天气好").batch(now, "study")
        assertEquals(listOf("取快递","看书"), batch.plans.map { it.title })
        assertEquals(listOf("今天天气好"), batch.notes.map { it.content })
    }

    @Test fun mixedPasteAndManualOverride() {
        val draft=MojiWriting("一片落叶\n明天 19:00 看书\n\n")
        val batch=draft.batch(now,"study")
        assertEquals(1,batch.plans.size)
        assertEquals("一片落叶",batch.notes.single().content)
        assertEquals(2,batch.ids.size)
        assertFalse(batch.exists(PlanSnapshot(memos=batch.notes)))
        assertTrue(batch.exists(PlanSnapshot(memos=batch.notes,checkInItems=batch.plans)))
        val plain=draft.copy(forcePlan=false)
        assertEquals(2,plain.batch(now,"study").notes.size)
        assertEquals(draft.text.trim(),plain.copy(combine=true).batch(now,"study").notes.single().content)
    }
    @Test fun checklistAndEmptyInput() {
        assertTrue(MojiWriting(" \n").batch(now,"study").ids.isEmpty())
        val list=MojiWriting("购物\n水\n纸",preference=true,checklist=true).batch(now,"study").notes.single()
        assertEquals("checklist",list.mode)
        assertEquals(listOf("水","纸"),list.checklistItems.map{it.text})
    }
    @Test fun checklistRoundTripKeepsMarksAndOriginal() {
        val memo = MojiWriting("原文", forcePlan = false).batch(now, "study").notes.single()
        val list = MemoTextRules.switchMode(memo.copy(content = "- [x] 买茶\n☐ 带杯子"))
        assertEquals(listOf(true, false), list.checklistItems.map { it.isCompleted })
        val text = MemoTextRules.switchMode(list.copy(content = "明天出发"))
        assertEquals("✓ 买茶\n• 带杯子\n\n明天出发", text.content)
        val items = MemoTextRules.switchMode(text).checklistItems
        assertEquals(listOf("买茶", "带杯子", "明天出发"), items.map { it.text })
        assertEquals(listOf(true, false, false), items.map { it.isCompleted })
    }

    @Test fun pinnedThenNewestBatch() {
        val notes=MojiWriting("甲\n乙",forcePlan=false).batch(now,"study").notes
        val early=notes.first().copy(id="p",isPinned=true,content="早",createdAt=now.minusMinutes(3).toInstant().toString())
        val index=MojiIndex(PlanSnapshot(memos=notes+early),now.toInstant(),true)
        assertEquals(listOf("早","甲","乙"),index.noteRows().map{it.memo.content})
    }
}
