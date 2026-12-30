import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

private struct DayPlanTransfer: Codable, Transferable {
    let id: UUID
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .mojiCalendarPlan)
    }
}

extension UTType {
    fileprivate static let mojiCalendarPlan = UTType(exportedAs: "com.raydon.minuteplan.calendar-plan")
}

/// The four button labels use these exact rectangles. A large SF number has
/// much more leading than ink, so its typographic line is never the tap target.
struct DayHeroFrames {
    let title: CGRect
    let list: CGRect
    let value: CGRect
    let date: CGRect
    let numberSize: CGFloat
    let landscape: CGFloat

    init(
        width: CGFloat, height: CGFloat, name: String, listLabel: String, count: String, dateLabel: String,
        captionSize: CGFloat
    ) {
        let target: CGFloat = 44
        let gap: CGFloat = 2
        let art = min(width * 380 / 1800, height * 0.20)
        landscape = art
        // At very short landscape heights, four stacked 44pt buttons plus
        // the painting do not fit. Give the two pairs separate columns.
        let columns = height - art - 19 < 3.5 * target + 3 * gap
        let column = columns ? width / 2 : width
        let left = column / 2
        let right = width - column / 2
        let limit = column * 0.88
        func label(_ text: String, font: UIFont, x: CGFloat, y: CGFloat) -> CGRect {
            let measured = (text as NSString).size(withAttributes: [.font: font]).width
            let w = min(limit, max(target, ceil(measured) + 12))
            return CGRect(x: x - w / 2, y: y - target / 2, width: w, height: target)
        }

        let dateCenter = max(1.5 * target + gap, height - art - 19)
        let first = columns ? (dateCenter - target - gap) : target / 2
        let caption = UIFont.systemFont(ofSize: captionSize)
        title = label(name, font: .systemFont(ofSize: 22, weight: .semibold), x: left, y: first)
        list = label(listLabel, font: caption, x: left, y: first + target + gap)
        date = label(dateLabel, font: caption, x: right, y: dateCenter)

        let top = columns ? 0 : list.maxY + gap
        let bottom = date.minY - gap
        let header = min(80, height * 0.24)
        let natural: CGFloat = count == "今天" ? 108 : count.count <= 2 ? 210 : count.count == 3 ? 150 : 112
        // Digits occupy about 0.71em; reserve the rounding and overshoot.
        // The two Chinese glyphs need a full em.
        let inkHeight: CGFloat = count == "今天" ? 1.05 : 0.8
        let size = min(natural, max(110, (dateCenter - 14 - header) * 1.04), (bottom - top) / inkHeight)
        func advance(_ size: CGFloat) -> CGFloat {
            let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
            return (count as NSString).size(withAttributes: [.font: font]).width
        }
        let fitted = size * min(1, limit / max(1, advance(size)))
        numberSize = fitted
        let w = max(target, min(limit, ceil(advance(fitted))))
        let h = max(target, min(bottom - top, ceil(fitted * inkHeight)))
        let preferred = columns ? bottom / 2 : (header + dateCenter - 14) / 2
        let y = min(bottom - h, max(top, preferred - h / 2))
        value = CGRect(x: right - w / 2, y: y, width: w, height: h)
    }
}

enum DayDrag {
    // The handle and grid move with the paper. Their local origins must not
    // enter the translation used to position that same paper.
    @MainActor static var hero: DragGesture { DragGesture(minimumDistance: 12, coordinateSpace: .global) }
    @MainActor static var handle: DragGesture { DragGesture(minimumDistance: 6, coordinateSpace: .global) }
    @MainActor static var calendar: DragGesture { DragGesture(minimumDistance: 18, coordinateSpace: .global) }

    static func fraction(full: Bool, vertical: CGFloat, travel: CGFloat) -> CGFloat {
        guard travel > 0 else { return 0 }
        return min(1, max(0, (full ? 1 : 0) - vertical / travel))
    }

    // Once dragging, a nil result means spring back, never a tap.
    static func dayStep(_ delta: CGSize) -> Int? {
        guard abs(delta.width) > max(40, abs(delta.height) * 1.5) else { return nil }
        return delta.width < 0 ? 1 : -1
    }

