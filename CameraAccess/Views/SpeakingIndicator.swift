import SwiftUI

struct SpeakingIndicator: View {
  @State private var phase: CGFloat = 0

  var body: some View {
    HStack(spacing: 3) {
      ForEach(0..<4) { i in
        Capsule()
          .fill(Color.white)
          .frame(width: 3, height: barHeight(for: i))
          .animation(.easeInOut(duration: 0.5).repeatForever().delay(0.1 * Double(i)), value: phase)
      }
    }
    .onAppear { phase = 1 }
  }

  private func barHeight(for index: Int) -> CGFloat {
    let base: CGFloat = 6
    let range: CGFloat = 8
    let offset = sin((phase + CGFloat(index)) * .pi)
    return base + range * abs(offset)
  }
}
