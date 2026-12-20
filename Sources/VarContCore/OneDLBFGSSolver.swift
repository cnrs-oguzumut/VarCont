import Foundation
import Accelerate
import CAlglib

/// Load-stepping sweep schedule for 1D Quasi-Static L-BFGS solvers.
public enum OneDSweepDirection: String, CaseIterable, Identifiable, Sendable, Codable {
    case forward = "Forward"
    case reverse = "Reverse"
    case cyclic = "Cyclic (Hysteresis)"

    public var id: String { rawValue }
}

/// Configuration for 1D Preconditioned Quasi-Static L-BFGS solvers
/// (shared by Lagrangian/Eulerian C¹ Hermite elastic models and 1D Phase-Field Fracture).
public struct OneDLBFGSOptions: Sendable {
    public var backend: PhaseFieldLBFGSBackend
    public var preconditioner: PhaseFieldPreconditionerKind
    public var muStart: Double
    public var muEnd: Double
    public var sweepDirection: OneDSweepDirection
    public var nSteps: Int
    public var historyM: Int
    public var maxItersPerStep: Int
    public var gradTol: Double
    public var alConstraintTol: Double
    public var noiseAmplitude: Double
    public var noiseSeed: UInt64
    public var computeStability: Bool
    public var recordInnerHistory: Bool
    public var innerFrameStride: Int
    public var emitLiveInnerStates: Bool

    public init(
        backend: PhaseFieldLBFGSBackend = .wolfeMTM,
        preconditioner: PhaseFieldPreconditionerKind = .adaptiveBlockSPD,
        muStart: Double = 0.0,
        muEnd: Double = 1.0,
        sweepDirection: OneDSweepDirection = .forward,
        nSteps: Int = 60,
        historyM: Int = 15,
        maxItersPerStep: Int = 1500,
        gradTol: Double = 1e-7,
        alConstraintTol: Double = 1e-5,
        noiseAmplitude: Double = 1e-4,
        noiseSeed: UInt64 = 42,
        computeStability: Bool = true,
        recordInnerHistory: Bool = true,
        innerFrameStride: Int = 5,
        emitLiveInnerStates: Bool = false
    ) {
        self.backend = backend
        self.preconditioner = preconditioner
        self.muStart = muStart
        self.muEnd = muEnd
        self.sweepDirection = sweepDirection
        self.nSteps = max(2, min(5000, nSteps))
        self.historyM = max(3, min(40, historyM))
        self.maxItersPerStep = max(50, maxItersPerStep)
        self.gradTol = max(1e-11, gradTol)
        self.alConstraintTol = max(1e-7, alConstraintTol)
        self.noiseAmplitude = max(0.0, noiseAmplitude)
        self.noiseSeed = noiseSeed
        self.computeStability = computeStability
        self.recordInnerHistory = recordInnerHistory
        self.innerFrameStride = max(1, innerFrameStride)
        self.emitLiveInnerStates = emitLiveInnerStates
    }
}

/// Preconditioned Quasi-Static L-BFGS Solvers for 1D Variational Models:
/// 1. 1D Lagrangian & Eulerian `VariationalModel1D` (Banded Cholesky MTM + smooth Eulerian domain barrier).
/// 2. 1D `PhaseField1DModel` (2-Block or 3-Block SPD Cholesky MTM + Augmented Lagrangian irreversibility).
public enum OneDLBFGSSolver {

    private static func dot(_ a: [Double], _ b: [Double]) -> Double {
        var out = 0.0
        vDSP_dotprD(a, 1, b, 1, &out, vDSP_Length(min(a.count, b.count)))
        return out
    }

    public static func makeLoadSchedule(muStart: Double, muEnd: Double, nSteps: Int, sweep: OneDSweepDirection) -> [Double] {
        let s = max(2, nSteps)
        let lo = muStart
        let hi = muEnd
        switch sweep {
        case .forward:
            return (0...s).map { lo + (hi - lo) * Double($0) / Double(s) }
        case .reverse:
            return (0...s).map { hi + (lo - hi) * Double($0) / Double(s) }
        case .cyclic:
            let half = max(2, s / 2)
            var out: [Double] = []
            out.reserveCapacity(2 * half + 1)
            for i in 0...half {
                out.append(lo + (hi - lo) * Double(i) / Double(half))
            }
            for i in 1...half {
                out.append(hi + (lo - hi) * Double(i) / Double(half))
            }
            return out
        }
    }

    // MARK: - 1. 1D Elastic Preconditioned L-BFGS (Lagrangian & Eulerian)

    private static func buildElastic1DSPDPreconditioner(
        model: any VariationalModel1D,
        wRef: [Double],
        mu: Double,
        undamaged: Bool
    ) -> BandedCholeskyFactor {
        let mesh = model.mesh
        let nq = mesh.ne * HermiteMesh1D.nGauss
        let dFull = undamaged ? Array(repeating: 0.0, count: mesh.nDof) : mesh.toFull(wRef)

        if let lag = model as? LagrangianST21Model {
            let lam1Sq = max(1e-12, lag.lam1 * lag.lam1)
            let c2 = Array(repeating: lam1Sq, count: nq)
            let c0: [Double]? = lag.kFound > 0.0 ? Array(repeating: lag.kFound, count: nq) : nil
            let hom = lag.potential.evaluate(mu)
            let cFloor = max(0.05, hom.d2.isFinite ? 0.05 * abs(hom.d2) : 0.05)
            var c1 = Array(repeating: cFloor, count: nq)
            for e in 0..<mesh.ne {
                let d0 = dFull[2 * e], d1 = dFull[2 * e + 1], d2 = dFull[2 * e + 2], d3 = dFull[2 * e + 3]
                for q in 0..<HermiteMesh1D.nGauss {
                    let eq = e * HermiteMesh1D.nGauss + q
                    let b = eq * 4
                    let ws = undamaged ? 0.0 : (d0 * mesh.B1[b] + d1 * mesh.B1[b + 1] + d2 * mesh.B1[b + 2] + d3 * mesh.B1[b + 3])
                    let eps = mu + ws
                    let ev = lag.potential.evaluate(eps)
                    if ev.d2.isFinite {
                        c1[eq] = max(cFloor, ev.d2)
                    }
                }
            }
            let K = mesh.assembleBandedStiffness(c0: c0, c1: c1, c2: c2)
            return BandedCholeskyFactor(matrix: K)
        }

        if let eul = model as? EulerianAntiCrackModel {
            let safeMu = abs(mu) > 1e-6 ? mu : (mu >= 0.0 ? 1e-6 : -1e-6)
            let lam = max(1e-6, (eul.paramKind == .meanAntiStrainP) ? (1.0 / safeMu) : mu)
            let invLam = 1.0 / lam
            let invLam3 = invLam * invLam * invLam
            let c2Val = max(1e-12, eul.alpha * invLam3)
            let c2 = Array(repeating: c2Val, count: nq)
            let kLam2 = eul.kFound * lam * lam
            let c0: [Double]? = kLam2 > 0.0 ? Array(repeating: kLam2, count: nq) : nil
            let hom = eul.potential.evaluate(invLam)
            let cFloor = max(0.05 * invLam, hom.d2.isFinite ? 0.05 * abs(hom.d2) * invLam : 0.05 * invLam)
            var c1 = Array(repeating: cFloor, count: nq)
            for e in 0..<mesh.ne {
                let d0 = dFull[2 * e], d1 = dFull[2 * e + 1], d2 = dFull[2 * e + 2], d3 = dFull[2 * e + 3]
                for q in 0..<HermiteMesh1D.nGauss {
                    let eq = e * HermiteMesh1D.nGauss + q
                    let b = eq * 4
                    let ws = undamaged ? 0.0 : (d0 * mesh.B1[b] + d1 * mesh.B1[b + 1] + d2 * mesh.B1[b + 2] + d3 * mesh.B1[b + 3])
                    let eta = (1.0 + ws) * invLam
                    if eta > 1e-6 {
                        let ev = eul.potential.evaluate(eta)
                        if ev.d2.isFinite {
                            c1[eq] = max(cFloor, ev.d2 * invLam)
                        }
                    }
                }
            }
            let K = mesh.assembleBandedStiffness(c0: c0, c1: c1, c2: c2)
            return BandedCholeskyFactor(matrix: K)
        }

        // Generic VariationalModel1D fallback
        let c2 = Array(repeating: 1e-3, count: nq)
        let c1 = Array(repeating: 1.0, count: nq)
        let K = mesh.assembleBandedStiffness(c0: nil, c1: c1, c2: c2)
        return BandedCholeskyFactor(matrix: K)
    }

