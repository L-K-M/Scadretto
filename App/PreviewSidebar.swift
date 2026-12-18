import AppKit
import ScadrettoEngineClient
import ScadrettoPlanning

@MainActor
final class PreviewSidebar: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate, NSTextViewDelegate {
    private final class Item: NSObject {
        let instance: InstanceRecord
        let role: OperationRole?
        var children: [Item] = []

        init(instance: InstanceRecord, role: OperationRole?) {
            self.instance = instance
            self.role = role
        }

        var title: String {
            let name = role == .subtracted ? "− \(instance.name)" : instance.name
            return bindings.isEmpty ? name : "\(name)  (\(bindings))"
        }

        /// The loop variables of this occurrence, such as `i = 2`.
        var bindings: String {
            instance.iteration.sorted(by: { $0.key < $1.key }).map {
                "\($0.key) = \($0.value.formatted(.number.grouping(.never)))"
            }.joined(separator: ", ")
        }
    }

    private struct ConsoleRow {
        let text: String
        let group: String
        let fileID: UInt32?
        let span: WireSpan?
    }

    private let instanceOutline = NSOutlineView()
    private let outlineEmpty = NSTextField(wrappingLabelWithString: "No executed instances")
    private let console = NSTextView(usingTextLayoutManager: false)
    private let filter = NSPopUpButton()
    private let diagnosticMenu = NSPopUpButton()
    private let consoleHeading = NSTextField(labelWithString: "Evaluation Console")
    private let candidateList = NSPopUpButton()
    let inspector = DiameterInspector()
    /// The console's heading, diagnostic menu, filter and messages, which the window can hide.
    private let consoleSection = NSStackView()
    var outlineFocusView: NSView { instanceOutline }
    var consoleFocusView: NSView { consoleSection }
    var isConsoleHidden: Bool { consoleSection.isHidden }
    /// Whether an evaluation took the keyboard focus from the outline by disabling it.
    private var outlineLostFocus = false
    /// Whether the shown result has an error, warning or deprecation for the console to show.
    var hasConsoleDiagnostics: Bool {
        result?.diagnostics.contains { [.error, .warning, .deprecated].contains($0.severity) } == true
    }
    private var roots: [Item] = []
    private var byID: [UInt32: Item] = [:]
    private var candidates: [UInt32] = []
    private var result: EvaluationResult?
    private var messages: [ConsoleRow] = []
    private var current = false
    private var selectingOccurrence = false

    var onReveal: ((UInt32, WireSpan?, EvaluationResult) -> Void)?
    var onOccurrence: ((UInt32?) -> Void)?
    var onCandidate: ((UInt32) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        instanceOutline.setAccessibilityIdentifier("sceneOutline")
        instanceOutline.setAccessibilityLabel("Executed instances")
        instanceOutline.dataSource = self
        instanceOutline.delegate = self
        instanceOutline.headerView = nil
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("instance"))
        instanceOutline.addTableColumn(column)
        instanceOutline.outlineTableColumn = column
        instanceOutline.target = self
        instanceOutline.doubleAction = #selector(revealOccurrence)

