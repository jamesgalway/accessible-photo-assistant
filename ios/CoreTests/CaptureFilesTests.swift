import XCTest
@testable import FamilyPhotoCore

final class CaptureFilesTests: XCTestCase {
    private func sandbox() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        addTeardownBlock { try? FileManager.default.removeItem(at:root) }
        return root
    }
    func testRejectedFilesAreRemovedAndSaveFailureRetainsWinner() throws {
        let root = try sandbox(), group = UUID().uuidString, best = UUID().uuidString, rejected = UUID().uuidString
        let files = CaptureFiles(root:root)
        try files.prepare()
        try files.write(Data([1,2,3]),id:best,contractID:group)
        try files.write(Data([4,5,6]),id:rejected,contractID:group)
        try files.discard(id:rejected,contractID:group)
        let bestPath = root.appendingPathComponent("capture-candidates/\(group)/\(best).jpg")
        XCTAssertEqual(try Data(contentsOf:bestPath),Data([1,2,3]))
        // A restart/prepare must preserve an unsaved winner for retry.
        try files.prepare()
        XCTAssertTrue(FileManager.default.fileExists(atPath:bestPath.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent("capture-candidates/\(group)/\(rejected).jpg").path))
        try files.completeRound(group)
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent("capture-candidates/\(group)").path))
    }
    func testLegacyMigrationAndExplicitNewRoundKeepUnrelatedDocuments() throws {
        let root = try sandbox(), first = UUID().uuidString, second = UUID().uuidString, id = UUID().uuidString
        let files = CaptureFiles(root:root)
        let library = root.appendingPathComponent("library.json")
        try Data("unchanged".utf8).write(to:library)
        let model = root.appendingPathComponent("model.gguf")
        try Data([9,8,7]).write(to:model)
        try files.write(Data([1]),id:id,contractID:first)
        let archive = root.appendingPathComponent("captures/\(first)",isDirectory:true)
        try FileManager.default.createDirectory(at:archive,withIntermediateDirectories:true)
        try Data([1]).write(to:archive.appendingPathComponent(id+".jpg"))
        try files.prepare()
        XCTAssertFalse(FileManager.default.fileExists(atPath:archive.appendingPathComponent(id+".jpg").path))
        try files.write(Data([1]),id:id,contractID:first)
        try files.beginRound(second)
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent("capture-candidates/\(first)/\(id).jpg").path))
        XCTAssertEqual(try Data(contentsOf:library),Data("unchanged".utf8))
        XCTAssertEqual(try Data(contentsOf:model),Data([9,8,7]))
    }
    func testTraversalAndSymlinkCannotRemoveOtherFiles() throws {
        let root = try sandbox(), outside = try sandbox(), group = UUID().uuidString, id = UUID().uuidString
        let files = CaptureFiles(root:root)
        try files.prepare()
        XCTAssertThrowsError(try files.discardRound("../outside"))
        let victim = outside.appendingPathComponent(id+".jpg")
        try Data([42]).write(to:victim)
        let base = root.appendingPathComponent("capture-candidates",isDirectory:true)
        try FileManager.default.createDirectory(at:base,withIntermediateDirectories:true)
        try FileManager.default.createSymbolicLink(at:base.appendingPathComponent(group),withDestinationURL:outside)
        XCTAssertThrowsError(try files.discardRound(group))
        XCTAssertEqual(try Data(contentsOf:victim),Data([42]))
    }
    func testInterruptedCleanupIsRetriedAtNextPrepare() throws {
        let root = try sandbox(), group = UUID().uuidString, id = UUID().uuidString
        let files = CaptureFiles(root:root)
        try files.prepare()
        try files.write(Data([1]),id:id,contractID:group)
        let directory = root.appendingPathComponent("capture-candidates/"+group,isDirectory:true)
        try Data().write(to:directory.appendingPathComponent(".completed"))
        try files.prepare()
        XCTAssertFalse(FileManager.default.fileExists(atPath:directory.path))
    }
}
