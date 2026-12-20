import Foundation
import Accelerate

/// Dual-Mode Variational Solvers for 2D Vectorial Phase-Field Fracture (`PhaseFieldFracture2DModel`):
/// 1. Reversible AT2: Monolithic Keller pseudo-arclength continuation + recursive secondary BPs via `RecursiveExplorer`.
/// 2. Reversible AT1: Primal-Dual Active Set (PDAS) semi-smooth Newton + PDAS-Keller arclength continuation
///    (handling both short-domain smooth bifurcations and standard-domain subcritical cone snap-back from `mu_e`).
/// 3. Irreversible AT2/AT1 (`alpha_dot >= 0`): Adaptive incremental Alternating Minimization (AM) + exact in-place PDAS
///    with variational second-order Sylvester-inertia stability escape on defect-free domains.
public enum PhaseFieldSolvers {

    // MARK: - Unified Exploration Entry Point

    public static func explore(
        model: PhaseFieldFracture2DModel,
        options: ExplorerOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil
    ) -> BifurcationTree {
        if model.irreversible {
            return runIrreversibleEvolution(model: model, options: options, onProgress: onProgress)
        }
        // Reversible AT2 smooth Keller continuation + recursive tree.
        // Note: AT1 models always enforce irreversible = true in PhaseFieldFracture2DModel.init;
        // runReversibleAT1Exploration remains exposed for direct reversible-cone benchmarks.
        if model.damageLaw.requiresIrreversibility {
            return runReversibleAT1Exploration(model: model, options: options, onProgress: onProgress)
        }
        return RecursiveExplorer.explore(model: model, options: options, onProgress: onProgress)
    }

    // MARK: - 1. Exact In-Place PDAS for Convex Bound-Constrained Damage QP

    /// Solve `min_{lower <= a <= upper} 0.5 * a^T H a - rhs^T a` via Primal-Dual Active Set (PDAS)
    /// reusing `H.pattern.symbolicCache` in-place (zero symbolic re-factorization!).
    public static func solveDamagePDAS(
        H: SparseSymmetricCSC,
        rhs: [Double],
        aInit: [Double],
        lower: [Double],
        upper: Double = 1.0,
        maxIter: Int = 25,
        tol: Double = 1e-10
    ) -> [Double] {
        let n = H.n
        guard n > 0, rhs.count == n, aInit.count == n, lower.count == n else { return aInit }

        var a = [Double](repeating: 0.0, count: n)
        for i in 0..<n {
            a[i] = min(upper, max(lower[i], aInit[i]))
        }

        // Per-node diagonal PDAS scaling c_i = 1 / max(1e-12, H_ii)
        var cScale = [Double](repeating: 1.0, count: n)
        for i in 0..<n {
            cScale[i] = 1.0 / max(1e-12, abs(H.diagonal(i)))
        }

        var visitedSets: Set<Int> = []
        var activeMask = [Bool](repeating: false, count: n)

        for _ in 0..<maxIter {
            let ha = H.matVec(a)
            var res = [Double](repeating: 0.0, count: n)
            for i in 0..<n { res[i] = ha[i] - rhs[i] }

            var newActiveL = [Bool](repeating: false, count: n)
            var newActiveU = [Bool](repeating: false, count: n)
            var maxFreeRes = 0.0
            var activeCount = 0

            for i in 0..<n {
                let dual = a[i] - cScale[i] * res[i]
                if dual <= lower[i] {
                    newActiveL[i] = true
                    activeMask[i] = true
                    activeCount += 1
                } else if dual >= upper {
                    newActiveU[i] = true
                    activeMask[i] = true
                    activeCount += 1
                } else {
                    activeMask[i] = false
                    let ar = abs(res[i])
                    if ar > maxFreeRes { maxFreeRes = ar }
                }
            }

            // Clamp active nodes to their bounds before checking convergence
            var maxBoundMove = 0.0
            for i in 0..<n {
                if newActiveL[i] {
                    maxBoundMove = max(maxBoundMove, abs(a[i] - lower[i]))
                    a[i] = lower[i]
                } else if newActiveU[i] {
                    maxBoundMove = max(maxBoundMove, abs(a[i] - upper))
                    a[i] = upper
                }
            }

            if maxFreeRes < tol && maxBoundMove < tol {
                return a
            }
            if activeCount == n {
                if maxBoundMove < tol { return a }
                continue
            }

            // Hash active set to guard against rare PDAS cycling
            var hasher = Hasher()
            for i in 0..<n {
                hasher.combine(newActiveL[i] ? 1 : (newActiveU[i] ? 2 : 0))
            }
            let setHash = hasher.finalize()
            if visitedSets.contains(setHash) {
                // Active-set cycle detected: fall back to exact projected Gauss-Seidel polish
                return projectedGaussSeidelQP(H: H, rhs: rhs, aInit: a, lower: lower, upper: upper)
            }
            visitedSets.insert(setHash)

            // Recompute residual with active nodes fixed at exact bounds, then solve H_II * da_I = -res_I in-place
            let haClamped = H.matVec(a)
            var negRes = [Double](repeating: 0.0, count: n)
            for i in 0..<n where !activeMask[i] {
                negRes[i] = rhs[i] - haClamped[i]
            }

            guard let da = AccelerateLA.solveSparseFixed(H, rhs: negRes, fixedMask: activeMask) else {
                return projectedGaussSeidelQP(H: H, rhs: rhs, aInit: a, lower: lower, upper: upper)
            }
            for i in 0..<n where !activeMask[i] {
                a[i] = min(upper, max(lower[i], a[i] + da[i]))
            }
        }

        return projectedGaussSeidelQP(H: H, rhs: rhs, aInit: a, lower: lower, upper: upper, maxSweeps: 120)
    }

    /// Damped semi-smooth Newton–PDAS solver for general nonlinear degradation `g(α)` and dissipation `w(α)`
    /// (Hu, Guilleminot & Dolbow 2020, Appendix B Algorithm 2 with SPD-guarded inner QP + Armijo backtracking).
    public static func solveDamageNonlinearPDAS(
        n: Int,
        aInit: [Double],
        lower: [Double],
        upper: Double = 1.0,
        maxNewton: Int = 15,
        tol: Double = 1e-10,
        evalSubproblem: (_ a: [Double], _ spdFloor: Bool, _ floorScale: Double) -> (energy: Double, residual: [Double], hessian: SparseSymmetricCSC),
        evalEnergyOnly: (_ a: [Double]) -> Double
    ) -> [Double] {
        guard n > 0, aInit.count == n, lower.count == n else { return aInit }
        var a = [Double](repeating: 0.0, count: n)
        for i in 0..<n {
            a[i] = min(upper, max(lower[i], aInit[i]))
        }

        var e0 = evalEnergyOnly(a)
        var floorScale = 1e-4

        for _ in 0..<maxNewton {
            let sub = evalSubproblem(a, true, floorScale)
            let res = sub.residual
            let H = sub.hessian

            // Check projected KKT residual before solving QP
            var maxKKTViol = 0.0
            for i in 0..<n {
                let r = res[i]
                let lb = lower[i]
                let v: Double
                if lb >= upper - 1e-12 {
                    v = 0.0
                } else if a[i] <= lb + 1e-12 {
                    v = max(0.0, -r)
                } else if a[i] >= upper - 1e-12 {
                    v = max(0.0, r)
                } else {
                    v = abs(r)
                }
                if v > maxKKTViol { maxKKTViol = v }
            }
            if maxKKTViol < tol { break }

            var rhs = H.matVec(a)
            for i in 0..<n { rhs[i] -= res[i] }

            var aTrial = solveDamagePDAS(
                H: H, rhs: rhs, aInit: a, lower: lower, upper: upper, maxIter: 25, tol: 1e-11
            )
            var d = [Double](repeating: 0.0, count: n)
            var dirDeriv = 0.0
            var maxD = 0.0
            for i in 0..<n {
                let di = aTrial[i] - a[i]
                d[i] = di
                dirDeriv += res[i] * di
                let ad = abs(di)
                if ad > maxD { maxD = ad }
            }
            if maxD < 1e-11 { break }

            if dirDeriv >= 0.0 && floorScale < 4e-2 {
                // Retry with stronger SPD regularization if nearly flat/indefinite
                floorScale = 5e-2
                let subReg = evalSubproblem(a, true, floorScale)
                var rhsReg = subReg.hessian.matVec(a)
                for i in 0..<n { rhsReg[i] -= subReg.residual[i] }
                aTrial = solveDamagePDAS(
                    H: subReg.hessian, rhs: rhsReg, aInit: a, lower: lower, upper: upper, maxIter: 25, tol: 1e-11
                )
                dirDeriv = 0.0
                maxD = 0.0
                for i in 0..<n {
                    let di = aTrial[i] - a[i]
                    d[i] = di
                    dirDeriv += res[i] * di
                    let ad = abs(di)
                    if ad > maxD { maxD = ad }
                }
            }
            if dirDeriv >= 0.0 || maxD < 1e-11 { break }

            // Armijo backtracking line search along feasible segment a + tau * d
            var tau = 1.0
            var accepted = false
            var aNext = a
            for _ in 0..<12 {
                for i in 0..<n {
                    aNext[i] = min(upper, max(lower[i], a[i] + tau * d[i]))
                }
                let eTry = evalEnergyOnly(aNext)
                if eTry.isFinite && eTry <= e0 + 1e-4 * tau * dirDeriv + 1e-13 * max(1.0, abs(e0)) {
                    a = aNext
                    e0 = eTry
                    accepted = true
                    break
                }
                tau *= 0.5
            }
            if !accepted {
                if floorScale < 4e-2 {
                    // Retry this outer iteration once with stronger SPD shift
                    floorScale = 5e-2
                    continue
                }
                break
            }
            floorScale = 1e-4
            if tau * maxD < 1e-10 { break }
        }
        return a
    }

    /// Guaranteed-monotone projected coordinate descent fallback for convex box-constrained QP.
    private static func projectedGaussSeidelQP(
        H: SparseSymmetricCSC,
        rhs: [Double],
        aInit: [Double],
        lower: [Double],
        upper: Double,
        maxSweeps: Int = 250,
        tol: Double = 1e-10
    ) -> [Double] {
        let n = H.n
        var a = aInit
        // Build symmetric adjacency once for fast row sweeps
        var adjIdx = Array(repeating: [Int](), count: n)
        var adjVal = Array(repeating: [Double](), count: n)
        var diag = [Double](repeating: 1.0, count: n)
        let cs = H.pattern.colStarts
        let ri = H.pattern.rowIndices
        for j in 0..<n {
            for k in cs[j]..<cs[j + 1] {
                let i = Int(ri[k])
                let v = H.values[k]
                if i == j {
                    diag[j] = v
                } else {
                    adjIdx[i].append(j); adjVal[i].append(v)
                    adjIdx[j].append(i); adjVal[j].append(v)
                }
            }
        }
        for _ in 0..<maxSweeps {
            var maxDiff = 0.0
            for i in 0..<n {
                let d = diag[i]
                guard d > 1e-15 else { continue }
                var sum = rhs[i]
                let idxs = adjIdx[i]
                let vals = adjVal[i]
                for k in 0..<idxs.count {
                    sum -= vals[k] * a[idxs[k]]
                }
                let updated = min(upper, max(lower[i], sum / d))
                let diff = abs(updated - a[i])
                if diff > maxDiff { maxDiff = diff }
                a[i] = updated
            }
            if maxDiff < tol { break }
        }
        return a
    }

    // MARK: - 2. Fixed-Mu Alternating Minimization + In-Place PDAS + Monolithic Polish

    /// Build coupled vector `zFree` from decoupled `(uSub, alphaNodes)`.
    public static func packCoupled(
        mesh: QuadMesh2D,
        uSub: [Double],
        alphaNodes: [Double]
    ) -> [Double] {
        var z = [Double](repeating: 0.0, count: mesh.nFree)
        for i in 0..<mesh.nFreeU {
            z[mesh.uSubToCoupled[i]] = uSub[i]
        }
        for nd in 0..<mesh.nNodes {
            z[mesh.alphaNodeToCoupled[nd]] = alphaNodes[nd]
        }
        return z
    }

    /// Unpack coupled vector `zFree` into `(uSub, alphaNodes)`.
    public static func unpackCoupled(
        mesh: QuadMesh2D,
        zFree: [Double]
    ) -> (uSub: [Double], alphaNodes: [Double]) {
        var uSub = [Double](repeating: 0.0, count: mesh.nFreeU)
        var alpha = [Double](repeating: 0.0, count: mesh.nNodes)
        for i in 0..<mesh.nFreeU {
            uSub[i] = zFree[mesh.uSubToCoupled[i]]
        }
        for nd in 0..<mesh.nNodes {
            alpha[nd] = zFree[mesh.alphaNodeToCoupled[nd]]
        }
        return (uSub, alpha)
    }

