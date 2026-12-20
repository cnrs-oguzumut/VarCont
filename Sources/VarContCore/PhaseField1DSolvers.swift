import Foundation
import Accelerate

/// Continuation & Active-Set Solvers for 1D Phase-Field Fracture (`PhaseField1DModel`):
/// - Reversible AT2 (free, stiff, or deformable elastic substrate): delegates directly to
///   `RecursiveExplorer.explore` for full Keller pseudo-arclength continuation, folds, Maxwell
///   points, exact Morse-index stability, and recursive secondary/tertiary bifurcation trees.
/// - Irreversible AT1/AT2 (non-plastic): incremental Alternating Minimization + in-place PDAS
///   active-set solver (`solveDamagePDAS`) with reduced Sylvester inertia check.
public enum PhaseField1DSolvers {

    /// Unified exploration entry point for `ContinuationEngine` mode on `PhaseField1DModel`.
    public static func explore(
        model: PhaseField1DModel,
        options: ExplorerOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil,
        onLivePreview: (@Sendable (BifurcationTree) -> Void)? = nil
    ) -> BifurcationTree {
        if model.irreversible || model.damageLaw.requiresIrreversibility || model.usesPlasticHistory {
            return runIrreversibleEvolution(model: model, options: options, onProgress: onProgress, onLivePreview: onLivePreview)
        }
        return RecursiveExplorer.explore(model: model, options: options, onProgress: onProgress)
    }

    // MARK: - Active-Set Reduced Stability Helper

    static func computeActiveSetEigenInfo(
        stiffness: SymmetricStiffness,
        metric: SymmetricStiffness,
        fixedMask: [Bool],
        kCount: Int = 4,
        computeH1: Bool = true
    ) -> (kappaRaw: Double, kappaH1: Double, nNeg: Int, lowestEigs: [Double]) {
        switch stiffness {
        case .banded(let kb):
            let fixedDiag = max(1e6, 1e3 * kb.maxAbsDiagonal())
            let kRed = withFixedBandedDOFs(kb, fixedMask: fixedMask, diagonal: fixedDiag)
            let kInertia = withFixedBandedDOFs(kb, fixedMask: fixedMask, diagonal: 1.0)
            let nNeg = AccelerateLA.countNegativeEigenvalues(kInertia) ?? -1
            let freeCount = fixedMask.reduce(0) { $0 + ($1 ? 0 : 1) }
            let (valsRaw, _) = AccelerateLA.smallestEigenpairs(kRed, k: min(max(1, kCount), max(1, freeCount)), computeVectors: false)
            let vals = valsRaw.filter { $0 < 0.5 * fixedDiag }
            let kappaRaw = vals.first ?? .nan
            let kappaH1: Double
            if computeH1, case .banded(let sb) = metric {
                let sRed = withFixedBandedDOFs(sb, fixedMask: fixedMask, diagonal: 1.0)
                let h1 = AccelerateLA.smallestGeneralizedEigenvalue(kRed, metric: sRed)
                kappaH1 = (h1.isFinite && h1 < 0.5 * fixedDiag) ? h1 : kappaRaw
            } else {
                kappaH1 = kappaRaw
            }
            return (kappaRaw, kappaH1, nNeg, vals)

        case .sparse(let ks):
            let fixedDiag = max(1e6, 1e3 * ks.maxAbsDiagonal())
            let kRed = ks.withFixedDOFs(fixedMask, diagonal: fixedDiag)
            let kInertia = ks.withFixedDOFs(fixedMask, diagonal: 1.0)
            let nNeg = AccelerateLA.countNegativeEigenvalues(.sparse(kInertia)) ?? -1
            let freeCount = fixedMask.reduce(0) { $0 + ($1 ? 0 : 1) }
            let (valsRaw, _) = AccelerateLA.smallestEigenpairs(.sparse(kRed), k: min(max(1, kCount), max(1, freeCount)), computeVectors: false)
            let vals = valsRaw.filter { $0 < 0.5 * fixedDiag }
            let kappaRaw = vals.first ?? .nan
            let kappaH1: Double
            if computeH1, case .sparse(let ss) = metric {
                let sRed = ss.withFixedDOFs(fixedMask, diagonal: 1.0)
                let h1 = AccelerateLA.smallestGeneralizedEigenvalue(.sparse(kRed), metric: .sparse(sRed))
                kappaH1 = (h1.isFinite && h1 < 0.5 * fixedDiag) ? h1 : kappaRaw
            } else {
                kappaH1 = kappaRaw
            }
            return (kappaRaw, kappaH1, nNeg, vals)
        }
    }

