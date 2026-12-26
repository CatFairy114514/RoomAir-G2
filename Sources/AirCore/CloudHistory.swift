import Foundation

public enum CloudHistoryError: Error, Equatable, Sendable {
  case sourceMismatch, invalidPage, cursorMismatch
}

/// A page is only committed if the complete response belongs to the requested
/// feed. Sequence numbers are assigned on arrival, not at sensor capture time.
struct CloudPage: Decodable, Sendable {
  let source: String
  let rows: [CloudSample]
  let next: Int64
  static let pageSize = 500

  static func decode(_ data: Data, source: String, after: Int64) throws -> Self {
    guard data.count <= 1_048_576,
      let page = try? JSONDecoder().decode(Self.self, from: data),
      page.rows.count <= pageSize
    else { throw CloudHistoryError.invalidPage }
    guard page.source == source else { throw CloudHistoryError.sourceMismatch }
    var previous = after
    var minutes = Set<Int64>()
    for row in page.rows {
      guard row.seq > previous, minutes.insert(row.minute).inserted else {
        throw CloudHistoryError.invalidPage
      }
      previous = row.seq
    }
    guard previous == page.next else { throw CloudHistoryError.invalidPage }
    return page
  }
}

struct CloudSample: Decodable, Sendable {
  let seq, minute, sampled: Int64
  let values: [Double?]
  let ages: String
  enum Key: String, CodingKey {
    case seq, minute, sampled, temperature, humidity, co2, pm25, pm10, tvoc, age_ms
  }
  private static let channels: [(Key, ClosedRange<Double>)] = [
    (.temperature, -100...200), (.humidity, 0...100), (.co2, 0...10_000),
    (.pm25, 0...65_535), (.pm10, 0...65_535), (.tvoc, 0...65_535),
  ]

  init(from decoder: Decoder) throws {
    let record = try decoder.container(keyedBy: Key.self)
    seq = try record.decode(Int64.self, forKey: .seq)
    minute = try record.decode(Int64.self, forKey: .minute)
    sampled = try record.decode(Int64.self, forKey: .sampled)
    ages = try record.decode(String.self, forKey: .age_ms)
    guard (1..<1_000_000_000_000_000).contains(seq),
      (1_704_067_200...2_147_483_647).contains(sampled), minute == sampled / 60,
      ages.utf8.count <= 128,
      let age = try? JSONDecoder().decode([Int?].self, from: Data(ages.utf8)),
      age.count == Self.channels.count
    else { throw CloudHistoryError.invalidPage }
    var measurements: [Double?] = []
    for (i, channel) in Self.channels.enumerated() {
      let (key, limits) = channel
      guard record.contains(key) else { throw CloudHistoryError.invalidPage }
      let value = try record.decodeIfPresent(Double.self, forKey: key)
      switch (value, age[i]) {
      case (nil, nil): break
      case (let n?, let ms?) where limits.contains(n) && (0..<3_600_000).contains(ms): break
      default: throw CloudHistoryError.invalidPage
      }
      measurements.append(value)
    }
    values = measurements
  }
}

/// Decode a health probe using the history validator, without changing any cursor.
/// The service returns an explicit null when there are no records yet.
public enum CloudHead {
  private struct Reply: Decodable {
    let source: String
    let row: CloudSample?
    enum Key: CodingKey { case source, row }
    init(from decoder: Decoder) throws {
      let record = try decoder.container(keyedBy: Key.self)
      source = try record.decode(String.self, forKey: .source)
      guard record.contains(.row) else { throw CloudHistoryError.invalidPage }
      row = try record.decodeIfPresent(CloudSample.self, forKey: .row)
    }
  }

  public static func sampleDate(_ data: Data, source: String) throws -> Date? {
    guard data.count <= 4096, let reply = try? JSONDecoder().decode(Reply.self, from: data)
    else { throw CloudHistoryError.invalidPage }
    guard reply.source == source else { throw CloudHistoryError.sourceMismatch }
    return reply.row.map { Date(timeIntervalSince1970: TimeInterval($0.sampled)) }
  }
}

/// Persist the claim before making a request. A crash, sleep or network failure
/// can interrupt this optional read, but cannot turn it into a polling loop.
public struct CloudFollowUp: Equatable, Sendable {
  public let started: Date
  public let finished: Date?
}

public struct SyncState: Equatable, Sendable {
  public let cursor: Int64
  /// End of the regular (daily or manual) download. The follow-up never moves it.
  public let completed: Date?
  public let latestSample: Date?
  public let latestValues: [Metric: Double]
  public let followUp: CloudFollowUp?

