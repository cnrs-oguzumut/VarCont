#!/usr/bin/env bash
# scripts/publish_friends_sparkle.sh
# Builds, signs, notarizes, EdDSA-signs, and publishes a friend/collaborator
# --unlimited Sparkle update (.zip + .dmg + appcast.xml) to the private varcont-friends-releases R2 bucket.
#
# Usage:
#   APP_VERSION=1.0.1 BUILD_NUMBER=2 RELEASE_NOTES="Added polycrystal studio" \
#       bash scripts/publish_friends_sparkle.sh

set -euo pipefail
export COPYFILE_DISABLE=1

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

if [[ -f "$ROOT_DIR/deploy.env" ]]; then
    # shellcheck disable=SC1091
    source "$ROOT_DIR/deploy.env"
fi

APP_NAME="VarCont"
VERSION="${APP_VERSION:-}"
BUILD_NUMBER="${BUILD_NUMBER:-}"
RELEASE_NOTES="${RELEASE_NOTES:-Bug fixes and improvements.}"

if [[ -z "$VERSION" || -z "$BUILD_NUMBER" ]]; then
    echo "Usage: APP_VERSION=1.0.1 BUILD_NUMBER=2 [RELEASE_NOTES=\"...\"] $0" >&2
    exit 2
fi

SPARKLE_WORKER_URL="${SPARKLE_WORKER_URL:-}"
SPARKLE_WORKER_URL="${SPARKLE_WORKER_URL%/}"
SPARKLE_FRIENDS_TOKEN="${SPARKLE_FRIENDS_TOKEN:-}"
SPARKLE_PUBLIC_ED_KEY="${SPARKLE_PUBLIC_ED_KEY:-}"

if [[ -z "$SPARKLE_WORKER_URL" || -z "$SPARKLE_FRIENDS_TOKEN" || -z "$SPARKLE_PUBLIC_ED_KEY" ]]; then
    echo "ERROR: Missing SPARKLE_WORKER_URL, SPARKLE_FRIENDS_TOKEN, or SPARKLE_PUBLIC_ED_KEY in deploy.env." >&2
    exit 1
fi

locate_sign_update() {
    if [[ -n "${SPARKLE_BIN_DIR:-}" && -x "$SPARKLE_BIN_DIR/sign_update" ]]; then
        echo "$SPARKLE_BIN_DIR/sign_update"
        return 0
    fi
    if [[ -x "$HOME/.local/sparkle/bin/sign_update" ]]; then
        echo "$HOME/.local/sparkle/bin/sign_update"
        return 0
    fi
    local cask_match
    cask_match="$(find /opt/homebrew/Caskroom/sparkle -name sign_update -type f -perm +111 2>/dev/null | head -n 1 || true)"
    if [[ -n "$cask_match" && -x "$cask_match" ]]; then
        echo "$cask_match"
        return 0
    fi
    if command -v sign_update >/dev/null 2>&1; then
        command -v sign_update
        return 0
    fi
    return 1
}

SIGN_UPDATE_BIN="$(locate_sign_update || true)"
if [[ -z "$SIGN_UPDATE_BIN" ]]; then
    echo "ERROR: Sparkle CLI tool sign_update not found (checked SPARKLE_BIN_DIR, ~/.local/sparkle/bin, Homebrew Caskroom, PATH)." >&2
    exit 1
fi

echo "==> Building signed & notarized --unlimited Sparkle release v$VERSION (build $BUILD_NUMBER)..."
APP_VERSION="$VERSION" BUILD_NUMBER="$BUILD_NUMBER" \
    bash "$ROOT_DIR/scripts/build_direct_dmg.sh" --unlimited --sparkle

ZIP_NAME="${APP_NAME}-${VERSION}-b${BUILD_NUMBER}-Unlimited.zip"
ZIP_PATH="$ROOT_DIR/dist/$ZIP_NAME"
DMG_NAME="${APP_NAME}-${VERSION}-Unlimited.dmg"
DMG_PATH="$ROOT_DIR/dist/$DMG_NAME"

if [[ ! -f "$ZIP_PATH" ]]; then
    echo "ERROR: Expected Sparkle update zip not found at $ZIP_PATH" >&2
    exit 1
