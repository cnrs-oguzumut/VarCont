# Out-of-Plane Buckling Plan (`w_z`) for 2D Phase-Field Fracture in VarCont

> **Scope & Non-Regression Boundaries:**
> - When out-of-plane buckling is **disabled**, existing **3-DOF** (`PhaseFieldFracture2DModel`) and **5-DOF** (`BilayerFracture2DModel`) planar solves remain bit-for-bit unchanged.
> - Public marketing/SEO assets under `docs/` remain strictly **1D** and are untouched by this work.

---

## 1. Overview & Scientific Motivation

Adding opt-in out-of-plane deflection $w_z(X_1, X_2)$ and Mindlin–Reissner rotations $\boldsymbol{\theta} = (\theta_x, \theta_y)$ enables VarCont to capture **wrinkling, blister uplift, and buckle-delamination in compressive zones around evolving crack networks**:

1. **Channel cracking + Poisson transverse buckling (Cordill–Toth–Fischer regime):** Pulling a stiff brittle film on a compliant or $J_2$-yielding substrate in $X_1$ nucleates parallel channel cracks first; lateral Poisson contraction ($\nu_s > \nu_f$ or $J_2$ plastic incompressibility $\nu_s^{\text{eff}} \to 0.5$) puts the film ligaments between cracks into transverse compression ($\sigma_{22} < 0$), triggering out-of-plane wrinkles or blisters.
2. **Pure shear & mixed-mode crack-tip buckling (Brighenti regime):** Compressive principal stress lobes adjacent to crack flanks and tips buckle out of plane once $|\sigma_{\min}|$ exceeds the critical substrate-supported threshold.
3. **Unloading residual compression ($J_2$ bilayer):** Plastic elongation retained in the substrate upon unloading puts intact film islands into compression, nucleating compressive buckles.

### Literature Positioning
This design synthesizes four established lines of continuum and computational mechanics inside one monolithic variational L-BFGS solver:
- **Thin-film phase-field cracking & debonding:** León Baldelli, Babadjian, Bourdin, Henao & Maurini (*JMPS* **70**, 2014); Mesgarnejad, Bourdin & Khonsari (*JMPS* **61**, 2013).
- **Through-thickness / degraded plate bending across cracks:** Kiendl, Ambati, De Lorenzis, Gomez & Reali (*CMAME* **312**, 2016).
- **Föppl–von Kármán (FvK) blister & telephone-cord delamination:** Faou, Parry, Grachev & Barthel (*PRL* **108**, 2012; *JMPS* **75**, 2015).
- **Channel cracking + transverse Poisson buckling:** Cordill, Fischer, Rammerstorfer & Dehm (*Acta Mater.* **58**, 2010); Toth, Rammerstorfer, Cordill & Fischer (*Acta Mater.* **61**, 2013).

---

## 2. Mathematical Formulation (Dimensionless per Unit Film Thickness $h_f$)

All energies are normalized per unit domain area $|\Omega| = L_x L_y$ and per unit film thickness $h_f$, matching [PhaseFieldFracture2DModel.swift](../Sources/VarContCore/PhaseFieldFracture2DModel.swift) and [BilayerFracture2DModel.swift](../Sources/VarContCore/BilayerFracture2DModel.swift).

### 2.1 Total Coupled Energy Functional

For the **6-DOF single-layer model** ($\mathbf{w}^f, \alpha, w_z, \theta_x, \theta_y$) and **8-DOF coupled bilayer model** ($\mathbf{w}^f, \alpha, w_z, \theta_x, \theta_y, \mathbf{w}^s$):

$$\mathcal{E}[\mathbf{w}^f, \alpha, w_z, \boldsymbol{\theta}, \mathbf{w}^s; \mu] = \frac{1}{|\Omega|}\int_\Omega \Bigl[\underbrace{g(\alpha)\,\psi^+(\mathbf{E}) + \psi^-(\mathbf{E})}_{\text{FvK Membrane}} + \underbrace{g_b(\alpha)\bigl(\psi_{\text{bend}}(\boldsymbol{\kappa}) + \psi_{\text{shear}}(\boldsymbol{\gamma}_{\text{MITC4}})\bigr)}_{\text{Mindlin–Reissner Plate}} + \underbrace{\Phi_\perp(w_z)}_{\text{Out-of-Plane Support}}\Bigr]\mathrm{d}A + \mathcal{E}_{\text{frac}}(\alpha) + \mathcal{E}_{\text{sub/int}}(\mathbf{w}^f, \mathbf{w}^s)$$

