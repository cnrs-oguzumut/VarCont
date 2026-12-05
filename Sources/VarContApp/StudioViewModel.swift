import Foundation
import SwiftUI
import AppKit
import Observation
import VarContCore

/// Lightweight, isolated hover/selection state so 120 fps mouse scrubbing over plots
/// only invalidates the crosshair overlay and spatial profile inspector — NEVER the sidebar or tree.
@Observable
@MainActor
public final class HoverInspectionState {
    public struct Target: Equatable, Sendable {
        public let branchID: UUID? // nil means trivial branch
        public let branchLabel: String
        public let pointIndex: Int
        public let point: BranchPoint
        public let colorIndex: Int

        public static func == (lhs: Target, rhs: Target) -> Bool {
            lhs.branchID == rhs.branchID && lhs.pointIndex == rhs.pointIndex && lhs.point.id == rhs.point.id
        }
    }

    public var hovered: Target? = nil
    public var pinned: Target? = nil

    public var active: Target? {
        hovered ?? pinned
    }
}

public enum PotentialSelection: String, CaseIterable, Identifiable, Sendable {
    case st21 = "ST21 Softening"
    case buriedATWReduced = "Buried ATW (Reduced)"
    case buriedATWOriginal = "Buried ATW (Original)"
    case smooth2Well = "Smooth 2-Well"
    case st21Eulerian = "ST21 Eulerian f(η−1)"
    case custom = "Custom Formula"

    public var id: String { rawValue }

    public static func compatible(with formulation: FormulationKind) -> [PotentialSelection] {
        switch formulation {
        case .lagrangian, .lagrangian2D, .phaseField2D, .phaseField1D:
            return [.st21, .custom]
        case .eulerian:
            return [.buriedATWReduced, .buriedATWOriginal, .st21Eulerian, .smooth2Well, .custom]
        }
    }
}

public enum DiagramLayoutMode: String, CaseIterable, Identifiable, Sendable {
    case single = "1×1"
    case dual = "1×2"
    case quad = "2×2"

    public var id: String { rawValue }
    public var panelCount: Int {
        switch self {
        case .single: return 1
        case .dual: return 2
        case .quad: return 4
        }
    }
}

public struct NamedParameterItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var value: Double

    public init(id: UUID = UUID(), name: String, value: Double) {
        self.id = id
        self.name = name
        self.value = value
    }
}

public struct PanelConfig: Identifiable, Equatable, Sendable {
    public let id: Int
    public var xMeasure: BifurcationMeasure
    public var yMeasure: BifurcationMeasure
    public var xZoom: ClosedRange<Double>? = nil
    public var yZoom: ClosedRange<Double>? = nil
}

/// Top-level spatial dimension selector (Row 1 of the sidebar header).
public enum SpatialDimensionMode: String, CaseIterable, Identifiable, Sendable {
    case oneD = "1D"
    case twoD = "2D"

    public var id: String { rawValue }
}

/// Second-level model family selector (Row 2 of the sidebar header, adapts to `SpatialDimensionMode`).
public enum ModelFamilyMode: String, CaseIterable, Identifiable, Sendable {
    case elastic = "Elastic"
    case phaseField = "Phase-Field"

    public var id: String { rawValue }

    public func label(for dim: SpatialDimensionMode) -> String {
        switch (dim, self) {
        case (.oneD, .elastic): return "Elastic"
        case (.oneD, .phaseField): return "Phase-Field"
        case (.twoD, .elastic): return "Scalar"
        case (.twoD, .phaseField): return "Phase-Field"
        }
    }
}

/// Selectable 1D Phase-Field profile field overlay in the bottom inspector.
public enum Profile1DDisplayMode: String, CaseIterable, Identifiable, Sendable {
    case damageAndStrain = "α(X) & ε_f(X)"
    case damageAlpha = "α(X) (Damage)"
    case filmStrain = "ε_f(X) (Film Strain)"
    case displacements = "w_f(X) & w_s(X)"
    case subPlasticStrain = "p_sub(X) (Sub. Plasticity)"
    case interfaceSlip = "p_int(X) (Interface Slip)"
    case toughnessGc = "G_c(X) (Toughness)"

    public var id: String { rawValue }
}

public enum Potential2DSelection: String, CaseIterable, Identifiable, Sendable {
    case st21Isotropic = "2D ST21 Isotropic"
    case squareFourWell = "Square 4-Well Crystal"
    case uniaxialDoubleWell = "Uniaxial Double-Well + Shear"
    case periodicSlip = "Periodic Slip (Frenkel–Kontorova)"
    case custom = "Custom Formula f(gx, gy)"

    public var id: String { rawValue }
}

public struct SpinodalMap2DData: Sendable {
    public let gridN: Int
    public let gMin: Double
    public let gMax: Double
    /// Row-major `gridN * gridN` values of `lambda_min(nabla_g^2 f(gx, gy))`.
    public let minEllipticity: [Double]
    public let thetaRad: Double
    public let spinodalAlongRay: (Double, Double)?
}

public struct PotentialPreviewData: Sendable {
    public let xs: [Double]
    public let wVals: [Double]
    public let dwVals: [Double]
    public let ddwVals: [Double]
    public let spinodal: (Double, Double)?
}

/// Interactive bottom-inspector playback filter when both load steps and inner minimization frames exist.
public enum PlaybackTimelineMode: String, CaseIterable, Identifiable, Sendable {
    case combined = "All"
    case loadStepsOnly = "Steps"
    case innerOnly = "Inner"

    public var id: String { rawValue }
}

/// One chronological entry on the spatial playback timeline.
public enum AnimationPlaybackEntry: Sendable, Equatable, Identifiable {
    case loadStep(branchID: UUID?, branchLabel: String, colorIndex: Int, pointIndex: Int, totalSteps: Int, point: BranchPoint)
    case innerFrame(frameIndex: Int, frame: InnerMinimizationFrame)

    public var id: String {
        switch self {
        case .loadStep(_, _, _, let ptIdx, _, let pt):
            return "L-\(ptIdx)-\(pt.id.uuidString)"
        case .innerFrame(let idx, let fr):
            return "I-\(idx)-\(fr.id)"
        }
    }

    public static func == (lhs: AnimationPlaybackEntry, rhs: AnimationPlaybackEntry) -> Bool {
        lhs.id == rhs.id
    }
}

/// Self-contained reproducibility metadata receipt saved alongside every full simulation export bundle.
public struct SimulationParametersReceipt: Codable, Sendable {
    public let exportedAtISO8601: String
    public let formulation: String
    public let controlParameter: String
    public let presetName: String?
    public let branchCount: Int
    public let trivialSampleCount: Int
    public let activeBranchLabel: String?
    public let activeBranchSteps: Int
    public let recordedInnerRecords: Int
    public let recordedInnerFrames: Int
    public let meshSummary: [String: String]
    public let modelParameters: [String: String]
}

/// Main application state and solver coordinator for VarCont.
@Observable
@MainActor
public final class StudioViewModel {
    // Isolated hover state (120 fps scrubbing)
    public let inspection = HoverInspectionState()

    // MARK: - Model & Potential Configuration
    public var selectedPreset: BuiltinPreset? = .st21Sec4
    public var formulation: FormulationKind = .lagrangian
    public var potentialSelection: PotentialSelection = .st21
    public var customFormula: String = "x^2 / (2 + x^2)"
    public var customParameters: [NamedParameterItem] = [
        NamedParameterItem(name: "a", value: 5.0),
        NamedParameterItem(name: "b", value: 2.0)
    ]
    public var formulaError: String? = nil
    public var formulaWarnings: [String] = []

    // Lagrangian parameters
    public var lam1: Double = 0.0167
    public var useElasticFoundation: Bool = true
    public var lam2: Double = 0.45

    // 2D Scalar Lagrangian parameters
    public var potential2DSelection: Potential2DSelection = .st21Isotropic
    public var customFormula2D: String = "s / (2 + s)"
    public var customParameters2D: [NamedParameterItem] = [
        NamedParameterItem(name: "c", value: 0.25),
        NamedParameterItem(name: "mu_y", value: 1.0)
    ]
    public var muY2D: Double = 1.0
    public var couplingC2D: Double = 0.25
    public var lx2D: Double = 1.0
    public var ly2D: Double = 0.7
    public var nx2D: Int = 20
    public var ny2D: Int = 14
    public var transverseBC2D: TransverseBC2D = .natural
    public var loadingThetaDeg2D: Double = 0.0

    // 2D Vectorial Phase-Field Fracture parameters
    public var pfKind: PhaseFieldModelKind = .at2
    public var pfIrreversible: Bool = false
    public var pfIrreversibilityMode: PhaseFieldIrreversibilityMode = .monotoneEverywhere
    public var pfPlaneKind: PlaneElasticityKind = .planeStress
    public var pfSplit: ElasticEnergySplit = .isotropic
    public var pfIsotropicPreset: IsotropicMaterialPreset = .custom
    public var pfNormalizeIsoE: Bool = true
    public var pfYoungE: Double = 1.0
    public var pfPoissonNu: Double = 0.25
    public var pfCubicPreset: CubicCrystalPreset = .nickel
    public var pfCubicC11: Double = 247.0
    public var pfCubicC12: Double = 153.0
    public var pfCubicC44: Double = 122.0
    public var pfNormalizeCubicByE: Bool = true
    public var pfCubicTextureF: Double = 0.5
    public var pfCubicAngleDeg: Double = 0.0
    public var pfGc: Double = 0.5
    public var pfUseGcDisorder: Bool = false
    public var pfGcDisorderSigma: Double = 0.25
    public var pfGcCorrelationLength: Double = 0.20
    public var pfGcDisorderSeed: Int = 42
    public var pfEll: Double = 0.08
    public var pfKRes: Double = 1e-6
    public var pfSubstratePlasticity: SubstratePlasticityKind = .linearElastic
    public var pfSubstrateYieldStress: Double = 0.5
    public var pfSubstrateHardeningH: Double = 0.0
    public var pfUseBilayerSubstrate: Bool = false
    public var pfSubLaw: ContinuumSubstrateLaw = .elastoplasticJ2
    public var pfSubYoungE: Double = 0.25
    public var pfSubPoissonNu: Double = 0.35
    public var pfSubThicknessRatio: Double = 2.0
    public var pfSubYieldStress: Double = 0.15
    public var pfSubHardeningH: Double = 0.02
    public var pfLoadingKind: PhaseFieldLoadingKind = .uniaxialStress
    public var pfCustomE11: Double = 1.0
    public var pfCustomE22: Double = 0.0
    public var pfCustomE12: Double = 0.0
    public var pfNotchKind: PhaseFieldNotchKind = .none
    public var pfPinholeCount: Int = 15
    public var pfPinholeRadius: Double = 0.08
    public var pfPinholeSeed: Int = 42
    public var pfBCX: EdgeBC2D = .dirichlet
    public var pfBCY: EdgeBC2D = .natural
    public var pfLx: Double = 1.0
    public var pfLy: Double = 0.6
    public var pfNx: Int = 24
    public var pfNy: Int = 16
    public var pfUseMeshJitter: Bool = false
    public var pfMeshJitter: Double = 0.0
    public var pfLastMeshJitter: Double = 0.15
    public var pfSolverMode: PhaseFieldSolverMode = .continuation
    public var pfLBFGSBackend: PhaseFieldLBFGSBackend = PhaseFieldLBFGSBackend.isWolfeBackendAvailable ? .wolfeMTM : .nativeSwift
    public var pfLBFGSPreconditioner: PhaseFieldPreconditionerKind = .adaptiveBlockSPD
    public var pfLBFGSLoadSteps: Int = 48
    public var pfLBFGSHistoryM: Int = 15
    public var pfLBFGSGradTol: Double = 1e-5
    public var pfLBFGSNoiseAmp: Double = 0.01
    public var pfLBFGSNoiseSeed: Int = 42
    public var pfLBFGSComputeStability: Bool = false
    public var pfLiveInnerPreview: Bool = false
    public var pfRecordInnerSteps: Bool = false
    public var pfInnerFrameStride: Int = 5

    // 1D Elastic L-BFGS parameters
    public var oneDSolverMode: PhaseFieldSolverMode = .continuation
    public var oneDSweepDirection: OneDSweepDirection = .forward
    public var oneDLBFGSLoadSteps: Int = 80
    public var oneDLBFGSGradTol: Double = 1e-7
    public var oneDLBFGSNoiseAmp: Double = 1e-4

    // 1D Phase-Field Fracture parameters
    public var pf1DSolverMode: PhaseFieldSolverMode = .continuation
    public var pf1DKind: PhaseFieldModelKind = .at2
    public var pf1DSplit: PhaseField1DSplitKind = .tensionCompression
    public var pf1DIrreversible: Bool = false
    public var pf1DIrreversibilityMode: PhaseFieldIrreversibilityMode = .monotoneEverywhere
    public var pf1DYoungE: Double = 1.0
    public var pf1DGc: Double = 0.1
    public var pf1DEll: Double = 0.04
    public var pf1DKRes: Double = 1e-6
    public var pf1DLengthL: Double = 1.0
    public var pf1DNe: Int = 200
    public var pf1DBC: EdgeBC1D = .dirichlet
    public var pf1DSubstrateMode: SubstrateMode1D = .stiffWinkler
    public var pf1DInterfaceLaw: SubstratePlasticityKind = .linearElastic
    public var pf1DInterfaceYieldStress: Double = 0.2
    public var pf1DInterfaceHardeningH: Double = 0.0
    public var pf1DSubLaw: SubstrateLaw1D = .elastoplastic
    public var pf1DSubYoungE: Double = 0.25
    public var pf1DSubThicknessRatio: Double = 3.0
    public var pf1DSubYieldStress: Double = 0.08
    public var pf1DSubHardeningH: Double = 0.02
    public var pf1DNotchKind: PhaseField1DNotchKind = .none
    public var pf1DUseGcDisorder: Bool = false
    public var pf1DGcDisorderSigma: Double = 0.08
    public var pf1DGcCorrelationLength: Double = 0.08
    public var pf1DGcDisorderSeed: Int = 42
    public var pf1DSweepDirection: OneDSweepDirection = .forward
    public var pf1DProfileDisplayMode: Profile1DDisplayMode = .damageAndStrain

    public var is1DElasticMode: Bool { formulation == .lagrangian || formulation == .eulerian }
    public var isPhaseField1DMode: Bool { formulation == .phaseField1D }
    public var is2DMode: Bool { formulation == .lagrangian2D }
    public var isPhaseField2DMode: Bool { formulation == .phaseField2D }

    public var spatialDimensionMode: SpatialDimensionMode {
        (formulation == .lagrangian2D || formulation == .phaseField2D) ? .twoD : .oneD
    }

    public var modelFamilyMode: ModelFamilyMode {
        (formulation == .phaseField1D || formulation == .phaseField2D) ? .phaseField : .elastic
    }

    public var pf1DRequiresLBFGS: Bool {
        guard isPhaseField1DMode else { return false }
        let plasticInt = (pf1DSubstrateMode != .none && pf1DInterfaceLaw == .elastoplastic)
        let plasticSub = (pf1DSubstrateMode == .deformableContinuum && pf1DSubLaw == .elastoplastic)
        return plasticInt || plasticSub
    }

    public var effectivePF1DSolverMode: PhaseFieldSolverMode {
        pf1DRequiresLBFGS ? .quasiStaticLBFGS : pf1DSolverMode
    }

    // Eulerian parameters
    public var alpha: Double = 1.2e-3
    public var cSym: Double = 0.0
    public var eulerianParam: EulerianParameterKind = .meanAntiStrainP
    public var twoWellA: Double = 5.0
    public var initialMuUnfolded: Double = 1.3

    // Mesh parameters
    public var ne: Int = 140
    public var meshBeta: Double = 0.0
    public var meshCenterGraded: Bool = false

    // Continuation & Recursive Bifurcation parameters
    public var muScanMin: Double = 0.85
    public var muScanMax: Double = 1.05
    public var muMin: Double = 0.5
    public var muMax: Double = 4.0
    public var maxPrimaryModes: Int = 4
    public var maxDepth: Int = 2
    public var maxTotalBranches: Int = 18
    public var traceBothSignsEven: Bool = true
    public var traceBothSignsOdd: Bool = false
    public var traceBothSignsSecondary: Bool = true
    public var deduplicateMirrorTwins: Bool = false
    public var autoPinEvenInterior: Bool = true
    public var computeH1: Bool = false
    public var thetaMu: Double = 0.5
    public var dsInit: Double = 0.05
    public var dsMax: Double = 0.25
    public var maxSteps: Int = 650

    // MARK: - Workspace & Display Settings
    public var layoutMode: DiagramLayoutMode = .quad
    public var panels: [PanelConfig] = [
        PanelConfig(id: 0, xMeasure: .mu, yMeasure: .deltaEnergy),
        PanelConfig(id: 1, xMeasure: .mu, yMeasure: .ampS),
        PanelConfig(id: 2, xMeasure: .mu, yMeasure: .force),
        PanelConfig(id: 3, xMeasure: .mu, yMeasure: .kappaST21)
    ]
    public var showTrivialBranch: Bool = true
    public var showFolds: Bool = true
    public var showMaxwells: Bool = true
    public var showTrivialBPs: Bool = true
    public var showSecondaryBPs: Bool = true
    public var showLegend: Bool = true
    public var colorByDepth: Bool = false
    public var hiddenBranchIDs: Set<UUID> = []
    public var showStretchFInProfile: Bool = false
    public var field2DDeformScale: Double = 0.0
    public var field2DDisplayMode: Field2DDisplayMode = .damageAlpha
    public var field2DColormap: MeshColormap = .inferno
    public var field2DShowWireframe: Bool = true
    public var field2DShowQuiver: Bool = false
    public var field2DShowFFT: Bool = false
    public var field2DFFTLogScale: Bool = true
    public var showLeftInspector: Bool = true
    public var showRightInspector: Bool = true
    public var showAdvancedContinuation: Bool = false
    public var rightInspectorTab: Int = 0
    public var activeSheet: ActiveStudioSheet? = nil
    public var pendingSheet: ActiveStudioSheet? = nil
    public var helpGuideTab: HelpGuideTab = .quickStart

