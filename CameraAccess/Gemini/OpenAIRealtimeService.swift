import Foundation
import AVFoundation
import UIKit
import WebRTC

// Ensure LiveAIService and LiveConnectionState are available from LiveAIService.swift in the same target.

// public enum OpenAIConnectionState: Equatable {
//     case disconnected
//     case connecting
//     case settingUp
//     case ready
//     case error(String)
// }

public enum OpenAIConnectionState: Equatable {
    case disconnected
    case connecting
    case settingUp
    case ready
    case error(String)
}

@MainActor
public final class OpenAIRealtimeService: ObservableObject, LiveAIService {
    @Published public private(set) var connectionState: OpenAIConnectionState = .disconnected
    @Published public private(set) var isModelSpeaking: Bool = false

    public var liveConnectionState: LiveConnectionState {
        switch connectionState {
        case .disconnected: return .disconnected
        case .connecting: return .connecting
        case .settingUp: return .settingUp
        case .ready: return .ready
        case .error(let msg): return .error(msg)
        }
    }
    
    // Public callbacks
    public var onAudioReceived: ((Data) -> Void)?
    public var onTurnComplete: (() -> Void)?
    public var onInterrupted: (() -> Void)?
    public var onDisconnected: ((String?) -> Void)?
    public var onInputTranscription: ((String) -> Void)?
    public var onOutputTranscription: ((String) -> Void)?
    public var onLatencyMeasured: ((Double) -> Void)?
#if DEBUG
    public var onMetricsEvent: ((LiveAIMetricsEvent) -> Void)?
#endif
    public var onStateChanged: ((LiveConnectionState, Bool) -> Void)?
    public var onEvent: ((LiveEvent) -> Void)?
    
    // Private properties
    private let tokenProvider: EphemeralTokenProvider
    private var connectContinuation: CheckedContinuation<Bool, Never>?
    private var webrtc: WebRTCClient?
    private var systemInstructionValue: String = ""
    private var modelValue: String = GPTConfig.model
    private var dataChannelReady: Bool = false
    private var visionJPEGQuality: CGFloat = GPTConfig.videoJPEGQuality

    private var serverVADEnabled: Bool = GPTConfig.enableServerVAD

    // Response latency tracking placeholders
    private var connectionStartDate: Date?
    private var didReceiveAudio: Bool = false
    
    private var userSpeechEndAt: TimeInterval = 0
    private var firstAudioOutAt: TimeInterval = 0

    // Interrupt debounce state
    private var lastInterruptTime: TimeInterval = 0
    private let interruptDebounce: TimeInterval = 0.5 // 500ms
    
    private var modelSpeakingSince: TimeInterval = 0
    private let minSpeakTimeBeforeBoostInterrupt: TimeInterval = 0.2 // 200ms

    // Response request debounce to avoid double-triggering
    private var lastResponseRequestAt: Date = .distantPast
    private let responseRequestDebounce: TimeInterval = 0.4

    // Correlation id for current response/turn (if available from events)
    private var currentContextId: String?

    private var hasActiveResponse = false
    private var pendingResponseRequest = false

    public init() {
        if let tokenURL = GPTConfig.tokenURL {
            self.tokenProvider = OpenAIRealtimeTokenProvider(tokenURL: tokenURL, headers: GPTConfig.tokenRequestHeaders)
        } else {
            // Dummy URL; connection will fail early
            self.tokenProvider = OpenAIRealtimeTokenProvider(tokenURL: URL(string: "https://dummy.invalid")!, headers: [:])
        }
    }

