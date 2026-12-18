import CryptoKit
import Foundation

public enum SourceError: Error, Equatable, LocalizedError, Sendable {
    case invalidUTF8(byte: Int)
    case invalidRange
    case overlappingEdits
    case staleRevision
    case changedBytes
    case revisionLimit

    public var errorDescription: String? {
        switch self {
        case .invalidUTF8(let byte): "The file is not valid UTF-8 at byte \(byte)."
        case .invalidRange: "The edit does not align with a source character boundary."
        case .overlappingEdits: "The source edits overlap."
        case .staleRevision: "The source changed before the edit could be applied."
        case .changedBytes: "The source no longer contains the text expected by the edit."
        case .revisionLimit: "The source revision limit has been reached."
        }
    }
}

/// The kind of line separator a source file uses, as a status display names it.
public enum LineEndingStyle: String, Equatable, Sendable {
    case lf = "LF"
    case crlf = "CRLF"
    case cr = "CR"
    /// The Unicode line or paragraph separator.
    case unicode = "Unicode"
    case mixed = "Mixed"
}

public struct SourceEdit: Equatable, Sendable {
    public let range: Range<Int>
    public let expected: Data
    public let replacement: Data

    public init(range: Range<Int>, expected: Data, replacement: Data) {
        self.range = range
        self.expected = expected
        self.replacement = replacement
    }
}

public struct SourceBuffer: Equatable, Sendable {
    /// A byte run whose display width differs from its byte length: a
    /// non-ASCII UTF-8 scalar, a CRLF pair, or a Unicode line separator. A
    /// lone LF or CR is one byte and one display unit, so it needs no entry.
    /// Keeping only the exceptions makes initialization and edits proportional
    /// to the number of such runs rather than the file length.
    private struct Scalar: Sendable {
        let start: Int
        let end: Int
        let utf16Start: Int
        let utf16End: Int
        /// UTF-16 units minus bytes; negative for a multi-byte scalar.
        var extra: Int { (utf16End - utf16Start) - (end - start) }
    }

    private enum Newline: Sendable {
        case lf
        case crlf
        case cr
        case unicodeLine
        case unicodeParagraph

        var bytes: [UInt8] {
            switch self {
            case .lf: [0x0A]
            case .crlf: [0x0D, 0x0A]
            case .cr: [0x0D]
            case .unicodeLine: [0xE2, 0x80, 0xA8]
            case .unicodeParagraph: [0xE2, 0x80, 0xA9]
            }
        }
    }

    private struct LineEnd: Sendable {
        let offset: Int
        let convention: Newline
    }

    private static let bom: [UInt8] = [0xEF, 0xBB, 0xBF]

    public let bytes: Data
    public let displayText: String
    public let bomLength: Int
    private let scalars: [Scalar]
    /// `extraPrefix[i]` is the sum of `extra` over `scalars[..<i]`.
    private let extraPrefix: [Int]
    private let lineEnds: [LineEnd]
    private let totalExtra: Int

