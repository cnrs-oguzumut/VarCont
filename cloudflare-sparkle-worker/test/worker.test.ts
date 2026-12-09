import { describe, it } from "node:test";
import assert from "node:assert/strict";
import {
  handleRequest,
  isValidReleaseFilename,
  resolveR2Range,
  verifySecretToken
} from "../src/index.ts";

class MockR2Bucket {
  private objects: Map<string, Uint8Array>;

  constructor(initial: Record<string, string | Uint8Array>) {
    this.objects = new Map();
    const enc = new TextEncoder();
    for (const [k, v] of Object.entries(initial)) {
      this.objects.set(k, typeof v === "string" ? enc.encode(v) : v);
    }
  }

  async head(key: string): Promise<R2Object | null> {
    const data = this.objects.get(key);
    if (!data) return null;
    return {
      key,
      size: data.byteLength,
      httpEtag: `"etag-${key}-${data.byteLength}"`,
      writeHttpMetadata() {}
    } as unknown as R2Object;
  }

  async get(key: string, options?: R2GetOptions): Promise<R2ObjectBody | null> {
    const data = this.objects.get(key);
    if (!data) return null;
    let slice = data;
    let range: R2Range | undefined;
    if (options?.range && options.range instanceof Headers) {
      const hdr = options.range.get("range");
      if (hdr) {
        const m = hdr.match(/^bytes=(\d+)-(\d*)$/);
        if (!m) {
          throw new Error("Invalid range");
        }
        const start = Number(m[1]);
        const end = m[2] ? Math.min(data.byteLength - 1, Number(m[2])) : data.byteLength - 1;
        if (start >= data.byteLength || end < start) {
          throw new Error("Range not satisfiable");
        }
        const length = end - start + 1;
        slice = data.subarray(start, end + 1);
        range = { offset: start, length };
      }
    }
    const body = new ReadableStream<Uint8Array>({
      start(controller) {
        controller.enqueue(slice);
        controller.close();
      }
    });
    return {
      key,
      size: data.byteLength,
      httpEtag: `"etag-${key}-${data.byteLength}"`,
      range,
      body,
      writeHttpMetadata() {}
    } as unknown as R2ObjectBody;
  }
}

const VALID_TOKEN = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
const SAMPLE_APPCAST = `<?xml version="1.0" encoding="utf-8"?><rss version="2.0"><channel><title>VarCont</title></channel></rss>`;
const SAMPLE_ZIP = new Uint8Array(Array.from({ length: 128 }, (_, i) => i));

function makeEnv(overrides?: Partial<Env>): Env {
  return {
    FRIENDS_FEED_TOKEN: VALID_TOKEN,
    FRIENDS_BUCKET: new MockR2Bucket({
      "appcast.xml": SAMPLE_APPCAST,
      "VarCont-1.0.1-b1-Unlimited.zip": SAMPLE_ZIP,
      "VarCont-1.0.1-Unlimited.dmg": SAMPLE_ZIP
    }) as unknown as R2Bucket,
    ...overrides
  };
}

