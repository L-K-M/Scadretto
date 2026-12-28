import Foundation

/// The value of a numeric literal being scrubbed by a horizontal drag in the source editor.
///
/// Each step is one unit in the literal's last written decimal place, so `4` moves by 1, `2.5`
/// by 0.1 and `0.25` by 0.01. A drag moves one step every `pointsPerStep` points; Shift makes
/// the steps ten times larger and Option ten times finer, adding a decimal place. The written
/// form keeps the literal's decimal places and always uses a period, whatever the locale.
public struct NumberScrub: Equatable, Sendable {
    /// Horizontal points of drag per step.
    public static let pointsPerStep = 4.0
    /// Literals with more decimal places than this are not scrubbed.
    private static let maximumDecimals = 12

    public enum Precision: Sendable {
        case normal, coarse, fine
    }

    public let value: Double
    public let decimals: Int
    /// Whether the value may pass below zero. A literal written after a minus sign stays at or
    /// above zero, so `x - 1` never becomes `x - -1`.
    public let allowsNegative: Bool

    /// Nil for a literal it cannot step exactly, such as one in exponent notation.
    public init?(literal: String, allowsNegative: Bool) {
        // Changing precision mid-drag starts from the last written value,
        // which can include a minus sign after crossing zero.
        let magnitude = allowsNegative && literal.hasPrefix("-") ? literal.dropFirst() : literal[...]
        guard !magnitude.isEmpty, magnitude.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
              literal.filter({ $0 == "." }).count <= 1, let value = Double(literal), value.isFinite else {
            return nil
        }
        let decimals = literal.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0
        guard decimals <= Self.maximumDecimals else { return nil }
        self.value = value
        self.decimals = decimals
        self.allowsNegative = allowsNegative
    }

    /// The literal to write after a drag of `points` horizontal points from where it started.
    public func text(afterDragOf points: Double, precision: Precision = .normal) -> String {
        let places: Int
        let unit: Double
        switch precision {
        case .normal:
            places = decimals
            unit = pow(10, -Double(decimals))
        case .coarse:
            places = decimals
            unit = 10 * pow(10, -Double(decimals))
        case .fine:
            places = min(decimals + 1, Self.maximumDecimals)
            unit = pow(10, -Double(places))
        }
        let steps = (points / Self.pointsPerStep).rounded(.towardZero)
        var proposed = value + steps * unit
        if !allowsNegative { proposed = max(proposed, 0) }
        let written = String(format: "%.\(places)f", proposed)
        // A value that rounds to zero is written without a sign.
        return Double(written) == 0 ? String(format: "%.\(places)f", 0.0) : written
    }
}
