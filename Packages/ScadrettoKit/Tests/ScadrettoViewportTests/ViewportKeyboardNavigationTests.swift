import Carbon.HIToolbox
import CoreGraphics
import Testing
import ScadrettoViewport

private let size = CGSize(width: 600, height: 400)

private func step(_ keyCode: Int, _ characters: String? = nil, shift: Bool = false,
                  other: Bool = false) -> ViewportKeyboardNavigation? {
    ViewportKeyboardNavigation.step(keyCode: keyCode, characters: characters, shift: shift,
                                    otherModifiers: other, viewSize: size)
}

@Test func arrowKeysOrbitLikeADragInTheirDirection() {
    let angle = ViewportKeyboardNavigation.orbitStep
    #expect(step(kVK_LeftArrow) == .orbit(yaw: angle, pitch: 0))
    #expect(step(kVK_RightArrow) == .orbit(yaw: -angle, pitch: 0))
    #expect(step(kVK_UpArrow) == .orbit(yaw: 0, pitch: angle))
    #expect(step(kVK_DownArrow) == .orbit(yaw: 0, pitch: -angle))
}

@Test func shiftArrowsPanByATenthOfTheView() {
    #expect(step(kVK_RightArrow, shift: true) == .pan(SIMD2(60, 0)))
    #expect(step(kVK_UpArrow, shift: true) == .pan(SIMD2(0, -40)))
}

@Test func plusAndMinusZoomAndOtherKeysPassThrough() {
    #expect(step(kVK_ANSI_Equal, "=") == .zoom(ViewportKeyboardNavigation.zoomFactor))
    #expect(step(0, "+") == .zoom(ViewportKeyboardNavigation.zoomFactor), "+ comes from any key on a layout")
    #expect(step(kVK_ANSI_Minus, "-") == .zoom(1 / ViewportKeyboardNavigation.zoomFactor))
    #expect(step(kVK_ANSI_A, "a") == nil)
    #expect(step(kVK_LeftArrow, other: true) == nil, "Command, Control and Option belong to menus")
}

@Test func anOrbitStepTurnsTheCameraByThatAngle() {
    var camera = ViewportCamera()
    camera.setStandardView(.front)
    let before = camera.forward
    guard case .orbit(let yaw, let pitch) = step(kVK_LeftArrow) else { Issue.record("Expected an orbit"); return }
    camera.orbit(yaw: yaw, pitch: pitch)
    let cosine = (before.x * camera.forward.x + before.y * camera.forward.y + before.z * camera.forward.z)
    #expect(abs(acos(min(1, cosine)) - ViewportKeyboardNavigation.orbitStep) < 1e-9)
}
