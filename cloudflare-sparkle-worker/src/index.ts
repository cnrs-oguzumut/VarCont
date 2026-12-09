const RELEASE_FILENAME_RE = /^VarCont-[A-Za-z0-9._-]+\.(zip|dmg|delta)$/;

export function timingSafeEqualBytes(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff === 0;
}

export async function verifySecretToken(
  provided: string | undefined | null,
  expected: string | undefined | null
): Promise<boolean> {
  if (!provided || !expected) return false;
  const enc = new TextEncoder();
  const [aHash, bHash] = await Promise.all([
    crypto.subtle.digest("SHA-256", enc.encode(provided)),
    crypto.subtle.digest("SHA-256", enc.encode(expected))
  ]);
  return timingSafeEqualBytes(new Uint8Array(aHash), new Uint8Array(bHash));
}

export function isValidReleaseFilename(filename: string): boolean {
  if (!RELEASE_FILENAME_RE.test(filename)) return false;
  if (filename.includes("..")) return false;
  return true;
}

export function contentTypeForRelease(filename: string): string {
  if (filename.endsWith(".zip")) return "application/zip";
  if (filename.endsWith(".dmg")) return "application/x-apple-diskimage";
  return "application/octet-stream";
}

export function resolveR2Range(
  range: R2Range | undefined,
  totalSize: number
): { offset: number; length: number } | null {
  if (!range || totalSize <= 0) return null;
  if ("suffix" in range && typeof range.suffix === "number") {
    const length = Math.min(totalSize, Math.max(0, range.suffix));
    if (length <= 0) return null;
    return { offset: totalSize - length, length };
  }
  const offset = "offset" in range && typeof range.offset === "number" ? range.offset : 0;
  if (offset < 0 || offset >= totalSize) return null;
  const maxLength = totalSize - offset;
  const requestedLength =
    "length" in range && typeof range.length === "number" ? range.length : maxLength;
  const length = Math.min(maxLength, Math.max(0, requestedLength));
  if (length <= 0) return null;
  return { offset, length };
}

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff"
    }
  });
}

function notFound(): Response {
  return new Response("Not Found", {
    status: 404,
    headers: {
      "Content-Type": "text/plain; charset=utf-8",
      "Cache-Control": "no-store",
      "X-Robots-Tag": "noindex, nofollow",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff"
    }
  });
}

async function serveAppcast(method: string, bucket: R2Bucket): Promise<Response> {
  if (method === "HEAD") {
    const head = await bucket.head("appcast.xml");
    if (!head) return notFound();
    return new Response(null, {
      status: 200,
      headers: {
        "Content-Type": "application/xml; charset=utf-8",
        "Content-Length": String(head.size),
        "ETag": head.httpEtag,
        "Cache-Control": "no-store",
        "X-Robots-Tag": "noindex, nofollow",
        "Referrer-Policy": "no-referrer",
        "X-Content-Type-Options": "nosniff"
      }
    });
  }

  const obj = await bucket.get("appcast.xml");
  if (!obj) return notFound();
  return new Response(obj.body, {
    status: 200,
    headers: {
      "Content-Type": "application/xml; charset=utf-8",
      "Content-Length": String(obj.size),
      "ETag": obj.httpEtag,
      "Cache-Control": "no-store",
      "X-Robots-Tag": "noindex, nofollow",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff"
    }
  });
}