    /// Connect to the OpenAI Realtime service using WebRTC.
    /// - Parameter systemInstruction: System instruction string.
    /// - Returns: Bool indicating success or failure.
    public func connect(model: String, systemInstruction: String) async -> Bool {
        // Store config
        self.modelValue = model
        self.systemInstructionValue = systemInstruction

        // Validate config
        guard GPTConfig.tokenURL != nil else {
            connectionState = .error("No token URL configured")
            self.onEvent?(.connectionStateChanged(.error("No token URL configured")))
            return false
        }

        // Begin connecting
        connectionState = .connecting
        self.onStateChanged?(.connecting, self.isModelSpeaking)
        self.onEvent?(.connectionStateChanged(.connecting))
        connectionStartDate = Date()
        didReceiveAudio = false

        // Fetch ephemeral token via provider
        let ephemeralToken: String
        do {
            ephemeralToken = try await tokenProvider.fetchOpenAIRealtimeToken()
        } catch {
            connectionState = .error("Token fetch failed: \(error.localizedDescription)")
            self.onEvent?(.connectionStateChanged(.error("Token fetch failed: \(error.localizedDescription)")))
            return false
        }

        connectionState = .settingUp
        self.onStateChanged?(.settingUp, self.isModelSpeaking)
        self.onEvent?(.connectionStateChanged(.settingUp))

        return await withCheckedContinuation { continuation in
            self.connectContinuation = continuation

            Task {
                // Initialize WebRTC
                self.webrtc = WebRTCClient()
                self.webrtc?.delegate = self
                self.webrtc?.createPeerConnection()

                guard let webrtc = self.webrtc else {
                    self.connectionState = .error("WebRTC client not initialized")
                    self.onEvent?(.connectionStateChanged(.error("WebRTC client not initialized")))
                    self.resolveConnect(success: false)
                    return
                }

                // Insert call to open events data channel before offer
                webrtc.openEventsDataChannel(label: "oai-events")

                webrtc.offer { offer, offerError in
                    if let offerError = offerError {
                        self.connectionState = .error("Offer failed: \(offerError.localizedDescription)")
                        self.onEvent?(.connectionStateChanged(.error("Offer failed: \(offerError.localizedDescription)")))
                        self.resolveConnect(success: false)
                        return
                    }
                    guard let offer = offer else {
                        self.connectionState = .error("Offer failed: no SDP")
                        self.onEvent?(.connectionStateChanged(.error("Offer failed: no SDP")))
                        self.resolveConnect(success: false)
                        return
                    }
                    
                    #if DEBUG
                    print("=== LOCAL SDP OFFER (first 300) ===")
                    print(offer.sdp.prefix(300))
                    #endif

                    // Send SDP offer to OpenAI Realtime Calls endpoint (GA)
                    var request = URLRequest(url: GPTConfig.callsURL)
                    request.httpMethod = "POST"
                    request.setValue("Bearer \(ephemeralToken)", forHTTPHeaderField: "Authorization")
                    request.setValue("application/sdp", forHTTPHeaderField: "Content-Type")
                    request.httpBody = offer.sdp.data(using: .utf8)

                    Task {
                        let maxAttempts = 3
                        let baseDelays: [UInt64] = [500_000_000, 1_000_000_000, 2_000_000_000] // ns
                        var attempt = 0
                        var lastError: Error?

                        while attempt < maxAttempts {
                            do {
                                let (data, response) = try await URLSession.shared.data(for: request)

                                guard let httpResponse = response as? HTTPURLResponse else {
                                  self.connectionState = .error("No HTTP response from server")
                                  self.onEvent?(.connectionStateChanged(.error("No HTTP response from server")))
                                  self.resolveConnect(success: false)
                                  return
                                }

                                #if DEBUG
                                print("=== SDP RESPONSE ===")
                                print("Status:", httpResponse.statusCode)
                                print("Headers:", httpResponse.allHeaderFields)
                                print("Body preview:", String(data: data, encoding: .utf8)?.prefix(200) ?? "nil")
                                #endif

                                if httpResponse.statusCode == 502 || httpResponse.statusCode == 503 || httpResponse.statusCode == 504 {
                                    if attempt < maxAttempts - 1 {
                                        let delay = baseDelays[min(attempt, baseDelays.count - 1)]
                                        let jitterNs = UInt64(Int.random(in: 0...150_000_000)) // up to 150ms jitter
                                        let sleepNs = delay + jitterNs
                                        #if DEBUG
                                        print("[Retry] HTTP \(httpResponse.statusCode) on attempt \(attempt + 1). Sleeping \(Double(sleepNs)/1_000_000_000) s and retrying...")
                                        #endif
                                        try await Task.sleep(nanoseconds: sleepNs)
                                        attempt += 1
                                        continue
                                    } else {
                                        let preview = String(data: data.prefix(200), encoding: .utf8) ?? "<non-utf8>"
                                        let msg = "SDP answer failed (HTTP \(httpResponse.statusCode)): \(preview)"
                                        self.connectionState = .error(msg)
                                        self.onEvent?(.connectionStateChanged(.error(msg)))
                                        self.resolveConnect(success: false)
                                        return
                                    }
                                }

                                if !(200...299).contains(httpResponse.statusCode) {
                                    let preview = String(data: data.prefix(200), encoding: .utf8) ?? "<non-utf8>"
                                    let msg = "SDP answer failed (HTTP \(httpResponse.statusCode)): \(preview)"
                                    self.connectionState = .error(msg)
                                    self.onEvent?(.connectionStateChanged(.error(msg)))
                                    self.resolveConnect(success: false)
                                    return
                                }

                                guard let answerSDP = String(data: data, encoding: .utf8),
                                      !answerSDP.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                                    self.connectionState = .error("No SDP in response body")
                                    self.onEvent?(.connectionStateChanged(.error("No SDP in response body")))
                                    self.resolveConnect(success: false)
                                    return
                                }

                                let remoteSdp = RTCSessionDescription(type: .answer, sdp: answerSDP)
                                webrtc.set(remoteDescription: remoteSdp) { setError in
                                    if let setError = setError {
                                        self.connectionState = .error("setRemoteDescription failed: \(setError.localizedDescription)")
                                        self.onEvent?(.connectionStateChanged(.error("setRemoteDescription failed: \(setError.localizedDescription)")))
                                        self.resolveConnect(success: false)
                                        return
                                    }

                                    // Do not mark ready here; wait for data channel open to declare readiness.
                                    // Try to send session update once data channel is ready (noop if not yet)
                                    self.sendSessionUpdateIfReady()
                                }

                                return
                            } catch {
                                lastError = error
                                if attempt < maxAttempts - 1 {
                                    let delay = baseDelays[min(attempt, baseDelays.count - 1)]
                                    let jitterNs = UInt64(Int.random(in: 0...150_000_000)) // up to 150ms jitter
                                    let sleepNs = delay + jitterNs
                                    #if DEBUG
                                    print("[Retry] Network error on attempt \(attempt + 1): \(error.localizedDescription). Sleeping \(Double(sleepNs)/1_000_000_000) s and retrying...")
                                    #endif
                                    try await Task.sleep(nanoseconds: sleepNs)
                                    attempt += 1
                                    continue
                                } else {
                                    self.connectionState = .error("Connection setup failed: \(error.localizedDescription)")
                                    self.onEvent?(.connectionStateChanged(.error("Connection setup failed: \(error.localizedDescription)")))
                                    self.resolveConnect(success: false)
                                    return
                                }
                            }
                        }

                        if self.connectionState != .ready {
                          let message = lastError?.localizedDescription ?? "Connection failed after retries"
                          self.connectionState = .error(message)
                          self.onEvent?(.connectionStateChanged(.error(message)))
                          self.resolveConnect(success: false)
                        }
                    }
                }
            }

            // Timeout task: 15 seconds
            Task {
                try await Task.sleep(nanoseconds: 15_000_000_000)
                if self.connectionState != .ready && !self.connectionState.isError {
                    self.connectionState = .error("Connection timeout")
                    self.onEvent?(.connectionStateChanged(.error("Connection timeout")))
                    self.resolveConnect(success: false)
                }
            }
        }
    }
    
    public func connect() async -> Bool {
        return await connect(model: modelValue, systemInstruction: systemInstructionValue)
    }

    private func sendSessionUpdateIfReady() {
        guard dataChannelReady else { return }

        let payload: [String: Any] = [
            "type": "session.update",
            "session": [
                "type": "realtime",
                "audio": [
                    "input": [
                        "turn_detection": [
                            "type": "server_vad",
                            "create_response": false,
                            "interrupt_response": true,
                            "silence_duration_ms": 500,
                            "prefix_padding_ms": 40
                        ]
                    ],
                    "output": [
                        "voice": "alloy",
                        "format": [
                            "type": "audio/pcm",
                            "rate": 24000
                        ]
                    ]
                ]
            ]
        ]

        sendDataChannelJSON(payload)
        print("[GPT] Sent session.update (minimal)")
    }

    private func sendDataChannelJSON(_ json: [String: Any]) {
        do {
            let data = try JSONSerialization.data(withJSONObject: json, options: [])
            webrtc?.sendData(data)
        } catch {
            #if DEBUG
            NSLog("[GPT] Failed to encode JSON for data channel: %@", error.localizedDescription)
            #endif
        }
    }
    
    private func requestResponseCreate() {
        if hasActiveResponse {
            pendingResponseRequest = true
            return
        }
        sendResponseCreate()
    }

    private func sendResponseCreate() {
        let event: [String: Any] = [
            "type": "response.create",
            "response": [
                "conversation": "auto"
            ]
        ]
        sendDataChannelJSON(event)
        hasActiveResponse = true // optimistic until response.created arrives
    }

    /// Disconnect from the OpenAI Realtime service.
    public func disconnect() {
        webrtc?.close()
        webrtc = nil

        connectContinuation?.resume(returning: false)
        connectContinuation = nil

        connectionState = .disconnected
        self.onEvent?(.connectionStateChanged(.disconnected))
        isModelSpeaking = false
        self.onStateChanged?(.disconnected, false)
        lastInterruptTime = 0
        modelSpeakingSince = 0
        
        userSpeechEndAt = 0
        firstAudioOutAt = 0
        
        onDisconnected?("Disconnected")
    }

    /// Send audio data to the OpenAI Realtime service.
    /// - Parameter data: PCM audio data.
    public func sendAudio(data: Data) {
        guard connectionState == .ready else { return }
        // Audio is handled by WebRTC audio track; no-op here
    }

    /// Send a video frame image to the OpenAI Realtime service (if vision enabled).
    /// - Parameter image: UIImage frame to send.
    public func sendVideoFrame(image: UIImage) {
        guard connectionState == .ready else { return }

        // Vision is sent via conversation items; no explicit vision flag.
        // Require that the events data channel is open so we can send JSON events.
        guard dataChannelReady else {
            #if DEBUG
            NSLog("[GPT] Data channel not ready; skipping video frame")
            #endif
            return
        }

        // Throttle based on GPTConfig.videoFrameInterval
        struct Static {
            static var lastSent: TimeInterval = 0
        }
        let now = Date().timeIntervalSince1970
        if now - Static.lastSent < GPTConfig.videoFrameInterval { return }
        Static.lastSent = now

        // Encode image as JPEG and create data URL for input_image content
        guard let jpegData = image.jpegData(compressionQuality: visionJPEGQuality) else { return }
        let imgBase64 = jpegData.base64EncodedString()
        let dataURL = "data:image/jpeg;base64,\(imgBase64)"

        // Build conversation.item.create with input_image content via image_url
        let itemCreate: [String: Any] = [
            "type": "conversation.item.create",
            "item": [
                "type": "message",
                "role": "user",
                "content": [
                    [
                        "type": "input_image",
                        "image_url": dataURL
                    ]
                ]
            ]
        ]

        do {
            // Send item create only; do not auto-trigger a response
            let itemData = try JSONSerialization.data(withJSONObject: itemCreate, options: [])
            webrtc?.sendData(itemData)

            #if DEBUG
            NSLog("[GPT] Sent vision frame (%.0f KB)", Double(jpegData.count) / 1024.0)
            #endif
        } catch {
            #if DEBUG
            NSLog("[GPT] Failed to send vision frame: %@", error.localizedDescription)
            #endif
        }
    }
    
    public func sendToolResponse(_ response: [String: Any]) {
        // OpenAI Realtime currently does not use tool responses via this client.
    }

    public func setVisionJPEGQuality(_ quality: CGFloat) {
        visionJPEGQuality = max(0.0, min(1.0, quality))
    }
    
    public func configureAudioOutput(voice: String, sampleRateHz: Int = 24000) {
        guard dataChannelReady else { return }
        let event: [String: Any] = [
            "type": "session.update",
            "session": [
                "type": "realtime",
                "audio": [
                    "output": [
                        "voice": voice,
                        "format": [
                            "type": "audio/pcm",
                            "rate": sampleRateHz
                        ]
                    ]
                ]
            ]
        ]
        sendDataChannelJSON(event)
        #if DEBUG
        NSLog("[GPT] Sent session.update (configureAudioOutput voice=%@ sr=%d)", voice, sampleRateHz)
        #endif
    }

    /// Interrupt the current response/output from the model (cancel ongoing speaking/streaming)
    public func interruptCurrentResponse() {
        guard dataChannelReady else { return }

        let event: [String: Any] = [
            "type": "response.cancel",
            "response": [
                "conversation": "auto"
            ]
        ]

        do {
            let data = try JSONSerialization.data(withJSONObject: event, options: [])
            webrtc?.sendData(data)
            #if DEBUG
            self.onMetricsEvent?(LiveAIMetricsEvent(
              kind: .interrupt,
              message: "response.cancel sent",
              tags: ["phase": "sent"],
              contextId: self.currentContextId
            ))
            #endif
        } catch {
            #if DEBUG
            NSLog("[GPT] Failed to encode response.cancel: %@", error.localizedDescription)
            #endif
        }
    }
    
    /// Public method to request an analysis/response without exposing private gating.
    public func requestAnalysis(reason: String? = nil) {
        // Optionally interrupt current response to prioritize user request
        // interrupt(reason: reason ?? "user_tap_analysis")
        requestResponseCreate()
    }
    
    public func updateTurnDetection(enabled: Bool) {
      serverVADEnabled = enabled
      // Send an incremental session.update reflecting the change
      guard dataChannelReady else { return }
      var inputDict: [String: Any] = [:]
      if enabled {
        inputDict["turn_detection"] = [
          "type": "server_vad",
          "silence_duration_ms": 500,
          "prefix_padding_ms": 40,
          "create_response": false,
          "interrupt_response": true
        ]
      } else {
        inputDict["turn_detection"] = NSNull()
      }
      let session: [String: Any] = [
        "type": "realtime",
        "audio": [
          "input": inputDict
        ]
      ]
      let event: [String: Any] = [
        "type": "session.update",
        "session": session
      ]
      do {
        let data = try JSONSerialization.data(withJSONObject: event, options: [])
        webrtc?.sendData(data)
        #if DEBUG
        NSLog("[GPT] Sent session.update (turn_detection=%@)", enabled ? "on" : "off")
        #endif
      } catch {
        #if DEBUG
        NSLog("[GPT] Failed to encode session.update (turn_detection): %@", error.localizedDescription)
        #endif
      }
    }

    // MARK: - Interrupt debounce helpers

    private func canInterruptNow() -> Bool {
        let now = Date().timeIntervalSince1970
        return (now - lastInterruptTime) >= interruptDebounce
    }

    private func markInterruptedNow() {
        lastInterruptTime = Date().timeIntervalSince1970
    }

    private func canRequestResponseNow() -> Bool {
        return Date().timeIntervalSince(lastResponseRequestAt) > responseRequestDebounce
    }

    private func markRequestedNow() {
        lastResponseRequestAt = Date()
    }

    /// Internal interrupt method with debounce, minimum speak time, and state checks.
    func interrupt(reason: String) {
        #if DEBUG
        self.onMetricsEvent?(LiveAIMetricsEvent(
          kind: .interrupt,
          message: reason,
          tags: ["phase": "requested"],
          contextId: self.currentContextId
        ))
        #endif

        guard isModelSpeaking else {
            #if DEBUG
            self.onMetricsEvent?(LiveAIMetricsEvent(
              kind: .interrupt,
              message: reason,
              tags: ["phase": "suppressed", "reason": "notSpeaking"],
              contextId: self.currentContextId
            ))
            #endif
            return
        }
        guard canInterruptNow() else {
            #if DEBUG
            self.onMetricsEvent?(LiveAIMetricsEvent(
              kind: .interrupt,
              message: reason,
              tags: ["phase": "suppressed", "reason": "debounce"],
              contextId: self.currentContextId
            ))
            #endif
            return
        }
        let now = Date().timeIntervalSince1970
        if modelSpeakingSince > 0 && (now - modelSpeakingSince) < minSpeakTimeBeforeBoostInterrupt {
            #if DEBUG
            self.onMetricsEvent?(LiveAIMetricsEvent(
              kind: .interrupt,
              message: reason,
              tags: ["phase": "suppressed", "reason": "minSpeakTime"],
              contextId: self.currentContextId
            ))
            #endif
            return
        }
        #if DEBUG
        self.onMetricsEvent?(LiveAIMetricsEvent(
          kind: .interrupt,
          message: reason,
          tags: ["phase": "sent"],
          contextId: self.currentContextId
        ))
        #endif
        interruptCurrentResponse()
        markInterruptedNow()
    }

    private func resolveConnect(success: Bool) {
        if let continuation = connectContinuation {
            continuation.resume(returning: success)
            connectContinuation = nil
        }
    }
  
    private func logIncomingEvent(_ json: [String: Any]) {
      guard let type = json["type"] as? String else { return }

      if type == "error" {
        print("🚨 [GPT] ERROR EVENT FULL PAYLOAD:")
        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted]),
           let s = String(data: data, encoding: .utf8) {
          print(s)
        } else {
          print(json)
        }
      } else {
        // Optional: log other events while debugging
        print("[GPT] <- oai-events \(type)")
      }
    }
}

