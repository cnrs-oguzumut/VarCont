---
name: varcont-release
description: >-
  Release runbook for VarCont across all distribution channels: collaborator Sparkle 2
  in-app updates (1D+2D unlimited), public website direct licensed DMGs (1D-only), and
  Mac App Store / TestFlight submissions (1D-only). Use when the user asks to release,
  publish, ship, cut, notarize, or tag a new VarCont version or update.
---

# VarCont Release Runbook

If the user asks for a release without specifying the target channel(s), ask which channel(s) to ship before building.

## Channel Decision Matrix

| Channel | Worktree & Branch | Script / Tool | Destination | Git Tag |
| :--- | :--- | :--- | :--- | :--- |
| **Collaborators / Friends** (1D+2D, Unlimited + Sparkle 2) | `VarCont/` (`main`) | `scripts/publish_friends_sparkle.sh` | Private R2 `varcont-friends-releases` via `https://varcont-updates.siliconsuite.app` | `friends/v<VERSION>-b<BUILD>` |
| **Public Website DMG** (1D-only, Licensed) | `VarCont-1D/` (`release/1.0`) | `UPLOAD_R2=1 scripts/build_direct_dmg.sh` | Public R2 `varcont-releases` | `dmg/v<VERSION>-r<N>` |
| **Mac App Store / TestFlight** (1D-only, Sandboxed) | `VarCont-1D/` (`release/1.0`) | `scripts/build_appstore.sh` | App Store Connect | `appstore/v<VERSION>-b<BUILD>` |

## Hard Guardrails

- **Never merge `main` into `release/1.0`** — move fixes only with `git cherry-pick <commit>`.
- **Never combine `UPLOAD_R2=1` with `--unlimited`** (Website R2 bucket `varcont-releases` is strictly licensed).
- **Never set `VARCONT_USE_SPARKLE=1` for Mac App Store builds** (`build_appstore.sh` must have zero Sparkle linkage).
- **Never print secrets** (`SPARKLE_FRIENDS_TOKEN`, `VARCONT_ADMIN_SECRET`, `ASC_*`, private keys) or bypass macOS Keychain ACL prompts.
- **Collaborator DMG sharing:** Remind the user to share DMGs via a browser download link (RENATER FileSender, Drive, iCloud) — never WhatsApp Desktop or Gmail.

---

## 1. Collaborator Sparkle 2 Release (`VarCont/` on `main`)

### Determine Version, Build & Notes
1. Inspect existing tags and live R2 `appcast.xml` (redact token if inspecting URLs):
   ```bash
   git -C VarCont tag -l 'friends/*' --sort=-creatordate | head -n 5
   (cd VarCont/cloudflare-sparkle-worker && npx --yes wrangler r2 object get varcont-friends-releases/appcast.xml --remote --pipe) \
     | grep -E '<title>|<sparkle:(version|shortVersionString)>' | head -n 12 || true
   ```
2. Propose next `APP_VERSION` and a **strictly higher** integer `BUILD_NUMBER` (`CFBundleVersion`, required by Sparkle).
3. Draft `RELEASE_NOTES` from `git -C VarCont log <last-tag>..HEAD --oneline` (or recent commits) and confirm `(APP_VERSION, BUILD_NUMBER, RELEASE_NOTES)` with the user if not already specified.

### Pre-Flight
1. Verify `VarCont` is on `main` with a clean working tree (commit or confirm changes first).
2. Check required keys exist in `VarCont/deploy.env` without printing values:
   ```bash
   grep -E '^(SPARKLE_WORKER_URL|SPARKLE_FRIENDS_TOKEN|SPARKLE_PUBLIC_ED_KEY|ASC_)=' VarCont/deploy.env | cut -d= -f1
   ```
3. Verify `~/.local/sparkle/bin/sign_update` is executable and run unit tests:
   ```bash
   test -x "$HOME/.local/sparkle/bin/sign_update"
   swift test --package-path VarCont -c release --filter "PhaseFieldFracture2DTests|ProjectArchiveTests"
   ```

### Publish, Verify & Tag
1. Run the single-command publisher:
   ```bash
   cd VarCont
   APP_VERSION=<V> BUILD_NUMBER=<B> RELEASE_NOTES="<N>" bash scripts/publish_friends_sparkle.sh
   ```