where $g(\alpha) = (1-\alpha)^2 + k_{\text{res}}$ and $g_b(\alpha) = \text{degradeBending} ? \bigl((1-\alpha)^2 + k_{\text{res}}\bigr) : 1$.

### 2.2 Föppl–von Kármán (FvK) Membrane Strain & Gradient

The nonlinear membrane strain couples the planar film strain $\boldsymbol{\varepsilon}_{\text{lin}}(\mathbf{u}^f) = \mu\mathbf{E}_0 + \mathrm{sym}(\nabla \mathbf{w}^f)$ with the finite-rotation out-of-plane slope $\nabla w_z = (w_{z,x}, w_{z,y})$:

$$\mathbf{E}(\mathbf{u}^f, w_z) = \begin{pmatrix} E_{11} \\ E_{22} \\ \gamma_{12} \end{pmatrix} = \begin{pmatrix} \bar{\varepsilon}_{11} + w^f_{1,x} + \tfrac{1}{2} w_{z,x}^2 \\ \bar{\varepsilon}_{22} + w^f_{2,y} + \tfrac{1}{2} w_{z,y}^2 \\ \bar{\gamma}_{12} + w^f_{1,y} + w^f_{2,x} + w_{z,x} w_{z,y} \end{pmatrix}$$

- Evaluated directly through the existing tension/compression split `filmMat.evaluate(e11: E11, e22: E22, g12: G12)` in [ElasticEnergySplits2D.swift](../Sources/VarContCore/ElasticEnergySplits2D.swift), giving active stress $\boldsymbol{\sigma}^f = g(\alpha)\boldsymbol{\sigma}^+ + \boldsymbol{\sigma}^-$.
- Exact chain-rule membrane residual on each node's $w_z$ DOF $I$:

$$\frac{\partial \mathcal{E}_{\text{mem}}}{\partial w_{z,I}} = \frac{1}{|\Omega|}\int_\Omega \Bigl[(\sigma^f_{11} w_{z,x} + \sigma^f_{12} w_{z,y}) N_{I,x} + (\sigma^f_{12} w_{z,x} + \sigma^f_{22} w_{z,y}) N_{I,y}\Bigr]\mathrm{d}A$$

- Conjugate macroscopic force $\sigma_{\text{tot}} = \mathrm{d}\mathcal{E}/\mathrm{d}\mu$ keeps the exact form $\frac{1}{|\Omega|}\int_\Omega \boldsymbol{\sigma}^f : \mathbf{E}_0\,\mathrm{d}A$ (+ substrate $\eta_h \boldsymbol{\sigma}^s : \mathbf{E}_0$ in bilayer mode) because $\frac{1}{2}\nabla w_z \otimes \nabla w_z$ does not depend explicitly on $\mu$.

### 2.3 Mindlin–Reissner Bending Energy

With independent rotation field $\boldsymbol{\theta} = (\theta_x, \theta_y) \approx \nabla w_z$ and curvature vector in Voigt notation:

$$\boldsymbol{\kappa} = \begin{pmatrix} \theta_{x,x} \\ \theta_{y,y} \\ \theta_{x,y} + \theta_{y,x} \end{pmatrix}, \qquad \psi_{\text{bend}}(\boldsymbol{\kappa}) = \frac{1}{2}\left(\frac{h_f^2}{12}\right)\boldsymbol{\kappa}^\top \mathbb{C}_{\text{film}} \boldsymbol{\kappa}$$

