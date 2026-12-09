import Foundation
import UIKit
import CryptoKit

@MainActor final class CaptureController: ObservableObject {
    @Published private(set) var contract: CaptureContract?
    @Published private(set) var savedCount = 0
    @Published private(set) var qualifiedCount = 0
    @Published private(set) var capturedCount = 0
    @Published private(set) var processing = false
    @Published var status = "请连接实时助手，说出主要想拍什么。"
    @Published private(set) var paused = true
    @Published private(set) var savingFailed = false
    @Published private(set) var starting = false
    @Published var guidance = ""
    private var ledger = CaptureLedger()
    private var candidates: [CaptureCandidate] = []
    private var qualified: [CaptureCandidate] = []
    private var inReview: [CaptureCandidate] = []
    private var failed: CaptureCandidate?
    private var busy = false
    private var capturing = false
    private var observations = CaptureObservationWindow()
    private var pacing = CapturePacing()
    private var generation = 0
    private var latestSignature: [UInt8] = []
    private var savedAssets: [String:String] = [:]
    let camera = FamilyCamera()
    let live = LiveSession()
    private var api: FamilyAPI?
    private var store: FamilyStore?
    private var library: PhotoLibrary?
    private var task: Task<Void,Never>?

    func connect(api: FamilyAPI, store: FamilyStore, library: PhotoLibrary) async {
        guard !starting else { return }
        starting = true
        let owner = generation
        defer { if owner == generation { starting = false } }
        self.api = api; self.store = store; self.library = library
        live.onTool = { [weak self] name,args in await self?.tool(name,args) ?? ["accepted":false] }
        live.onObservationFrame = { [weak self] id,signature in
            guard let self else { return }
            self.observations.request(id:id,signature:signature,now:ProcessInfo.processInfo.systemUptime)
            FamilyDiagnostics.shared.record("observation_frame_sent",["frameID":id,"contractID":self.contract?.id ?? ""])
        }
        live.onObservationInvalidated = { [weak self] in self?.observations.invalidate() }
        live.isGuidanceCurrent = { [weak self] id in
            guard let self else { return false }
            return self.observations.permitsGuidance(id:id,signature:self.latestSignature,now:ProcessInfo.processInfo.systemUptime)
        }
        live.onFailure = { [weak self] in
            guard let self else { return }
            self.observations.invalidate()
            self.status = self.contract == nil ? "语音暂时断开，请重新连接后说明拍摄诉求。" : "语音引导暂时断开，现有照片的筛选继续；自动拍摄等待重新连接引导。"
        }
        camera.onFrame = { [weak self] data,signature,steady in Task { @MainActor in self?.frame(data,signature:signature,steady:steady) } }
        do {
            if contract != nil { ledger.resume(); paused = false }
            try await camera.start()
            guard owner == generation, !Task.isCancelled else { camera.stop(); return }
            try await live.start(mode:.capture,api:api,profiles:store.profiles,contract:contract)
            pump()
        } catch { if owner == generation { status = error.localizedDescription; ledger.pause(); paused = true; camera.stop() } }
    }
    func tool(_ name: String, _ args: [String:Any]) async -> [String:Any] {
        if name == "set_capture_contract" {
            guard let subject = args["subject"] as? String, !subject.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  let requirements = args["requirements"] as? [String], !requirements.isEmpty,
                  let trigger = args["trigger"] as? String else { return ["accepted":false,"error":"请提交完整的主要对象、拍摄要求和触发条件。"] }
            if let current = contract, current.subject == subject && current.requirements == requirements && current.trigger == trigger {
                return ["accepted":true,"contractID":current.id,"qualifiedCount":qualifiedCount,"savedCount":savedCount,"targetCount":3,"saveCount":1,"complete":ledger.complete]
            }
            resetRound(CaptureContract(subject:subject,requirements:requirements,trigger:trigger))
            paused = false
            status = "主要拍\(subject)，每张至少间隔两秒；筛够三张合格照片后选最好的一张保存。"
            return ["accepted":true,"contractID":contract!.id,"targetCount":3,"saveCount":1]
        }
        if name == "report_capture_observation" {
            guard let id = args["contractID"] as? String, ledger.accepts(id), qualified.count < 3,
                  let frameID = args["frameID"] as? String,
                  let ready = args["ready"] as? Bool else { return ["accepted":false,"reason":"旧画面、旧合同或已停止拍摄，请等待应用进度。"] }
            let issue = args["issue"] as? String ?? "other"
            let canShoot = ready && issue != "not_visible" && issue != "clipped"
            guard observations.observe(id:frameID,signature:latestSignature,ready:canShoot,now:ProcessInfo.processInfo.systemUptime) else {
                return ["accepted":false,"reason":"这不是最新请求的有效画面，或该画面已经拍过。保持安静，等下一次FRAME；只能原样使用FRAME后的完整编号，不能编造文件名。"]
            }
            guidance = GuidancePolicy.instruction(position:args["position"] as? String ?? "unknown",
                issue:canShoot ? "hold" : issue,missingEdges:args["missingEdges"] as? [String] ?? [],fallback:args["guidance"] as? String ?? "")
            live.ensureGuidance(guidance,frameID:frameID)
            return ["accepted":true,"ready":canShoot,"guidance":guidance,"qualifiedCount":qualifiedCount,"savedCount":savedCount,"captureDecision":"independent",
                "frameAgeSeconds":ProcessInfo.processInfo.systemUptime-(observations.accepted?.time ?? ProcessInfo.processInfo.systemUptime)]
        }
        return ["accepted":false]
    }
    private func resetRound(_ value: CaptureContract) {
        generation += 1; task?.cancel(); task = nil
        if let store {
            do { try CaptureFiles(root:store.root).beginRound(value.id) }
            catch { FamilyDiagnostics.shared.record("capture_cleanup_error",["contractID":value.id,"error":error.localizedDescription]) }
        }
        busy = false; processing = false; capturing = false; observations = CaptureObservationWindow()
        contract = value; ledger.start(value.id,targetCount:1)
        candidates = []; qualified = []; inReview = []
        failed = nil; savingFailed = false; savedCount = 0; qualifiedCount = 0; capturedCount = 0; savedAssets = [:]
        FamilyDiagnostics.shared.record("contract_applied",["contractID":value.id,"subject":value.subject,"requirements":value.requirements,"trigger":value.trigger,"qualifiedTarget":3,"saveTarget":1,"originalStorage":"phone_only"])
    }
    private func frame(_ data: Data, signature: [UInt8], steady: Bool) {
        latestSignature = signature
        let id = UUID().uuidString
        live.frame(data,id:id,signature:signature,contract:contract)
        guard let contract, let store, ledger.accepts(contract.id), qualified.count < 3,
              observations.permitsCapture(signature:signature,now:ProcessInfo.processInfo.systemUptime), steady, !capturing, !savingFailed,
              pacing.canCapture(now:ProcessInfo.processInfo.systemUptime,waiting:candidates.count) else { return }
        let source = observations.accepted
        observations.consume()
        capturing = true
        FamilyDiagnostics.shared.record("shutter_requested",["contractID":contract.id,"frameID":source?.id ?? "",
            "frameAgeSeconds":ProcessInfo.processInfo.systemUptime-(source?.time ?? ProcessInfo.processInfo.systemUptime)])
        let owner = generation
        Task {
            defer { if owner == generation { capturing = false } }
            do {
                let original = try await camera.capture()
                pacing.completed(at:ProcessInfo.processInfo.systemUptime)
                guard owner == generation, ledger.accepts(contract.id), qualified.count < 3 else { return }
                guard let image = UIImage(data:original) else { return }
                let candidate = CaptureCandidate(contractID:contract.id,original:original,modelImage:try image.modelJPEG())
                try CaptureFiles(root:store.root).write(original,id:candidate.id,contractID:contract.id)
                FamilyDiagnostics.shared.record("candidate_captured",["contractID":contract.id,"candidateID":candidate.id,"bytes":original.count,"width":image.size.width,"height":image.size.height,"sha256":SHA256.hash(data:original).map { String(format:"%02x",$0) }.joined(),"minimumIntervalSeconds":CapturePacing.interval])
                capturedCount += 1
                candidates.append(candidate)
                // Originals stay on this phone. Review only sends modelImage.
                pump()
            } catch { if owner == generation { status = error.localizedDescription } }
        }
    }
    private func pump() {
        guard !busy, !savingFailed, let contract, ledger.accepts(contract.id), !candidates.isEmpty,
              qualified.count < 3, let api, let store else { return }
        busy = true; processing = true
        let batch = Array(candidates.prefix(CapturePacing.batchSize)); candidates.removeFirst(batch.count)
        inReview = batch
        let owner = generation
        task = Task {
            defer { if owner == generation { busy = false; processing = false; inReview = []; pump() } }
            do {
                status = "正在审核小图，已筛出\(qualifiedCount)张合格照片，共三张。"
                let assessment = try await api.assess(batch,contract:contract,profiles:store.profiles,stage:"qualify")
                guard owner == generation, ledger.accepts(contract.id) else { return }
                FamilyDiagnostics.shared.record("assessment_received",["contractID":contract.id,"stage":"qualify","model":assessment.model,"passed":assessment.result.selected.count,"candidateCount":batch.count])
                for selected in assessment.result.selected where qualified.count < 3 {
                    if let candidate = batch.first(where:{ $0.id == selected.id }), !qualified.contains(where:{ $0.id == candidate.id }) {
                        qualified.append(candidate)
                        FamilyDiagnostics.shared.record("candidate_qualified",["contractID":contract.id,"candidateID":candidate.id,"qualifiedCount":qualified.count,"score":selected.score,"reason":selected.reason])
                    }
                }
                qualifiedCount = qualified.count
                // Rejected and surplus verdicts no longer need a full-size file.
                for candidate in batch where !qualified.contains(where:{ $0.id == candidate.id }) {
                    discard(candidate,store:store)
                }
                if qualified.count == 3 {
                    camera.stop(); live.stop(); paused = true; observations.invalidate()
                    status = "三张合格照片已筛出，拍摄停止。正在选最好的一张。"
                    live.announce(status)
                    for candidate in candidates { discard(candidate,store:store) }
                    candidates = []
                    try await selectBest(contract:contract,owner:owner)
                } else if assessment.result.selected.isEmpty {
                    let reason = assessment.result.checks.first?.reason ?? "这组照片暂未满足要求"
                    status = reason + "，已合格\(qualifiedCount)张，继续调整拍摄。"
                    live.reviewFeedback(reason,contract:contract)
                } else {
                    status = "已筛出\(qualifiedCount)张合格照片，共三张，继续拍摄。"
                    live.announce(status)
                }
            } catch {
                guard owner == generation else { return }
                if failed != nil {
                    savingFailed = true
                    status = "最佳照片已选出但保存未完成，原图保留。请重试保存。\(error.localizedDescription)"
                } else {
                    // Do not requeue verdicts already processed before a final
                    // comparison failure. Keep just the three qualified originals.
                    if qualified.count < 3 { candidates = batch + candidates }
                    ledger.pause(); paused = true; camera.stop(); live.stop()
                    status = "上传或审核暂未完成，原图和合格进度保留，可继续重试。\(error.localizedDescription)"
                }
                FamilyDiagnostics.shared.record("capture_processing_error",["contractID":contract.id,"qualifiedCount":qualifiedCount,"error":error.localizedDescription])
            }
        }
    }
    private func selectBest(contract: CaptureContract, owner: Int) async throws {
        guard let api, let store, qualified.count == 3, owner == generation, ledger.accepts(contract.id) else { throw CancellationError() }
        let assessment = try await api.assess(qualified,contract:contract,profiles:store.profiles,stage:"best_of_three")
        guard owner == generation, ledger.accepts(contract.id) else { throw CancellationError() }
        FamilyDiagnostics.shared.record("assessment_received",["contractID":contract.id,"stage":"best_of_three","model":assessment.model,"passed":assessment.result.selected.count,"candidateCount":3])
        guard let selected = assessment.result.selected.first, let chosen = qualified.first(where:{ $0.id == selected.id }) else {
            throw AppFailure.message("最终比较没有选出满足合同的照片，未写入相册。可以重试这三张的筛选。")
        }
        failed = chosen
        for candidate in qualified where candidate.id != chosen.id { discard(candidate,store:store) }
        qualified = [chosen]
        FamilyDiagnostics.shared.record("best_selected",["contractID":contract.id,"candidateID":chosen.id,"pool":qualified.map { $0.id }])
        try await save(chosen,owner:owner)
        failed = nil
    }
    private func discard(_ candidate: CaptureCandidate, store: FamilyStore) {
        do { try CaptureFiles(root:store.root).discard(id:candidate.id,contractID:candidate.contractID) }
        catch { FamilyDiagnostics.shared.record("capture_cleanup_error",["contractID":candidate.contractID,"error":error.localizedDescription]) }
    }
    private func save(_ candidate: CaptureCandidate, owner: Int) async throws {
        guard let store, let library, owner == generation, ledger.accepts(candidate.contractID) else { throw CancellationError() }
        if savedAssets[candidate.id] == nil { savedAssets[candidate.id] = try await library.save(candidate.original) }
        guard owner == generation, ledger.accepts(candidate.contractID), let assetID = savedAssets[candidate.id] else { throw CancellationError() }
        var record = store.metadata[assetID] ?? PhotoRecord()
        record.title = (contract?.subject ?? "拍摄照片") + "，本组最佳照片"
        try store.setRecord(record,for:assetID)
        guard ledger.saved(candidate:candidate.id,owner:candidate.contractID) else { return }
        savedCount = ledger.count; savingFailed = false; paused = true
        do {
            try CaptureFiles(root:store.root).completeRound(candidate.contractID)
            FamilyDiagnostics.shared.record("capture_temporary_files_removed",["contractID":candidate.contractID])
        } catch { FamilyDiagnostics.shared.record("capture_cleanup_error",["contractID":candidate.contractID,"error":error.localizedDescription]) }
        candidates = []; qualified = []; inReview = []; failed = nil
        status = "已从三张合格照片中选出最好的一张，保存到手机相册。"
        FamilyDiagnostics.shared.record("photo_saved",["contractID":candidate.contractID,"candidateID":candidate.id,"savedCount":savedCount,"qualifiedCount":qualifiedCount,"originalStorage":"phone_only"])
        live.announce(status)
    }
    func retrySave() async {
        guard let failed else { return }
        do { ledger.resume(); try await save(failed,owner:generation); self.failed = nil; savingFailed = false }
        catch { status = "保存仍未完成，原图继续保留。\(error.localizedDescription)" }
    }
    func pause() {
        FamilyDiagnostics.shared.record("capture_paused",["savedCount":savedCount,"qualifiedCount":qualifiedCount,"waitingCount":candidates.count,"reviewInFlight":busy])
        generation += 1; task?.cancel(); task = nil
        if !inReview.isEmpty { candidates = inReview + candidates; inReview = [] }
        busy = false; processing = false; capturing = false; observations.invalidate(); starting = false
        ledger.pause(); paused = true
        camera.stop(); live.stop()
    }
    func resume(api: FamilyAPI,store: FamilyStore,library: PhotoLibrary) async {
        guard !processing else { return }
        self.api = api; self.store = store; self.library = library
        if ledger.complete, let current = contract {
            resetRound(CaptureContract(subject:current.subject,requirements:current.requirements,trigger:current.trigger))
        }
        if qualified.count == 3, let contract {
            ledger.resume(); processing = true
            let owner = generation
            defer { if owner == generation { processing = false } }
            do { try await selectBest(contract:contract,owner:owner) }
            catch {
                guard owner == generation else { return }
                ledger.pause(); if failed != nil { savingFailed = true }; status = error.localizedDescription
            }
            return
        }
        await connect(api:api,store:store,library:library)
    }
    func reconnectGuidance() async {
        guard let api, let store, qualified.count < 3, !live.connected, !live.connecting else { return }
        do { try await live.start(mode:.capture,api:api,profiles:store.profiles,contract:contract) }
        catch { status = "语音引导未连上：\(error.localizedDescription)" }
    }
}
