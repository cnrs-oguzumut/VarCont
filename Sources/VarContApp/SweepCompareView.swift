import SwiftUI
import AppKit
import Observation
import UniformTypeIdentifiers
import VarContCore

// MARK: - Comparison Types & Diff Helper

public enum CompareSyncMode: String, CaseIterable, Identifiable {
    case matchMu = "Match μ"
    case stepIndex = "Step Index"
    public var id: String { rawValue }
}

public enum CompareLayoutMode: String, CaseIterable, Identifiable {
    case sideBySide = "A | B"
    case withDiff = "A | B | Δ"
    public var id: String { rawValue }
}

public enum CompareSlotSource: Hashable, Identifiable, Sendable {
    case sweepRun(UUID)
    case externalVC(URL, label: String)

    public var id: String {
        switch self {
        case .sweepRun(let id): return "run:\(id.uuidString)"
        case .externalVC(let url, _): return "vc:\(url.path)"
        }
    }
}

public struct CompareDiffResult: Sendable {
    public let values: MeshValues
    public let maxAbs: Float
    public let isResampled: Bool
}

public enum SweepCompareDiffHelper {
    /// Computes `Δ = A − B` in `MeshValues` laid out over `snapA`'s triangle soup.
    /// - Exact nodal/element diff when mesh topologies and physical bounds match.
    /// - Bilinear resampling onto `snapA`'s grid when both snapshots are structured with different resolutions/bounds.
    /// - Returns `nil` when comparing incompatible unstructured meshes.
    public static func computeDiff(
        snapA: FieldSnapshot2D,
        snapB: FieldSnapshot2D,
        mode: Field2DDisplayMode,
        version: Int = 1,
        precomputedA: [Float]? = nil,
        precomputedB: [Float]? = nil
    ) -> CompareDiffResult? {
        let dispA = Field2DMeshBuilder.displaySnapshot(for: snapA, mode: mode)
        let dispB = Field2DMeshBuilder.displaySnapshot(for: snapB, mode: mode)
        let valA: [Float] = precomputedA ?? Field2DMeshBuilder.buildValues(for: dispA, mode: mode, version: version).values.perVertex

        let exactMatch: Bool = {
            if dispA.isUnstructured != dispB.isUnstructured { return false }
            if dispA.isUnstructured {
                return dispA.vertexCount == dispB.vertexCount &&
                    dispA.elementCount == dispB.elementCount &&
                    dispA.meshGeometryTag == dispB.meshGeometryTag
            }
            return dispA.gridNx == dispB.gridNx &&
                dispA.gridNy == dispB.gridNy &&
                abs(dispA.lx - dispB.lx) < 1e-9 &&
                abs(dispA.ly - dispB.ly) < 1e-9 &&
                abs(dispA.xMin - dispB.xMin) < 1e-9 &&
                abs(dispA.yMin - dispB.yMin) < 1e-9
        }()

        if exactMatch {
            let valB: [Float] = precomputedB ?? Field2DMeshBuilder.buildValues(for: dispB, mode: mode, version: version).values.perVertex
            guard valA.count == valB.count, !valA.isEmpty else { return nil }
            var diff = [Float](repeating: 0.0, count: valA.count)
            var maxAbs: Float = 0.0
            for i in 0..<valA.count {
                let d = valA[i] - valB[i]
                diff[i] = d.isFinite ? d : 0.0
                if abs(diff[i]) > maxAbs { maxAbs = abs(diff[i]) }
            }
            return CompareDiffResult(values: MeshValues(version: version, perVertex: diff), maxAbs: maxAbs, isResampled: false)
        }

        // Structured bilinear resampling of B onto A's display grid
        guard !dispA.isUnstructured, !dispB.isUnstructured,
              dispA.gridNx >= 2, dispA.gridNy >= 2,
              dispB.gridNx >= 2, dispB.gridNy >= 2 else {
            return nil
        }
        let rawB = mode.values(from: dispB)
        guard rawB.count >= dispB.gridNx * dispB.gridNy else { return nil }

        func sampleB(_ x: Double, _ y: Double) -> Double {
            let fx = (x - dispB.xMin) / max(1e-12, dispB.lx) * Double(dispB.gridNx - 1)
            let fy = (y - dispB.yMin) / max(1e-12, dispB.ly) * Double(dispB.gridNy - 1)
            let cx = min(Double(dispB.gridNx - 1), max(0.0, fx))
            let cy = min(Double(dispB.gridNy - 1), max(0.0, fy))
            let ix0 = min(dispB.gridNx - 2, Int(floor(cx)))
            let iy0 = min(dispB.gridNy - 2, Int(floor(cy)))
            let tx = cx - Double(ix0)
            let ty = cy - Double(iy0)
            let r0 = iy0 * dispB.gridNx
            let r1 = (iy0 + 1) * dispB.gridNx
            let v00 = rawB[r0 + ix0], v10 = rawB[r0 + ix0 + 1]
            let v01 = rawB[r1 + ix0], v11 = rawB[r1 + ix0 + 1]
            return (1 - tx) * (1 - ty) * v00 + tx * (1 - ty) * v10 + (1 - tx) * ty * v01 + tx * ty * v11
        }

        let cellNx = dispA.gridNx - 1
        let cellNy = dispA.gridNy - 1
        var resampledB: [Float] = []
        resampledB.reserveCapacity(cellNx * cellNy * 6)
        for iy in 0..<cellNy {
            let y0 = iy < dispA.ys.count ? dispA.ys[iy] : (dispA.yMin + Double(iy) * dispA.ly / Double(cellNy))
            let y1 = (iy + 1) < dispA.ys.count ? dispA.ys[iy + 1] : (dispA.yMin + Double(iy + 1) * dispA.ly / Double(cellNy))
            for ix in 0..<cellNx {
                let x0 = ix < dispA.xs.count ? dispA.xs[ix] : (dispA.xMin + Double(ix) * dispA.lx / Double(cellNx))
                let x1 = (ix + 1) < dispA.xs.count ? dispA.xs[ix + 1] : (dispA.xMin + Double(ix + 1) * dispA.lx / Double(cellNx))
                let v00 = Float(sampleB(x0, y0))
                let v10 = Float(sampleB(x1, y0))
                let v11 = Float(sampleB(x1, y1))
                let v01 = Float(sampleB(x0, y1))
                resampledB.append(contentsOf: [v00, v10, v11, v00, v11, v01])
            }
        }
        guard resampledB.count == valA.count else { return nil }
        var diff = [Float](repeating: 0.0, count: valA.count)
        var maxAbs: Float = 0.0
        for i in 0..<valA.count {
            let d = valA[i] - resampledB[i]
            diff[i] = d.isFinite ? d : 0.0
            if abs(diff[i]) > maxAbs { maxAbs = abs(diff[i]) }
        }
        return CompareDiffResult(values: MeshValues(version: version, perVertex: diff), maxAbs: maxAbs, isResampled: true)
    }
}

