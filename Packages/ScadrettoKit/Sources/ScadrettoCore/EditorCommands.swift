import Foundation

/// One source-editor command as a single transaction: disjoint replacements in the displayed
/// text and the selection to show once they apply. Ranges are UTF-16 offsets into the text the
/// command read, the way `NSTextView` and `SourceBuffer.textEdit` measure them; the selection is
/// in the text after the change.
public struct EditorChange: Equatable, Sendable {
    public let ranges: [NSRange]
    public let replacements: [String]
    public let selection: NSRange

    public init(ranges: [NSRange], replacements: [String], selection: NSRange) {
        self.ranges = ranges
        self.replacements = replacements
        self.selection = selection
    }
}

/// Indentation and comment commands for the source editor. Each is a pure function of the
/// displayed text, whose line separators are always LF, and the selection, so it can be tested
/// without a text view and applied through the document's transaction path as one undo step.
public enum EditorCommands {
    public static let defaultIndentUnit = "    "

    /// The indentation step the file already uses: a tab when its first indented line starts
    /// with one, otherwise the smallest indentation of 2, 3, 4 or 8 spaces, otherwise four
    /// spaces. Block comment continuation lines (` * text`) do not count.
    public static func indentUnit(for text: String) -> String {
        var smallest: Int?
        for line in text.split(separator: "\n", maxSplits: 5_000, omittingEmptySubsequences: true) {
            guard let first = line.first, first == " " || first == "\t",
                  let firstText = line.first(where: { $0 != " " && $0 != "\t" }), firstText != "*" else { continue }
            if first == "\t" {
                if smallest == nil { return "\t" }
                continue
            }
            let spaces = line.prefix { $0 == " " }.count
            smallest = min(smallest ?? spaces, spaces)
        }
        guard let smallest, [2, 3, 4, 8].contains(smallest) else { return defaultIndentUnit }
        return String(repeating: " ", count: smallest)
    }

    /// Return: a new line with the current line's indentation, one step deeper after an opening
    /// bracket. Between a bracket pair the closing bracket moves to its own line at the original
    /// indentation and the caret stays on the deeper line. Spaces after the caret are dropped.
    public static func newline(in text: String, selection: NSRange, unit: String) -> EditorChange {
        let string = text as NSString
        let lineStart = string.lineRange(for: NSRange(location: selection.location, length: 0)).location
        let before = string.substring(with: NSRange(location: lineStart, length: selection.location - lineStart))
        let indent = String(before.prefix { $0 == " " || $0 == "\t" })
        var end = NSMaxRange(selection)
        while end < string.length, let unit = UnicodeScalar(string.character(at: end)), unit == " " || unit == "\t" {
            end += 1
        }
        var insertion = "\n" + indent
        if let opener = before.last(where: { $0 != " " && $0 != "\t" }), let closer = pairs[opener] {
            insertion += unit
            let caret = insertion.utf16.count
            let next = end < string.length ? Character(UnicodeScalar(string.character(at: end)) ?? " ") : nil
            if next == closer { insertion += "\n" + indent }
            return EditorChange(ranges: [NSRange(location: selection.location, length: end - selection.location)],
                                replacements: [insertion],
                                selection: NSRange(location: selection.location + caret, length: 0))
        }
        return EditorChange(ranges: [NSRange(location: selection.location, length: end - selection.location)],
                            replacements: [insertion],
                            selection: NSRange(location: selection.location + insertion.utf16.count, length: 0))
    }

    /// Tab: indents every selected line when the selection spans lines. Otherwise it replaces
    /// the selection, as typing a tab would, with spaces to the next indentation stop (or a tab,
    /// when the file indents with tabs). Nil when a multi-line selection has no text to indent.
    public static func tab(in text: String, selection: NSRange, unit: String) -> EditorChange? {
        let string = text as NSString
        if spansLines(selection, in: string) { return shiftRight(in: text, selection: selection, unit: unit) }
        let lineStart = string.lineRange(for: NSRange(location: selection.location, length: 0)).location
        // Columns count characters, so an emoji before the caret is one column, not two units.
        let column = string.substring(with: NSRange(location: lineStart, length: selection.location - lineStart)).count
        let insertion = unit == "\t" ? "\t" : String(repeating: " ", count: unit.count - column % unit.count)
        return EditorChange(ranges: [selection], replacements: [insertion],
                            selection: NSRange(location: selection.location + insertion.utf16.count, length: 0))
    }

    /// Shift Right: one indentation step at the start of every selected line that has text.
    /// Nil when no selected line has text.
    public static func shiftRight(in text: String, selection: NSRange, unit: String) -> EditorChange? {
        let string = text as NSString
        let lines = selectedLines(selection, in: string).filter { $0.content.length > 0 }
        guard !lines.isEmpty else { return nil }
        let ranges = lines.map { NSRange(location: $0.content.location, length: 0) }
        return change(ranges: ranges, replacements: ranges.map { _ in unit }, selection: selection, in: string)
    }

    /// Shift Left: removes up to one indentation step from every selected line. Nil when no
    /// selected line is indented.
    public static func shiftLeft(in text: String, selection: NSRange, unit: String) -> EditorChange? {
        let string = text as NSString
        let width = unit == "\t" ? defaultIndentUnit.count : unit.count
        var ranges: [NSRange] = []
        for line in selectedLines(selection, in: string) {
            let leading = string.substring(with: line.content).prefix { $0 == " " || $0 == "\t" }
            let removed = leading.first == "\t" ? 1 : min(leading.prefix { $0 == " " }.count, width)
            if removed > 0 { ranges.append(NSRange(location: line.content.location, length: removed)) }
        }
        guard !ranges.isEmpty else { return nil }
        return change(ranges: ranges, replacements: ranges.map { _ in "" }, selection: selection, in: string)
    }

