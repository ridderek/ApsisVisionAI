import Foundation
import WebRTC
import AVFoundation

protocol WebRTCClientDelegate: AnyObject {
    func webRTCClientDidConnect(_ client: WebRTCClient)
    func webRTCClientDidDisconnect(_ client: WebRTCClient, reason: String?)
    func webRTCClient(_ client: WebRTCClient, didReceiveData data: Data, onChannel label: String)
    func webRTCClient(_ client: WebRTCClient, didOpenDataChannel label: String)

    func webRTCClient(_ client: WebRTCClient, didAddRemoteAudioTrack track: RTCAudioTrack)
    func webRTCClient(_ client: WebRTCClient, didChangeConnectionState state: RTCPeerConnectionState)
    func webRTCClient(_ client: WebRTCClient, didFailWithError error: Error)
}

final class WebRTCClient: NSObject {
    private let factory: RTCPeerConnectionFactory
    private var peerConnection: RTCPeerConnection?
    private var audioSource: RTCAudioSource?
    private var localAudioTrack: RTCAudioTrack?
    private var dataChannel: RTCDataChannel?
    
    weak var delegate: WebRTCClientDelegate?
    
    init(iceServers: [RTCIceServer] = []) {
        // Modern builds initialize SSL automatically
        // RTCInitializeSSL()
        
        self.factory = RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory()
        )
        
        super.init()
        
        // Configure audio session for WebRTC
        let audioSession = RTCAudioSession.sharedInstance()
        audioSession.lockForConfiguration()
        do {
            try audioSession.setCategory(.playAndRecord, with: [.defaultToSpeaker, .allowBluetooth])
            try audioSession.setMode(.voiceChat)
            try audioSession.setActive(true)

            let route = AVAudioSession.sharedInstance().currentRoute
            print("[WebRTC][Audio] route:", route)
            print("[WebRTC][Audio] outputVolume:", AVAudioSession.sharedInstance().outputVolume)
            for out in route.outputs {
                print("[WebRTC][Audio] output:", out.portType.rawValue, out.portName)
            }
        } catch {
            // Ignore errors here
        }
        audioSession.unlockForConfiguration()
        
        createPeerConnection(iceServers: iceServers)
    }
    
    func createPeerConnection(iceServers: [RTCIceServer] = []) {
        let config = RTCConfiguration()
        config.iceServers = iceServers
        config.sdpSemantics = .unifiedPlan
        
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        
        peerConnection = factory.peerConnection(with: config, constraints: constraints, delegate: self)
        
        // Ensure explicit audio negotiation with a transceiver (send & receive)
        var audioTransceiverInit = RTCRtpTransceiverInit()
        audioTransceiverInit.direction = RTCRtpTransceiverDirection.sendRecv
        _ = peerConnection?.addTransceiver(of: .audio, init: audioTransceiverInit)
        
        // Audio
        audioSource = factory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
        if let audioSource = audioSource {
            localAudioTrack = factory.audioTrack(with: audioSource, trackId: "audio0")
            if let localAudioTrack = localAudioTrack {
                peerConnection?.add(localAudioTrack, streamIds: ["stream"])
            }
        }
        
        // Removed implicit data channel creation here as per instructions
    }
    
    func openEventsDataChannel(label: String = "oai-events") {
        guard let pc = peerConnection else { return }
        let config = RTCDataChannelConfiguration()
        config.isOrdered = true
        let dc = pc.dataChannel(forLabel: label, configuration: config)
        dc?.delegate = self
        self.dataChannel = dc
    }
    
    func offer(completion: @escaping (RTCSessionDescription?, Error?) -> Void) {
        let constraints = RTCMediaConstraints(mandatoryConstraints: [
            "OfferToReceiveAudio": "true",
            "OfferToReceiveVideo": "false"
        ], optionalConstraints: nil)
        
        peerConnection?.offer(for: constraints) { [weak self] offer, error in
            guard let offer = offer else {
                completion(nil, error)
                return
            }
            self?.peerConnection?.setLocalDescription(offer) { error in
                completion(error == nil ? offer : nil, error)
            }
        }
    }
    
    func set(remoteDescription sdp: RTCSessionDescription, completion: @escaping (Error?) -> Void) {
        peerConnection?.setRemoteDescription(sdp, completionHandler: completion)
    }
    
    func sendData(_ data: Data) {
        guard let dc = dataChannel, dc.readyState == .open else { return }
        let buffer = RTCDataBuffer(data: data, isBinary: false)
        dc.sendData(buffer)
    }
    
    func close() {
        dataChannel?.close()
        dataChannel?.delegate = nil
        dataChannel = nil
        
        peerConnection?.close()
        peerConnection?.delegate = nil
        peerConnection = nil
    }
}

extension WebRTCClient: RTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {
        // No action needed here
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        // No video track is created; remote audio renders automatically
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {
        // No action needed
    }
    
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {
        // No implementation needed
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        // Connection state changes surfaced via RTCPeerConnectionState delegate method.
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
        // No action needed
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        // ICE candidate generation; app may implement signaling to send candidates
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {
        // No action needed
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        self.dataChannel = dataChannel
        dataChannel.delegate = self
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange state: RTCPeerConnectionState) {
        delegate?.webRTCClient(self, didChangeConnectionState: state)
        switch state {
        case .connected:
            delegate?.webRTCClientDidConnect(self)
        case .disconnected, .failed, .closed:
            delegate?.webRTCClientDidDisconnect(self, reason: "Peer connection state: \(state)")
        default:
            break
        }
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams: [RTCMediaStream]) {
        if let track = rtpReceiver.track as? RTCAudioTrack {
            print("[WebRTC] ✅ remote audio track via receiver: \(track.trackId)")
            print("[WebRTC] audioTrack enabled: \(track.isEnabled)")
            delegate?.webRTCClient(self, didAddRemoteAudioTrack: track)
        } else if let track = rtpReceiver.track {
            print("[WebRTC] didAdd receiver track kind=\(track.kind) id=\(track.trackId)")
        }
    }
}

extension WebRTCClient: RTCDataChannelDelegate {
    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        if dataChannel.readyState == .open {
            delegate?.webRTCClient(self, didOpenDataChannel: dataChannel.label)
        }
    }
    
    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        delegate?.webRTCClient(self, didReceiveData: buffer.data, onChannel: dataChannel.label)
    }
}

