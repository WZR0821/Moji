import Combine
import SwiftUI
import UIKit

/// Only floating actions get material. The page and the history remain opaque paper.
struct MojiTimeView: View {
    @ObservedObject var store: PlanStore
    @ObservedObject var pomodoro: PomodoroEngine
    let today: Date
    let pulse: Int
    let unread: Bool
    @Binding var seen: String
    @Binding var reviewTarget: MojiTarget?
    var goWrite: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var history: MojiHistory?
    @State private var choices: [CheckInItem] = []
    @State private var visible = false
    @MojiMotion private var motion
    @State private var stamp: Date?
    @State private var flow: Date?
    @State private var frames: [String: CGRect] = [:]
    @State private var clockWasActive = false
    @State private var alone = false
    @State private var limit = 13
    @State private var expanded: Date?
    @State private var openWeek: Date?
    @State private var review: Review?
    @State private var editor: Edit?
    @State private var settings = false
    @AppStorage(PlanSettingsKeys.carryOverUnfinishedPlans, store: SharedPersistence.sharedDefaults)
    private var carry = true
    private struct Review: Identifiable {
        let id: Date
        let page: ReviewPage
    }
    private struct Edit: Identifiable {
        let id: Date
        let record: TimeRecord?
    }
    private var monday: Date { PlanWorkflow.weekStart(today) }
    private var calendar: Calendar { .current }

