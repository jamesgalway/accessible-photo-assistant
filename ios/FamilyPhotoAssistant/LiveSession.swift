import Foundation
import AVFoundation

@MainActor final class LiveSession: ObservableObject {
    enum Mode: String { case album, capture }
    @Published var connected = false
    @Published var connecting = false
    @Published var status = "尚未开始"
    @Published var transcript = ""
    @Published var heard = ""
    var onTool: ((String,[String:Any]) async -> [String:Any])?
    var onFailure: (() -> Void)?
    var onObservationFrame: ((String,[UInt8]) -> Void)?
    var onObservationInvalidated: (() -> Void)?
    var isGuidanceCurrent: ((String) -> Bool)?
    private var socket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void,Never>?
    private var sendTask: Task<Void,Never>?
    private var generation = 0
    private var mode: Mode = .album
    private var pendingPrompt = false
    private var albumPromptGate = AlbumPromptGate()
    private var lastPrompt = Date.distantPast
    private var lastSignature: [UInt8] = []
    private var api: FamilyAPI?
    private var references: [FamilyProfile] = []
    private var setup: [String:Any] = [:]
    private var initialContract: CaptureContract?
    private var packetID = 0
    private let audio = ScreenShareAudio()
    private var announcementTask: Task<Void,Never>?
    private struct Announcement { let text: String; let frameID: String? }
    private var announcements: [Announcement] = []
    private var lastUserActivity = Date.distantPast
    private var lastEchoLog = Date.distantPast
    private var blockedInputPackets = 0
    private var endedMicrophoneStream = false
    private var pendingGuidance: Announcement?
    private var guidanceTurn = false
    private var guidanceAudioPackets = 0
    private var expectsConversation = false
    private var interruptedTurn = false
    private var speakingGuidance: String?
    private var lastGuidance = ""
    private var lastGuidanceAt = Date.distantPast
    private var outputTurn = ""
    private var inputTurn = ""
    private var reviewReason = ""

