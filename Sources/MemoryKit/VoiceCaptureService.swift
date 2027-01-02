@preconcurrency import AVFoundation
import Foundation
@preconcurrency import Speech

/// On-device push-to-talk / toggle voice transcription service for zero-friction brain-dumps.
@MainActor
public final class VoiceCaptureService: ObservableObject {
    @Published public private(set) var isRecording: Bool = false
    @Published public private(set) var liveTranscript: String = ""
    @Published public private(set) var audioLevel: Float = 0
    @Published public private(set) var statusMessage: String?

    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let recognizer: SFSpeechRecognizer?
    private var lastLevelPublishTime: CFAbsoluteTime = 0

    public init(locale: Locale = .current) {
        self.recognizer = SFSpeechRecognizer(locale: locale)
    }

    public func startRecording() async -> Bool {
        guard !isRecording else { return true }
        statusMessage = nil

        let speechAllowed = await requestSpeechAuthorization()
        guard speechAllowed else {
            statusMessage = "Speech Recognition permission denied. Enable in System Settings → Privacy & Security → Speech Recognition."
            return false
        }

        let micAllowed = await requestMicrophoneAuthorization()
        guard micAllowed else {
            statusMessage = "Microphone permission denied. Enable in System Settings → Privacy & Security → Microphone."
            return false
        }

        guard let recognizer, recognizer.isAvailable else {
            statusMessage = "On-device speech recognizer is currently unavailable."
            return false
        }

        stopRecordingInternal()

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        // Use a larger buffer (4096 frames ≈ 92ms) + 15 Hz UI throttle to minimize CPU/GPU wakeups.
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            let rms = Self.computeRMS(buffer: buffer)
            let now = CFAbsoluteTimeGetCurrent()
            Task { @MainActor [weak self] in
                guard let self else { return }
                if (now - self.lastLevelPublishTime) >= 0.066, abs(self.audioLevel - rms) >= 0.02 {
                    self.lastLevelPublishTime = now
                    self.audioLevel = rms
                }
            }
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            statusMessage = "Could not start microphone: \(error.localizedDescription)"
            stopRecordingInternal()
            return false
        }

        liveTranscript = ""
        isRecording = true

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let transcript = result?.bestTranscription.formattedString
            let errorMessage = error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let transcript {
                    self.liveTranscript = transcript
                }
                if let errorMessage, self.isRecording {
                    self.statusMessage = errorMessage
                    self.stopRecordingInternal()
                }
            }
        }

        return true
    }

    @discardableResult
    public func stopRecording() -> String {
        let finalText = liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        stopRecordingInternal()
        return finalText
    }

    private func stopRecordingInternal() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isRecording = false
        audioLevel = 0
    }

    private func requestSpeechAuthorization() async -> Bool {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current == .authorized { return true }
        if current == .denied || current == .restricted { return false }

        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    private func requestMicrophoneAuthorization() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    continuation.resume(returning: granted)
                }
            }
        @unknown default:
            return false
        }
    }

    nonisolated private static func computeRMS(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData?[0] else { return 0 }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<frameCount {
            let s = channelData[i]
            sum += s * s
        }
        let rms = sqrt(sum / Float(frameCount))
        return min(1.0, rms * 6.0)
    }
}
