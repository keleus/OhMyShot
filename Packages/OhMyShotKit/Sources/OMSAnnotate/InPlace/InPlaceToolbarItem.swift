import Foundation
import OMSCore

/// A tool or action on the in-place annotation toolbar, as Settings › Capture › All-In-One › Customize Toolbar… lists
/// it: its name there (`rawValue`, stable across versions), its title, and its symbol. In their own order, the
/// toolbar's until another is chosen.
public enum InPlaceToolbarItem: String, CaseIterable, Sendable {
    case select
    case arrow
    case line
    case rectangle
    case ellipse
    case pen
    case highlighter
    case highlightBox
    case text
    case counter
    case redact
    case spotlight
    case magnifier
    case undo
    case redo
    case openInEditor
    case save
    case pin
    case upload
    case copyAndClose
    case cancel
    case copy

    /// Left out until chosen: Copy & Close, so an uncustomized toolbar stays as it was.
    public var isHiddenByDefault: Bool { self == .copyAndClose }

    /// The drawing tool this item picks; nil for actions.
    public var annotationTool: AnnotationTool? {
        switch self {
        case .select: .select
        case .arrow: .arrow
        case .line: .line
        case .rectangle: .rectangle
        case .ellipse: .ellipse
        case .pen: .pen
        case .highlighter: .highlighter
        case .highlightBox: .highlightBox
        case .text: .text
        case .counter: .counter
        case .redact: .redact
        case .spotlight: .spotlight
        case .magnifier: .magnifier
        case .undo, .redo, .openInEditor, .save, .pin, .upload, .copyAndClose, .cancel, .copy: nil
        }
    }

    /// The finishing or history action this item triggers; nil for drawing tools.
    var action: InPlaceToolbar.Action? {
        switch self {
        case .undo: .undo
        case .redo: .redo
        case .openInEditor: .openInEditor
        case .save: .save
        case .pin: .pin
        case .upload: .upload
        case .copyAndClose: .copyAndClose
        case .cancel: .cancel
        case .copy: .copy
        default: nil
        }
    }

    /// Its localized name in Customize Toolbar…, hover tags, and VoiceOver.
    public var title: String {
        if let tool = annotationTool { return tool.name }
        switch self {
        case .undo: return String(localized: "Undo", bundle: .module)
        case .redo: return String(localized: "Redo", bundle: .module)
        case .openInEditor: return String(localized: "Open in Editor", bundle: .module)
        case .save: return String(localized: "Save", bundle: .module)
        case .pin: return String(localized: "Pin to Screen", bundle: .module)
        case .upload: return String(localized: "Upload", bundle: .module)
        case .copyAndClose: return String(localized: "Copy & Close", bundle: .module)
        case .cancel: return String(localized: "Cancel", bundle: .module)
        case .copy: return String(localized: "Copy", bundle: .module)
        default: return rawValue
        }
    }

    /// Its SF Symbol name.
    public var systemImage: String {
        if let tool = annotationTool { return tool.symbol }
        switch self {
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        case .openInEditor: return "arrow.up.forward.square"
        case .save: return "square.and.arrow.down"
        case .pin: return "pin"
        case .upload: return "icloud.and.arrow.up"
        case .copyAndClose: return "arrow.right.doc.on.clipboard"
        case .cancel: return "xmark"
        case .copy: return "checkmark"
        default: return "square.dashed"
        }
    }

    /// Visual divider groups, matching the default in-place toolbar's sections.
    enum Group {
        case select
        case draw
        case words
        case hideShow
        case history
        case finish
    }

    var group: Group {
        switch self {
        case .select: .select
        case .arrow, .line, .rectangle, .ellipse, .pen, .highlighter, .highlightBox: .draw
        case .text, .counter: .words
        case .redact, .spotlight, .magnifier: .hideShow
        case .undo, .redo: .history
        case .openInEditor, .save, .pin, .upload, .copyAndClose, .cancel, .copy: .finish
        }
    }

    /// The items shown directly on the toolbar, in `layout`'s order, grouped into runs separated by dividers.
    static func runs(in layout: ItemLayout, offersPin: Bool, offersUpload: Bool, offersCopyAndClose: Bool) -> [[InPlaceToolbarItem]] {
        var runs: [[InPlaceToolbarItem]] = []
        for item in layout.arranged(allCases, id: \.rawValue, hiddenByDefault: \.isHiddenByDefault)
        where isAvailable(item, offersPin: offersPin, offersUpload: offersUpload, offersCopyAndClose: offersCopyAndClose) {
            if let last = runs.last?.last, last.group == item.group {
                runs[runs.count - 1].append(item)
            } else {
                runs.append([item])
            }
        }
        return runs
    }

    /// The items collapsed into the toolbar's More menu, in `layout`'s order.
    static func menuItems(in layout: ItemLayout, offersPin: Bool, offersUpload: Bool, offersCopyAndClose: Bool) -> [InPlaceToolbarItem] {
        layout.arrangedInMenu(allCases, id: \.rawValue, hiddenByDefault: \.isHiddenByDefault)
            .filter { isAvailable($0, offersPin: offersPin, offersUpload: offersUpload, offersCopyAndClose: offersCopyAndClose) }
    }

    private static func isAvailable(
        _ item: InPlaceToolbarItem, offersPin: Bool, offersUpload: Bool, offersCopyAndClose: Bool
    ) -> Bool {
        switch item {
        case .pin: offersPin
        case .upload: offersUpload
        case .copyAndClose: offersCopyAndClose
        default: true
        }
    }
}
