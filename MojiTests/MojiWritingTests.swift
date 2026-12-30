import XCTest

@testable import Moji

final class MojiWritingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_286_400)
    func testOnlyClearHorizontalMotionOpensRow() {
        XCTAssertFalse(MojiWriting.horizontal(x: 0, y: -90))
        XCTAssertFalse(MojiWriting.horizontal(x: 10, y: 10))
        XCTAssertFalse(MojiWriting.horizontal(x: -15, y: 10))
        XCTAssertTrue(MojiWriting.horizontal(x: -16, y: 10))
        XCTAssertTrue(MojiWriting.horizontal(x: 60, y: -5))
    }

    func testTodayNextToClockIsNotPartOfTitle() {
        let batch = MojiWriting(text: "今天16:00取快递\n今日 16:00 看书\n今天天气好").batch(at: now, category: .study)
        XCTAssertEqual(batch.plans.map(\.title), ["取快递", "看书"])
        XCTAssertEqual(batch.notes.map(\.content), ["今天天气好"])
    }

    func testMixedPasteAndManualOverride() {
        var d = MojiWriting(text: "一片落叶\n明天 19:00 看书\n\n")
        let batch = d.batch(at: now, category: .study)
        XCTAssertEqual(batch.plans.count, 1)
        XCTAssertEqual(batch.notes.first?.content, "一片落叶")
        XCTAssertEqual(batch.ids.count, 2)
        d.forcePlan = false
        XCTAssertEqual(d.batch(at: now, category: .study).notes.count, 2)
        d.combine = true
        XCTAssertEqual(d.batch(at: now, category: .study).notes.first?.content, "一片落叶\n明天 19:00 看书")
    }
    func testChecklistAndEmptyInput() {
        XCTAssertEqual(MojiWriting(text: " \n").batch(at: now, category: .study).count, 0)
        let list = MojiWriting(text: "购物\n水\n纸", preference: true, checklist: true).batch(at: now, category: .study)
            .notes.first
        XCTAssertEqual(list?.mode, .checklist)
        XCTAssertEqual(list?.checklistItems.map(\.text), ["水", "纸"])
    }
    func testChecklistRoundTripKeepsMarksAndOriginal() {
        var memo = MemoItem(content: "- [x] 买茶\n☐ 带杯子")
        MemoTextRules.switchMode(&memo)
        XCTAssertEqual(memo.checklistItems.map(\.isCompleted), [true, false])
        memo.content = "明天出发"
        MemoTextRules.switchMode(&memo)
        XCTAssertEqual(memo.content, "✓ 买茶\n• 带杯子\n\n明天出发")
        MemoTextRules.switchMode(&memo)
        XCTAssertEqual(memo.checklistItems.map(\.text), ["买茶", "带杯子", "明天出发"])
        XCTAssertEqual(memo.checklistItems.map(\.isCompleted), [true, false, false])
    }

    func testPinnedThenNewestBatch() {
        var s = PlanSnapshot()
        s.memos = MojiWriting(text: "甲\n乙", forcePlan: false).batch(at: now, category: .study).notes
        s.memos.append(MemoItem(content: "早", isPinned: true, createdAt: now.addingTimeInterval(-80)))
        let m = MojiIndex(s, now: now, carriesOver: true)
        XCTAssertEqual(m.noteRows().map { $0.memo.content }, ["早", "甲", "乙"])
    }
}
