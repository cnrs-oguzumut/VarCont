# VarCont

**Native macOS studio for 1D variational $C^1$ cubic Hermite FEM continuation, exact stability analysis, custom nonlinear potentials, selectable bifurcation measures, and recursive primary $\to$ secondary $\to$ tertiary bifurcation-tree exploration.**

Built in pure **Swift 6 + SwiftUI + Apple Accelerate (`LAPACK` & `SparseSolvers`)** with zero Python, Rust, or AUTO-07p runtime dependencies.

---

## Key Capabilities

1. **1D $C^1$ Cubic Hermite FEM Engine (`VarContCore`):**
   - **Lagrangian Strain-Gradient Continuum** (Salman & Truskinovsky, *J. Mech. Phys. Solids* 154, 2021, §§3–4): softening bar with or without Winkler elastic foundation ($\lambda_2 \le \infty$).
   - **Eulerian Anti-Crack Continuum**: fixed computational coordinate $s = y / \lambda \in [0, 1]$, supporting both free-slope ($c_{\text{sym}} = 0$) and unfolded sign-symmetric boundary conditions ($c_{\text{sym}} > 0$), continuing in either $p = 1/\lambda$ or $\lambda$.
   - Uniform and smooth tanh/sinh boundary- or center-graded meshes with exact 4-point Gauss–Legendre integration.
   - $H^1_0$ strain-$L^2$ inner product $\mathbf{S} = \int_0^1 (w')^2\,\mathrm{d}s$ for mesh- and mode-independent Keller pseudo-arclength continuation.
   - Exact banded spectrum via Apple Accelerate LAPACK (`dsbevx_`, `dsbgvx_`, `dgbsv_`, `dgesv_`) and macOS 15.5+ $O(n)$ `SparseFactorizationLUTPP` for fine meshes ($N_e \ge 160$).

2. **Custom Nonlinear Potentials via 2nd-Order Forward AutoDiff (`Jet2`):**
   - Type any smooth scalar potential directly in the GUI — e.g. `e^2 / (2 + e^2)` or `(1 - 1/eta)^2 * (eta - a)^2` with named parameters — and `VarCont` compiles it to zero-allocation bytecode computing exact $W, W', W''$ automatically, with a live spinodal ($W'' < 0$) preview.

3. **Recursive Bifurcation-Tree Continuation (Depth 1 $\to$ 2 $\to$ 3):**
   - Automatically detects secondary (and tertiary) bifurcation points along non-trivial branches using fold-safe eigenvalue crossing tracking, Goldstone translation filtering, Brent refinement, and exact Fredholm verification ($|\mathbf{v}_0^\top \mathbf{R}_\mu| / (\|\mathbf{v}_0\|_2 \|\mathbf{R}_\mu\|_2) < 0.02$).
   - Orthogonalizes the secondary tangent in the full $(\mathbf{S}, \theta_\mu)$ continuation metric with snap-back guards, and lets you either auto-explore via BFS or click **Trace + / Trace −** on any detected BP in the tree inspector.

4. **Selectable Bifurcation Measures & Publication Exports:**
   - Switch any X/Y axis across 1×1, 1×2, or 2×2 linked panels instantaneously (zero recomputation): $\bar\varepsilon / p / \lambda$, $E$, $\Delta E$, $\sigma / P$, $\|w'\|_{L^2}$, $\varphi_{L^1}$, $\|w\|_{L^2}$, $\kappa_{\text{raw}}$, $\kappa_{\text{ST21}}$, $\kappa_{H^1}$, Morse index $n_-$, $\max/\min$/contrast, boundary/midpoint values, and Eulerian $\beta_S, \nu_S$.
   - 120 fps linked crosshairs synced to the live spatial profile $\varepsilon(X)$ / $\eta(y)$ + deformed 1D bar bead strip.
   - One-click **Vector PDF**, **3× PNG**, **CSV**, **JSON**, and **LaTeX summary table** export.

---

## Build, Test & Run (macOS 14+ / Apple Silicon)

```bash
# Run the full numerical & paper-parity verification test suite (release mode)
swift test -c release

# Build standalone VarCont.app bundle (with icon & ad-hoc codesign)
bash scripts/build_app.sh

# Launch the macOS application
open build/VarCont.app
```

Or run directly via SwiftPM:
```bash
swift run -c release VarContApp
```

---

## Architecture

- `Sources/CAccelerateLAPACK/`: Minimal C shim exposing `ACCELERATE_NEW_LAPACK` (`dsbevx_`, `dsbgvx_`, `dgesv_`, `dgbsv_`, `dstev_`).
- `Sources/VarContCore/`: Pure Swift 6 `Sendable` numerical continuation library (`ExpressionAutoDiff`, `Potentials`, `HermiteMesh1D`, `AccelerateLinearAlgebra`, `VariationalModel`, `ContinuationEngine`, `RecursiveExplorer`, `BranchMeasures`).
- `Sources/VarContApp/`: Native macOS SwiftUI + CoreGraphics workstation (`StudioViewModel`, `DiagramRenderer`, `SidebarInspector`, `BifurcationWorkspaceView`, `ProfileInspectorView`, `BifurcationTreeView`, `VectorExport`, `VarContApp`).
- `Tests/VarContCoreTests/`: 6-digit paper parity verification suite against Salman & Truskinovsky (JMPS 154, 2021) §§3–4 and Eulerian anti-crack benchmarks.