// MARK: - Render Memoization Cache (Prevents per-redraw FEM/Metal rebuilds)

@MainActor
private final class SweepCompareRenderCache {
    private var snapCache: [String: FieldSnapshot2D] = [:]
    private var geomCache: [String: MeshGeometry] = [:]
    private var valCache: [String: (values: MeshValues, vmin: Float, vmax: Float)] = [:]
    private var dispCache: [String: MeshDisplacements] = [:]
    private var diffCache: [String: CompareDiffResult?] = [:]
    private var fragCache: [String: [Int32]] = [:]
    private var nextVersion: Int = 1

    func clearAll() {
        snapCache.removeAll()
        geomCache.removeAll()
        valCache.removeAll()
        dispCache.removeAll()
        diffCache.removeAll()
        fragCache.removeAll()
    }

    func snapshot2D(slot: LoadedCompareSlot?, pt: BranchPoint?) -> FieldSnapshot2D? {
        guard let slot, let pt else { return nil }
        let key = "\(slot.source.id)|\(pt.id.uuidString)"
        if let hit = snapCache[key] { return hit }
        let built: FieldSnapshot2D?
        if let pf = slot.model as? any PhaseField2DInspectable {
            built = pf.fieldSnapshot2D(
                zFree: pt.w, mu: pt.mu,
                nodalSubstrateSlip: pt.substrateSlip,
                nodalSubstratePlasticStrain: pt.substratePlasticStrain,
                nodalSubstrateVonMises: pt.substrateVonMises
            )
        } else if case .field2D(let s) = slot.model.spatialSnapshot(wFree: pt.w, mu: pt.mu) {
            built = s
        } else {
            built = nil
        }
        if let built {
            if snapCache.count > 48 { snapCache.removeAll() }
            snapCache[key] = built
        }
        return built
    }

    func geometry(for dispSnap: FieldSnapshot2D, filmOutlineSource: FieldSnapshot2D?) -> MeshGeometry {
        let gid = Field2DMeshBuilder.geometryID(for: dispSnap, filmOutlineSource: filmOutlineSource)
        if let g = geomCache[gid] { return g }
        let g = Field2DMeshBuilder.buildGeometry(for: dispSnap, filmOutlineSource: filmOutlineSource)
        if geomCache.count > 16 { geomCache.removeAll() }
        geomCache[gid] = g
        return g
    }

    func values(
        slot: LoadedCompareSlot,
        pt: BranchPoint,
        dispSnap: FieldSnapshot2D,
        mode: Field2DDisplayMode
    ) -> (values: MeshValues, vmin: Float, vmax: Float) {
        let key = "\(slot.source.id)|\(pt.id.uuidString)|\(mode.rawValue)"
        if let hit = valCache[key] { return hit }
        nextVersion &+= 1
        let ver = nextVersion
        var fragIDs: [Int32]? = nil
        if mode == .fragmentID {
            let fKey = "\(slot.source.id)|\(pt.id.uuidString)"
            if let f = fragCache[fKey] {
                fragIDs = f
            } else if let topo = CrackTopologyAnalyzer2D.analyze(snapshot: dispSnap) {
                fragIDs = topo.elementFragmentID
                if fragCache.count > 32 { fragCache.removeAll() }
                fragCache[fKey] = fragIDs
            }
        }
        let built = Field2DMeshBuilder.buildValues(
            for: dispSnap,
            mode: mode,
            version: ver,
            includeCrackOverlay: (mode == .fragmentID || mode == .grainOrientation || mode == .grainModulus),
            elementFragmentID: fragIDs
        )
        if valCache.count > 64 { valCache.removeAll() }
        valCache[key] = built
        return built
    }

    func displacements(
        slot: LoadedCompareSlot,
        pt: BranchPoint,
        dispSnap: FieldSnapshot2D,
        filmOutlineSource: FieldSnapshot2D?
    ) -> MeshDisplacements? {
        guard dispSnap.isPhaseField else { return nil }
        let key = "\(slot.source.id)|\(pt.id.uuidString)|\(dispSnap.meshGeometryTag)|\(filmOutlineSource != nil)"
        if let d = dispCache[key] { return d }
        nextVersion &+= 1
        let d = Field2DMeshBuilder.buildDisplacements(for: dispSnap, version: nextVersion, filmOutlineSource: filmOutlineSource)
        if dispCache.count > 48 { dispCache.removeAll() }
        dispCache[key] = d
        return d
    }

    func diff(
        slotA: LoadedCompareSlot,
        ptA: BranchPoint,
        snapA: FieldSnapshot2D,
        valA: [Float],
        slotB: LoadedCompareSlot,
        ptB: BranchPoint,
        snapB: FieldSnapshot2D,
        valB: [Float],
        mode: Field2DDisplayMode
    ) -> CompareDiffResult? {
        let key = "\(slotA.source.id)|\(ptA.id.uuidString)|\(slotB.source.id)|\(ptB.id.uuidString)|\(mode.rawValue)"
        if let cached = diffCache[key] { return cached }
        nextVersion &+= 1
        let res = SweepCompareDiffHelper.computeDiff(
            snapA: snapA,
            snapB: snapB,
            mode: mode,
            version: nextVersion,
            precomputedA: valA,
            precomputedB: valB
        )
        if diffCache.count > 32 { diffCache.removeAll() }
        diffCache[key] = res
        return res
    }
}

