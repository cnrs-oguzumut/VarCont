import Foundation
import Accelerate

/// Projected Trust-Region Newton–CG (TRON, Lin & Moré 1999) solver for 2D Vectorial Phase-Field Fracture.
///
/// Key properties:
/// - **Zero Augmented Lagrangian penalty:** damage iterates strictly satisfy `alpha in [alphaLower, 1]` by projection.
/// - **Exact monolithic second-order Hessian-vector products:** assembled once per accepted outer Newton step
///   using existing block-sparse CSC patterns (`kU`, `kUA`, `hAlpha`), with exact symmetry and signed `mu`.
/// - **Preconditioned Steihaug–Toint CG on the Cauchy free face:** tracks the exact preconditioner norm `||p||_{M_pc}`
///   via the matrix-free PCG recurrence (`v = M_pc p`, `w = M_pc d`) across all four preconditioner modes
///   (`Adaptive SPD`, `Coupled LDU`, `Fixed MTM`, reverse-Chebyshev `Geometric MG`) and escapes negative-curvature
///   saddles directly to the trust-region boundary.
public enum PhaseFieldNewtonTRSolver {

    // MARK: - Public Entrypoints

    /// Run a complete 3-DOF quasi-static load sweep `muMin -> muMax` using Projected Trust-Region Newton–CG (TRON).
    public static func runQuasiStatic(
        model: PhaseFieldFracture2DModel,
        options: PhaseFieldLBFGSOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil,
        onInnerEvent: (@Sendable (InnerStepLiveEvent) -> Void)? = nil
    ) -> (tree: BifurcationTree, stats: PhaseFieldLBFGSStats) {
        var opts = options
        opts.useNewtonTR = true
        return PhaseFieldLBFGSSolver.runQuasiStatic(
            model: model, options: opts, onProgress: onProgress, onInnerEvent: onInnerEvent
        )
    }

    /// Run a complete 5-DOF Coupled Bilayer quasi-static load sweep `muMin -> muMax` using TRON.
    public static func runBilayerQuasiStatic(
        model: BilayerFracture2DModel,
        options: PhaseFieldLBFGSOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil,
        onInnerEvent: (@Sendable (InnerStepLiveEvent) -> Void)? = nil
    ) -> (tree: BifurcationTree, stats: PhaseFieldLBFGSStats) {
        var opts = options
        opts.useNewtonTR = true
        return PhaseFieldLBFGSSolver.runBilayerQuasiStatic(
            model: model, options: opts, onProgress: onProgress, onInnerEvent: onInnerEvent
        )
    }

    /// Non-mutating fixed-load 3-DOF TRON probe relaxation for Spectral Stability Studio.
    public static func probeFixedMuTRON(
        model: PhaseFieldFracture2DModel,
        mu: Double,
        zInit: [Double],
        alphaLower: [Double],
        substrateHistory: SubstratePlasticHistory? = nil,
        options: PhaseFieldLBFGSOptions = PhaseFieldLBFGSOptions()
    ) -> (z: [Double], energy: Double, force: Double, converged: Bool) {
        var opts = options
        opts.useNewtonTR = true
        let ctx = TRONRunContext3DOF(model: model, muRef: mu, options: opts)
        let res = solveLoadStep3DOF(
            model: model, zInit: zInit, mu: mu, alphaLower: alphaLower,
            context: ctx, options: opts, substrateHistory: substrateHistory
        )
        let force = model.evalState(wFree: res.z, mu: mu, needJac: false, substrateHistory: substrateHistory).force
        return (res.z, res.baseEval.energy, force, res.converged && res.baseEval.valid)
    }

    /// Non-mutating fixed-load 5-DOF bilayer TRON probe relaxation for Spectral Stability Studio.
    public static func probeBilayerFixedMuTRON(
        model: BilayerFracture2DModel,
        mu: Double,
        zInit: [Double],
        alphaLower: [Double],
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil,
        options: PhaseFieldLBFGSOptions = PhaseFieldLBFGSOptions()
    ) -> (z: [Double], energy: Double, force: Double, converged: Bool) {
        var opts = options
        opts.useNewtonTR = true
        let subHist = subPlasticHistory ?? model.makeZeroSubstratePlasticHistory()
        let ctx = TRONRunContext5DOF(model: model, muRef: mu, options: opts)
        let res = solveLoadStep5DOF(
            model: model, zInit: zInit, mu: mu, alphaLower: alphaLower,
            context: ctx, options: opts,
            subPlasticHistory: subHist, intSlipHistory: intSlipHistory
        )
        let force = model.evalState(
            wFree: res.z, mu: mu, needJac: false,
            subPlasticHistory: subHist, intSlipHistory: intSlipHistory
        ).force
        return (res.z, res.baseEval.energy, force, res.converged && res.baseEval.valid)
    }

    // MARK: - Persistent Run Contexts

    internal final class TRONRunContext3DOF {
        let kuaPattern: SparseRectangularPattern
        let undamagedU: SparseSymmetricCSC?
        let undamagedCholU: SparseCholeskyFactor?
        let undamagedAlpha: SparseSymmetricCSC?
        let undamagedCholA: SparseCholeskyFactor?
        var cachedActiveMask: [Bool] = []
        var cachedCholA: SparseCholeskyFactor? = nil
        var totalCGIters: Int = 0
        var factorizationCount: Int = 0
        var usedGMG: Bool = false

        init(model: PhaseFieldFracture2DModel, muRef: Double, options: PhaseFieldLBFGSOptions) {
            self.kuaPattern = model.buildCouplingKuaPattern()
            if options.preconditioner == .fixedUndamagedMTM {
                let zZero = [Double](repeating: 0.0, count: model.mesh.nFree)
                let (kU0, hA0) = model.assembleBlockSPDPreconditioner(
                    zFree: zZero, mu: max(1e-3, abs(muRef)), undamaged: true
                )
                self.undamagedU = kU0
                self.undamagedAlpha = hA0
                if model.mesh.nFreeU > 0 {
                    let (fU, fA) = PhaseFieldLBFGSSolver.run2Parallel(parallel: model.mesh.nFree >= 8_192) {
                        SparseCholeskyFactor(matrix: kU0)
                    } _: {
                        SparseCholeskyFactor(matrix: hA0)
                    }
                    self.undamagedCholU = fU
                    self.undamagedCholA = fA
                    self.factorizationCount = 2
                } else {
                    self.undamagedCholU = nil
                    self.undamagedCholA = SparseCholeskyFactor(matrix: hA0)
                    self.factorizationCount = 1
                }
            } else {
                self.undamagedU = nil
                self.undamagedCholU = nil
                self.undamagedAlpha = nil
                self.undamagedCholA = nil
            }
        }
    }

    internal final class TRONRunContext5DOF {
        let kuaPattern: SparseRectangularPattern
        let undamagedMech: SparseSymmetricCSC?
        let undamagedCholMech: SparseCholeskyFactor?
        let undamagedAlpha: SparseSymmetricCSC?
        let undamagedCholA: SparseCholeskyFactor?
        var cachedActiveMask: [Bool] = []
        var cachedCholA: SparseCholeskyFactor? = nil
        var totalCGIters: Int = 0
        var factorizationCount: Int = 0
        var usedGMG: Bool = false

        init(model: BilayerFracture2DModel, muRef: Double, options: PhaseFieldLBFGSOptions) {
            self.kuaPattern = model.film.buildCouplingKuaPattern()
            let nMech = model.film.mesh.nFreeU + model.subMesh.nFreeU
            if options.preconditioner == .fixedUndamagedMTM {
                let zZero = [Double](repeating: 0.0, count: model.nFreeDOFs)
                let (kM0, hA0) = model.assembleCoupled2BlockSPDPreconditioner(
                    zFree: zZero, mu: max(1e-3, abs(muRef)), undamaged: true, preconditionerFloor: true
                )
                self.undamagedMech = kM0
                self.undamagedAlpha = hA0
                if nMech > 0 {
                    let (fM, fA) = PhaseFieldLBFGSSolver.run2Parallel(parallel: model.nFreeDOFs >= 8_192) {
                        SparseCholeskyFactor(matrix: kM0)
                    } _: {
                        SparseCholeskyFactor(matrix: hA0)
                    }
                    self.undamagedCholMech = fM
                    self.undamagedCholA = fA
                    self.factorizationCount = 2
                } else {
                    self.undamagedCholMech = nil
                    self.undamagedCholA = SparseCholeskyFactor(matrix: hA0)
                    self.factorizationCount = 1
                }
            } else {
                self.undamagedMech = nil
                self.undamagedCholMech = nil
                self.undamagedAlpha = nil
                self.undamagedCholA = nil
            }
        }
    }

