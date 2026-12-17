import CoreGraphics
import Foundation
import Testing
@testable import ScadrettoViewport
import simd

// Knockouts: lift and punch timing, set continuity, proposal geometry, derived handles and
// hit testing. All pure CPU; no GPU or window is created.

private let unitBounds = ViewportBounds(min: SIMD3(-1, -1, 0), max: SIMD3(1, 1, 1))

private func translation(_ t: SIMD3<Double>) -> simd_double4x4 {
    var matrix = matrix_identity_double4x4
    matrix.columns.3 = SIMD4(t, 1)
    return matrix
}

private func knockout(id: UInt32, world: simd_double4x4 = matrix_identity_double4x4,
                      role: ViewportKnockout.Role = .affected, isLead: Bool = false,
                      followsDiameter: Bool = true, travel: SIMD3<Double> = .zero,
                      bounds: ViewportBounds = unitBounds) -> ViewportKnockout {
    ViewportKnockout(id: id, meshID: 1, world: world, role: role, isLead: isLead, followsDiameter: followsDiameter,
                     worldUnitsPerValue: travel, restingPoint: SIMD3(world.columns.3.x, world.columns.3.y, 0),
                     localBounds: bounds)
}

/// A closed box filling `bounds`, wound outward.
private func box(_ bounds: ViewportBounds) -> ViewportMesh {
    let (l, h) = (bounds.min, bounds.max)
    let positions = [SIMD3(l.x, l.y, l.z), SIMD3(h.x, l.y, l.z), SIMD3(h.x, h.y, l.z), SIMD3(l.x, h.y, l.z),
                     SIMD3(l.x, l.y, h.z), SIMD3(h.x, l.y, h.z), SIMD3(h.x, h.y, h.z), SIMD3(l.x, h.y, h.z)]
    let indices: [UInt32] = [0, 2, 1, 0, 3, 2, 4, 5, 6, 4, 6, 7, 0, 1, 5, 0, 5, 4,
                             1, 2, 6, 1, 6, 5, 2, 3, 7, 2, 7, 6, 3, 0, 4, 3, 4, 7]
    return ViewportMesh(positions: positions, indices: indices)
}

private func set(_ key: String, _ knockouts: [ViewportKnockout], baseline: Double? = 4,
                 diameter: Bool = true,
                 meshes: [UInt32: ViewportMesh] = [1: box(unitBounds)]) -> ViewportKnockoutSet {
    ViewportKnockoutSet(key: key, knockouts: knockouts, meshes: meshes, baseline: baseline,
                        draggedValueIsDiameter: diameter)
}

private func close(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ tolerance: Double = 1e-9) -> Bool {
    simd_length(a - b) <= tolerance
}

/// Steps the motion at 60 Hz, collecting events.
private func run(_ motion: inout KnockoutMotion, seconds: Double) -> [KnockoutMotion.Event] {
    var events: [KnockoutMotion.Event] = []
    for _ in 0..<Int((seconds * 60).rounded()) { events += motion.advance(seconds: 1.0 / 60) }
    return events
}

// MARK: - Motion

@Test func newKnockoutsLiftInIterationOrderAndSettle() {
    var motion = KnockoutMotion()
    // Typed up front: older compilers are slow to infer these literals inside #expect.
    let newcomers: [Int?] = [nil, nil, nil]
    let delays: [Double] = [0, KnockoutMotion.liftStagger, 2 * KnockoutMotion.liftStagger]
    #expect(motion.show(carrying: newcomers, generation: 1) == .lifted(count: 3))
    #expect(motion.slots.map(\.delay) == delays)
    #expect(!motion.isIdle)

    _ = run(&motion, seconds: 0.05)
    // The first has left the part; the third is still waiting for its turn.
    #expect(motion.slots[0].spring.position > motion.slots[2].spring.position)
    #expect(motion.slots[2].spring.position == 0)

    _ = run(&motion, seconds: 2)
    #expect(motion.isIdle)
    #expect(motion.slots.allSatisfy { abs($0.spring.position - 1) < 0.01 && $0.opacity == 1 })
}

