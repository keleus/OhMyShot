import Foundation
import OMSCore

/// A button of the toolbar under All-In-One's area, as Settings › Capture › All-In-One › Customize Toolbar… lists it: its
/// name there (`rawValue`, the same from version to version), its title, and its symbol. In their own order, the
/// toolbar's until another is chosen.
public enum AllInOneToolbarItem: String, CaseIterable, Sendable {
    case capture
    case copy
    case copyAndClose
    case copyWithoutHistory
    case save
    case markUp
    case pin
    case upload
    case selfTimer
    case text
    case translate
    case color
    case scroll
    case record
    /// Area width and height pixel fields, aspect ratio lock chip, and Cancel button.
    case areaSize
    case aspectRatio
    case cancel
    /// Direct in-place annotation tools that enter in-place annotation with the chosen tool already in hand.
    case annotateArrow
    case annotateLine
    case annotateRectangle
    case annotateEllipse
    case annotatePen
    case annotateHighlighter
    case annotateHighlightBox
    case annotateText
    case annotateCounter
    case annotateRedact
    case annotateSpotlight
    case annotateMagnifier

    /// All direct annotation tools offered on All-In-One's under-area toolbar.
    public static let annotationItems: [AllInOneToolbarItem] = [
        .annotateArrow, .annotateLine, .annotateRectangle, .annotateEllipse, .annotatePen, .annotateHighlighter,
        .annotateHighlightBox, .annotateText, .annotateCounter, .annotateRedact, .annotateSpotlight, .annotateMagnifier,
    ]

    /// The `AnnotationTool.rawValue` this item activates when entering in-place annotation; nil for non-annotation items.
    public var annotationToolRawValue: String? {
        switch self {
        case .annotateArrow: "arrow"
        case .annotateLine: "line"
        case .annotateRectangle: "rectangle"
        case .annotateEllipse: "ellipse"
        case .annotatePen: "pen"
        case .annotateHighlighter: "highlighter"
        case .annotateHighlightBox: "highlightBox"
        case .annotateText: "text"
        case .annotateCounter: "counter"
        case .annotateRedact: "redact"
        case .annotateSpotlight: "spotlight"
        case .annotateMagnifier: "magnifier"
        default: nil
        }
    }

    /// Left out until chosen: Copy & Close, Copy Without History, and the direct annotation tools, so a toolbar nobody customized stays as it was.
    public var isHiddenByDefault: Bool {
        self == .copyAndClose || self == .copyWithoutHistory || annotationToolRawValue != nil
    }

    /// Its name: its button's VoiceOver label (Capture's title), and its row in Customize Toolbar….
    public var title: String {
        switch self {
        case .capture: String(localized: "Capture", bundle: .module)
        case .copy: String(localized: "Copy", bundle: .module)
        case .copyAndClose: String(localized: "Copy & Close", bundle: .module)
        case .copyWithoutHistory: String(localized: "Copy Without History", bundle: .module)
        case .save: String(localized: "Save", bundle: .module)
        case .markUp: String(localized: "Mark Up", bundle: .module)
        case .pin: String(localized: "Pin", bundle: .module)
        case .upload: String(localized: "Upload", bundle: .module)
        case .selfTimer: String(localized: "Self-Timer", bundle: .module)
        case .text: String(localized: "Capture Text", bundle: .module)
        case .translate: String(localized: "Translate", bundle: .module)
        case .color: String(localized: "Pick Color", bundle: .module)
        case .scroll: String(localized: "Scrolling Capture", bundle: .module)
        case .record: String(localized: "Record", bundle: .module)
        case .areaSize: String(localized: "Area Size", bundle: .module)
        case .aspectRatio: String(localized: "Aspect Ratio", bundle: .module)
        case .cancel: String(localized: "Cancel", bundle: .module)
        case .annotateArrow: String(localized: "Arrow", bundle: .module)
        case .annotateLine: String(localized: "Line", bundle: .module)
        case .annotateRectangle: String(localized: "Rectangle", bundle: .module)
        case .annotateEllipse: String(localized: "Ellipse", bundle: .module)
        case .annotatePen: String(localized: "Pen", bundle: .module)
        case .annotateHighlighter: String(localized: "Highlighter", bundle: .module)
        case .annotateHighlightBox: String(localized: "Highlight Box", bundle: .module)
        case .annotateText: String(localized: "Text", bundle: .module)
        case .annotateCounter: String(localized: "Counter", bundle: .module)
        case .annotateRedact: String(localized: "Redact", bundle: .module)
        case .annotateSpotlight: String(localized: "Spotlight", bundle: .module)
        case .annotateMagnifier: String(localized: "Magnifier", bundle: .module)
        }
    }

    /// Its button's symbol.
    public var systemImage: String {
        switch self {
        case .capture: "camera.viewfinder"
        case .copy: "doc.on.doc"
        case .copyAndClose: "arrow.right.doc.on.clipboard"
        case .copyWithoutHistory: "lock.doc"
        case .save: "square.and.arrow.down"
        case .markUp: "pencil.and.scribble"
        case .pin: "pin"
        case .upload: "icloud.and.arrow.up"
        case .selfTimer: "timer"
        case .text: "text.viewfinder"
        case .translate: "translate"
        case .color: "eyedropper"
        case .scroll: "arrow.up.and.down.text.horizontal"
        case .record: "record.circle"
        case .areaSize: "arrow.up.left.and.arrow.down.right"
        case .aspectRatio: "aspectratio"
        case .cancel: "xmark"
        case .annotateArrow: "arrow.up.right"
        case .annotateLine: "line.diagonal"
        case .annotateRectangle: "rectangle"
        case .annotateEllipse: "circle"
        case .annotatePen: "scribble.variable"
        case .annotateHighlighter: "highlighter"
        case .annotateHighlightBox: "rectangle.inset.filled"
        case .annotateText: "textformat"
        case .annotateCounter: "1.circle"
        case .annotateRedact: "checkerboard.rectangle"
        case .annotateSpotlight: "circle.dashed.inset.filled"
        case .annotateMagnifier: "plus.magnifyingglass"
        }
    }

