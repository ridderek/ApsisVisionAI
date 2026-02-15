import SwiftUI

private let kHUDOffsetKey = "live.pref.hudOffset"

struct FocusAIHUD: View {
    @ObservedObject var vm: LiveSessionViewModel
    var onSnapshotRequested: (() -> Void)? = nil
    @State private var dragOffset: CGSize = {
      if let data = UserDefaults.standard.data(forKey: kHUDOffsetKey),
         let value = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? [CGFloat],
         value.count == 2 {
        return CGSize(width: value[0], height: value[1])
      }
      return .zero
    }()
    @State private var snapshotPulse: Bool = false

    #if DEBUG
    @State private var showDevMetrics: Bool = false
    #endif

    private func triggerFeedback() {
        if vm.hapticsEnabled {
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.prepare()
            generator.impactOccurred()
        }
        if vm.visualPulseEnabled {
            withAnimation(.easeOut(duration: 0.25)) { snapshotPulse = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                withAnimation(.easeIn(duration: 0.25)) { snapshotPulse = false }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Vision mode
            HStack {
                Text("Vision").font(.headline)
                Spacer()
                #if DEBUG
                Button("🛠") {
                    showDevMetrics = true
                }
                .buttonStyle(.bordered)
                .font(.subheadline)
                .help("Developer Metrics")
                #endif
            }

            Picker("Mode", selection: $vm.visionMode) {
                ForEach(VisionMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: vm.visionMode) { newMode in
                vm.setVisionMode(newMode)
            }

            // Interactive guidance toggle
            Toggle("Interactive Guidance", isOn: $vm.interactiveGuidanceEnabled)
                .font(.subheadline)

            // Battery Saver toggle
            Toggle("Battery Saver", isOn: $vm.batterySaverEnabled)
                .font(.subheadline)
            
            // Server VAD toggle (dev-friendly)
            Toggle("Server VAD", isOn: $vm.serverVADEnabled)
                .font(.subheadline)
            
            // Haptics toggle
            Toggle("Haptics", isOn: $vm.hapticsEnabled)
                .font(.subheadline)
            // Visual Pulse toggle
            Toggle("Visual Pulse", isOn: $vm.visualPulseEnabled)
                .font(.subheadline)

            // FocusAI button (boost)
            Button {
                triggerFeedback()
                vm.triggerUserVisionBoost()
            } label: {
                HStack {
                    Image(systemName: "scope")
                    Text("FocusAI")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)

            if vm.visionMode == .document {
                Button {
                    triggerFeedback()
                    onSnapshotRequested?()
                } label: {
                    HStack {
                        Image(systemName: "doc.text.viewfinder")
                        Text("Snapshot")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                
                HStack {
                    Text("Crop").font(.caption)
                    Slider(value: $vm.snapshotCropScale, in: 0.6...0.95)
                    Text(String(format: "%.0f%%", vm.snapshotCropScale * 100)).font(.caption)
                }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(radius: 6)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(snapshotPulse ? 0.9 : 0.0), lineWidth: 2)
                .shadow(color: Color.white.opacity(snapshotPulse ? 0.6 : 0.0), radius: snapshotPulse ? 10 : 0)
        )
        .offset(dragOffset)
        .gesture(
          DragGesture()
            .onChanged { value in
              dragOffset = value.translation
              let arr: [CGFloat] = [dragOffset.width, dragOffset.height]
              if let data = try? NSKeyedArchiver.archivedData(withRootObject: arr, requiringSecureCoding: false) {
                UserDefaults.standard.set(data, forKey: kHUDOffsetKey)
              }
            }
        )
        #if DEBUG
        .sheet(isPresented: $showDevMetrics) {
            DevMetricsView(events: vm.devMetrics, title: "Dev Metrics")
        }
        #endif
    }
}

#Preview {
    FocusAIHUD(vm: LiveSessionViewModel(audioManager: AudioManager(config: .gemini16k)))
        .padding()
        .previewLayout(.sizeThatFits)
}
