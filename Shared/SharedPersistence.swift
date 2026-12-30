import Darwin
import Foundation

enum SharedPersistenceError: LocalizedError {
    case invalidBackup
    case unsupportedBackup
    case unableToEncode

    var errorDescription: String? {
        switch self {
        case .invalidBackup:
            return "这个文件不是有效的 Moji 备份。"
        case .unsupportedBackup:
            return "这个备份来自更高版本的 App，请先更新 App 后再导入。"
        case .unableToEncode:
            return "暂时无法生成备份文件，请稍后再试。"
        }
    }
}

private struct PlanBackupArchive: Codable {
    let formatVersion: Int
    let appIdentifier: String
    let appVersion: String
    let exportedAt: Date
    let snapshot: PlanSnapshot
    let preferences: PlanPreferencesArchive?
}

private struct PlanPreferencesArchive: Codable {
    let focusMinutes: Int
    let shortBreakMinutes: Int
    let longBreakMinutes: Int
    let longBreakInterval: Int
    let longBreakEnabled: Bool?
    let pomodoroPhase: String
    let pomodoroRunning: Bool
    let pomodoroRemaining: Int
    let pomodoroTarget: Double
    let pomodoroSegmentStart: Double
    let pomodoroAccumulated: Int
    let pomodoroCompleted: Int
    let pomodoroTitle: String
    let pomodoroCategory: String
    let linkedPlanID: String
    let pomodoroPhaseDuration: Int?
    let pomodoroPhaseDurationIsPlanOwned: Bool?
    let defaultCategory: String?
    let customCategories: String?
    let quickPlanPresets: String?
    let defaultScheduleKind: String?
    let defaultPlannedDurationEnabled: Bool?
    let defaultPlannedMinutes: Int?
    let allDayReminderHour: Int?
    let planNotificationsEnabled: Bool?
    let notificationSoundEnabled: Bool?
    let hapticsEnabled: Bool?
    let liveActivitiesEnabled: Bool?
    let autoStartBreaks: Bool?
    let autoStartFocus: Bool?
    let keepScreenAwake: Bool?
    let appearanceMode: String?
    let inkMotionLevel: String?
    let paperTextureEnabled: Bool?
    let backupRetentionDays: Int?
    /// Only the folder's name, as a hint. The bookmark itself is bound to the
    /// install that made it, so the restoring install cannot reuse it — but
    /// telling the user which folder to pick again turns a blind search into
    /// one recognisable name.
    let backupFolderName: String?

