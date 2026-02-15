// This file is part of the Horus project, created by Marek Šťovíček.

import UIKit

public class VisionManager {
  
  private var snapshotPauseUntil: Date = .distantPast
  private let snapshotPauseDuration: TimeInterval = 0.7
  
  // Prefs keys
  private enum PrefsKey {
    static let serverVAD = "live.pref.serverVAD"
    static let snapshotCrop = "live.pref.snapshotCrop"
  }
  
  @Published var serverVADEnabled: Bool = false {
    didSet {
      UserDefaults.standard.set(serverVADEnabled, forKey: PrefsKey.serverVAD)
      // Apply to GPT service if active
      if let gpt = currentService as? OpenAIRealtimeService {
        gpt.updateTurnDetection(enabled: serverVADEnabled)
      }
    }
  }
  
  @Published var snapshotCropScale: CGFloat = 0.8 {
    didSet { UserDefaults.standard.set(Double(snapshotCropScale), forKey: PrefsKey.snapshotCrop) }
  }
  
  func loadPreferences() {
    let ud = UserDefaults.standard
    if ud.object(forKey: PrefsKey.serverVAD) != nil {
      serverVADEnabled = ud.bool(forKey: PrefsKey.serverVAD)
    }
    if ud.object(forKey: PrefsKey.snapshotCrop) != nil {
      snapshotCropScale = CGFloat(ud.double(forKey: PrefsKey.snapshotCrop))
    }
  }
  
  private func applyServerVADToService() {
    if let gpt = currentService as? OpenAIRealtimeService {
      gpt.updateTurnDetection(enabled: serverVADEnabled)
    }
  }

  // Other throttling properties here
  // ...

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

    // Crop image according to snapshotCropScale
    let focused = cropCenter(image, scale: snapshotCropScale) ?? image
    
    // Temporarily raise JPEG quality and send a single frame
    if let gpt = currentService as? OpenAIRealtimeService {
      let originalQuality = currentVisionTuning().jpegQuality
      gpt.setVisionJPEGQuality(0.85)
      gpt.sendVideoFrame(image: focused)
      // Restore original quality
      gpt.setVisionJPEGQuality(originalQuality)
    } else {
      // If not GPT, fall back to the current service (if it ever supports JPEG quality in future)
      currentService?.sendVideoFrame(image: focused)
    }

    // Briefly pause normal frame streaming to prioritize this snapshot
    snapshotPauseUntil = Date().addingTimeInterval(snapshotPauseDuration)

    // Still trigger a user-intent boost for responsiveness
    triggerVisionBoost(userTriggered: true)
  }

  // Assume these exist in this file or are imported
  var visionMode: VisionMode = .normal
  var currentService: VisionService?
  
  func currentVisionTuning() -> VisionTuning {
    // Implementation returns tuning parameters including jpegQuality
    return VisionTuning(jpegQuality: 0.7)
  }

  func triggerVisionBoost(userTriggered: Bool) {
    // Implementation triggers some boost in processing
  }
  
  // Example startSession to show where applyServerVADToService called
  func startSession() {
    // ...
    if let gpt = currentService as? OpenAIRealtimeService {
      gpt.connect { success in
        if success {
          self.applyVisionTuningToService()
          self.applyServerVADToService()
          // other startup logic
        }
      }
    }
    // ...
  }
  
  func applyVisionTuningToService() {
    // Applies vision tuning parameters to currentService
  }
  
  // Helper cropCenter function assumed present
  func cropCenter(_ image: UIImage, scale: CGFloat) -> UIImage? {
    // Implementation crops the image to center with given scale
    return nil
  }
}

public enum VisionMode {
  case normal
  case document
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
  func updateTurnDetection(enabled: Bool) {
    // Updates voice activity detection (VAD) on the server side
  }
}

public struct VisionTuning {
  let jpegQuality: Double
}
