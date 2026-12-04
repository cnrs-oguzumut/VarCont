import {
  createDownloadToken,
  createUnsubscribeToken,
  generateLicenseKey,
  isValidHardwareHash,
  normalizeLicenseKey,
  signActivationCertificate,
  verifyBearerSecret,
  verifyDownloadToken,
  verifyStripeWebhookSignature,
  verifyUnsubscribeToken
} from "./crypto";
import {
  renderBuyUnavailablePage,
  renderRedownloadPage,
  renderSuccessPage,
  renderUnsubscribePage
} from "./pages";

interface WorkerEnv extends Env {
  STRIPE_WEBHOOK_SECRET?: string;
  RESEND_API_KEY?: string;
  ADMIN_SECRET?: string;
}

interface LicenseRow {
  license_key: string;
  stripe_session_id: string;
  stripe_payment_intent_id: string | null;
  email: string;
  max_seats: number;
  revoked: number;
  created_at: string;
}

const ORDER_LOOKUP_TTL_MS = 24 * 60 * 60 * 1000;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      "X-Robots-Tag": "noindex, nofollow",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
      "X-Frame-Options": "DENY"
    }
  });
}

function html(body: string, status = 200): Response {
  return new Response(body, {
    status,
    headers: {
      "Content-Type": "text/html; charset=utf-8",
      "Cache-Control": "no-store",
      "X-Robots-Tag": "noindex, nofollow",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
      "X-Frame-Options": "DENY"
    }
  });
}

function logEvent(event: string, data: Record<string, unknown>): void {
  console.log(JSON.stringify({ ts: new Date().toISOString(), event, ...data }));
}

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

export default {
  async fetch(request: Request, env: WorkerEnv, ctx: ExecutionContext): Promise<Response> {
    const url = new URL(request.url);
    const path = url.pathname;

    if (request.method === "GET" && path === "/health") {
      return json({ ok: true, service: "varcont-license" });
    }

    if (request.method === "GET" && path === "/buy") {
      const buyUrl = String(env.STRIPE_BUY_URL ?? "").trim();
      if (/^https:\/\/[^\s]+$/.test(buyUrl)) {
        return Response.redirect(buyUrl, 302);
      }
      return html(renderBuyUnavailablePage(), 503);
    }

    if ((request.method === "GET" || request.method === "HEAD") && path === "/trial") {
      return streamDmgFromR2(request, env, "public, max-age=300");
    }

    if (request.method === "POST" && path === "/webhook/stripe") {
      return handleStripeWebhook(request, env, ctx);
    }

    if (request.method === "GET" && path === "/success") {
      const sessionId = url.searchParams.get("session_id") ?? "";
      return html(renderSuccessPage(sessionId));
    }

    if (request.method === "GET" && path === "/api/order") {
      return handleOrderLookup(url, env);
    }

    if ((request.method === "GET" || request.method === "HEAD") && path === "/download") {
      return handleDownload(request, url, env);
    }

    if (request.method === "GET" && path === "/redownload") {
      return html(renderRedownloadPage());
    }

    if (request.method === "POST" && path === "/redownload") {
      return handleRedownloadPost(request, url, env);
    }

    if (request.method === "POST" && path === "/v1/activate") {
      return handleActivate(request, env);
    }

    if (request.method === "POST" && path === "/v1/deactivate") {
      return handleDeactivate(request, env);
    }

    if (request.method === "GET" && path === "/unsubscribe") {
      return handleUnsubscribeGet(url, env);
    }

    if (request.method === "POST" && path === "/unsubscribe") {
      return handleUnsubscribePost(request, url, env);
    }

    if (request.method === "POST" && path === "/admin/notify-release") {
      return handleNotifyRelease(request, url, env);
    }

    return json({ error: "not_found" }, 404);
  }
} satisfies ExportedHandler<WorkerEnv>;

