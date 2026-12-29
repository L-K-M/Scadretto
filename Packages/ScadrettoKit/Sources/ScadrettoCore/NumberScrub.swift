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

    // Keep the public approximation for callers, but never write it back to source.
    public let value: Double
    private let exactValue: Decimal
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
        guard decimals <= Self.maximumDecimals,
              let exact = Decimal(string: literal, locale: Self.locale) else { return nil }
        // Decimal can round very long inputs during parsing. Decline those
        // literals instead of changing their low digits on the first drag.
        let digits = magnitude.filter { $0 != "." }.drop(while: { $0 == "0" })
        let parsed = Self.written(abs(exact), places: decimals)
            .filter { $0 != "." }.drop(while: { $0 == "0" })
        guard digits == parsed else { return nil }
        self.exactValue = exact
        self.value = value
        self.decimals = decimals
        self.allowsNegative = allowsNegative
    }

    private static let locale = Locale(identifier: "en_US_POSIX")

    /// Only create an edit if the value changed. A precision switch by itself
    /// should leave the original spelling and undo history alone.
    public func replacement(for current: String, afterDragOf points: Double,
                            precision: Precision = .normal) -> String? {
        let next = text(afterDragOf: points, precision: precision)
        return Decimal(string: current, locale: Self.locale) == Decimal(string: next, locale: Self.locale)
            ? nil : next
    }

    /// The literal to write after a drag of `points` horizontal points from where it started.
    public func text(afterDragOf points: Double, precision: Precision = .normal) -> String {
        let places = precision == .fine ? min(decimals + 1, Self.maximumDecimals) : decimals
        guard let steps = Int(exactly: (points / Self.pointsPerStep).rounded(.towardZero)) else {
            return Self.written(exactValue, places: places)
        }
        let exponent = (precision == .coarse ? 1 : 0) - places
        var delta = Decimal(sign: steps < 0 ? .minus : .plus, exponent: exponent,
                            significand: Decimal(steps.magnitude))
        var start = exactValue
        var proposed = Decimal()
        guard NSDecimalAdd(&proposed, &start, &delta, .plain) == .noError else {
            return Self.written(exactValue, places: places)
        }
        return Self.written(allowsNegative ? proposed : max(proposed, 0), places: places)
    }

    private static func written(_ number: Decimal, places: Int) -> String {
        var value = number
        let text = NSDecimalString(&value, locale)
        guard places > 0 else { return text }
        let fraction = text.split(separator: ".").dropFirst().first
        return text + (fraction == nil ? "." : "")
            + String(repeating: "0", count: max(0, places - (fraction?.count ?? 0)))
    }
}
