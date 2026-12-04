const LICENSE_ALPHABET = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"; // 32 chars (unbiased with 256)

export interface ActivationPayload {
  v: 1;
  licenseKey: string;
  email: string;
  hardwareHash: string;
  maxSeats: number;
  seatsUsed: number;
  issuedAt: number;
}

export interface DownloadTokenPayload {
  key: string;
  exp: number;
}

export interface UnsubscribeTokenPayload {
  purpose: "unsub";
  key: string;
}

export function base64UrlEncode(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function base64UrlDecode(input: string): Uint8Array {
  const normalized = input.replace(/-/g, "+").replace(/_/g, "/");
  const padding = normalized.length % 4 === 0 ? "" : "=".repeat(4 - (normalized.length % 4));
  const binary = atob(normalized + padding);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

export function base64ToBytes(b64: string): Uint8Array {
  const binary = atob(b64.trim());
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

export function hexToBytes(hex: string): Uint8Array | null {
  if (!/^[0-9a-fA-F]+$/.test(hex) || hex.length % 2 !== 0) return null;
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i++) {
    out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}

export function timingSafeEqualBytes(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff === 0;
}

export function normalizeLicenseKey(raw: string): string {
  return raw.trim().toUpperCase();
}

export function isValidHardwareHash(hash: string): boolean {
  return /^[0-9a-fA-F]{64}$/.test(hash.trim());
}

export function generateLicenseKey(): string {
  const bytes = new Uint8Array(16);
  crypto.getRandomValues(bytes);
  let chars = "";
  for (let i = 0; i < bytes.length; i++) {
    chars += LICENSE_ALPHABET[bytes[i] & 31];
  }
  return `VCNT-${chars.slice(0, 4)}-${chars.slice(4, 8)}-${chars.slice(8, 12)}-${chars.slice(12, 16)}`;
}

export async function verifyStripeWebhookSignature(
  rawBody: string,
  signatureHeader: string | null,
  webhookSecret: string | undefined,
  nowSeconds = Math.floor(Date.now() / 1000),
  toleranceSeconds = 300
): Promise<boolean> {
  if (!signatureHeader || !webhookSecret) return false;

  let timestamp = "";
  const signatures: string[] = [];
  for (const part of signatureHeader.split(",")) {
    const idx = part.indexOf("=");
    if (idx <= 0) continue;
    const k = part.slice(0, idx).trim();
    const v = part.slice(idx + 1).trim();
    if (k === "t") timestamp = v;
    else if (k === "v1") signatures.push(v);
  }
  const tsNum = /^\d+$/.test(timestamp) ? Number(timestamp) : NaN;
  if (!Number.isFinite(tsNum) || signatures.length === 0) return false;
  if (Math.abs(nowSeconds - tsNum) > toleranceSeconds) return false;

  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(webhookSecret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"]
  );
  const signedPayload = new TextEncoder().encode(`${timestamp}.${rawBody}`);
  const expectedBytes = new Uint8Array(await crypto.subtle.sign("HMAC", key, signedPayload));

  for (const sigHex of signatures) {
    const sigBytes = hexToBytes(sigHex);
    if (sigBytes && timingSafeEqualBytes(expectedBytes, sigBytes)) {
      return true;
    }
  }
  return false;
}

export async function createDownloadToken(
  licenseKey: string,
  hmacSecret: string,
  ttlSeconds = 900,
  nowSeconds = Math.floor(Date.now() / 1000)
): Promise<string> {
  const payload: DownloadTokenPayload = {
    key: licenseKey,
    exp: nowSeconds + ttlSeconds
  };
  const payloadB64 = base64UrlEncode(new TextEncoder().encode(JSON.stringify(payload)));
  const macBytes = await signHmacSha256(payloadB64, hmacSecret);
  return `${payloadB64}.${base64UrlEncode(macBytes)}`;
}

export async function verifyDownloadToken(
  token: string,
  hmacSecret: string,
  nowSeconds = Math.floor(Date.now() / 1000)
): Promise<DownloadTokenPayload | null> {
  const parts = token.split(".");
  if (parts.length !== 2) return null;
  const [payloadB64, sigB64] = parts;
  if (!payloadB64 || !sigB64) return null;

  let sigBytes: Uint8Array;
  try {
    sigBytes = base64UrlDecode(sigB64);
  } catch {
    return null;
  }
  const expectedBytes = await signHmacSha256(payloadB64, hmacSecret);
  if (!timingSafeEqualBytes(expectedBytes, sigBytes)) return null;

  try {
    const parsed = JSON.parse(new TextDecoder().decode(base64UrlDecode(payloadB64))) as Partial<DownloadTokenPayload>;
    if (typeof parsed.key !== "string" || typeof parsed.exp !== "number") return null;
    if (parsed.exp < nowSeconds) return null;
    return { key: parsed.key, exp: parsed.exp };
  } catch {
    return null;
  }
}

export async function signActivationCertificate(
  payload: ActivationPayload,
  pkcs8PrivateKeyB64: string
): Promise<string> {
  const payloadB64 = base64UrlEncode(new TextEncoder().encode(JSON.stringify(payload)));
  const privateKey = await crypto.subtle.importKey(
    "pkcs8",
    base64ToBytes(pkcs8PrivateKeyB64),
    { name: "Ed25519" },
    false,
    ["sign"]
  );
  const sig = new Uint8Array(
    await crypto.subtle.sign("Ed25519", privateKey, new TextEncoder().encode(payloadB64))
  );
  return `${payloadB64}.${base64UrlEncode(sig)}`;
}

export async function verifyActivationCertificate(
  certificate: string,
  rawPublicKeyB64: string
): Promise<ActivationPayload | null> {
  const parts = certificate.split(".");
  if (parts.length !== 2) return null;
  const [payloadB64, sigB64] = parts;
  if (!payloadB64 || !sigB64) return null;

  try {
    const publicKey = await crypto.subtle.importKey(
      "raw",
      base64ToBytes(rawPublicKeyB64),
      { name: "Ed25519" },
      false,
      ["verify"]
    );
    const valid = await crypto.subtle.verify(
      "Ed25519",
      publicKey,
      base64UrlDecode(sigB64),
      new TextEncoder().encode(payloadB64)
    );
    if (!valid) return null;
    return JSON.parse(new TextDecoder().decode(base64UrlDecode(payloadB64))) as ActivationPayload;
  } catch {
    return null;
  }
}

async function signHmacSha256(data: string, secret: string): Promise<Uint8Array> {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"]
  );
  return new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(data)));
}

