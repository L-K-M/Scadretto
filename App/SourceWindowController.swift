import AppKit
import Carbon.HIToolbox
import ScadrettoCore
import ScadrettoSyntax
import ScadrettoViewport

/// Source editor commands the Edit menu sends to the focused source text view.
@MainActor @objc protocol SourceEditingActions {
    func shiftRight(_ sender: Any?)
    func shiftLeft(_ sender: Any?)
    func commentSelection(_ sender: Any?)
}

struct ConstellationMarker {
    let id: UInt32
    let point: SIMD3<Double>?
    let travel: SIMD3<Double>
    let kind: ConstellationOverlay.Kind
}

final class SourceWindowController: NSWindowController, NSTextViewDelegate, NSSplitViewDelegate, NSToolbarDelegate,
    NSToolbarItemValidation {
    private static let minimumPaneWidths = DocumentWindowLayout.minimumPaneWidths
    nonisolated static let toolbarIdentifier = "ScadrettoWindowToolbar"
    static let wrapsLinesKey = "editorWrapsLines"
    static let fontSizeKey = "editorFontSize"
    static let defaultFontSize: CGFloat = 14
    static let fontSizeRange: ClosedRange<CGFloat> = 8...32

    /// Whether the editor wraps long lines at the pane width instead of
    /// scrolling horizontally. Shared by every window of the document.
    var wrapsLines = false {
        didSet { if wrapsLines != oldValue { applyWrapping() } }
    }

    /// The editor's monospaced point size, shared by every window.
    var fontSize = SourceWindowController.defaultFontSize {
        didSet { if fontSize != oldValue { applyFont() } }
    }

    private static var storedFontSize: CGFloat {
        let stored = UserDefaults.standard.object(forKey: fontSizeKey) as? NSNumber
        let value = stored.map { CGFloat($0.doubleValue) } ?? defaultFontSize
        return min(max(value, fontSizeRange.lowerBound), fontSizeRange.upperBound)
    }

    private weak var sourceDocument: ScadrettoDocument?
    private let editor = SourceTextView(usingTextLayoutManager: false)
    private let scroll = NSScrollView()
    private let split = NSSplitView()
    /// The bottom bar: caret position, the file's encoding and line endings, and its syntax errors.
    private let status = NSStackView()
    private let caretStatus = NSTextField(labelWithString: "")
    private let formatStatus = NSTextField(labelWithString: "")
    private let syntaxStatus = NSButton(title: "", target: nil, action: nil)
    /// Syntax error ranges of the shown revision, in text offsets, for Next Syntax Error.
    private var syntaxErrorRanges: [NSRange] = []
    private var syntaxUnavailable = false
    private var formatCache: (revision: UInt64, text: String)?
    /// Counting characters for the caret column stops here; a longer prefix counts UTF-16 units.
    private static let columnCountLimit = 10_000
    private let parser = SyntaxParser()
    private var parseTask: Task<Void, Never>?
    private var snapshot: SourceSnapshot?
    private var mirroring = false
    private var ruler: LineRuler?
    private var didResetInitialScroll = false
    /// The indentation step of the text at one revision, found when a command first needs it.
    private var indentUnitCache: (revision: UInt64, unit: String)?
    /// Numeric literal ranges of one revision's syntax, found when a scrub first needs them.
    private var numberRangeCache: (revision: UInt64, ranges: [NSRange])?
    /// Syntax colors of one revision, as text runs, and the characters already painted with
    /// them. Painting runs only where the editor shows text keeps each keystroke's main-thread
    /// work to a screenful in any size of file; lines scrolled into view are painted then.
    private var syntaxPaint: (revision: UInt64, runs: [SyntaxRun], painted: IndexSet)?
    private var paintObservers: [any NSObjectProtocol] = []
    /// The first layout gives the panes their starting widths; later ones keep the user's.
    private var didApplyInitialPaneWidths = false
    /// Hidden panes keep no width in the split; these keep the width to show them at again.
    private(set) var isSourceHidden = false
    private(set) var isSidebarHidden = false
    private var sourceWidthWhileHidden: CGFloat?
    private var sidebarWidthWhileHidden: CGFloat?
    private var layoutObservers: [any NSObjectProtocol] = []
    private struct SourceRelationship {
        let scene: UUID
        let token: NSRange
        let socketRect: CGRect
        let tokenRect: CGRect
        let title: String
        let selected: ConstellationMarker
        let baseline: Double
        let markers: [ConstellationMarker]
    }

    private let constellation = ConstellationOverlay(frame: .zero)
    private var relationship: SourceRelationship?
    private var constellationMonitor: Any?
    private var constellationObservers: [any NSObjectProtocol] = []
    private var optionExpanded = false
    private var dragExpanded = false
    private(set) var isConstellationPinned = false
    var canShowConstellation: Bool {
        relationship != nil && previewWorkspace.viewport?.isComparing == false && !isSourceHidden
    }
    let previewWorkspace = PreviewWorkspace()

    var selection: NSRange { editor.selectedRange() }
    /// Whether the source editor has the keyboard, so Edit > Undo means the source history.
    var sourceHasFocus: Bool { window?.firstResponder === editor }

    /// One more than the highest number among the document's other windows, so each title
    /// names a different window in the Window menu.
    private let windowNumber: Int

    init(document: ScadrettoDocument) {
        self.sourceDocument = document
        windowNumber = (document.windowControllers.compactMap { ($0 as? SourceWindowController)?.windowNumber }
            .max() ?? 0) + 1
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: DocumentWindowLayout.contentSize()),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        window.toolbar = makeToolbar()
        window.minSize = DocumentWindowLayout.minimumWindowSize
        DocumentWindowLayout.place(window)
        configureEditor()
        wrapsLines = UserDefaults.standard.bool(forKey: Self.wrapsLinesKey)
        fontSize = Self.storedFontSize
        applyWrapping()
        applyFont()

        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = editor
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        let ruler = LineRuler(scroll: scroll, editor: editor) { [weak self] offset in
            self?.snapshot?.buffer.lineNumber(atUTF16Offset: offset) ?? 1
        }
        scroll.verticalRulerView = ruler
        self.ruler = ruler

        configureStatusBar()
        let content = NSView()
        window.contentView = content
        split.isVertical = true
        split.dividerStyle = .thin
        split.delegate = self
        split.translatesAutoresizingMaskIntoConstraints = false
        for pane in [scroll, previewWorkspace.panel, previewWorkspace.sidebar] {
            split.addArrangedSubview(pane)
        }
        status.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(split)
        content.addSubview(status)
        constellation.translatesAutoresizingMaskIntoConstraints = false
        constellation.isHidden = true
        content.addSubview(constellation)
        NSLayoutConstraint.activate([
            split.topAnchor.constraint(equalTo: content.topAnchor),
            split.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            status.topAnchor.constraint(equalTo: split.bottomAnchor, constant: 5),
            status.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            status.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -12),
            status.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -5),
            constellation.topAnchor.constraint(equalTo: split.topAnchor),
            constellation.leadingAnchor.constraint(equalTo: split.leadingAnchor),
            constellation.trailingAnchor.constraint(equalTo: previewWorkspace.panel.trailingAnchor),
            constellation.bottomAnchor.constraint(equalTo: split.bottomAnchor),
        ])
        let hidden = DocumentWindowLayout.hiddenPanes
        isSourceHidden = hidden.contains(.source)
        isSidebarHidden = hidden.contains(.sidebar)
        scroll.isHidden = isSourceHidden
        previewWorkspace.sidebar.isHidden = isSidebarHidden
        previewWorkspace.sidebar.setConsoleHidden(hidden.contains(.console))
        previewWorkspace.onConsoleShown = { [weak self] in self?.paneVisibilityChanged() }
        window.initialFirstResponder = isSourceHidden ? previewWorkspace.viewport : editor
        window.autorecalculatesKeyViewLoop = true
        window.acceptsMouseMovedEvents = true
        observeScrollingForSyntax()
        previewWorkspace.viewport?.onOverlayGeometryChange = { [weak self] in self?.updateConstellation() }
        observeLayout(of: window)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    private enum ToolbarID {
        static let frameModel = NSToolbarItem.Identifier("Scadretto.FrameModel")
        static let standardViews = NSToolbarItem.Identifier("Scadretto.StandardViews")
        static let orthographic = NSToolbarItem.Identifier("Scadretto.Orthographic")
        static let edges = NSToolbarItem.Identifier("Scadretto.Edges")
        static let axes = NSToolbarItem.Identifier("Scadretto.Axes")
        static let constellation = NSToolbarItem.Identifier("Scadretto.Constellation")
        static let comparison = NSToolbarItem.Identifier("Scadretto.Comparison")
        static let sourcePane = NSToolbarItem.Identifier("Scadretto.SourcePane")
        static let consolePane = NSToolbarItem.Identifier("Scadretto.ConsolePane")
        static let inspectorPane = NSToolbarItem.Identifier("Scadretto.InspectorPane")
        static let evaluatePreview = NSToolbarItem.Identifier("Scadretto.EvaluatePreview")
        static let defaults = [sourcePane, standardViews, frameModel, orthographic, edges, axes, constellation,
                               comparison, .flexibleSpace, evaluatePreview, consolePane, inspectorPane]
        static let allowed = defaults + [.space]
    }

    private func makeToolbar() -> NSToolbar {
        let toolbar = NSToolbar(identifier: Self.toolbarIdentifier)
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.sizeMode = .small
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        return toolbar
    }

    /// A toolbar button that shows or hides a pane. Its tooltip names what a click does.
    private func paneToolbarItem(_ identifier: NSToolbarItem.Identifier, label: String, symbol: String,
                                 action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = label
        item.paletteLabel = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.target = self
        item.action = action
        item.menuFormRepresentation = NSMenuItem(title: label, action: action, keyEquivalent: "")
        item.menuFormRepresentation?.target = self
        _ = validateToolbarItem(item)
        return item
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch identifier {
        case ToolbarID.sourcePane:
            return paneToolbarItem(identifier, label: "Source", symbol: "sidebar.leading",
                                   action: #selector(toggleSourcePane(_:)))
        case ToolbarID.inspectorPane:
            return paneToolbarItem(identifier, label: "Inspector", symbol: "sidebar.trailing",
                                   action: #selector(toggleInspectorPane(_:)))
        case ToolbarID.consolePane:
            return paneToolbarItem(identifier, label: "Console", symbol: "terminal",
                                   action: #selector(toggleConsolePane(_:)))
        case ToolbarID.evaluatePreview:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "Evaluate"
            item.paletteLabel = "Evaluate Preview"
            item.toolTip = "Evaluate Preview"
            item.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Evaluate Preview")
            item.target = sourceDocument
            item.action = #selector(ScadrettoDocument.retryPreview(_:))
            return item
        default:
            break
        }
        guard ToolbarID.allowed.contains(identifier) else { return nil }
        if identifier == ToolbarID.standardViews {
            let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 120, height: 28), pullsDown: false)
            popup.addItem(withTitle: "Standard Views")
            popup.item(at: 0)?.isEnabled = false
            for (index, direction) in ViewportStandardView.allCases.enumerated() {
                popup.addItem(withTitle: direction.rawValue.capitalized)
                popup.lastItem?.tag = index
            }
            popup.target = self
            popup.action = #selector(standardViewSelected(_:))
            popup.setAccessibilityIdentifier("toolbarStandardViews")
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "Standard Views"
            item.paletteLabel = "Standard Views"
            item.view = popup
            return item
        }
        let item = NSToolbarItem(itemIdentifier: identifier)
        let symbol: String
        let label: String
        let action: Selector
        switch identifier {
        case ToolbarID.frameModel:
            symbol = "arrow.up.left.and.arrow.down.right"
            label = "Frame Model"
            action = #selector(ScadrettoDocument.frameModel(_:))
        case ToolbarID.orthographic:
            symbol = "rectangle"
            label = "Orthographic"
            action = #selector(ScadrettoDocument.toggleOrthographic(_:))
        case ToolbarID.edges:
            symbol = "square.grid.3x3"
            label = "Edges"
            action = #selector(ScadrettoDocument.toggleEdges(_:))
        case ToolbarID.axes:
            symbol = "move.3d"
            label = "Axes"
            action = #selector(ScadrettoDocument.toggleAxes(_:))
        case ToolbarID.constellation:
            symbol = "circle.connected"
            label = "Constellation"
            action = #selector(ScadrettoDocument.toggleConstellation(_:))
        case ToolbarID.comparison:
            symbol = "rectangle.split.2x1"
            label = "Compare"
            action = #selector(ScadrettoDocument.toggleComparison(_:))
        default:
            return nil
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.image = image
        item.label = label
        item.paletteLabel = label
        item.title = label
        if [ToolbarID.orthographic, ToolbarID.edges, ToolbarID.axes].contains(identifier) {
            let button = NSButton(image: image ?? NSImage(), target: sourceDocument, action: action)
            button.setButtonType(.toggle)
            button.isBordered = false
            button.imageScaling = .scaleProportionallyUpOrDown
            button.setAccessibilityIdentifier("toolbar\(label)")
            button.setAccessibilityLabel(label)
            item.view = button
        } else {
            item.target = sourceDocument
            item.action = action
            item.isEnabled = true
        }
        return item
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { ToolbarID.allowed }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { ToolbarID.defaults }

    @objc private func standardViewSelected(_ sender: NSPopUpButton) {
        guard let item = sender.selectedItem else { return }
        sourceDocument?.standardView(item)
        sender.selectItem(at: 0)
    }

    override func windowTitle(forDocumentDisplayName displayName: String) -> String {
        windowNumber > 1 ? "\(displayName) (\(windowNumber))" : displayName
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        if constellationMonitor == nil, let window { observeConstellation(in: window) }
        guard !didResetInitialScroll else { return }
        window?.contentView?.layoutSubtreeIfNeeded()
        didResetInitialScroll = true
        resetSourceScroll()
    }

    /// Remembers the size and pane widths the user leaves this window with, for the next window.
    private func observeLayout(of window: NSWindow) {
        let center = NotificationCenter.default
        layoutObservers.append(center.addObserver(
            forName: NSWindow.didEndLiveResizeNotification, object: window, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.rememberLayout() } })
        layoutObservers.append(center.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.rememberLayout()
                self.layoutObservers.forEach(NotificationCenter.default.removeObserver)
                self.layoutObservers.removeAll()
            }
        })
    }

    private func rememberLayout(includingWindow: Bool = true) {
        guard didApplyInitialPaneWidths, let window else { return }
        // A full-screen window's size describes the screen, not a size to open the next one at.
        let size = includingWindow && !window.styleMask.contains(.fullScreen)
            ? window.contentRect(forFrameRect: window.frame).size : nil
        let widths = DocumentWindowLayout.PaneWidths(
            source: isSourceHidden ? sourceWidthWhileHidden ?? 0 : scroll.frame.width,
            sidebar: isSidebarHidden ? sidebarWidthWhileHidden ?? 0 : previewWorkspace.sidebar.frame.width)
        DocumentWindowLayout.remember(contentSize: size, panes: widths, hidden: hiddenPanes)
    }

    private var hiddenPanes: DocumentWindowLayout.HiddenPanes {
        var hidden: DocumentWindowLayout.HiddenPanes = []
        if isSourceHidden { hidden.insert(.source) }
        if isSidebarHidden { hidden.insert(.sidebar) }
        if previewWorkspace.sidebar.isConsoleHidden { hidden.insert(.console) }
        return hidden
    }

    /// The `didResizeSubviewsNotification` key AppKit adds only when the user drags a divider.
    private static let draggedDividerKey = "NSSplitViewDividerIndex"

    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard notification.userInfo?[Self.draggedDividerKey] != nil else { return }
        rememberLayout(includingWindow: false)
    }

    // Keep pane width limits in the split view delegate so Auto Layout cannot undo divider drags.
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat,
                   ofSubviewAt dividerIndex: Int) -> CGFloat {
        proposedMinimumPosition + Self.minimumPaneWidths[dividerIndex]
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat,
                   ofSubviewAt dividerIndex: Int) -> CGFloat {
        proposedMaximumPosition - Self.minimumPaneWidths[dividerIndex + 1]
    }

    // A hidden pane takes its divider with it.
    func splitView(_ splitView: NSSplitView, shouldHideDividerAt dividerIndex: Int) -> Bool {
        dividerIndex == 0 ? isSourceHidden : isSidebarHidden
    }

    func splitView(_ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect,
                   forDrawnRect drawnRect: NSRect, ofDividerAt dividerIndex: Int) -> NSRect {
        // A hidden pane comes back through its command, not by dragging the window's edge.
        if self.splitView(splitView, shouldHideDividerAt: dividerIndex) { return .zero }
        return proposedEffectiveRect.union(drawnRect.insetBy(dx: -3, dy: 0))
    }

    func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) {
        let bounds = splitView.bounds
        let divider = splitView.dividerThickness
        let source = scroll
        let inspector = previewWorkspace.sidebar
        if !didApplyInitialPaneWidths {
            // The starting widths are for every pane shown; a hidden pane keeps its width for later.
            let fullWidth = bounds.width - 2 * divider
            guard fullWidth >= Self.minimumPaneWidths.reduce(0, +) else { return }
            didApplyInitialPaneWidths = true
            let widths = DocumentWindowLayout.initialPaneWidths(forAvailableWidth: fullWidth)
            source.frame.size.width = widths.source
            inspector.frame.size.width = widths.sidebar
            if isSourceHidden { sourceWidthWhileHidden = widths.source }
            if isSidebarHidden { sidebarWidthWhileHidden = widths.sidebar }
        }
        let showsSource = !isSourceHidden
        let showsSidebar = !isSidebarHidden
        let availableWidth = bounds.width - CGFloat([showsSource, showsSidebar].filter { $0 }.count) * divider
        let minimumSource = showsSource ? Self.minimumPaneWidths[0] : 0
        let minimumInspector = showsSidebar ? Self.minimumPaneWidths[2] : 0
        let minimumTotal = minimumSource + Self.minimumPaneWidths[1] + minimumInspector
        guard availableWidth >= minimumTotal else { return }

        let sourceExtra = showsSource ? max(0, source.frame.width - minimumSource) : 0
        let inspectorExtra = showsSidebar ? max(0, inspector.frame.width - minimumInspector) : 0
        // Give the viewport the remaining space. At its minimum, shrink the side panes
        // in proportion to how much the user widened each one. A hidden pane takes no space.
        let extra = sourceExtra + inspectorExtra
        let retainedFraction = extra > 0 ? min(1, (availableWidth - minimumTotal) / extra) : 1
        let sourceWidth = showsSource ? (minimumSource + sourceExtra * retainedFraction).rounded(.down) : 0
        let inspectorWidth = showsSidebar ? (minimumInspector + inspectorExtra * retainedFraction).rounded(.down) : 0
        let modelWidth = availableWidth - sourceWidth - inspectorWidth
        let modelX = bounds.minX + (showsSource ? sourceWidth + divider : 0)
        source.frame = NSRect(x: bounds.minX, y: bounds.minY, width: sourceWidth, height: bounds.height)
        previewWorkspace.panel.frame = NSRect(x: modelX, y: bounds.minY, width: modelWidth, height: bounds.height)
        inspector.frame = NSRect(x: bounds.maxX - inspectorWidth, y: bounds.minY,
                                 width: inspectorWidth, height: bounds.height)
    }

    // MARK: - Panes

    @IBAction func toggleSourcePane(_ sender: Any?) {
        let hiding = !isSourceHidden
        if hiding {
            finishComposition()
            // A pinned constellation would keep its arrow keys with nothing to point at.
            isConstellationPinned = false
            if focusIsInside(scroll) { window?.makeFirstResponder(previewWorkspace.viewport) }
        }
        setSourceHidden(hiding)
        if !hiding { window?.makeFirstResponder(editor) }
    }

    @IBAction func toggleInspectorPane(_ sender: Any?) {
        let hiding = !isSidebarHidden
        if hiding && focusIsInside(previewWorkspace.sidebar) { moveFocusOutOfSidebar() }
        setSidebarHidden(hiding)
    }

    /// The console lives in the inspector sidebar, so showing it shows the sidebar too.
    @IBAction func toggleConsolePane(_ sender: Any?) {
        let sidebar = previewWorkspace.sidebar
        let hiding = isConsoleShown
        if hiding && focusIsInside(sidebar.consoleFocusView) { moveFocusOutOfSidebar() }
        sidebar.setConsoleHidden(hiding)
        if !hiding { setSidebarHidden(false) }
        paneVisibilityChanged()
    }

    private var isConsoleShown: Bool { !isSidebarHidden && !previewWorkspace.sidebar.isConsoleHidden }

    private func moveFocusOutOfSidebar() {
        window?.makeFirstResponder(isSourceHidden ? previewWorkspace.viewport : editor)
    }

    private func setSourceHidden(_ hidden: Bool) {
        guard hidden != isSourceHidden else { return }
        if hidden {
            sourceWidthWhileHidden = scroll.frame.width
        } else if let width = sourceWidthWhileHidden {
            scroll.frame.size.width = width
        }
        isSourceHidden = hidden
        scroll.isHidden = hidden
        relayoutPanes()
    }

    private func setSidebarHidden(_ hidden: Bool) {
        guard hidden != isSidebarHidden else { return }
        let sidebar = previewWorkspace.sidebar
        if hidden {
            sidebarWidthWhileHidden = sidebar.frame.width
        } else if let width = sidebarWidthWhileHidden {
            sidebar.frame.size.width = width
        }
        isSidebarHidden = hidden
        sidebar.isHidden = hidden
        relayoutPanes()
    }

    private func relayoutPanes() {
        split.resizeSubviews(withOldSize: split.bounds.size)
        split.needsDisplay = true
        paneVisibilityChanged()
        updateConstellation()
    }

    private func focusIsInside(_ pane: NSView) -> Bool {
        (window?.firstResponder as? NSView)?.isDescendant(of: pane) == true
    }

    private func paneVisibilityChanged() {
        window?.toolbar?.validateVisibleItems()
        rememberLayout(includingWindow: false)
    }

    /// Shows the source pane when it is hidden, for commands that act on the text.
    private func showSource() {
        guard isSourceHidden else { return }
        setSourceHidden(false)
    }

    /// The pane commands' current titles, such as "Hide Source".
    private func paneCommandTitle(for action: Selector?) -> String? {
        switch action {
        case #selector(toggleSourcePane(_:)): "\(isSourceHidden ? "Show" : "Hide") Source"
        case #selector(toggleInspectorPane(_:)): "\(isSidebarHidden ? "Show" : "Hide") Inspector"
        case #selector(toggleConsolePane(_:)): "\(isConsoleShown ? "Hide" : "Show") Evaluation Console"
        default: nil
        }
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        if let title = paneCommandTitle(for: item.action) {
            item.toolTip = title
            item.menuFormRepresentation?.title = title
            return canChangePanes
        }
        return true
    }

    /// A sheet such as Go to Line may focus the editor when it closes, so the panes stay put
    /// while one is open.
    private var canChangePanes: Bool { window?.attachedSheet == nil }

    /// Edit > Find commands act on this window's source, showing it first when it is hidden.
    @IBAction func findInSource(_ sender: Any?) {
        showSource()
        // Find Next and Previous from the find bar's own field keep the focus there.
        if !focusIsInside(scroll) { window?.makeFirstResponder(editor) }
        editor.performTextFinderAction(sender)
    }

    private func configureEditor() {
        let font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        editor.font = font
        editor.textColor = .textColor
        editor.backgroundColor = .textBackgroundColor
        editor.insertionPointColor = .textColor
        editor.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isAutomaticDataDetectionEnabled = false
        editor.usesFindBar = true
        editor.isIncrementalSearchingEnabled = true
        editor.isHorizontallyResizable = true
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainerInset = NSSize(width: 12, height: 10)
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.containerSize = editor.maxSize
        editor.setAccessibilityIdentifier("sourceEditor")
        editor.delegate = self
        editor.onCompositionEnd = { [weak self] in
            self?.commitComposedText()
            self?.onCompositionFinished?()
        }
    }

    private func applyWrapping() {
        editor.textContainer?.widthTracksTextView = wrapsLines
        editor.isHorizontallyResizable = !wrapsLines
        scroll.hasHorizontalScroller = !wrapsLines
        editor.textContainer?.containerSize = wrapsLines
            ? NSSize(width: max(scroll.contentView.bounds.width, 1), height: .greatestFiniteMagnitude)
            : editor.maxSize
        if let container = editor.textContainer {
            editor.layoutManager?.ensureLayout(for: container)
        }
        editor.needsDisplay = true
        ruler?.needsDisplay = true
    }

    private func applyFont() {
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        editor.font = font
        editor.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
        ruler?.needsDisplay = true
    }

    /// Shows the document's text. Without a selection, as for an edit made in another window of
    /// the same document, the current selection follows the text around the change.
    /// `patch` carries the exact display-text replacements for a transaction the
    /// document just applied, so a large file does not need a whole-string diff.
    func show(_ snapshot: SourceSnapshot, selecting requested: NSRange?, patch: TextPatch? = nil) {
        let firstView = self.snapshot == nil
        if self.snapshot?.revision != snapshot.revision { clearConstellation(keepingPin: true) }
        self.snapshot = snapshot
        mirroring = true
        var selection = requested ?? editor.selectedRange()
        if let patch, editor.textStorage?.length == patch.baseUTF16Length {
            for delta in patch.replacements.sorted(by: { $0.range.location > $1.range.location }) {
                let replacement = NSAttributedString(string: delta.replacement, attributes: editor.typingAttributes)
                editor.textStorage?.replaceCharacters(in: delta.range, with: replacement)
            }
            editor.didChangeText()
            if requested == nil { selection = Self.follow(selection, through: patch.replacements) }
        } else if !editor.string.utf16.elementsEqual(snapshot.buffer.displayText.utf16) {
            let change = TextDelta.between(editor.string, snapshot.buffer.displayText)
            if requested == nil { selection = Self.follow(selection, through: change) }
            let replacement = NSAttributedString(string: change.replacement, attributes: editor.typingAttributes)
            editor.textStorage?.replaceCharacters(in: change.range, with: replacement)
            editor.didChangeText()
        }
        let length = snapshot.buffer.utf16Length
        let location = min(selection.location, length)
        editor.setSelectedRange(NSRange(location: location, length: min(selection.length, length - location)))
        if firstView { resetSourceScroll() }
        mirroring = false
        ruler?.needsDisplay = true
        scheduleSyntax(snapshot)
    }

    /// Keeps a selection before the change, moves one after it by the change in length and
    /// collapses one that overlaps it to the end of the new text.
    private static func follow(_ selection: NSRange, through change: TextDelta) -> NSRange {
        let inserted = change.replacement.utf16.count
        if NSMaxRange(selection) <= change.range.location { return selection }
        if selection.location >= NSMaxRange(change.range) {
            return NSRange(location: selection.location + inserted - change.range.length, length: selection.length)
        }
        return NSRange(location: change.range.location + inserted, length: 0)
    }

    /// Follows a selection through every replacement of a transaction, in the
    /// order the document applied them.
    private static func follow(_ selection: NSRange, through changes: [TextDelta]) -> NSRange {
        var result = selection
        for change in changes.sorted(by: { $0.range.location < $1.range.location }) {
            result = follow(result, through: change)
        }
        return result
    }

    /// Recent macOS releases lay the line-number ruler over the clip view and inset its content
    /// rather than narrowing it, so the first visible column sits at a negative bounds origin.
    /// Scrolling to zero would leave the start of each line under the ruler.
    private func resetSourceScroll() {
        let insets = scroll.contentView.contentInsets
        scroll.contentView.scroll(to: NSPoint(x: -insets.left, y: -insets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func textView(
        _ textView: NSTextView,
        shouldChangeTextInRanges affectedRanges: [NSValue],
        replacementStrings: [String]?
    ) -> Bool {
        guard let replacementStrings else { return true }
        if mirroring || editor.updatingComposition || editor.hasMarkedText() { return true }
        guard let sourceDocument else { return false }
        sourceDocument.changeText(affectedRanges.map(\.rangeValue),
                                  replacements: replacementStrings, coalescing: true, from: self)
        return false
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        if !mirroring && !editor.updatingComposition && !editor.hasMarkedText() {
            sourceDocument?.endTypingGroup()
        }
        refreshStatus()
    }

    private func configureStatusBar() {
        status.orientation = .horizontal
        status.spacing = 14
        status.alignment = .centerY
        status.setAccessibilityElement(true)
        status.setAccessibilityRole(.group)
        status.setAccessibilityLabel("Status")
        status.setAccessibilityIdentifier("statusArea")
        for label in [caretStatus, formatStatus] {
            label.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            status.addArrangedSubview(label)
        }
        caretStatus.setAccessibilityIdentifier("caretStatus")
        formatStatus.setAccessibilityIdentifier("formatStatus")
        syntaxStatus.bezelStyle = .inline
        syntaxStatus.controlSize = .small
        syntaxStatus.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
        syntaxStatus.imagePosition = .imageLeading
        syntaxStatus.contentTintColor = .systemRed
        syntaxStatus.target = self
        syntaxStatus.action = #selector(jumpToNextSyntaxError(_:))
        syntaxStatus.toolTip = "Go to the next syntax error (⌘')"
        syntaxStatus.setAccessibilityIdentifier("syntaxErrors")
        syntaxStatus.isHidden = true
        status.addArrangedSubview(syntaxStatus)
        status.detachesHiddenViews = true
    }

    /// Shows where the caret is, how much is selected, the encoding and line endings saving
    /// keeps, and the syntax error count.
    private func refreshStatus() {
        let text = editor.string as NSString
        let selection = editor.selectedRange()
        if let buffer = snapshot?.buffer, NSMaxRange(selection) <= text.length {
            let lineStart = text.lineRange(for: NSRange(location: selection.location, length: 0)).location
            let prefix = selection.location - lineStart
            let column = prefix > Self.columnCountLimit ? prefix
                : text.substring(with: NSRange(location: lineStart, length: prefix)).count
            var caret = "Ln \(buffer.lineNumber(atUTF16Offset: selection.location)), Col \(column + 1)"
            if selection.length > 0 {
                let count = selection.length > Self.columnCountLimit ? selection.length
                    : text.substring(with: selection).count
                caret += " · \(count) selected"
            }
            if caretStatus.stringValue != caret { caretStatus.stringValue = caret }
        }
        if let snapshot {
            if formatCache?.revision != snapshot.revision {
                var format = snapshot.buffer.bomLength > 0 ? "UTF-8 with BOM" : "UTF-8"
                if let endings = snapshot.buffer.lineEndingStyle { format += " · \(endings.rawValue)" }
                formatCache = (snapshot.revision, format)
            }
            let format = syntaxUnavailable ? "Syntax highlighting unavailable" : formatCache?.text ?? ""
            if formatStatus.stringValue != format { formatStatus.stringValue = format }
        }
        let errors = syntaxErrorRanges.count
        syntaxStatus.isHidden = errors == 0
        syntaxStatus.title = errors == 1 ? "1 syntax error" : "\(errors) syntax errors"
        syntaxStatus.setAccessibilityLabel(syntaxStatus.title + ". Go to the next one.")
    }

    /// Selects the first syntax error after the caret, wrapping to the first in the file.
    @objc func jumpToNextSyntaxError(_ sender: Any?) {
        guard !syntaxErrorRanges.isEmpty, !isComposing else { return NSSound.beep() }
        let caret = NSMaxRange(editor.selectedRange())
        let next = syntaxErrorRanges.first { $0.location >= caret && $0 != editor.selectedRange() }
            ?? syntaxErrorRanges[0]
        guard NSMaxRange(next) <= (editor.string as NSString).length else { return }
        showSource()
        window?.makeFirstResponder(editor)
        editor.setSelectedRange(next)
        editor.scrollRangeToVisible(next)
        editor.showFindIndicator(for: next)
    }

    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(jumpToNextSyntaxError(_:)) { return !syntaxErrorRanges.isEmpty }
        if let title = paneCommandTitle(for: menuItem.action) {
            menuItem.title = title
            return canChangePanes
        }
        if menuItem.action == #selector(findInSource(_:)) {
            // Another window, such as Keyboard Shortcuts, keeps its own find behavior.
            guard window?.isKeyWindow == true else { return false }
            // The text view validates the finder action the item stands for, by its tag.
            let finderAction = NSMenuItem(title: menuItem.title,
                                          action: #selector(NSTextView.performTextFinderAction(_:)), keyEquivalent: "")
            finderAction.tag = menuItem.tag
            return editor.validateUserInterfaceItem(finderAction)
        }
        return true
    }

    func finishComposition() {
        if editor.hasMarkedText() { editor.unmarkText() }
    }

    /// The indentation step the document already uses, for Return, Tab and the line commands.
    fileprivate var indentUnit: String {
        guard let snapshot else { return EditorCommands.defaultIndentUnit }
        if let cache = indentUnitCache, cache.revision == snapshot.revision { return cache.unit }
        let unit = EditorCommands.indentUnit(for: snapshot.buffer.displayText)
        indentUnitCache = (snapshot.revision, unit)
        return unit
    }

    /// Applies an editor command as one transaction and shows its resulting selection. Without
    /// a change, beeps.
    fileprivate func perform(_ change: EditorChange?, label: String, coalescing: Bool = false) {
        guard let change, !change.ranges.isEmpty, let sourceDocument else {
            NSSound.beep()
            return
        }
        guard sourceDocument.changeText(change.ranges, replacements: change.replacements, coalescing: coalescing,
                                        from: self, label: label) else { return }
        // Setting an unchanged selection would still end the typing group.
        if editor.selectedRange() != change.selection { editor.setSelectedRange(change.selection) }
        editor.scrollRangeToVisible(change.selection)
    }

    /// Asks for a line number and selects that line.
    @objc func goToLine(_ sender: Any?) {
        guard let window, window.attachedSheet == nil, let snapshot, !isComposing else { return }
        showSource()
        let buffer = snapshot.buffer
        let lines = buffer.lineCount
        let alert = NSAlert()
        alert.messageText = "Go to Line"
        alert.informativeText = lines == 1 ? "This document has one line." : "Enter a line number from 1 to \(lines)."
        let field = NSTextField(string: String(buffer.lineNumber(atUTF16Offset: editor.selectedRange().location)))
        field.frame = NSRect(x: 0, y: 0, width: 220, height: 24)
        field.placeholderString = "Line number"
        field.setAccessibilityIdentifier("goToLineField")
        alert.accessoryView = field
        alert.addButton(withTitle: "Go")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            guard let line = Int(field.stringValue.trimmingCharacters(in: .whitespaces)) else {
                NSSound.beep()
                return
            }
            selectLine(line)
        }
    }

    /// Selects a 1-based display line without its separator, clamped to the text as it is now:
    /// another window of the document can change it while the sheet is open.
    private func selectLine(_ line: Int) {
        guard let buffer = snapshot?.buffer,
              let range = buffer.lineRange(atLine: min(max(line, 1), buffer.lineCount)) else { return }
        editor.setSelectedRange(range)
        editor.scrollRangeToVisible(range)
        window?.makeFirstResponder(editor)
        editor.showFindIndicator(for: range)
    }

    var isComposing: Bool { editor.hasMarkedText() }

    /// The UTF-16 ranges of the numeric literals in the shown text, or none while its syntax
    /// belongs to another revision.
    fileprivate var numberRanges: [NSRange] {
        guard let snapshot, let syntax = currentSyntax, syntax.revision == snapshot.revision else { return [] }
        if let cache = numberRangeCache, cache.revision == snapshot.revision { return cache.ranges }
        let ranges = syntax.ranges.compactMap { entry -> NSRange? in
            guard entry.kind == .number else { return nil }
            return try? snapshot.buffer.textRange(for: entry.range)
        }
        numberRangeCache = (snapshot.revision, ranges)
        return ranges
    }

    fileprivate func beginScrub() {
        sourceDocument?.beginSourceGesture(label: "Change Number")
    }

    /// Writes one step of a scrub. False when the document refused it.
    fileprivate func scrub(_ range: NSRange, to text: String) -> Bool {
        sourceDocument?.changeText([range], replacements: [text], coalescing: false, from: self,
                                   label: "Change Number") ?? false
    }

    fileprivate func endScrub() {
        sourceDocument?.endSourceGesture()
    }
    /// Called after composed text reaches the document, or after the composition is cancelled.
    var onCompositionFinished: (() -> Void)?

    private(set) var currentSyntax: SyntaxSnapshot?
    var onSyntaxReady: (() -> Void)?

    func highlightSource(_ range: NSRange) {
        guard !isComposing else { return }
        let clip = scroll.contentView
        let originalX = clip.bounds.minX
        // Text under the ruler's inset is not visible, even though it lies inside the bounds.
        let visibleMinX = originalX + clip.contentInsets.left
        let visibleMaxX = clip.bounds.maxX - clip.contentInsets.right
        let tokenRect = sourceRect(for: range)
        editor.setSelectedRange(range)
        editor.scrollRangeToVisible(range)
        if let tokenRect, tokenRect.minX >= visibleMinX, tokenRect.maxX <= visibleMaxX {
            clip.scroll(to: NSPoint(x: originalX, y: clip.bounds.minY))
            scroll.reflectScrolledClipView(clip)
        }
        updateConstellation()
    }

    private func sourceRect(for range: NSRange, firstGlyphOnly: Bool = false) -> NSRect? {
        guard NSMaxRange(range) <= (editor.textStorage?.length ?? 0),
              let layout = editor.layoutManager, let container = editor.textContainer else { return nil }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        // The connection leaves the first glyph; a multiline expression must not
        // send the ray from whitespace in the middle of its bounding rectangle.
        let anchor = firstGlyphOnly ? NSRange(location: glyphs.location, length: min(glyphs.length, 1)) : glyphs
        return layout.boundingRect(forGlyphRange: anchor, in: container)
            .offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y)
    }

    func showConstellation(scene: UUID, token: NSRange, title: String, selectedID: UInt32,
                           baseline: Double, markers: [ConstellationMarker]) {
        guard let selected = markers.first(where: { $0.id == selectedID }),
              let socketRect = sourceRect(for: token, firstGlyphOnly: true),
              let tokenRect = sourceRect(for: token) else {
            clearConstellation()
            return
        }
        if relationship?.scene != scene || relationship?.token != token || relationship?.selected.id != selectedID {
            optionExpanded = false
            clearHover()
        }
        relationship = SourceRelationship(scene: scene, token: token, socketRect: socketRect, tokenRect: tokenRect,
                                          title: title, selected: selected,
                                          baseline: baseline, markers: markers)
        updateConstellation()
    }

    func clearConstellation(keepingPin: Bool = false) {
        if !keepingPin { isConstellationPinned = false }
        guard relationship != nil else { return }
        relationship = nil
        optionExpanded = false
        dragExpanded = false
        constellation.diagram = nil
        constellation.isHidden = true
        clearHover()
    }

    func toggleConstellation() {
        guard canShowConstellation, let relationship, !isComposing else { return }
        isConstellationPinned.toggle()
        optionExpanded = false
        if isConstellationPinned {
            highlightSource(relationship.token)
            if let viewport = previewWorkspace.viewport { window?.makeFirstResponder(viewport) }
            let count = relationship.markers.count
            Announcements.post("\(relationship.title), \(count) \(count == 1 ? "instance" : "instances"). Use the arrow keys to inspect an instance.")
        }
        updateConstellation()
    }

    private func updateConstellation() {
        guard let relationship else { return }
        guard let viewport = previewWorkspace.viewport, !isSourceHidden,
              viewport.presentedSceneID == relationship.scene, !viewport.isComparing, !isComposing else {
            constellation.diagram = nil
            constellation.isHidden = true
            clearHover()
            return
        }
        let clip = scroll.contentView
        let sourceEdge = constellation.convert(relationship.socketRect, from: editor)
        let insets = clip.contentInsets
        let visibleText = clip.bounds.insetBy(dx: 10, dy: 10)
        let sourcePane = constellation.convert(CGRect(
            x: visibleText.minX + insets.left, y: visibleText.minY + insets.top,
            width: max(0, visibleText.width - insets.left - insets.right),
            height: max(0, visibleText.height - insets.top - insets.bottom)
        ), from: clip)
        let sourcePoint = CGPoint(x: min(max(sourceEdge.minX - 9, sourcePane.minX), sourcePane.maxX),
                                  y: min(max(sourceEdge.midY, sourcePane.minY), sourcePane.maxY))
        let rect = constellation.convert(viewport.bounds, from: viewport)
        let transform = viewport.viewportTransform()
        let delta = (viewport.handleDragValue ?? relationship.baseline) - relationship.baseline
        if viewport.isDraggingHandle {
            dragExpanded = dragExpanded || constellation.isExpanded
            clearHover()
        } else {
            dragExpanded = false
        }
        let expanded = isConstellationPinned || optionExpanded || dragExpanded
        let markers = expanded ? relationship.markers : [relationship.selected]
        let nodes: [ConstellationOverlay.Node] = markers.compactMap { marker in
            guard let anchor = marker.point else { return nil }
            // A cutter lifted out as a knockout is drawn in the air, so its ray ends there.
            let lift = viewport.knockoutLift(for: marker.id) ?? .zero
            let point = transform.project(anchor + marker.travel * delta + lift)
            let visible = point.flatMap { value in
                (0...1).contains(value.z) && value.x.isFinite && value.y.isFinite
                    ? CGPoint(x: rect.minX + value.x, y: rect.minY + value.y) : nil
            }
            return ConstellationOverlay.Node(id: marker.id, point: visible ?? CGPoint(x: CGFloat.infinity, y: CGFloat.infinity),
                                             kind: marker.kind)
        }
        let tokenEnd = constellation.convert(relationship.tokenRect, from: editor).maxX
        constellation.diagram = .init(source: sourcePoint, viewport: rect, nodes: nodes,
                                      instanceCount: relationship.markers.count,
                                      selectedID: relationship.selected.id, title: relationship.title,
                                      badgeMinX: min(tokenEnd, sourcePane.maxX) + 16)
        constellation.isExpanded = expanded
        constellation.isHidden = false
        if !expanded { clearHover() }
    }

    private func syncConstellationExpansion() {
        let expanded = isConstellationPinned || optionExpanded || dragExpanded
        if constellation.isExpanded != expanded { updateConstellation() }
    }

    private func clearHover() {
        highlightConstellationNode(nil)
    }

    private func highlightConstellationNode(_ id: UInt32?) {
        guard constellation.highlightedID != id else { return }
        constellation.highlightedID = id
        previewWorkspace.previewRelatedOccurrence(id)
    }

    private func observeConstellation(in window: NSWindow) {
        let center = NotificationCenter.default
        let clip = scroll.contentView
        clip.postsBoundsChangedNotifications = true
        constellation.postsFrameChangedNotifications = true
        let geometryNotifications: [(Notification.Name, NSView)] = [
            (NSView.boundsDidChangeNotification, clip), (NSView.frameDidChangeNotification, constellation),
        ]
        for (name, object) in geometryNotifications {
            constellationObservers.append(center.addObserver(forName: name, object: object, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.updateConstellation() }
            })
        }
        constellationObservers.append(center.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.optionExpanded = false
                self?.syncConstellationExpansion()
                self?.clearHover()
                self?.previewWorkspace.viewport?.endTemporaryComparison()
            }
        })
        constellationObservers.append(center.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.stopObservingConstellation() } })
        constellationMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .mouseMoved, .mouseExited, .keyDown]) {
            [weak self] event in self?.trackConstellation(event) == true ? nil : event
        }
    }

    private func stopObservingConstellation() {
        if let constellationMonitor { NSEvent.removeMonitor(constellationMonitor) }
        constellationMonitor = nil
        constellationObservers.forEach(NotificationCenter.default.removeObserver)
        constellationObservers.removeAll()
        previewWorkspace.viewport?.endTemporaryComparison()
    }

    private func trackConstellation(_ event: NSEvent) -> Bool {
        guard let window, window.isKeyWindow, !constellation.isHidden,
              let viewport = previewWorkspace.viewport else { return false }
        if event.type == .keyDown {
            guard window.firstResponder === viewport, !viewport.isDraggingHandle, constellation.isExpanded,
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
                return false
            }
            switch Int(event.keyCode) {
            case kVK_Escape:
                isConstellationPinned = false
                optionExpanded = false
                syncConstellationExpansion()
                return true
            case kVK_LeftArrow, kVK_UpArrow:
                return isConstellationPinned && stepThroughConstellation(by: -1)
            case kVK_RightArrow, kVK_DownArrow:
                return isConstellationPinned && stepThroughConstellation(by: 1)
            default:
                return false
            }
        }
        if event.type == .mouseExited {
            clearHover()
            return false
        }
        let point = constellation.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if !event.modifierFlags.contains(.option) {
            optionExpanded = false
        } else if !optionExpanded && constellation.isSocket(at: point) {
            optionExpanded = true
        }
        syncConstellationExpansion()
        if constellation.isExpanded && !viewport.isDraggingHandle {
            highlightConstellationNode(constellation.target(at: point))
        }
        return false
    }

    private func stepThroughConstellation(by step: Int) -> Bool {
        let targets = constellation.keyboardTargets
        guard !targets.isEmpty, let relationship else { return false }
        let currentIndex = constellation.highlightedID.flatMap { targets.firstIndex(of: $0) }
        let next = currentIndex.map { ($0 + step + targets.count) % targets.count } ?? 0
        let id = targets[next]
        highlightConstellationNode(id)
        if let index = relationship.markers.firstIndex(where: { $0.id == id }) {
            let kind = switch relationship.markers[index].kind {
            case .original: "Instance"
            case .translated: "Translated instance"
            case .cutter: "Cutter"
            }
            Announcements.post("\(kind) \(index + 1) of \(relationship.markers.count)")
        }
        return true
    }

    func reveal(_ range: NSRange?) {
        showSource()
        if let range {
            editor.setSelectedRange(range)
            editor.scrollRangeToVisible(range)
        }
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(editor)
    }

    private func commitComposedText() {
        guard let snapshot, !editor.string.utf16.elementsEqual(snapshot.buffer.displayText.utf16) else { return }
        let change = TextDelta.between(snapshot.buffer.displayText, editor.string)
        sourceDocument?.changeText([change.range], replacements: [change.replacement], coalescing: false, from: self)
    }

    private func scheduleSyntax(_ snapshot: SourceSnapshot) {
        parseTask?.cancel()
        let parser = self.parser
        parseTask = Task { [weak self] in
            do {
                let syntax = try await parser.parse(snapshot)
                // A newer edit makes this revision's conversion wasted work, so skip it.
                guard !Task.isCancelled, self?.snapshot?.revision == syntax.revision else { return }
                let buffer = snapshot.buffer
                let (paint, errorRanges) = await Task.detached(priority: .userInitiated) {
                    // Error ranges keep zero-length entries, such as a missing semicolon, which
                    // draw nothing but still count for the status bar and Next Syntax Error.
                    (syntax.paintRuns(in: buffer), syntax.ranges.compactMap { entry in
                        entry.kind == .error ? (try? buffer.textRange(for: entry.range)) : nil
                    })
                }.value
                guard let self, !Task.isCancelled, self.snapshot?.revision == syntax.revision else { return }
                currentSyntax = syntax
                syntaxPaint = (syntax.revision, paint.runs, IndexSet())
                paintVisibleSyntax()
                syntaxUnavailable = false
                syntaxErrorRanges = errorRanges
                refreshStatus()
                onSyntaxReady?()
            } catch {
                guard !Task.isCancelled, self?.snapshot?.revision == snapshot.revision else { return }
                self?.syntaxUnavailable = true
                self?.refreshStatus()
            }
        }
    }

    /// Paints the current revision's syntax colors over the shown lines and a screenful above and
    /// below them, leaving lines painted for this revision alone.
    private func paintVisibleSyntax() {
        guard var paint = syntaxPaint, paint.revision == snapshot?.revision, !editor.hasMarkedText(),
              let layout = editor.layoutManager, let container = editor.textContainer,
              let length = editor.textStorage?.length else { return }
        let began = CACurrentMediaTime()
        let visible = editor.visibleRect
        let origin = editor.textContainerOrigin
        let area = CGRect(x: 0, y: visible.minY - origin.y - visible.height, width: container.size.width,
                          height: visible.height * 3)
        let glyphs = layout.glyphRange(forBoundingRect: area, in: container)
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let wanted = NSIntersectionRange(characters, NSRange(location: 0, length: length))
        guard let span = Range(wanted) else { return }
        let missing = IndexSet(integersIn: span).subtracting(paint.painted)
        guard !missing.isEmpty else { return }
        var painted = 0
        for gap in missing.rangeView {
            let range = NSRange(location: gap.lowerBound, length: gap.count)
            layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
            layout.removeTemporaryAttribute(.underlineStyle, forCharacterRange: range)
            layout.removeTemporaryAttribute(.underlineColor, forCharacterRange: range)
            for run in SyntaxRun.runs(paint.runs, clippedTo: range) {
                painted += 1
                if run.kind == .error {
                    layout.addTemporaryAttributes([
                        .underlineStyle: NSUnderlineStyle.single.rawValue,
                        .underlineColor: NSColor.systemRed,
                    ], forCharacterRange: run.range)
                } else if let color = SyntaxTheme.color(for: run.kind) {
                    layout.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: run.range)
                }
            }
        }
        paint.painted.formUnion(missing)
        syntaxPaint = paint
        TimingLog.record("syntaxPaint", ["ms": (CACurrentMediaTime() - began) * 1_000, "runs": painted,
                                         "revision": paint.revision])
    }

    /// Lines scrolled or resized into view are painted when they appear.
    private func observeScrollingForSyntax() {
        let clip = scroll.contentView
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            paintObservers.append(NotificationCenter.default.addObserver(forName: name, object: clip, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.paintVisibleSyntax() }
            })
        }
        paintObservers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.paintObservers.forEach(NotificationCenter.default.removeObserver)
                self.paintObservers.removeAll()
            }
        })
    }
}

