import SwiftUI

struct ToolCallStatusView: View {
  let status: Any?

  var body: some View {
    Group {
      if let statusString = status as? String, !statusString.isEmpty {
        Text(statusString)
          .font(.caption)
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(Color.black.opacity(0.5))
          .foregroundStyle(.white)
          .clipShape(Capsule())
      } else if let statusEnum = status as? CustomStringConvertible {
        Text(statusEnum.description)
          .font(.caption)
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(Color.black.opacity(0.5))
          .foregroundStyle(.white)
          .clipShape(Capsule())
      }
    }
  }
}
