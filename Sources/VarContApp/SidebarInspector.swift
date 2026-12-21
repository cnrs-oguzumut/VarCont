import SwiftUI
import AppKit
import VarContCore

private let posixLocale = Locale(identifier: "en_US_POSIX")
private func posixFormat(_ format: String, _ args: CVarArg...) -> String {
    String(format: format, locale: posixLocale, arguments: args)
}

private struct SidebarSolverClassification {
    let bilayerActive2D: Bool
    let is2DPFLBFGS: Bool
    let is2DPFNewtonTR: Bool
    let is2DPFMinimizer: Bool
    let is1DPFLBFGS: Bool
    let is1DElasticLBFGS: Bool
    let is2DPDAS: Bool
    let is1DPDAS: Bool
    let isReversibleBilayerPDAS: Bool
    let isLBFGS: Bool
    let isMinimizer: Bool
    let isIrrevPDAS: Bool
    let isContinuation: Bool
    let outputHasActiveDiagnostics: Bool

    @MainActor
    init(vm: StudioViewModel) {
        let bilayer2D = vm.useElasticFoundation && vm.pfUseBilayerSubstrate
        let p2NewtonTR = vm.isPhaseField2DMode && !vm.pfUseOutOfPlane && vm.pfSolverMode == .newtonTR
        let p2LBFGS = vm.isPhaseField2DMode && (vm.pfSolverMode == .quasiStaticLBFGS || vm.pfUseOutOfPlane)
        let p1LBFGS = vm.isPhaseField1DMode && vm.effectivePF1DSolverMode == .quasiStaticLBFGS
        let e1LBFGS = vm.is1DElasticMode && vm.oneDSolverMode == .quasiStaticLBFGS
        let p2PDAS = vm.isPhaseField2DMode && !vm.pfUseOutOfPlane && vm.pfSolverMode == .continuation
            && (vm.pfIrreversible || vm.pf2DRequiresIrreversibility || bilayer2D)
        let p1PDAS = vm.isPhaseField1DMode && vm.effectivePF1DSolverMode == .continuation
            && (vm.pf1DIrreversible || vm.pf1DRequiresIrreversibility)
        let revBilayerPDAS = p2PDAS && bilayer2D && !(vm.pfIrreversible || vm.pf2DRequiresIrreversibility)
        let lbfgs = p2LBFGS || p1LBFGS || e1LBFGS
        let minimizer = lbfgs || p2NewtonTR
        let pdas = p2PDAS || p1PDAS

        self.bilayerActive2D = bilayer2D
        self.is2DPFLBFGS = p2LBFGS
        self.is2DPFNewtonTR = p2NewtonTR
        self.is2DPFMinimizer = p2LBFGS || p2NewtonTR
        self.is1DPFLBFGS = p1LBFGS
        self.is1DElasticLBFGS = e1LBFGS
        self.is2DPDAS = p2PDAS
        self.is1DPDAS = p1PDAS
        self.isReversibleBilayerPDAS = revBilayerPDAS
        self.isLBFGS = lbfgs
        self.isMinimizer = minimizer
        self.isIrrevPDAS = pdas
        self.isContinuation = !minimizer && !pdas

        if p2LBFGS || p2NewtonTR {
            self.outputHasActiveDiagnostics = vm.pfLiveInnerPreview
                || vm.pfRecordInnerSteps
                || (!vm.pfUseOutOfPlane && (vm.pfLBFGSComputeStability || vm.pfLBFGSAlgorithm3Escape))
        } else if p2PDAS {
            self.outputHasActiveDiagnostics = vm.pfLiveInnerPreview
                || vm.pfRecordInnerSteps
                || vm.pfPDASConicStability
                || vm.computeH1
        } else if p1LBFGS {
            self.outputHasActiveDiagnostics = vm.pfLiveInnerPreview
                || vm.pfRecordInnerSteps
                || (!vm.pf1DRequiresLBFGS && vm.pfLBFGSComputeStability)
        } else if p1PDAS {
            self.outputHasActiveDiagnostics = vm.pfLiveInnerPreview || vm.computeH1
        } else if e1LBFGS {
            self.outputHasActiveDiagnostics = vm.pfLiveInnerPreview
                || vm.pfRecordInnerSteps
                || vm.pfLBFGSComputeStability
        } else {
            self.outputHasActiveDiagnostics = vm.computeH1
        }
    }
}

private struct SidebarMeshDiagnostics {
    let maxMesh: Int
    let cNx: Int
    let cNy: Int
    let ellOverH: Double
    let nNodesEst: Int
    let nActiveSubBC: Int
    let nActiveFilmBC: Int
    let customGeometryMissingBCs: Bool
    let nonCustomZeroLoad: Bool
    let gridClamped: Bool
    let underResolved2D: Bool

    let safeNe1D: Int
    let h1D: Double
    let ellOverH1D: Double
    let underResolved1D: Bool

    let hasMeshWarning: Bool

    @MainActor
    init(vm: StudioViewModel) {
        let minNx = (!vm.pfGeometry.enabled && vm.pfBCX == .periodic) ? 3 : 4
        let minNy = (!vm.pfGeometry.enabled && vm.pfBCY == .periodic) ? 3 : 4
        let maxM = 1024
        let cx = max(minNx, min(maxM, vm.pfNx))
        let cy = max(minNy, min(maxM, vm.pfNy))
        let hMax = max(max(0.1, vm.pfLx) / Double(cx), max(0.1, vm.pfLy) / Double(cy))
        let eh2D = max(1e-4, vm.pfEll) / max(1e-6, hMax)
        let nEst = ((!vm.pfGeometry.enabled && vm.pfBCX == .periodic) ? cx : (cx + 1))
            * ((!vm.pfGeometry.enabled && vm.pfBCY == .periodic) ? cy : (cy + 1))
        let nSubBC = vm.pfGeometry.bcRules.filter { $0.enabled && $0.kind != .free }.count
        let nFilmBC = vm.pfGeometry.filmBCRules.filter { $0.enabled && $0.kind != .free }.count
        let missingBC = vm.pfGeometry.enabled && nSubBC == 0
            && !(vm.useElasticFoundation && vm.pfGeometry.filmBCMode == .custom && nFilmBC > 0)
        let zeroLoad = !vm.pfGeometry.enabled && vm.nonCustomZeroLoadWarning != nil
        let clamped = vm.pfNx > maxM || vm.pfNy > maxM
        let under2D = eh2D < 1.5

        let ne1D = max(4, vm.pf1DNe)
        let h1 = max(1e-6, vm.pf1DLengthL) / Double(ne1D)
        let eh1D = vm.pf1DEll / h1
        let under1D = eh1D < 2.0

        self.maxMesh = maxM
        self.cNx = cx
        self.cNy = cy
        self.ellOverH = eh2D
        self.nNodesEst = nEst
        self.nActiveSubBC = nSubBC
        self.nActiveFilmBC = nFilmBC
        self.customGeometryMissingBCs = missingBC
        self.nonCustomZeroLoad = zeroLoad
        self.gridClamped = clamped
        self.underResolved2D = under2D

        self.safeNe1D = ne1D
        self.h1D = h1
        self.ellOverH1D = eh1D
        self.underResolved1D = under1D

        if vm.isPhaseField2DMode {
            self.hasMeshWarning = under2D || clamped || missingBC || zeroLoad
        } else if vm.isPhaseField1DMode {
            self.hasMeshWarning = under1D
        } else {
            self.hasMeshWarning = false
        }
    }
}

/// Left inspector sidebar: Pinned dimension/family/preset header, 4-tab compact inspector
/// (`Physics` | `Mesh` | `Solver` | `Output`), and isolated pinned Run dock.
public struct SidebarInspector: View {
    @Bindable var vm: StudioViewModel
    let sweepCoordinator: ParameterSweepCoordinator?
    @Environment(\.openWindow) private var openWindow

    public init(vm: StudioViewModel, sweepCoordinator: ParameterSweepCoordinator? = nil) {
        self.vm = vm
        self.sweepCoordinator = sweepCoordinator
    }