    public init(bytes: Data = Data()) throws {
        let raw = Array(bytes)
        let bomLength = raw.starts(with: Self.bom) ? Self.bom.count : 0
        var scalars: [Scalar] = []
        var lineEnds: [LineEnd] = []
        var displayBytes = [UInt8]()
        displayBytes.reserveCapacity(raw.count - bomLength)

        var byte = bomLength
        var utf16 = 0
        var runStart = bomLength

        func flushDisplay(upto index: Int) {
            if index > runStart { displayBytes.append(contentsOf: raw[runStart..<index]) }
        }

        while byte < raw.count {
            let first = raw[byte]
            if first < 0x80 {
                if first == 0x0A {
                    flushDisplay(upto: byte)
                    displayBytes.append(0x0A)
                    lineEnds.append(LineEnd(offset: utf16, convention: .lf))
                    utf16 += 1
                    byte += 1
                    runStart = byte
                } else if first == 0x0D {
                    let paired = byte + 1 < raw.count && raw[byte + 1] == 0x0A
                    flushDisplay(upto: byte)
                    displayBytes.append(0x0A)
                    lineEnds.append(LineEnd(offset: utf16, convention: paired ? .crlf : .cr))
                    if paired {
                        // CRLF is two bytes but one display unit, so it joins
                        // the sparse table like a multi-byte scalar.
                        scalars.append(Scalar(start: byte, end: byte + 2,
                                              utf16Start: utf16, utf16End: utf16 + 1))
                    }
                    utf16 += 1
                    byte += paired ? 2 : 1
                    runStart = byte
                } else {
                    utf16 += 1
                    byte += 1
                }
                continue
            }

            let length: Int
            switch first {
            case 0xC2...0xDF: length = 2
            case 0xE0...0xEF: length = 3
            case 0xF0...0xF4: length = 4
            default: throw SourceError.invalidUTF8(byte: byte)
            }
            guard length <= raw.count - byte else { throw SourceError.invalidUTF8(byte: byte) }
            let second = raw[byte + 1]
            let secondRange: ClosedRange<UInt8>
            switch first {
            case 0xE0: secondRange = 0xA0...0xBF
            case 0xED: secondRange = 0x80...0x9F
            case 0xF0: secondRange = 0x90...0xBF
            case 0xF4: secondRange = 0x80...0x8F
            default: secondRange = 0x80...0xBF
            }
            guard secondRange.contains(second) else { throw SourceError.invalidUTF8(byte: byte) }
            for continuation in (byte + 2)..<(byte + length) {
                guard (0x80...0xBF).contains(raw[continuation]) else {
                    throw SourceError.invalidUTF8(byte: byte)
                }
            }
            if first == 0xE2, raw[byte + 1] == 0x80 {
                let third = raw[byte + 2]
                if third == 0xA8 || third == 0xA9 {
                    flushDisplay(upto: byte)
                    displayBytes.append(0x0A)
                    lineEnds.append(LineEnd(offset: utf16,
                                            convention: third == 0xA8 ? .unicodeLine : .unicodeParagraph))
                    scalars.append(Scalar(start: byte, end: byte + 3,
                                          utf16Start: utf16, utf16End: utf16 + 1))
                    utf16 += 1
                    byte += 3
                    runStart = byte
                    continue
                }
            }
            let end = byte + length
            let units = length == 4 ? 2 : 1
            scalars.append(Scalar(start: byte, end: end, utf16Start: utf16, utf16End: utf16 + units))
            utf16 += units
            byte = end
        }
        flushDisplay(upto: raw.count)

        var extraPrefix = [0]
        extraPrefix.reserveCapacity(scalars.count + 1)
        for scalar in scalars {
            extraPrefix.append(extraPrefix[extraPrefix.count - 1] + scalar.extra)
        }

        self.bytes = Data(raw)
        self.bomLength = bomLength
        self.displayText = String(decoding: displayBytes, as: UTF8.self)
        self.scalars = scalars
        self.extraPrefix = extraPrefix
        self.lineEnds = lineEnds
        self.totalExtra = extraPrefix.last ?? 0
    }

    public static func == (lhs: SourceBuffer, rhs: SourceBuffer) -> Bool {
        lhs.bytes == rhs.bytes
    }

    public var utf16Length: Int { bytes.count - bomLength + totalExtra }

    public func lineNumber(atUTF16Offset offset: Int) -> Int {
        lowerBound(in: lineEnds, for: offset, by: \.offset) + 1
    }

    /// The number of display lines. A trailing newline still leaves a final
    /// empty line, matching the cursor positions a text view offers.
    public var lineCount: Int { lineNumber(atUTF16Offset: utf16Length) }

    /// The UTF-16 range of a 1-based display line, excluding its line
    /// separator. Returns nil when `line` is outside the buffer.
    public func lineRange(atLine line: Int) -> NSRange? {
        guard line >= 1, line <= lineCount else { return nil }
        let start = line == 1 ? 0 : lineEnds[line - 2].offset + 1
        let end = line - 1 < lineEnds.count ? lineEnds[line - 1].offset : utf16Length
        guard start <= end, end <= utf16Length else { return nil }
        return NSRange(location: start, length: end - start)
    }