    private func reload() {
        history = MojiHistory(store.snapshot, now: today)
        let plans = PlanAgenda(
            store.checkInItems, now: today, carriesOver: carry,
            focusedID: store.countUp?.planID ?? store.activeSession?.checkInItemID)
        choices = MojiIndex.ordered(plans.today).filter { $0.status == .planned }
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height && geo.size.width >= 700 && !alone
            HStack(spacing: 0) {
                if wide {
                    ScrollView { timer(width: min(620, geo.size.width / 2), height: geo.size.height) }
                        .frame(maxWidth: 620)
                }
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            Color.clear.frame(height: 1).id("clock")
                            if !wide { timer(width: min(620, geo.size.width), height: geo.size.height) }
                            if !alone, let history {
                                weeks(history, reader: reader)
                            }
                        }.frame(maxWidth: 620)
                    }
                    .coordinateSpace(name: "moji-history")
                    .onPreferenceChange(PreviousFrame.self) { rect in
                        guard visible, unread, !alone, let rect, rect.minY + 6 < geo.size.height,
                            rect.maxY > 0
                        else { return }
                        seen = PlanWorkflow.weekKey(monday)
                        if motion == .full { stamp = Date() }
                    }
                    .onChange(of: pulse) { _, _ in reader.scrollTo("clock", anchor: .top) }
                    .onAppear { reader.scrollTo("clock", anchor: .top) }
                    .task(id: reviewTarget) {
                        guard let target = reviewTarget else { return }
                        alone = false
                        switch target {
                        case .week(let d), .time(let d):
                            let n = max(
                                0,
                                (calendar.dateComponents([.day], from: PlanWorkflow.weekStart(d), to: monday).day ?? 0)
                                    / 7)
                            if case .week = target {
                                expanded = nil
                                openWeek = PlanWorkflow.weekStart(d)
                            } else {
                                openWeek = nil
                                expanded = calendar.startOfDay(for: d)
                            }
                            limit = max(limit, n + 1)
                            await Task.yield()
                            reader.scrollTo(n, anchor: .top)
                        default: break
                        }
                        reviewTarget = nil
                    }
                    .frame(maxWidth: 620)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(MojiPageClip(bottomInset: geo.safeAreaInsets.bottom))
                .overlay(alignment: .top) {
                    Color.planBackground.frame(height: geo.safeAreaInsets.top)
                        .offset(y: -geo.safeAreaInsets.top).allowsHitTesting(false)
                }
                .coordinateSpace(name: "time")
                .onPreferenceChange(MojiFrames.self) { frames = $0 }
                .overlay {
                    if let flow, motion == .full, let ring = frames["dial"], let bar = frames["bar"] {
                        ZStack {
                            InkFlight(
                                from: CGPoint(x: ring.midX, y: ring.maxY - 12), to: CGPoint(x: bar.midX, y: bar.minY),
                                start: flow, duration: 0.72)
                        }.contentShape(Rectangle()).onTapGesture { self.flow = nil }
                    }
                }
        }
        .background(Color.planBackground.ignoresSafeArea())
        .foregroundStyle(Color.planPrimary).buttonStyle(.plain)
        .onAppear {
            visible = true
            reload()
        }
        .onChange(of: store.records) { old, new in
            if visible && editor == nil && new.count > old.count && motion == .full && clockWasActive {
                alone = false
                flow = Date()
                clockWasActive = false
            }
        }
        .onChange(of: pomodoro.isRunning, initial: true) { _, yes in if yes { clockWasActive = true } }
        .onChange(of: store.countUp, initial: true) { _, v in if v != nil { clockWasActive = true } }
        .task(id: flow) {
            if flow != nil {
                do {
                    try await Task.sleep(for: .milliseconds(900))
                    flow = nil
                } catch {}
            }
        }
        .task(id: stamp) {
            if stamp != nil {
                do {
                    try await Task.sleep(for: .milliseconds(1200))
                    stamp = nil
                } catch {}
            }
        }
        .toolbar(alone ? .hidden : .visible, for: .tabBar)
        .onDisappear {
            stamp = nil
            flow = nil
            visible = false
            alone = false
        }
        .onChange(of: store.snapshot) { _, _ in reload() }
        .onChange(of: today) { _, _ in reload() }
        .onChange(of: carry) { _, _ in reload() }
        .sheet(isPresented: $settings) { SettingsView(store: store) }
        .sheet(item: $editor) { edit in
            RecordEditorView(store: store, record: edit.record, initialDate: edit.id)
        }
        .sheet(item: $review) { target in
            MojiReview(store: store, page: target.page, date: target.id)
        }
    }

    private func timer(width: CGFloat, height: CGFloat) -> some View {
        MojiClock(
            store: store, timer: pomodoro, choices: choices, width: width, height: height,
            alone: $alone, settings: { settings = true }, goWrite: goWrite)
    }

    @ViewBuilder private func weeks(_ h: MojiHistory, reader: ScrollViewProxy) -> some View {
        let days = calendar.dateComponents([.day], from: h.firstWeek, to: monday).day ?? 0
        let requested = openWeek.map { (calendar.dateComponents([.day], from: $0, to: monday).day ?? 0) / 7 + 1 } ?? 0
        let count = max(days / 7 + 1, unread ? 2 : 1, requested)
        ForEach(0..<min(count, limit), id: \.self) { n in
            let date = calendar.date(byAdding: .day, value: -7 * n, to: monday) ?? monday
            let data = h.week(date)
            VStack(spacing: 0) {
                MojiWeek(
                    data: data, today: today, current: n == 0, unread: unread, trackBars: n == 1 && visible && unread,
                    stamp: n == 1 ? stamp : nil, flow: n == 0 ? flow : nil, expanded: expanded,
                    review: { toggleReview(date) },
                    previous: {
                        if reduce {
                            reader.scrollTo(1, anchor: .center)
                        } else {
                            withAnimation { reader.scrollTo(1, anchor: .center) }
                        }
                    },
                    choose: {
                        openWeek = nil
                        expanded = expanded == $0 ? nil : $0
                    })
                Button {
                    toggleReview(date)
                } label: {
                    HStack {
                        if n > 0 {
                            Text(reviewTotals(data)).monospacedDigit()
                        }
                        Spacer()
                        Text(openWeek == date ? "收起" : "周回顾 ›")
                    }.font(.footnote).foregroundStyle(Color.planSecondary)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                if openWeek == date {
                    WeekReviewRows(
                        store: store, week: date, period: data,
                        previous: h.week(calendar.date(byAdding: .day, value: -7, to: date) ?? date)
                    ) {
                        review = Review(id: date, page: $0)
                    }
                }
                if let day = data.days.first(where: { $0.date == expanded }) {
                    details(day)
                }
                ForEach(data.days.filter(isMonthEnd)) { day in
                    Button {
                        review = Review(id: day.date, page: .month)
                    } label: {
                        HStack {
                            Text("\(calendar.component(.month, from: day.date)) 月总结")
                            Spacer()
                            Text("›")
                        }.frame(minHeight: 48).contentShape(Rectangle())
                    }
                }
                Divider().padding(.top, 12)
            }
            .padding(.horizontal, 22).padding(.vertical, 12)
            .id(n)
        }
        if limit < count {
            ProgressView().padding().onAppear { limit = min(count, limit + 13) }
        }
    }

    private func toggleReview(_ date: Date) {
        withAnimation(motion.ease(0.22)) {
            expanded = nil
            openWeek = openWeek == date ? nil : date
        }
    }

    private func isMonthEnd(_ d: MojiHistory.Day) -> Bool {
        guard d.date <= today, let next = calendar.date(byAdding: .day, value: 1, to: d.date) else { return false }
        return calendar.component(.day, from: next) == 1
    }

    private func details(_ day: MojiHistory.Day) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text(day.date.formatted(.dateTime.month(.defaultDigits).day()))
                Spacer()
                Button("补记") { editor = Edit(id: day.date, record: nil) }.frame(minHeight: 44)
            }.font(.headline)
            ForEach(day.records) { r in
                Button {
                    editor = Edit(id: day.date, record: r)
                } label: {
                    HStack {
                        Text(r.hasPreciseTime ? "\(clock(r.startDate))–\(clock(r.endDate))" : "全天").monospacedDigit()
                        Text(r.title).lineLimit(2)
                        Spacer()
                        Text("›")
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
            }
            if day.records.isEmpty { Text("这天还没记时间").foregroundStyle(.secondary) }
            if !day.completed.isEmpty {
                Text("划掉 \(day.completed.count) 件").foregroundStyle(.secondary).padding(.top, 9)
                ForEach(day.completed) { Text($0.title).padding(.vertical, 4) }
            }
        }.font(.subheadline).padding(.vertical, 10)
    }
    private func clock(_ d: Date) -> String {
        String(format: "%d:%02d", calendar.component(.hour, from: d), calendar.component(.minute, from: d))
    }
}

