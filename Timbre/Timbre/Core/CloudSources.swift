import Foundation

struct HTTPResponseData: Sendable {
  var statusCode: Int
  var headers: [String: String]
  var data: Data
  var finalURL: URL?

  func header(_ name: String) -> String? {
    let lower = name.lowercased()
    return headers.first { $0.key.lowercased() == lower }?.value
  }
}

protocol CloudHTTPTransport: Sendable {
  func send(_ request: URLRequest) async throws -> HTTPResponseData
}

struct URLSessionCloudTransport: CloudHTTPTransport {
  private let session: URLSession

  init(session: URLSession? = nil) {
    if let session {
      self.session = session
    } else {
      let config = URLSessionConfiguration.default
      config.timeoutIntervalForRequest = 20
      config.timeoutIntervalForResource = 60
      config.httpCookieAcceptPolicy = .always
      self.session = URLSession(configuration: config)
    }
  }

  func send(_ request: URLRequest) async throws -> HTTPResponseData {
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse else {
      throw URLError(.badServerResponse)
    }
    var normalizedHeaders: [String: String] = [:]
    for (key, value) in http.allHeaderFields {
      normalizedHeaders[String(describing: key)] = String(describing: value)
    }
    return HTTPResponseData(
      statusCode: http.statusCode,
      headers: normalizedHeaders,
      data: data,
      finalURL: http.url
    )
  }
}
