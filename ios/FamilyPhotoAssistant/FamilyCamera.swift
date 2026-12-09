import AVFoundation
import UIKit
import SwiftUI

final class FamilyCamera: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "family.camera")
    private let images = AVCaptureVideoDataOutput()
    private let photos = AVCapturePhotoOutput()
    private let context = CIContext()
    private var configured = false
    private var lastFrame = Date.distantPast
    private var pending: CheckedContinuation<Data, Error>?
    private var device: AVCaptureDevice?
    @Published private(set) var torchOn = false
    @Published private(set) var torchAvailable = false
    var onFrame: ((Data, [UInt8], Bool) -> Void)?
    func start() async throws {
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        guard granted else { throw AppFailure.message("请在设置中允许使用摄像头。") }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void,Error>) in
            queue.async {
                do {
                    if !self.configured {
                        self.session.beginConfiguration()
                        defer { self.session.commitConfiguration() }
                        self.session.sessionPreset = .photo
                        // Live owns the shared microphone/playback audio session.
                        self.session.automaticallyConfiguresApplicationAudioSession = false
                        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else { throw AppFailure.message("后置摄像头不可用。") }
                        let input = try AVCaptureDeviceInput(device: camera)
                        try camera.lockForConfiguration()
                        if camera.isFocusModeSupported(.continuousAutoFocus) { camera.focusMode = .continuousAutoFocus }
                        if camera.isExposureModeSupported(.continuousAutoExposure) { camera.exposureMode = .continuousAutoExposure }
                        camera.isSubjectAreaChangeMonitoringEnabled = true
                        camera.unlockForConfiguration()
                        guard self.session.canAddInput(input), self.session.canAddOutput(self.images), self.session.canAddOutput(self.photos) else { throw AppFailure.message("摄像头暂时无法启动。") }
                        self.session.addInput(input); self.session.addOutput(self.images); self.session.addOutput(self.photos)
                        self.images.alwaysDiscardsLateVideoFrames = true
                        self.images.setSampleBufferDelegate(self, queue: self.queue)
                        self.images.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA]
                        if let connection = self.images.connection(with: .video), connection.isVideoOrientationSupported { connection.videoOrientation = .portrait }
                        if let connection = self.photos.connection(with: .video), connection.isVideoOrientationSupported { connection.videoOrientation = .portrait }
                        self.photos.maxPhotoQualityPrioritization = .quality
                        if let largest = camera.activeFormat.supportedMaxPhotoDimensions.max(by: { Int64($0.width)*Int64($0.height) < Int64($1.width)*Int64($1.height) }) {
                            self.photos.maxPhotoDimensions = largest
                        }
                        self.device = camera; self.configured = true
                        DispatchQueue.main.async { self.torchAvailable = camera.hasTorch }
                    }
                    if !self.session.isRunning { self.session.startRunning() }
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
    func setTorch(_ enabled: Bool) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void,Error>) in
            queue.async {
                do {
                    guard let device = self.device, device.hasTorch, device.isTorchAvailable else { throw AppFailure.message("补光灯暂时不可用，请先启动摄像头。") }
                    try device.lockForConfiguration()
                    defer { device.unlockForConfiguration() }
                    if enabled { try device.setTorchModeOn(level: min(0.6,AVCaptureDevice.maxAvailableTorchLevel)) }
                    else { device.torchMode = .off }
                    DispatchQueue.main.async { self.torchOn = enabled }
                    continuation.resume()
                } catch { continuation.resume(throwing:error) }
            }
        }
    }
    func stop() { queue.async {
        if let device = self.device, device.hasTorch, (try? device.lockForConfiguration()) != nil {
            device.torchMode = .off; device.unlockForConfiguration()
        }
        self.session.stopRunning()
        DispatchQueue.main.async { self.torchOn = false }
    } }
    func capture() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard self.session.isRunning, self.pending == nil else { continuation.resume(throwing: AppFailure.message("相机尚未就绪。")); return }
                guard let device = self.device, !device.isAdjustingFocus, !device.isAdjustingExposure else { continuation.resume(throwing:AppFailure.message("相机正在对焦或调整曝光，稳定后会继续拍摄。")); return }
                self.pending = continuation
                let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                settings.photoQualityPrioritization = .quality
                settings.maxPhotoDimensions = self.photos.maxPhotoDimensions
                self.photos.capturePhoto(with: settings, delegate: self)
            }
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        queue.async {
            let pending = self.pending; self.pending = nil
            if let error { pending?.resume(throwing: error) }
            else if let data = photo.fileDataRepresentation() { pending?.resume(returning: data) }
            else { pending?.resume(throwing: AppFailure.message("没有取得高清照片。")) }
        }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard Date().timeIntervalSince(lastFrame) >= 1, let pixel = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = Date()
        let image = CIImage(cvPixelBuffer: pixel)
        guard let cg = context.createCGImage(image, from: image.extent), let jpeg = try? UIImage(cgImage: cg).modelJPEG(maxDimension: 1024) else { return }
        let tiny = image.transformed(by: CGAffineTransform(scaleX: 16/image.extent.width, y: 16/image.extent.height))
        var signature = [UInt8](repeating: 0,count: 256)
        context.render(tiny, toBitmap: &signature, rowBytes: 16, bounds: CGRect(x:0,y:0,width:16,height:16), format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        let steady = device.map { !$0.isAdjustingFocus && !$0.isAdjustingExposure } ?? true
        onFrame?(jpeg,signature,steady)
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
    func makeUIView(context: Context) -> Preview { let view = Preview(); view.previewLayer.session = session; view.previewLayer.videoGravity = .resizeAspect; return view }
    func updateUIView(_ uiView: Preview, context: Context) {}
}