    static func monthStep(_ delta: CGSize, showingMonth: Bool) -> Int? {
        guard showingMonth, abs(delta.width) > abs(delta.height) else { return nil }
        return delta.width < 0 ? 1 : -1
    }

    static func expanded(_ vertical: CGFloat, travel: CGFloat) -> Bool? {
        guard travel > 0, abs(vertical) > travel / 3 else { return nil }
        return vertical < 0
    }
}

// During a return animation a different week can pass under the original
// touch. Preserve that one button's resting hit area until the paper settles.
struct DayReturnTarget {
    let rect: CGRect
    let date: Date?
    let id = UUID()

    static func cell(at point: CGPoint, grid: CGRect, rows: Int, first: Date, calendar: Calendar) -> Self? {
        guard rows > 0, grid.contains(point) else { return nil }
        let w = grid.width / 7, h = grid.height / CGFloat(rows)
        let column = min(6, Int((point.x - grid.minX) / w))
        let row = min(rows - 1, Int((point.y - grid.minY) / h))
        guard let date = calendar.date(byAdding: .day, value: 7 * row + column, to: first) else { return nil }
        return Self(
            rect: CGRect(x: grid.minX + CGFloat(column) * w, y: grid.minY + CGFloat(row) * h, width: w, height: h),
            date: date)
    }
}

// Short landscape keeps the agenda beside the date grid. Row height uses
// the safe viewport (the tab bar has already been subtracted by TabView).
struct DayLandscape {
    let hero: CGFloat
    let calendar: CGFloat
    let travel: CGFloat
    let height: CGFloat

    init?(width: CGFloat, height: CGFloat) {
        guard width > height, width >= 540, height < 500 else { return nil }
        self.height = height
        hero = width * 0.26
        calendar = max(236, width * 0.41)
        travel = max(1, (height - 29 - 24 - 2 * 44) / 2)
    }

    func rowHeight(rows: Int) -> CGFloat {
        min(44, max(22, (height - 29 - 40 - 24) / CGFloat(rows)))
    }
}

private final class DayPaperFrames {
    var handle = CGRect.zero
    var grid = CGRect.zero
}

struct MojiDaysView: View {
    @ObservedObject var store: PlanStore
    let today: Date
    let pulse: Int
    @Binding var selectedDay: Date?
    @Binding var targetPlan: UUID?
    @Binding var targetEvent: UUID?
    var goWrite: () -> Void

