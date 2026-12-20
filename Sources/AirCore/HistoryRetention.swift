import Foundation

extension HistoryStore {
  /// A rolling day of high-resolution samples. No network response is required:
  /// when a minute is missing, retain a real local reading per available channel.
  public static let detailLifetime: TimeInterval = 86_400

  @discardableResult
  public func compact(at date: Date) throws -> Int {
    let db = try database()
    let cutoff = try Self.milliseconds(date.addingTimeInterval(-Self.detailLifetime))
    let parameters: [HistoryParameter] = [.integer(cutoff)]
    let check = try db.query("SELECT 1 FROM samples WHERE measured < ? LIMIT 1", parameters)
    let due = try check.next()
    check.finish()
    guard due else { return 0 }
    return try db.transaction {
      // SQLite takes value from the row with the single MIN. The primary key
      // makes measured unique per device and channel. Never average a peak or
      // invent a sample for a gap. A partial boundary minute can recur.
      try db.execute(
        """
        INSERT INTO local_minutes(device,metric,minute,measured,value)
        SELECT s.device, s.metric, s.measured / 60000, MIN(s.measured), s.value
        FROM samples AS s
        LEFT JOIN cloud_minutes AS c ON c.device=s.device AND c.minute=s.measured / 60000
        WHERE s.measured < ? AND \(HistoryDatabase.cloudValue(prefix: "c", metric: "s.metric")) IS NULL
        GROUP BY s.device,s.metric,s.measured / 60000
        ON CONFLICT(device,metric,minute) DO UPDATE
          SET measured=excluded.measured, value=excluded.value
          WHERE excluded.measured < local_minutes.measured
        """, parameters)
      try Task.checkCancellation()
      try db.execute("DELETE FROM samples WHERE measured < ?", parameters)
      return db.changes
    }
  }
}

extension HistoryDatabase {
  /// Only compile-time SQL identifiers are used here. Missing cloud channels,
  /// including optional HCHO, never displace a valid local measurement.
  static func cloudValue(prefix: String, metric: String) -> String {
    let cases = ["temperature", "humidity", "co2", "pm25", "pm10", "tvoc"]
      .map { "WHEN '\($0)' THEN \(prefix).\($0)" }.joined(separator: " ")
    return "(CASE \(metric) \(cases) END)"
  }

  func mergedSamples(device: String, metric: Metric, start: Int64, end: Int64) throws
    -> HistoryStatement
  {
    let parameters: [HistoryParameter] = [
      .text(device), .text(metric.rawValue), .integer(start), .integer(end),
    ]
    let direct = """
      SELECT measured, value, segment, 0 AS origin FROM samples
      WHERE device=?1 AND metric=?2 AND measured BETWEEN ?3 AND ?4
      """
    // On the very first launch the read-only connection can precede the
    // writer's schema transaction. Keep the original chart until it commits.
    let schema = try query("SELECT 1 FROM sqlite_schema WHERE name='cloud_minutes'", [])
    let upgraded = try schema.next()
    schema.finish()
    guard upgraded else { return try query(direct + " ORDER BY measured", parameters) }

    // Compare against the whole UTC minute, independent of viewport edges.
    // Panning and zooming therefore always choose the same source per minute.
    let noDetail = """
      NOT EXISTS (SELECT 1 FROM samples AS d
        WHERE d.device=?1 AND d.metric=?2
          AND d.measured >= m.minute*60000 AND d.measured < (m.minute+1)*60000)
      """
    var sql =
      direct + """

        UNION ALL
        SELECT measured, value, 0, 1 FROM local_minutes AS m
        WHERE device=?1 AND metric=?2 AND minute BETWEEN ?3/60000 AND ?4/60000
          AND measured BETWEEN ?3 AND ?4 AND \(noDetail)
        """
    if metric != .formaldehyde {
      // The cloud stores a snapshot of the channels at sampled, not a
      // per-minute average. Preserve the original age vector in the database.
      sql += """

        UNION ALL
        SELECT sampled*1000, \(metric.rawValue), 0, 2 FROM cloud_minutes AS m
        WHERE device=?1 AND minute BETWEEN ?3/60000 AND ?4/60000
          AND sampled*1000 BETWEEN ?3 AND ?4 AND \(metric.rawValue) IS NOT NULL AND \(noDetail)
        """
    }
    return try query(sql + " ORDER BY 1", parameters)
  }
}