    /// Solve the displacement subproblem at fixed `alphaNodes` via damped Newton (1 step for Isotropic linear substrate, 2-20 for nonlinear splits or yielding substrate).
    public static func solveDisplacementFixedAlpha(
        model: PhaseFieldFracture2DModel,
        uInit: [Double],
        alphaNodes: [Double],
        mu: Double,
        substrateHistory: SubstratePlasticHistory? = nil,
        maxNewton: Int = 12,
        tol: Double = 1e-10
    ) -> [Double] {
        var u = uInit
        guard model.mesh.nFreeU > 0 else { return u }
        let isLinearU = (model.material.split == .isotropic && !model.hasNonlinearSubstrate)
        let maxIt = isLinearU ? 2 : max(maxNewton, model.hasNonlinearSubstrate ? 20 : maxNewton)
        for _ in 0..<maxIt {
            let (rU, kUU, e0) = model.evalDisplacementSubproblem(
                uSub: u, alphaNodes: alphaNodes, mu: mu, substrateHistory: substrateHistory
            )
            let maxR = rU.reduce(0.0) { max($0, abs($1)) }
            if maxR < tol { break }
            let negR = rU.map { -$0 }
            var duOpt = AccelerateLA.solveSymmetric(.sparse(kUU), rhs: negR)
            if duOpt == nil || !(duOpt!.allSatisfy(\.isFinite)) {
                // Levenberg-Marquardt safeguard for perfectly plastic H_s == 0 rigid sliding modes
                var kReg = kUU
                let regU = max(1e-10, 1e-8 * max(model.kFound, kUU.maxAbsDiagonal()))
                for iu in 0..<kReg.n {
                    kReg.values[kReg.pattern.diagOffsets[iu]] += regU
                }
                duOpt = AccelerateLA.solveSymmetric(.sparse(kReg), rhs: negR)
            }
            guard let du = duOpt, du.allSatisfy(\.isFinite) else { break }
            // Backtracking line search for Amor/Miehe/Cubic/Yielding-Substrate nonlinearity
            var step = 1.0
            var accepted = false
            for _ in 0..<8 {
                let uTry = zip(u, du).map { $0 + step * $1 }
                if isLinearU {
                    u = uTry
                    accepted = true
                    break
                }
                let (_, _, eTry) = model.evalDisplacementSubproblem(
                    uSub: uTry, alphaNodes: alphaNodes, mu: mu, substrateHistory: substrateHistory
                )
                if eTry <= e0 + 1e-12 * max(1.0, abs(e0)) {
                    u = uTry
                    accepted = true
                    break
                }
                step *= 0.5
            }
            if !accepted { break }
            if isLinearU { break }
        }
        return u
    }

    /// Compute the coupled PDAS active mask on `zFree` (only `alpha` DOFs can be bound-active).
    public static func computeCoupledActiveMask(
        model: PhaseFieldFracture2DModel,
        zFree: [Double],
        residual: [Double],
        stiffness: SparseSymmetricCSC,
        alphaLower: [Double],
        alphaUpper: Double = 1.0
    ) -> (fixedMask: [Bool], activeLower: [Bool], activeUpper: [Bool], maxFreeResidual: Double) {
        let n = model.mesh.nFree
        var fixedMask = [Bool](repeating: false, count: n)
        var activeL = [Bool](repeating: false, count: n)
        var activeU = [Bool](repeating: false, count: n)
        var maxFreeRes = 0.0

        for i in 0..<n {
            let nd = model.mesh.coupledToAlphaNode[i]
            if nd >= 0 {
                let cScale = 1.0 / max(1e-12, abs(stiffness.diagonal(i)))
                let dual = zFree[i] - cScale * residual[i]
                if dual <= alphaLower[nd] {
                    fixedMask[i] = true
                    activeL[i] = true
                } else if dual >= alphaUpper {
                    fixedMask[i] = true
                    activeU[i] = true
                } else {
                    maxFreeRes = max(maxFreeRes, abs(residual[i]))
                }
            } else {
                maxFreeRes = max(maxFreeRes, abs(residual[i]))
            }
        }
        return (fixedMask, activeL, activeU, maxFreeRes)
    }

    /// Monolithic PDAS polish at fixed `mu` with strict energy decrease safeguard.
    public static func polishMonolithicPDAS(
        model: PhaseFieldFracture2DModel,
        zInit: [Double],
        alphaLower: [Double],
        mu: Double,
        substrateHistory: SubstratePlasticHistory? = nil,
        maxIter: Int = 8,
        tol: Double = 1e-9
    ) -> (z: [Double], state: EvalState, fixedMask: [Bool]) {
        var z = zInit
        let mesh = model.mesh
        for nd in 0..<mesh.nNodes {
            let da = mesh.alphaNodeToCoupled[nd]
            z[da] = min(1.0, max(alphaLower[nd], z[da]))
        }

        var st = model.evalState(wFree: z, mu: mu, needJac: true, substrateHistory: substrateHistory)
        guard st.valid, case .sparse = st.stiffness else {
            return (z, st, [Bool](repeating: false, count: mesh.nFree))
        }
        var lastMask = [Bool](repeating: false, count: mesh.nFree)

        for _ in 0..<maxIter {
            guard case .sparse(let kCur) = st.stiffness else { break }
            let (mask, actL, actU, maxFreeR) = computeCoupledActiveMask(
                model: model, zFree: z, residual: st.residual, stiffness: kCur, alphaLower: alphaLower
            )
            lastMask = mask
            var movedBound = false
            for i in 0..<mesh.nFree {
                let nd = mesh.coupledToAlphaNode[i]
                if nd >= 0 {
                    if actL[i] && abs(z[i] - alphaLower[nd]) > 1e-13 {
                        z[i] = alphaLower[nd]; movedBound = true
                    } else if actU[i] && abs(z[i] - 1.0) > 1e-13 {
                        z[i] = 1.0; movedBound = true
                    }
                }
            }
            if movedBound {
                st = model.evalState(wFree: z, mu: mu, needJac: true, substrateHistory: substrateHistory)
                guard st.valid else { break }
            }
            if maxFreeR < tol && !movedBound {
                return (z, st, lastMask)
            }
            guard case .sparse(let kSolve) = st.stiffness else { break }
            let negR = st.residual.map { -$0 }
            var dzOpt = AccelerateLA.solveSparseFixed(kSolve, rhs: negR, fixedMask: mask)
            if dzOpt == nil || !(dzOpt!.allSatisfy(\.isFinite)) {
                var kReg = kSolve
                let regD = max(1e-10, 1e-8 * max(model.kFound, kSolve.maxAbsDiagonal()))
                for i in 0..<kReg.n where !mask[i] {
                    kReg.values[kReg.pattern.diagOffsets[i]] += regD
                }
                dzOpt = AccelerateLA.solveSparseFixed(kReg, rhs: negR, fixedMask: mask)
            }
            guard let dz = dzOpt, dz.allSatisfy(\.isFinite) else { break }

            // Energy-decreasing backtracking line search (prevents monolithic jump onto higher-energy saddle)
            var step = 1.0
            var improved = false
            for _ in 0..<6 {
                var zTry = zip(z, dz).map { $0 + step * $1 }
                for nd in 0..<mesh.nNodes {
                    let da = mesh.alphaNodeToCoupled[nd]
                    zTry[da] = min(1.0, max(alphaLower[nd], zTry[da]))
                }
                let stTry = model.evalState(wFree: zTry, mu: mu, needJac: true, substrateHistory: substrateHistory)
                if stTry.valid && stTry.energy <= st.energy + 1e-12 * max(1.0, abs(st.energy)) {
                    z = zTry
                    st = stTry
                    improved = true
                    break
                }
                step *= 0.5
            }
            if !improved { break }
        }
        if case .sparse(let kFin) = st.stiffness {
            lastMask = computeCoupledActiveMask(
                model: model, zFree: z, residual: st.residual, stiffness: kFin, alphaLower: alphaLower
            ).fixedMask
        }
        return (z, st, lastMask)
    }

    /// Solve fixed-mu equilibrium using Alternating Minimization (u -> alpha QP) + Monolithic PDAS polish.
    public static func solveFixedMuAM(
        model: PhaseFieldFracture2DModel,
        zInit: [Double],
        alphaLower: [Double],
        mu: Double,
        substrateHistory: SubstratePlasticHistory? = nil,
        maxAMIter: Int = 120,
        tol: Double = 1e-6
    ) -> (z: [Double], state: EvalState, fixedMask: [Bool]) {
        solveFixedMuAMImpl(
            model: model, zInit: zInit, alphaLower: alphaLower, mu: mu,
            substrateHistory: substrateHistory,
            maxAMIter: maxAMIter, tol: tol, loadStep: 0, outerPass: 0, trace: nil
        )
    }

    private static func solveFixedMuAMImpl(
        model: PhaseFieldFracture2DModel,
        zInit: [Double],
        alphaLower: [Double],
        mu: Double,
        substrateHistory: SubstratePlasticHistory? = nil,
        maxAMIter: Int = 120,
        tol: Double = 1e-6,
        loadStep: Int = 0,
        outerPass: Int = 0,
        trace: InnerTraceCollector? = nil
    ) -> (z: [Double], state: EvalState, fixedMask: [Bool]) {
        let mesh = model.mesh
        var (uSub, alpha) = unpackCoupled(mesh: mesh, zFree: zInit)
        for nd in 0..<mesh.nNodes {
            alpha[nd] = min(1.0, max(alphaLower[nd], alpha[nd]))
        }

        for iter in 0..<maxAMIter {
            if Task.isCancelled { break }
            let uNext = solveDisplacementFixedAlpha(
                model: model, uInit: uSub, alphaNodes: alpha, mu: mu, substrateHistory: substrateHistory
            )
            let aNext: [Double]
            if model.damageLaw.isStandardQuadraticAT1OrAT2 {
                let (H, rhs) = model.assembleDamageQuadraticSubproblem(uSub: uNext, mu: mu)
                aNext = solveDamagePDAS(H: H, rhs: rhs, aInit: alpha, lower: alphaLower, upper: 1.0)
            } else {
                aNext = solveDamageNonlinearPDAS(
                    n: mesh.nNodes,
                    aInit: alpha,
                    lower: alphaLower,
                    upper: 1.0,
                    evalSubproblem: { aCand, spdFloor, floorScale in
                        model.evalDamageSubproblem(
                            alphaNodes: aCand, uSub: uNext, mu: mu,
                            spdFloor: spdFloor, minReactionFloorScale: floorScale
                        )
                    },
                    evalEnergyOnly: { aCand in
                        let zTry = packCoupled(mesh: mesh, uSub: uNext, alphaNodes: aCand)
                        let ge = model.evalEnergyAndGradient(
                            zFree: zTry, mu: mu, substrateHistory: substrateHistory, computeDiagnostics: false
                        )
                        return ge.valid ? ge.energy : .infinity
                    }
                )
            }

            var maxDA = 0.0
            for nd in 0..<mesh.nNodes {
                let d = abs(aNext[nd] - alpha[nd])
                if d > maxDA { maxDA = d }
            }
            var maxDU = 0.0
            for i in 0..<uNext.count {
                let d = abs(uNext[i] - uSub[i])
                if d > maxDU { maxDU = d }
            }
            uSub = uNext
            alpha = aNext

            let convergedAM = (max(maxDA, maxDU) < tol && iter >= 1)
            if let trace, trace.isActive {
                trace.totalFEvalsCount += 1
                let zStep = packCoupled(mesh: mesh, uSub: uSub, alphaNodes: alpha)
                let stStep = model.evalEnergyAndGradient(zFree: zStep, mu: mu, substrateHistory: substrateHistory)
                trace.recordStep(
                    model: model,
                    loadStep: loadStep,
                    mu: mu,
                    outerPass: outerPass,
                    innerIter: iter,
                    funcEvals: trace.totalFEvalsCount,
                    energy: stStep.valid ? stStep.energy : .nan,
                    alEnergy: stStep.valid ? stStep.energy : .nan,
                    gradNorm: max(maxDA, maxDU),
                    gammaAL: 0.0,
                    z: zStep,
                    alphaLower: alphaLower,
                    substrateHistory: substrateHistory,
                    intactStress11: stStep.valid ? stStep.intactStress11 : .nan,
                    intactStress22: stStep.valid ? stStep.intactStress22 : .nan,
                    intactVonMises: stStep.valid ? stStep.intactVonMises : .nan,
                    intactStress11Std: stStep.valid ? stStep.intactStress11Std : .nan,
                    intactStress22Std: stStep.valid ? stStep.intactStress22Std : .nan,
                    intactVonMisesStd: stStep.valid ? stStep.intactVonMisesStd : .nan,
                    intactAreaFraction: stStep.valid ? stStep.intactAreaFraction : .nan,
                    forceFrame: convergedAM
                )
            }

            if convergedAM {
                break
            }
        }

        let zAM = packCoupled(mesh: mesh, uSub: uSub, alphaNodes: alpha)
        let pol = polishMonolithicPDAS(
            model: model, zInit: zAM, alphaLower: alphaLower, mu: mu, substrateHistory: substrateHistory
        )
        if let trace, trace.isActive, pol.state.valid {
            trace.totalFEvalsCount += 1
            var maxProjRes = 0.0
            for i in 0..<min(pol.z.count, pol.state.residual.count) where i >= pol.fixedMask.count || !pol.fixedMask[i] {
                let ar = abs(pol.state.residual[i])
                if ar > maxProjRes { maxProjRes = ar }
            }
            trace.recordStep(
                model: model,
                loadStep: loadStep,
                mu: mu,
                outerPass: outerPass + 1,
                innerIter: 0,
                funcEvals: trace.totalFEvalsCount,
                energy: pol.state.energy,
                alEnergy: pol.state.energy,
                gradNorm: maxProjRes,
                gammaAL: 0.0,
                z: pol.z,
                alphaLower: alphaLower,
                substrateHistory: substrateHistory,
                intactStress11: pol.state.extra.intactStress11,
                intactStress22: pol.state.extra.intactStress22,
                intactVonMises: pol.state.extra.intactVonMises,
                intactStress11Std: pol.state.extra.intactStress11Std,
                intactStress22Std: pol.state.extra.intactStress22Std,
                intactVonMisesStd: pol.state.extra.intactVonMisesStd,
                intactAreaFraction: pol.state.extra.intactAreaFraction,
                forceFrame: true
            )
        }
        return pol
    }

