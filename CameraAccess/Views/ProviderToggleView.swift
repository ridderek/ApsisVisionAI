import SwiftUI

struct ProviderToggleView: View {
  @ObservedObject var vm: LiveSessionViewModel

  var body: some View {
    HStack(spacing: 8) {
      Label("AI Provider", systemImage: "switch.2")
        .foregroundStyle(.secondary)
      Spacer()
      Picker("Provider", selection: Binding(get: { vm.provider }, set: { vm.provider = $0 })) {
        ForEach(LiveProvider.allCases) { provider in
          Text(provider.displayName)
            .tag(provider)
        }
      }
      .pickerStyle(.segmented)
      .frame(maxWidth: 360)
    }
  }
}
