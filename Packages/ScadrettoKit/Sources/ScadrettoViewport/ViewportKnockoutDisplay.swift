import AppKit
import simd

/// Public knockout moments for sound and haptics. The viewport only reports them.
public enum ViewportKnockoutEvent: Equatable, Sendable {
    /// Knockouts left the part, in iteration order.
    case lifted(count: Int)
    /// An edit's evaluated result arrived under the pressed knockouts.
    case punched(count: Int)
    /// The pressed edit did not produce a result; the knockouts came back unproven.
    case rejected
    /// Dismissed knockouts settled back into their holes.
    case seated
}

/// What one frame draws for the knockouts, already in render space.
struct KnockoutFrame {
    struct Draw {
        let generation: Int
        let meshID: UInt32
        let model: simd_float4x4
        let tint: SIMD4<Float>
        let emphasis: Float
        let opacity: Float
    }

    var draws: [Draw] = []
    /// Contact shadows as triangles; see `scadrettoShadowFragment`.
    var shadows: [ViewportVertex] = []
    /// Rims and plumb lines, depth tested against the part.
    var lines: [ViewportVertex] = []

    var isEmpty: Bool { draws.isEmpty && shadows.isEmpty && lines.isEmpty }
}

/// A knockout under the pointer.
struct KnockoutHit {
    let index: Int
    let knockout: ViewportKnockout
    /// The world point on the lifted knockout's axis nearest the pointer ray.
    let liftedAxisPoint: SIMD3<Double>
    /// The same point back in the part, where the knockout is cut.
    let restingAxisPoint: SIMD3<Double>
    /// +1 when the pointer is on the right of the axis on screen, -1 on the left.
    let side: Double
    /// World lift currently applied.
    let lift: SIMD3<Double>
}

/// Owns the knockouts on screen: the sets they came from, their motion, hit testing and the
/// geometry of each frame. `ViewportView` forwards input and draws what it returns.
@MainActor
final class KnockoutDisplay {
    private static let mint = SIMD3<Float>(0.55, 1.0, 0.86)
    private static let mintLight = SIMD3<Float>(0.80, 1.0, 0.94)
    private static let amber = SIMD3<Float>(1.0, 0.77, 0.38)

    private(set) var set: ViewportKnockoutSet?
    private var generation = 0
    /// Sets still drawn by a live or departing slot, by generation.
    private var retained: [Int: ViewportKnockoutSet] = [:]
    private var motion = KnockoutMotion()
    /// The value of the edit being punched, shown until the proven set replaces this one.
    private var committedValue: Double?
    /// Index of the knockout under the pointer, for its brighter rim.
    var hovered: Int?
    /// Index of the knockout being dragged.
    var active: Int?
    /// When the current press began, for the stale dim of a slow evaluation.
    private(set) var pressStarted: CFTimeInterval?
    /// Knockouts in the current punch, and when its proof landed: each hole mouth throws off a
    /// ring that widens and fades, marking where material was just removed.
    private var punched: Set<Int> = []
    private var impact: CFTimeInterval?
    private static let impactSeconds = 0.32
    /// Ray-test indices of the current set's local meshes, built when first hit tested.
    private var surfaces: [UInt32: ViewportSurfaceIndex?] = [:]
    /// Points a pointer may miss a thin knockout by and still take hold of it.
    private static let grabSlop = 5.0

    var reduceMotion: Bool {
        get { motion.reduceMotion }
        set { motion.reduceMotion = newValue }
    }

    var isIdle: Bool { motion.isIdle && impact == nil }
    var isPressing: Bool { motion.isPressing }
    var isEmpty: Bool { motion.slots.isEmpty && motion.departing.isEmpty }
    var count: Int { motion.slots.count }
    /// Whether the live knockouts are up and still, so they can be grabbed.
    var isFloating: Bool { motion.stage == .floating && !motion.slots.isEmpty }
    var liveGenerations: Set<Int> { motion.liveGenerations }
    /// Generations whose sets are kept for drawing. Only live ones are kept.
    var retainedGenerations: Set<Int> { Set(retained.keys) }

