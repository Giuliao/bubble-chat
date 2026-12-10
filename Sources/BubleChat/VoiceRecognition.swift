import AVFoundation
import Foundation
import Speech

@MainActor final class VoiceRecognition {
    enum Failure: String, Error { case permission, unsupported, unavailable, microphone, recognition }
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var token = UUID()

    static var authorized: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized && SFSpeechRecognizer.authorizationStatus() == .authorized
    }
    static func authorize() async -> Bool {
        // A bare swift run executable may not have the required privacy descriptions.
        guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil,
              Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil else { return false }
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        if microphone == .notDetermined {
            guard await AVCaptureDevice.requestAccess(for: .audio) else { return false }
        } else if microphone != .authorized { return false }
        guard !Task.isCancelled else { return false }
        let speech = SFSpeechRecognizer.authorizationStatus()
        if speech == .notDetermined {
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
            }
        }
        return speech == .authorized
    }

    private var recognizer: SFSpeechRecognizer?

    func start(locale: Locale, completion: @escaping (Result<String, Failure>) -> Void) throws {
        cancel()
        guard Self.authorized else { throw Failure.permission }
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else { throw Failure.unsupported }
        guard recognizer.isAvailable else { throw Failure.unavailable }
        let engine = AVAudioEngine(), input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.microphone }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.taskHint = .dictation
        self.engine = engine; self.request = request; self.recognizer = recognizer
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        let token = self.token
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let outcome: Result<String, Failure>
            if let result, result.isFinal { outcome = .success(result.bestTranscription.formattedString) }
            else if error != nil { outcome = .failure(.recognition) }
            else { return }
            DispatchQueue.main.async {
                guard let self, self.token == token else { return }
                self.cancel(); completion(outcome)
            }
        }
        do { engine.prepare(); try engine.start() }
        catch { cancel(); throw Failure.microphone }
    }

    func finishRecording() {
        stopInput()
        request?.endAudio()
    }

    private func stopInput() {
        guard let engine else { return }
        engine.stop(); engine.inputNode.removeTap(onBus: 0); self.engine = nil
    }

    func cancel() {
        token = UUID()
        stopInput(); request?.endAudio(); task?.cancel()
        task = nil; request = nil; recognizer = nil
    }
}