@Test func punchHoldsAtTheBottomUntilTheProofThenRisesWithAKick() {
    var motion = KnockoutMotion()
    _ = motion.show(carrying: [nil, nil, nil], generation: 1)
    _ = run(&motion, seconds: 2)

    motion.press([0, 2])
    #expect(motion.isPressing)
    _ = run(&motion, seconds: 1)
    // Pressed knockouts bottom out without passing through; the other stays up.
    #expect(motion.slots[0].spring.position == 0)
    #expect(motion.slots[2].spring.position == 0)
    #expect(abs(motion.slots[1].spring.position - 1) < 0.01)
    // A slow evaluation keeps them down: no event, and the display link may stop.
    #expect(motion.isIdle)

    #expect(motion.release(proved: true) == .punched(count: 2))
    #expect(motion.stage == .rising(proved: true))
    #expect(motion.slots[0].spring.velocity > 0)
    var peak = 0.0
    for _ in 0..<120 {
        _ = motion.advance(seconds: 1.0 / 60)
        peak = max(peak, motion.slots[0].spring.position)
    }
    #expect(peak > 1.05, "the proven rise overshoots")
    #expect(motion.stage == .floating)
}

@Test func punchReachesTheBottomAtSpeedAndStopsDead() {
    var motion = KnockoutMotion()
    _ = motion.show(carrying: [nil], generation: 1)
    _ = run(&motion, seconds: 2)
    motion.press([0])

    var speedBeforeImpact = 0.0
    var frames = 0
    while motion.slots[0].spring.position > 0, frames < 60 {
        speedBeforeImpact = -motion.slots[0].spring.velocity
        _ = motion.advance(seconds: 1.0 / 60)
        frames += 1
    }
    #expect(frames < 10, "the stroke takes well under a sixth of a second")
    #expect(speedBeforeImpact > 4, "it lands moving, not easing in")
    #expect(motion.slots[0].spring.velocity == 0)
}

@Test func proofBeforeTheBottomWaitsForTheStroke() {
    var motion = KnockoutMotion()
    _ = motion.show(carrying: [nil, nil], generation: 1)
    _ = run(&motion, seconds: 2)

    motion.press([0, 1])
    // The evaluation can finish before the punch lands.
    #expect(motion.release(proved: true) == nil)
    #expect(motion.isPressing)

    var landed: [KnockoutMotion.Event] = []
    var positionsAtEvent: [Double] = []
    for _ in 0..<120 where landed.isEmpty {
        let before = motion.slots.map(\.spring.position)
        landed = motion.advance(seconds: 1.0 / 60)
        if !landed.isEmpty { positionsAtEvent = before }
    }
    #expect(landed == [.punched(count: 2)])
    #expect(positionsAtEvent.allSatisfy { $0 <= 0.25 }, "the punch lands only near the bottom")
}

@Test func rejectedEditRisesQuietly() {
    var motion = KnockoutMotion()
    _ = motion.show(carrying: [nil], generation: 1)
    _ = run(&motion, seconds: 2)
    motion.press([0])
    _ = run(&motion, seconds: 1)

    #expect(motion.release(proved: false) == .rejected)
    #expect(motion.stage == .rising(proved: false))
    #expect(motion.slots[0].spring.velocity == 0)
    var peak = 0.0
    for _ in 0..<120 {
        _ = motion.advance(seconds: 1.0 / 60)
        peak = max(peak, motion.slots[0].spring.position)
    }
    #expect(peak < 1.01, "no bounce without a proof")
    #expect(motion.release(proved: true) == nil, "nothing is pressed any more")
}

@Test func pressIgnoresIndicesThatAreNotShown() {
    var motion = KnockoutMotion()
    _ = motion.show(carrying: [nil], generation: 1)
    motion.press([5])
    #expect(!motion.isPressing)
}

@Test func dismissedKnockoutsSinkThenReportSeated() {
    var motion = KnockoutMotion()
    _ = motion.show(carrying: [nil, nil], generation: 1)
    _ = run(&motion, seconds: 2)

    motion.dismiss()
    #expect(motion.slots.isEmpty)
    #expect(motion.departing.count == 2)
    #expect(motion.liveGenerations == [1])

    let events = run(&motion, seconds: 2)
    #expect(events == [.seated])
    #expect(motion.departing.isEmpty)
    #expect(motion.liveGenerations.isEmpty)
    #expect(motion.isIdle)
}

