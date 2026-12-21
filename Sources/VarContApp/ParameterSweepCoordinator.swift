import Foundation
import AppKit
import Observation
import UniformTypeIdentifiers
import VarContCore

@Observable
@MainActor
public final class ParameterSweepCoordinator {
    // MARK: - Persistent / Editable Sweep State

    public var baseConfig: SimulationModelConfig? = nil
    public var mode: SweepMode = .sweep1D {
        didSet {
            if !isSuppressingRebuild && mode != oldValue {
                reconcileAxisSelections()
                rebuildQueue()
            }
        }
    }
    public var axis1: SweepAxisSpec = SweepAxisSpec(parameterID: .pfGc)
    public var axis2: SweepAxisSpec = SweepAxisSpec(parameterID: .pfEll)
    public var ensemble: SweepEnsembleSpec = SweepEnsembleSpec()
    public var customColumns: [SweepParameterID] = []
    public var customRows: [SweepCustomRow] = []
    public var linkedOptions: SweepLinkedOptions = SweepLinkedOptions()
    public var maxConcurrency: Int = 1 {
        didSet {
            let clamped = (maxConcurrency >= 4) ? 4 : ((maxConcurrency >= 2) ? 2 : 1)
            if maxConcurrency != clamped { maxConcurrency = clamped }
        }
    }
    public var spillFieldsToDisk: Bool = false
    public var maxInMemoryBytes: Int = 512 * 1024 * 1024

    // MARK: - Runtime State

    public var runs: [SweepRunItem] = []
    public var selectedRunID: UUID? = nil
    public var isRunning: Bool = false
    public var isPaused: Bool = false
    private var rebuildSuppressionCount: Int = 0
    public var isSuppressingRebuild: Bool {
        get { rebuildSuppressionCount > 0 }
        set {
            if newValue { rebuildSuppressionCount &+= 1 }
            else { rebuildSuppressionCount = max(0, rebuildSuppressionCount - 1) }
        }
    }
    public var isLoadingStudy: Bool = false
    public var generationError: String? = nil
    public var commitPendingEdits: (() -> Void)? = nil
    public var statusText: String = "Ready — capture a Studio configuration to start"
    public var exportStatus: String? = nil
    public var currentStudyURL: URL? = nil
    public var showLicenseSheet: Bool = false
    public var showEnsembleBand: Bool = true

    // Plot state preserved across window reopen
    public var plotXMeasure: BifurcationMeasure = .mu
    public var plotYMeasure: BifurcationMeasure = .force
    public var plotMetric: SweepSummaryMetric = .peakForce
    public var plotLogX: Bool = false
    public var plotColormap: SweepPlotColormap = .viridis
    public var gridOverlayColorByAxis2: Bool = false
    public var plotFitKind: SweepFitModelKind = .none
    public var heatmapContourMode: SweepHeatmapContourMode = .off
    public var heatmapThresholdValue: Double = 0.5
    public var spillEpochValue: Int { spillEpoch }

    // Callbacks registered by App scene for Sparkle / file opening
    public var onRunStateChanged: ((Bool) -> Void)? = nil

    private var executionTask: Task<Void, Never>? = nil
    private var completedCountSinceStart: Int = 0
    private var runStartDate: Date? = nil
    private var spillEpoch: Int = 0
    private var openRunGeneration: Int = 0
    private var openStudyToken: Int = 0
    private let spillGuard = SpillDirGuard()
    private var spillDirectoryURL: URL? {
        get { spillGuard.getURL() }
        set { spillGuard.setURL(newValue) }
    }

    private final class SpillDirGuard: @unchecked Sendable {
        private let lock = NSLock()
        private var _url: URL? = nil
        func getURL() -> URL? { lock.lock(); defer { lock.unlock() }; return _url }
        func setURL(_ v: URL?) { lock.lock(); _url = v; lock.unlock() }
        deinit {
            lock.lock()
            let u = _url
            _url = nil
            lock.unlock()
            if let u {
                try? FileManager.default.removeItem(at: u)
            }
        }
    }

    private final class WeakCoordinatorBox: @unchecked Sendable {
        weak var value: ParameterSweepCoordinator?
        init(_ value: ParameterSweepCoordinator) { self.value = value }
    }

    public init() {}

    // MARK: - Computed Properties

    public var hasInitialized: Bool { baseConfig != nil }

    public var activeFormulation: FormulationKind {
        baseConfig?.formulation ?? .phaseField2D
    }

    public var activeParamLabel: String {
        switch activeFormulation {
        case .eulerian:
            return (baseConfig?.eulerianParam == .meanAntiStrainP) ? "p" : "λ"
        case .lagrangian2D:
            return "γ̄"
        case .lagrangian, .phaseField1D, .phaseField2D:
            return "ε̄"
        }
    }

    public var hasBuckling: Bool {
        baseConfig?.formulation == .phaseField2D && baseConfig?.pfOutOfPlane?.enabled == true
    }

    public var hasSubstrate: Bool {
        guard let cfg = baseConfig else { return false }
        if cfg.formulation == .phaseField2D { return cfg.useElasticFoundation }
        if cfg.formulation == .phaseField1D { return cfg.pf1DSubstrateMode != .none }
        return cfg.useElasticFoundation
    }

    public var completedRunCount: Int {
        runs.filter { $0.status.isCompleted }.count
    }

    public var failedRunCount: Int {
        runs.filter { if case .failed = $0.status { return true }; return false }.count
    }

    public var totalRunCount: Int { runs.count }

    public var overallProgress: Double {
        guard !runs.isEmpty else { return 0.0 }
        let sum = runs.reduce(0.0) { acc, r in
            switch r.status {
            case .completed, .failed, .cancelled: return acc + 1.0
            case .running: return acc + max(0.0, min(1.0, r.progress))
            case .queued: return acc
            }
        }
        return min(1.0, max(0.0, sum / Double(runs.count)))
    }

    public var etaText: String? {
        guard isRunning, completedCountSinceStart > 0, let start = runStartDate else { return nil }
        let remaining = runs.filter { $0.status == .queued || $0.status == .running }.count
        guard remaining > 0 else { return nil }
        let elapsed = Date().timeIntervalSince(start)
        let rate = elapsed / Double(completedCountSinceStart)
        let eta = max(0.0, rate * Double(remaining))
        if eta < 60.0 {
            return String(format: "ETA %.0fs", eta)
        } else {
            let mins = Int(eta / 60.0)
            let secs = Int(eta.truncatingRemainder(dividingBy: 60.0))
            return String(format: "ETA %dm %02ds", mins, secs)
        }
    }

    public var retainedMemoryMB: Double {
        let bytes = runs.reduce(0) { $0 + $1.retainedByteEstimate }
        return Double(bytes) / (1024.0 * 1024.0)
    }

    public var activeParameterColumns: [SweepParameterID] {
        switch mode {
        case .sweep1D:
            return [axis1.parameterID]
        case .grid2D:
            return axis1.parameterID == axis2.parameterID ? [axis1.parameterID] : [axis1.parameterID, axis2.parameterID]
        case .seedEnsemble:
            return [ensemble.seedParameterID]
        case .customTable:
            return customColumns
        }
    }

    public var activeParameterColumnHeaders: [String] {
        guard let cfg = baseConfig else { return activeParameterColumns.map(\.stableKey) }
        return activeParameterColumns.map { id in
            SweepParameterCatalog.descriptor(for: id, in: cfg)?.symbol ?? id.stableKey
        }
    }

