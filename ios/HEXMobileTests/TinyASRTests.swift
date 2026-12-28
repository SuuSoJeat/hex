#if canImport(HexTinyASR)
import XCTest
@testable import HEX

final class TinyASRTests: XCTestCase {
    func testLanguageSelection() {
        XCTAssertEqual(TinyASRTranscriber(language: nil)?.mode, 0)
        XCTAssertEqual(TinyASRTranscriber(language: "km-KH")?.mode, 1)
        XCTAssertEqual(TinyASRTranscriber(language: "en-GB")?.mode, 2)
        XCTAssertNil(TinyASRTranscriber(language: "fr-FR"))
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

        let fixed = try XCTUnwrap(TinyASRTranscriber(language: "km-KH", directory: URL(filePath: path)))
        try await fixed.prepare { _ in }
        let khmerOnly = try await fixed.transcribe(URL(filePath: khmer))
        XCTAssertTrue(khmerOnly.unicodeScalars.contains { (0x1780...0x17ff).contains($0.value) })
    }
}
#endif