        let consoleScroll = NSScrollView()
        consoleScroll.hasVerticalScroller = true
        consoleScroll.autohidesScrollers = true
        consoleScroll.documentView = console
        console.isEditable = false
        console.isSelectable = true
        console.textContainerInset = NSSize(width: 6, height: 5)
        console.isRichText = false
        console.autoresizingMask = [.width]
        console.textContainer?.widthTracksTextView = true
        console.setAccessibilityIdentifier("console")
        console.setAccessibilityLabel("Evaluation console")
        console.linkTextAttributes = [.underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
        console.delegate = self

        diagnosticMenu.setAccessibilityLabel("Jump to a diagnostic")
        diagnosticMenu.setAccessibilityIdentifier("modelDiagnostics")
        diagnosticMenu.target = self
        diagnosticMenu.action = #selector(revealDiagnostic)
        filter.addItems(withTitles: ["All messages", "Warnings and errors", "Echo"])
        filter.target = self
        filter.action = #selector(rebuildConsole)
        filter.setAccessibilityLabel("Console message filter")

        let outlineScroll = NSScrollView()
        outlineScroll.hasVerticalScroller = true
        outlineScroll.autohidesScrollers = true
        outlineScroll.documentView = instanceOutline
        outlineEmpty.textColor = .secondaryLabelColor
        outlineEmpty.alignment = .center
        outlineEmpty.setAccessibilityIdentifier("emptyInstances")
        outlineEmpty.translatesAutoresizingMaskIntoConstraints = false
        outlineScroll.addSubview(outlineEmpty)
        NSLayoutConstraint.activate([
            outlineEmpty.centerXAnchor.constraint(equalTo: outlineScroll.centerXAnchor),
            outlineEmpty.centerYAnchor.constraint(equalTo: outlineScroll.centerYAnchor),
            outlineEmpty.widthAnchor.constraint(equalTo: outlineScroll.widthAnchor, constant: -24),
        ])

        let instancesHeading = NSTextField(labelWithString: "Instances")
        instancesHeading.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
        let propertiesHeading = NSTextField(labelWithString: "Properties")
        propertiesHeading.font = instancesHeading.font
        consoleHeading.font = instancesHeading.font
        candidateList.setAccessibilityIdentifier("candidateList")
        candidateList.setAccessibilityLabel("Matching surface instances")
        candidateList.target = self
        candidateList.action = #selector(chooseCandidate)
        candidateList.isHidden = true
        for view in [consoleHeading, diagnosticMenu, filter, consoleScroll] { consoleSection.addArrangedSubview(view) }
        consoleSection.orientation = .vertical
        consoleSection.alignment = .leading
        consoleSection.spacing = 6
        let panel = NSStackView(views: [instancesHeading, outlineScroll, candidateList, propertiesHeading, inspector,
                                       consoleSection])
        panel.orientation = .vertical
        panel.alignment = .leading
        panel.spacing = 6
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            panel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            panel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            outlineScroll.widthAnchor.constraint(equalTo: panel.widthAnchor),
            outlineScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 90),
            consoleSection.widthAnchor.constraint(equalTo: panel.widthAnchor),
            consoleScroll.widthAnchor.constraint(equalTo: panel.widthAnchor),
            consoleScroll.heightAnchor.constraint(equalTo: outlineScroll.heightAnchor, multiplier: 0.65),
            diagnosticMenu.widthAnchor.constraint(lessThanOrEqualTo: panel.widthAnchor),
            candidateList.widthAnchor.constraint(lessThanOrEqualTo: panel.widthAnchor),
            inspector.widthAnchor.constraint(equalTo: panel.widthAnchor),
            filter.widthAnchor.constraint(lessThanOrEqualTo: panel.widthAnchor),
        ])
        // A committed or discarded edit leaves the field, so Edit > Undo reaches the document's
        // history again. The outline takes the keyboard, and when an evaluation disables it,
        // setCurrent hands the keyboard back with the result.
        inspector.onFinishEditing = { [weak self] in
            guard let self, let window else { return }
            if !window.makeFirstResponder(instanceOutline) { window.makeFirstResponder(nil) }
        }
        setCurrent(false)
        rebuildDiagnostics()
        rebuildConsole()
    }

    required init?(coder: NSCoder) { nil }

    func setConsoleHidden(_ hidden: Bool) {
        consoleSection.isHidden = hidden
    }

    func show(result: EvaluationResult, instances: [InstanceRecord], operations: [OperationRecord]) {
        self.result = result
        let visibleInstances = result.scene?.mesh == nil
            && instances.allSatisfy({ $0.name == "group" && $0.span == nil }) ? [] : instances
        var roles: [UInt32: OperationRole] = [:]
        for operation in operations {
            for child in operation.children { roles[child.instanceID] = child.role }
        }
        byID = [:]
        roots = []
        for instance in visibleInstances {
            let item = Item(instance: instance, role: roles[instance.id])
            if let parent = instance.parent.flatMap({ byID[$0] }) {
                parent.children.append(item)
            } else {
                roots.append(item)
            }
            byID[instance.id] = item
        }
        instanceOutline.reloadData()
        for root in roots {
            instanceOutline.expandItem(root)
            let visibleOperands: [Item]
            if root.children.count == 1 {
                let child = root.children[0]
                instanceOutline.expandItem(child)
                visibleOperands = child.children
            } else {
                visibleOperands = root.children
            }
            for operand in visibleOperands where ["for", "intersection_for"].contains(operand.instance.name) {
                instanceOutline.expandItem(operand)
            }
        }
        instanceOutline.deselectAll(nil)
        outlineEmpty.isHidden = !roots.isEmpty
        showCandidates([])

        messages = result.console.map {
            ConsoleRow(text: $0.text, group: $0.group, fileID: $0.fileID ?? $0.span?.fileID, span: $0.span)
        }
        if result.droppedConsoleMessages > 0 {
            messages.append(ConsoleRow(text: "\(result.droppedConsoleMessages) messages omitted.",
                                       group: "warning", fileID: nil, span: nil))
        }
        rebuildDiagnostics()
        rebuildConsole()
        setCurrent(true)
    }

    func setCurrent(_ isCurrent: Bool) {
        current = isCurrent
        // Before the outline is disabled, so a discarded draft can hand it the focus.
        if !isCurrent { inspector.disableEditing() }
        // Disabling the outline gives its keyboard focus to the window. The result hands it back
        // unless the focus has moved on or the inspector has been hidden since.
        if !isCurrent, let window, window.firstResponder === instanceOutline { outlineLostFocus = true }
        instanceOutline.isEnabled = isCurrent
        if isCurrent, outlineLostFocus {
            outlineLostFocus = false
            if let window, window.firstResponder === window, !instanceOutline.isHiddenOrHasHiddenAncestor {
                window.makeFirstResponder(instanceOutline)
            }
        }
        consoleHeading.stringValue = !isCurrent && result != nil ? "Evaluation Console · Out of Date" : "Evaluation Console"
        diagnosticMenu.isEnabled = isCurrent && !(result?.diagnostics.isEmpty ?? true)
        candidateList.isEnabled = isCurrent
    }

    func showCandidates(_ ids: [UInt32]) {
        candidates = ids
        candidateList.removeAllItems()
        candidateList.isHidden = candidates.isEmpty
        guard !candidates.isEmpty else { return }
        candidateList.addItem(withTitle: "Choose a matching surface")
        for id in candidates {
            let title = byID[id]?.title ?? "Instance \(id)"
            candidateList.addItem(withTitle: "\(title) · \(id)")
        }
        candidateList.selectItem(at: 0)
    }

    @objc private func chooseCandidate() {
        let index = candidateList.indexOfSelectedItem - 1
        guard current, candidates.indices.contains(index) else { return }
        let id = candidates[index]
        showCandidates([])
        selectOccurrence(id)
        onCandidate?(id)
    }

    func selectOccurrence(_ id: UInt32?) {
        selectingOccurrence = true
        defer { selectingOccurrence = false }
        guard let id, let item = byID[id] else {
            instanceOutline.deselectAll(nil)
            return
        }
        var ancestors: [Item] = []
        var parent = item.instance.parent
        while let id = parent, let item = byID[id] {
            ancestors.append(item)
            parent = item.instance.parent
        }
        for parent in ancestors.reversed() { instanceOutline.expandItem(parent) }
        let row = instanceOutline.row(forItem: item)
        guard row >= 0 else { return }
        instanceOutline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        instanceOutline.scrollRowToVisible(row)
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !selectingOccurrence, current else { return }
        showCandidates([])
        onOccurrence?(selectedInstance?.id)
    }

    private func rebuildDiagnostics() {
        diagnosticMenu.removeAllItems()
        let diagnostics = result?.diagnostics ?? []
        let title = switch diagnostics.count {
        case 0: "No diagnostics"
        case 1: "1 diagnostic"
        default: "\(diagnostics.count) diagnostics"
        }
        diagnosticMenu.addItem(withTitle: title)
        for (index, diagnostic) in diagnostics.enumerated() {
            let line = diagnostic.message.split(whereSeparator: \.isNewline).first.map(String.init) ?? diagnostic.message
            let summary = String(line.prefix(75))
            diagnosticMenu.addItem(withTitle: "\(diagnostic.severity.rawValue.capitalized) · \(summary)")
            diagnosticMenu.lastItem?.tag = index + 1
        }
        diagnosticMenu.selectItem(at: 0)
        diagnosticMenu.isHidden = diagnostics.isEmpty
    }

    @objc private func revealDiagnostic() {
        guard let result, let tag = diagnosticMenu.selectedItem?.tag, tag > 0 else { return }
        diagnosticMenu.selectItem(at: 0)
        let diagnostic = result.diagnostics[tag - 1]
        if let file = diagnostic.fileID ?? diagnostic.span?.fileID { onReveal?(file, diagnostic.span, result) }
    }

    @objc private func rebuildConsole() {
        let content = NSMutableAttributedString()
        let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        for (index, row) in messages.enumerated() {
            let group = row.group.lowercased()
            if filter.indexOfSelectedItem == 1 && ["echo", "trace"].contains(group) { continue }
            if filter.indexOfSelectedItem == 2 && group != "echo" { continue }
            var attributes: [NSAttributedString.Key: Any] = [.font: font,
                                                              .foregroundColor: Self.consoleColor(for: group)]
            if row.fileID != nil { attributes[.link] = NSNumber(value: index) }
            content.append(NSAttributedString(string: row.text + "\n", attributes: attributes))
        }
        if content.length == 0 {
            let text = messages.isEmpty ? "No evaluation messages." : "No messages for this filter."
            content.append(NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]))
        }
        console.textStorage?.setAttributedString(content)
    }

    /// Severity colors make warnings and errors scannable without changing
    /// the message text or the existing filter.
    private static func consoleColor(for group: String) -> NSColor {
        switch group {
        case "error": return .systemRed
        case "warning": return .systemOrange
        case "deprecated": return .systemPurple
        case "echo", "trace": return .secondaryLabelColor
        default: return .labelColor
        }
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard current, let result, let number = link as? NSNumber, messages.indices.contains(number.intValue) else {
            return true
        }
        let row = messages[number.intValue]
        if let file = row.fileID { onReveal?(file, row.span, result) }
        return true
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Item)?.children.count ?? roots.count
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !((item as? Item)?.children.isEmpty ?? true)
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? Item)?.children ?? roots)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let item = item as? Item else { return nil }
        let cell = outlineView.makeView(withIdentifier: InstanceCell.identifier, owner: self) as? InstanceCell
            ?? InstanceCell()
        cell.show(name: item.role == .subtracted ? "− \(item.instance.name)" : item.instance.name,
                  bindings: item.bindings, symbol: InstanceCell.symbol(for: item.instance.name),
                  subtracted: item.role == .subtracted, accessibilityTitle: item.title)
        return cell
    }

    var canRevealOccurrence: Bool { selectedInstance?.span != nil }

    private var selectedInstance: InstanceRecord? {
        guard current, instanceOutline.selectedRow >= 0 else { return nil }
        return (instanceOutline.item(atRow: instanceOutline.selectedRow) as? Item)?.instance
    }

    @objc func revealOccurrence() {
        guard let result, let span = selectedInstance?.span else { return }
        onReveal?(span.fileID, span, result)
    }
}

