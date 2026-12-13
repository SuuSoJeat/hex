import UIKit

/// Field-switch detection and the one edit notification: kept beside the engine like the
/// trackpad's own code so `FullKeyboardEngine.swift` stays readable.
@MainActor
extension FullKeyboardEngine {
    /// What the field asks for, or no automatic capitals with Auto-capitalization off.
    var autoCapitalizationMode: AutoCapitalization.Mode {
        guard language.supportsAutoCapitalization, layout.language != .khmer, autoCapitalizes else { return .none }
        return AutoCapitalization.Mode(target.autocapitalizationType)
    }

    func refreshAutoCapitalization() {
        // Khmer uses Shift for alternate characters, without automatic capitalization.
        guard layout.language != .khmer else { return }
        let before = shift
        shift.refreshAutoCapitalization(
            AutoCapitalization.shouldCapitalize(
                mode: autoCapitalizationMode,
                before: typingContext,
                hasText: target.hasText,
                language: layout.language
            )
        )
        if shift != before {
            logState("auto")
            onChange?()
        }
    }

    enum EditKind {
        case normal
        case resolvingObscuredSwipe
    }

    /// Whether the target proxy moved to a different field or changed its initial layer / emoji
    /// capability since `configureForField()` last ran (including `.text` ↔ `.numbersAndPunctuation`,
    /// `.default` ↔ `.asciiCapable`, and distinct `documentIdentifier`s).
    var didSwitchField: Bool {
        let route = KeyboardFieldRouting.route(for: target.keyboardType)
        if route != activeRoute { return true }
        let takesEmoji = route.field.takesWords && target.keyboardType != .asciiCapable
        if takesEmoji != activeTakesEmoji { return true }
        if let previous = activeDocumentIdentifier, let current = target.documentIdentifier, previous != current {
            return true
        }
        return false
    }

    func adoptLazyDocumentIdentifierIfNeeded() {
        if activeDocumentIdentifier == nil, let current = target.documentIdentifier {
            activeDocumentIdentifier = current
        }
    }

    func didEdit(_ kind: EditKind = .normal) {
        dismissKhmerSwipeChoices()
        suggestionSpaceBefore = nil
        swipeRetries.edited()
        // A key's own edit means a pending Dictate no longer has the field it picked.
        trackpadSelectionState.pendingDictation = nil
        refreshAutoCapitalization()
        refreshSuggestions()
        noteOwnEditCompleted()
        onEdit?(kind)
        startStagedNeuralRepair()
    }
}