    /// Construct a `BranchPoint` using the exact reduced Sylvester inertia of `K_II` on the PDAS free set,
    /// with periodic Goldstone translation neutralization and León Baldelli & Maurini Algorithm 2 eigenvalues.
    static func makeActiveSetBranchPoint(
        model: PhaseFieldFracture2DModel,
        z: [Double],
        mu: Double,
        state: EvalState,
        fixedMask: [Bool],
        alphaLower: [Double]? = nil,
        substrateHistory: SubstratePlasticHistory? = nil,
        substrateSlip: [Float]? = nil,
        escapeEigenmode: [Float]? = nil,
        escapeLambda1: Double? = nil,
        escapeNNeg: Int? = nil,
        precomputedInc: IncrementalStabilityResult? = nil,
        enableConicStability: Bool = true,
        tMu: Double,
        computeH1: Bool,
        trackedEigsCount: Int
    ) -> BranchPoint {
        _ = alphaLower
        _ = substrateHistory
        _ = enableConicStability
        let zHom = model.homogeneousState(mu: mu)
        let fluct = zip(z, zHom).map(-)
        let ampS = model.normS(fluct)
        guard state.valid, case .sparse(let kFull) = state.stiffness else {
            return BranchPoint(
                mu: mu, w: z, energy: state.energy, force: state.force, ampS: ampS,
                kappaRaw: .nan, kappaH1: .nan, nNeg: -1, tMu: tMu, isFold: false,
                lowestEigs: [], extra: state.extra, substrateSlip: substrateSlip,
                escapeEigenmode: escapeEigenmode, escapeLambda1: escapeLambda1, escapeNNeg: escapeNNeg
            )
        }
        let freeCount = fixedMask.reduce(0) { $0 + ($1 ? 0 : 1) }
        let fixedDiag = max(1e6, 1e3 * kFull.maxAbsDiagonal())
        let kRedEig = kFull.withFixedDOFs(fixedMask, diagonal: fixedDiag)

        var nNegExact: Int
        let vals: [Double]
        if let preInc = precomputedInc, !preInc.eigenvalues.isEmpty, preInc.nNeg >= 0 {
            nNegExact = preInc.nNeg
            vals = preInc.eigenvalues
        } else if kFull.n > 1500 {
            let kQuery = min(max(trackedEigsCount, 6), max(1, freeCount))
            var deflateModes: [[Double]] = []
            if model.mesh.isStructured && !model.mesh.pinRigidModes && model.kFound == 0.0 && model.mesh.bcX == .periodic && model.mesh.bcY == .periodic {
                var r1 = [Double](repeating: 0.0, count: kFull.n)
                var r2 = [Double](repeating: 0.0, count: kFull.n)
                for nd in 0..<model.mesh.nNodes {
                    let du1 = model.mesh.u1DOF[nd]
                    if du1 >= 0 && !fixedMask[du1] { r1[du1] = 1.0 }
                    let du2 = model.mesh.u2DOF[nd]
                    if du2 >= 0 && !fixedMask[du2] { r2[du2] = 1.0 }
                }
                deflateModes = [r1, r2]
            }
            let spec = AccelerateLA.lowestSparseEigenpairsCholeskyShift(
                kRedEig, k: kQuery, fixedMask: fixedMask, fixedDiagCutoff: fixedDiag,
                deflateModes: deflateModes, computeVectors: model.supportsGoldstoneTranslation && ampS > 1e-3
            )
            nNegExact = spec.nNeg
            vals = spec.eigenvalues
            if nNegExact > 0, model.supportsGoldstoneTranslation, ampS > 1e-3, !vals.isEmpty, !spec.eigenvectors.isEmpty {
                nNegExact = PhaseFieldStabilityAnalyzer.neutralizePeriodicGoldstoneModes(
                    model: model, z: z, fixedMask: fixedMask, vals: vals, vecs: spec.eigenvectors, nNeg: nNegExact
                ).nNeg
            }
        } else {
            let kRedInertia = kFull.withFixedDOFs(fixedMask, diagonal: 1.0)
            nNegExact = AccelerateLA.countNegativeEigenvalues(.sparse(kRedInertia)) ?? -1
            let kQuery = min(max(trackedEigsCount, 4), max(1, freeCount))
            let (valsRaw, _) = AccelerateLA.smallestEigenpairs(.sparse(kRedEig), k: kQuery, computeVectors: false)
            vals = valsRaw.filter { $0 < 0.5 * fixedDiag }

            if nNegExact > 0, model.supportsGoldstoneTranslation, ampS > 1e-3, !vals.isEmpty {
                let refPos = vals.first(where: { $0 > 1e-10 }) ?? 0.0
                let tinyTol = max(1e-5, 1e-3 * refPos)
                let checkCount = min(nNegExact, vals.count)
                if (0..<checkCount).contains(where: { vals[$0] < 0.0 && abs(vals[$0]) < tinyTol }) {
                    let (_, vecs) = AccelerateLA.smallestEigenpairs(.sparse(kRedEig), k: checkCount, computeVectors: true)
                    nNegExact = PhaseFieldStabilityAnalyzer.neutralizePeriodicGoldstoneModes(
                        model: model, z: z, fixedMask: fixedMask, vals: vals, vecs: vecs, nNeg: nNegExact
                    ).nNeg
                }
            }
        }

        let kappaRaw = vals.first ?? .nan
        let kappaH1: Double
        if computeH1, case .sparse(let sFull) = model.metricMatrix {
            let sRedEig = sFull.withFixedDOFs(fixedMask, diagonal: 1.0)
            let h1Val = AccelerateLA.smallestGeneralizedEigenvalue(.sparse(kRedEig), metric: .sparse(sRedEig))
            kappaH1 = (h1Val.isFinite && h1Val < 0.5 * fixedDiag) ? h1Val : kappaRaw
        } else {
            kappaH1 = kappaRaw
        }
        return BranchPoint(
            mu: mu, w: z, energy: state.energy, force: state.force, ampS: ampS,
            kappaRaw: kappaRaw, kappaH1: kappaH1, nNeg: nNegExact, tMu: tMu, isFold: false,
            lowestEigs: vals, extra: state.extra, substrateSlip: substrateSlip,
            escapeEigenmode: escapeEigenmode, escapeLambda1: escapeLambda1, escapeNNeg: escapeNNeg
        )
    }

    // MARK: - 3. Irreversible Quasi-Static Evolution Engine (alpha_dot >= 0 + Stability Escape)

    public static func runIrreversibleEvolution(
        model: PhaseFieldFracture2DModel,
        options: ExplorerOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil
    ) -> BifurcationTree {
        runIrreversibleEvolutionWithTrace(model: model, options: options, onProgress: onProgress).tree
    }