Using the film's plane-stress constitutive tangent $\mathbb{C}_{\text{film}}$ scaled by $h_f^2/12$ preserves consistency for **both isotropic and cubic-anisotropic** `ElasticMaterial2D` films, with $\tilde{D} = \frac{E_f h_f^2}{12(1-\nu_f^2)}$ in the isotropic limit.

### 2.4 Locking-Free MITC4 Transverse Shear (Bathe & Dvorkin 1985)

Standard Q1 Mindlin elements suffer severe transverse shear locking as $h_f / h \to 0$. Because [QuadMesh2D.swift](../Sources/VarContCore/QuadMesh2D.swift) supports both uniform and distorted (jittered) quadrilaterals, we adopt exact covariant **MITC4** assumed shear interpolation for $\boldsymbol{\gamma} = \nabla w_z - \boldsymbol{\theta}$ on each element's isoparametric geometry $(\xi, \eta) \in [-1,1]^2$:

1. **Covariant edge-midpoint sampling:** With CCW corners $0:\,(-1,-1)$, $1:\,(+1,-1)$, $2:\,(+1,+1)$, $3:\,(-1,+1)$, sample the covariant transverse shear components $\gamma_\xi = \frac{\partial w_z}{\partial \xi} - \mathbf{j}_\xi \cdot \boldsymbol{\theta}$ and $\gamma_\eta = \frac{\partial w_z}{\partial \eta} - \mathbf{j}_\eta \cdot \boldsymbol{\theta}$ at the four edge midpoints $A(0,-1)$ along $0\to 1$, $C(0,+1)$ along $3\to 2$, $D(-1,0)$ along $0\to 3$, and $B(+1,0)$ along $1\to 2$:
   $$\gamma_\xi^A = \frac{w_{z,1}-w_{z,0}}{2} - \frac{1}{2}\bigl(\boldsymbol{\theta}_0 + \boldsymbol{\theta}_1\bigr)\cdot\frac{\mathbf{x}_1 - \mathbf{x}_0}{2}, \qquad \gamma_\xi^C = \frac{w_{z,2}-w_{z,3}}{2} - \frac{1}{2}\bigl(\boldsymbol{\theta}_3 + \boldsymbol{\theta}_2\bigr)\cdot\frac{\mathbf{x}_2 - \mathbf{x}_3}{2}$$
   $$\gamma_\eta^D = \frac{w_{z,3}-w_{z,0}}{2} - \frac{1}{2}\bigl(\boldsymbol{\theta}_0 + \boldsymbol{\theta}_3\bigr)\cdot\frac{\mathbf{x}_3 - \mathbf{x}_0}{2}, \qquad \gamma_\eta^B = \frac{w_{z,2}-w_{z,1}}{2} - \frac{1}{2}\bigl(\boldsymbol{\theta}_1 + \boldsymbol{\theta}_2\bigr)\cdot\frac{\mathbf{x}_2 - \mathbf{x}_1}{2}$$
   Because a linear Kirchhoff field $w_z(\mathbf{x}) = w_0 + \mathbf{a}\cdot\mathbf{x}$, $\boldsymbol{\theta}(\mathbf{x}) = \mathbf{a}$ satisfies $\frac{1}{2}(w_{z,j} - w_{z,i}) = \mathbf{a}\cdot\frac{\mathbf{x}_j - \mathbf{x}_i}{2}$ identically on any convex quad, $\gamma_\xi^{A,C} = \gamma_\eta^{D,B} = 0$ holds with **zero spurious shear locking**, even under 18% mesh jitter.
2. **Bilinear covariant field inside the element:**
   $$\gamma_\xi(\xi,\eta) = \tfrac{1}{2}(1-\eta)\gamma_\xi^A + \tfrac{1}{2}(1+\eta)\gamma_\xi^C, \qquad \gamma_\eta(\xi,\eta) = \tfrac{1}{2}(1-\xi)\gamma_\eta^D + \tfrac{1}{2}(1+\xi)\gamma_\eta^B$$