    /// The line separators the file's bytes use, which saving keeps; nil for a single line.
    public var lineEndingStyle: LineEndingStyle? {
        func style(_ newline: Newline) -> LineEndingStyle {
            switch newline {
            case .lf: .lf
            case .crlf: .crlf
            case .cr: .cr
            case .unicodeLine, .unicodeParagraph: .unicode
            }
        }
        guard let first = lineEnds.first.map({ style($0.convention) }) else { return nil }
        return lineEnds.allSatisfy { style($0.convention) == first } ? first : .mixed
    }

    public var sha256: String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    public func byteRange(for range: NSRange) throws -> Range<Int> {
        guard range.location >= 0, range.location <= utf16Length,
              range.length >= 0, range.length <= utf16Length - range.location,
              let start = boundary(atUTF16: range.location),
              let end = boundary(atUTF16: range.location + range.length) else {
            throw SourceError.invalidRange
        }
        return start.byte..<end.byte
    }

    public func textRange(for range: Range<Int>) throws -> NSRange {
        guard let start = boundary(atByte: range.lowerBound),
              let end = boundary(atByte: range.upperBound) else {
            throw SourceError.invalidRange
        }
        return NSRange(location: start.utf16, length: end.utf16 - start.utf16)
    }

    public func textEdit(range: NSRange, replacement: String) throws -> SourceEdit {
        let span = try byteRange(for: range)
        let line = lowerBound(in: lineEnds, for: range.location, by: \.offset)
        let convention = line < lineEnds.count ? lineEnds[line].convention : lineEnds.last?.convention ?? .lf
        return SourceEdit(
            range: span,
            expected: bytes.subdata(in: span),
            replacement: Self.normalizedInsertion(replacement, convention: convention)
        )
    }

    /// The display range of every changed edit, or nil when any changed edit
    /// has no display coordinate. An inverse edit may insert between an
    /// original CR and LF, which `isEditBoundary` allows but which has no
    /// display position; the caller must then fall back to a whole-string
    /// synchronization rather than patch only the mappable edits.
    public func displayRanges(for edits: [SourceEdit]) -> [NSRange]? {
        var ranges: [NSRange] = []
        for edit in edits where edit.expected != edit.replacement {
            guard let range = try? textRange(for: edit.range) else { return nil }
            ranges.append(range)
        }
        return ranges
    }

    // Sort and verify every original slice before mutating a copy of the bytes.
    // Merge adjacent edits so their inverse cannot contain coincident insertions.
    public func applying(_ edits: [SourceEdit]) throws -> (buffer: SourceBuffer, inverse: [SourceEdit]) {
        var checked: [SourceEdit] = []
        var lastRange: Range<Int>?
        for edit in edits.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            guard isEditBoundary(edit.range.lowerBound), isEditBoundary(edit.range.upperBound) else {
                throw SourceError.invalidRange
            }
            guard bytes.subdata(in: edit.range) == edit.expected else { throw SourceError.changedBytes }
            if let lastRange {
                guard lastRange.lowerBound != edit.range.lowerBound,
                      lastRange.upperBound <= edit.range.lowerBound else {
                    throw SourceError.overlappingEdits
                }
            }
            lastRange = edit.range
            if edit.expected == edit.replacement { continue }

            if let previous = checked.last, previous.range.upperBound == edit.range.lowerBound {
                checked[checked.count - 1] = SourceEdit(
                    range: previous.range.lowerBound..<edit.range.upperBound,
                    expected: previous.expected + edit.expected,
                    replacement: previous.replacement + edit.replacement
                )
            } else {
                checked.append(edit)
            }
        }

        if checked.isEmpty { return (self, []) }
        var changed = bytes
        for edit in checked.reversed() {
            changed.replaceSubrange(edit.range, with: edit.replacement)
        }
        guard changed != bytes else { return (self, []) }

