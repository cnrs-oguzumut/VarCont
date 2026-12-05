import Foundation
import Accelerate

/// Boundary condition along an axis (`X1` or `X2`) of a rectangular 2D Q1 finite-element domain.
public enum EdgeBC2D: String, CaseIterable, Identifiable, Sendable, Codable {
    case dirichlet = "Dirichlet"
    case natural = "Natural"
    case periodic = "Periodic"

    public var id: String { rawValue }
}

/// Precomputed 2x2 Gauss-point shape values and exact isoparametric physical derivatives for a Q1 quadrilateral.
struct QuadQ1GaussPoint: Sendable {
    var n: (Double, Double, Double, Double)
    var dNdx: (Double, Double, Double, Double)
    var dNdy: (Double, Double, Double, Double)
    var weight: Double // Area-normalized quadrature weight (detJ * w_gp / Area)
}

/// Precomputed per-element connectivity, isoparametric 2x2 Gauss points, and direct CSC scatter tables.
struct QuadElement2D: Sendable {
    var ex: Int
    var ey: Int
    /// Unique mesh node indices in CCW order: (BL, BR, TR, TL).
    var nodes: (Int, Int, Int, Int)
    /// Precomputed 2x2 isoparametric Gauss points (exact for both uniform rectangles and jittered non-uniform quads).
    var gaussPoints: [QuadQ1GaussPoint]
    /// Physical shape-function gradients at the element centroid (xi = 0, eta = 0) for stress/snapshot evaluation.
    var centroidGradX: (Double, Double, Double, Double)
    var centroidGradY: (Double, Double, Double, Double)
    /// Local active entries for the coupled `(w1, w2, alpha)` system (at most 12).
    /// `localSlot`: 0..3 = u1 at corner 0..3, 4..7 = u2 at corner 0..3, 8..11 = alpha at corner 0..3.
    var activeCoupledSlots: [Int]
    var activeCoupledDOFs: [Int]
    var scatterCoupled: [Int]

    /// Local active entries for the decoupled displacement `(w1, w2)` subproblem (at most 8).
    /// `localSlot`: 0..3 = u1 at corner 0..3, 4..7 = u2 at corner 0..3.
    var activeUSlots: [Int]
    var activeUDOFs: [Int]
    var scatterU: [Int]

    /// Local active entries for the decoupled damage `(alpha)` subproblem (4 corners, deduplicated if degenerate).
    var activeAlphaCorners: [Int]
    var activeAlphaDOFs: [Int]
    var scatterAlpha: [Int]
}

/// Structured 4-node C^0 bilinear (`Q1`) quadrilateral mesh on `[0, Lx] x [0, Ly]` for
/// 2D vectorial elasticity + phase-field fracture `(w1, w2, alpha)`.
///
/// Supports all 9 combinations of independent `(bcX, bcY)` boundary conditions, including
/// **Doubly-Periodic (`Periodic x Periodic`, T^2)** with seamless modulo-`(nx, ny)` wrapping
/// across all three nodal fields `(w1, w2, alpha)` and zero Lagrange multipliers.
public struct QuadMesh2D: Sendable {
    public let nx: Int
    public let ny: Int
    public let lx: Double
    public let ly: Double
    public let hx: Double
    public let hy: Double
    public let area: Double
    public let invArea: Double
    public let bcX: EdgeBC2D
    public let bcY: EdgeBC2D
    public let pinRigidModes: Bool
    /// Random nodal jitter fraction in `[0, 0.25]` (0 = uniform Cartesian grid, >0 = distorted non-uniform Q1 quads).
    public let meshJitter: Double
    public let meshJitterSeed: UInt64

    /// Number of unique mesh nodes along X1 and X2 (`nx` if periodic, `nx + 1` otherwise).
    public let nNodeX: Int
    public let nNodeY: Int
    public let nNodes: Int

    /// Free DOF counts for coupled `(w1, w2, alpha)`, decoupled `(w1, w2)`, and damage `alpha`.
    public let nFree: Int
    public let nFreeU: Int
    public let nFreeAlpha: Int

    /// Nodal coordinates for each unique node `0..<nNodes`.
    public let nodeX: [Double]
    public let nodeY: [Double]

    /// Maps unique node index `0..<nNodes` to coupled free DOF index (`-1` if Dirichlet/rigid-pinned).
    public let u1DOF: [Int]
    public let u2DOF: [Int]
    public let alphaDOF: [Int]

    /// Maps unique node index `0..<nNodes` to decoupled displacement subproblem DOF (`-1` if eliminated).
    public let u1SubDOF: [Int]
    public let u2SubDOF: [Int]

    /// Coupled DOF indices corresponding to displacement DOFs (length `nFreeU`, indexed by `uSubDOF`).
    public let uSubToCoupled: [Int]
    /// Coupled DOF indices corresponding to damage DOFs (length `nFreeAlpha`, indexed by `node`).
    public let alphaNodeToCoupled: [Int]
    /// Maps coupled DOF `0..<nFree` to node index if it is an `alpha` DOF, else `-1`.
    public let coupledToAlphaNode: [Int]

    /// Precomputed 2x2 Gauss-Legendre Q1 basis evaluations (identical on every uniform quad element).
    let gaussPoints: [QuadQ1GaussPoint]

    /// Per-element connectivity and CSC scatter indices (length `nx * ny`).
    let elements: [QuadElement2D]

