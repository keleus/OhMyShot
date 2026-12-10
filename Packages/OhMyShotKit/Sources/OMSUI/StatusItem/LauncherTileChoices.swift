import Foundation
import OMSCore

/// An item of the menu bar launcher as Customize Menu Bar… lists it: its stable ID, title, and symbol.
public typealias LauncherTileChoice = LayoutChoice

/// All customizable menu bar items in their own default order, grouped by category.
public struct LauncherTileChoices: Sendable {
    public let capture: [LauncherTileChoice]
    public let tools: [LauncherTileChoice]
    public let more: [LauncherTileChoice]
    public let images: [LauncherTileChoice]
    public let app: [LauncherTileChoice]

    public init(
        capture: [LauncherTileChoice],
        tools: [LauncherTileChoice],
        more: [LauncherTileChoice] = [],
        images: [LauncherTileChoice] = [],
        app: [LauncherTileChoice] = []
    ) {
        self.capture = capture
        self.tools = tools
        self.more = more
        self.images = images
        self.app = app
    }

    public func items(for section: MenuBarSection) -> [LauncherTileChoice] {
        switch section {
        case .capture: capture
        case .tools: tools
        case .more: more
        case .imagesAndPins: images
        case .app: app
        }
    }

    public static let none = LauncherTileChoices(capture: [], tools: [])
}