3. **Physical pullback at each $2\times 2$ Gauss point $(\xi_g, \eta_g)$:**
   $$\boldsymbol{\gamma}_{\text{phys}}(\xi_g, \eta_g) = \mathbf{J}^{-T}(\xi_g,\eta_g) \begin{pmatrix} \gamma_\xi(\xi_g,\eta_g) \\ \gamma_\eta(\xi_g,\eta_g) \end{pmatrix}, \qquad \psi_{\text{shear}} = \frac{1}{2}\kappa_s G_f\,\|\boldsymbol{\gamma}_{\text{phys}}\|^2, \quad \kappa_s = \frac{5}{6}$$

For each Gauss point on every element, the 12-DOF local plate vector $\mathbf{q}_e = [w_{z,0..3}, \theta_{x,0..3}, \theta_{y,0..3}]$ maps linearly via two constant 12-entry vectors $(\mathbf{b}_{\gamma,1}, \mathbf{b}_{\gamma,2})$ precomputed once in `PlateMesh2D`, adding zero runtime geometric-Jacobian overhead inside L-BFGS.

### 2.5 Out-of-Plane Foundation Laws $\Phi_\perp(w_z)$

Three selectable foundation laws in `OutOfPlaneFoundationKind`:

| Law | Energy Density $\Phi_\perp(w_z)$ | Physical Regime & Behavior |
| :--- | :--- | :--- |
| **`bilateralWinkler`** | $\frac{1}{2} k_\perp w_z^2$ | Compliant elastomeric wrinkling; exact linear critical compressive stress $\sigma_c = -2\sqrt{\tilde{D}k_\perp}$ and wavelength $\lambda_{\text{wrinkle}} = 2\pi(\tilde{D}/k_\perp)^{1/4}$. |
| **`unilateralContact`** | $\frac{1}{2} k_\perp w_z^2$ ($w_z \ge 0$), $\frac{1}{2}(\beta_{\text{pen}} k_\perp) w_z^2$ ($w_z < 0$), $\beta_{\text{pen}} \approx 50$ | Upward blistering against a stiff/less-compliant base that resists downward penetration ($w_z < 0$). |
| **`unilateralCohesiveDelam`** | Stiff penalty $\frac{1}{2}(\beta_{\text{pen}} k_\perp) w_z^2$ ($w_z < 0$); smooth peel $\Gamma_\perp\bigl(1 - e^{-w_z^2 / (2 w_c^2)}\bigr)$ ($w_z \ge 0$), $w_c = \sqrt{\Gamma_\perp / k_\perp}$ | $C^\infty$ on $(0,\infty)$ and $C^1$-continuous stiffness $k_\perp$ at $w_z = 0^+$; softens past $w_z > w_c$ to release upward blister delamination once $k_\perp w_z$ saturates. |

Defining $w_c = \sqrt{\Gamma_\perp / k_\perp}$ makes $\Phi_\perp''(0^+) = k_\perp$, so the cohesive peel law shares the exact same linearized buckling threshold $\sigma_c$ as `bilateralWinkler` while permitting post-buckling upward blister growth above $w_z \sim w_c$.

### 2.6 Boundary Conditions & Rigid-Mode Regularization

- `(w_z, theta_x, theta_y)` live on a dedicated 3-DOF plate mesh sharing `QuadMesh2D`'s `(nx, ny, bcX, bcY, meshJitter)` geometry:
  - `Periodic`: modulo wrap of all 3 DOFs across periodic boundaries.
  - `Dirichlet`: simply-supported $w_z = 0$ on that edge (with $\theta_x, \theta_y$ free so edges act as hinges rather than artificially clamping slopes).
  - `Natural`: all 3 plate DOFs free.
- **Zero-foundation safety:** If $k_\perp = 0$ on meshes with free rigid translation in $w_z$ (`Periodic × Periodic`, `Periodic × Natural`, `Natural × Natural`), a tiny SPD floor $k_{\perp,\text{gauge}} = 10^{-8}$ is added to the $w_z$ mass diagonal to keep $K_{\text{plate}}$ strictly SPD for Cholesky preconditioning.

### 2.7 Default Dimensionless Scaling ($L = 8, \ell = 0.08, E_f = 1, \nu_f = 0.3$)

