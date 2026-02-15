import Foundation

protocol EphemeralTokenProvider {
  func fetchOpenAIRealtimeToken() async throws -> String
}

enum TokenProviderError: Error, LocalizedError {
  case invalidURL
  case badStatus(Int, String?)
  case missingClientSecret

  var errorDescription: String? {
    switch self {
    case .invalidURL:
      return "Invalid token URL"
    case .badStatus(let code, let body):
      return "Token request failed (HTTP \(code))\(body.map { ": \($0)" } ?? "")"
    case .missingClientSecret:
      return "Token response missing client_secret"
    }
  }
}

struct RealtimeTokenResponse: Decodable {
  let client_secret: String
  let expires_at: Int?
}

final class OpenAIRealtimeTokenProvider: EphemeralTokenProvider {
  private let tokenURL: URL
  private let headers: [String: String]
  private let timeout: TimeInterval

  init(tokenURL: URL, headers: [String: String] = [:], timeout: TimeInterval = 15) {
    self.tokenURL = tokenURL
    self.headers = headers
    self.timeout = timeout
  }

  func fetchOpenAIRealtimeToken() async throws -> String {
    var req = URLRequest(url: tokenURL)
    req.httpMethod = "GET"
    req.timeoutInterval = timeout
    for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

    let (data, resp) = try await URLSession.shared.data(for: req)
    guard let http = resp as? HTTPURLResponse else {
      throw TokenProviderError.badStatus(-1, "No HTTP response")
    }
    guard (200..<300).contains(http.statusCode) else {
      let body = String(data: data, encoding: .utf8)
      throw TokenProviderError.badStatus(http.statusCode, body)
    }

    let decoded = try JSONDecoder().decode(RealtimeTokenResponse.self, from: data)
    guard !decoded.client_secret.isEmpty else { throw TokenProviderError.missingClientSecret }
    return decoded.client_secret
  }
}
