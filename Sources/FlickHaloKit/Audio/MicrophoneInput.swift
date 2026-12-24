import AVFoundation
import CoreMedia
import Foundation

/// Only input is connected. Switching a Bluetooth headset's playback rate
/// should not reconfigure a graph shared with dictation.
package final class MicrophoneInput: NSObject, AudioInput, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private static let captureQueue = DispatchQueue(label: "io.github.gurara-nya.FlickHalo.microphone", qos: .userInitiated)
    private let deviceID: String
    package let format: AVAudioFormat
    private var session: AVCaptureSession?
    private var output: AVCaptureAudioDataOutput?
    private var observer: NSObjectProtocol?
    private var receive: ((AVAudioPCMBuffer) -> Void)?
    private var onChange: (@Sendable () -> Void)?

    package init(deviceID: String, sampleRate: Double) {
        self.deviceID = deviceID
        self.format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true)!
    }

    private func selectedDevice() -> AVCaptureDevice? {
        // An explicit device choice never silently turns on a different microphone.
        let device = deviceID.isEmpty ? AVCaptureDevice.default(for: .audio) : AVCaptureDevice(uniqueID: deviceID)
        guard let device, device.isConnected, device.hasMediaType(.audio) else { return nil }
        return device
    }

    package func start(receive: @escaping (AVAudioPCMBuffer) -> Void, onChange: @escaping @Sendable () -> Void) throws {
        guard selectedDevice() != nil else { throw AudioCaptureError.invalidHardwareFormat }
        self.receive = receive
        self.onChange = onChange
        Self.captureQueue.async { self.connect() }
    }

    package func restart() {
        Self.captureQueue.async {
            guard self.receive != nil else { return }
            self.disconnect()
            self.connect()
        }
    }

    private func connect() {
        guard let device = selectedDevice(), let input = try? AVCaptureDeviceInput(device: device) else {
            onChange?()
            return
        }

        let session = AVCaptureSession()
        let output = AVCaptureAudioDataOutput()
        guard session.canAddInput(input) else { onChange?(); return }
        session.addInput(input)
        guard session.canAddOutput(output) else { onChange?(); return }
        session.addOutput(output)
        // Request a constant format across reconnects, even when the underlying
        // microphone changes from 24 kHz Bluetooth to a 48 kHz built-in device.
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        self.session = session
        self.output = output
        output.setSampleBufferDelegate(self, queue: Self.captureQueue)
        let interrupted = onChange
        observer = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
        ) { _ in interrupted?() }
        session.startRunning()
        if !session.isRunning { onChange?() }
    }

    package func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard self.output === output, let receive, sampleBuffer.numSamples > 0,
              let description = sampleBuffer.formatDescription,
              let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              stream.mSampleRate == format.sampleRate, stream.mChannelsPerFrame == 1,
              stream.mFormatID == kAudioFormatLinearPCM, stream.mBitsPerChannel == 16 else { return }

        let count = AVAudioFrameCount(sampleBuffer.numSamples)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return }
        buffer.frameLength = count
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList
        ) == noErr else { return }
        receive(buffer)
    }

    private func disconnect() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        output?.setSampleBufferDelegate(nil, queue: nil)
        session?.stopRunning()
        output = nil
        session = nil
    }

    package func stop() {
        Self.captureQueue.async {
            self.receive = nil
            self.onChange = nil
            self.disconnect()
        }
    }
}

/// A route notification on its own is not a failure. Even digital silence
/// delivers frames, so liveness is independent of volume and voice detection.
package struct InputContinuity {
    package enum Action { case wait, reconnect, unavailable }
    private var deadline: TimeInterval
    private var attempts = 0
    private var stableSince: TimeInterval?

    package init(now: TimeInterval) { deadline = now + 3 }

    package mutating func receivedFrame(at time: TimeInterval) {
        if stableSince == nil { stableSince = time }
        if let stableSince, time - stableSince >= 5 { attempts = 0 }
        deadline = time + 1.6
    }

    package mutating func configurationChanged(at time: TimeInterval) {
        deadline = min(deadline, time + 0.8)
    }

    package mutating func check(at time: TimeInterval) -> Action {
        guard time >= deadline else { return .wait }
        guard attempts < 2 else { return .unavailable }
        attempts += 1
        deadline = time + 3
        stableSince = nil
        return .reconnect
    }
}