    // MARK: - Block-Sparse Exact Hessian Operator Protocol

    internal protocol ExactMonolithicHessian {
        var nFree: Int { get }
        var nNodesAlpha: Int { get }
        var nMechDOFs: Int { get }
        func matVec(_ v: [Double]) -> [Double]
        func matVecFree(_ v: [Double], activeAlpha: [Bool]) -> [Double]
    }

    internal struct ExactMonolithicHessian3DOF: ExactMonolithicHessian {
        let mesh: QuadMesh2D
        let kU: SparseSymmetricCSC
        let kUA: SparseRectangularCSC
        let hAlpha: SparseSymmetricCSC

        var nFree: Int { mesh.nFree }
        var nNodesAlpha: Int { mesh.nNodes }
        var nMechDOFs: Int { mesh.nFreeU }

        func matVec(_ v: [Double]) -> [Double] {
            let nU = mesh.nFreeU
            let nA = mesh.nNodes
            var vU = [Double](repeating: 0.0, count: nU)
            for iu in 0..<nU { vU[iu] = v[mesh.uSubToCoupled[iu]] }
            var vA = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA { vA[nd] = v[mesh.alphaNodeToCoupled[nd]] }

            var yU = nU > 0 ? kU.matVec(vU) : []
            if nU > 0 {
                let kuaVa = kUA.matVec(vA)
                for iu in 0..<nU { yU[iu] += kuaVa[iu] }
            }
            var yA = hAlpha.matVec(vA)
            if nU > 0 {
                let kauVu = kUA.transposeMatVec(vU)
                for nd in 0..<nA { yA[nd] += kauVu[nd] }
            }

            var out = [Double](repeating: 0.0, count: mesh.nFree)
            for iu in 0..<nU { out[mesh.uSubToCoupled[iu]] = yU[iu] }
            for nd in 0..<nA { out[mesh.alphaNodeToCoupled[nd]] = yA[nd] }
            return out
        }

        func matVecFree(_ v: [Double], activeAlpha: [Bool]) -> [Double] {
            let nU = mesh.nFreeU
            let nA = mesh.nNodes
            var vU = [Double](repeating: 0.0, count: nU)
            for iu in 0..<nU { vU[iu] = v[mesh.uSubToCoupled[iu]] }
            var vA = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA where !activeAlpha[nd] { vA[nd] = v[mesh.alphaNodeToCoupled[nd]] }

            var yU = nU > 0 ? kU.matVec(vU) : []
            if nU > 0 {
                let kuaVa = kUA.matVec(vA)
                for iu in 0..<nU { yU[iu] += kuaVa[iu] }
            }
            var yA = hAlpha.matVec(vA)
            if nU > 0 {
                let kauVu = kUA.transposeMatVec(vU)
                for nd in 0..<nA where !activeAlpha[nd] { yA[nd] += kauVu[nd] }
            }

            var out = [Double](repeating: 0.0, count: mesh.nFree)
            for iu in 0..<nU { out[mesh.uSubToCoupled[iu]] = yU[iu] }
            for nd in 0..<nA where !activeAlpha[nd] { out[mesh.alphaNodeToCoupled[nd]] = yA[nd] }
            return out
        }
    }

    internal struct ExactMonolithicHessian5DOF: ExactMonolithicHessian {
        let filmMesh: QuadMesh2D
        let subMesh: QuadMesh2D
        let nFilm: Int
        let nFree: Int
        let kMech: SparseSymmetricCSC
        let kUA: SparseRectangularCSC
        let hAlpha: SparseSymmetricCSC

        var nNodesAlpha: Int { filmMesh.nNodes }
        var nMechDOFs: Int { filmMesh.nFreeU + subMesh.nFreeU }

        func matVec(_ v: [Double]) -> [Double] {
            let nUf = filmMesh.nFreeU
            let nUs = subMesh.nFreeU
            let nM = nUf + nUs
            let nA = filmMesh.nNodes
            var vM = [Double](repeating: 0.0, count: nM)
            for iu in 0..<nUf { vM[iu] = v[filmMesh.uSubToCoupled[iu]] }
            for iu in 0..<nUs { vM[nUf + iu] = v[nFilm + iu] }
            var vA = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA { vA[nd] = v[filmMesh.alphaNodeToCoupled[nd]] }

            var yM = nM > 0 ? kMech.matVec(vM) : []
            if nUf > 0 {
                let kuaVa = kUA.matVec(vA)
                for iu in 0..<nUf { yM[iu] += kuaVa[iu] }
            }
            var yA = hAlpha.matVec(vA)
            if nUf > 0 {
                let kauVu = kUA.transposeMatVecPrefix(vM, prefixCount: nUf)
                for nd in 0..<nA { yA[nd] += kauVu[nd] }
            }

            var out = [Double](repeating: 0.0, count: nFree)
            for iu in 0..<nUf { out[filmMesh.uSubToCoupled[iu]] = yM[iu] }
            for iu in 0..<nUs { out[nFilm + iu] = yM[nUf + iu] }
            for nd in 0..<nA { out[filmMesh.alphaNodeToCoupled[nd]] = yA[nd] }
            return out
        }

        func matVecFree(_ v: [Double], activeAlpha: [Bool]) -> [Double] {
            let nUf = filmMesh.nFreeU
            let nUs = subMesh.nFreeU
            let nM = nUf + nUs
            let nA = filmMesh.nNodes
            var vM = [Double](repeating: 0.0, count: nM)
            for iu in 0..<nUf { vM[iu] = v[filmMesh.uSubToCoupled[iu]] }
            for iu in 0..<nUs { vM[nUf + iu] = v[nFilm + iu] }
            var vA = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA where !activeAlpha[nd] { vA[nd] = v[filmMesh.alphaNodeToCoupled[nd]] }

            var yM = nM > 0 ? kMech.matVec(vM) : []
            if nUf > 0 {
                let kuaVa = kUA.matVec(vA)
                for iu in 0..<nUf { yM[iu] += kuaVa[iu] }
            }
            var yA = hAlpha.matVec(vA)
            if nUf > 0 {
                let kauVu = kUA.transposeMatVecPrefix(vM, prefixCount: nUf)
                for nd in 0..<nA where !activeAlpha[nd] { yA[nd] += kauVu[nd] }
            }

            var out = [Double](repeating: 0.0, count: nFree)
            for iu in 0..<nUf { out[filmMesh.uSubToCoupled[iu]] = yM[iu] }
            for iu in 0..<nUs { out[nFilm + iu] = yM[nUf + iu] }
            for nd in 0..<nA where !activeAlpha[nd] { out[filmMesh.alphaNodeToCoupled[nd]] = yA[nd] }
            return out
        }
    }

    // MARK: - Active-Set SPD Preconditioners (all 4 kinds)

    internal protocol ActiveSetSPDPreconditioner: AnyObject {
        func applyMechInverse(_ bU: [Double]) -> [Double]
        func alphaDiagSPD() -> [Double]
        func normMRef(_ s: [Double]) -> Double
        func applyInverseUnpinned(_ r: [Double]) -> [Double]
        func applyInverseFree(_ r: [Double], activeAlpha: [Bool]) -> [Double]
        func consumeFactorizations() -> Int
    }

    internal final class ActiveSetPreconditioner3DOF: ActiveSetSPDPreconditioner {
        let mesh: QuadMesh2D
        let kind: PhaseFieldPreconditionerKind
        let context: TRONRunContext3DOF
        let kURef: SparseSymmetricCSC
        let hARef: SparseSymmetricCSC
        let cholU: SparseCholeskyFactor?
        let cholAUnpinned: SparseCholeskyFactor
        let gmgU: StructuredBlockGMG?
        let kUA: SparseRectangularCSC?
        let usesCoupledLDU: Bool
        var cachedActiveMask: [Bool] = []
        var cholA_F: SparseCholeskyFactor? = nil
        var factorizationsDone: Int = 0
        var usedGMG: Bool { gmgU != nil }

        func consumeFactorizations() -> Int {
            let c = factorizationsDone
            factorizationsDone = 0
            return c
        }

