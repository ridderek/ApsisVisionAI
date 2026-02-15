import Foundation

// Provider-agnostic live service interface for real-time audio/model streaming
protocol LiveService: AnyObject {
  // MARK: - Callbacks (set by the owner)
  var onAudioReceived: ((Data) -> Void)? { get set }
  var onInterrupted: (() -> Void)? { get set }
  var onTurnComplete: (() -> Void)? { get set }
  var onInputTranscription: ((String) -> Void)? { get set }
  var onOutputTranscription: ((String) -> Void)? { get set }
  var onDisconnected: ((String?) -> Void)? { get set }

  // MARK: - Lifecycle
  func connect() async -> Bool
  func disconnect()

  // MARK: - Streaming
  func sendAudio(data: Data)
}
