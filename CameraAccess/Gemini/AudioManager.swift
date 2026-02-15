import AVFoundation
import Foundation

final class AudioManager {
    var onAudioCaptured: ((Data) -> Void)?

    private let audioEngine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private var isCapturing = false

    private let config: AudioConfig
    private let outputFormat: AVAudioFormat

    // Accumulate PCM into ~chunkMs chunks before sending
    private let sendQueue = DispatchQueue(label: "audio.accumulator")
    private var accumulatedData = Data()
    private let minSendBytes: Int

    init(config: AudioConfig) {
        self.config = config
        self.outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: config.outputSampleRate,
            channels: AVAudioChannelCount(config.channels),
            interleaved: true
        )!
        self.minSendBytes = config.minSendBytes
    }

    func setupAudioSession(useIPhoneMode: Bool = false) throws {
        let session = AVAudioSession.sharedInstance()
        let mode: AVAudioSession.Mode = useIPhoneMode ? .voiceChat : .videoChat

        // Choose Bluetooth profile options per platform
        let options: AVAudioSession.CategoryOptions
        #if os(iOS)
        options = [.defaultToSpeaker, .allowBluetoothHFP]
        #else
        options = [.defaultToSpeaker, .allowBluetooth]
        #endif

        try session.setCategory(
            .playAndRecord,
            mode: mode,
            options: options
        )

        // Preferred sample rate for the I/O hardware. Actual may differ; we still resample as needed.
        try session.setPreferredSampleRate(max(config.inputSampleRate, config.outputSampleRate))
        try session.setPreferredIOBufferDuration(0.032)
        try session.setActive(true)

        let route = session.currentRoute
        print("[Audio] route:", route)
        print("[Audio] outputVolume:", session.outputVolume)
        for out in route.outputs {
            print("[Audio] output:", out.portType.rawValue, out.portName)
        }

        if !useIPhoneMode {
            try? session.overrideOutputAudioPort(.speaker)
            let newRoute = session.currentRoute
            print("[Audio] forced speaker; route now:", newRoute)
        }

        NSLog("[Audio] Session mode: %@", useIPhoneMode ? "voiceChat (iPhone)" : "videoChat (glasses)")
        NSLog("[Audio] Preferred SR in/out: %.0f / %.0f", config.inputSampleRate, config.outputSampleRate)
    }

    func startCapture() throws {
        guard !isCapturing else { return }

        audioEngine.attach(playerNode)

        // Player uses Float32 buffers; we convert Int16->Float32 when scheduling.
        let playerFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: config.outputSampleRate,
            channels: AVAudioChannelCount(config.channels),
            interleaved: false
        )!
        audioEngine.connect(playerNode, to: audioEngine.mainMixerNode, format: playerFormat)

        let inputNode = audioEngine.inputNode
        let inputNativeFormat = inputNode.outputFormat(forBus: 0)

        NSLog("[Audio] Native input: fmt=%@ sr=%.0f ch=%d",
              inputNativeFormat.commonFormat == .pcmFormatFloat32 ? "Float32" :
                inputNativeFormat.commonFormat == .pcmFormatInt16 ? "Int16" : "Other",
              inputNativeFormat.sampleRate,
              inputNativeFormat.channelCount)

        let targetFloatFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: config.inputSampleRate,
            channels: AVAudioChannelCount(config.channels),
            interleaved: false
        )!

        let needsResample =
            inputNativeFormat.sampleRate != config.inputSampleRate ||
            inputNativeFormat.channelCount != AVAudioChannelCount(config.channels) ||
            inputNativeFormat.commonFormat != .pcmFormatFloat32

        NSLog("[Audio] Needs resample: %@", needsResample ? "YES" : "NO")

        sendQueue.async { self.accumulatedData = Data() }

        var converter: AVAudioConverter?
        if needsResample {
            converter = AVAudioConverter(from: inputNativeFormat, to: targetFloatFormat)
        }

        var tapCount = 0
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputNativeFormat) { [weak self] buffer, _ in
            guard let self else { return }
            tapCount += 1

            let floatBuffer: AVAudioPCMBuffer
            if let converter {
                guard let converted = self.convertBuffer(buffer, using: converter, targetFormat: targetFloatFormat) else {
                    if tapCount <= 3 { NSLog("[Audio] Convert failed tap #%d", tapCount) }
                    return
                }
                floatBuffer = converted
            } else {
                // Ensure we have Float32 buffer; if native isn’t Float32, converter would exist.
                floatBuffer = buffer
            }

            let pcmData = self.float32BufferToInt16Data(floatBuffer)

            self.sendQueue.async {
                self.accumulatedData.append(pcmData)
                if self.accumulatedData.count >= self.minSendBytes {
                    let chunk = self.accumulatedData
                    self.accumulatedData = Data()
                    self.onAudioCaptured?(chunk)
                }
            }
        }

        try audioEngine.start()
        playerNode.play()
        isCapturing = true
    }

    /// Schedule a tiny slice of silence to warm up the audio pipeline and reduce first-sample latency.
    func warmUpPlayback() {
        guard isCapturing else { return }

        let playerFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: config.outputSampleRate,
            channels: AVAudioChannelCount(config.channels),
            interleaved: false
        )!

        // ~10ms of silence
        let frames = AVAudioFrameCount(max(1, Int(config.outputSampleRate * 0.010)))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: playerFormat, frameCapacity: frames) else { return }
        buffer.frameLength = frames
        if let floatData = buffer.floatChannelData {
            let byteCount = Int(frames) * MemoryLayout<Float>.size
            memset(floatData[0], 0, byteCount)
        }

        playerNode.scheduleBuffer(buffer, at: nil, options: [])
        if !playerNode.isPlaying {
            playerNode.play()
        }
    }

    func playAudio(data: Data) {
        guard isCapturing, !data.isEmpty else { return }

        let playerFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: config.outputSampleRate,
            channels: AVAudioChannelCount(config.channels),
            interleaved: false
        )!

        let frameCount = UInt32(data.count / config.bytesPerFrame)
        guard frameCount > 0 else { return }

        guard let buffer = AVAudioPCMBuffer(pcmFormat: playerFormat, frameCapacity: frameCount) else { return }
        buffer.frameLength = frameCount

        guard let floatData = buffer.floatChannelData else { return }
        data.withUnsafeBytes { raw in
            guard let int16Ptr = raw.bindMemory(to: Int16.self).baseAddress else { return }
            for i in 0..<Int(frameCount) {
                floatData[0][i] = Float(int16Ptr[i]) / Float(Int16.max)
            }
        }

        playerNode.scheduleBuffer(buffer)
        if !playerNode.isPlaying {
            playerNode.play()
        }
    }

    func stopPlayback() {
        playerNode.stop()
        playerNode.play()
    }

    func stopCapture() {
        guard isCapturing else { return }
        audioEngine.inputNode.removeTap(onBus: 0)
        playerNode.stop()
        audioEngine.stop()
        audioEngine.detach(playerNode)
        isCapturing = false

        // Flush remaining audio
        sendQueue.async {
            if !self.accumulatedData.isEmpty {
                let chunk = self.accumulatedData
                self.accumulatedData = Data()
                self.onAudioCaptured?(chunk)
            }
        }
    }

    // MARK: - Helpers

    private func float32BufferToInt16Data(_ buffer: AVAudioPCMBuffer) -> Data {
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0, let floatData = buffer.floatChannelData else { return Data() }

        var int16Array = [Int16](repeating: 0, count: frameCount)
        for i in 0..<frameCount {
            let sample = max(-1.0, min(1.0, floatData[0][i]))
            int16Array[i] = Int16(sample * Float(Int16.max))
        }

        return int16Array.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    private func convertBuffer(
        _ inputBuffer: AVAudioPCMBuffer,
        using converter: AVAudioConverter,
        targetFormat: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        let ratio = targetFormat.sampleRate / inputBuffer.format.sampleRate
        let outputFrames = UInt32(Double(inputBuffer.frameLength) * ratio)
        guard outputFrames > 0 else { return nil }

        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputFrames) else {
            return nil
        }

        var error: NSError?
        var consumed = false
        converter.convert(to: outputBuffer, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return inputBuffer
        }

        if error != nil { return nil }
        return outputBuffer
    }
}
