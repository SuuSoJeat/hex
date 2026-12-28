#if canImport(HexTinyASR)
import CryptoKit
import Foundation
import HexTinyASR
import SwiftUI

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

        func install() async throws {
            if (try? read()) != nil { return }
            let revision = "7a22af6ecb5b28aab96afb92be6b528b079a4d7d"
            let remote = URL(string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/\(revision)/models/\(name)")!
            var request = URLRequest(url: remote)
            request.allowsCellularAccess = false
            let (temp, response) = try await URLSession.shared.download(for: request)
            defer { try? FileManager.default.removeItem(at: temp) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let data = try verified(Data(contentsOf: temp, options: .mappedIfSafe))
            try Task.checkCancellation()
            try data.write(to: url, options: .atomic)
        }
    }

    static let directory = URL.applicationSupportDirectory.appending(path: "models/tinyasr-en-km")
    static let speech = Artifact(name: "en-km.tzf.gz", bytes: 30_127_841,
        digest: "3c967ecf85208ef859f8610084df306b844f01a82f072aeda1413f960774d590")
    static let vad = Artifact(name: "silero_vad.onnx.gz", bytes: 1_936_861,
        digest: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13")

    static func install() async throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try await speech.install()
        try Task.checkCancellation()
        try await vad.install()
    }
}

@MainActor @Observable
final class TinyASRDownload {
    static let shared = TinyASRDownload()
    private(set) var enabled = UserDefaults.standard.bool(forKey: "tinyASR.enabled")
    private(set) var failed = false
    private(set) var task: Task<Void, Never>?
    private(set) var installed = [TinyASRFiles.speech, TinyASRFiles.vad].allSatisfy {
        FileManager.default.fileExists(atPath: $0.url.path)
    }

    var hasFiles: Bool {
        installed || FileManager.default.fileExists(atPath: TinyASRFiles.directory.path)
    }

    var active: Bool { enabled && installed && !failed && task == nil }

    func start() {
        guard enabled, task == nil else { return }
        failed = false
        task = Task {
            do {
                try await TinyASRFiles.install()
                try Task.checkCancellation()
                installed = true
                task = nil
                DictationController.shared.tinyASRChanged()
            } catch {
                guard !Task.isCancelled else { return }
                task = nil
                failed = true
            }
        }
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        UserDefaults.standard.set(value, forKey: "tinyASR.enabled")
        if value {
            start()
        } else {
            task?.cancel()
            task = nil
            failed = false
            DictationController.shared.tinyASRChanged()
        }
    }

    func loadFailed() {
        failed = true
    }

    func remove() {
        setEnabled(false)
        do {
            try FileManager.default.removeItem(at: TinyASRFiles.directory)
            installed = false
        } catch {
            failed = true
        }
    }
}

struct TinyASRRow: View {
    private let download = TinyASRDownload.shared

    var body: some View {
        SettingsToggleRow(
            title: "TinyASR",
            detail: String(localized: "Dictate in Khmer or English in Hex and warm keyboard sessions. Automatic recognizes both. Downloads 32 MB on Wi-Fi."),
            isOn: Binding(get: { download.enabled }, set: { download.setEnabled($0) })
        )
        if download.task != nil {
            ProgressView("Downloading TinyASR…")
        } else if download.failed && download.enabled {
            Text("TinyASR isn’t ready. Check your Wi-Fi connection and try again.")
            Button("Retry TinyASR") { download.start() }
        } else if download.hasFiles {
            if download.failed { Text("Couldn’t remove TinyASR.") }
            Button("Remove TinyASR", role: .destructive) { download.remove() }
        }
    }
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
        guard let loaded else { throw ParakeetTranscriber.TranscriberError.notPrepared }
        pointer = loaded
    }

    deinit { hex_asr_free(pointer) }
}

actor TinyASRTranscriber: LocalTranscribing {
    nonisolated let engine: DictationEngine = .tinyASR
    let languageIdentifier: String
    nonisolated let mode: UInt8
    private let directory: URL
    private var model: TinyASRHandle?
    private(set) var lastTranscriptLanguage: String?

    init?(language: String?, directory: URL = TinyASRFiles.directory) {
        self.directory = directory
        switch language.flatMap({ Locale(identifier: $0).language.languageCode?.identifier }) {
        case nil: mode = 0
        case "km": mode = 1
        case "en": mode = 2
        default: return nil
        }
        languageIdentifier = language ?? "en-US"
    }

    var languageName: String {
        mode == 0 ? String(localized: "Khmer and English") : SpeechLanguagePicker.displayName(for: languageIdentifier)
    }

    func prepare(progressHandler: @escaping @Sendable (ModelPreparationProgress) -> Void) async throws {
        try Task.checkCancellation()
        progressHandler(.init(fractionCompleted: 0.5, detail: String(localized: "Loading TinyASR")))
        model = try TinyASRHandle(directory: directory)
        try Task.checkCancellation()
    }

    func transcribe(_ audioURL: URL) async throws -> String {
        guard let model else { throw ParakeetTranscriber.TranscriberError.notPrepared }
        lastTranscriptLanguage = nil
        let samples = try StreamingAudioResampler.loadMono16kHz(from: audioURL)
        try Task.checkCancellation()
        guard !samples.isEmpty else { throw ParakeetTranscriber.TranscriberError.emptyTranscript }
        var detected: UInt8 = 0
        guard let result = hex_asr_decode(model.pointer, samples, samples.count, mode, &detected)
        else { throw ParakeetTranscriber.TranscriberError.notPrepared }
        defer { hex_asr_text_free(result) }
        try Task.checkCancellation()
        let text = String(cString: result).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ParakeetTranscriber.TranscriberError.emptyTranscript }
        if mode == 0 { lastTranscriptLanguage = detected == 1 ? "km-KH" : "en-US" }
        return text
    }
}
#endif
