import Foundation
import Accelerate

// MARK: - 1D Discrete Spectral Stability Types

/// One canonicalized eigenpair of the 1D reduced coupled FEM Hessian `H_tilde` on `N_i(y_i)`
/// (León Baldelli & Maurini 2021; Terzi, Salman, Faurie & León Baldelli, CMAME 2025).
public struct SpectralMode1D: Sendable, Identifiable {
    public let index: Int
    public let eigenvalueCoupled: Double
    public let schurRayleigh: Double
    public let modeCoupled: [Double]
    public let modeDeltaAlpha: [Double]
    public let modeFilmU: [Double]
    public let modeSubV: [Double]?
    public let damageFraction: Double
    public let isGoldstone: Bool

    public var id: Int { index }

    public init(
        index: Int,
        eigenvalueCoupled: Double,
        schurRayleigh: Double,
        modeCoupled: [Double],
        modeDeltaAlpha: [Double],
        modeFilmU: [Double],
        modeSubV: [Double]?,
        damageFraction: Double,
        isGoldstone: Bool
    ) {
        self.index = index
        self.eigenvalueCoupled = eigenvalueCoupled
        self.schurRayleigh = schurRayleigh
        self.modeCoupled = modeCoupled
        self.modeDeltaAlpha = modeDeltaAlpha
        self.modeFilmU = modeFilmU
        self.modeSubV = modeSubV
        self.damageFraction = damageFraction
        self.isGoldstone = isGoldstone
    }
}

/// Time-discrete 1D incremental stability result on the reduced Hessian `H_tilde` restricted to `N_i(y_i)`.
public struct IncrementalStabilityResult1D: Sendable {
    public let isIncrementallyStable: Bool
    public let nNeg: Int
    public let eigenvalues: [Double]
    public let modes: [SpectralMode1D]
    public let freeAlphaNodes: Int
    public let freeCoupledDOFs: Int
    public let fixedMask: [Bool]
}

/// Combined single-pass Ball (`N_i`) + Cone (`N_i ∩ K_0+`) + Schur `L^2` Ritz stability snapshot for 1D phase-field models.
public struct SpectralStabilitySnapshot1D: Sendable {
    public let mu: Double
    public let xs: [Double]
    public let alpha: [Double]
    public let alphaLower: [Double]
    public let maxAlpha: Double
    public let freeAlphaNodes: Int
    public let freeCoupledDOFs: Int
    public let nNeg: Int
    public let isIncrementallyStable: Bool
    public let modes: [SpectralMode1D]
    public let ballSchurRitzEigs: [Double]
    public let lambdaConeSchur: Double
    public let lambdaConeCoupled: Double
    public let isConicStable: Bool
    public let isPurelyBilateral: Bool
    public let coneModeDeltaAlpha: [Double]
    public let coneModeFilmU: [Double]
    public let coneModeSubV: [Double]?
    public let coneModeCoupled: [Double]
    public let regime: SpectralStabilityRegime
}

// MARK: - 1D KKT Active-Set & Helpers

