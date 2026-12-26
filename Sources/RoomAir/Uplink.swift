import AirPrivacy
import Foundation

/// A read-only projection. Older firmware returns additional control fields.
/// They have no corresponding coding keys and are never stored or logged.
struct Uplink: Decodable, Equatable, Sendable {
  let enabled, safeBoot, storageError, timeOK: Bool
  let queued, lost, rejected, sent, failed, attempts, lowMemory, http, uptimeMS: Int
  let sampled, ack: Date?
  let freeBytes, blockBytes, hold, lowTotal, lowBlock, allocationFailures: Int?
  let transportErrors, splitSent, reused: Int?
  let connectionErrors, replyErrors, elapsedMS: Int?
  let sending: Bool
  struct Batches: Equatable, Sendable {
    let requests, confirmed, rows, fallbacks: Int
  }
  let batches: Batches?

  private enum Key: String, CodingKey {
    case v, enabled, safe_boot, storage_error, time_ok
    case queued, lost, rejected, sent, failed, attempts, low_memory, http, uptime_ms
    case sampled, ack, free, block, hold, low_total, low_block, alloc_failed
    case transport, split_sent, reused, sending
    case connect_errors, reply_errors, elapsed_ms
    case requests, batch_requests, batch_rows, fallbacks
  }

  static func decode(_ data: Data) throws -> Uplink {
    guard data.count <= 2048, let value = try? JSONDecoder().decode(Self.self, from: data)
    else { throw ConnectionIssue.invalidResponse }
    return value
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Key.self)
    func number(_ key: Key, _ valid: ClosedRange<Int> = 0...Int(UInt32.max)) throws -> Int {
      let value = try c.decode(Int.self, forKey: key)
      guard valid.contains(value) else { throw ConnectionIssue.invalidResponse }
      return value
    }
    func optional(_ key: Key) throws -> Int? { c.contains(key) ? try number(key) : nil }
    func stamp(_ key: Key) throws -> Date? {
      let n = try number(key)
      if n == 0 { return nil }
      guard (1_704_067_200...2_147_483_647).contains(n) else {
        throw ConnectionIssue.invalidResponse
      }
      return Date(timeIntervalSince1970: TimeInterval(n))
    }
    guard try number(.v) == 1 else { throw ConnectionIssue.invalidResponse }
    enabled = try number(.enabled, 0...1) == 1
    safeBoot = try number(.safe_boot, 0...1) == 1
    storageError = try number(.storage_error, 0...1) == 1
    timeOK = try number(.time_ok, 0...1) == 1
    queued = try number(.queued, 0...60)
    lost = try number(.lost)
    rejected = try number(.rejected)
    sent = try number(.sent)
    failed = try number(.failed)
    attempts = try number(.attempts)
    lowMemory = try number(.low_memory)
    http = try number(.http, -1...599)
    uptimeMS = try number(.uptime_ms)
    sampled = try stamp(.sampled)
    ack = try stamp(.ack)
    freeBytes = try optional(.free)
    blockBytes = try optional(.block)
    lowTotal = try optional(.low_total)
    lowBlock = try optional(.low_block)
    allocationFailures = try optional(.alloc_failed)
    hold = c.contains(.hold) ? try number(.hold, 0...5) : nil
    transportErrors = try optional(.transport)
    connectionErrors = try optional(.connect_errors)
    replyErrors = try optional(.reply_errors)
    elapsedMS = try optional(.elapsed_ms)
    splitSent = try optional(.split_sent)
    reused = try optional(.reused)
    sending = c.contains(.sending) ? try number(.sending, 0...1) == 1 : false
    if [.requests, .batch_requests, .batch_rows, .fallbacks].contains(where: c.contains) {
      let total = try number(.requests)
      let requests = try number(.batch_requests)
      let rows = try number(.batch_rows, 0...sent)
      let fallbacks = try number(.fallbacks)
      // Each successful /sample confirms exactly one row. All other
      // successful requests were batches, including a final one-row tail.
      let confirmed = total - failed - (sent - rows)
      guard requests <= total, (0...requests).contains(confirmed),
        requests - confirmed <= failed, fallbacks <= requests - confirmed,
        (confirmed...(10 * confirmed)).contains(rows)
      else { throw ConnectionIssue.invalidResponse }
      batches = Batches(requests: requests, confirmed: confirmed, rows: rows, fallbacks: fallbacks)
    } else {
      batches = nil
    }
    guard sent + failed == attempts, (sent == 0) == (ack == nil),
      (connectionErrors ?? 0) + (replyErrors ?? 0) <= (transportErrors ?? failed),
      (transportErrors ?? 0) <= failed, (reused ?? 0) <= sent, (splitSent ?? 0) <= sent,
      (ack ?? .distantPast) <= (sampled ?? .distantPast),
      queued == 0 || sampled != nil,
      http == -1 || http == 0 || http >= 100
    else { throw ConnectionIssue.invalidResponse }
  }

  func continues(_ older: Uplink) -> Bool {
    // millis() wraps after about 49.7 days. All counters reset at a real reboot.
    let wrapped = older.uptimeMS > Int(UInt32.max) - 300_000 && uptimeMS < 300_000
    return (uptimeMS >= older.uptimeMS || wrapped) && attempts >= older.attempts
      && sent >= older.sent && lost >= older.lost && rejected >= older.rejected
      && lowMemory >= older.lowMemory
  }
}
