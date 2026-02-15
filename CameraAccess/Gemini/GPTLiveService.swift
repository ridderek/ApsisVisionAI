import Foundation

// Placeholder GPT live service. Wire this to your GPT Realtime WebRTC SDK/API.
@MainActor
final class GPTLiveService: ObservableObject, LiveService {
  // Published state
  @Published var isModelSpeaking: Bool = false

  // Callbacks
  var onAudioReceived: ((Data) -> Void)?
  var onInterrupted: (() -> Void)?
  var onTurnComplete: (() -> Void)?
  var onInputTranscription: ((String) -> Void)?
  var onOutputTranscription: ((String) -> Void)?
  var onDisconnected: ((String?) -> Void)?

  // Internal state (expand with WebRTC peer, tracks, data channel, etc.)
  private(set) var isConnected: Bool = false

  init() {}

  /// Connects using default placeholder behavior to satisfy LiveService protocol.
  /// Replace with a real implementation that fetches an ephemeral token and calls the parameterized connect.
  func connect() async -> Bool {
    // TODO: Implement real connection using ephemeral token flow
    isConnected = true
    return isConnected
  }

  /// Connects to OpenAI Realtime using a short-lived client secret (ephemeral token).
  /// Returns true once the realtime channel is ready to stream audio.
  func connect(
    ephemeralToken: String,
    model: String,
    systemInstruction: String,
    audioSampleRate: Int = 24_000
  ) async -> Bool {
    validateConfig(model: model, sampleRate: audioSampleRate)
    // TODO: Implement WebRTC connect sequence:
    // 1) Create peer connection
    // 2) Create data channel for events
    // 3) Add audio track (microphone) for capture
    // 4) Build SDP offer and set local description
    // 5) POST offer to GPTConfig.callsURL with Authorization: Bearer ek_... (ephemeral)
    // 6) Receive SDP answer and set remote description
    // 7) Observe connection state and media tracks
    // 8) Mark isConnected = true when ready
    isConnected = true
    return isConnected
  }

  func disconnect() {
    // TODO: Close data channel, peer connection, clear state
    isConnected = false
  }

  func sendAudio(data: Data) {
    // Track-based mic path: audio is sent via the WebRTC audio track, not here.
    // This function may be unused in track mode but kept for interface parity.
  }

  private func validateConfig(model: String, sampleRate: Int) {
    #if DEBUG
    if model != GPTConfig.model {
      NSLog("[GPT] Warning: model '%@' != GPTConfig.model '%@'", model, GPTConfig.model)
    }
    if sampleRate != GPTConfig.inputSampleRate {
      NSLog("[GPT] Warning: sampleRate %d != GPTConfig.inputSampleRate %d", sampleRate, GPTConfig.inputSampleRate)
    }
    #endif
  }
}
