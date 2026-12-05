import Foundation
import SwiftUI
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
        case .lagrangian, .lagrangian2D, .phaseField2D:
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

public enum DimensionMode: String, CaseIterable, Identifiable, Sendable {
    case oneD = "1D"
    case twoD = "2D Scalar"
    case phaseField2D = "2D Fracture"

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
    public var pfYoungE: Double = 1.0
    public var pfPoissonNu: Double = 0.25
    public var pfCubicTextureF: Double = 0.5
    public var pfCubicAngleDeg: Double = 0.0
    public var pfGc: Double = 0.5
    public var pfEll: Double = 0.08
    public var pfKRes: Double = 1e-6
    public var pfLoadingKind: PhaseFieldLoadingKind = .uniaxialStress
    public var pfCustomE11: Double = 1.0
    public var pfCustomE22: Double = 0.0
    public var pfCustomE12: Double = 0.0
    public var pfNotchKind: PhaseFieldNotchKind = .none
    public var pfBCX: EdgeBC2D = .dirichlet
    public var pfBCY: EdgeBC2D = .natural
    public var pfLx: Double = 1.0
    public var pfLy: Double = 0.6
    public var pfNx: Int = 24
    public var pfNy: Int = 16
    public var pfMeshJitter: Double = 0.0
    public var pfSolverMode: PhaseFieldSolverMode = .continuation
    public var pfLBFGSBackend: PhaseFieldLBFGSBackend = PhaseFieldLBFGSBackend.isWolfeBackendAvailable ? .wolfeMTM : .nativeSwift
    public var pfLBFGSPreconditioner: PhaseFieldPreconditionerKind = .adaptiveBlockSPD
    public var pfLBFGSLoadSteps: Int = 48
    public var pfLBFGSHistoryM: Int = 15
    public var pfLBFGSGradTol: Double = 1e-5
    public var pfLBFGSNoiseAmp: Double = 0.01
    public var pfLBFGSNoiseSeed: Int = 42
    public var pfLBFGSComputeStability: Bool = false

    public var is2DMode: Bool { formulation == .lagrangian2D }
    public var isPhaseField2DMode: Bool { formulation == .phaseField2D }

