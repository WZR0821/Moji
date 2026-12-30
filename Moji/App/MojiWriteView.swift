import SwiftUI
import UIKit

struct MojiWriteView: View {
    @ObservedObject var store: PlanStore
    @ObservedObject var timer: PomodoroEngine
    let today: Date
    let pulse: Int
    @Binding var target: MojiTarget?
    let land: () -> Void
    let days: (Date, UUID?, UUID?) -> Void
    let time: (MojiTarget?) -> Void
    @StateObject private var speech = SpeechCapture()
    @ObservedObject private var ai = AISettingsStore.shared
    @AppStorage(TodaySettingsKeys.entryKind, store: SharedPersistence.sharedDefaults) private var kind = "jot"
    @AppStorage(PlanSettingsKeys.carryOverUnfinishedPlans, store: SharedPersistence.sharedDefaults) private var carry =
        true
    @Environment(\.scenePhase) private var scene
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var focused: Bool
    @ScaledMetric(relativeTo: .title3) private var inputSize: CGFloat = 21
    @StateObject private var swipes = WritingSwipes()
    @State private var draft = MojiWriting()
    @State private var model: MojiIndex?
    @State private var limit = 30
    @State private var all = false
    @State private var folded = false
    @State private var editing: UUID?
    @State private var selected = Set<UUID>()
    @State private var selecting = false
    @State private var fresh: UUID?
    @State private var scrollID: UUID?
    @State private var destination: Date?
    @State private var destinationToken = UUID()
    @State private var sheet: WritingSheet?
    @State private var article: MemoItem?
    @State private var notice: String?
    @State private var deletedMemo: UUID?
    @State private var deletedPlan: MojiRemovedPlan?
    @State private var undoToken = UUID()
    @State private var autoOpened = false
    @State private var large = false
    @State private var search = false
    @State private var summaryOpen = false
    @State private var showIntro = false
    @MojiMotion private var motion
    // Read positions only when launching a transition. Scrolling must not cause
    // a wholesale feed update each time a visible row moves by one pixel.
    private final class PositionCache {
        var frames: [String: CGRect] = [:]
    }
    @State private var positions = PositionCache()
    private var frames: [String: CGRect] { positions.frames }
    @State private var flight: Date?
    @State private var flightText = ""
    @State private var restored: UUID?
    @State private var launching = false
    @State private var anchor = UnitPoint.center
    private func turnPage(_ m: MemoItem?) {
        if let m {
            let rect = frames[m.id.uuidString] ?? frames["input"] ?? .zero
            let height = frames["screen"]?.height ?? 1
            anchor = UnitPoint(x: 0.5, y: max(0, min(1, rect.midY / max(1, height))))
        }
        withAnimation(motion.ease(0.32)) { article = m }
    }
    private func updateFeed() {
        let next = project()
        let changed =
            model?.tasks.count != next.tasks.count || model?.notes.count != next.notes.count
            || model?.pinned.count != next.pinned.count
        withAnimation(changed ? motion.ease(0.4) : nil) { model = next }
    }
    private var category: RecordCategory {
        RecordCategory(
            rawValue: SharedPersistence.sharedDefaults.string(forKey: PlanSettingsKeys.defaultCategory) ?? "") ?? .study
    }
    private var info: EntrySuggestion { draft.suggestion(draft.lines.first ?? "", now: today, category: category) }
    private var task: Bool { draft.asTask(info) }
    private var isEvening: Bool { ai.settings.eveningWrap && AIEveningWrap.isEvening(Date()) }
    private func project() -> MojiIndex {
        MojiIndex(
            store.snapshot, now: today, carriesOver: carry, focusedID: store.countUp?.planID,
            hidden: store.pendingMemoDeletions)
    }
    private func collapse() {
        swipes.opened = nil
        if let id = editing, store.memos.contains(where: { $0.id == id }) { finish(id) }
        editing = nil
    }
    private func finish(_ id: UUID) {
        let hidden = store.pendingMemoDeletions.contains(id)
        if !store.finishMemoEditing(id: id) {
            notice = store.memoWriteError ?? "未能保存备忘"
            return
        }
        if !hidden && store.pendingMemoDeletions.contains(id) { showUndo(memo: id) }
    }
    private func showUndo(memo: UUID? = nil, plan: MojiRemovedPlan? = nil) {
        deletedMemo = memo
        deletedPlan = plan
        let token = UUID()
        undoToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if undoToken == token {
                deletedMemo = nil
                deletedPlan = nil
            }
        }
    }
    private func undo() {
        let id = deletedMemo ?? deletedPlan?.item.id
        let ok =
            deletedMemo.map { store.undoMemoDeletion(id: $0) } ?? deletedPlan.map { store.restoreForWriting($0) }
            ?? false
        if !ok {
            notice = "撤销期限已过，或内容已改变"
        } else {
            restored = id
            fresh = id
        }
        deletedMemo = nil
        deletedPlan = nil
    }
    private func remove(_ p: CheckInItem) {
        collapse()
        guard let undo = store.removeForWriting(p.id) else {
            notice = "未能删除，请确认计时已结束"
            return
        }
        showUndo(plan: undo)
    }
    private func erase(_ m: MemoItem) {
        editing = nil
        if store.requestMemoDeletion(id: m.id) { showUndo(memo: m.id) } else { notice = store.memoWriteError ?? "未能删除" }
    }
    private func toggleKind() {
        let choice = !task
        kind = choice ? "todo" : "jot"
        draft.preference = choice
        draft.forcePlan = choice
        draft.checklist = false
    }
    private func dictate() {
        focused = true
        speech.toggle(appendingTo: draft.text, write: { draft.text = $0 }) { notice = "请在系统设置里允许使用麦克风和语音识别" }
    }
    private func submit() {
        let batch = draft.batch(
            at: Date(), category: category,
            minutes: MojiLocalRules.typicalMinutes(for: category, snapshot: store.snapshot) ?? 25)
        guard batch.count > 0 else { return }
        guard store.writeBatch(batch) else {
            notice = "没有保存成功，输入的字还在"
            return
        }
        if speech.isListening { speech.stop() }
        let wasList = draft.checklist
        flightText = batch.plans.first?.title ?? ""
        draft = MojiWriting(preference: kind == "todo")
        large = false
        autoOpened = false
        focused = true
        UserDefaults.standard.removeObject(forKey: "moji.entry.draft")
        receipt(batch)
        if wasList {
            turnPage(batch.notes.first)
            focused = false
        }
    }
    private func receipt(_ batch: MojiWriting.Batch) {
        let next = project()
        withAnimation(motion.ease(0.30)) { model = next }
        if next.expandsToday(afterAdding: batch.ids) { all = true }
        let d = batch.plans.map(\.scheduledStart).filter {
            $0 >= Calendar.current.startOfDay(for: today).addingTimeInterval(1)
                && !Calendar.current.isDate($0, inSameDayAs: today)
        }.min()
        destination = d
        let token = UUID()
        destinationToken = token
        if d != nil {
            if motion == .full { flight = Date() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { if token == destinationToken { destination = nil } }
        }
        let id =
            next.tasks.dropFirst(5).first(where: { batch.ids.contains($0.id) })?.id ?? next.tasks.first(where: {
                batch.ids.contains($0.id)
            })?.id ?? batch.notes.first?.id
        fresh = id
        if let id, next.tasks.firstIndex(where: { $0.id == id }).map({ $0 >= 5 }) == true { scrollID = id }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if fresh == id { fresh = nil } }
    }
    private func accept(_ request: MojiTarget) {
        collapse()
        switch request {
        case .speak: dictate()
        case .inbox: receiveShare()
        case .search: search = true
        case .memos: if let id = project().noteRows().first?.memo.id { scrollID = id }
        case .plan(let id):
            if let p = store.checkInItems.first(where: { $0.id == id }) {
                let index = project()
                if index.home(p) == .days {
                    days(p.scheduledStart, id, nil)
                } else if index.home(p) == .time {
                    time(.time(p.completedAt ?? p.scheduledStart))
                } else if p.isArchived == true {
                    sheet = .detail(p)
                } else {
                    all = true
                    folded = true
                    editing = id
                    scrollID = id
                }
            }
        case .memo(let id):
            guard let m = store.memos.first(where: { $0.id == id }) else { return }
            if let i = model?.notes.firstIndex(where: { $0.id == id }) { limit = max(i + 4, limit) }
            if long(m) || (m.isPinned && model?.pinned.prefix(3).contains(where: { $0.id == id }) != true) {
                turnPage(m)
            } else {
                editing = id
                scrollID = id
            }
        case .template: sheet = .templates
        case .day(let id):
            if let e = model?.dates.entries.first(where: { $0.id == id }) { days(e.date, nil, id) }
        case .time, .week: time(request)
        }
    }
    private func receiveShare() {
        guard sheet == nil, let shared = ShareInbox.oldest() else { return }
        if ai.isReady {
            sheet = .load(shared)
        } else if ai.shouldIntroduceShare(shared.id) {
            ai.markShareIntroduced(shared.id)
            showIntro = true
        }
    }
    private func open(_ id: UUID) {
        focused = false
        if selecting {
            if !selected.insert(id).inserted { selected.remove(id) }
            return
        }
        let was = editing == id
        collapse()
        if !was { editing = id }
    }
    private func start(_ p: CheckInItem) {
        guard !timer.isRunning, store.countUp == nil, store.activeSession == nil,
            timer.remainingSeconds() >= timer.phaseDurationSeconds, !timer.isAwaitingHandoff
        else {
            time(nil)
            return
        }
        if SharedPersistence.sharedDefaults.bool(forKey: "moji.time.up") {
            guard store.startCountUp(planID: p.id) else {
                notice = "请先结束当前计时"
                return
            }
        } else {
            timer.selectPhase(.focus)
            timer.link(to: p)
            guard timer.linkedPlanID == p.id else {
                notice = "已有计时，请先结束"
                return
            }
            timer.start()
        }
        time(nil)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                feed(geo.size)
                    .opacity(article == nil && !large ? 1 : 0)
                    .allowsHitTesting(article == nil && !large).accessibilityHidden(article != nil || large)
                if let article {
                    WritingArticle(store: store, original: article) {
                        finish(article.id)
                        turnPage(nil)
                    }.id(article.id).transition(
                        motion == .full ? .scale(scale: 0.10, anchor: anchor).combined(with: .opacity) : .opacity)
                } else if large {
                    VStack {
                        HStack {
                            Button("收起") {
                                large = false
                                autoOpened = true
                            }
                            Spacer()
                            Button("记下", action: submit)
                        }
                        TextEditor(text: $draft.text).font(.system(size: inputSize)).scrollContentBackground(.hidden)
                            .focused(
                                $focused)
                        chip
                    }.padding(20).background(Color.planBackground)
                }
            }.frame(maxWidth: 620).frame(maxWidth: .infinity)
                .clipShape(MojiPageClip(bottomInset: geo.safeAreaInsets.bottom))
                .overlay(alignment: .top) {
                    Color.planBackground.frame(height: geo.safeAreaInsets.top)
                        .offset(y: -geo.safeAreaInsets.top).allowsHitTesting(false)
                }
                .inkFrame("screen", in: "writing").coordinateSpace(name: "writing")
                .onPreferenceChange(MojiFrames.self) { positions.frames = $0 }
                .overlay {
                    if let flight, motion == .full {
                        let row = frames["input"] ?? .zero
                        let screen = frames["screen"] ?? .zero
                        let origin = CGPoint(x: row.minX + 18, y: row.minY + 24)
                        InkFlight(
                            from: origin, to: CGPoint(x: screen.midX, y: screen.height + 10), start: flight,
                            duration: 0.42, circle: true)
                        TimelineView(.animation) { tick in
                            let u = min(1, max(0, tick.date.timeIntervalSince(flight) / 0.14))
                            Text(flightText).lineLimit(1).frame(width: max(1, row.width - 40), alignment: .leading)
                                .scaleEffect(1 - u, anchor: .leading).opacity(1 - u).position(x: row.midX, y: origin.y)
                        }.allowsHitTesting(false)
                    }
                }
        }
        .foregroundStyle(Color.planPrimary).background(Color.planBackground.ignoresSafeArea())
        .buttonStyle(.plain)
        .safeAreaInset(edge: .bottom) { bottom }
        .sheet(item: $sheet) { panel($0) }
        .fullScreenCover(isPresented: $search) {
            MojiFindView(store: store) { next in
                search = false
                if let next { DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { accept(next) } }
            }
        }
        .aiIntroSheet(isPresented: $showIntro)
        .alert("墨记", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("好") {}
        } message: {
            Text(notice ?? "")
        }
        .task(id: flight) {
            guard flight != nil else { return }
            do {
                try await Task.sleep(for: .milliseconds(420))
                flight = nil
                land()
            } catch {}
        }
        .task(id: restored) {
            guard restored != nil else { return }
            do {
                try await Task.sleep(for: .milliseconds(420))
                restored = nil
                fresh = nil
            } catch {}
        }
        .onAppear {
            if MojiEntrance.first("write") && motion == .full {
                launching = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { launching = false }
            }
            model = project()
            draft.preference = kind == "todo"
            if draft.text.isEmpty { draft.text = UserDefaults.standard.string(forKey: "moji.entry.draft") ?? "" }
            if let target {
                accept(target)
                self.target = nil
            } else {
                receiveShare()
            }
        }
        .onDisappear {
            collapse()
            speech.stop()
            focused = false
            checkpoint()
            flight = nil
        }
        .onChange(of: target) { _, req in
            if let req {
                accept(req)
                target = nil
            }
        }
        .onChange(of: today) { _, _ in model = project() }
        .onChange(of: carry) { _, _ in model = project() }
        .onChange(of: store.snapshot) { _, _ in updateFeed() }
        .onChange(of: store.pendingMemoDeletions) { _, _ in updateFeed() }
        .onChange(of: store.memoWriteError) { _, e in if let e { notice = e } }
        .onChange(of: scene) { _, value in if value != .active { checkpoint() } else { receiveShare() } }
        .task(id: draft.text) {
            do {
                try await Task.sleep(for: .milliseconds(320))
                checkpoint()
            } catch {}
        }
    }
    private func checkpoint() {
        UserDefaults.standard.set(draft.text, forKey: "moji.entry.draft")
    }

    private func feed(_ size: CGSize) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    composer.inkFrame("input", in: "writing").id("top").padding(.bottom, 10)
                    if let model {
                        todayGroup(model)
                        Color.clear.frame(height: 31)
                        Section {
                            let rows = model.noteRows(limit: limit)
                            ForEach(rows, id: \.memo.id) { row in
                                memoRow(row).id(row.memo.id)
                                    .onAppear {
                                        if row.memo.id == rows.last?.memo.id && rows.count == limit { limit += 30 }
                                    }
                            }
                        } header: {
                            HStack {
                                Text("记下的").font(.headline)
                                Spacer()
                                Button("找") {
                                    focused = false
                                    collapse()
                                    search = true
                                }.font(.callout.weight(.semibold)).frame(
                                    minWidth: 44, minHeight: 44, alignment: .trailing)
                            }.padding(.bottom, 8).background(Color.planBackground.ignoresSafeArea(edges: .top)).zIndex(
                                5)
                        }
                    }
                }.padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 72)
                    .frame(maxWidth: .infinity, minHeight: size.height, alignment: .topLeading)
                    .background {
                        Color.clear.contentShape(Rectangle()).onTapGesture {
                            focused = false
                            UIApplication.shared.sendAction(
                                #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        }
                    }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .environmentObject(swipes)
                .scrollBounceBehavior(.always, axes: .vertical)
                .scrollDismissesKeyboard(.immediately)
                .onDisappear { swipes.opened = nil }
                .onChange(of: pulse) { _, _ in
                    swipes.opened = nil
                    proxy.scrollTo("top", anchor: .top)
                }
                .onChange(of: focused) { _, yes in
                    if yes && !large {
                        collapse()
                        proxy.scrollTo("top", anchor: .top)
                    }
                }
                .onChange(of: scrollID) { _, id in
                    if let id {
                        swipes.opened = nil
                        DispatchQueue.main.async {
                            if let model, let plan = store.checkInItems.first(where: { $0.id == id }) {
                                proxy.scrollTo(PlanLine(plan, model).id, anchor: .center)
                            } else {
                                proxy.scrollTo(id, anchor: .center)
                            }
                            scrollID = nil
                        }
                    }
                }
                .onChange(of: draft.text) { before, value in
                    if value.isEmpty {
                        draft.forcePlan = nil
                        draft.date = nil
                        draft.clock = false
                        draft.combine = false
                        autoOpened = false
                    }
                    if !large && value.hasSuffix("\n") && value == before + "\n" {
                        draft.text = before
                        if !before.isEmpty { submit() }
                    } else if !large && focused && !autoOpened && value.count > 24 {
                        let rect = (value as NSString).boundingRect(
                            with: CGSize(width: max(120, min(620, size.width) - 136), height: .greatestFiniteMagnitude),
                            options: [.usesLineFragmentOrigin, .usesFontLeading],
                            attributes: [.font: UIFont.systemFont(ofSize: inputSize)], context: nil)
                        if rect.height > max(200, UIScreen.main.bounds.height * 0.5) { large = true }
                    }
                }
        }
    }
    private var composer: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                kindButton
                TextField("写点什么", text: $draft.text, axis: .vertical).font(.system(size: inputSize)).focused($focused)
                    .lineLimit(1...16).submitLabel(.return).onSubmit(submit)
                if !draft.text.isEmpty { Button("记下", action: submit).frame(minHeight: 44) }
            }.frame(minHeight: 48)
            Image("InkRule").renderingMode(.template).resizable().frame(height: 9).opacity(0.72)
            chip
        }
    }
    private var kindButton: some View {
        Button(action: toggleKind) { WritingMark(task: task, seed: 0).frame(width: 24, height: 34) }
            .accessibilityLabel(task ? "改为随手记" : "改为要做的事")
    }
    @ViewBuilder private var chip: some View {
        if !draft.lines.isEmpty {
            HStack {
                Button(action: { sheet = .destination }) {
                    Text(task ? destinationText : draft.checklist ? "清单  ⌄" : "记成随手记  ⌄").font(.subheadline)
                }.modifier(MojiFloatingAction(height: 48))
                if draft.lines.count > 1 && !draft.checklist {
                    Button(draft.combine ? "合成一条" : "记成 \(draft.lines.count) 条") { draft.combine.toggle() }.font(
                        .caption)
                }
            }.padding(.vertical, 5)
        } else if let destination {
            Button("已放到 \(dateText(destination)) · 去看") {
                days(destination, nil, nil)
                self.destination = nil
            }.modifier(MojiFloatingAction())
        }
    }
    private func dateText(_ d: Date) -> String {
        "\(Calendar.current.component(.month,from:d))月\(Calendar.current.component(.day,from:d))日"
    }
    private var destinationText: String {
        let day = info.day ?? today
        let gap =
            Calendar.current.dateComponents([.day], from: today, to: Calendar.current.startOfDay(for: day)).day ?? 0
        let dayName =
            gap == 0
            ? "今天"
            : gap == 1
                ? "明天"
                : gap > 1 && gap < 7
                    ? "周" + String(Array("日一二三四五六")[Calendar.current.component(.weekday, from: day) - 1])
                    : dateText(day)
        let clock = info.scheduleKind == .exactTime ? String(format: " %d:%02d", info.hour, info.minute) : ""
        return "放到" + dayName + clock + (gap > 0 ? "，在日子里" : "") + "  ⌄"
    }
    private var bottom: some View {
        MojiGlassGroup {
            VStack(spacing: 8) {
                if deletedMemo != nil || deletedPlan != nil {
                    HStack {
                        Text("已删除")
                        Spacer(minLength: 8)
                        Button("撤销", action: undo).fixedSize()
                    }.padding(.horizontal, 20).frame(minHeight: 48).modifier(MojiPaperTools())
                }
                if selecting {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            cancelSelection
                            Spacer(minLength: 4)
                            Text("已选 \(selected.count)").fixedSize()
                            Spacer(minLength: 4)
                            arrange
                        }
                        VStack(spacing: 2) {
                            Text("已选 \(selected.count)")
                            HStack { cancelSelection; Spacer(); arrange }
                        }
                    }.padding(.horizontal, 20).frame(minHeight: 50).modifier(MojiPaperTools())
                } else if focused {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 0) {
                            kindButton
                            Spacer(minLength: 4)
                            timeTool
                            Spacer(minLength: 4)
                            listTool
                            Spacer(minLength: 4)
                            templatesTool
                            Spacer(minLength: 4)
                            microphone
                        }
                        VStack(spacing: 2) {
                            HStack { kindButton; Spacer(); timeTool; Spacer(); microphone }
                            HStack { listTool; Spacer(); templatesTool }
                        }
                    }.padding(.horizontal, 12).frame(minHeight: 50).modifier(MojiPaperTools())
                }
            }.buttonStyle(MojiToolButton()).foregroundStyle(Color.planPrimary)
        }.frame(maxWidth: 604).padding(.horizontal, 12)
    }

    private var cancelSelection: some View {
        Button("取消") { selecting = false; selected = [] }.fixedSize()
    }
    private var arrange: some View {
        Button("整理") { sheet = .batch }.fixedSize().disabled(selected.isEmpty)
            .opacity(selected.isEmpty ? 0.5 : 1)
    }
    private var timeTool: some View { Button("时间") { sheet = .destination }.fixedSize() }
    private var listTool: some View { Button("清单") { makeList() }.fixedSize() }
    private var templatesTool: some View { Button("模板") { sheet = .templates }.fixedSize() }
    private var microphone: some View {
        Button(action: dictate) { Image(systemName: speech.isListening ? "mic.fill" : "mic") }
            .accessibilityLabel("说一句添加")
    }
    private func makeList() {
        if draft.lines.isEmpty {
            focused = false
            turnPage(MemoItem(mode: .checklist))
        } else {
            draft.checklist = true
            submit()
        }
    }

    // Separate presentation identities across the three buckets. A moved row must
    // discard any pending strike, label, and action captured before the move.
    private struct PlanLine: Identifiable {
        let item: CheckInItem
        let action: MojiIndex.RowAction
        var id: String { "\(item.id)-\(action)" }
        init(_ item: CheckInItem, _ model: MojiIndex) {
            self.item = item
            action = model.leadingAction(item)
        }
    }

    @ViewBuilder private func todayGroup(_ m: MojiIndex) -> some View {
        let counts = [m.finished.isEmpty ? nil : "划掉 \(m.finished.count)", m.held.isEmpty ? nil : "搁着 \(m.held.count)"]
            .compactMap { $0 }.joined(separator: " · ")
        let heading = Text("今天").font(.headline)
        let solar = TodayDateText.solarText(today).replacingOccurrences(of: "星期", with: "周")
        let lunar = TodayDateText.lunarText(today)
        let date = Text(solar + (lunar.map { " · " + $0 } ?? ""))
            .font(.footnote).foregroundStyle(Color.planSecondary)
        let toggle = Button(counts) {
            collapse()
            folded.toggle()
        }.font(.footnote).foregroundStyle(Color.planSecondary).frame(minHeight: 44)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                heading.fixedSize()
                date.fixedSize()
                Spacer(minLength: 0)
                if !counts.isEmpty { toggle.fixedSize() }
            }
            VStack(alignment: .leading, spacing: 4) {
                heading
                ViewThatFits(in: .horizontal) {
                    date.fixedSize()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(solar)
                        if let lunar { Text(lunar).fixedSize() }
                    }.font(.footnote).foregroundStyle(Color.planSecondary)
                }
                if !counts.isEmpty { toggle }
            }
        }.frame(minHeight: 44)
        ForEach((all ? m.tasks : Array(m.shownTasks)).map { PlanLine($0, m) }) { line in
            planRow(line.item, m).id(line.id)
        }
        if m.extraTasks > 0 {
            Button(all ? "收起" : "还有 \(m.extraTasks) 件") {
                collapse()
                all.toggle()
            }.font(.subheadline).padding(.leading, 36).frame(minHeight: 44)
        }
        if folded { ForEach(m.foldedTasks.map { PlanLine($0, m) }) { line in planRow(line.item, m).id(line.id) } }
        if let session = store.activeSession {
            Button("结束「\(session.title)」的计时") { store.stopSession() }.font(.subheadline).frame(minHeight: 44)
        }
        if ai.isReady && (isEvening || ai.settings.dailyBrief) && (!m.tasks.isEmpty || !m.finished.isEmpty) {
            Button((isEvening ? "晚间收尾" : "今日提要") + (summaryOpen ? "  ⌃" : "  ⌄")) { summaryOpen.toggle() }
                .font(.subheadline).foregroundStyle(Color.planSecondary).frame(minHeight: 44)
            if summaryOpen { DashboardView(store: store, pomodoro: timer, summaryOnly: true) }
        }
        if let message = store.workflowNotice {
            HStack {
                Text(message).font(.caption)
                if store.workflowUndo != nil { Button("撤销") { store.undoWorkflow() } }
                Button("关闭") { store.workflowNotice = nil }
            }.font(.subheadline).padding(.vertical, 6)
        }
    }
    private func planRow(_ p: CheckInItem, _ index: MojiIndex) -> some View {
        let action = index.leadingAction(p)
        let label = action == .restore ? "放回" : action == .today ? "今天做" : "明天"
        let perform = {
            collapse()
            switch action {
            case .restore: store.toggleCheckIn(id: p.id)
            case .today:
                _ = store.resolveHeldPlan(p.id, as: .today)
                all = true
            case .tomorrow:
                _ = store.quickUpdatePlan(
                    p.id, change: .date(Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today))
            }
        }
        return VStack(alignment: .leading, spacing: 0) {
            if editing != p.id || selecting {
                WritingLine(
                    id: p.id, title: p.title, detail: "", label: index.taskLabel(p), task: true,
                    done: p.status == .completed,
                    muted: action != .tomorrow, depth: 0, selected: selecting ? selected.contains(p.id) : nil,
                    action: label, tap: { open(p.id) },
                    mark: {
                        if selecting {
                            open(p.id)
                        } else {
                            collapse()
                            store.toggleCheckIn(id: p.id)
                        }
                    },
                    perform: perform, delete: { remove(p) }, fresh: fresh == p.id)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    Button {
                        collapse()
                        store.toggleCheckIn(id: p.id)
                    } label: {
                        WritingMark(task: true, seed: Int(p.id.uuid.0)).frame(width: 24, height: 46)
                    }.accessibilityLabel(p.status == .completed ? "放回" : "划掉")
                    WritePlanInline(store: store, item: p, stamp: index.taskLabel(p))
                        .padding(.top, 10)
                }
                HStack(spacing: 16) {
                    if p.status == .planned {
                        Button("计时") {
                            collapse()
                            start(p)
                        }
                    }
                    Button(label, action: perform)
                    Menu("更多") {
                        Button("详细编辑") {
                            collapse()
                            sheet = .detail(p)
                        }
                        Button("拆成步骤") {
                            collapse()
                            if ai.isReady { sheet = .split(p) } else { showIntro = true }
                        }
                        Button("复制") {
                            collapse()
                            sheet = .copy(p)
                        }
                        Button("存为模板") { store.saveTemplate(from: p.id) }
                        Button("多选") {
                            collapse()
                            selected = [p.id]
                            selecting = true
                        }
                        if action == .tomorrow {
                            Button("归档") {
                                collapse()
                                store.batchPlans([p.id], archived: true)
                            }
                        }
                    }
                    Button("删除", role: .destructive) { remove(p) }.foregroundStyle(.red)
                    Spacer()
                    Button("收起") { collapse() }
                }.font(.subheadline).frame(minHeight: 44).padding(.leading, 30)
            }
        }
        .modifier(WriteAppearance(id: p.id, new: fresh == p.id, restored: restored == p.id, launch: launching))
    }
    private func long(_ m: MemoItem) -> Bool {
        m.mode == .checklist || m.content.contains("\n") || (!m.title.isEmpty && !m.content.isEmpty)
            || m.content.count > 80
    }
    private func memoRow(_ row: MojiIndex.NoteRow) -> some View {
        let m = row.memo
        let title = m.title.isEmpty ? String(m.content.prefix(120).split(separator: "\n").first ?? "") : m.title
        let pin = {
            collapse()
            store.toggleMemoPin(id: m.id)
        }
        let entry = {
            focused = false
            if long(m) {
                collapse()
                turnPage(m)
            } else {
                open(m.id)
            }
        }
        return VStack(alignment: .leading, spacing: 0) {
            if editing != m.id {
                WritingLine(
                    id: m.id, title: title, detail: long(m) ? row.detail : "", label: row.label, task: false,
                    done: false,
                    muted: false, depth: contrast == .increased ? 0 : row.depth, selected: nil,
                    action: m.isPinned ? "取消留着" : "留着",
                    tap: entry, mark: entry, perform: pin, delete: { erase(m) }, fresh: fresh == m.id)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    Button(action: collapse) {
                        WritingMark(task: false, seed: Int(m.id.uuid.0)).frame(width: 24, height: 46)
                    }.accessibilityLabel("收起")
                    WriteMemoInline(store: store, memo: m, stamp: row.label).padding(.top, 11)
                }
                HStack(spacing: 15) {
                    Button(m.isPinned ? "取消留着" : "留着", action: pin)
                    Button("整页") {
                        collapse()
                        turnPage(store.memos.first { $0.id == m.id })
                    }
                    Button("转计划") {
                        collapse()
                        sheet = .convert(m)
                    }
                    Button("删除", role: .destructive) { erase(m) }.foregroundStyle(.red)
                    Spacer()
                    Button("收起") { collapse() }
                }.font(.subheadline).padding(.leading, 30).frame(minHeight: 44)
            }
        }.modifier(WriteAppearance(id: m.id, new: fresh == m.id, restored: restored == m.id, launch: launching))
    }
    @ViewBuilder private func panel(_ value: WritingSheet) -> some View {
        switch value {
        case .destination:
            WritingDestination(
                day: info.day ?? today, hour: info.hour, minute: info.minute, exact: info.scheduleKind == .exactTime
            ) { d, exact in
                draft.date = d
                draft.clock = exact
                draft.forcePlan = d != nil
                draft.checklist = false
                sheet = nil
                focused = true
            }
        case .detail(let p): CheckInEditorView(store: store, item: p)
        case .copy(let p): PlanCopySheet(store: store, item: p)
        case .convert(let m): MemoConversionView(store: store, memo: m)
        case .batch:
            PlanBatchSheet(store: store, ids: selected) {
                selecting = false
                selected = []
            }
        case .load(let shared): PlanImportView(store: store, shared: shared)
        case .split(let p):
            PlanDraftSheet(
                store: store, title: "拆成步骤", subject: p.title, waitingText: "正在拆步骤", planNote: "拆自：\(p.title)",
                showsDates: false, source: p, archivesSourceByDefault: true, origin: AIWriteText.splitOrigin(p.title),
                summary: { n, a in AIWriteText.breakdown(count: n, title: p.title, archived: a) },
                offersDestinations: true,
                load: { try await AIAssistant.shared.breakDown(p) })
        case .templates:
            WritingTemplates(store: store, day: today) { ids in
                let batch = MojiWriting.Batch(
                    plans: store.snapshot.planTemplates.filter { ids.contains($0.id) }.map { $0.plan(on: today) })
                if store.writeBatch(batch) {
                    receipt(batch)
                    sheet = nil
                } else {
                    notice = "模板未能写入"
                }
            } load: {
                sheet = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { sheet = .load(nil) }
            }
        }
    }
}

