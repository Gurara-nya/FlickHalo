import AVFoundation
import Foundation

/// Commits are ordered by the service, but transcription results can arrive out of order.
package struct RealtimeTranscript {
    private var order: [String] = []
    private var partials: [String: String] = [:]
    private var completed: [String: String] = [:]

    package init() {}

    package mutating func commit(_ id: String) {
        if !order.contains(id) { order.append(id) }
    }

    package mutating func append(_ delta: String, to id: String) {
        guard completed[id] == nil else { return }
        commit(id)
        partials[id, default: ""] += delta
    }

    package mutating func complete(_ id: String, with text: String) {
        commit(id)
        completed[id] = text.trimmingCharacters(in: .whitespacesAndNewlines)
        partials[id] = nil
    }

    package var text: String {
        order.compactMap { completed[$0] ?? partials[$0] }.reduce("") {
            AppCoordinator.smartConcatenate($0, $1)
        }
    }

    package var finalText: String? {
        guard !order.isEmpty, order.allSatisfy({ completed[$0] != nil }) else { return nil }
        return text
    }
}

/// Multi-Cloud speech recognition supporting:
/// 1) **OpenAI Realtime WebSocket (`wss://.../v1/realtime?intent=transcription`)** with automatic REST fallback.
/// 2) **Hybrid Live Local Preview + Cloud `/v1/audio/transcriptions`** compatible with OpenAI (`gpt-4o-mini-transcribe` / `whisper-1`),
///    SiliconFlow (`FunAudioLLM/SenseVoiceSmall`), Groq (`whisper-large-v3-turbo`), and custom Whisper servers —
///    protected by speech-energy gating and `WhisperHallucinationFilter`!
public final class OpenAISpeechStreamSession: SpeechStreamSession, @unchecked Sendable {
    public enum Mode: Sendable {
        case realtimeWebSocket
        case hybridTranscribeREST
    }

    private let mode: Mode
    private let apiKey: String
    private let baseURL: String
    private let model: String
    private let languageHint: String
    private let vocabularyPrompt: String
    private let onEvent: @Sendable (SpeechStreamEvent) -> Void

    private let lock = NSLock()
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var localPreviewSession: AppleSpeechStreamSession?
    private var pcmSendBuffer = Data()
    private var transcript = RealtimeTranscript()
    private var commitCount = 0
    private var emptyCommit = false
    private var realtimeFailed: Bool = false
    private var isCancelled: Bool = false

    public init(
        mode: Mode,
        apiKey: String,
        baseURL: String,
        model: String,
        languageHint: String,
        vocabularyTerms: [String],
        enableLocalPreviewFallback: Bool = true,
        onEvent: @escaping @Sendable (SpeechStreamEvent) -> Void
    ) {
        self.mode = mode
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gpt-4o-mini-transcribe"
            : model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.languageHint = languageHint.hasPrefix("zh") ? "zh" : (languageHint.hasPrefix("en") ? "en" : (languageHint.hasPrefix("ja") ? "ja" : ""))
        self.vocabularyPrompt = vocabularyTerms.isEmpty ? "" : "常用词汇参考：\(vocabularyTerms.joined(separator: "、"))"
        self.onEvent = onEvent

        if mode == .hybridTranscribeREST && enableLocalPreviewFallback {
            self.localPreviewSession = AppleSpeechStreamSession(
                localeIdentifier: languageHint,
                contextualStrings: vocabularyTerms
            ) { [weak self] event in
                guard let self else { return }
                if case .partial(let preview) = event {
                    self.onEvent(.partial(preview))
                }
            }
        }
    }

    public func start() throws {
        guard !apiKey.isEmpty else {
            throw OpenAISpeechError.missingAPIKey
        }

        switch mode {
        case .realtimeWebSocket:
            try startRealtimeWebSocket()
        case .hybridTranscribeREST:
            try? localPreviewSession?.start()
        }
    }

    // MARK: - Realtime WebSocket Mode