    @State private var index: MojiIndex?
    @State private var date: Date?
    @State private var eventID: UUID?
    @State private var agendaDay: Date?
    @State private var month: Date?
    @State private var full = false
    @MojiMotion private var motion
    @State private var pulling: CGFloat = 0
    @State private var frames = DayPaperFrames()
    @State private var pressed: DayReturnTarget?
    @State private var rebound: UUID?
    @State private var sliding: CGFloat = 0
    @State private var revealed = false
    @ScaledMetric(relativeTo: .subheadline) private var captionSize: CGFloat = 15
    #if DEBUG
        private static let tracePull = ProcessInfo.processInfo.environment["MOJI_QA_DAY_DRAG"] == "1"
    #endif
    private func release(_ y: CGFloat, travel: CGFloat) {
        let expanded = DayDrag.expanded(y, travel: travel)
        // Keep the original hit area in the hierarchy from the first vertical
        // move. A second touch can arrive before the release transaction draws.
        // Even when the final delta is zero, tearing down the hit area on
        // lift can cancel the tap that already began on that same surface.
        rebound = expanded == nil && motion != .off ? pressed?.id : nil
        if rebound == nil { pressed = nil }
        #if DEBUG
            if Self.tracePull { print("DayRelease y=\(y) rect=\(pressed?.rect ?? .zero) motion=\(motion)") }
        #endif
        withAnimation(motion.ease(0.26)) {
            if let expanded {
                full = expanded
                month = monthStart(selected)
            }
            pulling = 0
        }
    }
    @State private var empty = false
    @State private var editEvent = false
    @State private var all = false
    @State private var repeats = false
    @State private var repeatSelection: CheckInItem?
    @State private var newFromList = false
    @State private var plan: CheckInItem?
    @State private var adding = false
    @State private var dropDay: Date?
    @State private var notice: String?
    @Environment(\.horizontalSizeClass) private var size
    @AppStorage(PlanSettingsKeys.carryOverUnfinishedPlans, store: SharedPersistence.sharedDefaults)
    private var carry = true
    private var c: Calendar { .current }
    private var entries: [MojiDates.Entry] { index?.dates.entries ?? [] }
    private var event: MojiDates.Entry? { entries.first { $0.id == eventID } }
    private var selected: Date { date ?? today }
    private var difference: Int { event?.days ?? c.dateComponents([.day], from: today, to: selected).day ?? 0 }
    private var name: String { event?.event.title ?? (difference == 0 ? "今天的事" : difference > 0 ? "还有" : "已经过去") }
    private var count: String { difference == 0 ? "今天" : String(abs(difference)) }
    private var tint: Color { difference > 0 && event != nil ? .planVermilion : .planPrimary }
    private var repeatItems: [CheckInItem] {
        store.checkInItems.filter {
            $0.kind == .planned && $0.status == .planned && $0.isArchived != true && ($0.repeatRule ?? .never) != .never
        }
    }
    private func shift(_ d: Date, _ n: Int) -> Date { c.date(byAdding: .day, value: n, to: d) ?? d }
    private func short(_ d: Date) -> String { "\(c.component(.month,from: d))月\(c.component(.day,from: d))日" }
    private func weekday(_ d: Date) -> String { String(Array("日一二三四五六")[c.component(.weekday, from: d) - 1]) }
    private func monthStart(_ d: Date) -> Date { c.dateInterval(of: .month, for: d)?.start ?? d }
    private func refresh() {
        let model = MojiIndex(
            store.snapshot, now: today, carriesOver: carry,
            focusedID: store.countUp?.planID, hidden: store.pendingMemoDeletions)
        index = model
        if let key = eventID, let match = model.dates.entries.first(where: { $0.id == key }) {
            if let date, agendaDay == date { agendaDay = match.date }
            date = match.date
            month = monthStart(match.date)
        } else if date == nil || eventID != nil || empty && !model.dates.entries.isEmpty {
            let first = model.dates.entries.first
            eventID = first?.id
            date = first?.date ?? today
            month = monthStart(date ?? today)
            empty = first == nil
        }
    }
    private func receive() {
        if let d = selectedDay {
            choose(d, id: targetEvent, jump: true)
            targetEvent = nil
            selectedDay = nil
        }
        if let id = targetPlan {
            plan = store.checkInItems.first { $0.id == id }
            targetPlan = nil
        }
    }
    private func choose(_ d: Date, id: UUID? = nil, jump: Bool) {
        let day = c.startOfDay(for: d)
        empty = false
        date = day
        month = monthStart(day)
        eventID = id ?? entries.first { $0.date == day }?.id
        if jump { agendaDay = day }
    }
    private func browse(_ direction: Int) {
        let i =
            empty
            ? entries.count : entries.firstIndex(where: { $0.id == eventID }) ?? (direction > 0 ? -1 : entries.count)
        let dest = max(0, min(entries.count, i + direction))
        if dest == entries.count {
            empty = true
            eventID = nil
            return
        }
        let e = entries[dest]
        choose(e.date, id: e.id, jump: false)
    }
    var body: some View {
        GeometryReader { proxy in
            let split = size == .regular && proxy.size.width > proxy.size.height
            let h = proxy.size.height
            let large = min(h * 0.51, max(178, h - 297))
            let side = DayLandscape(width: proxy.size.width, height: h)
            let travel = side?.travel ?? max(0, large - 52)
            let part = DayDrag.fraction(full: full, vertical: pulling, travel: travel)
            let heroHeight = large - travel * part
            #if DEBUG
                let rest = Self.tracePull ? proxy.frame(in: .global).minY + (full ? large - travel : large) : 0
            #endif
            Group {
                if let side {
                    let inset = side.travel * (1 - part)
                    HStack(spacing: 0) {
                        hero(height: h, compact: 0, expanded: h).frame(width: side.hero)
                        HStack(spacing: 0) {
                            paper(h - inset, split: false, travel: travel, side: side)
                                .frame(width: side.calendar, height: h - inset, alignment: .top)
                                .padding(.top, inset)
                            Divider().padding(.vertical, 14)
                            agendaPane.padding(.horizontal, 14).padding(.top, 14)
                        }
                        .frame(height: h)
                        .background(Color.planCard, in: RoundedRectangle(cornerRadius: 24))
                    }
                } else if split {
                    HStack(spacing: 0) {
                        hero(height: h, compact: 0, expanded: h).frame(maxWidth: 620)
                        paper(h, split: true, travel: travel).frame(maxWidth: 620)
                    }
                } else {
                    VStack(spacing: 0) {
                        hero(height: heroHeight, compact: part, expanded: large)
                        paper(h - heroHeight, split: false, travel: travel)
                            .frame(height: h - heroHeight, alignment: .top)
                            #if DEBUG
                                .onGeometryChange(for: CGFloat.self) { [trace = Self.tracePull] sheet in
                                    trace ? sheet.frame(in: .global).minY : 0
                                } action: { top in
                                    guard Self.tracePull, pulling != 0 else { return }
                                    let dy = top - rest
                                    print(
                                        "DayDrag globalY=\(pulling) paperY=\(dy) localY=\(pulling - dy) travel=\(travel)"
                                    )
                                }
                            #endif
                    }.frame(maxWidth: 620)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    GeometryReader { area in
                        if let target = pressed, motion != .off {
                            let origin = area.frame(in: .global).origin
                            Color.clear
                                .frame(width: target.rect.width, height: target.rect.height)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    #if DEBUG
                                        if Self.tracePull { print("DayRetap \(target.rect)") }
                                    #endif
                                    pressed = nil
                                    rebound = nil
                                    if let date = target.date { choose(date, jump: true) }
                                    else { togglePaper() }
                                }
                                .highPriorityGesture(returnDrag(target, travel: travel))
                                .position(x: target.rect.midX - origin.x, y: target.rect.midY - origin.y)
                                .accessibilityHidden(true)
                                .transition(.identity)
                        }
                    }
                }
                .task(id: rebound) {
                    guard let id = rebound else { return }
                    // Keep the same hit area for the return interval, including
                    // a retrace all the way to the original position.
                    try? await Task.sleep(for: .milliseconds(motion == .full ? 260 : 150))
                    guard !Task.isCancelled, pressed?.id == id, pulling == 0 else { return }
                    pressed = nil
                    rebound = nil
                }
                .animation(pulling == 0 ? motion.ease(0.26) : nil, value: full)
        }
        .background(Color.planBackground.ignoresSafeArea())
        .foregroundStyle(Color.planPrimary).buttonStyle(.plain)
        .onAppear {
            refresh()
            receive()
            if MojiEntrance.first("days") && motion == .full {
                withAnimation(.easeOut(duration: 0.33)) { revealed = true }
            } else {
                revealed = true
            }
        }
        .onChange(of: store.snapshot) { _, _ in refresh() }
        .onChange(of: store.countUp) { _, _ in refresh() }
        .onChange(of: carry) { _, _ in refresh() }
        .onChange(of: today) { _, _ in
            date = nil
            agendaDay = nil
            refresh()
        }
        .onChange(of: selectedDay) { _, _ in receive() }
        .onChange(of: targetPlan) { _, _ in receive() }
        .onChange(of: pulse) { _, _ in
            full = false
            agendaDay = nil
            month = monthStart(selected)
        }
        .sheet(
            isPresented: $all,
            onDismiss: {
                if newFromList {
                    newFromList = false
                    editEvent = true
                }
            }
        ) { allDates }
        .sheet(isPresented: $editEvent) {
            CountdownEditorView(
                store: store, event: event?.event, initialDate: empty ? nil : selected,
                onCreated: { e in
                    eventID = e.id
                    empty = false
                    refresh()
                })
        }
        .sheet(
            isPresented: $repeats,
            onDismiss: {
                plan = repeatSelection
                repeatSelection = nil
            }
        ) {
            NavigationStack {
                List(repeatItems) { p in
                    Button(p.title) {
                        repeatSelection = p
                        repeats = false
                    }
                }.navigationTitle("重复的事").toolbar { Button("完成") { repeats = false } }
            }
        }
        .sheet(item: $plan) { CheckInEditorView(store: store, item: $0) }
        .sheet(isPresented: $adding) { CheckInEditorView(store: store, defaultDate: agendaDay ?? selected) }
        .alert("改期", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("好") {}
        } message: {
            Text(notice ?? "")
        }
    }

