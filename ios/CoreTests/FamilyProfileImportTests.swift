import XCTest
@testable import FamilyPhotoCore

final class FamilyProfileImportTests: XCTestCase {
    private func sample(_ name: String) -> FamilyProfile { FamilyProfile(name:name,notes:"user label",samples:[Data([1,2,3])]) }
    func testImportAddsUserLabelsAndRepeatedImportDoesNotDuplicate() throws {
        let first = sample("reference a"), second = sample("reference b")
        let profiles = try FamilyProfileImport.merged(current:[],pending:[first,second])
        XCTAssertEqual(profiles,[first,second])
        XCTAssertEqual(try FamilyProfileImport.merged(current:profiles,pending:[first,second]),profiles)
    }
    func testExistingPhoneEditsWinOverAnOlderImport() throws {
        var current = sample("edited locally"), incoming = current
        current.notes = "latest phone notes"; incoming.notes = "old seed notes"
        XCTAssertEqual(try FamilyProfileImport.merged(current:[current],pending:[incoming]),[current])
    }
    func testInvalidOrAmbiguousImportIsRejectedAsAWhole() {
        let valid = sample("valid")
        var missing = sample("missing"); missing.samples = []
        XCTAssertThrowsError(try FamilyProfileImport.merged(current:[],pending:[valid,missing]))
        XCTAssertThrowsError(try FamilyProfileImport.merged(current:[],pending:[valid,valid]))
    }
    func testStoredSamplesAndLabelsRoundTripWithoutMetadataChanges() throws {
        let profile = sample("reference")
        let data = try JSONEncoder().encode([profile])
        XCTAssertEqual(try JSONDecoder().decode([FamilyProfile].self,from:data),[profile])
    }
    func testServerProfileSyncValidatesAndRejectsIncompleteInput() throws {
        let valid = FamilyProfile(id:"u1",name:" 示例成员甲 ",notes:"特征卡",samples:[Data([1,2,3])])
        let cleaned = try FamilyProfileImport.validatedServerProfiles([valid])
        XCTAssertEqual(cleaned.first?.name,"示例成员甲")
        XCTAssertEqual(cleaned.first?.id,"u1")
        let emptySamples = FamilyProfile(id:"u2",name:"示例成员乙",notes:"",samples:[])
        XCTAssertThrowsError(try FamilyProfileImport.validatedServerProfiles([valid,emptySamples]))
        XCTAssertThrowsError(try FamilyProfileImport.validatedServerProfiles([valid,valid]))
    }
}
