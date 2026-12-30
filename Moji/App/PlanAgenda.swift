import Foundation

/// A read model only. A carried plan keeps its original date until the user moves it.
struct PlanAgenda {
    struct Day {
        let date: Date
        var daytime: [CheckInItem] = []
        var evening: [CheckInItem] = []
        var count: Int { daytime.count + evening.count }

        mutating func append(_ item: CheckInItem, calendar: Calendar) {
            let kind = item.effectiveScheduleKind
            if kind == .evening || (kind == .exactTime && calendar.component(.hour, from: item.scheduledStart) >= 18) {
                evening.append(item)
            } else {
                daytime.append(item)
            }
        }
    }

    enum Section {
        case plans(Day)
        /// Inclusive dates. A long empty stretch costs the same as one empty day.
        case empty(from: Date, through: Date)
    }

    private(set) var today: Day
    private(set) var held: [CheckInItem] = []
    private(set) var finished: [CheckInItem] = []
    private(set) var future: [Section] = []
    private(set) var pendingCounts: [Date: Int] = [:]

    init(_ plans: [CheckInItem], now: Date, carriesOver: Bool, calendar: Calendar = .current,
         focusedID: UUID? = nil) {
        let start = calendar.startOfDay(for: now)
        today = Day(date: start)
        var days: [Date: Day] = [:]
        let items = plans.filter { $0.kind == .planned && $0.isArchived != true }
        for item in items.sorted(by: Self.earlier) {
            if item.status == .completed || item.status == .skipped {
                if calendar.isDate(item.completedAt ?? item.scheduledStart, inSameDayAs: now) {
                    finished.append(item)
                }
                continue
            }
            let day = calendar.startOfDay(for: item.scheduledStart)
            if item.id == focusedID {
                today.append(item, calendar: calendar)
            } else if Self.isHeld(item, today: start, carriesOver: carriesOver, calendar: calendar) {
                held.append(item)
            } else if item.isVisibleInChecklist(on: now, carriesOverUnfinished: carriesOver, calendar: calendar) {
                today.append(item, calendar: calendar)
            } else if day > start {
                days[day, default: Day(date: day)].append(item, calendar: calendar)
            }
        }
        finished.sort {
            let a = $0.completedAt ?? $0.createdAt, b = $1.completedAt ?? $1.createdAt
            return a == b ? $0.id.uuidString < $1.id.uuidString : a > b
        }
        pendingCounts[start] = today.count
        var previous = start
        for day in days.values.sorted(by: { $0.date < $1.date }) {
            if let from = calendar.date(byAdding: .day, value: 1, to: previous),
               from < day.date, let through = calendar.date(byAdding: .day, value: -1, to: day.date) {
                future.append(.empty(from: from, through: through))
            }
            future.append(.plans(day))
            pendingCounts[day.date] = day.count
            previous = day.date
        }
    }

    private static func earlier(_ a: CheckInItem, _ b: CheckInItem) -> Bool {
        if a.scheduledStart != b.scheduledStart { return a.scheduledStart < b.scheduledStart }
        if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
        return a.id.uuidString < b.id.uuidString
    }

    private static func isHeld(_ item: CheckInItem, today: Date, carriesOver: Bool, calendar: Calendar) -> Bool {
        guard item.kind == .planned, item.status == .planned, item.isArchived != true else { return false }
        let start = calendar.startOfDay(for: item.scheduledStart)
        return (calendar.dateComponents([.day], from: start, to: today).day ?? 0) >= (carriesOver ? 3 : 1)
    }

    enum Decision {
        case today
        case later(Date)
        case archive
    }

    /// Recheck under the store lock. A stale row must not change a running or finished plan.
    @discardableResult
    static func resolve(_ id: UUID, as decision: Decision, in state: inout PlanSnapshot,
                        now: Date, carriesOver: Bool, blockedID: UUID? = nil,
                        calendar: Calendar = .current) -> Bool {
        let start = calendar.startOfDay(for: now)
        guard id != blockedID, id != state.activeSession?.checkInItemID,
              let index = state.checkInItems.firstIndex(where: { $0.id == id }),
              isHeld(state.checkInItems[index], today: start, carriesOver: carriesOver, calendar: calendar) else { return false }
        let destination: Date
        switch decision {
        case .archive:
            state.checkInItems[index].isArchived = true
            return true
        case .today:
            destination = start
        case let .later(date):
            destination = calendar.startOfDay(for: date)
            guard destination > start else { return false }
        }
        let source = state.checkInItems[index].scheduledStart
        var components = calendar.dateComponents([.era, .year, .month, .day], from: destination)
        let time = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: source)
        components.hour = time.hour
        components.minute = time.minute
        components.second = time.second
        components.nanosecond = time.nanosecond
        guard let moved = calendar.date(from: components) else { return false }
        state.checkInItems[index].scheduledStart = moved
        return true
    }
}
