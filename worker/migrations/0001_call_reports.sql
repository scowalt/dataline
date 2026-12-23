CREATE TABLE links (
  code_hash TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);

CREATE TABLE devices (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  token_hash TEXT UNIQUE,
  linked_at INTEGER NOT NULL,
  revoked_at INTEGER,
  checked_in_at INTEGER,
  app_version TEXT
);

CREATE TABLE calls (
  id TEXT PRIMARY KEY,
  device_id TEXT NOT NULL REFERENCES devices (id),
  started_at INTEGER NOT NULL,
  ended_at INTEGER,
  received_at INTEGER NOT NULL,
  report TEXT NOT NULL,
  alert TEXT NOT NULL DEFAULT 'none' CHECK (alert IN ('none', 'owed', 'sent', 'clearing', 'cleared')),
  alert_claimed_at INTEGER
);

CREATE INDEX calls_by_device ON calls (device_id, started_at);
CREATE INDEX calls_by_alert ON calls (alert) WHERE alert IN ('owed', 'clearing');
CREATE INDEX calls_by_age ON calls (received_at);
