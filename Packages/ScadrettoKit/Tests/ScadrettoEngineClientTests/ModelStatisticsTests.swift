import Foundation
import Testing
import ScadrettoEngineClient
import ScadrettoTestSupport
import simd

@Test func tetrahedronStatisticsAreExact() {
    let mesh = SceneSnapshot.Mesh(
        positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)],
        indices: [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3],
        triangleOwners: nil,
        bounds: SceneSnapshot.BoundingBox(min: SIMD3(0, 0, 0), max: SIMD3(1, 1, 1))
    )
    let stats = mesh.statistics
    #expect(stats.vertexCount == 4)
    #expect(stats.triangleCount == 4)
    #expect(stats.dimensions == SIMD3(1, 1, 1))
    #expect(abs(stats.signedVolume - 1.0 / 6.0) < 1e-12)
    #expect(abs(stats.surfaceArea - (1.5 + sqrt(3.0) / 2.0)) < 1e-12)
}

@Test func invalidIndicesAreSkipped() {
    let mesh = SceneSnapshot.Mesh(
        positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)],
        indices: [0, 1, 2, 0, 1, 9],
        triangleOwners: nil,
        bounds: SceneSnapshot.BoundingBox(min: SIMD3(0, 0, 0), max: SIMD3(1, 1, 0))
    )
    let stats = mesh.statistics
    #expect(stats.triangleCount == 2)
    #expect(stats.surfaceArea == 0.5)
    #expect(abs(stats.signedVolume) < 1e-12)
}

@Test @MainActor func plateStatisticsArePositive() async throws {
    let plate = try await PlateGolden.load()
    let mesh = try #require(plate.result.scene?.mesh)
    let stats = mesh.statistics
    #expect(stats.vertexCount > 0)
    #expect(stats.triangleCount > 0)
    #expect(stats.surfaceArea > 0)
    #expect(stats.signedVolume > 0)
    #expect(stats.dimensions.x > 0)
    #expect(stats.dimensions.y > 0)
    #expect(stats.dimensions.z > 0)
}
