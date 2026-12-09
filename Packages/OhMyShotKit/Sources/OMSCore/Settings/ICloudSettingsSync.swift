import CoreFoundation
import Foundation
import Observation
import OSLog

/// Synchronizes portable OhMyShot preferences, custom capture shortcuts, and global shortcut bindings through a
/// coordinated JSON file in the user's iCloud Drive folder (`~/Library/Mobile Documents/com~apple~CloudDocs/OhMyShot/`).
///
/// Using the iCloud Drive filesystem directly avoids requiring an Apple Developer Team ID or iCloud entitlement, so
/// locally signed and forked builds sync seamlessly across Macs signed in to the same Apple ID.
@MainActor
@Observable
public final class ICloudSettingsSync {
    public enum SyncState: Equatable, Sendable {
        case idle
        case syncing
        case synced(Date)
        case unavailable
        case failed(String)
    }

    /// How the initial sync baseline is established when iCloud Drive sync is enabled.
    public enum InitialSyncMode: String, CaseIterable, Equatable, Sendable {
        /// Pull settings from iCloud Drive and overwrite local portable settings as the baseline.
        case cloudFirst
        /// Push local portable settings to iCloud Drive, overwriting any cloud copy, as the baseline.
        case localFirst
    }

    /// Summary metadata of an existing iCloud Drive snapshot, shown before enabling sync.
    public struct RemoteSnapshotInfo: Equatable, Sendable {
        public let updatedAt: Date
        public let deviceName: String
        public let settingsCount: Int
        public let customShortcutsCount: Int

        public init(updatedAt: Date, deviceName: String, settingsCount: Int, customShortcutsCount: Int) {
            self.updatedAt = updatedAt
            self.deviceName = deviceName
            self.settingsCount = settingsCount
            self.customShortcutsCount = customShortcutsCount
        }
    }

    /// Result of inspecting iCloud Drive prior to enabling sync.
    public enum RemoteStatus: Equatable, Sendable {
        case available(RemoteSnapshotInfo)
        case evictedPlaceholder
        case none
        case unreadable(String)
    }

    public enum SyncedValue: Codable, Equatable, Sendable {
        case bool(Bool)
        case int(Int)
        case double(Double)
        case string(String)
        case stringArray([String])
        case data(Data)

        var plistValue: Any {
            switch self {
            case .bool(let v): v
            case .int(let v): v
            case .double(let v): v
            case .string(let v): v
            case .stringArray(let v): v
            case .data(let v): v
            }
        }

        static func from(_ object: Any) -> SyncedValue? {
            if CFGetTypeID(object as CFTypeRef) == CFBooleanGetTypeID(), let bool = object as? Bool {
                return .bool(bool)
            }
            if let number = object as? NSNumber {
                if CFNumberIsFloatType(number as CFNumber) {
                    return .double(number.doubleValue)
                }
                return .int(number.intValue)
            }
            if let string = object as? String {
                return .string(string)
            }
            if let array = object as? [String] {
                return .stringArray(array)
            }
            if let data = object as? Data {
                return .data(data)
            }
            return nil
        }
    }

    /// Global keyboard shortcut bindings (regular key combinations encoded as JSON data plus modifier double-taps).
    public struct SyncedShortcuts: Codable, Equatable, Sendable {
        public var keys: [String: Data]
        public var doubleTaps: [String: String]

        public init(keys: [String: Data] = [:], doubleTaps: [String: String] = [:]) {
            self.keys = keys
            self.doubleTaps = doubleTaps
        }
    }

    /// The portable payload compared across devices (excludes timestamps and device metadata).
    public struct Payload: Codable, Equatable, Sendable {
        public var settings: [String: SyncedValue]
        public var customShortcuts: [CustomCaptureShortcut]
        public var shortcuts: SyncedShortcuts?

