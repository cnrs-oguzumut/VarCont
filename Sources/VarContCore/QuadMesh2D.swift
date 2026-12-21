import Foundation
import Accelerate

/// Boundary condition along an axis (`X1` or `X2`) of a rectangular 2D finite-element domain.
public enum EdgeBC2D: String, CaseIterable, Identifiable, Sendable, Codable {
    case dirichlet = "Dirichlet"
    case natural = "Natural"
    case periodic = "Periodic"

    public var id: String { rawValue }
}

/// Finite-element topology for 2D `QuadMesh2D` (4-node bilinear Q1 quads or 3-node linear P1 triangles).
public enum ElementTopology2D: String, CaseIterable, Identifiable, Sendable, Codable {
    case q1Quad = "Q1 Quads"
    case p1Tri = "P1 Triangles"

    public var id: String { rawValue }
}

/// Barycentric interpolation rule mapping up to 3 unique FEM nodes onto a periodic display vertex.
public struct DisplayVertexInterp2D: Sendable, Equatable {
    public let nodeA: Int
    public let nodeB: Int
    public let nodeC: Int
    public let wA: Double
    public let wB: Double
    public let wC: Double

    public init(nodeA: Int, nodeB: Int, t: Double) {
        self.nodeA = nodeA
        self.nodeB = nodeB
        self.nodeC = nodeA
        self.wA = 1.0 - t
        self.wB = t
        self.wC = 0.0
    }

    public init(nodeA: Int, nodeB: Int, nodeC: Int, wA: Double, wB: Double, wC: Double) {
        self.nodeA = nodeA
        self.nodeB = nodeB
        self.nodeC = nodeC
        self.wA = wA
        self.wB = wB
        self.wC = wC
    }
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
    public let elementTopology: ElementTopology2D
    public let nodesPerElement: Int
    public let gpPerElement: Int
    public var isTriangular: Bool { elementTopology == .p1Tri }
    public var totalGaussPoints: Int { elements.count * gpPerElement }
    public var elementCount: Int { elements.count }
    public var triangleNodeTuples: [(Int, Int, Int)] {
        elements.map { ($0.nodes.0, $0.nodes.1, $0.nodes.2) }
    }

    public let nx: Int
    public let ny: Int
    public let isStructured: Bool
    public let xMin: Double
    public let yMin: Double
    public let lx: Double
    public let ly: Double
    public let hx: Double
    public let hy: Double
    public let hChar: Double
    public let area: Double
    public let invArea: Double
    public let bcX: EdgeBC2D
    public let bcY: EdgeBC2D
    public let hasDirichletU: Bool
    public let pinRigidModes: Bool
    /// Random nodal jitter fraction in `[0, 0.25]` (0 = uniform Cartesian grid, >0 = distorted non-uniform Q1 quads).
    public let meshJitter: Double
    public let meshJitterSeed: UInt64
    public let hasGBSnap: Bool
    public let gbSnapSeedCoords: [(Double, Double)]?
    public let geometryFingerprint: UInt64
    public var hasPerturbedVertices: Bool { meshJitter > 0.0 || hasGBSnap }

    /// Number of unique mesh nodes along X1 and X2 (`nx` if periodic, `nx + 1` otherwise).
    public let nNodeX: Int
    public let nNodeY: Int
    public let nNodes: Int

    /// Per-node displacement Dirichlet flags (length `nNodes`).
    public let fixedU1Nodes: [Bool]
    public let fixedU2Nodes: [Bool]

    /// Optional per-node lifting displacement field `u_0(X)` for non-affine boundary zones (`u = mu * u_0 + w`).
    public let u0_1: [Double]?
    public let u0_2: [Double]?
    public var hasCustomLifting: Bool { u0_1 != nil && u0_2 != nil }
    /// Optional per-node interfacial lifting offset `Delta u_0(X) = u_0^f(X) - u_0^s(X)` when film and substrate
    /// have independent Dirichlet BCs (`u^f - u^s = (w^f - w^s) + mu * Delta u_0`).
    public let interfaceDeltaU0_1: [Double]?
    public let interfaceDeltaU0_2: [Double]?
    public var hasInterfaceDeltaU0: Bool { interfaceDeltaU0_1 != nil && interfaceDeltaU0_2 != nil }
    /// Precomputed base strain `(dNdx·u0_1, dNdy·u0_2, dNdy·u0_1 + dNdx·u0_2)` at every Gauss point (`4 * elements.count`) when `hasCustomLifting`.
    let elemGPLiftingStrain: [(Double, Double, Double)]?
    /// Precomputed `Delta u_0(X) = u_0^f - u_0^s` at every Gauss point (`4 * elements.count`) when `hasInterfaceDeltaU0`.
    internal let elemGPInterfaceDeltaU0: [(Double, Double)]?

    /// Flat CCW node indices `(n0, n1, n2, n3)` for every Q1 element (`4 * elements.count`; empty for P1 tris).
    public let quadIndices: [Int32]

    /// Heap-boxed P1-only display/periodic arrays so `QuadMesh2D` stays compact in value-type models.
    private final class P1DisplayStorage: Sendable {
        let triIndices: [Int32]?
        let displayVertexX: [Double]?
        let displayVertexY: [Double]?
        let displayVertexInterp: [DisplayVertexInterp2D]?
        let displayTriToElement: [Int]?
        let elemPhysicalCoords: [((Double, Double), (Double, Double), (Double, Double))]?

        init(
            triIndices: [Int32]?,
            displayVertexX: [Double]?,
            displayVertexY: [Double]?,
            displayVertexInterp: [DisplayVertexInterp2D]?,
            displayTriToElement: [Int]?,
            elemPhysicalCoords: [((Double, Double), (Double, Double), (Double, Double))]?
        ) {
            self.triIndices = triIndices
            self.displayVertexX = displayVertexX
            self.displayVertexY = displayVertexY
            self.displayVertexInterp = displayVertexInterp
            self.displayTriToElement = displayTriToElement
            self.elemPhysicalCoords = elemPhysicalCoords
        }
    }

    private let p1Storage: P1DisplayStorage?

    /// Flat CCW display triangle indices `(n0, n1, n2)` for P1 triangular meshes (`nil` for Q1 quads).
    public var triIndices: [Int32]? { p1Storage?.triIndices }
    /// Optional unwrapped/clipped display vertex coordinates for periodic P1 triangular meshes.
    public var displayVertexX: [Double]? { p1Storage?.displayVertexX }
    public var displayVertexY: [Double]? { p1Storage?.displayVertexY }
    /// Optional linear interpolation rules mapping unique FEM nodes onto `displayVertexX/Y` (periodic P1).
    public var displayVertexInterp: [DisplayVertexInterp2D]? { p1Storage?.displayVertexInterp }
    /// Optional map from display triangle index to FEM element index (when periodic straddling tris are clipped).
    public var displayTriToElement: [Int]? { p1Storage?.displayTriToElement }
    /// Optional unwrapped physical corner coordinates per FEM element for periodic torus P1 meshes.
    public var elemPhysicalCoords: [((Double, Double), (Double, Double), (Double, Double))]? { p1Storage?.elemPhysicalCoords }
    /// Boundary outline segments (`2 * nBdyEdges`, indexing display vertices when present).
    public let boundaryEdges: [Int32]

    /// Map a per-unique-node scalar array onto display vertices (identity when `displayVertexInterp == nil`).
    public func mapNodalToDisplay(_ nodal: [Double]) -> [Double] {
        guard let interp = displayVertexInterp else { return nodal }
        var out = [Double](repeating: 0.0, count: interp.count)
        let n = nodal.count
        for i in 0..<interp.count {
            let r = interp[i]
            let a = (r.nodeA >= 0 && r.nodeA < n) ? nodal[r.nodeA] : 0.0
            let b = (r.nodeB >= 0 && r.nodeB < n) ? nodal[r.nodeB] : a
            let c = (r.nodeC >= 0 && r.nodeC < n) ? nodal[r.nodeC] : a
            out[i] = r.wA * a + r.wB * b + r.wC * c
        }
        return out
    }

    /// Map a per-element scalar array onto display triangles (identity when `displayTriToElement == nil`).
    public func mapElementToDisplay(_ elemVals: [Double]) -> [Double] {
        guard let map = displayTriToElement else { return elemVals }
        var out = [Double](repeating: 0.0, count: map.count)
        let n = elemVals.count
        for i in 0..<map.count {
            let ei = map[i]
            if ei >= 0 && ei < n { out[i] = elemVals[ei] }
        }
        return out
    }

    /// Map a per-element integer array onto display triangles (identity when `displayTriToElement == nil`).
    public func mapElementIntToDisplay(_ elemVals: [Int]) -> [Int] {
        guard let map = displayTriToElement else { return elemVals }
        var out = [Int](repeating: 0, count: map.count)
        let n = elemVals.count
        for i in 0..<map.count {
            let ei = map[i]
            if ei >= 0 && ei < n { out[i] = elemVals[ei] }
        }
        return out
    }