// MARK: - Comparator State

@MainActor
final class LoadedCompareSlot {
    let source: CompareSlotSource
    let label: String
    let model: any VariationalModel
    let tree: BifurcationTree
    let points: [BranchPoint]
    let formulation: FormulationKind
    let paramLabel: String
    let ne: Int

    init(
        source: CompareSlotSource,
        label: String,
        model: any VariationalModel,
        tree: BifurcationTree,
        formulation: FormulationKind,
        paramLabel: String,
        ne: Int
    ) {
        self.source = source
        self.label = label
        self.model = model
        self.tree = tree
        self.points = tree.branches.first?.points ?? tree.trivialSamples
        self.formulation = formulation
        self.paramLabel = paramLabel
        self.ne = ne
    }

    var is2D: Bool { model.spatialDimension == 2 }
    var isPhaseField: Bool { formulation == .phaseField2D || formulation == .phaseField1D }
    var muRange: (Double, Double)? {
        let mus = points.map(\.mu).filter(\.isFinite)
        guard let lo = mus.min(), let hi = mus.max() else { return nil }
        return (lo, hi)
    }
}

@Observable
@MainActor
public final class SweepCompareState {
    public var sourceA: CompareSlotSource? = nil
    public var sourceB: CompareSlotSource? = nil
    var loadedA: LoadedCompareSlot? = nil
    var loadedB: LoadedCompareSlot? = nil
    var isLoadingA: Bool = false
    var isLoadingB: Bool = false
    var errorA: String? = nil
    var errorB: String? = nil

    public var syncMode: CompareSyncMode = .matchMu
    public var layoutMode: CompareLayoutMode = .withDiff
    public var displayMode: Field2DDisplayMode = .damageAlpha
    public var colormap: MeshColormap = .inferno
    public var deformScale: Double = 0.0
    public var showWireframe: Bool = false
    public var lockColorRange: Bool = true
    public var curveYMeasure: BifurcationMeasure = .force

    public var currentMu: Double = 0.0
    public var currentStepIndex: Int = 0
    public var isPlaying: Bool = false
    public var isExporting: Bool = false
    public var statusText: String? = nil

    private var loadGenA: Int = 0
    private var loadGenB: Int = 0
    private var playTask: Task<Void, Never>? = nil
    fileprivate let renderCache = SweepCompareRenderCache()

    public init() {}

    func handleSpillEpochChange(coordinator: ParameterSweepCoordinator) {
        stopPlay()
        renderCache.clearAll()
        if case .sweepRun = sourceA {
            loadGenA &+= 1
            sourceA = nil
            loadedA = nil
            isLoadingA = false
            errorA = nil
        }
        if case .sweepRun = sourceB {
            loadGenB &+= 1
            sourceB = nil
            loadedB = nil
            isLoadingB = false
            errorB = nil
        }
        ensureDefaults(coordinator: coordinator)
    }

    func ensureDefaults(coordinator: ParameterSweepCoordinator) {
        let eligible = coordinator.runs.filter { $0.status.isCompleted && $0.hasFullSpatialFields }
        guard !eligible.isEmpty else { return }
        if case .sweepRun(let id) = sourceA, !eligible.contains(where: { $0.id == id }) {
            sourceA = nil; loadedA = nil
        }
        if case .sweepRun(let id) = sourceB, !eligible.contains(where: { $0.id == id }) {
            sourceB = nil; loadedB = nil
        }
        if sourceA == nil, let first = eligible.first {
            selectSource(.sweepRun(first.id), isSlotA: true, coordinator: coordinator)
        }
        if sourceB == nil {
            let pick = eligible.last ?? eligible.first!
            selectSource(.sweepRun(pick.id), isSlotA: false, coordinator: coordinator)
        }
    }

    func available2DModes() -> [Field2DDisplayMode] {
        var modes: [Field2DDisplayMode] = []
        if let a = loadedA, a.is2D, let s = renderCache.snapshot2D(slot: a, pt: matchedPoint(for: a)) {
            modes = Field2DDisplayMode.modes(for: s)
        }
        if let b = loadedB, b.is2D, let s = renderCache.snapshot2D(slot: b, pt: matchedPoint(for: b)) {
            let mb = Field2DDisplayMode.modes(for: s)
            if modes.isEmpty {
                modes = mb
            } else {
                let common = modes.filter { mb.contains($0) }
                if !common.isEmpty { modes = common }
            }
        }
        return modes.isEmpty ? [.damageAlpha, .vonMises, .psiPlus, .dispMag, .dispU1, .dispU2] : modes
    }

    func reconcileDisplaySelections() {
        let modes = available2DModes()
        if !modes.contains(displayMode), let first = modes.first {
            displayMode = first
            colormap = first.defaultColormap
        }
        let hasPF = (loadedA?.isPhaseField == true) || (loadedB?.isPhaseField == true)
        if !hasPF && (curveYMeasure == .crackLength || curveYMeasure == .maxDamage) {
            curveYMeasure = .force
        }
    }

    func selectSource(_ source: CompareSlotSource, isSlotA: Bool, coordinator: ParameterSweepCoordinator) {
        if isSlotA {
            sourceA = source
            loadGenA &+= 1
            let gen = loadGenA
            isLoadingA = true
            errorA = nil
            loadSlot(source: source, coordinator: coordinator) { [weak self] res in
                guard let self, self.loadGenA == gen else { return }
                self.isLoadingA = false
                switch res {
                case .success(let slot):
                    self.loadedA = slot
                    self.reconcileDisplaySelections()
                case .failure(let err):
                    self.loadedA = nil
                    self.errorA = err.localizedDescription
                }
                self.resetScrubRange()
            }
        } else {
            sourceB = source
            loadGenB &+= 1
            let gen = loadGenB
            isLoadingB = true
            errorB = nil
            loadSlot(source: source, coordinator: coordinator) { [weak self] res in
                guard let self, self.loadGenB == gen else { return }
                self.isLoadingB = false
                switch res {
                case .success(let slot):
                    self.loadedB = slot
                    self.reconcileDisplaySelections()
                case .failure(let err):
                    self.loadedB = nil
                    self.errorB = err.localizedDescription
                }
                self.resetScrubRange()
            }
        }
    }

