import Foundation
import SwiftUI

// Audio configuration presets for different providers
enum AudioPreset {
  case gemini16k
  case openAI24k
}

extension AudioPreset {
  var config: AudioConfig {
    switch self {
    case .gemini16k:
      // 16 kHz mono, 16-bit, ~60ms chunks
      return AudioConfig(inputSampleRate: 16_000, outputSampleRate: 16_000, channels: 1, bitsPerSample: 16, chunkMs: 60)
    case .openAI24k:
      // 24 kHz output (model), capture at 16 kHz by default
      return AudioConfig(inputSampleRate: 16_000, outputSampleRate: 24_000, channels: 1, bitsPerSample: 16, chunkMs: 80)
    }
  }
}

enum LiveProvider: String, CaseIterable, Identifiable, Hashable {
  case gemini
  case gpt

  var id: String { rawValue }

  var displayName: String {
    switch self {
    case .gemini: return "Gemini"
    case .gpt: return "GPT"
    }
  }
}

enum GPTModel: String, CaseIterable, Identifiable {
  case realtime = "gpt-realtime"
  case realtimeMini = "gpt-realtime-mini"

  var id: String { rawValue }
  var displayName: String {
    switch self {
    case .realtime: return "GPT Realtime"
    case .realtimeMini: return "GPT Realtime Mini"
    }
  }
}

enum VisionMode: String, CaseIterable, Identifiable {
  case document
  case scan
  var id: String { rawValue }
  var displayName: String {
    switch self {
    case .document: return "Document"
    case .scan: return "Scan"
    }
  }
}

struct VisionTuning {
  let interval: TimeInterval
  let intervalWhileSpeaking: TimeInterval
  let intervalBoost: TimeInterval
  let jpegQuality: CGFloat
}

@MainActor
class LiveSessionViewModel: ObservableObject {
  @Published var isGeminiActive: Bool = false
  @Published var connectionState: GeminiConnectionState = .disconnected
  @Published var isModelSpeaking: Bool = false
  @Published var errorMessage: String?
  @Published var userTranscript: String = ""
  @Published var aiTranscript: String = ""
  @Published var toolCallStatus: ToolCallStatus = .idle
  @Published var liveConnectionState: LiveConnectionState = .disconnected
  @Published var provider: LiveProvider = .gemini
  @Published var gptModel: GPTModel = .realtime
  @Published var interactiveGuidanceEnabled: Bool = true
  @Published var visionMode: VisionMode = .scan // default to Scan for responsiveness
  @Published private(set) var isStartingSession: Bool = false

  #if DEBUG
  @Published var devMetrics: [LiveAIMetricsEvent] = []
  private let devMetricsCapacity: Int = 100

  var devInterruptCounts: (requested: Int, sent: Int, suppressed: Int) {
    let filtered = devMetrics.filter { $0.kind == .interrupt }
    let requested = filtered.filter { $0.tags?["phase"] == "requested" }.count
    let sent = filtered.filter { $0.tags?["phase"] == "sent" }.count
    let suppressed = filtered.filter { $0.tags?["phase"] == "suppressed" }.count
    return (requested, sent, suppressed)
  }

  var devCancelCounts: (requested: Int, sent: Int, ack: Int) {
    let filtered = devMetrics.filter { $0.kind == .cancel }
    let requested = filtered.filter { $0.tags?["phase"] == "requested" }.count
    let sent = filtered.filter { $0.tags?["phase"] == "sent" }.count
    let ack = filtered.filter { $0.tags?["phase"] == "ack" }.count
    return (requested, sent, ack)
  }

  var devSessionUpdateCounts: (sent: Int, ack: Int) {
    let filtered = devMetrics.filter { $0.kind == .sessionUpdate }
    let sent = filtered.filter { $0.tags?["phase"] == "sent" }.count
    let ack = filtered.filter { $0.tags?["phase"] == "ack" }.count
    return (sent, ack)
  }

