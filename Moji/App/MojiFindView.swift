import SwiftUI

struct MojiFindView: View {
    @ObservedObject var store: PlanStore
    let done: (MojiTarget?) -> Void
    @ObservedObject private var letters = AIWeeklyLetterState.shared
    @AppStorage(PlanSettingsKeys.carryOverUnfinishedPlans, store: SharedPersistence.sharedDefaults) private var carry =
        true
    @State private var query = ""
    @State private var filter = ""
    @FocusState private var focus: Bool
    @State private var results: [MojiIndex.Hit] = []
    private func find() {
        let index = MojiIndex(
            store.snapshot, now: Date(), carriesOver: carry, focusedID: store.countUp?.planID,
            hidden: store.pendingMemoDeletions)
        if filter == "归档" {
            results = store.checkInItems.filter { $0.isArchived == true }.sorted {
                $0.scheduledStart > $1.scheduledStart
            }.map {
                MojiIndex.Hit(id: $0.id.uuidString, kind: .plan, home: .write, date: $0.scheduledStart, title: $0.title)
            }
        } else if filter == "清单" {
            results = (index.pinned + index.notes).filter { $0.mode == .checklist }.map {
                MojiIndex.Hit(
                    id: $0.id.uuidString, kind: .memo, home: .write, date: $0.createdAt,
                    title: $0.title.isEmpty ? ($0.checklistItems.first?.text ?? "清单") : $0.title)
            }
        } else {
            results = index.search(query, letters: letters.newestFirst)
        }
    }
    private func dateText(_ date: Date) -> String {
        let c = Calendar.current
        let year = c.isDate(date, equalTo: Date(), toGranularity: .year) ? "" : "\(c.component(.year, from: date))年"
        return year + "\(c.component(.month, from: date))月\(c.component(.day, from: date))日"
    }
    private func visit(_ hit: MojiIndex.Hit) {
        let id = UUID(uuidString: hit.id)
        switch hit.kind {
        case .memo: if let id { done(.memo(id)) }
        case .plan: if let id { done(.plan(id)) }
        case .event: if let id { done(.day(id)) }
        case .template: if let id { done(.template(id)) }
        case .letter, .reflection, .goal: done(.week(hit.date))
        case .record, .session: done(.time(hit.date))
        }
    }
    private var empty: Bool { query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && filter.isEmpty }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if filter.isEmpty {
                    TextField("找", text: $query).focused($focus).submitLabel(.search).font(.title2)
                        .task {
                            // Focus once when this field enters the presentation, never on a query change.
                            await Task.yield()
                            if !Task.isCancelled { focus = true }
                        }
                    if !query.isEmpty { Button("清空") { query = "" } }
                } else {
                    Button("‹ " + filter) { filter = "" }.font(.title2)
                    Spacer()
                }
                Button("返回") { done(nil) }
            }.frame(minHeight: 56)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.offset) { _, hit in
                        HStack {
                            Button {
                                visit(hit)
                            } label: {
                                WritingColumns(stamp: Text(verbatim: dateText(hit.date))) {
                                    Text(hit.title.isEmpty ? "清单" : hit.title).font(.body)
                                        .multilineTextAlignment(.leading)
                                }.frame(minHeight: 54).contentShape(Rectangle())
                            }
                            if filter == "归档", let id = UUID(uuidString: hit.id) {
                                Button("放回") { store.batchPlans([id], archived: false) }.font(.subheadline)
                            }
                        }
                    }
                    if empty {
                        ForEach(["清单", "归档"], id: \.self) { name in
                            Button(name) {
                                focus = false
                                filter = name
                            }.font(.title2).frame(minHeight: 62)
                        }
                    } else if results.isEmpty {
                        Text(filter.isEmpty ? "没找到" : "还没有" + filter).padding(.top, 24).foregroundStyle(.secondary)
                    }
                }
            }.scrollDismissesKeyboard(.interactively)
        }.padding(.horizontal, 24).frame(maxWidth: 620).frame(maxWidth: .infinity)
            .foregroundStyle(Color.planPrimary).background(Color.planBackground.ignoresSafeArea()).buttonStyle(.plain)
            .onAppear { find() }
            .onChange(of: store.snapshot) { _, _ in find() }
            .onChange(of: store.pendingMemoDeletions) { _, _ in find() }
            .onChange(of: filter) { _, _ in find() }
            .task(id: query) {
                do {
                    try await Task.sleep(for: .milliseconds(120))
                    find()
                } catch {}
            }
    }
}

/// Keep a single instance of the editor when the timestamp moves below it.
struct WritingColumns<Content: View>: View {
    let stamp: Text
    let content: Content
    @ScaledMetric(relativeTo: .body) private var readableWidth: CGFloat = 136

    init(stamp: Text, @ViewBuilder content: () -> Content) {
        self.stamp = stamp
        self.content = content()
    }

    var body: some View {
        WritingColumnLayout(readableWidth: readableWidth) {
            content
            stamp.font(.footnote).foregroundStyle(Color.planSecondary)
        }
    }
}

private struct WritingColumnLayout: Layout {
    let readableWidth: CGFloat
    private func measure(_ width: CGFloat, _ views: Subviews) -> (body: CGSize, stamp: CGSize, stacked: Bool) {
        let stamp = views[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
        let free = width - stamp.width - (stamp.width > 0 ? 6 : 0)
        let stacked = stamp.width > 0 && free < readableWidth
        let body = views[0].sizeThatFits(ProposedViewSize(width: stacked ? width : max(0, free), height: nil))
        return (body, stamp, stacked)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? readableWidth + 96
        let sizes = measure(w, subviews)
        let h =
            sizes.stacked ? sizes.body.height + 4 + sizes.stamp.height : max(sizes.body.height, sizes.stamp.height + 2)
        return CGSize(width: w, height: h)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = measure(bounds.width, subviews)
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(sizes.body))
        let x = sizes.stacked ? bounds.minX : bounds.maxX - sizes.stamp.width
        let y = bounds.minY + (sizes.stacked ? sizes.body.height + 4 : 2)
        subviews[1].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(sizes.stamp))
    }
}