    init(defaults: UserDefaults) {
        focusMinutes = Self.value(for: PomodoroStorageKeys.focusMinutes, fallback: 25, defaults: defaults)
        shortBreakMinutes = Self.value(
            for: PomodoroStorageKeys.shortBreakMinutes,
            fallback: 5,
            defaults: defaults
        )
        longBreakMinutes = Self.value(
            for: PomodoroStorageKeys.longBreakMinutes,
            fallback: 15,
            defaults: defaults
        )
        longBreakInterval = Self.value(
            for: PomodoroStorageKeys.longBreakInterval,
            fallback: 4,
            defaults: defaults
        )
        longBreakEnabled = PlanSettingsKeys.bool(
            PomodoroStorageKeys.longBreakEnabled,
            fallback: true,
            defaults: defaults
        )
        pomodoroPhase = defaults.string(forKey: PomodoroStorageKeys.phase)
            ?? PomodoroStorageKeys.focusPhase
        pomodoroRunning = defaults.bool(forKey: PomodoroStorageKeys.running)
        pomodoroRemaining = Self.value(
            for: PomodoroStorageKeys.remaining,
            fallback: focusMinutes * 60,
            defaults: defaults
        )
        pomodoroTarget = defaults.double(forKey: PomodoroStorageKeys.target)
        pomodoroSegmentStart = defaults.double(forKey: PomodoroStorageKeys.segmentStart)
        pomodoroAccumulated = defaults.integer(forKey: PomodoroStorageKeys.accumulated)
        pomodoroCompleted = defaults.integer(forKey: PomodoroStorageKeys.completed)
        pomodoroTitle = defaults.string(forKey: PomodoroStorageKeys.title) ?? "番茄专注"
        pomodoroCategory = defaults.string(forKey: PomodoroStorageKeys.category) ?? "study"
        linkedPlanID = defaults.string(forKey: PomodoroStorageKeys.linkedPlanID) ?? ""
        pomodoroPhaseDuration = Self.value(
            for: PomodoroStorageKeys.phaseDuration,
            fallback: focusMinutes * 60,
            defaults: defaults
        )
        pomodoroPhaseDurationIsPlanOwned = PlanSettingsKeys.bool(
            PomodoroStorageKeys.phaseDurationIsPlanOwned,
            fallback: false,
            defaults: defaults
        )
        defaultCategory = defaults.string(forKey: PlanSettingsKeys.defaultCategory)
            ?? RecordCategory.study.rawValue
        customCategories = defaults.string(forKey: PlanSettingsKeys.customCategories) ?? "[]"
        quickPlanPresets = defaults.string(forKey: PlanSettingsKeys.quickPlanPresets)
            ?? QuickPlanPresetStore.defaultJSON
        defaultScheduleKind = defaults.string(forKey: PlanSettingsKeys.defaultScheduleKind)
            ?? ScheduleKind.allDay.rawValue
        defaultPlannedDurationEnabled = PlanSettingsKeys.bool(
            PlanSettingsKeys.defaultPlannedDurationEnabled,
            fallback: false,
            defaults: defaults
        )
        defaultPlannedMinutes = PlanSettingsKeys.integer(
            PlanSettingsKeys.defaultPlannedMinutes,
            fallback: 25,
            defaults: defaults
        )
        allDayReminderHour = PlanSettingsKeys.integer(
            PlanSettingsKeys.allDayReminderHour,
            fallback: 9,
            defaults: defaults
        )
        planNotificationsEnabled = PlanSettingsKeys.bool(
            PlanSettingsKeys.planNotificationsEnabled,
            fallback: true,
            defaults: defaults
        )
        notificationSoundEnabled = PlanSettingsKeys.bool(
            PlanSettingsKeys.notificationSoundEnabled,
            fallback: true,
            defaults: defaults
        )
        hapticsEnabled = PlanSettingsKeys.bool(
            PlanSettingsKeys.hapticsEnabled,
            fallback: true,
            defaults: defaults
        )
        liveActivitiesEnabled = PlanSettingsKeys.bool(
            PlanSettingsKeys.liveActivitiesEnabled,
            fallback: true,
            defaults: defaults
        )
        autoStartBreaks = PlanSettingsKeys.bool(
            PlanSettingsKeys.autoStartBreaks,
            fallback: false,
            defaults: defaults
        )
        autoStartFocus = PlanSettingsKeys.bool(
            PlanSettingsKeys.autoStartFocus,
            fallback: false,
            defaults: defaults
        )
        keepScreenAwake = PlanSettingsKeys.bool(
            PlanSettingsKeys.keepScreenAwake,
            fallback: false,
            defaults: defaults
        )
        appearanceMode = defaults.string(forKey: PlanSettingsKeys.appearanceMode)
            ?? AppAppearanceMode.system.rawValue
        inkMotionLevel = defaults.string(forKey: PlanSettingsKeys.inkMotionLevel)
            ?? InkMotionLevel.full.rawValue
        paperTextureEnabled = PlanSettingsKeys.bool(
            PlanSettingsKeys.paperTextureEnabled,
            fallback: true,
            defaults: defaults
        )
        backupRetentionDays = PlanSettingsKeys.integer(
            "minuteplan.backup.retentionDays",
            fallback: 180,
            defaults: defaults
        )
        backupFolderName = defaults.string(forKey: "minuteplan.backup.folderName")
    }

    func validate() throws {
        guard (1...180).contains(focusMinutes), (1...60).contains(shortBreakMinutes),
              (1...90).contains(longBreakMinutes), (1...12).contains(longBreakInterval),
              pomodoroRemaining >= 0, pomodoroAccumulated >= 0, pomodoroCompleted >= 0,
              ["focus", "shortBreak", "longBreak"].contains(pomodoroPhase) else {
            throw SharedPersistenceError.invalidBackup
        }
        if let customCategories {
            _ = try JSONDecoder().decode([String].self, from: Data(customCategories.utf8))
        }
        if let quickPlanPresets {
            _ = try JSONDecoder().decode([QuickPlanPreset].self, from: Data(quickPlanPresets.utf8))
        }
    }