2. Confirm exit code `0`, `dist/VarCont-<V>-b<B>-Unlimited.zip` and `dist/VarCont-<V>-Unlimited.dmg` exist, live feed check printed `HTTP 200 OK`, and `git -C ../VarCont-1D status -s` is untouched.
3. Tag and push:
   ```bash
   git -C VarCont tag -a "friends/v<V>-b<B>" -m "Collaborator Sparkle release v<V> build <B>"
   git -C VarCont push origin main "friends/v<V>-b<B>"
   ```
4. Report that existing Sparkle users update automatically via **VarCont -> Check for Updates…**, and give the local `dist/VarCont-<V>-Unlimited.dmg` path for any first-time collaborator.

---

## 2. Public Website Direct DMG (`VarCont-1D/` on `release/1.0`)

1. Check `git -C VarCont-1D branch --show-current` is `release/1.0`, clean status, and inspect latest `dmg/v*` tag:
   ```bash
   git -C VarCont-1D tag -l 'dmg/*' --sort=-creatordate | head -n 5
   ```
2. Run core tests in `VarCont-1D/`:
   ```bash
   swift test --package-path VarCont-1D -c release
   ```
3. Build, sign, notarize, staple, and upload to public R2 `varcont-releases` (never pass `--unlimited`):
   ```bash
   cd VarCont-1D
   UPLOAD_R2=1 APP_VERSION=<V> BUILD_NUMBER=<B> bash scripts/build_direct_dmg.sh
   ```
4. Verify `xcrun stapler validate "VarCont-1D/dist/VarCont-<V>.dmg"` succeeds, tag `dmg/v<V>-r<N>`, and push:
   ```bash
   git -C VarCont-1D tag -a "dmg/v<V>-r<N>" -m "Website direct DMG release v<V> rev <N>"
   git -C VarCont-1D push origin release/1.0 "dmg/v<V>-r<N>"
   ```
5. **Optional release email (`scripts/notify_release.sh`):** Always run `--dry-run` first, optionally `--test-email <addr>`, and run `--send` **only after explicit user confirmation**.

---

## 3. Mac App Store / TestFlight (`VarCont-1D/` on `release/1.0`)

1. Check `release/1.0` status, `VarCont-1D/.build_number`, and latest `appstore/v*` tag:
   ```bash
   git -C VarCont-1D tag -l 'appstore/*' --sort=-creatordate | head -n 5
   ```
2. Ensure `VARCONT_USE_SPARKLE` is **unset** (`unset VARCONT_USE_SPARKLE`).
3. Run the MAS build/upload (`--build-only` or `--validate-only` for dry runs):
   ```bash
   cd VarCont-1D
   unset VARCONT_USE_SPARKLE
   APP_VERSION=<V> BUILD_NUMBER=<B> bash scripts/build_appstore.sh
   ```
4. Verify zero Sparkle linkage:
   ```bash
   test ! -e VarCont-1D/build-mas/VarCont.app/Contents/Frameworks/Sparkle.framework
   otool -L VarCont-1D/build-mas/VarCont.app/Contents/MacOS/VarContApp | grep -v Sparkle
   ```
5. Tag and push:
   ```bash
   git -C VarCont-1D tag -a "appstore/v<V>-b<B>" -m "Mac App Store submission v<V> build <B> (1D-only)"
   git -C VarCont-1D push origin release/1.0 "appstore/v<V>-b<B>"
   ```

---

## Troubleshooting Quick Reference

- **Keychain `-25320` (`In dark wake, no UI possible`) on `sign_update -p`:** Run interactively with screen awake/unlocked and click **Always Allow**:
  ```bash
  ~/.local/sparkle/bin/sign_update -p /Users/usalman/programming/umut-arch-v4/VarCont/dist/VarCont-<V>-b<B>-Unlimited.zip
  ```
- **Worker health check:** `curl -fsS https://varcont-updates.siliconsuite.app/health` -> `{"ok":true,"service":"varcont-sparkle-updates"}`.
- **Sparkle ignores update:** Ensure `BUILD_NUMBER` (`CFBundleVersion`) strictly increased above the currently installed build and `appcast.xml` enclosure `sparkle:edSignature` + `length` match the uploaded `.zip`.
- **Back up Sparkle EdDSA key:** `~/.local/sparkle/bin/generate_keys -x /tmp/sparkle_key.txt` -> copy to password manager -> `rm -P /tmp/sparkle_key.txt`.
