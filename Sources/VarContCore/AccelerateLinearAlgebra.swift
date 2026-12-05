import Foundation
import Accelerate
import CAccelerateLAPACK

/// Real symmetric upper-banded matrix of size n x n with half-bandwidth `bw` (bw = 3 for 1D C^1 cubic Hermite FEM).
/// Stored in LAPACK column-major upper-banded layout:
///   A(i, j) for max(0, j - bw) <= i <= j is stored at `data[j * (bw + 1) + (bw + i - j)]`.
public struct UpperBandedMatrix: Sendable, Equatable {
    public let n: Int
    public let bw: Int
    public var data: [Double]

    public init(n: Int, bw: Int = 3) {
        self.n = n
        self.bw = bw
        self.data = Array(repeating: 0.0, count: n * (bw + 1))
    }

    @inlinable
    public var ldab: Int { bw + 1 }

    @inlinable
    public subscript(row: Int, col: Int) -> Double {
        get {
            let i = min(row, col)
            let j = max(row, col)
            let d = j - i
            guard d <= bw else { return 0.0 }
            return data[j * (bw + 1) + (bw - d)]
        }
        set {
            let i = min(row, col)
            let j = max(row, col)
            let d = j - i
            precondition(d <= bw, "Bandwidth exceeded: j - i = \(d) > \(bw)")
            data[j * (bw + 1) + (bw - d)] = newValue
        }
    }

    @inlinable
    public mutating func addUpper(row i: Int, col j: Int, value: Double) {
        precondition(i <= j && (j - i) <= bw)
        data[j * (bw + 1) + (bw + i - j)] += value
    }

    @inlinable
    public func diagonal(_ i: Int) -> Double {
        data[i * (bw + 1) + bw]
    }

    public func maxAbsDiagonal() -> Double {
        var m = 0.0
        let stride = bw + 1
        for j in 0..<n {
            let v = abs(data[j * stride + bw])
            if v > m { m = v }
        }
        return m
    }

    public func medianAbsDiagonal(active: [Int]? = nil) -> Double {
        let stride = bw + 1
        var vals: [Double]
        if let active {
            vals = active.map { abs(data[$0 * stride + bw]) }
        } else {
            vals = (0..<n).map { abs(data[$0 * stride + bw]) }
        }
        guard !vals.isEmpty else { return 1.0 }
        vals.sort()
        let mid = vals.count / 2
        if vals.count % 2 == 1 {
            return vals[mid]
        }
        return 0.5 * (vals[mid - 1] + vals[mid])
    }

    /// Symmetric matrix-vector product y = A * x in O(n * bw).
    public func matVec(_ x: [Double]) -> [Double] {
        var y = Array(repeating: 0.0, count: n)
        let stride = bw + 1
        for j in 0..<n {
            let xj = x[j]
            let iStart = max(0, j - bw)
            let colBase = j * stride
            let diag = data[colBase + bw]
            y[j] += diag * xj
            if iStart < j {
                var sumJ = 0.0
                for i in iStart..<j {
                    let aij = data[colBase + (bw + i - j)]
                    y[i] += aij * xj
                    sumJ += aij * x[i]
                }
                y[j] += sumJ
            }
        }
        return y
    }

    /// Quadratic form x^T A y in O(n * bw).
    public func bilinear(_ x: [Double], _ y: [Double]) -> Double {
        var total = 0.0
        let stride = bw + 1
        for j in 0..<n {
            let colBase = j * stride
            total += data[colBase + bw] * x[j] * y[j]
            let iStart = max(0, j - bw)
            if iStart < j {
                let xj = x[j]
                let yj = y[j]
                for i in iStart..<j {
                    let aij = data[colBase + (bw + i - j)]
                    total += aij * (x[i] * yj + xj * y[i])
                }
            }
        }
        return total
    }

    public static func + (lhs: UpperBandedMatrix, rhs: UpperBandedMatrix) -> UpperBandedMatrix {
        precondition(lhs.n == rhs.n && lhs.bw == rhs.bw)
        var out = lhs
        vDSP_vaddD(lhs.data, 1, rhs.data, 1, &out.data, 1, vDSP_Length(lhs.data.count))
        return out
    }
}

