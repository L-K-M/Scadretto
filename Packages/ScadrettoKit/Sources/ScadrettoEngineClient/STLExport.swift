import Foundation
import simd

public enum STLExportError: Error, LocalizedError, Sendable {
    case emptyMesh
    case invalidMesh
    case meshTooLarge

    public var errorDescription: String? {
        switch self {
        case .emptyMesh: "There is no solid geometry to export."
        case .invalidMesh: "The preview contains invalid geometry and cannot be exported."
        case .meshTooLarge: "The preview is too large for binary STL export."
        }
    }
}

/// Binary STL export from the same accepted world-space mesh shown in the viewport.
public enum STLExporter {
    private static let headerBytes = 80
    private static let triangleBytes = 50

    public static func data(mesh: SceneSnapshot.Mesh) throws -> Data {
        guard mesh.indices.count / 3 > 0 else { throw STLExportError.emptyMesh }
        guard mesh.indices.count % 3 == 0, mesh.indices.count / 3 <= UInt32.max else {
            throw STLExportError.invalidMesh
        }
        let triangleCount = mesh.indices.count / 3
        guard triangleCount <= (Int.max - headerBytes - 4) / triangleBytes else {
            throw STLExportError.meshTooLarge
        }

        var output = Data()
        output.reserveCapacity(headerBytes + 4 + triangleCount * triangleBytes)
        output.append(contentsOf: repeatElement(UInt8(0), count: headerBytes))
        append(&output, UInt32(triangleCount))

        for offset in stride(from: 0, to: mesh.indices.count, by: 3) {
            let aIndex = Int(mesh.indices[offset])
            let bIndex = Int(mesh.indices[offset + 1])
            let cIndex = Int(mesh.indices[offset + 2])
            guard aIndex < mesh.positions.count, bIndex < mesh.positions.count, cIndex < mesh.positions.count else {
                throw STLExportError.invalidMesh
            }
            let a = mesh.positions[aIndex]
            let b = mesh.positions[bIndex]
            let c = mesh.positions[cIndex]
            guard Self.isFinite(a), Self.isFinite(b), Self.isFinite(c) else { throw STLExportError.invalidMesh }
            let normal = simd_cross(b - a, c - a)
            let length = simd_length(normal)
            let unit = length > 0 ? normal / length : .zero
            guard Self.isFinite(unit) else { throw STLExportError.invalidMesh }
            append(&output, unit.x)
            append(&output, unit.y)
            append(&output, unit.z)
            for point in [a, b, c] {
                for value in [point.x, point.y, point.z] {
                    guard Float(value).isFinite else { throw STLExportError.invalidMesh }
                    append(&output, value)
                }
            }
            append(&output, UInt16(0))
        }
        return output
    }

    private static func append(_ data: inout Data, _ value: Float) {
        append(&data, value.bitPattern)
    }

    private static func append(_ data: inout Data, _ value: Double) {
        append(&data, Float(value).bitPattern)
    }

    private static func append<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
    }

    private static func isFinite(_ value: SIMD3<Double>) -> Bool {
        value.x.isFinite && value.y.isFinite && value.z.isFinite
    }
}
