import AppKit
import Foundation
import OMSCore
import OSLog
import SwiftUI

/// Settings › General: the app itself, the folder captures are saved to, and how long captures are kept.
struct GeneralSettingsView: View {
    @Bindable var settings: SettingsStore
    let openHistory: () -> Void
    var showOnboarding: () -> Void = {}
    let retention: RetentionSelection
    /// The updater's state, in builds that look for updates.
    let updates: UpdateStatus?
    /// iCloud Drive settings sync controller, when available.
    var iCloudSync: ICloudSettingsSync? = nil
    /// Additional cleanup (such as resetting the automatic screenshot background preset) after `resetToDefaults()`.
    var onReset: (() -> Void)? = nil
    /// The menu bar launcher's items, for Customize…; nil leaves the button out.
    var launcherTiles: (() -> LauncherTileChoices)? = nil
    @Environment(SettingsSearchTarget.self) private var searchTarget: SettingsSearchTarget?
    @State private var customizesTiles = false
    @State private var launchAtLogin = false
    @State private var loadedLaunchAtLogin = false
    @State private var loginItemError: String?
    @State private var language = AppLanguage.chosen ?? ""
    @State private var confirmsReset = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        SettingsPane {
            SettingsRow(String(localized: "Language", bundle: .module), help: help) {
                VStack(alignment: .leading, spacing: 4) {
                    Picker(selection: $language) {
                        Text("System default", bundle: .module).tag("")
                        Divider()
                        ForEach(AppLanguage.available, id: \.self) { code in
                            Text(verbatim: AppLanguage.displayName(code)).tag(code)
                        }
                    } label: {
                        Text("Language", bundle: .module)
                    }
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: language) { _, code in
                        AppLanguage.chosen = code.isEmpty ? nil : code
                    }
                    if (language.isEmpty ? nil : language) != AppLanguage.atLaunch {
                        HStack(spacing: 8) {
                            Text("The new language shows after OhMyShot relaunches.", bundle: .module)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Button {
                                Relauncher.relaunch()
                            } label: {
                                Text("Relaunch Now", bundle: .module)
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
            SettingsRow(String(localized: "Startup", bundle: .module)) {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(isOn: $launchAtLogin) {
                        Text("Launch at login", bundle: .module)
                    }
                    .task {
                        guard !loadedLaunchAtLogin else { return }
                        loadedLaunchAtLogin = true
                        launchAtLogin = LoginItem.isEnabled
                    }
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                        guard loadedLaunchAtLogin else { return }
                        launchAtLogin = LoginItem.isEnabled
                    }
                    .onChange(of: launchAtLogin) { _, enabled in
                        guard loadedLaunchAtLogin, enabled != LoginItem.isEnabled else { return }
                        do {
                            try LoginItem.setEnabled(enabled)
                            loginItemError = nil
                        } catch {
                            Log.app.error("Launch at login couldn’t be turned \(enabled ? "on" : "off", privacy: .public): \(error.localizedDescription, privacy: .public)")
                            loginItemError = error.localizedDescription
                            launchAtLogin = LoginItem.isEnabled
                        }
                    }
                    if let loginItemError {
                        // What went wrong in the app's words, the system's own reason on the pointer, and where to do it.
                        SettingsWarning(Text("Couldn’t change Launch at login. You can turn OhMyShot on or off in System Settings.", bundle: .module))
                            .help(loginItemError)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            LoginItem.openSettings()
                        } label: {
                            Text("Open System Settings", bundle: .module)
                        }
                    }
                }
            }
            if let updates {
                UpdatesRow(settings: settings, updates: updates)
            }
            SettingsRow(String(localized: "Menu bar", bundle: .module)) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        Toggle(isOn: $settings.showMenuBarIcon) {
                            Text("Show icon", bundle: .module)
                        }
                        if let launcherTiles {
                            Button {
                                customizesTiles = true
                            } label: {
                                Text("Customize…", bundle: .module)
                            }
                            .sheet(isPresented: $customizesTiles) {
                                LauncherTilesSheet(settings: settings, choices: launcherTiles())
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        Text("Layout", bundle: .module)
                            .foregroundStyle(.secondary)
                        Picker(selection: $settings.menuBarStyle) {
                            Text("Cards", bundle: .module).tag(MenuBarStyle.cards)
                            Text("Compact List", bundle: .module).tag(MenuBarStyle.compactList)
                            Text("Native Menu", bundle: .module).tag(MenuBarStyle.nativeMenu)
                        } label: {
                            Text("Menu bar layout", bundle: .module)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }
            if SettingsWindowGlass.isAvailable {
                SettingsRow(String(localized: "Appearance", bundle: .module)) {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(isOn: $settings.settingsWindowUsesGlass) {
                            Text("Liquid Glass background", bundle: .module)
                        }
                        if settings.settingsWindowUsesGlass, reduceTransparency || contrast == .increased {
                            Text("Reduce Transparency or Increase Contrast is on, so this window stays opaque.", bundle: .module)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            SettingsRow(String(localized: "Sound", bundle: .module)) {
                Toggle(isOn: $settings.playSounds) {
                    Text("Play sounds", bundle: .module)
                }
            }

            SettingsDivider()

            SaveFolderRow(settings: settings, help: [
                HelpTopic(String(localized: "Save to", bundle: .module), Text("Screenshots and text you save go to the Screenshots folder; recordings go to the Recordings folder.", bundle: .module)),
                HelpTopic(String(localized: "Delete captures immediately", bundle: .module), Text("Captures you delete from a Quick Access card or Capture History are erased instead of going to the Trash, so they can’t be put back. Undo still brings one back for the few seconds before it goes. A copy a card saved goes with it.", bundle: .module)),
            ])
            SettingsRow(String(localized: "Deleting", bundle: .module)) {
                Toggle(isOn: $settings.deletesCapturesImmediately) {
                    Text("Delete captures immediately", bundle: .module)
                }
            }
            SettingsRow(String(localized: "Keep captures", bundle: .module)) {
                HStack(spacing: 8) {
                    Picker(selection: retention.binding) {
                        ForEach(HistoryRetention.allCases, id: \.self) { retention in
                            Text(retention.title).tag(retention)
                        }
                    } label: {
                        Text("Keep captures", bundle: .module)
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button(action: openHistory) {
                        Text("Open Capture History", bundle: .module)
                    }
                }
            }

            if let iCloudSync {
                SettingsDivider()

                ICloudSyncRow(sync: iCloudSync)
            }

            SettingsDivider()

            SettingsRow(String(localized: "Reset", bundle: .module)) {
                Button {
                    confirmsReset = true
                } label: {
                    Text("Reset to Default Settings…", bundle: .module)
                }
            }
            SettingsRow(String(localized: "Getting Started", bundle: .module)) {
                Button(action: showOnboarding) {
                    Text("Show the Getting Started Guide…", bundle: .module)
                }
            }
        }
        .confirmingRetentionChange(retention)
        .onChange(of: searchTarget?.menuBarCustomizeRequest ?? 0, initial: true) { _, request in
            if request > 0, launcherTiles != nil {
                customizesTiles = true
                searchTarget?.menuBarCustomizeRequest = 0
            }
        }
        .confirmationDialog(
            Text("Reset all settings to their defaults?", bundle: .module),
            isPresented: $confirmsReset,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                settings.resetToDefaults()
                onReset?()
            } label: {
                Text("Reset", bundle: .module)
            }
        } message: {
            Text("Every choice in Settings goes back to how it was when OhMyShot was installed. Your shortcuts, upload destinations, cloud reading, language, approved apps, and capture history stay as they are.", bundle: .module)
        }
    }

    /// What the first group explains.
    private var help: [HelpTopic] {
        var topics = [HelpTopic(String(localized: "Language", bundle: .module), Text("OhMyShot can show itself in a language other than the system’s. Missing your language? Translations are welcome on GitHub.", bundle: .module))]
        if updates != nil { topics.append(UpdatesRow.help) }
        topics.append(HelpTopic(String(localized: "Show icon", bundle: .module), Text("With the icon hidden, open OhMyShot again from Finder or Spotlight to come back here.", bundle: .module)))
        if SettingsWindowGlass.isAvailable {
            topics.append(HelpTopic(String(localized: "Liquid Glass background", bundle: .module), Text("The Settings window shows what’s behind it through Liquid Glass, as the capture menu in the menu bar does. It stays opaque while Reduce Transparency or Increase Contrast is on in System Settings › Accessibility › Display.", bundle: .module)))
        }
        return topics
    }
}

/// Save to: the folders screenshots (and text) and recordings are saved to, each with its path middle-truncated and
/// Choose… beside it. They sit in General because every kind of capture shares the saving preferences.
struct SaveFolderRow: View {
    @Bindable var settings: SettingsStore
    /// What the group the row heads explains.
    var help: [HelpTopic] = []

    var body: some View {
        SettingsRow(String(localized: "Save to", bundle: .module), help: help) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 8) {
                folderRow(label: String(localized: "Screenshots", bundle: .module), directory: settings.exportDirectory) {
                    settings.exportDirectory = $0
                }
                folderRow(label: String(localized: "Recordings", bundle: .module), directory: settings.recordingExportDirectory) {
                    settings.recordingExportDirectory = $0
                }
            }
        }
    }

    private func folderRow(label: String, directory: URL, set: @escaping (URL) -> Void) -> some View {
        let display = Self.displayPath(directory, home: NSHomeDirectory())
        return GridRow {
            Text(label)
                .foregroundStyle(.secondary)
            Text(display)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 200, alignment: .leading)
                .help(display)
            Button {
                choose(startingIn: directory, set: set)
            } label: {
                Text("Choose…", bundle: .module)
            }
        }
    }

    static func displayPath(_ directory: URL, home: String) -> String {
        var path = directory.path(percentEncoded: false)
        if path.count > 1, path.hasSuffix("/") { path.removeLast() }
        var home = home
        if home.count > 1, home.hasSuffix("/") { home.removeLast() }
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    private func choose(startingIn directory: URL, set: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = directory
        panel.prompt = String(localized: "Choose", bundle: .module)
        if panel.runModal() == .OK, let url = panel.url {
            set(url)
        }
    }
}

/// Settings › General › iCloud Sync: syncs portable settings and shortcuts through iCloud Drive.
private struct ICloudSyncRow: View {
    @Bindable var sync: ICloudSettingsSync
    @State private var showingEnableSheet = false

    var body: some View {
        SettingsRow(String(localized: "iCloud Sync", bundle: .module), help: [
            HelpTopic(
                String(localized: "Sync settings via iCloud Drive", bundle: .module),
                Text("Keeps your preferences, toolbar layouts, and shortcuts in sync across Macs using a file in iCloud Drive. Machine-specific paths, audio/camera devices, and upload credentials stay on this Mac.", bundle: .module)
            ),
        ]) {
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: Binding(
                    get: { sync.isEnabled },
                    set: { enabled in
                        if enabled {
                            if sync.refreshAvailability() {
                                showingEnableSheet = true
                            }
                        } else {
                            sync.disable()
                        }
                    }
                )) {
                    Text("Sync settings via iCloud Drive", bundle: .module)
                }
                .disabled(!sync.isAvailable && !sync.isEnabled)
                .sheet(isPresented: $showingEnableSheet) {
                    ICloudSyncEnableSheet(sync: sync)
                }

                if !sync.isAvailable {
                    SettingsWarning(Text("iCloud Drive isn’t available on this Mac. Sign in to iCloud Drive in System Settings to sync.", bundle: .module))
                        .fixedSize(horizontal: false, vertical: true)
                } else if sync.isEnabled {
                    HStack(spacing: 8) {
                        statusText
                            .font(.callout)
                            .foregroundStyle(isErrorState ? .red : .secondary)
                        Spacer(minLength: 8)
                        Button {
                            sync.syncNow()
                        } label: {
                            Text("Sync Now", bundle: .module)
                        }
                        .controlSize(.small)
                        .disabled(sync.state == .syncing)

                        Menu {
                            Button {
                                sync.pushToCloud()
                            } label: {
                                Text("Push Local Settings to iCloud", bundle: .module)
                            }
                            Button {
                                sync.pullFromCloud()
                            } label: {
                                Text("Pull Settings from iCloud", bundle: .module)
                            }
                            Divider()
                            Button {
                                revealSyncFile()
                            } label: {
                                Text("Show in Finder", bundle: .module)
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
            }
        }
        .onAppear {
            sync.refreshAvailability()
        }
    }

    private var isErrorState: Bool {
        if case .failed = sync.state { return true }
        return false
    }

    @ViewBuilder
    private var statusText: some View {
        switch sync.state {
        case .idle:
            Text("Ready to sync", bundle: .module)
        case .syncing:
            Text("Syncing…", bundle: .module)
        case .synced(let date):
            Text("Last synced \(date, format: .relative(presentation: .named))", bundle: .module)
        case .unavailable:
            Text("iCloud Drive unavailable", bundle: .module)
        case .failed(let message):
            Text(message)
                .lineLimit(2)
        }
    }

    private func revealSyncFile() {
        let fm = FileManager.default
        if fm.fileExists(atPath: sync.syncFileURL.path(percentEncoded: false)) {
            NSWorkspace.shared.activateFileViewerSelecting([sync.syncFileURL])
        } else {
            try? fm.createDirectory(at: sync.syncFolderURL, withIntermediateDirectories: true)
            NSWorkspace.shared.open(sync.syncFolderURL)
        }
    }
}

/// Sheet shown when enabling iCloud Drive sync so the user picks the initial source of truth (cloud vs. local)
/// before ongoing modification syncing starts from that baseline.
private struct ICloudSyncEnableSheet: View {
    @Bindable var sync: ICloudSettingsSync
    @Environment(\.dismiss) private var dismiss
    @State private var remoteStatus: ICloudSettingsSync.RemoteStatus = .none
    @State private var selectedMode: ICloudSettingsSync.InitialSyncMode = .localFirst
    @State private var initializedSelection = false
    @State private var errorMessage: String?

    private var canChooseCloudFirst: Bool {
        switch remoteStatus {
        case .available, .evictedPlaceholder: true
        case .none, .unreadable: false
        }
    }

    private var hasExistingCloudSnapshot: Bool {
        canChooseCloudFirst
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Enable iCloud Sync", bundle: .module)
                    .font(.headline)
                Text("Choose which settings to use as the initial baseline. Subsequent changes will sync automatically from this baseline.", bundle: .module)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 10) {
                optionCard(
                    mode: .cloudFirst,
                    icon: "icloud.and.arrow.down",
                    title: Text("Use iCloud Settings", bundle: .module),
                    description: cloudDescription,
                    metadata: cloudMetadata,
                    isDisabled: !canChooseCloudFirst
                )
                optionCard(
                    mode: .localFirst,
                    icon: "icloud.and.arrow.up",
                    title: Text("Use Local Settings", bundle: .module),
                    description: localDescription,
                    metadata: nil,
                    isDisabled: false
                )
            }

            if let errorMessage {
                SettingsWarning(Text(errorMessage))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button {
                    refreshRemoteStatus(resetSelection: false)
                } label: {
                    Text("Check iCloud Again", bundle: .module)
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text("Cancel", bundle: .module)
                }
                .keyboardShortcut(.cancelAction)

                Button {
                    confirmEnable()
                } label: {
                    Text("Enable Sync", bundle: .module)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(selectedMode == .cloudFirst && !canChooseCloudFirst)
            }
            .padding(.top, 2)
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            refreshRemoteStatus(resetSelection: !initializedSelection)
            initializedSelection = true
        }
    }

    private var cloudDescription: Text {
        switch remoteStatus {
        case .available:
            Text("Replace this Mac’s settings with the settings stored in iCloud Drive, then sync future changes from that baseline.", bundle: .module)
        case .evictedPlaceholder:
            Text("Download the settings stored in iCloud Drive to replace this Mac’s settings, then sync future changes from that baseline.", bundle: .module)
        case .none:
            Text("No synced settings file found in iCloud Drive yet.", bundle: .module)
        case .unreadable(let reason):
            Text("The iCloud settings file couldn’t be read: \(reason)", bundle: .module)
        }
    }

    private var cloudMetadata: Text? {
        switch remoteStatus {
        case .available(let info):
            Text("Cloud copy: \(info.deviceName) · \(info.updatedAt, format: .relative(presentation: .named))", bundle: .module)
        case .evictedPlaceholder:
            Text("Found in iCloud Drive (downloading…)", bundle: .module)
        case .none, .unreadable:
            nil
        }
    }

    private var localDescription: Text {
        if hasExistingCloudSnapshot {
            Text("Upload this Mac’s current settings to iCloud Drive (overwriting the cloud copy), then sync future changes from that baseline.", bundle: .module)
        } else {
            Text("Upload this Mac’s current settings to iCloud Drive as the initial baseline, then sync future changes automatically.", bundle: .module)
        }
    }

    @ViewBuilder
    private func optionCard(
        mode: ICloudSettingsSync.InitialSyncMode,
        icon: String,
        title: Text,
        description: Text,
        metadata: Text?,
        isDisabled: Bool
    ) -> some View {
        let isSelected = selectedMode == mode && !isDisabled
        Button {
            guard !isDisabled else { return }
            selectedMode = mode
            errorMessage = nil
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: icon)
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        title
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                    }
                    description
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let metadata {
                        metadata
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: isSelected ? 1.5 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.55 : 1)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func refreshRemoteStatus(resetSelection: Bool) {
        errorMessage = nil
        remoteStatus = sync.inspectRemoteSnapshot()
        if resetSelection {
            selectedMode = canChooseCloudFirst ? .cloudFirst : .localFirst
        } else if selectedMode == .cloudFirst && !canChooseCloudFirst {
            selectedMode = .localFirst
        }
    }

    private func confirmEnable() {
        errorMessage = nil
        if sync.enable(mode: selectedMode) {
            dismiss()
        } else {
            switch sync.state {
            case .failed(let message):
                errorMessage = message
            case .unavailable:
                errorMessage = String(localized: "iCloud Drive isn’t available on this Mac. Sign in to iCloud Drive in System Settings to sync.", bundle: .module)
            default:
                errorMessage = String(localized: "Couldn’t enable iCloud Sync. Try again.", bundle: .module)
            }
            remoteStatus = sync.inspectRemoteSnapshot()
            if selectedMode == .cloudFirst && !canChooseCloudFirst {
                selectedMode = .localFirst
            }
        }
    }
}
