import AppKit
import OMSCore
import OMSDesign

/// The toolbar of in-place annotation: a small glass capsule beside the selection, in the manner of the
/// All-In-One bar, holding the drawing tools, Undo and Redo, and what to do with the marked selection.
///
/// Glass because it is small, with an opaque window-colored backing inside so the frozen screen never
/// shows through its symbols; a solid capsule with Reduce Transparency.
final class InPlaceToolbar: NSView {
    enum Action: CaseIterable {
        case undo
        case redo
        case background
        case openInEditor
        case save
        case pin
        case upload
        case copyAndClose
        case cancel
        case copy
    }

    var onTool: ((AnnotationTool) -> Void)?
    /// Double-clicking a single-shot tool chip locks or unlocks it so it stays in hand across marks.
    var onLockTool: ((AnnotationTool) -> Void)?
    var onAction: ((Action) -> Void)?
    /// The keys the chips' tags name, as Settings › Shortcuts has them.
    var shortcuts: EditorShortcuts = .shared {
        didSet { showKeys() }
    }
    /// Whether Settings keep tools in hand, so that the tags offer no double-click to keep one.
    var toolPreferences: EditorToolPreferences = .shared {
        didSet { showKeys() }
    }

    /// The rail's tools that in-place annotation offers, grouped and ordered as the editor's rail has them:
    /// pointing, drawing, words and numbers, hiding and showing. The picture's own group drops out.
    static let toolGroups: [[AnnotationTool]] = ToolRail.groups.map { $0.filter(\.isOfferedInPlace) }.filter { !$0.isEmpty }

    static let height: CGFloat = 42
    private static let inset: CGFloat = 6
    private static let chip: CGFloat = 30

    private var container = NSView()
    private let backing = NSView()
    private let stack = NSStackView()
    private var toolChips: [AnnotationTool: RailChip] = [:]
    private var actionChips: [Action: RailChip] = [:]
    private var itemChips: [InPlaceToolbarItem: RailChip] = [:]
    private var overflowItems: [InPlaceToolbarItem] = []
    private var moreChip: RailChip?
    private var selected: AnnotationTool? = .select
    private var isLocked = false
    private var displayOptions: NSObjectProtocol?
    private var shortcutsChange: NSObjectProtocol?
    private var toolPreferencesChange: NSObjectProtocol?

    private let backgroundName: String?
    var appliesBackground = true {
        didSet { applyAppearance() }
    }
    var offersBackground: Bool {
        get { actionChips[.background]?.isHidden == false }
        set { actionChips[.background]?.isHidden = !newValue }
    }

    var hasSelectChip: Bool { toolChips[.select] != nil }
    /// The actions on the bar, in their order, for tests.
    var shownActions: [Action] {
        stack.arrangedSubviews.compactMap { view in actionChips.first { $0.value === view }?.key }
    }
    /// Every item shown directly on the bar, in order, for tests.
    var shownItems: [InPlaceToolbarItem] {
        stack.arrangedSubviews.compactMap { view in itemChips.first { $0.value === view }?.key }
    }
    /// Every item tucked into the More menu, in order, for tests.
    var shownMenuItems: [InPlaceToolbarItem] { overflowItems }
    var selectedTool: AnnotationTool? { selected }

    var canUndo = false {
        didSet { if canUndo != oldValue { applyAppearance() } }
    }
    var canRedo = false {
        didSet { if canRedo != oldValue { applyAppearance() } }
    }

    /// - Parameters:
    ///   - offersPin: whether Pin is available.
    ///   - offersUpload: whether Upload is available (only while a destination is set up).
    ///   - offersCopyAndClose: whether Copy & Close is available.
    ///   - backgroundName: optional screenshot background preset name to toggle for this area.
    ///   - layout: user customization of item order, visibility, and More menu level.
    init(
        offersPin: Bool = false, offersUpload: Bool = false, offersCopyAndClose: Bool = false,
        backgroundName: String? = nil, layout: ItemLayout = ItemLayout()
    ) {
        self.backgroundName = backgroundName
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.borderWidth = 0.5
        layer?.shadowColor = .black
        layer?.shadowOpacity = 0.16
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -3)

