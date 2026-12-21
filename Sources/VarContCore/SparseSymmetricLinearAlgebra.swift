import Foundation
import Accelerate
import CAccelerateLAPACK
import Dispatch

// MARK: - Cached Symbolic Factorization Holder

/// Thread-safe reference holder owning an immutable upper-triangle CSC sparsity graph
/// and lazily caching its Apple Accelerate `SparseOpaqueSymbolicFactorization` (LDLTTPP).
public final class SparseSymbolicCache: @unchecked Sendable {
    public let n: Int
    public let colStarts: [Int]
    public let rowIndices: [Int32]
    private let lock = NSLock()
    private var symbolic: SparseOpaqueSymbolicFactorization? = nil
    private var didAttempt: Bool = false
    private var symbolicChol: SparseOpaqueSymbolicFactorization? = nil
    private var didAttemptChol: Bool = false

    public init(n: Int, colStarts: [Int], rowIndices: [Int32]) {
        self.n = n
        self.colStarts = colStarts
        self.rowIndices = rowIndices
    }

    deinit {
        if let sym = symbolic {
            SparseCleanup(sym)
        }
        if let symC = symbolicChol {
            SparseCleanup(symC)
        }
    }

    /// Invokes `body` with a cached symbolic factorization for `SparseFactorizationLDLTTPP`,
    /// holding `lock` across `body` so concurrent tasks sharing a pattern cannot race on the C symbolic handle.
    func withSymbolicLDLTTPP<R>(_ body: (SparseOpaqueSymbolicFactorization) -> R) -> R? {
        lock.lock()
        defer { lock.unlock() }
        if !didAttempt {
            didAttempt = true
            if n > 0 && colStarts.count == n + 1 && !rowIndices.isEmpty {
                var cs = colStarts
                var ri = rowIndices
                let built: SparseOpaqueSymbolicFactorization = cs.withUnsafeMutableBufferPointer { csPtr in
                    ri.withUnsafeMutableBufferPointer { riPtr in
                        var attrs = SparseAttributes_t()
                        attrs.kind = SparseSymmetric
                        attrs.triangle = SparseUpperTriangle
                        let structure = SparseMatrixStructure(
                            rowCount: Int32(n),
                            columnCount: Int32(n),
                            columnStarts: csPtr.baseAddress!,
                            rowIndices: riPtr.baseAddress!,
                            attributes: attrs,
                            blockSize: 1
                        )
                        let sfopts = SparseSymbolicFactorOptions(
                            control: SparseDefaultControl,
                            orderMethod: SparseOrderAMD,
                            order: nil,
                            ignoreRowsAndColumns: nil,
                            malloc: malloc,
                            free: free,
                            reportError: { _ in }
                        )
                        return SparseFactor(SparseFactorizationLDLTTPP, structure, sfopts)
                    }
                }
                if built.status == SparseStatusOK {
                    symbolic = built
                } else {
                    SparseCleanup(built)
                }
            }
        }
        guard let sym = symbolic else { return nil }
        return withExtendedLifetime(self) {
            body(sym)
        }
    }

    /// Invokes `body` with a cached symbolic factorization for `SparseFactorizationCholesky` (SPD, AMD ordering).
    func withSymbolicCholesky<R>(_ body: (SparseOpaqueSymbolicFactorization) -> R) -> R? {
        lock.lock()
        defer { lock.unlock() }
        if !didAttemptChol {
            didAttemptChol = true
            if n > 0 && colStarts.count == n + 1 && !rowIndices.isEmpty {
                var cs = colStarts
                var ri = rowIndices
                let built: SparseOpaqueSymbolicFactorization = cs.withUnsafeMutableBufferPointer { csPtr in
                    ri.withUnsafeMutableBufferPointer { riPtr in
                        var attrs = SparseAttributes_t()
                        attrs.kind = SparseSymmetric
                        attrs.triangle = SparseUpperTriangle
                        let structure = SparseMatrixStructure(
                            rowCount: Int32(n),
                            columnCount: Int32(n),
                            columnStarts: csPtr.baseAddress!,
                            rowIndices: riPtr.baseAddress!,
                            attributes: attrs,
                            blockSize: 1
                        )
                        let sfopts = SparseSymbolicFactorOptions(
                            control: SparseDefaultControl,
                            orderMethod: SparseOrderAMD,
                            order: nil,
                            ignoreRowsAndColumns: nil,
                            malloc: malloc,
                            free: free,
                            reportError: { _ in }
                        )
                        return SparseFactor(SparseFactorizationCholesky, structure, sfopts)
                    }
                }
                if built.status == SparseStatusOK {
                    symbolicChol = built
                } else {
                    SparseCleanup(built)
                }
            }
        }
        guard let sym = symbolicChol else { return nil }
        return withExtendedLifetime(self) {
            body(sym)
        }
    }
}

/// Persistent SPD Cholesky factor (`P = L L^T`) backed by Apple Accelerate `SparseFactorizationCholesky`.
/// Factor once and apply `P^(-1) q` in O(nnz(L)) across thousands of preconditioned L-BFGS iterations.
public final class SparseCholeskyFactor: @unchecked Sendable {
    public let n: Int
    private let cache: SparseSymbolicCache
    private let lock = NSLock()
    private var numeric: SparseOpaqueFactorization_Double
    private var subPLPS: SparseOpaqueSubfactor_Double
    private var subPLPST: SparseOpaqueSubfactor_Double
    private let fallbackInvDiag: [Double]
    private let fallbackInvSqrtDiag: [Double]
    private var validNumeric: Bool
    private var validSubfactor: Bool
    private let solveWorkspace: UnsafeMutableRawPointer?

    /// Factor SPD sparse matrix `A`. If `A` is near-semidefinite, automatically retries with tiny diagonal regularization;
    /// falls back cleanly to Jacobi diagonal inverse if Cholesky still fails (never crashes).
    public init(matrix: SparseSymmetricCSC) {
        self.n = matrix.n
        self.cache = matrix.pattern.symbolicCache
        var invD = [Double](repeating: 1.0, count: matrix.n)
        var invSqrtD = [Double](repeating: 1.0, count: matrix.n)
        var maxDiag = 1e-12
        for j in 0..<matrix.n {
            let d = matrix.diagonal(j)
            if d.isFinite && d > maxDiag { maxDiag = d }
        }
        for j in 0..<matrix.n {
            let d = matrix.diagonal(j)
            let inv = (d.isFinite && d > 1e-14 * maxDiag) ? (1.0 / d) : (1.0 / max(1e-12, maxDiag))
            invD[j] = inv
            invSqrtD[j] = sqrt(max(0.0, inv))
        }
        self.fallbackInvDiag = invD
        self.fallbackInvSqrtDiag = invSqrtD

        func attemptFactor(_ values: [Double]) -> SparseOpaqueFactorization_Double? {
            var cs = matrix.pattern.colStarts
            var ri = matrix.pattern.rowIndices
            var vals = values
            return matrix.pattern.symbolicCache.withSymbolicCholesky { sym -> SparseOpaqueFactorization_Double? in
                cs.withUnsafeMutableBufferPointer { csPtr in
                    ri.withUnsafeMutableBufferPointer { riPtr in
                        vals.withUnsafeMutableBufferPointer { valPtr in
                            var attrs = SparseAttributes_t()
                            attrs.kind = SparseSymmetric
                            attrs.triangle = SparseUpperTriangle
                            let structure = SparseMatrixStructure(
                                rowCount: Int32(matrix.n),
                                columnCount: Int32(matrix.n),
                                columnStarts: csPtr.baseAddress!,
                                rowIndices: riPtr.baseAddress!,
                                attributes: attrs,
                                blockSize: 1
                            )
                            let mat = SparseMatrix_Double(structure: structure, data: valPtr.baseAddress!)
                            let nfopts = SparseNumericFactorOptions(
                                control: SparseDefaultControl,
                                scalingMethod: SparseScalingDefault,
                                scaling: nil,
                                pivotTolerance: 0.0,
                                zeroTolerance: min(1e-15, 1e-14 * maxDiag)
                            )
                            let f = SparseFactor(sym, mat, nfopts)
                            if f.status == SparseStatusOK {
                                return f
                            }
                            SparseCleanup(f)
                            return nil
                        }
                    }
                }
            } ?? nil
        }

        if let f0 = attemptFactor(matrix.values) {
            self.numeric = f0
            self.validNumeric = true
        } else {
            // Retry with mild diagonal regularization for nearly singular cracked meshes
            var shifted = matrix.values
            let reg = 1e-8 * maxDiag
            for j in 0..<matrix.n {
                shifted[matrix.pattern.diagOffsets[j]] += reg
            }
            if let f1 = attemptFactor(shifted) {
                self.numeric = f1
                self.validNumeric = true
            } else {
                // Keep a dummy unallocated handle and mark invalid so solve() uses fallbackInvDiag safely
                self.numeric = SparseOpaqueFactorization_Double()
                self.validNumeric = false
            }
        }

        if self.validNumeric {
            let sub = SparseCreateSubfactor(SparseSubfactorPLPS, self.numeric)
            if sub.contents != SparseSubfactorInvalid {
                self.subPLPS = sub
                self.subPLPST = SparseGetTranspose(sub)
                self.validSubfactor = true
            } else {
                SparseCleanup(sub)
                self.subPLPS = SparseOpaqueSubfactor_Double()
                self.subPLPST = SparseOpaqueSubfactor_Double()
                self.validSubfactor = false
            }
        } else {
            self.subPLPS = SparseOpaqueSubfactor_Double()
            self.subPLPST = SparseOpaqueSubfactor_Double()
            self.validSubfactor = false
        }

        if self.validNumeric || self.validSubfactor {
            let wsNum = self.validNumeric
                ? (Int(self.numeric.solveWorkspaceRequiredStatic) + Int(self.numeric.solveWorkspaceRequiredPerRHS))
                : 0
            let wsSub1 = self.validSubfactor
                ? (Int(self.subPLPS.workspaceRequiredStatic) + Int(self.subPLPS.workspaceRequiredPerRHS))
                : 0
            let wsSub2 = self.validSubfactor
                ? (Int(self.subPLPST.workspaceRequiredStatic) + Int(self.subPLPST.workspaceRequiredPerRHS))
                : 0
            let maxWs = max(wsNum, max(wsSub1, wsSub2))
            self.solveWorkspace = UnsafeMutableRawPointer.allocate(byteCount: max(16, maxWs), alignment: 16)
        } else {
            self.solveWorkspace = nil
        }
    }

    deinit {
        solveWorkspace?.deallocate()
        if validSubfactor {
            SparseCleanup(subPLPST)
            SparseCleanup(subPLPS)
        }
        if validNumeric {
            SparseCleanup(numeric)
        }
    }

    public var isCholeskyActive: Bool { validNumeric }

    /// Solve `A * x = rhs` using the cached Cholesky factor (or diagonal Jacobi fallback).
    public func solve(_ rhs: [Double]) -> [Double] {
        precondition(rhs.count == n)
        guard n > 0 else { return [] }
        if !validNumeric {
            var out = [Double](repeating: 0.0, count: n)
            for i in 0..<n { out[i] = fallbackInvDiag[i] * rhs[i] }
            return out
        }
        var x = rhs
        lock.lock()
        defer { lock.unlock() }
        withExtendedLifetime(cache) {
            x.withUnsafeMutableBufferPointer { xPtr in
                let xVec = DenseVector_Double(count: Int32(n), data: xPtr.baseAddress!)
                if let ws = solveWorkspace {
                    SparseSolve(numeric, xVec, ws)
                } else {
                    SparseSolve(numeric, xVec)
                }
            }
        }
        if x.allSatisfy(\.isFinite) {
            return x
        }
        for i in 0..<n { x[i] = fallbackInvDiag[i] * rhs[i] }
        return x
    }

    /// MTM Cholesky half-factor gradient transform `g_z = M^(-1) g_x` where `M = P L P^T` (`A = M M^T`).
    public func applyHalfInverse(_ g: [Double]) -> [Double] {
        precondition(g.count == n)
        guard n > 0 else { return [] }
        if !validSubfactor {
            var out = [Double](repeating: 0.0, count: n)
            for i in 0..<n { out[i] = fallbackInvSqrtDiag[i] * g[i] }
            return out
        }
        var x = g
        lock.lock()
        defer { lock.unlock() }
        withExtendedLifetime(cache) {
            x.withUnsafeMutableBufferPointer { xPtr in
                let xVec = DenseVector_Double(count: Int32(n), data: xPtr.baseAddress!)
                if let ws = solveWorkspace {
                    SparseSolve(subPLPS, xVec, ws)
                } else {
                    SparseSolve(subPLPS, xVec)
                }
            }
        }
        if x.allSatisfy(\.isFinite) { return x }
        for i in 0..<n { x[i] = fallbackInvSqrtDiag[i] * g[i] }
        return x
    }

