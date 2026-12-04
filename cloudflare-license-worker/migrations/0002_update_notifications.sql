ALTER TABLE licenses ADD COLUMN marketing_opt_out INTEGER NOT NULL DEFAULT 0;

CREATE TABLE IF NOT EXISTS release_notifications (
    version TEXT NOT NULL,
    license_key TEXT NOT NULL,
    sent_at TEXT NOT NULL,
    PRIMARY KEY (version, license_key),
    FOREIGN KEY (license_key) REFERENCES licenses(license_key) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_release_notifications_version ON release_notifications(version);