async function serveReleaseObject(
  request: Request,
  bucket: R2Bucket,
  filename: string
): Promise<Response> {
  const ctype = contentTypeForRelease(filename);
  const cacheControl = filename.endsWith(".dmg") ? "private, no-cache" : "private, max-age=3600";

  if (request.method === "HEAD") {
    const head = await bucket.head(filename);
    if (!head) return notFound();
    return new Response(null, {
      status: 200,
      headers: {
        "Content-Type": ctype,
        "Content-Length": String(head.size),
        "Content-Disposition": `attachment; filename="${filename}"`,
        "Accept-Ranges": "bytes",
        "ETag": head.httpEtag,
        "Cache-Control": cacheControl,
        "X-Robots-Tag": "noindex, nofollow",
        "Referrer-Policy": "no-referrer",
        "X-Content-Type-Options": "nosniff"
      }
    });
  }

  const hasRangeHeader = request.headers.has("range");
  let object: R2ObjectBody | null;
  try {
    object = await bucket.get(filename, {
      range: hasRangeHeader ? request.headers : undefined
    });
  } catch {
    const head = await bucket.head(filename);
    const total = head ? String(head.size) : "*";
    return new Response(null, {
      status: 416,
      headers: {
        "Content-Range": `bytes */${total}`,
        "Cache-Control": "no-store",
        "X-Robots-Tag": "noindex, nofollow",
        "Referrer-Policy": "no-referrer"
      }
    });
  }
  if (!object) return notFound();

  const headers = new Headers();
  object.writeHttpMetadata(headers);
  headers.set("Content-Type", ctype);
  headers.set("Content-Disposition", `attachment; filename="${filename}"`);
  headers.set("Accept-Ranges", "bytes");
  headers.set("Cache-Control", cacheControl);
  headers.set("X-Robots-Tag", "noindex, nofollow");
  headers.set("Referrer-Policy", "no-referrer");
  headers.set("X-Content-Type-Options", "nosniff");
  headers.set("ETag", object.httpEtag);

  if (hasRangeHeader && object.range) {
    const resolved = resolveR2Range(object.range, object.size);
    if (!resolved) {
      return new Response(null, {
        status: 416,
        headers: {
          "Content-Range": `bytes */${object.size}`,
          "Cache-Control": "no-store",
          "X-Robots-Tag": "noindex, nofollow",
          "Referrer-Policy": "no-referrer"
        }
      });
    }
    headers.set(
      "Content-Range",
      `bytes ${resolved.offset}-${resolved.offset + resolved.length - 1}/${object.size}`
    );
    headers.set("Content-Length", String(resolved.length));
    return new Response(object.body, { status: 206, headers });
  }

  headers.set("Content-Length", String(object.size));
  return new Response(object.body, { status: 200, headers });
}

export async function handleRequest(request: Request, env: Env): Promise<Response> {
  const url = new URL(request.url);
  const method = request.method.toUpperCase();

  try {
    if (method === "GET" && url.pathname === "/health") {
      return json({ ok: true, service: "varcont-sparkle-updates" }, 200);
    }

    if (method !== "GET" && method !== "HEAD") {
      return new Response("Method Not Allowed", {
        status: 405,
        headers: { Allow: "GET, HEAD", "Cache-Control": "no-store" }
      });
    }

    // Never log raw URL paths containing the secret token.
    const parts = url.pathname.split("/").filter(Boolean);
    if (parts[0] === "friends" && parts.length >= 3) {
      const providedToken = parts[1];
      const authorized = await verifySecretToken(providedToken, env.FRIENDS_FEED_TOKEN);
      if (!authorized) {
        console.log(JSON.stringify({ message: "unauthorized friends feed request", route: parts[2] }));
        return notFound();
      }

      if (parts.length === 3 && parts[2] === "appcast.xml") {
        console.log(JSON.stringify({ message: "serve friends appcast", method }));
        return await serveAppcast(method, env.FRIENDS_BUCKET);
      }

      if (parts.length === 4 && parts[2] === "releases") {
        const rawName = parts[3];
        let filename: string;
        try {
          filename = decodeURIComponent(rawName);
        } catch {
          return notFound();
        }
        if (!isValidReleaseFilename(filename)) {
          console.log(JSON.stringify({ message: "rejected release filename" }));
          return notFound();
        }
        console.log(JSON.stringify({ message: "serve friends release", method, filename }));
        return await serveReleaseObject(request, env.FRIENDS_BUCKET, filename);
      }
    }

    return notFound();
  } catch (err) {
    console.error(
      JSON.stringify({
        message: "sparkle worker error",
        error: err instanceof Error ? err.message : String(err)
      })
    );
    return json({ error: "internal_error" }, 500);
  }
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    return handleRequest(request, env);
  }
} satisfies ExportedHandler<Env>;
