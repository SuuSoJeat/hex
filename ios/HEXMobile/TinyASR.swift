#if canImport(HexTinyASR)
import Foundation
import SwiftUI

extension TinyASRTranscriber: LocalTranscribing {
    var languageName: String { String(localized: "Khmer and English") }

    func prepare(progressHandler: @escaping @Sendable (ModelPreparationProgress) -> Void) async throws {
        progressHandler(.init(fractionCompleted: 0.5, detail: String(localized: "Loading TinyASR")))
        try load()
    }
}

private extension TinyASRFiles.Artifact {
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

private extension TinyASRFiles {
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
    private(set) var installed: Bool

    private init() {
        let files = FileManager.default
        let legacy = URL.applicationSupportDirectory.appending(path: "models/tinyasr-en-km")
        if files.fileExists(atPath: legacy.path) {
            try? files.createDirectory(at: SpeechModelStore.root, withIntermediateDirectories: true)
            try? files.moveItem(at: legacy, to: TinyASRFiles.directory)
        }
        installed = [TinyASRFiles.speech, TinyASRFiles.vad].allSatisfy { files.fileExists(atPath: $0.url.path) }
        publish()
    }

    private func publish() {
        let settings = LanguageSettings()
        settings.tinyASRReady = active
        if active { settings.clearKeyboardNeedsHex() }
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
                publish()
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
            publish()
            DictationController.shared.tinyASRChanged()
        }
    }

    func loadFailed() {
        failed = true
        publish()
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
            detail: String(localized: "Mix Khmer and English in one dictation in Hex or the keyboard. Downloads 32 MB on Wi-Fi."),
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

#endif
