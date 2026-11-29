import SwiftUI
import AVFoundation
import Vision

// Session configuration, frame recognition and teardown share one serial queue.
private final class GroceryCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    let queue = DispatchQueue(label: "app.lifeos.grocery-camera")
    var onScan: (GroceryBarcode) -> Void = { _ in }
    var onError: (String) -> Void = { _ in }
    private var stopped = false
    private var lastFrame: Double = -.infinity
    func start() {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            self.queue.async {
                guard !self.stopped else { return }
                guard granted else { self.onError("Camera access is off. Allow LifeOS in Privacy & Security → Camera, or scan a photo."); return }
                do {
                    guard let camera = AVCaptureDevice.default(for: .video) else { throw PlannerError.message("No camera found. Scan a photo or enter the printed barcode.") }
                    let input = try AVCaptureDeviceInput(device: camera)
                    let output = AVCaptureVideoDataOutput()
                    output.alwaysDiscardsLateVideoFrames = true
                    guard self.session.canAddInput(input) else { throw PlannerError.message("Camera input is unavailable.") }
                    self.session.addInput(input)
                    guard self.session.canAddOutput(output) else { throw PlannerError.message("Camera capture is unavailable.") }
                    self.session.addOutput(output)
                    output.setSampleBufferDelegate(self, queue: self.queue)
                    self.session.startRunning()
                } catch { self.onError(error.localizedDescription) }
            }
        }
    }
    func stop() {
        queue.async {
            self.stopped = true
            if self.session.isRunning { self.session.stopRunning() }
        }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard !stopped, time-lastFrame >= 0.3, let pixel = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = time
        if let code = try? GroceryBarcode.detect(in: VNImageRequestHandler(cvPixelBuffer: pixel)) {
            stopped = true
            onScan(code)
        }
    }
}

struct GroceryCamera: NSViewRepresentable {
    var scanned: (GroceryBarcode) -> Void
    var failed: (String) -> Void
    final class Preview: NSView {
        fileprivate let capture = GroceryCapture()
        fileprivate var cameraLayer: AVCaptureVideoPreviewLayer!
        override func layout() { super.layout(); cameraLayer?.frame = bounds }
    }
    func makeNSView(context: Context) -> Preview {
        let view = Preview()
        view.wantsLayer = true
        let preview = AVCaptureVideoPreviewLayer(session: view.capture.session)
        preview.videoGravity = .resizeAspectFill
        view.cameraLayer = preview
        view.layer?.addSublayer(preview)
        view.capture.onScan = { result in DispatchQueue.main.async { scanned(result) } }
        view.capture.onError = { error in DispatchQueue.main.async { failed(error) } }
        view.capture.start()
        return view
    }
    func updateNSView(_ view: Preview, context: Context) {}
    static func dismantleNSView(_ view: Preview, coordinator: ()) { view.capture.stop() }
}
