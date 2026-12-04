import SwiftUI
import VarContCore

/// Left inspector sidebar: Presets, Formulation & Custom Potential Editor (with live W/W'/W'' mini-plot),
/// Physical Parameters, Mesh, and Recursive Continuation controls.
public struct SidebarInspector: View {
    @Bindable var vm: StudioViewModel

    public init(vm: StudioViewModel) {
        self.vm = vm
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    presetSection
                    potentialSection
                    physicsAndMeshSection
                    recursionAndContinuationSection
                }
                .padding(14)
            }

            Divider()
            RunFooterBar(vm: vm)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: vm.customFormula) { _, _ in
            vm.noteUserConfigEdit()
            vm.refreshPotentialPreview()
        }
        .onChange(of: vm.customParameters) { _, _ in vm.refreshPotentialPreview() }
        .onChange(of: vm.twoWellA) { _, _ in
            vm.noteUserConfigEdit()
            vm.syncScanWindowToPotential()
            vm.refreshPotentialPreview()
        }
        .onChange(of: vm.lam1) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.lam2) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.useElasticFoundation) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.alpha) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.cSym) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.ne) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.meshBeta) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.meshCenterGraded) { _, _ in vm.noteUserConfigEdit() }
    }

    // MARK: - 1. Examples & Benchmarks

    private var presetSection: some View {
        SidebarCard(title: "Examples & Benchmarks", icon: "sparkles") {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Example", selection: Binding<BuiltinPreset?>(
                    get: { vm.selectedPreset },
                    set: { newVal in
                        if let p = newVal {
                            vm.applyPreset(p, autoRun: false)
                        }
                    }
                )) {
                    if vm.selectedPreset == nil {
                        Text("Custom Configuration").tag(BuiltinPreset?.none)
                        Divider()
                    }
                    Section("Lagrangian Strain-Gradient") {
                        Text(BuiltinPreset.st21Sec3.rawValue).tag(Optional(BuiltinPreset.st21Sec3))
                        Text(BuiltinPreset.st21Sec4.rawValue).tag(Optional(BuiltinPreset.st21Sec4))
                    }
                    Section("Eulerian Density-Gradient") {
                        Text(BuiltinPreset.eulerianBuriedATW.rawValue).tag(Optional(BuiltinPreset.eulerianBuriedATW))
                        Text(BuiltinPreset.eulerianST21.rawValue).tag(Optional(BuiltinPreset.eulerianST21))
                        Text(BuiltinPreset.eulerianSignSym.rawValue).tag(Optional(BuiltinPreset.eulerianSignSym))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)

                Text(vm.selectedPreset?.subtitle ?? (vm.formulation == .eulerian
                    ? "Custom Eulerian density-gradient configuration"
                    : "Custom Lagrangian strain-gradient configuration"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 2. 1D Energy Functional & Local Potential

    private var potentialSection: some View {
        SidebarCard(title: "1D Energy Functional", icon: "function") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Energy Class", selection: Binding(
                    get: { vm.formulation },
                    set: { newVal in
                        if vm.formulation != newVal {
                            vm.formulation = newVal
                            vm.handleFormulationChanged()
                        }
                    }
                )) {
                    Text("Lagrangian Strain-Gradient").tag(FormulationKind.lagrangian)
                    Text("Eulerian Density-Gradient").tag(FormulationKind.eulerian)
                }
                .pickerStyle(.menu)

                EnergyFunctionalFormulaCard(
                    formulation: vm.formulation,
                    useElasticFoundation: vm.useElasticFoundation,
                    cSym: vm.cSym,
                    eulerianParam: vm.eulerianParam
                )

                Picker("Local Potential", selection: Binding(
                    get: { vm.potentialSelection },
                    set: { newVal in
                        vm.potentialSelection = newVal
                        vm.handlePotentialChanged()
                    }
                )) {
                    ForEach(PotentialSelection.compatible(with: vm.formulation)) { pot in
                        Text(pot.rawValue).tag(pot)
                    }
                }
                .pickerStyle(.menu)

                if vm.potentialSelection == .smooth2Well {
                    LabeledNumberRow(label: "Well separation a", value: $vm.twoWellA)
                }

                if vm.potentialSelection == .custom {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 4) {
                            Text(vm.formulation == .eulerian ? "W(x)  ·  x = X' (density > 0)" : "f(x)  ·  x = u' (strain)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Menu {
                                if vm.formulation == .lagrangian {
                                    Button("Landau Double-Well: (x^2 - 1)^2") {
                                        applyCustomExample("(x^2 - 1)^2")
                                    }
                                    Button("Shifted 2-Well: (x - 1)^2 * (x - 3)^2") {
                                        applyCustomExample("(x - 1)^2 * (x - 3)^2")
                                    }
                                    Button("Softening (ST21): x^2 / (2 + x^2)") {
                                        applyCustomExample("x^2 / (2 + x^2)")
                                    }
                                } else {
                                    Button("Smooth 2-Well: (1 - 1/x)^2 * (x - a)^2") {
                                        applyCustomExample("(1 - 1/x)^2 * (x - a)^2", params: [("a", 5.0)])
                                    }
                                    Button("Softening: (x - 1)^2 / (2 + (x - 1)^2)") {
                                        applyCustomExample("(x - 1)^2 / (2 + (x - 1)^2)")
                                    }
                                    Button("Double-Well: (x - 1)^2 * (x - 3)^2") {
                                        applyCustomExample("(x - 1)^2 * (x - 3)^2")
                                    }
                                }
                            } label: {
                                Text("Examples")
                                    .font(.caption2.weight(.medium))
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }

                        TextField(vm.formulation == .eulerian ? "e.g. (1 - 1/x)^2 * (x - a)^2" : "e.g. (x^2 - 1)^2", text: $vm.customFormula)
                            .font(.system(.callout, design: .monospaced))
                            .textFieldStyle(.roundedBorder)

                        Text("Variable: x (also accepts \(vm.formulation == .eulerian ? "eta" : "eps")) · Exact AutoDiff 1st & 2nd derivatives · Fns: exp, log, sqrt, sin, cos, tanh")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)

                        if let err = vm.formulaError {
                            Label(err, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }

                        ForEach(vm.formulaWarnings, id: \.self) { warn in
                            Label(warn, systemImage: "info.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        // Dynamic named parameters
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Named Parameters")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button {
                                    let nextChar = ["c", "d", "k", "m", "q"].first { ch in
                                        !vm.customParameters.contains { $0.name == ch }
                                    } ?? "p\(vm.customParameters.count + 1)"
                                    vm.customParameters.append(NamedParameterItem(name: nextChar, value: 1.0))
                                    vm.noteUserConfigEdit()
                                } label: {
                                    Image(systemName: "plus.circle")
                                }
                                .buttonStyle(.plain)
                                .help("Add named parameter")
                            }

                            ForEach(vm.customParameters) { item in
                                HStack(spacing: 6) {
                                    TextField("name", text: vm.bindingForCustomParamName(id: item.id))
                                        .font(.system(.caption, design: .monospaced))
                                        .frame(width: 44)
                                        .textFieldStyle(.roundedBorder)
                                    Text("=")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    TextField("val", value: vm.bindingForCustomParamValue(id: item.id), formatter: POSIXFormatters.decimal)
                                        .font(.system(.caption, design: .monospaced))
                                        .textFieldStyle(.roundedBorder)
                                    Button {
                                        vm.customParameters.removeAll { $0.id == item.id }
                                        vm.noteUserConfigEdit()
                                    } label: {
                                        Image(systemName: "minus.circle")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                // Live mini-plot of W, W', W'' highlighting spinodal region (W'' < 0)
                if let preview = vm.potentialPreview {
                    PotentialMiniPlotView(preview: preview)
                        .frame(height: 82)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.10), lineWidth: 1))
                }
            }
        }
    }

    // MARK: - 3. Parameters & Hermite Mesh

    private var physicsAndMeshSection: some View {
        SidebarCard(title: "Parameters & C¹ Hermite Mesh", icon: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 8) {
                if vm.formulation == .lagrangian {
                    LabeledNumberRow(label: "Gradient scale λ₁", value: $vm.lam1)
                    Toggle("Winkler foundation (λ₂ < ∞)", isOn: $vm.useElasticFoundation)
                        .font(.callout)
                    if vm.useElasticFoundation {
                        LabeledNumberRow(label: "Foundation scale λ₂", value: $vm.lam2)
                    }
                } else {
                    LabeledNumberRow(label: "Gradient coeff α (α̂)", value: $vm.alpha)
                    Toggle("Winkler foundation (λ₂ < ∞)", isOn: $vm.useElasticFoundation)
                        .font(.callout)
                    if vm.useElasticFoundation {
                        LabeledNumberRow(label: "Foundation scale λ₂", value: $vm.lam2)
                    }
                    LabeledNumberRow(label: "Boundary tilt c_sym", value: $vm.cSym)
                    Picker("Parameter μ", selection: Binding(
                        get: { vm.eulerianParam },
                        set: { newVal in
                            if vm.eulerianParam != newVal {
                                vm.eulerianParam = newVal
                                vm.noteUserConfigEdit()
                                vm.syncScanWindowToPotential()
                            }
                        }
                    )) {
                        ForEach(EulerianParameterKind.allCases, id: \.self) { pk in
                            Text(pk.rawValue).tag(pk)
                        }
                    }
                    .pickerStyle(.segmented)
                    if vm.cSym > 0.0 {
                        LabeledNumberRow(label: "Initial μ₀ (unfolded)", value: $vm.initialMuUnfolded)
                    }
                }

                Divider().padding(.vertical, 2)

                HStack {
                    Text("Elements Nₑ")
                        .font(.callout)
                    Spacer()
                    TextField("", value: $vm.ne, formatter: POSIXFormatters.integer)
                        .font(.system(.callout, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .frame(width: 58)
                        .textFieldStyle(.roundedBorder)
                    Stepper("", value: $vm.ne, in: 20...400, step: 20)
                        .labelsHidden()
                }

                HStack {
                    Text("Mesh grading β")
                        .font(.callout)
                    Spacer()
                    Slider(value: $vm.meshBeta, in: 0.0...2.5, step: 0.1)
                        .frame(width: 90)
                    Text(String(format: "%.1f", vm.meshBeta))
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 28, alignment: .trailing)
                }

                if vm.meshBeta > 0.0 {
                    Picker("Clustering", selection: $vm.meshCenterGraded) {
                        Text("Boundaries").tag(false)
                        Text("Center").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
    }

    // MARK: - 4. Unified Continuation Engine

    private var recursionAndContinuationSection: some View {
        SidebarCard(title: "Continuation Engine", icon: "point.3.connected.trianglepath.dotted") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Unified Keller arclength · Exact Morse index")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text("Recursion Depth")
                        .font(.callout)
                    Spacer()
                    Picker("", selection: $vm.maxDepth) {
                        Text("1 (Prim)").tag(1)
                        Text("2 (+Sec)").tag(2)
                        Text("3 (+Tert)").tag(3)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 175)
                }

                HStack {
                    Text("Primary modes")
                        .font(.callout)
                    Spacer()
                    Text("\(vm.maxPrimaryModes)")
                        .font(.system(.callout, design: .monospaced))
                    Stepper("", value: $vm.maxPrimaryModes, in: 1...8)
                        .labelsHidden()
                }

                HStack {
                    Text("Max branches")
                        .font(.callout)
                    Spacer()
                    Text("\(vm.maxTotalBranches)")
                        .font(.system(.callout, design: .monospaced))
                    Stepper("", value: $vm.maxTotalBranches, in: 2...40, step: 2)
                        .labelsHidden()
                }

                HStack(spacing: 6) {
                    Text("BP scan")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("min", value: $vm.muScanMin, formatter: POSIXFormatters.decimal)
                        .font(.system(.caption, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                    Text("–")
                    TextField("max", value: $vm.muScanMax, formatter: POSIXFormatters.decimal)
                        .font(.system(.caption, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                }

                HStack(spacing: 6) {
                    Text("μ bounds")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("min", value: $vm.muMin, formatter: POSIXFormatters.decimal)
                        .font(.system(.caption, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                    Text("–")
                    TextField("max", value: $vm.muMax, formatter: POSIXFormatters.decimal)
                        .font(.system(.caption, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                }

                Toggle("Trace ±v on even modes", isOn: $vm.traceBothSignsEven)
                    .font(.caption)
                Toggle("Trace ±v on secondary BPs", isOn: $vm.traceBothSignsSecondary)
                    .font(.caption)
                Toggle("Auto-pin interior Goldstone modes", isOn: $vm.autoPinEvenInterior)
                    .font(.caption)
                Toggle("Compute generalized κ_H¹ (slower)", isOn: $vm.computeH1)
                    .font(.caption)

                DisclosureGroup("Advanced Arclength", isExpanded: $vm.showAdvancedContinuation) {
                    VStack(alignment: .leading, spacing: 6) {
                        LabeledNumberRow(label: "Weight θ_μ", value: $vm.thetaMu)
                        LabeledNumberRow(label: "Initial step ds₀", value: $vm.dsInit)
                        LabeledNumberRow(label: "Max step ds_max", value: $vm.dsMax)
                        HStack {
                            Text("Max steps")
                                .font(.caption)
                            Spacer()
                            TextField("", value: $vm.maxSteps, formatter: POSIXFormatters.integer)
                                .font(.system(.caption, design: .monospaced))
                                .frame(width: 66)
                                .textFieldStyle(.roundedBorder)
                        }
                        Toggle("Deduplicate mirror twins", isOn: $vm.deduplicateMirrorTwins)
                            .font(.caption)
                        Toggle("Trace ±v on odd modes", isOn: $vm.traceBothSignsOdd)
                            .font(.caption)
                    }
                    .padding(.top, 4)
                }
                .font(.caption.weight(.medium))
            }
        }
    }

    private func applyCustomExample(_ formula: String, params: [(String, Double)] = []) {
        vm.customFormula = formula
        for (pName, pVal) in params {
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
    }
}

/// Isolated footer view so 25 Hz solver progress updates never invalidate the sidebar forms.
private struct RunFooterBar: View {
    let vm: StudioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if vm.isSolving {
                ProgressView(value: vm.progressFraction)
                    .progressViewStyle(.linear)
            }
            HStack(spacing: 8) {
                Button {
                    if vm.isSolving {
                        vm.cancelSolve()
                    } else {
                        vm.runContinuation()
                    }
                } label: {
                    HStack {
                        Image(systemName: vm.isSolving ? "stop.fill" : "play.fill")
                        Text(vm.isSolving ? "Cancel" : "Run Continuation")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                }
                .buttonStyle(.borderedProminent)
                .tint(vm.isSolving ? .red : .accentColor)
                .disabled(vm.formulaError != nil && !vm.isSolving)
            }
            Text(vm.statusText)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            #if VARCONT_DIRECT_LICENSING
            DirectLicenseFooterRow(vm: vm)
            #endif
        }
        .padding(12)
        .background(.ultraThinMaterial)
    }
}

#if VARCONT_DIRECT_LICENSING
private struct DirectLicenseFooterRow: View {
    let vm: StudioViewModel
    private let licenseManager = DirectLicenseManager.shared

    var body: some View {
        Button {
            vm.presentSheet(.license)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: licenseManager.isLicensed ? "checkmark.seal.fill" : "key.fill")
                    .font(.caption2)
                    .foregroundStyle(licenseManager.isLicensed ? Color.green : Color.accentColor)
                if licenseManager.isLicensed {
                    Text("Direct License Active")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                } else {
                    Text("Trial: \(licenseManager.remainingFreeRuns) of \(DirectLicenseManager.totalFreeRuns) free runs left")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(licenseManager.remainingFreeRuns == 0 ? Color.red : Color.secondary)
                }
                Spacer()
                Text(licenseManager.isLicensed ? "Manage" : "Activate")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
#endif

private struct SidebarCard<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            content
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.7))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

/// Locale-independent POSIX numeric formatters so '.' decimals work identically on all macOS regions.
private enum POSIXFormatters {
    static let decimal: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.maximumSignificantDigits = 8
        return f
    }()

    static let integer: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.allowsFloats = false
        f.usesGroupingSeparator = false
        return f
    }()
}

private struct LabeledNumberRow: View {
    let label: String
    @Binding var value: Double

    var body: some View {
        HStack {
            Text(label)
                .font(.callout)
            Spacer()
            TextField("", value: $value, formatter: POSIXFormatters.decimal)
                .font(.system(.callout, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .frame(width: 86)
                .textFieldStyle(.roundedBorder)
        }
    }
}

/// Compact live preview of W(x), W'(x), and W''(x) with shaded spinodal zone (W'' < 0).
private struct PotentialMiniPlotView: View {
    let preview: PotentialPreviewData

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            guard preview.xs.count >= 2 else { return }

            let xMin = preview.xs.first!
            let xMax = preview.xs.last!
            let xSpan = max(1e-12, xMax - xMin)

            // Shade spinodal region where W''(x) < 0
            for i in 0..<(preview.xs.count - 1) {
                let d2 = preview.ddwVals[i]
                if d2.isFinite && d2 < 0.0 {
                    let fx0 = (preview.xs[i] - xMin) / xSpan
                    let fx1 = (preview.xs[i + 1] - xMin) / xSpan
                    let rect = CGRect(x: fx0 * w, y: 0, width: max(1, (fx1 - fx0) * w), height: h)
                    ctx.fill(Path(rect), with: .color(Color.orange.opacity(0.16)))
                }
            }

            func drawSeries(_ vals: [Double], color: Color, width: CGFloat, dashed: Bool = false) {
                let finiteSorted = vals.filter(\.isFinite).sorted()
                guard !finiteSorted.isEmpty else { return }
                // Robust percentile clipping so boundary poles don't crush the entire curve scale
                let nF = finiteSorted.count
                let loIdx = min(nF - 1, Int(Double(nF - 1) * 0.02))
                let hiIdx = min(nF - 1, Int(Double(nF - 1) * 0.98))
                let lo = finiteSorted[loIdx]
                let hi = finiteSorted[hiIdx]
                let span = max(1e-6, hi - lo)
                var path = Path()
                var started = false
                for (i, v) in vals.enumerated() {
                    guard v.isFinite else {
                        started = false
                        continue
                    }
                    let vClamped = min(hi + 0.15 * span, max(lo - 0.15 * span, v))
                    let px = ((preview.xs[i] - xMin) / xSpan) * w
                    let py = h - 8 - ((vClamped - lo) / span) * (h - 16)
                    if !started {
                        path.move(to: CGPoint(x: px, y: py))
                        started = true
                    } else {
                        path.addLine(to: CGPoint(x: px, y: py))
                    }
                }
                let style = StrokeStyle(lineWidth: width, dash: dashed ? [3, 2] : [])
                ctx.stroke(path, with: .color(color), style: style)
            }

            drawSeries(preview.ddwVals, color: .orange.opacity(0.8), width: 1.0, dashed: true)
            drawSeries(preview.dwVals, color: .teal.opacity(0.8), width: 1.1)
            drawSeries(preview.wVals, color: .blue, width: 1.6)

            // Tiny legend top-left (leading-anchored so labels never overlap)
            ctx.draw(Text("W").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.blue), at: CGPoint(x: 6, y: 9), anchor: .leading)
            ctx.draw(Text("W'").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.teal), at: CGPoint(x: 20, y: 9), anchor: .leading)
            ctx.draw(Text("W''<0 spinodal").font(.system(size: 8.5, weight: .medium)).foregroundStyle(.orange), at: CGPoint(x: 36, y: 9), anchor: .leading)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

/// Live formula readout showing the exact 1D variational energy functional being minimized
/// by the unified C¹ Hermite continuation solver.
struct EnergyFunctionalFormulaCard: View {
    let formulation: FormulationKind
    let useElasticFoundation: Bool
    let cSym: Double
    let eulerianParam: EulerianParameterKind

    private func base(_ s: String) -> Text {
        Text(s).font(.system(size: 11, weight: .medium, design: .serif))
    }
    private func sub(_ s: String) -> Text {
        Text(s).font(.system(size: 7.5, weight: .medium, design: .serif)).baselineOffset(-2.5)
    }
    private func sup(_ s: String) -> Text {
        Text(s).font(.system(size: 7.5, weight: .medium, design: .serif)).baselineOffset(4.0)
    }

    private var equationText: Text {
        if formulation == .lagrangian {
            let core = base("E[u] = ∫") + sub("0") + sup("1")
                + base(" [ f(u') + ½ λ") + sub("1") + sup("2") + base("(u'')") + sup("2")
            if useElasticFoundation {
                return core + base(" + ½ λ") + sub("2") + sup("−2") + base("w") + sup("2") + base(" ] dX")
            } else {
                return core + base(" ] dX")
            }
        } else {
            var core = base("J[X] = ∫") + sub("0") + sup("λ")
                + base(" [ W(X') + ½ α (X'')") + sup("2")
            if useElasticFoundation {
                core = core + base(" + ½ λ") + sub("2") + sup("−2") + base("λ") + sup("−1") + base("(y−λX)") + sup("2")
            }
            core = core + base(" ] dy")
            if cSym > 1e-12 {
                return core + base(" + α c") + sub("sym") + base("[X'(0)+X'(λ)]")
            } else {
                return core
            }
        }
    }

    private var domainSummary: String {
        if formulation == .lagrangian {
            return "u(0)=−ε̄/2, u(1)=+ε̄/2 · ε=u' · σ=dE/dε̄"
        } else {
            let paramText = (eulerianParam == .meanAntiStrainP) ? "μ=1/λ" : "μ=λ"
            return "X(0)=0, X(λ)=1 · η=X'>0 · \(paramText) · P=dJ/dλ"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            equationText
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Text(domainSummary)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.accentColor.opacity(0.22), lineWidth: 1)
        )
    }
}