private final class SourceTextView: NSTextView, SourceEditingActions {
    private(set) var updatingComposition = false
    var onCompositionEnd: (() -> Void)?

    private var controller: SourceWindowController? { delegate as? SourceWindowController }

    /// Commands that act on the text, rather than on marked text the input system still owns.
    /// A number scrub owns the text too: a command during the drag would join its undo group.
    private var acceptsCommands: Bool { isEditable && !hasMarkedText() && controller != nil && scrub == nil }

    override func insertNewline(_ sender: Any?) {
        guard acceptsCommands, let controller else { return super.insertNewline(sender) }
        controller.perform(EditorCommands.newline(in: string, selection: selectedRange(), unit: controller.indentUnit),
                           label: "Typing")
    }

    override func insertTab(_ sender: Any?) {
        guard acceptsCommands, let controller else { return super.insertTab(sender) }
        controller.perform(EditorCommands.tab(in: string, selection: selectedRange(), unit: controller.indentUnit),
                           label: "Typing", coalescing: true)
    }

    override func insertBacktab(_ sender: Any?) {
        guard acceptsCommands else { return super.insertBacktab(sender) }
        shiftLeft(sender)
    }

    @objc func shiftRight(_ sender: Any?) {
        guard acceptsCommands, let controller else { return NSSound.beep() }
        controller.perform(EditorCommands.shiftRight(in: string, selection: selectedRange(), unit: controller.indentUnit),
                           label: "Shift Right")
    }