/// An outline row: a symbol for the kind of instance, its name, and its loop variables after it
/// in secondary text. The row keeps the plain title as its accessibility label.
@MainActor
private final class InstanceCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("instanceCell")
    private static let fallbackSymbol = "cube.transparent"

    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.setAccessibilityElement(false)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(icon)
        addSubview(label)
        imageView = icon
        textField = label
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 4),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func show(name: String, bindings: String, symbol: String, subtracted: Bool, accessibilityTitle: String) {
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: Self.fallbackSymbol, accessibilityDescription: nil)
        // A subtracted operand is a cutter; its symbol says so in red, its name with a minus sign.
        icon.contentTintColor = subtracted ? .systemRed : .secondaryLabelColor
        let text = NSMutableAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize), .foregroundColor: NSColor.labelColor,
        ])
        if !bindings.isEmpty {
            text.append(NSAttributedString(string: "  \(bindings)", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]))
        }
        label.attributedStringValue = text
        label.toolTip = accessibilityTitle
        label.setAccessibilityLabel(accessibilityTitle)
    }

    /// The SF Symbol for an executed module: what a primitive draws, what an operation does to
    /// its children, or a generic module symbol for the program's own modules.
    static func symbol(for name: String) -> String {
        switch name {
        case "cube": "cube"
        case "cylinder": "cylinder"
        case "sphere": "globe"
        case "polyhedron": "hexagon"
        case "square": "square"
        case "circle": "circle"
        case "polygon": "pentagon"
        case "text": "textformat"
        case "translate": "arrow.up.and.down.and.arrow.left.and.right"
        case "rotate": "rotate.3d"
        case "scale", "resize": "arrow.up.left.and.arrow.down.right"
        case "mirror": "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case "multmatrix": "squareshape.split.2x2"
        case "color": "paintpalette"
        case "union": "plus.square"
        case "difference": "minus.square"
        case "intersection": "square.on.square"
        case "hull": "seal"
        case "minkowski": "circle.hexagongrid"
        case "for", "intersection_for", "each": "repeat"
        case "if", "else": "arrow.triangle.branch"
        case "linear_extrude": "square.stack.3d.up"
        case "rotate_extrude": "arrow.clockwise.circle"
        case "projection": "square.dashed"
        case "offset": "square.dashed.inset.filled"
        case "children": "arrow.turn.down.right"
        case "group": "square.stack"
        case "import": "square.and.arrow.down"
        case "surface": "mountain.2"
        case "render": "cube.transparent"
        case "echo": "text.bubble"
        case "assert": "checkmark.shield"
        case "let", "assign": "equal.square"
        default: "curlybraces.square"
        }
    }
}

