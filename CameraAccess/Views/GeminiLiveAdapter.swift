import Foundation
import UIKit

@MainActor
final class GeminiLiveAdapter: LiveAIService {
  // Underlying Gemini service
  private let gemini: GeminiLiveService

  // LiveAIService state exposure
  var liveConnectionState: LiveConnectionState {
    switch gemini.connectionState {
    case .disconnected: return .disconnected
    case .connecting: return .connecting
    case .settingUp: return .settingUp
    case .ready: return .ready
    case .error(let msg): return .error(msg)
    }
  }

  var isModelSpeaking: Bool { gemini.isModelSpeaking }

  // Callbacks required by LiveAIService
  var onAudioReceived: ((Data) -> Void)?
  var onTurnComplete: (() -> Void)?
  var onInterrupted: (() -> Void)?
  var onDisconnected: ((String?) -> Void)?
  var onInputTranscription: ((String) -> Void)?
  var onOutputTranscription: ((String) -> Void)?
  var onStateChanged: ((LiveConnectionState, Bool) -> Void)?
  var onEvent: ((LiveEvent) -> Void)?

  #if DEBUG
  var onMetricsEvent: ((LiveAIMetricsEvent) -> Void)?
  #endif

  init(gemini: GeminiLiveService) {
    self.gemini = gemini

    // Bridge Gemini callbacks to LiveAIService callbacks
    self.gemini.onAudioReceived = { [weak self] data in
      self?.onAudioReceived?(data)
      self?.onEvent?(.audioReceived(data))
    }
    self.gemini.onTurnComplete = { [weak self] in
      self?.onTurnComplete?()
      self?.onStateChanged?(self?.liveConnectionState ?? .disconnected, false)
    }
    self.gemini.onInterrupted = { [weak self] in
      self?.onInterrupted?()
      self?.onStateChanged?(self?.liveConnectionState ?? .disconnected, false)
    }
    self.gemini.onDisconnected = { [weak self] reason in
      self?.onDisconnected?(reason)
      self?.onStateChanged?(.disconnected, false)
    }
    self.gemini.onInputTranscription = { [weak self] text in
      self?.onInputTranscription?(text)
      self?.onEvent?(.inputTranscript(text))
    }
    self.gemini.onOutputTranscription = { [weak self] text in
      self?.onOutputTranscription?(text)
      self?.onEvent?(.outputTranscript(text))
    }

    // Subscribe to unified state changes
    self.gemini.onConnectionStateChanged = { [weak self] state in
      guard let self = self else { return }
      self.onStateChanged?(self.liveConnectionState, self.isModelSpeaking)
      self.onEvent?(.connectionStateChanged(self.liveConnectionState))
    }
    self.gemini.onSpeakingChanged = { [weak self] speaking in
      guard let self = self else { return }
      self.onStateChanged?(self.liveConnectionState, speaking)
      self.onEvent?(.speakingChanged(speaking))
    }

    // Forward tool call events via onEvent
    gemini.onToolCall = { [weak self] call in
      self?.onEvent?(.toolCall(call))
    }
    gemini.onToolCallCancellation = { [weak self] cancellation in
      self?.onEvent?(.toolCallCancellation(cancellation))
    }
  }

  // MARK: - LiveAIService

  func connect() async -> Bool {
    let ok = await gemini.connect()
    #if DEBUG
    if ok {
      self.onMetricsEvent?(LiveAIMetricsEvent(
        kind: .connection,
        message: "gemini connected",
        tags: ["phase": "connected"],
        contextId: nil
      ))
    }
    #endif

    self.onStateChanged?(liveConnectionState, isModelSpeaking)
    self.onEvent?(.connectionStateChanged(liveConnectionState))

    return ok
  }

  func connect(model: String, systemInstruction: String) async -> Bool {
    // Gemini service currently ignores model/systemInstruction here; use config in GeminiConfig
    return await connect()
  }

  func disconnect() {
    gemini.disconnect()
    #if DEBUG
    self.onMetricsEvent?(LiveAIMetricsEvent(
      kind: .connection,
      message: "gemini disconnected",
      tags: ["phase": "disconnected"],
      contextId: nil
    ))
    #endif
  }

  func sendAudio(data: Data) {
    gemini.sendAudio(data: data)
  }

  func sendVideoFrame(image: UIImage) {
    gemini.sendVideoFrame(image: image)
  }

  func sendToolResponse(_ response: [String: Any]) {
    gemini.sendToolResponse(response)
  }
}
