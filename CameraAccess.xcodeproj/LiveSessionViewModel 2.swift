// This file is part of the Horus project, created by Marek Šťovíček.

import UIKit
import Combine

public class VisionManager {
  
  @Published var batterySaverEnabled: Bool = false

  private var snapshotPauseUntil: Date = .distantPast
  private let snapshotPauseDuration: TimeInterval = 0.7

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

  // Assume these exist in this file or are imported
  var visionMode: VisionMode = .normal
  var currentService: VisionService?
  
  func currentVisionTuning() -> VisionTuning {
    // Implementation returns tuning parameters including jpegQuality
    return VisionTuning(jpegQuality: 0.7)
  }

  private func adjustedVisionTuning() -> VisionTuning {
    let base = currentVisionTuning()
    guard batterySaverEnabled else { return base }
    // Scale intervals up and reduce JPEG quality slightly when battery saver is on
    let scale: Double = 1.3
    let qualityDelta: CGFloat = -0.08
    return VisionTuning(
      interval: base.interval * scale,
      intervalWhileSpeaking: base.intervalWhileSpeaking * scale,
      intervalBoost: base.intervalBoost * 1.15, // keep boost responsive, but slightly tempered
      jpegQuality: max(0.0, min(1.0, base.jpegQuality + qualityDelta))
    )
  }

  private func currentVideoInterval() -> TimeInterval {
    let tuning = adjustedVisionTuning()
    // Use tuning.interval or other tuning parameters here
    // Implementation details...
    return tuning.interval
  }

  private func applyVisionTuningToService() {
    let tuning = adjustedVisionTuning()
    if let gpt = currentService as? OpenAIRealtimeService {
      gpt.setVisionJPEGQuality(tuning.jpegQuality)
    }
  }

  func triggerVisionBoost(userTriggered: Bool) {
    // Implementation triggers some boost in processing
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
}

public struct VisionTuning {
  let interval: TimeInterval = 0.2
  let intervalWhileSpeaking: TimeInterval = 0.3
  let intervalBoost: TimeInterval = 0.15
  let jpegQuality: Double
}