    public var activeParameterCSVColumns: [String] {
        activeParameterColumns.map(\.stableKey)
    }

    public var baseConfigSummaryBadge: String {
        guard let cfg = baseConfig else { return "No config captured" }
        switch cfg.formulation {
        case .phaseField2D:
            let law = (cfg.pfDamageLaw ?? .standardQuadratic).kind.shortName
            let oop = (cfg.pfOutOfPlane?.enabled == true) ? "FvK " : ""
            let bi = (cfg.useElasticFoundation && cfg.pfUseBilayerSubstrate) ? "Bilayer " : ""
            let solver: String = {
                if cfg.pfOutOfPlane?.enabled == true { return "L-BFGS" }
                switch cfg.pfSolverMode {
                case .newtonTR: return "Newton-TR"
                case .quasiStaticLBFGS: return "L-BFGS"
                case .continuation: return "PDAS"
                }
            }()
            return "2D PF \(oop)\(bi)· \(cfg.pfKind.rawValue)/\(law) · \(cfg.pfNx)×\(cfg.pfNy) · \(solver)"
        case .phaseField1D:
            let law = (cfg.pf1DDamageLaw ?? .standardQuadratic).kind.shortName
            let solver = cfg.effectivePF1DSolverMode == .quasiStaticLBFGS ? "L-BFGS" : "PDAS"
            return "1D PF · \(cfg.pf1DKind.rawValue)/\(law) · Ne=\(cfg.pf1DNe) · \(solver)"
        case .lagrangian:
            return "1D Elastic · Ne=\(cfg.ne) · λ₁=\(SweepCSVFormatter.formatDouble(cfg.lam1))"
        case .eulerian:
            return "1D Eulerian · Ne=\(cfg.ne) · α=\(SweepCSVFormatter.formatDouble(cfg.alpha))"
        case .lagrangian2D:
            return "2D Scalar · \(cfg.nx2D)×\(cfg.ny2D) · λ₁=\(SweepCSVFormatter.formatDouble(cfg.lam1))"
        }
    }

    public var willDisableGPUForParallel: Bool {
        maxConcurrency > 1 && (baseConfig?.formulation == .phaseField2D) && (baseConfig?.pfUseGPUAcceleration == true)
    }

    public var availableParameters: [SweepParameterDescriptor] {
        guard let cfg = baseConfig else { return [] }
        return SweepParameterCatalog.availableParameters(for: cfg, includeCategorical: false)
    }

    public var availableCustomParameters: [SweepParameterDescriptor] {
        guard let cfg = baseConfig else { return [] }
        return SweepParameterCatalog.availableParameters(for: cfg, includeCategorical: true)
    }

    public var availableMetrics: [SweepSummaryMetric] {
        SweepSummaryMetric.allCases.filter {
            $0.isRelevant(for: activeFormulation, hasBuckling: hasBuckling, hasSubstrate: hasSubstrate)
        }
    }

    public var availableOverlayMeasures: [BifurcationMeasure] {
        switch activeFormulation {
        case .phaseField2D:
            return [
                .mu, .force, .deltaEnergy, .energy, .maxDamage, .crackLength,
                .elasticEnergy, .fractureEnergy, .filmStress, .maxAbsWz, .bendingEnergy,
                .intactStress11, .intactVonMises, .intactAreaFraction, .phiL1, .normL2, .solverGradNorm
            ]
        case .phaseField1D:
            return [
                .mu, .force, .deltaEnergy, .energy, .maxDamage, .crackLength,
                .elasticEnergy, .fractureEnergy, .filmStress, .phiL1, .ampS, .normL2, .kappaRaw
            ]
        case .eulerian:
            return [
                .mu, .force, .deltaEnergy, .energy, .phiL1, .ampS, .normL2,
                .kappaRaw, .kappaH1, .morseIndex, .betaS, .nuS, .maxField, .minField, .contrast
            ]
        case .lagrangian:
            return [
                .mu, .force, .deltaEnergy, .energy, .ampS, .normL2, .phiL1,
                .kappaST21, .kappaRaw, .kappaH1, .morseIndex, .maxField, .minField, .contrast
            ]
        case .lagrangian2D:
            return [
                .mu, .force, .deltaEnergy, .energy, .ampS, .normL2, .transverseNorm,
                .kappaRaw, .kappaH1, .morseIndex, .maxField, .minField, .contrast
            ]
        }
    }

    private func reconcilePlotSelections() {
        if !availableMetrics.contains(plotMetric) {
            plotMetric = .peakForce
        }
        let measures = availableOverlayMeasures
        if !measures.contains(plotXMeasure) {
            plotXMeasure = .mu
        }
        if !measures.contains(plotYMeasure) {
            plotYMeasure = .force
        }
    }