struct DiameterInspection {
    /// The evaluated property a value belongs to. A refresh for the same target and value keeps
    /// the text being typed; any other refresh discards it.
    struct Target: Equatable {
        let scene: UUID
        let instance: UInt32
        let property: String
    }

    let title: String
    var target: Target?
    var property = "Diameter"
    var fieldIdentifier = "diameterField"
    var choices: [String] = []
    var selectedChoice: Int?
    var binding = ""
    var scope = ""
    var value: Double?
    var writable = false
    var detail = ""
}

@MainActor
final class DiameterInspector: NSStackView, NSTextFieldDelegate {
    private let title = NSTextField(labelWithString: "")
    private let binding = NSTextField(wrappingLabelWithString: "")
    private let scope = NSTextField(wrappingLabelWithString: "")
    private let choices = NSPopUpButton()
    private let dimension = NSTextField(labelWithString: "Diameter")
    private let field = NSTextField()
    private let empty = NSTextField(wrappingLabelWithString: "Select an instance or click the model to inspect its properties.")
    private let fieldRow = NSStackView()
    private let detail = NSTextField(wrappingLabelWithString: "")
    private var inspection: DiameterInspection?
    /// The selection and property VoiceOver last heard about, so a refresh of the same
    /// selection after an evaluation stays quiet.
    private var announcedSelection: (title: String, property: String)?

