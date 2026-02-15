import SwiftUI

struct TranscriptView: View {
  let userText: String
  let aiText: String

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if !userText.isEmpty {
        HStack(alignment: .top, spacing: 8) {
          Text("You:")
            .font(.caption)
            .foregroundStyle(.secondary)
          Text(userText)
            .font(.subheadline)
            .foregroundStyle(.white)
        }
      }
      if !aiText.isEmpty {
        HStack(alignment: .top, spacing: 8) {
          Text("AI:")
            .font(.caption)
            .foregroundStyle(.secondary)
          Text(aiText)
            .font(.subheadline)
            .foregroundStyle(.white)
        }
      }
    }
    .padding(12)
    .background(Color.black.opacity(0.4))
    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
  }
}
