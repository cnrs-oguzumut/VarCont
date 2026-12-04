function escapeHtml(text: string): string {
  return text
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function safeJsonForInlineScript(value: string): string {
  return JSON.stringify(value)
    .replace(/</g, "\\u003c")
    .replace(/>/g, "\\u003e")
    .replace(/&/g, "\\u0026")
    .replace(/\u2028/g, "\\u2028")
    .replace(/\u2029/g, "\\u2029");
}

const SHARED_STYLES = `
:root { --paper:#ffffff; --desk:#f7f8fb; --ink:#0f172a; --muted:#475569; --line:rgba(15,23,42,.12); --cobalt:#0d73c7; --cobalt-dark:#0a5899; --emerald:#0f9470; --tint:#eff6fc; }
* { box-sizing:border-box; }
body { margin:0; font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text","IBM Plex Sans",system-ui,sans-serif; color:var(--ink); background:linear-gradient(135deg,#eef4fa 0%,var(--desk) 55%,#eaf2f8 100%); min-height:100vh; line-height:1.6; }
.wrap { max-width:760px; margin:0 auto; padding:36px 20px 64px; }
.nav { display:flex; align-items:center; justify-content:space-between; margin-bottom:28px; }
.brand { display:flex; align-items:center; gap:10px; font-weight:700; font-size:1.1rem; color:var(--ink); text-decoration:none; letter-spacing:-.02em; }
.nav a { color:var(--cobalt); text-decoration:none; font-size:.9rem; font-weight:600; }
.card { background:var(--paper); border:1px solid var(--line); border-radius:16px; padding:28px; box-shadow:0 16px 36px rgba(15,23,42,.08); }
.eyebrow { font-family:ui-monospace,SFMono-Regular,Menlo,monospace; font-size:.74rem; font-weight:700; letter-spacing:.09em; text-transform:uppercase; color:var(--cobalt); margin:0 0 8px; }
h1 { font-family:Georgia,"Newsreader",serif; margin:0 0 10px; font-size:clamp(1.65rem,3vw,2.15rem); letter-spacing:-.025em; line-height:1.18; }
p { color:var(--muted); margin:0 0 14px; }
.key-box { display:flex; flex-wrap:wrap; align-items:center; justify-content:space-between; gap:12px; background:var(--tint); border:1px solid rgba(13,115,199,.22); border-radius:12px; padding:14px 16px; margin:18px 0; }
.key-code { font-family:ui-monospace,SFMono-Regular,Menlo,monospace; font-size:1.12rem; font-weight:700; color:var(--ink); letter-spacing:.03em; word-break:break-all; }
.btn { display:inline-flex; align-items:center; justify-content:center; padding:10px 18px; border-radius:10px; font-size:.92rem; font-weight:600; border:1px solid var(--line); background:var(--paper); color:var(--ink); text-decoration:none; cursor:pointer; }
.btn.primary { background:linear-gradient(135deg,var(--cobalt),var(--cobalt-dark)); color:#ffffff; border-color:var(--cobalt-dark); box-shadow:0 8px 20px rgba(13,115,199,.25); }
.btn:hover { filter:brightness(.96); }
.actions { display:flex; flex-wrap:wrap; gap:10px; margin-top:16px; }
.steps { margin:20px 0 0; padding:18px 0 0 18px; border-top:1px solid var(--line); color:var(--muted); font-size:.9rem; }
.steps li+li { margin-top:8px; }
.field { width:100%; padding:11px 13px; border:1px solid var(--line); border-radius:10px; font:inherit; margin-top:6px; margin-bottom:14px; background:#fff; color:var(--ink); }
label { display:block; font-size:.86rem; font-weight:600; color:var(--ink); }
.err { background:#fef2f2; color:#991b1b; border:1px solid #fecaca; border-radius:10px; padding:11px 14px; font-size:.88rem; margin-bottom:14px; }
.muted { font-size:.82rem; color:var(--muted); }
`;

export function renderSuccessPage(sessionId: string): string {
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8"/>
<meta name="viewport" content="width=device-width, initial-scale=1.0"/>
<meta name="robots" content="noindex, nofollow"/>
<title>Your VarCont License & Download</title>
<style>${SHARED_STYLES}</style>
</head>
<body>
<div class="wrap">
  <div class="nav">
    <a class="brand" href="https://siliconsuite.app/VarCont/">VarCont</a>
    <a href="/redownload">Lost your download link?</a>
  </div>
  <div class="card">
    <p class="eyebrow">VarCont Direct License</p>
    <h1 id="headline">Confirming your payment with Stripe…</h1>
    <p id="subtitle">This usually takes 1–2 seconds. Keep this page open until your license key appears.</p>
    <div id="ready-box" style="display:none">
      <div class="key-box">
        <div>
          <div class="muted" id="seats-label">Your License Key</div>
          <div class="key-code" id="license-key"></div>
        </div>
        <button class="btn" id="copy-btn" type="button">Copy Key</button>
      </div>
      <div class="actions">
        <a class="btn primary" id="download-link" href="#">Download VarCont (.dmg)</a>
        <a class="btn" href="https://siliconsuite.app/VarCont/">Back to VarCont</a>
      </div>
      <p class="muted" id="email-note" style="margin-top:12px"></p>
      <ol class="steps">
        <li>Save your license key above (you can activate VarCont on up to <strong id="seats-count">2</strong> Macs, or deactivate one anytime to transfer).</li>
        <li>Open the downloaded <code>.dmg</code> and drag <strong>VarCont.app</strong> into <strong>Applications</strong>.</li>
        <li>Open <strong>VarCont</strong>, click <strong>License…</strong> (or <strong>Activate</strong> in the sidebar footer), paste your <code>VCNT-…</code> key, and click <strong>Activate</strong>. Once activated, VarCont runs 100% offline.</li>
      </ol>
    </div>
    <div id="error-box" class="err" style="display:none"></div>
  </div>
</div>
<script>
(function() {
  var sessionId = ${safeJsonForInlineScript(sessionId)};
  var attempts = 0;
  var maxAttempts = 20;

  function showError(msg) {
    document.getElementById("headline").textContent = "Couldn’t confirm checkout";
    document.getElementById("subtitle").textContent = "If Stripe just charged you, use the Re-download page or email ou.salman@icloud.com with your Stripe receipt.";
    var box = document.getElementById("error-box");
    box.textContent = msg;
    box.style.display = "block";
  }

  function poll() {
    attempts++;
    fetch("/api/order?session_id=" + encodeURIComponent(sessionId))
      .then(function(r) { return r.json().then(function(d) { return { status: r.status, data: d }; }); })
      .then(function(res) {
        if (res.status === 200 && res.data.status === "ready") {
          document.getElementById("headline").textContent = "Thank you — your license is ready.";
          document.getElementById("subtitle").textContent = "Your signed download link is valid for 15 minutes. You can generate a new one anytime from the Re-download page.";
          document.getElementById("license-key").textContent = res.data.licenseKey;
          document.getElementById("download-link").href = res.data.downloadUrl;
          if (res.data.maxSeats) {
            document.getElementById("seats-label").textContent = "Your " + res.data.maxSeats + "-Mac License Key";
            document.getElementById("seats-count").textContent = String(res.data.maxSeats);
          }
          if (res.data.email) {
            document.getElementById("email-note").textContent = "Licensed email: " + res.data.email + " (" + res.data.maxSeats + " Mac seats included)";
          }
          document.getElementById("ready-box").style.display = "block";
          document.getElementById("copy-btn").addEventListener("click", function() {
            navigator.clipboard.writeText(res.data.licenseKey).then(function() {
              document.getElementById("copy-btn").textContent = "Copied!";
            });
          });
          return;
        }
        if (res.status === 202 && attempts < maxAttempts) {
          setTimeout(poll, 1200);
          return;
        }
        showError(res.data.error || "Payment confirmation timed out. Please refresh in a moment.");
      })
      .catch(function() {
        if (attempts < maxAttempts) setTimeout(poll, 1500);
        else showError("Network error while confirming order.");
      });
  }

  if (!sessionId) {
    showError("Missing Stripe checkout session_id in URL.");
  } else {
    poll();
  }
})();
</script>
</body>
</html>`;
}

export function renderRedownloadPage(opts?: {
  error?: string;
  licenseKey?: string;
  downloadUrl?: string;
  email?: string;
}): string {
  const errHtml = opts?.error ? `<div class="err">${escapeHtml(opts.error)}</div>` : "";
  const resultHtml = opts?.downloadUrl
    ? `<div class="key-box">
         <div>
           <div class="muted">Active License (${escapeHtml(opts.email || "")})</div>
           <div class="key-code">${escapeHtml(opts.licenseKey || "")}</div>
         </div>
         <a class="btn primary" href="${escapeHtml(opts.downloadUrl)}">Download VarCont (.dmg)</a>
       </div>
       <p class="muted">This download link expires in 15 minutes.</p>`
    : "";

  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8"/>
<meta name="viewport" content="width=device-width, initial-scale=1.0"/>
<meta name="robots" content="noindex, nofollow"/>
<title>Re-download VarCont</title>
<style>${SHARED_STYLES}</style>
</head>
<body>
<div class="wrap">
  <div class="nav">
    <a class="brand" href="https://siliconsuite.app/VarCont/">VarCont</a>
    <a href="mailto:ou.salman@icloud.com">Support</a>
  </div>
  <div class="card">
    <p class="eyebrow">Customer Portal</p>
    <h1>Download VarCont again</h1>
    <p>Enter the email address from your Stripe purchase and your license key to generate a fresh signed download link for the latest macOS release.</p>
    ${errHtml}
    ${resultHtml}
    <form method="POST" action="/redownload">
      <label for="email">Purchase Email</label>
      <input class="field" id="email" name="email" type="email" required placeholder="you@example.com" value="${escapeHtml(opts?.email || "")}"/>
      <label for="licenseKey">License Key</label>
      <input class="field" id="licenseKey" name="licenseKey" type="text" required placeholder="VCNT-XXXX-XXXX-XXXX-XXXX" value="${escapeHtml(opts?.licenseKey || "")}"/>
      <button class="btn primary" type="submit">Get Download Link</button>
    </form>
  </div>
</div>
</body>
</html>`;
}

export function renderBuyUnavailablePage(): string {
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8"/>
<meta name="viewport" content="width=device-width, initial-scale=1.0"/>
<meta name="robots" content="noindex, nofollow"/>
<title>Buy VarCont Direct License</title>
<style>${SHARED_STYLES}</style>
</head>
<body>
<div class="wrap">
  <div class="nav">
    <a class="brand" href="https://siliconsuite.app/VarCont/">VarCont</a>
    <a href="/redownload">Re-download Portal</a>
  </div>
  <div class="card">
    <p class="eyebrow">Direct Distribution</p>
    <h1>Direct checkout is opening shortly</h1>
    <p>Stripe checkout for the \$9.99 2-Mac direct license is being finalized. In the meantime, you can download the signed, notarized macOS disk image with 5 free continuation runs included.</p>
    <div class="actions">
      <a class="btn primary" href="/trial">Download Free Trial (.dmg)</a>
      <a class="btn" href="mailto:ou.salman@icloud.com?subject=VarCont%20Direct%20License">Contact Support</a>
      <a class="btn" href="https://siliconsuite.app/VarCont/">Back to VarCont</a>
    </div>
  </div>
</div>
</body>
</html>`;
}

export function renderUnsubscribePage(opts: {
  status: "confirm" | "done" | "error";
  token?: string;
  email?: string;
  message?: string;
}): string {
  let bodyHtml = "";
  if (opts.status === "confirm") {
    bodyHtml = `
      <p class="eyebrow">Email Preferences</p>
      <h1>Unsubscribe from update emails?</h1>
      <p>You will no longer receive release announcement emails${opts.email ? ` for <strong>${escapeHtml(opts.email)}</strong>` : ""}. Your VarCont license key and re-download access remain active.</p>
      <form method="POST" action="/unsubscribe">
        <input type="hidden" name="token" value="${escapeHtml(opts.token || "")}"/>
        <div class="actions">
          <button class="btn primary" type="submit">Unsubscribe from Update Emails</button>
          <a class="btn" href="https://siliconsuite.app/VarCont/">Cancel</a>
        </div>
      </form>`;
  } else if (opts.status === "done") {
    bodyHtml = `
      <p class="eyebrow">Email Preferences</p>
      <h1>You’re unsubscribed</h1>
      <p>We’ve opted you out of VarCont release announcement emails. Your existing license key and <a href="/redownload">re-download portal</a> continue to work normally.</p>
      <div class="actions">
        <a class="btn" href="https://siliconsuite.app/VarCont/">Back to VarCont</a>
      </div>`;
  } else {
    bodyHtml = `
      <p class="eyebrow">Email Preferences</p>
      <h1>Invalid unsubscribe link</h1>
      <div class="err">${escapeHtml(opts.message || "This unsubscribe link is invalid.")}</div>
      <p>Need help? Contact <a href="mailto:ou.salman@icloud.com">ou.salman@icloud.com</a>.</p>`;
  }

  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8"/>
<meta name="viewport" content="width=device-width, initial-scale=1.0"/>
<meta name="robots" content="noindex, nofollow"/>
<title>VarCont Email Preferences</title>
<style>${SHARED_STYLES}</style>
</head>
<body>
<div class="wrap">
  <div class="nav">
    <a class="brand" href="https://siliconsuite.app/VarCont/">VarCont</a>
    <a href="/redownload">Re-download Portal</a>
  </div>
  <div class="card">
    ${bodyHtml}
  </div>
</div>
</body>
</html>`;
}
