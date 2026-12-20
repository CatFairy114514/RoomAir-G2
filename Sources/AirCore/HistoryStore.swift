import Foundation
import SQLite3

public struct HistoryPoint: Sendable, Identifiable {
  public enum Source: Int, Sendable { case direct, localMinute, cloud }
  public let date: Date
  public let value: Double
  public let source: Source
  private let directSegment: Int
  /// Plot each segment separately. A discontinuity can affect just one sensor.
  public let segment: Int
  public var id: Date { date }

  public init(
    date: Date, value: Double, segment: Int, source: Source = .direct, directSegment: Int? = nil
  ) {
    self.date = date
    self.value = value
    self.segment = segment
    self.source = source
    self.directSegment = directSegment ?? segment
  }

  /// Adjacent chart pages can have different display segment numbers.
  public func continues(_ previous: Self) -> Bool {
    if source == .direct && previous.source == .direct {
      return directSegment == previous.directSegment
    }
    let minute = Int64(floor(date.timeIntervalSince1970 / 60))
    let last = Int64(floor(previous.date.timeIntervalSince1970 / 60))
    return (0...1).contains(minute - last)
  }
}

/// Only committed samples extend a run. This describes the current recorder
/// session, independently of which metric is visible or which window is open.
public struct RecordingRun: Equatable, Sendable {
  public let start: Date
  public let last: Date
  public var duration: TimeInterval { last.timeIntervalSince(start) }
  public func isCurrent(at date: Date) -> Bool {
    (0...Double(HistoryStore.gapMS) / 1_000).contains(date.timeIntervalSince(last))
  }
}

