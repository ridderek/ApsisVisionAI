// This file is part of the Horus project, created by Marek Šťovíček.

import UIKit
import Combine

public class VisionManager: ObservableObject {
  
  private enum PrefsKey {
    static let visionMode = "live.pref.visionMode"
    static let interactiveGuidance = "live.pref.interactiveGuidance"
    static let batterySaver = "live.pref.batterySaver"
    static let haptics = "live.pref.haptics"
    static let visualPulse = "live.pref.visualPulse"
  }
  
  private var snapshotPauseUntil: Date = .distantPast
  private let snapshotPauseDuration: TimeInterval = 0.7

  // Other throttling properties here
  // ...
  
  @Published var visionMode: VisionMode = .scan {
    didSet {
      UserDefaults.standard.set(visionMode.rawValue, forKey: PrefsKey.visionMode)
      applyVisionTuningToService()
    }
  }
  
  @Published var interactiveGuidanceEnabled: Bool = true {
    didSet {
      UserDefaults.standard.set(interactiveGuidanceEnabled, forKey: PrefsKey.interactiveGuidance)
    }
  }
  
  @Published var batterySaverEnabled: Bool = false {
    didSet {
      UserDefaults.standard.set(batterySaverEnabled, forKey: PrefsKey.batterySaver)
      applyVisionTuningToService()
    }
  }
  
  @Published var hapticsEnabled: Bool = true {
    didSet {
      UserDefaults.standard.set(hapticsEnabled, forKey: PrefsKey.haptics)
    }
  }
  
  @Published var visualPulseEnabled: Bool = true {
    didSet {
      UserDefaults.standard.set(visualPulseEnabled, forKey: PrefsKey.visualPulse)
    }
  }

  // Assume these exist in this file or are imported
  var currentService: VisionService?
  
  public init() {
    loadPreferences()
  }

  private func loadPreferences() {
    let ud = UserDefaults.standard
    if let raw = ud.string(forKey: PrefsKey.visionMode), let mode = VisionMode(rawValue: raw) {
      visionMode = mode
    }
    if ud.object(forKey: PrefsKey.interactiveGuidance) != nil {
      interactiveGuidanceEnabled = ud.bool(forKey: PrefsKey.interactiveGuidance)
    }
    if ud.object(forKey: PrefsKey.batterySaver) != nil {
      batterySaverEnabled = ud.bool(forKey: PrefsKey.batterySaver)
    }
    if ud.object(forKey: PrefsKey.haptics) != nil {
      hapticsEnabled = ud.bool(forKey: PrefsKey.haptics)
    }
    if ud.object(forKey: PrefsKey.visualPulse) != nil {
      visualPulseEnabled = ud.bool(forKey: PrefsKey.visualPulse)
    }
  }
  
  func sendVideoFrameIfThrottled(image: UIImage) {
    let now = Date()
    // Pause normal streaming briefly after a document snapshot to prioritize bandwidth
    if now < snapshotPauseUntil { return }
    
    // Existing method logic uses 'now' for interval calculations
    // ...
  }

  public func performDocumentSnapshot(using image: UIImage) {
    // Only in Document mode
    guard visionMode == .document else { return }

    // Temporarily raise JPEG quality and send a single frame
    if let gpt = currentService as? OpenAIRealtimeService {
      let originalQuality = currentVisionTuning().jpegQuality
      gpt.setVisionJPEGQuality(0.85)
      gpt.sendVideoFrame(image: image)
      // Restore original quality
      gpt.setVisionJPEGQuality(originalQuality)
    } else {
      // If not GPT, fall back to the current service (if it ever supports JPEG quality in future)
      currentService?.sendVideoFrame(image: image)
    }

    // Briefly pause normal frame streaming to prioritize this snapshot
    snapshotPauseUntil = Date().addingTimeInterval(snapshotPauseDuration)

    // Still trigger a user-intent boost for responsiveness
    triggerVisionBoost(userTriggered: true)
  }

  func currentVisionTuning() -> VisionTuning {
    // Implementation returns tuning parameters including jpegQuality
    return VisionTuning(jpegQuality: 0.7)
  }

  func triggerVisionBoost(userTriggered: Bool) {
    // Implementation triggers some boost in processing
  }
  
  private func applyVisionTuningToService() {
    // Possibly apply tuning parameters to currentService when visionMode or batterySaver changes
  }
}

public enum VisionMode: String {
  case normal
  case document
  case scan
}

public protocol VisionService {
  func sendVideoFrame(image: UIImage)
}

public class OpenAIRealtimeService: VisionService {
  func setVisionJPEGQuality(_ quality: Double) {
    // Sets the JPEG quality used for sending frames
  }
  func sendVideoFrame(image: UIImage) {
    // Sends a video frame to the service
  }
}

public struct VisionTuning {
  let jpegQuality: Double
}