function resolveR2Range(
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

async function streamDmgFromR2(
  request: Request,
  env: WorkerEnv,
  cacheControl: string
): Promise<Response> {
  if (request.method === "HEAD") {
    const head = await env.DMG_BUCKET.head(env.DMG_OBJECT_KEY);
    if (!head) return json({ error: "dmg_not_found" }, 404);
    return new Response(null, {
      status: 200,
      headers: {
        "Content-Type": "application/x-apple-diskimage",
        "Content-Length": String(head.size),
        "Accept-Ranges": "bytes",
        "Content-Disposition": `attachment; filename="${env.DMG_DOWNLOAD_FILENAME}"`,
        "Cache-Control": cacheControl,
        "X-Robots-Tag": "noindex, nofollow",
        "X-Content-Type-Options": "nosniff"
      }
    });
  }

  const hasRangeHeader = request.headers.has("range");
  let object: R2ObjectBody | null;
  try {
    object = await env.DMG_BUCKET.get(env.DMG_OBJECT_KEY, {
      range: hasRangeHeader ? request.headers : undefined
    });
  } catch {
    const head = await env.DMG_BUCKET.head(env.DMG_OBJECT_KEY);
    const total = head ? String(head.size) : "*";
    return new Response(null, {
      status: 416,
      headers: {
        "Content-Range": `bytes */${total}`,
        "Cache-Control": "no-store"
      }
    });
  }
  if (!object) {
    return json({ error: "dmg_not_found" }, 404);
  }

  const headers = new Headers();
  object.writeHttpMetadata(headers);
  headers.set("Content-Type", "application/x-apple-diskimage");
  headers.set("Accept-Ranges", "bytes");
  headers.set("Content-Disposition", `attachment; filename="${env.DMG_DOWNLOAD_FILENAME}"`);
  headers.set("Cache-Control", cacheControl);
  headers.set("X-Robots-Tag", "noindex, nofollow");
  headers.set("X-Content-Type-Options", "nosniff");
  headers.set("ETag", object.httpEtag);

  if (hasRangeHeader && object.range) {
    const resolved = resolveR2Range(object.range, object.size);
    if (!resolved) {
      return new Response(null, {
        status: 416,
        headers: {
          "Content-Range": `bytes */${object.size}`,
          "Cache-Control": "no-store"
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

async function handleStripeWebhook(
  request: Request,
  env: WorkerEnv,
  ctx: ExecutionContext
): Promise<Response> {
  if (!env.STRIPE_WEBHOOK_SECRET) {
    return json({ error: "stripe_webhook_not_configured" }, 503);
  }

  const rawBody = await request.text();
  const sig = request.headers.get("stripe-signature");
  const valid = await verifyStripeWebhookSignature(rawBody, sig, env.STRIPE_WEBHOOK_SECRET);
  if (!valid) {
    logEvent("stripe_webhook_invalid_sig", {});
    return json({ error: "invalid_signature" }, 400);
  }

  let event: {
    id?: string;
    type?: string;
    data?: { object?: Record<string, unknown> };
  };
  try {
    event = JSON.parse(rawBody);
  } catch {
    return json({ error: "invalid_json" }, 400);
  }

  if (event.type === "checkout.session.completed") {
    const expectedPaymentLinkId = String(env.STRIPE_PAYMENT_LINK_ID ?? "").trim();
    if (!expectedPaymentLinkId) {
      // Fail closed so checkouts from sibling products sharing this Stripe account never mint VarCont keys.
      logEvent("stripe_payment_link_not_configured", {});
      return json({ error: "stripe_payment_link_not_configured" }, 503);
    }

    const session = event.data?.object ?? {};
    const sessionId = String(session.id ?? "");
    const paymentStatus = String(session.payment_status ?? "");
    if (!sessionId || paymentStatus !== "paid") {
      logEvent("stripe_checkout_ignored", { sessionId, paymentStatus });
      return json({ received: true, ignored: true });
    }

    const paymentLinkId = session.payment_link ? String(session.payment_link) : "";
    if (paymentLinkId !== expectedPaymentLinkId) {
      logEvent("stripe_checkout_other_product_ignored", { sessionId, paymentLinkId });
      return json({ received: true, ignored: true, reason: "payment_link_mismatch" });
    }

    const customerDetails = (session.customer_details as Record<string, unknown> | undefined) ?? {};
    const email = String(customerDetails.email ?? session.customer_email ?? "")
      .trim()
      .toLowerCase();
    const paymentIntentId = session.payment_intent ? String(session.payment_intent) : null;
    const maxSeats = Math.max(1, parseInt(env.DEFAULT_MAX_SEATS || "2", 10) || 2);
    const licenseKey = generateLicenseKey();
    const createdAt = new Date().toISOString();

    const insertResult = await env.DB.prepare(
      "INSERT OR IGNORE INTO licenses (license_key, stripe_session_id, stripe_payment_intent_id, email, max_seats, revoked, created_at) VALUES (?, ?, ?, ?, ?, 0, ?)"
    )
      .bind(licenseKey, sessionId, paymentIntentId, email, maxSeats, createdAt)
      .run();

    if ((insertResult.meta?.changes ?? 0) === 0) {
      logEvent("stripe_checkout_duplicate", { sessionId });
      return json({ received: true, duplicate: true });
    }

    logEvent("license_issued", { sessionId, maxSeats, hasEmail: Boolean(email) });

    if (env.RESEND_API_KEY && email) {
      ctx.waitUntil(sendLicenseEmail(env.RESEND_API_KEY, email, licenseKey, maxSeats));
    }

    return json({ received: true });
  }

  if (event.type === "charge.refunded") {
    const charge = event.data?.object ?? {};
    const paymentIntentId = charge.payment_intent ? String(charge.payment_intent) : "";
    const fullyRefunded = Boolean(charge.refunded);
    if (paymentIntentId && fullyRefunded) {
      await env.DB.prepare(
        "UPDATE licenses SET revoked = 1 WHERE stripe_payment_intent_id = ?"
      )
        .bind(paymentIntentId)
        .run();
      logEvent("license_revoked_refund", { paymentIntentId });
    }
    return json({ received: true });
  }

  return json({ received: true });
}

async function handleOrderLookup(url: URL, env: WorkerEnv): Promise<Response> {
  const sessionId = (url.searchParams.get("session_id") ?? "").trim();
  if (!/^cs_[a-zA-Z0-9_]+$/.test(sessionId)) {
    return json({ error: "Invalid Stripe session_id." }, 400);
  }

  const row = await env.DB.prepare(
    "SELECT license_key, email, max_seats, revoked, created_at FROM licenses WHERE stripe_session_id = ?"
  )
    .bind(sessionId)
    .first<Pick<LicenseRow, "license_key" | "email" | "max_seats" | "revoked" | "created_at">>();

  if (!row) {
    return json({ status: "pending" }, 202);
  }
  if (row.revoked === 1) {
    return json({ status: "revoked", error: "This order was refunded and is no longer active." }, 403);
  }

  const createdMs = Date.parse(row.created_at);
  if (Number.isFinite(createdMs) && Date.now() - createdMs > ORDER_LOOKUP_TTL_MS) {
    return json(
      {
        status: "expired",
        error: "This checkout confirmation link has expired. Use the Re-download page with your email and license key."
      },
      410
    );
  }

  const token = await createDownloadToken(row.license_key, env.DOWNLOAD_HMAC_SECRET, 900);
  const downloadUrl = `${url.origin}/download?token=${encodeURIComponent(token)}`;
  return json({
    status: "ready",
    licenseKey: row.license_key,
    email: row.email,
    maxSeats: row.max_seats,
    downloadUrl
  });
}

async function handleDownload(request: Request, url: URL, env: WorkerEnv): Promise<Response> {
  const token = (url.searchParams.get("token") ?? "").trim();
  const payload = await verifyDownloadToken(token, env.DOWNLOAD_HMAC_SECRET);
  if (!payload) {
    return json({ error: "download_link_expired_or_invalid" }, 403);
  }

  const row = await env.DB.prepare(
    "SELECT license_key, revoked FROM licenses WHERE license_key = ?"
  )
    .bind(payload.key)
    .first<Pick<LicenseRow, "license_key" | "revoked">>();

  if (!row || row.revoked === 1) {
    return json({ error: "license_inactive" }, 403);
  }

  return streamDmgFromR2(request, env, "no-store");
}

async function handleRedownloadPost(request: Request, url: URL, env: WorkerEnv): Promise<Response> {
  let form: FormData;
  try {
    form = await request.formData();
  } catch {
    return html(renderRedownloadPage({ error: "Invalid form submission. Please try again." }), 400);
  }

  const email = String(form.get("email") ?? "").trim().toLowerCase();
  const licenseKey = normalizeLicenseKey(String(form.get("licenseKey") ?? ""));

  if (!email || !licenseKey) {
    return html(renderRedownloadPage({ error: "Please enter both your email and license key.", email, licenseKey }), 400);
  }

  const row = await env.DB.prepare(
    "SELECT license_key, email, revoked FROM licenses WHERE license_key = ? AND lower(email) = ?"
  )
    .bind(licenseKey, email)
    .first<Pick<LicenseRow, "license_key" | "email" | "revoked">>();

  if (!row || row.revoked === 1) {
    return html(
      renderRedownloadPage({
        error: "No active license matched that email and key.",
        email,
        licenseKey
      }),
      404
    );
  }

  const token = await createDownloadToken(row.license_key, env.DOWNLOAD_HMAC_SECRET, 900);
  const downloadUrl = `${url.origin}/download?token=${encodeURIComponent(token)}`;
  return html(
    renderRedownloadPage({
      licenseKey: row.license_key,
      email: row.email,
      downloadUrl
    })
  );
}

async function handleActivate(request: Request, env: WorkerEnv): Promise<Response> {
  let body: { licenseKey?: string; hardwareHash?: string; deviceLabel?: string };
  try {
    body = await request.json();
  } catch {
    return json({ error: "invalid_json", message: "Invalid request payload." }, 400);
  }

  const licenseKey = normalizeLicenseKey(String(body.licenseKey ?? ""));
  const hardwareHash = String(body.hardwareHash ?? "").trim().toLowerCase();
  const deviceLabel = String(body.deviceLabel ?? "").trim().slice(0, 64);

  if (!licenseKey || !isValidHardwareHash(hardwareHash)) {
    return json({ error: "invalid_request", message: "License key and valid hardware hash are required." }, 400);
  }

  const license = await env.DB.prepare(
    "SELECT license_key, email, max_seats, revoked FROM licenses WHERE license_key = ?"
  )
    .bind(licenseKey)
    .first<Pick<LicenseRow, "license_key" | "email" | "max_seats" | "revoked">>();

  if (!license) {
    return json({ error: "invalid_license", message: "License key not found. Check for typos and try again." }, 404);
  }
  if (license.revoked === 1) {
    return json({ error: "license_revoked", message: "This license has been revoked or refunded." }, 403);
  }

  const now = new Date().toISOString();
  const existing = await env.DB.prepare(
    "SELECT id FROM activations WHERE license_key = ? AND hardware_hash = ?"
  )
    .bind(licenseKey, hardwareHash)
    .first<{ id: number }>();

  if (existing) {
    await env.DB.prepare(
      "UPDATE activations SET last_seen_at = ?, device_label = COALESCE(NULLIF(?, ''), device_label) WHERE id = ?"
    )
      .bind(now, deviceLabel, existing.id)
      .run();
  } else {
    const insert = await env.DB.prepare(
      `INSERT OR IGNORE INTO activations (license_key, hardware_hash, device_label, activated_at, last_seen_at)
       SELECT ?, ?, ?, ?, ?
       WHERE (SELECT COUNT(*) FROM activations WHERE license_key = ?) < ?`
    )
      .bind(licenseKey, hardwareHash, deviceLabel, now, now, licenseKey, license.max_seats)
      .run();

    if ((insert.meta?.changes ?? 0) === 0) {
      // Re-check in case a concurrent activation from this same Mac just succeeded
      const racedExisting = await env.DB.prepare(
        "SELECT id FROM activations WHERE license_key = ? AND hardware_hash = ?"
      )
        .bind(licenseKey, hardwareHash)
        .first<{ id: number }>();

      if (racedExisting) {
        await env.DB.prepare(
          "UPDATE activations SET last_seen_at = ?, device_label = COALESCE(NULLIF(?, ''), device_label) WHERE id = ?"
        )
          .bind(now, deviceLabel, racedExisting.id)
          .run();
      } else {
        const countRow = await env.DB.prepare(
          "SELECT COUNT(*) AS cnt FROM activations WHERE license_key = ?"
        )
          .bind(licenseKey)
          .first<{ cnt: number }>();
        const seatsUsed = countRow?.cnt ?? license.max_seats;
        logEvent("activation_seat_limit", { seatsUsed, maxSeats: license.max_seats });
        return json(
          {
            error: "seat_limit_reached",
            message: `This license is already active on ${seatsUsed} of ${license.max_seats} Macs. Deactivate VarCont on another Mac first.`,
            seatsUsed,
            maxSeats: license.max_seats
          },
          403
        );
      }
    }
  }

  const countAfter = await env.DB.prepare(
    "SELECT COUNT(*) AS cnt FROM activations WHERE license_key = ?"
  )
    .bind(licenseKey)
    .first<{ cnt: number }>();
  const seatsUsed = countAfter?.cnt ?? 1;

  const certificate = await signActivationCertificate(
    {
      v: 1,
      licenseKey,
      email: license.email,
      hardwareHash,
      maxSeats: license.max_seats,
      seatsUsed,
      issuedAt: Math.floor(Date.now() / 1000)
    },
    env.LICENSE_SIGNING_PRIVATE_KEY
  );

  logEvent("activation_succeeded", { seatsUsed, maxSeats: license.max_seats });
  return json({
    certificate,
    email: license.email,
    seatsUsed,
    maxSeats: license.max_seats
  });
}

async function handleDeactivate(request: Request, env: WorkerEnv): Promise<Response> {
  let body: { licenseKey?: string; hardwareHash?: string };
  try {
    body = await request.json();
  } catch {
    return json({ error: "invalid_json", message: "Invalid request payload." }, 400);
  }

  const licenseKey = normalizeLicenseKey(String(body.licenseKey ?? ""));
  const hardwareHash = String(body.hardwareHash ?? "").trim().toLowerCase();
  if (!licenseKey || !isValidHardwareHash(hardwareHash)) {
    return json({ error: "invalid_request", message: "License key and valid hardware hash are required." }, 400);
  }

  await env.DB.prepare(
    "DELETE FROM activations WHERE license_key = ? AND hardware_hash = ?"
  )
    .bind(licenseKey, hardwareHash)
    .run();

  const license = await env.DB.prepare(
    "SELECT max_seats FROM licenses WHERE license_key = ?"
  )
    .bind(licenseKey)
    .first<{ max_seats: number }>();

  const countAfter = await env.DB.prepare(
    "SELECT COUNT(*) AS cnt FROM activations WHERE license_key = ?"
  )
    .bind(licenseKey)
    .first<{ cnt: number }>();

  logEvent("deactivation_succeeded", { seatsUsed: countAfter?.cnt ?? 0 });
  return json({
    deactivated: true,
    seatsUsed: countAfter?.cnt ?? 0,
    maxSeats: license?.max_seats ?? 2
  });
}

async function sendLicenseEmail(
  resendApiKey: string,
  toEmail: string,
  licenseKey: string,
  maxSeats: number
): Promise<void> {
  try {
    const res = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${resendApiKey}`,
        "Content-Type": "application/json",
        "Idempotency-Key": `varcont-license-${licenseKey}`
      },
      body: JSON.stringify({
        from: "VarCont <noreply@siliconsuite.app>",
        to: [toEmail],
        subject: "Your VarCont Direct License Key",
        text: [
          "Thank you for purchasing VarCont — PDE Bifurcation Lab for Mac!",
          "",
          `Your License Key (${maxSeats} Macs): ${licenseKey}`,
          "",
          "To re-download VarCont anytime:",
          "https://varcont-license.siliconsuite.app/redownload",
          "",
          "Support: ou.salman@icloud.com"
        ].join("\n")
      })
    });
    if (!res.ok) {
      console.error(JSON.stringify({ event: "resend_failed", status: res.status }));
    }
  } catch (err) {
    console.error(JSON.stringify({ event: "resend_error", message: String(err) }));
  }
}

interface ResendEmailPayload {
  from: string;
  to: string[];
  subject: string;
  text: string;
  headers: Record<string, string>;
}

function buildReleaseEmailPayload(params: {
  origin: string;
  toEmail: string;
  licenseKey: string;
  version: string;
  summary: string;
  unsubscribeToken: string;
}): ResendEmailPayload {
  const unsubscribeUrl = `${params.origin}/unsubscribe?token=${encodeURIComponent(params.unsubscribeToken)}`;
  const lines = [
    `VarCont ${params.version} for Mac is now available!`,
    ""
  ];
  if (params.summary) {
    lines.push("What's new:", params.summary, "");
  }
  lines.push(
    "Your existing VarCont direct license key unlocks this update automatically:",
    params.licenseKey,
    "",
    "Download the latest version anytime using your purchase email and license key:",
    `${params.origin}/redownload`,
    "",
    "When replacing VarCont.app in Applications, your Mac stays activated automatically.",
    "",
    "Support: ou.salman@icloud.com",
    `Unsubscribe from release updates: ${unsubscribeUrl}`
  );

  return {
    from: "VarCont <noreply@siliconsuite.app>",
    to: [params.toEmail],
    subject: `VarCont ${params.version} for Mac is ready`,
    text: lines.join("\n"),
    headers: {
      "List-Unsubscribe": `<${unsubscribeUrl}>`,
      "List-Unsubscribe-Post": "List-Unsubscribe=One-Click"
    }
  };
}

async function handleUnsubscribeGet(url: URL, env: WorkerEnv): Promise<Response> {
  const token = url.searchParams.get("token") ?? "";
  const verified = await verifyUnsubscribeToken(token, env.DOWNLOAD_HMAC_SECRET);
  if (!verified) {
    return html(renderUnsubscribePage({ status: "error", message: "Invalid or corrupted unsubscribe link." }), 400);
  }

  const row = await env.DB.prepare("SELECT email FROM licenses WHERE license_key = ?")
    .bind(verified.key)
    .first<{ email: string }>();

  return html(renderUnsubscribePage({ status: "confirm", token, email: row?.email }));
}

async function handleUnsubscribePost(request: Request, url: URL, env: WorkerEnv): Promise<Response> {
  let token = url.searchParams.get("token") ?? "";
  if (!token) {
    try {
      const form = await request.formData();
      token = String(form.get("token") ?? "");
    } catch {
      token = "";
    }
  }

  const verified = await verifyUnsubscribeToken(token, env.DOWNLOAD_HMAC_SECRET);
  if (!verified) {
    return html(renderUnsubscribePage({ status: "error", message: "Invalid or corrupted unsubscribe link." }), 400);
  }

  await env.DB.prepare("UPDATE licenses SET marketing_opt_out = 1 WHERE license_key = ?")
    .bind(verified.key)
    .run();

  logEvent("marketing_opt_out", { keySuffix: verified.key.slice(-4) });
  return html(renderUnsubscribePage({ status: "done" }));
}

async function postResendBatchWithRetry(
  resendApiKey: string,
  emails: ResendEmailPayload[],
  idempotencyKey: string
): Promise<Response> {
  const maxAttempts = 3;
  for (let attempt = 1; attempt <= maxAttempts; attempt++) {
    const res = await fetch("https://api.resend.com/emails/batch", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${resendApiKey}`,
        "Content-Type": "application/json",
        "Idempotency-Key": idempotencyKey,
        "x-batch-validation": "permissive"
      },
      body: JSON.stringify(emails)
    });
    if (res.status !== 429 || attempt === maxAttempts) {
      return res;
    }
    const retryAfterSec = Number(res.headers.get("retry-after") ?? "1");
    const delayMs = Math.min(5000, Math.max(600, (Number.isFinite(retryAfterSec) ? retryAfterSec : 1) * 1000));
    await sleep(delayMs);
  }
  throw new Error("unreachable");
}

async function handleNotifyRelease(request: Request, url: URL, env: WorkerEnv): Promise<Response> {
  if (!env.ADMIN_SECRET) {
    return json({ error: "admin_not_configured" }, 503);
  }
  const authorized = await verifyBearerSecret(request.headers.get("authorization"), env.ADMIN_SECRET);
  if (!authorized) {
    return json({ error: "unauthorized" }, 401);
  }

  let body: { version?: string; summary?: string; dryRun?: boolean; testEmail?: string };
  try {
    body = await request.json();
  } catch {
    return json({ error: "invalid_json" }, 400);
  }

  const version = String(body.version ?? "").trim();
  const summary = String(body.summary ?? "").trim();
  const dryRun = Boolean(body.dryRun);
  const testEmail = String(body.testEmail ?? "").trim().toLowerCase();

  if (!version || version.length > 32) {
    return json({ error: "invalid_version" }, 400);
  }

  if (testEmail) {
    if (!env.RESEND_API_KEY) {
      return json({ error: "resend_not_configured" }, 503);
    }
    const sampleToken = await createUnsubscribeToken("VCNT-TEST-0000-0000-0000", env.DOWNLOAD_HMAC_SECRET);
    const payload = buildReleaseEmailPayload({
      origin: url.origin,
      toEmail: testEmail,
      licenseKey: "VCNT-TEST-0000-0000-0000",
      version,
      summary,
      unsubscribeToken: sampleToken
    });
    const res = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${env.RESEND_API_KEY}`,
        "Content-Type": "application/json"
      },
      body: JSON.stringify(payload)
    });
    if (!res.ok) {
      const detail = await res.text();
      return json({ error: "resend_failed", status: res.status, detail }, 502);
    }
    const data = await res.json();
    logEvent("release_notify_test", { version, hasTestEmail: true });
    return json({ ok: true, mode: "test", version, testEmail, resend: data });
  }

  const { results: pendingRows } = await env.DB.prepare(
    `SELECT l.license_key, l.email
     FROM licenses l
     WHERE l.revoked = 0
       AND l.marketing_opt_out = 0
       AND trim(l.email) != ''
       AND NOT EXISTS (
         SELECT 1 FROM release_notifications rn
         WHERE rn.version = ? AND rn.license_key = l.license_key
       )
     ORDER BY l.created_at ASC
     LIMIT 500`
  )
    .bind(version)
    .all<{ license_key: string; email: string }>();

  const alreadySentRow = await env.DB.prepare(
    "SELECT COUNT(*) AS cnt FROM release_notifications WHERE version = ?"
  )
    .bind(version)
    .first<{ cnt: number }>();
  const alreadySentCount = alreadySentRow?.cnt ?? 0;

  if (dryRun) {
    return json({
      ok: true,
      mode: "dry_run",
      version,
      pendingCount: pendingRows.length,
      alreadySentCount
    });
  }

  if (!env.RESEND_API_KEY) {
    return json({ error: "resend_not_configured" }, 503);
  }
  if (pendingRows.length === 0) {
    return json({ ok: true, mode: "send", version, sentCount: 0, alreadySentCount, hasMore: false });
  }

  let sentCount = 0;
  let failedCount = 0;
  const now = new Date().toISOString();
  const batchSize = 100;

  for (let i = 0; i < pendingRows.length; i += batchSize) {
    const candidateChunk = pendingRows.slice(i, i + batchSize);

    // Atomically claim each row in D1 BEFORE calling Resend so concurrent calls cannot double-send.
    const claimResults = await env.DB.batch(
      candidateChunk.map((row) =>
        env.DB.prepare(
          "INSERT OR IGNORE INTO release_notifications (version, license_key, sent_at) VALUES (?, ?, ?)"
        ).bind(version, row.license_key, now)
      )
    );
    const claimedChunk = candidateChunk.filter((_, idx) => (claimResults[idx]?.meta?.changes ?? 0) > 0);
    if (claimedChunk.length === 0) {
      continue;
    }

    const emails: ResendEmailPayload[] = await Promise.all(
      claimedChunk.map(async (row) => {
        const unsubToken = await createUnsubscribeToken(row.license_key, env.DOWNLOAD_HMAC_SECRET);
        return buildReleaseEmailPayload({
          origin: url.origin,
          toEmail: row.email,
          licenseKey: row.license_key,
          version,
          summary,
          unsubscribeToken: unsubToken
        });
      })
    );

    const idempotencyKey = `varcont-rel-${version}-${claimedChunk[0].license_key}`;
    const res = await postResendBatchWithRetry(env.RESEND_API_KEY, emails, idempotencyKey);

    if (!res.ok) {
      // Release claimed rows on whole-batch failure so a future retry can deliver them.
      await env.DB.batch(
        claimedChunk.map((row) =>
          env.DB.prepare(
            "DELETE FROM release_notifications WHERE version = ? AND license_key = ?"
          ).bind(version, row.license_key)
        )
      );
      const detail = await res.text();
      logEvent("release_notify_batch_failed", { version, status: res.status, sentCount });
      return json(
        { error: "resend_batch_failed", status: res.status, detail, sentCount, failedCount, alreadySentCount },
        502
      );
    }

    // With x-batch-validation: permissive, Resend returns { data: [...], errors: [{ index, message }] }.
    // Keep failed indices claimed or log? Release only transient errors; log per-recipient validation failures
    // without blocking the queue.
    let batchErrors: Array<{ index?: number; message?: string }> = [];
    try {
      const parsed = (await res.json()) as { errors?: Array<{ index?: number; message?: string }> };
      if (Array.isArray(parsed.errors)) {
        batchErrors = parsed.errors;
      }
    } catch {
      // Non-JSON or empty errors array means all succeeded
    }

    failedCount += batchErrors.length;
    sentCount += Math.max(0, claimedChunk.length - batchErrors.length);

    if (i + batchSize < pendingRows.length) {
      // Respect Resend default 2 req/s rate limit across batches
      await sleep(600);
    }
  }

  logEvent("release_notify_sent", { version, sentCount, failedCount, alreadySentCount });
  return json({
    ok: true,
    mode: "send",
    version,
    sentCount,
    failedCount,
    alreadySentCount,
    hasMore: pendingRows.length === 500
  });
}