/// Stores readings from the connected device and its optional minute archive.
/// All SQLite statements, including each complete frame transaction, run on this actor.
public actor HistoryStore {
  private var connection: HistoryDatabase?
  fileprivate static let gapMS: Int64 = 9_000  // One missed 5-second poll, allowing for jitter.
  private static let modulus: Int64 = 1 << 32
  private var run: (device: String, times: RecordingRun)?

  public init() {}

  init(inMemory: Void) throws { connection = try HistoryDatabase(path: ":memory:") }
  init(file: URL) throws { connection = try HistoryDatabase(path: file.path) }

  func database() throws -> HistoryDatabase {
    if let connection { return connection }
    let fm = FileManager.default
    let folder = try fm.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
    ).appendingPathComponent("RoomAir", isDirectory: true)
    try fm.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let path = folder.appendingPathComponent("history.sqlite3").path
    let db = try HistoryDatabase(path: path)
    // The parent is private. Keep the database private as well, including
    // installations upgraded from the local-only app.
    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    connection = db
    return db
  }

  /// Explicit transport failures can be shorter than the automatic timeout.
  public func markGap(deviceID: String) throws {
    if run?.device == deviceID.lowercased() { run = nil }
    try database().execute(
      "UPDATE cursors SET interrupted = 1 WHERE device = ? AND interrupted = 0",
      [.text(deviceID.lowercased())])
  }

  @discardableResult
  public func record(_ snapshot: Snapshot, receivedAt: Date) throws -> RecordingRun? {
    let db = try database()
    let now = try Self.milliseconds(receivedAt)
    let uptime = Int64(snapshot.uptimeMS)
    let device = snapshot.deviceID.lowercased()
    var wrote = false
    var connected = false

    try db.execute("BEGIN IMMEDIATE")
    do {
      for metric in Metric.allCases {
        let key: [HistoryParameter] = [.text(device), .text(metric.rawValue)]
        let previous = try db.query(
          """
          SELECT uptime, received, sample_tick, segment, interrupted
          FROM cursors WHERE device = ? AND metric = ?
          """, key)
        var segment: Int64 = 0
        var interrupted = true
        var lastTick: Int64?
        if try previous.next() {
          let oldUptime = previous.integer(0)
          let elapsed = now - previous.integer(1)
          lastTick = previous.optionalInteger(2)
          segment = previous.integer(3)
          interrupted = previous.integer(4) != 0 || elapsed > Self.gapMS || elapsed < 0
          if uptime < oldUptime {
            // At a UInt32 rollover an old PM sample may still be current.
            // Translate its tick into the new coordinate system only when
            // the elapsed device time agrees with elapsed wall-clock time.
            let wrapped = Self.modulus - oldUptime + uptime
            if abs(wrapped - elapsed) <= Self.gapMS {
              lastTick = lastTick.map { $0 - Self.modulus }
            } else {
              lastTick = nil
            }
            interrupted = true
          } else if uptime - oldUptime > Self.gapMS {
            interrupted = true
          }
        }
        previous.finish()

        // Age is relative to snapshot_uptime_ms, even if the HTTP reply is cached.
        // Persist that device-side key across launches. Equal values with different
        // ticks are distinct measurements. Wall time is only used for plotting.
        let reading = snapshot.readings[metric]
        if let reading, reading.received, reading.valid,
          let value = reading.value, value.isFinite,
          let age = reading.ageMS, age >= 0, age < (reading.maxAgeMS ?? 20_000),
          !(metric == .co2 && snapshot.warmupSeconds > 0),
          !(metric == .formaldehyde && !snapshot.formaldehydePresent)
        {
          let tick = uptime - Int64(age)
          if lastTick.map({ tick > $0 }) ?? true {
            if interrupted { segment += 1 }
            try db.execute(
              """
              INSERT INTO samples(device, metric, measured, received, value, segment)
              VALUES (?, ?, ?, ?, ?, ?)
              ON CONFLICT(device, metric, measured) DO NOTHING
              """,
              key + [.integer(now - Int64(age)), .integer(now), .real(value), .integer(segment)])
            if db.inserted {
              wrote = true
              if !interrupted { connected = true }
            }
            lastTick = tick
            interrupted = false
          }
        } else {
          // Missing, invalid, warming up or untimeable. Keep the break pending
          // through subsequent duplicate frames until the next new measurement.
          interrupted = true
        }

        try db.execute(
          """
          INSERT OR REPLACE INTO cursors
            (device, metric, uptime, received, sample_tick, segment, interrupted)
          VALUES (?, ?, ?, ?, ?, ?, ?)
          """,
          key + [
            .integer(uptime), .integer(now), lastTick.map(HistoryParameter.integer) ?? .null,
            .integer(segment), .integer(interrupted ? 1 : 0),
          ])
      }
      try db.execute("COMMIT")
    } catch {
      run = nil
      try? db.execute("ROLLBACK")
      throw error
    }
    if run?.device != device || run?.times.isCurrent(at: receivedAt) != true { run = nil }
    if wrote {
      let start = connected ? (run?.times.start ?? receivedAt) : receivedAt
      run = (device, RecordingRun(start: start, last: receivedAt))
    }
    return run?.times
  }

  public func series(
    deviceID: String, metric: Metric, from: Date, to: Date, limit: Int
  ) throws -> [HistoryPoint] {
    guard from <= to, limit > 0 else { return [] }
    return try database().window(
      deviceID: deviceID, metric: metric, from: from, to: to, limit: limit
    ).points
  }

  static func milliseconds(_ date: Date) throws -> Int64 {
    guard let value = Int64(exactly: (date.timeIntervalSince1970 * 1_000).rounded()),
      value >= Int64.min / 4, value <= Int64.max / 4
    else { throw HistoryError.invalidDate }
    return value
  }
}

/// Statistics always include the full valid sample set, even when the plotted
/// envelope is reduced. An empty result never denotes a zero measurement.
public struct HistoryWindow: Sendable {
  public let points: [HistoryPoint]
  public let count: Int
  public let cloudCount: Int
  public let localMinuteCount: Int
  public var directCount: Int { count - cloudCount - localMinuteCount }
  public let min: Double
  public let max: Double
  public let mean: Double
  public init(
    points: [HistoryPoint], count: Int, min: Double, max: Double, mean: Double,
    cloudCount: Int = 0, localMinuteCount: Int = 0
  ) {
    self.points = points
    self.count = count
    self.cloudCount = cloudCount
    self.localMinuteCount = localMinuteCount
    self.min = min
    self.max = max
    self.mean = mean
  }
  public static let empty = HistoryWindow(points: [], count: 0, min: 0, max: 0, mean: 0)
}