        init(
            model: PhaseFieldFracture2DModel,
            blocks: PhaseFieldFracture2DModel.MonolithicHessianAndSPDBlocks3DOF,
            zRef: [Double],
            muRef: Double,
            substrateHistory: SubstratePlasticHistory?,
            options: PhaseFieldLBFGSOptions,
            context: TRONRunContext3DOF
        ) {
            self.mesh = model.mesh
            self.kind = options.preconditioner
            self.context = context
            let nU = mesh.nFreeU

            if kind == .fixedUndamagedMTM, let kU0 = context.undamagedU, let hA0 = context.undamagedAlpha, let cA0 = context.undamagedCholA {
                self.kURef = kU0
                self.hARef = hA0
                self.cholU = context.undamagedCholU
                self.cholAUnpinned = cA0
                self.gmgU = nil
                self.kUA = nil
                self.usesCoupledLDU = false
                return
            }

            self.kURef = blocks.kUSPD
            self.hARef = blocks.hAlphaSPD

            let gmgMin = options.gmgMinNodes ?? 16_384
            let builtGMG: StructuredBlockGMG? = (kind == .geometricMultigrid && nU > 0 && StructuredBlockGMG.isEligible(mesh: mesh, minNodes: gmgMin))
                ? StructuredBlockGMG.buildDisplacement3DOFGMG(
                    model: model, zFree: zRef, mu: muRef, undamaged: false, substrateHistory: substrateHistory
                )
                : nil
            self.gmgU = builtGMG

            if nU > 0 && builtGMG == nil {
                let kUBlk = blocks.kUSPD
                let hABlk = blocks.hAlphaSPD
                let (fU, fA) = PhaseFieldLBFGSSolver.run2Parallel(parallel: mesh.nFree >= 8_192) {
                    SparseCholeskyFactor(matrix: kUBlk)
                } _: {
                    SparseCholeskyFactor(matrix: hABlk)
                }
                self.cholU = fU
                self.cholAUnpinned = fA
                self.factorizationsDone += 2
            } else {
                self.cholU = nil
                self.cholAUnpinned = SparseCholeskyFactor(matrix: blocks.hAlphaSPD)
                self.factorizationsDone += 1
            }

            let wantLDU = (kind == .coupledLDU) && nU > 0 && builtGMG == nil
            self.usesCoupledLDU = wantLDU && blocks.kUA.values.allSatisfy(\.isFinite)
            self.kUA = self.usesCoupledLDU ? blocks.kUA : nil
        }

        private func resolveAlphaFactor(activeAlpha: [Bool]) -> SparseCholeskyFactor {
            if !activeAlpha.contains(true) {
                return cholAUnpinned
            }
            if kind == .fixedUndamagedMTM {
                if let cached = context.cachedCholA, context.cachedActiveMask == activeAlpha {
                    return cached
                }
                let pinned = hARef.withFixedDOFs(activeAlpha, diagonal: 1.0)
                let f = SparseCholeskyFactor(matrix: pinned)
                context.cachedActiveMask = activeAlpha
                context.cachedCholA = f
                self.factorizationsDone += 1
                return f
            }
            if let c = cholA_F, cachedActiveMask == activeAlpha { return c }
            let pinned = hARef.withFixedDOFs(activeAlpha, diagonal: 1.0)
            let f = SparseCholeskyFactor(matrix: pinned)
            self.cholA_F = f
            self.cachedActiveMask = activeAlpha
            self.factorizationsDone += 1
            return f
        }

        func applyMechInverse(_ bU: [Double]) -> [Double] {
            guard mesh.nFreeU > 0 else { return [] }
            if let gu = gmgU { return gu.solve(bU) }
            if let cu = cholU { return cu.solve(bU) }
            return bU
        }

        func alphaDiagSPD() -> [Double] {
            let nA = mesh.nNodes
            var diag = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA { diag[nd] = hARef.diagonal(nd) }
            return diag
        }

        func normMRef(_ s: [Double]) -> Double {
            let nU = mesh.nFreeU
            let nA = mesh.nNodes
            var q = 0.0
            if nU > 0 {
                var sU = [Double](repeating: 0.0, count: nU)
                for iu in 0..<nU { sU[iu] = s[mesh.uSubToCoupled[iu]] }
                let msU = (gmgU != nil) ? gmgU!.fineMatVec(sU) : kURef.matVec(sU)
                q += dot(sU, msU)
            }
            var sA = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA { sA[nd] = s[mesh.alphaNodeToCoupled[nd]] }
            let msA = hARef.matVec(sA)
            q += dot(sA, msA)
            return sqrt(max(0.0, q))
        }

        func applyInverseUnpinned(_ r: [Double]) -> [Double] {
            let nU = mesh.nFreeU
            let nA = mesh.nNodes
            var bU = [Double](repeating: 0.0, count: nU)
            for iu in 0..<nU { bU[iu] = r[mesh.uSubToCoupled[iu]] }
            var rA = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA { rA[nd] = r[mesh.alphaNodeToCoupled[nd]] }

            var out = [Double](repeating: 0.0, count: mesh.nFree)
            if usesCoupledLDU, let kua = kUA, let cU = cholU {
                let u0 = cU.solve(bU)
                let kAuU = kua.transposeMatVec(u0)
                for nd in 0..<nA { rA[nd] -= kAuU[nd] }
                let xA = cholAUnpinned.solve(rA)
                let corrU = cU.solve(kua.matVec(xA))
                for iu in 0..<nU { out[mesh.uSubToCoupled[iu]] = u0[iu] - corrU[iu] }
                for nd in 0..<nA { out[mesh.alphaNodeToCoupled[nd]] = xA[nd] }
                return out
            }

            let cU = cholU
            let gU = gmgU
            let cA = cholAUnpinned
            let bUCopy = bU
            let rACopy = rA
            let (yU, yA) = PhaseFieldLBFGSSolver.run2Parallel(parallel: mesh.nFree >= 16_384 && nU > 0) {
                if nU == 0 { return [Double]() }
                if let gU { return gU.solve(bUCopy) }
                if let cU { return cU.solve(bUCopy) }
                return bUCopy
            } _: {
                cA.solve(rACopy)
            }
            for iu in 0..<nU { out[mesh.uSubToCoupled[iu]] = yU[iu] }
            for nd in 0..<nA { out[mesh.alphaNodeToCoupled[nd]] = yA[nd] }
            return out
        }

        func applyInverseFree(_ r: [Double], activeAlpha: [Bool]) -> [Double] {
            let cA = resolveAlphaFactor(activeAlpha: activeAlpha)
            let nU = mesh.nFreeU
            let nA = mesh.nNodes
            var bU = [Double](repeating: 0.0, count: nU)
            for iu in 0..<nU { bU[iu] = r[mesh.uSubToCoupled[iu]] }
            var rA = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA where !activeAlpha[nd] { rA[nd] = r[mesh.alphaNodeToCoupled[nd]] }

            var out = [Double](repeating: 0.0, count: mesh.nFree)
            if usesCoupledLDU, let kua = kUA, let cU = cholU {
                let u0 = cU.solve(bU)
                let kAuU = kua.transposeMatVec(u0)
                for nd in 0..<nA {
                    rA[nd] = activeAlpha[nd] ? 0.0 : (rA[nd] - kAuU[nd])
                }
                var xA = cA.solve(rA)
                for nd in 0..<nA where activeAlpha[nd] { xA[nd] = 0.0 }
                let corrU = cU.solve(kua.matVec(xA))
                for iu in 0..<nU { out[mesh.uSubToCoupled[iu]] = u0[iu] - corrU[iu] }
                for nd in 0..<nA where !activeAlpha[nd] { out[mesh.alphaNodeToCoupled[nd]] = xA[nd] }
                return out
            }

            let cU = cholU
            let gU = gmgU
            let bUCopy = bU
            let rACopy = rA
            let (yU, yA) = PhaseFieldLBFGSSolver.run2Parallel(parallel: mesh.nFree >= 16_384 && nU > 0) {
                if nU == 0 { return [Double]() }
                if let gU { return gU.solve(bUCopy) }
                if let cU { return cU.solve(bUCopy) }
                return bUCopy
            } _: {
                cA.solve(rACopy)
            }
            for iu in 0..<nU { out[mesh.uSubToCoupled[iu]] = yU[iu] }
            for nd in 0..<nA where !activeAlpha[nd] { out[mesh.alphaNodeToCoupled[nd]] = yA[nd] }
            return out
        }
    }

    internal final class ActiveSetPreconditioner5DOF: ActiveSetSPDPreconditioner {
        let filmMesh: QuadMesh2D
        let subMesh: QuadMesh2D
        let nFilm: Int
        let nFree: Int
        let kind: PhaseFieldPreconditionerKind
        let context: TRONRunContext5DOF
        let kMechRef: SparseSymmetricCSC
        let hARef: SparseSymmetricCSC
        let cholMech: SparseCholeskyFactor?
        let cholAUnpinned: SparseCholeskyFactor
        let gmgMech: StructuredBlockGMG?
        let kUA: SparseRectangularCSC?
        let usesCoupledLDU: Bool
        var cachedActiveMask: [Bool] = []
        var cholA_F: SparseCholeskyFactor? = nil
        var factorizationsDone: Int = 0
        var usedGMG: Bool { gmgMech != nil }

