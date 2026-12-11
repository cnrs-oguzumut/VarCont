import Foundation
import Accelerate

/// Transverse out-of-plane foundation constitutive law `Phi_perp(w_z)` for 2D FvK plate buckling.
public enum OutOfPlaneFoundationKind2D: String, CaseIterable, Identifiable, Sendable, Codable {
    case none = "None (Freestanding)"
    case bilateralWinkler = "Bilateral Winkler"
    case unilateralContact = "Unilateral Contact"
    case unilateralCohesiveDelam = "Cohesive Delamination"

    public var id: String { rawValue }

    /// Evaluates transverse out-of-plane foundation energy density `Phi_perp(w_z)` and derivatives `(dPhi/dw_z, d^2Phi/dw_z^2)`.
    @inline(__always)
    public static func evaluate(
        wz: Double,
        kind: OutOfPlaneFoundationKind2D,
        kPerp: Double,
        cohesiveGamma: Double,
        penaltyRatio: Double,
        gaugeFloor: Double = 0.0
    ) -> (energy: Double, d1: Double, d2: Double) {
        let g = max(0.0, gaugeFloor)
        var eVal = 0.5 * g * wz * wz
        var d1Val = g * wz
        var d2Val = g

        let k = max(0.0, kPerp)
        guard k > 0.0 else {
            return (eVal, d1Val, d2Val)
        }

        switch kind {
        case .none:
            break
        case .bilateralWinkler:
            eVal += 0.5 * k * wz * wz
            d1Val += k * wz
            d2Val += k
        case .unilateralContact:
            let kEff = (wz < 0.0) ? (max(1.0, penaltyRatio) * k) : k
            eVal += 0.5 * kEff * wz * wz
            d1Val += kEff * wz
            d2Val += kEff
        case .unilateralCohesiveDelam:
            if wz < 0.0 {
                let kComp = max(1.0, penaltyRatio) * k
                eVal += 0.5 * kComp * wz * wz
                d1Val += kComp * wz
                d2Val += kComp
            } else {
                let gam = max(1e-8, cohesiveGamma)
                let wc = max(1e-8, sqrt(gam / k))
                let kEff = gam / (wc * wc)
                let u = wz / wc
                if u > 40.0 {
                    eVal += gam
                } else {
                    let expTerm = exp(-0.5 * u * u)
                    eVal += gam * (1.0 - expTerm)
                    d1Val += kEff * wz * expTerm
                    d2Val += kEff * (1.0 - u * u) * expTerm
                }
            }
        }
        return (eVal, d1Val, d2Val)
    }
}

/// Opt-in configuration for 2D Föppl–von Kármán + MITC4 out-of-plane buckling (`w_z, theta_x, theta_y`)
/// coupled to 2D Phase-Field Fracture (both 6-DOF single-layer and 8-DOF bilayer).
public struct OutOfPlanePlateConfig2D: Sendable, Equatable, Codable {
    public var enabled: Bool
    public var thicknessHf: Double
    public var foundationKind: OutOfPlaneFoundationKind2D
    public var kPerp: Double
    public var cohesiveGamma: Double
    public var contactPenaltyRatio: Double
    public var degradeBending: Bool
    public var imperfectionAmp: Double

    public init(
        enabled: Bool = false,
        thicknessHf: Double = 0.06,
        foundationKind: OutOfPlaneFoundationKind2D = .bilateralWinkler,
        kPerp: Double = 2.0,
        cohesiveGamma: Double = 0.015,
        contactPenaltyRatio: Double = 50.0,
        degradeBending: Bool = true,
        imperfectionAmp: Double = 1e-3
    ) {
        self.enabled = enabled
        self.thicknessHf = thicknessHf
        self.foundationKind = foundationKind
        self.kPerp = kPerp
        self.cohesiveGamma = cohesiveGamma
        self.contactPenaltyRatio = contactPenaltyRatio
        self.degradeBending = degradeBending
        self.imperfectionAmp = imperfectionAmp
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, thicknessHf, foundationKind, kPerp, cohesiveGamma
        case contactPenaltyRatio, degradeBending, imperfectionAmp
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        thicknessHf = try c.decodeIfPresent(Double.self, forKey: .thicknessHf) ?? 0.06
        foundationKind = try c.decodeIfPresent(OutOfPlaneFoundationKind2D.self, forKey: .foundationKind) ?? .bilateralWinkler
        kPerp = try c.decodeIfPresent(Double.self, forKey: .kPerp) ?? 2.0
        cohesiveGamma = try c.decodeIfPresent(Double.self, forKey: .cohesiveGamma) ?? 0.015
        contactPenaltyRatio = try c.decodeIfPresent(Double.self, forKey: .contactPenaltyRatio) ?? 50.0
        degradeBending = try c.decodeIfPresent(Bool.self, forKey: .degradeBending) ?? true
        imperfectionAmp = try c.decodeIfPresent(Double.self, forKey: .imperfectionAmp) ?? 1e-3
    }
}

