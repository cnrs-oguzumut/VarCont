import Foundation
import Accelerate

/// Boundary condition applied on the transverse faces `X2 in {0, Ly}` of the 2D strip `[0, Lx] x [0, Ly]`.
/// Loading faces `X1 in {0, Lx}` always enforce Dirichlet `w = 0` with natural zero-moment `u_{,11} = 0`.
public enum TransverseBC2D: String, CaseIterable, Identifiable, Sendable, Codable {
    case natural = "Natural (Free)"
    case periodic = "Periodic"
    case dirichlet = "Dirichlet (w = 0)"

    public var id: String { rawValue }
}

/// Precomputed 1D quadratic (p = 2) B-spline basis values and derivatives at a single quadrature point.
struct BSpline1DEval: Sendable {
    var n0: Double, n1: Double, n2: Double
    var d0: Double, d1: Double, d2: Double
    var dd0: Double, dd1: Double, dd2: Double
}

/// Precomputed active DOF entry inside a single 2D B-spline element (up to 9 active basis functions).
struct ElementActiveEntry2D: Sendable {
    var localX: Int   // 0, 1, 2
    var localY: Int   // 0, 1, 2
    var dof: Int      // Free DOF index in 0..<nFree
}

/// Precomputed per-element assembly metadata including direct CSC scatter indices for zero-allocation Newton assembly.
struct ElementAssembly2D: Sendable {
    var ex: Int
    var ey: Int
    var xKind: Int // 0 = left, 1 = interior, 2 = right
    var yKind: Int // 0 = left, 1 = interior (or periodic), 2 = right
    var active: [ElementActiveEntry2D]
    /// For upper-triangular local pairs `(a, b)` with `a <= b` in `active`:
    /// index into `SparseSymmetricCSC.values` corresponding to `(min(dofA, dofB), max(dofA, dofB))`.
    var scatterIndices: [Int]
}

/// C^1 Quadratic (p = 2) Tensor-Product B-Spline Mesh on `[0, Lx] x [0, Ly]` for 2D Isogeometric Analysis (IGA).
///
/// - Loading faces `X1 in {0, Lx}`: open-knot clamped B-splines with first/last control columns eliminated
///   (`w(0, y) = w(Lx, y) = 0`, natural moment-free `u_{,11} = 0`), yielding `nx` free control columns.
/// - Transverse faces `X2 in {0, Ly}`:
///   - `.natural`: open-knot B-splines with all `ny + 2` control rows free.
///   - `.dirichlet`: open-knot B-splines with first/last control rows eliminated (`ny` free rows).
///   - `.periodic`: unclamped uniform periodic B-splines with modulo-`ny` control row wrapping (`ny` free rows),
///     giving exact C^1 continuity across `y = 0 == Ly` with zero affine constraints.
///
/// All metric and stiffness matrices (`Sxx`, `Sxy`, `Syy`, `S`, `B`, `M`) are normalized by `1 / (Lx * Ly)`
/// so that on `Lx = 1.0` with `.natural` transverse BCs, every 1D-invariant (`n_y = 0`) branch reproduces
/// VarCont 1D's energy density, stress, folds, and Maxwell points 1:1 for any strip height `Ly`.
public struct BSplineMesh2D: Sendable {
    public static let nGauss1D: Int = 3

    public let nx: Int
    public let ny: Int
    public let lx: Double
    public let ly: Double
    public let hx: Double
    public let hy: Double
    public let area: Double
    public let invArea: Double
    public let transverseBC: TransverseBC2D

    public let nFreeX: Int
    public let nFreeY: Int
    public let nFree: Int

    public let gaussNodes: [Double]   // Mapped to [0, 1]
    public let gaussWeights: [Double] // Sum to 1 on [0, 1]

    /// Precomputed 1D basis evaluations indexed `[kind][gp]` where `kind` is 0=left, 1=interior, 2=right.
    let basisX: [[BSpline1DEval]]
    let basisY: [[BSpline1DEval]]

