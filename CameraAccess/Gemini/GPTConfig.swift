import Foundation

enum GPTConfig {
  // GA Realtime model supporting image input
  static let model = "gpt-realtime"

  // Backend endpoint that returns: { "client_secret": "ek_...", "expires_at": <int> }
  // Replace per environment (dev/staging/prod)
  static let tokenURLString = "http://Dereks-MacBook-Pro.local:3000/openai/realtime-token"

  // Optional headers to include when fetching the ephemeral token
  static let tokenRequestHeaders: [String: String] = [
    "X-App-Token": "some-long-random-string"
  ]
  // "Authorization": "Bearer <your-app-session-token>",
  // "X-App-Version": "1.0.0",
  // "X-Device-Id": "<uuid>"

  // Audio + feature flags
  // Note: In GPT (WebRTC) mode, mic and remote audio are handled by WebRTC.
  // These serve as policy/sanity checks and for logging.
  static let inputSampleRate = 24_000
  static let outputSampleRate = 24_000
  static let enableTranscripts = true
  static let enableVision = true
  static let enableServerVAD = false

  // Vision (data channel) tuning
  static let videoFrameInterval: TimeInterval = 0.15               // ~6–7 fps
  static let videoFrameIntervalWhileSpeaking: TimeInterval = 0.50  // ~2 fps
  static let videoFrameIntervalBoost: TimeInterval = 0.12          // ~8 fps
  static let videoJPEGQuality: CGFloat = 0.55                      // good tradeoff

  // Fallback only — prefer passing your real instruction into connect()
  static let defaultSystemInstruction = "You are a helpful, concise assistant."

  static var tokenURL: URL? { URL(string: tokenURLString) }

  static var isConfigured: Bool {
    guard let url = tokenURL else { return false }
    guard url.scheme == "http" || url.scheme == "https" else { return false }
    return !tokenURLString.contains("<your-domain>")
  }

  // Realtime SDP exchange endpoint (GA WebRTC)
  static let callsURL = URL(string: "https://api.openai.com/v1/realtime/calls?model=gpt-realtime")!
}