/// Linear algebra and root-finding routines powered by Apple Accelerate (LAPACK & SparseSolvers).
public enum AccelerateLA {
    /// Serializes unsymmetric `SparseFactor(SparseFactorizationLUTPP / QR, ...)` calls to prevent
    /// concurrent thread-safety crashes inside macOS `libSparse.dylib`.
    internal static let sparseDirectLULock = NSLock()

    /// Compute the `k` smallest algebraic eigenvalues (and optionally eigenvectors) of symmetric banded `K`.
    /// Never fatally traps on non-finite input or LAPACK convergence failure; returns empty arrays on error.
    public static func smallestEigenpairs(
        _ K: UpperBandedMatrix,
        k: Int,
        computeVectors: Bool = false
    ) -> (values: [Double], vectors: [[Double]]) {
        let n = K.n
        guard n > 0, k > 0, K.data.allSatisfy(\.isFinite) else {
            return ([], [])
        }
        let kUse = min(max(1, k), n)
        var ab = K.data // LAPACK overwrites ab
        var evals = Array(repeating: 0.0, count: n)
        var evecsFlat = computeVectors ? Array(repeating: 0.0, count: n * kUse) : [0.0]
        var mOut: Int32 = 0

        let info = ab.withUnsafeMutableBufferPointer { abPtr in
            evals.withUnsafeMutableBufferPointer { wPtr in
                evecsFlat.withUnsafeMutableBufferPointer { zPtr in
                    vc_dsbevx_upper(
                        Int32(n),
                        Int32(K.bw),
                        abPtr.baseAddress!,
                        Int32(kUse),
                        computeVectors ? 1 : 0,
                        wPtr.baseAddress!,
                        zPtr.baseAddress!,
                        &mOut
                    )
                }
            }
        }
        guard info == 0, mOut > 0 else {
            return ([], [])
        }
        let count = Int(mOut)
        let values = Array(evals.prefix(count))
        var vectors: [[Double]] = []
        if computeVectors {
            vectors.reserveCapacity(count)
            for m in 0..<count {
                let start = m * n
                vectors.append(Array(evecsFlat[start..<(start + n)]))
            }
        }
        return (values, vectors)
    }

    /// Exact Morse index (number of strictly negative eigenvalues < -tol) of symmetric banded `K`.
    /// Uses an adaptive batch query with `dsbevx_` (starts at k=16, doubles only if all k are negative).
    /// Returns `nil` if `K` has non-finite entries or LAPACK fails to converge.
    public static func countNegativeEigenvalues(_ K: UpperBandedMatrix, zeroTol: Double = 1e-13) -> Int? {
        let n = K.n
        guard n > 0 else { return 0 }
        guard K.data.allSatisfy(\.isFinite) else { return nil }
        var k = min(16, n)
        while true {
            let (vals, _) = smallestEigenpairs(K, k: k, computeVectors: false)
            if vals.isEmpty { return nil }
            var negCount = 0
            for v in vals {
                if v < -zeroTol {
                    negCount += 1
                } else {
                    return negCount
                }
            }
            if k >= n {
                return negCount
            }
            k = min(n, k * 2)
        }
    }

    /// Exact smallest generalized eigenvalue kappa_H1 = lambda_min(K, S) via O(n) LAPACK `dsbgvx_`.
    public static func smallestGeneralizedEigenvalue(
        _ K: UpperBandedMatrix,
        metric S: UpperBandedMatrix
    ) -> Double {
        let n = K.n
        guard n > 0, K.n == S.n, K.data.allSatisfy(\.isFinite), S.data.allSatisfy(\.isFinite) else {
            return .nan
        }
        // LAPACK DSBGVX requires KA >= KB; widen K's banded storage if K.bw < S.bw.
        let ka = max(K.bw, S.bw)
        var ab: [Double]
        if K.bw == ka {
            ab = K.data
        } else {
            let srcStride = K.bw + 1
            let dstStride = ka + 1
            ab = Array(repeating: 0.0, count: n * dstStride)
            let pad = ka - K.bw
            for j in 0..<n {
                for r in 0..<srcStride {
                    ab[j * dstStride + pad + r] = K.data[j * srcStride + r]
                }
            }
        }
        var bb = S.data
        var evals = Array(repeating: 0.0, count: n)
        var zDummy = [0.0]
        var mOut: Int32 = 0

        let info = ab.withUnsafeMutableBufferPointer { abPtr in
            bb.withUnsafeMutableBufferPointer { bbPtr in
                evals.withUnsafeMutableBufferPointer { wPtr in
                    zDummy.withUnsafeMutableBufferPointer { zPtr in
                        vc_dsbgvx_upper(
                            Int32(n),
                            Int32(ka),
                            Int32(S.bw),
                            abPtr.baseAddress!,
                            bbPtr.baseAddress!,
                            1,
                            0,
                            wPtr.baseAddress!,
                            zPtr.baseAddress!,
                            &mOut
                        )
                    }
                }
            }
        }
        if info == 0 && mOut >= 1 {
            return evals[0]
        }
        return Double.nan
    }

