import Foundation

/// 1D C^1 cubic Hermite finite-element mesh on [0, 1] supporting uniform and graded node spacings.
///
/// Each node a = 0 ... Ne carries 2 DOFs:
/// - `2 * a`     : nodal displacement perturbation w_a
/// - `2 * a + 1` : nodal first derivative theta_a = dw/ds|_a
///
/// Homogeneous Dirichlet BCs w(0) = w(1) = 0 eliminate DOFs `0` and `2 * Ne`, leaving
/// `nFree = 2 * Ne` free DOFs (all interior displacements and ALL nodal slopes, including
/// boundary slopes theta_0 and theta_Ne so natural moment-free BCs w''(0) = w''(1) = 0 hold).
public struct HermiteMesh1D: Sendable, Equatable {
    public static let nGauss: Int = 4

    /// 4-point Gauss-Legendre nodes on [0, 1] (exact up to degree 7; exact for degree-6 Winkler mass).
    public static let gaussS: [Double] = [
        0.5 * (1.0 - sqrt(3.0 / 7.0 + 2.0 / 7.0 * sqrt(6.0 / 5.0))),
        0.5 * (1.0 - sqrt(3.0 / 7.0 - 2.0 / 7.0 * sqrt(6.0 / 5.0))),
        0.5 * (1.0 + sqrt(3.0 / 7.0 - 2.0 / 7.0 * sqrt(6.0 / 5.0))),
        0.5 * (1.0 + sqrt(3.0 / 7.0 + 2.0 / 7.0 * sqrt(6.0 / 5.0)))
    ]

    public static let gaussW: [Double] = [
        0.5 * (18.0 - sqrt(30.0)) / 36.0,
        0.5 * (18.0 + sqrt(30.0)) / 36.0,
        0.5 * (18.0 + sqrt(30.0)) / 36.0,
        0.5 * (18.0 - sqrt(30.0)) / 36.0
    ]

    public let nodes: [Double]
    public let ne: Int
    public let he: [Double]
    public let nDof: Int
    public let freeDofs: [Int]
    public let invFree: [Int]
    public let nFree: Int
    public let isSymmetric: Bool

    /// Flattened quadrature coordinate and weight arrays: index `e * 4 + q`.
    public let sGauss: [Double]
    public let wq: [Double]

    /// Flattened shape functions N, B1 = dN/ds, B2 = d^2N/ds^2: index `(e * 4 + q) * 4 + i`.
    public let N: [Double]
    public let B1: [Double]
    public let B2: [Double]

    /// Canonical H^1_0 strain-L^2 inner product S = int_0^1 (w')^2 ds (SPD, half-bandwidth 3).
    public let S: UpperBandedMatrix
    /// L^2 mass matrix M = int_0^1 w^2 ds (SPD, half-bandwidth 3).
    public let M: UpperBandedMatrix

    public static func makeGradedNodes(ne: Int, beta: Double = 0.0, center: Bool = false) -> [Double] {
        precondition(ne >= 2)
        var s = Array(repeating: 0.0, count: ne + 1)
        let invNe = 1.0 / Double(ne)
        if !beta.isFinite || beta <= 0.0 {
            for i in 0...ne { s[i] = Double(i) * invNe }
            s[ne] = 1.0
            return s
        }
        // Clamp extreme grading exponents to prevent IEEE-754 tanh/sinh saturation and collapsed elements.
        let safeBeta = center ? min(beta, 20.0) : min(beta, 12.0)
        if !center {
            let denom = tanh(safeBeta)
            for i in 0...ne {
                let u = 2.0 * Double(i) * invNe - 1.0
                s[i] = 0.5 * (1.0 + tanh(safeBeta * u) / denom)
            }
        } else {
            let denom = sinh(safeBeta)
            for i in 0...ne {
                let u = 2.0 * Double(i) * invNe - 1.0
                s[i] = 0.5 * (1.0 + sinh(safeBeta * u) / denom)
            }
        }
        s[0] = 0.0
        s[ne] = 1.0
        // Guard against any collapsed spacing at extreme ne + beta combinations.
        let strictlyMonotone = (0..<ne).allSatisfy { s[$0 + 1] - s[$0] > 1e-14 }
        if !strictlyMonotone {
            for i in 0...ne { s[i] = Double(i) * invNe }
            s[ne] = 1.0
        }
        return s
    }

