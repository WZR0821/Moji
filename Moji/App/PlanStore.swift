import Combine
import EventKit
import Foundation
import UserNotifications
import WidgetKit

enum CalendarSyncError: LocalizedError {
    case accessDenied
    case noWritableCalendar

    var errorDescription: String? {
        switch self {
        case .accessDenied:
            return "没有 Apple 日历写入权限。你仍然可以只保存在本机。"
        case .noWritableCalendar:
            return "没有找到可写入的 Apple 日历。"
        }
    }
}

enum PlanNotificationError: LocalizedError {
    case accessDenied

    var errorDescription: String? {
        switch self {
        case .accessDenied:
            return "没有通知权限。你可以在系统“设置”中为 Moji 开启通知。"
        }
    }
}

final class PlanNotificationService {
    static let shared = PlanNotificationService()
    static let pomodoroIdentifier = "minuteplan.pomodoro.phase"

    private let center = UNUserNotificationCenter.current()

    private init() {}

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    func requestAuthorizationIfNeeded() async throws -> Bool {
        switch await authorizationStatus() {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
#if DEBUG
            // Seeded screenshot runs: no system alert over the page being photographed.
            if ProcessInfo.processInfo.environment["MOJI_QA_SEED"] == "1" { return false }
#endif
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        case .denied:
            return false
        @unknown default:
            return false
        }
    }

    func syncPlanReminders(_ items: [CheckInItem], now: Date = Date()) async {
        let requests = await center.pendingNotificationRequests()
        let planIdentifiers = requests
            .map(\.identifier)
            .filter { $0.hasPrefix("minuteplan.plan.") }
        center.removePendingNotificationRequests(withIdentifiers: planIdentifiers)

        guard PlanSettingsKeys.bool(
            PlanSettingsKeys.planNotificationsEnabled,
            fallback: true
        ) else { return }

        let status = await authorizationStatus()
        guard [.authorized, .provisional, .ephemeral].contains(status) else { return }

        for item in items {
            guard
                item.isArchived != true,
                item.status == .planned || item.status == .inProgress,
                let reminderMinutes = item.reminderMinutesBefore
            else { continue }

            let baseDate: Date
            if item.effectiveScheduleKind == .allDay {
                var components = Calendar.current.dateComponents(
                    [.year, .month, .day],
                    from: item.scheduledStart
                )
                components.hour = min(
                    23,
                    max(
                        0,
                        PlanSettingsKeys.integer(
                            PlanSettingsKeys.allDayReminderHour,
                            fallback: 9
                        )
                    )
                )
                components.minute = 0
                baseDate = Calendar.current.date(from: components) ?? item.scheduledStart
            } else {
                baseDate = item.scheduledStart
            }
            let fireDate = baseDate.addingTimeInterval(TimeInterval(-reminderMinutes * 60))
            guard fireDate > now else { continue }

            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.timingSummaryText
            content.sound = PlanSettingsKeys.bool(
                PlanSettingsKeys.notificationSoundEnabled,
                fallback: true
            ) ? .default : nil
            content.userInfo = ["checkInItemID": item.id.uuidString]

            let components = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute],
                from: fireDate
            )
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            try? await center.add(
                UNNotificationRequest(
                    identifier: item.notificationIdentifier,
                    content: content,
                    trigger: trigger
                )
            )
        }
    }

    func schedulePomodoroCompletion(
        title: String,
        phaseName: String,
        targetDate: Date
    ) async {
        center.removePendingNotificationRequests(withIdentifiers: [Self.pomodoroIdentifier])
        guard targetDate > Date() else { return }
        guard PlanSettingsKeys.bool(
            PlanSettingsKeys.planNotificationsEnabled,
            fallback: true
        ) else { return }
        guard (try? await requestAuthorizationIfNeeded()) == true else { return }

        let content = UNMutableNotificationContent()
        content.title = "\(phaseName)结束"
        content.body = phaseName == "专注" ? "\(title) 已完成，休息一下。" : "休息结束，可以开始下一轮专注。"
        content.sound = PlanSettingsKeys.bool(
            PlanSettingsKeys.notificationSoundEnabled,
            fallback: true
        ) ? .default : nil
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: max(1, targetDate.timeIntervalSinceNow),
            repeats: false
        )
        try? await center.add(
            UNNotificationRequest(
                identifier: Self.pomodoroIdentifier,
                content: content,
                trigger: trigger
            )
        )
    }

    func cancelPomodoroCompletion() {
        center.removePendingNotificationRequests(withIdentifiers: [Self.pomodoroIdentifier])
    }
}

@MainActor
final class CalendarSyncService {
    static let shared = CalendarSyncService()

    private let eventStore = EKEventStore()

    private init() {}

    var authorizationStatus: EKAuthorizationStatus {
        EKEventStore.authorizationStatus(for: .event)
    }