    private static func seedSymmetricPerturbation1D(
        mesh: HermiteMesh1D,
        amplitude: Double,
        seed: UInt64
    ) -> [Double] {
        guard amplitude > 0.0 else { return Array(repeating: 0.0, count: mesh.nFree) }
        var rng = seed ^ 0xA5A5_5A5A_1234_5678
        func nextVal() -> Double {
            rng &+= 0x9E37_79B9_7F4A_7C15
            var z = rng
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z = z ^ (z >> 31)
            return Double(z >> 11) * (2.0 / 9007199254740992.0) - 1.0
        }
        let nModes = 6
        var coeffs = (1...nModes).map { m in nextVal() / Double(m * m) }
        if abs(coeffs[0]) < 0.4 {
            coeffs[0] = (coeffs[0] >= 0.0) ? 0.4 : -0.4
        }
        var dFull = Array(repeating: 0.0, count: mesh.nDof)
        for a in 0...mesh.ne {
            let s = mesh.nodes[a]
            var w = 0.0
            var wp = 0.0
            for (idx, c) in coeffs.enumerated() {
                let mPi = Double(idx + 1) * .pi
                w += c * sin(mPi * s)
                wp += c * mPi * cos(mPi * s)
            }
            dFull[2 * a] = w
            dFull[2 * a + 1] = wp
        }
        var wFree = Array(repeating: 0.0, count: mesh.nFree)
        for k in 0..<mesh.nFree {
            wFree[k] = dFull[mesh.freeDofs[k]]
        }
        let nrm = mesh.normS(wFree)
        if nrm > 1e-14 {
            let scale = amplitude / nrm
            for k in 0..<wFree.count { wFree[k] *= scale }
        }
        return wFree
    }

    private final class Elastic1DWolfeContext {
        let model: any VariationalModel1D
        let mu: Double
        var precond: BandedCholeskyFactor
        let x0: [Double]
        var runFEvals: Int = 0
        var runIter: Int = 0
        var lastFeasZ: [Double]
        var lastFeasEnergy: Double
        var lastEvalZ: [Double] = []
        var lastEvalX: [Double] = []
        var lastEvalEnergy: Double = 0.0
        var lastEvalNormP: Double = 0.0
        let loadStep: Int
        let onInner: ((Int, Int, Int, Double, Double, [Double]) -> Void)?

        init(
            model: any VariationalModel1D,
            mu: Double,
            precond: BandedCholeskyFactor,
            x0: [Double],
            energy0: Double,
            loadStep: Int,
            onInner: ((Int, Int, Int, Double, Double, [Double]) -> Void)?
        ) {
            self.model = model
            self.mu = mu
            self.precond = precond
            self.x0 = x0
            self.lastFeasZ = [Double](repeating: 0.0, count: x0.count)
            self.lastFeasEnergy = energy0
            self.loadStep = loadStep
            self.onInner = onInner
        }
    }

