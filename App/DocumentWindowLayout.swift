import AppKit

/// Where a document window opens and how wide its panes start.
///
/// A new window cascades from the frontmost document window, or centers when there is none. It
/// takes the window size and pane widths that the user last left a document window with, and
/// otherwise gives the source a readable share of a roomy window. It also shows or hides the
/// source, the inspector sidebar and the evaluation console as the user last left them. The hidden default
/// `ScadrettoFixedWindowLayout` pins a test layout instead (1120 × 658 content points,
/// centered, every pane shown, source and sidebar at their minimum widths) and never stores one. Under the window
/// toolbar that leaves the 608 × 638 point viewport the UI tests' projected model points were
/// measured in.
@MainActor
enum DocumentWindowLayout {
    struct PaneWidths: Equatable {
        var source: CGFloat
        var sidebar: CGFloat
    }

    /// The panes a window can hide. The model pane always shows.
    struct HiddenPanes: OptionSet, Equatable {
        let rawValue: Int
        static let source = HiddenPanes(rawValue: 1 << 0)
        static let sidebar = HiddenPanes(rawValue: 1 << 1)
        static let console = HiddenPanes(rawValue: 1 << 2)
    }

    static let minimumWindowSize = NSSize(width: 780, height: 390)
    /// Source, model and sidebar, in split-view order.
    static let minimumPaneWidths: [CGFloat] = [310, 240, 200]

    private static let fixedContentSize = NSSize(width: 1120, height: 658)
    private static let preferredContentSize = NSSize(width: 1280, height: 800)
    /// Share of the split's width the source pane starts with, and its bounds in points.
    private static let sourceShare: CGFloat = 0.36
    private static let sourceWidthLimit: CGFloat = 560
    private static let preferredSidebarWidth: CGFloat = 240
    private static let cascadeOffset: CGFloat = 24
    /// Room left around a new window on a small screen.
    private static let screenMargin = NSSize(width: 80, height: 60)

    private enum Key {
        static let fixed = "ScadrettoFixedWindowLayout"
        static let contentSize = "documentWindowContentSize"
        static let paneWidths = "documentWindowPaneWidths"
        static let hiddenPanes = "documentWindowHiddenPanes"
        /// Where AppKit autosaves the customized window toolbar.
        static let toolbar = "NSToolbar Configuration \(SourceWindowController.toolbarIdentifier)"
    }

    private static var defaults: UserDefaults { .standard }

    private static var isFixed: Bool { defaults.bool(forKey: Key.fixed) }

    /// The content size for a new window on the main screen.
    static func contentSize() -> NSSize {
        if isFixed { return fixedContentSize }
        let stored = defaults.string(forKey: Key.contentSize).map(NSSizeFromString)
        let wanted = stored.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil } ?? preferredContentSize
        guard let visible = NSScreen.main?.visibleFrame else { return wanted }
        let limit = NSSize(width: max(minimumWindowSize.width, visible.width - screenMargin.width),
                           height: max(minimumWindowSize.height, visible.height - screenMargin.height))
        return NSSize(width: min(max(wanted.width, minimumWindowSize.width), limit.width),
                      height: min(max(wanted.height, minimumWindowSize.height), limit.height))
    }

    /// Cascades `window` down and to the right of the frontmost other document window, wrapping
    /// to the top left of the screen when that would run off it. Without one, centers it.
    static func place(_ window: NSWindow) {
        let anchor = NSApp.orderedWindows.first { other in
            other !== window && other.isVisible && !other.isMiniaturized
                && other.windowController is SourceWindowController
        }
        guard !isFixed, let anchor, let visible = (anchor.screen ?? NSScreen.main)?.visibleFrame else {
            window.center()
            return
        }
        // The size came from the main screen; the anchor's screen can be smaller.
        let limit = NSSize(width: max(minimumWindowSize.width, visible.width - 2 * cascadeOffset),
                           height: max(minimumWindowSize.height, visible.height - 2 * cascadeOffset))
        if window.frame.width > limit.width || window.frame.height > limit.height {
            window.setFrame(NSRect(origin: window.frame.origin,
                                   size: NSSize(width: min(window.frame.width, limit.width),
                                                height: min(window.frame.height, limit.height))),
                            display: false)
        }
        let size = window.frame.size
        var topLeft = NSPoint(x: anchor.frame.minX + cascadeOffset, y: anchor.frame.maxY - cascadeOffset)
        if topLeft.x + size.width > visible.maxX || topLeft.y - size.height < visible.minY {
            topLeft = NSPoint(x: visible.minX + cascadeOffset, y: visible.maxY - cascadeOffset)
        }
        window.setFrameTopLeftPoint(topLeft)
    }

    /// The source and sidebar widths a new window starts with, for a split of `width` points
    /// between its outer edges, before the model pane takes the rest.
    static func initialPaneWidths(forAvailableWidth width: CGFloat) -> PaneWidths {
        let minimum = PaneWidths(source: minimumPaneWidths[0], sidebar: minimumPaneWidths[2])
        if isFixed { return minimum }
        // `defaults write` stores array items as strings unless given a plist, so read both.
        let stored = defaults.array(forKey: Key.paneWidths)?.compactMap {
            ($0 as? NSNumber)?.doubleValue ?? ($0 as? String).flatMap(Double.init)
        }
        let wanted = stored.flatMap { $0.count == 2 ? PaneWidths(source: $0[0], sidebar: $0[1]) : nil }
            ?? PaneWidths(source: min(max(width * sourceShare, minimum.source), sourceWidthLimit),
                          sidebar: preferredSidebarWidth)
        // The model pane keeps at least its minimum; the side panes give way in proportion to
        // how far each exceeds its own minimum.
        let room = width - minimumPaneWidths[1]
        let source = max(wanted.source, minimum.source)
        let sidebar = max(wanted.sidebar, minimum.sidebar)
        if source + sidebar <= room {
            return PaneWidths(source: source.rounded(.down), sidebar: sidebar.rounded(.down))
        }
        let spare = room - minimum.source - minimum.sidebar
        let extra = source - minimum.source + sidebar - minimum.sidebar
        guard spare > 0, extra > 0 else { return minimum }
        let kept = spare / extra
        return PaneWidths(source: (minimum.source + (source - minimum.source) * kept).rounded(.down),
                          sidebar: (minimum.sidebar + (sidebar - minimum.sidebar) * kept).rounded(.down))
    }

    /// The panes a new window starts with hidden.
    static var hiddenPanes: HiddenPanes {
        isFixed ? [] : HiddenPanes(rawValue: defaults.integer(forKey: Key.hiddenPanes))
    }

    /// Remembers what the user left a window with, for the next window.
    static func remember(contentSize: NSSize?, panes: PaneWidths?, hidden: HiddenPanes? = nil) {
        guard !isFixed else { return }
        if let hidden { defaults.set(hidden.rawValue, forKey: Key.hiddenPanes) }
        if let contentSize, contentSize.width > 0, contentSize.height > 0 {
            defaults.set(NSStringFromSize(contentSize), forKey: Key.contentSize)
        }
        if let panes, panes.source > 0, panes.sidebar > 0 {
            defaults.set([Double(panes.source), Double(panes.sidebar)], forKey: Key.paneWidths)
        }
    }

    /// Forgets the remembered layout and toolbar, for UI tests that start from the defaults.
    static func reset() {
        for key in [Key.contentSize, Key.paneWidths, Key.hiddenPanes, Key.toolbar] {
            defaults.removeObject(forKey: key)
        }
    }
}