    private static func withFixedBandedDOFs(
        _ mat: UpperBandedMatrix,
        fixedMask: [Bool],
        diagonal: Double
    ) -> UpperBandedMatrix {
        let n = mat.n
        var out = UpperBandedMatrix(n: n, bw: mat.bw)
        for j in 0..<n {
            if j < fixedMask.count && fixedMask[j] {
                out[j, j] = diagonal
                continue
            }
            let iStart = max(0, j - mat.bw)
            for i in iStart...j {
                if i < fixedMask.count && fixedMask[i] { continue }
                out[i, j] = mat[i, j]
            }
        }
        return out
    }

    // MARK: - Irreversible Incremental AM + Exact PDAS Continuation

    private static func solveFixedMuAM(
        model: PhaseField1DModel,
        zInit: [Double],
        alphaLower: [Double],
        mu: Double,
        subHistory: PlasticHistory1D? = nil,
        intHistory: InterfaceSlipHistory1D? = nil,
        maxAMIter: Int = 60,
        tol: Double = 1e-8
    ) -> (z: [Double], state: EvalState, fixedMask: [Bool]) {
        var z = zInit
        let fm = model.mesh
        let nNodes = fm.nNodes
        let invCwEll = 1.0 / (model.damageLaw.cw * model.ell)
        let ellOverCw = model.ell / model.damageLaw.cw

        for nd in 0..<nNodes {
            let da = fm.alphaNodeToCoupled[nd]
            z[da] = min(1.0, max(alphaLower[nd], z[da]))
        }

        // Fixed displacement solve via sparse/banded sub-blocks with Armijo backtracking
        func solveDisplacementStep(_ curZ: inout [Double]) -> Bool {
            let st = model.evalState(
                wFree: curZ, mu: mu, needJac: true,
                subPlasticHistory: subHistory, intSlipHistory: intHistory
            )
            guard st.valid, let stiff = st.stiffness else {
                return false
            }
            var fixedU = [Bool](repeating: false, count: model.nFreeDOFs)
            for nd in 0..<nNodes { fixedU[fm.alphaNodeToCoupled[nd]] = true }
            let active = (0..<model.nFreeDOFs).filter { !fixedU[$0] }
            guard !active.isEmpty else { return true }
            let rhs = st.residual.map { -$0 }
            guard let dw = AccelerateLA.solveSymmetric(stiff, rhs: rhs, active: active) else {
                return false
            }
            var step = 1.0
            for _ in 0..<8 {
                var cand = curZ
                for idx in active { cand[idx] += step * dw[idx] }
                let stCand = model.evalState(
                    wFree: cand, mu: mu, needJac: false,
                    subPlasticHistory: subHistory, intSlipHistory: intHistory
                )
                if stCand.valid && stCand.energy <= st.energy + 1e-10 {
                    curZ = cand
                    return true
                }
                step *= 0.5
            }
            return false
        }

        // Exact convex quadratic damage QP solve via in-place PDAS (or damped Newton-PDAS for general g, w)
        func solveAlphaStep(_ curZ: inout [Double]) {
            let faDOF = fm.alphaDOF
            let aInit = (0..<nNodes).map { curZ[faDOF[$0]] }
            guard model.damageLaw.isStandardQuadraticAT1OrAT2 else {
                let zFixedU = curZ
                let aSol = PhaseFieldSolvers.solveDamageNonlinearPDAS(
                    n: nNodes,
                    aInit: aInit,
                    lower: alphaLower,
                    upper: 1.0,
                    evalSubproblem: { aCand, spdFloor, floorScale in
                        model.evalDamageSubproblem1D(
                            alphaNodes: aCand, zFull: zFixedU, mu: mu,
                            spdFloor: spdFloor, minReactionFloorScale: floorScale
                        )
                    },
                    evalEnergyOnly: { aCand in
                        var zTry = zFixedU
                        for nd in 0..<nNodes { zTry[faDOF[nd]] = aCand[nd] }
                        let ge = model.evalEnergyAndGradient(
                            zFree: zTry, mu: mu, subPlasticHistory: subHistory, intSlipHistory: intHistory
                        )
                        return ge.valid ? ge.energy : .infinity
                    }
                )
                for nd in 0..<nNodes { curZ[faDOF[nd]] = aSol[nd] }
                return
            }

            var H = SparseSymmetricCSC(pattern: fm.patternAlpha)
            var rhs = [Double](repeating: 0.0, count: nNodes)
            let fuDOF = fm.uDOF
            var maxPsiP = 0.0

            for ei in 0..<fm.elements.count {
                let elem = fm.elements[ei]
                let gcE = model.gcElem[ei]
                let n0 = elem.leftNode, n1 = elem.rightNode
                let wf0 = fuDOF[n0] >= 0 ? curZ[fuDOF[n0]] : 0.0
                let wf1 = fuDOF[n1] >= 0 ? curZ[fuDOF[n1]] : 0.0
                let cGradA = 2.0 * gcE * ellOverCw
                let cMassBase = (model.pfKind == .at2) ? (2.0 * gcE * invCwEll) : 0.0

                for gp in elem.gaussPoints {
                    let wt = gp.weight
                    let wfX = gp.dNdx0 * wf0 + gp.dNdx1 * wf1
                    let evF = model.evalFilmPoint(eps: mu + wfX)
                    let psiP = max(0.0, evF.psiPlus)
                    if psiP > maxPsiP { maxPsiP = psiP }
                    let diagCoeff = cMassBase + 2.0 * psiP
                    let rhsLin = 2.0 * psiP - ((model.pfKind == .at1) ? (gcE * invCwEll) : 0.0)
                    let nArr = [gp.n0, gp.n1]
                    let dArr = [gp.dNdx0, gp.dNdx1]
                    let nodesLoc = [n0, n1]
                    for i in 0..<2 {
                        rhs[nodesLoc[i]] += wt * rhsLin * nArr[i]
                        for j in i..<2 {
                            let val = wt * (cGradA * dArr[i] * dArr[j] + diagCoeff * nArr[i] * nArr[j])
                            let r = min(nodesLoc[i], nodesLoc[j]), c = max(nodesLoc[i], nodesLoc[j])
                            H[r, c] += val
                        }
                    }
                }
            }

            if model.pfKind == .at1 && maxPsiP <= 1e-14 {
                // Singular zero-psi+ Neumann/periodic AT1 Laplacian regularization
                for nd in 0..<nNodes {
                    H[nd, nd] += 1e-10 * (model.gc / max(1e-4, model.ell)) * fm.nodalWeights[nd]
                }
            }

            let aSol = PhaseFieldSolvers.solveDamagePDAS(
                H: H, rhs: rhs, aInit: aInit, lower: alphaLower, upper: 1.0, maxIter: 30, tol: 1e-11
            )
            for nd in 0..<nNodes { curZ[faDOF[nd]] = aSol[nd] }
        }

        var didConverge = false
        for iter in 0..<maxAMIter {
            if Task.isCancelled { break }
            let zPrev = z
            for _ in 0..<6 {
                let stU = model.evalState(
                    wFree: z, mu: mu, needJac: false,
                    subPlasticHistory: subHistory, intSlipHistory: intHistory
                )
                guard stU.valid else { break }
                var uRes = 0.0
                for iu in fm.uSubToCoupled { uRes = max(uRes, abs(stU.residual[iu])) }
                if model.isDeformableSubstrate {
                    for isub in model.nFilmDOFs..<model.nFreeDOFs { uRes = max(uRes, abs(stU.residual[isub])) }
                }
                if uRes < 1e-9 || !solveDisplacementStep(&z) { break }
            }
            solveAlphaStep(&z)
            var maxDelta = 0.0
            for i in 0..<z.count {
                let d = abs(z[i] - zPrev[i])
                if d > maxDelta { maxDelta = d }
            }
            if iter >= 1 && maxDelta < tol {
                didConverge = true
                break
            }
        }

        let stEnd = model.evalState(
            wFree: z, mu: mu, needJac: true,
            subPlasticHistory: subHistory, intSlipHistory: intHistory
        )
        let _ = didConverge
        let fixed: [Bool]
        if stEnd.valid, let stiff = stEnd.stiffness, stEnd.residual.count == model.nFreeDOFs {
            fixed = PhaseFieldStability1DAnalyzer.classifyInactiveDamageSet1D(
                model: model, zFree: z, residual: stEnd.residual, stiffness: stiff, alphaLower: alphaLower
            ).fixedMask
        } else {
            var fb = [Bool](repeating: false, count: model.nFreeDOFs)
            for nd in 0..<nNodes {
                let da = fm.alphaNodeToCoupled[nd]
                let a = z[da]
                if a <= alphaLower[nd] + 1e-8 || a >= 1.0 - 1e-8 { fb[da] = true }
            }
            fixed = fb
        }
        return (z, stEnd, fixed)
    }

