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
        debouncePushTask?.cancel()
        debouncePushTask = nil
        debouncePullTask?.cancel()
        debouncePullTask = nil
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
            self.defaultsObserver = nil
        }
        stopWatchingFolder()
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

    /// Enables or disables iCloud Drive sync. Enabling pulls existing remote settings if present, or uploads local
    /// settings if iCloud Drive does not have a file yet.
    public func setEnabled(_ enabled: Bool) {
        if enabled {
            guard refreshAvailability() else {
                isEnabled = false
                defaults.set(false, forKey: LocalKey.enabled)
                state = .unavailable
                return
            }
            isEnabled = true
            defaults.set(true, forKey: LocalKey.enabled)
            if started {
                startWatchingFolder()
            }
            syncOnEnable()
        } else {
            isEnabled = false
            defaults.set(false, forKey: LocalKey.enabled)
            debouncePushTask?.cancel()
            debouncePushTask = nil
            debouncePullTask?.cancel()
            debouncePullTask = nil
            stopWatchingFolder()
            state = isAvailable ? .idle : .unavailable
        }
    }

    /// Call when a shortcut or external synced store changed outside `defaults`'s normal observation path.
    public func notifyLocalChange() {
        guard isEnabled, !isApplyingRemote else { return }
        scheduleDebouncedPushIfChanged()
    }

    /// Reconciles local settings with the iCloud Drive file (pulling remote changes, pushing local changes, or
    /// resolving concurrent edits with last-writer-wins).
    public func syncNow() {
        guard isEnabled else { return }
        guard refreshAvailability() else {
            state = .unavailable
            return
        }
        state = .syncing
        triggerDownloadIfEvicted()

        do {
            let local = captureLocalPayload()
            guard let remote = try readRemoteSnapshot() else {
                try writeLocalSnapshot(payload: local)
                return
            }
            if remote.payload == local || (remote.payload == lastRemotePayload && local == lastLocalPayload) {
                lastLocalPayload = local
                lastRemotePayload = remote.payload
                lastRemoteUpdatedAt = remote.updatedAt
                lastRemoteDeviceName = remote.deviceName
                markSynced(at: Date())
                return
            }
            if lastLocalPayload == nil || lastRemotePayload == nil {
                applyRemoteSnapshot(remote)
                return
            }
            let localChanged = local != lastLocalPayload
            let remoteChanged = remote.payload != lastRemotePayload
            switch (localChanged, remoteChanged) {
            case (true, false):
                try writeLocalSnapshot(payload: local)
            case (false, true):
                applyRemoteSnapshot(remote)
            case (true, true):
                if remote.updatedAt >= lastLocalChangeAt {
                    applyRemoteSnapshot(remote)
                } else {
                    try writeLocalSnapshot(payload: local)
                }
            case (false, false):
                markSynced(at: Date())
            }
        } catch {
            Log.app.error("iCloud Drive sync failed: \(error.localizedDescription, privacy: .public)")
            state = .failed(error.localizedDescription)
        }
    }

    /// Forces local settings to be uploaded to iCloud Drive, overwriting the remote file.
    public func pushToCloud() {
        guard refreshAvailability() else {
            state = .unavailable
            return
        }
        state = .syncing
        do {
            let local = captureLocalPayload()
            try writeLocalSnapshot(payload: local)
            if isEnabled, started {
                startWatchingFolder()
            }
        } catch {
            Log.app.error("iCloud Drive push failed: \(error.localizedDescription, privacy: .public)")
            state = .failed(error.localizedDescription)
        }
    }

    /// Forces remote iCloud Drive settings to be loaded and applied locally.
    public func pullFromCloud() {
        guard refreshAvailability() else {
            state = .unavailable
            return
        }
        state = .syncing
        triggerDownloadIfEvicted()
        do {
            guard let remote = try readRemoteSnapshot() else {
                state = .failed("No synced settings file found in iCloud Drive.")
                return
            }
            applyRemoteSnapshot(remote)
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

    private func syncOnEnable() {
        state = .syncing
        triggerDownloadIfEvicted()
        do {
            if let remote = try readRemoteSnapshot() {
                applyRemoteSnapshot(remote)
            } else {
                try writeLocalSnapshot(payload: captureLocalPayload())
            }
        } catch {
            Log.app.error("iCloud Drive initial sync failed: \(error.localizedDescription, privacy: .public)")
            state = .failed(error.localizedDescription)
        }
    }

    private func writeLocalSnapshot(payload: Payload) throws {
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

        lastLocalPayload = payload
        lastRemotePayload = payload
        lastRemoteUpdatedAt = now
        lastRemoteDeviceName = deviceName
        markSynced(at: now)
        if isEnabled, started, folderWatchSource == nil {
            startWatchingFolder()
        }
    }

    private func readRemoteSnapshot() throws -> Snapshot? {
        guard FileManager.default.fileExists(atPath: syncFileURL.path(percentEncoded: false)) else {
            return nil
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

    private func applyRemoteSnapshot(_ snapshot: Snapshot) {
        isApplyingRemote = true
        defer { isApplyingRemote = false }

        let syncableSet = Set(SettingsStore.syncableKeys)
        for key in syncableSet {
            if let value = snapshot.payload.settings[key] {
                defaults.set(value.plistValue, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
        settings.reloadFromDefaults()
        customShortcuts.replaceAll(snapshot.payload.customShortcuts)
        if let shortcuts = snapshot.payload.shortcuts {
            importShortcuts?(shortcuts)
        }
        onAfterRemoteApply?()

        lastLocalPayload = captureLocalPayload()
        lastRemotePayload = snapshot.payload
        lastRemoteUpdatedAt = snapshot.updatedAt
        lastRemoteDeviceName = snapshot.deviceName
        markSynced(at: Date())
    }

    private func markSynced(at date: Date) {
        lastSyncedAt = date
        state = .synced(date)
    }

    private func triggerDownloadIfEvicted() {
        let placeholderName = ".\(syncFileURL.lastPathComponent).icloud"
        let placeholderURL = syncFolderURL.appending(path: placeholderName, directoryHint: .notDirectory)
        if FileManager.default.fileExists(atPath: placeholderURL.path(percentEncoded: false)) {
            try? FileManager.default.startDownloadingUbiquitousItem(at: syncFileURL)
        }
    }

    private func installDefaultsObserver() {
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleLocalDefaultsChange()
            }
        }
    }

    private func handleLocalDefaultsChange() {
        guard isEnabled, !isApplyingRemote else { return }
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
        do {
            state = .syncing
            try writeLocalSnapshot(payload: current)
        } catch {
            Log.app.error("iCloud Drive auto-push failed: \(error.localizedDescription, privacy: .public)")
            state = .failed(error.localizedDescription)
        }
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
        triggerDownloadIfEvicted()
        do {
            guard let remote = try readRemoteSnapshot() else { return }
            let local = captureLocalPayload()
            if remote.payload == local || remote.payload == lastRemotePayload {
                lastLocalPayload = local
                lastRemotePayload = remote.payload
                lastRemoteUpdatedAt = remote.updatedAt
                lastRemoteDeviceName = remote.deviceName
                return
            }
            if remote.deviceID == deviceID && remote.updatedAt == lastRemoteUpdatedAt {
                return
            }
            if remote.updatedAt >= lastLocalChangeAt {
                applyRemoteSnapshot(remote)
            }
        } catch {
            Log.app.debug("iCloud Drive remote check skipped: \(error.localizedDescription, privacy: .public)")
        }
    }
}