    /// Shared immutable upper-triangle CSC sparsity patterns.
    public let patternCoupled: SparseSymmetricPattern
    public let patternU: SparseSymmetricPattern
    public let patternAlpha: SparseSymmetricPattern

    /// Area-normalized precomputed constant sparse operators:
    /// - `LAlpha`: `(1/Area) int grad(N_a) . grad(N_b) dA` on `patternAlpha`
    /// - `MAlpha`: `(1/Area) int N_a N_b dA` on `patternAlpha`
    /// - `LAlphaCoupled`, `MAlphaCoupled`: same embedded in `patternCoupled`
    /// - `MuCoupled`, `MuSub`: displacement mass matrix `(1/Area) int (N_a N_b) dA` for Winkler substrate
    /// - `SuuCoupled`: displacement H^1 metric embedded in `patternCoupled`
    public let LAlpha: SparseSymmetricCSC
    public let MAlpha: SparseSymmetricCSC
    public let LAlphaCoupled: SparseSymmetricCSC
    public let MAlphaCoupled: SparseSymmetricCSC
    public let MuCoupled: SparseSymmetricCSC
    public let MuSub: SparseSymmetricCSC
    public let SuuCoupled: SparseSymmetricCSC

    /// Exact area-normalized nodal integral weights `(1/Area) int N_i dA` (length `nNodes`, sum == 1.0).
    public let nodalAreaWeights: [Double]

    /// True if at least one axis has periodic boundary conditions.
    public var hasPeriodicBC: Bool { bcX == .periodic || bcY == .periodic }
    /// Maximum exact periodic symmetry multiplicity (4 on T^2, 2 on semi-periodic, 1 if jittered or non-periodic).
    public var periodicMultiplicityCap: Int {
        if meshJitter > 0.0 { return 1 }
        if bcX == .periodic && bcY == .periodic { return 4 }
        if bcX == .periodic || bcY == .periodic { return 2 }
        return 1
    }