        public init(
            settings: [String: SyncedValue] = [:],
            customShortcuts: [CustomCaptureShortcut] = [],
            shortcuts: SyncedShortcuts? = nil
        ) {
            self.settings = settings
            self.customShortcuts = customShortcuts
            self.shortcuts = shortcuts
        }
    }

    /// On-disk snapshot written to iCloud Drive.
    public struct Snapshot: Codable, Equatable, Sendable {
        public static let currentSchemaVersion = 1

        public var schemaVersion: Int
        public var updatedAt: Date
        public var deviceID: String
        public var deviceName: String
        public var payload: Payload

        public init(
            schemaVersion: Int = Snapshot.currentSchemaVersion,
            updatedAt: Date = Date(),
            deviceID: String,
            deviceName: String,
            payload: Payload
        ) {
            self.schemaVersion = schemaVersion
            self.updatedAt = updatedAt
            self.deviceID = deviceID
            self.deviceName = deviceName
            self.payload = payload
        }
    }

    private enum LocalKey {
        static let enabled = "icloudDriveSyncEnabled"
        static let deviceID = "icloudDriveSyncDeviceID"
        static let baseline = "icloudDriveSyncBaseline"
    }

    /// Persisted sync baseline so incremental change detection survives app restarts.
    private struct SyncBaseline: Codable, Equatable {
        var localPayload: Payload
        var remotePayload: Payload
        var remoteUpdatedAt: Date
        var remoteDeviceName: String
    }

    public static let defaultCloudDocsRoot: URL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Mobile Documents/com~apple~CloudDocs", directoryHint: .isDirectory)

    public static func defaultFolderURL(cloudDocsRoot: URL = defaultCloudDocsRoot) -> URL {
        cloudDocsRoot.appending(path: "OhMyShot", directoryHint: .isDirectory)
    }

    public private(set) var isEnabled: Bool
    public private(set) var isAvailable: Bool
    public private(set) var state: SyncState = .idle
    public private(set) var lastSyncedAt: Date?
    public private(set) var lastRemoteDeviceName: String?

    public let syncFolderURL: URL
    public let syncFileURL: URL

    @ObservationIgnored public var exportShortcuts: (() -> SyncedShortcuts)?
    @ObservationIgnored public var importShortcuts: ((SyncedShortcuts) -> Void)?
    @ObservationIgnored public var onAfterRemoteApply: (() -> Void)?

    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let customShortcuts: CustomCaptureShortcutStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let availabilityRootURL: URL
    @ObservationIgnored private let deviceID: String
    @ObservationIgnored private let deviceName: String
    @ObservationIgnored private let debounceInterval: Duration

    @ObservationIgnored private var lastLocalPayload: Payload?
    @ObservationIgnored private var lastRemotePayload: Payload?
    @ObservationIgnored private var lastRemoteUpdatedAt: Date?
    @ObservationIgnored private var lastLocalChangeAt: Date = .distantPast
    @ObservationIgnored private var isApplyingRemote = false
    @ObservationIgnored private var isSuppressingLocalObserver = false
    @ObservationIgnored private var started = false
    @ObservationIgnored private var defaultsObserver: NSObjectProtocol?
    @ObservationIgnored private var debouncePushTask: Task<Void, Never>?
    @ObservationIgnored private var debouncePullTask: Task<Void, Never>?
    @ObservationIgnored private var folderWatchSource: DispatchSourceFileSystemObject?
    @ObservationIgnored private var folderWatchFD: Int32 = -1

