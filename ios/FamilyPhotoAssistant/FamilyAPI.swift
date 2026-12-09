import Foundation
import CryptoKit

@MainActor final class FamilyAPI: ObservableObject {
    private struct DirectConfig: Decodable {
        let apiKey: String
        let apiBase: String
        let model: String
        let thinkingLevel: String
    }
    @Published var connected = !CredentialStore.get().isEmpty
    @Published var baseURL: String {
        didSet { UserDefaults.standard.set(baseURL, forKey: "family.server") }
    }
    private let session: URLSession
    private let albumDirect = FamilyAPI.albumSession(deadline: 5)
    private let albumRelay = FamilyAPI.albumSession(deadline: 13)
    private var cachedDirect: (host: String, expires: Date, value: DirectConfig)?
    private static func albumSession(deadline: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = deadline
        config.timeoutIntervalForResource = deadline
        return URLSession(configuration:config)
    }
    init() {
        baseURL = UserDefaults.standard.string(forKey: "family.server") ?? (Bundle.main.object(forInfoDictionaryKey: "FamilyServerURL") as? String ?? "")
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 600
        config.timeoutIntervalForResource = 1800
        session = URLSession(configuration: config)
    }
    func request(_ path: String, method: String = "POST", body: Any? = nil, authenticated: Bool = true, timeout: TimeInterval? = nil, using requestSession: URLSession? = nil) async throws -> Data {
        guard let url = ServerAddress.endpoint(base:baseURL,path:path) else { throw AppFailure.message("请在设置里填写有效的家庭服务器HTTPS地址。") }
        var request = URLRequest(url: url); request.httpMethod = method
        if let timeout { request.timeoutInterval = timeout }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("FamilyPhotoAssistant/0.1 (iPhone)", forHTTPHeaderField:"User-Agent")
        if authenticated { request.setValue("Bearer " + CredentialStore.get(), forHTTPHeaderField: "Authorization") }
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await (requestSession ?? session).data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let value = try? JSONSerialization.jsonObject(with: data) as? [String:Any]
            throw AppFailure.message(value?["error"] as? String ?? "服务器暂时无法完成请求。")
        }
        return data
    }
    func pair(code: String) async throws {
        let data = try await request("/api/pair", body: ["code":code], authenticated: false)
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String:Any], let token = result["token"] as? String else { throw AppFailure.message("连接结果不完整。") }
        try CredentialStore.set(token); connected = true
    }
    func bootstrapIfNeeded() async {
        guard !connected, let code = Bundle.main.object(forInfoDictionaryKey:"FamilyPairingCode") as? String, !code.isEmpty else { return }
        do { try await pair(code:code) } catch { connected = false }
    }
    struct FamilyProfilesSyncResponse: Decodable {
        let unchanged: Bool
        let revision: String
        let profiles: [FamilyProfile]?
    }
    func fetchFamilyProfiles(currentRevision: String) async throws -> FamilyProfilesSyncResponse {
        let query = currentRevision.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let path = query.isEmpty ? "/api/family-profiles" : "/api/family-profiles?revision=\(query)"
        let data = try await request(path, method: "GET", timeout: 15)
        return try JSONDecoder().decode(FamilyProfilesSyncResponse.self, from: data)
    }
    func profiles(_ values: [FamilyProfile]) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(values))
    }
    func describe(_ image: Data, profiles values: [FamilyProfile], videoPoster: Bool = false) async throws -> DescriptionResult {
        let started = Date()
        var attemptedDirect = false
        do {
            let config = try await directAlbumConfig()
            attemptedDirect = true
            let result = try await directDescription(image,profiles:values,videoPoster:videoPoster,config:config)
            albumRouteEvent("direct",started:started,completed:true)
            return result
        } catch {
            try Task.checkCancellation()
            albumRouteEvent(attemptedDirect ? "direct" : "config",started:started,completed:false,error:error)
        }
        let relayStart = Date()
        do {
            let data = try await request("/api/describe", body: ["image":image.base64EncodedString(),"profiles":try profiles(values),"videoPoster":videoPoster,"quickDescription":true,"directFailed":attemptedDirect],timeout:12,using:albumRelay)
            let result = try JSONDecoder().decode(DescriptionResult.self, from: data)
            albumRouteEvent("relay",started:relayStart,completed:true)
            return result
        } catch {
            try Task.checkCancellation()
            albumRouteEvent("relay",started:relayStart,completed:false,error:error)
            throw error
        }
    }
    private func albumRouteEvent(_ route: String, started: Date, completed: Bool, error: Error? = nil) {
        var details: [String:Any] = ["route":route,"completed":completed,"elapsedMs":Date().timeIntervalSince(started)*1000]
        if let error = error as? URLError { details["networkCode"] = error.code.rawValue }
        FamilyDiagnostics.shared.record("album_route",details,uploadUsing:self)
    }
    private func directAlbumConfig() async throws -> DirectConfig {
        let host = baseURL
        if let cachedDirect, cachedDirect.host == host, cachedDirect.expires > Date() { return cachedDirect.value }
        let configData = try await request("/api/direct-google-config",method:"GET",timeout:3,using:albumDirect)
        let config = try JSONDecoder().decode(DirectConfig.self,from:configData)
        try Task.checkCancellation()
        guard baseURL == host else { throw CancellationError() }
        cachedDirect = (host,Date().addingTimeInterval(300),config)
        return config
    }
    private func directDescription(_ image: Data, profiles: [FamilyProfile], videoPoster: Bool, config direct: DirectConfig) async throws -> DescriptionResult {
        guard !direct.apiKey.isEmpty,
              let url = URL(string:direct.apiBase + "/models/" + direct.model + ":generateContent") else {
            throw AppFailure.message("谷歌直连配置不完整。")
        }
        var prompt = "相册里经常出现家人以外的陌生人。请为中文视障用户描述最后一张待浏览照片。前面的图片和特征卡都是有标签的家人档案，只允许在这些档案内比对身份。对照片中每个人或动物，先检查特征卡里的排除特征，命中任意一条就是未确认人物；再把脸部或外形和样板逐项比对，确认是同一个人才用称呼；较像但有不确定时说“可能是某某”；陌生人绝不能硬套家人称呼。忽略衣服、妆容、背景。不要推断拍摄地点名称、关系、日期或照片外事件。返回JSON：{\"brief\":\"一句简述；people里confirmed的人直接用称呼开头，likely的说可能是某某\",\"detail\":\"包含人物位置、动作、衣着、环境、可见文字的详细描述\",\"people\":[{\"profileID\":\"已录入ID或空字符串\",\"name\":\"称呼或未确认人物\",\"certainty\":\"confirmed或likely或unknown\"}]}。"
        if videoPoster { prompt += " 最后一张是视频封面静帧，只描述该帧可见画面，不能据此推断整段视频的过程、声音或动作变化。" }
        prompt += " 本次为手机相册快速听读，detail用简洁中文说明主要对象、位置、动作和环境，约100至180字；只写看清的内容，不用空泛开场。"
        var parts: [[String:Any]] = [["text":prompt]]
        for profile in profiles {
            parts.append(["text":"家人档案 ID \(profile.id)，称呼 \(profile.name)。特征卡：\(profile.notes) 下列是该档案样板，不是待浏览照片："])
            parts.append(contentsOf:profile.samples.map { ["inlineData":["mimeType":"image/jpeg","data":$0.base64EncodedString()]] })
        }
        parts.append(["text":"以下才是待浏览的照片。"])
        parts.append(["inlineData":["mimeType":"image/jpeg","data":image.base64EncodedString()]])
        let body: [String:Any] = ["contents":[["role":"user","parts":parts]],"generationConfig":[
            "responseMimeType":"application/json","thinkingConfig":["thinkingLevel":direct.thinkingLevel,"includeThoughts":false]
        ]]
        var google = URLRequest(url:url); google.httpMethod = "POST"; google.timeoutInterval = 5
        google.setValue("application/json",forHTTPHeaderField:"Content-Type")
        google.setValue(direct.apiKey,forHTTPHeaderField:"x-goog-api-key")
        google.httpBody = try JSONSerialization.data(withJSONObject:body)
        let (data,response) = try await albumDirect.data(for:google)
        guard let http = response as? HTTPURLResponse,(200..<300).contains(http.statusCode),
              let root = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let candidates = root["candidates"] as? [[String:Any]],let candidate = candidates.first,
              (candidate["finishReason"] as? String ?? "STOP") == "STOP",
              let content = candidate["content"] as? [String:Any],let outputParts = content["parts"] as? [[String:Any]] else {
            throw AppFailure.message("谷歌直连描述暂时不可用。")
        }
        let text = outputParts.filter { ($0["thought"] as? Bool) != true }.compactMap { $0["text"] as? String }.joined()
        guard let resultData = text.data(using:.utf8),
              let result = try JSONSerialization.jsonObject(with:resultData) as? [String:Any],
              let brief = result["brief"] as? String,!brief.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              let detail = result["detail"] as? String,!detail.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            throw AppFailure.message("谷歌直连描述结果不完整。")
        }
        return DescriptionResult(result:.init(brief:brief,detail:detail),model:direct.model,fallback:false)
    }
    func assess(_ candidates: [CaptureCandidate], contract: CaptureContract, profiles values: [FamilyProfile], stage: String = "legacy", requireOriginals: Bool = false) async throws -> Assessment {
        let body: [String:Any] = ["contract":try JSONSerialization.jsonObject(with: JSONEncoder().encode(contract)),
            "candidates":candidates.map { ["id":$0.id,"image":$0.modelImage.base64EncodedString(),"originalSHA256":SHA256.hash(data:$0.original).map { String(format:"%02x",$0) }.joined()] }, "profiles":try profiles(values),"stage":stage,"requireOriginals":requireOriginals,"reviewStorage":"selected_preview"]
        return try JSONDecoder().decode(Assessment.self, from: await request("/api/assess", body: body))
    }
    func backup(_ value: FamilyBackup) async throws {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        _ = try await request("/api/backup", method: "PUT", body: object)
    }
    func backups() async throws -> [[String:Any]] {
        let bytes = try await request("/api/backups", method: "GET")
        return (try JSONSerialization.jsonObject(with: bytes) as? [String:Any])?["backups"] as? [[String:Any]] ?? []
    }
    func restore(id: String) async throws -> FamilyBackup {
        let bytes = try await request("/api/backup/" + id, method: "GET")
        return try JSONDecoder().decode(FamilyBackup.self, from: bytes)
    }
}
