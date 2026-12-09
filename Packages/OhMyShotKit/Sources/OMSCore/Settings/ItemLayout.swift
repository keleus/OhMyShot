import Foundation

/// Which of a set of items show, at what level (directly on the bar, collapsed into a More menu, or hidden), and in
/// what order, as a Customize sheet in Settings chooses them: the menu bar launcher's tiles, Quick Access card buttons,
/// and All-In-One's and in-place annotation's toolbars. Items go by a name that stays the same from version to version.
/// Left as it is, every item shows on the bar in its own order, except those hidden until chosen.
public struct ItemLayout: Equatable, Sendable {
    /// Where an item stands on a customizable toolbar: directly on the bar, tucked into its More menu, or hidden.
    public enum Level: String, CaseIterable, Hashable, Sendable {
        case bar
        case menu
        case hidden
    }

    /// The items in the order chosen. One not listed, such as an item added since, keeps its own place after them. A name
    /// no item has any longer is passed over.
    public var order: [String]
    /// The items left out. What they do keeps its keys and shortcuts.
    public var hidden: Set<String>
    /// The items hidden until chosen that were chosen for the bar.
    public var shown: Set<String>
    /// The items tucked into the toolbar's secondary More menu rather than shown directly on the bar.
    public var collapsed: Set<String>

    public init(order: [String] = [], hidden: Set<String> = [], shown: Set<String> = [], collapsed: Set<String> = []) {
        self.order = order
        self.hidden = hidden
        self.shown = shown
        self.collapsed = collapsed
    }

    /// Whether nothing was chosen: every item shows as it does by default, in its own order.
    public var isDefault: Bool { order.isEmpty && hidden.isEmpty && shown.isEmpty && collapsed.isEmpty }

    /// Where the item named `name` stands: on the bar, in the More menu, or hidden.
    public func level(of name: String, hiddenByDefault: Bool = false) -> Level {
        if collapsed.contains(name) { return .menu }
        let onBar = hiddenByDefault ? shown.contains(name) : !hidden.contains(name)
        return onBar ? .bar : .hidden
    }

    /// Places the item named `name` on the bar, in the More menu, or hides it, keeping only what differs from its default.
    public mutating func setLevel(_ level: Level, for name: String, hiddenByDefault: Bool = false) {
        hidden.remove(name)
        shown.remove(name)
        collapsed.remove(name)
        switch level {
        case .bar:
            if hiddenByDefault { shown.insert(name) }
        case .menu:
            collapsed.insert(name)
        case .hidden:
            if !hiddenByDefault { hidden.insert(name) }
        }
    }

    /// Whether the item named `name` shows directly on the bar: unless it was left out or collapsed into the menu, or,
    /// `hiddenByDefault`, once it was chosen for the bar.
    public func shows(_ name: String, hiddenByDefault: Bool = false) -> Bool {
        level(of: name, hiddenByDefault: hiddenByDefault) == .bar
    }

    /// Shows the item named `name` on the bar or leaves it out, keeping only what differs from how it shows by default.
    public mutating func set(_ name: String, shown isShown: Bool, hiddenByDefault: Bool = false) {
        setLevel(isShown ? .bar : .hidden, for: name, hiddenByDefault: hiddenByDefault)
    }

    /// Keeps `names` as the order chosen, or none while it is the items' own, `defaultOrder`.
    public mutating func reorder(_ names: [String], defaultOrder: [String]) {
        order = names == defaultOrder ? [] : names
    }

    /// `items`, given in their own order, in the order chosen, those not on the bar dropped unless `includingHidden`.
    public func arranged<Item>(
        _ items: [Item], includingHidden: Bool = false, id: (Item) -> String, hiddenByDefault: (Item) -> Bool = { _ in false }
    ) -> [Item] {
        ordered(items, id: id)
            .filter { includingHidden || shows(id($0), hiddenByDefault: hiddenByDefault($0)) }
    }

    /// `items`, given in their own order, keeping only those collapsed into the More menu, in the order chosen.
    public func arrangedInMenu<Item>(
        _ items: [Item], id: (Item) -> String, hiddenByDefault: (Item) -> Bool = { _ in false }
    ) -> [Item] {
        ordered(items, id: id)
            .filter { level(of: id($0), hiddenByDefault: hiddenByDefault($0)) == .menu }
    }

    private func ordered<Item>(_ items: [Item], id: (Item) -> String) -> [Item] {
        var rank: [String: Int] = [:]
        for (index, name) in order.enumerated() where rank[name] == nil { rank[name] = index }
        return items.enumerated()
            .sorted { (rank[id($0.element)] ?? Int.max, $0.offset) < (rank[id($1.element)] ?? Int.max, $1.offset) }
            .map(\.element)
    }
}

/// Which tiles the menu bar launcher shows, and in what order (Settings › General › Menu bar › Customize Tiles…): its
/// tiles go by their shortcut's name, and none is hidden until chosen.
public typealias LauncherTileLayout = ItemLayout