private enum WritingSheet: Identifiable {
    case templates, destination
    case load(ShareInboxItem?)
    case detail(CheckInItem)
    case copy(CheckInItem)
    case batch
    case split(CheckInItem)
    case convert(MemoItem)
    var id: String {
        switch self {
        case .templates: return "templates"
        case .destination: return "day"
        case .load: return "import"
        case .detail: return "edit"
        case .copy: return "copy"
        case .batch: return "bulk"
        case .split: return "split"
        case .convert: return "convert"
        }
    }
}
private struct WritingTemplates: View {
    @ObservedObject var store: PlanStore
    let day: Date
    let apply: (Set<UUID>) -> Void
    let load: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var ids = Set<UUID>()
    var body: some View {
        NavigationStack {
            List {
                Button("导入文字、图片或文件", action: load)
                if store.snapshot.planTemplates.isEmpty { Text("展开计划，在「更多」里存为模板。").foregroundStyle(.secondary) }
                ForEach(store.snapshot.planTemplates) { t in
                    Button {
                        if !ids.insert(t.id).inserted { ids.remove(t.id) }
                    } label: {
                        HStack {
                            Text(t.title)
                            Spacer()
                            if ids.contains(t.id) { Image(systemName: "checkmark") }
                        }
                    }.swipeActions {
                        Button("删除", role: .destructive) {
                            store.deleteTemplate(t.id)
                            ids.remove(t.id)
                        }
                    }
                }
            }.navigationTitle("模板").toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("返回") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加 \(ids.count) 条") { apply(ids) }.disabled(ids.isEmpty)
                }
            }
        }
    }
}