    func requestWriteAccessIfNeeded() async throws -> Bool {
        switch authorizationStatus {
        case .fullAccess, .writeOnly, .authorized:
            return true
        case .notDetermined:
            return try await eventStore.requestWriteOnlyAccessToEvents()
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    func addEvent(for item: CheckInItem) async throws -> String {
        guard try await requestWriteAccessIfNeeded() else {
            throw CalendarSyncError.accessDenied
        }
        guard let calendar = eventStore.defaultCalendarForNewEvents else {
            throw CalendarSyncError.noWritableCalendar
        }

        let event = EKEvent(eventStore: eventStore)
        event.calendar = calendar
        event.title = item.title
        if
            item.kind == .completedLog,
            item.effectiveScheduleKind == .exactTime,
            let actualStart = item.actualStartDate,
            let actualEnd = item.actualEndDate,
            actualEnd > actualStart
        {
            event.startDate = actualStart
            event.endDate = actualEnd
        } else if item.effectiveScheduleKind != .exactTime {
            let startOfDay = Calendar.current.startOfDay(for: item.scheduledStart)
            event.isAllDay = true
            event.startDate = startOfDay
            event.endDate = Calendar.current.date(byAdding: .day, value: 1, to: startOfDay)
                ?? startOfDay.addingTimeInterval(24 * 60 * 60)
        } else {
            event.startDate = item.scheduledStart
            event.endDate = item.scheduledEnd
        }
        event.notes = [
            item.note,
            item.effectiveScheduleKind == .exactTime
                ? ""
                : "Moji 时段：\(item.effectiveScheduleKind.displayName)",
            "由 Moji 添加。日历同步为单向添加。"
        ]
        .filter { !$0.isEmpty }
        .joined(separator: "\n\n")
        if let recurrenceRule = recurrenceRule(for: item) {
            event.addRecurrenceRule(recurrenceRule)
        }
        try eventStore.save(event, span: .thisEvent, commit: true)
        return event.eventIdentifier
    }

    func addEvent(for countdown: CountdownEvent) async throws -> String {
        guard try await requestWriteAccessIfNeeded() else {
            throw CalendarSyncError.accessDenied
        }
        guard let calendar = eventStore.defaultCalendarForNewEvents else {
            throw CalendarSyncError.noWritableCalendar
        }

        let startOfDay = Calendar.current.startOfDay(for: countdown.targetDate)
        let event = EKEvent(eventStore: eventStore)
        event.calendar = calendar
        event.title = countdown.title
        event.isAllDay = true
        event.startDate = startOfDay
        event.endDate = Calendar.current.date(byAdding: .day, value: 1, to: startOfDay)
            ?? startOfDay.addingTimeInterval(24 * 60 * 60)
        event.notes = "由 Moji 添加。日历同步为单向添加。"

        let frequency: EKRecurrenceFrequency?
        switch countdown.effectiveRepeatRule {
        case .never: frequency = nil
        case .yearly: frequency = .yearly
        case .monthly: frequency = .monthly
        case .weekly: frequency = .weekly
        }
        if let frequency {
            event.addRecurrenceRule(
                EKRecurrenceRule(recurrenceWith: frequency, interval: 1, end: nil)
            )
        }

        try eventStore.save(event, span: .thisEvent, commit: true)
        return event.eventIdentifier
    }

    private func recurrenceRule(for item: CheckInItem) -> EKRecurrenceRule? {
        switch item.effectiveRepeatRule {
        case .never:
            return nil
        case .daily:
            return EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)
        case .weekly:
            return EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: nil)
        case .monthly:
            return EKRecurrenceRule(recurrenceWith: .monthly, interval: 1, end: nil)
        case .weekdays, .customWeekdays:
            let rawWeekdays = item.effectiveRepeatRule == .weekdays
                ? [2, 3, 4, 5, 6]
                : item.effectiveRepeatWeekdays
            let weekdays = rawWeekdays.compactMap { rawValue -> EKRecurrenceDayOfWeek? in
                guard let weekday = EKWeekday(rawValue: rawValue) else { return nil }
                return EKRecurrenceDayOfWeek(weekday)
            }
            guard !weekdays.isEmpty else { return nil }
            return EKRecurrenceRule(
                recurrenceWith: .weekly,
                interval: 1,
                daysOfTheWeek: weekdays,
                daysOfTheMonth: nil,
                monthsOfTheYear: nil,
                weeksOfTheYear: nil,
                daysOfTheYear: nil,
                setPositions: nil,
                end: nil
            )
        }
    }
}

@MainActor
final class PlanStore: ObservableObject {
    @Published private(set) var snapshot: PlanSnapshot
    @Published private(set) var countUp: CountUpSession?
    @Published private(set) var pendingMemoDeletions: Set<UUID> = []
    @Published private(set) var memoWriteError: String?
    private var memoChanges = MemoChanges()
    private var memoDeadlineTask: Task<Void, Never>?
    private var memoJournal: MemoDraftJournal?
    @Published private(set) var workflowUndo: PlanWorkflowUndo?
    @Published var workflowNotice: String?
    /// The last accepted draft, kept until its notice goes away.
    @Published private(set) var draftUndo: PlanDraftUndo?
    @Published private(set) var draftNotice: String?
    /// New for every notice, so the same words twice still restart its timer.
    @Published private(set) var draftNoticeID = UUID()
    /// The 今天的整理 entry of that draft, so taking it back marks the entry too.
    private var draftWriteID: UUID?
    private var planNotificationSyncTask: Task<Void, Never>?

    init(snapshot: PlanSnapshot? = nil) {
        self.snapshot = snapshot ?? SharedPersistence.load()
        if snapshot == nil {
            countUp = CountUpSession.restore(from: SharedPersistence.sharedDefaults, snapshot: self.snapshot)
            recoverMemoDrafts()
        }
    }

    var records: [TimeRecord] { snapshot.records }
    var checkInItems: [CheckInItem] { snapshot.checkInItems }
    var countdowns: [CountdownEvent] { snapshot.countdowns }
    var memos: [MemoItem] { snapshot.memos }
    var activeSession: ActiveSession? { snapshot.activeSession }

    func agenda(now: Date = Date(), calendar: Calendar = .current) -> PlanAgenda {
        PlanAgenda(checkInItems, now: now, carriesOver: PlanSettingsKeys.carriesOverUnfinishedPlans,
                   calendar: calendar, focusedID: focusBlockedPlanID ?? activeSession?.checkInItemID)
    }

    @discardableResult
    func resolveHeldPlan(_ id: UUID, as decision: PlanAgenda.Decision, now: Date = Date()) -> Bool {
        var changed = false
        let result = SharedPersistence.mutateReportingCommit { state in
            changed = PlanAgenda.resolve(id, as: decision, in: &state, now: now,
                                         carriesOver: PlanSettingsKeys.carriesOverUnfinishedPlans,
                                         blockedID: focusBlockedPlanID)
        }
        guard result.didSave else { return false }
        snapshot = result.snapshot
        if changed {
            refreshPlanNotifications()
            reloadWidgets()
        }
        return changed
    }

    /// Only publish the new rows after the existing persistence transaction has committed.
    func writeBatch(_ batch: MojiWriting.Batch) -> Bool {
        guard !batch.ids.isEmpty else { return false }
        let result = SharedPersistence.mutateReportingCommit { state in
            let known = Set(state.checkInItems.map(\.id) + state.memos.map(\.id))
            state.checkInItems.append(contentsOf: batch.plans.filter { !known.contains($0.id) })
            state.memos.insert(contentsOf: batch.notes.filter { !known.contains($0.id) }, at: 0)
        }
        guard result.didSave else { return false }
        snapshot = result.snapshot
        if !batch.plans.isEmpty { refreshPlanNotifications() }
        reloadWidgets()
        return true
    }

