import XCTest
@testable import AIStatsBarCore

final class CodexBarImportServiceTests: XCTestCase {
    func testReadsSupportedKeysWithoutTheApp() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("codexbar-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let service = CodexBarImportService(configURL: url)
        XCTAssertFalse(service.hasConfig)
        XCTAssertTrue(service.candidates().isEmpty)

        let json = """
        {"version":1,"providers":[
          {"id":"zai","apiKey":" key-1 ","region":"bigmodel-cn"},
          {"id":"deepseek","apiKey":"key-2"},
          {"id":"openrouter","apiKey":""},
          {"id":"cursor","apiKey":"key-3"},
          {"id":"codex"}
        ]}
        """
        try Data(json.utf8).write(to: url)
        XCTAssertTrue(service.hasConfig)
        let candidates = service.candidates()
        XCTAssertEqual(candidates.map(\.preset), [.zai, .deepSeek])
        XCTAssertEqual(candidates.map(\.apiKey), ["key-1", "key-2"])
        XCTAssertTrue(candidates[0].endpointURL.hasPrefix("https://open.bigmodel.cn/"))

        let config = candidates[1].makeConfig()
        XCTAssertEqual(config.preset, .deepSeek)
        XCTAssertEqual(config.endpointURL, CustomProviderPreset.deepSeek.defaultEndpointURL)
    }
}
