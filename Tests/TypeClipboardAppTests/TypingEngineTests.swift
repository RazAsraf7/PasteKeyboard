import Carbon.HIToolbox
import XCTest
@testable import TypeClipboardApp

final class TypingEngineTests: XCTestCase {
    @MainActor
    func testTypingEmptyBufferThrows() async {
        let engine = TypingEngine()

        for mode in TypingMode.allCases {
            do {
                try await engine.type(text: "", characterDelay: 0, appendReturn: false, mode: mode)
                XCTFail("Expected TypingEngineError.emptyBuffer")
            } catch TypingEngineError.emptyBuffer {
                // Expected path
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testUSLayoutMapsLettersDigitsAndSymbols() {
        let map = KeyboardLayoutMap.usANSI

        XCTAssertEqual(map.stroke(for: "a"), KeyStroke(keyCode: CGKeyCode(kVK_ANSI_A)))
        XCTAssertEqual(map.stroke(for: "A"), KeyStroke(keyCode: CGKeyCode(kVK_ANSI_A), shift: true))
        XCTAssertEqual(map.stroke(for: "7"), KeyStroke(keyCode: CGKeyCode(kVK_ANSI_7)))
        XCTAssertEqual(map.stroke(for: "&"), KeyStroke(keyCode: CGKeyCode(kVK_ANSI_7), shift: true))
        XCTAssertEqual(map.stroke(for: "?"), KeyStroke(keyCode: CGKeyCode(kVK_ANSI_Slash), shift: true))
        XCTAssertEqual(map.stroke(for: "\n"), KeyStroke(keyCode: CGKeyCode(kVK_Return)))
        XCTAssertEqual(map.stroke(for: "\r\n"), KeyStroke(keyCode: CGKeyCode(kVK_Return)))
        XCTAssertEqual(map.stroke(for: "\t"), KeyStroke(keyCode: CGKeyCode(kVK_Tab)))
        XCTAssertEqual(map.stroke(for: " "), KeyStroke(keyCode: CGKeyCode(kVK_Space)))
        XCTAssertNil(map.stroke(for: "😀"))
    }

    @MainActor
    func testCurrentLayoutMapsBasicASCII() {
        let map = KeyboardLayoutMap.current()
        // Every Latin layout can type these; ensure each maps to some key.
        for character in "abcxyz0123456789" {
            XCTAssertNotNil(map.stroke(for: character), "No key found for \(character)")
        }
    }
}
