import Foundation
import ScadrettoCore
import Testing
import ScadrettoSyntax

@Test @MainActor func paintRunsUseTextOffsetsAndSkipPlainIdentifiers() async throws {
    // The emoji takes two UTF-16 units and four bytes, so byte and text offsets differ after it.
    let text = "// 🔧\nsize = 4;\ncube(size);\nmodule broken(\n"
    let document = SourceDocument(buffer: try SourceBuffer(bytes: Data(text.utf8)))
    let syntax = try await SyntaxParser().parse(document.snapshot)
    let (runs, errors) = syntax.paintRuns(in: document.snapshot.buffer)
    let string = text as NSString
    #expect(runs.contains { $0.kind == .comment && string.substring(with: $0.range) == "// 🔧" })
    #expect(runs.contains { $0.kind == .number && string.substring(with: $0.range) == "4" })
    #expect(!runs.contains { $0.kind == .identifier })
    #expect(errors > 0)
    #expect(runs.map(\.range.location) == runs.map(\.range.location).sorted())
}

@Test func runsAreFoundAndClippedToASpan() {
    let runs = [0..<2, 4..<8, 10..<12, 20..<25].map { SyntaxRun(range: NSRange($0), kind: .number) }
    #expect(SyntaxRun.runs(runs, clippedTo: NSRange(location: 6, length: 5)).map(\.range)
            == [NSRange(location: 6, length: 2), NSRange(location: 10, length: 1)])
    #expect(SyntaxRun.runs(runs, clippedTo: NSRange(location: 12, length: 8)).isEmpty)
    #expect(SyntaxRun.runs(runs, clippedTo: NSRange(location: 0, length: 30)).count == 4)
    #expect(SyntaxRun.runs(runs, clippedTo: NSRange(location: 30, length: 5)).isEmpty)
    #expect(SyntaxRun.runs([], clippedTo: NSRange(location: 0, length: 5)).isEmpty)
}

/// Recovered errors, comments, strings and nested calls still give disjoint runs, which the
/// span lookup depends on.
@Test @MainActor func paintRunsNeverOverlap() async throws {
    let text = """
        module broken( /* open */
        x = "unterminated;
        for (i = [0 : 3]) translate([i, 0, 0]) { cube(1); // trailing
        sphere(r = );
        """
    let document = SourceDocument(buffer: try SourceBuffer(bytes: Data(text.utf8)))
    let syntax = try await SyntaxParser().parse(document.snapshot)
    let (runs, errors) = syntax.paintRuns(in: document.snapshot.buffer)
    #expect(errors > 0)
    #expect(zip(runs, runs.dropFirst()).allSatisfy { NSMaxRange($0.range) <= $1.range.location })
}

@Test @MainActor func lineCommentsStopBeforeTheLineEnding() async throws {
    let text = "\u{FEFF}// 🔧\r\ncube(2); // size\n// final"
    let buffer = try SourceBuffer(bytes: Data(text.utf8))
    let document = SourceDocument(buffer: buffer)
    let syntax = try await SyntaxParser().parse(document.snapshot)
    let expected = ["// 🔧", "// size", "// final"]
    let comments = syntax.ranges.filter { $0.kind == .comment }
    #expect(comments.map { String(decoding: buffer.bytes[$0.range], as: UTF8.self) } == expected)

    let display = buffer.displayText as NSString
    let runs = syntax.paintRuns(in: buffer).runs.filter { $0.kind == .comment }
    #expect(runs.map { display.substring(with: $0.range) } == expected)
}
