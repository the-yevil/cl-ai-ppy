import AppKit
@preconcurrency import AVFoundation
import CoreAudio
import Foundation
@preconcurrency import Speech

/// Ambient voice & meeting listener designed around real macOS audio constraints:
/// 1. **Meeting Auto-Detect (`meetingAutoDetect`)** uses a passive CoreAudio property check
///    (`kAudioDevicePropertyDeviceIsRunningSomewhere`) — opens ZERO audio taps when idle,
///    so there is NO orange menu-bar mic dot while coding and NO AirPods A2DP quality drop.
/// 2. **Armed Audio Sessions** bind to the Built-in Mac Microphone whenever Bluetooth output
///    (AirPods) is active so stereo A2DP playback stays crisp.
/// 3. **Rolling 45-second on-device `SFSpeechRecognizer` chunks** with RMS Voice Activity Detection
///    avoid Apple's ~60s speech session limit while keeping idle CPU minimal.
@MainActor
public final class AmbientVoiceListener: ObservableObject {
    private static let maxChunkDurationSeconds: TimeInterval = 45.0
    private static let silenceFlushSeconds: TimeInterval = 3.8
    private static let vadRMSThreshold: Float = 0.018

    private static let conferencingApps: [String: String] = [
        "us.zoom.xos": "Zoom",
        "com.microsoft.teams2": "Microsoft Teams",
        "com.microsoft.teams": "Microsoft Teams",
        "com.apple.FaceTime": "FaceTime",
        "Cisco-Systems.Spark": "Webex",
        "com.hnc.Discord": "Discord",
        "com.tinyspeck.slackmacgap": "Slack",
    ]

    @Published public private(set) var mode: AmbientVoiceMode = .meetingAutoDetect
    @Published public private(set) var isMicTapActive: Bool = false
    @Published public private(set) var isMuted: Bool = false
    @Published public private(set) var activeMeetingApp: String?
    @Published public private(set) var livePartialTranscript: String = ""
    @Published public private(set) var statusMessage: String?

    public var onMeetingDetected: (@MainActor (_ appName: String) -> Void)?
    public var onMeetingEnded: (@MainActor (_ appName: String, _ durationSeconds: TimeInterval) -> Void)?
    public var onUtterance: (@MainActor (_ text: String, _ isMeeting: Bool, _ appName: String?) -> Void)?

    private final class AudioTapGateBox: @unchecked Sendable {
        private let lock = NSLock()
        private var request: SFSpeechAudioBufferRecognitionRequest?
        private var lastSpeechTime: CFAbsoluteTime = 0
        private var muted: Bool = false

        func setRequest(_ newRequest: SFSpeechAudioBufferRecognitionRequest?) {
            lock.lock()
            request = newRequest
            lock.unlock()
        }

        func setMuted(_ isMuted: Bool) {
            lock.lock()
            muted = isMuted
            lock.unlock()
        }

        func lastSpeechAgeSeconds(now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> TimeInterval? {
            lock.lock()
            defer { lock.unlock() }
            guard lastSpeechTime > 0 else { return nil }
            return now - lastSpeechTime
        }

        func resetSpeechTimestamp() {
            lock.lock()
            lastSpeechTime = 0
            lock.unlock()
        }

        func handleAudioBuffer(_ buffer: AVAudioPCMBuffer, rms: Float, threshold: Float) {
            let now = CFAbsoluteTimeGetCurrent()
            lock.lock()
            guard !muted, let req = request else {
                lock.unlock()
                return
            }
            let shouldAppend: Bool
            if rms >= threshold {
                lastSpeechTime = now
                shouldAppend = true
            } else if lastSpeechTime > 0 && (now - lastSpeechTime) <= 1.2 {
                shouldAppend = true
            } else {
                shouldAppend = false
            }
            lock.unlock()

            if shouldAppend {
                req.append(buffer)
            }
        }
    }

    private let recognizer: SFSpeechRecognizer?
    private let tapGate = AudioTapGateBox()
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    private var meetingWatchTimer: Timer?
    private var chunkRollTimer: Timer?
    private var meetingStartedAt: Date?
    private var chunkStartedAt: Date?
    private var lastFlushedPrefixCount: Int = 0

    public init(locale: Locale = .current) {
        self.recognizer = SFSpeechRecognizer(locale: locale)
    }

    public func configure(mode: AmbientVoiceMode, autoEngageOnMeeting: Bool) {
        let previousMode = self.mode
        self.mode = mode

        switch mode {
        case .off:
            stopMeetingWatcher()
            stopAudioCaptureSession()

        case .meetingAutoDetect:
            if previousMode == .armedDeskWakePhrase || previousMode == .armedDeskFull {
                if activeMeetingApp == nil {
                    stopAudioCaptureSession()
                }
            }
            startMeetingWatcher(autoEngage: autoEngageOnMeeting)

        case .armedDeskWakePhrase, .armedDeskFull:
            startMeetingWatcher(autoEngage: autoEngageOnMeeting)
            if !isMuted {
                Task { @MainActor [weak self] in
                    await self?.startAudioCaptureSession()
                }
            }
        }
    }

