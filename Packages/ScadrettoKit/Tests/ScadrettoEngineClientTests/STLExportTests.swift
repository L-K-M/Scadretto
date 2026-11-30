import Foundation
import ScadrettoEngineClient
import Testing
import simd

@Suite
struct STLExportTests {
    @Test
    func binarySTLContainsTheWorldSpaceTriangle() throws {
        let mesh = SceneSnapshot.Mesh(
            positions: [SIMD3(10, 0, 0), SIMD3(11, 0, 0), SIMD3(10, 1, 0)],
            indices: [0, 1, 2],
            triangleOwners: nil,
            bounds: .init(min: [10, 0, 0], max: [11, 1, 0])
        )
        let data = try STLExporter.data(mesh: mesh)
        #expect(data.count == 84 + 50)
        #expect(data[0..<80] == Data(repeating: 0, count: 80))
        let count = data.subdata(in: 80..<84).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        #expect(count == 1)
        let values = data.subdata(in: 84..<132).withUnsafeBytes { bytes -> [Float] in
            var result: [Float] = []
            for offset in stride(from: 0, to: 48, by: 4) {
                result.append(Float(bitPattern: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
            }
            return result
        }
        #expect(values == [0, 0, 1, 10, 0, 0, 11, 0, 0, 10, 1, 0])
        #expect(Data(data.suffix(2)) == Data([0, 0]))
    }

    @Test
    func invalidGeometryIsRejectedInsteadOfPartiallyExported() {
        let mesh = SceneSnapshot.Mesh(
            positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0)],
            indices: [0, 1, 2],
            triangleOwners: nil,
            bounds: .init(min: [0, 0, 0], max: [1, 0, 0])
        )
        #expect(throws: STLExportError.invalidMesh) { try STLExporter.data(mesh: mesh) }
    }

    @Test
    func emptyMeshHasNoArtifact() {
        let mesh = SceneSnapshot.Mesh(
            positions: [], indices: [], triangleOwners: nil,
            bounds: .init(min: [0, 0, 0], max: [0, 0, 0])
        )
        #expect(throws: STLExportError.emptyMesh) { try STLExporter.data(mesh: mesh) }
    }
}