private extension OpenAIConnectionState {
    var isError: Bool {
        if case .error = self { return true }
        return false
    }
}

extension OpenAIRealtimeService: WebRTCClientDelegate {
    func webRTCClientDidConnect(_ client: WebRTCClient) {
        if connectionState == .connecting { 
            connectionState = .settingUp
            self.onStateChanged?(.settingUp, self.isModelSpeaking)
            self.onEvent?(.connectionStateChanged(.settingUp))
        }
        #if DEBUG
        self.onMetricsEvent?(LiveAIMetricsEvent(
          kind: .connection,
          message: "peer connected",
          tags: ["phase": "connected"],
          contextId: nil
        ))
        #endif
    }

    func webRTCClientDidDisconnect(_ client: WebRTCClient, reason: String?) {
        connectionState = .disconnected
        self.onStateChanged?(.disconnected, false)
        self.onEvent?(.connectionStateChanged(.disconnected))
        
        userSpeechEndAt = 0
        firstAudioOutAt = 0
        
        #if DEBUG
        self.onMetricsEvent?(LiveAIMetricsEvent(
          kind: .connection,
          message: reason ?? "disconnected",
          tags: ["phase": "disconnected"],
          contextId: nil
        ))
        #endif

        onDisconnected?(reason ?? "Connection lost")
    }