@Test func continuedKnockoutsKeepTheirFlightAndOthersDepart() {
    var motion = KnockoutMotion()
    _ = motion.show(carrying: [nil, nil, nil], generation: 1)
    _ = run(&motion, seconds: 0.1)
    let positions = motion.slots.map(\.spring.position)

    // The proven scene continues the first two and drops the third; a fourth is new.
    #expect(motion.show(carrying: [0, 1, nil], generation: 2) == .lifted(count: 1))
    #expect(motion.slots[0].spring.position == positions[0])
    #expect(motion.slots[1].spring.position == positions[1])
    #expect(motion.slots[2].spring.position == 0)
    #expect(motion.slots.allSatisfy { $0.generation == 2 })
    #expect(motion.departing.count == 1)
    #expect(motion.liveGenerations == [1, 2])

    // A repeated source continues only once.
    var other = KnockoutMotion()
    _ = other.show(carrying: [nil], generation: 1)
    #expect(other.show(carrying: [0, 0], generation: 2) == .lifted(count: 1))
}

@Test func continuingAPressedSetKeepsThePunchDown() {
    var motion = KnockoutMotion()
    _ = motion.show(carrying: [nil], generation: 1)
    _ = run(&motion, seconds: 2)
    motion.press([0])
    _ = run(&motion, seconds: 1)

    #expect(motion.show(carrying: [0], generation: 2) == nil)
    #expect(motion.isPressing)
    #expect(motion.slots[0].spring.position == 0)
}

@Test func reduceMotionShowsAndPunchesWithoutTravel() {
    var motion = KnockoutMotion()
    motion.reduceMotion = true
    #expect(motion.show(carrying: [nil, nil], generation: 1) == .lifted(count: 2))
    #expect(motion.slots.allSatisfy { $0.spring.position == 1 && $0.opacity == 1 && $0.delay == 0 })
    #expect(motion.isIdle)

    motion.press([0, 1])
    #expect(motion.release(proved: true) == .punched(count: 2))
    #expect(motion.slots.allSatisfy { $0.spring.velocity == 0 && $0.delay == 0 })
    _ = motion.advance(seconds: 1.0 / 60)
    #expect(motion.slots.allSatisfy { $0.spring.position == 1 })
}

@Test func springSettlesWithoutBlowingUpOnALongFrame() {
    var spring = KnockoutSpring(position: 0)
    spring.advance(toward: 1, seconds: 5, response: 0.17, dampingRatio: 1)
    #expect(spring.position.isFinite && spring.velocity.isFinite)
    for _ in 0..<120 { spring.advance(toward: 1, seconds: 1.0 / 60, response: 0.34, dampingRatio: 0.68) }
    #expect(spring.isSettled(at: 1))
}

// MARK: - Continuity

@Test func sameKeyContinuesByPositionAndOtherKeysByInstance() {
    let first = set("hole_d@120", [knockout(id: 10), knockout(id: 11)])
    // A proven evaluation renumbers instances but keeps the key.
    let proven = set("hole_d@120", [knockout(id: 40), knockout(id: 41), knockout(id: 42)])
    #expect(KnockoutDisplay.carry(from: first, to: proven) == [0, 1, nil])

    // Lift All Knockouts off: the same instances continue wherever they sit.
    let all = set("all", [knockout(id: 7, role: .passive), knockout(id: 40), knockout(id: 41)])
    let narrowed = set("hole_d@120", [knockout(id: 41), knockout(id: 40)])
    #expect(KnockoutDisplay.carry(from: all, to: narrowed) == [2, 1])
    #expect(KnockoutDisplay.carry(from: nil, to: narrowed) == [nil, nil])
}

// MARK: - Geometry