    /// MTM Cholesky half-factor displacement transform `dx = M^(-T) z` (exact adjoint of `applyHalfInverse`,
    /// satisfying `applyHalfInverseTranspose(applyHalfInverse(b)) == A^(-1) b`).
    public func applyHalfInverseTranspose(_ z: [Double]) -> [Double] {
        precondition(z.count == n)
        guard n > 0 else { return [] }
        if !validSubfactor {
            var out = [Double](repeating: 0.0, count: n)
            for i in 0..<n { out[i] = fallbackInvSqrtDiag[i] * z[i] }
            return out
        }
        var x = z
        lock.lock()
        defer { lock.unlock() }
        withExtendedLifetime(cache) {
            x.withUnsafeMutableBufferPointer { xPtr in
                let xVec = DenseVector_Double(count: Int32(n), data: xPtr.baseAddress!)
                if let ws = solveWorkspace {
                    SparseSolve(subPLPST, xVec, ws)
                } else {
                    SparseSolve(subPLPST, xVec)
                }
            }
        }
        if x.allSatisfy(\.isFinite) { return x }
        for i in 0..<n { x[i] = fallbackInvSqrtDiag[i] * z[i] }
        return x
    }
}

/// Thread-safe reusable scratch pool for zero-allocation parallel FEM gradient evaluation.
internal final class GradientScratchPool: @unchecked Sendable {
    private let lock = NSLock()
    private var freeBuffers: [[Double]] = []

    private func checkout(minCount: Int) -> [Double] {
        lock.lock()
        var buf = freeBuffers.popLast() ?? []
        lock.unlock()
        if buf.count < minCount {
            buf = [Double](repeating: 0.0, count: minCount)
        }
        return buf
    }

    private func checkin(_ buf: [Double]) {
        lock.lock()
        if freeBuffers.count < 4 {
            freeBuffers.append(buf)
        }
        lock.unlock()
    }

    func withScratch<R>(count minCount: Int, _ body: (UnsafeMutablePointer<Double>) -> R) -> R {
        guard minCount > 0 else {
            var dummy = 0.0
            return withUnsafeMutablePointer(to: &dummy) { body($0) }
        }
        var buf = checkout(minCount: minCount)
        defer { checkin(buf) }
        return buf.withUnsafeMutableBufferPointer { ptr in
            body(ptr.baseAddress!)
        }
    }
}

/// Parallel vectorized accumulation of `nChunks` per-worker slices (each of length `stride`)
/// into `dst[offset ..< offset + stride]`.
internal func parallelReduceChunks(
    scratch: UnsafePointer<Double>,
    nChunks: Int,
    stride: Int,
    into dst: inout [Double],
    offset: Int = 0
) {
    guard stride > 0, nChunks > 0 else { return }
    precondition(offset >= 0 && offset + stride <= dst.count, "parallelReduceChunks out-of-bounds destination slice")
    nonisolated(unsafe) let srcBase = scratch
    dst.withUnsafeMutableBufferPointer { dstBuf in
        guard let dstBase = dstBuf.baseAddress else { return }
        let outBase = dstBase + offset
        let nWorkers = (stride >= 4096 && nChunks > 1) ? min(nChunks, max(2, stride / 2048)) : 1
        nonisolated(unsafe) let dstOut = outBase
        let reduceRange: @Sendable (Int, Int) -> Void = { lo, hi in
            let len = vDSP_Length(hi - lo)
            let dPtr = dstOut + lo
            for c in 0..<nChunks {
                vDSP_vaddD(dPtr, 1, srcBase + c * stride + lo, 1, dPtr, 1, len)
            }
        }
        if nWorkers == 1 {
            reduceRange(0, stride)
        } else {
            let block = (stride + nWorkers - 1) / nWorkers
            DispatchQueue.concurrentPerform(iterations: nWorkers) { w in
                let lo = w * block
                let hi = min(stride, lo + block)
                if lo < hi { reduceRange(lo, hi) }
            }
        }
    }
}

// MARK: - Sparse Symmetric Upper-Triangle CSC Matrix

/// Immutable upper-triangle CSC sparsity pattern (`row <= col`, sorted ascending per column,
/// with every diagonal entry `(j, j)` explicitly present at `diagOffsets[j]`).
public struct SparseSymmetricPattern: Sendable, Equatable {
    public let n: Int
    public let colStarts: [Int]
    public let rowIndices: [Int32]
    public let diagOffsets: [Int]
    let symbolicCache: SparseSymbolicCache

    public var nnz: Int { rowIndices.count }

    public static func == (lhs: SparseSymmetricPattern, rhs: SparseSymmetricPattern) -> Bool {
        lhs.n == rhs.n && lhs.colStarts == rhs.colStarts && lhs.rowIndices == rhs.rowIndices
    }

    /// Build a canonical upper-triangle CSC pattern from column-wise row sets (diagonal entries always included).
    public init(n: Int, upperColumnRows: [[Int]]) {
        precondition(n >= 0 && upperColumnRows.count == n)
        self.n = n
        var cs: [Int] = []
        cs.reserveCapacity(n + 1)
        var ri: [Int32] = []
        var diags = Array(repeating: 0, count: n)

        cs.append(0)
        for j in 0..<n {
            var rows = upperColumnRows[j]
            rows.append(j) // Ensure diagonal is always present
            rows.sort()
            var prev = -1
            for r in rows {
                guard r >= 0 && r <= j else { continue }
                if r != prev {
                    if r == j {
                        diags[j] = ri.count
                    }
                    ri.append(Int32(r))
                    prev = r
                }
            }
            cs.append(ri.count)
        }
        self.colStarts = cs
        self.rowIndices = ri
        self.diagOffsets = diags
        self.symbolicCache = SparseSymbolicCache(n: n, colStarts: cs, rowIndices: ri)
    }

    init(n: Int, colStarts: [Int], rowIndices: [Int32], diagOffsets: [Int]) {
        self.n = n
        self.colStarts = colStarts
        self.rowIndices = rowIndices
        self.diagOffsets = diagOffsets
        self.symbolicCache = SparseSymbolicCache(n: n, colStarts: colStarts, rowIndices: rowIndices)
    }

    /// Binary search for entry `(min(row, col), max(row, col))` in the upper-triangle CSC pattern.
    @inlinable
    public func entryIndex(row: Int, col: Int) -> Int? {
        let i = Int32(min(row, col))
        let j = max(row, col)
        guard j >= 0 && j < n else { return nil }
        var lo = colStarts[j]
        var hi = colStarts[j + 1] - 1
        while lo <= hi {
            let mid = (lo + hi) >> 1
            let r = rowIndices[mid]
            if r == i { return mid }
            if r < i { lo = mid + 1 } else { hi = mid - 1 }
        }
        return nil
    }
}

/// Real symmetric sparse matrix stored in upper-triangle CSC format matching `SparseSymmetricPattern`.
public struct SparseSymmetricCSC: Sendable, Equatable {
    public let pattern: SparseSymmetricPattern
    public var values: [Double]

    public var n: Int { pattern.n }

    public init(pattern: SparseSymmetricPattern, values: [Double]? = nil) {
        self.pattern = pattern
        if let values {
            precondition(values.count == pattern.nnz)
            self.values = values
        } else {
            self.values = Array(repeating: 0.0, count: pattern.nnz)
        }
    }

    @inlinable
    public subscript(row: Int, col: Int) -> Double {
        get {
            guard let idx = pattern.entryIndex(row: row, col: col) else { return 0.0 }
            return values[idx]
        }
        set {
            guard let idx = pattern.entryIndex(row: row, col: col) else {
                preconditionFailure("Entry (\(row), \(col)) not present in SparseSymmetricPattern")
            }
            values[idx] = newValue
        }
    }

    @inlinable
    public mutating func add(_ row: Int, _ col: Int, _ delta: Double) {
        guard let idx = pattern.entryIndex(row: row, col: col) else {
            preconditionFailure("Entry (\(row), \(col)) not present in SparseSymmetricPattern")
        }
        values[idx] += delta
    }

    @inlinable
    public func diagonal(_ i: Int) -> Double {
        values[pattern.diagOffsets[i]]
    }

    public func maxAbsDiagonal() -> Double {
        var m = 0.0
        for j in 0..<n {
            let v = abs(values[pattern.diagOffsets[j]])
            if v > m { m = v }
        }
        return m
    }

    public func medianAbsDiagonal(active: [Int]? = nil) -> Double {
        var vals: [Double]
        if let active {
            vals = active.map { abs(values[pattern.diagOffsets[$0]]) }
        } else {
            vals = (0..<n).map { abs(values[pattern.diagOffsets[$0]]) }
        }
        guard !vals.isEmpty else { return 1.0 }
        vals.sort()
        let mid = vals.count / 2
        return vals.count % 2 == 1 ? vals[mid] : 0.5 * (vals[mid - 1] + vals[mid])
    }

    /// Return a copy with `shift` added to every diagonal entry (O(n)).
    public func withDiagonalShift(_ shift: Double) -> SparseSymmetricCSC {
        var out = self
        for j in 0..<n {
            out.values[pattern.diagOffsets[j]] += shift
        }
        return out
    }

    /// Return a copy with rows/columns where `fixedMask[i] == true` zeroed off-diagonal and set to `diagonal` on diagonal.
    /// Reuses the exact cached `SparseSymmetricPattern` and `SparseSymbolicCache` (zero symbolic re-factorization!).
    /// Preserves the exact Sylvester inertia `nNeg` of the free submatrix whenever `diagonal > 0` (adds `|fixed|` to `nPos`).
    public func withFixedDOFs(_ fixedMask: [Bool], diagonal: Double = 1.0) -> SparseSymmetricCSC {
        precondition(fixedMask.count == n)
        var out = self
        let cs = pattern.colStarts
        let ri = pattern.rowIndices
        for j in 0..<n {
            let fixJ = fixedMask[j]
            for idx in cs[j]..<cs[j + 1] {
                let i = Int(ri[idx])
                if fixJ || fixedMask[i] {
                    out.values[idx] = (i == j) ? diagonal : 0.0
                }
            }
        }
        return out
    }

    /// Add `scale * other` in-place (requires identical pattern) with zero heap allocation.
    public mutating func addScaled(_ other: SparseSymmetricCSC, scale: Double) {
        precondition(other.pattern == pattern)
        let count = pattern.nnz
        guard scale != 0.0, count > 0 else { return }
        other.values.withUnsafeBufferPointer { rhsPtr in
            values.withUnsafeMutableBufferPointer { lhsPtr in
                let lhs = lhsPtr.baseAddress!
                let rhs = rhsPtr.baseAddress!
                for i in 0..<count {
                    lhs[i] += scale * rhs[i]
                }
            }
        }
    }

    /// Symmetric matrix-vector product `y = A * x` in O(nnz).
    public func matVec(_ x: [Double]) -> [Double] {
        precondition(x.count == n)
        var y = Array(repeating: 0.0, count: n)
        let cs = pattern.colStarts
        let ri = pattern.rowIndices
        for j in 0..<n {
            let xj = x[j]
            let start = cs[j]
            let end = cs[j + 1]
            var sumJ = 0.0
            for idx in start..<end {
                let i = Int(ri[idx])
                let aij = values[idx]
                if i == j {
                    sumJ += aij * xj
                } else {
                    y[i] += aij * xj
                    sumJ += aij * x[i]
                }
            }
            y[j] += sumJ
        }
        return y
    }

    /// Quadratic form `x^T A y` in O(nnz).
    public func bilinear(_ x: [Double], _ y: [Double]) -> Double {
        precondition(x.count == n && y.count == n)
        var total = 0.0
        let cs = pattern.colStarts
        let ri = pattern.rowIndices
        for j in 0..<n {
            let xj = x[j]
            let yj = y[j]
            let start = cs[j]
            let end = cs[j + 1]
            for idx in start..<end {
                let i = Int(ri[idx])
                let aij = values[idx]
                if i == j {
                    total += aij * xj * yj
                } else {
                    total += aij * (x[i] * yj + xj * y[i])
                }
            }
        }
        return total
    }

