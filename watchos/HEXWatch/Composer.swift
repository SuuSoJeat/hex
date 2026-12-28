import SwiftUI

struct Composer: View {
    @Binding var enabled: Bool
    @State private var keyboard: WatchKeyboard
    @State private var reviewing = false
    @GestureState private var contact: WatchKeyLayout.Cell?
    @State private var held: WatchKeyLayout.Cell?

    init(enabled: Binding<Bool>, keyboard: WatchKeyboard = WatchKeyboard()) {
        _enabled = enabled
        _keyboard = State(initialValue: keyboard)
    }

    var body: some View {
        VStack(spacing: 3) {
            header.padding(.horizontal, 5)
            GeometryReader { proxy in
                let layout = WatchKeyLayout(rows: keyboard.rows, size: proxy.size)
                ZStack(alignment: .topLeading) {
                    ForEach(layout.cells) { cell in
                        Keycap(cell: cell, keyboard: keyboard, pressed: contact == cell) { alternate in
                            keyboard.press(cell.key, held: alternate)
                        }
                        .frame(width: cell.frame.width, height: cell.frame.height)
                        .position(x: cell.frame.midX, y: cell.frame.midY)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .contentShape(Rectangle())
                .gesture(touch(in: layout))
            }
            .padding(.horizontal, 2)
            .ignoresSafeArea(.container, edges: .horizontal)
        }
        .padding(.bottom, 10)
        .ignoresSafeArea(.container, edges: .bottom)
        .focusable()
        .digitalCrownRotation(
            detent: $keyboard.caret, from: 0, through: max(1, keyboard.text.unicodeScalars.count),
            by: 1, sensitivity: .low, isContinuous: false
        )
        .task(id: contact) { await handleHold() }
        .sensoryFeedback(.selection, trigger: held) { _, selection in
            selection?.key.alternate != nil
        }
        .sheet(isPresented: $reviewing) {
            DraftSheet(keyboard: $keyboard, enabled: $enabled)
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Button {
                reviewing = true
            } label: {
                HStack(spacing: 4) {
                    if keyboard.text.isEmpty {
                        Text(keyboard.language == .english ? "English" : "Khmerism")
                            .foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 1) {
                            let left = keyboard.before.split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
                            let right = keyboard.after.prefix { !$0.isNewline }
                            Text(verbatim: String(left)).truncationMode(.head)
                            Capsule().fill(.teal).frame(width: 2, height: 16)
                            Text(verbatim: String(right)).truncationMode(.tail)
                        }
                        .privacySensitive()
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "ellipsis").font(.caption2).foregroundStyle(.secondary)
                }
                .font(.body)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.quaternary, in: .rect(cornerRadius: 9))
            }
            .accessibilityIdentifier("draft")
            .accessibilityLabel("Review draft")
            .accessibilityValue(Text(verbatim: keyboard.text))
            ShareLink(item: keyboard.text) {
                Image(systemName: "square.and.arrow.up")
                    .font(.body.weight(.medium))
                    .foregroundStyle(keyboard.canShare ? .black : .secondary)
                    .frame(width: 32, height: 32)
                    .background(keyboard.canShare ? Color.teal : Color.secondary.opacity(0.25), in: Circle())
            }
            .disabled(!keyboard.canShare)
            .accessibilityLabel("Share draft")
            .accessibilityIdentifier("share")
        }
        .buttonStyle(.plain)
        .frame(height: 34)
        .overlay {
            if let contact, case .character(let main, let alternate) = contact.key {
                HStack(spacing: 8) {
                    Text(verbatim: main)
                        .foregroundStyle(held == contact ? .secondary : .primary)
                    if let alternate {
                        Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                        Text(verbatim: alternate)
                            .foregroundStyle(held == contact ? Color.teal : Color.secondary)
                    }
                }
                .font(.title2.bold())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
        }
    }

    // A single drag owns the entire board. Sliding adjusts the selection without committing
    // the first key. Lifting outside the keyboard cancels the press.
    private func touch(in layout: WatchKeyLayout) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($contact) { value, contact, _ in
                contact = layout.cell(at: value.location)
            }
            .onEnded { value in
                guard let cell = layout.cell(at: value.location) else { return }
                if held == cell && cell.key == .delete { return }
                keyboard.press(cell.key, held: held == cell)
            }
    }

    private func handleHold() async {
        held = nil
        guard let contact, contact.key.alternate != nil || contact.key == .delete else { return }
        do {
            try await Task.sleep(for: .milliseconds(400))
            held = contact
            if contact.key == .delete {
                while !keyboard.before.isEmpty {
                    keyboard.press(.delete)
                    try await Task.sleep(for: .milliseconds(120))
                }
            }
        } catch {
            // Lifting, sliding to another key or leaving the view cancels this key's timer.
        }
    }
}

private struct DraftSheet: View {
    @Binding var keyboard: WatchKeyboard
    @Binding var enabled: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingClear = false

    var body: some View {
        NavigationStack {
            List {
                if !keyboard.text.isEmpty {
                    Text(verbatim: keyboard.text)
                        .privacySensitive()
                        .accessibilityIdentifier("fullDraft")
                    ShareLink(item: keyboard.text)
                        .disabled(!keyboard.canShare)
                    Button("Clear draft", role: .destructive) { confirmingClear = true }
                        .accessibilityIdentifier("clear")
                }
                Section("Typing") {
                    Text("Slide to a key and lift to type. Hold a Khmerism key for its alternate. Double-tap Shift to lock. Turn the Digital Crown to move the cursor.")
                        .font(.footnote)
                }
                Section("Hex Labs") {
                    Toggle("Watch keyboard", isOn: $enabled)
                        .disabled(!keyboard.text.isEmpty)
                        .accessibilityIdentifier("lab")
                    if !keyboard.text.isEmpty {
                        Text("Clear the draft to turn off the keyboard.")
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle("Draft")
            .confirmationDialog("Clear draft?", isPresented: $confirmingClear) {
                Button("Clear", role: .destructive) {
                    keyboard.clear()
                    dismiss()
                }
            }
        }
    }
}

#Preview("English") {
    Composer(enabled: .constant(true))
}

#Preview("Khmerism after coeng") {
    var keyboard = WatchKeyboard(language: .khmerism)
    keyboard.press(.character("ស"))
    keyboard.press(.character("្"))
    return Composer(enabled: .constant(true), keyboard: keyboard)
}
