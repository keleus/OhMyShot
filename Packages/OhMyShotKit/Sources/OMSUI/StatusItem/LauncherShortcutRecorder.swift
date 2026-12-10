import AppKit
import Carbon.HIToolbox
import Foundation
import KeyboardShortcuts
import Observation
import OMSCore
import OMSDesign

/// Drives inline keyboard-shortcut recording directly inside the menu bar launcher popover so users can click
/// "Set Shortcut" or an existing shortcut pill on any card or list row without leaving the menu bar.
@MainActor
@Observable
final class LauncherShortcutSession {
    /// Which built-in command is currently recording a shortcut inline; nil when idle.
    private(set) var editing: CaptureShortcut?
    /// Live single-tap preview (e.g. "⌘…") while awaiting the second tap of a modifier double-tap.
    private(set) var pendingModifier: ModifierDoubleTap?
    /// Brief inline status message shown when an assignment clears another command's keys.
    private(set) var notice: String?
    /// Incremented whenever any shortcut assignment changes so SwiftUI re-reads `HotkeyCenter.displayKeys`.
    private(set) var revision = 0

    var isRecording: Bool { editing != nil }

    /// Supplies custom shortcuts so assigning keys inline also clears conflicting custom shortcut bindings.
    @ObservationIgnored var customShortcuts: () -> [CustomCaptureShortcut] = { [] }
    /// Backing defaults store, injectable for unit tests.
    @ObservationIgnored var defaults: UserDefaults = .standard
    /// Injectable activity snapshot for deterministic double-tap tests.
    @ObservationIgnored var activityProvider: () -> ModifierDoubleTapDetector.ActivitySnapshot = { .current() }

    @ObservationIgnored private var detector = ModifierDoubleTapDetector()
    @ObservationIgnored private var eventMonitor: Any?
    @ObservationIgnored private var pendingResetTask: Task<Void, Never>?
    @ObservationIgnored private var noticeResetTask: Task<Void, Never>?
    @ObservationIgnored private var previousKeyboardShortcutsEnabled = true
    @ObservationIgnored private var pausedGlobalShortcuts = false

    isolated deinit {
        stop()
    }

    /// Toggles inline recording for `shortcut` (clicking the active capsule stops recording; clicking another switches).
    func toggle(_ shortcut: CaptureShortcut) {
        if editing == shortcut {
            stop()
        } else {
            begin(shortcut)
        }
    }

    /// Begins inline shortcut recording for `shortcut`, pausing global hotkeys until finished or cancelled.
    func begin(_ shortcut: CaptureShortcut) {
        clearPendingDoubleTap()
        detector.reset()
        editing = shortcut
        if !pausedGlobalShortcuts {
            previousKeyboardShortcutsEnabled = KeyboardShortcuts.isEnabled
            KeyboardShortcuts.isEnabled = false
            ModifierDoubleTapMonitor.isPausedForRecording = true
            pausedGlobalShortcuts = true
        }
        installEventMonitor()
        VoiceOver.announce(String(localized: "Press a shortcut for \(shortcut.title), Delete to clear, or Escape to cancel.", bundle: .module))
    }

    /// Stops inline recording and restores global hotkeys. Safe to call repeatedly.
    func stop() {
        removeEventMonitor()
        clearPendingDoubleTap()
        detector.reset()
        editing = nil
        if pausedGlobalShortcuts {
            KeyboardShortcuts.isEnabled = previousKeyboardShortcutsEnabled
            ModifierDoubleTapMonitor.isPausedForRecording = false
            pausedGlobalShortcuts = false
        }
    }

    /// Clears `shortcut` immediately (from context menu or clear button) and bumps the view revision.
    func clear(_ shortcut: CaptureShortcut) {
        if editing == shortcut { stop() }
        HotkeyCenter.setAssignedShortcut(nil, for: shortcut.name, in: defaults)
        revision &+= 1
        showNotice(String(localized: "Cleared shortcut for \(shortcut.title).", bundle: .module))
    }

