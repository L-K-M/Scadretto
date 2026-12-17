import Foundation
import simd

/// A subtracted operand lifted out of the part, so the material a hole removes can be seen and
/// held. A knockout is a proposal surface only: the brass mesh under it stays the last proven
/// evaluation, and the knockout never changes it.
///
/// Positions are the operand's own local mesh placed by `world`, as the worker reports it. The
/// local +Z axis is the lift axis: a cylinder rises along its own extrusion, out of a side wall
/// as readily as out of a top face.
public struct ViewportKnockout: Equatable, Sendable {
    public enum Role: Equatable, Sendable {
        /// Driven by the selected expression. It previews the drag and can be grabbed.
        case affected
        /// Shown by Lift All Knockouts. Clicking it selects it.
        case passive
    }

    /// The executed instance this knockout draws.
    public let id: UInt32
    /// The operand mesh, shared by identical occurrences.
    public let meshID: UInt32
    public let world: simd_double4x4
    public let role: Role
    /// The occurrence the user picked. It anchors a linear drag.
    public let isLead: Bool
    /// Whether its radius follows a dragged diameter exactly.
    public let followsDiameter: Bool
    /// World displacement of this occurrence for +1 of the dragged value.
    public let worldUnitsPerValue: SIMD3<Double>
    /// The stock surface on the lift axis below the knockout's mouth, where its shadow falls.
    public let restingPoint: SIMD3<Double>?
    /// Bounds of the local mesh.
    public let localBounds: ViewportBounds

    public init(id: UInt32, meshID: UInt32, world: simd_double4x4, role: Role, isLead: Bool,
                followsDiameter: Bool, worldUnitsPerValue: SIMD3<Double>, restingPoint: SIMD3<Double>?,
                localBounds: ViewportBounds) {
        self.id = id
        self.meshID = meshID
        self.world = world
        self.role = role
        self.isLead = isLead
        self.followsDiameter = followsDiameter
        self.worldUnitsPerValue = worldUnitsPerValue
        self.restingPoint = restingPoint
        self.localBounds = localBounds
    }

    /// Unit world direction of the local +Z axis.
    public var axis: SIMD3<Double> {
        let column = SIMD3(world.columns.2.x, world.columns.2.y, world.columns.2.z)
        let length = simd_length(column)
        return length > 1e-12 ? column / length : SIMD3(0, 0, 1)
    }

    /// World length along the lift axis.
    public var length: Double {
        let column = SIMD3(world.columns.2.x, world.columns.2.y, world.columns.2.z)
        return (localBounds.max.z - localBounds.min.z) * simd_length(column)
    }

    /// World radius across the local XY plane, for shadows and hit slop.
    public var radius: Double {
        let x = simd_length(SIMD3(world.columns.0.x, world.columns.0.y, world.columns.0.z))
        let y = simd_length(SIMD3(world.columns.1.x, world.columns.1.y, world.columns.1.z))
        let size = localBounds.max - localBounds.min
        return max(size.x * x, size.y * y) / 2
    }

    /// World radius of the narrowest cross section: the reach a thin knockout's grab slop
    /// extends from its axis, so a long slot does not claim clicks beside its silhouette.
    public var inscribedRadius: Double {
        let x = simd_length(SIMD3(world.columns.0.x, world.columns.0.y, world.columns.0.z))
        let y = simd_length(SIMD3(world.columns.1.x, world.columns.1.y, world.columns.1.z))
        let size = localBounds.max - localBounds.min
        return min(size.x * x, size.y * y) / 2
    }

    /// The world point on the axis at a local height, before lifting.
    func axisPoint(atLocalZ z: Double) -> SIMD3<Double> {
        let point = world * SIMD4(Self.localAxisPoint(in: localBounds, atZ: z), 1)
        return SIMD3(point.x, point.y, point.z)
    }

