import SwiftUI

struct Keycap: View {
    let cell: WatchKeyLayout.Cell
    let keyboard: WatchKeyboard
    let pressed: Bool
    let type: (_ alternate: Bool) -> Void

    private var key: WatchKeyboard.Key { cell.key }
    private var shifted: Bool { key == .shift && keyboard.shift.isUppercase }

    var body: some View {
        face
            .font(.system(size: fontSize, weight: .medium, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .foregroundStyle(pressed || shifted ? .black : .white)
            .padding(.horizontal, 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(fill, in: .rect(cornerRadius: 4))
            .padding(.horizontal, 0.75)
            .padding(.vertical, 1.25)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityIdentifier("key-\(cell.id)")
            .accessibilityAction { type(false) }
            .accessibilityActions {
                if let alternate = key.alternate {
                    Button("Type \(Self.legend(alternate))") { type(true) }
                }
            }
    }

    /// VoiceOver needs a base for isolated combining marks. The Watch font adds its own
    /// dotted circle to the visible mark, so adding a second one can truncate split vowels.
    static func legend(_ glyph: String) -> String {
        switch glyph.unicodeScalars.first?.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: "◌" + glyph
        default: glyph
        }
    }

    @ViewBuilder private var face: some View {
        switch key {
        case .character(let glyph, _): Text(verbatim: glyph)
        case .globe: Image(systemName: "globe")
        case .shift:
            Image(systemName: keyboard.shift.state == .locked ? "capslock.fill" : shifted ? "shift.fill" : "shift")
        case .delete: Image(systemName: "delete.left")
        case .returnKey: Image(systemName: "return")
        case .space: Text(keyboard.language == .english ? "space" : "ខ្មែរ")
        case .page: Text(verbatim: label)
        }
    }

    private var fontSize: CGFloat {
        switch key {
        case .character: min(cell.frame.height * 0.65, 17)
        case .page, .space: 12
        default: min(15, cell.frame.width * 0.65)
        }
    }

    private var label: String {
        switch key {
        case .character(let glyph, _): Self.legend(glyph)
        case .globe: keyboard.language == .english ? "Switch to Khmerism" : "Switch to English"
        case .shift: keyboard.shift.state == .locked ? "Caps lock" : "Shift"
        case .delete: "Delete"
        case .returnKey: "Return"
        case .space: "Space"
        case .page(.numbers): "123"
        case .page(.symbols): "#+="
        case .page(.letters): keyboard.language == .english ? "ABC" : "កខគ"
        }
    }

    private var fill: Color {
        if pressed { return .teal }
        if shifted { return .white }
        guard case .character(let glyph, _) = key else { return .white.opacity(0.28) }
        switch glyph.unicodeScalars.first?.value ?? 0 {
        case 0x17B6...0x17D7: return .teal.opacity(0.35)
        case 0x17A5...0x17B3: return .green.opacity(0.32)
        case 0x17E0...0x17E9: return .pink.opacity(0.35)
        default: return .white.opacity(0.17)
        }
    }
}
