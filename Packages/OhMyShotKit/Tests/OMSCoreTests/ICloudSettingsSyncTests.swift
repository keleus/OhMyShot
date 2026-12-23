import Foundation
import Testing
@testable import OMSCore

@MainActor
struct ICloudSettingsSyncTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "ohmyshot.icloud-sync-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "ohmyshot-icloud-sync-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func enablingLocalFirstWritesFileAndSecondMacCloudFirstPullsPortableSettingsOnly() throws {
        let cloudRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: cloudRoot) }

        let (defaultsA, suiteA) = makeDefaults()
        let (defaultsB, suiteB) = makeDefaults()
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }

        let settingsA = SettingsStore(defaults: defaultsA)
        let customA = CustomCaptureShortcutStore(defaults: defaultsA)
        settingsA.playSounds = false
        settingsA.screenshotFormat = .jpeg
        settingsA.screenshotQuality = 0.75
        settingsA.selfTimerDelay = 10
        settingsA.allInOneToolbarPlacement = ToolbarPlacement(edge: .above, alignment: .trailing)
        settingsA.watermarkText = "Confidential"
        settingsA.exportDirectory = URL(filePath: "/tmp/mac-a-exports", directoryHint: .isDirectory)
        settingsA.recordingExportDirectory = URL(filePath: "/tmp/mac-a-recordings", directoryHint: .isDirectory)
        settingsA.recordingMicrophoneID = "mic-mac-a"
        settingsA.sendsUsageData = true

        let preset = CustomCaptureShortcut(name: "Quick Area", mode: .area)
        customA.save(preset)

        let exportedShortcuts = ICloudSettingsSync.SyncedShortcuts(
            keys: ["allInOne": Data("{\"carbonKeyCode\":23}".utf8)],
            doubleTaps: ["captureArea": "command"]
        )

        let syncA = ICloudSettingsSync(
            settings: settingsA,
            customShortcuts: customA,
            defaults: defaultsA,
            cloudDocsRoot: cloudRoot,
            deviceName: "Mac A",
            debounceInterval: .milliseconds(50)
        )
        syncA.exportShortcuts = { exportedShortcuts }
        #expect(syncA.inspectRemoteSnapshot() == .none)
        #expect(syncA.enable(mode: .localFirst))

        #expect(syncA.isEnabled)
        #expect(FileManager.default.fileExists(atPath: syncA.syncFileURL.path(percentEncoded: false)))

        // Mac B starts with its own machine-local settings and default portable settings.
        let settingsB = SettingsStore(defaults: defaultsB)
        let customB = CustomCaptureShortcutStore(defaults: defaultsB)
        settingsB.exportDirectory = URL(filePath: "/tmp/mac-b-exports", directoryHint: .isDirectory)
        settingsB.recordingExportDirectory = URL(filePath: "/tmp/mac-b-recordings", directoryHint: .isDirectory)
        settingsB.recordingMicrophoneID = "mic-mac-b"
        settingsB.sendsUsageData = false

        var importedShortcuts: ICloudSettingsSync.SyncedShortcuts?
        var afterApplyCalled = false

        let syncB = ICloudSettingsSync(
            settings: settingsB,
            customShortcuts: customB,
            defaults: defaultsB,
            cloudDocsRoot: cloudRoot,
            deviceName: "Mac B",
            debounceInterval: .milliseconds(50)
        )
        syncB.importShortcuts = { importedShortcuts = $0 }
        syncB.onAfterRemoteApply = { afterApplyCalled = true }

        if case .available(let info) = syncB.inspectRemoteSnapshot() {
            #expect(info.deviceName == "Mac A")
            #expect(info.customShortcutsCount == 1)
        } else {
            Issue.record("Expected available remote snapshot before Mac B enables sync")
        }

        #expect(syncB.enable(mode: .cloudFirst))
        #expect(syncB.isEnabled)

        // Portable settings, toolbar placement, custom shortcuts, and global shortcut bindings synced over.
        #expect(settingsB.playSounds == false)
        #expect(settingsB.screenshotFormat == .jpeg)
        #expect(settingsB.screenshotQuality == 0.75)
        #expect(settingsB.selfTimerDelay == 10)
        #expect(settingsB.allInOneToolbarPlacement == ToolbarPlacement(edge: .above, alignment: .trailing))
        #expect(settingsB.watermarkText == "Confidential")
        #expect(customB.shortcuts == [preset])
        #expect(importedShortcuts == exportedShortcuts)
        #expect(afterApplyCalled)

        // Machine-local settings on Mac B were preserved untouched.
        #expect(settingsB.exportDirectory.path == "/tmp/mac-b-exports")
        #expect(settingsB.recordingExportDirectory.path == "/tmp/mac-b-recordings")
        #expect(settingsB.recordingMicrophoneID == "mic-mac-b")
        #expect(settingsB.sendsUsageData == false)
    }

    @Test func enablingLocalFirstOverwritesExistingCloudSnapshotAndSyncsSubsequentChangesFromThatBaseline() throws {
        let cloudRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: cloudRoot) }

        let (defaultsA, suiteA) = makeDefaults()
        let (defaultsB, suiteB) = makeDefaults()
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }

        // Mac A uploads initial cloud settings.
        let settingsA = SettingsStore(defaults: defaultsA)
        let customA = CustomCaptureShortcutStore(defaults: defaultsA)
        settingsA.watermarkText = "Old Cloud"
        settingsA.selfTimerDelay = 10
        let syncA = ICloudSettingsSync(settings: settingsA, customShortcuts: customA, defaults: defaultsA, cloudDocsRoot: cloudRoot, deviceName: "Mac A")
        #expect(syncA.enable(mode: .localFirst))

        // Mac B has its own settings and explicitly chooses Local-first when enabling sync.
        let settingsB = SettingsStore(defaults: defaultsB)
        let customB = CustomCaptureShortcutStore(defaults: defaultsB)
        settingsB.watermarkText = "Local Wins"
        settingsB.selfTimerDelay = 3
        let syncB = ICloudSettingsSync(settings: settingsB, customShortcuts: customB, defaults: defaultsB, cloudDocsRoot: cloudRoot, deviceName: "Mac B")
        #expect(syncB.enable(mode: .localFirst))

        // Mac B kept its own settings and overwrote the cloud copy.
        #expect(settingsB.watermarkText == "Local Wins")
        #expect(settingsB.selfTimerDelay == 3)

        // Mac A syncs and receives Mac B's baseline.
        syncA.syncNow()
        #expect(settingsA.watermarkText == "Local Wins")
        #expect(settingsA.selfTimerDelay == 3)

        // Subsequent modification on Mac A syncs back to Mac B from the new baseline.
        settingsA.watermarkText = "Edited After Baseline"
        syncA.syncNow()
        syncB.syncNow()
        #expect(settingsB.watermarkText == "Edited After Baseline")
        #expect(settingsB.selfTimerDelay == 3)
    }

    @Test func enablingCloudFirstWithoutRemoteFileFailsCleanlyAndStaysDisabled() throws {
        let cloudRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: cloudRoot) }

        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = SettingsStore(defaults: defaults)
        let custom = CustomCaptureShortcutStore(defaults: defaults)
        settings.watermarkText = "Keep Local Intact"

        let sync = ICloudSettingsSync(settings: settings, customShortcuts: custom, defaults: defaults, cloudDocsRoot: cloudRoot, deviceName: "Mac A")
        let succeeded = sync.enable(mode: .cloudFirst)

        #expect(!succeeded)
        #expect(!sync.isEnabled)
        #expect(!FileManager.default.fileExists(atPath: sync.syncFileURL.path(percentEncoded: false)))
        #expect(settings.watermarkText == "Keep Local Intact")
        if case .failed = sync.state {
            // Expected failure state.
        } else {
            Issue.record("Expected failed state when enabling cloud-first with no cloud file")
        }
    }

    @Test func subsequentLocalChangesPushAndRemoteSyncPullsUpdates() throws {
        let cloudRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: cloudRoot) }

        let (defaultsA, suiteA) = makeDefaults()
        let (defaultsB, suiteB) = makeDefaults()
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }

        let settingsA = SettingsStore(defaults: defaultsA)
        let customA = CustomCaptureShortcutStore(defaults: defaultsA)
        let syncA = ICloudSettingsSync(settings: settingsA, customShortcuts: customA, defaults: defaultsA, cloudDocsRoot: cloudRoot, deviceName: "Mac A")
        #expect(syncA.enable(mode: .localFirst))

        let settingsB = SettingsStore(defaults: defaultsB)
        let customB = CustomCaptureShortcutStore(defaults: defaultsB)
        let syncB = ICloudSettingsSync(settings: settingsB, customShortcuts: customB, defaults: defaultsB, cloudDocsRoot: cloudRoot, deviceName: "Mac B")
        #expect(syncB.enable(mode: .cloudFirst))

        // Mac A changes a setting and syncs.
        settingsA.addsBorder = true
        settingsA.pinCornerRadius = 16
        syncA.syncNow()

        // Mac B syncs and receives the update.
        syncB.syncNow()
        #expect(settingsB.addsBorder == true)
        #expect(settingsB.pinCornerRadius == 16)

        // Mac B resets to defaults and pushes; Mac A pulls and sees defaults restored.
        let defaultPinCornerRadius = SettingsStore(defaults: UserDefaults(suiteName: "ohmyshot.defaults-ref.\(UUID().uuidString)")!).pinCornerRadius
        settingsB.resetToDefaults()
        syncB.syncNow()
        syncA.syncNow()
        #expect(settingsA.addsBorder == false)
        #expect(settingsA.pinCornerRadius == defaultPinCornerRadius)
    }

    @Test func persistedBaselinePreservesUnpushedLocalChangesAcrossAppRestart() throws {
        let cloudRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: cloudRoot) }

        let (defaultsA, suiteA) = makeDefaults()
        let (defaultsB, suiteB) = makeDefaults()
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }

        let settingsA1 = SettingsStore(defaults: defaultsA)
        let customA1 = CustomCaptureShortcutStore(defaults: defaultsA)
        settingsA1.watermarkText = "Initial"
        let syncA1 = ICloudSettingsSync(settings: settingsA1, customShortcuts: customA1, defaults: defaultsA, cloudDocsRoot: cloudRoot, deviceName: "Mac A")
        #expect(syncA1.enable(mode: .localFirst))

        // Local setting changes on Mac A, but app terminates before pushing.
        settingsA1.watermarkText = "Edited Before Restart"

        // App relaunches on Mac A with a fresh ICloudSettingsSync instance on the same defaults.
        let settingsA2 = SettingsStore(defaults: defaultsA)
        let customA2 = CustomCaptureShortcutStore(defaults: defaultsA)
        let syncA2 = ICloudSettingsSync(settings: settingsA2, customShortcuts: customA2, defaults: defaultsA, cloudDocsRoot: cloudRoot, deviceName: "Mac A")
        #expect(syncA2.isEnabled)
        syncA2.syncNow()

        // Local change was pushed instead of being overwritten by the stale cloud file.
        #expect(settingsA2.watermarkText == "Edited Before Restart")

        let settingsB = SettingsStore(defaults: defaultsB)
        let customB = CustomCaptureShortcutStore(defaults: defaultsB)
        let syncB = ICloudSettingsSync(settings: settingsB, customShortcuts: customB, defaults: defaultsB, cloudDocsRoot: cloudRoot, deviceName: "Mac B")
        #expect(syncB.enable(mode: .cloudFirst))
        #expect(settingsB.watermarkText == "Edited Before Restart")
    }

    @Test func concurrentNonConflictingEditsThreeWayMergeWithoutDataLoss() throws {
        let cloudRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: cloudRoot) }

        let (defaultsA, suiteA) = makeDefaults()
        let (defaultsB, suiteB) = makeDefaults()
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }

        let settingsA = SettingsStore(defaults: defaultsA)
        let customA = CustomCaptureShortcutStore(defaults: defaultsA)
        settingsA.playSounds = true
        settingsA.addsBorder = false
        let syncA = ICloudSettingsSync(settings: settingsA, customShortcuts: customA, defaults: defaultsA, cloudDocsRoot: cloudRoot, deviceName: "Mac A")
        #expect(syncA.enable(mode: .localFirst))

        let settingsB = SettingsStore(defaults: defaultsB)
        let customB = CustomCaptureShortcutStore(defaults: defaultsB)
        let syncB = ICloudSettingsSync(settings: settingsB, customShortcuts: customB, defaults: defaultsB, cloudDocsRoot: cloudRoot, deviceName: "Mac B")
        #expect(syncB.enable(mode: .cloudFirst))

        // Mac A edits `playSounds` and pushes.
        settingsA.playSounds = false
        syncA.syncNow()

        // Before pulling, Mac B edits a different key (`addsBorder`).
        settingsB.addsBorder = true
        syncB.syncNow()

        // Both edits survive on Mac B and are pushed so Mac A converges as well.
        #expect(settingsB.playSounds == false)
        #expect(settingsB.addsBorder == true)

        syncA.syncNow()
        #expect(settingsA.playSounds == false)
        #expect(settingsA.addsBorder == true)
    }

    @Test func inspectRemoteSnapshotDetectsEvictedPlaceholderAndCorruptFile() throws {
        let cloudRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: cloudRoot) }

        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = SettingsStore(defaults: defaults)
        let custom = CustomCaptureShortcutStore(defaults: defaults)
        let sync = ICloudSettingsSync(settings: settings, customShortcuts: custom, defaults: defaults, cloudDocsRoot: cloudRoot, deviceName: "Mac A")

        #expect(sync.inspectRemoteSnapshot() == .none)

        // Evicted iCloud placeholder exists before file is downloaded locally.
        try FileManager.default.createDirectory(at: sync.syncFolderURL, withIntermediateDirectories: true)
        let placeholderURL = sync.syncFolderURL.appending(path: ".\(sync.syncFileURL.lastPathComponent).icloud", directoryHint: .notDirectory)
        try Data("placeholder".utf8).write(to: placeholderURL)
        #expect(sync.inspectRemoteSnapshot() == .evictedPlaceholder)

        // Corrupt JSON file reports `.unreadable`.
        try FileManager.default.removeItem(at: placeholderURL)
        try Data("{not-json".utf8).write(to: sync.syncFileURL)
        if case .unreadable = sync.inspectRemoteSnapshot() {
            // Expected.
        } else {
            Issue.record("Expected unreadable status for corrupt snapshot")
        }
    }

    @Test func disableStopsSyncingAndFlushPushesPendingLocalEdits() throws {
        let cloudRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: cloudRoot) }

        let (defaultsA, suiteA) = makeDefaults()
        let (defaultsB, suiteB) = makeDefaults()
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }

        let settingsA = SettingsStore(defaults: defaultsA)
        let customA = CustomCaptureShortcutStore(defaults: defaultsA)
        let syncA = ICloudSettingsSync(settings: settingsA, customShortcuts: customA, defaults: defaultsA, cloudDocsRoot: cloudRoot, deviceName: "Mac A")
        #expect(syncA.enable(mode: .localFirst))

        // Flush pushes pending local change immediately.
        settingsA.watermarkText = "Flushed Value"
        syncA.flushPendingLocalChanges()

        let settingsB = SettingsStore(defaults: defaultsB)
        let customB = CustomCaptureShortcutStore(defaults: defaultsB)
        let syncB = ICloudSettingsSync(settings: settingsB, customShortcuts: customB, defaults: defaultsB, cloudDocsRoot: cloudRoot, deviceName: "Mac B")
        #expect(syncB.enable(mode: .cloudFirst))
        #expect(settingsB.watermarkText == "Flushed Value")

        // Disabling Mac A prevents further local changes from pushing.
        syncA.disable()
        #expect(!syncA.isEnabled)
        settingsA.watermarkText = "Local Only While Disabled"
        syncA.syncNow()
        syncB.syncNow()
        #expect(settingsB.watermarkText == "Flushed Value")
    }

    @Test func unavailableCloudDocsRefusesEnablingGracefully() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let missingRoot = FileManager.default.temporaryDirectory
            .appending(path: "ohmyshot-missing-icloud-\(UUID().uuidString)", directoryHint: .isDirectory)
        let settings = SettingsStore(defaults: defaults)
        let custom = CustomCaptureShortcutStore(defaults: defaults)
        let sync = ICloudSettingsSync(settings: settings, customShortcuts: custom, defaults: defaults, cloudDocsRoot: missingRoot)

        #expect(!sync.isAvailable)
        #expect(sync.state == .unavailable)

        #expect(!sync.enable(mode: .localFirst))
        #expect(!sync.isEnabled)
        #expect(sync.state == .unavailable)
    }

    @Test func explicitPushAndPullOverrideDirection() throws {
        let cloudRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: cloudRoot) }

        let (defaultsA, suiteA) = makeDefaults()
        let (defaultsB, suiteB) = makeDefaults()
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }

        let settingsA = SettingsStore(defaults: defaultsA)
        let customA = CustomCaptureShortcutStore(defaults: defaultsA)
        settingsA.watermarkText = "From A"
        let syncA = ICloudSettingsSync(settings: settingsA, customShortcuts: customA, defaults: defaultsA, cloudDocsRoot: cloudRoot, deviceName: "Mac A")
        syncA.pushToCloud()

        let settingsB = SettingsStore(defaults: defaultsB)
        let customB = CustomCaptureShortcutStore(defaults: defaultsB)
        settingsB.watermarkText = "From B"
        let syncB = ICloudSettingsSync(settings: settingsB, customShortcuts: customB, defaults: defaultsB, cloudDocsRoot: cloudRoot, deviceName: "Mac B")

        syncB.pullFromCloud()
        #expect(settingsB.watermarkText == "From A")

        settingsB.watermarkText = "Override B"
        syncB.pushToCloud()

        syncA.pullFromCloud()
        #expect(settingsA.watermarkText == "Override B")
    }
}