    /// Normalize and validate an optional active-DOF subset: returns strictly increasing in-bounds indices, or nil on invalid input.
    private static func normalizeActive(_ active: [Int], nFull: Int) -> [Int]? {
        var isSortedUnique = true
        for k in 0..<active.count {
            let v = active[k]
            guard v >= 0 && v < nFull else { return nil }
            if k > 0 && v <= active[k - 1] {
                isSortedUnique = false
            }
        }
        if isSortedUnique { return active }
        let sorted = active.sorted()
        for k in 1..<sorted.count {
            if sorted[k] == sorted[k - 1] { return nil }
        }
        return sorted
    }

    /// Solve symmetric banded linear system K_aa * x_a = rhs_a on active DOFs (O(n) via LAPACK `dgbsv_`).
    public static func solveBanded(
        _ K: UpperBandedMatrix,
        rhs: [Double],
        active: [Int]? = nil
    ) -> [Double]? {
        let nFull = K.n
        guard nFull > 0, rhs.count == nFull, K.data.allSatisfy(\.isFinite), rhs.allSatisfy(\.isFinite) else {
            return nil
        }
        if let activeRaw = active {
            guard let active = normalizeActive(activeRaw, nFull: nFull) else { return nil }
            if active.count < nFull {
                let na = active.count
                guard na > 0 else { return Array(repeating: 0.0, count: nFull) }
                let bw = K.bw
                let ldab = 3 * bw + 1
                var ab = Array(repeating: 0.0, count: ldab * na)
                var b = Array(repeating: 0.0, count: na)
                for jIdx in 0..<na {
                    let jOrig = active[jIdx]
                    b[jIdx] = rhs[jOrig]
                    let iMin = max(0, jIdx - bw)
                    let iMax = min(na - 1, jIdx + bw)
                    for iIdx in iMin...iMax {
                        let iOrig = active[iIdx]
                        if abs(jOrig - iOrig) <= bw {
                            ab[jIdx * ldab + (2 * bw + iIdx - jIdx)] = K[iOrig, jOrig]
                        }
                    }
                }
                let info = ab.withUnsafeMutableBufferPointer { abPtr in
                    b.withUnsafeMutableBufferPointer { bPtr in
                        vc_dgbsv(Int32(na), Int32(bw), Int32(bw), abPtr.baseAddress!, bPtr.baseAddress!)
                    }
                }
                guard info == 0, b.allSatisfy({ $0.isFinite }) else { return nil }
                var full = Array(repeating: 0.0, count: nFull)
                for k in 0..<na { full[active[k]] = b[k] }
                return full
            }
        }

        let bw = K.bw
        let ldab = 3 * bw + 1
        var ab = Array(repeating: 0.0, count: ldab * nFull)
        for j in 0..<nFull {
            let iStart = max(0, j - bw)
            let iEnd = min(nFull - 1, j + bw)
            for i in iStart...iEnd {
                ab[j * ldab + (2 * bw + i - j)] = K[i, j]
            }
        }
        var b = rhs
        let info = ab.withUnsafeMutableBufferPointer { abPtr in
            b.withUnsafeMutableBufferPointer { bPtr in
                vc_dgbsv(Int32(nFull), Int32(bw), Int32(bw), abPtr.baseAddress!, bPtr.baseAddress!)
            }
        }
        guard info == 0, b.allSatisfy({ $0.isFinite }) else { return nil }
        return b
    }