private struct WritingDestination: View {
    @State var day: Date
    @State var hour: Int
    @State var minute: Int
    @State var exact: Bool
    let apply: (Date?, Bool) -> Void
    var body: some View {
        NavigationStack {
            Form {
                Button("改成随手记") { apply(nil, false) }
                DatePicker(
                    "放到", selection: $day, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                Toggle("指定时间", isOn: $exact)
                if exact {
                    DatePicker(
                        "时间",
                        selection: Binding(
                            get: {
                                Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
                            },
                            set: {
                                hour = Calendar.current.component(.hour, from: $0)
                                minute = Calendar.current.component(.minute, from: $0)
                            }), displayedComponents: .hourAndMinute)
                }
            }.navigationTitle("去处").toolbar {
                Button("确定") {
                    apply(
                        Calendar.current.date(
                            bySettingHour: exact ? hour : 0, minute: exact ? minute : 0, second: 0, of: day) ?? day,
                        exact)
                }
            }
        }.presentationDetents([.medium, .large])
    }
}

private struct WritePlanInline: View {
    @ObservedObject var store: PlanStore
    let item: CheckInItem
    let stamp: String
    @State private var title: String
    @State private var note: String
    init(store: PlanStore, item: CheckInItem, stamp: String) {
        self.stamp = stamp
        self.store = store
        self.item = item
        _title = State(initialValue: item.title)
        _note = State(initialValue: item.note)
    }
    private func flush() {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let p = store.checkInItems.first(where: { $0.id == item.id }),
            p.title != text || p.note != note
        else { return }
        store.quickUpdatePlan(item.id, change: .content(title: text, note: note))
    }
    var body: some View {
        VStack(alignment: .leading) {
            WritingColumns(stamp: Text(stamp)) {
                TextField("计划", text: $title, axis: .vertical).font(.title3)
            }
            TextField("备注", text: $note, axis: .vertical)
            if item.status == .planned {
                HStack {
                    DatePicker(
                        "时间",
                        selection: Binding(
                            get: { item.scheduledStart },
                            set: { d in
                                let c = Calendar.current
                                store.quickUpdatePlan(
                                    item.id,
                                    change: .schedule(
                                        .exactTime, hour: c.component(.hour, from: d),
                                        minute: c.component(.minute, from: d),
                                        estimatedMinutes: item.plannedDurationMinutes))
                            }), displayedComponents: .hourAndMinute
                    ).labelsHidden().accessibilityLabel("时间")
                    Button("全天") {
                        store.quickUpdatePlan(
                            item.id,
                            change: .schedule(
                                .allDay, hour: 0, minute: 0, estimatedMinutes: item.plannedDurationMinutes))
                    }
                    Picker(
                        "重复",
                        selection: Binding(
                            get: { item.effectiveRepeatRule },
                            set: { r in
                                store.quickUpdatePlan(item.id, change: .recurrence(r, weekdays: []))
                            })
                    ) {
                        ForEach(
                            PlanRepeatRule.allCases.filter {
                                $0 != .customWeekdays || item.effectiveRepeatRule == .customWeekdays
                            }
                        ) { r in Text(r.displayName).tag(r) }
                    }
                }
            }
        }.font(.subheadline)
            .task(id: [title, note]) {
                do {
                    try await Task.sleep(for: .milliseconds(440))
                    flush()
                } catch {}
            }
            .onDisappear(perform: flush)
    }
}

private struct WriteMemoInline: View {
    @ObservedObject var store: PlanStore
    let memo: MemoItem
    @State private var text: String
    let stamp: String
    init(store: PlanStore, memo: MemoItem, stamp: String) {
        self.stamp = stamp
        self.store = store
        self.memo = memo
        _text = State(initialValue: memo.title.isEmpty ? memo.content : memo.title)
    }
    var body: some View {
        WritingColumns(stamp: Text(stamp)) {
            TextField(
                "随手记",
                text: Binding(
                    get: { text },
                    set: { value in
                        text = value
                        var copy = memo
                        if memo.title.isEmpty { copy.content = value } else { copy.title = value }
                        store.editMemo(copy)
                    }), axis: .vertical
            ).font(.body)
        }
    }
}

private struct WritingArticle: View {
    @ObservedObject var store: PlanStore
    @State private var memo: MemoItem
    let close: () -> Void
    @State private var next = ""
    @State private var nextID = UUID()
    @State private var conversion: MemoItem?
    private var pending: MemoItem {
        var value = memo
        if value.mode == .checklist && !next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            value.checklistItems.append(MemoChecklistItem(id: nextID, text: next))
        }
        return value
    }
    init(store: PlanStore, original: MemoItem, close: @escaping () -> Void) {
        self.store = store
        _memo = State(initialValue: original)
        self.close = close
    }
    private func append() {
        guard !next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        memo = pending
        next = ""
        nextID = UUID()
        store.editMemo(memo)
    }
    private func leave() {
        append()
        close()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button("‹ 写", action: leave)
                Spacer()
                Button(memo.isPinned ? "取消留着" : "留着") {
                    memo.isPinned.toggle()
                    store.editMemo(memo)
                }
                Menu("更多") {
                    Button("转计划") {
                        append()
                        store.editMemo(memo)
                        if store.flushMemoEdits() && !store.pendingMemoDeletions.contains(memo.id) {
                            conversion = store.memos.first { $0.id == memo.id }
                        }
                    }
                    Button(memo.mode == .checklist ? "转长文" : "转清单") {
                        append()
                        MemoTextRules.switchMode(&memo)
                        store.editMemo(memo)
                    }
                    Button("删除", role: .destructive) {
                        memo.title = ""
                        memo.content = ""
                        memo.checklistItems = []
                        next = ""
                        store.editMemo(memo)
                        close()
                    }
                }
            }.frame(height: 44)
            TextField("标题", text: $memo.title, axis: .vertical).font(.title2.weight(.semibold))
            if memo.mode == .checklist {
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach($memo.checklistItems) { $line in
                            HStack {
                                Button {
                                    line.isCompleted.toggle()
                                } label: {
                                    Image(systemName: line.isCompleted ? "checkmark.square" : "square")
                                }
                                TextField("一项", text: $line.text, axis: .vertical)
                                Button("移除") { memo.checklistItems.removeAll { $0.id == line.id } }.font(.caption)
                            }.frame(minHeight: 44)
                        }
                        TextField("再添一项", text: $next).onSubmit(append).frame(minHeight: 44)
                        TextField("说明", text: $memo.content, axis: .vertical)
                    }
                }
            } else {
                TextEditor(text: $memo.content).scrollContentBackground(.hidden).font(.body).lineSpacing(6)
                    .padding(.horizontal, -5)  // UITextView's line fragment padding
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 24).background(Color.planBackground)
            .sheet(item: $conversion) { memo in MemoConversionView(store: store, memo: memo) }
            .onChange(of: pending) { _, value in store.editMemo(value) }
            .onDisappear { _ = store.finishMemoEditing(id: memo.id) }
    }
}

