import AVFoundation
import Foundation
import FlickHaloKit

// Only replace the microphone and the external recognizer. Exercise FlickHalo's
// real tap, resampler, permission wait, preview, rollback and completion paths.
private final class BufferSource: AudioInput {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    var consume: ((AVAudioPCMBuffer) -> Void)?
    var changed: (@Sendable () -> Void)?
    var didStop = false
    var failOnStart = false

    func start(receive: @escaping (AVAudioPCMBuffer) -> Void, onChange: @escaping @Sendable () -> Void) throws {
        consume = receive
        changed = onChange
        if failOnStart { throw AudioCaptureError.invalidHardwareFormat }
    }

    func deliverSilence() {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
        buffer.frameLength = 4800
        buffer.floatChannelData![0].initialize(repeating: 0, count: 4800)
        consume?(buffer)
    }

    private let lock = NSLock()
    private var starts = 0
    var restartCount: Int { lock.withLock { starts } }
    func restart() { lock.withLock { starts += 1 } }

    func stop() {
        didStop = true
        consume = nil
        changed = nil
    }
}

private final class RecognitionProbe: SpeechStreamSession, @unchecked Sendable {
    let emit: @Sendable (SpeechStreamEvent) -> Void
    let final = AsyncStream<String>.makeStream()
    private let lock = NSLock()
    private var frames = 0
    private var pcm = Data()
    var received: (Int, Data) { lock.withLock { (frames, pcm) } }
    init(_ emit: @escaping @Sendable (SpeechStreamEvent) -> Void) { self.emit = emit }
    func feedNativeBuffer(_ buffer: AVAudioPCMBuffer) { lock.withLock { frames += Int(buffer.frameLength) } }
    func feedPCM16Chunk(_ data: Data) { lock.withLock { pcm.append(data) } }
    func finish(summary: AudioCaptureSummary) async throws -> String {
        for await result in final.stream { return result }
        return ""
    }
    func cancel() { final.continuation.finish() }
}