private struct PreviousFrame: PreferenceKey {
    static var defaultValue: CGRect? { nil }
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) { value = nextValue() ?? value }
}

private enum ReviewPage: String {
    case trend = "每日趋势"
    case goals = "周目标"
    case letter = "给自己的信"
    case draft = "下周草稿"
    case month = "月总结"
}

private func reviewTotals(_ period: MojiHistory.Period) -> String {
    let minutes = Int(period.seconds) / 60
    return String(format: "专注 %d:%02d   划掉 %d 件", minutes / 60, minutes % 60, period.count)
}

private struct WeekReviewRows: View {
    @ObservedObject var store: PlanStore
    let week: Date
    let period: MojiHistory.Period
    let previous: MojiHistory.Period
    let show: (ReviewPage) -> Void
    @ObservedObject private var letters = AIWeeklyLetterState.shared
    @ObservedObject private var ai = AISettingsStore.shared
    private var key: String { PlanWorkflow.weekKey(week) }
    private var trend: String {
        guard let best = period.days.max(by: { $0.seconds < $1.seconds }), best.seconds > 0 else {
            return "这周还没有专注记录。"
        }
        let day = Array("日一二三四五六")[Calendar.current.component(.weekday, from: best.date) - 1]
        let delta = Int(period.seconds) / 60 - Int(previous.seconds) / 60
        let comparison = delta == 0 ? "和前一周一样" : "比前一周" + (delta > 0 ? "多" : "少") + "了 \(abs(delta)) 分钟"
        return "周\(day)专注最久，\(DurationText.full(minutes: Int(best.seconds) / 60))。本周\(comparison)。"
    }
    private func clock(_ m: Int) -> String { String(format: "%d:%02d", m / 60, m % 60) }
    private var goal: String {
        let goals = store.snapshot.weeklyGoals.filter { $0.weekStart == key }
        guard let g = goals.first(where: { $0.category == nil }) else {
            return goals.isEmpty ? "设置目标" : "\(goals.count) 个目标"
        }
        let summary = WorkflowWeekSummary.make(snapshot: store.snapshot, week: week)
        if let m = g.targetMinutes { return clock(summary.actualMinutes) + " / " + clock(m) }
        if let n = g.targetCount { return "\(summary.completed.count) / \(n) 件" }
        return "查看目标"
    }
    private func row(_ page: ReviewPage, _ value: String, preview: String? = nil) -> some View {
        Button {
            show(page)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(page.rawValue).font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(value + "  ›").font(.footnote).foregroundStyle(Color.planSecondary)
                }
                if let preview, !preview.isEmpty {
                    Text(preview).font(.body).lineSpacing(5).lineLimit(3).multilineTextAlignment(.leading)
                }
            }.padding(.vertical, 12).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading).contentShape(
                Rectangle())
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(.trend, "", preview: trend)
            Divider()
            row(.goals, goal)
            Divider()
            let visible = ai.isReady && ai.settings.weeklyLetter && !letters.isDismissed(week)
            row(.letter, "往期来信", preview: visible ? letters.letter(for: week)?.body : nil)
            Divider()
            let focus = store.snapshot.weeklyReflections.first { $0.weekStart == key }?.nextFocus ?? ""
            row(.draft, focus.isEmpty ? "写个开头" : "查看", preview: focus)
        }
    }
}