| Quantity | Formula | Default Value | Physical Effect |
| :--- | :--- | :---: | :--- |
| Film thickness $h_f$ | Input (`0.05 ... 0.5`) | `0.16` | $h_f / \ell = 2.0$, $h_f / h = 4.0$ on $200\times 200$ |
| Bending modulus $\tilde{D}$ | $E_f h_f^2 / [12(1-\nu_f^2)]$ | `2.34e-3` | Controls wrinkle wavelength vs. $h_f$ |
| Out-of-plane stiffness $k_\perp$ | $\sigma_c^2 / (4\tilde{D})$ | `4.0` | Comparable to $k_s = \lambda_2^{-2} \approx 8.16$ |
| Analytic onset $|\sigma_c|$ | $2\sqrt{\tilde{D} k_\perp}$ | `0.194` | Easily triggered around cracks ($\mu \sim 0.4\text{--}1.0$) |
| Analytic wavelength $\lambda_{\text{wrinkle}}$ | $2\pi(\tilde{D}/k_\perp)^{1/4}$ | `0.98` | $\sim 24$ elements/wavelength on $200\times 200$, $\sim 8$ cycles across $L=8$ |

---

## 3. Software Architecture & File-by-File Plan

### File Inventory

| File | Role | Status |
| :--- | :--- | :---: |
| `Sources/VarContCore/PlateMesh2D.swift` | Plate config enums, precomputed MITC4 shear rows, `patternPlate`, $K_{\text{bend}}$, $K_{\text{shear}}$, $M_z$ | **NEW** |
| `Sources/VarContCore/BucklingFracture2DModel.swift` | 6-DOF single-layer & 8-DOF bilayer FvK + MITC4 variational model (`PhaseField2DInspectable`) | **NEW** |
| [PhaseFieldLBFGSSolver.swift](../Sources/VarContCore/PhaseFieldLBFGSSolver.swift) | `BlockPlateSPDPreconditioner` (3/4 Cholesky blocks), $w_z$ symmetry-breaking seed, `solveBucklingQuasiStaticLBFGS` | **MODIFY** |
| [VariationalModel.swift](../Sources/VarContCore/VariationalModel.swift) & [BranchMeasures.swift](../Sources/VarContCore/BranchMeasures.swift) | Add `wz`, `minPrincipalStress` to `FieldSnapshot2D`; `maxAbsWz`, `bendingEnergy` measures | **MODIFY** |
| [MetalMesh2DView.swift](../Sources/VarContApp/MetalMesh2DView.swift) & [Field2DInspectorView.swift](../Sources/VarContApp/Field2DInspectorView.swift) | `bucklingWz`, `minPrincipalStress` display modes, symmetric 0-centered colormap, crack overlay, $\nabla w_z$ relief shading | **MODIFY** |
| [SidebarInspector.swift](../Sources/VarContApp/SidebarInspector.swift), [StudioViewModel.swift](../Sources/VarContApp/StudioViewModel.swift), [VectorExport.swift](../Sources/VarContApp/VectorExport.swift) | Sidebar toggles/parameters, Cordill-mode loading guidance, $w_z$ exports | **MODIFY** |
| `Tests/VarContCoreTests/BucklingFracture2DTests.swift` | Zero-locking, FD parity, analytic $\sigma_c$/$\lambda_{\text{wrinkle}}$, unilateral contact, fracture+buckling integration tests | **NEW** |

### 3.1 `PlateMesh2D.swift` & Compositional `BucklingFracture2DModel.swift`

- Wrap `QuadMesh2D` compositionally so `PhaseFieldFracture2DModel` and `BilayerFracture2DModel` require zero changes when buckling is off.
- Global DOF layout in `BucklingFracture2DModel`:
  - **Single-layer 6-DOF:** `[0 ..< nPlanar] = (w^f_1, w^f_2, \alpha)`, `[nPlanar ..< nPlanar + nPlate] = (w_z, \theta_x, \theta_y)`.
  - **Bilayer 8-DOF:** `[0 ..< nFilm] = (w^f_1, w^f_2, \alpha)`, `[nFilm ..< nFilm + nSub] = (w^s_1, w^s_2)`, `[nFilm + nSub ..< nTotal] = (w_z, \theta_x, \theta_y)`.