    private func heroButton<Label: View>(
        _ frame: CGRect, action: @escaping () -> Void, @ViewBuilder label: () -> Label
    ) -> some View {
        Button(action: action) {
            label().frame(width: frame.width, height: frame.height).contentShape(Rectangle())
        }
        .position(x: frame.midX, y: frame.midY)
    }

    private func hero(height: CGFloat, compact: CGFloat, expanded: CGFloat) -> some View {
        let small = compact > 0.83
        let current = c.component(.month, from: selected)
        let listLabel = "全部 \(entries.count) 个 ›"
        let todayWithoutEvent = event == nil && c.isDate(selected, inSameDayAs: today)
        let dateLabel =
            event == nil && !todayWithoutEvent
            ? "记成日子" : short(selected) + (difference < 0 ? "起" : " 周" + weekday(selected))
        let caption = min(captionSize, 21)
        return GeometryReader { box in
            let w = box.size.width
            let frames = DayHeroFrames(
                width: w, height: expanded, name: name, listLabel: listLabel, count: count,
                dateLabel: dateLabel, captionSize: caption)
            let landscape = frames.landscape
            // Leave the lettering near its original baseline. The extra
            // touch space goes above the name and below the list caption.
            let labelInset = min(6, max(0, expanded * 0.24 * 0.36 - 22)) * (1 - compact)
            ZStack {
                if empty {
                    Button("记一个日子") { editEvent = true }.font(.title2)
                } else if small {
                    HStack(spacing: 12) {
                        Button {
                            editEvent = true
                        } label: {
                            Text(name).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        Button {
                            full = false
                        } label: {
                            Text(count + (difference == 0 ? "" : " 天")).font(.title3).monospacedDigit()
                                .foregroundStyle(tint).fixedSize().frame(minWidth: 44, minHeight: 44).contentShape(
                                    Rectangle())
                        }.accessibilityLabel(
                            name + (difference == 0 ? "，今天" : difference > 0 ? "，还有 \(count) 天" : "，已经 \(count) 天"))
                    }.dynamicTypeSize(...DynamicTypeSize.xxLarge).padding(.horizontal, 22)
                } else {
                    ZStack(alignment: .bottom) {
                        ForEach(-1...1, id: \.self) { shift in
                            let m = (current + shift + 11) % 12 + 1
                            Image(String(format: "InkYear%02d", m)).renderingMode(.template).resizable()
                                .frame(width: w, height: landscape * 2).opacity(0.88)
                                .offset(x: CGFloat(shift) * w + sliding * 0.5)
                                .id(m).transition(.opacity)
                        }
                    }.frame(width: w, height: landscape, alignment: .bottom).clipped()
                        .frame(width: w, height: height, alignment: .bottom).opacity(1 - compact).allowsHitTesting(
                            false
                        )
                        .animation(motion.ease(0.36), value: current).accessibilityHidden(true)
                    // Keep the original pull-to-month motion independent of the resting hit areas.
                    ZStack {
                        heroButton(frames.value, action: { editEvent = true }) {
                            Color.clear.overlay {
                                Text(revealed ? count : "0")
                                    .font(
                                        .system(size: frames.numberSize * (1 - compact) + 20 * compact, weight: .medium)
                                    )
                                    .monospacedDigit().fixedSize().foregroundStyle(tint)
                                    .contentTransition(
                                        motion == .full
                                            ? .numericText(value: Double(revealed ? abs(difference) : 0)) : .identity
                                    )
                                    .animation(motion.ease(0.35), value: count)
                                    .allowsHitTesting(false)
                            }
                        }
                        .accessibilityLabel(
                            name + (difference == 0 ? "，今天" : difference > 0 ? "，还有 \(count) 天" : "，已经 \(count) 天")
                        )
                        .offset(x: compact * w * 0.18, y: compact * (26 - frames.value.midY))
                        heroButton(frames.title, action: { editEvent = true }) {
                            Text(name).font(.system(size: 22 - compact * 3, weight: .semibold))
                                .lineLimit(1).minimumScaleFactor(0.7).offset(y: labelInset)
                        }.offset(x: -w * 0.135 * compact, y: compact * (26 - frames.title.midY))
                        heroButton(frames.list, action: { all = true }) {
                            Text(listLabel).font(.system(size: caption)).foregroundStyle(.secondary).offset(
                                y: -labelInset)
                        }.opacity(1 - compact).offset(y: compact * (26 - frames.list.midY))
                        heroButton(
                            frames.date,
                            action: {
                                if todayWithoutEvent { goWrite() } else { editEvent = true }
                            }
                        ) {
                            Text(dateLabel).font(.system(size: caption)).foregroundStyle(.secondary)
                        }.opacity(1 - compact).offset(y: compact * (26 - frames.date.midY))
                    }
                    .allowsHitTesting(compact == 0)
                    .accessibilityHidden(compact != 0)
                }
            }.frame(width: w, height: height).clipped().contentShape(Rectangle())
                // Claim the touch as soon as dragging starts, independently of
                // the distance needed to change days. Taps stay native Buttons.
                .highPriorityGesture(
                    DayDrag.hero.onChanged { g in
                        if motion == .full && abs(g.translation.width) > 1.5 * abs(g.translation.height) {
                            sliding = g.translation.width
                        }
                    }.onEnded { g in
                        withAnimation(motion.ease(0.33)) {
                            sliding = 0
                            if let step = DayDrag.dayStep(g.translation) { browse(step) }
                        }
                    }
                )
                .accessibilityAction(named: "下一个日子") { browse(1) }
                .accessibilityAction(named: "上一个日子") { browse(-1) }
        }.frame(height: height)
    }

    private func returnDrag(_ target: DayReturnTarget, travel: CGFloat) -> some Gesture {
        (target.date == nil ? DayDrag.handle : DayDrag.calendar)
            .onChanged { value in
                rebound = nil
                let d = value.translation
                if target.date == nil || pulling != 0 || abs(d.height) > abs(d.width) { pulling = d.height }
            }
            .onEnded { value in
                let d = value.translation
                if target.date != nil, let step = DayDrag.monthStep(d, showingMonth: full) {
                    pressed = nil
                    release(0, travel: travel)
                    turn(step)
                } else {
                    release(d.height, travel: travel)
                }
            }
    }

    private func togglePaper() {
        full.toggle()
        month = monthStart(selected)
    }

    private func paper(_ h: CGFloat, split: Bool, travel: CGFloat, side: DayLandscape? = nil) -> some View {
        let show = full || split
        let top = month ?? monthStart(selected)
        let monday = PlanWorkflow.weekStart(today)
        let anchor = selected >= monday && selected < shift(monday, 14) ? today : selected
        let first = PlanWorkflow.weekStart(show ? top : anchor)
        let offset = c.dateComponents([.day], from: first, to: top).day ?? 0
        let length = c.range(of: .day, in: .month, for: top)?.count ?? 31
        let rows = show ? (offset + length + 6) / 7 : 2
        let rowHeight = side?.rowHeight(rows: rows) ?? max(36, min(44, (h - (show ? 214 : 164)) / CGFloat(rows)))
        let diameter = min(27, rowHeight - 8)
        return VStack(spacing: 0) {
            if !split {
                Button(action: togglePaper) {
                    Capsule().fill(.secondary.opacity(0.38)).frame(width: 36, height: 4)
                        .frame(maxWidth: .infinity, minHeight: 29).contentShape(Rectangle())
                }.accessibilityLabel(full ? "收回月历" : "展开整月")
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.handle = $0 }
                    .highPriorityGesture(
                        DayDrag.handle
                            .onChanged { g in
                                if pulling == 0 {
                                    rebound = nil
                                    pressed = DayReturnTarget(rect: frames.handle, date: nil)
                                }
                                pulling = g.translation.height
                            }
                            .onEnded { release($0.translation.height, travel: travel) })
            }
            if show {
                HStack(spacing: side == nil ? nil : 4) {
                    Text("\(String(c.component(.year,from:top)))年\(c.component(.month,from:top))月").font(.headline)
                        .lineLimit(1).minimumScaleFactor(0.65)
                    Spacer(minLength: side == nil ? nil : 0)
                    Button("今天") { choose(today, jump: true) }
                    Button("‹") { turn(-1) }.accessibilityLabel("上个月").frame(width: 36)
                    Button("›") { turn(1) }.accessibilityLabel("下个月").frame(width: 36)
                }.dynamicTypeSize(...DynamicTypeSize.xxLarge).frame(minHeight: 40)
            }
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array("一二三四五六日"), id: \.self) { ch in
                        Text(String(ch)).font(.caption).dynamicTypeSize(...DynamicTypeSize.xxLarge).foregroundStyle(
                            .secondary
                        ).frame(maxWidth: .infinity)
                    }
                }.frame(height: 24)
                ForEach(0..<rows, id: \.self) { r in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { i in
                            cell(shift(first, 7 * r + i), outside: show && monthStart(shift(first, 7 * r + i)) != top,
                                diameter: diameter)
                                .frame(height: rowHeight)
                        }
                    }
                }
            }.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rect in
                frames.grid = CGRect(x: rect.minX, y: rect.minY + 24, width: rect.width, height: max(0, rect.height - 24))
            }.contentShape(Rectangle()).highPriorityGesture(
                DayDrag.calendar.onChanged { g in
                    let d = g.translation
                    if !split && (pulling != 0 || abs(d.height) > abs(d.width)) {
                        if pulling == 0 {
                            rebound = nil
                            pressed = DayReturnTarget.cell(
                                at: g.startLocation, grid: frames.grid, rows: rows, first: first, calendar: c)
                        }
                        pulling = d.height
                    }
                }.onEnded { g in
                    let d = g.translation
                    if let step = DayDrag.monthStep(d, showingMonth: show) {
                        // A drag can start vertically and finish horizontally.
                        if pulling != 0 { pressed = nil; release(0, travel: travel) }
                        turn(step)
                    } else if !split {
                        release(d.height, travel: travel)
                    }
                })
            if side == nil {
                Divider().padding(.vertical, 9)
                agendaPane
            }
        }.padding(.horizontal, side == nil ? 22 : 10).frame(maxHeight: .infinity, alignment: .top)
            .background {
                if side == nil {
                    UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                        .fill(Color.planCard).ignoresSafeArea(.container, edges: .bottom)
                }
            }
    }

    private func turn(_ n: Int) { month = c.date(byAdding: .month, value: n, to: month ?? monthStart(selected)) }
    private var agendaPane: some View {
        agenda.id((agendaDay?.description ?? "upcoming") + String(pulse)).clipped()
    }

    private func cell(_ d: Date, outside: Bool, diameter: CGFloat) -> some View {
        let mark = d == selected && !empty && d >= today
        let e = entries.first { $0.date == d }
        let n = d < today ? 0 : (index?.agenda.pendingCounts[d] ?? 0)
        let color: Color = e != nil && d > today ? .planVermilion : outside || d < today ? .planSecondary : .planPrimary
        return Button {
            choose(d, jump: true)
        } label: {
            VStack(spacing: 3) {
                Text(String(c.component(.day, from: d))).font(.body).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .lineLimit(1).minimumScaleFactor(0.72).monospacedDigit().fontWeight(d == today ? .bold : .regular)
                    .frame(width: diameter + 2, height: diameter).overlay { if mark { Circle().stroke(color, lineWidth: 1.2) } }
                HStack(spacing: 2) {
                    ForEach(0..<min(3, n), id: \.self) { _ in Circle().stroke(lineWidth: 0.8).frame(width: 4, height: 4)
                    }
                }.frame(height: 5)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }.foregroundStyle(color).background(dropDay == d ? Color.planPrimary.opacity(0.14) : .clear, in: Circle())
            .accessibilityLabel("\(short(d)) 周\(weekday(d)) \(e?.event.title ?? "")，\(n) 件")
            .accessibilityAddTraits(mark ? .isSelected : [])
            .dropDestination(for: DayPlanTransfer.self) { values, _ in
                guard d >= today, let id = values.first?.id,
                    let p = store.checkInItems.first(where: {
                        $0.id == id && $0.status == .planned && $0.isArchived != true
                    }),
                    !store.isBeingFocused(p.id)
                else { return false }
                guard store.quickUpdatePlan(id, change: .date(d)) else {
                    notice = "未能改期"
                    return false
                }
                choose(d, jump: true)
                return true
            } isTargeted: { active in
                if active && d >= today { dropDay = d } else if dropDay == d { dropDay = nil }
            }
    }

    private var agenda: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 7) {
                if let d = agendaDay {
                    HStack {
                        Text("\(short(d)) 周\(weekday(d))").font(.headline)
                        Spacer()
                        Button("接下来 ›") { agendaDay = nil }.font(.subheadline)
                    }
                    if d == today {
                        Button("\(index?.tasks.count ?? 0) 件，在写那边 ›", action: goWrite).frame(minHeight: 44)
                    } else if d > today {
                        if let block = index?.future.first(where: { $0.date == d }) { rows(block) }
                        Button("给这天添一件") { adding = true }.frame(minHeight: 44)
                    } else {
                        Text("这一天已经过去").foregroundStyle(.secondary)
                    }
                } else {
                    Text("接下来").font(.subheadline).foregroundStyle(.secondary)
                }
                if let index {
                    ForEach(index.future.filter { $0.date != agendaDay }, id: \.date) { group in
                        HStack {
                            Text(group.date == shift(today, 1) ? "明天" : "\(short(group.date)) 周\(weekday(group.date))")
                            Text("\(group.count) 件").font(.caption).foregroundStyle(.secondary)
                        }.font(.headline).padding(.top, 10)
                        rows(group)
                    }
                }
                Button("重复的事 \(repeatItems.count) 件 ›") { repeats = true }.frame(minHeight: 48)
            }.padding(.bottom, 22)
        }
    }
    private func rows(_ day: PlanAgenda.Day) -> some View {
        ForEach(MojiIndex.ordered(day)) { p in
            Button {
                plan = p
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    Circle().stroke(lineWidth: 1).frame(width: 16, height: 16)
                    Text(p.title).multilineTextAlignment(.leading)
                    Spacer()
                    if p.effectiveScheduleKind == .exactTime {
                        Text(p.scheduledStart, format: .dateTime.hour().minute()).font(.caption).monospacedDigit()
                    }
                }.frame(minHeight: 40).contentShape(Rectangle())
            }.draggable(DayPlanTransfer(id: p.id))
        }
    }
    private var allDates: some View {
        NavigationStack {
            List {
                ForEach(entries.sorted { $0.event.effectiveSortOrder < $1.event.effectiveSortOrder }) { e in
                    Button {
                        choose(e.date, id: e.id, jump: true)
                        full = false
                        all = false
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(e.event.title).font(.headline).multilineTextAlignment(.leading)
                                let year = String(c.component(.year, from: e.date))
                                Text(
                                    year + "年" + short(e.date) + (e.days < 0 ? "起" : "")
                                        + (e.event.isPinned ? "　置顶" : "")
                                )
                                .font(.footnote).foregroundStyle(Color.planSecondary)
                            }
                            Spacer()
                            Text(verbatim: e.days == 0 ? "今天" : String(abs(e.days)) + " 天").monospacedDigit()
                                .font(.title3).fixedSize(horizontal: true, vertical: false)
                                .foregroundStyle(e.days > 0 ? Color.planVermilion : Color.planPrimary)
                        }
                    }.buttonStyle(.plain).listRowBackground(Color.clear)
                }.onMove { offsets, position in
                    var ids = entries.sorted { $0.event.effectiveSortOrder < $1.event.effectiveSortOrder }.map(\.id)
                    ids.move(fromOffsets: offsets, toOffset: position)
                    store.reorderCountdowns(orderedIDs: ids)
                }
                Button("记一个日子") {
                    newFromList = true
                    all = false
                    empty = true
                    eventID = nil
                }.listRowBackground(Color.clear)
            }.listStyle(.plain).scrollContentBackground(.hidden)
                .background { InkWashBackground() }
                .foregroundStyle(Color.planPrimary)
                .navigationTitle("所有日子").toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("回日子") { all = false } }
                    ToolbarItem(placement: .primaryAction) { EditButton() }
                }
        }
    }
}