    public init(
        nx: Int = 24,
        ny: Int = 16,
        lx: Double = 1.0,
        ly: Double = 0.6,
        bcX: EdgeBC2D = .dirichlet,
        bcY: EdgeBC2D = .natural,
        pinRigidModes: Bool = true,
        meshJitter: Double = 0.0,
        meshJitterSeed: UInt64 = 12345
    ) {
        let minNx = (bcX == .periodic) ? 3 : 2
        let minNy = (bcY == .periodic) ? 3 : 2
        let safeNx = max(minNx, nx)
        let safeNy = max(minNy, ny)
        let safeLx = max(1e-4, lx.isFinite ? lx : 1.0)
        let safeLy = max(1e-4, ly.isFinite ? ly : 0.6)
        let safeJitter = min(0.25, max(0.0, meshJitter.isFinite ? meshJitter : 0.0))

        self.nx = safeNx
        self.ny = safeNy
        self.lx = safeLx
        self.ly = safeLy
        self.hx = safeLx / Double(safeNx)
        self.hy = safeLy / Double(safeNy)
        self.area = safeLx * safeLy
        self.invArea = 1.0 / (safeLx * safeLy)
        self.bcX = bcX
        self.bcY = bcY
        self.pinRigidModes = pinRigidModes
        self.meshJitter = safeJitter
        self.meshJitterSeed = meshJitterSeed

        let nNodeXLoc = (bcX == .periodic) ? safeNx : (safeNx + 1)
        let nNodeYLoc = (bcY == .periodic) ? safeNy : (safeNy + 1)
        let nNodesLoc = nNodeXLoc * nNodeYLoc
        self.nNodeX = nNodeXLoc
        self.nNodeY = nNodeYLoc
        self.nNodes = nNodesLoc

        var nX = [Double](repeating: 0.0, count: nNodesLoc)
        var nY = [Double](repeating: 0.0, count: nNodesLoc)
        var rngState: UInt64 = (meshJitterSeed == 0 ? 0x9E3779B97F4A7C15 : meshJitterSeed)
        func nextSignedUnit() -> Double {
            rngState &+= 0x9E3779B97F4A7C15
            var z = rngState
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z = z ^ (z >> 31)
            let u = Double(z >> 11) * (1.0 / Double(1 << 53))
            return 2.0 * u - 1.0
        }

        let hxLoc = safeLx / Double(safeNx)
        let hyLoc = safeLy / Double(safeNy)
        for ix in 0..<nNodeXLoc {
            let baseX = Double(ix) * hxLoc
            let canJitterX = (safeJitter > 0.0) && (bcX == .periodic || (ix > 0 && ix < safeNx))
            for iy in 0..<nNodeYLoc {
                let id = ix * nNodeYLoc + iy
                let baseY = Double(iy) * hyLoc
                let canJitterY = (safeJitter > 0.0) && (bcY == .periodic || (iy > 0 && iy < safeNy))
                let jx = canJitterX ? (safeJitter * hxLoc * nextSignedUnit()) : 0.0
                let jy = canJitterY ? (safeJitter * hyLoc * nextSignedUnit()) : 0.0
                nX[id] = baseX + jx
                nY[id] = baseY + jy
            }
        }
        self.nodeX = nX
        self.nodeY = nY

        // Assign interleaved free DOFs (w1, w2, alpha) per node
        var u1Map = [Int](repeating: -1, count: nNodesLoc)
        var u2Map = [Int](repeating: -1, count: nNodesLoc)
        var aMap = [Int](repeating: -1, count: nNodesLoc)
        var u1Sub = [Int](repeating: -1, count: nNodesLoc)
        var u2Sub = [Int](repeating: -1, count: nNodesLoc)
        var uSubToC: [Int] = []
        var aNodeToC = [Int](repeating: -1, count: nNodesLoc)
        var cToANode: [Int] = []

        let needsRigidPin = pinRigidModes && (bcX != .dirichlet && bcY != .dirichlet)
        let needsRotPin = needsRigidPin && (bcX == .natural && bcY == .natural)

        var nextCoupled = 0
        var nextU = 0
        for ix in 0..<nNodeXLoc {
            let onDirX = (bcX == .dirichlet) && (ix == 0 || ix == safeNx)
            for iy in 0..<nNodeYLoc {
                let onDirY = (bcY == .dirichlet) && (iy == 0 || iy == safeNy)
                let node = ix * nNodeYLoc + iy

                let isRigidOrigin = needsRigidPin && (ix == 0 && iy == 0)
                let isRotPin = needsRotPin && (ix == safeNx && iy == 0)

                let fixU1 = onDirX || onDirY || isRigidOrigin
                let fixU2 = onDirX || onDirY || isRigidOrigin || isRotPin

                if !fixU1 {
                    u1Map[node] = nextCoupled
                    u1Sub[node] = nextU
                    uSubToC.append(nextCoupled)
                    cToANode.append(-1)
                    nextCoupled += 1
                    nextU += 1
                }
                if !fixU2 {
                    u2Map[node] = nextCoupled
                    u2Sub[node] = nextU
                    uSubToC.append(nextCoupled)
                    cToANode.append(-1)
                    nextCoupled += 1
                    nextU += 1
                }
                // Damage alpha is always free (unilateral bounds 0 <= alpha <= 1 handled by PDAS)
                aMap[node] = nextCoupled
                aNodeToC[node] = nextCoupled
                cToANode.append(node)
                nextCoupled += 1
            }
        }

        self.nFree = nextCoupled
        self.nFreeU = nextU
        self.nFreeAlpha = nNodesLoc
        self.u1DOF = u1Map
        self.u2DOF = u2Map
        self.alphaDOF = aMap
        self.u1SubDOF = u1Sub
        self.u2SubDOF = u2Sub
        self.uSubToCoupled = uSubToC
        self.alphaNodeToCoupled = aNodeToC
        self.coupledToAlphaNode = cToANode

        // 2x2 Gauss-Legendre points on [-1, 1]^2
        let gp1D = [-1.0 / sqrt(3.0), 1.0 / sqrt(3.0)]
        let invHx = 1.0 / (safeLx / Double(safeNx))
        let invHy = 1.0 / (safeLy / Double(safeNy))
        let elemAreaNorm = ((safeLx / Double(safeNx)) * (safeLy / Double(safeNy))) / (safeLx * safeLy)
        var gps: [QuadQ1GaussPoint] = []
        gps.reserveCapacity(4)
        for eta in gp1D {
            let em = 1.0 - eta
            let ep = 1.0 + eta
            for xi in gp1D {
                let xm = 1.0 - xi
                let xp = 1.0 + xi
                // CCW corners: 0=(BL: -1,-1), 1=(BR: +1,-1), 2=(TR: +1,+1), 3=(TL: -1,+1)
                let n0 = 0.25 * xm * em
                let n1 = 0.25 * xp * em
                let n2 = 0.25 * xp * ep
                let n3 = 0.25 * xm * ep

                let dN0dx = -0.25 * em * 2.0 * invHx
                let dN1dx =  0.25 * em * 2.0 * invHx
                let dN2dx =  0.25 * ep * 2.0 * invHx
                let dN3dx = -0.25 * ep * 2.0 * invHx

                let dN0dy = -0.25 * xm * 2.0 * invHy
                let dN1dy = -0.25 * xp * 2.0 * invHy
                let dN2dy =  0.25 * xp * 2.0 * invHy
                let dN3dy =  0.25 * xm * 2.0 * invHy

                // Each 2x2 Gauss weight on [-1,1]^2 is 1.0; Jacobian det(J) = hx*hy/4
                gps.append(QuadQ1GaussPoint(
                    n: (n0, n1, n2, n3),
                    dNdx: (dN0dx, dN1dx, dN2dx, dN3dx),
                    dNdy: (dN0dy, dN1dy, dN2dy, dN3dy),
                    weight: 0.25 * elemAreaNorm
                ))
            }
        }
        self.gaussPoints = gps

        // First pass: collect element connectivity and upper-triangle sparsity graphs
        var upperCoupled = Array(repeating: [Int](), count: nextCoupled)
        var upperU = Array(repeating: [Int](), count: nextU)
        var upperAlpha = Array(repeating: [Int](), count: nNodesLoc)

        struct RawElem {
            var ex: Int, ey: Int
            var nodes: (Int, Int, Int, Int)
            var cSlots: [Int], cDOFs: [Int]
            var uSlots: [Int], uDOFs: [Int]
            var aCorners: [Int], aDOFs: [Int]
        }
        var rawElems: [RawElem] = []
        rawElems.reserveCapacity(safeNx * safeNy)

        func nodeIdx(_ ix: Int, _ iy: Int) -> Int {
            let xWrapped = (bcX == .periodic) ? (ix % safeNx) : ix
            let yWrapped = (bcY == .periodic) ? (iy % safeNy) : iy
            return xWrapped * nNodeYLoc + yWrapped
        }

        for ex in 0..<safeNx {
            for ey in 0..<safeNy {
                let n0 = nodeIdx(ex, ey)
                let n1 = nodeIdx(ex + 1, ey)
                let n2 = nodeIdx(ex + 1, ey + 1)
                let n3 = nodeIdx(ex, ey + 1)
                let cornerNodes = [n0, n1, n2, n3]

                var cSlots: [Int] = []; cSlots.reserveCapacity(12)
                var cDOFs: [Int] = []; cDOFs.reserveCapacity(12)
                var uSlots: [Int] = []; uSlots.reserveCapacity(8)
                var uDOFs: [Int] = []; uDOFs.reserveCapacity(8)
                var aCorners: [Int] = []; aCorners.reserveCapacity(4)
                var aDOFs: [Int] = []; aDOFs.reserveCapacity(4)

                for c in 0..<4 {
                    let nd = cornerNodes[c]
                    let dU1 = u1Map[nd]
                    if dU1 >= 0 {
                        cSlots.append(c)
                        cDOFs.append(dU1)
                        uSlots.append(c)
                        uDOFs.append(u1Sub[nd])
                    }
                    let dU2 = u2Map[nd]
                    if dU2 >= 0 {
                        cSlots.append(4 + c)
                        cDOFs.append(dU2)
                        uSlots.append(4 + c)
                        uDOFs.append(u2Sub[nd])
                    }
                    let dA = aMap[nd]
                    cSlots.append(8 + c)
                    cDOFs.append(dA)
                    aCorners.append(c)
                    aDOFs.append(nd)
                }

                for a in 0..<cDOFs.count {
                    let da = cDOFs[a]
                    for b in a..<cDOFs.count {
                        let db = cDOFs[b]
                        upperCoupled[max(da, db)].append(min(da, db))
                    }
                }
                for a in 0..<uDOFs.count {
                    let da = uDOFs[a]
                    for b in a..<uDOFs.count {
                        let db = uDOFs[b]
                        upperU[max(da, db)].append(min(da, db))
                    }
                }
                for a in 0..<aDOFs.count {
                    let da = aDOFs[a]
                    for b in a..<aDOFs.count {
                        let db = aDOFs[b]
                        upperAlpha[max(da, db)].append(min(da, db))
                    }
                }

                rawElems.append(RawElem(
                    ex: ex, ey: ey, nodes: (n0, n1, n2, n3),
                    cSlots: cSlots, cDOFs: cDOFs,
                    uSlots: uSlots, uDOFs: uDOFs,
                    aCorners: aCorners, aDOFs: aDOFs
                ))
            }
        }

        let patC = SparseSymmetricPattern(n: nextCoupled, upperColumnRows: upperCoupled)
        let patU = SparseSymmetricPattern(n: nextU, upperColumnRows: upperU)
        let patA = SparseSymmetricPattern(n: nNodesLoc, upperColumnRows: upperAlpha)
        self.patternCoupled = patC
        self.patternU = patU
        self.patternAlpha = patA

        // Second pass: pre-index CSC scatter offsets and assemble constant matrices
        var builtElems: [QuadElement2D] = []
        builtElems.reserveCapacity(rawElems.count)

        var lAlphaVals = [Double](repeating: 0.0, count: patA.nnz)
        var mAlphaVals = [Double](repeating: 0.0, count: patA.nnz)
        var lAlphaCVals = [Double](repeating: 0.0, count: patC.nnz)
        var mAlphaCVals = [Double](repeating: 0.0, count: patC.nnz)
        var muCVals = [Double](repeating: 0.0, count: patC.nnz)
        var muUVals = [Double](repeating: 0.0, count: patU.nnz)
        var suuCVals = [Double](repeating: 0.0, count: patC.nnz)
        var nodalW = [Double](repeating: 0.0, count: nNodesLoc)

        let massStab: Double = (bcX != .dirichlet && bcY != .dirichlet) ? 1e-3 : 0.0

        // Helper to compute exact isoparametric Q1 shape functions, physical gradients, and area-normalized weights
        // for any convex quad with corner coordinates (x0..x3, y0..y3) in CCW order (BL, BR, TR, TL).
        let invAreaLoc = self.invArea
        func evalIsoPoint(
            xi: Double, eta: Double,
            x0: Double, x1: Double, x2: Double, x3: Double,
            y0: Double, y1: Double, y2: Double, y3: Double
        ) -> QuadQ1GaussPoint {
            let xm = 1.0 - xi, xp = 1.0 + xi
            let em = 1.0 - eta, ep = 1.0 + eta
            let n0 = 0.25 * xm * em
            let n1 = 0.25 * xp * em
            let n2 = 0.25 * xp * ep
            let n3 = 0.25 * xm * ep

            let d0xi = -0.25 * em, d1xi = 0.25 * em, d2xi = 0.25 * ep, d3xi = -0.25 * ep
            let d0et = -0.25 * xm, d1et = -0.25 * xp, d2et = 0.25 * xp, d3et = 0.25 * xm

            let j11 = x0 * d0xi + x1 * d1xi + x2 * d2xi + x3 * d3xi
            let j12 = x0 * d0et + x1 * d1et + x2 * d2et + x3 * d3et
            let j21 = y0 * d0xi + y1 * d1xi + y2 * d2xi + y3 * d3xi
            let j22 = y0 * d0et + y1 * d1et + y2 * d2et + y3 * d3et
            let detJ = max(1e-18, j11 * j22 - j12 * j21)
            let invDet = 1.0 / detJ

            // [dN/dx; dN/dy] = J^(-T) [dN/dxi; dN/deta] = (1/detJ) * [j22, -j21; -j12, j11] * [dN/dxi; dN/deta]
            let gx0 = invDet * ( j22 * d0xi - j21 * d0et)
            let gx1 = invDet * ( j22 * d1xi - j21 * d1et)
            let gx2 = invDet * ( j22 * d2xi - j21 * d2et)
            let gx3 = invDet * ( j22 * d3xi - j21 * d3et)

            let gy0 = invDet * (-j12 * d0xi + j11 * d0et)
            let gy1 = invDet * (-j12 * d1xi + j11 * d1et)
            let gy2 = invDet * (-j12 * d2xi + j11 * d2et)
            let gy3 = invDet * (-j12 * d3xi + j11 * d3et)

            return QuadQ1GaussPoint(
                n: (n0, n1, n2, n3),
                dNdx: (gx0, gx1, gx2, gx3),
                dNdy: (gy0, gy1, gy2, gy3),
                weight: detJ * invAreaLoc
            )
        }

        let gpCoords = [-1.0 / sqrt(3.0), 1.0 / sqrt(3.0)]
        let uniformCentroid = evalIsoPoint(
            xi: 0.0, eta: 0.0,
            x0: 0.0, x1: hxLoc, x2: hxLoc, x3: 0.0,
            y0: 0.0, y1: 0.0, y2: hyLoc, y3: hyLoc
        )

        for raw in rawElems {
            var scC: [Int] = []
            scC.reserveCapacity((raw.cDOFs.count * (raw.cDOFs.count + 1)) / 2)
            for a in 0..<raw.cDOFs.count {
                let da = raw.cDOFs[a]
                for b in a..<raw.cDOFs.count {
                    scC.append(patC.entryIndex(row: da, col: raw.cDOFs[b])!)
                }
            }

            var scU: [Int] = []
            scU.reserveCapacity((raw.uDOFs.count * (raw.uDOFs.count + 1)) / 2)
            for a in 0..<raw.uDOFs.count {
                let da = raw.uDOFs[a]
                for b in a..<raw.uDOFs.count {
                    scU.append(patU.entryIndex(row: da, col: raw.uDOFs[b])!)
                }
            }

            var scA: [Int] = []
            scA.reserveCapacity(10)
            for a in 0..<raw.aDOFs.count {
                let da = raw.aDOFs[a]
                for b in a..<raw.aDOFs.count {
                    scA.append(patA.entryIndex(row: da, col: raw.aDOFs[b])!)
                }
            }

            let elemGPs: [QuadQ1GaussPoint]
            let centroidGP: QuadQ1GaussPoint
            if safeJitter == 0.0 {
                elemGPs = gps
                centroidGP = uniformCentroid
            } else {
                // Physical corner coordinates with exact periodic wrap (+Lx on rightmost periodic column, +Ly on top row)
                let wrapX1 = (bcX == .periodic && raw.ex == safeNx - 1) ? safeLx : 0.0
                let wrapY1 = (bcY == .periodic && raw.ey == safeNy - 1) ? safeLy : 0.0
                let x0 = nX[raw.nodes.0], y0 = nY[raw.nodes.0]
                let x1 = nX[raw.nodes.1] + wrapX1, y1 = nY[raw.nodes.1]
                let x2 = nX[raw.nodes.2] + wrapX1, y2 = nY[raw.nodes.2] + wrapY1
                let x3 = nX[raw.nodes.3], y3 = nY[raw.nodes.3] + wrapY1

                var egp: [QuadQ1GaussPoint] = []
                egp.reserveCapacity(4)
                for eta in gpCoords {
                    for xi in gpCoords {
                        egp.append(evalIsoPoint(
                            xi: xi, eta: eta,
                            x0: x0, x1: x1, x2: x2, x3: x3,
                            y0: y0, y1: y1, y2: y2, y3: y3
                        ))
                    }
                }
                elemGPs = egp
                centroidGP = evalIsoPoint(
                    xi: 0.0, eta: 0.0,
                    x0: x0, x1: x1, x2: x2, x3: x3,
                    y0: y0, y1: y1, y2: y2, y3: y3
                )
            }

            builtElems.append(QuadElement2D(
                ex: raw.ex, ey: raw.ey, nodes: raw.nodes,
                gaussPoints: elemGPs,
                centroidGradX: centroidGP.dNdx,
                centroidGradY: centroidGP.dNdy,
                activeCoupledSlots: raw.cSlots, activeCoupledDOFs: raw.cDOFs, scatterCoupled: scC,
                activeUSlots: raw.uSlots, activeUDOFs: raw.uDOFs, scatterU: scU,
                activeAlphaCorners: raw.aCorners, activeAlphaDOFs: raw.aDOFs, scatterAlpha: scA
            ))

            // Accumulate constant operators over this element's exact 2x2 isoparametric Gauss points
            let cn = [raw.nodes.0, raw.nodes.1, raw.nodes.2, raw.nodes.3]
            for gp in elemGPs {
                let wt = gp.weight
                let nArr = [gp.n.0, gp.n.1, gp.n.2, gp.n.3]
                let gxArr = [gp.dNdx.0, gp.dNdx.1, gp.dNdx.2, gp.dNdx.3]
                let gyArr = [gp.dNdy.0, gp.dNdy.1, gp.dNdy.2, gp.dNdy.3]

                for c in 0..<4 {
                    nodalW[cn[c]] += wt * nArr[c]
                }

                // Alpha subproblem matrices
                var sAIdx = 0
                for a in 0..<4 {
                    let ca = raw.aCorners[a]
                    for b in a..<4 {
                        let cb = raw.aCorners[b]
                        let kIdx = scA[sAIdx]
                        sAIdx += 1
                        let lap = wt * (gxArr[ca] * gxArr[cb] + gyArr[ca] * gyArr[cb])
                        let mas = wt * (nArr[ca] * nArr[cb])
                        lAlphaVals[kIdx] += lap
                        mAlphaVals[kIdx] += mas
                    }
                }

                // Displacement mass subproblem matrix
                var sUIdx = 0
                for a in 0..<raw.uSlots.count {
                    let sa = raw.uSlots[a]
                    let compA = sa / 4
                    let ca = sa % 4
                    for b in a..<raw.uSlots.count {
                        let sb = raw.uSlots[b]
                        let kIdx = scU[sUIdx]
                        sUIdx += 1
                        if sb / 4 == compA {
                            let cb = sb % 4
                            muUVals[kIdx] += wt * (nArr[ca] * nArr[cb])
                        }
                    }
                }

                // Coupled embeddings
                var sCIdx = 0
                for a in 0..<raw.cSlots.count {
                    let sa = raw.cSlots[a]
                    let compA = sa / 4
                    let ca = sa % 4
                    for b in a..<raw.cSlots.count {
                        let sb = raw.cSlots[b]
                        let kIdx = scC[sCIdx]
                        sCIdx += 1
                        let compB = sb / 4
                        if compA == compB {
                            let cb = sb % 4
                            let lap = wt * (gxArr[ca] * gxArr[cb] + gyArr[ca] * gyArr[cb])
                            let mas = wt * (nArr[ca] * nArr[cb])
                            if compA == 2 {
                                lAlphaCVals[kIdx] += lap
                                mAlphaCVals[kIdx] += mas
                            } else {
                                muCVals[kIdx] += mas
                                suuCVals[kIdx] += lap + massStab * mas
                            }
                        }
                    }
                }
            }
        }

        self.elements = builtElems
        self.LAlpha = SparseSymmetricCSC(pattern: patA, values: lAlphaVals)
        self.MAlpha = SparseSymmetricCSC(pattern: patA, values: mAlphaVals)
        self.LAlphaCoupled = SparseSymmetricCSC(pattern: patC, values: lAlphaCVals)
        self.MAlphaCoupled = SparseSymmetricCSC(pattern: patC, values: mAlphaCVals)
        self.MuCoupled = SparseSymmetricCSC(pattern: patC, values: muCVals)
        self.MuSub = SparseSymmetricCSC(pattern: patU, values: muUVals)
        self.SuuCoupled = SparseSymmetricCSC(pattern: patC, values: suuCVals)
        self.nodalAreaWeights = nodalW
    }