    public static func runIrreversibleEvolutionWithTrace(
        model: PhaseFieldFracture2DModel,
        options: ExplorerOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil,
        onInnerEvent: (@Sendable (InnerStepLiveEvent) -> Void)? = nil
    ) -> (tree: BifurcationTree, innerRecords: [InnerIterationRecord], innerFrames: [InnerMinimizationFrame]) {
        let t0 = Date()
        var tree = BifurcationTree()
        let mesh = model.mesh

        let muLo = max(0.0, min(options.continuation.muMin, options.continuation.muMax))
        let muHi = max(muLo + 1e-3, max(options.continuation.muMin, options.continuation.muMax))

        // Sample homogeneous reference curve for visual comparison (E_hom, sigma_hom) only when exact
        if model.hasTrivialBranch {
            let nTriv = 80
            for i in 0..<nTriv {
                if Task.isCancelled { break }
                let mu = muLo + (muHi - muLo) * Double(i) / Double(max(1, nTriv - 1))
                let zH = model.homogeneousState(mu: mu)
                let stH = model.evalState(wFree: zH, mu: mu, needJac: false)
                if stH.valid {
                    tree.trivialSamples.append(BranchPoint(
                        mu: mu, w: zH, energy: stH.energy, force: stH.force, ampS: 0.0,
                        kappaRaw: .nan, kappaH1: .nan, nNeg: -1, tMu: 1.0, isFold: false,
                        lowestEigs: [], extra: stH.extra
                    ))
                }
            }
        }

        let notchLower = model.initialNotchAlphaLowerBound()
        var alphaLower = notchLower
        var zCur = model.homogeneousState(mu: muLo)
        for nd in 0..<mesh.nNodes {
            let da = mesh.alphaNodeToCoupled[nd]
            zCur[da] = max(alphaLower[nd], zCur[da])
        }

        let pfTag = model.damageLaw.isStandardQuadraticAT1OrAT2
            ? ((model.pfKind == .at1) ? "AT1" : "AT2")
            : model.damageLaw.shortBadge
        let irrevDesc = (model.irreversibilityMode == .crackSetThreshold) ? "Irreversible (α ≥ 0.95)" : "Irreversible (α̇ ≥ 0)"
        var branch = Branch(
            label: "\(pfTag) \(irrevDesc)",
            depth: 1,
            modeN: 1,
            sign: 1,
            muStart: muLo
        )

        let nSteps: Int
        if let explicitSteps = options.irreversibleLoadSteps {
            nSteps = max(4, min(5000, explicitSteps))
        } else {
            let rawSteps = Int(round((muHi - muLo) / max(1e-5, options.continuation.dsInit)))
            nSteps = max(4, min(max(4, options.continuation.maxSteps), min(5000, rawSteps)))
        }
        var muPrev = muLo
        var subHistory: SubstratePlasticHistory? = model.usesPlasticSubstrateHistory ? model.makeZeroSubstrateHistory() : nil
        let trace = (options.recordInnerHistory || (options.emitLiveInnerStates && onInnerEvent != nil))
            ? InnerTraceCollector(
                recordHistory: options.recordInnerHistory,
                emitLive: options.emitLiveInnerStates && onInnerEvent != nil,
                frameStride: options.innerFrameStride,
                onLive: onInnerEvent
            )
            : nil

        for stepIdx in 0...nSteps {
            if Task.isCancelled {
                branch.stopReason = "cancelled"
                break
            }
            let muCur = (stepIdx == nSteps)
                ? muHi
                : (muLo + (muHi - muLo) * Double(stepIdx) / Double(nSteps))
            let frac = Double(stepIdx) / Double(max(1, nSteps))
            onProgress?(ExplorationProgress(
                fraction: 0.05 + 0.90 * frac,
                statusText: String(format: "Irreversible %@ step %d/%d (ε̄ = %.3f)...", pfTag, stepIdx, nSteps, muCur),
                branchesFound: 1,
                secondaryBPsFound: 0
            ))

            var (zSol, stSol, maskSol) = solveFixedMuAMImpl(
                model: model, zInit: zCur, alphaLower: alphaLower, mu: muCur,
                substrateHistory: subHistory,
                loadStep: stepIdx, outerPass: 0, trace: trace
            )
            if !stSol.valid && stepIdx > 0 {
                let muMid = 0.5 * (muPrev + muCur)
                let (zMid, stMid, _) = solveFixedMuAMImpl(
                    model: model, zInit: zCur, alphaLower: alphaLower, mu: muMid,
                    substrateHistory: subHistory,
                    loadStep: stepIdx, outerPass: 1, trace: trace
                )
                if stMid.valid {
                    (zSol, stSol, maskSol) = solveFixedMuAMImpl(
                        model: model, zInit: zMid, alphaLower: alphaLower, mu: muCur,
                        substrateHistory: subHistory,
                        loadStep: stepIdx, outerPass: 2, trace: trace
                    )
                }
            }

            // León Baldelli & Maurini (2021) Algorithm 2 + Algorithm 3 incremental stability continuation:
            // Check reduced-Hessian inertia on N_i(y_i); if unstable, run bound-constrained 1D energy line search h_opt
            // along lowest eigenmode (v*^(1), beta*^(1)) and re-solve until incrementally stable.
            var acceptedIncForZSol: IncrementalStabilityResult? = nil
            var capturedEscapeInc: IncrementalStabilityResult? = nil
            if options.enableDiscreteConicStability && stSol.valid {
                for round in 0..<3 {
                    acceptedIncForZSol = nil
                    let inc = model.evalIncrementalStability(
                        zFree: zSol, mu: muCur, state: stSol, alphaLower: alphaLower,
                        substrateHistory: subHistory,
                        kEigenpairs: max(options.continuation.trackedEigsCount, 6),
                        computeSpectrumWhenStable: true
                    )
                    if inc.isIncrementallyStable {
                        acceptedIncForZSol = inc
                        break
                    }

                    var maxAlphaCur = 0.0
                    for nd in 0..<mesh.nNodes {
                        let a = zSol[mesh.alphaNodeToCoupled[nd]]
                        if a > maxAlphaCur { maxAlphaCur = a }
                    }
                    let headroom = max(0.05, 1.0 - maxAlphaCur)
                    var escaped = false

                    if let stepOpt = PhaseFieldStabilityAnalyzer.findOptimalEigenmodeStep(
                        zStar: zSol,
                        modeCoupled: inc.modeCoupled,
                        modeDeltaAlpha: inc.modeDeltaAlpha,
                        alphaLower: alphaLower,
                        alphaNodeToCoupled: mesh.alphaNodeToCoupled,
                        energyStar: stSol.energy,
                        evalEnergy: { zCand in
                            let st = model.evalState(wFree: zCand, mu: muCur, needJac: false, substrateHistory: subHistory)
                            return st.valid ? st.energy : .infinity
                        }
                    ) {
                        var zSeed = stepOpt.zPerturbed
                        let (uP0, aP0) = unpackCoupled(mesh: mesh, zFree: zSeed)
                        let uP1 = solveDisplacementFixedAlpha(
                            model: model, uInit: uP0, alphaNodes: aP0, mu: muCur, substrateHistory: subHistory
                        )
                        let zRelax = packCoupled(mesh: mesh, uSub: uP1, alphaNodes: aP0)
                        let stRelax = model.evalState(wFree: zRelax, mu: muCur, needJac: false, substrateHistory: subHistory)
                        if stRelax.valid && stRelax.energy < stepOpt.energyPerturbed {
                            zSeed = zRelax
                        }
                        let (zCand, stCand, maskCand) = solveFixedMuAMImpl(
                            model: model, zInit: zSeed, alphaLower: alphaLower, mu: muCur,
                            substrateHistory: subHistory,
                            loadStep: stepIdx, outerPass: 3 + round, trace: trace
                        )
                        if stCand.valid && stCand.energy < stSol.energy - 1e-9 {
                            zSol = zCand
                            stSol = stCand
                            maskSol = maskCand
                            escaped = true
                        } else if !stepOpt.usedClippedFallback && abs(stepOpt.hOpt) < 0.02 * headroom {
                            // Tiny exact ray step re-converged to the same saddle: retry finite clipped eigenmode step along +/- lobes.
                            for sgn in [1.0, -1.0] where !escaped {
                                for scale in [0.25, 0.10] {
                                    let eps = sgn * headroom * scale
                                    var zClip = zip(zSol, inc.modeCoupled).map { $0 + eps * $1 }
                                    for nd in 0..<mesh.nNodes {
                                        let da = mesh.alphaNodeToCoupled[nd]
                                        zClip[da] = min(1.0, max(alphaLower[nd], zClip[da]))
                                    }
                                    let (uC0, aC0) = unpackCoupled(mesh: mesh, zFree: zClip)
                                    let uC1 = solveDisplacementFixedAlpha(
                                        model: model, uInit: uC0, alphaNodes: aC0, mu: muCur, substrateHistory: subHistory
                                    )
                                    let zCRelax = packCoupled(mesh: mesh, uSub: uC1, alphaNodes: aC0)
                                    let stCRelax = model.evalState(wFree: zCRelax, mu: muCur, needJac: false, substrateHistory: subHistory)
                                    guard stCRelax.valid && stCRelax.energy < stSol.energy - 1e-11 else { continue }
                                    let (zCCand, stCCand, maskCCand) = solveFixedMuAMImpl(
                                        model: model, zInit: zCRelax, alphaLower: alphaLower, mu: muCur,
                                        substrateHistory: subHistory,
                                        loadStep: stepIdx, outerPass: 3 + round, trace: trace
                                    )
                                    if stCCand.valid && stCCand.energy < stSol.energy - 1e-9 {
                                        zSol = zCCand
                                        stSol = stCCand
                                        maskSol = maskCCand
                                        escaped = true
                                        break
                                    }
                                }
                            }
                        }
                    }

                    // Positive-part peak sharpening fallback if saddle resisted bounded ray steps
                    if !escaped {
                        for sgn in [1.0, -1.0] where !escaped {
                            var zNarrow = zSol
                            for nd in 0..<mesh.nNodes {
                                let da = mesh.alphaNodeToCoupled[nd]
                                let posPart = max(0.0, sgn * inc.modeDeltaAlpha[nd])
                                let ridge = posPart * posPart * posPart
                                let aNew = zSol[da] + 0.9 * (1.0 - zSol[da]) * ridge
                                zNarrow[da] = min(1.0, max(alphaLower[nd], aNew))
                            }
                            let (zCand, stCand, maskCand) = solveFixedMuAMImpl(
                                model: model, zInit: zNarrow, alphaLower: alphaLower, mu: muCur,
                                substrateHistory: subHistory, maxAMIter: 90,
                                loadStep: stepIdx, outerPass: 6 + round, trace: trace
                            )
                            if stCand.valid && stCand.energy < stSol.energy - 1e-9 {
                                zSol = zCand
                                stSol = stCand
                                maskSol = maskCand
                                escaped = true
                            }
                        }
                    }
                    if escaped && capturedEscapeInc == nil && !inc.modeDeltaAlpha.isEmpty {
                        capturedEscapeInc = inc
                    }
                    if !escaped {
                        acceptedIncForZSol = inc
                        break
                    }
                }
            }

            guard stSol.valid else {
                branch.stopReason = "eval_failed"
                break
            }

            // Accept step & update irreversible lower bound and elastoplastic substrate slip history
            let preStepAlphaLower = alphaLower
            let preStepSubHistory = subHistory
            muPrev = muCur
            zCur = zSol
            switch model.irreversibilityMode {
            case .monotoneEverywhere:
                for nd in 0..<mesh.nNodes {
                    let da = mesh.alphaNodeToCoupled[nd]
                    let aNew = min(1.0, max(alphaLower[nd], zCur[da]))
                    alphaLower[nd] = aNew
                    zCur[da] = aNew
                }
            case .crackSetThreshold:
                for nd in 0..<mesh.nNodes {
                    let da = mesh.alphaNodeToCoupled[nd]
                    let aNew = min(1.0, max(alphaLower[nd], zCur[da]))
                    zCur[da] = aNew
                    if aNew >= model.crackLockThreshold {
                        alphaLower[nd] = max(alphaLower[nd], aNew)
                    }
                }
            }
            let stepSlip: [Float]? = model.usesPlasticSubstrateHistory
                ? model.nodalSubstrateSlip(zFree: zCur, mu: muCur, previous: preStepSubHistory)
                : nil
            if model.usesPlasticSubstrateHistory {
                subHistory = model.commitSubstrateHistory(zFree: zCur, mu: muCur, previous: preStepSubHistory)
            }

            if stSol.valid {
                let bp = makeActiveSetBranchPoint(
                    model: model, z: zCur, mu: muCur, state: stSol, fixedMask: maskSol,
                    alphaLower: preStepAlphaLower, substrateHistory: preStepSubHistory,
                    substrateSlip: stepSlip,
                    escapeEigenmode: capturedEscapeInc.map { $0.modeDeltaAlpha.map(Float.init) },
                    escapeLambda1: capturedEscapeInc?.eigenvalues.first,
                    escapeNNeg: capturedEscapeInc?.nNeg,
                    precomputedInc: acceptedIncForZSol,
                    enableConicStability: options.enableDiscreteConicStability,
                    tMu: 1.0, computeH1: options.continuation.computeH1,
                    trackedEigsCount: options.continuation.trackedEigsCount
                )
                branch.points.append(bp)
                trace?.emitCompletedBranchPoint(bp, loadStep: stepIdx)
            }
        }

        if branch.stopReason.isEmpty {
            branch.stopReason = "mu_bounds"
        }
        tree.branches.append(branch)
        tree.elapsedSeconds = Date().timeIntervalSince(t0)
        return (tree, trace?.records ?? [], trace?.frames ?? [])
    }

    // MARK: - 4. Reversible AT1 PDAS-Keller Arclength Continuation

    /// Monolithic PDAS hyperplane corrector for reversible AT1 (`0 <= alpha <= 1`).
    private static func correctHyperplanePDAS(
        model: PhaseFieldFracture2DModel,
        zInit: [Double],
        muInit: Double,
        tW: [Double],
        tMu: Double,
        wPred: [Double],
        muPred: Double,
        alphaLower: [Double],
        thetaMu: Double,
        tol: Double = 1e-8,
        maxIter: Int = 18
    ) -> (ok: Bool, z: [Double], mu: Double, state: EvalState, fixedMask: [Bool], iters: Int) {
        let mesh = model.mesh
        var z = zInit
        var mu = muInit
        for nd in 0..<mesh.nNodes {
            let da = mesh.alphaNodeToCoupled[nd]
            z[da] = min(1.0, max(alphaLower[nd], z[da]))
        }

        var visitedSets: Set<Int> = []
        var lastMask = [Bool](repeating: false, count: mesh.nFree)

        for it in 1...maxIter {
            let st = model.evalState(wFree: z, mu: mu, needJac: true)
            guard st.valid, case .sparse(let kCur) = st.stiffness, st.residualMu != nil else {
                return (false, z, mu, .invalid, lastMask, it)
            }
            let (mask, actL, actU, _) = computeCoupledActiveMask(
                model: model, zFree: z, residual: st.residual, stiffness: kCur, alphaLower: alphaLower
            )
            lastMask = mask

            var movedBound = false
            for i in 0..<mesh.nFree {
                let nd = mesh.coupledToAlphaNode[i]
                if nd >= 0 {
                    if actL[i] && abs(z[i] - alphaLower[nd]) > 1e-13 {
                        z[i] = alphaLower[nd]; movedBound = true
                    } else if actU[i] && abs(z[i] - 1.0) > 1e-13 {
                        z[i] = 1.0; movedBound = true
                    }
                }
            }
            let stEval = movedBound ? model.evalState(wFree: z, mu: mu, needJac: true) : st
            guard stEval.valid, case .sparse(let kSolve) = stEval.stiffness, let rMuSolve = stEval.residualMu else {
                return (false, z, mu, .invalid, lastMask, it)
            }

            let dWPred = zip(z, wPred).map(-)
            let gArc = model.dotS(tW, dWPred) + thetaMu * tMu * (mu - muPred)

            var freeResInf = 0.0
            for i in 0..<mesh.nFree where !mask[i] {
                let v = abs(stEval.residual[i])
                if v > freeResInf { freeResInf = v }
            }
            if freeResInf < tol && abs(gArc) < tol && !movedBound {
                return (true, z, mu, stEval, mask, it)
            }

            var hasher = Hasher()
            for i in 0..<mesh.nFree {
                hasher.combine(actL[i] ? 1 : (actU[i] ? 2 : 0))
            }
            let h = hasher.finalize()
            if movedBound && visitedSets.contains(h) && it > 6 {
                return (false, z, mu, stEval, mask, it)
            }
            visitedSets.insert(h)

            let negR = stEval.residual.map { -$0 }
            guard let (dz, dmu) = AccelerateLA.solveBorderedSparseFixed(
                K: kSolve, Rmu: rMuSolve, rowW: tW, rowMu: thetaMu * tMu,
                rhsW: negR, rhsArc: -gArc, metricS: model.metricMatrix, fixedMask: mask
            ) else {
                return (false, z, mu, stEval, mask, it)
            }

            // Damped step if update is large
            let stepNorm = sqrt(max(0.0, model.dotS(dz, dz) + thetaMu * dmu * dmu))
            let damp = stepNorm > 0.5 ? (0.5 / stepNorm) : 1.0
            for i in 0..<mesh.nFree where !mask[i] {
                z[i] += damp * dz[i]
            }
            for nd in 0..<mesh.nNodes {
                let da = mesh.alphaNodeToCoupled[nd]
                z[da] = min(1.0, max(alphaLower[nd], z[da]))
            }
            mu += damp * dmu
            if !mu.isFinite { return (false, z, mu, .invalid, mask, it) }
        }
        return (false, z, mu, .invalid, lastMask, maxIter)
    }