public enum PhaseFieldStability1DAnalyzer {
    /// Exact 1D counterpart of `PhaseFieldStabilityAnalyzer.classifyInactiveDamageSet`
    /// (León Baldelli & Maurini 2021, Eq. 13–14).
    /// Locks a damage node (`coneKind = 0, fixedMask[da] = true`) only if `alpha >= 1 - 1e-6` or
    /// (`lowerUnilateralActive && alpha <= alphaLower + 1e-5 && gNd > kktTol`).
    public static func classifyInactiveDamageSet1D(
        model: PhaseField1DModel,
        zFree: [Double],
        residual: [Double],
        stiffness: SymmetricStiffness,
        alphaLower: [Double]?
    ) -> (
        coneKind: [UInt8],
        fixedMask: [Bool],
        freeConeNodes: Int,
        hasUnilateralNode: Bool,
        minA: Double,
        maxA: Double,
        bestTipNd: Int
    ) {
        let fm = model.mesh
        let nNodes = fm.nNodes
        let nFree = residual.count
        let hasAlphaLower = (alphaLower != nil && alphaLower!.count == nNodes)

        var maxEqResDensity = 0.0
        for iu in 0..<fm.nFreeU {
            let rD = abs(residual[fm.uSubToCoupled[iu]]) * Double(max(1, nNodes))
            if rD > maxEqResDensity { maxEqResDensity = rD }
        }
        if model.isDeformableSubstrate, model.nSubDOFs > 0 {
            let invEta = 1.0 / max(1.0, model.substrate.thicknessRatio)
            for js in 0..<model.nSubDOFs {
                let idx = model.nFilmDOFs + js
                if idx < nFree {
                    let rD = abs(residual[idx]) * invEta * Double(max(1, nNodes))
                    if rD > maxEqResDensity { maxEqResDensity = rD }
                }
            }
        }
        var hasStrictlyInteriorDamage = false
        var hasPartiallyDamaged = false
        for nd in 0..<nNodes {
            let daIdx = fm.alphaNodeToCoupled[nd]
            let aVal = zFree[daIdx]
            let lb = hasAlphaLower ? alphaLower![nd] : 0.0
            let wNd = max(1e-14, fm.nodalWeights[nd])
            let gNd = residual[daIdx] / wNd
            if aVal > lb + 1e-5 && aVal < 1.0 - 1e-5 {
                hasStrictlyInteriorDamage = true
                if abs(gNd) > maxEqResDensity { maxEqResDensity = abs(gNd) }
            }
            if aVal > 1e-5 && aVal < 1.0 - 1e-5 {
                hasPartiallyDamaged = true
            }
            if aVal < 1.0 - 1e-5 && gNd < 0.0 {
                if -gNd > maxEqResDensity { maxEqResDensity = -gNd }
            }
        }

        let fracScale = model.gc / max(1e-8, model.damageLaw.cw * model.ell)
        let floorRel = (!hasStrictlyInteriorDamage && hasPartiallyDamaged) ? 1e-6 : 1e-9
        let kktTol = max(floorRel * fracScale, 12.0 * maxEqResDensity)

        var coneKind = [UInt8](repeating: 1, count: nNodes)
        var fixedMask = [Bool](repeating: false, count: nFree)
        var freeConeNodes = 0
        var hasUnilateralNode = false
        var minA = Double.infinity
        var maxA = -Double.infinity
        var bestTipNd = -1
        var bestTipScore = Double.infinity

        for nd in 0..<nNodes {
            let daIdx = fm.alphaNodeToCoupled[nd]
            let aVal = zFree[daIdx]
            if aVal < minA { minA = aVal }
            if aVal > maxA { maxA = aVal }

            let wNd = max(1e-14, fm.nodalWeights[nd])
            let gNd = residual[daIdx] / wNd

            if aVal >= 1.0 - 1e-6 {
                coneKind[nd] = 0
                fixedMask[daIdx] = true
            } else {
                let lb = hasAlphaLower ? alphaLower![nd] : 0.0
                let atLowerBound = (aVal <= lb + 1e-5)
                let lowerUnilateralActive: Bool
                if !model.irreversible {
                    lowerUnilateralActive = (aVal <= 1e-6)
                } else if model.irreversibilityMode == .monotoneEverywhere {
                    lowerUnilateralActive = true
                } else {
                    lowerUnilateralActive = (aVal <= 1e-6 || aVal >= model.crackLockThreshold - 1e-6)
                }

                if lowerUnilateralActive && atLowerBound && gNd > kktTol {
                    coneKind[nd] = 0
                    fixedMask[daIdx] = true
                } else {
                    coneKind[nd] = lowerUnilateralActive ? 1 : 2
                    if lowerUnilateralActive { hasUnilateralNode = true }
                    freeConeNodes += 1
                    let diagScore = abs(stiffness.diagonal(daIdx)) / wNd + gNd
                    if diagScore < bestTipScore {
                        bestTipScore = diagScore
                        bestTipNd = nd
                    }
                }
            }
        }
        return (coneKind, fixedMask, freeConeNodes, hasUnilateralNode, minA, maxA, bestTipNd)
    }

