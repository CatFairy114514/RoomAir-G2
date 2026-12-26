import CryptoKit
import Darwin
import Foundation

public enum CloudAccessIssue: Error, Equatable, Sendable {
  case unconfigured, unsafeProfile, differentDevice, denied, unavailable, response
}

/// The desktop reader has no owner, device management or upload credentials.
/// The separate link is provisioned once against the verified G2 installation.
public struct CloudAccess: Sendable {
  private struct Profile: Decodable {
    let host, host_sha256, read, source: String
  }
  private struct Link: Decodable {
    let source, host_sha256, device_sha256: String
  }

  private let host: String
  private let token: String
  public let source: String

  private static func digest(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  public static func load(device: String) throws -> Self {
    let home = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
    return try load(device: device, directory: home.appendingPathComponent("RoomAirCloud"))
  }

  static func load(device: String, directory: URL) throws -> Self {
    let dir = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard dir >= 0 else {
      throw errno == ENOENT ? CloudAccessIssue.unconfigured : CloudAccessIssue.unsafeProfile
    }
    defer { close(dir) }
    try check(dir, kind: S_IFDIR)
    func read<T: Decodable>(_ name: String) throws -> T {
      let fd = openat(dir, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
      guard fd >= 0 else {
        throw errno == ENOENT ? CloudAccessIssue.unconfigured : CloudAccessIssue.unsafeProfile
      }
      let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
      defer { try? file.close() }
      try check(fd, kind: S_IFREG)
      guard let data = try? file.read(upToCount: 4097), data.count <= 4096,
        let result = try? JSONDecoder().decode(T.self, from: data)
      else { throw CloudAccessIssue.unsafeProfile }
      return result
    }
    let profile: Profile = try read("reader.json")
    let link: Link = try read("reader-device.json")
    let host = profile.host
    let format = #"^airg2-[0-9a-f]{12}(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?){2,}\z"#
    func hex(_ value: String, _ size: Int) -> Bool {
      value.utf8.count == size
        && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    guard host.utf8.count <= 125, host.range(of: format, options: .regularExpression) != nil,
      profile.host_sha256 == digest(host), hex(profile.read, 64), hex(profile.source, 32)
    else { throw CloudAccessIssue.unsafeProfile }
    guard link.host_sha256 == profile.host_sha256, link.source == profile.source,
      hex(device.lowercased(), 12),
      link.device_sha256 == digest("RoomAir-Mac-v1\n" + profile.source + "\n" + device.lowercased())
    else { throw CloudAccessIssue.differentDevice }
    return Self(host: host, token: profile.read, source: profile.source)
  }

  private static func check(_ fd: Int32, kind: mode_t) throws {
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o077 == 0,
      info.st_mode & S_IFMT == kind
    else { throw CloudAccessIssue.unsafeProfile }
  }

  public func request(after: Int64) throws -> URLRequest {
    guard (0..<1_000_000_000_000_000).contains(after),
      let url = URL(string: "https://\(host)/v1/history?after=\(after)")
    else { throw CloudAccessIssue.response }
    return readRequest(url)
  }

  public func latestRequest() throws -> URLRequest {
    guard let url = URL(string: "https://\(host)/v1/latest") else {
      throw CloudAccessIssue.response
    }
    return readRequest(url)
  }

  private func readRequest(_ url: URL) -> URLRequest {
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    request.httpMethod = "GET"
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
    request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    return request
  }
}
