import SwiftUI

struct FocusAIHUD: View {
  @ObservedObject var vm: LiveSessionViewModel
  let onSnapshotRequested: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Focus AI")
        .font(.headline)
        .foregroundStyle(.white)

      HStack(spacing: 8) {
        Button {
          onSnapshotRequested()
        } label: {
          Label("Snapshot", systemImage: "camera.fill")
            .font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.blue.opacity(0.7))
            .foregroundStyle(.white)
            .clipShape(Capsule())
        }

        if vm.isGeminiActive {
          Text("Active")
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.green.opacity(0.7))
            .foregroundStyle(.white)
            .clipShape(Capsule())
        } else {
          Text("Inactive")
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.gray.opacity(0.7))
            .foregroundStyle(.white)
            .clipShape(Capsule())
        }
      }
    }
    .padding(12)
    .background(Color.black.opacity(0.4))
    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
  }
}
