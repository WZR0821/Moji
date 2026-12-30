import Foundation

/// Local calendar projections only. None of these values belong in the backup.
enum MojiHome: Int, Hashable { case write, days, time }

struct MojiDates {
    struct Entry: Identifiable {
        let event: CountdownEvent
        let date: Date
        let days: Int
        var id: UUID { event.id }
    }
    // Never advance a future origin. Align month-end recurrence with CountdownPolicy.
    static func occurrence(_ event: CountdownEvent, now: Date, calendar c: Calendar) -> Date {
        let original = c.startOfDay(for: event.targetDate)
        let day = c.startOfDay(for: now)
        guard original < day else { return original }
        if event.effectiveRepeatRule == .monthly, let first = c.dateInterval(of: .month, for: day)?.start {
            for offset in 0...1 {
                guard let month = c.date(byAdding: .month, value: offset, to: first),
                    let count = c.range(of: .day, in: .month, for: month)?.count,
                    let slot = c.date(
                        byAdding: .day, value: min(count, c.component(.day, from: original)) - 1, to: month)
                else { continue }
                if slot >= day { return slot }
            }
        }
        return event.occurrenceDate(relativeTo: now, calendar: c)
    }
    let entries: [Entry]
    init(_ events: [CountdownEvent], now: Date, calendar: Calendar = .current) {
        entries = events.map { event in
            let day = Self.occurrence(event, now: now, calendar: calendar)
            let count = CountdownDayCalculator.count(
                to: day, from: now, includesToday: event.countsToday, calendar: calendar)
            return Entry(event: event, date: day, days: count.signedDays)
        }.sorted {
            if $0.event.isPinned != $1.event.isPinned { return $0.event.isPinned }
            if ($0.days < 0) != ($1.days < 0) { return $0.days >= 0 }
            if $0.date != $1.date { return $0.days < 0 ? $0.date > $1.date : $0.date < $1.date }
            if $0.event.effectiveSortOrder != $1.event.effectiveSortOrder {
                return $0.event.effectiveSortOrder < $1.event.effectiveSortOrder
            }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    var next: Entry? { entries.first { $0.days >= 0 } }
    var label: String {
        guard let next else { return "日子" }
        return next.days == 0 ? "今天" : "\(next.days) 天"
    }
    var spoken: String {
        guard let next else { return label }
        return "日子，\(next.event.title)" + (next.days == 0 ? "，今天" : "还有 " + label)
    }
    static func timerLabel(seconds: Int?, paused: Bool) -> String {
        guard let seconds else { return "时间" }
        return paused ? "停着" : "\(max(0, seconds) / 60) 分"
    }
}

struct MojiIndex {
    let today: Date
    let calendar: Calendar
    let agenda: PlanAgenda
    let dates: MojiDates
    let state: PlanSnapshot
    let tasks: [CheckInItem]
    let held: [CheckInItem]
    let finished: [CheckInItem]
    let pinned: [MemoItem]
    let notes: [MemoItem]
    private let feed: [MemoItem]
    let future: [PlanAgenda.Day]
    let pending: Set<UUID>
    var shownTasks: ArraySlice<CheckInItem> { tasks.prefix(5) }
    enum RowAction { case tomorrow, restore, today }
    var foldedTasks: [CheckInItem] { finished + held }
    func leadingAction(_ item: CheckInItem) -> RowAction {
        if item.status == .completed { return .restore }
        return held.contains { $0.id == item.id } ? .today : .tomorrow
    }
    func expandsToday(afterAdding ids: Set<UUID>) -> Bool {
        tasks.dropFirst(5).contains { ids.contains($0.id) }
    }
    var extraTasks: Int { max(0, tasks.count - 5) }
    struct NoteRow {
        let memo: MemoItem
        let label: String
        let depth: Int
        var detail: String {
            if memo.mode == .checklist {
                return "\(memo.checklistItems.count) 项，划掉 \(memo.checklistItems.filter(\.isCompleted).count)"
            }
            let lines = memo.content.split(separator: "\n")
            if !memo.title.isEmpty { return lines.first.map(String.init) ?? "" }
            return lines.dropFirst().first.map(String.init) ?? ""
        }
    }
    init(
        _ snapshot: PlanSnapshot, now: Date, carriesOver: Bool, focusedID: UUID? = nil,
        calendar: Calendar = .current, hidden: Set<UUID> = []
    ) {
        let day = calendar.startOfDay(for: now)
        self.calendar = calendar
        today = day
        state = snapshot
        dates = MojiDates(snapshot.countdowns, now: now, calendar: calendar)
        let agenda = PlanAgenda(
            snapshot.checkInItems, now: now, carriesOver: carriesOver, calendar: calendar,
            focusedID: focusedID ?? snapshot.activeSession?.checkInItemID)
        self.agenda = agenda
        let plans = Self.ordered(agenda.today, calendar: calendar)
        tasks = plans
        pending = Set(plans.map(\.id) + agenda.held.map(\.id))
        held = agenda.held
        finished = agenda.finished.filter { $0.status == .completed }
        future = agenda.future.compactMap {
            if case .plans(let day) = $0 { return day }
            return nil
        }
        let sorted = snapshot.memos.filter { !hidden.contains($0.id) }.sorted { $0.createdAt > $1.createdAt }
        pinned = sorted.filter(\.isPinned)
        notes = sorted.filter { !$0.isPinned }
        feed = Array(pinned.prefix(3)) + notes
    }
    static func ordered(_ day: PlanAgenda.Day, calendar: Calendar = .current) -> [CheckInItem] {
        func rank(_ x: CheckInItem) -> Int {
            if x.scheduledStart < day.date { return 2 }
            return x.effectiveScheduleKind == .exactTime ? 0 : 1
        }
        return (day.daytime + day.evening).sorted {
            if rank($0) != rank($1) { return rank($0) < rank($1) }
            if rank($0) != 1 && $0.scheduledStart != $1.scheduledStart { return $0.scheduledStart < $1.scheduledStart }
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
    private func age(_ day: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: today).day ?? 0
    }
    private func clock(_ d: Date) -> String {
        String(format: "%d:%02d", calendar.component(.hour, from: d), calendar.component(.minute, from: d))
    }
    func shortDate(_ date: Date) -> String {
        "\(calendar.component(.month, from: date))月\(calendar.component(.day, from: date))日"
    }
    private func relative(_ date: Date) -> String {
        switch age(date) {
        case 1: return "昨天"
        case 2...6: return "周" + String(Array("日一二三四五六")[calendar.component(.weekday, from: date) - 1])
        default: return shortDate(date)
        }
    }
    func taskLabel(_ x: CheckInItem) -> String {
        if x.status == .completed { return x.completedAt.map(clock) ?? "" }
        if held.contains(where: { $0.id == x.id }) { return shortDate(x.scheduledStart) }
        if x.scheduledStart < today { return relative(x.scheduledStart) + "留下的" }
        return x.effectiveScheduleKind == .exactTime ? clock(x.scheduledStart) : ""
    }
    func noteRows(offset: Int = 0, limit: Int = 30) -> [NoteRow] {
        let all = feed
        let first = min(max(0, offset), all.count)
        return all.indices.dropFirst(first).prefix(max(0, limit)).map { i in
            let x = all[i]
            let d = x.createdAt
            let same = i > 0 && !all[i - 1].isPinned && calendar.isDate(d, inSameDayAs: all[i - 1].createdAt)
            let label = x.isPinned ? "留着" : age(d) == 0 ? clock(d) : same ? "" : relative(d)
            return NoteRow(memo: x, label: label, depth: x.isPinned ? 0 : min(3, max(0, age(d))))
        }
    }
    func home(_ x: CheckInItem) -> MojiHome {
        if x.isArchived == true { return .write }
        if x.kind != .planned { return .time }
        if x.status == .completed || x.status == .skipped {
            return x.status == .completed && age(x.completedAt ?? x.scheduledStart) == 0 ? .write : .time
        }
        return pending.contains(x.id) || age(x.scheduledStart) >= 0 ? .write : .days
    }
    enum Kind { case plan, memo, event, record, template, goal, reflection, letter, session }
    struct Hit {
        let id: String
        let kind: Kind
        let home: MojiHome
        let date: Date
        let title: String
    }
    func search(_ query: String, letters: [WeeklyLetter] = []) -> [Hit] {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty {
            return pinned.map {
                Hit(
                    id: $0.id.uuidString, kind: .memo, home: .write, date: $0.createdAt,
                    title: $0.title.isEmpty ? $0.content : $0.title)
            }
        }
        var hits: [Hit] = []
        func add<ID: CustomStringConvertible>(
            _ id: ID, _ kind: Kind, _ page: MojiHome, _ date: Date, _ title: String, _ body: String = ""
        ) {
            let content = [title, body, shortDate(date)].joined(separator: " ")
            if content.localizedCaseInsensitiveContains(key) {
                hits.append(
                    Hit(id: id.description, kind: kind, home: page, date: date, title: title.isEmpty ? body : title))
            }
        }
        for m in pinned + notes {
            add(
                m.id, .memo, .write, m.createdAt, m.title,
                ([m.content] + m.checklistItems.map(\.text)).joined(separator: " "))
        }
        for p in state.checkInItems {
            add(
                p.id, .plan, home(p), p.completedAt ?? p.scheduledStart, p.title,
                p.note + " " + (p.aiOrigin ?? "") + " " + shortDate(p.scheduledStart))
        }
        for e in dates.entries { add(e.id, .event, .days, e.date, e.event.title, shortDate(e.event.targetDate)) }
        for r in state.records { add(r.id, .record, .time, r.startDate, r.title, r.note) }
        for t in state.planTemplates { add(t.id, .template, .write, t.createdAt, t.title, t.note) }
        for g in state.weeklyGoals {
            add(
                g.id, .goal, .time, MojiHistory.parse(g.weekStart, calendar) ?? g.updatedAt, "周目标",
                "\(g.weekStart) \(g.category?.rawValue ?? "") \(g.targetCount ?? 0) 件 \(g.targetMinutes ?? 0) 分钟")
        }
        for l in state.weeklyReflections {
            add(
                l.id, .reflection, .time, MojiHistory.parse(l.weekStart, calendar) ?? l.updatedAt, "周回顾",
                [l.weekStart, l.note, l.nextFocus].joined(separator: " "))
        }
        // Letters live outside the snapshot. Preserve the week key used by the archive.
        for letter in letters {
            let evidence = letter.evidence.flatMap { [$0.point] + $0.plans }
            let body = [letter.week, letter.body, letter.nextFocus, letter.facts] + evidence
            let stamp = MojiHistory.parse(letter.week, calendar) ?? Date(timeIntervalSince1970: letter.createdAt)
            add(letter.week, .letter, .time, stamp, letter.title, body.joined(separator: " "))
        }
        if let a = state.activeSession { add(a.id, .session, .time, a.startedAt, a.title) }
        return hits.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }
}

struct MojiHistory {
    struct Day: Identifiable {
        let date: Date
        var id: Date { date }
        var records: [TimeRecord] = []
        var completed: [CheckInItem] = []
        var seconds: TimeInterval = 0
        var strokes: Int { min(10, completed.count) }
    }
    struct Period {
        let days: [Day]
        var seconds: TimeInterval { days.reduce(0) { $0 + $1.seconds } }
        var count: Int { days.reduce(0) { $0 + $1.completed.count } }
    }
    let calendar: Calendar
    let today: Date
    let firstWeek: Date
    private let days: [Date: Day]
    static func parse(_ key: String, _ calendar: Calendar) -> Date? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }
    init(_ s: PlanSnapshot, now: Date, calendar c: Calendar = .current) {
        calendar = c
        let start = c.startOfDay(for: now)
        today = start
        var result: [Date: Day] = [:]
        for r in s.records.sorted(by: { $0.startDate < $1.startDate }) {
            var t = r.startDate
            while t < r.endDate {
                guard let interval = c.dateInterval(of: .day, for: t), interval.end > t else { break }
                let end = min(interval.end, r.endDate)
                result[interval.start, default: Day(date: interval.start)].seconds += end.timeIntervalSince(t)
                result[interval.start, default: Day(date: interval.start)].records.append(r)
                t = end
            }
        }
        for p in s.checkInItems where p.kind == .planned && p.status == .completed && p.isArchived != true {
            let date = c.startOfDay(for: p.completedAt ?? p.scheduledStart)
            result[date, default: Day(date: date)].completed.append(p)
        }
        days = result
        let weeks = (s.weeklyGoals.map(\.weekStart) + s.weeklyReflections.map(\.weekStart)).compactMap {
            Self.parse($0, c)
        }
        firstWeek = PlanWorkflow.weekStart(min(start, result.keys.min() ?? start, weeks.min() ?? start), calendar: c)
    }
    func day(_ date: Date) -> Day {
        let d = calendar.startOfDay(for: date)
        return days[d] ?? Day(date: d)
    }
    func week(_ date: Date) -> Period {
        let start = PlanWorkflow.weekStart(date, calendar: calendar)
        return Period(days: (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start).map(day) })
    }
    func month(_ date: Date) -> Period {
        guard let range = calendar.dateInterval(of: .month, for: date) else { return Period(days: []) }
        let n = calendar.dateComponents([.day], from: range.start, to: range.end).day ?? 0
        return Period(days: (0..<n).compactMap { calendar.date(byAdding: .day, value: $0, to: range.start).map(day) })
    }
}
