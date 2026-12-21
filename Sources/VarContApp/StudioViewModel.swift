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

public enum PotentialSelection: String, CaseIterable, Identifiable, Sendable, Codable {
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

public enum DiagramLayoutMode: String, CaseIterable, Identifiable, Sendable, Codable {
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

public enum SidebarInspectorTab: String, CaseIterable, Identifiable, Sendable {
    case physics
    case mesh
    case solver
    case output

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .physics: return "Physics"
        case .mesh: return "Mesh"
        case .solver: return "Solver"
        case .output: return "Output"
        }
    }
    public var icon: String {
        switch self {
        case .physics: return "function"
        case .mesh: return "square.grid.2x2"
        case .solver: return "bolt.fill"
        case .output: return "waveform.path.ecg"
        }
    }
}

public struct NamedParameterItem: Identifiable, Equatable, Sendable, Codable {
    public let id: UUID
    public var name: String
    public var value: Double

    public init(id: UUID = UUID(), name: String, value: Double) {
        self.id = id
        self.name = name
        self.value = value
    }
}

public struct PanelConfig: Identifiable, Equatable, Sendable, Codable {
    public let id: Int
    public var xMeasure: BifurcationMeasure
    public var yMeasure: BifurcationMeasure
    public var xZoom: ClosedRange<Double>? = nil
    public var yZoom: ClosedRange<Double>? = nil

    public init(
        id: Int,
        xMeasure: BifurcationMeasure,
        yMeasure: BifurcationMeasure,
        xZoom: ClosedRange<Double>? = nil,
        yZoom: ClosedRange<Double>? = nil
    ) {
        self.id = id
        self.xMeasure = xMeasure
        self.yMeasure = yMeasure
        self.xZoom = xZoom
        self.yZoom = yZoom
    }

    private enum CodingKeys: String, CodingKey {
        case id, xMeasure, yMeasure, xZoomMin, xZoomMax, yZoomMin, yZoomMax
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        xMeasure = try c.decode(BifurcationMeasure.self, forKey: .xMeasure)
        yMeasure = try c.decode(BifurcationMeasure.self, forKey: .yMeasure)
        if let lo = try c.decodeIfPresent(Double.self, forKey: .xZoomMin),
           let hi = try c.decodeIfPresent(Double.self, forKey: .xZoomMax),
           lo.isFinite, hi.isFinite, lo <= hi {
            xZoom = lo...hi
        } else {
            xZoom = nil
        }
        if let lo = try c.decodeIfPresent(Double.self, forKey: .yZoomMin),
           let hi = try c.decodeIfPresent(Double.self, forKey: .yZoomMax),
           lo.isFinite, hi.isFinite, lo <= hi {
            yZoom = lo...hi
        } else {
            yZoom = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(xMeasure, forKey: .xMeasure)
        try c.encode(yMeasure, forKey: .yMeasure)
        if let xZoom {
            try c.encode(xZoom.lowerBound, forKey: .xZoomMin)
            try c.encode(xZoom.upperBound, forKey: .xZoomMax)
        }
        if let yZoom {
            try c.encode(yZoom.lowerBound, forKey: .yZoomMin)
            try c.encode(yZoom.upperBound, forKey: .yZoomMax)
        }
    }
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
public enum Profile1DDisplayMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case damageAndStrain = "α(X) & ε_f(X)"
    case damageAlpha = "α(X) (Damage)"
    case filmStrain = "ε_f(X) (Film Strain)"
    case displacements = "w_f(X) & w_s(X)"
    case subPlasticStrain = "p_sub(X) (Sub. Plasticity)"
    case interfaceSlip = "p_int(X) (Interface Slip)"
    case toughnessGc = "G_c(X) (Toughness)"

    public var id: String { rawValue }
}

public enum Potential2DSelection: String, CaseIterable, Identifiable, Sendable, Codable {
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
public enum PlaybackTimelineMode: String, CaseIterable, Identifiable, Sendable, Codable {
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
    public var pfDamageLaw: PhaseFieldDamageLawConfig = .standardQuadratic
    public var compiled2DDamageLaw: CompiledDamageLaw {
        CompiledDamageLaw.resolve(
            config: pfDamageLaw,
            pfKind: pfKind,
            youngE: max(1e-6, pfYoungE.isFinite ? pfYoungE : 1.0),
            gc: max(1e-8, pfGc.isFinite ? pfGc : 0.5),
            ell: max(1e-4, pfEll.isFinite ? pfEll : 0.08)
        )
    }
    public var pf2DRequiresIrreversibility: Bool {
        compiled2DDamageLaw.requiresIrreversibility
    }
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
    public var pfUsePolycrystal: Bool = false
    public var pfPolycrystalMode: PolycrystalOrientationMode = .random3D
    public var pfPolycrystalGrainCount: Int = 16
    public var pfPolycrystalMinMisorientationDeg: Double = 10.0
    public var pfPolycrystalGBRatio: Double = 1.0
    public var pfPolycrystalSeed: Int = 42
    public var pfPolycrystalSnapMeshToGB: Bool = false
    public var pfGeometry: MacroscopicGeometryConfig2D = MacroscopicGeometryConfig2D()
    public var pfGc: Double = 0.5
    public var pfUseGcDisorder: Bool = false
    public var pfGcDisorderSigma: Double = 0.25
    public var pfGcCorrelationLength: Double = 0.20
    public var pfGcDisorderSeed: Int = 42
    public var pfEll: Double = 0.08
    public var pfKRes: Double = 1e-6
    public var pfIntactAlphaThreshold: Double = 0.10
    public var pfSubstratePlasticity: SubstratePlasticityKind = .linearElastic
    public var pfSubstrateYieldStress: Double = 0.5
    public var pfSubstrateHardeningH: Double = 0.0
    public var pfUseBilayerSubstrate: Bool = false
    public var pfBilayerFreeFilmEdges: Bool = false
    public var pfSubLaw: ContinuumSubstrateLaw = .elastoplasticJ2
    public var pfSubYoungE: Double = 0.25
    public var pfSubPoissonNu: Double = 0.35
    public var pfSubThicknessRatio: Double = 2.0
    public var pfSubYieldStress: Double = 0.15
    public var pfSubHardeningH: Double = 0.02
    public var pfUseOutOfPlane: Bool = false
    public var pfThicknessHf: Double = 0.06
    public var pfOOPFoundation: OutOfPlaneFoundationKind2D = .bilateralWinkler
    public var pfOOPKPerp: Double = 2.0
    public var pfOOPCohesiveGamma: Double = 0.015
    public var pfOOPContactPenaltyRatio: Double = 50.0
    public var pfOOPDegradeBending: Bool = true
    public var pfOOPImperfection: Double = 1e-3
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
    public var pfMeshJitterSeed: Int = 12345
    public var pfElementTopology: ElementTopology2D = .q1Quad
    public var pfTriRefinementRatio: Double = 3.0
    public var pfSolverMode: PhaseFieldSolverMode = .continuation
    public var pfLBFGSBackend: PhaseFieldLBFGSBackend = PhaseFieldLBFGSBackend.isWolfeBackendAvailable ? .wolfeMTM : .nativeSwift
    public var pfLBFGSPreconditioner: PhaseFieldPreconditionerKind = .adaptiveBlockSPD
    public var pfLBFGSLoadSteps: Int = 48
    public var pfLBFGSHistoryM: Int = 15
    public var pfLBFGSMaxItersPerStep: Int = SimulationModelConfig.defaultLBFGSMaxItersPerStep
    public var pfTRONMaxNewtonIters: Int = SimulationModelConfig.defaultTRONMaxNewtonIters
    public var pfTRONMaxCGIters: Int = SimulationModelConfig.defaultTRONMaxCGIters
    public var pfLBFGSGradTol: Double = 1e-5
    public var pfLBFGSNoiseAmp: Double = 0.01
    public var pfLBFGSNoiseSeed: Int = 42
    public var pfLBFGSComputeStability: Bool = false
    public var pfLBFGSAlgorithm3Escape: Bool = false
    public var pfLiveInnerPreview: Bool = false
    public var pfRecordInnerSteps: Bool = false
    public var pfInnerFrameStride: Int = 5
    public var pfPDASConicStability: Bool = true
    public var pfUseGPUAcceleration: Bool = false
    public var pfAdaptiveLoadStepping: Bool = false

    // 1D Elastic L-BFGS parameters
    public var oneDSolverMode: PhaseFieldSolverMode = .continuation
    public var oneDSweepDirection: OneDSweepDirection = .forward
    public var oneDLBFGSLoadSteps: Int = 80
    public var oneDLBFGSGradTol: Double = 1e-7
    public var oneDLBFGSNoiseAmp: Double = 1e-4

    // 1D Phase-Field Fracture parameters
    public var pf1DSolverMode: PhaseFieldSolverMode = .continuation
    public var pf1DKind: PhaseFieldModelKind = .at2
    public var pf1DDamageLaw: PhaseFieldDamageLawConfig = .standardQuadratic
    public var compiled1DDamageLaw: CompiledDamageLaw {
        CompiledDamageLaw.resolve(
            config: pf1DDamageLaw,
            pfKind: pf1DKind,
            youngE: max(1e-6, pf1DYoungE.isFinite ? pf1DYoungE : 1.0),
            gc: max(1e-7, pf1DGc.isFinite ? pf1DGc : 0.1),
            ell: max(1e-4, pf1DEll.isFinite ? pf1DEll : 0.04)
        )
    }
    public var pf1DRequiresIrreversibility: Bool {
        compiled1DDamageLaw.requiresIrreversibility
    }
    public var pf1DSplit: PhaseField1DSplitKind = .isotropic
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
        if pf1DRequiresLBFGS || pf1DSolverMode == .newtonTR {
            return .quasiStaticLBFGS
        }
        return pf1DSolverMode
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
    public var field2DShowGrainBoundaries: Bool = true
    public var field2DShowCrackOverlay: Bool = true
    public var field2DShowQuiver: Bool = false
    public var field2DShowFFT: Bool = false
    public var field2DFFTLogScale: Bool = true
    public var showLeftInspector: Bool = true
    public var showRightInspector: Bool = true
    public var showAdvancedContinuation: Bool = false
    public var sidebarTab: SidebarInspectorTab = .physics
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
    public var lastSolvedConfig: SimulationModelConfig? = nil
    public var activeContinuationOptions: ContinuationOptions? = nil
    public var activeFormulation: FormulationKind = .lagrangian
    public var activeParamLabel: String = "ε̄"
    public var activeNe: Int = 140
    public var currentProjectURL: URL? = nil
    public var hasUnsavedProjectChanges: Bool = false
    /// Tracks the sweep run ID currently displayed in Main Studio so the Pipeline drift indicator does not false-positive.
    public var loadedSweepRunID: UUID? = nil
    public var windowTitle: String {
        let baseTitle: String
        if let url = currentProjectURL {
            baseTitle = "\(url.lastPathComponent) — VarCont"
        } else {
            baseTitle = "VarCont — Variational Continuation Studio"
        }
        return hasUnsavedProjectChanges ? "\(baseTitle) (Edited)" : baseTitle
    }
    public private(set) var potentialPreview: PotentialPreviewData? = nil
    public private(set) var spinodalMap2D: SpinodalMap2DData? = nil
    public private(set) var pfStabilityMap: PhaseFieldGrowthRateMap2D? = nil

    public struct ConicInspectionReadout: Equatable, Sendable, Codable {
        public let pointID: UUID
        public let lambdaCone: Double
        public let nNegUnconstrained: Int
        public let isStable: Bool
        public let isPurelyBilateral: Bool
        public let gridMode: [Double]
        public let isIncrementalMode: Bool

        private enum CodingKeys: String, CodingKey {
            case pointID, lambdaCone, nNegUnconstrained, isStable, isPurelyBilateral, gridModeData, isIncrementalMode
        }

        public init(
            pointID: UUID,
            lambdaCone: Double,
            nNegUnconstrained: Int,
            isStable: Bool,
            isPurelyBilateral: Bool,
            gridMode: [Double],
            isIncrementalMode: Bool = false
        ) {
            self.pointID = pointID
            self.lambdaCone = lambdaCone
            self.nNegUnconstrained = nNegUnconstrained
            self.isStable = isStable
            self.isPurelyBilateral = isPurelyBilateral
            self.gridMode = gridMode
            self.isIncrementalMode = isIncrementalMode
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            pointID = try c.decode(UUID.self, forKey: .pointID)
            lambdaCone = try c.decode(Double.self, forKey: .lambdaCone)
            nNegUnconstrained = try c.decode(Int.self, forKey: .nNegUnconstrained)
            isStable = try c.decode(Bool.self, forKey: .isStable)
            isPurelyBilateral = try c.decode(Bool.self, forKey: .isPurelyBilateral)
            gridMode = try PackedVectorCodec.unpackDoubles(try c.decode(Data.self, forKey: .gridModeData))
            isIncrementalMode = try c.decodeIfPresent(Bool.self, forKey: .isIncrementalMode) ?? false
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(pointID, forKey: .pointID)
            try c.encode(lambdaCone, forKey: .lambdaCone)
            try c.encode(nNegUnconstrained, forKey: .nNegUnconstrained)
            try c.encode(isStable, forKey: .isStable)
            try c.encode(isPurelyBilateral, forKey: .isPurelyBilateral)
            try c.encode(PackedVectorCodec.packDoubles(gridMode), forKey: .gridModeData)
            try c.encode(isIncrementalMode, forKey: .isIncrementalMode)
        }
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