    func restore(to defaults: UserDefaults) {
        defaults.set(focusMinutes, forKey: PomodoroStorageKeys.focusMinutes)
        defaults.set(shortBreakMinutes, forKey: PomodoroStorageKeys.shortBreakMinutes)
        defaults.set(longBreakMinutes, forKey: PomodoroStorageKeys.longBreakMinutes)
        defaults.set(longBreakInterval, forKey: PomodoroStorageKeys.longBreakInterval)
        Self.restore(longBreakEnabled, key: PomodoroStorageKeys.longBreakEnabled, to: defaults)
        defaults.set(pomodoroPhase, forKey: PomodoroStorageKeys.phase)
        defaults.set(pomodoroRunning, forKey: PomodoroStorageKeys.running)
        defaults.set(pomodoroRemaining, forKey: PomodoroStorageKeys.remaining)
        defaults.set(pomodoroTarget, forKey: PomodoroStorageKeys.target)
        defaults.set(pomodoroSegmentStart, forKey: PomodoroStorageKeys.segmentStart)
        defaults.set(pomodoroAccumulated, forKey: PomodoroStorageKeys.accumulated)
        defaults.set(pomodoroCompleted, forKey: PomodoroStorageKeys.completed)
        defaults.set(pomodoroTitle, forKey: PomodoroStorageKeys.title)
        defaults.set(pomodoroCategory, forKey: PomodoroStorageKeys.category)
        defaults.set(linkedPlanID, forKey: PomodoroStorageKeys.linkedPlanID)
        Self.restore(pomodoroPhaseDuration, key: PomodoroStorageKeys.phaseDuration, to: defaults)
        Self.restore(
            pomodoroPhaseDurationIsPlanOwned,
            key: PomodoroStorageKeys.phaseDurationIsPlanOwned,
            to: defaults
        )
        Self.restore(defaultCategory, key: PlanSettingsKeys.defaultCategory, to: defaults)
        Self.restore(customCategories, key: PlanSettingsKeys.customCategories, to: defaults)
        Self.restore(quickPlanPresets, key: PlanSettingsKeys.quickPlanPresets, to: defaults)
        Self.restore(defaultScheduleKind, key: PlanSettingsKeys.defaultScheduleKind, to: defaults)
        Self.restore(
            defaultPlannedDurationEnabled,
            key: PlanSettingsKeys.defaultPlannedDurationEnabled,
            to: defaults
        )
        Self.restore(defaultPlannedMinutes, key: PlanSettingsKeys.defaultPlannedMinutes, to: defaults)
        Self.restore(allDayReminderHour, key: PlanSettingsKeys.allDayReminderHour, to: defaults)
        Self.restore(
            planNotificationsEnabled,
            key: PlanSettingsKeys.planNotificationsEnabled,
            to: defaults
        )
        Self.restore(
            notificationSoundEnabled,
            key: PlanSettingsKeys.notificationSoundEnabled,
            to: defaults
        )
        Self.restore(hapticsEnabled, key: PlanSettingsKeys.hapticsEnabled, to: defaults)
        Self.restore(
            liveActivitiesEnabled,
            key: PlanSettingsKeys.liveActivitiesEnabled,
            to: defaults
        )
        Self.restore(autoStartBreaks, key: PlanSettingsKeys.autoStartBreaks, to: defaults)
        Self.restore(autoStartFocus, key: PlanSettingsKeys.autoStartFocus, to: defaults)
        Self.restore(keepScreenAwake, key: PlanSettingsKeys.keepScreenAwake, to: defaults)
        Self.restore(appearanceMode, key: PlanSettingsKeys.appearanceMode, to: defaults)
        Self.restore(inkMotionLevel, key: PlanSettingsKeys.inkMotionLevel, to: defaults)
        Self.restore(
            paperTextureEnabled,
            key: PlanSettingsKeys.paperTextureEnabled,
            to: defaults
        )
        // The backup folder bookmark is deliberately not restored: it is only
        // valid for the install that created it. The name is kept as a hint so
        // the restore screen can say which folder to pick.
        Self.restore(backupRetentionDays, key: "minuteplan.backup.retentionDays", to: defaults)
        Self.restore(backupFolderName, key: "minuteplan.backup.expectedFolderName", to: defaults)
    }

    private static func value(
        for key: String,
        fallback: Int,
        defaults: UserDefaults
    ) -> Int {
        defaults.object(forKey: key) == nil ? fallback : defaults.integer(forKey: key)
    }