    private func withDeferredSuppressionReset(_ body: () -> Void) {
        rebuildSuppressionCount &+= 1
        body()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            self.rebuildSuppressionCount = max(0, self.rebuildSuppressionCount - 1)
        }
    }

    // MARK: - Studio Sync & Drift Detection

    public func captureFromStudio(_ vm: StudioViewModel, resetStudy: Bool = true) {
        let prevFormulation = baseConfig?.formulation
        let cfg = vm.captureModelConfig()
        withDeferredSuppressionReset {
            baseConfig = cfg
            isPaused = false
            if resetStudy || (prevFormulation != nil && prevFormulation != cfg.formulation) {
                cleanupTempSpills()
                currentStudyURL = nil
                selectedRunID = nil
            }
            reconcileAxisSelections(forceDefaults: resetStudy || (prevFormulation != nil && prevFormulation != cfg.formulation))

            let validCustomIDs = Set(availableCustomParameters.map(\.id))
            customColumns.removeAll { !validCustomIDs.contains($0) }
            if customColumns.isEmpty {
                if let first = availableParameters.first {
                    customColumns = [first.id]
                }
            }
            if customRows.isEmpty && !customColumns.isEmpty {
                var vals: [SweepParameterID: SweepParamValue] = [:]
                for cid in customColumns {
                    vals[cid] = SweepParameterCatalog.readValue(id: cid, from: cfg)
                }
                customRows = [SweepCustomRow(label: "Baseline", values: vals)]
            }
            reconcilePlotSelections()
            rebuildQueue()
            statusText = "Captured \(baseConfigSummaryBadge) — \(runs.count) runs queued"
        }
    }

    public func studioHasDrifted(relativeTo vm: StudioViewModel) -> Bool {
        guard let base = baseConfig else { return false }
        if vm.loadedSweepRunID != nil { return false }
        return !base.isPhysicallyEquivalent(to: vm.captureModelConfig())
    }

    public func enableEnsembleSubsystem(_ seedID: SweepParameterID) {
        guard var cfg = baseConfig else { return }
        SweepParameterCatalog.enableSubsystem(for: seedID, on: &cfg)
        baseConfig = cfg
        rebuildQueue()
    }

    public func reconcileAxisSelections(forceDefaults: Bool = false) {
        guard let cfg = baseConfig else { return }
        let params = SweepParameterCatalog.availableParameters(for: cfg, includeCategorical: false)
        guard !params.isEmpty else { return }

        if forceDefaults || !params.contains(where: { $0.id == axis1.parameterID }) {
            let p1 = params[0].id
            let def = SweepParameterCatalog.defaultAxisRange(for: p1, baseConfig: cfg)
            axis1 = SweepAxisSpec(
                parameterID: p1,
                spacing: def.spacing,
                start: def.start,
                end: def.end,
                count: def.count,
                explicitText: defaultExplicitText(start: def.start, end: def.end, count: def.count, isInteger: params[0].isInteger)
            )
        }
        if forceDefaults || !params.contains(where: { $0.id == axis2.parameterID }) {
            let p2 = (params.count > 1 ? params[1] : params[0]).id
            let def = SweepParameterCatalog.defaultAxisRange(for: p2, baseConfig: cfg)
            axis2 = SweepAxisSpec(
                parameterID: p2,
                spacing: def.spacing,
                start: def.start,
                end: def.end,
                count: min(4, def.count),
                explicitText: defaultExplicitText(start: def.start, end: def.end, count: min(4, def.count), isInteger: (params.count > 1 ? params[1] : params[0]).isInteger)
            )
        }

        let seeds = SweepParameterCatalog.seedTargets(for: cfg)
        if !seeds.isEmpty && (forceDefaults || !seeds.contains(where: { $0.id == ensemble.seedParameterID })) {
            let preferred = seeds.first(where: { $0.isEnabled && $0.id != .pfLBFGSNoiseSeed }) ?? seeds[0]
            ensemble.seedParameterID = preferred.id
        }
    }

    public func applyDefaultRangeToAxis1() {
        guard let cfg = baseConfig else { return }
        withDeferredSuppressionReset {
            let def = SweepParameterCatalog.defaultAxisRange(for: axis1.parameterID, baseConfig: cfg)
            let isInt = SweepParameterCatalog.descriptor(for: axis1.parameterID, in: cfg)?.isInteger ?? false
            axis1.spacing = def.spacing
            axis1.start = def.start
            axis1.end = def.end
            axis1.count = def.count
            axis1.explicitText = defaultExplicitText(start: def.start, end: def.end, count: def.count, isInteger: isInt)
            rebuildQueue()
        }
    }

    public func applyDefaultRangeToAxis2() {
        guard let cfg = baseConfig else { return }
        withDeferredSuppressionReset {
            let def = SweepParameterCatalog.defaultAxisRange(for: axis2.parameterID, baseConfig: cfg)
            let isInt = SweepParameterCatalog.descriptor(for: axis2.parameterID, in: cfg)?.isInteger ?? false
            axis2.spacing = def.spacing
            axis2.start = def.start
            axis2.end = def.end
            axis2.count = min(4, def.count)
            axis2.explicitText = defaultExplicitText(start: def.start, end: def.end, count: min(4, def.count), isInteger: isInt)
            rebuildQueue()
        }
    }

    private func defaultExplicitText(start: Double, end: Double, count: Int, isInteger: Bool) -> String {
        switch SweepAxisGenerator.generate(spacing: .linear, start: start, end: end, count: count, explicitText: "", isInteger: isInteger) {
        case .success(let vals):
            return vals.map { isInteger ? String(SweepParamValue.safeInt($0)) : SweepCSVFormatter.formatDouble($0) }.joined(separator: ", ")
        case .failure:
            return SweepCSVFormatter.formatDouble(start)
        }
    }

    // MARK: - Queue Generation

    public func rebuildQueue() {
        guard !isRunning else { return }
        isPaused = false
        selectedRunID = nil
        guard let base = baseConfig else {
            cleanupTempSpills()
            runs = []
            generationError = nil
            return
        }

        generationError = nil
        var newRuns: [SweepRunItem] = []

        switch mode {
        case .sweep1D:
            let desc1 = SweepParameterCatalog.descriptor(for: axis1.parameterID, in: base)
            let isInt = desc1?.isInteger ?? false
            switch axis1.resolvedValues(isInteger: isInt) {
            case .failure(let err):
                cleanupTempSpills()
                generationError = err.localizedDescription
                runs = []
                return
            case .success(let values):
                let sym = desc1?.symbol ?? axis1.parameterID.stableKey
                let swept: Set<SweepParameterID> = [axis1.parameterID]
                for (idx, v) in values.enumerated() {
                    var cfg = base
                    let pv: SweepParamValue = isInt ? .int(SweepParamValue.safeInt(v)) : .double(v)
                    SweepParameterCatalog.applyValue(pv, for: axis1.parameterID, to: &cfg)
                    linkedOptions.apply(to: &cfg, baseConfig: base, sweptIDs: swept)
                    let label = "\(sym)=\(pv.displayString)"
                    let reqVals: [SweepParameterID: SweepParamValue] = [axis1.parameterID: pv]
                    let warnings = SweepPreflightValidator.validate(config: cfg, requestedValues: reqVals)
                    newRuns.append(SweepRunItem(
                        index: idx,
                        label: label,
                        gridCoord: SweepGridCoord(ix: idx, iy: 0),
                        parameterValues: reqVals,
                        config: cfg,
                        warnings: warnings
                    ))
                }
            }

        case .grid2D:
            guard axis1.parameterID != axis2.parameterID else {
                cleanupTempSpills()
                generationError = "Axis 1 and Axis 2 must use different parameters."
                runs = []
                return
            }
            let desc1 = SweepParameterCatalog.descriptor(for: axis1.parameterID, in: base)
            let desc2 = SweepParameterCatalog.descriptor(for: axis2.parameterID, in: base)
            let int1 = desc1?.isInteger ?? false
            let int2 = desc2?.isInteger ?? false

            let res1 = axis1.resolvedValues(isInteger: int1)
            let res2 = axis2.resolvedValues(isInteger: int2)
            guard case .success(let vals1) = res1 else {
                cleanupTempSpills()
                if case .failure(let err) = res1 { generationError = "Axis 1: \(err.localizedDescription)" }
                runs = []
                return
            }
            guard case .success(let vals2) = res2 else {
                cleanupTempSpills()
                if case .failure(let err) = res2 { generationError = "Axis 2: \(err.localizedDescription)" }
                runs = []
                return
            }
            let sym1 = desc1?.symbol ?? axis1.parameterID.stableKey
            let sym2 = desc2?.symbol ?? axis2.parameterID.stableKey
            let swept: Set<SweepParameterID> = [axis1.parameterID, axis2.parameterID]
            var idx = 0
            for (iy, v2) in vals2.enumerated() {
                for (ix, v1) in vals1.enumerated() {
                    var cfg = base
                    let pv1: SweepParamValue = int1 ? .int(SweepParamValue.safeInt(v1)) : .double(v1)
                    let pv2: SweepParamValue = int2 ? .int(SweepParamValue.safeInt(v2)) : .double(v2)
                    SweepParameterCatalog.applyValue(pv1, for: axis1.parameterID, to: &cfg)
                    SweepParameterCatalog.applyValue(pv2, for: axis2.parameterID, to: &cfg)
                    linkedOptions.apply(to: &cfg, baseConfig: base, sweptIDs: swept)
                    let label = "\(sym1)=\(pv1.displayString), \(sym2)=\(pv2.displayString)"
                    var reqVals: [SweepParameterID: SweepParamValue] = [:]
                    reqVals[axis1.parameterID] = pv1
                    reqVals[axis2.parameterID] = pv2
                    let warnings = SweepPreflightValidator.validate(config: cfg, requestedValues: reqVals)
                    newRuns.append(SweepRunItem(
                        index: idx,
                        label: label,
                        gridCoord: SweepGridCoord(ix: ix, iy: iy),
                        parameterValues: reqVals,
                        config: cfg,
                        warnings: warnings
                    ))
                    idx += 1
                }
            }

        case .seedEnsemble:
            let n = max(1, min(100, ensemble.count))
            let startS = ensemble.seedParameterID == .pfLBFGSNoiseSeed ? max(0, ensemble.startSeed) : ensemble.startSeed
            let sym = SweepParameterCatalog.descriptor(for: ensemble.seedParameterID, in: base)?.symbol ?? "seed"
            for i in 0..<n {
                let s = startS + i
                var cfg = base
                let pv: SweepParamValue = .int(s)
                SweepParameterCatalog.applyValue(pv, for: ensemble.seedParameterID, to: &cfg)
                let reqVals: [SweepParameterID: SweepParamValue] = [ensemble.seedParameterID: pv]
                let warnings = SweepPreflightValidator.validate(config: cfg, requestedValues: reqVals)
                newRuns.append(SweepRunItem(
                    index: i,
                    label: "\(sym)=\(s)",
                    gridCoord: SweepGridCoord(ix: i, iy: 0),
                    parameterValues: reqVals,
                    config: cfg,
                    warnings: warnings
                ))
            }

        case .customTable:
            let swept = Set(customColumns)
            for (idx, row) in customRows.enumerated() {
                var cfg = base
                for cid in customColumns {
                    if let pv = row.values[cid] {
                        SweepParameterCatalog.applyValue(pv, for: cid, to: &cfg)
                    }
                }
                linkedOptions.apply(to: &cfg, baseConfig: base, sweptIDs: swept)
                let fallbackLabel = customColumns.prefix(2).map { cid in
                    let sym = SweepParameterCatalog.descriptor(for: cid, in: base)?.symbol ?? cid.stableKey
                    let v = row.values[cid]?.displayString ?? "?"
                    return "\(sym)=\(v)"
                }.joined(separator: ", ")
                let lbl = row.label.trimmingCharacters(in: .whitespaces).isEmpty
                    ? (fallbackLabel.isEmpty ? "Run \(idx + 1)" : fallbackLabel)
                    : row.label
                let warnings = SweepPreflightValidator.validate(config: cfg, requestedValues: row.values)
                newRuns.append(SweepRunItem(
                    index: idx,
                    label: lbl,
                    gridCoord: SweepGridCoord(ix: idx, iy: 0),
                    parameterValues: row.values,
                    config: cfg,
                    warnings: warnings
                ))
            }
        }

        cleanupTempSpills()
        runs = newRuns
    }

    public func updateCustomRowLabel(id rowID: UUID, label: String) {
        guard let rIdx = customRows.firstIndex(where: { $0.id == rowID }) else { return }
        customRows[rIdx].label = label
        if mode == .customTable && rIdx < runs.count {
            runs[rIdx].label = label.trimmingCharacters(in: .whitespaces).isEmpty ? "Run \(rIdx + 1)" : label
        }
    }

    // MARK: - Custom Table Editing

    public func addCustomColumn(_ id: SweepParameterID) {
        guard let base = baseConfig, !customColumns.contains(id) else { return }
        customColumns.append(id)
        let defaultVal = SweepParameterCatalog.readValue(id: id, from: base)
        for i in customRows.indices {
            if customRows[i].values[id] == nil {
                customRows[i].values[id] = defaultVal
            }
        }
        if customRows.isEmpty {
            addCustomRow()
        } else {
            rebuildQueue()
        }
    }

    public func removeCustomColumn(_ id: SweepParameterID) {
        customColumns.removeAll { $0 == id }
        for i in customRows.indices {
            customRows[i].values.removeValue(forKey: id)
        }
        rebuildQueue()
    }

    public func addCustomRow() {
        guard let base = baseConfig else { return }
        var vals: [SweepParameterID: SweepParamValue] = [:]
        for cid in customColumns {
            vals[cid] = SweepParameterCatalog.readValue(id: cid, from: base)
        }
        customRows.append(SweepCustomRow(label: "Run \(customRows.count + 1)", values: vals))
        rebuildQueue()
    }

    public func duplicateCustomRow(_ rowID: UUID) {
        guard let src = customRows.first(where: { $0.id == rowID }) else { return }
        customRows.append(SweepCustomRow(label: "\(src.label) copy", values: src.values))
        rebuildQueue()
    }

    public func deleteCustomRow(_ rowID: UUID) {
        customRows.removeAll { $0.id == rowID }
        rebuildQueue()
    }

    public func importCustomTableCSV() {
        guard !isRunning, let base = baseConfig else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            exportStatus = "Could not read CSV file."
            return
        }
        switch SweepCSVFormatter.parseCustomTableCSV(text) {
        case .failure(let err):
            generationError = err.localizedDescription
        case .success(let table):
            let catalog = SweepParameterCatalog.availableParameters(for: base, includeCategorical: true)
            var matchedCols: [(colIdx: Int, id: SweepParameterID, desc: SweepParameterDescriptor)] = []
            var seenIDs: Set<SweepParameterID> = []
            var labelColIdx: Int? = nil
            for (idx, h) in table.headers.enumerated() {
                let low = h.lowercased()
                if low == "label" || low == "run_label" || low == "name" {
                    labelColIdx = idx
                } else if let desc = catalog.first(where: {
                    $0.id.stableKey.lowercased() == low ||
                    $0.symbol.lowercased() == low ||
                    $0.displayName.lowercased() == low
                }), seenIDs.insert(desc.id).inserted {
                    matchedCols.append((idx, desc.id, desc))
                }
            }
            guard !matchedCols.isEmpty else {
                generationError = "No matching parameter columns found. Expected keys like: \(catalog.prefix(6).map(\.id.stableKey).joined(separator: ", "))"
                return
            }
            customColumns = matchedCols.map(\.id)
            var newRows: [SweepCustomRow] = []
            for (rIdx, row) in table.rows.enumerated() {
                var vals: [SweepParameterID: SweepParamValue] = [:]
                for m in matchedCols {
                    let raw = row[m.colIdx]
                    switch m.desc.valueKind {
                    case .integer:
                        if let d = SweepAxisGenerator.parsePOSIXDouble(raw) { vals[m.id] = .int(SweepParamValue.safeInt(d)) }
                    case .float:
                        if let d = SweepAxisGenerator.parsePOSIXDouble(raw) { vals[m.id] = .double(d) }
                    case .categorical:
                        vals[m.id] = .string(raw)
                    }
                }
                let lbl = labelColIdx.map { row[$0] } ?? "Row \(rIdx + 1)"
                newRows.append(SweepCustomRow(label: lbl, values: vals))
            }
            customRows = newRows
            generationError = nil
            rebuildQueue()
            exportStatus = "Imported \(newRows.count) rows from \(url.lastPathComponent)"
        }
    }

    // MARK: - Execution Engine

    public func startSweep(onlyIncomplete: Bool = false) {
        commitPendingEdits?()
        NSApp?.keyWindow?.makeFirstResponder(nil)
        guard !isRunning else { return }
        guard generationError == nil else { return }
        if !onlyIncomplete && runs.isEmpty {
            rebuildQueue()
        }
        guard generationError == nil else { return }
        let targetIndices: [Int] = runs.indices.filter { idx in
            onlyIncomplete ? !runs[idx].status.isCompleted : true
        }
        guard !targetIndices.isEmpty else { return }

        #if VARCONT_DIRECT_LICENSING
        if !DirectLicenseManager.shared.isLicensed {
            if DirectLicenseManager.shared.remainingFreeRuns < targetIndices.count {
                showLicenseSheet = true
                statusText = "License required for multi-run sweep (\(DirectLicenseManager.shared.remainingFreeRuns) free runs left)."
                return
            }
        }
        #endif

        // Bump spill epoch so any in-flight detached spill writes from prior runs are safely discarded.
        spillEpoch &+= 1
        for idx in targetIndices {
            if let oldSpill = runs[idx].spilledVCURL {
                try? FileManager.default.removeItem(at: oldSpill)
            }
            runs[idx].status = .queued
            runs[idx].progress = 0.0
            runs[idx].statusMessage = ""
            runs[idx].summary = nil
            runs[idx].scalarTree = nil
            runs[idx].fullTree = nil
            runs[idx].spilledVCURL = nil
            runs[idx].retainedByteEstimate = 0
            runs[idx].isSummaryOnlyFromFile = false
        }

        let concurrency = max(1, min(4, maxConcurrency))
        let forceCPU = (concurrency > 1)
        let queuePayload: [(index: Int, config: SimulationModelConfig)] = targetIndices.map { ($0, runs[$0].config) }

        isRunning = true
        isPaused = false
        completedCountSinceStart = 0
        runStartDate = Date()
        statusText = "Running \(queuePayload.count) simulation\(queuePayload.count == 1 ? "" : "s") (\(concurrency) worker\(concurrency == 1 ? "" : "s")\(forceCPU ? " · CPU" : ""))..."
        onRunStateChanged?(true)

        executionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var nextCursor = 0
            #if VARCONT_DIRECT_LICENSING
            var stoppedByLicenseLimit = false
            #endif

            await withTaskGroup(of: (Int, Result<SimulationModelConfig.HeadlessSolveOutput, SimulationModelConfig.HeadlessSolveError>).self) { group in
                @MainActor func launchNext() -> Bool {
                    guard !self.isPaused, !Task.isCancelled, nextCursor < queuePayload.count else {
                        return false
                    }
                    let job = queuePayload[nextCursor]
                    nextCursor += 1

                    #if VARCONT_DIRECT_LICENSING
                    if !DirectLicenseManager.shared.consumeFreeRunIfNeeded() {
                        self.runs[job.index].status = .cancelled
                        self.showLicenseSheet = true
                        stoppedByLicenseLimit = true
                        return false
                    }
                    #endif

                    self.runs[job.index].status = .running
                    self.runs[job.index].progress = 0.01
                    self.runs[job.index].statusMessage = "Starting..."

                    let jobIdx = job.index
                    let jobCfg = job.config
                    let runID = self.runs[jobIdx].id
                    let coordBox = WeakCoordinatorBox(self)

                    group.addTask {
                        let throttleLock = NSLock()
                        nonisolated(unsafe) var lastPush = Date.distantPast
                        let res = jobCfg.runHeadless(forceCPU: forceCPU) { prog in
                            throttleLock.lock()
                            let now = Date()
                            let shouldPush = now.timeIntervalSince(lastPush) >= 0.065 || prog.fraction >= 1.0
                            if shouldPush { lastPush = now }
                            throttleLock.unlock()
                            guard shouldPush else { return }
                            let safeFrac = prog.fraction.isFinite ? min(1.0, max(0.0, prog.fraction)) : 0.0
                            Task { @MainActor in
                                guard let coord = coordBox.value, coord.isRunning,
                                      jobIdx < coord.runs.count,
                                      coord.runs[jobIdx].id == runID,
                                      coord.runs[jobIdx].status == .running else { return }
                                coord.runs[jobIdx].progress = safeFrac
                                coord.runs[jobIdx].statusMessage = prog.statusText
                            }
                        }
                        return (jobIdx, res)
                    }
                    return true
                }

                // Prime initial workers
                for _ in 0..<concurrency {
                    if !launchNext() { break }
                }

                for await (jobIdx, result) in group {
                    self.handleRunCompletion(index: jobIdx, result: result)
                    if !self.isPaused && !Task.isCancelled {
                        _ = launchNext()
                    }
                }
            }

            let wasCancelled = Task.isCancelled
            self.isRunning = false
            self.executionTask = nil
            self.onRunStateChanged?(false)

            if wasCancelled {
                for i in self.runs.indices where self.runs[i].status == .running {
                    self.runs[i].status = .cancelled
                }
                self.statusText = "Sweep cancelled (\(self.completedRunCount)/\(self.totalRunCount) completed)"
            } else if self.isPaused {
                self.statusText = "Sweep paused (\(self.completedRunCount)/\(self.totalRunCount) completed)"
            } else {
                #if VARCONT_DIRECT_LICENSING
                if stoppedByLicenseLimit {
                    self.statusText = "Sweep stopped — free trial limit reached (\(self.completedRunCount)/\(self.totalRunCount) completed)"
                    return
                }
                #endif
                let failSuffix = self.failedRunCount > 0 ? " · \(self.failedRunCount) failed" : ""
                self.statusText = "Sweep complete: \(self.completedRunCount)/\(self.totalRunCount) succeeded\(failSuffix)"
            }
        }
    }

    public func togglePause() {
        guard isRunning else { return }
        isPaused.toggle()
        statusText = isPaused
            ? "Pausing after active run(s) finish..."
            : "Resuming..."
    }

    public func resumePaused() {
        guard !isRunning else {
            isPaused = false
            return
        }
        startSweep(onlyIncomplete: true)
    }

    public func retryFailedOrCancelled() {
        guard !isRunning else { return }
        startSweep(onlyIncomplete: true)
    }

    public func cancelSweep() {
        guard isRunning else { return }
        isPaused = false
        executionTask?.cancel()
        statusText = "Cancelling active runs..."
    }

    private func handleRunCompletion(
        index: Int,
        result: Result<SimulationModelConfig.HeadlessSolveOutput, SimulationModelConfig.HeadlessSolveError>
    ) {
        guard index < runs.count else { return }
        completedCountSinceStart += 1

        switch result {
        case .failure(let err):
            runs[index].status = .failed(err.localizedDescription)
            runs[index].progress = 0.0
            runs[index].statusMessage = err.localizedDescription

        case .success(let out):
            if out.wasCancelled {
                runs[index].status = .cancelled
                runs[index].progress = 0.0
                runs[index].statusMessage = "Cancelled"
                return
            }

            let runHasBuckling = (out.normalizedConfig.formulation == .phaseField2D && out.normalizedConfig.pfOutOfPlane?.enabled == true)
            let runHasSubstrate: Bool = {
                switch out.activeFormulation {
                case .phaseField2D: return out.normalizedConfig.useElasticFoundation
                case .phaseField1D: return out.normalizedConfig.pf1DSubstrateMode != .none
                default: return out.normalizedConfig.useElasticFoundation
                }
            }()
            let scalarTree = SweepScalarTree(
                from: out.tree,
                ne: out.activeNe,
                elapsedSeconds: out.elapsedSeconds,
                formulation: out.activeFormulation,
                hasBuckling: runHasBuckling,
                hasSubstrate: runHasSubstrate
            )
            let summary = SweepSummaryExtractor.extract(from: scalarTree, finalTopology: out.finalTopology)
            let bytes = SweepPreflightValidator.estimateTreeBytes(out.tree)

            runs[index].config = out.normalizedConfig
            runs[index].scalarTree = scalarTree
            runs[index].summary = summary
            runs[index].activeContinuationOptions = out.activeContinuationOptions
            runs[index].activeFormulation = out.activeFormulation
            runs[index].activeParamLabel = out.activeParamLabel
            runs[index].activeNe = out.activeNe
            runs[index].status = .completed
            runs[index].progress = 1.0
            runs[index].statusMessage = out.statusText

            let currentBytes = runs.reduce(0) { $0 + $1.retainedByteEstimate }
            if spillFieldsToDisk || (currentBytes + bytes > maxInMemoryBytes) {
                spillRunToTempDisk(index: index, tree: out.tree, output: out)
            } else {
                runs[index].fullTree = out.tree
                runs[index].retainedByteEstimate = bytes
            }

            if selectedRunID == nil {
                selectedRunID = runs[index].id
            }
        }
    }

    // MARK: - Temp Disk Spill Cache (Uncompressed .vc)

    private func ensureSpillDirectory() -> URL? {
        if let dir = spillDirectoryURL { return dir }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("VarContSweepSpill-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            spillDirectoryURL = url
            return url
        } catch {
            return nil
        }
    }

    private func spillRunToTempDisk(
        index: Int,
        tree: BifurcationTree,
        output: SimulationModelConfig.HeadlessSolveOutput
    ) {
        guard let dir = ensureSpillDirectory() else {
            runs[index].fullTree = tree
            runs[index].retainedByteEstimate = SweepPreflightValidator.estimateTreeBytes(tree)
            return
        }
        let fileURL = dir.appendingPathComponent("run_\(index)_\(runs[index].id.uuidString)_e\(spillEpoch).vc")
        let runID = runs[index].id
        let epoch = spillEpoch
        let bytes = SweepPreflightValidator.estimateTreeBytes(tree)
        let solved = SolvedSimulationResults(
            solvedConfig: output.normalizedConfig,
            activeContinuationOptions: output.activeContinuationOptions,
            activeFormulation: output.activeFormulation,
            activeParamLabel: output.activeParamLabel,
            activeNe: output.activeNe,
            statusText: output.statusText,
            tree: tree,
            innerRecords: [],
            innerFrames: []
        )
        // Keep fullTree accessible in RAM until the detached disk write completes atomically.
        runs[index].fullTree = tree
        runs[index].retainedByteEstimate = bytes
        Task.detached(priority: .utility) { [weak self] in
            do {
                let data = try VarContArchiveCodec.encode(solved, compress: false)
                try data.write(to: fileURL, options: .atomic)
                await MainActor.run { [weak self] in
                    guard let self, self.spillEpoch == epoch,
                          let idx = self.runs.firstIndex(where: { $0.id == runID }),
                          self.runs[idx].status.isCompleted else {
                        try? FileManager.default.removeItem(at: fileURL)
                        return
                    }
                    self.runs[idx].spilledVCURL = fileURL
                    self.runs[idx].fullTree = nil
                    self.runs[idx].retainedByteEstimate = 0
                }
            } catch {
                try? FileManager.default.removeItem(at: fileURL)
            }
        }
    }

    public func cleanupTempSpills() {
        spillEpoch &+= 1
        if let dir = spillDirectoryURL {
            try? FileManager.default.removeItem(at: dir)
            spillDirectoryURL = nil
        }
        for i in runs.indices {
            runs[i].spilledVCURL = nil
            runs[i].fullTree = nil
            runs[i].retainedByteEstimate = 0
        }
    }

    public static func pruneStaleSpillDirectories() {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        guard let entries = try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: [.creationDateKey]) else { return }
        for url in entries where url.lastPathComponent.hasPrefix("VarContSweepSpill-") {
            try? fm.removeItem(at: url)
        }
    }

    // MARK: - Open in Main Studio

    public func openRunInMainStudio(
        _ run: SweepRunItem,
        vm: StudioViewModel,
        openMainWindow: @escaping @MainActor @Sendable () -> Void
    ) {
        guard run.status.isCompleted else { return }
        if vm.isExporting {
            exportStatus = "Wait for Main Studio export to finish before loading a run."
            return
        }
        if vm.isSolving {
            let alert = NSAlert()
            alert.messageText = "Main Studio is currently solving"
            alert.informativeText = "Opening Sweep Run #\(run.index + 1) (\(run.label)) will cancel the active solve in Main Studio."
            alert.addButton(withTitle: "Cancel Solve & Open")
            alert.addButton(withTitle: "Keep Solving")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        guard run.hasFullSpatialFields else {
            exportStatus = "Summary-only run loaded from .vcsweep — re-run sweep to inspect full spatial fields."
            return
        }

        let cfg = run.config
        let inMemTree = run.fullTree
        let spillURL = run.spilledVCURL
        let contOpts = run.activeContinuationOptions
        let form = run.activeFormulation
        let paramLabel = run.activeParamLabel
        let ne = run.activeNe
        let runLabel = "Sweep Run #\(run.index + 1) (\(run.label))"
        let runID = run.id

        openRunGeneration &+= 1
        let gen = openRunGeneration
        exportStatus = "Opening \(runLabel) in Main Studio..."

        Task.detached(priority: .userInitiated) { [weak self] in
            let loadedTree: BifurcationTree?
            let loadedCont: ContinuationOptions?
            let loadedForm: FormulationKind?
            let loadedParam: String?
            let loadedNe: Int?
            let loadedCfg: SimulationModelConfig

            if let inMemTree {
                loadedTree = inMemTree
                loadedCont = contOpts
                loadedForm = form
                loadedParam = paramLabel
                loadedNe = ne
                loadedCfg = cfg
            } else if let spillURL,
                      let data = try? Data(contentsOf: spillURL),
                      let solved = try? VarContArchiveCodec.decode(SolvedSimulationResults.self, from: data) {
                loadedTree = solved.tree
                loadedCont = solved.activeContinuationOptions
                loadedForm = solved.activeFormulation
                loadedParam = solved.activeParamLabel
                loadedNe = solved.activeNe
                loadedCfg = solved.solvedConfig
            } else {
                await MainActor.run { [weak self] in
                    guard let self, self.openRunGeneration == gen else { return }
                    self.exportStatus = "Failed to load saved field data for \(runLabel)."
                }
                return
            }

            let built = loadedCfg.buildModel()
            guard let finalTree = loadedTree else { return }
            let finalCont = loadedCont ?? loadedCfg.buildExplorerOptions().continuation
            let finalForm = loadedForm ?? loadedCfg.formulation
            let finalParam = loadedParam ?? (built.model?.parameterLabel ?? "ε̄")
            let finalNe = loadedNe ?? (built.model?.referenceElementCount ?? loadedCfg.ne)

            await MainActor.run { [weak self] in
                guard let self, self.openRunGeneration == gen else { return }
                guard !vm.isExporting else {
                    self.exportStatus = "Main Studio began exporting — cancelled opening \(runLabel)."
                    return
                }
                vm.loadSweepRun(
                    runID: runID,
                    config: built.normalized,
                    tree: finalTree,
                    continuationOptions: finalCont,
                    formulation: finalForm,
                    paramLabel: finalParam,
                    ne: finalNe,
                    statusLabel: runLabel,
                    rebuiltModel: built.model
                )
                openMainWindow()
                NSApp.activate(ignoringOtherApps: true)
                let targetWin = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true })
                    ?? NSApp.windows.first(where: {
                        !$0.title.contains("Parameter Sweep Pipeline") &&
                        ($0.title.contains("Variational Continuation Studio") || $0.title.hasSuffix("— VarCont") || $0.title.hasSuffix("— VarCont (Edited)"))
                    })
                if let win = targetWin {
                    if win.isMiniaturized { win.deminiaturize(nil) }
                    win.makeKeyAndOrderFront(nil)
                }
                self.exportStatus = "Loaded \(runLabel) into Main Studio."
            }
        }
    }

    // MARK: - Study Persistence (.vcsweep) & Exports

    public func saveStudy(forceSaveAs: Bool = false) {
        guard let base = baseConfig else { return }
        let targetURL: URL
        if !forceSaveAs, let existing = currentStudyURL {
            targetURL = existing
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: SweepStudyDocument.fileExtension) ?? .json]
            panel.nameFieldStringValue = "varcont_sweep.\(SweepStudyDocument.fileExtension)"
            guard panel.runModal() == .OK, let picked = panel.url else { return }
            targetURL = picked
        }

        let doc = SweepStudyDocument(
            baseConfig: base,
            mode: mode,
            axis1: axis1,
            axis2: axis2,
            ensemble: ensemble,
            customColumns: customColumns,
            customRows: customRows,
            linkedOptions: linkedOptions,
            maxConcurrency: maxConcurrency,
            runs: runs.map { r in
                SweepStudyRunRecord(
                    index: r.index,
                    label: r.label,
                    gridCoord: r.gridCoord,
                    parameterValues: r.parameterValues,
                    status: (r.status == .running) ? .queued : r.status,
                    summary: r.summary,
                    scalarTree: r.scalarTree,
                    isVisibleInPlots: r.isVisibleInPlots
                )
            }
        )
        exportStatus = "Saving study..."
        Task.detached(priority: .userInitiated) { [weak self] in
            let scoped = targetURL.startAccessingSecurityScopedResource()
            defer { if scoped { targetURL.stopAccessingSecurityScopedResource() } }
            do {
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                enc.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "Inf", negativeInfinity: "-Inf", nan: "NaN")
                let data = try enc.encode(doc)
                try data.write(to: targetURL, options: .atomic)
                await MainActor.run { [weak self] in
                    self?.currentStudyURL = targetURL
                    self?.exportStatus = "Saved \(targetURL.lastPathComponent)"
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.exportStatus = "Save failed: \(error.localizedDescription)"
                }
            }
        }
    }

    public func openStudyPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: SweepStudyDocument.fileExtension) ?? .json, .json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openStudy(from: url)
    }

    public func openStudy(from url: URL) {
        guard !isRunning else {
            exportStatus = "Cancel the active sweep before opening another study."
            return
        }
        openStudyToken &+= 1
        let token = openStudyToken
        isLoadingStudy = true
        exportStatus = "Opening \(url.lastPathComponent)..."
        Task.detached(priority: .userInitiated) { [weak self] in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let dec = JSONDecoder()
                dec.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "Inf", negativeInfinity: "-Inf", nan: "NaN")
                let doc = try dec.decode(SweepStudyDocument.self, from: data)
                await MainActor.run { [weak self] in
                    guard let self, self.openStudyToken == token else { return }
                    self.isLoadingStudy = false
                    guard !self.isRunning else {
                        self.exportStatus = "Sweep started — cancelled opening \(url.lastPathComponent)."
                        return
                    }
                    self.applyStudyDocument(doc, from: url)
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.openStudyToken == token else { return }
                    self.isLoadingStudy = false
                    self.exportStatus = "Open failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func applyStudyDocument(_ doc: SweepStudyDocument, from url: URL) {
        withDeferredSuppressionReset {
            cleanupTempSpills()
            isPaused = false
            baseConfig = doc.baseConfig
            mode = doc.mode
            axis1 = doc.axis1
            axis2 = doc.axis2
            ensemble = doc.ensemble
            customColumns = doc.customColumns
            customRows = doc.customRows
            linkedOptions = doc.linkedOptions
            maxConcurrency = doc.maxConcurrency
            currentStudyURL = url

            // Rebuild configs & attach saved summaries/curves
            rebuildQueue()
            let savedByIdx = Dictionary(doc.runs.map { ($0.index, $0) }, uniquingKeysWith: { _, latest in latest })
            for i in runs.indices {
                if let rec = savedByIdx[runs[i].index] {
                    runs[i].label = rec.label
                    let sanitizedStatus: SweepRunStatus = (rec.status == .running) ? .cancelled : rec.status
                    runs[i].status = sanitizedStatus
                    runs[i].summary = rec.summary
                    runs[i].scalarTree = rec.scalarTree
                    runs[i].isVisibleInPlots = rec.isVisibleInPlots
                    runs[i].progress = sanitizedStatus.isCompleted ? 1.0 : 0.0
                    if sanitizedStatus.isCompleted {
                        runs[i].isSummaryOnlyFromFile = true
                        runs[i].statusMessage = "Loaded from .vcsweep (re-run for full spatial fields)"
                    }
                }
            }
            reconcilePlotSelections()
            selectedRunID = runs.first(where: { $0.status.isCompleted })?.id
            statusText = "Opened \(url.lastPathComponent) — \(completedRunCount)/\(totalRunCount) completed (summary/curves)"
            exportStatus = "Opened \(url.lastPathComponent)"
        }
    }

    public func exportSummaryCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "sweep_summary.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let paramIDs = activeParameterColumns
        let paramCols = activeParameterCSVColumns
        let metrics = availableMetrics
        let rows: [SweepSummaryCSVRow] = runs.map { r in
            SweepSummaryCSVRow(
                runIndex: r.index,
                label: r.label,
                status: r.status.label,
                parameterValues: paramIDs.map { r.parameterValues[$0]?.displayString ?? "" },
                summary: r.summary
            )
        }
        exportStatus = "Exporting summary CSV..."
        Task.detached(priority: .userInitiated) { [weak self] in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let csv = SweepCSVFormatter.summaryCSV(parameterColumns: paramCols, rows: rows, metrics: metrics)
            do {
                try csv.write(to: url, atomically: true, encoding: .utf8)
                await MainActor.run { [weak self] in self?.exportStatus = "Exported \(url.lastPathComponent)" }
            } catch {
                await MainActor.run { [weak self] in self?.exportStatus = "Export failed: \(error.localizedDescription)" }
            }
        }
    }

    public func exportAllCurvesCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "sweep_curves.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let paramIDs = activeParameterColumns
        let paramCols = activeParameterCSVColumns
        let curveRuns: [SweepCurveCSVRun] = runs.compactMap { r in
            guard r.status.isCompleted, let st = r.scalarTree else { return nil }
            return SweepCurveCSVRun(
                runIndex: r.index,
                label: r.label,
                parameterValues: paramIDs.map { r.parameterValues[$0]?.displayString ?? "" },
                tree: st
            )
        }
        exportStatus = "Exporting curves CSV..."
        Task.detached(priority: .userInitiated) { [weak self] in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let csv = SweepCSVFormatter.curvesCSV(parameterColumns: paramCols, runs: curveRuns)
            do {
                try csv.write(to: url, atomically: true, encoding: .utf8)
                await MainActor.run { [weak self] in self?.exportStatus = "Exported \(url.lastPathComponent)" }
            } catch {
                await MainActor.run { [weak self] in self?.exportStatus = "Export failed: \(error.localizedDescription)" }
            }
        }
    }

    public func exportRunAsVC(_ run: SweepRunItem) {
        guard run.status.isCompleted, run.hasFullSpatialFields else {
            exportStatus = "No full spatial field data available for this run."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: VarContArchiveCodec.fileExtension) ?? .data]
        let safeName = run.label
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: ",", with: "_")
            .replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "run_\(run.index + 1)_\(safeName).vc"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let cfg = run.config
        let inMemTree = run.fullTree
        let spillURL = run.spilledVCURL
        let contOpts = run.activeContinuationOptions ?? cfg.buildExplorerOptions().continuation
        let form = run.activeFormulation ?? cfg.formulation
        let paramLabel = run.activeParamLabel ?? "ε̄"
        let ne = run.activeNe ?? cfg.ne
        let msg = run.statusMessage

        exportStatus = "Exporting \(url.lastPathComponent)..."
        Task.detached(priority: .userInitiated) { [weak self] in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let solved: SolvedSimulationResults
                if let inMemTree {
                    solved = SolvedSimulationResults(
                        solvedConfig: cfg,
                        activeContinuationOptions: contOpts,
                        activeFormulation: form,
                        activeParamLabel: paramLabel,
                        activeNe: ne,
                        statusText: msg,
                        tree: inMemTree,
                        innerRecords: [],
                        innerFrames: []
                    )
                } else if let spillURL {
                    let raw = try Data(contentsOf: spillURL)
                    solved = try VarContArchiveCodec.decode(SolvedSimulationResults.self, from: raw)
                } else {
                    await MainActor.run { [weak self] in
                        self?.exportStatus = "Export failed: full field data is unavailable."
                    }
                    return
                }
                let defaultPanels: [PanelConfig]
                switch form {
                case .phaseField2D, .phaseField1D:
                    defaultPanels = [
                        PanelConfig(id: 0, xMeasure: .mu, yMeasure: .force),
                        PanelConfig(id: 1, xMeasure: .mu, yMeasure: .deltaEnergy),
                        PanelConfig(id: 2, xMeasure: .mu, yMeasure: .maxDamage),
                        PanelConfig(id: 3, xMeasure: .mu, yMeasure: .crackLength)
                    ]
                case .eulerian:
                    defaultPanels = [
                        PanelConfig(id: 0, xMeasure: .mu, yMeasure: .phiL1),
                        PanelConfig(id: 1, xMeasure: .mu, yMeasure: .deltaEnergy),
                        PanelConfig(id: 2, xMeasure: .mu, yMeasure: .force),
                        PanelConfig(id: 3, xMeasure: .mu, yMeasure: .kappaRaw)
                    ]
                case .lagrangian, .lagrangian2D:
                    defaultPanels = [
                        PanelConfig(id: 0, xMeasure: .mu, yMeasure: .deltaEnergy),
                        PanelConfig(id: 1, xMeasure: .mu, yMeasure: .ampS),
                        PanelConfig(id: 2, xMeasure: .mu, yMeasure: .force),
                        PanelConfig(id: 3, xMeasure: .mu, yMeasure: .kappaST21)
                    ]
                }
                let isoNow = ISO8601DateFormatter().string(from: Date())
                let appVer = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0"
                let doc = VarContProjectDocument(
                    savedAtISO8601: isoNow,
                    appVersion: appVer,
                    editorConfig: cfg,
                    display: WorkspaceDisplayState(
                        layoutMode: .quad,
                        panels: defaultPanels,
                        showTrivialBranch: true,
                        showFolds: true,
                        showMaxwells: true,
                        showTrivialBPs: true,
                        showSecondaryBPs: true,
                        showLegend: true,
                        colorByDepth: false,
                        hiddenBranchIDs: [],
                        showStretchFInProfile: false,
                        pf1DProfileDisplayMode: .damageAndStrain,
                        field2DDeformScale: 0.0,
                        field2DDisplayMode: .damageAlpha,
                        field2DColormap: .inferno,
                        field2DShowWireframe: false,
                        field2DShowQuiver: false,
                        field2DShowFFT: false,
                        field2DFFTLogScale: true,
                        showLeftInspector: true,
                        showRightInspector: true,
                        showAdvancedContinuation: false,
                        rightInspectorTab: 0,
                        pinned: nil,
                        inspectingInnerSteps: false,
                        selectedInnerFrameIndex: 0,
                        playbackMode: .loadStepsOnly,
                        conicInspection: nil
                    ),
                    solved: solved
                )
                let data = try VarContArchiveCodec.encode(doc, compress: true)
                try data.write(to: url, options: .atomic)
                await MainActor.run { [weak self] in self?.exportStatus = "Exported \(url.lastPathComponent)" }
            } catch {
                await MainActor.run { [weak self] in self?.exportStatus = "Export failed: \(error.localizedDescription)" }
            }
        }
    }

    public func exportStudyFolder() {
        guard let base = baseConfig else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        guard panel.runModal() == .OK, let folder = panel.url else { return }

        let paramIDs = activeParameterColumns
        let paramCols = activeParameterCSVColumns
        let metrics = availableMetrics
        let summaryRows: [SweepSummaryCSVRow] = runs.map { r in
            SweepSummaryCSVRow(
                runIndex: r.index,
                label: r.label,
                status: r.status.label,
                parameterValues: paramIDs.map { r.parameterValues[$0]?.displayString ?? "" },
                summary: r.summary
            )
        }
        let curveRuns: [SweepCurveCSVRun] = runs.compactMap { r in
            guard r.status.isCompleted, let st = r.scalarTree else { return nil }
            return SweepCurveCSVRun(
                runIndex: r.index,
                label: r.label,
                parameterValues: paramIDs.map { r.parameterValues[$0]?.displayString ?? "" },
                tree: st
            )
        }
        let doc = SweepStudyDocument(
            baseConfig: base,
            mode: mode,
            axis1: axis1,
            axis2: axis2,
            ensemble: ensemble,
            customColumns: customColumns,
            customRows: customRows,
            linkedOptions: linkedOptions,
            maxConcurrency: maxConcurrency,
            runs: runs.map { r in
                SweepStudyRunRecord(
                    index: r.index,
                    label: r.label,
                    gridCoord: r.gridCoord,
                    parameterValues: r.parameterValues,
                    status: (r.status == .running) ? .queued : r.status,
                    summary: r.summary,
                    scalarTree: r.scalarTree,
                    isVisibleInPlots: r.isVisibleInPlots
                )
            }
        )

        exportStatus = "Exporting study folder..."
        Task.detached(priority: .userInitiated) { [weak self] in
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            do {
                let sCSV = SweepCSVFormatter.summaryCSV(parameterColumns: paramCols, rows: summaryRows, metrics: metrics)
                try sCSV.write(to: folder.appendingPathComponent("summary.csv"), atomically: true, encoding: .utf8)

                let cCSV = SweepCSVFormatter.curvesCSV(parameterColumns: paramCols, runs: curveRuns)
                try cCSV.write(to: folder.appendingPathComponent("curves.csv"), atomically: true, encoding: .utf8)

                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                enc.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "Inf", negativeInfinity: "-Inf", nan: "NaN")
                let docData = try enc.encode(doc)
                try docData.write(to: folder.appendingPathComponent("study.vcsweep"), options: .atomic)

                await MainActor.run { [weak self] in
                    self?.exportStatus = "Exported summary.csv, curves.csv, study.vcsweep to \(folder.lastPathComponent)"
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.exportStatus = "Folder export failed: \(error.localizedDescription)"
                }
            }
        }
    }
}
