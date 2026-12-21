import SwiftUI
import VarContCore

/// Bottom Spatial Profile & Deformed 1D Bar Inspector synced in real time with `HoverInspectionState`.
public struct ProfileInspectorView: View {
    @Bindable var vm: StudioViewModel
    @Environment(\.openWindow) private var openWindow

    public init(vm: StudioViewModel) {
        self.vm = vm
    }

    public var body: some View {
        VStack(spacing: 0) {
            let is2DScalar = vm.activeFormulation == .lagrangian2D
            let is2DPF = vm.activeFormulation == .phaseField2D
            let is1DPF = vm.activeFormulation == .phaseField1D
            let is2DActive = is2DScalar || is2DPF
            let resolvedSpatial = vm.resolvedActiveSpatialSnapshot()
            let availablePF1DModes: [Profile1DDisplayMode] = {
                var list: [Profile1DDisplayMode] = [.damageAndStrain, .damageAlpha, .filmStrain, .displacements]
                if case .profile1D(let prof) = resolvedSpatial?.snapshot {
                    if prof.substratePlasticStrain != nil { list.append(.subPlasticStrain) }
                    if prof.interfaceSlip != nil { list.append(.interfaceSlip) }
                    if prof.gcField != nil { list.append(.toughnessGc) }
                }
                return list
            }()
            let effectivePF1DMode: Profile1DDisplayMode = availablePF1DModes.contains(vm.pf1DProfileDisplayMode)
                ? vm.pf1DProfileDisplayMode : .damageAndStrain
            let is1DPhaseFieldMetric = is2DPF || is1DPF
            let innerMetricName = is1DPhaseFieldMetric ? "max α" : "‖w‖_S"
            HStack(spacing: 10) {
                Label(
                    is2DPF ? "2D Fracture Field" : (is2DScalar ? "2D Field" : (is1DPF ? "1D Fracture & Substrates" : "Profile & Bar")),
                    systemImage: is2DActive ? "square.grid.3x3.fill" : "waveform.path"
                )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize()

                if vm.isSolving, vm.pfLiveInnerPreview, let liveRec = vm.liveInnerRecord {
                    horizontalTickerSlot {
                        HStack(spacing: 8) {
                            Label("LIVE", systemImage: "record.circle")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.red)
                            let intactText: String = {
                                guard is2DPF, liveRec.intactStress11.isFinite || liveRec.intactStress22.isFinite || liveRec.intactVonMises.isFinite else { return "" }
                                func fmtMeanStd(_ m: Double, _ sd: Double) -> String {
                                    guard m.isFinite else { return "—" }
                                    return sd.isFinite ? String(format: "%.4g ± %.3g", m, sd) : String(format: "%.4g", m)
                                }
                                let s11 = fmtMeanStd(liveRec.intactStress11, liveRec.intactStress11Std)
                                let s22 = fmtMeanStd(liveRec.intactStress22, liveRec.intactStress22Std)
                                let vmPart = liveRec.intactVonMises.isFinite ? " · ⟨σ_vM⟩ = \(fmtMeanStd(liveRec.intactVonMises, liveRec.intactVonMisesStd))" : ""
                                let fPct = liveRec.intactAreaFraction.isFinite ? String(format: " · f_int = %.0f%%", liveRec.intactAreaFraction * 100.0) : ""
                                return " · ⟨σ₁₁⟩ = \(s11) · ⟨σ₂₂⟩ = \(s22)\(vmPart)\(fPct)"
                            }()
                            Text(String(format: "step %d · %@ = %.4f · iter %d · E = %.5f · %@ = %.3f",
                                        liveRec.loadStep, vm.activeParamLabel, liveRec.mu, liveRec.innerIter,
                                        liveRec.energy, innerMetricName, liveRec.maxAlpha))
                            let is2DPFLBFGS = (is2DPF && (vm.pfSolverMode == .quasiStaticLBFGS || vm.pfSolverMode == .newtonTR))
                            let is1DPFLBFGS = (is1DPF && vm.effectivePF1DSolverMode == .quasiStaticLBFGS)
                            let is1DElasticLBFGS = (vm.is1DElasticMode && vm.oneDSolverMode == .quasiStaticLBFGS)
                            if !liveRec.gradNorm.isFinite {
                                Text("‖g‖ = —")
                                    .foregroundStyle(.secondary)
                            } else if is2DPFLBFGS || is1DPFLBFGS {
                                let activeTol = max(1e-9, min(1e-2, vm.pfLBFGSGradTol.isFinite ? vm.pfLBFGSGradTol : 1e-5))
                                Text(String(format: "‖g‖_P = %.2e / %.1e", liveRec.gradNorm, activeTol))
                                    .foregroundStyle(liveRec.gradNorm <= activeTol ? Color.green : Color.orange)
                                    .fontWeight(.semibold)
                            } else if is1DElasticLBFGS {
                                let activeTol = max(1e-10, min(1e-2, vm.oneDLBFGSGradTol.isFinite ? vm.oneDLBFGSGradTol : 1e-6))
                                Text(String(format: "‖g‖_P = %.2e / %.1e", liveRec.gradNorm, activeTol))
                                    .foregroundStyle(liveRec.gradNorm <= activeTol ? Color.green : Color.orange)
                                    .fontWeight(.semibold)
                            } else {
                                Text(String(format: "‖g‖ = %.2e", liveRec.gradNorm))
                                    .foregroundStyle(.secondary)
                            }
                            if !intactText.isEmpty {
                                Text(intactText)
                            }
                        }
                        .font(.system(.caption, design: .monospaced))
                    }
                } else if vm.inspectingInnerSteps, (vm.isPlayingTimeline || vm.inspection.hovered == nil), !vm.innerFrames.isEmpty {
                    let idx = min(max(0, vm.selectedInnerFrameIndex), vm.innerFrames.count - 1)
                    let fr = vm.innerFrames[idx]
                    horizontalTickerSlot {
                        HStack(spacing: 8) {
                            Label("Inner \(idx + 1)/\(vm.innerFrames.count)", systemImage: "film")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                            let frGStr = fr.gradNorm.isFinite ? String(format: "%.2e", fr.gradNorm) : "—"
                            Text(String(format: "step %d · %@ = %.4f · iter %d · E = %.5f · %@ = %.3f · ‖g‖ = %@",
                                        fr.loadStep, vm.activeParamLabel, fr.mu, fr.innerIter,
                                        fr.energy, innerMetricName, fr.maxAlpha, frGStr))
                        }
                        .font(.system(.caption, design: .monospaced))
                    }
                } else if let target = vm.inspection.active {
                    let pt = target.point
                    horizontalTickerSlot {
                        HStack(spacing: 8) {
                            Text(target.branchLabel)
                                .font(.caption.weight(.semibold))
                            Text("\(vm.activeParamLabel) = \(String(format: "%.5f", pt.mu))")
                            Text("\(vm.activeFormulation == .eulerian ? "J_α" : "E") = \(pt.energy.isFinite ? String(format: "%.5f", pt.energy) : "—")")
                            Text("\(vm.activeFormulation == .eulerian ? "P" : "σ") = \(pt.extra.deviceForceP.isFinite ? String(format: "%.5f", pt.extra.deviceForceP) : "—")")
                            if pt.extra.solverGradNorm.isFinite && pt.extra.solverConverged != 1.0 {
                                let itStr = pt.extra.solverIters.isFinite ? String(format: " (%.0f it)", pt.extra.solverIters) : ""
                                Text(String(format: "⚠ ‖g‖_P = %.2e%@", pt.extra.solverGradNorm, itStr))
                                    .foregroundStyle(.orange)
                                    .fontWeight(.semibold)
                            }
                            if is2DPF || is1DPF {
                                Text("max α = \(pt.extra.maxDamage.isFinite ? String(format: "%.3f", pt.extra.maxDamage) : "—")")
                                Text("Γ = \(pt.extra.crackLength.isFinite ? String(format: "%.3f", pt.extra.crackLength) : "—")")
                            } else if is2DScalar {
                                Text("‖u_{,2}‖ = \(pt.extra.transverseNormL2.isFinite ? String(format: "%.3e", pt.extra.transverseNormL2) : "—")")
                            }
                            Text("κ = \(pt.kappaRaw.isFinite ? String(format: "%.3e", pt.kappaRaw) : "—")")
                            if pt.extra.solverGradNorm.isFinite && pt.extra.solverConverged == 1.0 {
                                let itStr = pt.extra.solverIters.isFinite ? String(format: " (%.0f it)", pt.extra.solverIters) : ""
                                Text(String(format: "‖g‖_P = %.2e ✓%@", pt.extra.solverGradNorm, itStr))
                                    .foregroundStyle(.green)
                                    .fontWeight(.semibold)
                            }
                            Text(pt.nNeg == 0 ? "Stable (0)" : (pt.nNeg < 0 ? "n₋ unchecked" : "Unstable (\(pt.nNeg))"))
                                .foregroundStyle(pt.nNeg == 0 ? Color.green : (pt.nNeg < 0 ? Color.secondary : Color.red))
                                .fontWeight(.semibold)
                            if is2DPF && (pt.extra.intactStress11.isFinite || pt.extra.intactStress22.isFinite || pt.extra.intactVonMises.isFinite) {
                                let fmtMeanStd: (Double, Double) -> String = { m, sd in
                                    guard m.isFinite else { return "—" }
                                    return sd.isFinite ? String(format: "%.4g ± %.3g", m, sd) : String(format: "%.4g", m)
                                }
                                Text("⟨σ₁₁⟩ = \(fmtMeanStd(pt.extra.intactStress11, pt.extra.intactStress11Std))")
                                Text("⟨σ₂₂⟩ = \(fmtMeanStd(pt.extra.intactStress22, pt.extra.intactStress22Std))")
                                if pt.extra.intactVonMises.isFinite {
                                    Text("⟨σ_vM⟩ = \(fmtMeanStd(pt.extra.intactVonMises, pt.extra.intactVonMisesStd))")
                                }
                                if pt.extra.intactAreaFraction.isFinite {
                                    Text(String(format: "f_int = %.0f%%", pt.extra.intactAreaFraction * 100.0))
                                }
                            }
                        }
                        .font(.system(.caption, design: .monospaced))
                    }
                } else {
                    Text(is2DPF
                        ? "Hover or click a curve to inspect the 2D damage phase field α & deformed Q1 mesh"
                        : (is2DScalar
                            ? "Hover or click a curve to inspect its 2D GPU strain/displacement field"
                            : "Hover or click a curve to inspect its spatial profile"))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                }

                if is1DPF {
                    Picker("1D Field", selection: Binding<Profile1DDisplayMode>(
                        get: { effectivePF1DMode },
                        set: { vm.pf1DProfileDisplayMode = $0 }
                    )) {
                        ForEach(availablePF1DModes) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.mini)
                    .fixedSize()
                    if vm.activeModel is PhaseField1DModel, !vm.isSolving {
                        Button {
                            openWindow(id: "stability-studio")
                        } label: {
                            Label("Stability Studio", systemImage: "bolt.shield")
                                .font(.caption2.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .fixedSize()
                        .help("Open Spectral Stability Studio (⌥⌘K) to inspect multi-mode eigenpairs, cone stability λ₊(μ), and energy slices")
                    }
                } else if !is2DActive {
                    Toggle("Overlay F", isOn: $vm.showStretchFInProfile)
                        .font(.caption)
                        .toggleStyle(.checkbox)
                        .fixedSize()
                        .help("Overlay deformation gradient F(X) = 1/η on the profile plot")
                } else if is2DPF, (vm.activeModel is PhaseFieldFracture2DModel || vm.activeModel is BilayerFracture2DModel), !vm.isSolving, (vm.inspection.hovered != nil || !vm.inspectingInnerSteps), let target = vm.inspection.active {
                    if let esc = target.point.escapeEigenmode, !esc.isEmpty {
                        let isShowing = (vm.field2DDisplayMode == .escapeEigenmode)
                        let nNegVal = target.point.escapeNNeg ?? 0
                        let l1Str = target.point.escapeLambda1.map { String(format: "%+.2e", $0) } ?? "?"
                        if isShowing {
                            Button {
                                vm.field2DDisplayMode = .damageAlpha
                                vm.field2DColormap = Field2DDisplayMode.damageAlpha.defaultColormap
                            } label: {
                                Label("β⁽¹⁾* (n₋=\(nNegVal))", systemImage: "bolt.fill")
                                    .font(.caption2.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .controlSize(.mini)
                            .fixedSize()
                            .help("Toggle pre-escape bifurcation eigenmode β⁽¹⁾* recorded before escape (λ₁=\(l1Str), n₋=\(nNegVal)) vs damage α")
                        } else {
                            Button {
                                vm.field2DDisplayMode = .escapeEigenmode
                                vm.field2DColormap = .coolwarm
                            } label: {
                                Label("β⁽¹⁾* (n₋=\(nNegVal))", systemImage: "bolt.fill")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.orange)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .fixedSize()
                            .help("Toggle pre-escape bifurcation eigenmode β⁽¹⁾* recorded before escape (λ₁=\(l1Str), n₋=\(nNegVal)) vs damage α")
                        }
                    }
                    if let ci = vm.conicInspection, ci.pointID == target.point.id {
                        if ci.isIncrementalMode {
                            let statusTag = ci.isStable ? "I-Stable" : "Bifurc!"
                            Text(String(format: "λ₁=%+.2e · n₋=%d (%@)", ci.lambdaCone, max(0, ci.nNegUnconstrained), statusTag))
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(ci.isStable ? Color.green : Color.red)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        } else {
                            let statusTag = ci.isStable
                                ? (ci.isPurelyBilateral ? "C Stable" : "δα≥0 Stable")
                                : "Snap!"
                            Text(String(format: "λ_c=%+.2e (%@)", ci.lambdaCone, statusTag))
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(ci.isStable ? Color.green : Color.red)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                    }
                    Button {
                        openWindow(id: "stability-studio")
                    } label: {
                        Label("Stability", systemImage: "bolt.shield")
                            .font(.caption2.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .fixedSize()
                    .help("Open Spectral Stability Studio (⌥⌘K) to inspect multi-mode eigenpairs (Ball Nᵢ), cone stability (δα ≥ 0), spectrum vs. μ, and energy slices")
                } else if let buckModel = vm.activeModel as? BucklingFracture2DModel, !vm.isSolving {
                    Text(buckModel.bilayer != nil ? "8-DOF FvK+MITC4" : "6-DOF FvK+MITC4")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .help("Föppl–von Kármán nonlinear membrane + MITC4 out-of-plane plate buckling model")
                } else if vm.activeModel is BilayerFracture2DModel, !vm.isSolving {
                    Text("5-DOF Bilayer")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .help("5-DOF coupled brittle film + elastoplastic continuum substrate model")
                }

                if resolvedSpatial != nil || vm.hasExportableData {
                    Menu {
                        VarContExportMenuContent(vm: vm)
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                            .font(.caption2.weight(.medium))
                    }
                    .menuStyle(.borderedButton)
                    .controlSize(.mini)
                    .fixedSize()
                    .disabled(vm.isSolving || vm.isExporting)
                }
            }
            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(nsColor: .controlBackgroundColor))

            let timelineEntries = vm.currentPlaybackEntries()
            let stepCount = vm.activeInspectedBranchInfo?.branch.points.count ?? 0
            let hasInner = !vm.innerFrames.isEmpty
            if !vm.isSolving && (timelineEntries.count > 1 || stepCount > 1 || hasInner || !vm.innerRecords.isEmpty) {
                let activeIdx = vm.activeTimelineIndex(in: timelineEntries)
                let escapePoints = (vm.activeInspectedBranchInfo?.branch.points ?? []).enumerated().filter { $0.element.escapeEigenmode != nil }
                let canExportMovie = ((vm.playbackMode == .innerOnly && hasInner)
                    || (vm.playbackMode == .loadStepsOnly && stepCount >= 2)
                    || (vm.playbackMode == .combined && (stepCount >= 2 || hasInner)))
                Divider()
                timelinePlaybackBar(
                    timelineEntries: timelineEntries,
                    activeIdx: activeIdx,
                    stepCount: stepCount,
                    hasInner: hasInner,
                    escapePoints: escapePoints,
                    canExportMovie: canExportMovie
                )
            }

            Divider()

            if let resolved = resolvedSpatial, let model = vm.activeModel {
                let spinodal = model.spinodalInterval1D

                switch resolved.snapshot {
                case .profile1D(let profile):
                    VStack(spacing: 4) {
                        ProfileCurveCanvas(
                            profile: profile,
                            spinodal: spinodal,
                            showStretchF: vm.showStretchFInProfile,
                            fieldLabel: model.fieldLabel,
                            pf1DDisplayMode: effectivePF1DMode
                        )
                        .frame(minHeight: 112)

                        DeformedBarStripView(profile: profile)
                            .frame(height: profile.substrateW != nil ? 44 : 30)
                            .padding(.horizontal, 48)
                            .padding(.bottom, 6)
                    }
                    .background(Color(nsColor: .textBackgroundColor))
                case .field2D(let snap):
                    let snapKey: Int = {
                        var hasher = Hasher()
                        if vm.isSolving, vm.pfLiveInnerPreview, let lr = vm.liveInnerRecord {
                            hasher.combine("live")
                            hasher.combine(lr.id)
                        } else if vm.isSolving, vm.pfLiveInnerPreview {
                            hasher.combine("live_init")
                            hasher.combine(vm.tree.branches.first?.id)
                            hasher.combine(snap.maxAbsWz.bitPattern)
                            hasher.combine(snap.alpha?.first?.bitPattern ?? 0)
                        } else if vm.inspectingInnerSteps, (vm.isPlayingTimeline || vm.inspection.hovered == nil), !vm.innerFrames.isEmpty {
                            let idx = min(max(0, vm.selectedInnerFrameIndex), vm.innerFrames.count - 1)
                            hasher.combine("inner")
                            hasher.combine(vm.innerFrames[idx].id)
                        } else if let target = vm.inspection.active {
                            hasher.combine(target.point.id)
                            hasher.combine(target.branchID)
                            hasher.combine(target.point.mu.bitPattern)
                        }
                        hasher.combine(snap.isPhaseField)
                        hasher.combine(snap.conicMode != nil)
                        if snap.conicMode != nil {
                            hasher.combine(vm.conicAutoSwitchToken)
                        }
                        hasher.combine(snap.escapeEigenmode != nil)
                        if let esc = snap.escapeEigenmode {
                            hasher.combine(esc.first?.bitPattern ?? 0)
                        }
                        hasher.combine(snap.meshGeometryTag)
                        hasher.combine(snap.nx)
                        hasher.combine(snap.ny)
                        hasher.combine(snap.subdivisions)
                        hasher.combine(snap.lx.bitPattern)
                        hasher.combine(snap.ly.bitPattern)
                        return hasher.finalize()
                    }()
                    Field2DInspectorView(
                        snapshot: snap,
                        snapshotKey: snapKey,
                        deformScale: $vm.field2DDeformScale,
                        displayMode: $vm.field2DDisplayMode,
                        colormap: $vm.field2DColormap,
                        showWireframe: $vm.field2DShowWireframe,
                        showGrainBoundaries: $vm.field2DShowGrainBoundaries,
                        showCrackOverlay: $vm.field2DShowCrackOverlay,
                        showQuiver: $vm.field2DShowQuiver,
                        showFFT: $vm.field2DShowFFT,
                        fftLogScale: $vm.field2DFFTLogScale,
                        stabilityMap: vm.pfStabilityMap,
                        autoSelectConicToken: vm.conicAutoSwitchToken,
                        suppressAutoDisplaySync: vm.isSuppressingPresetEdits,
                        paramLabel: vm.activeParamLabel,
                        branchEvolutionKey: {
                            var h = Hasher()
                            let bid = vm.inspection.active?.branchID ?? vm.tree.branches.first?.id
                            h.combine(bid)
                            let br = vm.tree.branches.first(where: { $0.id == bid }) ?? vm.tree.branches.first
                            h.combine(br?.points.count ?? 0)
                            h.combine(br?.points.last?.id)
                            h.combine(snap.meshGeometryTag)
                            return h.finalize()
                        }(),
                        computeTopologyEvolution: vm.activeModel is any PhaseField2DInspectable ? makeTopologyEvolutionRunner(solvedEll: snap.pfEll) : nil
                    )
                }
            } else {
                Text("No active equilibrium state selected.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
            }
        }
        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
    }

    private func horizontalTickerSlot<Content: View>(@ViewBuilder content: @escaping () -> Content) -> some View {
        Color.clear
            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, minHeight: 18, maxHeight: 18)
            .overlay(alignment: .leading) {
                ScrollView(.horizontal, showsIndicators: false) {
                    content()
                        .frame(minHeight: 18, alignment: .center)
                }
            }
            .clipped()
    }

    private func timelinePlaybackModeBinding() -> Binding<PlaybackTimelineMode> {
        Binding(
            get: { vm.playbackMode },
            set: { newMode in
                vm.stopTimelinePlayback()
                vm.playbackMode = newMode
                let nextEntries = vm.currentPlaybackEntries(modeOverride: newMode)
                if !nextEntries.isEmpty {
                    let clamped = min(max(0, vm.activeTimelineIndex(in: nextEntries)), nextEntries.count - 1)
                    vm.selectTimelineIndex(clamped, in: nextEntries)
                }
            }
        )
    }

    @ViewBuilder
    private func timelineSourceControl(stepCount: Int, hasInner: Bool, segmented: Bool, segWidth: CGFloat) -> some View {
        if hasInner {
            let allCount = vm.currentPlaybackEntries(modeOverride: .combined).count
            let picker = Picker("Timeline", selection: timelinePlaybackModeBinding()) {
                Text("All (\(allCount))").tag(PlaybackTimelineMode.combined)
                Text("Steps (\(stepCount))").tag(PlaybackTimelineMode.loadStepsOnly)
                Text("Inner (\(vm.innerFrames.count))").tag(PlaybackTimelineMode.innerOnly)
            }
            .labelsHidden()
            .controlSize(.mini)
            if segmented {
                picker
                    .pickerStyle(.segmented)
                    .frame(width: segWidth)
                    .fixedSize()
            } else {
                picker
                    .pickerStyle(.menu)
                    .fixedSize()
            }
        } else if stepCount > 1 {
            Label("Steps (\(stepCount))", systemImage: "film.stack")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .fixedSize()
        } else {
            Text("Recorded \(vm.innerRecords.count) inner iterations")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    @ViewBuilder
    private func timelineTransportControls(timelineEntries: [AnimationPlaybackEntry], activeIdx: Int, sliderMinWidth: CGFloat) -> some View {
        if timelineEntries.count > 1 {
            Button { vm.toggleTimelinePlayback() } label: {
                Image(systemName: vm.isPlayingTimeline ? "pause.fill" : "play.fill")
                    .font(.caption2)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .fixedSize()
            .help(vm.isPlayingTimeline ? "Pause Animation" : "Play Chronological Animation")

            Button {
                vm.stopTimelinePlayback()
                vm.selectTimelineIndex(max(0, activeIdx - 1), in: timelineEntries)
            } label: {
                Image(systemName: "chevron.left").font(.caption2)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .fixedSize()
            .disabled(activeIdx <= 0)

            Slider(
                value: Binding(
                    get: { Double(activeIdx) },
                    set: { val in
                        vm.stopTimelinePlayback()
                        vm.selectTimelineIndex(Int(val.rounded()), in: timelineEntries)
                    }
                ),
                in: 0...Double(max(1, timelineEntries.count - 1)),
                step: 1
            )
            .controlSize(.small)
            .frame(minWidth: sliderMinWidth)
            .layoutPriority(1)

            Button {
                vm.stopTimelinePlayback()
                vm.selectTimelineIndex(min(timelineEntries.count - 1, activeIdx + 1), in: timelineEntries)
            } label: {
                Image(systemName: "chevron.right").font(.caption2)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .fixedSize()
            .disabled(activeIdx >= timelineEntries.count - 1)

            Text("\(activeIdx + 1)/\(timelineEntries.count)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }

    @ViewBuilder
    private func timelineEscapeMenu(escapePoints: [(offset: Int, element: BranchPoint)]) -> some View {
        if !escapePoints.isEmpty {
            Menu {
                ForEach(escapePoints, id: \.offset) { idx, pt in
                    let l1Str = pt.escapeLambda1.map { String(format: "%+.2e", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "?"
                    Button("Step \(idx + 1) · \(vm.activeParamLabel)=\(String(format: "%.4g", locale: Locale(identifier: "en_US_POSIX"), pt.mu)) (n₋=\(pt.escapeNNeg ?? 0), λ₁=\(l1Str))") {
                        vm.jumpToEscapeStep(pointIndex: idx, showMode: true)
                    }
                }
            } label: {
                Label("\(escapePoints.count) β⁽¹⁾*", systemImage: "bolt.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
            }
            .menuStyle(.borderedButton)
            .controlSize(.mini)
            .fixedSize()
            .help("Jump directly to a bifurcation step where eigenmode escape triggered and view its pre-escape mode β⁽¹⁾")
        }
    }

    @ViewBuilder
    private func timelineClipsMenu(stepCount: Int, hasInner: Bool, canExportMovie: Bool) -> some View {
        if stepCount >= 2 || hasInner || !vm.innerRecords.isEmpty {
            Menu {
                if stepCount >= 2 || hasInner {
                    Button {
                        VectorExporter.exportAnimationMovieMP4(
                            vm: vm,
                            includeInner: vm.playbackMode != .loadStepsOnly,
                            innerOnly: vm.playbackMode == .innerOnly,
                            composite: true
                        )
                    } label: {
                        Label("Movie (.mp4)", systemImage: "film")
                    }
                    .disabled(vm.isExporting || !canExportMovie)
                }
                if !vm.innerRecords.isEmpty {
                    Button {
                        VectorExporter.exportInnerMinimizationCSV(vm: vm)
                    } label: {
                        Label("Inner CSV", systemImage: "tablecells")
                    }
                }
                if stepCount >= 2 || hasInner {
                    Button {
                        VectorExporter.exportAllAnimationImagesFolder(vm: vm, includeInner: vm.playbackMode != .loadStepsOnly, composite: false)
                    } label: {
                        Label("Save Images…", systemImage: "photo.on.rectangle")
                    }
                    .disabled(vm.isExporting || !canExportMovie)
                }
            } label: {
                Label("Clips", systemImage: "film")
                    .font(.caption2.weight(.medium))
            }
            .menuStyle(.borderedButton)
            .controlSize(.mini)
            .fixedSize()
            .help("Export animation movie (.mp4), inner minimization CSV, or PNG image sequence")
        }
    }

    private func timelinePlaybackBar(
        timelineEntries: [AnimationPlaybackEntry],
        activeIdx: Int,
        stepCount: Int,
        hasInner: Bool,
        escapePoints: [(offset: Int, element: BranchPoint)],
        canExportMovie: Bool
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            // Wide tier: full inline playback & export buttons
            HStack(spacing: 8) {
                timelineSourceControl(stepCount: stepCount, hasInner: hasInner, segmented: true, segWidth: 216)
                timelineTransportControls(timelineEntries: timelineEntries, activeIdx: activeIdx, sliderMinWidth: 50)
                timelineEscapeMenu(escapePoints: escapePoints)
                Spacer(minLength: 4)
                if stepCount >= 2 || hasInner {
                    Button {
                        VectorExporter.exportAnimationMovieMP4(
                            vm: vm,
                            includeInner: vm.playbackMode != .loadStepsOnly,
                            innerOnly: vm.playbackMode == .innerOnly,
                            composite: true
                        )
                    } label: {
                        Label("Movie (.mp4)", systemImage: "film")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .fixedSize()
                    .disabled(vm.isExporting || !canExportMovie)
                    .help("Export H.264 .mp4 animation covering the selected timeline (load steps + inner minimizations if saved)")
                }
                if !vm.innerRecords.isEmpty {
                    Button("Inner CSV") { VectorExporter.exportInnerMinimizationCSV(vm: vm) }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .fixedSize()
                }
                if stepCount >= 2 || hasInner {
                    Button("Save Images…") {
                        VectorExporter.exportAllAnimationImagesFolder(vm: vm, includeInner: vm.playbackMode != .loadStepsOnly, composite: false)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .fixedSize()
                    .disabled(vm.isExporting || !canExportMovie)
                }
            }

            // Medium tier: segmented timeline picker + compact Clips menu
            HStack(spacing: 8) {
                timelineSourceControl(stepCount: stepCount, hasInner: hasInner, segmented: true, segWidth: 204)
                timelineTransportControls(timelineEntries: timelineEntries, activeIdx: activeIdx, sliderMinWidth: 50)
                timelineEscapeMenu(escapePoints: escapePoints)
                Spacer(minLength: 4)
                timelineClipsMenu(stepCount: stepCount, hasInner: hasInner, canExportMovie: canExportMovie)
            }

            // Narrow tier (540pt center pane): compact .menu timeline picker + compact Clips menu
            HStack(spacing: 6) {
                timelineSourceControl(stepCount: stepCount, hasInner: hasInner, segmented: false, segWidth: 0)
                timelineTransportControls(timelineEntries: timelineEntries, activeIdx: activeIdx, sliderMinWidth: 48)
                timelineEscapeMenu(escapePoints: escapePoints)
                Spacer(minLength: 2)
                timelineClipsMenu(stepCount: stepCount, hasInner: hasInner, canExportMovie: canExportMovie)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.7))
    }

    private func makeTopologyEvolutionRunner(solvedEll: Double) -> @MainActor (Double) async -> [CrackTopologyEvolutionPoint2D] {
        return { alphaTh in
            guard let pfInspect = vm.activeModel as? any PhaseField2DInspectable,
                  let targetBranchID = vm.inspection.active?.branchID ?? vm.tree.branches.first?.id,
                  let branch = vm.tree.branches.first(where: { $0.id == targetBranchID }) ?? vm.tree.branches.first else {
                return []
            }
            let filmMesh = pfInspect.mesh
            let ell = solvedEll > 0.0 ? solvedEll : vm.pfEll
            let pts = branch.points
            return await Task.detached(priority: .userInitiated) {
                let strideN = max(1, pts.count / 24)
                var out: [CrackTopologyEvolutionPoint2D] = []
                var indices: [Int] = Array(stride(from: 0, to: pts.count, by: strideN))
                if let last = pts.indices.last, indices.last != last { indices.append(last) }
                let opts = CrackTopologyOptions(alphaThreshold: alphaTh, maxRasterSide: 192)
                for i in indices {
                    let bp = pts[i]
                    var alphaNodes = [Double](repeating: 0.0, count: filmMesh.nNodes)
                    for nd in 0..<filmMesh.nNodes {
                        let dof = filmMesh.alphaNodeToCoupled[nd]
                        if dof >= 0 && dof < bp.w.count { alphaNodes[nd] = bp.w[dof] }
                    }
                    let res = CrackTopologyAnalyzer2D.analyze(mesh: filmMesh, alphaAtNodes: alphaNodes, ell: ell, options: opts)
                    out.append(CrackTopologyEvolutionPoint2D(mu: bp.mu, summary: res.summary))
                }
                return out
            }.value
        }
    }
}

private struct ProfileCurveCanvas: View {
    let profile: NodalProfile
    let spinodal: (Double, Double)?
    let showStretchF: Bool
    let fieldLabel: String
    var pf1DDisplayMode: Profile1DDisplayMode = .damageAndStrain

    var body: some View {
        Canvas { ctx, size in
            let xs = profile.isEulerian ? profile.coordY : profile.coordX
            let primarySeries: [Double]
            let secondarySeries: [Double]?
            let primaryColor: Color
            let secondaryColor: Color
            let primaryName: String
            let secondaryName: String?
            let secondaryFixedZeroOne: Bool

            if profile.isPhaseField1D {
                switch pf1DDisplayMode {
                case .damageAndStrain:
                    primarySeries = profile.primaryField
                    secondarySeries = profile.alpha
                    primaryColor = .blue
                    secondaryColor = .red
                    primaryName = "ε_f(X)"
                    secondaryName = "α(X) ∈ [0,1]"
                    secondaryFixedZeroOne = true
                case .damageAlpha:
                    primarySeries = profile.alpha ?? profile.primaryField
                    secondarySeries = nil
                    primaryColor = .red
                    secondaryColor = .teal
                    primaryName = "α(X)"
                    secondaryName = nil
                    secondaryFixedZeroOne = false
                case .filmStrain:
                    primarySeries = profile.primaryField
                    secondarySeries = nil
                    primaryColor = .blue
                    secondaryColor = .teal
                    primaryName = "ε_f(X)"
                    secondaryName = nil
                    secondaryFixedZeroOne = false
                case .displacements:
                    primarySeries = profile.displacementW
                    secondarySeries = profile.substrateW
                    primaryColor = .blue
                    secondaryColor = .teal
                    primaryName = "w_f(X)"
                    secondaryName = profile.substrateW != nil ? "w_s(X)" : nil
                    secondaryFixedZeroOne = false
                case .subPlasticStrain:
                    primarySeries = profile.substratePlasticStrain ?? profile.substrateStrain ?? profile.primaryField
                    secondarySeries = nil
                    primaryColor = .orange
                    secondaryColor = .teal
                    primaryName = profile.substratePlasticStrain != nil ? "p_sub(X)" : "ε_s(X)"
                    secondaryName = nil
                    secondaryFixedZeroOne = false
                case .interfaceSlip:
                    primarySeries = profile.interfaceSlip ?? profile.displacementW
                    secondarySeries = nil
                    primaryColor = .purple
                    secondaryColor = .teal
                    primaryName = "p_int(X)"
                    secondaryName = nil
                    secondaryFixedZeroOne = false
                case .toughnessGc:
                    primarySeries = profile.gcField ?? profile.primaryField
                    secondarySeries = nil
                    primaryColor = .green
                    secondaryColor = .teal
                    primaryName = "G_c(X)"
                    secondaryName = nil
                    secondaryFixedZeroOne = false
                }
            } else {
                primarySeries = profile.primaryField
                secondarySeries = showStretchF ? profile.stretchF : nil
                primaryColor = .blue
                secondaryColor = .teal
                primaryName = fieldLabel
                secondaryName = showStretchF ? "F(X)" : nil
                secondaryFixedZeroOne = false
            }

            let ys = primarySeries
            guard xs.count >= 2, ys.count == xs.count else { return }

            let padL: CGFloat = 58, padR: CGFloat = secondaryFixedZeroOne ? 42 : 20, padT: CGFloat = 12, padB: CGFloat = 22
            let rect = CGRect(
                x: padL, y: padT,
                width: max(40, size.width - padL - padR),
                height: max(30, size.height - padT - padB)
            )

            let finiteXs = xs.filter(\.isFinite)
            guard let xMin = finiteXs.min(), let xMaxRaw = finiteXs.max() else { return }
            let xMax = max(xMin + 1e-6, xMaxRaw)

            var finiteYs = ys.filter(\.isFinite)
            if let sec = secondarySeries, !secondaryFixedZeroOne {
                finiteYs.append(contentsOf: sec.filter(\.isFinite))
            }
            guard var yLo = finiteYs.min(), var yHi = finiteYs.max() else { return }
            let minSpan = profile.isPhaseField1D ? 0.02 : 0.2
            let dy = max(minSpan, max(yHi - yLo, max(abs(yLo), abs(yHi)) * 1e-6))
            yLo -= 0.1 * dy
            yHi += 0.1 * dy
            if profile.isPhaseField1D && pf1DDisplayMode == .damageAlpha {
                yLo = min(yLo, -0.05)
                yHi = max(yHi, 1.05)
            }

            func pt(_ x: Double, _ y: Double) -> CGPoint {
                let fx = (x - xMin) / (xMax - xMin)
                let fy = (y - yLo) / (yHi - yLo)
                return CGPoint(x: rect.minX + fx * rect.width, y: rect.maxY - fy * rect.height)
            }

            func ptSecondary(_ x: Double, _ y: Double) -> CGPoint {
                guard secondaryFixedZeroOne else { return pt(x, y) }
                let fx = (x - xMin) / (xMax - xMin)
                let fy = (y - (-0.05)) / 1.10
                return CGPoint(x: rect.minX + fx * rect.width, y: rect.maxY - fy * rect.height)
            }

            // Spinodal horizontal band (W'' < 0)
            if !profile.isPhaseField1D, let (sM, sP) = spinodal, sM.isFinite {
                let bandLo = max(yLo, sM)
                let bandHi = min(yHi, sP.isFinite ? sP : yHi)
                if bandHi > bandLo {
                    let topY = pt(xMin, bandHi).y
                    let botY = pt(xMin, bandLo).y
                    ctx.fill(
                        Path(CGRect(x: rect.minX, y: topY, width: rect.width, height: botY - topY)),
                        with: .color(Color.orange.opacity(0.11))
                    )
                }
            }

            // Frame
            ctx.stroke(Path(rect), with: .color(Color.primary.opacity(0.20)), lineWidth: 0.9)

            // Primary field curve
            var path = Path()
            var started = false
            for i in 0..<xs.count {
                guard xs[i].isFinite && ys[i].isFinite else {
                    started = false
                    continue
                }
                let p = pt(xs[i], ys[i])
                if !started {
                    path.move(to: p)
                    started = true
                } else {
                    path.addLine(to: p)
                }
            }
            ctx.stroke(path, with: .color(primaryColor), lineWidth: 2.0)

            // Optional secondary overlay (α(X), w_s(X), or F(X))
            if let sec = secondarySeries {
                var sPath = Path()
                var sStarted = false
                for i in 0..<min(xs.count, sec.count) {
                    let sv = sec[i]
                    guard xs[i].isFinite && sv.isFinite else {
                        sStarted = false
                        continue
                    }
                    let p = ptSecondary(xs[i], sv)
                    if !sStarted {
                        sPath.move(to: p)
                        sStarted = true
                    } else {
                        sPath.addLine(to: p)
                    }
                }
                if secondaryFixedZeroOne {
                    ctx.stroke(sPath, with: .color(secondaryColor), lineWidth: 1.8)
                } else {
                    ctx.stroke(sPath, with: .color(secondaryColor), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
            }

            // Left axis labels
            let fmt = abs(yHi - yLo) < 0.2 ? "%.3f" : "%.2f"
            ctx.draw(
                Text(String(format: fmt, yHi)).font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary),
                at: CGPoint(x: padL - 6, y: rect.minY + 4),
                anchor: .trailing
            )
            ctx.draw(
                Text(String(format: fmt, yLo)).font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary),
                at: CGPoint(x: padL - 6, y: rect.maxY - 4),
                anchor: .trailing
            )

            // Right axis labels when overlaying α(X) ∈ [0, 1]
            if secondaryFixedZeroOne {
                ctx.draw(
                    Text("1.0").font(.system(size: 9, design: .monospaced)).foregroundStyle(secondaryColor),
                    at: CGPoint(x: rect.maxX + 6, y: rect.minY + 4),
                    anchor: .leading
                )
                ctx.draw(
                    Text("0.0").font(.system(size: 9, design: .monospaced)).foregroundStyle(secondaryColor),
                    at: CGPoint(x: rect.maxX + 6, y: rect.maxY - 4),
                    anchor: .leading
                )
            }

            ctx.draw(Text(primaryName).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(primaryColor), at: CGPoint(x: rect.minX + 6, y: rect.minY + 9), anchor: .leading)
            if let sName = secondaryName {
                ctx.draw(Text(sName).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(secondaryColor), at: CGPoint(x: rect.maxX - 6, y: rect.minY + 9), anchor: .trailing)
            }
            let xAxisText = profile.isEulerian
                ? "y ∈ [0, λ]"
                : (abs(xMax - 1.0) < 1e-6 ? "X ∈ [0, 1]" : String(format: "X ∈ [0, %.2g]", xMax))
            ctx.draw(Text(xAxisText).font(.system(size: 9.5)).foregroundStyle(.secondary), at: CGPoint(x: rect.midX, y: rect.maxY + 11))
        }
    }
}

/// Visual 1D deformed bar (or stacked film + substrate bilayer) colored by local strain/damage/plasticity.
private struct DeformedBarStripView: View {
    let profile: NodalProfile

    private func damageColor(_ alpha: Double) -> Color {
        let a = min(1.0, max(0.0, alpha))
        if a < 0.5 {
            let s = a / 0.5
            return Color(red: 0.18 + 0.72 * s, green: 0.45 - 0.15 * s, blue: 0.78 - 0.58 * s)
        } else {
            let s = (a - 0.5) / 0.5
            return Color(red: 0.90 - 0.65 * s, green: 0.30 - 0.25 * s, blue: 0.20 - 0.15 * s)
        }
    }

    private func scalarColor(_ val: Double, lo: Double, span: Double, plasticPalette: Bool) -> Color {
        let t = span > 1e-12 ? min(1.0, max(0.0, (val - lo) / span)) : (plasticPalette ? 0.0 : 0.5)
        if plasticPalette {
            return Color(red: 0.22 + 0.73 * t, green: 0.30 + 0.28 * t * (1.0 - t), blue: 0.38 - 0.32 * t)
        }
        return Color(red: 0.12 + 0.80 * t, green: 0.45 - 0.18 * t, blue: 0.82 - 0.68 * t)
    }

    private func drawStrip(
        ctx: GraphicsContext,
        size: CGSize,
        xs: [Double],
        coords: [Double],
        yLo: Double,
        ySpan: Double,
        midY: CGFloat,
        barHeight: CGFloat,
        colorAtSegment: (Int) -> Color,
        beadStride: Int = 28
    ) {
        let x0Ref = xs.first ?? 0.0
        let xSpanRef = max(1e-9, (xs.last ?? 1.0) - x0Ref)

        for i in 0..<(coords.count - 1) {
            guard coords[i].isFinite, coords[i + 1].isFinite else { continue }
            let px0 = CGFloat((coords[i] - yLo) / ySpan) * size.width
            let px1 = CGFloat((coords[i + 1] - yLo) / ySpan) * size.width
            let segRect = CGRect(
                x: min(px0, px1),
                y: midY - barHeight * 0.5,
                width: max(1.0, abs(px1 - px0)),
                height: barHeight
            )
            ctx.fill(Path(segRect), with: .color(colorAtSegment(i)))
        }

        for b in 0...beadStride {
            let xTarget = x0Ref + xSpanRef * (Double(b) / Double(beadStride))
            var lo = 0
            var hi = xs.count - 2
            while lo < hi {
                let mid = (lo + hi) / 2
                if xs[mid + 1] < xTarget { lo = mid + 1 } else { hi = mid }
            }
            guard xs[lo].isFinite, xs[lo + 1].isFinite, coords[lo].isFinite, coords[lo + 1].isFinite else { continue }
            let denom = max(1e-12, xs[lo + 1] - xs[lo])
            let frac = min(1.0, max(0.0, (xTarget - xs[lo]) / denom))
            let yBead = coords[lo] + frac * (coords[lo + 1] - coords[lo])
            let px = CGFloat((yBead - yLo) / ySpan) * size.width
            let r: CGFloat = barHeight < 11 ? 1.9 : 2.3
            let bead = CGRect(x: px - r, y: midY - r, width: 2 * r, height: 2 * r)
            ctx.fill(Path(ellipseIn: bead), with: .color(.white.opacity(0.92)))
            ctx.stroke(Path(ellipseIn: bead), with: .color(.black.opacity(0.45)), lineWidth: 0.7)
        }

        ctx.stroke(
            Path(roundedRect: CGRect(x: 0, y: midY - barHeight * 0.5, width: size.width, height: barHeight), cornerRadius: 3),
            with: .color(Color.primary.opacity(0.35)),
            lineWidth: 1.0
        )
    }

    var body: some View {
        Canvas { ctx, size in
            let ys = profile.coordY
            let xs = profile.coordX
            let field = profile.primaryField
            guard ys.count >= 2, xs.count == ys.count, field.count == ys.count else { return }

            let finiteYs = ys.filter(\.isFinite)
            guard var yLo = finiteYs.min(), var yHiRaw = finiteYs.max() else { return }

            if let wSub = profile.substrateW, wSub.count == xs.count {
                let wFilm = profile.displacementW
                let ySub: [Double] = (0..<xs.count).map { i in
                    (wFilm.count == xs.count ? (ys[i] - wFilm[i]) : xs[i]) + wSub[i]
                }
                let finiteSub = ySub.filter(\.isFinite)
                if let sLo = finiteSub.min(), let sHi = finiteSub.max() {
                    yLo = min(yLo, sLo)
                    yHiRaw = max(yHiRaw, sHi)
                }
                let ySpan = max(1e-6, yHiRaw - yLo)
                let alphaArr = profile.alpha ?? Array(repeating: 0.0, count: xs.count)
                let subScalar = profile.substratePlasticStrain ?? profile.substrateStrain ?? Array(repeating: 0.0, count: xs.count)
                let isPlastic = profile.substratePlasticStrain != nil
                let finSubSc = subScalar.filter(\.isFinite)
                let scLo = isPlastic ? 0.0 : (finSubSc.min() ?? 0.0)
                let scHi = finSubSc.max() ?? 0.0
                let scSpan = scHi - scLo

                drawStrip(
                    ctx: ctx, size: size, xs: xs, coords: ys,
                    yLo: yLo, ySpan: ySpan, midY: size.height * 0.28, barHeight: 10,
                    colorAtSegment: { i in damageColor(0.5 * (alphaArr[i] + alphaArr[i + 1])) }
                )
                drawStrip(
                    ctx: ctx, size: size, xs: xs, coords: ySub,
                    yLo: yLo, ySpan: ySpan, midY: size.height * 0.72, barHeight: 10,
                    colorAtSegment: { i in
                        scalarColor(0.5 * (subScalar[i] + subScalar[i + 1]), lo: scLo, span: scSpan, plasticPalette: isPlastic)
                    }
                )
            } else if let alphaArr = profile.alpha, alphaArr.count == xs.count {
                let ySpan = max(1e-6, yHiRaw - yLo)
                drawStrip(
                    ctx: ctx, size: size, xs: xs, coords: ys,
                    yLo: yLo, ySpan: ySpan, midY: size.height * 0.5, barHeight: 12,
                    colorAtSegment: { i in damageColor(0.5 * (alphaArr[i] + alphaArr[i + 1])) }
                )
            } else {
                let finiteField = field.filter(\.isFinite)
                guard let fLo = finiteField.min(), let fHiRaw = finiteField.max() else { return }
                let ySpan = max(1e-6, yHiRaw - yLo)
                let fSpan = fHiRaw - fLo
                drawStrip(
                    ctx: ctx, size: size, xs: xs, coords: ys,
                    yLo: yLo, ySpan: ySpan, midY: size.height * 0.5, barHeight: 12,
                    colorAtSegment: { i in
                        scalarColor(0.5 * (field[i] + field[i + 1]), lo: fLo, span: fSpan, plasticPalette: false)
                    }
                )
            }
        }
    }
}