    /// Representative left, right, and center probe node indices (safe for both structured and carved unstructured meshes).
    public let probeLeftNode: Int
    public let probeRightNode: Int
    public let probeMidNode: Int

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

    /// Per-element connectivity and CSC scatter indices (length `elements.count`).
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

    /// Ratio of the minimum element minimum-GP Jacobian determinant to the mean across all elements (`1.0` when uniform).
    public var elementMinDetJRatio: Double {
        guard !elements.isEmpty else { return 1.0 }
        var minW = Double.infinity
        var sumMinW = 0.0
        for el in elements {
            var eMin = Double.infinity
            for gp in el.gaussPoints {
                if gp.weight < eMin { eMin = gp.weight }
            }
            if eMin < minW { minW = eMin }
            sumMinW += eMin
        }
        let mean = sumMinW / Double(elements.count)
        return (mean > 1e-18 && minW.isFinite) ? max(0.0, minW / mean) : 0.0
    }

    /// True if at least one axis has periodic boundary conditions.
    public var hasPeriodicBC: Bool { bcX == .periodic || bcY == .periodic }
    /// Maximum exact periodic symmetry multiplicity (4 on T^2, 2 on semi-periodic, 1 if unstructured, jittered, or non-periodic).
    public var periodicMultiplicityCap: Int {
        if !isStructured || hasPerturbedVertices { return 1 }
        if bcX == .periodic && bcY == .periodic { return 4 }
        if bcX == .periodic || bcY == .periodic { return 2 }
        return 1
    }

    @inline(__always)
    static func evalIsoPoint(
        xi: Double, eta: Double, invArea: Double,
        x0: Double, x1: Double, x2: Double, x3: Double,
        y0: Double, y1: Double, y2: Double, y3: Double
    ) -> (gp: QuadQ1GaussPoint, rawDetJ: Double) {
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
        let rawDetJ = j11 * j22 - j12 * j21
        let detJ = max(1e-18, rawDetJ)
        let invDet = 1.0 / detJ

        let gx0 = invDet * ( j22 * d0xi - j21 * d0et)
        let gx1 = invDet * ( j22 * d1xi - j21 * d1et)
        let gx2 = invDet * ( j22 * d2xi - j21 * d2et)
        let gx3 = invDet * ( j22 * d3xi - j21 * d3et)

        let gy0 = invDet * (-j12 * d0xi + j11 * d0et)
        let gy1 = invDet * (-j12 * d1xi + j11 * d1et)
        let gy2 = invDet * (-j12 * d2xi + j11 * d2et)
        let gy3 = invDet * (-j12 * d3xi + j11 * d3et)

        return (
            QuadQ1GaussPoint(
                n: (n0, n1, n2, n3),
                dNdx: (gx0, gx1, gx2, gx3),
                dNdy: (gy0, gy1, gy2, gy3),
                weight: detJ * invArea
            ),
            rawDetJ
        )
    }

    private struct RawElementBuild {
        var ex: Int
        var ey: Int
        var nodes: (Int, Int, Int, Int)
        var cSlots: [Int]
        var cDOFs: [Int]
        var uSlots: [Int]
        var uDOFs: [Int]
        var aCorners: [Int]
        var aDOFs: [Int]
    }