- Notice **AL only touches `[0 ..< nFilm]`'s `alpha` DOFs**, so `applyALBounds` / PDAS / Wolfe AL steps work transparently using `film.mesh`.

### 3.2 SPD Preconditioning & Monolithic Solver in `PhaseFieldLBFGSSolver.swift`

- **Strictly SPD preconditioner blocks:** Factor $K_{\text{plate}}$ using only the **positive-definite linearized plate stiffness**:
  $$K_{\text{plate}} = K_{\text{bend}}(g_b(\alpha_{\text{ref}})) + K_{\text{shear,MITC4}}(g_b(\alpha_{\text{ref}})) + \max(k_{\perp,\text{eff}}, 10^{-8}) M_{w_z}$$
  **Crucial invariant:** Never include the FvK geometric stiffness $\int \boldsymbol{\sigma}^f : (\nabla w_z \otimes \nabla w_z)\,\mathrm{d}A$ inside $K_{\text{plate}}$—under compression it is indefinite and would break `SparseCholeskyFactor` ($LDL^\top$/LLT).
- **Monolithic Wolfe MTM L-BFGS:** Solve $(\mathbf{w}^f, \alpha, w_z, \boldsymbol{\theta}, [\mathbf{w}^s])$ simultaneously rather than alternating in-plane vs. out-of-plane steps, because post-buckling stress relief in $\mathbf{w}^f$ and amplitude growth in $w_z$ are tightly coupled along a narrow curved valley.
- **Bending degradation floor & Adaptive SPD:** When `degradeBending == true`, cracked bands ($\alpha \approx 1$) drop bending stiffness by $k_{\text{res}}$ (forming hinged creases); using `adaptiveBlockSPD` refreshes $K_{\text{plate}}$ cleanly across load steps so Cholesky conditioning tracks cracked hinges.
- **Deterministic symmetry-breaking $w_z$ seed:** Because $\partial\mathcal{E}/\partial w_z|_{w_z=0} \equiv 0$, seed a tiny smooth deterministic perturbation $w_z^{(0)}(X) \sim \epsilon_z h_f$ ($\epsilon_z \approx 10^{-4}$, configurable) at step 0 (and a tiny re-kick if `max |w_z| < 1e-10` on subsequent steps) so compressive zones bifurcate reproducibly.

### 3.3 Visualization & Inspection (`MetalMesh2DView.swift` & `Field2DInspectorView.swift`)

- Add two `Field2DDisplayMode` options when `snap.wz != nil`:
  1. `bucklingWz`: `w_z (Out-of-Plane Buckling)` — default `.coolwarm` symmetric range `[-maxAbsWz, +maxAbsWz]` centered at $0$ so upward blisters ($>0$) and downward valleys ($<0$) pop immediately.
  2. `minPrincipalStress`: `σ_min (Compressive Zone)` — displays $\min(\sigma_1, \sigma_2)$ directly from the FvK film stress tensor so compressive pockets adjacent to cracks ($\sigma_{\min} < 0$) can be overlaid and compared against the $|\sigma_c|$ onset threshold.
- Add optional **Crack Overlay ($\alpha \ge 0.5$)** and **Hillshade / Slope Relief** (computed cleanly in the vertex/fragment stage or CPU vertex color lift from $\nabla w_z$) on `w_z` so users see the 3D buckle relief directly aligned with fracture channels.
- Add HUD summary metrics alongside existing stats: `max |w_z|`, analytic $|\sigma_c| = 2\sqrt{\tilde{D}k_\perp}$, and $\lambda_{\text{wrinkle}} = 2\pi(\tilde{D}/k_\perp)^{1/4}$.

---

## 4. Phased Delivery & Verification Plan