    /// Processes a key or modifier event while recording inline. Returns `true` when the event was consumed.
    @discardableResult
    func processEvent(_ event: NSEvent) -> Bool {
        guard let target = editing else { return false }
        if event.type == .flagsChanged {
            return handleFlagsChanged(
                flags: event.modifierFlags,
                keyCode: event.keyCode,
                timestamp: event.timestamp,
                for: target
            )
        }
        guard event.type == .keyDown else { return false }
        detector.cancelForInterveningEvent()
        clearPendingDoubleTap()

        let modifiers = normalizedModifiers(from: event.modifierFlags)
        if modifiers.isEmpty {
            if event.keyCode == UInt16(kVK_Escape) {
                stop()
                return true
            }
            switch event.specialKey {
            case .tab:
                stop()
                return false
            case .delete, .deleteForward, .backspace:
                commit(nil, for: target)
                return true
            default:
                break
            }
        }

        guard !modifiers.subtracting([.shift, .function]).isEmpty || isFunctionKey(event.specialKey),
              let regular = KeyboardShortcuts.Shortcut(event: event) else {
            NSSound.beep()
            return true
        }

        commit(.keys(regular), for: target)
        return true
    }

    private func handleFlagsChanged(
        flags: NSEvent.ModifierFlags,
        keyCode: UInt16,
        timestamp: TimeInterval,
        for target: CaptureShortcut
    ) -> Bool {
        let outcome = detector.handleFlagsChanged(
            flags: flags,
            keyCode: keyCode,
            timestamp: timestamp,
            activity: activityProvider()
        )
        switch outcome {
        case .none:
            return false
        case .pending(let modifier):
            showPendingDoubleTap(modifier)
            return false
        case .cancelled:
            clearPendingDoubleTap()
            return false
        case .triggered(let modifier):
            clearPendingDoubleTap()
            commit(.doubleTap(modifier), for: target)
            return true
        }
    }

    private func commit(_ assigned: AssignedShortcut?, for target: CaptureShortcut) {
        HotkeyCenter.setAssignedShortcut(assigned, for: target.name, in: defaults)
        let custom = customShortcuts()
        let cleared = HotkeyCenter.clearOtherAssignments(
            of: assigned,
            keeping: target.name,
            among: HotkeyCenter.allShortcutNames(customShortcuts: custom),
            in: defaults
        )
        revision &+= 1
        stop()
        if let clearedMessage = ShortcutsSettingsView.clearedNoticeText(for: cleared, customShortcuts: custom) {
            showNotice(clearedMessage)
        } else if let keys = assigned?.displayString {
            VoiceOver.announce(String(localized: "Shortcut for \(target.title) set to \(keys).", bundle: .module))
        } else {
            VoiceOver.announce(String(localized: "Cleared shortcut for \(target.title).", bundle: .module))
        }
    }

    private func showPendingDoubleTap(_ modifier: ModifierDoubleTap) {
        pendingResetTask?.cancel()
        pendingModifier = modifier
        let timeout = detector.maxDoubleTapInterval
        pendingResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled, let self, self.pendingModifier == modifier else { return }
            self.detector.reset()
            self.pendingModifier = nil
        }
    }

    private func clearPendingDoubleTap() {
        pendingResetTask?.cancel()
        pendingResetTask = nil
        pendingModifier = nil
    }

    private func showNotice(_ message: String) {
        noticeResetTask?.cancel()
        notice = message
        VoiceOver.announce(message)
        noticeResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled, let self, self.notice == message else { return }
            self.notice = nil
        }
    }

    private func installEventMonitor() {
        removeEventMonitor()
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, self.isRecording else { return event }
            return self.processEvent(event) ? nil : event
        }
    }

    private func removeEventMonitor() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }

    private func normalizedModifiers(from flags: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        flags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad])
    }

    private func isFunctionKey(_ key: NSEvent.SpecialKey?) -> Bool {
        guard let key else { return false }
        return Self.functionKeys.contains(key)
    }

    private static let functionKeys: Set<NSEvent.SpecialKey> = [
        .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10,
        .f11, .f12, .f13, .f14, .f15, .f16, .f17, .f18, .f19, .f20,
        .f21, .f22, .f23, .f24, .f25, .f26, .f27, .f28, .f29, .f30,
        .f31, .f32, .f33, .f34, .f35,
    ]
}