    public func presentSheet(_ sheet: ActiveStudioSheet) {
        if activeSheet == nil {
            activeSheet = sheet
        } else if activeSheet != sheet {
            pendingSheet = sheet
            activeSheet = nil
        }
    }

    // MARK: - Live Solver State & Results
    public var isSolving: Bool = false
    public var isExporting: Bool = false
    public var progressFraction: Double = 0.0
    public var statusText: String = "Ready — press Run Continuation (⌘R)"
    public var tree: BifurcationTree = BifurcationTree()
    public var activeModel: (any VariationalModel)? = nil
    public var activeContinuationOptions: ContinuationOptions? = nil
    public var activeFormulation: FormulationKind = .lagrangian
    public var activeParamLabel: String = "ε̄"
    public var activeNe: Int = 140
    public private(set) var potentialPreview: PotentialPreviewData? = nil
    public private(set) var spinodalMap2D: SpinodalMap2DData? = nil
    public private(set) var pfStabilityMap: PhaseFieldGrowthRateMap2D? = nil

    public struct ConicInspectionReadout: Equatable, Sendable {
        public let pointID: UUID
        public let lambdaCone: Double
        public let nNegUnconstrained: Int
        public let isStable: Bool
        public let isPurelyBilateral: Bool
        public let gridMode: [Double]
    }
    public var conicInspection: ConicInspectionReadout? = nil
    public var isCheckingConic: Bool = false
    public var conicAutoSwitchToken: Int = 0
    private var conicCheckTask: Task<Void, Never>? = nil
    private var conicCheckGeneration: UInt64 = 0

    // Inner minimization convergence logs, snapshot frames & unified timeline playback state
    public var innerRecords: [InnerIterationRecord] = []
    public var innerFrames: [InnerMinimizationFrame] = []
    public var inspectingInnerSteps: Bool = false
    public var selectedInnerFrameIndex: Int = 0
    public var playbackMode: PlaybackTimelineMode = .loadStepsOnly
    public var isPlayingInnerFrames: Bool = false
    public var isPlayingTimeline: Bool = false
    public var liveInnerSnapshot: SpatialSnapshot? = nil
    public var liveInnerRecord: InnerIterationRecord? = nil
    private var timelinePlaybackTask: Task<Void, Never>? = nil
    private var timelinePlaybackGeneration: UInt64 = 0

    public var activeInspectedBranchInfo: (branch: Branch, colorIndex: Int)? {
        if let bid = inspection.active?.branchID,
           let idx = tree.branches.firstIndex(where: { $0.id == bid }) {
            return (tree.branches[idx], idx)
        }
        if let visIdx = tree.branches.firstIndex(where: { !hiddenBranchIDs.contains($0.id) }) {
            return (tree.branches[visIdx], visIdx)
        }
        if let first = tree.branches.first {
            return (first, 0)
        }
        return nil
    }

    /// Build chronological animation timeline entries combining load steps and (when saved) inner minimization frames.
    public func currentPlaybackEntries(modeOverride: PlaybackTimelineMode? = nil) -> [AnimationPlaybackEntry] {
        let mode = modeOverride ?? playbackMode
        let branchInfo = activeInspectedBranchInfo
        let br = branchInfo?.branch
        let colorIdx = branchInfo?.colorIndex ?? 0

        if mode == .innerOnly {
            return innerFrames.enumerated().map { .innerFrame(frameIndex: $0.offset, frame: $0.element) }
        }

        if mode == .loadStepsOnly || innerFrames.isEmpty {
            guard let br else { return [] }
            let total = br.points.count
            return br.points.enumerated().map { idx, pt in
                .loadStep(branchID: br.id, branchLabel: br.label, colorIndex: colorIdx, pointIndex: idx, totalSteps: total, point: pt)
            }
        }

        guard let br, !br.points.isEmpty else {
            return innerFrames.enumerated().map { .innerFrame(frameIndex: $0.offset, frame: $0.element) }
        }

        var grouped: [Int: [(Int, InnerMinimizationFrame)]] = [:]
        var orphanTrailing: [(Int, InnerMinimizationFrame)] = []
        for (fIdx, fr) in innerFrames.enumerated() {
            if fr.loadStep >= 0 && fr.loadStep < br.points.count {
                grouped[fr.loadStep, default: []].append((fIdx, fr))
            } else {
                orphanTrailing.append((fIdx, fr))
            }
        }

        var entries: [AnimationPlaybackEntry] = []
        let total = br.points.count
        entries.reserveCapacity(total + innerFrames.count)
        for (ptIdx, pt) in br.points.enumerated() {
            if let list = grouped[ptIdx] {
                for (pos, (fIdx, fr)) in list.enumerated() {
                    if pos == list.count - 1, fr.zFree.count == pt.w.count, !pt.w.isEmpty {
                        var maxDiff = 0.0
                        for k in 0..<pt.w.count {
                            let d = abs(pt.w[k] - fr.zFree[k])
                            if d > maxDiff { maxDiff = d }
                            if maxDiff > 1e-10 { break }
                        }
                        if maxDiff <= 1e-10 { continue }
                    }
                    entries.append(.innerFrame(frameIndex: fIdx, frame: fr))
                }
            }
            entries.append(.loadStep(branchID: br.id, branchLabel: br.label, colorIndex: colorIdx, pointIndex: ptIdx, totalSteps: total, point: pt))
        }
        for (fIdx, fr) in orphanTrailing {
            entries.append(.innerFrame(frameIndex: fIdx, frame: fr))
        }
        return entries
    }

    public func activeTimelineIndex(in entries: [AnimationPlaybackEntry]? = nil) -> Int {
        let list = entries ?? currentPlaybackEntries()
        guard !list.isEmpty else { return 0 }
        if inspectingInnerSteps, !innerFrames.isEmpty {
            let fIdx = min(max(0, selectedInnerFrameIndex), innerFrames.count - 1)
            if let match = list.firstIndex(where: {
                if case .innerFrame(let idx, _) = $0 { return idx == fIdx }
                return false
            }) {
                return match
            }
        }
        if let active = inspection.active {
            if let match = list.firstIndex(where: {
                if case .loadStep(_, _, _, let ptIdx, _, let pt) = $0 {
                    return pt.id == active.point.id || ptIdx == active.pointIndex
                }
                return false
            }) {
                return match
            }
        }
        return list.count - 1
    }

    public func selectTimelineIndex(_ index: Int, in entries: [AnimationPlaybackEntry]? = nil) {
        let list = entries ?? currentPlaybackEntries()
        guard !list.isEmpty else { return }
        let clamped = min(max(0, index), list.count - 1)
        switch list[clamped] {
        case .loadStep(let brID, let brLabel, let colorIdx, let ptIdx, _, let pt):
            inspectingInnerSteps = false
            inspection.hovered = nil
            inspection.pinned = HoverInspectionState.Target(
                branchID: brID,
                branchLabel: brLabel,
                pointIndex: ptIdx,
                point: pt,
                colorIndex: colorIdx
            )
        case .innerFrame(let fIdx, let fr):
            selectedInnerFrameIndex = fIdx
            inspectingInnerSteps = true
            if let (br, colorIdx) = activeInspectedBranchInfo, !br.points.isEmpty {
                let ptIdx = min(max(0, fr.loadStep), br.points.count - 1)
                inspection.hovered = nil
                inspection.pinned = HoverInspectionState.Target(
                    branchID: br.id,
                    branchLabel: br.label,
                    pointIndex: ptIdx,
                    point: br.points[ptIdx],
                    colorIndex: colorIdx
                )
            }
        }
    }

    public func stopInnerPlayback() {
        stopTimelinePlayback()
    }

    public func stopTimelinePlayback() {
        timelinePlaybackGeneration &+= 1
        timelinePlaybackTask?.cancel()
        timelinePlaybackTask = nil
        isPlayingInnerFrames = false
        isPlayingTimeline = false
    }

    public func toggleInnerPlayback() {
        if !innerFrames.isEmpty && playbackMode != .combined {
            playbackMode = .innerOnly
        }
        toggleTimelinePlayback()
    }

    public func toggleTimelinePlayback() {
        if isPlayingTimeline {
            stopTimelinePlayback()
            return
        }
        let entries = currentPlaybackEntries()
        guard entries.count > 1 else { return }
        let cur = activeTimelineIndex(in: entries)
        if cur >= entries.count - 1 {
            selectTimelineIndex(0, in: entries)
        }
        timelinePlaybackGeneration &+= 1
        let playGen = timelinePlaybackGeneration
        isPlayingTimeline = true
        isPlayingInnerFrames = (playbackMode != .loadStepsOnly)
        timelinePlaybackTask = Task { @MainActor [weak self] in
            while let self, self.isPlayingTimeline, self.timelinePlaybackGeneration == playGen, !Task.isCancelled {
                let curEntries = self.currentPlaybackEntries()
                let idx = self.activeTimelineIndex(in: curEntries)
                let delayNs: UInt64
                if idx < curEntries.count {
                    switch curEntries[idx] {
                    case .innerFrame:
                        delayNs = 80_000_000
                    case .loadStep:
                        delayNs = (self.playbackMode == .combined && !self.innerFrames.isEmpty) ? 180_000_000 : 120_000_000
                    }
                } else {
                    delayNs = 110_000_000
                }
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled, self.isPlayingTimeline, self.timelinePlaybackGeneration == playGen else { break }
                let latest = self.currentPlaybackEntries()
                let curIdx = self.activeTimelineIndex(in: latest)
                if curIdx + 1 < latest.count {
                    self.selectTimelineIndex(curIdx + 1, in: latest)
                } else {
                    self.stopTimelinePlayback()
                    break
                }
            }
            if let self, self.timelinePlaybackGeneration == playGen {
                self.timelinePlaybackTask = nil
                self.isPlayingTimeline = false
                self.isPlayingInnerFrames = false
            }
        }
    }

    public func makeSimulationParametersReceipt() -> SimulationParametersReceipt {
        let iso = ISO8601DateFormatter()
        let activeBr = activeInspectedBranchInfo?.branch
        var meshInfo: [String: String] = [:]
        var params: [String: String] = [:]

        switch activeFormulation {
        case .phaseField2D:
            meshInfo = [
                "nx": "\(pfNx)",
                "ny": "\(pfNy)",
                "lx": String(format: "%.6g", pfLx),
                "ly": String(format: "%.6g", pfLy),
                "bcX": pfBCX.rawValue,
                "bcY": pfBCY.rawValue,
                "meshJitter": String(format: "%.4g", pfUseMeshJitter ? pfMeshJitter : 0.0)
            ]
            let cubMat = resolvedCurrentCubicMaterial
            params = [
                "damageModel": pfKind.rawValue,
                "irreversible": "\((pfKind == .at1) ? true : pfIrreversible)",
                "irreversibilityMode": pfIrreversibilityMode.rawValue,
                "planeElasticity": pfPlaneKind.rawValue,
                "energySplit": pfSplit.rawValue,
                "toughnessGc": String(format: "%.6g", pfGc),
                "lengthScaleEll": String(format: "%.6g", pfEll),
                "residualStiffnessK": String(format: "%.6g", pfKRes),
                "winklerSubstrate": "\(useElasticFoundation)",
                "winklerLambdaS": useElasticFoundation ? String(format: "%.6g", lam2) : "inf",
                "substrateLaw": useElasticFoundation ? pfSubstratePlasticity.rawValue : SubstratePlasticityKind.linearElastic.rawValue,
                "loading": pfLoadingKind.rawValue,
                "notch": pfNotchKind.rawValue,
                "solverMode": pfSolverMode.rawValue,
                "muMin": String(format: "%.6g", muMin),
                "muMax": String(format: "%.6g", muMax)
            ]
            if useElasticFoundation && pfSubstratePlasticity != .linearElastic {
                params["substrateYieldStressTauY"] = String(format: "%.6g", pfSubstrateYieldStress)
                params["substrateHardeningH"] = String(format: "%.6g", pfSubstrateHardeningH)
            }
            if useElasticFoundation && pfUseBilayerSubstrate {
                params["bilayer5DOF"] = "true"
                params["subLaw"] = pfSubLaw.rawValue
                params["subYoungE"] = String(format: "%.6g", pfSubYoungE)
                params["subPoissonNu"] = String(format: "%.6g", pfSubPoissonNu)
                params["subThicknessRatio"] = String(format: "%.6g", pfSubThicknessRatio)
                if pfSubLaw == .elastoplasticJ2 {
                    params["subYieldStress"] = String(format: "%.6g", pfSubYieldStress)
                    params["subHardeningH"] = String(format: "%.6g", pfSubHardeningH)
                }
            }
            if pfUseGcDisorder {
                params["gcDisorderLogNormal"] = "true"
                params["gcDisorderSigma"] = String(format: "%.4g", pfGcDisorderSigma)
                params["gcCorrelationLength"] = String(format: "%.6g", pfGcCorrelationLength)
                params["gcDisorderSeed"] = "\(pfGcDisorderSeed)"
            }
            if pfNotchKind == .randomPinholes {
                params["pinholeCount"] = "\(pfPinholeCount)"
                params["pinholeRadius"] = String(format: "%.6g", pfPinholeRadius)
                params["pinholeSeed"] = "\(pfPinholeSeed)"
            }
            if pfSplit.isCubicAnisotropic {
                params["crystalPreset"] = pfCubicPreset.rawValue
                params["singleCrystalCij_GPa"] = String(format: "[%.4g, %.4g, %.4g]", cubMat.singleCrystalC11, cubMat.singleCrystalC12, cubMat.singleCrystalC44)
                params["effectiveCij"] = String(format: "[%.6g, %.6g, %.6g]", cubMat.cubicC11, cubMat.cubicC12, cubMat.cubicC44)
                params["zenerAnisotropyA"] = String(format: "%.4f", cubMat.zenerRatio)
                params["cubicTextureF"] = String(format: "%.4f", cubMat.cubicTextureF)
                params["cubicAngleDeg"] = String(format: "%.4g", cubMat.cubicAngleDeg)
                params["scaleCijToYoungE"] = "\(pfNormalizeCubicByE)"
                if pfNormalizeCubicByE {
                    params["youngE"] = String(format: "%.6g", pfYoungE)
                }
            } else {
                params["isotropicPreset"] = pfIsotropicPreset.rawValue
                params["youngE"] = String(format: "%.6g", pfYoungE)
                params["poissonNu"] = String(format: "%.6g", pfPoissonNu)
            }
            if pfSolverMode == .quasiStaticLBFGS {
                params["lbfgsBackend"] = pfLBFGSBackend.rawValue
                params["preconditioner"] = pfLBFGSPreconditioner.rawValue
                params["loadSteps"] = "\(pfLBFGSLoadSteps)"
                params["gradTol"] = String(format: "%.3e", pfLBFGSGradTol)
                params["noiseAmp"] = String(format: "%.4g", pfLBFGSNoiseAmp)
                params["noiseSeed"] = "\(pfLBFGSNoiseSeed)"
            }
            if let map = pfStabilityMap, map.isValid {
                params["muThreshold_rate"] = String(format: "%.6g", map.muThreshold)
                params["muUnilateral_conic"] = map.muUnilateral.isFinite ? String(format: "%.6g", map.muUnilateral) : "inf"
                params["lambdaGrowth"] = map.hasFiniteWavelength ? String(format: "%.6g", map.lambdaGrowth) : "inf"
            }
        case .lagrangian2D:
            meshInfo = [
                "nx": "\(nx2D)", "ny": "\(ny2D)",
                "lx": String(format: "%.6g", lx2D), "ly": String(format: "%.6g", ly2D),
                "transverseBC": transverseBC2D.rawValue
            ]
            params = [
                "potential2D": potential2DSelection.rawValue,
                "formula2D": customFormula2D,
                "winklerLambda2": useElasticFoundation ? String(format: "%.6g", lam2) : "inf",
                "couplingC": String(format: "%.6g", couplingC2D),
                "loadingThetaDeg": String(format: "%.4g", loadingThetaDeg2D),
                "muMin": String(format: "%.6g", muMin),
                "muMax": String(format: "%.6g", muMax)
            ]
        case .phaseField1D:
            let effectiveSolver = effectivePF1DSolverMode
            meshInfo = [
                "ne": "\(activeNe)",
                "lengthL": String(format: "%.6g", pf1DLengthL),
                "bc": pf1DBC.rawValue
            ]
            params = [
                "damageModel": pf1DKind.rawValue,
                "energySplit": pf1DSplit.rawValue,
                "irreversible": "\((pf1DKind == .at1) ? true : pf1DIrreversible)",
                "irreversibilityMode": pf1DIrreversibilityMode.rawValue,
                "youngE": String(format: "%.6g", pf1DYoungE),
                "toughnessGc": String(format: "%.6g", pf1DGc),
                "lengthScaleEll": String(format: "%.6g", pf1DEll),
                "residualStiffnessK": String(format: "%.6g", pf1DKRes),
                "notch": pf1DNotchKind.rawValue,
                "gcDisorder": pf1DUseGcDisorder
                    ? String(format: "lognormal sigma=%.3g xi=%.3g seed=%d", pf1DGcDisorderSigma, pf1DGcCorrelationLength, pf1DGcDisorderSeed)
                    : "none",
                "substrateMode": pf1DSubstrateMode.rawValue,
                "winklerLambda2": pf1DSubstrateMode == .none ? "inf" : String(format: "%.6g", lam2),
                "interfaceLaw": pf1DSubstrateMode == .none ? "none" : pf1DInterfaceLaw.rawValue,
                "interfaceYieldStress": (pf1DSubstrateMode != .none && pf1DInterfaceLaw != .linearElastic) ? String(format: "%.6g", pf1DInterfaceYieldStress) : "n/a",
                "interfaceHardeningH": (pf1DSubstrateMode != .none && pf1DInterfaceLaw != .linearElastic) ? String(format: "%.6g", pf1DInterfaceHardeningH) : "n/a",
                "subLaw": pf1DSubstrateMode == .deformableContinuum ? pf1DSubLaw.rawValue : "none",
                "subYoungE": pf1DSubstrateMode == .deformableContinuum ? String(format: "%.6g", pf1DSubYoungE) : "n/a",
                "subThicknessRatio": pf1DSubstrateMode == .deformableContinuum ? String(format: "%.6g", pf1DSubThicknessRatio) : "n/a",
                "subYieldStress": (pf1DSubstrateMode == .deformableContinuum && pf1DSubLaw == .elastoplastic) ? String(format: "%.6g", pf1DSubYieldStress) : "n/a",
                "subHardeningH": (pf1DSubstrateMode == .deformableContinuum && pf1DSubLaw == .elastoplastic) ? String(format: "%.6g", pf1DSubHardeningH) : "n/a",
                "solverMode": effectiveSolver.rawValue,
                "sweepDirection": pf1DSweepDirection.rawValue,
                "muMin": String(format: "%.6g", muMin),
                "muMax": String(format: "%.6g", muMax)
            ]
            if effectiveSolver == .quasiStaticLBFGS {
                params["lbfgsBackend"] = pfLBFGSBackend.rawValue
                params["lbfgsPreconditioner"] = pfLBFGSPreconditioner.rawValue
                params["lbfgsLoadSteps"] = "\(pfLBFGSLoadSteps)"
                params["lbfgsHistoryM"] = "\(pfLBFGSHistoryM)"
                params["lbfgsGradTol"] = String(format: "%.3e", pfLBFGSGradTol)
                params["lbfgsNoiseAmp"] = String(format: "%.3e", pfLBFGSNoiseAmp)
                params["lbfgsNoiseSeed"] = "\(pfLBFGSNoiseSeed)"
            }
        case .lagrangian, .eulerian:
            meshInfo = [
                "ne": "\(activeNe)",
                "meshBeta": String(format: "%.4g", meshBeta),
                "centerGraded": "\(meshCenterGraded)"
            ]
            params = [
                "potential": potentialSelection.rawValue,
                "formula": customFormula,
                "lambda1": String(format: "%.6g", lam1),
                "winklerLambda2": useElasticFoundation ? String(format: "%.6g", lam2) : "inf",
                "alpha": String(format: "%.6g", alpha),
                "solverMode": oneDSolverMode.rawValue,
                "sweepDirection": oneDSweepDirection.rawValue,
                "muMin": String(format: "%.6g", muMin),
                "muMax": String(format: "%.6g", muMax)
            ]
            if oneDSolverMode == .quasiStaticLBFGS {
                params["lbfgsBackend"] = pfLBFGSBackend.rawValue
                params["lbfgsLoadSteps"] = "\(oneDLBFGSLoadSteps)"
                params["lbfgsHistoryM"] = "\(pfLBFGSHistoryM)"
                params["lbfgsGradTol"] = String(format: "%.3e", oneDLBFGSGradTol)
                params["lbfgsNoiseAmp"] = String(format: "%.3e", oneDLBFGSNoiseAmp)
                params["lbfgsNoiseSeed"] = "\(pfLBFGSNoiseSeed)"
            }
        }

        return SimulationParametersReceipt(
            exportedAtISO8601: iso.string(from: Date()),
            formulation: activeFormulation.rawValue,
            controlParameter: activeParamLabel,
            presetName: selectedPreset?.rawValue,
            branchCount: tree.branches.count,
            trivialSampleCount: tree.trivialSamples.count,
            activeBranchLabel: activeBr?.label,
            activeBranchSteps: activeBr?.points.count ?? 0,
            recordedInnerRecords: innerRecords.count,
            recordedInnerFrames: innerFrames.count,
            meshSummary: meshInfo,
            modelParameters: params
        )
    }

