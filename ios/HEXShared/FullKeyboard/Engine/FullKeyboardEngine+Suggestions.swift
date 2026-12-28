import UIKit

@MainActor
extension FullKeyboardEngine {
    /// `neuralReady`: the typing model's odds for this boundary just arrived
    /// (`neuralBoundaryReady`). The strip keeps what it shows until the search that reads
    /// them is done, rather than borrowing the empty left slot first and flickering.
    func refreshSuggestions(neuralReady: Bool = false) {
        if batchDepth > 0 {
            needsBatchedSuggestionRefresh = true
            return
        }
        suggestionWorker.invalidate()
        let keycapsChanged = updateKhmerCoengContext()
        if pendingKhmerSwipeChoices != nil, !khmerSwipeChoicesAreCurrent { dismissKhmerSwipeChoices() }
        syncLearning()
        if layout.language == .khmer {
            stripState.clear(contextPrefix: nil, layoutRevision: layoutRevision, language: autocorrect.language)
            loadKhmerAutocompleteIfNeeded()
            let next: [KeyboardSuggestion]
            if let swipeSuggestions {
                next = displayed(swipeSuggestions)
            } else {
                // System text replacements take precedence over Khmer dictionary choices.
                let usual = autocorrect.suggestions(
                    beforeInput: stripBefore, field: field, autocorrectionType: target.autocorrectionType
                )
                next = displayed(offeringRevert(usual.isEmpty ? khmerSuggestionChoices() : usual))
            }
            khmerStripCaret = next.isEmpty ? nil : khmerPredictionCaret(before: typingContext)
            publishSuggestions(next)
            if keycapsChanged { onChange?() }
            return
        }
        khmerStripCaret = nil
        if let swipeSuggestions {
            if !isSwiping { syncTypingLM(before: swipeLeftContext) }
            stripState.clear(contextPrefix: nil, layoutRevision: layoutRevision, language: autocorrect.language)
            publishSuggestions(displayed(swipeSuggestions))
            return
        }
        autocorrect.decoderTaps = currentTokenTaps
        let before = stripBefore
        syncTypingLM(before: before)
        let field = field
        let type = target.autocorrectionType
        let capitalizes = AutoCapitalization.shouldCapitalize(
            mode: autoCapitalizationMode, before: before, hasText: target.hasText, language: layout.language
        )
        let token = AutocorrectEngine.currentToken(in: before)
        // No lexical search at boundaries or in non-word fields. Commit always reads its
        // own current buffer, independently of this queued presentation work.
        guard field.takesWords, type != .no, let token,
              autocorrect.decoder != nil || letterOdds != nil || autocorrect.partner?.decoder != nil else {
            finishSuggestions(before: before, field: field, type: type, capitalizes: capitalizes)
            return
        }
        let mine = autocorrect.suggestionSearch(token: token, before: before, predictionModel: letterOdds)
        let partner = autocorrect.workingPartner
        let theirs = partner?.suggestionSearch(token: token, before: before, predictionModel: partner?.decoder?.model)
        let model = letterOdds
        let prefix = model?.encode(token.lowercased())
        let layoutRevision = layoutRevision
        // Keep slots 1–2 visually stable while the background search runs; stale tail taps are
        // rejected via `stripState` until `finishSuggestions` publishes the current buffer's results.
        if !neuralReady && suggestionWorker.execution != .immediate {
            let tail = stripState.carriedTail(
                before: before, token: token, current: suggestions,
                layoutRevision: layoutRevision, language: autocorrect.language, display: displayed
            )
            let literal = KeyboardSuggestion(displayText: "“\(token)”", replacement: token, kind: .keepLiteral)
            publishSuggestions(displayed(offeringRevert([literal] + tail)))
        }
        let needsMass = prefix != nil && continuationCache?.prefix != prefix
        suggestionWorker.submit({
            let started = DispatchTime.now().uptimeNanoseconds
            let results = (mine.run(), theirs?.run())
            let mass: [Double]?? = needsMass ? .some(prefix.flatMap { model?.continuations(after: $0) }) : nil
            return (results, mass, Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000))
        }, completion: { [weak self] result in
            guard let self, self.stripBefore == before, self.layoutRevision == layoutRevision,
                  self.letterOdds === model, self.autocorrect.workingPartner === partner else { return }
            self.stripDecodeUs = result.2
            if let prefix, let computed = result.1 { self.continuationCache = (prefix, computed) }
            self.autocorrect.preparedSuggestions = result.0.0
            partner?.preparedSuggestions = result.0.1
            defer {
                self.autocorrect.preparedSuggestions = nil
                partner?.preparedSuggestions = nil
            }
            self.finishSuggestions(before: before, field: field, type: type, capitalizes: capitalizes)
        })
    }

    private func finishSuggestions(before: String?, field: KeyboardFieldKind, type: UITextAutocorrectionType?, capitalizes: Bool) {
        stripState.recordFresh(before: before, layoutRevision: layoutRevision, language: autocorrect.language)
        publishSuggestions(displayed(offeringRevert(autocorrect.suggestions(
            beforeInput: before, field: field, autocorrectionType: type,
            predictionModel: letterOdds, capitalizesNext: capitalizes
        ))))
    }

    private func publishSuggestions(_ next: [KeyboardSuggestion]) {
        guard next != suggestions else { return }
        suggestions = next
        typingLog?.suggestionsChanged(next)
        onChange?()
    }

    func primeWordStarts() {
        continuationWorker.invalidate()
        guard let model = letterOdds else { return }
        continuationWorker.submit({ model.continuations(after: []) }, completion: { [weak self] mass in
            guard let self, self.letterOdds === model else { return }
            self.wordStartMass = .some(mass)
        })
    }

    func acceptSuggestion(_ suggestion: KeyboardSuggestion) {
        guard khmerDeleteRecovery == nil else { return }
        if acceptKhmerSuggestion(suggestion) { return }
        // `typeHeldSpace` asks `spacePending`, so the record stays until the pick's own insert
        // replaces it; every delete below counts the token in the host's text (`textBefore`).
        typeHeldSpace(before: suggestion)
        // A queued tap on a prediction must not replace a word started in the meantime.
        if suggestion.kind == .nextWord,
           AutocorrectEngine.currentToken(in: typingContext) != nil
            || typingContext.map({ !($0.isEmpty || $0.last == " " || $0.last!.isNewline) }) == true
            || !suggestions.contains(suggestion) { return }
        if stripState.rejects(suggestion) || keepTypedWord(suggestion) { return }
        // The strip shows a swipe's readings: mid-swipe they're only shown, after it one
        // takes the swiped word's place.
        if isSwiping { return }
        if suggestion.kind == .swiped {
            if layout.language == .khmer, !suggestions.contains(suggestion) { return }
            replaceSwipedWord(with: suggestion.replacement)
            return
        }
        if reapplyRetroactiveRepairIfNeeded(suggestion) {
            return
        }
        if suggestion.kind == .revert {
            revertCorrection()
            return
        }
        if suggestion.kind == .emoji { return acceptEmoji(suggestion) }
        // What the suggestion takes the place of: the word being typed, or a text
        // replacement's shortcut, which may hold digits or punctuation ("ad2").
        let before = textBefore
        let replacing = autocorrect.textReplacement(before: before)?.typed ?? AutocorrectEngine.currentToken(in: before)
        if let log = typingLog {
            let token = replacing ?? ""
            log.edit("suggestion", [
                TypingLogField("slot", suggestions.firstIndex(of: suggestion).map { .int($0) } ?? .null),
                TypingLogField("text", .string(suggestion.displayText)),
                TypingLogField("deleted", .string(token)),
                TypingLogField("inserted", .string(suggestion.replacement + " ")),
                TypingLogField("candidates", TypingLogger.candidates(suggestions)),
            ])
        }
        if let journal = learning {
            let token = replacing
            if let token, !token.isEmpty, token != suggestion.replacement {
                journal.record(.picked, typed: token, final: suggestion.replacement, language: autocorrect.language.rawValue)
            } else {
                journal.didFinish(word: token, language: autocorrect.language.rawValue)
                // Tapping what you typed over the autocorrection space would apply turns it down.
                if suggestion.kind == .keepLiteral, let token,
                   let autoFix = suggestions.first(where: \.willAutoReplace) {
                    let language = (autocorrect.lastFixLanguage ?? autocorrect.language).rawValue
                    journal.record(.keptTyped, typed: autoFix.replacement, final: token, language: language)
                }
            }
        }
        if let token = replacing {
            adaptiveLearning?.picked(
                token: token, replacement: suggestion.replacement,
                overCorrection: suggestion.kind == .keepLiteral && suggestions.contains(where: \.willAutoReplace),
                before: typingContext
            )
            if layout.language == .khmer {
                guard let before, removeKhmerSuffix(token, from: before) != nil else { return refreshSuggestions() }
                forgetTypingContext()
            } else {
                rememberShadowDelete(before: before, count: token.count)
                withOwnEdit {
                    for _ in 0..<token.count {
                        target.deleteBackward()
                    }
                }
            }
            if suggestion.kind == .keepLiteral {
                autocorrect.suppressAndKeep(token)
            }
        }
        insertPicked(suggestion.replacement)
    }
}
