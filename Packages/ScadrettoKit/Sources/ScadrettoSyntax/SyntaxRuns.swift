import Foundation
import ScadrettoCore

/// A stretch of displayed text that draws differently from plain text, in the UTF-16 offsets
/// of one source buffer's display text.
public struct SyntaxRun: Equatable, Sendable {
    public let range: NSRange
    public let kind: SyntaxKind

    public init(range: NSRange, kind: SyntaxKind) {
        self.range = range
        self.kind = kind
    }

    /// The runs of a location-sorted list that overlap `span`, each clipped to it. Finding the
    /// first is a binary search, so painting a screenful costs the same in any size of file.
    public static func runs(_ runs: [SyntaxRun], clippedTo span: NSRange) -> [SyntaxRun] {
        guard span.length > 0 else { return [] }
        // Runs do not overlap, so their ends ascend with their starts.
        var low = 0
        var high = runs.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(runs[middle].range) <= span.location { low = middle + 1 } else { high = middle }
        }
        var clipped: [SyntaxRun] = []
        for run in runs[low...] {
            guard run.range.location < NSMaxRange(span) else { break }
            let overlap = NSIntersectionRange(run.range, span)
            if overlap.length > 0 { clipped.append(SyntaxRun(range: overlap, kind: run.kind)) }
        }
        return clipped
    }
}

extension SyntaxSnapshot {
    /// The runs that draw differently from plain text, sorted by location, and the number of
    /// syntax errors. Converting every token's bytes to text offsets is the costly part of
    /// painting a large file, so callers do it away from the main thread.
    ///
    /// The runs never overlap, which `SyntaxRun.runs(_:clippedTo:)` relies on: the parser stops
    /// descending at every node it records, so no recorded range contains another.
    public func paintRuns(in buffer: SourceBuffer) -> (runs: [SyntaxRun], errors: Int) {
        var runs: [SyntaxRun] = []
        runs.reserveCapacity(ranges.count / 2)
        var errors = 0
        for entry in ranges {
            if entry.kind == .error { errors += 1 }
            guard entry.kind != .identifier, let range = try? buffer.textRange(for: entry.range),
                  range.length > 0 else { continue }
            runs.append(SyntaxRun(range: range, kind: entry.kind))
        }
        runs.sort { $0.range.location < $1.range.location }
        assert(zip(runs, runs.dropFirst()).allSatisfy { NSMaxRange($0.range) <= $1.range.location },
               "Syntax runs overlap, so a span lookup could miss one")
        return (runs, errors)
    }
}