        func consumeFactorizations() -> Int {
            let c = factorizationsDone
            factorizationsDone = 0
            return c
        }

        init(
            model: BilayerFracture2DModel,
            blocks: BilayerFracture2DModel.MonolithicHessianAndSPDBlocks5DOF,
            zRef: [Double],
            muRef: Double,
            subPlasticHistory: J2PlasticHistory2D?,
            intSlipHistory: SubstratePlasticHistory?,
            options: PhaseFieldLBFGSOptions,
            context: TRONRunContext5DOF
        ) {
            self.filmMesh = model.film.mesh
            self.subMesh = model.subMesh
            self.nFilm = model.nFilmDOFs
            self.nFree = model.nFreeDOFs
            self.kind = options.preconditioner
            self.context = context
            let nUf = filmMesh.nFreeU
            let nM = nUf + subMesh.nFreeU

            if kind == .fixedUndamagedMTM, let kM0 = context.undamagedMech, let hA0 = context.undamagedAlpha, let cA0 = context.undamagedCholA {
                self.kMechRef = kM0
                self.hARef = hA0
                self.cholMech = context.undamagedCholMech
                self.cholAUnpinned = cA0
                self.gmgMech = nil
                self.kUA = nil
                self.usesCoupledLDU = false
                return
            }

            self.kMechRef = blocks.kMechSPD
            self.hARef = blocks.hAlphaSPD

            let gmgMin = options.gmgMinNodes ?? 8_192
            let builtGMG: StructuredBlockGMG? = (kind == .geometricMultigrid && nM > 0 && StructuredBlockGMG.isEligibleBilayerMech(model: model, minNodes: gmgMin))
                ? StructuredBlockGMG.buildMechBilayerGMG(
                    model: model, zFree: zRef, mu: muRef, undamaged: false,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                )
                : nil
            self.gmgMech = builtGMG

            if nM > 0 && builtGMG == nil {
                let kMBlk = blocks.kMechSPD
                let hABlk = blocks.hAlphaSPD
                let (fM, fA) = PhaseFieldLBFGSSolver.run2Parallel(parallel: nFree >= 8_192) {
                    SparseCholeskyFactor(matrix: kMBlk)
                } _: {
                    SparseCholeskyFactor(matrix: hABlk)
                }
                self.cholMech = fM
                self.cholAUnpinned = fA
                self.factorizationsDone += 2
            } else {
                self.cholMech = nil
                self.cholAUnpinned = SparseCholeskyFactor(matrix: blocks.hAlphaSPD)
                self.factorizationsDone += 1
            }

            let wantLDU = (kind == .coupledLDU) && nUf > 0 && builtGMG == nil
            self.usesCoupledLDU = wantLDU && blocks.kUA.values.allSatisfy(\.isFinite)
            self.kUA = self.usesCoupledLDU ? blocks.kUA : nil
        }

        private func resolveAlphaFactor(activeAlpha: [Bool]) -> SparseCholeskyFactor {
            if !activeAlpha.contains(true) {
                return cholAUnpinned
            }
            if kind == .fixedUndamagedMTM {
                if let cached = context.cachedCholA, context.cachedActiveMask == activeAlpha {
                    return cached
                }
                let pinned = hARef.withFixedDOFs(activeAlpha, diagonal: 1.0)
                let f = SparseCholeskyFactor(matrix: pinned)
                context.cachedActiveMask = activeAlpha
                context.cachedCholA = f
                self.factorizationsDone += 1
                return f
            }
            if let c = cholA_F, cachedActiveMask == activeAlpha { return c }
            let pinned = hARef.withFixedDOFs(activeAlpha, diagonal: 1.0)
            let f = SparseCholeskyFactor(matrix: pinned)
            self.cholA_F = f
            self.cachedActiveMask = activeAlpha
            self.factorizationsDone += 1
            return f
        }

        func applyMechInverse(_ bU: [Double]) -> [Double] {
            let nM = filmMesh.nFreeU + subMesh.nFreeU
            guard nM > 0 else { return [] }
            if let gm = gmgMech { return gm.solve(bU) }
            if let cm = cholMech { return cm.solve(bU) }
            return bU
        }

        func alphaDiagSPD() -> [Double] {
            let nA = filmMesh.nNodes
            var diag = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA { diag[nd] = hARef.diagonal(nd) }
            return diag
        }

        func normMRef(_ s: [Double]) -> Double {
            let nUf = filmMesh.nFreeU
            let nUs = subMesh.nFreeU
            let nM = nUf + nUs
            let nA = filmMesh.nNodes
            var q = 0.0
            if nM > 0 {
                var sM = [Double](repeating: 0.0, count: nM)
                for iu in 0..<nUf { sM[iu] = s[filmMesh.uSubToCoupled[iu]] }
                for iu in 0..<nUs { sM[nUf + iu] = s[nFilm + iu] }
                let msM = (gmgMech != nil) ? gmgMech!.fineMatVec(sM) : kMechRef.matVec(sM)
                q += dot(sM, msM)
            }
            var sA = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA { sA[nd] = s[filmMesh.alphaNodeToCoupled[nd]] }
            let msA = hARef.matVec(sA)
            q += dot(sA, msA)
            return sqrt(max(0.0, q))
        }

        func applyInverseUnpinned(_ r: [Double]) -> [Double] {
            let nUf = filmMesh.nFreeU
            let nUs = subMesh.nFreeU
            let nM = nUf + nUs
            let nA = filmMesh.nNodes
            var bM = [Double](repeating: 0.0, count: nM)
            for iu in 0..<nUf { bM[iu] = r[filmMesh.uSubToCoupled[iu]] }
            for iu in 0..<nUs { bM[nUf + iu] = r[nFilm + iu] }
            var rA = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA { rA[nd] = r[filmMesh.alphaNodeToCoupled[nd]] }

            var out = [Double](repeating: 0.0, count: nFree)
            if usesCoupledLDU, let kua = kUA, let cM = cholMech {
                let m0 = cM.solve(bM)
                let kAuM = kua.transposeMatVecPrefix(m0, prefixCount: nUf)
                for nd in 0..<nA { rA[nd] -= kAuM[nd] }
                let xA = cholAUnpinned.solve(rA)
                let kuaXa = kua.matVec(xA)
                var rhsM = [Double](repeating: 0.0, count: nM)
                for iu in 0..<nUf { rhsM[iu] = kuaXa[iu] }
                let corrM = cM.solve(rhsM)
                for iu in 0..<nUf { out[filmMesh.uSubToCoupled[iu]] = m0[iu] - corrM[iu] }
                for iu in 0..<nUs { out[nFilm + iu] = m0[nUf + iu] - corrM[nUf + iu] }
                for nd in 0..<nA { out[filmMesh.alphaNodeToCoupled[nd]] = xA[nd] }
                return out
            }

            let cM = cholMech
            let gM = gmgMech
            let cA = cholAUnpinned
            let bMCopy = bM
            let rACopy = rA
            let (yM, yA) = PhaseFieldLBFGSSolver.run2Parallel(parallel: nFree >= 16_384 && nM > 0) {
                if nM == 0 { return [Double]() }
                if let gM { return gM.solve(bMCopy) }
                if let cM { return cM.solve(bMCopy) }
                return bMCopy
            } _: {
                cA.solve(rACopy)
            }
            for iu in 0..<nUf { out[filmMesh.uSubToCoupled[iu]] = yM[iu] }
            for iu in 0..<nUs { out[nFilm + iu] = yM[nUf + iu] }
            for nd in 0..<nA { out[filmMesh.alphaNodeToCoupled[nd]] = yA[nd] }
            return out
        }