    private static func minimizeElastic1D(
        model: any VariationalModel1D,
        wInit: [Double],
        mu: Double,
        options: OneDLBFGSOptions,
        precond: BandedCholeskyFactor,
        loadStep: Int,
        totalFEvalsSoFar: Int,
        onInner: ((Int, Int, Int, Double, Double, [Double]) -> Void)?
    ) -> (w: [Double], state: EvalState, precond: BandedCholeskyFactor, iters: Int, fevals: Int, normP: Double, refreshes: Int) {
        let n = model.mesh.nFree
        var wCur = wInit
        var curPrecond = precond
        var curState = model.evalState(wFree: wCur, mu: mu, needJac: false)
        var totalIters = 0
        var totalFEvals = 1
        var refreshes = 0
        var curNormP = Double.infinity
        if curState.valid {
            let gz = curPrecond.applyHalfInverse(curState.residual)
            curNormP = sqrt(max(0.0, dot(gz, gz)))
        }

        let effectiveBackend: PhaseFieldLBFGSBackend =
            (options.backend == .wolfeMTM && PhaseFieldLBFGSBackend.isWolfeBackendAvailable)
            ? .wolfeMTM : .nativeSwift

        let allowRefresh = options.preconditioner.allowsAdaptiveRefresh
        let maxRestarts = allowRefresh ? 3 : 0
        let budgetPerRun = max(25, options.maxItersPerStep / (maxRestarts + 1))

        if effectiveBackend == .wolfeMTM {
            let cCallback: vc_wolfe_fg_callback = { zPtr, nCount, outF, outG, shouldStop, rawCtx in
                guard let zPtr, let outF, let outG, let shouldStop, let rawCtx else { return }
                let ctx = Unmanaged<Elastic1DWolfeContext>.fromOpaque(rawCtx).takeUnretainedValue()
                let nInt = Int(nCount)
                var zArr = [Double](repeating: 0.0, count: nInt)
                for i in 0..<nInt { zArr[i] = zPtr[i] }
                let dx = ctx.precond.applyHalfInverseTranspose(zArr)
                var xArr = [Double](repeating: 0.0, count: nInt)
                vDSP_vaddD(ctx.x0, 1, dx, 1, &xArr, 1, vDSP_Length(nInt))

                let st = ctx.model.evalState(wFree: xArr, mu: ctx.mu, needJac: false)
                ctx.runFEvals += 1
                if !st.valid || !st.energy.isFinite {
                    // Smooth exterior barrier pulling Wolfe line search back toward lastFeasZ (critical for Eulerian eta > 0)
                    let penalty = 1e6
                    var distSq = 0.0
                    for i in 0..<nInt {
                        let d = zArr[i] - ctx.lastFeasZ[i]
                        distSq += d * d
                        outG[i] = penalty * d
                    }
                    outF.pointee = ctx.lastFeasEnergy + 1e5 + 0.5 * penalty * distSq
                    if Task.isCancelled { shouldStop.pointee = 1 }
                    return
                }

                let gz = ctx.precond.applyHalfInverse(st.residual)
                outF.pointee = st.energy
                for i in 0..<nInt { outG[i] = gz[i] }

                var normSq = 0.0
                vDSP_dotprD(gz, 1, gz, 1, &normSq, vDSP_Length(nInt))
                if st.energy <= ctx.lastFeasEnergy {
                    ctx.lastFeasZ = zArr
                    ctx.lastFeasEnergy = st.energy
                }
                ctx.lastEvalZ = zArr
                ctx.lastEvalX = xArr
                ctx.lastEvalEnergy = st.energy
                ctx.lastEvalNormP = sqrt(max(0.0, normSq))
                if Task.isCancelled { shouldStop.pointee = 1 }
            }

            let cStepCallback: vc_wolfe_step_callback = { zPtr, nCount, fVal, rawCtx in
                guard let zPtr, let rawCtx else { return }
                let ctx = Unmanaged<Elastic1DWolfeContext>.fromOpaque(rawCtx).takeUnretainedValue()
                guard let onInner = ctx.onInner else { return }
                let nInt = Int(nCount)
                let matched = (ctx.lastEvalZ.count == nInt && zip(0..<nInt, ctx.lastEvalZ).allSatisfy { zPtr[$0.0] == $0.1 })
                let xArr: [Double]
                let eVal: Double
                let gNorm: Double
                if matched {
                    xArr = ctx.lastEvalX
                    eVal = ctx.lastEvalEnergy
                    gNorm = ctx.lastEvalNormP
                } else {
                    var zArr = [Double](repeating: 0.0, count: nInt)
                    for i in 0..<nInt { zArr[i] = zPtr[i] }
                    let dx = ctx.precond.applyHalfInverseTranspose(zArr)
                    var tmp = [Double](repeating: 0.0, count: nInt)
                    vDSP_vaddD(ctx.x0, 1, dx, 1, &tmp, 1, vDSP_Length(nInt))
                    xArr = tmp
                    eVal = fVal
                    gNorm = .nan
                }
                let it = ctx.runIter
                ctx.runIter += 1
                onInner(ctx.loadStep, it, ctx.runFEvals, eVal, gNorm, xArr)
            }

            for run in 0...maxRestarts {
                if Task.isCancelled || !curState.valid { break }
                let ctx = Elastic1DWolfeContext(
                    model: model, mu: mu, precond: curPrecond, x0: wCur, energy0: curState.energy,
                    loadStep: loadStep, onInner: onInner
                )
                ctx.runFEvals = totalFEvalsSoFar + totalFEvals
                var zTrans = [Double](repeating: 0.0, count: n)
                var itOut: Int32 = 0, nfOut: Int32 = 0, termOut: Int32 = 0
                let opaque = Unmanaged.passUnretained(ctx).toOpaque()
                _ = vc_wolfe_minlbfgs(
                    Int32(n), &zTrans, Int32(options.historyM),
                    options.gradTol, 0.0, 0.0, Int32(budgetPerRun),
                    cCallback, onInner != nil ? cStepCallback : nil, opaque,
                    &itOut, &nfOut, &termOut
                )
                totalIters += Int(itOut)
                totalFEvals += Int(nfOut)
                let dx = curPrecond.applyHalfInverseTranspose(zTrans)
                var candidate = [Double](repeating: 0.0, count: n)
                vDSP_vaddD(wCur, 1, dx, 1, &candidate, 1, vDSP_Length(n))
                let stCand = model.evalState(wFree: candidate, mu: mu, needJac: false)
                totalFEvals += 1
                if stCand.valid && stCand.energy <= curState.energy + 1e-10 {
                    wCur = candidate
                    curState = stCand
                    let gz = curPrecond.applyHalfInverse(stCand.residual)
                    curNormP = sqrt(max(0.0, dot(gz, gz)))
                }
                if !allowRefresh || run >= maxRestarts || curNormP <= options.gradTol || Task.isCancelled {
                    break
                }
                curPrecond = buildElastic1DSPDPreconditioner(model: model, wRef: wCur, mu: mu, undamaged: false)
                refreshes += 1
            }
        }

        // Native Swift feasibility-preserving backtracking L-BFGS (used directly when selected, or as safety polish)
        if (effectiveBackend == .nativeSwift || curNormP > options.gradTol), curState.valid {
            var sHist: [[Double]] = []
            var yHist: [[Double]] = []
            var rhoHist: [Double] = []
            var g = curState.residual
            var gamma = 1.0
            for it in 0..<options.maxItersPerStep {
                if Task.isCancelled { break }
                let pg = curPrecond.applyHalfInverse(g)
                curNormP = sqrt(max(0.0, dot(pg, pg)))
                onInner?(loadStep, totalIters + it, totalFEvalsSoFar + totalFEvals, curState.energy, curNormP, wCur)
                if curNormP <= options.gradTol { break }

                var q = g
                let count = sHist.count
                var alpha = [Double](repeating: 0.0, count: count)
                for idx in stride(from: count - 1, through: 0, by: -1) {
                    alpha[idx] = rhoHist[idx] * dot(sHist[idx], q)
                    for i in 0..<n { q[i] -= alpha[idx] * yHist[idx][i] }
                }
                var r = curPrecond.solve(q)
                if gamma != 1.0 {
                    for i in 0..<n { r[i] *= gamma }
                }
                for idx in 0..<count {
                    let beta = rhoHist[idx] * dot(yHist[idx], r)
                    let diff = alpha[idx] - beta
                    for i in 0..<n { r[i] += diff * sHist[idx][i] }
                }
                var dir = [Double](repeating: 0.0, count: n)
                for i in 0..<n { dir[i] = -r[i] }
                var slope = dot(g, dir)
                if !slope.isFinite || slope >= 0.0 {
                    dir = curPrecond.solve(g)
                    for i in 0..<n { dir[i] = -dir[i] }
                    slope = dot(g, dir)
                    sHist.removeAll(); yHist.removeAll(); rhoHist.removeAll(); gamma = 1.0
                }

                var step = 1.0
                var accepted = false
                var wNext = wCur
                var stNext = curState
                for _ in 0..<45 {
                    for i in 0..<n { wNext[i] = wCur[i] + step * dir[i] }
                    let st = model.evalState(wFree: wNext, mu: mu, needJac: false)
                    totalFEvals += 1
                    if st.valid && st.energy <= curState.energy + 1e-4 * step * slope {
                        stNext = st
                        accepted = true
                        break
                    }
                    step *= 0.5
                }
                if !accepted {
                    if allowRefresh && refreshes < 3 {
                        curPrecond = buildElastic1DSPDPreconditioner(model: model, wRef: wCur, mu: mu, undamaged: false)
                        refreshes += 1
                        sHist.removeAll(); yHist.removeAll(); rhoHist.removeAll(); gamma = 1.0
                        continue
                    }
                    break
                }
                let sVec = zip(wNext, wCur).map(-)
                let yVec = zip(stNext.residual, g).map(-)
                let sy = dot(sVec, yVec)
                let yPy = dot(yVec, curPrecond.solve(yVec))
                if sy > 1e-14 * sqrt(max(1e-30, dot(sVec, sVec) * dot(yVec, yVec))) {
                    if sHist.count >= options.historyM {
                        sHist.removeFirst(); yHist.removeFirst(); rhoHist.removeFirst()
                    }
                    sHist.append(sVec); yHist.append(yVec); rhoHist.append(1.0 / sy)
                    if yPy > 1e-24 {
                        gamma = min(1e2, max(1e-4, sy / yPy))
                    }
                }
                wCur = wNext
                curState = stNext
                g = stNext.residual
                totalIters += 1
            }
        }

        return (wCur, curState, curPrecond, totalIters, totalFEvals, curNormP, refreshes)
    }

