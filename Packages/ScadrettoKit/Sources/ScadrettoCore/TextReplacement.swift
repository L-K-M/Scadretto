import Foundation

/// Caret placement and display lengths for a checked text replacement.
public enum TextReplacement {
    /// The caret after replacing `ranges` with `replacements`, placed after
    /// the replacement that starts last in the text. Returns nil when the
    /// inputs do not describe exactly one replacement per range.
    public static func caret(afterReplacing ranges: [NSRange], with replacements: [String]) -> NSRange? {
        guard ranges.count == replacements.count, !ranges.isEmpty else { return nil }
        guard let last = zip(ranges, replacements).max(by: { $0.0.location < $1.0.location }) else { return nil }
        // All ranges refer to the original display text, even when they arrive out of order.
        var location = last.0.location + displayLength(of: last.1)
        for (range, replacement) in zip(ranges, replacements) where range.location < last.0.location {
            location += displayLength(of: replacement) - range.length
        }
        return NSRange(location: location, length: 0)
    }

    /// The UTF-16 length a replacement contributes to the display text, where
    /// every line separator counts as one line feed. `SourceBuffer` rewrites
    /// separators to the file's convention, but the editor's display text
    /// always shows one line feed per separator.
    public static func displayLength(of text: String) -> Int {
        var result = text
        for (from, to) in [("\r\n", "\n"), ("\r", "\n"), ("\u{2028}", "\n"), ("\u{2029}", "\n")] {
            result = result.replacingOccurrences(of: from, with: to)
        }
        return result.utf16.count
    }
}
