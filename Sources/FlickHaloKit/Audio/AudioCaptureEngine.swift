import AVFoundation
import Foundation

/// Summary metrics captured across an entire recording session, including speech-energy gating
/// to prevent sending pure background noise / silence to Whisper-family cloud models.
public struct AudioCaptureSummary: Sendable {
    public let pcm16Data: Data
    public let totalDurationSeconds: TimeInterval
    public let voicedDurationSeconds: TimeInterval
    public let peakNormalizedRMS: Float

    public var wavData: Data {
        WAVEncoder.encodePCM16Mono(pcm16Data, sampleRate: UInt32(AudioCaptureEngine.targetSampleRate))
    }

    /// True when meaningful human speech energy was observed above background hum.
    public var hasHumanSpeech: Bool {
        voicedDurationSeconds >= 0.10 || peakNormalizedRMS >= 0.032
    }

    public init(
        pcm16Data: Data,
        totalDurationSeconds: TimeInterval,
        voicedDurationSeconds: TimeInterval,
        peakNormalizedRMS: Float
    ) {
        self.pcm16Data = pcm16Data
        self.totalDurationSeconds = totalDurationSeconds
        self.voicedDurationSeconds = voicedDurationSeconds
        self.peakNormalizedRMS = peakNormalizedRMS
    }
}

/// Filters common Whisper silence/noise hallucinations (e.g. subtitle watermarks) when speech energy is borderline.
public enum WhisperHallucinationFilter {
    private static let knownPhantomPhrases: [String] = [
        "字幕由 amara.org",
        "amara.org 社区提供",
        "请不吝点赞 订阅 转发",
        "请不吝点赞订阅",
        "明镜与点点",
        "优优独播剧场",
        "thank you for watching",
        "thanks for watching",
        "subtitles by the amara",
        "索兰娅"
    ]

    public static func sanitize(transcript: String, voicedDurationSeconds: TimeInterval, peakRMS: Float) -> String {
        let cleaned = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }

        // If almost no voiced energy was captured, reject any phantom output
        if voicedDurationSeconds < 0.08 && peakRMS < 0.025 {
            return ""
        }

        // Check infamous Whisper subtitle watermark hallucinations on low/short voiced energy
        if voicedDurationSeconds < 1.2 {
            let lower = cleaned.lowercased()
            for phantom in knownPhantomPhrases {
                if lower.contains(phantom) {
                    return ""
                }
            }
        }
        return cleaned
    }
}

/// Thread-safe WAV encoder for 16-bit PCM mono audio buffers.
public enum WAVEncoder {
    public static func encodePCM16Mono(_ pcmData: Data, sampleRate: UInt32 = 24_000) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate: UInt32 = sampleRate * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign: UInt16 = numChannels * (bitsPerSample / 8)
        let subchunk2Size = UInt32(pcmData.count)
        let chunkSize: UInt32 = 36 + subchunk2Size

        var header = Data(capacity: 44 + pcmData.count)
        header.append("RIFF".data(using: .ascii)!)
        header.append(littleEndianBytes(chunkSize))
        header.append("WAVE".data(using: .ascii)!)
        header.append("fmt ".data(using: .ascii)!)
        header.append(littleEndianBytes(UInt32(16)))
        header.append(littleEndianBytes(UInt16(1)))
        header.append(littleEndianBytes(numChannels))
        header.append(littleEndianBytes(sampleRate))
        header.append(littleEndianBytes(byteRate))
        header.append(littleEndianBytes(blockAlign))
        header.append(littleEndianBytes(bitsPerSample))
        header.append("data".data(using: .ascii)!)
        header.append(littleEndianBytes(subchunk2Size))
        header.append(pcmData)
        return header
    }

    private static func littleEndianBytes<T: FixedWidthInteger>(_ value: T) -> Data {
        var le = value.littleEndian
        return withUnsafeBytes(of: &le) { Data($0) }
    }
}

/// Lightweight Voice Activity Detector tracking speech onset and trailing silence.
public struct SimpleVADTracker: Sendable {
    public var speechThreshold: Float = 0.022
    public var silenceThreshold: Float = 0.014
    public var requiredSpeechOnsetSeconds: TimeInterval = 0.16
    public var silenceTimeoutSeconds: TimeInterval = 2.2

    public private(set) var hasDetectedSpeech: Bool = false
    private var accumulatedSpeechSeconds: TimeInterval = 0
    private var trailingSilenceSeconds: TimeInterval = 0
    private var hasTriggeredTimeout: Bool = false

    public init(silenceTimeoutSeconds: TimeInterval = 2.2) {
        self.silenceTimeoutSeconds = max(0.8, silenceTimeoutSeconds)
    }