        func applyInverseFree(_ r: [Double], activeAlpha: [Bool]) -> [Double] {
            let cA = resolveAlphaFactor(activeAlpha: activeAlpha)
            let nUf = filmMesh.nFreeU
            let nUs = subMesh.nFreeU
            let nM = nUf + nUs
            let nA = filmMesh.nNodes
            var bM = [Double](repeating: 0.0, count: nM)
            for iu in 0..<nUf { bM[iu] = r[filmMesh.uSubToCoupled[iu]] }
            for iu in 0..<nUs { bM[nUf + iu] = r[nFilm + iu] }
            var rA = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA where !activeAlpha[nd] { rA[nd] = r[filmMesh.alphaNodeToCoupled[nd]] }

            var out = [Double](repeating: 0.0, count: nFree)
            if usesCoupledLDU, let kua = kUA, let cM = cholMech {
                let m0 = cM.solve(bM)
                let kAuM = kua.transposeMatVecPrefix(m0, prefixCount: nUf)
                for nd in 0..<nA {
                    rA[nd] = activeAlpha[nd] ? 0.0 : (rA[nd] - kAuM[nd])
                }
                var xA = cA.solve(rA)
                for nd in 0..<nA where activeAlpha[nd] { xA[nd] = 0.0 }
                let kuaXa = kua.matVec(xA)
                var rhsM = [Double](repeating: 0.0, count: nM)
                for iu in 0..<nUf { rhsM[iu] = kuaXa[iu] }
                let corrM = cM.solve(rhsM)
                for iu in 0..<nUf { out[filmMesh.uSubToCoupled[iu]] = m0[iu] - corrM[iu] }
                for iu in 0..<nUs { out[nFilm + iu] = m0[nUf + iu] - corrM[nUf + iu] }
                for nd in 0..<nA where !activeAlpha[nd] { out[filmMesh.alphaNodeToCoupled[nd]] = xA[nd] }
                return out
            }

            let cM = cholMech
            let gM = gmgMech
            let bMCopy = bM
            let rACopy = rA
            let (yM, yA) = PhaseFieldLBFGSSolver.run2Parallel(parallel: nFree >= 16_384 && nM > 0) {
                if nM == 0 { return [Double]() }
                if let gM { return gM.solve(bMCopy) }
                if let cM { return cM.solve(bMCopy) }
                return bMCopy
            } _: {
                cA.solve(rACopy)
            }
            for iu in 0..<nUf { out[filmMesh.uSubToCoupled[iu]] = yM[iu] }
            for iu in 0..<nUs { out[nFilm + iu] = yM[nUf + iu] }
            for nd in 0..<nA where !activeAlpha[nd] { out[filmMesh.alphaNodeToCoupled[nd]] = yA[nd] }
            return out
        }
    }

    // MARK: - BLAS Vector Helpers

    @inline(__always)
    private static func dot(_ a: [Double], _ b: [Double]) -> Double {
        let n = a.count
        guard n > 0 else { return 0.0 }
        var out = 0.0
        vDSP_dotprD(a, 1, b, 1, &out, vDSP_Length(n))
        return out
    }

    @inline(__always)
    private static func projectDamage(
        _ z: inout [Double],
        mesh: QuadMesh2D,
        alphaLower: [Double]
    ) {
        for nd in 0..<mesh.nNodes {
            let da = mesh.alphaNodeToCoupled[nd]
            z[da] = min(1.0, max(alphaLower[nd], z[da]))
        }
    }

    private static func computeMaxBoundViolation(mesh: QuadMesh2D, z: [Double], alphaLower: [Double]) -> Double {
        var maxV = 0.0
        for nd in 0..<mesh.nNodes {
            let a = z[mesh.alphaNodeToCoupled[nd]]
            let lo = (nd < alphaLower.count) ? alphaLower[nd] : 0.0
            let v = max(lo - a, a - 1.0)
            if v > maxV { maxV = v }
        }
        return maxV
    }

    private static func computeBindingMaskAndProjectedGrad(
        mesh: QuadMesh2D,
        z: [Double],
        g: [Double],
        alphaLower: [Double],
        precond: ActiveSetSPDPreconditioner
    ) -> (bindingMask: [Bool], gProj: [Double], projGradNorm: Double) {
        let nA = mesh.nNodes
        var binding = [Bool](repeating: false, count: nA)
        var gProj = g
        for nd in 0..<nA {
            let da = mesh.alphaNodeToCoupled[nd]
            let a = z[da]
            let gi = g[da]
            if (a <= alphaLower[nd] + 1e-12 && gi > 0.0) || (a >= 1.0 - 1e-12 && gi < 0.0) {
                binding[nd] = true
                gProj[da] = 0.0
            }
        }
        // Use unpinned cholAUnpinned (zero extra active-set Cholesky refactorization for `binding`,
        // matching L-BFGS `kktFinNorm = precond.preconditionedNorm(gProj)`).
        let pg = precond.applyInverseUnpinned(gProj)
        let normSq = dot(gProj, pg)
        let norm = normSq.isFinite ? sqrt(max(0.0, normSq)) : .nan
        return (binding, gProj, norm)
    }

    private static func extractMechVector(
        from v: [Double],
        filmMesh: QuadMesh2D,
        subMesh: QuadMesh2D?,
        nFilm: Int
    ) -> [Double] {
        let nUf = filmMesh.nFreeU
        let nUs = subMesh?.nFreeU ?? 0
        var out = [Double](repeating: 0.0, count: nUf + nUs)
        for iu in 0..<nUf { out[iu] = v[filmMesh.uSubToCoupled[iu]] }
        if let _ = subMesh {
            for iu in 0..<nUs { out[nUf + iu] = v[nFilm + iu] }
        }
        return out
    }

    private static func scatterMechVector(
        _ u: [Double],
        into out: inout [Double],
        filmMesh: QuadMesh2D,
        subMesh: QuadMesh2D?,
        nFilm: Int,
        scale: Double
    ) {
        let nUf = filmMesh.nFreeU
        let nUs = subMesh?.nFreeU ?? 0
        for iu in 0..<nUf { out[filmMesh.uSubToCoupled[iu]] = scale * u[iu] }
        if let _ = subMesh {
            for iu in 0..<nUs { out[nFilm + iu] = scale * u[nUf + iu] }
        }
    }

    // MARK: - Core TRON Sub-Algorithms (Internal for Unit Testing)

    internal static func computeCauchyDirection(
        g: [Double],
        filmMesh: QuadMesh2D,
        subMesh: QuadMesh2D?,
        nFilm: Int,
        precond: ActiveSetSPDPreconditioner
    ) -> [Double] {
        let n = g.count
        var dC = [Double](repeating: 0.0, count: n)
        let gU = extractMechVector(from: g, filmMesh: filmMesh, subMesh: subMesh, nFilm: nFilm)
        if !gU.isEmpty {
            let invGU = precond.applyMechInverse(gU)
            scatterMechVector(invGU, into: &dC, filmMesh: filmMesh, subMesh: subMesh, nFilm: nFilm, scale: -1.0)
        }
        let diagA = precond.alphaDiagSPD()
        var maxDiagA = 1e-12
        for d in diagA where d.isFinite && d > maxDiagA { maxDiagA = d }
        let diagFloor = max(1e-12, 1e-12 * maxDiagA)
        for nd in 0..<filmMesh.nNodes {
            let da = filmMesh.alphaNodeToCoupled[nd]
            let dVal = diagA[nd]
            let denom = (dVal.isFinite && dVal > diagFloor) ? dVal : diagFloor
            dC[da] = -g[da] / denom
        }
        return dC
    }

    internal static func computeGeneralizedCauchyPoint(
        z: [Double],
        g: [Double],
        dC: [Double],
        filmMesh: QuadMesh2D,
        alphaLower: [Double],
        delta: Double,
        hessian: ExactMonolithicHessian,
        precond: ActiveSetSPDPreconditioner
    ) -> (sC: [Double], xC: [Double], qC: Double, HsC: [Double], sCNorm: Double, hitBoundary: Bool) {
        let n = z.count
        func makeStep(tau: Double) -> (s: [Double], x: [Double], norm: Double, q: Double, gs: Double, Hs: [Double]) {
            var x = z
            for i in 0..<n { x[i] += tau * dC[i] }
            projectDamage(&x, mesh: filmMesh, alphaLower: alphaLower)
            var s = [Double](repeating: 0.0, count: n)
            for i in 0..<n { s[i] = x[i] - z[i] }
            let norm = precond.normMRef(s)
            let gs = dot(g, s)
            let Hs = hessian.matVec(s)
            let q = gs + 0.5 * dot(s, Hs)
            return (s, x, norm, q, gs, Hs)
        }

        var tau = 1.0
        var bestS = [Double](repeating: 0.0, count: n)
        var bestX = z
        var bestQ = 0.0
        var bestNorm = 0.0
        var bestHs = [Double](repeating: 0.0, count: n)

        // Do not extrapolate tau > 1.0: d_{C,u} = -M_u^-1 g_u is already an exact unit Newton step on u.
        // When backtracking is needed, cap norm at 0.7 * delta so Steihaug-Toint CG retains >= 0.714 * delta headroom.
        for stepIdx in 0..<60 {
            let cand = makeStep(tau: tau)
            let normLimit = (stepIdx == 0) ? delta : (0.7 * delta)
            if cand.norm.isFinite && cand.q.isFinite && cand.gs.isFinite {
                if cand.norm <= delta && cand.q < bestQ {
                    bestS = cand.s; bestX = cand.x; bestQ = cand.q
                    bestNorm = cand.norm; bestHs = cand.Hs
                }
                if cand.norm <= normLimit && cand.gs < 0.0 && cand.q <= 0.01 * cand.gs {
                    bestS = cand.s; bestX = cand.x; bestQ = cand.q
                    bestNorm = cand.norm; bestHs = cand.Hs
                    break
                }
            }
            tau *= 0.5
            if tau < 1e-18 { break }
        }

        let hitBoundary = (bestNorm >= 0.65 * delta)
        return (bestS, bestX, bestQ, bestHs, bestNorm, hitBoundary)
    }