/// A long calendar query must not sit ahead of new frames on the writer actor.
/// The app already uses WAL. This connection cannot create or migrate a store.
public actor HistoryReader {
  private var reader: HistoryDatabase?
  public init() {}

  public func window(deviceID: String, metric: Metric, from: Date, to: Date, limit: Int = 1500)
    throws -> HistoryWindow
  {
    try Task.checkCancellation()
    if reader == nil {
      let file = try FileManager.default.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false
      )
      .appendingPathComponent("RoomAir/history.sqlite3")
      guard FileManager.default.fileExists(atPath: file.path) else { return .empty }
      reader = try HistoryDatabase(path: file.path, readOnly: true)
    }
    guard let reader else { return .empty }
    return try reader.window(deviceID: deviceID, metric: metric, from: from, to: to, limit: limit)
  }
}

private struct HistoryEnvelope {
  let start: Date
  let end: Date
  let capacity: Int
  private var bucket = -1
  private var low: HistoryPoint?
  private var high: HistoryPoint?
  private var last: HistoryPoint?
  private var points: [HistoryPoint] = []

  init(start: Date, end: Date, capacity: Int) {
    self.start = start
    self.end = end
    self.capacity = capacity
  }

  mutating func append(_ point: HistoryPoint) {
    defer { last = point }
    guard let previous = last else {
      if capacity > 1 { points.append(point) }
      return
    }
    let buckets = (capacity - 2) / 2
    guard buckets > 0, previous.date != points.first?.date else { return }
    let fraction = previous.date.timeIntervalSince(start) / max(0.001, end.timeIntervalSince(start))
    let next = min(buckets - 1, max(0, Int(fraction * Double(buckets))))
    if next != bucket {
      flush()
      bucket = next
    }
    if low == nil || previous.value < (low?.value ?? previous.value) { low = previous }
    if high == nil || previous.value >= (high?.value ?? previous.value) { high = previous }
  }

  private mutating func flush() {
    if let low, let high {
      if low.date == high.date {
        points.append(low)
      } else if low.date < high.date {
        points += [low, high]
      } else {
        points += [high, low]
      }
    }
    low = nil
    high = nil
  }

  mutating func result() -> [HistoryPoint] {
    flush()
    if let last { points.append(last) }
    return points
  }
}

private enum HistoryError: Error, LocalizedError {
  case invalidDate
  case sqlite(Int32)

  var errorDescription: String? {
    switch self {
    case .invalidDate: return "时间范围无效。"
    case .sqlite(let code): return "本地历史数据库读写失败（SQLite \(code)）。"
    }
  }
}

enum HistoryParameter {
  case integer(Int64)
  case real(Double)
  case text(String)
  case null
}

final class HistoryDatabase {
  private let handle: OpaquePointer