export async function createUnsubscribeToken(licenseKey: string, hmacSecret: string): Promise<string> {
  const payload: UnsubscribeTokenPayload = {
    purpose: "unsub",
    key: normalizeLicenseKey(licenseKey)
  };
  const payloadB64 = base64UrlEncode(new TextEncoder().encode(JSON.stringify(payload)));
  const macBytes = await signHmacSha256(`unsub:${payloadB64}`, hmacSecret);
  return `${payloadB64}.${base64UrlEncode(macBytes)}`;
}

export async function verifyUnsubscribeToken(
  token: string,
  hmacSecret: string
): Promise<UnsubscribeTokenPayload | null> {
  const parts = token.split(".");
  if (parts.length !== 2) return null;
  const [payloadB64, sigB64] = parts;
  if (!payloadB64 || !sigB64) return null;

  let sigBytes: Uint8Array;
  try {
    sigBytes = base64UrlDecode(sigB64);
  } catch {
    return null;
  }
  const expectedBytes = await signHmacSha256(`unsub:${payloadB64}`, hmacSecret);
  if (!timingSafeEqualBytes(expectedBytes, sigBytes)) return null;

  try {
    const parsed = JSON.parse(new TextDecoder().decode(base64UrlDecode(payloadB64))) as Partial<UnsubscribeTokenPayload>;
    if (parsed.purpose !== "unsub" || typeof parsed.key !== "string" || !parsed.key) return null;
    return { purpose: "unsub", key: parsed.key };
  } catch {
    return null;
  }
}

export async function verifyBearerSecret(authHeader: string | null, expectedSecret: string | undefined): Promise<boolean> {
  if (!authHeader || !expectedSecret) return false;
  const match = authHeader.match(/^Bearer\s+(.+)$/i);
  if (!match) return false;
  const provided = match[1].trim();
  if (!provided) return false;
  const enc = new TextEncoder();
  const [aHash, bHash] = await Promise.all([
    crypto.subtle.digest("SHA-256", enc.encode(provided)),
    crypto.subtle.digest("SHA-256", enc.encode(expectedSecret))
  ]);
  return timingSafeEqualBytes(new Uint8Array(aHash), new Uint8Array(bHash));
}
