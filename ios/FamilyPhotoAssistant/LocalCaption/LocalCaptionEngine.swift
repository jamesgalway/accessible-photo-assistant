import Foundation

/// The same pinned 1B image runtime used by Huiyan; separate app/state/KV cache.
final class LocalCaptionEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label:"family.caption",qos:.userInitiated)
    private let cancellation = huiyan_local_cancel_create()!
    private var context: OpaquePointer?
    private let lock = NSLock()
    private var revision = 0
    private let system = "你为视障者写照片的一句简短中文描述。只讲当前图里最主要的人、动物或物体及动作或位置，约二十到三十字。不猜姓名、关系、地点和图片外的事，不读拍摄时间。看不清就如实说看不清。只输出描述正文，不输出思考、标题或JSON。"
    deinit { if let context { mb_mtmd_free(context) }; huiyan_local_cancel_free(cancellation) }
    private func nextRevision() -> Int {
        lock.lock(); defer { lock.unlock() }
        revision += 1; huiyan_local_cancel_request(cancellation); return revision
    }
    private func begin(_ ticket: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard ticket == revision else { return false }
        huiyan_local_cancel_reset(cancellation,0); return true
    }
    private func cancel(_ ticket: Int) {
        lock.lock(); defer { lock.unlock() }
        if ticket == revision { revision += 1; huiyan_local_cancel_request(cancellation) }
    }
    func cancel() { _ = nextRevision() }
    func unload() async {
        cancel()
        await withCheckedContinuation { continuation in queue.async { [self] in
            if let context { mb_mtmd_free(context) }; context = nil; continuation.resume()
        } }
    }
    func caption(_ jpeg: Data, directory: URL) async throws -> String {
        let ticket = nextRevision()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".jpg")
                    defer { try? FileManager.default.removeItem(at:file) }
                    do {
                        guard begin(ticket) else { throw CancellationError() }
                        if context == nil {
                            var params = mb_mtmd_params_default()
                            params.n_predict = 96; params.n_ctx = 2048; params.n_ubatch = 256
                            params.temperature = 0; params.image_max_slice_nums = 1
                            params.moe_slot_bank = 0; params.moe_decode_window = 0
                            params.moe_lookahead_prefetch_depth = 0; params.moe_prewarm_level = 0; params.spec_draft_n_max = 0
                            let model = directory.appendingPathComponent("MiniCPM-V-4_7-1B-Q4_K_M.gguf").path
                            let vision = directory.appendingPathComponent("mmproj-model-f16.gguf").path
                            let created = model.withCString { model in vision.withCString { mb_mtmd_init(model,$0,nil,nil,&params) } }
                            guard let created else { throw AppFailure.message("本地1B加载失败："+String(cString:mb_mtmd_last_init_error())) }
                            mb_mtmd_set_model_version(created,471); mb_mtmd_set_enable_thinking(created,false)
                            mb_mtmd_local_set_abort(created,huiyan_local_should_abort,cancellation)
                            mb_mtmd_local_set_vision_resident(created,true)
                            guard system.withCString({ mb_mtmd_local_prepare_system(created,$0) }) else { mb_mtmd_free(created); throw AppFailure.message("本地简述规则加载失败。") }
                            context = created
                        }
                        guard let context, mb_mtmd_local_restore_system(context) else { throw AppFailure.message("本地简述未能清除上一张照片。") }
                        try jpeg.write(to:file)
                        guard file.path.withCString({ mb_mtmd_prefill_image(context,$0) }) == 0,
                              mb_mtmd_prewarm_after_image(context) == 0 else { throw AppFailure.message("本地1B无法读取当前图片。") }
                        guard "请用一句中文简述这张照片。".withCString({ text in "user".withCString { mb_mtmd_prefill_text(context,text,$0) } }) == 0 else { throw AppFailure.message("本地1B未能开始简述。") }
                        var text = ""
                        for _ in 0..<96 {
                            if huiyan_local_should_abort(cancellation) { throw CancellationError() }
                            let output = mb_mtmd_loop(context)
                            if let token = output.token { text += String(cString:token); mb_mtmd_string_free(token) }
                            if output.is_end || (text.count > 5 && text.last.map { "。！？\n".contains($0) } == true) { break }
                        }
                        let result = text.trimmingCharacters(in:.whitespacesAndNewlines)
                        guard !result.isEmpty else { throw AppFailure.message("本地1B没有返回照片简述。") }
                        continuation.resume(returning:result)
                    } catch { continuation.resume(throwing:error) }
                }
            }
        } onCancel: { self.cancel(ticket) }
    }
}
