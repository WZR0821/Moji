import Foundation

/// Device-local, outside PlanSnapshot and the pomodoro preference archive.
/// The anchor marks the last start/resume while running, the last pause otherwise.
struct CountUpSession: Codable, Equatable {
    let id: UUID
    let title: String
    let category: RecordCategory
    let planID: UUID?
    private(set) var anchor: Date
    private(set) var isRunning = true
    private var banked: TimeInterval = 0

    init(at date: Date, plan: CheckInItem? = nil, id: UUID = UUID()) {
        self.id = id
        title = plan?.title ?? "专注记录"
        category = plan?.category ?? .study
        planID = plan?.id
        anchor = date
    }

    private func elapsed(at date: Date) -> TimeInterval {
        banked + (isRunning ? max(0, date.timeIntervalSince(anchor)) : 0)
    }

    func seconds(at date: Date) -> Int { Int(elapsed(at: date)) }

    mutating func pause(at date: Date) {
        guard isRunning else { return }
        banked = elapsed(at: date)
        anchor = max(anchor, date)
        isRunning = false
    }

    mutating func resume(at date: Date) {
        guard !isRunning else { return }
        anchor = date
        isRunning = true
    }

    /// One exact interval, as in pomodoro: the net time ends at the last running
    /// instant. Finishing a stopwatch never completes a recurring task.
    func finish(in state: inout PlanSnapshot, at date: Date) {
        let duration = seconds(at: date)
        guard duration > 0, !state.records.contains(where: { $0.id == id }) else { return }
        let end = isRunning ? max(date, anchor) : anchor
        let link = state.checkInItems.first { $0.id == planID }?.id
        state.records.append(TimeRecord(id: id, title: title, category: category,
                                        startDate: end.addingTimeInterval(-TimeInterval(duration)),
                                        endDate: end, checkInItemID: link))
    }

    static func restore(from defaults: UserDefaults, snapshot: PlanSnapshot) -> Self? {
        let key = PomodoroStorageKeys.countUp
        guard let data = defaults.data(forKey: key) else { return nil }
        guard let timer = try? JSONDecoder().decode(Self.self, from: data),
              !snapshot.records.contains(where: { $0.id == timer.id }) else {
            defaults.removeObject(forKey: key)
            return nil
        }
        return timer
    }
}
