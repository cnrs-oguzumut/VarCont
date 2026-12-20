# VarCont Feature Proposals & Roadmap

Saved from brainstorming after VarCont `v1.0.10` (`friends/v1.0.10-b10`), which shipped the **Parameter Sweep Pipeline GUI** and **Damage & Dissipation Law Studio**.

---

## Track A — Active Implementation Scope (`feat/crack-topology-and-sweep-compare`)

### 1. Crack-Network Topology & Fragmentation Analyzer (2D)
Turn raw 2D damage fields $\alpha(x, y)$ into quantitative, paper-ready morphological observables — both interactively in the 2D Field Viewer and automatically as Parameter Sweep summary metrics:
- **Skeletonization & crack spacing:** Extract the crack medial axis ($\alpha \ge \alpha_{\text{th}}$, default $0.5$) on both structured `QuadMesh2D` (including periodic BCs) and unstructured/carved `QuadMesh2D` domains to compute mean/std channel-crack spacing, crack orientation rose diagrams, nematic order $S_2$, and crack-tip count vs. load $\mu$.
- **Fragment / mudcrack island statistics:** Connected components of the intact region ($\alpha < \alpha_{\text{th}}$) to measure island count, fragment area distribution (mean, median, std, largest intact fraction), perimeter, equivalent diameter, circularity, and aspect ratio vs. strain.
- **Junction classification:** Detect T-junctions vs. Y-junctions (degree $\ge 3$ skeleton nodes), measure inter-branch junction angles ($90^\circ$ vs. $120^\circ$), and report Euler characteristic $\chi = V - E$ and loop counts.
- **Sweep integration:** Expose 8 key topology & fragmentation metrics (`finalFragmentCount`, `meanFragmentArea`, `largestFragmentFraction`, `meanCrackSpacing`, `crackTipCount`, `tJunctionCount`, `yJunctionCount`, `crackOrientationOrder`) directly in `SweepSummaryMetric` for 1D scaling plots, 2D heatmaps, and CSV export.

### 5. Side-by-Side Run Comparator & Scaling-Law Fits in Parameter Sweep
High-leverage analysis upgrades directly inside the Parameter Sweep Pipeline:
- **Synchronized 2-run comparator (`Compare` tab):** Pick any two completed sweep runs (or two `.vc` files, e.g., AT1 vs. Wu PF-CZM, or L-BFGS vs. PDAS) and scrub them side-by-side by step index or matched control parameter $\mu$, with an optional $\Delta = A - B$ difference map, synchronized overlay curves, and side-by-side `.mp4` export.
- **Analytical scaling fits on 1D sweep plots:** Overlay power-law ($y = A x^p$), square-root ($y = A \sqrt{x}$), inverse-sqrt ($y = A / \sqrt{x}$), or linear ($y = a + b x$) fits with displayed formula and $R^2$ directly on 1D metric plots.
- **Contour & regime overlays on 2D heatmaps:** Marching-squares iso-value contour lines and user-defined threshold boundaries on 2D parameter-grid heatmaps.

---

## Track B — Future Research Backlog

### 2. Cyclic, Non-Monotonic & Fatigue Loading Schedules
- Piecewise-linear load paths $\mu(t)$ (load → unload → reload, tension–compression cycles) and biaxial load schedules $(\mu_x(t), \mu_y(t))$.
- Secant unloading stiffness degradation $E_{\text{eff}}/E_0$, hysteresis loops, and residual plastic strain in 5-DOF elastoplastic bilayers.
- Optional Carrara / Alessi–Ulloa cumulative fatigue history variable degrading $G_c$ over load cycles for S–N and Paris-law crack growth studies.

### 3. Coupled Interfacial Delamination + Film Buckling (Bilayer / FvK)
- Add a second phase field $\beta \in [0, 1]$ on the film–substrate interface degrading shear and normal/peel interface tractions.
- Captures channel cracking → edge debonding → buckle-driven delamination (blisters and telephone-cord buckles) inside a single coupled variational formulation.

### 4. Anisotropic Fracture Toughness & Grain Cleavage (Polycrystal Studio)
- Per-grain 2-fold / 4-fold / 6-fold anisotropic fracture energy $G_c(\nabla\alpha)$ aligned to crystallographic grain orientations in Geometry & Microstructure Studio.
- Dedicated grain-boundary toughness ratio $G_c^{\text{GB}} / G_c^{\text{bulk}}$ for quantitative intergranular vs. transgranular crack-deflection studies.

### 6. Headless CLI Runner (`varcont-cli`)
- Standalone SwiftPM executable sharing `VarContCore` with zero AppKit/SwiftUI dependency to run `.vc` projects and `.vcsweep` studies headlessly over SSH / overnight or from Python/MATLAB/shell scripts.
- Deferred for now until headless scripting is needed.