  var devDataChannelInfo: (openedCount: Int, lastOpened: Date?) {
    let filtered = devMetrics.filter { $0.kind == .connection && $0.tags?["phase"] == "opened" }
    return (filtered.count, filtered.last?.timestamp)
  }

  var devErrorInfo: (count: Int, lastMessage: String?) {
    let filtered = devMetrics.filter { $0.kind == .error }
    return (filtered.count, filtered.last?.message)
  }

  var devLatencyInfo: (lastMs: Double?, avgMs: Double?) {
    let values = devMetrics.compactMap { $0.kind == .latency ? $0.numeric?["latencyMs"] : nil }
    let last = values.last
    let avg = values.isEmpty ? nil : (values.reduce(0, +) / Double(values.count))
    return (last, avg)
  }
  #endif

  private let geminiService = GeminiLiveService()
  private var gptService: OpenAIRealtimeService?
  private let openClawBridge = OpenClawBridge()
  private var toolCallRouter: ToolCallRouter?
  private var audioManager: AudioManager
  private var lastVideoFrameTime: Date = .distantPast
  private var boostUntil: Date = .distantPast
  private let boostDuration: TimeInterval = 2.0

  private var currentService: LiveAIService?

  init(audioManager: AudioManager) {
    self.audioManager = audioManager
  }

  convenience init() {
    self.init(audioManager: AudioManager(config: AudioPreset.gemini16k.config))
  }

  var streamingMode: StreamingMode = .glasses       

  private func bindCallbacksForGPTService(_ service: LiveAIService) {
    // Audio out
    // service.onAudioReceived = { [weak self] data in
    //   self?.audioManager.playAudio(data: data)
    // }
    // Turn/interrupt
    service.onInterrupted = { [weak self] in self?.audioManager.stopPlayback() }
    service.onTurnComplete = { [weak self] in
      guard let self else { return }
      Task { @MainActor in self.userTranscript = "" }
    }
    // Transcripts
    // service.onInputTranscription = { [weak self] text in
    //   guard let self else { return }
    //   Task { @MainActor in self.userTranscript += text; self.aiTranscript = "" }
    // }
    // service.onOutputTranscription = { [weak self] text in
    //   guard let self else { return }
    //   Task { @MainActor in self.aiTranscript += text }
    // }
    // Disconnect
    service.onDisconnected = { [weak self] reason in
      guard let self else { return }
      Task { @MainActor in
        guard self.isGeminiActive else { return }
        self.stopSession()
        self.errorMessage = "Connection lost: \(reason ?? "Unknown error")"
      }
    }
    #if DEBUG
    service.onMetricsEvent = { [weak self] event in
      guard let self else { return }
      Task { @MainActor in
        self.appendMetric(event)
      }
    }
    #endif
  }

  #if DEBUG
  private func appendMetric(_ event: LiveAIMetricsEvent) {
    devMetrics.append(event)
    if devMetrics.count > devMetricsCapacity {
      let overflow = devMetrics.count - devMetricsCapacity
      devMetrics.removeFirst(overflow)
    }
  }
  #endif

  func switchProvider(_ newProvider: LiveProvider) async {
    // Stop current session to avoid races
    stopSession()

    // Update provider
    provider = newProvider

    // Recreate AudioManager with the correct sample rate for the provider
    let cfg: AudioConfig = (newProvider == .gpt) ? AudioPreset.openAI24k.config : AudioPreset.gemini16k.config
    audioManager = AudioManager(config: cfg)

    // Restart the session (currently only Gemini is implemented)
    await startSession()
  }

  func applySelection(provider newProvider: LiveProvider, gptModel newModel: GPTModel? = nil) async {
    // Stop current session
    stopSession()

    // Update selections
    if let newModel { self.gptModel = newModel }
    provider = newProvider

    // Recreate AudioManager with the correct sample rate
    let cfg: AudioConfig = (newProvider == .gpt) ? AudioPreset.openAI24k.config : AudioPreset.gemini16k.config
    audioManager = AudioManager(config: cfg)

    // Restart session
    await startSession()
    applyVisionTuningToService()
  }

