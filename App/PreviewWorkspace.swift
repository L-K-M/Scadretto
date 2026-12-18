import AppKit
import MetalKit
import ScadrettoEngineClient
import ScadrettoViewport

@MainActor
final class PreviewWorkspace {
    /// The evaluation of one written edit: its request, on the key it was written after, at the
    /// source revision it produced.
    private struct ExpectedResult {
        let request: UUID
        let key: EvaluationKey
        let revision: UInt64

        func matches(_ result: EvaluationResult) -> Bool {
            result.requestID == request && result.key.documentID == key.documentID
                && result.key.sourceRevision == revision && result.key.dependencyGeneration == key.dependencyGeneration
                && result.key.resolutionDigest == key.resolutionDigest
                && result.key.optionsDigest == key.optionsDigest && result.key.workerBuild == key.workerBuild
        }
    }

    private struct PendingComparison {
        let expected: ExpectedResult
        let change: ViewportView.Comparison

        func matches(_ result: EvaluationResult) -> Bool { expected.matches(result) }
    }

    let panel = NSView()
    let sidebar = PreviewSidebar(frame: .zero)
    private(set) var viewport: ViewportView?
    private(set) var result: EvaluationResult?
    private(set) var geometry: PreviewGeometry?
    private let status = NSTextField(labelWithString: "Evaluating…")
    /// Spins beside the status once an evaluation has run for `evaluatingAnnouncementDelay`.
    private let progress = NSProgressIndicator()
    private var statusLeading: NSLayoutConstraint?
    private let snap = NSTextField(labelWithString: "")
    private let notice = NSTextField(labelWithString: "")
    private let stateCard = NSView()
    private let stateTitle = NSTextField(wrappingLabelWithString: "")
    private let stateMessage = NSTextField(wrappingLabelWithString: "")
    private let stateAction = NSButton()
    private enum StateAction: Equatable { case openExample, retry }
    private var stateActionKind: StateAction?
    private let compare = NSButton(title: "Compare", target: nil, action: #selector(ScadrettoDocument.toggleComparison(_:)))
    private let viewportError: String?
    private var hasGeometry = false
    var canFrameModel: Bool { hasGeometry && viewport != nil }
    /// Whether the last result had diagnostics, so the console opens again only when a clean
    /// result is followed by one with diagnostics.
    private var showedDiagnostics = false
    /// The console opened itself for new diagnostics.
    var onConsoleShown: (() -> Void)?
    private var renderedStatus: String?
    private var ghostIDs: [UInt32]? = []
    private var selectionGhostIDs: [UInt32] = []
    private var hoverGhostID: UInt32?
    /// Operands drawn as knockouts, which the ghost leaves out.
    private var knockoutIDs: Set<UInt32> = []
    /// Escape in the model with knockouts up: clear the selection.
    var onDismissSelection: (() -> Void)?
    private var pendingComparison: PendingComparison?
    /// The evaluation pressed knockouts wait on. Only its result proves the punch; any other
    /// ending, including the result of an undo issued first, lifts them unproven.
    private var pendingPunch: ExpectedResult?
    private(set) var ghostOmitted = 0
    private var candidateHit: SIMD3<Double>?
    private var announcedState: SceneState?
    /// The last scene whose first presented frame went to the timing log.
    private var loggedScene: UUID?
    private var evaluatingAnnouncement: Task<Void, Never>?
    var onSelection: ((UInt32?, SIMD3<Double>?) -> Void)?
    var onPresentationChange: (() -> Void)?
    var onRetry: (() -> Void)?
    private var phase: DocumentPreview.Phase?

    init() {
        let renderingView: NSView
        do {
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw ViewportError.renderStateUnavailable("No Metal device is available.")
            }
            let library = try device.makeDefaultLibrary(bundle: .main)
            let viewport = try ViewportView(device: device, library: library)
            self.viewport = viewport
            viewport.swapsOrbitAndPan = UserDefaults.standard.bool(forKey: "swapsOrbitAndPan")
            viewport.showsEdges = UserDefaults.standard.bool(forKey: "showsEdges")
            viewport.showsAxes = UserDefaults.standard.bool(forKey: "showsAxes")
            viewport.showsGrid = UserDefaults.standard.bool(forKey: "showsGrid")
            viewport.dragSnapIncrement = UserDefaults.standard.double(forKey: "dragSnapIncrement")
            viewport.setAccessibilityElement(true)
            viewport.setAccessibilityRole(.group)
            viewport.setAccessibilityIdentifier("viewport")
            viewport.setAccessibilityLabel("OpenSCAD viewport")
            let menu = NSMenu(title: "Viewport")
            menu.addItem(withTitle: "Frame Model", action: #selector(ScadrettoDocument.frameModel(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "Frame Selection",
                         action: #selector(ScadrettoDocument.frameSelection(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "Orthographic Projection", action: #selector(ScadrettoDocument.toggleOrthographic(_:)),
                         keyEquivalent: "")
            menu.addItem(withTitle: "Show Edges", action: #selector(ScadrettoDocument.toggleEdges(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "Show Axes", action: #selector(ScadrettoDocument.toggleAxes(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "Model Statistics", action: #selector(ScadrettoDocument.showModelStatistics(_:)),
                         keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "Shared-Source Constellation",
                         action: #selector(ScadrettoDocument.toggleConstellation(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "Pin Comparison Cut",
                         action: #selector(ScadrettoDocument.toggleComparison(_:)), keyEquivalent: "")
            viewport.menu = menu
            renderingView = viewport
            viewportError = nil
        } catch {
            renderingView = NSView()
            viewportError = error.localizedDescription
        }

        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.lineBreakMode = .byTruncatingTail
        status.setAccessibilityIdentifier("renderStatus")
        snap.font = status.font
        snap.textColor = .secondaryLabelColor
        snap.setAccessibilityIdentifier("dragSnap")
        snap.setContentCompressionResistancePriority(.required, for: .horizontal)
        notice.font = status.font
        notice.textColor = .systemOrange
        notice.lineBreakMode = .byTruncatingTail
        // The status names the scene; the notice truncates first and keeps its full text in a tooltip.
        notice.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        notice.isHidden = true
        notice.setAccessibilityIdentifier("dependencyNotice")
        compare.controlSize = .small
        compare.bezelStyle = .inline
        compare.setAccessibilityIdentifier("comparePreview")
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        progress.setAccessibilityLabel("Evaluating preview")
        configureStateCard()
        let indicators = NSStackView(views: [snap, compare])
        indicators.spacing = 6
        indicators.alignment = .firstBaseline
        indicators.detachesHiddenViews = true
        for item in [renderingView, progress, status, notice, indicators] {
            item.translatesAutoresizingMaskIntoConstraints = false
            panel.addSubview(item)
        }
        let statusLeading = status.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: Self.statusInset)
        self.statusLeading = statusLeading
        NSLayoutConstraint.activate([
            progress.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: Self.statusInset),
            progress.centerYAnchor.constraint(equalTo: status.centerYAnchor),
            progress.widthAnchor.constraint(equalToConstant: Self.progressSize),
            progress.heightAnchor.constraint(equalToConstant: Self.progressSize),
            statusLeading,
            status.trailingAnchor.constraint(lessThanOrEqualTo: notice.leadingAnchor, constant: -12),
            notice.trailingAnchor.constraint(lessThanOrEqualTo: indicators.leadingAnchor, constant: -8),
            notice.firstBaselineAnchor.constraint(equalTo: status.firstBaselineAnchor),
            indicators.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -10),
            snap.firstBaselineAnchor.constraint(equalTo: status.firstBaselineAnchor),
            status.topAnchor.constraint(equalTo: panel.topAnchor, constant: 7),
            renderingView.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 7),
            renderingView.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            renderingView.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            renderingView.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
        ])
        stateCard.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(stateCard)
        NSLayoutConstraint.activate([
            stateCard.leadingAnchor.constraint(equalTo: renderingView.leadingAnchor),
            stateCard.trailingAnchor.constraint(equalTo: renderingView.trailingAnchor),
            stateCard.topAnchor.constraint(equalTo: renderingView.topAnchor),
            stateCard.bottomAnchor.constraint(equalTo: renderingView.bottomAnchor),
        ])
        viewport?.onSelection = { [weak self] frame, point in self?.pick(frame: frame, at: point) }
        viewport?.onPresentationChange = { [weak self] in
            self?.updateFrameStatus()
            self?.onPresentationChange?()
        }
        viewport?.onEditPreview = { [weak sidebar = self.sidebar] value in sidebar?.inspector.showPreview(value) }
        viewport?.onComparisonChange = { [weak self] in self?.updateComparisonButton() }
        viewport?.onKnockoutEvent = { event in
            #if DEBUG
            DemoScript.note("knockout \(event)")
            #endif
            KnockoutSounds.shared.play(event)
            if case .lifted(let count) = event {
                Announcements.post("\(count) \(count == 1 ? "knockout" : "knockouts") lifted", priority: .low)
            }
        }
        viewport?.onKnockoutSelection = { [weak self] id, point in
            self?.candidateHit = nil
            self?.sidebar.showCandidates([])
            self?.sidebar.selectOccurrence(id)
            self?.onSelection?(id, point)
        }
        viewport?.onDismissSelection = { [weak self] in self?.onDismissSelection?() }
        if TimingLog.isEnabled {
            viewport?.onFramePresented = { [weak self] scene, time in self?.logFrame(scene: scene, at: time) }
        }
        updateStateCard()
        showSnap()
        updateComparisonButton()
        sidebar.onOccurrence = { [weak self] id in self?.onSelection?(id, nil) }
        sidebar.onCandidate = { [weak self] id in
            guard let self else { return }
            let point = candidateHit
            candidateHit = nil
            onSelection?(id, point)
        }
    }

    /// What VoiceOver last heard about the scene. Evaluations that end the way the last one did
    /// stay quiet, so typing does not repeat "Preview ready".
    private enum SceneState: Equatable {
        case evaluating
        case ready
        case canceled
        case failed(String)
    }

    /// Seconds an evaluation runs before VoiceOver hears that it is still evaluating and the
    /// spinner appears.
    private static let evaluatingAnnouncementDelay = 1.5
    private static let statusInset: CGFloat = 10
    private static let progressSize: CGFloat = 14
    private static let progressSpacing: CGFloat = 5

    private func showProgress(_ shown: Bool) {
        statusLeading?.constant = shown ? Self.statusInset + Self.progressSize + Self.progressSpacing : Self.statusInset
        if shown { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
    }

    func expectComparison(_ change: ViewportView.Comparison, request: UUID, after key: EvaluationKey, revision: UInt64) {
        pendingComparison = PendingComparison(expected: ExpectedResult(request: request, key: key, revision: revision),
                                              change: change)
    }

    /// Punches the knockouts after an edit was written, to be proven by the evaluation of
    /// `request`. Without a scheduled evaluation nothing can prove it, so they lift at once.
    func punchKnockouts(value: Double, request: UUID?, after key: EvaluationKey, revision: UInt64) {
        guard let viewport, viewport.pressKnockouts(value: value) else { return }
        guard let request else {
            viewport.releaseKnockouts(proved: false)
            return
        }
        pendingPunch = ExpectedResult(request: request, key: key, revision: revision)
    }

    private func releaseKnockouts(provenBy result: EvaluationResult?) {
        let proved = result.map { pendingPunch?.matches($0) == true } ?? false
        pendingPunch = nil
        viewport?.releaseKnockouts(proved: proved)
    }

    private func configureStateCard() {
        stateCard.setAccessibilityElement(true)
        stateCard.setAccessibilityRole(.group)
        stateCard.setAccessibilityIdentifier("viewportState")
        stateTitle.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        stateTitle.alignment = .center
        stateTitle.setAccessibilityIdentifier("viewportStateTitle")
        stateMessage.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        stateMessage.textColor = .secondaryLabelColor
        stateMessage.alignment = .center
        stateMessage.setAccessibilityIdentifier("viewportStateMessage")
        stateAction.bezelStyle = .rounded
        stateAction.target = self
        stateAction.action = #selector(performStateAction)
        stateAction.setAccessibilityIdentifier("viewportStateAction")
        let stack = NSStackView(views: [stateTitle, stateMessage, stateAction])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        stateCard.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: stateCard.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: stateCard.centerYAnchor),
            stack.widthAnchor.constraint(equalTo: stateCard.widthAnchor, constant: -40),
            stateMessage.widthAnchor.constraint(equalTo: stack.widthAnchor),
            stateAction.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
        ])
    }

    @objc private func performStateAction() {
        switch stateActionKind {
        case .openExample:
            (NSApp.delegate as? ScadrettoApp)?.openExample(self)
        case .retry:
            onRetry?()
        case nil:
            break
        }
    }

    private func updateStateCard() {
        let content: (title: String, message: String, action: StateAction?)?
        if let viewportError {
            content = ("3D view unavailable", viewportError, nil)
        } else if hasGeometry {
            content = nil
        } else if case .failure(let reason)? = phase {
            content = ("Preview unavailable", reason, .retry)
        } else if case .outcome(.empty, _)? = phase {
            content = ("No solid geometry", "This evaluation completed without a visible 3D solid.", .openExample)
        } else if case .evaluating? = phase {
            content = ("Evaluating model", "Your source stays editable while the worker runs.", nil)
        } else {
            content = ("Start with a model", "Open the example or write OpenSCAD in the source editor.", .openExample)
        }
        guard let content else {
            stateCard.isHidden = true
            return
        }
        stateTitle.stringValue = content.title
        stateMessage.stringValue = content.message
        stateActionKind = content.action
        stateAction.isHidden = content.action == nil
        if let action = content.action {
            stateAction.title = action == .openExample ? "Open Example" : "Retry Preview"
        }
        stateCard.isHidden = false
    }

    func discardPendingComparison() {
        pendingComparison = nil
    }

    /// Shows a phase another window of the document already showed, so a new window does not
    /// treat the existing diagnostics as new and reveal a console the user hid.
    func replay(_ phase: DocumentPreview.Phase) {
        if case .outcome = phase { showedDiagnostics = true }
        update(phase)
    }

    func update(_ phase: DocumentPreview.Phase) {
        self.phase = phase
        evaluatingAnnouncement?.cancel()
        evaluatingAnnouncement = nil
        showProgress(false)
        switch phase {
        case .evaluating:
            setPending("Evaluating…")
            evaluatingAnnouncement = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.evaluatingAnnouncementDelay))
                guard !Task.isCancelled else { return }
                self?.showProgress(true)
                self?.announce(.evaluating, "Evaluating", priority: .low)
            }
        case .cancelled:
            discardPendingComparison()
            releaseKnockouts(provenBy: nil)
            setPending("Preview canceled")
            announce(.canceled, "Preview canceled")
        case .failure(let reason):
            discardPendingComparison()
            releaseKnockouts(provenBy: nil)
            setPending(reason)
            announce(.failed(reason), status.stringValue, priority: .high)
        case .outcome(let outcome, let geometry):
            let result = outcome.result
            let change = pendingComparison.flatMap { $0.matches(result) ? $0.change : nil }
            discardPendingComparison()
            sidebar.show(result: result, instances: result.scene?.instances ?? [],
                         operations: result.scene?.operations ?? [])
            let hasDiagnostics = sidebar.hasConsoleDiagnostics
            // New diagnostics reveal a hidden console, but not a hidden inspector: the user
            // closed the whole sidebar, and the status line still reports the messages.
            if hasDiagnostics && !showedDiagnostics && sidebar.isConsoleHidden && !sidebar.isHidden {
                sidebar.setConsoleHidden(false)
                onConsoleShown?()
            }
            showedDiagnostics = hasDiagnostics
            switch outcome {
            case .rendered, .empty:
                let mesh = result.scene?.mesh
                self.result = result
                self.geometry = geometry
                hasGeometry = mesh != nil
                let message = mesh.map { "Preview ready · \($0.indices.count / 3) triangles" } ?? "Empty model"
                let warning = result.diagnostics.first { $0.severity == .warning || $0.severity == .deprecated }
                let label = viewportError ?? (warning.map { "\(message) · \($0.message)" } ?? message)
                renderedStatus = label
                ghostIDs = []
                selectionGhostIDs = []
                hoverGhostID = nil
                // Instance IDs belong to one scene; the next showKnockouts names this scene's.
                knockoutIDs = []
                ghostOmitted = 0
                // The last scene's handle must not be drawn or presented over this one.
                viewport?.showLinear(handle: nil, guides: [])
                viewport?.setMesh(geometry?.upload, sceneID: result.requestID, comparison: change)
                // The new holes are in place under the punch before it lifts.
                releaseKnockouts(provenBy: result)
                viewport?.setSceneStale(false)
                updateFrameStatus()
                viewport?.setAccessibilityHelp(mesh.map {
                    "Model bounds \($0.bounds.min) to \($0.bounds.max)."
                } ?? "This evaluation has no solid geometry.")
                announce(.ready, label)
            case .modelError, .unsupportedDimension:
                releaseKnockouts(provenBy: nil)
                self.result = nil
                self.geometry = nil
                renderedStatus = nil
                showGhost([])
                sidebar.inspector.disableEditing()
                viewport?.setSceneStale(hasGeometry)
                let reason = result.diagnostics.first { $0.severity == .error }?.message ?? "Evaluation failed"
                displayStatus(hasGeometry ? "Preview out of date · \(reason)" : reason)
                announce(.failed(reason), status.stringValue, priority: .high)
            }
        }
        updateStateCard()
    }

    private func setPending(_ text: String) {
        result = nil
        geometry = nil
        renderedStatus = nil
        candidateHit = nil
        hoverGhostID = nil
        showGhost([])
        viewport?.showDiameter(handle: nil, guides: [])
        viewport?.setSceneStale(hasGeometry)
        sidebar.showCandidates([])
        sidebar.setCurrent(false)
        displayStatus(hasGeometry ? "Preview out of date · \(text)" : text)
    }

    /// Says which open documents hold text that this preview's included files do not have yet.
    func showDependencyNotice(_ text: String?) {
        guard notice.stringValue != (text ?? "") else { return }
        notice.stringValue = text ?? ""
        notice.toolTip = text
        notice.isHidden = text == nil
        if let text { Announcements.post(text) }
    }

    private func announce(_ state: SceneState, _ text: String, priority: NSAccessibilityPriorityLevel = .medium) {
        guard state != announcedState else { return }
        announcedState = state
        Announcements.post(text, priority: priority)
    }

    private func displayStatus(_ text: String) {
        status.stringValue = text
        status.toolTip = text
    }

    private func updateFrameStatus() {
        guard let renderedStatus else { return }
        if geometry != nil, let viewport, viewport.presentedSceneID != result?.requestID {
            displayStatus("Presenting preview…")
        } else {
            displayStatus(renderedStatus)
        }
    }

    private func logFrame(scene: UUID?, at time: CFTimeInterval) {
        TimingLog.record("frame", at: time, scene.map { ["scene": $0.uuidString] } ?? [:])
        guard let scene, scene != loggedScene, scene == result?.requestID else { return }
        loggedScene = scene
        TimingLog.record("presented", at: time, ["requestID": scene.uuidString])
    }

    /// Drops this window's selection display when the selection moves to another window.
    func clearSelection() {
        candidateHit = nil
        sidebar.showCandidates([])
        sidebar.selectOccurrence(nil)
        sidebar.inspector.show(nil)
        viewport?.showDiameter(handle: nil, guides: [])
        hoverGhostID = nil
        showGhost([])
    }

    func showGhost(_ ids: [UInt32]) {
        selectionGhostIDs = ids
        updateGhost()
    }

    /// Lifts a set of knockouts, or seats the current ones with nil. Operands shown as
    /// knockouts drop out of the ghost.
    func showKnockouts(_ set: ViewportKnockoutSet?) {
        let ids = Set(set?.knockouts.map(\.id) ?? [])
        viewport?.setKnockouts(set)
        guard ids != knockoutIDs else { return }
        knockoutIDs = ids
        ghostIDs = nil
        updateGhost()
    }

    func previewRelatedOccurrence(_ id: UInt32?) {
        guard hoverGhostID != id else { return }
        hoverGhostID = id
        updateGhost()
    }

    private func updateGhost() {
        let ids = hoverGhostID.map { [$0] } ?? selectionGhostIDs
        guard ghostIDs != ids else { return }
        ghostIDs = ids
        let ghost = geometry?.ghost(for: ids, excluding: knockoutIDs)
        // The inspector's count describes the whole edit scope, even during a hover.
        if hoverGhostID == nil { ghostOmitted = ghost?.omitted ?? 0 }
        viewport?.showGhost(ghost?.mesh)
    }

    /// The snap increment applies to every handle, so it stays in view.
    var snapDescription: String? {
        guard let step = viewport?.dragSnapIncrement, step > 0 else { return nil }
        return "Snap \(step.formatted(.number.grouping(.never)))"
    }

    func showSnap() {
        snap.stringValue = snapDescription ?? ""
    }

    private func updateComparisonButton() {
        compare.isHidden = viewport?.canCompare != true
        let pinned = viewport?.isComparisonPinned == true
        compare.title = pinned ? "Close Compare" : "Compare"
        compare.toolTip = pinned ? "Close Comparison Cut" : "Pin Comparison Cut. Hold Space in the model for a quick look."
        compare.setAccessibilityHelp(compare.toolTip)
    }

    private func pick(frame: ViewportView.PresentedFrame, at point: CGPoint) {
        guard result?.requestID == frame.sceneID else { return }
        candidateHit = nil
        sidebar.showCandidates([])
        guard let picker = geometry?.picker else {
            onSelection?(nil, nil)
            sidebar.inspector.show(DiameterInspection(title: "Choose an instance in the outline",
                                                       detail: "Surface picking is unavailable for this scene."))
            return
        }
        guard let pick = picker.pick(along: frame.transform.ray(throughViewPoint: point)) else {
            sidebar.selectOccurrence(nil)
            onSelection?(nil, nil)
            return
        }
        if pick.candidates.count == 1, let selected = pick.candidates.first {
            sidebar.selectOccurrence(selected)
            onSelection?(selected, pick.hit.point)
        } else {
            sidebar.selectOccurrence(nil)
            onSelection?(nil, nil)
            candidateHit = pick.hit.point
            sidebar.showCandidates(pick.candidates)
            sidebar.inspector.show(DiameterInspection(
                title: "Final surface", detail: pick.candidates.isEmpty
                    ? "Choose an instance in the outline to inspect this surface."
                    : "Choose which matching instance to inspect."
            ))
        }
    }
}