    public var body: some View {
        let solverClass = SidebarSolverClassification(vm: vm)
        let meshDiag = SidebarMeshDiagnostics(vm: vm)

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                dimensionAndFamilyHeader
                compactPresetRow
                tabSwitcherBar(solverClass: solverClass, meshDiag: meshDiag)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch vm.sidebarTab {
                    case .physics:
                        physicsTabContent
                    case .mesh:
                        meshTabContent(meshDiag: meshDiag)
                    case .solver:
                        solverTabContent(solverClass: solverClass)
                    case .output:
                        outputTabContent(solverClass: solverClass)
                    }
                }
                .padding(12)
            }
            .id(vm.sidebarTab)

            Divider()
            SidebarQuickRunControls(vm: vm)
            RunFooterBar(vm: vm)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: vm.customFormula) { _, _ in
            vm.noteUserConfigEdit()
            vm.refreshPotentialPreview()
        }
        .onChange(of: vm.customParameters) { _, _ in vm.refreshPotentialPreview() }
        .onChange(of: vm.customFormula2D) { _, _ in
            vm.noteUserConfigEdit()
            vm.refreshPotentialPreview()
        }
        .onChange(of: vm.customParameters2D) { _, _ in vm.refreshPotentialPreview() }
        .onChange(of: vm.muY2D) { _, _ in
            vm.noteUserConfigEdit()
            vm.refreshPotentialPreview()
        }
        .onChange(of: vm.couplingC2D) { _, _ in
            vm.noteUserConfigEdit()
            vm.refreshPotentialPreview()
        }
        .onChange(of: vm.loadingThetaDeg2D) { _, _ in
            vm.noteUserConfigEdit()
            vm.refreshPotentialPreview()
        }
        .onChange(of: vm.lx2D) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.ly2D) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.nx2D) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.ny2D) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.transverseBC2D) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfKind) { _, newKind in
            if !vm.isSuppressingPresetEdits && (newKind == .at1 || vm.pf2DRequiresIrreversibility) && !vm.pfIrreversible {
                vm.pfIrreversible = true
            }
            vm.noteUserConfigEdit()
            vm.refreshPotentialPreview()
        }
        .onChange(of: vm.pfDamageLaw) { _, _ in
            if !vm.isSuppressingPresetEdits && vm.pf2DRequiresIrreversibility && !vm.pfIrreversible {
                vm.pfIrreversible = true
            }
            vm.noteUserConfigEdit()
            if vm.activeSheet != .damageLaw2D {
                vm.refreshPotentialPreview()
            }
        }
        .onChange(of: vm.pfIrreversible) { _, _ in vm.noteUserConfigEdit(); vm.refreshPotentialPreview() }
        .onChange(of: vm.pfIrreversibilityMode) { _, _ in vm.noteUserConfigEdit(); if vm.isPhaseField2DMode { vm.refreshPotentialPreview() } }
        .onChange(of: vm.pfPlaneKind) { _, _ in vm.noteUserConfigEdit(); vm.refreshPotentialPreview() }
        .onChange(of: vm.pfSplit) { _, newSplit in
            if !vm.isSuppressingPresetEdits && newSplit == .miehe && vm.pfPoissonNu < 0.0 {
                vm.pfPoissonNu = 0.0
                vm.pfIsotropicPreset = .custom
            }
            vm.noteUserConfigEdit()
            vm.refreshPotentialPreview()
        }
        .onChange(of: vm.pfPoissonNu) { _, _ in vm.noteUserConfigEdit(); vm.refreshPotentialPreview() }
        .onChange(of: vm.pfCubicC11) { _, _ in vm.noteUserConfigEdit(); vm.refreshPotentialPreview() }
        .onChange(of: vm.pfCubicC12) { _, _ in vm.noteUserConfigEdit(); vm.refreshPotentialPreview() }
        .onChange(of: vm.pfCubicC44) { _, _ in vm.noteUserConfigEdit(); vm.refreshPotentialPreview() }
        .onChange(of: vm.pfCubicTextureF) { _, _ in vm.noteUserConfigEdit(); vm.refreshPotentialPreview() }
        .onChange(of: vm.pfCubicAngleDeg) { _, _ in vm.noteUserConfigEdit(); vm.refreshPotentialPreview() }
        .onChange(of: vm.pfUsePolycrystal) { _, _ in
            vm.noteUserConfigEdit()
            if vm.activeSheet != .polycrystal && vm.activeSheet != .geometry { vm.refreshPotentialPreview() }
        }
        .onChange(of: vm.pfPolycrystalMode) { _, _ in
            vm.noteUserConfigEdit()
            if vm.activeSheet != .polycrystal && vm.activeSheet != .geometry { vm.refreshPotentialPreview() }
        }
        .onChange(of: vm.pfPolycrystalGrainCount) { _, _ in
            vm.noteUserConfigEdit()
            if vm.activeSheet != .polycrystal && vm.activeSheet != .geometry { vm.refreshPotentialPreview() }
        }
        .onChange(of: vm.pfPolycrystalMinMisorientationDeg) { _, _ in
            vm.noteUserConfigEdit()
            if vm.activeSheet != .polycrystal && vm.activeSheet != .geometry { vm.refreshPotentialPreview() }
        }
        .onChange(of: vm.pfPolycrystalGBRatio) { _, _ in
            vm.noteUserConfigEdit()
        }
        .onChange(of: vm.pfPolycrystalSeed) { _, _ in
            vm.noteUserConfigEdit()
            if vm.activeSheet != .polycrystal && vm.activeSheet != .geometry { vm.refreshPotentialPreview() }
        }
        .onChange(of: vm.pfGeometry) { _, _ in
            vm.noteUserConfigEdit()
            if vm.activeSheet != .geometry && vm.activeSheet != .polycrystal { vm.refreshPotentialPreview() }
        }
        .onChange(of: vm.pfGc) { _, _ in vm.noteUserConfigEdit(); vm.refreshPotentialPreview() }
        .onChange(of: vm.pfUseGcDisorder) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfGcDisorderSigma) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfGcCorrelationLength) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfGcDisorderSeed) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfEll) { _, _ in vm.noteUserConfigEdit(); vm.refreshPotentialPreview() }
        .onChange(of: vm.pfKRes) { _, _ in vm.noteUserConfigEdit(); vm.refreshPotentialPreview() }
        .onChange(of: vm.pfIntactAlphaThreshold) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfSubstratePlasticity) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfSubstrateYieldStress) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfSubstrateHardeningH) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfUseBilayerSubstrate) { _, _ in
            vm.noteUserConfigEdit()
            if vm.isPhaseField2DMode { vm.refreshPotentialPreview() }
        }
        .onChange(of: vm.pfSubLaw) { _, _ in vm.noteUserConfigEdit(); if vm.isPhaseField2DMode && vm.useElasticFoundation && vm.pfUseBilayerSubstrate { vm.refreshPotentialPreview() } }
        .onChange(of: vm.pfSubYoungE) { _, _ in vm.noteUserConfigEdit(); if vm.isPhaseField2DMode && vm.useElasticFoundation && vm.pfUseBilayerSubstrate { vm.refreshPotentialPreview() } }
        .onChange(of: vm.pfSubPoissonNu) { _, _ in vm.noteUserConfigEdit(); if vm.isPhaseField2DMode && vm.useElasticFoundation && vm.pfUseBilayerSubstrate { vm.refreshPotentialPreview() } }
        .onChange(of: vm.pfSubThicknessRatio) { _, _ in vm.noteUserConfigEdit(); if vm.isPhaseField2DMode && vm.useElasticFoundation && vm.pfUseBilayerSubstrate { vm.refreshPotentialPreview() } }
        .onChange(of: vm.pfSubYieldStress) { _, _ in vm.noteUserConfigEdit(); if vm.isPhaseField2DMode && vm.useElasticFoundation && vm.pfUseBilayerSubstrate { vm.refreshPotentialPreview() } }
        .onChange(of: vm.pfSubHardeningH) { _, _ in vm.noteUserConfigEdit(); if vm.isPhaseField2DMode && vm.useElasticFoundation && vm.pfUseBilayerSubstrate { vm.refreshPotentialPreview() } }
        .onChange(of: vm.pfBilayerFreeFilmEdges) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfUseOutOfPlane) { _, on in
            if !vm.isSuppressingPresetEdits && on {
                vm.pfSolverMode = .quasiStaticLBFGS
                vm.pfElementTopology = .q1Quad
                vm.pfGeometry.elementTopology = .q1Quad
            }
            vm.noteUserConfigEdit()
            if vm.isPhaseField2DMode { vm.refreshPotentialPreview() }
        }
        .onChange(of: vm.pfThicknessHf) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfOOPFoundation) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfOOPKPerp) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfOOPCohesiveGamma) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfOOPContactPenaltyRatio) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfOOPDegradeBending) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfOOPImperfection) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfLoadingKind) { _, _ in vm.noteUserConfigEdit(); vm.refreshPotentialPreview() }
        .onChange(of: vm.pfCustomE11) { _, _ in vm.noteUserConfigEdit(); vm.refreshPotentialPreview() }
        .onChange(of: vm.pfCustomE22) { _, _ in vm.noteUserConfigEdit(); vm.refreshPotentialPreview() }
        .onChange(of: vm.pfCustomE12) { _, _ in vm.noteUserConfigEdit(); vm.refreshPotentialPreview() }
        .onChange(of: vm.pfNotchKind) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfPinholeCount) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfPinholeRadius) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfPinholeSeed) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfBCX) { _, _ in vm.noteUserConfigEdit(); if vm.isPhaseField2DMode && (!vm.useElasticFoundation || vm.pfUseBilayerSubstrate || vm.pfUsePolycrystal) { vm.refreshPotentialPreview() } }
        .onChange(of: vm.pfBCY) { _, _ in vm.noteUserConfigEdit(); if vm.isPhaseField2DMode && (!vm.useElasticFoundation || vm.pfUseBilayerSubstrate || vm.pfUsePolycrystal) { vm.refreshPotentialPreview() } }
        .onChange(of: vm.pfLx) { _, _ in vm.noteUserConfigEdit(); if vm.isPhaseField2DMode && (!vm.useElasticFoundation || vm.pfUseBilayerSubstrate || vm.pfUsePolycrystal) { vm.refreshPotentialPreview() } }
        .onChange(of: vm.pfLy) { _, _ in vm.noteUserConfigEdit(); if vm.isPhaseField2DMode && (!vm.useElasticFoundation || vm.pfUseBilayerSubstrate || vm.pfUsePolycrystal) { vm.refreshPotentialPreview() } }
        .onChange(of: vm.pfNx) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfNy) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfSolverMode) { _, _ in
            vm.noteUserConfigEdit()
        }
        .onChange(of: vm.pfLBFGSBackend) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfLBFGSPreconditioner) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfUseGPUAcceleration) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfAdaptiveLoadStepping) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfLBFGSLoadSteps) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfLBFGSHistoryM) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfLBFGSMaxItersPerStep) { _, newVal in
            let clamped = max(
                SimulationModelConfig.minLBFGSMaxItersPerStep,
                min(SimulationModelConfig.maxLBFGSMaxItersPerStep, newVal)
            )
            if clamped != newVal {
                vm.pfLBFGSMaxItersPerStep = clamped
            }
            vm.noteUserConfigEdit()
        }
        .onChange(of: vm.pfTRONMaxNewtonIters) { _, newVal in
            let clamped = max(
                SimulationModelConfig.minTRONMaxNewtonIters,
                min(SimulationModelConfig.maxTRONMaxNewtonIters, newVal)
            )
            if clamped != newVal {
                vm.pfTRONMaxNewtonIters = clamped
            }
            vm.noteUserConfigEdit()
        }
        .onChange(of: vm.pfTRONMaxCGIters) { _, newVal in
            let clamped = max(
                SimulationModelConfig.minTRONMaxCGIters,
                min(SimulationModelConfig.maxTRONMaxCGIters, newVal)
            )
            if clamped != newVal {
                vm.pfTRONMaxCGIters = clamped
            }
            vm.noteUserConfigEdit()
        }
        .onChange(of: vm.pfLBFGSNoiseAmp) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfLBFGSNoiseSeed) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfLBFGSGradTol) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfLBFGSComputeStability) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfLBFGSAlgorithm3Escape) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfLiveInnerPreview) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfRecordInnerSteps) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfPDASConicStability) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfInnerFrameStride) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.twoWellA) { _, _ in
            if !vm.isSuppressingPresetEdits {
                vm.noteUserConfigEdit()
                vm.syncScanWindowToPotential()
            }
            vm.refreshPotentialPreview()
        }
        .onChange(of: vm.lam1) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.lam2) { _, _ in vm.noteUserConfigEdit(); if vm.isPhaseField2DMode { vm.refreshPotentialPreview() } }
        .onChange(of: vm.useElasticFoundation) { _, _ in
            vm.noteUserConfigEdit()
            if vm.isPhaseField2DMode { vm.refreshPotentialPreview() }
        }
        .onChange(of: vm.alpha) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.cSym) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.ne) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.meshBeta) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.meshCenterGraded) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.oneDSolverMode) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.oneDSweepDirection) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.oneDLBFGSLoadSteps) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.oneDLBFGSGradTol) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.oneDLBFGSNoiseAmp) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DSolverMode) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DSweepDirection) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DKind) { _, newKind in
            if !vm.isSuppressingPresetEdits && (newKind == .at1 || vm.pf1DRequiresIrreversibility) && !vm.pf1DIrreversible {
                vm.pf1DIrreversible = true
            }
            vm.noteUserConfigEdit()
        }
        .onChange(of: vm.pf1DDamageLaw) { _, _ in
            if !vm.isSuppressingPresetEdits && vm.pf1DRequiresIrreversibility && !vm.pf1DIrreversible {
                vm.pf1DIrreversible = true
            }
            vm.noteUserConfigEdit()
        }
        .onChange(of: vm.pf1DSplit) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DIrreversible) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DIrreversibilityMode) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DYoungE) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DGc) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DEll) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DKRes) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DLengthL) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DNe) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DBC) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DNotchKind) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DUseGcDisorder) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DGcDisorderSigma) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DGcCorrelationLength) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DGcDisorderSeed) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DSubstrateMode) { _, _ in
            if !vm.isSuppressingPresetEdits && vm.pf1DRequiresLBFGS { vm.pf1DSolverMode = .quasiStaticLBFGS }
            vm.noteUserConfigEdit()
        }
        .onChange(of: vm.pf1DInterfaceLaw) { _, _ in
            if !vm.isSuppressingPresetEdits && vm.pf1DRequiresLBFGS { vm.pf1DSolverMode = .quasiStaticLBFGS }
            vm.noteUserConfigEdit()
        }
        .onChange(of: vm.pf1DInterfaceYieldStress) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DInterfaceHardeningH) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DSubLaw) { _, _ in
            if !vm.isSuppressingPresetEdits && vm.pf1DRequiresLBFGS { vm.pf1DSolverMode = .quasiStaticLBFGS }
            vm.noteUserConfigEdit()
        }
        .onChange(of: vm.pf1DSubYoungE) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DSubThicknessRatio) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DSubYieldStress) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pf1DSubHardeningH) { _, _ in vm.noteUserConfigEdit() }
    }

    // MARK: - 0. Two-Level Dimension & Model Family Switcher

    private var dimensionAndFamilyHeader: some View {
        VStack(alignment: .leading, spacing: 5) {
            Picker("Dimension", selection: Binding<SpatialDimensionMode>(
                get: { vm.spatialDimensionMode },
                set: { vm.setSpatialDimensionMode($0) }
            )) {
                ForEach(SpatialDimensionMode.allCases) { dim in
                    Text(dim.rawValue).tag(dim)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.regular)
            .help("Select spatial dimension: 1D (Hermite / P1 Bar) or 2D (Scalar B-Spline / Vectorial Q1)")

            Picker("Model Family", selection: Binding<ModelFamilyMode>(
                get: { vm.modelFamilyMode },
                set: { vm.setModelFamilyMode($0) }
            )) {
                ForEach(ModelFamilyMode.allCases) { family in
                    Text(family.label(for: vm.spatialDimensionMode)).tag(family)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            .help("Select variational formulation family within the chosen spatial dimension")
        }
    }

    private func tabSwitcherBar(solverClass: SidebarSolverClassification, meshDiag: SidebarMeshDiagnostics) -> some View {
        HStack(spacing: 2) {
            ForEach(SidebarInspectorTab.allCases) { tab in
                let isSelected = (vm.sidebarTab == tab)
                let dotColor: Color? = {
                    switch tab {
                    case .physics: return (vm.formulaError != nil) ? .red : nil
                    case .mesh: return meshDiag.hasMeshWarning ? .orange : nil
                    case .solver: return nil
                    case .output: return solverClass.outputHasActiveDiagnostics ? .accentColor : nil
                    }
                }()
                Button {
                    NSApp?.keyWindow?.makeFirstResponder(nil)
                    vm.sidebarTab = tab
                } label: {
                    ZStack(alignment: .topTrailing) {
                        VStack(spacing: 2) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                            Text(tab.title)
                                .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .padding(.horizontal, 2)
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .background(
                            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                .fill(isSelected ? Color(nsColor: .selectedControlColor).opacity(0.45) : Color.clear)
                        )
                        if let dotColor {
                            Circle()
                                .fill(dotColor)
                                .frame(width: 5, height: 5)
                                .padding(.top, 3)
                                .padding(.trailing, 4)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.85))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var physicsTabContent: some View {
        if vm.isPhaseField2DMode {
            phaseFieldModelSection
            phaseFieldSubstrateAndBucklingSection
            phaseFieldStabilityMiniMapSection
        } else if vm.is2DMode {
            potential2DSection
            scalar2DPhysicsSection
        } else if vm.isPhaseField1DMode {
            phaseField1DModelSection
            phaseField1DSubstrateSection
        } else {
            potentialSection
            elastic1DPhysicsSection
        }
    }

    @ViewBuilder
    private func meshTabContent(meshDiag: SidebarMeshDiagnostics) -> some View {
        if vm.isPhaseField2DMode {
            phaseFieldGeometryCard(meshDiag: meshDiag)
            if !vm.pfGeometry.enabled {
                phaseFieldLoadingAndBCsCard
            }
            phaseFieldDomainAndMeshCard(meshDiag: meshDiag)
        } else if vm.is2DMode {
            scalar2DMeshSection
        } else if vm.isPhaseField1DMode {
            phaseField1DMeshSection(meshDiag: meshDiag)
        } else {
            elastic1DMeshSection
        }
    }

    // MARK: - 1. Examples & Benchmarks (Compact Pinned Row)

    private var compactPresetRow: some View {
        let subtitle = vm.selectedPreset?.subtitle ?? (vm.isPhaseField2DMode
            ? "Custom 2D vectorial phase-field fracture configuration"
            : (vm.is2DMode
                ? "Custom 2D scalar strain-gradient configuration"
                : (vm.isPhaseField1DMode
                    ? "Custom 1D P1 phase-field fracture configuration"
                    : (vm.formulation == .eulerian
                        ? "Custom Eulerian density-gradient configuration"
                        : "Custom Lagrangian strain-gradient configuration"))))

        return HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.caption2)
                .foregroundStyle(.secondary)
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
                if vm.isPhaseField2DMode {
                    Section("2D Phase-Field Fracture (Q1 FEM)") {
                        Text(BuiltinPreset.pf2DNiCubicAnisotropic.rawValue).tag(Optional(BuiltinPreset.pf2DNiCubicAnisotropic))
                        Text(BuiltinPreset.pf2DAT2UniaxialStrip.rawValue).tag(Optional(BuiltinPreset.pf2DAT2UniaxialStrip))
                        Text(BuiltinPreset.pf2DAT2ThinFilmSubstrate.rawValue).tag(Optional(BuiltinPreset.pf2DAT2ThinFilmSubstrate))
                        Text(BuiltinPreset.pf2DAT1UniaxialStrip.rawValue).tag(Optional(BuiltinPreset.pf2DAT1UniaxialStrip))
                        Text(BuiltinPreset.pf2DAT1IrreversibleAmor.rawValue).tag(Optional(BuiltinPreset.pf2DAT1IrreversibleAmor))
                        Text(BuiltinPreset.pf2DPureShearMiehe.rawValue).tag(Optional(BuiltinPreset.pf2DPureShearMiehe))
                    }
                    Section("2D Out-of-Plane Buckling + Fracture (FvK+MITC4)") {
                        Text(BuiltinPreset.pf2DStretchedCrackBuckle.rawValue).tag(Optional(BuiltinPreset.pf2DStretchedCrackBuckle))
                        Text(BuiltinPreset.pf2DPeriodicHorizCrackBuckle.rawValue).tag(Optional(BuiltinPreset.pf2DPeriodicHorizCrackBuckle))
                        Text(BuiltinPreset.pf2DCordillChannelBuckle.rawValue).tag(Optional(BuiltinPreset.pf2DCordillChannelBuckle))
                        Text(BuiltinPreset.pf2DPureShearBuckle.rawValue).tag(Optional(BuiltinPreset.pf2DPureShearBuckle))
                    }
                } else if vm.is2DMode {
                    Section("2D Scalar Strain-Gradient (C¹ B-Spline)") {
                        Text(BuiltinPreset.scalar2DSquare4Well.rawValue).tag(Optional(BuiltinPreset.scalar2DSquare4Well))
                        Text(BuiltinPreset.scalar2DST21Strip.rawValue).tag(Optional(BuiltinPreset.scalar2DST21Strip))
                        Text(BuiltinPreset.scalar2DPeriodicSlip.rawValue).tag(Optional(BuiltinPreset.scalar2DPeriodicSlip))
                        Text(BuiltinPreset.scalar2DUniaxialShear.rawValue).tag(Optional(BuiltinPreset.scalar2DUniaxialShear))
                    }
                } else if vm.isPhaseField1DMode {
                    Section("1D Phase-Field Fracture (P1 FEM)") {
                        Text(BuiltinPreset.pf1DReversibleAT2Continuation.rawValue).tag(Optional(BuiltinPreset.pf1DReversibleAT2Continuation))
                        Text(BuiltinPreset.pf1DFreestandingAT1.rawValue).tag(Optional(BuiltinPreset.pf1DFreestandingAT1))
                        Text(BuiltinPreset.pf1DStiffWinklerCascade.rawValue).tag(Optional(BuiltinPreset.pf1DStiffWinklerCascade))
                        Text(BuiltinPreset.pf1DStiffPlasticSlip.rawValue).tag(Optional(BuiltinPreset.pf1DStiffPlasticSlip))
                        Text(BuiltinPreset.pf1DDeformablePlasticBilayer.rawValue).tag(Optional(BuiltinPreset.pf1DDeformablePlasticBilayer))
                    }
                } else {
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
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .frame(maxWidth: .infinity)
            .help(subtitle)
        }
    }

    // MARK: - 2D. 1D Phase-Field Fracture Model & Substrate

    private var phaseField1DModelSection: some View {
        SidebarCard(title: "1D Phase-Field Model", icon: "waveform.path.ecg.rectangle") {
            VStack(alignment: .leading, spacing: 8) {
                EnergyFunctionalFormulaCard(
                    formulation: .phaseField1D,
                    useElasticFoundation: vm.pf1DSubstrateMode != .none,
                    cSym: 0.0,
                    eulerianParam: vm.eulerianParam,
                    pfKind: vm.pf1DKind,
                    damageLawConfig: vm.pf1DDamageLaw,
                    damageLawCw: vm.compiled1DDamageLaw.cw,
                    pfIrreversible: vm.pf1DRequiresIrreversibility || vm.pf1DIrreversible,
                    pf1DSplit: vm.pf1DSplit,
                    pf1DBC: vm.pf1DBC,
                    pf1DSubstrateMode: vm.pf1DSubstrateMode
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("Model")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Button {
                            vm.presentSheet(.damageLaw1D)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "function")
                                Text(vm.pf1DDamageLaw.kind == .standardQuadratic ? "Law: Quad…" : vm.pf1DDamageLaw.shortBadge)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .tint((vm.pf1DDamageLaw.kind == .custom && vm.formulaError != nil) ? Color.red : (vm.pf1DDamageLaw.kind == .standardQuadratic ? nil : Color.accentColor))
                        .help("Open Damage & Dissipation Law Studio (Borden, Wu PF-CZM, Lorentz/Hu–Dolbow, KKL, or Custom symbolic formulas)")
                    }
                    Picker("Model", selection: $vm.pf1DKind) {
                        ForEach(PhaseFieldModelKind.allCases) { kind in
                            Text(kind == .at1 ? "AT1 (Linear)" : "AT2 (Quad)").tag(kind)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .disabled(vm.pf1DDamageLaw.overridesDissipation)
                    .help(vm.pf1DDamageLaw.overridesDissipation ? "Locked because the active damage law defines w(α) directly." : "Choose standard AT1 (linear w=α) or AT2 (quadratic w=α²) dissipation.")
                    if vm.isPhaseField1DMode, let err = vm.formulaError {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Split")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Split", selection: $vm.pf1DSplit) {
                        ForEach(PhaseField1DSplitKind.allCases) { sp in
                            Text(sp == .isotropic ? "No Split" : "Tension Split").tag(sp)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                }

                Toggle("Irreversible damage (α̇ ≥ 0)", isOn: vm.pf1DRequiresIrreversibility ? .constant(true) : $vm.pf1DIrreversible)
                    .font(.callout)
                    .disabled(vm.pf1DRequiresIrreversibility)

                if vm.pf1DRequiresIrreversibility || vm.pf1DIrreversible {
                    Picker("Constraint", selection: $vm.pf1DIrreversibilityMode) {
                        ForEach(PhaseFieldIrreversibilityMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .controlSize(.small)
                }

                Divider().padding(.vertical, 2)

                LabeledNumberRow(label: "Film Young's E_f", value: $vm.pf1DYoungE)
                LabeledNumberRow(label: "Toughness G_c", value: $vm.pf1DGc)
                LabeledNumberRow(label: "Length scale ℓ", value: $vm.pf1DEll)
                LabeledNumberRow(label: "Residual k", value: $vm.pf1DKRes)

                let critStr: String = {
                    let E = max(1e-8, vm.pf1DYoungE)
                    let Gc = max(0.0, vm.pf1DGc)
                    let ell = max(1e-8, vm.pf1DEll)
                    let compiled1D = vm.compiled1DDamageLaw
                    let lawLabel: String = {
                        if vm.pf1DDamageLaw.overridesDissipation { return vm.pf1DDamageLaw.shortBadge }
                        let baseTag = (vm.pf1DKind == .at1) ? "AT1" : "AT2"
                        return vm.pf1DDamageLaw.kind == .standardQuadratic ? baseTag : "\(baseTag)·\(vm.pf1DDamageLaw.shortBadge)"
                    }()
                    let psiT = compiled1D.elasticThresholdPsi(gc: Gc, ell: ell)
                    if psiT > 1e-12 && psiT.isFinite {
                        let epsC = sqrt(2.0 * psiT / E)
                        return posixFormat("%@ threshold ε_c ≈ %.4f · σ_c ≈ %.4f", lawLabel, epsC, E * epsC)
                    } else if !psiT.isFinite {
                        return posixFormat("%@ barrier (ψ_thresh = ∞) · ℓ/L = %.3f", lawLabel, ell / max(1e-6, vm.pf1DLengthL))
                    } else if compiled1D.isStandardQuadraticAT1OrAT2 {
                        let epsP = sqrt(Gc / (3.0 * E * ell))
                        return posixFormat("AT2 peak ε_p ≈ %.4f · ℓ/L = %.3f", epsP, ell / max(1e-6, vm.pf1DLengthL))
                    } else {
                        return posixFormat("%@ smooth · c_w=%.4g · ℓ/L = %.3f", lawLabel, compiled1D.cw, ell / max(1e-6, vm.pf1DLengthL))
                    }
                }()
                Text(critStr)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)

                Toggle("Heterogeneous G_c(X) disorder", isOn: $vm.pf1DUseGcDisorder)
                    .font(.callout)
                if vm.pf1DUseGcDisorder {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Disorder CV σ")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(posixFormat("%.2f", vm.pf1DGcDisorderSigma))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(Color.accentColor)
                        }
                        Slider(value: $vm.pf1DGcDisorderSigma, in: 0.02...0.50, step: 0.01)
                            .controlSize(.small)
                        LabeledNumberRow(label: "Corr. length ξ", value: $vm.pf1DGcCorrelationLength)
                        HStack(spacing: 6) {
                            Text("G_c seed")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            TextField("seed", value: $vm.pf1DGcDisorderSeed, formatter: POSIXFormatters.integer)
                                .font(.system(.caption, design: .monospaced))
                                .multilineTextAlignment(.trailing)
                                .frame(width: 72)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                    .padding(.leading, 8)
                }
            }
        }
    }

    private var phaseField1DSubstrateSection: some View {
        SidebarCard(title: "1D Substrate", icon: "square.3.layers.3d.down.right") {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Substrate", selection: $vm.pf1DSubstrateMode) {
                    ForEach(SubstrateMode1D.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.menu)

                if vm.pf1DSubstrateMode != .none {
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledNumberRow(label: "Shear-lag λ₂", value: $vm.lam2)
                        Picker("Interface Law", selection: $vm.pf1DInterfaceLaw) {
                            ForEach(SubstratePlasticityKind.allCases) { law in
                                Text(law.rawValue).tag(law)
                            }
                        }
                        .pickerStyle(.menu)
                        .controlSize(.small)

                        if vm.pf1DInterfaceLaw != .linearElastic {
                            LabeledNumberRow(label: "Yield shear τ_y", value: $vm.pf1DInterfaceYieldStress)
                            LabeledNumberRow(label: "Hardening H_int", value: $vm.pf1DInterfaceHardeningH)
                            let ks = 1.0 / max(1e-8, vm.lam2 * vm.lam2)
                            Text(posixFormat("k_int = %.2f · yield slip w_y = %.3g", ks, vm.pf1DInterfaceYieldStress / ks))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.leading, 8)
                }

                if vm.pf1DSubstrateMode == .deformableContinuum {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Substrate Law")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("Substrate Law", selection: $vm.pf1DSubLaw) {
                            ForEach(SubstrateLaw1D.allCases) { law in
                                Text(law.rawValue).tag(law)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)

                        LabeledNumberRow(label: "Sub. Young's E_s", value: $vm.pf1DSubYoungE)
                        LabeledNumberRow(label: "Thickness h_s / h_f", value: $vm.pf1DSubThicknessRatio)
                        if vm.pf1DSubLaw == .elastoplastic {
                            LabeledNumberRow(label: "Sub. Yield σ_y,s", value: $vm.pf1DSubYieldStress)
                            LabeledNumberRow(label: "Hardening H_s", value: $vm.pf1DSubHardeningH)
                            let epsYs = vm.pf1DSubYieldStress / max(1e-8, vm.pf1DSubYoungE)
                            Text(posixFormat("Isotropic hardening · ε_y,s = %.3g", epsYs))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.leading, 8)
                }
            }
        }
    }

    private func phaseField1DMeshSection(meshDiag: SidebarMeshDiagnostics) -> some View {
        SidebarCard(title: "1D Domain, BCs & P1 Mesh", icon: "ruler") {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Boundary BC")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Boundary BC", selection: $vm.pf1DBC) {
                        ForEach(EdgeBC1D.allCases) { bc in
                            Text(bc.rawValue).tag(bc)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                }

                Picker("Defect / Notch", selection: $vm.pf1DNotchKind) {
                    ForEach(PhaseField1DNotchKind.allCases) { notch in
                        Text(notch.rawValue).tag(notch)
                    }
                }
                .pickerStyle(.menu)

                LabeledNumberRow(label: "Domain length L", value: $vm.pf1DLengthL)

                HStack {
                    Text("Elements Nₑ")
                        .font(.callout)
                    Spacer()
                    TextField("", value: $vm.pf1DNe, formatter: POSIXFormatters.integer)
                        .font(.system(.callout, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .frame(width: 64)
                        .textFieldStyle(.roundedBorder)
                    Stepper("", value: $vm.pf1DNe, in: 20...1000, step: 20)
                        .labelsHidden()
                }

                let dofsPerNode = (vm.pf1DSubstrateMode == .deformableContinuum) ? 3 : 2
                Text(posixFormat("h = %.4f · ℓ/h = %.1f · DOFs = %d", meshDiag.h1D, meshDiag.ellOverH1D, meshDiag.safeNe1D * dofsPerNode))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(meshDiag.underResolved1D ? Color.orange : .secondary)
            }
        }
    }

    // MARK: - 2C. 2D Vectorial Phase-Field Fracture Constitutive Model

    private var phaseFieldModelSection: some View {
        SidebarCard(title: "2D Phase-Field Model", icon: "bolt.horizontal.circle") {
            VStack(alignment: .leading, spacing: 8) {
                EnergyFunctionalFormulaCard(
                    formulation: .phaseField2D,
                    useElasticFoundation: vm.useElasticFoundation,
                    cSym: 0.0,
                    eulerianParam: vm.eulerianParam,
                    pfKind: vm.pfKind,
                    damageLawConfig: vm.pfDamageLaw,
                    damageLawCw: vm.compiled2DDamageLaw.cw,
                    pfSplit: vm.pfSplit,
                    pfIrreversible: vm.pf2DRequiresIrreversibility || vm.pfIrreversible,
                    pfBCX: vm.pfBCX,
                    pfBCY: vm.pfBCY,
                    pfUseOutOfPlane: vm.pfUseOutOfPlane,
                    pfUseBilayerSubstrate: vm.pfUseBilayerSubstrate
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("Damage Model")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Button {
                            vm.presentSheet(.damageLaw2D)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "function")
                                Text(vm.pfDamageLaw.kind == .standardQuadratic ? "Law: Quad…" : vm.pfDamageLaw.shortBadge)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .tint((vm.pfDamageLaw.kind == .custom && vm.formulaError != nil) ? Color.red : (vm.pfDamageLaw.kind == .standardQuadratic ? nil : Color.accentColor))
                        .help("Open Damage & Dissipation Law Studio (Standard, Borden, Wu PF-CZM, Lorentz/Hu–Dolbow, KKL, or Custom symbolic Jet2 formulas)")
                    }
                    Picker("Damage Model", selection: $vm.pfKind) {
                        Text("AT2 (Smooth)").tag(PhaseFieldModelKind.at2)
                        Text("AT1 (Threshold)").tag(PhaseFieldModelKind.at1)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .disabled(vm.pfDamageLaw.overridesDissipation)
                    .help(vm.pfDamageLaw.overridesDissipation ? "Locked because the active damage law defines w(α) directly." : "Choose standard AT1 (linear w=α) or AT2 (quadratic w=α²) dissipation.")
                    if vm.isPhaseField2DMode, let err = vm.formulaError {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Toggle("Irreversibility (α̇ ≥ 0)", isOn: vm.pf2DRequiresIrreversibility ? .constant(true) : $vm.pfIrreversible)
                    .font(.callout)
                    .disabled(vm.pf2DRequiresIrreversibility)
                    .help(vm.pf2DRequiresIrreversibility ? "This dissipation law (w'(0) > 0) requires irreversibility (α̇ ≥ 0)." : "Enforce unilateral damage irreversibility α̇(x) ≥ 0.")

                if vm.pfIrreversible || vm.pf2DRequiresIrreversibility {
                    Picker("Irreversibility Law", selection: $vm.pfIrreversibilityMode) {
                        Text("Pointwise (α̇ ≥ 0)").tag(PhaseFieldIrreversibilityMode.monotoneEverywhere)
                        Text("Crack-Set (α ≥ 0.95)").tag(PhaseFieldIrreversibilityMode.crackSetThreshold)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .help("Pointwise enforces α̇(x) ≥ 0 everywhere; Crack-Set (Degeiter & Salman Eq. 14) locks only fully cracked nodes α ≥ 0.95 so cell interiors can relax into polygonal/hexagonal cells.")
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("2D Elasticity")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("2D Elasticity", selection: $vm.pfPlaneKind) {
                        Text("Plane Stress").tag(PlaneElasticityKind.planeStress)
                        Text("Plane Strain").tag(PlaneElasticityKind.planeStrain)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                }

                Picker("Energy Split", selection: $vm.pfSplit) {
                    ForEach(ElasticEnergySplit.allCases) { sp in
                        Text(sp.rawValue).tag(sp)
                    }
                }
                .pickerStyle(.menu)

                if vm.pfSplit.isCubicAnisotropic {
                    let cubicMat = vm.resolvedCurrentCubicMaterial
                    let fClamped = cubicMat.cubicTextureF

                    Picker("Crystal", selection: Binding(
                        get: { vm.pfCubicPreset },
                        set: { vm.applyCubicPreset($0) }
                    )) {
                        ForEach(CubicCrystalPreset.allCases) { preset in
                            Text(preset.rawValue).tag(preset)
                        }
                    }
                    .pickerStyle(.menu)

                    HStack(spacing: 4) {
                        Text("C_ij (GPa)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("C11", value: Binding(
                            get: { vm.pfCubicC11 },
                            set: { v in vm.pfCubicC11 = v; vm.pfCubicPreset = .custom }
                        ), formatter: POSIXFormatters.decimal)
                            .font(.system(.caption, design: .monospaced))
                            .textFieldStyle(.roundedBorder)
                            .help("Single-crystal elastic constant C₁₁ (GPa)")
                        TextField("C12", value: Binding(
                            get: { vm.pfCubicC12 },
                            set: { v in vm.pfCubicC12 = v; vm.pfCubicPreset = .custom }
                        ), formatter: POSIXFormatters.decimal)
                            .font(.system(.caption, design: .monospaced))
                            .textFieldStyle(.roundedBorder)
                            .help("Single-crystal elastic constant C₁₂ (GPa)")
                        TextField("C44", value: Binding(
                            get: { vm.pfCubicC44 },
                            set: { v in vm.pfCubicC44 = v; vm.pfCubicPreset = .custom }
                        ), formatter: POSIXFormatters.decimal)
                            .font(.system(.caption, design: .monospaced))
                            .textFieldStyle(.roundedBorder)
                            .help("Single-crystal elastic constant C₄₄ (GPa)")
                    }

                    HStack(spacing: 4) {
                        Text("Normalized by E_iso")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer()
                        Text(posixFormat("%.1f GPa (Ẽ_iso = 1)", cubicMat.cubicIsoYoungE))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .help("Cubic stiffnesses (C₁₁, C₁₂, C₄₄) are always normalized by the Voigt isotropic aggregate modulus E_iso so Ẽ_iso = 1, preserving exact anisotropy ratios while keeping all inputs dimensionless.")

                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("Cubic texture f")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(posixFormat("f = %.2f · A = %.2f", fClamped, cubicMat.zenerRatio))
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(fClamped > 1e-4 ? Color.accentColor : .secondary)
                        }
                        Slider(value: $vm.pfCubicTextureF, in: 0.0...1.0, step: 0.05)
                            .controlSize(.small)
                    }
                    if !vm.pfUsePolycrystal {
                        LabeledNumberRow(label: "Crystal angle φ (°)", value: $vm.pfCubicAngleDeg)
                    }
                } else {
                    Picker("Material", selection: Binding(
                        get: { vm.pfIsotropicPreset },
                        set: { vm.applyIsotropicPreset($0) }
                    )) {
                        ForEach(IsotropicMaterialPreset.allCases) { preset in
                            Text(preset == .custom ? "Custom (Any ν, Ẽ = 1)" : preset.rawValue).tag(preset)
                        }
                    }
                    .pickerStyle(.menu)

                    if let vals = vm.pfIsotropicPreset.constants,
                       vm.pfIsotropicPreset != .normalizedDefault,
                       vm.pfIsotropicPreset != .auxetic {
                        HStack(spacing: 4) {
                            Text("Normalized by E_ref")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Spacer()
                            Text(posixFormat("%.1f GPa (Ẽ = 1)", vals.eGPa))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .help("All elastic moduli, stresses, and energies in VarCont are normalized by the film's reference modulus E_ref (so Ẽ_f = 1). Scale output stresses by E_ref to recover physical GPa.")
                    }

                    LabeledNumberRow(label: "Poisson's ratio ν", value: Binding(
                        get: { vm.pfPoissonNu },
                        set: { v in vm.pfPoissonNu = v; vm.pfIsotropicPreset = .custom }
                    ))
                }

                LabeledNumberRow(label: "Toughness G_c", value: $vm.pfGc)
                Toggle("Spatial G_c(X) disorder (log-normal)", isOn: $vm.pfUseGcDisorder)
                    .font(.caption)
                    .help("Quenched spatially correlated log-normal toughness field G_c(X) = G_{c,0} exp(σ_G η(X) - σ_G²/2) evaluated per element centroid with physical correlation length ξ (periodic on T² and mesh-independent).")
                if vm.pfUseGcDisorder {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Amplitude σ_G")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(posixFormat("%.2f", vm.pfGcDisorderSigma))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(Color.accentColor)
                        }
                        Slider(value: $vm.pfGcDisorderSigma, in: 0.05...0.60, step: 0.01)
                            .controlSize(.small)
                        LabeledNumberRow(label: "Corr. length ξ", value: $vm.pfGcCorrelationLength)
                        HStack(spacing: 6) {
                            Text("G_c seed")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            TextField("seed", value: $vm.pfGcDisorderSeed, formatter: POSIXFormatters.integer)
                                .font(.system(.caption, design: .monospaced))
                                .multilineTextAlignment(.trailing)
                                .frame(width: 72)
                                .textFieldStyle(.roundedBorder)
                        }
                        let s = max(0.0, vm.pfGcDisorderSigma)
                        let lo = vm.pfGc * exp(-2.0 * s - 0.5 * s * s)
                        let hi = vm.pfGc * exp(2.0 * s - 0.5 * s * s)
                        let xiRatio = vm.pfGcCorrelationLength / max(1e-6, vm.pfEll)
                        Text(posixFormat("95%% range [%.3g, %.3g] · ξ/ℓ = %.2f", lo, hi, xiRatio))
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.leading, 8)
                }
                LabeledNumberRow(label: "Length scale ℓ", value: $vm.pfEll)
                LabeledNumberRow(label: "Residual stiffness k", value: $vm.pfKRes)
            }
        }
    }

    private var phaseFieldSubstrateAndBucklingSection: some View {
        SidebarCard(title: "Substrate & Buckling", icon: "square.3.layers.3d.down.right") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Winkler substrate (λ₂ < ∞)", isOn: $vm.useElasticFoundation)
                    .font(.callout)
                if vm.useElasticFoundation {
                    LabeledNumberRow(label: "Substrate scale λ₂", value: $vm.lam2)
                    Picker("Interface Law", selection: $vm.pfSubstratePlasticity) {
                        ForEach(SubstratePlasticityKind.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .pickerStyle(.menu)
                    .help("Linear elastic shear-lag, reversible Huber capped shear traction, or rate-independent incremental J₂ interfacial slip.")
                    if vm.pfSubstratePlasticity != .linearElastic {
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledNumberRow(label: "Yield shear τ_y", value: $vm.pfSubstrateYieldStress)
                            LabeledNumberRow(label: "Hardening H_int", value: $vm.pfSubstrateHardeningH)
                            let ks = 1.0 / max(1e-8, vm.lam2 * vm.lam2)
                            let wy = vm.pfSubstrateYieldStress / ks
                            Text(posixFormat("k_int = %.2f · yield slip w_y = %.3g", ks, wy))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            if !vm.pfUseBilayerSubstrate && vm.pfSubstratePlasticity == .elastoplastic && vm.pfSolverMode == .continuation && !vm.pfIrreversible && !vm.pf2DRequiresIrreversibility {
                                Text("Reversible continuation uses Huber; use L-BFGS or Irreversible for J₂ history.")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(.leading, 8)
                    }

                    Toggle("Coupled 2D Elastoplastic Substrate (5-DOF Bilayer)", isOn: $vm.pfUseBilayerSubstrate)
                        .font(.callout)
                        .help("Solve a deformable 2D J₂ elastoplastic substrate (w^s₁, w^s₂) coupled to the brittle film (w^f₁, w^f₂, α) across the shear-lag interface.")
                    if vm.pfUseBilayerSubstrate {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Substrate Law")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Picker("Substrate Law", selection: $vm.pfSubLaw) {
                                ForEach(ContinuumSubstrateLaw.allCases) { law in
                                    Text(law.rawValue).tag(law)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .controlSize(.small)
                            LabeledNumberRow(label: "Sub. Young's E_s", value: $vm.pfSubYoungE)
                            LabeledNumberRow(label: "Sub. Poisson ν_s", value: $vm.pfSubPoissonNu)
                            LabeledNumberRow(label: "Thickness h_s / h_f", value: $vm.pfSubThicknessRatio)
                            if vm.pfSubLaw == .elastoplasticJ2 {
                                LabeledNumberRow(label: "Sub. Yield σ_y,s", value: $vm.pfSubYieldStress)
                                LabeledNumberRow(label: "Sub. Hardening H_s", value: $vm.pfSubHardeningH)
                                let epsYs = vm.pfSubYieldStress / max(1e-8, vm.pfSubYoungE)
                                Text(posixFormat("ε_y,s = σ_y,s/E_s = %.3g", epsYs))
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.leading, 8)
                    }
                }

                Divider().padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Out-of-Plane Buckling w_z (FvK+MITC4)", isOn: $vm.pfUseOutOfPlane)
                        .font(.callout)
                        .help("Couple 3-DOF MITC4 plate bending & Föppl–von Kármán nonlinear membrane strain (½|∇w_z|²) to capture tensile crack-induced compressive buckling.")

                    if vm.pfUseOutOfPlane {
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledNumberRow(label: "Film thickness h_f", value: $vm.pfThicknessHf)

                            Picker("Transverse Φ_⊥", selection: $vm.pfOOPFoundation) {
                                ForEach(OutOfPlaneFoundationKind2D.allCases) { fk in
                                    Text(fk.rawValue).tag(fk)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.small)

                            if vm.pfOOPFoundation != .none {
                                LabeledNumberRow(label: "Transverse k_⊥", value: $vm.pfOOPKPerp)
                            }
                            if vm.pfOOPFoundation == .unilateralCohesiveDelam {
                                LabeledNumberRow(label: "Delam. Energy Γ_int", value: $vm.pfOOPCohesiveGamma)
                            }
                            if vm.pfOOPFoundation == .unilateralContact || vm.pfOOPFoundation == .unilateralCohesiveDelam {
                                LabeledNumberRow(label: "Contact penalty k₋/k₊", value: $vm.pfOOPContactPenaltyRatio)
                            }
                            Toggle("Degrade bending g(α)", isOn: $vm.pfOOPDegradeBending)
                                .font(.caption)
                            LabeledNumberRow(label: "Imperfection / h_f", value: $vm.pfOOPImperfection)

                            let mat = vm.resolvedCurrentCubicMaterial
                            let safeHf = max(1e-6, min(0.5, vm.pfThicknessHf.isFinite ? vm.pfThicknessHf : 0.06))
                            let hf2Over12 = (safeHf * safeHf) / 12.0
                            let dTilde: Double = mat.split.isCubicAnisotropic
                                ? (mat.cubicPlaneStressVoigt.c00 * hf2Over12)
                                : ((mat.youngE / max(1e-9, 1.0 - mat.poissonNu * mat.poissonNu)) * hf2Over12)
                            let safeKPerp = max(0.0, vm.pfOOPKPerp.isFinite ? vm.pfOOPKPerp : 0.0)
                            let hasFoundation = (vm.pfOOPFoundation != .none && safeKPerp > 0.0)
                            let safeLx = max(0.05, vm.pfLx.isFinite ? vm.pfLx : 1.0)
                            let safeLy = max(0.05, vm.pfLy.isFinite ? vm.pfLy : 0.6)
                            let kxFree = (vm.pfBCX == .periodic ? 2.0 : 1.0) * Double.pi / safeLx
                            let kyFree = (vm.pfBCY == .periodic ? 2.0 : 1.0) * Double.pi / safeLy
                            let sigC = hasFoundation
                                ? (2.0 * sqrt(dTilde * safeKPerp))
                                : (min(kxFree * kxFree, kyFree * kyFree) * dTilde)
                            let lamWr = hasFoundation
                                ? posixFormat("%.3f", 2.0 * Double.pi * pow(dTilde / safeKPerp, 0.25))
                                : "∞"
                            Text(posixFormat("D̃=%.2e · |σ_c|=%.3g · λ_wr=%@", dTilde, sigC, lamWr))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.leading, 8)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var phaseFieldStabilityMiniMapSection: some View {
        if !vm.pfGeometry.enabled, let stabMap = vm.pfStabilityMap {
            SidebarCard(title: "Analytical Stability", icon: "waveform.path.ecg") {
                if stabMap.isValid {
                    VStack(alignment: .leading, spacing: 5) {
                        PhaseFieldGrowthRateMiniMapView(data: stabMap)
                            .frame(height: 122)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.10), lineWidth: 1))

                        let showIrrev = vm.pfIrreversible || vm.pf2DRequiresIrreversibility
                        let biTag = stabMap.isBilayer ? (stabMap.substrateYielded ? " · 5-DOF J₂" : " · 5-DOF") : ""
                        if showIrrev {
                            let uniStr = stabMap.muUnilateral.isFinite
                                ? posixFormat("%.4g", stabMap.muUnilateral)
                                : "∞"
                            if stabMap.muElasticThreshold > 0.0 && stabMap.muElasticThreshold.isFinite {
                                let at1Text = (stabMap.muThreshold > stabMap.muElasticThreshold * 1.005)
                                    ? posixFormat("ε̄_e=%.4g · ε̄_b=%.4g · ε̄_s=%@%@", stabMap.muElasticThreshold, stabMap.muThreshold, uniStr, biTag)
                                    : posixFormat("ε̄_e=ε̄_b=%.4g · ε̄_s=%@ (δα≥0)%@", stabMap.muElasticThreshold, uniStr, biTag)
                                Text(at1Text)
                                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .help("ε̄_e: elastic damage nucleation threshold (where α = 0 loses local optimality). ε̄_b: rate-bifurcation strain where min_q S(q; ε̄) = 0. ε̄_s: unilateral fixed-load stability limit where F₂[δα; ε̄] ≤ 0 first admits δα(x) ≥ 0 despite S(0) > 0.")
                            } else {
                                Text(posixFormat("ε̄_b=%.4g · ε̄_s=%@ (δα≥0)%@", stabMap.muThreshold, uniStr, biTag))
                                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .help("ε̄_b: rate-bifurcation strain where min_q S(q; ε̄) = 0 (forward loading α̇ ≥ 0). ε̄_s: unilateral fixed-load stability limit where F₂[δα; ε̄] ≤ 0 first admits a non-negative perturbation δα(x) ≥ 0 despite the homogeneous zero-mode penalty S(0) = H_αα(0) > 0.")
                            }

                            HStack(spacing: 6) {
                                if stabMap.hasFiniteWavelength {
                                    let shiftPct = stabMap.wavelengthShiftFraction * 100.0
                                    let wText = stabMap.widthUnilateral.isFinite ? posixFormat(" · w_s=%.3g", stabMap.widthUnilateral) : ""
                                    Text(posixFormat("λ_g=%.4g (%+.1f%%)%@", stabMap.lambdaGrowth, shiftPct, wText))
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 2)
                                    Button("L=λ") { vm.applyGrowthRateWavelength(periods: 1) }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .help("Set square domain Lx = Ly = λ_growth (1 period)")
                                    Button("2λ") { vm.applyGrowthRateWavelength(periods: 2) }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .help("Set square domain Lx = Ly = 2·λ_growth (2 periods)")
                                } else {
                                    let wDomText = (stabMap.widthUnilateral.isFinite && stabMap.widthUnilateral < 1.9 * max(vm.pfLx, vm.pfLy))
                                        ? posixFormat(" · w_s=%.3g", stabMap.widthUnilateral)
                                        : ""
                                    Text("Type-II (q→0 / finite Ω)\(wDomText)")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            if stabMap.hasFiniteWavelength {
                                let shiftPct = stabMap.wavelengthShiftFraction * 100.0
                                Text(posixFormat("ε̄_c=%.4g · λ_g=%.4g (%+.1f%%)%@", stabMap.muThreshold, stabMap.lambdaGrowth, shiftPct, biTag))
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: 6) {
                                    Spacer(minLength: 2)
                                    Button("L=λ") { vm.applyGrowthRateWavelength(periods: 1) }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .help("Set square domain Lx = Ly = λ_growth (1 period)")
                                    Button("2λ") { vm.applyGrowthRateWavelength(periods: 2) }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .help("Set square domain Lx = Ly = 2·λ_growth (2 periods)")
                                }
                            } else {
                                Text(posixFormat("ε̄_c=%.4g · Type-II (q→0)%@", stabMap.muThreshold, biTag))
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                } else {
                    let ratio = vm.useElasticFoundation && vm.lam2 > 1e-6 ? (vm.pfEll / vm.lam2) : 0.0
                    Label(
                        vm.useElasticFoundation
                            ? (vm.pfUseBilayerSubstrate
                                ? posixFormat("Homogeneous 5-DOF bilayer state stable for all ε̄ (E_s=%.3g, h_s/h_f=%.3g, ℓ/λ₂=%.2f)", vm.pfSubYoungE, vm.pfSubThicknessRatio, ratio)
                                : posixFormat("Homogeneous state stable for all ε̄ (substrate too stiff: ℓ/λ₂ = %.2f; increase λ₂ or reduce ℓ)", ratio))
                            : "No linear fracture instability detected for this loading tensor",
                        systemImage: "info.circle.fill"
                    )
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - 3C. 2D Phase-Field Geometry, Loading/BCs & Mesh Cards

    private func phaseFieldGeometryCard(meshDiag: SidebarMeshDiagnostics) -> some View {
        SidebarCard(title: "Geometry & Microstructure", icon: "square.on.circle") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Toggle("Geometry & Microstructure", isOn: Binding(
                        get: { vm.hasAnyGeometryOrMicrostructureActive },
                        set: { vm.setGeometryOrMicrostructureEnabled($0) }
                    ))
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    Button {
                        vm.presentSheet(.geometry)
                    } label: {
                        Label("Studio…", systemImage: "square.on.circle")
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .help("Open unified 2D Geometry & Microstructure Studio (shapes, holes, Voronoi polycrystal grains, random mesh jitter & BCs)")
                }
                if vm.hasAnyGeometryOrMicrostructureActive {
                    VStack(alignment: .leading, spacing: 2) {
                        if vm.pfGeometry.enabled {
                            let nCut = vm.pfGeometry.cutouts.filter(\.enabled).count
                            let nCrk = vm.pfGeometry.preCracks.filter(\.enabled).count
                            let biTag = (vm.useElasticFoundation && vm.pfUseBilayerSubstrate)
                                ? (vm.pfGeometry.bilayerMode == .patternedFilmOnContinuousSubstrate ? " · Patterned Film" : " · Matched Bilayer")
                                : ""
                            Text("\(vm.pfGeometry.shape.displayName)\(biTag)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                            if meshDiag.customGeometryMissingBCs {
                                Label(
                                    vm.useElasticFoundation
                                        ? "No active substrate BCs — open Studio… to set loading"
                                        : "No active BCs — open Studio… to set loading",
                                    systemImage: "exclamationmark.triangle.fill"
                                )
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else if vm.useElasticFoundation {
                                let filmTag: String = {
                                    switch vm.pfGeometry.filmBCMode {
                                    case .freeEdges: return "Film: Free Edges"
                                    case .matchSubstrate: return "Film: Match Sub"
                                    case .custom: return "Film: Custom (\(meshDiag.nActiveFilmBC))"
                                    }
                                }()
                                Text("\(nCut) cutouts · \(nCrk) cracks · Sub \(meshDiag.nActiveSubBC) BCs · \(filmTag)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("\(nCut) cutouts · \(nCrk) cracks · \(meshDiag.nActiveSubBC) BCs")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Text("Loading, pre-cracks & BCs are set in Geometry Studio (u = μ·u₀ + w).")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if vm.pfUsePolycrystal {
                            let modeTag = (vm.pfPolycrystalMode == .random3D) ? "3D" : "2D"
                            let gbSnapTag = vm.pfPolycrystalSnapMeshToGB ? " · GB-snap" : ""
                            let noElasticContrast = (!vm.pfSplit.isCubicAnisotropic || vm.pfCubicTextureF < 0.05)
                            let noEffect = noElasticContrast && vm.pfPolycrystalGBRatio >= 0.995
                            HStack(spacing: 4) {
                                Text(posixFormat("Polycrystal: %dG · %@ · ρ=%.2f%@", vm.pfPolycrystalGrainCount, modeTag, vm.pfPolycrystalGBRatio, gbSnapTag))
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(noEffect ? Color.orange : Color.accentColor)
                                if noEffect {
                                    Text("· Isotropic")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.orange)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                        if vm.pfUseMeshJitter {
                            Text(posixFormat("Random mesh jitter %.0f%% (seed %d)", max(0.05, vm.pfMeshJitter) * 100.0, vm.pfMeshJitterSeed))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.leading, 18)
                }
            }
        }
    }

    private var phaseFieldLoadingAndBCsCard: some View {
        SidebarCard(title: "Loading & Boundary Conditions", icon: "arrow.left.and.right.square") {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Loading", selection: $vm.pfLoadingKind) {
                    ForEach(PhaseFieldLoadingKind.allCases) { lk in
                        Text(lk.rawValue).tag(lk)
                    }
                }
                .pickerStyle(.menu)

                if vm.pfLoadingKind == .custom {
                    HStack(spacing: 4) {
                        Text("E₀").font(.caption).foregroundStyle(.secondary)
                        TextField("E11", value: $vm.pfCustomE11, formatter: POSIXFormatters.decimal)
                            .font(.system(.caption, design: .monospaced)).textFieldStyle(.roundedBorder)
                        TextField("E22", value: $vm.pfCustomE22, formatter: POSIXFormatters.decimal)
                            .font(.system(.caption, design: .monospaced)).textFieldStyle(.roundedBorder)
                        TextField("E12", value: $vm.pfCustomE12, formatter: POSIXFormatters.decimal)
                            .font(.system(.caption, design: .monospaced)).textFieldStyle(.roundedBorder)
                    }
                }

                Picker("Initial Notch", selection: $vm.pfNotchKind) {
                    ForEach(PhaseFieldNotchKind.allCases) { nk in
                        Text(nk.rawValue).tag(nk)
                    }
                }
                .pickerStyle(.menu)

                if vm.pfNotchKind == .randomPinholes {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("Pinholes N")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            TextField("N", value: $vm.pfPinholeCount, formatter: POSIXFormatters.integer)
                                .font(.system(.caption, design: .monospaced))
                                .multilineTextAlignment(.trailing)
                                .frame(width: 54)
                                .textFieldStyle(.roundedBorder)
                            Stepper("", value: $vm.pfPinholeCount, in: 1...500, step: 5)
                                .labelsHidden()
                        }
                        LabeledNumberRow(label: "Pinhole radius r_p", value: $vm.pfPinholeRadius)
                        HStack(spacing: 6) {
                            Text("Pinhole seed")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            TextField("seed", value: $vm.pfPinholeSeed, formatter: POSIXFormatters.integer)
                                .font(.system(.caption, design: .monospaced))
                                .multilineTextAlignment(.trailing)
                                .frame(width: 72)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                    .padding(.leading, 8)
                }

                Divider().padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 4) {
                    Text("X₁ Boundary (X₁ = 0, Lx)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("X1 BC", selection: $vm.pfBCX) {
                        Text("Dirichlet").tag(EdgeBC2D.dirichlet)
                        Text("Periodic").tag(EdgeBC2D.periodic)
                        Text("Natural").tag(EdgeBC2D.natural)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("X₂ Boundary (X₂ = 0, Ly)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("X2 BC", selection: $vm.pfBCY) {
                        Text("Natural").tag(EdgeBC2D.natural)
                        Text("Periodic").tag(EdgeBC2D.periodic)
                        Text("Dirichlet").tag(EdgeBC2D.dirichlet)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                }

                let zeroLoadWarn = vm.nonCustomZeroLoadWarning
                if vm.useElasticFoundation {
                    if vm.pfUseBilayerSubstrate {
                        let allPeriodic = (vm.pfBCX == .periodic && vm.pfBCY == .periodic)
                        let hasDirichlet = (vm.pfBCX == .dirichlet || vm.pfBCY == .dirichlet)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Film Edges (5/8-DOF Bilayer)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Picker("Film Edges", selection: $vm.pfBilayerFreeFilmEdges) {
                                Text("Match Substrate").tag(false)
                                Text("Free (Shear-Lag)").tag(true)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .controlSize(.small)
                            .disabled(!hasDirichlet)
                            .help("Pull the substrate using X₁/X₂ BCs above while optionally leaving non-periodic Dirichlet film edges traction-free so load enters solely via interfacial shear.")
                        }

                        if let warn = zeroLoadWarn {
                            Label(warn, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            let wzNote = vm.pfUseOutOfPlane ? " Out-of-plane w_z follows film edges." : ""
                            let readout: String = {
                                if allPeriodic {
                                    return "Substrate & Film share periodic RVE (E₀).\(wzNote)"
                                } else if !hasDirichlet {
                                    return "Substrate & Film share periodic/natural X₁/X₂ BCs above (E₀ on periodic axis).\(wzNote)"
                                } else if vm.pfBilayerFreeFilmEdges {
                                    return "Substrate loaded by X₁/X₂ BCs above; non-periodic film edges are Free (shear-lag transfer).\(wzNote)"
                                } else {
                                    return "Substrate & Film both follow X₁/X₂ BCs above (Match Substrate).\(wzNote)"
                                }
                            }()
                            Text(readout)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else if let warn = zeroLoadWarn {
                        Label(warn, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        let allNatural = (vm.pfBCX == .natural && vm.pfBCY == .natural)
                        let wzNote = vm.pfUseOutOfPlane ? " Out-of-plane w_z follows film edges." : ""
                        let readout = allNatural
                            ? "Substrate stretches affinely (μ·E₀·X); all 4 film edges are traction-free (shear-lag transfer).\(wzNote)"
                            : "Substrate stretches affinely (μ·E₀·X); X₁/X₂ BCs above constrain film edges.\(wzNote)"
                        Text(readout)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else if let warn = zeroLoadWarn {
                    Label(warn, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func phaseFieldDomainAndMeshCard(meshDiag: SidebarMeshDiagnostics) -> some View {
        SidebarCard(title: "Domain & 2D Mesh", icon: "square.grid.2x2") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("Domain Lx × Ly")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    TextField("Lx", value: $vm.pfLx, formatter: POSIXFormatters.decimal)
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 52)
                        .textFieldStyle(.roundedBorder)
                    Text("×").font(.caption).foregroundStyle(.secondary)
                    TextField("Ly", value: $vm.pfLy, formatter: POSIXFormatters.decimal)
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 52)
                        .textFieldStyle(.roundedBorder)
                }

                HStack(spacing: 6) {
                    Text("Mesh Nx × Ny")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    TextField("Nx", value: $vm.pfNx, formatter: POSIXFormatters.integer)
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 52)
                        .textFieldStyle(.roundedBorder)
                    Text("×").font(.caption).foregroundStyle(.secondary)
                    TextField("Ny", value: $vm.pfNy, formatter: POSIXFormatters.integer)
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 52)
                        .textFieldStyle(.roundedBorder)
                }

                if !vm.pfGeometry.enabled {
                    HStack(spacing: 6) {
                        Text("Element")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("Element", selection: Binding(
                            get: { vm.pfUseOutOfPlane ? .q1Quad : vm.pfElementTopology },
                            set: { newVal in
                                vm.pfElementTopology = newVal
                                vm.pfGeometry.elementTopology = newVal
                                vm.noteUserConfigEdit()
                            }
                        )) {
                            Text("Q1 Quads").tag(ElementTopology2D.q1Quad)
                            Text("P1 Tri").tag(ElementTopology2D.p1Tri)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 146)
                        .disabled(vm.pfUseOutOfPlane)
                        .help(vm.pfUseOutOfPlane
                              ? "Out-of-plane FvK+MITC4 plate buckling requires structured Q1 quads."
                              : "Choose structured Q1 quadrilaterals or non-uniform P1 triangles (with seamless MTM torus PBC when periodic).")
                    }
                    if !vm.pfUseOutOfPlane && vm.pfElementTopology == .p1Tri {
                        HStack(spacing: 6) {
                            Text("Grading ratio")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Slider(value: Binding(
                                get: { vm.pfTriRefinementRatio },
                                set: { val in
                                    vm.pfTriRefinementRatio = val
                                    vm.pfGeometry.triRefinementRatio = val
                                    vm.noteUserConfigEdit()
                                }
                            ), in: 1.0...10.0, step: 0.5)
                            Text(posixFormat("%.1f×", vm.pfTriRefinementRatio))
                                .font(.system(.caption2, design: .monospaced))
                                .frame(width: 34, alignment: .trailing)
                        }
                    }
                }

                let baseDofs = (vm.useElasticFoundation && vm.pfUseBilayerSubstrate) ? 5 : 3
                let dofsPerNode = baseDofs + (vm.pfUseOutOfPlane ? 3 : 0)
                let isP1Active = !vm.pfUseOutOfPlane && (vm.pfGeometry.enabled ? vm.pfGeometry.elementTopology == .p1Tri : vm.pfElementTopology == .p1Tri)
                let meshTag: String = {
                    if vm.pfUseOutOfPlane {
                        return (vm.useElasticFoundation && vm.pfUseBilayerSubstrate) ? "Q1+MITC4 (8-DOF)" : "Q1+MITC4 (6-DOF)"
                    }
                    if isP1Active {
                        return (vm.useElasticFoundation && vm.pfUseBilayerSubstrate) ? "P1 Tri (5-DOF)" : "P1 Tri"
                    }
                    return (vm.useElasticFoundation && vm.pfUseBilayerSubstrate) ? "Q1 FEM (5-DOF)" : "Q1 FEM"
                }()
                let activeRatio = vm.pfGeometry.enabled ? vm.pfGeometry.triRefinementRatio : vm.pfTriRefinementRatio
                Text(isP1Active
                     ? posixFormat("%@ · ~%d DOFs · ℓ/h = %.2f..%.2f", meshTag, meshDiag.nNodesEst * dofsPerNode, meshDiag.ellOverH, meshDiag.ellOverH * max(1.0, activeRatio))
                     : (vm.pfGeometry.enabled
                        ? posixFormat("%@ · bg grid ≤%d DOFs · ℓ/h = %.2f", meshTag, meshDiag.nNodesEst * dofsPerNode, meshDiag.ellOverH)
                        : posixFormat("%@ · ~%d DOFs · ℓ/h = %.2f", meshTag, meshDiag.nNodesEst * dofsPerNode, meshDiag.ellOverH)))
                    .font(.caption2)
                    .foregroundStyle(meshDiag.underResolved2D ? Color.orange : Color.secondary)

                if meshDiag.gridClamped {
                    Text("Clamped to \(meshDiag.maxMesh)×\(meshDiag.maxMesh) maximum grid size.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if vm.pfSolverMode == .continuation && (meshDiag.nNodesEst * dofsPerNode) > 30_000 {
                    Text("Large mesh for direct sparse LDLᵀ — may take longer (cancel anytime with ⌘.).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if meshDiag.underResolved2D {
                    Label("Under-resolved: increase Nx/Ny or ℓ so ℓ/h ≥ 2.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - 2B. 2D Scalar Energy Functional & Local Potential

    private var potential2DSection: some View {
        SidebarCard(title: "2D Energy Functional", icon: "square.grid.3x3") {
            VStack(alignment: .leading, spacing: 10) {
                EnergyFunctionalFormulaCard(
                    formulation: .lagrangian2D,
                    useElasticFoundation: vm.useElasticFoundation,
                    cSym: 0.0,
                    eulerianParam: vm.eulerianParam,
                    transverseBC2D: vm.transverseBC2D,
                    loadingThetaDeg2D: vm.loadingThetaDeg2D
                )

                Picker("Local Potential", selection: Binding(
                    get: { vm.potential2DSelection },
                    set: { newVal in
                        vm.potential2DSelection = newVal
                        vm.handlePotential2DChanged()
                    }
                )) {
                    ForEach(Potential2DSelection.allCases) { pot in
                        Text(pot.rawValue).tag(pot)
                    }
                }
                .pickerStyle(.menu)

                if vm.potential2DSelection == .squareFourWell {
                    LabeledNumberRow(label: "Coupling c", value: $vm.couplingC2D)
                } else if vm.potential2DSelection == .uniaxialDoubleWell || vm.potential2DSelection == .periodicSlip {
                    LabeledNumberRow(label: "Transverse shear μ_y", value: $vm.muY2D)
                }

                if vm.potential2DSelection == .custom {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 4) {
                            Text("f(gx, gy)  ·  s = gx² + gy²")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Menu {
                                Button("2D ST21 Isotropic: s / (2 + s)") {
                                    applyCustom2DExample("s / (2 + s)")
                                }
                                Button("Square 4-Well: 0.25*(gx^2-1)^2 + 0.25*(gy^2-1)^2 + c*gx^2*gy^2") {
                                    applyCustom2DExample(
                                        "0.25*(gx^2 - 1)^2 + 0.25*(gy^2 - 1)^2 + c*gx^2*gy^2",
                                        params: [("c", 0.25)]
                                    )
                                }
                                Button("Uniaxial 2-Well: 0.25*(gx^2 - 1)^2 + 0.5*mu_y*gy^2") {
                                    applyCustom2DExample(
                                        "0.25*(gx^2 - 1)^2 + 0.5*mu_y*gy^2",
                                        params: [("mu_y", 0.8)]
                                    )
                                }
                                Button("Periodic Slip: (1 - cos(2*pi*gx))/(4*pi^2) + 0.5*mu_y*gy^2") {
                                    applyCustom2DExample(
                                        "(1 - cos(2*pi*gx)) / (4*pi^2) + 0.5*mu_y*gy^2",
                                        params: [("mu_y", 0.8)]
                                    )
                                }
                            } label: {
                                Text("Examples")
                                    .font(.caption2.weight(.medium))
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }

                        TextField("e.g. s / (2 + s)", text: $vm.customFormula2D)
                            .font(.system(.callout, design: .monospaced))
                            .textFieldStyle(.roundedBorder)

                        Text("Variables: gx, gy, s (= gx²+gy²) · Exact Jet2D AutoDiff gradient & 2×2 Hessian · Fns: exp, log, sqrt, sin, cos, tanh")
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

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Named Parameters")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button {
                                    let nextChar = ["a", "b", "c", "d", "k", "m"].first { ch in
                                        !vm.customParameters2D.contains { $0.name == ch }
                                    } ?? "p\(vm.customParameters2D.count + 1)"
                                    vm.customParameters2D.append(NamedParameterItem(name: nextChar, value: 1.0))
                                    vm.noteUserConfigEdit()
                                } label: {
                                    Image(systemName: "plus.circle")
                                }
                                .buttonStyle(.plain)
                                .help("Add named parameter")
                            }

                            ForEach(vm.customParameters2D) { item in
                                HStack(spacing: 6) {
                                    TextField("name", text: vm.bindingForCustomParam2DName(id: item.id))
                                        .font(.system(.caption, design: .monospaced))
                                        .frame(width: 50)
                                        .textFieldStyle(.roundedBorder)
                                    Text("=")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    TextField("val", value: vm.bindingForCustomParam2DValue(id: item.id), formatter: POSIXFormatters.decimal)
                                        .font(.system(.caption, design: .monospaced))
                                        .textFieldStyle(.roundedBorder)
                                    Button {
                                        NSApp?.keyWindow?.makeFirstResponder(nil)
                                        vm.customParameters2D.removeAll { $0.id == item.id }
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

                // Live 2D spinodal mini-map in (gx, gy) space
                if let map2D = vm.spinodalMap2D {
                    SpinodalMiniMap2DView(data: map2D)
                        .frame(height: 112)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.10), lineWidth: 1))
                }
            }
        }
    }

    // MARK: - 3B. 2D Scalar Physics & C¹ Quadratic B-Spline Mesh

    private var scalar2DPhysicsSection: some View {
        SidebarCard(title: "Gradient & Foundation", icon: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 8) {
                LabeledNumberRow(label: "Gradient scale λ₁", value: $vm.lam1)
                Toggle("Winkler foundation (λ₂ < ∞)", isOn: $vm.useElasticFoundation)
                    .font(.callout)
                if vm.useElasticFoundation {
                    LabeledNumberRow(label: "Foundation scale λ₂", value: $vm.lam2)
                }
                LabeledNumberRow(label: "Loading angle θ (°)", value: $vm.loadingThetaDeg2D)
            }
        }
    }

    private var scalar2DMeshSection: some View {
        let clampedNx = max(6, min(48, vm.nx2D))
        let minNy = (vm.transverseBC2D == .periodic) ? 3 : 4
        let clampedNy = max(minNy, min(48, vm.ny2D))
        let nyFreeEst = (vm.transverseBC2D == .natural) ? (clampedNy + 2) : clampedNy
        let estDOFs = clampedNx * nyFreeEst

        return SidebarCard(title: "2D Domain & C¹ B-Spline Mesh", icon: "square.grid.2x2") {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Transverse BC (X₂ = 0, Ly)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Transverse BC", selection: $vm.transverseBC2D) {
                        Text("Natural").tag(TransverseBC2D.natural)
                        Text("Periodic").tag(TransverseBC2D.periodic)
                        Text("Dirichlet").tag(TransverseBC2D.dirichlet)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                }

                HStack(spacing: 6) {
                    Text("Domain Lx × Ly")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    TextField("Lx", value: $vm.lx2D, formatter: POSIXFormatters.decimal)
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 52)
                        .textFieldStyle(.roundedBorder)
                    Text("×").font(.caption).foregroundStyle(.secondary)
                    TextField("Ly", value: $vm.ly2D, formatter: POSIXFormatters.decimal)
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 52)
                        .textFieldStyle(.roundedBorder)
                }

                HStack(spacing: 6) {
                    Text("Mesh Nx × Ny")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    TextField("Nx", value: $vm.nx2D, formatter: POSIXFormatters.integer)
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 44)
                        .textFieldStyle(.roundedBorder)
                    Text("×").font(.caption).foregroundStyle(.secondary)
                    TextField("Ny", value: $vm.ny2D, formatter: POSIXFormatters.integer)
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 44)
                        .textFieldStyle(.roundedBorder)
                }

                Text("p=2 C¹ B-splines · \(estDOFs) free DOFs · Sparse LDLᵀ + Metal")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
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
                                        NSApp?.keyWindow?.makeFirstResponder(nil)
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

    // MARK: - 3. 1D Elastic Physical Parameters & C¹ Hermite Mesh

    private var elastic1DPhysicsSection: some View {
        SidebarCard(title: "Physical Parameters", icon: "slider.horizontal.3") {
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
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Parameter μ")
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)
                    }
                    if vm.cSym > 0.0 {
                        LabeledNumberRow(label: "Initial μ₀ (unfolded)", value: $vm.initialMuUnfolded)
                    }
                }
            }
        }
    }

    private var elastic1DMeshSection: some View {
        SidebarCard(title: "1D C¹ Hermite Mesh", icon: "ruler") {
            VStack(alignment: .leading, spacing: 8) {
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
                    Text(posixFormat("%.1f", vm.meshBeta))
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 28, alignment: .trailing)
                }

                if vm.meshBeta > 0.0 {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Clustering")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("Clustering", selection: $vm.meshCenterGraded) {
                            Text("Boundaries").tag(false)
                            Text("Center").tag(true)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    // MARK: - 4. Solver Tab Content

    private func solverTabContent(solverClass: SidebarSolverClassification) -> some View {
        let cardTitle = solverClass.is2DPFNewtonTR
            ? "Quasi-Static Newton-TR Solver"
            : (solverClass.isLBFGS
                ? "Quasi-Static L-BFGS Solver"
                : (solverClass.isIrrevPDAS ? (solverClass.isReversibleBilayerPDAS ? "Quasi-Static PDAS Solver" : "Irreversible PDAS Solver") : "Continuation Engine"))
        let cardIcon = solverClass.is2DPFNewtonTR
            ? "scope"
            : (solverClass.isLBFGS ? "bolt.fill" : (solverClass.isIrrevPDAS ? "dial.medium.fill" : "point.3.connected.trianglepath.dotted"))

        return SidebarCard(title: cardTitle, icon: cardIcon) {
            VStack(alignment: .leading, spacing: 8) {
                if vm.isPhaseField2DMode {
                    let mustUseLBFGS = vm.pfUseOutOfPlane
                    let leftSegmentLabel = (!vm.pfUseOutOfPlane && (vm.pfIrreversible || vm.pf2DRequiresIrreversibility || solverClass.bilayerActive2D))
                        ? "PDAS"
                        : "Cont."
                    Picker("Solver Mode", selection: $vm.pfSolverMode) {
                        Text(leftSegmentLabel).tag(PhaseFieldSolverMode.continuation)
                        Text("L-BFGS").tag(PhaseFieldSolverMode.quasiStaticLBFGS)
                        Text("Newton-TR").tag(PhaseFieldSolverMode.newtonTR)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .disabled(mustUseLBFGS)
                    .help("Cont./PDAS: Continuation or Alternating Minimization + PDAS · L-BFGS: Preconditioned Augmented-Lagrangian L-BFGS · Newton-TR: Exact Projected Trust-Region Newton–CG (TRON, zero AL penalty)")
                    if vm.pfUseOutOfPlane {
                        let dofLabel = solverClass.bilayerActive2D ? "8-DOF Bilayer FvK+MITC4" : "6-DOF FvK+MITC4"
                        Text("\(dofLabel) uses Block-SPD Quasi-Static L-BFGS.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else if vm.isPhaseField1DMode {
                    Picker("Solver Mode", selection: Binding(
                        get: { vm.effectivePF1DSolverMode },
                        set: { vm.pf1DSolverMode = $0 }
                    )) {
                        Text("Continuation").tag(PhaseFieldSolverMode.continuation)
                        Text("L-BFGS").tag(PhaseFieldSolverMode.quasiStaticLBFGS)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .disabled(vm.pf1DRequiresLBFGS)
                    if vm.pf1DRequiresLBFGS {
                        Text("Plastic substrate/interface uses Quasi-Static L-BFGS.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else if vm.is1DElasticMode {
                    Picker("Solver Mode", selection: $vm.oneDSolverMode) {
                        Text("Continuation").tag(PhaseFieldSolverMode.continuation)
                        Text("L-BFGS").tag(PhaseFieldSolverMode.quasiStaticLBFGS)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                }

                if solverClass.is2DPFMinimizer {
                    let isP1Solver = !vm.pfUseOutOfPlane && (vm.pfGeometry.enabled ? vm.pfGeometry.elementTopology == .p1Tri : vm.pfElementTopology == .p1Tri)
                    Text(solverClass.is2DPFNewtonTR
                         ? "Exact Projected Trust-Region Newton–CG (TRON) · Zero AL penalty · Active-set Cholesky/LDU/GMG"
                         : (isP1Solver
                             ? "MTM Cholesky Hessian-scaled L-BFGS · Augmented Lagrangian bounds · Multi-core P1 Tri"
                             : "MTM Cholesky Hessian-scaled L-BFGS · Augmented Lagrangian bounds · Multi-core Q1 (up to 1024×1024)"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if solverClass.is2DPFLBFGS && PhaseFieldLBFGSBackend.isWolfeBackendAvailable {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("L-BFGS Engine")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Picker("L-BFGS Engine", selection: $vm.pfLBFGSBackend) {
                                Text("Wolfe (MTM)").tag(PhaseFieldLBFGSBackend.wolfeMTM)
                                Text("Native").tag(PhaseFieldLBFGSBackend.nativeSwift)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .controlSize(.small)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Hessian Preconditioner")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("Preconditioner", selection: $vm.pfLBFGSPreconditioner) {
                            Text("Fixed MTM").tag(PhaseFieldPreconditionerKind.fixedUndamagedMTM)
                            Text("Adaptive SPD").tag(PhaseFieldPreconditionerKind.adaptiveBlockSPD)
                            Text("Coupled LDU").tag(PhaseFieldPreconditionerKind.coupledLDU)
                            Text("Geometric MG").tag(PhaseFieldPreconditionerKind.geometricMultigrid)
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .controlSize(.small)
                        if vm.pfLBFGSPreconditioner == .coupledLDU {
                            Text(vm.pfUseOutOfPlane
                                ? "6/8-DOF FvK buckling — auto-fallback to Adaptive SPD"
                                : (solverClass.is2DPFNewtonTR
                                    ? "Exact block-LDU (K_uα coupled) on free face F_C — strictly SPD even on indefinite Schur complements"
                                    : "Exact block-LDU (K_uα coupled) — decouples u & α in 3/5-DOF Wolfe & Native L-BFGS while staying SPD"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if vm.pfLBFGSPreconditioner == .geometricMultigrid {
                            let isMultiBlock = (vm.useElasticFoundation && vm.pfUseBilayerSubstrate) || vm.pfUseOutOfPlane
                            let gmgThresh = isMultiBlock ? 8_192 : 16_384
                            let estNodes = (vm.pfNx + (vm.pfBCX == .periodic ? 0 : 1)) * (vm.pfNy + (vm.pfBCY == .periodic ? 0 : 1))
                            let wolfeNote = (!solverClass.is2DPFNewtonTR && vm.pfLBFGSBackend == .wolfeMTM) ? " · uses Native L-BFGS when active" : ""
                            let gmgNote: String = {
                                let isP1GMG = !vm.pfUseOutOfPlane && (vm.pfGeometry.enabled ? vm.pfGeometry.elementTopology == .p1Tri : vm.pfElementTopology == .p1Tri)
                                if vm.pfGeometry.enabled {
                                    return "Custom geometry mesh (unstructured) — auto-fallback to Adaptive SPD"
                                } else if isP1GMG {
                                    return "P1 triangular mesh (unstructured) — auto-fallback to Adaptive SPD"
                                } else if estNodes < gmgThresh {
                                    return "Mesh ~\(estNodes) < \(gmgThresh) nodes — auto-fallback to Adaptive SPD (exact O(N) GMG above threshold)\(wolfeNote)"
                                } else if solverClass.is2DPFNewtonTR {
                                    return "O(N) 9-pt Galerkin GMG on u + exact active-set Cholesky on α (≥ \(gmgThresh) nodes)"
                                } else {
                                    return "O(N) 9-pt Galerkin V-cycle active (≥ \(gmgThresh) nodes)\(wolfeNote)"
                                }
                            }()
                            Text(gmgNote)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    let gpuIsBilayer2D = (vm.useElasticFoundation && vm.pfUseBilayerSubstrate)
                    let gpuCarved = vm.pfGeometry.enabled && (!vm.pfGeometry.cutouts.isEmpty || vm.pfGeometry.shape != .rectangle)
                    let gpuPatternedBilayer = (gpuCarved && gpuIsBilayer2D && vm.pfGeometry.bilayerMode == .patternedFilmOnContinuousSubstrate)
                    let isP1GPU = !vm.pfUseOutOfPlane && (vm.pfGeometry.enabled ? vm.pfGeometry.elementTopology == .p1Tri : vm.pfElementTopology == .p1Tri)
                    let gpuEstElems = isP1GPU ? (2 * vm.pfNx * vm.pfNy) : (vm.pfNx * vm.pfNy)
                    Toggle("Metal GPU Acceleration (3/5/6/8-DOF)", isOn: $vm.pfUseGPUAcceleration)
                        .font(.caption)
                        .disabled(!MetalComputeSupport.isAvailable)
                        .help("Offload 3-DOF, 5-DOF, and 6/8-DOF FvK+MITC4 Gauss-point element evaluation and gradient gather to Metal GPU using double-float arithmetic (≥ \(MetalComputeSupport.defaultMinElements) elements)")

                    if !MetalComputeSupport.isAvailable {
                        Text("Metal GPU unavailable — using multi-core CPU")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if vm.pfUseGPUAcceleration {
                        let gpuStatusText: String = {
                            if !vm.pfDamageLaw.kind.supportsMetalGPU {
                                return "Custom damage law — auto CPU"
                            } else if vm.pfLiveInnerPreview || vm.pfRecordInnerSteps {
                                return "Inner-step preview/recording — auto CPU"
                            } else if vm.pfSplit == .cubicNoTension {
                                return "Cubic No-Tension split — auto CPU"
                            } else if gpuPatternedBilayer {
                                return "Patterned island bilayer — auto CPU"
                            } else if gpuEstElems < MetalComputeSupport.defaultMinElements {
                                return "Mesh \(gpuEstElems) < \(MetalComputeSupport.defaultMinElements) elems — auto CPU"
                            } else if gpuCarved {
                                return "Metal GPU active if carved mesh ≥ \(MetalComputeSupport.defaultMinElements) elems · \(MetalComputeSupport.deviceName)"
                            } else {
                                return "Metal GPU active · \(MetalComputeSupport.deviceName) (double-float)"
                            }
                        }()
                        Text(gpuStatusText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    pfAdaptiveAndDeltaMuReadout

                    if solverClass.is2DPFLBFGS {
                        HStack {
                            Text("L-BFGS history m")
                                .font(.callout)
                            Spacer()
                            Text("\(vm.pfLBFGSHistoryM)")
                                .font(.system(.callout, design: .monospaced))
                            Stepper("", value: $vm.pfLBFGSHistoryM, in: 5...60, step: 5)
                                .labelsHidden()
                        }
                    }

                    LabeledNumberRow(label: "Init noise ε (T²)", value: $vm.pfLBFGSNoiseAmp)

                    HStack(spacing: 6) {
                        Text("Noise seed")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        TextField("seed", value: $vm.pfLBFGSNoiseSeed, formatter: POSIXFormatters.integer)
                            .font(.system(.caption, design: .monospaced))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 72)
                            .textFieldStyle(.roundedBorder)
                    }

                    LabeledNumberRow(label: "Precond grad tol", value: $vm.pfLBFGSGradTol)
                    if solverClass.is2DPFNewtonTR {
                        tronMaxNewtonItersRow
                        tronMaxCGItersRow
                    } else {
                        lbfgsMaxItersRow
                    }
                } else if solverClass.is1DPFLBFGS {
                    Text("Banded Block-SPD Preconditioned L-BFGS · Augmented Lagrangian bounds · Forward/Reverse/Cyclic sweeps")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if PhaseFieldLBFGSBackend.isWolfeBackendAvailable {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("L-BFGS Engine")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Picker("L-BFGS Engine", selection: $vm.pfLBFGSBackend) {
                                Text("Wolfe (MTM)").tag(PhaseFieldLBFGSBackend.wolfeMTM)
                                Text("Native").tag(PhaseFieldLBFGSBackend.nativeSwift)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .controlSize(.small)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Hessian Preconditioner")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        let precond1DBinding = Binding<PhaseFieldPreconditionerKind>(
                            get: { vm.pfLBFGSPreconditioner == .fixedUndamagedMTM ? .fixedUndamagedMTM : .adaptiveBlockSPD },
                            set: { vm.pfLBFGSPreconditioner = $0 }
                        )
                        Picker("Preconditioner", selection: precond1DBinding) {
                            Text("Fixed MTM").tag(PhaseFieldPreconditionerKind.fixedUndamagedMTM)
                            Text("Adaptive SPD").tag(PhaseFieldPreconditionerKind.adaptiveBlockSPD)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)
                        if vm.pfLBFGSPreconditioner == .geometricMultigrid || vm.pfLBFGSPreconditioner == .coupledLDU {
                            Text("\(vm.pfLBFGSPreconditioner.rawValue) applies to 2D meshes — 1D uses exact O(N) banded Adaptive SPD")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Picker("Sweep", selection: $vm.pf1DSweepDirection) {
                        ForEach(OneDSweepDirection.allCases) { dir in
                            Text(dir.rawValue).tag(dir)
                        }
                    }
                    .pickerStyle(.menu)

                    pfAdaptiveAndDeltaMuReadout

                    HStack {
                        Text("L-BFGS history m")
                            .font(.callout)
                        Spacer()
                        Text("\(vm.pfLBFGSHistoryM)")
                            .font(.system(.callout, design: .monospaced))
                        Stepper("", value: $vm.pfLBFGSHistoryM, in: 5...60, step: 5)
                            .labelsHidden()
                    }

                    LabeledNumberRow(label: "Init noise α/w", value: $vm.pfLBFGSNoiseAmp)
                    HStack(spacing: 6) {
                        Text("Noise seed")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        TextField("seed", value: $vm.pfLBFGSNoiseSeed, formatter: POSIXFormatters.integer)
                            .font(.system(.caption, design: .monospaced))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 72)
                            .textFieldStyle(.roundedBorder)
                    }

                    LabeledNumberRow(label: "Precond grad tol", value: $vm.pfLBFGSGradTol)
                    lbfgsMaxItersRow
                } else if solverClass.is1DElasticLBFGS {
                    Text("Banded Hessian-Scaled C¹ Hermite L-BFGS · Quasi-static loading/unloading hysteresis sweeps")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if PhaseFieldLBFGSBackend.isWolfeBackendAvailable {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("L-BFGS Engine")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Picker("L-BFGS Engine", selection: $vm.pfLBFGSBackend) {
                                Text("Wolfe (MTM)").tag(PhaseFieldLBFGSBackend.wolfeMTM)
                                Text("Native").tag(PhaseFieldLBFGSBackend.nativeSwift)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .controlSize(.small)
                        }
                    }

                    Picker("Sweep", selection: $vm.oneDSweepDirection) {
                        ForEach(OneDSweepDirection.allCases) { dir in
                            Text(dir.rawValue).tag(dir)
                        }
                    }
                    .pickerStyle(.menu)

                    HStack {
                        Text("L-BFGS history m")
                            .font(.callout)
                        Spacer()
                        Text("\(vm.pfLBFGSHistoryM)")
                            .font(.system(.callout, design: .monospaced))
                        Stepper("", value: $vm.pfLBFGSHistoryM, in: 5...60, step: 5)
                            .labelsHidden()
                    }

                    LabeledNumberRow(label: "Init noise ε", value: $vm.oneDLBFGSNoiseAmp)
                    HStack(spacing: 6) {
                        Text("Noise seed")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        TextField("seed", value: $vm.pfLBFGSNoiseSeed, formatter: POSIXFormatters.integer)
                            .font(.system(.caption, design: .monospaced))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 72)
                            .textFieldStyle(.roundedBorder)
                    }

                    LabeledNumberRow(label: "Precond grad tol", value: $vm.oneDLBFGSGradTol)
                    lbfgsMaxItersRow
                } else if solverClass.isIrrevPDAS {
                    let meshDesc: String = {
                        if vm.isPhaseField1DMode { return "1D P1" }
                        let isBi = (vm.useElasticFoundation && vm.pfUseBilayerSubstrate)
                        if vm.pfPDASConicStability {
                            return isBi ? "5-DOF Bilayer Eigenmode Escape" : "Eigenmode Escape"
                        }
                        let isP1PDAS = !vm.pfUseOutOfPlane && (vm.pfGeometry.enabled ? vm.pfGeometry.elementTopology == .p1Tri : vm.pfElementTopology == .p1Tri)
                        return isBi ? "5-DOF Coupled Bilayer" : (isP1PDAS ? "3-DOF P1 Tri" : "3-DOF Q1")
                    }()
                    Text("Incremental AM + Exact Sparse PDAS · \(meshDesc)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    pfAdaptiveAndDeltaMuReadout
                } else {
                    Text("Unified Keller arclength · Exact Morse index")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Recursion Depth")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("", selection: $vm.maxDepth) {
                            Text("1 (Prim)").tag(1)
                            Text("2 (+Sec)").tag(2)
                            Text("3 (+Tert)").tag(3)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)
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

                    Toggle("Trace ±v on even modes", isOn: $vm.traceBothSignsEven)
                        .font(.caption)
                    Toggle("Trace ±v on secondary BPs", isOn: $vm.traceBothSignsSecondary)
                        .font(.caption)
                    Toggle("Auto-pin interior Goldstone modes", isOn: $vm.autoPinEvenInterior)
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
    }

    // MARK: - 5. Output & Diagnostics Tab Content

    @ViewBuilder
    private func outputTabContent(solverClass: SidebarSolverClassification) -> some View {
        SidebarCard(title: "Stability & Bifurcation Diagnostics", icon: "bolt.shield") {
            VStack(alignment: .leading, spacing: 8) {
                if solverClass.is2DPFMinimizer {
                    let isBilayer2D = (vm.useElasticFoundation && vm.pfUseBilayerSubstrate)
                    let estDOFs2D = vm.pfNx * vm.pfNy * ((isBilayer2D ? 5 : 3) + (vm.pfUseOutOfPlane ? 3 : 0))
                    Toggle("Monitor stability n₋ & κ (Cholesky-shift)", isOn: vm.pfUseOutOfPlane ? .constant(false) : $vm.pfLBFGSComputeStability)
                        .font(.caption)
                        .disabled(vm.pfUseOutOfPlane)
                        .help(vm.pfUseOutOfPlane
                            ? "Shifted-Cholesky stability monitoring is not yet implemented for 6/8-DOF FvK+MITC4 buckling models"
                            : (estDOFs2D <= 3600
                                ? "Evaluate shifted-Cholesky stability (n₋ & κ) at every load step for 3-DOF single-layer or 5-DOF bilayer models"
                                : "Evaluate MTM shifted-Cholesky stability (n₋ & κ) using adaptive stride + pre-jump retroactive checks (no DOF limit; cancel anytime with ⌘.)"))
                    if vm.pfUseOutOfPlane {
                        Text("Stability monitor n₋/κ disabled for 6/8-DOF FvK+MITC4 buckling")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if vm.pfLBFGSComputeStability && estDOFs2D > 3600 {
                        let autoStride = estDOFs2D <= 16_000 ? 3 : (estDOFs2D <= 60_000 ? 5 : 8)
                        Text("Adaptive monitor (~every \(autoStride) steps + saddle-node refinement + pre-jump retro)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Toggle("Eigenmode bifurcation escape (β⁽¹⁾)", isOn: vm.pfUseOutOfPlane ? .constant(false) : $vm.pfLBFGSAlgorithm3Escape)
                        .font(.caption)
                        .disabled(vm.pfUseOutOfPlane)
                        .help("Check reduced-Hessian incremental stability (n₋) at each step; if unstable, run bound-constrained 1D line search h_opt along lowest eigenmode β⁽¹⁾ and re-solve until stable (León Baldelli & Maurini 2021, Algorithms 2+3; no DOF cap; cancel anytime with ⌘.).")
                } else if solverClass.is2DPDAS {
                    Toggle("Eigenmode bifurcation escape (β⁽¹⁾)", isOn: $vm.pfPDASConicStability)
                        .font(.caption)
                        .help("Check reduced-Hessian incremental stability on inactive set Nᵢ at every load step; if unstable, run bound-constrained 1D energy line search h_opt along lowest eigenmode β⁽¹⁾ and re-solve until stable (León Baldelli & Maurini 2021, Algorithms 2+3).")
                    Toggle("Compute generalized κ_H¹ (slower)", isOn: $vm.computeH1)
                        .font(.caption)
                } else if solverClass.is1DPFLBFGS {
                    Toggle("Compute exact Morse n₋", isOn: $vm.pfLBFGSComputeStability)
                        .font(.caption)
                        .disabled(vm.pf1DRequiresLBFGS)
                } else if solverClass.is1DPDAS {
                    Toggle("Compute generalized κ_H¹ (slower)", isOn: $vm.computeH1)
                        .font(.caption)
                } else if solverClass.is1DElasticLBFGS {
                    Toggle("Compute exact Morse n₋ & κ", isOn: $vm.pfLBFGSComputeStability)
                        .font(.caption)
                } else {
                    Toggle("Compute generalized κ_H¹ (slower)", isOn: $vm.computeH1)
                        .font(.caption)
                    Text("Exact Morse index n₋ and fold/BP detection run automatically.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        if solverClass.isMinimizer || solverClass.isIrrevPDAS {
            SidebarCard(title: "Live Preview & Recording", icon: "film") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Live inner-step preview", isOn: $vm.pfLiveInnerPreview)
                        .font(.caption)
                        .help(solverClass.isIrrevPDAS
                            ? "Stream evolving phase-field states live during \(vm.isPhaseField1DMode ? "1D PDAS" : "inner Alternating Minimization") iterations"
                            : (solverClass.is2DPFNewtonTR
                                ? "Stream evolving phase-field states and load curves live during outer Newton-TR iterations"
                                : "Stream evolving phase-field states and load curves live during inner L-BFGS minimization iterations"))

                    if !solverClass.is1DPDAS {
                        Toggle("Record inner minimization steps", isOn: $vm.pfRecordInnerSteps)
                            .font(.caption)
                            .help(solverClass.isIrrevPDAS
                                ? "Store inner AM/PDAS convergence logs and snapshot frames for playback & CSV/PNG export"
                                : (solverClass.is2DPFNewtonTR
                                    ? "Store outer Newton-TR convergence history and snapshot frames for playback & CSV/PNG export"
                                    : "Store inner L-BFGS convergence history and snapshot frames for playback & CSV/PNG export"))

                        if vm.pfRecordInnerSteps {
                            HStack {
                                Text("Frame stride")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("every \(vm.pfInnerFrameStride) iters")
                                    .font(.system(.caption, design: .monospaced))
                                Stepper("", value: $vm.pfInnerFrameStride, in: 1...50)
                                    .labelsHidden()
                            }
                        }
                    }

                    if solverClass.is2DPFMinimizer && vm.pfUseGPUAcceleration && (vm.pfLiveInnerPreview || vm.pfRecordInnerSteps) {
                        Text("Inner preview/recording runs on multi-core CPU.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }

        if vm.isPhaseField2DMode || vm.isPhaseField1DMode || sweepCoordinator != nil {
            SidebarCard(title: "Post-Processing & Studios", icon: "chart.xyaxis.line") {
                VStack(alignment: .leading, spacing: 8) {
                    if vm.isPhaseField2DMode {
                        LabeledNumberRow(label: "XRD intact α_th", value: $vm.pfIntactAlphaThreshold)
                            .help("Damage threshold α < α_th defining the undamaged metal region for XRD-style intact-film stress statistics ⟨σ₁₁⟩, ⟨σ₂₂⟩, ⟨σ_vM⟩, their spatial Std/Var, and intact area fraction f_intact.")
                    }

                    if let sweep = sweepCoordinator {
                        Button {
                            if !sweep.hasInitialized && !sweep.isLoadingStudy {
                                sweep.captureFromStudio(vm, resetStudy: true)
                            }
                            openWindow(id: "sweep-pipeline")
                        } label: {
                            HStack {
                                Label("Parameter Sweep Pipeline…", systemImage: "square.stack.3d.down.right")
                                    .lineLimit(1)
                                Spacer()
                                Text("⌥⌘P")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if vm.isPhaseField2DMode || vm.isPhaseField1DMode {
                        let disableStabilityStudio = vm.isPhaseField2DMode && vm.pfUseOutOfPlane
                        Button {
                            openWindow(id: "stability-studio")
                        } label: {
                            HStack {
                                Label("Spectral Stability Studio…", systemImage: "bolt.shield")
                                    .lineLimit(1)
                                Spacer()
                                Text("⌥⌘K")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(disableStabilityStudio)
                        .help(disableStabilityStudio
                            ? "Spectral Stability Studio is not yet supported for 6/8-DOF FvK+MITC4 buckling models."
                            : "Open Spectral Stability Studio (⌥⌘K) to inspect multi-mode eigenpairs, cone stability λ₊(μ), spectrum vs. μ, and energy slices.")
                    }
                }
            }
        }
    }

    private var tronMaxNewtonItersRow: some View {
        HStack(spacing: 6) {
            Text("Max Newton iters / step")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer()
            TextField("iters", value: $vm.pfTRONMaxNewtonIters, formatter: POSIXFormatters.integer)
                .font(.system(.caption, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .frame(width: 64)
                .textFieldStyle(.roundedBorder)
            Stepper(
                "",
                value: $vm.pfTRONMaxNewtonIters,
                in: SimulationModelConfig.minTRONMaxNewtonIters...SimulationModelConfig.maxTRONMaxNewtonIters,
                step: 20
            )
            .labelsHidden()
        }
        .help("Maximum accepted outer Newton iterations per load step in TRON mode (range 10–2000, default 120). Cancel anytime with ⌘.")
    }

    private var tronMaxCGItersRow: some View {
        HStack(spacing: 6) {
            Text("Max CG iters / Newton")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer()
            TextField("cg", value: $vm.pfTRONMaxCGIters, formatter: POSIXFormatters.integer)
                .font(.system(.caption, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .frame(width: 64)
                .textFieldStyle(.roundedBorder)
            Stepper(
                "",
                value: $vm.pfTRONMaxCGIters,
                in: SimulationModelConfig.minTRONMaxCGIters...SimulationModelConfig.maxTRONMaxCGIters,
                step: 10
            )
            .labelsHidden()
        }
        .help("Maximum preconditioned Steihaug–Toint CG iterations per Newton step in TRON mode (range 10–500, default 80).")
    }

    private var lbfgsMaxItersRow: some View {
        HStack(spacing: 6) {
            Text("Max iters / step")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            TextField("iters", value: $vm.pfLBFGSMaxItersPerStep, formatter: POSIXFormatters.integer)
                .font(.system(.caption, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .frame(width: 78)
                .textFieldStyle(.roundedBorder)
            Stepper(
                "",
                value: $vm.pfLBFGSMaxItersPerStep,
                in: SimulationModelConfig.minLBFGSMaxItersPerStep...SimulationModelConfig.maxLBFGSMaxItersPerStep,
                step: 2000
            )
            .labelsHidden()
        }
        .help("Total L-BFGS iteration budget per load step (range 200–200000, default 10000). Increase when large-mesh snap-through steps hit UNCONV before reaching Precond grad tol. Cancel anytime with ⌘.")
    }

    @ViewBuilder
    private var pfAdaptiveAndDeltaMuReadout: some View {
        if vm.isPhaseField2DMode {
            Toggle("Adaptive Δμ load stepping", isOn: $vm.pfAdaptiveLoadStepping)
                .font(.caption)
                .help("Automatically grow Δμ during smooth elastic ramps and cut back & retry cleanly on crack nucleation or convergence difficulty (always enabled around unstable jumps).")
        }

        let safeSteps = max(4, min(5000, vm.pfLBFGSLoadSteps))
        let allowNegativeMu = (vm.isPhaseField1DMode && vm.effectivePF1DSolverMode == .quasiStaticLBFGS)
            || (vm.isPhaseField2DMode && vm.pfUseOutOfPlane)
        let lo = allowNegativeMu ? min(vm.muMin, vm.muMax) : max(0.0, min(vm.muMin, vm.muMax))
        let hi = max(lo + 1e-3, max(vm.muMin, vm.muMax))
        let isCyclic1D = vm.isPhaseField1DMode && vm.effectivePF1DSolverMode == .quasiStaticLBFGS && vm.pf1DSweepDirection == .cyclic
        let effIncrements = isCyclic1D ? max(2, safeSteps / 2) : safeSteps
        let dEps = (hi - lo) / Double(effIncrements)
        let dMin = max(1e-6 * (hi - lo), dEps / 32.0)
        let dMax = max(dEps, min(0.10 * (hi - lo), dEps * 4.0))
        Text(isCyclic1D
            ? posixFormat("Δε̄ = %.4g per leg (%d steps cyclic)", dEps, 2 * effIncrements)
            : (vm.isPhaseField2DMode && vm.pfAdaptiveLoadStepping
                ? posixFormat("Δε̄₀ = %.4g (adaptive ∈ [%.3g, %.3g])", dEps, dMin, dMax)
                : posixFormat("Δε̄ = %.4g per step (%d uniform increments)", dEps, safeSteps)))
            .font(.system(size: 9.5, design: .monospaced))
            .foregroundStyle(.secondary)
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

    private func applyCustom2DExample(_ formula: String, params: [(String, Double)] = []) {
        vm.customFormula2D = formula
        for (pName, pVal) in params {
            if let idx = vm.customParameters2D.firstIndex(where: { $0.name.trimmingCharacters(in: .whitespaces) == pName }) {
                vm.customParameters2D[idx].name = pName
                vm.customParameters2D[idx].value = pVal
            } else {
                vm.customParameters2D.append(NamedParameterItem(name: pName, value: pVal))
            }
        }
        vm.noteUserConfigEdit()
        vm.syncScanWindowTo2DPotential()
        vm.refreshPotentialPreview()
    }
}

/// Isolated quick-run configuration dock above `RunFooterBar`.
/// Never reads 25 Hz solver progress (`progressFraction`, `statusText`, `isSolving`, `isExporting`).
private struct SidebarQuickRunControls: View {
    @Bindable var vm: StudioViewModel

    private func activeSummaryBadge() -> String {
        if vm.isPhaseField2DMode {
            let law = vm.pfDamageLaw.overridesDissipation
                ? vm.pfDamageLaw.shortBadge
                : (vm.pfKind == .at1 ? "AT1" : "AT2")
            let isP1 = !vm.pfUseOutOfPlane && (vm.pfGeometry.enabled ? vm.pfGeometry.elementTopology == .p1Tri : vm.pfElementTopology == .p1Tri)
            let meshKind = vm.pfUseOutOfPlane ? "MITC4" : (isP1 ? "P1 Tri" : "Q1")
            let gpuTag: String = {
                guard (vm.pfSolverMode == .quasiStaticLBFGS || vm.pfSolverMode == .newtonTR), vm.pfUseGPUAcceleration, MetalComputeSupport.isAvailable else {
                    return ""
                }
                return " · GPU"
            }()
            return "\(law) · \(meshKind) \(vm.pfNx)×\(vm.pfNy)\(gpuTag)"
        } else if vm.is2DMode {
            return "2D Scalar · \(vm.nx2D)×\(vm.ny2D)"
        } else if vm.isPhaseField1DMode {
            let law = vm.pf1DDamageLaw.overridesDissipation
                ? vm.pf1DDamageLaw.shortBadge
                : (vm.pf1DKind == .at1 ? "AT1" : "AT2")
            return "1D PF · \(law) · Nₑ=\(vm.pf1DNe)"
        } else {
            let tag = (vm.formulation == .eulerian) ? "1D Eul" : "1D Lag"
            return "\(tag) · Nₑ=\(vm.ne)"
        }
    }

    var body: some View {
        let solverClass = SidebarSolverClassification(vm: vm)
        let meshDiag = SidebarMeshDiagnostics(vm: vm)

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(activeSummaryBadge())
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if vm.formulaError != nil {
                    Button {
                        NSApp?.keyWindow?.makeFirstResponder(nil)
                        vm.sidebarTab = .physics
                    } label: {
                        Label("Error", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.16), in: Capsule())
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                } else if meshDiag.hasMeshWarning {
                    Button {
                        NSApp?.keyWindow?.makeFirstResponder(nil)
                        vm.sidebarTab = .mesh
                    } label: {
                        Label("Warn", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }
            }

            HStack(spacing: 5) {
                Text("μ bounds")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                TextField("min", value: $vm.muMin, formatter: POSIXFormatters.decimal)
                    .font(.system(.caption, design: .monospaced))
                    .controlSize(.small)
                    .textFieldStyle(.roundedBorder)
                Text("–")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("max", value: $vm.muMax, formatter: POSIXFormatters.decimal)
                    .font(.system(.caption, design: .monospaced))
                    .controlSize(.small)
                    .textFieldStyle(.roundedBorder)
            }

            if solverClass.is2DPFMinimizer || solverClass.is1DPFLBFGS || solverClass.isIrrevPDAS {
                HStack(spacing: 5) {
                    Text("Load steps")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    if vm.isPhaseField2DMode && vm.pfAdaptiveLoadStepping {
                        Text("Adap")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.16), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                            .fixedSize()
                    }
                    Spacer(minLength: 4)
                    TextField("", value: $vm.pfLBFGSLoadSteps, formatter: POSIXFormatters.integer)
                        .font(.system(.caption, design: .monospaced))
                        .controlSize(.small)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 58)
                        .textFieldStyle(.roundedBorder)
                    Stepper("", value: $vm.pfLBFGSLoadSteps, in: 4...5000, step: 10)
                        .labelsHidden()
                        .controlSize(.small)
                }
            } else if solverClass.is1DElasticLBFGS {
                HStack(spacing: 5) {
                    Text("Load steps")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    Spacer(minLength: 4)
                    TextField("", value: $vm.oneDLBFGSLoadSteps, formatter: POSIXFormatters.integer)
                        .font(.system(.caption, design: .monospaced))
                        .controlSize(.small)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 58)
                        .textFieldStyle(.roundedBorder)
                    Stepper("", value: $vm.oneDLBFGSLoadSteps, in: 10...2000, step: 10)
                        .labelsHidden()
                        .controlSize(.small)
                }
            } else {
                HStack(spacing: 5) {
                    Text("BP scan")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    TextField("min", value: $vm.muScanMin, formatter: POSIXFormatters.decimal)
                        .font(.system(.caption, design: .monospaced))
                        .controlSize(.small)
                        .textFieldStyle(.roundedBorder)
                    Text("–")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("max", value: $vm.muScanMax, formatter: POSIXFormatters.decimal)
                        .font(.system(.caption, design: .monospaced))
                        .controlSize(.small)
                        .textFieldStyle(.roundedBorder)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(.ultraThinMaterial)
    }
}

/// Isolated footer view so 25 Hz solver progress updates never invalidate the sidebar forms.
private struct RunFooterBar: View {
    let vm: StudioViewModel

    var body: some View {
        let solverClass = SidebarSolverClassification(vm: vm)

        VStack(alignment: .leading, spacing: 6) {
            if vm.isSolving {
                ProgressView(value: vm.progressFraction)
                    .progressViewStyle(.linear)
            }
            HStack(spacing: 8) {
                Button {
                    if vm.isSolving {
                        vm.cancelSolve()
                    } else {
                        NSApp?.keyWindow?.makeFirstResponder(nil)
                        vm.runContinuation()
                    }
                } label: {
                    HStack {
                        Image(systemName: vm.isSolving ? "stop.fill" : "play.fill")
                        let runLabel: String = {
                            if solverClass.is2DPFNewtonTR {
                                return "Run Quasi-Static Newton-TR"
                            } else if solverClass.isLBFGS {
                                return "Run Quasi-Static L-BFGS"
                            } else if solverClass.is2DPDAS {
                                return solverClass.isReversibleBilayerPDAS ? "Run Quasi-Static PDAS" : "Run Irreversible PDAS"
                            } else if solverClass.is1DPDAS {
                                return "Run Irreversible PDAS"
                            } else {
                                return "Run Continuation"
                            }
                        }()
                        Text(vm.isSolving ? "Cancel" : runLabel)
                            .fontWeight(.semibold)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                }
                .buttonStyle(.borderedProminent)
                .tint(vm.isSolving ? .red : .accentColor)
                .disabled((vm.formulaError != nil || vm.isExporting) && !vm.isSolving)
            }
            Text(vm.statusText)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            #if VARCONT_DIRECT_LICENSING
            DirectLicenseFooterRow(vm: vm)
            #endif
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 10)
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

/// Compact 2D spinodal / ellipticity map in (gx, gy) space with loading ray θ.
private struct SpinodalMiniMap2DView: View {
    let data: SpinodalMap2DData

    var body: some View {
        Canvas { ctx, size in
            let n = data.gridN
            guard n >= 2, data.minEllipticity.count == n * n else { return }

            let padL: CGFloat = 18
            let padB: CGFloat = 14
            let padT: CGFloat = 16
            let padR: CGFloat = 8
            let plotW = max(20, size.width - padL - padR)
            let plotH = max(20, size.height - padT - padB)
            let plotRect = CGRect(x: padL, y: padT, width: plotW, height: plotH)

            let cellW = plotW / CGFloat(n)
            let cellH = plotH / CGFloat(n)
            for iy in 0..<n {
                for ix in 0..<n {
                    let v = data.minEllipticity[iy * n + ix]
                    guard v.isFinite else { continue }
                    let col: Color
                    if v < 0.0 {
                        let intensity = min(1.0, max(0.18, -v / 1.5))
                        col = Color.orange.opacity(0.25 + 0.55 * intensity)
                    } else {
                        let intensity = min(1.0, v / 3.0)
                        col = Color.teal.opacity(0.06 + 0.16 * intensity)
                    }
                    let rx = plotRect.minX + CGFloat(ix) * cellW
                    let ry = plotRect.maxY - CGFloat(iy + 1) * cellH
                    ctx.fill(Path(CGRect(x: rx, y: ry, width: cellW + 0.5, height: cellH + 0.5)), with: .color(col))
                }
            }

            // Cross axes gx=0, gy=0
            let span = max(1e-9, data.gMax - data.gMin)
            let ox = plotRect.minX + CGFloat((0.0 - data.gMin) / span) * plotW
            let oy = plotRect.maxY - CGFloat((0.0 - data.gMin) / span) * plotH
            var axes = Path()
            axes.move(to: CGPoint(x: plotRect.minX, y: oy))
            axes.addLine(to: CGPoint(x: plotRect.maxX, y: oy))
            axes.move(to: CGPoint(x: ox, y: plotRect.minY))
            axes.addLine(to: CGPoint(x: ox, y: plotRect.maxY))
            ctx.stroke(axes, with: .color(Color.primary.opacity(0.22)), style: StrokeStyle(lineWidth: 0.7, dash: [2, 2]))

            // Loading direction ray in data-space (gx, gy) = r * (cos θ, sin θ)
            let ct = cos(data.thetaRad)
            let st = sin(data.thetaRad)
            var ray = Path()
            ray.move(to: CGPoint(x: ox, y: oy))
            ray.addLine(to: CGPoint(x: ox + CGFloat(ct) * 0.45 * plotW, y: oy - CGFloat(st) * 0.45 * plotH))
            ctx.stroke(ray, with: .color(.blue), lineWidth: 1.8)

            ctx.stroke(Path(plotRect), with: .color(Color.primary.opacity(0.20)), lineWidth: 0.8)
            ctx.draw(Text("λ_min(∇²f)<0 spinodal").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.orange), at: CGPoint(x: padL, y: 8), anchor: .leading)
            ctx.draw(Text("ray θ").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.blue), at: CGPoint(x: size.width - padR, y: 8), anchor: .trailing)
            ctx.draw(Text("gx ∈ [-2,2]").font(.system(size: 8, design: .monospaced)).foregroundStyle(.secondary), at: CGPoint(x: plotRect.midX, y: size.height - 6))
            ctx.draw(Text("gy").font(.system(size: 8, design: .monospaced)).foregroundStyle(.secondary), at: CGPoint(x: 9, y: plotRect.midY))
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

/// Compact 2D wavevector-space growth-rate map `sigma(qx, qy) = -S(q)` (Degeiter & Salman Fig. 3):
/// red = growing (`sigma > 0`), blue = decaying (`sigma < 0`), white contour at `sigma = 0`,
/// gold crosshairs on fastest-growing peak spots.
private struct PhaseFieldGrowthRateMiniMapView: View {
    let data: PhaseFieldGrowthRateMap2D

    var body: some View {
        let biHdr = data.isBilayer ? (data.substrateYielded ? " · 5-DOF J₂" : " · 5-DOF") : ""
        let header: String = {
            if !data.hasFiniteWavelength {
                return "σ(q) > 0 · Type-II (q→0)" + biHdr
            } else if data.isOriented {
                return "σ(q) > 0 · \(data.peakSpots.count) spots" + biHdr
            } else {
                return "σ(q) > 0 · isotropic ring" + biHdr
            }
        }()
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Text(header)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.red)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                Text(posixFormat("±%.3g", data.qMax))
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .padding(.leading, 18)
            .padding(.trailing, 8)
            .padding(.top, 3)

            Canvas { ctx, size in
                let n = data.gridN
                guard n >= 2, data.sigmaGrid.count == n * n else { return }

                let padL: CGFloat = 18
                let padB: CGFloat = 14
                let padT: CGFloat = 2
                let padR: CGFloat = 8
                let plotW = max(20, size.width - padL - padR)
                let plotH = max(20, size.height - padT - padB)
                let side = min(plotW, plotH)
                let plotRect = CGRect(
                    x: padL + 0.5 * (plotW - side),
                    y: padT + 0.5 * (plotH - side),
                    width: side,
                    height: side
                )

                let maxPos = max(1e-30, data.maxGrowthRate.isFinite ? data.maxGrowthRate : 1.0)
                var maxNeg = 1e-30
                for v in data.sigmaGrid where v.isFinite && v < 0.0 {
                    if -v > maxNeg { maxNeg = -v }
                }
                let logNegScale = log1p(maxNeg / maxPos)

                let cell = side / CGFloat(n)
                for iy in 0..<n {
                    for ix in 0..<n {
                        let v = data.sigmaGrid[iy * n + ix]
                        guard v.isFinite else { continue }
                        let col: Color
                        if v > 0.0 {
                            let t = min(1.0, max(0.0, v / maxPos))
                            col = Color(red: 0.72 + 0.24 * t, green: 0.22 * (1.0 - t), blue: 0.14 * (1.0 - t))
                        } else {
                            let t = min(1.0, max(0.0, log1p(-v / maxPos) / max(1e-6, logNegScale)))
                            col = Color(red: 0.12 + 0.16 * (1.0 - t), green: 0.24 + 0.26 * (1.0 - t), blue: 0.42 + 0.34 * (1.0 - t))
                        }
                        let rx = plotRect.minX + CGFloat(ix) * cell
                        let ry = plotRect.maxY - CGFloat(iy + 1) * cell
                        ctx.fill(Path(CGRect(x: rx, y: ry, width: cell + 0.6, height: cell + 0.6)), with: .color(col))

                        // Subtle zero-level contour highlight where sigma changes sign
                        if v > 0.0 && ix > 0 && ix + 1 < n && iy > 0 && iy + 1 < n {
                            let n0 = data.sigmaGrid[iy * n + (ix - 1)]
                            let n1 = data.sigmaGrid[iy * n + (ix + 1)]
                            let n2 = data.sigmaGrid[(iy - 1) * n + ix]
                            let n3 = data.sigmaGrid[(iy + 1) * n + ix]
                            if n0 <= 0.0 || n1 <= 0.0 || n2 <= 0.0 || n3 <= 0.0 {
                                ctx.fill(Path(CGRect(x: rx, y: ry, width: cell + 0.4, height: cell + 0.4)), with: .color(Color.white.opacity(0.65)))
                            }
                        }
                    }
                }

                // Axes, isotropic peak ring, and peak spot crosshairs strictly clipped to plotRect
                let ox = plotRect.midX
                let oy = plotRect.midY
                ctx.drawLayer { layerCtx in
                    layerCtx.clip(to: Path(plotRect))
                    var axes = Path()
                    axes.move(to: CGPoint(x: plotRect.minX, y: oy))
                    axes.addLine(to: CGPoint(x: plotRect.maxX, y: oy))
                    axes.move(to: CGPoint(x: ox, y: plotRect.minY))
                    axes.addLine(to: CGPoint(x: ox, y: plotRect.maxY))
                    layerCtx.stroke(axes, with: .color(Color.white.opacity(0.28)), style: StrokeStyle(lineWidth: 0.6, dash: [2, 2]))

                    if data.qMax > 1e-9 {
                        if !data.isOriented && data.hasFiniteWavelength && data.qGrowth > 1e-9 {
                            let ringR = CGFloat(data.qGrowth / data.qMax) * (0.5 * side)
                            let ringRect = CGRect(x: ox - ringR, y: oy - ringR, width: 2.0 * ringR, height: 2.0 * ringR)
                            layerCtx.stroke(Path(ellipseIn: ringRect), with: .color(Color.yellow.opacity(0.9)), style: StrokeStyle(lineWidth: 1.1, dash: [3, 2]))
                        }
                        for spot in data.peakSpots {
                            let sx = ox + CGFloat(spot.qx / data.qMax) * (0.5 * side)
                            let sy = oy - CGFloat(spot.qy / data.qMax) * (0.5 * side)
                            let r: CGFloat = 3.2
                            var cross = Path()
                            cross.addEllipse(in: CGRect(x: sx - r, y: sy - r, width: 2 * r, height: 2 * r))
                            layerCtx.stroke(cross, with: .color(Color.yellow.opacity(0.95)), lineWidth: 1.2)
                        }
                    }
                }

                ctx.stroke(Path(plotRect), with: .color(Color.primary.opacity(0.22)), lineWidth: 0.8)
                ctx.draw(Text("qx").font(.system(size: 8, design: .monospaced)).foregroundStyle(.secondary), at: CGPoint(x: plotRect.midX, y: plotRect.maxY + 7))
                ctx.draw(Text("qy").font(.system(size: 8, design: .monospaced)).foregroundStyle(.secondary), at: CGPoint(x: max(12, plotRect.minX - 4), y: plotRect.midY), anchor: .trailing)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

/// Live formula readout showing the exact 1D/2D variational energy functional being minimized.
struct EnergyFunctionalFormulaCard: View {
    let formulation: FormulationKind
    let useElasticFoundation: Bool
    let cSym: Double
    let eulerianParam: EulerianParameterKind
    var transverseBC2D: TransverseBC2D = .natural
    var loadingThetaDeg2D: Double = 0.0
    var pfKind: PhaseFieldModelKind = .at2
    var damageLawConfig: PhaseFieldDamageLawConfig = .standardQuadratic
    var damageLawCw: Double? = nil
    var pfSplit: ElasticEnergySplit = .isotropic
    var pfIrreversible: Bool = false
    var pfBCX: EdgeBC2D = .dirichlet
    var pfBCY: EdgeBC2D = .natural
    var pfUseOutOfPlane: Bool = false
    var pfUseBilayerSubstrate: Bool = false
    var pf1DSplit: PhaseField1DSplitKind = .isotropic
    var pf1DBC: EdgeBC1D = .dirichlet
    var pf1DSubstrateMode: SubstrateMode1D = .none

    private func base(_ s: String) -> Text {
        Text(s).font(.system(size: 11, weight: .medium, design: .serif))
    }
    private func sub(_ s: String) -> Text {
        Text(s).font(.system(size: 7.5, weight: .medium, design: .serif)).baselineOffset(-2.5)
    }
    private func sup(_ s: String) -> Text {
        Text(s).font(.system(size: 7.5, weight: .medium, design: .serif)).baselineOffset(4.0)
    }

    private func dissipationTermAndCwLabel() -> (wTerm: Text, cwLabel: String) {
        switch damageLawConfig.kind {
        case .wuPFCZM:
            return (base("(2α−α") + sup("2") + base(")/ℓ"), "π")
        case .lorentzHuDolbow:
            return (base("α/ℓ"), "8/3")
        case .custom where damageLawConfig.customWMode == .wuQuadratic:
            return (base("(2α−α") + sup("2") + base(")/ℓ"), "π")
        case .custom where damageLawConfig.customWMode == .customFormula:
            let cwStr = damageLawCw.map { posixFormat("%.4g", $0) } ?? "c_w"
            return (base("w(α)/ℓ"), cwStr)
        default:
            let wTerm = (pfKind == .at2) ? (base("α") + sup("2") + base("/ℓ")) : base("α/ℓ")
            let cwLabel = (pfKind == .at2) ? "2" : "8/3"
            return (wTerm, cwLabel)
        }
    }

    private func damageBadgeLabel() -> String {
        if damageLawConfig.overridesDissipation {
            return damageLawConfig.shortBadge
        }
        let baseTag = (pfKind == .at1) ? "AT1" : "AT2"
        if damageLawConfig.kind == .standardQuadratic {
            return baseTag
        }
        return "\(baseTag) · \(damageLawConfig.shortBadge)"
    }

    private var equationText: Text {
        switch formulation {
        case .lagrangian:
            let core = base("E[u] = ∫") + sub("0") + sup("1")
                + base(" [ f(u') + ½ λ") + sub("1") + sup("2") + base("(u'')") + sup("2")
            if useElasticFoundation {
                return core + base(" + ½ λ") + sub("2") + sup("−2") + base("w") + sup("2") + base(" ] dX")
            } else {
                return core + base(" ] dX")
            }
        case .lagrangian2D:
            let core = base("E[u] = (L") + sub("x") + base("L") + sub("y") + base(")") + sup("−1")
                + base("∫") + sub("Ω")
                + base(" [ f(∇u) + ½ λ") + sub("1") + sup("2") + base("|∇") + sup("2") + base("u|") + sup("2")
            if useElasticFoundation {
                return core + base(" + ½ λ") + sub("2") + sup("−2") + base("w") + sup("2") + base(" ] dX")
            } else {
                return core + base(" ] dX")
            }
        case .phaseField2D:
            let (wTerm, cwLabel) = dissipationTermAndCwLabel()
            let lhs: Text = (useElasticFoundation && pfUseBilayerSubstrate)
                ? (base("E[w") + sub("f") + base(",α,w") + sub("s") + base("]"))
                : base("E[u,α]")
            var core = lhs + base(" = |Ω|") + sup("−1") + base("∫") + sub("Ω")
                + base(" [ g(α)ψ") + sup("+") + base("(ε) + ψ") + sup("−") + base("(ε) + (G") + sub("c") + base("/\(cwLabel))(")
                + wTerm + base(" + ℓ|∇α|") + sup("2") + base(")")
            if useElasticFoundation {
                if pfUseBilayerSubstrate {
                    core = core + base(" + Φ") + sub("int") + base("(w") + sub("f") + base("−w") + sub("s") + base(") + η") + sub("h") + base("ψ") + sub("s") + base("(ε") + sub("s") + base(")")
                } else {
                    core = core + base(" + ½ λ") + sub("2") + sup("−2") + base("|w|") + sup("2")
                }
            }
            if pfUseOutOfPlane {
                core = core + base(" + Ψ") + sub("bend,MITC4") + base("(w") + sub("z") + base(",θ) + Φ") + sub("⊥") + base("(w") + sub("z") + base(")")
            }
            return core + base(" ] dX")
        case .phaseField1D:
            let (wTerm, cwLabel) = dissipationTermAndCwLabel()
            let elasticTerm: Text = (pf1DSplit == .isotropic)
                ? (base(" [ ½ g(α) E ε") + sup("2"))
                : (base(" [ g(α)ψ") + sup("+") + base("(ε) + ψ") + sup("−") + base("(ε)"))
            var core = base("E[w,α] = L") + sup("−1") + base("∫") + sub("0") + sup("L")
                + elasticTerm
                + base(" + (G") + sub("c") + base("/\(cwLabel))(")
                + wTerm + base(" + ℓ|α'|") + sup("2") + base(")")
            switch pf1DSubstrateMode {
            case .none:
                break
            case .stiffWinkler:
                core = core + base(" + φ") + sub("int") + base("(w") + sub("f") + base(")")
            case .deformableContinuum:
                core = core + base(" + φ") + sub("int") + base("(w") + sub("f") + base("−w") + sub("s") + base(") + η") + sub("h") + base("ψ") + sub("s") + base("(ε") + sub("s") + base(")")
            }
            return core + base(" ] dX")
        case .eulerian:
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
        switch formulation {
        case .lagrangian:
            return "u(0)=−ε̄/2, u(1)=+ε̄/2 · ε=u' · σ=dE/dε̄"
        case .lagrangian2D:
            let th = posixFormat("%.0f°", loadingThetaDeg2D)
            return "X₁: hard w=0 · X₂: \(transverseBC2D.rawValue) · γ̄=(cos \(th), sin \(th)) · σ=dE/dγ̄"
        case .phaseField2D:
            let irrev = pfIrreversible ? "Irrev (α̇≥0)" : "Reversible"
            let biTag = (useElasticFoundation && pfUseBilayerSubstrate) ? " · Bilayer 5-DOF" : ""
            let oopTag = pfUseOutOfPlane ? " · FvK+MITC4" : ""
            return "\(damageBadgeLabel()) · \(pfSplit.rawValue) · \(irrev) · \(pfBCX.rawValue)×\(pfBCY.rawValue)\(biTag)\(oopTag)"
        case .phaseField1D:
            let irrev = pfIrreversible ? "Irrev (α̇≥0)" : "Reversible"
            let splitLabel = (pf1DSplit == .isotropic) ? "No Split" : "Tension Split"
            let subLabel: String = {
                switch pf1DSubstrateMode {
                case .none: return "Freestanding"
                case .stiffWinkler: return "Stiff Sub."
                case .deformableContinuum: return "Deformable Sub."
                }
            }()
            return "\(damageBadgeLabel()) · \(splitLabel) · \(irrev) · \(pf1DBC.rawValue) · \(subLabel)"
        case .eulerian:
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