    @objc func shiftLeft(_ sender: Any?) {
        guard acceptsCommands, let controller else { return NSSound.beep() }
        controller.perform(EditorCommands.shiftLeft(in: string, selection: selectedRange(), unit: controller.indentUnit),
                           label: "Shift Left")
    }

    @objc func commentSelection(_ sender: Any?) {
        guard acceptsCommands, let controller else { return NSSound.beep() }
        controller.perform(EditorCommands.toggleComment(in: string, selection: selectedRange()),
                           label: "Comment Selection")
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(shiftRight(_:)), #selector(shiftLeft(_:)), #selector(commentSelection(_:)):
            acceptsCommands
        default:
            super.validateUserInterfaceItem(item)
        }
    }

    /// A Command-drag that scrubs a numeric literal: its current range and text, and the value
    /// and pointer position the current precision started from.
    private struct Scrub {
        var range: NSRange
        var text: String
        var model: NumberScrub
        var origin: CGFloat
        var precision: NumberScrub.Precision
    }

    private var scrub: Scrub?
    /// The literal Command-hover marks as scrubbable.
    private var scrubbable: NSRange?
    private static let scrubbableHighlight = NSColor.controlAccentColor.withAlphaComponent(0.22)

    override func mouseDown(with event: NSEvent) {
        guard event.modifierFlags.contains(.command), isEditable, !hasMarkedText(), let controller,
              let range = numberRange(at: event.locationInWindow) else { return super.mouseDown(with: event) }
        let text = (string as NSString).substring(with: range)
        guard let model = NumberScrub(literal: text, allowsNegative: !followsMinusSign(range)) else {
            return super.mouseDown(with: event)
        }
        markScrubbable(nil)
        controller.beginScrub()
        scrub = Scrub(range: range, text: text, model: model, origin: convert(event.locationInWindow, from: nil).x,
                      precision: Self.precision(of: event.modifierFlags))
        setSelectedRange(range)
        NSCursor.resizeLeftRight.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard var scrub else { return super.mouseDragged(with: event) }
        NSCursor.resizeLeftRight.set()
        let x = convert(event.locationInWindow, from: nil).x
        let precision = Self.precision(of: event.modifierFlags)
        // A new precision steps on from the value already written, so it does not jump.
        if precision != scrub.precision,
           let rebased = NumberScrub(literal: scrub.text, allowsNegative: scrub.model.allowsNegative) {
            scrub.model = rebased
            scrub.origin = x
            scrub.precision = precision
        }
        if let text = scrub.model.replacement(for: scrub.text, afterDragOf: x - scrub.origin,
                                              precision: precision) {
            // Another change, such as a reload from disk, ends the scrub rather than writing
            // over it.
            let current = string as NSString
            guard NSMaxRange(scrub.range) <= current.length, current.substring(with: scrub.range) == scrub.text,
                  controller?.scrub(scrub.range, to: text) == true else { return endScrub() }
            scrub.range.length = text.utf16.count
            scrub.text = text
            setSelectedRange(scrub.range)
        }
        self.scrub = scrub
    }

    override func mouseUp(with event: NSEvent) {
        guard scrub != nil else { return super.mouseUp(with: event) }
        endScrub()
    }

    override func keyDown(with event: NSEvent) {
        // Typing during a scrub would interleave its own undo group with the scrub's.
        guard scrub == nil else { return }
        // Tab indents here, so Control-Tab and Control-Shift-Tab move to the next or previous pane.
        // Only these modifiers count, so Caps Lock or Fn does not turn Control-Tab into an indent.
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if Int(event.keyCode) == kVK_Tab, modifiers.subtracting(.shift) == .control {
            if modifiers.contains(.shift) { window?.selectPreviousKeyView(self) } else { window?.selectNextKeyView(self) }
            return
        }
        super.keyDown(with: event)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        // A closing window gets no mouse-up, so its scrub ends here.
        if newWindow == nil, scrub != nil { endScrub() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateScrubbable(at: event.locationInWindow, modifiers: event.modifierFlags)
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        guard let window else { return }
        updateScrubbable(at: window.mouseLocationOutsideOfEventStream, modifiers: event.modifierFlags)
    }

    override func cursorUpdate(with event: NSEvent) {
        guard scrub != nil || scrubbable != nil else { return super.cursorUpdate(with: event) }
        NSCursor.resizeLeftRight.set()
    }

    private func endScrub() {
        scrub = nil
        controller?.endScrub()
    }

    private static func precision(of modifiers: NSEvent.ModifierFlags) -> NumberScrub.Precision {
        if modifiers.contains(.shift) { return .coarse }
        return modifiers.contains(.option) ? .fine : .normal
    }

    /// Marks the literal under the pointer while Command is held, so it reads as draggable.
    private func updateScrubbable(at windowPoint: NSPoint, modifiers: NSEvent.ModifierFlags) {
        let range = scrub == nil && modifiers.contains(.command) && isEditable && !hasMarkedText()
            ? numberRange(at: windowPoint) : nil
        markScrubbable(range)
        if range != nil { NSCursor.resizeLeftRight.set() }
    }

    private func markScrubbable(_ range: NSRange?) {
        guard range != scrubbable, let layout = layoutManager else { return }
        if let scrubbable, NSMaxRange(scrubbable) <= (string as NSString).length {
            layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: scrubbable)
        }
        if let range {
            layout.addTemporaryAttribute(.backgroundColor, value: Self.scrubbableHighlight, forCharacterRange: range)
        }
        scrubbable = range
    }

    /// The numeric literal drawn under a window point, if any.
    private func numberRange(at windowPoint: NSPoint) -> NSRange? {
        guard let controller, let layout = layoutManager, let container = textContainer else { return nil }
        let point = convert(windowPoint, from: nil)
        guard visibleRect.contains(point) else { return nil }
        let inContainer = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layout.glyphIndex(for: inContainer, in: container, fractionOfDistanceThroughGlyph: nil)
        guard glyph < layout.numberOfGlyphs,
              layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
                  .contains(inContainer) else { return nil }
        let index = layout.characterIndexForGlyph(at: glyph)
        return controller.numberRanges.first { NSLocationInRange(index, $0) }
    }

    /// Whether a minus sign comes right before the literal, apart from spaces.
    private func followsMinusSign(_ range: NSRange) -> Bool {
        let text = string as NSString
        var index = range.location - 1
        while index >= 0, text.character(at: index) == 0x20 { index -= 1 }
        return index >= 0 && text.character(at: index) == 0x2D
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        updatingComposition = true
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        updatingComposition = false
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        // A typed closing brace that starts its line moves out to the block's indentation. Only a
        // key press counts: a pasted, dropped or service-inserted brace goes in as it is.
        if acceptsCommands, replacementRange.location == NSNotFound, (string as? String) == "}",
           let event = NSApp.currentEvent, event.type == .keyDown, event.characters == "}",
           event.modifierFlags.intersection([.command, .control]).isEmpty, let controller,
           let change = EditorCommands.closingBrace(in: self.string, selection: selectedRange(),
                                                    unit: controller.indentUnit) {
            controller.perform(change, label: "Typing", coalescing: true)
            return
        }
        let wasComposing = hasMarkedText()
        if wasComposing { updatingComposition = true }
        super.insertText(string, replacementRange: replacementRange)
        if wasComposing {
            updatingComposition = false
            if !hasMarkedText() { onCompositionEnd?() }
        }
    }

    override func unmarkText() {
        let wasComposing = hasMarkedText()
        super.unmarkText()
        if wasComposing && !updatingComposition { onCompositionEnd?() }
    }
}