    static func withFixedBandedDOFs(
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

    private static func extractMechanicalSubmatrix(
        stiffness: SymmetricStiffness,
        mechDOFs: [Int]
    ) -> SparseSymmetricCSC {
        let nU = mechDOFs.count
        var fullToSub = [Int](repeating: -1, count: stiffness.n)
        for (subIdx, fullIdx) in mechDOFs.enumerated() {
            if fullIdx >= 0 && fullIdx < fullToSub.count {
                fullToSub[fullIdx] = subIdx
            }
        }
        var upperRows = [[Int]](repeating: [], count: nU)
        switch stiffness {
        case .banded(let kb):
            for (subJ, j) in mechDOFs.enumerated() {
                var rows: [Int] = []
                let iStart = max(0, j - kb.bw)
                for i in iStart...j {
                    let subI = fullToSub[i]
                    if subI >= 0 && subI <= subJ {
                        rows.append(subI)
                    }
                }
                rows.sort()
                upperRows[subJ] = rows
            }
            let pat = SparseSymmetricPattern(n: nU, upperColumnRows: upperRows)
            var out = SparseSymmetricCSC(pattern: pat)
            for (subJ, j) in mechDOFs.enumerated() {
                let iStart = max(0, j - kb.bw)
                for i in iStart...j {
                    let subI = fullToSub[i]
                    if subI >= 0 && subI <= subJ {
                        out[subI, subJ] = kb[i, j]
                    }
                }
            }
            return out

        case .sparse(let ks):
            let kPat = ks.pattern
            for (subJ, j) in mechDOFs.enumerated() {
                var rows: [Int] = []
                for p in kPat.colStarts[j]..<kPat.colStarts[j + 1] {
                    let i = Int(kPat.rowIndices[p])
                    let subI = fullToSub[i]
                    if subI >= 0 && subI <= subJ {
                        rows.append(subI)
                    }
                }
                if !rows.contains(subJ) { rows.append(subJ) }
                rows.sort()
                upperRows[subJ] = rows
            }
            let pat = SparseSymmetricPattern(n: nU, upperColumnRows: upperRows)
            var out = SparseSymmetricCSC(pattern: pat)
            for (subJ, j) in mechDOFs.enumerated() {
                for p in kPat.colStarts[j]..<kPat.colStarts[j + 1] {
                    let i = Int(kPat.rowIndices[p])
                    let subI = fullToSub[i]
                    if subI >= 0 && subI <= subJ {
                        out[subI, subJ] = ks.values[p]
                    }
                }
            }
            return out
        }
    }

    private static func buildSeeds1D(
        mesh: LineMesh1D,
        ell: Double,
        coneKind: [UInt8],
        sqrtW: [Double],
        bestTipNd: Int,
        eigSeedV0: [Double]?
    ) -> [[Double]] {
        let nNodes = mesh.nNodes
        var seeds: [[Double]] = []
        func normalize(_ v: inout [Double]) -> Bool {
            var s = 0.0
            for i in 0..<nNodes {
                if coneKind[i] == 0 { v[i] = 0.0 }
                else if coneKind[i] == 1 && v[i] < 0.0 { v[i] = 0.0 }
                s += v[i] * v[i]
            }
            guard s > 1e-24 else { return false }
            let inv = 1.0 / sqrt(s)
            for i in 0..<nNodes { v[i] *= inv }
            return true
        }
        if let e0 = eigSeedV0 {
            var pos = [Double](repeating: 0.0, count: nNodes)
            var neg = [Double](repeating: 0.0, count: nNodes)
            for nd in 0..<nNodes where coneKind[nd] != 0 {
                let da = mesh.alphaNodeToCoupled[nd]
                if da < e0.count {
                    pos[nd] = sqrtW[nd] * e0[da]
                    neg[nd] = -sqrtW[nd] * e0[da]
                }
            }
            if normalize(&pos) { seeds.append(pos) }
            if normalize(&neg) { seeds.append(neg) }
        }
        let hChar = mesh.lengthL / Double(max(1, mesh.ne))
        let w0 = max(1.5 * ell, 1.5 * hChar)
        let inv2w2 = 1.0 / (2.0 * w0 * w0)
        var centers: [Double] = [0.0, mesh.lengthL, 0.5 * mesh.lengthL, 0.25 * mesh.lengthL, 0.75 * mesh.lengthL]
        if bestTipNd >= 0 && bestTipNd < nNodes {
            centers.append(mesh.nodes[bestTipNd])
        }
        for c in centers {
            var g = [Double](repeating: 0.0, count: nNodes)
            for nd in 0..<nNodes where coneKind[nd] != 0 {
                var dx = abs(mesh.nodes[nd] - c)
                if mesh.bc == .periodic { dx = min(dx, mesh.lengthL - dx) }
                g[nd] = sqrtW[nd] * exp(-dx * dx * inv2w2)
            }
            if normalize(&g) { seeds.append(g) }
        }
        if seeds.isEmpty {
            var uni = [Double](repeating: 0.0, count: nNodes)
            for nd in 0..<nNodes where coneKind[nd] != 0 { uni[nd] = sqrtW[nd] }
            if normalize(&uni) { seeds.append(uni) }
        }
        return seeds
    }

    private static func extractModeComponents(
        model: PhaseField1DModel,
        vec: [Double]
    ) -> (da: [Double], u: [Double], vSub: [Double]?) {
        let fm = model.mesh
        let nNodes = fm.nNodes
        var da = [Double](repeating: 0.0, count: nNodes)
        var u = [Double](repeating: 0.0, count: nNodes)
        for nd in 0..<nNodes {
            let daIdx = fm.alphaNodeToCoupled[nd]
            if daIdx < vec.count { da[nd] = vec[daIdx] }
            let uIdx = fm.uDOF[nd]
            if uIdx >= 0 && uIdx < vec.count { u[nd] = vec[uIdx] }
        }
        var vSub: [Double]? = nil
        if model.isDeformableSubstrate, let sm = model.subMesh {
            var sv = [Double](repeating: 0.0, count: sm.nNodes)
            for nd in 0..<sm.nNodes {
                let sIdx = sm.uSubDOF[nd]
                if sIdx >= 0 {
                    let fullIdx = model.nFilmDOFs + sIdx
                    if fullIdx < vec.count { sv[nd] = vec[fullIdx] }
                }
            }
            vSub = sv
        }
        return (da, u, vSub)
    }

    private static func coupledRayleigh1D(
        stiffness: SymmetricStiffness,
        fixedMask: [Bool],
        vector: [Double]
    ) -> Double {
        let n = min(stiffness.n, vector.count)
        guard n > 0 else { return .nan }
        var z = [Double](repeating: 0.0, count: stiffness.n)
        var norm2 = 0.0
        for i in 0..<n {
            if i < fixedMask.count && fixedMask[i] { continue }
            z[i] = vector[i]
            norm2 += z[i] * z[i]
        }
        guard norm2 > 1e-24 else { return .nan }
        let kz = stiffness.matVec(z)
        var num = 0.0
        for i in 0..<n {
            if i < fixedMask.count && fixedMask[i] { continue }
            num += z[i] * kz[i]
        }
        return num / norm2
    }

    fileprivate static func runReducedHessianCheck1D(
        model: PhaseField1DModel,
        zFree: [Double],
        stiffness: SymmetricStiffness,
        fixedMask: [Bool],
        freeAlphaNodes: Int,
        minA: Double,
        maxA: Double,
        kEigenpairs: Int,
        computeSpectrumWhenStable: Bool
    ) -> IncrementalStabilityResult1D {
        let nFree = stiffness.n
        let freeCoupledDOFs = fixedMask.reduce(0) { $0 + ($1 ? 0 : 1) }
        if freeCoupledDOFs == 0 || (freeAlphaNodes == 0 && !computeSpectrumWhenStable) {
            return IncrementalStabilityResult1D(
                isIncrementallyStable: true, nNeg: 0, eigenvalues: [], modes: [],
                freeAlphaNodes: freeAlphaNodes, freeCoupledDOFs: freeCoupledDOFs, fixedMask: fixedMask
            )
        }

        let kQuery = min(max(1, kEigenpairs), freeCoupledDOFs)
        var nNeg: Int
        let vals: [Double]
        let vecs: [[Double]]

        switch stiffness {
        case .banded(let kb):
            let fixedDiag = max(1e6, 1e3 * kb.maxAbsDiagonal())
            let kRed = withFixedBandedDOFs(kb, fixedMask: fixedMask, diagonal: fixedDiag)
            let kInertia = withFixedBandedDOFs(kb, fixedMask: fixedMask, diagonal: 1.0)
            nNeg = AccelerateLA.countNegativeEigenvalues(kInertia) ?? -1
            let res = AccelerateLA.smallestEigenpairs(kRed, k: max(kQuery, 4), computeVectors: true)
            var fv: [Double] = []
            var fz: [[Double]] = []
            for j in 0..<min(res.values.count, res.vectors.count) {
                if res.values[j] < 0.5 * fixedDiag {
                    fv.append(res.values[j])
                    fz.append(res.vectors[j])
                }
            }
            vals = fv
            vecs = fz

        case .sparse(let ks):
            let fixedDiag = max(1e6, 1e3 * ks.maxAbsDiagonal())
            let kRed = ks.withFixedDOFs(fixedMask, diagonal: fixedDiag)
            let spec = AccelerateLA.lowestSparseEigenpairsCholeskyShift(
                kRed,
                k: max(kQuery, 6),
                fixedMask: fixedMask,
                fixedDiagCutoff: fixedDiag,
                deflateModes: [],
                computeVectors: true
            )
            nNeg = spec.nNeg
            vals = Array(spec.eigenvalues.prefix(max(kQuery, 6)))
            vecs = Array(spec.eigenvectors.prefix(max(kQuery, 6)))
        }

        var goldstoneIndices: Set<Int> = []
        if nNeg > 0 && model.supportsGoldstoneTranslation && (maxA - minA > 1e-3) && !vals.isEmpty && !vecs.isEmpty {
            let gold = PhaseFieldStabilityAnalyzer.neutralizePeriodicGoldstoneModes(
                model: model, z: zFree, fixedMask: fixedMask, vals: vals, vecs: vecs, nNeg: nNeg
            )
            nNeg = gold.nNeg
            goldstoneIndices = gold.goldstoneIndices
        }

        let fm = model.mesh
        let keepCount = min(kQuery, min(vals.count, vecs.count))
        var modes: [SpectralMode1D] = []
        modes.reserveCapacity(keepCount)
        for j in 0..<keepCount {
            var mv = vecs[j]
            guard mv.count == nFree else { continue }
            for i in 0..<nFree where i < fixedMask.count && fixedMask[i] { mv[i] = 0.0 }
            var maxAbsDa = 0.0
            var peakSignedDa = 0.0
            for nd in 0..<fm.nNodes {
                let v = mv[fm.alphaNodeToCoupled[nd]]
                let av = abs(v)
                if av > maxAbsDa {
                    maxAbsDa = av
                    peakSignedDa = v
                }
            }
            var maxAbsFull = 0.0
            for i in 0..<nFree where i < fixedMask.count && !fixedMask[i] {
                let av = abs(mv[i])
                if av > maxAbsFull { maxAbsFull = av }
            }
            let dmgFrac = maxAbsFull > 1e-18 ? min(1.0, maxAbsDa / maxAbsFull) : 0.0
            if maxAbsDa > 1e-14 {
                let inv = ((peakSignedDa < 0.0) ? -1.0 : 1.0) / maxAbsDa
                for i in 0..<nFree { mv[i] *= inv }
            } else if maxAbsFull > 1e-14 {
                let inv = 1.0 / maxAbsFull
                for i in 0..<nFree { mv[i] *= inv }
            }
            let comp = extractModeComponents(model: model, vec: mv)
            modes.append(SpectralMode1D(
                index: j + 1,
                eigenvalueCoupled: vals[j],
                schurRayleigh: .nan,
                modeCoupled: mv,
                modeDeltaAlpha: comp.da,
                modeFilmU: comp.u,
                modeSubV: comp.vSub,
                damageFraction: dmgFrac,
                isGoldstone: goldstoneIndices.contains(j)
            ))
        }

        return IncrementalStabilityResult1D(
            isIncrementallyStable: (nNeg == 0),
            nNeg: nNeg,
            eigenvalues: Array(vals.prefix(keepCount)),
            modes: modes,
            freeAlphaNodes: freeAlphaNodes,
            freeCoupledDOFs: freeCoupledDOFs,
            fixedMask: fixedMask
        )
    }

    fileprivate static func runSnapshot1D(
        model: PhaseField1DModel,
        zFree: [Double],
        mu: Double,
        alphaLower: [Double]?,
        computeBall: Bool,
        computeCone: Bool,
        kModes: Int,
        subPlasticHistory: PlasticHistory1D?,
        intSlipHistory: InterfaceSlipHistory1D?
    ) -> SpectralStabilitySnapshot1D {
        let fm = model.mesh
        let nNodes = fm.nNodes
        let nFree = model.nFreeDOFs
        let xs = (0..<nNodes).map { fm.nodes[$0] }
        let lbOut = (alphaLower != nil && alphaLower!.count == nNodes)
            ? alphaLower!
            : (model.irreversible ? model.initialDamageLowerBound() : [Double](repeating: 0.0, count: nNodes))
        guard zFree.count == nFree else {
            return SpectralStabilitySnapshot1D(
                mu: mu, xs: xs, alpha: [Double](repeating: 0.0, count: nNodes), alphaLower: lbOut, maxAlpha: 0.0,
                freeAlphaNodes: 0, freeCoupledDOFs: nFree, nNeg: -1, isIncrementallyStable: false,
                modes: [], ballSchurRitzEigs: [], lambdaConeSchur: .nan, lambdaConeCoupled: .nan,
                isConicStable: true, isPurelyBilateral: false,
                coneModeDeltaAlpha: [Double](repeating: 0.0, count: nNodes),
                coneModeFilmU: [Double](repeating: 0.0, count: nNodes),
                coneModeSubV: model.isDeformableSubstrate ? [Double](repeating: 0.0, count: model.subMesh?.nNodes ?? 0) : nil,
                coneModeCoupled: [Double](repeating: 0.0, count: nFree),
                regime: .stateUnstable
            )
        }
        let alpha = (0..<nNodes).map { zFree[fm.alphaNodeToCoupled[$0]] }
        let maxAlpha = alpha.max() ?? 0.0

        let st = model.evalState(
            wFree: zFree, mu: mu, needJac: true,
            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
        )
        guard st.valid, let stiff = st.stiffness, st.residual.count == nFree else {
            return SpectralStabilitySnapshot1D(
                mu: mu, xs: xs, alpha: alpha, alphaLower: lbOut, maxAlpha: maxAlpha,
                freeAlphaNodes: 0, freeCoupledDOFs: nFree, nNeg: -1, isIncrementallyStable: false,
                modes: [], ballSchurRitzEigs: [], lambdaConeSchur: .nan, lambdaConeCoupled: .nan,
                isConicStable: true, isPurelyBilateral: false,
                coneModeDeltaAlpha: [Double](repeating: 0.0, count: nNodes),
                coneModeFilmU: [Double](repeating: 0.0, count: nNodes),
                coneModeSubV: model.isDeformableSubstrate ? [Double](repeating: 0.0, count: model.subMesh?.nNodes ?? 0) : nil,
                coneModeCoupled: [Double](repeating: 0.0, count: nFree),
                regime: .stateUnstable
            )
        }

        let cls = classifyInactiveDamageSet1D(
            model: model, zFree: zFree, residual: st.residual, stiffness: stiff, alphaLower: lbOut
        )
        let coneKind = cls.coneKind
        let fixedMask = cls.fixedMask
        let freeConeNodes = cls.freeConeNodes
        let isPurelyBilateral = !cls.hasUnilateralNode

        var nNeg = 0
        var ballModes: [SpectralMode1D] = []
        var ballPrimarySeed: [Double]? = nil
        var freeCoupledDOFs = fixedMask.reduce(0) { $0 + ($1 ? 0 : 1) }

        if computeBall {
            let inc = runReducedHessianCheck1D(
                model: model, zFree: zFree, stiffness: stiff, fixedMask: fixedMask,
                freeAlphaNodes: freeConeNodes, minA: cls.minA, maxA: cls.maxA,
                kEigenpairs: max(1, kModes), computeSpectrumWhenStable: (freeConeNodes > 0)
            )
            nNeg = inc.nNeg
            ballModes = inc.modes
            freeCoupledDOFs = inc.freeCoupledDOFs
            if nNeg > 0, let firstPhys = inc.modes.first(where: { !$0.isGoldstone && $0.eigenvalueCoupled < 0.0 }) {
                ballPrimarySeed = firstPhys.modeCoupled
            }
        }

        guard freeConeNodes > 0 else {
            return SpectralStabilitySnapshot1D(
                mu: mu, xs: xs, alpha: alpha, alphaLower: lbOut, maxAlpha: maxAlpha,
                freeAlphaNodes: 0, freeCoupledDOFs: freeCoupledDOFs,
                nNeg: nNeg, isIncrementallyStable: (nNeg == 0), modes: ballModes,
                ballSchurRitzEigs: [],
                lambdaConeSchur: computeCone ? .infinity : .nan,
                lambdaConeCoupled: computeCone ? .infinity : .nan,
                isConicStable: true, isPurelyBilateral: false,
                coneModeDeltaAlpha: [Double](repeating: 0.0, count: nNodes),
                coneModeFilmU: [Double](repeating: 0.0, count: nNodes),
                coneModeSubV: model.isDeformableSubstrate ? [Double](repeating: 0.0, count: model.subMesh?.nNodes ?? 0) : nil,
                coneModeCoupled: [Double](repeating: 0.0, count: nFree),
                regime: .purelyElastic
            )
        }

        // Factor mechanical block K_UU (film u, plus substrate v when deformable) once for Schur Ritz & Cone SPG
        var mechDOFs = fm.uSubToCoupled
        if model.isDeformableSubstrate && model.nSubDOFs > 0 {
            for js in 0..<model.nSubDOFs {
                mechDOFs.append(model.nFilmDOFs + js)
            }
        }
        var kU = extractMechanicalSubmatrix(stiffness: stiff, mechDOFs: mechDOFs)
        let diagScale = max(1e-6, kU.maxAbsDiagonal())
        if fm.bc == .periodic && !fm.pinRigidMode && kU.n > 0 {
            let reg0 = max(1e-10, 1e-9 * diagScale)
            for i in 0..<kU.n { kU.values[kU.pattern.diagOffsets[i]] += reg0 }
        }
        var cholU = SparseCholeskyFactor(matrix: kU)
        if !cholU.isCholeskyActive && kU.n > 0 {
            for shiftFactor in [1e-8, 1e-6, 1e-4] {
                var kReg = kU
                let reg = max(1e-10, shiftFactor * diagScale)
                for i in 0..<kReg.n { kReg.values[kReg.pattern.diagOffsets[i]] += reg }
                let cand = SparseCholeskyFactor(matrix: kReg)
                if cand.isCholeskyActive { cholU = cand; break }
            }
        }
        let ldltU: AccelerateLA.SparseLDLTFactor? = (!cholU.isCholeskyActive && kU.n > 0)
            ? AccelerateLA.makeLDLTFactor(kU) : nil

        var sqrtW = [Double](repeating: 1.0, count: nNodes)
        var invSqrtW = [Double](repeating: 1.0, count: nNodes)
        var sDiagMax = 1e-12
        for nd in 0..<nNodes {
            let wNd = max(1e-14, fm.nodalWeights[nd])
            let sw = sqrt(wNd)
            sqrtW[nd] = sw
            invSqrtW[nd] = 1.0 / sw
            if coneKind[nd] != 0 {
                let d = abs(stiff.diagonal(fm.alphaNodeToCoupled[nd])) / wNd
                if d > sDiagMax { sDiagMax = d }
            }
        }
        let sBound = 3.5 * sDiagMax

        func solveMech(_ rhsU: [Double]) -> [Double] {
            if cholU.isCholeskyActive { return cholU.solve(rhsU) }
            if let ldlt = ldltU, let du = ldlt.solve(rhsU) { return du }
            return [Double](repeating: 0.0, count: mechDOFs.count)
        }
        func applySymS(_ tildeV: [Double]) -> (sTildeV: [Double], du: [Double]) {
            var zA = [Double](repeating: 0.0, count: nFree)
            for nd in 0..<nNodes where coneKind[nd] != 0 {
                zA[fm.alphaNodeToCoupled[nd]] = tildeV[nd] * invSqrtW[nd]
            }
            let kz = stiff.matVec(zA)
            var rhsU = [Double](repeating: 0.0, count: mechDOFs.count)
            for (k, fullIdx) in mechDOFs.enumerated() { rhsU[k] = kz[fullIdx] }
            let du = solveMech(rhsU)
            var zFull = zA
            for (k, fullIdx) in mechDOFs.enumerated() { zFull[fullIdx] = -du[k] }
            let kTotal = stiff.matVec(zFull)
            var sTildeV = [Double](repeating: 0.0, count: nNodes)
            for nd in 0..<nNodes where coneKind[nd] != 0 {
                sTildeV[nd] = invSqrtW[nd] * kTotal[fm.alphaNodeToCoupled[nd]]
            }
            return (sTildeV, du)
        }

        var lambdaConeSchur = Double.nan
        var lambdaConeCoupled = Double.nan
        var isConicStable = true
        var coneModeDA = [Double](repeating: 0.0, count: nNodes)
        var coneModeU = [Double](repeating: 0.0, count: nNodes)
        var coneModeSubV: [Double]? = model.isDeformableSubstrate ? [Double](repeating: 0.0, count: model.subMesh?.nNodes ?? 0) : nil
        var coneModeCoupled = [Double](repeating: 0.0, count: nFree)

        if computeCone {
            if !computeBall {
                let inc = runReducedHessianCheck1D(
                    model: model, zFree: zFree, stiffness: stiff, fixedMask: fixedMask,
                    freeAlphaNodes: freeConeNodes, minA: cls.minA, maxA: cls.maxA,
                    kEigenpairs: 1, computeSpectrumWhenStable: false
                )
                nNeg = inc.nNeg
                if nNeg > 0, let first = inc.modes.first(where: { !$0.isGoldstone && $0.eigenvalueCoupled < 0.0 }) {
                    ballPrimarySeed = first.modeCoupled
                }
            }
            let seeds = buildSeeds1D(
                mesh: fm, ell: model.ell, coneKind: coneKind,
                sqrtW: sqrtW, bestTipNd: cls.bestTipNd, eigSeedV0: ballPrimarySeed
            )
            let conicRes = PhaseFieldStabilityAnalyzer.minimizeGeneralConicRayleigh(
                n: nNodes, coneKind: coneKind, sMax: sBound, maxIters: 60, kktTol: 1e-8, seeds: seeds
            ) { tv in applySymS(tv).sTildeV }
            let (daMode, invScale) = PhaseFieldStabilityAnalyzer.canonicalizeConicDeltaAlpha(
                rawTildeMode: conicRes.mode, coneKind: coneKind, invSqrtW: invSqrtW, isPurelyBilateral: isPurelyBilateral
            )
            let (_, duRaw) = applySymS(conicRes.mode)
            var mv = [Double](repeating: 0.0, count: nFree)
            for nd in 0..<nNodes { mv[fm.alphaNodeToCoupled[nd]] = daMode[nd] }
            for (k, fullIdx) in mechDOFs.enumerated() { mv[fullIdx] = -duRaw[k] * invScale }
            let comp = extractModeComponents(model: model, vec: mv)
            coneModeDA = comp.da
            coneModeU = comp.u
            coneModeSubV = comp.vSub
            coneModeCoupled = mv
            lambdaConeSchur = conicRes.lambda
            let stabTol = max(1e-5, 1e-5 * sDiagMax)
            isConicStable = (conicRes.lambda >= -stabTol)
            lambdaConeCoupled = coupledRayleigh1D(stiffness: stiff, fixedMask: fixedMask, vector: mv)
        }

        var enriched: [SpectralMode1D] = []
        let ritzEigs: [Double]
        if !ballModes.isEmpty {
            let ritz = PhaseFieldStabilityAnalyzer.computeSchurRayleighAndRitz(
                nNodes: nNodes, coneKind: coneKind, sqrtW: sqrtW,
                modeDeltaAlphas: ballModes.map(\.modeDeltaAlpha),
                isGoldstoneFlags: ballModes.map(\.isGoldstone),
                extraRitzDeltaAlpha: computeCone ? coneModeDA : nil
            ) { tv in applySymS(tv).sTildeV }
            enriched.reserveCapacity(ballModes.count)
            for (i, m) in ballModes.enumerated() {
                enriched.append(SpectralMode1D(
                    index: m.index,
                    eigenvalueCoupled: m.eigenvalueCoupled,
                    schurRayleigh: ritz.perModeRayleigh[i],
                    modeCoupled: m.modeCoupled,
                    modeDeltaAlpha: m.modeDeltaAlpha,
                    modeFilmU: m.modeFilmU,
                    modeSubV: m.modeSubV,
                    damageFraction: m.damageFraction,
                    isGoldstone: m.isGoldstone
                ))
            }
            ritzEigs = ritz.ritzEigs
        } else {
            ritzEigs = []
        }

        let regime = PhaseFieldStabilityAnalyzer.classifyRegime(
            freeAlphaNodes: freeConeNodes,
            nNeg: nNeg,
            isConicStable: computeCone ? isConicStable : nil
        )
        return SpectralStabilitySnapshot1D(
            mu: mu, xs: xs, alpha: alpha, alphaLower: lbOut, maxAlpha: maxAlpha,
            freeAlphaNodes: freeConeNodes, freeCoupledDOFs: freeCoupledDOFs,
            nNeg: nNeg, isIncrementallyStable: (nNeg == 0), modes: enriched,
            ballSchurRitzEigs: ritzEigs,
            lambdaConeSchur: lambdaConeSchur, lambdaConeCoupled: lambdaConeCoupled,
            isConicStable: isConicStable, isPurelyBilateral: isPurelyBilateral,
            coneModeDeltaAlpha: coneModeDA, coneModeFilmU: coneModeU,
            coneModeSubV: coneModeSubV, coneModeCoupled: coneModeCoupled,
            regime: regime
        )
    }
}

// MARK: - PhaseField1DModel Public Spectral API

extension PhaseField1DModel {
    /// Evaluate 1D reduced-Hessian incremental stability (`N_i(y_i)`) returning up to `kEigenpairs` canonicalized modes.
    public func evalIncrementalStability(
        zFree: [Double],
        mu: Double,
        alphaLower: [Double]? = nil,
        subPlasticHistory: PlasticHistory1D? = nil,
        intSlipHistory: InterfaceSlipHistory1D? = nil,
        kEigenpairs: Int = 6,
        computeSpectrumWhenStable: Bool = false
    ) -> IncrementalStabilityResult1D {
        let st = evalState(
            wFree: zFree, mu: mu, needJac: true,
            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
        )
        guard st.valid, let stiff = st.stiffness, st.residual.count == nFreeDOFs else {
            return IncrementalStabilityResult1D(
                isIncrementallyStable: false, nNeg: -1, eigenvalues: [], modes: [],
                freeAlphaNodes: 0, freeCoupledDOFs: nFreeDOFs,
                fixedMask: [Bool](repeating: false, count: nFreeDOFs)
            )
        }
        let cls = PhaseFieldStability1DAnalyzer.classifyInactiveDamageSet1D(
            model: self, zFree: zFree, residual: st.residual, stiffness: stiff, alphaLower: alphaLower
        )
        return PhaseFieldStability1DAnalyzer.runReducedHessianCheck1D(
            model: self, zFree: zFree, stiffness: stiff, fixedMask: cls.fixedMask,
            freeAlphaNodes: cls.freeConeNodes, minA: cls.minA, maxA: cls.maxA,
            kEigenpairs: kEigenpairs, computeSpectrumWhenStable: computeSpectrumWhenStable
        )
    }