private struct MojiReview: View {
    @ObservedObject var store: PlanStore
    let page: ReviewPage
    @State var date: Date
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch page {
                    case .month:
                        MonthlySummaryView(records: store.records, checkInItems: store.checkInItems, anchorDate: $date)
                    case .trend:
                        WeeklySummaryView(records: store.records, checkInItems: store.checkInItems, anchorDate: $date)
                        Divider()
                        WorkflowWeekSection(store: store, week: PlanWorkflow.weekStart(date), section: .actual)
                    case .letter:
                        Text(AIWeeklyLetter.rangeText(date)).font(.headline)
                        MojiReviewLetter(store: store, monday: date)
                        NavigationLink("往期来信  ›") { WeeklyLetterArchiveView() }.frame(minHeight: 44)
                    case .goals, .draft:
                        Text(AIWeeklyLetter.rangeText(date)).font(.headline)
                        WorkflowWeekSection(store: store, week: date, section: page == .goals ? .goals : .reflection)
                    }
                }.padding(22).frame(maxWidth: 620)
            }.frame(maxWidth: .infinity)
                .background(Color.planBackground.ignoresSafeArea()).navigationTitle(page.rawValue)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { dismiss() } }
        }
    }
}

private struct MojiWeek: View {
    let data: MojiHistory.Period
    let today: Date
    let current: Bool
    let unread: Bool
    let trackBars: Bool
    let stamp: Date?
    let flow: Date?
    @MojiMotion private var motion
    @State private var sealSize: CGFloat = 1
    @State private var growth: CGFloat = 1
    @State private var filling: CGFloat = 1
    let expanded: Date?
    let review: () -> Void
    let previous: () -> Void
    let choose: (Date) -> Void
    private let c = Calendar.current
    private var heading: String {
        guard !current, let a = data.days.first?.date, let b = data.days.last?.date else { return "这一周" }
        let start = "\(c.component(.month, from: a))月\(c.component(.day, from: a))日"
        let endMonth = c.isDate(a, equalTo: b, toGranularity: .month) ? "" : "\(c.component(.month, from: b))月"
        let year = c.isDate(a, equalTo: today, toGranularity: .year) ? "" : "\(c.component(.year, from: a))年"
        return "\(year)\(start) — \(endMonth)\(c.component(.day, from: b))日"
    }
    private var totals: String { reviewTotals(data) }
    private var seal: some View {
        ZStack {
            Image("InkSeal").resizable()
            Image("InkSealGrain").resizable().opacity(0.21)
            Image("InkSealBi").resizable().frame(width: 18, height: 18)
        }.foregroundStyle(Color.planVermilion).frame(width: 22, height: 22)
            .scaleEffect(sealSize).opacity(sealSize > 1.35 ? 0 : 1).accessibilityHidden(true)
    }
    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Button(action: review) {
                    HStack {
                        Text(heading).font(current ? .headline : .subheadline)
                        Spacer(minLength: 2)
                        if current && !unread {
                            Text(totals).font(.caption).monospacedDigit()
                        } else if !current {
                            seal
                        }
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityHint("打开周回顾")
                if current && unread {
                    Button(action: previous) {
                        HStack {
                            Text("上周 ›")
                            seal
                        }.frame(minHeight: 44)
                    }.accessibilityLabel("查看上周")
                }
            }
            let high = max(60, data.days.map(\.seconds).max() ?? 0)
            let height: CGFloat = current ? 94 : 47
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(data.days.enumerated()), id: \.offset) { i, d in
                    let future = d.date > today
                    Button {
                        choose(d.date)
                    } label: {
                        VStack(spacing: 6) {
                            ZStack(alignment: .bottom) {
                                if !future && d.seconds > 0 {
                                    Image("InkBar" + String(i % 4 + 1)).resizable()
                                        .frame(
                                            width: current ? 17 : 13, height: max(6, height * CGFloat(d.seconds / high))
                                        )
                                        .scaleEffect(x: 1, y: growth * (d.date == today ? filling : 1), anchor: .bottom)
                                        .animation(
                                            stamp != nil && growth == 1
                                                ? motion.ease(0.34)?.delay(Double(i) * 0.07) : nil, value: growth
                                        )
                                        .animation(motion.ease(0.23), value: d.seconds)
                                }
                                Rectangle().frame(width: 24, height: 1).opacity(future ? 0.28 : 0.52)
                            }.frame(height: height, alignment: .bottom)
                                .inkFrame(d.date == today ? "bar" : d.date.description, in: "time")
                            Tallies(count: future ? 0 : d.strokes).frame(width: 33, height: 16)
                            Text(d.date == today ? "今天" : ["一", "二", "三", "四", "五", "六", "日"][i]).font(.caption)
                                .fontWeight(d.date == today ? .bold : .regular).opacity(future ? 0 : 1)
                        }.frame(maxWidth: .infinity).padding(.vertical, 6).contentShape(Rectangle())
                            .background(
                                Color.planPrimary.opacity(d.date == expanded ? 0.08 : 0),
                                in: RoundedRectangle(cornerRadius: 6))
                    }
                    .accessibilityLabel(
                        "\(d.date.formatted(.dateTime.month().day().weekday()))，专注 \(Int(d.seconds) / 60) 分钟，划掉 \(d.completed.count) 件"
                    )
                    .accessibilityAddTraits(d.date == expanded ? .isSelected : [])
                    .disabled(future)
                }
            }
            .background {
                if trackBars {
                    GeometryReader { p in
                        Color.clear.preference(key: PreviousFrame.self, value: p.frame(in: .named("moji-history")))
                    }
                }
            }
        }
        .task(id: stamp) {
            guard stamp != nil && motion == .full else {
                growth = 1
                sealSize = 1
                return
            }
            growth = 0
            sealSize = 1.6
            do {
                try await Task.sleep(for: .milliseconds(24))
                growth = 1
                try await Task.sleep(for: .milliseconds(745))
                withAnimation(.easeIn(duration: 0.22)) { sealSize = 0.85 }
                try await Task.sleep(for: .milliseconds(222))
                withAnimation(.easeOut(duration: 0.17)) { sealSize = 1 }
            } catch {}
        }
        .task(id: flow) {
            guard flow != nil && motion == .full else {
                filling = 1
                return
            }
            filling = 0.65
            do {
                try await Task.sleep(for: .milliseconds(685))
                withAnimation(.easeOut(duration: 0.2)) { filling = 1 }
            } catch {}
        }
    }
}

