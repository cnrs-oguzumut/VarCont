# 2D Periodic Boundary Conditions (PBC) — Follow-Up Notes (`feat/2d-scalar`)

Recorded after Stage 1 (`2D Scalar Lagrangian Strain-Gradient Elasticity`) verification on `feat/2d-scalar`.

## Current Stage 1 PBC Status
- **Implemented & Verified:** Semi-periodic strip (`TransverseBC2D.periodic`) using unclamped uniform cardinal $C^1$ quadratic ($p=2$) B-splines wrapped modulo $N_y$ along $X_2$ (`BSplineMesh2D.swift`), while $X_1 \in \{0, L_x\}$ enforces hard Dirichlet $w = 0$ and natural $u_{,11} = 0$.
  - $C^1$ continuity across the seam $X_2 = 0 \equiv L_y$ verified to $< 10^{-14}$.
  - Multiplicity-2 $O(2)$ eigenpairs at trivial bifurcation points are captured via Sylvester-inertia-deflated Lanczos (`SparseSymmetricLinearAlgebra.swift`).
  - Works cleanly for 1D-invariant ($n_y = 0$) branches.

## Required Corrections & Extensions for a Future Session

### 1. Phase-Pinning for Genuinely 2D ($n_y \ge 1$) Branches Under $X_2$-Periodic BC
- **Root cause:** Any non-trivial solution with $w_{,2} \not\equiv 0$ on a periodic $X_2$ strip belongs to a continuous 1-parameter $S^1$ orbit $w(X_1, X_2 + c)$, so the tangent stiffness $K$ has an exact zero Goldstone eigenvalue ($K \, \partial_2 w = 0$) at *every* continuation point.
- **Symptom:** Without gauge-fixing, both Tier 1 (`LDLTTPP`) and Tier 2/3 (`LUTPP`/`QR`) bordered solves encounter a rank-deficient Jacobian along the $X_2$-translation direction.
- **Fix:**
  1. Add a phase-pinning constraint to the continuation system whenever `model.hasPeriodicTransverseSymmetry` and the branch eigenvector has nonzero transverse component ($\|v_{,2}\|_{L^2} > 10^{-6}$):
     - **Option A (Orthogonal integral phase condition — best for smoothness):** Add one extra scalar border row/column to the Keller system enforcing $\langle \tau_y, \delta w \rangle_S = 0$ (where $\tau_y = \partial_2 w_{\text{ref}}$ from `mesh.translationModes`), plus a dummy wave-speed parameter $c_y$ that stays $0$ at variational equilibria.
     - **Option B (Nodal-line DOF pin — simplest):** After selecting the canonical representative eigenvector $v$ at the multiplicity-2 trivial BP, shift $v$ in $X_2$ so a zero crossing sits on a grid row and pin that single DOF via `ContinuationOptions.pinDOFs` (works if the nodal line doesn't drift into a zero-gradient point).
  2. Neutralize the single $X_2$-translation Goldstone zero mode when reporting Morse index `nNeg` (already partially wired via `supportsGoldstoneTranslation` / `translationModes`, verify it handles $n_{\text{neg}} \ge 1$ too so the Goldstone mode never shifts `nNeg` by $\pm 1$ on unstable branches).

### 2. Full 2D Doubly-Periodic BC ($\mathbb{T}^2$: Periodic in Both $X_1$ and $X_2$)
- **Motivation:** Needed for bulk 2D fracture/localization/martensite patterns at arbitrary orientation without hard-device walls on $X_1 = 0, L_x$.
- **Requirements:**
  1. Extend `BSplineMesh2D` with a doubly-periodic option using unclamped uniform cardinal B-splines wrapped modulo $N_x$ in $X_1$ *and* modulo $N_y$ in $X_2$ ($N_x N_y$ DOFs).
  2. Remove the rigid-body constant shift $w \to w + c$ (either pin one reference DOF $w(0, 0) = 0$ or enforce $\int_\Omega w\,\mathrm{d}X = 0$ via a bordered multiplier) so the gradient metric $S = S_{xx} + S_{yy}$ is strictly SPD when $\lambda_2 = \infty$.
  3. Phase-pin *both* continuous translation directions ($\partial_1 w$ and $\partial_2 w$) on non-trivial 2D branches when $\lambda_2 = \infty$ (or 1 translation direction for striped modes).

### 3. Additional Minor Polish Noted During Testing
- Recalibrate `BuiltinPreset.scalar2DST21Strip` (`lam1 ≈ 0.028`, `lam2 ≈ 0.50`, `dsMax = 0.05`) so out-of-the-box it displays multiple sharp localization bands, secondary BPs, and smooth curves (currently `lam1 = 0.055, lam2 = 0.65, dsMax = 0.14` yields a single shallow reconnecting `n=2` bubble with 30 coarse points).
- Tighten `dsMax` to `0.04–0.05` across all 2D presets for smooth curves.