    public init(
        settings: SettingsStore,
        customShortcuts: CustomCaptureShortcutStore,
        defaults: UserDefaults = .standard,
        cloudDocsRoot: URL = defaultCloudDocsRoot,
        folderURL: URL? = nil,
        fileName: String = "settings.json",
        deviceName: String = Host.current().localizedName ?? "Mac",
        debounceInterval: Duration = .milliseconds(1200)
    ) {
        self.settings = settings
        self.customShortcuts = customShortcuts
        self.defaults = defaults
        self.availabilityRootURL = cloudDocsRoot
        let resolvedFolder = folderURL ?? Self.defaultFolderURL(cloudDocsRoot: cloudDocsRoot)
        self.syncFolderURL = resolvedFolder
        self.syncFileURL = resolvedFolder.appending(path: fileName, directoryHint: .notDirectory)
        self.deviceName = deviceName
        self.debounceInterval = debounceInterval

        if let existing = defaults.string(forKey: LocalKey.deviceID), !existing.isEmpty {
            self.deviceID = existing
        } else {
            let fresh = UUID().uuidString
            defaults.set(fresh, forKey: LocalKey.deviceID)
            self.deviceID = fresh
        }

        self.isAvailable = FileManager.default.fileExists(atPath: cloudDocsRoot.path(percentEncoded: false))
        self.isEnabled = defaults.bool(forKey: LocalKey.enabled)
        if self.isEnabled {
            loadPersistedBaseline()
        }
        if !self.isAvailable {
            self.state = .unavailable
        }
    }

    isolated deinit {
        stop()
    }

    /// Starts observing local changes and, when enabled, syncs with iCloud Drive and watches the folder.
    public func start() {
        guard !started else { return }
        started = true
        refreshAvailability()
        installDefaultsObserver()
        if isEnabled {
            if isAvailable {
                startWatchingFolder()
                syncNow()
            } else {
                state = .unavailable
            }
        }
    }