  /// Fix the target at the last fully elapsed minute of this download. A
  /// sample from any second in that minute is sufficient. Old gaps do not
  /// imply that the device still has a backlog at the end of the series.
  public var targetMinute: Date? {
    guard let completed else { return nil }
    return Date(timeIntervalSince1970: (floor(completed.timeIntervalSince1970 / 60) - 1) * 60)
  }

  public var tailPending: Bool {
    guard let targetMinute else { return false }
    return latestSample.map { $0 < targetMinute } ?? true
  }

  public var followUpAt: Date? {
    guard followUp == nil, tailPending, let completed, let targetMinute else { return nil }
    // Leave room for the sensor to drain its queue while new samples arrive.
    // Allow 1.5 minutes per missing minute, rounded up in 5-minute steps.
    let missing = latestSample.map { ceil(targetMinute.timeIntervalSince($0) / 60) }
    let delay = missing.map { min(30, max(5, ceil($0 * 1.5 / 5) * 5)) } ?? 30
    let next = completed.addingTimeInterval(delay * 60)
    // At midnight the new calendar day's normal sync subsumes this read.
    return isDue(at: next) ? nil : next
  }

  public func followUpDue(at date: Date) -> Bool {
    guard let followUpAt else { return false }
    return date >= followUpAt && !isDue(at: date)
  }

  public func isDue(at date: Date, calendar: Calendar = .autoupdatingCurrent) -> Bool {
    guard let completed else { return true }
    return !calendar.isDate(date, inSameDayAs: completed)
  }
}

public struct SyncReceipt: Sendable {
  public let state: SyncState
  public let received: Int
  public let finished: Bool
}

/// Whole minutes absent from the cloud within the last reported day. The
/// time after the last report is lag, not a confirmed hole in the feed.
public struct CloudCoverage: Equatable, Sendable {
  public let missing: Int
  public let full: Int
  public let partial: Int
  public var empty: Int { missing - full - partial }
}

extension HistoryStore {
  public func cloudCoverage(deviceID: String) throws -> CloudCoverage {
    // Use the indexed device/minute keys to test only missing minutes,
    // regardless of how many years of history have accumulated. A channel
    // near the rolling boundary may have both representations: count once.
    let q = try database().query(
      """
      WITH RECURSIVE bounds(lo,hi) AS (
        SELECT max((SELECT min(minute) FROM cloud_minutes WHERE device=?1),
                   (SELECT max(minute) FROM cloud_minutes WHERE device=?1)-1439),
               (SELECT max(minute) FROM cloud_minutes WHERE device=?1)
      ), ticks(m) AS (
        SELECT lo FROM bounds WHERE lo IS NOT NULL
        UNION ALL SELECT m+1 FROM ticks,bounds WHERE m<hi
      ), channels(k) AS (
        VALUES ('temperature'),('humidity'),('co2'),('pm25'),('pm10'),('tvoc')
      ), holes AS (
        SELECT m, sum(
          EXISTS(SELECT 1 FROM samples WHERE device=?1 AND metric=k
            AND measured>=m*60000 AND measured<(m+1)*60000)
          OR EXISTS(SELECT 1 FROM local_minutes WHERE device=?1 AND metric=k AND minute=m)
        ) AS covered
        FROM ticks CROSS JOIN channels
        WHERE NOT EXISTS(SELECT 1 FROM cloud_minutes WHERE device=?1 AND minute=m)
        GROUP BY m
      )
      SELECT count(*),count(*) FILTER (WHERE covered=6),
             count(*) FILTER (WHERE covered BETWEEN 1 AND 5) FROM holes
      """, [.text(deviceID.lowercased())])
    defer { q.finish() }
    guard try q.next() else { throw CloudHistoryError.invalidPage }
    return CloudCoverage(
      missing: Int(q.integer(0)), full: Int(q.integer(1)), partial: Int(q.integer(2)))
  }

  public func syncState(deviceID: String, source: String) throws -> SyncState {
    try database().syncState(device: deviceID.lowercased(), source: source)
  }

  /// Recheck the clock and the current row inside the write transaction.
  /// Competing processes cannot both claim a read for the same download.
  public func beginCloudFollowUp(deviceID: String, source: String, now: Date) throws -> SyncState? {
    let device = deviceID.lowercased()
    let db = try database()
    return try db.transaction {
      let state = try db.syncState(device: device, source: source)
      guard state.followUpDue(at: now) else { return nil }
      try Task.checkCancellation()
      try db.execute(
        """
        INSERT OR REPLACE INTO cloud_followup(device, basis, started, finished)
        SELECT device, completed, ?, NULL FROM cloud_progress WHERE device=? AND source=?
        """, [.integer(try Self.milliseconds(now)), .text(device), .text(source)])
      return try db.syncState(device: device, source: source)
    }
  }

