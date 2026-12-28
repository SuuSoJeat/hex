#if canImport(HexTinyASR)
import CryptoKit
import Foundation
import HexTinyASR


nonisolated enum TinyASRFiles {
    struct Artifact: Sendable {
        let name: String
        let bytes: Int
        let digest: String

        var url: URL { directory.appendingPathComponent(name) }

        func verified(_ data: Data) throws -> Data {
            guard data.count == bytes,
                  SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest
            else { throw CocoaError(.fileReadCorruptFile) }
            return data
        }

        func read(in folder: URL = directory) throws -> Data {
            try verified(Data(contentsOf: folder.appendingPathComponent(name), options: .mappedIfSafe))
        }

    }

    static let directory = SpeechModelStore.root.appending(path: "tinyasr-en-km")
    static let speech = Artifact(name: "en-km.tzf.gz", bytes: 30_127_841,
        digest: "3c967ecf85208ef859f8610084df306b844f01a82f072aeda1413f960774d590")
    static let vad = Artifact(name: "silero_vad.onnx.gz", bytes: 1_936_861,
        digest: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13")

}

// Only this actor accesses the owning handle. The C API copies its input.
private final class TinyASRHandle {
    let pointer: OpaquePointer

    init(directory: URL) throws {
        let speech = try TinyASRFiles.speech.read(in: directory)
        let vad = try TinyASRFiles.vad.read(in: directory)
        let loaded = speech.withUnsafeBytes { a in
            vad.withUnsafeBytes { v in
                hex_asr_load(a.bindMemory(to: UInt8.self).baseAddress, a.count,
                             v.bindMemory(to: UInt8.self).baseAddress, v.count)
            }
        }
        guard let loaded else { throw TinyASRError.notPrepared }
        pointer = loaded
    }

    var stream: OpaquePointer?

    func endStream() {
        if let stream { hex_asr_stream_free(stream) }
        stream = nil
    }

    deinit {
        endStream()
        hex_asr_free(pointer)
    }
}

enum TinyASRError: HexDescribedError, NoSpeechError {
    case notPrepared, emptyTranscript
    var meansNoSpeech: Bool { self == .emptyTranscript }
    var errorDescription: String? {
        meansNoSpeech ? String(localized: "No speech heard.") : String(localized: "Open Hex to prepare TinyASR.")
    }
}

actor TinyASRTranscriber {
    nonisolated let engine: DictationEngine = .tinyASR
    let languageIdentifier: String
    private let directory: URL
    private var model: TinyASRHandle?
    private(set) var lastTranscriptLanguage: String?

    init?(language: String?, directory: URL = TinyASRFiles.directory) {
        self.directory = directory
        if let language, !["en", "km"].contains(Locale(identifier: language).language.languageCode?.identifier ?? "") {
            return nil
        }
        languageIdentifier = language ?? "en-US"
    }

    func load() throws {
        try Task.checkCancellation()
        if model == nil { model = try TinyASRHandle(directory: directory) }
        try Task.checkCancellation()
    }

    func resetPreview() { model?.endStream() }

    func preview(_ samples: [Float]) throws -> String {
        try load()
        guard let model, !samples.isEmpty else { throw TinyASRError.notPrepared }
        if model.stream == nil { model.stream = hex_asr_stream_new(model.pointer) }
        guard let stream = model.stream,
              let result = hex_asr_stream_push(stream, samples, samples.count)
        else { throw TinyASRError.notPrepared }
        defer { hex_asr_text_free(result) }
        return String(cString: result)
    }

    func transcribe(_ audioURL: URL) async throws -> String {
        guard let model else { throw TinyASRError.notPrepared }
        model.endStream()
        lastTranscriptLanguage = nil
        let samples = try StreamingAudioResampler.loadMono16kHz(from: audioURL)
        try Task.checkCancellation()
        guard !samples.isEmpty else { throw TinyASRError.emptyTranscript }
        var detected: UInt8 = 0
        guard let result = hex_asr_decode(model.pointer, samples, samples.count, &detected)
        else { throw TinyASRError.notPrepared }
        defer { hex_asr_text_free(result) }
        try Task.checkCancellation()
        let text = String(cString: result).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw TinyASRError.emptyTranscript }
        lastTranscriptLanguage = detected == 1 ? "km-KH" : "en-US"
        return text
    }
}

/// One preview per capture. Only one push can be running. The WAV writer
/// remains independent if a slow preview has to give up.
@MainActor
final class TinyASRLiveSource: LiveTranscriptSource {
    let transcriber: TinyASRTranscriber
    var onUpdate: ((LiveTranscript) -> Void)?
    var onFailure: ((String) -> Void)?
    private let resampler: StreamingAudioResampler
    private var pending: [Float] = []
    private var reading: Task<Void, Never>?
    private var stopped = false
    private var shown = ""

    init?(sampleRate: Double, transcriber: TinyASRTranscriber) {
        guard let resampler = try? StreamingAudioResampler(inputSampleRate: sampleRate) else { return nil }
        self.resampler = resampler
        self.transcriber = transcriber
    }

    func append(_ pcm: Data) {
        guard !stopped, !pcm.isEmpty else { return }
        do {
            try resampler.append(pcm16: pcm) { chunk in
                pending.append(contentsOf: chunk.lazy.map { Float($0) / 32_768 })
            }
        } catch {
            fail("TinyASR resampling failed")
            return
        }
        // A delayed first load must not permanently disable the preview.
        // Drop only stale preview samples. The independent WAV remains complete.
        if pending.count > 4 * 16_000 { pending = Array(pending.suffix(2 * 16_000)) }
        pushIfReady()
    }

    private func pushIfReady() {
        guard !stopped, reading == nil, pending.count >= 1_600 else { return }
        let samples = pending
        pending = []
        reading = Task { [weak self, transcriber] in
            do {
                let text = try await transcriber.preview(samples)
                guard let self, !self.stopped else { return }
                self.reading = nil
                if !text.isEmpty, text != self.shown {
                    self.shown = text
                    self.onUpdate?(ParakeetLiveWords.transcript(text))
                }
                self.pushIfReady()
            } catch {
                self?.fail("TinyASR preview unavailable")
            }
        }
    }

    private func fail(_ message: String) {
        let failure = onFailure
        stop()
        failure?(message)
    }

    func stop() {
        stopped = true
        reading?.cancel()
        reading = nil
        pending = []
        onUpdate = nil
        onFailure = nil
    }
}
#endif
