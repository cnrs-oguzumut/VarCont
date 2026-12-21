import Foundation
import AppKit
import CoreGraphics
import UniformTypeIdentifiers
import VarContCore

// MARK: - Enums & DTOs

public enum SpectralProblemKind: String, CaseIterable, Identifiable, Sendable {
    case both = "Ball + Cone"
    case ballOnly = "Ball Nᵢ"
    case coneOnly = "Cone δα≥0"
    public var id: String { rawValue }
}

public enum SpectralNormAxis: String, CaseIterable, Identifiable, Sendable {
    case schurL2 = "Schur L² (Gc/ℓ)"
    case coupledHessian = "Coupled H̃"
    public var id: String { rawValue }
}

public enum SpectralModeSelection: Hashable, Sendable {
    case cone
    case ball(Int) // 1-based mode rank

    public var label: String {
        switch self {
        case .cone: return "β⁺ (Cone)"
        case .ball(let k): return "β⁽\(k)⁾"
        }
    }
}

public enum SpectralModeViewLayout: String, CaseIterable, Identifiable, Sendable {
    case gallery = "Gallery"
    case detail = "Detail"
    case energySlice = "Energy Slice & Kick"
    public var id: String { rawValue }
}

public enum SpectralDetailFieldKind: String, CaseIterable, Identifiable, Sendable {
    case damageBeta = "Damage β"
    case displacementPerturbation = "Disp. v + Quiver"
    case perturbedDamage = "α* + h·β"
    public var id: String { rawValue }
}

public struct SpectralScanEntry: Identifiable, Sendable {
    public let pointIndex: Int
    public let pointID: UUID
    public let mu: Double
    public let maxAlpha: Double
    public let nNeg: Int
    public let freeAlphaNodes: Int
    public let ballEigsSchur: [Double]
    public let ballEigsCoupled: [Double]
    public let lambdaConeSchur: Double
    public let lambdaConeCoupled: Double
    public let isIncrementallyStable: Bool
    public let isConicStable: Bool
    public let regime: SpectralStabilityRegime

    public var id: UUID { pointID }

    public func ballEigs(for axis: SpectralNormAxis) -> [Double] {
        axis == .schurL2 ? ballEigsSchur : ballEigsCoupled
    }

    public func coneEig(for axis: SpectralNormAxis) -> Double {
        axis == .schurL2 ? lambdaConeSchur : lambdaConeCoupled
    }
}

public enum SpectralStepPayload: Sendable {
    case dim1(SpectralStabilitySnapshot1D)
    case dim2(
        SpectralStabilitySnapshot2D,
        baseSnapshot: FieldSnapshot2D,
        galleryGeometry: MeshGeometry,
        thumbnails: [SpectralModeSelection: CGImage],
        baseAlphaThumbnail: CGImage?
    )
}

public struct SpectralStepInspection: Sendable {
    public let pointID: UUID
    public let pointIndex: Int
    public let branchID: UUID?
    public let branchLabel: String
    public let mu: Double
    public let boundMode: SpectralStabilityBoundMode
    public let zState: [Double]
    public let alphaLower: [Double]
    public let usedPlasticHistoryReplay: Bool
    public let payload: SpectralStepPayload

    public var regime: SpectralStabilityRegime {
        switch payload {
        case .dim1(let s): return s.regime
        case .dim2(let s, _, _, _, _): return s.regime
        }
    }

    public var nNeg: Int {
        switch payload {
        case .dim1(let s): return s.nNeg
        case .dim2(let s, _, _, _, _): return s.nNeg
        }
    }

    public var freeAlphaNodes: Int {
        switch payload {
        case .dim1(let s): return s.freeAlphaNodes
        case .dim2(let s, _, _, _, _): return s.freeAlphaNodes
        }
    }

    public var maxAlpha: Double {
        switch payload {
        case .dim1(let s): return s.maxAlpha
        case .dim2(let s, _, _, _, _): return s.maxAlpha
        }
    }

    public var isDim2: Bool {
        if case .dim2 = payload { return true }
        return false
    }

    public func ballEigenvalues(for axis: SpectralNormAxis) -> [Double] {
        switch payload {
        case .dim1(let s):
            return axis == .schurL2 ? (s.modes.isEmpty ? [] : s.ballSchurRitzEigs) : s.modes.map(\.eigenvalueCoupled)
        case .dim2(let s, _, _, _, _):
            return axis == .schurL2 ? (s.modes.isEmpty ? [] : s.ballSchurRitzEigs) : s.modes.map(\.eigenvalueCoupled)
        }
    }

    public func coneEigenvalue(for axis: SpectralNormAxis) -> Double? {
        switch payload {
        case .dim1(let s):
            let v = axis == .schurL2 ? s.lambdaConeSchur : s.lambdaConeCoupled
            return v.isNaN ? nil : v
        case .dim2(let s, _, _, _, _):
            guard s.conic != nil else { return nil }
            let v = axis == .schurL2 ? (s.conic?.lambdaCone ?? .nan) : s.lambdaConeCoupled
            return v.isNaN ? nil : v
        }
    }

    public func modeVectors(for sel: SpectralModeSelection) -> (coupled: [Double], deltaAlpha: [Double])? {
        switch (payload, sel) {
        case (.dim1(let s), .cone):
            guard s.freeAlphaNodes > 0 else { return nil }
            return (s.coneModeCoupled, s.coneModeDeltaAlpha)
        case (.dim1(let s), .ball(let k)):
            guard let m = s.modes.first(where: { $0.index == k }) else { return nil }
            return (m.modeCoupled, m.modeDeltaAlpha)
        case (.dim2(let s, _, _, _, _), .cone):
            guard s.freeAlphaNodes > 0, let c = s.conic else { return nil }
            return (c.modeCoupled, c.modeDeltaAlpha)
        case (.dim2(let s, _, _, _, _), .ball(let k)):
            guard let m = s.modes.first(where: { $0.index == k }) else { return nil }
            return (m.modeCoupled, m.modeDeltaAlpha)
        }
    }
}

public struct SpectralProbeResult: Sendable {
    public let mode: SpectralModeSelection
    public let hUsed: Double
    public let energyBefore: Double
    public let energyAfter: Double
    public let forceBefore: Double
    public let forceAfter: Double
    public let converged: Bool
    public let xs1D: [Double]?
    public let alphaBefore1D: [Double]?
    public let alphaAfter1D: [Double]?
    public let thumbBefore2D: CGImage?
    public let thumbAfter2D: CGImage?
    public let snapshotAfter2D: FieldSnapshot2D?
}

private struct SpectralCacheKey: Hashable, Sendable {
    let solveGen: UInt64
    let branchID: UUID?
    let pointID: UUID
    let problemKind: SpectralProblemKind
    let kModes: Int
    let boundMode: SpectralStabilityBoundMode
    let showGBs: Bool
}

private struct SpectralJSONExport: Codable {
    let modelSummary: String
    let boundMode: String
    let normAxis: String
    let activeMu: Double?
    let activeNNeg: Int?
    let activeRegime: String?
    let activeStepModes: [ModeRow]
    let scanEntries: [ScanRow]
    struct ModeRow: Codable {
        let label: String
        let isCone: Bool
        let isGoldstone: Bool
        let schurRayleigh: Double?
        let eigenvalueCoupled: Double?
        let damageFraction: Double?
    }
    struct ScanRow: Codable {
        let stepIndex: Int
        let mu: Double?
        let maxAlpha: Double?
        let nNeg: Int
        let freeAlphaNodes: Int
        let regime: String
        let ballSchur: [Double?]
        let ballCoupled: [Double?]
        let coneSchur: Double?
        let coneCoupled: Double?
    }
}

// MARK: - Supported Model Dispatch Wrapper

enum SpectralModelWrapper: Sendable {
    case pf2D(PhaseFieldFracture2DModel)
    case bilayer2D(BilayerFracture2DModel)
    case pf1D(PhaseField1DModel)

    static func from(_ model: (any VariationalModel)?) -> SpectralModelWrapper? {
        if let m = model as? PhaseFieldFracture2DModel { return .pf2D(m) }
        if let m = model as? BilayerFracture2DModel { return .bilayer2D(m) }
        if let m = model as? PhaseField1DModel { return .pf1D(m) }
        return nil
    }

    var nFreeDOFs: Int {
        switch self {
        case .pf2D(let m): return m.nFreeDOFs
        case .bilayer2D(let m): return m.nFreeDOFs
        case .pf1D(let m): return m.nFreeDOFs
        }
    }

    var isIrreversible: Bool {
        switch self {
        case .pf2D(let m): return m.irreversible
        case .bilayer2D(let m): return m.film.irreversible
        case .pf1D(let m): return m.irreversible
        }
    }

    var usesPlasticHistory: Bool {
        switch self {
        case .pf2D(let m): return m.usesPlasticSubstrateHistory
        case .bilayer2D(let m): return m.hasPlasticContinuumSubstrate || m.usesPlasticSubstrateHistory
        case .pf1D(let m): return m.usesPlasticHistory
        }
    }

    var is2D: Bool {
        if case .pf1D = self { return false }
        return true
    }

    var isBilayer1D: Bool {
        if case .pf1D(let m) = self { return m.isDeformableSubstrate }
        return false
    }

