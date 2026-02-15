/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 * All rights reserved.
 *
 * This source code is licensed under the license found in the
 * LICENSE file in the root directory of this source tree.
 */

//
// StreamView.swift
//
// Main UI for video streaming from Meta wearable devices using the DAT SDK.
// This view demonstrates the complete streaming API: video streaming with real-time display, photo capture,
// and error handling. Extended with Gemini Live AI assistant integration.
//

import MWDATCore
import SwiftUI

struct StreamView: View {
  @ObservedObject var viewModel: StreamSessionViewModel
  @ObservedObject var wearablesVM: WearablesViewModel
  @ObservedObject var liveVM: LiveSessionViewModel

  @State private var lastLatencyMs: Double = 0

  var body: some View {
    ZStack {
      // Black background for letterboxing/pillarboxing
      Color.black
        .edgesIgnoringSafeArea(.all)

      // Video backdrop
      if let videoFrame = viewModel.currentVideoFrame, viewModel.hasReceivedFirstFrame {
        GeometryReader { geometry in
          Image(uiImage: videoFrame)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .edgesIgnoringSafeArea(.all)
      } else {
        ProgressView()
          .scaleEffect(1.5)
          .foregroundColor(.white)
      }

      // Gemini status overlay (top) + speaking indicator + FocusAI HUD
      if liveVM.isGeminiActive {
        VStack(alignment: .leading, spacing: 12) {
          // Top bar
          LiveStatusBar(liveVM: liveVM)

          // FocusAI HUD under the status bar
          HStack {
            FocusAIHUD(vm: liveVM, onSnapshotRequested: {
              if let frame = viewModel.currentVideoFrame {
                liveVM.sendVideoFrameIfThrottled(image: frame)
              }
            })
              .frame(maxWidth: 360)
            Spacer()
          }

          Spacer()

          // Transcripts + tool status near bottom
          VStack(spacing: 8) {
            if !liveVM.userTranscript.isEmpty || !liveVM.aiTranscript.isEmpty {
              TranscriptView(
                userText: liveVM.userTranscript,
                aiText: liveVM.aiTranscript
              )
            }

            ToolCallStatusView(status: liveVM.toolCallStatus)

            if liveVM.isModelSpeaking {
              HStack(spacing: 8) {
                Image(systemName: "speaker.wave.2.fill")
                  .foregroundColor(.white)
                  .font(.system(size: 14))
                SpeakingIndicator()
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 8)
              .background(Color.black.opacity(0.5))
              .cornerRadius(20)
            }

            if lastLatencyMs > 0 {
              HStack {
                Spacer()
                Text(String(format: "Latency: %.0f ms", lastLatencyMs))
                  .font(.system(size: 12, weight: .medium))
                  .foregroundColor(.white)
                  .padding(.horizontal, 10)
                  .padding(.vertical, 6)
                  .background(Color.black.opacity(0.5))
                  .cornerRadius(12)
              }
            }
          }
          .padding(.bottom, 80)
        }
        .padding(.all, 24)
      }

      // Bottom controls layer
      VStack {
        // Provider/model toggle (disabled while session active or connecting)
        ProviderToggleView(vm: liveVM)
          .disabled(liveVM.isGeminiActive || liveVM.liveConnectionState == .connecting)

        // Vision Mode toggle (Document / Scan)
        Picker("Vision Mode", selection: Binding(get: { liveVM.visionMode }, set: { liveVM.visionMode = $0 })) {
          ForEach(VisionMode.allCases) { mode in
            Text(mode.displayName).tag(mode)
          }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 360)
        .onChange(of: liveVM.visionMode) { _, newMode in
          liveVM.setVisionMode(newMode)
        }

        Spacer()
        ControlsView(viewModel: viewModel, liveVM: liveVM)

        Text(unifiedStateText)
          .font(.footnote)
          .foregroundStyle(unifiedStateColor)
      }
      .padding(.all, 24)
    }
    .onDisappear {
      Task {
        if viewModel.streamingStatus != .stopped {
          await viewModel.stopSession()
        }
        if liveVM.isGeminiActive {
          liveVM.stopSession()
        }
      }
    }
    // Show captured photos from DAT SDK in a preview sheet
    .sheet(isPresented: $viewModel.showPhotoPreview) {
      if let photo = viewModel.capturedPhoto {
        PhotoPreviewView(
          photo: photo,
          onDismiss: {
            viewModel.dismissPhotoPreview()
          }
        )
      }
    }
    // Gemini error alert
    .alert("AI Assistant", isPresented: Binding(
      get: { liveVM.errorMessage != nil },
      set: { if !$0 { liveVM.errorMessage = nil } }
    )) {
      Button("OK") { liveVM.errorMessage = nil }
    } message: {
      Text(liveVM.errorMessage ?? "")
    }
  }

  private var unifiedStateText: String {
    switch liveVM.liveConnectionState {
    case .disconnected: return "State: Disconnected"
    case .connecting: return "State: Connecting…"
    case .settingUp: return "State: Setting up…"
    case .ready: return "State: Ready"
    case .error(let msg): return "State: Error (\(msg))"
    }
  }

  private var unifiedStateColor: Color {
    switch liveVM.liveConnectionState {
    case .ready:
      return .green
    case .connecting, .settingUp:
      return .orange
    case .error:
      return .red
    case .disconnected:
      return .secondary
    }
  }
}

// Extracted controls for clarity
struct ControlsView: View {
  @ObservedObject var viewModel: StreamSessionViewModel
  @ObservedObject var liveVM: LiveSessionViewModel

  var body: some View {
    // Controls row
    HStack(spacing: 8) {
      CustomButton(
        title: "Stop streaming",
        style: .destructive,
        isDisabled: false
      ) {
        Task {
          await viewModel.stopSession()
        }
      }

      // Photo button (glasses mode only — DAT SDK capture)
      if viewModel.streamingMode == .glasses {
        CircleButton(icon: "camera.fill", text: nil) {
          viewModel.capturePhoto()
        }
      }

      // Gemini AI button
      CircleButton(
        icon: liveVM.isGeminiActive ? "waveform.circle.fill" : "waveform.circle",
        text: "AI"
      ) {
        Task {
          if liveVM.isGeminiActive {
            liveVM.stopSession()
          } else {
            await liveVM.startSession()
          }
        }
      }
      .disabled(liveVM.isStartingSession || liveVM.liveConnectionState == .connecting || liveVM.liveConnectionState == .settingUp)

      // Focus/Boost button for quick user-triggered boost
      CircleButton(icon: "bolt.fill", text: "Boost") {
        liveVM.triggerUserVisionBoost()
      }
      .disabled(!liveVM.isGeminiActive)

      // Analyze button: boost + gated response
      CircleButton(icon: "text.magnifyingglass", text: "Analyze") {
        liveVM.onAnalyzeTap()
      }
      .disabled(!liveVM.isGeminiActive)
      
      // Temporary: Speak test to verify audio pipeline
      CircleButton(icon: "speaker.wave.2", text: "Test") {
        liveVM.speakTest()
      }
      .disabled(!liveVM.isGeminiActive || liveVM.liveConnectionState != .ready || liveVM.provider != .gpt)
    }
  }
}