    /// Solve the row-scaled bordered linear system on active DOFs:
    ///   [ K_aa           R_mu_a        ] [ dw_a ]   [ rhs_w_a ]
    ///   [ scale * rw_a^T scale * rowMu ] [ dmu  ] = [ scale * rhsArc ]
    ///
    /// Uses Apple Silicon AMX `dgesv_` for `na <= 260` (and macOS 14 fallback), and
    /// macOS 15.5+ `SparseFactorizationLUTPP` with border ordered last for `na > 260` (O(n), zero dense fill).
    public static func solveBordered(
        K: UpperBandedMatrix,
        Rmu: [Double],
        rowW: [Double],
        rowMu: Double,
        rhsW: [Double],
        rhsArc: Double,
        metricS: UpperBandedMatrix?,
        active: [Int]? = nil
    ) -> (dw: [Double], dmu: Double)? {
        let nFull = K.n
        guard nFull > 0,
              Rmu.count == nFull,
              rowW.count == nFull,
              rhsW.count == nFull,
              (metricS == nil || metricS!.n == nFull),
              K.data.allSatisfy(\.isFinite),
              Rmu.allSatisfy(\.isFinite),
              rowW.allSatisfy(\.isFinite),
              rhsW.allSatisfy(\.isFinite),
              rowMu.isFinite,
              rhsArc.isFinite
        else { return nil }
        let rwFull = metricS != nil ? metricS!.matVec(rowW) : rowW
        guard rwFull.allSatisfy(\.isFinite) else { return nil }

        let act: [Int]
        let useActive: Bool
        if let activeRaw = active {
            guard let normalized = normalizeActive(activeRaw, nFull: nFull) else { return nil }
            if normalized.count < nFull {
                act = normalized
                useActive = true
            } else {
                act = Array(0..<nFull)
                useActive = false
            }
        } else {
            act = Array(0..<nFull)
            useActive = false
        }
        let na = act.count
        guard na > 0 else { return nil }

        let diagMed = K.medianAbsDiagonal(active: useActive ? act : nil)
        let scale = diagMed > 1e-12 ? diagMed : 1.0

        // Fast path for large meshes on macOS 15.5+: O(n) sparse LU with border ordered last
        if #available(macOS 15.5, *), na > 260 {
            if let sol = solveBorderedSparseLUTPP(
                K: K, Rmu: Rmu, rwFull: rwFull, rowMu: rowMu,
                rhsW: rhsW, rhsArc: rhsArc, scale: scale,
                active: act, nFull: nFull
            ) {
                return sol
            }
        }

        // Dense LAPACK dgesv_ (on Apple Silicon AMX, na = 240 takes ~0.08 ms and never fails at folds)
        let m = na + 1
        var A = Array(repeating: 0.0, count: m * m)
        var rhs = Array(repeating: 0.0, count: m)
        let bw = K.bw

        for jIdx in 0..<na {
            let jOrig = act[jIdx]
            let colOff = jIdx * m
            let iMin = max(0, jIdx - bw)
            let iMax = min(na - 1, jIdx + bw)
            for iIdx in iMin...iMax {
                let iOrig = act[iIdx]
                if abs(jOrig - iOrig) <= bw {
                    A[colOff + iIdx] = K[iOrig, jOrig]
                }
            }
            A[colOff + na] = scale * rwFull[jOrig]
            rhs[jIdx] = rhsW[jOrig]
        }
        let lastCol = na * m
        for iIdx in 0..<na {
            A[lastCol + iIdx] = Rmu[act[iIdx]]
        }
        A[lastCol + na] = scale * rowMu
        rhs[na] = scale * rhsArc

        let info = A.withUnsafeMutableBufferPointer { aPtr in
            rhs.withUnsafeMutableBufferPointer { bPtr in
                vc_dgesv(Int32(m), aPtr.baseAddress!, bPtr.baseAddress!)
            }
        }
        guard info == 0, rhs.allSatisfy({ $0.isFinite }) else { return nil }

