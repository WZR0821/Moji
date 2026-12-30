import Combine
import SwiftUI
import UIKit

extension Notification.Name {
    static let mojiOpenChecklist = Notification.Name("moji.openChecklist")
    static let mojiOpenPomodoro = Notification.Name("moji.openPomodoro")
    static let mojiConfirmPomodoroTermination = Notification.Name(
        "moji.confirmPomodoroTermination"
    )
    /// Carries the plan's `UUID` as the notification object.
    static let mojiOpenPlanEditor = Notification.Name("moji.openPlanEditor")
    /// 说一句添加: the home page focuses its field and turns the microphone on.
    static let mojiStartSaying = Notification.Name("moji.startSaying")
}

enum RootTab: Hashable {
    case today
    case checklist
    case memos
    case countdowns
    case profile

    // Accept the two historic debug route names as aliases for 写.
    var primary: RootTab { self == .checklist || self == .memos ? .today : self }
    static var initialTab: RootTab {
        #if DEBUG
            switch ProcessInfo.processInfo.environment["MOJI_QA_TAB"] {
            case "today": return .today
            case "memos": return .memos
            case "countdowns": return .countdowns
            case "profile": return .profile
            case "checklist": return .checklist
            default: return .today
            }
        #else
            return .today
        #endif
    }
}

struct ContentView: View {
    @ObservedObject var store: PlanStore
    @ObservedObject var pomodoro: PomodoroEngine
    @State private var selectedTab: RootTab = .initialTab.primary
    @State private var didRunDebugScenario = false
    @Environment(\.scenePhase) private var scenePhase
    #if DEBUG
        @State private var showsQAShareSheet = false
    #endif
    @AppStorage(PlanSettingsKeys.hapticsEnabled, store: SharedPersistence.sharedDefaults)
    private var hapticsEnabled = true

    @Environment(\.colorScheme) private var scheme
    @State private var pulse = 0
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var minute: Int?
    @State private var selectedDay: Date?
    @State private var targetPlan: UUID?
    @State private var targetEvent: UUID?
    @AppStorage("moji.review.seen", store: SharedPersistence.sharedDefaults) private var seen = ""

    private var selection: Binding<RootTab> {
        Binding(
            get: { selectedTab.primary },
            set: { next in
                if next == selectedTab.primary { pulse &+= 1 }
                selectedTab = next
            })
    }
    private func tick(_ now: Date) {
        let today = Calendar.current.startOfDay(for: now)
        if day != today { day = today }
        let remaining = pomodoro.remainingSeconds(at: now)
        let timed = !pomodoro.isAwaitingHandoff && (pomodoro.isRunning || remaining < pomodoro.phaseDurationSeconds)
        let value: Int? = store.countUp.map { $0.seconds(at: now) } ?? (timed ? remaining : nil)
        if value.map({ $0 / 60 }) != minute { minute = value.map { $0 / 60 } }
    }