    /// Compute unit tangent `(tW, tMu)` on the PDAS free set `fixedMask`.
    private static func computeTangentPDAS(
        model: PhaseFieldFracture2DModel,
        state: EvalState,
        fixedMask: [Bool],
        prevTW: [Double],
        prevTMu: Double,
        thetaMu: Double
    ) -> (tW: [Double], tMu: Double)? {
        guard state.valid, case .sparse(let kCur) = state.stiffness, let rMu = state.residualMu else {
            return nil
        }
        let zeros = [Double](repeating: 0.0, count: model.nFreeDOFs)
        guard var (tw, tmu) = AccelerateLA.solveBorderedSparseFixed(
            K: kCur, Rmu: rMu, rowW: prevTW, rowMu: thetaMu * prevTMu,
            rhsW: zeros, rhsArc: 1.0, metricS: model.metricMatrix, fixedMask: fixedMask
        ) else { return nil }
        let nrm = sqrt(max(1e-30, model.dotS(tw, tw) + thetaMu * tmu * tmu))
        for i in 0..<tw.count { tw[i] /= nrm }
        tmu /= nrm
        if model.dotS(tw, prevTW) + thetaMu * tmu * prevTMu < 0.0 {
            tw = tw.map { -$0 }
            tmu = -tmu
        }
        return (tw, tmu)
    }

    /// Trace one direction of a reversible AT1 branch with PDAS-Keller arclength continuation.
    private static func traceAT1BranchPDAS(
        model: PhaseFieldFracture2DModel,
        zStart: [Double],
        muStart: Double,
        tWStart: [Double],
        tMuStart: Double,
        alphaLower: [Double],
        label: String,
        options: ContinuationOptions
    ) -> Branch {
        let muLo = min(options.muMin, options.muMax)
        let muHi = max(options.muMin, options.muMax)
        var br = Branch(label: label, depth: 1, modeN: 1, sign: 1, muStart: muStart)

        var z = zStart
        var mu = muStart
        var tw = tWStart
        var tmu = tMuStart
        let tn0 = sqrt(max(1e-30, model.dotS(tw, tw) + options.thetaMu * tmu * tmu))
        for i in 0..<tw.count { tw[i] /= tn0 }
        tmu /= tn0

        var st = model.evalState(wFree: z, mu: mu, needJac: true)
        guard st.valid, case .sparse(let k0) = st.stiffness else { return br }
        var mask = computeCoupledActiveMask(
            model: model, zFree: z, residual: st.residual, stiffness: k0, alphaLower: alphaLower
        ).fixedMask
        br.points.append(makeActiveSetBranchPoint(
            model: model, z: z, mu: mu, state: st, fixedMask: mask, tMu: tmu,
            computeH1: options.computeH1, trackedEigsCount: options.trackedEigsCount
        ))

        let dsMin = max(1e-5, options.dsMin)
        let dsMax = max(dsMin, options.dsMax)
        var ds = min(dsMax, max(dsMin, options.dsInit))

        for _ in 0..<options.maxSteps {
            if Task.isCancelled { br.stopReason = "cancelled"; break }
            if mu < muLo || mu > muHi { br.stopReason = "mu_bounds"; break }

            var accepted = false
            while ds >= dsMin {
                let wPred = zip(z, tw).map { $0 + ds * $1 }
                let muPred = mu + ds * tmu
                let res = correctHyperplanePDAS(
                    model: model, zInit: wPred, muInit: muPred,
                    tW: tw, tMu: tmu, wPred: wPred, muPred: muPred,
                    alphaLower: alphaLower, thetaMu: options.thetaMu
                )
                if !res.ok {
                    ds *= 0.5
                    continue
                }
                guard let (twNew, tmuNew) = computeTangentPDAS(
                    model: model, state: res.state, fixedMask: res.fixedMask,
                    prevTW: tw, prevTMu: tmu, thetaMu: options.thetaMu
                ) else {
                    ds *= 0.5
                    continue
                }
                let prevTMu = tmu
                let prevPt = br.points.last
                z = res.z
                mu = res.mu
                st = res.state
                mask = res.fixedMask
                tw = twNew
                tmu = tmuNew

                let isFoldStep = (prevPt != nil) && (prevTMu * tmu < 0.0)
                let pt = makeActiveSetBranchPoint(
                    model: model, z: z, mu: mu, state: st, fixedMask: mask, tMu: tmu,
                    computeH1: options.computeH1, trackedEigsCount: options.trackedEigsCount
                )
                let finalPt = isFoldStep
                    ? BranchPoint(
                        mu: pt.mu, w: pt.w, energy: pt.energy, force: pt.force,
                        ampS: pt.ampS, kappaRaw: pt.kappaRaw, kappaH1: pt.kappaH1,
                        nNeg: pt.nNeg, tMu: pt.tMu, isFold: true,
                        lowestEigs: pt.lowestEigs, extra: pt.extra
                    )
                    : pt
                br.points.append(finalPt)
                if isFoldStep {
                    br.folds.append(finalPt)
                }
                if let p0 = prevPt, p0.extra.dE.isFinite && finalPt.extra.dE.isFinite,
                   (p0.extra.dE * finalPt.extra.dE < 0.0) {
                    br.maxwells.append(finalPt)
                }
                accepted = true

                // Stop cleanly if branch returns to purely elastic alpha == 0 (AT1 corner mu_e!)
                if pt.extra.maxDamage < 1e-4 && br.points.count >= 4 {
                    br.reconnected = true
                    br.stopReason = "elastic_threshold"
                    return br
                }

                if res.iters <= 5 { ds = min(dsMax, ds * 1.25) }
                else if res.iters >= 10 { ds = max(dsMin, ds * 0.7) }
                break
            }
            if !accepted {
                br.stopReason = "step_failed"
                break
            }
        }
        return br
    }

    /// Full Reversible AT1 exploration handling BOTH Pham–Marigo regimes:
    /// - Short domain (`Lx < 2.565 * ell`): smooth interior bifurcation above `mu_e`
    /// - Standard fracture domain (`Lx >= 2.565 * ell`): subcritical cone snap-back from `mu_e`
    public static func runReversibleAT1Exploration(
        model: PhaseFieldFracture2DModel,
        options: ExplorerOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil
    ) -> BifurcationTree {
        let t0 = Date()
        var tree = BifurcationTree()
        let mesh = model.mesh
        let muLo = max(0.0, min(options.continuation.muMin, options.continuation.muMax))
        let muHi = max(muLo + 1e-3, max(options.continuation.muMin, options.continuation.muMax))
        let muE = model.elasticThresholdMu
        let alphaLower = model.initialNotchAlphaLowerBound()

        // 1. Sample homogeneous AT1 branch (alpha = 0 for mu <= mu_e, alpha_hom(mu) for mu > mu_e)
        if model.hasTrivialBranch {
            onProgress?(ExplorationProgress(fraction: 0.08, statusText: "Sampling AT1 homogeneous branch (μₑ = \(String(format: "%.3f", muE)))...", branchesFound: 0, secondaryBPsFound: 0))
            let nTriv = 100
            for i in 0..<nTriv {
                if Task.isCancelled { break }
                let mu = muLo + (muHi - muLo) * Double(i) / Double(max(1, nTriv - 1))
                let zH = model.homogeneousState(mu: mu)
                let stH = model.evalState(wFree: zH, mu: mu, needJac: true)
                if stH.valid, case .sparse(let kH) = stH.stiffness {
                    let maskH = computeCoupledActiveMask(
                        model: model, zFree: zH, residual: stH.residual, stiffness: kH, alphaLower: alphaLower
                    ).fixedMask
                    tree.trivialSamples.append(makeActiveSetBranchPoint(
                        model: model, z: zH, mu: mu, state: stH, fixedMask: maskH, tMu: 1.0,
                        computeH1: options.continuation.computeH1, trackedEigsCount: options.continuation.trackedEigsCount
                    ))
                }
            }
        }

        // 2. Seed a localized nonnegative crack state just above mu_e (or at muInit) via AM+PDAS
        let muSpan = max(1e-3, muHi - muLo)
        let rawSeed = muE.isFinite ? (muE * 1.06) : (muLo + 0.5 * muSpan)
        let muSeed = min(muHi - 0.05 * muSpan, max(muLo + 0.05 * muSpan, rawSeed))
        onProgress?(ExplorationProgress(fraction: 0.20, statusText: "Seeding AT1 localized crack state via AM + PDAS...", branchesFound: 0, secondaryBPsFound: 0))

        var zBump = model.homogeneousState(mu: muSeed)
        let xc = mesh.xMin + 0.5 * mesh.lx
        let yc = mesh.yMin + 0.5 * mesh.ly
        let invEll = 1.0 / max(1e-5, model.ell)
        let preferYBand = abs(model.e0_22) > abs(model.e0_11) * 1.15
        let isPureShear = abs(model.e0_g12) > max(abs(model.e0_11), abs(model.e0_22))
        for nd in 0..<mesh.nNodes {
            let dx = (mesh.nodeX[nd] - xc) * invEll
            let dy = (mesh.nodeY[nd] - yc) * invEll
            let bump: Double
            if isPureShear {
                let dDiag = (dx - dy) * 0.7071067811865475
                bump = 0.35 * exp(-0.5 * dDiag * dDiag)
            } else if preferYBand {
                bump = 0.35 * exp(-0.5 * dy * dy) * (0.85 + 0.15 * exp(-0.5 * dx * dx))
            } else {
                bump = 0.35 * exp(-0.5 * dx * dx) * (0.85 + 0.15 * exp(-0.5 * dy * dy))
            }
            let da = mesh.alphaNodeToCoupled[nd]
            zBump[da] = min(1.0, max(alphaLower[nd], max(zBump[da], bump)))
        }
        let (zSeed, stSeed, maskSeed) = solveFixedMuAM(
            model: model, zInit: zBump, alphaLower: alphaLower, mu: muSeed
        )

        let seedFluct = zip(zSeed, model.homogeneousState(mu: muSeed)).map(-)
        let seedAmp = model.normS(seedFluct)
        if stSeed.valid && seedAmp < 1e-3 && model.hasTrivialBranch && muE.isFinite && muE < muHi {
            // Short-domain Pham-Marigo regime (Lx < 2.565*ell): homogeneous state is stable right above mu_e;
            // fall back to smooth bifurcation scan above mu_e!
            let scanLo = max(muLo, muE + 1e-4)
            var shortOpts = options
            shortOpts.muScanMin = scanLo
            shortOpts.muScanMax = muHi
            return RecursiveExplorer.explore(model: model, options: shortOpts, onProgress: onProgress)
        }

        if stSeed.valid {
            let zeroW = [Double](repeating: 0.0, count: mesh.nFree)
            if let (twPlus, tmuPlus) = computeTangentPDAS(
                model: model, state: stSeed, fixedMask: maskSeed,
                prevTW: zeroW, prevTMu: 1.0, thetaMu: options.continuation.thetaMu
            ) {
                onProgress?(ExplorationProgress(fraction: 0.35, statusText: "Tracing AT1 crack branch backward (snap-back toward μₑ)...", branchesFound: 0, secondaryBPsFound: 0))
                let brBack = traceAT1BranchPDAS(
                    model: model, zStart: zSeed, muStart: muSeed,
                    tWStart: twPlus.map { -$0 }, tMuStart: -tmuPlus,
                    alphaLower: alphaLower, label: "AT1 Crack (PDAS-Keller)",
                    options: options.continuation
                )
                onProgress?(ExplorationProgress(fraction: 0.68, statusText: "Tracing AT1 crack branch forward...", branchesFound: 1, secondaryBPsFound: 0))
                let brFwd = traceAT1BranchPDAS(
                    model: model, zStart: zSeed, muStart: muSeed,
                    tWStart: twPlus, tMuStart: tmuPlus,
                    alphaLower: alphaLower, label: "AT1 Crack (PDAS-Keller)",
                    options: options.continuation
                )
                // Stitch backward (reversed with negated tMu!) + forward into one continuous AT1 crack branch
                var combined = Branch(label: "AT1 Crack (PDAS-Keller)", depth: 1, modeN: 1, sign: 1, muStart: muE.isFinite ? muE : muLo)
                let revBack: [BranchPoint] = brBack.points.reversed().map { pt in
                    BranchPoint(
                        mu: pt.mu, w: pt.w, energy: pt.energy, force: pt.force,
                        ampS: pt.ampS, kappaRaw: pt.kappaRaw, kappaH1: pt.kappaH1,
                        nNeg: pt.nNeg, tMu: -pt.tMu, isFold: pt.isFold,
                        lowestEigs: pt.lowestEigs, extra: pt.extra
                    )
                }
                combined.points = revBack
                if brFwd.points.count > 1 {
                    combined.points.append(contentsOf: brFwd.points.dropFirst())
                }
                combined.folds = brBack.folds.reversed() + brFwd.folds
                combined.maxwells = brBack.maxwells.reversed() + brFwd.maxwells
                combined.reconnected = brBack.reconnected
                combined.stopReason = brFwd.stopReason
                tree.branches.append(combined)
            }
        }

        tree.elapsedSeconds = Date().timeIntervalSince(t0)
        return tree
    }

