import AppKit
import CoreGraphics
import OMSCore
import Testing
@testable import OMSUI

@MainActor
struct LiveTranslationUITests {
    @Test func overlayShowsClearsAndHidesCleanly() throws {
        let context = CGContext(
            data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let image = try #require(context.makeImage())
        let overlay = LiveTranslationOverlay()
        #expect(!overlay.isShowing)
        #expect(overlay.windowID == nil)

        overlay.show(image, scale: 2, over: CGRect(x: 100, y: 100, width: 400, height: 300), coversDisplay: false)
        #expect(overlay.isShowing)
        #expect(overlay.windowID != nil)

        overlay.clear()
        #expect(overlay.isShowing)

        overlay.hide()
        #expect(!overlay.isShowing)
        #expect(overlay.windowID == nil)
    }

    @Test func toolbarPositionsInsideDisplayAndRespondsToStateUpdates() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = LiveTranslationToolbar.frame(for: CGSize(width: 480, height: 42), near: display, displays: [display])
        #expect(display.contains(frame))
        #expect(frame.maxY < display.maxY - 30)

        let toolbar = LiveTranslationToolbar(actions: .init(
            onChangePlacement: { _ in },
            onSelectScope: { _ in },
            onChangeTargetLanguage: { _ in },
            onToggleAppearsInRecordings: {},
            onTogglePause: {},
            onRefreshNow: {},
            onClose: {}
        ))
        #expect(!toolbar.isShowing)
        let state = LiveTranslationToolbar.State(
            status: .watching,
            placement: .beside,
            scope: .wholeScreen,
            targetLanguageID: "en",
            targetLanguageTitle: "English",
            appearsInRecordings: true
        )
        toolbar.show(state: state, near: display, displays: [display])
        #expect(toolbar.isShowing)
        toolbar.update(LiveTranslationToolbar.State(status: .paused, placement: .replace, scope: .area, appearsInRecordings: false))
        #expect(toolbar.isShowing)
        toolbar.hide()
        #expect(!toolbar.isShowing)
    }
}