  private func bindCallbacksForGPT(_ service: OpenAIRealtimeService) {
    // Wire audio callbacks to GPT
    audioManager.onAudioCaptured = { [weak self] data in
      guard let self else { return }
      Task { @MainActor in
        // Strong interrupt on user speech start (debounced in service)
        service.interruptCurrentResponse()
        service.sendAudio(data: data)
      }
    }

    // GPT -> audio out
    service.onAudioReceived = { [weak self] data in
      self?.audioManager.playAudio(data: data)
    }

    // GPT -> interruptions
    service.onInterrupted = { [weak self] in
      self?.audioManager.stopPlayback()
    }

    // GPT -> transcripts
    service.onInputTranscription = { [weak self] text in
      guard let self else { return }
      Task { @MainActor in
        self.userTranscript += text
        self.aiTranscript = ""
      }
    }

    service.onOutputTranscription = { [weak self] text in
      guard let self else { return }
      Task { @MainActor in
        self.aiTranscript += text
      }
    }

    // GPT -> disconnection
    service.onDisconnected = { [weak self] reason in
      guard let self else { return }
      Task { @MainActor in
        guard self.isGeminiActive else { return }
        self.stopSession()
        self.errorMessage = "Connection lost: \(reason ?? "Unknown error")"
      }
    }
  }

