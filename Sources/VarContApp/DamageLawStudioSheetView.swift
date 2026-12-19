import SwiftUI
import AppKit
import VarContCore

private enum DamageLawPOSIXFormatters {
    static let decimal: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.maximumSignificantDigits = 8
        f.usesGroupingSeparator = false
        return f
    }()
}

/// Interactive studio sheet for selecting built-in phase-field degradation & dissipation laws
/// (`Standard`, `Borden Cubic`, `Wu PF-CZM`, `Lorentz / Hu–Dolbow`, `KKL Quartic`)
/// or entering custom symbolic `g(alpha)` and `w(alpha)` expressions with automatic `Jet2` derivatives.
public struct DamageLawStudioSheetView: View {
    @Bindable var vm: StudioViewModel
    let is1D: Bool
    let onDismiss: () -> Void

    public init(vm: StudioViewModel, is1D: Bool, onDismiss: @escaping () -> Void) {
        self.vm = vm
        self.is1D = is1D
        self.onDismiss = onDismiss
    }

    private func updateLaw(_ newVal: PhaseFieldDamageLawConfig) {
        if is1D {
            vm.pf1DDamageLaw = newVal
            let compiled = CompiledDamageLaw.resolve(
                config: newVal, pfKind: vm.pf1DKind,
                youngE: youngE, gc: gc, ell: ell
            )
            if compiled.requiresIrreversibility && !vm.pf1DIrreversible {
                vm.pf1DIrreversible = true
            }
            if newVal.kind == .custom {
                let val = compiled.validate(youngE: youngE, gc: gc, ell: ell)
                vm.formulaError = val.isValid ? nil : val.errors.joined(separator: " ")
                vm.formulaWarnings = val.warnings
            } else {
                vm.formulaError = nil
                vm.formulaWarnings = []
            }
        } else {
            vm.pfDamageLaw = newVal
            let compiled = CompiledDamageLaw.resolve(
                config: newVal, pfKind: vm.pfKind,
                youngE: youngE, gc: gc, ell: ell
            )
            if compiled.requiresIrreversibility && !vm.pfIrreversible {
                vm.pfIrreversible = true
            }
            if newVal.kind == .custom {
                let val = compiled.validate(youngE: youngE, gc: gc, ell: ell)
                vm.formulaError = val.isValid ? nil : val.errors.joined(separator: " ")
                vm.formulaWarnings = val.warnings
            } else {
                vm.formulaError = nil
                vm.formulaWarnings = []
            }
        }
        vm.noteUserConfigEdit()
    }

    private var lawBinding: Binding<PhaseFieldDamageLawConfig> {
        Binding(
            get: { is1D ? vm.pf1DDamageLaw : vm.pfDamageLaw },
            set: { updateLaw($0) }
        )
    }

    private var activeConfig: PhaseFieldDamageLawConfig {
        is1D ? vm.pf1DDamageLaw : vm.pfDamageLaw
    }

    private var activePFKind: PhaseFieldModelKind {
        is1D ? vm.pf1DKind : vm.pfKind
    }

    private var youngE: Double {
        let raw = is1D ? vm.pf1DYoungE : vm.pfYoungE
        return max(1e-6, raw.isFinite ? raw : 1.0)
    }

    private var gc: Double {
        let raw = is1D ? vm.pf1DGc : vm.pfGc
        return max(1e-8, raw.isFinite ? raw : 0.1)
    }

    private var ell: Double {
        let raw = is1D ? vm.pf1DEll : vm.pfEll
        return max(1e-4, raw.isFinite ? raw : 0.04)
    }

    private var compiledLaw: CompiledDamageLaw {
        CompiledDamageLaw.resolve(
            config: activeConfig,
            pfKind: activePFKind,
            youngE: youngE,
            gc: gc,
            ell: ell
        )
    }

