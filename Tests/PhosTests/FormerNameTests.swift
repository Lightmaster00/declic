import XCTest
@testable import Phos

final class FormerNameTests: XCTestCase {
    func testOnlyTheOldNameIsRenamed() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = folder.appendingPathComponent(FormerName.bundle, isDirectory: true)
        let new = folder.appendingPathComponent(FormerName.newBundle, isDirectory: true)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        XCTAssertEqual(FormerName.destination(for: old)?.path, new.path)
        XCTAssertNil(FormerName.destination(for: new))
        XCTAssertNil(FormerName.destination(for: folder.appendingPathComponent("Mine.app")))
        // Never over another copy.
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        XCTAssertNil(FormerName.destination(for: old))
    }
}