/// The display-text replacements for one committed transaction, in the
/// coordinates of the text the editor held before the transaction. Built by
/// the document from the same `SourceEdit`s it applied, so the editor can be
/// patched without comparing the whole file.
struct TextPatch {
    let baseUTF16Length: Int
    let replacements: [TextDelta]

    init?(from edits: [SourceEdit], in snapshot: SourceSnapshot) {
        let buffer = snapshot.buffer
        let changed = edits.filter { $0.expected != $0.replacement }
        // An inverse edit may insert between an original CR and LF, which has
        // no display coordinate. Abort the patch so the editor falls back to
        // whole-string synchronization instead of missing a change.
        guard let ranges = buffer.displayRanges(for: edits), ranges.count == changed.count else { return nil }
        let deltas = zip(ranges, changed).map { range, edit in
            TextDelta(range: range,
                      replacement: String(decoding: edit.replacement, as: UTF8.self).normalizedEditorSeparators)
        }
        guard !deltas.isEmpty else { return nil }
        baseUTF16Length = buffer.utf16Length
        replacements = deltas.sorted(by: { $0.range.location < $1.range.location })
    }
}

struct TextDelta {
    let range: NSRange
    let replacement: String

    static func between(_ before: String, _ after: String) -> TextDelta {
        let old = Array(before.utf16)
        let new = Array(after.utf16)
        var start = 0
        let sharedLimit = min(old.count, new.count)
        while start < sharedLimit && old[start] == new[start] { start += 1 }
        if start < old.count && (0xDC00...0xDFFF).contains(old[start]) { start -= 1 }

        var oldEnd = old.count
        var newEnd = new.count
        while oldEnd > start && newEnd > start && old[oldEnd - 1] == new[newEnd - 1] {
            oldEnd -= 1
            newEnd -= 1
        }
        if oldEnd < old.count && (0xDC00...0xDFFF).contains(old[oldEnd]) {
            oldEnd += 1
            newEnd += 1
        }
        return TextDelta(range: NSRange(location: start, length: oldEnd - start),
                         replacement: String(decoding: new[start..<newEnd], as: UTF16.self))
    }
}

