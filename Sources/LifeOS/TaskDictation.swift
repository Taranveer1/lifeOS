import AVFoundation
import Speech
import SwiftUI

@MainActor final class TaskDictation: ObservableObject {
    @Published private(set) var listening = false
    private var engine: AVAudioEngine?
    private var task: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var generation = UUID()

    func start(onText: @escaping (String) -> Void, onError: @escaping (String) -> Void) async {
        stop()
        let current = generation
        let authorization = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard generation == current else { return }
        guard authorization == .authorized, await AVCaptureDevice.requestAccess(for: .audio) else {
            onError("Allow microphone and speech recognition access in System Settings to dictate a task.")
            return
        }
        guard generation == current else { return }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            onError("On-device dictation is unavailable for the current speech language.")
            return
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { onError("Choose a microphone in Sound settings."); return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        self.engine = engine
        self.request = request
        Self.installTap(input, format: format, request: request)
        do { try engine.start() } catch { stop(); onError(error.localizedDescription); return }
        listening = true
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                if let result { onText(result.bestTranscription.formattedString) }
                if result?.isFinal == true || error != nil {
                    self.stop()
                    if let error, result == nil { onError(error.localizedDescription) }
                }
            }
        }
    }

    private nonisolated static func installTap(_ input: AVAudioInputNode, format: AVAudioFormat, request: SFSpeechAudioBufferRecognitionRequest) {
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
    }

    func stop() {
        generation = UUID()
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        engine = nil
        listening = false
    }
}
