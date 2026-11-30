import Carbon.HIToolbox
import CoreGraphics

/// Keyboard alternatives to the viewport's orbit, pan and zoom gestures, for a viewport that has
/// keyboard focus. Each key press moves one step, and a held key repeats it.
///
/// | Key | Moves the view like |
/// |---|---|
/// | Arrow keys | A drag in that direction: orbit by `orbitStep` |
/// | Shift-arrow keys | A pan by `panFraction` of the view |
/// | `+` or `=`, `-` | A zoom about the center by `zoomFactor` |
///
/// Command, Control and Option combinations stay with the menus and the text system.
public enum ViewportKeyboardNavigation: Equatable, Sendable {
    /// Radians about the world Z axis and the view's right axis, as `ViewportCamera.orbit` takes.
    case orbit(yaw: Double, pitch: Double)
    /// View points the scene moves, with y downward, as `ViewportCamera.panByScreenDelta` takes.
    case pan(SIMD2<Double>)
    /// Greater than one zooms in.
    case zoom(Double)

    public static let orbitStep = 10.0 * .pi / 180
    public static let panFraction = 0.1
    public static let zoomFactor = 1.25

    /// The step a key press asks for in a view of `viewSize` points, or nil for a key the
    /// viewport does not navigate with.
    public static func step(keyCode: Int, characters: String?, shift: Bool, otherModifiers: Bool,
                            viewSize: CGSize) -> ViewportKeyboardNavigation? {
        guard !otherModifiers else { return nil }
        let direction: SIMD2<Double>? = switch keyCode {
        case kVK_LeftArrow: SIMD2(-1, 0)
        case kVK_RightArrow: SIMD2(1, 0)
        case kVK_UpArrow: SIMD2(0, -1)
        case kVK_DownArrow: SIMD2(0, 1)
        default: nil
        }
        if let direction {
            if shift {
                return .pan(direction * SIMD2(Double(viewSize.width), Double(viewSize.height)) * panFraction)
            }
            // The same signs as ViewportCamera.orbitByDrag for a drag in this direction.
            return .orbit(yaw: -direction.x * orbitStep, pitch: -direction.y * orbitStep)
        }
        switch characters {
        case "+", "=": return .zoom(zoomFactor)
        case "-": return .zoom(1 / zoomFactor)
        default: return nil
        }
    }
}