    var summaryTitle: String {
        switch self {
        case .pf2D(let m):
            let bcTag = (m.mesh.bcX == .periodic || m.mesh.bcY == .periodic) ? "Periodic" : "Non-Periodic"
            let geoTag = m.mesh.isTriangular ? "P1 Tri" : (m.mesh.isStructured ? "Rect" : "Custom Q1")
            let irrevTag = m.irreversible ? "Irrev" : "Rev"
            return "2D Phase-Field · \(geoTag) · \(bcTag) · \(m.pfKind.rawValue.uppercased()) \(irrevTag)"
        case .bilayer2D(let m):
            let irrevTag = m.film.irreversible ? "Irrev" : "Rev"
            let geoTag = m.film.mesh.isTriangular ? "P1 Tri" : (m.film.mesh.isStructured ? "Structured" : "Custom Q1")
            return "2D 5-DOF Bilayer · \(geoTag) · \(m.film.pfKind.rawValue.uppercased()) \(irrevTag)"
        case .pf1D(let m):
            let subTag: String
            switch m.substrateMode {
            case .none: subTag = "Freestanding"
            case .stiffWinkler: subTag = "Stiff Winkler"
            case .deformableContinuum: subTag = "Compliant Bilayer"
            }
            let bcTag = m.mesh.bc == .periodic ? "Periodic" : "Dirichlet"
            let irrevTag = m.irreversible ? "Irrev" : "Rev"
            return "1D \(subTag) · \(bcTag) · \(m.pfKind.rawValue.uppercased()) \(irrevTag)"
        }
    }
}

// MARK: - Spectral Stability Coordinator

@Observable @MainActor
public final class SpectralStabilityCoordinator {
    // Settings
    public var problemKind: SpectralProblemKind = .both
    public var kModes: Int = 6
    public var boundMode: SpectralStabilityBoundMode = .preStep
    public var normAxis: SpectralNormAxis = .schurL2
    public var followMainSelection: Bool = true
    public var selectedMode: SpectralModeSelection = .ball(1)
    public var viewLayout: SpectralModeViewLayout = .gallery
    public var detailFieldKind: SpectralDetailFieldKind = .damageBeta
    public var showMaxAlphaOverlay: Bool = true
    public var showRegimeShading: Bool = true
    public var showGBsInGallery: Bool = true
    public var showWireframeInDetail: Bool = false
    public var deformScaleInDetail: Float = 0.0
    public var showSubstrateV1D: Bool = true
    public var showPerturbed1D: Bool = true
    public var probeHValue: Double = 0.0

    // Outputs
    public var activeStepResult: SpectralStepInspection? = nil
    public var branchScanEntries: [SpectralScanEntry] = []
    public var activeEnergySlice: ModeEnergySliceResult? = nil
    public var probeResult: SpectralProbeResult? = nil
    public var isComputingStep: Bool = false
    public var isScanningBranch: Bool = false
    public var scanProgress: Double = 0.0
    public var scanStatusText: String = ""
    public var isComputingSlice: Bool = false
    public var isProbing: Bool = false
    public var lastError: String? = nil
    public var lockedBranchID: UUID? = nil
    public var lockedPointIndex: Int = 0

    // Internal cache & concurrency guards
    private var boundSolveGeneration: UInt64 = 0
    private var stepGeneration: UInt64 = 0
    private var scanGeneration: UInt64 = 0
    private var sliceGeneration: UInt64 = 0
    private var probeGeneration: UInt64 = 0
    private var debounceTask: Task<Void, Never>? = nil
    private var stepTask: Task<Void, Never>? = nil
    private var scanTask: Task<Void, Never>? = nil
    private var sliceTask: Task<Void, Never>? = nil
    private var probeTask: Task<Void, Never>? = nil
    private var stepCache: [SpectralCacheKey: SpectralStepInspection] = [:]
    private var stepCacheOrder: [SpectralCacheKey] = []
    private let maxCacheEntries = 24
    private var lastSyncedPointID: UUID? = nil
    private var scannedBranchID: UUID? = nil

    public init() {}

    public func cancelAll() {
        stepGeneration &+= 1
        scanGeneration &+= 1
        sliceGeneration &+= 1
        probeGeneration &+= 1
        debounceTask?.cancel(); debounceTask = nil
        stepTask?.cancel(); stepTask = nil
        scanTask?.cancel(); scanTask = nil
        sliceTask?.cancel(); sliceTask = nil
        probeTask?.cancel(); probeTask = nil
        isComputingStep = false
        isScanningBranch = false
        isComputingSlice = false
        isProbing = false
    }

    public func clearScanEntries() {
        cancelScan()
        scannedBranchID = nil
        branchScanEntries.removeAll()
        scanProgress = 0.0
        scanStatusText = ""
    }

    public func cancelScan() {
        scanGeneration &+= 1
        scanTask?.cancel(); scanTask = nil
        isScanningBranch = false
        scanStatusText = "Cancelled"
    }

    public func cancelProbe() {
        probeGeneration &+= 1
        probeTask?.cancel(); probeTask = nil
        isProbing = false
    }

    public func activeBranchAndIndex(vm: StudioViewModel) -> (branch: Branch, index: Int)? {
        if followMainSelection {
            // Strictly track pinned (NOT 120 Hz hovered!)
            if let pinned = vm.inspection.pinned,
               let brID = pinned.branchID,
               let br = vm.tree.branches.first(where: { $0.id == brID }),
               let idx = br.points.firstIndex(where: { $0.id == pinned.point.id }) {
                return (br, idx)
            }
            if let info = vm.activeInspectedBranchInfo, !info.branch.points.isEmpty {
                return (info.branch, info.branch.points.count - 1)
            }
            return nil
        } else {
            if let brID = lockedBranchID,
               let br = vm.tree.branches.first(where: { $0.id == brID }),
               !br.points.isEmpty {
                return (br, min(max(0, lockedPointIndex), br.points.count - 1))
            }
            if let info = vm.activeInspectedBranchInfo, !info.branch.points.isEmpty {
                return (info.branch, min(max(0, lockedPointIndex), info.branch.points.count - 1))
            }
            return nil
        }
    }

    public func syncWithMainStudio(vm: StudioViewModel, forceRecompute: Bool = false) {
        if vm.solveGeneration != boundSolveGeneration {
            cancelAll()
            boundSolveGeneration = vm.solveGeneration
            stepCache.removeAll()
            stepCacheOrder.removeAll()
            branchScanEntries.removeAll()
            scannedBranchID = nil
            activeStepResult = nil
            activeEnergySlice = nil
            probeResult = nil
            lastSyncedPointID = nil
            lastError = nil
        }
        guard followMainSelection || forceRecompute else { return }
        guard let (br, idx) = activeBranchAndIndex(vm: vm) else { return }
        if let prevScanned = scannedBranchID, prevScanned != br.id {
            clearScanEntries()
        }
        let ptID = br.points[idx].id
        if !forceRecompute && ptID == lastSyncedPointID && activeStepResult?.pointID == ptID {
            return
        }
        lockedBranchID = br.id
        lockedPointIndex = idx
        lastSyncedPointID = ptID
        scheduleStepCompute(vm: vm, debounceMs: forceRecompute ? 0 : 60)
    }

    public func stepBy(_ delta: Int, vm: StudioViewModel) {
        guard let (br, idx) = activeBranchAndIndex(vm: vm), !br.points.isEmpty else { return }
        let next = min(max(0, idx + delta), br.points.count - 1)
        guard next != idx else { return }
        jumpToStep(index: next, branch: br, vm: vm)
    }

    public func jumpToStep(index: Int, branch: Branch, vm: StudioViewModel) {
        guard !branch.points.isEmpty else { return }
        let clamped = min(max(0, index), branch.points.count - 1)
        if let prevScanned = scannedBranchID, prevScanned != branch.id {
            clearScanEntries()
        }
        lockedBranchID = branch.id
        lockedPointIndex = clamped
        lastSyncedPointID = branch.points[clamped].id
        if followMainSelection {
            let pt = branch.points[clamped]
            let cIdx = vm.tree.branches.firstIndex(where: { $0.id == branch.id }) ?? 0
            vm.inspectingInnerSteps = false
            vm.inspection.hovered = nil
            vm.inspection.pinned = HoverInspectionState.Target(
                branchID: branch.id, branchLabel: branch.label,
                pointIndex: clamped, point: pt, colorIndex: cIdx
            )
        }
        scheduleStepCompute(vm: vm, debounceMs: 40)
    }

    public func selectMode(_ mode: SpectralModeSelection, vm: StudioViewModel) {
        guard selectedMode != mode else { return }
        selectedMode = mode
        cancelProbe()
        probeResult = nil
        computeEnergySlice(vm: vm)
    }

    public func invalidateAndRecompute(vm: StudioViewModel) {
        cancelProbe()
        probeResult = nil
        activeEnergySlice = nil
        scheduleStepCompute(vm: vm, debounceMs: 0)
    }

