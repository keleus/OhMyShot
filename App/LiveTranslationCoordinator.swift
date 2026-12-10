import AppKit
import CoreGraphics
import Foundation
import OMSCapture
import OMSCore
import OMSDesign
import OMSOCR
import OMSUI
import OSLog

/// Continuously watches the screen (whole display, chosen area, or chosen window), detects visual changes,
/// runs OCR (including vertical Japanese/Chinese manga speech bubbles) and translates only changed or uncached
/// text, rendering a transparent click-through overlay in Replace or Beside mode.
final class LiveTranslationCoordinator {
    enum Scope: Equatable {
        case display(DisplayInfo)
        case area(CGRect, DisplayInfo)
        case window(WindowTarget)

        var toolbarChoice: LiveTranslationToolbar.ScopeChoice {
            switch self {
            case .display: .wholeScreen
            case .area: .area
            case .window: .window
            }
        }

        var coversDisplay: Bool {
            if case .display = self { return true }
            return false
        }

        var fallbackFrame: CGRect {
            switch self {
            case .display(let display): display.frame
            case .area(let rect, _): rect
            case .window(let target): target.frame
            }
        }
    }

    private struct RenderedSnapshot {
        let image: CGImage
        let scale: CGFloat
        let frame: CGRect
        let coversDisplay: Bool
        let lines: [OCRLine]
        let units: [TranslationUnit]
        let translations: [Int: String]
        let language: Locale.Language
    }

    private let settings: SettingsStore
    private let displays: DisplayTopology
    private let capturer: ScreenCapturer
    private let overlay: OverlayController
    private let translator: Translator
    private let liveOverlay = LiveTranslationOverlay()
    private lazy var toolbar = LiveTranslationToolbar(actions: .init(
        onChangePlacement: { [weak self] placement in self?.setPlacement(placement) },
        onSelectScope: { [weak self] choice in self?.selectScope(choice) },
        onChangeTargetLanguage: { [weak self] id in self?.setTargetLanguage(id) },
        onToggleAppearsInRecordings: { [weak self] in self?.toggleAppearsInRecordings() },
        onTogglePause: { [weak self] in self?.togglePause() },
        onRefreshNow: { [weak self] in self?.refreshNow() },
        onClose: { [weak self] in self?.stop() }
    ))
    private let notice = CopiedHUD()

    var cloudTranslation: (() -> (model: CloudModel, translate: Translator.Cloud)?)?
    var onStateChange: (() -> Void)?
    var onRecordingVisibilityChanged: (() -> Void)?

    private(set) var isActive = false
    private(set) var isPaused = false
    private var scope: Scope?
    private var status: LiveTranslationToolbar.Status = .watching
    private var availableLanguages: [(id: String, name: String)] = []
    private var watchTask: Task<Void, Never>?
    private var watchLease: ActiveResources.Lease?
    private var lastFingerprint: [UInt8]?
    private var lastSnapshot: RenderedSnapshot?
    private var lastOverlayWindowID: CGWindowID?
    private var cache = LiveTranslationCache(capacity: 500)
    private var forceNextScan = false
    private var generation = 0

    private static let pollInterval: Duration = .milliseconds(550)
    private static let settleDelay: Duration = .milliseconds(300)

    init(
        settings: SettingsStore,
        displays: DisplayTopology,
        capturer: ScreenCapturer,
        overlay: OverlayController,
        translator: Translator
    ) {
        self.settings = settings
        self.displays = displays
        self.capturer = capturer
        self.overlay = overlay
        self.translator = translator
    }

    isolated deinit {
        stop()
    }

    /// Overlay `CGWindowID` to include in OhMyShot screen recordings when active and opted in.
    var overlayWindowIDForRecording: CGWindowID? {
        guard isActive, !isPaused, settings.liveTranslationAppearsInRecordings else { return nil }
        return liveOverlay.windowID
    }

    /// Toggles Live Translate on (watching the pointer's current display immediately) or off.
    func toggle() {
        if isActive {
            stop()
        } else {
            startWholeScreen()
        }
    }

    /// Starts Live Translate watching the display currently under the pointer.
    func startWholeScreen() {
        let display = displays.layout.pointerDisplay ?? displays.layout.primary
        guard let display else { return }
        start(scope: .display(display))
    }

