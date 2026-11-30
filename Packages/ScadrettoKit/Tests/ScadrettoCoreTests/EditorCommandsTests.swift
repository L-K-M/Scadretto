import Foundation
import Testing
import ScadrettoCore

/// The text after applying `change`, whose ranges refer to `text`.
private func applying(_ change: EditorChange, to text: String) -> String {
    let result = NSMutableString(string: text)
    for (range, replacement) in zip(change.ranges, change.replacements).sorted(by: { $0.0.location > $1.0.location }) {
        result.replaceCharacters(in: range, with: replacement)
    }
    return result as String
}

/// `text` with `|` marking the caret, or `<` and `>` marking a selection, split into the
/// plain text and the selection.
private func marked(_ text: String) -> (text: String, selection: NSRange) {
    let string = text as NSString
    let caret = string.range(of: "|")
    if caret.location != NSNotFound {
        return (string.replacingCharacters(in: caret, with: ""), NSRange(location: caret.location, length: 0))
    }
    let start = string.range(of: "<").location
    let plain = string.replacingOccurrences(of: "<", with: "") as NSString
    let end = plain.range(of: ">").location
    return (plain.replacingOccurrences(of: ">", with: ""), NSRange(location: start, length: end - start))
}

/// The result of a command written with the same markers.
private func result(_ change: EditorChange?, on text: String) -> String? {
    guard let change else { return nil }
    let changed = applying(change, to: text) as NSString
    let selection = change.selection
    if selection.length == 0 { return changed.replacingCharacters(in: NSRange(location: selection.location, length: 0), with: "|") }
    let end = changed.replacingCharacters(in: NSRange(location: NSMaxRange(selection), length: 0), with: ">") as NSString
    return end.replacingCharacters(in: NSRange(location: selection.location, length: 0), with: "<")
}

@Test func theIndentUnitFollowsTheFile() {
    #expect(EditorCommands.indentUnit(for: "a();\n") == "    ")
    #expect(EditorCommands.indentUnit(for: "m() {\n  a();\n    b();\n}\n") == "  ")
    #expect(EditorCommands.indentUnit(for: "m() {\n\ta();\n}\n") == "\t")
    #expect(EditorCommands.indentUnit(for: "/*\n * note\n */\nm() {\n  a();\n}\n") == "  ")
    #expect(EditorCommands.indentUnit(for: "m() {\n      a();\n}\n") == "    ", "Six spaces is alignment, not a step")
}

@Test func returnKeepsTheIndentationAndDeepensAfterABracket() {
    let unit = "    "
    func returning(_ text: String) -> String? {
        let (plain, selection) = marked(text)
        return result(EditorCommands.newline(in: plain, selection: selection, unit: unit), on: plain)
    }
    #expect(returning("    a = 1;|\nb();") == "    a = 1;\n    |\nb();")
    #expect(returning("module m() {|") == "module m() {\n    |")
    #expect(returning("    cube([|]);") == "    cube([\n        |\n    ]);")
    #expect(returning("m() {|}") == "m() {\n    |\n}")
    #expect(returning("a(); |   b();") == "a(); \n|b();", "Spaces after the caret move with it")
    #expect(returning("  <selected> text") == "  \n  |text", "A selection is replaced like a caret")
}

@Test func tabInsertsSpacesToTheNextStopOrIndentsSelectedLines() {
    let (word, selected) = marked("a<bc>d")
    #expect(result(EditorCommands.tab(in: word, selection: selected, unit: "    "), on: word) == "a   |d",
            "A selection within one line is replaced, as typing a tab would")
    let (emoji, afterEmoji) = marked("😀|")
    #expect(result(EditorCommands.tab(in: emoji, selection: afterEmoji, unit: "    "), on: emoji) == "😀   |",
            "An emoji is one column")
    let (plain, caret) = marked("ab|c")
    #expect(result(EditorCommands.tab(in: plain, selection: caret, unit: "    "), on: plain) == "ab  |c")
    #expect(result(EditorCommands.tab(in: plain, selection: caret, unit: "\t"), on: plain) == "ab\t|c")
    let (lines, selection) = marked("<a();\nb();>\n")
    #expect(result(EditorCommands.tab(in: lines, selection: selection, unit: "  "), on: lines) == "<  a();\n  b();>\n")
}