/// Precomputed 2x2 Gauss point on a Q1+MITC4 quadrilateral:
/// - `n`: Q1 bilinear shape values `(N0, N1, N2, N3)`
/// - `dNdx`, `dNdy`: physical spatial derivatives `(dN_c/dx, dN_c/dy)`
/// - `bGammaX`, `bGammaY`: exact covariant MITC4 assumed shear rows over local 12-DOF vector
///   `[w_z0..3 (0..3), theta_x0..3 (4..7), theta_y0..3 (8..11)]` giving `gamma = grad(w_z) - theta`
/// - `weight`: area-normalized quadrature weight `det(J) * w_gp / Area`
struct MITC4GaussPoint: Sendable {
    var n: (Double, Double, Double, Double)
    var dNdx: (Double, Double, Double, Double)
    var dNdy: (Double, Double, Double, Double)
    var bGammaX: [Double] // length 12
    var bGammaY: [Double] // length 12
    var weight: Double
}

/// Precomputed plate element connectivity, MITC4 Gauss points, and CSC scatter mapping into `patternPlate`.
struct PlateElement2D: Sendable {
    var ex: Int
    var ey: Int
    var nodes: (Int, Int, Int, Int)
    var gaussPoints: [MITC4GaussPoint]
    /// Element-local DOFs into `0..<nFreePlate` for `[w0..w3, tx0..tx3, ty0..ty3]` (`-1` if eliminated).
    var plateDOFs: [Int] // length 12
    var activeSlots: [Int] // slots in 0..<12 where plateDOFs[slot] >= 0
    var activeDOFs: [Int]  // plateDOFs[slot] for each activeSlot
    var scatterPlate: [Int] // upper-triangle CSC index per (a in 0..<m, b in a..<m)
}

/// 3-DOF Mindlin–Reissner Q1 + MITC4 locking-free plate mesh sharing nodes & element geometry with `QuadMesh2D`.
/// Supports all 9 combinations of `(bcX, bcY)`:
/// - `.dirichlet`: simply-supported `w_z = 0` along that boundary with rotations `(theta_x, theta_y)` free.
/// - `.natural`: `(w_z, theta_x, theta_y)` free along that boundary.
/// - `.periodic`: modulo wrap of `(w_z, theta_x, theta_y)` across the periodic seam.
public struct PlateMesh2D: Sendable {
    public let quadMesh: QuadMesh2D
    public let nx: Int
    public let ny: Int
    public let lx: Double
    public let ly: Double
    public let bcX: EdgeBC2D
    public let bcY: EdgeBC2D
    public let nNodeX: Int
    public let nNodeY: Int
    public let nNodes: Int
    public let nFree: Int

    /// True when neither axis enforces `w_z = 0`, so `w_z = const` is a zero-curvature/zero-shear rigid mode
    /// unless restrained by a positive foundation stiffness or tiny gauge floor.
    public let hasRigidWzMode: Bool

    /// Node -> plate free DOF index (`-1` when eliminated on a Dirichlet boundary for `w_z`).
    public let wDOF: [Int]
    public let txDOF: [Int]
    public let tyDOF: [Int]

    let elements: [PlateElement2D]
    public let patternPlate: SparseSymmetricPattern
    /// Area-normalized scalar mass matrix `(1/Area) int N_a N_b dA` on `patternPlate` (`w_z` DOFs only).
    public let MzPlate: SparseSymmetricCSC