    /// Estimate infinity norm `max_i sum_j |A_ij|` in O(nnz).
    public func infinityNorm() -> Double {
        var rowSums = Array(repeating: 0.0, count: n)
        let cs = pattern.colStarts
        let ri = pattern.rowIndices
        for j in 0..<n {
            for idx in cs[j]..<cs[j + 1] {
                let i = Int(ri[idx])
                let a = abs(values[idx])
                rowSums[i] += a
                if i != j {
                    rowSums[j] += a
                }
            }
        }
        return rowSums.max() ?? 0.0
    }

    /// Gershgorin lower bound on the smallest eigenvalue of `self`.
    public func gershgorinLowerBound() -> Double {
        var diag = Array(repeating: 0.0, count: n)
        var offSum = Array(repeating: 0.0, count: n)
        let cs = pattern.colStarts
        let ri = pattern.rowIndices
        for j in 0..<n {
            for idx in cs[j]..<cs[j + 1] {
                let i = Int(ri[idx])
                let v = values[idx]
                if i == j {
                    diag[j] = v
                } else {
                    let av = abs(v)
                    offSum[i] += av
                    offSum[j] += av
                }
            }
        }
        var bound = Double.infinity
        for i in 0..<n {
            let b = diag[i] - offSum[i]
            if b < bound { bound = b }
        }
        return bound.isFinite ? bound : 0.0
    }
}

// MARK: - Unified Symmetric Stiffness Abstraction

/// Unified real symmetric stiffness/metric matrix supporting both O(n) 1D banded matrices
/// (zero overhead on existing 1D models) and 2D sparse upper-triangle CSC matrices.
public enum SymmetricStiffness: Sendable, Equatable {
    case banded(UpperBandedMatrix)
    case sparse(SparseSymmetricCSC)

    public var n: Int {
        switch self {
        case .banded(let b): return b.n
        case .sparse(let s): return s.n
        }
    }

    public var isFinite: Bool {
        switch self {
        case .banded(let b): return b.data.allSatisfy(\.isFinite)
        case .sparse(let s): return s.values.allSatisfy(\.isFinite)
        }
    }

    @inlinable
    public subscript(row: Int, col: Int) -> Double {
        switch self {
        case .banded(let b): return b[row, col]
        case .sparse(let s): return s[row, col]
        }
    }

    @inlinable
    public func diagonal(_ i: Int) -> Double {
        switch self {
        case .banded(let b): return b.diagonal(i)
        case .sparse(let s): return s.diagonal(i)
        }
    }

    public func maxAbsDiagonal() -> Double {
        switch self {
        case .banded(let b): return b.maxAbsDiagonal()
        case .sparse(let s): return s.maxAbsDiagonal()
        }
    }

    public func medianAbsDiagonal(active: [Int]? = nil) -> Double {
        switch self {
        case .banded(let b): return b.medianAbsDiagonal(active: active)
        case .sparse(let s): return s.medianAbsDiagonal(active: active)
        }
    }

    public func matVec(_ x: [Double]) -> [Double] {
        switch self {
        case .banded(let b): return b.matVec(x)
        case .sparse(let s): return s.matVec(x)
        }
    }

    public func bilinear(_ x: [Double], _ y: [Double]) -> Double {
        switch self {
        case .banded(let b): return b.bilinear(x, y)
        case .sparse(let s): return s.bilinear(x, y)
        }
    }
}

// MARK: - Sparse Accelerate LDLTTPP, Sylvester Inertia, Shift-and-Invert Lanczos & Bordered Solver

extension AccelerateLA {

