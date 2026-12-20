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
    /// - Exact nodal/element diff when mesh topologies match (`vertexCount`, `elementCount`, `isUnstructured`).
    /// - Bilinear resampling onto `snapA`'s grid when both snapshots are structured with different resolutions.
    /// - Returns `nil` when comparing incompatible unstructured meshes.
    public static func computeDiff(
        snapA: FieldSnapshot2D,
        snapB: FieldSnapshot2D,
        mode: Field2DDisplayMode,
        version: Int = 1
    ) -> CompareDiffResult? {
        let dispA = Field2DMeshBuilder.displaySnapshot(for: snapA, mode: mode)
        let dispB = Field2DMeshBuilder.displaySnapshot(for: snapB, mode: mode)
        let valA = Field2DMeshBuilder.buildValues(for: dispA, mode: mode, version: version).values.perVertex

        if dispA.isUnstructured == dispB.isUnstructured &&
           dispA.vertexCount == dispB.vertexCount &&
           dispA.elementCount == dispB.elementCount {
            let valB = Field2DMeshBuilder.buildValues(for: dispB, mode: mode, version: version).values.perVertex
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
    var muRange: (Double, Double) {
        let mus = points.map(\.mu).filter(\.isFinite)
        return (mus.min() ?? 0.0, mus.max() ?? 1.0)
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
    public var statusText: String? = nil

    private var loadGenA: Int = 0
    private var loadGenB: Int = 0
    private var playTask: Task<Void, Never>? = nil

    public init() {}

    func ensureDefaults(coordinator: ParameterSweepCoordinator) {
        let eligible = coordinator.runs.filter { $0.status.isCompleted && $0.hasFullSpatialFields }
        guard !eligible.isEmpty else { return }
        if sourceA == nil, let first = eligible.first {
            selectSource(.sweepRun(first.id), isSlotA: true, coordinator: coordinator)
        }
        if sourceB == nil {
            let pick = eligible.last ?? eligible.first!
            selectSource(.sweepRun(pick.id), isSlotA: false, coordinator: coordinator)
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
                    self.resetScrubRange()
                case .failure(let err):
                    self.loadedA = nil
                    self.errorA = err.localizedDescription
                }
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
                    self.resetScrubRange()
                case .failure(let err):
                    self.loadedB = nil
                    self.errorB = err.localizedDescription
                }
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
                        if coordinator.spillEpochValue != epoch && inMem == nil {
                            completion(.failure(NSError(domain: "VarContCompare", code: 4, userInfo: [NSLocalizedDescriptionKey: "Spill cache invalidated."])))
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
        let rA = loadedA?.muRange
        let rB = loadedB?.muRange
        let lo = min(rA?.0 ?? 0.0, rB?.0 ?? 0.0)
        let hi = max(rA?.1 ?? 1.0, rB?.1 ?? 1.0)
        return (lo, max(lo + 1e-6, hi))
    }

    var maxStepIndex: Int {
        max(0, max(loadedA?.points.count ?? 1, loadedB?.points.count ?? 1) - 1)
    }

    func resetScrubRange() {
        let (_, hi) = combinedMuBounds
        currentMu = hi
        currentStepIndex = maxStepIndex
    }

    func matchedPoint(for slot: LoadedCompareSlot) -> BranchPoint? {
        guard !slot.points.isEmpty else { return nil }
        if syncMode == .matchMu {
            return slot.points.min(by: { abs($0.mu - currentMu) < abs($1.mu - currentMu) })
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
                        self.currentStepIndex = (self.currentStepIndex + 1) > mx ? 0 : (self.currentStepIndex + 1)
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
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
                // Top synchronized overlay curve strip
                overlayCurveStrip
                    .frame(height: 116)
                Divider()

                // Main spatial comparison viewport
                comparisonViewport
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()
                scrubBar
            }
        }
        .onAppear { state.ensureDefaults(coordinator: coordinator) }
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
                    guard let a = state.loadedA, let b = state.loadedB else { return }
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
                        onStatus: { state.statusText = $0 }
                    )
                } label: {
                    Label("Export .mp4", systemImage: "film")
                }
                .controlSize(.small)
                .disabled(!(state.loadedA?.is2D == true && state.loadedB?.is2D == true))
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
                    Picker("", selection: $state.displayMode) {
                        Text("α").tag(Field2DDisplayMode.damageAlpha)
                        Text("σ_eq").tag(Field2DDisplayMode.vonMises)
                        Text("ψ⁺").tag(Field2DDisplayMode.psiPlus)
                        Text("|w|").tag(Field2DDisplayMode.dispMag)
                        Text("u₁").tag(Field2DDisplayMode.dispU1)
                        Text("u₂").tag(Field2DDisplayMode.dispU2)
                        Text("w_z").tag(Field2DDisplayMode.bucklingWz)
                    }
                    .labelsHidden().controlSize(.small).frame(width: 72)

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
        let yM = state.curveYMeasure
        let vA = pA.map { yM.value(for: $0, ne: state.loadedA?.ne ?? 1) } ?? .nan
        let vB = pB.map { yM.value(for: $0, ne: state.loadedB?.ne ?? 1) } ?? .nan
        let pLbl = state.loadedA?.paramLabel ?? state.loadedB?.paramLabel ?? "ε̄"

        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Picker("", selection: $state.curveYMeasure) {
                    Text("σ / P").tag(BifurcationMeasure.force)
                    Text("ΔE").tag(BifurcationMeasure.deltaEnergy)
                    Text("Γ").tag(BifurcationMeasure.crackLength)
                    Text("max(α)").tag(BifurcationMeasure.maxDamage)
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

                // Vertical cursor markers
                if let pa = pA {
                    var vl = Path()
                    vl.move(to: CGPoint(x: px(pa.mu), y: padT))
                    vl.addLine(to: CGPoint(x: px(pa.mu), y: padT + h))
                    ctx.stroke(vl, with: .color(.blue.opacity(0.7)), style: StrokeStyle(lineWidth: 1.0, dash: [4, 3]))
                }
                if let pb = pB {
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

    private func snapshot2D(slot: LoadedCompareSlot?, pt: BranchPoint?) -> FieldSnapshot2D? {
        guard let slot, let pt else { return nil }
        if let pf = slot.model as? any PhaseField2DInspectable {
            return pf.fieldSnapshot2D(
                zFree: pt.w, mu: pt.mu,
                nodalSubstrateSlip: pt.substrateSlip,
                nodalSubstratePlasticStrain: pt.substratePlasticStrain,
                nodalSubstrateVonMises: pt.substrateVonMises
            )
        }
        if case .field2D(let s) = slot.model.spatialSnapshot(wFree: pt.w, mu: pt.mu) { return s }
        return nil
    }

    private var compare2DView: some View {
        let ptA = state.loadedA.flatMap { state.matchedPoint(for: $0) }
        let ptB = state.loadedB.flatMap { state.matchedPoint(for: $0) }
        let sA = snapshot2D(slot: state.loadedA, pt: ptA)
        let sB = snapshot2D(slot: state.loadedB, pt: ptB)
        let mode = state.displayMode

        let builtA = sA.map { Field2DMeshBuilder.buildValues(for: Field2DMeshBuilder.displaySnapshot(for: $0, mode: mode), mode: mode, version: (ptA?.id.hashValue ?? 1)) }
        let builtB = sB.map { Field2DMeshBuilder.buildValues(for: Field2DMeshBuilder.displaySnapshot(for: $0, mode: mode), mode: mode, version: (ptB?.id.hashValue ?? 2)) }
        let sharedLo = min(builtA?.vmin ?? 0, builtB?.vmin ?? 0)
        let sharedHi = max(builtA?.vmax ?? 1, builtB?.vmax ?? 1)
        let loA = state.lockColorRange && builtB != nil ? sharedLo : (builtA?.vmin ?? 0)
        let hiA = state.lockColorRange && builtB != nil ? sharedHi : (builtA?.vmax ?? 1)
        let loB = state.lockColorRange && builtA != nil ? sharedLo : (builtB?.vmin ?? 0)
        let hiB = state.lockColorRange && builtA != nil ? sharedHi : (builtB?.vmax ?? 1)

        return HStack(spacing: 1) {
            comparePane2D(title: "A: \(state.loadedA?.label ?? "—")", snap: sA, pt: ptA, values: builtA?.values, vmin: loA, vmax: hiA, cmap: state.colormap)
            comparePane2D(title: "B: \(state.loadedB?.label ?? "—")", snap: sB, pt: ptB, values: builtB?.values, vmin: loB, vmax: hiB, cmap: state.colormap)
            if state.layoutMode == .withDiff {
                if let snapA = sA, let snapB = sB,
                   let diff = SweepCompareDiffHelper.computeDiff(
                    snapA: snapA, snapB: snapB, mode: mode,
                    version: ((ptA?.id.hashValue ?? 0) &* 31) ^ (ptB?.id.hashValue ?? 0)
                   ) {
                    let m = max(Float(1e-5), diff.maxAbs)
                    comparePane2D(
                        title: diff.isResampled ? "Δ = A − B (resampled)" : "Δ = A − B",
                        snap: snapA, pt: ptA, values: diff.values,
                        vmin: -m, vmax: m, cmap: .coolwarm
                    )
                } else {
                    Text("Meshes differ —\nnodal Δ unavailable")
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
    private func comparePane2D(title: String, snap: FieldSnapshot2D?, pt: BranchPoint?, values: MeshValues?, vmin: Float, vmax: Float, cmap: MeshColormap) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                Spacer()
                if let pt {
                    Text(String(format: "μ=%.4g", locale: Locale(identifier: "en_US_POSIX"), pt.mu))
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.8))

            if let snap, let values {
                let dispSnap = Field2DMeshBuilder.displaySnapshot(for: snap, mode: state.displayMode)
                let geom = Field2DMeshBuilder.buildGeometry(for: dispSnap)
                let disp = dispSnap.isPhaseField ? Field2DMeshBuilder.buildDisplacements(for: dispSnap, version: values.version) : nil
                let app: MeshAppearance = {
                    var a = MeshAppearance()
                    a.colormap = cmap
                    a.rangeMin = vmin
                    a.rangeMax = vmax
                    a.showEdges = state.showWireframe
                    a.showGrainBoundaries = true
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
        return Canvas { ctx, size in
            let padL: CGFloat = 52, padR: CGFloat = 20, padT: CGFloat = 24, padB: CGFloat = 30
            let w = size.width - padL - padR, h = size.height - padT - padB
            guard w > 20 && h > 20 else { return }
            let xs = (pA?.coordX ?? []) + (pB?.coordX ?? [])
            let ysA = pA.map { $0.alpha ?? $0.primaryField } ?? []
            let ysB = pB.map { $0.alpha ?? $0.primaryField } ?? []
            let ys = ysA + ysB
            guard let xLo = xs.min(), let xHi = xs.max(), let yLoRaw = ys.min(), let yHiRaw = ys.max(), xHi > xLo else {
                ctx.draw(Text("No 1D profile data").foregroundStyle(.secondary), at: CGPoint(x: size.width * 0.5, y: size.height * 0.5))
                return
            }
            let yp = max(1e-6, (yHiRaw - yLoRaw) * 0.1)
            let yLo = yLoRaw - yp, yHi = yHiRaw + yp
            ctx.stroke(Path(CGRect(x: padL, y: padT, width: w, height: h)), with: .color(.secondary.opacity(0.4)), lineWidth: 1)

            func draw(_ prof: NodalProfile?, color: Color) {
                guard let prof, prof.coordX.count >= 2 else { return }
                let vals = prof.alpha ?? prof.primaryField
                guard vals.count == prof.coordX.count else { return }
                var path = Path()
                for i in 0..<prof.coordX.count {
                    let px = padL + w * CGFloat((prof.coordX[i] - xLo) / (xHi - xLo))
                    let py = padT + h * CGFloat(1.0 - (vals[i] - yLo) / (yHi - yLo))
                    if i == 0 { path.move(to: CGPoint(x: px, y: py)) } else { path.addLine(to: CGPoint(x: px, y: py)) }
                }
                ctx.stroke(path, with: .color(color), lineWidth: 2.0)
            }
            draw(pA, color: .blue)
            draw(pB, color: .orange)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var scrubBar: some View {
        HStack(spacing: 10) {
            Button {
                state.togglePlay()
            } label: {
                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.borderless)
            .help(state.isPlaying ? "Pause" : "Play synchronized scrub")

            if state.syncMode == .matchMu {
                let (lo, hi) = state.combinedMuBounds
                Text("μ").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                Slider(value: $state.currentMu, in: lo...hi)
                Text(String(format: "%.4g", locale: Locale(identifier: "en_US_POSIX"), state.currentMu))
                    .font(.system(size: 11, design: .monospaced)).frame(width: 60, alignment: .trailing)
            } else {
                let mx = max(1, state.maxStepIndex)
                Button { state.currentStepIndex = max(0, state.currentStepIndex - 1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless)
                Slider(value: Binding(
                    get: { Double(state.currentStepIndex) },
                    set: { state.currentStepIndex = Int($0.rounded()) }
                ), in: 0...Double(mx))
                Button { state.currentStepIndex = min(state.maxStepIndex, state.currentStepIndex + 1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.borderless)
                Text("\(state.currentStepIndex + 1)/\(state.maxStepIndex + 1)")
                    .font(.system(size: 11, design: .monospaced)).frame(width: 60, alignment: .trailing)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }
}
