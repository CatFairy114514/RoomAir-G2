import Foundation

/// Build both API URLs ourselves, never pass through user-supplied paths or authority.
public struct DeviceAddress: Equatable, Sendable {
  public let host: String
  public let infoURL: URL
  public let statusURL: URL
  public let healthURL: URL

  public enum InvalidAddress: LocalizedError {
    case privateIPv4Required
    public var errorDescription: String? { "请输入设备的局域网 IPv4 地址。" }
  }

  public init(_ input: String) throws {
    var raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if raw.prefix(7).lowercased() == "http://" { raw.removeFirst(7) }
    if raw.last == "/" { raw.removeLast() }
    if raw.hasSuffix(":80") { raw.removeLast(3) }
    guard raw.utf8.count <= 15 else { throw InvalidAddress.privateIPv4Required }
    // Round-trip to reject shortened, octal and otherwise ambiguous spellings.
    let octets = raw.split(separator: ".").compactMap { UInt8($0) }
    guard octets.count == 4, octets.map(String.init).joined(separator: ".") == raw,
      octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]))
        || (octets[0] == 192 && octets[1] == 168),
      let info = URL(string: "http://\(raw)/api/v1/info"),
      let status = URL(string: "http://\(raw)/api/v1/status"),
      let health = URL(string: "http://\(raw)/api/v1/roomair?health=1")
    else {
      throw InvalidAddress.privateIPv4Required
    }
    host = raw
    infoURL = info
    statusURL = status
    healthURL = health
  }
}

public final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
  public func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}