    /// Non-mutating fixed-load Alternating Minimization probe relaxation for Spectral Stability Studio.
    public static func probeFixedMuAM(
        model: PhaseField1DModel,
        mu: Double,
        zInit: [Double],
        alphaLower: [Double],
        subHistory: PlasticHistory1D? = nil,
        intHistory: InterfaceSlipHistory1D? = nil,
        maxAMIter: Int = 80,
        tol: Double = 1e-8
    ) -> (z: [Double], energy: Double, force: Double, converged: Bool) {
        let res = solveFixedMuAM(
            model: model, zInit: zInit, alphaLower: alphaLower, mu: mu,
            subHistory: subHistory, intHistory: intHistory,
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

    public static func runIrreversibleEvolution(
        model: PhaseField1DModel,
        options: ExplorerOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil,
        onLivePreview: (@Sendable (BifurcationTree) -> Void)? = nil
    ) -> BifurcationTree {
        let t0 = Date()
        var tree = BifurcationTree()
        let muLo = (model.splitKind == .isotropic)
            ? min(options.continuation.muMin, options.continuation.muMax)
            : max(0.0, min(options.continuation.muMin, options.continuation.muMax))
        let muHi = max(muLo + 1e-3, max(options.continuation.muMin, options.continuation.muMax))

        if model.hasTrivialBranch {
            let nTriv = 80
            for i in 0..<nTriv {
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

        var alphaLower = model.initialDamageLowerBound()
        var zCur = model.homogeneousState(mu: muLo)
        for nd in 0..<model.mesh.nNodes {
            let da = model.mesh.alphaNodeToCoupled[nd]
            zCur[da] = max(alphaLower[nd], zCur[da])
        }

        var subHist: PlasticHistory1D? = model.usesSubstratePlasticHistory ? model.makeZeroSubstratePlasticHistory() : nil
        var intHist: InterfaceSlipHistory1D? = model.usesInterfaceSlipHistory ? model.makeZeroInterfaceSlipHistory() : nil

        let nSteps = options.irreversibleLoadSteps ?? max(4, min(1000, Int(round((muHi - muLo) / max(1e-4, options.continuation.dsInit)))))
        let pfTag = model.damageLaw.isStandardQuadraticAT1OrAT2
            ? ((model.pfKind == .at1) ? "AT1" : "AT2")
            : model.damageLaw.shortBadge
        var branch = Branch(label: "1D \(pfTag) PDAS Evolution", depth: 1, modeN: 1, sign: 1, muStart: muLo)

        for stepIdx in 0...nSteps {
            if Task.isCancelled { branch.stopReason = "cancelled"; break }
            let muCur = (stepIdx == nSteps) ? muHi : (muLo + (muHi - muLo) * Double(stepIdx) / Double(nSteps))
            onProgress?(ExplorationProgress(
                fraction: 0.05 + 0.90 * Double(stepIdx) / Double(max(1, nSteps)),
                statusText: String(format: "1D PDAS step %d/%d (ε̄ = %.4f)...", stepIdx, nSteps, muCur),
                branchesFound: 1, secondaryBPsFound: 0
            ))

            let preSubHist = subHist
            let preIntHist = intHist
            var (zSol, stSol, fixed) = solveFixedMuAM(
                model: model, zInit: zCur, alphaLower: alphaLower, mu: muCur,
                subHistory: preSubHist, intHistory: preIntHist
            )

            // Escape saddle on defect-free domains if instability appears (try both +/- signs)
            if !model.usesPlasticHistory, stSol.valid, let stiff = stSol.stiffness {
                let eigCheck = computeActiveSetEigenInfo(
                    stiffness: stiff, metric: model.metricMatrix, fixedMask: fixed, kCount: 4, computeH1: false
                )
                if eigCheck.nNeg > 0 {
                    let rawEig: (values: [Double], vectors: [[Double]])
                    switch stiff {
                    case .banded(let kb):
                        let kR = withFixedBandedDOFs(kb, fixedMask: fixed, diagonal: max(1e6, 1e3 * kb.maxAbsDiagonal()))
                        rawEig = AccelerateLA.smallestEigenpairs(kR, k: 1, computeVectors: true)
                    case .sparse(let ks):
                        let kR = ks.withFixedDOFs(fixed, diagonal: max(1e6, 1e3 * ks.maxAbsDiagonal()))
                        rawEig = AccelerateLA.smallestEigenpairs(.sparse(kR), k: 1, computeVectors: true)
                    }
                    if let v0 = rawEig.vectors.first, v0.count == zSol.count {
                        let sNorm = max(1e-12, model.normS(v0))
                        let kickAmp = 0.05 / sNorm
                        for sign in [1.0, -1.0] {
                            var zKick = zSol
                            for i in 0..<zSol.count { zKick[i] += sign * kickAmp * v0[i] }
                            for nd in 0..<model.mesh.nNodes {
                                let da = model.mesh.alphaNodeToCoupled[nd]
                                zKick[da] = min(1.0, max(alphaLower[nd], zKick[da]))
                            }
                            let alt = solveFixedMuAM(
                                model: model, zInit: zKick, alphaLower: alphaLower, mu: muCur,
                                subHistory: preSubHist, intHistory: preIntHist
                            )
                            if alt.state.valid && alt.state.energy < stSol.energy - 1e-10 {
                                zSol = alt.z; stSol = alt.state; fixed = alt.fixedMask
                            }
                        }
                    }
                }
            }

            if stSol.valid {
                zCur = zSol
                if model.irreversible {
                    for nd in 0..<model.mesh.nNodes {
                        let a = zCur[model.mesh.alphaNodeToCoupled[nd]]
                        if model.irreversibilityMode == .crackSetThreshold {
                            if a >= model.crackLockThreshold { alphaLower[nd] = max(alphaLower[nd], a) }
                        } else {
                            alphaLower[nd] = max(alphaLower[nd], a)
                        }
                    }
                }
                let stepPl = model.nodalPlasticFields(
                    zFree: zCur, mu: muCur, subHistory: preSubHist, intHistory: preIntHist
                )
                if let sh = preSubHist {
                    subHist = model.commitSubstrateHistory(zFree: zCur, mu: muCur, previous: sh)
                }
                if let ih = preIntHist {
                    intHist = model.commitInterfaceSlipHistory(zFree: zCur, previous: ih)
                }

                var eigInfo: (kappaRaw: Double, kappaH1: Double, nNeg: Int, lowestEigs: [Double]) = (.nan, .nan, -1, [])
                if !model.usesPlasticHistory, let stiff = stSol.stiffness {
                    eigInfo = computeActiveSetEigenInfo(
                        stiffness: stiff, metric: model.metricMatrix, fixedMask: fixed, kCount: 4,
                        computeH1: options.continuation.computeH1
                    )
                }
                let ampS = model.normS(zip(zCur, model.homogeneousState(mu: muCur)).map(-))
                branch.points.append(BranchPoint(
                    mu: muCur, w: zCur, energy: stSol.energy, force: stSol.force, ampS: ampS,
                    kappaRaw: eigInfo.kappaRaw, kappaH1: eigInfo.kappaH1, nNeg: eigInfo.nNeg,
                    tMu: 1.0, isFold: false, lowestEigs: eigInfo.lowestEigs, extra: stSol.extra,
                    substrateSlip: stepPl.slip, substratePlasticStrain: stepPl.subPlastic
                ))
                if let onLivePreview, (stepIdx % 5 == 0 || stepIdx == nSteps) {
                    var previewTree = tree
                    previewTree.branches = [branch]
                    onLivePreview(previewTree)
                }
            }
        }

        if branch.stopReason.isEmpty { branch.stopReason = "mu_bounds" }
        tree.branches.append(branch)
        tree.elapsedSeconds = Date().timeIntervalSince(t0)
        onLivePreview?(tree)
        return tree
    }
}