    func removeForWriting(_ id: UUID) -> MojiRemovedPlan? {
        guard !isBeingFocused(id) else { return nil }
        var undo: MojiRemovedPlan?
        let result = SharedPersistence.mutateReportingCommit { state in
            guard state.activeSession?.checkInItemID != id, let item = state.checkInItems.first(where: { $0.id == id }) else { return }
            undo = MojiRemovedPlan(item: item, records: state.records.filter { $0.checkInItemID == id })
            state.checkInItems.removeAll { $0.id == id }
            state.records.removeAll { $0.checkInItemID == id }
        }
        guard result.didSave, let undo else { return nil }
        snapshot = result.snapshot
        clearPomodoroLink(matching: id)
        refreshPlanNotifications()
        reloadWidgets()
        return undo
    }

    func restoreForWriting(_ undo: MojiRemovedPlan) -> Bool {
        var restored = false
        let result = SharedPersistence.mutateReportingCommit { state in
            guard !state.checkInItems.contains(where: { $0.id == undo.item.id }) else { return }
            state.checkInItems.append(undo.item)
            let existing = Set(state.records.map(\.id))
            state.records.append(contentsOf: undo.records.filter { !existing.contains($0.id) })
            restored = true
        }
        guard result.didSave && restored else { return false }
        snapshot = result.snapshot
        refreshPlanNotifications()
        reloadWidgets()
        return true
    }


    func mutateWorkflow(_ change: (inout PlanSnapshot) -> Void) {
        snapshot = SharedPersistence.mutate(change)
        refreshPlanNotifications()
        reloadWidgets()
    }

    @discardableResult
    func quickUpdatePlan(_ id: UUID, change: PlanQuickChange) -> Bool {
        var saved = false
        mutateWorkflow { state in
            guard let index = state.checkInItems.firstIndex(where: { $0.id == id }),
                  let updated = change.applying(to: state.checkInItems[index]) else { return }
            state.checkInItems[index] = updated
            saved = true
        }
        if saved, case let .date(day) = change, !Calendar.current.isDateInToday(day) {
            workflowNotice = "已移到 \(day.formatted(.dateTime.month().day()))，可在日历或计划库查看"
        }
        return saved
    }

    @discardableResult
    func convertMemo(id: UUID, itemID: UUID? = nil, day: Date, category: RecordCategory) -> UUID? {
        var planID: UUID?
        mutateWorkflow { state in
            planID = PlanWorkflow.convertMemo(in: &state, memoID: id, itemID: itemID, day: day, category: category)
        }
        return planID
    }

    func copyPlan(_ id: UUID, to day: Date) {
        mutateWorkflow { state in
            guard let item = state.checkInItems.first(where: { $0.id == id }) else { return }
            state.checkInItems.append(PlanWorkflow.copied(item, to: day))
        }
        workflowNotice = "已复制为新的计划"
    }

    func saveTemplate(from id: UUID) {
        mutateWorkflow { state in
            guard let item = state.checkInItems.first(where: { $0.id == id }) else { return }
            let candidate = PlanTemplate(from: item)
            guard !state.planTemplates.contains(where: {
                $0.title == candidate.title && $0.category == candidate.category && $0.note == candidate.note &&
                $0.scheduleKind == candidate.scheduleKind && $0.hour == candidate.hour && $0.minute == candidate.minute &&
                $0.plannedMinutes == candidate.plannedMinutes && $0.plannedDurationEnabled == candidate.plannedDurationEnabled &&
                $0.reminderMinutesBefore == candidate.reminderMinutesBefore
            }) else { return }
            state.planTemplates.append(candidate)
        }
        workflowNotice = "已保存到计划模板"
    }

    func applyTemplate(_ id: UUID, on day: Date) {
        mutateWorkflow { state in
            guard let template = state.planTemplates.first(where: { $0.id == id }) else { return }
            state.checkInItems.append(template.plan(on: day))
        }
        workflowNotice = "已从模板添加计划"
    }

    func deleteTemplate(_ id: UUID) {
        mutateWorkflow { $0.planTemplates.removeAll { $0.id == id } }
    }

    func batchPlans(_ ids: Set<UUID>, day: Date? = nil, category: RecordCategory? = nil,
                    archived: Bool? = nil, nextWeekOf: Date? = nil) {
        var result: PlanWorkflowUndo?
        let blocked = focusBlockedPlanID
        mutateWorkflow { state in
            result = PlanWorkflow.batch(in: &state, ids: ids, day: day, category: category,
                archived: archived, nextWeekOf: nextWeekOf, blockedID: blocked)
        }
        if let undo = result, !undo.before.isEmpty {
            workflowUndo = PlanWorkflowUndo(before: undo.before.map(SharedPersistence.roundTrip),
                                            after: persistedPlans(undo.after))
        } else {
            workflowUndo = nil
        }
        workflowNotice = result?.before.isEmpty == false ? "已整理 \(result?.before.count ?? 0) 个计划，可撤销" : "没有可整理的计划，专注中的计划不会移动"
    }

    func undoWorkflow() {
        guard let undo = workflowUndo else { return }
        var count = 0
        let blocked = focusBlockedPlanID
        mutateWorkflow { count = undo.apply(to: &$0, blockedID: blocked) }
        workflowUndo = nil
        workflowNotice = "已撤销 \(count) 个计划的整理；后续已修改的计划保持不变"
    }

    /// Writes accepted drafts in one step and remembers how to take them back.
    /// `changing` replaces plans that already exist; `adding` appends new ones.
    /// Every write is also kept in 今天的整理 under `summary` (the notice when none is given).
    @discardableResult
    func commitDrafts(adding added: [CheckInItem] = [], changing changed: [CheckInItem] = [],
                      addingMemos memos: [MemoItem] = [], notice: String,
                      summary: String? = nil) -> UUID? {
        var before: [CheckInItem] = []
        var after: [CheckInItem] = []
        var inserted: [CheckInItem] = []
        var insertedMemos: [MemoItem] = []
        mutateWorkflow { state in
            for item in changed {
                guard let index = state.checkInItems.firstIndex(where: { $0.id == item.id }),
                      state.checkInItems[index] != item,
                      state.activeSession?.checkInItemID != item.id else { continue }
                before.append(state.checkInItems[index]); after.append(item)
                state.checkInItems[index] = item
            }
            for item in added where !state.checkInItems.contains(where: { $0.id == item.id }) {
                state.checkInItems.append(item); inserted.append(item)
            }
            for memo in memos where !state.memos.contains(where: { $0.id == memo.id }) {
                state.memos.append(memo); insertedMemos.append(memo)
            }
        }
        guard !inserted.isEmpty || !before.isEmpty || !insertedMemos.isEmpty else { return nil }
        // What an undo compares with is what was saved: normalized, and read
        // back the way storage reads it (whole seconds), not the values in memory.
        inserted = persistedPlans(inserted)
        after = persistedPlans(after)
        before = before.map(SharedPersistence.roundTrip)
        insertedMemos = insertedMemos.map { memo in
            SharedPersistence.roundTrip(snapshot.memos.first { $0.id == memo.id } ?? memo)
        }
        draftUndo = PlanDraftUndo(added: inserted, changed: PlanWorkflowUndo(before: before, after: after),
                                  addedMemos: insertedMemos)
        showDraftNotice(notice)
        let id = AIWriteLog.shared.record(summary: summary ?? notice, added: inserted, before: before, after: after,
                                          addedMemos: insertedMemos)
        draftWriteID = id
        return id
    }

