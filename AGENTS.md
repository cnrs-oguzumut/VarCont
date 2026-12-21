# VarCont Workspace Rules & Release Workflow

## 1. Two-Worktree Layout
- `VarCont/` (`/Users/usalman/programming/umut-arch-v4/VarCont`, branch `main`): Full **1D + 2D + FvK buckling** research & active development.
- `VarCont-1D/` (`/Users/usalman/programming/umut-arch-v4/VarCont-1D`, branch `release/1.0`): Frozen **1D-only** Mac App Store & website edition (`deploy.env` and `cloudflare-license-worker/node_modules` are symlinked from `VarCont/`).

## 2. Branch & Release Guardrails
- **Never merge `main` into `release/1.0`** (it would pull unreleased 2D code into the 1D product). Move fixes between branches only via `git cherry-pick <commit>`.
- Keep the live website (`cloudflare-license-worker/` + R2 `varcont-releases/VarCont-1.0.0.dmg`) and 1D App Store `.pkg` builds on `VarCont-1D/` (`release/1.0`) until 1D+2D is explicitly ready to ship.
- **Never upload `--unlimited` DMGs to R2** (`UPLOAD_R2=1` is strictly for licensed builds).
- Share collaborator DMGs via a browser download link (e.g., RENATER FileSender, Drive, iCloud) — avoid sending DMGs/ZIPs via WhatsApp Desktop (App Sandbox quarantine flag `0187` blocks execution) or Gmail (blocks `.dmg` inside `.zip`).

## 3. Release Tagging Convention
Create and push **annotated** Git tags for every App Store submission and direct DMG release:
- **Mac App Store submissions:** `appstore/v<VERSION>-b<BUILD>`
  - Existing: `appstore/v1.0.0-b1` (`9e8443d`), `appstore/v1.0.0-b2` (`b36cd3b`)
- **Direct website DMG releases:** `dmg/v<VERSION>-r<N>`
  - Existing: `dmg/v1.0.0-r2` (`b2f8cb9`)

Example from `VarCont-1D/`:
```bash
APP_VERSION=1.0.1 BUILD_NUMBER=1 bash scripts/build_appstore.sh
git tag -a appstore/v1.0.1-b1 -m "Mac App Store submission v1.0.1 build 1 (1D-only)"
git push origin release/1.0 appstore/v1.0.1-b1
```

## 4. macOS Direct DMG Packaging Invariants (`scripts/build_direct_dmg.sh`)
- Preserve native `minos 14.0` / `sdk 14.0` / `Runtime Version=14.0.0` with `LC_CODE_SIGNATURE` as the final load command (never rewrite headers with `vtool`).
- Notarize and staple `VarCont.app` directly (`notarytool` + `stapler`) **before** copying with `ditto` into an **`HFS+`** DMG, then sign, notarize, and staple the DMG container.
- Do not attach App-Sandbox-only entitlements (`com.apple.security.network.client`, `com.apple.security.files.user-selected.read-write`) to non-sandboxed Hardened Runtime Developer ID builds.

## 5. Automatic Plan & Implementation Review (`varcont-review`)
- **Always activate and follow the `varcont-review` skill** (`.agents/skills/varcont-review/SKILL.md`) automatically in two situations without waiting for the user to ask:
  1. **Planning:** Whenever the user asks for a plan (`/plan` or any multi-file feature/architecture plan), run an independent read-only plan review before finalizing the plan or starting implementation.
  2. **Implementation:** Immediately after finishing any nontrivial code implementation (core math/FEM/GPU/solver, persistence, or app UI), run the dual-lane read-only review/fix loop and re-verify fixes with the same reviewer subagent(s) before declaring done, committing, merging, or releasing.
- Skip only for pure Q&A, trivial 1–2 line edits, or when the user explicitly asks to skip review.