    public static func solveElastic1DQuasiStaticLBFGS(
        model: any VariationalModel1D,
        options: OneDLBFGSOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil,
        onLivePreview: (@Sendable (Branch, InnerIterationRecord?, InnerMinimizationFrame?) -> Void)? = nil,
        shouldCancel: (@Sendable () -> Bool)? = nil
    ) -> (tree: BifurcationTree, stats: PhaseFieldLBFGSStats) {
        let t0 = Date()
        var tree = BifurcationTree()
        let schedule = makeLoadSchedule(
            muStart: options.muStart, muEnd: options.muEnd, nSteps: options.nSteps, sweep: options.sweepDirection
        )

        if model.hasTrivialBranch, let lo = schedule.min(), let hi = schedule.max(), hi > lo {
            let nTriv = 80
            for i in 0..<nTriv {
                let mu = lo + (hi - lo) * Double(i) / Double(max(1, nTriv - 1))
                let wH = model.homogeneousState(mu: mu)
                let stH = model.evalState(wFree: wH, mu: mu, needJac: false)
                if stH.valid {
                    tree.trivialSamples.append(BranchPoint(
                        mu: mu, w: wH, energy: stH.energy, force: stH.force, ampS: 0.0,
                        kappaRaw: .nan, kappaH1: .nan, nNeg: -1, tMu: 1.0, isFold: false,
                        lowestEigs: [], extra: stH.extra
                    ))
                }
            }
        }

        let sweepTag = options.sweepDirection.rawValue
        let modeTag = "L-BFGS (\(options.backend == .wolfeMTM ? "Wolfe MTM" : "Native"), \(sweepTag))"
        var branch = Branch(label: "\(model.formulation == .eulerian ? "Eulerian" : "Lagrangian") \(modeTag)", depth: 1, modeN: 1, sign: 1, muStart: schedule.first ?? options.muStart)

        var wCur = model.homogeneousState(mu: schedule.first ?? options.muStart)
        var precond = buildElastic1DSPDPreconditioner(
            model: model, wRef: wCur, mu: schedule.first ?? options.muStart, undamaged: true
        )
        var totalIters = 0
        var totalFEvals = 0
        var totalRefreshes = 1
        var records: [InnerIterationRecord] = []
        var frames: [InnerMinimizationFrame] = []

        for (stepIdx, muCur) in schedule.enumerated() {
            if Task.isCancelled || (shouldCancel?() == true) {
                branch.stopReason = "cancelled"
                break
            }

            let frac = Double(stepIdx) / Double(max(1, schedule.count - 1))
            onProgress?(ExplorationProgress(
                fraction: 0.05 + 0.90 * frac,
                statusText: String(format: "1D L-BFGS step %d/%d (%@ = %.4f)...", stepIdx + 1, schedule.count, model.parameterLabel, muCur),
                branchesFound: 1,
                secondaryBPsFound: 0
            ))

            // Ensure warm-start wCur is valid at the new load muCur (critical for Eulerian eta > 0 on cyclic sweeps)
            if !model.evalState(wFree: wCur, mu: muCur, needJac: false).valid {
                let wHom = model.homogeneousState(mu: muCur)
                var recovered = wHom
                for fracBack in [0.5, 0.25, 0.125, 0.0625, 0.0] {
                    let cand = zip(wHom, wCur).map { $0 + fracBack * ($1 - $0) }
                    if model.evalState(wFree: cand, mu: muCur, needJac: false).valid {
                        recovered = cand
                        break
                    }
                }
                wCur = recovered
            }

            if options.preconditioner.allowsAdaptiveRefresh || model is EulerianAntiCrackModel {
                precond = buildElastic1DSPDPreconditioner(model: model, wRef: wCur, mu: muCur, undamaged: false)
                totalRefreshes += 1
            }

            let kickThreshold = max(1e-4, 0.25 * options.noiseAmplitude)
            if options.noiseAmplitude > 0.0 && model.normS(wCur) < kickThreshold {
                let kick = seedSymmetricPerturbation1D(
                    mesh: model.mesh, amplitude: options.noiseAmplitude, seed: options.noiseSeed &+ UInt64(stepIdx)
                )
                let wBase = model.homogeneousState(mu: muCur)
                let wTest = zip(wBase, kick).map(+)
                if model.evalState(wFree: wTest, mu: muCur, needJac: false).valid {
                    wCur = wTest
                }
            }

            let collectInner = options.recordInnerHistory || onLivePreview != nil
            let innerCB: ((Int, Int, Int, Double, Double, [Double]) -> Void)? = collectInner ? { sIdx, iterIdx, fEvalCount, eVal, gNorm, xArr in
                if options.recordInnerHistory || onLivePreview != nil {
                    let amp = model.normS(xArr)
                    let rec = InnerIterationRecord(
                        id: records.count, loadStep: sIdx, mu: muCur, outerPass: 0,
                        innerIter: iterIdx, cumulIter: totalIters + iterIdx, funcEvals: fEvalCount,
                        energy: eVal, alEnergy: eVal, gradNorm: gNorm.isFinite ? gNorm : 0.0,
                        maxViolation: 0.0, gammaAL: 0.0, maxAlpha: amp, meanAlpha: amp
                    )
                    if options.recordInnerHistory { records.append(rec) }
                    var optFrame: InnerMinimizationFrame? = nil
                    if iterIdx % options.innerFrameStride == 0 {
                        let fr = InnerMinimizationFrame(
                            id: frames.count, loadStep: sIdx, mu: muCur, outerPass: 0,
                            innerIter: iterIdx, cumulIter: totalIters + iterIdx,
                            energy: eVal, gradNorm: gNorm.isFinite ? gNorm : 0.0,
                            maxViolation: 0.0, maxAlpha: amp, meanAlpha: amp, zFree: xArr
                        )
                        if options.recordInnerHistory { frames.append(fr) }
                        optFrame = fr
                    }
                    if let onLivePreview, (iterIdx % options.innerFrameStride == 0 || iterIdx == 0) {
                        onLivePreview(branch, rec, optFrame)
                    }
                }
            } : nil

            let sol = minimizeElastic1D(
                model: model, wInit: wCur, mu: muCur, options: options, precond: precond,
                loadStep: stepIdx, totalFEvalsSoFar: totalFEvals, onInner: innerCB
            )
            wCur = sol.w
            precond = sol.precond
            totalIters += sol.iters
            totalFEvals += sol.fevals
            totalRefreshes += sol.refreshes

            let stFinal = model.evalState(wFree: wCur, mu: muCur, needJac: options.computeStability)
            if stFinal.valid {
                let ampS = model.normS(wCur)
                var kappaRaw = Double.nan
                var kappaH1 = Double.nan
                var nNeg = -1
                var lowest: [Double] = []
                if options.computeStability, case .banded(let kMat) = stFinal.stiffness {
                    let (evals, _) = AccelerateLA.smallestEigenpairs(kMat, k: 4, computeVectors: false)
                    lowest = evals
                    if let l0 = evals.first { kappaRaw = l0 }
                    nNeg = AccelerateLA.countNegativeEigenvalues(kMat) ?? -1
                    if case .banded(let sMat) = model.metricMatrix {
                        kappaH1 = AccelerateLA.smallestGeneralizedEigenvalue(kMat, metric: sMat)
                    }
                }
                let bp = BranchPoint(
                    mu: muCur, w: wCur, energy: stFinal.energy, force: stFinal.force, ampS: ampS,
                    kappaRaw: kappaRaw, kappaH1: kappaH1, nNeg: nNeg,
                    tMu: (options.sweepDirection == .reverse || (options.sweepDirection == .cyclic && stepIdx > schedule.count / 2)) ? -1.0 : 1.0,
                    isFold: false, lowestEigs: lowest, extra: stFinal.extra
                )
                branch.points.append(bp)
                onLivePreview?(branch, nil, nil)
            }
        }

        if branch.stopReason.isEmpty { branch.stopReason = "completed" }
        tree.branches.append(branch)
        let elapsed = Date().timeIntervalSince(t0)
        tree.elapsedSeconds = elapsed
        let stats = PhaseFieldLBFGSStats(
            totalLoadSteps: max(0, branch.points.count - 1),
            totalLBFGSIters: totalIters,
            totalFunctionEvals: totalFEvals,
            preconditionerRefreshes: totalRefreshes,
            maxConstraintViolation: 0.0,
            elapsedSeconds: elapsed,
            innerRecords: records,
            innerFrames: frames
        )
        return (tree, stats)
    }

    // MARK: - 2. 1D Phase-Field Fracture Preconditioned L-BFGS (2-DOF & 3-DOF Bilayer)

    private final class Block1DSPDPreconditioner {
        let model: PhaseField1DModel
        var kUf: SPDBlockFactor
        var kUs: SPDBlockFactor?
        var hA: SPDBlockFactor
        var refreshCount: Int = 1

        init(
            model: PhaseField1DModel,
            zRef: [Double],
            muRef: Double,
            undamaged: Bool,
            alphaDiagExtra: [Double]? = nil,
            subPlasticHistory: PlasticHistory1D? = nil,
            intSlipHistory: InterfaceSlipHistory1D? = nil
        ) {
            self.model = model
            let (ku, ks, ha) = model.assembleBlockSPDPreconditioner(
                zFree: zRef, mu: muRef, undamaged: undamaged, alphaDiagExtra: alphaDiagExtra,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
            )
            self.kUf = ku
            self.kUs = ks
            self.hA = ha
        }

        func refresh(
            zRef: [Double],
            muRef: Double,
            alphaDiagExtra: [Double]? = nil,
            subPlasticHistory: PlasticHistory1D? = nil,
            intSlipHistory: InterfaceSlipHistory1D? = nil
        ) {
            let (ku, ks, ha) = model.assembleBlockSPDPreconditioner(
                zFree: zRef, mu: muRef, undamaged: false, alphaDiagExtra: alphaDiagExtra,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
            )
            self.kUf = ku
            self.kUs = ks
            self.hA = ha
            self.refreshCount += 1
        }

