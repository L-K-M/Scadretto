import AppKit
import simd

/// The pure geometry of `ViewportOrientationGizmo`: which world axis points
/// where in the gizmo, and which standard view a click selects.
public enum ViewportGizmoGeometry {
    /// Inset of the axis endpoints from the gizmo edge.
    public static let axisInset: CGFloat = 13
    /// View-point radius within which a click selects an axis.
    public static let hitRadius: CGFloat = 15

    /// One world axis and the views its two directions select.
    public struct Axis: Sendable {
        public let view: ViewportStandardView
        public let opposite: ViewportStandardView
        public let world: SIMD3<Double>
        public let label: String

        public init(view: ViewportStandardView, opposite: ViewportStandardView,
                    world: SIMD3<Double>, label: String) {
            self.view = view
            self.opposite = opposite
            self.world = world
            self.label = label
        }
    }

    /// X, Y and Z, in the order the gizmo draws them.
    public static let axes: [Axis] = [
        Axis(view: .left, opposite: .right, world: SIMD3(1, 0, 0), label: "X"),
        Axis(view: .front, opposite: .back, world: SIMD3(0, 1, 0), label: "Y"),
        Axis(view: .bottom, opposite: .top, world: SIMD3(0, 0, 1), label: "Z"),
    ]

    /// The point where a world direction leaves the gizmo center. A direction
    /// pointing at the viewer collapses to the center.
    public static func endpoint(for world: SIMD3<Double>, camera: ViewportCamera,
                                in bounds: CGRect) -> CGPoint {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = max(0, min(bounds.width, bounds.height) / 2 - axisInset)
        let dx = simd_dot(world, camera.right)
        let dy = simd_dot(world, camera.screenUp)
        let length = hypot(dx, dy)
        guard length > 1e-6 else { return center }
        return CGPoint(x: center.x + CGFloat(dx / length) * radius,
                       y: center.y - CGFloat(dy / length) * radius)
    }

    /// The standard view whose axis endpoint is nearest `point`, or nil when
    /// the point is not within `hitRadius` of any endpoint.
    public static func view(at point: NSPoint, camera: ViewportCamera, in bounds: CGRect) -> ViewportStandardView? {
        var best: (view: ViewportStandardView, distance: CGFloat)?
        for axis in axes {
            let positive = endpoint(for: axis.world, camera: camera, in: bounds)
            let positiveDistance = hypot(positive.x - point.x, positive.y - point.y)
            if positiveDistance <= hitRadius, best?.distance ?? .infinity > positiveDistance {
                best = (axis.view, positiveDistance)
            }
            let negative = endpoint(for: -axis.world, camera: camera, in: bounds)
            let negativeDistance = hypot(negative.x - point.x, negative.y - point.y)
            if negativeDistance <= hitRadius, best?.distance ?? .infinity > negativeDistance {
                best = (axis.opposite, negativeDistance)
            }
        }
        return best?.view
    }
}

/// A small screen-space orientation indicator drawn over one corner of a
/// `ViewportView`.
///
/// The gizmo projects the world X, Y and Z axes through the camera basis, so
/// it always shows which way the model is turned. The positive half of each
/// axis carries its label; the negative half is drawn dimmer. An axis pointing
/// at the viewer collapses to a dot. Clicking an axis snaps the viewport to the
/// matching standard view, so the indicator is also a view cube.
///
/// The view is flipped to match `ViewportView`: the origin is the top-left
/// corner and y grows downward.
@MainActor
public final class ViewportOrientationGizmo: NSView {
    /// The camera whose basis is drawn. Setting it redraws.
    public var camera = ViewportCamera() {
        didSet {
            guard camera != oldValue else { return }
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }

    /// Called with the standard view matching the axis under the pointer.
    public var onSelect: ((ViewportStandardView) -> Void)?

    private enum Metric {
        static let plateInset: CGFloat = 2
        static let lineWidth: CGFloat = 1.6
        static let labelFontSize: CGFloat = 10
        static let facingDotRadius: CGFloat = 3.2
    }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ViewportOrientationGizmo does not support Interface Builder archiving")
    }

    private func configure() {
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("orientationGizmo")
        setAccessibilityLabel("View orientation")
        setAccessibilityHelp("Click an axis to snap the viewport to that standard view.")
        toolTip = "Click an axis to snap to that view"
    }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { false }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        // AppKit hands a subview's hitTest the point in its superview's
        // coordinate space, so convert before comparing with local bounds.
        let localPoint = convert(point, from: superview)
        guard !isHidden, bounds.insetBy(dx: -4, dy: -4).contains(localPoint) else { return nil }
        return self
    }

    public override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let view = ViewportGizmoGeometry.view(at: point, camera: camera, in: bounds) else { return }
        onSelect?(view)
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 8, bounds.height > 8 else { return }
        drawPlate()
        for axis in ViewportGizmoGeometry.axes {
            drawAxis(axis)
        }
    }

    private func drawPlate() {
        let plate = bounds.insetBy(dx: Metric.plateInset, dy: Metric.plateInset)
        let path = NSBezierPath(roundedRect: plate, xRadius: 9, yRadius: 9)
        NSColor.controlBackgroundColor.withAlphaComponent(0.72).setFill()
        path.fill()
        NSColor.separatorColor.withAlphaComponent(0.8).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    private func drawAxis(_ axis: ViewportGizmoGeometry.Axis) {
        let positive = ViewportGizmoGeometry.endpoint(for: axis.world, camera: camera, in: bounds)
        let negative = ViewportGizmoGeometry.endpoint(for: -axis.world, camera: camera, in: bounds)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let facing = hypot(positive.x - center.x, positive.y - center.y) < 1

        if facing {
            let dot = NSBezierPath(ovalIn: CGRect(x: center.x - Metric.facingDotRadius,
                                                  y: center.y - Metric.facingDotRadius,
                                                  width: Metric.facingDotRadius * 2,
                                                  height: Metric.facingDotRadius * 2))
            axisColor(axis).setFill()
            dot.fill()
            drawLabel(axis.label, at: CGPoint(x: center.x, y: center.y - Metric.facingDotRadius - 9),
                     color: axisColor(axis))
            return
        }

        stroke(from: center, to: negative, color: axisColor(axis).withAlphaComponent(0.35))
        stroke(from: center, to: positive, color: axisColor(axis))
        drawLabel(axis.label, at: positive, color: axisColor(axis))
    }

    private func axisColor(_ axis: ViewportGizmoGeometry.Axis) -> NSColor {
        switch axis.label {
        case "X": return NSColor(srgbRed: 0.85, green: 0.27, blue: 0.27, alpha: 1)
        case "Y": return NSColor(srgbRed: 0.27, green: 0.72, blue: 0.33, alpha: 1)
        default: return NSColor(srgbRed: 0.30, green: 0.48, blue: 0.95, alpha: 1)
        }
    }

    private func stroke(from a: CGPoint, to b: CGPoint, color: NSColor) {
        let line = NSBezierPath()
        line.move(to: a)
        line.line(to: b)
        line.lineWidth = Metric.lineWidth
        line.lineCapStyle = .round
        color.setStroke()
        line.stroke()
    }

    private func drawLabel(_ text: String, at point: CGPoint, color: NSColor) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: Metric.labelFontSize, weight: .bold),
            .foregroundColor: color,
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        let rect = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                          width: size.width, height: size.height)
        (text as NSString).draw(in: rect, withAttributes: attributes)
    }
}