    private static func restore<T>(_ value: T?, key: String, to defaults: UserDefaults) {
        guard let value else { return }
        defaults.set(value, forKey: key)
    }
}

enum SharedPersistence {
    // These identifiers intentionally retain their pre-Moji values. They are
    // persistent upgrade identities, not product-facing names: changing them
    // would disconnect existing installs from their App Group data.
    static let declaredAppGroupIdentifier = AppGroupResolver.declaredIdentifier
    /// The group this install was actually signed with. After SideStore or
    /// AltStore re-signs the app it carries the team ID suffix; see
    /// `AppGroupResolver`.
    static let appGroupIdentifier = AppGroupResolver.resolveForCurrentProcess()
    static let snapshotKey = "minuteplan.snapshot.v1"
    static let sharedDefaults = UserDefaults(suiteName: appGroupIdentifier) ?? .standard

    private static let backupFormatVersion = 1
    private static let preferenceMigrationKey = "minuteplan.preferences.migratedToAppGroup.v1"
    static let appGroupMigrationKey = "minuteplan.storage.appGroupMigration.v1"
    static let migratedStorageFileNames = [
        "snapshot.json",
        "snapshot.previous.json",
        "before-restore.mojibackup"
    ]
    private static var didCheckAppGroupMigration = false
    private static let lock = NSRecursiveLock()
    /// How deep the thread holding `lock` is in `withPersistenceLock`.
    /// Only touched while holding `lock`.
    private static var lockDepth = 0
    private static let fileManager = FileManager.default

    private static let sharedPreferenceKeys = [
        "minuteplan.settings.focusMinutes",
        "minuteplan.settings.shortBreakMinutes",
        "minuteplan.settings.longBreakMinutes",
        "minuteplan.settings.longBreakInterval",
        "minuteplan.settings.longBreakEnabled",
        "minuteplan.pomodoro.phase",
        "minuteplan.pomodoro.running",
        "minuteplan.pomodoro.remaining",
        "minuteplan.pomodoro.target",
        "minuteplan.pomodoro.segmentStart",
        "minuteplan.pomodoro.accumulated",
        "minuteplan.pomodoro.completed",
        "minuteplan.pomodoro.title",
        "minuteplan.pomodoro.category",
        "minuteplan.pomodoro.linkedPlanID",
        "minuteplan.pomodoro.liveActivityVisible",
        "minuteplan.pomodoro.phaseDuration",
        "minuteplan.pomodoro.phaseDurationIsPlanOwned",
        "minuteplan.settings.defaultCategory",
        "minuteplan.settings.customCategories",
        "minuteplan.settings.quickPlanPresets",
        "minuteplan.settings.defaultScheduleKind",
        "minuteplan.settings.defaultPlannedDurationEnabled",
        "minuteplan.settings.defaultPlannedMinutes",
        "minuteplan.settings.allDayReminderHour",
        "minuteplan.settings.planNotificationsEnabled",
        "minuteplan.settings.notificationSoundEnabled",
        "minuteplan.settings.hapticsEnabled",
        "minuteplan.settings.liveActivitiesEnabled",
        "minuteplan.settings.autoStartBreaks",
        "minuteplan.settings.autoStartFocus",
        "minuteplan.settings.keepScreenAwake",
        "minuteplan.settings.appearanceMode",
        "minuteplan.settings.inkMotionLevel",
        "minuteplan.settings.paperTextureEnabled"
    ]

    /// Run once at app launch, before any view reads `sharedDefaults`.
    /// Returns whether data was copied into the App Group, so the caller
    /// can refresh the widget.
    @discardableResult
    static func prepareStorage() -> Bool {
        withPersistenceLock { migrateDeclaredAppGroupUnlocked() }
    }

    static func load() -> PlanSnapshot {
        withCurrentSnapshot { $0 }
    }

    /// Keep the widget session check and the local timer claim in one critical section.
    static func withCurrentSnapshot<T>(_ read: (PlanSnapshot) -> T) -> T {
        withPersistenceLock {
            migrateDeclaredAppGroupUnlocked()
            migrateLegacyPreferencesUnlocked()
            return read(loadUnlocked())
        }
    }

    @discardableResult
    static func mutate(_ mutation: (inout PlanSnapshot) -> Void) -> PlanSnapshot {
        mutateReportingCommit(mutation).snapshot
    }

