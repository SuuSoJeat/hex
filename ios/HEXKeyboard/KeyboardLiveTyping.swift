import Combine
import Foundation

/// Type as I speak in the keyboard: follows the live words (`LiveDictationText`) into the
/// field through `LiveFieldTyping` while the switch was on as the dictation started (never
/// with Translate what I say on), hands the draft over for an in-place final edit,
/// and removes it on cancellation. Once Finish is requested, the draft stays
/// visible even if the final pass fails.
@MainActor
final class KeyboardLiveTyping {
    private let target: KeyboardTextTarget
    private var typing: LiveFieldTyping?
    /// The dictation being followed (`LiveDictationText.dictation`), typed into or declined.
    private var dictation = 0
    private var subscription: AnyCancellable?
    /// False while the full keyboard waits to put a two-thumb Dictate's words over its range.
    var mayType: () -> Bool = { true }

    /// Whether it would type a dictation starting now: not over a two-thumb Dictate's range,
    /// and in a field `LiveFieldTyping` types in.
    var takesTyping: Bool { mayType() && LiveFieldTyping.types(in: target) }
    /// The field changed under the keys: they read it afresh.
    var didEdit: () -> Void = {}
    /// The words that went out with a send, as heard and as typed, after the field before them.
    struct Sent {
        let heard: String
        let typed: String
        let before: String?
    }

    /// The field just read empty with the words in it: hold the audio from here.
    var willSend: () -> Void = {}
    /// `sendConfirmation` later: still empty, a send (start afresh from the held audio), or nil
    /// when the field shows the words again (a host reporting late; the audio goes on as before).
    var didSettleSend: (Sent?) -> Void = { _ in }
    /// How long the field must stay empty to be a send: a host that reports late shows the
    /// words again well within it.
    static let sendConfirmation: TimeInterval = 0.3
    private var finishing = false
    private var heard = ""
    private(set) var confirming = false
    private var pendingSendWork: DispatchWorkItem?

    init(target: KeyboardTextTarget) {
        self.target = target
    }

    func attach(_ text: LiveDictationText) {
        subscription = text.$transcript.sink { [weak self, weak text] transcript in
            guard let self, let text else { return }
            self.follow(transcript, in: text)
        }
    }

    private func follow(_ transcript: LiveTranscript?, in text: LiveDictationText) {
        guard let transcript else {
            if finishing {
                // A failed final pass or lost heartbeat must not erase accepted words.
                finishing = false
                typing = nil
                abortPendingSendConfirmation()
            } else {
                cancel()
            }
            return
        }
        if typing == nil {
            guard text.typesIntoField, dictation != text.dictation, !transcript.isEmpty else { return }
            dictation = text.dictation
            guard mayType() else { text.fallBackToPreview(); return }
            guard let started = LiveFieldTyping(target: target) else {
                text.fallBackToPreview()
                KeyboardProbeLog.shared.write("live: not typing in this field")
                return
            }
            typing = started
        }
        guard let typing, !typing.stopped, !confirming, !checkSent() else { return }
        heard = transcript.text
        typing.show(transcript.text)
        if typing.stopped {
            text.fallBackToPreview()
            KeyboardProbeLog.shared.write("live: the field changed, stopped typing")
        }
        didEdit()
    }

    func requestFinish() {
        finishing = true
    }

    /// The app changed the field: emptied while it ended with the words, they were sent. They
    /// stay sent (nothing is taken back or inserted again) and the dictation starts afresh from
    /// the audio after the moment the field first read empty.
    @discardableResult
    func checkSent() -> Bool {
        guard !confirming, let typing, typing.wasSent else { return false }
        confirming = true
        willSend()
        let work = DispatchWorkItem { [weak self] in self?.settleSend() }
        pendingSendWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.sendConfirmation, execute: work)
        return true
    }

    private func abortPendingSendConfirmation() {
        pendingSendWork?.cancel()
        pendingSendWork = nil
        if confirming {
            confirming = false
            didSettleSend(nil)
        }
    }

    private func settleSend() {
        pendingSendWork = nil
        guard confirming else { return }
        confirming = false
        guard let typing, typing.wasSent else {
            didSettleSend(nil)
            return
        }
        self.typing = nil
        KeyboardProbeLog.shared.write("live: the field was emptied with the words in it (a send): starting afresh")
        didSettleSend(Sent(heard: heard, typed: typing.typed, before: typing.base))
        didEdit()
    }

    /// Detach before editing so synchronous proxy callbacks cannot turn our
    /// own final revision into a Send or a cancellation.
    func handOver() -> LiveFieldTyping? {
        finishing = false
        abortPendingSendConfirmation()
        let draft = typing ?? resumeLeftover()
        typing = nil
        return draft?.canFinish == true ? draft : nil
    }

    /// The words an earlier keyboard left when it hid (`LiveDictationSettings.leftover`), for
    /// the held text that replaces them, within the time it is offered.
    private func resumeLeftover() -> LiveFieldTyping? {
        let settings = LiveDictationSettings()
        guard let left = settings.leftover else { return nil }
        settings.leftover = nil
        guard Date().timeIntervalSince1970 - left.at < KeyboardSnapshot.resultOfferWindow else { return nil }
        let resumed = LiveFieldTyping(resuming: left.text, in: target)
        KeyboardProbeLog.shared.write("live: words left by a hidden keyboard \(resumed == nil ? "no longer in the field" : "replaced")")
        return resumed
    }

    /// The keyboard hides mid-dictation: the words come out where the app still takes edits, and
    /// are noted for the held text to replace where it doesn't (one gone to the background).
    func keyboardWillHide() {
        let candidate: String? = if let typing, !typing.stopped, !typing.typed.isEmpty {
            typing.typed
        } else {
            nil
        }
        if finishing, let candidate {
            // Preserve the accepted text while the keyboard is hidden. A later
            // delivery can replace it only after checking the field suffix.
            LiveDictationSettings().leftover = (candidate, Date().timeIntervalSince1970)
            typing = nil
            finishing = false
            abortPendingSendConfirmation()
            return
        }
        let removed = cancelAndReportRemoved()
        guard let candidate else { return }
        // Only record `leftover` when the host could not take `deleteBackward()` as it went
        // to the background (either `takeBack()` failed or the proxy still ends with `candidate`).
        let stillInField: Bool = {
            guard removed else { return true }
            guard let current = target.documentContextBeforeInput else { return true }
            let plainCurrent = SmartPunctuation.plain(current)
            let plainCandidate = SmartPunctuation.plain(candidate)
            return plainCurrent.hasSuffix(plainCandidate)
                || (!plainCurrent.isEmpty && plainCandidate.hasSuffix(plainCurrent))
        }()
        if stillInField {
            LiveDictationSettings().leftover = (candidate, Date().timeIntervalSince1970)
        } else if LiveDictationSettings().leftover != nil {
            LiveDictationSettings().leftover = nil
        }
    }

    /// Cancelled, failed, nothing heard, or the keyboard hiding: the live words come out.
    func cancel() {
        finishing = false
        _ = cancelAndReportRemoved()
    }

    @discardableResult
    private func cancelAndReportRemoved() -> Bool {
        abortPendingSendConfirmation()
        guard let typing else { return true }
        self.typing = nil
        let typed = !typing.typed.isEmpty
        if typing.takeBack() {
            if typed { didEdit() }
            return true
        } else {
            KeyboardProbeLog.shared.write("live: field changed, typed words left as they are")
            return false
        }
    }
}