@Test func liftClearsTheKnockoutWithAClearanceBoundedByTheScene() {
    let short = knockout(id: 1)
    #expect(short.length == 1)
    #expect(short.radius == 1)
    // Length 1: 0.3 is below 4% of a radius-50 scene, so the clearance is 2.
    #expect(short.liftDistance(sceneRadius: 50) == 3)

    let long = knockout(id: 2, bounds: ViewportBounds(min: SIMD3(-1, -1, 0), max: SIMD3(1, 1, 100)))
    // Length 100: 30 is capped at 15% of the scene.
    #expect(long.liftDistance(sceneRadius: 50) == 107.5)
}

@Test func axisLengthAndRadiusFollowTheWorldMatrix() {
    // A side-wall hole: local +Z points along world -X, stretched twice along its axis.
    let world = simd_double4x4(columns: (SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(-2, 0, 0, 0),
                                         SIMD4(5, 0, 3, 1)))
    let side = knockout(id: 1, world: world)
    #expect(close(side.axis, SIMD3(-1, 0, 0)))
    #expect(side.length == 2)
    #expect(side.radius == 1)
    #expect(close(side.axisPoint(atLocalZ: 1), SIMD3(3, 0, 3)))
}

@Test func proposalScalesFollowingDiametersAndMovesByTravel() {
    let follower = knockout(id: 1, travel: SIMD3(2, 0, 0))
    let fixed = knockout(id: 2, followsDiameter: false, travel: SIMD3(0, 1, 0))
    let diameter = set("d", [follower, fixed], baseline: 4)

    let grown = diameter.proposal(for: follower, value: 6)
    #expect(grown.scale == 1.5)
    #expect(close(grown.offset, SIMD3(4, 0, 0)))
    #expect(diameter.proposal(for: fixed, value: 6).scale == 1)
    #expect(close(diameter.proposal(for: fixed, value: 6).offset, SIMD3(0, 2, 0)))

    let pitch = set("p", [follower], baseline: 20, diameter: false)
    #expect(pitch.proposal(for: follower, value: 24).scale == 1)
    #expect(close(pitch.proposal(for: follower, value: 24).offset, SIMD3(8, 0, 0)))

    // No baseline, no value, or a non-finite value: the knockout stays as evaluated.
    #expect(set("n", [follower], baseline: nil).proposal(for: follower, value: 6).scale == 1)
    #expect(diameter.proposal(for: follower, value: nil).offset == .zero)
    #expect(diameter.proposal(for: follower, value: .infinity).scale == 1)
    #expect(diameter.proposal(for: follower, value: -2).scale == 1)
}

@Test func modelLiftsAlongTheAxisAndScalesOnlyTheCrossSection() {
    let hole = knockout(id: 1, world: translation(SIMD3(10, 0, 0)), travel: SIMD3(1, 0, 0))
    let holes = set("d", [hole], baseline: 4)
    let model = holes.model(for: hole, lift: 3, value: 8, renderOrigin: SIMD3(10, 0, 0))

    func apply(_ p: SIMD3<Double>) -> SIMD3<Double> {
        let r = model * SIMD4(p, 1)
        return SIMD3(r.x, r.y, r.z)
    }
    // Origin: lifted 3 along +Z and moved 4 by travel, in render space.
    #expect(close(apply(.zero), SIMD3(4, 0, 3)))
    // The cross section doubles with the diameter; the length does not change.
    #expect(close(apply(SIMD3(1, 0, 0)) - apply(.zero), SIMD3(2, 0, 0)))
    #expect(close(apply(SIMD3(0, 0, 1)) - apply(.zero), SIMD3(0, 0, 1)))
}

// MARK: - Display: handles and hit testing

@MainActor
private func floatingDisplay(_ knockouts: [ViewportKnockout], diameter: Bool = true,
                             meshes: [UInt32: ViewportMesh] = [1: box(unitBounds)]) -> KnockoutDisplay {
    let display = KnockoutDisplay()
    display.reduceMotion = true
    _ = display.show(set("k", knockouts, diameter: diameter, meshes: meshes))
    return display
}

private func screen(_ point: SIMD3<Double>, _ view: ViewportTransform) -> CGPoint? {
    view.project(point).map { CGPoint(x: $0.x, y: $0.y) }
}

private func transform() -> ViewportTransform {
    var camera = ViewportCamera()
    camera.setStandardView(.diagonal)
    camera.center = .zero
    return camera.transform(viewSize: CGSize(width: 800, height: 600), orthographic: false,
                            renderOrigin: .zero, sceneRadius: 50)
}

