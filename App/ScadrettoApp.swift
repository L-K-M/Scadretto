import AppKit
import ScadrettoEngineClient
import ScadrettoViewport
import UniformTypeIdentifiers

@main
@MainActor
final class ScadrettoApp: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private(set) var engineClient: EngineClient?
    private(set) var engineStartupError: String?
    private var settingsWindow: PreviewSettingsWindowController?
    private var shortcutsWindow: KeyboardShortcutsController?
    private let openRecentMenu = NSMenu(title: "Open Recent")

    static func main() {
        let application = NSApplication.shared
        let delegate = ScadrettoApp()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        application.run()
        withExtendedLifetime(delegate) {}
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // AppKit uses the first document controller initialized at launch as its shared one.
        _ = ScadrettoDocumentController()
        UserDefaults.standard.register(defaults: ["showsAxes": true])
        // UI tests start from the default library folders, time limit, 3D mouse settings and
        // window layout.
        if UserDefaults.standard.bool(forKey: "ScadrettoResetPreviewSettings") {
            PreviewSettings.shared.reset()
            ThreeDMouseController.resetSettings()
            DocumentWindowLayout.reset()
        }
        // A hidden default lets UI tests shorten or postpone in-place autosave. Without it AppKit
        // keeps its own schedule, about 15 seconds after an edit on macOS 27.
        let autosaveDelay = UserDefaults.standard.double(forKey: "ScadrettoAutosaveDelay")
        if autosaveDelay > 0 { NSDocumentController.shared.autosavingDelay = autosaveDelay }
        do {
            engineClient = EngineClient(runtime: try WorkerRuntime(bundle: .main))
        } catch {
            engineStartupError = error.localizedDescription
        }
        NSApp.mainMenu = makeMainMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ThreeDMouseController.shared.start()
        #if DEBUG
        DemoScript.startIfRequested()
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        ThreeDMouseController.shared.stop()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let engineClient else { return .terminateNow }
        Task {
            await engineClient.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// The app restores only AppKit's own window and document state, which supports secure coding.
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        do {
            try NSDocumentController.shared.openUntitledDocumentAndDisplay(true)
            return true
        } catch {
            sender.presentError(error)
            return false
        }
    }

    @objc private func showSettings(_ sender: Any?) {
        let controller = settingsWindow ?? PreviewSettingsWindowController()
        settingsWindow = controller
        controller.showWindow(sender)
    }

    @objc private func showKeyboardShortcuts(_ sender: Any?) {
        let controller = shortcutsWindow ?? KeyboardShortcutsController()
        shortcutsWindow = controller
        controller.showWindow(sender)
    }

    /// The text field being typed in, other than the source: the inspector's value, the find
    /// bar, the Go to Line sheet or the shortcut search. Edit > Undo steps back through its own
    /// typing there. The source's edits go through the document's checked history instead, as
    /// does Undo from a field that keeps no history of its own.
    private var focusedTextEditor: NSTextView? {
        guard let window = NSApp.keyWindow, let text = window.firstResponder as? NSTextView,
              text.isEditable, text.allowsUndo, text.undoManager != nil, text.window === window,
              !text.isFieldEditor || text.delegate != nil,
              (window.windowController as? SourceWindowController)?.sourceHasFocus != true else { return nil }
        return text
    }

    /// The key window's document. A sheet or another window in front leaves the source alone.
    private var activeDocument: ScadrettoDocument? {
        NSApp.keyWindow?.windowController?.document as? ScadrettoDocument
    }

    @objc private func undoEditing(_ sender: Any?) {
        if let editor = focusedTextEditor {
            editor.breakUndoCoalescing()
            editor.undoManager?.undo()
        } else {
            activeDocument?.undoSource(sender)
        }
    }

    @objc private func redoEditing(_ sender: Any?) {
        if let editor = focusedTextEditor {
            editor.breakUndoCoalescing()
            editor.undoManager?.redo()
        } else {
            activeDocument?.redoSource(sender)
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undoEditing(_:)):
            if let editor = focusedTextEditor {
                item.title = editor.undoManager?.undoMenuItemTitle ?? "Undo"
                return editor.allowsUndo && editor.undoManager?.canUndo == true
            }
            item.title = activeDocument?.undoSourceTitle ?? "Undo"
            return activeDocument?.canUndoSource == true
        case #selector(redoEditing(_:)):
            if let editor = focusedTextEditor {
                item.title = editor.undoManager?.redoMenuItemTitle ?? "Redo"
                return editor.allowsUndo && editor.undoManager?.canRedo == true
            }
            item.title = activeDocument?.redoSourceTitle ?? "Redo"
            return activeDocument?.canRedoSource == true
        default:
            return true
        }
    }

    private func makeMainMenu() -> NSMenu {
        let menu = NSMenu()
        let app = addMenu("Scadretto", to: menu)
        app.addItem(withTitle: "About Scadretto", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                    keyEquivalent: "")
        app.addItem(.separator())
        let settings = app.addItem(withTitle: "Settings…", action: #selector(showSettings(_:)), keyEquivalent: ",")
        settings.target = self
        app.addItem(.separator())
        let services = addMenu("Services", to: app)
        NSApp.servicesMenu = services
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Scadretto", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)),
                    keyEquivalent: "h").keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Scadretto", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = addMenu("File", to: menu)
        let documents = NSDocumentController.shared
        let new = file.addItem(withTitle: "New", action: #selector(NSDocumentController.newDocument(_:)),
                               keyEquivalent: "n")
        new.target = documents
        let open = file.addItem(withTitle: "Open…", action: #selector(NSDocumentController.openDocument(_:)),
                                keyEquivalent: "o")
        open.target = documents
        let recent = file.addItem(withTitle: "Open Recent", action: nil, keyEquivalent: "")
        recent.submenu = openRecentMenu
        openRecentMenu.delegate = self
        rebuildOpenRecentMenu()
        let window = file.addItem(withTitle: "New Window", action: #selector(ScadrettoDocument.newWindowForDocument(_:)),
                                  keyEquivalent: "n")
        window.keyEquivalentModifierMask = [.command, .option]
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        file.addItem(withTitle: "Save", action: #selector(NSDocument.save(_:)), keyEquivalent: "s")
        let saveAs = file.addItem(withTitle: "Save As…", action: #selector(NSDocument.saveAs(_:)),
                                  keyEquivalent: "s")
        saveAs.keyEquivalentModifierMask = [.command, .shift]
        file.addItem(withTitle: "Revert to Saved", action: #selector(ScadrettoDocument.revertToLastSaved(_:)),
                     keyEquivalent: "")
        file.addItem(.separator())
        file.addItem(withTitle: "Export STL…", action: #selector(ScadrettoDocument.exportSTL(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Reveal in Finder",
                     action: #selector(ScadrettoDocument.revealInFinder(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Copy Path",
                     action: #selector(ScadrettoDocument.copyFilePath(_:)), keyEquivalent: "")

        let edit = addMenu("Edit", to: menu)
        edit.addItem(withTitle: "Undo", action: #selector(undoEditing(_:)), keyEquivalent: "z").target = self
        let redo = edit.addItem(withTitle: "Redo", action: #selector(redoEditing(_:)), keyEquivalent: "z")
        redo.target = self
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Next Syntax Error", action: #selector(SourceWindowController.jumpToNextSyntaxError(_:)),
                     keyEquivalent: "'")
        edit.addItem(.separator())
        // The Find commands act on the source and show it when it is hidden.
        let find = addMenu("Find", to: edit)
        let findActions: [(String, String, NSEvent.ModifierFlags, NSTextFinder.Action)] = [
            ("Find…", "f", [.command], .showFindInterface),
            ("Find and Replace…", "f", [.command, .option], .showReplaceInterface),
            ("Find Next", "g", [.command], .nextMatch),
            ("Find Previous", "g", [.command, .shift], .previousMatch),
            ("Use Selection for Find", "e", [.command], .setSearchString),
        ]
        for (title, key, modifiers, action) in findActions {
            let item = find.addItem(withTitle: title, action: #selector(SourceWindowController.findInSource(_:)),
                                    keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.tag = action.rawValue
        }
        edit.addItem(.separator())
        edit.addItem(withTitle: "Shift Right", action: #selector(SourceEditingActions.shiftRight(_:)), keyEquivalent: "]")
        edit.addItem(withTitle: "Shift Left", action: #selector(SourceEditingActions.shiftLeft(_:)), keyEquivalent: "[")
        edit.addItem(withTitle: "Comment Selection", action: #selector(SourceEditingActions.commentSelection(_:)),
                     keyEquivalent: "/")
        edit.addItem(withTitle: "Go to Line…", action: #selector(SourceWindowController.goToLine(_:)), keyEquivalent: "l")

        let view = addMenu("View", to: menu)
        // The window retitles these Show or Hide as each pane appears or disappears.
        let paneCommands: [(String, String, Selector)] = [
            ("Hide Source", "1", #selector(SourceWindowController.toggleSourcePane(_:))),
            ("Hide Inspector", "2", #selector(SourceWindowController.toggleInspectorPane(_:))),
            ("Hide Evaluation Console", "3", #selector(SourceWindowController.toggleConsolePane(_:))),
        ]
        for (title, key, action) in paneCommands {
            view.addItem(withTitle: title, action: action, keyEquivalent: key).keyEquivalentModifierMask = [.command, .option]
        }
        view.addItem(.separator())
        view.addItem(withTitle: "Frame Model", action: #selector(ScadrettoDocument.frameModel(_:)), keyEquivalent: "0")
        let frameSelection = view.addItem(withTitle: "Frame Selection",
                                          action: #selector(ScadrettoDocument.frameSelection(_:)),
                                          keyEquivalent: "0")
        frameSelection.keyEquivalentModifierMask = [.command, .option]
        let standard = addMenu("Standard Views", to: view)
        for (index, direction) in ViewportStandardView.allCases.enumerated() {
            standard.addItem(withTitle: direction.rawValue.capitalized,
                             action: #selector(ScadrettoDocument.standardView(_:)),
                             keyEquivalent: String(index + 1)).tag = index
        }
        view.addItem(.separator())
        view.addItem(withTitle: "Orthographic Projection", action: #selector(ScadrettoDocument.toggleOrthographic(_:)),
                     keyEquivalent: "")
        view.addItem(withTitle: "Show Edges", action: #selector(ScadrettoDocument.toggleEdges(_:)), keyEquivalent: "")
        view.addItem(withTitle: "Show Axes", action: #selector(ScadrettoDocument.toggleAxes(_:)), keyEquivalent: "")
        view.addItem(withTitle: "Show Grid", action: #selector(ScadrettoDocument.toggleGrid(_:)), keyEquivalent: "")
        view.addItem(withTitle: "Swap Orbit and Pan", action: #selector(ScadrettoDocument.toggleOrbitPan(_:)),
                     keyEquivalent: "")
        view.addItem(withTitle: "Knockout Sounds", action: #selector(ScadrettoDocument.toggleKnockoutSounds(_:)),
                     keyEquivalent: "")
        view.addItem(withTitle: "Wrap Lines", action: #selector(ScadrettoDocument.toggleWrapLines(_:)),
                     keyEquivalent: "")
        let fontSizes = addMenu("Editor Font", to: view)
        for size in [11.0, 12.0, 13.0, 14.0, 16.0, 18.0, 20.0, 24.0] {
            let item = fontSizes.addItem(withTitle: "\(Int(size)) pt",
                                        action: #selector(ScadrettoDocument.setEditorFontSize(_:)),
                                        keyEquivalent: "")
            item.representedObject = NSNumber(value: size)
        }
        let snap = addMenu("Drag Snap", to: view)
        for (title, step) in [("Off", 0.0), ("0.25 model units", 0.25), ("0.5 model units", 0.5), ("1 model unit", 1.0)] {
            snap.addItem(withTitle: title, action: #selector(ScadrettoDocument.setDragSnap(_:)),
                         keyEquivalent: "").representedObject = step
        }
        view.addItem(.separator())
        // NSWindow retitles this Hide Toolbar while the toolbar shows.
        view.addItem(withTitle: "Show Toolbar", action: #selector(NSWindow.toggleToolbarShown(_:)), keyEquivalent: "t")
            .keyEquivalentModifierMask = [.command, .option]
        // AppKit adds Enter Full Screen below these.
        view.addItem(withTitle: "Customize Toolbar…", action: #selector(NSWindow.runToolbarCustomizationPalette(_:)),
                     keyEquivalent: "")

        let model = addMenu("Model", to: menu)
        // The document retitles this Retry Preview after a failed or canceled evaluation.
        model.addItem(withTitle: "Evaluate Preview", action: #selector(ScadrettoDocument.retryPreview(_:)),
                      keyEquivalent: "r")
        model.addItem(withTitle: "Cancel Evaluation", action: #selector(ScadrettoDocument.cancelPreview(_:)), keyEquivalent: "")
        model.addItem(withTitle: "Reveal Selected Source", action: #selector(ScadrettoDocument.revealSelectedInstance(_:)),
                      keyEquivalent: "")
        model.addItem(withTitle: "Model Statistics…", action: #selector(ScadrettoDocument.showModelStatistics(_:)),
                      keyEquivalent: "")
        model.addItem(withTitle: "Reveal in Model", action: #selector(ScadrettoDocument.revealInModel(_:)),
                      keyEquivalent: "o").keyEquivalentModifierMask = [.command, .control]
        model.addItem(withTitle: "Shared-Source Constellation",
                      action: #selector(ScadrettoDocument.toggleConstellation(_:)),
                      keyEquivalent: "l").keyEquivalentModifierMask = [.command, .shift]
        model.addItem(withTitle: "Pin Comparison Cut", action: #selector(ScadrettoDocument.toggleComparison(_:)),
                      keyEquivalent: "c").keyEquivalentModifierMask = [.command, .shift]
        model.addItem(withTitle: "Lift All Knockouts", action: #selector(ScadrettoDocument.toggleLiftAllKnockouts(_:)),
                      keyEquivalent: "k").keyEquivalentModifierMask = [.command, .shift]
        model.addItem(.separator())
        model.addItem(withTitle: "Show Worker Log…", action: #selector(ScadrettoDocument.showWorkerLog(_:)), keyEquivalent: "")

        // AppKit lists the open windows below these items.
        let windows = addMenu("Window", to: menu)
        windows.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windows.addItem(.separator())
        windows.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)),
                        keyEquivalent: "")
        NSApp.windowsMenu = windows

        let help = addMenu("Help", to: menu)
        help.addItem(withTitle: "Open Example", action: #selector(openExample(_:)), keyEquivalent: "").target = self
        help.addItem(.separator())
        help.addItem(withTitle: "Keyboard Shortcuts", action: #selector(showKeyboardShortcuts(_:)), keyEquivalent: "").target = self
        NSApp.helpMenu = help
        return menu
    }

    /// Opens an editable untitled copy of the mounting-plate example. The build copies it from
    /// Tests/Fixtures/mounting-plate.scad; the bundled file itself is never written.
    @objc func openExample(_ sender: Any?) {
        let documents = NSDocumentController.shared
        do {
            guard let url = Bundle.main.url(forResource: "mounting-plate", withExtension: "scad") else {
                throw CocoaError(.fileNoSuchFile, userInfo: [
                    NSLocalizedDescriptionKey: "The example is missing from the application.",
                    NSLocalizedRecoverySuggestionErrorKey: "Reinstall Scadretto.",
                ])
            }
            let type = try documents.typeForContents(of: url)
            let document = try documents.makeUntitledDocument(ofType: type)
            try document.read(from: Data(contentsOf: url), ofType: type)
            document.displayName = "Mounting Plate"
            documents.addDocument(document)
            document.makeWindowControllers()
            document.showWindows()
        } catch {
            NSApp.presentError(error)
        }
    }

    private func addMenu(_ title: String, to parent: NSMenu) -> NSMenu {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: title)
        item.submenu = submenu
        parent.addItem(item)
        return submenu
    }

    /// Rebuilds File > Open Recent from the document controller's recent list.
    /// The menu is populated on open so a newly opened or cleared document is
    /// reflected without restarting the app.
    private func rebuildOpenRecentMenu() {
        openRecentMenu.removeAllItems()
        let urls = Array(NSDocumentController.shared.recentDocumentURLs
            .prefix(NSDocumentController.shared.maximumRecentDocumentCount))
        // Files that share a name also show their folder, so each item says which file it opens.
        let counts = Dictionary(grouping: urls, by: \.lastPathComponent).mapValues(\.count)
        for url in urls {
            let name = url.lastPathComponent
            let folder = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            let title = counts[name, default: 0] > 1 ? "\(name) · \(folder)" : name
            let item = NSMenuItem(title: title, action: #selector(openRecentDocument(_:)),
                                  keyEquivalent: "")
            item.representedObject = url
            item.toolTip = url.path
            item.target = self
            openRecentMenu.addItem(item)
        }
        if !urls.isEmpty { openRecentMenu.addItem(.separator()) }
        let clear = NSMenuItem(title: "Clear Menu",
                               action: #selector(NSDocumentController.clearRecentDocuments(_:)),
                               keyEquivalent: "")
        clear.target = NSDocumentController.shared
        openRecentMenu.addItem(clear)
    }

    @objc private func openRecentDocument(_ sender: Any?) {
        guard let url = (sender as? NSMenuItem)?.representedObject as? URL else { return }
        // A moved or deleted file must say why nothing opened; a cancelled open stays quiet.
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            guard let error, (error as? CocoaError)?.code != .userCancelled else { return }
            NSApp.presentError(error)
        }
    }
}

extension ScadrettoApp: NSMenuDelegate {
    func menuNeedsOpen(_ menu: NSMenu) {
        guard menu === openRecentMenu else { return }
        rebuildOpenRecentMenu()
    }
}