    /// The plans as the last save stored them.
    private func persistedPlans(_ plans: [CheckInItem]) -> [CheckInItem] {
        plans.map { plan in SharedPersistence.roundTrip(snapshot.checkInItems.first { $0.id == plan.id } ?? plan) }
    }

    private func showDraftNotice(_ notice: String?) {
        draftNotice = notice
        draftNoticeID = UUID()
    }

    private var focusBlockedPlanID: UUID? {
        if let countUp { return countUp.planID }
        guard isPomodoroFocusActive else { return nil }
        return UUID(uuidString: SharedPersistence.sharedDefaults.string(forKey: PomodoroStorageKeys.linkedPlanID) ?? "")
    }

    func isBeingFocused(_ id: UUID) -> Bool {
        snapshot.activeSession?.checkInItemID == id || focusBlockedPlanID == id
    }

    func undoDrafts() {
        guard let undo = draftUndo else { return }
        var count = 0
        let blocked = focusBlockedPlanID
        mutateWorkflow { count = undo.apply(to: &$0, blockedID: blocked) }
        draftUndo = nil
        if let id = draftWriteID { AIWriteLog.shared.markUndone(id) }
        draftWriteID = nil
        showDraftNotice(AIWriteText.undoResult(undone: count, total: undo.total))
    }

    /// Takes back one write from 今天的整理, by the same rule as the undo bar:
    /// plans changed since stay as they are. Returns the sentence to show.
    @discardableResult
    func undoWrite(_ id: UUID) -> String? {
        guard let entry = AIWriteLog.shared.entry(id), !entry.undone else { return nil }
        var count = 0
        let blocked = focusBlockedPlanID
        mutateWorkflow { count = entry.undo.apply(to: &$0, blockedID: blocked) }
        AIWriteLog.shared.markUndone(id)
        if draftWriteID == id {
            draftUndo = nil
            draftNotice = nil
            draftWriteID = nil
        }
        return AIWriteText.undoResult(undone: count, total: entry.total)
    }

    func clearDraftNotice() {
        draftNotice = nil
        draftUndo = nil
        draftWriteID = nil
    }

    func saveWeeklyGoal(_ goal: WeeklyGoal) {
        guard PlanWorkflow.validWeekKey(goal.weekStart),
              goal.targetCount.map({ $0 > 0 }) ?? true,
              goal.targetMinutes.map({ $0 > 0 }) ?? true,
              goal.targetCount != nil || goal.targetMinutes != nil else { return }
        mutateWorkflow { state in
            state.weeklyGoals.removeAll { $0.id == goal.id || ($0.weekStart == goal.weekStart && $0.category == goal.category) }
            state.weeklyGoals.append(goal)
        }
    }

    func deleteWeeklyGoal(_ id: UUID) { mutateWorkflow { $0.weeklyGoals.removeAll { $0.id == id } } }

    func saveWeeklyReflection(_ reflection: WeeklyReflection) {
        guard PlanWorkflow.validWeekKey(reflection.weekStart) else { return }
        mutateWorkflow { state in
            state.weeklyReflections.removeAll { $0.weekStart == reflection.weekStart }
            state.weeklyReflections.append(reflection)
        }
    }

    /// A pomodoro focus counts as something already in progress, even though it
    /// is stored outside the snapshot.
    var isPomodoroFocusActive: Bool {
        PomodoroSharedState.hasActiveFocusClaim()
    }

    // MARK: - Stopwatch. Only transitions write defaults, never a display tick.

    @discardableResult
    func startCountUp(planID: UUID? = nil, at date: Date = Date()) -> Bool {
        guard countUp == nil else { return false }
        let defaults = SharedPersistence.sharedDefaults
        let started: CountUpSession? = SharedPersistence.withCurrentSnapshot { state in
            guard state.activeSession == nil, !isPomodoroFocusActive,
                  !defaults.bool(forKey: PomodoroStorageKeys.running),
                  defaults.integer(forKey: PomodoroStorageKeys.accumulated) == 0,
                  defaults.data(forKey: PomodoroStorageKeys.countUp) == nil else { return nil }
            var linked: CheckInItem?
            if let planID {
                let day = PlanAgenda(state.checkInItems, now: date, carriesOver: PlanSettingsKeys.carriesOverUnfinishedPlans).today
                linked = (day.daytime + day.evening).first { $0.id == planID && $0.status == .planned }
                guard linked != nil else { return nil }
            }
            let session = CountUpSession(at: date, plan: linked)
            guard let data = try? JSONEncoder().encode(session) else { return nil }
            defaults.set(data, forKey: PomodoroStorageKeys.countUp)
            defaults.synchronize()
            return session
        }
        countUp = started
        return started != nil
    }

    func pauseCountUp(at date: Date = Date()) {
        guard var timer = countUp, timer.isRunning else { return }
        timer.pause(at: date)
        updateCountUp(timer)
    }

    func resumeCountUp(at date: Date = Date()) {
        guard var timer = countUp, !timer.isRunning else { return }
        timer.resume(at: date)
        updateCountUp(timer)
    }

    private func updateCountUp(_ timer: CountUpSession?) {
        let defaults = SharedPersistence.sharedDefaults
        if let timer {
            guard let data = try? JSONEncoder().encode(timer) else { return }
            defaults.set(data, forKey: PomodoroStorageKeys.countUp)
        } else {
            defaults.removeObject(forKey: PomodoroStorageKeys.countUp)
        }
        countUp = timer
    }

