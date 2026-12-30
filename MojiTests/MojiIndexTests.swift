import SwiftUI
import XCTest

@testable import Moji

final class MojiIndexTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_286_400)  // 2026-12-26 12:00 UTC
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }
    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s + ":00Z")! }
    private func item(_ start: String, _ kind: ScheduleKind = .exactTime) -> CheckInItem {
        CheckInItem(
            title: "计划", category: .study, scheduledStart: date(start), plannedMinutes: 30,
            createdAt: now, scheduleKind: kind)
    }
    private func index(_ state: PlanSnapshot) -> MojiIndex {
        MojiIndex(state, now: now, carriesOver: true, calendar: cal)
    }
    func testTaskOrderAndLimit() {
        let untimed = item("2026-12-26T00:00", .allDay)
        let a = [
            item("2026-12-25T08:00"), untimed, item("2026-12-26T20:00"), item("2026-12-26T10:30"),
            item("2026-12-26T14:00"), item("2026-12-26T17:00"), item("2026-12-27T10:00")
        ]
        let i = index(.init(checkInItems: a))
        XCTAssertEqual(i.tasks.map(i.taskLabel), ["10:30", "14:00", "17:00", "20:00", "", "昨天留下的"])
        XCTAssertEqual(i.shownTasks.count, 5)
        XCTAssertEqual(i.extraTasks, 1)
        XCTAssertTrue(i.expandsToday(afterAdding: [a[0].id]))
        XCTAssertFalse(i.expandsToday(afterAdding: [a[3].id]))
        XCTAssertEqual(i.future.count, 1)
        XCTAssertEqual(i.home(a[6]), .days)
    }
    func testDisabledCarryAndInvisibleMemos() {
        let p = item("2026-12-25T01:00")
        let m = MemoItem(title: "隐藏")
        let i = MojiIndex(
            .init(checkInItems: [p], memos: [m]), now: now, carriesOver: false, calendar: cal, hidden: [m.id])
        XCTAssertEqual(i.held, [p])
        XCTAssertEqual(i.taskLabel(p), "12月25日")
        XCTAssertEqual(i.search("12月25日").first?.home, .write)
        XCTAssertTrue(i.search("隐藏").isEmpty)
    }
    func testMemoPagesKeepDateOnlyOnceAndUseCreationTime() {
        func note(_ s: String) -> MemoItem { MemoItem(title: s, createdAt: date(s), updatedAt: now) }
        let pinned = (0..<4).map { MemoItem(title: "\($0)", isPinned: true, createdAt: now) }
        let i = index(
            .init(
                memos: pinned
                    + ["2026-12-25T03:00", "2026-12-25T04:00", "2026-12-26T10:15", "2026-12-19T20:00"].map(note)))
        XCTAssertEqual(i.noteRows().map(\.label), ["留着", "留着", "留着", "10:15", "昨天", "", "12月19日"])
        XCTAssertEqual(i.noteRows(offset: 5).first?.label, "")
        XCTAssertEqual(i.noteRows().last?.depth, 3)
        XCTAssertEqual(i.search("").count, 4)
    }
    func testTabs() {
        let old = CountdownEvent(title: "过去", targetDate: date("2026-12-20T12:00"), isPinned: true)
        let today = CountdownEvent(title: "现在", targetDate: now)
        let pin = CountdownEvent(title: "京都", targetDate: date("2027-01-01T08:00"), isPinned: true)
        XCTAssertEqual(index(.init(countdowns: [old])).dates.label, "日子")
        XCTAssertEqual(index(.init(countdowns: [old, today])).dates.label, "今天")
        XCTAssertEqual(index(.init(countdowns: [today, pin])).dates.label, "6 天")
        XCTAssertEqual(MojiDates.timerLabel(seconds: nil, paused: false), "时间")
        XCTAssertEqual(MojiDates.timerLabel(seconds: 1122, paused: false), "18 分")
        XCTAssertEqual(MojiDates.timerLabel(seconds: 1, paused: true), "停着")
    }
    func testLandscapeAgendaKeepsItsOwnViewportForEveryMonthLength() throws {
        XCTAssertNil(DayLandscape(width: 402, height: 729))
        XCTAssertNil(DayLandscape(width: 1024, height: 680))
        for (w, h): (CGFloat, CGFloat) in [(748, 338), (667, 256), (568, 252)] {
            let layout = try XCTUnwrap(DayLandscape(width: w, height: h))
            XCTAssertGreaterThan(w - layout.hero - layout.calendar - 29, 150)
            XCTAssertLessThanOrEqual(layout.travel + 29 + 24 + layout.rowHeight(rows: 2) * 2, h)
            for rows in 4...6 {
                XCTAssertLessThanOrEqual(29 + 40 + 24 + layout.rowHeight(rows: rows) * CGFloat(rows), h + 0.01)
            }
        }
    }

    func testDayHeroButtonFramesNeverOverlap() {
        // Hero sizes in points after the status and tab bars. Include the
        // 402pt capture from the failed taps, a short SE and a wide split view.
        let sizes: [(CGFloat, CGFloat)] = [
            (375, 246), (375, 301), (375, 340), (402, 371 + 2.0 / 3), (440, 415), (620, 155), (512, 660)
        ]
        for (width, height) in sizes {
            for value in ["5", "17", "196", "1827", "今天"] {
                for caption: CGFloat in [12, 15, 21] {
                    let frames = DayHeroFrames(
                        width: width, height: height, name: "去京都", listLabel: "全部 8 个 ›",
                        count: value, dateLabel: "12月27日 周日", captionSize: caption)
                    let buttons = [frames.title, frames.list, frames.value, frames.date]
                    let context = "\(width)×\(height), \(value), caption \(caption)"
                    let bounds = CGRect(x: 0, y: 0, width: width, height: height)
                    for (i, button) in buttons.enumerated() {
                        XCTAssertTrue(bounds.contains(button), context)
                        XCTAssertGreaterThanOrEqual(button.width, 44, context)
                        XCTAssertGreaterThanOrEqual(button.height, 44, context)
                        for other in buttons.dropFirst(i + 1) {
                            XCTAssertFalse(button.intersects(other), "\(context) \(button) ∩ \(other)")
                        }
                    }
                    if width == 402 {
                        // Actual screen taps in R3 and the coordinate follow-up.
                        for y: CGFloat in [125.2, 125] {
                            let tap = CGPoint(x: 201, y: y - 62)
                            XCTAssertTrue(frames.list.contains(tap), context)
                            XCTAssertFalse(frames.value.contains(tap), context)
                        }
                        XCTAssertTrue(frames.date.contains(CGPoint(x: 201, y: 340.3 - 62)), context)
                    }
                }
            }
        }
    }

    @MainActor
    func testDayGesturesMeasureFromTheFixedScreen() {
        let gestures: [(DragGesture, CGFloat)] = [(DayDrag.hero, 12), (DayDrag.handle, 6), (DayDrag.calendar, 18)]
        for (gesture, distance) in gestures {
            XCTAssertTrue(gesture.coordinateSpace.isGlobal)
            XCTAssertEqual(gesture.minimumDistance, distance)
        }
    }

    func testReboundKeepsTheOriginalCellEvenWhenTheNextWeekSlidesOverIt() throws {
        let calendar = Calendar(identifier: .gregorian)
        let first = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28)))
        let grid = CGRect(x: 22, y: 487, width: 358, height: 88)
        let tap = CGPoint(x: 99, y: 509)
        let source = try XCTUnwrap(DayReturnTarget.cell(at: tap, grid: grid, rows: 2, first: first, calendar: calendar))
        XCTAssertTrue(source.rect.contains(tap))
        XCTAssertEqual(source.date, calendar.date(byAdding: .day, value: 1, to: first))
        let shifted = DayReturnTarget.cell(at: tap, grid: grid.offsetBy(dx: 0, dy: -60), rows: 2, first: first, calendar: calendar)
        XCTAssertEqual(shifted?.date, calendar.date(byAdding: .day, value: 8, to: first))
        XCTAssertNil(DayReturnTarget.cell(at: CGPoint(x: 99, y: 466), grid: grid, rows: 2, first: first, calendar: calendar))
    }

    func testDayPaperTracksTheFingerInBothDirections() {
        // Replay the handle positions from the 402pt screen. Retrace the same
        // path, including a stationary sample and a move past the far edge.
        let travel: CGFloat = 448.2 - 128.5
        for distance: CGFloat in [0, 20, 80, 100, 110, 150, 150, 200, 240, 300, 340, 150, 80, 0] {
            let up = DayDrag.fraction(full: false, vertical: -distance, travel: travel)
            let down = DayDrag.fraction(full: true, vertical: distance, travel: travel)
            XCTAssertEqual(up * travel, min(distance, travel), accuracy: 0.001)
            XCTAssertEqual((1 - down) * travel, min(distance, travel), accuracy: 0.001)
        }
        XCTAssertEqual(DayDrag.fraction(full: false, vertical: 20, travel: travel), 0)
        XCTAssertEqual(DayDrag.fraction(full: true, vertical: -20, travel: travel), 1)
        for distance: CGFloat in [0, 80, 100, travel / 3] {
            XCTAssertNil(DayDrag.expanded(-distance, travel: travel))
            XCTAssertNil(DayDrag.expanded(distance, travel: travel))
        }
        for distance: CGFloat in [110, 150, 200, 250] {
            XCTAssertEqual(DayDrag.expanded(-distance, travel: travel), true)
            XCTAssertEqual(DayDrag.expanded(distance, travel: travel), false)
        }
    }

    func testDayDragWithinNumberAndBackToStart() {
        // The 402pt repro started and ended inside the number button.
        for dx: CGFloat in [-201, -80.4, -96.48] {
            XCTAssertEqual(DayDrag.dayStep(CGSize(width: dx, height: 0)), 1)
            XCTAssertEqual(DayDrag.dayStep(CGSize(width: -dx, height: 0)), -1)
        }
        // Already dragging at 12pt. Releasing before the page threshold or
        // returning to the starting point must leave the current day in place.
        for dx: CGFloat in [-40, -12, 0, 12, 40] {
            XCTAssertNil(DayDrag.dayStep(CGSize(width: dx, height: 0)))
        }
        XCTAssertNil(DayDrag.dayStep(CGSize(width: 60, height: -40)))
        XCTAssertEqual(DayDrag.dayStep(CGSize(width: 61, height: -40)), -1)
    }

    func testCalendarDragDirectionAndHandleRebound() {
        let left = CGSize(width: -18, height: 2)
        XCTAssertNil(DayDrag.monthStep(left, showingMonth: false))
        XCTAssertEqual(DayDrag.monthStep(left, showingMonth: true), 1)
        XCTAssertEqual(DayDrag.monthStep(CGSize(width: 20, height: -19), showingMonth: true), -1)
        XCTAssertNil(DayDrag.monthStep(CGSize(width: 20, height: -20), showingMonth: true))
        XCTAssertNil(DayDrag.monthStep(CGSize(width: -19, height: 81), showingMonth: true))
        XCTAssertNil(DayDrag.monthStep(.zero, showingMonth: true))
        for dy: CGFloat in [-80, -18, -6, 0, 6, 18, 80] {
            XCTAssertNil(DayDrag.expanded(dy, travel: 240))
        }
        XCTAssertEqual(DayDrag.expanded(-81, travel: 240), true)
        XCTAssertEqual(DayDrag.expanded(81, travel: 240), false)
    }

    func testRecurrenceAndInclusiveDate() {
        let m = CountdownEvent(
            title: "月底", targetDate: date("2026-01-31T00:00"), repeatRule: .monthly, includesToday: true)
        let d = MojiDates([m], now: date("2026-02-25T00:00"), calendar: cal)
        XCTAssertEqual(d.label, "4 天")
        XCTAssertEqual(d.next?.date, date("2026-02-28T00:00"))
        XCTAssertEqual(MojiDates([m], now: date("2026-03-01T00:00"), calendar: cal).label, "31 天")
    }
    func testMidnightWeekMonthAndCompletions() {
        let r = TimeRecord(
            title: "读", category: .study, startDate: date("2026-11-30T23:50"), endDate: date("2026-12-01T00:20"))
        var p = item("2026-12-01T14:00")
        p.status = .completed
        p.completedAt = now
        var other = p
        other.id = UUID()
        other.status = .skipped
        let s = PlanSnapshot(records: [r], checkInItems: [p, other])
        let h = MojiHistory(s, now: now, calendar: cal)
        XCTAssertEqual(h.month(now).seconds, 1200)
        XCTAssertEqual(h.week(r.startDate).seconds, 1800)
        XCTAssertEqual(h.day(r.startDate).seconds, 600)
        XCTAssertEqual(h.week(now).count, 1)
        XCTAssertEqual(index(s).home(p), .write)
        XCTAssertEqual(
            MojiIndex(s, now: now.addingTimeInterval(86400), carriesOver: true, calendar: cal).home(p), .time)
    }
    func testSearchIncludesChecklistAndHistory() {
        let m = MemoItem(mode: .checklist, checklistItems: [.init(text: "Tea")], createdAt: now)
        let d = CountdownEvent(title: "TEA", targetDate: now)
        let r = TimeRecord(title: "茶", category: .study, startDate: now, endDate: now, note: "tea")
        let i = index(.init(records: [r], countdowns: [d], memos: [m]))
        XCTAssertEqual(Set(i.search("tea").map(\.home)), [.write, .days, .time])
        XCTAssertEqual(i.noteRows().first?.detail, "1 项，划掉 0")
    }
    func testLocalLetterAndReflectionAreDifferentSources() {
        let letter = WeeklyLetter(
            week: "2026-12-21", title: "读书的一周", body: "整理书架", nextFocus: "归档",
            facts: "", evidence: [.init(point: "阅读", plans: ["找书签"])], createdAt: 0)
        let result = index(.init()).search("书签", letters: [letter])
        XCTAssertEqual(result.first?.kind, .letter)
        XCTAssertEqual(result.first?.id, letter.week)
        XCTAssertEqual(result.first?.home, .time)
        XCTAssertEqual(result.first?.date, date("2026-12-21T00:00"))
    }
    func testFoldedPlansUseCompletionClockAndOriginalDate() {
        let held = item("2026-12-21T09:10")
        var done = item("2026-12-25T09:10")
        done.status = .completed
        done.completedAt = now
        let i = index(.init(checkInItems: [held, done]))
        XCTAssertEqual(i.foldedTasks.map(i.taskLabel), ["12:00", "12月21日"])
        XCTAssertEqual(i.foldedTasks.map(i.leadingAction), [.restore, .today])
    }
}