    /// Per-element active DOFs and pre-indexed CSC scatter targets (length `nx * ny`).
    let elements: [ElementAssembly2D]

    /// Shared immutable upper-triangle CSC sparsity graph.
    public let pattern: SparseSymmetricPattern

    /// Area-normalized precomputed symmetric sparse operators:
    public let Sxx: SparseSymmetricCSC // (1/Area) int N_{a,x} N_{b,x} dA
    public let Sxy: SparseSymmetricCSC // (1/Area) int 0.5*(N_{a,x} N_{b,y} + N_{a,y} N_{b,x}) dA
    public let Syy: SparseSymmetricCSC // (1/Area) int N_{a,y} N_{b,y} dA
    public let S: SparseSymmetricCSC   // H^1_0 metric = Sxx + Syy (strictly SPD for all 3 BCs)
    public let B: SparseSymmetricCSC   // (1/Area) int (N_{a,xx}N_{b,xx} + 2 N_{a,xy}N_{b,xy} + N_{a,yy}N_{b,yy}) dA
    public let M: SparseSymmetricCSC   // (1/Area) int N_a N_b dA (Winkler mass matrix)

    public init(
        nx: Int = 20,
        ny: Int = 14,
        lx: Double = 1.0,
        ly: Double = 0.7,
        transverseBC: TransverseBC2D = .natural
    ) {
        let safeNx = max(3, nx)
        let safeNy = max(3, ny)
        let safeLx = max(1e-4, lx.isFinite ? lx : 1.0)
        let safeLy = max(1e-4, ly.isFinite ? ly : 0.7)

        self.nx = safeNx
        self.ny = safeNy
        self.lx = safeLx
        self.ly = safeLy
        self.hx = safeLx / Double(safeNx)
        self.hy = safeLy / Double(safeNy)
        self.area = safeLx * safeLy
        self.invArea = 1.0 / (safeLx * safeLy)
        self.transverseBC = transverseBC

        self.nFreeX = safeNx
        switch transverseBC {
        case .natural:
            self.nFreeY = safeNy + 2
        case .periodic, .dirichlet:
            self.nFreeY = safeNy
        }
        self.nFree = self.nFreeX * self.nFreeY

        // 3-point Gauss-Legendre mapped from [-1, 1] to [0, 1] (exact up to degree 5 in each direction)
        let gl = AccelerateLA.gaussLegendre(order: Self.nGauss1D)
        let gNodes = gl.nodes.map { 0.5 * ($0 + 1.0) }
        let gWeights = gl.weights.map { 0.5 * $0 }
        self.gaussNodes = gNodes
        self.gaussWeights = gWeights

        // Precompute 1D basis functions for left (0), interior (1), right (2) elements
        self.basisX = (0..<3).map { kind in
            gNodes.map { Self.evalBasis1D(xi: $0, h: safeLx / Double(safeNx), kind: kind) }
        }
        self.basisY = (0..<3).map { kind in
            gNodes.map { Self.evalBasis1D(xi: $0, h: safeLy / Double(safeNy), kind: kind) }
        }

        // First pass: enumerate element active DOFs and collect upper-triangle sparsity graph
        var upperCols = Array(repeating: [Int](), count: self.nFree)
        var rawElems: [(ex: Int, ey: Int, xKind: Int, yKind: Int, active: [ElementActiveEntry2D])] = []
        rawElems.reserveCapacity(safeNx * safeNy)

        let nFreeYLoc = self.nFreeY
        for ex in 0..<safeNx {
            let xKind: Int = (ex == 0) ? 0 : ((ex == safeNx - 1) ? 2 : 1)
            for ey in 0..<safeNy {
                let yKind: Int
                switch transverseBC {
                case .periodic:
                    yKind = 1 // Unclamped uniform cardinal basis on every element
                case .natural, .dirichlet:
                    yKind = (ey == 0) ? 0 : ((ey == safeNy - 1) ? 2 : 1)
                }

                var active: [ElementActiveEntry2D] = []
                active.reserveCapacity(9)
                for lxIdx in 0..<3 {
                    let cpX = ex + lxIdx // in 0...(nx + 1)
                    // Dirichlet w = 0 on X1 = 0 (cpX == 0) and X1 = Lx (cpX == nx + 1)
                    if cpX == 0 || cpX == safeNx + 1 { continue }
                    let ixFree = cpX - 1
                    for lyIdx in 0..<3 {
                        let iyFree: Int
                        switch transverseBC {
                        case .natural:
                            iyFree = ey + lyIdx
                        case .dirichlet:
                            let cpY = ey + lyIdx
                            if cpY == 0 || cpY == safeNy + 1 { continue }
                            iyFree = cpY - 1
                        case .periodic:
                            iyFree = (ey + lyIdx) % safeNy
                        }
                        let dof = ixFree * nFreeYLoc + iyFree
                        active.append(ElementActiveEntry2D(localX: lxIdx, localY: lyIdx, dof: dof))
                    }
                }

                for a in 0..<active.count {
                    let da = active[a].dof
                    for b in a..<active.count {
                        let db = active[b].dof
                        let r = min(da, db)
                        let c = max(da, db)
                        upperCols[c].append(r)
                    }
                }
                rawElems.append((ex, ey, xKind, yKind, active))
            }
        }

        let pat = SparseSymmetricPattern(n: self.nFree, upperColumnRows: upperCols)
        self.pattern = pat

        // Second pass: pre-index CSC scatter offsets per element
        var builtElements: [ElementAssembly2D] = []
        builtElements.reserveCapacity(rawElems.count)
        for item in rawElems {
            let m = item.active.count
            var scatter: [Int] = []
            scatter.reserveCapacity((m * (m + 1)) / 2)
            for a in 0..<m {
                let da = item.active[a].dof
                for b in a..<m {
                    let db = item.active[b].dof
                    let idx = pat.entryIndex(row: da, col: db)!
                    scatter.append(idx)
                }
            }
            builtElements.append(ElementAssembly2D(
                ex: item.ex, ey: item.ey, xKind: item.xKind, yKind: item.yKind,
                active: item.active, scatterIndices: scatter
            ))
        }
        self.elements = builtElements

        // Third pass: assemble area-normalized constant operators Sxx, Sxy, Syy, B, M
        var sxxVals = Array(repeating: 0.0, count: pat.nnz)
        var sxyVals = Array(repeating: 0.0, count: pat.nnz)
        var syyVals = Array(repeating: 0.0, count: pat.nnz)
        var bVals = Array(repeating: 0.0, count: pat.nnz)
        var mVals = Array(repeating: 0.0, count: pat.nnz)

        let elemAreaNorm = (self.hx * self.hy) * self.invArea
        var naArr = [Double](repeating: 0.0, count: 9)
        var nxArr = [Double](repeating: 0.0, count: 9)
        var nyArr = [Double](repeating: 0.0, count: 9)
        var nxxArr = [Double](repeating: 0.0, count: 9)
        var nxyArr = [Double](repeating: 0.0, count: 9)
        var nyyArr = [Double](repeating: 0.0, count: 9)

        for elem in builtElements {
            let m = elem.active.count
            let bxList = self.basisX[elem.xKind]
            let byList = self.basisY[elem.yKind]

            for gxIdx in 0..<Self.nGauss1D {
                let bx = bxList[gxIdx]
                let wx = gWeights[gxIdx]
                for gyIdx in 0..<Self.nGauss1D {
                    let by = byList[gyIdx]
                    let wt = wx * gWeights[gyIdx] * elemAreaNorm

                    for a in 0..<m {
                        let e = elem.active[a]
                        let (vx, dx, ddx) = Self.pick1D(bx, e.localX)
                        let (vy, dy, ddy) = Self.pick1D(by, e.localY)
                        naArr[a] = vx * vy
                        nxArr[a] = dx * vy
                        nyArr[a] = vx * dy
                        nxxArr[a] = ddx * vy
                        nxyArr[a] = dx * dy
                        nyyArr[a] = vx * ddy
                    }

                    var p = 0
                    for a in 0..<m {
                        let na = naArr[a], nxa = nxArr[a], nya = nyArr[a]
                        let nxxa = nxxArr[a], nxya = nxyArr[a], nyya = nyyArr[a]
                        for b in a..<m {
                            let idx = elem.scatterIndices[p]
                            p += 1
                            // If periodic wrapping maps two distinct local basis functions to the same global DOF
                            // (only possible if ny < 3, prevented by safeNy >= 3), off-diagonal a < b contributes once
                            // to the upper triangle when da != db, and twice if da == db. Since safeNy >= 3, da != db for a != b.
                            let nb = naArr[b], nxb = nxArr[b], nyb = nyArr[b]
                            let nxxb = nxxArr[b], nxyb = nxyArr[b], nyyb = nyyArr[b]

                            mVals[idx] += wt * (na * nb)
                            sxxVals[idx] += wt * (nxa * nxb)
                            sxyVals[idx] += wt * 0.5 * (nxa * nyb + nya * nxb)
                            syyVals[idx] += wt * (nya * nyb)
                            bVals[idx] += wt * (nxxa * nxxb + 2.0 * nxya * nxyb + nyya * nyyb)
                        }
                    }
                }
            }
        }

        var sVals = Array(repeating: 0.0, count: pat.nnz)
        for i in 0..<pat.nnz {
            sVals[i] = sxxVals[i] + syyVals[i]
        }

        self.Sxx = SparseSymmetricCSC(pattern: pat, values: sxxVals)
        self.Sxy = SparseSymmetricCSC(pattern: pat, values: sxyVals)
        self.Syy = SparseSymmetricCSC(pattern: pat, values: syyVals)
        self.S = SparseSymmetricCSC(pattern: pat, values: sVals)
        self.B = SparseSymmetricCSC(pattern: pat, values: bVals)
        self.M = SparseSymmetricCSC(pattern: pat, values: mVals)
    }

