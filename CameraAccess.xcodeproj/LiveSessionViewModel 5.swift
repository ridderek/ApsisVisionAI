// This file is part of the Horus project, created by Marek Šťovíček.

import UIKit

public class VisionManager {
  
  private var snapshotPauseUntil: Date = .distantPast
  private let snapshotPauseDuration: TimeInterval = 0.7

  // Other throttling properties here
  // ...
  
  private func cropCenter(_ image: UIImage, scale: CGFloat) -> UIImage? {
    let scale = max(0.1, min(1.0, scale))
    let size = image.size
    let cropW = size.width * scale
    let cropH = size.height * scale
    let originX = (size.width - cropW) / 2.0
    let originY = (size.height - cropH) / 2.0
    let cropRect = CGRect(x: originX, y: originY, width: cropW, height: cropH)
    guard let cg = image.cgImage, let cropped = cg.cropping(to: cropRect.integral) else { return nil }
    return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
  }

  func sendVideoFrameIfThrottled(image: UIImage) {
    let now = Date()
    // Pause normal streaming briefly after a document snapshot to prioritize bandwidth
    if now < snapshotPauseUntil { return }
    
    // Existing method logic uses 'now' for interval calculations
    // ...
  }

  public func performDocumentSnapshot(using image: UIImage) {
    guard visionMode == .document else { return }

    // Center-crop to focus text (e.g., 80% of the frame)
    let focused = cropCenter(image, scale: 0.8) ?? image

    if let gpt = currentService as? OpenAIRealtimeService {
      let originalQuality = adjustedVisionTuning().jpegQuality
      gpt.setVisionJPEGQuality(0.90)
      gpt.sendVideoFrame(image: focused)
      gpt.setVisionJPEGQuality(originalQuality)
    } else {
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
  
  func adjustedVisionTuning() -> VisionTuning {
    // Return possibly adjusted tuning parameters for document snapshots
    // For now, just reuse currentVisionTuning
    return currentVisionTuning()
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
  let jpegQuality: Double
}
