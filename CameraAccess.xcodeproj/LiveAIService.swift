import Foundation
import UIKit

enum LiveConnectionState: Equatable {
  case disconnected
  case connecting
  case settingUp
  case ready
  case error(String)
}

@MainActor
protocol LiveAIService: AnyObject {
  // Lifecycle
  func connect(model: String, systemInstruction: String) async -> Bool
  func disconnect()

  // Streaming (audio input). Providers may no-op if they use track-based mic (GPT).
  func sendAudio(data: Data)

  // Optional: video frames for vision providers. Providers may no-op.
  func sendVideoFrame(image: UIImage)

  // State
  var isModelSpeaking: Bool { get }
  var liveConnectionState: LiveConnectionState { get }

  // Callbacks
  var onAudioReceived: ((Data) -> Void)? { get set }
  var onInterrupted: (() -> Void)? { get set }
  var onTurnComplete: (() -> Void)? { get set }
  var onInputTranscription: ((String) -> Void)? { get set }
  var onOutputTranscription: ((String) -> Void)? { get set }
  var onDisconnected: ((String?) -> Void)? { get set }
  var onLatencyMeasured: ((Double) -> Void)? { get set }

  // Debug metrics (optional)
  // Providers should call this in DEBUG builds to surface lightweight metrics to the UI.
  // Keep kinds small; use tags/fields to avoid enum explosion over time.
  struct MetricsEvent {
    public enum Kind: String {
      case interrupt
      case cancel
      case sessionUpdate
      case error
      case connection
      case latency
    }

    // A small, stable kind for rough grouping
    public let kind: Kind

    // Human-readable message (optional)
    public let message: String?

    // Wall-clock timestamp; suitable for user-visible timelines
    public let timestamp: Date

    // Tags for filtering/aggregation (e.g., source, phase, reason, state)
    // Examples:
    //  - source: "mic" | "boost"
    //  - phase: "requested" | "sent" | "suppressed" | "ack" | "opened" | "connected" | "disconnected"
    //  - reason: "debounce" | "notSpeaking" | "minSpeakTime" | "dcNotOpen"
    public let tags: [String: String]?

    // Numeric fields for measurements (e.g., latencyMs)
    public let numeric: [String: Double]?

    // Optional correlation id for tying related events (e.g., responseId/turnId)
    public let contextId: String?

    public init(
      kind: Kind,
      message: String? = nil,
      timestamp: Date = Date(),
      tags: [String: String]? = nil,
      numeric: [String: Double]? = nil,
      contextId: String? = nil
    ) {
      self.kind = kind
      self.message = message
      self.timestamp = timestamp
      self.tags = tags
      self.numeric = numeric
      self.contextId = contextId
    }
  }

  var onMetricsEvent: ((MetricsEvent) -> Void)? { get set }
}