    // MARK: - 1D C^1 Quadratic B-Spline Basis Evaluation

    /// Exact quadratic (p = 2) B-spline basis values and physical derivatives on an element of width `h`.
    /// `kind`: `0` = left open-knot element, `1` = interior (or periodic cardinal) element, `2` = right open-knot element.
    @inline(__always)
    static func evalBasis1D(xi: Double, h: Double, kind: Int) -> BSpline1DEval {
        let invH = 1.0 / h
        let invH2 = invH * invH
        let om = 1.0 - xi
        switch kind {
        case 0:
            // Left clamped open-knot element: knots {0, 0, 0, h, 2h}
            return BSpline1DEval(
                n0: om * om,
                n1: 2.0 * xi - 1.5 * xi * xi,
                n2: 0.5 * xi * xi,
                d0: -2.0 * om * invH,
                d1: (2.0 - 3.0 * xi) * invH,
                d2: xi * invH,
                dd0: 2.0 * invH2,
                dd1: -3.0 * invH2,
                dd2: 1.0 * invH2
            )
        case 2:
            // Right clamped open-knot element: exact mirror xi -> 1 - xi
            return BSpline1DEval(
                n0: 0.5 * om * om,
                n1: 0.5 + xi - 1.5 * xi * xi,
                n2: xi * xi,
                d0: -om * invH,
                d1: (1.0 - 3.0 * xi) * invH,
                d2: 2.0 * xi * invH,
                dd0: 1.0 * invH2,
                dd1: -3.0 * invH2,
                dd2: 2.0 * invH2
            )
        default:
            // Interior (and uniform periodic) cardinal quadratic B-spline element
            return BSpline1DEval(
                n0: 0.5 * om * om,
                n1: 0.5 + xi - xi * xi,
                n2: 0.5 * xi * xi,
                d0: -om * invH,
                d1: (1.0 - 2.0 * xi) * invH,
                d2: xi * invH,
                dd0: 1.0 * invH2,
                dd1: -2.0 * invH2,
                dd2: 1.0 * invH2
            )
        }
    }

