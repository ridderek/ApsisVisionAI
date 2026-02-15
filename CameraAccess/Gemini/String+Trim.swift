import Foundation

extension String {
  /// Returns the string trimmed of leading/trailing whitespace and newlines.
  var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

  /// True if the string is empty after trimming whitespace and newlines.
  var isTrimmedEmpty: Bool { trimmed.isEmpty }
}