fi
if [[ ! -f "$DMG_PATH" ]]; then
    echo "ERROR: Expected installer DMG not found at $DMG_PATH" >&2
    exit 1
fi

echo "==> Signing update archive with Sparkle EdDSA (Keychain)..."
ED_SIGNATURE="$("$SIGN_UPDATE_BIN" -p "$ZIP_PATH" | tr -d '[:space:]')"
ZIP_LENGTH="$(stat -f%z "$ZIP_PATH")"
if [[ -z "$ED_SIGNATURE" ]]; then
    echo "ERROR: sign_update produced an empty EdDSA signature." >&2
    exit 1
fi

WORKER_DIR="$ROOT_DIR/cloudflare-sparkle-worker"
EXISTING_APPCAST="$ROOT_DIR/dist/.existing-friends-appcast.xml"
NEW_APPCAST="$ROOT_DIR/dist/friends-appcast.xml"
rm -f "$EXISTING_APPCAST"

echo "==> Fetching existing friends appcast.xml from R2 (if present)..."
(
    cd "$WORKER_DIR"
    npx --yes wrangler r2 object get "varcont-friends-releases/appcast.xml" \
        --file "$EXISTING_APPCAST" --remote >/dev/null 2>&1 || true
)

ENCLOSURE_URL="${SPARKLE_WORKER_URL}/friends/${SPARKLE_FRIENDS_TOKEN}/releases/${ZIP_NAME}"
PUB_DATE="$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")"

echo "==> Generating updated friends appcast.xml (retaining last 10 releases)..."
python3 - "$EXISTING_APPCAST" "$NEW_APPCAST" "$VERSION" "$BUILD_NUMBER" "$PUB_DATE" "$ENCLOSURE_URL" "$ED_SIGNATURE" "$ZIP_LENGTH" "$RELEASE_NOTES" <<'PY'
import email.utils
import html
import os
import sys
import xml.etree.ElementTree as ET

existing_path, out_path, version, build_num, pub_date, enclosure_url, ed_sig, zip_len, notes = sys.argv[1:10]
SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
DC_NS = "http://purl.org/dc/elements/1.1/"

existing_items = []
if os.path.isfile(existing_path) and os.path.getsize(existing_path) > 0:
    try:
        tree = ET.parse(existing_path)
        channel = tree.find("channel")
        if channel is not None:
            for item in channel.findall("item"):
                sv = item.findtext(f"{{{SPARKLE_NS}}}version")
                ssv = item.findtext(f"{{{SPARKLE_NS}}}shortVersionString")
                if sv == build_num and ssv == version:
                    continue
                existing_items.append(item)
    except ET.ParseError:
        pass

def render_item(el):
    title = html.escape(el.findtext("title") or "VarCont Update")
    pdate = html.escape(el.findtext("pubDate") or "")
    ver = html.escape(el.findtext(f"{{{SPARKLE_NS}}}version") or "")
    sver = html.escape(el.findtext(f"{{{SPARKLE_NS}}}shortVersionString") or "")
    min_os = html.escape(el.findtext(f"{{{SPARKLE_NS}}}minimumSystemVersion") or "14.0")
    desc_el = el.find("description")
    desc = (desc_el.text or "") if desc_el is not None else ""
    enc = el.find("enclosure")
    if enc is None:
        return None
    url = html.escape(enc.attrib.get("url", ""), quote=True)
    sig = html.escape(enc.attrib.get(f"{{{SPARKLE_NS}}}edSignature", ""), quote=True)
    length = html.escape(enc.attrib.get("length", "0"), quote=True)
    etype = html.escape(enc.attrib.get("type", "application/octet-stream"), quote=True)
    return (
        "    <item>\n"
        f"      <title>{title}</title>\n"
        f"      <pubDate>{pdate}</pubDate>\n"
        f"      <sparkle:version>{ver}</sparkle:version>\n"
        f"      <sparkle:shortVersionString>{sver}</sparkle:shortVersionString>\n"
        f"      <sparkle:minimumSystemVersion>{min_os}</sparkle:minimumSystemVersion>\n"
        f"      <description><![CDATA[{desc}]]></description>\n"
        f"      <enclosure url=\"{url}\" sparkle:edSignature=\"{sig}\" length=\"{length}\" type=\"{etype}\"/>\n"
        "    </item>"
    )