    /// The local point at height `z` that the lift axis passes through. It is the local origin
    /// when that lies near the middle of the cross section, as for a cylinder, including one whose
    /// few sides leave its bounds slightly off center. Otherwise it is the middle of the bounds,
    /// as for an uncentered `cube` whose origin is a corner, so rings, shadow and grab stay on it.
    public static func localAxisPoint(in bounds: ViewportBounds, atZ z: Double) -> SIMD3<Double> {
        let middle = SIMD2((bounds.min.x + bounds.max.x) / 2, (bounds.min.y + bounds.max.y) / 2)
        let half = SIMD2((bounds.max.x - bounds.min.x) / 2, (bounds.max.y - bounds.min.y) / 2)
        let originNearMiddle = abs(middle.x) <= half.x * 0.25 && abs(middle.y) <= half.y * 0.25
        return originNearMiddle ? SIMD3(0, 0, z) : SIMD3(middle.x, middle.y, z)
    }

    /// Full travel out of the material: its own length plus a clearance scaled to the scene, so a
    /// through-hole's slug clears the plate and a long slot cutter does not leave the view.
    public func liftDistance(sceneRadius: Double) -> Double {
        let length = max(self.length, radius)
        let clearance = min(max(length * 0.3, sceneRadius * 0.04), sceneRadius * 0.15)
        return length + clearance
    }
}

/// The knockouts shown for one selection, or for Lift All Knockouts.
public struct ViewportKnockoutSet: Sendable {
    /// What the knockouts stand for. A new set with the same key keeps its knockouts in the air
    /// and continues their motion, as when the punched result of an edit replaces the scene.
    public let key: String
    public let knockouts: [ViewportKnockout]
    public let meshes: [UInt32: ViewportMesh]
    /// The dragged property's value at the start of a drag. Nil when nothing can be dragged.
    public let baseline: Double?
    /// Whether the dragged value is a diameter, which scales a following knockout's radius.
    public let draggedValueIsDiameter: Bool
    /// Affected occurrences beyond the drawing budget.
    public let omitted: Int

    public init(key: String, knockouts: [ViewportKnockout], meshes: [UInt32: ViewportMesh], baseline: Double?,
                draggedValueIsDiameter: Bool, omitted: Int = 0) {
        self.key = key
        self.knockouts = knockouts
        self.meshes = meshes
        self.baseline = baseline
        self.draggedValueIsDiameter = draggedValueIsDiameter
        self.omitted = omitted
    }

    /// How one knockout is shaped and placed for a proposed value, before lifting.
    ///
    /// A diameter scales the local XY plane by `value / baseline`, which is exact for a cylinder
    /// centered on its axis. Any value moves the occurrence by its traced travel per unit.
    func proposal(for knockout: ViewportKnockout, value: Double?) -> (scale: Double, offset: SIMD3<Double>) {
        guard let baseline, let value, value.isFinite, baseline.isFinite else { return (1, .zero) }
        let delta = value - baseline
        let scale = draggedValueIsDiameter && knockout.followsDiameter && baseline > 0 && value > 0
            ? value / baseline : 1
        return (scale, knockout.worldUnitsPerValue * delta)
    }

    /// The render-space model matrix for a knockout lifted by `lift` world units and shaped for a
    /// proposed value.
    func model(for knockout: ViewportKnockout, lift: Double, value: Double?,
               renderOrigin: SIMD3<Double>) -> simd_double4x4 {
        let (scale, offset) = proposal(for: knockout, value: value)
        var placement = matrix_identity_double4x4
        let translation = knockout.axis * lift + offset - renderOrigin
        placement.columns.3 = SIMD4(translation, 1)
        var radial = matrix_identity_double4x4
        radial.columns.0.x = scale
        radial.columns.1.y = scale
        return placement * knockout.world * radial
    }
}

/// What the knockouts are doing, which decides where their springs head.
enum KnockoutStage: Equatable {
    /// In the air above their holes, following any drag.
    case floating
    /// A committed edit is punching them back into the part. They hold at the bottom until the
    /// evaluation that proves the edit arrives.
    case pressing(proofArrived: Bool, rejected: Bool)
    /// Returning to the air: with a kick and a bounce after a proof, settling quietly after a
    /// failure.
    case rising(proved: Bool)
}