    @inline(__always)
    static func pick1D(_ ev: BSpline1DEval, _ localIdx: Int) -> (Double, Double, Double) {
        switch localIdx {
        case 0: return (ev.n0, ev.d0, ev.dd0)
        case 1: return (ev.n1, ev.d1, ev.dd1)
        default: return (ev.n2, ev.d2, ev.dd2)
        }
    }

    // MARK: - Pointwise Field Evaluation (for 2D Metal Snapshot & Probes)

    /// Evaluate `(w, w_x, w_y)` at any physical coordinate `(x, y)` in `[0, Lx] x [0, Ly]`.
    public func evaluateField(atX x: Double, y: Double, wFree: [Double]) -> (w: Double, wx: Double, wy: Double) {
        let xc = min(lx, max(0.0, x))
        let yc = min(ly, max(0.0, y))

        var ex = Int(floor(xc / hx))
        if ex >= nx { ex = nx - 1 }
        if ex < 0 { ex = 0 }
        let xi = min(1.0, max(0.0, (xc - Double(ex) * hx) / hx))

        var ey = Int(floor(yc / hy))
        if ey >= ny { ey = ny - 1 }
        if ey < 0 { ey = 0 }
        let eta = min(1.0, max(0.0, (yc - Double(ey) * hy) / hy))

        let xKind: Int = (ex == 0) ? 0 : ((ex == nx - 1) ? 2 : 1)
        let yKind: Int = (transverseBC == .periodic) ? 1 : ((ey == 0) ? 0 : ((ey == ny - 1) ? 2 : 1))
        let bx = Self.evalBasis1D(xi: xi, h: hx, kind: xKind)
        let by = Self.evalBasis1D(xi: eta, h: hy, kind: yKind)

        let elem = elements[ex * ny + ey]
        var wVal = 0.0, wxVal = 0.0, wyVal = 0.0
        for e in elem.active {
            let c = wFree[e.dof]
            if c == 0.0 { continue }
            let (vx, dx, _) = Self.pick1D(bx, e.localX)
            let (vy, dy, _) = Self.pick1D(by, e.localY)
            wVal += c * (vx * vy)
            wxVal += c * (dx * vy)
            wyVal += c * (vx * dy)
        }
        return (wVal, wxVal, wyVal)
    }