    /// Build the dimensionless coupled H^1 metric `S = blkdiag(S_uu, ell^2 * L_alpha + M_alpha)`.
    public func buildCoupledMetric(ell: Double) -> SparseSymmetricCSC {
        var S = SuuCoupled
        S.addScaled(LAlphaCoupled, scale: ell * ell)
        S.addScaled(MAlphaCoupled, scale: 1.0)
        return S
    }

    /// Extract nodal arrays `(w1, w2, alpha)` on the display grid `(nx+1) x (ny+1)` (row-major `iy * (nx+1) + ix`),
    /// duplicating periodic seam nodes cleanly at `ix == nx` and `iy == ny`.
    public func extractDisplayGridFields(_ zFree: [Double]) -> (w1: [Double], w2: [Double], alpha: [Double]) {
        let gnx = nx + 1
        let gny = ny + 1
        var w1G = [Double](repeating: 0.0, count: gnx * gny)
        var w2G = [Double](repeating: 0.0, count: gnx * gny)
        var aG = [Double](repeating: 0.0, count: gnx * gny)
        guard zFree.count >= nFree else { return (w1G, w2G, aG) }
        for iy in 0..<gny {
            let sy = (bcY == .periodic) ? (iy % ny) : iy
            let rowOff = iy * gnx
            for ix in 0..<gnx {
                let sx = (bcX == .periodic) ? (ix % nx) : ix
                let nd = sx * nNodeY + sy
                let d1 = u1DOF[nd]
                let d2 = u2DOF[nd]
                let da = alphaDOF[nd]
                w1G[rowOff + ix] = d1 >= 0 ? zFree[d1] : 0.0
                w2G[rowOff + ix] = d2 >= 0 ? zFree[d2] : 0.0
                aG[rowOff + ix] = da >= 0 ? zFree[da] : 0.0
            }
        }
        return (w1G, w2G, aG)
    }