private struct Tallies: View {
    let count: Int
    var body: some View {
        Canvas { context, size in
            let points: [(CGFloat, CGFloat, CGFloat, CGFloat)] =
                [(1, 2, 13, 2), (7, 2, 7, 14), (7, 7, 13, 7), (2, 7, 2, 14), (0, 14, 14, 14)]
            for n in 0..<count {
                let p = points[n % 5]
                let x = count > 5 ? CGFloat(n / 5) * 18 + 0.5 : (size.width - 14) / 2
                var stroke = context
                stroke.translateBy(x: x + (p.0 + p.2) / 2, y: (p.1 + p.3) / 2)
                if p.0 == p.2 { stroke.rotate(by: .degrees(90)) }
                let width = max(p.2 - p.0, p.3 - p.1)
                stroke.draw(Image("InkTally"), in: CGRect(x: -width / 2, y: -1.3, width: width, height: 2.6))
            }
        }.accessibilityHidden(true)
    }
}

private struct MojiClock: View {
    @ObservedObject var store: PlanStore
    @ObservedObject var timer: PomodoroEngine
    let choices: [CheckInItem]
    let width: CGFloat
    let height: CGFloat
    @Binding var alone: Bool
    let settings: () -> Void
    let goWrite: () -> Void
    @AppStorage("moji.time.up", store: SharedPersistence.sharedDefaults) private var up = false
    @AppStorage(PlanSettingsKeys.hapticsEnabled, store: SharedPersistence.sharedDefaults) private var haptics = true
    @State private var setup = false
    @State private var ending = false
    @State private var conflict = false
    @State private var draft: Int?
    @State private var angle: CGFloat?
    @MojiMotion private var motion
    @State private var traced: CGFloat = 0
    @State private var turns: CGFloat = 0

