import Foundation

/// Typing and the in-process undo timer use a monotonic clock. Only the
/// original memo and the absolute expiration are portable across launches.
struct MemoChanges {
    typealias Tick = ContinuousClock.Instant
    struct Pending {
        let memo: MemoItem
        let deadline: Tick
    }
    struct Deletion: Codable, Equatable {
        let memo: MemoItem
        let expiresAt: Date
    }
    struct PendingDeletion {
        let request: Deletion
        let deadline: Tick
    }

    private(set) var edits: [UUID: Pending] = [:]
    private(set) var deletions: [UUID: PendingDeletion] = [:]
    private(set) var cleared: Set<UUID> = []

    var deletionRequests: [Deletion] { deletions.values.map(\.request) }

    var nextDeadline: Tick? {
        (edits.values.map(\.deadline) + deletions.values.map(\.deadline)).min()
    }

    var drafts: [MemoItem] { edits.values.map(\.memo) }

    mutating func edit(_ input: MemoItem, at date: Date, tick: Tick) {
        guard deletions[input.id] == nil else { return }
        var memo = input
        let blank: (String) -> Bool = { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        memo.checklistItems.removeAll { blank($0.text) }
        // No deadline for an empty editor. A pause or background flush isn't an exit.
        guard !blank(memo.title) || !blank(memo.content) || !memo.checklistItems.isEmpty else {
            edits.removeValue(forKey: input.id)
            cleared.insert(input.id)
            return
        }
        cleared.remove(input.id)
        memo.updatedAt = date
        edits[memo.id] = Pending(memo: memo, deadline: tick.advanced(by: .milliseconds(500)))
    }

    mutating func forget(_ id: UUID) {
        edits.removeValue(forKey: id)
        deletions.removeValue(forKey: id)
        cleared.remove(id)
    }

    /// Call after flushing this memo. A second request cannot extend the deadline.
    mutating func requestDelete(_ stored: MemoItem, tick: Tick, now: Date = Date()) {
        guard edits[stored.id] == nil, deletions[stored.id] == nil else { return }
        cleared.remove(stored.id)
        let request = Deletion(memo: SharedPersistence.roundTrip(stored), expiresAt: now.addingTimeInterval(5))
        deletions[stored.id] = PendingDeletion(request: request, deadline: tick.advanced(by: .seconds(5)))
    }

    mutating func finishEditing(_ id: UUID, stored: MemoItem?, tick: Tick, now: Date = Date()) {
        guard cleared.remove(id) != nil, let stored, stored.id == id else { return }
        requestDelete(stored, tick: tick, now: now)
    }

    /// Rebuild a remaining interval, never five fresh seconds. Do not hide a
    /// different revision, even one changed within the same storage second.
    mutating func resumeDeletions(_ requests: [Deletion], matching memos: [MemoItem], now: Date, tick: Tick) {
        let previous = deletions
        deletions.removeAll()
        guard !requests.isEmpty else { return }
        let current = Dictionary(memos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for request in requests {
            let id = request.memo.id
            guard edits[id] == nil, let stored = current[id],
                  SharedPersistence.roundTrip(stored) == request.memo else { continue }
            let remaining = min(5, max(0, request.expiresAt.timeIntervalSince(now)))
            let deadline = tick.advanced(by: .seconds(remaining))
            deletions[id] = PendingDeletion(request: request, deadline: min(deadline, previous[id]?.deadline ?? deadline))
        }
    }

    mutating func undo(_ id: UUID, tick: Tick) -> Bool {
        guard let pending = deletions[id], tick < pending.deadline else { return false }
        deletions.removeValue(forKey: id)
        return true
    }

    struct Batch {
        var saves: [MemoItem]
        var deletes: [UUID: MemoItem]
        var isEmpty: Bool { saves.isEmpty && deletes.isEmpty }

        func apply(to state: inout PlanSnapshot) {
            for var memo in saves {
                if let index = state.memos.firstIndex(where: { $0.id == memo.id }) {
                    let stored = state.memos[index]
                    guard stored.updatedAt <= memo.updatedAt else { continue }
                    memo.createdAt = stored.createdAt
                    memo.isPinned = stored.isPinned
                    state.memos[index] = memo
                } else {
                    state.memos.append(memo)
                }
            }
            // If a widget, another editor or a restore changed the memo, keep it.
            state.memos.removeAll { item in
                guard let expected = deletes[item.id] else { return false }
                return SharedPersistence.roundTrip(item) == expected
            }
        }
    }

    func due(at tick: Tick, flushEdits: Bool = false) -> Batch {
        Batch(saves: edits.values.filter { flushEdits || $0.deadline <= tick }.map(\.memo),
              deletes: deletions.filter { $0.value.deadline <= tick }.mapValues { $0.request.memo })
    }

    mutating func committed(_ batch: Batch) {
        for memo in batch.saves where edits[memo.id]?.memo == memo { edits.removeValue(forKey: memo.id) }
        for (id, deleted) in batch.deletes where deletions[id]?.request.memo == deleted { deletions.removeValue(forKey: id) }
    }
}