    // MARK: - 5. 5-DOF Coupled Bilayer PDAS Solver

    /// Pack film `(uFilm, alphaNodes)` and substrate `uSub` vectors into a 5-DOF coupled vector `zFree`.
    public static func packBilayerCoupled(
        model: BilayerFracture2DModel,
        uFilm: [Double],
        alphaNodes: [Double],
        uSub: [Double]
    ) -> [Double] {
        var z = [Double](repeating: 0.0, count: model.nFreeDOFs)
        let fMesh = model.film.mesh
        for i in 0..<fMesh.nFreeU {
            z[fMesh.uSubToCoupled[i]] = uFilm[i]
        }
        for nd in 0..<fMesh.nNodes {
            z[fMesh.alphaNodeToCoupled[nd]] = alphaNodes[nd]
        }
        let nf = model.nFilmDOFs
        for j in 0..<model.nSubDOFs {
            z[nf + j] = uSub[j]
        }
        return z
    }

    /// Unpack a 5-DOF coupled vector `zFree` into `(uFilm, alphaNodes, uSub)`.
    public static func unpackBilayerCoupled(
        model: BilayerFracture2DModel,
        zFree: [Double]
    ) -> (uFilm: [Double], alphaNodes: [Double], uSub: [Double]) {
        let fMesh = model.film.mesh
        var uFilm = [Double](repeating: 0.0, count: fMesh.nFreeU)
        var alpha = [Double](repeating: 0.0, count: fMesh.nNodes)
        var uSub = [Double](repeating: 0.0, count: model.nSubDOFs)
        for i in 0..<fMesh.nFreeU {
            uFilm[i] = zFree[fMesh.uSubToCoupled[i]]
        }
        for nd in 0..<fMesh.nNodes {
            alpha[nd] = zFree[fMesh.alphaNodeToCoupled[nd]]
        }
        let nf = model.nFilmDOFs
        for j in 0..<model.nSubDOFs {
            uSub[j] = zFree[nf + j]
        }
        return (uFilm, alpha, uSub)
    }

    /// Solve the joint 4-DOF mechanical subproblem `(w^f, w^s)` at fixed `alphaNodes` via exact damped Newton
    /// with escalating Levenberg-Marquardt regularization for `H_s == 0` / `H_int == 0` flat plastic modes.
    public static func solveBilayerMechanicalFixedAlpha(
        model: BilayerFracture2DModel,
        uFilmInit: [Double],
        uSubInit: [Double],
        alphaNodes: [Double],
        mu: Double,
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory? = nil,
        maxNewton: Int = 25,
        tol: Double = 1e-10
    ) -> (uFilm: [Double], uSub: [Double]) {
        let nUf = model.film.mesh.nFreeU
        let nUs = model.nSubDOFs
        let nU = nUf + nUs
        guard nU > 0 else { return (uFilmInit, uSubInit) }

        var u = [Double](repeating: 0.0, count: nU)
        for i in 0..<nUf { u[i] = uFilmInit[i] }
        for j in 0..<nUs { u[nUf + j] = uSubInit[j] }

        let isLinearU = (model.film.material.split == .isotropic
            && !model.substrate.isPlastic
            && model.interfacePlasticity == .linearElastic)
        let maxIt = isLinearU ? 2 : max(maxNewton, 25)
        let modulusScale = max(model.film.material.youngE, model.substrate.thicknessRatio * model.substrate.youngE)
        let effTol = tol * max(1.0, min(1e4, modulusScale))

        func dotVec(_ a: [Double], _ b: [Double]) -> Double {
            var s = 0.0
            for i in 0..<a.count { s += a[i] * b[i] }
            return s
        }

        func solveRegularizedDirection(kUU: SparseSymmetricCSC, negR: [Double], shift: Double) -> [Double]? {
            var kReg = kUU
            if shift > 0.0 {
                for iu in 0..<kReg.n {
                    kReg.values[kReg.pattern.diagOffsets[iu]] += shift
                }
            }
            guard let cand = AccelerateLA.solveSymmetric(.sparse(kReg), rhs: negR),
                  cand.allSatisfy(\.isFinite) else { return nil }
            return cand
        }

        for _ in 0..<maxIt {
            let uF = Array(u[0..<nUf])
            let uS = Array(u[nUf..<nU])
            let (rU, kUU, e0) = model.evalMechanicalSubproblem(
                uFilm: uF, uSub: uS, alphaNodes: alphaNodes, mu: mu,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory, preconditionerFloor: false
            )
            guard e0.isFinite, rU.allSatisfy(\.isFinite) else { break }
            let maxR = rU.reduce(0.0) { max($0, abs($1)) }
            if maxR < effTol { break }

            let negR = rU.map { -$0 }
            let diagScale = max(model.kInt, kUU.maxAbsDiagonal())
            var usedReg = false
            var duOpt = AccelerateLA.solveSymmetric(.sparse(kUU), rhs: negR)
            if let cand = duOpt, cand.allSatisfy(\.isFinite), (isLinearU || dotVec(rU, cand) < 0.0) {
                duOpt = cand
            } else {
                duOpt = nil
                usedReg = true
                for factor in [1e-6, 1e-3, 1e-1] {
                    let reg = max(1e-10, factor * diagScale)
                    if let cand = solveRegularizedDirection(kUU: kUU, negR: negR, shift: reg),
                       dotVec(rU, cand) < 0.0 {
                        duOpt = cand
                        break
                    }
                }
            }
            guard let du = duOpt else { break }

            if isLinearU && !usedReg {
                for i in 0..<nU { u[i] += du[i] }
                break
            }

            func backtrack(_ dir: [Double]) -> [Double]? {
                var step = 1.0
                for _ in 0..<10 {
                    let uTry = zip(u, dir).map { $0 + step * $1 }
                    let (_, _, eTry) = model.evalMechanicalSubproblem(
                        uFilm: Array(uTry[0..<nUf]),
                        uSub: Array(uTry[nUf..<nU]),
                        alphaNodes: alphaNodes, mu: mu,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                        preconditionerFloor: false, needJac: false
                    )
                    if eTry.isFinite && eTry <= e0 + 1e-12 * max(1e-12, abs(e0)) {
                        return uTry
                    }
                    step *= 0.5
                }
                return nil
            }

            if let uNext = backtrack(du) {
                u = uNext
            } else if !usedReg {
                var recovered: [Double]? = nil
                for factor in [1e-6, 1e-3, 1e-1] {
                    let reg = max(1e-10, factor * diagScale)
                    if let regDir = solveRegularizedDirection(kUU: kUU, negR: negR, shift: reg),
                       dotVec(rU, regDir) < 0.0,
                       let uNext = backtrack(regDir) {
                        recovered = uNext
                        break
                    }
                }
                guard let uNext = recovered else { break }
                u = uNext
            } else {
                break
            }
        }
        return (Array(u[0..<nUf]), Array(u[nUf..<nU]))
    }

    /// Monolithic 5-DOF PDAS polish at fixed `mu` with Jacobian-free energy-decreasing backtracking.
    public static func polishMonolithicPDASBilayer(
        model: BilayerFracture2DModel,
        zInit: [Double],
        alphaLower: [Double],
        mu: Double,
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory? = nil,
        maxIter: Int = 8,
        tol: Double = 1e-9
    ) -> (z: [Double], state: EvalState, fixedMask: [Bool]) {
        let fMesh = model.film.mesh
        var z = zInit
        for nd in 0..<fMesh.nNodes {
            let da = fMesh.alphaNodeToCoupled[nd]
            z[da] = min(1.0, max(alphaLower[nd], z[da]))
        }

        var st = model.evalState(
            wFree: z, mu: mu, needJac: true,
            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
        )
        guard st.valid, case .sparse = st.stiffness else {
            return (z, st, [Bool](repeating: false, count: model.nFreeDOFs))
        }
        var lastMask = [Bool](repeating: false, count: model.nFreeDOFs)
        let modulusScale = max(model.film.material.youngE, model.substrate.thicknessRatio * model.substrate.youngE)
        let effTol = tol * max(1.0, min(1e4, modulusScale))

        for _ in 0..<maxIter {
            guard case .sparse(let kCur) = st.stiffness else { break }
            let (mask, actL, actU, maxFreeR) = model.computeCoupledActiveMaskDetailed(
                zFree: z, residual: st.residual, stiffness: kCur, alphaLower: alphaLower
            )
            lastMask = mask
            var movedBound = false
            for i in 0..<model.nFilmDOFs {
                let nd = fMesh.coupledToAlphaNode[i]
                if nd >= 0 {
                    if actL[i] && abs(z[i] - alphaLower[nd]) > 1e-13 {
                        z[i] = alphaLower[nd]; movedBound = true
                    } else if actU[i] && abs(z[i] - 1.0) > 1e-13 {
                        z[i] = 1.0; movedBound = true
                    }
                }
            }
            if movedBound {
                st = model.evalState(
                    wFree: z, mu: mu, needJac: true,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                )
                guard st.valid else { break }
            }
            if maxFreeR < effTol && !movedBound {
                return (z, st, lastMask)
            }
            guard case .sparse(let kSolve) = st.stiffness else { break }
            let negR = st.residual.map { -$0 }
            var dzOpt = AccelerateLA.solveSparseFixed(kSolve, rhs: negR, fixedMask: mask)
            if dzOpt == nil || !(dzOpt!.allSatisfy(\.isFinite)) {
                var kReg = kSolve
                let regD = max(1e-10, 1e-8 * max(model.kInt, kSolve.maxAbsDiagonal()))
                for i in 0..<kReg.n where !mask[i] {
                    kReg.values[kReg.pattern.diagOffsets[i]] += regD
                }
                dzOpt = AccelerateLA.solveSparseFixed(kReg, rhs: negR, fixedMask: mask)
            }
            guard let dz = dzOpt, dz.allSatisfy(\.isFinite) else { break }

            // Jacobian-free backtracking line search (only assemble coupled tangent once accepted)
            var step = 1.0
            var acceptedZ: [Double]? = nil
            for _ in 0..<6 {
                var zTry = zip(z, dz).map { $0 + step * $1 }
                for nd in 0..<fMesh.nNodes {
                    let da = fMesh.alphaNodeToCoupled[nd]
                    zTry[da] = min(1.0, max(alphaLower[nd], zTry[da]))
                }
                let geTry = model.evalEnergyAndGradient(
                    zFree: zTry, mu: mu,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                )
                if geTry.valid && geTry.energy <= st.energy + 1e-12 * max(1e-12, abs(st.energy)) {
                    acceptedZ = zTry
                    break
                }
                step *= 0.5
            }
            guard let zNext = acceptedZ else { break }
            z = zNext
            st = model.evalState(
                wFree: z, mu: mu, needJac: true,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
            )
            guard st.valid else { break }
        }
        if st.valid, case .sparse(let kFin) = st.stiffness {
            lastMask = model.computeCoupledActiveMaskDetailed(
                zFree: z, residual: st.residual, stiffness: kFin, alphaLower: alphaLower
            ).fixedMask
        }
        return (z, st, lastMask)
    }