    func finishCountUp(at date: Date = Date()) {
        guard let timer = countUp else { return }
        if timer.seconds(at: date) > 0 {
            let result = SharedPersistence.mutateReportingCommit { timer.finish(in: &$0, at: date) }
            guard result.didSave else { return }
            snapshot = result.snapshot
            reloadWidgets()
        }
        updateCountUp(nil)
    }

    func reload() {
        snapshot = SharedPersistence.load()
        // The timer may have been suspended for the entire undo interval.
        if !memoChanges.deletions.isEmpty {
            let requests = memoChanges.deletionRequests
            let current = memos
            if updateMemoDeletions({ $0.resumeDeletions(requests, matching: current, now: Date(), tick: .now) }) {
                _ = commitMemoChanges(flushEdits: false)
            }
        }
        refreshPlanNotifications()
    }

    func applyPreferenceChanges() {
        refreshPlanNotifications()
        reloadWidgets()
    }

    func startSession(
        title: String,
        category: RecordCategory,
        at date: Date = Date(),
        checkInItemID: UUID? = nil,
        plannedDurationMinutes: Int? = nil
    ) {
        guard snapshot.activeSession == nil, !isPomodoroFocusActive, countUp == nil else { return }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        snapshot = SharedPersistence.mutate { state in
            state.activeSession = ActiveSession(
                title: cleanTitle.isEmpty ? "专注记录" : cleanTitle,
                category: category,
                startedAt: date,
                checkInItemID: checkInItemID,
                plannedDurationMinutes: plannedDurationMinutes
            )
            if
                let checkInItemID,
                let index = state.checkInItems.firstIndex(where: { $0.id == checkInItemID })
            {
                state.checkInItems[index].status = .inProgress
                state.checkInItems[index].actualStartDate = date
            }
        }
        reloadWidgets()
    }

    func startCheckIn(id: UUID, at date: Date = Date()) {
        guard
            snapshot.activeSession == nil,
            let item = snapshot.checkInItems.first(where: { $0.id == id }),
            item.status == .planned
        else { return }
        startSession(
            title: item.title,
            category: item.category,
            at: date,
            checkInItemID: item.id,
            plannedDurationMinutes: item.plannedDurationMinutes
        )
    }

    func stopSession(at date: Date = Date()) {
        guard snapshot.activeSession != nil else { return }
        snapshot = SharedPersistence.mutate { state in
            guard let active = state.activeSession else { return }
            state.records.append(
                TimeRecord(
                    title: active.title,
                    category: active.category,
                    startDate: active.startedAt,
                    endDate: max(date, active.startedAt.addingTimeInterval(1)),
                    checkInItemID: active.checkInItemID
                )
            )
            if
                let itemID = active.checkInItemID,
                let index = state.checkInItems.firstIndex(where: { $0.id == itemID })
            {
                state.checkInItems[index].status = .completed
                state.checkInItems[index].actualStartDate = active.startedAt
                state.checkInItems[index].actualEndDate = max(date, active.startedAt.addingTimeInterval(1))
                state.checkInItems[index].completedAt = date
                let completedItem = state.checkInItems[index]
                PlanRecurrenceEngine.appendSuccessorIfNeeded(
                    after: completedItem,
                    to: &state.checkInItems
                )
            }
            state.activeSession = nil
        }
        refreshPlanNotifications()
        reloadWidgets()
    }

    func saveCheckIn(_ item: CheckInItem) {
        snapshot = SharedPersistence.mutate { state in
            if item.kind == .completedLog {
                let actualStart = item.actualStartDate ?? item.scheduledStart
                let actualEnd: Date
                if item.effectiveScheduleKind == .exactTime {
                    guard
                        let preciseEnd = item.actualEndDate,
                        preciseEnd > actualStart
                    else { return }
                    actualEnd = preciseEnd
                } else {
                    actualEnd = actualStart
                }
                let originalPlanIndex = state.checkInItems.firstIndex {
                    $0.id == item.id && $0.kind == .planned
                }
                state.records.removeAll { $0.checkInItemID == item.id }
                state.records.append(
                    TimeRecord(
                        title: item.title,
                        category: item.category,
                        startDate: actualStart,
                        endDate: actualEnd,
                        note: item.note,
                        checkInItemID: item.id,
                        scheduleKind: item.effectiveScheduleKind
                    )
                )

                if let originalPlanIndex {
                    // Switching an existing plan to “记录已做” completes that
                    // occurrence and keeps its plan history. A brand-new
                    // completed log, by contrast, remains only a time record.
                    var completedPlan = state.checkInItems[originalPlanIndex]
                    completedPlan.title = item.title
                    completedPlan.category = item.category
                    completedPlan.note = item.note
                    completedPlan.status = .completed
                    completedPlan.actualStartDate = actualStart
                    completedPlan.actualEndDate = actualEnd
                    completedPlan.completedAt = actualEnd
                    completedPlan.detailsConfigured = true
                    state.checkInItems[originalPlanIndex] = completedPlan
                    PlanRecurrenceEngine.appendSuccessorIfNeeded(
                        after: completedPlan,
                        to: &state.checkInItems
                    )
                } else {
                    // Clean up shadow items produced by versions before v1.13.
                    state.checkInItems.removeAll { $0.id == item.id }
                }
            } else if let index = state.checkInItems.firstIndex(where: { $0.id == item.id }) {
                state.checkInItems[index] = item
            } else {
                state.checkInItems.append(item)
            }
        }
        refreshPlanNotifications()
        reloadWidgets()
    }

    func addCheckInToCalendar(id: UUID) async throws {
        guard var item = checkInItems.first(where: { $0.id == id }) else { return }
        guard item.calendarEventIdentifier == nil else { return }
        item.calendarSyncEnabled = true
        item.detailsConfigured = true
        item.calendarEventIdentifier = try await CalendarSyncService.shared.addEvent(for: item)
        saveCheckIn(item)
    }