    private var running: Bool { store.countUp?.isRunning ?? timer.isRunning }
    private var timed: Bool {
        !timer.isAwaitingHandoff && (timer.isRunning || timer.remainingSeconds() < timer.phaseDurationSeconds)
    }
    private var countingUp: Bool {
        store.countUp != nil || (up && !timed && !timer.isAwaitingHandoff && timer.phase == .focus)
    }
    private var active: Bool { store.countUp != nil || timed }
    private var subject: String {
        if let watch = store.countUp { return watch.title }
        if timer.phase.isBreak { return timer.phase.displayName }
        return timer.linkedPlanID == nil ? "专注" : timer.title
    }
    private var descriptor: String {
        if countingUp { return "正着数  ⌄" }
        return "倒着数 · \(timer.phaseDurationSeconds / 60) 分 · 休息 \(timer.shortBreakMinutes) 分  ⌄"
    }
    private var firstAction: String {
        if active { return running ? "停一下" : "继续" }
        return timer.pendingNextPhase.map { "开始\($0.displayName)" } ?? "开始"
    }
    private func toggle() {
        if let watch = store.countUp {
            if watch.isRunning { store.pauseCountUp() } else { store.resumeCountUp() }
        } else if countingUp {
            let id = timer.linkedPlanID
            if store.startCountUp(planID: id) { if id != nil { timer.unlink() } } else { conflict = true }
        } else if store.activeSession != nil && timer.phase == .focus && !timer.isRunning {
            conflict = true
        } else {
            timer.toggle()
        }
    }
    private func finish(keep: Bool) {
        if store.countUp != nil { store.finishCountUp() } else { timer.terminate(keepRecord: keep) }
        alone = false
    }