    /// Deferred writers must keep their recovery copy if neither destination committed.
    static func mutateReportingCommit(_ mutation: (inout PlanSnapshot) -> Void) -> (snapshot: PlanSnapshot, didSave: Bool) {
        withPersistenceLock {
            migrateDeclaredAppGroupUnlocked()
            migrateLegacyPreferencesUnlocked()

            var snapshot = loadUnlocked()
            // A downgraded build may decode the fields it knows, but must never
            // rewrite a newer snapshot and erase fields introduced later.
            guard snapshot.schemaVersion <= PlanSnapshot.currentSchemaVersion else {
                return (snapshot, false)
            }
            mutation(&snapshot)
            snapshot.normalize()
            return (snapshot, saveUnlocked(snapshot))
        }
    }

    static func replace(with snapshot: PlanSnapshot) {
        _ = withPersistenceLock {
            guard snapshot.schemaVersion <= PlanSnapshot.currentSchemaVersion else { return false }
            var normalized = snapshot
            normalized.normalize()
            saveUnlocked(normalized)
            return true
        }
    }

    static func exportBackup() throws -> Data {
        try withPersistenceLock {
            let archive = PlanBackupArchive(
                formatVersion: backupFormatVersion,
                appIdentifier: "com.raydon.moji",
                appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
                exportedAt: Date(),
                snapshot: portableSnapshot(loadUnlocked()),
                preferences: PlanPreferencesArchive(defaults: sharedDefaults)
            )
            let backupEncoder = encoder
            backupEncoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            do {
                return try backupEncoder.encode(archive)
            } catch {
                throw SharedPersistenceError.unableToEncode
            }
        }
    }

    /// Validation is side-effect free so callers can show an accurate preview.
    static func previewBackup(_ data: Data) throws -> PlanSnapshot {
        try decodeBackup(data).snapshot
    }

