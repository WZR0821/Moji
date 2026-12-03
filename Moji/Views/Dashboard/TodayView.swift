import SwiftUI

/// 今天: the first tab. It keeps nothing of its own — a line written here is a
/// memo (墨点) or one of today's plans (圆圈), the same records the 备忘 and
/// 计划 tabs show. The ensō is the one pomodoro timer, started from here.
struct TodayView: View {
    @ObservedObject var store: PlanStore
    @ObservedObject var pomodoro: PomodoroEngine
    var openTab: (RootTab) -> Void
    var openPlan: (UUID) -> Void

    @AppStorage(TodaySettingsKeys.entryKind, store: SharedPersistence.sharedDefaults)
    private var entryKindRaw = TodayEntryKind.jot.rawValue
    @AppStorage(PlanSettingsKeys.inkMotionLevel, store: SharedPersistence.sharedDefaults)
    private var inkMotionLevelRaw = InkMotionLevel.full.rawValue
    @AppStorage(PlanSettingsKeys.hapticsEnabled, store: SharedPersistence.sharedDefaults)
    private var hapticsEnabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var text = ""
    @State private var isFieldFocused = false
    @State private var freshIDs: Set<UUID> = []
    @State private var editingMemo: MemoItem?
    @State private var deletingMemo: MemoItem?
    @State private var showsFinished = false
    @State private var saveFeedback = 0
    @State private var now = Date()
    @State private var hasAppeared = false

    private static let visibleJotLimit = 6

    private var kind: TodayEntryKind { TodayEntryKind(rawValue: entryKindRaw) ?? .jot }

    private var motion: TodayMotion {
        TodayMotion(level: InkMotionLevel(rawValue: inkMotionLevelRaw) ?? .full, reduceMotion: reduceMotion)
    }

    // MARK: - What the page shows