    /// Evaluate 1D cone-constrained Rayleigh stability `min_{delta_alpha in C} (da^T S_1D da) / (da^T W da)`.
    public func evalDiscreteConicStability(
        zFree: [Double],
        mu: Double,
        alphaLower: [Double]? = nil,
        subPlasticHistory: PlasticHistory1D? = nil,
        intSlipHistory: InterfaceSlipHistory1D? = nil
    ) -> DiscreteConicStabilityResult {
        let snap = evalSpectralStabilitySnapshot(
            zFree: zFree, mu: mu, alphaLower: alphaLower,
            computeBall: false, computeCone: true, kModes: 1,
            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
        )
        return DiscreteConicStabilityResult(
            lambdaCone: snap.lambdaConeSchur,
            nNegUnconstrained: snap.nNeg,
            isUnilaterallyStable: snap.isConicStable,
            isPurelyBilateral: snap.isPurelyBilateral,
            modeDeltaAlpha: snap.coneModeDeltaAlpha,
            modeCoupled: snap.coneModeCoupled,
            freeConeNodes: snap.freeAlphaNodes
        )
    }

    /// Unified single-pass 1D Ball (`N_i`) + Cone (`N_i ∩ K_0+`) + Schur `L^2` Ritz snapshot.
    public func evalSpectralStabilitySnapshot(
        zFree: [Double],
        mu: Double,
        alphaLower: [Double]? = nil,
        computeBall: Bool = true,
        computeCone: Bool = true,
        kModes: Int = 6,
        subPlasticHistory: PlasticHistory1D? = nil,
        intSlipHistory: InterfaceSlipHistory1D? = nil
    ) -> SpectralStabilitySnapshot1D {
        PhaseFieldStability1DAnalyzer.runSnapshot1D(
            model: self, zFree: zFree, mu: mu, alphaLower: alphaLower,
            computeBall: computeBall, computeCone: computeCone, kModes: kModes,
            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
        )
    }

    /// 1D energy slice `E_i(y_* + h z^(m)) - E_i(y_*)` over admissible bounds `[hMin, hMax]`.
    public func evalModeEnergySlice(
        zStar: [Double],
        mu: Double,
        modeCoupled: [Double],
        modeDeltaAlpha: [Double],
        alphaLower: [Double],
        subPlasticHistory: PlasticHistory1D? = nil,
        intSlipHistory: InterfaceSlipHistory1D? = nil,
        sampleCount: Int = 31
    ) -> ModeEnergySliceResult {
        let eStar = evalEnergyAndGradient(
            zFree: zStar, mu: mu, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
        ).energy
        return PhaseFieldStabilityAnalyzer.evalModeEnergySlice(
            zStar: zStar, modeCoupled: modeCoupled, modeDeltaAlpha: modeDeltaAlpha,
            alphaLower: alphaLower, alphaNodeToCoupled: mesh.alphaNodeToCoupled,
            energyStar: eStar, sampleCount: sampleCount
        ) { zTry in
            self.evalEnergyAndGradient(
                zFree: zTry, mu: mu, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
            ).energy
        }
    }
}