    public init(quadMesh: QuadMesh2D, fixWz: [Bool]? = nil) {
        self.quadMesh = quadMesh
        self.nx = quadMesh.nx
        self.ny = quadMesh.ny
        self.lx = quadMesh.lx
        self.ly = quadMesh.ly
        self.bcX = quadMesh.bcX
        self.bcY = quadMesh.bcY
        self.nNodeX = quadMesh.nNodeX
        self.nNodeY = quadMesh.nNodeY
        self.nNodes = quadMesh.nNodes

        var wMap = [Int](repeating: -1, count: quadMesh.nNodes)
        var txMap = [Int](repeating: -1, count: quadMesh.nNodes)
        var tyMap = [Int](repeating: -1, count: quadMesh.nNodes)
        var nextDOF = 0
        var pinnedNodes: [Int] = []

        if quadMesh.isStructured && fixWz == nil {
            for ix in 0..<quadMesh.nNodeX {
                let onDirX = (quadMesh.bcX == .dirichlet) && (ix == 0 || ix == quadMesh.nx)
                for iy in 0..<quadMesh.nNodeY {
                    let onDirY = (quadMesh.bcY == .dirichlet) && (iy == 0 || iy == quadMesh.ny)
                    let nd = ix * quadMesh.nNodeY + iy
                    if !(onDirX || onDirY) {
                        wMap[nd] = nextDOF
                        nextDOF += 1
                    } else {
                        pinnedNodes.append(nd)
                    }
                    txMap[nd] = nextDOF
                    nextDOF += 1
                    tyMap[nd] = nextDOF
                    nextDOF += 1
                }
            }
        } else {
            for nd in 0..<quadMesh.nNodes {
                let pinNode: Bool
                if let fw = fixWz, nd < fw.count {
                    pinNode = fw[nd]
                } else {
                    pinNode = quadMesh.fixedU1Nodes[nd] && quadMesh.fixedU2Nodes[nd]
                }
                if !pinNode {
                    wMap[nd] = nextDOF
                    nextDOF += 1
                } else {
                    pinnedNodes.append(nd)
                }
                txMap[nd] = nextDOF
                nextDOF += 1
                tyMap[nd] = nextDOF
                nextDOF += 1
            }
        }
        // Check that pinned w_z nodes span at least 3 non-collinear points; otherwise rigid translation or tilt remains free.
        var spansPlane = false
        if pinnedNodes.count >= 3 {
            let p0 = pinnedNodes[0]
            let x0 = quadMesh.nodeX[p0], y0 = quadMesh.nodeY[p0]
            var p1 = -1
            var maxD = 1e-6 * min(quadMesh.lx, quadMesh.ly)
            for nd in pinnedNodes {
                let d = hypot(quadMesh.nodeX[nd] - x0, quadMesh.nodeY[nd] - y0)
                if d > maxD { maxD = d; p1 = nd }
            }
            if p1 >= 0 {
                let vx = quadMesh.nodeX[p1] - x0
                let vy = quadMesh.nodeY[p1] - y0
                let areaTol = 1e-8 * max(1e-12, quadMesh.lx * quadMesh.ly)
                for nd in pinnedNodes {
                    let area2 = abs(vx * (quadMesh.nodeY[nd] - y0) - vy * (quadMesh.nodeX[nd] - x0))
                    if area2 > areaTol {
                        spansPlane = true
                        break
                    }
                }
            }
        }
        self.hasRigidWzMode = !spansPlane
        self.nFree = nextDOF
        self.wDOF = wMap
        self.txDOF = txMap
        self.tyDOF = tyMap

        var upperCols = Array(repeating: [Int](), count: nextDOF)
        struct RawElem {
            var ex: Int
            var ey: Int
            var nodes: (Int, Int, Int, Int)
            var gps: [MITC4GaussPoint]
            var plateDOFs: [Int]
            var activeSlots: [Int]
            var activeDOFs: [Int]
        }
        var rawElems: [RawElem] = []
        rawElems.reserveCapacity(quadMesh.elements.count)

        let gp1D = [-1.0 / sqrt(3.0), 1.0 / sqrt(3.0)]
        let invArea = quadMesh.invArea

        for elem in quadMesh.elements {
            let ex = elem.ex
            let ey = elem.ey
            let nds = elem.nodes
            let nArr = [nds.0, nds.1, nds.2, nds.3]

            // Topological periodic wrap only applies on structured periodic meshes
            let wrapRightX = (quadMesh.isStructured && quadMesh.bcX == .periodic && ex == quadMesh.nx - 1) ? quadMesh.lx : 0.0
            let wrapTopY = (quadMesh.isStructured && quadMesh.bcY == .periodic && ey == quadMesh.ny - 1) ? quadMesh.ly : 0.0
            let cx = [
                quadMesh.nodeX[nds.0],
                quadMesh.nodeX[nds.1] + wrapRightX,
                quadMesh.nodeX[nds.2] + wrapRightX,
                quadMesh.nodeX[nds.3]
            ]
            let cy = [
                quadMesh.nodeY[nds.0],
                quadMesh.nodeY[nds.1],
                quadMesh.nodeY[nds.2] + wrapTopY,
                quadMesh.nodeY[nds.3] + wrapTopY
            ]

            // Covariant MITC4 edge-midpoint sampling vectors (12-DOF local order: w0..3, tx0..3, ty0..3):
            // gamma_xi^A = (w1 - w0)/2 - ((x1 - x0)/4) . (theta0 + theta1), etc.
            var gXiA = [Double](repeating: 0.0, count: 12)
            gXiA[0] = -0.5; gXiA[1] = 0.5
            let dx01 = 0.25 * (cx[1] - cx[0]), dy01 = 0.25 * (cy[1] - cy[0])
            gXiA[4] = -dx01; gXiA[5] = -dx01
            gXiA[8] = -dy01; gXiA[9] = -dy01

            var gXiC = [Double](repeating: 0.0, count: 12)
            gXiC[3] = -0.5; gXiC[2] = 0.5
            let dx32 = 0.25 * (cx[2] - cx[3]), dy32 = 0.25 * (cy[2] - cy[3])
            gXiC[7] = -dx32; gXiC[6] = -dx32
            gXiC[11] = -dy32; gXiC[10] = -dy32

            var gEtaD = [Double](repeating: 0.0, count: 12)
            gEtaD[0] = -0.5; gEtaD[3] = 0.5
            let dx03 = 0.25 * (cx[3] - cx[0]), dy03 = 0.25 * (cy[3] - cy[0])
            gEtaD[4] = -dx03; gEtaD[7] = -dx03
            gEtaD[8] = -dy03; gEtaD[11] = -dy03

            var gEtaB = [Double](repeating: 0.0, count: 12)
            gEtaB[1] = -0.5; gEtaB[2] = 0.5
            let dx12 = 0.25 * (cx[2] - cx[1]), dy12 = 0.25 * (cy[2] - cy[1])
            gEtaB[5] = -dx12; gEtaB[6] = -dx12
            gEtaB[9] = -dy12; gEtaB[10] = -dy12

            var gps: [MITC4GaussPoint] = []
            gps.reserveCapacity(4)
            for eta in gp1D {
                let em = 1.0 - eta, ep = 1.0 + eta
                let wA = 0.5 * em, wC = 0.5 * ep
                for xi in gp1D {
                    let xm = 1.0 - xi, xp = 1.0 + xi
                    let wD = 0.5 * xm, wB = 0.5 * xp

                    let n0 = 0.25 * xm * em
                    let n1 = 0.25 * xp * em
                    let n2 = 0.25 * xp * ep
                    let n3 = 0.25 * xm * ep

                    let dNdXi0 = -0.25 * em, dNdXi1 = 0.25 * em, dNdXi2 = 0.25 * ep, dNdXi3 = -0.25 * ep
                    let dNdEt0 = -0.25 * xm, dNdEt1 = -0.25 * xp, dNdEt2 = 0.25 * xp, dNdEt3 = 0.25 * xm

                    // Jacobian J = [dx/dxi, dy/dxi; dx/deta, dy/deta]
                    let j00 = dNdXi0 * cx[0] + dNdXi1 * cx[1] + dNdXi2 * cx[2] + dNdXi3 * cx[3]
                    let j01 = dNdXi0 * cy[0] + dNdXi1 * cy[1] + dNdXi2 * cy[2] + dNdXi3 * cy[3]
                    let j10 = dNdEt0 * cx[0] + dNdEt1 * cx[1] + dNdEt2 * cx[2] + dNdEt3 * cx[3]
                    let j11 = dNdEt0 * cy[0] + dNdEt1 * cy[1] + dNdEt2 * cy[2] + dNdEt3 * cy[3]
                    let detJ = max(1e-18, j00 * j11 - j01 * j10)
                    let invDet = 1.0 / detJ
                    // J^{-1}
                    let inv00 =  j11 * invDet, inv01 = -j01 * invDet
                    let inv10 = -j10 * invDet, inv11 =  j00 * invDet

                    let dNdx0 = inv00 * dNdXi0 + inv01 * dNdEt0
                    let dNdx1 = inv00 * dNdXi1 + inv01 * dNdEt1
                    let dNdx2 = inv00 * dNdXi2 + inv01 * dNdEt2
                    let dNdx3 = inv00 * dNdXi3 + inv01 * dNdEt3

                    let dNdy0 = inv10 * dNdXi0 + inv11 * dNdEt0
                    let dNdy1 = inv10 * dNdXi1 + inv11 * dNdEt1
                    let dNdy2 = inv10 * dNdXi2 + inv11 * dNdEt2
                    let dNdy3 = inv10 * dNdXi3 + inv11 * dNdEt3

                    var bx = [Double](repeating: 0.0, count: 12)
                    var by = [Double](repeating: 0.0, count: 12)
                    for k in 0..<12 {
                        let gXi = wA * gXiA[k] + wC * gXiC[k]
                        let gEt = wD * gEtaD[k] + wB * gEtaB[k]
                        bx[k] = inv00 * gXi + inv01 * gEt
                        by[k] = inv10 * gXi + inv11 * gEt
                    }

                    gps.append(MITC4GaussPoint(
                        n: (n0, n1, n2, n3),
                        dNdx: (dNdx0, dNdx1, dNdx2, dNdx3),
                        dNdy: (dNdy0, dNdy1, dNdy2, dNdy3),
                        bGammaX: bx,
                        bGammaY: by,
                        weight: detJ * invArea
                    ))
                }
            }

            var pDOFs = [Int](repeating: -1, count: 12)
            for c in 0..<4 {
                let nd = nArr[c]
                pDOFs[c] = wMap[nd]
                pDOFs[4 + c] = txMap[nd]
                pDOFs[8 + c] = tyMap[nd]
            }
            var aSlots: [Int] = []; aSlots.reserveCapacity(12)
            var aDOFs: [Int] = []; aDOFs.reserveCapacity(12)
            for s in 0..<12 where pDOFs[s] >= 0 {
                aSlots.append(s)
                aDOFs.append(pDOFs[s])
            }
            for a in 0..<aDOFs.count {
                let da = aDOFs[a]
                for b in a..<aDOFs.count {
                    let db = aDOFs[b]
                    upperCols[max(da, db)].append(min(da, db))
                }
            }
            rawElems.append(RawElem(
                ex: ex, ey: ey, nodes: nds, gps: gps,
                plateDOFs: pDOFs, activeSlots: aSlots, activeDOFs: aDOFs
            ))
        }

        let patP = SparseSymmetricPattern(n: nextDOF, upperColumnRows: upperCols)
        self.patternPlate = patP

        var mzVals = [Double](repeating: 0.0, count: patP.nnz)
        var builtElems: [PlateElement2D] = []
        builtElems.reserveCapacity(rawElems.count)

        for raw in rawElems {
            let m = raw.activeDOFs.count
            var sc = [Int]()
            sc.reserveCapacity(m * (m + 1) / 2)
            for a in 0..<m {
                let da = raw.activeDOFs[a]
                for b in a..<m {
                    let db = raw.activeDOFs[b]
                    sc.append(patP.entryIndex(row: min(da, db), col: max(da, db))!)
                }
            }

            for gp in raw.gps {
                let wt = gp.weight
                let nVec = [gp.n.0, gp.n.1, gp.n.2, gp.n.3]
                var sIdx = 0
                for a in 0..<m {
                    let sa = raw.activeSlots[a]
                    for b in a..<m {
                        let sb = raw.activeSlots[b]
                        let kIdx = sc[sIdx]
                        sIdx += 1
                        if sa < 4 && sb < 4 {
                            mzVals[kIdx] += wt * (nVec[sa] * nVec[sb])
                        }
                    }
                }
            }

            builtElems.append(PlateElement2D(
                ex: raw.ex,
                ey: raw.ey,
                nodes: raw.nodes,
                gaussPoints: raw.gps,
                plateDOFs: raw.plateDOFs,
                activeSlots: raw.activeSlots,
                activeDOFs: raw.activeDOFs,
                scatterPlate: sc
            ))
        }

        self.elements = builtElems
        self.MzPlate = SparseSymmetricCSC(pattern: patP, values: mzVals)
    }