    private func scheduleStepCompute(vm: StudioViewModel, debounceMs: Int) {
        debounceTask?.cancel()
        if debounceMs <= 0 {
            computeActiveStep(vm: vm)
            return
        }
        debounceTask = Task { @MainActor [weak self, weak vm] in
            do {
                try await Task.sleep(for: .milliseconds(debounceMs))
            } catch {
                return
            }
            guard let self, let vm else { return }
            self.computeActiveStep(vm: vm)
        }
    }

    // MARK: - Single-Step Spectral Compute

    public func computeActiveStep(vm: StudioViewModel) {
        guard let wrapper = SpectralModelWrapper.from(vm.activeModel) else {
            stepGeneration &+= 1
            stepTask?.cancel(); stepTask = nil
            isComputingStep = false
            sliceGeneration &+= 1
            sliceTask?.cancel(); sliceTask = nil
            isComputingSlice = false
            activeEnergySlice = nil
            cancelProbe()
            probeResult = nil
            activeStepResult = nil
            return
        }
        guard let (br, pIdx) = activeBranchAndIndex(vm: vm), pIdx < br.points.count else {
            stepGeneration &+= 1
            stepTask?.cancel(); stepTask = nil
            isComputingStep = false
            sliceGeneration &+= 1
            sliceTask?.cancel(); sliceTask = nil
            isComputingSlice = false
            activeEnergySlice = nil
            cancelProbe()
            probeResult = nil
            activeStepResult = nil
            return
        }
        let pt = br.points[pIdx]
        let solveGen = vm.solveGeneration
        let key = SpectralCacheKey(
            solveGen: solveGen,
            branchID: br.id,
            pointID: pt.id,
            problemKind: problemKind,
            kModes: max(1, min(12, kModes)),
            boundMode: boundMode,
            showGBs: showGBsInGallery
        )
        if let cached = stepCache[key] {
            stepGeneration &+= 1
            stepTask?.cancel()
            stepTask = nil
            isComputingStep = false
            cancelProbe()
            activeStepResult = cached
            probeResult = nil
            normalizeSelectedMode(for: cached)
            computeEnergySlice(vm: vm)
            return
        }

        stepGeneration &+= 1
        let myGen = stepGeneration
        stepTask?.cancel()
        sliceGeneration &+= 1
        sliceTask?.cancel(); sliceTask = nil
        isComputingSlice = false
        activeEnergySlice = nil
        cancelProbe()
        probeResult = nil
        isComputingStep = true
        lastError = nil

        let pointsCopy = br.points
        let brID = br.id
        let brLabel = br.label
        let pk = problemKind
        let kReq = max(1, min(12, kModes))
        let bMode = boundMode
        let showGBs = showGBsInGallery

        stepTask = Task.detached(priority: .userInitiated) {
            let inspection = Self.computeStepWorker(
                wrapper: wrapper,
                points: pointsCopy,
                pIdx: pIdx,
                branchID: brID,
                branchLabel: brLabel,
                problemKind: pk,
                kModes: kReq,
                boundMode: bMode,
                showGBs: showGBs
            )
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self, weak vm] in
                guard let self, let vm, self.stepGeneration == myGen, vm.solveGeneration == solveGen else { return }
                self.isComputingStep = false
                guard let inspection else {
                    self.lastError = "Unable to evaluate Hessian at step \(pIdx + 1)."
                    return
                }
                self.storeInCache(key: key, value: inspection)
                self.activeStepResult = inspection
                self.probeResult = nil
                self.normalizeSelectedMode(for: inspection)
                self.computeEnergySlice(vm: vm)
            }
        }
    }

    private func normalizeSelectedMode(for res: SpectralStepInspection) {
        switch selectedMode {
        case .cone:
            if res.coneEigenvalue(for: normAxis) == nil {
                selectedMode = .ball(1)
            }
        case .ball(let k):
            let count: Int
            switch res.payload {
            case .dim1(let s): count = s.modes.count
            case .dim2(let s, _, _, _, _): count = s.modes.count
            }
            if count == 0 {
                if res.coneEigenvalue(for: normAxis) != nil { selectedMode = .cone }
            } else if k < 1 || k > count {
                selectedMode = .ball(1)
            }
        }
    }

    private func storeInCache(key: SpectralCacheKey, value: SpectralStepInspection) {
        stepCache[key] = value
        stepCacheOrder.removeAll(where: { $0 == key })
        stepCacheOrder.append(key)
        while stepCacheOrder.count > maxCacheEntries {
            let evict = stepCacheOrder.removeFirst()
            stepCache.removeValue(forKey: evict)
        }
    }

    // MARK: - Full Branch Spectrum Scan (O(N) forward pass)

    public func scanBranchSpectrum(vm: StudioViewModel) {
        guard let wrapper = SpectralModelWrapper.from(vm.activeModel) else { return }
        guard let (br, _) = activeBranchAndIndex(vm: vm), !br.points.isEmpty else { return }

        scanGeneration &+= 1
        let myGen = scanGeneration
        let solveGen = vm.solveGeneration
        scanTask?.cancel()
        scannedBranchID = br.id
        isScanningBranch = true
        scanProgress = 0.0
        scanStatusText = "Scanning \(br.points.count) steps..."
        branchScanEntries.removeAll()
        lastError = nil

        let pointsCopy = br.points
        let pk = problemKind
        let kReq = max(1, min(12, kModes))
        let bMode = boundMode

        scanTask = Task.detached(priority: .userInitiated) {
            let total = pointsCopy.count
            var collected: [SpectralScanEntry] = []
            collected.reserveCapacity(total)

            var lastEmit = Date.distantPast
            switch wrapper {
            case .pf2D(let model):
                var alphaLB = model.irreversible ? model.initialNotchAlphaLowerBound() : [Double](repeating: 0.0, count: model.mesh.nNodes)
                var subHist = model.usesPlasticSubstrateHistory ? model.makeZeroSubstrateHistory() : nil
                for i in 0..<total {
                    if Task.isCancelled { return }
                    let pt = pointsCopy[i]
                    let z = Self.resolveStateVector(model: .pf2D(model), pt: pt)
                    let preLB = alphaLB
                    let postLB = Self.advanceAlphaLower2D(prev: alphaLB, z: z, mesh: model.mesh, irreversible: model.irreversible, mode: model.irreversibilityMode, lockThreshold: model.crackLockThreshold)
                    let useLB = (bMode == .preStep) ? preLB : postLB
                    let snap = model.evalSpectralStabilitySnapshot(
                        zFree: z, mu: pt.mu, alphaLower: useLB,
                        computeBall: pk != .coneOnly, computeCone: pk != .ballOnly,
                        kModes: kReq, substrateHistory: subHist
                    )
                    collected.append(SpectralScanEntry(
                        pointIndex: i, pointID: pt.id, mu: pt.mu, maxAlpha: snap.maxAlpha,
                        nNeg: snap.nNeg, freeAlphaNodes: snap.freeAlphaNodes,
                        ballEigsSchur: snap.modes.isEmpty ? [] : snap.ballSchurRitzEigs,
                        ballEigsCoupled: snap.modes.map(\.eigenvalueCoupled),
                        lambdaConeSchur: snap.conic?.lambdaCone ?? .nan,
                        lambdaConeCoupled: snap.lambdaConeCoupled,
                        isIncrementallyStable: snap.isIncrementallyStable,
                        isConicStable: snap.conic?.isUnilaterallyStable ?? true,
                        regime: snap.regime
                    ))
                    alphaLB = postLB
                    if let sh = subHist {
                        subHist = model.commitSubstrateHistory(zFree: z, mu: pt.mu, previous: sh)
                    }
                    let now = Date()
                    if i == total - 1 || now.timeIntervalSince(lastEmit) > 0.10 {
                        lastEmit = now
                        let partial = collected
                        let frac = Double(i + 1) / Double(total)
                        await MainActor.run { [weak self, weak vm] in
                            guard let self, let vm, self.scanGeneration == myGen, vm.solveGeneration == solveGen else { return }
                            self.branchScanEntries = partial
                            self.scanProgress = frac
                            self.scanStatusText = "Step \(i + 1)/\(total)"
                        }
                    }
                }

            case .bilayer2D(let model):
                let fMesh = model.film.mesh
                var alphaLB = model.film.irreversible ? model.film.initialNotchAlphaLowerBound() : [Double](repeating: 0.0, count: fMesh.nNodes)
                var subHist = model.makeZeroSubstratePlasticHistory()
                var intHist: SubstratePlasticHistory? = model.usesPlasticSubstrateHistory ? model.makeZeroInterfaceSlipHistory() : nil
                let needsCommit = model.hasPlasticContinuumSubstrate || model.usesPlasticSubstrateHistory
                for i in 0..<total {
                    if Task.isCancelled { return }
                    let pt = pointsCopy[i]
                    let z = Self.resolveStateVector(model: .bilayer2D(model), pt: pt)
                    let preLB = alphaLB
                    let postLB = Self.advanceAlphaLower2D(prev: alphaLB, z: z, mesh: fMesh, irreversible: model.film.irreversible, mode: model.film.irreversibilityMode, lockThreshold: model.film.crackLockThreshold)
                    let useLB = (bMode == .preStep) ? preLB : postLB
                    let snap = model.evalSpectralStabilitySnapshot(
                        zFree: z, mu: pt.mu, alphaLower: useLB,
                        computeBall: pk != .coneOnly, computeCone: pk != .ballOnly,
                        kModes: kReq, subPlasticHistory: subHist, intSlipHistory: intHist
                    )
                    collected.append(SpectralScanEntry(
                        pointIndex: i, pointID: pt.id, mu: pt.mu, maxAlpha: snap.maxAlpha,
                        nNeg: snap.nNeg, freeAlphaNodes: snap.freeAlphaNodes,
                        ballEigsSchur: snap.modes.isEmpty ? [] : snap.ballSchurRitzEigs,
                        ballEigsCoupled: snap.modes.map(\.eigenvalueCoupled),
                        lambdaConeSchur: snap.conic?.lambdaCone ?? .nan,
                        lambdaConeCoupled: snap.lambdaConeCoupled,
                        isIncrementallyStable: snap.isIncrementallyStable,
                        isConicStable: snap.conic?.isUnilaterallyStable ?? true,
                        regime: snap.regime
                    ))
                    alphaLB = postLB
                    if needsCommit {
                        let next = model.commitHistory(zFree: z, mu: pt.mu, subPlasticHistory: subHist, intSlipHistory: intHist)
                        subHist = next.substrate
                        intHist = next.interface
                    }
                    let now = Date()
                    if i == total - 1 || now.timeIntervalSince(lastEmit) > 0.10 {
                        lastEmit = now
                        let partial = collected
                        let frac = Double(i + 1) / Double(total)
                        await MainActor.run { [weak self, weak vm] in
                            guard let self, let vm, self.scanGeneration == myGen, vm.solveGeneration == solveGen else { return }
                            self.branchScanEntries = partial
                            self.scanProgress = frac
                            self.scanStatusText = "Step \(i + 1)/\(total)"
                        }
                    }
                }

            case .pf1D(let model):
                var alphaLB = model.irreversible ? model.initialDamageLowerBound() : [Double](repeating: 0.0, count: model.mesh.nNodes)
                var subHist: PlasticHistory1D? = model.usesSubstratePlasticHistory ? model.makeZeroSubstratePlasticHistory() : nil
                var intHist: InterfaceSlipHistory1D? = model.usesInterfaceSlipHistory ? model.makeZeroInterfaceSlipHistory() : nil
                for i in 0..<total {
                    if Task.isCancelled { return }
                    let pt = pointsCopy[i]
                    let z = Self.resolveStateVector(model: .pf1D(model), pt: pt)
                    let preLB = alphaLB
                    let postLB = Self.advanceAlphaLower1D(prev: alphaLB, z: z, mesh: model.mesh, irreversible: model.irreversible, mode: model.irreversibilityMode, lockThreshold: model.crackLockThreshold)
                    let useLB = (bMode == .preStep) ? preLB : postLB
                    let snap = model.evalSpectralStabilitySnapshot(
                        zFree: z, mu: pt.mu, alphaLower: useLB,
                        computeBall: pk != .coneOnly, computeCone: pk != .ballOnly,
                        kModes: kReq, subPlasticHistory: subHist, intSlipHistory: intHist
                    )
                    collected.append(SpectralScanEntry(
                        pointIndex: i, pointID: pt.id, mu: pt.mu, maxAlpha: snap.maxAlpha,
                        nNeg: snap.nNeg, freeAlphaNodes: snap.freeAlphaNodes,
                        ballEigsSchur: snap.modes.isEmpty ? [] : snap.ballSchurRitzEigs,
                        ballEigsCoupled: snap.modes.map(\.eigenvalueCoupled),
                        lambdaConeSchur: snap.lambdaConeSchur,
                        lambdaConeCoupled: snap.lambdaConeCoupled,
                        isIncrementallyStable: snap.isIncrementallyStable,
                        isConicStable: snap.isConicStable,
                        regime: snap.regime
                    ))
                    alphaLB = postLB
                    if let sh = subHist { subHist = model.commitSubstrateHistory(zFree: z, mu: pt.mu, previous: sh) }
                    if let ih = intHist { intHist = model.commitInterfaceSlipHistory(zFree: z, previous: ih) }
                    let now = Date()
                    if i == total - 1 || now.timeIntervalSince(lastEmit) > 0.08 {
                        lastEmit = now
                        let partial = collected
                        let frac = Double(i + 1) / Double(total)
                        await MainActor.run { [weak self, weak vm] in
                            guard let self, let vm, self.scanGeneration == myGen, vm.solveGeneration == solveGen else { return }
                            self.branchScanEntries = partial
                            self.scanProgress = frac
                            self.scanStatusText = "Step \(i + 1)/\(total)"
                        }
                    }
                }
            }

            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self, weak vm] in
                guard let self, let vm, self.scanGeneration == myGen, vm.solveGeneration == solveGen else { return }
                self.branchScanEntries = collected
                self.scanProgress = 1.0
                self.isScanningBranch = false
                self.scanStatusText = "Scanned \(collected.count) steps"
            }
        }
    }

    // MARK: - 1D Energy Slice for Selected Mode

    public func computeEnergySlice(vm: StudioViewModel) {
        guard let wrapper = SpectralModelWrapper.from(vm.activeModel),
              let res = activeStepResult,
              let vecs = res.modeVectors(for: selectedMode),
              let br = vm.tree.branches.first(where: { $0.id == res.branchID }) else {
            sliceGeneration &+= 1
            sliceTask?.cancel(); sliceTask = nil
            isComputingSlice = false
            activeEnergySlice = nil
            return
        }
        sliceGeneration &+= 1
        let myGen = sliceGeneration
        let solveGen = vm.solveGeneration
        sliceTask?.cancel()
        isComputingSlice = true

        let pointsCopy = br.points
        let pIdx = res.pointIndex
        let zStar = res.zState
        let mu = res.mu
        let lb = res.alphaLower
        let modeCoupled = vecs.coupled
        let modeDA = vecs.deltaAlpha

        sliceTask = Task.detached(priority: .userInitiated) {
            let slice: ModeEnergySliceResult
            switch wrapper {
            case .pf2D(let m):
                let subHist = m.usesPlasticSubstrateHistory ? Self.replaySubHist2D(model: m, points: pointsCopy, count: pIdx) : nil
                let eStar = m.evalEnergyAndGradient(zFree: zStar, mu: mu, substrateHistory: subHist, computeDiagnostics: false).energy
                slice = PhaseFieldStabilityAnalyzer.evalModeEnergySlice(
                    zStar: zStar, modeCoupled: modeCoupled, modeDeltaAlpha: modeDA,
                    alphaLower: lb, alphaNodeToCoupled: m.mesh.alphaNodeToCoupled,
                    energyStar: eStar
                ) { zTry in
                    m.evalEnergyAndGradient(zFree: zTry, mu: mu, substrateHistory: subHist, computeDiagnostics: false).energy
                }

            case .bilayer2D(let m):
                let hist = Self.replayBilayerHist(model: m, points: pointsCopy, count: pIdx)
                let eStar = m.evalEnergyAndGradient(zFree: zStar, mu: mu, subPlasticHistory: hist.sub, intSlipHistory: hist.int, computeDiagnostics: false).energy
                slice = PhaseFieldStabilityAnalyzer.evalModeEnergySlice(
                    zStar: zStar, modeCoupled: modeCoupled, modeDeltaAlpha: modeDA,
                    alphaLower: lb, alphaNodeToCoupled: m.film.mesh.alphaNodeToCoupled,
                    energyStar: eStar
                ) { zTry in
                    m.evalEnergyAndGradient(zFree: zTry, mu: mu, subPlasticHistory: hist.sub, intSlipHistory: hist.int, computeDiagnostics: false).energy
                }

            case .pf1D(let m):
                let hist = Self.replayHist1D(model: m, points: pointsCopy, count: pIdx)
                slice = m.evalModeEnergySlice(
                    zStar: zStar, mu: mu, modeCoupled: modeCoupled, modeDeltaAlpha: modeDA,
                    alphaLower: lb, subPlasticHistory: hist.sub, intSlipHistory: hist.int
                )
            }
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self, weak vm] in
                guard let self, let vm, self.sliceGeneration == myGen, vm.solveGeneration == solveGen else { return }
                self.isComputingSlice = false
                self.activeEnergySlice = slice
                self.probeHValue = slice.hOpt
            }
        }
    }

    // MARK: - Non-Mutating Fixed-μ Probe Kick

    public func runProbeKick(vm: StudioViewModel) {
        guard let wrapper = SpectralModelWrapper.from(vm.activeModel),
              let res = activeStepResult,
              let vecs = res.modeVectors(for: selectedMode),
              let br = vm.tree.branches.first(where: { $0.id == res.branchID }) else { return }

        probeGeneration &+= 1
        let myGen = probeGeneration
        let solveGen = vm.solveGeneration
        probeTask?.cancel()
        isProbing = true
        lastError = nil

        let pointsCopy = br.points
        let pIdx = res.pointIndex
        let zStar = res.zState
        let mu = res.mu
        let lb = res.alphaLower
        let modeCoupled = vecs.coupled
        let modeSel = selectedMode
        let hUse = probeHValue
        let solverMode2D = vm.pfSolverMode
        let useLBFGS1D = (vm.effectivePF1DSolverMode == .quasiStaticLBFGS)
        let probeOpts2D = vm.captureModelConfig().buildLBFGSOptions(
            expOpts: vm.buildExplorerOptions(), forceCPU: false, recordInner: false, livePreview: false
        )
        let showGBs = showGBsInGallery
        let baseThumb2D: CGImage? = {
            if case .dim2(_, _, _, _, let bt) = res.payload { return bt }
            return nil
        }()
        let cachedGeom: MeshGeometry? = {
            if case .dim2(_, _, let g, _, _) = res.payload { return g }
            return nil
        }()

        probeTask = Task.detached(priority: .userInitiated) {
            var zPert = zStar
            for i in 0..<zPert.count where i < modeCoupled.count {
                zPert[i] += hUse * modeCoupled[i]
            }

            let probeOut: SpectralProbeResult
            switch wrapper {
            case .pf2D(let m):
                for nd in 0..<m.mesh.nNodes {
                    let da = m.mesh.alphaNodeToCoupled[nd]
                    zPert[da] = min(1.0, max(lb[nd], zPert[da]))
                }
                let subHist = m.usesPlasticSubstrateHistory ? Self.replaySubHist2D(model: m, points: pointsCopy, count: pIdx) : nil
                let stBefore = m.evalState(wFree: zStar, mu: mu, needJac: false, substrateHistory: subHist)
                let relaxed: (z: [Double], energy: Double, force: Double, converged: Bool)
                if solverMode2D == .newtonTR {
                    relaxed = PhaseFieldNewtonTRSolver.probeFixedMuTRON(
                        model: m, mu: mu, zInit: zPert, alphaLower: lb,
                        substrateHistory: subHist, options: probeOpts2D
                    )
                } else if solverMode2D == .quasiStaticLBFGS {
                    relaxed = PhaseFieldLBFGSSolver.probeFixedMuAL(
                        model: m, mu: mu, zInit: zPert, alphaLower: lb,
                        substrateHistory: subHist, options: probeOpts2D
                    )
                } else {
                    let rAM = PhaseFieldSolvers.solveFixedMuAM(
                        model: m, zInit: zPert, alphaLower: lb, mu: mu,
                        substrateHistory: subHist, maxAMIter: 80, tol: 1e-7
                    )
                    let maxProjRes: Double = {
                        let r = rAM.state.residual
                        guard rAM.state.valid,
                              rAM.state.energy.isFinite,
                              rAM.state.force.isFinite,
                              !rAM.z.isEmpty,
                              r.count == rAM.z.count else {
                            return .infinity
                        }
                        let mask = rAM.fixedMask
                        var mx = 0.0
                        for i in 0..<r.count {
                            if i < mask.count && mask[i] { continue }
                            let v = abs(r[i])
                            if !v.isFinite { return .infinity }
                            if v > mx { mx = v }
                        }
                        return mx
                    }()
                    let didConv = rAM.state.valid && !Task.isCancelled && maxProjRes <= 1e-4
                    relaxed = (rAM.z, rAM.state.energy, rAM.state.force, didConv)
                }
                let snapAfter = m.fieldSnapshot2D(zFree: relaxed.z, mu: mu)
                let thumbAfter = cachedGeom.flatMap {
                    VectorExporter.renderSpectralModeThumbnailCGImage(
                        snapshot: snapAfter, geometry: $0, displayMode: .damageAlpha,
                        colormap: .inferno, symmetric: false, showGBs: showGBs, maxSide: 280
                    )
                }
                probeOut = SpectralProbeResult(
                    mode: modeSel, hUsed: hUse,
                    energyBefore: stBefore.energy, energyAfter: relaxed.energy,
                    forceBefore: stBefore.force, forceAfter: relaxed.force,
                    converged: relaxed.converged,
                    xs1D: nil, alphaBefore1D: nil, alphaAfter1D: nil,
                    thumbBefore2D: baseThumb2D, thumbAfter2D: thumbAfter, snapshotAfter2D: snapAfter
                )

            case .bilayer2D(let m):
                let fMesh = m.film.mesh
                for nd in 0..<fMesh.nNodes {
                    let da = fMesh.alphaNodeToCoupled[nd]
                    zPert[da] = min(1.0, max(lb[nd], zPert[da]))
                }
                let hist = Self.replayBilayerHist(model: m, points: pointsCopy, count: pIdx)
                let stBefore = m.evalState(wFree: zStar, mu: mu, needJac: false, subPlasticHistory: hist.sub, intSlipHistory: hist.int)
                let relaxed: (z: [Double], energy: Double, force: Double, converged: Bool)
                if solverMode2D == .newtonTR {
                    relaxed = PhaseFieldNewtonTRSolver.probeBilayerFixedMuTRON(
                        model: m, mu: mu, zInit: zPert, alphaLower: lb,
                        subPlasticHistory: hist.sub, intSlipHistory: hist.int, options: probeOpts2D
                    )
                } else if solverMode2D == .quasiStaticLBFGS {
                    relaxed = PhaseFieldLBFGSSolver.probeBilayerFixedMuAL(
                        model: m, mu: mu, zInit: zPert, alphaLower: lb,
                        subPlasticHistory: hist.sub, intSlipHistory: hist.int, options: probeOpts2D
                    )
                } else {
                    relaxed = PhaseFieldSolvers.probeBilayerFixedMuAM(
                        model: m, mu: mu, zInit: zPert, alphaLower: lb,
                        subPlasticHistory: hist.sub, intSlipHistory: hist.int
                    )
                }
                let snapAfter = m.fieldSnapshot2D(zFree: relaxed.z, mu: mu)
                let thumbAfter = cachedGeom.flatMap {
                    VectorExporter.renderSpectralModeThumbnailCGImage(
                        snapshot: snapAfter, geometry: $0, displayMode: .damageAlpha,
                        colormap: .inferno, symmetric: false, showGBs: showGBs, maxSide: 280
                    )
                }
                probeOut = SpectralProbeResult(
                    mode: modeSel, hUsed: hUse,
                    energyBefore: stBefore.energy, energyAfter: relaxed.energy,
                    forceBefore: stBefore.force, forceAfter: relaxed.force,
                    converged: relaxed.converged,
                    xs1D: nil, alphaBefore1D: nil, alphaAfter1D: nil,
                    thumbBefore2D: baseThumb2D, thumbAfter2D: thumbAfter, snapshotAfter2D: snapAfter
                )

            case .pf1D(let m):
                let fm = m.mesh
                for nd in 0..<fm.nNodes {
                    let da = fm.alphaNodeToCoupled[nd]
                    zPert[da] = min(1.0, max(lb[nd], zPert[da]))
                }
                let hist = Self.replayHist1D(model: m, points: pointsCopy, count: pIdx)
                let stBefore = m.evalState(wFree: zStar, mu: mu, needJac: false, subPlasticHistory: hist.sub, intSlipHistory: hist.int)
                let relaxed = useLBFGS1D
                    ? OneDLBFGSSolver.probePhaseField1DFixedMuAL(
                        model: m, mu: mu, zInit: zPert, alphaLower: lb, subHistory: hist.sub, intHistory: hist.int
                    )
                    : PhaseField1DSolvers.probeFixedMuAM(
                        model: m, mu: mu, zInit: zPert, alphaLower: lb, subHistory: hist.sub, intHistory: hist.int
                    )
                let xs = (0..<fm.nNodes).map { fm.nodes[$0] }
                let aBefore = (0..<fm.nNodes).map { zStar[fm.alphaNodeToCoupled[$0]] }
                let aAfter = (0..<fm.nNodes).map { relaxed.z[fm.alphaNodeToCoupled[$0]] }
                probeOut = SpectralProbeResult(
                    mode: modeSel, hUsed: hUse,
                    energyBefore: stBefore.energy, energyAfter: relaxed.energy,
                    forceBefore: stBefore.force, forceAfter: relaxed.force,
                    converged: relaxed.converged,
                    xs1D: xs, alphaBefore1D: aBefore, alphaAfter1D: aAfter,
                    thumbBefore2D: nil, thumbAfter2D: nil, snapshotAfter2D: nil
                )
            }

            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self, weak vm] in
                guard let self, let vm, self.probeGeneration == myGen, vm.solveGeneration == solveGen else { return }
                self.isProbing = false
                self.probeResult = probeOut
            }
        }
    }

    // MARK: - Detail Snapshot Builder & Main Studio Push

    public func buildDetailSnapshot2D(vm: StudioViewModel) -> (snapshot: FieldSnapshot2D, displayMode: Field2DDisplayMode, colormap: MeshColormap, showQuiver: Bool)? {
        guard let res = activeStepResult,
              case .dim2(let snap2D, let baseSnap, _, _, _) = res.payload else { return nil }
        let daNodes: [Double]?
        let coupled: [Double]?
        let isCone: Bool
        switch selectedMode {
        case .cone:
            daNodes = snap2D.conic?.modeDeltaAlpha
            coupled = snap2D.conic?.modeCoupled
            isCone = true
        case .ball(let k):
            guard let m = snap2D.modes.first(where: { $0.index == k }) else { return nil }
            daNodes = m.modeDeltaAlpha
            coupled = m.modeCoupled
            isCone = false
        }
        guard let da = daNodes else { return nil }

        func extractGrid(_ nodal: [Double]) -> [Double] {
            if let m = vm.activeModel as? PhaseFieldFracture2DModel {
                return m.extractAlphaDisplayGrid(nodal)
            } else if let m = vm.activeModel as? BilayerFracture2DModel {
                return m.extractAlphaDisplayGrid(nodal)
            }
            return Self.mapNodalToDisplayGrid(nodal, baseSnap: baseSnap)
        }

        if detailFieldKind == .displacementPerturbation, let vec = coupled {
            let mesh: QuadMesh2D
            let filmSlice: [Double]
            if let m = vm.activeModel as? PhaseFieldFracture2DModel {
                mesh = m.mesh
                filmSlice = vec
            } else if let m = vm.activeModel as? BilayerFracture2DModel {
                mesh = m.film.mesh
                filmSlice = Array(vec.prefix(m.nFilmDOFs))
            } else {
                let gridMode = extractGrid(da)
                return (baseSnap.withConicMode(gridMode), .conicMode, .coolwarm, false)
            }
            if !mesh.isStructured {
                var w1Nodes = [Double](repeating: 0.0, count: mesh.nNodes)
                var w2Nodes = [Double](repeating: 0.0, count: mesh.nNodes)
                for nd in 0..<mesh.nNodes {
                    let d1 = mesh.u1DOF[nd]
                    let d2 = mesh.u2DOF[nd]
                    w1Nodes[nd] = (d1 >= 0 && d1 < filmSlice.count) ? filmSlice[d1] : 0.0
                    w2Nodes[nd] = (d2 >= 0 && d2 < filmSlice.count) ? filmSlice[d2] : 0.0
                }
                return (
                    baseSnap.withPerturbationVector(
                        w1: mesh.mapNodalToDisplay(w1Nodes),
                        w2: mesh.mapNodalToDisplay(w2Nodes)
                    ),
                    .dispMag,
                    .viridis,
                    true
                )
            }
            let fields = mesh.extractDisplayGridFields(filmSlice)
            return (baseSnap.withPerturbationVector(w1: fields.w1, w2: fields.w2), .dispMag, .viridis, true)
        }

        if detailFieldKind == .perturbedDamage {
            let alphaBase = baseSnap.alpha ?? [Double](repeating: 0.0, count: (baseSnap.nx + 1) * (baseSnap.ny + 1))
            let gridBeta = extractGrid(da)
            let gridLB = extractGrid(res.alphaLower)
            let hUse = probeHValue
            var pert = alphaBase
            for i in 0..<min(pert.count, gridBeta.count) {
                let lbVal = (i < gridLB.count) ? gridLB[i] : 0.0
                pert[i] = min(1.0, max(lbVal, pert[i] + hUse * gridBeta[i]))
            }
            return (baseSnap.withAlpha(pert), .damageAlpha, .inferno, false)
        }

        let gridMode = extractGrid(da)
        let isSigned = (gridMode.min() ?? 0.0) < -1e-4
        let cmap: MeshColormap = (isCone && !isSigned) ? .inferno : .coolwarm
        return (baseSnap.withConicMode(gridMode), .conicMode, cmap, false)
    }

    public func pushSelectedModeToMainStudio(vm: StudioViewModel) {
        guard let res = activeStepResult,
              case .dim2(let snap2D, let baseSnap, _, _, _) = res.payload,
              let vecs = res.modeVectors(for: selectedMode) else { return }
        let gridMode: [Double]
        if let m = vm.activeModel as? PhaseFieldFracture2DModel {
            gridMode = m.extractAlphaDisplayGrid(vecs.deltaAlpha)
        } else if let m = vm.activeModel as? BilayerFracture2DModel {
            gridMode = m.extractAlphaDisplayGrid(vecs.deltaAlpha)
        } else {
            gridMode = Self.mapNodalToDisplayGrid(vecs.deltaAlpha, baseSnap: baseSnap)
        }
        if vm.inspection.pinned?.point.id != res.pointID,
           let brID = res.branchID,
           let brIdx = vm.tree.branches.firstIndex(where: { $0.id == brID }) {
            let br = vm.tree.branches[brIdx]
            if res.pointIndex >= 0 && res.pointIndex < br.points.count {
                let pt = br.points[res.pointIndex]
                vm.inspectingInnerSteps = false
                vm.inspection.hovered = nil
                vm.inspection.pinned = HoverInspectionState.Target(
                    branchID: br.id,
                    branchLabel: br.label,
                    pointIndex: res.pointIndex,
                    point: pt,
                    colorIndex: brIdx
                )
            }
        }
        let isCone: Bool
        let lambdaVal: Double
        let isStable: Bool
        let isBilateral: Bool
        switch selectedMode {
        case .cone:
            isCone = true
            lambdaVal = snap2D.conic?.lambdaCone ?? .nan
            isStable = snap2D.conic?.isUnilaterallyStable ?? true
            isBilateral = snap2D.conic?.isPurelyBilateral ?? false
        case .ball(let k):
            isCone = false
            let m = snap2D.modes.first(where: { $0.index == k })
            lambdaVal = m?.eigenvalueCoupled ?? .nan
            isStable = snap2D.isIncrementallyStable
            isBilateral = true
        }
        vm.conicInspection = StudioViewModel.ConicInspectionReadout(
            pointID: res.pointID,
            lambdaCone: lambdaVal,
            nNegUnconstrained: snap2D.nNeg,
            isStable: isStable,
            isPurelyBilateral: isBilateral,
            gridMode: gridMode,
            isIncrementalMode: !isCone
        )
        vm.field2DDisplayMode = .conicMode
        vm.field2DColormap = (gridMode.min() ?? 0.0) < -1e-4 ? .coolwarm : .inferno
        vm.conicAutoSwitchToken &+= 1
    }

    // MARK: - Exports (POSIX dot notation, zero commas)

    public func exportSpectrumCSV(vm: StudioViewModel) {
        guard !branchScanEntries.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "spectral_stability_spectrum.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let maxK = branchScanEntries.map { max($0.ballEigsSchur.count, $0.ballEigsCoupled.count) }.max() ?? 0
        var header = ["step", "mu", "max_alpha", "n_neg", "free_alpha_nodes", "regime", "lambda_cone_schur", "lambda_cone_coupled"]
        for k in 1...max(1, maxK) { header.append("lambda_ball_schur_\(k)") }
        for k in 1...max(1, maxK) { header.append("lambda_ball_coupled_\(k)") }
        var lines: [String] = [header.joined(separator: ",")]
        func fmt(_ v: Double) -> String {
            v.isFinite ? String(format: "%.8e", locale: Locale(identifier: "en_US_POSIX"), v) : ""
        }
        for e in branchScanEntries {
            var cols = [
                "\(e.pointIndex)", fmt(e.mu), fmt(e.maxAlpha), "\(e.nNeg)", "\(e.freeAlphaNodes)",
                "\"\(e.regime.rawValue)\"", fmt(e.lambdaConeSchur), fmt(e.lambdaConeCoupled)
            ]
            for k in 0..<max(1, maxK) { cols.append(k < e.ballEigsSchur.count ? fmt(e.ballEigsSchur[k]) : "") }
            for k in 0..<max(1, maxK) { cols.append(k < e.ballEigsCoupled.count ? fmt(e.ballEigsCoupled[k]) : "") }
            lines.append(cols.joined(separator: ","))
        }
        let text = lines.joined(separator: "\n") + "\n"
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            lastError = "CSV export failed: \(error.localizedDescription)"
        }
    }

    public func exportModesJSON(vm: StudioViewModel) {
        let modelSummary = SpectralModelWrapper.from(vm.activeModel)?.summaryTitle ?? "Phase-Field"
        func fin(_ v: Double) -> Double? { v.isFinite ? v : nil }
        var modeRows: [SpectralJSONExport.ModeRow] = []
        if let res = activeStepResult {
            switch res.payload {
            case .dim2(let snap, _, _, _, _):
                if snap.freeAlphaNodes > 0, let c = snap.conic {
                    modeRows.append(.init(
                        label: c.isPurelyBilateral ? "β+ (Bilateral)" : "β+ (Cone)",
                        isCone: true, isGoldstone: false,
                        schurRayleigh: fin(c.lambdaCone),
                        eigenvalueCoupled: fin(snap.lambdaConeCoupled),
                        damageFraction: nil
                    ))
                }
                for m in snap.modes {
                    modeRows.append(.init(
                        label: "β(\(m.index)) (Ball)",
                        isCone: false, isGoldstone: m.isGoldstone,
                        schurRayleigh: fin(m.schurRayleigh),
                        eigenvalueCoupled: fin(m.eigenvalueCoupled),
                        damageFraction: fin(m.damageFraction)
                    ))
                }
            case .dim1(let snap):
                if snap.freeAlphaNodes > 0, !snap.lambdaConeSchur.isNaN {
                    modeRows.append(.init(
                        label: snap.isPurelyBilateral ? "β+ (Bilateral)" : "β+ (Cone)",
                        isCone: true, isGoldstone: false,
                        schurRayleigh: fin(snap.lambdaConeSchur),
                        eigenvalueCoupled: fin(snap.lambdaConeCoupled),
                        damageFraction: nil
                    ))
                }
                for m in snap.modes {
                    modeRows.append(.init(
                        label: "β(\(m.index)) (Ball)",
                        isCone: false, isGoldstone: m.isGoldstone,
                        schurRayleigh: fin(m.schurRayleigh),
                        eigenvalueCoupled: fin(m.eigenvalueCoupled),
                        damageFraction: fin(m.damageFraction)
                    ))
                }
            }
        }
        let payload = SpectralJSONExport(
            modelSummary: modelSummary,
            boundMode: boundMode.rawValue,
            normAxis: normAxis.rawValue,
            activeMu: activeStepResult.flatMap { fin($0.mu) },
            activeNNeg: activeStepResult?.nNeg,
            activeRegime: activeStepResult?.regime.rawValue,
            activeStepModes: modeRows,
            scanEntries: branchScanEntries.map { e in
                SpectralJSONExport.ScanRow(
                    stepIndex: e.pointIndex,
                    mu: fin(e.mu),
                    maxAlpha: fin(e.maxAlpha),
                    nNeg: e.nNeg,
                    freeAlphaNodes: e.freeAlphaNodes,
                    regime: e.regime.rawValue,
                    ballSchur: e.ballEigsSchur.map(fin),
                    ballCoupled: e.ballEigsCoupled.map(fin),
                    coneSchur: fin(e.lambdaConeSchur),
                    coneCoupled: fin(e.lambdaConeCoupled)
                )
            }
        )
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "spectral_stability_data.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try enc.encode(payload)
            try data.write(to: url, options: .atomic)
        } catch {
            lastError = "JSON export failed: \(error.localizedDescription)"
        }
    }

    public func exportFigure(vm: StudioViewModel, asPDF: Bool) {
        guard let figData = buildExportFigureData(vm: vm) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [asPDF ? .pdf : .png]
        panel.nameFieldStringValue = asPDF ? "spectral_stability_figure.pdf" : "spectral_stability_figure.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let out = VectorExporter.exportSpectralStabilityFigureData(figData, asPDF: asPDF) else {
            lastError = "Failed to render figure."
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try out.write(to: url, options: .atomic)
        } catch {
            lastError = "Figure export failed: \(error.localizedDescription)"
        }
    }

    private func buildExportFigureData(vm: StudioViewModel) -> VectorExporter.SpectralExportFigureData? {
        let modelSummary = SpectralModelWrapper.from(vm.activeModel)?.summaryTitle ?? "Phase-Field Model"
        let axis = normAxis
        let mus = branchScanEntries.map(\.mu)
        let maxK = branchScanEntries.map { $0.ballEigs(for: axis).count }.max() ?? 0
        var ballSeries: [[Double]] = []
        for m in 0..<maxK {
            ballSeries.append(branchScanEntries.map { e in
                let arr = e.ballEigs(for: axis)
                return m < arr.count ? arr[m] : .nan
            })
        }
        let coneSeries = branchScanEntries.map { $0.coneEig(for: axis) }
        let maxAlphas = branchScanEntries.map(\.maxAlpha)
        let activeMu = activeStepResult?.mu ?? .nan

        func fmtEig(_ v: Double, _ format: String = "%+.3e") -> String {
            guard v.isFinite else {
                if v.isInfinite { return v > 0 ? "+∞" : "-∞" }
                return "—"
            }
            return String(format: format, locale: Locale(identifier: "en_US_POSIX"), v)
        }
        var cards: [(label: String, valueText: String, image: CGImage?, profileX: [Double]?, profileY: [Double]?, isNonNegative: Bool)] = []
        if let res = activeStepResult {
            switch res.payload {
            case .dim2(let snap, _, _, let thumbs, _):
                if snap.freeAlphaNodes > 0, let c = snap.conic {
                    let v = axis == .schurL2 ? c.lambdaCone : snap.lambdaConeCoupled
                    cards.append(("β⁺ ≥ 0 (Cone)", "λ₊ = \(fmtEig(v))", thumbs[.cone], nil, nil, !c.isPurelyBilateral))
                }
                for m in snap.modes.prefix(5) {
                    let v = axis == .schurL2 ? m.schurRayleigh : m.eigenvalueCoupled
                    cards.append(("β⁽\(m.index)⁾ (Ball)", "λ = \(fmtEig(v))", thumbs[.ball(m.index)], nil, nil, false))
                }
            case .dim1(let snap):
                if snap.freeAlphaNodes > 0, !snap.lambdaConeSchur.isNaN {
                    let v = axis == .schurL2 ? snap.lambdaConeSchur : snap.lambdaConeCoupled
                    cards.append(("β⁺ ≥ 0 (Cone)", "λ₊ = \(fmtEig(v))", nil, snap.xs, snap.coneModeDeltaAlpha, !snap.isPurelyBilateral))
                }
                for m in snap.modes.prefix(5) {
                    let v = axis == .schurL2 ? m.schurRayleigh : m.eigenvalueCoupled
                    cards.append(("β⁽\(m.index)⁾ (Ball)", "λ = \(fmtEig(v))", nil, snap.xs, m.modeDeltaAlpha, false))
                }
            }
        }
        let slice = activeEnergySlice
        return VectorExporter.SpectralExportFigureData(
            title: "VarCont — Spectral Stability Analysis",
            subtitle: "\(modelSummary) · \(boundMode.rawValue) · \(activeStepResult.map { "μ = \(fmtEig($0.mu, "%.5g")) · n₋ = \($0.nNeg < 0 ? "—" : "\($0.nNeg)") · \($0.regime.rawValue)" } ?? "")",
            axisLabel: axis.rawValue,
            mus: mus,
            ballSeries: ballSeries,
            coneSeries: coneSeries,
            maxAlphas: maxAlphas,
            activeMu: activeMu,
            modeCards: cards,
            sliceTitle: "Energy Slice ΔE(h) · \(selectedMode.label)",
            sliceH: slice?.samplesH ?? [],
            sliceDeltaE: slice?.samplesDeltaE ?? [],
            sliceHOpt: slice?.hOpt ?? 0.0
        )
    }

    // MARK: - Non-Isolated Pure Workers

    private nonisolated static func resolveStateVector(model: SpectralModelWrapper, pt: BranchPoint) -> [Double] {
        if pt.w.count == model.nFreeDOFs { return pt.w }
        switch model {
        case .pf2D(let m): return m.homogeneousState(mu: pt.mu)
        case .bilayer2D(let m): return m.homogeneousState(mu: pt.mu)
        case .pf1D(let m): return m.homogeneousState(mu: pt.mu)
        }
    }

    private nonisolated static func advanceAlphaLower2D(
        prev: [Double], z: [Double], mesh: QuadMesh2D,
        irreversible: Bool, mode: PhaseFieldIrreversibilityMode, lockThreshold: Double
    ) -> [Double] {
        guard irreversible else { return [Double](repeating: 0.0, count: mesh.nNodes) }
        var out = prev
        for nd in 0..<mesh.nNodes {
            let a = min(1.0, max(out[nd], z[mesh.alphaNodeToCoupled[nd]]))
            if mode == .monotoneEverywhere || a >= lockThreshold {
                out[nd] = a
            }
        }
        return out
    }

    private nonisolated static func advanceAlphaLower1D(
        prev: [Double], z: [Double], mesh: LineMesh1D,
        irreversible: Bool, mode: PhaseFieldIrreversibilityMode, lockThreshold: Double
    ) -> [Double] {
        guard irreversible else { return [Double](repeating: 0.0, count: mesh.nNodes) }
        var out = prev
        for nd in 0..<mesh.nNodes {
            let a = min(1.0, max(out[nd], z[mesh.alphaNodeToCoupled[nd]]))
            if mode == .monotoneEverywhere || a >= lockThreshold {
                out[nd] = a
            }
        }
        return out
    }

    private nonisolated static func replaySubHist2D(model: PhaseFieldFracture2DModel, points: [BranchPoint], count: Int) -> SubstratePlasticHistory {
        var h = model.makeZeroSubstrateHistory()
        for j in 0..<min(count, points.count) {
            let z = resolveStateVector(model: .pf2D(model), pt: points[j])
            h = model.commitSubstrateHistory(zFree: z, mu: points[j].mu, previous: h)
        }
        return h
    }

    private nonisolated static func replayBilayerHist(model: BilayerFracture2DModel, points: [BranchPoint], count: Int) -> (sub: J2PlasticHistory2D, int: SubstratePlasticHistory?) {
        var s = model.makeZeroSubstratePlasticHistory()
        var iH: SubstratePlasticHistory? = model.usesPlasticSubstrateHistory ? model.makeZeroInterfaceSlipHistory() : nil
        guard model.hasPlasticContinuumSubstrate || model.usesPlasticSubstrateHistory else { return (s, iH) }
        for j in 0..<min(count, points.count) {
            let z = resolveStateVector(model: .bilayer2D(model), pt: points[j])
            let nxt = model.commitHistory(zFree: z, mu: points[j].mu, subPlasticHistory: s, intSlipHistory: iH)
            s = nxt.substrate
            iH = nxt.interface
        }
        return (s, iH)
    }

    private nonisolated static func replayHist1D(model: PhaseField1DModel, points: [BranchPoint], count: Int) -> (sub: PlasticHistory1D?, int: InterfaceSlipHistory1D?) {
        var s: PlasticHistory1D? = model.usesSubstratePlasticHistory ? model.makeZeroSubstratePlasticHistory() : nil
        var iH: InterfaceSlipHistory1D? = model.usesInterfaceSlipHistory ? model.makeZeroInterfaceSlipHistory() : nil
        for j in 0..<min(count, points.count) {
            let z = resolveStateVector(model: .pf1D(model), pt: points[j])
            if let sh = s { s = model.commitSubstrateHistory(zFree: z, mu: points[j].mu, previous: sh) }
            if let ih = iH { iH = model.commitInterfaceSlipHistory(zFree: z, previous: ih) }
        }
        return (s, iH)
    }

    private nonisolated static func mapNodalToDisplayGrid(_ nodal: [Double], baseSnap: FieldSnapshot2D) -> [Double] {
        let gnx = baseSnap.nx + 1
        let gny = baseSnap.ny + 1
        if baseSnap.isUnstructured || nodal.count == gnx * gny {
            return nodal
        }
        // Fallback: safe resize if mismatch
        var out = [Double](repeating: 0.0, count: gnx * gny)
        for i in 0..<min(out.count, nodal.count) { out[i] = nodal[i] }
        return out
    }

    private nonisolated static func computeStepWorker(
        wrapper: SpectralModelWrapper,
        points: [BranchPoint],
        pIdx: Int,
        branchID: UUID,
        branchLabel: String,
        problemKind: SpectralProblemKind,
        kModes: Int,
        boundMode: SpectralStabilityBoundMode,
        showGBs: Bool
    ) -> SpectralStepInspection? {
        guard pIdx >= 0 && pIdx < points.count else { return nil }
        let pt = points[pIdx]
        let z = resolveStateVector(model: wrapper, pt: pt)
        let replayCount = (boundMode == .preStep) ? pIdx : (pIdx + 1)

        switch wrapper {
        case .pf2D(let model):
            var lb = model.irreversible ? model.initialNotchAlphaLowerBound() : [Double](repeating: 0.0, count: model.mesh.nNodes)
            for j in 0..<min(replayCount, points.count) {
                let zj = resolveStateVector(model: .pf2D(model), pt: points[j])
                lb = advanceAlphaLower2D(prev: lb, z: zj, mesh: model.mesh, irreversible: model.irreversible, mode: model.irreversibilityMode, lockThreshold: model.crackLockThreshold)
            }
            let subHist = model.usesPlasticSubstrateHistory ? replaySubHist2D(model: model, points: points, count: pIdx) : nil
            let snap = model.evalSpectralStabilitySnapshot(
                zFree: z, mu: pt.mu, alphaLower: lb,
                computeBall: problemKind != .coneOnly, computeCone: problemKind != .ballOnly,
                kModes: kModes, substrateHistory: subHist
            )
            let baseSnap = model.fieldSnapshot2D(zFree: z, mu: pt.mu)
            let geom = Field2DMeshBuilder.buildGeometry(for: baseSnap)
            let baseThumb = VectorExporter.renderSpectralModeThumbnailCGImage(
                snapshot: baseSnap, geometry: geom, displayMode: .damageAlpha,
                colormap: .inferno, symmetric: false, showGBs: showGBs, maxSide: 280
            )
            var thumbs: [SpectralModeSelection: CGImage] = [:]
            if snap.freeAlphaNodes > 0, let c = snap.conic {
                let gridC = model.extractAlphaDisplayGrid(c.modeDeltaAlpha)
                let signed = (gridC.min() ?? 0.0) < -1e-4
                if let img = VectorExporter.renderSpectralModeThumbnailCGImage(
                    snapshot: baseSnap.withConicMode(gridC), geometry: geom,
                    displayMode: .conicMode, colormap: signed ? .coolwarm : .inferno,
                    symmetric: signed, showGBs: showGBs, maxSide: 240
                ) {
                    thumbs[.cone] = img
                }
            }
            for m in snap.modes {
                let gridM = model.extractAlphaDisplayGrid(m.modeDeltaAlpha)
                if let img = VectorExporter.renderSpectralModeThumbnailCGImage(
                    snapshot: baseSnap.withConicMode(gridM), geometry: geom,
                    displayMode: .conicMode, colormap: .coolwarm,
                    symmetric: true, showGBs: showGBs, maxSide: 240
                ) {
                    thumbs[.ball(m.index)] = img
                }
            }
            return SpectralStepInspection(
                pointID: pt.id, pointIndex: pIdx, branchID: branchID, branchLabel: branchLabel,
                mu: pt.mu, boundMode: boundMode, zState: z, alphaLower: lb,
                usedPlasticHistoryReplay: model.usesPlasticSubstrateHistory && pIdx > 0,
                payload: .dim2(snap, baseSnapshot: baseSnap, galleryGeometry: geom, thumbnails: thumbs, baseAlphaThumbnail: baseThumb)
            )

        case .bilayer2D(let model):
            let fMesh = model.film.mesh
            var lb = model.film.irreversible ? model.film.initialNotchAlphaLowerBound() : [Double](repeating: 0.0, count: fMesh.nNodes)
            for j in 0..<min(replayCount, points.count) {
                let zj = resolveStateVector(model: .bilayer2D(model), pt: points[j])
                lb = advanceAlphaLower2D(prev: lb, z: zj, mesh: fMesh, irreversible: model.film.irreversible, mode: model.film.irreversibilityMode, lockThreshold: model.film.crackLockThreshold)
            }
            let hist = replayBilayerHist(model: model, points: points, count: pIdx)
            let snap = model.evalSpectralStabilitySnapshot(
                zFree: z, mu: pt.mu, alphaLower: lb,
                computeBall: problemKind != .coneOnly, computeCone: problemKind != .ballOnly,
                kModes: kModes, subPlasticHistory: hist.sub, intSlipHistory: hist.int
            )
            let baseSnap = model.fieldSnapshot2D(zFree: z, mu: pt.mu)
            let geom = Field2DMeshBuilder.buildGeometry(for: baseSnap)
            let baseThumb = VectorExporter.renderSpectralModeThumbnailCGImage(
                snapshot: baseSnap, geometry: geom, displayMode: .damageAlpha,
                colormap: .inferno, symmetric: false, showGBs: showGBs, maxSide: 280
            )
            var thumbs: [SpectralModeSelection: CGImage] = [:]
            if snap.freeAlphaNodes > 0, let c = snap.conic {
                let gridC = model.extractAlphaDisplayGrid(c.modeDeltaAlpha)
                let signed = (gridC.min() ?? 0.0) < -1e-4
                if let img = VectorExporter.renderSpectralModeThumbnailCGImage(
                    snapshot: baseSnap.withConicMode(gridC), geometry: geom,
                    displayMode: .conicMode, colormap: signed ? .coolwarm : .inferno,
                    symmetric: signed, showGBs: showGBs, maxSide: 240
                ) {
                    thumbs[.cone] = img
                }
            }
            for m in snap.modes {
                let gridM = model.extractAlphaDisplayGrid(m.modeDeltaAlpha)
                if let img = VectorExporter.renderSpectralModeThumbnailCGImage(
                    snapshot: baseSnap.withConicMode(gridM), geometry: geom,
                    displayMode: .conicMode, colormap: .coolwarm,
                    symmetric: true, showGBs: showGBs, maxSide: 240
                ) {
                    thumbs[.ball(m.index)] = img
                }
            }
            return SpectralStepInspection(
                pointID: pt.id, pointIndex: pIdx, branchID: branchID, branchLabel: branchLabel,
                mu: pt.mu, boundMode: boundMode, zState: z, alphaLower: lb,
                usedPlasticHistoryReplay: (model.hasPlasticContinuumSubstrate || model.usesPlasticSubstrateHistory) && pIdx > 0,
                payload: .dim2(snap, baseSnapshot: baseSnap, galleryGeometry: geom, thumbnails: thumbs, baseAlphaThumbnail: baseThumb)
            )

        case .pf1D(let model):
            var lb = model.irreversible ? model.initialDamageLowerBound() : [Double](repeating: 0.0, count: model.mesh.nNodes)
            for j in 0..<min(replayCount, points.count) {
                let zj = resolveStateVector(model: .pf1D(model), pt: points[j])
                lb = advanceAlphaLower1D(prev: lb, z: zj, mesh: model.mesh, irreversible: model.irreversible, mode: model.irreversibilityMode, lockThreshold: model.crackLockThreshold)
            }
            let hist = replayHist1D(model: model, points: points, count: pIdx)
            let snap = model.evalSpectralStabilitySnapshot(
                zFree: z, mu: pt.mu, alphaLower: lb,
                computeBall: problemKind != .coneOnly, computeCone: problemKind != .ballOnly,
                kModes: kModes, subPlasticHistory: hist.sub, intSlipHistory: hist.int
            )
            return SpectralStepInspection(
                pointID: pt.id, pointIndex: pIdx, branchID: branchID, branchLabel: branchLabel,
                mu: pt.mu, boundMode: boundMode, zState: z, alphaLower: lb,
                usedPlasticHistoryReplay: model.usesPlasticHistory && pIdx > 0,
                payload: .dim1(snap)
            )
        }
    }
}