    public mutating func reset(silenceTimeoutSeconds: TimeInterval) {
        self.silenceTimeoutSeconds = max(0.8, silenceTimeoutSeconds)
        self.hasDetectedSpeech = false
        self.accumulatedSpeechSeconds = 0
        self.trailingSilenceSeconds = 0
        self.hasTriggeredTimeout = false
    }

    public mutating func processFrame(rms: Float, duration: TimeInterval) -> Bool {
        guard !hasTriggeredTimeout else { return false }

        if rms >= speechThreshold {
            accumulatedSpeechSeconds += duration
            trailingSilenceSeconds = 0
            if accumulatedSpeechSeconds >= requiredSpeechOnsetSeconds {
                hasDetectedSpeech = true
            }
            return false
        }

        if hasDetectedSpeech && rms <= silenceThreshold {
            trailingSilenceSeconds += duration
            if trailingSilenceSeconds >= silenceTimeoutSeconds {
                hasTriggeredTimeout = true
                return true
            }
        }
        return false
    }
}

package protocol AudioInput: AnyObject {
    var format: AVAudioFormat { get }
    func start(receive: @escaping (AVAudioPCMBuffer) -> Void, onChange: @escaping @Sendable () -> Void) throws
    func restart()
    func stop()
}

/// Keeps one recognizer and recording summary alive while the device reconnects.
public final class AudioCaptureEngine: @unchecked Sendable {
    public static let targetSampleRate: Double = 24_000

    private let lock = NSLock()
    private let makeInput: (String, Double) -> AudioInput
    private var watchdog: Task<Void, Never>?
    private var continuity = InputContinuity(now: 0)
    private var input: AudioInput?
    private var captureID: UUID?
    private var recordedPCM16 = Data()
    private var totalDurationSeconds: TimeInterval = 0
    private var voicedDurationSeconds: TimeInterval = 0
    private var peakNormalizedRMS: Float = 0
    private var vadTracker = SimpleVADTracker()
    private var autoStopEnabled: Bool = false

    public var onAudioLevel: (@Sendable (Float) -> Void)?
    public var onSilenceAutoStop: (@Sendable () -> Void)?
    public var onReconnecting: (@Sendable () -> Void)?
    public var onInputUnavailable: (@Sendable () -> Void)?

    public convenience init() { self.init(makeInput: { MicrophoneInput(deviceID: $0, sampleRate: $1) }) }

    package init(makeInput: @escaping (String, Double) -> AudioInput) {
        self.makeInput = makeInput
    }

    deinit {
        watchdog?.cancel()
        input?.stop()
    }