    func start(scope: Scope) {
        generation &+= 1
        self.scope = scope
        isActive = true
        isPaused = false
        status = .translating
        lastFingerprint = nil
        lastSnapshot = nil
        forceNextScan = true
        liveOverlay.clear()
        showToolbar()
        loadAvailableLanguagesIfNeeded()
        startWatchingLoop()
        onStateChange?()
        VoiceOver.announce(String(localized: "Live Translate started."))
    }

    func stop() {
        guard isActive || liveOverlay.isShowing || toolbar.isShowing else { return }
        generation &+= 1
        isActive = false
        isPaused = false
        scope = nil
        watchTask?.cancel()
        watchTask = nil
        watchLease = nil
        lastFingerprint = nil
        lastSnapshot = nil
        liveOverlay.hide()
        toolbar.hide()
        cache.clear()
        notifyRecordingVisibilityIfChanged()
        onStateChange?()
        VoiceOver.announce(String(localized: "Live Translate stopped."))
    }

    // MARK: Toolbar Actions

    private func setPlacement(_ placement: LiveTranslationPlacement) {
        guard settings.liveTranslationPlacement != placement else { return }
        settings.liveTranslationPlacement = placement
        updateToolbar()
        guard let snapshot = lastSnapshot, isActive, !isPaused else { return }
        let currentGeneration = generation
        Task { [weak self] in
            guard let self else { return }
            await self.renderSnapshot(snapshot, generation: currentGeneration)
        }
    }

    private func setTargetLanguage(_ identifier: String) {
        guard settings.translationTarget != identifier else { return }
        settings.translationTarget = identifier
        updateToolbar()
        refreshNow()
    }

    private func toggleAppearsInRecordings() {
        settings.liveTranslationAppearsInRecordings.toggle()
        updateToolbar()
        notifyRecordingVisibilityIfChanged()
    }

    private func togglePause() {
        guard isActive else { return }
        isPaused.toggle()
        if isPaused {
            watchTask?.cancel()
            watchTask = nil
            watchLease = nil
            status = .paused
            liveOverlay.clear()
            notifyRecordingVisibilityIfChanged()
        } else {
            status = .translating
            lastFingerprint = nil
            forceNextScan = true
            startWatchingLoop()
        }
        updateToolbar()
    }

    private func refreshNow() {
        guard isActive else { return }
        if isPaused {
            togglePause()
            return
        }
        lastFingerprint = nil
        forceNextScan = true
        startWatchingLoop()
    }

    private func selectScope(_ choice: LiveTranslationToolbar.ScopeChoice) {
        switch choice {
        case .wholeScreen:
            startWholeScreen()
        case .area, .window:
            pickScopeFromOverlay(mode: choice == .window ? .window : .area)
        }
    }

