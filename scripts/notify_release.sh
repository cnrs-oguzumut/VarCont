#!/usr/bin/env bash
# scripts/notify_release.sh
# Sends VarCont release announcement emails via the Cloudflare License Worker (/admin/notify-release) + Resend.
# Usage:
#   bash scripts/notify_release.sh --version 1.1.0 --summary "- Added ..." --dry-run
#   bash scripts/notify_release.sh --version 1.1.0 --summary "- Added ..." --test-email you@example.com
#   bash scripts/notify_release.sh --version 1.1.0 --summary "- Added ..." --send

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
if [[ -f "$ROOT_DIR/deploy.env" ]]; then
    # shellcheck disable=SC1091
    source "$ROOT_DIR/deploy.env"
fi

WORKER_URL="${VARCONT_LICENSE_URL:-https://varcont-license.siliconsuite.app}"
ADMIN_SECRET="${VARCONT_ADMIN_SECRET:-}"
VERSION=""
SUMMARY=""
MODE=""
TEST_EMAIL=""

set_mode() {
    if [[ -n "$MODE" ]]; then
        echo "ERROR: Specify exactly one mode (--dry-run, --test-email, or --send)." >&2
        exit 2
    fi
    MODE="$1"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version) VERSION="$2"; shift 2 ;;
        --summary) SUMMARY="$2"; shift 2 ;;
        --dry-run) set_mode "dry-run"; shift ;;
        --test-email) set_mode "test"; TEST_EMAIL="$2"; shift 2 ;;
        --send) set_mode "send"; shift ;;
        --help|-h)
            echo "Usage: $0 --version <ver> [--summary <text>] (--dry-run | --test-email <email> | --send)"
            exit 0 ;;
        *) echo "ERROR: Unknown argument: $1" >&2; exit 2 ;;
    esac
done

if [[ -z "$ADMIN_SECRET" ]]; then
    echo "ERROR: Set VARCONT_ADMIN_SECRET in environment or deploy.env." >&2
    exit 1
fi
if [[ -z "$VERSION" || -z "$MODE" ]]; then
    echo "ERROR: --version and one of (--dry-run | --test-email | --send) are required." >&2
    exit 2
fi

PAYLOAD="$(python3 - "$VERSION" "$SUMMARY" "$MODE" "$TEST_EMAIL" <<'PY'
import json, sys
version, summary, mode, test_email = sys.argv[1:5]
obj = {"version": version, "summary": summary}
if mode == "dry-run":
    obj["dryRun"] = True
elif mode == "test":
    obj["testEmail"] = test_email
print(json.dumps(obj))
PY
)"

# Pass Authorization header via curl stdin config (-K -) so the bearer secret never appears in process args
RESPONSE="$(printf 'header = "Authorization: Bearer %s"\n' "$ADMIN_SECRET" | \
    curl -fsS -K - -X POST "${WORKER_URL}/admin/notify-release" \
        -H "Content-Type: application/json" \
        -d "$PAYLOAD")"
echo "$RESPONSE"

if echo "$RESPONSE" | grep -q '"hasMore":true'; then
    echo "NOTE: More pending recipients remain (hasMore: true). Re-run this command to send the next batch." >&2
fi