    private func startRealtimeWebSocket() throws {
        guard let wsURL = Self.buildRealtimeWebSocketURL(from: baseURL) else {
            throw OpenAISpeechError.invalidEndpoint(baseURL)
        }

        var request = URLRequest(url: wsURL)
        request.timeoutInterval = 20
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let task = URLSession.shared.webSocketTask(with: request)
        lock.withLock {
            self.webSocketTask = task
        }

        task.resume()

        var transcriptionConfig: [String: Any] = [
            "model": model
        ]
        if !languageHint.isEmpty {
            transcriptionConfig["language"] = languageHint
        }
        if !vocabularyPrompt.isEmpty {
            transcriptionConfig["prompt"] = vocabularyPrompt
        }

        let audioInput: [String: Any] = [
            "format": ["type": "audio/pcm", "rate": Int(AudioCaptureEngine.targetSampleRate)],
            "transcription": transcriptionConfig,
            "turn_detection": [
                "type": "server_vad", "threshold": 0.5,
                "prefix_padding_ms": 280, "silence_duration_ms": 520
            ]
        ]
        let sessionUpdate: [String: Any] = [
            "type": "session.update",
            "session": ["type": "transcription", "audio": ["input": audioInput]]
        ]
        let json = try JSONSerialization.data(withJSONObject: sessionUpdate)
        task.send(.string(String(decoding: json, as: UTF8.self))) { [weak self] error in
            if let error { self?.markRealtimeFallback(reason: error.localizedDescription) }
        }

        receiveTask = Task { [weak self] in
            await self?.receiveLoop(task: task)
        }
    }

