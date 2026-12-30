import Foundation

/// The preview and receipt use the same local parsing rules. No model or network access.
struct MojiWriting {
    static func horizontal(x: CGFloat, y: CGFloat) -> Bool {
        abs(x) > 1.5 * abs(y)
    }

    var text = ""
    var preference = false
    var forcePlan: Bool?
    var date: Date?
    var clock = false
    var combine = false
    var checklist = false
    var lines: [String] {
        text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    struct Batch {
        var plans: [CheckInItem] = []
        var notes: [MemoItem] = []
        var ids: Set<UUID> { Set(plans.map(\.id) + notes.map(\.id)) }
        var first: UUID? { plans.first?.id ?? notes.first?.id }
        var count: Int { plans.count + notes.count }
    }
    func suggestion(_ line: String, now: Date, category: RecordCategory, calendar: Calendar = .current)
        -> EntrySuggestion
    {
        let tokens = QuickEntryParser.tokens(
            in: line, now: now, calendar: calendar, categories: [], defaultCategory: category)
        var result =
            QuickEntryParser.suggestion(text: line, tokens: tokens, adopted: Set(tokens.map(\.id))) ?? EntrySuggestion()
        if let date {
            result.day = calendar.startOfDay(for: date)
            result.scheduleKind = clock ? .exactTime : .allDay
            result.hour = calendar.component(.hour, from: date)
            result.minute = calendar.component(.minute, from: date)
        }
        return result
    }
    func asTask(_ info: EntrySuggestion) -> Bool {
        !checklist
            && (forcePlan ?? (preference || info.day != nil || info.scheduleKind != nil || info.repeatRule != nil))
    }
    func batch(at now: Date, category: RecordCategory, calendar: Calendar = .current, minutes: Int = 25) -> Batch {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return Batch() }
        if checklist {
            return Batch(notes: [
                MemoItem(
                    title: lines[0], mode: .checklist,
                    checklistItems: lines.dropFirst().map { MemoChecklistItem(text: $0) }, createdAt: now,
                    updatedAt: now)
            ])
        }
        var result = Batch()
        for line in combine ? [clean] : lines {
            let info = suggestion(line, now: now, category: category, calendar: calendar)
            if asTask(info) {
                let item = CheckInItem(
                    title: line, category: category, scheduledStart: calendar.startOfDay(for: now),
                    plannedMinutes: minutes, createdAt: now, scheduleKind: .allDay, plannedDurationEnabled: false)
                result.plans.append(info.applied(to: item, calendar: calendar) ?? item)
            } else {
                result.notes.append(MemoItem(content: line, createdAt: now, updatedAt: now))
            }
        }
        return result
    }
}

struct MojiRemovedPlan {
    let item: CheckInItem
    let records: [TimeRecord]
}

enum MojiTarget: Equatable {
    case plan(UUID)
    case memo(UUID)
    case day(UUID)
    case time(Date)
    case week(Date)
    case template(UUID)
    case speak, inbox, search, memos
}