    func toggleCheckIn(id: UUID, at date: Date = Date()) {
        snapshot = SharedPersistence.mutate { state in
            guard let index = state.checkInItems.firstIndex(where: { $0.id == id }) else { return }

            if state.checkInItems[index].isCompleted {
                let completedItem = state.checkInItems[index]
                PlanRecurrenceEngine.removePendingSuccessorIfNeeded(
                    after: completedItem,
                    from: &state.checkInItems
                )
                guard
                    let restoredIndex = state.checkInItems.firstIndex(where: { $0.id == id })
                else { return }
                state.checkInItems[restoredIndex].status = .planned
                state.checkInItems[restoredIndex].completedAt = nil
                state.checkInItems[restoredIndex].actualStartDate = nil
                state.checkInItems[restoredIndex].actualEndDate = nil
                PlanCompletionReversion.removeCompletionRecord(
                    for: completedItem,
                    from: &state.records
                )
            } else if state.checkInItems[index].status == .skipped {
                let skippedItem = state.checkInItems[index]
                PlanRecurrenceEngine.removePendingSuccessorIfNeeded(
                    after: skippedItem,
                    from: &state.checkInItems
                )
                guard
                    let restoredIndex = state.checkInItems.firstIndex(where: { $0.id == id })
                else { return }
                state.checkInItems[restoredIndex].status = .planned
                state.checkInItems[restoredIndex].completedAt = nil
            } else if state.activeSession?.checkInItemID == id {
                guard let active = state.activeSession else { return }
                let safeEndDate = max(date, active.startedAt.addingTimeInterval(1))
                state.records.append(
                    TimeRecord(
                        title: active.title,
                        category: active.category,
                        startDate: active.startedAt,
                        endDate: safeEndDate,
                        checkInItemID: id
                    )
                )
                state.checkInItems[index].status = .completed
                state.checkInItems[index].actualStartDate = active.startedAt
                state.checkInItems[index].actualEndDate = safeEndDate
                state.checkInItems[index].completedAt = date
                state.activeSession = nil
                let completedItem = state.checkInItems[index]
                PlanRecurrenceEngine.appendSuccessorIfNeeded(
                    after: completedItem,
                    to: &state.checkInItems
                )
            } else {
                state.checkInItems[index].status = .completed
                state.checkInItems[index].completedAt = date
                let completedItem = state.checkInItems[index]
                PlanRecurrenceEngine.appendSuccessorIfNeeded(
                    after: completedItem,
                    to: &state.checkInItems
                )
            }
        }
        refreshPlanNotifications()
        reloadWidgets()
    }

    func skipCheckIn(id: UUID, at date: Date = Date()) {
        snapshot = SharedPersistence.mutate { state in
            guard
                state.activeSession?.checkInItemID != id,
                let index = state.checkInItems.firstIndex(where: { $0.id == id }),
                !state.checkInItems[index].isCompleted
            else { return }
            state.checkInItems[index].status = .skipped
            state.checkInItems[index].completedAt = date
            let skippedItem = state.checkInItems[index]
            PlanRecurrenceEngine.appendSuccessorIfNeeded(
                after: skippedItem,
                to: &state.checkInItems
            )
        }
        refreshPlanNotifications()
        reloadWidgets()
    }

    func postponeCheckIn(id: UUID, byDays days: Int = 1) {
        guard days > 0 else { return }
        snapshot = SharedPersistence.mutate { state in
            guard
                state.activeSession?.checkInItemID != id,
                let index = state.checkInItems.firstIndex(where: { $0.id == id }),
                !state.checkInItems[index].isCompleted
            else { return }
            let current = state.checkInItems[index].scheduledStart
            state.checkInItems[index].scheduledStart = Calendar.current.date(
                byAdding: .day,
                value: days,
                to: current
            ) ?? current.addingTimeInterval(TimeInterval(days * 24 * 60 * 60))
            state.checkInItems[index].status = .planned
            state.checkInItems[index].completedAt = nil
            state.checkInItems[index].actualStartDate = nil
            state.checkInItems[index].actualEndDate = nil
        }
        refreshPlanNotifications()
        reloadWidgets()
    }

    func deleteCheckIn(id: UUID) {
        snapshot = SharedPersistence.mutate { state in
            state.checkInItems.removeAll { $0.id == id }
            state.records.removeAll { $0.checkInItemID == id }
            if state.activeSession?.checkInItemID == id {
                state.activeSession = nil
            }
        }
        clearPomodoroLink(matching: id)
        refreshPlanNotifications()
        reloadWidgets()
    }

    /// Drops a dangling pomodoro link so a deleted plan cannot be "completed"
    /// later by a timer that is still counting against its identifier.
    private func clearPomodoroLink(matching id: UUID) {
        let defaults = SharedPersistence.sharedDefaults
        guard
            defaults.string(forKey: PomodoroStorageKeys.linkedPlanID) == id.uuidString
        else { return }
        defaults.set("", forKey: PomodoroStorageKeys.linkedPlanID)
    }

    func checkIns(on date: Date, calendar: Calendar = .current) -> [CheckInItem] {
        checkInItems.filter { calendar.isDate($0.scheduledStart, inSameDayAs: date) }
    }

    func nextPlannedCheckIn(now: Date = Date(), calendar: Calendar = .current) -> CheckInItem? {
        let today = checkInItems
            .filter {
                $0.isVisibleInChecklist(on: now, calendar: calendar)
                    && ($0.status == .planned || $0.status == .inProgress)
            }
        return today.sorted { $0.scheduledStart < $1.scheduledStart }.first
    }

    /// Closes a widget-started session into a real record without completing
    /// its plan, because the user is handing that work over to the pomodoro
    /// rather than finishing it. The minutes stay, the plan stays open.
    func yieldActiveSession(at date: Date = Date()) {
        guard snapshot.activeSession != nil else { return }
        snapshot = SharedPersistence.mutate { state in
            guard let active = state.activeSession else { return }
            let safeEnd = max(date, active.startedAt.addingTimeInterval(1))
            if safeEnd.timeIntervalSince(active.startedAt) >= 60 {
                state.records.append(
                    TimeRecord(
                        title: active.title,
                        category: active.category,
                        startDate: active.startedAt,
                        endDate: safeEnd,
                        note: "由桌面小组件记录",
                        checkInItemID: active.checkInItemID
                    )
                )
            }
            if
                let itemID = active.checkInItemID,
                let index = state.checkInItems.firstIndex(where: { $0.id == itemID }),
                state.checkInItems[index].status == .inProgress
            {
                state.checkInItems[index].status = .planned
                state.checkInItems[index].actualStartDate = nil
                state.checkInItems[index].actualEndDate = nil
            }
            state.activeSession = nil
        }
        reloadWidgets()
    }

