import AVFoundation
import Foundation

public enum SpeechStreamEvent: Sendable {
    case partial(String)
    case notice(String)
    case error(String)
}

public protocol SpeechStreamSession: AnyObject, Sendable {
    var inputSampleRate: Double { get }
    var needsCloudAudio: Bool { get }
    func feedNativeBuffer(_ buffer: AVAudioPCMBuffer)
    func feedPCM16Chunk(_ data: Data)
    func finish(summary: AudioCaptureSummary) async throws -> String
    func cancel()
}

public extension SpeechStreamSession {
    var inputSampleRate: Double { AudioCaptureEngine.targetSampleRate }
    var needsCloudAudio: Bool { true }
}