    private static func decodeBackup(_ data: Data) throws -> (snapshot: PlanSnapshot, preferences: PlanPreferencesArchive?) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SharedPersistenceError.invalidBackup
        }
        let imported: PlanSnapshot
        var preferences: PlanPreferencesArchive?
        let isArchive = ["snapshot", "formatVersion", "appIdentifier", "preferences"].contains { root[$0] != nil }
        do {
            if isArchive {
                let archive = try decoder.decode(PlanBackupArchive.self, from: data)
                guard archive.formatVersion == backupFormatVersion else {
                    throw SharedPersistenceError.unsupportedBackup
                }
                guard archive.appIdentifier == "com.raydon.moji" else {
                    throw SharedPersistenceError.invalidBackup
                }
                imported = archive.snapshot
                preferences = archive.preferences
                try preferences?.validate()
            } else {
                imported = try decoder.decode(PlanSnapshot.self, from: data)
            }
        } catch let error as SharedPersistenceError {
            throw error
        } catch {
            throw SharedPersistenceError.invalidBackup
        }
        guard (1...PlanSnapshot.currentSchemaVersion).contains(imported.schemaVersion) else {
            throw SharedPersistenceError.unsupportedBackup
        }
        func unique(_ ids: [UUID]) -> Bool { Set(ids).count == ids.count }
        guard unique(imported.records.map(\.id)), unique(imported.checkInItems.map(\.id)),
              unique(imported.countdowns.map(\.id)), unique(imported.memos.map(\.id)),
              unique(imported.planTemplates.map(\.id)), unique(imported.weeklyGoals.map(\.id)), unique(imported.weeklyReflections.map(\.id)),
              Set(imported.weeklyGoals.map { "\($0.weekStart):\($0.category?.rawValue ?? "all")" }).count == imported.weeklyGoals.count,
              Set(imported.weeklyReflections.map(\.weekStart)).count == imported.weeklyReflections.count,
              imported.planTemplates.allSatisfy({ !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (0...23).contains($0.hour) && (0...59).contains($0.minute) && $0.plannedMinutes > 0 }),
              imported.weeklyGoals.allSatisfy({ PlanWorkflow.validWeekKey($0.weekStart) && ($0.targetCount != nil || $0.targetMinutes != nil) && ($0.targetCount.map { $0 > 0 } ?? true) && ($0.targetMinutes.map { $0 > 0 } ?? true) }),
              imported.weeklyReflections.allSatisfy({ PlanWorkflow.validWeekKey($0.weekStart) }),
              imported.memos.allSatisfy({ unique($0.checklistItems.map(\.id)) }),
              imported.records.allSatisfy({ $0.hasPreciseTime ? $0.endDate > $0.startDate : $0.endDate >= $0.startDate }) else {
            throw SharedPersistenceError.invalidBackup
        }
        return (portableSnapshot(imported), preferences)
    }

    private static func portableSnapshot(_ snapshot: PlanSnapshot) -> PlanSnapshot {
        var result = snapshot
        for index in result.checkInItems.indices { result.checkInItems[index].calendarEventIdentifier = nil }
        for index in result.countdowns.indices { result.countdowns[index].calendarEventIdentifier = nil }
        return result
    }

    @discardableResult
    static func importBackup(_ data: Data) throws -> PlanSnapshot {
        // Decode and validate outside the lock; malformed archives never reach mutation.
        let decoded = try decodeBackup(data)
        return try withPersistenceLock {
            var imported = decoded.snapshot
            // Retain a recovery copy independently of the rolling persistence fallback.
            if let directory = storageDirectoryURL {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let previous = PlanBackupArchive(
                    formatVersion: backupFormatVersion, appIdentifier: "com.raydon.moji",
                    appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
                    exportedAt: Date(), snapshot: loadUnlocked(),
                    preferences: PlanPreferencesArchive(defaults: sharedDefaults)
                )
                try encoder.encode(previous).write(to: directory.appendingPathComponent("before-restore.mojibackup"), options: .atomic)
            }
            imported.normalize()
            decoded.preferences?.restore(to: sharedDefaults)
            saveUnlocked(imported)
            return imported
        }
    }

    private static func loadUnlocked() -> PlanSnapshot {
        // App Group defaults are cached per process. Synchronize while holding
        // the cross-process file lock so widget and app see the latest commit.
        sharedDefaults.synchronize()
        let defaultsData = sharedDefaults.data(forKey: snapshotKey)
        let primaryData = primarySnapshotURL.flatMap { try? Data(contentsOf: $0) }
        let backupData = fallbackSnapshotURL.flatMap { try? Data(contentsOf: $0) }
        let legacyData = UserDefaults.standard.data(forKey: snapshotKey)

        let candidates: [(Data?, Bool)] = [
            (defaultsData, true),
            (primaryData, false),
            (backupData, false),
            (legacyData, false)
        ]

        var decoded: [(snapshot: PlanSnapshot, isPrimaryDefaults: Bool)] = []
        var seen = Set<Data>()
        let snapshotDecoder = decoder
        for (candidate, isPrimaryDefaults) in candidates {
            guard let candidate, seen.insert(candidate).inserted else { continue }
            guard let snapshot = try? snapshotDecoder.decode(PlanSnapshot.self, from: candidate) else {
                if isPrimaryDefaults {
                    sharedDefaults.set(candidate, forKey: "\(snapshotKey).corrupt-backup")
                }
                continue
            }
            decoded.append((snapshot, isPrimaryDefaults))
        }

        guard let selected = decoded.max(by: {
            $0.snapshot.lastUpdated < $1.snapshot.lastUpdated
        }) else {
            return .empty
        }

        var snapshot = selected.snapshot
        guard snapshot.schemaVersion <= PlanSnapshot.currentSchemaVersion else {
            return snapshot
        }
        if snapshot.schemaVersion < PlanSnapshot.currentSchemaVersion
            || !selected.isPrimaryDefaults
        {
            snapshot.normalize()
            saveUnlocked(snapshot)
        }
        return snapshot
    }

    @discardableResult
    private static func saveUnlocked(_ snapshot: PlanSnapshot) -> Bool {
        var current = snapshot
        current.schemaVersion = PlanSnapshot.currentSchemaVersion
        guard let data = try? encoder.encode(current) else { return false }
        var wroteFile = false

        if let primaryURL = primarySnapshotURL {
            do {
                try fileManager.createDirectory(
                    at: primaryURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                if
                    fileManager.fileExists(atPath: primaryURL.path),
                    let existingData = try? Data(contentsOf: primaryURL),
                    (try? decoder.decode(PlanSnapshot.self, from: existingData)) != nil,
                    let backupURL = fallbackSnapshotURL
                {
                    try? fileManager.removeItem(at: backupURL)
                    try? fileManager.copyItem(at: primaryURL, to: backupURL)
                }
                try data.write(to: primaryURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                wroteFile = true
            } catch {
                // UserDefaults remains the authoritative copy if file protection is unavailable.
            }
        }

        // Written last: setting the value posts UserDefaults.didChangeNotification
        // on this thread, and whatever runs inside it (see `withPersistenceLock`)
        // should find the save already complete, not a new file about to be
        // overwritten by this one.
        sharedDefaults.set(data, forKey: snapshotKey)
        let synchronized = sharedDefaults.synchronize()
        return wroteFile || synchronized
    }

    private static func migrateLegacyPreferencesUnlocked() {
        guard !sharedDefaults.bool(forKey: preferenceMigrationKey) else { return }
        for key in sharedPreferenceKeys where sharedDefaults.object(forKey: key) == nil {
            if let value = UserDefaults.standard.object(forKey: key) {
                sharedDefaults.set(value, forKey: key)
            }
        }
        sharedDefaults.set(true, forKey: preferenceMigrationKey)
        sharedDefaults.synchronize()
    }

    /// Builds up to 1.6.1 shipped without any App Group entitlement, so after
    /// SideStore re-signed them the declared group did not exist and all data
    /// went to the app's own sandbox: a `group.com.raydon.minuteplan`
    /// preferences file plus `Application Support/MinutePlan`. Once this
    /// install can open its real group, that data is copied over exactly once
    /// and the old copy is left in place. The widget cannot read the app's
    /// sandbox, so only the app runs this.
    @discardableResult
    private static func migrateDeclaredAppGroupUnlocked() -> Bool {
        guard !didCheckAppGroupMigration else { return false }
        didCheckAppGroupMigration = true
        guard appGroupIdentifier != declaredAppGroupIdentifier,
              Bundle.main.bundleURL.pathExtension == "app",
              let targetDirectory = storageDirectoryURL,
              let legacyDefaults = UserDefaults(suiteName: declaredAppGroupIdentifier) else {
            return false
        }
        return migrateStorage(
            fromDefaults: legacyDefaults,
            directory: storageDirectory(forGroup: declaredAppGroupIdentifier),
            toDefaults: sharedDefaults,
            directory: targetDirectory
        )
    }

    /// Copies one storage location into another. Internal so tests can run
    /// it against throwaway locations; the app only calls it through
    /// `migrateDeclaredAppGroupUnlocked`.
    ///
    /// If the target already holds plans, records or other content it wins,
    /// and only settings it has never stored are filled in. Otherwise the
    /// legacy settings, snapshot and recovery files are copied as they are,
    /// so the first launch shows exactly what the previous build showed.
    @discardableResult
    static func migrateStorage(
        fromDefaults legacyDefaults: UserDefaults,
        directory legacyDirectory: URL?,
        toDefaults targetDefaults: UserDefaults,
        directory targetDirectory: URL
    ) -> Bool {
        guard targetDefaults.object(forKey: appGroupMigrationKey) == nil else { return false }

        // The representation also carries the argument, global and
        // registration domains; only Moji's own keys are copied. Most use the
        // old `minuteplan.` prefix, a few newer ones `moji.`.
        let legacyValues = legacyDefaults.dictionaryRepresentation().filter {
            ($0.key.hasPrefix("minuteplan.") || $0.key.hasPrefix("moji."))
                && $0.key != appGroupMigrationKey
        }
        let legacyFiles: [(name: String, url: URL)] = migratedStorageFileNames.compactMap { name in
            guard let url = legacyDirectory?.appendingPathComponent(name),
                  fileManager.fileExists(atPath: url.path) else { return nil }
            return (name, url)
        }
        // Only the files are checked. `saveUnlocked` writes one whenever the
        // group is open, and unlike the defaults they cannot pick up a value
        // from another domain, such as the pre-App-Group snapshot that
        // `UserDefaults.standard` may still hold.
        let targetInUse = ["snapshot.json", "snapshot.previous.json"].contains { name in
            guard let data = try? Data(contentsOf: targetDirectory.appendingPathComponent(name)),
                  let snapshot = try? decoder.decode(PlanSnapshot.self, from: data) else {
                return false
            }
            return snapshot.hasContent
        }

        var copied = false
        if targetInUse {
            for (key, value) in legacyValues
            where !isSnapshotKey(key) && targetDefaults.object(forKey: key) == nil {
                targetDefaults.set(value, forKey: key)
                copied = true
            }
        } else {
            for (key, value) in legacyValues {
                targetDefaults.set(value, forKey: key)
                copied = true
            }
            if !legacyFiles.isEmpty {
                try? fileManager.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
            }
            for file in legacyFiles {
                let destination = targetDirectory.appendingPathComponent(file.name)
                try? fileManager.removeItem(at: destination)
                if (try? fileManager.copyItem(at: file.url, to: destination)) != nil {
                    copied = true
                }
            }
        }
        targetDefaults.set(copied ? "copied" : "nothing-to-copy", forKey: appGroupMigrationKey)
        targetDefaults.synchronize()
        return copied
    }

    private static func isSnapshotKey(_ key: String) -> Bool {
        key == snapshotKey || key.hasPrefix(snapshotKey + ".")
    }

    /// `lock` only protects threads inside one process. Widget App Intents run
    /// in another process, so every read-modify-write also takes an advisory
    /// lock in the shared App Group container.
    ///
    /// A call made on a thread that is already inside runs as part of the outer
    /// one. That happens on the main thread: a save posts
    /// UserDefaults.didChangeNotification synchronously, SwiftUI's `@AppStorage`
    /// observer then runs view actions that were still pending, such as the
    /// scene-phase change that calls `PlanStore.reload()`, and those read the
    /// snapshot again. Waiting for the locks there would wait for this very
    /// thread, and the app would stop on its first frame (seen in 1.7.0 when a
    /// plan was saved during launch).
    private static func withPersistenceLock<T>(
        _ operation: () throws -> T
    ) rethrows -> T {
        lock.lock()
        lockDepth += 1
        defer {
            lockDepth -= 1
            lock.unlock()
        }
        guard lockDepth == 1 else { return try operation() }

        // A second descriptor in the same process would block on its own flock,
        // so only the outermost call takes the file lock.
        let descriptor = crossProcessLockDescriptor()
        if descriptor >= 0 {
            flock(descriptor, LOCK_EX)
        }
        defer {
            if descriptor >= 0 {
                flock(descriptor, LOCK_UN)
                Darwin.close(descriptor)
            }
        }
        return try operation()
    }

    private static func crossProcessLockDescriptor() -> Int32 {
        guard let directory = storageDirectoryURL else { return -1 }
        try? fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let lockURL = directory.appendingPathComponent("snapshot.lock")
        return lockURL.path.withCString {
            Darwin.open($0, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
        }
    }

    private static var storageDirectoryURL: URL? {
        storageDirectory(forGroup: appGroupIdentifier)
    }

    /// The group container when this install may open it, otherwise the
    /// app's own Application Support. Every build has resolved it this way.
    private static func storageDirectory(forGroup identifier: String) -> URL? {
        if let groupURL = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: identifier
        ) {
            return groupURL.appendingPathComponent("MinutePlan", isDirectory: true)
        }
        return try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        .appendingPathComponent("MinutePlan", isDirectory: true)
    }

    private static var primarySnapshotURL: URL? {
        storageDirectoryURL?.appendingPathComponent("snapshot.json")
    }

    private static var fallbackSnapshotURL: URL? {
        storageDirectoryURL?.appendingPathComponent("snapshot.previous.json")
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    /// A value as it reads back from storage: dates keep whole seconds only.
    /// An undo compares against what was saved, so it keeps values in this form.
    static func roundTrip<T: Codable>(_ value: T) -> T {
        guard let data = try? encoder.encode(value),
              let decoded = try? decoder.decode(T.self, from: data) else { return value }
        return decoded
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        let wholeSeconds = Date.ISO8601FormatStyle()
        let fractionalSeconds = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            guard let date = (try? fractionalSeconds.parse(value)) ?? (try? wholeSeconds.parse(value)) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO-8601 date")
            }
            return date
        }
        return decoder
    }
}

private extension PlanSnapshot {
    /// Whether this snapshot holds anything the user made.
    var hasContent: Bool {
        !records.isEmpty || !checkInItems.isEmpty || !countdowns.isEmpty || !memos.isEmpty
            || !planTemplates.isEmpty || !weeklyGoals.isEmpty || !weeklyReflections.isEmpty
            || activeSession != nil
    }
}