        stack.orientation = .horizontal
        stack.spacing = 2
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: Self.inset, left: Self.inset, bottom: Self.inset, right: Self.inset)
        let runs = InPlaceToolbarItem.runs(
            in: layout, offersPin: offersPin, offersUpload: offersUpload, offersCopyAndClose: offersCopyAndClose
        )
        var insertedBackground = false
        for run in runs {
            if !stack.arrangedSubviews.isEmpty { addDivider() }
            if backgroundName != nil, !insertedBackground, run.first?.group == .finish {
                stack.addArrangedSubview(makeActionChip(.background))
                insertedBackground = true
            }
            for item in run {
                let chip: RailChip
                if let tool = item.annotationTool {
                    chip = makeToolChip(tool)
                } else if let action = item.action {
                    chip = makeActionChip(action)
                } else {
                    continue
                }
                itemChips[item] = chip
                stack.addArrangedSubview(chip)
            }
        }
        if backgroundName != nil, !insertedBackground {
            if !stack.arrangedSubviews.isEmpty { addDivider() }
            stack.addArrangedSubview(makeActionChip(.background))
        }
        overflowItems = InPlaceToolbarItem.menuItems(
            in: layout, offersPin: offersPin, offersUpload: offersUpload, offersCopyAndClose: offersCopyAndClose
        )
        if !overflowItems.isEmpty {
            if !stack.arrangedSubviews.isEmpty { addDivider() }
            let more = makeChip(
                symbol: "ellipsis",
                name: String(localized: "More tools", bundle: .module),
                help: String(localized: "More tools", bundle: .module)
            )
            more.setButtonType(.momentaryChange)
            moreChip = more
            stack.addArrangedSubview(more)
        }
        backing.wantsLayer = true
        installContainer()
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel(String(localized: "Mark Up", bundle: .module))
        applyAppearance()
        shortcutsChange = NotificationCenter.default.addObserver(forName: EditorShortcuts.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.showKeys() }
        }
        toolPreferencesChange = NotificationCenter.default.addObserver(forName: EditorToolPreferences.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.showKeys() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    isolated deinit {
        if let displayOptions { NSWorkspace.shared.notificationCenter.removeObserver(displayOptions) }
        if let shortcutsChange { NotificationCenter.default.removeObserver(shortcutsChange) }
        if let toolPreferencesChange { NotificationCenter.default.removeObserver(toolPreferencesChange) }
    }

    override var fittingSize: NSSize {
        CGSize(width: stack.fittingSize.width, height: Self.height)
    }

    /// Glass, or a solid capsule with Reduce Transparency; swapped when the setting changes.
    private func installContainer() {
        let wantsSolid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let isSolid = !GlassSurface.isGlass(container) && container.superview != nil
        guard container.superview == nil || wantsSolid != isSolid else { return }
        container.removeFromSuperview()
        stack.removeFromSuperview()
        backing.removeFromSuperview()
        container = GlassSurface.makeContainer(reduceTransparency: wantsSolid)
        GlassSurface.install(content: stack, backing: backing, in: container)
        addSubview(container, positioned: .below, relativeTo: nil)
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let displayOptions { NSWorkspace.shared.notificationCenter.removeObserver(displayOptions) }
        displayOptions = nil
        guard window != nil else { return }
        displayOptions = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.installContainer()
                self?.applyAppearance()
            }
        }
    }

    override func layout() {
        super.layout()
        let radius = bounds.height / 2
        container.frame = bounds
        GlassSurface.layout(container: container, backing: backing, cornerRadius: radius)
        stack.frame = GlassSurface.contentBounds(of: container, backing: backing)
        layer?.cornerRadius = radius
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    /// Marks the tool in hand; nil defaults to `.select` (the selection itself or its marks are adjusted then).
    func select(_ tool: AnnotationTool?, locked: Bool = false) {
        let active = tool ?? .select
        selected = active
        isLocked = locked && active.isPutDownAfterMark
        for (candidate, chip) in toolChips {
            let chipLocked = candidate == active && isLocked
            chip.setAccessibilityValue(chipLocked ? String(localized: "Locked", bundle: .module) : nil)
            if candidate.isPutDownAfterMark {
                let actionName = chipLocked
                    ? String(localized: "Unlock Tool", bundle: .module)
                    : String(localized: "Lock Tool", bundle: .module)
                chip.setAccessibilityCustomActions([NSAccessibilityCustomAction(name: actionName) { [weak self] in
                    self?.onLockTool?(candidate)
                    return true
                }])
            }
        }
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    /// Resolved for this view's appearance, and again when it or the accessibility display options
    /// change. Increase Contrast gives the capsule a firm edge and the chips firmer fills.
    private func applyAppearance() {
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        effectiveAppearance.performAsCurrentDrawingAppearance {
            GlassSurface.setBackgroundColor(NSColor.windowBackgroundColor.cgColor, container: container, backing: backing)
            let dark = effectiveAppearance.isDark
            layer?.borderWidth = contrast ? 1 : 0.5
            layer?.borderColor = contrast ? (dark ? CGColor(gray: 1, alpha: 0.5) : CGColor(gray: 0, alpha: 0.35)) : NSColor.separatorColor.cgColor
            let highlight = Theme.ChipFill.selectedColor(dark: dark, contrast: contrast)
            let hover = Theme.ChipFill.hoverColor(dark: dark, contrast: contrast)
            for (tool, chip) in toolChips {
                let isSelected = tool == selected
                let locked = isSelected && isLocked
                chip.state = isSelected ? .on : .off
                chip.contentTintColor = isSelected ? .controlAccentColor : .labelColor
                chip.layer?.backgroundColor = isSelected ? highlight : chip.isHovered ? hover : .clear
                chip.layer?.borderWidth = locked ? (contrast ? 2 : 1.5) : 0
                chip.layer?.borderColor = locked ? NSColor.controlAccentColor.cgColor : nil
            }
            for (action, chip) in actionChips {
                let enabled = switch action {
                case .undo: canUndo
                case .redo: canRedo
                default: true
                }
                chip.isEnabled = enabled
                if action == .background {
                    chip.state = appliesBackground ? .on : .off
                    chip.contentTintColor = appliesBackground ? .controlAccentColor : .labelColor
                    chip.layer?.backgroundColor = appliesBackground ? highlight : chip.isHovered ? hover : .clear
                    continue
                }
                // Copy is what finishing means here: its check carries the accent.
                chip.contentTintColor = !enabled ? .tertiaryLabelColor : action == .copy ? .controlAccentColor : .labelColor
                chip.layer?.backgroundColor = enabled && chip.isHovered ? hover : .clear
            }
            if let moreChip {
                let hasSelectedOverflowTool = overflowItems.contains { $0.annotationTool == selected && selected != .select }
                moreChip.contentTintColor = hasSelectedOverflowTool ? .controlAccentColor : .labelColor
                moreChip.layer?.backgroundColor = hasSelectedOverflowTool ? highlight : moreChip.isHovered ? hover : .clear
            }
        }
    }

    private func addDivider() {
        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.heightAnchor.constraint(equalToConstant: 18).isActive = true
        if let last = stack.arrangedSubviews.last { stack.setCustomSpacing(6, after: last) }
        stack.addArrangedSubview(divider)
        stack.setCustomSpacing(6, after: divider)
    }

    private func makeToolChip(_ tool: AnnotationTool) -> RailChip {
        let name = tool.name
        let chip = makeChip(
            symbol: tool.symbol, name: name, help: tool.help(key: shortcuts.key(for: tool.shortcut), keepsToolsInHand: toolPreferences.keepsToolsInHand)
        )
        chip.setButtonType(.onOff)
        if tool.isPutDownAfterMark {
            chip.onDoubleClick = { [weak self] in self?.onLockTool?(tool) }
        }
        toolChips[tool] = chip
        return chip
    }

    private func makeActionChip(_ action: Action) -> RailChip {
        let (symbol, name, help): (String, String, String) = switch action {
        case .undo: ("arrow.uturn.backward", String(localized: "Undo", bundle: .module), String(localized: "Undo (⌘Z)", bundle: .module))
        case .redo: ("arrow.uturn.forward", String(localized: "Redo", bundle: .module), String(localized: "Redo (⇧⌘Z)", bundle: .module))
        case .background: (
            "square.on.square", String(localized: "Screenshot background", bundle: .module),
            String(localized: "Apply “\(backgroundName ?? "")” to this screenshot (⇧⌘B)", bundle: .module)
        )
        case .openInEditor: ("arrow.up.forward.square", String(localized: "Open in Editor", bundle: .module), String(localized: "Open in the editor, to zoom, crop, or set a background (⌘E)", bundle: .module))
        case .save: ("square.and.arrow.down", String(localized: "Save", bundle: .module), Self.saveHelp(key: shortcuts.key(for: .save)))
        case .pin: ("pin", String(localized: "Pin to Screen", bundle: .module), String(localized: "Pin over the selection (⇧⌘P)", bundle: .module))
        case .upload: ("icloud.and.arrow.up", String(localized: "Upload", bundle: .module), String(localized: "Upload to the default destination (⇧⌘U)", bundle: .module))
        case .copyAndClose: ("arrow.right.doc.on.clipboard", String(localized: "Copy & Close", bundle: .module), String(localized: "Copy and finish, without a Quick Access card (⇧⌘C)", bundle: .module))
        case .cancel: ("xmark", String(localized: "Cancel", bundle: .module), String(localized: "Cancel (Esc)", bundle: .module))
        case .copy: ("checkmark", String(localized: "Copy", bundle: .module), String(localized: "Copy and finish (Return)", bundle: .module))
        }
        let chip = makeChip(symbol: symbol, name: name, help: help)
        chip.setButtonType(action == .background ? .onOff : .momentaryChange)
        actionChips[action] = chip
        return chip
    }

    /// Save's tag, with the key that saves now.
    static func saveHelp(key: EditorKey?) -> String {
        key.map { String(localized: "Save to the export folder (\($0.displayString))", bundle: .module) }
            ?? String(localized: "Save to the export folder", bundle: .module)
    }

    /// Names in the chips' tags the keys that pick the tools and save now.
    private func showKeys() {
        for (tool, chip) in toolChips {
            chip.toolTip = tool.help(key: shortcuts.key(for: tool.shortcut), keepsToolsInHand: toolPreferences.keepsToolsInHand)
        }
        actionChips[.save]?.toolTip = Self.saveHelp(key: shortcuts.key(for: .save))
    }

    private func makeChip(symbol: String, name: String, help: String) -> RailChip {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        let chip = RailChip(image: image ?? NSImage(), target: self, action: #selector(clicked(_:)))
        chip.onHover = { [weak self] _ in self?.applyAppearance() }
        chip.isBordered = false
        chip.imagePosition = .imageOnly
        chip.contentTintColor = .labelColor
        chip.wantsLayer = true
        chip.layer?.cornerRadius = Self.chip / 2
        chip.toolTip = help
        chip.setAccessibilityLabel(name)
        chip.translatesAutoresizingMaskIntoConstraints = false
        chip.widthAnchor.constraint(equalToConstant: Self.chip).isActive = true
        chip.heightAnchor.constraint(equalToConstant: Self.chip).isActive = true
        return chip
    }

    @objc private func clicked(_ sender: NSButton) {
        if let moreChip, sender === moreChip {
            openMoreMenu(from: moreChip)
        } else if let tool = toolChips.first(where: { $0.value === sender })?.key {
            // The chip toggles itself; the session decides what is in hand.
            applyAppearance()
            onTool?(tool)
        } else if let action = actionChips.first(where: { $0.value === sender })?.key {
            onAction?(action)
        }
    }

    private func openMoreMenu(from button: NSButton) {
        guard !overflowItems.isEmpty else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        var previousGroup: InPlaceToolbarItem.Group?
        for item in overflowItems {
            if let previousGroup, previousGroup != item.group { menu.addItem(.separator()) }
            previousGroup = item.group
            let entry = NSMenuItem(title: item.title, action: #selector(moreItemChosen(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = item.rawValue
            entry.image = NSImage(systemSymbolName: item.systemImage, accessibilityDescription: nil)
            if let tool = item.annotationTool {
                entry.state = tool == selected ? .on : .off
            } else if let action = item.action {
                switch action {
                case .undo: entry.isEnabled = canUndo
                case .redo: entry.isEnabled = canRedo
                default: entry.isEnabled = true
                }
            }
            menu.addItem(entry)
        }
        let window = button.window
        let level = window?.level
        if let window, window.level >= .popUpMenu {
            window.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        }
        let origin = CGPoint(x: 0, y: button.isFlipped ? button.bounds.maxY + 6 : -6)
        menu.popUp(positioning: nil, at: origin, in: button)
        if let window, let level { window.level = level }
    }

    @objc private func moreItemChosen(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let item = InPlaceToolbarItem(rawValue: raw) else { return }
        if let tool = item.annotationTool {
            onTool?(tool)
        } else if let action = item.action {
            onAction?(action)
        }
    }

    #if DEBUG
    /// Presses a chip as a click would, for scripted checks.
    func press(_ action: Action) {
        onAction?(action)
    }

    /// Triggers an item inside the More menu, for tests.
    func debugClickMoreItem(_ item: InPlaceToolbarItem) {
        guard overflowItems.contains(item) else { return }
        if let tool = item.annotationTool {
            onTool?(tool)
        } else if let action = item.action {
            onAction?(action)
        }
    }
    #endif
}