  /// All rows and their cursor move together. A partial download may resume on
  /// the next launch, but it cannot mark today's automatic sync as complete.
  public func importCloud(
    _ data: Data, deviceID: String, source: String, after: Int64, now: Date,
    followUp: CloudFollowUp? = nil
  ) throws -> SyncReceipt {
    let page = try CloudPage.decode(data, source: source, after: after)
    let db = try database()
    let device = deviceID.lowercased()
    let finished = page.rows.count < CloudPage.pageSize
    try Task.checkCancellation()
    return try db.transaction {
      let previous = try db.syncState(device: device, source: source)
      guard after == previous.cursor else { throw CloudHistoryError.cursorMismatch }
      if let followUp {
        guard previous.followUp == followUp, followUp.finished == nil else {
          throw CloudHistoryError.cursorMismatch
        }
      }
      let insert = try db.query(
        """
        INSERT INTO cloud_minutes
          (device,minute,seq,sampled,temperature,humidity,co2,pm25,pm10,tvoc,age_ms)
        VALUES (?,?,?,?,?,?,?,?,?,?,?)
        """, [])
      defer { insert.finish() }
      for row in page.rows {
        try Task.checkCancellation()
        try insert.run(
          [.text(device), .integer(row.minute), .integer(row.seq), .integer(row.sampled)]
            + row.values.map { $0.map(HistoryParameter.real) ?? .null } + [.text(row.ages)])
      }
      let completed = finished && followUp == nil ? now : previous.completed
      try db.execute(
        """
        INSERT INTO cloud_progress(device, source, cursor, completed) VALUES(?,?,?,?)
        ON CONFLICT(device) DO UPDATE SET cursor = excluded.cursor, completed = excluded.completed
        """,
        [
          .text(device), .text(source), .integer(page.next),
          try completed.map { .integer(try Self.milliseconds($0)) } ?? .null,
        ])
      if followUp != nil {
        try db.execute(
          "UPDATE cloud_followup SET finished=? WHERE device=?",
          [.integer(try Self.milliseconds(now)), .text(device)])
      } else if finished {
        try db.execute("DELETE FROM cloud_followup WHERE device=?", [.text(device)])
      }
      try Task.checkCancellation()
      return SyncReceipt(
        state: try db.syncState(device: device, source: source),
        received: page.rows.count, finished: finished)
    }
  }
}

extension HistoryDatabase {
  func syncState(device: String, source: String) throws -> SyncState {
    let progress = try query(
      """
      SELECT p.device, p.source, p.cursor, p.completed, f.started, f.finished
      FROM cloud_progress p LEFT JOIN cloud_followup f ON f.device=p.device AND f.basis=p.completed
      WHERE p.device = ? OR p.source = ?
      """, [.text(device), .text(source)])
    defer { progress.finish() }
    var cursor: Int64 = 0
    var completed: Date?
    var followUp: CloudFollowUp?
    if try progress.next() {
      guard progress.text(0) == device, progress.text(1) == source else {
        throw CloudHistoryError.sourceMismatch
      }
      cursor = progress.integer(2)
      completed = progress.optionalInteger(3).map { Date(timeIntervalSince1970: Double($0) / 1000) }
      if let started = progress.optionalInteger(4) {
        followUp = CloudFollowUp(
          started: Date(timeIntervalSince1970: Double(started) / 1000),
          finished: progress.optionalInteger(5).map {
            Date(timeIntervalSince1970: Double($0) / 1000)
          })
      }
    }
    let check = try query("SELECT MAX(seq) FROM cloud_minutes WHERE device = ?", [.text(device)])
    defer { check.finish() }
    guard try check.next(), (check.optionalInteger(0) ?? 0) == cursor else {
      throw CloudHistoryError.cursorMismatch
    }
    let latest = try query(
      """
      SELECT sampled,temperature,humidity,co2,pm25,pm10,tvoc FROM cloud_minutes
      WHERE device = ? ORDER BY minute DESC LIMIT 1
      """, [.text(device)])
    defer { latest.finish() }
    var values = [Metric: Double]()
    var date: Date?
    if try latest.next() {
      date = Date(timeIntervalSince1970: Double(latest.integer(0)))
      let metrics: [Metric] = [.temperature, .humidity, .co2, .pm25, .pm10, .tvoc]
      for (i, metric) in metrics.enumerated() {
        values[metric] = latest.optionalReal(Int32(i + 1))
      }
    }
    return SyncState(
      cursor: cursor, completed: completed, latestSample: date, latestValues: values,
      followUp: followUp)
  }
}