    public func applyIsotropicPreset(_ preset: IsotropicMaterialPreset) {
        pfIsotropicPreset = preset
        if let vals = preset.constants {
            pfYoungE = pfNormalizeIsoE ? 1.0 : vals.eGPa
            pfPoissonNu = vals.nu
        }
        noteUserConfigEdit()
        refreshPotentialPreview()
    }

    public func applyCubicPreset(_ preset: CubicCrystalPreset) {
        pfCubicPreset = preset
        if let c = preset.singleCrystalConstantsGPa {
            pfCubicC11 = c.c11
            pfCubicC12 = c.c12
            pfCubicC44 = c.c44
        }
        noteUserConfigEdit()
        refreshPotentialPreview()
    }

    public var resolvedCurrentCubicMaterial: ElasticMaterial2D {
        let safeE = max(1e-6, pfYoungE.isFinite ? pfYoungE : 1.0)
        let minNu = (pfSplit == .miehe) ? 0.0 : -0.95
        let safeNu = min(0.499, max(minNu, pfPoissonNu.isFinite ? pfPoissonNu : 0.25))
        let safeF = min(1.0, max(0.0, pfCubicTextureF.isFinite ? pfCubicTextureF : 0.0))
        let safePhi = pfCubicAngleDeg.isFinite ? pfCubicAngleDeg : 0.0
        let sc11 = max(1e-6, pfCubicC11.isFinite ? pfCubicC11 : 247.0)
        let sc44 = max(1e-6, pfCubicC44.isFinite ? pfCubicC44 : 122.0)
        let sc12 = min(0.995 * sc11, max(-0.495 * sc11, pfCubicC12.isFinite ? pfCubicC12 : 153.0))
        return ElasticMaterial2D(
            youngE: safeE,
            poissonNu: safeNu,
            planeKind: pfPlaneKind,
            split: pfSplit,
            cubicTextureF: safeF,
            cubicAngleDeg: safePhi,
            cubicSingleCrystal: (sc11, sc12, sc44),
            normalizeCubicByYoungE: pfNormalizeCubicByE
        )
    }

    /// Returns the currently inspected spatial snapshot (accounting for live streaming, inner-step scrubber, or branch inspection).
    public func resolvedActiveSpatialSnapshot() -> (
        snapshot: SpatialSnapshot,
        titleTag: String
    )? {
        guard let model = activeModel else { return nil }
        if isSolving, pfLiveInnerPreview, let liveSnap = liveInnerSnapshot {
            let tag = liveInnerRecord.map {
                String(format: "LIVE step %d · %@=%.4g · iter %d", $0.loadStep, activeParamLabel, $0.mu, $0.innerIter)
            } ?? "LIVE inner step"
            return (liveSnap, tag)
        }
        if inspectingInnerSteps,
           (isPlayingTimeline || inspection.hovered == nil),
           !innerFrames.isEmpty {
            let idx = min(max(0, selectedInnerFrameIndex), innerFrames.count - 1)
            let fr = innerFrames[idx]
            let tag = String(format: "Inner %d/%d · step %d · %@=%.4g · iter %d",
                             idx + 1, innerFrames.count, fr.loadStep, activeParamLabel, fr.mu, fr.innerIter)
            if let pfModel = model as? any PhaseField2DInspectable, fr.zFree.count == pfModel.nFreeDOFs {
                return (.field2D(pfModel.fieldSnapshot2D(
                    zFree: fr.zFree,
                    mu: fr.mu,
                    nodalSubstrateSlip: fr.substrateSlip,
                    nodalSubstratePlasticStrain: fr.substratePlasticStrain,
                    nodalSubstrateVonMises: fr.substrateVonMises
                )), tag)
            } else if let pf1D = model as? PhaseField1DModel, fr.zFree.count == pf1D.nFreeDOFs {
                return (.profile1D(pf1D.nodalProfile(
                    wFree: fr.zFree,
                    mu: fr.mu,
                    nodalSlip: fr.substrateSlip,
                    nodalSubPlastic: fr.substratePlasticStrain
                )), tag)
            } else if let m1D = model as? any VariationalModel1D, fr.zFree.count == m1D.nFreeDOFs {
                return (.profile1D(m1D.nodalProfile(wFree: fr.zFree, mu: fr.mu)), tag)
            }
        }
        guard let target = inspection.active else { return nil }
        let resolvedW: [Double]
        if target.point.w.count == model.nFreeDOFs {
            resolvedW = target.point.w
        } else if target.point.w.isEmpty {
            resolvedW = model.homogeneousState(mu: target.point.mu)
        } else {
            return nil
        }
        var snap: SpatialSnapshot
        if let pfModel = model as? any PhaseField2DInspectable {
            snap = .field2D(pfModel.fieldSnapshot2D(
                zFree: resolvedW,
                mu: target.point.mu,
                nodalSubstrateSlip: target.point.substrateSlip,
                nodalSubstratePlasticStrain: target.point.substratePlasticStrain,
                nodalSubstrateVonMises: target.point.substrateVonMises
            ))
        } else if let pf1D = model as? PhaseField1DModel {
            snap = .profile1D(pf1D.nodalProfile(
                wFree: resolvedW,
                mu: target.point.mu,
                nodalSlip: target.point.substrateSlip,
                nodalSubPlastic: target.point.substratePlasticStrain
            ))
        } else {
            snap = model.spatialSnapshot(wFree: resolvedW, mu: target.point.mu)
        }
        if case .field2D(let base2D) = snap, conicInspection?.pointID == target.point.id {
            snap = .field2D(base2D.withConicMode(conicInspection?.gridMode))
        }
        let tag = String(format: "%@ · %@=%.4g", target.branchLabel, activeParamLabel, target.point.mu)
        return (snap, tag)
    }

    public func cancelConicCheck() {
        conicCheckGeneration &+= 1
        conicCheckTask?.cancel()
        conicCheckTask = nil
        isCheckingConic = false
    }

    public func setUseMeshJitter(_ enabled: Bool) {
        pfUseMeshJitter = enabled
        if enabled {
            let amp = (pfMeshJitter > 1e-4) ? pfMeshJitter : max(0.05, pfLastMeshJitter)
            pfMeshJitter = min(0.25, max(0.05, amp))
            pfLastMeshJitter = pfMeshJitter
        } else {
            if pfMeshJitter > 1e-4 {
                pfLastMeshJitter = pfMeshJitter
            }
            pfMeshJitter = 0.0
        }
    }

    public func runOnDemandConicCheck() {
        guard let target = inspection.active,
              let pfModel = activeModel as? PhaseFieldFracture2DModel else { return }
        let ptID = target.point.id
        let muVal = target.point.mu
        let nFree = pfModel.nFreeDOFs
        let zUse: [Double]
        if target.point.w.count == nFree {
            zUse = target.point.w
        } else if target.point.w.isEmpty {
            zUse = pfModel.homogeneousState(mu: muVal)
        } else {
            return
        }
        guard nFree <= 20_000 else {
            statusText = "Discrete conic check disabled above 20,000 DOFs (\(nFree) DOFs)"
            return
        }
        var preStepLB: [Double]? = nil
        var priorStatesForSubHistory: [[Double]] = []
        if let brID = target.branchID,
           let br = tree.branches.first(where: { $0.id == brID }),
           let pIdx = br.points.firstIndex(where: { $0.id == ptID }),
           pIdx > 0 {
            if pfModel.usesPlasticSubstrateHistory {
                priorStatesForSubHistory.reserveCapacity(pIdx)
                for j in 0..<pIdx {
                    let wPrev = br.points[j].w
                    if wPrev.count == nFree {
                        priorStatesForSubHistory.append(wPrev)
                    }
                }
            }
            if pfModel.irreversible {
                var lb = pfModel.initialNotchAlphaLowerBound()
                let mesh = pfModel.mesh
                for j in 0..<pIdx {
                    let wPrev = br.points[j].w
                    guard wPrev.count == nFree else { continue }
                    switch pfModel.irreversibilityMode {
                    case .monotoneEverywhere:
                        for nd in 0..<mesh.nNodes {
                            let aPrev = min(1.0, max(lb[nd], wPrev[mesh.alphaNodeToCoupled[nd]]))
                            lb[nd] = aPrev
                        }
                    case .crackSetThreshold:
                        for nd in 0..<mesh.nNodes {
                            let aPrev = min(1.0, max(lb[nd], wPrev[mesh.alphaNodeToCoupled[nd]]))
                            if aPrev >= pfModel.crackLockThreshold {
                                lb[nd] = max(lb[nd], aPrev)
                            }
                        }
                    }
                }
                preStepLB = lb
            }
        } else if pfModel.irreversible {
            preStepLB = pfModel.initialNotchAlphaLowerBound()
        }
        cancelConicCheck()
        let sGen = solveGeneration
        let cGen = conicCheckGeneration
        isCheckingConic = true
        let finalPreStepLB = preStepLB
        let replayStates = priorStatesForSubHistory
        conicCheckTask = Task.detached(priority: .userInitiated) {
            var preStepSubHistory: SubstratePlasticHistory? = nil
            if pfModel.usesPlasticSubstrateHistory {
                var subHist = pfModel.makeZeroSubstrateHistory()
                for wPrev in replayStates {
                    subHist = pfModel.commitSubstrateHistory(zFree: wPrev, previous: subHist)
                }
                preStepSubHistory = subHist
            }
            let res = pfModel.evalDiscreteConicStability(
                zFree: zUse,
                mu: muVal,
                alphaLower: finalPreStepLB,
                skipWhenUnconstrainedStable: false,
                substrateHistory: preStepSubHistory
            )
            let gridMode = pfModel.extractAlphaDisplayGrid(res.modeDeltaAlpha)
            await MainActor.run {
                guard !Task.isCancelled,
                      self.solveGeneration == sGen,
                      self.conicCheckGeneration == cGen else { return }
                self.isCheckingConic = false
                self.conicCheckTask = nil
                self.conicInspection = ConicInspectionReadout(
                    pointID: ptID,
                    lambdaCone: res.lambdaCone,
                    nNegUnconstrained: res.nNegUnconstrained,
                    isStable: res.isUnilaterallyStable,
                    isPurelyBilateral: res.isPurelyBilateral,
                    gridMode: gridMode
                )
                if self.inspection.active?.point.id == ptID {
                    self.conicAutoSwitchToken &+= 1
                }
            }
        }
    }

    private var solveTask: Task<Void, Never>? = nil
    private var solveGeneration: UInt64 = 0
    private var presetSuppressionCount: Int = 0
    public var isSuppressingPresetEdits: Bool { presetSuppressionCount > 0 }

    public var hasExportableData: Bool {
        !tree.branches.isEmpty || !tree.trivialSamples.isEmpty
    }

    public func noteUserConfigEdit() {
        if presetSuppressionCount == 0 && selectedPreset != nil {
            selectedPreset = nil
        }
    }

    public func bindingForCustomParamName(id: UUID) -> Binding<String> {
        Binding(
            get: { self.customParameters.first(where: { $0.id == id })?.name ?? "" },
            set: { newValue in
                if let idx = self.customParameters.firstIndex(where: { $0.id == id }) {
                    self.customParameters[idx].name = newValue
                    self.noteUserConfigEdit()
                }
            }
        )
    }

    public func bindingForCustomParamValue(id: UUID) -> Binding<Double> {
        Binding(
            get: { self.customParameters.first(where: { $0.id == id })?.value ?? 0.0 },
            set: { newValue in
                if let idx = self.customParameters.firstIndex(where: { $0.id == id }) {
                    self.customParameters[idx].value = newValue
                    self.noteUserConfigEdit()
                }
            }
        )
    }

    public func bindingForCustomParam2DName(id: UUID) -> Binding<String> {
        Binding(
            get: { self.customParameters2D.first(where: { $0.id == id })?.name ?? "" },
            set: { newValue in
                if let idx = self.customParameters2D.firstIndex(where: { $0.id == id }) {
                    self.customParameters2D[idx].name = newValue
                    self.noteUserConfigEdit()
                }
            }
        )
    }

    public func bindingForCustomParam2DValue(id: UUID) -> Binding<Double> {
        Binding(
            get: { self.customParameters2D.first(where: { $0.id == id })?.value ?? 0.0 },
            set: { newValue in
                if let idx = self.customParameters2D.firstIndex(where: { $0.id == id }) {
                    self.customParameters2D[idx].value = newValue
                    self.noteUserConfigEdit()
                }
            }
        )
    }

    public func setSpatialDimensionMode(_ dim: SpatialDimensionMode) {
        guard dim != spatialDimensionMode else { return }
        switch (dim, modelFamilyMode) {
        case (.oneD, .elastic):
            applyPreset(.st21Sec4, autoRun: false)
        case (.oneD, .phaseField):
            applyPreset(.pf1DReversibleAT2Continuation, autoRun: false)
        case (.twoD, .elastic):
            applyPreset(.scalar2DSquare4Well, autoRun: false)
        case (.twoD, .phaseField):
            applyPreset(.pf2DAT2UniaxialStrip, autoRun: false)
        }
    }

    public func setModelFamilyMode(_ family: ModelFamilyMode) {
        guard family != modelFamilyMode else { return }
        switch (spatialDimensionMode, family) {
        case (.oneD, .elastic):
            applyPreset(.st21Sec4, autoRun: false)
        case (.oneD, .phaseField):
            applyPreset(.pf1DReversibleAT2Continuation, autoRun: false)
        case (.twoD, .elastic):
            applyPreset(.scalar2DSquare4Well, autoRun: false)
        case (.twoD, .phaseField):
            applyPreset(.pf2DAT2UniaxialStrip, autoRun: false)
        }
    }

    public init() {
        applyPreset(.st21Sec4, autoRun: false)
    }

    public func applyPreset(_ preset: BuiltinPreset, autoRun: Bool = false) {
        presetSuppressionCount &+= 1
        defer {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.presetSuppressionCount = max(0, self.presetSuppressionCount - 1)
            }
        }
        cancelConicCheck()
        conicInspection = nil