    /// Extract exact physical vertex coordinates `(vertexX, vertexY)` on the display grid `(nx+1) x (ny+1)`
    /// (row-major `iy * (nx+1) + ix`), wrapping `+lx` at `ix == nx` and `+ly` at `iy == ny` for periodic seams.
    public func extractDisplayGridCoordinates() -> (vertexX: [Double], vertexY: [Double]) {
        let gnx = nx + 1
        let gny = ny + 1
        var vx = [Double](repeating: 0.0, count: gnx * gny)
        var vy = [Double](repeating: 0.0, count: gnx * gny)
        for iy in 0..<gny {
            let sy = (bcY == .periodic) ? (iy % ny) : iy
            let wrapY = (bcY == .periodic && iy == ny) ? ly : 0.0
            let rowOff = iy * gnx
            for ix in 0..<gnx {
                let sx = (bcX == .periodic) ? (ix % nx) : ix
                let wrapX = (bcX == .periodic && ix == nx) ? lx : 0.0
                let nd = sx * nNodeY + sy
                vx[rowOff + ix] = nodeX[nd] + wrapX
                vy[rowOff + ix] = nodeY[nd] + wrapY
            }
        }
        return (vx, vy)
    }

    /// Exact point-inversion symmetry `(X1, X2) -> (Lx - X1, Ly - X2)` with `(w1, w2, alpha) -> (-w1, -w2, +alpha)`.
    /// Returns `nil` when mesh jitter or an asymmetric corner rigid-body pin breaks point-inversion symmetry.
    public func reflect(_ zFree: [Double]) -> [Double]? {
        guard meshJitter == 0.0 else { return nil }
        let hasAsymmetricPin = pinRigidModes
            && (bcX != .dirichlet && bcY != .dirichlet)
            && !(bcX == .periodic && bcY == .periodic)
        guard !hasAsymmetricPin else { return nil }
        var out = [Double](repeating: 0.0, count: nFree)
        for ix in 0..<nNodeX {
            let ixMir = (bcX == .periodic) ? ((nx - ix) % nx) : (nNodeX - 1 - ix)
            for iy in 0..<nNodeY {
                let iyMir = (bcY == .periodic) ? ((ny - iy) % ny) : (nNodeY - 1 - iy)
                let ndSrc = ix * nNodeY + iy
                let ndDst = ixMir * nNodeY + iyMir

                let s1 = u1DOF[ndSrc], d1 = u1DOF[ndDst]
                if s1 >= 0 && d1 >= 0 { out[d1] = -zFree[s1] }
                let s2 = u2DOF[ndSrc], d2 = u2DOF[ndDst]
                if s2 >= 0 && d2 >= 0 { out[d2] = -zFree[s2] }
                let sa = alphaDOF[ndSrc], da = alphaDOF[ndDst]
                if sa >= 0 && da >= 0 { out[da] = zFree[sa] }
            }
        }
        return out
    }

