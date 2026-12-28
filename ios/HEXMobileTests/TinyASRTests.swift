#if canImport(HexTinyASR)
import AVFoundation
import XCTest
@testable import HEX

final class TinyASRTests: XCTestCase {
    @MainActor
    func testMicrophoneBuffersProduceWordsBeforeEndOfSpeech() async throws {
        guard let path = ProcessInfo.processInfo.environment["HEX_TINYASR_DIR"] else {
            throw XCTSkip("Supply TinyASR files.")
        }
        let model = try XCTUnwrap(TinyASRTranscriber(language: nil, directory: URL(filePath: path)))
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "term-hex-1", withExtension: "wav"))
        let samples = try StreamingAudioResampler.loadMono16kHz(from: url)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let (chunks, output) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(16))
        let tap = TinyASRMicrophonePreview.tap(output)
        var iterator = chunks.makeAsyncIterator()
        let converter = try StreamingAudioResampler(inputSampleRate: format.sampleRate)
        var firstWordAt: Int?
        for i in stride(from: 0, to: samples.count - 1600, by: 1600) {
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
            buffer.frameLength = 4800
            let input = try XCTUnwrap(buffer.floatChannelData?[0])
            for frame in 0..<4800 { input[frame] = samples[i + frame / 3] }
            tap(buffer, AVAudioTime(sampleTime: AVAudioFramePosition(i * 3), atRate: 48000))
            let chunk = await iterator.next()
            var mono: [Float] = []
            try XCTUnwrap(chunk).withUnsafeBufferPointer { source in
                try converter.append(floats: source) { mono.append(contentsOf: $0) }
            }
            let words = try await model.preview(mono)
            if !words.isEmpty && firstWordAt == nil { firstWordAt = i + 1600 }
        }
        XCTAssertLessThan(try XCTUnwrap(firstWordAt), samples.count)
        output.finish()
    }

    func testGrowingRecordingAndKeyboardPreview() async throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let input = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "term-hex-1", withExtension: "wav"))
        let audio = try StreamingAudioResampler.loadMono16kHz(from: input)
        let pcm = audio.map { Int16(clamping: Int($0 * 32768)).littleEndian }
        let data = pcm.withUnsafeBytes { Data($0) }
        // An unfinished RIFF file with padding before its data chunk.
        try Data("RIFF0000WAVEJUNK".utf8).write(to: url)
        let reader = try TinyASRRecordingPreview(url: url)
        let initial = try await reader.nextSamples()
        XCTAssertTrue(initial.isEmpty)
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: Data([1, 0, 0, 0, 1, 0]) + Data("data0000".utf8))
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["HEX_TINYASR_DIR"] ?? "")
        var samples: [Float] = []
        for chunk in [data.prefix(3200), data.dropFirst(3200)] {
            try file.write(contentsOf: chunk)
            while true {
                let part = try await reader.nextSamples()
                if part.isEmpty { break }
                samples += part
            }
        }
        XCTAssertEqual(samples.count, pcm.count)
        XCTAssertTrue(zip(samples, pcm).allSatisfy { $0 == Float($1) / 32768 })
        if !path.isEmpty {
            let model = try XCTUnwrap(TinyASRTranscriber(language: nil, directory: URL(filePath: path)))
            var words = ""
            for i in stride(from: 0, to: samples.count, by: 3200) {
                words = try await model.preview(Array(samples[i..<min(i + 3200, samples.count)]))
            }
            XCTAssertFalse(words.isEmpty)
        }
        let snapshot = KeyboardSnapshot(state: .recording, heartbeat: 10, expiresAt: 60,
                                        jobID: "test", preview: "Hello សួស្តី")
        let decoded = try JSONDecoder().decode(KeyboardSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertEqual(decoded.preview, snapshot.preview)
        XCTAssertFalse(decoded.hasDeliverableResult(at: 11))
    }

    func testLanguageSelection() {
        let suite = "TinyASRTests-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = LanguageSettings(defaults: defaults)
        settings.supportedDictationLanguages = ["en-US"]
        settings.keyboardLanguages = [.english, .khmer]
        settings.dictationFollowsKeyboard = true
        settings.currentKeyboardLanguage = .khmer
        XCTAssertNil(settings.tinyASRCandidate)
        settings.tinyASRReady = true
        XCTAssertEqual(settings.keyboardDictationLanguage(), "km-KH")
        XCTAssertNotNil(settings.tinyASRCandidate)
        settings.currentKeyboardLanguage = .english
        XCTAssertNotNil(settings.tinyASRCandidate)
        settings.dictationLanguage = "fr-FR"
        XCTAssertNil(settings.tinyASRCandidate)
        settings.tinyASRReady = false
        XCTAssertEqual(settings.supportedDictationLanguages, ["en-US"])
    }

    func testRejectsTruncationAndWrongDigest() {
        let file = TinyASRFiles.Artifact(name: "test", bytes: 1, digest: "bad")
        XCTAssertThrowsError(try file.verified(Data()))
        XCTAssertThrowsError(try file.verified(Data([1])))
    }

    func testBilingualModelOnRecordedSpeech() async throws {
        guard let path = ProcessInfo.processInfo.environment["HEX_TINYASR_DIR"],
              let khmer = ProcessInfo.processInfo.environment["HEX_TINYASR_KHMER_WAV"] else {
            throw XCTSkip("Set HEX_TINYASR_DIR and HEX_TINYASR_KHMER_WAV for offline inference.")
        }
        let english = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "term-hex-1", withExtension: "wav"))
        let model = try XCTUnwrap(TinyASRTranscriber(language: nil, directory: URL(filePath: path)))
        try await model.prepare { _ in }
        let text = try await model.transcribe(URL(filePath: khmer))
        let language = await model.lastTranscriptLanguage
        XCTAssertEqual(language, "km-KH")
        XCTAssertTrue(text.unicodeScalars.contains { (0x1780...0x17ff).contains($0.value) })
        let second = try await model.transcribe(english)
        let secondLanguage = await model.lastTranscriptLanguage
        XCTAssertEqual(secondLanguage, "en-US")
        XCTAssertTrue(second.localizedCaseInsensitiveContains("dictate"))

        let en = try StreamingAudioResampler.loadMono16kHz(from: english)
        let km = try StreamingAudioResampler.loadMono16kHz(from: URL(filePath: khmer))
        let mixed = URL.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: mixed) }
        for (id, samples) in [("en-US", en + km + en), ("km-KH", km + en + km)] {
            try write(samples, to: mixed)
            let bilingual = try XCTUnwrap(TinyASRTranscriber(language: id, directory: URL(filePath: path)))
            try await bilingual.load()
            let result = try await bilingual.transcribe(mixed)
            let parts = result.lowercased().components(separatedBy: "dictate")
            XCTAssertEqual(parts.count, id == "en-US" ? 3 : 2)
            for part in id == "en-US" ? Array(parts.dropFirst().prefix(1)) : parts {
                XCTAssertTrue(part.unicodeScalars.contains { (0x1780...0x17ff).contains($0.value) })
            }
        }
    }

    @MainActor
    func testLiveBilingualWordsBeforeStopAndFinalReuse() async throws {
        guard let path = ProcessInfo.processInfo.environment["HEX_TINYASR_DIR"],
              let khmer = ProcessInfo.processInfo.environment["HEX_TINYASR_KHMER_WAV"] else {
            throw XCTSkip("Supply TinyASR files and Khmer recording.")
        }
        let english = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "term-hex-1", withExtension: "wav"))
        let model = try XCTUnwrap(TinyASRTranscriber(language: nil, directory: URL(filePath: path)))
        let live = try XCTUnwrap(TinyASRLiveSource(sampleRate: 48_000, transcriber: model))
        var updates = [String]()
        live.onUpdate = { updates.append($0.text) }
        live.onFailure = { XCTFail($0) }
        let en = try StreamingAudioResampler.loadMono16kHz(from: english)
        let km = try StreamingAudioResampler.loadMono16kHz(from: URL(filePath: khmer))
        let audio = en + km + en
        for start in stride(from: 0, to: audio.count, by: 1600) {
            let chunk = audio[start..<min(start + 1600, audio.count)].flatMap {
                Array(repeating: Int16(clamping: Int($0 * 32768)), count: 3)
            }
            live.append(chunk.withUnsafeBytes { Data($0) })
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertGreaterThan(updates.count, 3)
        XCTAssertTrue(updates.contains { $0.localizedCaseInsensitiveContains("dictate") })
        XCTAssertTrue(updates.contains {
            $0.unicodeScalars.contains { (0x1780...0x17ff).contains($0.value) }
                && $0.localizedCaseInsensitiveContains("dictate")
        })
        live.stop()
        let count = updates.count
        let final = try await model.transcribe(english)
        XCTAssertTrue(final.localizedCaseInsensitiveContains("dictate"))
        XCTAssertEqual(updates.count, count)
    }

    private func write(_ samples: [Float], to url: URL) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let frames = AVAudioFrameCount(samples.count)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        buffer.floatChannelData![0].update(from: samples, count: samples.count)
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
    }
}
#endif
