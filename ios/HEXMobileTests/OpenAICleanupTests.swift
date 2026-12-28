import XCTest
@testable import HEX

final class OpenAICleanupTests: XCTestCase {
    func testOffByDefaultAndFourPresetsPlusCustom() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(OpenAICleanup.current(defaults))
        defaults.set(true, forKey: OpenAICleanup.enabledKey)
        let presets = OpenAICleanup.Preset.allCases.filter { $0 != .custom }
        XCTAssertEqual(Set(presets.map(\.prompt)).count, 4)
        for preset in presets {
            defaults.set(preset.rawValue, forKey: OpenAICleanup.presetKey)
            XCTAssertEqual(OpenAICleanup.current(defaults)?.prompt, preset.prompt)
        }
        defaults.set("Custom", forKey: OpenAICleanup.presetKey)
        XCTAssertNil(OpenAICleanup.current(defaults))
        defaults.set("Keep abbreviations", forKey: OpenAICleanup.customKey)
        defaults.set("test-model", forKey: OpenAICleanup.modelKey)
        let config = try XCTUnwrap(OpenAICleanup.current(defaults))
        let request = try config.request("Hello សួស្តី", key: "fixture-credential")
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-credential")
        let data = try XCTUnwrap(request.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["instructions", "input", "model", "store"])
        XCTAssertEqual(body["model"] as? String, "test-model")
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertEqual(body["input"] as? String, "Hello សួស្តី")
        XCTAssertTrue((body["instructions"] as? String)?.contains("Keep abbreviations") == true)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("fixture-credential"))
    }

    func testSuccessFallbackAndRevocation() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: OpenAICleanup.enabledKey)
        let config = try XCTUnwrap(OpenAICleanup.current(defaults))
        let body = Data(#"{"status":"completed","output":[{"type":"reasoning"},{"type":"message","content":[{"type":"output_text","text":" Hello សួស្តី "}]}]}"#.utf8)
        for code in [200, 401, 429, 500] {
            let result = await config.edit("hello", defaults: defaults, credential: { "fixture" }) { request in
                (body, HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
            }
            XCTAssertEqual(result, code == 200 ? "Hello សួស្តី" : nil)
        }
        let timeout = await config.edit("hello", defaults: defaults, credential: { "fixture" }) { _ in
            throw URLError(.timedOut)
        }
        XCTAssertNil(timeout)
        defaults.set(false, forKey: OpenAICleanup.enabledKey)
        let disabled = await config.edit("hello", defaults: defaults, credential: { XCTFail(); return nil }) { _ in
            XCTFail()
            throw URLError(.cancelled)
        }
        XCTAssertNil(disabled)
    }

    func testUnusableResponsesKeepLocalText() {
        for body in ["bad", #"{"status":"completed","output":[]}"#,
                     #"{"status":"incomplete","output":[{"type":"message","content":[{"type":"output_text","text":"partial"}]}]}"#,
                     #"{"status":"completed","output":[{"type":"message","content":[{"type":"refusal"}]}]}"#] {
            XCTAssertNil(OpenAICleanup.output(Data(body.utf8)))
        }
    }
}