  func window(deviceID: String, metric: Metric, from: Date, to: Date, limit: Int) throws
    -> HistoryWindow
  {
    guard from <= to, limit > 0 else { return HistoryWindow.empty }
    let start = try HistoryStore.milliseconds(from)
    let end = try HistoryStore.milliseconds(to)
    let capacity = min(1_500, limit)
    let query = try mergedSamples(
      device: deviceID.lowercased(), metric: metric, start: start, end: end)
    defer { query.finish() }

    // Keep the full series when it fits. For longer windows stream the covering
    // index once, retaining actual low/high points per time bucket, in time order.
    // This caps memory and preserves short peaks as well as the two endpoints.
    var points: [HistoryPoint] = []
    var reduced = HistoryEnvelope(start: from, end: to, capacity: capacity)
    var count = 0
    var total = 0.0
    var cloudCount = 0
    var localCount = 0
    var previous: HistoryPoint?
    var segment = 0
    var previousMinute: Int64?
    var minuteSum = 0.0
    var minuteCount = 0
    var sumOfMinutes = 0.0
    var minutes = 0
    var lowest = Double.infinity
    var highest = -Double.infinity
    while try query.next() {
      if count.isMultiple(of: 2_048) { try Task.checkCancellation() }
      let stamp = query.integer(0)
      let origin = HistoryPoint.Source(rawValue: Int(query.integer(3))) ?? .direct
      if origin == .cloud { cloudCount += 1 }
      if origin == .localMinute { localCount += 1 }
      let date = Date(timeIntervalSince1970: Double(stamp) / 1000)
      let value = query.real(1)
      let rawSegment = Int(query.integer(2))
      var point = HistoryPoint(
        date: date, value: value, segment: segment, source: origin, directSegment: rawSegment)
      if let previous, !point.continues(previous) {
        segment += 1
        point = HistoryPoint(
          date: date, value: value, segment: segment, source: origin, directSegment: rawSegment)
      }
      previous = point
      let minute = stamp / 60000
      if minute != previousMinute {
        if minuteCount > 0 { sumOfMinutes += minuteSum / Double(minuteCount) }
        minuteCount = 0
        minuteSum = 0
        previousMinute = minute
        minutes += 1
      }
      minuteSum += value
      minuteCount += 1
      total += point.value
      lowest = min(lowest, point.value)
      highest = max(highest, point.value)
      if count < capacity {
        points.append(point)
      } else {
        if count == capacity {
          for original in points { reduced.append(original) }
          points.removeAll()
        }
        reduced.append(point)
      }
      count += 1
    }
    if count == 0 { return HistoryWindow.empty }
    sumOfMinutes += minuteSum / Double(minuteCount)
    // In mixed windows a minute with twelve polls must not weigh twelve times
    // as much as a minute recorded while the Mac was asleep.
    let mean = cloudCount + localCount > 0 ? sumOfMinutes / Double(minutes) : total / Double(count)
    return HistoryWindow(
      points: count <= capacity ? points : reduced.result(),
      count: count, min: lowest, max: highest, mean: mean,
      cloudCount: cloudCount, localMinuteCount: localCount)
  }

  init(path: String, readOnly: Bool = false) throws {
    var db: OpaquePointer?
    let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
    let result = sqlite3_open_v2(path, &db, flags, nil)
    guard result == SQLITE_OK, let db else {
      sqlite3_close_v2(db)
      throw HistoryError.sqlite(result)
    }
    handle = db
    sqlite3_busy_timeout(db, 2_000)
    if readOnly { return }
    let schema = """
      PRAGMA journal_mode = WAL;
      BEGIN IMMEDIATE;
      CREATE TABLE IF NOT EXISTS samples (
        device TEXT NOT NULL, metric TEXT NOT NULL,
        measured INTEGER NOT NULL, received INTEGER NOT NULL,
        value REAL NOT NULL, segment INTEGER NOT NULL,
        PRIMARY KEY (device, metric, measured)
      ) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS cursors (
        device TEXT NOT NULL, metric TEXT NOT NULL,
        uptime INTEGER NOT NULL, received INTEGER NOT NULL, sample_tick INTEGER,
        segment INTEGER NOT NULL, interrupted INTEGER NOT NULL,
        PRIMARY KEY (device, metric)
      ) WITHOUT ROWID;
      CREATE INDEX IF NOT EXISTS samples_expiry ON samples(measured);
      CREATE TABLE IF NOT EXISTS cloud_progress (
        device TEXT PRIMARY KEY, source TEXT NOT NULL UNIQUE, cursor INTEGER NOT NULL,
        completed INTEGER
      ) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS cloud_followup (
        device TEXT PRIMARY KEY, basis INTEGER NOT NULL, started INTEGER NOT NULL, finished INTEGER
      ) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS cloud_minutes (
        device TEXT NOT NULL, minute INTEGER NOT NULL, seq INTEGER NOT NULL, sampled INTEGER NOT NULL,
        temperature REAL, humidity REAL, co2 REAL, pm25 REAL, pm10 REAL, tvoc REAL,
        age_ms TEXT NOT NULL,
        PRIMARY KEY(device,minute), UNIQUE(device,seq)
      ) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS local_minutes (
        device TEXT NOT NULL, metric TEXT NOT NULL, minute INTEGER NOT NULL,
        measured INTEGER NOT NULL, value REAL NOT NULL,
        PRIMARY KEY(device,metric,minute)
      ) WITHOUT ROWID;
      CREATE TRIGGER IF NOT EXISTS prefer_cloud_minute AFTER INSERT ON cloud_minutes
      BEGIN
        DELETE FROM local_minutes WHERE device=NEW.device AND minute=NEW.minute
          AND metric IN ('temperature','humidity','co2','pm25','pm10','tvoc')
          AND \(Self.cloudValue(prefix: "NEW", metric: "metric")) IS NOT NULL;
      END;
      COMMIT;
      """
    let setup = sqlite3_exec(db, schema, nil, nil, nil)
    guard setup == SQLITE_OK else { throw HistoryError.sqlite(setup) }
  }

