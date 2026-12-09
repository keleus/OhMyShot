import OMSCore
import SwiftUI

/// All-In-One's customizable bars as Customize Toolbar… lists them, each in its own order: the modes the bar at the
/// foot of the screen shows before an area is chosen (after Auto, Area, Window, and Screen, which always show), the
/// buttons, sizing controls, and direct annotation tools of the bar beside the area, and the tools and actions of the
/// in-place annotation toolbar.
public struct AllInOneToolbarChoices: Sendable {
    public let modes: [LayoutChoice]
    public let actions: [LayoutChoice]
    public let inPlace: [LayoutChoice]

    public init(modes: [LayoutChoice], actions: [LayoutChoice], inPlace: [LayoutChoice] = []) {
        self.modes = modes
        self.actions = actions
        self.inPlace = inPlace
    }
}

/// Settings › Capture › All-In-One › Customize Toolbar…: a visual palette-and-toolbar editor.
/// Available (hidden) tools sit in the candidate palette at the top; the live toolbar preview sits below it, followed
/// by a collapsible More Menu tray for secondary items. Drag items between the palette, the toolbar, and the More menu,
/// or drag within a bar to reorder. Clicking a candidate adds it to the toolbar right away.
struct AllInOneToolbarSheet: View {
    enum Tab: Hashable {
        case actions
        case inPlace
        case modes
    }

    @Bindable var settings: SettingsStore
    let choices: AllInOneToolbarChoices
    @Environment(\.dismiss) private var dismiss

    @State private var tab: Tab = .actions
    @State private var paletteTargeted = false
    @State private var barTargeted = false
    @State private var menuTargeted = false
    @State private var targetedChipID: String?
    @State private var hoveredChipID: String?

    private var isDefault: Bool {
        settings.allInOneToolbar.isDefault
            && settings.allInOneModes.isDefault
            && settings.inPlaceToolbar.isDefault
            && settings.allInOneToolbarPlacement.isDefault
    }

    private var activeChoices: [LayoutChoice] {
        switch tab {
        case .actions: choices.actions
        case .inPlace: choices.inPlace
        case .modes: choices.modes
        }
    }

    private var activeLayout: Binding<ItemLayout> {
        switch tab {
        case .actions: $settings.allInOneToolbar
        case .inPlace: $settings.inPlaceToolbar
        case .modes: $settings.allInOneModes
        }
    }

    private var supportsMoreMenu: Bool {
        tab != .modes
    }

    private var barItems: [LayoutChoice] {
        activeLayout.wrappedValue.arranged(activeChoices, id: \.id, hiddenByDefault: \.hiddenByDefault)
    }

    private var menuItems: [LayoutChoice] {
        guard supportsMoreMenu else { return [] }
        return activeLayout.wrappedValue.arrangedInMenu(activeChoices, id: \.id, hiddenByDefault: \.hiddenByDefault)
    }