    private static func buildSparseOperatorsAndElements(
        nNodes: Int,
        nFree: Int,
        nFreeU: Int,
        nodesPerElement: Int = 4,
        elemConnectivities: [(ex: Int, ey: Int, nodes: (Int, Int, Int, Int))],
        u1Map: [Int],
        u2Map: [Int],
        aMap: [Int],
        u1Sub: [Int],
        u2Sub: [Int],
        massStab: Double,
        elemGPsForElement: (_ rawIdx: Int, _ elem: (ex: Int, ey: Int, nodes: (Int, Int, Int, Int))) -> (gps: [QuadQ1GaussPoint], centroid: QuadQ1GaussPoint)
    ) -> (
        elements: [QuadElement2D],
        patternCoupled: SparseSymmetricPattern,
        patternU: SparseSymmetricPattern,
        patternAlpha: SparseSymmetricPattern,
        LAlpha: SparseSymmetricCSC,
        MAlpha: SparseSymmetricCSC,
        LAlphaCoupled: SparseSymmetricCSC,
        MAlphaCoupled: SparseSymmetricCSC,
        MuCoupled: SparseSymmetricCSC,
        MuSub: SparseSymmetricCSC,
        SuuCoupled: SparseSymmetricCSC,
        nodalAreaWeights: [Double]
    ) {
        let npe = nodesPerElement
        var upperCoupled = Array(repeating: [Int](), count: nFree)
        var upperU = Array(repeating: [Int](), count: nFreeU)
        var upperAlpha = Array(repeating: [Int](), count: nNodes)

        var rawElems: [RawElementBuild] = []
        rawElems.reserveCapacity(elemConnectivities.count)

        for item in elemConnectivities {
            let (n0, n1, n2, n3) = item.nodes
            let cornerNodes = [n0, n1, n2, n3]

            var cSlots: [Int] = []; cSlots.reserveCapacity(npe * 3)
            var cDOFs: [Int] = []; cDOFs.reserveCapacity(npe * 3)
            var uSlots: [Int] = []; uSlots.reserveCapacity(npe * 2)
            var uDOFs: [Int] = []; uDOFs.reserveCapacity(npe * 2)
            var aCorners: [Int] = []; aCorners.reserveCapacity(npe)
            var aDOFs: [Int] = []; aDOFs.reserveCapacity(npe)

            for c in 0..<npe {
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

            rawElems.append(RawElementBuild(
                ex: item.ex, ey: item.ey, nodes: item.nodes,
                cSlots: cSlots, cDOFs: cDOFs,
                uSlots: uSlots, uDOFs: uDOFs,
                aCorners: aCorners, aDOFs: aDOFs
            ))
        }

        let patC = SparseSymmetricPattern(n: nFree, upperColumnRows: upperCoupled)
        let patU = SparseSymmetricPattern(n: nFreeU, upperColumnRows: upperU)
        let patA = SparseSymmetricPattern(n: nNodes, upperColumnRows: upperAlpha)

        var builtElems: [QuadElement2D] = []
        builtElems.reserveCapacity(rawElems.count)

        var lAlphaVals = [Double](repeating: 0.0, count: patA.nnz)
        var mAlphaVals = [Double](repeating: 0.0, count: patA.nnz)
        var lAlphaCVals = [Double](repeating: 0.0, count: patC.nnz)
        var mAlphaCVals = [Double](repeating: 0.0, count: patC.nnz)
        var muCVals = [Double](repeating: 0.0, count: patC.nnz)
        var muUVals = [Double](repeating: 0.0, count: patU.nnz)
        var suuCVals = [Double](repeating: 0.0, count: patC.nnz)
        var nodalW = [Double](repeating: 0.0, count: nNodes)

        for (rawIdx, raw) in rawElems.enumerated() {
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

            let (elemGPs, centroidGP) = elemGPsForElement(rawIdx, (raw.ex, raw.ey, raw.nodes))

            builtElems.append(QuadElement2D(
                ex: raw.ex, ey: raw.ey, nodes: raw.nodes,
                gaussPoints: elemGPs,
                centroidGradX: centroidGP.dNdx,
                centroidGradY: centroidGP.dNdy,
                activeCoupledSlots: raw.cSlots, activeCoupledDOFs: raw.cDOFs, scatterCoupled: scC,
                activeUSlots: raw.uSlots, activeUDOFs: raw.uDOFs, scatterU: scU,
                activeAlphaCorners: raw.aCorners, activeAlphaDOFs: raw.aDOFs, scatterAlpha: scA
            ))

            let cn = [raw.nodes.0, raw.nodes.1, raw.nodes.2, raw.nodes.3]
            for gp in elemGPs {
                let wt = gp.weight
                let nArr = [gp.n.0, gp.n.1, gp.n.2, gp.n.3]
                let gxArr = [gp.dNdx.0, gp.dNdx.1, gp.dNdx.2, gp.dNdx.3]
                let gyArr = [gp.dNdy.0, gp.dNdy.1, gp.dNdy.2, gp.dNdy.3]

                for c in 0..<npe {
                    nodalW[cn[c]] += wt * nArr[c]
                }

                var sAIdx = 0
                for a in 0..<npe {
                    let ca = raw.aCorners[a]
                    for b in a..<npe {
                        let cb = raw.aCorners[b]
                        let kIdx = scA[sAIdx]
                        sAIdx += 1
                        let lap = wt * (gxArr[ca] * gxArr[cb] + gyArr[ca] * gyArr[cb])
                        let mas = wt * (nArr[ca] * nArr[cb])
                        lAlphaVals[kIdx] += lap
                        mAlphaVals[kIdx] += mas
                    }
                }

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

        return (
            builtElems, patC, patU, patA,
            SparseSymmetricCSC(pattern: patA, values: lAlphaVals),
            SparseSymmetricCSC(pattern: patA, values: mAlphaVals),
            SparseSymmetricCSC(pattern: patC, values: lAlphaCVals),
            SparseSymmetricCSC(pattern: patC, values: mAlphaCVals),
            SparseSymmetricCSC(pattern: patC, values: muCVals),
            SparseSymmetricCSC(pattern: patU, values: muUVals),
            SparseSymmetricCSC(pattern: patC, values: suuCVals),
            nodalW
        )
    }

    private static func computeBoundaryEdges(quads: [(Int, Int, Int, Int)]) -> [Int32] {
        struct EdgeKey: Hashable {
            let a: Int
            let b: Int
            init(_ u: Int, _ v: Int) {
                if u < v { a = u; b = v } else { a = v; b = u }
            }
        }
        var edgeCounts: [EdgeKey: Int] = [:]
        edgeCounts.reserveCapacity(quads.count * 2)
        var orderedEdges: [(Int, Int)] = []
        orderedEdges.reserveCapacity(quads.count * 4)
        for q in quads {
            let e = [(q.0, q.1), (q.1, q.2), (q.2, q.3), (q.3, q.0)]
            for (u, v) in e {
                let k = EdgeKey(u, v)
                edgeCounts[k, default: 0] += 1
                orderedEdges.append((u, v))
            }
        }
        var out: [Int32] = []
        for (u, v) in orderedEdges {
            if edgeCounts[EdgeKey(u, v)] == 1 {
                out.append(Int32(u))
                out.append(Int32(v))
            }
        }
        return out
    }

    private static func computeBoundaryEdges(tris: [(Int, Int, Int)]) -> [Int32] {
        struct EdgeKey: Hashable {
            let a: Int
            let b: Int
            init(_ u: Int, _ v: Int) {
                if u < v { a = u; b = v } else { a = v; b = u }
            }
        }
        var edgeCounts: [EdgeKey: Int] = [:]
        edgeCounts.reserveCapacity(tris.count * 2)
        var orderedEdges: [(Int, Int)] = []
        orderedEdges.reserveCapacity(tris.count * 3)
        for t in tris {
            let e = [(t.0, t.1), (t.1, t.2), (t.2, t.0)]
            for (u, v) in e {
                let k = EdgeKey(u, v)
                edgeCounts[k, default: 0] += 1
                orderedEdges.append((u, v))
            }
        }
        var out: [Int32] = []
        for (u, v) in orderedEdges {
            if edgeCounts[EdgeKey(u, v)] == 1 {
                out.append(Int32(u))
                out.append(Int32(v))
            }
        }
        return out
    }

    private static func computeInterfaceDeltaGP(
        elements: [QuadElement2D],
        nodesPerElement: Int,
        gpPerElement: Int,
        du1: [Double],
        du2: [Double]
    ) -> [(Double, Double)] {
        var out: [(Double, Double)] = []
        out.reserveCapacity(elements.count * gpPerElement)
        let isTri = (nodesPerElement == 3)
        for elem in elements {
            let (n0, n1, n2, n3) = elem.nodes
            let d1_0 = du1[n0], d1_1 = du1[n1], d1_2 = du1[n2], d1_3 = isTri ? 0.0 : du1[n3]
            let d2_0 = du2[n0], d2_1 = du2[n1], d2_2 = du2[n2], d2_3 = isTri ? 0.0 : du2[n3]
            for gp in elem.gaussPoints {
                let v1 = gp.n.0 * d1_0 + gp.n.1 * d1_1 + gp.n.2 * d1_2 + gp.n.3 * d1_3
                let v2 = gp.n.0 * d2_0 + gp.n.1 * d2_1 + gp.n.2 * d2_2 + gp.n.3 * d2_3
                out.append((v1, v2))
            }
        }
        return out
    }

    private static func computeLiftingGPBaseStrain(
        elements: [QuadElement2D],
        nodesPerElement: Int,
        gpPerElement: Int,
        u0_1: [Double],
        u0_2: [Double]
    ) -> [(Double, Double, Double)] {
        var out: [(Double, Double, Double)] = []
        out.reserveCapacity(elements.count * gpPerElement)
        let isTri = (nodesPerElement == 3)
        for elem in elements {
            let (n0, n1, n2, n3) = elem.nodes
            let u1_0 = u0_1[n0], u1_1 = u0_1[n1], u1_2 = u0_1[n2], u1_3 = isTri ? 0.0 : u0_1[n3]
            let u2_0 = u0_2[n0], u2_1 = u0_2[n1], u2_2 = u0_2[n2], u2_3 = isTri ? 0.0 : u0_2[n3]
            for gp in elem.gaussPoints {
                let e11 = gp.dNdx.0 * u1_0 + gp.dNdx.1 * u1_1 + gp.dNdx.2 * u1_2 + gp.dNdx.3 * u1_3
                let e22 = gp.dNdy.0 * u2_0 + gp.dNdy.1 * u2_1 + gp.dNdy.2 * u2_2 + gp.dNdy.3 * u2_3
                let u1y = gp.dNdy.0 * u1_0 + gp.dNdy.1 * u1_1 + gp.dNdy.2 * u1_2 + gp.dNdy.3 * u1_3
                let u2x = gp.dNdx.0 * u2_0 + gp.dNdx.1 * u2_1 + gp.dNdx.2 * u2_2 + gp.dNdx.3 * u2_3
                out.append((e11, e22, u1y + u2x))
            }
        }
        return out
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
        meshJitterSeed: UInt64 = 12345,
        polycrystalGBSnap: PolycrystalMicrostructure2D? = nil
    ) {
        let minNx = (bcX == .periodic) ? 3 : 2
        let minNy = (bcY == .periodic) ? 3 : 2
        let safeNx = max(minNx, nx)
        let safeNy = max(minNy, ny)
        let safeLx = max(1e-4, lx.isFinite ? lx : 1.0)
        let safeLy = max(1e-4, ly.isFinite ? ly : 0.6)
        let safeJitter = min(0.25, max(0.0, meshJitter.isFinite ? meshJitter : 0.0))

        self.elementTopology = .q1Quad
        self.nodesPerElement = 4
        self.gpPerElement = 4
        self.p1Storage = nil
        self.nx = safeNx
        self.ny = safeNy
        self.isStructured = true
        self.xMin = 0.0
        self.yMin = 0.0
        self.lx = safeLx
        self.ly = safeLy
        let hxLoc = safeLx / Double(safeNx)
        let hyLoc = safeLy / Double(safeNy)
        self.hx = hxLoc
        self.hy = hyLoc
        self.hChar = max(hxLoc, hyLoc)
        self.area = safeLx * safeLy
        let invAreaLoc = 1.0 / (safeLx * safeLy)
        self.invArea = invAreaLoc
        self.bcX = bcX
        self.bcY = bcY
        self.hasDirichletU = (bcX == .dirichlet || bcY == .dirichlet)
        self.pinRigidModes = pinRigidModes
        self.meshJitter = safeJitter
        self.meshJitterSeed = meshJitterSeed
        self.u0_1 = nil
        self.u0_2 = nil
        self.interfaceDeltaU0_1 = nil
        self.interfaceDeltaU0_2 = nil
        self.elemGPLiftingStrain = nil
        self.elemGPInterfaceDeltaU0 = nil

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

        var didSnap = false
        if let poly = polycrystalGBSnap, poly.grains.count > 1 {
            let detFloor = 0.08 * (0.25 * hxLoc * hyLoc)
            let minH = min(hxLoc, hyLoc)
            let snapThresh = 0.45 * minH
            let snapMin = 1e-6 * minH
            let gpC = [-1.0 / sqrt(3.0), 1.0 / sqrt(3.0)]
            @inline(__always) func nodeWrapId(_ ix: Int, _ iy: Int) -> Int {
                let xW = (bcX == .periodic) ? ((ix + safeNx) % safeNx) : ix
                let yW = (bcY == .periodic) ? ((iy + safeNy) % safeNy) : iy
                return xW * nNodeYLoc + yW
            }
            @inline(__always) func structuredQuadMinDetJ(_ ex: Int, _ ey: Int, _ nxArr: [Double], _ nyArr: [Double]) -> Double {
                let wrapX1 = (bcX == .periodic && ex == safeNx - 1) ? safeLx : 0.0
                let wrapY1 = (bcY == .periodic && ey == safeNy - 1) ? safeLy : 0.0
                let i0 = nodeWrapId(ex, ey)
                let i1 = nodeWrapId(ex + 1, ey)
                let i2 = nodeWrapId(ex + 1, ey + 1)
                let i3 = nodeWrapId(ex, ey + 1)
                let x0 = nxArr[i0], y0 = nyArr[i0]
                let x1 = nxArr[i1] + wrapX1, y1 = nyArr[i1]
                let x2 = nxArr[i2] + wrapX1, y2 = nyArr[i2] + wrapY1
                let x3 = nxArr[i3], y3 = nyArr[i3] + wrapY1
                var mDet = Double.infinity
                for eta in gpC {
                    for xi in gpC {
                        let em = 1.0 - eta, ep = 1.0 + eta, xm = 1.0 - xi, xp = 1.0 + xi
                        let j11 = 0.25 * (em * (x1 - x0) + ep * (x2 - x3))
                        let j12 = 0.25 * (xm * (x3 - x0) + xp * (x2 - x1))
                        let j21 = 0.25 * (em * (y1 - y0) + ep * (y2 - y3))
                        let j22 = 0.25 * (xm * (y3 - y0) + xp * (y2 - y1))
                        let dj = j11 * j22 - j12 * j21
                        if dj < mDet { mDet = dj }
                    }
                }
                return mDet
            }

            for ix in 0..<nNodeXLoc {
                let canX = (bcX == .periodic) || (ix > 0 && ix < safeNx)
                for iy in 0..<nNodeYLoc {
                    let canY = (bcY == .periodic) || (iy > 0 && iy < safeNy)
                    guard canX && canY else { continue }
                    let id = ix * nNodeYLoc + iy
                    let (dist, dx, dy) = poly.nearestGBProjection(x: nX[id], y: nY[id])
                    guard dist > snapMin && dist <= snapThresh else { continue }
                    let ox = nX[id], oy = nY[id]
                    let exList = (bcX == .periodic) ? [(ix - 1 + safeNx) % safeNx, ix] : Array(max(0, ix - 1)...min(safeNx - 1, ix))
                    let eyList = (bcY == .periodic) ? [(iy - 1 + safeNy) % safeNy, iy] : Array(max(0, iy - 1)...min(safeNy - 1, iy))
                    var scale = 1.0
                    var accepted = false
                    for _ in 0..<6 {
                        var nxNew = ox + scale * dx
                        var nyNew = oy + scale * dy
                        if bcX != .periodic { nxNew = min(safeLx, max(0.0, nxNew)) }
                        if bcY != .periodic { nyNew = min(safeLy, max(0.0, nyNew)) }
                        nX[id] = nxNew
                        nY[id] = nyNew
                        var ok = true
                        for ex in exList {
                            for ey in eyList {
                                if structuredQuadMinDetJ(ex, ey, nX, nY) < detFloor {
                                    ok = false; break
                                }
                            }
                            if !ok { break }
                        }
                        if ok { accepted = true; didSnap = true; break }
                        scale *= 0.5
                    }
                    if !accepted {
                        nX[id] = ox; nY[id] = oy
                    }
                }
            }
        }
        self.hasGBSnap = didSnap
        self.gbSnapSeedCoords = (polycrystalGBSnap?.grains.isEmpty == false)
            ? polycrystalGBSnap?.grains.map { ($0.seedX, $0.seedY) }
            : nil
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
        var fixU1Arr = [Bool](repeating: false, count: nNodesLoc)
        var fixU2Arr = [Bool](repeating: false, count: nNodesLoc)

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
                fixU1Arr[node] = fixU1
                fixU2Arr[node] = fixU2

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

        self.fixedU1Nodes = fixU1Arr
        self.fixedU2Nodes = fixU2Arr
        self.probeLeftNode = nNodeYLoc / 2
        self.probeRightNode = (nNodeXLoc - 1) * nNodeYLoc + (nNodeYLoc / 2)
        self.probeMidNode = (nNodeXLoc / 2) * nNodeYLoc + (nNodeYLoc / 2)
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

        let gp1D = [-1.0 / sqrt(3.0), 1.0 / sqrt(3.0)]
        let invHx = 1.0 / hxLoc
        let invHy = 1.0 / hyLoc
        let elemAreaNorm = (hxLoc * hyLoc) * invAreaLoc
        var gps: [QuadQ1GaussPoint] = []
        gps.reserveCapacity(4)
        for eta in gp1D {
            let em = 1.0 - eta, ep = 1.0 + eta
            for xi in gp1D {
                let xm = 1.0 - xi, xp = 1.0 + xi
                let n0 = 0.25 * xm * em, n1 = 0.25 * xp * em, n2 = 0.25 * xp * ep, n3 = 0.25 * xm * ep
                let dN0dx = -0.25 * em * 2.0 * invHx, dN1dx = 0.25 * em * 2.0 * invHx
                let dN2dx =  0.25 * ep * 2.0 * invHx, dN3dx = -0.25 * ep * 2.0 * invHx
                let dN0dy = -0.25 * xm * 2.0 * invHy, dN1dy = -0.25 * xp * 2.0 * invHy
                let dN2dy =  0.25 * xp * 2.0 * invHy, dN3dy =  0.25 * xm * 2.0 * invHy
                gps.append(QuadQ1GaussPoint(
                    n: (n0, n1, n2, n3), dNdx: (dN0dx, dN1dx, dN2dx, dN3dx),
                    dNdy: (dN0dy, dN1dy, dN2dy, dN3dy), weight: 0.25 * elemAreaNorm
                ))
            }
        }
        self.gaussPoints = gps

        func nodeIdx(_ ix: Int, _ iy: Int) -> Int {
            let xWrapped = (bcX == .periodic) ? (ix % safeNx) : ix
            let yWrapped = (bcY == .periodic) ? (iy % safeNy) : iy
            return xWrapped * nNodeYLoc + yWrapped
        }

        var conn: [(ex: Int, ey: Int, nodes: (Int, Int, Int, Int))] = []
        conn.reserveCapacity(safeNx * safeNy)
        var qIdx: [Int32] = []
        qIdx.reserveCapacity(safeNx * safeNy * 4)
        var qTuples: [(Int, Int, Int, Int)] = []
        qTuples.reserveCapacity(safeNx * safeNy)
        for ex in 0..<safeNx {
            for ey in 0..<safeNy {
                let q = (nodeIdx(ex, ey), nodeIdx(ex + 1, ey), nodeIdx(ex + 1, ey + 1), nodeIdx(ex, ey + 1))
                conn.append((ex, ey, q))
                qTuples.append(q)
                qIdx.append(Int32(q.0)); qIdx.append(Int32(q.1)); qIdx.append(Int32(q.2)); qIdx.append(Int32(q.3))
            }
        }
        self.quadIndices = qIdx
        self.boundaryEdges = (bcX == .periodic && bcY == .periodic) ? [] : Self.computeBoundaryEdges(quads: qTuples)

        let massStab: Double = (bcX != .dirichlet && bcY != .dirichlet) ? 1e-3 : 0.0
        let gpCoords = [-1.0 / sqrt(3.0), 1.0 / sqrt(3.0)]
        let uniformCentroid = Self.evalIsoPoint(
            xi: 0.0, eta: 0.0, invArea: invAreaLoc,
            x0: 0.0, x1: hxLoc, x2: hxLoc, x3: 0.0,
            y0: 0.0, y1: 0.0, y2: hyLoc, y3: hyLoc
        ).gp

        let built = Self.buildSparseOperatorsAndElements(
            nNodes: nNodesLoc, nFree: nextCoupled, nFreeU: nextU,
            elemConnectivities: conn, u1Map: u1Map, u2Map: u2Map, aMap: aMap, u1Sub: u1Sub, u2Sub: u2Sub,
            massStab: massStab
        ) { _, item in
            if safeJitter == 0.0 && !didSnap {
                return (gps, uniformCentroid)
            }
            let wrapX1 = (bcX == .periodic && item.ex == safeNx - 1) ? safeLx : 0.0
            let wrapY1 = (bcY == .periodic && item.ey == safeNy - 1) ? safeLy : 0.0
            let x0 = nX[item.nodes.0], y0 = nY[item.nodes.0]
            let x1 = nX[item.nodes.1] + wrapX1, y1 = nY[item.nodes.1]
            let x2 = nX[item.nodes.2] + wrapX1, y2 = nY[item.nodes.2] + wrapY1
            let x3 = nX[item.nodes.3], y3 = nY[item.nodes.3] + wrapY1

            var egp: [QuadQ1GaussPoint] = []
            egp.reserveCapacity(4)
            for eta in gpCoords {
                for xi in gpCoords {
                    egp.append(Self.evalIsoPoint(
                        xi: xi, eta: eta, invArea: invAreaLoc,
                        x0: x0, x1: x1, x2: x2, x3: x3,
                        y0: y0, y1: y1, y2: y2, y3: y3
                    ).gp)
                }
            }
            let cg = Self.evalIsoPoint(
                xi: 0.0, eta: 0.0, invArea: invAreaLoc,
                x0: x0, x1: x1, x2: x2, x3: x3,
                y0: y0, y1: y1, y2: y2, y3: y3
            ).gp
            return (egp, cg)
        }

        self.patternCoupled = built.patternCoupled
        self.patternU = built.patternU
        self.patternAlpha = built.patternAlpha
        self.elements = built.elements
        self.LAlpha = built.LAlpha
        self.MAlpha = built.MAlpha
        self.LAlphaCoupled = built.LAlphaCoupled
        self.MAlphaCoupled = built.MAlphaCoupled
        self.MuCoupled = built.MuCoupled
        self.MuSub = built.MuSub
        self.SuuCoupled = built.SuuCoupled
        self.nodalAreaWeights = built.nodalAreaWeights
        self.geometryFingerprint = Self.computeGeometryFingerprint(
            isStructured: true,
            bcX: bcX,
            bcY: bcY,
            nodeX: self.nodeX,
            nodeY: self.nodeY,
            quadIndices: self.quadIndices,
            boundaryEdges: self.boundaryEdges
        )
    }

    private static func computeGeometryFingerprint(
        isStructured: Bool,
        bcX: EdgeBC2D,
        bcY: EdgeBC2D,
        nodeX: [Double],
        nodeY: [Double],
        quadIndices: [Int32],
        boundaryEdges: [Int32],
        interfaceDeltaU0_1: [Double]? = nil,
        interfaceDeltaU0_2: [Double]? = nil
    ) -> UInt64 {
        @inline(__always) func bcTag(_ bc: EdgeBC2D) -> UInt64 {
            switch bc {
            case .dirichlet: return 0
            case .periodic: return 1
            case .natural: return 2
            }
        }
        var h: UInt64 = 14695981039346656037
        @inline(__always) func mix(_ v: UInt64) {
            h ^= v
            h &*= 1099511628211
        }
        mix(isStructured ? 1 : 0)
        mix(bcTag(bcX))
        mix(bcTag(bcY))
        mix(UInt64(nodeX.count))
        for v in nodeX { mix(v.bitPattern) }
        for v in nodeY { mix(v.bitPattern) }
        mix(UInt64(quadIndices.count))
        for q in quadIndices { mix(UInt64(UInt32(bitPattern: q))) }
        mix(UInt64(boundaryEdges.count))
        for b in boundaryEdges { mix(UInt64(UInt32(bitPattern: b))) }
        if let d1 = interfaceDeltaU0_1, let d2 = interfaceDeltaU0_2 {
            mix(1)
            for v in d1 { mix(v.bitPattern) }
            for v in d2 { mix(v.bitPattern) }
        }
        return h
    }

    /// General unstructured isoparametric Q1 mesh initializer (arbitrary carved domains, node-split pre-cracks,
    /// per-component zone boundary conditions, and optional per-node lifting `u_0`).
    public init(
        nodeX: [Double],
        nodeY: [Double],
        quads: [(Int, Int, Int, Int)],
        fixU1: [Bool],
        fixU2: [Bool],
        liftingU0_1: [Double]? = nil,
        liftingU0_2: [Double]? = nil,
        interfaceDeltaU0_1: [Double]? = nil,
        interfaceDeltaU0_2: [Double]? = nil,
        pinRigidModes: Bool = true,
        meshJitter: Double = 0.0,
        meshJitterSeed: UInt64 = 0,
        hasGBSnap: Bool = false,
        gbSnapSeedCoords: [(Double, Double)]? = nil
    ) {
        let rawValidCount = min(nodeX.count, nodeY.count)
        let useFallbackQuad = rawValidCount < 4
        let safeNodeX = useFallbackQuad ? [0.0, 1.0, 1.0, 0.0] : Array(nodeX.prefix(rawValidCount))
        let safeNodeY = useFallbackQuad ? [0.0, 0.0, 1.0, 1.0] : Array(nodeY.prefix(rawValidCount))
        let safeQuads = (useFallbackQuad || quads.isEmpty) ? [(0, 1, 2, 3)] : quads
        let nNodesLoc = safeNodeX.count
        self.elementTopology = .q1Quad
        self.nodesPerElement = 4
        self.gpPerElement = 4
        self.p1Storage = nil
        self.nNodes = nNodesLoc
        self.nodeX = safeNodeX
        self.nodeY = safeNodeY
        self.isStructured = false
        self.bcX = .natural
        self.bcY = .natural
        self.pinRigidModes = pinRigidModes
        self.meshJitter = min(0.25, max(0.0, meshJitter.isFinite ? meshJitter : 0.0))
        self.meshJitterSeed = meshJitterSeed
        self.hasGBSnap = hasGBSnap
        self.gbSnapSeedCoords = gbSnapSeedCoords

        var minX = Double.infinity, maxX = -Double.infinity
        var minY = Double.infinity, maxY = -Double.infinity
        for i in 0..<nNodesLoc {
            let x = self.nodeX[i], y = self.nodeY[i]
            if x < minX { minX = x }
            if x > maxX { maxX = x }
            if y < minY { minY = y }
            if y > maxY { maxY = y }
        }
        if !minX.isFinite { minX = 0.0; maxX = 1.0 }
        if !minY.isFinite { minY = 0.0; maxY = 1.0 }
        let safeLx = max(1e-4, maxX - minX)
        let safeLy = max(1e-4, maxY - minY)
        self.xMin = minX
        self.yMin = minY
        self.lx = safeLx
        self.ly = safeLy

        // Normalize and CCW-orient quads, then compute exact solid area via 2x2 Gauss quadrature.
        let gpCoords = [-1.0 / sqrt(3.0), 1.0 / sqrt(3.0)]
        var orientedQuads: [(Int, Int, Int, Int)] = []
        orientedQuads.reserveCapacity(safeQuads.count)
        var rawArea = 0.0
        for q in safeQuads {
            guard q.0 >= 0 && q.0 < nNodesLoc && q.1 >= 0 && q.1 < nNodesLoc &&
                  q.2 >= 0 && q.2 < nNodesLoc && q.3 >= 0 && q.3 < nNodesLoc else { continue }
            var qq = q
            let ax = self.nodeX[qq.0], ay = self.nodeY[qq.0]
            let bx = self.nodeX[qq.1], by = self.nodeY[qq.1]
            let cx = self.nodeX[qq.2], cy = self.nodeY[qq.2]
            let dx = self.nodeX[qq.3], dy = self.nodeY[qq.3]
            let signedArea2 = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax) + (cx - ax) * (dy - ay) - (cy - ay) * (dx - ax)
            if signedArea2 < 0.0 {
                qq = (qq.0, qq.3, qq.2, qq.1)
            }
            orientedQuads.append(qq)
            for eta in gpCoords {
                for xi in gpCoords {
                    let (_, detJ) = Self.evalIsoPoint(
                        xi: xi, eta: eta, invArea: 1.0,
                        x0: self.nodeX[qq.0], x1: self.nodeX[qq.1], x2: self.nodeX[qq.2], x3: self.nodeX[qq.3],
                        y0: self.nodeY[qq.0], y1: self.nodeY[qq.1], y2: self.nodeY[qq.2], y3: self.nodeY[qq.3]
                    )
                    rawArea += max(1e-18, detJ)
                }
            }
        }
        let safeArea = max(1e-12, rawArea)
        let invAreaLoc = 1.0 / safeArea
        self.area = safeArea
        self.invArea = invAreaLoc

        let approxSide = max(1, Int(round(sqrt(Double(max(1, orientedQuads.count))))))
        self.nx = approxSide
        self.ny = max(1, (orientedQuads.count + approxSide - 1) / approxSide)
        self.nNodeX = approxSide + 1
        self.nNodeY = self.ny + 1
        let hCharLoc = sqrt(safeArea / Double(max(1, orientedQuads.count)))
        self.hx = hCharLoc
        self.hy = hCharLoc
        self.hChar = hCharLoc

        var fixU1Arr = (!useFallbackQuad && fixU1.count == nNodesLoc) ? fixU1 : [Bool](repeating: false, count: nNodesLoc)
        var fixU2Arr = (!useFallbackQuad && fixU2.count == nNodesLoc) ? fixU2 : [Bool](repeating: false, count: nNodesLoc)
        let initCountU1 = fixU1Arr.reduce(0) { $0 + ($1 ? 1 : 0) }
        let initCountU2 = fixU2Arr.reduce(0) { $0 + ($1 ? 1 : 0) }
        self.hasDirichletU = (initCountU1 >= 1 && initCountU2 >= 1 && (initCountU1 + initCountU2) >= 3)

        if pinRigidModes {
            var countU1 = fixU1Arr.reduce(0) { $0 + ($1 ? 1 : 0) }
            var countU2 = fixU2Arr.reduce(0) { $0 + ($1 ? 1 : 0) }
            var minXNode = 0
            var maxXNode = 0
            for nd in 1..<nNodesLoc {
                if self.nodeX[nd] < self.nodeX[minXNode] || (self.nodeX[nd] == self.nodeX[minXNode] && self.nodeY[nd] < self.nodeY[minXNode]) {
                    minXNode = nd
                }
                if self.nodeX[nd] > self.nodeX[maxXNode] || (self.nodeX[nd] == self.nodeX[maxXNode] && self.nodeY[nd] < self.nodeY[maxXNode]) {
                    maxXNode = nd
                }
            }
            if countU1 == 0 {
                fixU1Arr[minXNode] = true
                countU1 += 1
            }
            if countU2 == 0 {
                fixU2Arr[minXNode] = true
                countU2 += 1
            }
            if countU1 + countU2 < 3 {
                var baseNode = -1
                for nd in 0..<nNodesLoc where fixU1Arr[nd] || fixU2Arr[nd] {
                    baseNode = nd
                    break
                }
                if baseNode < 0 { baseNode = minXNode }
                var farNode = maxXNode
                var bestD2 = -1.0
                for nd in 0..<nNodesLoc where nd != baseNode {
                    let dx = self.nodeX[nd] - self.nodeX[baseNode]
                    let dy = self.nodeY[nd] - self.nodeY[baseNode]
                    let d2 = dx * dx + dy * dy
                    if d2 > bestD2 { bestD2 = d2; farNode = nd }
                }
                let dx = abs(self.nodeX[farNode] - self.nodeX[baseNode])
                let dy = abs(self.nodeY[farNode] - self.nodeY[baseNode])
                if dx >= dy && !fixU2Arr[farNode] {
                    fixU2Arr[farNode] = true
                } else if !fixU1Arr[farNode] {
                    fixU1Arr[farNode] = true
                } else {
                    fixU2Arr[farNode] = true
                }
            }
        }

        self.fixedU1Nodes = fixU1Arr
        self.fixedU2Nodes = fixU2Arr

        var u1Map = [Int](repeating: -1, count: nNodesLoc)
        var u2Map = [Int](repeating: -1, count: nNodesLoc)
        var aMap = [Int](repeating: -1, count: nNodesLoc)
        var u1Sub = [Int](repeating: -1, count: nNodesLoc)
        var u2Sub = [Int](repeating: -1, count: nNodesLoc)
        var uSubToC: [Int] = []
        var aNodeToC = [Int](repeating: -1, count: nNodesLoc)
        var cToANode: [Int] = []
        var nextCoupled = 0
        var nextU = 0
        for nd in 0..<nNodesLoc {
            if !fixU1Arr[nd] {
                u1Map[nd] = nextCoupled
                u1Sub[nd] = nextU
                uSubToC.append(nextCoupled)
                cToANode.append(-1)
                nextCoupled += 1
                nextU += 1
            }
            if !fixU2Arr[nd] {
                u2Map[nd] = nextCoupled
                u2Sub[nd] = nextU
                uSubToC.append(nextCoupled)
                cToANode.append(-1)
                nextCoupled += 1
                nextU += 1
            }
            aMap[nd] = nextCoupled
            aNodeToC[nd] = nextCoupled
            cToANode.append(nd)
            nextCoupled += 1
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

        let nxLoc = self.nodeX
        let nyLoc = self.nodeY
        func nearestNode(_ tx: Double, _ ty: Double) -> Int {
            var best = 0
            var bestD2 = Double.infinity
            for nd in 0..<nNodesLoc {
                let dx = nxLoc[nd] - tx, dy = nyLoc[nd] - ty
                let d2 = dx * dx + dy * dy
                if d2 < bestD2 { bestD2 = d2; best = nd }
            }
            return best
        }
        let yMid = 0.5 * (minY + maxY)
        let xMid = 0.5 * (minX + maxX)
        self.probeLeftNode = nearestNode(minX, yMid)
        self.probeRightNode = nearestNode(maxX, yMid)
        self.probeMidNode = nearestNode(xMid, yMid)

        self.gaussPoints = [QuadQ1GaussPoint]()

        var conn: [(ex: Int, ey: Int, nodes: (Int, Int, Int, Int))] = []
        conn.reserveCapacity(orientedQuads.count)
        var qIdx: [Int32] = []
        qIdx.reserveCapacity(orientedQuads.count * 4)
        for (ei, q) in orientedQuads.enumerated() {
            conn.append((ei, 0, q))
            qIdx.append(Int32(q.0)); qIdx.append(Int32(q.1)); qIdx.append(Int32(q.2)); qIdx.append(Int32(q.3))
        }
        self.quadIndices = qIdx
        self.boundaryEdges = Self.computeBoundaryEdges(quads: orientedQuads)

        let massStab: Double = self.hasDirichletU ? 0.0 : 1e-3
        let built = Self.buildSparseOperatorsAndElements(
            nNodes: nNodesLoc, nFree: nextCoupled, nFreeU: nextU,
            elemConnectivities: conn, u1Map: u1Map, u2Map: u2Map, aMap: aMap, u1Sub: u1Sub, u2Sub: u2Sub,
            massStab: massStab
        ) { _, item in
            let x0 = nxLoc[item.nodes.0], y0 = nyLoc[item.nodes.0]
            let x1 = nxLoc[item.nodes.1], y1 = nyLoc[item.nodes.1]
            let x2 = nxLoc[item.nodes.2], y2 = nyLoc[item.nodes.2]
            let x3 = nxLoc[item.nodes.3], y3 = nyLoc[item.nodes.3]
            var egp: [QuadQ1GaussPoint] = []
            egp.reserveCapacity(4)
            for eta in gpCoords {
                for xi in gpCoords {
                    egp.append(Self.evalIsoPoint(
                        xi: xi, eta: eta, invArea: invAreaLoc,
                        x0: x0, x1: x1, x2: x2, x3: x3,
                        y0: y0, y1: y1, y2: y2, y3: y3
                    ).gp)
                }
            }
            let cg = Self.evalIsoPoint(
                xi: 0.0, eta: 0.0, invArea: invAreaLoc,
                x0: x0, x1: x1, x2: x2, x3: x3,
                y0: y0, y1: y1, y2: y2, y3: y3
            ).gp
            return (egp, cg)
        }

        self.patternCoupled = built.patternCoupled
        self.patternU = built.patternU
        self.patternAlpha = built.patternAlpha
        self.elements = built.elements
        self.LAlpha = built.LAlpha
        self.MAlpha = built.MAlpha
        self.LAlphaCoupled = built.LAlphaCoupled
        self.MAlphaCoupled = built.MAlphaCoupled
        self.MuCoupled = built.MuCoupled
        self.MuSub = built.MuSub
        self.SuuCoupled = built.SuuCoupled
        self.nodalAreaWeights = built.nodalAreaWeights

        if !useFallbackQuad, let u1L = liftingU0_1, let u2L = liftingU0_2, u1L.count == nNodesLoc, u2L.count == nNodesLoc {
            self.u0_1 = u1L
            self.u0_2 = u2L
            self.elemGPLiftingStrain = Self.computeLiftingGPBaseStrain(
                elements: built.elements, nodesPerElement: 4, gpPerElement: 4, u0_1: u1L, u0_2: u2L
            )
        } else {
            self.u0_1 = nil
            self.u0_2 = nil
            self.elemGPLiftingStrain = nil
        }

        if !useFallbackQuad, let d1 = interfaceDeltaU0_1, let d2 = interfaceDeltaU0_2, d1.count == nNodesLoc, d2.count == nNodesLoc {
            self.interfaceDeltaU0_1 = d1
            self.interfaceDeltaU0_2 = d2
            self.elemGPInterfaceDeltaU0 = Self.computeInterfaceDeltaGP(
                elements: built.elements, nodesPerElement: 4, gpPerElement: 4, du1: d1, du2: d2
            )
        } else {
            self.interfaceDeltaU0_1 = nil
            self.interfaceDeltaU0_2 = nil
            self.elemGPInterfaceDeltaU0 = nil
        }

        self.geometryFingerprint = Self.computeGeometryFingerprint(
            isStructured: false,
            bcX: .natural,
            bcY: .natural,
            nodeX: self.nodeX,
            nodeY: self.nodeY,
            quadIndices: self.quadIndices,
            boundaryEdges: self.boundaryEdges,
            interfaceDeltaU0_1: self.interfaceDeltaU0_1,
            interfaceDeltaU0_2: self.interfaceDeltaU0_2
        )
    }

    /// General unstructured or periodic torus P1 linear triangular (`T3`) mesh initializer
    /// using exact constant P1 gradients and exact 3-point degree-2 interior Dunavant quadrature
    /// (guaranteeing SPD consistent mass matrices for phase-field, Winkler, and interface operators).
    public init(
        triNodeX: [Double],
        triNodeY: [Double],
        tris: [(Int, Int, Int)],
        elemCoords: [((Double, Double), (Double, Double), (Double, Double))]? = nil,
        displayVertexX: [Double]? = nil,
        displayVertexY: [Double]? = nil,
        displayTriIndices: [Int32]? = nil,
        displayVertexInterp: [DisplayVertexInterp2D]? = nil,
        displayTriToElement: [Int]? = nil,
        bcX: EdgeBC2D = .natural,
        bcY: EdgeBC2D = .natural,
        lx domainLx: Double? = nil,
        ly domainLy: Double? = nil,
        xMin domainXMin: Double? = nil,
        yMin domainYMin: Double? = nil,
        fixedU1Nodes fixU1: [Bool],
        fixedU2Nodes fixU2: [Bool],
        liftingU0_1: [Double]? = nil,
        liftingU0_2: [Double]? = nil,
        interfaceDeltaU0_1: [Double]? = nil,
        interfaceDeltaU0_2: [Double]? = nil,
        pinRigidModes: Bool = true
    ) {
        let rawValidCount = min(triNodeX.count, triNodeY.count)
        let useFallback = (rawValidCount < 3 || tris.isEmpty)
        let safeNodeX = useFallback ? [0.0, 1.0, 0.0] : Array(triNodeX.prefix(rawValidCount))
        let safeNodeY = useFallback ? [0.0, 0.0, 1.0] : Array(triNodeY.prefix(rawValidCount))
        let safeTris = useFallback ? [(0, 1, 2)] : tris
        let nNodesLoc = safeNodeX.count

        self.elementTopology = .p1Tri
        self.nodesPerElement = 3
        self.gpPerElement = 3
        self.nNodes = nNodesLoc
        self.nodeX = safeNodeX
        self.nodeY = safeNodeY
        self.isStructured = false
        self.bcX = useFallback ? .natural : bcX
        self.bcY = useFallback ? .natural : bcY
        self.pinRigidModes = pinRigidModes
        self.meshJitter = 0.0
        self.meshJitterSeed = 0
        self.hasGBSnap = false
        self.gbSnapSeedCoords = nil

        var minX = domainXMin ?? Double.infinity
        var maxX = (domainXMin != nil && domainLx != nil) ? (domainXMin! + domainLx!) : -Double.infinity
        var minY = domainYMin ?? Double.infinity
        var maxY = (domainYMin != nil && domainLy != nil) ? (domainYMin! + domainLy!) : -Double.infinity
        if !minX.isFinite || !maxX.isFinite || !minY.isFinite || !maxY.isFinite {
            minX = .infinity; maxX = -.infinity; minY = .infinity; maxY = -.infinity
            let bx = displayVertexX ?? safeNodeX
            let by = displayVertexY ?? safeNodeY
            for i in 0..<min(bx.count, by.count) {
                let x = bx[i], y = by[i]
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
            if !minX.isFinite { minX = 0.0; maxX = 1.0 }
            if !minY.isFinite { minY = 0.0; maxY = 1.0 }
        }
        let safeLx = max(1e-4, maxX - minX)
        let safeLy = max(1e-4, maxY - minY)
        self.xMin = minX
        self.yMin = minY
        self.lx = safeLx
        self.ly = safeLy

        // Orient every triangle CCW in its unwrapped physical coordinates and compute total area.
        let useExplicitCoords = (!useFallback && elemCoords != nil && elemCoords!.count == safeTris.count)
        var orientedTris: [(Int, Int, Int)] = []
        var orientedCoords: [((Double, Double), (Double, Double), (Double, Double))] = []
        orientedTris.reserveCapacity(safeTris.count)
        orientedCoords.reserveCapacity(safeTris.count)
        var rawArea = 0.0
        for (ei, rawT) in safeTris.enumerated() {
            guard rawT.0 >= 0 && rawT.0 < nNodesLoc &&
                  rawT.1 >= 0 && rawT.1 < nNodesLoc &&
                  rawT.2 >= 0 && rawT.2 < nNodesLoc else { continue }
            var t = rawT
            var c = useExplicitCoords
                ? elemCoords![ei]
                : ((safeNodeX[t.0], safeNodeY[t.0]), (safeNodeX[t.1], safeNodeY[t.1]), (safeNodeX[t.2], safeNodeY[t.2]))
            let twiceA = (c.1.0 - c.0.0) * (c.2.1 - c.0.1) - (c.1.1 - c.0.1) * (c.2.0 - c.0.0)
            if twiceA < 0.0 {
                t = (t.0, t.2, t.1)
                c = (c.0, c.2, c.1)
            }
            let triArea = max(1e-18, 0.5 * abs(twiceA))
            orientedTris.append(t)
            orientedCoords.append(c)
            rawArea += triArea
        }
        if orientedTris.isEmpty {
            orientedTris = [(0, 1, 2)]
            orientedCoords = [((0.0, 0.0), (1.0, 0.0), (0.0, 1.0))]
            rawArea = 0.5
        }
        let safeArea = max(1e-12, rawArea)
        let invAreaLoc = 1.0 / safeArea
        self.area = safeArea
        self.invArea = invAreaLoc

        let approxSide = max(1, Int(round(sqrt(0.5 * Double(max(1, orientedTris.count))))))
        self.nx = approxSide
        self.ny = approxSide
        self.nNodeX = approxSide + 1
        self.nNodeY = approxSide + 1
        let hCharLoc = sqrt(2.0 * safeArea / Double(max(1, orientedTris.count)))
        self.hx = hCharLoc
        self.hy = hCharLoc
        self.hChar = hCharLoc

        var fixU1Arr = (!useFallback && fixU1.count == nNodesLoc) ? fixU1 : [Bool](repeating: false, count: nNodesLoc)
        var fixU2Arr = (!useFallback && fixU2.count == nNodesLoc) ? fixU2 : [Bool](repeating: false, count: nNodesLoc)
        let isAnyPeriodic = (self.bcX == .periodic || self.bcY == .periodic)
        let isDoublyPeriodic = (self.bcX == .periodic && self.bcY == .periodic)
        let initCountU1 = fixU1Arr.reduce(0) { $0 + ($1 ? 1 : 0) }
        let initCountU2 = fixU2Arr.reduce(0) { $0 + ($1 ? 1 : 0) }
        self.hasDirichletU = isAnyPeriodic
            ? (initCountU1 >= 1 && initCountU2 >= 1)
            : (initCountU1 >= 1 && initCountU2 >= 1 && (initCountU1 + initCountU2) >= 3)

        if pinRigidModes {
            var countU1 = fixU1Arr.reduce(0) { $0 + ($1 ? 1 : 0) }
            var countU2 = fixU2Arr.reduce(0) { $0 + ($1 ? 1 : 0) }
            var minXNode = 0
            var maxXNode = 0
            for nd in 1..<nNodesLoc {
                if self.nodeX[nd] < self.nodeX[minXNode] || (self.nodeX[nd] == self.nodeX[minXNode] && self.nodeY[nd] < self.nodeY[minXNode]) {
                    minXNode = nd
                }
                if self.nodeX[nd] > self.nodeX[maxXNode] || (self.nodeX[nd] == self.nodeX[maxXNode] && self.nodeY[nd] < self.nodeY[maxXNode]) {
                    maxXNode = nd
                }
            }
            if countU1 == 0 {
                fixU1Arr[minXNode] = true
                countU1 += 1
            }
            if countU2 == 0 {
                fixU2Arr[minXNode] = true
                countU2 += 1
            }
            if !isDoublyPeriodic && !isAnyPeriodic && (countU1 + countU2 < 3) {
                var baseNode = -1
                for nd in 0..<nNodesLoc where fixU1Arr[nd] || fixU2Arr[nd] {
                    baseNode = nd
                    break
                }
                if baseNode < 0 { baseNode = minXNode }
                var farNode = maxXNode
                var bestD2 = -1.0
                for nd in 0..<nNodesLoc where nd != baseNode {
                    let dx = self.nodeX[nd] - self.nodeX[baseNode]
                    let dy = self.nodeY[nd] - self.nodeY[baseNode]
                    let d2 = dx * dx + dy * dy
                    if d2 > bestD2 { bestD2 = d2; farNode = nd }
                }
                let dx = abs(self.nodeX[farNode] - self.nodeX[baseNode])
                let dy = abs(self.nodeY[farNode] - self.nodeY[baseNode])
                if dx >= dy && !fixU2Arr[farNode] {
                    fixU2Arr[farNode] = true
                } else if !fixU1Arr[farNode] {
                    fixU1Arr[farNode] = true
                } else {
                    fixU2Arr[farNode] = true
                }
            }
        }

        self.fixedU1Nodes = fixU1Arr
        self.fixedU2Nodes = fixU2Arr

        var u1Map = [Int](repeating: -1, count: nNodesLoc)
        var u2Map = [Int](repeating: -1, count: nNodesLoc)
        var aMap = [Int](repeating: -1, count: nNodesLoc)
        var u1Sub = [Int](repeating: -1, count: nNodesLoc)
        var u2Sub = [Int](repeating: -1, count: nNodesLoc)
        var uSubToC: [Int] = []
        var aNodeToC = [Int](repeating: -1, count: nNodesLoc)
        var cToANode: [Int] = []
        var nextCoupled = 0
        var nextU = 0
        for nd in 0..<nNodesLoc {
            if !fixU1Arr[nd] {
                u1Map[nd] = nextCoupled
                u1Sub[nd] = nextU
                uSubToC.append(nextCoupled)
                cToANode.append(-1)
                nextCoupled += 1
                nextU += 1
            }
            if !fixU2Arr[nd] {
                u2Map[nd] = nextCoupled
                u2Sub[nd] = nextU
                uSubToC.append(nextCoupled)
                cToANode.append(-1)
                nextCoupled += 1
                nextU += 1
            }
            aMap[nd] = nextCoupled
            aNodeToC[nd] = nextCoupled
            cToANode.append(nd)
            nextCoupled += 1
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

        let nxLoc = self.nodeX
        let nyLoc = self.nodeY
        func nearestNode(_ tx: Double, _ ty: Double) -> Int {
            var best = 0
            var bestD2 = Double.infinity
            for nd in 0..<nNodesLoc {
                let dx = nxLoc[nd] - tx, dy = nyLoc[nd] - ty
                let d2 = dx * dx + dy * dy
                if d2 < bestD2 { bestD2 = d2; best = nd }
            }
            return best
        }
        let yMid = 0.5 * (minY + maxY)
        let xMid = 0.5 * (minX + maxX)
        self.probeLeftNode = nearestNode(minX, yMid)
        self.probeRightNode = nearestNode(maxX, yMid)
        self.probeMidNode = nearestNode(xMid, yMid)
        self.gaussPoints = []
        self.quadIndices = []

        let storedDVX: [Double]?
        let storedDVY: [Double]?
        let storedTriIdx: [Int32]
        let storedDVI: [DisplayVertexInterp2D]?
        let storedDTE: [Int]?
        if let dvx = displayVertexX, let dvy = displayVertexY,
           let dti = displayTriIndices, let dvi = displayVertexInterp,
           let dte = displayTriToElement,
           dvx.count == dvy.count, dvx.count == dvi.count, dti.count == dte.count * 3 {
            storedDVX = dvx
            storedDVY = dvy
            storedTriIdx = dti
            storedDVI = dvi
            storedDTE = dte
            var dTris: [(Int, Int, Int)] = []
            dTris.reserveCapacity(dti.count / 3)
            var i = 0
            while i + 2 < dti.count {
                dTris.append((Int(dti[i]), Int(dti[i + 1]), Int(dti[i + 2])))
                i += 3
            }
            self.boundaryEdges = isDoublyPeriodic ? [] : Self.computeBoundaryEdges(tris: dTris)
        } else {
            storedDVX = nil
            storedDVY = nil
            var tIdx: [Int32] = []
            tIdx.reserveCapacity(orientedTris.count * 3)
            for t in orientedTris {
                tIdx.append(Int32(t.0)); tIdx.append(Int32(t.1)); tIdx.append(Int32(t.2))
            }
            storedTriIdx = tIdx
            storedDVI = nil
            storedDTE = nil
            self.boundaryEdges = isDoublyPeriodic ? [] : Self.computeBoundaryEdges(tris: orientedTris)
        }
        self.p1Storage = P1DisplayStorage(
            triIndices: storedTriIdx,
            displayVertexX: storedDVX,
            displayVertexY: storedDVY,
            displayVertexInterp: storedDVI,
            displayTriToElement: storedDTE,
            elemPhysicalCoords: useExplicitCoords ? orientedCoords : nil
        )

        var conn: [(ex: Int, ey: Int, nodes: (Int, Int, Int, Int))] = []
        conn.reserveCapacity(orientedTris.count)
        for (ei, t) in orientedTris.enumerated() {
            conn.append((ei, 0, (t.0, t.1, t.2, -1)))
        }

        // Exact 3-point degree-2 Dunavant interior quadrature (exact for quadratic mass & reaction matrices).
        let dunavantBary: [(Double, Double, Double)] = [
            (2.0 / 3.0, 1.0 / 6.0, 1.0 / 6.0),
            (1.0 / 6.0, 2.0 / 3.0, 1.0 / 6.0),
            (1.0 / 6.0, 1.0 / 6.0, 2.0 / 3.0)
        ]

        let massStab: Double = (self.hasDirichletU && !isAnyPeriodic) ? 0.0 : 1e-3
        let built = Self.buildSparseOperatorsAndElements(
            nNodes: nNodesLoc, nFree: nextCoupled, nFreeU: nextU, nodesPerElement: 3,
            elemConnectivities: conn, u1Map: u1Map, u2Map: u2Map, aMap: aMap, u1Sub: u1Sub, u2Sub: u2Sub,
            massStab: massStab
        ) { rawIdx, _ in
            let c = orientedCoords[rawIdx]
            let x0 = c.0.0, y0 = c.0.1
            let x1 = c.1.0, y1 = c.1.1
            let x2 = c.2.0, y2 = c.2.1
            let twiceA = max(1e-18, (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0))
            let inv2A = 1.0 / twiceA
            let gx0 = (y1 - y2) * inv2A
            let gx1 = (y2 - y0) * inv2A
            let gx2 = (y0 - y1) * inv2A
            let gy0 = (x2 - x1) * inv2A
            let gy1 = (x0 - x2) * inv2A
            let gy2 = (x1 - x0) * inv2A
            let triW = (0.5 * twiceA) * invAreaLoc
            let gpW = triW / 3.0
            let egp = dunavantBary.map { b in
                QuadQ1GaussPoint(
                    n: (b.0, b.1, b.2, 0.0),
                    dNdx: (gx0, gx1, gx2, 0.0),
                    dNdy: (gy0, gy1, gy2, 0.0),
                    weight: gpW
                )
            }
            let cg = QuadQ1GaussPoint(
                n: (1.0 / 3.0, 1.0 / 3.0, 1.0 / 3.0, 0.0),
                dNdx: (gx0, gx1, gx2, 0.0),
                dNdy: (gy0, gy1, gy2, 0.0),
                weight: triW
            )
            return (egp, cg)
        }

        self.patternCoupled = built.patternCoupled
        self.patternU = built.patternU
        self.patternAlpha = built.patternAlpha
        self.elements = built.elements
        self.LAlpha = built.LAlpha
        self.MAlpha = built.MAlpha
        self.LAlphaCoupled = built.LAlphaCoupled
        self.MAlphaCoupled = built.MAlphaCoupled
        self.MuCoupled = built.MuCoupled
        self.MuSub = built.MuSub
        self.SuuCoupled = built.SuuCoupled
        self.nodalAreaWeights = built.nodalAreaWeights

        if !useFallback, let u1L = liftingU0_1, let u2L = liftingU0_2, u1L.count == nNodesLoc, u2L.count == nNodesLoc {
            self.u0_1 = u1L
            self.u0_2 = u2L
            self.elemGPLiftingStrain = Self.computeLiftingGPBaseStrain(
                elements: built.elements, nodesPerElement: 3, gpPerElement: 3, u0_1: u1L, u0_2: u2L
            )
        } else {
            self.u0_1 = nil
            self.u0_2 = nil
            self.elemGPLiftingStrain = nil
        }

        if !useFallback, let d1 = interfaceDeltaU0_1, let d2 = interfaceDeltaU0_2, d1.count == nNodesLoc, d2.count == nNodesLoc {
            self.interfaceDeltaU0_1 = d1
            self.interfaceDeltaU0_2 = d2
            self.elemGPInterfaceDeltaU0 = Self.computeInterfaceDeltaGP(
                elements: built.elements, nodesPerElement: 3, gpPerElement: 3, du1: d1, du2: d2
            )
        } else {
            self.interfaceDeltaU0_1 = nil
            self.interfaceDeltaU0_2 = nil
            self.elemGPInterfaceDeltaU0 = nil
        }

        self.geometryFingerprint = Self.computeGeometryFingerprint(
            isStructured: false,
            bcX: self.bcX,
            bcY: self.bcY,
            nodeX: self.nodeX,
            nodeY: self.nodeY,
            quadIndices: storedTriIdx,
            boundaryEdges: self.boundaryEdges,
            interfaceDeltaU0_1: self.interfaceDeltaU0_1,
            interfaceDeltaU0_2: self.interfaceDeltaU0_2
        )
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

    /// Extract nodal arrays `(w1, w2, alpha)` directly on unique nodes `0..<nNodes` (for unstructured Q1 snapshots).
    public func extractNodalFields(_ zFree: [Double]) -> (w1: [Double], w2: [Double], alpha: [Double]) {
        var w1Out = [Double](repeating: 0.0, count: nNodes)
        var w2Out = [Double](repeating: 0.0, count: nNodes)
        var aOut = [Double](repeating: 0.0, count: nNodes)
        guard zFree.count >= nFree else { return (w1Out, w2Out, aOut) }
        for nd in 0..<nNodes {
            let d1 = u1DOF[nd]
            let d2 = u2DOF[nd]
            let da = alphaDOF[nd]
            w1Out[nd] = d1 >= 0 ? zFree[d1] : 0.0
            w2Out[nd] = d2 >= 0 ? zFree[d2] : 0.0
            aOut[nd] = da >= 0 ? zFree[da] : 0.0
        }
        return (w1Out, w2Out, aOut)
    }

    /// Exact point-inversion symmetry `(X1, X2) -> (Lx - X1, Ly - X2)` with `(w1, w2, alpha) -> (-w1, -w2, +alpha)`.
    /// Returns `nil` for unstructured meshes, jittered meshes, or when an asymmetric corner rigid-body pin breaks symmetry.
    public func reflect(_ zFree: [Double]) -> [Double]? {
        guard isStructured && !hasPerturbedVertices else { return nil }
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
        guard isStructured && zFree.count == nFree else { return [] }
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
        guard isStructured && v.count == nFree else { return 1 }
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