struct WritingMark: View {
    var task: Bool
    var seed: Int
    var body: some View {
        if task {
            Circle().stroke(lineWidth: 1.6).frame(width: 18, height: 18)
        } else {
            Image(["InkDrop", "InkDrop2", "InkDrop3"][Int(seed.magnitude % 3)]).renderingMode(.template).resizable()
                .scaledToFit().frame(width: 13, height: 13)
        }
    }
}
private struct WritingLine: View {
    let id: UUID
    let title: String
    let detail: String
    let label: String
    let task: Bool
    let done: Bool
    let muted: Bool
    let depth: Int
    let selected: Bool?
    let action: String
    let tap: () -> Void
    let mark: () -> Void
    let perform: () -> Void
    let delete: () -> Void
    let fresh: Bool
    private var revealed: Bool {
        get { swipes.opened == id }
        nonmutating set { swipes.opened = newValue ? id : nil }
    }
    @EnvironmentObject private var swipes: WritingSwipes
    @State private var drag: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var completing = false
    @AppStorage(PlanSettingsKeys.hapticsEnabled, store: SharedPersistence.sharedDefaults) private var haptic = true
    @MojiMotion private var motion
    private var strike: CGFloat {
        if done || completing { return 1 }
        return motion == .off || !task || revealed ? 0 : min(1, max(0, drag / 170))
    }
    private var offset: CGFloat { max(-156, min(0, (revealed ? -156 : 0) + drag)) }
    private func complete() {
        guard !completing else { return }
        if !task || done || selected != nil {
            mark()
            return
        }
        withAnimation(motion.ease(0.12)) { completing = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + (motion == .off ? 0 : 0.12)) {
            if haptic { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            mark()
            completing = false
        }
    }
    var body: some View {
        ZStack(alignment: .trailing) {
            if offset < 0 {
                HStack(spacing: 0) {
                    Button(action) {
                        revealed = false
                        perform()
                    }.frame(width: 90, height: 44)
                    Button("删除", role: .destructive) {
                        revealed = false
                        delete()
                    }.foregroundStyle(.red).frame(width: 66, height: 44)
                }.font(.subheadline)
            }
            HStack(alignment: .top, spacing: 12) {
                Button {
                    if !swipes.consumed { complete() }
                } label: {
                    Group {
                        if let selected {
                            Image(systemName: selected ? "checkmark.square.fill" : "square")
                        } else {
                            WritingMark(task: task, seed: Int(id.uuid.0))
                        }
                    }.frame(width: 24, height: 46).contentShape(Rectangle())
                }.accessibilityLabel(task ? (done ? "放回" : "划掉") : "编辑")
                WritingColumns(stamp: Text(label)) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font((task ? Font.title3 : Font.body).weight(detail.isEmpty ? .regular : .semibold))
                            .lineLimit(textSize.isAccessibilitySize ? nil : (task ? 3 : 2)).fixedSize(
                                horizontal: false, vertical: true
                            )
                            .overlay {
                                GeometryReader { geo in
                                    Image("InkStrikeLong").renderingMode(.template).resizable()
                                        .frame(width: geo.size.width + 8, height: 9)
                                        .mask(alignment: .leading) {
                                            Rectangle().scaleEffect(x: strike, anchor: .leading)
                                        }
                                        .offset(x: -4, y: geo.size.height / 2 - 4)
                                }.allowsHitTesting(false)
                            }
                        if !detail.isEmpty {
                            Text(detail).font(.subheadline).foregroundStyle(Color.planSecondary).lineLimit(1)
                        }
                    }
                }.padding(.vertical, 11)
            }.opacity(muted ? 0.76 : 1)
                .foregroundStyle(Color.planPrimary.opacity(1 - Double(depth) * 0.084))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.planBackground).contentShape(Rectangle())
                .onTapGesture { if !swipes.consumed { if revealed { revealed = false } else { tap() } } }
                .offset(x: offset)
        }.clipped()
            .background {
                WritingSwipeArea(hub: swipes, id: id) { state, x in
                    switch state {
                    case .began, .changed: drag = x
                    case .ended:
                        if !revealed && task && x > 102 {
                            complete()
                        } else if abs(x) > 30 {
                            withAnimation(motion.ease(0.18)) { revealed = x < 0 }
                        }
                        drag = 0
                    default: drag = 0
                    }
                }
            }
            .onDisappear { if revealed { swipes.opened = nil } }
            .accessibilityAction(named: Text(action)) {
                swipes.opened = nil
                perform()
            }
            .accessibilityAction(named: "删除") {
                swipes.opened = nil
                delete()
            }
    }
}