        private func mapBlocks(_ v: [Double], _ fn: (SPDBlockFactor, [Double]) -> [Double]) -> [Double] {
            let fm = model.mesh
            let nUf = fm.nFreeU
            let nA = fm.nFreeAlpha
            let nF = model.nFilmDOFs
            var bUf = [Double](repeating: 0.0, count: nUf)
            for iu in 0..<nUf { bUf[iu] = v[fm.uSubToCoupled[iu]] }
            var bA = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA { bA[nd] = v[fm.alphaNodeToCoupled[nd]] }

            let yUf = fn(kUf, bUf)
            let yA = fn(hA, bA)

            var out = [Double](repeating: 0.0, count: model.nFreeDOFs)
            for iu in 0..<nUf { out[fm.uSubToCoupled[iu]] = yUf[iu] }
            for nd in 0..<nA { out[fm.alphaNodeToCoupled[nd]] = yA[nd] }

            if let ks = kUs, model.isDeformableSubstrate, let sm = model.subMesh {
                let nUs = sm.nFreeU
                var bUs = [Double](repeating: 0.0, count: nUs)
                for i in 0..<nUs { bUs[i] = v[nF + i] }
                let yUs = fn(ks, bUs)
                for i in 0..<nUs { out[nF + i] = yUs[i] }
            }
            return out
        }

        func solve(_ b: [Double]) -> [Double] { mapBlocks(b) { $0.solve($1) } }
        func applyHalfInverse(_ g: [Double]) -> [Double] { mapBlocks(g) { $0.applyHalfInverse($1) } }
        func applyHalfInverseTranspose(_ z: [Double]) -> [Double] { mapBlocks(z) { $0.applyHalfInverseTranspose($1) } }
    }

    private static func evalAL1D(
        model: PhaseField1DModel,
        z: [Double],
        mu: Double,
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        gamma: Double,
        subHistory: PlasticHistory1D?,
        intHistory: InterfaceSlipHistory1D?
    ) -> (valid: Bool, alEnergy: Double, grad: [Double], baseEval: PhaseField1DModel.GradientEval1D) {
        let base = model.evalEnergyAndGradient(zFree: z, mu: mu, subPlasticHistory: subHistory, intSlipHistory: intHistory)
        guard base.valid else { return (false, .nan, [], base) }
        var grad = base.gradient
        var alVal = base.energy
        let fm = model.mesh
        let invGamma = 1.0 / gamma
        for nd in 0..<fm.nNodes {
            let da = fm.alphaNodeToCoupled[nd]
            let a = z[da]
            let wNd = fm.nodalWeights[nd]
            let lo = alphaLower[nd]
            let vLo = lo - a
            let effLo = lamLo[nd] + gamma * vLo
            if effLo > 0.0 {
                alVal += wNd * 0.5 * invGamma * (effLo * effLo - lamLo[nd] * lamLo[nd])
                grad[da] -= wNd * effLo
            } else {
                alVal -= wNd * 0.5 * invGamma * (lamLo[nd] * lamLo[nd])
            }
            let vHi = a - 1.0
            let effHi = lamHi[nd] + gamma * vHi
            if effHi > 0.0 {
                alVal += wNd * 0.5 * invGamma * (effHi * effHi - lamHi[nd] * lamHi[nd])
                grad[da] += wNd * effHi
            } else {
                alVal -= wNd * 0.5 * invGamma * (lamHi[nd] * lamHi[nd])
            }
        }
        return (true, alVal, grad, base)
    }

    private static func alDiagWeights1D(
        model: PhaseField1DModel,
        z: [Double],
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        gamma: Double
    ) -> [Double] {
        let fm = model.mesh
        var w = [Double](repeating: 0.0, count: fm.nNodes)
        for nd in 0..<fm.nNodes {
            let a = z[fm.alphaNodeToCoupled[nd]]
            if lamLo[nd] + gamma * (alphaLower[nd] - a) > 0.0 || lamHi[nd] + gamma * (a - 1.0) > 0.0 {
                w[nd] = fm.nodalWeights[nd] * gamma
            }
        }
        return w
    }

    private static func constraintViolation1D(model: PhaseField1DModel, z: [Double], alphaLower: [Double]) -> Double {
        var maxV = 0.0
        for nd in 0..<model.mesh.nNodes {
            let a = z[model.mesh.alphaNodeToCoupled[nd]]
            maxV = max(maxV, max(alphaLower[nd] - a, a - 1.0))
        }
        return maxV
    }

    private final class PF1DWolfeContext {
        let model: PhaseField1DModel
        let mu: Double
        let alphaLower: [Double]
        let lamLo: [Double]
        let lamHi: [Double]
        let gammaAL: Double
        var precond: Block1DSPDPreconditioner
        let subHistory: PlasticHistory1D?
        let intHistory: InterfaceSlipHistory1D?
        let x0: [Double]
        var runFEvals: Int = 0
        var runIter: Int = 0
        var lastEvalZ: [Double] = []
        var lastEvalX: [Double] = []
        var lastEvalEnergy: Double = 0.0
        var lastEvalAlEnergy: Double = 0.0
        var lastEvalNormP: Double = 0.0
        let loadStep: Int
        let outerPass: Int
        let onInner: ((Int, Int, Int, Int, Double, Double, Double, [Double]) -> Void)?

        init(
            model: PhaseField1DModel, mu: Double, alphaLower: [Double], lamLo: [Double], lamHi: [Double],
            gammaAL: Double, precond: Block1DSPDPreconditioner, subHistory: PlasticHistory1D?, intHistory: InterfaceSlipHistory1D?,
            x0: [Double], loadStep: Int, outerPass: Int,
            onInner: ((Int, Int, Int, Int, Double, Double, Double, [Double]) -> Void)?
        ) {
            self.model = model
            self.mu = mu
            self.alphaLower = alphaLower
            self.lamLo = lamLo
            self.lamHi = lamHi
            self.gammaAL = gammaAL
            self.precond = precond
            self.subHistory = subHistory
            self.intHistory = intHistory
            self.x0 = x0
            self.loadStep = loadStep
            self.outerPass = outerPass
            self.onInner = onInner
        }
    }