    internal static func solveSteihaugTointCG(
        gC: [Double],
        activeC: [Bool],
        filmMesh: QuadMesh2D,
        deltaCG: Double,
        deltaTotal: Double,
        projGradNorm: Double,
        gradTol: Double,
        maxCGIters: Int,
        hessian: ExactMonolithicHessian,
        precond: ActiveSetSPDPreconditioner
    ) -> (p: [Double], cgIters: Int, hitBoundary: Bool) {
        let n = gC.count
        let zeroP = [Double](repeating: 0.0, count: n)
        if deltaCG <= 1e-14 * deltaTotal {
            return (zeroP, 0, false)
        }
        let allAlphaActive = activeC.allSatisfy { $0 }
        if hessian.nMechDOFs == 0 && allAlphaActive {
            return (zeroP, 0, false)
        }

        var r = gC
        for nd in 0..<filmMesh.nNodes where activeC[nd] {
            r[filmMesh.alphaNodeToCoupled[nd]] = 0.0
        }

        var p = zeroP
        var v = zeroP // Exact v = M_pc * p
        var zVec = precond.applyInverseFree(r, activeAlpha: activeC)
        var rz = dot(r, zVec)
        if !rz.isFinite || rz <= 1e-30 {
            return (zeroP, 0, false)
        }
        var d = [Double](repeating: 0.0, count: n)
        var w = [Double](repeating: 0.0, count: n) // Exact w = M_pc * d
        for i in 0..<n {
            d[i] = -zVec[i]
            w[i] = -r[i]
        }

        let eta = min(0.1, sqrt(min(1.0, max(0.0, projGradNorm))))
        let cgTol = max(eta * sqrt(rz), 0.1 * gradTol)
        let deltaCGSq = deltaCG * deltaCG
        var cgIters = 0
        var hitBoundary = false

        for _ in 0..<max(1, maxCGIters) {
            let pMp = dot(p, v)
            let pMd = dot(p, w)
            let dMd = dot(d, w)
            if !dMd.isFinite || dMd <= 0.0 { break }

            let Hd = hessian.matVecFree(d, activeAlpha: activeC)
            let curv = dot(d, Hd)

            if !curv.isFinite || curv <= 1e-15 * dMd {
                if dot(r, d) > 0.0 { break }
                let rem = max(0.0, deltaCGSq - pMp)
                let pMdSafe = max(0.0, pMd)
                let denom = pMdSafe + sqrt(max(0.0, pMdSafe * pMdSafe + dMd * rem))
                let tau = denom > 0.0 ? (rem / denom) : 0.0
                if tau.isFinite && tau > 0.0 {
                    for i in 0..<n { p[i] += tau * d[i] }
                    hitBoundary = true
                }
                cgIters += 1
                break
            }

            let alphaCG = rz / curv
            let pMpNext = pMp + 2.0 * alphaCG * pMd + alphaCG * alphaCG * dMd
            if !alphaCG.isFinite || !pMpNext.isFinite || pMpNext >= deltaCGSq {
                let rem = max(0.0, deltaCGSq - pMp)
                let pMdSafe = max(0.0, pMd)
                let denom = pMdSafe + sqrt(max(0.0, pMdSafe * pMdSafe + dMd * rem))
                let tau = denom > 0.0 ? (rem / denom) : 0.0
                if tau.isFinite && tau > 0.0 {
                    for i in 0..<n { p[i] += tau * d[i] }
                    hitBoundary = true
                }
                cgIters += 1
                break
            }

            for i in 0..<n {
                p[i] += alphaCG * d[i]
                v[i] += alphaCG * w[i]
                r[i] += alphaCG * Hd[i]
            }
            cgIters += 1

            zVec = precond.applyInverseFree(r, activeAlpha: activeC)
            let rzNew = dot(r, zVec)
            if !rzNew.isFinite || rzNew <= 0.0 { break }
            if sqrt(rzNew) <= cgTol { break }

            let beta = rzNew / rz
            for i in 0..<n {
                d[i] = -zVec[i] + beta * d[i]
                w[i] = -r[i] + beta * w[i]
            }
            rz = rzNew
        }

        return (p, cgIters, hitBoundary)
    }

    internal static func projectedSearch(
        z: [Double],
        g: [Double],
        xC: [Double],
        sC: [Double],
        qC: Double,
        p: [Double],
        filmMesh: QuadMesh2D,
        alphaLower: [Double],
        hessian: ExactMonolithicHessian,
        precond: ActiveSetSPDPreconditioner
    ) -> (xTrial: [Double], sTrial: [Double], qTrial: Double, sNorm: Double, usedFallbackCauchy: Bool) {
        let n = z.count
        var pNormSq = 0.0
        for i in 0..<n { pNormSq += p[i] * p[i] }
        if pNormSq == 0.0 {
            return (xC, sC, qC, precond.normMRef(sC), true)
        }

        var lam = 1.0
        for _ in 0..<12 {
            var xCand = xC
            for i in 0..<n { xCand[i] += lam * p[i] }
            projectDamage(&xCand, mesh: filmMesh, alphaLower: alphaLower)
            var sCand = [Double](repeating: 0.0, count: n)
            for i in 0..<n { sCand[i] = xCand[i] - z[i] }
            let Hs = hessian.matVec(sCand)
            let qCand = dot(g, sCand) + 0.5 * dot(sCand, Hs)
            if qCand.isFinite && qCand <= qC {
                let sNorm = precond.normMRef(sCand)
                return (xCand, sCand, qCand, sNorm, false)
            }
            lam *= 0.5
        }
        return (xC, sC, qC, precond.normMRef(sC), true)
    }

    // MARK: - Generic Per-Load-Step TRON Loop

    private struct StepEval {
        let valid: Bool
        let energy: Double
        let gradient: [Double]
        let intactS11: Double
        let intactS22: Double
        let intactVM: Double
        let intactS11Std: Double
        let intactS22Std: Double
        let intactVMStd: Double
        let intactFrac: Double
    }

