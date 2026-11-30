import Foundation
import XCTest

@testable import ScadrettoCore

final class TextReplacementTests: XCTestCase {
    func testSingleInsertionPlacesCaretAfterTheReplacement() {
        let range = NSRange(location: 4, length: 0)
        let caret = TextReplacement.caret(afterReplacing: [range], with: ["ab"])
        XCTAssertEqual(caret, NSRange(location: 6, length: 0))
    }

    func testReplacementPlacesCaretAtTheEndOfTheNewText() {
        let range = NSRange(location: 2, length: 3)
        let caret = TextReplacement.caret(afterReplacing: [range], with: ["longer"])
        XCTAssertEqual(caret, NSRange(location: 8, length: 0))
    }

    func testMultipleRangesPlaceCaretAfterTheLastReplacement() {
        let ranges = [NSRange(location: 2, length: 1), NSRange(location: 8, length: 1)]
        let caret = TextReplacement.caret(afterReplacing: ranges, with: ["x", "yz"])
        XCTAssertEqual(caret, NSRange(location: 10, length: 0))
    }

    func testMultipleRangesAreChosenByLocationNotInputOrder() {
        let ranges = [NSRange(location: 8, length: 1), NSRange(location: 2, length: 1)]
        let caret = TextReplacement.caret(afterReplacing: ranges, with: ["yz", "x"])
        XCTAssertEqual(caret, NSRange(location: 10, length: 0))
    }

    func testLineSeparatorsCountAsOneDisplayLineEach() {
        XCTAssertEqual(TextReplacement.displayLength(of: "a\nb"), 3)
        XCTAssertEqual(TextReplacement.displayLength(of: "a\r\nb"), 3)
        XCTAssertEqual(TextReplacement.displayLength(of: "a\rb"), 3)
        XCTAssertEqual(TextReplacement.displayLength(of: "a\u{2028}b"), 3)
        XCTAssertEqual(TextReplacement.displayLength(of: "a\u{2029}b"), 3)
    }

    func testMismatchedInputsReturnNil() {
        XCTAssertNil(TextReplacement.caret(afterReplacing: [NSRange(location: 0, length: 0)], with: []))
        XCTAssertNil(TextReplacement.caret(afterReplacing: [], with: ["x"]))
    }
}