    /// Shows a set. Returns the generation whose meshes the renderer must upload, if any, and
    /// the event to play.
    func show(_ newSet: ViewportKnockoutSet?) -> (generation: Int?, event: ViewportKnockoutEvent?) {
        surfaces = [:]
        guard let newSet, !newSet.knockouts.isEmpty else {
            motion.dismiss()
            set = nil
            committedValue = nil
            hovered = nil
            active = nil
            pruneRetained()
            return (nil, nil)
        }
        let carry = Self.carry(from: set, to: newSet)
        generation += 1
        retained[generation] = newSet
        if set?.key != newSet.key { hovered = nil }
        active = nil
        set = newSet
        committedValue = nil
        let event = motion.show(carrying: carry, generation: generation)
        // A set that only continues settled knockouts leaves the motion idle, so the display
        // link that otherwise prunes will not run.
        pruneRetained()
        return (generation, event.flatMap(Self.publicEvent))
    }

    /// Which current knockout each new one continues. The same key continues by position, as
    /// when a proven evaluation replaces the scene and its instance IDs. A different key in the
    /// same scene, such as turning Lift All Knockouts off, continues the same instances.
    nonisolated static func carry(from current: ViewportKnockoutSet?, to next: ViewportKnockoutSet) -> [Int?] {
        guard let current else { return next.knockouts.map { _ in nil } }
        if current.key == next.key {
            return next.knockouts.indices.map { $0 < current.knockouts.count ? $0 : nil }
        }
        let byID = Dictionary(current.knockouts.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        return next.knockouts.map { byID[$0.id] }
    }

    /// Punches the affected knockouts after a committed edit, holding the committed shape.
    func press(value: Double?) -> Bool {
        guard let set else { return false }
        let affected = Set(set.knockouts.indices.filter { set.knockouts[$0].role == .affected })
        guard !affected.isEmpty else { return false }
        committedValue = value
        punched = affected
        motion.press(affected)
        active = nil
        pressStarted = CACurrentMediaTime()
        return true
    }

    func release(proved: Bool) -> ViewportKnockoutEvent? {
        guard motion.isPressing else { return nil }
        pressStarted = nil
        return noteImpact(motion.release(proved: proved).flatMap(Self.publicEvent))
    }

    func advance(seconds: Double) -> [ViewportKnockoutEvent] {
        let events = motion.advance(seconds: seconds).compactMap { noteImpact(Self.publicEvent($0)) }
        pruneRetained()
        if let impact, CACurrentMediaTime() - impact > Self.impactSeconds { self.impact = nil }
        return events
    }

    private func pruneRetained() {
        let live = motion.liveGenerations
        retained = retained.filter { live.contains($0.key) }
    }

    private func noteImpact(_ event: ViewportKnockoutEvent?) -> ViewportKnockoutEvent? {
        if case .punched = event, !reduceMotion { impact = CACurrentMediaTime() }
        return event
    }

    private static func publicEvent(_ event: KnockoutMotion.Event) -> ViewportKnockoutEvent? {
        switch event {
        case .lifted(let count): .lifted(count: count)
        case .punched(let count): .punched(count: count)
        case .rejected: .rejected
        case .seated: .seated
        }
    }

    /// The world lift of a live knockout at its current spring position.
    func lift(at index: Int, sceneRadius: Double) -> SIMD3<Double>? {
        guard let set, let slot = motion.slots.first(where: { $0.index == index }),
              set.knockouts.indices.contains(index) else { return nil }
        let knockout = set.knockouts[index]
        return knockout.axis * knockout.liftDistance(sceneRadius: sceneRadius) * max(slot.spring.position, 0)
    }

    /// The live knockout's display offset for an instance, so other overlays can follow it.
    func displayOffset(for instance: UInt32, value: Double?, sceneRadius: Double) -> SIMD3<Double>? {
        guard let set, let index = set.knockouts.firstIndex(where: { $0.id == instance }),
              let lift = lift(at: index, sceneRadius: sceneRadius) else { return nil }
        return lift + set.proposal(for: set.knockouts[index], value: value ?? committedValue).offset
    }

    // MARK: - Hit testing

    /// The floating knockout under a view point, nearest the eye. The pointer must be on the
    /// lifted knockout's own surface, or within a few points of its axis inside its narrowest
    /// cross section, so a thin pin is still easy to take hold of while a long slot does not
    /// claim clicks beside it.
    func hit(at point: CGPoint, transform: ViewportTransform, sceneRadius: Double, value: Double?) -> KnockoutHit? {
        guard let set, isFloating else { return nil }
        let ray = transform.ray(throughViewPoint: point)
        var best: (hit: KnockoutHit, depth: Double)?
        for slot in motion.slots where slot.spring.position > 0.5 && slot.opacity > 0.5 {
            let knockout = set.knockouts[slot.index]
            let liftDistance = knockout.liftDistance(sceneRadius: sceneRadius) * slot.spring.position
            let lift = knockout.axis * liftDistance
            let (scale, offset) = set.proposal(for: knockout, value: value)
            let shift = lift + offset
            let bottom = knockout.axisPoint(atLocalZ: knockout.localBounds.min.z) + shift
            let top = knockout.axisPoint(atLocalZ: knockout.localBounds.max.z) + shift
            guard let a = transform.project(bottom), let b = transform.project(top),
                  (0...1).contains(a.z), (0...1).contains(b.z) else { continue }
            let along = SIMD2(b.x - a.x, b.y - a.y)
            let lengthSquared = simd_length_squared(along)
            let relative = SIMD2(point.x - a.x, point.y - a.y)
            let t = lengthSquared > 1e-9 ? min(max(simd_dot(relative, along) / lengthSquared, 0), 1) : 0

            // The axis point nearest the pointer ray, clamped to the knockout's length.
            let axis = top - bottom
            let w0 = ray.origin - bottom
            let aa = simd_dot(axis, axis)
            let ab = simd_dot(axis, ray.direction) / max(simd_length(ray.direction), 1e-12)
            let unitDirection = simd_normalize(ray.direction)
            let denominator = aa - ab * ab
            var s = t
            if aa > 1e-12, denominator > 1e-12 {
                s = (simd_dot(axis, w0) - ab * simd_dot(unitDirection, w0)) / denominator
            }
            s = min(max(s, 0), 1)
            let lifted = bottom + axis * s

            let model = set.model(for: knockout, lift: liftDistance, value: value, renderOrigin: .zero)
            let depth: Double
            if let surface = surfaceDepth(of: knockout, model: model, along: ray) {
                depth = surface
            } else {
                let nearest = SIMD2(a.x, a.y) + along * t
                let distance = simd_length(SIMD2(point.x, point.y) - nearest)
                let inscribed = knockout.inscribedRadius * scale / max(transform.worldPerPoint(at: lifted), 1e-9)
                guard distance <= inscribed + Self.grabSlop else { continue }
                depth = simd_dot(lifted - ray.origin, ray.direction) / max(simd_length_squared(ray.direction), 1e-12)
            }

            let side = Self.side(of: point, from: lifted, toward: Self.radialDirection(across: knockout.axis,
                                                                                       camera: transform.camera),
                                 reach: knockout.radius * scale, transform: transform)
            let hit = KnockoutHit(index: slot.index, knockout: knockout, liftedAxisPoint: lifted,
                                  restingAxisPoint: lifted - shift, side: side, lift: lift)
            if best.map({ depth < $0.depth }) ?? true { best = (hit, depth) }
        }
        return best?.hit
    }

    /// Where the ray first meets the knockout's own mesh, in the ray's parameter units, which
    /// compare across knockouts because each test transforms the same ray.
    private func surfaceDepth(of knockout: ViewportKnockout, model: simd_double4x4, along ray: ViewportRay) -> Double? {
        guard abs(model.determinant) > 1e-12, let surface = surface(for: knockout.meshID) else { return nil }
        let inverse = model.inverse
        let origin = inverse * SIMD4(ray.origin, 1)
        let direction = inverse * SIMD4(ray.direction, 0)
        let local = ViewportRay(origin: SIMD3(origin.x, origin.y, origin.z),
                                direction: SIMD3(direction.x, direction.y, direction.z))
        return surface.hit(along: local)?.distance
    }

    private func surface(for meshID: UInt32) -> ViewportSurfaceIndex? {
        if let cached = surfaces[meshID] { return cached }
        let index = set?.meshes[meshID].flatMap { ViewportSurfaceIndex(mesh: $0) }
        surfaces[meshID] = .some(index)
        return index
    }

    /// The world direction across a knockout that a diameter drag follows: the view's right
    /// vector laid into the cross section, or its up vector when the axis runs left to right.
    private static func radialDirection(across axis: SIMD3<Double>, camera: ViewportCamera) -> SIMD3<Double>? {
        func flat(_ vector: SIMD3<Double>) -> SIMD3<Double>? {
            let flat = vector - axis * simd_dot(vector, axis)
            return simd_length(flat) > 0.2 ? simd_normalize(flat) : nil
        }
        return flat(camera.right) ?? flat(camera.screenUp)
    }

    /// +1 when the pointer lies on the side of the axis that `direction` points to on screen,
    /// -1 on the other side. Measured on screen, so it holds however the axis itself is turned.
    private static func side(of point: CGPoint, from axisPoint: SIMD3<Double>, toward direction: SIMD3<Double>?,
                             reach: Double, transform: ViewportTransform) -> Double {
        guard let direction, let center = transform.project(axisPoint),
              let tip = transform.project(axisPoint + direction * max(reach, 1e-6)) else { return 1 }
        let screen = SIMD2(tip.x - center.x, tip.y - center.y)
        let offset = SIMD2(point.x - center.x, point.y - center.y)
        return simd_dot(screen, offset) >= 0 ? 1 : -1
    }

    /// A drag handle that takes hold of a lifted knockout and edits the same property as `handle`.
    ///
    /// A diameter is pulled across the screen: the radial direction is the view's right vector
    /// laid into the knockout's local XY plane, flipped to the side that was grabbed, so dragging
    /// away from the axis always widens it. A linear value moves only from the occurrence the
    /// user picked, because the value per unit differs at other iterations.
    func handle(_ handle: ViewportEditHandle, grabbing hit: KnockoutHit,
                transform: ViewportTransform) -> ViewportEditHandle? {
        guard hit.knockout.role == .affected else { return nil }
        switch handle {
        case .diameter(let diameter):
            guard hit.knockout.followsDiameter, set?.draggedValueIsDiameter == true else { return nil }
            guard let worldDirection = Self.radialDirection(across: hit.knockout.axis, camera: transform.camera) else {
                return nil
            }
            let world = hit.knockout.world
            let basis = simd_double3x3(SIMD3(world.columns.0.x, world.columns.0.y, world.columns.0.z),
                                       SIMD3(world.columns.1.x, world.columns.1.y, world.columns.1.z),
                                       SIMD3(world.columns.2.x, world.columns.2.y, world.columns.2.z))
            guard abs(basis.determinant) > 1e-12 else { return nil }
            let local = basis.inverse * (worldDirection * hit.side)
            let planar = SIMD2(local.x, local.y)
            guard simd_length(planar) > 1e-9 else { return nil }
            let unit = simd_normalize(planar)
            let radialUnit = basis * SIMD3(unit.x, unit.y, 0)
            return .diameter(ViewportDiameterHandle(id: diameter.id, center: hit.liftedAxisPoint,
                                                    radialUnit: radialUnit, diameter: diameter.diameter))
        case .linear(let linear):
            guard hit.knockout.isLead else { return nil }
            return .linear(ViewportLinearHandle(id: linear.id, anchor: linear.anchor + hit.lift, axis: linear.axis,
                                                value: linear.value, valuePerUnit: linear.valuePerUnit,
                                                exclusiveMinimum: linear.exclusiveMinimum))
        }
    }

    /// The world point to select when a knockout is clicked: its wall facing the pointer, back in
    /// the part, so a diameter handle opens on that side.
    func selectionPoint(for hit: KnockoutHit, transform: ViewportTransform) -> SIMD3<Double> {
        let across = Self.radialDirection(across: hit.knockout.axis, camera: transform.camera)
            ?? Self.basis(perpendicularTo: hit.knockout.axis).0
        return hit.restingAxisPoint + across * hit.side * hit.knockout.radius
    }

    // MARK: - Frame

    /// Builds this frame's knockouts. `value` is the live drag value; while pressed the committed
    /// value holds the shape until the proven set arrives.
    func frame(transform: ViewportTransform, sceneRadius: Double, value: Double?,
               increaseContrast: Bool) -> KnockoutFrame {
        var frame = KnockoutFrame()
        let shown = value ?? committedValue
        for slot in motion.departing {
            guard let set = retained[slot.generation], set.knockouts.indices.contains(slot.index) else { continue }
            append(set.knockouts[slot.index], of: set, slot: slot, value: nil, emphasis: 0.3,
                   generation: slot.generation, transform: transform, sceneRadius: sceneRadius,
                   increaseContrast: increaseContrast, to: &frame)
        }
        if let impact {
            appendImpact(progress: (CACurrentMediaTime() - impact) / Self.impactSeconds, value: shown,
                         transform: transform, sceneRadius: sceneRadius, to: &frame)
        }
        for slot in motion.slots {
            guard let set = retained[slot.generation], set.knockouts.indices.contains(slot.index) else { continue }
            let knockout = set.knockouts[slot.index]
            let emphasis: Double = if slot.index == active || slot.index == hovered {
                1
            } else {
                knockout.role == .affected ? 0.45 : 0.1
            }
            append(knockout, of: set, slot: slot, value: knockout.role == .affected ? shown : nil,
                   emphasis: emphasis, generation: slot.generation, transform: transform,
                   sceneRadius: sceneRadius, increaseContrast: increaseContrast, to: &frame)
        }
        return frame
    }

    private func append(_ knockout: ViewportKnockout, of set: ViewportKnockoutSet, slot: KnockoutMotion.Slot,
                        value: Double?, emphasis: Double, generation: Int, transform: ViewportTransform,
                        sceneRadius: Double, increaseContrast: Bool, to frame: inout KnockoutFrame) {
        let fraction = max(slot.spring.position, 0)
        let liftDistance = knockout.liftDistance(sceneRadius: sceneRadius) * fraction
        let origin = transform.renderOrigin
        let model = set.model(for: knockout, lift: liftDistance, value: value, renderOrigin: origin)
        let passive = knockout.role == .passive
        let opacity = Float(slot.opacity)
        frame.draws.append(.init(generation: generation, meshID: knockout.meshID, model: Self.float(model),
                                 tint: SIMD4(Self.mint, passive ? 0.08 : (increaseContrast ? 0.3 : 0.2)),
                                 emphasis: Float(emphasis), opacity: opacity))

        let (scale, offset) = set.proposal(for: knockout, value: value)
        let lift = knockout.axis * liftDistance + offset
        let axis = knockout.axis
        let radius = knockout.radius * scale
        let bottom = knockout.axisPoint(atLocalZ: knockout.localBounds.min.z) + lift
        let top = knockout.axisPoint(atLocalZ: knockout.localBounds.max.z) + lift
        let strength = Float(passive ? 0.45 : 0.75 + 0.25 * emphasis) * opacity
        let rimColor = (emphasis >= 1 ? Self.mintLight : Self.mint) * strength

        func line(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ color: SIMD3<Float>) {
            for point in [a, b] {
                let p = SIMD3<Float>(point - origin)
                frame.lines.append(ViewportVertex(x: p.x, y: p.y, z: p.z, a: color.x, b: color.y, c: color.z))
            }
        }
        let (u, v) = Self.basis(perpendicularTo: axis)
        func ring(_ center: SIMD3<Double>, radius: Double, color: SIMD3<Float>, segments: Int = 48) {
            var previous = center + u * radius
            for step in 1...segments {
                let angle = 2 * Double.pi * Double(step) / Double(segments)
                let next = center + (u * cos(angle) + v * sin(angle)) * radius
                line(previous, next, color)
                previous = next
            }
        }
        if knockout.followsDiameter {
            ring(top, radius: radius, color: rimColor)
            ring(bottom, radius: radius, color: rimColor * 0.6)
        }

        // A dashed plumb line ties the knockout to the hole it came from.
        let resting = knockout.restingPoint ?? knockout.axisPoint(atLocalZ: knockout.localBounds.max.z)
        let span = bottom - resting
        let spanLength = simd_length(span)
        if fraction > 0.08, spanLength > radius * 0.2 {
            let dash = max(sceneRadius * 0.012, 0.2)
            let count = min(Int(spanLength / dash), 80)
            let plumb = Self.mint * 0.5 * opacity
            for index in stride(from: 0, to: count, by: 2) {
                let a = resting + span * (Double(index) / Double(count))
                let b = resting + span * (Double(min(index + 1, count)) / Double(count))
                line(a, b, plumb)
            }
        }

        // The contact shadow darkens as the knockout leaves and widens as it rises.
        // Split into named terms: older compilers time out type-checking the product in one line.
        let leaving: Double = min(fraction * 4, 1)
        let widening: Double = 1 - 0.45 * min(fraction, 1)
        let peak: Double = passive ? 0.25 : 0.42
        let darkness = Float(leaving * widening * peak) * opacity
        if darkness > 0.01, knockout.restingPoint != nil {
            let outer = radius * (1.5 + 0.6 * min(fraction, 1))
            let inner = Float(min(radius * 0.85 / outer, 0.95))
            let center = resting + axis * (sceneRadius * 0.0015) + offset
            let segments = 40
            let centerVertex = SIMD3<Float>(center - origin)
            for step in 0..<segments {
                let a0 = 2 * Double.pi * Double(step) / Double(segments)
                let a1 = 2 * Double.pi * Double(step + 1) / Double(segments)
                let p0 = SIMD3<Float>(center + (u * cos(a0) + v * sin(a0)) * outer - origin)
                let p1 = SIMD3<Float>(center + (u * cos(a1) + v * sin(a1)) * outer - origin)
                frame.shadows.append(ViewportVertex(x: centerVertex.x, y: centerVertex.y, z: centerVertex.z,
                                                    a: 0, b: darkness, c: inner))
                frame.shadows.append(ViewportVertex(x: p0.x, y: p0.y, z: p0.z, a: 1, b: darkness, c: inner))
                frame.shadows.append(ViewportVertex(x: p1.x, y: p1.y, z: p1.z, a: 1, b: darkness, c: inner))
            }
        }
    }

    /// The cut rings: one soft ring per punched hole, from its rim outward, fading as it widens.
    /// Drawn with the contact-shadow shader as two bands, so the ring is darkest at its middle
    /// radius and fades to nothing on both sides.
    private func appendImpact(progress: Double, value: Double?, transform: ViewportTransform, sceneRadius: Double,
                              to frame: inout KnockoutFrame) {
        guard let set, progress >= 0, progress < 1 else { return }
        let darkness = Float(0.4 * (1 - progress) * (1 - progress))
        let origin = transform.renderOrigin
        let segments = 56
        for index in punched where set.knockouts.indices.contains(index) {
            let knockout = set.knockouts[index]
            guard let resting = knockout.restingPoint else { continue }
            let (scale, offset) = set.proposal(for: knockout, value: value)
            let rim = knockout.radius * scale
            let middle = rim * (1 + 0.9 * (1 - pow(1 - progress, 3)))
            let width = rim * (0.12 + 0.25 * progress)
            let (u, v) = Self.basis(perpendicularTo: knockout.axis)
            let center = resting + offset + knockout.axis * (sceneRadius * 0.002)
            func vertex(_ angle: Double, _ radius: Double, edge: Bool) -> ViewportVertex {
                let p = SIMD3<Float>(center + (u * cos(angle) + v * sin(angle)) * radius - origin)
                return ViewportVertex(x: p.x, y: p.y, z: p.z, a: edge ? 1 : 0, b: darkness, c: 0)
            }
            for step in 0..<segments {
                let a0 = 2 * Double.pi * Double(step) / Double(segments)
                let a1 = 2 * Double.pi * Double(step + 1) / Double(segments)
                for edgeRadius in [max(rim, middle - width), middle + width] {
                    frame.shadows += [vertex(a0, middle, edge: false), vertex(a0, edgeRadius, edge: true),
                                      vertex(a1, edgeRadius, edge: true),
                                      vertex(a0, middle, edge: false), vertex(a1, edgeRadius, edge: true),
                                      vertex(a1, middle, edge: false)]
                }
            }
        }
    }

    private static func basis(perpendicularTo axis: SIMD3<Double>) -> (SIMD3<Double>, SIMD3<Double>) {
        let seed = abs(axis.z) < 0.9 ? SIMD3<Double>(0, 0, 1) : SIMD3<Double>(1, 0, 0)
        let u = simd_normalize(simd_cross(axis, seed))
        return (u, simd_cross(axis, u))
    }

    private static func float(_ matrix: simd_double4x4) -> simd_float4x4 {
        func column(_ c: SIMD4<Double>) -> SIMD4<Float> { SIMD4<Float>(Float(c.x), Float(c.y), Float(c.z), Float(c.w)) }
        return simd_float4x4(columns: (column(matrix.columns.0), column(matrix.columns.1),
                                       column(matrix.columns.2), column(matrix.columns.3)))
    }

    /// Meshes of a generation, for the renderer's upload.
    func meshes(of generation: Int) -> [UInt32: ViewportMesh] { retained[generation]?.meshes ?? [:] }
}

extension ViewportTransform {
    /// World units per view point at a world position: constant in orthographic views, growing
    /// with distance in perspective ones.
    func worldPerPoint(at point: SIMD3<Double>) -> Double {
        guard !isOrthographic else { return worldPerPoint }
        let distance = simd_dot(point - camera.eye, simd_normalize(camera.forward))
        let height = 2 * max(distance, 1e-9) * tan(Self.fieldOfViewYRadians / 2)
        return height / max(viewSize.height, 1)
    }
}
