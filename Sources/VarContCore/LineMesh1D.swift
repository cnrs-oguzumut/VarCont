import Foundation
import Accelerate

/// Boundary condition at `X in {0, L}` for 1D C^0 P1 phase-field fracture and bilayer meshes.
public enum EdgeBC1D: String, CaseIterable, Identifiable, Sendable, Codable {
    case dirichlet = "Dirichlet"
    case periodic = "Periodic"

    public var id: String { rawValue }
}

/// Precomputed 1D Gauss point for a linear P1 element on `[0, L]`.
public struct LineGaussPoint1D: Sendable, Equatable {
    public let x: Double
    public let n0: Double
    public let n1: Double
    public let dNdx0: Double
    public let dNdx1: Double
    /// Length-normalized quadrature weight `w_q / L` (weights across the domain sum to `1.0`).
    public let weight: Double
}

/// Precomputed per-element connectivity and CSC scatter indices on `LineMesh1D`.
public struct LineElement1D: Sendable, Equatable {
    public let index: Int
    public let leftNode: Int
    public let rightNode: Int
    public let h: Double
    public let gaussPoints: [LineGaussPoint1D]
    /// Local active entries in coupled `(w_f, alpha)` order:
    /// `localSlot`: 0 = w(left), 1 = w(right), 2 = alpha(left), 3 = alpha(right).
    public let activeCoupledSlots: [Int]
    public let activeCoupledDOFs: [Int]
    public let scatterCoupled: [Int]

    /// Local active entries in decoupled `w` subproblem (`0 = left`, `1 = right`).
    public let activeUSlots: [Int]
    public let activeUDOFs: [Int]
    public let scatterU: [Int]

    /// Local active entries in decoupled `alpha` subproblem (nodes `[leftNode, rightNode]`).
    public let activeAlphaNodes: [Int]
    public let activeAlphaDOFs: [Int]
    public let scatterAlpha: [Int]
}

/// 1D C^0 linear (P1) finite-element mesh on `[0, L]` with 2-point Gauss-Legendre quadrature.
///
/// Supports:
/// - `.dirichlet`: clamped displacement `w(0) = w(L) = 0`, free damage `alpha` at all `ne + 1` nodes.
///   Coupled `(w, alpha)` DOFs are interleaved node-by-node so `patternCoupled` has exact upper
///   half-bandwidth `bw = 3`, enabling O(n) `UpperBandedMatrix` LAPACK stability and banded Cholesky.
/// - `.periodic`: `S^1` periodic wrapping of `ne` unique nodes across `X = 0 == L`, with optional
///   single-node rigid translation pin `w(0) = 0` (`pinRigidMode = true`).
public struct LineMesh1D: Sendable, Equatable {
    public static let nGauss: Int = 2

    public let ne: Int
    public let lengthL: Double
    public let bc: EdgeBC1D
    public let pinRigidMode: Bool
    public let nodes: [Double] // length ne + 1, spans [0, L]
    public let he: [Double]    // length ne
    public let meshBeta: Double
    public let meshCenterGraded: Bool

    public let nNodes: Int
    public let nFreeU: Int
    public let nFreeAlpha: Int
    public let nFree: Int
    public let nodalWeights: [Double] // length nNodes, sums to 1.0 over [0, L]

    public let uDOF: [Int]          // node -> coupled DOF (`-1` if eliminated)
    public let alphaDOF: [Int]      // node -> coupled DOF
    public let uSubDOF: [Int]       // node -> decoupled U DOF (`-1` if eliminated)
    public let uSubToCoupled: [Int] // length nFreeU -> coupled DOF
    public let alphaNodeToCoupled: [Int]
    public let coupledToAlphaNode: [Int]

    public let elements: [LineElement1D]

    public let patternCoupled: SparseSymmetricPattern
    public let patternU: SparseSymmetricPattern
    public let patternAlpha: SparseSymmetricPattern