private struct WritingWash: ViewModifier, Animatable {
    var value: CGFloat
    var animatableData: CGFloat {
        get { value }
        set { value = newValue }
    }
    func body(content: Content) -> some View {
        content.compositingGroup().overlay {
            Image("InkWash").resizable().scaleEffect(1 + value * 2).opacity(value)
                .blendMode(.destinationOut).allowsHitTesting(false)
        }.compositingGroup().opacity(1 - value).blur(radius: value * 5)
    }
}
private struct WriteAppearance: ViewModifier {
    let id: UUID
    let new: Bool
    let restored: Bool
    let launch: Bool
    @MojiMotion private var motion
    @State private var arrived = false
    @State private var origin: CGFloat = 0
    @State private var wash: CGFloat = 0
    func body(content: Content) -> some View {
        let vanish = AnyTransition.modifier(active: WritingWash(value: 1), identity: WritingWash(value: 0))
        content.inkFrame(id.uuidString, in: "writing")
            .background(
                GeometryReader { geo in
                    Color.clear.onAppear {
                        let y = geo.frame(in: .named("writing")).minY
                        if launch && motion == .full {
                            let delay = min(0.16, max(0, Double(y) * 0.00021))
                            withAnimation(.easeOut(duration: 0.18).delay(delay)) { arrived = true }
                        } else {
                            arrived = true
                        }
                        if new && motion == .full {
                            if restored { wash = 1 } else { origin = min(0, 24 - y) }
                            DispatchQueue.main.async {
                                withAnimation(.easeOut(duration: restored ? 0.4 : 0.29)) {
                                    origin = 0
                                    wash = 0
                                }
                            }
                        }
                    }
                }
            ).opacity(arrived || !launch ? 1 : 0)
            .offset(y: origin).modifier(WritingWash(value: wash))
            .transition(
                motion == .full
                    ? .asymmetric(insertion: .opacity, removal: vanish) : motion == .off ? .identity : .opacity)
    }
}

