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
        case .lagrangian:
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
    public var customFormula: String = "e^2 / (2 + e^2)"
    public var useGradientWeight: Bool = false
    public var gradientWeightFormula: String = "0.5 * e / (1 + e)^3"
    public var gradientWeightError: String? = nil
    public var customParameters: [NamedParameterItem] = [
        NamedParameterItem(name: "a", value: 5.0),
        NamedParameterItem(name: "b", value: 2.0)
    ]
    public var formulaError: String? = nil

    // Lagrangian parameters
    public var lam1: Double = 0.0167
    public var useElasticFoundation: Bool = true
    public var lam2: Double = 0.45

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
    public var showRightInspector: Bool = true

    // MARK: - Live Solver State & Results
    public var isSolving: Bool = false
    public var progressFraction: Double = 0.0
    public var statusText: String = "Ready — press Run Continuation (⌘R)"
    public var tree: BifurcationTree = BifurcationTree()
    public var activeModel: (any VariationalModel)? = nil
    public var activeFormulation: FormulationKind = .lagrangian
    public var activeParamLabel: String = "ε̄"
    public var activeNe: Int = 140
    public private(set) var potentialPreview: PotentialPreviewData? = nil

    private var solveTask: Task<Void, Never>? = nil
    private var solveGeneration: UInt64 = 0

    public init() {
        applyPreset(.st21Sec4, autoRun: false)
    }

    public func applyPreset(_ preset: BuiltinPreset, autoRun: Bool = false) {
        selectedPreset = preset
        formulaError = nil
        gradientWeightError = nil
        useGradientWeight = false
        switch preset {
        case .st21Sec3:
            formulation = .lagrangian
            potentialSelection = .st21
            customFormula = "e^2 / (2 + e^2)"
            gradientWeightFormula = "1"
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
            customFormula = "e^2 / (2 + e^2)"
            gradientWeightFormula = "1"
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

        case .tb93TypeB:
            formulation = .lagrangian
            potentialSelection = .custom
            customFormula = "6 * (ln(1 + e) - e / (1 + e))"
            useGradientWeight = true
            gradientWeightFormula = "0.5 * e / (1 + e)^3"
            lam1 = 1.0 / 96.0
            useElasticFoundation = false
            lam2 = 1.0
            ne = 140
            meshBeta = 0.0
            muScanMin = 0.99
            muScanMax = 1.01
            muMin = 0.15
            muMax = 1.6
            maxPrimaryModes = 2
            maxDepth = 1
            maxTotalBranches = 6
            traceBothSignsEven = true
            traceBothSignsOdd = false
            autoPinEvenInterior = true
            thetaMu = 0.5
            dsInit = 0.03
            dsMax = 0.08
            maxSteps = 800
            panels = [
                PanelConfig(id: 0, xMeasure: .mu, yMeasure: .force),
                PanelConfig(id: 1, xMeasure: .mu, yMeasure: .energy),
                PanelConfig(id: 2, xMeasure: .mu, yMeasure: .maxField),
                PanelConfig(id: 3, xMeasure: .mu, yMeasure: .kappaRaw)
            ]

        case .eulerianBuriedATW:
            formulation = .eulerian
            potentialSelection = .buriedATWReduced
            customFormula = "(1 - 1/eta)^2 * (eta - a)^2"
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
            customFormula = "(eta - 1)^2 / (2 + (eta - 1)^2)"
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

    /// Keeps `muScanMin..muScanMax` bracketing the spinodal of the active potential when switching models.
    public func syncScanWindowToPotential() {
        switch potentialSelection {
        case .st21:
            muScanMin = 0.75
            muScanMax = useElasticFoundation ? 1.15 : 1.3
            if muMin >= muScanMin { muMin = 0.1 }
            if muMax <= muScanMax { muMax = 10.0 }
        case .st21Eulerian:
            if eulerianParam == .meanAntiStrainP {
                muScanMin = 1.65
                muScanMax = 3.8
                muMin = min(muMin, 1.2)
                muMax = max(muMax, 4.5)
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
                muMin = min(muMin, 0.8)
                muMax = max(muMax, 3.4)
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
            if let (sM, sP) = Smooth2WellPotential(a: twoWellA).spinodalInterval {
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
                } else {
                    muScanMin = sM - 0.05
                    muScanMax = sP.isFinite ? (sP + 0.1) : (sM + 1.5)
                }
            }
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
            let varNames = (formulation == .eulerian) ? ["eta", "u", "e", "x"] : ["e", "eps", "x", "eta", "u"]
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

    /// Pure, non-mutating gradient-weight resolver (`h(eps)` or `h(eta)`); returns `nil` when disabled.
    public func resolveGradientWeight() -> Result<(any PotentialFunction)?, Error> {
        guard useGradientWeight else { return .success(nil) }
        var dict: [String: Double] = [:]
        for item in customParameters {
            let k = item.name.trimmingCharacters(in: .whitespaces)
            if !k.isEmpty { dict[k] = item.value }
        }
        let lowerBound = (formulation == .eulerian) ? 0.0 : -Double.infinity
        let varNames = (formulation == .eulerian) ? ["eta", "u", "e", "x"] : ["e", "eps", "x", "eta", "u"]
        do {
            let hw = try CustomExpressionPotential(
                formula: gradientWeightFormula,
                variableNames: varNames,
                parameters: dict,
                lowerDomainBound: lowerBound,
                scanRange: (formulation == .eulerian ? 0.05 : -0.9)...max(6.0, muMax)
            )
            return .success(hw)
        } catch {
            return .failure(error)
        }
    }

    /// Recomputes `formulaError`, `gradientWeightError`, and cached `potentialPreview` outside `View.body`.
    public func refreshPotentialPreview() {
        switch resolveGradientWeight() {
        case .failure(let error):
            gradientWeightError = error.localizedDescription
        case .success:
            gradientWeightError = nil
        }

        switch resolvePotential() {
        case .failure(let error):
            formulaError = error.localizedDescription
            potentialPreview = nil
        case .success(let pot):
            formulaError = nil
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

    public func buildModel() -> (any VariationalModel)? {
        refreshPotentialPreview()
        guard case .success(let pot) = resolvePotential(),
              case .success(let gradWeight) = resolveGradientWeight() else { return nil }
        let clampedNe = max(20, min(400, ne))
        let mesh = HermiteMesh1D(ne: clampedNe, beta: max(0.0, meshBeta), center: meshCenterGraded)
        switch formulation {
        case .lagrangian:
            let effectiveLam2 = useElasticFoundation ? max(1e-4, lam2) : .infinity
            return LagrangianST21Model(
                lam1: max(1e-5, lam1),
                lam2: effectiveLam2,
                mesh: mesh,
                potential: pot,
                gradientWeight: gradWeight
            )
        case .eulerian:
            return EulerianAntiCrackModel(
                alpha: max(1e-8, alpha),
                cSym: max(0.0, cSym),
                paramKind: eulerianParam,
                mesh: mesh,
                potential: pot,
                gradientWeight: gradWeight
            )
        }
    }

    public func buildExplorerOptions() -> ExplorerOptions {
        let cont = ContinuationOptions(
            muMin: muMin,
            muMax: muMax,
            dsInit: max(1e-4, dsInit),
            dsMin: 1e-5,
            dsMax: max(1e-3, dsMax),
            maxSteps: max(50, maxSteps),
            thetaMu: max(1e-4, thetaMu),
            stopOnReconnect: true,
            computeH1: computeH1,
            refineFolds: true,
            refineMaxwells: true,
            trackedEigsCount: 10
        )
        return ExplorerOptions(
            muScanMin: min(muScanMin, muScanMax),
            muScanMax: max(muScanMin, muScanMax),
            nScanTrivial: 220,
            maxPrimaryModes: max(1, maxPrimaryModes),
            maxDepth: max(1, min(3, maxDepth)),
            maxTotalBranches: max(1, maxTotalBranches),
            traceBothSignsForEvenModes: traceBothSignsEven,
            traceBothSignsForOddModes: traceBothSignsOdd,
            traceBothSignsForSecondary: traceBothSignsSecondary,
            deduplicateMirrorTwins: deduplicateMirrorTwins,
            autoPinEvenInteriorModes: autoPinEvenInterior,
            continuation: cont,
            initialMuForNoTrivial: initialMuUnfolded
        )
    }

    public func runContinuation() {
        cancelSolve()
        guard let model = buildModel() else {
            statusText = formulaError ?? "Invalid model configuration."
            return
        }
        let expOpts = buildExplorerOptions()
        solveGeneration &+= 1
        let gen = solveGeneration

        isSolving = true
        progressFraction = 0.02
        statusText = "Starting VarCont continuation..."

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
                    guard let self, self.solveGeneration == gen else { return }
                    self.progressFraction = prog.fraction
                    self.statusText = prog.statusText
                }
            }
        }

        solveTask = Task.detached(priority: .userInitiated) { [weak self] in
            let resultTree = RecursiveExplorer.explore(model: model, options: expOpts, onProgress: progressCallback)
            guard !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                guard let self, self.solveGeneration == gen else { return }
                // Commit model metadata, tree, and inspection state atomically so mesh DOFs always match!
                self.activeModel = model
                self.activeFormulation = model.formulation
                self.activeParamLabel = model.parameterLabel
                self.activeNe = model.mesh.ne
                self.hiddenBranchIDs.removeAll()
                self.inspection.hovered = nil
                self.inspection.pinned = nil
                self.resetAllZooms()

                self.tree = resultTree
                self.isSolving = false
                self.progressFraction = 1.0
                let ms = String(format: "%.2fs", resultTree.elapsedSeconds)
                self.statusText = "\(resultTree.branches.count) branches · \(resultTree.secondaryBifurcations.count) secondary BPs · \(ms)"
                if let br = resultTree.branches.first, !br.points.isEmpty {
                    let mid = br.points.count / 2
                    self.inspection.pinned = HoverInspectionState.Target(
                        branchID: br.id,
                        branchLabel: br.label,
                        pointIndex: mid,
                        point: br.points[mid],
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
        let contOpts = buildExplorerOptions().continuation
        let existing = tree.branches
        solveGeneration &+= 1
        let gen = solveGeneration
        isSolving = true
        statusText = "Tracing secondary branch from \(bp.parentBranchLabel) (μ = \(String(format: "%.4f", bp.mu)))..."

        solveTask = Task.detached(priority: .userInitiated) { [weak self] in
            let child = RecursiveExplorer.traceSingleSecondaryBranch(
                model: model, bp: bp, sign: sign, existingBranches: existing, options: contOpts
            )
            var newSec: [SecondaryBifurcation] = []
            if let child, child.points.count >= 3, !Task.isCancelled {
                newSec = RecursiveExplorer.detectSecondaryBifurcations(
                    model: model, branch: child, thetaMu: contOpts.thetaMu
                )
            }
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.solveGeneration == gen else { return }
                self.isSolving = false
                if let child, child.points.count >= 3 {
                    self.tree.branches.append(child)
                    self.tree.secondaryBifurcations.append(contentsOf: newSec)
                    if let idx = self.tree.secondaryBifurcations.firstIndex(where: { $0.id == bp.id }) {
                        self.tree.secondaryBifurcations[idx].tracedChildBranchIDs.append(child.id)
                    }
                    self.statusText = "Added \(child.label) (\(child.points.count) pts, \(newSec.count) child BPs)"
                } else {
                    self.statusText = "Could not switch onto secondary branch at μ = \(String(format: "%.4f", bp.mu))"
                }
            }
        }
    }

    /// 1-click trace from a trivial BifurcationPoint in the tree inspector.
    public func traceTrivialBP(_ bif: BifurcationPoint, sign: Int, pinMidpoint: Bool) {
        guard !isSolving, let model = activeModel ?? buildModel() else { return }
        var contOpts = buildExplorerOptions().continuation
        var pinDOFs: [Int] = []
        if pinMidpoint, let mid = model.mesh.midpointDisplacementFreeDOF {
            pinDOFs = [mid]
        }
        contOpts.pinDOFs = pinDOFs
        contOpts.muBifStart = bif.muC
        solveGeneration &+= 1
        let gen = solveGeneration
        isSolving = true
        let sLabel = sign > 0 ? "+v" : "−v"
        statusText = "Tracing trivial bifurcation n=\(bif.modeN) (\(sLabel))..."

        solveTask = Task.detached(priority: .userInitiated) { [weak self] in
            var traced: Branch? = nil
            if let sw = ContinuationEngine.branchSwitchFromTrivial(
                model: model, bif: bif, sign: sign, delta: 0.03, thetaMu: contOpts.thetaMu, pinDOFs: pinDOFs
            ) {
                traced = ContinuationEngine.continueBranch(
                    model: model, wStart: sw.w, muStart: sw.mu, tWStart: sw.tW, tMuStart: sw.tMu,
                    label: "n=\(bif.modeN) (\(sLabel))\(pinMidpoint ? " [pin]" : "")",
                    depth: 1, parentBranchID: nil, parentBifurcationID: bif.id,
                    modeN: bif.modeN, sign: sign, options: contOpts
                )
            }
            var newSec: [SecondaryBifurcation] = []
            if let traced, !Task.isCancelled {
                newSec = RecursiveExplorer.detectSecondaryBifurcations(
                    model: model, branch: traced, thetaMu: contOpts.thetaMu
                )
            }
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.solveGeneration == gen else { return }
                self.isSolving = false
                if let traced {
                    self.tree.branches.append(traced)
                    self.tree.secondaryBifurcations.append(contentsOf: newSec)
                    self.statusText = "Added \(traced.label) (\(traced.points.count) pts, \(newSec.count) secondary BPs)"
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
