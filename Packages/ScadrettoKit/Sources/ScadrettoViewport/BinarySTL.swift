import Foundation
import simd

/// Deterministic binary STL encoding for an evaluated world-space mesh.
public enum BinarySTL {
    public enum EncodingError: Error, LocalizedError, Equatable, Sendable {
        case empty
        case incompleteTriangle
        case invalidVertexIndex
        case nonFinitePosition
        case degenerateTriangle
        case tooManyTriangles

        public var errorDescription: String? {
            switch self {
            case .empty: "The model has no triangles to export."
            case .incompleteTriangle: "The model contains an incomplete triangle."
            case .invalidVertexIndex: "The model contains an invalid vertex index."
            case .nonFinitePosition: "The model contains a non-finite vertex position."
            case .degenerateTriangle: "The model contains a zero-area triangle."
            case .tooManyTriangles: "The model is too large for a binary STL export."
            }
        }
    }

    /// Keeps an accidental allocation bounded. This is ten million facets, or
    /// about 500 MB of STL data, well beyond the intended interactive workflow.
    public static let maximumTriangleCount = 10_000_000

    private static let headerSize = 80
    private static let facetSize = 50

    /// Encodes little-endian facets with normals derived from their stored
    /// winding. The source mesh is never modified.
    public static func data(for mesh: ViewportMesh) throws -> Data {
        guard !mesh.indices.isEmpty else { throw EncodingError.empty }
        guard mesh.indices.count % 3 == 0 else { throw EncodingError.incompleteTriangle }
        let triangleCount = mesh.indices.count / 3
        guard triangleCount <= maximumTriangleCount else { throw EncodingError.tooManyTriangles }

        var output = Data()
        output.reserveCapacity(headerSize + 4 + triangleCount * facetSize)
        output.append(contentsOf: "Scadretto binary STL".utf8)
        output.append(contentsOf: repeatElement(UInt8(0), count: headerSize - output.count))
        append(UInt32(triangleCount), to: &output)

        var cursor = 0
        while cursor < mesh.indices.count {
            let aIndex = Int(mesh.indices[cursor])
            let bIndex = Int(mesh.indices[cursor + 1])
            let cIndex = Int(mesh.indices[cursor + 2])
            cursor += 3
            guard aIndex < mesh.positions.count, bIndex < mesh.positions.count,
                  cIndex < mesh.positions.count else {
                throw EncodingError.invalidVertexIndex
            }
            let a = mesh.positions[aIndex]
            let b = mesh.positions[bIndex]
            let c = mesh.positions[cIndex]
            guard Self.isFinite(a), Self.isFinite(b), Self.isFinite(c), Self.isRepresentable(a),
                  Self.isRepresentable(b), Self.isRepresentable(c) else {
                throw EncodingError.nonFinitePosition
            }
            let cross = simd_cross(b - a, c - a)
            let length = simd_length(cross)
            guard length.isFinite, length > 0 else { throw EncodingError.degenerateTriangle }
            append(cross / length, to: &output)
            append(a, to: &output)
            append(b, to: &output)
            append(c, to: &output)
            append(UInt16(0), to: &output)
        }
        return output
    }

    private static func isFinite(_ point: SIMD3<Double>) -> Bool {
        point.x.isFinite && point.y.isFinite && point.z.isFinite
    }

    private static func isRepresentable(_ point: SIMD3<Double>) -> Bool {
        Float(point.x).isFinite && Float(point.y).isFinite && Float(point.z).isFinite
    }

    private static func append(_ value: SIMD3<Double>, to data: inout Data) {
        append(value.x, to: &data)
        append(value.y, to: &data)
        append(value.z, to: &data)
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
    }

    private static func append(_ value: Double, to data: inout Data) {
        append(Float(value), to: &data)
    }

    private static func append(_ value: Float, to data: inout Data) {
        append(value.bitPattern, to: &data)
    }
}