    /// Applies typed text and returns whether the field is done with it.
    var onCommit: ((String) -> Bool)?
    var onChoice: ((Int) -> Void)?
    /// Called when editing ends without the field keeping the focus.
    var onFinishEditing: (() -> Void)?

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 4
        // A group keeps the labels and field inside reachable and carries the summary as its value.
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("inspector")
        setAccessibilityLabel("Property inspector")
        title.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
        title.lineBreakMode = .byTruncatingTail
        title.setAccessibilityIdentifier("inspectorSelection")
        binding.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        scope.setAccessibilityIdentifier("targetScope")
        detail.textColor = .secondaryLabelColor
        detail.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        detail.setAccessibilityIdentifier("editStatus")
        empty.textColor = .secondaryLabelColor
        empty.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        choices.target = self
        choices.action = #selector(changeProperty)
        choices.setAccessibilityIdentifier("propertyChoice")
        choices.setAccessibilityLabel("Choose a property")
        choices.lineBreakMode = .byTruncatingTail

        fieldRow.orientation = .horizontal
        fieldRow.alignment = .firstBaseline
        dimension.lineBreakMode = .byTruncatingTail
        dimension.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        fieldRow.addArrangedSubview(dimension)
        field.cell = PropertyFieldCell(textCell: "")
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.drawsBackground = true
        field.target = self
        field.action = #selector(commit)
        field.delegate = self
        field.setAccessibilityIdentifier("diameterField")
        field.setAccessibilityLabel("Diameter in model units")
        field.setAccessibilityHelp("Press Return to apply the value or Escape to discard it.")
        field.widthAnchor.constraint(equalToConstant: 72).isActive = true
        fieldRow.addArrangedSubview(field)
        for view in [empty, title, choices, binding, scope, fieldRow, detail] {
            addArrangedSubview(view)
            view.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor).isActive = true
        }
        show(nil)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ inspection: DiameterInspection?) {
        // A refresh of the same evaluated value, such as a new frame, keeps the text being typed.
        if self.inspection?.target != inspection?.target || self.inspection?.value != inspection?.value {
            discardDraft()
        }
        self.inspection = inspection
        empty.isHidden = inspection != nil
        guard let inspection else {
            for view in [title, choices, binding, scope, fieldRow, detail] { view.isHidden = true }
            setAccessibilityValue(nil)
            announcedSelection = nil
            return
        }
        let summary = Self.summary(of: inspection)
        setAccessibilityValue(summary)
        if announcedSelection.map({ $0 != (inspection.title, inspection.property) }) ?? true {
            announcedSelection = (inspection.title, inspection.property)
            Announcements.post(summary)
        }
        if choices.itemTitles != inspection.choices {
            choices.removeAllItems()
            choices.addItems(withTitles: inspection.choices)
        }
        // Without a selection even a single property needs an explicit choice.
        choices.isHidden = inspection.choices.isEmpty
            || (inspection.choices.count == 1 && inspection.selectedChoice != nil)
        // The popup chooses the target property, so it is editable exactly when
        // the value field is. A stale scene or an active composition disables both.
        choices.isEnabled = inspection.writable
        choices.selectItem(at: inspection.selectedChoice ?? -1)
        for (label, text) in [(title, inspection.title), (binding, inspection.binding),
                              (scope, inspection.scope), (detail, inspection.detail)] {
            label.stringValue = text
            label.toolTip = text
            label.isHidden = text.isEmpty
        }
        fieldRow.isHidden = inspection.value == nil
        dimension.stringValue = inspection.property
        field.setAccessibilityIdentifier(inspection.fieldIdentifier)
        field.setAccessibilityLabel(inspection.property)
        if field.currentEditor() == nil { field.stringValue = committedValue }
        field.isEnabled = inspection.writable
    }

    /// The breadcrumb, property, evaluated value and scope in one line, or what the selection
    /// needs next when it has no value.
    private static func summary(of inspection: DiameterInspection) -> String {
        let value = inspection.value.map { "\(inspection.property) \(PropertyEntry.text(of: $0))" }
        let next = value == nil ? inspection.detail : ""
        return [inspection.title, value ?? "", inspection.scope, next].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    func disableEditing() {
        discardDraft()
        choices.isEnabled = false
        field.isEnabled = false
    }

    func showPreview(_ diameter: Double?) {
        if let diameter, let initial = inspection?.value {
            detail.stringValue = "Preview · \(PropertyEntry.text(of: initial)) → \(PropertyEntry.text(of: diameter))"
            detail.isHidden = false
        } else {
            showMessage(inspection?.detail ?? "")
        }
    }

    func showMessage(_ text: String) {
        detail.stringValue = text
        detail.isHidden = text.isEmpty
    }

    /// The evaluated value as the field shows it.
    private var committedValue: String {
        inspection?.value.map { PropertyEntry.text(of: $0) } ?? ""
    }

    /// Ends any typing in the field and shows the evaluated value again.
    private func discardDraft() {
        if field.currentEditor() != nil {
            field.abortEditing()
            onFinishEditing?()
        }
        field.stringValue = committedValue
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        // Only Return applies a value. Tab or a click elsewhere leaves the evaluated one, and
        // drops any message about the discarded text.
        let movement = notification.userInfo?["NSTextMovement"] as? Int
        guard movement != NSTextMovement.return.rawValue else { return }
        field.stringValue = committedValue
        showMessage(inspection?.detail ?? "")
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            discardDraft()
            showMessage(inspection?.detail ?? "")
        case #selector(NSResponder.insertNewline(_:)):
            // Read the typed text here: ending the edit puts the evaluated value back.
            apply(textView.string)
        default:
            return false
        }
        return true
    }

    /// The field's action, which VoiceOver's press sends.
    @objc private func commit() { apply(field.currentEditor()?.string ?? field.stringValue) }

    /// An applied or unchanged value ends the edit; a rejected one stays to be corrected.
    private func apply(_ text: String) {
        if onCommit?(text) == true { discardDraft() }
    }

    #if DEBUG
    func focusFieldForDemo() { window?.makeFirstResponder(field) }

    var demoDescription: String {
        let editing = field.currentEditor().map { " editing \"\($0.string)\"" } ?? ""
        return "\(isHidden ? "hidden" : "shown") field \"\(field.stringValue)\"\(editing)"
            + "\(field.isEnabled ? "" : " disabled") empty hint \(empty.isHidden ? "hidden" : "shown")"
            + " detail \"\(detail.isHidden ? "" : detail.stringValue)\""
    }
    #endif
    @objc private func changeProperty() {
        onChoice?(choices.indexOfSelectedItem)
    }
}

/// Gives the property field its own field editor, so a draft has its own undo history.
private final class PropertyFieldCell: NSTextFieldCell {
    private let editor: PropertyFieldEditor = {
        let editor = PropertyFieldEditor(usingTextLayoutManager: false)
        editor.isFieldEditor = true
        editor.allowsUndo = true
        return editor
    }()

    override func fieldEditor(for controlView: NSView) -> NSTextView? { editor }
}

/// Undo while typing a value steps back through the draft. Only Return writes the value, as one
/// change in the document's history; the draft's own steps end with the edit.
private final class PropertyFieldEditor: NSTextView {
    private let draftHistory = UndoManager()

    override var undoManager: UndoManager? { draftHistory }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        draftHistory.removeAllActions()
        return true
    }
}
