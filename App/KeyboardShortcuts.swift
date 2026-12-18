import AppKit

private final class ShortcutSearchField: NSSearchField {
    var onTextChange: (() -> Void)?

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        onTextChange?()
    }
}

@MainActor
final class KeyboardShortcutsController: NSWindowController {
    private struct Shortcut {
        let section: String
        let action: String
        let keys: String
    }

    private static let shortcuts = [
        Shortcut(section: "Documents", action: "New Document", keys: "⌘N"),
        Shortcut(section: "Documents", action: "Open Document…", keys: "⌘O"),
        Shortcut(section: "Documents", action: "Save", keys: "⌘S"),
        Shortcut(section: "Documents", action: "Save As…", keys: "⇧⌘S"),
        Shortcut(section: "Documents", action: "Close Window", keys: "⌘W"),
        Shortcut(section: "Documents", action: "New Window for Document", keys: "⌥⌘N"),
        Shortcut(section: "Editing", action: "Scrub a number in the source", keys: "Command-drag; Shift ×10, Option ×0.1"),
        Shortcut(section: "Editing", action: "Undo", keys: "⌘Z"),
        Shortcut(section: "Editing", action: "Redo", keys: "⇧⌘Z"),
        Shortcut(section: "Editing", action: "Next Syntax Error", keys: "⌘'"),
        Shortcut(section: "Editing", action: "Find…", keys: "⌘F"),
        Shortcut(section: "Editing", action: "Find and Replace…", keys: "⌥⌘F"),
        Shortcut(section: "Editing", action: "Find Next / Find Previous", keys: "⌘G / ⇧⌘G"),
        Shortcut(section: "Editing", action: "Use Selection for Find", keys: "⌘E"),
        Shortcut(section: "Editing", action: "Shift Right / Shift Left", keys: "⌘] / ⌘["),
        Shortcut(section: "Editing", action: "Indent or outdent the selected lines", keys: "Tab / Shift-Tab"),
        Shortcut(section: "Editing", action: "Comment Selection", keys: "⌘/"),
        Shortcut(section: "Editing", action: "Go to Line…", keys: "⌘L"),
        Shortcut(section: "Views", action: "Show or Hide Source", keys: "⌥⌘1"),
        Shortcut(section: "Views", action: "Show or Hide Inspector", keys: "⌥⌘2"),
        Shortcut(section: "Views", action: "Show or Hide Evaluation Console", keys: "⌥⌘3"),
        Shortcut(section: "Views", action: "Move between panes from the source", keys: "⌃Tab / ⌃⇧Tab"),
        Shortcut(section: "Views", action: "Frame Model", keys: "⌘0"),
        Shortcut(section: "Views", action: "Top / Bottom / Left / Right / Front / Back / Diagonal", keys: "⌘1–⌘7"),
        Shortcut(section: "Views", action: "Show or Hide Toolbar", keys: "⌥⌘T"),
        Shortcut(section: "Views", action: "Enter or Exit Full Screen", keys: "⌃⌘F"),
        Shortcut(section: "Model", action: "Evaluate or Retry Preview", keys: "⌘R"),
        Shortcut(section: "Model", action: "Shared-Source Constellation", keys: "⇧⌘L"),
        Shortcut(section: "Model", action: "Pin Comparison Cut", keys: "⇧⌘C"),
        Shortcut(section: "Model", action: "Lift All Knockouts", keys: "⇧⌘K"),
        Shortcut(section: "Viewport", action: "Orbit", keys: "Left-drag"),
        Shortcut(section: "Viewport", action: "Pan", keys: "Shift + left-drag, right-drag or middle-drag"),
        Shortcut(section: "Viewport", action: "Orbit with trackpad or precise scroll", keys: "Scroll"),
        Shortcut(section: "Viewport", action: "Pan with trackpad or precise scroll", keys: "Shift + scroll"),
        Shortcut(section: "Viewport", action: "Zoom", keys: "Scroll wheel or pinch"),
        Shortcut(section: "Viewport", action: "Orbit with the keyboard, the model focused", keys: "Arrow keys"),
        Shortcut(section: "Viewport", action: "Pan with the keyboard", keys: "Shift-arrow keys"),
        Shortcut(section: "Viewport", action: "Zoom with the keyboard", keys: "+ and −"),
        Shortcut(section: "Viewport", action: "Temporarily compare both revisions", keys: "Hold Space"),
        Shortcut(section: "Viewport", action: "Resize or move a lifted knockout", keys: "Drag the knockout"),
        Shortcut(section: "Viewport", action: "Show all shared instances", keys: "Hold Option over the source socket"),
        Shortcut(section: "Viewport", action: "Inspect instances in a pinned constellation", keys: "Arrow keys"),
        Shortcut(section: "Viewport", action: "Cancel an edit or dismiss an overlay", keys: "Escape"),
    ]

