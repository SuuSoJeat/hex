import Foundation

/// The Watch edits a local draft. Each visible character key carries its exact tap and hold
/// outputs, so the preview, VoiceOver and the committed text always use the same layer.
struct WatchKeyboard {
    enum Language {
        case english, khmerism
    }

    enum Page {
        case letters, numbers, symbols
    }

    enum Key: Equatable {
        case character(String, alternate: String? = nil)
        case shift, delete, globe, space, returnKey
        case page(Page)

        var alternate: String? {
            if case .character(_, let alternate) = self { return alternate }
            return nil
        }
    }

    private(set) var language: Language
    private(set) var page = Page.letters
    private(set) var shift = ShiftStateMachine()
    private(set) var before = ""
    private(set) var after = ""

    var text: String { before + after }

    /// One Crown detent per input, including a Khmer mark attached to an adjacent letter.
    /// Keep the same split for key insertion, Backspace and the contextual coeng layer.
    var caret: Int {
        get { before.unicodeScalars.count }
        set {
            let scalars = text.unicodeScalars
            let offset = min(max(0, newValue), scalars.count)
            guard offset != caret else { return }
            let index = scalars.index(scalars.startIndex, offsetBy: offset)
            before = String(scalars[..<index])
            after = String(scalars[index...])
            refreshShift()
        }
    }

    init(language: Language = .english) {
        self.language = language
        refreshShift()
    }

    var canShare: Bool { text.contains { !$0.isWhitespace } }

    var afterCoeng: Bool {
        language == .khmerism && page == .letters && !shift.isUppercase && before.unicodeScalars.last == "\u{17D2}"
    }

    var rows: [[Key]] {
        let footer: [Key] = [.page(page == .letters ? .numbers : .letters), .globe, .space]
        switch page {
        case .letters where language == .khmerism:
            let rows = KhmerismLayout.base.map { $0.map(khmerKey) }
            return [
                rows[0], rows[1], rows[2],
                [.shift] + rows[3] + [.delete],
                footer + rows[4] + [.returnKey],
            ]
        case .letters:
            let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map { row in
                characters(shift.isUppercase ? row.uppercased() : row)
            }
            return [
                rows[0], rows[1],
                [.shift] + rows[2] + [.delete],
                footer + [.returnKey],
            ]
        case .numbers, .symbols:
            let numbers = page == .numbers
            let extra = numbers ? KhmerismLayout.numbersFooter : KhmerismLayout.symbolsFooter
            return [
                characters(numbers ? "1234567890" : "[]{}#%^*+="),
                characters(numbers ? "-/:;()$&@\"" : "_\\|~<>€£¥•"),
                [.page(numbers ? .symbols : .numbers)] + characters(".,?!'") + [.delete],
                footer + (language == .khmerism ? extra.map(khmerKey) : []) + [.returnKey],
            ]
        }
    }

    private func characters(_ row: String) -> [Key] {
        row.map { .character(String($0)) }
    }

    private func khmerKey(_ key: KhmerLayout.Key) -> Key {
        if shift.isUppercase, let shifted = key.shifted {
            return .character(shifted, alternate: key.shiftedAlternate)
        }
        if afterCoeng, let consonant = KhmerismLayout.afterCoeng[key.text] {
            return .character(consonant, alternate: key.text)
        }
        return .character(key.text, alternate: key.alternate)
    }

    mutating func press(_ key: Key, held: Bool = false, now: TimeInterval = Date.timeIntervalSinceReferenceDate) {
        switch key {
        case .character(let glyph, let alternate):
            let output = held ? alternate ?? glyph : glyph
            before += output
            if output == "'" { page = .letters }
            shift.didType()
        case .shift:
            shift.shiftDown(now: now)
            shift.shiftUp()
            return
        case .delete:
            // A Khmer syllable may be a single Swift Character. Undo one keystroke at a time,
            // including the consonant after coeng, so its layer comes back on Backspace.
            guard !before.isEmpty else { return }
            before.unicodeScalars.removeLast()
        case .globe:
            language = language == .english ? .khmerism : .english
            page = .letters
            shift.reset()
        case .space, .returnKey:
            before += key == .space ? " " : "\n"
            page = .letters
            shift.didType()
        case .page(let next):
            page = next
            shift.reset()
        }
        refreshShift()
    }

    mutating func clear() {
        self = WatchKeyboard(language: language)
    }

    private mutating func refreshShift() {
        guard language == .english, page == .letters else { return }
        shift.refreshAutoCapitalization(atSentenceStart)
    }

    private var atSentenceStart: Bool {
        guard let last = before.last else { return true }
        if last.isNewline { return true }
        guard last == " " else { return false }
        // A draft can switch languages immediately after Khmer punctuation.
        guard let end = before.lastIndex(where: { $0 != " " }) else { return true }
        let punctuation = before[...end].last { !"\"')]".contains($0) }
        return punctuation.map { ".!?។៕\n".contains($0) } ?? false
    }
}