/// A damped spring for one knockout's lift, as a fraction of its full lift (0 seated, 1 in the
/// air). `response` is the undamped period in seconds and `dampingRatio` below 1 overshoots.
struct KnockoutSpring: Equatable {
    var position: Double
    var velocity: Double = 0

    mutating func advance(toward target: Double, seconds: Double, response: Double, dampingRatio: Double) {
        guard seconds > 0 else { return }
        let omega = 2 * Double.pi / max(response, 1e-3)
        let stiffness = omega * omega
        let damping = 2 * dampingRatio * omega
        // Fixed substeps keep semi-implicit Euler stable across a stalled frame.
        var remaining = min(seconds, 0.1)
        let step = 1.0 / 480
        while remaining > 0 {
            let dt = min(step, remaining)
            let acceleration = stiffness * (target - position) - damping * velocity
            velocity += acceleration * dt
            position += velocity * dt
            remaining -= dt
        }
    }

    func isSettled(at target: Double) -> Bool {
        abs(position - target) < 0.002 && abs(velocity) < 0.01
    }
}

/// The animated state of the knockouts on screen. Pure value logic, stepped by the viewport's
/// display link, so its timing rules can be tested without a window.
struct KnockoutMotion: Equatable {
    /// Something the user should hear or feel.
    enum Event: Equatable {
        /// A new set left the part: one note per knockout, in iteration order.
        case lifted(count: Int)
        /// The proof of an edit arrived while the punch was down.
        case punched(count: Int)
        /// The edit's evaluation failed or was canceled, so the punch came back unproven.
        case rejected
        /// A dismissed set settled back into its holes.
        case seated
    }

    struct Slot: Equatable {
        var spring: KnockoutSpring
        /// Seconds before this slot starts toward its target, for the iteration-order ripple.
        var delay: Double
        var opacity: Double
        /// The set whose geometry this slot draws, and its index there. A departing slot keeps
        /// drawing the set it belonged to after a new set replaces it.
        var generation: Int
        var index: Int
        /// Part of the current punch.
        var pressed = false
    }

    static let liftStagger = 0.035
    static let riseStagger = 0.028
    static let fadeSeconds = 0.14
    /// Lift fraction below which a pressed knockout counts as bottomed.
    static let bottom = 0.04

    private(set) var stage: KnockoutStage = .floating
    private(set) var slots: [Slot] = []
    /// Knockouts of a dismissed set, sinking back into their holes before they fade.
    private(set) var departing: [Slot] = []
    var reduceMotion = false

    /// Nothing will change until an outside call: the display link can stop.
    var isIdle: Bool {
        guard departing.isEmpty else { return false }
        switch stage {
        case .rising, .pressing(proofArrived: true, _): return false
        case .floating, .pressing: break
        }
        return slots.allSatisfy { $0.delay <= 0 && $0.opacity >= 1 && $0.spring.isSettled(at: target(for: $0)) }
    }

    private func target(for slot: Slot) -> Double {
        if case .pressing = stage, slot.pressed { return 0 }
        return 1
    }

    var isPressing: Bool {
        if case .pressing = stage { return true }
        return false
    }

    /// Generations still drawn, so their geometry can be released when this is empty.
    var liveGenerations: Set<Int> { Set((slots + departing).map(\.generation)) }

    /// Replaces the set. `carry` names, for each new knockout, the current slot it continues, if
    /// any: a continued knockout stays where it is, mid-flight or pressed, and draws the new
    /// geometry. Current slots nobody continues sink back into their holes; new knockouts without
    /// a predecessor lift with the iteration-order ripple.
    mutating func show(carrying carry: [Int?], generation: Int) -> Event? {
        let current = slots
        var continued = Set<Int>()
        var next: [Slot] = []
        var order = 0
        for (index, source) in carry.enumerated() {
            if let source, current.indices.contains(source), !continued.contains(source) {
                var slot = current[source]
                slot.generation = generation
                slot.index = index
                continued.insert(source)
                next.append(slot)
            } else {
                next.append(Slot(spring: KnockoutSpring(position: reduceMotion ? 1 : 0),
                                 delay: reduceMotion ? 0 : Double(order) * Self.liftStagger,
                                 opacity: reduceMotion ? 1 : 0, generation: generation, index: index))
                order += 1
            }
        }
        departing += current.indices.filter { !continued.contains($0) }.map { current[$0] }.filter { $0.opacity > 0 }
        if continued.isEmpty { stage = .floating }
        slots = next
        return order > 0 ? .lifted(count: order) : nil
    }

