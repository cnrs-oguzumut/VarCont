import SwiftUI
import VarContCore

public enum ActiveStudioSheet: String, Identifiable, Sendable {
    case onboarding
    case helpGuide
    case polycrystal
    case geometry
    case damageLaw2D
    case damageLaw1D
    #if VARCONT_DIRECT_LICENSING
    case license
    #endif
    public var id: String { rawValue }
}

public enum HelpGuideTab: String, CaseIterable, Identifiable, Sendable {
    case quickStart = "Quick Start"
    case functionals = "Functionals & Substrate"
    case diagrams = "Reading Diagrams"
    case formulas = "Formula Syntax"
    case shortcuts = "Shortcuts & Exports"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .quickStart: return "sparkles"
        case .functionals: return "function"
        case .diagrams: return "chart.xyaxis.line"
        case .formulas: return "chevron.left.forwardslash.chevron.right"
        case .shortcuts: return "command"
        }
    }
}

/// First-launch interactive onboarding walkthrough (reopenable anytime via Help -> Welcome & Quick Start).
public struct OnboardingSheetView: View {
    @Bindable var vm: StudioViewModel
    let onDismiss: () -> Void
    @State private var step: Int = 0

    public init(vm: StudioViewModel, onDismiss: @escaping () -> Void) {
        self.vm = vm
        self.onDismiss = onDismiss
    }

    private let totalSteps = 4

