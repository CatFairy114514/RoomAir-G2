import AirCore
import AirPrivacy
import Foundation

protocol HistoryFeed: Sendable {
  func source(for device: String) async throws -> String
  func page(device: String, source: String, after: Int64) async throws -> Data
}

/// The LAN client never receives a cloud credential. The cloud client only
/// constructs HTTPS GETs to the pinned history endpoint and refuses redirects.
actor CloudClient: HistoryFeed {
  private let session: URLSession

  init() {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.urlCredentialStorage = nil
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.waitsForConnectivity = false
    config.timeoutIntervalForResource = 35
    config.httpMaximumConnectionsPerHost = 1
    session = URLSession(configuration: config, delegate: NoRedirectDelegate(), delegateQueue: nil)
  }

  deinit { session.invalidateAndCancel() }

  func source(for device: String) throws -> String {
    try CloudAccess.load(device: device).source
  }

  func page(device: String, source: String, after: Int64) async throws -> Data {
    let access = try CloudAccess.load(device: device)
    guard source == access.source else { throw CloudAccessIssue.differentDevice }
    let request = try access.request(after: after)
    let (bytes, response) = try await session.bytes(for: request)
    defer { bytes.task.cancel() }
    guard let http = response as? HTTPURLResponse, http.url == request.url else {
      throw CloudAccessIssue.response
    }
    if [401, 403].contains(http.statusCode) { throw CloudAccessIssue.denied }
    guard http.statusCode == 200 else { throw CloudAccessIssue.unavailable }
    let limit = 1_048_576
    guard http.mimeType?.lowercased() == "application/json",
      http.expectedContentLength <= Int64(limit)
    else { throw CloudAccessIssue.response }
    var data = Data()
    for try await byte in bytes {
      guard data.count < limit else { throw CloudAccessIssue.response }
      data.append(byte)
    }
    try Task.checkCancellation()
    return data
  }
}