        var dwFull = Array(repeating: 0.0, count: nFull)
        if useActive {
            for k in 0..<na { dwFull[act[k]] = rhs[k] }
        } else {
            for k in 0..<na { dwFull[k] = rhs[k] }
        }
        return (dwFull, rhs[na])
    }

    @available(macOS 15.5, *)
    private static func solveBorderedSparseLUTPP(
        K: UpperBandedMatrix,
        Rmu: [Double],
        rwFull: [Double],
        rowMu: Double,
        rhsW: [Double],
        rhsArc: Double,
        scale: Double,
        active: [Int],
        nFull: Int
    ) -> (dw: [Double], dmu: Double)? {
        let na = active.count
        let m = na + 1
        let bw = K.bw

        var colStarts: [Int] = []
        colStarts.reserveCapacity(m + 1)
        var rowIndices: [Int32] = []
        rowIndices.reserveCapacity(na * (2 * bw + 2) + m)
        var values: [Double] = []
        values.reserveCapacity(na * (2 * bw + 2) + m)

        colStarts.append(0)
        for jIdx in 0..<na {
            let jOrig = active[jIdx]
            let iMin = max(0, jIdx - bw)
            let iMax = min(na - 1, jIdx + bw)
            for iIdx in iMin...iMax {
                let iOrig = active[iIdx]
                if abs(jOrig - iOrig) <= bw {
                    let v = K[iOrig, jOrig]
                    if v != 0.0 || iIdx == jIdx {
                        rowIndices.append(Int32(iIdx))
                        values.append(v)
                    }
                }
            }
            // Bottom border row
            rowIndices.append(Int32(na))
            values.append(scale * rwFull[jOrig])
            colStarts.append(values.count)
        }
        // Rightmost border column
        for iIdx in 0..<na {
            rowIndices.append(Int32(iIdx))
            values.append(Rmu[active[iIdx]])
        }
        rowIndices.append(Int32(na))
        values.append(scale * rowMu)
        colStarts.append(values.count)

        var rhs = Array(repeating: 0.0, count: m)
        for k in 0..<na { rhs[k] = rhsW[active[k]] }
        rhs[na] = scale * rhsArc
        guard values.allSatisfy(\.isFinite), rhs.allSatisfy(\.isFinite) else { return nil }
        var sol = Array(repeating: 0.0, count: m)

        let ok: Bool = colStarts.withUnsafeMutableBufferPointer { csPtr in
            rowIndices.withUnsafeMutableBufferPointer { riPtr in
                values.withUnsafeMutableBufferPointer { valPtr in
                    rhs.withUnsafeMutableBufferPointer { rhsPtr in
                        sol.withUnsafeMutableBufferPointer { solPtr in
                            var attrs = SparseAttributes_t()
                            attrs.kind = SparseOrdinary
                            let structure = SparseMatrixStructure(
                                rowCount: Int32(m),
                                columnCount: Int32(m),
                                columnStarts: csPtr.baseAddress!,
                                rowIndices: riPtr.baseAddress!,
                                attributes: attrs,
                                blockSize: 1
                            )
                            let mat = SparseMatrix_Double(
                                structure: structure,
                                data: valPtr.baseAddress!
                            )
                            // SparseOrderUser + order == nil preserves natural ordering (border last -> O(n) zero fill!)
                            // Non-nil reportError avoids __builtin_trap() on degenerate user potentials!
                            let sfopts = SparseSymbolicFactorOptions(
                                control: SparseDefaultControl,
                                orderMethod: SparseOrderUser,
                                order: nil,
                                ignoreRowsAndColumns: nil,
                                malloc: malloc,
                                free: free,
                                reportError: { _ in }
                            )

                            let nfopts = SparseNumericFactorOptions(
                                control: SparseDefaultControl,
                                scalingMethod: SparseScalingDefault,
                                scaling: nil,
                                pivotTolerance: 0.01,
                                zeroTolerance: 1e-15
                            )

                            sparseDirectLULock.lock()
                            defer { sparseDirectLULock.unlock() }
                            let factors = SparseFactor(SparseFactorizationLUTPP, mat, sfopts, nfopts)
                            defer { SparseCleanup(factors) }
                            guard factors.status == SparseStatusOK else { return false }

                            let bVec = DenseVector_Double(count: Int32(m), data: rhsPtr.baseAddress!)
                            let xVec = DenseVector_Double(count: Int32(m), data: solPtr.baseAddress!)
                            SparseSolve(factors, bVec, xVec)
                            return true
                        }
                    }
                }
            }
        }

        guard ok, sol.allSatisfy({ $0.isFinite }) else { return nil }
        var dwFull = Array(repeating: 0.0, count: nFull)
        for k in 0..<na { dwFull[active[k]] = sol[k] }
        return (dwFull, sol[na])
    }

    /// Exact Golub-Welsch Gauss-Legendre nodes and weights on [-1, 1] using LAPACK `dstev_`.
    public static func gaussLegendre(order n: Int) -> (nodes: [Double], weights: [Double]) {
        precondition(n >= 1)
        if n == 1 { return ([0.0], [2.0]) }
        var diag = Array(repeating: 0.0, count: n)
        var off = Array(repeating: 0.0, count: n - 1)
        for k in 1..<n {
            let dk = Double(k)
            off[k - 1] = dk / sqrt(4.0 * dk * dk - 1.0)
        }
        var evecs = Array(repeating: 0.0, count: n * n)
        let info = diag.withUnsafeMutableBufferPointer { dPtr in
            off.withUnsafeMutableBufferPointer { ePtr in
                evecs.withUnsafeMutableBufferPointer { zPtr in
                    vc_dstev(Int32(n), dPtr.baseAddress!, ePtr.baseAddress!, zPtr.baseAddress!)
                }
            }
        }
        precondition(info == 0, "LAPACK dstev_ failed with info = \(info)")
        var weights = Array(repeating: 0.0, count: n)
        for j in 0..<n {
            let v0 = evecs[j * n]
            weights[j] = 2.0 * v0 * v0
        }
        return (diag, weights)
    }

    /// Brent's root-finding algorithm (`brentq`) on [a, b] where f(a) * f(b) <= 0.
    public static func brentq(
        _ f: (Double) -> Double,
        a: Double,
        b: Double,
        xtol: Double = 1e-12,
        rtol: Double = 4.0 * Double.ulpOfOne,
        maxIter: Int = 100
    ) -> Double? {
        var xa = a
        var xb = b
        var fa = f(xa)
        var fb = f(xb)
        guard fa.isFinite && fb.isFinite else { return nil }
        if fa == 0.0 { return xa }
        if fb == 0.0 { return xb }
        guard (fa > 0.0 && fb < 0.0) || (fa < 0.0 && fb > 0.0) else { return nil }

        var xc = xa
        var fc = fa
        var d = xb - xa
        var e = d

        for _ in 0..<maxIter {
            if (fb > 0.0 && fc > 0.0) || (fb < 0.0 && fc < 0.0) {
                xc = xa
                fc = fa
                d = xb - xa
                e = d
            }
            if abs(fc) < abs(fb) {
                xa = xb; xb = xc; xc = xa
                fa = fb; fb = fc; fc = fa
            }
            let tol1 = 2.0 * rtol * abs(xb) + 0.5 * xtol
            let xm = 0.5 * (xc - xb)
            if abs(xm) <= tol1 || fb == 0.0 {
                return xb
            }
            if abs(e) >= tol1 && abs(fa) > abs(fb) {
                let s = fb / fa
                var p: Double
                var q: Double
                if xa == xc {
                    p = 2.0 * xm * s
                    q = 1.0 - s
                } else {
                    q = fa / fc
                    let r = fb / fc
                    p = s * (2.0 * xm * q * (q - r) - (xb - xa) * (r - 1.0))
                    q = (q - 1.0) * (r - 1.0) * (s - 1.0)
                }
                if p > 0.0 { q = -q }
                p = abs(p)
                let min1 = 3.0 * xm * q - abs(tol1 * q)
                let min2 = abs(e * q)
                if 2.0 * p < min(min1, min2) {
                    e = d
                    d = p / q
                } else {
                    d = xm
                    e = d
                }
            } else {
                d = xm
                e = d
            }
            xa = xb
            fa = fb
            if abs(d) > tol1 {
                xb += d
            } else {
                xb += (xm >= 0.0 ? tol1 : -tol1)
            }
            fb = f(xb)
            if !fb.isFinite { return nil }
        }
        return xb
    }
}