    /// Jump directly to a load step where Algorithm 3 eigenmode escape fired, optionally switching
    /// the 2D inspector to display the captured pre-escape bifurcation eigenmode `β⁽¹⁾*`.
    public func jumpToEscapeStep(pointIndex: Int, showMode: Bool = true) {
        stopTimelinePlayback()
        if playbackMode == .innerOnly {
            playbackMode = .loadStepsOnly
        }
        guard let (br, colorIdx) = activeInspectedBranchInfo,
              pointIndex >= 0, pointIndex < br.points.count else { return }
        let pt = br.points[pointIndex]
        inspectingInnerSteps = false
        inspection.hovered = nil
        inspection.pinned = HoverInspectionState.Target(
            branchID: br.id,
            branchLabel: br.label,
            pointIndex: pointIndex,
            point: pt,
            colorIndex: colorIdx
        )
        if showMode && pt.escapeEigenmode != nil {
            field2DDisplayMode = .escapeEigenmode
            field2DColormap = .coolwarm
        }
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
                "bcX": pfGeometry.enabled ? "customRules" : pfBCX.rawValue,
                "bcY": pfGeometry.enabled ? "customRules" : pfBCY.rawValue,
                "meshJitter": String(format: "%.4g", pfUseMeshJitter ? pfMeshJitter : 0.0),
                "meshJitterSeed": "\(pfMeshJitterSeed)",
                "gbSnap": "\(pfUsePolycrystal && pfPolycrystalSnapMeshToGB)"
            ]
            if let pfInspect = activeModel as? any PhaseField2DInspectable {
                meshInfo["elements"] = "\(pfInspect.mesh.elementCount)"
                meshInfo["elementTopology"] = pfInspect.mesh.elementTopology.rawValue
                meshInfo["nodes"] = "\(pfInspect.mesh.nNodes)"
                meshInfo["structured"] = "\(pfInspect.mesh.isStructured)"
            }
            let solvedCubicMat: ElasticMaterial2D? = {
                if let m = activeModel as? PhaseFieldFracture2DModel, m.material.split.isCubicAnisotropic { return m.material }
                if let m = activeModel as? BilayerFracture2DModel, m.film.material.split.isCubicAnisotropic { return m.film.material }
                if let m = activeModel as? BucklingFracture2DModel, m.film.material.split.isCubicAnisotropic { return m.film.material }
                return nil
            }()
            let cubMat = solvedCubicMat ?? resolvedCurrentCubicMaterial
            params = [
                "damageModel": pfDamageLaw.overridesDissipation ? pfDamageLaw.shortBadge : pfKind.rawValue,
                "damageLaw": pfDamageLaw.shortBadge,
                "damageLawCw": String(format: "%.6g", compiled2DDamageLaw.cw),
                "irreversible": "\(pf2DRequiresIrreversibility || pfIrreversible)",
                "irreversibilityMode": pfIrreversibilityMode.rawValue,
                "planeElasticity": pfPlaneKind.rawValue,
                "energySplit": pfSplit.rawValue,
                "toughnessGc": String(format: "%.6g", pfGc),
                "lengthScaleEll": String(format: "%.6g", pfEll),
                "residualStiffnessK": String(format: "%.6g", pfKRes),
                "xrdIntactAlphaThreshold": String(format: "%.4g", pfIntactAlphaThreshold),
                "winklerSubstrate": "\(useElasticFoundation)",
                "winklerLambdaS": useElasticFoundation ? String(format: "%.6g", lam2) : "inf",
                "substrateLaw": useElasticFoundation ? pfSubstratePlasticity.rawValue : SubstratePlasticityKind.linearElastic.rawValue,
                "loading": pfLoadingKind.rawValue,
                "notch": pfNotchKind.rawValue,
                "solverMode": pfSolverMode.rawValue,
                "muMin": String(format: "%.6g", muMin),
                "muMax": String(format: "%.6g", muMax)
            ]
            if pfDamageLaw.kind != .standardQuadratic {
                appendDamageLawReceiptFields(pfDamageLaw, into: &params)
            }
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
            if pfUseOutOfPlane {
                params["outOfPlaneBucklingFvK"] = "true"
                params["thicknessHf"] = String(format: "%.6g", pfThicknessHf)
                params["oopFoundation"] = pfOOPFoundation.rawValue
                params["oopKPerp"] = String(format: "%.6g", pfOOPKPerp)
                if pfOOPFoundation == .unilateralCohesiveDelam {
                    params["oopCohesiveGamma"] = String(format: "%.6g", pfOOPCohesiveGamma)
                }
                if pfOOPFoundation == .unilateralContact || pfOOPFoundation == .unilateralCohesiveDelam {
                    params["oopContactPenaltyRatio"] = String(format: "%.6g", pfOOPContactPenaltyRatio)
                }
                params["oopDegradeBending"] = "\(pfOOPDegradeBending)"
                params["oopImperfection"] = String(format: "%.6g", pfOOPImperfection)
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
            if pfUsePolycrystal {
                let p = currentPolycrystalConfig
                params["polycrystal"] = "true"
                params["polycrystalMode"] = p.orientationMode.rawValue
                params["polycrystalGrains"] = "\(p.grainCount)"
                params["polycrystalMinMisorientationDeg"] = String(format: "%.4g", p.minMisorientationDeg)
                params["polycrystalGBRatio"] = String(format: "%.4g", p.gbToughnessRatio)
                params["polycrystalSeed"] = "\(p.seed)"
            }
            if pfGeometry.enabled {
                let nCut = pfGeometry.cutouts.filter(\.enabled).count
                let nCrk = pfGeometry.preCracks.filter(\.enabled).count
                let activeBCs = pfGeometry.bcRules.filter { $0.enabled && $0.kind != .free }
                let bcKinds = activeBCs.map { "\($0.selector.rawValue):\($0.kind.rawValue)" }.joined(separator: ",")
                params["customGeometry"] = "\(pfGeometry.preset.rawValue) (\(pfGeometry.shape.rawValue), cutouts=\(nCut), cracks=\(nCrk), bcs=\(activeBCs.count))"
                params["customGeometryShape"] = pfGeometry.shape.rawValue
                params["customGeometrySnapSDF"] = "\(pfGeometry.snapBoundaryToSDF) (passes=\(pfGeometry.sdfSmoothPasses))"
                if !bcKinds.isEmpty {
                    params["customGeometryBCs"] = bcKinds
                }
                if useElasticFoundation {
                    params["customGeometryFilmBCMode"] = pfGeometry.filmBCMode.rawValue
                    if pfGeometry.filmBCMode == .custom {
                        let activeFilmBCs = pfGeometry.filmBCRules.filter { $0.enabled && $0.kind != .free }
                        let fKinds = activeFilmBCs.map { "\($0.selector.rawValue):\($0.kind.rawValue)" }.joined(separator: ",")
                        if !fKinds.isEmpty {
                            params["customGeometryFilmBCs"] = fKinds
                        }
                    }
                    if pfUseBilayerSubstrate {
                        params["customGeometryBilayerMode"] = pfGeometry.bilayerMode.rawValue
                    }
                }
            } else if useElasticFoundation && pfUseBilayerSubstrate {
                params["bilayerFreeFilmEdges"] = "\(pfBilayerFreeFilmEdges)"
            }
            if pfSplit.isCubicAnisotropic {
                params["crystalPreset"] = pfCubicPreset.rawValue
                params["singleCrystalCij_GPa"] = String(format: "[%.4g, %.4g, %.4g]", cubMat.singleCrystalC11, cubMat.singleCrystalC12, cubMat.singleCrystalC44)
                params["effectiveCij"] = String(format: "[%.6g, %.6g, %.6g]", cubMat.cubicC11, cubMat.cubicC12, cubMat.cubicC44)
                params["zenerAnisotropyA"] = String(format: "%.4f", cubMat.zenerRatio)
                params["cubicTextureF"] = String(format: "%.4f", cubMat.cubicTextureF)
                if !pfUsePolycrystal {
                    params["cubicAngleDeg"] = String(format: "%.4g", cubMat.cubicAngleDeg)
                }
                if cubMat.normalizeCubicByYoungE {
                    params["normalizedByEiso_GPa"] = String(format: "%.4g", cubMat.cubicIsoYoungE)
                    params["effectiveEiso"] = String(format: "%.6g", cubMat.youngE)
                } else {
                    params["normalizedByEiso_GPa"] = "none (legacy unnormalized)"
                    params["effectiveEiso"] = String(format: "%.6g", cubMat.cubicIsoYoungE)
                }
            } else {
                params["isotropicPreset"] = pfIsotropicPreset.rawValue
                params["youngE"] = String(format: "%.6g", pfYoungE)
                params["poissonNu"] = String(format: "%.6g", pfPoissonNu)
            }
            if pfSolverMode == .newtonTR && !pfUseOutOfPlane {
                let posix = Locale(identifier: "en_US_POSIX")
                params["preconditioner"] = pfLBFGSPreconditioner.rawValue
                params["gpuAcceleration"] = "\(pfUseGPUAcceleration)"
                params["adaptiveLoadStepping"] = "\(pfAdaptiveLoadStepping)"
                params["loadSteps"] = "\(pfLBFGSLoadSteps)"
                params["tronMaxNewtonIters"] = "\(max(SimulationModelConfig.minTRONMaxNewtonIters, min(SimulationModelConfig.maxTRONMaxNewtonIters, pfTRONMaxNewtonIters)))"
                params["tronMaxCGIters"] = "\(max(SimulationModelConfig.minTRONMaxCGIters, min(SimulationModelConfig.maxTRONMaxCGIters, pfTRONMaxCGIters)))"
                params["gradTol"] = String(format: "%.3e", locale: posix, pfLBFGSGradTol)
                params["noiseAmp"] = String(format: "%.4g", locale: posix, pfLBFGSNoiseAmp)
                params["noiseSeed"] = "\(pfLBFGSNoiseSeed)"
            } else if pfSolverMode == .quasiStaticLBFGS || pfUseOutOfPlane {
                params["lbfgsBackend"] = pfLBFGSBackend.rawValue
                params["preconditioner"] = pfLBFGSPreconditioner.rawValue
                params["gpuAcceleration"] = "\(pfUseGPUAcceleration)"
                params["adaptiveLoadStepping"] = "\(pfAdaptiveLoadStepping)"
                params["loadSteps"] = "\(pfLBFGSLoadSteps)"
                params["lbfgsHistoryM"] = "\(max(3, min(60, pfLBFGSHistoryM)))"
                params["lbfgsMaxItersPerStep"] = "\(max(SimulationModelConfig.minLBFGSMaxItersPerStep, min(SimulationModelConfig.maxLBFGSMaxItersPerStep, pfLBFGSMaxItersPerStep)))"
                params["gradTol"] = String(format: "%.3e", pfLBFGSGradTol)
                params["noiseAmp"] = String(format: "%.4g", pfLBFGSNoiseAmp)
                params["noiseSeed"] = "\(pfLBFGSNoiseSeed)"
            } else if pfIrreversible || pf2DRequiresIrreversibility || (useElasticFoundation && pfUseBilayerSubstrate) {
                params["loadSteps"] = "\(pfLBFGSLoadSteps)"
                params["pdasDiscreteConicQ1"] = "\(pfPDASConicStability)"
            }
            if let map = pfStabilityMap, map.isValid {
                params["muThreshold_rate"] = String(format: "%.6g", map.muThreshold)
                params["muUnilateral_conic"] = map.muUnilateral.isFinite ? String(format: "%.6g", map.muUnilateral) : "inf"
                params["lambdaGrowth"] = map.hasFiniteWavelength ? String(format: "%.6g", map.lambdaGrowth) : "inf"
                if map.isBilayer {
                    params["stabilityModel"] = map.substrateYielded ? "bilayer5DOF_J2yielded" : "bilayer5DOF"
                }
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
                "damageModel": pf1DDamageLaw.overridesDissipation ? pf1DDamageLaw.shortBadge : pf1DKind.rawValue,
                "damageLaw": pf1DDamageLaw.shortBadge,
                "damageLawCw": String(format: "%.6g", compiled1DDamageLaw.cw),
                "energySplit": pf1DSplit.rawValue,
                "irreversible": "\(pf1DRequiresIrreversibility || pf1DIrreversible)",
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
            if pf1DDamageLaw.kind != .standardQuadratic {
                appendDamageLawReceiptFields(pf1DDamageLaw, into: &params)
            }
            if effectiveSolver == .quasiStaticLBFGS {
                params["lbfgsBackend"] = pfLBFGSBackend.rawValue
                params["lbfgsPreconditioner"] = pfLBFGSPreconditioner.rawValue
                params["lbfgsLoadSteps"] = "\(pfLBFGSLoadSteps)"
                params["lbfgsHistoryM"] = "\(max(3, min(60, pfLBFGSHistoryM)))"
                params["lbfgsMaxItersPerStep"] = "\(max(SimulationModelConfig.minLBFGSMaxItersPerStep, min(SimulationModelConfig.maxLBFGSMaxItersPerStep, pfLBFGSMaxItersPerStep)))"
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
                params["lbfgsHistoryM"] = "\(max(3, min(60, pfLBFGSHistoryM)))"
                params["lbfgsMaxItersPerStep"] = "\(max(SimulationModelConfig.minLBFGSMaxItersPerStep, min(SimulationModelConfig.maxLBFGSMaxItersPerStep, pfLBFGSMaxItersPerStep)))"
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
            pfYoungE = 1.0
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
            youngE: pfSplit.isCubicAnisotropic ? 1.0 : safeE,
            poissonNu: safeNu,
            planeKind: pfPlaneKind,
            split: pfSplit,
            cubicTextureF: safeF,
            cubicAngleDeg: safePhi,
            cubicSingleCrystal: (sc11, sc12, sc44),
            normalizeCubicByYoungE: true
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
        if case .field2D(let base2D) = snap {
            var updated = base2D
            if conicInspection?.pointID == target.point.id {
                updated = updated.withConicMode(conicInspection?.gridMode)
            }
            if let escNodes = target.point.escapeEigenmode,
               let pfModel = model as? any PhaseField2DInspectable {
                let escGrid = pfModel.extractAlphaDisplayGrid(escNodes.map(Double.init))
                updated = updated.withEscapeEigenmode(escGrid)
            }
            snap = .field2D(updated)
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

    @ObservationIgnored private var savedStudioToggleState: (geometry: Bool, polycrystal: Bool, jitter: Bool)? = nil

    public var hasAnyGeometryOrMicrostructureActive: Bool {
        pfGeometry.enabled || pfUsePolycrystal || pfUseMeshJitter
    }

    public func setGeometryOrMicrostructureEnabled(_ enabled: Bool) {
        if enabled {
            if let saved = savedStudioToggleState, (saved.geometry || saved.polycrystal || saved.jitter) {
                pfGeometry.enabled = saved.geometry
                pfUsePolycrystal = saved.polycrystal
                setUseMeshJitter(saved.jitter)
            } else if !hasAnyGeometryOrMicrostructureActive {
                pfGeometry.enabled = true
            }
            savedStudioToggleState = nil
        } else {
            if hasAnyGeometryOrMicrostructureActive {
                savedStudioToggleState = (pfGeometry.enabled, pfUsePolycrystal, pfUseMeshJitter)
            }
            pfGeometry.enabled = false
            pfUsePolycrystal = false
            setUseMeshJitter(false)
        }
        noteUserConfigEdit()
        refreshPotentialPreview()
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

    public func runOnDemandConicCheck(incremental: Bool = true) {
        guard let target = inspection.active else { return }
        let singleModel = activeModel as? PhaseFieldFracture2DModel
        let bilayerModel = activeModel as? BilayerFracture2DModel
        guard singleModel != nil || bilayerModel != nil else { return }

        let ptID = target.point.id
        let muVal = target.point.mu
        let nFree = singleModel?.nFreeDOFs ?? bilayerModel!.nFreeDOFs
        let zUse: [Double]
        if target.point.w.count == nFree {
            zUse = target.point.w
        } else if target.point.w.isEmpty {
            zUse = singleModel?.homogeneousState(mu: muVal) ?? bilayerModel!.homogeneousState(mu: muVal)
        } else {
            return
        }

        let filmModel = singleModel ?? bilayerModel!.film
        let needsHistoryReplay: Bool = {
            if let sm = singleModel { return sm.usesPlasticSubstrateHistory }
            if let bm = bilayerModel { return bm.hasPlasticContinuumSubstrate || bm.usesPlasticSubstrateHistory }
            return false
        }()

        var preStepLB: [Double]? = nil
        var priorStatesForSubHistory: [(w: [Double], mu: Double)] = []
        if let brID = target.branchID,
           let br = tree.branches.first(where: { $0.id == brID }),
           let pIdx = br.points.firstIndex(where: { $0.id == ptID }),
           pIdx > 0 {
            if needsHistoryReplay {
                priorStatesForSubHistory.reserveCapacity(pIdx)
                for j in 0..<pIdx {
                    let ptPrev = br.points[j]
                    if ptPrev.w.count == nFree {
                        priorStatesForSubHistory.append((ptPrev.w, ptPrev.mu))
                    }
                }
            }
            if filmModel.irreversible {
                var lb = filmModel.initialNotchAlphaLowerBound()
                let mesh = filmModel.mesh
                for j in 0..<pIdx {
                    let wPrev = br.points[j].w
                    guard wPrev.count == nFree else { continue }
                    switch filmModel.irreversibilityMode {
                    case .monotoneEverywhere:
                        for nd in 0..<mesh.nNodes {
                            let aPrev = min(1.0, max(lb[nd], wPrev[mesh.alphaNodeToCoupled[nd]]))
                            lb[nd] = aPrev
                        }
                    case .crackSetThreshold:
                        for nd in 0..<mesh.nNodes {
                            let aPrev = min(1.0, max(lb[nd], wPrev[mesh.alphaNodeToCoupled[nd]]))
                            if aPrev >= filmModel.crackLockThreshold {
                                lb[nd] = max(lb[nd], aPrev)
                            }
                        }
                    }
                }
                preStepLB = lb
            }
        } else if filmModel.irreversible {
            preStepLB = filmModel.initialNotchAlphaLowerBound()
        }

        cancelConicCheck()
        let sGen = solveGeneration
        let cGen = conicCheckGeneration
        isCheckingConic = true
        let finalPreStepLB = preStepLB
        let replayStates = priorStatesForSubHistory
        conicCheckTask = Task.detached(priority: .userInitiated) {
            let lambdaVal: Double
            let nNegVal: Int
            let stableVal: Bool
            let bilateralVal: Bool
            let gridMode: [Double]
            if let pfModel = singleModel {
                var preStepSubHistory: SubstratePlasticHistory? = nil
                if pfModel.usesPlasticSubstrateHistory {
                    var subHist = pfModel.makeZeroSubstrateHistory()
                    for item in replayStates {
                        subHist = pfModel.commitSubstrateHistory(zFree: item.w, mu: item.mu, previous: subHist)
                    }
                    preStepSubHistory = subHist
                }
                if incremental {
                    let inc = pfModel.evalIncrementalStability(
                        zFree: zUse,
                        mu: muVal,
                        alphaLower: finalPreStepLB,
                        substrateHistory: preStepSubHistory,
                        kEigenpairs: 6,
                        computeSpectrumWhenStable: true
                    )
                    lambdaVal = inc.eigenvalues.first ?? .nan
                    nNegVal = inc.nNeg
                    stableVal = inc.isIncrementallyStable
                    bilateralVal = true
                    gridMode = pfModel.extractAlphaDisplayGrid(inc.modeDeltaAlpha)
                } else {
                    let res = pfModel.evalDiscreteConicStability(
                        zFree: zUse,
                        mu: muVal,
                        alphaLower: finalPreStepLB,
                        skipWhenUnconstrainedStable: false,
                        substrateHistory: preStepSubHistory
                    )
                    lambdaVal = res.lambdaCone
                    nNegVal = res.nNegUnconstrained
                    stableVal = res.isUnilaterallyStable
                    bilateralVal = res.isPurelyBilateral
                    gridMode = pfModel.extractAlphaDisplayGrid(res.modeDeltaAlpha)
                }
            } else {
                let bm = bilayerModel!
                var preStepSubHistory = bm.hasPlasticContinuumSubstrate
                    ? bm.makeZeroSubstratePlasticHistory()
                    : J2PlasticHistory2D.zero(nGaussPoints: 0)
                var preStepIntHistory: SubstratePlasticHistory? = bm.usesPlasticSubstrateHistory
                    ? bm.makeZeroInterfaceSlipHistory()
                    : nil
                if bm.hasPlasticContinuumSubstrate || bm.usesPlasticSubstrateHistory {
                    for item in replayStates {
                        let committed = bm.commitHistory(
                            zFree: item.w, mu: item.mu,
                            subPlasticHistory: preStepSubHistory, intSlipHistory: preStepIntHistory
                        )
                        preStepSubHistory = committed.substrate
                        preStepIntHistory = committed.interface
                    }
                }
                if incremental {
                    let inc = bm.evalIncrementalStability(
                        zFree: zUse,
                        mu: muVal,
                        alphaLower: finalPreStepLB,
                        subPlasticHistory: preStepSubHistory,
                        intSlipHistory: preStepIntHistory,
                        kEigenpairs: 6,
                        computeSpectrumWhenStable: true
                    )
                    lambdaVal = inc.eigenvalues.first ?? .nan
                    nNegVal = inc.nNeg
                    stableVal = inc.isIncrementallyStable
                    bilateralVal = true
                    gridMode = bm.extractAlphaDisplayGrid(inc.modeDeltaAlpha)
                } else {
                    let res = bm.evalDiscreteConicStability(
                        zFree: zUse,
                        mu: muVal,
                        alphaLower: finalPreStepLB,
                        skipWhenUnconstrainedStable: false,
                        subPlasticHistory: preStepSubHistory,
                        intSlipHistory: preStepIntHistory
                    )
                    lambdaVal = res.lambdaCone
                    nNegVal = res.nNegUnconstrained
                    stableVal = res.isUnilaterallyStable
                    bilateralVal = res.isPurelyBilateral
                    gridMode = bm.extractAlphaDisplayGrid(res.modeDeltaAlpha)
                }
            }
            await MainActor.run {
                guard !Task.isCancelled,
                      self.solveGeneration == sGen,
                      self.conicCheckGeneration == cGen else { return }
                self.isCheckingConic = false
                self.conicCheckTask = nil
                self.conicInspection = ConicInspectionReadout(
                    pointID: ptID,
                    lambdaCone: lambdaVal,
                    nNegUnconstrained: nNegVal,
                    isStable: stableVal,
                    isPurelyBilateral: bilateralVal,
                    gridMode: gridMode,
                    isIncrementalMode: incremental
                )
                if self.inspection.active?.point.id == ptID {
                    self.conicAutoSwitchToken &+= 1
                }
            }
        }
    }

    private var solveTask: Task<Void, Never>? = nil
    public private(set) var solveGeneration: UInt64 = 0
    private var presetSuppressionCount: Int = 0
    public var isSuppressingPresetEdits: Bool { presetSuppressionCount > 0 }

    public var hasExportableData: Bool {
        !tree.branches.isEmpty || !tree.trivialSamples.isEmpty
    }

    public var hasLBFGSConvergenceData: Bool {
        tree.branches.contains {
            $0.points.contains { $0.extra.solverGradNorm.isFinite || $0.extra.solverConverged.isFinite || $0.extra.solverIters.isFinite }
        }
    }

    private nonisolated static func formatLBFGSConvergenceSuffix(_ st: PhaseFieldLBFGSStats) -> String {
        SimulationModelConfig.formatLBFGSConvergenceSuffix(st)
    }

    public func noteUserConfigEdit() {
        if presetSuppressionCount == 0 {
            if selectedPreset != nil {
                selectedPreset = nil
            }
            loadedSweepRunID = nil
            hasUnsavedProjectChanges = true
        }
    }

    // MARK: - Project Save / Load Serialization

    public var currentPolycrystalConfig: PolycrystalConfig2D {
        PolycrystalConfig2D(
            enabled: pfUsePolycrystal,
            orientationMode: pfPolycrystalMode,
            grainCount: pfPolycrystalGrainCount,
            minMisorientationDeg: pfPolycrystalMinMisorientationDeg,
            gbToughnessRatio: pfPolycrystalGBRatio,
            seed: pfPolycrystalSeed,
            snapMeshToGB: pfPolycrystalSnapMeshToGB
        ).sanitized()
    }

    public func captureModelConfig() -> SimulationModelConfig {
        SimulationModelConfig(
            selectedPreset: selectedPreset,
            formulation: formulation,
            potentialSelection: potentialSelection,
            customFormula: customFormula,
            customParameters: customParameters,
            lam1: lam1,
            useElasticFoundation: useElasticFoundation,
            lam2: lam2,
            potential2DSelection: potential2DSelection,
            customFormula2D: customFormula2D,
            customParameters2D: customParameters2D,
            muY2D: muY2D,
            couplingC2D: couplingC2D,
            lx2D: lx2D,
            ly2D: ly2D,
            nx2D: nx2D,
            ny2D: ny2D,
            transverseBC2D: transverseBC2D,
            loadingThetaDeg2D: loadingThetaDeg2D,
            pfKind: pfKind,
            pfIrreversible: pfIrreversible,
            pfIrreversibilityMode: pfIrreversibilityMode,
            pfPlaneKind: pfPlaneKind,
            pfSplit: pfSplit,
            pfIsotropicPreset: pfIsotropicPreset,
            pfNormalizeIsoE: true,
            pfYoungE: 1.0,
            pfPoissonNu: pfPoissonNu,
            pfCubicPreset: pfCubicPreset,
            pfCubicC11: pfCubicC11,
            pfCubicC12: pfCubicC12,
            pfCubicC44: pfCubicC44,
            pfNormalizeCubicByE: true,
            pfCubicTextureF: pfCubicTextureF,
            pfCubicAngleDeg: pfCubicAngleDeg,
            pfPolycrystal: currentPolycrystalConfig,
            pfGeometry: {
                var g = pfGeometry
                if pfUseOutOfPlane { g.elementTopology = .q1Quad }
                return g
            }(),
            pfGc: pfGc,
            pfUseGcDisorder: pfUseGcDisorder,
            pfGcDisorderSigma: pfGcDisorderSigma,
            pfGcCorrelationLength: pfGcCorrelationLength,
            pfGcDisorderSeed: pfGcDisorderSeed,
            pfEll: pfEll,
            pfKRes: pfKRes,
            pfIntactAlphaThreshold: pfIntactAlphaThreshold,
            pfDamageLaw: pfDamageLaw,
            pfSubstratePlasticity: pfSubstratePlasticity,
            pfSubstrateYieldStress: pfSubstrateYieldStress,
            pfSubstrateHardeningH: pfSubstrateHardeningH,
            pfUseBilayerSubstrate: pfUseBilayerSubstrate,
            pfBilayerFreeFilmEdges: pfBilayerFreeFilmEdges,
            pfSubLaw: pfSubLaw,
            pfSubYoungE: pfSubYoungE,
            pfSubPoissonNu: pfSubPoissonNu,
            pfSubThicknessRatio: pfSubThicknessRatio,
            pfSubYieldStress: pfSubYieldStress,
            pfSubHardeningH: pfSubHardeningH,
            pfOutOfPlane: OutOfPlanePlateConfig2D(
                enabled: pfUseOutOfPlane,
                thicknessHf: pfThicknessHf,
                foundationKind: pfOOPFoundation,
                kPerp: pfOOPKPerp,
                cohesiveGamma: pfOOPCohesiveGamma,
                contactPenaltyRatio: pfOOPContactPenaltyRatio,
                degradeBending: pfOOPDegradeBending,
                imperfectionAmp: pfOOPImperfection
            ),
            pfLoadingKind: pfLoadingKind,
            pfCustomE11: pfCustomE11,
            pfCustomE22: pfCustomE22,
            pfCustomE12: pfCustomE12,
            pfNotchKind: pfNotchKind,
            pfPinholeCount: pfPinholeCount,
            pfPinholeRadius: pfPinholeRadius,
            pfPinholeSeed: pfPinholeSeed,
            pfBCX: pfBCX,
            pfBCY: pfBCY,
            pfLx: pfLx,
            pfLy: pfLy,
            pfNx: pfNx,
            pfNy: pfNy,
            pfUseMeshJitter: pfUseMeshJitter,
            pfMeshJitter: pfMeshJitter,
            pfLastMeshJitter: pfLastMeshJitter,
            pfMeshJitterSeed: pfMeshJitterSeed,
            pfElementTopology: pfUseOutOfPlane ? .q1Quad : (pfGeometry.enabled ? pfGeometry.elementTopology : pfElementTopology),
            pfTriRefinementRatio: pfGeometry.enabled ? pfGeometry.triRefinementRatio : pfTriRefinementRatio,
            pfSolverMode: pfSolverMode,
            pfLBFGSBackend: pfLBFGSBackend,
            pfLBFGSPreconditioner: pfLBFGSPreconditioner,
            pfLBFGSLoadSteps: pfLBFGSLoadSteps,
            pfLBFGSHistoryM: pfLBFGSHistoryM,
            pfLBFGSMaxItersPerStep: max(
                SimulationModelConfig.minLBFGSMaxItersPerStep,
                min(SimulationModelConfig.maxLBFGSMaxItersPerStep, pfLBFGSMaxItersPerStep)
            ),
            pfTRONMaxNewtonIters: max(
                SimulationModelConfig.minTRONMaxNewtonIters,
                min(SimulationModelConfig.maxTRONMaxNewtonIters, pfTRONMaxNewtonIters)
            ),
            pfTRONMaxCGIters: max(
                SimulationModelConfig.minTRONMaxCGIters,
                min(SimulationModelConfig.maxTRONMaxCGIters, pfTRONMaxCGIters)
            ),
            pfLBFGSGradTol: pfLBFGSGradTol,
            pfLBFGSNoiseAmp: pfLBFGSNoiseAmp,
            pfLBFGSNoiseSeed: pfLBFGSNoiseSeed,
            pfLBFGSComputeStability: pfLBFGSComputeStability,
            pfLBFGSAlgorithm3Escape: pfLBFGSAlgorithm3Escape,
            pfLiveInnerPreview: pfLiveInnerPreview,
            pfRecordInnerSteps: pfRecordInnerSteps,
            pfInnerFrameStride: pfInnerFrameStride,
            pfPDASConicStability: pfPDASConicStability,
            pfUseGPUAcceleration: pfUseGPUAcceleration,
            pfAdaptiveLoadStepping: pfAdaptiveLoadStepping,
            oneDSolverMode: oneDSolverMode,
            oneDSweepDirection: oneDSweepDirection,
            oneDLBFGSLoadSteps: oneDLBFGSLoadSteps,
            oneDLBFGSGradTol: oneDLBFGSGradTol,
            oneDLBFGSNoiseAmp: oneDLBFGSNoiseAmp,
            pf1DSolverMode: pf1DSolverMode,
            pf1DKind: pf1DKind,
            pf1DDamageLaw: pf1DDamageLaw,
            pf1DSplit: pf1DSplit,
            pf1DIrreversible: pf1DIrreversible,
            pf1DIrreversibilityMode: pf1DIrreversibilityMode,
            pf1DYoungE: pf1DYoungE,
            pf1DGc: pf1DGc,
            pf1DEll: pf1DEll,
            pf1DKRes: pf1DKRes,
            pf1DLengthL: pf1DLengthL,
            pf1DNe: pf1DNe,
            pf1DBC: pf1DBC,
            pf1DSubstrateMode: pf1DSubstrateMode,
            pf1DInterfaceLaw: pf1DInterfaceLaw,
            pf1DInterfaceYieldStress: pf1DInterfaceYieldStress,
            pf1DInterfaceHardeningH: pf1DInterfaceHardeningH,
            pf1DSubLaw: pf1DSubLaw,
            pf1DSubYoungE: pf1DSubYoungE,
            pf1DSubThicknessRatio: pf1DSubThicknessRatio,
            pf1DSubYieldStress: pf1DSubYieldStress,
            pf1DSubHardeningH: pf1DSubHardeningH,
            pf1DNotchKind: pf1DNotchKind,
            pf1DUseGcDisorder: pf1DUseGcDisorder,
            pf1DGcDisorderSigma: pf1DGcDisorderSigma,
            pf1DGcCorrelationLength: pf1DGcCorrelationLength,
            pf1DGcDisorderSeed: pf1DGcDisorderSeed,
            pf1DSweepDirection: pf1DSweepDirection,
            alpha: alpha,
            cSym: cSym,
            eulerianParam: eulerianParam,
            twoWellA: twoWellA,
            initialMuUnfolded: initialMuUnfolded,
            ne: ne,
            meshBeta: meshBeta,
            meshCenterGraded: meshCenterGraded,
            muScanMin: muScanMin,
            muScanMax: muScanMax,
            muMin: muMin,
            muMax: muMax,
            maxPrimaryModes: maxPrimaryModes,
            maxDepth: maxDepth,
            maxTotalBranches: maxTotalBranches,
            traceBothSignsEven: traceBothSignsEven,
            traceBothSignsOdd: traceBothSignsOdd,
            traceBothSignsSecondary: traceBothSignsSecondary,
            deduplicateMirrorTwins: deduplicateMirrorTwins,
            autoPinEvenInterior: autoPinEvenInterior,
            computeH1: computeH1,
            thetaMu: thetaMu,
            dsInit: dsInit,
            dsMax: dsMax,
            maxSteps: maxSteps
        )
    }

    public func applyModelConfig(_ c: SimulationModelConfig) {
        selectedPreset = c.selectedPreset
        formulation = c.formulation
        potentialSelection = c.potentialSelection
        customFormula = c.customFormula
        customParameters = c.customParameters
        lam1 = c.lam1
        useElasticFoundation = c.useElasticFoundation
        lam2 = c.lam2
        potential2DSelection = c.potential2DSelection
        customFormula2D = c.customFormula2D
        customParameters2D = c.customParameters2D
        muY2D = c.muY2D
        couplingC2D = c.couplingC2D
        lx2D = c.lx2D
        ly2D = c.ly2D
        nx2D = c.nx2D
        ny2D = c.ny2D
        transverseBC2D = c.transverseBC2D
        loadingThetaDeg2D = c.loadingThetaDeg2D
        pfKind = c.pfKind
        pfDamageLaw = c.pfDamageLaw ?? .standardQuadratic
        pfIrreversible = c.pfIrreversible
        pfIrreversibilityMode = c.pfIrreversibilityMode
        pfPlaneKind = c.pfPlaneKind
        pfSplit = c.pfSplit
        pfIsotropicPreset = c.pfIsotropicPreset
        pfNormalizeIsoE = true
        pfYoungE = 1.0
        pfPoissonNu = c.pfPoissonNu
        pfCubicPreset = c.pfCubicPreset
        pfCubicC11 = c.pfCubicC11
        pfCubicC12 = c.pfCubicC12
        pfCubicC44 = c.pfCubicC44
        pfNormalizeCubicByE = true
        pfCubicTextureF = c.pfCubicTextureF
        pfCubicAngleDeg = c.pfCubicAngleDeg
        if let poly = c.pfPolycrystal {
            let sp = poly.sanitized()
            pfUsePolycrystal = sp.enabled
            pfPolycrystalMode = sp.orientationMode
            pfPolycrystalGrainCount = sp.grainCount
            pfPolycrystalMinMisorientationDeg = sp.minMisorientationDeg
            pfPolycrystalGBRatio = sp.gbToughnessRatio
            pfPolycrystalSeed = sp.seed
            pfPolycrystalSnapMeshToGB = sp.snapMeshToGB
        } else {
            let dPoly = PolycrystalConfig2D()
            pfUsePolycrystal = false
            pfPolycrystalMode = dPoly.orientationMode
            pfPolycrystalGrainCount = dPoly.grainCount
            pfPolycrystalMinMisorientationDeg = dPoly.minMisorientationDeg
            pfPolycrystalGBRatio = dPoly.gbToughnessRatio
            pfPolycrystalSeed = dPoly.seed
            pfPolycrystalSnapMeshToGB = dPoly.snapMeshToGB
        }
        pfGeometry = c.pfGeometry ?? MacroscopicGeometryConfig2D()
        pfGc = c.pfGc
        pfUseGcDisorder = c.pfUseGcDisorder
        pfGcDisorderSigma = c.pfGcDisorderSigma
        pfGcCorrelationLength = c.pfGcCorrelationLength
        pfGcDisorderSeed = c.pfGcDisorderSeed
        pfEll = c.pfEll
        pfKRes = c.pfKRes
        pfIntactAlphaThreshold = min(0.99, max(0.01, (c.pfIntactAlphaThreshold ?? 0.10).isFinite ? (c.pfIntactAlphaThreshold ?? 0.10) : 0.10))
        pfSubstratePlasticity = c.pfSubstratePlasticity
        pfSubstrateYieldStress = c.pfSubstrateYieldStress
        pfSubstrateHardeningH = c.pfSubstrateHardeningH
        pfUseBilayerSubstrate = c.pfUseBilayerSubstrate
        pfBilayerFreeFilmEdges = c.pfBilayerFreeFilmEdges ?? false
        pfSubLaw = c.pfSubLaw
        pfSubYoungE = c.pfSubYoungE
        pfSubPoissonNu = c.pfSubPoissonNu
        pfSubThicknessRatio = c.pfSubThicknessRatio
        pfSubYieldStress = c.pfSubYieldStress
        pfSubHardeningH = c.pfSubHardeningH
        if let oop = c.pfOutOfPlane {
            pfUseOutOfPlane = oop.enabled
            pfThicknessHf = oop.thicknessHf
            pfOOPFoundation = oop.foundationKind
            pfOOPKPerp = oop.kPerp
            pfOOPCohesiveGamma = oop.cohesiveGamma
            pfOOPContactPenaltyRatio = oop.contactPenaltyRatio
            pfOOPDegradeBending = oop.degradeBending
            pfOOPImperfection = oop.imperfectionAmp
        } else {
            let d = OutOfPlanePlateConfig2D()
            pfUseOutOfPlane = false
            pfThicknessHf = d.thicknessHf
            pfOOPFoundation = d.foundationKind
            pfOOPKPerp = d.kPerp
            pfOOPCohesiveGamma = d.cohesiveGamma
            pfOOPContactPenaltyRatio = d.contactPenaltyRatio
            pfOOPDegradeBending = d.degradeBending
            pfOOPImperfection = d.imperfectionAmp
        }
        pfLoadingKind = c.pfLoadingKind
        pfCustomE11 = c.pfCustomE11
        pfCustomE22 = c.pfCustomE22
        pfCustomE12 = c.pfCustomE12
        pfNotchKind = c.pfNotchKind
        pfPinholeCount = c.pfPinholeCount
        pfPinholeRadius = c.pfPinholeRadius
        pfPinholeSeed = c.pfPinholeSeed
        pfBCX = c.pfBCX
        pfBCY = c.pfBCY
        pfLx = c.pfLx
        pfLy = c.pfLy
        pfNx = c.pfNx
        pfNy = c.pfNy
        pfUseMeshJitter = c.pfUseMeshJitter
        pfMeshJitter = c.pfMeshJitter
        pfLastMeshJitter = c.pfLastMeshJitter
        let legacyDefaultJitterSeed = (c.useElasticFoundation && c.pfUseBilayerSubstrate && c.pfGeometry?.enabled != true) ? 42 : 12345
        pfMeshJitterSeed = c.pfMeshJitterSeed ?? legacyDefaultJitterSeed
        let effTopo: ElementTopology2D = pfUseOutOfPlane ? .q1Quad : ((c.pfGeometry?.enabled == true ? c.pfGeometry?.elementTopology : c.pfElementTopology) ?? .q1Quad)
        let effRatio: Double = (c.pfGeometry?.enabled == true ? c.pfGeometry?.triRefinementRatio : c.pfTriRefinementRatio) ?? 3.0
        pfElementTopology = effTopo
        pfTriRefinementRatio = effRatio
        pfGeometry.elementTopology = effTopo
        pfGeometry.triRefinementRatio = effRatio
        savedStudioToggleState = nil
        pfSolverMode = (pfUseOutOfPlane && c.pfSolverMode == .newtonTR) ? .quasiStaticLBFGS : c.pfSolverMode
        pfLBFGSBackend = c.pfLBFGSBackend
        pfLBFGSPreconditioner = c.pfLBFGSPreconditioner
        pfLBFGSLoadSteps = c.pfLBFGSLoadSteps
        pfLBFGSHistoryM = c.pfLBFGSHistoryM
        pfLBFGSMaxItersPerStep = c.clampedLBFGSMaxItersPerStep
        pfTRONMaxNewtonIters = c.clampedTRONMaxNewtonIters
        pfTRONMaxCGIters = c.clampedTRONMaxCGIters
        pfLBFGSGradTol = c.pfLBFGSGradTol
        pfLBFGSNoiseAmp = c.pfLBFGSNoiseAmp
        pfLBFGSNoiseSeed = c.pfLBFGSNoiseSeed
        pfLBFGSComputeStability = c.pfLBFGSComputeStability
        pfLBFGSAlgorithm3Escape = c.pfLBFGSAlgorithm3Escape ?? false
        pfLiveInnerPreview = c.pfLiveInnerPreview
        pfRecordInnerSteps = c.pfRecordInnerSteps
        pfInnerFrameStride = c.pfInnerFrameStride
        pfPDASConicStability = c.pfPDASConicStability ?? true
        pfUseGPUAcceleration = c.pfUseGPUAcceleration ?? false
        pfAdaptiveLoadStepping = c.pfAdaptiveLoadStepping ?? false
        oneDSolverMode = (c.oneDSolverMode == .newtonTR) ? .quasiStaticLBFGS : c.oneDSolverMode
        oneDSweepDirection = c.oneDSweepDirection
        oneDLBFGSLoadSteps = c.oneDLBFGSLoadSteps
        oneDLBFGSGradTol = c.oneDLBFGSGradTol
        oneDLBFGSNoiseAmp = c.oneDLBFGSNoiseAmp
        pf1DSolverMode = (c.pf1DSolverMode == .newtonTR) ? .quasiStaticLBFGS : c.pf1DSolverMode
        pf1DKind = c.pf1DKind
        pf1DDamageLaw = c.pf1DDamageLaw ?? .standardQuadratic
        pf1DSplit = c.pf1DSplit
        pf1DIrreversible = c.pf1DIrreversible
        pf1DIrreversibilityMode = c.pf1DIrreversibilityMode
        pf1DYoungE = c.pf1DYoungE
        pf1DGc = c.pf1DGc
        pf1DEll = c.pf1DEll
        pf1DKRes = c.pf1DKRes
        pf1DLengthL = c.pf1DLengthL
        pf1DNe = c.pf1DNe
        pf1DBC = c.pf1DBC
        pf1DSubstrateMode = c.pf1DSubstrateMode
        pf1DInterfaceLaw = c.pf1DInterfaceLaw
        pf1DInterfaceYieldStress = c.pf1DInterfaceYieldStress
        pf1DInterfaceHardeningH = c.pf1DInterfaceHardeningH
        pf1DSubLaw = c.pf1DSubLaw
        pf1DSubYoungE = c.pf1DSubYoungE
        pf1DSubThicknessRatio = c.pf1DSubThicknessRatio
        pf1DSubYieldStress = c.pf1DSubYieldStress
        pf1DSubHardeningH = c.pf1DSubHardeningH
        pf1DNotchKind = c.pf1DNotchKind
        pf1DUseGcDisorder = c.pf1DUseGcDisorder
        pf1DGcDisorderSigma = c.pf1DGcDisorderSigma
        pf1DGcCorrelationLength = c.pf1DGcCorrelationLength
        pf1DGcDisorderSeed = c.pf1DGcDisorderSeed
        pf1DSweepDirection = c.pf1DSweepDirection
        alpha = c.alpha
        cSym = c.cSym
        eulerianParam = c.eulerianParam
        twoWellA = c.twoWellA
        initialMuUnfolded = c.initialMuUnfolded
        ne = c.ne
        meshBeta = c.meshBeta
        meshCenterGraded = c.meshCenterGraded
        muScanMin = c.muScanMin
        muScanMax = c.muScanMax
        muMin = c.muMin
        muMax = c.muMax
        maxPrimaryModes = c.maxPrimaryModes
        maxDepth = c.maxDepth
        maxTotalBranches = c.maxTotalBranches
        traceBothSignsEven = c.traceBothSignsEven
        traceBothSignsOdd = c.traceBothSignsOdd
        traceBothSignsSecondary = c.traceBothSignsSecondary
        deduplicateMirrorTwins = c.deduplicateMirrorTwins
        autoPinEvenInterior = c.autoPinEvenInterior
        computeH1 = c.computeH1
        thetaMu = c.thetaMu
        dsInit = c.dsInit
        dsMax = c.dsMax
        maxSteps = c.maxSteps
    }

    public func captureProjectDocument() -> VarContProjectDocument {
        let iso = ISO8601DateFormatter()
        let appVer = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let editorCfg = captureModelConfig()

        let pinnedState: PinnedInspectionState? = inspection.pinned.map { p in
            PinnedInspectionState(
                branchID: p.branchID,
                pointID: p.point.id,
                pointIndex: p.pointIndex,
                isTrivial: p.branchID == nil
            )
        }

        let display = WorkspaceDisplayState(
            layoutMode: layoutMode,
            panels: panels,
            showTrivialBranch: showTrivialBranch,
            showFolds: showFolds,
            showMaxwells: showMaxwells,
            showTrivialBPs: showTrivialBPs,
            showSecondaryBPs: showSecondaryBPs,
            showLegend: showLegend,
            colorByDepth: colorByDepth,
            hiddenBranchIDs: Array(hiddenBranchIDs).sorted { $0.uuidString < $1.uuidString },
            showStretchFInProfile: showStretchFInProfile,
            pf1DProfileDisplayMode: pf1DProfileDisplayMode,
            field2DDeformScale: field2DDeformScale,
            field2DDisplayMode: field2DDisplayMode,
            field2DColormap: field2DColormap,
            field2DShowWireframe: field2DShowWireframe,
            field2DShowQuiver: field2DShowQuiver,
            field2DShowFFT: field2DShowFFT,
            field2DFFTLogScale: field2DFFTLogScale,
            showLeftInspector: showLeftInspector,
            showRightInspector: showRightInspector,
            showAdvancedContinuation: showAdvancedContinuation,
            rightInspectorTab: rightInspectorTab,
            pinned: pinnedState,
            inspectingInnerSteps: inspectingInnerSteps,
            selectedInnerFrameIndex: selectedInnerFrameIndex,
            playbackMode: playbackMode,
            conicInspection: conicInspection
        )

        let solvedResults: SolvedSimulationResults?
        if hasExportableData || !innerFrames.isEmpty || !innerRecords.isEmpty {
            let cfgForSolved = lastSolvedConfig ?? editorCfg
            solvedResults = SolvedSimulationResults(
                solvedConfig: cfgForSolved,
                activeContinuationOptions: activeContinuationOptions,
                activeFormulation: activeFormulation,
                activeParamLabel: activeParamLabel,
                activeNe: activeNe,
                statusText: statusText,
                tree: tree,
                innerRecords: innerRecords,
                innerFrames: innerFrames
            )
        } else {
            solvedResults = nil
        }

        return VarContProjectDocument(
            savedAtISO8601: iso.string(from: Date()),
            appVersion: appVer,
            editorConfig: editorCfg,
            display: display,
            solved: solvedResults
        )
    }

    public func applyProjectDocument(
        _ doc: VarContProjectDocument,
        rebuiltModel: (any VariationalModel)?,
        from url: URL
    ) {
        cancelSolve()
        presetSuppressionCount &+= 1
        defer {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self else { return }
                self.hasUnsavedProjectChanges = false
                self.presetSuppressionCount = max(0, self.presetSuppressionCount - 1)
            }
        }

        applyModelConfig(doc.editorConfig)

        let d = doc.display
        layoutMode = d.layoutMode
        if d.panels.count == 4 {
            panels = d.panels
        }
        showTrivialBranch = d.showTrivialBranch
        showFolds = d.showFolds
        showMaxwells = d.showMaxwells
        showTrivialBPs = d.showTrivialBPs
        showSecondaryBPs = d.showSecondaryBPs
        showLegend = d.showLegend
        colorByDepth = d.colorByDepth
        hiddenBranchIDs = Set(d.hiddenBranchIDs)
        showStretchFInProfile = d.showStretchFInProfile
        pf1DProfileDisplayMode = d.pf1DProfileDisplayMode
        field2DDeformScale = d.field2DDeformScale
        field2DDisplayMode = d.field2DDisplayMode
        field2DColormap = d.field2DColormap
        field2DShowWireframe = d.field2DShowWireframe
        field2DShowQuiver = d.field2DShowQuiver
        field2DShowFFT = d.field2DShowFFT
        field2DFFTLogScale = d.field2DFFTLogScale
        showLeftInspector = d.showLeftInspector
        showRightInspector = d.showRightInspector
        showAdvancedContinuation = d.showAdvancedContinuation
        rightInspectorTab = d.rightInspectorTab

        liveInnerSnapshot = nil
        liveInnerRecord = nil
        conicAutoSwitchToken = 0
        progressFraction = 0.0
        inspection.hovered = nil
        inspection.pinned = nil

        if let solved = doc.solved {
            lastSolvedConfig = solved.solvedConfig
            activeModel = rebuiltModel
            activeContinuationOptions = solved.activeContinuationOptions
            activeFormulation = solved.activeFormulation
            activeParamLabel = solved.activeParamLabel
            activeNe = solved.activeNe
            tree = solved.tree
            innerRecords = solved.innerRecords
            innerFrames = solved.innerFrames
            selectedInnerFrameIndex = solved.innerFrames.isEmpty
                ? 0
                : min(max(0, d.selectedInnerFrameIndex), solved.innerFrames.count - 1)
            inspectingInnerSteps = !solved.innerFrames.isEmpty && d.inspectingInnerSteps
            playbackMode = solved.innerFrames.isEmpty ? .loadStepsOnly : d.playbackMode
            conicInspection = d.conicInspection
            statusText = solved.statusText

            // Re-attach pinned inspection point cleanly
            if let pinnedInfo = d.pinned {
                if pinnedInfo.isTrivial, !solved.tree.trivialSamples.isEmpty {
                    let pt: BranchPoint? = solved.tree.trivialSamples.first { $0.id == pinnedInfo.pointID }
                        ?? (pinnedInfo.pointIndex >= 0 && pinnedInfo.pointIndex < solved.tree.trivialSamples.count
                            ? solved.tree.trivialSamples[pinnedInfo.pointIndex] : nil)
                    if let pt {
                        let idx = solved.tree.trivialSamples.firstIndex { $0.id == pt.id } ?? pinnedInfo.pointIndex
                        inspection.pinned = HoverInspectionState.Target(
                            branchID: nil,
                            branchLabel: "Trivial",
                            pointIndex: idx,
                            point: pt,
                            colorIndex: 0
                        )
                    }
                } else if let bid = pinnedInfo.branchID,
                          let bIdx = solved.tree.branches.firstIndex(where: { $0.id == bid }) {
                    let br = solved.tree.branches[bIdx]
                    if let ptID = pinnedInfo.pointID,
                       let pIdx = br.points.firstIndex(where: { $0.id == ptID }) {
                        inspection.pinned = HoverInspectionState.Target(
                            branchID: br.id,
                            branchLabel: br.label,
                            pointIndex: pIdx,
                            point: br.points[pIdx],
                            colorIndex: bIdx
                        )
                    } else if let ptID = pinnedInfo.pointID,
                              let foldPt = br.folds.first(where: { $0.id == ptID }) {
                        inspection.pinned = HoverInspectionState.Target(
                            branchID: br.id,
                            branchLabel: br.label,
                            pointIndex: min(max(0, pinnedInfo.pointIndex), max(0, br.points.count - 1)),
                            point: foldPt,
                            colorIndex: bIdx
                        )
                    } else if let ptID = pinnedInfo.pointID,
                              let mwPt = br.maxwells.first(where: { $0.id == ptID }) {
                        inspection.pinned = HoverInspectionState.Target(
                            branchID: br.id,
                            branchLabel: br.label,
                            pointIndex: min(max(0, pinnedInfo.pointIndex), max(0, br.points.count - 1)),
                            point: mwPt,
                            colorIndex: bIdx
                        )
                    } else if let ptID = pinnedInfo.pointID,
                              let sIdx = solved.tree.secondaryBifurcations.firstIndex(where: { $0.id == ptID }) {
                        focusOnSecondaryBP(solved.tree.secondaryBifurcations[sIdx], index: sIdx)
                    } else if pinnedInfo.pointIndex >= 0 && pinnedInfo.pointIndex < br.points.count {
                        inspection.pinned = HoverInspectionState.Target(
                            branchID: br.id,
                            branchLabel: br.label,
                            pointIndex: pinnedInfo.pointIndex,
                            point: br.points[pinnedInfo.pointIndex],
                            colorIndex: bIdx
                        )
                    }
                }
            }
            if inspection.pinned == nil, let br = solved.tree.branches.first, !br.points.isEmpty {
                let idx = br.points.count - 1
                inspection.pinned = HoverInspectionState.Target(
                    branchID: br.id,
                    branchLabel: br.label,
                    pointIndex: idx,
                    point: br.points[idx],
                    colorIndex: 0
                )
            }
        } else {
            lastSolvedConfig = nil
            activeModel = nil
            activeContinuationOptions = nil
            activeFormulation = doc.editorConfig.formulation
            switch doc.editorConfig.formulation {
            case .eulerian:
                activeParamLabel = doc.editorConfig.eulerianParam == .meanAntiStrainP ? "p" : "λ"
            case .lagrangian2D:
                activeParamLabel = "γ̄"
            case .lagrangian, .phaseField1D, .phaseField2D:
                activeParamLabel = "ε̄"
            }
            activeNe = doc.editorConfig.formulation == .phaseField1D ? doc.editorConfig.pf1DNe : doc.editorConfig.ne
            tree = BifurcationTree()
            innerRecords = []
            innerFrames = []
            selectedInnerFrameIndex = 0
            inspectingInnerSteps = false
            playbackMode = .loadStepsOnly
            conicInspection = nil
            statusText = "Loaded configuration from \(url.lastPathComponent) — press Run Continuation (⌘R)"
        }

        currentProjectURL = url
        hasUnsavedProjectChanges = false
        loadedSweepRunID = nil
        refreshPotentialPreview()
    }

    /// Loads a completed Parameter Sweep run into Main Studio without overwriting `currentProjectURL`
    /// and without resetting Main Studio's `WorkspaceDisplayState`.
    /// Clears `currentProjectURL` and leaves `hasUnsavedProjectChanges = true` so `⌘S` prompts Save As.
    public func loadSweepRun(
        runID: UUID,
        config: SimulationModelConfig,
        tree newTree: BifurcationTree,
        continuationOptions: ContinuationOptions,
        formulation: FormulationKind,
        paramLabel: String,
        ne: Int,
        statusLabel: String,
        rebuiltModel: (any VariationalModel)?
    ) {
        guard !isExporting else { return }
        if isSolving {
            cancelSolve()
        }
        presetSuppressionCount &+= 1
        defer {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self else { return }
                // Keep hasUnsavedProjectChanges = true and currentProjectURL = nil so Cmd+S always opens Save As.
                self.hasUnsavedProjectChanges = true
                self.presetSuppressionCount = max(0, self.presetSuppressionCount - 1)
            }
        }

        stopTimelinePlayback()
        applyModelConfig(config)

        liveInnerSnapshot = nil
        liveInnerRecord = nil
        innerRecords = []
        innerFrames = []
        selectedInnerFrameIndex = 0
        inspectingInnerSteps = false
        playbackMode = .loadStepsOnly
        conicInspection = nil
        conicAutoSwitchToken = 0
        progressFraction = 1.0
        hiddenBranchIDs.removeAll()
        inspection.hovered = nil
        inspection.pinned = nil
        resetAllZooms()

        lastSolvedConfig = config
        activeModel = rebuiltModel
        activeContinuationOptions = continuationOptions
        activeFormulation = formulation
        activeParamLabel = paramLabel
        activeNe = ne
        tree = newTree

        if let pf1D = rebuiltModel as? PhaseField1DModel {
            switch pf1DProfileDisplayMode {
            case .subPlasticStrain where !pf1D.usesSubstratePlasticHistory:
                pf1DProfileDisplayMode = .damageAndStrain
            case .interfaceSlip where !pf1D.usesInterfaceSlipHistory:
                pf1DProfileDisplayMode = .damageAndStrain
            case .toughnessGc where !pf1D.hasHeterogeneousGc:
                pf1DProfileDisplayMode = .damageAndStrain
            default:
                break
            }
        }
        if let pfModel = rebuiltModel as? any PhaseField2DInspectable {
            let wfCap = pfModel.mesh.isTriangular ? 7200 : 3600
            field2DShowWireframe = pfModel.mesh.elementCount <= wfCap
        }

        if let br = newTree.branches.first, let lastPt = br.points.last {
            inspection.pinned = HoverInspectionState.Target(
                branchID: br.id,
                branchLabel: br.label,
                pointIndex: br.points.count - 1,
                point: lastPt,
                colorIndex: 0
            )
        } else if let firstTriv = newTree.trivialSamples.first {
            inspection.pinned = HoverInspectionState.Target(
                branchID: nil,
                branchLabel: "Trivial",
                pointIndex: 0,
                point: firstTriv,
                colorIndex: 0
            )
        }

        currentProjectURL = nil
        hasUnsavedProjectChanges = true
        loadedSweepRunID = runID
        solveGeneration &+= 1
        statusText = "\(statusLabel) — ⌘S to Save As .vc"
        refreshPotentialPreview()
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
        applyPreset(.st21Sec4, autoRun: false, markDirty: false)
    }

    public func applyPreset(_ preset: BuiltinPreset, autoRun: Bool = false, markDirty: Bool = true) {
        presetSuppressionCount &+= 1
        defer {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self else { return }
                if !markDirty {
                    self.hasUnsavedProjectChanges = false
                }
                self.presetSuppressionCount = max(0, self.presetSuppressionCount - 1)
            }
        }
        cancelConicCheck()
        conicInspection = nil
        loadedSweepRunID = nil

        selectedPreset = preset
        hasUnsavedProjectChanges = markDirty
        formulaError = nil
        formulaWarnings = []
        // Reset shared flags so no stale settings leak from a prior preset
        meshBeta = 0.0
        meshCenterGraded = false
        deduplicateMirrorTwins = false
        computeH1 = false
        pfDamageLaw = .standardQuadratic
        pf1DDamageLaw = .standardQuadratic
        useElasticFoundation = false
        pfSubstratePlasticity = .linearElastic
        pfUseBilayerSubstrate = false
        pfBilayerFreeFilmEdges = false
        pfUseOutOfPlane = false
        pfThicknessHf = 0.06
        pfOOPFoundation = .bilateralWinkler
        pfOOPKPerp = 2.0
        pfOOPCohesiveGamma = 0.015
        pfOOPContactPenaltyRatio = 50.0
        pfOOPDegradeBending = true
        pfOOPImperfection = 1e-3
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
        pfUsePolycrystal = false
        let polyDef = PolycrystalConfig2D()
        pfPolycrystalMode = polyDef.orientationMode
        pfPolycrystalGrainCount = polyDef.grainCount
        pfPolycrystalMinMisorientationDeg = polyDef.minMisorientationDeg
        pfPolycrystalGBRatio = polyDef.gbToughnessRatio
        pfPolycrystalSeed = polyDef.seed
        pfPolycrystalSnapMeshToGB = polyDef.snapMeshToGB
        pfGeometry = MacroscopicGeometryConfig2D()
        pfElementTopology = .q1Quad
        pfTriRefinementRatio = 3.0
        pfUseMeshJitter = false
        pfMeshJitter = 0.0
        pfMeshJitterSeed = 12345
        pfIrreversibilityMode = .monotoneEverywhere
        pfSolverMode = .continuation
        pfLBFGSLoadSteps = 48
        pfLBFGSHistoryM = 15
        pfLBFGSMaxItersPerStep = SimulationModelConfig.defaultLBFGSMaxItersPerStep
        pfTRONMaxNewtonIters = SimulationModelConfig.defaultTRONMaxNewtonIters
        pfTRONMaxCGIters = SimulationModelConfig.defaultTRONMaxCGIters
        pfLBFGSGradTol = 1e-5
        pfLBFGSNoiseAmp = 0.01
        pfLBFGSComputeStability = false
        pfLBFGSAlgorithm3Escape = false
        pfPDASConicStability = true
        pfIntactAlphaThreshold = 0.10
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

        case .pf2DStretchedCrackBuckle:
            formulation = .phaseField2D
            pfKind = .at1
            pfIrreversible = true
            pfPlaneKind = .planeStress
            pfSplit = .miehe
            pfYoungE = 1.0
            pfPoissonNu = 0.30
            pfGc = 0.015
            pfEll = 0.055
            pfKRes = 1e-6
            useElasticFoundation = false
            pfUseOutOfPlane = true
            pfThicknessHf = 0.008
            pfOOPFoundation = .none
            pfOOPKPerp = 0.0
            pfOOPDegradeBending = true
            pfOOPImperfection = 2e-3
            pfSolverMode = .quasiStaticLBFGS
            pfLBFGSLoadSteps = 40
            pfLBFGSNoiseAmp = 0.0
            pfLoadingKind = .uniaxialStrain
            pfNotchKind = .centerNotch
            pfBCX = .dirichlet
            pfBCY = .natural
            pfLx = 2.0
            pfLy = 1.0
            pfNx = 32
            pfNy = 20
            muScanMin = 0.0
            muScanMax = 0.30
            muMin = 0.0
            muMax = 0.30
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .maxAbsWz),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .maxDamage),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .bendingEnergy)
            ]