    /// Extracts nodal transverse deflection `w_z` on the display grid `(nx+1) x (ny+1)` (row-major `iy * (nx+1) + ix`).
    public func extractDisplayGridWz(_ zPlate: [Double]) -> [Double] {
        let gnx = nx + 1
        let gny = ny + 1
        var wzG = [Double](repeating: 0.0, count: gnx * gny)
        guard zPlate.count >= nFree else { return wzG }
        for iy in 0..<gny {
            let sy = (bcY == .periodic) ? (iy % ny) : iy
            let rowOff = iy * gnx
            for ix in 0..<gnx {
                let sx = (bcX == .periodic) ? (ix % nx) : ix
                let nd = sx * nNodeY + sy
                let dw = wDOF[nd]
                wzG[rowOff + ix] = dw >= 0 ? zPlate[dw] : 0.0
            }
        }
        return wzG
    }

    /// Extracts nodal transverse deflection `w_z` directly on unique nodes `0..<nNodes` (unstructured Q1 snapshots).
    public func extractNodalWz(_ zPlate: [Double]) -> [Double] {
        var wzOut = [Double](repeating: 0.0, count: nNodes)
        guard zPlate.count >= nFree else { return wzOut }
        for nd in 0..<nNodes {
            let dw = wDOF[nd]
            wzOut[nd] = dw >= 0 ? zPlate[dw] : 0.0
        }
        return wzOut
    }
}