### Phase 1: Core Kinematics & Monolithic Solver
1. Implement `PlateMesh2D.swift` with `MITC4GaussPoint`, `OutOfPlaneFoundationKind`, `OutOfPlanePlateConfig`, and exact CSC assembly.
2. Implement `BucklingFracture2DModel.swift` (single-layer 6-DOF + bilayer 8-DOF).
3. Add `BlockPlateSPDPreconditioner` and `solveBucklingQuasiStaticLBFGS` to [PhaseFieldLBFGSSolver.swift](../Sources/VarContCore/PhaseFieldLBFGSSolver.swift).

### Phase 2: Snapshot Measures, UI & Visualization
4. Extend `FieldSnapshot2D`, `StateExtra`, and `BranchMeasure` (`maxAbsWz`, `bendingEnergy`).
5. Add sidebar controls (thickness $h_f$, out-of-plane stiffness $k_\perp$, foundation law, cohesive peel $\Gamma_\perp$, $g_b(\alpha)$ toggle, $\epsilon_z$ imperfection seed) and Metal display modes (`w_z`, $\sigma_{\min}$, crack contour overlay).

### Phase 3: Automated Verification (`Tests/VarContCoreTests/BucklingFracture2DTests.swift`)
Every numerical claim is verified by automated tests run with `swift test -c release`:
1. **MITC4 Zero-Locking Thin-Plate Test:** Pure cylindrical bending and clamped square plate under uniform transverse load on both uniform and 18%-jittered meshes down to $h_f / h = 10^{-3}$; confirm deflection matches thin-plate Kirchhoff solution within $< 2\%$ with zero shear locking.
2. **Exact FD Gradient Parity:** Compare central finite differences ($\delta = 10^{-6}$) against analytical gradients for all DOFs `(w_f, alpha, w_z, theta_x, theta_y, w_s)` across uniform + 18%-jittered quads, all 3 foundation laws (`bilateralWinkler`, `unilateralContact`, `unilateralCohesiveDelam`), and `Periodic`/`Dirichlet`/`Natural` BCs — require max relative error $< 10^{-7}$.
3. **Analytic Wrinkling Onset & Wavelength:** Compress an undamaged periodic plate under uniaxial compression ($E_0 = (-1, 0, 0)$) with `bilateralWinkler`; verify flat state holds for $|\sigma| < |\sigma_c|$ and bifurcates above $|\sigma_c| = 2\sqrt{\tilde{D}k_\perp}$ with dominant 2D FFT wavevector matching $|q^*| = 2\pi / \lambda_{\text{wrinkle}} = (k_\perp/\tilde{D})^{1/4}$.
4. **Unilateral Contact Asymmetry:** Under `unilateralContact`, verify $\max w_z \gg |\min w_z|$ (blisters bulge upward, suppressed penetration downward).
5. **Coupled Fracture + Buckling Scenarios:**
   - **Cordill Poisson channel-crack buckling:** Coupled bilayer under uniaxial tension with compliant high-$\nu_s$ ($0.48$) / $J_2$ substrate forms parallel channel cracks and subsequently develops nonzero transverse buckles (`max |w_z| > 0.05 h_f`) in the compressive inter-crack ligaments.
   - **Pure-shear notch buckling:** Center-notched film under pure shear ($E_{12} = 1$) develops nonzero $w_z$ buckles localized cleanly in the compressive ($\sigma_{\min} < 0$) lobes around crack tips.
6. **Zero-Regression Suite:** Re-run all existing `VarContCoreTests` and confirm 100% pass with zero changes to planar 3-DOF / 5-DOF behavior.

---

## 5. Open Decisions Before Implementation

1. **Scope sequencing:** Build **6-DOF single-layer Winkler + FvK** through UI/tests first and then add the **8-DOF coupled bilayer**, or implement both **6-DOF & 8-DOF** together in `BucklingFracture2DModel` from the start (shared core)? *(Recommended: shared core for both, since `BilayerFracture2DModel` and `PhaseFieldFracture2DModel` already decouple cleanly.)*
2. **Foundation laws in Stage 1:** Include all three laws (`bilateralWinkler`, `unilateralContact`, `unilateralCohesiveDelam`) immediately, or start with `bilateralWinkler` + `unilateralContact` first?