/// Fast pure-Swift O(n * bw^2) Cholesky factor P = U^T U for symmetric upper-banded SPD matrices
/// (e.g. bw = 1 tridiagonal P1 blocks, bw = 3 cubic Hermite or interleaved 2-DOF P1 blocks).
public struct BandedCholeskyFactor: Sendable {
    public let n: Int
    public let bw: Int
    public let upper: UpperBandedMatrix

    public init(matrix: UpperBandedMatrix, minDiagonalFloor: Double = 1e-12) {
        let n = matrix.n
        let bw = matrix.bw
        self.n = n
        self.bw = bw
        guard n > 0 else {
            self.upper = matrix
            return
        }

        let rawMax = matrix.maxAbsDiagonal()
        let maxDiag = (rawMax.isFinite && rawMax > 1e-12) ? rawMax : 1e-12
        let diagFloor = max(minDiagonalFloor, 1e-14 * maxDiag)
        var u = UpperBandedMatrix(n: n, bw: bw)

        for i in 0..<n {
            var diagSum = matrix[i, i]
            let kStartDiag = max(0, i - bw)
            if kStartDiag < i {
                for k in kStartDiag..<i {
                    let uki = u[k, i]
                    diagSum -= uki * uki
                }
            }
            let uii = sqrt((diagSum.isFinite && diagSum > diagFloor) ? diagSum : diagFloor)
            u[i, i] = uii
            let invUii = 1.0 / uii

            let jEnd = min(n - 1, i + bw)
            if i + 1 <= jEnd {
                for j in (i + 1)...jEnd {
                    var sum = matrix[i, j]
                    let kStart = max(0, j - bw)
                    if kStart < i {
                        for k in kStart..<i {
                            sum -= u[k, i] * u[k, j]
                        }
                    }
                    u[i, j] = (sum.isFinite ? sum : 0.0) * invUii
                }
            }
        }
        self.upper = u
    }

