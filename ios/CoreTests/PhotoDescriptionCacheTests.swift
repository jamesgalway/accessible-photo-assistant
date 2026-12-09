import XCTest
@testable import FamilyPhotoCore

final class PhotoDescriptionCacheTests: XCTestCase {
    func testLegacyRecordKeepsUserNameAndRequiresCloudRefresh() throws {
        let json = Data(#"{"title":"自己起的名称","brief":"旧简述","detail":"旧详情","model":"old"}"#.utf8)
        let record = try JSONDecoder().decode(PhotoRecord.self,from:json)
        XCTAssertEqual(record.title,"自己起的名称")
        XCTAssertFalse(record.isCurrent(context:"new-family"))
        let restored = try JSONDecoder().decode(PhotoRecord.self,from:JSONEncoder().encode(record))
        XCTAssertEqual(restored.detail,"旧详情")
    }
    func testBothDescriptionsAndSameContextAreRequired() {
        var record = PhotoRecord(); record.brief = "简述"; record.detail = "详情"; record.descriptionContext = "photo1-revision1"
        XCTAssertTrue(record.isCurrent(context:"photo1-revision1"))
        XCTAssertFalse(record.isCurrent(context:"photo1-revision2"))
        XCTAssertFalse(record.isCurrent(context:"photo2-revision1"))
        record.detail = ""
        XCTAssertFalse(record.isCurrent(context:"photo1-revision1"))
    }
    func testExistingLocalCaptionSurvivesCloudRefreshAndPhotoEditsInvalidateIt() throws {
        let json = Data(#"{"title":"名字","brief":"本地旧简述","detail":"旧详情","model":"旧云端","briefModel":"MiniCPM-V-4.7-1B"}"#.utf8)
        var record = try JSONDecoder().decode(PhotoRecord.self,from:json)
        XCTAssertEqual(record.listBrief(mode:.organize,localContext:"photo-v1"),"本地旧简述")
        record.setCloudDescription(brief:"云端家人简述",detail:"云端详情",model:"lite",context:"family-v2",localContext:"photo-v1")
        XCTAssertEqual(record.listBrief(mode:.organize,localContext:"photo-v1"),"本地旧简述")
        XCTAssertEqual(record.listBrief(mode:.browse,localContext:"photo-v1"),"云端家人简述")
        XCTAssertEqual(record.listBrief(mode:.organize,localContext:"photo-v2"),"")
        XCTAssertEqual(record.title,"名字")
        XCTAssertEqual(record.detail,"云端详情")
    }
    func testOrganizeNeverUsesCloudBriefAndLocalWritesPreserveCloudCache() throws {
        var record = PhotoRecord()
        record.setCloudDescription(brief:"家人简称",detail:"云端详情",model:"lite",context:"family-v1",localContext:"photo-v1")
        XCTAssertEqual(record.listBrief(mode:.organize,localContext:"photo-v1"),"")
        record.setLocalBrief("本地物体简述",context:"photo-v1")
        let restored = try JSONDecoder().decode(PhotoRecord.self,from:JSONEncoder().encode(record))
        XCTAssertEqual(restored.listBrief(mode:.organize,localContext:"photo-v1"),"本地物体简述")
        XCTAssertEqual(restored.listBrief(mode:.browse,localContext:"photo-v1"),"家人简称")
        XCTAssertTrue(restored.isCurrent(context:"family-v1"))
    }
    func testPreparationStartsAtFocusAndIsBounded() {
        let ids = ["a","b","c","d","e","f"]
        XCTAssertEqual(AlbumDescriptionWindow.ids(ids,focused:nil),["a","b","c","d"])
        XCTAssertEqual(AlbumDescriptionWindow.ids(ids,focused:"c"),["c","d","e","f"])
        XCTAssertEqual(AlbumDescriptionWindow.ids(ids,focused:"f"),["f"])
        XCTAssertEqual(AlbumDescriptionWindow.ids(ids,focused:"deleted"),["a","b","c","d"])
        XCTAssertEqual(AlbumDescriptionWindow.ids([],focused:nil),[])
    }
}
