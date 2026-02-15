import Foundation
import UIKit

@MainActor
final class GeminiLiveAdapter: LiveAIService {
  // Underlying Gemini service
  private let gemini: GeminiLiveService

  // MARK: - Callbacks (LiveAIService)
  var onAudioReceived: ((Data) -> Void)?
  var onInterrupted: (() -> Void)?
  var onTurnComplete: (() -> Void)?
  var onInputTranscription: ((String) -> Void)?
  var onOutputTranscription: ((String) -> Void)?
  var onDisconnected: ((String?) -> Void)?

  // MARK: - State
  var isModelSpeaking: Bool { gemini.isModelSpeaking }

  var liveConnectionState: LiveConnectionState {
    switch gemini.connectionState {
    case .disconnected: return .disconnected
    case .connecting: return .connecting
    case .ready: return .ready
    case .error(let msg): return .error(msg)
    default: return .settingUp
    }
  }

  init(gemini: GeminiLiveService = GeminiLiveService()) {
    self.gemini = gemini
    bindCallbacks()
  }

  private func bindCallbacks() {
    gemini.onAudioReceived = { [weak self] data in self?.onAudioReceived?(data) }
    gemini.onInterrupted = { [weak self] in self?.onInterrupted?() }
    gemini.onTurnComplete = { [weak self] in self?.onTurnComplete?() }
    gemini.onInputTranscription = { [weak self] text in self?.onInputTranscription?(text) }
    gemini.onOutputTranscription = { [weak self] text in self?.onOutputTranscription?(text) }
    gemini.onDisconnected = { [weak self] reason in self?.onDisconnected?(reason) }
  }

  // MARK: - LiveAIService
  func connect(model: String, systemInstruction: String) async -> Bool {
    // Gemini does not use model/systemInstruction here; ignore or forward if supported
    return await gemini.connect()
  }

  func disconnect() {
    gemini.disconnect()
  }

  func sendAudio(data: Data) {
    gemini.sendAudio(data: data)
  }

  func sendVideoFrame(image: UIImage) {
    gemini.sendVideoFrame(image: image)
  }
}