    public var dimensionMode: DimensionMode {
        switch formulation {
        case .lagrangian2D: return .twoD
        case .phaseField2D: return .phaseField2D
        default: return .oneD
        }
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

    private var solveTask: Task<Void, Never>? = nil
    private var solveGeneration: UInt64 = 0
    private var isApplyingPreset: Bool = false

    public var hasExportableData: Bool {
        !tree.branches.isEmpty || !tree.trivialSamples.isEmpty
    }

    public func noteUserConfigEdit() {
        if !isApplyingPreset && selectedPreset != nil {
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

    public func setDimensionMode(_ mode: DimensionMode) {
        guard mode != dimensionMode else { return }
        switch mode {
        case .oneD:
            applyPreset(.st21Sec4, autoRun: false)
        case .twoD:
            applyPreset(.scalar2DSquare4Well, autoRun: false)
        case .phaseField2D:
            applyPreset(.pf2DAT2UniaxialStrip, autoRun: false)
        }
    }

    public init() {
        applyPreset(.st21Sec4, autoRun: false)
    }

    public func applyPreset(_ preset: BuiltinPreset, autoRun: Bool = false) {
        isApplyingPreset = true
        defer { isApplyingPreset = false }

        selectedPreset = preset
        formulaError = nil
        formulaWarnings = []
        // Reset shared flags so no stale settings leak from a prior preset
        meshCenterGraded = false
        deduplicateMirrorTwins = false
        computeH1 = false
        useElasticFoundation = false
        cSym = 0.0
        twoWellA = 5.0
        traceBothSignsEven = true
        traceBothSignsOdd = false
        traceBothSignsSecondary = true
        autoPinEvenInterior = false
        pfCubicTextureF = 0.0
        pfCubicAngleDeg = 0.0
        pfMeshJitter = 0.0
        pfIrreversibilityMode = .monotoneEverywhere
        pfSolverMode = .continuation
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
        syncScanWindowToPotential()
        refreshPotentialPreview()
    }

    /// Called when the user switches Local Potential manually in the sidebar.
    public func handlePotentialChanged() {
        selectedPreset = nil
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
        let safeE = max(1e-4, pfYoungE.isFinite ? pfYoungE : 1.0)
        let safeNu = min(0.499, max(0.0, pfPoissonNu.isFinite ? pfPoissonNu : 0.25))
        let safeF = min(1.0, max(0.0, pfCubicTextureF.isFinite ? pfCubicTextureF : 0.0))
        let safePhi = pfCubicAngleDeg.isFinite ? pfCubicAngleDeg : 0.0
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
            cubicAngleDeg: safePhi
        )
        let e0: (Double, Double, Double)
        switch pfLoadingKind {
        case .uniaxialStress:
            if mat.split == .cubic {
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
        if formulation == .phaseField2D {
            let minNx = (pfBCX == .periodic) ? 3 : 4
            let minNy = (pfBCY == .periodic) ? 3 : 4
            let maxMesh = (pfSolverMode == .quasiStaticLBFGS) ? 256 : 64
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
            let safeE = max(1e-4, pfYoungE.isFinite ? pfYoungE : 1.0)
            if safeE != pfYoungE { pfYoungE = safeE }
            let safeNu = min(0.499, max(0.0, pfPoissonNu.isFinite ? pfPoissonNu : 0.25))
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

            let safeJitter = min(0.25, max(0.0, pfMeshJitter.isFinite ? pfMeshJitter : 0.0))
            if safeJitter != pfMeshJitter { pfMeshJitter = safeJitter }

            let mat = ElasticMaterial2D(
                youngE: safeE,
                poissonNu: safeNu,
                planeKind: pfPlaneKind,
                split: pfSplit,
                cubicTextureF: safeF,
                cubicAngleDeg: safePhi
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
            return PhaseFieldFracture2DModel(
                material: mat,
                pfKind: pfKind,
                gc: safeGc,
                ell: safeEll,
                kRes: safeKRes,
                lam2: effectiveLam2,
                irreversible: effectiveIrrev,
                irreversibilityMode: pfIrreversibilityMode,
                loadingKind: pfLoadingKind,
                customE0: (pfCustomE11, pfCustomE22, pfCustomE12),
                notchKind: pfNotchKind,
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
        case .lagrangian, .lagrangian2D, .phaseField2D:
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
            initialMuForNoTrivial: safeInitMu
        )
    }

    public func runContinuation() {
        cancelSolve()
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
        let expOpts = buildExplorerOptions()
        let isLBFGSMode = (formulation == .phaseField2D && pfSolverMode == .quasiStaticLBFGS)
        let lbfgsOpts = PhaseFieldLBFGSOptions(
            muMin: expOpts.continuation.muMin,
            muMax: expOpts.continuation.muMax,
            nLoadSteps: max(8, min(400, pfLBFGSLoadSteps)),
            backend: pfLBFGSBackend,
            preconditioner: pfLBFGSPreconditioner,
            historyM: max(3, min(40, pfLBFGSHistoryM)),
            maxLBFGSIters: 350,
            gradTol: max(1e-9, min(1e-2, pfLBFGSGradTol.isFinite ? pfLBFGSGradTol : 1e-5)),
            alMaxOuter: 6,
            alConstraintTol: 1e-5,
            noiseAmplitude: max(0.0, min(0.25, pfLBFGSNoiseAmp.isFinite ? pfLBFGSNoiseAmp : 0.01)),
            noiseSeed: UInt64(max(0, pfLBFGSNoiseSeed)),
            computeStability: pfLBFGSComputeStability
        )
        solveGeneration &+= 1
        let gen = solveGeneration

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

        solveTask = Task.detached(priority: .userInitiated) { [weak self] in
            let resultTree: BifurcationTree
            var lbfgsSummary: String? = nil
            if let pfModel = model as? PhaseFieldFracture2DModel {
                if isLBFGSMode {
                    let (t, st) = PhaseFieldLBFGSSolver.runQuasiStatic(
                        model: pfModel, options: lbfgsOpts, onProgress: progressCallback
                    )
                    resultTree = t
                    let usedBackend: PhaseFieldLBFGSBackend = (lbfgsOpts.backend == .wolfeMTM && !PhaseFieldLBFGSBackend.isWolfeBackendAvailable)
                        ? .nativeSwift
                        : lbfgsOpts.backend
                    lbfgsSummary = String(
                        format: "%@ · %d steps · %d iters · %d P-refreshes · %.2fs",
                        usedBackend.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.preconditionerRefreshes, st.elapsedSeconds
                    )
                } else {
                    resultTree = PhaseFieldSolvers.explore(model: pfModel, options: expOpts, onProgress: progressCallback)
                }
            } else {
                resultTree = RecursiveExplorer.explore(model: model, options: expOpts, onProgress: progressCallback)
            }
            guard !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                guard let self, self.solveGeneration == gen else { return }
                // Commit model metadata, tree, and inspection state atomically so mesh DOFs always match!
                self.activeModel = model
                self.activeContinuationOptions = expOpts.continuation
                self.activeFormulation = model.formulation
                self.activeParamLabel = model.parameterLabel
                self.activeNe = model.referenceElementCount
                self.hiddenBranchIDs.removeAll()
                self.inspection.hovered = nil
                self.inspection.pinned = nil
                self.resetAllZooms()

                self.tree = resultTree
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
        let colorIdx = tree.branches.firstIndex { $0.id == bp.parentBranchID } ?? 0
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
            pointIndex: 0,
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
        let colorIdx = branchID.flatMap { id in tree.branches.firstIndex { $0.id == id } } ?? 0
        let ptIdx: Int = {
            if let branchID, let br = tree.branches.first(where: { $0.id == branchID }),
               let i = br.points.firstIndex(where: { $0.id == pt.id }) {
                return i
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