    private static func runTRONLoop(
        zInit: [Double],
        filmMesh: QuadMesh2D,
        subMesh: QuadMesh2D?,
        nFilm: Int,
        alphaLower: [Double],
        options: PhaseFieldLBFGSOptions,
        loadStep: Int,
        evalState: (_ z: [Double], _ computeDiag: Bool, _ useGPU: Bool) -> StepEval,
        buildModelAt: (_ z: [Double]) -> (hessian: ExactMonolithicHessian, precond: ActiveSetSPDPreconditioner, factorizations: Int, usedGMG: Bool),
        recordTrace: (_ iter: Int, _ fEvals: Int, _ energy: Double, _ gradNorm: Double, _ z: [Double], _ ev: StepEval, _ forceFrame: Bool) -> Void,
        addStats: (_ cgIters: Int, _ factorizations: Int, _ usedGMG: Bool) -> Void,
        traceIsActive: Bool
    ) -> (
        z: [Double],
        iters: Int,
        fEvals: Int,
        finalGradNorm: Double,
        kktGradNorm: Double,
        converged: Bool
    ) {
        let n = zInit.count
        var z = zInit
        projectDamage(&z, mesh: filmMesh, alphaLower: alphaLower)

        var totalFEvals = 0
        var evCur = evalState(z, traceIsActive, options.useGPUAcceleration && !traceIsActive)
        totalFEvals += 1
        guard evCur.valid, evCur.energy.isFinite, evCur.gradient.allSatisfy(\.isFinite) else {
            return (z, 0, totalFEvals, .nan, .nan, false)
        }

        var built = buildModelAt(z)
        var kkt = computeBindingMaskAndProjectedGrad(
            mesh: filmMesh, z: z, g: evCur.gradient, alphaLower: alphaLower, precond: built.precond
        )
        addStats(0, built.precond.consumeFactorizations(), built.usedGMG)
        var projGradNorm = kkt.projGradNorm
        guard projGradNorm.isFinite else {
            return (z, 0, totalFEvals, .nan, .nan, false)
        }

        if traceIsActive {
            recordTrace(0, totalFEvals, evCur.energy, projGradNorm, z, evCur, true)
        }

        if projGradNorm <= options.gradTol {
            return (z, 0, totalFEvals, projGradNorm, projGradNorm, true)
        }

        let delta0 = max(2.0 * projGradNorm, 1e-3 * sqrt(max(1e-12, abs(evCur.energy))))
        var delta = delta0
        let deltaMax = max(1e3, 1e2 * delta0)
        var acceptedNewton = 0
        var consecutiveRejects = 0
        let maxNewton = max(10, min(2000, options.tronMaxNewtonIters))
        let maxCG = max(10, min(500, options.tronMaxCGIters))
        let maxTotalTrials = maxNewton * 8

        var trialCount = 0
        while acceptedNewton < maxNewton && trialCount < maxTotalTrials {
            if Task.isCancelled { break }
            trialCount += 1

            let dC = computeCauchyDirection(
                g: evCur.gradient, filmMesh: filmMesh, subMesh: subMesh, nFilm: nFilm, precond: built.precond
            )
            let cauchy = computeGeneralizedCauchyPoint(
                z: z, g: evCur.gradient, dC: dC, filmMesh: filmMesh,
                alphaLower: alphaLower, delta: delta, hessian: built.hessian, precond: built.precond
            )

            // Free face at Cauchy point
            let nA = filmMesh.nNodes
            var activeC = [Bool](repeating: false, count: nA)
            for nd in 0..<nA {
                let aC = cauchy.xC[filmMesh.alphaNodeToCoupled[nd]]
                if aC <= alphaLower[nd] + 1e-14 || aC >= 1.0 - 1e-14 {
                    activeC[nd] = true
                }
            }

            var gC = evCur.gradient
            for i in 0..<n { gC[i] += cauchy.HsC[i] }

            let deltaCG = sqrt(max(0.0, delta * delta - cauchy.sCNorm * cauchy.sCNorm))
            let cgRes = solveSteihaugTointCG(
                gC: gC, activeC: activeC, filmMesh: filmMesh,
                deltaCG: deltaCG, deltaTotal: delta, projGradNorm: projGradNorm,
                gradTol: options.gradTol, maxCGIters: maxCG,
                hessian: built.hessian, precond: built.precond
            )
            addStats(cgRes.cgIters, built.precond.consumeFactorizations(), false)

            let search = projectedSearch(
                z: z, g: evCur.gradient, xC: cauchy.xC, sC: cauchy.sC, qC: cauchy.qC,
                p: cgRes.p, filmMesh: filmMesh, alphaLower: alphaLower,
                hessian: built.hessian, precond: built.precond
            )

            let evTrial = evalState(search.xTrial, traceIsActive, options.useGPUAcceleration && !traceIsActive)
            totalFEvals += 1

            let ared = evCur.energy - evTrial.energy
            let pred = -search.qTrial
            let rho = (evTrial.valid && pred > 0.0) ? (ared / pred) : -1.0
            let accept = evTrial.valid && evTrial.energy.isFinite && evTrial.gradient.allSatisfy(\.isFinite)
                && (rho >= 1e-4 || (ared > 0.0 && pred <= 1e-14 * max(1.0, abs(evCur.energy))))

            if accept {
                z = search.xTrial
                evCur = evTrial
                acceptedNewton += 1
                consecutiveRejects = 0

                if rho < 0.25 {
                    delta = min(0.5 * delta, max(0.25 * delta, 0.5 * search.sNorm))
                } else if rho > 0.75 && (cgRes.hitBoundary || cauchy.hitBoundary || search.sNorm >= 0.8 * delta) {
                    delta = min(deltaMax, max(2.0 * delta, 2.0 * search.sNorm))
                }

                built = buildModelAt(z)
                kkt = computeBindingMaskAndProjectedGrad(
                    mesh: filmMesh, z: z, g: evCur.gradient, alphaLower: alphaLower, precond: built.precond
                )
                addStats(0, built.precond.consumeFactorizations(), built.usedGMG)
                projGradNorm = kkt.projGradNorm
                if traceIsActive {
                    recordTrace(acceptedNewton, totalFEvals, evCur.energy, projGradNorm, z, evCur, false)
                }
                if !projGradNorm.isFinite || projGradNorm <= options.gradTol {
                    break
                }
            } else {
                consecutiveRejects += 1
                let sNormSafe = search.sNorm.isFinite ? search.sNorm : 0.0
                delta = min(0.25 * delta, max(1e-14, 0.5 * sNormSafe))

                // Non-smooth kink safeguard (e.g., Miehe/Amor split or plastic yield corner)
                if delta < 1e-10 * max(1.0, projGradNorm) || consecutiveRejects >= 10 {
                    var tauArm = 1.0
                    var armijoAccepted = false
                    for _ in 0..<30 {
                        var xArm = z
                        for i in 0..<n { xArm[i] += tauArm * dC[i] }
                        projectDamage(&xArm, mesh: filmMesh, alphaLower: alphaLower)
                        var sArm = [Double](repeating: 0.0, count: n)
                        for i in 0..<n { sArm[i] = xArm[i] - z[i] }
                        let gs = dot(evCur.gradient, sArm)
                        if gs < 0.0 {
                            let evArm = evalState(xArm, traceIsActive, options.useGPUAcceleration && !traceIsActive)
                            totalFEvals += 1
                            if evArm.valid && evArm.energy.isFinite && evArm.gradient.allSatisfy(\.isFinite)
                                && evArm.energy <= evCur.energy + 1e-4 * gs
                            {
                                let stepNorm = built.precond.normMRef(sArm)
                                z = xArm
                                evCur = evArm
                                acceptedNewton += 1
                                consecutiveRejects = 0
                                delta = max(0.1 * delta0, 2.0 * stepNorm)
                                built = buildModelAt(z)
                                kkt = computeBindingMaskAndProjectedGrad(
                                    mesh: filmMesh, z: z, g: evCur.gradient, alphaLower: alphaLower, precond: built.precond
                                )
                                addStats(0, built.precond.consumeFactorizations(), built.usedGMG)
                                projGradNorm = kkt.projGradNorm
                                if traceIsActive {
                                    recordTrace(acceptedNewton, totalFEvals, evCur.energy, projGradNorm, z, evCur, false)
                                }
                                armijoAccepted = true
                                break
                            }
                        }
                        tauArm *= 0.5
                    }
                    if !armijoAccepted || !projGradNorm.isFinite || projGradNorm <= options.gradTol {
                        break
                    }
                }
            }
        }

        let converged = projGradNorm.isFinite && projGradNorm <= options.gradTol * 1.15
        return (z, acceptedNewton, totalFEvals, projGradNorm, projGradNorm, converged)
    }

    // MARK: - 3-DOF & 5-DOF Load-Step Solvers

