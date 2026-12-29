import Testing
import ScadrettoCore

@Test func aScrubStepsInTheLiteralsLastDecimalPlace() throws {
    let integer = try #require(NumberScrub(literal: "4", allowsNegative: true))
    #expect(integer.text(afterDragOf: 0) == "4")
    #expect(integer.text(afterDragOf: 3.9) == "4", "Less than one step changes nothing")
    #expect(integer.text(afterDragOf: 4) == "5")
    #expect(integer.text(afterDragOf: 40) == "14")
    #expect(integer.text(afterDragOf: -40) == "-6")

    let tenths = try #require(NumberScrub(literal: "2.5", allowsNegative: true))
    #expect(tenths.text(afterDragOf: 8) == "2.7")
    let hundredths = try #require(NumberScrub(literal: "0.25", allowsNegative: true))
    #expect(hundredths.text(afterDragOf: 20) == "0.30", "Keeps the written decimal places")
}

@Test func shiftAndOptionChangeTheStep() throws {
    let scrub = try #require(NumberScrub(literal: "20", allowsNegative: true))
    #expect(scrub.text(afterDragOf: 8, precision: .coarse) == "40")
    #expect(scrub.text(afterDragOf: 8, precision: .fine) == "20.2")
    #expect(scrub.text(afterDragOf: 0, precision: .fine) == "20.0")
}

@Test func aLiteralAfterAMinusSignStopsAtZero() throws {
    let scrub = try #require(NumberScrub(literal: "1.5", allowsNegative: false))
    #expect(scrub.text(afterDragOf: -400) == "0.0")
    let signed = try #require(NumberScrub(literal: "0.1", allowsNegative: true))
    #expect(signed.text(afterDragOf: -4) == "0.0", "Zero is written without a sign")
    #expect(signed.text(afterDragOf: -8) == "-0.1")
}

@Test func onlyPlainDecimalLiteralsScrub() {
    #expect(NumberScrub(literal: "1e3", allowsNegative: true) == nil)
    #expect(NumberScrub(literal: "1.2.3", allowsNegative: true) == nil)
    #expect(NumberScrub(literal: "", allowsNegative: true) == nil)
    #expect(NumberScrub(literal: ".5", allowsNegative: true)?.text(afterDragOf: 4) == "0.6")
}

@Test func switchingPrecisionKeepsTheNegativeValueAfterCrossingZero() throws {
    let start = try #require(NumberScrub(literal: "1", allowsNegative: true))
    let current = start.text(afterDragOf: -8)
    #expect(current == "-1")
    let rebased = try #require(NumberScrub(literal: current, allowsNegative: start.allowsNegative))
    #expect(rebased.text(afterDragOf: 0, precision: .fine) == "-1.0")
    #expect(rebased.text(afterDragOf: 4, precision: .fine) == "-0.9")
    #expect(rebased.text(afterDragOf: -4, precision: .coarse) == "-11")
    #expect(NumberScrub(literal: current, allowsNegative: false) == nil)
    #expect(NumberScrub(literal: "--1", allowsNegative: true) == nil)
    #expect(NumberScrub(literal: "1-2", allowsNegative: true) == nil)
}