    private let search = ShortcutSearchField()
    private let stack = NSStackView()
    private let noResults = NSTextField(labelWithString: "No matching shortcuts")
    private var rows: [(shortcut: Shortcut, action: NSTextField, keys: NSTextField, row: NSStackView)] = []
    private var headings: [(title: String, view: NSTextField)] = []

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 560),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true
        )
        window.title = "Keyboard Shortcuts"
        window.identifier = NSUserInterfaceItemIdentifier("keyboardShortcutsWindow")
        window.minSize = NSSize(width: 480, height: 320)
        super.init(window: window)
        let container = NSView(frame: NSRect(origin: .zero, size: window.contentRect(forFrameRect: window.frame).size))
        let content = makeContent()
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            content.topAnchor.constraint(equalTo: container.topAnchor),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        window.contentView = container
        window.center()
        filterShortcuts()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func makeContent() -> NSView {
        search.placeholderString = "Search shortcuts"
        search.onTextChange = { [weak self] in self?.filterShortcuts() }
        search.setAccessibilityIdentifier("shortcutSearch")
        search.setAccessibilityLabel("Search keyboard shortcuts")

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 7
        stack.translatesAutoresizingMaskIntoConstraints = false
        noResults.textColor = .secondaryLabelColor
        noResults.isHidden = true
        stack.addArrangedSubview(noResults)

        var currentSection = ""
        for shortcut in Self.shortcuts {
            if shortcut.section != currentSection {
                currentSection = shortcut.section
                let heading = NSTextField(labelWithString: currentSection.uppercased())
                heading.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
                heading.textColor = .secondaryLabelColor
                stack.addArrangedSubview(heading)
                headings.append((currentSection, heading))
            }
            let action = NSTextField(wrappingLabelWithString: shortcut.action)
            action.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            action.setAccessibilityIdentifier("shortcutAction")
            let keys = NSTextField(labelWithString: shortcut.keys)
            keys.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            keys.textColor = .secondaryLabelColor
            keys.alignment = .right
            keys.lineBreakMode = .byClipping
            keys.setContentCompressionResistancePriority(.required, for: .horizontal)
            keys.setAccessibilityIdentifier("shortcutKeys")
            keys.setAccessibilityLabel(shortcut.keys)
            let row = NSStackView(views: [action, keys])
            row.orientation = .horizontal
            row.spacing = 20
            row.alignment = .firstBaseline
            stack.addArrangedSubview(row)
            rows.append((shortcut, action, keys, row))
        }
        noResults.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = stack
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: scroll.contentView.bottomAnchor),
        ])

        let content = NSStackView(views: [search, scroll])
        content.orientation = .vertical
        content.spacing = 14
        content.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        scroll.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -40).isActive = true
        return content
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(sender)
        window?.makeFirstResponder(search)
    }

    private func filterShortcuts() {
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        for entry in rows {
            let matches = query.isEmpty || "\(entry.shortcut.section) \(entry.shortcut.action) \(entry.shortcut.keys)"
                .localizedCaseInsensitiveContains(query)
            entry.row.isHidden = !matches
        }
        for heading in headings {
            let index = Self.shortcuts.firstIndex { $0.section == heading.title }!
            let end = Self.shortcuts[index...].prefix { $0.section == heading.title }
            heading.view.isHidden = !rows[index..<(index + end.count)].contains { !$0.row.isHidden }
        }
        noResults.isHidden = rows.contains { !$0.row.isHidden }
    }
}
