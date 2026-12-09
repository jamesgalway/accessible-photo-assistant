import Foundation

enum AlbumListMode: String, CaseIterable {
    case organize
    case browse
}

struct PhotoRecord: Codable {
    static let localModel = "MiniCPM-V-4.7-1B"
    var title = ""
    var brief = ""
    var detail = ""
    var model = ""
    var briefModel: String?
    var descriptionContext: String?
    private(set) var localBrief: String?
    private(set) var localBriefContext: String?
    var cloudBrief: String { briefModel == Self.localModel ? "" : brief }

    func localDescription(context: String) -> String {
        if let localBrief { return localBriefContext == context ? localBrief : "" }
        // Existing 1B summaries used the shared brief field and have no asset revision.
        return briefModel == Self.localModel ? brief : ""
    }
    func listBrief(mode: AlbumListMode, localContext: String) -> String {
        if mode == .browse, !cloudBrief.isEmpty { return cloudBrief }
        return localDescription(context:localContext)
    }
    mutating func setLocalBrief(_ text: String, context: String) {
        localBrief = text; localBriefContext = context
    }
    mutating func setCloudDescription(brief: String, detail: String, model: String, context: String, localContext: String) {
        if localBrief == nil, briefModel == Self.localModel, !self.brief.isEmpty {
            setLocalBrief(self.brief,context:localContext)
        }
        self.brief = brief; self.detail = detail
        briefModel = model; self.model = model; descriptionContext = context
    }
    func isCurrent(context: String) -> Bool {
        descriptionContext == context && !cloudBrief.isEmpty && !detail.isEmpty
    }
}

enum AlbumDescriptionWindow {
    static func ids(_ ids: [String], focused: String?, following: Int = 3) -> [String] {
        guard !ids.isEmpty else { return [] }
        let start = focused.flatMap { ids.firstIndex(of:$0) } ?? 0
        return Array(ids[start..<min(ids.count,start+max(0,following)+1)])
    }
}