    /// Compute `z = U * x` in O(n * bw).
    public func applyUpper(_ x: [Double]) -> [Double] {
        precondition(x.count == n)
        guard n > 0 else { return [] }
        var z = [Double](repeating: 0.0, count: n)
        for i in 0..<n {
            let jEnd = min(n - 1, i + bw)
            var sum = 0.0
            for j in i...jEnd {
                sum += upper[i, j] * x[j]
            }
            z[i] = sum
        }
        return z
    }

    /// Forward solve `U^T * y = g` (`y = U^(-T) * g`, exact MTM half-inverse gradient transform).
    public func applyHalfInverse(_ g: [Double]) -> [Double] {
        precondition(g.count == n)
        guard n > 0 else { return [] }
        var y = [Double](repeating: 0.0, count: n)
        for j in 0..<n {
            var sum = g[j]
            let kStart = max(0, j - bw)
            if kStart < j {
                for k in kStart..<j {
                    sum -= upper[k, j] * y[k]
                }
            }
            y[j] = sum / upper[j, j]
        }
        return y
    }

    /// Back solve `U * x = z` (`x = U^(-1) * z`, exact adjoint of `applyHalfInverse`).
    public func applyHalfInverseTranspose(_ z: [Double]) -> [Double] {
        precondition(z.count == n)
        guard n > 0 else { return [] }
        var x = [Double](repeating: 0.0, count: n)
        for i in stride(from: n - 1, through: 0, by: -1) {
            var sum = z[i]
            let jEnd = min(n - 1, i + bw)
            if i + 1 <= jEnd {
                for j in (i + 1)...jEnd {
                    sum -= upper[i, j] * x[j]
                }
            }
            x[i] = sum / upper[i, i]
        }
        return x
    }

    /// Exact SPD solve `P * x = b` via `U^T y = b`, `U x = y`.
    public func solve(_ b: [Double]) -> [Double] {
        applyHalfInverseTranspose(applyHalfInverse(b))
    }
}

/// Unified SPD preconditioner block supporting either upper-banded Cholesky (Dirichlet 1D)
/// or Accelerate sparse Cholesky (Periodic 1D).
internal enum SPDBlockFactor: @unchecked Sendable {
    case banded(BandedCholeskyFactor)
    case sparse(SparseCholeskyFactor)

    func solve(_ b: [Double]) -> [Double] {
        switch self {
        case .banded(let f): return f.solve(b)
        case .sparse(let f): return f.solve(b)
        }
    }

    func applyHalfInverse(_ g: [Double]) -> [Double] {
        switch self {
        case .banded(let f): return f.applyHalfInverse(g)
        case .sparse(let f): return f.applyHalfInverse(g)
        }
    }

    func applyHalfInverseTranspose(_ z: [Double]) -> [Double] {
        switch self {
        case .banded(let f): return f.applyHalfInverseTranspose(z)
        case .sparse(let f): return f.applyHalfInverseTranspose(z)
        }
    }
}
