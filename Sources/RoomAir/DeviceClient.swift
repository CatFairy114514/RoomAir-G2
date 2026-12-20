import AirCore
import AirPrivacy
import Foundation

/// Read-only OpenIoT G2 client. The caller owns polling, cancellation and credentials.
/// DeviceAddress permits only an explicit private IPv4 address and fixed HTTP paths.
actor DeviceClient {
  private let session: URLSession
  private static let bodyLimit = 65_536

  init() {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    config.urlCredentialStorage = nil
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.connectionProxyDictionary = [
      "HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0,
      "ProxyAutoConfigEnable": 0, "ProxyAutoDiscoveryEnable": 0,
    ]
    config.waitsForConnectivity = false
    config.timeoutIntervalForRequest = 3
    config.timeoutIntervalForResource = 3
    config.httpMaximumConnectionsPerHost = 1
    session = URLSession(configuration: config, delegate: NoRedirectDelegate(), delegateQueue: nil)
  }

  deinit { session.invalidateAndCancel() }

  func identify(address: DeviceAddress) async throws -> DeviceInfo {
    try await fetch(URLRequest(url: address.infoURL), decode: AirDecoder.info)
  }

  func read(address: DeviceAddress, deviceID: String, password: String?) async throws -> Snapshot {
    // A DHCP lease may change hands. Never attach Basic credentials to the info probe.
    let info: DeviceInfo
    do {
      info = try await identify(address: address)
    } catch ConnectionIssue.unauthorized {
      // A captive portal can require auth even for G2's public info URL.
      // No device ID has been verified and no password has been sent.
      throw ConnectionIssue.invalidResponse
    }
    try Task.checkCancellation()
    guard info.deviceID == deviceID.lowercased() else { throw ConnectionIssue.identityChanged }

    var request = URLRequest(url: address.statusURL)
    if info.authRequired {
      guard let password, !password.isEmpty else { throw ConnectionIssue.unauthorized }
      let token = Data("admin:\(password)".utf8).base64EncodedString()
      request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
    }

    let snapshot = try await fetch(request, decode: AirDecoder.status)
    guard snapshot.deviceID == info.deviceID, snapshot.hardwareModel == info.hardwareModel else {
      throw ConnectionIssue.identityChanged
    }
    guard snapshot.version == info.version else { throw ConnectionIssue.invalidResponse }
    return snapshot
  }

  private func fetch<Value>(_ input: URLRequest, decode: (Data) throws -> Value) async throws
    -> Value
  {
    var request = input
    request.httpMethod = "GET"
    request.timeoutInterval = 3
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
    request.setValue("application/msgpack", forHTTPHeaderField: "Accept")
    do {
      try Task.checkCancellation()
      let (stream, response) = try await session.bytes(for: request)
      defer { stream.task.cancel() }
      guard let http = response as? HTTPURLResponse, http.url == request.url else {
        throw ConnectionIssue.invalidResponse
      }
      if let issue = ConnectionIssue.from(statusCode: http.statusCode) { throw issue }
      guard http.mimeType?.lowercased() == "application/msgpack",
        http.expectedContentLength <= Int64(Self.bodyLimit)
      else { throw ConnectionIssue.invalidResponse }

      // A chunked or compressed response can exceed the declared length.
      var body = Data()
      for try await byte in stream {
        guard body.count < Self.bodyLimit else { throw ConnectionIssue.invalidResponse }
        body.append(byte)
      }
      try Task.checkCancellation()
      return try decode(body)
    } catch {
      if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
      {
        throw CancellationError()
      }
      if let failure = error as? AirDecodingError {
        switch failure {
        case .unauthorized: throw ConnectionIssue.unauthorized
        case .busy: throw ConnectionIssue.busy
        case .unsupportedDevice: throw ConnectionIssue.identityChanged
        default: throw ConnectionIssue.invalidResponse
        }
      }
      throw ConnectionIssue.from(error: error)
    }
  }
}