        let result = try SourceBuffer(bytes: changed)
        var shift = 0
        var inverse: [SourceEdit] = []
        for edit in checked {
            let start = edit.range.lowerBound + shift
            let end = start + edit.replacement.count
            let range = start..<end
            guard result.isEditBoundary(start), result.isEditBoundary(end) else {
                throw SourceError.invalidRange
            }
            inverse.append(SourceEdit(range: range, expected: edit.replacement, replacement: edit.expected))
            shift += edit.replacement.count - edit.expected.count
        }
        return (result, inverse)
    }

    private func isEditBoundary(_ offset: Int) -> Bool {
        if offset == 0 || boundary(atByte: offset) != nil { return true }
        // An edit can join two original separators into a CRLF pair. Its
        // inverse can then insert bytes between CR and LF, outside display coordinates.
        return offset > 0 && offset < bytes.count &&
            bytes[offset - 1] == 0x0D && bytes[offset] == 0x0A
    }

    /// The scalar boundary at a byte offset. ASCII offsets are computed
    /// directly; an offset inside a multi-byte scalar is not a boundary.
    private func boundary(atByte offset: Int) -> (byte: Int, utf16: Int)? {
        guard offset >= bomLength, offset <= bytes.count, !isInsideScalar(offset) else { return nil }
        let index = scalarsEnding(atOrBefore: offset)
        return (offset, offset - bomLength + extraPrefix[index])
    }

    /// The scalar boundary at a UTF-16 offset. An offset inside the surrogate
    /// pair of a four-byte scalar is not a boundary.
    private func boundary(atUTF16 offset: Int) -> (byte: Int, utf16: Int)? {
        guard offset >= 0, offset <= utf16Length, !isInsideScalarUTF16(offset) else { return nil }
        let index = scalarsEndingAtOrBeforeUTF16(offset)
        return (offset - extraPrefix[index] + bomLength, offset)
    }

    private func scalarsEnding(atOrBefore offset: Int) -> Int {
        var low = 0
        var high = scalars.count
        while low < high {
            let middle = low + (high - low) / 2
            if scalars[middle].end <= offset { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private func scalarsEndingAtOrBeforeUTF16(_ offset: Int) -> Int {
        var low = 0
        var high = scalars.count
        while low < high {
            let middle = low + (high - low) / 2
            if scalars[middle].utf16End <= offset { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private func isInsideScalar(_ offset: Int) -> Bool {
        let index = scalarsEnding(atOrBefore: offset)
        return index < scalars.count && scalars[index].start < offset && offset < scalars[index].end
    }

    private func isInsideScalarUTF16(_ offset: Int) -> Bool {
        let index = scalarsEndingAtOrBeforeUTF16(offset)
        return index < scalars.count && scalars[index].utf16Start < offset && offset < scalars[index].utf16End
    }

    private func lowerBound<Element>(in values: [Element], for offset: Int, by key: KeyPath<Element, Int>) -> Int {
        var low = 0
        var high = values.count
        while low < high {
            let middle = low + (high - low) / 2
            if values[middle][keyPath: key] < offset {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    private static func separator(_ raw: [UInt8], at index: Int, length: Int) -> (width: Int, convention: Newline)? {
        switch raw[index] {
        case 0x0D:
            if index + 1 < raw.count, raw[index + 1] == 0x0A { return (2, .crlf) }
            return (1, .cr)
        case 0x0A: return (1, .lf)
        case 0xE2 where length == 3 && raw[index + 1] == 0x80 && (0xA8...0xA9).contains(raw[index + 2]):
            return (3, raw[index + 2] == 0xA8 ? .unicodeLine : .unicodeParagraph)
        default: return nil
        }
    }

    private static func normalizedInsertion(_ string: String, convention: Newline) -> Data {
        let raw = Array(string.utf8)
        var result = Data()
        result.reserveCapacity(raw.count)
        var index = 0
        while index < raw.count {
            let length = min(3, raw.count - index)
            if let separator = separator(raw, at: index, length: length) {
                result.append(contentsOf: convention.bytes)
                index += separator.width
            } else {
                result.append(raw[index])
                index += 1
            }
        }
        return result
    }
}