@Test func shiftRightIndentsEveryLineWithTextAndKeepsTheCaretOnItsText() {
    let (plain, selection) = marked("<a();\n\nb();>\nc();")
    #expect(result(EditorCommands.shiftRight(in: plain, selection: selection, unit: "    "), on: plain)
            == "<    a();\n\n    b();>\nc();")
    let (line, caret) = marked("a|();")
    #expect(result(EditorCommands.shiftRight(in: line, selection: caret, unit: "    "), on: line) == "    a|();")
    let (start, atStart) = marked("|a();")
    #expect(result(EditorCommands.shiftRight(in: start, selection: atStart, unit: "  "), on: start) == "  |a();")
    let (blank, blankLines) = marked("a();\n<\n\n>b();")
    #expect(EditorCommands.shiftRight(in: blank, selection: blankLines, unit: "  ") == nil,
            "Only blank lines leave nothing to indent")
    #expect(EditorCommands.tab(in: blank, selection: blankLines, unit: "  ") == nil)
}

@Test func aSelectionEndingAtALineStartLeavesThatLineAlone() {
    let (plain, selection) = marked("<a();\n>b();")
    #expect(result(EditorCommands.shiftRight(in: plain, selection: selection, unit: "  "), on: plain) == "<  a();>\nb();")
}

@Test func shiftLeftRemovesOneStepOrNothing() {
    let (plain, selection) = marked("<      a();\n\tb();\nc();>")
    #expect(result(EditorCommands.shiftLeft(in: plain, selection: selection, unit: "    "), on: plain)
            == "<  a();\nb();\nc();>")
    let (line, caret) = marked("    a|();")
    #expect(result(EditorCommands.shiftLeft(in: line, selection: caret, unit: "    "), on: line) == "a|();")
    let (flush, flushCaret) = marked("a|();")
    #expect(EditorCommands.shiftLeft(in: flush, selection: flushCaret, unit: "    ") == nil)
}

@Test func commentSelectionAddsAtTheShallowestIndentAndRemovesWhenAllAreCommented() {
    let (plain, selection) = marked("<    a();\n\n  b();>")
    let commented = result(EditorCommands.toggleComment(in: plain, selection: selection), on: plain)
    #expect(commented == "<  //   a();\n\n  // b();>")
    let (again, again2) = marked("<  //   a();\n\n  // b();>")
    #expect(result(EditorCommands.toggleComment(in: again, selection: again2), on: again) == "<    a();\n\n  b();>")
    let (mixed, mixedSelection) = marked("<// a();\nb();>")
    #expect(result(EditorCommands.toggleComment(in: mixed, selection: mixedSelection), on: mixed)
            == "<// // a();\n// b();>")
    let (line, caret) = marked("  cu|be(1);")
    #expect(result(EditorCommands.toggleComment(in: line, selection: caret), on: line) == "  // cu|be(1);")
    let (blank, blankCaret) = marked("  |")
    #expect(EditorCommands.toggleComment(in: blank, selection: blankCaret) == nil)
}

@Test func aClosingBraceOnItsOwnLineLinesUpWithItsBlock() {
    let (plain, caret) = marked("m() {\n    a();\n    |")
    #expect(result(EditorCommands.closingBrace(in: plain, selection: caret, unit: "    "), on: plain)
            == "m() {\n    a();\n}|")
    let (text, afterText) = marked("    a(); |")
    #expect(EditorCommands.closingBrace(in: text, selection: afterText, unit: "    ") == nil)
    let (flush, flushCaret) = marked("|")
    #expect(EditorCommands.closingBrace(in: flush, selection: flushCaret, unit: "    ") == nil)
}