    // MARK: - Metric & Symmetry Operations

    public func dotS(_ a: [Double], _ b: [Double]) -> Double {
        S.bilinear(a, b)
    }

    public func normS(_ a: [Double]) -> Double {
        sqrt(max(0.0, S.bilinear(a, a)))
    }

    public func normL2(_ wFree: [Double]) -> Double {
        sqrt(max(0.0, M.bilinear(wFree, wFree)))
    }

    public func transverseGradNormL2(_ wFree: [Double]) -> Double {
        sqrt(max(0.0, Syy.bilinear(wFree, wFree)))
    }

    /// Centrosymmetric inversion `w_mirror(X1, X2) = -w(Lx - X1, Ly - X2)`.
    /// Preserves `(g_x, g_y)`, `|nabla^2 w|^2`, and `w^2` identically for all 3 transverse BCs,
    /// arbitrary loading angles `theta`, and arbitrary 2D potentials `f(g_x, g_y)`.
    public func reflectX(_ wFree: [Double]) -> [Double] {
        var out = Array(repeating: 0.0, count: nFree)
        for ix in 0..<nFreeX {
            let ixMirror = nFreeX - 1 - ix
            for iy in 0..<nFreeY {
                let iyMirror: Int
                switch transverseBC {
                case .periodic:
                    iyMirror = (nFreeY + 1 - iy) % nFreeY
                case .natural, .dirichlet:
                    iyMirror = nFreeY - 1 - iy
                }
                out[ixMirror * nFreeY + iyMirror] = -wFree[ix * nFreeY + iy]
            }
        }
        return out
    }