    private static func solveBilayerFixedMuAMImpl(
        model: BilayerFracture2DModel,
        zInit: [Double],
        alphaLower: [Double],
        mu: Double,
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory? = nil,
        maxAMIter: Int = 120,
        tol: Double = 1e-6,
        loadStep: Int = 0,
        outerPass: Int = 0,
        trace: InnerTraceCollector? = nil
    ) -> (z: [Double], state: EvalState, fixedMask: [Bool]) {
        let fMesh = model.film.mesh
        var (uFilm, alpha, uSub) = unpackBilayerCoupled(model: model, zFree: zInit)
        for nd in 0..<fMesh.nNodes {
            alpha[nd] = min(1.0, max(alphaLower[nd], alpha[nd]))
        }

        for iter in 0..<maxAMIter {
            if Task.isCancelled { break }
            let (uFilmNext, uSubNext) = solveBilayerMechanicalFixedAlpha(
                model: model,
                uFilmInit: uFilm, uSubInit: uSub, alphaNodes: alpha, mu: mu,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
            )
            let aNext: [Double]
            if model.film.damageLaw.isStandardQuadraticAT1OrAT2 {
                let (H, rhs) = model.film.assembleDamageQuadraticSubproblem(uSub: uFilmNext, mu: mu)
                aNext = solveDamagePDAS(H: H, rhs: rhs, aInit: alpha, lower: alphaLower, upper: 1.0)
            } else {
                aNext = solveDamageNonlinearPDAS(
                    n: fMesh.nNodes,
                    aInit: alpha,
                    lower: alphaLower,
                    upper: 1.0,
                    evalSubproblem: { aCand, spdFloor, floorScale in
                        model.film.evalDamageSubproblem(
                            alphaNodes: aCand, uSub: uFilmNext, mu: mu,
                            spdFloor: spdFloor, minReactionFloorScale: floorScale
                        )
                    },
                    evalEnergyOnly: { aCand in
                        let zTry = packBilayerCoupled(model: model, uFilm: uFilmNext, alphaNodes: aCand, uSub: uSubNext)
                        let ge = model.evalEnergyAndGradient(
                            zFree: zTry, mu: mu,
                            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                            computeDiagnostics: false
                        )
                        return ge.valid ? ge.energy : .infinity
                    }
                )
            }

            var maxDA = 0.0
            for nd in 0..<fMesh.nNodes {
                let d = abs(aNext[nd] - alpha[nd])
                if d > maxDA { maxDA = d }
            }
            var maxDUFilm = 0.0
            for i in 0..<uFilmNext.count {
                let d = abs(uFilmNext[i] - uFilm[i])
                if d > maxDUFilm { maxDUFilm = d }
            }
            var maxDUSub = 0.0
            for j in 0..<uSubNext.count {
                let d = abs(uSubNext[j] - uSub[j])
                if d > maxDUSub { maxDUSub = d }
            }
            uFilm = uFilmNext
            uSub = uSubNext
            alpha = aNext

            let stepDiff = max(maxDA, max(maxDUFilm, maxDUSub))
            let convergedAM = (stepDiff < tol && iter >= 1)
            if let trace, trace.isActive {
                trace.totalFEvalsCount += 1
                let zStep = packBilayerCoupled(model: model, uFilm: uFilm, alphaNodes: alpha, uSub: uSub)
                let geStep = model.evalEnergyAndGradient(
                    zFree: zStep, mu: mu, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                )
                trace.recordBilayerStep(
                    model: model,
                    loadStep: loadStep,
                    mu: mu,
                    outerPass: outerPass,
                    innerIter: iter,
                    funcEvals: trace.totalFEvalsCount,
                    energy: geStep.valid ? geStep.energy : .nan,
                    alEnergy: geStep.valid ? geStep.energy : .nan,
                    gradNorm: stepDiff,
                    gammaAL: 0.0,
                    z: zStep,
                    alphaLower: alphaLower,
                    subPlasticHistory: subPlasticHistory,
                    intSlipHistory: intSlipHistory,
                    intactStress11: geStep.valid ? geStep.intactStress11 : .nan,
                    intactStress22: geStep.valid ? geStep.intactStress22 : .nan,
                    intactVonMises: geStep.valid ? geStep.intactVonMises : .nan,
                    intactStress11Std: geStep.valid ? geStep.intactStress11Std : .nan,
                    intactStress22Std: geStep.valid ? geStep.intactStress22Std : .nan,
                    intactVonMisesStd: geStep.valid ? geStep.intactVonMisesStd : .nan,
                    intactAreaFraction: geStep.valid ? geStep.intactAreaFraction : .nan,
                    forceFrame: convergedAM
                )
            }
            if convergedAM { break }
        }

        let zAM = packBilayerCoupled(model: model, uFilm: uFilm, alphaNodes: alpha, uSub: uSub)
        let pol = polishMonolithicPDASBilayer(
            model: model, zInit: zAM, alphaLower: alphaLower, mu: mu,
            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
        )
        if let trace, trace.isActive, pol.state.valid {
            trace.totalFEvalsCount += 1
            var maxProjRes = 0.0
            for i in 0..<min(pol.z.count, pol.state.residual.count) where i >= pol.fixedMask.count || !pol.fixedMask[i] {
                let ar = abs(pol.state.residual[i])
                if ar > maxProjRes { maxProjRes = ar }
            }
            trace.recordBilayerStep(
                model: model,
                loadStep: loadStep,
                mu: mu,
                outerPass: outerPass + 1,
                innerIter: 0,
                funcEvals: trace.totalFEvalsCount,
                energy: pol.state.energy,
                alEnergy: pol.state.energy,
                gradNorm: maxProjRes,
                gammaAL: 0.0,
                z: pol.z,
                alphaLower: alphaLower,
                subPlasticHistory: subPlasticHistory,
                intSlipHistory: intSlipHistory,
                intactStress11: pol.state.extra.intactStress11,
                intactStress22: pol.state.extra.intactStress22,
                intactVonMises: pol.state.extra.intactVonMises,
                intactStress11Std: pol.state.extra.intactStress11Std,
                intactStress22Std: pol.state.extra.intactStress22Std,
                intactVonMisesStd: pol.state.extra.intactVonMisesStd,
                intactAreaFraction: pol.state.extra.intactAreaFraction,
                forceFrame: true
            )
        }
        return pol
    }

    static func makeBilayerActiveSetBranchPoint(
        model: BilayerFracture2DModel,
        z: [Double],
        mu: Double,
        state: EvalState,
        fixedMask: [Bool],
        alphaLower: [Double],
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory?,
        substrateSlip: [Float]?,
        substratePlasticStrain: [Float]?,
        substrateVonMises: [Float]?,
        escapeEigenmode: [Float]? = nil,
        escapeLambda1: Double? = nil,
        escapeNNeg: Int? = nil,
        precomputedInc: IncrementalStabilityResult?,
        enableConicStability: Bool = true,
        tMu: Double,
        computeH1: Bool,
        trackedEigsCount: Int
    ) -> BranchPoint {
        _ = alphaLower
        _ = subPlasticHistory
        _ = intSlipHistory
        _ = enableConicStability
        let zHom = model.homogeneousState(mu: mu)
        let fluct = zip(z, zHom).map(-)
        let ampS = model.normS(fluct)
        guard state.valid, case .sparse(let kFull) = state.stiffness else {
            return BranchPoint(
                mu: mu, w: z, energy: state.energy, force: state.force, ampS: ampS,
                kappaRaw: .nan, kappaH1: .nan, nNeg: -1, tMu: tMu, isFold: false,
                lowestEigs: [], extra: state.extra,
                substrateSlip: substrateSlip, substratePlasticStrain: substratePlasticStrain, substrateVonMises: substrateVonMises,
                escapeEigenmode: escapeEigenmode, escapeLambda1: escapeLambda1, escapeNNeg: escapeNNeg
            )
        }
        let freeCount = fixedMask.reduce(0) { $0 + ($1 ? 0 : 1) }
        let fixedDiag = max(1e6, 1e3 * kFull.maxAbsDiagonal())
        let kRedEig = kFull.withFixedDOFs(fixedMask, diagonal: fixedDiag)

        var nNegExact: Int
        let vals: [Double]
        if let preInc = precomputedInc, !preInc.eigenvalues.isEmpty, preInc.nNeg >= 0 {
            nNegExact = preInc.nNeg
            vals = preInc.eigenvalues
        } else if kFull.n > 1500 {
            let kQuery = min(max(trackedEigsCount, 6), max(1, freeCount))
            let spec = AccelerateLA.lowestSparseEigenpairsCholeskyShift(
                kRedEig, k: kQuery, fixedMask: fixedMask, fixedDiagCutoff: fixedDiag,
                computeVectors: model.supportsGoldstoneTranslation && ampS > 1e-3
            )
            nNegExact = spec.nNeg
            vals = spec.eigenvalues
            if nNegExact > 0, model.supportsGoldstoneTranslation, ampS > 1e-3, !vals.isEmpty, !spec.eigenvectors.isEmpty {
                nNegExact = PhaseFieldStabilityAnalyzer.neutralizePeriodicGoldstoneModes(
                    model: model, z: z, fixedMask: fixedMask, vals: vals, vecs: spec.eigenvectors, nNeg: nNegExact
                ).nNeg
            }
        } else {
            let kRedInertia = kFull.withFixedDOFs(fixedMask, diagonal: 1.0)
            nNegExact = AccelerateLA.countNegativeEigenvalues(.sparse(kRedInertia)) ?? -1
            let kQuery = min(max(trackedEigsCount, 4), max(1, freeCount))
            let (valsRaw, _) = AccelerateLA.smallestEigenpairs(.sparse(kRedEig), k: kQuery, computeVectors: false)
            vals = valsRaw.filter { $0 < 0.5 * fixedDiag }

            if nNegExact > 0, model.supportsGoldstoneTranslation, ampS > 1e-3, !vals.isEmpty {
                let refPos = vals.first(where: { $0 > 1e-10 }) ?? 0.0
                let tinyTol = max(1e-5, 1e-3 * refPos)
                let checkCount = min(nNegExact, vals.count)
                if (0..<checkCount).contains(where: { vals[$0] < 0.0 && abs(vals[$0]) < tinyTol }) {
                    let (_, vecs) = AccelerateLA.smallestEigenpairs(.sparse(kRedEig), k: checkCount, computeVectors: true)
                    nNegExact = PhaseFieldStabilityAnalyzer.neutralizePeriodicGoldstoneModes(
                        model: model, z: z, fixedMask: fixedMask, vals: vals, vecs: vecs, nNeg: nNegExact
                    ).nNeg
                }
            }
        }

        let kappaRaw = vals.first ?? .nan
        let kappaH1: Double
        if computeH1, case .sparse(let sFull) = model.metricMatrix {
            let sRedEig = sFull.withFixedDOFs(fixedMask, diagonal: 1.0)
            let h1Val = AccelerateLA.smallestGeneralizedEigenvalue(.sparse(kRedEig), metric: .sparse(sRedEig))
            kappaH1 = (h1Val.isFinite && h1Val < 0.5 * fixedDiag) ? h1Val : kappaRaw
        } else {
            kappaH1 = kappaRaw
        }
        return BranchPoint(
            mu: mu, w: z, energy: state.energy, force: state.force, ampS: ampS,
            kappaRaw: kappaRaw, kappaH1: kappaH1, nNeg: nNegExact, tMu: tMu, isFold: false,
            lowestEigs: vals, extra: state.extra,
            substrateSlip: substrateSlip,
            substratePlasticStrain: substratePlasticStrain,
            substrateVonMises: substrateVonMises,
            escapeEigenmode: escapeEigenmode,
            escapeLambda1: escapeLambda1,
            escapeNNeg: escapeNNeg
        )
    }

    /// Run a complete quasi-static PDAS evolution `muMin -> muMax` for the 5-DOF Coupled Bilayer model
    /// (`BilayerFracture2DModel`) using joint `(w^f, w^s)` Newton + exact damage PDAS + 5-DOF Conic Stability Escape.
    public static func runBilayerPDAS(
        model: BilayerFracture2DModel,
        options: ExplorerOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil
    ) -> BifurcationTree {
        runBilayerPDASWithTrace(model: model, options: options, onProgress: onProgress).tree
    }