notes_lines = [f"<p>{html.escape(line)}</p>" for line in notes.strip().splitlines() if line.strip()]
notes_html = "".join(notes_lines) if notes_lines else "<p>Bug fixes and improvements.</p>"

new_item_xml = (
    "    <item>\n"
    f"      <title>VarCont {html.escape(version)} (Build {html.escape(build_num)})</title>\n"
    f"      <pubDate>{html.escape(pub_date)}</pubDate>\n"
    f"      <sparkle:version>{html.escape(build_num)}</sparkle:version>\n"
    f"      <sparkle:shortVersionString>{html.escape(version)}</sparkle:shortVersionString>\n"
    f"      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>\n"
    f"      <description><![CDATA[{notes_html}]]></description>\n"
    f"      <enclosure url=\"{html.escape(enclosure_url, quote=True)}\" sparkle:edSignature=\"{html.escape(ed_sig, quote=True)}\" length=\"{html.escape(zip_len, quote=True)}\" type=\"application/octet-stream\"/>\n"
    "    </item>"
)

rendered_items = [new_item_xml]
for item in existing_items:
    if len(rendered_items) >= 10:
        break
    xml_str = render_item(item)
    if xml_str:
        rendered_items.append(xml_str)

feed_xml = (
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">\n'
    '  <channel>\n'
    '    <title>VarCont Research Updates</title>\n'
    '    <description>VarCont 2D Phase-Field Fracture &amp; Bifurcation Studio updates</description>\n'
    '    <language>en</language>\n'
    + "\n".join(rendered_items) + "\n"
    '  </channel>\n'
    '</rss>\n'
)

with open(out_path, "w", encoding="utf-8") as f:
    f.write(feed_xml)
PY
rm -f "$EXISTING_APPCAST"

echo "==> Uploading $ZIP_NAME to varcont-friends-releases..."
(
    cd "$WORKER_DIR"
    npx --yes wrangler r2 object put "varcont-friends-releases/$ZIP_NAME" \
        --file "$ZIP_PATH" \
        --remote \
        --content-type "application/zip"
)

echo "==> Uploading $DMG_NAME to varcont-friends-releases..."
(
    cd "$WORKER_DIR"
    npx --yes wrangler r2 object put "varcont-friends-releases/$DMG_NAME" \
        --file "$DMG_PATH" \
        --remote \
        --content-type "application/x-apple-diskimage"
)

echo "==> Uploading appcast.xml to varcont-friends-releases..."
(
    cd "$WORKER_DIR"
    npx --yes wrangler r2 object put "varcont-friends-releases/appcast.xml" \
        --file "$NEW_APPCAST" \
        --remote \
        --content-type "application/xml; charset=utf-8"
)

echo "==> Verifying live endpoints (URLs redacted)..."
APPCAST_URL="${SPARKLE_WORKER_URL}/friends/${SPARKLE_FRIENDS_TOKEN}/appcast.xml"
DMG_URL="${SPARKLE_WORKER_URL}/friends/${SPARKLE_FRIENDS_TOKEN}/releases/${DMG_NAME}"
verify_endpoint() {
    local label="$1" url="$2" http_code
    http_code="$(curl -s --head --max-time 20 -o /dev/null -w '%{http_code}' -K - <<< "url = \"${url}\"" 2>/dev/null || echo "000")"
    if [[ "$http_code" != "200" ]]; then
        echo "ERROR: Live verification failed for ${label} (HTTP ${http_code})." >&2
        exit 1
    fi
}
verify_endpoint "appcast.xml" "$APPCAST_URL"
verify_endpoint "releases/${ZIP_NAME}" "$ENCLOSURE_URL"
verify_endpoint "releases/${DMG_NAME}" "$DMG_URL"

echo "==> Published Sparkle release v$VERSION (build $BUILD_NUMBER)!"
echo "    Sparkle ZIP : $ZIP_PATH ($ZIP_LENGTH bytes)"
echo "    Installer DMG: $DMG_PATH"
echo "    Appcast feed : ${SPARKLE_WORKER_URL}/friends/<redacted>/appcast.xml (HTTP 200 OK)"
echo "    Direct DMG   : ${SPARKLE_WORKER_URL}/friends/<redacted>/releases/${DMG_NAME} (HTTP 200 OK)"