    public static func solvePhaseField1DQuasiStaticLBFGS(
        model: PhaseField1DModel,
        options: OneDLBFGSOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil,
        onLivePreview: (@Sendable (Branch, InnerIterationRecord?, InnerMinimizationFrame?) -> Void)? = nil,
        shouldCancel: (@Sendable () -> Bool)? = nil
    ) -> (tree: BifurcationTree, stats: PhaseFieldLBFGSStats) {
        let t0 = Date()
        var tree = BifurcationTree()
        let schedule = makeLoadSchedule(
            muStart: options.muStart, muEnd: options.muEnd, nSteps: options.nSteps, sweep: options.sweepDirection
        )

        if model.hasTrivialBranch, let lo = schedule.min(), let hi = schedule.max(), hi > lo {
            let nTriv = 80
            for i in 0..<nTriv {
                let mu = lo + (hi - lo) * Double(i) / Double(max(1, nTriv - 1))
                let zH = model.homogeneousState(mu: mu)
                let evH = model.evalState(wFree: zH, mu: mu, needJac: false)
                if evH.valid {
                    tree.trivialSamples.append(BranchPoint(
                        mu: mu, w: zH, energy: evH.energy, force: evH.force, ampS: 0.0,
                        kappaRaw: .nan, kappaH1: .nan, nNeg: -1, tMu: 1.0, isFold: false,
                        lowestEigs: [], extra: evH.extra
                    ))
                }
            }
        }

        let subTag: String = {
            switch model.substrateMode {
            case .none: return "Free"
            case .stiffWinkler: return "Stiff (\(model.interfacePlasticity.rawValue))"
            case .deformableContinuum: return "Bilayer (\(model.substrate.law.rawValue))"
            }
        }()
        let pfTag = model.damageLaw.isStandardQuadraticAT1OrAT2
            ? ((model.pfKind == .at1) ? "AT1" : "AT2")
            : model.damageLaw.shortBadge
        var branch = Branch(
            label: "1D \(pfTag) \(subTag) L-BFGS",
            depth: 1, modeN: 1, sign: 1, muStart: schedule.first ?? options.muStart
        )

        var alphaLower = model.initialDamageLowerBound()
        var zCur = model.homogeneousState(mu: schedule.first ?? options.muStart)
        let fm = model.mesh
        for nd in 0..<fm.nNodes {
            let da = fm.alphaNodeToCoupled[nd]
            zCur[da] = max(alphaLower[nd], zCur[da])
        }
        if options.noiseAmplitude > 0.0 && model.notchKind == .none && !model.hasHeterogeneousGc {
            var rng = options.noiseSeed ^ 0x51A9_2026_1205_9999
            for nd in 0..<fm.nNodes {
                rng &+= 0x9E37_79B9_7F4A_7C15
                var rz = rng
                rz = (rz ^ (rz >> 30)) &* 0xBF58_476D_1CE4_E5B9
                let u01 = Double(rz >> 11) * (1.0 / 9007199254740992.0)
                let da = fm.alphaNodeToCoupled[nd]
                zCur[da] = max(alphaLower[nd], min(0.99, zCur[da] + options.noiseAmplitude * u01))
            }
        }

        var subHistory: PlasticHistory1D? = model.usesSubstratePlasticHistory ? model.makeZeroSubstratePlasticHistory() : nil
        var intHistory: InterfaceSlipHistory1D? = model.usesInterfaceSlipHistory ? model.makeZeroInterfaceSlipHistory() : nil

        let precond = Block1DSPDPreconditioner(
            model: model, zRef: zCur, muRef: schedule.first ?? options.muStart, undamaged: true,
            subPlasticHistory: subHistory, intSlipHistory: intHistory
        )

        var totalIters = 0
        var totalFEvals = 0
        var worstViol = 0.0
        var records: [InnerIterationRecord] = []
        var frames: [InnerMinimizationFrame] = []

        let allowRefresh = options.preconditioner.allowsAdaptiveRefresh
        let effectiveBackend: PhaseFieldLBFGSBackend =
            (options.backend == .wolfeMTM && PhaseFieldLBFGSBackend.isWolfeBackendAvailable)
            ? .wolfeMTM : .nativeSwift
        let maxALPasses = model.irreversible ? 6 : 4
        let gammaBase = max(25.0 * model.youngE, model.gc / max(1e-4, model.ell))

        for (stepIdx, muCur) in schedule.enumerated() {
            if Task.isCancelled || (shouldCancel?() == true) {
                branch.stopReason = "cancelled"
                break
            }

            if options.noiseAmplitude > 0.0 && model.notchKind == .none && !model.hasHeterogeneousGc {
                var aMin = Double.infinity
                var aMax = -Double.infinity
                for nd in 0..<fm.nNodes {
                    let av = zCur[fm.alphaNodeToCoupled[nd]]
                    if av < aMin { aMin = av }
                    if av > aMax { aMax = av }
                }
                if (aMax - aMin) < max(1e-5, 0.05 * options.noiseAmplitude) {
                    for nd in 0..<fm.nNodes {
                        let xRel = fm.nodes[nd] / fm.lengthL
                        let kick = options.noiseAmplitude * 0.5 * (1.0 - cos(2.0 * .pi * xRel))
                        let da = fm.alphaNodeToCoupled[nd]
                        zCur[da] = max(alphaLower[nd], min(0.99, zCur[da] + kick))
                    }
                }
            }

            let preSubHist = subHistory
            let preIntHist = intHistory
            var lamLo = [Double](repeating: 0.0, count: fm.nNodes)
            var lamHi = [Double](repeating: 0.0, count: fm.nNodes)
            var gammaAL = gammaBase
            var lastBase = model.evalEnergyAndGradient(zFree: zCur, mu: muCur, subPlasticHistory: preSubHist, intSlipHistory: preIntHist)

            _ = lastBase
            onProgress?(ExplorationProgress(
                fraction: 0.05 + 0.90 * Double(stepIdx) / Double(max(1, schedule.count - 1)),
                statusText: String(format: "1D Fracture step %d/%d (ε̄ = %.4f)...", stepIdx + 1, schedule.count, muCur),
                branchesFound: 1,
                secondaryBPsFound: 0
            ))

            if allowRefresh {
                let alD = alDiagWeights1D(model: model, z: zCur, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL)
                precond.refresh(zRef: zCur, muRef: muCur, alphaDiagExtra: alD, subPlasticHistory: preSubHist, intSlipHistory: preIntHist)
            }

            for pass in 0..<maxALPasses {
                if Task.isCancelled { break }
                let tolPass = (pass == 0) ? max(1e-5, 10.0 * options.gradTol) : options.gradTol
                let collectInner = options.recordInnerHistory || onLivePreview != nil

                func meanDamage1D(_ arr: [Double]) -> Double {
                    var sum = 0.0
                    for nd in 0..<fm.nNodes {
                        sum += fm.nodalWeights[nd] * arr[fm.alphaNodeToCoupled[nd]]
                    }
                    return sum
                }

                var wolfeNormAfter = Double.infinity
                if effectiveBackend == .wolfeMTM {
                    let evBefore = evalAL1D(model: model, z: zCur, mu: muCur, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL, subHistory: preSubHist, intHistory: preIntHist)
                    guard evBefore.valid else { break }
                    let cCallback: vc_wolfe_fg_callback = { zPtr, nCount, outF, outG, shouldStop, rawCtx in
                        guard let zPtr, let outF, let outG, let shouldStop, let rawCtx else { return }
                        let ctx = Unmanaged<PF1DWolfeContext>.fromOpaque(rawCtx).takeUnretainedValue()
                        let nInt = Int(nCount)
                        var zArr = [Double](repeating: 0.0, count: nInt)
                        for i in 0..<nInt { zArr[i] = zPtr[i] }
                        let dx = ctx.precond.applyHalfInverseTranspose(zArr)
                        var xArr = [Double](repeating: 0.0, count: nInt)
                        vDSP_vaddD(ctx.x0, 1, dx, 1, &xArr, 1, vDSP_Length(nInt))
                        let ev = OneDLBFGSSolver.evalAL1D(
                            model: ctx.model, z: xArr, mu: ctx.mu,
                            alphaLower: ctx.alphaLower, lamLo: ctx.lamLo, lamHi: ctx.lamHi, gamma: ctx.gammaAL,
                            subHistory: ctx.subHistory, intHistory: ctx.intHistory
                        )
                        ctx.runFEvals += 1
                        guard ev.valid else {
                            outF.pointee = 1e30
                            for i in 0..<nInt { outG[i] = 0.0 }
                            shouldStop.pointee = 1
                            return
                        }
                        let gz = ctx.precond.applyHalfInverse(ev.grad)
                        outF.pointee = ev.alEnergy
                        for i in 0..<nInt { outG[i] = gz[i] }
                        var normSq = 0.0
                        vDSP_dotprD(gz, 1, gz, 1, &normSq, vDSP_Length(nInt))
                        ctx.lastEvalZ = zArr
                        ctx.lastEvalX = xArr
                        ctx.lastEvalEnergy = ev.baseEval.energy
                        ctx.lastEvalAlEnergy = ev.alEnergy
                        ctx.lastEvalNormP = sqrt(max(0.0, normSq))
                        if Task.isCancelled { shouldStop.pointee = 1 }
                    }

                    let cStepCallback: vc_wolfe_step_callback = { zPtr, nCount, fVal, rawCtx in
                        guard let zPtr, let rawCtx else { return }
                        let ctx = Unmanaged<PF1DWolfeContext>.fromOpaque(rawCtx).takeUnretainedValue()
                        guard let onInner = ctx.onInner else { return }
                        let nInt = Int(nCount)
                        let matched = (ctx.lastEvalZ.count == nInt && zip(0..<nInt, ctx.lastEvalZ).allSatisfy { zPtr[$0.0] == $0.1 })
                        let xArr: [Double]
                        let eVal: Double
                        let alVal: Double
                        let gNorm: Double
                        if matched {
                            xArr = ctx.lastEvalX
                            eVal = ctx.lastEvalEnergy
                            alVal = ctx.lastEvalAlEnergy
                            gNorm = ctx.lastEvalNormP
                        } else {
                            var zArr = [Double](repeating: 0.0, count: nInt)
                            for i in 0..<nInt { zArr[i] = zPtr[i] }
                            let dx = ctx.precond.applyHalfInverseTranspose(zArr)
                            var tmp = [Double](repeating: 0.0, count: nInt)
                            vDSP_vaddD(ctx.x0, 1, dx, 1, &tmp, 1, vDSP_Length(nInt))
                            xArr = tmp
                            eVal = fVal; alVal = fVal; gNorm = .nan
                        }
                        let it = ctx.runIter
                        ctx.runIter += 1
                        onInner(ctx.loadStep, ctx.outerPass, it, ctx.runFEvals, eVal, alVal, gNorm, xArr)
                    }

                    let innerCB: ((Int, Int, Int, Int, Double, Double, Double, [Double]) -> Void)? = collectInner ? { sIdx, pIdx, itIdx, fev, eVal, alVal, gN, xArr in
                        let maxA = (0..<fm.nNodes).reduce(0.0) { max($0, xArr[fm.alphaNodeToCoupled[$1]]) }
                        let meanA = meanDamage1D(xArr)
                        let viol = constraintViolation1D(model: model, z: xArr, alphaLower: alphaLower)
                        let rec = InnerIterationRecord(
                            id: records.count, loadStep: sIdx, mu: muCur, outerPass: pIdx,
                            innerIter: itIdx, cumulIter: totalIters + itIdx, funcEvals: fev,
                            energy: eVal, alEnergy: alVal, gradNorm: gN.isFinite ? gN : 0.0,
                            maxViolation: viol, gammaAL: gammaAL, maxAlpha: maxA, meanAlpha: meanA
                        )
                        if options.recordInnerHistory { records.append(rec) }
                        var optFr: InnerMinimizationFrame? = nil
                        if itIdx % options.innerFrameStride == 0 {
                            let pl = model.nodalPlasticFields(zFree: xArr, mu: muCur, subHistory: preSubHist, intHistory: preIntHist)
                            let fr = InnerMinimizationFrame(
                                id: frames.count, loadStep: sIdx, mu: muCur, outerPass: pIdx,
                                innerIter: itIdx, cumulIter: totalIters + itIdx, energy: eVal,
                                gradNorm: gN.isFinite ? gN : 0.0, maxViolation: viol,
                                maxAlpha: maxA, meanAlpha: meanA, zFree: xArr,
                                substrateSlip: pl.slip, substratePlasticStrain: pl.subPlastic
                            )
                            if options.recordInnerHistory { frames.append(fr) }
                            optFr = fr
                        }
                        if let onLivePreview, (itIdx % options.innerFrameStride == 0 || itIdx == 0) {
                            onLivePreview(branch, rec, optFr)
                        }
                    } : nil

                    let ctx = PF1DWolfeContext(
                        model: model, mu: muCur, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi,
                        gammaAL: gammaAL, precond: precond, subHistory: preSubHist, intHistory: preIntHist,
                        x0: zCur, loadStep: stepIdx, outerPass: pass, onInner: innerCB
                    )
                    ctx.runFEvals = totalFEvals
                    var zTrans = [Double](repeating: 0.0, count: model.nFreeDOFs)
                    var itOut: Int32 = 0, nfOut: Int32 = 0, termOut: Int32 = 0
                    let opaque = Unmanaged.passUnretained(ctx).toOpaque()
                    _ = vc_wolfe_minlbfgs(
                        Int32(model.nFreeDOFs), &zTrans, Int32(options.historyM),
                        tolPass, 0.0, 0.0, Int32(options.maxItersPerStep),
                        cCallback, innerCB != nil ? cStepCallback : nil, opaque,
                        &itOut, &nfOut, &termOut
                    )
                    totalIters += Int(itOut)
                    totalFEvals += Int(nfOut)
                    let dx = precond.applyHalfInverseTranspose(zTrans)
                    var zCand = [Double](repeating: 0.0, count: model.nFreeDOFs)
                    vDSP_vaddD(zCur, 1, dx, 1, &zCand, 1, vDSP_Length(model.nFreeDOFs))
                    if zCand.allSatisfy(\.isFinite) {
                        let evCand = evalAL1D(model: model, z: zCand, mu: muCur, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL, subHistory: preSubHist, intHistory: preIntHist)
                        totalFEvals += 1
                        if evCand.valid && evCand.alEnergy <= evBefore.alEnergy + 1e-10 {
                            zCur = zCand
                            let pgCand = precond.applyHalfInverse(evCand.grad)
                            wolfeNormAfter = sqrt(max(0.0, dot(pgCand, pgCand)))
                        }
                    }
                }
                if effectiveBackend == .nativeSwift || wolfeNormAfter > tolPass {
                    // Native preconditioned L-BFGS (used directly when selected, or as safety polish if Wolfe stalled)
                    let n = model.nFreeDOFs
                    let maxNativeIters = (effectiveBackend == .nativeSwift) ? options.maxItersPerStep : 80
                    var sHist: [[Double]] = []
                    var yHist: [[Double]] = []
                    var rhoHist: [Double] = []
                    var gamma = 1.0
                    var ev = evalAL1D(model: model, z: zCur, mu: muCur, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL, subHistory: preSubHist, intHistory: preIntHist)
                    for it in 0..<maxNativeIters {
                        if Task.isCancelled || !ev.valid { break }
                        let pg = precond.applyHalfInverse(ev.grad)
                        let gNorm = sqrt(max(0.0, dot(pg, pg)))
                        if gNorm <= tolPass { break }
                        var q = ev.grad
                        var alpha = [Double](repeating: 0.0, count: sHist.count)
                        for idx in stride(from: sHist.count - 1, through: 0, by: -1) {
                            alpha[idx] = rhoHist[idx] * dot(sHist[idx], q)
                            for i in 0..<n { q[i] -= alpha[idx] * yHist[idx][i] }
                        }
                        var r = precond.solve(q)
                        if gamma != 1.0 { for i in 0..<n { r[i] *= gamma } }
                        for idx in 0..<sHist.count {
                            let beta = rhoHist[idx] * dot(yHist[idx], r)
                            let d = alpha[idx] - beta
                            for i in 0..<n { r[i] += d * sHist[idx][i] }
                        }
                        var dir = r.map { -$0 }
                        var slope = dot(ev.grad, dir)
                        if !slope.isFinite || slope >= 0.0 {
                            dir = precond.solve(ev.grad).map { -$0 }
                            slope = dot(ev.grad, dir)
                            sHist.removeAll(); yHist.removeAll(); rhoHist.removeAll(); gamma = 1.0
                        }
                        var step = 1.0
                        var zNext = zCur
                        var evNext = ev
                        var ok = false
                        for _ in 0..<40 {
                            for i in 0..<n { zNext[i] = zCur[i] + step * dir[i] }
                            let cand = evalAL1D(model: model, z: zNext, mu: muCur, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL, subHistory: preSubHist, intHistory: preIntHist)
                            totalFEvals += 1
                            if cand.valid && cand.alEnergy <= ev.alEnergy + 1e-4 * step * slope {
                                evNext = cand; ok = true; break
                            }
                            step *= 0.5
                        }
                        if !ok { break }
                        let sV = zip(zNext, zCur).map(-)
                        let yV = zip(evNext.grad, ev.grad).map(-)
                        let sy = dot(sV, yV)
                        if sy > 1e-14 * sqrt(max(1e-30, dot(sV, sV) * dot(yV, yV))) {
                            if sHist.count >= options.historyM { sHist.removeFirst(); yHist.removeFirst(); rhoHist.removeFirst() }
                            sHist.append(sV); yHist.append(yV); rhoHist.append(1.0 / sy)
                            let yPy = dot(yV, precond.solve(yV))
                            if yPy > 1e-24 { gamma = min(1e2, max(1e-4, sy / yPy)) }
                        }
                        zCur = zNext; ev = evNext; totalIters += 1
                        if collectInner && (it % options.innerFrameStride == 0 || it == 0) {
                            let maxA = (0..<fm.nNodes).reduce(0.0) { max($0, zCur[fm.alphaNodeToCoupled[$1]]) }
                            let meanA = meanDamage1D(zCur)
                            let viol = constraintViolation1D(model: model, z: zCur, alphaLower: alphaLower)
                            let rec = InnerIterationRecord(
                                id: records.count, loadStep: stepIdx, mu: muCur, outerPass: pass,
                                innerIter: it, cumulIter: totalIters, funcEvals: totalFEvals,
                                energy: ev.baseEval.energy, alEnergy: ev.alEnergy, gradNorm: gNorm,
                                maxViolation: viol,
                                gammaAL: gammaAL, maxAlpha: maxA, meanAlpha: meanA
                            )
                            if options.recordInnerHistory { records.append(rec) }
                            var optFr: InnerMinimizationFrame? = nil
                            if it % options.innerFrameStride == 0 {
                                let pl = model.nodalPlasticFields(zFree: zCur, mu: muCur, subHistory: preSubHist, intHistory: preIntHist)
                                let fr = InnerMinimizationFrame(
                                    id: frames.count, loadStep: stepIdx, mu: muCur, outerPass: pass,
                                    innerIter: it, cumulIter: totalIters, energy: ev.baseEval.energy,
                                    gradNorm: gNorm, maxViolation: viol,
                                    maxAlpha: maxA, meanAlpha: meanA, zFree: zCur,
                                    substrateSlip: pl.slip, substratePlasticStrain: pl.subPlastic
                                )
                                if options.recordInnerHistory { frames.append(fr) }
                                optFr = fr
                            }
                            onLivePreview?(branch, rec, optFr)
                        }
                    }
                }

                // Exact KKT stationarity check BEFORE multiplier update (since evPre.grad == grad_base - lamLo_new + lamHi_new)
                let evPre = evalAL1D(model: model, z: zCur, mu: muCur, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL, subHistory: preSubHist, intHistory: preIntHist)
                guard evPre.valid else { break }
                lastBase = evPre.baseEval
                let pgKKT = precond.applyHalfInverse(evPre.grad)
                let normKKT = sqrt(max(0.0, dot(pgKKT, pgKKT)))
                let viol = constraintViolation1D(model: model, z: zCur, alphaLower: alphaLower)

                for nd in 0..<fm.nNodes {
                    let da = fm.alphaNodeToCoupled[nd]
                    let a = zCur[da]
                    lamLo[nd] = max(0.0, lamLo[nd] + gammaAL * (alphaLower[nd] - a))
                    lamHi[nd] = max(0.0, lamHi[nd] + gammaAL * (a - 1.0))
                }

                if viol <= options.alConstraintTol && normKKT <= options.gradTol {
                    break
                }
                gammaAL = min(1e6 * model.youngE, 5.0 * gammaAL)
                if allowRefresh {
                    let alD = alDiagWeights1D(model: model, z: zCur, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL)
                    precond.refresh(zRef: zCur, muRef: muCur, alphaDiagExtra: alD, subPlasticHistory: preSubHist, intSlipHistory: preIntHist)
                }
            }

            // Clamp tiny numerical box overshoot to exact [alphaLower, 1]
            let stepAlphaLower = alphaLower
            let stepViol = constraintViolation1D(model: model, z: zCur, alphaLower: stepAlphaLower)
            if stepViol > worstViol { worstViol = stepViol }
            for nd in 0..<fm.nNodes {
                let da = fm.alphaNodeToCoupled[nd]
                zCur[da] = min(1.0, max(stepAlphaLower[nd], zCur[da]))
            }
            if model.irreversible {
                for nd in 0..<fm.nNodes {
                    let a = zCur[fm.alphaNodeToCoupled[nd]]
                    if model.irreversibilityMode == .crackSetThreshold {
                        if a >= model.crackLockThreshold { alphaLower[nd] = max(alphaLower[nd], a) }
                    } else {
                        alphaLower[nd] = max(alphaLower[nd], a)
                    }
                }
            }

            let stepPl = model.nodalPlasticFields(zFree: zCur, mu: muCur, subHistory: preSubHist, intHistory: preIntHist)
            if let sh = preSubHist { subHistory = model.commitSubstrateHistory(zFree: zCur, mu: muCur, previous: sh) }
            if let ih = preIntHist { intHistory = model.commitInterfaceSlipHistory(zFree: zCur, previous: ih) }

            let finalState = model.evalState(
                wFree: zCur, mu: muCur, needJac: options.computeStability && !model.usesPlasticHistory,
                subPlasticHistory: preSubHist, intSlipHistory: preIntHist
            )
            if finalState.valid {
                var kappaRaw = Double.nan
                var kappaH1 = Double.nan
                var nNeg = -1
                var lowest: [Double] = []
                if options.computeStability && !model.usesPlasticHistory, let stiff = finalState.stiffness {
                    let fixed = PhaseFieldStability1DAnalyzer.classifyInactiveDamageSet1D(
                        model: model, zFree: zCur, residual: finalState.residual, stiffness: stiff, alphaLower: stepAlphaLower
                    ).fixedMask
                    let eigRes = PhaseField1DSolvers.computeActiveSetEigenInfo(
                        stiffness: stiff, metric: model.metricMatrix, fixedMask: fixed, kCount: 4
                    )
                    kappaRaw = eigRes.kappaRaw
                    kappaH1 = eigRes.kappaH1
                    nNeg = eigRes.nNeg
                    lowest = eigRes.lowestEigs
                }
                let ampS = model.normS(zip(zCur, model.homogeneousState(mu: muCur)).map(-))
                let bp = BranchPoint(
                    mu: muCur, w: zCur, energy: finalState.energy, force: finalState.force, ampS: ampS,
                    kappaRaw: kappaRaw, kappaH1: kappaH1, nNeg: nNeg,
                    tMu: (options.sweepDirection == .reverse || (options.sweepDirection == .cyclic && stepIdx > schedule.count / 2)) ? -1.0 : 1.0,
                    isFold: false, lowestEigs: lowest, extra: finalState.extra,
                    substrateSlip: stepPl.slip, substratePlasticStrain: stepPl.subPlastic
                )
                branch.points.append(bp)
                onLivePreview?(branch, nil, nil)
            }
        }

        if branch.stopReason.isEmpty { branch.stopReason = "completed" }
        tree.branches.append(branch)
        let elapsed = Date().timeIntervalSince(t0)
        tree.elapsedSeconds = elapsed
        let stats = PhaseFieldLBFGSStats(
            totalLoadSteps: max(0, branch.points.count - 1),
            totalLBFGSIters: totalIters,
            totalFunctionEvals: totalFEvals,
            preconditionerRefreshes: precond.refreshCount,
            maxConstraintViolation: worstViol,
            elapsedSeconds: elapsed,
            innerRecords: records,
            innerFrames: frames
        )
        return (tree, stats)
    }

    /// Non-mutating fixed-load 1D Augmented-Lagrangian probe relaxation (uses AM warm-polished solution for reliability).
    public static func probePhaseField1DFixedMuAL(
        model: PhaseField1DModel,
        mu: Double,
        zInit: [Double],
        alphaLower: [Double],
        subHistory: PlasticHistory1D? = nil,
        intHistory: InterfaceSlipHistory1D? = nil,
        maxOuterIters: Int = 12,
        tol: Double = 1e-7
    ) -> (z: [Double], energy: Double, force: Double, converged: Bool) {
        let _ = maxOuterIters
        return PhaseField1DSolvers.probeFixedMuAM(
            model: model, mu: mu, zInit: zInit, alphaLower: alphaLower,
            subHistory: subHistory, intHistory: intHistory,
            maxAMIter: 120, tol: tol
        )
    }
}