    private func loadSlot(
        source: CompareSlotSource,
        coordinator: ParameterSweepCoordinator,
        completion: @escaping @MainActor (Result<LoadedCompareSlot, Error>) -> Void
    ) {
        let epoch = coordinator.spillEpochValue
        switch source {
        case .sweepRun(let runID):
            guard let run = coordinator.runs.first(where: { $0.id == runID }) else {
                completion(.failure(NSError(domain: "VarContCompare", code: 1, userInfo: [NSLocalizedDescriptionKey: "Run not found."])))
                return
            }
            let inMem = run.fullTree
            let spillURL = run.spilledVCURL
            let runCfg = run.config
            let lbl = "#\(run.index + 1) \(run.label)"
            let form = run.activeFormulation ?? run.config.formulation
            let pLbl = run.activeParamLabel ?? "ε̄"
            let ne = run.activeNe ?? 1
            Task.detached(priority: .userInitiated) {
                do {
                    let loadedTree: BifurcationTree
                    let cfg: SimulationModelConfig
                    if let t = inMem {
                        loadedTree = t
                        cfg = runCfg
                    } else if let url = spillURL {
                        let data = try Data(contentsOf: url)
                        let solved = try VarContArchiveCodec.decode(SolvedSimulationResults.self, from: data)
                        loadedTree = solved.tree
                        cfg = runCfg
                    } else {
                        throw NSError(domain: "VarContCompare", code: 2, userInfo: [NSLocalizedDescriptionKey: "Spatial fields are not available for this run."])
                    }
                    guard let model = cfg.buildModel().model else {
                        throw NSError(domain: "VarContCompare", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to rebuild model."])
                    }
                    let slot = await MainActor.run {
                        LoadedCompareSlot(source: source, label: lbl, model: model, tree: loadedTree, formulation: form, paramLabel: pLbl, ne: ne)
                    }
                    await MainActor.run {
                        if coordinator.spillEpochValue != epoch {
                            completion(.failure(NSError(domain: "VarContCompare", code: 4, userInfo: [NSLocalizedDescriptionKey: "Study state changed while loading."])))
                        } else {
                            completion(.success(slot))
                        }
                    }
                } catch {
                    await MainActor.run { completion(.failure(error)) }
                }
            }

        case .externalVC(let url, let lbl):
            Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    let doc = try VarContArchiveCodec.decode(VarContProjectDocument.self, from: data)
                    guard let solved = doc.solved else {
                        throw NSError(domain: "VarContCompare", code: 5, userInfo: [NSLocalizedDescriptionKey: "Selected .vc file has no solved results."])
                    }
                    guard let model = doc.editorConfig.buildModel().model else {
                        throw NSError(domain: "VarContCompare", code: 6, userInfo: [NSLocalizedDescriptionKey: "Failed to rebuild model from .vc file."])
                    }
                    let form = doc.editorConfig.formulation
                    let pLbl = model.parameterLabel
                    let ne = model.referenceElementCount
                    let slot = await MainActor.run {
                        LoadedCompareSlot(source: source, label: lbl, model: model, tree: solved.tree, formulation: form, paramLabel: pLbl, ne: ne)
                    }
                    await MainActor.run { completion(.success(slot)) }
                } catch {
                    await MainActor.run { completion(.failure(error)) }
                }
            }
        }
    }

    func pickExternalVC(isSlotA: Bool, coordinator: ParameterSweepCoordinator) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "vc") ?? .data]
        panel.allowsMultipleSelection = false
        panel.title = isSlotA ? "Select .vc File for Slot A" : "Select .vc File for Slot B"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        selectSource(.externalVC(url, label: url.lastPathComponent), isSlotA: isSlotA, coordinator: coordinator)
    }

    var combinedMuBounds: (Double, Double) {
        let ranges = [loadedA?.muRange, loadedB?.muRange].compactMap { $0 }
        guard !ranges.isEmpty else { return (0.0, 1.0) }
        let lo = ranges.map(\.0).min()!
        let hi = ranges.map(\.1).max()!
        return (lo, max(lo + 1e-6, hi))
    }

    var maxStepIndex: Int {
        max(0, max(loadedA?.points.count ?? 1, loadedB?.points.count ?? 1) - 1)
    }

    func resetScrubRange() {
        let (lo, hi) = combinedMuBounds
        if currentMu < lo || currentMu > hi || !currentMu.isFinite {
            currentMu = hi
        }
        if currentStepIndex > maxStepIndex || currentStepIndex < 0 {
            currentStepIndex = maxStepIndex
        }
        if loadedA == nil && loadedB == nil {
            currentMu = 0.0
            currentStepIndex = 0
        }
    }

    func matchedPoint(for slot: LoadedCompareSlot) -> BranchPoint? {
        guard !slot.points.isEmpty else { return nil }
        if syncMode == .matchMu {
            let finite = slot.points.filter { $0.mu.isFinite }
            guard !finite.isEmpty else { return slot.points.first }
            return finite.min(by: { abs($0.mu - currentMu) < abs($1.mu - currentMu) })
        }
        let idx = min(max(0, currentStepIndex), slot.points.count - 1)
        return slot.points[idx]
    }

    func togglePlay() {
        if isPlaying {
            stopPlay()
        } else {
            isPlaying = true
            playTask = Task { @MainActor [weak self] in
                while let self, self.isPlaying, !Task.isCancelled {
                    if self.syncMode == .matchMu {
                        let (lo, hi) = self.combinedMuBounds
                        let step = (hi - lo) / 48.0
                        var next = self.currentMu + step
                        if next > hi + 1e-9 { next = lo }
                        self.currentMu = min(hi, next)
                    } else {
                        let mx = self.maxStepIndex
                        guard mx > 0 else { break }
                        self.currentStepIndex = (self.currentStepIndex + 1) > mx ? 0 : (self.currentStepIndex + 1)
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                self?.isPlaying = false
            }
        }
    }

    func stopPlay() {
        isPlaying = false
        playTask?.cancel()
        playTask = nil
    }
}

// MARK: - SwiftUI View

public struct SweepCompareView: View {
    @Bindable var coordinator: ParameterSweepCoordinator
    @Bindable var state: SweepCompareState

    public init(coordinator: ParameterSweepCoordinator, state: SweepCompareState) {
        self.coordinator = coordinator
        self.state = state
    }

    private var eligibleRuns: [SweepRunItem] {
        coordinator.runs.filter { $0.status.isCompleted && $0.hasFullSpatialFields }
    }

    public var body: some View {
        VStack(spacing: 0) {
            controlsBar
            Divider()

            if state.loadedA == nil && state.loadedB == nil && !state.isLoadingA && !state.isLoadingB {
                emptyPlaceholder
            } else {
                overlayCurveStrip
                    .frame(height: 116)
                Divider()

                comparisonViewport
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()
                scrubBar
            }
        }
        .onAppear { state.ensureDefaults(coordinator: coordinator) }
        .onChange(of: coordinator.spillEpochValue) { _, _ in
            state.handleSpillEpochChange(coordinator: coordinator)
        }
        .onChange(of: coordinator.completedRunCount) { _, _ in
            state.ensureDefaults(coordinator: coordinator)
        }
        .onDisappear { state.stopPlay() }
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "rectangle.split.2x1")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text("Select two completed sweep runs (with full fields) or load two .vc files to compare side by side.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            HStack(spacing: 12) {
                Button("Load .vc for Slot A…") { state.pickExternalVC(isSlotA: true, coordinator: coordinator) }
                Button("Load .vc for Slot B…") { state.pickExternalVC(isSlotA: false, coordinator: coordinator) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var controlsBar: some View {
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                slotPicker(title: "A", isSlotA: true, selection: state.sourceA, isLoading: state.isLoadingA, err: state.errorA)
                Divider().frame(height: 16)
                slotPicker(title: "B", isSlotA: false, selection: state.sourceB, isLoading: state.isLoadingB, err: state.errorB)
                Spacer()
                Button {
                    guard let a = state.loadedA, let b = state.loadedB, !state.isExporting else { return }
                    state.isExporting = true
                    VectorExporter.exportSideBySideComparisonMP4(
                        labelA: a.label, labelB: b.label,
                        modelA: a.model, modelB: b.model,
                        pointsA: a.points, pointsB: b.points,
                        syncByMu: state.syncMode == .matchMu,
                        includeDiff: state.layoutMode == .withDiff,
                        mode: state.displayMode,
                        colormap: state.colormap,
                        showWireframe: state.showWireframe,
                        deformScale: Float(state.deformScale),
                        lockColorRange: state.lockColorRange,
                        paramLabel: a.paramLabel,
                        onStatus: { state.statusText = $0 },
                        onFinished: { state.isExporting = false }
                    )
                } label: {
                    Label(state.isExporting ? "Exporting…" : "Export .mp4", systemImage: "film")
                }
                .controlSize(.small)
                .disabled(state.isExporting || !(state.loadedA?.is2D == true && state.loadedB?.is2D == true))
            }

            HStack(spacing: 8) {
                Picker("", selection: $state.syncMode) {
                    ForEach(CompareSyncMode.allCases) { m in Text(m.rawValue).tag(m) }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).frame(width: 148)

                Picker("", selection: $state.layoutMode) {
                    ForEach(CompareLayoutMode.allCases) { m in Text(m.rawValue).tag(m) }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).frame(width: 126)

                if state.loadedA?.is2D == true || state.loadedB?.is2D == true {
                    let modes = state.available2DModes()
                    Picker("", selection: Binding(
                        get: { modes.contains(state.displayMode) ? state.displayMode : (modes.first ?? .damageAlpha) },
                        set: { newMode in
                            state.displayMode = newMode
                            state.colormap = newMode.defaultColormap
                        }
                    )) {
                        ForEach(modes) { m in
                            Text(m.shortLabel).tag(m)
                        }
                    }
                    .labelsHidden().controlSize(.small).frame(width: 84)

                    Picker("", selection: $state.colormap) {
                        ForEach(MeshColormap.allCases) { c in Text(c.rawValue).tag(c) }
                    }
                    .labelsHidden().controlSize(.small).frame(width: 92)

                    Toggle("Lock Scale", isOn: $state.lockColorRange)
                        .toggleStyle(.checkbox).font(.caption)
                    Toggle("Mesh", isOn: $state.showWireframe)
                        .toggleStyle(.checkbox).font(.caption)

                    HStack(spacing: 3) {
                        Text("Def").font(.caption).foregroundStyle(.secondary)
                        Slider(value: $state.deformScale, in: 0...2, step: 0.05).frame(width: 56)
                    }
                }

                Spacer()
                if let msg = state.statusText {
                    Text(msg).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func slotPicker(title: String, isSlotA: Bool, selection: CompareSlotSource?, isLoading: Bool, err: String?) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 10.5, weight: .bold))
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background((isSlotA ? Color.blue : Color.orange).opacity(0.25), in: RoundedRectangle(cornerRadius: 4))
            Menu {
                ForEach(eligibleRuns) { r in
                    Button("#\(r.index + 1) \(r.label)") {
                        state.selectSource(.sweepRun(r.id), isSlotA: isSlotA, coordinator: coordinator)
                    }
                }
                if !eligibleRuns.isEmpty { Divider() }
                Button("Open .vc File…") {
                    state.pickExternalVC(isSlotA: isSlotA, coordinator: coordinator)
                }
            } label: {
                HStack(spacing: 4) {
                    if isLoading { ProgressView().controlSize(.mini) }
                    let text: String = {
                        switch selection {
                        case .sweepRun(let id):
                            if let r = coordinator.runs.first(where: { $0.id == id }) { return "#\(r.index + 1) \(r.label)" }
                            return "Run"
                        case .externalVC(_, let lbl):
                            return lbl
                        case nil:
                            return "Select…"
                        }
                    }()
                    Text(text).lineLimit(1).frame(maxWidth: 160, alignment: .leading)
                    Image(systemName: "chevron.down").font(.system(size: 8))
                }
                .font(.system(size: 11))
            }
            .menuStyle(.borderlessButton)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
            if let err {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help(err)
            }
        }
    }

    private var overlayCurveStrip: some View {
        let pA = state.loadedA.flatMap { state.matchedPoint(for: $0) }
        let pB = state.loadedB.flatMap { state.matchedPoint(for: $0) }
        let hasPF = (state.loadedA?.isPhaseField == true) || (state.loadedB?.isPhaseField == true)
        let yM = state.curveYMeasure
        let vA = pA.map { yM.value(for: $0, ne: state.loadedA?.ne ?? 1) } ?? .nan
        let vB = pB.map { yM.value(for: $0, ne: state.loadedB?.ne ?? 1) } ?? .nan
        let pLbl = state.loadedA?.paramLabel ?? state.loadedB?.paramLabel ?? "ε̄"

        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Picker("", selection: $state.curveYMeasure) {
                    Text("σ / P").tag(BifurcationMeasure.force)
                    Text("ΔE").tag(BifurcationMeasure.deltaEnergy)
                    if hasPF {
                        Text("Γ").tag(BifurcationMeasure.crackLength)
                        Text("max(α)").tag(BifurcationMeasure.maxDamage)
                    }
                }
                .labelsHidden().controlSize(.mini).frame(width: 72)

                let posix = Locale(identifier: "en_US_POSIX")
                Text(String(format: "A: %@", vA.isFinite ? String(format: "%.3g", locale: posix, vA) : "—"))
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(.blue)
                Text(String(format: "B: %@", vB.isFinite ? String(format: "%.3g", locale: posix, vB) : "—"))
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(.orange)
                let dVal = vA - vB
                Text(String(format: "Δ: %@", dVal.isFinite ? String(format: "%+.3g", locale: posix, dVal) : "—"))
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
            }
            .padding(.leading, 8)

            Canvas { ctx, size in
                let padL: CGFloat = 44, padR: CGFloat = 14, padT: CGFloat = 10, padB: CGFloat = 18
                let w = size.width - padL - padR
                let h = size.height - padT - padB
                guard w > 20 && h > 20 else { return }

                let curvesA: [(Double, Double)] = state.loadedA.map { slot in
                    slot.points.compactMap { pt in
                        let y = yM.value(for: pt, ne: slot.ne)
                        return (pt.mu.isFinite && y.isFinite) ? (pt.mu, y) : nil
                    }
                } ?? []
                let curvesB: [(Double, Double)] = state.loadedB.map { slot in
                    slot.points.compactMap { pt in
                        let y = yM.value(for: pt, ne: slot.ne)
                        return (pt.mu.isFinite && y.isFinite) ? (pt.mu, y) : nil
                    }
                } ?? []
                let all = curvesA + curvesB
                guard let xLo = all.map(\.0).min(), let xHi = all.map(\.0).max(),
                      let yLoRaw = all.map(\.1).min(), let yHiRaw = all.map(\.1).max(),
                      xHi > xLo else { return }
                let yPad = max(1e-6, (yHiRaw - yLoRaw) * 0.1)
                let yLo = yLoRaw - yPad, yHi = yHiRaw + yPad
                let rect = CGRect(x: padL, y: padT, width: w, height: h)
                ctx.stroke(Path(rect), with: .color(.secondary.opacity(0.3)), lineWidth: 0.8)

                func px(_ x: Double) -> CGFloat { padL + w * CGFloat((x - xLo) / (xHi - xLo)) }
                func py(_ y: Double) -> CGFloat { padT + h * CGFloat(1.0 - (y - yLo) / (yHi - yLo)) }

                for (pts, col) in [(curvesA, Color.blue), (curvesB, Color.orange)] where pts.count >= 2 {
                    var p = Path()
                    for (i, xy) in pts.enumerated() {
                        if i == 0 { p.move(to: CGPoint(x: px(xy.0), y: py(xy.1))) }
                        else { p.addLine(to: CGPoint(x: px(xy.0), y: py(xy.1))) }
                    }
                    ctx.stroke(p, with: .color(col), lineWidth: 1.7)
                }

                if let pa = pA, pa.mu.isFinite {
                    var vl = Path()
                    vl.move(to: CGPoint(x: px(pa.mu), y: padT))
                    vl.addLine(to: CGPoint(x: px(pa.mu), y: padT + h))
                    ctx.stroke(vl, with: .color(.blue.opacity(0.7)), style: StrokeStyle(lineWidth: 1.0, dash: [4, 3]))
                }
                if let pb = pB, pb.mu.isFinite {
                    var vl = Path()
                    vl.move(to: CGPoint(x: px(pb.mu), y: padT))
                    vl.addLine(to: CGPoint(x: px(pb.mu), y: padT + h))
                    ctx.stroke(vl, with: .color(.orange.opacity(0.7)), style: StrokeStyle(lineWidth: 1.0, dash: [4, 3]))
                }
                ctx.draw(Text(pLbl).font(.system(size: 9)).foregroundStyle(.secondary), at: CGPoint(x: padL + w * 0.5, y: size.height - 8))
            }
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.35))
    }

    @ViewBuilder
    private var comparisonViewport: some View {
        let is2DA = state.loadedA?.is2D ?? false
        let is2DB = state.loadedB?.is2D ?? false
        if is2DA || is2DB {
            compare2DView
        } else {
            compare1DView
        }
    }

    private var compare2DView: some View {
        let cache = state.renderCache
        let slotA = state.loadedA
        let slotB = state.loadedB
        let ptA = slotA.flatMap { state.matchedPoint(for: $0) }
        let ptB = slotB.flatMap { state.matchedPoint(for: $0) }
        let sA = cache.snapshot2D(slot: slotA, pt: ptA)
        let sB = cache.snapshot2D(slot: slotB, pt: ptB)
        let mode = state.displayMode
        let modeA = sA.map { Field2DDisplayMode.modes(for: $0).contains(mode) ? mode : ($0.isPhaseField ? .damageAlpha : .gradNorm) } ?? mode
        let modeB = sB.map { Field2DDisplayMode.modes(for: $0).contains(mode) ? mode : ($0.isPhaseField ? .damageAlpha : .gradNorm) } ?? mode

        let dsA = sA.map { Field2DMeshBuilder.displaySnapshot(for: $0, mode: modeA) }
        let dsB = sB.map { Field2DMeshBuilder.displaySnapshot(for: $0, mode: modeB) }
        let builtA = (slotA != nil && ptA != nil && dsA != nil) ? cache.values(slot: slotA!, pt: ptA!, dispSnap: dsA!, mode: modeA) : nil
        let builtB = (slotB != nil && ptB != nil && dsB != nil) ? cache.values(slot: slotB!, pt: ptB!, dispSnap: dsB!, mode: modeB) : nil

        let canLock = state.lockColorRange && builtA != nil && builtB != nil && modeA == modeB
        let sharedLo = min(builtA?.vmin ?? 0, builtB?.vmin ?? 0)
        let sharedHi = max(builtA?.vmax ?? 1, builtB?.vmax ?? 1)
        let loA = canLock ? sharedLo : (builtA?.vmin ?? 0)
        let hiA = canLock ? sharedHi : (builtA?.vmax ?? 1)
        let loB = canLock ? sharedLo : (builtB?.vmin ?? 0)
        let hiB = canLock ? sharedHi : (builtB?.vmax ?? 1)

        return HStack(spacing: 1) {
            comparePane2D(title: "A: \(slotA?.label ?? "—")", slot: slotA, pt: ptA, baseSnap: sA, dispSnap: dsA, mode: modeA, values: builtA?.values, vmin: loA, vmax: hiA, cmap: state.colormap)
            comparePane2D(title: "B: \(slotB?.label ?? "—")", slot: slotB, pt: ptB, baseSnap: sB, dispSnap: dsB, mode: modeB, values: builtB?.values, vmin: loB, vmax: hiB, cmap: state.colormap)
            if state.layoutMode == .withDiff {
                if let sa = slotA, let pa = ptA, let snapA = sA, let ba = builtA,
                   let sb = slotB, let pb = ptB, let snapB = sB, let bb = builtB,
                   modeA == modeB,
                   let diff = cache.diff(slotA: sa, ptA: pa, snapA: snapA, valA: ba.values.perVertex, slotB: sb, ptB: pb, snapB: snapB, valB: bb.values.perVertex, mode: modeA) {
                    let m = max(Float(1e-5), diff.maxAbs)
                    comparePane2D(
                        title: diff.isResampled ? "Δ = A − B (resampled)" : "Δ = A − B",
                        slot: sa, pt: pa, baseSnap: snapA, dispSnap: dsA, mode: modeA, values: diff.values,
                        vmin: -m, vmax: m, cmap: .coolwarm
                    )
                } else {
                    Text(modeA != modeB ? "Field modes differ —\nΔ unavailable" : "Meshes differ —\nnodal Δ unavailable")
                        .font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(red: 0.055, green: 0.072, blue: 0.106))
                }
            }
        }
        .background(Color.black.opacity(0.6))
    }

    @ViewBuilder
    private func comparePane2D(
        title: String,
        slot: LoadedCompareSlot?,
        pt: BranchPoint?,
        baseSnap: FieldSnapshot2D?,
        dispSnap: FieldSnapshot2D?,
        mode: Field2DDisplayMode,
        values: MeshValues?,
        vmin: Float,
        vmax: Float,
        cmap: MeshColormap
    ) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                Spacer()
                if let pt, pt.mu.isFinite {
                    Text(String(format: "μ=%.4g", locale: Locale(identifier: "en_US_POSIX"), pt.mu))
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.8))

            if let slot, let pt, let baseSnap, let dispSnap, let values {
                let fo: FieldSnapshot2D? = (dispSnap.meshGeometryTag != baseSnap.meshGeometryTag) ? baseSnap : nil
                let geom = state.renderCache.geometry(for: dispSnap, filmOutlineSource: fo)
                let disp = state.renderCache.displacements(slot: slot, pt: pt, dispSnap: dispSnap, filmOutlineSource: fo)
                let app: MeshAppearance = {
                    var a = MeshAppearance()
                    a.colormap = cmap
                    a.rangeMin = vmin
                    a.rangeMax = vmax
                    a.showEdges = state.showWireframe
                    a.showGrainBoundaries = true
                    a.showCrackOverlay = (mode == .fragmentID || mode == .grainOrientation || mode == .grainModulus)
                    a.deformScale = Float(state.deformScale)
                    return a
                }()
                MetalMesh2DView(geometry: geom, values: values, displacements: disp, appearance: app)
            } else {
                Spacer()
                Text("No field data").font(.caption).foregroundStyle(.secondary)
                Spacer()
            }

            HStack {
                Text(SweepCSVFormatter.formatDouble(Double(vmin))).font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary)
                Spacer()
                LinearGradient(colors: cmap.gradientColors(12), startPoint: .leading, endPoint: .trailing)
                    .frame(height: 6).clipShape(RoundedRectangle(cornerRadius: 2))
                Spacer()
                Text(SweepCSVFormatter.formatDouble(Double(vmax))).font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var compare1DView: some View {
        let pA = state.loadedA.flatMap { slot -> NodalProfile? in
            guard let pt = state.matchedPoint(for: slot),
                  case .profile1D(let prof) = slot.model.spatialSnapshot(wFree: pt.w, mu: pt.mu) else { return nil }
            return prof
        }
        let pB = state.loadedB.flatMap { slot -> NodalProfile? in
            guard let pt = state.matchedPoint(for: slot),
                  case .profile1D(let prof) = slot.model.spatialSnapshot(wFree: pt.w, mu: pt.mu) else { return nil }
            return prof
        }
        func coords(_ p: NodalProfile) -> [Double] { p.isEulerian ? p.coordY : p.coordX }
        func vals(_ p: NodalProfile) -> [Double] { p.alpha ?? p.primaryField }

        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 4) { Circle().fill(.blue).frame(width: 7, height: 7); Text("A: \(state.loadedA?.label ?? "—")").lineLimit(1) }
                HStack(spacing: 4) { Circle().fill(.orange).frame(width: 7, height: 7); Text("B: \(state.loadedB?.label ?? "—")").lineLimit(1) }
                Spacer()
                if state.layoutMode == .withDiff { Text("Lower plot: Δ = A − B").foregroundStyle(.secondary) }
            }
            .font(.system(size: 10.5))
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))

            Canvas { ctx, size in
                let padL: CGFloat = 52, padR: CGFloat = 20, padT: CGFloat = 14, padB: CGFloat = 24
                let showDiff = (state.layoutMode == .withDiff && pA != nil && pB != nil)
                let topH = showDiff ? (size.height * 0.62 - padT) : (size.height - padT - padB)
                let w = size.width - padL - padR
                guard w > 20 && topH > 20 else { return }

                let pairsA = pA.map { p in zip(coords(p), vals(p)).filter { $0.0.isFinite && $0.1.isFinite } } ?? []
                let pairsB = pB.map { p in zip(coords(p), vals(p)).filter { $0.0.isFinite && $0.1.isFinite } } ?? []
                let all = pairsA + pairsB
                guard let xLo = all.map(\.0).min(), let xHi = all.map(\.0).max(),
                      let yLoRaw = all.map(\.1).min(), let yHiRaw = all.map(\.1).max(), xHi > xLo else {
                    ctx.draw(Text("No 1D profile data").foregroundStyle(.secondary), at: CGPoint(x: size.width * 0.5, y: size.height * 0.5))
                    return
                }
                let yp = max(1e-6, (yHiRaw - yLoRaw) * 0.1)
                let yLo = yLoRaw - yp, yHi = yHiRaw + yp
                ctx.stroke(Path(CGRect(x: padL, y: padT, width: w, height: topH)), with: .color(.secondary.opacity(0.4)), lineWidth: 1)

                func px(_ x: Double) -> CGFloat { padL + w * CGFloat((x - xLo) / (xHi - xLo)) }
                func drawLine(_ pts: [(Double, Double)], y0: Double, y1: Double, top: CGFloat, height: CGFloat, color: Color) {
                    guard pts.count >= 2 else { return }
                    var path = Path()
                    for (i, xy) in pts.enumerated() {
                        let py = top + height * CGFloat(1.0 - (xy.1 - y0) / max(1e-12, y1 - y0))
                        if i == 0 { path.move(to: CGPoint(x: px(xy.0), y: py)) } else { path.addLine(to: CGPoint(x: px(xy.0), y: py)) }
                    }
                    ctx.stroke(path, with: .color(color), lineWidth: 2.0)
                }
                drawLine(pairsA, y0: yLo, y1: yHi, top: padT, height: topH, color: .blue)
                drawLine(pairsB, y0: yLo, y1: yHi, top: padT, height: topH, color: .orange)
                ctx.draw(Text(SweepCSVFormatter.formatDouble(yHiRaw)).font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary), at: CGPoint(x: padL - 24, y: padT + 6))
                ctx.draw(Text(SweepCSVFormatter.formatDouble(yLoRaw)).font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary), at: CGPoint(x: padL - 24, y: padT + topH - 4))

                if showDiff, pairsA.count >= 2, pairsB.count >= 2 {
                    let dTop = padT + topH + 14
                    let dH = size.height - dTop - padB
                    guard dH > 18 else { return }
                    func sampleB(_ x: Double) -> Double {
                        if x <= pairsB[0].0 { return pairsB[0].1 }
                        if x >= pairsB[pairsB.count - 1].0 { return pairsB[pairsB.count - 1].1 }
                        for i in 0..<(pairsB.count - 1) {
                            let x0 = pairsB[i].0, x1 = pairsB[i + 1].0
                            if x >= x0 && x <= x1 {
                                let t = (x1 > x0) ? (x - x0) / (x1 - x0) : 0.0
                                return pairsB[i].1 + t * (pairsB[i + 1].1 - pairsB[i].1)
                            }
                        }
                        return pairsB[0].1
                    }
                    let diffPts = pairsA.map { ($0.0, $0.1 - sampleB($0.0)) }
                    let maxD = max(1e-6, diffPts.map { abs($0.1) }.max() ?? 1.0)
                    ctx.stroke(Path(CGRect(x: padL, y: dTop, width: w, height: dH)), with: .color(.secondary.opacity(0.35)), lineWidth: 0.9)
                    let midY = dTop + dH * 0.5
                    var zero = Path(); zero.move(to: CGPoint(x: padL, y: midY)); zero.addLine(to: CGPoint(x: padL + w, y: midY))
                    ctx.stroke(zero, with: .color(.secondary.opacity(0.3)), style: StrokeStyle(lineWidth: 0.7, dash: [4, 3]))
                    drawLine(diffPts, y0: -maxD, y1: maxD, top: dTop, height: dH, color: .purple)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }

    private var scrubBar: some View {
        HStack(spacing: 10) {
            Button {
                state.togglePlay()
            } label: {
                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.borderless)
            .disabled(state.syncMode == .stepIndex && state.maxStepIndex == 0)
            .help(state.isPlaying ? "Pause" : "Play synchronized scrub")

            if state.syncMode == .matchMu {
                let (lo, hi) = state.combinedMuBounds
                Text("μ").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                Slider(value: $state.currentMu, in: lo...hi)
                Text(String(format: "%.4g", locale: Locale(identifier: "en_US_POSIX"), state.currentMu))
                    .font(.system(size: 11, design: .monospaced)).frame(width: 60, alignment: .trailing)
            } else {
                let mx = max(0, state.maxStepIndex)
                Button { state.currentStepIndex = max(0, state.currentStepIndex - 1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless)
                    .disabled(state.currentStepIndex <= 0)
                Slider(value: Binding(
                    get: { Double(min(state.currentStepIndex, mx)) },
                    set: { state.currentStepIndex = Int($0.rounded()) }
                ), in: 0...Double(max(1, mx)))
                .disabled(mx == 0)
                Button { state.currentStepIndex = min(mx, state.currentStepIndex + 1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.borderless)
                    .disabled(state.currentStepIndex >= mx)
                Text("\(min(state.currentStepIndex, mx) + 1)/\(mx + 1)")
                    .font(.system(size: 11, design: .monospaced)).frame(width: 60, alignment: .trailing)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }
}