    public static func requestMicrophonePermission() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    public func start(session: SpeechStreamSession, deviceID: String = "", autoStopOnSilence: Bool, silenceTimeoutSeconds: TimeInterval) throws {
        _ = stopAndSummarize()

        let source = makeInput(deviceID, session.inputSampleRate)
        let id = UUID()
        let hwFormat = source.format

        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0 else {
            throw AudioCaptureError.invalidHardwareFormat
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: Self.targetSampleRate,
            channels: 1,
            interleaved: true
        ) else {
            throw AudioCaptureError.converterCreationFailed
        }

        let converter: AVAudioConverter?
        if session.needsCloudAudio && !hwFormat.isEqual(targetFormat) {
            guard let resampler = AVAudioConverter(from: hwFormat, to: targetFormat) else {
                throw AudioCaptureError.converterCreationFailed
            }
            converter = resampler
        } else {
            converter = nil
        }

        lock.withLock {
            self.recordedPCM16.removeAll(keepingCapacity: true)
            self.totalDurationSeconds = 0
            self.voicedDurationSeconds = 0
            self.peakNormalizedRMS = 0
            self.autoStopEnabled = autoStopOnSilence
            self.vadTracker.reset(silenceTimeoutSeconds: silenceTimeoutSeconds)
            self.input = source
            self.captureID = id
            self.continuity = InputContinuity(now: ProcessInfo.processInfo.systemUptime)
        }

        let levelHandler = self.onAudioLevel
        let silenceHandler = self.onSilenceAutoStop

        let receive: (AVAudioPCMBuffer) -> Void = { [weak self] buffer in
            guard let self, buffer.frameLength > 0, self.lock.withLock({ self.captureID == id }) else { return }
            let rms = Self.computeNormalizedRMS(from: buffer)
            let frameDuration = Double(buffer.frameLength) / buffer.format.sampleRate
            var pcm: Data?
            if session.needsCloudAudio {
                if let converter {
                    pcm = Self.convertToPCM16(buffer: buffer, converter: converter, targetFormat: targetFormat)
                } else if let samples = buffer.int16ChannelData?[0] {
                    pcm = Data(bytes: samples, count: Int(buffer.frameLength) * 2)
                }
            }
            var shouldStop = false
            let accepted = self.lock.withLock {
                guard self.captureID == id else { return false }
                self.continuity.receivedFrame(at: ProcessInfo.processInfo.systemUptime)
                if let pcm { self.recordedPCM16.append(pcm) }
                self.totalDurationSeconds += frameDuration
                self.peakNormalizedRMS = max(rms, self.peakNormalizedRMS)
                if rms >= self.vadTracker.speechThreshold { self.voicedDurationSeconds += frameDuration }
                if self.autoStopEnabled {
                    shouldStop = self.vadTracker.processFrame(rms: rms, duration: frameDuration)
                }
                return true
            }
            guard accepted else { return }
            session.feedNativeBuffer(buffer)
            if let pcm { session.feedPCM16Chunk(pcm) }
            levelHandler?(rms)
            if shouldStop { silenceHandler?() }
        }

        do {
            try source.start(receive: receive) { [weak self] in
                guard let self else { return }
                self.lock.withLock {
                    guard self.captureID == id else { return }
                    self.continuity.configurationChanged(at: ProcessInfo.processInfo.systemUptime)
                }
            }
        } catch {
            stopAndSummarize()
            throw error
        }
        let reconnecting = onReconnecting
        let unavailable = onInputUnavailable
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self else { return }
                let action = self.lock.withLock { () -> InputContinuity.Action? in
                    guard self.captureID == id else { return nil }
                    return self.continuity.check(at: ProcessInfo.processInfo.systemUptime)
                }
                guard let action else { return }
                if action == .reconnect {
                    let current = self.lock.withLock { self.captureID == id ? self.input : nil }
                    guard let current else { return }
                    reconnecting?()
                    current.restart()
                } else if action == .unavailable {
                    unavailable?()
                    return
                }
            }
        }
    }

    @discardableResult
    public func stopAndSummarize() -> AudioCaptureSummary {
        watchdog?.cancel()
        watchdog = nil
        let (source, summary) = lock.withLock {
            let summary = AudioCaptureSummary(
                pcm16Data: recordedPCM16,
                totalDurationSeconds: totalDurationSeconds,
                voicedDurationSeconds: voicedDurationSeconds,
                peakNormalizedRMS: peakNormalizedRMS
            )
            defer {
                input = nil
                captureID = nil
                recordedPCM16 = Data()
                totalDurationSeconds = 0
                voicedDurationSeconds = 0
                peakNormalizedRMS = 0
            }
            return (input, summary)
        }
        source?.stop()
        return summary
    }

    private static func computeNormalizedRMS(from buffer: AVAudioPCMBuffer) -> Float {
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0 }

        if let floatChannelData = buffer.floatChannelData {
            let samples = floatChannelData[0]
            var sumSquares: Float = 0
            for i in 0..<frameLength {
                let s = samples[i]
                sumSquares += s * s
            }
            let rms = sqrt(sumSquares / Float(frameLength))
            return min(1.0, pow(rms * 6.5, 0.72))
        } else if let int16ChannelData = buffer.int16ChannelData {
            let samples = int16ChannelData[0]
            var sumSquares: Float = 0
            for i in 0..<frameLength {
                let s = Float(samples[i]) / Float(Int16.max)
                sumSquares += s * s
            }
            let rms = sqrt(sumSquares / Float(frameLength))
            return min(1.0, pow(rms * 6.5, 0.72))
        }
        return 0
    }

    private static func convertToPCM16(
        buffer: AVAudioPCMBuffer,
        converter: AVAudioConverter,
        targetFormat: AVAudioFormat
    ) -> Data? {
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let outputCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputCapacity) else {
            return nil
        }

        final class InputFlag: @unchecked Sendable {
            var consumed = false
        }
        let flag = InputFlag()
        var conversionError: NSError?

        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if flag.consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            flag.consumed = true
            outStatus.pointee = .haveData
            return buffer
        }

        guard status != .error, conversionError == nil, outputBuffer.frameLength > 0,
              let int16Ptr = outputBuffer.int16ChannelData?[0] else {
            return nil
        }

        let byteCount = Int(outputBuffer.frameLength) * MemoryLayout<Int16>.size
        return Data(bytes: int16Ptr, count: byteCount)
    }
}

public enum AudioCaptureError: LocalizedError {
    case microphonePermissionDenied
    case invalidHardwareFormat
    case converterCreationFailed

    public var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            return "未获得麦克风权限，请在「系统设置 → 隐私与安全性 → 麦克风」中允许 FlickHalo。"
        case .invalidHardwareFormat:
            return "所选麦克风不可用，请在「设置 → 听写」中检查输入设备。"
        case .converterCreationFailed:
            return "音频采样格式转换器初始化失败。"
        }
    }
}
