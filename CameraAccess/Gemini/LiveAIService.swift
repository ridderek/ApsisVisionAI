import Foundation
import UIKit

public enum LiveConnectionState: Equatable {
  case disconnected
  case connecting
  case settingUp
  case ready
  case error(String)
}

// Single source of truth for all live AI service events
public enum LiveEvent {
  case connectionStateChanged(LiveConnectionState)
  case speakingChanged(Bool)
  case inputTranscript(String)
  case outputTranscript(String)
  case audioReceived(Data)
  case toolCall(GeminiToolCall)
  case toolCallCancellation(GeminiToolCallCancellation)
  #if DEBUG
  case metrics(LiveAIMetricsEvent)
  #endif
}

@MainActor
public protocol LiveAIService: AnyObject {
  var liveConnectionState: LiveConnectionState { get }
  var isModelSpeaking: Bool { get }

  // Callbacks
  var onAudioReceived: ((Data) -> Void)? { get set }
  var onTurnComplete: (() -> Void)? { get set }
  var onInterrupted: (() -> Void)? { get set }
  var onDisconnected: ((String?) -> Void)? { get set }
  var onInputTranscription: ((String) -> Void)? { get set }
  var onOutputTranscription: ((String) -> Void)? { get set }
  var onStateChanged: ((LiveConnectionState, Bool) -> Void)? { get set }
  var onEvent: ((LiveEvent) -> Void)? { get set }

  #if DEBUG
  // Optional metrics callback for debug/dev overlays
  var onMetricsEvent: ((LiveAIMetricsEvent) -> Void)? { get set }
  #endif

  // Lifecycle
  func connect() async -> Bool
  func connect(model: String, systemInstruction: String) async -> Bool
  func disconnect()

  // Streaming
  func sendAudio(data: Data)
  func sendVideoFrame(image: UIImage)
  func sendToolResponse(_ response: [String: Any])

  // Optional semantic request for assistant analysis/response
  func requestAnalysis()
}

public extension LiveAIService {
  // Default implementation: parameterized connect calls the parameterless one.
  func connect(model: String, systemInstruction: String) async -> Bool { await connect() }
  func sendToolResponse(_ response: [String: Any]) {}
  func requestAnalysis() {}
}

public struct LiveAIMetricsEvent {
  public enum Kind {
    case connection
    case sessionUpdate
    case interrupt
    case cancel
    case error
    case latency
  }
  public let kind: Kind
  public let message: String
  public let tags: [String: String]?
  public let numeric: [String: Double]?
  public let timestamp: Date
  public let contextId: String?

  public init(
    kind: Kind,
    message: String,
    tags: [String: String]? = nil,
    numeric: [String: Double]? = nil,
    contextId: String? = nil,
    timestamp: Date = Date()
  ) {
    self.kind = kind
    self.message = message
    self.tags = tags
    self.numeric = numeric
    self.contextId = contextId
    self.timestamp = timestamp
  }
}