  func startSession() async {
    // Diagnostics: trace start attempts
    NSLog("[LiveVM] startSession attempt id=%@", String(describing: ObjectIdentifier(self)))
    // Prevent re-entrancy and parallel connections
    guard !isStartingSession else { return }
    isStartingSession = true
    NSLog("[LiveVM] startSession started")
    defer { isStartingSession = false }

    // Also avoid starting while transitioning
    if liveConnectionState == .connecting || liveConnectionState == .settingUp {
      return
    }

    guard !isGeminiActive else { return }

    if provider == .gpt {
      // Fetch ephemeral token from backend
      guard let tokenURL = GPTConfig.tokenURL, GPTConfig.isConfigured else {
        errorMessage = "GPT token endpoint not configured"
        return
      }
      #if DEBUG
      let headerKeys = Array(GPTConfig.tokenRequestHeaders.keys)
      NSLog("[GPT] Token URL: %@", tokenURL.absoluteString)
      NSLog("[GPT] Token header keys: %@", headerKeys.joined(separator: ", "))
      #endif
      let tokenProvider = OpenAIRealtimeTokenProvider(tokenURL: tokenURL, headers: GPTConfig.tokenRequestHeaders)

      do {
        let token = try await tokenProvider.fetchOpenAIRealtimeToken()
        #if DEBUG
        NSLog("[GPT] Fetched ephemeral token (length=%d)", token.count)
        #endif

        let instruction = GPTConfig.defaultSystemInstruction

        // Prepare GPT service and bindings
        let service = OpenAIRealtimeService()
        self.currentService = service
        bindCallbacksForGPTService(service)

        service.onEvent = { [weak self] event in
          guard let self else { return }
          switch event {
          case .audioReceived(let data):
            self.audioManager.playAudio(data: data)
          case .inputTranscript(let text):
            Task { @MainActor in
              self.userTranscript += text
              self.aiTranscript = ""
            }
          case .outputTranscript(let text):
            Task { @MainActor in
              self.aiTranscript += text
            }
          #if DEBUG
          case .metrics(let evt):
            Task { @MainActor in self.appendMetric(evt) }
          #endif
          default:
            break
          }
        }

        service.onStateChanged = { [weak self] state, speaking in
          guard let self else { return }
          Task { @MainActor in
            self.liveConnectionState = state
            self.isModelSpeaking = speaking
          }
        }

        // Configure AVAudioSession for duplex (WebRTC will manage mic+speaker)
        do {
          try audioManager.setupAudioSession(useIPhoneMode: streamingMode == .iPhone)
        } catch {
          errorMessage = "Audio setup failed: \(error.localizedDescription)"
          isGeminiActive = false
          return
        }

        #if DEBUG
        NSLog("[GPT] Using model: %@", gptModel.rawValue)
        #endif
        let setupOk = await (currentService?.connect(model: gptModel.rawValue, systemInstruction: instruction) ?? false)

        if !setupOk {
          #if DEBUG
          NSLog("[GPT] Connect failed")
          #endif
          let detailed: String
          if case .error(let msg) = self.currentService?.liveConnectionState {
            detailed = msg
          } else {
            detailed = "Failed to connect to GPT"
          }
          errorMessage = detailed
          isGeminiActive = false
          connectionState = .disconnected
          return
        }

        // TODO: Observe GPT state when available; for now set ready
        #if DEBUG
        NSLog("[GPT] Connected and ready")
        #endif
        connectionState = .ready
        isGeminiActive = true
        audioManager.warmUpPlayback()

        applyVisionTuningToService()

        return
      } catch {
        #if DEBUG
        NSLog("[GPT] Error: %@", error.localizedDescription)
        #endif
        errorMessage = error.localizedDescription
        isGeminiActive = false
        return
      }
    }

    guard GeminiConfig.isConfigured else {
      errorMessage = "Gemini API key not configured. Open GeminiConfig.swift and replace YOUR_GEMINI_API_KEY with your key from https://aistudio.google.com/apikey"
      return
    }

    isGeminiActive = true

    // Use unified service for Gemini via adapter
    let geminiAdapter = GeminiLiveAdapter(gemini: geminiService)
    self.currentService = geminiAdapter

    geminiAdapter.onStateChanged = { [weak self] state, speaking in
      guard let self else { return }
      Task { @MainActor in
        self.liveConnectionState = state
        self.isModelSpeaking = speaking
      }
    }

    geminiAdapter.onEvent = { [weak self] event in
      guard let self else { return }
      switch event {
      case .toolCall(let toolCall):
        Task { @MainActor in
          for call in toolCall.functionCalls {
            self.toolCallRouter?.handleToolCall(call) { [weak self] response in
              self?.currentService?.sendToolResponse(response)
            }
          }
        }
      case .toolCallCancellation(let cancellation):
        Task { @MainActor in
          self.toolCallRouter?.cancelToolCalls(ids: cancellation.ids)
        }
      case .audioReceived(let data):
        self.audioManager.playAudio(data: data)
      case .inputTranscript(let text):
        Task { @MainActor in
          self.userTranscript += text
          self.aiTranscript = ""
        }
      case .outputTranscript(let text):
        Task { @MainActor in
          self.aiTranscript += text
        }
      #if DEBUG
      case .metrics(let evt):
        Task { @MainActor in self.appendMetric(evt) }
      #endif
      default:
        break
      }
    }

    bindCallbacksForGPTService(geminiAdapter)

    // Wire audio callbacks
    audioManager.onAudioCaptured = { [weak self] data in
      guard let self else { return }
      Task { @MainActor in
        // iPhone mode: mute mic while model speaks to prevent echo feedback
        // (loudspeaker + co-located mic overwhelms iOS echo cancellation)
        if self.streamingMode == .iPhone && (self.currentService?.isModelSpeaking == true) { return }
        self.currentService?.sendAudio(data: data)
      }
    }

    // Removed direct geminiService callbacks:
    // geminiService.onAudioReceived
    // geminiService.onInterrupted
    // geminiService.onTurnComplete
    // geminiService.onInputTranscription
    // geminiService.onOutputTranscription
    // geminiService.onDisconnected

    // New OpenClaw session per Gemini session (fresh context, no stale memory)
    openClawBridge.resetSession()

    // Wire tool call handling
    toolCallRouter = ToolCallRouter(bridge: openClawBridge)

    // Removed geminiService.onToolCall and onToolCallCancellation wiring

    // Setup audio
    do {
      try audioManager.setupAudioSession(useIPhoneMode: streamingMode == .iPhone)
    } catch {
      errorMessage = "Audio setup failed: \(error.localizedDescription)"
      isGeminiActive = false
      return
    }

    // Connect using currentService
    let setupOk = await (self.currentService?.connect() ?? false)

    if !setupOk {
      let msg: String
      if case .error(let err) = self.currentService?.liveConnectionState {
        msg = err
      } else {
        msg = "Failed to connect to Gemini"
      }
      errorMessage = msg
      currentService?.disconnect()
      currentService = nil
      isGeminiActive = false
      connectionState = .disconnected
      return
    }

    // Start mic capture
    do {
      try audioManager.startCapture()
      audioManager.warmUpPlayback()
    } catch {
      errorMessage = "Mic capture failed: \(error.localizedDescription)"
      currentService?.disconnect()
      currentService = nil
      isGeminiActive = false
      connectionState = .disconnected
      return
    }
  }