    public init(nodes: [Double]) {
        precondition(nodes.count >= 3, "Mesh requires at least 2 elements (3 nodes).")
        let ne = nodes.count - 1
        var he = Array(repeating: 0.0, count: ne)
        for e in 0..<ne {
            let h = nodes[e + 1] - nodes[e]
            precondition(h > 0.0, "Nodes must be strictly increasing.")
            he[e] = h
        }

        let nDof = 2 * (ne + 1)
        var freeDofs: [Int] = []
        freeDofs.reserveCapacity(2 * ne)
        var invFree = Array(repeating: -1, count: nDof)
        for d in 0..<nDof {
            if d != 0 && d != 2 * ne {
                invFree[d] = freeDofs.count
                freeDofs.append(d)
            }
        }
        let nFree = freeDofs.count

        var sym = true
        for a in 0...ne {
            if abs(nodes[a] + nodes[ne - a] - 1.0) > 1e-12 {
                sym = false
                break
            }
        }

        let nQuadTotal = ne * Self.nGauss
        var sGauss = Array(repeating: 0.0, count: nQuadTotal)
        var wq = Array(repeating: 0.0, count: nQuadTotal)
        var N = Array(repeating: 0.0, count: nQuadTotal * 4)
        var B1 = Array(repeating: 0.0, count: nQuadTotal * 4)
        var B2 = Array(repeating: 0.0, count: nQuadTotal * 4)

        for e in 0..<ne {
            let x0 = nodes[e]
            let h = he[e]
            let invH = 1.0 / h
            let invH2 = invH * invH
            for q in 0..<Self.nGauss {
                let eq = e * Self.nGauss + q
                let s = Self.gaussS[q]
                let s2 = s * s
                let s3 = s2 * s
                sGauss[eq] = x0 + h * s
                wq[eq] = h * Self.gaussW[q]

                let base = eq * 4
                N[base + 0] = 1.0 - 3.0 * s2 + 2.0 * s3
                N[base + 1] = h * (s - 2.0 * s2 + s3)
                N[base + 2] = 3.0 * s2 - 2.0 * s3
                N[base + 3] = h * (-s2 + s3)

                B1[base + 0] = (-6.0 * s + 6.0 * s2) * invH
                B1[base + 1] = 1.0 - 4.0 * s + 3.0 * s2
                B1[base + 2] = (6.0 * s - 6.0 * s2) * invH
                B1[base + 3] = -2.0 * s + 3.0 * s2

                B2[base + 0] = (-6.0 + 12.0 * s) * invH2
                B2[base + 1] = (-4.0 + 6.0 * s) * invH
                B2[base + 2] = (6.0 - 12.0 * s) * invH2
                B2[base + 3] = (-2.0 + 6.0 * s) * invH
            }
        }

        self.nodes = nodes
        self.ne = ne
        self.he = he
        self.nDof = nDof
        self.freeDofs = freeDofs
        self.invFree = invFree
        self.nFree = nFree
        self.isSymmetric = sym
        self.sGauss = sGauss
        self.wq = wq
        self.N = N
        self.B1 = B1
        self.B2 = B2

        // Assemble S and M directly into UpperBandedMatrix
        var Smat = UpperBandedMatrix(n: nFree, bw: 3)
        var Mmat = UpperBandedMatrix(n: nFree, bw: 3)
        for e in 0..<ne {
            let f0 = invFree[2 * e]
            let f1 = invFree[2 * e + 1]
            let f2 = invFree[2 * e + 2]
            let f3 = invFree[2 * e + 3]
            let fe = (f0, f1, f2, f3)
            for q in 0..<Self.nGauss {
                let eq = e * Self.nGauss + q
                let w = wq[eq]
                let b = eq * 4
                for i in 0..<4 {
                    let fi = Self.tuple4(fe, i)
                    if fi < 0 { continue }
                    let ni = N[b + i]
                    let b1i = B1[b + i]
                    for j in i..<4 {
                        let fj = Self.tuple4(fe, j)
                        if fj < 0 { continue }
                        let row = min(fi, fj)
                        let col = max(fi, fj)
                        Smat.addUpper(row: row, col: col, value: w * b1i * B1[b + j])
                        Mmat.addUpper(row: row, col: col, value: w * ni * N[b + j])
                    }
                }
            }
        }
        self.S = Smat
        self.M = Mmat
    }