@MainActor
@Test func hitFindsTheLiftedKnockoutUnderThePointer() throws {
    let hole = knockout(id: 3, world: translation(SIMD3(10, 0, 0)), isLead: true)
    let display = floatingDisplay([hole])
    #expect(display.isFloating)
    let view = transform()
    let lifted = SIMD3<Double>(10, 0, hole.liftDistance(sceneRadius: 50) + 0.5)
    let screen = try #require(view.project(lifted))

    let hit = try #require(display.hit(at: CGPoint(x: screen.x, y: screen.y), transform: view, sceneRadius: 50,
                                       value: nil))
    #expect(hit.index == 0)
    #expect(close(hit.lift, SIMD3(0, 0, hole.liftDistance(sceneRadius: 50))))
    #expect(close(hit.restingAxisPoint, hit.liftedAxisPoint - hit.lift))
    #expect(abs(hit.liftedAxisPoint.x - 10) < 1e-6 && abs(hit.liftedAxisPoint.y) < 1e-6)

    // The resting hole itself is not a knockout: the grip below still owns it.
    let resting = try #require(view.project(SIMD3(10, 0, 0.5)))
    #expect(display.hit(at: CGPoint(x: resting.x, y: resting.y), transform: view, sceneRadius: 50,
                        value: nil) == nil)
}

@MainActor
@Test func hitIgnoresKnockoutsWhilePunching() throws {
    let hole = knockout(id: 3, world: translation(SIMD3(10, 0, 0)))
    let display = floatingDisplay([hole])
    let view = transform()
    let screen = try #require(view.project(SIMD3(10, 0, hole.liftDistance(sceneRadius: 50) + 0.5)))
    #expect(display.press(value: 6))
    #expect(display.hit(at: CGPoint(x: screen.x, y: screen.y), transform: view, sceneRadius: 50,
                        value: nil) == nil)
}

/// Grabs a lifted knockout a little to each side of its axis and checks that the derived
/// diameter handle widens toward the pointer, wherever the axis points on screen.
@MainActor
private func expectDragOutwardWidens(world: simd_double4x4, sourceLine: SourceLocation = #_sourceLocation) throws {
    let hole = knockout(id: 3, world: world)
    let display = floatingDisplay([hole])
    let view = transform()
    let lift = hole.liftDistance(sceneRadius: 50)
    let middle = hole.axisPoint(atLocalZ: 0.5) + hole.axis * lift
    let source = ViewportEditHandle.diameter(ViewportDiameterHandle(center: hole.axisPoint(atLocalZ: 0.5),
                                                                    radialUnit: SIMD3(1, 0, 0), diameter: 2))
    for sign in [1.0, -1.0] {
        let pointer = try #require(screen(middle + view.camera.right * 0.6 * sign, view), sourceLocation: sourceLine)
        let hit = try #require(display.hit(at: pointer, transform: view, sceneRadius: 50, value: nil),
                               sourceLocation: sourceLine)
        guard case .diameter(let handle) = try #require(display.handle(source, grabbing: hit, transform: view),
                                                        sourceLocation: sourceLine) else {
            Issue.record("expected a diameter handle", sourceLocation: sourceLine)
            return
        }
        let axisOnScreen = try #require(screen(hit.liftedAxisPoint, view), sourceLocation: sourceLine)
        let rimOnScreen = try #require(screen(hit.liftedAxisPoint + handle.radialUnit * 0.5, view),
                                       sourceLocation: sourceLine)
        let outward = (rimOnScreen.x - axisOnScreen.x) * (pointer.x - axisOnScreen.x)
            + (rimOnScreen.y - axisOnScreen.y) * (pointer.y - axisOnScreen.y)
        #expect(outward > 0, "dragging away from the axis widens (side \(sign))", sourceLocation: sourceLine)

        // A click selects the wall on the pointer's side.
        let wall = display.selectionPoint(for: hit, transform: view) - hit.restingAxisPoint
        #expect(simd_dot(wall, view.camera.right) * sign > 0, sourceLocation: sourceLine)
    }
}

