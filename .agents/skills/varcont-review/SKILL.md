---
name: varcont-review
description: >-
  Automatic adversarial review workflow for VarCont plans and implementations using
  parallel read-only research subagents. MUST be activated automatically whenever the
  user asks for a plan (/plan or any multi-file feature/architecture plan) and right
  after completing any nontrivial implementation before declaring done, committing,
  merging, or releasing.
---

# VarCont Automatic Review Skill (Plans & Implementations)

Lightweight, VarCont-native review workflow built around parallel read-only subagents — zero repo-gate files, works on uncommitted working-tree diffs as well as branches.

## Activation & Exemptions

- **Plan Review (automatic):** Trigger as soon as the user asks for a plan (`/plan` or any multi-file feature/architecture plan), **before** finalizing the plan or starting implementation.
- **Implementation Review/Fix Loop (automatic):** Trigger right after completing any nontrivial code implementation (core math/FEM/GPU/solvers, persistence, or app UI), **before** reporting done, committing, merging, or releasing.
- **Skip only for:** pure Q&A, trivial 1–2 line edits (copy/typo/comment), or when the user explicitly says `"skip review"`.

## Dual Read-Only Reviewer Lanes

Never self-review inline. Dispatch the relevant lane(s) in parallel via `invoke_subagent` with `TypeName: "research"`. Reviewers are read-only — they inspect files and diffs, never edit code, never run tests, and never spawn nested reviewers.

1. **Core Math, FEM, Solvers & GPU Lane** (`Sources/VarContCore/`, `Tests/`):
   - Variational/FEM correctness, energy/residual/tangent consistency, FD gradient & Jacobian directional derivative coverage.
   - Element/quadrature generality across Q1, non-uniform P1 (`T3`), and FvK+MITC4 (`nodesPerElement`, `gpPerElement`, `n3 >= 0`, `sn3 >= 0`, `totalGaussPoints`, `elementCount`, no hardcoded `4` or `nx * ny` assumptions on unstructured paths).
   - Metal double-float kernels: struct field count/alignment/padding parity between host and shader, stride consistency, CPU/GPU parity, buckling 6/8-DOF untouched unless in scope.
   - Periodic boundary conditions (`T²`, X-periodic, Y-periodic): minimum-image wrapping, `[0, L)` half-open invariants, `elemPhysicalCoords`, rigid-mode deflation (never gated on `mesh.isStructured` when unstructured periodic is valid), seam stitching, display-vertex barycentric mapping.
   - Bilayer coupling (matched carved vs patterned island), polycrystal grain assignment/clamping, crack-node splitting (exact tracked chains, zero orphaned zero-stiffness nodes), `.vc`/`.vcsweep` backward compatibility (`decodeIfPresent` defaults).

2. **App UI, Metal, Exports & Persistence Lane** (`Sources/VarContApp/`):
   - Mode guards: buckling (`pfUseOutOfPlane`) locked to Q1 everywhere (`buildModel`, `normalizedAndValidateFormulas`, `captureModelConfig`, sidebar `.onChange`), `Geometric MG` auto-fallback, `2D FFT` `supportsRegularFFT` guard.
   - `MetalMesh2DView`: display-vs-FEM vertex mapping, `triIndices` vs `quadIndices`, `raw.count == cellCount` before cell-centered indexing, `QuadSpatialIndex` hover/probe, periodic `substrateOverlay` displacement.
   - Persistence & sync: `.vc` save/load round-trip, `isPhysicallyEquivalent(to:)` comparing effective settings (no false negatives when optional structs are `nil`), two-way sync across `StudioViewModel` (`applyModelConfig`, `applyPreset`, `captureModelConfig`), `SidebarInspector`, and Studio sheets.
   - SwiftUI & macOS safety: ID-based `ForEach` + bindings and `NSApp.keyWindow?.makeFirstResponder(nil)` before deleting rows with focused `TextField`s; strict `en_US_POSIX` formatting (no locale commas); PNG/PDF/SVG/MP4/CSV exports; Swift 6 `@MainActor`/`Sendable` safety.

*(Skip an unaffected lane — e.g. for a pure `VarContCore` math change with zero `VarContApp` edits, run only the Core lane.)*

## Finding Format & Verdicts

Every blocking finding must include:
1. **Severity:** `Critical` / `High` / `Medium` / `Low`
2. **Location:** exact `path:line`
3. **Failure case:** concrete bug, crash, math error, desync, or regression (no speculative risks or style nitpicks)
4. **Fix:** concrete minimal change
5. **`Resolved when:`** one-line observable behavior + minimum direct proof required

Each reviewer ends with one verdict:
- `APPROVE` — no actionable findings remain
- `APPROVE_WITH_NITS` — only non-blocking Low nits remain
- `REQUEST_CHANGES` — one or more Critical/High/Medium defects or unproved gaps remain

---

## Mode 1 — Plan Review (Before Implementation)

1. Draft the plan (naming exact files, APIs, invariants, and verification tests).
2. Dispatch the relevant read-only reviewer lane(s) with:
   - the user's request & constraints,
   - the draft plan,
   - instruction to verify every assumption against the real codebase (types, field names, callers, hidden Q1/periodic/buckling/persistence traps).
3. Revise the plan to close every `Critical`, `High`, and `Medium` finding (note any rejected finding with concrete reasoning).
4. If the plan changed materially, send the delta back to the **same** reviewer subagent(s) via `send_message` until `APPROVE` or `APPROVE_WITH_NITS`.

## Mode 2 — Implementation Review/Fix Loop (After Implementation)

1. Run the targeted `swift test` suites first so reviewers have real test results.
2. Dispatch the relevant read-only reviewer lane(s) with:
   - `git diff` (plus list of new/untracked task files),
   - summary of the task & constraints,
   - exact test output.
3. Disposition every finding: fix all accepted `Critical`/`High`/`Medium` (and cheap `Low`) bugs; add targeted regression tests for `Critical`/`High` defects.
4. Re-run the affected tests.
5. **Reuse the exact same reviewer subagent(s) via `send_message`** (do not spawn fresh reviewers unless context was lost) with the fix delta, `Resolved when:` mapping, and updated test output.
6. Repeat up to **3 rounds max** until every lane returns `APPROVE` or `APPROVE_WITH_NITS`.

## Final Gate & Guardrails

- All relevant `swift test` suites pass 100%.
- `swift build -c release --product VarContApp` succeeds with **0 errors and 0 new warnings**.
- `VarCont-1D/` (`release/1.0`) is untouched unless explicitly targeted (`git -C ../VarCont-1D status -s` clean).
- Never stage, edit, or revert unrelated pre-existing dirty/untracked files (`docs/`, `theory/`, etc.).
- Do not commit, push, merge, or release unless the user explicitly asks.