    public static func runBilayerPDASWithTrace(
        model: BilayerFracture2DModel,
        options: ExplorerOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil,
        onInnerEvent: (@Sendable (InnerStepLiveEvent) -> Void)? = nil
    ) -> (tree: BifurcationTree, innerRecords: [InnerIterationRecord], innerFrames: [InnerMinimizationFrame]) {
        let t0 = Date()
        var tree = BifurcationTree()
        let film = model.film
        let fMesh = film.mesh

        let muLo = max(0.0, min(options.continuation.muMin, options.continuation.muMax))
        let muHi = max(muLo + 1e-3, max(options.continuation.muMin, options.continuation.muMax))

        let notchLower = film.initialNotchAlphaLowerBound()
        var alphaLower = notchLower
        var zCur = model.homogeneousState(mu: muLo)
        for nd in 0..<fMesh.nNodes {
            let da = fMesh.alphaNodeToCoupled[nd]
            zCur[da] = max(alphaLower[nd], zCur[da])
        }

        let pfTag = film.damageLaw.isStandardQuadraticAT1OrAT2
            ? ((film.pfKind == .at1) ? "AT1" : "AT2")
            : film.damageLaw.shortBadge
        let irrevDesc: String
        if !film.irreversible {
            irrevDesc = "Reversible"
        } else if film.irreversibilityMode == .crackSetThreshold {
            irrevDesc = "Irreversible (α ≥ 0.95)"
        } else {
            irrevDesc = "Irreversible (α̇ ≥ 0)"
        }
        var branch = Branch(
            label: "Bilayer5DOF \(pfTag) \(irrevDesc) PDAS",
            depth: 1, modeN: 1, sign: 1, muStart: muLo
        )

        let nSteps: Int
        if let explicitSteps = options.irreversibleLoadSteps {
            nSteps = max(4, min(5000, explicitSteps))
        } else {
            let rawSteps = Int(round((muHi - muLo) / max(1e-5, options.continuation.dsInit)))
            nSteps = max(4, min(max(4, options.continuation.maxSteps), min(5000, rawSteps)))
        }
        var muPrev = muLo
        var subPlasticHistory = model.hasPlasticContinuumSubstrate
            ? model.makeZeroSubstratePlasticHistory()
            : J2PlasticHistory2D.zero(nGaussPoints: 0)
        var intSlipHistory: SubstratePlasticHistory? = model.usesPlasticSubstrateHistory
            ? model.makeZeroInterfaceSlipHistory()
            : nil

        let trace = (options.recordInnerHistory || (options.emitLiveInnerStates && onInnerEvent != nil))
            ? InnerTraceCollector(
                recordHistory: options.recordInnerHistory,
                emitLive: options.emitLiveInnerStates && onInnerEvent != nil,
                frameStride: options.innerFrameStride,
                onLive: onInnerEvent
            )
            : nil

        for stepIdx in 0...nSteps {
            if Task.isCancelled {
                branch.stopReason = "cancelled"
                break
            }
            let muCur = (stepIdx == nSteps)
                ? muHi
                : (muLo + (muHi - muLo) * Double(stepIdx) / Double(nSteps))
            let frac = Double(stepIdx) / Double(max(1, nSteps))
            onProgress?(ExplorationProgress(
                fraction: 0.05 + 0.90 * frac,
                statusText: String(format: "Bilayer 5-DOF %@ PDAS step %d/%d (%@ = %.3f)...", pfTag, stepIdx, nSteps, model.parameterLabel, muCur),
                branchesFound: 1,
                secondaryBPsFound: 0
            ))

            var (zSol, stSol, maskSol) = solveBilayerFixedMuAMImpl(
                model: model, zInit: zCur, alphaLower: alphaLower, mu: muCur,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                loadStep: stepIdx, outerPass: 0, trace: trace
            )
            // Warm-start midpoint retry (strictly WITHOUT committing history or alphaLower at muMid)
            if !stSol.valid && stepIdx > 0 {
                let muMid = 0.5 * (muPrev + muCur)
                let (zMid, stMid, _) = solveBilayerFixedMuAMImpl(
                    model: model, zInit: zCur, alphaLower: alphaLower, mu: muMid,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                    loadStep: stepIdx, outerPass: 1, trace: trace
                )
                if stMid.valid {
                    (zSol, stSol, maskSol) = solveBilayerFixedMuAMImpl(
                        model: model, zInit: zMid, alphaLower: alphaLower, mu: muCur,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                        loadStep: stepIdx, outerPass: 2, trace: trace
                    )
                }
            }

            // León Baldelli & Maurini (2021) Algorithm 2 + Algorithm 3 incremental stability continuation (5-DOF Bilayer)
            var acceptedIncForZSol: IncrementalStabilityResult? = nil
            var capturedEscapeInc: IncrementalStabilityResult? = nil
            if options.enableDiscreteConicStability && stSol.valid {
                for round in 0..<3 {
                    acceptedIncForZSol = nil
                    let inc = model.evalIncrementalStability(
                        zFree: zSol, mu: muCur, state: stSol, alphaLower: alphaLower,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                        kEigenpairs: max(options.continuation.trackedEigsCount, 6),
                        computeSpectrumWhenStable: true
                    )
                    if inc.isIncrementallyStable {
                        acceptedIncForZSol = inc
                        break
                    }

                    var maxAlphaCur = 0.0
                    for nd in 0..<fMesh.nNodes {
                        let a = zSol[fMesh.alphaNodeToCoupled[nd]]
                        if a > maxAlphaCur { maxAlphaCur = a }
                    }
                    let headroom = max(0.05, 1.0 - maxAlphaCur)
                    var escaped = false

                    if let stepOpt = PhaseFieldStabilityAnalyzer.findOptimalEigenmodeStep(
                        zStar: zSol,
                        modeCoupled: inc.modeCoupled,
                        modeDeltaAlpha: inc.modeDeltaAlpha,
                        alphaLower: alphaLower,
                        alphaNodeToCoupled: fMesh.alphaNodeToCoupled,
                        energyStar: stSol.energy,
                        evalEnergy: { zCand in
                            let ge = model.evalEnergyAndGradient(
                                zFree: zCand, mu: muCur, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                            )
                            return ge.valid ? ge.energy : .infinity
                        }
                    ) {
                        var zSeed = stepOpt.zPerturbed
                        let (uF0, aP0, uS0) = unpackBilayerCoupled(model: model, zFree: zSeed)
                        let (uF1, uS1) = solveBilayerMechanicalFixedAlpha(
                            model: model, uFilmInit: uF0, uSubInit: uS0, alphaNodes: aP0, mu: muCur,
                            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                        )
                        let zRelax = packBilayerCoupled(model: model, uFilm: uF1, alphaNodes: aP0, uSub: uS1)
                        let geRelax = model.evalEnergyAndGradient(
                            zFree: zRelax, mu: muCur, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                        )
                        if geRelax.valid && geRelax.energy < stepOpt.energyPerturbed {
                            zSeed = zRelax
                        }
                        let (zCand, stCand, maskCand) = solveBilayerFixedMuAMImpl(
                            model: model, zInit: zSeed, alphaLower: alphaLower, mu: muCur,
                            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                            loadStep: stepIdx, outerPass: 3 + round, trace: trace
                        )
                        if stCand.valid && stCand.energy < stSol.energy - 1e-9 {
                            zSol = zCand
                            stSol = stCand
                            maskSol = maskCand
                            escaped = true
                        } else if !stepOpt.usedClippedFallback && abs(stepOpt.hOpt) < 0.02 * headroom {
                            for sgn in [1.0, -1.0] where !escaped {
                                for scale in [0.25, 0.10] {
                                    let eps = sgn * headroom * scale
                                    var zClip = zip(zSol, inc.modeCoupled).map { $0 + eps * $1 }
                                    for nd in 0..<fMesh.nNodes {
                                        let da = fMesh.alphaNodeToCoupled[nd]
                                        zClip[da] = min(1.0, max(alphaLower[nd], zClip[da]))
                                    }
                                    let (uC0, aC0, uSC0) = unpackBilayerCoupled(model: model, zFree: zClip)
                                    let (uC1, uSC1) = solveBilayerMechanicalFixedAlpha(
                                        model: model, uFilmInit: uC0, uSubInit: uSC0, alphaNodes: aC0, mu: muCur,
                                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                                    )
                                    let zCRelax = packBilayerCoupled(model: model, uFilm: uC1, alphaNodes: aC0, uSub: uSC1)
                                    let geCRelax = model.evalEnergyAndGradient(
                                        zFree: zCRelax, mu: muCur, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                                    )
                                    guard geCRelax.valid && geCRelax.energy < stSol.energy - 1e-11 else { continue }
                                    let (zCCand, stCCand, maskCCand) = solveBilayerFixedMuAMImpl(
                                        model: model, zInit: zCRelax, alphaLower: alphaLower, mu: muCur,
                                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                                        loadStep: stepIdx, outerPass: 3 + round, trace: trace
                                    )
                                    if stCCand.valid && stCCand.energy < stSol.energy - 1e-9 {
                                        zSol = zCCand
                                        stSol = stCCand
                                        maskSol = maskCCand
                                        escaped = true
                                        break
                                    }
                                }
                            }
                        }
                    }

                    if !escaped {
                        for sgn in [1.0, -1.0] where !escaped {
                            var zNarrow = zSol
                            for nd in 0..<fMesh.nNodes {
                                let da = fMesh.alphaNodeToCoupled[nd]
                                let posPart = max(0.0, sgn * inc.modeDeltaAlpha[nd])
                                let ridge = posPart * posPart * posPart
                                let aNew = zSol[da] + 0.9 * (1.0 - zSol[da]) * ridge
                                zNarrow[da] = min(1.0, max(alphaLower[nd], aNew))
                            }
                            let (zCand, stCand, maskCand) = solveBilayerFixedMuAMImpl(
                                model: model, zInit: zNarrow, alphaLower: alphaLower, mu: muCur,
                                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                                maxAMIter: 90, loadStep: stepIdx, outerPass: 6 + round, trace: trace
                            )
                            if stCand.valid && stCand.energy < stSol.energy - 1e-9 {
                                zSol = zCand
                                stSol = stCand
                                maskSol = maskCand
                                escaped = true
                            }
                        }
                    }
                    if escaped && capturedEscapeInc == nil && !inc.modeDeltaAlpha.isEmpty {
                        capturedEscapeInc = inc
                    }
                    if !escaped {
                        acceptedIncForZSol = inc
                        break
                    }
                }
            }

            guard stSol.valid else {
                branch.stopReason = "eval_failed"
                break
            }

            // Accept step, snapshot pre-step histories, ratchet alphaLower if irreversible, and commit histories ONCE
            let preStepAlphaLower = alphaLower
            let preStepSubHistory = subPlasticHistory
            let preStepIntHistory = intSlipHistory
            muPrev = muCur
            zCur = zSol
            if film.irreversible {
                switch film.irreversibilityMode {
                case .monotoneEverywhere:
                    for nd in 0..<fMesh.nNodes {
                        let da = fMesh.alphaNodeToCoupled[nd]
                        let aNew = min(1.0, max(alphaLower[nd], zCur[da]))
                        alphaLower[nd] = aNew
                        zCur[da] = aNew
                    }
                case .crackSetThreshold:
                    for nd in 0..<fMesh.nNodes {
                        let da = fMesh.alphaNodeToCoupled[nd]
                        let aNew = min(1.0, max(alphaLower[nd], zCur[da]))
                        zCur[da] = aNew
                        if aNew >= film.crackLockThreshold {
                            alphaLower[nd] = max(alphaLower[nd], aNew)
                        }
                    }
                }
            } else {
                for nd in 0..<fMesh.nNodes {
                    let da = fMesh.alphaNodeToCoupled[nd]
                    zCur[da] = min(1.0, max(alphaLower[nd], zCur[da]))
                }
            }

            let subFields = model.nodalSubstrateFields(
                zFree: zCur, mu: muCur,
                subPlasticHistory: preStepSubHistory,
                intSlipHistory: preStepIntHistory
            )
            if model.hasPlasticContinuumSubstrate || model.usesPlasticSubstrateHistory {
                let committed = model.commitHistory(
                    zFree: zCur, mu: muCur,
                    subPlasticHistory: preStepSubHistory,
                    intSlipHistory: preStepIntHistory
                )
                subPlasticHistory = committed.substrate
                intSlipHistory = committed.interface
            }

            let bp = makeBilayerActiveSetBranchPoint(
                model: model, z: zCur, mu: muCur, state: stSol, fixedMask: maskSol,
                alphaLower: preStepAlphaLower, subPlasticHistory: preStepSubHistory, intSlipHistory: preStepIntHistory,
                substrateSlip: subFields.slip, substratePlasticStrain: subFields.plasticStrain, substrateVonMises: subFields.vonMises,
                escapeEigenmode: capturedEscapeInc.map { $0.modeDeltaAlpha.map(Float.init) },
                escapeLambda1: capturedEscapeInc?.eigenvalues.first,
                escapeNNeg: capturedEscapeInc?.nNeg,
                precomputedInc: acceptedIncForZSol,
                enableConicStability: options.enableDiscreteConicStability,
                tMu: 1.0, computeH1: options.continuation.computeH1,
                trackedEigsCount: options.continuation.trackedEigsCount
            )
            branch.points.append(bp)
            trace?.emitCompletedBranchPoint(bp, loadStep: stepIdx)
        }

        if branch.stopReason.isEmpty {
            branch.stopReason = "mu_bounds"
        }
        tree.branches.append(branch)
        tree.elapsedSeconds = Date().timeIntervalSince(t0)
        return (tree, trace?.records ?? [], trace?.frames ?? [])
    }

    /// Non-mutating fixed-load 5-DOF bilayer Alternating Minimization probe relaxation for Spectral Stability Studio.
    public static func probeBilayerFixedMuAM(
        model: BilayerFracture2DModel,
        mu: Double,
        zInit: [Double],
        alphaLower: [Double],
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil,
        maxAMIter: Int = 80,
        tol: Double = 1e-7
    ) -> (z: [Double], energy: Double, force: Double, converged: Bool) {
        let subHist = subPlasticHistory ?? model.makeZeroSubstratePlasticHistory()
        let res = solveBilayerFixedMuAMImpl(
            model: model, zInit: zInit, alphaLower: alphaLower, mu: mu,
            subPlasticHistory: subHist, intSlipHistory: intSlipHistory,
            maxAMIter: maxAMIter, tol: tol
        )
        var maxProjRes = Double.infinity
        if res.state.valid,
           res.state.energy.isFinite,
           res.state.force.isFinite,
           !res.z.isEmpty,
           res.state.residual.count == res.z.count {
            maxProjRes = 0.0
            for i in 0..<res.z.count where i >= res.fixedMask.count || !res.fixedMask[i] {
                let ar = abs(res.state.residual[i])
                if !ar.isFinite {
                    maxProjRes = .infinity
                    break
                }
                if ar > maxProjRes { maxProjRes = ar }
            }
        }
        let didConverge = res.state.valid && !Task.isCancelled && maxProjRes <= max(1e-4, 100.0 * tol)
        return (res.z, res.state.energy, res.state.force, didConverge)
    }
}
