import CoreGraphics
import Foundation
import Testing
@testable import OMSOCR

struct LiveTranslationTests {
    private func solidImage(width: Int, height: Int, gray: CGFloat, rect: CGRect? = nil, rectGray: CGFloat = 0) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let rect {
            context.setFillColor(CGColor(gray: rectGray, alpha: 1))
            context.fill(rect)
        }
        return context.makeImage()!
    }

    private func alpha(atX x: Int, y: Int, in image: CGImage) -> UInt8 {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        var pixel: [UInt8] = [0, 0, 0, 0]
        let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return pixel[3]
    }

    @Test func verticalSpeechBubbleColumnsGroupRightToLeftWhenEnabled() {
        let lines = [
            // Right bubble, two vertical columns: right column first, left column second.
            OCRLine(text: "今日は", box: CGRect(x: 420, y: 80, width: 28, height: 120), confidence: 1.0, direction: .topToBottom),
            OCRLine(text: "いい天気", box: CGRect(x: 382, y: 86, width: 28, height: 130), confidence: 1.0, direction: .topToBottom),
            // Separate bubble far to the left.
            OCRLine(text: "本当だ", box: CGRect(x: 80, y: 90, width: 28, height: 110), confidence: 1.0, direction: .topToBottom),
        ]

        // Default behavior keeps vertical lines skipped as .vertical.
        let defaultUnits = TranslationUnits.group(lines)
        #expect(defaultUnits.allSatisfy { $0.skip == .vertical })

        // With includeVertical, the two close columns merge right-to-left into one bubble unit.
        let liveUnits = TranslationUnits.group(lines, includeVertical: true)
        #expect(liveUnits.count == 2)
        let texts = Set(liveUnits.map(\.text))
        #expect(texts.contains("今日はいい天気"))
        #expect(texts.contains("本当だ"))
        #expect(liveUnits.allSatisfy { $0.isVertical && $0.skip == nil })
    }

    @Test func frameDiffDetectsStaticVsChangedFrames() throws {
        let base = solidImage(width: 200, height: 120, gray: 1.0)
        let same = solidImage(width: 200, height: 120, gray: 1.0)
        let changed = solidImage(width: 200, height: 120, gray: 1.0, rect: CGRect(x: 20, y: 20, width: 120, height: 60), rectGray: 0.1)

        let fpBase = try #require(LiveFrameDiff.fingerprint(of: base))
        let fpSame = try #require(LiveFrameDiff.fingerprint(of: same))
        let fpChanged = try #require(LiveFrameDiff.fingerprint(of: changed))

        #expect(LiveFrameDiff.meanAbsoluteDifference(fpBase, fpSame) == 0)
        #expect(!LiveFrameDiff.hasChanged(fpBase, fpSame))
        #expect(LiveFrameDiff.hasChanged(fpBase, fpChanged))
    }

    @Test func translationCacheEvictsLeastRecentlyUsedAndSeparatesTargets() {
        var cache = LiveTranslationCache(capacity: 2)
        cache.store("Hello", for: "こんにちは", target: "en", model: "local")
        cache.store("Goodbye", for: "さようなら", target: "en", model: "local")
        #expect(cache.count == 2)
        // Touch first entry so second becomes LRU.
        #expect(cache.lookup(text: "こんにちは", target: "en", model: "local") == "Hello")
        #expect(cache.lookup(text: "こんにちは", target: "fr", model: "local") == nil)

        cache.store("Thanks", for: "ありがとう", target: "en", model: "local")
        #expect(cache.count == 2)
        #expect(cache.lookup(text: "こんにちは", target: "en", model: "local") == "Hello")
        #expect(cache.lookup(text: "さようなら", target: "en", model: "local") == nil)
        #expect(cache.lookup(text: "ありがとう", target: "en", model: "local") == "Thanks")

        cache.clear()
        #expect(cache.count == 0)
    }

    @Test func besideCalloutPlacementAvoidsSourceAndPriorCallouts() {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let source = CGRect(x: 300, y: 200, width: 120, height: 40)
        let first = LiveTranslationOverlayRenderer.placeCallout(
            size: CGSize(width: 140, height: 34), beside: source, avoiding: [source], in: bounds
        )
        // Right side has plenty of room.
        #expect(first.minX >= source.maxX)
        #expect(first.intersection(source).isEmpty)

        // When right side is blocked by another obstacle, chooses the left side.
        let rightBlocker = CGRect(x: 424, y: 180, width: 200, height: 80)
        let second = LiveTranslationOverlayRenderer.placeCallout(
            size: CGSize(width: 140, height: 34), beside: source, avoiding: [source, rightBlocker], in: bounds
        )
        #expect(second.maxX <= source.minX)
        #expect(second.intersection(source).isEmpty)
        #expect(second.intersection(rightBlocker).isEmpty)
    }

    @Test func rendererProducesTransparentImageInReplaceAndBesideModes() async throws {
        let source = solidImage(width: 600, height: 400, gray: 0.96)
        let lines = [
            OCRLine(text: "今日はいい天気", box: CGRect(x: 400, y: 100, width: 40, height: 140), confidence: 1.0, direction: .topToBottom),
        ]
        let units = TranslationUnits.group(lines, includeVertical: true)
        #expect(units.count == 1)
        let translations = [0: "Nice weather today"]

        let replaced = try #require(await LiveTranslationOverlayRenderer.render(
            source, lines: lines, units: units, translations: translations,
            language: Locale.Language(identifier: "en"), placement: .replace, scale: 1
        ))
        // Untouched top-left corner stays completely transparent.
        #expect(alpha(atX: 10, y: 10, in: replaced) == 0)
        // Inside the replaced bubble is painted opaque.
        #expect(alpha(atX: 420, y: 170, in: replaced) > 200)

        let beside = try #require(await LiveTranslationOverlayRenderer.render(
            source, lines: lines, units: units, translations: translations,
            language: Locale.Language(identifier: "en"), placement: .beside, scale: 1
        ))
        // Untouched corner stays transparent.
        #expect(alpha(atX: 10, y: 10, in: beside) == 0)
        // Original text area stays transparent in Beside mode!
        #expect(alpha(atX: 420, y: 170, in: beside) == 0)
    }
}