        case .pf2DPeriodicHorizCrackBuckle:
            formulation = .phaseField2D
            pfKind = .at1
            pfIrreversible = true
            pfPlaneKind = .planeStress
            pfSplit = .miehe
            pfYoungE = 1.0
            pfPoissonNu = 0.25
            pfGc = 0.012
            pfEll = 0.05
            pfKRes = 1e-6
            useElasticFoundation = true
            lam2 = 0.40
            pfUseOutOfPlane = true
            pfThicknessHf = 0.06
            pfOOPFoundation = .bilateralWinkler
            pfOOPKPerp = 3.0
            pfOOPDegradeBending = false
            pfOOPImperfection = 2e-3
            pfSolverMode = .quasiStaticLBFGS
            pfLBFGSLoadSteps = 45
            pfLBFGSNoiseAmp = 0.0
            pfLoadingKind = .custom
            pfCustomE11 = -0.25
            pfCustomE22 = 1.0
            pfCustomE12 = 0.0
            pfNotchKind = .centerNotch
            pfBCX = .periodic
            pfBCY = .periodic
            pfLx = 2.2
            pfLy = 1.8
            pfNx = 36
            pfNy = 30
            muScanMin = 0.0
            muScanMax = 0.45
            muMin = 0.0
            muMax = 0.45
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .maxAbsWz),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .crackLength),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .bendingEnergy)
            ]

        case .pf2DCordillChannelBuckle:
            formulation = .phaseField2D
            pfKind = .at2
            pfIrreversible = true
            pfPlaneKind = .planeStress
            pfSplit = .miehe
            pfYoungE = 1.0
            pfPoissonNu = 0.25
            pfGc = 0.02
            pfEll = 0.05
            pfKRes = 1e-6
            useElasticFoundation = true
            lam2 = 0.35
            pfUseBilayerSubstrate = true
            pfSubstratePlasticity = .linearElastic
            pfSubLaw = .elastoplasticJ2
            pfSubYoungE = 0.35
            pfSubPoissonNu = 0.42
            pfSubThicknessRatio = 6.0
            pfSubYieldStress = 0.04
            pfSubHardeningH = 0.005
            pfUseOutOfPlane = true
            pfThicknessHf = 0.018
            pfOOPFoundation = .unilateralCohesiveDelam
            pfOOPKPerp = 0.35
            pfOOPCohesiveGamma = 0.0015
            pfOOPContactPenaltyRatio = 50.0
            pfOOPDegradeBending = true
            pfOOPImperfection = 2e-3
            pfSolverMode = .quasiStaticLBFGS
            pfLBFGSLoadSteps = 40
            pfLBFGSNoiseAmp = 0.0
            pfLoadingKind = .uniaxialStrain
            pfNotchKind = .edgeNotch
            pfBCX = .periodic
            pfBCY = .natural
            pfLx = 1.6
            pfLy = 0.8
            pfNx = 32
            pfNy = 16
            muScanMin = 0.0
            muScanMax = 0.35
            muMin = 0.0
            muMax = 0.35
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .maxAbsWz),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .filmStress),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .maxDamage),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .bendingEnergy)
            ]

        case .pf2DPureShearBuckle:
            formulation = .phaseField2D
            pfKind = .at2
            pfIrreversible = true
            pfPlaneKind = .planeStress
            pfSplit = .miehe
            pfYoungE = 1.0
            pfPoissonNu = 0.28
            pfGc = 0.02
            pfEll = 0.05
            pfKRes = 1e-6
            useElasticFoundation = false
            pfUseOutOfPlane = true
            pfThicknessHf = 0.03
            pfOOPFoundation = .bilateralWinkler
            pfOOPKPerp = 0.5
            pfOOPDegradeBending = true
            pfOOPImperfection = 2e-3
            pfSolverMode = .quasiStaticLBFGS
            pfLBFGSLoadSteps = 40
            pfLBFGSNoiseAmp = 0.0
            pfLoadingKind = .pureShear
            pfNotchKind = .centerNotch
            pfBCX = .dirichlet
            pfBCY = .dirichlet
            pfLx = 1.0
            pfLy = 1.0
            pfNx = 24
            pfNy = 24
            muScanMin = 0.0
            muScanMax = 0.35
            muMin = 0.0
            muMax = 0.35
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .maxAbsWz),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .maxDamage),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .bendingEnergy)
            ]

        case .pf1DReversibleAT2Continuation:
            formulation = .phaseField1D
            pf1DSolverMode = .continuation
            pf1DKind = .at2
            pf1DSplit = .isotropic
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
            pf1DSplit = .isotropic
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
            pf1DSplit = .isotropic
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
            pf1DSplit = .isotropic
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
                .toughnessGc, .grainOrientation, .grainModulus,
                .substrateSlip, .substratePlasticStrain, .substrateVonMises, .conicMode, .escapeEigenmode,
                .bucklingWz, .minPrincipalStress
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
                .toughnessGc, .grainOrientation, .grainModulus,
                .substrateSlip, .substratePlasticStrain, .substrateVonMises, .conicMode, .escapeEigenmode,
                .bucklingWz, .minPrincipalStress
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
        captureModelConfig().resolvePotential()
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
        captureModelConfig().resolvePotential2D()
    }

    private func appendDamageLawReceiptFields(_ cfg: PhaseFieldDamageLawConfig, into params: inout [String: String]) {
        params["damageLawKind"] = cfg.kind.rawValue
        switch cfg.kind {
        case .standardQuadratic, .kklQuartic:
            break
        case .bordenCubic:
            params["damageLawBordenS"] = String(format: "%.6g", cfg.bordenS)
        case .wuPFCZM:
            params["damageLawWuSoftening"] = cfg.wuSoftening.rawValue
            params["damageLawWuSigmaC"] = String(format: "%.6g", cfg.wuSigmaC)
        case .lorentzHuDolbow:
            params["damageLawLorentzMode"] = cfg.lorentzMode.rawValue
            params["damageLawLorentzPsiC"] = String(format: "%.6g", cfg.lorentzPsiC)
            params["damageLawLorentzM"] = String(format: "%.6g", cfg.lorentzM)
            params["damageLawLorentzP"] = String(format: "%.6g", cfg.lorentzP)
        case .custom:
            params["damageLawCustomG"] = cfg.customGFormula
            params["damageLawCustomWMode"] = cfg.customWMode.rawValue
            if cfg.customWMode == .customFormula {
                params["damageLawCustomW"] = cfg.customWFormula
            }
            if !cfg.customParameters.isEmpty {
                params["damageLawCustomParams"] = cfg.customParameters
                    .map { "\($0.name)=\(String(format: "%.6g", $0.value))" }
                    .joined(separator: ", ")
            }
        }
    }

    /// Recomputes `formulaError`, `formulaWarnings`, and cached preview data outside `View.body`.
    public func refreshPotentialPreview() {
        if formulation == .phaseField1D {
            let compiled = compiled1DDamageLaw
            if pf1DDamageLaw.kind == .custom {
                let safeE = max(1e-6, pf1DYoungE.isFinite ? pf1DYoungE : 1.0)
                let safeGc = max(1e-7, pf1DGc.isFinite ? pf1DGc : 0.1)
                let safeEll = max(1e-4, pf1DEll.isFinite ? pf1DEll : 0.04)
                let val = compiled.validate(youngE: safeE, gc: safeGc, ell: safeEll)
                formulaError = val.isValid ? nil : val.errors.joined(separator: " ")
                formulaWarnings = val.warnings
            } else {
                formulaError = nil
                formulaWarnings = []
            }
            potentialPreview = nil
            spinodalMap2D = nil
            pfStabilityMap = nil
            return
        }
        if formulation == .phaseField2D {
            let compiled = compiled2DDamageLaw
            if pfDamageLaw.kind == .custom {
                let safeE = max(1e-6, pfYoungE.isFinite ? pfYoungE : 1.0)
                let safeGc = max(1e-8, pfGc.isFinite ? pfGc : 0.5)
                let safeEll = max(1e-4, pfEll.isFinite ? pfEll : 0.08)
                let val = compiled.validate(youngE: safeE, gc: safeGc, ell: safeEll)
                formulaError = val.isValid ? nil : val.errors.joined(separator: " ")
                formulaWarnings = val.warnings
            } else {
                formulaError = nil
                formulaWarnings = []
            }
            potentialPreview = nil
            spinodalMap2D = nil
            if formulaError != nil {
                pfStabilityMap = nil
            } else {
                refreshPhaseFieldStabilityPreview()
            }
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

    public func resolvedNonCustomE0(for mat: ElasticMaterial2D) -> (Double, Double, Double) {
        switch pfLoadingKind {
        case .uniaxialStress:
            if mat.split.isCubicAnisotropic {
                let c = mat.cubicVoigt
                let det = c.c11 * c.c22 - c.c12 * c.c12
                if abs(det) > 1e-18 {
                    return (1.0, -(c.c22 * c.c01 - c.c12 * c.c02) / det, -(-c.c12 * c.c01 + c.c11 * c.c02) / det)
                } else {
                    return (1.0, -c.c01 / max(1e-12, c.c11), 0.0)
                }
            } else {
                let e22 = (mat.planeKind == .planeStress) ? -mat.poissonNu : (-mat.poissonNu / max(1e-6, 1.0 - mat.poissonNu))
                return (1.0, e22, 0.0)
            }
        case .uniaxialStrain:
            return (1.0, 0.0, 0.0)
        case .equibiaxial:
            return (1.0, 1.0, 0.0)
        case .pureShear:
            return (0.0, 0.0, 2.0)
        case .custom:
            return (
                pfCustomE11.isFinite ? pfCustomE11 : 1.0,
                pfCustomE22.isFinite ? pfCustomE22 : 0.0,
                pfCustomE12.isFinite ? (2.0 * pfCustomE12) : 0.0
            )
        }
    }

    public var nonCustomZeroLoadWarning: String? {
        guard !pfGeometry.enabled else { return nil }
        let e0 = resolvedNonCustomE0(for: resolvedCurrentCubicMaterial)
        if abs(e0.0) < 1e-12 && abs(e0.1) < 1e-12 && abs(e0.2) < 1e-12 {
            return "Zero load: loading tensor E₀ = (0, 0, 0). Set a nonzero strain component."
        }
        if !useElasticFoundation || pfUseBilayerSubstrate {
            if pfBCX == .natural && pfBCY == .natural {
                let target = pfUseBilayerSubstrate ? "both substrate and film" : "all four edges"
                return "Zero load: Natural/Natural leaves \(target) traction-free. Set X₁ or X₂ to Dirichlet or Periodic."
            }
            if pfBCX == .natural && pfBCY == .periodic && abs(e0.1) < 1e-12 {
                return "Zero load: X₁ is Natural (traction-free) and X₂ is Periodic with E₂₂ = 0 — the domain relaxes freely to zero strain. Set X₁ to Dirichlet or Periodic."
            }
            if pfBCX == .periodic && pfBCY == .natural && abs(e0.0) < 1e-12 {
                return "Zero load: X₂ is Natural (traction-free) and X₁ is Periodic with E₁₁ = 0 — the domain relaxes freely to zero strain. Set X₂ to Dirichlet or Periodic."
            }
        }
        return nil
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
        let safeGc = max(1e-8, pfGc.isFinite ? pfGc : 0.5)
        let safeEll = max(1e-4, pfEll.isFinite ? pfEll : 0.08)
        let safeKRes = max(0.0, min(0.1, pfKRes.isFinite ? pfKRes : 1e-6))
        let safeLam2 = max(1e-4, lam2.isFinite ? lam2 : 0.35)
        let kFound = useElasticFoundation ? (1.0 / (safeLam2 * safeLam2)) : 0.0
        let bilayerSub: J2SubstrateMaterial2D? = (useElasticFoundation && pfUseBilayerSubstrate)
            ? J2SubstrateMaterial2D(
                law: pfSubLaw,
                youngE: max(1e-6, pfSubYoungE.isFinite ? pfSubYoungE : 0.25),
                poissonNu: min(0.495, max(-0.9, pfSubPoissonNu.isFinite ? pfSubPoissonNu : 0.35)),
                planeKind: pfPlaneKind,
                yieldStress: max(1e-7, pfSubYieldStress.isFinite ? pfSubYieldStress : 0.15),
                hardeningH: max(0.0, pfSubHardeningH.isFinite ? pfSubHardeningH : 0.0),
                thicknessRatio: max(1e-4, pfSubThicknessRatio.isFinite ? pfSubThicknessRatio : 2.0)
            )
            : nil

        let rawMat = ElasticMaterial2D(
            youngE: pfSplit.isCubicAnisotropic ? 1.0 : safeE,
            poissonNu: safeNu,
            planeKind: pfPlaneKind,
            split: pfSplit,
            cubicTextureF: safeF,
            cubicAngleDeg: safePhi,
            cubicSingleCrystal: (sc11, sc12, sc44),
            normalizeCubicByYoungE: true
        )
        let safeLx = max(0.05, pfLx.isFinite ? pfLx : 1.0)
        let safeLy = max(0.05, pfLy.isFinite ? pfLy : 0.6)
        let mat: ElasticMaterial2D
        if pfUsePolycrystal && pfSplit.isCubicAnisotropic && safeF > 1e-9 {
            let micro = PolycrystalMicrostructure2D(
                config: currentPolycrystalConfig,
                baseMaterial: rawMat,
                lx: safeLx,
                ly: safeLy,
                bcX: pfBCX,
                bcY: pfBCY
            )
            let invN = 1.0 / Double(max(1, micro.grains.count))
            var avgV = Voigt3x3.zero
            var avgPS = Voigt3x3.zero
            var avgSh = 0.0
            for g in micro.grains {
                avgV = avgV.combined(scaleA: 1.0, with: g.material.cubicVoigt, scaleB: invN)
                avgPS = avgPS.combined(scaleA: 1.0, with: g.material.cubicPlaneStressVoigt, scaleB: invN)
                avgSh += invN * g.material.cubicOutOfPlaneShear
            }
            mat = rawMat.withCustomCubicVoigt(avgV, planeStressVoigt: avgPS, outOfPlaneShear: avgSh)
        } else {
            mat = rawMat
        }
        let e0 = resolvedNonCustomE0(for: mat)
        let effectiveIrrev = pf2DRequiresIrreversibility ? true : pfIrreversible
        if pfGeometry.enabled || nonCustomZeroLoadWarning != nil {
            pfStabilityMap = nil
            return
        }
        pfStabilityMap = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: mat,
            pfKind: pfKind,
            damageLaw: compiled2DDamageLaw,
            gc: safeGc,
            ell: safeEll,
            kRes: safeKRes,
            kFound: kFound,
            e0: e0,
            overdrive: 0.025,
            gridN: 57,
            irreversible: effectiveIrrev,
            irreversibilityMode: pfIrreversibilityMode,
            finiteDomain: (!useElasticFoundation || pfUseBilayerSubstrate) ? (safeLx, safeLy, pfBCX, pfBCY) : nil,
            bilayerSubstrate: bilayerSub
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
        pfLx = max(0.05, rounded)
        pfLy = max(0.05, rounded)
        if map.muThreshold.isFinite {
            let topCrit = (map.irreversible && map.muUnilateral.isFinite) ? max(map.muThreshold, map.muUnilateral) : map.muThreshold
            let q = pow(10.0, floor(log10(max(1e-12, map.muThreshold))) - 2.0)
            func rQ(_ v: Double) -> Double { (v / q).rounded() * q }
            let loFloor = min(0.05, max(0.0, rQ(0.2 * map.muThreshold)))
            muMin = min(muMin, max(0.0, rQ(map.muThreshold * 0.25)))
            muScanMin = max(loFloor, rQ(map.muThreshold * 0.65))
            var scanHi = rQ(topCrit * 1.35)
            if scanHi <= muScanMin { scanHi = max(muScanMin + q, topCrit * 1.35) }
            muScanMax = scanHi
            muMax = max(muMax, rQ(topCrit * 1.85))
        }
        noteUserConfigEdit()
    }

    public func buildModel() -> (any VariationalModel)? {
        refreshPotentialPreview()
        let before = captureModelConfig()
        let built = before.buildModel()
        if built.normalized != before {
            presetSuppressionCount &+= 1
            applyModelConfig(built.normalized)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.presetSuppressionCount = max(0, self.presetSuppressionCount - 1)
            }
        }
        if built.model == nil, let err = built.formulaError {
            formulaError = err
        }
        return built.model
    }

    public func buildExplorerOptions() -> ExplorerOptions {
        let clampedLoadSteps = max(4, min(5000, pfLBFGSLoadSteps))
        if clampedLoadSteps != pfLBFGSLoadSteps { pfLBFGSLoadSteps = clampedLoadSteps }
        let clampedTRONN = max(SimulationModelConfig.minTRONMaxNewtonIters, min(SimulationModelConfig.maxTRONMaxNewtonIters, pfTRONMaxNewtonIters))
        if clampedTRONN != pfTRONMaxNewtonIters { pfTRONMaxNewtonIters = clampedTRONN }
        let clampedTRONCG = max(SimulationModelConfig.minTRONMaxCGIters, min(SimulationModelConfig.maxTRONMaxCGIters, pfTRONMaxCGIters))
        if clampedTRONCG != pfTRONMaxCGIters { pfTRONMaxCGIters = clampedTRONCG }
        return captureModelConfig().buildExplorerOptions()
    }

    public func runContinuation() {
        NSApp?.keyWindow?.makeFirstResponder(nil)
        cancelSolve()
        conicInspection = nil
        loadedSweepRunID = nil
        let runConfigRaw = captureModelConfig()
        let (normalizedCfg, validationErr) = runConfigRaw.normalizedAndValidateFormulas()
        if let validationErr {
            formulaError = validationErr
            statusText = validationErr
            return
        }
        formulaError = nil
        let runConfig = normalizedCfg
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

        let isTRON2D = (runConfig.formulation == .phaseField2D && runConfig.pfOutOfPlane?.enabled != true && runConfig.pfSolverMode == .newtonTR)
        let isLBFGS2D = (runConfig.formulation == .phaseField2D && runConfig.pfSolverMode == .quasiStaticLBFGS)
        let isQuasiStatic2D = isLBFGS2D || isTRON2D
        let isLBFGS1DElastic = (is1DElasticMode && oneDSolverMode == .quasiStaticLBFGS)
        let isLBFGS1DPF = (formulation == .phaseField1D && effectivePF1DSolverMode == .quasiStaticLBFGS)
        let isLBFGSMode = isQuasiStatic2D || isLBFGS1DElastic || isLBFGS1DPF
        let startStatusText = isTRON2D
            ? "Starting Quasi-Static Newton-TR (TRON)..."
            : (isLBFGSMode ? "Starting Quasi-Static L-BFGS..." : "Starting VarCont continuation...")
        let livePreviewEnabled = pfLiveInnerPreview
        let lbfgsOpts = runConfig.buildLBFGSOptions(
            expOpts: expOpts,
            forceCPU: false,
            recordInner: pfRecordInnerSteps,
            livePreview: livePreviewEnabled
        )
        let oneDLBFGSOpts = runConfig.buildOneDLBFGSOptions(
            expOpts: expOpts,
            recordInner: pfRecordInnerSteps,
            livePreview: livePreviewEnabled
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
        inspection.hovered = nil
        inspection.pinned = nil

        isSolving = true
        progressFraction = 0.01
        statusText = "Building finite-element mesh & operators…"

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

        solveTask = Task.detached(priority: .userInitiated) { [weak self] in
            let built = normalizedCfg.buildModel()
            guard !Task.isCancelled else { return }
            guard let model = built.model else {
                let errText = built.formulaError ?? "Invalid model configuration."
                await MainActor.run { [weak self] in
                    guard let self, self.solveGeneration == gen else { return }
                    self.isSolving = false
                    self.progressFraction = 0.0
                    self.formulaError = built.formulaError
                    self.statusText = errText
                }
                return
            }
            let effectiveConfig = built.normalized

            var innerCallback: (@Sendable (InnerStepLiveEvent) -> Void)? = nil
            if livePreviewEnabled, let pfModel = model as? any PhaseField2DInspectable {
                let nElems = pfModel.mesh.elementCount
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
                    let patchedIdx = ev.patchedPointIndex
                    Task { @MainActor [weak self] in
                        guard let self, self.solveGeneration == gen, self.isSolving else { return }
                        self.liveInnerRecord = rec
                        if let computedSnap {
                            self.liveInnerSnapshot = .field2D(computedSnap)
                        }
                        if let completedBP {
                            if let pIdx = patchedIdx, !self.tree.branches.isEmpty, pIdx >= 0, pIdx < self.tree.branches[0].points.count {
                                self.tree.branches[0].points[pIdx] = completedBP
                                if let curPin = self.inspection.pinned, curPin.pointIndex == pIdx {
                                    self.inspection.pinned = HoverInspectionState.Target(
                                        branchID: curPin.branchID,
                                        branchLabel: curPin.branchLabel,
                                        pointIndex: pIdx,
                                        point: completedBP,
                                        colorIndex: curPin.colorIndex
                                    )
                                }
                            } else {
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
            }

            var oneDLiveCallback: (@Sendable (Branch, InnerIterationRecord?, InnerMinimizationFrame?) -> Void)? = nil
            var pdas1DLiveCallback: (@Sendable (BifurcationTree) -> Void)? = nil
            if livePreviewEnabled {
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

            if livePreviewEnabled {
                guard !Task.isCancelled else { return }
                if let pfModel = model as? any PhaseField2DInspectable {
                    let liveMuStart: Double = (pfModel is BucklingFracture2DModel && expOpts.continuation.muMax <= 0.0 && expOpts.continuation.muMin < 0.0)
                        ? expOpts.continuation.muMax
                        : expOpts.continuation.muMin
                    let z0 = pfModel.homogeneousState(mu: liveMuStart)
                    let initSnap = pfModel.spatialSnapshot(wFree: z0, mu: liveMuStart)
                    let wfCap = pfModel.mesh.isTriangular ? 7200 : 3600
                    let initWF = pfModel.mesh.elementCount <= wfCap
                    let liveLabel: String = {
                        if let buck = pfModel as? BucklingFracture2DModel {
                            return buck.bilayer != nil ? "Live 8-DOF FvK+MITC4" : "Live 6-DOF FvK+MITC4"
                        }
                        if pfModel is BilayerFracture2DModel {
                            if isTRON2D { return "Live 5-DOF Bilayer Newton-TR" }
                            return isLBFGSMode ? "Live 5-DOF Bilayer L-BFGS" : "Live 5-DOF Bilayer PDAS"
                        }
                        if isTRON2D { return "Live Quasi-Static Newton-TR" }
                        return isLBFGSMode ? "Live Quasi-Static L-BFGS" : "Live Irreversible Evolution"
                    }()
                    let shouldRun = await MainActor.run { [weak self] () -> Bool in
                        guard let self, self.solveGeneration == gen, self.isSolving else { return false }
                        self.lastSolvedConfig = effectiveConfig
                        self.activeModel = pfModel
                        self.activeContinuationOptions = expOpts.continuation
                        self.activeFormulation = pfModel.formulation
                        self.activeParamLabel = pfModel.parameterLabel
                        self.activeNe = pfModel.referenceElementCount
                        self.field2DShowWireframe = initWF
                        self.liveInnerSnapshot = initSnap
                        self.tree = BifurcationTree(branches: [Branch(label: liveLabel, depth: 1, modeN: 1, sign: 1, muStart: liveMuStart)])
                        self.progressFraction = 0.02
                        self.statusText = startStatusText
                        return true
                    }
                    guard shouldRun, !Task.isCancelled else { return }
                } else if model is PhaseField1DModel || model is any VariationalModel1D {
                    let mu0 = (effectiveConfig.formulation == .phaseField1D) ? (oneDLBFGSOpts.sweepDirection == .reverse ? oneDLBFGSOpts.muEnd : oneDLBFGSOpts.muStart) : expOpts.continuation.muMin
                    let z0 = model.homogeneousState(mu: mu0)
                    let initSnap = model.spatialSnapshot(wFree: z0, mu: mu0)
                    let liveLabel = (model is PhaseField1DModel)
                        ? (isLBFGSMode ? "Live 1D Fracture L-BFGS" : "Live 1D PDAS Evolution")
                        : "Live 1D L-BFGS"
                    let shouldRun = await MainActor.run { [weak self] () -> Bool in
                        guard let self, self.solveGeneration == gen, self.isSolving else { return false }
                        self.lastSolvedConfig = effectiveConfig
                        self.activeModel = model
                        self.activeContinuationOptions = expOpts.continuation
                        self.activeFormulation = model.formulation
                        self.activeParamLabel = model.parameterLabel
                        self.activeNe = model.referenceElementCount
                        self.liveInnerSnapshot = initSnap
                        self.tree = BifurcationTree(branches: [Branch(label: liveLabel, depth: 1, modeN: 1, sign: 1, muStart: mu0)])
                        self.progressFraction = 0.02
                        self.statusText = startStatusText
                        return true
                    }
                    guard shouldRun, !Task.isCancelled else { return }
                } else {
                    let shouldRun = await MainActor.run { [weak self] () -> Bool in
                        guard let self, self.solveGeneration == gen, self.isSolving else { return false }
                        self.progressFraction = 0.02
                        self.statusText = startStatusText
                        return true
                    }
                    guard shouldRun, !Task.isCancelled else { return }
                }
            } else {
                let shouldRun = await MainActor.run { [weak self] () -> Bool in
                    guard let self, self.solveGeneration == gen, self.isSolving else { return false }
                    self.progressFraction = 0.02
                    self.statusText = startStatusText
                    return true
                }
                guard shouldRun, !Task.isCancelled else { return }
            }

            let resultTree: BifurcationTree
            var lbfgsSummary: String? = nil
            var recordedRecs: [InnerIterationRecord] = []
            var recordedFrames: [InnerMinimizationFrame] = []
            if let buckModel = model as? BucklingFracture2DModel {
                let (t, st) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(
                    model: buckModel, options: lbfgsOpts, onProgress: progressCallback, onInnerEvent: innerCallback
                )
                resultTree = t
                recordedRecs = st.innerRecords
                recordedFrames = st.innerFrames
                let usedBackend: PhaseFieldLBFGSBackend =
                    (lbfgsOpts.backend == .wolfeMTM && (!PhaseFieldLBFGSBackend.isWolfeBackendAvailable || st.usedGeometricMultigrid))
                    ? .nativeSwift
                    : lbfgsOpts.backend
                let dofTag = (buckModel.bilayer != nil) ? "8-DOF FvK+MITC4" : "6-DOF FvK+MITC4"
                let gpuSuffix = st.usedGPUAcceleration ? " · Metal GPU" : ""
                lbfgsSummary = String(
                    format: "%@ %@ · %d steps · %d iters · %d P-refreshes · %.2fs%@%@",
                    dofTag, usedBackend.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.preconditionerRefreshes, st.elapsedSeconds,
                    gpuSuffix, Self.formatLBFGSConvergenceSuffix(st)
                )
            } else if let bilayerModel = model as? BilayerFracture2DModel {
                if isQuasiStatic2D {
                    let (t, st) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(
                        model: bilayerModel, options: lbfgsOpts, onProgress: progressCallback, onInnerEvent: innerCallback
                    )
                    resultTree = t
                    recordedRecs = st.innerRecords
                    recordedFrames = st.innerFrames
                    let gpuSuffix = st.usedGPUAcceleration ? " · Metal GPU" : ""
                    if st.usedNewtonTR {
                        lbfgsSummary = String(
                            format: "5-DOF Newton-TR (%@) · %d steps · %d Newton (%d CG) · %d fact · %.2fs%@%@",
                            locale: Locale(identifier: "en_US_POSIX"),
                            lbfgsOpts.preconditioner.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.totalCGIters,
                            st.preconditionerRefreshes, st.elapsedSeconds, gpuSuffix, Self.formatLBFGSConvergenceSuffix(st)
                        )
                    } else {
                        let usedBackend: PhaseFieldLBFGSBackend =
                            (lbfgsOpts.backend == .wolfeMTM && (!PhaseFieldLBFGSBackend.isWolfeBackendAvailable || st.usedGeometricMultigrid))
                            ? .nativeSwift
                            : lbfgsOpts.backend
                        lbfgsSummary = String(
                            format: "5-DOF %@ · %d steps · %d iters · %d P-refreshes · %.2fs%@%@",
                            usedBackend.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.preconditionerRefreshes, st.elapsedSeconds,
                            gpuSuffix, Self.formatLBFGSConvergenceSuffix(st)
                        )
                    }
                } else {
                    let tr = PhaseFieldSolvers.runBilayerPDASWithTrace(
                        model: bilayerModel, options: expOpts, onProgress: progressCallback, onInnerEvent: innerCallback
                    )
                    resultTree = tr.tree
                    recordedRecs = tr.innerRecords
                    recordedFrames = tr.innerFrames
                }
            } else if let pfModel = model as? PhaseFieldFracture2DModel {
                if isQuasiStatic2D {
                    let (t, st) = PhaseFieldLBFGSSolver.runQuasiStatic(
                        model: pfModel, options: lbfgsOpts, onProgress: progressCallback, onInnerEvent: innerCallback
                    )
                    resultTree = t
                    recordedRecs = st.innerRecords
                    recordedFrames = st.innerFrames
                    let gpuSuffix = st.usedGPUAcceleration ? " · Metal GPU" : ""
                    if st.usedNewtonTR {
                        lbfgsSummary = String(
                            format: "Newton-TR (%@) · %d steps · %d Newton (%d CG) · %d fact · %.2fs%@%@",
                            locale: Locale(identifier: "en_US_POSIX"),
                            lbfgsOpts.preconditioner.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.totalCGIters,
                            st.preconditionerRefreshes, st.elapsedSeconds, gpuSuffix, Self.formatLBFGSConvergenceSuffix(st)
                        )
                    } else {
                        let usedBackend: PhaseFieldLBFGSBackend =
                            (lbfgsOpts.backend == .wolfeMTM && (!PhaseFieldLBFGSBackend.isWolfeBackendAvailable || st.usedGeometricMultigrid))
                            ? .nativeSwift
                            : lbfgsOpts.backend
                        lbfgsSummary = String(
                            format: "%@ · %d steps · %d iters · %d P-refreshes · %.2fs%@%@",
                            usedBackend.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.preconditionerRefreshes, st.elapsedSeconds,
                            gpuSuffix, Self.formatLBFGSConvergenceSuffix(st)
                        )
                    }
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
                self.lastSolvedConfig = effectiveConfig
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
                    let wfCap = pfModel.mesh.isTriangular ? 7200 : 3600
                    self.field2DShowWireframe = pfModel.mesh.elementCount <= wfCap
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
                self.hasUnsavedProjectChanges = true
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
        inspection.hovered = nil
        inspection.pinned = nil
        if isSolving {
            isSolving = false
            progressFraction = 0.0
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
                        self.hasUnsavedProjectChanges = true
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
                        self.hasUnsavedProjectChanges = true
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