    public var body: some View {
        VStack(spacing: 0) {
            // Top step bar
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.path.ecg.rectangle")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                    Text("Welcome to VarCont")
                        .font(.headline)
                }
                Spacer()
                Text("Step \(step + 1) of \(totalSteps)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            // Slide body
            Group {
                switch step {
                case 0: slideWelcome
                case 1: slideDiagrams
                case 2: slideInspection
                default: slideRecursionExports
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(24)

            Divider()

            // Footer navigation
            HStack(spacing: 10) {
                Button("Skip") {
                    onDismiss()
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .keyboardShortcut(.cancelAction)

                Spacer()

                // Page dots
                HStack(spacing: 6) {
                    ForEach(0..<totalSteps, id: \.self) { idx in
                        Circle()
                            .fill(idx == step ? Color.accentColor : Color.primary.opacity(0.18))
                            .frame(width: 7, height: 7)
                    }
                }

                Spacer()

                if step > 0 {
                    Button("Back") {
                        step -= 1
                    }
                    .buttonStyle(.bordered)
                }

                if step < totalSteps - 1 {
                    Button("Next") {
                        step += 1
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Run ST21 §4 Example") {
                        vm.applyPreset(.st21Sec4, autoRun: true)
                        if vm.activeSheet != nil {
                            onDismiss()
                        }
                    }
                    .buttonStyle(.bordered)

                    Button("Start Exploring") {
                        onDismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .background(Color(nsColor: .controlBackgroundColor))
        }
        .frame(width: 660, height: 470)
    }

    private var slideWelcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("1D Variational Continuation & Exact Stability")
                .font(.title2.weight(.semibold))

            Text("VarCont solves fourth-order 1D equilibrium problems from a scalar energy functional using C¹ cubic Hermite finite elements, Keller pseudo-arclength continuation, and Apple Accelerate LAPACK.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .top, spacing: 12) {
                onboardingCard(
                    icon: "arrow.left.and.right",
                    tint: .blue,
                    title: "Lagrangian & Eulerian",
                    body: "Switch between reference strain-gradient E[u] and deformed density-gradient J[X] functionals, both with optional Winkler elastic substrate (λ₂ < ∞)."
                )
                onboardingCard(
                    icon: "function",
                    tint: .orange,
                    title: "Custom AutoDiff Potentials",
                    body: "Write any smooth local energy in terms of x (where x = u' in Lagrangian or x = X' in Eulerian), such as (x^2 - 1)^2. Exact derivatives and spinodal shading update live."
                )
            }

            HStack(alignment: .top, spacing: 12) {
                onboardingCard(
                    icon: "cpu",
                    tint: .teal,
                    title: "Zero Dependencies",
                    body: "Everything runs locally on your Mac in Swift 6 + Accelerate — no Python, MATLAB, or Fortran setup required."
                )
                onboardingCard(
                    icon: "checkmark.seal",
                    tint: .green,
                    title: "Exact Morse Index n₋",
                    body: "Banded LAPACK computes the exact count of negative Hessian eigenvalues at every continuation step."
                )
            }
        }
    }

    private var slideDiagrams: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Reading Bifurcation Diagrams")
                .font(.title2.weight(.semibold))

            Text("Every curve encodes both equilibrium geometry and second-variation stability at a glance:")
                .font(.callout)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 10) {
                LegendGuideRow(symbol: .solidLine, title: "Solid curve — Linearly Stable (n₋ = 0)", detail: "All eigenvalues of the tangent stiffness K are non-negative (local or global energy minimizer).")
                LegendGuideRow(symbol: .dashedLine, title: "Dashed curve — Unstable (n₋ ≥ 1)", detail: "At least one strictly negative eigenvalue; represents a saddle / energy barrier.")
                LegendGuideRow(symbol: .circle, title: "Hollow circle (○) — Trivial Bifurcation Point", detail: "Homogeneous branch loses or regains stability along mode n.")
                LegendGuideRow(symbol: .triangle, title: "Triangle (▲) — Fold / Limit Point", detail: "Turning point where dμ/ds = 0, refined with Brent's method.")
                LegendGuideRow(symbol: .diamond, title: "Green diamond (◆) — Maxwell Point (ΔE = 0)", detail: "Stable inhomogeneous state with the same energy as the homogeneous phase.")
                LegendGuideRow(symbol: .square, title: "Amber square (■) — Secondary Bifurcation", detail: "Fredholm-verified symmetry-breaking bifurcation on a non-trivial branch.")
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private var slideInspection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Zero-Recompute Measures & Live Spatial Profiles")
                .font(.title2.weight(.semibold))

            Text("Explore a solved bifurcation tree instantaneously without re-running the solver:")
                .font(.callout)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 10) {
                bulletItem(icon: "square.grid.2x2", title: "1×1, 1×2, and 2×2 Linked Panels", text: "Pick any of 19 measures on X or Y (ΔE, E, σ/P, ‖w'‖, κ_raw, κ_H¹, Morse index n₋, max/min/contrast, boundary values) or load a preset Suite.")
                bulletItem(icon: "scope", title: "120 fps Crosshairs & Click-to-Pin", text: "Hover over any curve to stream its exact spatial field ε(X) or η(y) and deformed 1D material-bead bar in the bottom inspector. Click to pin a state.")
                bulletItem(icon: "magnifyingglass", title: "Drag to Zoom · Double-Click to Reset", text: "Drag a rectangle inside any plot to zoom in on folds or secondary BPs; double-click anywhere in the plot (or press the toolbar reset button) to restore auto-bounds.")
                bulletItem(icon: "sidebar.left", title: "Collapsible Sidebars (⌥⌘S / ⌥⌘I)", text: "Collapse the left parameter panel or right bifurcation tree whenever you want full-width diagrams.")
            }
        }
    }

    private var slideRecursionExports: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Recursive Bifurcation Trees & Publication Exports")
                .font(.title2.weight(.semibold))

            Text("Trace complex multi-stage bifurcations automatically or interactively, then export directly for papers and slides:")
                .font(.callout)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 10) {
                bulletItem(icon: "point.3.connected.trianglepath.dotted", title: "Automatic Depth 1 → 2 → 3 Exploration", text: "Set Recursion Depth to 2 (+Sec) or 3 (+Tert) to detect and trace secondary branches automatically via Fredholm verification and orthogonal switching.")
                bulletItem(icon: "hand.tap", title: "1-Click Trace & Exact Receipts", text: "In the right inspector, click Trace + / Trace − on any detected BP, toggle individual branches with the eye button, or click Exact Receipts to jump directly to any fold or Maxwell point.")
                bulletItem(icon: "square.and.arrow.up", title: "Vector PDF, 3× PNG, CSV, JSON & LaTeX", text: "Export crisp publication figures (⌘E), copy a formatted LaTeX summary table (⇧⌘L), or save full branch trajectories to CSV/JSON.")
            }
        }
    }

    private func onboardingCard(icon: String, tint: Color, title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: icon)
                .font(.callout.weight(.semibold))
                .foregroundStyle(tint)
            Text(body)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private func bulletItem(icon: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(Color.accentColor)
                .frame(width: 22, alignment: .center)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Tabbed native macOS Help & Reference Guide sheet.
public struct HelpGuideSheetView: View {
    @Bindable var vm: StudioViewModel
    let onDismiss: () -> Void

    public init(vm: StudioViewModel, onDismiss: @escaping () -> Void) {
        self.vm = vm
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("VarCont User Guide", systemImage: "book.closed")
                    .font(.headline)
                Spacer()
                Button("Reopen Welcome Tour") {
                    vm.presentSheet(.onboarding)
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                Button("Done") {
                    onDismiss()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            HStack(spacing: 0) {
                // Left topic list
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(HelpGuideTab.allCases) { tab in
                        Button {
                            vm.helpGuideTab = tab
                        } label: {
                            Label(tab.rawValue, systemImage: tab.icon)
                                .font(.callout)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(vm.helpGuideTab == tab ? Color.accentColor.opacity(0.16) : Color.clear)
                                .foregroundStyle(vm.helpGuideTab == tab ? Color.accentColor : Color.primary)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(10)
                .frame(width: 196)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))

                Divider()

                // Right scrollable content
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch vm.helpGuideTab {
                        case .quickStart: quickStartContent
                        case .functionals: functionalsContent
                        case .diagrams: diagramsContent
                        case .formulas: formulasContent
                        case .shortcuts: shortcutsContent
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(width: 780, height: 540)
    }

    private var quickStartContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Quick Start Workflow")
                .font(.title3.weight(.semibold))
            Text("1. Choose a preset from Examples & Benchmarks (or select Custom Formula under 1D Energy Functional).")
                .font(.callout)
            Text("2. Check the live W / W' / W'' preview: shaded amber marks the spinodal region (W'' < 0) where homogeneous states lose stability.")
                .font(.callout)
            Text("3. Set mesh resolution Nₑ (120–160 is fast and accurate; increase or enable grading β for sharp fronts) and Recursion Depth (1 for primary modes, 2–3 to trace secondary/tertiary BPs).")
                .font(.callout)
            Text("4. Press Run Continuation (⌘R). Hover any curve to inspect its live spatial profile and deformed 1D bar; click a point to pin it.")
                .font(.callout)
            Text("5. Switch X/Y measures on any panel instantaneously, or export Vector PDF / LaTeX / CSV / JSON from the top toolbar.")
                .font(.callout)

            HStack(spacing: 10) {
                Button("Run ST21 §4 (Lagrangian + Substrate)") {
                    vm.applyPreset(.st21Sec4, autoRun: true)
                    if vm.activeSheet != nil {
                        onDismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                Button("Run ST21 §3 (Single Localization)") {
                    vm.applyPreset(.st21Sec3, autoRun: true)
                    if vm.activeSheet != nil {
                        onDismiss()
                    }
                }
                .buttonStyle(.bordered)
            }
            .padding(.top, 4)
        }
    }

    private var functionalsContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Energy Functionals & Winkler Substrate")
                .font(.title3.weight(.semibold))

            guideBox(title: "Lagrangian Strain-Gradient (Reference Domain X ∈ [0, 1])") {
                Text("E[u] = ∫₀¹ [ f(u') + ½ λ₁² (u'')² + ½ λ₂⁻² w² ] dX")
                    .font(.system(.callout, design: .monospaced))
                Text("With u(X) = ε̄(X − ½) + w(X), homogeneous Dirichlet perturbation w(0) = w(1) = 0, natural moment-free ends w''(0) = w''(1) = 0, strain ε = u', and conjugate stress σ = dE/dε̄.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            guideBox(title: "Eulerian Density-Gradient (Deformed Domain y ∈ [0, λ])") {
                Text("J[X] = ∫₀^λ [ W(X') + ½ α (X'')² + ½ λ₂⁻² λ⁻¹ (y − λX)² ] dy + α c_sym [X'(0) + X'(λ)]")
                    .font(.system(.callout, design: .monospaced))
                Text("Mapped to fixed coordinate s = y/λ ∈ [0, 1] with X(s) = s + w(s), density η = X'(y) = (1 + w'(s))/λ > 0, and control parameter μ = p = 1/λ or μ = λ.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            guideBox(title: "Exact Material Substrate Identity in Eulerian Coordinates") {
                Text("½ λ₂⁻² ∫₀¹ (y(X) − λX)² dX  =  ½ λ₂⁻² λ² ∫₀¹ w(s)² (1 + w'(s)) ds  =  ½ λ₂⁻² λ² ∫₀¹ w(s)² ds")
                    .font(.system(.caption, design: .monospaced))
                Text("Because w(0) = w(1) = 0, the nonlinear Jacobian term ∫₀¹ w² w' ds = [w³/3]₀¹ vanishes identically. Thus the exact material Winkler foundation remains purely quadratic in w(s) in Eulerian coordinates, breaks Goldstone translation invariance, and selects finite multi-band modes (n > 1).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var diagramsContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Interpreting Diagrams, Stability & Markers")
                .font(.title3.weight(.semibold))

            VStack(alignment: .leading, spacing: 9) {
                LegendGuideRow(symbol: .solidLine, title: "Solid curve (n₋ = 0)", detail: "Linearly stable equilibrium (all eigenvalues of K ≥ 0).")
                LegendGuideRow(symbol: .dashedLine, title: "Dashed curve (n₋ ≥ 1)", detail: "Unstable equilibrium with Morse index n₋ negative eigenvalues.")
                LegendGuideRow(symbol: .circle, title: "Hollow circle (○)", detail: "Trivial bifurcation point where the homogeneous branch changes Morse index.")
                LegendGuideRow(symbol: .triangle, title: "Triangle (▲)", detail: "Brent-refined fold / limit point (dμ/ds = 0).")
                LegendGuideRow(symbol: .diamond, title: "Green diamond (◆)", detail: "Brent-refined Maxwell equal-energy crossing (ΔE = 0 on a stable segment).")
                LegendGuideRow(symbol: .square, title: "Amber square (■)", detail: "Secondary/tertiary bifurcation point verified by Fredholm ratio < 0.02.")
            }

            guideBox(title: "Three Stability Measures") {
                Text("• κ_raw = λ_min(K): smallest algebraic eigenvalue of the FEM tangent stiffness (scales as O(1/Nₑ)).\n• κ (ST21): rescaled κ_raw · Nₑ / 1000 matching the h = 10⁻³ normalization in Salman & Truskinovsky (2021).\n• κ_H¹ = λ_min(K, S): mesh-independent generalized eigenvalue in the H¹₀ strain-L² metric (enable 'Compute generalized κ_H¹' in the sidebar).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var formulasContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Custom Potential Syntax (Jet2 AutoDiff)")
                .font(.title3.weight(.semibold))
            Text("Select Custom Formula under Local Potential to compile any smooth local energy density into zero-allocation bytecode with exact 1st and 2nd derivatives. Always use x as the input variable — it automatically represents u' (strain ε) in Lagrangian mode and X' (density η > 0) in Eulerian mode.")
                .font(.callout)
                .foregroundStyle(.secondary)

            guideBox(title: "Grammar & Built-in Symbols") {
                Text("• Primary variable: x  (Lagrangian: x = u' = ε; Eulerian: x = X' = η > 0)\n• Optional aliases: eps (Lagrangian) or eta (Eulerian)\n• Operators: +  -  *  /  ^  (or **), right-associative powers (-x^2 = -(x^2), x^-2 = x^(-2))\n• Implicit multiplication: 2x, 2(x+1), (x-1)(x+1), 2sin(x)\n• Constant: pi  (use exp(...) for exponentials)\n• Functions: exp, log, ln, sqrt, sin, cos, tan, sinh, cosh, tanh, atan, abs")
                    .font(.system(.caption, design: .monospaced))
            }

            guideBox(title: "Ready-to-Try Formula Examples") {
                VStack(alignment: .leading, spacing: 6) {
                    formulaExampleRow(title: "Landau Double-Well (Lagrangian)", formula: "(x^2 - 1)^2", formulation: .lagrangian)
                    formulaExampleRow(title: "Shifted 2-Well (Lagrangian)", formula: "(x - 1)^2 * (x - 3)^2", formulation: .lagrangian)
                    formulaExampleRow(title: "ST21 Softening (Lagrangian)", formula: "x^2 / (2 + x^2)", formulation: .lagrangian)
                    formulaExampleRow(title: "Eulerian Softening (x = X' > 0)", formula: "(x - 1)^2 / (2 + (x - 1)^2)", formulation: .eulerian)
                    formulaExampleRow(title: "Parametric 2-Well (Eulerian, param a = 5)", formula: "(1 - 1/x)^2 * (x - a)^2", formulation: .eulerian, parameters: [("a", 5.0)])
                }
            }
        }
    }

    private var shortcutsContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Keyboard Shortcuts & Export Formats")
                .font(.title3.weight(.semibold))

            VStack(spacing: 6) {
                shortcutRow("Open Project (.vc)", "⌘O")
                shortcutRow("Save / Save Project As (.vc)", "⌘S / ⇧⌘S")
                shortcutRow("Run Continuation", "⌘R")
                shortcutRow("Cancel Running Solve", "⌘.")
                shortcutRow("Single / Dual / Quad Panel Layout", "⌘1 / ⌘2 / ⌘4")
                shortcutRow("Toggle Left Controls Sidebar", "⌥⌘S")
                shortcutRow("Toggle Right Bifurcation Tree Inspector", "⌥⌘I")
                shortcutRow("Export Vector PDF", "⌘E")
                shortcutRow("Copy LaTeX Summary Table", "⇧⌘L")
                shortcutRow("Open VarCont User Guide", "⌘/")
            }

            guideBox(title: "Export Formats") {
                Text("• Vector PDF: publication-ready print layout matching your active 1×1, 1×2, or 2×2 panel grid.\n• High-Res PNG (3×): crisp raster figure for slides and posters.\n• CSV Data: all branch points with all measures and fold/stability flags.\n• JSON Receipt: structured summary of trivial BPs, folds, Maxwell points, and secondary BPs.\n• LaTeX Table: ready-to-paste tabular summary of critical points.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func guideBox<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.callout.weight(.semibold))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private func formulaExampleRow(
        title: String,
        formula: String,
        formulation: FormulationKind,
        parameters: [(String, Double)] = []
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption.weight(.medium))
                Text(formula).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Use") {
                vm.applyPreset(formulation == .eulerian ? .eulerianST21 : .st21Sec3, autoRun: false)
                vm.formulation = formulation
                vm.potentialSelection = .custom
                vm.customFormula = formula
                vm.cSym = 0.0
                vm.useElasticFoundation = false
                for (pName, pVal) in parameters {
                    if let idx = vm.customParameters.firstIndex(where: { $0.name.trimmingCharacters(in: .whitespaces) == pName }) {
                        vm.customParameters[idx].name = pName
                        vm.customParameters[idx].value = pVal
                    } else {
                        vm.customParameters.append(NamedParameterItem(name: pName, value: pVal))
                    }
                }
                vm.noteUserConfigEdit()
                vm.syncScanWindowToPotential()
                vm.refreshPotentialPreview()
                onDismiss()
            }
            .controlSize(.mini)
            .buttonStyle(.bordered)
        }
    }

    private func shortcutRow(_ action: String, _ keys: String) -> some View {
        HStack {
            Text(action).font(.callout)
            Spacer()
            Text(keys)
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.14), lineWidth: 0.8))
        }
        .padding(.vertical, 2)
    }
}

private struct LegendGuideRow: View {
    enum SymbolKind { case solidLine, dashedLine, circle, triangle, diamond, square }
    let symbol: SymbolKind
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            symbolBadge
                .frame(width: 24, height: 16, alignment: .center)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption.weight(.semibold))
                Text(detail).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var symbolBadge: some View {
        switch symbol {
        case .solidLine:
            Rectangle().fill(Color.accentColor).frame(width: 20, height: 2.5)
        case .dashedLine:
            HStack(spacing: 3) {
                Rectangle().fill(Color.accentColor).frame(width: 6, height: 2.5)
                Rectangle().fill(Color.accentColor).frame(width: 6, height: 2.5)
            }
        case .circle:
            Circle().stroke(Color.primary, lineWidth: 1.8).frame(width: 9, height: 9)
        case .triangle:
            Image(systemName: "triangle.fill").font(.system(size: 10)).foregroundStyle(Color.accentColor)
        case .diamond:
            Image(systemName: "diamond.fill").font(.system(size: 10)).foregroundStyle(.green)
        case .square:
            Image(systemName: "square.fill").font(.system(size: 9)).foregroundStyle(.orange)
        }
    }
}