    /// Validate and normalize an optional active-DOF index subset.
    private static func normalizeActiveSubset(_ active: [Int], nFull: Int) -> [Int]? {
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

    /// Factor an upper-triangle symmetric sparse matrix with unpivoted `SparseFactorizationCholesky` (`LL^T`),
    /// reusing the cached AMD-ordered symbolic factorization on `S.pattern`.
    /// Succeeds if and only if `S` is strictly positive definite (`lambda_min(S) > 0`).
    /// Caller MUST call `SparseCleanup(factors)` when done.
    private static func factorSparseCholesky(
        _ S: SparseSymmetricCSC
    ) -> SparseOpaqueFactorization_Double? {
        guard S.n > 0, S.pattern.nnz > 0, S.values.allSatisfy(\.isFinite) else { return nil }

        var cs = S.pattern.colStarts
        var ri = S.pattern.rowIndices
        var vals = S.values
        guard let factors = S.pattern.symbolicCache.withSymbolicCholesky({ sym -> SparseOpaqueFactorization_Double in
            cs.withUnsafeMutableBufferPointer { csPtr in
                ri.withUnsafeMutableBufferPointer { riPtr in
                    vals.withUnsafeMutableBufferPointer { valPtr in
                        var attrs = SparseAttributes_t()
                        attrs.kind = SparseSymmetric
                        attrs.triangle = SparseUpperTriangle
                        let structure = SparseMatrixStructure(
                            rowCount: Int32(S.n),
                            columnCount: Int32(S.n),
                            columnStarts: csPtr.baseAddress!,
                            rowIndices: riPtr.baseAddress!,
                            attributes: attrs,
                            blockSize: 1
                        )
                        let mat = SparseMatrix_Double(structure: structure, data: valPtr.baseAddress!)
                        let nfopts = SparseNumericFactorOptions(
                            control: SparseDefaultControl,
                            scalingMethod: SparseScalingDefault,
                            scaling: nil,
                            pivotTolerance: 0.0,
                            zeroTolerance: 1e-15
                        )
                        return SparseFactor(sym, mat, nfopts)
                    }
                }
            }
        }) else {
            return nil
        }
        if factors.status == SparseStatusOK {
            return factors
        } else {
            SparseCleanup(factors)
            return nil
        }
    }

    /// Factor an upper-triangle symmetric sparse matrix with `SparseFactorizationLDLTTPP`,
    /// reusing the cached symbolic factorization on `S.pattern`.
    /// Caller MUST call `SparseCleanup(factors)` when done.
    private static func factorSparseLDLTTPP(
        _ S: SparseSymmetricCSC
    ) -> SparseOpaqueFactorization_Double? {
        guard S.n > 0, S.pattern.nnz > 0, S.values.allSatisfy(\.isFinite) else { return nil }

        var cs = S.pattern.colStarts
        var ri = S.pattern.rowIndices
        var vals = S.values
        guard let factors = S.pattern.symbolicCache.withSymbolicLDLTTPP({ sym -> SparseOpaqueFactorization_Double in
            cs.withUnsafeMutableBufferPointer { csPtr in
                ri.withUnsafeMutableBufferPointer { riPtr in
                    vals.withUnsafeMutableBufferPointer { valPtr in
                        var attrs = SparseAttributes_t()
                        attrs.kind = SparseSymmetric
                        attrs.triangle = SparseUpperTriangle
                        let structure = SparseMatrixStructure(
                            rowCount: Int32(S.n),
                            columnCount: Int32(S.n),
                            columnStarts: csPtr.baseAddress!,
                            rowIndices: riPtr.baseAddress!,
                            attributes: attrs,
                            blockSize: 1
                        )
                        let mat = SparseMatrix_Double(structure: structure, data: valPtr.baseAddress!)
                        let nfopts = SparseNumericFactorOptions(
                            control: SparseDefaultControl,
                            scalingMethod: SparseScalingDefault,
                            scaling: nil,
                            pivotTolerance: 0.01,
                            zeroTolerance: 1e-20
                        )
                        return SparseFactor(sym, mat, nfopts)
                    }
                }
            }
        }) else {
            return nil
        }
        if factors.status == SparseStatusOK {
            return factors
        } else {
            SparseCleanup(factors)
            return nil
        }
    }

    /// Build reduced upper-triangle CSC submatrix `S_aa` on sorted active indices.
    private static func extractActiveSubmatrix(
        _ S: SparseSymmetricCSC,
        active: [Int]
    ) -> SparseSymmetricCSC {
        let na = active.count
        var origToAct = Array(repeating: -1, count: S.n)
        for (idx, orig) in active.enumerated() {
            origToAct[orig] = idx
        }
        var colRows = Array(repeating: [Int](), count: na)
        var colVals = Array(repeating: [Double](), count: na)
        let cs = S.pattern.colStarts
        let ri = S.pattern.rowIndices
        for jAct in 0..<na {
            let jOrig = active[jAct]
            for k in cs[jOrig]..<cs[jOrig + 1] {
                let iOrig = Int(ri[k])
                let iAct = origToAct[iOrig]
                if iAct >= 0 {
                    colRows[jAct].append(iAct)
                    colVals[jAct].append(S.values[k])
                }
            }
        }
        let subPattern = SparseSymmetricPattern(n: na, upperColumnRows: colRows)
        var sub = SparseSymmetricCSC(pattern: subPattern)
        for jAct in 0..<na {
            for idx in 0..<colRows[jAct].count {
                sub[colRows[jAct][idx], jAct] = colVals[jAct][idx]
            }
        }
        return sub
    }

    /// Solve `A * x = b` using an existing `LDLTTPP` factorization.
    private static func solveWithFactors(
        _ factors: SparseOpaqueFactorization_Double,
        rhs: [Double]
    ) -> [Double]? {
        let n = rhs.count
        var b = rhs
        var x = Array(repeating: 0.0, count: n)
        b.withUnsafeMutableBufferPointer { bPtr in
            x.withUnsafeMutableBufferPointer { xPtr in
                let bVec = DenseVector_Double(count: Int32(n), data: bPtr.baseAddress!)
                let xVec = DenseVector_Double(count: Int32(n), data: xPtr.baseAddress!)
                SparseSolve(factors, bVec, xVec)
            }
        }
        return x.allSatisfy(\.isFinite) ? x : nil
    }

    /// Exact Sylvester inertia `(nPos, nZero, nNeg)` of symmetric sparse `S` via `SparseFactorizationLDLTTPP` + `SparseGetInertia`.
    public static func sparseInertia(_ S: SparseSymmetricCSC) -> (positive: Int, zero: Int, negative: Int)? {
        guard let factors = factorSparseLDLTTPP(S) else { return nil }
        defer { SparseCleanup(factors) }
        var nPos: Int32 = 0
        var nZero: Int32 = 0
        var nNeg: Int32 = 0
        let rc = SparseGetInertia(factors, &nPos, &nZero, &nNeg)
        guard rc == 0 else { return nil }
        return (Int(nPos), Int(nZero), Int(nNeg))
    }

    /// Fast positive-definiteness check via unpivoted Cholesky first, falling back to exact sparse `LDLᵀ` inertia if indefinite.
    public static func fastIsPositiveDefiniteOrInertia(
        _ K: SparseSymmetricCSC,
        zeroTol: Double = 1e-13
    ) -> (isPositiveDefinite: Bool, nNeg: Int) {
        guard K.n > 0 else { return (true, 0) }
        guard K.values.allSatisfy(\.isFinite) else { return (false, -1) }
        let diagScale = max(1.0, K.maxAbsDiagonal())
        let effTol = max(zeroTol, 1e-12 * diagScale)
        let shifted = K.withDiagonalShift(effTol)
        if let chol = factorSparseCholesky(shifted) {
            SparseCleanup(chol)
            return (true, 0)
        }
        if let inertia = sparseInertia(shifted) {
            return (inertia.negative == 0, inertia.negative)
        }
        let fallbackTol = max(effTol * 10.0, 1e-10 * diagScale)
        if let inertia2 = sparseInertia(K.withDiagonalShift(fallbackTol)) {
            return (inertia2.negative == 0, inertia2.negative)
        }
        return (false, -1)
    }

    /// Reusable sparse symmetric `LDLᵀ` factorization handle (scoped for multi-solve Schur/SPG loops).
    package final class SparseLDLTFactor: @unchecked Sendable {
        package let n: Int
        private let cache: SparseSymbolicCache
        private let lock = NSLock()
        private var factors: SparseOpaqueFactorization_Double

        init?(matrix: SparseSymmetricCSC) {
            guard let f = AccelerateLA.factorSparseLDLTTPP(matrix) else { return nil }
            self.n = matrix.n
            self.cache = matrix.pattern.symbolicCache
            self.factors = f
        }

        deinit {
            SparseCleanup(factors)
        }

        package func solve(_ rhs: [Double]) -> [Double]? {
            guard rhs.count == n, n > 0, rhs.allSatisfy(\.isFinite) else { return nil }
            lock.lock()
            defer { lock.unlock() }
            return withExtendedLifetime(cache) {
                AccelerateLA.solveWithFactors(factors, rhs: rhs)
            }
        }
    }

    package static func makeLDLTFactor(_ S: SparseSymmetricCSC) -> SparseLDLTFactor? {
        SparseLDLTFactor(matrix: S)
    }

    /// Fast in-place fixed-DOF sparse symmetric solve reusing the cached symbolic factorization (zero re-ordering).
    /// Returns `x` with `x[i] = 0` for all `fixedMask[i] == true`.
    public static func solveSparseFixed(
        _ S: SparseSymmetricCSC,
        rhs: [Double],
        fixedMask: [Bool]
    ) -> [Double]? {
        guard S.n > 0, rhs.count == S.n, fixedMask.count == S.n,
              S.values.allSatisfy(\.isFinite), rhs.allSatisfy(\.isFinite) else { return nil }
        let kMod = S.withFixedDOFs(fixedMask)
        var rhsMod = rhs
        for i in 0..<S.n where fixedMask[i] { rhsMod[i] = 0.0 }
        guard let factors = factorSparseLDLTTPP(kMod) else { return nil }
        defer { SparseCleanup(factors) }
        guard var x = solveWithFactors(factors, rhs: rhsMod) else { return nil }
        for i in 0..<S.n where fixedMask[i] { x[i] = 0.0 }
        return x
    }

    /// Exact Sylvester negative-eigenvalue count of the free submatrix `K_II` (`fixedMask[i] == false`),
    /// reusing the cached symbolic factorization of `S` (zero re-ordering).
    public static func countNegativeEigenvaluesFixed(
        _ S: SparseSymmetricCSC,
        fixedMask: [Bool],
        zeroTol: Double = 1e-13
    ) -> Int? {
        guard S.n > 0, fixedMask.count == S.n, S.values.allSatisfy(\.isFinite) else { return nil }
        let kMod = S.withFixedDOFs(fixedMask)
        return countNegativeEigenvalues(.sparse(kMod), zeroTol: zeroTol)
    }

    /// Bordered Keller solve with in-place fixed-DOF elimination (reuses cached symbolic factorization!).
    /// Sets `dw[i] = 0` for every `fixedMask[i] == true`.
    public static func solveBorderedSparseFixed(
        K: SparseSymmetricCSC,
        Rmu: [Double],
        rowW: [Double],
        rowMu: Double,
        rhsW: [Double],
        rhsArc: Double,
        metricS: SymmetricStiffness?,
        fixedMask: [Bool]
    ) -> (dw: [Double], dmu: Double)? {
        let n = K.n
        guard n > 0, fixedMask.count == n, Rmu.count == n, rowW.count == n, rhsW.count == n else { return nil }
        let kMod = K.withFixedDOFs(fixedMask)
        var rMuMod = Rmu
        var rhsWMod = rhsW
        var rwFull = metricS != nil ? metricS!.matVec(rowW) : rowW
        for i in 0..<n where fixedMask[i] {
            rMuMod[i] = 0.0
            rhsWMod[i] = 0.0
            rwFull[i] = 0.0
        }
        guard let (dwRaw, dmu) = solveBorderedSparse(
            K: kMod, Rmu: rMuMod, rowW: rwFull, rowMu: rowMu,
            rhsW: rhsWMod, rhsArc: rhsArc, metricS: nil, active: nil
        ) else { return nil }
        var dw = dwRaw
        for i in 0..<n where fixedMask[i] { dw[i] = 0.0 }
        return (dw, dmu)
    }

    // MARK: - Unified SymmetricStiffness APIs

    /// Exact Morse index (number of strictly negative eigenvalues < -zeroTol) for either banded or sparse stiffness.
    public static func countNegativeEigenvalues(_ K: SymmetricStiffness, zeroTol: Double = 1e-13) -> Int? {
        switch K {
        case .banded(let b):
            return countNegativeEigenvalues(b, zeroTol: zeroTol)
        case .sparse(let s):
            guard s.n > 0 else { return 0 }
            guard s.values.allSatisfy(\.isFinite) else { return nil }
            // By Sylvester's law of inertia, n_-(K + effTol * I) == #{lambda(K) < -effTol} exactly.
            // Scale shift above 1 ULP of maxAbsDiagonal so fine-mesh biharmonic diagonals (~1e4)
            // never swallow the diagonal shift to floating-point rounding.
            let diagScale = max(1.0, s.maxAbsDiagonal())
            let effTol = max(zeroTol, 1e-12 * diagScale)
            let shifted = s.withDiagonalShift(effTol)
            if let inertia = sparseInertia(shifted) {
                return inertia.negative
            }
            let fallbackTol = max(effTol * 10.0, 1e-10 * diagScale)
            if let inertia2 = sparseInertia(s.withDiagonalShift(fallbackTol)) {
                return inertia2.negative
            }
            return nil
        }
    }

    /// Solve symmetric linear system `K_aa * x_a = rhs_a` on active DOFs.
    public static func solveSymmetric(
        _ K: SymmetricStiffness,
        rhs: [Double],
        active: [Int]? = nil
    ) -> [Double]? {
        switch K {
        case .banded(let b):
            return solveBanded(b, rhs: rhs, active: active)
        case .sparse(let s):
            let nFull = s.n
            guard nFull > 0, rhs.count == nFull, s.values.allSatisfy(\.isFinite), rhs.allSatisfy(\.isFinite) else {
                return nil
            }
            if let activeRaw = active {
                guard let act = normalizeActiveSubset(activeRaw, nFull: nFull) else { return nil }
                if act.count < nFull {
                    guard !act.isEmpty else { return Array(repeating: 0.0, count: nFull) }
                    let sub = extractActiveSubmatrix(s, active: act)
                    let rhsAct = act.map { rhs[$0] }
                    guard let factors = factorSparseLDLTTPP(sub) else { return nil }
                    defer { SparseCleanup(factors) }
                    guard let xAct = solveWithFactors(factors, rhs: rhsAct) else { return nil }
                    var full = Array(repeating: 0.0, count: nFull)
                    for (idx, orig) in act.enumerated() { full[orig] = xAct[idx] }
                    return full
                }
            }
            guard let factors = factorSparseLDLTTPP(s) else { return nil }
            defer { SparseCleanup(factors) }
            return solveWithFactors(factors, rhs: rhs)
        }
    }

    /// Compute the `k` smallest algebraic eigenvalues (and optionally eigenvectors) of `K`.
    public static func smallestEigenpairs(
        _ K: SymmetricStiffness,
        k: Int,
        computeVectors: Bool = false
    ) -> (values: [Double], vectors: [[Double]]) {
        switch K {
        case .banded(let b):
            return smallestEigenpairs(b, k: k, computeVectors: computeVectors)
        case .sparse(let s):
            return smallestSparseEigenpairs(s, k: k, computeVectors: computeVectors)
        }
    }

    /// Compute the smallest generalized eigenvalue `kappa_H1 = lambda_min(K, S)`.
    public static func smallestGeneralizedEigenvalue(
        _ K: SymmetricStiffness,
        metric S: SymmetricStiffness
    ) -> Double {
        switch (K, S) {
        case (.banded(let kb), .banded(let sb)):
            return smallestGeneralizedEigenvalue(kb, metric: sb)
        case (.sparse(let ks), .sparse(let ss)):
            return smallestSparseGeneralizedEigenvalue(ks, metric: ss)
        default:
            return .nan
        }
    }

    /// 1D convenience overload for `SymmetricStiffness` with banded metric `UpperBandedMatrix`.
    public static func smallestGeneralizedEigenvalue(
        _ K: SymmetricStiffness,
        metric S: UpperBandedMatrix
    ) -> Double {
        smallestGeneralizedEigenvalue(K, metric: .banded(S))
    }

    /// Unified row-scaled bordered linear solve for Keller pseudo-arclength continuation.
    public static func solveBordered(
        K: SymmetricStiffness,
        Rmu: [Double],
        rowW: [Double],
        rowMu: Double,
        rhsW: [Double],
        rhsArc: Double,
        metricS: SymmetricStiffness?,
        active: [Int]? = nil
    ) -> (dw: [Double], dmu: Double)? {
        switch K {
        case .banded(let b):
            let sBanded: UpperBandedMatrix?
            if let metricS {
                guard case .banded(let sb) = metricS else { return nil }
                sBanded = sb
            } else {
                sBanded = nil
            }
            return solveBordered(
                K: b, Rmu: Rmu, rowW: rowW, rowMu: rowMu,
                rhsW: rhsW, rhsArc: rhsArc, metricS: sBanded, active: active
            )
        case .sparse(let s):
            return solveBorderedSparse(
                K: s, Rmu: Rmu, rowW: rowW, rowMu: rowMu,
                rhsW: rhsW, rhsArc: rhsArc, metricS: metricS, active: active
            )
        }
    }

    // MARK: - Certified Lower-Bound Shift-and-Invert Lanczos (Sparse Standard Eigenproblem)

    private struct SplitMix64 {
        var state: UInt64
        mutating func nextDouble() -> Double {
            state &+= 0x9e3779b97f4a7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
            z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
            z = z ^ (z >> 31)
            return Double(z >> 11) * (1.0 / Double(1 << 53)) * 2.0 - 1.0
        }
    }

    private static func dot(_ a: [Double], _ b: [Double]) -> Double {
        var out = 0.0
        vDSP_dotprD(a, 1, b, 1, &out, vDSP_Length(a.count))
        return out
    }

    private static func norm2(_ a: [Double]) -> Double {
        sqrt(max(0.0, dot(a, a)))
    }

    private static func makeDeterministicUnitVector(n: Int, rng: inout SplitMix64) -> [Double] {
        var v = [Double](repeating: 0.0, count: n)
        for i in 0..<n { v[i] = rng.nextDouble() }
        let nrm = norm2(v)
        if nrm > 0 {
            var inv = 1.0 / nrm
            vDSP_vsmulD(v, 1, &inv, &v, 1, vDSP_Length(n))
        } else if n > 0 {
            v[0] = 1.0
        }
        return v
    }

    /// Cheap plain-Lanczos estimate of the smallest algebraic eigenvalue of `S` (used to choose shift `sigma`).
    private static func estimateMinEigenvaluePlainLanczos(_ S: SparseSymmetricCSC, steps: Int = 14) -> Double {
        let n = S.n
        let mMax = min(n, max(2, steps))
        var rng = SplitMix64(state: 0x51A9_2026_1234_5678)
        var q = makeDeterministicUnitVector(n: n, rng: &rng)
        var qPrev = [Double](repeating: 0.0, count: n)
        var alpha: [Double] = []
        var beta: [Double] = []
        alpha.reserveCapacity(mMax)
        beta.reserveCapacity(mMax)

        var prevBeta = 0.0
        for j in 0..<mMax {
            var w = S.matVec(q)
            if j > 0 {
                for i in 0..<n { w[i] -= prevBeta * qPrev[i] }
            }
            let a = dot(q, w)
            alpha.append(a)
            for i in 0..<n { w[i] -= a * q[i] }
            let b = norm2(w)
            if b < 1e-13 || j == mMax - 1 {
                break
            }
            beta.append(b)
            prevBeta = b
            qPrev = q
            var inv = 1.0 / b
            q = [Double](repeating: 0.0, count: n)
            vDSP_vsmulD(w, 1, &inv, &q, 1, vDSP_Length(n))
        }
        let m = alpha.count
        guard m > 0 else { return S.gershgorinLowerBound() }
        if m == 1 { return alpha[0] }
        var d = alpha
        var e = beta
        var z = [Double](repeating: 0.0, count: m * m)
        let info = d.withUnsafeMutableBufferPointer { dPtr in
            e.withUnsafeMutableBufferPointer { ePtr in
                z.withUnsafeMutableBufferPointer { zPtr in
                    vc_dstev(Int32(m), dPtr.baseAddress!, ePtr.baseAddress!, zPtr.baseAddress!)
                }
            }
        }
        return info == 0 ? d[0] : S.gershgorinLowerBound()
    }

    /// Result returned by MTM-style unpivoted shifted-Cholesky + shift-invert Lanczos eigensolver.
    public struct CholeskyShiftSpectrumResult: Sendable {
        public let converged: Bool
        public let eigenvalues: [Double]
        public let eigenvectors: [[Double]]
        public let nNeg: Int
        public let nNegIsLowerBound: Bool
        public let sigma: Double
        public let failedShifts: Int
    }

    /// Fast MTM-style lowest-eigenpairs & stability solver using unpivoted cached-symbolic Cholesky (`LL^T`)
    /// on `K - sigma * I` + full-reorthogonalized shift-invert Lanczos (with optional deflation).
    /// On stable states (`lambda_min(K) > -shiftRel * scale`), succeeds in 1 unpivoted Cholesky factorization.
    ///
    /// Preconditions when optional constraints are supplied:
    /// - When `fixedMask` is non-nil, `K` should already have its fixed DOFs decoupled (e.g. via `K.withFixedDOFs`).
    /// - Any `deflateModes` should span an invariant subspace of `K` (such as exact rigid-body kernel modes).
    public static func lowestSparseEigenpairsCholeskyShift(
        _ K: SparseSymmetricCSC,
        k: Int = 6,
        shiftRel: Double = 1e-4,
        shiftFactor: Double = 10.0,
        maxShiftAttempts: Int = 24,
        fixedMask: [Bool]? = nil,
        fixedDiagCutoff: Double = .infinity,
        deflateModes: [[Double]] = [],
        computeVectors: Bool = false
    ) -> CholeskyShiftSpectrumResult {
        let n = K.n
        guard n > 0, k > 0, K.values.allSatisfy(\.isFinite) else {
            return CholeskyShiftSpectrumResult(
                converged: false, eigenvalues: [], eigenvectors: [], nNeg: -1,
                nNegIsLowerBound: false, sigma: .nan, failedShifts: 0
            )
        }

        // Compute mean diagonal scale strictly over unmasked free DOFs so lifted boundary/locked DOFs never pollute sigma.
        var freeCount = 0
        var freeDiagSum = 0.0
        for j in 0..<n {
            if let fm = fixedMask, j < fm.count, fm[j] { continue }
            freeCount += 1
            freeDiagSum += abs(K.diagonal(j))
        }
        if freeCount == 0 {
            return CholeskyShiftSpectrumResult(
                converged: true, eigenvalues: [], eigenvectors: [], nNeg: 0,
                nNegIsLowerBound: false, sigma: 0.0, failedShifts: 0
            )
        }
        let rawScale = freeDiagSum / Double(freeCount)
        let scale = (rawScale.isFinite && rawScale > 1e-12) ? rawScale : 1.0

        // Orthonormalize user-requested deflation modes on the free subspace.
        var baseDeflate: [[Double]] = []
        for raw in deflateModes where raw.count == n {
            var v = raw
            if let fm = fixedMask {
                for i in 0..<n where i < fm.count && fm[i] { v[i] = 0.0 }
            }
            for u in baseDeflate {
                let c = dot(u, v)
                if c != 0.0 {
                    for i in 0..<n { v[i] -= c * u[i] }
                }
            }
            let vn = norm2(v)
            if vn > 1e-12 {
                var inv = 1.0 / vn
                vDSP_vsmulD(v, 1, &inv, &v, 1, vDSP_Length(n))
                baseDeflate.append(v)
            }
        }
        let freeAvail = max(0, freeCount - baseDeflate.count)
        let kUse = min(k, freeAvail)
        guard kUse > 0 else {
            return CholeskyShiftSpectrumResult(
                converged: true, eigenvalues: [], eigenvectors: [], nNeg: 0,
                nNegIsLowerBound: false, sigma: 0.0, failedShifts: 0
            )
        }

        // 1. Shifted unpivoted Cholesky search: K - sigma * I is SPD <=> sigma < lambda_min(K).
        var sigma = -max(1e-8, shiftRel) * scale
        var failedShifts = 0
        var lastFailedSigma: Double? = nil
        var choleskyFactor: SparseOpaqueFactorization_Double? = nil
        let mult = max(2.0, shiftFactor)

        for _ in 0..<max(1, maxShiftAttempts) {
            if Task.isCancelled { break }
            if let f = factorSparseCholesky(K.withDiagonalShift(-sigma)) {
                choleskyFactor = f
                break
            }
            failedShifts += 1
            lastFailedSigma = sigma
            let nextSigma = sigma * mult
            if !nextSigma.isFinite { break }
            sigma = nextSigma
        }

        if choleskyFactor == nil && !Task.isCancelled {
            let gBound = K.gershgorinLowerBound()
            if gBound.isFinite {
                let gSigma = min(sigma, gBound - max(1.0, 0.1 * abs(gBound)))
                if let f = factorSparseCholesky(K.withDiagonalShift(-gSigma)) {
                    choleskyFactor = f
                    sigma = gSigma
                }
            }
        }

        guard var factors = choleskyFactor else {
            return CholeskyShiftSpectrumResult(
                converged: false, eigenvalues: [], eigenvectors: [], nNeg: -1,
                nNegIsLowerBound: false, sigma: sigma, failedShifts: failedShifts
            )
        }

        // Tighten sigma with up to 2 quick Cholesky bisections when backoff occurred so shift-invert ratios stay sharp.
        if failedShifts > 0, var hiBad = lastFailedSigma {
            for _ in 0..<2 {
                if Task.isCancelled { break }
                let mid = 0.5 * (sigma + hiBad)
                if let fMid = factorSparseCholesky(K.withDiagonalShift(-mid)) {
                    SparseCleanup(factors)
                    factors = fMid
                    sigma = mid
                } else {
                    hiBad = mid
                }
            }
        }
        let symCache = K.pattern.symbolicCache
        defer { withExtendedLifetime(symCache) { SparseCleanup(factors) } }

        // 2. Full-reorthogonalized shift-invert Lanczos on Q (K - sigma I)^{-1} Q restricted to the free subspace.
        func runPass(
            wantCount: Int,
            lockedVecs: [[Double]],
            seed: UInt64
        ) -> (pairs: [(val: Double, vec: [Double])], converged: Bool) {
            let allOrtho = baseDeflate + lockedVecs
            let maxAvail = max(0, freeCount - allOrtho.count)
            guard wantCount > 0, maxAvail > 0 else { return ([], true) }
            let kPass = min(wantCount, maxAvail)
            let maxSteps = min(maxAvail, max(6 * kPass + 28, 60))
            let checkStart = min(maxSteps, max(3 * kPass + 12, 24))

            func projectFreeOrtho(_ vec: inout [Double]) {
                if let fm = fixedMask {
                    for i in 0..<n where i < fm.count && fm[i] { vec[i] = 0.0 }
                }
                for lv in allOrtho {
                    let c = dot(lv, vec)
                    if c != 0.0 {
                        for i in 0..<n { vec[i] -= c * lv[i] }
                    }
                }
            }

            var rng = SplitMix64(state: seed)
            func makeStartVector() -> [Double]? {
                for _ in 0..<6 {
                    var v = makeDeterministicUnitVector(n: n, rng: &rng)
                    for _ in 0..<2 { projectFreeOrtho(&v) }
                    let vn = norm2(v)
                    if vn > 1e-12 {
                        var inv = 1.0 / vn
                        vDSP_vsmulD(v, 1, &inv, &v, 1, vDSP_Length(n))
                        return v
                    }
                }
                return nil
            }

            guard var q = makeStartVector() else { return ([], false) }

            var Q: [[Double]] = []
            Q.reserveCapacity(maxSteps)
            var alpha: [Double] = []
            var beta: [Double] = []
            alpha.reserveCapacity(maxSteps)
            beta.reserveCapacity(maxSteps)

            var bestPairs: [(val: Double, vec: [Double])] = []
            var didConverge = false
            var lastMaxRelRes = Double.infinity

            for j in 0..<maxSteps {
                if Task.isCancelled { break }
                Q.append(q)
                guard var w = solveWithFactors(factors, rhs: q) else { break }
                projectFreeOrtho(&w)
                if j > 0 {
                    let bPrev = beta[j - 1]
                    let qPrev = Q[j - 1]
                    for i in 0..<n { w[i] -= bPrev * qPrev[i] }
                }
                let a = dot(q, w)
                alpha.append(a)
                for i in 0..<n { w[i] -= a * q[i] }

                for _ in 0..<2 {
                    projectFreeOrtho(&w)
                    for r in 0...j {
                        let c = dot(Q[r], w)
                        if c != 0.0 {
                            let qr = Q[r]
                            for i in 0..<n { w[i] -= c * qr[i] }
                        }
                    }
                }

                let b = norm2(w)
                let isLastStep = (j == maxSteps - 1)
                let shouldCheck = isLastStep || b < 1e-13 || (j + 1 >= checkStart && ((j + 1 - checkStart) % 6 == 0))

                if shouldCheck {
                    let m = alpha.count
                    var d = alpha
                    var e = beta.prefix(max(0, m - 1)).map { $0 }
                    if e.isEmpty { e = [0.0] }
                    var z = [Double](repeating: 0.0, count: m * m)
                    let info: Int32
                    if m == 1 {
                        z[0] = 1.0
                        info = 0
                    } else {
                        info = d.withUnsafeMutableBufferPointer { dPtr in
                            e.withUnsafeMutableBufferPointer { ePtr in
                                z.withUnsafeMutableBufferPointer { zPtr in
                                    vc_dstev(Int32(m), dPtr.baseAddress!, ePtr.baseAddress!, zPtr.baseAddress!)
                                }
                            }
                        }
                    }
                    if info == 0 && m >= kPass {
                        var pairs: [(val: Double, vec: [Double])] = []
                        pairs.reserveCapacity(kPass)
                        var maxRelRes = 0.0
                        for idx in 0..<kPass {
                            let col = m - 1 - idx
                            let theta = d[col]
                            guard theta > 0 else {
                                maxRelRes = Double.infinity
                                break
                            }
                            let lam = sigma + 1.0 / theta

                            var v = [Double](repeating: 0.0, count: n)
                            let colBase = col * m
                            for r in 0..<m {
                                let coeff = z[colBase + r]
                                if coeff != 0.0 {
                                    let qr = Q[r]
                                    for i in 0..<n { v[i] += coeff * qr[i] }
                                }
                            }
                            let vn = norm2(v)
                            if vn > 0 {
                                var inv = 1.0 / vn
                                vDSP_vsmulD(v, 1, &inv, &v, 1, vDSP_Length(n))
                            }
                            pairs.append((val: lam, vec: v))

                            var kv = K.matVec(v)
                            if let fm = fixedMask {
                                for i in 0..<n where i < fm.count && fm[i] { kv[i] = 0.0 }
                            }
                            var res2 = 0.0
                            for i in 0..<n {
                                let diff = kv[i] - lam * v[i]
                                res2 += diff * diff
                            }
                            let relRes = sqrt(res2) / max(1e-12, abs(lam), 1e-3 * scale)
                            if relRes > maxRelRes { maxRelRes = relRes }
                        }
                        if pairs.count == kPass {
                            bestPairs = pairs
                            lastMaxRelRes = maxRelRes
                            if maxRelRes < 1e-8 {
                                didConverge = true
                                break
                            }
                            if isLastStep {
                                didConverge = (maxRelRes < 1e-5)
                            }
                        }
                    }
                }

                if isLastStep { break }

                if b < 1e-13 {
                    beta.append(0.0)
                    var fresh = makeDeterministicUnitVector(n: n, rng: &rng)
                    for _ in 0..<2 {
                        projectFreeOrtho(&fresh)
                        for r in 0...j {
                            let c = dot(Q[r], fresh)
                            let qr = Q[r]
                            for i in 0..<n { fresh[i] -= c * qr[i] }
                        }
                    }
                    let fn = norm2(fresh)
                    if fn < 1e-12 {
                        if !bestPairs.isEmpty && lastMaxRelRes < 1e-5 {
                            didConverge = true
                        }
                        break
                    }
                    var inv = 1.0 / fn
                    vDSP_vsmulD(fresh, 1, &inv, &fresh, 1, vDSP_Length(n))
                    q = fresh
                } else {
                    beta.append(b)
                    var inv = 1.0 / b
                    q = [Double](repeating: 0.0, count: n)
                    vDSP_vsmulD(w, 1, &inv, &q, 1, vDSP_Length(n))
                }
            }
            return (bestPairs, didConverge)
        }

        if Task.isCancelled {
            return CholeskyShiftSpectrumResult(
                converged: false, eigenvalues: [], eigenvectors: [], nNeg: -1,
                nNegIsLowerBound: false, sigma: sigma, failedShifts: failedShifts
            )
        }

        let pass1 = runPass(wantCount: kUse, lockedVecs: [], seed: 0xC401_E5C4_2026_1001)
        var found = pass1.pairs.filter { $0.val < 0.5 * fixedDiagCutoff }
        let converged = pass1.converged
        let negTol = 1e-10 * max(1.0, scale)

        // Bounded deflated multiplicity checks when negative modes exist, backoff occurred, or lowest modes are clustered.
        let needsMultiplicityCheck: Bool = {
            guard !Task.isCancelled && kUse > 1 && !found.isEmpty else { return false }
            if failedShifts > 0 { return true }
            if found.contains(where: { $0.val < -negTol }) { return true }
            let sorted = found.sorted { $0.val < $1.val }
            for i in 0..<(sorted.count - 1) {
                let tolClose = 5e-4 * max(1.0, abs(sorted[i].val))
                if abs(sorted[i + 1].val - sorted[i].val) < tolClose { return true }
            }
            return false
        }()
        if needsMultiplicityCheck {
            let maxRounds = min(4, kUse)
            for round in 0..<maxRounds {
                if Task.isCancelled { break }
                let extra = runPass(
                    wantCount: min(2, kUse),
                    lockedVecs: found.map(\.vec),
                    seed: 0xC401_E5C4_2026_1001 ^ (UInt64(round + 1) &* 0x9E37_79B9_7F4A_7C15)
                )
                let extraPhys = extra.pairs.filter { $0.val < 0.5 * fixedDiagCutoff }
                guard extra.converged && !extraPhys.isEmpty else { break }
                let sortedCur = found.sorted { $0.val < $1.val }
                let cutoff = sortedCur.count >= kUse ? sortedCur[kUse - 1].val : Double.infinity
                let bestNew = extraPhys.map(\.val).min() ?? Double.infinity
                found.append(contentsOf: extraPhys)
                if bestNew > cutoff + 1e-6 * max(1.0, abs(cutoff)) {
                    break
                }
            }
        }

        if Task.isCancelled {
            return CholeskyShiftSpectrumResult(
                converged: false, eigenvalues: [], eigenvectors: [], nNeg: -1,
                nNegIsLowerBound: false, sigma: sigma, failedShifts: failedShifts
            )
        }

        found.sort { $0.val < $1.val }
        let trimmed = Array(found.prefix(kUse))
        let outVals = trimmed.map(\.val)
        let outVecs = computeVectors ? trimmed.map(\.vec) : []

        let negCount = outVals.filter { $0 < -negTol }.count

        let nNeg: Int
        let nNegIsLowerBound: Bool
        if outVals.isEmpty {
            nNeg = -1
            nNegIsLowerBound = false
        } else if outVals.last! > -negTol || outVals.count >= freeAvail {
            nNeg = negCount
            nNegIsLowerBound = false
        } else if baseDeflate.isEmpty, let inertia = sparseInertia(K.withDiagonalShift(negTol)) {
            nNeg = inertia.negative
            nNegIsLowerBound = false
        } else {
            nNeg = negCount
            nNegIsLowerBound = true
        }

        return CholeskyShiftSpectrumResult(
            converged: converged && !outVals.isEmpty,
            eigenvalues: outVals,
            eigenvectors: outVecs,
            nNeg: nNeg,
            nNegIsLowerBound: nNegIsLowerBound,
            sigma: sigma,
            failedShifts: failedShifts
        )
    }

    /// Certified lower-bound shift-and-invert Lanczos with automatic Sylvester-inertia multiplicity
    /// deflation for the exact `k` smallest algebraic eigenpairs of `S` (including multiplicity >= 2 pairs).
    private static func smallestSparseEigenpairs(
        _ S: SparseSymmetricCSC,
        k: Int,
        computeVectors: Bool
    ) -> (values: [Double], vectors: [[Double]]) {
        let n = S.n
        guard n > 0, k > 0, S.values.allSatisfy(\.isFinite) else { return ([], []) }
        let kUse = min(k, n)

        // 1. Estimate lower bound and certify sigma < lambda_0(S) via LDLTTPP Sylvester inertia.
        // Keep initial margin independent of O(h^-4) diagScale so spectral separation stays crisp on fine meshes.
        let estMin = estimateMinEigenvaluePlainLanczos(S, steps: min(n, 16))
        var margin = max(0.1, 0.25 * abs(estMin))
        var sigma = estMin - margin
        var lastFailedSigma: Double? = nil

        var certifiedFactors: SparseOpaqueFactorization_Double? = nil
        for _ in 0..<28 {
            let shifted = S.withDiagonalShift(-sigma)
            if let factors = factorSparseLDLTTPP(shifted) {
                var nPos: Int32 = 0, nZero: Int32 = 0, nNeg: Int32 = 0
                if SparseGetInertia(factors, &nPos, &nZero, &nNeg) == 0 && nNeg == 0 && nZero == 0 {
                    certifiedFactors = factors
                    break
                }
                SparseCleanup(factors)
            }
            lastFailedSigma = sigma
            margin *= 3.0
            sigma = estMin - margin
        }

        // Last-resort certified bound: Gershgorin lower bound minus margin
        if certifiedFactors == nil {
            let gBound = S.gershgorinLowerBound()
            sigma = gBound - max(1.0, 0.1 * abs(gBound))
            let shifted = S.withDiagonalShift(-sigma)
            if let factors = factorSparseLDLTTPP(shifted) {
                var nPos: Int32 = 0, nZero: Int32 = 0, nNeg: Int32 = 0
                if SparseGetInertia(factors, &nPos, &nZero, &nNeg) == 0 && nNeg == 0 && nZero == 0 {
                    certifiedFactors = factors
                } else {
                    SparseCleanup(factors)
                }
            }
        }
        guard var factors = certifiedFactors else { return ([], []) }

        // If backoff pushed sigma far below lambda_0, tighten with up to 2 inertia bisection steps.
        if var hiBad = lastFailedSigma {
            for _ in 0..<2 {
                let mid = 0.5 * (sigma + hiBad)
                if let midFactors = factorSparseLDLTTPP(S.withDiagonalShift(-mid)) {
                    var nPos: Int32 = 0, nZero: Int32 = 0, nNeg: Int32 = 0
                    if SparseGetInertia(midFactors, &nPos, &nZero, &nNeg) == 0 && nNeg == 0 && nZero == 0 {
                        SparseCleanup(factors)
                        factors = midFactors
                        sigma = mid
                    } else {
                        SparseCleanup(midFactors)
                        hiBad = mid
                    }
                } else {
                    hiBad = mid
                }
            }
        }
        defer { SparseCleanup(factors) }

        let kInfNorm = max(1.0, S.infinityNorm())

        // Helper: one full-reorthogonalized Lanczos pass on T = (S - sigma*I)^{-1},
        // explicitly deflated orthogonal to `lockedVecs` so degenerate copies are found cleanly.
        func runDeflatedPass(
            wantCount: Int,
            lockedVecs: [[Double]],
            seed: UInt64
        ) -> [(val: Double, vec: [Double])] {
            let maxAvail = n - lockedVecs.count
            guard wantCount > 0, maxAvail > 0 else { return [] }
            let kPass = min(wantCount, maxAvail)
            let maxSteps = min(maxAvail, max(3 * kPass + 18, 36))
            let checkStart = min(maxSteps, max(2 * kPass + 8, 22))

            var rng = SplitMix64(state: seed)
            func makeOrthogonalStart() -> [Double]? {
                for _ in 0..<6 {
                    var v = makeDeterministicUnitVector(n: n, rng: &rng)
                    for _ in 0..<2 {
                        for lv in lockedVecs {
                            let c = dot(lv, v)
                            if c != 0.0 {
                                for i in 0..<n { v[i] -= c * lv[i] }
                            }
                        }
                    }
                    let vn = norm2(v)
                    if vn > 1e-12 {
                        var inv = 1.0 / vn
                        vDSP_vsmulD(v, 1, &inv, &v, 1, vDSP_Length(n))
                        return v
                    }
                }
                return nil
            }

            guard var q = makeOrthogonalStart() else { return [] }

            var Q: [[Double]] = []
            Q.reserveCapacity(maxSteps)
            var alpha: [Double] = []
            var beta: [Double] = []
            alpha.reserveCapacity(maxSteps)
            beta.reserveCapacity(maxSteps)

            var bestPairs: [(val: Double, vec: [Double])] = []

            for j in 0..<maxSteps {
                Q.append(q)
                guard var w = solveWithFactors(factors, rhs: q) else { return bestPairs }
                // Project out locked eigenvectors first so T stays restricted to lockedVecs^perp
                for lv in lockedVecs {
                    let c = dot(lv, w)
                    if c != 0.0 {
                        for i in 0..<n { w[i] -= c * lv[i] }
                    }
                }
                if j > 0 {
                    let bPrev = beta[j - 1]
                    let qPrev = Q[j - 1]
                    for i in 0..<n { w[i] -= bPrev * qPrev[i] }
                }
                let a = dot(q, w)
                alpha.append(a)
                for i in 0..<n { w[i] -= a * q[i] }

                // Double modified Gram-Schmidt full reorthogonalization against lockedVecs + Q[0...j]
                for _ in 0..<2 {
                    for lv in lockedVecs {
                        let c = dot(lv, w)
                        if c != 0.0 {
                            for i in 0..<n { w[i] -= c * lv[i] }
                        }
                    }
                    for r in 0...j {
                        let c = dot(Q[r], w)
                        if c != 0.0 {
                            let qr = Q[r]
                            for i in 0..<n { w[i] -= c * qr[i] }
                        }
                    }
                }

                let b = norm2(w)
                let isLastStep = (j == maxSteps - 1)
                let shouldCheck = isLastStep || b < 1e-13 || (j + 1 >= checkStart && ((j + 1 - checkStart) % 6 == 0))

                if shouldCheck {
                    let m = alpha.count
                    var d = alpha
                    var e = beta.prefix(max(0, m - 1)).map { $0 }
                    if e.isEmpty { e = [0.0] }
                    var z = [Double](repeating: 0.0, count: m * m)
                    let info: Int32
                    if m == 1 {
                        z[0] = 1.0
                        info = 0
                    } else {
                        info = d.withUnsafeMutableBufferPointer { dPtr in
                            e.withUnsafeMutableBufferPointer { ePtr in
                                z.withUnsafeMutableBufferPointer { zPtr in
                                    vc_dstev(Int32(m), dPtr.baseAddress!, ePtr.baseAddress!, zPtr.baseAddress!)
                                }
                            }
                        }
                    }
                    if info == 0 && m >= kPass {
                        var pairs: [(val: Double, vec: [Double])] = []
                        pairs.reserveCapacity(kPass)
                        var maxRelRes = 0.0
                        for idx in 0..<kPass {
                            let col = m - 1 - idx
                            let theta = d[col]
                            guard theta > 0 else {
                                maxRelRes = Double.infinity
                                break
                            }
                            let lam = sigma + 1.0 / theta

                            var v = [Double](repeating: 0.0, count: n)
                            let colBase = col * m
                            for r in 0..<m {
                                let coeff = z[colBase + r]
                                if coeff != 0.0 {
                                    let qr = Q[r]
                                    for i in 0..<n { v[i] += coeff * qr[i] }
                                }
                            }
                            let vn = norm2(v)
                            if vn > 0 {
                                var inv = 1.0 / vn
                                vDSP_vsmulD(v, 1, &inv, &v, 1, vDSP_Length(n))
                            }
                            pairs.append((val: lam, vec: v))

                            let kv = S.matVec(v)
                            var res2 = 0.0
                            for i in 0..<n {
                                let diff = kv[i] - lam * v[i]
                                res2 += diff * diff
                            }
                            let relRes = sqrt(res2) / max(1.0, abs(lam), 1e-3 * kInfNorm)
                            if relRes > maxRelRes { maxRelRes = relRes }
                        }
                        if pairs.count == kPass {
                            bestPairs = pairs
                            if maxRelRes < 1e-8 || isLastStep {
                                break
                            }
                        }
                    }
                }

                if isLastStep { break }

                if b < 1e-13 {
                    beta.append(0.0)
                    var fresh = makeDeterministicUnitVector(n: n, rng: &rng)
                    for _ in 0..<2 {
                        for lv in lockedVecs {
                            let c = dot(lv, fresh)
                            if c != 0.0 {
                                for i in 0..<n { fresh[i] -= c * lv[i] }
                            }
                        }
                        for r in 0...j {
                            let c = dot(Q[r], fresh)
                            let qr = Q[r]
                            for i in 0..<n { fresh[i] -= c * qr[i] }
                        }
                    }
                    let fn = norm2(fresh)
                    if fn < 1e-12 { break }
                    var inv = 1.0 / fn
                    vDSP_vsmulD(fresh, 1, &inv, &fresh, 1, vDSP_Length(n))
                    q = fresh
                } else {
                    beta.append(b)
                    var inv = 1.0 / b
                    q = [Double](repeating: 0.0, count: n)
                    vDSP_vsmulD(w, 1, &inv, &q, 1, vDSP_Length(n))
                }
            }

            return bestPairs
        }

        // Primary Lanczos pass
        var found = runDeflatedPass(wantCount: kUse, lockedVecs: [], seed: 0xA5C3_F00D_2026_7711)
        guard !found.isEmpty else { return ([], []) }

        // Multiplicity verification & deflation: check Sylvester inertia at the top of the found spectrum.
        // If degenerate copies (e.g. periodic O(2) sin/cos pairs or square-domain modes) were missed
        // by single-vector Krylov, run deflated Lanczos passes orthogonal to already-found eigenvectors.
        if kUse > 1 && found.count >= kUse {
            for passIdx in 1...min(4, kUse) {
                found.sort { $0.val < $1.val }
                let topVal = found[kUse - 1].val
                let tolCut = max(1e-6, 1e-5 * max(1.0, abs(topVal)))
                let cutoff = topVal - tolCut
                let foundBelow = found.reduce(0) { $0 + ($1.val < cutoff ? 1 : 0) }
                guard let inertia = sparseInertia(S.withDiagonalShift(-cutoff)) else { break }
                let missing = inertia.negative - foundBelow
                if missing <= 0 { break }

                let locked = found.map(\.vec)
                let extra = runDeflatedPass(
                    wantCount: min(missing + 1, kUse),
                    lockedVecs: locked,
                    seed: 0xA5C3_F00D_2026_7711 &+ UInt64(passIdx) &* 0x9E37_79B9_7F4A_7C15
                )
                guard !extra.isEmpty else { break }
                found.append(contentsOf: extra)
            }
        }

        found.sort { $0.val < $1.val }
        let trimmed = Array(found.prefix(kUse))
        let outVals = trimmed.map(\.val)
        let outVecs = computeVectors ? trimmed.map(\.vec) : []
        return (outVals, outVecs)
    }

    /// Certified lower-bound shift-and-invert Lanczos for the smallest generalized eigenvalue `lambda_min(K, S)`.
    private static func smallestSparseGeneralizedEigenvalue(
        _ K: SparseSymmetricCSC,
        metric S: SparseSymmetricCSC
    ) -> Double {
        let n = K.n
        guard n > 0, K.n == S.n, K.pattern == S.pattern,
              K.values.allSatisfy(\.isFinite), S.values.allSatisfy(\.isFinite) else {
            return .nan
        }

        // Estimate lower bound via a smooth probe vector (avoiding O(h^-2) diagonal-ratio overestimate!)
        var est = Double.infinity
        let probe = Array(repeating: 1.0 / sqrt(Double(n)), count: n)
        let sProbe = S.matVec(probe)
        let denomProbe = dot(probe, sProbe)
        if denomProbe > 1e-15 {
            est = dot(probe, K.matVec(probe)) / denomProbe
        }
        for i in 0..<n {
            let si = S.diagonal(i)
            if si > 1e-15 {
                let r = K.diagonal(i) / si
                if r < est { est = r }
            }
        }
        if !est.isFinite { est = 0.0 }

        var margin = max(0.5, 0.25 * abs(est))
        var sigma = est - margin
        var lastFailedSigma: Double? = nil
        var certifiedFactors: SparseOpaqueFactorization_Double? = nil

        for _ in 0..<28 {
            var shifted = K
            shifted.addScaled(S, scale: -sigma)
            if let factors = factorSparseLDLTTPP(shifted) {
                var nPos: Int32 = 0, nZero: Int32 = 0, nNeg: Int32 = 0
                if SparseGetInertia(factors, &nPos, &nZero, &nNeg) == 0 && nNeg == 0 && nZero == 0 {
                    certifiedFactors = factors
                    break
                }
                SparseCleanup(factors)
            }
            lastFailedSigma = sigma
            margin *= 3.0
            sigma = est - margin
        }
        guard var factors = certifiedFactors else { return .nan }

        // Tighten shift with up to 3 bisection steps if backoff occurred
        if var hiBad = lastFailedSigma {
            for _ in 0..<3 {
                let mid = 0.5 * (sigma + hiBad)
                var shifted = K
                shifted.addScaled(S, scale: -mid)
                if let midFactors = factorSparseLDLTTPP(shifted) {
                    var nPos: Int32 = 0, nZero: Int32 = 0, nNeg: Int32 = 0
                    if SparseGetInertia(midFactors, &nPos, &nZero, &nNeg) == 0 && nNeg == 0 && nZero == 0 {
                        SparseCleanup(factors)
                        factors = midFactors
                        sigma = mid
                    } else {
                        SparseCleanup(midFactors)
                        hiBad = mid
                    }
                } else {
                    hiBad = mid
                }
            }
        }
        defer { SparseCleanup(factors) }

        // S-orthonormal Lanczos on T = (K - sigma * S)^{-1} * S (symmetric in S-inner product!)
        let maxSteps = min(n, 48)
        let checkStart = min(maxSteps, 16)
        var rng = SplitMix64(state: 0xBEEF_1234_9876_CAFE)
        var q = makeDeterministicUnitVector(n: n, rng: &rng)
        var sq = S.matVec(q)
        let initNorm = sqrt(max(0.0, dot(q, sq)))
        guard initNorm > 1e-15 else { return .nan }
        do {
            var inv = 1.0 / initNorm
            vDSP_vsmulD(q, 1, &inv, &q, 1, vDSP_Length(n))
            vDSP_vsmulD(sq, 1, &inv, &sq, 1, vDSP_Length(n))
        }

        var Q: [[Double]] = []
        var SQ: [[Double]] = []
        var alpha: [Double] = []
        var beta: [Double] = []
        Q.reserveCapacity(maxSteps)
        SQ.reserveCapacity(maxSteps)
        var bestLam = Double.nan

        for j in 0..<maxSteps {
            Q.append(q)
            SQ.append(sq)
            guard var w = solveWithFactors(factors, rhs: sq) else { return .nan }
            if j > 0 {
                let bPrev = beta[j - 1]
                let qPrev = Q[j - 1]
                for i in 0..<n { w[i] -= bPrev * qPrev[i] }
            }
            let a = dot(sq, w)
            alpha.append(a)
            for i in 0..<n { w[i] -= a * q[i] }

            // Double S-reorthogonalization
            for _ in 0..<2 {
                for r in 0...j {
                    let c = dot(SQ[r], w)
                    if c != 0.0 {
                        let qr = Q[r]
                        for i in 0..<n { w[i] -= c * qr[i] }
                    }
                }
            }

            let sw = S.matVec(w)
            let b = sqrt(max(0.0, dot(w, sw)))
            let isLastStep = (j == maxSteps - 1)
            let shouldCheck = isLastStep || b < 1e-13 || (j + 1 >= checkStart && ((j + 1 - checkStart) % 6 == 0))

            if shouldCheck {
                let m = alpha.count
                var d = alpha
                var e = beta.prefix(max(0, m - 1)).map { $0 }
                if e.isEmpty { e = [0.0] }
                var z = [Double](repeating: 0.0, count: m * m)
                let info: Int32
                if m == 1 {
                    z[0] = 1.0
                    info = 0
                } else {
                    info = d.withUnsafeMutableBufferPointer { dPtr in
                        e.withUnsafeMutableBufferPointer { ePtr in
                            z.withUnsafeMutableBufferPointer { zPtr in
                                vc_dstev(Int32(m), dPtr.baseAddress!, ePtr.baseAddress!, zPtr.baseAddress!)
                            }
                        }
                    }
                }
                if info == 0, d[m - 1] > 0 {
                    let lam = sigma + 1.0 / d[m - 1]
                    bestLam = lam
                    // Reconstruct Ritz vector and verify generalized residual ||K v - lam S v||
                    var v = [Double](repeating: 0.0, count: n)
                    let colBase = (m - 1) * m
                    for r in 0..<m {
                        let coeff = z[colBase + r]
                        if coeff != 0.0 {
                            let qr = Q[r]
                            for i in 0..<n { v[i] += coeff * qr[i] }
                        }
                    }
                    let kv = K.matVec(v)
                    let sv = S.matVec(v)
                    var res2 = 0.0
                    var sv2 = 0.0
                    for i in 0..<n {
                        let diff = kv[i] - lam * sv[i]
                        res2 += diff * diff
                        sv2 += sv[i] * sv[i]
                    }
                    let relRes = sqrt(res2) / max(1e-12, max(1.0, abs(lam)) * sqrt(sv2))
                    if relRes < 1e-8 || isLastStep || b < 1e-13 {
                        return lam
                    }
                }
            }

            if b < 1e-13 || isLastStep { break }
            beta.append(b)
            var inv = 1.0 / b
            q = [Double](repeating: 0.0, count: n)
            sq = [Double](repeating: 0.0, count: n)
            vDSP_vsmulD(w, 1, &inv, &q, 1, vDSP_Length(n))
            vDSP_vsmulD(sw, 1, &inv, &sq, 1, vDSP_Length(n))
        }

        return bestLam
    }

    // MARK: - 3-Tier Sparse Bordered Keller Solver

    /// Solves the row-scaled bordered continuation linear system for a sparse symmetric `K`:
    ///   Tier 1: Fast block elimination via cached `LDLTTPP` + mandatory relative bordered residual check (< 1e-10).
    ///   Tier 2 (macOS 15.5+): Direct full-bordered sparse `LUTPP` with COLAMD (`SparseOrderDefault`) near folds.
    ///   Tier 3 (macOS 14.0+): Direct full-bordered sparse `QR` fallback.
    private static func solveBorderedSparse(
        K: SparseSymmetricCSC,
        Rmu: [Double],
        rowW: [Double],
        rowMu: Double,
        rhsW: [Double],
        rhsArc: Double,
        metricS: SymmetricStiffness?,
        active: [Int]?
    ) -> (dw: [Double], dmu: Double)? {
        let nFull = K.n
        guard nFull > 0,
              Rmu.count == nFull,
              rowW.count == nFull,
              rhsW.count == nFull,
              (metricS == nil || metricS!.n == nFull),
              K.values.allSatisfy(\.isFinite),
              Rmu.allSatisfy(\.isFinite),
              rowW.allSatisfy(\.isFinite),
              rhsW.allSatisfy(\.isFinite),
              rowMu.isFinite,
              rhsArc.isFinite else {
            return nil
        }

        let rwFull = metricS != nil ? metricS!.matVec(rowW) : rowW
        guard rwFull.allSatisfy(\.isFinite) else { return nil }

        let act: [Int]
        let useActive: Bool
        if let activeRaw = active {
            guard let normalized = normalizeActiveSubset(activeRaw, nFull: nFull) else { return nil }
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

        let KAct = useActive ? extractActiveSubmatrix(K, active: act) : K
        let rhsWAct = useActive ? act.map { rhsW[$0] } : rhsW
        let RmuAct = useActive ? act.map { Rmu[$0] } : Rmu
        let rwAct = useActive ? act.map { rwFull[$0] } : rwFull

        let diagMed = KAct.medianAbsDiagonal()
        let scale = diagMed > 1e-12 ? diagMed : 1.0

        // Tier 1: Fast block elimination with cached LDLTTPP + mandatory bordered residual check
        if let factors = factorSparseLDLTTPP(KAct) {
            defer { SparseCleanup(factors) }
            if let u = solveWithFactors(factors, rhs: rhsWAct),
               let v = solveWithFactors(factors, rhs: RmuAct) {
                let denom = rowMu - dot(rwAct, v)
                if denom.isFinite && abs(denom) > 1e-12 {
                    let dmu = (rhsArc - dot(rwAct, u)) / denom
                    if dmu.isFinite {
                        var dwAct = [Double](repeating: 0.0, count: na)
                        for i in 0..<na { dwAct[i] = u[i] - dmu * v[i] }
                        if dwAct.allSatisfy(\.isFinite) {
                            // Verify full bordered residual (catches fold cancellation immediately!)
                            let kDw = KAct.matVec(dwAct)
                            var maxRes = 0.0
                            var maxRhs = abs(scale * rhsArc)
                            var maxSol = abs(dmu)
                            for i in 0..<na {
                                let r = abs(kDw[i] + RmuAct[i] * dmu - rhsWAct[i])
                                if r > maxRes { maxRes = r }
                                let bi = abs(rhsWAct[i])
                                if bi > maxRhs { maxRhs = bi }
                                let xi = abs(dwAct[i])
                                if xi > maxSol { maxSol = xi }
                            }
                            let arcRes = abs(scale * (dot(rwAct, dwAct) + rowMu * dmu - rhsArc))
                            if arcRes > maxRes { maxRes = arcRes }
                            let kNorm = max(1.0, KAct.infinityNorm())
                            let relRes = maxRes / max(1e-15, kNorm * maxSol + maxRhs)
                            if relRes < 1e-10 {
                                var dwFull = [Double](repeating: 0.0, count: nFull)
                                if useActive {
                                    for (idx, orig) in act.enumerated() { dwFull[orig] = dwAct[idx] }
                                } else {
                                    dwFull = dwAct
                                }
                                return (dwFull, dmu)
                            }
                        }
                    }
                }
            }
        }

        // Tier 2 / Tier 3: Direct full-bordered (na+1)x(na+1) CSC solve (handles exact folds & singular K)
        return solveFullBorderedSparseDirect(
            KAct: KAct,
            RmuAct: RmuAct,
            rwAct: rwAct,
            rowMu: rowMu,
            rhsWAct: rhsWAct,
            rhsArc: rhsArc,
            scale: scale,
            active: act,
            useActive: useActive,
            nFull: nFull
        )
    }

    private static func solveFullBorderedSparseDirect(
        KAct: SparseSymmetricCSC,
        RmuAct: [Double],
        rwAct: [Double],
        rowMu: Double,
        rhsWAct: [Double],
        rhsArc: Double,
        scale: Double,
        active: [Int],
        useActive: Bool,
        nFull: Int
    ) -> (dw: [Double], dmu: Double)? {
        let na = KAct.n
        let m = na + 1

        // Expand symmetric upper-triangle CSC KAct into full unsymmetric CSC + border row & column
        var colRows = Array(repeating: [Int](), count: m)
        var colVals = Array(repeating: [Double](), count: m)

        let cs = KAct.pattern.colStarts
        let ri = KAct.pattern.rowIndices
        for j in 0..<na {
            for k in cs[j]..<cs[j + 1] {
                let i = Int(ri[k])
                let v = KAct.values[k]
                colRows[j].append(i)
                colVals[j].append(v)
                if i != j {
                    colRows[i].append(j)
                    colVals[i].append(v)
                }
            }
        }
        // Bottom border row (row na) across columns 0..<na
        for j in 0..<na {
            let rv = scale * rwAct[j]
            if rv != 0.0 {
                colRows[j].append(na)
                colVals[j].append(rv)
            }
        }
        // Rightmost border column (col na)
        for i in 0..<na {
            if RmuAct[i] != 0.0 {
                colRows[na].append(i)
                colVals[na].append(RmuAct[i])
            }
        }
        colRows[na].append(na)
        colVals[na].append(scale * rowMu)

        // Build sorted CSC arrays
        var colStarts: [Int] = []
        colStarts.reserveCapacity(m + 1)
        var rowIndices: [Int32] = []
        var values: [Double] = []
        colStarts.append(0)
        for j in 0..<m {
            let pairs = zip(colRows[j], colVals[j]).sorted { $0.0 < $1.0 }
            for (r, v) in pairs {
                rowIndices.append(Int32(r))
                values.append(v)
            }
            colStarts.append(values.count)
        }

        var rhs = [Double](repeating: 0.0, count: m)
        for i in 0..<na { rhs[i] = rhsWAct[i] }
        rhs[na] = scale * rhsArc
        var sol = [Double](repeating: 0.0, count: m)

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
                            let mat = SparseMatrix_Double(structure: structure, data: valPtr.baseAddress!)
                            let sfopts = SparseSymbolicFactorOptions(
                                control: SparseDefaultControl,
                                orderMethod: SparseOrderCOLAMD, // Single-threaded COLAMD avoids MT-METIS race in libSparse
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
                            let bVec = DenseVector_Double(count: Int32(m), data: rhsPtr.baseAddress!)
                            let xVec = DenseVector_Double(count: Int32(m), data: solPtr.baseAddress!)

                            sparseDirectLULock.lock()
                            defer { sparseDirectLULock.unlock() }
                            if #available(macOS 15.5, *) {
                                let factors = SparseFactor(SparseFactorizationLUTPP, mat, sfopts, nfopts)
                                defer { SparseCleanup(factors) }
                                if factors.status == SparseStatusOK {
                                    SparseSolve(factors, bVec, xVec)
                                    var allFin = true
                                    for idx in 0..<m {
                                        if !solPtr[idx].isFinite { allFin = false; break }
                                    }
                                    if allFin { return true }
                                    for idx in 0..<m { solPtr[idx] = 0.0 }
                                }
                            }
                            let qrFactors = SparseFactor(SparseFactorizationQR, mat, sfopts, nfopts)
                            defer { SparseCleanup(qrFactors) }
                            guard qrFactors.status == SparseStatusOK else { return false }
                            SparseSolve(qrFactors, bVec, xVec)
                            return true
                        }
                    }
                }
            }
        }

        guard ok, sol.allSatisfy(\.isFinite) else { return nil }
        let dwAct = Array(sol.prefix(na))
        let dmu = sol[na]
        // Verify full bordered residual so rank-deficient QR/LUTPP solutions cannot silently poison Newton
        let kDw = KAct.matVec(dwAct)
        var maxRes = 0.0
        var maxRhs = abs(scale * rhsArc)
        var maxSol = abs(dmu)
        for i in 0..<na {
            let r = abs(kDw[i] + RmuAct[i] * dmu - rhsWAct[i])
            if r > maxRes { maxRes = r }
            let bi = abs(rhsWAct[i])
            if bi > maxRhs { maxRhs = bi }
            let xi = abs(dwAct[i])
            if xi > maxSol { maxSol = xi }
        }
        let arcRes = abs(scale * (dot(rwAct, dwAct) + rowMu * dmu - rhsArc))
        if arcRes > maxRes { maxRes = arcRes }
        let kNorm = max(1.0, KAct.infinityNorm())
        let relRes = maxRes / max(1e-15, kNorm * maxSol + maxRhs)
        guard relRes < 1e-6 else { return nil }

        var dwFull = [Double](repeating: 0.0, count: nFull)
        if useActive {
            for (idx, orig) in active.enumerated() { dwFull[orig] = dwAct[idx] }
        } else {
            dwFull = dwAct
        }
        return (dwFull, dmu)
    }
}

