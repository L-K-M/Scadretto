import AppKit
import simd
import XCTest

@testable import ScadrettoViewport

final class ViewportOrientationGizmoTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 88, height: 88)

    func testTopViewProjectsXRightYUpAndZFacing() {
        var camera = ViewportCamera()
        camera.setStandardView(.top)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = bounds.width / 2 - ViewportGizmoGeometry.axisInset

        let x = ViewportGizmoGeometry.endpoint(for: SIMD3(1, 0, 0), camera: camera, in: bounds)
        XCTAssertEqual(x.x, center.x + radius, accuracy: 0.01)
        XCTAssertEqual(x.y, center.y, accuracy: 0.01)

        let y = ViewportGizmoGeometry.endpoint(for: SIMD3(0, 1, 0), camera: camera, in: bounds)
        XCTAssertEqual(y.x, center.x, accuracy: 0.01)
        XCTAssertEqual(y.y, center.y - radius, accuracy: 0.01)

        let z = ViewportGizmoGeometry.endpoint(for: SIMD3(0, 0, 1), camera: camera, in: bounds)
        XCTAssertEqual(z, center)
    }

    func testFrontViewProjectsXRightZUpAndYFacing() {
        var camera = ViewportCamera()
        camera.setStandardView(.front)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = bounds.width / 2 - ViewportGizmoGeometry.axisInset

        let x = ViewportGizmoGeometry.endpoint(for: SIMD3(1, 0, 0), camera: camera, in: bounds)
        XCTAssertEqual(x.x, center.x + radius, accuracy: 0.01)

        let y = ViewportGizmoGeometry.endpoint(for: SIMD3(0, 1, 0), camera: camera, in: bounds)
        XCTAssertEqual(y, center)

        let z = ViewportGizmoGeometry.endpoint(for: SIMD3(0, 0, 1), camera: camera, in: bounds)
        XCTAssertEqual(z.y, center.y - radius, accuracy: 0.01)
    }

    func testClickEndpointsSelectTheMatchingStandardViews() {
        var camera = ViewportCamera()
        camera.setStandardView(.top)
        let x = ViewportGizmoGeometry.endpoint(for: SIMD3(1, 0, 0), camera: camera, in: bounds)
        let minusX = ViewportGizmoGeometry.endpoint(for: SIMD3(-1, 0, 0), camera: camera, in: bounds)
        let y = ViewportGizmoGeometry.endpoint(for: SIMD3(0, 1, 0), camera: camera, in: bounds)

        XCTAssertEqual(ViewportGizmoGeometry.view(at: x, camera: camera, in: bounds), .left)
        XCTAssertEqual(ViewportGizmoGeometry.view(at: minusX, camera: camera, in: bounds), .right)
        XCTAssertEqual(ViewportGizmoGeometry.view(at: y, camera: camera, in: bounds), .front)
    }

    func testClickOnAFacingAxisSelectsItsView() {
        var camera = ViewportCamera()
        camera.setStandardView(.top)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        // The +Z axis points at the viewer in the Top view, so its endpoint is
        // the center dot and selects the view that looks along +Z.
        XCTAssertEqual(ViewportGizmoGeometry.view(at: center, camera: camera, in: bounds), .bottom)
    }

    func testClickAwayFromEveryEndpointSelectsNothing() {
        var camera = ViewportCamera()
        camera.setStandardView(.top)
        XCTAssertNil(ViewportGizmoGeometry.view(at: CGPoint(x: 4, y: 4), camera: camera, in: bounds))
    }

    @MainActor
    func testHitTestConvertsTheSuperviewPoint() {
        let parent = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        let gizmo = ViewportOrientationGizmo(frame: NSRect(x: 12, y: 12, width: 88, height: 88))
        parent.addSubview(gizmo)

        // A point inside the gizmo's frame but past its local bounds must hit.
        XCTAssertTrue(parent.hitTest(NSPoint(x: 95, y: 95)) === gizmo)
        // A point clear of the padded frame must not be intercepted.
        XCTAssertFalse(parent.hitTest(NSPoint(x: 5, y: 5)) === gizmo)
    }
}