    private func pickScopeFromOverlay(mode: OverlayController.Mode) {
        guard !overlay.isActive else { return }
        watchTask?.cancel()
        watchTask = nil
        watchLease = nil
        liveOverlay.clear()
        toolbar.hide()
        overlay.freezesScreen = false
        overlay.begin(mode: mode, purpose: .text) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .region(let rect, let display, _, _):
                self.start(scope: .area(rect, display))
            case .window(let target, _):
                self.start(scope: .window(target))
            case .windows(let targets, _):
                if let first = targets.first {
                    self.start(scope: .window(first))
                } else {
                    self.resumeOrStopAfterScopeCancel()
                }
            default:
                self.resumeOrStopAfterScopeCancel()
            }
        }
    }

    private func resumeOrStopAfterScopeCancel() {
        guard isActive, let scope else { return }
        showToolbar()
        if !isPaused {
            self.scope = scope
            lastFingerprint = nil
            forceNextScan = true
            startWatchingLoop()
        }
    }

    // MARK: Watching Loop

    private func startWatchingLoop() {
        watchTask?.cancel()
        watchLease = ActiveResources.shared.acquire(.timer)
        let currentGeneration = generation
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isActive, !self.isPaused, self.generation == currentGeneration else { return }
                await self.scanOnce(generation: currentGeneration)
                guard !Task.isCancelled, self.isActive, !self.isPaused, self.generation == currentGeneration else { return }
                do {
                    try await Task.sleep(for: Self.pollInterval, tolerance: .milliseconds(80))
                } catch {
                    return
                }
            }
        }
    }

    private func scanOnce(generation: Int) async {
        guard let scope else { return }
        guard let captured = await captureScope(scope) else { return }
        guard !Task.isCancelled, self.generation == generation, isActive, !isPaused else { return }

        let fingerprint = LiveFrameDiff.fingerprint(of: captured.image)
        if !forceNextScan, let prev = lastFingerprint, let next = fingerprint, !LiveFrameDiff.hasChanged(prev, next) {
            // Frame is unchanged; if a watched window moved, simply reposition the existing overlay without re-OCR.
            if let snapshot = lastSnapshot, snapshot.frame != captured.frame {
                let moved = RenderedSnapshot(
                    image: snapshot.image, scale: snapshot.scale, frame: captured.frame,
                    coversDisplay: snapshot.coversDisplay, lines: snapshot.lines, units: snapshot.units,
                    translations: snapshot.translations, language: snapshot.language
                )
                lastSnapshot = moved
                await renderSnapshot(moved, generation: generation)
            }
            return
        }

        // Visual content changed: wait briefly for scroll/page transition to settle before running OCR.
        var working = captured
        var workingFingerprint = fingerprint
        if !forceNextScan, lastFingerprint != nil {
            liveOverlay.clear()
            do {
                try await Task.sleep(for: Self.settleDelay)
            } catch {
                return
            }
            guard !Task.isCancelled, self.generation == generation, isActive, !isPaused else { return }
            if let settled = await captureScope(scope) {
                let settledFP = LiveFrameDiff.fingerprint(of: settled.image)
                if let firstFP = workingFingerprint, let secondFP = settledFP, LiveFrameDiff.hasChanged(firstFP, secondFP) {
                    // Still actively scrolling: save latest fingerprint and wait for next poll cycle.
                    lastFingerprint = secondFP
                    return
                }
                working = settled
                workingFingerprint = settledFP
            }
        }

        forceNextScan = false
        lastFingerprint = workingFingerprint
        setStatus(.translating)

        let pipeline = VisionPipeline(options: VisionPipeline.Options.configured(settings.ocrLanguages))
        guard let lines = try? await pipeline.recognize(working.image).lines else {
            setStatus(.watching)
            return
        }
        guard !Task.isCancelled, self.generation == generation, isActive, !isPaused else { return }

        let units = TranslationUnits.group(lines, image: working.image, includeVertical: true)
        guard !units.isEmpty else {
            lastSnapshot = nil
            liveOverlay.clear()
            setStatus(.noText)
            return
        }

        let targetIdentifier = settings.translationTarget
        let target: Locale.Language? = targetIdentifier.isEmpty ? nil : Locale.Language(identifier: targetIdentifier)
        let cloud = cloudTranslation?()
        let modelKey = cloud?.model.id.uuidString ?? "local"
        let cacheTargetKey = targetIdentifier.isEmpty ? "auto" : targetIdentifier

        // Fulfill hits from cache, translate only misses.
        var translations: [Int: String] = [:]
        var missUnits: [TranslationUnit] = []
        var missOriginalIndices: [Int] = []
        for index in units.indices where units[index].skip == nil {
            if let cached = cache.lookup(text: units[index].text, target: cacheTargetKey, model: modelKey) {
                translations[index] = cached
            } else {
                missUnits.append(units[index])
                missOriginalIndices.append(index)
            }
        }

        var resolvedLanguage = target ?? Translator.preferredLanguages().first ?? Locale.Language(languageCode: .english)
        var needsDownload = false

        if !missUnits.isEmpty {
            do {
                let outcome = try await translateUnits(missUnits, to: target, cloud: cloud)
                guard !Task.isCancelled, self.generation == generation, isActive, !isPaused else { return }
                resolvedLanguage = outcome.target
                needsDownload = !outcome.needsDownload.isEmpty && outcome.translations.isEmpty
                for (missOffset, translated) in outcome.translations {
                    let originalIndex = missOriginalIndices[missOffset]
                    translations[originalIndex] = translated
                    cache.store(translated, for: units[originalIndex].text, target: cacheTargetKey, model: modelKey)
                }
            } catch {
                guard !Task.isCancelled else { return }
                Log.capture.error("Live Translate failed: \(String(describing: error), privacy: .public)")
                setStatus(.watching)
                return
            }
        }

        guard !translations.isEmpty else {
            lastSnapshot = nil
            liveOverlay.clear()
            setStatus(needsDownload ? .needsDownload : .noText)
            return
        }

        let scale = working.frame.width > 0 ? CGFloat(working.image.width) / working.frame.width : 1
        let snapshot = RenderedSnapshot(
            image: working.image,
            scale: scale,
            frame: working.frame,
            coversDisplay: scope.coversDisplay,
            lines: lines,
            units: units,
            translations: translations,
            language: resolvedLanguage
        )
        lastSnapshot = snapshot
        await renderSnapshot(snapshot, generation: generation)
        setStatus(needsDownload ? .needsDownload : .watching)
    }

    private func renderSnapshot(_ snapshot: RenderedSnapshot, generation: Int) async {
        let placement: LiveTranslationOverlayRenderer.Placement = switch settings.liveTranslationPlacement {
        case .replace: .replace
        case .beside: .beside
        }
        guard let rendered = await LiveTranslationOverlayRenderer.render(
            snapshot.image,
            lines: snapshot.lines,
            units: snapshot.units,
            translations: snapshot.translations,
            language: snapshot.language,
            placement: placement,
            scale: snapshot.scale
        ) else { return }
        guard !Task.isCancelled, self.generation == generation, isActive, !isPaused else { return }
        liveOverlay.show(rendered, scale: snapshot.scale, over: snapshot.frame, coversDisplay: snapshot.coversDisplay)
        notifyRecordingVisibilityIfChanged()
    }

    private func captureScope(_ scope: Scope) async -> (image: CGImage, frame: CGRect)? {
        do {
            switch scope {
            case .display(let display):
                let frame = try await capturer.captureDisplay(display, dynamicRange: .sdr, showsCursor: false)
                return (frame.image, display.frame)
            case .area(let rect, let display):
                let frame = try await capturer.captureRegion(rect, on: display, dynamicRange: .sdr, showsCursor: false)
                return (frame.image, rect)
            case .window(let target):
                let frame = try await capturer.captureWindow(target, shadow: false, layout: displays.layout, showsCursor: false)
                return (frame.image, frame.frame)
            }
        } catch {
            if case CaptureError.windowNotFound = error {
                notice.show(String(localized: "Watched window closed. Live Translate stopped."), near: NSEvent.mouseLocation)
                stop()
            }
            return nil
        }
    }

    private func translateUnits(
        _ units: [TranslationUnit],
        to target: Locale.Language?,
        cloud: (model: CloudModel, translate: Translator.Cloud)?
    ) async throws -> Translator.Outcome {
        if let cloud {
            do {
                return try await translator.translate(units, to: target, with: cloud.translate)
            } catch let error where !(error is CancellationError) && !Task.isCancelled {
                Log.capture.error("Live Translate cloud failed, falling back to on-device: \(String(describing: error), privacy: .public)")
                return try await translator.translate(units, to: target)
            }
        }
        return try await translator.translate(units, to: target)
    }

    // MARK: Toolbar & Visibility Sync

    private func showToolbar() {
        let area = scope?.fallbackFrame ?? displays.layout.pointerDisplay?.frame ?? .zero
        toolbar.show(state: currentToolbarState(), near: area, displays: displays.layout.displays.map(\.frame))
    }

    private func updateToolbar() {
        toolbar.update(currentToolbarState())
    }

    private func setStatus(_ newStatus: LiveTranslationToolbar.Status) {
        guard status != newStatus else { return }
        status = newStatus
        updateToolbar()
    }

    private func currentToolbarState() -> LiveTranslationToolbar.State {
        let targetID = settings.translationTarget
        let targetTitle: String
        if targetID.isEmpty {
            targetTitle = ""
        } else if let match = availableLanguages.first(where: { $0.id == targetID }) {
            targetTitle = match.name
        } else {
            targetTitle = Translator.name(of: Locale.Language(identifier: targetID))
        }
        return LiveTranslationToolbar.State(
            status: status,
            placement: settings.liveTranslationPlacement,
            scope: scope?.toolbarChoice ?? .wholeScreen,
            targetLanguageID: targetID,
            targetLanguageTitle: targetTitle,
            appearsInRecordings: settings.liveTranslationAppearsInRecordings,
            availableLanguages: availableLanguages
        )
    }

    private func loadAvailableLanguagesIfNeeded() {
        guard availableLanguages.isEmpty else { return }
        Task { [weak self] in
            let targets = await Translator.targets()
            let mapped = targets.map { (id: Translator.identifier(of: $0), name: Translator.name(of: $0)) }
            guard let self else { return }
            self.availableLanguages = mapped
            if self.isActive {
                self.updateToolbar()
            }
        }
    }

    private func notifyRecordingVisibilityIfChanged() {
        let current = overlayWindowIDForRecording
        guard current != lastOverlayWindowID else { return }
        lastOverlayWindowID = current
        onRecordingVisibilityChanged?()
    }
}