    static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard !a.isEmpty, a.count == b.count else { return 1 }
        var total = 0.0
        for (first,second) in zip(a,b) { total += abs(Double(first)-Double(second))/255.0 }
        return total/Double(a.count)
    }
    func start(mode: Mode, api: FamilyAPI, profiles: [FamilyProfile], contract: CaptureContract? = nil) async throws {
        stop(); generation += 1
        let owner = generation
        self.mode = mode; self.api = api; self.references = profiles; self.initialContract = contract
        FamilyDiagnostics.shared.begin(api:api,mode:mode.rawValue)
        connecting = true; status = "正在连接实时助手"
        do {
            let profileContext = try api.profiles(profiles)
            let body: [String:Any] = ["mode":mode.rawValue,"profiles":profileContext,"guidanceByApp":mode == .capture,"captureWorkflow":"three_qualified_then_best_one","captureIntervalSeconds":CapturePacing.interval,"captureOriginalStorage":"phone_only"]
            let data = try await api.request("/api/live-token", body:body)
            guard owner == generation else { throw CancellationError() }
            guard let value = try JSONSerialization.jsonObject(with: data) as? [String:Any],
                  let token = value["token"] as? String, let config = value["setup"] as? [String:Any] else { throw AppFailure.message("Live连接信息不完整。") }
            var components = URLComponents(string:"wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContentConstrained")!
            components.queryItems = [URLQueryItem(name:"access_token",value:token)]
            let task = URLSession.shared.webSocketTask(with: components.url!)
            socket = task; task.resume(); setup = config
            send(["setup":config])
            receiveTask = Task { [weak self] in
                guard let self else { return }
                do {
                    while !Task.isCancelled, self.generation == owner {
                        let message = try await task.receive()
                        let bytes: Data
                        switch message { case .data(let data): bytes = data; case .string(let text): bytes = Data(text.utf8); @unknown default: continue }
                        if let event = try JSONSerialization.jsonObject(with: bytes) as? [String:Any] { await self.handle(event,owner:owner) }
                    }
                } catch {
                    guard self.generation == owner else { return }
                    self.stop(); self.status = "实时连接已断开，已暂停。可以重新连接继续。"; self.onFailure?()
                }
            }
        } catch { if owner == generation { stop(); status = error.localizedDescription }; throw error }
    }
    private func send(_ value: [String:Any]) {
        guard let socket, let data = try? JSONSerialization.data(withJSONObject:value), let text = String(data:data,encoding:.utf8) else { return }
        let previous = sendTask, owner = generation
        sendTask = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled, owner == self.generation else { return }
            do { try await socket.send(.string(text)) }
            catch { guard owner == self.generation else { return }; self.stop(); self.status = "发送失败，已暂停，请重新连接。"; self.onFailure?() }
        }
    }
    func text(_ text: String, image: Data? = nil, isObservation: Bool = false) {
        guard connected else { return }
        pendingPrompt = true
        if mode == .album {
            if isObservation { albumPromptGate.requested(at:ProcessInfo.processInfo.systemUptime) }
            else { albumPromptGate.clear() }
        }
        if mode == .capture { guidanceTurn = isObservation; expectsConversation = !isObservation }
        var parts: [[String:Any]] = [["text":text]]
        if let image { parts.append(["inlineData":["mimeType":"image/jpeg","data":image.base64EncodedString()]]) }
        send(["clientContent":["turns":[["role":"user","parts":parts]],"turnComplete":true]])
    }
    func frame(_ data: Data, id: String, signature: [UInt8], contract: CaptureContract?) {
        guard connected else { return }
        let changed = Self.difference(signature,lastSignature) > 0.055
        let elapsed = Date().timeIntervalSince(lastPrompt)
        if mode == .album, pendingPrompt,
           albumPromptGate.canReplace(now:ProcessInfo.processInfo.systemUptime,changed:changed,speaking:audio.microphoneBlocked),
           Date().timeIntervalSince(lastUserActivity) > 1.2 {
            pendingPrompt = false; albumPromptGate.clear()
            FamilyDiagnostics.shared.record("album_silent_turn_replaced",["elapsedSeconds":elapsed])
        }
        let shouldAsk = mode == .album ? (changed && elapsed >= 3) : (contract != nil && elapsed >= 2)
        // Talking still closes the microphone, but does not stop looking at new frames.
        let canAsk = mode == .capture ? !announcements.contains(where:{ $0.frameID == nil }) : (announcements.isEmpty && !audio.microphoneBlocked)
        guard shouldAsk, !pendingPrompt, canAsk, Date().timeIntervalSince(lastUserActivity) > 1.2 else {
            send(["realtimeInput":["video":["mimeType":"image/jpeg","data":data.base64EncodedString()]]])
            return
        }
        lastSignature = signature; lastPrompt = Date()
        if mode == .album { text("附图为当前镜头这一帧。请按实体相册规则介绍最新照片里的人和场景；如果仍是刚介绍过的同一张照片，不要重复，保持安静。",image:data,isObservation:true) }
        else if let contract, let raw = try? JSONEncoder().encode(contract), let json = String(data:raw,encoding:.utf8) {
            guidanceTurn = true
            onObservationFrame?(id,signature)
            let feedback = reviewReason.isEmpty ? "" : "上一组成片审核反馈：\(reviewReason)。这不是当前画面的结论，请结合新图看问题是否仍在。"
            text("FRAME \(id)\nframeID必须逐字复制上面完整编号，不能用图片文件名或自行编造。附图就是这一帧。应用当前生效合同：\(json)。\(feedback)根据附图调用report_capture_observation。达到合同要求就ready=true、issue=hold；完整可辨认且没有被裁切的小物体可以偏离正中央，合同没有要求居中时不要为了居中反复左右纠正。尚未满足合同才解释当前缺什么并给一个具体动作。只提交结构化观察，由应用统一播报动作，等待下一幅画面；不要口头重复或重建合同。",image:data,isObservation:true)
        }
    }
    private func handle(_ event: [String:Any], owner: Int) async {
        guard owner == generation else { return }
        if event["setupComplete"] != nil {
            do {
                try await audio.start()
                FamilyDiagnostics.shared.record("audio_route",audio.diagnostics)
                guard owner == generation else { audio.stop(); return }
                audio.onInput = { [weak self] data in
                    guard let self, self.connected else { return }
                    // Huiyan iPhone policy: suppress microphone during actual
                    // playback, local speech and the 900 ms acoustic tail.
                    if self.audio.microphoneBlocked {
                        self.blockedInputPackets += 1
                        if !self.endedMicrophoneStream {
                            self.send(["realtimeInput":["audioStreamEnd":true]])
                            self.endedMicrophoneStream = true
                        }
                        if Date().timeIntervalSince(self.lastEchoLog) >= 5 {
                            FamilyDiagnostics.shared.record("echo_guard",["blockedPackets":self.blockedInputPackets,"audio":self.audio.diagnostics])
                            self.lastEchoLog = Date(); self.blockedInputPackets = 0
                        }
                        return
                    }
                    self.endedMicrophoneStream = false
                    let rms = data.withUnsafeBytes { raw -> Double in
                        let samples = raw.bindMemory(to:Int16.self)
                        return sqrt(samples.reduce(0.0) { $0 + pow(Double($1)/32768,2) } / Double(max(1,samples.count)))
                    }
                    if rms > 0.012 { self.lastUserActivity = Date() }
                    self.send(["realtimeInput":["audio":["mimeType":"audio/pcm;rate=16000","data":data.base64EncodedString()]]])
                }
                audio.onDiagnostics = { details in FamilyDiagnostics.shared.record("audio_route",details) }
                audio.onInterruption = { [weak self] in self?.stop(); self?.status = "通话打断，已暂停。"; self?.onFailure?() }
                connected = true; connecting = false; status = "已连接"
                var parts: [[String:Any]] = [["text":"以下为已确认身份的家庭参考样板，不是当前镜头。只在这些身份里比对。"]]
                for profile in references {
                    parts.append(["text":"人物档案 \(profile.id)，称呼：\(profile.name)，附注：\(profile.notes)。以下图片均属于这个人物。"])
                    parts += profile.samples.map { ["inlineData":["mimeType":"image/jpeg","data":$0.base64EncodedString()]] }
                }
                send(["clientContent":["turns":[["role":"user","parts":parts]],"turnComplete":false]])
                if let initialContract, let bytes = try? JSONEncoder().encode(initialContract), let json = String(data:bytes,encoding:.utf8) {
                    text("恢复拍摄辅助。应用保留的生效合同：\(json)。简短告知继续拍摄，等待最新画面；不要重新提问拍什么或重建相同合同。")
                } else {
                    text(mode == .album ? "开始实时浏览纸质相册。请简短告诉我已准备好，等待当前镜头。" : "开始拍摄辅助。请问我主要想拍什么，听到我的诉求后通过工具提交拍摄合同。")
                }
            } catch { stop(); status = error.localizedDescription; onFailure?() }
        }
        if let content = event["serverContent"] as? [String:Any] {
            if mode == .album, content["modelTurn"] != nil || content["outputTranscription"] != nil {
                albumPromptGate.output(at:ProcessInfo.processInfo.systemUptime)
            }
            if content["interrupted"] as? Bool == true {
                FamilyDiagnostics.shared.record("live_interrupted",["assistant":outputTurn,"heard":inputTurn,"audio":audio.diagnostics])
                audio.reset(context:owner)
                // Wait for turnComplete before another automatic frame prompt.
                pendingPrompt = true; pendingGuidance = nil; interruptedTurn = true; outputTurn = ""
                albumPromptGate.clear()
                onObservationInvalidated?()
                announcements.removeAll(where:{ $0.frameID != nil })
                if speakingGuidance != nil { audio.cancelSpeech(); speakingGuidance = nil }
            }
            if let turn = content["modelTurn"] as? [String:Any], let parts = turn["parts"] as? [[String:Any]] {
                for part in parts {
                    if let inline = part["inlineData"] as? [String:Any], let base64 = inline["data"] as? String, let data = Data(base64Encoded:base64) {
                        // Capture has one speech owner: the application reads
                        // verified guidance and conversation transcription.
                        if mode == .album && !audio.isSpeaking && !guidanceTurn {
                            packetID += 1; audio.enqueue(id:packetID,context:owner,data:data,rate:24000,delay:0)
                            if pendingGuidance != nil { guidanceAudioPackets += 1 }
                        }
                    }
                }
            }
            if let output = content["outputTranscription"] as? [String:Any], let text = output["text"] as? String { transcript += text; outputTurn += text }
            if let input = content["inputTranscription"] as? [String:Any], let text = input["text"] as? String {
                heard += text
                inputTurn += text; lastUserActivity = Date()
                // Keep automatic scene prompts out of the user's spoken turn.
                if !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                    albumPromptGate.clear()
                    pendingPrompt = true; pendingGuidance = nil; onObservationInvalidated?()
                    announcements.removeAll(where:{ $0.frameID != nil })
                }
            }
            if content["turnComplete"] as? Bool == true {
                pendingPrompt = false
                albumPromptGate.clear()
                FamilyDiagnostics.shared.record("live_turn_complete",["assistant":outputTurn,"heard":inputTurn])
                if let guidance = pendingGuidance, guidanceAudioPackets == 0, !interruptedTurn {
                    queueAnnouncement(guidance)
                } else if mode == .capture, let response = CaptureSpeechPolicy.response(outputTurn,
                    requested:expectsConversation && !guidanceTurn,heard:inputTurn,interrupted:interruptedTurn) { announce(response) }
                pendingGuidance = nil; outputTurn = ""; inputTurn = ""
                guidanceTurn = false; expectsConversation = false; interruptedTurn = false
            }
        }
        if let tool = event["toolCall"] as? [String:Any], let calls = tool["functionCalls"] as? [[String:Any]] {
            for call in calls {
                guard owner == generation, let name = call["name"] as? String, let id = call["id"] as? String else { continue }
                if name == "report_capture_observation" { guidanceTurn = true; expectsConversation = false }
                let result = await onTool?(name,call["args"] as? [String:Any] ?? [:]) ?? ["accepted":false]
                guard owner == generation else { continue }
                send(["toolResponse":["functionResponses":[["id":id,"name":name,"response":result]]]])
                FamilyDiagnostics.shared.record("live_tool",["name":name,"args":call["args"] as? [String:Any] ?? [:],"result":result])
            }
        }
        if event["goAway"] != nil { stop(); status = "本次实时会话到期，已暂停。重新连接可继续。"; onFailure?() }
    }
    func announce(_ text: String) {
        // Local progress is derived from committed saves, never a model guess.
        queueAnnouncement(Announcement(text:text,frameID:nil))
    }
    private func queueAnnouncement(_ value: Announcement) {
        if let frameID = value.frameID {
            guard isGuidanceCurrent?(frameID) == true else { return }
            announcements.removeAll(where:{ $0.frameID != nil })
        }
        announcements.append(value)
        guard announcementTask == nil else { return }
        let owner = generation
        announcementTask = Task { [weak self] in
            guard let self else { return }
            defer { if owner == self.generation { self.announcementTask = nil } }
            while !self.announcements.isEmpty {
                // Drain the current utterance, preserving every save count.
                while self.pendingPrompt || self.audio.isPlaying || self.audio.isSpeaking {
                    do { try await Task.sleep(for:.milliseconds(100)) } catch { return }
                    guard owner == self.generation else { return }
                }
                guard !Task.isCancelled, owner == self.generation else { return }
                guard !self.announcements.isEmpty else { continue }
                let next = self.announcements.removeFirst()
                if let frameID = next.frameID, self.isGuidanceCurrent?(frameID) != true {
                    FamilyDiagnostics.shared.record("guidance_discarded",["frameID":frameID,"reason":"expired_before_speech"])
                    continue
                }
                self.speakingGuidance = next.frameID == nil ? nil : next.text
                if next.frameID != nil { self.lastGuidance = next.text; self.lastGuidanceAt = Date() }
                self.packetID += 1; self.audio.speak(id:self.packetID,text:next.text,rate:1)
                FamilyDiagnostics.shared.record("local_announcement",["text":next.text,"frameID":next.frameID ?? ""])
                // Let the synthesizer enter speaking before checking the queue.
                do { try await Task.sleep(for:.milliseconds(100)) } catch { return }
            }
        }
    }
    func ensureGuidance(_ text: String, frameID: String) {
        if let speakingGuidance, speakingGuidance != text, audio.isSpeaking {
            audio.cancelSpeech(); self.speakingGuidance = nil
        }
        // Drop queued old-frame actions even if this new action is throttled.
        announcements.removeAll(where:{ $0.frameID != nil })
        guard !text.isEmpty, text != lastGuidance || Date().timeIntervalSince(lastGuidanceAt) >= 10 else { return }
        pendingGuidance = Announcement(text:text,frameID:frameID); guidanceAudioPackets = 0
    }
    func reviewFeedback(_ reason: String, contract: CaptureContract) {
        reviewReason = reason
        FamilyDiagnostics.shared.record("review_feedback",["contractID":contract.id,"reason":reason])
    }
    func stop() {
        generation += 1; receiveTask?.cancel(); sendTask?.cancel()
        announcementTask?.cancel(); announcementTask = nil
        announcements = []
        receiveTask = nil; sendTask = nil
        socket?.cancel(with:.normalClosure,reason:nil); socket = nil
        audio.stop()
        connected = false; connecting = false; pendingPrompt = false
        albumPromptGate.clear()
        lastSignature = []; lastPrompt = .distantPast
        lastUserActivity = .distantPast; pendingGuidance = nil
        guidanceTurn = false
        expectsConversation = false; interruptedTurn = false; speakingGuidance = nil
        outputTurn = ""; inputTurn = ""; endedMicrophoneStream = false
        lastGuidance = ""; lastGuidanceAt = .distantPast
        reviewReason = ""
    }
}