    private var hiddenItems: [LayoutChoice] {
        let layout = activeLayout.wrappedValue
        return activeChoices.filter { layout.level(of: $0.id, hiddenByDefault: $0.hiddenByDefault) == .hidden }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            controlsBar
            candidatePaletteSection
            currentToolbarSection
            if supportsMoreMenu {
                moreMenuSection
            }
            tabFootnote
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            footer
        }
        .padding(20)
        .frame(width: 680)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("All-In-One Toolbar", bundle: .module)
                .font(.headline)
            Text("Drag tools from the palette into the toolbar or More menu, drag within a bar to reorder, or drag back to the palette to hide. Click any palette tool to add it right away. Hidden tools keep their keys.", bundle: .module)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var controlsBar: some View {
        HStack(spacing: 12) {
            Picker(selection: $tab) {
                Text("Under the area", bundle: .module).tag(Tab.actions)
                if !choices.inPlace.isEmpty {
                    Text("Mark Up in Place", bundle: .module).tag(Tab.inPlace)
                }
                Text("Before selecting", bundle: .module).tag(Tab.modes)
            } label: {
                Text("Toolbar", bundle: .module)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: 340)

            Spacer()

            HStack(spacing: 6) {
                Text("Position", bundle: .module)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Picker(selection: $settings.allInOneToolbarPlacement.edge) {
                    Text("Below selection", bundle: .module).tag(ToolbarPlacement.Edge.below)
                    Text("Above selection", bundle: .module).tag(ToolbarPlacement.Edge.above)
                } label: {
                    Text("Position", bundle: .module)
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }

            HStack(spacing: 6) {
                Text("Alignment", bundle: .module)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Picker(selection: $settings.allInOneToolbarPlacement.alignment) {
                    Text("Left", bundle: .module).tag(ToolbarPlacement.Alignment.leading)
                    Text("Center", bundle: .module).tag(ToolbarPlacement.Alignment.center)
                    Text("Right", bundle: .module).tag(ToolbarPlacement.Alignment.trailing)
                } label: {
                    Text("Alignment", bundle: .module)
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
        }
    }

    // MARK: - Candidate Palette (Top)

    private var candidatePaletteSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Available Tools", bundle: .module)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("Drag into the toolbar below, or click to add", bundle: .module)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Group {
                if hiddenItems.isEmpty {
                    HStack {
                        Spacer()
                        Text("All tools are placed. Drag any tool here to hide it.", bundle: .module)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .frame(height: 120)
                } else {
                    ScrollView {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 118, maximum: 155), spacing: 8)],
                            alignment: .leading,
                            spacing: 8
                        ) {
                            ForEach(hiddenItems) { item in
                                candidateChip(item)
                            }
                        }
                        .padding(10)
                    }
                    .frame(height: 156)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        paletteTargeted ? Color.accentColor : Color(nsColor: .separatorColor),
                        style: StrokeStyle(lineWidth: paletteTargeted ? 2 : 0.75, dash: paletteTargeted ? [5, 3] : [])
                    )
            )
            .dropDestination(for: String.self) { ids, _ in
                drop(ids, to: .hidden, before: nil)
            } isTargeted: { targeted in
                paletteTargeted = targeted
            }
        }
    }

    private func candidateChip(_ item: LayoutChoice) -> some View {
        HStack(spacing: 6) {
            Image(systemName: item.systemImage ?? "square.dashed")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(verbatim: item.title)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.7), lineWidth: 0.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onTapGesture {
            _ = drop([item.id], to: .bar, before: nil)
        }
        .draggable(item.id)
        .help(item.title)
        .contextMenu {
            Button {
                _ = drop([item.id], to: .bar, before: nil)
            } label: {
                Text("Add to Toolbar", bundle: .module)
            }
            if supportsMoreMenu {
                Button {
                    _ = drop([item.id], to: .menu, before: nil)
                } label: {
                    Text("Add to More Menu", bundle: .module)
                }
            }
        }
        .accessibilityAction(named: Text("Add to Toolbar", bundle: .module)) {
            _ = drop([item.id], to: .bar, before: nil)
        }
    }

    // MARK: - Current Toolbar (Middle)

    private var currentToolbarSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Current Toolbar", bundle: .module)
                    .font(.subheadline.weight(.semibold))
                Text("(\(barItems.count))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Text("Drag chips to reorder, or drag out to hide", bundle: .module)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 4) {
                    if tab == .modes {
                        fixedModePreview
                        Divider()
                            .frame(height: 28)
                            .padding(.horizontal, 4)
                    }
                    if barItems.isEmpty {
                        Text("Drag tools here to place them on the toolbar", bundle: .module)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .frame(height: 52)
                    } else {
                        ForEach(barItems) { item in
                            toolbarChip(item, level: .bar)
                        }
                    }
                    if supportsMoreMenu && !menuItems.isEmpty {
                        Divider()
                            .frame(height: 28)
                            .padding(.horizontal, 4)
                        VStack(spacing: 3) {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(width: 28, height: 22)
                            Text("More", bundle: .module)
                                .font(.system(size: 10))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.secondary)
                        .frame(width: 48, height: 50)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.25))
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(minWidth: 636, alignment: .leading)
            }
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .shadow(color: .black.opacity(0.1), radius: 5, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        barTargeted ? Color.accentColor : Color(nsColor: .separatorColor),
                        lineWidth: barTargeted ? 2 : 0.75
                    )
            )
            .dropDestination(for: String.self) { ids, _ in
                drop(ids, to: .bar, before: nil)
            } isTargeted: { targeted in
                barTargeted = targeted
            }
        }
    }

    private var fixedModePreview: some View {
        HStack(spacing: 4) {
            ForEach(Self.fixedModes, id: \.title) { fixed in
                VStack(spacing: 3) {
                    Image(systemName: fixed.symbol)
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 24, height: 22)
                    Text(verbatim: fixed.title)
                        .font(.system(size: 10))
                        .lineLimit(1)
                }
                .foregroundStyle(.tertiary)
                .frame(width: 48, height: 50)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.18))
                )
            }
        }
    }

    private static var fixedModes: [(symbol: String, title: String)] {
        [
            ("cursorarrow", String(localized: "Auto", bundle: .module)),
            ("rectangle.dashed", String(localized: "Area", bundle: .module)),
            ("macwindow", String(localized: "Window", bundle: .module)),
            ("display", String(localized: "Screen", bundle: .module)),
        ]
    }

    // MARK: - More Menu Tray (Bottom)

    private var moreMenuSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.secondary)
                Text("More Menu", bundle: .module)
                    .font(.subheadline.weight(.semibold))
                Text("(\(menuItems.count))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Text("Collapsed under the ⋯ button on the toolbar", bundle: .module)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 6) {
                    if menuItems.isEmpty {
                        Text("Drag less-used tools here to collapse them into the More menu", bundle: .module)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                    } else {
                        ForEach(menuItems) { item in
                            toolbarChip(item, level: .menu)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(minWidth: 636, alignment: .leading)
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        menuTargeted ? Color.accentColor : Color(nsColor: .separatorColor),
                        style: StrokeStyle(lineWidth: menuTargeted ? 2 : 0.75, dash: menuItems.isEmpty ? [4, 3] : [])
                    )
            )
            .dropDestination(for: String.self) { ids, _ in
                drop(ids, to: .menu, before: nil)
            } isTargeted: { targeted in
                menuTargeted = targeted
            }
        }
    }

    // MARK: - Interactive Chip

    private func toolbarChip(_ item: LayoutChoice, level: ItemLayout.Level) -> some View {
        let isTargeted = targetedChipID == item.id
        let isHovered = hoveredChipID == item.id
        return HStack(spacing: 0) {
            if isTargeted {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 3, height: level == .bar ? 38 : 24)
                    .padding(.trailing, 3)
            }
            ZStack(alignment: .topTrailing) {
                Group {
                    if level == .bar {
                        VStack(spacing: 3) {
                            if item.id == "areaSize" {
                                Text("640×360")
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 3)
                                    .background(
                                        Capsule().fill(Color(nsColor: .quaternaryLabelColor).opacity(0.4))
                                    )
                                    .frame(height: 22)
                            } else {
                                Image(systemName: item.systemImage ?? "square.dashed")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(item.id == "capture" || item.id == "copy" ? Color.accentColor : .primary)
                                    .frame(width: 26, height: 22)
                            }
                            Text(verbatim: item.title)
                                .font(.system(size: 10))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 6)
                        .frame(minWidth: item.id == "areaSize" ? 72 : 56, maxWidth: 84, minHeight: 50, maxHeight: 50)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isHovered ? Color(nsColor: .selectedContentBackgroundColor).opacity(0.14) : Color(nsColor: .controlBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.5)
                        )
                    } else {
                        HStack(spacing: 5) {
                            Image(systemName: item.systemImage ?? "square.dashed")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text(verbatim: item.title)
                                .font(.system(size: 12))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(Color(nsColor: .windowBackgroundColor))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 0.5)
                        )
                    }
                }
                if isHovered {
                    Button {
                        _ = drop([item.id], to: .hidden, before: nil)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
                    }
                    .buttonStyle(.plain)
                    .offset(x: 4, y: -4)
                    .help(String(localized: "Hide", bundle: .module))
                }
            }
            .onHover { inside in
                if inside {
                    hoveredChipID = item.id
                } else if hoveredChipID == item.id {
                    hoveredChipID = nil
                }
            }
            .draggable(item.id)
            .dropDestination(for: String.self) { ids, _ in
                drop(ids, to: level, before: item.id)
            } isTargeted: { targeted in
                if targeted {
                    targetedChipID = item.id
                } else if targetedChipID == item.id {
                    targetedChipID = nil
                }
            }
            .help(item.title)
            .contextMenu {
                if supportsMoreMenu {
                    if level == .bar {
                        Button {
                            _ = drop([item.id], to: .menu, before: nil)
                        } label: {
                            Text("Move to More Menu", bundle: .module)
                        }
                    } else {
                        Button {
                            _ = drop([item.id], to: .bar, before: nil)
                        } label: {
                            Text("Move to Toolbar", bundle: .module)
                        }
                    }
                }
                Button {
                    step(item.id, by: -1)
                } label: {
                    Text("Move Left", bundle: .module)
                }
                Button {
                    step(item.id, by: 1)
                } label: {
                    Text("Move Right", bundle: .module)
                }
                Divider()
                Button(role: .destructive) {
                    _ = drop([item.id], to: .hidden, before: nil)
                } label: {
                    Text("Hide", bundle: .module)
                }
            }
            .accessibilityAction(named: Text("Move Left", bundle: .module)) { step(item.id, by: -1) }
            .accessibilityAction(named: Text("Move Right", bundle: .module)) { step(item.id, by: 1) }
            .accessibilityAction(named: Text("Hide", bundle: .module)) { _ = drop([item.id], to: .hidden, before: nil) }
        }
    }

    // MARK: - Footnote & Footer

    @ViewBuilder
    private var tabFootnote: some View {
        switch tab {
        case .actions:
            Text("Copy shows only while screenshots aren’t copied after capture, and Upload once a destination is set up. Area Size, Aspect Ratio, and Cancel can be freely moved or hidden.", bundle: .module)
        case .inPlace:
            Text("Pin and Upload show when available. Copy & Close copies and finishes without a Quick Access card (⇧⌘C).", bundle: .module)
        case .modes:
            Text("Auto, Area, Window, and Screen always show first before an area is chosen.", bundle: .module)
        }
    }

    private var footer: some View {
        HStack {
            Button {
                settings.allInOneToolbar = ItemLayout()
                settings.inPlaceToolbar = ItemLayout()
                settings.allInOneModes = ItemLayout()
                settings.allInOneToolbarPlacement = .default
            } label: {
                Text("Restore Defaults", bundle: .module)
            }
            .disabled(isDefault)
            Spacer()
            Button {
                dismiss()
            } label: {
                Text("Done", bundle: .module)
            }
            .keyboardShortcut(.defaultAction)
        }
    }

    // MARK: - Layout Mutation Helpers

    private func drop(_ ids: [String], to level: ItemLayout.Level, before beforeID: String?) -> Bool {
        guard let id = ids.first else { return false }
        var layout = activeLayout.wrappedValue
        let changed = Self.moveItem(id, to: level, before: beforeID, in: &layout, choices: activeChoices)
        if changed {
            withAnimation(.easeInOut(duration: 0.15)) {
                activeLayout.wrappedValue = layout
            }
        }
        return changed
    }

    private func step(_ id: String, by delta: Int) {
        var layout = activeLayout.wrappedValue
        if Self.stepItem(id, by: delta, in: &layout, choices: activeChoices) {
            withAnimation(.easeInOut(duration: 0.15)) {
                activeLayout.wrappedValue = layout
            }
        }
    }

    /// Moves `itemID` to `targetLevel` and positions it before `beforeID` (or after it when dragging left-to-right
    /// within the same level, or at the end when `beforeID` is nil).
    @discardableResult
    static func moveItem(
        _ itemID: String,
        to targetLevel: ItemLayout.Level,
        before beforeID: String? = nil,
        in layout: inout ItemLayout,
        choices: [LayoutChoice]
    ) -> Bool {
        guard let choice = choices.first(where: { $0.id == itemID }) else { return false }
        let previousLevel = layout.level(of: itemID, hiddenByDefault: choice.hiddenByDefault)
        var order = layout.arranged(choices, includingHidden: true, id: \.id, hiddenByDefault: \.hiddenByDefault).map(\.id)
        let oldIndex = order.firstIndex(of: itemID)
        let originalTargetIndex = beforeID.flatMap { order.firstIndex(of: $0) }

        layout.setLevel(targetLevel, for: itemID, hiddenByDefault: choice.hiddenByDefault)

        if targetLevel != .hidden {
            order.removeAll { $0 == itemID }
            if let beforeID, beforeID != itemID, let targetIndex = order.firstIndex(of: beforeID) {
                let insertAfter = previousLevel == targetLevel
                    && oldIndex != nil && originalTargetIndex != nil && oldIndex! < originalTargetIndex!
                order.insert(itemID, at: insertAfter ? targetIndex + 1 : targetIndex)
            } else {
                order.append(itemID)
            }
            layout.reorder(order, defaultOrder: choices.map(\.id))
        }
        return true
    }

    /// Shifts `itemID` by `delta` visible slots within its current level (`.bar` or `.menu`).
    @discardableResult
    static func stepItem(
        _ itemID: String,
        by delta: Int,
        in layout: inout ItemLayout,
        choices: [LayoutChoice]
    ) -> Bool {
        guard delta != 0, let choice = choices.first(where: { $0.id == itemID }) else { return false }
        let level = layout.level(of: itemID, hiddenByDefault: choice.hiddenByDefault)
        guard level != .hidden else { return false }
        let siblings = layout.arranged(choices, includingHidden: true, id: \.id, hiddenByDefault: \.hiddenByDefault)
            .filter { layout.level(of: $0.id, hiddenByDefault: $0.hiddenByDefault) == level }
        guard let index = siblings.firstIndex(where: { $0.id == itemID }),
              siblings.indices.contains(index + delta) else { return false }
        return moveItem(itemID, to: level, before: siblings[index + delta].id, in: &layout, choices: choices)
    }

    /// The mark a mode's name has when joining layouts, as some modes share an action's name (Mark Up, Record).
    private static let modeMark = "mode:"

    /// Both bars' layouts as a single combined layout, the modes' names marked.
    static func joined(modes: ItemLayout, actions: ItemLayout) -> ItemLayout {
        ItemLayout(
            order: modes.order.map { modeMark + $0 } + actions.order,
            hidden: Set(modes.hidden.map { modeMark + $0 }).union(actions.hidden),
            shown: Set(modes.shown.map { modeMark + $0 }).union(actions.shown),
            collapsed: Set(modes.collapsed.map { modeMark + $0 }).union(actions.collapsed)
        )
    }

    /// The modes' part of a combined layout, unmarked; its order none while it is their own, `ownOrder`.
    static func modes(of joined: ItemLayout, ownOrder: [String]) -> ItemLayout {
        part(of: joined, ownOrder: ownOrder) { $0.hasPrefix(modeMark) ? String($0.dropFirst(modeMark.count)) : nil }
    }

    /// The actions' part of a combined layout; its order none while it is their own, `ownOrder`.
    static func actions(of joined: ItemLayout, ownOrder: [String]) -> ItemLayout {
        part(of: joined, ownOrder: ownOrder) { $0.hasPrefix(modeMark) ? nil : $0 }
    }

    private static func part(of joined: ItemLayout, ownOrder: [String], name: (String) -> String?) -> ItemLayout {
        var part = ItemLayout(
            hidden: Set(joined.hidden.compactMap(name)),
            shown: Set(joined.shown.compactMap(name)),
            collapsed: Set(joined.collapsed.compactMap(name))
        )
        part.reorder(joined.order.compactMap(name), defaultOrder: ownOrder)
        return part
    }
}
