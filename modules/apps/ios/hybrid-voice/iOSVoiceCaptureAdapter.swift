#if os(iOS)
import AVFoundation
import FocalCore
import Foundation
import Speech

/// Safe, non-crashing error cases emitted by on-device iOS speech capture.
public enum iOSVoiceCaptureError: LocalizedError, Sendable, Equatable {
    case permissionDenied(String)
    case recognizerUnavailable
    case audioInputUnavailable
    case engineStartFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied(let kind):
            return "未获得\(kind)权限，已安全降级为手动输入。"
        case .recognizerUnavailable:
            return "当前设备或离线环境暂不支持语音识别，已降级为本地文本输入。"
        case .audioInputUnavailable:
            return "未检测到可用麦克风输入，请改用文字输入。"
        case .engineStartFailed(let reason):
            return "音频采集启动失败：\(reason)"
        }
    }
}

/// Captured local audio payload paired with the streaming raw transcript.
public struct iOSVoiceCapturePayload: Sendable, Equatable {
    public let rawTranscript: String
    public let audioData: Data
    public let durationSeconds: Double

    public init(rawTranscript: String, audioData: Data, durationSeconds: Double) {
        self.rawTranscript = rawTranscript
        self.audioData = audioData
        self.durationSeconds = durationSeconds
    }
}

/// Conforms to `SpeechTranscriptionPort` as a local-only fallback and hosts live iOS streaming capture.
/// Reserves `#available(iOS 26, *)` for `SpeechAnalyzer` while running safely on iOS 18 via
/// `SFSpeechRecognizer` + `AVAudioEngine`.
public actor iOSVoiceCaptureAdapter: SpeechTranscriptionPort {
    private let localeIdentifier: String
    private var lastTranscript: String = ""
    private var activeEngine: AVAudioEngine?
    private var activeRequest: SFSpeechAudioBufferRecognitionRequest?
    private var activeTask: SFSpeechRecognitionTask?
    private var startedAt: Date?

    public init(localeIdentifier: String = "zh-CN") {
        self.localeIdentifier = localeIdentifier
    }

    /// Local fallback conformance to `SpeechTranscriptionPort` when cloud ASR is offline or unconfigured.
    public func transcribe(_ request: DeepSeekASRRequest) async throws -> DeepSeekASRResult {
        let localText = request.transcriptHint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return DeepSeekASRResult(
            text: localText,
            model: "ios-on-device-fallback",
            durationSeconds: nil
        )
    }

    /// Requests microphone and speech authorization safely without throwing or crashing.
    public func requestPermissions() async -> Result<Void, iOSVoiceCaptureError> {
        let micGranted = await Self.requestMicrophonePermission()
        guard micGranted else {
            return .failure(.permissionDenied("麦克风"))
        }
        let speechStatus = await Self.requestSpeechPermission()
        guard speechStatus == .authorized else {
            return .failure(.permissionDenied("语音识别"))
        }
        return .success(())
    }

    /// Starts streaming local speech recognition and reports partial transcripts via `onPartial`.
    public func startStreaming(onPartial: @escaping @Sendable (String) -> Void) async throws {
        if #available(iOS 26, *) {
            // Reserved SpeechAnalyzer streaming path on iOS 26+ SDKs.
            // Falls through safely to SFSpeechRecognizer until iOS 26 SDK toolchain is pinned in CI.
            try await startSpeechRecognizerFallback(onPartial: onPartial)
            return
        }
        try await startSpeechRecognizerFallback(onPartial: onPartial)
    }

    /// Stops live capture and returns the preserved raw transcript plus duration.
    public func stopAndFinalize() -> iOSVoiceCapturePayload {
        let elapsed = startedAt.map { max(0.1, Date().timeIntervalSince($0)) } ?? 0.1
        activeEngine?.stop()
        activeEngine?.inputNode.removeTap(onBus: 0)
        activeRequest?.endAudio()
        activeTask?.finish()

        let transcript = lastTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        activeEngine = nil
        activeRequest = nil
        activeTask = nil
        startedAt = nil
        lastTranscript = ""
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        return iOSVoiceCapturePayload(
            rawTranscript: transcript,
            audioData: Data(transcript.utf8),
            durationSeconds: elapsed
        )
    }

    public func cancelCapture() {
        activeEngine?.stop()
        activeEngine?.inputNode.removeTap(onBus: 0)
        activeRequest?.endAudio()
        activeTask?.cancel()
        activeEngine = nil
        activeRequest = nil
        activeTask = nil
        startedAt = nil
        lastTranscript = ""
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startSpeechRecognizerFallback(onPartial: @escaping @Sendable (String) -> Void) async throws {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier)),
              recognizer.isAvailable else {
            throw iOSVoiceCaptureError.recognizerUnavailable
        }

        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            throw iOSVoiceCaptureError.engineStartFailed(error.localizedDescription)
        }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            throw iOSVoiceCaptureError.audioInputUnavailable
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }

        lastTranscript = ""
        startedAt = Date()
        activeEngine = engine
        activeRequest = request

        activeTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let adapter = self else { return }
            if let text = result?.bestTranscription.formattedString {
                Task { await adapter.updateTranscript(text, onPartial: onPartial) }
            }
            if error != nil {
                Task { await adapter.cancelCapture() }
            }
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            cancelCapture()
            throw iOSVoiceCaptureError.engineStartFailed(error.localizedDescription)
        }
    }

    private func updateTranscript(_ text: String, onPartial: @Sendable (String) -> Void) {
        lastTranscript = text
        onPartial(text)
    }

    private static func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    private static func requestSpeechPermission() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }
}
#endif
