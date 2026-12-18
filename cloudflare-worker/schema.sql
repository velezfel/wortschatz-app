-- Wortschatz progress backup (D1)
CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,            -- SHA-256 hex of the device key (the key itself is never stored)
  created_at INTEGER NOT NULL,    -- ms since epoch
  last_sync_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS progress (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  word_key TEXT NOT NULL,         -- "lemma|article"
  correct_count INTEGER NOT NULL DEFAULT 0,
  wrong_count INTEGER NOT NULL DEFAULT 0,
  streak INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'neu',
  last_seen INTEGER,              -- ms since epoch, nullable
  updated_at INTEGER NOT NULL,    -- client timestamp (ms); last write wins
  server_updated_at INTEGER NOT NULL, -- server time (ms), used for ?since=
  PRIMARY KEY (user_id, word_key)
);
CREATE INDEX IF NOT EXISTS progress_user_server_ts ON progress(user_id, server_updated_at);
CREATE TABLE IF NOT EXISTS conjugations (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  word_key TEXT NOT NULL,
  data TEXT NOT NULL,             -- JSON array of {label, value}
  updated_at INTEGER NOT NULL,
  server_updated_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, word_key)
);
CREATE INDEX IF NOT EXISTS conj_user_server_ts ON conjugations(user_id, server_updated_at);