    public var body: some View {
        let compiled = compiledLaw
        let validation = compiled.validate(youngE: youngE, gc: gc, ell: ell)

        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Damage & Dissipation Law Studio")
                            .font(.headline)
                        Text(is1D ? "1D Phase-Field" : "2D Phase-Field")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                    }
                    Text("Select a constitutive degradation g(α) and dissipation w(α), or enter symbolic formulas with automatic Jet2 2nd-order derivatives.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Reset to Standard") {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    lawBinding.wrappedValue = .standardQuadratic
                }
                .controlSize(.small)
                .disabled(activeConfig == .standardQuadratic)

                Button("Done") {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            // Main split body
            HSplitView {
                // Left column: live plots, admissibility & derived quantities
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        statusHeaderRow(compiled: compiled, validation: validation)

                        DamageCurvesCanvasCard(compiled: compiled)
                            .frame(height: 175)

                        DamageSlopeCanvasCard(compiled: compiled)
                            .frame(height: 145)

                        HomogeneousStressStrainCard(
                            compiled: compiled,
                            youngE: youngE,
                            gc: gc,
                            ell: ell
                        )
                        .frame(height: 165)

                        derivedSummaryCard(compiled: compiled, validation: validation)
                    }
                    .padding(14)
                }
                .frame(minWidth: 360, idealWidth: 400, maxWidth: 440)

                // Right column: preset library & parameters
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        lawSelectorSection

                        Divider()

