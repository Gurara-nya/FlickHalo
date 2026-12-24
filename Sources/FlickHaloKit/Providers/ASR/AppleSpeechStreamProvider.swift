import AVFoundation
import Foundation
import Speech

/// Streams Apple Speech results and renews long-running recognition requests.
public final class AppleSpeechStreamSession: SpeechStreamSession, @unchecked Sendable {
    public var needsCloudAudio: Bool { false }
    private static let rolloverIntervalSeconds: TimeInterval = 48.0

    private let lock = NSLock()
    private let recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation: Int = 0
    private var activeTaskStartTime = Date()
    private var completion = AsyncStream<Void>.makeStream()
    private var needsNewRequest = false
    private var recognitionError: String?

    private var committedPrefix: String = ""
    private var latestHypothesis: String = ""
    private var isStopped: Bool = false
    private let contextualStrings: [String]
    private let onEvent: @Sendable (SpeechStreamEvent) -> Void

    public init(
        localeIdentifier: String,
        contextualStrings: [String],
        onEvent: @escaping @Sendable (SpeechStreamEvent) -> Void
    ) {
        self.recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier))
        self.contextualStrings = contextualStrings
        self.onEvent = onEvent
    }

    public static func requestAuthorization() async -> Bool {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current == .authorized { return true }
        if current == .denied || current == .restricted { return false }

        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    public func start() throws {
        guard let recognizer, recognizer.isAvailable else {
            throw AppleSpeechError.recognizerUnavailable
        }
        startRecognitionTask(using: recognizer)
    }

    private func startRecognitionTask(using recognizer: SFSpeechRecognizer) {
        let newRequest = SFSpeechAudioBufferRecognitionRequest()
        newRequest.taskHint = .dictation
        newRequest.shouldReportPartialResults = true
        newRequest.addsPunctuation = true
        if !contextualStrings.isEmpty {
            newRequest.contextualStrings = Array(contextualStrings.prefix(100))
        }

        let taskGeneration: Int? = lock.withLock {
            guard !isStopped else { return nil }
            completion.continuation.finish()
            completion = AsyncStream<Void>.makeStream()
            needsNewRequest = false
            self.generation += 1
            self.request = newRequest
            self.activeTaskStartTime = Date()
            return self.generation
        }

        guard let taskGeneration else { return }
        let newTask = recognizer.recognitionTask(with: newRequest) { [weak self] result, error in
            guard let self else { return }

            if let result {
                let segment = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                let combinedToEmit: String? = self.lock.withLock {
                    // Ignore late events from rolled-over prior generations
                    guard taskGeneration == self.generation else { return nil }

                    if !segment.isEmpty {
                        self.latestHypothesis = segment
                    }
                    let combined = Self.joinSegments(self.committedPrefix, self.latestHypothesis)

                    if result.isFinal {
                        self.committedPrefix = combined
                        self.latestHypothesis = ""
                        self.needsNewRequest = true
                        self.completion.continuation.finish()
                    }
                    return combined.isEmpty ? nil : combined
                }

                if let combinedToEmit {
                    self.onEvent(.partial(combinedToEmit))
                }
            }

            if let error {
                let message: String? = self.lock.withLock {
                    guard self.generation == taskGeneration else { return nil }
                    defer { self.completion.continuation.finish() }
                    let code = (error as NSError).code
                    if code == 1110 {
                        self.needsNewRequest = true
                        return nil
                    }
                    guard !self.needsNewRequest, !(self.isStopped && [216, 301].contains(code)) else { return nil }
                    self.recognitionError = error.localizedDescription
                    return self.isStopped ? nil : error.localizedDescription
                }
                if let message { self.onEvent(.error("语音识别中断，\(message)")) }
            }
        }

        let accepted = lock.withLock {
            guard taskGeneration == generation, !isStopped else { return false }
            task = newTask
            return true
        }
        if !accepted { newTask.cancel() }
    }

    public func feedNativeBuffer(_ buffer: AVAudioPCMBuffer) {
        var reqToFeed: SFSpeechAudioBufferRecognitionRequest?
        var oldReqToClose: SFSpeechAudioBufferRecognitionRequest?
        var oldTaskToFinish: SFSpeechRecognitionTask?
        var shouldRollover = false

        lock.withLock {
            guard !self.isStopped else { return }
            if self.needsNewRequest || Date().timeIntervalSince(self.activeTaskStartTime) >= Self.rolloverIntervalSeconds {
                // Commit accumulated hypothesis before rolling over to fresh request
                self.committedPrefix = Self.joinSegments(self.committedPrefix, self.latestHypothesis)
                self.latestHypothesis = ""
                self.generation += 1
                oldReqToClose = self.request
                oldTaskToFinish = self.task
                shouldRollover = true
            } else {
                reqToFeed = self.request
            }
        }

        if shouldRollover, let recognizer {
            oldReqToClose?.endAudio()
            oldTaskToFinish?.finish()
            startRecognitionTask(using: recognizer)
            reqToFeed = lock.withLock { self.request }
        }

        reqToFeed?.append(buffer)
    }

    public func feedPCM16Chunk(_ data: Data) {}

    public func finish(summary: AudioCaptureSummary) async throws -> String {
        let (req, activeTask, pending) = lock.withLock {
            isStopped = true
            return (request, task, completion)
        }
        req?.endAudio()
        activeTask?.finish()

        // A short utterance may have no partial hypothesis when the finger lifts.
        // Wait for the actual final result or error, with a bound for a stalled service.
        let timeout = Task {
            try await Task.sleep(for: .seconds(4))
            pending.continuation.finish()
        }
        for await _ in pending.stream {}
        timeout.cancel()

        let (text, error, completed) = lock.withLock {
            generation += 1
            request = nil
            task = nil
            return (Self.joinSegments(committedPrefix, latestHypothesis), recognitionError, needsNewRequest)
        }
        if !completed { activeTask?.cancel() }
        try Task.checkCancellation()
        if text.isEmpty, let error { throw AppleSpeechError.interrupted(error) }
        if text.isEmpty, !completed, summary.hasHumanSpeech { throw AppleSpeechError.timedOut }
        return text
    }

    public func cancel() {
        let (req, activeTask) = lock.withLock {
            isStopped = true
            generation += 1
            completion.continuation.finish()
            defer {
                request = nil
                task = nil
            }
            return (request, task)
        }
        req?.endAudio()
        activeTask?.cancel()
    }

    private static func joinSegments(_ prefix: String, _ suffix: String) -> String {
        let p = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = suffix.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty { return s }
        if s.isEmpty { return p }
        if let last = p.last, let first = s.first,
           last.isASCII && (last.isLetter || last.isNumber),
           first.isASCII && (first.isLetter || first.isNumber) {
            return "\(p) \(s)"
        }
        return "\(p)\(s)"
    }
}

public enum AppleSpeechError: LocalizedError {
    case permissionDenied
    case recognizerUnavailable
    case interrupted(String)
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .interrupted(let reason):
            return "语音识别中断，\(reason)"
        case .timedOut:
            return "语音识别超时，请检查网络或切换识别引擎。"
        case .permissionDenied:
            return "未获得语音识别权限，请在「系统设置 → 隐私与安全性 → 语音识别」中允许 FlickHalo。"
        case .recognizerUnavailable:
            return "当前语言环境下 macOS 语音识别服务暂不可用，可切换至云端识别模式。"
        }
    }
}
