import Foundation
import simd

/// Derived measures of one accepted final mesh.
///
/// `signedVolume` follows the divergence theorem: the sum of
/// `dot(a, cross(b, c)) / 6` over the triangles. It is positive for a closed
/// mesh with outward winding and is not meaningful for an open surface, so the
/// UI labels it as a signed volume rather than a part volume.
public struct ModelStatistics: Equatable, Sendable {
    public let vertexCount: Int
    public let triangleCount: Int
    public let surfaceArea: Double
    public let signedVolume: Double
    public let bounds: SceneSnapshot.BoundingBox
    public let dimensions: SIMD3<Double>

    public init(mesh: SceneSnapshot.Mesh) {
        vertexCount = mesh.positions.count
        triangleCount = mesh.indices.count / 3
        bounds = mesh.bounds
        dimensions = mesh.bounds.max - mesh.bounds.min

        var area = 0.0
        var volume = 0.0
        var index = 0
        while index + 2 < mesh.indices.count {
            let i0 = Int(mesh.indices[index])
            let i1 = Int(mesh.indices[index + 1])
            let i2 = Int(mesh.indices[index + 2])
            index += 3
            guard i0 < mesh.positions.count, i1 < mesh.positions.count, i2 < mesh.positions.count else {
                continue
            }
            let a = mesh.positions[i0]
            let b = mesh.positions[i1]
            let c = mesh.positions[i2]
            area += simd_length(simd_cross(b - a, c - a)) * 0.5
            volume += simd_dot(a, simd_cross(b, c)) / 6
        }
        surfaceArea = area
        signedVolume = volume
    }
}

extension SceneSnapshot.Mesh {
    public var statistics: ModelStatistics { ModelStatistics(mesh: self) }
}
