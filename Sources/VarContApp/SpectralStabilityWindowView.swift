import SwiftUI
import AppKit
import VarContCore

// MARK: - Formatting Helper (strict POSIX dot notation)

private func fmtPosix(_ v: Double, _ fmt: String = "%+.3e") -> String {
    guard v.isFinite else {
        if v.isInfinite { return v > 0 ? "+∞" : "-∞" }
        return "—"
    }
    return String(format: fmt, locale: Locale(identifier: "en_US_POSIX"), v)
}

private func regimeColor(_ regime: SpectralStabilityRegime) -> Color {
    switch regime {
    case .purelyElastic: return Color.blue
    case .incrementallyAndStateStable: return Color.green
    case .bifurcationPossibleStateStable: return Color.orange
    case .stateUnstable: return Color.red
    }
}

// MARK: - Dedicated Spectral Stability Studio Window

public struct SpectralStabilityWindowView: View {
    @Bindable var coordinator: SpectralStabilityCoordinator
    @Bindable var vm: StudioViewModel
    @Environment(\.openWindow) private var openWindow

    public init(coordinator: SpectralStabilityCoordinator, vm: StudioViewModel) {
        self.coordinator = coordinator
        self.vm = vm
    }

    public var body: some View {
        let wrapper = SpectralModelWrapper.from(vm.activeModel)
        let activeInfo = coordinator.activeBranchAndIndex(vm: vm)

        VStack(spacing: 0) {
            headerToolbar(wrapper: wrapper, activeInfo: activeInfo)
            Divider()

            if vm.activeModel is BucklingFracture2DModel {
                unsupportedBanner(
                    icon: "square.stack.3d.up.trianglebadge.exclamationmark",
                    title: "6/8-DOF Out-of-Plane Buckling Hessian Planned for Phase 2",
                    detail: "BucklingFracture2DModel currently assembles SPD block preconditioners without the indefinite FvK geometric stress stiffness, membrane–plate coupling, or cohesive foundation second derivative. 2D 3-DOF, 2D 5-DOF Bilayer, and 1D Phase-Field (freestanding, stiff Winkler, and compliant continuum) are fully supported here."
                )
            } else if wrapper == nil {
                unsupportedBanner(
                    icon: "waveform.path.ecg",
                    title: "Phase-Field Fracture Model Required",
                    detail: "Spectral Stability Studio analyzes discrete FEM reduced Hessians and irreversible cone-constrained stability on 1D Phase-Field, 2D 3-DOF Phase-Field, and 2D 5-DOF Bilayer models. Open or run a phase-field simulation in the main window."
                )
            } else if activeInfo == nil {
                unsupportedBanner(
                    icon: "play.circle",
                    title: "No Solved Branch Available Yet",
                    detail: "Run a 1D or 2D Phase-Field simulation in the main studio, then return here to inspect multi-mode eigenpairs (Ball Nᵢ) and irreversible cone stability (δα ≥ 0) at any load step μ."
                )
            } else if let wrapper, let activeInfo {
                HSplitView {
                    leftRail(wrapper: wrapper, activeInfo: activeInfo)
                        .frame(minWidth: 245, idealWidth: 270, maxWidth: 320)

                    VSplitView {
                        SpectralSpectrumPlotView(
                            coordinator: coordinator,
                            vm: vm,
                            branch: activeInfo.branch,
                            activeIndex: activeInfo.index
                        )
                        .frame(minHeight: 210, idealHeight: 295)

                        SpectralModeInspectorPane(
                            coordinator: coordinator,
                            vm: vm,
                            wrapper: wrapper
                        )
                        .frame(minHeight: 270, idealHeight: 430)
                    }
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            coordinator.syncWithMainStudio(vm: vm)
        }
        .onDisappear {
            coordinator.cancelAll()
        }
        .onChange(of: vm.solveGeneration) { _, _ in
            coordinator.syncWithMainStudio(vm: vm)
        }
        .onChange(of: vm.isSolving) { _, solving in
            if solving {
                coordinator.cancelAll()
            } else {
                coordinator.syncWithMainStudio(vm: vm)
            }
        }
        .onChange(of: coordinator.followMainSelection) { _, follow in
            if follow {
                coordinator.syncWithMainStudio(vm: vm)
            }
        }
        .onChange(of: vm.inspection.pinned?.point.id) { _, _ in
            coordinator.syncWithMainStudio(vm: vm)
        }
        .onChange(of: coordinator.problemKind) { _, _ in
            coordinator.clearScanEntries()
            coordinator.invalidateAndRecompute(vm: vm)
        }
        .onChange(of: coordinator.kModes) { _, _ in
            coordinator.clearScanEntries()
            coordinator.invalidateAndRecompute(vm: vm)
        }
        .onChange(of: coordinator.boundMode) { _, _ in
            coordinator.clearScanEntries()
            coordinator.invalidateAndRecompute(vm: vm)
        }
        .onChange(of: coordinator.showGBsInGallery) { _, _ in
            coordinator.invalidateAndRecompute(vm: vm)
        }
    }

    // MARK: - Top Toolbar

    @ViewBuilder
    private func headerToolbar(
        wrapper: SpectralModelWrapper?,
        activeInfo: (branch: Branch, index: Int)?
    ) -> some View {
        HStack(spacing: 10) {
            if let wrapper {
                HStack(spacing: 6) {
                    Image(systemName: wrapper.is2D ? "square.grid.3x3.topleft.filled" : "waveform.path.ecg")
                        .foregroundStyle(.blue)
                        .font(.caption)
                    Text(wrapper.summaryTitle)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
            } else {
                Text("Spectral Stability Studio")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            if let info = activeInfo {
                let n = info.branch.points.count
                let pt = info.branch.points[info.index]
                HStack(spacing: 4) {
                    Button {
                        coordinator.stepBy(-1, vm: vm)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(.borderless)
                    .disabled(info.index <= 0)

                    Text("Step \(info.index + 1)/\(n) · μ = \(fmtPosix(pt.mu, "%.4g"))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .frame(minWidth: 168)

                    Button {
                        coordinator.stepBy(1, vm: vm)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(.borderless)
                    .disabled(info.index >= n - 1)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.2)))
            }

            Toggle(isOn: $coordinator.followMainSelection) {
                Text(coordinator.followMainSelection ? "Follow Main" : "Step Pinned")
                    .font(.caption2.weight(.medium))
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help("Sync with main window pinned step (ignores fast plot hover)")

            Spacer()

            if coordinator.isScanningBranch {
                HStack(spacing: 6) {
                    ProgressView(value: coordinator.scanProgress)
                        .frame(width: 90)
                        .controlSize(.small)
                    Text(coordinator.scanStatusText)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button("Cancel") {
                        coordinator.cancelScan()
                    }
                    .controlSize(.small)
                }
            } else {
                if coordinator.isComputingStep {
                    ProgressView()
                        .controlSize(.small)
                }
                Button {
                    coordinator.invalidateAndRecompute(vm: vm)
                } label: {
                    Label("Compute Step", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(wrapper == nil || activeInfo == nil || coordinator.isComputingStep || vm.isSolving)

                Button {
                    coordinator.scanBranchSpectrum(vm: vm)
                } label: {
                    Label("Scan Spectrum vs. μ", systemImage: "chart.xyaxis.line")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(wrapper == nil || activeInfo == nil || vm.isSolving)
            }

            Menu {
                Button("Spectrum CSV…") { coordinator.exportSpectrumCSV(vm: vm) }
                    .disabled(coordinator.branchScanEntries.isEmpty)
                Button("Modes & Spectrum JSON…") { coordinator.exportModesJSON(vm: vm) }
                    .disabled(coordinator.activeStepResult == nil && coordinator.branchScanEntries.isEmpty)
                Divider()
                Button("Publication Figure PDF…") { coordinator.exportFigure(vm: vm, asPDF: true) }
                    .disabled(coordinator.activeStepResult == nil && coordinator.branchScanEntries.isEmpty)
                Button("Publication Figure PNG (3×)…") { coordinator.exportFigure(vm: vm, asPDF: false) }
                    .disabled(coordinator.activeStepResult == nil && coordinator.branchScanEntries.isEmpty)
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Unsupported / Empty Banner

    @ViewBuilder
    private func unsupportedBanner(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 38))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.title3.weight(.semibold))
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)
            Button("Focus Main Studio") {
                openWindow(id: "main")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    // MARK: - Left Control & Mode List Rail

    @ViewBuilder
    private func leftRail(
        wrapper: SpectralModelWrapper,
        activeInfo: (branch: Branch, index: Int)
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Settings Card
            VStack(alignment: .leading, spacing: 8) {
                Text("ANALYSIS SETTINGS")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)

                Picker("Problem", selection: $coordinator.problemKind) {
                    ForEach(SpectralProblemKind.allCases) { k in
                        Text(k.rawValue).tag(k)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)

                Stepper(value: $coordinator.kModes, in: 1...12) {
                    HStack {
                        Text("Ball Modes (k)")
                            .font(.caption)
                        Spacer()
                        Text("\(coordinator.kModes)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    }
                }
                .controlSize(.small)

                if wrapper.isIrreversible {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Irreversibility Bound")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Picker("Bound", selection: $coordinator.boundMode) {
                            ForEach(SpectralStabilityBoundMode.allCases, id: \.self) { m in
                                Text(m.rawValue).tag(m)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Eigenvalue Units")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Picker("Units", selection: $coordinator.normAxis) {
                        ForEach(SpectralNormAxis.allCases) { ax in
                            Text(ax.rawValue).tag(ax)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }
            }
            .padding(10)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.18)))

            // Stability Regime Card
            if let res = coordinator.activeStepResult {
                let col = regimeColor(res.regime)
                let ballEigs = res.ballEigenvalues(for: coordinator.normAxis)
                let coneVal = res.coneEigenvalue(for: coordinator.normAxis)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Circle().fill(col).frame(width: 8, height: 8)
                        Text(res.regime.rawValue)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(col)
                            .lineLimit(1)
                    }
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                        GridRow {
                            Text("n₋ (Ball)").font(.caption2).foregroundStyle(.secondary)
                            Text(res.nNeg < 0 ? "—" : String(res.nNeg))
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(res.nNeg < 0 ? Color.secondary : (res.nNeg > 0 ? Color.red : Color.green))
                        }
                        GridRow {
                            Text("Free α nodes").font(.caption2).foregroundStyle(.secondary)
                            Text(String(res.freeAlphaNodes))
                                .font(.system(size: 11, design: .monospaced))
                        }
                        GridRow {
                            Text("λ₁").font(.caption2).foregroundStyle(.secondary)
                            Text(ballEigs.first.map { fmtPosix($0, "%+.3e") } ?? "—")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle((ballEigs.first ?? 0) < 0 ? Color.red : Color.primary)
                        }
                        if let coneVal {
                            GridRow {
                                Text("λ₊ (Cone)").font(.caption2).foregroundStyle(.secondary)
                                Text(fmtPosix(coneVal, "%+.3e"))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(coneVal < 0 ? Color.red : Color.orange)
                            }
                        }
                        GridRow {
                            Text("max α").font(.caption2).foregroundStyle(.secondary)
                            Text(fmtPosix(res.maxAlpha, "%.4f"))
                                .font(.system(size: 11, design: .monospaced))
                        }
                    }
                    if res.usedPlasticHistoryReplay {
                        Text("Plastic history replayed from step 1")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(col.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(col.opacity(0.32)))
            }

            if let err = coordinator.lastError {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .padding(6)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            }

            // Mode List
            Text("EIGENMODES (STEP \(activeInfo.index + 1))")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)

            ScrollView {
                LazyVStack(spacing: 4) {
                    if let res = coordinator.activeStepResult {
                        if res.freeAlphaNodes == 0 && res.nNeg == 0 {
                            VStack(alignment: .leading, spacing: 6) {
                                Label(
                                    res.maxAlpha < 1e-3
                                        ? "All α nodes KKT-locked"
                                        : "No free damage modes",
                                    systemImage: "lock.shield"
                                )
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.blue)
                                Text(
                                    res.maxAlpha < 1e-3
                                        ? "Below the AT1 elastic threshold μ_c, ∂_α E > 0 locks α = 0 everywhere (λ₊ = +∞). Step past μ_c with Init noise ε = 0 and Escape OFF to see Baldelli & Maurini's pre-nucleation modes."
                                        : "All damage DOFs are locked at their active bounds (α = 1 or α = α_lower)."
                                )
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.blue.opacity(0.25)))
                        } else {
                            if let coneVal = res.coneEigenvalue(for: coordinator.normAxis) {
                                let isBilateral: Bool = {
                                    switch res.payload {
                                    case .dim1(let s): return s.isPurelyBilateral
                                    case .dim2(let s, _, _, _, _): return s.conic?.isPurelyBilateral ?? false
                                    }
                                }()
                                modeListRow(
                                    selection: .cone,
                                    title: isBilateral ? "β⁺ (Bilateral)" : "β⁺ ≥ 0 (Cone)",
                                    eigValue: coneVal,
                                    subtitle: isBilateral ? "No active α lower bound" : "Terzi et al. K₀⁺",
                                    badgeColor: coneVal < 0 ? .red : .orange,
                                    isGoldstone: false
                                )
                            }
                            switch res.payload {
                            case .dim1(let s):
                                ForEach(s.modes) { m in
                                    let val = coordinator.normAxis == .schurL2 ? m.schurRayleigh : m.eigenvalueCoupled
                                    modeListRow(
                                        selection: .ball(m.index),
                                        title: "β⁽\(m.index)⁾ (Ball)",
                                        eigValue: val,
                                        subtitle: String(format: "dmg %.0f%%", locale: Locale(identifier: "en_US_POSIX"), m.damageFraction * 100),
                                        badgeColor: val < 0 ? .red : .green,
                                        isGoldstone: m.isGoldstone
                                    )
                                }
                            case .dim2(let s, _, _, _, _):
                                ForEach(s.modes) { m in
                                    let val = coordinator.normAxis == .schurL2 ? m.schurRayleigh : m.eigenvalueCoupled
                                    modeListRow(
                                        selection: .ball(m.index),
                                        title: "β⁽\(m.index)⁾ (Ball)",
                                        eigValue: val,
                                        subtitle: String(format: "dmg %.0f%%", locale: Locale(identifier: "en_US_POSIX"), m.damageFraction * 100),
                                        badgeColor: val < 0 ? .red : .green,
                                        isGoldstone: m.isGoldstone
                                    )
                                }
                            }
                        }
                    } else if coordinator.isComputingStep {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("Computing eigenpairs…").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(12)
                    } else {
                        Text("Click Compute Step to solve.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(12)
                    }
                }
            }
        }
        .padding(10)
    }

    @ViewBuilder
    private func modeListRow(
        selection: SpectralModeSelection,
        title: String,
        eigValue: Double,
        subtitle: String,
        badgeColor: Color,
        isGoldstone: Bool
    ) -> some View {
        let isSelected = (coordinator.selectedMode == selection)
        Button {
            coordinator.selectMode(selection, vm: vm)
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(eigValue.isFinite ? badgeColor : Color.secondary.opacity(0.4))
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(title)
                            .font(.system(size: 11.5, weight: isSelected ? .bold : .medium))
                        if isGoldstone {
                            Text("G")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.purple.opacity(0.2), in: Capsule())
                                .foregroundStyle(.purple)
                        }
                    }
                    Text(subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(fmtPosix(eigValue, "%+.2e"))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(eigValue < 0 ? Color.red : Color.primary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                isSelected ? Color.accentColor.opacity(0.16) : Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.15), lineWidth: isSelected ? 1.5 : 0.75)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Top Pane: Interactive Spectrum vs. Load μ

private enum SpectrumYScaleMode: String, CaseIterable, Identifiable {
    case linear = "Linear"
    case nearZero = "Near 0"
    case symLog = "SymLog"
    var id: String { rawValue }
}

private func fmtAxisTick(_ v: Double, step: Double? = nil) -> String {
    let zeroEps = (step != nil && step! > 0 && step!.isFinite) ? (1e-9 * step!) : 1e-12
    guard v.isFinite else { return v > 0 ? "+∞" : (v < 0 ? "-∞" : "—") }
    if abs(v) < zeroEps { return "0" }
    let av = abs(v)
    let posix = Locale(identifier: "en_US_POSIX")
    if av >= 1e4 || av < 1e-3 {
        if let step, step > 0, step.isFinite {
            let sig = max(0, min(3, Int(ceil(log10(av / step)))))
            return String(format: "%.\(sig)e", locale: posix, v)
        }
        return String(format: "%.1e", locale: posix, v)
    }
    if let step, step > 0, step.isFinite {
        let dec = max(0, min(4, Int(ceil(-log10(step) - 1e-9))))
        return String(format: "%.\(dec)f", locale: posix, v)
    }
    if abs(v - v.rounded()) < 1e-9 { return String(format: "%.0f", locale: posix, v) }
    if av >= 100.0 { return String(format: "%.0f", locale: posix, v) }
    if av >= 10.0 { return String(format: "%.1f", locale: posix, v) }
    if av >= 1.0 { return String(format: "%.2f", locale: posix, v) }
    return String(format: "%.3f", locale: posix, v)
}

private func regimeShortLabel(_ regime: SpectralStabilityRegime) -> String {
    switch regime {
    case .purelyElastic: return "Purely Elastic"
    case .incrementallyAndStateStable: return "Stable"
    case .bifurcationPossibleStateStable: return "Bifurc. (S-Stable)"
    case .stateUnstable: return "Unstable (Snap)"
    }
}

private struct SpectrumTransform {
    let plotRect: CGRect
    let muLo: Double
    let muHi: Double
    let yLo: Double
    let yHi: Double
    let mode: SpectrumYScaleMode
    let linThresh: Double
    let fyLo: Double
    let fyHi: Double
    let xTicks: [Double]
    let xStep: Double?
    let yTicks: [Double]
    let yStep: Double?

    init(
        plotRect: CGRect,
        entries: [SpectralScanEntry],
        fallbackStep: SpectralStepInspection?,
        muMinRaw: Double,
        muMaxRaw: Double,
        axis: SpectralNormAxis,
        mode: SpectrumYScaleMode,
        xZoom: ClosedRange<Double>?,
        yZoom: ClosedRange<Double>?
    ) {
        self.plotRect = plotRect

        // X domain (guarded for single-point branches)
        let baseMuLo: Double
        let baseMuHi: Double
        if let xz = xZoom, xz.upperBound > xz.lowerBound + 1e-12 {
            baseMuLo = xz.lowerBound
            baseMuHi = xz.upperBound
        } else if muMaxRaw - muMinRaw < 1e-9 {
            baseMuLo = muMinRaw - 0.05
            baseMuHi = muMaxRaw + 0.05
        } else {
            baseMuLo = muMinRaw
            baseMuHi = muMaxRaw
        }
        self.muLo = baseMuLo
        self.muHi = max(baseMuLo + 1e-9, baseMuHi)

        let rawXTicks = DiagramRenderer.niceTicks(
            min: self.muLo,
            max: self.muHi,
            targetCount: max(4, Int(plotRect.width / 82))
        )
        self.xTicks = rawXTicks.isEmpty ? [self.muLo, self.muHi] : rawXTicks
        self.xStep = self.xTicks.count >= 2 ? abs(self.xTicks[1] - self.xTicks[0]) : nil

        // Gather eigenvalue samples
        var allVals: [Double] = []
        var primaryVals: [Double] = []
        for e in entries {
            let bArr = e.ballEigs(for: axis)
            for (i, v) in bArr.enumerated() where v.isFinite {
                allVals.append(v)
                if i == 0 { primaryVals.append(v) }
            }
            let c = e.coneEig(for: axis)
            if c.isFinite {
                allVals.append(c)
                primaryVals.append(c)
            }
        }
        if allVals.isEmpty, let res = fallbackStep {
            let bArr = res.ballEigenvalues(for: axis)
            for (i, v) in bArr.enumerated() where v.isFinite {
                allVals.append(v)
                if i == 0 { primaryVals.append(v) }
            }
            if let c = res.coneEigenvalue(for: axis), c.isFinite {
                allVals.append(c)
                primaryVals.append(c)
            }
        }

        // Choose linThresh for SymLog (power of 10 from 25th percentile of |primaryVals|)
        let posPrimaryAbs = primaryVals.map(abs).filter { $0 > 1e-12 }.sorted()
        let refAbs: Double = posPrimaryAbs.isEmpty
            ? 0.01
            : posPrimaryAbs[min(posPrimaryAbs.count - 1, posPrimaryAbs.count / 4)]
        let threshPow = floor(log10(max(1e-5, min(1.0, refAbs))))
        let lt = max(1e-5, min(1.0, pow(10.0, threshPow)))
        let effMode: SpectrumYScaleMode = (mode == .symLog && !allVals.contains(where: { abs($0) > 1e-12 })) ? .linear : mode
        self.mode = effMode
        self.linThresh = lt

        let rawLo: Double
        let rawHi: Double
        if let yz = yZoom, yz.upperBound > yz.lowerBound + 1e-12 {
            rawLo = yz.lowerBound
            rawHi = yz.upperBound
        } else if allVals.isEmpty {
            rawLo = -1.0
            rawHi = 1.0
        } else {
            switch effMode {
            case .linear:
                var lo = min(0.0, allVals.min()!)
                var hi = max(0.0, allVals.max()!)
                let span = max(1e-6, hi - lo)
                lo -= 0.10 * span
                hi += 0.10 * span
                rawLo = lo
                rawHi = hi
            case .nearZero:
                let focus = primaryVals.isEmpty ? allVals : primaryVals
                let negMin = min(0.0, focus.min() ?? -0.1)
                let posSorted = focus.filter { $0 > 0.0 }.sorted()
                let posMed: Double = posSorted.isEmpty
                    ? max(1e-6, abs(negMin))
                    : posSorted[min(posSorted.count - 1, Int(Double(posSorted.count - 1) * 0.6))]
                let posRef = max(1e-6, max(posMed, abs(negMin)))
                rawLo = (negMin == 0.0) ? (-0.15 * posRef) : (negMin * 1.25)
                rawHi = max(posRef * 1.6, abs(negMin) * 2.0)
            case .symLog:
                let loData = min(0.0, allVals.min()!)
                let hiData = max(0.0, allVals.max()!)
                let fLoData = asinh(loData / lt)
                let fHiData = asinh(hiData / lt)
                let fSpan = max(0.5, fHiData - fLoData)
                rawLo = lt * sinh(max(-650.0, min(650.0, fLoData - 0.10 * fSpan)))
                rawHi = lt * sinh(max(-650.0, min(650.0, fHiData + 0.10 * fSpan)))
            }
        }
        self.yLo = rawLo
        self.yHi = max(rawLo + 1e-9, rawHi)

        if effMode == .symLog {
            let fLo = asinh(self.yLo / lt)
            let fHi = asinh(self.yHi / lt)
            self.fyLo = fLo
            self.fyHi = max(fLo + 1e-9, fHi)

            var sTicks: [Double] = []
            if self.yLo <= 0.0 && self.yHi >= 0.0 { sTicks.append(0.0) }
            let maxMag = max(abs(self.yLo), abs(self.yHi))
            let kMax = min(10, max(0, Int(ceil(log10(max(1.0, maxMag / lt))))))
            for k in 0...kMax {
                let mag = lt * pow(10.0, Double(k))
                if mag >= self.yLo && mag <= self.yHi { sTicks.append(mag) }
                if -mag >= self.yLo && -mag <= self.yHi { sTicks.append(-mag) }
            }
            if sTicks.count < 5 {
                for k in 0...kMax {
                    let mag3 = 3.0 * lt * pow(10.0, Double(k))
                    if mag3 >= self.yLo && mag3 <= self.yHi { sTicks.append(mag3) }
                    if -mag3 >= self.yLo && -mag3 <= self.yHi { sTicks.append(-mag3) }
                }
            }
            let dedupSorted = sTicks.sorted()
            if dedupSorted.count < 3 {
                let linTicks = DiagramRenderer.niceTicks(
                    min: self.yLo,
                    max: self.yHi,
                    targetCount: max(4, Int(plotRect.height / 42))
                )
                self.yTicks = linTicks.isEmpty ? [self.yLo, self.yHi] : linTicks
                self.yStep = self.yTicks.count >= 2 ? abs(self.yTicks[1] - self.yTicks[0]) : nil
            } else {
                self.yTicks = dedupSorted
                self.yStep = nil
            }
        } else {
            self.fyLo = self.yLo
            self.fyHi = self.yHi
            let ticks = DiagramRenderer.niceTicks(
                min: self.yLo,
                max: self.yHi,
                targetCount: max(4, Int(plotRect.height / 42))
            )
            self.yTicks = ticks.isEmpty ? [self.yLo, 0.0, self.yHi].sorted() : ticks
            self.yStep = self.yTicks.count >= 2 ? abs(self.yTicks[1] - self.yTicks[0]) : nil
        }
    }

    func px(_ mu: Double) -> CGFloat {
        plotRect.minX + CGFloat((mu - muLo) / max(1e-12, muHi - muLo)) * plotRect.width
    }

    func mu(fromX x: CGFloat) -> Double {
        muLo + Double((x - plotRect.minX) / max(1.0, plotRect.width)) * (muHi - muLo)
    }

    func py(_ v: Double) -> CGFloat {
        let fv = (mode == .symLog) ? asinh(v / linThresh) : v
        let frac = (fv - fyLo) / max(1e-12, fyHi - fyLo)
        return plotRect.maxY - CGFloat(frac) * plotRect.height
    }

    func value(fromY y: CGFloat) -> Double {
        let frac = Double((plotRect.maxY - y) / max(1.0, plotRect.height))
        let fv = fyLo + frac * (fyHi - fyLo)
        return (mode == .symLog) ? (linThresh * sinh(fv)) : fv
    }
}

@Observable @MainActor
private final class SpectrumHoverState {
    var hoveredIndex: Int? = nil
    var zoomDragRect: CGRect? = nil
    @ObservationIgnored var zoomDragStart: CGPoint? = nil
    @ObservationIgnored var lastClickTime: Date = .distantPast
    @ObservationIgnored var lastClickLoc: CGPoint = .zero
}

private struct SpectrumHoverOverlay: View {
    let hover: SpectrumHoverState
    let entries: [SpectralScanEntry]
    let transform: SpectrumTransform
    let axis: SpectralNormAxis
    let paramLabel: String
    let padR: CGFloat

    var body: some View {
        let plotRect = transform.plotRect
        ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                if let hIdx = hover.hoveredIndex, hIdx < entries.count {
                    let e = entries[hIdx]
                    let hx = transform.px(e.mu)
                    if hx >= plotRect.minX && hx <= plotRect.maxX {
                        var vp = Path()
                        vp.move(to: CGPoint(x: hx, y: plotRect.minY))
                        vp.addLine(to: CGPoint(x: hx, y: plotRect.maxY))
                        ctx.stroke(vp, with: .color(Color.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1.0, dash: [3, 3]))

                        ctx.drawLayer { layer in
                            layer.clip(to: Path(plotRect))
                            if let b1 = e.ballEigs(for: axis).first, b1.isFinite {
                                let cy = transform.py(b1)
                                let r: CGFloat = 5.5
                                let ring = CGRect(x: hx - r, y: cy - r, width: 2 * r, height: 2 * r)
                                layer.stroke(Path(ellipseIn: ring), with: .color(b1 < 0 ? Color.red : Color.green), lineWidth: 1.8)
                            }
                            let c1 = e.coneEig(for: axis)
                            if c1.isFinite {
                                let cy = transform.py(c1)
                                let d: CGFloat = 6.5
                                var dm = Path()
                                dm.move(to: CGPoint(x: hx, y: cy - d))
                                dm.addLine(to: CGPoint(x: hx + d, y: cy))
                                dm.addLine(to: CGPoint(x: hx, y: cy + d))
                                dm.addLine(to: CGPoint(x: hx - d, y: cy))
                                dm.closeSubpath()
                                layer.stroke(dm, with: .color(c1 < 0 ? Color.red : Color.orange), lineWidth: 1.8)
                            }
                        }
                    }
                }

                if let zr = hover.zoomDragRect, zr.width >= 2, zr.height >= 2 {
                    let clipped = zr.intersection(plotRect)
                    if !clipped.isNull {
                        ctx.fill(Path(clipped), with: .color(Color.accentColor.opacity(0.18)))
                        ctx.stroke(Path(clipped), with: .color(Color.accentColor.opacity(0.9)), lineWidth: 1.2)
                    }
                }
            }
            .allowsHitTesting(false)

            if let hIdx = hover.hoveredIndex, hIdx < entries.count {
                let e = entries[hIdx]
                let hx = transform.px(e.mu)
                if hx >= plotRect.minX && hx <= plotRect.maxX {
                    let placeLeft = (hx > plotRect.midX)
                    let b1 = e.ballEigs(for: axis).first
                    let c1 = e.coneEig(for: axis)
                    let col = regimeColor(e.regime)

                    HStack {
                        if !placeLeft { Spacer(minLength: 0) }
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Circle().fill(col).frame(width: 6.5, height: 6.5)
                                Text("Step \(e.pointIndex + 1) · \(paramLabel) = \(fmtPosix(e.mu, "%.4g")) · \(regimeShortLabel(e.regime))")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            }
                            Text("λ₁ = \(b1.map { fmtPosix($0, "%+.3e") } ?? "—") · n₋ = \(e.nNeg < 0 ? "—" : String(e.nNeg))")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle((b1 ?? 0) < 0 ? Color.red : Color.secondary)
                            Text("λ₊ = \(fmtPosix(c1, "%+.3e")) · max α = \(fmtPosix(e.maxAlpha, "%.3f"))")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(col.opacity(0.35), lineWidth: 0.75))
                        if placeLeft { Spacer(minLength: 0) }
                    }
                    .padding(.top, plotRect.minY + 6)
                    .padding(.leading, plotRect.minX + 8)
                    .padding(.trailing, padR + 8)
                    .allowsHitTesting(false)
                }
            }
        }
    }
}

private struct SpectralSpectrumPlotView: View {
    @Bindable var coordinator: SpectralStabilityCoordinator
    @Bindable var vm: StudioViewModel
    let branch: Branch
    let activeIndex: Int
    @State private var hover = SpectrumHoverState()
    @State private var yScaleMode: SpectrumYScaleMode = .linear
    @State private var xZoom: ClosedRange<Double>? = nil
    @State private var yZoom: ClosedRange<Double>? = nil

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Spectrum vs. Load \(vm.activeParamLabel)")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text("(\(coordinator.normAxis.rawValue))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Picker("Y Scale", selection: $yScaleMode) {
                    ForEach(SpectrumYScaleMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)
                .frame(width: 168)
                .help("Linear shows full range; Near 0 zooms around λ₁/λ₊ sign changes; SymLog uses signed asinh scaling.")

                if xZoom != nil || yZoom != nil {
                    Button("Reset Zoom") {
                        xZoom = nil
                        yZoom = nil
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .fixedSize()
                }

                Spacer(minLength: 4)

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 9) {
                        legendLine(color: .green, label: "λ₁")
                        legendDot(color: .white.opacity(0.65), label: "λ₂…")
                        legendDiamond(color: .orange, label: "λ₊")
                        if coordinator.showMaxAlphaOverlay {
                            legendDashedLine(color: .cyan, label: "max α")
                        }
                    }
                    .font(.system(size: 10))
                    .fixedSize()
                    EmptyView()
                }
                .layoutPriority(-1)

                Toggle("Shading", isOn: $coordinator.showRegimeShading)
                    .toggleStyle(.checkbox)
                    .font(.caption2)
                    .fixedSize()
                Toggle("max α", isOn: $coordinator.showMaxAlphaOverlay)
                    .toggleStyle(.checkbox)
                    .font(.caption2)
                    .fixedSize()
            }
            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color(nsColor: .controlBackgroundColor))

            if coordinator.showRegimeShading {
                HStack(spacing: 12) {
                    regimeSwatch(color: .blue, label: "Purely Elastic")
                    regimeSwatch(color: .green, label: "Stable")
                    regimeSwatch(color: .orange, label: "Bifurcation (S-Stable)")
                    regimeSwatch(color: .red, label: "Unstable (Snap)")
                    Spacer(minLength: 6)
                    Text("Click: jump step · ⇧Drag: zoom · 2×Click: reset")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .frame(height: 18)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
            }

            Divider()

            GeometryReader { geo in
                let size = geo.size
                let padL: CGFloat = 82
                let padR: CGFloat = coordinator.showMaxAlphaOverlay ? 62 : 18
                let padT: CGFloat = 12
                let padB: CGFloat = 38
                let plotRect = CGRect(
                    x: padL, y: padT,
                    width: max(40, size.width - padL - padR),
                    height: max(40, size.height - padT - padB)
                )
                let entries = coordinator.branchScanEntries
                let musAll = branch.points.map(\.mu)
                let muMinRaw = musAll.min() ?? 0.0
                let muMaxRaw = musAll.max() ?? 1.0
                let axis = coordinator.normAxis
                let tf = SpectrumTransform(
                    plotRect: plotRect,
                    entries: entries,
                    fallbackStep: coordinator.activeStepResult,
                    muMinRaw: muMinRaw,
                    muMaxRaw: muMaxRaw,
                    axis: axis,
                    mode: yScaleMode,
                    xZoom: xZoom,
                    yZoom: yZoom
                )

                ZStack(alignment: .topLeading) {
                    Canvas { ctx, cSize in
                        // 1. Plot background
                        ctx.fill(Path(plotRect), with: .color(Color(red: 0.085, green: 0.10, blue: 0.13)))

                        // 2. Regime shading bands (clipped)
                        if coordinator.showRegimeShading && entries.count >= 2 {
                            let sortedEntries = entries.sorted { $0.mu < $1.mu }
                            ctx.drawLayer { layer in
                                layer.clip(to: Path(plotRect))
                                for i in 0..<sortedEntries.count {
                                    let x0 = (i == 0) ? plotRect.minX : 0.5 * (tf.px(sortedEntries[i - 1].mu) + tf.px(sortedEntries[i].mu))
                                    let x1 = (i == sortedEntries.count - 1) ? plotRect.maxX : 0.5 * (tf.px(sortedEntries[i].mu) + tf.px(sortedEntries[i + 1].mu))
                                    let band = CGRect(x: min(x0, x1), y: plotRect.minY, width: abs(x1 - x0), height: plotRect.height)
                                    layer.fill(Path(band), with: .color(regimeColor(sortedEntries[i].regime).opacity(0.10)))
                                }
                            }
                        }

                        // 3. Unstable half-plane faint red wash below λ = 0
                        let y0 = tf.py(0.0)
                        if y0 < plotRect.maxY {
                            let washTop = max(plotRect.minY, y0)
                            let washRect = CGRect(x: plotRect.minX, y: washTop, width: plotRect.width, height: plotRect.maxY - washTop)
                            ctx.fill(Path(washRect), with: .color(Color.red.opacity(0.045)))
                        }

                        // 4. Gridlines
                        var gridPath = Path()
                        for xt in tf.xTicks {
                            let x = tf.px(xt)
                            if x >= plotRect.minX && x <= plotRect.maxX {
                                gridPath.move(to: CGPoint(x: x, y: plotRect.minY))
                                gridPath.addLine(to: CGPoint(x: x, y: plotRect.maxY))
                            }
                        }
                        for yt in tf.yTicks {
                            let y = tf.py(yt)
                            if y >= plotRect.minY && y <= plotRect.maxY {
                                gridPath.move(to: CGPoint(x: plotRect.minX, y: y))
                                gridPath.addLine(to: CGPoint(x: plotRect.maxX, y: y))
                            }
                        }
                        ctx.stroke(gridPath, with: .color(Color.white.opacity(0.085)), lineWidth: 0.75)

                        // 5. Crisp λ = 0 dashed reference line
                        if y0 >= plotRect.minY && y0 <= plotRect.maxY {
                            var zp = Path()
                            zp.move(to: CGPoint(x: plotRect.minX, y: y0))
                            zp.addLine(to: CGPoint(x: plotRect.maxX, y: y0))
                            ctx.stroke(zp, with: .color(Color.white.opacity(0.55)), style: StrokeStyle(lineWidth: 1.1, dash: [5, 4]))
                        }

                        // 6. Clipped curves & markers
                        ctx.drawLayer { layer in
                            layer.clip(to: Path(plotRect))

                            // Active load vertical cursor
                            if activeIndex >= 0 && activeIndex < branch.points.count {
                                let xa = tf.px(branch.points[activeIndex].mu)
                                var ap = Path()
                                ap.move(to: CGPoint(x: xa, y: plotRect.minY))
                                ap.addLine(to: CGPoint(x: xa, y: plotRect.maxY))
                                layer.stroke(ap, with: .color(Color.accentColor.opacity(0.85)), style: StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
                            }

                            // max α right-axis curve (dashed cyan)
                            if coordinator.showMaxAlphaOverlay && entries.count >= 2 {
                                var mp = Path()
                                var started = false
                                for e in entries where e.mu.isFinite && e.maxAlpha.isFinite {
                                    let pt = CGPoint(x: tf.px(e.mu), y: plotRect.maxY - CGFloat(min(1.0, max(0.0, e.maxAlpha))) * plotRect.height)
                                    if !started { mp.move(to: pt); started = true } else { mp.addLine(to: pt) }
                                }
                                layer.stroke(mp, with: .color(Color.cyan.opacity(0.78)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                            }

                            // Higher Ball modes (mIdx >= 1) — muted hierarchy
                            let maxK = entries.map { $0.ballEigs(for: axis).count }.max() ?? 0
                            for mIdx in stride(from: maxK - 1, through: 1, by: -1) {
                                var lp = Path()
                                var started = false
                                let lineAlpha = max(0.16, 0.34 - 0.04 * Double(mIdx))
                                for e in entries {
                                    let arr = e.ballEigs(for: axis)
                                    guard mIdx < arr.count, arr[mIdx].isFinite else { started = false; continue }
                                    let pt = CGPoint(x: tf.px(e.mu), y: tf.py(arr[mIdx]))
                                    if !started { lp.move(to: pt); started = true } else { lp.addLine(to: pt) }
                                }
                                layer.stroke(lp, with: .color(Color.white.opacity(lineAlpha)), lineWidth: 1.0)
                                for e in entries {
                                    let arr = e.ballEigs(for: axis)
                                    guard mIdx < arr.count, arr[mIdx].isFinite else { continue }
                                    let v = arr[mIdx]
                                    let c = CGPoint(x: tf.px(e.mu), y: tf.py(v))
                                    let r: CGFloat = 2.0
                                    layer.fill(
                                        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                                        with: .color((v < 0 ? Color.red : Color.green).opacity(0.65))
                                    )
                                }
                            }

                            // Primary Ball mode λ₁ (mIdx == 0) — segment-colored & outlined dots
                            if maxK >= 1 {
                                var prevPt: CGPoint? = nil
                                var prevVal: Double? = nil
                                for e in entries {
                                    let arr = e.ballEigs(for: axis)
                                    guard !arr.isEmpty, arr[0].isFinite else { prevPt = nil; prevVal = nil; continue }
                                    let v = arr[0]
                                    let pt = CGPoint(x: tf.px(e.mu), y: tf.py(v))
                                    if let p0 = prevPt, let v0 = prevVal {
                                        var seg = Path()
                                        seg.move(to: p0)
                                        seg.addLine(to: pt)
                                        let segColor: Color = (v0 < 0.0 || v < 0.0) ? .red : .green
                                        layer.stroke(seg, with: .color(segColor.opacity(0.92)), lineWidth: 2.2)
                                    }
                                    prevPt = pt
                                    prevVal = v
                                }
                                let outlineCol = Color(red: 0.085, green: 0.10, blue: 0.13)
                                for e in entries {
                                    let arr = e.ballEigs(for: axis)
                                    guard !arr.isEmpty, arr[0].isFinite else { continue }
                                    let v = arr[0]
                                    let c = CGPoint(x: tf.px(e.mu), y: tf.py(v))
                                    let r: CGFloat = 3.4
                                    let dot = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
                                    layer.fill(dot, with: .color(v < 0 ? Color.red : Color.green))
                                    layer.stroke(dot, with: .color(outlineCol), lineWidth: 0.8)
                                }
                            }

                            // Cone mode λ₊ curve & diamonds
                            if !entries.isEmpty {
                                var cp = Path()
                                var started = false
                                for e in entries {
                                    let v = e.coneEig(for: axis)
                                    guard v.isFinite else { started = false; continue }
                                    let pt = CGPoint(x: tf.px(e.mu), y: tf.py(v))
                                    if !started { cp.move(to: pt); started = true } else { cp.addLine(to: pt) }
                                }
                                layer.stroke(cp, with: .color(Color.orange.opacity(0.95)), lineWidth: 2.2)
                                let outlineCol = Color(red: 0.085, green: 0.10, blue: 0.13)
                                for e in entries {
                                    let v = e.coneEig(for: axis)
                                    guard v.isFinite else { continue }
                                    let c = CGPoint(x: tf.px(e.mu), y: tf.py(v))
                                    let d: CGFloat = 4.2
                                    var dm = Path()
                                    dm.move(to: CGPoint(x: c.x, y: c.y - d))
                                    dm.addLine(to: CGPoint(x: c.x + d, y: c.y))
                                    dm.addLine(to: CGPoint(x: c.x, y: c.y + d))
                                    dm.addLine(to: CGPoint(x: c.x - d, y: c.y))
                                    dm.closeSubpath()
                                    layer.fill(dm, with: .color(v < 0 ? Color.red : Color.orange))
                                    layer.stroke(dm, with: .color(outlineCol), lineWidth: 0.8)
                                }
                            }

                            // Active step highlight rings
                            if let activeEntry = entries.first(where: { $0.pointIndex == activeIndex }) {
                                let ax = tf.px(activeEntry.mu)
                                if let b1 = activeEntry.ballEigs(for: axis).first, b1.isFinite {
                                    let cy = tf.py(b1)
                                    let r: CGFloat = 6.0
                                    layer.stroke(Path(ellipseIn: CGRect(x: ax - r, y: cy - r, width: 2 * r, height: 2 * r)), with: .color(Color.white.opacity(0.95)), lineWidth: 1.5)
                                }
                                let c1 = activeEntry.coneEig(for: axis)
                                if c1.isFinite {
                                    let cy = tf.py(c1)
                                    let d: CGFloat = 7.0
                                    var dm = Path()
                                    dm.move(to: CGPoint(x: ax, y: cy - d))
                                    dm.addLine(to: CGPoint(x: ax + d, y: cy))
                                    dm.addLine(to: CGPoint(x: ax, y: cy + d))
                                    dm.addLine(to: CGPoint(x: ax - d, y: cy))
                                    dm.closeSubpath()
                                    layer.stroke(dm, with: .color(Color.white.opacity(0.95)), lineWidth: 1.5)
                                }
                            }

                            // Fallback single-step markers before full scan
                            if entries.isEmpty, let res = coordinator.activeStepResult {
                                let x = tf.px(res.mu)
                                for (mIdx, v) in res.ballEigenvalues(for: axis).enumerated() where v.isFinite {
                                    let c = CGPoint(x: x, y: tf.py(v))
                                    let r: CGFloat = mIdx == 0 ? 4.5 : 3.2
                                    layer.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(v < 0 ? .red : .green))
                                }
                                if let cv = res.coneEigenvalue(for: axis), cv.isFinite {
                                    let c = CGPoint(x: x, y: tf.py(cv))
                                    let d: CGFloat = 5.5
                                    var dm = Path()
                                    dm.move(to: CGPoint(x: c.x, y: c.y - d))
                                    dm.addLine(to: CGPoint(x: c.x + d, y: c.y))
                                    dm.addLine(to: CGPoint(x: c.x, y: c.y + d))
                                    dm.addLine(to: CGPoint(x: c.x - d, y: c.y))
                                    dm.closeSubpath()
                                    layer.fill(dm, with: .color(cv < 0 ? .red : .orange))
                                }
                            }
                        }

                        // 7. Outer frame & outward tick marks
                        ctx.stroke(Path(plotRect), with: .color(Color.white.opacity(0.28)), lineWidth: 1.0)
                        var tickPath = Path()
                        let tickFont = Font.system(size: 9.5, design: .monospaced)
                        let zeroFont = Font.system(size: 9.5, weight: .semibold, design: .monospaced)
                        let titleFont = Font.system(size: 10, weight: .medium)

                        var lastXLabel: CGFloat = -.infinity
                        for xt in tf.xTicks {
                            let x = tf.px(xt)
                            guard x >= plotRect.minX - 0.5 && x <= plotRect.maxX + 0.5 else { continue }
                            tickPath.move(to: CGPoint(x: x, y: plotRect.maxY))
                            tickPath.addLine(to: CGPoint(x: x, y: plotRect.maxY + 4))
                            if x - lastXLabel >= 44 {
                                ctx.draw(
                                    Text(fmtAxisTick(xt, step: tf.xStep)).font(tickFont).foregroundStyle(.secondary),
                                    at: CGPoint(x: x, y: plotRect.maxY + 11),
                                    anchor: .center
                                )
                                lastXLabel = x
                            }
                        }

                        var lastYLabel: CGFloat = .infinity
                        for yt in tf.yTicks {
                            let y = tf.py(yt)
                            guard y >= plotRect.minY - 0.5 && y <= plotRect.maxY + 0.5 else { continue }
                            tickPath.move(to: CGPoint(x: plotRect.minX - 4, y: y))
                            tickPath.addLine(to: CGPoint(x: plotRect.minX, y: y))
                            if lastYLabel - y >= 14 {
                                let isZero = abs(yt) < 1e-12
                                ctx.draw(
                                    Text(fmtAxisTick(yt, step: tf.yStep))
                                        .font(isZero ? zeroFont : tickFont)
                                        .foregroundStyle(isZero ? Color.primary : Color.secondary),
                                    at: CGPoint(x: plotRect.minX - 7, y: y),
                                    anchor: .trailing
                                )
                                lastYLabel = y
                            }
                        }

                        if coordinator.showMaxAlphaOverlay {
                            let alphaTicks: [Double] = plotRect.height >= 110 ? [0.0, 0.2, 0.4, 0.6, 0.8, 1.0] : [0.0, 0.5, 1.0]
                            for at in alphaTicks {
                                let y = plotRect.maxY - CGFloat(at) * plotRect.height
                                tickPath.move(to: CGPoint(x: plotRect.maxX, y: y))
                                tickPath.addLine(to: CGPoint(x: plotRect.maxX + 4, y: y))
                                ctx.draw(
                                    Text(fmtPosix(at, "%.1f")).font(tickFont).foregroundStyle(.cyan.opacity(0.85)),
                                    at: CGPoint(x: plotRect.maxX + 7, y: y),
                                    anchor: .leading
                                )
                            }
                        }
                        ctx.stroke(tickPath, with: .color(Color.white.opacity(0.35)), lineWidth: 1.0)

                        // 8. Axis titles
                        ctx.draw(
                            Text("Load \(vm.activeParamLabel)").font(titleFont).foregroundStyle(.secondary),
                            at: CGPoint(x: plotRect.midX, y: plotRect.maxY + 26),
                            anchor: .center
                        )

                        let yTitle = (axis == .schurL2) ? "λ (Schur L²)" : "λ (Coupled H¹)"
                        ctx.drawLayer { layer in
                            layer.translateBy(x: 13, y: plotRect.midY)
                            layer.rotate(by: .degrees(-90))
                            layer.draw(Text(yTitle).font(titleFont).foregroundStyle(.secondary), at: .zero, anchor: .center)
                        }

                        if coordinator.showMaxAlphaOverlay {
                            ctx.drawLayer { layer in
                                layer.translateBy(x: cSize.width - 12, y: plotRect.midY)
                                layer.rotate(by: .degrees(90))
                                layer.draw(Text("max α").font(titleFont).foregroundStyle(.cyan.opacity(0.85)), at: .zero, anchor: .center)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let pt):
                            guard plotRect.contains(pt), !entries.isEmpty else { hover.hoveredIndex = nil; return }
                            hover.hoveredIndex = nearestEntryIndex(at: pt, entries: entries, tf: tf)
                        case .ended:
                            hover.hoveredIndex = nil
                        }
                    }
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let isShift = NSEvent.modifierFlags.contains(.shift)
                            if isShift || hover.zoomDragStart != nil {
                                let start = hover.zoomDragStart ?? val.startLocation
                                hover.zoomDragStart = start
                                let r = CGRect(
                                    x: min(start.x, val.location.x),
                                    y: min(start.y, val.location.y),
                                    width: abs(val.location.x - start.x),
                                    height: abs(val.location.y - start.y)
                                )
                                hover.zoomDragRect = r
                            } else {
                                hover.zoomDragRect = nil
                                guard plotRect.contains(val.location), !entries.isEmpty else { return }
                                hover.hoveredIndex = nearestEntryIndex(at: val.location, entries: entries, tf: tf)
                            }
                        }
                        .onEnded { val in
                            let wasZoomDrag = (hover.zoomDragStart != nil)
                            let zr = hover.zoomDragRect
                            hover.zoomDragRect = nil
                            hover.zoomDragStart = nil
                            if wasZoomDrag {
                                if let zr, zr.width >= 6, zr.height >= 6 {
                                    let clipped = zr.intersection(plotRect)
                                    if !clipped.isNull, clipped.width >= 6, clipped.height >= 6 {
                                        let m0 = tf.mu(fromX: clipped.minX)
                                        let m1 = tf.mu(fromX: clipped.maxX)
                                        let v0 = tf.value(fromY: clipped.maxY)
                                        let v1 = tf.value(fromY: clipped.minY)
                                        if m1 > m0 + 1e-9 && v1 > v0 + 1e-9 {
                                            xZoom = m0...m1
                                            yZoom = v0...v1
                                        }
                                    }
                                }
                                return
                            }
                            guard plotRect.contains(val.location), !branch.points.isEmpty else { return }
                            let now = Date()
                            let dt = now.timeIntervalSince(hover.lastClickTime)
                            let dist = hypot(val.location.x - hover.lastClickLoc.x, val.location.y - hover.lastClickLoc.y)
                            hover.lastClickTime = now
                            hover.lastClickLoc = val.location
                            if dt < 0.32 && dist < 8.0 {
                                xZoom = nil
                                yZoom = nil
                                hover.lastClickTime = .distantPast
                                return
                            }
                            if !entries.isEmpty, let eIdx = nearestEntryIndex(at: val.location, entries: entries, tf: tf) {
                                coordinator.jumpToStep(index: entries[eIdx].pointIndex, branch: branch, vm: vm)
                                return
                            }
                            let muClick = tf.mu(fromX: val.location.x)
                            if let bestIdx = branch.points.enumerated()
                                .filter({ $0.element.mu >= tf.muLo && $0.element.mu <= tf.muHi })
                                .min(by: { abs($0.element.mu - muClick) < abs($1.element.mu - muClick) })?.offset {
                                coordinator.jumpToStep(index: bestIdx, branch: branch, vm: vm)
                            }
                        }
                    )

                    SpectrumHoverOverlay(
                        hover: hover,
                        entries: entries,
                        transform: tf,
                        axis: axis,
                        paramLabel: vm.activeParamLabel,
                        padR: padR
                    )

                    if entries.isEmpty && !coordinator.isScanningBranch {
                        Button {
                            coordinator.scanBranchSpectrum(vm: vm)
                        } label: {
                            Label("Scan Spectrum Across Branch (\(branch.points.count) steps)", systemImage: "waveform.path.ecg")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .disabled(vm.isSolving)
                        .padding(14)
                        .position(x: plotRect.midX, y: plotRect.midY)
                    }
                }
            }
        }
        .onChange(of: branch.id) { _, _ in
            xZoom = nil
            yZoom = nil
            hover.hoveredIndex = nil
            hover.zoomDragRect = nil
        }
        .onChange(of: coordinator.normAxis) { _, _ in
            xZoom = nil
            yZoom = nil
        }
        .onChange(of: yScaleMode) { _, _ in
            xZoom = nil
            yZoom = nil
        }
    }

    private func nearestEntryIndex(
        at pt: CGPoint,
        entries: [SpectralScanEntry],
        tf: SpectrumTransform
    ) -> Int? {
        var bestIdx: Int? = nil
        var bestDist = CGFloat.infinity
        for (idx, e) in entries.enumerated() where e.mu.isFinite && e.mu >= tf.muLo && e.mu <= tf.muHi {
            let d = abs(tf.px(e.mu) - pt.x)
            if d < bestDist {
                bestDist = d
                bestIdx = idx
            }
        }
        return bestIdx
    }

    private func regimeSwatch(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color.opacity(0.45))
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(color.opacity(0.8), lineWidth: 0.5))
                .frame(width: 9, height: 9)
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).foregroundStyle(.secondary)
        }
    }

    private func legendDiamond(color: Color, label: String) -> some View {
        HStack(spacing: 3) {
            Rectangle().fill(color).frame(width: 6, height: 6).rotationEffect(.degrees(45))
            Text(label).foregroundStyle(.secondary)
        }
    }

    private func legendLine(color: Color, label: String) -> some View {
        HStack(spacing: 3) {
            Rectangle().fill(color).frame(width: 11, height: 2.2)
            Text(label).foregroundStyle(.secondary)
        }
    }

    private func legendDashedLine(color: Color, label: String) -> some View {
        HStack(spacing: 3) {
            HStack(spacing: 2) {
                Rectangle().fill(color).frame(width: 4, height: 1.8)
                Rectangle().fill(color).frame(width: 4, height: 1.8)
            }
            Text(label).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Bottom Pane: Mode Gallery / Detail / Energy Slice & Kick

private struct SpectralModeInspectorPane: View {
    @Bindable var coordinator: SpectralStabilityCoordinator
    @Bindable var vm: StudioViewModel
    let wrapper: SpectralModelWrapper
    @State private var detailMeshCache = DetailMeshCache()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Layout", selection: $coordinator.viewLayout) {
                    ForEach(SpectralModeViewLayout.allCases) { layout in
                        Text(layout.rawValue).tag(layout)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 340)
                .controlSize(.small)

                if let res = coordinator.activeStepResult {
                    Text("Selected: \(coordinator.selectedMode.label)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)

                    Spacer()

                    if res.isDim2 {
                        if coordinator.viewLayout == .gallery {
                            Toggle("GBs", isOn: $coordinator.showGBsInGallery)
                                .toggleStyle(.checkbox)
                                .font(.caption2)
                        } else if coordinator.viewLayout == .detail {
                            Picker("Field", selection: $coordinator.detailFieldKind) {
                                ForEach(SpectralDetailFieldKind.allCases) { fk in
                                    Text(fk.rawValue).tag(fk)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(width: 140)
                            .controlSize(.small)
                            Toggle("Mesh", isOn: $coordinator.showWireframeInDetail)
                                .toggleStyle(.checkbox)
                                .font(.caption2)
                            Button("Send to Main View") {
                                coordinator.pushSelectedModeToMainStudio(vm: vm)
                            }
                            .controlSize(.small)
                        }
                    } else if wrapper.isBilayer1D || coordinator.viewLayout == .detail {
                        Toggle("Overlay α*+h·β", isOn: $coordinator.showPerturbed1D)
                            .toggleStyle(.checkbox)
                            .font(.caption2)
                        if wrapper.isBilayer1D {
                            Toggle("Substrate ṽ", isOn: $coordinator.showSubstrateV1D)
                                .toggleStyle(.checkbox)
                                .font(.caption2)
                        }
                    }
                } else {
                    Spacer()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            if let res = coordinator.activeStepResult {
                switch coordinator.viewLayout {
                case .gallery:
                    galleryContent(res: res)
                case .detail:
                    detailContent(res: res)
                case .energySlice:
                    energySliceAndKickContent(res: res)
                }
            } else {
                Text("Select a load step and click Compute Step to inspect eigenmodes.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - Gallery

    @ViewBuilder
    private func purelyElasticNotice(res: SpectralStepInspection) -> some View {
        let isSoundElastic = res.maxAlpha < 1e-3
        VStack(spacing: 10) {
            Image(systemName: "lock.shield")
                .font(.system(size: 30))
                .foregroundStyle(.blue)
            Text(isSoundElastic
                ? "Purely Elastic — All α Nodes KKT-Locked"
                : "All α Nodes Locked — No Free Damage Modes")
                .font(.headline)
            Text(isSoundElastic
                ? "At μ = \(fmtPosix(res.mu, "%.4g")), the first-order KKT derivative satisfies ∂_α E > 0 at every node, so α = 0 is strictly locked by the AT1 elastic threshold (λ₊ = +∞) and no second-order damage eigenmodes exist in Nᵢ.\n\nTo inspect Baldelli & Maurini's pre-nucleation unstable modes, run past μ_c with Init noise ε = 0 and Escape OFF (or switch to AT2)."
                : "At μ = \(fmtPosix(res.mu, "%.4g")), every damage DOF is locked at an active bound (α = 1 or the irreversibility lower bound α_lower), so no free damage eigenmodes exist in Nᵢ.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 540)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func galleryContent(res: SpectralStepInspection) -> some View {
        if res.freeAlphaNodes == 0 && res.nNeg == 0 {
            purelyElasticNotice(res: res)
        } else {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 195, maximum: 280), spacing: 10)], spacing: 10) {
                switch res.payload {
                    case .dim2(let snap, _, _, let thumbs, _):
                        if snap.conic == nil && snap.modes.isEmpty {
                            Text("No free eigenmodes at this step (all α nodes are active or locked).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(20)
                                .frame(maxWidth: .infinity)
                        }
                        if let c = snap.conic {
                        let v = coordinator.normAxis == .schurL2 ? c.lambdaCone : snap.lambdaConeCoupled
                        galleryCard2D(
                            selection: .cone,
                            title: c.isPurelyBilateral ? "β⁺ (Bilateral)" : "β⁺ ≥ 0 (Cone)",
                            valueText: "λ₊ = \(fmtPosix(v, "%+.2e"))",
                            accent: v < 0 ? .red : .orange,
                            image: thumbs[.cone]
                        )
                    }
                    ForEach(snap.modes) { m in
                        let v = coordinator.normAxis == .schurL2 ? m.schurRayleigh : m.eigenvalueCoupled
                        galleryCard2D(
                            selection: .ball(m.index),
                            title: "β⁽\(m.index)⁾ (Ball)",
                            valueText: "λ = \(fmtPosix(v, "%+.2e"))",
                            accent: v < 0 ? .red : .green,
                            image: thumbs[.ball(m.index)]
                        )
                    }

                case .dim1(let snap):
                    if !snap.lambdaConeSchur.isNaN {
                        let v = coordinator.normAxis == .schurL2 ? snap.lambdaConeSchur : snap.lambdaConeCoupled
                        galleryCard1D(
                            selection: .cone,
                            title: snap.isPurelyBilateral ? "β⁺ (Bilateral)" : "β⁺ ≥ 0 (Cone)",
                            valueText: "λ₊ = \(fmtPosix(v, "%+.2e"))",
                            accent: v < 0 ? .red : .orange,
                            xs: snap.xs, ys: snap.coneModeDeltaAlpha,
                            nonNegative: !snap.isPurelyBilateral
                        )
                    }
                    ForEach(snap.modes) { m in
                        let v = coordinator.normAxis == .schurL2 ? m.schurRayleigh : m.eigenvalueCoupled
                        galleryCard1D(
                            selection: .ball(m.index),
                            title: "β⁽\(m.index)⁾ (Ball)",
                            valueText: "λ = \(fmtPosix(v, "%+.2e"))",
                            accent: v < 0 ? .red : .green,
                            xs: snap.xs, ys: m.modeDeltaAlpha,
                            nonNegative: false
                        )
                    }
                }
            }
            .padding(12)
        }
        }
    }

    @ViewBuilder
    private func galleryCard2D(
        selection: SpectralModeSelection,
        title: String,
        valueText: String,
        accent: Color,
        image: CGImage?
    ) -> some View {
        let isSelected = (coordinator.selectedMode == selection)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption.weight(.semibold))
                Spacer()
                Text(valueText)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accent)
            }
            ZStack {
                Color(red: 0.06, green: 0.08, blue: 0.11)
                if let image {
                    Image(decorative: image, scale: 1.0)
                        .resizable()
                        .interpolation(.medium)
                        .aspectRatio(contentMode: .fit)
                } else {
                    Text("No data").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .frame(height: 132)
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .padding(7)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.22), lineWidth: isSelected ? 2 : 1)
        )
        .onTapGesture(count: 2) {
            coordinator.selectMode(selection, vm: vm)
            coordinator.viewLayout = .detail
        }
        .onTapGesture {
            coordinator.selectMode(selection, vm: vm)
        }
    }

    @ViewBuilder
    private func galleryCard1D(
        selection: SpectralModeSelection,
        title: String,
        valueText: String,
        accent: Color,
        xs: [Double],
        ys: [Double],
        nonNegative: Bool
    ) -> some View {
        let isSelected = (coordinator.selectedMode == selection)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption.weight(.semibold))
                Spacer()
                Text(valueText)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accent)
            }
            ModeProfile1DCanvas(
                xs: xs, ys: ys, substrateV: nil, nonNegative: nonNegative, compact: true
            )
            .frame(height: 112)
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .padding(7)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.22), lineWidth: isSelected ? 2 : 1)
        )
        .onTapGesture(count: 2) {
            coordinator.selectMode(selection, vm: vm)
            coordinator.viewLayout = .detail
        }
        .onTapGesture {
            coordinator.selectMode(selection, vm: vm)
        }
    }

    // MARK: - Detail View (Single Interactive MetalMesh2DView or Terzi 1D Stacked Profile)

    @ViewBuilder
    private func detailContent(res: SpectralStepInspection) -> some View {
        if res.freeAlphaNodes == 0 && res.nNeg == 0 {
            purelyElasticNotice(res: res)
        } else {
        switch res.payload {
        case .dim2(_, _, _, _, let baseAlphaThumb):
            if let detail = coordinator.buildDetailSnapshot2D(vm: vm) {
                let renderKey = DetailRenderKey(
                    solveGen: vm.solveGeneration,
                    pointID: res.pointID,
                    boundMode: res.boundMode,
                    problemKind: coordinator.problemKind,
                    kModes: coordinator.kModes,
                    selectedMode: coordinator.selectedMode,
                    detailFieldKind: coordinator.detailFieldKind,
                    hBits: coordinator.probeHValue.bitPattern,
                    deformBits: coordinator.deformScaleInDetail.bitPattern
                )
                let geom = detailMeshCache.geometry(for: detail.snapshot)
                let built = detailMeshCache.values(for: detail.snapshot, mode: detail.displayMode, key: renderKey)
                let disps = (coordinator.deformScaleInDetail != 0.0) ? detailMeshCache.displacements(for: detail.snapshot, key: renderKey) : nil
                let quiver = detail.showQuiver ? detailMeshCache.quiver(for: detail.snapshot, key: renderKey, deformScale: coordinator.deformScaleInDetail) : nil
                let appearance = makeDetailAppearance(colormap: detail.colormap, vmin: built.vmin, vmax: built.vmax, showArrows: detail.showQuiver)

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Current Damage α(x) · μ = \(fmtPosix(res.mu, "%.4g"))")
                            .font(.caption.weight(.semibold))
                        ZStack {
                            Color(red: 0.06, green: 0.08, blue: 0.11)
                            if let baseAlphaThumb {
                                Image(decorative: baseAlphaThumb, scale: 1.0)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .frame(maxWidth: 320)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("\(coordinator.selectedMode.label) · \(coordinator.detailFieldKind.rawValue)")
                                .font(.caption.weight(.semibold))
                            if coordinator.detailFieldKind == .perturbedDamage, let sl = coordinator.activeEnergySlice {
                                let lo = min(sl.hMin, -1e-6)
                                let hi = max(sl.hMax, 1e-6)
                                if lo < hi {
                                    Slider(value: $coordinator.probeHValue, in: lo...hi)
                                        .frame(maxWidth: 140)
                                        .controlSize(.mini)
                                    Text("h=\(fmtPosix(coordinator.probeHValue, "%+.3g"))")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Text("[\(fmtPosix(Double(appearance.rangeMin), "%.2g")), \(fmtPosix(Double(appearance.rangeMax), "%.2g"))]")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        MetalMesh2DView(
                            geometry: geom,
                            values: built.values,
                            displacements: disps,
                            quiver: quiver,
                            appearance: appearance
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.22)))
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(10)
            } else {
                Text("No eigenmode selected or available at this step.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

        case .dim1(let snap):
            let selVecs: (da: [Double], vSub: [Double]?, nonNeg: Bool) = {
                switch coordinator.selectedMode {
                case .cone:
                    return (snap.coneModeDeltaAlpha, snap.coneModeSubV, !snap.isPurelyBilateral)
                case .ball(let k):
                    let m = snap.modes.first(where: { $0.index == k })
                    return (m?.modeDeltaAlpha ?? snap.coneModeDeltaAlpha, m?.modeSubV, false)
                }
            }()
            VStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Damage α*(x), irreversibility bound α_lower(x), and perturbed α* + h·β (Terzi et al. Fig. 9)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    DamageProfile1DCanvas(
                        xs: snap.xs,
                        alpha: snap.alpha,
                        alphaLower: snap.alphaLower,
                        modeBeta: coordinator.showPerturbed1D ? selVecs.da : nil,
                        hOpt: coordinator.probeHValue
                    )
                    .frame(maxHeight: .infinity)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(coordinator.selectedMode.label) Eigenmode Profile" + (selVecs.vSub != nil && coordinator.showSubstrateV1D ? " + Substrate ṽ(x)" : ""))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ModeProfile1DCanvas(
                        xs: snap.xs,
                        ys: selVecs.da,
                        substrateV: coordinator.showSubstrateV1D ? selVecs.vSub : nil,
                        nonNegative: selVecs.nonNeg,
                        compact: false
                    )
                    .frame(maxHeight: .infinity)
                }
            }
            .padding(12)
        }
        }
    }

    private func makeDetailAppearance(colormap: MeshColormap, vmin: Float, vmax: Float, showArrows: Bool) -> MeshAppearance {
        var a = MeshAppearance()
        a.colormap = colormap
        if colormap == .coolwarm {
            let m = max(1e-5, max(abs(vmin), abs(vmax)))
            a.rangeMin = -m
            a.rangeMax = m
        } else {
            a.rangeMin = vmin
            a.rangeMax = max(vmin + 1e-5, vmax)
        }
        a.showEdges = coordinator.showWireframeInDetail
        a.showGrainBoundaries = coordinator.showGBsInGallery
        a.showCrackOverlay = false
        a.showArrows = showArrows
        a.deformScale = coordinator.deformScaleInDetail
        return a
    }

    // MARK: - Energy Slice & Non-Mutating Probe Kick

    @ViewBuilder
    private func energySliceAndKickContent(res: SpectralStepInspection) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("1D Energy Slice ΔE(h) = E(y* + h·z) − E(y*)")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    if coordinator.isComputingSlice {
                        ProgressView().controlSize(.small)
                    } else if let sl = coordinator.activeEnergySlice {
                        Text("h_opt = \(fmtPosix(sl.hOpt, "%+.4g")) · ΔE_opt = \(fmtPosix(sl.energyOpt - sl.energyStar, "%+.3e"))")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(sl.energyOpt < sl.energyStar - 1e-12 ? Color.green : Color.secondary)
                    }
                }

                if let sl = coordinator.activeEnergySlice {
                    EnergySliceCanvas(slice: sl, currentH: coordinator.probeHValue)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 6))

                    HStack(spacing: 10) {
                        Text("h:")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        let sLo = min(sl.hMin, -1e-6)
                        let sHi = max(sl.hMax, 1e-6)
                        if sLo < sHi {
                            Slider(value: $coordinator.probeHValue, in: sLo...sHi)
                        }
                        Text(fmtPosix(coordinator.probeHValue, "%+.4g"))
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 72, alignment: .trailing)
                        if sl.usedClippedFallback {
                            Text("Clipped")
                                .font(.system(size: 9.5, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.2), in: Capsule())
                                .foregroundStyle(.orange)
                        }
                    }
                } else if res.freeAlphaNodes == 0 && res.nNeg == 0 {
                    Text(res.maxAlpha < 1e-3
                        ? "Purely elastic step: all α nodes are KKT-locked at 0 below μ_c, so no damage eigenmode exists to slice or kick."
                        : "All α nodes are locked at active bounds, so no damage eigenmode exists to slice or kick.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if coordinator.isComputingSlice {
                    Text("Computing admissible interval [h_min, h_max]…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Text("No energy slice available for the current mode.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                HStack(spacing: 10) {
                    if coordinator.isProbing {
                        ProgressView().controlSize(.small)
                        Text("Relaxing kicked state (fixed μ)…").font(.caption)
                        Button("Cancel") { coordinator.cancelProbe() }.controlSize(.small)
                    } else {
                        Button {
                            coordinator.runProbeKick(vm: vm)
                        } label: {
                            Label("Probe Kick (Fixed μ)", systemImage: "bolt.horizontal.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(coordinator.activeEnergySlice == nil || vm.isSolving)

                        Text("Non-mutating preview — main branch is never modified.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Probe Kick Preview")
                    .font(.caption.weight(.semibold))
                if let pr = coordinator.probeResult {
                    let dE = pr.energyAfter - pr.energyBefore
                    let dSig = pr.forceAfter - pr.forceBefore
                    HStack(spacing: 12) {
                        Text("ΔE = \(fmtPosix(dE, "%+.3e"))")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(dE < 0 ? Color.green : Color.orange)
                        Text("Δσ = \(fmtPosix(dSig, "%+.3e"))")
                            .font(.system(size: 10.5, design: .monospaced))
                        Text(pr.converged ? "Converged" : "Max iters")
                            .font(.caption2)
                            .foregroundStyle(pr.converged ? Color.green : Color.orange)
                    }
                    if let xs = pr.xs1D, let a0 = pr.alphaBefore1D, let a1 = pr.alphaAfter1D {
                        DamageProfile1DCanvas(xs: xs, alpha: a0, alphaLower: a0, modeBeta: nil, hOpt: 0.0, overlayAfter: a1)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    } else if let bImg = pr.thumbBefore2D, let aImg = pr.thumbAfter2D {
                        HStack(spacing: 8) {
                            VStack(spacing: 2) {
                                Text("Before α*").font(.caption2).foregroundStyle(.secondary)
                                Image(decorative: bImg, scale: 1.0).resizable().aspectRatio(contentMode: .fit)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(Color(red: 0.06, green: 0.08, blue: 0.11))
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                            }
                            VStack(spacing: 2) {
                                Text("After Kick α_probe").font(.caption2).foregroundStyle(.secondary)
                                Image(decorative: aImg, scale: 1.0).resizable().aspectRatio(contentMode: .fit)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(Color(red: 0.06, green: 0.08, blue: 0.11))
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                            }
                        }
                    }
                } else {
                    Text("Click Probe Kick to relax y* + h·z⁽ᵐ⁾ at fixed μ and see which cracked equilibrium this mode triggers.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(minWidth: 260, idealWidth: 340)
        }
        .padding(12)
    }
}

// MARK: - Detail Mesh Cache (Single Interactive MTKView)

private struct DetailRenderKey: Hashable {
    let solveGen: UInt64
    let pointID: UUID
    let boundMode: SpectralStabilityBoundMode
    let problemKind: SpectralProblemKind
    let kModes: Int
    let selectedMode: SpectralModeSelection
    let detailFieldKind: SpectralDetailFieldKind
    let hBits: UInt64
    let deformBits: UInt32
}

@MainActor
private final class DetailMeshCache {
    private var geomID: String = ""
    private var cachedGeom: MeshGeometry? = nil
    private var cachedValuesKey: DetailRenderKey? = nil
    private var cachedValues: (values: MeshValues, vmin: Float, vmax: Float)? = nil
    private var cachedDispKey: DetailRenderKey? = nil
    private var cachedDisps: MeshDisplacements? = nil
    private var cachedQuiverKey: DetailRenderKey? = nil
    private var cachedQuiver: MeshQuiver? = nil
    private var nextValuesVersion: Int = 1
    private var nextDispVersion: Int = 1
    private var nextQuiverVersion: Int = 1

    func geometry(for snap: FieldSnapshot2D) -> MeshGeometry {
        let key = Field2DMeshBuilder.geometryID(for: snap)
        if key == geomID, let g = cachedGeom { return g }
        let g = Field2DMeshBuilder.buildGeometry(for: snap)
        geomID = key
        cachedGeom = g
        return g
    }

    func values(for snap: FieldSnapshot2D, mode: Field2DDisplayMode, key: DetailRenderKey) -> (values: MeshValues, vmin: Float, vmax: Float) {
        if key == cachedValuesKey, let v = cachedValues { return v }
        let ver = nextValuesVersion
        nextValuesVersion &+= 1
        let v = Field2DMeshBuilder.buildValues(for: snap, mode: mode, version: ver)
        cachedValuesKey = key
        cachedValues = v
        return v
    }

    func displacements(for snap: FieldSnapshot2D, key: DetailRenderKey) -> MeshDisplacements? {
        if key == cachedDispKey { return cachedDisps }
        let ver = nextDispVersion
        nextDispVersion &+= 1
        let d = Field2DMeshBuilder.buildDisplacements(for: snap, version: ver)
        cachedDispKey = key
        cachedDisps = d
        return d
    }

    func quiver(for snap: FieldSnapshot2D, key: DetailRenderKey, deformScale: Float) -> MeshQuiver? {
        if key == cachedQuiverKey { return cachedQuiver }
        let ver = nextQuiverVersion
        nextQuiverVersion &+= 1
        let q = Field2DMeshBuilder.buildStrainQuiver(for: snap, version: ver, deformScale: deformScale)
        cachedQuiverKey = key
        cachedQuiver = q
        return q
    }
}

// MARK: - 1D Terzi et al. Profile & Energy Slice Canvases

private struct ModeProfile1DCanvas: View {
    let xs: [Double]
    let ys: [Double]
    let substrateV: [Double]?
    let nonNegative: Bool
    let compact: Bool

    var body: some View {
        Canvas { ctx, size in
            let padX: CGFloat = compact ? 6 : 42
            let padY: CGFloat = compact ? 6 : 16
            let r = CGRect(x: padX, y: padY, width: max(20, size.width - 2 * padX), height: max(20, size.height - 2 * padY))
            ctx.fill(Path(r), with: .color(Color(red: 0.09, green: 0.105, blue: 0.135)))
            ctx.stroke(Path(r), with: .color(Color.white.opacity(0.14)), lineWidth: 1)
            guard xs.count >= 2, xs.count == ys.count else { return }

            let x0 = xs.min() ?? 0.0, x1 = max(x0 + 1e-9, xs.max() ?? 1.0)
            let maxAbs = max(1e-6, ys.map { abs($0) }.max() ?? 1.0)
            let y0 = nonNegative ? (r.maxY - 6) : r.midY
            let scaleY: CGFloat = nonNegative ? (r.height - 14) / CGFloat(maxAbs) : (r.height * 0.43) / CGFloat(maxAbs)

            func px(_ x: Double) -> CGFloat { r.minX + CGFloat((x - x0) / (x1 - x0)) * r.width }
            func py(_ y: Double) -> CGFloat { y0 - CGFloat(y) * scaleY }

            // Baseline
            var bp = Path()
            bp.move(to: CGPoint(x: r.minX, y: y0))
            bp.addLine(to: CGPoint(x: r.maxX, y: y0))
            ctx.stroke(bp, with: .color(Color.white.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))

            // Positive & negative shaded lobes (Terzi et al. Fig. 9)
            var posFill = Path(), negFill = Path(), line = Path()
            posFill.move(to: CGPoint(x: px(xs[0]), y: y0))
            negFill.move(to: CGPoint(x: px(xs[0]), y: y0))
            for i in 0..<xs.count {
                let x = px(xs[i])
                let yv = ys[i]
                posFill.addLine(to: CGPoint(x: x, y: py(max(0.0, yv))))
                negFill.addLine(to: CGPoint(x: x, y: py(min(0.0, yv))))
                let pt = CGPoint(x: x, y: py(yv))
                if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
            }
            posFill.addLine(to: CGPoint(x: px(xs.last!), y: y0))
            posFill.closeSubpath()
            negFill.addLine(to: CGPoint(x: px(xs.last!), y: y0))
            negFill.closeSubpath()

            ctx.fill(posFill, with: .color((nonNegative ? Color.orange : Color.teal).opacity(0.32)))
            if !nonNegative {
                ctx.fill(negFill, with: .color(Color.red.opacity(0.28)))
            }
            ctx.stroke(line, with: .color(nonNegative ? Color.orange : Color.teal), lineWidth: compact ? 1.5 : 2.0)

            // Optional substrate perturbation ṽ(x) (always centered around r.midY since displacement is signed)
            if let sv = substrateV, sv.count == xs.count {
                let sMax = max(1e-6, sv.map { abs($0) }.max() ?? 1.0)
                let sY0 = r.midY
                var sp = Path()
                for i in 0..<xs.count {
                    let pt = CGPoint(x: px(xs[i]), y: sY0 - CGFloat(sv[i] / sMax) * (r.height * 0.38))
                    if i == 0 { sp.move(to: pt) } else { sp.addLine(to: pt) }
                }
                ctx.stroke(sp, with: .color(Color.purple.opacity(0.85)), style: StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
            }
        }
    }
}

private struct DamageProfile1DCanvas: View {
    let xs: [Double]
    let alpha: [Double]
    let alphaLower: [Double]
    let modeBeta: [Double]?
    let hOpt: Double
    var overlayAfter: [Double]? = nil

    var body: some View {
        Canvas { ctx, size in
            let r = CGRect(x: 42, y: 12, width: max(20, size.width - 56), height: max(20, size.height - 26))
            ctx.fill(Path(r), with: .color(Color(red: 0.09, green: 0.105, blue: 0.135)))
            ctx.stroke(Path(r), with: .color(Color.white.opacity(0.14)), lineWidth: 1)
            guard xs.count >= 2, xs.count == alpha.count else { return }

            let x0 = xs.min() ?? 0.0, x1 = max(x0 + 1e-9, xs.max() ?? 1.0)
            func px(_ x: Double) -> CGFloat { r.minX + CGFloat((x - x0) / (x1 - x0)) * r.width }
            func py(_ a: Double) -> CGFloat { r.maxY - CGFloat((min(1.05, max(-0.02, a)) + 0.02) / 1.07) * r.height }

            // Lower bound
            if alphaLower.count == xs.count {
                var lp = Path()
                for i in 0..<xs.count {
                    let pt = CGPoint(x: px(xs[i]), y: py(alphaLower[i]))
                    if i == 0 { lp.move(to: pt) } else { lp.addLine(to: pt) }
                }
                ctx.stroke(lp, with: .color(Color.gray.opacity(0.55)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
            }

            // Current alpha*
            var ap = Path()
            for i in 0..<xs.count {
                let pt = CGPoint(x: px(xs[i]), y: py(alpha[i]))
                if i == 0 { ap.move(to: pt) } else { ap.addLine(to: pt) }
            }
            ctx.stroke(ap, with: .color(Color.orange), lineWidth: 2.0)

            // Perturbed alpha* + h_opt * beta
            if let beta = modeBeta, beta.count == xs.count, abs(hOpt) > 1e-12 {
                var pp = Path()
                for i in 0..<xs.count {
                    let aPert = min(1.0, max(alphaLower.count == xs.count ? alphaLower[i] : 0.0, alpha[i] + hOpt * beta[i]))
                    let pt = CGPoint(x: px(xs[i]), y: py(aPert))
                    if i == 0 { pp.move(to: pt) } else { pp.addLine(to: pt) }
                }
                ctx.stroke(pp, with: .color(Color.pink.opacity(0.9)), style: StrokeStyle(lineWidth: 1.6, dash: [5, 3]))
            }

            // After probe kick
            if let after = overlayAfter, after.count == xs.count {
                var op = Path()
                for i in 0..<xs.count {
                    let pt = CGPoint(x: px(xs[i]), y: py(after[i]))
                    if i == 0 { op.move(to: pt) } else { op.addLine(to: pt) }
                }
                ctx.stroke(op, with: .color(Color.green), lineWidth: 2.1)
            }

            let f = Font.system(size: 9.5, design: .monospaced)
            ctx.draw(Text("1.0").font(f).foregroundStyle(.secondary), at: CGPoint(x: 36, y: py(1.0)), anchor: .trailing)
            ctx.draw(Text("0.0").font(f).foregroundStyle(.secondary), at: CGPoint(x: 36, y: py(0.0)), anchor: .trailing)
        }
    }
}

private struct EnergySliceCanvas: View {
    let slice: ModeEnergySliceResult
    let currentH: Double

    var body: some View {
        Canvas { ctx, size in
            let r = CGRect(x: 56, y: 12, width: max(20, size.width - 72), height: max(20, size.height - 32))
            ctx.fill(Path(r), with: .color(Color(red: 0.09, green: 0.105, blue: 0.135)))
            ctx.stroke(Path(r), with: .color(Color.white.opacity(0.14)), lineWidth: 1)

            let pairs = zip(slice.samplesH, slice.samplesDeltaE).filter { $0.0.isFinite && $0.1.isFinite }
            guard pairs.count >= 2 else { return }
            let hLo = pairs.map(\.0).min()!
            let hHi = max(hLo + 1e-9, pairs.map(\.0).max()!)
            let eVals = pairs.map(\.1)
            var eLo = min(0.0, eVals.min()!)
            var eHi = max(0.0, eVals.max()!)
            let ePad = max(1e-8, 0.12 * (eHi - eLo))
            eLo -= ePad; eHi += ePad

            func px(_ h: Double) -> CGFloat { r.minX + CGFloat((h - hLo) / (hHi - hLo)) * r.width }
            func py(_ e: Double) -> CGFloat { r.maxY - CGFloat((e - eLo) / max(1e-12, eHi - eLo)) * r.height }

            // Zero line
            var hp = Path()
            hp.move(to: CGPoint(x: r.minX, y: py(0)))
            hp.addLine(to: CGPoint(x: r.maxX, y: py(0)))
            ctx.stroke(hp, with: .color(Color.white.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))

            // h = 0 line
            let x0 = px(0.0)
            if x0 >= r.minX && x0 <= r.maxX {
                var vp = Path()
                vp.move(to: CGPoint(x: x0, y: r.minY))
                vp.addLine(to: CGPoint(x: x0, y: r.maxY))
                ctx.stroke(vp, with: .color(Color.white.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }

            // Curve
            var cp = Path()
            for (i, p) in pairs.enumerated() {
                let pt = CGPoint(x: px(p.0), y: py(p.1))
                if i == 0 { cp.move(to: pt) } else { cp.addLine(to: pt) }
            }
            ctx.stroke(cp, with: .color(Color.accentColor), lineWidth: 2.0)

            // h_opt & slider h markers clipped to plot rect
            ctx.drawLayer { layer in
                layer.clip(to: Path(r))
                if slice.hOpt.isFinite {
                    let xo = px(slice.hOpt)
                    var op = Path()
                    op.move(to: CGPoint(x: xo, y: r.minY))
                    op.addLine(to: CGPoint(x: xo, y: r.maxY))
                    layer.stroke(op, with: .color(Color.orange.opacity(0.8)), style: StrokeStyle(lineWidth: 1.3, dash: [4, 3]))
                    let dEOpt = slice.energyOpt - slice.energyStar
                    if dEOpt.isFinite {
                        let yo = py(dEOpt)
                        layer.fill(Path(ellipseIn: CGRect(x: xo - 4, y: yo - 4, width: 8, height: 8)), with: .color(.orange))
                    }
                }

                let xc = px(min(hHi, max(hLo, currentH)))
                var sp = Path()
                sp.move(to: CGPoint(x: xc, y: r.minY))
                sp.addLine(to: CGPoint(x: xc, y: r.maxY))
                layer.stroke(sp, with: .color(Color.green.opacity(0.85)), lineWidth: 1.4)
            }

            let f = Font.system(size: 9.5, design: .monospaced)
            ctx.draw(Text(fmtPosix(eHi, "%.2e")).font(f).foregroundStyle(.secondary), at: CGPoint(x: r.minX - 6, y: r.minY + 6), anchor: .trailing)
            ctx.draw(Text(fmtPosix(eLo, "%.2e")).font(f).foregroundStyle(.secondary), at: CGPoint(x: r.minX - 6, y: r.maxY - 6), anchor: .trailing)
            ctx.draw(Text(fmtPosix(hLo, "%+.3g")).font(f).foregroundStyle(.secondary), at: CGPoint(x: r.minX, y: r.maxY + 12), anchor: .leading)
            ctx.draw(Text(fmtPosix(hHi, "%+.3g")).font(f).foregroundStyle(.secondary), at: CGPoint(x: r.maxX, y: r.maxY + 12), anchor: .trailing)
        }
    }
}
