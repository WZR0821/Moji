import Darwin
import Foundation

/// Crash recovery for the half-second before the snapshot write. Editing copies
/// just the dirty notes into shared file-backed pages, with no fsync or file
/// rewrite per key. Publish the generation last, leaving the other slot intact
/// if the process is killed in the middle of a copy. Undo requests have a
/// separate atomic file, so old draft slots can never replay a cancelled delete.
final class MemoDraftJournal {
    private let slots: [Slot]
    private let deletionsURL: URL
    private var generation: UInt64 = 0
    private var loaded = false

    init(directory: URL) {
        slots = [0, 1].map { Slot(url: directory.appendingPathComponent("draft-\($0)")) }
        deletionsURL = directory.appendingPathComponent("pending-deletions.json")
    }

    private static func prepareDirectory(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var excluded = directory
        var properties = URLResourceValues()
        properties.isExcludedFromBackup = true
        try excluded.setResourceValues(properties)
    }

    /// Persist first. A failed request must never hide the original, and a
    /// failed cancellation must not be acknowledged as a successful undo.
    func updateDeletions(_ changes: inout MemoChanges, _ update: (inout MemoChanges) -> Void) throws {
        var next = changes
        update(&next)
        if next.deletions.mapValues(\.request) != changes.deletions.mapValues(\.request) {
            try saveDeletions(next.deletionRequests)
        }
        changes = next
    }

    func recoverDeletions(_ changes: inout MemoChanges, matching memos: [MemoItem],
                          now: Date = Date(), tick: MemoChanges.Tick = .now) throws {
        let data: Data
        do {
            data = try Data(contentsOf: deletionsURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return
        }
        let requests = try JSONDecoder().decode([MemoChanges.Deletion].self, from: data)
        changes.resumeDeletions(requests, matching: memos, now: now, tick: tick)
        if changes.deletions.count != requests.count { try saveDeletions(changes.deletionRequests) }
    }

    func saveDeletions(_ requests: [MemoChanges.Deletion]) throws {
        if requests.isEmpty {
            do {
                try FileManager.default.removeItem(at: deletionsURL)
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                return
            }
        } else {
            try Self.prepareDirectory(deletionsURL.deletingLastPathComponent())
            try JSONEncoder().encode(requests).write(to: deletionsURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// Clear before installing the backup. A kill immediately after replacement
    /// must not apply an old request to even a byte-identical restored memo.
    func invalidateForRestore(_ changes: inout MemoChanges) throws {
        try publish([])
        try saveDeletions([])
        changes = MemoChanges()
    }

    func recover() throws -> [MemoItem] {
        var result: [MemoItem] = []
        for slot in slots {
            guard let (version, data) = try slot.read(), version > generation, version < UInt64.max,
                  let memos = try? JSONDecoder().decode([MemoItem].self, from: data) else { continue }
            generation = version
            result = memos
        }
        loaded = true
        return result
    }

    func publish(_ drafts: [MemoItem]) throws {
        guard loaded else { throw CocoaError(.fileReadUnknown) }
        if drafts.isEmpty {
            guard generation != 0 else { return }
            // Discard the older copy first, once the snapshot commit has returned.
            try slots[Int((generation + 1) % 2)].clear()
            try slots[Int(generation % 2)].clear()
            generation = 0
            return
        }
        let next = generation + 1
        try slots[Int(next % 2)].write(try JSONEncoder().encode(drafts), version: next)
        generation = next
    }

    private final class Slot {
        let url: URL
        private var address: UnsafeMutableRawPointer?
        private var capacity = 0
        private static let header = 16

        init(url: URL) { self.url = url }

        deinit {
            if let address { munmap(address, capacity) }
        }

        func read() throws -> (UInt64, Data)? {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard data.count >= Self.header else { return nil }
            let version = data.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
            let size = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: UInt64.self) }
            guard version > 0, size > 0, size <= UInt64(data.count - Self.header) else { return nil }
            return (version, data.subdata(in: Self.header..<(Self.header + Int(size))))
        }

        func write(_ data: Data, version: UInt64) throws {
            let needed = Self.header + data.count
            if needed > capacity {
                try MemoDraftJournal.prepareDirectory(url.deletingLastPathComponent())
                let length = max(65_536, 2 * needed)
                // Reserve before mapping. An allocation failure leaves the previous slot recoverable.
                if let old = address {
                    munmap(old, capacity)
                    address = nil
                    capacity = 0
                }
                try Data(count: length).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                let fd = open(url.path, O_RDWR)
                guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
                defer { close(fd) }
                let mapping: UnsafeMutableRawPointer? = mmap(nil, length, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0)
                guard let mapping, mapping != MAP_FAILED else { throw CocoaError(.fileWriteUnknown) }
                address = mapping
                capacity = length
            }
            guard let address else { throw CocoaError(.fileWriteUnknown) }
            address.storeBytes(of: UInt64(0), as: UInt64.self)
            data.copyBytes(to: address.advanced(by: Self.header).assumingMemoryBound(to: UInt8.self), count: data.count)
            address.storeBytes(of: UInt64(data.count), toByteOffset: 8, as: UInt64.self)
            address.storeBytes(of: version, as: UInt64.self)
        }

        func clear() throws {
            if let address {
                memset(address, 0, capacity)
            } else if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
    }
}