    /// Length-normalized precomputed operators:
    public let K1Alpha: SparseSymmetricCSC   // (1/L) int alpha'_a alpha'_b dX
    public let M0Alpha: SparseSymmetricCSC   // (1/L) int alpha_a alpha_b dX
    public let K1U: SparseSymmetricCSC       // (1/L) int N'_a N'_b dX
    public let M0U: SparseSymmetricCSC       // (1/L) int N_a N_b dX
    public let K1AlphaCoupled: SparseSymmetricCSC
    public let M0AlphaCoupled: SparseSymmetricCSC
    public let MuCoupled: SparseSymmetricCSC
    public let SCoupled: SparseSymmetricCSC  // Strictly SPD H^1 metric on coupled `(w, alpha)`

    public let K1UBanded: UpperBandedMatrix?
    public let M0UBanded: UpperBandedMatrix?
    public let K1ABanded: UpperBandedMatrix?
    public let M0ABanded: UpperBandedMatrix?
    public let K1AlphaCoupledBanded: UpperBandedMatrix?
    public let M0AlphaCoupledBanded: UpperBandedMatrix?
    public let MuCoupledBanded: UpperBandedMatrix?
    public let SCoupledBanded: UpperBandedMatrix?

    public init(
        ne: Int = 200,
        lengthL: Double = 1.0,
        bc: EdgeBC1D = .dirichlet,
        pinRigidMode: Bool = false,
        meshBeta: Double = 0.0,
        meshCenterGraded: Bool = false
    ) {
        let safeNe = max(4, ne)
        let safeL = (lengthL.isFinite && lengthL > 1e-4) ? lengthL : 1.0
        self.ne = safeNe
        self.lengthL = safeL
        self.bc = bc
        self.pinRigidMode = (bc == .periodic) ? pinRigidMode : false
        let useGrading = (bc == .dirichlet) && meshBeta.isFinite && meshBeta > 0.0
        self.meshBeta = useGrading ? meshBeta : 0.0
        self.meshCenterGraded = useGrading ? meshCenterGraded : false

        let unitNodes = HermiteMesh1D.makeGradedNodes(
            ne: safeNe,
            beta: self.meshBeta,
            center: self.meshCenterGraded
        )
        let physNodes = unitNodes.map { $0 * safeL }
        var elemH = [Double](repeating: 0.0, count: safeNe)
        for e in 0..<safeNe {
            elemH[e] = max(1e-12, physNodes[e + 1] - physNodes[e])
        }
        self.nodes = physNodes
        self.he = elemH

        let uniqN = (bc == .periodic) ? safeNe : (safeNe + 1)
        self.nNodes = uniqN

        var uDof = [Int](repeating: -1, count: uniqN)
        var aDof = [Int](repeating: 0, count: uniqN)
        var uSub = [Int](repeating: -1, count: uniqN)
        var uToC: [Int] = []
        var aToC = [Int](repeating: 0, count: uniqN)

        var nextCoupled = 0
        var nextSubU = 0
        for nd in 0..<uniqN {
            let isPinnedU: Bool
            switch bc {
            case .dirichlet:
                isPinnedU = (nd == 0 || nd == uniqN - 1)
            case .periodic:
                isPinnedU = (self.pinRigidMode && nd == 0)
            }
            if !isPinnedU {
                uDof[nd] = nextCoupled
                uSub[nd] = nextSubU
                uToC.append(nextCoupled)
                nextCoupled += 1
                nextSubU += 1
            }
            aDof[nd] = nextCoupled
            aToC[nd] = nextCoupled
            nextCoupled += 1
        }

        let nFreeTotal = nextCoupled
        let nU = nextSubU
        self.nFreeU = nU
        self.nFreeAlpha = uniqN
        self.nFree = nFreeTotal
        self.uDOF = uDof
        self.alphaDOF = aDof
        self.uSubDOF = uSub
        self.uSubToCoupled = uToC
        self.alphaNodeToCoupled = aToC

        var cToANode = [Int](repeating: -1, count: nFreeTotal)
        for nd in 0..<uniqN {
            cToANode[aToC[nd]] = nd
        }
        self.coupledToAlphaNode = cToANode

        // 2-point Gauss-Legendre on [0, 1]
        let invSqrt3 = 1.0 / sqrt(3.0)
        let xi0 = 0.5 * (1.0 - invSqrt3)
        let xi1 = 0.5 * (1.0 + invSqrt3)
        let xiArr = [xi0, xi1]

        // Build sparsity graphs
        var colsCoupled = Array(repeating: [Int](), count: nFreeTotal)
        var colsU = Array(repeating: [Int](), count: nU)
        var colsAlpha = Array(repeating: [Int](), count: uniqN)

        struct RawElem {
            var leftNode: Int
            var rightNode: Int
            var h: Double
            var gps: [LineGaussPoint1D]
            var cSlots: [Int]
            var cDOFs: [Int]
            var uSlots: [Int]
            var uDOFs: [Int]
            var aNodes: [Int]
            var aDOFs: [Int]
        }

        var rawElems: [RawElem] = []
        rawElems.reserveCapacity(safeNe)
        let invL = 1.0 / safeL

        for e in 0..<safeNe {
            let nL = e
            let nR = (bc == .periodic && e == safeNe - 1) ? 0 : (e + 1)
            let h = elemH[e]
            let invH = 1.0 / h
            let wElem = 0.5 * h * invL

            var gps: [LineGaussPoint1D] = []
            gps.reserveCapacity(2)
            for q in 0..<2 {
                let xi = xiArr[q]
                gps.append(LineGaussPoint1D(
                    x: physNodes[e] + xi * h,
                    n0: 1.0 - xi,
                    n1: xi,
                    dNdx0: -invH,
                    dNdx1: invH,
                    weight: wElem
                ))
            }

            var cSlots: [Int] = []
            var cDOFs: [Int] = []
            if uDof[nL] >= 0 { cSlots.append(0); cDOFs.append(uDof[nL]) }
            if uDof[nR] >= 0 { cSlots.append(1); cDOFs.append(uDof[nR]) }
            cSlots.append(2); cDOFs.append(aDof[nL])
            cSlots.append(3); cDOFs.append(aDof[nR])

            for i in 0..<cDOFs.count {
                for j in i..<cDOFs.count {
                    let r = min(cDOFs[i], cDOFs[j])
                    let c = max(cDOFs[i], cDOFs[j])
                    colsCoupled[c].append(r)
                }
            }

            var uSlots: [Int] = []
            var uDOFsLoc: [Int] = []
            if uSub[nL] >= 0 { uSlots.append(0); uDOFsLoc.append(uSub[nL]) }
            if uSub[nR] >= 0 { uSlots.append(1); uDOFsLoc.append(uSub[nR]) }
            for i in 0..<uDOFsLoc.count {
                for j in i..<uDOFsLoc.count {
                    let r = min(uDOFsLoc[i], uDOFsLoc[j])
                    let c = max(uDOFsLoc[i], uDOFsLoc[j])
                    colsU[c].append(r)
                }
            }

            let aNodes = (nL == nR) ? [nL] : [nL, nR]
            let aDOFsLoc = aNodes
            for i in 0..<aDOFsLoc.count {
                for j in i..<aDOFsLoc.count {
                    let r = min(aDOFsLoc[i], aDOFsLoc[j])
                    let c = max(aDOFsLoc[i], aDOFsLoc[j])
                    colsAlpha[c].append(r)
                }
            }

            rawElems.append(RawElem(
                leftNode: nL, rightNode: nR, h: h, gps: gps,
                cSlots: cSlots, cDOFs: cDOFs,
                uSlots: uSlots, uDOFs: uDOFsLoc,
                aNodes: aNodes, aDOFs: aDOFsLoc
            ))
        }

        let patCoupled = SparseSymmetricPattern(n: nFreeTotal, upperColumnRows: colsCoupled)
        let patU = SparseSymmetricPattern(n: nU, upperColumnRows: colsU)
        let patAlpha = SparseSymmetricPattern(n: uniqN, upperColumnRows: colsAlpha)
        self.patternCoupled = patCoupled
        self.patternU = patU
        self.patternAlpha = patAlpha

        var builtElems: [LineElement1D] = []
        builtElems.reserveCapacity(safeNe)
        var nodeW = [Double](repeating: 0.0, count: uniqN)

        var k1A = SparseSymmetricCSC(pattern: patAlpha)
        var m0A = SparseSymmetricCSC(pattern: patAlpha)
        var k1U = SparseSymmetricCSC(pattern: patU)
        var m0U = SparseSymmetricCSC(pattern: patU)
        var k1AC = SparseSymmetricCSC(pattern: patCoupled)
        var m0AC = SparseSymmetricCSC(pattern: patCoupled)
        var muC = SparseSymmetricCSC(pattern: patCoupled)
        var sC = SparseSymmetricCSC(pattern: patCoupled)

        let isDirichlet = (bc == .dirichlet)
        var k1UBand = isDirichlet ? UpperBandedMatrix(n: nU, bw: 1) : nil
        var m0UBand = isDirichlet ? UpperBandedMatrix(n: nU, bw: 1) : nil
        var k1ABand = isDirichlet ? UpperBandedMatrix(n: uniqN, bw: 1) : nil
        var m0ABand = isDirichlet ? UpperBandedMatrix(n: uniqN, bw: 1) : nil
        var k1ACBand = isDirichlet ? UpperBandedMatrix(n: nFreeTotal, bw: 3) : nil
        var m0ACBand = isDirichlet ? UpperBandedMatrix(n: nFreeTotal, bw: 3) : nil
        var muCBand = isDirichlet ? UpperBandedMatrix(n: nFreeTotal, bw: 3) : nil
        var sCBand = isDirichlet ? UpperBandedMatrix(n: nFreeTotal, bw: 3) : nil

        let periodicUFloor = (bc == .periodic && !self.pinRigidMode) ? 1e-2 : 0.0

        for e in 0..<safeNe {
            let re = rawElems[e]

            var scC: [Int] = []
            scC.reserveCapacity(re.cDOFs.count * (re.cDOFs.count + 1) / 2)
            for a in 0..<re.cDOFs.count {
                for b in a..<re.cDOFs.count {
                    scC.append(patCoupled.entryIndex(row: re.cDOFs[a], col: re.cDOFs[b])!)
                }
            }

            var scU: [Int] = []
            for a in 0..<re.uDOFs.count {
                for b in a..<re.uDOFs.count {
                    scU.append(patU.entryIndex(row: re.uDOFs[a], col: re.uDOFs[b])!)
                }
            }

            var scA: [Int] = []
            for a in 0..<re.aDOFs.count {
                for b in a..<re.aDOFs.count {
                    scA.append(patAlpha.entryIndex(row: re.aDOFs[a], col: re.aDOFs[b])!)
                }
            }

            builtElems.append(LineElement1D(
                index: e,
                leftNode: re.leftNode,
                rightNode: re.rightNode,
                h: re.h,
                gaussPoints: re.gps,
                activeCoupledSlots: re.cSlots,
                activeCoupledDOFs: re.cDOFs,
                scatterCoupled: scC,
                activeUSlots: re.uSlots,
                activeUDOFs: re.uDOFs,
                scatterU: scU,
                activeAlphaNodes: re.aNodes,
                activeAlphaDOFs: re.aDOFs,
                scatterAlpha: scA
            ))

            for gp in re.gps {
                let wt = gp.weight
                let nArr = [gp.n0, gp.n1]
                let dArr = [gp.dNdx0, gp.dNdx1]
                nodeW[re.leftNode] += wt * gp.n0
                nodeW[re.rightNode] += wt * gp.n1

                // U subproblem operators
                var idxU = 0
                for a in 0..<re.uDOFs.count {
                    let da = re.uDOFs[a]
                    let sa = re.uSlots[a]
                    for b in a..<re.uDOFs.count {
                        let db = re.uDOFs[b]
                        let sb = re.uSlots[b]
                        let kVal = wt * dArr[sa] * dArr[sb]
                        let mVal = wt * nArr[sa] * nArr[sb]
                        let idx = scU[idxU]
                        idxU += 1
                        k1U.values[idx] += kVal
                        m0U.values[idx] += mVal
                        if isDirichlet {
                            let r = min(da, db), c = max(da, db)
                            k1UBand![r, c] += kVal
                            m0UBand![r, c] += mVal
                        }
                    }
                }

                // Alpha subproblem operators
                var idxA = 0
                for a in 0..<re.aDOFs.count {
                    let da = re.aDOFs[a]
                    for b in a..<re.aDOFs.count {
                        let db = re.aDOFs[b]
                        let kVal = wt * dArr[a] * dArr[b]
                        let mVal = wt * nArr[a] * nArr[b]
                        let idx = scA[idxA]
                        idxA += 1
                        k1A.values[idx] += kVal
                        m0A.values[idx] += mVal
                        if isDirichlet {
                            let r = min(da, db), c = max(da, db)
                            k1ABand![r, c] += kVal
                            m0ABand![r, c] += mVal
                        }
                    }
                }

                // Coupled operators
                var idxC = 0
                for a in 0..<re.cDOFs.count {
                    let da = re.cDOFs[a]
                    let sa = re.cSlots[a]
                    let compA = sa < 2 ? 0 : 1
                    let locA = sa & 1
                    for b in a..<re.cDOFs.count {
                        let db = re.cDOFs[b]
                        let sb = re.cSlots[b]
                        let compB = sb < 2 ? 0 : 1
                        let locB = sb & 1
                        let idx = scC[idxC]
                        idxC += 1
                        guard compA == compB else { continue }
                        let kVal = wt * dArr[locA] * dArr[locB]
                        let mVal = wt * nArr[locA] * nArr[locB]
                        if compA == 0 {
                            muC.values[idx] += mVal
                            sC.values[idx] += kVal + periodicUFloor * mVal
                            if isDirichlet {
                                let r = min(da, db), c = max(da, db)
                                muCBand![r, c] += mVal
                                sCBand![r, c] += kVal
                            }
                        } else {
                            k1AC.values[idx] += kVal
                            m0AC.values[idx] += mVal
                            sC.values[idx] += kVal + mVal
                            if isDirichlet {
                                let r = min(da, db), c = max(da, db)
                                k1ACBand![r, c] += kVal
                                m0ACBand![r, c] += mVal
                                sCBand![r, c] += kVal + mVal
                            }
                        }
                    }
                }
            }
        }

        self.elements = builtElems
        self.nodalWeights = nodeW
        self.K1Alpha = k1A
        self.M0Alpha = m0A
        self.K1U = k1U
        self.M0U = m0U
        self.K1AlphaCoupled = k1AC
        self.M0AlphaCoupled = m0AC
        self.MuCoupled = muC
        self.SCoupled = sC
        self.K1UBanded = k1UBand
        self.M0UBanded = m0UBand
        self.K1ABanded = k1ABand
        self.M0ABanded = m0ABand
        self.K1AlphaCoupledBanded = k1ACBand
        self.M0AlphaCoupledBanded = m0ACBand
        self.MuCoupledBanded = muCBand
        self.SCoupledBanded = sCBand
    }

    public func canonicalizeSign(_ v: inout [Double]) {
        let maxAbs = v.reduce(0.0) { max($0, abs($1)) }
        let thresh = 1e-3 * maxAbs
        if let firstSig = v.first(where: { abs($0) > thresh }), firstSig < 0.0 {
            for k in 0..<v.count { v[k] = -v[k] }
        }
    }

    public func modeNumberEstimate(_ v: [Double]) -> Int {
        guard !v.isEmpty else { return 0 }
        let aVals = coupledToAlphaNode.indices.compactMap { ($0 < v.count && coupledToAlphaNode[$0] >= 0) ? v[$0] : nil }
        let seq = aVals.isEmpty ? v : aVals
        let maxAbs = seq.reduce(0.0) { max($0, abs($1)) }
        guard maxAbs > 1e-12 else { return 0 }
        var signs = 0
        var prev = 0
        for x in seq {
            if abs(x) < 1e-2 * maxAbs { continue }
            let s = x > 0 ? 1 : -1
            if prev != 0 && s != prev { signs += 1 }
            prev = s
        }
        return signs + 1
    }
}
