import XCTest
@testable import HEXWatch

final class WatchKeyboardTests: XCTestCase {
    func testCoengPromotesSubscriptsAndDeleteRestoresTheLayer() {
        var keyboard = WatchKeyboard(language: .khmerism)
        keyboard.press(keyboard.rows[2][0])
        keyboard.press(keyboard.rows[2][7])
        XCTAssertTrue(keyboard.afterCoeng)
        XCTAssertEqual(keyboard.rows[1][5], .character("ថ", alternate: "ោ"))
        keyboard.press(keyboard.rows[1][5])
        XCTAssertEqual(keyboard.text.unicodeScalars.map(\.value), [0x179F, 0x17D2, 0x1790])
        XCTAssertEqual(keyboard.rows[1][5], .character("ោ", alternate: "ថ"))
        keyboard.press(.delete)
        XCTAssertTrue(keyboard.afterCoeng)
        keyboard.press(.delete)
        XCTAssertFalse(keyboard.afterCoeng)
        XCTAssertEqual(keyboard.text, "ស")
    }

    func testEnglishRowsAndSentenceCase() {
        var keyboard = WatchKeyboard()
        XCTAssertEqual(glyphs(keyboard.rows), ["QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM", ""])
        keyboard.press(keyboard.rows[1][5])
        XCTAssertEqual(glyphs(keyboard.rows), ["qwertyuiop", "asdfghjkl", "zxcvbnm", ""])
        keyboard.press(keyboard.rows[0][7])
        keyboard.press(.page(.numbers))
        keyboard.press(keyboard.rows[2][4])
        keyboard.press(.space)
        XCTAssertEqual(keyboard.text, "Hi! ")
        XCTAssertEqual(keyboard.page, .letters)
        XCTAssertEqual(keyboard.rows[0][0], .character("Q"))
        keyboard.press(.shift)
        keyboard.press(keyboard.rows[0][0])
        XCTAssertEqual(keyboard.text, "Hi! q")
        keyboard.press(.returnKey)
        XCTAssertEqual(keyboard.rows[0][0], .character("Q"))
    }

    func testEnglishCaseAfterSwitchingLanguagesOrFinishingAQuote() {
        var keyboard = WatchKeyboard(language: .khmerism)
        keyboard.press(keyboard.rows[2][0])
        keyboard.press(keyboard.rows[4][3], held: true)
        keyboard.press(.space)
        keyboard.press(.globe)
        XCTAssertEqual(keyboard.text, "ស។ ")
        XCTAssertEqual(keyboard.rows[0][0], .character("Q"))
        keyboard.press(keyboard.rows[0][0])
        keyboard.press(.page(.numbers))
        keyboard.press(keyboard.rows[2][3])
        keyboard.press(keyboard.rows[1][9])
        keyboard.press(.space)
        XCTAssertEqual(keyboard.text, "ស។ Q?\" ")
        XCTAssertEqual(keyboard.rows[0][0], .character("Q"))
        keyboard.caret = 4
        XCTAssertEqual(keyboard.rows[0][0], .character("q"))
    }

    func testCapsLockAndGlobeNeverChangeTheDraft() {
        var keyboard = WatchKeyboard()
        keyboard.press(.shift, now: 1)
        keyboard.press(.shift, now: 1.2)
        XCTAssertEqual(keyboard.shift.state, .locked)
        keyboard.press(keyboard.rows[1][5])
        keyboard.press(keyboard.rows[0][7])
        XCTAssertEqual(keyboard.text, "HI")
        keyboard.press(.globe)
        XCTAssertEqual(keyboard.shift.state, .off)
        keyboard.press(keyboard.rows[2][0])
        keyboard.press(.page(.numbers))
        keyboard.press(.globe)
        XCTAssertEqual(keyboard.language, .english)
        XCTAssertEqual(keyboard.page, .letters)
        XCTAssertEqual(keyboard.text, "HIស")
        XCTAssertEqual(keyboard.rows[0][0], .character("q"))
    }

    func testEveryKhmerismKeyAndItsOtherLayer() throws {
        let base = WatchKeyboard(language: .khmerism)
        var shifted = base
        shifted.press(.shift)
        XCTAssertEqual(base.rows.map(\.count), [11, 11, 11, 11, 6])
        let original = KhmerismLayout.base.flatMap { $0 }
        XCTAssertEqual(original.count, 44)
        let main = characters(base.rows)
        let other = characters(shifted.rows)
        XCTAssertEqual(main.count, original.count)
        XCTAssertEqual(other.count, original.count)
        for (source, (tap, shift)) in zip(original, zip(main, other)) {
            XCTAssertEqual(tap, .character(source.text, alternate: source.shifted))
            XCTAssertEqual(shift, .character(try XCTUnwrap(source.shifted), alternate: source.text))
            var typing = base
            typing.press(tap, held: true)
            XCTAssertEqual(typing.text, source.shifted)
            var holding = shifted
            holding.press(shift, held: true)
            XCTAssertEqual(holding.text, source.text)
            XCTAssertEqual(holding.shift.state, .off)
        }
    }