    func webRTCClient(_ client: WebRTCClient, didOpenDataChannel label: String) {
        #if DEBUG
        NSLog("[GPT] Data channel opened: %@", label)
        self.onMetricsEvent?(LiveAIMetricsEvent(
          kind: .connection,
          message: "data channel opened",
          tags: ["phase": "opened", "label": label],
          contextId: nil
        ))
        #endif
        dataChannelReady = true

        // Diagnostic: force speaker after WebRTC is ready to rule out BT HFP routing issues
        let s = AVAudioSession.sharedInstance()
        try? s.overrideOutputAudioPort(.speaker)
        print("[Audio] forced speaker after WebRTC ready; route:", s.currentRoute)
        
        connectionState = .ready
        self.isModelSpeaking = false
        self.onStateChanged?(.ready, self.isModelSpeaking)
        self.onEvent?(.connectionStateChanged(.ready))
        self.resolveConnect(success: true)
        
        if self.serverVADEnabled {
            self.updateTurnDetection(enabled: true)
        }
        
        sendSessionUpdateIfReady()
        self.configureAudioOutput(voice: "alloy", sampleRateHz: 24000)
    }

    func webRTCClient(_ client: WebRTCClient, didReceiveData data: Data, onChannel label: String) {
        // Parse JSON and dispatch to callbacks based on documented event types
        guard
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let type = obj["type"] as? String
        else { return }

        self.logIncomingEvent(obj)

        // Try to extract a response/turn id for correlation
        if let resp = obj["response"] as? [String: Any], let rid = resp["id"] as? String {
            currentContextId = rid
        } else if let rid = obj["response_id"] as? String {
            currentContextId = rid
        }

        switch type {
        case "session.updated":
            // Acknowledgement that our session.update landed
            #if DEBUG
            self.onMetricsEvent?(LiveAIMetricsEvent(
              kind: .sessionUpdate,
              message: "session.updated ack",
              tags: ["phase": "ack"],
              contextId: nil
            ))
            #endif
            
        case "response.created", "response.started":
            NSLog("[GPT] %@", type)
            hasActiveResponse = true
            // Mark speaking as starting; truthy start events help reduce heuristic lag
            if !isModelSpeaking {
                isModelSpeaking = true
                if modelSpeakingSince == 0 { modelSpeakingSince = Date().timeIntervalSince1970 }
                self.onStateChanged?(self.liveConnectionState, true)
                self.onEvent?(.speakingChanged(true))
            }
            // Reset interrupt debounce to allow mid-turn policy changes
            lastInterruptTime = 0
            
        case "response.done":
            hasActiveResponse = false
            if pendingResponseRequest {
                pendingResponseRequest = false
                sendResponseCreate()
            }
            onTurnComplete?()
            isModelSpeaking = false
            modelSpeakingSince = 0
            lastInterruptTime = 0
            self.onStateChanged?(self.liveConnectionState, false)
            self.onEvent?(.speakingChanged(false))
            
            userSpeechEndAt = 0
            firstAudioOutAt = 0

            currentContextId = nil

        case "response.output_text.delta":
            if !isModelSpeaking {
                isModelSpeaking = true
                if modelSpeakingSince == 0 { modelSpeakingSince = Date().timeIntervalSince1970 }
                self.onStateChanged?(self.liveConnectionState, true)
                self.onEvent?(.speakingChanged(true))
            }
            if let delta = obj["delta"] as? String {
                onOutputTranscription?(delta)
                self.onEvent?(.outputTranscript(delta))
            }

        case "response.output_audio_transcript.delta":
            if !isModelSpeaking {
                isModelSpeaking = true
                if modelSpeakingSince == 0 { modelSpeakingSince = Date().timeIntervalSince1970 }
                self.onStateChanged?(self.liveConnectionState, true)
                self.onEvent?(.speakingChanged(true))
            }
            if let delta = obj["delta"] as? String {
                onOutputTranscription?(delta)
                self.onEvent?(.outputTranscript(delta))
            }

        case "response.input_audio_transcript.delta":
            if let delta = obj["delta"] as? String {
                onInputTranscription?(delta)
                self.onEvent?(.inputTranscript(delta))
            }
            
        case "response.input_audio_transcript.completed":
            userSpeechEndAt = Date().timeIntervalSince1970

        case "response.input_text.delta":
            if let delta = obj["delta"] as? String {
                onInputTranscription?(delta)
                self.onEvent?(.inputTranscript(delta))
            }
            
        case "response.cancelled":
            // Treat as end of speaking for debounce purposes
            isModelSpeaking = false
            modelSpeakingSince = 0
            lastInterruptTime = 0
            self.onStateChanged?(self.liveConnectionState, false)
            self.onEvent?(.speakingChanged(false))
            
            userSpeechEndAt = 0
            firstAudioOutAt = 0

            #if DEBUG
            self.onMetricsEvent?(LiveAIMetricsEvent(
              kind: .cancel,
              message: "response.cancelled",
              tags: ["phase": "ack"],
              contextId: self.currentContextId
            ))
            #endif

            currentContextId = nil

        case "response.output_audio.started":
            NSLog("[GPT][Audio] output_audio.started")
            if !isModelSpeaking { 
                isModelSpeaking = true
                self.onStateChanged?(self.liveConnectionState, true)
                self.onEvent?(.speakingChanged(true))
            }
            if modelSpeakingSince == 0 { modelSpeakingSince = Date().timeIntervalSince1970 }
            
            if firstAudioOutAt == 0 {
                firstAudioOutAt = Date().timeIntervalSince1970
                if userSpeechEndAt > 0 {
                    let ms = (firstAudioOutAt - userSpeechEndAt) * 1000
                    NSLog("[Latency][GPT] %.0fms (user speech end -> first audio)", ms)
                    Task { @MainActor in
                      self.onLatencyMeasured?(ms)
                    }
                }
            }
            #if DEBUG
            self.onMetricsEvent?(LiveAIMetricsEvent(
              kind: .connection,
              message: "speaking start",
              tags: ["phase": "speakingStart"],
              contextId: self.currentContextId
            ))
            if userSpeechEndAt > 0 && firstAudioOutAt > 0 {
              let ms = (firstAudioOutAt - userSpeechEndAt) * 1000
              self.onMetricsEvent?(LiveAIMetricsEvent(
                kind: .latency,
                message: "user->firstAudio",
                tags: ["measure": "userToFirstAudio"],
                numeric: ["latencyMs": ms],
                contextId: self.currentContextId
              ))
            }
            #endif

        case "response.output_audio.completed":
            NSLog("[GPT][Audio] output_audio.completed")
            isModelSpeaking = false
            modelSpeakingSince = 0
            lastInterruptTime = 0
            self.onStateChanged?(self.liveConnectionState, false)
            self.onEvent?(.speakingChanged(false))
            
            userSpeechEndAt = 0
            firstAudioOutAt = 0

            currentContextId = nil

        case "error":
            let msg = (obj["error"] as? [String: Any])?["message"] as? String
            #if DEBUG
            self.onMetricsEvent?(LiveAIMetricsEvent(
              kind: .error,
              message: msg ?? "Realtime error",
              tags: nil,
              contextId: nil
            ))
            #endif
            onDisconnected?(msg ?? "Realtime error")

        case "input_audio_buffer.committed":
            // Server will NOT auto-create responses (create_response=false). Trigger one if none active.
            if !hasActiveResponse {
                requestResponseCreate()
            }
            break

        default:
            break
        }
    }