    public func toggleMute() {
        setMuted(!isMuted)
    }

    public func setMuted(_ muted: Bool) {
        isMuted = muted
        tapGate.setMuted(muted)
        if muted {
            flushCurrentTranscriptChunk()
            stopAudioCaptureSession()
        } else if mode == .armedDeskWakePhrase || mode == .armedDeskFull || activeMeetingApp != nil {
            Task { @MainActor [weak self] in
                await self?.startAudioCaptureSession()
            }
        }
    }

    /// Manually starts listening for an active detected meeting (e.g., when user clicks "Capture" on call pill).
    public func engageForActiveMeeting() {
        guard !isMuted else { return }
        Task { @MainActor [weak self] in
            await self?.startAudioCaptureSession()
        }
    }

    public func stopAll() {
        stopMeetingWatcher()
        flushCurrentTranscriptChunk()
        stopAudioCaptureSession()
        activeMeetingApp = nil
        meetingStartedAt = nil
    }

    // MARK: - Passive CoreAudio Meeting Watcher (Zero Mic Tap / Zero Orange Dot)

    private func startMeetingWatcher(autoEngage: Bool) {
        meetingWatchTimer?.invalidate()
        // Lightweight 4s poll of CoreAudio `DeviceIsRunningSomewhere` — opens zero audio streams.
        meetingWatchTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkPassiveMeetingState(autoEngage: autoEngage)
            }
        }
    }

    private func stopMeetingWatcher() {
        meetingWatchTimer?.invalidate()
        meetingWatchTimer = nil
    }

    private func checkPassiveMeetingState(autoEngage: Bool) {
        // If our own audio tap is the ONLY thing using the mic, rely on whether a conferencing app is running + front/active.
        let externalMicRunning = Self.isDefaultInputDeviceRunningSomewhere()
        let detectedApp = Self.detectRunningConferencingApp()

        let inCallNow: Bool
        if isMicTapActive {
            inCallNow = (activeMeetingApp != nil && detectedApp != nil)
        } else {
            inCallNow = externalMicRunning && (detectedApp != nil)
        }

        if inCallNow, let appName = detectedApp {
            if activeMeetingApp == nil {
                activeMeetingApp = appName
                meetingStartedAt = Date()
                if autoEngage && !isMuted {
                    Task { @MainActor [weak self] in
                        await self?.startAudioCaptureSession()
                    }
                } else {
                    onMeetingDetected?(appName)
                }
            }
        } else if let endedApp = activeMeetingApp {
            let duration = meetingStartedAt.map { Date().timeIntervalSince($0) } ?? 0
            flushCurrentTranscriptChunk()
            if mode == .meetingAutoDetect {
                stopAudioCaptureSession()
            }
            activeMeetingApp = nil
            meetingStartedAt = nil
            onMeetingEnded?(endedApp, duration)
        }
    }

    // MARK: - Armed On-Device Speech Session (VAD + 45s Rolling Window + AirPods A2DP Guard)

    public func startAudioCaptureSession() async {
        guard !isMicTapActive, !isMuted else { return }
        guard await ensurePermissions() else { return }
        guard let recognizer, recognizer.isAvailable else {
            statusMessage = "On-device speech recognizer unavailable."
            return
        }

        let engine = AVAudioEngine()
        // Protect AirPods stereo A2DP: if output is Bluetooth, route input tap to Built-in Mac Mic!
        Self.preferBuiltInMicIfBluetoothOutputActive(on: engine)

        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            statusMessage = "No valid audio input format."
            return
        }

        audioEngine = engine
        startNewRecognitionChunk()

        let gate = tapGate
        let threshold = Self.vadRMSThreshold
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            let rms = Self.computeRMS(buffer: buffer)
            gate.handleAudioBuffer(buffer, rms: rms, threshold: threshold)
        }

        engine.prepare()
        do {
            try engine.start()
            isMicTapActive = true
            statusMessage = nil
        } catch {
            statusMessage = "Could not start ambient mic: \(error.localizedDescription)"
            stopAudioCaptureSession()
            return
        }

        chunkRollTimer?.invalidate()
        chunkRollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.maintainRollingChunk()
            }
        }
    }

    private func startNewRecognitionChunk() {
        tapGate.setRequest(nil)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil

        guard let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        recognitionRequest = request
        tapGate.setRequest(request)
        tapGate.resetSpeechTimestamp()
        chunkStartedAt = Date()
        livePartialTranscript = ""
        lastFlushedPrefixCount = 0

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let formatted = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let hasError = error != nil
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let formatted, !formatted.isEmpty {
                    self.livePartialTranscript = formatted
                }
                if isFinal || hasError {
                    self.flushCurrentTranscriptChunk()
                }
            }
        }
    }

    private func maintainRollingChunk() {
        guard isMicTapActive else { return }
        let now = Date()

        // 1. Flush utterance after natural silence pause (>= 3.8s quiet)
        if !livePartialTranscript.isEmpty,
           let silenceAge = tapGate.lastSpeechAgeSeconds(),
           silenceAge >= Self.silenceFlushSeconds {
            flushCurrentTranscriptChunk()
            startNewRecognitionChunk()
            return
        }

        // 2. Roll recognition session at 45s to stay well below Apple's ~60s limit
        if let started = chunkStartedAt,
           now.timeIntervalSince(started) >= Self.maxChunkDurationSeconds {
            flushCurrentTranscriptChunk()
            startNewRecognitionChunk()
        }
    }

    private func flushCurrentTranscriptChunk() {
        let full = livePartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard full.count > lastFlushedPrefixCount else {
            livePartialTranscript = ""
            lastFlushedPrefixCount = 0
            return
        }

        let startIdx = full.index(full.startIndex, offsetBy: min(lastFlushedPrefixCount, full.count))
        let delta = String(full[startIdx...]).trimmingCharacters(in: .whitespacesAndNewlines)
        livePartialTranscript = ""
        lastFlushedPrefixCount = 0

        guard delta.count >= 6 else { return }

        let isMeeting = activeMeetingApp != nil
        if !isMeeting && mode == .armedDeskWakePhrase {
            let wake = CommitmentGate.stripWakePhrase(delta)
            guard wake.matched else { return }
            onUtterance?("Remind me to " + wake.stripped, false, nil)
        } else {
            onUtterance?(delta, isMeeting, activeMeetingApp)
        }
    }

    private func stopAudioCaptureSession() {
        chunkRollTimer?.invalidate()
        chunkRollTimer = nil
        if let engine = audioEngine {
            if engine.isRunning {
                engine.stop()
            }
            engine.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil
        tapGate.setRequest(nil)
        tapGate.resetSpeechTimestamp()
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isMicTapActive = false
        livePartialTranscript = ""
        chunkStartedAt = nil
    }

    // MARK: - CoreAudio Hardware Inspection Helpers

    private static func isDefaultInputDeviceRunningSomewhere() -> Bool {
        guard let inputID = defaultAudioDeviceID(isInput: true) else { return false }
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(inputID, &addr, 0, nil, &size, &running)
        return status == noErr && running != 0
    }

    private static func preferBuiltInMicIfBluetoothOutputActive(on engine: AVAudioEngine) {
        guard let outID = defaultAudioDeviceID(isInput: false),
              let outTransport = deviceTransportType(outID),
              (outTransport == kAudioDeviceTransportTypeBluetooth || outTransport == kAudioDeviceTransportTypeBluetoothLE),
              let builtInMicID = findBuiltInMicrophoneDeviceID(),
              let audioUnit = engine.inputNode.audioUnit else {
            return
        }
        var targetID = builtInMicID
        _ = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &targetID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
    }

    private static func defaultAudioDeviceID(isInput: Bool) -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    private static func deviceTransportType(_ deviceID: AudioDeviceID) -> UInt32? {
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &transport)
        return status == noErr ? transport : nil
    }

    private static func findBuiltInMicrophoneDeviceID() -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var byteSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &byteSize) == noErr,
              byteSize > 0 else {
            return nil
        }
        let count = Int(byteSize) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &byteSize, &ids) == noErr else {
            return nil
        }

        for id in ids {
            guard deviceTransportType(id) == kAudioDeviceTransportTypeBuiltIn else { continue }
            var streamSize: UInt32 = 0
            var streamAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectGetPropertyDataSize(id, &streamAddr, 0, nil, &streamSize) == noErr,
               streamSize > 0 {
                return id
            }
        }
        return nil
    }

    private static func detectRunningConferencingApp() -> String? {
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
            if let bundleID = app.bundleIdentifier,
               let knownName = conferencingApps[bundleID] {
                return knownName
            }
        }
        return nil
    }

    // MARK: - Permissions & DSP

    private func ensurePermissions() async -> Bool {
        let speechOK: Bool = await {
            let current = SFSpeechRecognizer.authorizationStatus()
            if current == .authorized { return true }
            if current == .denied || current == .restricted { return false }
            return await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { status in
                    cont.resume(returning: status == .authorized)
                }
            }
        }()
        guard speechOK else {
            statusMessage = "Speech Recognition permission denied."
            return false
        }

        let micOK: Bool = await {
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return true
            case .denied, .restricted: return false
            case .notDetermined:
                return await withCheckedContinuation { cont in
                    AVCaptureDevice.requestAccess(for: .audio) { ok in
                        cont.resume(returning: ok)
                    }
                }
            @unknown default: return false
            }
        }()
        if !micOK {
            statusMessage = "Microphone permission denied."
        }
        return micOK
    }

    nonisolated private static func computeRMS(buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0] else { return 0 }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<n {
            let s = data[i]
            sum += s * s
        }
        return sqrt(sum / Float(n))
    }
}
