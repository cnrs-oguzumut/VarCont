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
        if model.pfKind == .at1 {
            return runReversibleAT1Exploration(model: model, options: options, onProgress: onProgress)
        }
        // Reversible AT2: smooth unconstrained monolithic Keller continuation + recursive tree!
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

    /// Solve the displacement subproblem at fixed `alphaNodes` via damped Newton (1 step for Isotropic, 2-6 for Amor/Miehe).
    public static func solveDisplacementFixedAlpha(
        model: PhaseFieldFracture2DModel,
        uInit: [Double],
        alphaNodes: [Double],
        mu: Double,
        maxNewton: Int = 12,
        tol: Double = 1e-10
    ) -> [Double] {
        var u = uInit
        guard model.mesh.nFreeU > 0 else { return u }
        let maxIt = (model.material.split == .isotropic) ? 2 : maxNewton
        for _ in 0..<maxIt {
            let (rU, kUU, e0) = model.evalDisplacementSubproblem(uSub: u, alphaNodes: alphaNodes, mu: mu)
            let maxR = rU.reduce(0.0) { max($0, abs($1)) }
            if maxR < tol { break }
            let negR = rU.map { -$0 }
            guard let du = AccelerateLA.solveSymmetric(.sparse(kUU), rhs: negR) else { break }
            // Backtracking line search for Amor/Miehe non-smoothness
            var step = 1.0
            var accepted = false
            for _ in 0..<6 {
                let uTry = zip(u, du).map { $0 + step * $1 }
                if model.material.split == .isotropic {
                    u = uTry
                    accepted = true
                    break
                }
                let (_, _, eTry) = model.evalDisplacementSubproblem(uSub: uTry, alphaNodes: alphaNodes, mu: mu)
                if eTry <= e0 + 1e-12 * max(1.0, abs(e0)) {
                    u = uTry
                    accepted = true
                    break
                }
                step *= 0.5
            }
            if !accepted { break }
            if model.material.split == .isotropic { break }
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
        maxIter: Int = 8,
        tol: Double = 1e-9
    ) -> (z: [Double], state: EvalState, fixedMask: [Bool]) {
        var z = zInit
        let mesh = model.mesh
        for nd in 0..<mesh.nNodes {
            let da = mesh.alphaNodeToCoupled[nd]
            z[da] = min(1.0, max(alphaLower[nd], z[da]))
        }

        var st = model.evalState(wFree: z, mu: mu, needJac: true)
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
                st = model.evalState(wFree: z, mu: mu, needJac: true)
                guard st.valid else { break }
            }
            if maxFreeR < tol && !movedBound {
                return (z, st, lastMask)
            }
            guard case .sparse(let kSolve) = st.stiffness else { break }
            let negR = st.residual.map { -$0 }
            guard let dz = AccelerateLA.solveSparseFixed(kSolve, rhs: negR, fixedMask: mask) else { break }

            // Energy-decreasing backtracking line search (prevents monolithic jump onto higher-energy saddle)
            var step = 1.0
            var improved = false
            for _ in 0..<6 {
                var zTry = zip(z, dz).map { $0 + step * $1 }
                for nd in 0..<mesh.nNodes {
                    let da = mesh.alphaNodeToCoupled[nd]
                    zTry[da] = min(1.0, max(alphaLower[nd], zTry[da]))
                }
                let stTry = model.evalState(wFree: zTry, mu: mu, needJac: true)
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
        maxAMIter: Int = 120,
        tol: Double = 1e-6
    ) -> (z: [Double], state: EvalState, fixedMask: [Bool]) {
        let mesh = model.mesh
        var (uSub, alpha) = unpackCoupled(mesh: mesh, zFree: zInit)
        for nd in 0..<mesh.nNodes {
            alpha[nd] = min(1.0, max(alphaLower[nd], alpha[nd]))
        }

        for iter in 0..<maxAMIter {
            if Task.isCancelled { break }
            let uNext = solveDisplacementFixedAlpha(model: model, uInit: uSub, alphaNodes: alpha, mu: mu)
            let (H, rhs) = model.assembleDamageQuadraticSubproblem(uSub: uNext, mu: mu)
            let aNext = solveDamagePDAS(H: H, rhs: rhs, aInit: alpha, lower: alphaLower, upper: 1.0)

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

            if max(maxDA, maxDU) < tol && iter >= 1 {
                break
            }
        }

        let zAM = packCoupled(mesh: mesh, uSub: uSub, alphaNodes: alpha)
        return polishMonolithicPDAS(model: model, zInit: zAM, alphaLower: alphaLower, mu: mu)
    }

    /// Construct a `BranchPoint` using the exact reduced Sylvester inertia of `K_II` on the PDAS free set,
    /// with periodic Goldstone translation neutralization when applicable.
    static func makeActiveSetBranchPoint(
        model: PhaseFieldFracture2DModel,
        z: [Double],
        mu: Double,
        state: EvalState,
        fixedMask: [Bool],
        tMu: Double,
        computeH1: Bool,
        trackedEigsCount: Int
    ) -> BranchPoint {
        let zHom = model.homogeneousState(mu: mu)
        let fluct = zip(z, zHom).map(-)
        let ampS = model.normS(fluct)
        guard state.valid, case .sparse(let kFull) = state.stiffness else {
            return BranchPoint(
                mu: mu, w: z, energy: state.energy, force: state.force, ampS: ampS,
                kappaRaw: .nan, kappaH1: .nan, nNeg: -1, tMu: tMu, isFold: false,
                lowestEigs: [], extra: state.extra
            )
        }
        let kRedInertia = kFull.withFixedDOFs(fixedMask, diagonal: 1.0)
        var nNegExact = AccelerateLA.countNegativeEigenvalues(.sparse(kRedInertia)) ?? -1
        // Push fixed-DOF artificial eigenvalues far above the physical spectrum so smallestEigenpairs
        // and smallestGeneralizedEigenvalue report exact free-subspace K_II / (K_II, S_II) eigenvalues.
        let freeCount = fixedMask.reduce(0) { $0 + ($1 ? 0 : 1) }
        let kQuery = min(max(trackedEigsCount, 4), max(1, freeCount))
        let fixedDiag = max(1e6, 1e3 * kFull.maxAbsDiagonal())
        let kRedEig = kFull.withFixedDOFs(fixedMask, diagonal: fixedDiag)
        let (valsRaw, _) = AccelerateLA.smallestEigenpairs(.sparse(kRedEig), k: kQuery, computeVectors: false)
        let vals = valsRaw.filter { $0 < 0.5 * fixedDiag }

        if nNegExact > 0, model.supportsGoldstoneTranslation, ampS > 1e-3, !vals.isEmpty {
            let rawTrans = model.translationModes(of: z)
            var qTrans: [[Double]] = []
            for raw in rawTrans {
                var g = raw
                for i in 0..<g.count where fixedMask[i] { g[i] = 0.0 }
                for q in qTrans {
                    let c = model.dotS(g, q)
                    for i in 0..<g.count { g[i] -= c * q[i] }
                }
                let ng = model.normS(g)
                if ng > 1e-8 {
                    let inv = 1.0 / ng
                    for i in 0..<g.count { g[i] *= inv }
                    qTrans.append(g)
                }
            }
            if !qTrans.isEmpty {
                let refPos = vals.first(where: { $0 > 1e-10 }) ?? 0.0
                let tinyTol = max(1e-5, 1e-3 * refPos)
                let checkCount = min(nNegExact, vals.count)
                let hasTinyNeg = (0..<checkCount).contains { vals[$0] < 0.0 && abs(vals[$0]) < tinyTol }
                if hasTinyNeg {
                    let (_, vecs) = AccelerateLA.smallestEigenpairs(.sparse(kRedEig), k: checkCount, computeVectors: true)
                    var neutralized = 0
                    for j in 0..<min(checkCount, vecs.count) {
                        guard neutralized < qTrans.count else { break }
                        guard vals[j] < 0.0 && abs(vals[j]) < tinyTol else { continue }
                        var vj = vecs[j]
                        for i in 0..<vj.count where fixedMask[i] { vj[i] = 0.0 }
                        let normV = model.normS(vj)
                        guard normV > 1e-12 else { continue }
                        var projSq = 0.0
                        for q in qTrans {
                            let c = model.dotS(vj, q)
                            projSq += c * c
                        }
                        if sqrt(max(0.0, projSq)) / normV > 0.85 {
                            neutralized += 1
                        }
                    }
                    nNegExact = max(0, nNegExact - neutralized)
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
            lowestEigs: vals, extra: state.extra
        )
    }

    // MARK: - 3. Irreversible Quasi-Static Evolution Engine (alpha_dot >= 0 + Stability Escape)

    public static func runIrreversibleEvolution(
        model: PhaseFieldFracture2DModel,
        options: ExplorerOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil
    ) -> BifurcationTree {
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

        let pfTag = (model.pfKind == .at1) ? "AT1" : "AT2"
        let irrevDesc = (model.irreversibilityMode == .crackSetThreshold) ? "Irreversible (α ≥ 0.95)" : "Irreversible (α̇ ≥ 0)"
        var branch = Branch(
            label: "\(pfTag) \(irrevDesc)",
            depth: 1,
            modeN: 1,
            sign: 1,
            muStart: muLo
        )

        let nBaseSteps = max(24, min(140, Int(ceil((muHi - muLo) / max(0.01, options.continuation.dsInit)))))
        var dMu = (muHi - muLo) / Double(nBaseSteps)
        let dMuMin = max(1e-4, dMu * 0.05)
        let dMuMax = dMu * 1.5
        var muCur = muLo
        var muPrev = muLo
        var stepIdx = 0
        let maxTotalSteps = max(260, options.continuation.maxSteps)

        while muCur <= muHi + 1e-9 && stepIdx < maxTotalSteps {
            if Task.isCancelled {
                branch.stopReason = "cancelled"
                break
            }
            let frac = (muCur - muLo) / max(1e-9, muHi - muLo)
            onProgress?(ExplorationProgress(
                fraction: 0.05 + 0.90 * min(1.0, max(0.0, frac)),
                statusText: String(format: "Irreversible %@ step %d (ε̄ = %.3f)...", model.pfKind == .at1 ? "AT1" : "AT2", stepIdx, muCur),
                branchesFound: 1,
                secondaryBPsFound: 0
            ))

            var (zSol, stSol, maskSol) = solveFixedMuAM(
                model: model, zInit: zCur, alphaLower: alphaLower, mu: muCur
            )

            // Variational second-order stability escape: if the converged state has a strictly negative
            // reduced Hessian eigenvalue (e.g. defect-free homogeneous branch losing stability),
            // construct an unclipped feasible energy-decreasing step along the unstable eigenmode v0
            // (so E(z_pert) < E(z_sol) strictly by Taylor's theorem) and re-converge AM+PDAS!
            if stSol.valid {
                for _ in 0..<3 {
                    guard case .sparse(let kCheck) = stSol.stiffness else { break }
                    let kRed = kCheck.withFixedDOFs(maskSol)
                    guard let nNeg = AccelerateLA.countNegativeEigenvalues(.sparse(kRed)), nNeg > 0 else { break }
                    let (eVals, eVecs) = AccelerateLA.smallestEigenpairs(.sparse(kRed), k: 1, computeVectors: true)
                    guard let lam0 = eVals.first, lam0 < -1e-7, var v0 = eVecs.first else { break }
                    model.canonicalizeEigenvectorSign(&v0)

                    // Normalize v0 by max(|v0_alpha|) when nonzero, else full infinity norm
                    var vAlphaInf = 0.0
                    for nd in 0..<mesh.nNodes {
                        let da = mesh.alphaNodeToCoupled[nd]
                        let av = abs(v0[da])
                        if av > vAlphaInf { vAlphaInf = av }
                    }
                    let vScale = vAlphaInf > 1e-10 ? vAlphaInf : v0.reduce(0.0) { max($0, abs($1)) }
                    guard vScale > 1e-12 else { break }
                    for i in 0..<v0.count { v0[i] /= vScale }

                    // Compute exact unclipped headroom along +v0 and -v0 on all free alpha DOFs
                    func maxUnclippedEps(sign sgn: Double) -> Double {
                        var epsCap = 0.25
                        for nd in 0..<mesh.nNodes {
                            let da = mesh.alphaNodeToCoupled[nd]
                            if maskSol[da] { continue }
                            let stepA = sgn * v0[da]
                            if stepA < -1e-14 {
                                let room = max(0.0, zSol[da] - alphaLower[nd])
                                epsCap = min(epsCap, 0.85 * room / (-stepA))
                            } else if stepA > 1e-14 {
                                let room = max(0.0, 1.0 - zSol[da])
                                epsCap = min(epsCap, 0.85 * room / stepA)
                            }
                        }
                        return epsCap
                    }

                    var escaped = false
                    for sgn in [1.0, -1.0] {
                        let epsSafe = maxUnclippedEps(sign: sgn)
                        // 1. Try unclipped linear eigenmode descent first (exact for smooth saddles)
                        var epsLadder: [Double] = []
                        if epsSafe > 1e-6 {
                            epsLadder.append(epsSafe)
                            epsLadder.append(0.35 * epsSafe)
                        }
                        for eps in epsLadder {
                            var zPert = zip(zSol, v0).map { $0 + sgn * eps * $1 }
                            for nd in 0..<mesh.nNodes {
                                let da = mesh.alphaNodeToCoupled[nd]
                                zPert[da] = min(1.0, max(alphaLower[nd], zPert[da]))
                            }
                            let (uP0, aP0) = unpackCoupled(mesh: mesh, zFree: zPert)
                            let uP1 = solveDisplacementFixedAlpha(model: model, uInit: uP0, alphaNodes: aP0, mu: muCur)
                            let zRelax = packCoupled(mesh: mesh, uSub: uP1, alphaNodes: aP0)
                            let stRelax = model.evalState(wFree: zRelax, mu: muCur, needJac: false)
                            guard stRelax.valid && stRelax.energy < stSol.energy - 1e-11 else { continue }
                            let (zCand, stCand, maskCand) = solveFixedMuAM(
                                model: model, zInit: zRelax, alphaLower: alphaLower, mu: muCur
                            )
                            if stCand.valid && stCand.energy < stSol.energy - 1e-9 {
                                zSol = zCand
                                stSol = stCand
                                maskSol = maskCand
                                escaped = true
                                break
                            }
                        }
                        if escaped { break }

                        // 2. Focused narrow crack-band seed along the peak ridge of sgn * v0_alpha
                        // (escapes subcritical nucleation barriers & Amor/Miehe tr == 0 kinks where a wide sine
                        // wave has higher initial energy than a narrow ell-wide crack, accepting strictly iff converged E drops!)
                        var zNarrow = zSol
                        for nd in 0..<mesh.nNodes {
                            let da = mesh.alphaNodeToCoupled[nd]
                            let posPart = max(0.0, sgn * v0[da])
                            let ridge = posPart * posPart * posPart * posPart
                            let aNew = zSol[da] + 0.9 * (1.0 - zSol[da]) * ridge
                            zNarrow[da] = min(1.0, max(alphaLower[nd], aNew))
                        }
                        let (zCand, stCand, maskCand) = solveFixedMuAM(
                            model: model, zInit: zNarrow, alphaLower: alphaLower, mu: muCur, maxAMIter: 90
                        )
                        if stCand.valid && stCand.energy < stSol.energy - 1e-9 {
                            zSol = zCand
                            stSol = stCand
                            maskSol = maskCand
                            escaped = true
                            break
                        }
                    }
                    if !escaped { break }
                }
            }

            // Adaptive step halving if a huge damage jump occurred (never stepping below muPrev!)
            var maxDeltaA = 0.0
            for nd in 0..<mesh.nNodes {
                let da = zSol[mesh.alphaNodeToCoupled[nd]] - alphaLower[nd]
                if da > maxDeltaA { maxDeltaA = da }
            }
            let actualStep = muCur - muPrev
            if stepIdx > 0 && maxDeltaA > 0.35 && actualStep > dMuMin * 1.5 {
                dMu = max(dMuMin, actualStep * 0.4)
                muCur = muPrev + dMu
                continue
            }

            // Accept step & update irreversible lower bound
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

            if stSol.valid {
                branch.points.append(makeActiveSetBranchPoint(
                    model: model, z: zCur, mu: muCur, state: stSol, fixedMask: maskSol,
                    tMu: 1.0, computeH1: options.continuation.computeH1,
                    trackedEigsCount: options.continuation.trackedEigsCount
                ))
            }

            if abs(muCur - muHi) < 1e-9 { break }
            if maxDeltaA < 0.04 {
                dMu = min(dMuMax, dMu * 1.2)
            }
            muCur = min(muHi, muCur + dMu)
            stepIdx += 1
        }

        if branch.stopReason.isEmpty {
            branch.stopReason = (muCur < muHi - 1e-6) ? "max_steps" : "mu_bounds"
        }
        tree.branches.append(branch)
        tree.elapsedSeconds = Date().timeIntervalSince(t0)
        return tree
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
        let xc = 0.5 * mesh.lx
        let yc = 0.5 * mesh.ly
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
}