@MainActor
@Test func dragOutwardWidensAnUprightKnockout() throws {
    try expectDragOutwardWidens(world: translation(SIMD3(10, 0, 0)))
}

@MainActor
@Test func dragOutwardWidensAKnockoutPointingDownTheScreen() throws {
    // Cut from below: local +Z runs down, so the axis points down the screen.
    try expectDragOutwardWidens(world: simd_double4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, -1, 0, 0),
                                                                SIMD4(0, 0, -1, 0), SIMD4(10, 0, 0, 1))))
}

@MainActor
@Test func dragOutwardWidensASideWallKnockout() throws {
    // A side-wall hole: local +Z runs along world +X.
    try expectDragOutwardWidens(world: simd_double4x4(columns: (SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0),
                                                                SIMD4(1, 0, 0, 0), SIMD4(0, 10, 0, 1))))
}

@MainActor
@Test func aLongSlotClaimsOnlyItsOwnSilhouette() throws {
    let slotBounds = ViewportBounds(min: SIMD3(-30, -4, 0), max: SIMD3(30, 4, 1))
    let slot = ViewportKnockout(id: 9, meshID: 2, world: matrix_identity_double4x4, role: .affected, isLead: true,
                                followsDiameter: false, worldUnitsPerValue: .zero, restingPoint: .zero,
                                localBounds: slotBounds)
    let display = floatingDisplay([slot], diameter: false, meshes: [2: box(slotBounds)])
    let view = transform()
    let lift = slot.liftDistance(sceneRadius: 50)

    let onSlotEnd = try #require(screen(SIMD3(25, 0, lift + 1), view))
    #expect(display.hit(at: onSlotEnd, transform: view, sceneRadius: 50, value: nil)?.index == 0)

    // Inside the slot's longest half-extent, but well beside it.
    let beside = try #require(screen(SIMD3(0, 15, lift + 0.5), view))
    #expect(display.hit(at: beside, transform: view, sceneRadius: 50, value: nil) == nil)
}

@MainActor
@Test func aThinPinIsGrabbableJustOffItsSilhouette() throws {
    let pinBounds = ViewportBounds(min: SIMD3(-0.05, -0.05, 0), max: SIMD3(0.05, 0.05, 2))
    let pin = ViewportKnockout(id: 4, meshID: 3, world: matrix_identity_double4x4, role: .affected, isLead: true,
                               followsDiameter: true, worldUnitsPerValue: .zero, restingPoint: .zero,
                               localBounds: pinBounds)
    let display = floatingDisplay([pin], meshes: [3: box(pinBounds)])
    let view = transform()
    let middle = try #require(screen(SIMD3(0, 0, pin.liftDistance(sceneRadius: 50) + 1), view))
    let nearby = CGPoint(x: middle.x + 3, y: middle.y)
    #expect(display.hit(at: nearby, transform: view, sceneRadius: 50, value: nil)?.index == 0)
    let far = CGPoint(x: middle.x + 40, y: middle.y)
    #expect(display.hit(at: far, transform: view, sceneRadius: 50, value: nil) == nil)
}

@MainActor
@Test func reshowingSettledKnockoutsKeepsOnlyTheLiveGeneration() {
    let display = KnockoutDisplay()
    let holes = set("hole_d@120", [knockout(id: 1), knockout(id: 2)])
    _ = display.show(holes)
    for _ in 0..<180 { _ = display.advance(seconds: 1.0 / 60) }
    #expect(display.isIdle)

    // Each refresh of the same selection replaces the set while nothing moves.
    for _ in 0..<5 { _ = display.show(holes) }
    #expect(display.isIdle)
    #expect(display.retainedGenerations == display.liveGenerations)
    #expect(display.retainedGenerations.count == 1)

    // Seating keeps the departing set until it lands, then releases it.
    _ = display.show(nil)
    #expect(display.retainedGenerations.count == 1)
    for _ in 0..<120 { _ = display.advance(seconds: 1.0 / 60) }
    #expect(display.retainedGenerations.isEmpty)
}