    /// Stops all observers, file watchers, and pending debounced sync tasks.
    public func stop() {
        started = false
        cancelPendingTasks()
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
            self.defaultsObserver = nil
        }
        stopWatchingFolder()
    }

    /// Flushes any pending debounced local changes immediately (for example before app termination).
    public func flushPendingLocalChanges() {
        guard isEnabled, !isApplyingRemote, refreshAvailability() else { return }
        debouncePushTask?.cancel()
        debouncePushTask = nil
        let current = captureLocalPayload()
        guard current != lastLocalPayload else { return }
        reconcile(updateStateOnNoChange: false, logContext: "flush")
    }

    /// Re-checks whether iCloud Drive is present on this Mac.
    @discardableResult
    public func refreshAvailability() -> Bool {
        let available = FileManager.default.fileExists(atPath: availabilityRootURL.path(percentEncoded: false))
        isAvailable = available
        if !available {
            state = .unavailable
        } else if state == .unavailable {
            state = lastSyncedAt.map(SyncState.synced) ?? .idle
        }
        return available
    }

    /// Inspects iCloud Drive without modifying local or remote settings so the UI can let the user choose an
    /// initial sync baseline (cloud-first or local-first) before enabling sync.
    public func inspectRemoteSnapshot() -> RemoteStatus {
        guard refreshAvailability() else { return .none }
        let fm = FileManager.default
        let fileExists = fm.fileExists(atPath: syncFileURL.path(percentEncoded: false))
        if !fileExists {
            if hasEvictedPlaceholder() {
                triggerDownloadIfEvicted()
                return .evictedPlaceholder
            }
            return .none
        }
        do {
            guard let snapshot = try readRemoteSnapshot() else { return .none }
            return .available(
                RemoteSnapshotInfo(
                    updatedAt: snapshot.updatedAt,
                    deviceName: snapshot.deviceName,
                    settingsCount: snapshot.payload.settings.count,
                    customShortcutsCount: snapshot.payload.customShortcuts.count
                )
            )
        } catch {
            return .unreadable(error.localizedDescription)
        }
    }

    /// Enables iCloud Drive sync using the user's chosen initial baseline (`cloudFirst` or `localFirst`).
    /// Syncing and background change observation only become active once the chosen initial baseline succeeds.
    @discardableResult
    public func enable(mode: InitialSyncMode) -> Bool {
        guard refreshAvailability() else {
            setPersistedEnabled(false)
            isEnabled = false
            state = .unavailable
            return false
        }

        cancelPendingTasks()
        state = .syncing

        do {
            switch mode {
            case .cloudFirst:
                triggerDownloadIfEvicted()
                guard let remote = try readRemoteSnapshot() else {
                    setPersistedEnabled(false)
                    isEnabled = false
                    clearBaseline()
                    state = .failed(String(localized: "No synced settings file found in iCloud Drive.", bundle: .module))
                    return false
                }
                applyRemoteSnapshot(remote)
            case .localFirst:
                let local = captureLocalPayload()
                try writeLocalSnapshot(payload: local)
            }

            lastLocalChangeAt = .distantPast
            isEnabled = true
            setPersistedEnabled(true)
            if started {
                startWatchingFolder()
            }
            return true
        } catch {
            Log.app.error("iCloud Drive initial sync failed: \(error.localizedDescription, privacy: .public)")
            setPersistedEnabled(false)
            isEnabled = false
            state = .failed(error.localizedDescription)
            return false
        }
    }

    /// Disables iCloud Drive sync and clears the local sync baseline without altering local or cloud settings.
    public func disable() {
        isEnabled = false
        setPersistedEnabled(false)
        cancelPendingTasks()
        stopWatchingFolder()
        clearBaseline()
        state = isAvailable ? .idle : .unavailable
    }

    /// Enables or disables iCloud Drive sync. When enabling, uses `mode` (defaulting to `.cloudFirst`) to establish
    /// the initial baseline before incremental syncing begins.
    @discardableResult
    public func setEnabled(_ enabled: Bool, mode: InitialSyncMode = .cloudFirst) -> Bool {
        if enabled {
            return enable(mode: mode)
        } else {
            disable()
            return false
        }
    }

    /// Call when a shortcut or external synced store changed outside `defaults`'s normal observation path.
    public func notifyLocalChange() {
        guard isEnabled, !isApplyingRemote, !isSuppressingLocalObserver else { return }
        scheduleDebouncedPushIfChanged()
    }

    /// Reconciles local settings with the iCloud Drive file relative to the established baseline (pulling remote
    /// changes, pushing local changes, or three-way merging concurrent edits).
    public func syncNow() {
        guard isEnabled else { return }
        guard refreshAvailability() else {
            state = .unavailable
            return
        }
        reconcile(updateStateOnNoChange: true, logContext: "sync")
    }

    /// Forces local settings to be uploaded to iCloud Drive, overwriting the remote file and resetting the baseline.
    public func pushToCloud() {
        guard refreshAvailability() else {
            state = .unavailable
            return
        }
        cancelPendingTasks()
        state = .syncing
        do {
            let local = captureLocalPayload()
            try writeLocalSnapshot(payload: local)
            lastLocalChangeAt = .distantPast
            if isEnabled, started {
                startWatchingFolder()
            }
        } catch {
            Log.app.error("iCloud Drive push failed: \(error.localizedDescription, privacy: .public)")
            state = .failed(error.localizedDescription)
        }
    }

    /// Forces remote iCloud Drive settings to be loaded and applied locally, resetting the baseline.
    public func pullFromCloud() {
        guard refreshAvailability() else {
            state = .unavailable
            return
        }
        cancelPendingTasks()
        state = .syncing
        triggerDownloadIfEvicted()
        do {
            guard let remote = try readRemoteSnapshot() else {
                state = .failed(String(localized: "No synced settings file found in iCloud Drive.", bundle: .module))
                return
            }
            applyRemoteSnapshot(remote)
            lastLocalChangeAt = .distantPast
        } catch {
            Log.app.error("iCloud Drive pull failed: \(error.localizedDescription, privacy: .public)")
            state = .failed(error.localizedDescription)
        }
    }

    /// Captures all syncable preferences, custom shortcuts, and (when wired) global shortcut bindings.
    public func captureLocalPayload() -> Payload {
        var values: [String: SyncedValue] = [:]
        for key in SettingsStore.syncableKeys {
            guard let object = defaults.object(forKey: key),
                  let encoded = SyncedValue.from(object) else { continue }
            values[key] = encoded
        }
        return Payload(
            settings: values,
            customShortcuts: customShortcuts.shortcuts,
            shortcuts: exportShortcuts?()
        )
    }

    // MARK: - Private Sync Mechanics

    private func reconcile(updateStateOnNoChange: Bool, logContext: String) {
        if updateStateOnNoChange {
            state = .syncing
        }
        triggerDownloadIfEvicted()

        do {
            let local = captureLocalPayload()
            guard let remote = try readRemoteSnapshot() else {
                state = .syncing
                try writeLocalSnapshot(payload: local)
                return
            }
            if remote.payload == local || (remote.payload == lastRemotePayload && local == lastLocalPayload) {
                recordBaseline(
                    localPayload: local,
                    remotePayload: remote.payload,
                    remoteUpdatedAt: remote.updatedAt,
                    remoteDeviceName: remote.deviceName
                )
                if updateStateOnNoChange {
                    markSynced(at: Date())
                }
                return
            }
            guard let baseLocal = lastLocalPayload, let baseRemote = lastRemotePayload else {
                state = .syncing
                applyRemoteSnapshot(remote)
                return
            }
            let localChanged = local != baseLocal
            let remoteChanged = remote.payload != baseRemote
            switch (localChanged, remoteChanged) {
            case (true, false):
                state = .syncing
                try writeLocalSnapshot(payload: local)
            case (false, true):
                state = .syncing
                applyRemoteSnapshot(remote)
            case (true, true):
                state = .syncing
                let preferRemote = remote.updatedAt >= lastLocalChangeAt
                let merged = mergePayloads(
                    baseLocal: baseLocal,
                    baseRemote: baseRemote,
                    local: local,
                    remote: remote.payload,
                    preferRemoteOnConflict: preferRemote
                )
                if merged == remote.payload {
                    applyRemoteSnapshot(remote)
                } else if merged == local {
                    try writeLocalSnapshot(payload: local)
                } else {
                    applyPayloadLocally(merged)
                    let refreshedLocal = captureLocalPayload()
                    var finalCloudSettings = refreshedLocal.settings
                    let syncableSet = Set(SettingsStore.syncableKeys)
                    for (key, value) in merged.settings where !syncableSet.contains(key) {
                        finalCloudSettings[key] = value
                    }
                    let finalPayload = Payload(
                        settings: finalCloudSettings,
                        customShortcuts: refreshedLocal.customShortcuts,
                        shortcuts: refreshedLocal.shortcuts ?? merged.shortcuts
                    )
                    try writeLocalSnapshot(payload: finalPayload, localBaseline: refreshedLocal)
                }
            case (false, false):
                if updateStateOnNoChange {
                    markSynced(at: Date())
                }
            }
        } catch {
            Log.app.error("iCloud Drive \(logContext, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            state = .failed(error.localizedDescription)
        }
    }

    private func mergePayloads(
        baseLocal: Payload,
        baseRemote: Payload,
        local: Payload,
        remote: Payload,
        preferRemoteOnConflict: Bool
    ) -> Payload {
        let syncableSet = Set(SettingsStore.syncableKeys)
        var mergedSettings: [String: SyncedValue] = [:]

        for key in SettingsStore.syncableKeys {
            let baseLocalVal = baseLocal.settings[key]
            let baseRemoteVal = baseRemote.settings[key]
            let localVal = local.settings[key]
            let remoteVal = remote.settings[key]

            let localChanged = localVal != baseLocalVal
            let remoteChanged = remoteVal != baseRemoteVal && remoteVal != baseLocalVal

            let chosen: SyncedValue? = switch (localChanged, remoteChanged) {
            case (true, false): localVal
            case (false, true): remoteVal
            case (true, true):
                if localVal == remoteVal {
                    localVal
                } else {
                    preferRemoteOnConflict ? remoteVal : localVal
                }
            case (false, false): localVal
            }

            if let chosen {
                mergedSettings[key] = chosen
            }
        }

        // Preserve any keys from newer versions of the app that this build does not know about.
        for (key, value) in remote.settings where !syncableSet.contains(key) {
            mergedSettings[key] = value
        }

        let localCustomChanged = local.customShortcuts != baseLocal.customShortcuts
        let remoteCustomChanged = remote.customShortcuts != baseRemote.customShortcuts && remote.customShortcuts != baseLocal.customShortcuts
        let mergedCustomShortcuts: [CustomCaptureShortcut] = switch (localCustomChanged, remoteCustomChanged) {
        case (true, false): local.customShortcuts
        case (false, true): remote.customShortcuts
        case (true, true): preferRemoteOnConflict ? remote.customShortcuts : local.customShortcuts
        case (false, false): local.customShortcuts
        }

        let mergedShortcuts = mergeShortcuts(
            baseLocal: baseLocal.shortcuts,
            baseRemote: baseRemote.shortcuts,
            local: local.shortcuts,
            remote: remote.shortcuts,
            preferRemoteOnConflict: preferRemoteOnConflict
        )

        return Payload(
            settings: mergedSettings,
            customShortcuts: mergedCustomShortcuts,
            shortcuts: mergedShortcuts
        )
    }

    private func mergeShortcuts(
        baseLocal: SyncedShortcuts?,
        baseRemote: SyncedShortcuts?,
        local: SyncedShortcuts?,
        remote: SyncedShortcuts?,
        preferRemoteOnConflict: Bool
    ) -> SyncedShortcuts? {
        let localChanged = local != baseLocal
        let remoteChanged = remote != baseRemote && remote != baseLocal
        switch (localChanged, remoteChanged) {
        case (true, false): return local
        case (false, true): return remote
        case (false, false): return local ?? remote
        case (true, true):
            guard let local, let remote else {
                return preferRemoteOnConflict ? remote : local
            }
            let mergedKeys = mergeDictionary(
                baseLocal: baseLocal?.keys ?? [:],
                baseRemote: baseRemote?.keys ?? [:],
                local: local.keys,
                remote: remote.keys,
                preferRemoteOnConflict: preferRemoteOnConflict
            )
            let mergedDoubleTaps = mergeDictionary(
                baseLocal: baseLocal?.doubleTaps ?? [:],
                baseRemote: baseRemote?.doubleTaps ?? [:],
                local: local.doubleTaps,
                remote: remote.doubleTaps,
                preferRemoteOnConflict: preferRemoteOnConflict
            )
            return SyncedShortcuts(keys: mergedKeys, doubleTaps: mergedDoubleTaps)
        }
    }

    private func mergeDictionary<Value: Equatable>(
        baseLocal: [String: Value],
        baseRemote: [String: Value],
        local: [String: Value],
        remote: [String: Value],
        preferRemoteOnConflict: Bool
    ) -> [String: Value] {
        let allKeys = Set(baseLocal.keys).union(baseRemote.keys).union(local.keys).union(remote.keys)
        var result: [String: Value] = [:]
        for key in allKeys {
            let baseLocalVal = baseLocal[key]
            let baseRemoteVal = baseRemote[key]
            let localVal = local[key]
            let remoteVal = remote[key]

            let localChanged = localVal != baseLocalVal
            let remoteChanged = remoteVal != baseRemoteVal && remoteVal != baseLocalVal

            let chosen: Value? = switch (localChanged, remoteChanged) {
            case (true, false): localVal
            case (false, true): remoteVal
            case (true, true):
                if localVal == remoteVal {
                    localVal
                } else {
                    preferRemoteOnConflict ? remoteVal : localVal
                }
            case (false, false): localVal
            }

            if let chosen {
                result[key] = chosen
            }
        }
        return result
    }

    private func writeLocalSnapshot(payload: Payload, localBaseline: Payload? = nil) throws {
        try FileManager.default.createDirectory(at: syncFolderURL, withIntermediateDirectories: true)
        let now = Date()
        let snapshot = Snapshot(
            updatedAt: now,
            deviceID: deviceID,
            deviceName: deviceName,
            payload: payload
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)

        var coordinatorError: NSError?
        var writeError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: syncFileURL, options: .forReplacing, error: &coordinatorError) { url in
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                writeError = error
            }
        }
        if let coordinatorError { throw coordinatorError }
        if let writeError { throw writeError }

        recordBaseline(
            localPayload: localBaseline ?? payload,
            remotePayload: payload,
            remoteUpdatedAt: now,
            remoteDeviceName: deviceName
        )
        markSynced(at: now)
        if isEnabled, started, folderWatchSource == nil {
            startWatchingFolder()
        }
    }

    private func readRemoteSnapshot() throws -> Snapshot? {
        let fm = FileManager.default
        let fileExists = fm.fileExists(atPath: syncFileURL.path(percentEncoded: false))
        let placeholderExists = hasEvictedPlaceholder()
        guard fileExists || placeholderExists else {
            return nil
        }
        if !fileExists && placeholderExists {
            try? fm.startDownloadingUbiquitousItem(at: syncFileURL)
        }
        var coordinatorError: NSError?
        var readError: Error?
        var rawData: Data?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: syncFileURL, options: [], error: &coordinatorError) { url in
            do {
                rawData = try Data(contentsOf: url)
            } catch {
                readError = error
            }
        }
        if let coordinatorError { throw coordinatorError }
        if let readError { throw readError }
        guard let rawData else { return nil }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Snapshot.self, from: rawData)
    }

    private func applyPayloadLocally(_ payload: Payload) {
        isApplyingRemote = true
        defer { isApplyingRemote = false }

        let syncableSet = Set(SettingsStore.syncableKeys)
        for key in syncableSet {
            if let value = payload.settings[key] {
                defaults.set(value.plistValue, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
        settings.reloadFromDefaults()
        customShortcuts.replaceAll(payload.customShortcuts)
        if let shortcuts = payload.shortcuts {
            importShortcuts?(shortcuts)
        }
        onAfterRemoteApply?()
    }

    private func applyRemoteSnapshot(_ snapshot: Snapshot) {
        applyPayloadLocally(snapshot.payload)
        recordBaseline(
            localPayload: captureLocalPayload(),
            remotePayload: snapshot.payload,
            remoteUpdatedAt: snapshot.updatedAt,
            remoteDeviceName: snapshot.deviceName
        )
        markSynced(at: Date())
    }

    private func recordBaseline(
        localPayload: Payload,
        remotePayload: Payload,
        remoteUpdatedAt: Date,
        remoteDeviceName: String
    ) {
        lastLocalPayload = localPayload
        lastRemotePayload = remotePayload
        lastRemoteUpdatedAt = remoteUpdatedAt
        lastRemoteDeviceName = remoteDeviceName

        let baseline = SyncBaseline(
            localPayload: localPayload,
            remotePayload: remotePayload,
            remoteUpdatedAt: remoteUpdatedAt,
            remoteDeviceName: remoteDeviceName
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let encoded = try? encoder.encode(baseline) {
            withSuppressedLocalObserver {
                defaults.set(encoded, forKey: LocalKey.baseline)
            }
        }
    }

    private func loadPersistedBaseline() {
        guard let data = defaults.data(forKey: LocalKey.baseline) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let baseline = try? decoder.decode(SyncBaseline.self, from: data) else { return }
        lastLocalPayload = baseline.localPayload
        lastRemotePayload = baseline.remotePayload
        lastRemoteUpdatedAt = baseline.remoteUpdatedAt
        lastRemoteDeviceName = baseline.remoteDeviceName
    }

    private func clearBaseline() {
        lastLocalPayload = nil
        lastRemotePayload = nil
        lastRemoteUpdatedAt = nil
        lastRemoteDeviceName = nil
        lastLocalChangeAt = .distantPast
        withSuppressedLocalObserver {
            defaults.removeObject(forKey: LocalKey.baseline)
        }
    }

    private func setPersistedEnabled(_ enabled: Bool) {
        withSuppressedLocalObserver {
            defaults.set(enabled, forKey: LocalKey.enabled)
        }
    }

    private func withSuppressedLocalObserver(_ body: () -> Void) {
        let previous = isSuppressingLocalObserver
        isSuppressingLocalObserver = true
        defer { isSuppressingLocalObserver = previous }
        body()
    }

    private func cancelPendingTasks() {
        debouncePushTask?.cancel()
        debouncePushTask = nil
        debouncePullTask?.cancel()
        debouncePullTask = nil
    }

    private func markSynced(at date: Date) {
        lastSyncedAt = date
        state = .synced(date)
    }

    private func hasEvictedPlaceholder() -> Bool {
        let placeholderName = ".\(syncFileURL.lastPathComponent).icloud"
        let placeholderURL = syncFolderURL.appending(path: placeholderName, directoryHint: .notDirectory)
        return FileManager.default.fileExists(atPath: placeholderURL.path(percentEncoded: false))
    }

    private func triggerDownloadIfEvicted() {
        if hasEvictedPlaceholder() {
            try? FileManager.default.startDownloadingUbiquitousItem(at: syncFileURL)
        }
    }

    private func installDefaultsObserver() {
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: nil
        ) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleLocalDefaultsChange()
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.handleLocalDefaultsChange()
                }
            }
        }
    }

    private func handleLocalDefaultsChange() {
        guard isEnabled, !isApplyingRemote, !isSuppressingLocalObserver else { return }
        scheduleDebouncedPushIfChanged()
    }

    private func scheduleDebouncedPushIfChanged() {
        let current = captureLocalPayload()
        guard current != lastLocalPayload else { return }
        lastLocalChangeAt = Date()
        debouncePushTask?.cancel()
        debouncePushTask = Task { [weak self, debounceInterval] in
            do {
                try await Task.sleep(for: debounceInterval)
            } catch {
                return
            }
            guard let self, self.isEnabled, !self.isApplyingRemote else { return }
            self.pushIfLocalChanged()
        }
    }

    private func pushIfLocalChanged() {
        let current = captureLocalPayload()
        guard current != lastLocalPayload else { return }
        reconcile(updateStateOnNoChange: false, logContext: "auto-push")
    }

    private func startWatchingFolder() {
        stopWatchingFolder()
        do {
            try FileManager.default.createDirectory(at: syncFolderURL, withIntermediateDirectories: true)
        } catch {
            return
        }
        let fd = open(syncFolderURL.path(percentEncoded: false), O_EVTONLY)
        guard fd >= 0 else { return }
        folderWatchFD = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .extend, .attrib],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleDebouncedRemoteCheck()
            }
        }
        source.setCancelHandler { [fd] in
            close(fd)
        }
        folderWatchSource = source
        source.resume()
    }

    private func stopWatchingFolder() {
        if let source = folderWatchSource {
            folderWatchSource = nil
            folderWatchFD = -1
            source.cancel()
        } else if folderWatchFD >= 0 {
            close(folderWatchFD)
            folderWatchFD = -1
        }
    }

    private func scheduleDebouncedRemoteCheck() {
        guard isEnabled, !isApplyingRemote else { return }
        debouncePullTask?.cancel()
        debouncePullTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(600))
            } catch {
                return
            }
            guard let self, self.isEnabled, !self.isApplyingRemote else { return }
            self.handleRemoteFileChange()
        }
    }

    private func handleRemoteFileChange() {
        reconcile(updateStateOnNoChange: false, logContext: "remote check")
    }
}
