import XCTest
@testable import Declic

@MainActor
final class UpdateSafetyTests: XCTestCase {
    func testReadsTheVersionOfADownloadedApp() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: app) }
        XCTAssertNil(Updater.version(of: app))
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": "1.0.0"], format: .xml, options: 0)
        try plist.write(to: app.appendingPathComponent("Contents/Info.plist"))
        XCTAssertEqual(Updater.version(of: app), "1.0.0")
        // The same or an older version is refused.
        XCTAssertFalse(Updater.isNewer("1.0.0", than: "1.0.0"))
        XCTAssertFalse(Updater.isNewer("1.0.0", than: "1.1.0"))
    }
}