    func webRTCClient(_ client: WebRTCClient, didAddRemoteAudioTrack track: RTCAudioTrack) {
        print("[OpenAIRealtime] ✅ Remote audio track added: \(track.trackId) enabled=\(track.isEnabled)")
        // Ensure the remote track is enabled (auto-rendered by WebRTC)
        track.isEnabled = true
    }

    func webRTCClient(_ client: WebRTCClient, didChangeConnectionState state: RTCPeerConnectionState) {
        // Optionally map to connectionState if desired
        if state == .failed || state == .disconnected || state == .closed {
            connectionState = .disconnected
            self.onStateChanged?(.disconnected, false)
            self.onEvent?(.connectionStateChanged(.disconnected))
            
            userSpeechEndAt = 0
            firstAudioOutAt = 0
            
            #if DEBUG
            self.onMetricsEvent?(LiveAIMetricsEvent(
              kind: .connection,
              message: "peer state: \(state)",
              tags: ["phase": "disconnected"],
              contextId: nil
            ))
            #endif
            
            onDisconnected?("Peer connection state: \(state)")
        }
    }

    func webRTCClient(_ client: WebRTCClient, didFailWithError error: Error) {
        connectionState = .error(error.localizedDescription)
        self.isModelSpeaking = false
        self.onStateChanged?(.error(error.localizedDescription), false)
        self.onEvent?(.connectionStateChanged(.error(error.localizedDescription)))
        
        userSpeechEndAt = 0
        firstAudioOutAt = 0
        
        #if DEBUG
        self.onMetricsEvent?(LiveAIMetricsEvent(
          kind: .error,
          message: error.localizedDescription,
          tags: nil,
          contextId: nil
        ))
        #endif
        
        onDisconnected?(error.localizedDescription)
    }
}

