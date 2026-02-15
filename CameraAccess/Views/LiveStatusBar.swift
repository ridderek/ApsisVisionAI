import SwiftUI

struct LiveStatusBar: View {
  @ObservedObject var liveVM: LiveSessionViewModel

  var body: some View {
    HStack(spacing: 12) {
      HStack(spacing: 6) {
        Image(systemName: statusIcon)
          .imageScale(.small)
        Text(statusText)
          .font(.system(size: 13, weight: .semibold))
      }
      .foregroundStyle(.white)
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .background(statusColor.opacity(0.7))
      .clipShape(Capsule())

      Spacer()

      if liveVM.isGeminiActive {
        Button {
          liveVM.stopSession()
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "xmark.circle.fill")
              .imageScale(.medium)
            Text("End")
              .font(.system(size: 13, weight: .semibold))
          }
          .foregroundStyle(.white)
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(Color.red.opacity(0.7))
          .clipShape(Capsule())
        }
        .buttonStyle(.plain)
      }
    }
  }

  private var statusText: String {
    switch liveVM.liveConnectionState {
    case .disconnected: return "AI: Disconnected"
    case .connecting: return "AI: Connecting…"
    case .settingUp: return "AI: Setting up…"
    case .ready: return "AI: Ready"
    case .error(let msg): return "AI: Error (\(msg))"
    }
  }

  private var statusIcon: String {
    switch liveVM.liveConnectionState {
    case .disconnected: return "bolt.slash"
    case .connecting, .settingUp: return "bolt.badge.clock"
    case .ready: return "bolt.fill"
    case .error: return "exclamationmark.triangle.fill"
    }
  }

  private var statusColor: Color {
    switch liveVM.liveConnectionState {
    case .ready: return .green
    case .connecting, .settingUp: return .orange
    case .error: return .red
    case .disconnected: return .gray
    }
  }
}

#Preview {
  struct DummyLiveVM: View {
    @StateObject var vm = LiveSessionViewModel()
    var body: some View {
      LiveStatusBar(liveVM: vm)
        .padding()
        .background(Color.black)
    }
  }
  return DummyLiveVM()
}