  func stopSession() {
    toolCallRouter?.cancelAll()
    toolCallRouter = nil
    audioManager.stopCapture()
    // Removed direct call to geminiService.disconnect()
    currentService?.disconnect()
    currentService = nil
    gptService?.disconnect()
    gptService = nil
    isGeminiActive = false
    connectionState = .disconnected
    isModelSpeaking = false
    userTranscript = ""
    aiTranscript = ""
    toolCallStatus = .idle
    liveConnectionState = .disconnected
  }

  func triggerVisionBoost() {
    triggerVisionBoost(userTriggered: false)
  }

  func triggerUserVisionBoost() {
    // User-triggered boost; apply interactive guidance policy for interrupting
    triggerVisionBoost(userTriggered: true)
  }

  // MARK: - UI Intents

  func onBoostTap() {
    // Silent boost: increase frame rate briefly; optional interrupt handled inside triggerUserVisionBoost
    triggerUserVisionBoost()
  }

  func onAnalyzeTap() {
    // Boost first so at least one fresh frame lands; then request analysis after a tiny delay
    triggerUserVisionBoost()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
      self?.currentService?.requestAnalysis()
    }
  }

  func speakTest() {
    // Trigger a generic analysis/response; underlying service will handle audio/text
    currentService?.requestAnalysis()
  }

  func triggerVisionBoost(userTriggered: Bool) {
    // Extend boost from the later of now or existing boostUntil
    let base = max(Date(), boostUntil)
    boostUntil = base.addingTimeInterval(boostDuration)

    // Only interrupt on boost if it was user-triggered AND interactive guidance is enabled
    if userTriggered && interactiveGuidanceEnabled && isModelSpeaking {
      if let gpt = currentService as? OpenAIRealtimeService {
        gpt.interruptCurrentResponse()
      }
    }
  }

  private func currentVisionTuning() -> VisionTuning {
    switch visionMode {
    case .document:
      return VisionTuning(
        interval: 0.25,
        intervalWhileSpeaking: 0.75,
        intervalBoost: 0.15,
        jpegQuality: 0.70
      )
    case .scan:
      return VisionTuning(
        interval: 0.12,
        intervalWhileSpeaking: 0.33,
        intervalBoost: 0.10,
        jpegQuality: 0.55
      )
    }
  }

  private func currentVideoInterval() -> TimeInterval {
    let tuning = currentVisionTuning()
    let now = Date()
    if now < boostUntil { return tuning.intervalBoost }
    return isModelSpeaking ? tuning.intervalWhileSpeaking : tuning.interval
  }

  func sendVideoFrameIfThrottled(image: UIImage) {
    guard isGeminiActive, liveConnectionState == .ready else { return }

    let now = Date()
    let interval = currentVideoInterval()

    guard now.timeIntervalSince(lastVideoFrameTime) >= interval else { return }
    lastVideoFrameTime = now

    currentService?.sendVideoFrame(image: image)
  }

  private func applyVisionTuningToService() {
    let tuning = currentVisionTuning()
    if let gpt = currentService as? OpenAIRealtimeService {
      gpt.setVisionJPEGQuality(tuning.jpegQuality)
    }
  }

  func setVisionMode(_ mode: VisionMode) {
    visionMode = mode
    applyVisionTuningToService()
  }
}