                        lawParametersSection(compiled: compiled, validation: validation)
                    }
                    .padding(16)
                }
                .frame(minWidth: 440, idealWidth: 490)
            }
        }
        .frame(minWidth: 880, idealWidth: 940, minHeight: 620, idealHeight: 680)
    }

    // MARK: - Left Column Components

    private func statusHeaderRow(compiled: CompiledDamageLaw, validation: DamageLawValidationResult) -> some View {
        HStack(spacing: 8) {
            let statusColor: Color = !validation.isValid
                ? .red
                : (validation.warnings.isEmpty ? .green : .orange)
            let statusIcon = !validation.isValid
                ? "xmark.octagon.fill"
                : (validation.warnings.isEmpty ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
            let statusTitle = !validation.isValid
                ? "Invalid Formula"
                : (validation.warnings.isEmpty ? "Admissible Law" : "Admissible (Warnings)")

            Label(statusTitle, systemImage: statusIcon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(statusColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(statusColor.opacity(0.12))
                .clipShape(Capsule())

            Spacer()

            if is1D {
                Label("1D CPU Native", systemImage: "cpu")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.secondary.opacity(0.10))
                    .clipShape(Capsule())
            } else if compiled.supportsMetalGPU {
                Label("Metal GPU Native", systemImage: "bolt.fill")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.blue.opacity(0.10))
                    .clipShape(Capsule())
            } else {
                Label("CPU Auto-Fallback (Custom)", systemImage: "cpu")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(Capsule())
            }
        }
    }

    private func derivedSummaryCard(compiled: CompiledDamageLaw, validation: DamageLawValidationResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Derived Properties & Bounds")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                MetricCell(label: "g(0), g(1)", value: String(format: "%.3g, %.3g", validation.g0, validation.g1))
                MetricCell(label: "g'(0), g'(1)", value: String(format: "%.3g, %.3g", validation.gPrime0, validation.gPrime1))
                MetricCell(label: "w(0), w(1)", value: String(format: "%.3g, %.3g", validation.w0, validation.w1))
                MetricCell(label: "Irreversible α̇≥0", value: compiled.requiresIrreversibility ? "Enforced (w'(0)>0)" : "Optional")

                ForEach(validation.derivedParameters) { item in
                    MetricCell(label: item.label, value: item.value)
                }
            }

            if !validation.errors.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(validation.errors, id: \.self) { err in
                        Label(err, systemImage: "xmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            if !validation.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(validation.warnings, id: \.self) { warn in
                        Label(warn, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.03))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    // MARK: - Right Column Controls

    private var lawSelectorSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Degradation Law Family")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(PhaseFieldDamageLawKind.allCases) { kind in
                    let isSelected = activeConfig.kind == kind
                    Button {
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        var cfg = activeConfig
                        cfg.kind = kind
                        lawBinding.wrappedValue = cfg
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(kind.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                                    .lineLimit(1)
                                Spacer()
                                if !kind.supportsMetalGPU {
                                    Text("CPU")
                                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(Color.orange.opacity(0.12))
                                        .clipShape(Capsule())
                                } else if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            Text(kind.citationSummary)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(isSelected ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.03))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(isSelected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: isSelected ? 1.5 : 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func lawParametersSection(compiled: CompiledDamageLaw, validation: DamageLawValidationResult) -> some View {
        switch activeConfig.kind {
        case .standardQuadratic:
            VStack(alignment: .leading, spacing: 8) {
                Text("Standard Quadratic Degradation")
                    .font(.subheadline.weight(.semibold))
                Text("Uses g(α) = (1 − α)² paired with the main sidebar \(activePFKind == .at1 ? "AT1 (w(α)=α, c_w=8/3)" : "AT2 (w(α)=α², c_w=2)") dissipation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

        case .bordenCubic:
            VStack(alignment: .leading, spacing: 10) {
                Text("Borden et al. (2016) Cubic Degradation")
                    .font(.subheadline.weight(.semibold))
                Text("g(α) = (s − 2)(1 − α)³ + (3 − s)(1 − α)² gives initial slope g'(0) = −s while maintaining g'(1) = 0.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Text("Initial slope s")
                        .font(.callout)
                        .frame(width: 110, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { activeConfig.bordenS },
                            set: { v in
                                var cfg = activeConfig
                                cfg.bordenS = v
                                lawBinding.wrappedValue = cfg
                            }
                        ),
                        in: 0.02...3.0
                    )
                    TextField("", value: Binding(
                        get: { activeConfig.bordenS },
                        set: { v in
                            var cfg = activeConfig
                            cfg.bordenS = min(3.0, max(1e-4, v.isFinite ? v : cfg.bordenS))
                            lawBinding.wrappedValue = cfg
                        }
                    ), formatter: DamageLawPOSIXFormatters.decimal)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 72)
                    .monospacedDigit()
                }

                HStack(spacing: 6) {
                    Text("Presets:")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    ForEach([0.05, 0.1, 0.5, 1.0, 2.0], id: \.self) { sVal in
                        Button("s=\(String(format: "%g", sVal))") {
                            NSApp.keyWindow?.makeFirstResponder(nil)
                            var cfg = activeConfig
                            cfg.bordenS = sVal
                            lawBinding.wrappedValue = cfg
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)
                    }
                }

                Text("Paired with main sidebar AT1 / AT2 local dissipation w(α) (currently \(activePFKind == .at1 ? "AT1: w=α" : "AT2: w=α²")).")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

        case .wuPFCZM:
            VStack(alignment: .leading, spacing: 10) {
                Text("Wu (JMPS 2017) PF-CZM Cohesive Law")
                    .font(.subheadline.weight(.semibold))
                Text("Separates tensile strength σ_c from length scale ℓ via w(α) = 2α − α² (c_w = π) and a₁ = 4 E₀ G_c / (π ℓ σ_c²). Automatically overrides AT1/AT2 and enforces irreversibility α̇ ≥ 0.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Target Softening Curve")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Softening", selection: Binding(
                        get: { activeConfig.wuSoftening },
                        set: { v in
                            var cfg = activeConfig
                            cfg.wuSoftening = v
                            lawBinding.wrappedValue = cfg
                        }
                    )) {
                        ForEach(WuSofteningKind.allCases) { kind in
                            Text(kind == .cornelissen ? "Cornelissen" : kind.rawValue).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                }

                HStack(spacing: 10) {
                    Text("Tensile strength σ_c")
                        .font(.callout)
                    Spacer()
                    TextField("", value: Binding(
                        get: { activeConfig.wuSigmaC },
                        set: { v in
                            var cfg = activeConfig
                            cfg.wuSigmaC = max(1e-6, v.isFinite ? v : cfg.wuSigmaC)
                            lawBinding.wrappedValue = cfg
                        }
                    ), formatter: DamageLawPOSIXFormatters.decimal)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                    .monospacedDigit()
                }

                if let lmax = validation.ellMax {
                    Text(String(format: "Current model: E = %.4g, G_c = %.4g, ℓ = %.4g  ·  ℓ_max ≈ %.4g", youngE, gc, ell, lmax))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(ell > lmax ? .orange : .secondary)
                }
            }

        case .lorentzHuDolbow:
            VStack(alignment: .leading, spacing: 10) {
                Text("Lorentz (2011) / Hu–Dolbow (CMAME 2020)")
                    .font(.subheadline.weight(.semibold))
                Text("g(α; p) = (1 − α)² / ((1 − α)² + m α (1 + p α)) paired with AT1 dissipation w(α) = α (c_w = 8/3), yielding length-scale-insensitive critical energy ψ_c when m = 3 G_c / (8 ℓ ψ_c) and ℓ ≤ ℓ_max = 3 G_c / (8 (p + 2) ψ_c).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Picker("Parameterization", selection: Binding(
                    get: { activeConfig.lorentzMode },
                    set: { v in
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        var cfg = activeConfig
                        cfg.lorentzMode = v
                        lawBinding.wrappedValue = cfg
                    }
                )) {
                    ForEach(LorentzParamMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .controlSize(.small)

                if activeConfig.lorentzMode == .physicalPsiC {
                    HStack(spacing: 10) {
                        Text("Critical energy ψ_c")
                            .font(.callout)
                        Spacer()
                        TextField("", value: Binding(
                            get: { activeConfig.lorentzPsiC },
                            set: { v in
                                var cfg = activeConfig
                                cfg.lorentzPsiC = max(1e-9, v.isFinite ? v : cfg.lorentzPsiC)
                                lawBinding.wrappedValue = cfg
                            }
                        ), formatter: DamageLawPOSIXFormatters.decimal)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 110)
                        .monospacedDigit()
                    }
                    let sigC = sqrt(2.0 * youngE * max(1e-9, activeConfig.lorentzPsiC))
                    Text(String(format: "Equivalent uniaxial nucleation strength σ_c = √(2 E ψ_c) ≈ %.4g", sigC))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 10) {
                        Text("Rational slope m")
                            .font(.callout)
                        Spacer()
                        TextField("", value: Binding(
                            get: { activeConfig.lorentzM },
                            set: { v in
                                var cfg = activeConfig
                                cfg.lorentzM = max(1e-4, v.isFinite ? v : cfg.lorentzM)
                                lawBinding.wrappedValue = cfg
                            }
                        ), formatter: DamageLawPOSIXFormatters.decimal)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 110)
                        .monospacedDigit()
                    }
                }

                HStack(spacing: 10) {
                    Text("Shape exponent p (≥ 1)")
                        .font(.callout)
                    Spacer()
                    TextField("", value: Binding(
                        get: { activeConfig.lorentzP },
                        set: { v in
                            var cfg = activeConfig
                            cfg.lorentzP = max(1.0, v.isFinite ? v : cfg.lorentzP)
                            lawBinding.wrappedValue = cfg
                        }
                    ), formatter: DamageLawPOSIXFormatters.decimal)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                    .monospacedDigit()
                }
                HStack(spacing: 6) {
                    Text("Hu–Dolbow values:")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    ForEach([1.0, 2.0, 3.0], id: \.self) { pVal in
                        Button("p = \(Int(pVal))") {
                            NSApp.keyWindow?.makeFirstResponder(nil)
                            var cfg = activeConfig
                            cfg.lorentzP = pVal
                            lawBinding.wrappedValue = cfg
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)
                    }
                }
            }

        case .kklQuartic:
            VStack(alignment: .leading, spacing: 8) {
                Text("Karma–Kessler–Levine (2001) Quartic Law")
                    .font(.subheadline.weight(.semibold))
                Text("g(α) = 4(1 − α)³ − 3(1 − α)⁴ satisfies g(0) = 1, g(1) = 0, g'(0) = 0, g''(0) = −12, and g'(1) = 0. Paired with AT2 (w(α)=α²) it gives an undamaged elastic phase up to the spinodal threshold ψ_+ = M / 6 without a linear α-term.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

        case .custom:
            customFormulaEditor
        }
    }

    private func paramNameBinding(for id: UUID) -> Binding<String> {
        Binding(
            get: {
                activeConfig.customParameters.first(where: { $0.id == id })?.name ?? ""
            },
            set: { newName in
                var cfg = activeConfig
                guard let idx = cfg.customParameters.firstIndex(where: { $0.id == id }) else { return }
                cfg.customParameters[idx].name = newName
                lawBinding.wrappedValue = cfg
            }
        )
    }

    private func paramValueBinding(for id: UUID) -> Binding<Double> {
        Binding(
            get: {
                activeConfig.customParameters.first(where: { $0.id == id })?.value ?? 1.0
            },
            set: { newValue in
                guard newValue.isFinite else { return }
                var cfg = activeConfig
                guard let idx = cfg.customParameters.firstIndex(where: { $0.id == id }) else { return }
                cfg.customParameters[idx].value = newValue
                lawBinding.wrappedValue = cfg
            }
        )
    }

    private var customFormulaEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Custom Symbolic Degradation & Dissipation")
                .font(.subheadline.weight(.semibold))

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "function")
                    .foregroundStyle(Color.accentColor)
                Text("Exact 1st and 2nd derivatives g'(α), g''(α), w'(α), w''(α) are computed automatically using Jet2 hyper-dual autodiff. Variable name: a (or alpha, d). Runs on multi-core CPU automatically.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .background(Color.accentColor.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 4) {
                Text("Degradation g(α)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField("e.g. (1 - a)^2", text: Binding(
                    get: { activeConfig.customGFormula },
                    set: { s in
                        var cfg = activeConfig
                        cfg.customGFormula = s
                        lawBinding.wrappedValue = cfg
                    }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(.callout, design: .monospaced))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Local Dissipation w(α)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("Local Dissipation", selection: Binding(
                    get: { activeConfig.customWMode },
                    set: { mode in
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        var cfg = activeConfig
                        cfg.customWMode = mode
                        lawBinding.wrappedValue = cfg
                    }
                )) {
                    ForEach(PhaseFieldDissipationOverride.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
            }

            if activeConfig.customWMode == .customFormula {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Custom w(α) (c_w integrated via 32-pt Gauss–Legendre s=t²)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("e.g. 2*a - a^2", text: Binding(
                        get: { activeConfig.customWFormula },
                        set: { s in
                            var cfg = activeConfig
                            cfg.customWFormula = s
                            lawBinding.wrappedValue = cfg
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.callout, design: .monospaced))
                }
            }

            // Quick symbolic templates
            VStack(alignment: .leading, spacing: 4) {
                Text("Examples")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Button("Borden s=0.1") {
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        var cfg = activeConfig
                        cfg.customGFormula = "(s - 2)*(1 - a)^3 + (3 - s)*(1 - a)^2"
                        cfg.customWMode = .followModelKind
                        cfg.customParameters = [DamageLawParameter(name: "s", value: 0.1)]
                        lawBinding.wrappedValue = cfg
                    }
                    Button("Hu–Dolbow m=5") {
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        var cfg = activeConfig
                        cfg.customGFormula = "(1 - a)^2 / ((1 - a)^2 + m*a*(1 + p*a))"
                        cfg.customWMode = .customFormula
                        cfg.customWFormula = "a"
                        cfg.customParameters = [
                            DamageLawParameter(name: "m", value: 5.0),
                            DamageLawParameter(name: "p", value: 1.0)
                        ]
                        lawBinding.wrappedValue = cfg
                    }
                    Button("Cubic Wu-like") {
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        var cfg = activeConfig
                        cfg.customGFormula = "(1 - a)^2 / ((1 - a)^2 + k*a*(1 - 0.5*a))"
                        cfg.customWMode = .wuQuadratic
                        cfg.customParameters = [DamageLawParameter(name: "k", value: 4.0)]
                        lawBinding.wrappedValue = cfg
                    }
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)
            }

            // Named scalar parameters table (keyed by UUID)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Symbolic Parameters")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        var cfg = activeConfig
                        let existing = Set(cfg.customParameters.map(\.name))
                        var idx = 1
                        while existing.contains("c\(idx)") { idx += 1 }
                        cfg.customParameters.append(DamageLawParameter(name: "c\(idx)", value: 1.0))
                        lawBinding.wrappedValue = cfg
                    } label: {
                        Label("Add Param", systemImage: "plus")
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                }

                if activeConfig.customParameters.isEmpty {
                    Text("No custom parameters defined. Click Add Param to reference symbols like k, m, p inside g(α) or w(α).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(activeConfig.customParameters) { param in
                        HStack(spacing: 8) {
                            TextField("name", text: paramNameBinding(for: param.id))
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.caption, design: .monospaced))
                                .frame(width: 90)

                            Text("=")
                                .foregroundStyle(.secondary)

                            TextField("value", value: paramValueBinding(for: param.id), formatter: DamageLawPOSIXFormatters.decimal)
                                .textFieldStyle(.roundedBorder)
                                .monospacedDigit()

                            Button(role: .destructive) {
                                NSApp.keyWindow?.makeFirstResponder(nil)
                                var cfg = activeConfig
                                cfg.customParameters.removeAll { $0.id == param.id }
                                lawBinding.wrappedValue = cfg
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Helper Subviews & Live Canvas Plots

private struct MetricCell: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .lineLimit(1)
        }
    }
}

private struct DamageCurvesCanvasCard: View {
    let compiled: CompiledDamageLaw

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("g(α) & w(α) on [0, 1]")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 8) {
                    Label("g(α)", systemImage: "minus")
                        .font(.caption2)
                        .foregroundStyle(.blue)
                    Label("w(α)", systemImage: "minus")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Text("ref (1−α)²")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Canvas { ctx, size in
                let padL: CGFloat = 34
                let padR: CGFloat = 8
                let padT: CGFloat = 8
                let padB: CGFloat = 16
                let w = max(1, size.width - padL - padR)
                let h = max(1, size.height - padT - padB)

                let rect = CGRect(x: padL, y: padT, width: w, height: h)
                let rectPath = Path(rect)
                ctx.stroke(rectPath, with: .color(.primary.opacity(0.15)), lineWidth: 1)

                func pt(_ a: Double, _ y: Double) -> CGPoint {
                    let cy = min(1.25, max(-0.20, y))
                    let xPx = padL + CGFloat(a) * w
                    let yPx = padT + CGFloat(1.0 - (cy + 0.05) / 1.15) * h
                    return CGPoint(x: xPx, y: yPx)
                }

                let n = 120
                ctx.drawLayer { layer in
                    layer.clip(to: rectPath)

                    var base0 = Path()
                    base0.move(to: pt(0, 0))
                    base0.addLine(to: pt(1, 0))
                    layer.stroke(base0, with: .color(.primary.opacity(0.18)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))

                    var refPath = Path()
                    for i in 0...n {
                        let a = Double(i) / Double(n)
                        let p = pt(a, (1.0 - a) * (1.0 - a))
                        if i == 0 { refPath.move(to: p) } else { refPath.addLine(to: p) }
                    }
                    layer.stroke(refPath, with: .color(.secondary.opacity(0.4)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                    var wPath = Path()
                    var wStarted = false
                    for i in 0...n {
                        let a = Double(i) / Double(n)
                        let val = compiled.evalW(a).v
                        guard val.isFinite else {
                            wStarted = false
                            continue
                        }
                        let p = pt(a, val)
                        if !wStarted {
                            wPath.move(to: p)
                            wStarted = true
                        } else {
                            wPath.addLine(to: p)
                        }
                    }
                    layer.stroke(wPath, with: .color(.orange), lineWidth: 1.8)

                    var gPath = Path()
                    var gStarted = false
                    for i in 0...n {
                        let a = Double(i) / Double(n)
                        let val = compiled.evalG(a).v
                        guard val.isFinite else {
                            gStarted = false
                            continue
                        }
                        let p = pt(a, val)
                        if !gStarted {
                            gPath.move(to: p)
                            gStarted = true
                        } else {
                            gPath.addLine(to: p)
                        }
                    }
                    layer.stroke(gPath, with: .color(.blue), lineWidth: 2.0)
                }

                ctx.draw(Text("1").font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary),
                         at: CGPoint(x: padL - 4, y: pt(0, 1).y), anchor: .trailing)
                ctx.draw(Text("0").font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary),
                         at: CGPoint(x: padL - 4, y: pt(0, 0).y), anchor: .trailing)
            }
            .background(Color.primary.opacity(0.02))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }
}

private struct DamageSlopeCanvasCard: View {
    let compiled: CompiledDamageLaw

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Degradation Slope g'(α)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Canvas { ctx, size in
                let padL: CGFloat = 46
                let padR: CGFloat = 8
                let padT: CGFloat = 8
                let padB: CGFloat = 14
                let w = max(1, size.width - padL - padR)
                let h = max(1, size.height - padT - padB)

                let rect = CGRect(x: padL, y: padT, width: w, height: h)
                let rectPath = Path(rect)
                ctx.stroke(rectPath, with: .color(.primary.opacity(0.15)), lineWidth: 1)

                let n = 120
                var samples: [Double] = []
                samples.reserveCapacity(n + 1)
                var minY = -2.0
                var maxY = 0.2
                for i in 0...n {
                    let a = Double(i) / Double(n)
                    let d1 = compiled.evalG(a).d1
                    if d1.isFinite {
                        let clipped = min(500.0, max(-500.0, d1))
                        samples.append(clipped)
                        minY = min(minY, clipped)
                        maxY = max(maxY, clipped)
                    } else {
                        samples.append(.nan)
                    }
                }
                let span = max(0.5, maxY - minY)
                minY -= 0.08 * span
                maxY += 0.08 * span

                func pt(_ a: Double, _ y: Double) -> CGPoint {
                    let xPx = padL + CGFloat(a) * w
                    let yPx = padT + CGFloat(1.0 - (y - minY) / (maxY - minY)) * h
                    return CGPoint(x: xPx, y: yPx)
                }

                ctx.drawLayer { layer in
                    layer.clip(to: rectPath)

                    var zLine = Path()
                    zLine.move(to: pt(0, 0))
                    zLine.addLine(to: pt(1, 0))
                    layer.stroke(zLine, with: .color(.primary.opacity(0.22)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))

                    var gpPath = Path()
                    var started = false
                    for i in 0...n {
                        let a = Double(i) / Double(n)
                        let y = samples[i]
                        guard y.isFinite else {
                            started = false
                            continue
                        }
                        let p = pt(a, y)
                        if !started {
                            gpPath.move(to: p)
                            started = true
                        } else {
                            gpPath.addLine(to: p)
                        }
                    }
                    layer.stroke(gpPath, with: .color(.purple), lineWidth: 1.8)
                }

                let minLabelY = padT + h - 4
                let zeroY = pt(0, 0).y
                ctx.draw(Text(String(format: "%.2g", minY)).font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary),
                         at: CGPoint(x: padL - 4, y: minLabelY), anchor: .trailing)
                if abs(zeroY - minLabelY) >= 11 && zeroY >= padT + 4 && zeroY <= padT + h {
                    ctx.draw(Text("0").font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary),
                             at: CGPoint(x: padL - 4, y: zeroY), anchor: .trailing)
                }
            }
            .background(Color.primary.opacity(0.02))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }
}