@MainActor
@Test func diameterHandleOpensAcrossTheViewOnTheGrabbedSide() throws {
    let hole = knockout(id: 3, world: translation(SIMD3(10, 0, 0)))
    let display = floatingDisplay([hole])
    let view = transform()
    let source = ViewportEditHandle.diameter(ViewportDiameterHandle(center: SIMD3(10, 0, 0.5),
                                                                    radialUnit: SIMD3(1, 0, 0), diameter: 2))
    for side in [1.0, -1.0] {
        let hit = KnockoutHit(index: 0, knockout: hole, liftedAxisPoint: SIMD3(10, 0, 3.5),
                              restingAxisPoint: SIMD3(10, 0, 0.5), side: side, lift: SIMD3(0, 0, 3))
        guard case .diameter(let handle) = try #require(display.handle(source, grabbing: hit, transform: view)) else {
            Issue.record("expected a diameter handle")
            return
        }
        #expect(abs(simd_dot(handle.radialUnit, hole.axis)) < 1e-9, "radial stays in the cross section")
        #expect(abs(simd_length(handle.radialUnit) - 1) < 1e-9)
        #expect(simd_dot(handle.radialUnit, view.camera.right) * side > 0, "dragging outward widens")
        #expect(handle.center == hit.liftedAxisPoint)
        #expect(handle.diameter == 2)
    }
}

@MainActor
@Test func linearHandleMovesOnlyFromTheLeadAndFollowsTheLift() throws {
    let lead = knockout(id: 1, isLead: true)
    let sibling = knockout(id: 2, world: translation(SIMD3(20, 0, 0)))
    let display = floatingDisplay([lead, sibling], diameter: false)
    let view = transform()
    let source = ViewportEditHandle.linear(ViewportLinearHandle(anchor: SIMD3(0, 0, 1), axis: SIMD3(1, 0, 0),
                                                                value: 20, valuePerUnit: 1))
    let lift = SIMD3<Double>(0, 0, 3)
    func hit(_ knockout: ViewportKnockout, _ index: Int) -> KnockoutHit {
        KnockoutHit(index: index, knockout: knockout, liftedAxisPoint: .zero, restingAxisPoint: .zero, side: 1,
                    lift: lift)
    }
    guard case .linear(let moved) = try #require(display.handle(source, grabbing: hit(lead, 0), transform: view))
    else {
        Issue.record("expected a linear handle")
        return
    }
    #expect(close(moved.anchor, SIMD3(0, 0, 4)))
    #expect(moved.value == 20)
    #expect(display.handle(source, grabbing: hit(sibling, 1), transform: view) == nil)

    // A diameter handle cannot be taken from a set whose dragged value is not a diameter.
    let diameter = ViewportEditHandle.diameter(ViewportDiameterHandle(center: .zero, radialUnit: SIMD3(1, 0, 0),
                                                                      diameter: 2))
    #expect(display.handle(diameter, grabbing: hit(lead, 0), transform: view) == nil)
}

@MainActor
@Test func passiveKnockoutsCannotBeDragged() {
    let passive = knockout(id: 1, role: .passive, isLead: true)
    let display = floatingDisplay([passive])
    let hit = KnockoutHit(index: 0, knockout: passive, liftedAxisPoint: .zero, restingAxisPoint: .zero, side: 1,
                          lift: .zero)
    let source = ViewportEditHandle.diameter(ViewportDiameterHandle(center: .zero, radialUnit: SIMD3(1, 0, 0),
                                                                    diameter: 2))
    #expect(display.handle(source, grabbing: hit, transform: transform()) == nil)
    #expect(!display.press(value: 3), "only affected knockouts punch")
}

@Test func anUncenteredCutterLiftsAboutTheMiddleOfItsBounds() {
    // cube([10, 4, 2]) has its origin at a corner, so its axis runs through the middle instead.
    let pocket = knockout(id: 1, world: translation(SIMD3(20, 0, 0)),
                          bounds: ViewportBounds(min: .zero, max: SIMD3(10, 4, 2)))
    #expect(close(pocket.axisPoint(atLocalZ: 2), SIMD3(25, 2, 2)))

    // A centered cutter keeps its origin, and so does a five-sided cylinder whose bounds sit
    // slightly off its axis, so its diameter handle stays on the true axis.
    #expect(close(ViewportKnockout.localAxisPoint(in: unitBounds, atZ: 1), SIMD3(0, 0, 1)))
    let pentagon = ViewportBounds(min: SIMD3(-0.809, -0.951, 0), max: SIMD3(1, 0.951, 1))
    #expect(close(ViewportKnockout.localAxisPoint(in: pentagon, atZ: 0), .zero))
}