  deinit { sqlite3_close_v2(handle) }

  var changes: Int { Int(sqlite3_changes(handle)) }
  var inserted: Bool { changes > 0 }

  func transaction<T>(_ body: () throws -> T) throws -> T {
    try execute("BEGIN IMMEDIATE")
    do {
      let result = try body()
      try execute("COMMIT")
      return result
    } catch {
      try? execute("ROLLBACK")
      throw error
    }
  }

  func query(_ sql: String, _ parameters: [HistoryParameter]) throws -> HistoryStatement {
    let statement = try HistoryStatement(handle: handle, sql: sql)
    try statement.bind(parameters)
    return statement
  }

  func execute(_ sql: String, _ parameters: [HistoryParameter] = []) throws {
    let statement = try query(sql, parameters)
    defer { statement.finish() }
    while try statement.next() {}
  }
}

final class HistoryStatement {
  private var statement: OpaquePointer?

  init(handle: OpaquePointer, sql: String) throws {
    let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
    guard result == SQLITE_OK else { throw HistoryError.sqlite(result) }
  }

  func bind(_ parameters: [HistoryParameter]) throws {
    for (offset, parameter) in parameters.enumerated() {
      let index = Int32(offset + 1)
      let result: Int32
      switch parameter {
      case .integer(let n): result = sqlite3_bind_int64(statement, index, n)
      case .real(let d): result = sqlite3_bind_double(statement, index, d)
      case .text(let text):
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        result = sqlite3_bind_text(statement, index, text, -1, transient)
      case .null: result = sqlite3_bind_null(statement, index)
      }
      guard result == SQLITE_OK else { throw HistoryError.sqlite(result) }
    }
  }

  func next() throws -> Bool {
    let code = sqlite3_step(statement)
    switch code {
    case SQLITE_ROW: return true
    case SQLITE_DONE: return false
    default: throw HistoryError.sqlite(code)
    }
  }

  func run(_ parameters: [HistoryParameter]) throws {
    defer { sqlite3_reset(statement) }
    try bind(parameters)
    while try next() {}
  }

  func text(_ index: Int32) -> String { String(cString: sqlite3_column_text(statement, index)) }

  func integer(_ index: Int32) -> Int64 { sqlite3_column_int64(statement, index) }
  func optionalInteger(_ index: Int32) -> Int64? {
    sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : integer(index)
  }
  func real(_ index: Int32) -> Double { sqlite3_column_double(statement, index) }
  func optionalReal(_ index: Int32) -> Double? {
    sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : real(index)
  }

  func finish() {
    if let statement { sqlite3_finalize(statement) }
    statement = nil
  }

  deinit { finish() }
}