    /// Sends every knockout back into its hole and drops the set.
    mutating func dismiss() {
        departing += slots.filter { $0.opacity > 0 }
        slots = []
        stage = .floating
    }

    /// A committed edit punches the given knockouts into the part, all at once like a gang
    /// punch. The others stay in the air.
    mutating func press(_ indices: Set<Int>) {
        guard slots.contains(where: { indices.contains($0.index) }) else { return }
        stage = .pressing(proofArrived: false, rejected: false)
        for index in slots.indices {
            slots[index].pressed = indices.contains(slots[index].index)
            if slots[index].pressed { slots[index].delay = 0 }
        }
    }

    /// The evaluation for the pressed edit finished. A proof lets them rise with a punch; a
    /// rejection lets them rise quietly. Before the bottom is reached the release waits for it.
    mutating func release(proved: Bool) -> Event? {
        guard case .pressing = stage else { return nil }
        stage = .pressing(proofArrived: true, rejected: !proved)
        return riseIfBottomed()
    }

    private mutating func riseIfBottomed() -> Event? {
        guard case .pressing(true, let rejected) = stage else { return nil }
        let pressed = slots.filter(\.pressed)
        guard reduceMotion || pressed.allSatisfy({ $0.spring.position <= Self.bottom }) else { return nil }
        stage = .rising(proved: !rejected)
        var order = 0
        for index in slots.indices where slots[index].pressed {
            slots[index].pressed = false
            slots[index].delay = reduceMotion ? 0 : Double(order) * Self.riseStagger
            // A proven punch springs back with a kick; a rejected one lifts without it.
            slots[index].spring.velocity = reduceMotion || rejected ? 0 : 3.2
            order += 1
        }
        return rejected ? .rejected : .punched(count: pressed.count)
    }

    /// Steps every spring. Returns events that became due.
    mutating func advance(seconds: Double) -> [Event] {
        var events: [Event] = []
        let (response, damping): (Double, Double) = switch stage {
        case .floating: (0.34, 0.68)
        case .pressing: (0.17, 1)
        case .rising(let proved): (0.40, proved ? 0.5 : 0.9)
        }
        for index in slots.indices {
            var slot = slots[index]
            let target = target(for: slot)
            slot.opacity = min(1, slot.opacity + seconds / Self.fadeSeconds)
            if slot.delay > 0 {
                slot.delay -= seconds
            } else if reduceMotion {
                slot.spring = KnockoutSpring(position: target)
            } else {
                // A pressed knockout drives home faster than one returning to the air, and
                // underdamped, so it is still moving fast when it reaches the bottom.
                let pressing = target == 0
                slot.spring.advance(toward: target, seconds: seconds, response: pressing ? 0.17 : response,
                                    dampingRatio: pressing ? 0.6 : damping)
                // A punch stops dead at the bottom of its stroke instead of passing through.
                if pressing, slot.spring.position <= 0 {
                    slot.spring = KnockoutSpring(position: 0)
                }
            }
            slots[index] = slot
        }
        if let event = riseIfBottomed() { events.append(event) }
        if case .rising = stage, slots.allSatisfy({ $0.delay <= 0 && $0.spring.isSettled(at: 1) }) {
            stage = .floating
        }

        let hadDeparting = !departing.isEmpty
        for index in departing.indices {
            var slot = departing[index]
            if reduceMotion || slot.spring.position <= 0.05 {
                slot.spring = KnockoutSpring(position: 0)
                slot.opacity -= seconds / Self.fadeSeconds
            } else {
                slot.spring.advance(toward: 0, seconds: seconds, response: 0.24, dampingRatio: 0.9)
            }
            departing[index] = slot
        }
        departing.removeAll { $0.opacity <= 0 }
        if hadDeparting, departing.isEmpty { events.append(.seated) }
        return events
    }
}