    /// Periodic translation generators `partial_1 z` (when `bcX == .periodic`) and `partial_2 z` (when `bcY == .periodic`).
    /// On rigid-pinned periodic meshes (`pinRigidModes && bcX != .dirichlet && bcY != .dirichlet`),
    /// subtracts the origin gauge shift `partial_k w(0, 0)` from every free displacement DOF so the
    /// translation tangent lies strictly inside the pinned subspace.
    public func translationModes(of zFree: [Double]) -> [[Double]] {
        guard zFree.count == nFree else { return [] }
        var modes: [[Double]] = []
        let hasOriginPin = pinRigidModes && bcX != .dirichlet && bcY != .dirichlet
        if bcX == .periodic {
            var dx = [Double](repeating: 0.0, count: nFree)
            let nd0P = (1 % nx) * nNodeY
            let nd0M = ((nx - 1) % nx) * nNodeY
            let xSpan0 = (nodeX[nd0P] + (nx == 1 ? lx : 0.0)) - (nodeX[nd0M] - lx)
            let invSpan0 = 1.0 / max(1e-12, xSpan0)
            let gaugeU1 = hasOriginPin ? ((u1DOF[nd0P] >= 0 ? zFree[u1DOF[nd0P]] : 0.0) - (u1DOF[nd0M] >= 0 ? zFree[u1DOF[nd0M]] : 0.0)) * invSpan0 : 0.0
            let gaugeU2 = hasOriginPin ? ((u2DOF[nd0P] >= 0 ? zFree[u2DOF[nd0P]] : 0.0) - (u2DOF[nd0M] >= 0 ? zFree[u2DOF[nd0M]] : 0.0)) * invSpan0 : 0.0
            for ix in 0..<nNodeX {
                let ixP = (ix + 1) % nx
                let ixM = (ix + nx - 1) % nx
                let wrapP = (ix == nx - 1) ? lx : 0.0
                let wrapM = (ix == 0) ? lx : 0.0
                for iy in 0..<nNodeY {
                    let nd = ix * nNodeY + iy
                    let ndP = ixP * nNodeY + iy
                    let ndM = ixM * nNodeY + iy
                    let invSpan = 1.0 / max(1e-12, (nodeX[ndP] + wrapP) - (nodeX[ndM] - wrapM))
                    if u1DOF[nd] >= 0 {
                        let vp = u1DOF[ndP] >= 0 ? zFree[u1DOF[ndP]] : 0.0
                        let vm = u1DOF[ndM] >= 0 ? zFree[u1DOF[ndM]] : 0.0
                        dx[u1DOF[nd]] = (vp - vm) * invSpan - gaugeU1
                    }
                    if u2DOF[nd] >= 0 {
                        let vp = u2DOF[ndP] >= 0 ? zFree[u2DOF[ndP]] : 0.0
                        let vm = u2DOF[ndM] >= 0 ? zFree[u2DOF[ndM]] : 0.0
                        dx[u2DOF[nd]] = (vp - vm) * invSpan - gaugeU2
                    }
                    let da = alphaDOF[nd]
                    dx[da] = (zFree[alphaDOF[ndP]] - zFree[alphaDOF[ndM]]) * invSpan
                }
            }
            modes.append(dx)
        }
        if bcY == .periodic {
            var dy = [Double](repeating: 0.0, count: nFree)
            let nd0P = 1 % ny
            let nd0M = (ny - 1) % ny
            let ySpan0 = (nodeY[nd0P] + (ny == 1 ? ly : 0.0)) - (nodeY[nd0M] - ly)
            let invSpan0 = 1.0 / max(1e-12, ySpan0)
            let gaugeU1 = hasOriginPin ? ((u1DOF[nd0P] >= 0 ? zFree[u1DOF[nd0P]] : 0.0) - (u1DOF[nd0M] >= 0 ? zFree[u1DOF[nd0M]] : 0.0)) * invSpan0 : 0.0
            let gaugeU2 = hasOriginPin ? ((u2DOF[nd0P] >= 0 ? zFree[u2DOF[nd0P]] : 0.0) - (u2DOF[nd0M] >= 0 ? zFree[u2DOF[nd0M]] : 0.0)) * invSpan0 : 0.0
            for ix in 0..<nNodeX {
                for iy in 0..<nNodeY {
                    let iyP = (iy + 1) % ny
                    let iyM = (iy + ny - 1) % ny
                    let wrapP = (iy == ny - 1) ? ly : 0.0
                    let wrapM = (iy == 0) ? ly : 0.0
                    let nd = ix * nNodeY + iy
                    let ndP = ix * nNodeY + iyP
                    let ndM = ix * nNodeY + iyM
                    let invSpan = 1.0 / max(1e-12, (nodeY[ndP] + wrapP) - (nodeY[ndM] - wrapM))
                    if u1DOF[nd] >= 0 {
                        let vp = u1DOF[ndP] >= 0 ? zFree[u1DOF[ndP]] : 0.0
                        let vm = u1DOF[ndM] >= 0 ? zFree[u1DOF[ndM]] : 0.0
                        dy[u1DOF[nd]] = (vp - vm) * invSpan - gaugeU1
                    }
                    if u2DOF[nd] >= 0 {
                        let vp = u2DOF[ndP] >= 0 ? zFree[u2DOF[ndP]] : 0.0
                        let vm = u2DOF[ndM] >= 0 ? zFree[u2DOF[ndM]] : 0.0
                        dy[u2DOF[nd]] = (vp - vm) * invSpan - gaugeU2
                    }
                    let da = alphaDOF[nd]
                    dy[da] = (zFree[alphaDOF[ndP]] - zFree[alphaDOF[ndM]]) * invSpan
                }
            }
            modes.append(dy)
        }
        return modes
    }