@MainActor
func voiceChecks(settings: AppSettings) async -> [(Bool, String)] {
    func waitUntil(_ ready: @MainActor () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(2)
        while !ready() && ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(8)) }
    }

    var checks = [(Bool, String)]()
    let source = BufferSource()
    let engine = AudioCaptureEngine(makeInput: { _, _ in source })
    let tap = RecognitionProbe { _ in }
    do {
        try engine.start(session: tap, autoStopOnSilence: false, silenceTimeoutSeconds: 2)
        source.deliverSilence()
        let summary = engine.stopAndSummarize()
        checks.append((tap.received.0 == 4800, "Starting capture retains the native audio recipient"))
        checks.append((!summary.pcm16Data.isEmpty && tap.received.1 == summary.pcm16Data, "Realtime and WAV receive the same PCM16"))
        checks.append((!summary.hasHumanSpeech && source.didStop, "Silence stays silent and the input stops"))
    } catch {
        checks.append((false, "Start capture with a 48 kHz input"))
    }

    var current = tap
    let permissions = AsyncStream<Bool>.makeStream()
    final class Gate { var delayStart = false }
    let gate = Gate()
    let app = AppCoordinator(settings: settings, focusMonitor: FocusContextMonitor(), audioEngine: engine) { _, emit in
        if gate.delayStart { for await _ in permissions.stream { break } }
        current = RecognitionProbe(emit)
        return current
    }
    app.startOrbDictation()
    await waitUntil { app.recordingPurpose == .dictateNew }
    checks.append((app.recordingPurpose == .dictateNew, "Tapping an empty orb enters hands-free dictation"))
    app.collapseToOrb()
    app.draftText = "已有草稿"
    app.startOrbDictation()
    await waitUntil { app.recordingPurpose == .dictateAppend }
    checks.append((app.recordingPurpose == .dictateAppend && app.draftText == "已有草稿", "Tapping an orb with a draft appends instead of overwriting"))
    app.collapseToOrb()
    app.draftText = "原稿"
    await app.startRecording(purpose: .dictateNew)
    let first = current
    first.emit(.partial("新稿"))
    await waitUntil { app.draftText == "新稿" }
    checks.append((app.draftText == "新稿", "A partial result reaches the live draft"))
    app.cancelRecording()
    checks.append((app.draftText == "原稿" && !app.isSpeechBusy, "Cancelling a retake restores the draft"))

    await app.startRecording(purpose: .dictateAppend)
    current.emit(.partial("追加"))
    first.emit(.partial("旧回调"))
    first.emit(.error("旧错误"))
    await waitUntil { app.draftText == "原稿追加" }
    await Task.yield()
    checks.append((app.draftText == "原稿追加" && app.recordingPurpose == .dictateAppend, "Old callbacks cannot affect a new recording"))
    current.final.continuation.yield("追加")
    await app.stopRecordingAndProcess()
    checks.append((app.draftText == "原稿追加", "Append commits the final transcript"))

    await app.startRecording(purpose: .dictateNew)
    current.final.continuation.yield("")
    await app.stopRecordingAndProcess()
    checks.append((app.draftText == "原稿追加", "Empty retake never erases the previous text"))

    await app.startRecording(purpose: .dictateNew)
    let pending = current
    let stop = Task { await app.stopRecordingAndProcess() }
    await waitUntil { app.isFinalizingSpeech }
    checks.append((app.isFinalizingSpeech && source.consume == nil, "Stop releases microphone before awaiting final text"))
    app.cancelRecording()
    pending.final.continuation.yield("迟到的文字")
    await stop.value
    checks.append((!app.isSpeechBusy && app.draftText == "原稿追加", "A cancelled final result cannot replace the draft"))

    await app.startRecording(purpose: .dictateNew)
    current.emit(.error("中断"))
    await waitUntil { !app.isSpeechBusy }
    checks.append((!app.isSpeechBusy && source.consume == nil && app.draftText == "原稿追加", "Recognition failure stops the input and rolls back"))
    source.failOnStart = true
    await app.startRecording(purpose: .dictateNew)
    checks.append((!app.isSpeechBusy && source.consume == nil && app.draftText == "原稿追加", "Hardware start failure releases the tap and preserves the draft"))
    source.failOnStart = false

    app.draftText = "第一句。第二句。"
    app.setDraftInteractionMode(.clauseCapsules)
    await app.startRecording(purpose: .dictateReplaceClause(index: 1))
    current.final.continuation.yield("滴普西克")
    await app.stopRecordingAndProcess()
    checks.append((app.draftText == "第一句。DeepSeek。", "Clause retake respects vocabulary and original punctuation"))

    await app.startRecording(purpose: .dictateAppend)
    app.collapseToOrb()
    checks.append((!app.isSpeechBusy && source.consume == nil && app.draftText == "第一句。DeepSeek。", "Collapsing during capture stops the input without losing text"))

    app.draftText = ""
    await app.startRecording(purpose: .dictateNew)
    current.emit(.partial("麦克风"))
    await waitUntil { app.draftText == "麦克风" }
    let transientChange = source.changed
    transientChange?()
    transientChange?()
    for _ in 0..<4 { source.deliverSilence() }
    try? await Task.sleep(for: .milliseconds(360))
    checks.append((app.recordingPurpose == .dictateNew && app.draftText == "麦克风" && current.received.0 == 19200,
                   "Route renegotiation while frames flow does not cancel dictation"))
    checks.append((source.restartCount == 0, "Healthy audio does not reconnect on a route notification"))
    transientChange?()
    await waitUntil { source.restartCount > 0 || !app.isSpeechBusy }
    await waitUntil { app.reconnectingInput }
    checks.append((app.reconnectingInput, "Display a reconnect status while the microphone is actually stalled"))
    source.deliverSilence()
    current.emit(.partial("麦克风正常"))
    await waitUntil { app.draftText == "麦克风正常" }
    checks.append((!app.reconnectingInput && source.restartCount == 1 && app.recordingPurpose == .dictateNew && app.draftText == "麦克风正常"
                   && current.received.0 == 24000, "Input can stall and reconnect without replacing the recognizer"))
    current.final.continuation.yield("麦克风正常。")
    await app.stopRecordingAndProcess()
    checks.append((app.draftText == "麦克风正常。", "Finalize the same utterance after a route update"))

    await app.startRecording(purpose: .dictateNew)
    current.emit(.partial("已经听清的部分"))
    await waitUntil { app.draftText == "已经听清的部分" }
    current.emit(.error("识别服务停止"))
    await waitUntil { !app.isSpeechBusy }
    checks.append((app.draftText == "已经听清的部分" && !app.isSpeechBusy && source.consume == nil,
                   "Retain usable dictation after recognition service failure"))

    gate.delayStart = true
    let starting = Task { await app.startRecording(purpose: .dictateNew) }
    await waitUntil { app.speechPhase == .preparing }
    await app.stopRecordingAndProcess()
    permissions.continuation.yield(true)
    await starting.value
    checks.append((!app.isSpeechBusy && source.consume == nil, "Release during authorization prevents a late microphone start"))
    app.cancelRecording()
    var health = InputContinuity(now: 0)
    health.configurationChanged(at: 0.05)
    health.configurationChanged(at: 0.2)
    health.receivedFrame(at: 0.44)
    checks.append((health.check(at: 1.0) == .wait, "A flowing stream clears an interruption hint"))
    checks.append((health.check(at: 2.1) == .reconnect && health.check(at: 2.2) == .wait,
                   "Missing frames trigger one bounded reconnect, not a restart loop"))
    health.receivedFrame(at: 2.3)
    checks.append((health.check(at: 3.0) == .wait, "Recovery keeps the current input active"))
    checks.append((health.check(at: 4.0) == .reconnect && health.check(at: 7.1) == .unavailable,
                   "Exhausted hardware retries report failure"))
    settings.customVocabulary = "MacBook Air, 张老师，MacBook Air"
    checks.append((settings.vocabularyTerms == ["MacBook Air", "张老师"], "Preserve multi-word names and suppress duplicate hints"))
    var words = TimedTranscript()
    words.update(start: 0, end: 1.8, text: "这是一个很长的临时猜测", final: false)
    words.update(start: 0.1, end: 2.0, text: "更正。", final: true)
    words.update(start: 2.0, end: 3.2, text: "下句", final: false)
    words.update(start: 2.01, end: 3.4, text: "下一句。", final: true)
    words.update(start: 0, end: 1.8, text: "错误的迟到预览", final: false)
    checks.append((words.text == "更正。下一句。", "Replace overlapping previews and protect finalized sentences"))
    settings.customVocabulary = "达摩院, 那只猫, 北京, 新技术, 心技术"
    await app.startRecording(purpose: .dictateNew)
    current.final.continuation.yield("达魔院，达魔院。那只毛，背景，欣技术。")
    await app.stopRecordingAndProcess()
    checks.append((app.draftText == "达摩院，达摩院。那只毛，背景，欣技术。",
                   "Correct only unique, tone-matched multi-character glossary terms"))
    return checks
}
