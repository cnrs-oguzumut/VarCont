CREATE TABLE IF NOT EXISTS licenses (
    license_key TEXT PRIMARY KEY,
    stripe_session_id TEXT UNIQUE NOT NULL,
    stripe_payment_intent_id TEXT,
    email TEXT NOT NULL,
    max_seats INTEGER NOT NULL DEFAULT 2,
    revoked INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_licenses_email ON licenses(lower(email));
CREATE INDEX IF NOT EXISTS idx_licenses_payment_intent ON licenses(stripe_payment_intent_id);

CREATE TABLE IF NOT EXISTS activations (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    license_key TEXT NOT NULL,
    hardware_hash TEXT NOT NULL,
    device_label TEXT NOT NULL DEFAULT '',
    activated_at TEXT NOT NULL,
    last_seen_at TEXT NOT NULL,
    UNIQUE(license_key, hardware_hash),
    FOREIGN KEY(license_key) REFERENCES licenses(license_key) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_activations_license ON activations(license_key);