    private func receiveLoop(task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                let text: String?
                switch message {
                case .string(let s):
                    text = s
                case .data(let d):
                    text = String(data: d, encoding: .utf8)
                @unknown default:
                    text = nil
                }
                if let text {
                    handleRealtimeEventJSON(text)
                }
            } catch {
                let cancelled = lock.withLock { self.isCancelled }
                if !cancelled {
                    markRealtimeFallback(reason: error.localizedDescription)
                }
                break
            }
        }
    }

    private func handleRealtimeEventJSON(_ raw: String) {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else {
            return
        }

        let id = obj["item_id"] as? String ?? "single"
        switch type {
        case "input_audio_buffer.committed":
            lock.withLock {
                transcript.commit(id)
                commitCount += 1
            }
        case "conversation.item.input_audio_transcription.delta":
            guard let delta = obj["delta"] as? String else { return }
            let text = lock.withLock {
                transcript.append(delta, to: id)
                return transcript.text
            }
            if !text.isEmpty { onEvent(.partial(text)) }
        case "conversation.item.input_audio_transcription.completed":
            guard let result = obj["transcript"] as? String else { return }
            let text = lock.withLock {
                transcript.complete(id, with: result)
                return transcript.text
            }
            if !text.isEmpty { onEvent(.partial(text)) }
        case "error", "conversation.item.input_audio_transcription.failed":
            let error = obj["error"] as? [String: Any]
            // Server VAD may already have committed the last word before the user stopped.
            if error?["code"] as? String == "input_audio_buffer_commit_empty" {
                lock.withLock { emptyCommit = true }
            } else {
                markRealtimeFallback(reason: error?["message"] as? String ?? "转写失败")
            }
        default: break
        }
    }

    private func markRealtimeFallback(reason: String) {
        let alreadyFailed = lock.withLock {
            let prev = self.realtimeFailed || self.isCancelled
            self.realtimeFailed = true
            return prev
        }

        if !alreadyFailed {
            onEvent(.notice("Realtime 流连接不可用（\(reason)），将在停止说话后自动使用 Transcribe 接口转写。"))
        }
    }

    // MARK: - Audio Feeding

    public func feedNativeBuffer(_ buffer: AVAudioPCMBuffer) {
        localPreviewSession?.feedNativeBuffer(buffer)
    }

    public func feedPCM16Chunk(_ data: Data) {
        guard mode == .realtimeWebSocket else { return }

        let (chunkToSend, ws): (Data?, URLSessionWebSocketTask?) = lock.withLock {
            guard !isCancelled && !realtimeFailed, let task = webSocketTask else {
                return (nil, nil)
            }
            pcmSendBuffer.append(data)
            if pcmSendBuffer.count >= 4800 {
                let chunk = pcmSendBuffer
                pcmSendBuffer.removeAll(keepingCapacity: true)
                return (chunk, task)
            }
            return (nil, nil)
        }

        if let chunkToSend, let ws {
            sendPCMChunkOverWebSocket(chunkToSend, task: ws)
        }
    }

    private func sendPCMChunkOverWebSocket(_ pcm: Data, task: URLSessionWebSocketTask) {
        let payload = "{\"type\":\"input_audio_buffer.append\",\"audio\":\"\(pcm.base64EncodedString())\"}"
        task.send(.string(payload)) { [weak self] error in
            if let error { self?.markRealtimeFallback(reason: error.localizedDescription) }
        }
    }

    // MARK: - Finish & Finalize

    public func finish(summary: AudioCaptureSummary) async throws -> String {
        localPreviewSession?.cancel()

        // Silence energy gating: never send pure background silence to cloud Whisper/SenseVoice!
        guard summary.hasHumanSpeech else {
            cancel()
            return ""
        }

        if mode == .realtimeWebSocket {
            let (ws, tail, previousCount) = lock.withLock {
                defer { pcmSendBuffer.removeAll() }
                return (webSocketTask, pcmSendBuffer, commitCount)
            }
            var finalText: String?
            if let ws, !lock.withLock({ realtimeFailed || isCancelled }) {
                if !tail.isEmpty { sendPCMChunkOverWebSocket(tail, task: ws) }
                do {
                    try await ws.send(.string(#"{"type":"input_audio_buffer.commit"}"#))
                    let deadline = ContinuousClock.now + .seconds(3)
                    while ContinuousClock.now < deadline {
                        let (failed, ready) = lock.withLock {
                            let acknowledged = commitCount > previousCount || emptyCommit
                            return (realtimeFailed || isCancelled, acknowledged ? transcript.finalText : nil)
                        }
                        if failed { break }
                        if let ready { finalText = ready; break }
                        try await Task.sleep(for: .milliseconds(40))
                    }
                } catch {
                    if Task.isCancelled { cancel(); throw CancellationError() }
                    markRealtimeFallback(reason: error.localizedDescription)
                }
            }
            let cancelled = lock.withLock {
                defer { isCancelled = true; webSocketTask = nil }
                return isCancelled
            }
            receiveTask?.cancel()
            ws?.cancel(with: .normalClosure, reason: nil)
            if cancelled { throw CancellationError() }
            if let finalText, !finalText.isEmpty {
                return WhisperHallucinationFilter.sanitize(
                    transcript: finalText,
                    voicedDurationSeconds: summary.voicedDurationSeconds,
                    peakRMS: summary.peakNormalizedRMS
                )
            }
        }

        try Task.checkCancellation()
        let rawTranscript = try await transcribeWAVViaREST(wavData: summary.wavData)
        return WhisperHallucinationFilter.sanitize(
            transcript: rawTranscript,
            voicedDurationSeconds: summary.voicedDurationSeconds,
            peakRMS: summary.peakNormalizedRMS
        )
    }

    public func cancel() {
        let ws: URLSessionWebSocketTask? = lock.withLock {
            isCancelled = true
            let w = webSocketTask
            webSocketTask = nil
            return w
        }

        localPreviewSession?.cancel()
        receiveTask?.cancel()
        ws?.cancel(with: .goingAway, reason: nil)
    }

    // MARK: - Multipart `/v1/audio/transcriptions` (OpenAI / Groq / SiliconFlow SenseVoice)

    private func transcribeWAVViaREST(wavData: Data) async throws -> String {
        guard wavData.count > 44 + 3600 else {
            return ""
        }

        guard let endpoint = Self.buildTranscriptionsRESTURL(from: baseURL) else {
            throw OpenAISpeechError.invalidEndpoint(baseURL)
        }

        let lowerModel = model.lowercased()
        let isOpenAI4oTranscribe = lowerModel.contains("4o") && lowerModel.contains("transcribe")
        let isWhisperFamily = lowerModel.contains("whisper") || isOpenAI4oTranscribe
        let boundary = "Boundary-FlickHalo-\(UUID().uuidString)"

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 35
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }

        appendField("model", model)
        // Only send Whisper-specific optional fields to Whisper / 4o-transcribe models so SenseVoice / TeleSpeech never reject unknown fields!
        if isWhisperFamily {
            if !languageHint.isEmpty {
                appendField("language", languageHint)
            }
            if !vocabularyPrompt.isEmpty {
                appendField("prompt", vocabularyPrompt)
            }
            appendField("response_format", "json")
        }
        if isOpenAI4oTranscribe {
            appendField("stream", "true")
        }

        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(wavData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body

        if isOpenAI4oTranscribe {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw OpenAISpeechError.networkError("无效的响应类型")
            }

            if !(200...299).contains(http.statusCode) {
                var errLines: [String] = []
                for try await line in bytes.lines {
                    errLines.append(line)
                    if errLines.count > 20 { break }
                }
                throw OpenAISpeechError.apiError(http.statusCode, Self.extractAPIErrorMessage(from: errLines.joined(separator: "\n")))
            }

            let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
            if contentType.contains("text/event-stream") {
                var accumulated = ""
                for try await line in bytes.lines {
                    guard line.hasPrefix("data:") else { continue }
                    let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    if payload == "[DONE]" { break }
                    guard let data = payload.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                        continue
                    }
                    if let type = obj["type"] as? String {
                        if type == "transcript.text.delta", let delta = obj["delta"] as? String {
                            accumulated += delta
                            onEvent(.partial(accumulated))
                        } else if type == "transcript.text.done", let doneText = obj["text"] as? String {
                            accumulated = doneText
                        }
                    } else if let delta = obj["delta"] as? String {
                        accumulated += delta
                        onEvent(.partial(accumulated))
                    } else if let fullText = obj["text"] as? String {
                        accumulated = fullText
                    }
                }
                return accumulated.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                var rawLines: [String] = []
                for try await line in bytes.lines {
                    rawLines.append(line)
                }
                let rawJSON = rawLines.joined(separator: "\n")
                if let data = rawJSON.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let text = obj["text"] as? String {
                    return text.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return rawJSON.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } else {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw OpenAISpeechError.networkError("无效的响应")
            }
            guard (200...299).contains(http.statusCode) else {
                let raw = String(data: data, encoding: .utf8) ?? ""
                throw OpenAISpeechError.apiError(http.statusCode, Self.extractAPIErrorMessage(from: raw))
            }
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let text = obj["text"] as? String {
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    public static func buildRealtimeWebSocketURL(from rawBaseURL: String) -> URL? {
        let normalized = OpenAICompatibleSSEClient.normalizeBaseV1URL(rawBaseURL)
        guard var components = URLComponents(string: normalized) else { return nil }
        components.scheme = (components.scheme == "http") ? "ws" : "wss"
        var path = components.path
        if path.hasSuffix("/") { path.removeLast() }
        components.path = "\(path)/realtime"
        components.queryItems = [URLQueryItem(name: "intent", value: "transcription")]
        return components.url
    }

    public static func buildTranscriptionsRESTURL(from rawBaseURL: String) -> URL? {
        let normalized = OpenAICompatibleSSEClient.normalizeBaseV1URL(rawBaseURL)
        return URL(string: "\(normalized)/audio/transcriptions")
    }

    private static func extractAPIErrorMessage(from raw: String) -> String {
        if let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = obj["error"] as? [String: Any],
           let msg = err["message"] as? String {
            return msg
        }
        return raw.prefix(180).description
    }
}

public enum OpenAISpeechError: LocalizedError {
    case missingAPIKey
    case invalidEndpoint(String)
    case networkError(String)
    case apiError(Int, String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "使用云端语音转写需要先在设置中配置对应的 API Key（或切换为 macOS 原生流式识别）。"
        case .invalidEndpoint(let url):
            return "无效的语音接口地址：\(url)"
        case .networkError(let msg):
            return "语音识别网络错误：\(msg)"
        case .apiError(let code, let msg):
            return "云端语音接口错误 (HTTP \(code))：\(msg)"
        }
    }
}