// MARK: - Sparse Rectangular CSC (for off-diagonal coupling block K_uα)

/// Immutable column-compressed sparsity pattern for a rectangular matrix `A` (`nRows × nCols`),
/// with strictly deduplicated, ascending-sorted row indices per column and a flat element-to-value
/// scatter table (`elemOffsets`, `elemScatter`) for fast O(nnz) matrix assembly.
public struct SparseRectangularPattern: Sendable {
    public let nRows: Int
    public let nCols: Int
    public let colPtr: [Int]
    public let rowIdx: [Int]
    public let elemOffsets: [Int]
    public let elemScatter: [Int]

    public var nnz: Int { rowIdx.count }

    public init(
        nRows: Int,
        nCols: Int,
        elementEntries: [[(row: Int, col: Int)]]
    ) {
        self.nRows = max(0, nRows)
        self.nCols = max(0, nCols)
        guard self.nRows > 0 && self.nCols > 0 else {
            self.colPtr = [Int](repeating: 0, count: self.nCols + 1)
            self.rowIdx = []
            var offs = [Int](repeating: 0, count: elementEntries.count + 1)
            var cur = 0
            for (ei, entries) in elementEntries.enumerated() {
                cur += entries.count
                offs[ei + 1] = cur
            }
            self.elemOffsets = offs
            self.elemScatter = [Int](repeating: -1, count: cur)
            return
        }

        // 1. Bucket candidate rows per column
        var buckets = [[Int]](repeating: [], count: self.nCols)
        var totalEntries = 0
        for entries in elementEntries {
            totalEntries += entries.count
            for e in entries {
                if e.row >= 0 && e.row < self.nRows && e.col >= 0 && e.col < self.nCols {
                    buckets[e.col].append(e.row)
                }
            }
        }

        // 2. Sort and deduplicate each column's row indices ascending
        var cp = [Int](repeating: 0, count: self.nCols + 1)
        var ri: [Int] = []
        ri.reserveCapacity(totalEntries)
        for c in 0..<self.nCols {
            var colRows = buckets[c]
            if colRows.count > 1 {
                colRows.sort()
                var write = 1
                for read in 1..<colRows.count {
                    if colRows[read] != colRows[write - 1] {
                        colRows[write] = colRows[read]
                        write += 1
                    }
                }
                if write < colRows.count {
                    colRows.removeSubrange(write..<colRows.count)
                }
            }
            ri.append(contentsOf: colRows)
            cp[c + 1] = ri.count
        }
        self.colPtr = cp
        self.rowIdx = ri

        // 3. Populate flat scatter table via binary search into each column's sorted slice
        var offs = [Int](repeating: 0, count: elementEntries.count + 1)
        var scatter = [Int](repeating: -1, count: totalEntries)
        var cursor = 0
        for (ei, entries) in elementEntries.enumerated() {
            for e in entries {
                if e.row >= 0 && e.row < self.nRows && e.col >= 0 && e.col < self.nCols {
                    var lo = cp[e.col]
                    var hi = cp[e.col + 1] - 1
                    var found = -1
                    while lo <= hi {
                        let mid = (lo + hi) >> 1
                        let rv = ri[mid]
                        if rv == e.row {
                            found = mid
                            break
                        } else if rv < e.row {
                            lo = mid + 1
                        } else {
                            hi = mid - 1
                        }
                    }
                    scatter[cursor] = found
                }
                cursor += 1
            }
            offs[ei + 1] = cursor
        }
        self.elemOffsets = offs
        self.elemScatter = scatter
    }
}

