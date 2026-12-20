-- One G2 per private database. Keep the source UUID even if rows are ever archived.
CREATE TABLE IF NOT EXISTS installation (
    id INTEGER PRIMARY KEY CHECK(id=1),
    source TEXT NOT NULL UNIQUE,
    writer TEXT DEFAULT NULL CHECK(writer IS NULL OR length(writer)=64)
);
INSERT OR IGNORE INTO installation(id,source) VALUES (1,lower(hex(randomblob(16))));
CREATE TABLE IF NOT EXISTS samples (
    seq INTEGER PRIMARY KEY AUTOINCREMENT,
    minute INTEGER NOT NULL UNIQUE,
    sampled INTEGER NOT NULL CHECK(minute=CAST(sampled / 60 AS INTEGER)),
    temperature REAL, humidity REAL, co2 REAL, pm25 REAL, pm10 REAL, tvoc REAL,
    age_ms TEXT NOT NULL
);
-- A precommissioning check never adds anything to the real timeline.
CREATE TABLE IF NOT EXISTS probe (id INTEGER PRIMARY KEY CHECK(id=1), utc INTEGER NOT NULL);