    /// Canonicalize eigenvector sign so the peak-magnitude damage component is positive (cracks grow upward in alpha).
    public func canonicalizeSign(_ v: inout [Double]) {
        var bestAbs = 0.0
        var bestVal = 0.0
        for da in alphaNodeToCoupled where da >= 0 && da < v.count {
            let av = abs(v[da])
            if av > bestAbs {
                bestAbs = av
                bestVal = v[da]
            }
        }
        if bestAbs < 1e-14 {
            for val in v {
                let av = abs(val)
                if av > bestAbs { bestAbs = av; bestVal = val }
            }
        }
        if bestVal < 0.0 {
            for i in 0..<v.count { v[i] = -v[i] }
        }
    }

    /// Estimate mode number by counting zero crossings of the mean-subtracted damage eigenvector
    /// along the peak horizontal OR vertical slice (captures both X₁-stripes and X₂-stripes).
    public func modeNumberEstimate(_ v: [Double]) -> Int {
        guard v.count == nFree else { return 1 }
        var meanAlpha = 0.0
        for nd in 0..<nNodes {
            meanAlpha += v[alphaNodeToCoupled[nd]] * nodalAreaWeights[nd]
        }

        func countCrossings(_ slice: [Double], isPeriodic: Bool) -> Int {
            let maxAbs = slice.reduce(0.0) { max($0, abs($1)) }
            let tol = 0.05 * maxAbs
            var firstSign = 0
            var prevSign = 0
            var crossings = 0
            for val in slice {
                let s = val > tol ? 1 : (val < -tol ? -1 : 0)
                if s != 0 {
                    if firstSign == 0 { firstSign = s }
                    if prevSign != 0 && s != prevSign { crossings += 1 }
                    prevSign = s
                }
            }
            if isPeriodic && firstSign != 0 && prevSign != 0 && firstSign != prevSign {
                crossings += 1
            }
            return isPeriodic ? max(1, crossings / 2) : max(1, crossings)
        }

        var bestEnergy = -1.0
        var bestCrossings = 1
        // Horizontal slices (along X1)
        for iy in 0..<nNodeY {
            var slice: [Double] = []
            slice.reserveCapacity(nNodeX)
            var en = 0.0
            for ix in 0..<nNodeX {
                let val = v[alphaNodeToCoupled[ix * nNodeY + iy]] - meanAlpha
                slice.append(val)
                en += val * val
            }
            if en > bestEnergy {
                bestEnergy = en
                bestCrossings = countCrossings(slice, isPeriodic: bcX == .periodic)
            }
        }
        // Vertical slices (along X2)
        for ix in 0..<nNodeX {
            var slice: [Double] = []
            slice.reserveCapacity(nNodeY)
            var en = 0.0
            for iy in 0..<nNodeY {
                let val = v[alphaNodeToCoupled[ix * nNodeY + iy]] - meanAlpha
                slice.append(val)
                en += val * val
            }
            if en > bestEnergy {
                bestEnergy = en
                bestCrossings = countCrossings(slice, isPeriodic: bcY == .periodic)
            }
        }
        return bestCrossings
    }
}