/// Keep the pinned header below the status bar without cutting the page off at the tab bar.
struct MojiPageClip: Shape {
    let bottomInset: CGFloat
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + bottomInset))
    }
}

// One recognizer on the enclosing scroll view. Row markers never intercept touches.
// Decide before .began, while the list's native pan can still win on iOS 17 and 26.
@MainActor
private final class WritingSwipes: NSObject, ObservableObject, UIGestureRecognizerDelegate {
    private let rows = NSHashTable<WritingSwipeArea.Marker>.weakObjects()
    private weak var active: WritingSwipeArea.Marker?
    private weak var list: UIScrollView?
    private(set) var consumed = false
    @Published var opened: UUID?
    @objc private func scrollStarted(_ sender: UIPanGestureRecognizer) {
        if sender.state == .began {
            opened = nil
            list?.endEditing(true)
        }
    }
    private lazy var pan: UIPanGestureRecognizer = {
        let p = UIPanGestureRecognizer(target: self, action: #selector(move(_:)))
        p.maximumNumberOfTouches = 1
        p.cancelsTouchesInView = true
        p.delegate = self
        return p
    }()

    func register(_ row: WritingSwipeArea.Marker, in scroll: UIScrollView) {
        rows.add(row)
        guard list !== scroll else { return }
        list?.panGestureRecognizer.removeTarget(self, action: #selector(scrollStarted(_:)))
        list?.removeGestureRecognizer(pan)
        list = scroll
        scroll.addGestureRecognizer(pan)
        scroll.panGestureRecognizer.require(toFail: pan)
        scroll.panGestureRecognizer.addTarget(self, action: #selector(scrollStarted(_:)))
    }

    func remove(_ row: WritingSwipeArea.Marker) {
        rows.remove(row)
        if active === row { active = nil }
        if rows.allObjects.isEmpty {
            list?.panGestureRecognizer.removeTarget(self, action: #selector(scrollStarted(_:)))
            list?.removeGestureRecognizer(pan)
            list = nil
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === pan, pan.state == .possible else { return false }
        consumed = false
        active = rows.allObjects.first {
            $0.window != nil && $0.bounds.contains(touch.location(in: $0))
        }
        if let opened, active?.id != opened { self.opened = nil }
        return active != nil
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let v = pan.velocity(in: list)
        let d = pan.translation(in: list)
        return active != nil && MojiWriting.horizontal(x: v.x, y: v.y) && MojiWriting.horizontal(x: d.x, y: d.y)
    }

    @objc private func move(_ sender: UIPanGestureRecognizer) {
        consumed = true
        active?.change?(sender.state, sender.translation(in: list).x)
        if sender.state == .ended || sender.state == .cancelled || sender.state == .failed {
            active = nil
            DispatchQueue.main.async { [weak self] in self?.consumed = false }
        }
    }
}

private struct WritingSwipeArea: UIViewRepresentable {
    let hub: WritingSwipes
    let id: UUID
    let change: (UIGestureRecognizer.State, CGFloat) -> Void

    final class Marker: UIView {
        weak var hub: WritingSwipes?
        var id: UUID?
        var change: ((UIGestureRecognizer.State, CGFloat) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else {
                hub?.remove(self)
                return
            }
            var parent = superview
            while let view = parent {
                if let scroll = view as? UIScrollView {
                    hub?.register(self, in: scroll)
                    return
                }
                parent = view.superview
            }
        }
    }
    func makeUIView(context: Context) -> Marker {
        let view = Marker()
        view.isUserInteractionEnabled = false
        view.hub = hub
        return view
    }
    func updateUIView(_ view: Marker, context: Context) {
        view.id = id
        view.change = change
    }
    static func dismantleUIView(_ view: Marker, coordinator: ()) {
        view.hub?.remove(view)
        view.change = nil
    }
}