    /// Marks a plan as 进行中 because a pomodoro focus just started on it.
    func beginPomodoroFocus(id: UUID, at date: Date = Date()) {
        snapshot = SharedPersistence.mutate { state in
            guard
                let index = state.checkInItems.firstIndex(where: { $0.id == id }),
                state.checkInItems[index].status == .planned
            else { return }
            state.checkInItems[index].status = .inProgress
            state.checkInItems[index].actualStartDate = date
        }
        reloadWidgets()
    }

    /// Hands a plan back to the checklist after an abandoned focus. Completed
    /// plans are left alone — the focus finished, it was only the link that ended.
    func releasePomodoroFocus(id: UUID) {
        snapshot = SharedPersistence.mutate { state in
            guard
                let index = state.checkInItems.firstIndex(where: { $0.id == id }),
                state.checkInItems[index].status == .inProgress
            else { return }
            state.checkInItems[index].status = .planned
            state.checkInItems[index].actualStartDate = nil
            state.checkInItems[index].actualEndDate = nil
        }
        reloadWidgets()
    }

    /// The single entry point for turning focus time into stored data.
    ///
    /// `completesPlan` separates a phase that ran to its end (the plan is done,
    /// and a repeating plan generates its successor) from an abandoned one,
    /// where the minutes were still real but the plan returns to the checklist.
    func recordFocusSession(
        title: String,
        category: RecordCategory,
        startDate: Date,
        endDate: Date,
        linkedCheckInID: UUID?,
        completesPlan: Bool
    ) {
        snapshot = SharedPersistence.mutate { state in
            FocusSessionEngine.record(
                title: title,
                category: category,
                startDate: startDate,
                endDate: endDate,
                linkedCheckInID: linkedCheckInID,
                completesPlan: completesPlan,
                records: &state.records,
                checkInItems: &state.checkInItems
            )
        }
        refreshPlanNotifications()
        reloadWidgets()
    }

    func completePomodoro(
        title: String,
        category: RecordCategory,
        startDate: Date,
        endDate: Date,
        linkedCheckInID: UUID?
    ) {
        recordFocusSession(
            title: title,
            category: category,
            startDate: startDate,
            endDate: endDate,
            linkedCheckInID: linkedCheckInID,
            completesPlan: true
        )
    }

    func importBackup(_ data: Data) throws {
        guard countUp == nil else {
            throw NSError(domain: "Moji", code: 1, userInfo: [NSLocalizedDescriptionKey: "请先结束当前计时，再恢复备份"])
        }
        guard flushMemoEdits(), let memoJournal else { throw CocoaError(.fileWriteUnknown) }
        _ = try SharedPersistence.previewBackup(data)
        try memoJournal.invalidateForRestore(&memoChanges)
        scheduleMemoChanges()
        snapshot = try SharedPersistence.importBackup(data)
        refreshPlanNotifications()
        reloadWidgets()
    }

    // MARK: - Autosaving editor. The existing explicit save/cancel editor stays opt-in.

    var visibleMemos: [MemoItem] { memos.filter { !pendingMemoDeletions.contains($0.id) } }