    public init(ne: Int, beta: Double = 0.0, center: Bool = false) {
        self.init(nodes: Self.makeGradedNodes(ne: ne, beta: beta, center: center))
    }

    @inlinable
    internal static func tuple4(_ t: (Int, Int, Int, Int), _ idx: Int) -> Int {
        switch idx {
        case 0: return t.0
        case 1: return t.1
        case 2: return t.2
        default: return t.3
        }
    }

    /// Expand free-DOF vector to full nodal DOF vector (with w(0) = w(1) = 0).
    public func toFull(_ zFree: [Double]) -> [Double] {
        var d = Array(repeating: 0.0, count: nDof)
        for k in 0..<nFree {
            d[freeDofs[k]] = zFree[k]
        }
        return d
    }

    /// Evaluate first derivative w'(sTarget) at any coordinate sTarget in [0, 1] using the exact C^1 Hermite basis.
    public func evalSlope(at sTarget: Double, dFull: [Double]) -> Double {
        let sClamped = min(1.0, max(0.0, sTarget))
        // Binary search for element containing sClamped
        var lo = 0
        var hi = ne - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if nodes[mid + 1] < sClamped {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        let e = lo
        let h = he[e]
        let xi = (sClamped - nodes[e]) / h
        if abs(xi) < 1e-13 { return dFull[2 * e + 1] }
        if abs(xi - 1.0) < 1e-13 { return dFull[2 * (e + 1) + 1] }
        let xi2 = xi * xi
        let b10 = (-6.0 * xi + 6.0 * xi2) / h
        let b11 = 1.0 - 4.0 * xi + 3.0 * xi2
        let b12 = (6.0 * xi - 6.0 * xi2) / h
        let b13 = -2.0 * xi + 3.0 * xi2
        return dFull[2 * e] * b10 + dFull[2 * e + 1] * b11 + dFull[2 * e + 2] * b12 + dFull[2 * e + 3] * b13
    }

    /// Free-DOF index of midpoint displacement w(0.5) (for pinning interior Goldstone modes on symmetric even meshes).
    public var midpointDisplacementFreeDOF: Int? {
        guard ne % 2 == 0, abs(nodes[ne / 2] - 0.5) < 1e-12 else { return nil }
        let fullIdx = 2 * (ne / 2)
        let f = invFree[fullIdx]
        return f >= 0 ? f : nil
    }

    /// Free-DOF indices of boundary slopes theta_0 = w'(0) and theta_Ne = w'(1).
    public var boundarySlope0FreeDOF: Int { invFree[1] }
    public var boundarySlopeNFreeDOF: Int { invFree[2 * ne + 1] }

    /// Mesh-independent H^1_0 (strain L^2) inner product: int_0^1 w1'(s) w2'(s) ds.
    public func dotS(_ a: [Double], _ b: [Double]) -> Double {
        S.bilinear(a, b)
    }

    /// Mesh-independent H^1_0 (strain L^2) norm: sqrt(int_0^1 (w'(s))^2 ds).
    public func normS(_ a: [Double]) -> Double {
        sqrt(max(0.0, S.bilinear(a, a)))
    }

    /// L^2 displacement norm: sqrt(int_0^1 w(s)^2 ds).
    public func normL2(_ a: [Double]) -> Double {
        sqrt(max(0.0, M.bilinear(a, a)))
    }

    /// Exact spatial reflection s -> 1 - s on symmetric meshes:
    ///   w_tilde(s) = -w(1 - s)  =>  nodal values flip sign, nodal slopes KEEP sign!
    public func reflect(_ zFree: [Double]) -> [Double]? {
        guard isSymmetric else { return nil }
        let d = toFull(zFree)
        var out = Array(repeating: 0.0, count: nFree)
        for a in 0...ne {
            let mirrorA = ne - a
            let fVal = invFree[2 * a]
            if fVal >= 0 {
                out[fVal] = -d[2 * mirrorA]
            }
            let fSlope = invFree[2 * a + 1]
            if fSlope >= 0 {
                out[fSlope] = d[2 * mirrorA + 1]
            }
        }
        return out
    }

    /// Exact zero-Dirichlet generator of spatial translation for an interior localized profile:
    ///   delta_w(s) = w'(s) - ((1 - s) w'(0) + s w'(1)),
    ///   delta_w'(s) = w''(s) - (w'(1) - w'(0)).
    /// Used to identify Goldstone translation modes on translation-invariant models.
    public func translationMode(of zFree: [Double]) -> [Double] {
        let d = toFull(zFree)
        let w1Left = d[1]
        let w1Right = d[2 * ne + 1]
        let linSlope = w1Right - w1Left

        // Estimate nodal curvature w''(s_a) via second-order central differences of nodal slopes w'(s_a)
        var w2 = Array(repeating: 0.0, count: ne + 1)
        w2[0] = (d[3] - d[1]) / he[0]
        w2[ne] = (d[2 * ne + 1] - d[2 * (ne - 1) + 1]) / he[ne - 1]
        for a in 1..<ne {
            w2[a] = (d[2 * (a + 1) + 1] - d[2 * (a - 1) + 1]) / (nodes[a + 1] - nodes[a - 1])
        }

        var out = Array(repeating: 0.0, count: nFree)
        for a in 0...ne {
            let s = nodes[a]
            let fVal = invFree[2 * a]
            if fVal >= 0 {
                out[fVal] = d[2 * a + 1] - ((1.0 - s) * w1Left + s * w1Right)
            }
            let fSlope = invFree[2 * a + 1]
            if fSlope >= 0 {
                out[fSlope] = w2[a] - linSlope
            }
        }
        return out
    }

    /// Estimate harmonic mode number n from sign changes of nodal slopes w'(s) ~ cos(n*pi*s).
    public func modeNumberEstimate(_ zFree: [Double]) -> Int {
        let d = toFull(zFree)
        var maxSlope = 0.0
        for a in 0...ne {
            let s = abs(d[2 * a + 1])
            if s > maxSlope { maxSlope = s }
        }
        let thresh = 1e-10 * maxSlope
        if thresh <= 0.0 { return 0 }
        var prevSign = 0
        var changes = 0
        for a in 0...ne {
            let v = d[2 * a + 1]
            if abs(v) <= thresh { continue }
            let sgn = v > 0.0 ? 1 : -1
            if prevSign != 0 && sgn != prevSign {
                changes += 1
            }
            prevSign = sgn
        }
        return changes
    }

    /// Assemble symmetric element contributions `c0 * N*N^T + c1 * B1*B1^T + c2 * B2*B2^T`
    /// evaluated at each Gauss point directly into an UpperBandedMatrix.
    public func assembleBandedStiffness(
        c0: [Double]? = nil,
        c1: [Double]? = nil,
        c2: [Double]? = nil
    ) -> UpperBandedMatrix {
        var K = UpperBandedMatrix(n: nFree, bw: 3)
        for e in 0..<ne {
            let fe = (invFree[2 * e], invFree[2 * e + 1], invFree[2 * e + 2], invFree[2 * e + 3])
            for q in 0..<Self.nGauss {
                let eq = e * Self.nGauss + q
                let w = wq[eq]
                let w0 = c0 != nil ? c0![eq] * w : 0.0
                let w1 = c1 != nil ? c1![eq] * w : 0.0
                let w2 = c2 != nil ? c2![eq] * w : 0.0
                let b = eq * 4
                for i in 0..<4 {
                    let fi = Self.tuple4(fe, i)
                    if fi < 0 { continue }
                    let ni = N[b + i]
                    let b1i = B1[b + i]
                    let b2i = B2[b + i]
                    for j in i..<4 {
                        let fj = Self.tuple4(fe, j)
                        if fj < 0 { continue }
                        let val = w0 * ni * N[b + j] + w1 * b1i * B1[b + j] + w2 * b2i * B2[b + j]
                        K.addUpper(row: min(fi, fj), col: max(fi, fj), value: val)
                    }
                }
            }
        }
        return K
    }
}