    /// Memos started today, newest first. A memo already turned into a plan as a
    /// whole shows as that plan instead, so the same line is never listed twice.
    private var todayJots: [MemoItem] {
        let calendar = Calendar.current
        let converted = Set(
            store.checkInItems
                .filter { $0.sourceMemoChecklistItemID == nil }
                .compactMap(\.sourceMemoID)
        )
        return store.memos
            .filter { calendar.isDate($0.createdAt, inSameDayAs: now) && !converted.contains($0.id) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// The same open plans as 计划's 今日计划, in time order.
    private var pendingPlans: [CheckInItem] {
        store.checkInItems
            .filter {
                $0.kind == .planned
                    && ($0.status == .planned || $0.status == .inProgress)
                    && $0.isVisibleInChecklist(on: now)
            }
            .sorted {
                if $0.scheduledStart != $1.scheduledStart { return $0.scheduledStart < $1.scheduledStart }
                return $0.createdAt < $1.createdAt
            }
    }

    /// Finished or skipped today, as 计划's 今日已结束 counts them.
    private var finishedPlans: [CheckInItem] {
        let calendar = Calendar.mojiISO
        return store.checkInItems
            .filter {
                $0.kind == .planned
                    && $0.isArchived != true
                    && ($0.isCompleted || $0.status == .skipped)
                    && calendar.isDate($0.completedAt ?? $0.scheduledStart, inSameDayAs: now)
            }
            .sorted { ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt) }
    }

    /// The two nearest dates still to come, a marked one first.
    private var upcomingCountdowns: [TodayCountdown] {
        let calendar = Calendar.current
        let upcoming = store.countdowns.filter { !$0.hasPassed(relativeTo: now, calendar: calendar) }
        return CountdownOrdering.sorted(upcoming, mode: .date, relativeTo: now, calendar: calendar)
            .prefix(2)
            .map { event in
                let days = CountdownDayCalculator.count(
                    to: event.occurrenceDate(relativeTo: now, calendar: calendar),
                    from: now,
                    includesToday: event.countsToday,
                    calendar: calendar
                )
                return TodayCountdown(id: event.id, title: event.title, days: days.magnitude)
            }
    }

    // MARK: - Page

    var body: some View {
        let jots = todayJots
        let shownJots = Array(jots.prefix(Self.visibleJotLimit))
        let plans = pendingPlans
        let finished = finishedPlans

        List {
            header
                .todayRow(top: 18, bottom: 6)
                .todayEntrance(order: 0, motion: motion, enabled: !hasAppeared)

            if !upcomingCountdowns.isEmpty {
                countdownLine
                    .todayRow(top: 4, bottom: 10)
                    .todayEntrance(order: 1, motion: motion, enabled: !hasAppeared)
            }

            entryField
                .todayRow(top: 6, bottom: 10)
                .todayEntrance(order: 2, motion: motion, enabled: !hasAppeared)

            ForEach(Array(shownJots.enumerated()), id: \.element.id) { index, memo in
                jotRow(memo)
                    .todayRow()
                    .todayEntrance(order: 3 + index, motion: motion, enabled: !hasAppeared)
            }

            if jots.count > shownJots.count {
                Button { openTab(.memos) } label: {
                    Text("今天还记了 \(jots.count - shownJots.count) 条，在备忘里")
                        .font(.footnote)
                        .foregroundStyle(Color.planSecondary)
                        .padding(.leading, TodayLayout.markWidth)
                        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .todayRow()
            }

            if !shownJots.isEmpty {
                InkBrushDivider(seed: 7)
                    .frame(height: 12)
                    .opacity(0.55)
                    .todayRow(top: 10, bottom: 6)
            }

            ForEach(Array(plans.enumerated()), id: \.element.id) { index, item in
                TodayPlanRow(
                    item: item,
                    now: now,
                    motion: motion,
                    isFresh: freshIDs.contains(item.id),
                    hapticsEnabled: hapticsEnabled,
                    complete: { completePlan(item) },
                    open: { openPlan(item.id) }
                )
                .todayRow()
                .todayEntrance(order: 4 + shownJots.count + index, motion: motion, enabled: !hasAppeared)
                .contextMenu { planMenu(item) }
                .swipeActions(edge: .trailing) {
                    Button { postpone(item) } label: { Label("明天", systemImage: "arrow.turn.down.right") }
                        .tint(Color.planSecondary)
                }
            }

            if plans.isEmpty && finished.isEmpty && shownJots.isEmpty {
                Text("今天留白。写下的会留在这里。")
                    .font(.subheadline)
                    .foregroundStyle(Color.planSecondary)
                    .padding(.leading, TodayLayout.markWidth)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .todayRow(top: 4)
            } else if plans.isEmpty && finished.isEmpty {
                Text("今天没有要做的事")
                    .font(.subheadline)
                    .foregroundStyle(Color.planSecondary)
                    .padding(.leading, TodayLayout.markWidth)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .todayRow()
            }

            if !finished.isEmpty {
                finishedToggle(count: finished.count)
                    .todayRow(top: 2)
                if showsFinished {
                    ForEach(finished) { item in
                        TodayFinishedRow(item: item) {
                            withAnimation(motion.animation(.easeInOut(duration: 0.28))) {
                                store.toggleCheckIn(id: item.id)
                            }
                        }
                        .todayRow()
                        .transition(.opacity)
                    }
                }
            }

            Color.clear.frame(height: 40).todayRow()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .environment(\.defaultMinListRowHeight, 1)
        .background { InkWashBackground() }
        .sheet(item: $editingMemo) { MemoEditorView(store: store, memo: $0) }
        .alert(
            "删除这则备忘？",
            isPresented: Binding(get: { deletingMemo != nil }, set: { if !$0 { deletingMemo = nil } })
        ) {
            Button("取消", role: .cancel) { deletingMemo = nil }
            Button("删除", role: .destructive) {
                if let memo = deletingMemo {
                    withAnimation(motion.animation(.easeInOut(duration: 0.28))) { store.deleteMemo(id: memo.id) }
                }
                deletingMemo = nil
            }
        } message: { Text("删除后无法撤销。") }
        .sensoryFeedback(.impact(weight: .light), trigger: saveFeedback) { _, _ in hapticsEnabled }
        .onAppear {
            now = Date()
            store.reload()
            guard !hasAppeared else { return }
            // Rows fade in once per launch, not every time the tab is shown.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { hasAppeared = true }
#if DEBUG
            applyQAState()
#endif
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = Date() }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("今天")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Color.planPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(TodayDateText.line(for: now))
                    .font(.footnote)
                    .foregroundStyle(Color.planSecondary)
            }
            Spacer(minLength: 8)
            TodayEnsoButton(
                pomodoro: pomodoro,
                motion: motion,
                hapticsEnabled: hapticsEnabled,
                openFocus: { NotificationCenter.default.post(name: .mojiOpenPomodoro, object: nil) }
            )
        }
    }

    private var countdownLine: some View {
        let items = upcomingCountdowns
        return Button { openTab(.countdowns) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                if let first = items.first {
                    // Label in grey, value in ink; vermilion only inside three
                    // days, the same rule the 倒数日 list uses.
                    let tint = first.days <= 3 ? Color.planVermilion : Color.planPrimary
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(first.title)
                            .font(.subheadline)
                            .foregroundStyle(Color.planSecondary)
                            .lineLimit(1)
                        if first.days == 0 {
                            Text("今天")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(tint)
                        } else {
                            Text("\(first.days)")
                                .font(.system(size: 28, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(tint)
                                .contentTransition(.numericText(countsDown: true))
                            Text("天")
                                .font(.subheadline)
                                .foregroundStyle(Color.planSecondary)
                        }
                    }
                    .layoutPriority(1)
                }
                if items.count > 1 {
                    let second = items[1]
                    Text(second.days == 0 ? "\(second.title) 今天" : "\(second.title) \(second.days) 天")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Color.planSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(items.map { $0.days == 0 ? "\($0.title)，今天" : "\($0.title)，还有 \($0.days) 天" }.joined(separator: "；"))
        .accessibilityHint("打开时刻")
    }

    // MARK: - Writing

    private var entryField: some View {
        HStack(spacing: 0) {
            Button(action: toggleKind) {
                TodayKindMark(kind: kind, motion: motion)
                    .frame(width: TodayLayout.markWidth, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(kind == .jot ? "现在记成随手记" : "现在记成今天要做")
            .accessibilityHint(kind == .jot ? "改成今天要做" : "改成随手记")

            IMESafeTextField(
                placeholder: kind == .jot ? "写点什么" : "写一件今天要做的事",
                text: $text,
                isFocused: $isFieldFocused,
                keepsFocusOnSubmit: true,
                accessibilityIdentifier: "today.entry",
                onSubmit: save,
                textStyle: .title3
            )
            .frame(height: 44)
        }
        .overlay(alignment: .bottom) {
            TodayBrushUnderline(isActive: isFieldFocused, motion: motion)
                .frame(height: 14)
                .offset(y: 8)
        }
        .padding(.bottom, 6)
    }

    private func toggleKind() {
        withAnimation(motion.animation(.spring(response: 0.34, dampingFraction: 0.62))) {
            entryKindRaw = (kind == .jot ? TodayEntryKind.todo : .jot).rawValue
        }
    }

    private func save() {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let id: UUID
        let insertion = motion.animation(.spring(response: 0.42, dampingFraction: 0.86))
        switch kind {
        case .jot:
            let memo = MemoItem(content: clean)
            id = memo.id
            withAnimation(insertion) { store.saveMemo(memo) }
        case .todo:
            let today = Calendar.current.startOfDay(for: Date())
            let category = defaultCategory
            let plan = CheckInItem(
                title: clean,
                category: category,
                scheduledStart: today,
                plannedMinutes: MojiLocalRules.typicalMinutes(for: category, snapshot: store.snapshot) ?? 25,
                scheduleKind: .allDay,
                detailsConfigured: false
            )
            id = plan.id
            withAnimation(insertion) { store.saveCheckIn(plan) }
        }
        text = ""
        isFieldFocused = true
        saveFeedback += 1
        markFresh(id)
    }

    private func markFresh(_ id: UUID) {
        guard !motion.isOff else { return }
        freshIDs.insert(id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { freshIDs.remove(id) }
    }

    private var defaultCategory: RecordCategory {
        RecordCategory(
            rawValue: SharedPersistence.sharedDefaults.string(forKey: PlanSettingsKeys.defaultCategory) ?? ""
        ) ?? .study
    }

    // MARK: - Rows

    private func jotRow(_ memo: MemoItem) -> some View {
        let isFresh = freshIDs.contains(memo.id)
        return Button { editingMemo = memo } label: {
            HStack(alignment: .center, spacing: 0) {
                TodayJotDot(seed: TodayLayout.seed(memo.id), isFresh: isFresh, motion: motion)
                    .frame(width: TodayLayout.markWidth, height: 24)
                Text(TodayText.jot(memo))
                    .font(.system(size: 17))
                    .foregroundStyle(Color.planPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .modifier(TodayWriteIn(isFresh: isFresh, motion: motion))
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("随手记：\(TodayText.jot(memo))")
        .accessibilityHint("打开这则备忘")
        .swipeActions(edge: .leading) {
            Button { schedule(memo) } label: { Label("排进今天", systemImage: "circle") }
                .tint(Color.planPrimary)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { deletingMemo = memo } label: { Label("删除", systemImage: "trash") }
        }
        .contextMenu {
            Button { schedule(memo) } label: { Label("排进今天", systemImage: "circle") }
            Button { store.toggleMemoPin(id: memo.id) } label: {
                Label(memo.isPinned ? "取消置顶" : "置顶", systemImage: memo.isPinned ? "pin.slash" : "pin")
            }
            Button(role: .destructive) { deletingMemo = memo } label: { Label("删除", systemImage: "trash") }
        }
    }

    /// The memo stays in 备忘; today gets a plan made from it, which then stands
    /// in for it on this page.
    private func schedule(_ memo: MemoItem) {
        var planID: UUID?
        withAnimation(motion.animation(.spring(response: 0.42, dampingFraction: 0.86))) {
            planID = store.convertMemo(id: memo.id, day: Calendar.current.startOfDay(for: Date()), category: defaultCategory)
        }
        if let planID { markFresh(planID) }
    }

    private func completePlan(_ item: CheckInItem) {
        withAnimation(motion.animation(.easeInOut(duration: 0.32))) {
            store.toggleCheckIn(id: item.id)
        }
    }

    private func postpone(_ item: CheckInItem) {
        withAnimation(motion.animation(.easeInOut(duration: 0.28))) {
            store.postponeCheckIn(id: item.id)
        }
    }

    @ViewBuilder
    private func planMenu(_ item: CheckInItem) -> some View {
        Button { openPlan(item.id) } label: { Label("在计划里打开", systemImage: "checklist") }
        Button { postpone(item) } label: { Label("推到明天", systemImage: "arrow.turn.down.right") }
        if !pomodoro.hasActiveSession {
            Button {
                pomodoro.link(to: item)
                NotificationCenter.default.post(name: .mojiOpenPomodoro, object: nil)
            } label: { Label("带去专注", systemImage: "timer") }
        }
    }

    private func finishedToggle(count: Int) -> some View {
        Button {
            withAnimation(motion.animation(.easeInOut(duration: 0.24))) { showsFinished.toggle() }
        } label: {
            HStack(spacing: 6) {
                Text("已划掉 \(count) 件")
                    .font(.footnote)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .rotationEffect(.degrees(showsFinished ? 180 : 0))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.planSecondary)
            .padding(.leading, TodayLayout.markWidth)
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showsFinished ? "收起今天已划掉的 \(count) 件" : "展开今天已划掉的 \(count) 件")
    }

#if DEBUG
    /// MOJI_QA_TAB=today with MOJI_QA_TODAY=todo|finished|typed|running sets up
    /// the states the screenshots need. `running` starts a real focus, which persists.
    private func applyQAState() {
        let environment = ProcessInfo.processInfo.environment
        guard environment["MOJI_QA_TAB"] == "today" else { return }
        let state = environment["MOJI_QA_TODAY"]
        // Every state but `todo` starts from 随手记, so an earlier todo shot
        // does not carry over (as on Android).
        entryKindRaw = (state == "todo" ? TodayEntryKind.todo : .jot).rawValue
        if environment["MOJI_QA_SEED"] == "1" { seedQAJots() }
        switch state {
        case "finished": showsFinished = true
        case "typed":
            text = "周五前把材料寄出去"
            isFieldFocused = true
        case "running":
            if !pomodoro.isRunning {
                if pomodoro.phase != .focus { pomodoro.selectPhase(.focus) }
                pomodoro.start(at: Date().addingTimeInterval(-7 * 60))
            }
        default: break
        }
    }

    /// The sample has no memo written today; three short ones, newest last
    /// written, with the same ids and words as Android's today routes.
    private func seedQAJots() {
        let lines = ["取件码 6-2-7108", "周末买：牛奶、鸡蛋、抹布", "想看《置身事内》"]
        for (index, line) in lines.enumerated() {
            guard let id = UUID(uuidString: String(format: "00001110-0000-4000-8000-%012d", index + 1)) else { continue }
            let at = Date().addingTimeInterval(TimeInterval((index - lines.count) * 60))
            store.saveMemo(MemoItem(id: id, content: line, createdAt: at, updatedAt: at))
        }
    }
#endif
}

// MARK: - Small types

enum TodayEntryKind: String {
    case jot
    case todo
}

enum TodaySettingsKeys {
    static let entryKind = "moji.today.entryKind"
}

struct TodayCountdown: Identifiable {
    let id: UUID
    let title: String
    let days: Int
}

/// The ink motion setting and the system's reduce-motion switch, read once.
struct TodayMotion {
    let level: InkMotionLevel
    let reduceMotion: Bool

    var isOff: Bool { level == .off || reduceMotion }
    var isFull: Bool { level == .full && !reduceMotion }

    func animation(_ animation: Animation) -> Animation? { isOff ? nil : animation }
}

enum TodayLayout {
    /// The column the dot, the circle and the kind switch share.
    static let markWidth: CGFloat = 36

    /// A seed that stays the same across launches. `hashValue` does not:
    /// Swift seeds it per process, so the blots would change shape every launch.
    static func seed(_ id: UUID) -> Int {
        let bytes = id.uuid
        return Int(bytes.0) &* 31 &+ Int(bytes.1) &* 7 &+ Int(bytes.15)
    }
}

enum TodayText {
    /// What a memo row reads: its title, or else its first line.
    static func jot(_ memo: MemoItem) -> String {
        let title = memo.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        let lines: [String]
        if memo.mode == .checklist {
            lines = memo.checklistItems.map(\.text)
        } else {
            lines = memo.content.components(separatedBy: .newlines)
        }
        return lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? "无标题备忘"
    }
}

/// 12月3日 星期四 · 十月廿五 — the Gregorian date, then the Chinese calendar day.
enum TodayDateText {
    static func line(for date: Date) -> String {
        let solar = solarText(date)
        guard let lunar = lunarText(date) else { return solar }
        return "\(solar) · \(lunar)"
    }

    static func solarText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "M月d日 EEEE"
        return formatter.string(from: date)
    }

    static func lunarText(_ date: Date) -> String? {
        var calendar = Calendar(identifier: .chinese)
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.month, .day], from: date)
        guard let month = parts.month, let day = parts.day else { return nil }
        let leap = parts.isLeapMonth == true ? "闰" : ""
        return leap + monthName(month) + dayName(day)
    }

    static func monthName(_ month: Int) -> String {
        switch month {
        case 1: return "正月"
        case 11: return "冬月"
        case 12: return "腊月"
        default: return digit(month) + "月"
        }
    }

    static func dayName(_ day: Int) -> String {
        switch day {
        case 1...10: return "初" + digit(day)
        case 11...19: return "十" + digit(day - 10)
        case 20: return "二十"
        case 21...29: return "廿" + digit(day - 20)
        case 30: return "三十"
        default: return ""
        }
    }

    private static func digit(_ value: Int) -> String {
        let names = ["", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]
        return value >= 0 && value < names.count ? names[value] : "\(value)"
    }
}

// MARK: - Row helpers

private extension View {
    func todayRow(top: CGFloat = 0, bottom: CGFloat = 0) -> some View {
        listRowInsets(EdgeInsets(top: top, leading: 20, bottom: bottom, trailing: 20))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    /// Rows rise out of the paper one after another on the first showing.
    func todayEntrance(order: Int, motion: TodayMotion, enabled: Bool) -> some View {
        modifier(TodayEntrance(order: order, motion: motion, enabled: enabled))
    }
}

private struct TodayEntrance: ViewModifier {
    let order: Int
    let motion: TodayMotion
    let enabled: Bool
    @State private var isVisible = false

    func body(content: Content) -> some View {
        content
            .opacity(isVisible ? 1 : 0)
            .offset(y: isVisible || !motion.isFull ? 0 : 9)
            .blur(radius: isVisible || !motion.isFull ? 0 : 2.5)
            .onAppear {
                guard enabled, !motion.isOff else {
                    isVisible = true
                    return
                }
                withAnimation(.easeOut(duration: motion.isFull ? 0.48 : 0.3).delay(Double(min(order, 10)) * 0.06)) {
                    isVisible = true
                }
            }
    }
}

/// New text is brushed in from the left rather than faded: a soft-edged mask
/// slides across it.
private struct TodayWriteIn: ViewModifier {
    let isFresh: Bool
    let motion: TodayMotion
    @State private var isRevealed: Bool

    init(isFresh: Bool, motion: TodayMotion) {
        self.isFresh = isFresh
        self.motion = motion
        _isRevealed = State(initialValue: !isFresh || motion.isOff)
    }

    func body(content: Content) -> some View {
        content
            .mask(alignment: .leading) {
                GeometryReader { proxy in
                    let edge: CGFloat = 28
                    HStack(spacing: 0) {
                        Rectangle().frame(width: proxy.size.width)
                        LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .leading, endPoint: .trailing)
                            .frame(width: edge)
                    }
                    .offset(x: isRevealed ? 0 : -(proxy.size.width + edge))
                }
            }
            .onAppear {
                guard !isRevealed else { return }
                withAnimation(.timingCurve(0.3, 0.5, 0.3, 1, duration: motion.isFull ? 0.74 : 0.4).delay(0.14)) {
                    isRevealed = true
                }
            }
    }
}

/// The dot in front of a memo. A fresh one lands as a drop and spreads.
private struct TodayJotDot: View {
    let seed: Int
    let isFresh: Bool
    let motion: TodayMotion
    @State private var landed: Bool

    init(seed: Int, isFresh: Bool, motion: TodayMotion) {
        self.seed = seed
        self.isFresh = isFresh
        self.motion = motion
        _landed = State(initialValue: !isFresh || motion.isOff)
    }

    var body: some View {
        ZStack {
            if motion.isFull && isFresh {
                InkFocusBloomView(opacity: landed ? 0 : 0.14)
                    .frame(width: 40, height: 40)
                    .scaleEffect(landed ? 1.5 : 0.3)
            }
            InkStatusBlotView(opacity: 0.8, seed: seed)
                .frame(width: 10, height: 10)
                .scaleEffect(landed ? 1 : 0.2)
                .blur(radius: landed || !motion.isFull ? 0 : 2.5)
                .opacity(landed ? 1 : 0)
        }
        .onAppear {
            guard !landed else { return }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.55)) { landed = true }
        }
    }
}

/// The switch in front of the field: 墨点 for 随手记, 圆圈 for 今天要做.
private struct TodayKindMark: View {
    let kind: TodayEntryKind
    let motion: TodayMotion

    var body: some View {
        ZStack {
            InkStatusBlotView(opacity: 0.8, seed: 3)
                .frame(width: 10, height: 10)
                .scaleEffect(kind == .jot ? 1 : 0.2)
                .opacity(kind == .jot ? 1 : 0)
            Image(systemName: "circle")
                .font(.title3)
                .foregroundStyle(Color.planSecondary)
                .scaleEffect(kind == .todo ? 1 : 0.3)
                .opacity(kind == .todo ? 1 : 0)
        }
    }
}

/// The brush stroke under the field. It draws itself in when the field is
/// focused and rests a little lighter otherwise.
private struct TodayBrushUnderline: View {
    let isActive: Bool
    let motion: TodayMotion
    @State private var drawn = 1.0

    var body: some View {
        GeometryReader { proxy in
            Image("InkDividerSweep")
                .renderingMode(.template)
                .resizable()
                .foregroundStyle(Color.planPrimary.opacity(isActive ? 0.72 : 0.3))
                .frame(width: proxy.size.width, height: proxy.size.height)
                .mask(alignment: .leading) {
                    Rectangle().frame(width: proxy.size.width * drawn)
                }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(motion.animation(.easeOut(duration: 0.3)), value: isActive)
        .onChange(of: isActive) { _, active in
            guard active, !motion.isOff else { return }
            drawn = 0
            withAnimation(.timingCurve(0.3, 0.6, 0.2, 1, duration: motion.isFull ? 0.7 : 0.35)) { drawn = 1 }
        }
    }
}

// MARK: - Plan rows

private struct TodayPlanRow: View {
    let item: CheckInItem
    let now: Date
    let motion: TodayMotion
    let isFresh: Bool
    let hapticsEnabled: Bool
    var complete: () -> Void
    var open: () -> Void

    @State private var ink = 0.0
    @State private var isCommitting = false
    @State private var feedback = 0
    @State private var circleShown: Bool

    init(item: CheckInItem, now: Date, motion: TodayMotion, isFresh: Bool, hapticsEnabled: Bool,
         complete: @escaping () -> Void, open: @escaping () -> Void) {
        self.item = item
        self.now = now
        self.motion = motion
        self.isFresh = isFresh
        self.hapticsEnabled = hapticsEnabled
        self.complete = complete
        self.open = open
        _circleShown = State(initialValue: !isFresh || motion.isOff)
    }

    private var daysLate: Int? {
        CarryOverSeal.daysLate(scheduledStart: item.scheduledStart, on: now)
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: completeWithInk) {
                ZStack {
                    Image(systemName: "circle")
                        .font(.title3)
                        .foregroundStyle(Color.planSecondary)
                        .opacity(1 - ink * 0.6)
                        .scaleEffect(circleShown ? 1 : 0.3)
                        .opacity(circleShown ? 1 : 0)
                    InkCompletionBurst(progress: ink)
                        .frame(width: 48, height: 48)
                }
                .frame(width: TodayLayout.markWidth, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isCommitting)
            .accessibilityLabel("完成：\(item.title)")

            Button(action: open) {
                HStack(spacing: 8) {
                    Text(item.title)
                        .font(.system(size: 17))
                        .foregroundStyle(ink > 0.5 ? Color.planSecondary : Color.planPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .overlay {
                            InkBrushStrike(progress: ink, tint: .planPrimary, opacity: 0.72)
                                .frame(height: 11)
                                .offset(y: 1)
                        }
                        .modifier(TodayWriteIn(isFresh: isFresh, motion: motion))
                    Spacer(minLength: 8)
                    trailing
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityText)
            .accessibilityHint("在计划里打开")
        }
        .sensoryFeedback(.success, trigger: feedback) { _, _ in hapticsEnabled }
        .onAppear {
            guard !circleShown else { return }
            withAnimation(.spring(response: 0.46, dampingFraction: 0.6)) { circleShown = true }
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if let days = daysLate {
            CarryOverDaySeal(daysLate: days, size: 24, animated: !motion.isOff)
                .accessibilityLabel(CarryOverSeal.accessibilityLabel(daysLate: days))
        } else if item.effectiveScheduleKind != .allDay {
            Text(item.scheduleText)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(Color.planSecondary)
        }
    }

    private var accessibilityText: String {
        var parts = [item.title]
        if let days = daysLate { parts.append(CarryOverSeal.accessibilityLabel(daysLate: days)) }
        else if item.effectiveScheduleKind != .allDay { parts.append(item.scheduleText) }
        return parts.joined(separator: "，")
    }

    /// One brush stroke across the title, then the row leaves for 已划掉.
    private func completeWithInk() {
        guard !isCommitting else { return }
        if hapticsEnabled { feedback += 1 }
        guard !motion.isOff else {
            complete()
            return
        }
        isCommitting = true
        let stroke = motion.isFull ? 0.56 : 0.3
        withAnimation(.easeOut(duration: stroke)) { ink = 1 }
        // The ink is left to dry for a moment before the row is folded away.
        DispatchQueue.main.asyncAfter(deadline: .now() + stroke + (motion.isFull ? 0.42 : 0.12)) {
            complete()
            isCommitting = false
        }
    }
}

private struct TodayFinishedRow: View {
    let item: CheckInItem
    var restore: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: restore) {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "forward.end.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.planSecondary)
                    .frame(width: TodayLayout.markWidth, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("恢复：\(item.title)")

            Text(item.title)
                .font(.system(size: 15))
                .foregroundStyle(Color.planSecondary)
                .lineLimit(1)
                .overlay {
                    InkBrushStrike(progress: 1, tint: .planPrimary, opacity: 0.42)
                        .frame(height: 9)
                        .offset(y: 1)
                }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 40)
    }
}

// MARK: - Ensō timer

/// The one pomodoro timer, as a small ensō. Tap to start a focus at the usual
/// length; while it runs (or waits paused) a tap opens the 专注 page. Hold for
/// other lengths.
private struct TodayEnsoButton: View {
    @ObservedObject var pomodoro: PomodoroEngine
    let motion: TodayMotion
    let hapticsEnabled: Bool
    var openFocus: () -> Void

    @State private var drawStart: Date?
    @State private var startFeedback = 0

    private static let size: CGFloat = 64
    private static let durations = [15, 25, 30, 45, 60]

    private var isPaused: Bool {
        !pomodoro.isRunning && !pomodoro.isAwaitingHandoff
            && pomodoro.remainingSeconds() < pomodoro.phaseDurationSeconds
    }

    private var isIdle: Bool { !pomodoro.isRunning && !pomodoro.isAwaitingHandoff && !isPaused }

    var body: some View {
        let animating = drawStart != nil
        TimelineView(.animation(minimumInterval: animating ? 1.0 / 30 : 1, paused: !(animating || pomodoro.isRunning))) { context in
            let date = context.date
            let drawn = drawProgress(at: date)
            ZStack {
                if motion.isFull, let start = drawStart {
                    let bloom = min(1, max(0, date.timeIntervalSince(start) / 1.1))
                    InkFocusBloomView(opacity: 0.2 * (1 - bloom))
                        .frame(width: Self.size * 1.9, height: Self.size * 1.9)
                        .scaleEffect(0.3 + bloom * 0.9)
                }
                InkBrushRing(
                    progress: min(drawn, remainingFraction(at: date)),
                    accent: .planPrimary,
                    lineWidth: 5,
                    showsTrack: true,
                    trackOpacity: 0.1,
                    showsBrushTip: false
                )
                .frame(width: Self.size, height: Self.size)
                label(at: date)
            }
            .frame(width: Self.size, height: Self.size)
        }
        .frame(width: Self.size + 8, height: Self.size + 8)
        .contentShape(Circle())
        .onTapGesture(perform: tap)
        .contextMenu {
            if isIdle {
                ForEach(Self.durations, id: \.self) { minutes in
                    Button("专注 \(minutes) 分钟") { start(minutes: minutes) }
                }
            }
            Button { openFocus() } label: { Label("打开专注页", systemImage: "timer") }
        }
        .sensoryFeedback(.start, trigger: startFeedback) { _, _ in hapticsEnabled }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(accessibilityText)
        .accessibilityAction { tap() }
    }

    @ViewBuilder
    private func label(at date: Date) -> some View {
        if isIdle {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(pomodoro.minutes(for: .focus))")
                    .font(.system(size: 19, weight: .semibold))
                    .monospacedDigit()
                Text("分")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.planSecondary)
            }
            .foregroundStyle(Color.planPrimary)
        } else if pomodoro.isAwaitingHandoff {
            Text("完成")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.planPrimary)
        } else {
            // Minutes left, rounded up, the way the idle label gives the
            // length; the last minute counts seconds. A clock (17:49) is wider
            // than the inside of the ring.
            let seconds = pomodoro.remainingSeconds(at: date)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(seconds >= 60 ? (seconds + 59) / 60 : seconds)")
                    .font(.system(size: 19, weight: .semibold))
                    .monospacedDigit()
                Text(seconds >= 60 ? "分" : "秒")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.planSecondary)
            }
            .foregroundStyle(pomodoro.isRunning && pomodoro.phase == .focus ? Color.planVermilion : Color.planSecondary)
        }
    }

    /// How much of the ring is still to go: full when idle, shrinking as it runs.
    private func remainingFraction(at date: Date) -> Double {
        if isIdle || pomodoro.isAwaitingHandoff { return 1 }
        return max(0, 1 - pomodoro.progress(at: date))
    }

    /// The ring drawn in as one stroke when a focus starts.
    private func drawProgress(at date: Date) -> Double {
        guard let start = drawStart else { return 1 }
        let duration = motion.isFull ? 1.0 : 0.5
        let t = min(1, max(0, date.timeIntervalSince(start) / duration))
        return 1 - pow(1 - t, 3)
    }

    private var accessibilityText: String {
        if isIdle { return "开始专注 \(pomodoro.minutes(for: .focus)) 分钟" }
        if pomodoro.isAwaitingHandoff { return "\(pomodoro.phase.displayName)已结束，打开专注页" }
        let state = pomodoro.isRunning ? "进行中" : "已暂停"
        return "\(pomodoro.phase.displayName)\(state)，还剩 \(pomodoro.clockText())，打开专注页"
    }

    private func tap() {
        guard isIdle else {
            openFocus()
            return
        }
        start(minutes: nil)
    }

    private func start(minutes: Int?) {
        if pomodoro.phase != .focus { pomodoro.selectPhase(.focus) }
        if let minutes { pomodoro.applyDuration(minutes, to: .focus) }
        pomodoro.start()
        if hapticsEnabled { startFeedback += 1 }
        guard !motion.isOff else { return }
        drawStart = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { drawStart = nil }
    }
}
