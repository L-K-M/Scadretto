#if DEBUG
import AppKit

/// Debug builds only: replays a short input script against the first document window, so
/// interaction can be recorded on a Mac where nobody is at the controls. Mouse and key events go
/// to the viewport's own event handlers, the code real input reaches after window routing.
///
/// Set `SCADRETTO_DEMO_SCRIPT` to a file of lines, in viewport points (top-left origin):
///
///     wait 1.0
///     move 300 310
///     click 288 314
///     drag 300 310 340 310 0.8      (from, to, seconds; append "shift" for Shift)
///     key escape | key space-down | key space-up
///     press return | press escape | press tab | press ctrl-tab | press ctrl-shift-tab  (to the focused view)
///     focus field                   (the inspector's value field)
///     type 4,5                      (text typed into the focused view)
///     undo | redo                   (Edit > Undo or Redo, whatever they currently say)
///     menu Model "Lift All Knockouts"
///     menu Edit "Find" "Find…"      (a submenu item, by its titles)
///     choose "Pitch"                (an item of the first pop-up button that offers it)
///     scroll 300 310 3              (mouse wheel lines at a point)
///     action undoSource:            (a document action, as its menu item would send it)
///     snapshot NAME                 (the window's AppKit views, for overlays the frames lack)
///     state NAME                    (pane frames, focus, toolbar and View menu, as notes)
///     resize 900 600                (the window's content size, in points)
@MainActor
enum DemoScript {
    static func startIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["SCADRETTO_DEMO_SCRIPT"],
              let text = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            // A click on an inactive window only activates it; start from a key window.
            NSApp.activate()
            viewport?.window?.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(300))
            for line in lines {
                FileHandle.standardError.write(Data("demo: \(line)\n".utf8))
                await run(line)
            }
        }
    }

    /// Writes an app event to standard error beside the script's own lines, so a recording can
    /// be checked against what the app reported. Silent unless a script is running.
    static func note(_ message: String) {
        guard ProcessInfo.processInfo.environment["SCADRETTO_DEMO_SCRIPT"] != nil else { return }
        FileHandle.standardError.write(Data("demo: \(message)\n".utf8))
    }

    private static var viewport: NSView? {
        let controller = NSApp.orderedWindows.lazy.compactMap { $0.windowController as? SourceWindowController }.first
        return controller?.previewWorkspace.viewport
    }

    private static func run(_ line: String) async {
        let parts = line.split(separator: " ").map(String.init)
        let numbers = parts.dropFirst().compactMap(Double.init)
        switch parts.first {
        case "wait":
            try? await Task.sleep(for: .seconds(numbers.first ?? 0.5))
        case "move":
            guard numbers.count >= 2 else { return }
            send(.mouseMoved, at: CGPoint(x: numbers[0], y: numbers[1]))
        case "click":
            guard numbers.count >= 2 else { return }
            let point = CGPoint(x: numbers[0], y: numbers[1])
            send(.mouseMoved, at: point)
            send(.leftMouseDown, at: point)
            try? await Task.sleep(for: .milliseconds(60))
            send(.leftMouseUp, at: point)
        case "drag":
            guard numbers.count >= 4 else { return }
            let start = CGPoint(x: numbers[0], y: numbers[1])
            let end = CGPoint(x: numbers[2], y: numbers[3])
            let seconds = numbers.count > 4 ? numbers[4] : 0.6
            let flags: NSEvent.ModifierFlags = parts.contains("shift") ? .shift : []
            send(.mouseMoved, at: start)
            send(.leftMouseDown, at: start, flags: flags)
            let steps = max(Int(seconds * 60), 2)
            for step in 1...steps {
                try? await Task.sleep(for: .seconds(seconds / Double(steps)))
                let t = Double(step) / Double(steps)
                let eased = t * t * (3 - 2 * t)
                send(.leftMouseDragged, at: CGPoint(x: start.x + (end.x - start.x) * eased,
                                                    y: start.y + (end.y - start.y) * eased), flags: flags)
            }
            try? await Task.sleep(for: .milliseconds(120))
            send(.leftMouseUp, at: end, flags: flags)
        case "scroll":
            // A mouse wheel notch zooms about the pointer.
            guard numbers.count >= 3, let viewport, let window = viewport.window,
                  let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                      wheel1: Int32(numbers[2]), wheel2: 0, wheel3: 0) else { return }
            // An event made from a CGEvent has no window, so its location reads as window
            // coordinates only when the global point is chosen to match them.
            let location = viewport.convert(CGPoint(x: numbers[0], y: numbers[1]), to: nil)
            let height = NSScreen.screens.first?.frame.maxY ?? window.frame.maxY
            wheel.location = CGPoint(x: location.x, y: height - location.y)
            if let event = NSEvent(cgEvent: wheel) { viewport.scrollWheel(with: event) }
        case "key":
            key(parts.count > 1 ? parts[1] : "")
        case "press":
            press(parts.count > 1 ? parts[1] : "")
        case "focus":
            (viewport?.window?.windowController as? SourceWindowController)?.previewWorkspace.sidebar.inspector
                .focusFieldForDemo()
        case "type":
            // The key window's field when a sheet such as Go to Line is up.
            guard let text = (NSApp.keyWindow ?? viewport?.window)?.firstResponder as? NSTextView else { return }
            text.insertText(String(line.dropFirst("type ".count)), replacementRange: text.selectedRange())
        case "undo", "redo":
            let edit = NSApp.mainMenu?.items.first(where: { $0.title == "Edit" })?.submenu
            guard let item = edit?.items[parts[0] == "undo" ? 0 : 1], let action = item.action else { return }
            edit?.update()
            note("\(parts[0]): \(item.title)\(item.isEnabled ? "" : " (disabled)")")
            if item.isEnabled { NSApp.sendAction(action, to: item.target, from: item) }
        case "choose":
            // Picks an item in the first pop-up button that offers it, as a click would.
            let title = line.split(separator: "\"").map(String.init).dropFirst().first ?? ""
            guard let root = viewport?.window?.contentView,
                  let popup = popups(in: root).first(where: { $0.itemTitles.contains(title) }) else { return }
            popup.selectItem(withTitle: title)
            if let action = popup.action { NSApp.sendAction(action, to: popup.target, from: popup) }
        case "snapshot":
            snapshot(named: parts.count > 1 ? parts[1] : "window")
        case "action":
            guard parts.count > 1 else { return }
            let document = (viewport?.window?.windowController as? SourceWindowController)?.document
            NSApp.sendAction(Selector(parts[1]), to: document, from: nil)
        case "menu":
            // The quoted titles sit at the odd indexes: menu Edit "Find" "Find…".
            let titles = line.split(separator: "\"", omittingEmptySubsequences: false).map(String.init)
                .enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
            guard parts.count > 1, var menu = NSApp.mainMenu?.items.first(where: { $0.title == parts[1] })?.submenu,
                  !titles.isEmpty else { return }
            validate(menu)
            var found: NSMenuItem?
            for title in titles {
                guard let item = menu.items.first(where: { $0.title == title }) else { return }
                found = item
                if let submenu = item.submenu {
                    validate(submenu)
                    menu = submenu
                }
            }
            guard let item = found, let action = item.action else { return }
            // Without a key window the responder chain stops short of the window and document.
            let controller = viewport?.window?.windowController
            let target = item.target ?? (controller?.responds(to: action) == true ? controller : controller?.document)
            NSApp.sendAction(action, to: target, from: item)
        case "state":
            noteState(parts.count > 1 ? parts[1] : "state")
        case "resize":
            guard numbers.count >= 2, let window = viewport?.window else { return }
            window.setContentSize(NSSize(width: numbers[0], height: numbers[1]))
        default:
            break
        }
    }

    /// Overlays such as the constellation and the caliper are AppKit views, which the Metal frame
    /// capture leaves out. This renders the window's views into snapshot-NAME.png in the capture
    /// directory and notes the viewport's rectangle in its pixels, so the overlay can be laid
    /// over the frame drawn at the same moment. The viewport's own Metal content stays empty.
    private static func snapshot(named name: String) {
        guard let directory = ProcessInfo.processInfo.environment["SCADRETTO_FRAME_CAPTURE_DIR"],
              let viewport, let content = viewport.window?.contentView,
              let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return }
        content.cacheDisplay(in: content.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: directory).appending(path: "snapshot-\(name).png"))
        let scale = CGFloat(bitmap.pixelsWide) / max(content.bounds.width, 1)
        var rect = content.convert(viewport.bounds, from: viewport)
        if !content.isFlipped { rect.origin.y = content.bounds.height - rect.maxY }
        note("snapshot \(name): viewport at \(Int(rect.minX * scale)),\(Int(rect.minY * scale)) "
            + "\(Int(rect.width * scale))x\(Int(rect.height * scale)) px")
    }

    /// Notes what a check of the window layout needs: each split pane's frame and visibility,
    /// the focused view, the toolbar items, and the View and Model menus as validation leaves them.
    private static func noteState(_ name: String) {
        guard let window = viewport?.window, let content = window.contentView else { return }
        if let split = content.subviews.first(where: { $0 is NSSplitView }) as? NSSplitView {
            let panes = split.arrangedSubviews.map { view in
                "\(type(of: view)) x=\(Int(view.frame.minX)) w=\(Int(view.frame.width))\(view.isHidden ? " hidden" : "")"
            }
            note("\(name) split w=\(Int(split.bounds.width)): " + panes.joined(separator: ", "))
        }
        note("\(name) focus: \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "none")"
            + "\(NSApp.keyWindow === window ? "" : " (window not key)")")
        if let inspector = (window.windowController as? SourceWindowController)?.previewWorkspace.sidebar.inspector {
            note("\(name) inspector: \(inspector.demoDescription)")
        }
        if let edit = NSApp.mainMenu?.items.first(where: { $0.title == "Edit" })?.submenu {
            edit.update()
            note("\(name) Edit: " + edit.items.prefix(2).map { "\($0.title)\($0.isEnabled ? "" : " (disabled)")" }
                .joined(separator: " | "))
        }
        let tools = window.toolbar?.items.map { item in
            "\(item.itemIdentifier.rawValue.replacingOccurrences(of: "Scadretto.", with: ""))"
                + "\(item.isEnabled ? "" : " disabled")\(item.toolTip.map { " [\($0)]" } ?? "")"
        } ?? []
        note("\(name) toolbar: " + tools.joined(separator: ", "))
        for title in ["View", "Model"] {
            guard let menu = NSApp.mainMenu?.items.first(where: { $0.title == title })?.submenu else { continue }
            validate(menu)
            let items = menu.items.filter { !$0.isSeparatorItem }.prefix(title == "View" ? 40 : 3).map {
                "\($0.title)\($0.isEnabled ? "" : " (disabled)")"
            }
            note("\(name) \(title): " + items.joined(separator: " | "))
            for item in menu.items where item.action == #selector(NSWindow.toggleFullScreen(_:)) {
                note("\(name) \(item.title) key: \(item.keyEquivalentModifierMask.rawValue) \(item.keyEquivalent.debugDescription)")
            }
        }
    }

    /// Validates a menu as a key window would. A window that is not key, because the app could
    /// not activate, leaves the window controller out of AppKit's own validation.
    private static func validate(_ menu: NSMenu) {
        menu.update()
        guard let controller = viewport?.window?.windowController as? SourceWindowController else { return }
        for item in menu.items where item.target == nil {
            guard let action = item.action else { continue }
            if controller.responds(to: action) {
                item.isEnabled = controller.validateMenuItem(item)
            } else if let document = controller.document as? ScadrettoDocument, document.responds(to: action) {
                item.isEnabled = document.validateUserInterfaceItem(item)
            }
        }
    }

    private static func popups(in view: NSView) -> [NSPopUpButton] {
        (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap(popups)
    }

    private static func send(_ type: NSEvent.EventType, at viewportPoint: CGPoint, flags: NSEvent.ModifierFlags = []) {
        guard let viewport, let window = viewport.window else { return }
        let location = viewport.convert(viewportPoint, to: nil)
        guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: flags,
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                             clickCount: type == .mouseMoved ? 0 : 1, pressure: 1) else { return }
        // An app launched in the background may not be allowed to become active, and an
        // inactive window drops mouse events, so hand them to the viewport's own handlers.
        switch type {
        case .leftMouseDown: viewport.mouseDown(with: event)
        case .leftMouseDragged: viewport.mouseDragged(with: event)
        case .leftMouseUp: viewport.mouseUp(with: event)
        case .mouseMoved: viewport.mouseMoved(with: event)
        default: window.sendEvent(event)
        }
    }

    /// A key press delivered to the focused view, as the window would deliver it.
    private static func press(_ name: String) {
        guard let window = viewport?.window, let responder = window.firstResponder else { return }
        let (characters, code, flags): (String, UInt16, NSEvent.ModifierFlags) = switch name {
        case "return": ("\r", 36, [])
        case "tab": ("\t", 48, [])
        case "escape": ("\u{1b}", 53, [])
        case "ctrl-tab": ("\t", 48, .control)
        case "ctrl-shift-tab": ("\t", 48, [.control, .shift])
        default: ("", 0, [])
        }
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, characters: characters,
                                           charactersIgnoringModifiers: characters, isARepeat: false,
                                           keyCode: code) else { return }
        responder.keyDown(with: event)
    }

    private static func key(_ name: String) {
        guard let viewport, let window = viewport.window else { return }

        let (characters, code, type): (String, UInt16, NSEvent.EventType) = switch name {
        case "escape": ("\u{1b}", 53, .keyDown)
        case "space-down": (" ", 49, .keyDown)
        case "space-up": (" ", 49, .keyUp)
        default: ("", 0, .keyDown)
        }
        window.makeFirstResponder(viewport)
        guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, characters: characters,
                                           charactersIgnoringModifiers: characters, isARepeat: false,
                                           keyCode: code) else { return }
        if type == .keyUp { viewport.keyUp(with: event) } else { viewport.keyDown(with: event) }
    }
}
#endif