@MainActor
@Test func aGrabbedUncenteredCutterCentersOnItsOwnBody() throws {
    let bounds = ViewportBounds(min: .zero, max: SIMD3(10, 4, 2))
    let pocket = knockout(id: 1, bounds: bounds)
    let display = floatingDisplay([pocket], meshes: [1: box(bounds)])
    let view = transform()
    let lift = pocket.liftDistance(sceneRadius: 50)
    let screen = try #require(view.project(SIMD3(5, 2, lift + 1)))

    let hit = try #require(display.hit(at: CGPoint(x: screen.x, y: screen.y), transform: view, sceneRadius: 50,
                                       value: nil))
    #expect(abs(hit.restingAxisPoint.x - 5) < 1e-6 && abs(hit.restingAxisPoint.y - 2) < 1e-6)
    #expect(abs(hit.liftedAxisPoint.x - 5) < 1e-6 && abs(hit.liftedAxisPoint.y - 2) < 1e-6)
}

@MainActor
@Test func overlaysCanFollowALiftedKnockoutIntoTheAir() {
    let hole = knockout(id: 3, world: translation(SIMD3(10, 0, 0)))
    let display = floatingDisplay([hole])
    let lift = display.lift(for: 3, sceneRadius: 50)
    #expect(lift.map { close($0, SIMD3(0, 0, hole.liftDistance(sceneRadius: 50))) } == true)
    #expect(display.lift(for: 4, sceneRadius: 50) == nil, "an instance without a knockout stays put")

    // Punched home, the knockout is back in its hole and so is the overlay's point.
    #expect(display.press(value: 4))
    for _ in 0..<60 { _ = display.advance(seconds: 1.0 / 60) }
    #expect(display.lift(for: 3, sceneRadius: 50).map { simd_length($0) < 1e-9 } == true)

    _ = display.show(nil)
    #expect(display.lift(for: 3, sceneRadius: 50) == nil)
}

@MainActor
@Test func displayReportsPunchAfterTheProofAndClearsOnDismiss() {
    let display = floatingDisplay([knockout(id: 1), knockout(id: 2)])
    #expect(display.press(value: 5))
    #expect(display.isPressing)
    #expect(display.release(proved: true) == .punched(count: 2))
    #expect(display.release(proved: true) == nil)

    _ = display.show(nil)
    #expect(display.set == nil)
    #expect(display.count == 0)
}

// MARK: - Face normals

@Test func meshUploadKeepsOneFaceNormalPerKeptTriangle() {
    let mesh = ViewportMesh(positions: [
        SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1),
    ], indices: [
        0, 1, 2, // +Z
        0, 0, 1, // degenerate: dropped
        0, 2, 1, // -Z
        0, 3, 1, // a wall facing +Y
        0, 1, 9, // out of range: dropped
    ])
    let upload = ViewportMeshUpload(mesh: mesh)
    #expect(upload.indices.count == 9)
    #expect(upload.faceNormals.count == 3)
    #expect(upload.faceNormals[0] == SIMD4(0, 0, 1, 0))
    #expect(upload.faceNormals[1] == SIMD4(0, 0, -1, 0))
    #expect(upload.faceNormals[2] == SIMD4(0, 1, 0, 0))
}

@Test func faceNormalsStayExactForHairThinSlivers() {
    // A sliver a millionth wide, far from the origin: Float positions would lose its direction.
    let mesh = ViewportMesh(positions: [
        SIMD3(1_000, 0, 0), SIMD3(1_010, 0, 0), SIMD3(1_005, 1e-6, 0),
    ], indices: [0, 1, 2])
    let normal = ViewportMeshUpload(mesh: mesh, renderOrigin: .zero).faceNormals[0]
    #expect(abs(normal.z - 1) < 1e-6)
}