    private func recoverMemoDrafts() {
        do {
            let application = try FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true)
            let journal = MemoDraftJournal(directory: application.appendingPathComponent("MemoDrafts", isDirectory: true))
            let drafts = try journal.recover()
            memoJournal = journal
            for draft in drafts {
                memoChanges.edit(draft, at: draft.updatedAt, tick: .now)
            }
            let current = memos
            try journal.recoverDeletions(&memoChanges, matching: current)
        } catch {
            memoWriteError = "备忘草稿或待删除记录暂时无法读取"
        }
        // This also schedules the remainder of a not-yet-expired undo window.
        flushMemoEdits()
    }

    /// Supply the same id throughout an edit, including for a newly created note.
    func editMemo(_ memo: MemoItem, at date: Date = Date()) {
        memoChanges.edit(memo, at: date, tick: .now)
        checkpointMemoDrafts()
        scheduleMemoChanges()
    }

    @discardableResult
    private func checkpointMemoDrafts() -> Bool {
        do {
            try memoJournal?.publish(memoChanges.drafts)
            return true
        } catch {
            memoWriteError = "备忘草稿暂时无法写入"
            return false
        }
    }

    /// Backgrounding, export and other flushes never end a temporarily empty edit.
    @discardableResult
    func flushMemoEdits() -> Bool {
        commitMemoChanges(flushEdits: true)
    }

    /// Only the editor that actually closed can turn its cleared text into a deletion.
    @discardableResult
    func finishMemoEditing(id: UUID) -> Bool {
        guard flushMemoEdits() else { return false }
        guard memoChanges.cleared.contains(id) else { return true }
        let stored = memos.first { $0.id == id }
        guard checkpointMemoDrafts() else { return false }
        return updateMemoDeletions { $0.finishEditing(id, stored: stored, tick: .now) }
    }

    @discardableResult
    func requestMemoDeletion(id: UUID) -> Bool {
        guard flushMemoEdits(), let stored = memos.first(where: { $0.id == id }),
              checkpointMemoDrafts() else { return false }
        return updateMemoDeletions { $0.requestDelete(stored, tick: .now) }
    }

    @discardableResult
    func undoMemoDeletion(id: UUID) -> Bool {
        var undone = false
        let saved = updateMemoDeletions { undone = $0.undo(id, tick: .now) }
        return saved && undone
    }

    private func updateMemoDeletions(_ update: (inout MemoChanges) -> Void) -> Bool {
        do {
            guard let memoJournal else { throw CocoaError(.fileWriteUnknown) }
            try memoJournal.updateDeletions(&memoChanges, update)
            scheduleMemoChanges()
            return true
        } catch {
            memoWriteError = "备忘删除或撤销未能保存，请检查可用空间"
            return false
        }
    }

    private func scheduleMemoChanges() {
        let pending = Set(memoChanges.deletions.keys)
        if pendingMemoDeletions != pending { pendingMemoDeletions = pending }
        memoDeadlineTask?.cancel()
        memoDeadlineTask = nil
        guard let deadline = memoChanges.nextDeadline else { return }
        memoDeadlineTask = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard !Task.isCancelled else { return }
            _ = self?.commitMemoChanges(flushEdits: false)
        }
    }

    private func commitMemoChanges(flushEdits: Bool) -> Bool {
        let batch = memoChanges.due(at: .now, flushEdits: flushEdits)
        if batch.isEmpty {
            scheduleMemoChanges()
            return true
        }
        let result = SharedPersistence.mutateReportingCommit { batch.apply(to: &$0) }
        guard result.didSave else {
            // No retry loop on a full disk or a newer schema. Retain the journal.
            memoDeadlineTask?.cancel()
            pendingMemoDeletions.subtract(batch.deletes.keys)
            memoWriteError = "备忘未能保存，请检查可用空间和数据版本"
            return false
        }
        memoChanges.committed(batch)
        memoWriteError = nil
        // A kill between the snapshot commit and this cleanup is safe. Replay
        // requires the same memo to still exist, and never inserts its old text.
        if !batch.deletes.isEmpty {
            do { try memoJournal?.saveDeletions(memoChanges.deletionRequests) }
            catch { memoWriteError = "待删除记录暂时无法清理" }
        }
        checkpointMemoDrafts()
        snapshot = result.snapshot
        scheduleMemoChanges()
        reloadWidgets()
        return true
    }

    private func supersedeMemoChanges(id: UUID) {
        guard memoChanges.edits[id] != nil || memoChanges.deletions[id] != nil || memoChanges.cleared.contains(id) else { return }
        if updateMemoDeletions({ $0.forget(id) }) { checkpointMemoDrafts() }
    }

    func saveMemo(_ memo: MemoItem) {
        let result = SharedPersistence.mutateReportingCommit { state in
            if let index = state.memos.firstIndex(where: { $0.id == memo.id }) {
                state.memos[index] = memo
            } else {
                state.memos.append(memo)
            }
        }
        guard result.didSave else {
            memoWriteError = "备忘未能保存，请检查可用空间和数据版本"
            return
        }
        snapshot = result.snapshot
        supersedeMemoChanges(id: memo.id)
        reloadWidgets()
    }

    func toggleMemoPin(id: UUID, at date: Date = Date()) {
        guard flushMemoEdits() else { return }
        snapshot = SharedPersistence.mutate { state in
            guard let index = state.memos.firstIndex(where: { $0.id == id }) else { return }
            state.memos[index].isPinned.toggle()
            state.memos[index].updatedAt = date
        }
        reloadWidgets()
    }

    func deleteMemo(id: UUID) {
        let result = SharedPersistence.mutateReportingCommit { state in
            state.memos.removeAll { $0.id == id }
        }
        guard result.didSave else {
            memoWriteError = "备忘未能删除，请检查可用空间和数据版本"
            return
        }
        snapshot = result.snapshot
        supersedeMemoChanges(id: id)
        reloadWidgets()
    }

    func saveRecord(_ record: TimeRecord) {
        snapshot = SharedPersistence.mutate { state in
            if let index = state.records.firstIndex(where: { $0.id == record.id }) {
                state.records[index] = record
            } else {
                state.records.append(record)
            }
        }
        reloadWidgets()
    }

    func deleteRecord(id: UUID) {
        snapshot = SharedPersistence.mutate { state in
            TimeRecordDeletionEngine.remove(
                recordID: id,
                from: &state.records,
                checkInItems: &state.checkInItems
            )
        }
        refreshPlanNotifications()
        reloadWidgets()
    }

    func saveCountdown(_ event: CountdownEvent) {
        var normalized = event
        normalized.targetDate = Calendar.current.startOfDay(for: event.targetDate)
        snapshot = SharedPersistence.mutate { state in
            if let index = state.countdowns.firstIndex(where: { $0.id == normalized.id }) {
                state.countdowns[index] = normalized
            } else {
                normalized.sortOrder = (
                    state.countdowns.compactMap(\.sortOrder).max() ?? -1
                ) + 1
                state.countdowns.append(normalized)
            }
        }
        reloadWidgets()
    }

    func reorderCountdowns(orderedIDs: [UUID]) {
        snapshot = SharedPersistence.mutate { state in
            state.countdowns = CountdownOrdering.applyingVisibleOrder(
                orderedIDs,
                to: state.countdowns
            )
        }
        reloadWidgets()
    }

    func addCountdownToCalendar(id: UUID) async throws {
        guard var event = countdowns.first(where: { $0.id == id }) else { return }
        guard event.calendarEventIdentifier == nil else { return }
        event.calendarSyncEnabled = true
        event.calendarEventIdentifier = try await CalendarSyncService.shared.addEvent(for: event)
        saveCountdown(event)
    }

    func deleteCountdown(id: UUID) {
        snapshot = SharedPersistence.mutate { state in
            state.countdowns.removeAll { $0.id == id }
        }
        reloadWidgets()
    }

    func todayRecords(now: Date = Date(), calendar: Calendar = .current) -> [TimeRecord] {
        records.filter { calendar.isDate($0.startDate, inSameDayAs: now) }
    }

    func minutesToday(now: Date = Date()) -> Int {
        let summary = WeeklyAnalytics.summary(records: records, containing: now)
        return summary.days.first(where: { Calendar.current.isDate($0.date, inSameDayAs: now) })?.totalMinutes ?? 0
    }

    func nextCountdown(now: Date = Date()) -> CountdownEvent? {
        CountdownOrdering.next(countdowns, relativeTo: now)
    }

    /// Every write path already funnels through here, so this is the one place
    /// that has to remember to refresh the off-device copy.
    private func reloadWidgets() {
        WidgetCenter.shared.reloadAllTimelines()
        ExternalBackupService.shared.scheduleBackup()
    }

    /// True on a fresh install — the signal that a re-sign wiped the sandbox
    /// and the user should be offered a restore.
    var isEmpty: Bool {
        snapshot.checkInItems.isEmpty
            && snapshot.records.isEmpty
            && snapshot.countdowns.isEmpty
            && snapshot.memos.isEmpty
            && snapshot.planTemplates.isEmpty
            && snapshot.weeklyGoals.isEmpty
            && snapshot.weeklyReflections.isEmpty
    }

    private func refreshPlanNotifications() {
        let items = snapshot.checkInItems
        let previous = planNotificationSyncTask
        planNotificationSyncTask = Task {
            // Reminder sync removes and recreates the whole plan set. Running
            // snapshots concurrently lets an older task finish last and restore
            // stale reminders, so writes are deliberately chained in order.
            await previous?.value
            await PlanNotificationService.shared.syncPlanReminders(items)
        }
    }
}
