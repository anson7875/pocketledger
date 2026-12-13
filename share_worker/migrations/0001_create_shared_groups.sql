CREATE TABLE IF NOT EXISTS shared_groups (
  share_id TEXT PRIMARY KEY,
  edit_token_hash TEXT NOT NULL,
  ciphertext TEXT NOT NULL,
  iv TEXT NOT NULL,
  version INTEGER NOT NULL DEFAULT 1,
  updated_at TEXT NOT NULL,
  expires_at TEXT
);

CREATE INDEX IF NOT EXISTS idx_shared_groups_expires_at
  ON shared_groups (expires_at);