private extension String {
    var normalizedEditorSeparators: String {
        replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n")
    }
}

private final class LineRuler: NSRulerView {
    private weak var editor: NSTextView?
    private let lineNumber: (Int) -> Int

    init(scroll: NSScrollView, editor: NSTextView, lineNumber: @escaping (Int) -> Int) {
        self.editor = editor
        self.lineNumber = lineNumber
        super.init(scrollView: scroll, orientation: .verticalRuler)
        clientView = editor
        ruleThickness = 54
    }

    required init(coder: NSCoder) {
        lineNumber = { _ in 1 }
        super.init(coder: coder)
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let editor, let layout = editor.layoutManager, let container = editor.textContainer,
              let clip = scrollView?.contentView else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let origin = editor.textContainerOrigin
        let visible = clip.bounds.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        layout.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, range, _ in
            let line = self.lineNumber(layout.characterIndexForGlyph(at: range.location))
            let label = NSAttributedString(string: String(line), attributes: attributes)
            label.draw(at: NSPoint(x: self.ruleThickness - label.size().width - 8,
                                   y: used.minY + origin.y - clip.bounds.minY))
        }
        if layout.extraLineFragmentTextContainer === container {
            let label = NSAttributedString(string: String(lineNumber(editor.string.utf16.count)),
                                           attributes: attributes)
            let y = layout.extraLineFragmentUsedRect.minY + origin.y - clip.bounds.minY
            label.draw(at: NSPoint(x: ruleThickness - label.size().width - 8, y: y))
        }
    }
}