    /// Comment Selection: removes `//` from every selected line with text when all of them start
    /// with it, otherwise adds `// ` to each at their shallowest indentation. Nil when no selected
    /// line has text.
    public static func toggleComment(in text: String, selection: NSRange) -> EditorChange? {
        let string = text as NSString
        let lines = selectedLines(selection, in: string).compactMap { line -> (content: NSRange, indent: Int)? in
            let body = string.substring(with: line.content)
            let indent = body.prefix { $0 == " " || $0 == "\t" }.utf16.count
            return indent < line.content.length ? (line.content, indent) : nil
        }
        guard !lines.isEmpty else { return nil }
        let commented = lines.allSatisfy { line in
            string.substring(with: NSRange(location: line.content.location + line.indent,
                                           length: line.content.length - line.indent)).hasPrefix("//")
        }
        if commented {
            let ranges = lines.map { line -> NSRange in
                let marker = line.content.location + line.indent
                let followedBySpace = marker + 2 < NSMaxRange(line.content) && string.character(at: marker + 2) == 0x20
                return NSRange(location: marker, length: followedBySpace ? 3 : 2)
            }
            return change(ranges: ranges, replacements: ranges.map { _ in "" }, selection: selection, in: string)
        }
        let column = lines.map(\.indent).min() ?? 0
        let ranges = lines.map { NSRange(location: $0.content.location + column, length: 0) }
        return change(ranges: ranges, replacements: ranges.map { _ in "// " }, selection: selection, in: string)
    }

    /// Typing a closing brace as the first text on a line moves that line out one step, so the
    /// brace lines up with the line that opened its block. Nil when nothing needs to move.
    public static func closingBrace(in text: String, selection: NSRange, unit: String) -> EditorChange? {
        guard selection.length == 0 else { return nil }
        let string = text as NSString
        let lineStart = string.lineRange(for: NSRange(location: selection.location, length: 0)).location
        let before = string.substring(with: NSRange(location: lineStart, length: selection.location - lineStart))
        guard !before.isEmpty, before.allSatisfy({ $0 == " " || $0 == "\t" }) else { return nil }
        let removed = before.last == "\t" ? 1 : min(before.reversed().prefix { $0 == " " }.count,
                                                     unit == "\t" ? defaultIndentUnit.count : unit.count)
        guard removed > 0 else { return nil }
        let indent = String(before.utf16.dropLast(removed)) ?? ""
        let replacement = indent + "}"
        return EditorChange(ranges: [NSRange(location: lineStart, length: before.utf16.count)],
                            replacements: [replacement],
                            selection: NSRange(location: lineStart + replacement.utf16.count, length: 0))
    }

    private static let pairs: [Character: Character] = ["{": "}", "(": ")", "[": "]"]

    private struct Line {
        /// The line without its separator.
        let content: NSRange
    }

    /// The lines the selection touches. A selection that ends at the very start of a line,
    /// after spanning others, does not include that line, as in other Mac code editors.
    private static func selectedLines(_ selection: NSRange, in string: NSString) -> [Line] {
        var end = NSMaxRange(selection)
        if selection.length > 0, end > selection.location, string.character(at: end - 1) == 0x0A { end -= 1 }
        var lines: [Line] = []
        var location = string.lineRange(for: NSRange(location: selection.location, length: 0)).location
        repeat {
            let line = string.lineRange(for: NSRange(location: location, length: 0))
            let hasSeparator = line.length > 0 && string.character(at: NSMaxRange(line) - 1) == 0x0A
            lines.append(Line(content: NSRange(location: line.location, length: line.length - (hasSeparator ? 1 : 0))))
            location = NSMaxRange(line)
        } while location <= end && location < string.length
        return lines
    }

    private static func spansLines(_ selection: NSRange, in string: NSString) -> Bool {
        selection.length > 0 && string.substring(with: selection).contains("\n")
    }

    /// Applies line edits and keeps the selection on the same text: a caret moves with its
    /// text, past anything inserted right at it, and a selection grows to cover every line the
    /// command changed, including indentation inserted at the start of its first line.
    private static func change(ranges: [NSRange], replacements: [String], selection: NSRange,
                               in string: NSString) -> EditorChange {
        func shifted(_ offset: Int, passingInsertionsAt: Bool) -> Int {
            var result = offset
            for (range, replacement) in zip(ranges, replacements) {
                let before = range.location < offset || (passingInsertionsAt && range.length == 0
                    && range.location == offset)
                guard before else { continue }
                result += replacement.utf16.count - min(range.length, offset - range.location)
            }
            return result
        }
        guard selection.length > 0, let first = ranges.first, let last = ranges.last else {
            let caret = shifted(selection.location, passingInsertionsAt: true)
            return EditorChange(ranges: ranges, replacements: replacements,
                                selection: NSRange(location: caret, length: 0))
        }
        let lines = selectedLines(selection, in: string)
        let start = min(lines.first?.content.location ?? first.location, first.location)
        let end = max(lines.last.map { NSMaxRange($0.content) } ?? NSMaxRange(last), NSMaxRange(last))
        let newStart = shifted(start, passingInsertionsAt: false)
        let newEnd = shifted(end, passingInsertionsAt: true)
        return EditorChange(ranges: ranges, replacements: replacements,
                            selection: NSRange(location: newStart, length: newEnd - newStart))
    }
}