    /// What its button does, and its key, as its tooltip says. `showsCopy`: Settings leave copying to Copy; when they copy
    /// every capture, Capture copies too, and says so.
    func help(showsCopy: Bool) -> String {
        switch self {
        case .capture:
            showsCopy
                ? String(localized: "Capture the area (Return)", bundle: .module)
                : String(localized: "Capture and copy the area (Return or ⌘C)", bundle: .module)
        case .copy: String(localized: "Capture and copy (⌘C)", bundle: .module)
        case .copyAndClose: String(localized: "Capture and copy, without a Quick Access card (⇧⌘C)", bundle: .module)
        case .copyWithoutHistory: String(localized: "Copy just the image this time. Skip history, saving and uploading.", bundle: .module)
        case .save: String(localized: "Capture and save to the export folder (⌘S)", bundle: .module)
        case .markUp: String(localized: "Mark up the area in place (E) · ⌘E opens in editor", bundle: .module)
        case .pin: String(localized: "Capture and pin to the screen (P)", bundle: .module)
        case .upload: String(localized: "Capture and upload (U)", bundle: .module)
        case .selfTimer: String(localized: "Capture after a delay (D)", bundle: .module)
        case .text: String(localized: "Copy the text in the area (O)", bundle: .module)
        case .translate: String(localized: "Translate the text in the area (T)", bundle: .module)
        case .color: String(localized: "Pick a color from the screen (C)", bundle: .module)
        case .scroll: String(localized: "Capture the area as it scrolls (S)", bundle: .module)
        case .record: String(localized: "Record the area (R)", bundle: .module)
        case .areaSize: String(localized: "Width and height in pixels (Tab)", bundle: .module)
        case .aspectRatio: String(localized: "Keep a shape while resizing", bundle: .module)
        case .cancel: String(localized: "Cancel (Esc)", bundle: .module)
        case .annotateArrow, .annotateLine, .annotateRectangle, .annotateEllipse, .annotatePen, .annotateHighlighter,
             .annotateHighlightBox, .annotateText, .annotateCounter, .annotateRedact, .annotateSpotlight, .annotateMagnifier:
            String(localized: "Mark up in place with \(title)", bundle: .module)
        }
    }

    /// What its button takes the area for; none for the Self-Timer, whose menu chooses the delay first.
    var choice: AllInOneChoice? {
        if let tool = annotationToolRawValue { return .markUpTool(tool) }
        switch self {
        case .capture: return .screenshot(nil)
        case .copy: return .screenshot(.copy)
        case .copyAndClose: return .copyAndClose
        case .copyWithoutHistory: return .copyWithoutHistory
        case .save: return .screenshot(.save)
        case .markUp: return .markUp
        case .pin: return .screenshot(.pin)
        case .upload: return .screenshot(.upload)
        case .selfTimer: return nil
        case .text: return .text
        case .translate: return .translate
        case .color: return .color
        case .scroll: return .scroll
        case .record: return .record
        default: return nil
        }
    }

    /// The toolbar's groups, each set apart from the next by a divider.
    enum Group {
        /// Capture alone.
        case capture
        /// Capture and copy, close, save, mark up, pin, or upload.
        case captureAnd
        /// Direct in-place annotation tools.
        case annotate
        /// The other ways to take the area: after a delay, its text, a color in it, scrolling, a recording.
        case otherWays
        /// Area dimensions and aspect ratio lock.
        case sizing
        /// Cancel button.
        case cancel
    }

    var group: Group {
        if annotationToolRawValue != nil { return .annotate }
        switch self {
        case .capture: return .capture
        case .copy, .copyAndClose, .copyWithoutHistory, .save, .markUp, .pin, .upload: return .captureAnd
        case .selfTimer, .text, .translate, .color, .scroll, .record: return .otherWays
        case .areaSize, .aspectRatio: return .sizing
        case .cancel: return .cancel
        default: return .annotate
        }
    }

    /// The buttons the toolbar shows directly on the bar, in `layout`'s order, as runs of neighbours of one group, each
    /// run set apart from the next by a divider; in their own order the toolbar reads as it always has. Copy shows only
    /// while `showsCopy`, Upload only while `offersUpload` (a destination is set up).
    static func runs(in layout: ItemLayout, offersUpload: Bool, showsCopy: Bool) -> [[AllInOneToolbarItem]] {
        var runs: [[AllInOneToolbarItem]] = []
        for item in layout.arranged(allCases, id: \.rawValue, hiddenByDefault: \.isHiddenByDefault)
        where isAvailable(item, offersUpload: offersUpload, showsCopy: showsCopy) {
            if let last = runs.last?.last, last.group == item.group {
                runs[runs.count - 1].append(item)
            } else {
                runs.append([item])
            }
        }
        return runs
    }

    /// The items tucked into the bar's secondary More menu, in `layout`'s order.
    static func menuItems(in layout: ItemLayout, offersUpload: Bool, showsCopy: Bool) -> [AllInOneToolbarItem] {
        layout.arrangedInMenu(allCases, id: \.rawValue, hiddenByDefault: \.isHiddenByDefault)
            .filter { isAvailable($0, offersUpload: offersUpload, showsCopy: showsCopy) }
    }

    private static func isAvailable(_ item: AllInOneToolbarItem, offersUpload: Bool, showsCopy: Bool) -> Bool {
        (item != .copy || showsCopy) && (item != .upload || offersUpload)
    }
}
