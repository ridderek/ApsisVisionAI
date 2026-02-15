import SwiftUI

struct ProviderToggleView: View {
  @ObservedObject var vm: GeminiSessionViewModel

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Provider").font(.headline)

      Picker("Provider", selection: $vm.provider) {
        Text("Gemini").tag(LiveProvider.gemini)
        Text("GPT").tag(LiveProvider.gpt)
      }
      .pickerStyle(.segmented)
      .onChange(of: vm.provider) { _, newProvider in
        Task { await vm.applySelection(provider: newProvider, gptModel: vm.gptModel) }
      }

      if vm.provider == .gpt {
        Text("GPT Model").font(.headline)
        Picker("GPT Model", selection: $vm.gptModel) {
          ForEach(GPTModel.allCases) { model in
            Text(model.displayName).tag(model)
          }
        }
        .pickerStyle(.segmented)
        .onChange(of: vm.gptModel) { _, newModel in
          Task { await vm.applySelection(provider: .gpt, gptModel: newModel) }
        }
      }
    }
    .padding()
  }
}

#Preview {
  ProviderToggleView(vm: GeminiSessionViewModel(audioManager: AudioManager(config: .gemini16k)))
}