describe("varcont-sparkle-updates worker", () => {
  it("verifies secret tokens with constant-time comparison", async () => {
    assert.equal(await verifySecretToken(VALID_TOKEN, VALID_TOKEN), true);
    assert.equal(await verifySecretToken("wrong", VALID_TOKEN), false);
    assert.equal(await verifySecretToken("", VALID_TOKEN), false);
    assert.equal(await verifySecretToken(VALID_TOKEN, undefined), false);
  });

  it("validates release filenames strictly against path traversal", () => {
    assert.equal(isValidReleaseFilename("VarCont-1.0.1-b1-Unlimited.zip"), true);
    assert.equal(isValidReleaseFilename("VarCont-1.0.1-Unlimited.dmg"), true);
    assert.equal(isValidReleaseFilename("VarCont-1.0.1.delta"), true);
    assert.equal(isValidReleaseFilename("../appcast.xml"), false);
    assert.equal(isValidReleaseFilename("VarCont-1.0.1/../secret.zip"), false);
    assert.equal(isValidReleaseFilename("other-file.zip"), false);
    assert.equal(isValidReleaseFilename("VarCont-1.0.1.exe"), false);
    assert.equal(isValidReleaseFilename('VarCont-1.0.1";foo=bar.dmg'), false);
    assert.equal(isValidReleaseFilename("VarCont-1.0.1\r\nX-Test:1.dmg"), false);
  });

  it("computes R2 byte ranges correctly", () => {
    assert.deepEqual(resolveR2Range({ offset: 10, length: 20 }, 100), { offset: 10, length: 20 });
    assert.deepEqual(resolveR2Range({ suffix: 16 }, 100), { offset: 84, length: 16 });
    assert.equal(resolveR2Range({ offset: 100, length: 10 }, 100), null);
  });

  it("serves GET /health with ok JSON", async () => {
    const res = await handleRequest(new Request("https://varcont-updates.siliconsuite.app/health"), makeEnv());
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { ok: true, service: "varcont-sparkle-updates" });
  });

  it("returns 404 for wrong or missing feed tokens", async () => {
    const env = makeEnv();
    const wrong = await handleRequest(
      new Request("https://varcont-updates.siliconsuite.app/friends/wrongtoken/appcast.xml"),
      env
    );
    assert.equal(wrong.status, 404);

    const noSecret = await handleRequest(
      new Request(`https://varcont-updates.siliconsuite.app/friends/${VALID_TOKEN}/appcast.xml`),
      makeEnv({ FRIENDS_FEED_TOKEN: undefined })
    );
    assert.equal(noSecret.status, 404);
  });

  it("serves appcast.xml with strict privacy/no-store headers for GET and HEAD", async () => {
    const env = makeEnv();
    const url = `https://varcont-updates.siliconsuite.app/friends/${VALID_TOKEN}/appcast.xml`;

    const headRes = await handleRequest(new Request(url, { method: "HEAD" }), env);
    assert.equal(headRes.status, 200);
    assert.equal(headRes.headers.get("Content-Type"), "application/xml; charset=utf-8");
    assert.equal(headRes.headers.get("Cache-Control"), "no-store");
    assert.equal(headRes.headers.get("X-Robots-Tag"), "noindex, nofollow");

    const getRes = await handleRequest(new Request(url), env);
    assert.equal(getRes.status, 200);
    assert.equal(await getRes.text(), SAMPLE_APPCAST);
  });

  it("streams releases with HEAD, 200 GET, 206 Range, and 416 invalid Range", async () => {
    const env = makeEnv();
    const url = `https://varcont-updates.siliconsuite.app/friends/${VALID_TOKEN}/releases/VarCont-1.0.1-b1-Unlimited.zip`;

    const headRes = await handleRequest(new Request(url, { method: "HEAD" }), env);
    assert.equal(headRes.status, 200);
    assert.equal(headRes.headers.get("Content-Type"), "application/zip");
    assert.equal(
      headRes.headers.get("Content-Disposition"),
      'attachment; filename="VarCont-1.0.1-b1-Unlimited.zip"'
    );
    assert.equal(headRes.headers.get("Content-Length"), "128");
    assert.equal(headRes.headers.get("Accept-Ranges"), "bytes");

    const rangeRes = await handleRequest(
      new Request(url, { headers: { Range: "bytes=10-19" } }),
      env
    );
    assert.equal(rangeRes.status, 206);
    assert.equal(rangeRes.headers.get("Content-Range"), "bytes 10-19/128");
    assert.equal(rangeRes.headers.get("Content-Length"), "10");
    assert.equal(
      rangeRes.headers.get("Content-Disposition"),
      'attachment; filename="VarCont-1.0.1-b1-Unlimited.zip"'
    );
    assert.equal(rangeRes.headers.get("X-Robots-Tag"), "noindex, nofollow");
    assert.equal(rangeRes.headers.get("Referrer-Policy"), "no-referrer");
    const slice = new Uint8Array(await rangeRes.arrayBuffer());
    assert.deepEqual(Array.from(slice), Array.from(SAMPLE_ZIP.subarray(10, 20)));

    const badRange = await handleRequest(
      new Request(url, { headers: { Range: "bytes=200-300" } }),
      env
    );
    assert.equal(badRange.status, 416);
    assert.equal(badRange.headers.get("Content-Range"), "bytes */128");
  });

  it("serves unlisted DMG installers with attachment disposition and privacy headers", async () => {
    const env = makeEnv();
    const url = `https://varcont-updates.siliconsuite.app/friends/${VALID_TOKEN}/releases/VarCont-1.0.1-Unlimited.dmg`;

    const headRes = await handleRequest(new Request(url, { method: "HEAD" }), env);
    assert.equal(headRes.status, 200);
    assert.equal(headRes.headers.get("Content-Type"), "application/x-apple-diskimage");
    assert.equal(headRes.headers.get("Content-Length"), "128");
    assert.equal(headRes.headers.get("Accept-Ranges"), "bytes");
    assert.equal(headRes.headers.get("Cache-Control"), "private, no-cache");
    assert.equal(headRes.headers.get("X-Content-Type-Options"), "nosniff");
    assert.equal(
      headRes.headers.get("Content-Disposition"),
      'attachment; filename="VarCont-1.0.1-Unlimited.dmg"'
    );
    assert.equal(headRes.headers.get("X-Robots-Tag"), "noindex, nofollow");
    assert.equal(headRes.headers.get("Referrer-Policy"), "no-referrer");

    const getRes = await handleRequest(new Request(url), env);
    assert.equal(getRes.status, 200);
    assert.equal(getRes.headers.get("Content-Type"), "application/x-apple-diskimage");
    assert.equal(getRes.headers.get("Content-Length"), "128");
    assert.equal(getRes.headers.get("Accept-Ranges"), "bytes");
    assert.equal(getRes.headers.get("Cache-Control"), "private, no-cache");
    assert.equal(getRes.headers.get("X-Content-Type-Options"), "nosniff");
    assert.equal(
      getRes.headers.get("Content-Disposition"),
      'attachment; filename="VarCont-1.0.1-Unlimited.dmg"'
    );
    assert.equal(getRes.headers.get("X-Robots-Tag"), "noindex, nofollow");
    assert.equal(getRes.headers.get("Referrer-Policy"), "no-referrer");
    const bytes = new Uint8Array(await getRes.arrayBuffer());
    assert.deepEqual(Array.from(bytes), Array.from(SAMPLE_ZIP));
  });

  it("rejects path traversal, unknown files, and non-GET/HEAD methods", async () => {
    const env = makeEnv();
    const travRes = await handleRequest(
      new Request(`https://varcont-updates.siliconsuite.app/friends/${VALID_TOKEN}/releases/..%2Fappcast.xml`),
      env
    );
    assert.equal(travRes.status, 404);

    const missingRes = await handleRequest(
      new Request(`https://varcont-updates.siliconsuite.app/friends/${VALID_TOKEN}/releases/VarCont-9.9.9-Unlimited.zip`),
      env
    );
    assert.equal(missingRes.status, 404);

    const postRes = await handleRequest(
      new Request(`https://varcont-updates.siliconsuite.app/friends/${VALID_TOKEN}/appcast.xml`, { method: "POST" }),
      env
    );
    assert.equal(postRes.status, 405);
  });
});
