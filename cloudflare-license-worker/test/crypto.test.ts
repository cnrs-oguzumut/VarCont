import { describe, it } from "node:test";
import assert from "node:assert/strict";
import crypto from "node:crypto";
import {
  createDownloadToken,
  createUnsubscribeToken,
  generateLicenseKey,
  isValidHardwareHash,
  signActivationCertificate,
  verifyActivationCertificate,
  verifyBearerSecret,
  verifyDownloadToken,
  verifyStripeWebhookSignature,
  verifyUnsubscribeToken
} from "../src/crypto.ts";

describe("VarCont license crypto & token verification", () => {
  it("generates unambiguous VCNT license keys", () => {
    const seen = new Set<string>();
    for (let i = 0; i < 200; i++) {
      const k = generateLicenseKey();
      assert.match(k, /^VCNT-[2-9A-HJ-NP-Z]{4}-[2-9A-HJ-NP-Z]{4}-[2-9A-HJ-NP-Z]{4}-[2-9A-HJ-NP-Z]{4}$/);
      assert.ok(!seen.has(k));
      seen.add(k);
    }
  });

  it("validates 64-hex hardware hashes strictly", () => {
    assert.equal(isValidHardwareHash("a".repeat(64)), true);
    assert.equal(isValidHardwareHash("F".repeat(64)), true);
    assert.equal(isValidHardwareHash("a".repeat(63)), false);
    assert.equal(isValidHardwareHash("g".repeat(64)), false);
  });

  it("verifies valid Stripe webhook HMAC signatures and rejects tampering/stale timestamps", async () => {
    const secret = "whsec_test_secret_123";
    const body = JSON.stringify({ id: "evt_1", type: "checkout.session.completed" });
    const now = 1_795_000_000;
    const mac = crypto.createHmac("sha256", secret).update(`${now}.${body}`).digest("hex");

    assert.equal(await verifyStripeWebhookSignature(body, `t=${now},v1=${mac}`, secret, now), true);
    assert.equal(await verifyStripeWebhookSignature(body + " ", `t=${now},v1=${mac}`, secret, now), false);
    assert.equal(await verifyStripeWebhookSignature(body, `t=${now},v1=${mac}`, secret, now + 301), false);
    assert.equal(await verifyStripeWebhookSignature(body, null, secret, now), false);
    assert.equal(await verifyStripeWebhookSignature(body, `t=${now},v1=${mac}`, undefined, now), false);
  });

  it("signs and verifies expiring download tokens", async () => {
    const hmacSecret = "test_hmac_secret";
    const now = 1_795_000_000;
    const token = await createDownloadToken("VCNT-AAAA-BBBB-CCCC-DDDD", hmacSecret, 900, now);

    const decoded = await verifyDownloadToken(token, hmacSecret, now + 899);
    assert.deepEqual(decoded, { key: "VCNT-AAAA-BBBB-CCCC-DDDD", exp: now + 900 });

    assert.equal(await verifyDownloadToken(token, hmacSecret, now + 901), null);
    assert.equal(await verifyDownloadToken(token.slice(0, -2) + "AA", hmacSecret, now), null);
    assert.equal(await verifyDownloadToken(token, "wrong_secret", now), null);
  });

  it("signs and verifies Ed25519 activation certificates", async () => {
    const { publicKey, privateKey } = crypto.generateKeyPairSync("ed25519");
    const pkcs8B64 = privateKey.export({ format: "der", type: "pkcs8" }).toString("base64");
    const rawPubB64 = publicKey.export({ format: "der", type: "spki" }).subarray(12).toString("base64");

    const payload = {
      v: 1 as const,
      licenseKey: "VCNT-ABCD-EFGH-JKLM-NPQR",
      email: "buyer@example.com",
      hardwareHash: "0123456789abcdef".repeat(4),
      maxSeats: 2,
      seatsUsed: 1,
      issuedAt: 1_795_000_000
    };

    const cert = await signActivationCertificate(payload, pkcs8B64);
    const verified = await verifyActivationCertificate(cert, rawPubB64);
    assert.deepEqual(verified, payload);

    const [p, s] = cert.split(".");
    const tamperedPayload = Buffer.from(JSON.stringify({ ...payload, maxSeats: 99 })).toString("base64url");
    assert.equal(await verifyActivationCertificate(`${tamperedPayload}.${s}`, rawPubB64), null);
    assert.equal(await verifyActivationCertificate(`${p}.${s.slice(0, -2)}AA`, rawPubB64), null);
  });

  it("signs and verifies domain-separated unsubscribe tokens without cross-use", async () => {
    const hmacSecret = "test_hmac_secret";
    const unsubToken = await createUnsubscribeToken("vcnt-abcd-efgh-jklm-npqr", hmacSecret);
    const dlToken = await createDownloadToken("VCNT-ABCD-EFGH-JKLM-NPQR", hmacSecret);

    assert.deepEqual(await verifyUnsubscribeToken(unsubToken, hmacSecret), {
      purpose: "unsub",
      key: "VCNT-ABCD-EFGH-JKLM-NPQR"
    });
    assert.equal(await verifyDownloadToken(unsubToken, hmacSecret), null);
    assert.equal(await verifyUnsubscribeToken(dlToken, hmacSecret), null);
    assert.equal(await verifyUnsubscribeToken(unsubToken, "wrong_secret"), null);
  });

  it("verifies admin bearer secrets in constant time", async () => {
    assert.equal(await verifyBearerSecret("Bearer top_secret_123", "top_secret_123"), true);
    assert.equal(await verifyBearerSecret("bearer top_secret_123", "top_secret_123"), true);
    assert.equal(await verifyBearerSecret("Bearer wrong", "top_secret_123"), false);
    assert.equal(await verifyBearerSecret("Basic top_secret_123", "top_secret_123"), false);
    assert.equal(await verifyBearerSecret(null, "top_secret_123"), false);
    assert.equal(await verifyBearerSecret("Bearer top_secret_123", undefined), false);
  });
});