    func testAllCoengPromotionsSupportHoldingAndManualShift() {
        var keyboard = WatchKeyboard(language: .khmerism)
        keyboard.press(keyboard.rows[2][0])
        keyboard.press(keyboard.rows[2][7])
        let promoted = characters(keyboard.rows)
        XCTAssertEqual(KhmerismLayout.afterCoeng.count, 11)
        for (main, subscriptKey) in KhmerismLayout.afterCoeng {
            let key = WatchKeyboard.Key.character(subscriptKey, alternate: main)
            XCTAssertTrue(promoted.contains(key))
            var held = keyboard
            held.press(key, held: true)
            XCTAssertEqual(held.text.unicodeScalars.last, main.unicodeScalars.first)
        }
        keyboard.press(.shift, now: 1)
        XCTAssertFalse(keyboard.afterCoeng)
        XCTAssertEqual(keyboard.rows[0][0], .character("១", alternate: "ហ"))
        keyboard.press(.shift, now: 2)
        XCTAssertTrue(keyboard.afterCoeng)
        keyboard.press(.globe)
        XCTAssertFalse(keyboard.afterCoeng)
        keyboard.press(.globe)
        XCTAssertTrue(keyboard.afterCoeng)
    }

    func testSymbolPagesAndKhmerFooters() {
        var keyboard = WatchKeyboard(language: .khmerism)
        keyboard.press(.page(.numbers))
        XCTAssertEqual(glyphs(keyboard.rows), ["1234567890", "-/:;()$&@\"", ".,?!'", "។៕"])
        keyboard.press(keyboard.rows[3][3])
        keyboard.press(keyboard.rows[2][0])
        XCTAssertEqual(glyphs(keyboard.rows), ["[]{}#%^*+=", "_\\|~<>€£¥•", ".,?!'", "។៖"])
        keyboard.press(keyboard.rows[3][3], held: true)
        keyboard.press(keyboard.rows[3][4], held: true)
        keyboard.press(.returnKey)
        XCTAssertEqual(keyboard.text, "។៙៚\n")
        XCTAssertEqual(keyboard.page, .letters)
        keyboard.press(keyboard.rows[4][3])
        keyboard.press(keyboard.rows[4][4], held: true)
        XCTAssertEqual(keyboard.text, "។៙៚\nំ?")
    }

    func testCaretFollowsCoengAndPreservesTheFollowingText() {
        var keyboard = WatchKeyboard(language: .khmerism)
        for scalar in "ស្ថាន".unicodeScalars {
            keyboard.press(.character(String(scalar)))
        }
        XCTAssertEqual(keyboard.caret, 5)
        keyboard.caret = 2
        XCTAssertEqual(keyboard.text, "ស្ថាន")
        XCTAssertTrue(keyboard.afterCoeng)
        XCTAssertEqual(keyboard.rows[1][5], .character("ថ", alternate: "ោ"))
        keyboard.caret = 3
        XCTAssertFalse(keyboard.afterCoeng)
        keyboard.press(.delete)
        XCTAssertTrue(keyboard.afterCoeng)
        XCTAssertEqual(keyboard.after, "ាន")
        keyboard.press(keyboard.rows[1][5])
        XCTAssertEqual(keyboard.text, "ស្ថាន")
        keyboard.caret = -1
        keyboard.press(.delete)
        XCTAssertEqual(keyboard.text, "ស្ថាន")
        keyboard.press(.globe)
        keyboard.press(keyboard.rows[1][5])
        XCTAssertEqual(keyboard.text, "Hស្ថាន")
        keyboard.caret = 100
        XCTAssertEqual(keyboard.caret, 6)
        XCTAssertTrue(keyboard.after.isEmpty)
    }

    func testClearAndBlankDraft() {
        var keyboard = WatchKeyboard()
        keyboard.press(.delete)
        keyboard.press(.space)
        keyboard.press(.returnKey)
        XCTAssertFalse(keyboard.canShare)
        keyboard.press(.globe)
        keyboard.press(keyboard.rows[0][0])
        XCTAssertTrue(keyboard.canShare)
        keyboard.press(.page(.symbols))
        keyboard.clear()
        XCTAssertEqual(keyboard.text, "")
        XCTAssertEqual(keyboard.language, .khmerism)
        XCTAssertEqual(keyboard.page, .letters)
        XCTAssertFalse(keyboard.canShare)
    }

    func testEveryKeyIsReachableAcrossWatchSizes() {
        let sizes = [CGSize(width: 158, height: 120), CGSize(width: 201, height: 170)]
        for size in sizes {
            for language in [WatchKeyboard.Language.english, .khmerism] {
                var keyboard = WatchKeyboard(language: language)
                for page in [WatchKeyboard.Page.letters, .numbers, .symbols] {
                    keyboard.press(.page(page))
                    let layout = WatchKeyLayout(rows: keyboard.rows, size: size)
                    XCTAssertEqual(layout.cells.map(\.key), keyboard.rows.flatMap { $0 })
                    for cell in layout.cells {
                        XCTAssertEqual(layout.cell(at: CGPoint(x: cell.frame.midX, y: cell.frame.midY)), cell)
                        XCTAssertGreaterThanOrEqual(cell.frame.width, 13)
                        XCTAssertGreaterThanOrEqual(cell.frame.height, 24)
                        XCTAssertLessThanOrEqual(cell.frame.maxX, size.width + 0.01)
                        XCTAssertLessThanOrEqual(cell.frame.maxY, size.height + 0.01)
                    }
                    XCTAssertNil(layout.cell(at: CGPoint(x: 10, y: -1)))
                }
            }
        }
    }

    private func characters(_ rows: [[WatchKeyboard.Key]]) -> [WatchKeyboard.Key] {
        rows.flatMap { $0 }.filter {
            if case .character = $0 { return true }
            return false
        }
    }

    private func glyphs(_ rows: [[WatchKeyboard.Key]]) -> [String] {
        rows.map { row in
            row.compactMap { key -> String? in
                if case .character(let glyph, _) = key { return glyph }
                return nil
            }.joined()
        }
    }
}