/// Rectangular matrix in Compressed Sparse Column (CSC) format supporting fast `A * x` and `A^T * u`.
public struct SparseRectangularCSC: Sendable {
    public let pattern: SparseRectangularPattern
    public var values: [Double]

    public init(pattern: SparseRectangularPattern, values: [Double]) {
        precondition(values.count == pattern.nnz)
        self.pattern = pattern
        self.values = values
    }

    /// Compute `y = A * x` (`x.count == nCols`, returns length `nRows`).
    public func matVec(_ x: [Double]) -> [Double] {
        precondition(x.count == pattern.nCols)
        var y = [Double](repeating: 0.0, count: pattern.nRows)
        guard pattern.nRows > 0 && pattern.nCols > 0 && pattern.nnz > 0 else { return y }
        let cp = pattern.colPtr
        let ri = pattern.rowIdx
        for c in 0..<pattern.nCols {
            let xc = x[c]
            if xc == 0.0 { continue }
            let start = cp[c]
            let end = cp[c + 1]
            for idx in start..<end {
                y[ri[idx]] += values[idx] * xc
            }
        }
        return y
    }

    /// Compute `y = A^T * u` (`u.count == nRows`, returns length `nCols`).
    public func transposeMatVec(_ u: [Double]) -> [Double] {
        precondition(u.count == pattern.nRows)
        return transposeMatVecPrefix(u, prefixCount: pattern.nRows)
    }

    /// Compute `y = A^T * u[0..<prefixCount]` without copying `u` (for 5-DOF Bilayer `uMech = [uFilm; uSub]`).
    public func transposeMatVecPrefix(_ u: [Double], prefixCount: Int) -> [Double] {
        precondition(prefixCount == pattern.nRows && u.count >= prefixCount)
        var y = [Double](repeating: 0.0, count: pattern.nCols)
        guard pattern.nRows > 0 && pattern.nCols > 0 && pattern.nnz > 0 else { return y }
        let cp = pattern.colPtr
        let ri = pattern.rowIdx
        for c in 0..<pattern.nCols {
            let start = cp[c]
            let end = cp[c + 1]
            var acc = 0.0
            for idx in start..<end {
                acc += values[idx] * u[ri[idx]]
            }
            y[c] = acc
        }
        return y
    }
}