    internal static func solveLoadStep3DOF(
        model: PhaseFieldFracture2DModel,
        zInit: [Double],
        mu: Double,
        alphaLower: [Double],
        context: TRONRunContext3DOF,
        options: PhaseFieldLBFGSOptions,
        substrateHistory: SubstratePlasticHistory?,
        loadStep: Int = 0,
        trace: InnerTraceCollector? = nil
    ) -> (
        z: [Double],
        baseEval: PhaseFieldFracture2DModel.GradientEval,
        iters: Int,
        fEvals: Int,
        maxViolation: Double,
        finalGradNorm: Double,
        kktGradNorm: Double,
        converged: Bool
    ) {
        let traceActive = (trace?.isActive == true)
        let safeLower = alphaLower.map { min(1.0, max(0.0, $0)) }
        let loopRes = runTRONLoop(
            zInit: zInit,
            filmMesh: model.mesh,
            subMesh: nil,
            nFilm: model.mesh.nFree,
            alphaLower: safeLower,
            options: options,
            loadStep: loadStep,
            evalState: { z, computeDiag, useGPU in
                let ev = model.evalEnergyAndGradient(
                    zFree: z, mu: mu, substrateHistory: substrateHistory,
                    computeDiagnostics: computeDiag, useGPU: useGPU, gpuMinElements: options.gpuMinElements
                )
                return StepEval(
                    valid: ev.valid, energy: ev.energy, gradient: ev.gradient,
                    intactS11: ev.intactStress11, intactS22: ev.intactStress22, intactVM: ev.intactVonMises,
                    intactS11Std: ev.intactStress11Std, intactS22Std: ev.intactStress22Std,
                    intactVMStd: ev.intactVonMisesStd, intactFrac: ev.intactAreaFraction
                )
            },
            buildModelAt: { z in
                let blocks = model.assembleMonolithicHessianAndSPDBlocks(
                    zFree: z, mu: mu, substrateHistory: substrateHistory, kuaPattern: context.kuaPattern
                )
                let hess = ExactMonolithicHessian3DOF(
                    mesh: model.mesh, kU: blocks.kU, kUA: blocks.kUA, hAlpha: blocks.hAlpha
                )
                let pc = ActiveSetPreconditioner3DOF(
                    model: model, blocks: blocks, zRef: z, muRef: mu,
                    substrateHistory: substrateHistory, options: options, context: context
                )
                return (hess, pc, pc.factorizationsDone, pc.usedGMG)
            },
            recordTrace: { iter, fEv, energy, gradNorm, z, ev, forceFrame in
                guard let trace else { return }
                trace.recordStep(
                    model: model, loadStep: loadStep, mu: mu, outerPass: 0,
                    innerIter: iter, funcEvals: trace.totalFEvalsCount + fEv, energy: energy, alEnergy: energy,
                    gradNorm: gradNorm, gammaAL: 0.0, z: z, alphaLower: alphaLower,
                    substrateHistory: substrateHistory,
                    intactStress11: ev.intactS11, intactStress22: ev.intactS22, intactVonMises: ev.intactVM,
                    intactStress11Std: ev.intactS11Std, intactStress22Std: ev.intactS22Std,
                    intactVonMisesStd: ev.intactVMStd, intactAreaFraction: ev.intactFrac,
                    forceFrame: forceFrame
                )
            },
            addStats: { cg, fact, gmg in
                context.totalCGIters += cg
                context.factorizationCount += fact
                if gmg { context.usedGMG = true }
            },
            traceIsActive: traceActive
        )

        // Final CPU diagnostics pass for exact intact stress / von Mises / crack length
        let finalBase = model.evalEnergyAndGradient(
            zFree: loopRes.z, mu: mu, substrateHistory: substrateHistory,
            computeDiagnostics: true, useGPU: false
        )
        let fEvalsTot = loopRes.fEvals + 1
        trace?.totalFEvalsCount += fEvalsTot
        if let trace, trace.isActive, finalBase.valid, (loopRes.iters > 0 || loadStep == 0) {
            trace.recordStep(
                model: model, loadStep: loadStep, mu: mu, outerPass: 0,
                innerIter: loopRes.iters, funcEvals: trace.totalFEvalsCount,
                energy: finalBase.energy, alEnergy: finalBase.energy,
                gradNorm: loopRes.kktGradNorm, gammaAL: 0.0, z: loopRes.z, alphaLower: alphaLower,
                substrateHistory: substrateHistory,
                intactStress11: finalBase.intactStress11, intactStress22: finalBase.intactStress22,
                intactVonMises: finalBase.intactVonMises, intactStress11Std: finalBase.intactStress11Std,
                intactStress22Std: finalBase.intactStress22Std, intactVonMisesStd: finalBase.intactVonMisesStd,
                intactAreaFraction: finalBase.intactAreaFraction,
                forceFrame: true
            )
        }

        let maxViol = computeMaxBoundViolation(mesh: model.mesh, z: loopRes.z, alphaLower: alphaLower)
        return (
            loopRes.z, finalBase, loopRes.iters, fEvalsTot, maxViol,
            loopRes.finalGradNorm, loopRes.kktGradNorm, loopRes.converged && finalBase.valid
        )
    }

    internal static func solveLoadStep5DOF(
        model: BilayerFracture2DModel,
        zInit: [Double],
        mu: Double,
        alphaLower: [Double],
        context: TRONRunContext5DOF,
        options: PhaseFieldLBFGSOptions,
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory?,
        loadStep: Int = 0,
        trace: InnerTraceCollector? = nil
    ) -> (
        z: [Double],
        baseEval: BilayerFracture2DModel.BilayerGradientEval,
        iters: Int,
        fEvals: Int,
        maxViolation: Double,
        finalGradNorm: Double,
        kktGradNorm: Double,
        converged: Bool
    ) {
        let traceActive = (trace?.isActive == true)
        let safeLower = alphaLower.map { min(1.0, max(0.0, $0)) }
        let loopRes = runTRONLoop(
            zInit: zInit,
            filmMesh: model.film.mesh,
            subMesh: model.subMesh,
            nFilm: model.nFilmDOFs,
            alphaLower: safeLower,
            options: options,
            loadStep: loadStep,
            evalState: { z, computeDiag, useGPU in
                let ev = model.evalEnergyAndGradient(
                    zFree: z, mu: mu, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                    computeDiagnostics: computeDiag, useGPU: useGPU, gpuMinElements: options.gpuMinElements
                )
                return StepEval(
                    valid: ev.valid, energy: ev.energy, gradient: ev.gradient,
                    intactS11: ev.intactStress11, intactS22: ev.intactStress22, intactVM: ev.intactVonMises,
                    intactS11Std: ev.intactStress11Std, intactS22Std: ev.intactStress22Std,
                    intactVMStd: ev.intactVonMisesStd, intactFrac: ev.intactAreaFraction
                )
            },
            buildModelAt: { z in
                let blocks = model.assembleMonolithicHessianAndSPDBlocks(
                    zFree: z, mu: mu, subPlasticHistory: subPlasticHistory,
                    intSlipHistory: intSlipHistory, kuaPattern: context.kuaPattern
                )
                let hess = ExactMonolithicHessian5DOF(
                    filmMesh: model.film.mesh, subMesh: model.subMesh, nFilm: model.nFilmDOFs, nFree: model.nFreeDOFs,
                    kMech: blocks.kMech, kUA: blocks.kUA, hAlpha: blocks.hAlpha
                )
                let pc = ActiveSetPreconditioner5DOF(
                    model: model, blocks: blocks, zRef: z, muRef: mu,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                    options: options, context: context
                )
                return (hess, pc, pc.factorizationsDone, pc.usedGMG)
            },
            recordTrace: { iter, fEv, energy, gradNorm, z, ev, forceFrame in
                guard let trace else { return }
                trace.recordBilayerStep(
                    model: model, loadStep: loadStep, mu: mu, outerPass: 0,
                    innerIter: iter, funcEvals: trace.totalFEvalsCount + fEv, energy: energy, alEnergy: energy,
                    gradNorm: gradNorm, gammaAL: 0.0, z: z, alphaLower: alphaLower,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                    intactStress11: ev.intactS11, intactStress22: ev.intactS22, intactVonMises: ev.intactVM,
                    intactStress11Std: ev.intactS11Std, intactStress22Std: ev.intactS22Std,
                    intactVonMisesStd: ev.intactVMStd, intactAreaFraction: ev.intactFrac,
                    forceFrame: forceFrame
                )
            },
            addStats: { cg, fact, gmg in
                context.totalCGIters += cg
                context.factorizationCount += fact
                if gmg { context.usedGMG = true }
            },
            traceIsActive: traceActive
        )

        let finalBase = model.evalEnergyAndGradient(
            zFree: loopRes.z, mu: mu, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
            computeDiagnostics: true, useGPU: false
        )
        let fEvalsTot = loopRes.fEvals + 1
        trace?.totalFEvalsCount += fEvalsTot
        if let trace, trace.isActive, finalBase.valid, (loopRes.iters > 0 || loadStep == 0) {
            trace.recordBilayerStep(
                model: model, loadStep: loadStep, mu: mu, outerPass: 0,
                innerIter: loopRes.iters, funcEvals: trace.totalFEvalsCount,
                energy: finalBase.energy, alEnergy: finalBase.energy,
                gradNorm: loopRes.kktGradNorm, gammaAL: 0.0, z: loopRes.z, alphaLower: alphaLower,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                intactStress11: finalBase.intactStress11, intactStress22: finalBase.intactStress22,
                intactVonMises: finalBase.intactVonMises, intactStress11Std: finalBase.intactStress11Std,
                intactStress22Std: finalBase.intactStress22Std, intactVonMisesStd: finalBase.intactVonMisesStd,
                intactAreaFraction: finalBase.intactAreaFraction,
                forceFrame: true
            )
        }

        let maxViol = computeMaxBoundViolation(mesh: model.film.mesh, z: loopRes.z, alphaLower: alphaLower)
        return (
            loopRes.z, finalBase, loopRes.iters, fEvalsTot, maxViol,
            loopRes.finalGradNorm, loopRes.kktGradNorm, loopRes.converged && finalBase.valid
        )
    }
}
