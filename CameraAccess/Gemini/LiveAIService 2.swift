#if false
protocol LiveAIService: AnyObject {
    var liveConnectionState: LiveConnectionState { get }
    var isModelSpeaking: Bool { get }

    var onAudioReceived: ((Data) -> Void)? { get set }
    var onTurnComplete: (() -> Void)? { get set }
    var onInterrupted: (() -> Void)? { get set }
    var onDisconnected: ((String?) -> Void)? { get set }
    var onInputTranscription: ((String) -> Void)? { get set }
    var onOutputTranscription: ((String) -> Void)? { get set }
    var onLatencyMeasured: ((Double) -> Void)? { get set }
#if DEBUG
    var onMetricsEvent: ((LiveAIMetricsEvent) -> Void)? { get set }
#endif
    var onStateChanged: ((LiveConnectionState, Bool) -> Void)? { get set }
    var onEvent: ((LiveEvent) -> Void)? { get set }

    func connect(model: String, systemInstruction: String) async -> Bool
    func connect() async -> Bool
    func disconnect()
    func sendAudio(data: Data)
    func sendVideoFrame(image: UIImage)

    // New: semantic request for assistant analysis/response
    func requestAnalysis()
}
#endif
