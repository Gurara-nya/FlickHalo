import AVFoundation
import Foundation
import Speech

/// A volatile result replaces the hypothesis for that time range. Never infer
/// a new phrase from a shorter spelling correction or the number of characters.
package struct TimedTranscript {
    private struct Segment {
        let start: TimeInterval
        let end: TimeInterval
        let text: String
        let final: Bool
    }
    private var segments: [Segment] = []

    package init() {}

    package mutating func update(start: TimeInterval, end: TimeInterval, text: String, final: Bool) {
        let overlaps: (Segment) -> Bool = { $0.start == start || ($0.start < end && $0.end > start) }
        if !final && segments.contains(where: { $0.final && overlaps($0) }) { return }
        segments.removeAll(where: overlaps)
        if !text.isEmpty {
            let index = segments.firstIndex { $0.start > start } ?? segments.endIndex
            segments.insert(Segment(start: start, end: end, text: text, final: final), at: index)
        }
    }

    package var text: String {
        segments.reduce("") { AppCoordinator.smartConcatenate($0, $1.text) }
    }
}

@available(macOS 26.0, *)
final class OnDeviceSpeechSession: SpeechStreamSession, Sendable {
    let inputSampleRate: Double
    let needsCloudAudio = false
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let resultTask: Task<String, Error>

    static func installedLocale(for identifier: String) async -> Locale? {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: identifier)),
              await SpeechTranscriber.installedLocales.contains(locale) else { return nil }
        return locale
    }

    static func startIfInstalled(localeIdentifier: String, terms: [String],
                                 onEvent: @escaping @Sendable (SpeechStreamEvent) -> Void) async throws -> OnDeviceSpeechSession? {
        guard let locale = await installedLocale(for: localeIdentifier) else { return nil }
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]),
              format.commonFormat == .pcmFormatInt16, format.channelCount == 1 else { return nil }
        try Task.checkCancellation()
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .lingering))
        if !terms.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = Array(terms.prefix(100))
            try await analyzer.setContext(context)
        }

        let pipe = AsyncStream<AnalyzerInput>.makeStream()
        let reader = Task {
            var transcript = TimedTranscript()
            do {
                for try await result in transcriber.results {
                    try Task.checkCancellation()
                    transcript.update(start: result.range.start.seconds, end: result.range.end.seconds,
                                      text: String(result.text.characters), final: result.isFinal)
                    let text = transcript.text
                    if !text.isEmpty { onEvent(.partial(text)) }
                }
                return transcript.text
            } catch {
                if !Task.isCancelled { onEvent(.error("本机识别中断。\(error.localizedDescription)")) }
                throw error
            }
        }
        do {
            try await analyzer.start(inputSequence: pipe.stream)
            try Task.checkCancellation()
        } catch {
            pipe.continuation.finish()
            reader.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
        return OnDeviceSpeechSession(rate: format.sampleRate, analyzer: analyzer, input: pipe.continuation, resultTask: reader)
    }

    private init(rate: Double, analyzer: SpeechAnalyzer, input: AsyncStream<AnalyzerInput>.Continuation, resultTask: Task<String, Error>) {
        self.inputSampleRate = rate
        self.analyzer = analyzer
        self.input = input
        self.resultTask = resultTask
    }

    func feedNativeBuffer(_ buffer: AVAudioPCMBuffer) {
        // The microphone owns a new PCM buffer for every callback. It does not
        // recycle that storage while the analyzer is still reading it.
        input.yield(AnalyzerInput(buffer: buffer))
    }

    func feedPCM16Chunk(_ data: Data) {}

    func finish(summary: AudioCaptureSummary) async throws -> String {
        input.finish()
        let deadline = Task { [analyzer] in
            try await Task.sleep(for: .seconds(6))
            await analyzer.cancelAndFinishNow()
        }
        defer { deadline.cancel() }
        do {
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            return try await resultTask.value
        } catch {
            cancel()
            throw error
        }
    }

    func cancel() {
        input.finish()
        resultTask.cancel()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }
}
