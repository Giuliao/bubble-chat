import VoiceFeature
import AVFoundation
import Foundation
import Speech
import ChatCore

// Owned by a single audio tap. Only throttled level samples and their capture times update the HUD.
private final class TapMeter {
    private var nextSample = 0.0
    func measure(_ buffer: AVAudioPCMBuffer) -> Double? {
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= nextSample else { return nil }
        nextSample = now + 1.0 / 25
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let stride = max(1, buffer.stride)
        var squares = 0.0, count = 0
        for i in Swift.stride(from: 0, to: Int(buffer.frameLength), by: 4) {
            let sample = Double(samples[i * stride])
            squares += sample * sample; count += 1
        }
        return VoiceFeedback.normalizedLevel(rms: sqrt(squares / Double(count)))
    }
}

@MainActor final class VoiceRecognition {
    enum Failure: String, Error { case permission, unsupported, unavailable, microphone, recognition, dictationDisabled, timeout }
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var token = UUID()

    static var microphone: VoicePermission {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined: return .pending
        case .authorized: return .allowed
        case .denied: return .denied
        default: return .restricted
        }
    }
    static var speech: VoicePermission {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .notDetermined: return .pending
        case .authorized: return .allowed
        case .denied: return .denied
        default: return .restricted
        }
    }
    static var authorized: Bool { microphone == .allowed && speech == .allowed }
    static var canRequest: Bool { microphone.canRequest || (microphone == .allowed && speech.canRequest) }
    static var canPrompt: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil &&
        Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil
    }
    static func authorize(statusChanged: () -> Void) async {
        guard canPrompt, !Task.isCancelled else { return }
        if microphone.canRequest { _ = await AVCaptureDevice.requestAccess(for: .audio) }
        guard !Task.isCancelled else { return }
        statusChanged()
        // If microphone access was refused, speech authorization alone cannot make recording work.
        guard microphone == .allowed else { return }
        if speech.canRequest {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                SFSpeechRecognizer.requestAuthorization { _ in continuation.resume() }
            }
        }
    }

    private var recognizer: SFSpeechRecognizer?

    struct Snapshot {
        let text: String
        let segments: [VoiceDraft.Segment]
        init(_ transcription: SFTranscription) {
            text = transcription.formattedString
            segments = transcription.segments.map {
                VoiceDraft.Segment(offset: $0.substringRange.location, start: $0.timestamp, duration: $0.duration)
            }
        }
    }

    func start(locale: Locale, level: @escaping (Double, TimeInterval) -> Void, partial: @escaping (Snapshot) -> Void,
               diagnostic: @escaping (String, Int) -> Void, completion: @escaping (Result<Snapshot, Failure>) -> Void) throws {
        cancel()
        guard Self.authorized else { throw Failure.permission }
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else { throw Failure.unsupported }
        guard recognizer.isAvailable else { throw Failure.unavailable }
        let engine = AVAudioEngine(), input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.microphone }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        self.engine = engine; self.request = request; self.recognizer = recognizer
        let meter = TapMeter(), token = self.token
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            if let value = meter.measure(buffer) {
                let sampledAt = ProcessInfo.processInfo.systemUptime
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.token == token, self.engine != nil else { return }
                    level(value, sampledAt)
                }
            }
            request.append(buffer)
        }
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let outcome: Result<Snapshot, Failure>
            let failure = error.map { $0 as NSError }
            if let result, result.isFinal { outcome = .success(Snapshot(result.bestTranscription)) }
            else if let failure {
                let issue = LocalSpeechIssue(error: failure)
                outcome = .failure(issue == .dictationDisabled ? .dictationDisabled : .recognition)
            } else {
                if let result {
                    let snapshot = Snapshot(result.bestTranscription)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.token == token else { return }
                        partial(snapshot)
                    }
                }
                return
            }
            let detail = failure.map { error in
                let knownDomains = ["kLSRErrorDomain", "kAFAssistantErrorDomain", "NSCocoaErrorDomain", "NSOSStatusErrorDomain"]
                return (knownDomains.contains(error.domain) ? error.domain : "other", error.code)
            }
            DispatchQueue.main.async {
                guard let self, self.token == token else { return }
                if case .failure = outcome, let detail { diagnostic(detail.0, detail.1) }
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