private struct HomogeneousStressStrainCard: View {
    let compiled: CompiledDamageLaw
    let youngE: Double
    let gc: Double
    let ell: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("1D Homogeneous σ(ε)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("solid: strain-ctrl · dashed: eqm w/ snap-back")
                    .font(.system(size: 8.5))
                    .foregroundStyle(.secondary)
            }

            Canvas { ctx, size in
                let padL: CGFloat = 46
                let padR: CGFloat = 8
                let padT: CGFloat = 8
                let padB: CGFloat = 14
                let w = max(1, size.width - padL - padR)
                let h = max(1, size.height - padT - padB)
                let rect = CGRect(x: padL, y: padT, width: w, height: h)
                let rectPath = Path(rect)
                ctx.stroke(rectPath, with: .color(.primary.opacity(0.15)), lineWidth: 1)

                let bigM = gc / max(1e-18, compiled.cw * ell)
                let psiT = compiled.elasticThresholdPsi(gc: gc, ell: ell)
                let refPsi = (psiT > 1e-12 && psiT.isFinite) ? psiT : bigM
                let epsScale = sqrt(2.0 * refPsi / youngE)
                let epsMaxPlot = max(1e-6, 2.6 * epsScale)

                // Parametric equilibrium curve (alpha in (0, 0.99))
                var eqPts: [(eps: Double, sig: Double)] = []
                for i in 1...140 {
                    let a = 0.99 * Double(i) / 140.0
                    let gEv = compiled.evalG(a)
                    let wEv = compiled.evalW(a)
                    if gEv.isFinite && wEv.isFinite && gEv.d1 < -1e-12 && wEv.d1 >= 0.0 {
                        let psiP = (bigM * wEv.d1) / (-gEv.d1)
                        let eps = sqrt(2.0 * psiP / youngE)
                        let sig = max(0.0, gEv.v * youngE * eps)
                        if eps.isFinite && sig.isFinite && eps <= epsMaxPlot * 1.4 {
                            eqPts.append((eps, sig))
                        }
                    }
                }

                // Strain-controlled loading curve
                var scPts: [(eps: Double, sig: Double)] = []
                let nSteps = 120
                for i in 0...nSteps {
                    let eps = epsMaxPlot * Double(i) / Double(nSteps)
                    let psiP = 0.5 * youngE * eps * eps
                    let hom = compiled.homogeneousAlpha(psiPlus: psiP, gc: gc, ell: ell)
                    let gVal = compiled.evalG(hom.alpha).v
                    let snappedFull = hom.immediateLocalInstability && hom.alpha <= 1e-12
                    let sig = (snappedFull || !gVal.isFinite) ? 0.0 : max(0.0, gVal * youngE * eps)
                    scPts.append((eps, sig))
                }

                let rawMax = max(eqPts.map(\.sig).max() ?? 0.0, scPts.map(\.sig).max() ?? 0.0)
                let maxSig = (rawMax.isFinite && rawMax > 1e-6) ? (rawMax * 1.12) : 1.0

                func pt(_ eps: Double, _ sig: Double) -> CGPoint {
                    let cx = eps / epsMaxPlot
                    let cy = sig / maxSig
                    return CGPoint(x: padL + CGFloat(cx) * w, y: padT + CGFloat(1.0 - cy) * h)
                }

                ctx.drawLayer { layer in
                    layer.clip(to: rectPath)

                    if eqPts.count >= 2 {
                        var eqPath = Path()
                        for (idx, p0) in eqPts.enumerated() {
                            let p = pt(p0.eps, p0.sig)
                            if idx == 0 { eqPath.move(to: p) } else { eqPath.addLine(to: p) }
                        }
                        layer.stroke(eqPath, with: .color(.secondary.opacity(0.65)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    }

                    if scPts.count >= 2 {
                        var scPath = Path()
                        for (idx, p0) in scPts.enumerated() {
                            let p = pt(p0.eps, p0.sig)
                            if idx == 0 { scPath.move(to: p) } else { scPath.addLine(to: p) }
                        }
                        layer.stroke(scPath, with: .color(.teal), lineWidth: 1.9)
                    }
                }

                ctx.draw(Text(String(format: "%.2g", maxSig / 1.12)).font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary),
                         at: CGPoint(x: padL - 4, y: padT + 6), anchor: .trailing)
                ctx.draw(Text("0").font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary),
                         at: CGPoint(x: padL - 4, y: padT + h - 4), anchor: .trailing)
            }
            .background(Color.primary.opacity(0.02))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }
}