    /// Estimate the dominant longitudinal/combined mode index of an eigenvector `v`
    /// by counting sign changes along the peak-amplitude horizontal slice (plus transverse harmonic indicator).
    public func modeNumberEstimate(_ v: [Double]) -> Int {
        // Sample on a clean grid of (nx+1) x (ny+1) points
        var bestSliceEnergy = -1.0
        var bestCrossingsX = 1
        let sampleNx = max(16, nx * 2)
        let sampleNy = max(8, ny)
        for j in 0...sampleNy {
            let y = ly * Double(j) / Double(sampleNy)
            var vals: [Double] = []
            vals.reserveCapacity(sampleNx + 1)
            var energy = 0.0
            for i in 0...sampleNx {
                let x = lx * Double(i) / Double(sampleNx)
                let ev = evaluateField(atX: x, y: y, wFree: v)
                vals.append(ev.w)
                energy += ev.w * ev.w
            }
            if energy > bestSliceEnergy {
                bestSliceEnergy = energy
                let maxAbs = vals.reduce(0.0) { max($0, abs($1)) }
                let thresh = 0.05 * maxAbs
                var crossings = 0
                var lastSign = 0
                for val in vals {
                    if abs(val) <= thresh { continue }
                    let s = val > 0 ? 1 : -1
                    if lastSign != 0 && s != lastSign { crossings += 1 }
                    lastSign = s
                }
                bestCrossingsX = max(1, crossings + 1)
            }
        }
        return bestCrossingsX
    }

    /// Approximate Goldstone translation generators (finite-difference shift in X, and cyclic shift in Y for periodic BCs).
    public func translationModes(of wFree: [Double]) -> [[Double]] {
        var modes: [[Double]] = []
        // X-shift mode (central difference on interior control columns, preserving zero BCs at ends)
        var gx = Array(repeating: 0.0, count: nFree)
        for ix in 0..<nFreeX {
            for iy in 0..<nFreeY {
                let left = ix > 0 ? wFree[(ix - 1) * nFreeY + iy] : 0.0
                let right = ix + 1 < nFreeX ? wFree[(ix + 1) * nFreeY + iy] : 0.0
                gx[ix * nFreeY + iy] = 0.5 * (right - left) / hx
            }
        }
        modes.append(gx)

        // Exact cyclic Y-shift generator when transverse BCs are periodic
        if transverseBC == .periodic {
            var gy = Array(repeating: 0.0, count: nFree)
            for ix in 0..<nFreeX {
                for iy in 0..<nFreeY {
                    let prev = wFree[ix * nFreeY + ((iy - 1 + nFreeY) % nFreeY)]
                    let next = wFree[ix * nFreeY + ((iy + 1) % nFreeY)]
                    gy[ix * nFreeY + iy] = 0.5 * (next - prev) / hy
                }
            }
            modes.append(gy)
        }
        return modes
    }

    /// Deterministic sign canonicalization: first entry exceeding `1e-3 * max(|v|)` is positive.
    public func canonicalizeSign(_ v: inout [Double]) {
        let maxAbs = v.reduce(0.0) { max($0, abs($1)) }
        let thresh = 1e-3 * maxAbs
        if let firstSig = v.first(where: { abs($0) > thresh }), firstSig < 0.0 {
            for i in 0..<v.count { v[i] = -v[i] }
        }
    }
}
