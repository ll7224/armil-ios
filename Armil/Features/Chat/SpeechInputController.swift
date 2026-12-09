#if os(iOS) && canImport(Speech) && canImport(AVFoundation) && canImport(SwiftUI)
import AVFoundation
import Foundation
import Observation
import Speech

private final class SpeechRequestBox: @unchecked Sendable {
    let request: SFSpeechAudioBufferRecognitionRequest
    init(_ request: SFSpeechAudioBufferRecognitionRequest) {
        self.request = request
    }
}

/// Native iOS on-device speech-to-text controller (`Speech` + `AVAudioEngine`).
/// Streams live partial transcription for user review in `ComposerBar` — never auto-sends.
@Observable
@MainActor
public final class SpeechInputController {
    public var isRecording: Bool = false
    public var transcript: String = ""
    public var errorMessage: String?

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var sessionToken: UUID = UUID()

    public init() {}

    public func toggle(language: ArmilLanguage) async -> String? {
        if isRecording {
            return stopAndFinalize()
        } else {
            await start(language: language)
            return nil
        }
    }

    public func start(language: ArmilLanguage) async {
        errorMessage = nil
        transcript = ""

        let speechStatus = await requestSpeechAuthorization()
        guard speechStatus == .authorized else {
            errorMessage = language.t(
                "请在系统设置中允许 Armil 使用语音识别权限。",
                "Enable Speech Recognition permission for Armil in iOS Settings."
            )
            return
        }

        let micGranted = await AVAudioApplication.requestRecordPermission()
        guard micGranted else {
            errorMessage = language.t(
                "请在系统设置中允许 Armil 使用麦克风权限。",
                "Enable Microphone permission for Armil in iOS Settings."
            )
            return
        }

        let preferredLocale = Locale(identifier: language == .zhHans ? "zh-CN" : "en-US")
        let recognizer = SFSpeechRecognizer(locale: preferredLocale) ?? SFSpeechRecognizer()
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = language.t(
                "当前设备暂不可用语音识别服务。",
                "Speech recognition is currently unavailable on this device."
            )
            return
        }

        teardownAudio()
        let activeToken = UUID()
        sessionToken = activeToken

        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        recognitionRequest = request

        let engine = AVAudioEngine()
        audioEngine = engine
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        let requestBox = SpeechRequestBox(request)

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            requestBox.request.append(buffer)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            teardownAudio()
            errorMessage = error.localizedDescription
            return
        }

        isRecording = true

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let errText = error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self, self.sessionToken == activeToken else { return }
                if let text {
                    self.transcript = text
                }
                if isFinal || errText != nil {
                    if let errText, self.transcript.isEmpty, self.isRecording {
                        self.errorMessage = errText
                    }
                    self.teardownAudio()
                    self.isRecording = false
                }
            }
        }
    }

    public func stopAndFinalize() -> String {
        let captured = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        sessionToken = UUID()
        recognitionRequest?.endAudio()
        teardownAudio()
        isRecording = false
        transcript = ""
        errorMessage = nil
        return captured
    }

    public func cancel() {
        sessionToken = UUID()
        teardownAudio()
        isRecording = false
        transcript = ""
        errorMessage = nil
    }

    private func teardownAudio() {
        if let engine = audioEngine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current != .notDetermined {
            return current
        }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }
}
#endif