        selectedPreset = preset
        formulaError = nil
        formulaWarnings = []
        // Reset shared flags so no stale settings leak from a prior preset
        meshBeta = 0.0
        meshCenterGraded = false
        deduplicateMirrorTwins = false
        computeH1 = false
        useElasticFoundation = false
        pfSubstratePlasticity = .linearElastic
        pfUseBilayerSubstrate = false
        pfSubLaw = .elastoplasticJ2
        pfUseGcDisorder = false
        cSym = 0.0
        twoWellA = 5.0
        traceBothSignsEven = true
        traceBothSignsOdd = false
        traceBothSignsSecondary = true
        autoPinEvenInterior = false
        pfIsotropicPreset = .custom
        pfNormalizeIsoE = true
        pfCubicPreset = .nickel
        pfCubicC11 = 247.0
        pfCubicC12 = 153.0
        pfCubicC44 = 122.0
        pfNormalizeCubicByE = true
        pfCubicTextureF = 0.0
        pfCubicAngleDeg = 0.0
        pfUseMeshJitter = false
        pfMeshJitter = 0.0
        pfIrreversibilityMode = .monotoneEverywhere
        pfSolverMode = .continuation
        pfLBFGSLoadSteps = 48
        oneDSolverMode = .continuation
        oneDSweepDirection = .forward
        pf1DSolverMode = .continuation
        pf1DSweepDirection = .forward
        pf1DInterfaceLaw = .linearElastic
        pf1DSubLaw = .elastoplastic
        pf1DUseGcDisorder = false
        pf1DIrreversibilityMode = .monotoneEverywhere
        pf1DProfileDisplayMode = .damageAndStrain
        eulerianParam = .meanAntiStrainP
        switch preset {
        case .st21Sec3:
            formulation = .lagrangian
            potentialSelection = .st21
            customFormula = "x^2 / (2 + x^2)"
            lam1 = 0.02236
            useElasticFoundation = false
            lam2 = 1.0
            ne = 140
            meshBeta = 0.0
            muScanMin = 0.5
            muScanMax = 1.2
            muMin = 0.1
            muMax = 22.0
            maxPrimaryModes = 2
            maxDepth = 1
            maxTotalBranches = 8
            traceBothSignsEven = true
            traceBothSignsOdd = false
            autoPinEvenInterior = true
            thetaMu = 0.05
            dsInit = 0.05
            dsMax = 0.15
            maxSteps = 1200
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .energy),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .kappaST21),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .maxField)
            ]

        case .st21Sec4:
            formulation = .lagrangian
            potentialSelection = .st21
            customFormula = "x^2 / (2 + x^2)"
            lam1 = 0.0167
            useElasticFoundation = true
            lam2 = 0.45
            ne = 140
            meshBeta = 0.0
            muScanMin = 0.85
            muScanMax = 1.05
            muMin = 0.5
            muMax = 3.8
            maxPrimaryModes = 4
            maxDepth = 2
            maxTotalBranches = 16
            traceBothSignsEven = true
            traceBothSignsOdd = false
            traceBothSignsSecondary = true
            autoPinEvenInterior = false
            thetaMu = 0.5
            dsInit = 0.04
            dsMax = 0.09
            maxSteps = 900
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .deltaEnergy),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .ampS),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .kappaST21)
            ]

        case .eulerianBuriedATW:
            formulation = .eulerian
            potentialSelection = .buriedATWReduced
            customFormula = "(1 - 1/x)^2 * (x - a)^2"
            alpha = 1.2e-3
            cSym = 0.0
            eulerianParam = .meanAntiStrainP
            ne = 140
            meshBeta = 0.0
            muScanMin = 1.1
            muScanMax = 2.9
            muMin = 0.8
            muMax = 3.2
            maxPrimaryModes = 2
            maxDepth = 2
            maxTotalBranches = 10
            traceBothSignsEven = true
            traceBothSignsOdd = false
            autoPinEvenInterior = true
            thetaMu = 1.0
            dsInit = 0.035
            dsMax = 0.09
            maxSteps = 800
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .phiL1),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .deltaEnergy),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .kappaRaw)
            ]

        case .eulerianST21:
            formulation = .eulerian
            potentialSelection = .st21Eulerian
            customFormula = "(x - 1)^2 / (2 + (x - 1)^2)"
            alpha = 1.0e-3
            cSym = 0.0
            eulerianParam = .meanAntiStrainP
            ne = 140
            meshBeta = 0.0
            muScanMin = 1.6
            muScanMax = 3.8
            muMin = 1.2
            muMax = 4.2
            maxPrimaryModes = 2
            maxDepth = 2
            maxTotalBranches = 10
            traceBothSignsEven = true
            traceBothSignsOdd = false
            autoPinEvenInterior = true
            thetaMu = 0.3
            dsInit = 0.035
            dsMax = 0.10
            maxSteps = 800
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .phiL1),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .deltaEnergy),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .maxField)
            ]

        case .eulerianSignSym:
            formulation = .eulerian
            potentialSelection = .buriedATWReduced
            alpha = 5.0e-3
            cSym = 0.5
            eulerianParam = .meanAntiStrainP
            initialMuUnfolded = 1.3
            ne = 120
            meshBeta = 0.0
            muScanMin = 1.15
            muScanMax = 3.0
            muMin = 1.15
            muMax = 3.0
            maxPrimaryModes = 1
            maxDepth = 2
            maxTotalBranches = 6
            thetaMu = 1.0
            dsInit = 0.035
            dsMax = 0.08
            maxSteps = 600
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .phiL1),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .energy),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .maxField)
            ]

        case .scalar2DST21Strip:
            formulation = .lagrangian2D
            potential2DSelection = .st21Isotropic
            customFormula2D = "s / (2 + s)"
            lam1 = 0.055
            useElasticFoundation = true
            lam2 = 0.65
            lx2D = 1.0
            ly2D = 0.7
            nx2D = 20
            ny2D = 14
            transverseBC2D = .natural
            loadingThetaDeg2D = 0.0
            muScanMin = 0.85
            muScanMax = 1.25
            muMin = 0.5
            muMax = 2.8
            maxPrimaryModes = 3
            maxDepth = 2
            maxTotalBranches = 10
            traceBothSignsEven = true
            traceBothSignsOdd = false
            traceBothSignsSecondary = true
            autoPinEvenInterior = false
            thetaMu = 0.5
            dsInit = 0.05
            dsMax = 0.14
            maxSteps = 420
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .deltaEnergy),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .transverseNorm),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .maxField)
            ]

        case .scalar2DSquare4Well:
            formulation = .lagrangian2D
            potential2DSelection = .squareFourWell
            customFormula2D = "0.25*(gx^2 - 1)^2 + 0.25*(gy^2 - 1)^2 + c*gx^2*gy^2"
            couplingC2D = 0.25
            lam1 = 0.08
            useElasticFoundation = false
            lam2 = 0.6
            lx2D = 1.0
            ly2D = 0.85
            nx2D = 18
            ny2D = 16
            transverseBC2D = .natural
            loadingThetaDeg2D = 0.0
            muScanMin = -0.05
            muScanMax = 0.75
            muMin = -0.25
            muMax = 1.35
            maxPrimaryModes = 4
            maxDepth = 2
            maxTotalBranches = 10
            traceBothSignsEven = true
            traceBothSignsOdd = false
            traceBothSignsSecondary = true
            autoPinEvenInterior = false
            thetaMu = 0.5
            dsInit = 0.045
            dsMax = 0.12
            maxSteps = 380
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .deltaEnergy),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .transverseNorm),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .maxField)
            ]

        case .scalar2DPeriodicSlip:
            formulation = .lagrangian2D
            potential2DSelection = .periodicSlip
            customFormula2D = "(1 - cos(2*pi*gx)) / (4*pi^2) + 0.5 * mu_y * gy^2"
            muY2D = 0.8
            lam1 = 0.045
            useElasticFoundation = true
            lam2 = 0.55
            lx2D = 1.0
            ly2D = 0.7
            nx2D = 20
            ny2D = 12
            transverseBC2D = .periodic
            loadingThetaDeg2D = 0.0
            muScanMin = 0.24
            muScanMax = 0.76
            muMin = 0.05
            muMax = 1.05
            maxPrimaryModes = 3
            maxDepth = 2
            maxTotalBranches = 10
            traceBothSignsEven = true
            traceBothSignsOdd = false
            traceBothSignsSecondary = true
            autoPinEvenInterior = false
            thetaMu = 0.5
            dsInit = 0.04
            dsMax = 0.10
            maxSteps = 380
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .deltaEnergy),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .transverseNorm),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .maxField)
            ]

        case .scalar2DUniaxialShear:
            formulation = .lagrangian2D
            potential2DSelection = .uniaxialDoubleWell
            customFormula2D = "0.25*(gx^2 - 1)^2 + 0.5*mu_y*gy^2"
            muY2D = 0.6
            lam1 = 0.075
            useElasticFoundation = false
            lam2 = 0.6
            lx2D = 1.0
            ly2D = 0.8
            nx2D = 18
            ny2D = 14
            transverseBC2D = .dirichlet
            loadingThetaDeg2D = 20.0
            muScanMin = -0.05
            muScanMax = 0.70
            muMin = -0.25
            muMax = 1.25
            maxPrimaryModes = 3
            maxDepth = 2
            maxTotalBranches = 8
            traceBothSignsEven = true
            traceBothSignsOdd = false
            traceBothSignsSecondary = true
            autoPinEvenInterior = false
            thetaMu = 0.5
            dsInit = 0.045
            dsMax = 0.12
            maxSteps = 380
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .deltaEnergy),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .transverseNorm),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .maxField)
            ]

        case .pf2DNiCubicAnisotropic:
            formulation = .phaseField2D
            pfKind = .at2
            pfIrreversible = false
            pfPlaneKind = .planeStress
            pfSplit = .cubic
            pfYoungE = 1.0
            pfPoissonNu = 0.28875
            pfCubicTextureF = 0.5
            pfCubicAngleDeg = 0.0
            pfGc = 0.25
            pfEll = 0.05
            pfKRes = 1e-6
            useElasticFoundation = true
            lam2 = 0.85
            pfLoadingKind = .equibiaxial
            pfNotchKind = .none
            pfBCX = .periodic
            pfBCY = .periodic
            pfLx = 0.82
            pfLy = 0.82
            pfNx = 18
            pfNy = 18
            muScanMin = 0.8
            muScanMax = 1.9
            muMin = 0.0
            muMax = 2.8
            maxPrimaryModes = 4
            maxDepth = 1
            maxTotalBranches = 6
            traceBothSignsEven = false
            traceBothSignsOdd = false
            traceBothSignsSecondary = false
            autoPinEvenInterior = false
            thetaMu = 0.5
            dsInit = 0.06
            dsMax = 0.14
            maxSteps = 180
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .deltaEnergy),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .maxDamage),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .morseIndex)
            ]

        case .pf2DAT2UniaxialStrip:
            formulation = .phaseField2D
            pfKind = .at2
            pfIrreversible = false
            pfPlaneKind = .planeStress
            pfSplit = .isotropic
            pfYoungE = 1.0
            pfPoissonNu = 0.25
            pfGc = 0.5
            pfEll = 0.08
            pfKRes = 1e-6
            useElasticFoundation = false
            lam2 = 0.85
            pfLoadingKind = .uniaxialStress
            pfNotchKind = .none
            pfBCX = .dirichlet
            pfBCY = .natural
            pfLx = 1.0
            pfLy = 0.6
            pfNx = 24
            pfNy = 14
            muScanMin = 0.3
            muScanMax = 2.6
            muMin = 0.0
            muMax = 3.2
            maxPrimaryModes = 2
            maxDepth = 1
            maxTotalBranches = 6
            traceBothSignsEven = true
            traceBothSignsOdd = false
            traceBothSignsSecondary = false
            autoPinEvenInterior = false
            thetaMu = 0.5
            dsInit = 0.06
            dsMax = 0.14
            maxSteps = 220
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .deltaEnergy),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .maxDamage),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .crackLength)
            ]

        case .pf2DAT2ThinFilmSubstrate:
            formulation = .phaseField2D
            pfKind = .at2
            pfIrreversible = false
            pfPlaneKind = .planeStress
            pfSplit = .isotropic
            pfYoungE = 1.0
            pfPoissonNu = 0.25
            pfGc = 0.25
            pfEll = 0.055
            pfKRes = 1e-6
            useElasticFoundation = true
            lam2 = 0.65
            pfLoadingKind = .uniaxialStrain
            pfNotchKind = .none
            pfBCX = .periodic
            pfBCY = .periodic
            pfLx = 1.0
            pfLy = 0.6
            pfNx = 24
            pfNy = 12
            muScanMin = 0.3
            muScanMax = 2.8
            muMin = 0.0
            muMax = 3.5
            maxPrimaryModes = 2
            maxDepth = 1
            maxTotalBranches = 6
            traceBothSignsEven = false
            traceBothSignsOdd = false
            traceBothSignsSecondary = false
            autoPinEvenInterior = false
            thetaMu = 0.5
            dsInit = 0.06
            dsMax = 0.14
            maxSteps = 200
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .deltaEnergy),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .maxDamage),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .crackLength)
            ]

        case .pf2DAT1UniaxialStrip:
            formulation = .phaseField2D
            pfKind = .at1
            pfIrreversible = true
            pfPlaneKind = .planeStress
            pfSplit = .isotropic
            pfYoungE = 1.0
            pfPoissonNu = 0.25
            pfGc = 0.5
            pfEll = 0.08
            pfKRes = 1e-6
            useElasticFoundation = false
            lam2 = 0.85
            pfLoadingKind = .uniaxialStress
            pfNotchKind = .none
            pfBCX = .dirichlet
            pfBCY = .natural
            pfLx = 1.0
            pfLy = 0.5
            pfNx = 24
            pfNy = 12
            muScanMin = 0.2
            muScanMax = 2.6
            muMin = 0.0
            muMax = 3.0
            maxPrimaryModes = 2
            maxDepth = 1
            maxTotalBranches = 6
            thetaMu = 0.5
            dsInit = 0.06
            dsMax = 0.14
            maxSteps = 200
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .energy),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .maxDamage),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .crackLength)
            ]

        case .pf2DAT1IrreversibleAmor:
            formulation = .phaseField2D
            pfKind = .at1
            pfIrreversible = true
            pfPlaneKind = .planeStrain
            pfSplit = .amor
            pfYoungE = 1.0
            pfPoissonNu = 0.25
            pfGc = 0.4
            pfEll = 0.06
            pfKRes = 1e-6
            useElasticFoundation = false
            lam2 = 0.85
            pfLoadingKind = .uniaxialStrain
            pfNotchKind = .edgeNotch
            pfBCX = .dirichlet
            pfBCY = .natural
            pfLx = 1.0
            pfLy = 0.6
            pfNx = 32
            pfNy = 18
            muScanMin = 0.0
            muScanMax = 2.4
            muMin = 0.0
            muMax = 2.4
            maxPrimaryModes = 1
            maxDepth = 1
            maxTotalBranches = 4
            thetaMu = 0.5
            dsInit = 0.06
            dsMax = 0.12
            maxSteps = 140
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .energy),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .maxDamage),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .crackLength)
            ]

        case .pf2DPureShearMiehe:
            formulation = .phaseField2D
            pfKind = .at2
            pfIrreversible = true
            pfPlaneKind = .planeStrain
            pfSplit = .miehe
            pfYoungE = 1.0
            pfPoissonNu = 0.25
            pfGc = 0.25
            pfEll = 0.055
            pfKRes = 1e-6
            useElasticFoundation = false
            lam2 = 1.2
            pfLoadingKind = .pureShear
            pfNotchKind = .edgeNotch
            pfBCX = .dirichlet
            pfBCY = .dirichlet
            pfLx = 1.0
            pfLy = 1.0
            pfNx = 24
            pfNy = 24
            muScanMin = 0.0
            muScanMax = 2.8
            muMin = 0.0
            muMax = 2.8
            maxPrimaryModes = 1
            maxDepth = 1
            maxTotalBranches = 4
            thetaMu = 0.5
            dsInit = 0.06
            dsMax = 0.12
            maxSteps = 120
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .energy),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .maxDamage),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .crackLength)
            ]

        case .pf1DReversibleAT2Continuation:
            formulation = .phaseField1D
            pf1DSolverMode = .continuation
            pf1DKind = .at2
            pf1DSplit = .tensionCompression
            pf1DIrreversible = false
            pf1DYoungE = 1.0
            pf1DGc = 0.08
            pf1DEll = 0.05
            pf1DKRes = 1e-6
            pf1DLengthL = 1.0
            pf1DNe = 160
            pf1DBC = .dirichlet
            pf1DSubstrateMode = .stiffWinkler
            lam2 = 0.22
            pf1DInterfaceLaw = .linearElastic
            pf1DNotchKind = .none
            meshBeta = 0.0
            muScanMin = 0.25
            muScanMax = 1.4
            muMin = 0.0
            muMax = 1.8
            maxPrimaryModes = 4
            maxDepth = 2
            maxTotalBranches = 12
            thetaMu = 0.5
            dsInit = 0.04
            dsMax = 0.12
            maxSteps = 400
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .deltaEnergy),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .maxDamage),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .kappaRaw)
            ]

        case .pf1DFreestandingAT1:
            formulation = .phaseField1D
            pf1DSolverMode = .quasiStaticLBFGS
            pf1DKind = .at1
            pf1DSplit = .tensionCompression
            pf1DIrreversible = true
            pf1DYoungE = 1.0
            pf1DGc = 0.1
            pf1DEll = 0.025
            pf1DKRes = 1e-6
            pf1DLengthL = 1.0
            pf1DNe = 200
            pf1DBC = .dirichlet
            pf1DSubstrateMode = .none
            pf1DNotchKind = .centerNotch
            meshBeta = 0.0
            muScanMin = 0.1
            muScanMax = 2.0
            muMin = 0.0
            muMax = 1.8
            pfLBFGSLoadSteps = 60
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .energy),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .maxDamage),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .fractureEnergy)
            ]

        case .pf1DStiffWinklerCascade:
            formulation = .phaseField1D
            pf1DSolverMode = .quasiStaticLBFGS
            pf1DKind = .at1
            pf1DSplit = .tensionCompression
            pf1DIrreversible = true
            pf1DYoungE = 1.0
            pf1DGc = 0.04
            pf1DEll = 0.015
            pf1DKRes = 1e-6
            pf1DLengthL = 1.0
            pf1DNe = 300
            pf1DBC = .dirichlet
            pf1DSubstrateMode = .stiffWinkler
            lam2 = 0.08
            pf1DInterfaceLaw = .linearElastic
            pf1DNotchKind = .none
            pf1DUseGcDisorder = true
            pf1DGcDisorderSigma = 0.08
            pf1DGcCorrelationLength = 0.05
            pf1DGcDisorderSeed = 42
            muScanMin = 0.2
            muScanMax = 3.2
            muMin = 0.0
            muMax = 3.2
            pfLBFGSLoadSteps = 80
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .crackLength),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .fractureEnergy),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .maxDamage)
            ]

        case .pf1DStiffPlasticSlip:
            formulation = .phaseField1D
            pf1DSolverMode = .quasiStaticLBFGS
            pf1DKind = .at1
            pf1DSplit = .tensionCompression
            pf1DIrreversible = true
            pf1DYoungE = 1.0
            pf1DGc = 0.04
            pf1DEll = 0.015
            pf1DKRes = 1e-6
            pf1DLengthL = 1.0
            pf1DNe = 240
            pf1DBC = .dirichlet
            pf1DSubstrateMode = .stiffWinkler
            lam2 = 0.08
            pf1DInterfaceLaw = .elastoplastic
            pf1DInterfaceYieldStress = 1.2
            pf1DInterfaceHardeningH = 0.5
            pf1DNotchKind = .centerNotch
            muScanMin = 0.2
            muScanMax = 2.8
            muMin = 0.0
            muMax = 2.8
            pfLBFGSLoadSteps = 70
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .crackLength),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .elasticEnergy),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .maxDamage)
            ]

        case .pf1DDeformablePlasticBilayer:
            formulation = .phaseField1D
            pf1DSolverMode = .quasiStaticLBFGS
            pf1DSweepDirection = .cyclic
            pf1DKind = .at1
            pf1DSplit = .tensionCompression
            pf1DIrreversible = true
            pf1DYoungE = 1.0
            pf1DGc = 0.05
            pf1DEll = 0.02
            pf1DKRes = 1e-6
            pf1DLengthL = 1.0
            pf1DNe = 200
            pf1DBC = .dirichlet
            pf1DSubstrateMode = .deformableContinuum
            lam2 = 0.1
            pf1DInterfaceLaw = .linearElastic
            pf1DSubLaw = .elastoplastic
            pf1DSubYoungE = 0.25
            pf1DSubThicknessRatio = 3.0
            pf1DSubYieldStress = 0.08
            pf1DSubHardeningH = 0.02
            pf1DNotchKind = .centerNotch
            muScanMin = 0.2
            muScanMax = 2.4
            muMin = 0.0
            muMax = 2.4
            pfLBFGSLoadSteps = 80
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .filmStress),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .maxDamage),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .elasticEnergy)
            ]
        }

        refreshPotentialPreview()
        if autoRun {
            runContinuation()
        }
    }

    public func applyMeasureSuite(_ name: String) {
        switch name {
        case "ST21 Classic":
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .energy),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .deltaEnergy),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .kappaST21)
            ]
        case "Eulerian Classic":
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .phiL1),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .deltaEnergy),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .kappaRaw)
            ]
        case "Asymmetric Ends":
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .leftField),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .rightField),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .midField),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .contrast)
            ]
        case "Stability & Spectrum":
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .kappaRaw),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .kappaH1),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .morseIndex),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .ampS)
            ]
        case "Eulerian Phases":
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .betaS),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .nuS),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .maxField),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .minField)
            ]
        case "2D Scalar Classic":
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .energy),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .deltaEnergy),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .transverseNorm)
            ]
        case "2D Fracture Classic":
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .energy),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .maxDamage),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .crackLength)
            ]
        default:
            break
        }
    }

    /// Called when the user switches Energy Class manually in the sidebar: clears active preset label,
    /// ensures a compatible potential, and updates the BP scan window to bracket the potential's spinodal.
    public func handleFormulationChanged() {
        selectedPreset = nil
        let compat = PotentialSelection.compatible(with: formulation)
        if !compat.contains(potentialSelection) {
            if formulation == .eulerian {
                potentialSelection = (potentialSelection == .st21) ? .st21Eulerian : .buriedATWReduced
            } else {
                potentialSelection = .st21
            }
        }
        if formulation == .lagrangian2D {
            let validScalar: [Field2DDisplayMode] = [.gradNorm, .gx, .gy, .perturbationW, .totalU, .ellipticity]
            if !validScalar.contains(field2DDisplayMode) {
                field2DDisplayMode = .gradNorm
                field2DColormap = Field2DDisplayMode.gradNorm.defaultColormap
            }
        } else if formulation == .phaseField2D {
            let validPF: [Field2DDisplayMode] = [
                .damageAlpha, .vonMises, .psiPlus, .dispMag, .dispU1, .dispU2,
                .toughnessGc, .substrateSlip, .substratePlasticStrain, .substrateVonMises, .conicMode
            ]
            if !validPF.contains(field2DDisplayMode) {
                field2DDisplayMode = .damageAlpha
                field2DColormap = Field2DDisplayMode.damageAlpha.defaultColormap
            }
        }
        syncScanWindowToPotential()
        refreshPotentialPreview()
    }

    /// Called when the user switches Local Potential manually in the sidebar.
    public func handlePotentialChanged() {
        selectedPreset = nil
        if formulation == .lagrangian2D {
            let validScalar: [Field2DDisplayMode] = [.gradNorm, .gx, .gy, .perturbationW, .totalU, .ellipticity]
            if !validScalar.contains(field2DDisplayMode) {
                field2DDisplayMode = .gradNorm
                field2DColormap = Field2DDisplayMode.gradNorm.defaultColormap
            }
        } else if formulation == .phaseField2D {
            let validPF: [Field2DDisplayMode] = [
                .damageAlpha, .vonMises, .psiPlus, .dispMag, .dispU1, .dispU2,
                .toughnessGc, .substrateSlip, .substratePlasticStrain, .substrateVonMises, .conicMode
            ]
            if !validPF.contains(field2DDisplayMode) {
                field2DDisplayMode = .damageAlpha
                field2DColormap = Field2DDisplayMode.damageAlpha.defaultColormap
            }
        }
        syncScanWindowToPotential()
        refreshPotentialPreview()
    }

    /// Keeps `muScanMin..muScanMax`, `muMin..muMax`, and `initialMuUnfolded` aligned with the active potential.
    public func syncScanWindowToPotential() {
        switch potentialSelection {
        case .st21:
            muScanMin = 0.75
            muScanMax = useElasticFoundation ? 1.15 : 1.3
            muMin = 0.1
            muMax = useElasticFoundation ? 4.0 : 12.0
        case .st21Eulerian:
            if eulerianParam == .meanAntiStrainP {
                muScanMin = 1.65
                muScanMax = 3.8
                muMin = 1.2
                muMax = 4.5
            } else {
                muScanMin = 0.25
                muScanMax = 0.60
                muMin = 0.15
                muMax = 0.85
            }
        case .buriedATWReduced:
            if eulerianParam == .meanAntiStrainP {
                muScanMin = 1.1
                muScanMax = 2.9
                muMin = 0.8
                muMax = 3.4
            } else {
                muScanMin = 0.34
                muScanMax = 0.90
                muMin = 0.25
                muMax = 1.1
            }
        case .buriedATWOriginal:
            if eulerianParam == .meanAntiStrainP {
                muScanMin = 1.2
                muScanMax = 3.6
                muMin = 0.8
                muMax = 4.2
            } else {
                muScanMin = 0.26
                muScanMax = 0.80
                muMin = 0.20
                muMax = 1.0
            }
        case .smooth2Well:
            let safeA = max(1.5, twoWellA)
            if let (sM, sP) = Smooth2WellPotential(a: safeA).spinodalInterval {
                if eulerianParam == .meanAntiStrainP {
                    muScanMin = max(0.2, sM - 0.1)
                    muScanMax = sP + 0.2
                    muMin = max(0.1, sM * 0.6)
                    muMax = sP * 1.4
                } else {
                    muScanMin = max(0.05, 1.0 / (sP + 0.2))
                    muScanMax = 1.0 / max(0.2, sM - 0.1)
                    muMin = muScanMin * 0.7
                    muMax = muScanMax * 1.3
                }
            }
        case .custom:
            if case .success(let pot) = resolvePotential(), let (sM, sP) = pot.spinodalInterval {
                if formulation == .eulerian && eulerianParam == .lengthLam {
                    let hi = sP.isFinite ? sP : max(sM + 2.0, 4.0)
                    muScanMin = max(0.05, 1.0 / hi)
                    muScanMax = min(2.0, 1.0 / max(0.1, sM))
                    muMin = max(0.02, muScanMin * 0.7)
                    muMax = muScanMax * 1.4
                } else {
                    muScanMin = sM - 0.05
                    muScanMax = sP.isFinite ? (sP + 0.1) : (sM + 1.5)
                    let span = max(0.5, muScanMax - muScanMin)
                    muMin = formulation == .eulerian ? max(0.05, muScanMin - 0.4 * span) : (muScanMin - 0.5 * span)
                    muMax = muScanMax + 1.5 * span
                }
            }
        }
        // Keep unfolded starting point safely inside the new window
        if initialMuUnfolded < muMin || initialMuUnfolded > muMax {
            initialMuUnfolded = 0.5 * (muScanMin + muScanMax)
        }
    }

    /// Pure, non-mutating potential resolver safe to call anywhere without mutating UI state.
    public func resolvePotential() -> Result<any PotentialFunction, Error> {
        switch potentialSelection {
        case .st21:
            return .success(ST21Potential())
        case .buriedATWReduced:
            return .success(BuriedATWPotential(reduced: true))
        case .buriedATWOriginal:
            return .success(BuriedATWPotential(reduced: false))
        case .smooth2Well:
            return .success(Smooth2WellPotential(a: twoWellA))
        case .st21Eulerian:
            return .success(ST21EulerianPotential())
        case .custom:
            var dict: [String: Double] = [:]
            for item in customParameters {
                let k = item.name.trimmingCharacters(in: .whitespaces)
                if !k.isEmpty { dict[k] = item.value }
            }
            let lowerBound = (formulation == .eulerian) ? 0.0 : -Double.infinity
            let varNames = (formulation == .eulerian) ? ["x", "eta", "u"] : ["x", "eps", "e"]
            let scanMax = max(6.0, muMax)
            do {
                let pot = try CustomExpressionPotential(
                    formula: customFormula,
                    variableNames: varNames,
                    parameters: dict,
                    lowerDomainBound: lowerBound,
                    scanRange: (formulation == .eulerian ? 0.05 : -2.0)...scanMax
                )
                return .success(pot)
            } catch {
                return .failure(error)
            }
        }
    }

    /// Called when the user switches 2D Local Potential manually in the sidebar.
    public func handlePotential2DChanged() {
        selectedPreset = nil
        syncScanWindowTo2DPotential()
        refreshPotentialPreview()
    }

    public func syncScanWindowTo2DPotential() {
        let thetaRad = loadingThetaDeg2D * Double.pi / 180.0
        switch potential2DSelection {
        case .st21Isotropic:
            muScanMin = 0.80
            muScanMax = 1.30
            muMin = 0.40
            muMax = 3.0
        case .squareFourWell:
            muScanMin = -0.05
            muScanMax = 0.75
            muMin = -0.25
            muMax = 1.35
        case .uniaxialDoubleWell:
            muScanMin = -0.05
            muScanMax = 0.70
            muMin = -0.25
            muMax = 1.25
        case .periodicSlip:
            muScanMin = 0.24
            muScanMax = 0.76
            muMin = 0.05
            muMax = 1.05
        case .custom:
            if case .success(let pot) = resolvePotential2D(),
               let (sM, sP) = pot.spinodalInterval(alongTheta: thetaRad, scanRange: -2.0...4.0) {
                muScanMin = sM - 0.08
                muScanMax = min(sM + 1.8, sP + 0.12)
                let span = max(0.5, muScanMax - muScanMin)
                muMin = muScanMin - 0.4 * span
                muMax = muScanMax + 1.2 * span
            }
        }
    }

    /// Pure, non-mutating 2D potential resolver safe to call anywhere.
    public func resolvePotential2D() -> Result<any Potential2DFunction, Error> {
        switch potential2DSelection {
        case .st21Isotropic:
            return .success(ST21Isotropic2DPotential())
        case .uniaxialDoubleWell:
            return .success(UniaxialDoubleWell2DPotential(muY: muY2D.isFinite ? muY2D : 1.0))
        case .squareFourWell:
            return .success(SquareFourWell2DPotential(couplingC: couplingC2D.isFinite ? couplingC2D : 0.25))
        case .periodicSlip:
            return .success(PeriodicSlip2DPotential(muY: muY2D.isFinite ? muY2D : 1.0))
        case .custom:
            var dict: [String: Double] = [:]
            for item in customParameters2D {
                let k = item.name.trimmingCharacters(in: .whitespaces)
                if !k.isEmpty { dict[k] = item.value }
            }
            do {
                let pot = try CustomExpression2DPotential(formula: customFormula2D, parameters: dict)
                return .success(pot)
            } catch {
                return .failure(error)
            }
        }
    }

    /// Recomputes `formulaError`, `formulaWarnings`, and cached preview data outside `View.body`.
    public func refreshPotentialPreview() {
        if formulation == .phaseField1D {
            formulaError = nil
            formulaWarnings = []
            potentialPreview = nil
            spinodalMap2D = nil
            pfStabilityMap = nil
            return
        }
        if formulation == .phaseField2D {
            formulaError = nil
            formulaWarnings = []
            potentialPreview = nil
            spinodalMap2D = nil
            refreshPhaseFieldStabilityPreview()
            return
        }
        pfStabilityMap = nil
        if formulation == .lagrangian2D {
            refreshPotential2DPreview()
            return
        }
        spinodalMap2D = nil
        var warnings: [String] = []
        if potentialSelection == .custom {
            var seenNames: Set<String> = []
            for item in customParameters {
                let k = item.name.trimmingCharacters(in: .whitespaces)
                if !k.isEmpty {
                    if !seenNames.insert(k).inserted {
                        warnings.append("Duplicate parameter name '\(k)' — last value wins.")
                    }
                }
            }
        }

        switch resolvePotential() {
        case .failure(let error):
            formulaError = error.localizedDescription
            formulaWarnings = warnings
            potentialPreview = nil
        case .success(let pot):
            formulaError = nil
            if let customPot = pot as? CustomExpressionPotential {
                warnings.append(contentsOf: customPot.expression.warnings)
            }
            formulaWarnings = warnings
            let xLo: Double
            let xHi: Double
            if formulation == .eulerian {
                xLo = 0.4
                xHi = potentialSelection == .smooth2Well ? max(6.0, twoWellA + 1.2) : 4.2
            } else {
                xLo = -0.5
                xHi = 4.5
            }
            let n = 160
            var xs: [Double] = []
            var ws: [Double] = []
            var dws: [Double] = []
            var ddws: [Double] = []
            xs.reserveCapacity(n)
            for i in 0..<n {
                let x = xLo + (xHi - xLo) * Double(i) / Double(n - 1)
                let ev = pot.evaluate(x)
                xs.append(x)
                ws.append(ev.v)
                dws.append(ev.d1)
                ddws.append(ev.d2)
            }
            potentialPreview = PotentialPreviewData(
                xs: xs, wVals: ws, dwVals: dws, ddwVals: ddws, spinodal: pot.spinodalInterval
            )
        }
    }

    private func refreshPotential2DPreview() {
        potentialPreview = nil
        var warnings: [String] = []
        if potential2DSelection == .custom {
            var seenNames: Set<String> = []
            for item in customParameters2D {
                let k = item.name.trimmingCharacters(in: .whitespaces)
                if !k.isEmpty && !seenNames.insert(k).inserted {
                    warnings.append("Duplicate parameter name '\(k)' — last value wins.")
                }
            }
        }

        switch resolvePotential2D() {
        case .failure(let error):
            formulaError = error.localizedDescription
            formulaWarnings = warnings
            spinodalMap2D = nil
        case .success(let pot):
            formulaError = nil
            if let customPot = pot as? CustomExpression2DPotential {
                warnings.append(contentsOf: customPot.expression.warnings)
            }
            formulaWarnings = warnings
            let gridN = 44
            let gMin = -2.0
            let gMax = 2.0
            var ell = [Double](repeating: 0.0, count: gridN * gridN)
            let denom = Double(gridN - 1)
            for iy in 0..<gridN {
                let gy = gMin + (gMax - gMin) * Double(iy) / denom
                for ix in 0..<gridN {
                    let gx = gMin + (gMax - gMin) * Double(ix) / denom
                    ell[iy * gridN + ix] = pot.minEllipticity(gx, gy)
                }
            }
            let thetaRad = (loadingThetaDeg2D.isFinite ? loadingThetaDeg2D : 0.0) * Double.pi / 180.0
            let raySpin = pot.spinodalInterval(alongTheta: thetaRad, scanRange: -2.0...4.0)
            spinodalMap2D = SpinodalMap2DData(
                gridN: gridN,
                gMin: gMin,
                gMax: gMax,
                minEllipticity: ell,
                thetaRad: thetaRad,
                spinodalAlongRay: raySpin
            )
        }
    }

    public func refreshPhaseFieldStabilityPreview() {
        let safeE = max(1e-6, pfYoungE.isFinite ? pfYoungE : 1.0)
        let minNu = (pfSplit == .miehe) ? 0.0 : -0.95
        let safeNu = min(0.499, max(minNu, pfPoissonNu.isFinite ? pfPoissonNu : 0.25))
        let safeF = min(1.0, max(0.0, pfCubicTextureF.isFinite ? pfCubicTextureF : 0.0))
        let safePhi = pfCubicAngleDeg.isFinite ? pfCubicAngleDeg : 0.0
        let sc11 = max(1e-6, pfCubicC11.isFinite ? pfCubicC11 : 247.0)
        let sc44 = max(1e-6, pfCubicC44.isFinite ? pfCubicC44 : 122.0)
        let sc12 = min(0.995 * sc11, max(-0.495 * sc11, pfCubicC12.isFinite ? pfCubicC12 : 153.0))
        let safeGc = max(1e-6, pfGc.isFinite ? pfGc : 0.5)
        let safeEll = max(1e-4, pfEll.isFinite ? pfEll : 0.08)
        let safeKRes = max(0.0, min(0.1, pfKRes.isFinite ? pfKRes : 1e-6))
        let safeLam2 = max(1e-4, lam2.isFinite ? lam2 : 0.35)
        let kFound = useElasticFoundation ? (1.0 / (safeLam2 * safeLam2)) : 0.0

        let mat = ElasticMaterial2D(
            youngE: safeE,
            poissonNu: safeNu,
            planeKind: pfPlaneKind,
            split: pfSplit,
            cubicTextureF: safeF,
            cubicAngleDeg: safePhi,
            cubicSingleCrystal: (sc11, sc12, sc44),
            normalizeCubicByYoungE: pfNormalizeCubicByE
        )
        let e0: (Double, Double, Double)
        switch pfLoadingKind {
        case .uniaxialStress:
            if mat.split.isCubicAnisotropic {
                let c = mat.cubicVoigt
                let det = c.c11 * c.c22 - c.c12 * c.c12
                if abs(det) > 1e-18 {
                    e0 = (1.0, -(c.c22 * c.c01 - c.c12 * c.c02) / det, -(-c.c12 * c.c01 + c.c11 * c.c02) / det)
                } else {
                    e0 = (1.0, -c.c01 / max(1e-12, c.c11), 0.0)
                }
            } else {
                let e22 = (mat.planeKind == .planeStress) ? -mat.poissonNu : (-mat.poissonNu / max(1e-6, 1.0 - mat.poissonNu))
                e0 = (1.0, e22, 0.0)
            }
        case .uniaxialStrain:
            e0 = (1.0, 0.0, 0.0)
        case .equibiaxial:
            e0 = (1.0, 1.0, 0.0)
        case .pureShear:
            e0 = (0.0, 0.0, 2.0)
        case .custom:
            e0 = (
                pfCustomE11.isFinite ? pfCustomE11 : 1.0,
                pfCustomE22.isFinite ? pfCustomE22 : 0.0,
                pfCustomE12.isFinite ? (2.0 * pfCustomE12) : 0.0
            )
        }

        let effectiveIrrev = (pfKind == .at1) ? true : pfIrreversible
        if !useElasticFoundation && pfBCX == .natural && pfBCY == .natural {
            pfStabilityMap = nil
            return
        }
        let safeLx = max(0.05, pfLx.isFinite ? pfLx : 1.0)
        let safeLy = max(0.05, pfLy.isFinite ? pfLy : 0.6)
        pfStabilityMap = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: mat,
            pfKind: pfKind,
            gc: safeGc,
            ell: safeEll,
            kRes: safeKRes,
            kFound: kFound,
            e0: e0,
            overdrive: 0.025,
            gridN: 57,
            irreversible: effectiveIrrev,
            irreversibilityMode: pfIrreversibilityMode,
            finiteDomain: useElasticFoundation ? nil : (safeLx, safeLy, pfBCX, pfBCY)
        )
    }

    /// Auto-size the square T² domain to an exact integer multiple of the fastest-growing wavelength `lambda_growth`
    /// (automatically scaling by `sqrt(2)` when the dominant growth spots lie along ±45° so the `(k, ±k)` diagonal mode matches `q_growth`).
    public func applyGrowthRateWavelength(periods: Int = 1) {
        guard let map = pfStabilityMap, map.isValid, map.hasFiniteWavelength,
              map.lambdaGrowth.isFinite, map.lambdaGrowth > 1e-3 else { return }
        let isDiagonalSpot: Bool = {
            guard let sp = map.peakSpots.first else { return false }
            let qm = hypot(sp.qx, sp.qy)
            guard qm > 1e-9 else { return false }
            return abs(abs(sp.qx) - abs(sp.qy)) < 0.2 * qm
        }()
        let geomFactor = isDiagonalSpot ? sqrt(2.0) : 1.0
        let targetL = Double(max(1, periods)) * geomFactor * map.lambdaGrowth
        let rounded = (targetL * 1000.0).rounded() / 1000.0
        pfLx = max(0.1, rounded)
        pfLy = max(0.1, rounded)
        if map.muThreshold.isFinite {
            let topCrit = (map.irreversible && map.muUnilateral.isFinite) ? max(map.muThreshold, map.muUnilateral) : map.muThreshold
            muMin = min(muMin, max(0.0, ((map.muThreshold * 0.25) * 100.0).rounded() / 100.0))
            muScanMin = max(0.05, ((map.muThreshold * 0.65) * 100.0).rounded() / 100.0)
            muScanMax = ((topCrit * 1.35) * 100.0).rounded() / 100.0
            muMax = max(muMax, ((topCrit * 1.85) * 100.0).rounded() / 100.0)
        }
        noteUserConfigEdit()
    }

    public func buildModel() -> (any VariationalModel)? {
        refreshPotentialPreview()
        if formulation == .phaseField1D {
            if pf1DRequiresLBFGS && pf1DSolverMode != .quasiStaticLBFGS {
                pf1DSolverMode = .quasiStaticLBFGS
            }
            let clampedNe = max(10, min(1000, pf1DNe))
            if clampedNe != pf1DNe { pf1DNe = clampedNe }
            let safeL = max(0.05, pf1DLengthL.isFinite ? pf1DLengthL : 1.0)
            if safeL != pf1DLengthL { pf1DLengthL = safeL }
            let safeE = max(1e-6, pf1DYoungE.isFinite ? pf1DYoungE : 1.0)
            let safeGc = max(1e-7, pf1DGc.isFinite ? pf1DGc : 0.1)
            let safeEll = max(1e-4, pf1DEll.isFinite ? pf1DEll : 0.04)
            let safeKRes = max(1e-9, min(0.05, pf1DKRes.isFinite ? pf1DKRes : 1e-6))
            if pf1DKind == .at1 && !pf1DIrreversible { pf1DIrreversible = true }
            let effectiveIrrev = (pf1DKind == .at1) ? true : pf1DIrreversible
            let safeLam2 = max(1e-4, lam2.isFinite ? lam2 : 0.1)
            let subMat = SubstrateMaterial1D(
                law: pf1DSubLaw,
                youngE: max(1e-6, pf1DSubYoungE.isFinite ? pf1DSubYoungE : 0.25),
                thicknessRatio: max(1e-4, pf1DSubThicknessRatio.isFinite ? pf1DSubThicknessRatio : 3.0),
                yieldStress: max(1e-7, pf1DSubYieldStress.isFinite ? pf1DSubYieldStress : 0.08),
                hardeningH: max(0.0, pf1DSubHardeningH.isFinite ? pf1DSubHardeningH : 0.02)
            )
            return PhaseField1DModel(
                youngE: safeE,
                pfKind: pf1DKind,
                splitKind: pf1DSplit,
                gc: safeGc,
                ell: safeEll,
                kRes: safeKRes,
                substrateMode: pf1DSubstrateMode,
                lam2: pf1DSubstrateMode == .none ? .infinity : safeLam2,
                interfacePlasticity: pf1DSubstrateMode == .none ? .linearElastic : pf1DInterfaceLaw,
                interfaceYieldStress: max(1e-6, pf1DInterfaceYieldStress),
                interfaceHardeningH: max(0.0, pf1DInterfaceHardeningH),
                substrate: subMat,
                irreversible: effectiveIrrev,
                irreversibilityMode: pf1DIrreversibilityMode,
                notchKind: pf1DNotchKind,
                gcDisorderSigma: pf1DUseGcDisorder ? min(1.0, max(0.0, pf1DGcDisorderSigma)) : 0.0,
                gcCorrelationLength: max(1e-3, pf1DGcCorrelationLength),
                gcDisorderSeed: UInt64(bitPattern: Int64(pf1DGcDisorderSeed)),
                ne: clampedNe,
                lengthL: safeL,
                bc: pf1DBC,
                meshBeta: 0.0,
                meshCenterGraded: false
            )
        }
        if formulation == .phaseField2D {
            if useElasticFoundation && pfUseBilayerSubstrate && pfSolverMode != .quasiStaticLBFGS {
                pfSolverMode = .quasiStaticLBFGS
            }
            let minNx = (pfBCX == .periodic) ? 3 : 4
            let minNy = (pfBCY == .periodic) ? 3 : 4
            let maxMesh = (pfSolverMode == .quasiStaticLBFGS) ? 1024 : 64
            let clampedNx = max(minNx, min(maxMesh, pfNx))
            if clampedNx != pfNx { pfNx = clampedNx }
            let clampedNy = max(minNy, min(maxMesh, pfNy))
            if clampedNy != pfNy { pfNy = clampedNy }
            let safeLx = max(0.05, pfLx.isFinite ? pfLx : 1.0)
            if safeLx != pfLx { pfLx = safeLx }
            let safeLy = max(0.05, pfLy.isFinite ? pfLy : 0.6)
            if safeLy != pfLy { pfLy = safeLy }
            if pfKind == .at1 && !pfIrreversible { pfIrreversible = true }
            let effectiveIrrev = (pfKind == .at1) ? true : pfIrreversible
            let safeE = max(1e-6, pfYoungE.isFinite ? pfYoungE : 1.0)
            if safeE != pfYoungE { pfYoungE = safeE }
            let minNu = (pfSplit == .miehe) ? 0.0 : -0.95
            let safeNu = min(0.499, max(minNu, pfPoissonNu.isFinite ? pfPoissonNu : 0.25))
            if safeNu != pfPoissonNu { pfPoissonNu = safeNu }
            let safeGc = max(1e-6, pfGc.isFinite ? pfGc : 0.5)
            if safeGc != pfGc { pfGc = safeGc }
            let safeEll = max(1e-4, pfEll.isFinite ? pfEll : 0.08)
            if safeEll != pfEll { pfEll = safeEll }
            let safeKRes = max(0.0, min(0.1, pfKRes.isFinite ? pfKRes : 1e-6))
            if safeKRes != pfKRes { pfKRes = safeKRes }
            let safeLam2 = max(1e-4, lam2.isFinite ? lam2 : 0.35)
            if useElasticFoundation && safeLam2 != lam2 { lam2 = safeLam2 }
            let effectiveLam2 = useElasticFoundation ? safeLam2 : .infinity

            let safeF = min(1.0, max(0.0, pfCubicTextureF.isFinite ? pfCubicTextureF : 0.0))
            if safeF != pfCubicTextureF { pfCubicTextureF = safeF }
            let safePhi = pfCubicAngleDeg.isFinite ? pfCubicAngleDeg : 0.0
            if safePhi != pfCubicAngleDeg { pfCubicAngleDeg = safePhi }
            let sc11 = max(1e-6, pfCubicC11.isFinite ? pfCubicC11 : 247.0)
            if sc11 != pfCubicC11 { pfCubicC11 = sc11 }
            let sc44 = max(1e-6, pfCubicC44.isFinite ? pfCubicC44 : 122.0)
            if sc44 != pfCubicC44 { pfCubicC44 = sc44 }
            let sc12 = min(0.995 * sc11, max(-0.495 * sc11, pfCubicC12.isFinite ? pfCubicC12 : 153.0))
            if sc12 != pfCubicC12 { pfCubicC12 = sc12 }

            if !pfUseMeshJitter && pfMeshJitter > 1e-4 {
                pfUseMeshJitter = true
            }
            if pfUseMeshJitter && pfMeshJitter < 0.05 {
                pfMeshJitter = max(0.05, min(0.25, pfLastMeshJitter))
            }
            let rawJitter = pfUseMeshJitter ? pfMeshJitter : 0.0
            let safeJitter = min(0.25, max(0.0, rawJitter.isFinite ? rawJitter : 0.0))
            if pfUseMeshJitter && safeJitter != pfMeshJitter { pfMeshJitter = safeJitter }

            let mat = ElasticMaterial2D(
                youngE: safeE,
                poissonNu: safeNu,
                planeKind: pfPlaneKind,
                split: pfSplit,
                cubicTextureF: safeF,
                cubicAngleDeg: safePhi,
                cubicSingleCrystal: (sc11, sc12, sc44),
                normalizeCubicByYoungE: pfNormalizeCubicByE
            )
            let meshQ1 = QuadMesh2D(
                nx: clampedNx,
                ny: clampedNy,
                lx: safeLx,
                ly: safeLy,
                bcX: pfBCX,
                bcY: pfBCY,
                pinRigidModes: !useElasticFoundation,
                meshJitter: safeJitter
            )
            let safeSigmaG = pfUseGcDisorder ? min(1.0, max(0.0, pfGcDisorderSigma.isFinite ? pfGcDisorderSigma : 0.25)) : 0.0
            if pfUseGcDisorder && safeSigmaG != pfGcDisorderSigma { pfGcDisorderSigma = safeSigmaG }
            let safeXiG = max(1e-3, pfGcCorrelationLength.isFinite ? pfGcCorrelationLength : max(2.0 * safeEll, 0.20))
            if pfUseGcDisorder && safeXiG != pfGcCorrelationLength { pfGcCorrelationLength = safeXiG }
            let safePinCount = max(1, min(500, pfPinholeCount))
            if safePinCount != pfPinholeCount { pfPinholeCount = safePinCount }
            let safePinRad = max(0.0, pfPinholeRadius.isFinite ? pfPinholeRadius : safeEll)
            if safePinRad != pfPinholeRadius { pfPinholeRadius = safePinRad }

            let safeSubTauY = max(1e-5, pfSubstrateYieldStress.isFinite ? pfSubstrateYieldStress : 0.5)
            if useElasticFoundation && pfSubstratePlasticity != .linearElastic && safeSubTauY != pfSubstrateYieldStress {
                pfSubstrateYieldStress = safeSubTauY
            }
            let safeSubHardH = max(0.0, pfSubstrateHardeningH.isFinite ? pfSubstrateHardeningH : 0.0)
            if useElasticFoundation && pfSubstratePlasticity != .linearElastic && safeSubHardH != pfSubstrateHardeningH {
                pfSubstrateHardeningH = safeSubHardH
            }

            if useElasticFoundation && pfUseBilayerSubstrate {
                let safeSubE = max(1e-6, pfSubYoungE.isFinite ? pfSubYoungE : 0.25)
                if safeSubE != pfSubYoungE { pfSubYoungE = safeSubE }
                let safeSubNu = min(0.495, max(-0.9, pfSubPoissonNu.isFinite ? pfSubPoissonNu : 0.35))
                if safeSubNu != pfSubPoissonNu { pfSubPoissonNu = safeSubNu }
                let safeSubEta = max(1e-4, pfSubThicknessRatio.isFinite ? pfSubThicknessRatio : 2.0)
                if safeSubEta != pfSubThicknessRatio { pfSubThicknessRatio = safeSubEta }
                let safeSubSigY = max(1e-6, pfSubYieldStress.isFinite ? pfSubYieldStress : 0.15)
                if pfSubLaw == .elastoplasticJ2 && safeSubSigY != pfSubYieldStress { pfSubYieldStress = safeSubSigY }
                let safeSubH = max(0.0, pfSubHardeningH.isFinite ? pfSubHardeningH : 0.0)
                if pfSubLaw == .elastoplasticJ2 && safeSubH != pfSubHardeningH { pfSubHardeningH = safeSubH }

                let subMat = J2SubstrateMaterial2D(
                    law: pfSubLaw,
                    youngE: safeSubE,
                    poissonNu: safeSubNu,
                    planeKind: pfPlaneKind,
                    yieldStress: safeSubSigY,
                    hardeningH: safeSubH,
                    thicknessRatio: safeSubEta
                )
                return BilayerFracture2DModel(
                    material: mat,
                    pfKind: pfKind,
                    gc: safeGc,
                    ell: safeEll,
                    kRes: safeKRes,
                    lam2: effectiveLam2,
                    interfacePlasticity: pfSubstratePlasticity,
                    interfaceYieldStress: safeSubTauY,
                    interfaceHardeningH: safeSubHardH,
                    substrate: subMat,
                    irreversible: effectiveIrrev,
                    irreversibilityMode: pfIrreversibilityMode,
                    loadingKind: pfLoadingKind,
                    customE0: (pfCustomE11, pfCustomE22, pfCustomE12),
                    notchKind: pfNotchKind,
                    gcDisorderSigma: safeSigmaG,
                    gcCorrelationLength: safeXiG,
                    gcDisorderSeed: UInt64(bitPattern: Int64(pfGcDisorderSeed)),
                    pinholeCount: safePinCount,
                    pinholeRadius: safePinRad,
                    pinholeSeed: UInt64(bitPattern: Int64(pfPinholeSeed)),
                    nx: clampedNx,
                    ny: clampedNy,
                    lx: safeLx,
                    ly: safeLy,
                    bcX: pfBCX,
                    bcY: pfBCY,
                    meshJitter: safeJitter
                )
            }

            return PhaseFieldFracture2DModel(
                material: mat,
                pfKind: pfKind,
                gc: safeGc,
                ell: safeEll,
                kRes: safeKRes,
                lam2: effectiveLam2,
                substratePlasticity: useElasticFoundation ? pfSubstratePlasticity : .linearElastic,
                substrateYieldStress: safeSubTauY,
                substrateHardeningH: safeSubHardH,
                irreversible: effectiveIrrev,
                irreversibilityMode: pfIrreversibilityMode,
                loadingKind: pfLoadingKind,
                customE0: (pfCustomE11, pfCustomE22, pfCustomE12),
                notchKind: pfNotchKind,
                gcDisorderSigma: safeSigmaG,
                gcCorrelationLength: safeXiG,
                gcDisorderSeed: UInt64(bitPattern: Int64(pfGcDisorderSeed)),
                pinholeCount: safePinCount,
                pinholeRadius: safePinRad,
                pinholeSeed: UInt64(bitPattern: Int64(pfPinholeSeed)),
                mesh: meshQ1
            )
        }
        if formulation == .lagrangian2D {
            guard case .success(let pot2D) = resolvePotential2D() else { return nil }
            let clampedNx = max(6, min(48, nx2D))
            if clampedNx != nx2D { nx2D = clampedNx }
            let minNy = (transverseBC2D == .periodic) ? 3 : 4
            let clampedNy = max(minNy, min(48, ny2D))
            if clampedNy != ny2D { ny2D = clampedNy }
            let safeLx = max(0.1, lx2D.isFinite ? lx2D : 1.0)
            if safeLx != lx2D { lx2D = safeLx }
            let safeLy = max(0.1, ly2D.isFinite ? ly2D : 0.7)
            if safeLy != ly2D { ly2D = safeLy }
            let safeLam1 = max(1e-4, lam1.isFinite ? lam1 : 0.06)
            if safeLam1 != lam1 { lam1 = safeLam1 }
            let safeLam2 = max(1e-4, lam2.isFinite ? lam2 : 0.65)
            if useElasticFoundation && safeLam2 != lam2 { lam2 = safeLam2 }
            let effectiveLam2 = useElasticFoundation ? safeLam2 : .infinity
            let safeThetaDeg = loadingThetaDeg2D.isFinite ? loadingThetaDeg2D : 0.0
            let mesh2D = BSplineMesh2D(
                nx: clampedNx,
                ny: clampedNy,
                lx: safeLx,
                ly: safeLy,
                transverseBC: transverseBC2D
            )
            return ScalarElasticity2DModel(
                lam1: safeLam1,
                lam2: effectiveLam2,
                loadingTheta: safeThetaDeg * Double.pi / 180.0,
                mesh: mesh2D,
                potential2D: pot2D
            )
        }

        guard case .success(let pot) = resolvePotential() else { return nil }
        let clampedNe = max(20, min(400, ne))
        if clampedNe != ne { ne = clampedNe }
        let safeBeta = max(0.0, min(12.0, meshBeta.isFinite ? meshBeta : 0.0))
        if safeBeta != meshBeta { meshBeta = safeBeta }
        let mesh = HermiteMesh1D(ne: clampedNe, beta: safeBeta, center: meshCenterGraded)
        switch formulation {
        case .lagrangian, .lagrangian2D, .phaseField2D, .phaseField1D:
            let safeLam1 = max(1e-5, lam1.isFinite ? lam1 : 0.0167)
            if safeLam1 != lam1 { lam1 = safeLam1 }
            let safeLam2 = max(1e-4, lam2.isFinite ? lam2 : 0.45)
            if useElasticFoundation && safeLam2 != lam2 { lam2 = safeLam2 }
            let effectiveLam2 = useElasticFoundation ? safeLam2 : .infinity
            return LagrangianST21Model(lam1: safeLam1, lam2: effectiveLam2, mesh: mesh, potential: pot)
        case .eulerian:
            let safeAlpha = max(1e-8, alpha.isFinite ? alpha : 1.2e-3)
            if safeAlpha != alpha { alpha = safeAlpha }
            let safeCSym = max(0.0, cSym.isFinite ? cSym : 0.0)
            if safeCSym != cSym { cSym = safeCSym }
            let safeLam2 = max(1e-4, lam2.isFinite ? lam2 : 0.45)
            if useElasticFoundation && safeLam2 != lam2 { lam2 = safeLam2 }
            let effectiveLam2 = useElasticFoundation ? safeLam2 : .infinity
            return EulerianAntiCrackModel(
                alpha: safeAlpha,
                cSym: safeCSym,
                lam2: effectiveLam2,
                paramKind: eulerianParam,
                mesh: mesh,
                potential: pot
            )
        }
    }

    public func buildExplorerOptions() -> ExplorerOptions {
        var lo = min(muMin, muMax)
        var hi = max(muMin, muMax)
        if !lo.isFinite { lo = formulation == .eulerian ? 0.1 : -1.0 }
        if !hi.isFinite { hi = lo + 2.0 }
        if formulation == .eulerian {
            lo = max(1e-6, lo)
        }
        if hi <= lo + 1e-6 {
            hi = lo + max(0.5, abs(lo) * 0.5)
        }

        var scanLo = min(muScanMin, muScanMax)
        var scanHi = max(muScanMin, muScanMax)
        if !scanLo.isFinite { scanLo = lo }
        if !scanHi.isFinite { scanHi = hi }
        if formulation == .eulerian {
            scanLo = max(1e-6, scanLo)
        }
        if scanHi <= scanLo + 1e-6 {
            scanLo = lo
            scanHi = hi
        }

        let safeMaxSteps = max(50, min(20_000, maxSteps))
        let safeDsInit = max(1e-4, dsInit.isFinite ? dsInit : 0.05)
        let safeDsMax = max(safeDsInit, max(1e-3, dsMax.isFinite ? dsMax : 0.25))
        let safeTheta = max(1e-4, thetaMu.isFinite ? thetaMu : 0.5)
        let safeInitMu = (initialMuUnfolded.isFinite && initialMuUnfolded >= lo && initialMuUnfolded <= hi)
            ? initialMuUnfolded
            : 0.5 * (scanLo + scanHi)

        let cont = ContinuationOptions(
            muMin: lo,
            muMax: hi,
            dsInit: safeDsInit,
            dsMin: 1e-5,
            dsMax: safeDsMax,
            maxSteps: safeMaxSteps,
            thetaMu: safeTheta,
            stopOnReconnect: true,
            computeH1: computeH1,
            refineFolds: true,
            refineMaxwells: true,
            trackedEigsCount: 10
        )
        let clampedLoadSteps = max(4, min(5000, pfLBFGSLoadSteps))
        if clampedLoadSteps != pfLBFGSLoadSteps { pfLBFGSLoadSteps = clampedLoadSteps }
        let irrevSteps: Int? = ((formulation == .phaseField2D && (pfKind == .at1 || pfIrreversible))
            || (formulation == .phaseField1D && (pf1DKind == .at1 || pf1DIrreversible || pf1DRequiresLBFGS))) ? clampedLoadSteps : nil
        return ExplorerOptions(
            muScanMin: scanLo,
            muScanMax: scanHi,
            nScanTrivial: 220,
            maxPrimaryModes: max(1, min(16, maxPrimaryModes)),
            maxDepth: max(1, min(3, maxDepth)),
            maxTotalBranches: max(1, min(60, maxTotalBranches)),
            traceBothSignsForEvenModes: traceBothSignsEven,
            traceBothSignsForOddModes: traceBothSignsOdd,
            traceBothSignsForSecondary: traceBothSignsSecondary,
            deduplicateMirrorTwins: deduplicateMirrorTwins,
            autoPinEvenInteriorModes: autoPinEvenInterior,
            continuation: cont,
            initialMuForNoTrivial: safeInitMu,
            irreversibleLoadSteps: irrevSteps
        )
    }

    public func runContinuation() {
        NSApp?.keyWindow?.makeFirstResponder(nil)
        cancelSolve()
        conicInspection = nil
        guard let model = buildModel() else {
            statusText = formulaError ?? "Invalid model configuration."
            return
        }
        #if VARCONT_DIRECT_LICENSING
        guard DirectLicenseManager.shared.consumeFreeRunIfNeeded() else {
            statusText = "Free trial limit reached (5 of 5 runs used) — activate a license to continue."
            presentSheet(.license)
            return
        }
        #endif
        var expOpts = buildExplorerOptions()
        let strideVal = max(1, min(50, pfInnerFrameStride))
        expOpts.recordInnerHistory = pfRecordInnerSteps
        expOpts.innerFrameStride = strideVal
        expOpts.emitLiveInnerStates = pfLiveInnerPreview

        let isLBFGS2D = (formulation == .phaseField2D && pfSolverMode == .quasiStaticLBFGS)
        let isLBFGS1DElastic = (is1DElasticMode && oneDSolverMode == .quasiStaticLBFGS)
        let isLBFGS1DPF = (formulation == .phaseField1D && effectivePF1DSolverMode == .quasiStaticLBFGS)
        let isLBFGSMode = isLBFGS2D || isLBFGS1DElastic || isLBFGS1DPF
        let lbfgsOpts = PhaseFieldLBFGSOptions(
            muMin: expOpts.continuation.muMin,
            muMax: expOpts.continuation.muMax,
            nLoadSteps: max(4, min(5000, pfLBFGSLoadSteps)),
            backend: pfLBFGSBackend,
            preconditioner: pfLBFGSPreconditioner,
            historyM: max(3, min(40, pfLBFGSHistoryM)),
            maxLBFGSIters: 350,
            gradTol: max(1e-9, min(1e-2, pfLBFGSGradTol.isFinite ? pfLBFGSGradTol : 1e-5)),
            alMaxOuter: 6,
            alConstraintTol: 1e-5,
            noiseAmplitude: max(0.0, min(0.25, pfLBFGSNoiseAmp.isFinite ? pfLBFGSNoiseAmp : 0.01)),
            noiseSeed: UInt64(max(0, pfLBFGSNoiseSeed)),
            computeStability: pfLBFGSComputeStability,
            recordInnerHistory: pfRecordInnerSteps,
            innerFrameStride: strideVal,
            emitLiveInnerStates: pfLiveInnerPreview
        )
        let oneDLBFGSOpts = OneDLBFGSOptions(
            backend: pfLBFGSBackend,
            preconditioner: pfLBFGSPreconditioner,
            muStart: expOpts.continuation.muMin,
            muEnd: expOpts.continuation.muMax,
            sweepDirection: (formulation == .phaseField1D) ? pf1DSweepDirection : oneDSweepDirection,
            nSteps: max(4, min(5000, is1DElasticMode ? oneDLBFGSLoadSteps : pfLBFGSLoadSteps)),
            historyM: max(3, min(40, pfLBFGSHistoryM)),
            maxItersPerStep: 1500,
            gradTol: max(1e-10, min(1e-2, is1DElasticMode ? oneDLBFGSGradTol : pfLBFGSGradTol)),
            alConstraintTol: 1e-5,
            noiseAmplitude: max(0.0, min(0.25, is1DElasticMode ? oneDLBFGSNoiseAmp : pfLBFGSNoiseAmp)),
            noiseSeed: UInt64(max(0, pfLBFGSNoiseSeed)),
            computeStability: is1DElasticMode ? pfLBFGSComputeStability : (pfLBFGSComputeStability && !pf1DRequiresLBFGS && pf1DNe <= 400),
            recordInnerHistory: pfRecordInnerSteps,
            innerFrameStride: strideVal,
            emitLiveInnerStates: pfLiveInnerPreview
        )
        solveGeneration &+= 1
        let gen = solveGeneration

        stopTimelinePlayback()
        innerRecords = []
        innerFrames = []
        inspectingInnerSteps = false
        selectedInnerFrameIndex = 0
        playbackMode = .loadStepsOnly
        liveInnerSnapshot = nil
        liveInnerRecord = nil

        if pfLiveInnerPreview {
            if let pfModel = model as? any PhaseField2DInspectable {
                // Prepare live streaming workspace right away so curves & 2D fields animate live as steps solve
                activeModel = pfModel
                activeContinuationOptions = expOpts.continuation
                activeFormulation = pfModel.formulation
                activeParamLabel = pfModel.parameterLabel
                activeNe = pfModel.referenceElementCount
                field2DShowWireframe = (pfModel.mesh.nx * pfModel.mesh.ny) <= 3600
                let z0 = pfModel.homogeneousState(mu: expOpts.continuation.muMin)
                liveInnerSnapshot = pfModel.spatialSnapshot(wFree: z0, mu: expOpts.continuation.muMin)
                let liveLabel = (pfModel is BilayerFracture2DModel)
                    ? "Live 5-DOF Bilayer L-BFGS"
                    : (isLBFGSMode ? "Live Quasi-Static L-BFGS" : "Live Irreversible Evolution")
                tree = BifurcationTree(branches: [Branch(label: liveLabel, depth: 1, modeN: 1, sign: 1, muStart: expOpts.continuation.muMin)])
            } else if model is PhaseField1DModel || model is any VariationalModel1D {
                activeModel = model
                activeContinuationOptions = expOpts.continuation
                activeFormulation = model.formulation
                activeParamLabel = model.parameterLabel
                activeNe = model.referenceElementCount
                let mu0 = (formulation == .phaseField1D) ? (oneDLBFGSOpts.sweepDirection == .reverse ? oneDLBFGSOpts.muEnd : oneDLBFGSOpts.muStart) : expOpts.continuation.muMin
                let z0 = model.homogeneousState(mu: mu0)
                liveInnerSnapshot = model.spatialSnapshot(wFree: z0, mu: mu0)
                let liveLabel = (model is PhaseField1DModel)
                    ? (isLBFGSMode ? "Live 1D Fracture L-BFGS" : "Live 1D PDAS Evolution")
                    : "Live 1D L-BFGS"
                tree = BifurcationTree(branches: [Branch(label: liveLabel, depth: 1, modeN: 1, sign: 1, muStart: mu0)])
            }
        }

        isSolving = true
        progressFraction = 0.02
        statusText = isLBFGSMode ? "Starting Quasi-Static L-BFGS..." : "Starting VarCont continuation..."

        let throttleLock = NSLock()
        nonisolated(unsafe) var lastPush = Date.distantPast
        let progressCallback: @Sendable (ExplorationProgress) -> Void = { [weak self] prog in
            throttleLock.lock()
            let now = Date()
            let shouldPush = now.timeIntervalSince(lastPush) >= 0.04 || prog.fraction >= 1.0
            if shouldPush { lastPush = now }
            throttleLock.unlock()
            if shouldPush {
                Task { @MainActor [weak self] in
                    guard let self, self.solveGeneration == gen, self.isSolving else { return }
                    self.progressFraction = prog.fraction
                    self.statusText = prog.statusText
                }
            }
        }

        var innerCallback: (@Sendable (InnerStepLiveEvent) -> Void)? = nil
        if pfLiveInnerPreview, let pfModel = model as? any PhaseField2DInspectable {
            let nElems = pfModel.mesh.nx * pfModel.mesh.ny
            let liveInterval: TimeInterval = nElems > 65_536 ? 0.85 : (nElems > 16_384 ? 0.28 : 0.06)
            let liveLock = NSLock()
            nonisolated(unsafe) var lastLiveEmit = Date.distantPast
            innerCallback = { [weak self] (ev: InnerStepLiveEvent) in
                let isMilestone = (ev.completedBranchPoint != nil)
                liveLock.lock()
                let now = Date()
                let shouldEmit = isMilestone || now.timeIntervalSince(lastLiveEmit) >= liveInterval
                if shouldEmit { lastLiveEmit = now }
                liveLock.unlock()
                guard shouldEmit else { return }

                let computedSnap: FieldSnapshot2D?
                if nElems <= 262_144, let z = ev.zFree, z.count == pfModel.nFreeDOFs {
                    computedSnap = pfModel.fieldSnapshot2D(
                        zFree: z,
                        mu: ev.record.mu,
                        nodalSubstrateSlip: ev.substrateSlip,
                        nodalSubstratePlasticStrain: ev.substratePlasticStrain,
                        nodalSubstrateVonMises: ev.substrateVonMises
                    )
                } else if isMilestone, nElems <= 262_144, let bp = ev.completedBranchPoint, bp.w.count == pfModel.nFreeDOFs {
                    computedSnap = pfModel.fieldSnapshot2D(
                        zFree: bp.w,
                        mu: bp.mu,
                        nodalSubstrateSlip: bp.substrateSlip,
                        nodalSubstratePlasticStrain: bp.substratePlasticStrain,
                        nodalSubstrateVonMises: bp.substrateVonMises
                    )
                } else {
                    computedSnap = nil
                }
                let rec = ev.record
                let completedBP = ev.completedBranchPoint
                Task { @MainActor [weak self] in
                    guard let self, self.solveGeneration == gen, self.isSolving else { return }
                    self.liveInnerRecord = rec
                    if let computedSnap {
                        self.liveInnerSnapshot = .field2D(computedSnap)
                    }
                    if let completedBP {
                        if self.tree.branches.isEmpty {
                            self.tree.branches.append(Branch(label: "Live Evolution", depth: 1, modeN: 1, sign: 1, muStart: completedBP.mu))
                        }
                        self.tree.branches[0].points.append(completedBP)
                        self.inspection.pinned = HoverInspectionState.Target(
                            branchID: self.tree.branches[0].id,
                            branchLabel: self.tree.branches[0].label,
                            pointIndex: max(0, self.tree.branches[0].points.count - 1),
                            point: completedBP,
                            colorIndex: 0
                        )
                    }
                }
            }
        }

        var oneDLiveCallback: (@Sendable (Branch, InnerIterationRecord?, InnerMinimizationFrame?) -> Void)? = nil
        var pdas1DLiveCallback: (@Sendable (BifurcationTree) -> Void)? = nil
        if pfLiveInnerPreview {
            let live1DLock = NSLock()
            nonisolated(unsafe) var last1DLiveEmit = Date.distantPast
            let muMinDefault = expOpts.continuation.muMin
            oneDLiveCallback = { [weak self] (br: Branch, rec: InnerIterationRecord?, optFrame: InnerMinimizationFrame?) in
                let isMilestone = (rec == nil)
                live1DLock.lock()
                let now = Date()
                let shouldEmit = isMilestone || now.timeIntervalSince(last1DLiveEmit) >= 0.06
                if shouldEmit { last1DLiveEmit = now }
                live1DLock.unlock()
                guard shouldEmit else { return }

                let optZ = optFrame?.zFree ?? br.points.last?.w
                let optMu = rec?.mu ?? br.points.last?.mu ?? muMinDefault
                var snap: SpatialSnapshot? = nil
                if let z = optZ, z.count == model.nFreeDOFs {
                    if let pf1D = model as? PhaseField1DModel {
                        let slip = optFrame?.substrateSlip ?? br.points.last?.substrateSlip
                        let subP = optFrame?.substratePlasticStrain ?? br.points.last?.substratePlasticStrain
                        snap = .profile1D(pf1D.nodalProfile(wFree: z, mu: optMu, nodalSlip: slip, nodalSubPlastic: subP))
                    } else {
                        snap = model.spatialSnapshot(wFree: z, mu: optMu)
                    }
                }
                let lastBP = isMilestone ? br.points.last : nil
                let brLabel = br.label
                Task { @MainActor [weak self] in
                    guard let self, self.solveGeneration == gen, self.isSolving else { return }
                    if let rec { self.liveInnerRecord = rec }
                    if let snap { self.liveInnerSnapshot = snap }
                    if let lastBP {
                        if self.tree.branches.isEmpty {
                            self.tree.branches.append(Branch(label: brLabel, depth: 1, modeN: 1, sign: 1, muStart: lastBP.mu))
                        }
                        self.tree.branches[0].points.append(lastBP)
                        self.inspection.pinned = HoverInspectionState.Target(
                            branchID: self.tree.branches[0].id,
                            branchLabel: self.tree.branches[0].label,
                            pointIndex: max(0, self.tree.branches[0].points.count - 1),
                            point: lastBP,
                            colorIndex: 0
                        )
                    }
                }
            }

            pdas1DLiveCallback = { [weak self] (liveTree: BifurcationTree) in
                guard let br = liveTree.branches.first, let lastBP = br.points.last else { return }
                let snap: SpatialSnapshot? = (model as? PhaseField1DModel).map { pf1D in
                    .profile1D(pf1D.nodalProfile(
                        wFree: lastBP.w, mu: lastBP.mu,
                        nodalSlip: lastBP.substrateSlip, nodalSubPlastic: lastBP.substratePlasticStrain
                    ))
                }
                Task { @MainActor [weak self] in
                    guard let self, self.solveGeneration == gen, self.isSolving else { return }
                    self.tree = liveTree
                    if let snap { self.liveInnerSnapshot = snap }
                    self.inspection.pinned = HoverInspectionState.Target(
                        branchID: br.id,
                        branchLabel: br.label,
                        pointIndex: max(0, br.points.count - 1),
                        point: lastBP,
                        colorIndex: 0
                    )
                }
            }
        }

        solveTask = Task.detached(priority: .userInitiated) { [weak self] in
            let resultTree: BifurcationTree
            var lbfgsSummary: String? = nil
            var recordedRecs: [InnerIterationRecord] = []
            var recordedFrames: [InnerMinimizationFrame] = []
            if let bilayerModel = model as? BilayerFracture2DModel {
                let (t, st) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(
                    model: bilayerModel, options: lbfgsOpts, onProgress: progressCallback, onInnerEvent: innerCallback
                )
                resultTree = t
                recordedRecs = st.innerRecords
                recordedFrames = st.innerFrames
                let usedBackend: PhaseFieldLBFGSBackend = (lbfgsOpts.backend == .wolfeMTM && !PhaseFieldLBFGSBackend.isWolfeBackendAvailable)
                    ? .nativeSwift
                    : lbfgsOpts.backend
                lbfgsSummary = String(
                    format: "5-DOF %@ · %d steps · %d iters · %d P-refreshes · %.2fs",
                    usedBackend.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.preconditionerRefreshes, st.elapsedSeconds
                )
            } else if let pfModel = model as? PhaseFieldFracture2DModel {
                if isLBFGSMode {
                    let (t, st) = PhaseFieldLBFGSSolver.runQuasiStatic(
                        model: pfModel, options: lbfgsOpts, onProgress: progressCallback, onInnerEvent: innerCallback
                    )
                    resultTree = t
                    recordedRecs = st.innerRecords
                    recordedFrames = st.innerFrames
                    let usedBackend: PhaseFieldLBFGSBackend = (lbfgsOpts.backend == .wolfeMTM && !PhaseFieldLBFGSBackend.isWolfeBackendAvailable)
                        ? .nativeSwift
                        : lbfgsOpts.backend
                    lbfgsSummary = String(
                        format: "%@ · %d steps · %d iters · %d P-refreshes · %.2fs",
                        usedBackend.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.preconditionerRefreshes, st.elapsedSeconds
                    )
                } else if pfModel.irreversible {
                    let tr = PhaseFieldSolvers.runIrreversibleEvolutionWithTrace(
                        model: pfModel, options: expOpts, onProgress: progressCallback, onInnerEvent: innerCallback
                    )
                    resultTree = tr.tree
                    recordedRecs = tr.innerRecords
                    recordedFrames = tr.innerFrames
                } else {
                    resultTree = PhaseFieldSolvers.explore(model: pfModel, options: expOpts, onProgress: progressCallback)
                }
            } else if let pf1DModel = model as? PhaseField1DModel {
                if isLBFGS1DPF {
                    let (t, st) = OneDLBFGSSolver.solvePhaseField1DQuasiStaticLBFGS(
                        model: pf1DModel, options: oneDLBFGSOpts, onProgress: progressCallback, onLivePreview: oneDLiveCallback
                    )
                    resultTree = t
                    recordedRecs = st.innerRecords
                    recordedFrames = st.innerFrames
                    let usedBackend: PhaseFieldLBFGSBackend = (oneDLBFGSOpts.backend == .wolfeMTM && !PhaseFieldLBFGSBackend.isWolfeBackendAvailable)
                        ? .nativeSwift : oneDLBFGSOpts.backend
                    lbfgsSummary = String(
                        format: "1D Fracture %@ · %d steps · %d iters · %.2fs",
                        usedBackend.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.elapsedSeconds
                    )
                } else {
                    resultTree = PhaseField1DSolvers.explore(
                        model: pf1DModel, options: expOpts, onProgress: progressCallback, onLivePreview: pdas1DLiveCallback
                    )
                }
            } else if isLBFGS1DElastic, let m1D = model as? any VariationalModel1D {
                let (t, st) = OneDLBFGSSolver.solveElastic1DQuasiStaticLBFGS(
                    model: m1D, options: oneDLBFGSOpts, onProgress: progressCallback, onLivePreview: oneDLiveCallback
                )
                resultTree = t
                recordedRecs = st.innerRecords
                recordedFrames = st.innerFrames
                let usedBackend: PhaseFieldLBFGSBackend = (oneDLBFGSOpts.backend == .wolfeMTM && !PhaseFieldLBFGSBackend.isWolfeBackendAvailable)
                    ? .nativeSwift : oneDLBFGSOpts.backend
                lbfgsSummary = String(
                    format: "1D %@ · %d steps · %d iters · %.2fs",
                    usedBackend.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.elapsedSeconds
                )
            } else {
                resultTree = RecursiveExplorer.explore(model: model, options: expOpts, onProgress: progressCallback)
            }
            guard !Task.isCancelled else { return }

            let finalRecs = recordedRecs
            let finalFrames = recordedFrames
            await MainActor.run { [weak self] in
                guard let self, self.solveGeneration == gen else { return }
                // Commit model metadata, tree, and inspection state atomically so mesh DOFs always match!
                self.activeModel = model
                self.activeContinuationOptions = expOpts.continuation
                self.activeFormulation = model.formulation
                self.activeParamLabel = model.parameterLabel
                self.activeNe = model.referenceElementCount
                if let pf1D = model as? PhaseField1DModel {
                    switch self.pf1DProfileDisplayMode {
                    case .subPlasticStrain where !pf1D.usesSubstratePlasticHistory:
                        self.pf1DProfileDisplayMode = .damageAndStrain
                    case .interfaceSlip where !pf1D.usesInterfaceSlipHistory:
                        self.pf1DProfileDisplayMode = .damageAndStrain
                    case .toughnessGc where !pf1D.hasHeterogeneousGc:
                        self.pf1DProfileDisplayMode = .damageAndStrain
                    default:
                        break
                    }
                }
                if let pfModel = model as? any PhaseField2DInspectable {
                    self.field2DShowWireframe = (pfModel.mesh.nx * pfModel.mesh.ny) <= 3600
                }
                self.hiddenBranchIDs.removeAll()
                self.inspection.hovered = nil
                self.inspection.pinned = nil
                self.resetAllZooms()

                self.tree = resultTree
                self.innerRecords = finalRecs
                self.innerFrames = finalFrames
                self.selectedInnerFrameIndex = max(0, finalFrames.count - 1)
                self.playbackMode = finalFrames.isEmpty ? .loadStepsOnly : .combined
                self.liveInnerSnapshot = nil
                self.liveInnerRecord = nil
                self.isSolving = false
                self.progressFraction = 1.0
                if let summary = lbfgsSummary {
                    self.statusText = summary
                } else {
                    let ms = String(format: "%.2fs", resultTree.elapsedSeconds)
                    self.statusText = "\(resultTree.branches.count) branches · \(resultTree.secondaryBifurcations.count) secondary BPs · \(ms)"
                }
                if let br = resultTree.branches.first, !br.points.isEmpty {
                    let pickIdx = isLBFGSMode ? (br.points.count - 1) : (br.points.count / 2)
                    self.inspection.pinned = HoverInspectionState.Target(
                        branchID: br.id,
                        branchLabel: br.label,
                        pointIndex: pickIdx,
                        point: br.points[pickIdx],
                        colorIndex: 0
                    )
                }
            }
        }
    }

    public func cancelSolve() {
        solveGeneration &+= 1
        solveTask?.cancel()
        solveTask = nil
        stopTimelinePlayback()
        cancelConicCheck()
        liveInnerSnapshot = nil
        liveInnerRecord = nil
        if isSolving {
            isSolving = false
            statusText = "Cancelled"
        }
    }

    /// 1-click trace from a detected SecondaryBifurcation in the tree inspector.
    public func traceSecondaryBP(_ bp: SecondaryBifurcation, sign: Int) {
        guard !isSolving, let model = activeModel ?? buildModel() else { return }
        #if VARCONT_DIRECT_LICENSING
        guard DirectLicenseManager.shared.canRunContinuation else {
            statusText = "Free trial limit reached (5 of 5 runs used) — activate a license to continue."
            presentSheet(.license)
            return
        }
        #endif
        let contOpts = activeContinuationOptions ?? buildExplorerOptions().continuation
        let existing = tree.branches
        let dedupMirrors = deduplicateMirrorTwins
        solveGeneration &+= 1
        let gen = solveGeneration
        isSolving = true
        progressFraction = 0.25
        statusText = "Tracing secondary branch from \(bp.parentBranchLabel) (\(activeParamLabel) = \(String(format: "%.4f", bp.mu)))..."

        solveTask = Task.detached(priority: .userInitiated) { [weak self] in
            let child = RecursiveExplorer.traceSingleSecondaryBranch(
                model: model, bp: bp, sign: sign, existingBranches: existing, options: contOpts
            )
            var isDup = false
            var newSec: [SecondaryBifurcation] = []
            if let child, child.points.count >= 3, !Task.isCancelled {
                isDup = RecursiveExplorer.isDuplicateBranch(
                    candidate: child, existing: existing, model: model,
                    thetaMu: contOpts.thetaMu, deduplicateMirrors: dedupMirrors
                )
                if !isDup {
                    newSec = RecursiveExplorer.detectSecondaryBifurcations(
                        model: model, branch: child, thetaMu: contOpts.thetaMu,
                        computeH1: contOpts.computeH1
                    )
                }
            }
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.solveGeneration == gen else { return }
                self.isSolving = false
                self.progressFraction = 1.0
                if let child, child.points.count >= 3 {
                    if isDup {
                        self.statusText = "Secondary branch at \(self.activeParamLabel) = \(String(format: "%.4f", bp.mu)) is already traced."
                    } else {
                        self.tree.branches.append(child)
                        self.tree.secondaryBifurcations.append(contentsOf: newSec)
                        if let idx = self.tree.secondaryBifurcations.firstIndex(where: { $0.id == bp.id }) {
                            self.tree.secondaryBifurcations[idx].tracedChildBranchIDs.append(child.id)
                        }
                        self.statusText = "Added \(child.label) (\(child.points.count) pts, \(newSec.count) child BPs)"
                    }
                } else {
                    self.statusText = "Could not switch onto secondary branch at \(self.activeParamLabel) = \(String(format: "%.4f", bp.mu))"
                }
            }
        }
    }

    /// 1-click trace from a trivial BifurcationPoint in the tree inspector.
    public func traceTrivialBP(_ bif: BifurcationPoint, sign: Int, pinMidpoint: Bool) {
        guard !isSolving, let model = activeModel ?? buildModel() else { return }
        #if VARCONT_DIRECT_LICENSING
        guard DirectLicenseManager.shared.canRunContinuation else {
            statusText = "Free trial limit reached (5 of 5 runs used) — activate a license to continue."
            presentSheet(.license)
            return
        }
        #endif
        var contOpts = activeContinuationOptions ?? buildExplorerOptions().continuation
        var pinDOFs: [Int] = bif.suggestedPinDOFs
        if pinMidpoint && !model.defaultGoldstonePinDOFs.isEmpty {
            pinDOFs = model.defaultGoldstonePinDOFs
        }
        contOpts.pinDOFs = pinDOFs
        contOpts.muBifStart = bif.muC
        let existing = tree.branches
        let dedupMirrors = deduplicateMirrorTwins
        solveGeneration &+= 1
        let gen = solveGeneration
        isSolving = true
        progressFraction = 0.25
        let sLabel = sign > 0 ? "+v" : "−v"
        let baseTag = bif.symmetryTag ?? sLabel
        statusText = "Tracing trivial bifurcation n=\(bif.modeN) (\(baseTag))..."

        solveTask = Task.detached(priority: .userInitiated) { [weak self] in
            var traced: Branch? = nil
            if let sw = ContinuationEngine.branchSwitchFromTrivial(
                model: model, bif: bif, sign: sign, delta: 0.03, thetaMu: contOpts.thetaMu, pinDOFs: pinDOFs
            ) {
                let brLabel = (bif.symmetryTag != nil)
                    ? "n=\(bif.modeN) (\(baseTag), \(sLabel))"
                    : "n=\(bif.modeN) (\(sLabel))\(!pinDOFs.isEmpty ? " [pin]" : "")"
                traced = ContinuationEngine.continueBranch(
                    model: model, wStart: sw.w, muStart: sw.mu, tWStart: sw.tW, tMuStart: sw.tMu,
                    label: brLabel,
                    depth: 1, parentBranchID: nil, parentBifurcationID: bif.id,
                    modeN: bif.modeN, sign: sign, options: contOpts
                )
            }
            var isDup = false
            var newSec: [SecondaryBifurcation] = []
            if let traced, traced.points.count >= 3, !Task.isCancelled {
                isDup = RecursiveExplorer.isDuplicateBranch(
                    candidate: traced, existing: existing, model: model,
                    thetaMu: contOpts.thetaMu, deduplicateMirrors: dedupMirrors
                )
                if !isDup {
                    newSec = RecursiveExplorer.detectSecondaryBifurcations(
                        model: model, branch: traced, thetaMu: contOpts.thetaMu,
                        computeH1: contOpts.computeH1
                    )
                }
            }
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.solveGeneration == gen else { return }
                self.isSolving = false
                self.progressFraction = 1.0
                if let traced, traced.points.count >= 3 {
                    if isDup {
                        self.statusText = "Branch n=\(bif.modeN) (\(sLabel)) is already traced."
                    } else {
                        self.tree.branches.append(traced)
                        self.tree.secondaryBifurcations.append(contentsOf: newSec)
                        self.statusText = "Added \(traced.label) (\(traced.points.count) pts, \(newSec.count) secondary BPs)"
                    }
                } else {
                    self.statusText = "Branch switching failed for n=\(bif.modeN) (\(sLabel))"
                }
            }
        }
    }

    public func focusOnSecondaryBP(_ bp: SecondaryBifurcation, index: Int) {
        stopTimelinePlayback()
        inspectingInnerSteps = false
        let colorIdx = tree.branches.firstIndex { $0.id == bp.parentBranchID } ?? 0
        let ptIdx: Int = {
            if let br = tree.branches.first(where: { $0.id == bp.parentBranchID }),
               !br.points.isEmpty {
                return br.points.enumerated().min(by: { abs($0.element.mu - bp.mu) < abs($1.element.mu - bp.mu) })?.offset ?? 0
            }
            return 0
        }()
        let pt = BranchPoint(
            id: bp.id,
            mu: bp.mu,
            w: bp.w,
            energy: bp.energy,
            force: bp.force,
            ampS: bp.ampS,
            kappaRaw: bp.kappaRaw,
            kappaH1: bp.kappaH1,
            nNeg: bp.eigIndex,
            tMu: bp.parentTangentMu,
            isFold: false,
            extra: bp.extra
        )
        inspection.pinned = HoverInspectionState.Target(
            branchID: bp.parentBranchID,
            branchLabel: "S\(index + 1) on \(bp.parentBranchLabel)",
            pointIndex: ptIdx,
            point: pt,
            colorIndex: colorIdx
        )
    }

    public func toggleBranchVisibility(_ id: UUID) {
        if hiddenBranchIDs.contains(id) {
            hiddenBranchIDs.remove(id)
        } else {
            hiddenBranchIDs.insert(id)
        }
    }

    public func resetZoom(panelID: Int) {
        if let idx = panels.firstIndex(where: { $0.id == panelID }) {
            panels[idx].xZoom = nil
            panels[idx].yZoom = nil
        }
    }

    public func resetAllZooms() {
        for idx in panels.indices {
            panels[idx].xZoom = nil
            panels[idx].yZoom = nil
        }
    }

    public func focusOnPoint(_ pt: BranchPoint, branchID: UUID?, label: String) {
        stopTimelinePlayback()
        inspectingInnerSteps = false
        let colorIdx = branchID.flatMap { id in tree.branches.firstIndex { $0.id == id } } ?? 0
        let ptIdx: Int = {
            if let branchID, let br = tree.branches.first(where: { $0.id == branchID }), !br.points.isEmpty {
                if let exact = br.points.firstIndex(where: { $0.id == pt.id }) {
                    return exact
                }
                return br.points.enumerated().min(by: { abs($0.element.mu - pt.mu) < abs($1.element.mu - pt.mu) })?.offset ?? 0
            }
            return 0
        }()
        inspection.pinned = HoverInspectionState.Target(
            branchID: branchID,
            branchLabel: label,
            pointIndex: ptIdx,
            point: pt,
            colorIndex: colorIdx
        )
    }
}
