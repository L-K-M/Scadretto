import Foundation
import Testing
@testable import ScadrettoViewport
import simd

@Test func binarySTLHasDeterministicHeaderFacetsAndNormals() throws {
    let mesh = ViewportMesh(positions: [
        SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1),
    ], indices: [0, 2, 1, 0, 1, 3, 1, 2, 3, 2, 0, 3])
    let data = try BinarySTL.data(for: mesh)
    #expect(data.count == 84 + 4 * 50)
    #expect(data.prefix(20) == Data("Scadretto binary STL".utf8))
    #expect(data[20..<80] == Data(repeating: 0, count: 60))
    #expect(triangleCount(data) == 4)
    let first = facet(data, at: 0)
    #expect(first.normal == SIMD3(0, 0, -1))
    #expect(first.a == SIMD3(0, 0, 0))
    #expect(first.b == SIMD3(0, 1, 0))
    #expect(first.c == SIMD3(1, 0, 0))
    let attributeBytes = data[(data.count - 2)..<data.count]
    #expect(attributeBytes == Data([0, 0]))
    #expect(try BinarySTL.data(for: mesh) == data)
}

@Test func binarySTLUsesWorldCoordinatesAndStoredWinding() throws {
    let mesh = ViewportMesh(positions: [
        SIMD3(1_000_000, -20, 3), SIMD3(1_000_001, -20, 3), SIMD3(1_000_000, -19, 3),
    ], indices: [0, 1, 2])
    let facet = facet(try BinarySTL.data(for: mesh), at: 0)
    #expect(facet.normal == SIMD3(0, 0, 1))
    #expect(facet.a.x == 1_000_000)
    #expect(facet.b.x == 1_000_001)
    #expect(facet.b.y == -20)
    #expect(facet.c.z == 3)
}

@Test func binarySTLRejectsMeshesThatCannotBeExportedFaithfully() throws {
    #expect(throws: BinarySTL.EncodingError.empty) {
        try BinarySTL.data(for: ViewportMesh(positions: [], indices: []))
    }
    #expect(throws: BinarySTL.EncodingError.incompleteTriangle) {
        try BinarySTL.data(for: ViewportMesh(positions: [.zero, SIMD3(1, 0, 0)], indices: [0, 1]))
    }
    #expect(throws: BinarySTL.EncodingError.invalidVertexIndex) {
        try BinarySTL.data(for: ViewportMesh(positions: [.zero], indices: [0, 0, 2]))
    }
    #expect(throws: BinarySTL.EncodingError.nonFinitePosition) {
        try BinarySTL.data(for: ViewportMesh(positions: [.zero, SIMD3(1, 0, 0), SIMD3(0, .infinity, 0)],
                                            indices: [0, 1, 2]))
    }
    #expect(throws: BinarySTL.EncodingError.nonFinitePosition) {
        try BinarySTL.data(for: ViewportMesh(positions: [.zero, SIMD3(1, 0, 0), SIMD3(0, 1e300, 0)],
                                            indices: [0, 1, 2]))
    }
    #expect(throws: BinarySTL.EncodingError.degenerateTriangle) {
        try BinarySTL.data(for: ViewportMesh(positions: [.zero, SIMD3(1, 0, 0), SIMD3(2, 0, 0)],
                                            indices: [0, 1, 2]))
    }
    #expect(throws: BinarySTL.EncodingError.degenerateTriangle) {
        try BinarySTL.data(for: ViewportMesh(positions: [
            SIMD3(100_000_000, 0, 0), SIMD3(100_000_001, 0, 0), SIMD3(100_000_000, 1, 0),
        ], indices: [0, 1, 2]))
    }
}

private func triangleCount(_ data: Data) -> UInt32 {
    UInt32(littleEndian: data[80..<84].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
}

private func facet(_ data: Data, at index: Int) -> (normal: SIMD3<Float>, a: SIMD3<Float>,
                                                    b: SIMD3<Float>, c: SIMD3<Float>) {
    let start = 84 + index * 50
    func vector(_ offset: Int) -> SIMD3<Float> {
        let bytes = data[(start + offset)..<(start + offset + 12)]
        return bytes.withUnsafeBytes { pointer in
            SIMD3(pointer.loadUnaligned(fromByteOffset: 0, as: Float.self),
                  pointer.loadUnaligned(fromByteOffset: 4, as: Float.self),
                  pointer.loadUnaligned(fromByteOffset: 8, as: Float.self))
        }
    }
    return (vector(0), vector(12), vector(24), vector(36))
}