    var body: some View {
        let short = !alone && height < 420
        VStack(spacing: short ? 4 : 8) {
            if !alone {
                HStack {
                    Menu {
                        Button("不选，直接专注") { timer.unlink() }
                        ForEach(choices) { item in Button(item.title) { timer.link(to: item) } }
                    } label: {
                        Text(subject + (active ? "" : "  ⌄")).lineLimit(1).frame(minHeight: 44)
                    }.disabled(!timer.canChangeLinkedPlan || active)
                    Spacer(minLength: 18)
                    Button("设置", action: settings).frame(minWidth: 44, minHeight: 44)
                }.padding(.horizontal, 22)
            }
            // Leave room above the tab bar for both rows and the controls.
            let normal = max(180, min(width * 0.70, height * 0.5, 380))
            let diameter = short ? max(120, min(normal, height - 170)) : normal
            dial(diameter).padding(.vertical, short ? 3 : 14)
            if alone {
                Text(subject)
            } else {
                Button(descriptor) { setup = true }
                    .font(.subheadline).foregroundStyle(Color.planSecondary).frame(minHeight: 44)
                MojiGlassGroup {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) { actions }.fixedSize(horizontal: true, vertical: false)
                        VStack(spacing: 10) { actions }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: alone ? max(0, height - 2) : 0)
        .onChange(of: running) { _, value in if !value { alone = false } }
        .onReceive(NotificationCenter.default.publisher(for: .mojiConfirmPomodoroTermination)) { _ in
            alone = false
            if active || timer.isAwaitingHandoff { ending = true }
        }
        .confirmationDialog("结束这次计时？", isPresented: $ending, titleVisibility: .visible) {
            if store.countUp != nil || timer.canKeepCurrentRecord() { Button("结束并记录") { finish(keep: true) } }
            if store.countUp == nil { Button("结束，不记录", role: .destructive) { finish(keep: false) } }
        }
        .alert("已有计时，或这件事已改变", isPresented: $conflict) {
            Button("去写查看", action: goWrite)
            Button("知道了", role: .cancel) {}
        }
        .sheet(
            isPresented: $setup,
            onDismiss: {
                timer.refreshFromPreferences()
                if up && !active && !timer.isAwaitingHandoff { timer.selectPhase(.focus) }
            }
        ) {
            NavigationStack {
                PomodoroSettingsView(timer: timer, canSwitch: !active && !timer.isAwaitingHandoff)
                    .navigationTitle("计时").toolbar { Button("完成") { setup = false } }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        Button(firstAction, action: toggle).modifier(MojiFloatingAction())
        if active || timer.isAwaitingHandoff {
            Button("结束") { ending = true }.modifier(MojiFloatingAction())
        }
    }

    private func dial(_ diameter: CGFloat) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { time in
            let seconds =
                draft.map { $0 * 60 }
                ?? (countingUp ? store.countUp?.seconds(at: time.date) ?? 0 : timer.remainingSeconds(at: time.date))
            let ratio = countingUp || !active ? 1.0 : Double(seconds) / Double(max(1, timer.phaseDurationSeconds))
            ZStack {
                Image("InkTimerRingV2").resizable().opacity(0.12)
                Image("InkTimerRingV2").resizable().mask(InkArc(amount: min(1, max(0, ratio)) * traced))
                if let angle {
                    Image("InkBrushTip").resizable().frame(width: 22, height: 22)
                        .offset(x: cos(angle) * diameter * 0.461, y: sin(angle) * diameter * 0.461).allowsHitTesting(
                            false)
                }
                Button {
                    if running { alone.toggle() } else { toggle() }
                } label: {
                    Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                        .font(.system(size: 58, weight: .light)).monospacedDigit()
                        // The rough inner edge narrows at the corners of the
                        // glyphs. Fit the label independently of its tap area.
                        .lineLimit(1).minimumScaleFactor(height < 420 ? 0.2 : 0.4)
                        .frame(width: diameter * (height < 420 ? 0.56 : 0.72))
                        .frame(width: diameter * 0.72, height: diameter * 0.65).contentShape(Circle())
                }.accessibilityHint(running ? "切换全屏计时" : firstAction)
                if !active && !countingUp && !timer.isAwaitingHandoff {
                    Circle().stroke(Color.clear, lineWidth: 43)
                        .contentShape(RingHitArea())
                        .gesture(twist(diameter))
                        .accessibilityElement().accessibilityLabel("计时分钟")
                        .accessibilityValue("\(seconds / 60)")
                        .accessibilityAdjustableAction { direction in
                            let minutes = seconds / 60 + (direction == .increment ? 1 : -1)
                            if timer.phase.durationRange.contains(minutes) {
                                timer.applyDuration(minutes, to: timer.phase)
                            }
                        }
                }
            }
        }.frame(width: diameter, height: diameter).inkFrame("dial", in: "time")
            .onAppear { withAnimation(MojiEntrance.first("time") ? motion.ease(0.34) : nil) { traced = 1 } }
    }
    private func twist(_ diameter: CGFloat) -> some Gesture {
        func radians(_ p: CGPoint) -> CGFloat { atan2(p.y - diameter / 2, p.x - diameter / 2) }
        return DragGesture(minimumDistance: 8).onChanged { drag in
            let value = radians(drag.location)
            let delta = value - (angle ?? radians(drag.startLocation))
            angle = value
            let original = timer.phaseDurationSeconds / 60
            let maximum = timer.phase.durationRange.upperBound
            turns = min(
                CGFloat(maximum - original), max(CGFloat(-original), turns + atan2(sin(delta), cos(delta)) * 30 / .pi))
            let new = original + Int(turns.rounded())
            if new != draft && new % 5 == 0 && haptics { UISelectionFeedbackGenerator().selectionChanged() }
            draft = new
        }.onEnded { _ in
            if let draft, draft > 0 { timer.applyDuration(draft, to: timer.phase) }
            angle = nil
            turns = 0
            draft = nil
        }
    }
}

private struct RingHitArea: Shape {
    func path(in rect: CGRect) -> Path {
        Path(ellipseIn: rect).strokedPath(.init(lineWidth: 44))
    }
}

private struct MojiReviewLetter: View {
    @ObservedObject var store: PlanStore
    let monday: Date
    @ObservedObject private var ai = AISettingsStore.shared
    @ObservedObject private var letters = AIWeeklyLetterState.shared
    @State private var notice: String?
    @State private var letterReflection: WeeklyLetter?
    @State private var letterNextWeek: WeeklyLetter?
    var body: some View {
        if ai.isReady {
            VStack(spacing: 10) {
                Toggle(
                    "本周来信",
                    isOn: Binding(
                        get: { ai.settings.weeklyLetter },
                        set: { value in
                            notice = ai.tryChange { $0.weeklyLetter = value }
                            AIWeeklyLetterNotifier.reschedule()
                        }
                    )
                )
                .accessibilityIdentifier("ai.weeklyLetter")
                if let notice { Text(notice).font(.caption) }
                if ai.settings.weeklyLetter, !letters.isDismissed(monday), let letter = letters.letter(for: monday) {
                    let facts = AIWeeklyLetter.facts(items: store.checkInItems, records: store.records, week: monday)
                    WeeklyLetterCard(
                        range: AIWeeklyLetter.rangeText(monday),
                        content: .letter(letter, facts: AIWeeklyLetter.factsLine(facts)),
                        showsNextWeek: AIDrafting.canDraftNextWeek(week: monday, now: AIClock.now()),
                        putIntoReflection: { letterReflection = letter },
                        draftNextWeek: { letterNextWeek = letter },
                        dismiss: { letters.dismiss(monday) })
                }
            }
            .sheet(item: $letterReflection) { letter in
                let monday =
                    AIWeeklyLetter.monday(fromKey: letter.week) ?? AIWeeklyLetter.letterWeek(now: AIClock.now())
                WeeklyReflectionEditor(
                    store: store,
                    week: monday,
                    reflection: store.snapshot.weeklyReflections.first { $0.weekStart == letter.week },
                    initialDraft: AIWeeklyLetter.reflectionDraft(letter)
                )
            }
            .sheet(item: $letterNextWeek) { letter in
                let monday =
                    AIWeeklyLetter.monday(fromKey: letter.week) ?? AIWeeklyLetter.letterWeek(now: AIClock.now())
                PlanDraftSheet(
                    store: store, title: "下周草稿", subject: "按这一周的记录和“下周关注”拟的",
                    waitingText: "正在拟下周", origin: AIWriteText.nextWeekOrigin,
                    summary: { count, _ in AIWriteText.nextWeek(count: count) },
                    // Taken up from the letter: the offer under 周复盘 for that week goes too.
                    onAccept: { _ in ai.markNextWeekOfferHandled(PlanWorkflow.weekKey(monday)) },
                    load: { try await AIAssistant.shared.draftNextWeek(snapshot: store.snapshot, week: monday) })
            }
        }
    }
}