    @State private var landed = 0
    @MojiMotion private var motion
    private func glyph(_ text: String, tab: RootTab, unread: Bool = false) -> Image {
        let active = selectedTab.primary == tab
        let size = CGSize(width: 28, height: 28)
        let image = UIGraphicsImageRenderer(size: size).image { ctx in
            let name = text == "字" ? "InkTabZi" : text == "日" ? "InkTabRi" : "InkTabShi"
            let ink = UIColor(white: scheme == .dark ? 0.94 : 0.14, alpha: active ? 1 : 0.73)
            let inset: CGFloat = tab == .countdowns && landed > 0 ? 0 : 1
            UIImage(named: name)?.withTintColor(ink, renderingMode: .alwaysOriginal)
                .draw(in: CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset))
            if unread {
                UIColor(scheme == .dark ? Color(red: 0.87, green: 0.52, blue: 0.45) : Color.planVermilion).setFill()
                ctx.fill(CGRect(x: 21, y: 0, width: 7, height: 7))
            }
        }
        return Image(uiImage: image.withRenderingMode(.alwaysOriginal))
    }

    @State private var writeTarget: MojiTarget?
    @State private var reviewTarget: MojiTarget?
    private var writing: some View {
        MojiWriteView(
            store: store, timer: pomodoro, today: day, pulse: pulse, target: $writeTarget, land: { landed += 1 },
            days: { d, id, event in
                selectedDay = d
                targetPlan = id
                targetEvent = event
                selectedTab = .countdowns
            },
            time: { d in
                reviewTarget = d
                selectedTab = .profile
            })
    }
    var body: some View {
        let dates = MojiDates(store.countdowns, now: day)
        let week = PlanWorkflow.weekStart(day)
        let unread =
            seen != PlanWorkflow.weekKey(day)
            && (store.records.contains { $0.startDate < week }
                || store.checkInItems.contains {
                    $0.status == .completed && $0.kind == .planned && $0.isArchived != true
                        && ($0.completedAt ?? $0.scheduledStart) < week
                }
                || store.snapshot.weeklyReflections.contains { $0.weekStart < PlanWorkflow.weekKey(day) }
                || store.snapshot.weeklyGoals.contains { $0.weekStart < PlanWorkflow.weekKey(day) })
        let running = store.countUp?.isRunning ?? pomodoro.isRunning
        let label = MojiDates.timerLabel(seconds: minute.map { $0 * 60 }, paused: !running)
        TabView(selection: selection) {
            writing
                .tabItem {
                    Label {
                        Text("写")
                    } icon: {
                        glyph("字", tab: .today)
                    }
                }
                .modifier(MojiTabSurface()).tag(RootTab.today)
            MojiDaysView(
                store: store, today: day, pulse: pulse, selectedDay: $selectedDay,
                targetPlan: $targetPlan, targetEvent: $targetEvent, goWrite: { selectedTab = .today }
            )
            .tabItem {
                Label {
                    Text(dates.label).monospacedDigit()
                } icon: {
                    glyph("日", tab: .countdowns)
                }
                .accessibilityLabel(dates.spoken)
            }
            .modifier(MojiTabSurface()).tag(RootTab.countdowns)
            MojiTimeView(
                store: store, pomodoro: pomodoro, today: day, pulse: pulse, unread: unread,
                seen: $seen, reviewTarget: $reviewTarget, goWrite: { selectedTab = .today }
            )
            .tabItem {
                Label {
                    Text(label).monospacedDigit()
                } icon: {
                    glyph("时", tab: .profile, unread: unread)
                }
                .accessibilityLabel("时间" + (label == "时间" ? "" : "，" + label) + (unread ? "，上周回顾未读" : ""))
            }
            .modifier(MojiTabSurface()).tag(RootTab.profile)
        }
        .tint(Color.planPrimary)
        .task(id: landed) {
            guard landed > 0 else { return }
            do {
                try await Task.sleep(for: .milliseconds(145))
                landed = 0
            } catch {}
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { tick($0) }
        .onAppear { tick(Date()) }
        .onChange(of: pomodoro.isRunning) { _, _ in tick(Date()) }
        .onChange(of: store.countUp) { _, _ in tick(Date()) }
        .onOpenURL(perform: route)
        .onReceive(MojiNotificationRoute.shared.$pending.compactMap { $0 }.receive(on: RunLoop.main)) { url in
            MojiNotificationRoute.shared.pending = nil
            route(url)
        }
        .onReceive(NotificationCenter.default.publisher(for: .mojiOpenPlanEditor)) { note in
            if let id = note.object as? UUID { openPlanInChecklist(id) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .mojiOpenPomodoro)) { _ in
            if selectedTab == .profile { pulse &+= 1 }
            selectedTab = .profile
            store.reload()
        }
        .onReceive(NotificationCenter.default.publisher(for: .mojiOpenChecklist)) { _ in
            selectedTab = .today
            store.reload()
            writeTarget = .inbox
        }
        .onReceive(NotificationCenter.default.publisher(for: .mojiSayRequested)) { _ in
            if MojiSayRequest.take() { startSaying() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                if MojiSayRequest.take() { startSaying() }
                AIWeeklyLetterState.shared.prepareIfNeeded(
                    snapshot: store.snapshot, now: AIClock.now(), inBackground: false)
                AIWeeklyLetterNotifier.reschedule()
            case .background:
                AIWeeklyLetterState.shared.prepareIfNeeded(
                    snapshot: store.snapshot, now: AIClock.now(), inBackground: true)
                AIWeeklyLetterNotifier.reschedule()
            default:
                break
            }
        }
        .overlay(alignment: .bottom) {
            DraftUndoToast(store: store)
        }
        .task {
            // A cold launch from the 说一句 widget or Shortcut arrives here first.
            if MojiSayRequest.take() { startSaying() }
            AIWeeklyLetterNotifier.reschedule()
            #if DEBUG
                runCompletionRevertScenarioIfNeeded()
                if AIQAFixture.scenario == "ai-share-sheet" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showsQAShareSheet = true }
                }
            #endif
        }
        #if DEBUG
            .sheet(isPresented: $showsQAShareSheet) {
                ShareCaptureView(
                    model: ShareCaptureModel(text: "周五前交季度报告，周三下午和小王对一下数据，明天上午订会议室", isLoading: false),
                    keep: { true },
                    cancel: { showsQAShareSheet = false },
                    done: { showsQAShareSheet = false }
                )
            }
        #endif
        .sensoryFeedback(.selection, trigger: selectedTab) { oldValue, newValue in
            hapticsEnabled && oldValue != newValue
        }
    }

    private func route(_ url: URL) {
        guard url.scheme?.lowercased() == "moji" else { return }
        store.reload()
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        let id = query?.first { $0.name == "id" }?.value.flatMap { UUID(uuidString: $0) }
        if let id = MojiDeepLink.planID(from: url) {
            openPlanInChecklist(id)
            return
        }
        switch url.host?.lowercased() {
        case "say": startSaying()
        case "share":
            selectedTab = .today
            writeTarget = .inbox
        case "memos", "memo", "notes":
            selectedTab = .today
            writeTarget = id.map(MojiTarget.memo) ?? .memos
        case "countdowns", "days":
            targetPlan = nil
            if let event = store.countdowns.first(where: { $0.id == id }) {
                targetEvent = event.id
                selectedDay = MojiDates.occurrence(event, now: Date(), calendar: .current)
            }
            selectedTab = .countdowns
        case "profile", "records", "pomodoro", "review", "focus":
            if selectedTab == .profile { pulse &+= 1 }
            if url.host == "review", let key = query?.first(where: { $0.name == "week" })?.value,
                let d = MojiHistory.parse(key, .current)
            {
                reviewTarget = .week(d)
            } else if let id, let r = store.records.first(where: { $0.id == id }) {
                reviewTarget = .time(r.startDate)
            }
            selectedTab = .profile
        default:
            selectedTab = .today
            pulse &+= 1
        }
    }
    private func openPlanInChecklist(_ id: UUID) {
        if let item = store.checkInItems.first(where: { $0.id == id }),
            item.scheduledStart >= Calendar.current.startOfDay(for: Date()),
            !Calendar.current.isDateInToday(item.scheduledStart), item.status == .planned, item.isArchived != true
        {
            selectedDay = Calendar.current.startOfDay(for: item.scheduledStart)
            targetEvent = nil
            targetPlan = id
            selectedTab = .countdowns
            return
        }
        selectedTab = .today
        writeTarget = .plan(id)
    }

    private func startSaying() {
        selectedTab = .today
        store.reload()
        writeTarget = .speak
    }

    #if DEBUG
        private func runCompletionRevertScenarioIfNeeded() {
            guard
                !didRunDebugScenario,
                ProcessInfo.processInfo.environment["MOJI_QA_SCENARIO"] == "completion-revert",
                let fixtureID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")
            else { return }

            didRunDebugScenario = true
            let start =
                Calendar.current.date(
                    bySettingHour: 9,
                    minute: 0,
                    second: 0,
                    of: Date()
                ) ?? Date()
            let fixture = CheckInItem(
                id: fixtureID,
                title: "误触完成后已恢复",
                category: .study,
                scheduledStart: start,
                plannedMinutes: 25,
                repeatRule: .daily,
                seriesID: fixtureID
            )
            store.saveCheckIn(fixture)
            store.toggleCheckIn(id: fixtureID)
            store.toggleCheckIn(id: fixtureID)

            // A yearly birthday whose origin is years back: the card should count
            // down to the next one *and* say how long it has been.
            if let birthdayID = UUID(uuidString: "55555555-5555-5555-5555-555555555555"),
                let birthday = Calendar.current.date(byAdding: .day, value: -2_240, to: start)
            {
                store.saveCountdown(
                    CountdownEvent(
                        id: birthdayID,
                        title: "母亲生日",
                        targetDate: birthday,
                        symbolName: "gift.fill",
                        repeatRule: .yearly
                    )
                )
            }

            let countdownFixtures: [(String, String, Int, Bool)] = [
                ("项目交付", "22222222-2222-2222-2222-222222222222", 2, true),
                ("远行", "33333333-3333-3333-3333-333333333333", 30, false),
                ("初次相遇", "44444444-4444-4444-4444-444444444444", -365, false)
            ]
            for (title, rawID, dayOffset, isPinned) in countdownFixtures {
                guard
                    let id = UUID(uuidString: rawID),
                    let targetDate = Calendar.current.date(
                        byAdding: .day,
                        value: dayOffset,
                        to: start
                    )
                else { continue }
                store.saveCountdown(
                    CountdownEvent(
                        id: id,
                        title: title,
                        targetDate: targetDate,
                        symbolName: isPinned ? "flag.fill" : "bookmark.fill",
                        isPinned: isPinned
                    )
                )
            }
        }
    #endif
}
