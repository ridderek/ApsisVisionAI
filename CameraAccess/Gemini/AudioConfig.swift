import Foundation

public struct AudioConfig {
    public let inputSampleRate: Double
    public let outputSampleRate: Double
    public let channels: Int
    public let bitsPerSample: Int
    public let minSendBytes: Int

    public var bytesPerFrame: Int { (bitsPerSample / 8) * channels }

    public init(inputSampleRate: Double,
                outputSampleRate: Double,
                channels: Int = 1,
                bitsPerSample: Int = 16,
                chunkMs: Int = 80) {
        self.inputSampleRate = inputSampleRate
        self.outputSampleRate = outputSampleRate
        self.channels = channels
        self.bitsPerSample = bitsPerSample
        // Compute minSendBytes based on chunk duration in ms for Int16 mono PCM
        let framesPerChunk = Int((inputSampleRate * Double(chunkMs)) / 1000.0)
        self.minSendBytes = framesPerChunk * (bitsPerSample / 8) * channels
    }
}
