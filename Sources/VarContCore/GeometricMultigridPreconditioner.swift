import Foundation
import Accelerate

// MARK: - Structured 9-Point Stencil Galerkin Geometric Multigrid (O(N))

/// Axis-wise 1D linear prolongation table `(f -> cL, wL, cR, wR)` and reverse coarse support
/// for arbitrary structured grid sizes (periodic or non-periodic).
struct AxisCoarsening1D: Sendable {
    let nFine: Int
    let nCoarse: Int
    let periodic: Bool
    /// Fine index mapped to each coarse node (`strictly increasing`).
    let coarseToFine: [Int]
    /// For each fine index `f in 0..<nFine`, linear interpolation `(cL, wL, cR, wR)` with `wL + wR == 1`.
    let prolongLeft: [Int]
    let prolongRight: [Int]
    let prolongWLeft: [Double]
    let prolongWRight: [Double]
    /// Flattened reverse support: for each coarse `c`, range `supportOffsets[c] ..< supportOffsets[c+1]`
    /// into `supportFine` and `supportWeight`.
    let supportOffsets: [Int]
    let supportFine: [Int]
    let supportWeight: [Double]

    init(identity nFine: Int, periodic: Bool) {
        self.nFine = nFine
        self.nCoarse = nFine
        self.periodic = periodic
        self.coarseToFine = Array(0..<nFine)
        self.prolongLeft = Array(0..<nFine)
        self.prolongRight = Array(0..<nFine)
        self.prolongWLeft = [Double](repeating: 1.0, count: nFine)
        self.prolongWRight = [Double](repeating: 0.0, count: nFine)
        self.supportOffsets = Array(0...nFine)
        self.supportFine = Array(0..<nFine)
        self.supportWeight = [Double](repeating: 1.0, count: nFine)
    }

    init(nFine: Int, periodic: Bool) {
        self.nFine = nFine
        self.periodic = periodic

        var c2f: [Int] = []
        if periodic {
            var idx = 0
            while idx < nFine {
                c2f.append(idx)
                idx += 2
            }
            // If odd nFine >= 5, last node nFine - 1 sits adjacent to 0; drop it if count >= 4 so intervals >= 1..3 cleanly wrap
            if nFine % 2 == 1 && c2f.count >= 4 {
                c2f.removeLast()
            }
        } else {
            var idx = 0
            while idx < nFine {
                c2f.append(idx)
                idx += 2
            }
            if c2f.last != nFine - 1 {
                c2f.append(nFine - 1)
            }
        }
        self.coarseToFine = c2f
        self.nCoarse = c2f.count

        var pL = [Int](repeating: 0, count: nFine)
        var pR = [Int](repeating: 0, count: nFine)
        var wL = [Double](repeating: 1.0, count: nFine)
        var wR = [Double](repeating: 0.0, count: nFine)

        let nc = c2f.count
        var cPtr = 0
        for f in 0..<nFine {
            while cPtr + 1 < nc && c2f[cPtr + 1] <= f {
                cPtr += 1
            }
            if f == c2f[cPtr] {
                pL[f] = cPtr
                pR[f] = cPtr
                wL[f] = 1.0
                wR[f] = 0.0
            } else if cPtr + 1 < nc {
                let f0 = c2f[cPtr]
                let f1 = c2f[cPtr + 1]
                let t = Double(f - f0) / Double(f1 - f0)
                pL[f] = cPtr
                pR[f] = cPtr + 1
                wL[f] = 1.0 - t
                wR[f] = t
            } else {
                // Periodic tail wrap between last coarse node c2f[nc - 1] and nFine (wrapped to 0)
                let f0 = c2f[nc - 1]
                let f1 = nFine
                let t = Double(f - f0) / Double(f1 - f0)
                pL[f] = nc - 1
                pR[f] = 0
                wL[f] = 1.0 - t
                wR[f] = t
            }
        }
        self.prolongLeft = pL
        self.prolongRight = pR
        self.prolongWLeft = wL
        self.prolongWRight = wR

        var buckets = [[(Int, Double)]](repeating: [], count: nc)
        for f in 0..<nFine {
            let cl = pL[f]
            let cr = pR[f]
            let wl = wL[f]
            let wr = wR[f]
            if wl != 0.0 {
                buckets[cl].append((f, wl))
            }
            if cr != cl && wr != 0.0 {
                buckets[cr].append((f, wr))
            }
        }
        var off = [Int](repeating: 0, count: nc + 1)
        var sFine: [Int] = []
        var sWeight: [Double] = []
        for c in 0..<nc {
            off[c] = sFine.count
            for (f, w) in buckets[c] {
                sFine.append(f)
                sWeight.append(w)
            }
        }
        off[nc] = sFine.count
        self.supportOffsets = off
        self.supportFine = sFine
        self.supportWeight = sWeight
    }
}

/// Symmetric 9-point structured grid level storing 5 `d x d` blocks per node:
/// `k = 0: (0,0), 1: (+1,0), 2: (0,+1), 3: (+1,+1), 4: (+1,-1)`.
final class StructuredStencilLevel: @unchecked Sendable {
    let nxNodes: Int
    let nyNodes: Int
    let nNodes: Int
    let periodicX: Bool
    let periodicY: Bool
    let d: Int
    let dd: Int
    /// `count == nNodes * 5 * d * d`.
    var blocks: [Double]
    /// `count == nNodes * d`. True iff DOF is active (not fixed/Dirichlet).
    var activeMask: [Bool]
    /// `d x d` exact inverse of diagonal block at each node (`count == nNodes * d * d`).
    var diagInv: [Double]
    /// Degree-3 Chebyshev smoother step sizes `(omega_0, omega_1, omega_2)`.
    var chebOmega: (Double, Double, Double) = (1.0, 1.0, 1.0)
    var totalActiveDOFs: Int = 0

    init(nxNodes: Int, nyNodes: Int, periodicX: Bool, periodicY: Bool, d: Int) {
        self.nxNodes = nxNodes
        self.nyNodes = nyNodes
        self.nNodes = nxNodes * nyNodes
        self.periodicX = periodicX
        self.periodicY = periodicY
        self.d = d
        self.dd = d * d
        self.blocks = [Double](repeating: 0.0, count: nNodes * 5 * d * d)
        self.activeMask = [Bool](repeating: true, count: nNodes * d)
        self.diagInv = [Double](repeating: 0.0, count: nNodes * d * d)
    }

    @inline(__always)
    func neighborNode(ix: Int, iy: Int, dx: Int, dy: Int) -> Int {
        var nx = ix + dx
        var ny = iy + dy
        if periodicX {
            if nx < 0 { nx += nxNodes } else if nx >= nxNodes { nx -= nxNodes }
        } else if nx < 0 || nx >= nxNodes {
            return -1
        }
        if periodicY {
            if ny < 0 { ny += nyNodes } else if ny >= nyNodes { ny -= nyNodes }
        } else if ny < 0 || ny >= nyNodes {
            return -1
        }
        return nx * nyNodes + ny
    }

    /// Copy `d x d` matrix block coupling `u = (ix, iy)` to `(ix + dx, iy + dy)` into `out` (row-major `d x d`),
    /// returning whether neighbor exists within domain bounds.
    @inline(__always)
    func loadBlock9Pt(
        blocksPtr: UnsafePointer<Double>,
        u: Int,
        ix: Int,
        iy: Int,
        dx: Int,
        dy: Int,
        into out: UnsafeMutablePointer<Double>
    ) -> Int {
        let v = (dx == 0 && dy == 0) ? u : neighborNode(ix: ix, iy: iy, dx: dx, dy: dy)
        guard v >= 0 else { return -1 }

        let srcNode: Int
        let kOff: Int
        let transposed: Bool
        if dx == 0 && dy == 0 {
            srcNode = u; kOff = 0; transposed = false
        } else if dx == 1 && dy == 0 {
            srcNode = u; kOff = 1; transposed = false
        } else if dx == 0 && dy == 1 {
            srcNode = u; kOff = 2; transposed = false
        } else if dx == 1 && dy == 1 {
            srcNode = u; kOff = 3; transposed = false
        } else if dx == 1 && dy == -1 {
            srcNode = u; kOff = 4; transposed = false
        } else if dx == -1 && dy == 0 {
            srcNode = v; kOff = 1; transposed = true
        } else if dx == 0 && dy == -1 {
            srcNode = v; kOff = 2; transposed = true
        } else if dx == -1 && dy == -1 {
            srcNode = v; kOff = 3; transposed = true
        } else {
            // dx == -1 && dy == 1
            srcNode = v; kOff = 4; transposed = true
        }

        let bPtr = blocksPtr + (srcNode * 5 + kOff) * dd
        if !transposed {
            for i in 0..<dd { out[i] = bPtr[i] }
        } else {
            for r in 0..<d {
                for c in 0..<d {
                    out[r * d + c] = bPtr[c * d + r]
                }
            }
        }
        return v
    }

    @inline(__always)
    private static func addBlockMul(
        d: Int,
        bPtr: UnsafePointer<Double>,
        transposed: Bool,
        xPtr: UnsafePointer<Double>,
        yPtr: UnsafeMutablePointer<Double>
    ) {
        switch d {
        case 1:
            yPtr[0] += bPtr[0] * xPtr[0]
        case 2:
            let x0 = xPtr[0], x1 = xPtr[1]
            if !transposed {
                yPtr[0] += bPtr[0] * x0 + bPtr[1] * x1
                yPtr[1] += bPtr[2] * x0 + bPtr[3] * x1
            } else {
                yPtr[0] += bPtr[0] * x0 + bPtr[2] * x1
                yPtr[1] += bPtr[1] * x0 + bPtr[3] * x1
            }
        default:
            for r in 0..<d {
                var sum = 0.0
                if !transposed {
                    let row = r * d
                    for c in 0..<d { sum += bPtr[row + c] * xPtr[c] }
                } else {
                    for c in 0..<d { sum += bPtr[c * d + r] * xPtr[c] }
                }
                yPtr[r] += sum
            }
        }
    }

    /// Compute `y = A * x` on nodal arrays of length `nNodes * d`.
    func matVec(_ x: [Double], into y: inout [Double]) {
        let count = nNodes * d
        if y.count != count { y = [Double](repeating: 0.0, count: count) }
        let nx = nxNodes, ny = nyNodes, dLoc = d, ddLoc = dd
        let perX = periodicX, perY = periodicY

        x.withUnsafeBufferPointer { xBuf in
            y.withUnsafeMutableBufferPointer { yBuf in
                blocks.withUnsafeBufferPointer { bBuf in
                    activeMask.withUnsafeBufferPointer { mBuf in
                        nonisolated(unsafe) let xp = xBuf.baseAddress!
                        nonisolated(unsafe) let yp = yBuf.baseAddress!
                        nonisolated(unsafe) let bp = bBuf.baseAddress!
                        nonisolated(unsafe) let mp = mBuf.baseAddress!

                        let processStrip: @Sendable (Int) -> Void = { ix in
                            let xm1 = ix > 0 ? ix - 1 : (perX ? nx - 1 : -1)
                            let xp1 = ix + 1 < nx ? ix + 1 : (perX ? 0 : -1)

                            for iy in 0..<ny {
                                let u = ix * ny + iy
                                let uBase = u * dLoc
                                let ym1 = iy > 0 ? iy - 1 : (perY ? ny - 1 : -1)
                                let yp1 = iy + 1 < ny ? iy + 1 : (perY ? 0 : -1)

                                switch dLoc {
                                case 1:
                                    if !mp[u] { yp[u] = 0.0; continue }
                                    var acc0 = bp[u * 5] * xp[u]
                                    if xp1 >= 0 { acc0 += bp[u * 5 + 1] * xp[xp1 * ny + iy] }
                                    if yp1 >= 0 { acc0 += bp[u * 5 + 2] * xp[ix * ny + yp1] }
                                    if xp1 >= 0 && yp1 >= 0 { acc0 += bp[u * 5 + 3] * xp[xp1 * ny + yp1] }
                                    if xp1 >= 0 && ym1 >= 0 { acc0 += bp[u * 5 + 4] * xp[xp1 * ny + ym1] }
                                    if xm1 >= 0 {
                                        let v = xm1 * ny + iy
                                        acc0 += bp[v * 5 + 1] * xp[v]
                                    }
                                    if ym1 >= 0 {
                                        let v = ix * ny + ym1
                                        acc0 += bp[v * 5 + 2] * xp[v]
                                    }
                                    if xm1 >= 0 && ym1 >= 0 {
                                        let v = xm1 * ny + ym1
                                        acc0 += bp[v * 5 + 3] * xp[v]
                                    }
                                    if xm1 >= 0 && yp1 >= 0 {
                                        let v = xm1 * ny + yp1
                                        acc0 += bp[v * 5 + 4] * xp[v]
                                    }
                                    yp[u] = acc0
                                case 2:
                                    let yu = yp + uBase
                                    yu[0] = 0.0; yu[1] = 0.0
                                    let baseU = u * 5 * 4
                                    Self.addBlockMul(d: 2, bPtr: bp + baseU, transposed: false, xPtr: xp + uBase, yPtr: yu)
                                    if xp1 >= 0 {
                                        Self.addBlockMul(d: 2, bPtr: bp + baseU + 4, transposed: false, xPtr: xp + (xp1 * ny + iy) * 2, yPtr: yu)
                                    }
                                    if yp1 >= 0 {
                                        Self.addBlockMul(d: 2, bPtr: bp + baseU + 8, transposed: false, xPtr: xp + (ix * ny + yp1) * 2, yPtr: yu)
                                    }
                                    if xp1 >= 0 && yp1 >= 0 {
                                        Self.addBlockMul(d: 2, bPtr: bp + baseU + 12, transposed: false, xPtr: xp + (xp1 * ny + yp1) * 2, yPtr: yu)
                                    }
                                    if xp1 >= 0 && ym1 >= 0 {
                                        Self.addBlockMul(d: 2, bPtr: bp + baseU + 16, transposed: false, xPtr: xp + (xp1 * ny + ym1) * 2, yPtr: yu)
                                    }
                                    if xm1 >= 0 {
                                        let v = xm1 * ny + iy
                                        Self.addBlockMul(d: 2, bPtr: bp + (v * 5 + 1) * 4, transposed: true, xPtr: xp + v * 2, yPtr: yu)
                                    }
                                    if ym1 >= 0 {
                                        let v = ix * ny + ym1
                                        Self.addBlockMul(d: 2, bPtr: bp + (v * 5 + 2) * 4, transposed: true, xPtr: xp + v * 2, yPtr: yu)
                                    }
                                    if xm1 >= 0 && ym1 >= 0 {
                                        let v = xm1 * ny + ym1
                                        Self.addBlockMul(d: 2, bPtr: bp + (v * 5 + 3) * 4, transposed: true, xPtr: xp + v * 2, yPtr: yu)
                                    }
                                    if xm1 >= 0 && yp1 >= 0 {
                                        let v = xm1 * ny + yp1
                                        Self.addBlockMul(d: 2, bPtr: bp + (v * 5 + 4) * 4, transposed: true, xPtr: xp + v * 2, yPtr: yu)
                                    }
                                    if !mp[uBase] { yu[0] = 0.0 }
                                    if !mp[uBase + 1] { yu[1] = 0.0 }
                                default:
                                    let yu = yp + uBase
                                    for c in 0..<dLoc { yu[c] = 0.0 }
                                    let baseU = u * 5 * ddLoc
                                    Self.addBlockMul(d: dLoc, bPtr: bp + baseU, transposed: false, xPtr: xp + uBase, yPtr: yu)
                                    if xp1 >= 0 {
                                        Self.addBlockMul(d: dLoc, bPtr: bp + baseU + ddLoc, transposed: false, xPtr: xp + (xp1 * ny + iy) * dLoc, yPtr: yu)
                                    }
                                    if yp1 >= 0 {
                                        Self.addBlockMul(d: dLoc, bPtr: bp + baseU + 2 * ddLoc, transposed: false, xPtr: xp + (ix * ny + yp1) * dLoc, yPtr: yu)
                                    }
                                    if xp1 >= 0 && yp1 >= 0 {
                                        Self.addBlockMul(d: dLoc, bPtr: bp + baseU + 3 * ddLoc, transposed: false, xPtr: xp + (xp1 * ny + yp1) * dLoc, yPtr: yu)
                                    }
                                    if xp1 >= 0 && ym1 >= 0 {
                                        Self.addBlockMul(d: dLoc, bPtr: bp + baseU + 4 * ddLoc, transposed: false, xPtr: xp + (xp1 * ny + ym1) * dLoc, yPtr: yu)
                                    }
                                    if xm1 >= 0 {
                                        let v = xm1 * ny + iy
                                        Self.addBlockMul(d: dLoc, bPtr: bp + (v * 5 + 1) * ddLoc, transposed: true, xPtr: xp + v * dLoc, yPtr: yu)
                                    }
                                    if ym1 >= 0 {
                                        let v = ix * ny + ym1
                                        Self.addBlockMul(d: dLoc, bPtr: bp + (v * 5 + 2) * ddLoc, transposed: true, xPtr: xp + v * dLoc, yPtr: yu)
                                    }
                                    if xm1 >= 0 && ym1 >= 0 {
                                        let v = xm1 * ny + ym1
                                        Self.addBlockMul(d: dLoc, bPtr: bp + (v * 5 + 3) * ddLoc, transposed: true, xPtr: xp + v * dLoc, yPtr: yu)
                                    }
                                    if xm1 >= 0 && yp1 >= 0 {
                                        let v = xm1 * ny + yp1
                                        Self.addBlockMul(d: dLoc, bPtr: bp + (v * 5 + 4) * ddLoc, transposed: true, xPtr: xp + v * dLoc, yPtr: yu)
                                    }
                                    for c in 0..<dLoc where !mp[uBase + c] { yu[c] = 0.0 }
                                }
                            }
                        }

                        if nNodes >= 2048 && nx >= 4 {
                            DispatchQueue.concurrentPerform(iterations: nx, execute: processStrip)
                        } else {
                            for ix in 0..<nx { processStrip(ix) }
                        }
                    }
                }
            }
        }
    }

    @inline(__always)
    func applyDiagInvAdd(_ r: [Double], scale: Double, into x: inout [Double]) {
        let nN = nNodes, dLoc = d, ddLoc = dd
        r.withUnsafeBufferPointer { rBuf in
            x.withUnsafeMutableBufferPointer { xBuf in
                diagInv.withUnsafeBufferPointer { diBuf in
                    activeMask.withUnsafeBufferPointer { mBuf in
                        nonisolated(unsafe) let rp = rBuf.baseAddress!
                        nonisolated(unsafe) let xp = xBuf.baseAddress!
                        nonisolated(unsafe) let dip = diBuf.baseAddress!
                        nonisolated(unsafe) let mp = mBuf.baseAddress!
                        let runChunk: @Sendable (Int, Int) -> Void = { uStart, uEnd in
                            switch dLoc {
                            case 1:
                                for u in uStart..<uEnd where mp[u] {
                                    xp[u] += scale * dip[u] * rp[u]
                                }
                            case 2:
                                for u in uStart..<uEnd {
                                    let b = u * 2
                                    let d0 = dip + u * 4
                                    if mp[b] { xp[b] += scale * (d0[0] * rp[b] + d0[1] * rp[b + 1]) }
                                    if mp[b + 1] { xp[b + 1] += scale * (d0[2] * rp[b] + d0[3] * rp[b + 1]) }
                                }
                            default:
                                for u in uStart..<uEnd {
                                    let b = u * dLoc
                                    let d0 = dip + u * ddLoc
                                    for row in 0..<dLoc where mp[b + row] {
                                        var s = 0.0
                                        for col in 0..<dLoc {
                                            s += d0[row * dLoc + col] * rp[b + col]
                                        }
                                        xp[b + row] += scale * s
                                    }
                                }
                            }
                        }
                        if nN >= 4096 {
                            let chunks = min(8, max(2, nN / 2048))
                            let step = (nN + chunks - 1) / chunks
                            DispatchQueue.concurrentPerform(iterations: chunks) { cid in
                                let u0 = cid * step
                                let u1 = min(nN, u0 + step)
                                if u0 < u1 { runChunk(u0, u1) }
                            }
                        } else {
                            runChunk(0, nN)
                        }
                    }
                }
            }
        }
    }

    func prepareSmoother() {
        var countAct = 0
        for flag in activeMask where flag { countAct += 1 }
        totalActiveDOFs = countAct

        // 1. Clamp inactive diagonal slots to 1.0 and invert active d x d nodal blocks via exact Cholesky.
        for u in 0..<nNodes {
            let mBase = u * d
            let dBase = (u * 5) * dd
            let diBase = u * dd

            for r in 0..<d where !activeMask[mBase + r] {
                for c in 0..<d {
                    blocks[dBase + r * d + c] = (r == c) ? 1.0 : 0.0
                    blocks[dBase + c * d + r] = (r == c) ? 1.0 : 0.0
                }
            }

            if d == 1 {
                let diagVal = blocks[dBase]
                diagInv[diBase] = (activeMask[mBase] && diagVal > 1e-30) ? (1.0 / diagVal) : 0.0
            } else if d == 2 {
                let a00 = blocks[dBase], a01 = blocks[dBase + 1], a11 = blocks[dBase + 3]
                let det = a00 * a11 - a01 * a01
                if det > 1e-30 && a00 > 1e-30 {
                    let invDet = 1.0 / det
                    diagInv[diBase + 0] = activeMask[mBase] ? a11 * invDet : 0.0
                    diagInv[diBase + 1] = (activeMask[mBase] && activeMask[mBase + 1]) ? -a01 * invDet : 0.0
                    diagInv[diBase + 2] = diagInv[diBase + 1]
                    diagInv[diBase + 3] = activeMask[mBase + 1] ? a00 * invDet : 0.0
                } else {
                    diagInv[diBase + 0] = (activeMask[mBase] && a00 > 1e-30) ? 1.0 / a00 : 0.0
                    diagInv[diBase + 1] = 0.0
                    diagInv[diBase + 2] = 0.0
                    diagInv[diBase + 3] = (activeMask[mBase + 1] && a11 > 1e-30) ? 1.0 / a11 : 0.0
                }
            } else {
                // Exact d x d Cholesky L -> L^{-T} L^{-1} for active slots
                var lMat = [Double](repeating: 0.0, count: dd)
                for i in 0..<d {
                    for j in 0...i {
                        var sum = blocks[dBase + i * d + j]
                        for k in 0..<j { sum -= lMat[i * d + k] * lMat[j * d + k] }
                        if i == j {
                            let diagFloor = max(1e-18, 1e-12 * abs(blocks[dBase + i * d + i]))
                            lMat[i * d + j] = sqrt(max(diagFloor, sum))
                        } else {
                            lMat[i * d + j] = sum / lMat[j * d + j]
                        }
                    }
                }
                var invMat = [Double](repeating: 0.0, count: dd)
                var rhs = [Double](repeating: 0.0, count: d)
                var y = [Double](repeating: 0.0, count: d)
                var xCol = [Double](repeating: 0.0, count: d)
                for col in 0..<d {
                    for i in 0..<d { rhs[i] = (i == col) ? 1.0 : 0.0 }
                    for i in 0..<d {
                        var s = rhs[i]
                        for k in 0..<i { s -= lMat[i * d + k] * y[k] }
                        y[i] = s / lMat[i * d + i]
                    }
                    for i in stride(from: d - 1, through: 0, by: -1) {
                        var s = y[i]
                        for k in (i + 1)..<d { s -= lMat[k * d + i] * xCol[k] }
                        xCol[i] = s / lMat[i * d + i]
                    }
                    for r in 0..<d {
                        invMat[r * d + col] = (activeMask[mBase + r] && activeMask[mBase + col]) ? xCol[r] : 0.0
                    }
                }
                for idx in 0..<dd { diagInv[diBase + idx] = invMat[idx] }
            }
        }

        // 2. Deterministic 16-iteration power method for lambda_max(D^{-1} A)
        // Seed includes constant (q=0, lambda_max=2.25 for Q1 mass), axial stripes, checkerboard, and asymmetric modes.
        let nTotal = nNodes * d
        var v = [Double](repeating: 0.0, count: nTotal)
        var hasAnyActive = false
        for ix in 0..<nxNodes {
            let sx = ((ix & 1) == 0) ? 1.0 : -1.0
            for iy in 0..<nyNodes {
                let sy = ((iy & 1) == 0) ? 1.0 : -1.0
                let cb = (((ix ^ iy) & 1) == 0) ? 1.0 : -1.0
                let u = ix * nyNodes + iy
                for c in 0..<d {
                    let sIdx = u * d + c
                    if activeMask[sIdx] {
                        let mix = 1.0 + 0.7 * sx + 0.6 * sy + 0.5 * cb + 0.2 * sin(Double(ix * 3 + iy * 5 + c))
                        v[sIdx] = mix * (1.0 + 0.1 * Double(c))
                        hasAnyActive = true
                    }
                }
            }
        }
        guard hasAnyActive else {
            chebOmega = (1.0, 1.0, 1.0)
            return
        }

        @inline(__always)
        func normalizeActive(_ vec: inout [Double]) -> Double {
            var n2 = 0.0
            for i in 0..<vec.count where activeMask[i] { n2 += vec[i] * vec[i] }
            let nrm = sqrt(max(1e-30, n2))
            let inv = 1.0 / nrm
            for i in 0..<vec.count { vec[i] = activeMask[i] ? vec[i] * inv : 0.0 }
            return nrm
        }
        _ = normalizeActive(&v)

        var av = [Double](repeating: 0.0, count: nTotal)
        var w = [Double](repeating: 0.0, count: nTotal)
        var maxRq = 1.0

        for _ in 0..<16 {
            matVec(v, into: &av)
            for i in 0..<nTotal { w[i] = 0.0 }
            applyDiagInvAdd(av, scale: 1.0, into: &w)

            // D-Rayleigh quotient (v^T A v) / (v^T D v)
            var vAv = 0.0
            var vDv = 0.0
            for u in 0..<nNodes {
                let bBase = u * d
                let dBase = (u * 5) * dd
                for r in 0..<d where activeMask[bBase + r] {
                    vAv += v[bBase + r] * av[bBase + r]
                    var dvRow = 0.0
                    for c in 0..<d where activeMask[bBase + c] {
                        dvRow += blocks[dBase + r * d + c] * v[bBase + c]
                    }
                    vDv += v[bBase + r] * dvRow
                }
            }
            if vDv > 1e-30 {
                let rq = vAv / vDv
                if rq.isFinite && rq > maxRq { maxRq = rq }
            }
            v = w
            if normalizeActive(&v) <= 1e-24 { break }
        }

        // Strict upper bound guarantees |S_pre(t)| < 1 across spectrum so V(3,3) is unconditionally SPD
        let lamHi = max(1.0, 1.15 * maxRq)
        let lamLo = 0.25 * lamHi
        let center = 0.5 * (lamHi + lamLo)
        let halfW = 0.5 * (lamHi - lamLo)
        @inline(__always)
        func rootInv(_ k: Int) -> Double {
            let theta = Double(2 * k + 1) * Double.pi / 6.0
            let t = center + halfW * cos(theta)
            return 1.0 / max(1e-12, t)
        }
        chebOmega = (rootInv(0), rootInv(1), rootInv(2))
    }

    /// Build CSC matrix of active DOFs at coarsest level for exact `SparseCholeskyFactor` solve.
    func assembleCoarseCholesky() -> (factor: SparseCholeskyFactor, dofMap: [Int], nActive: Int) {
        let nTotal = nNodes * d
        var dofMap = [Int](repeating: -1, count: nTotal)
        var activeCount = 0
        for i in 0..<nTotal where activeMask[i] {
            dofMap[i] = activeCount
            activeCount += 1
        }
        guard activeCount > 0 else {
            let pat = SparseSymmetricPattern(n: 0, upperColumnRows: [])
            return (SparseCholeskyFactor(matrix: SparseSymmetricCSC(pattern: pat)), dofMap, 0)
        }

        var upperRows = [[Int]](repeating: [], count: activeCount)
        let offDeltas: [(Int, Int)] = [(1, 0), (0, 1), (1, 1), (1, -1)]
        for ix in 0..<nxNodes {
            for iy in 0..<nyNodes {
                let u = ix * nyNodes + iy
                for a in 0..<d {
                    let gi = dofMap[u * d + a]
                    guard gi >= 0 else { continue }
                    for b in (a + 1)..<d {
                        let gj = dofMap[u * d + b]
                        if gj >= 0 { upperRows[max(gi, gj)].append(min(gi, gj)) }
                    }
                }
                for (dx, dy) in offDeltas {
                    let v = neighborNode(ix: ix, iy: iy, dx: dx, dy: dy)
                    guard v >= 0 && v != u else { continue }
                    for a in 0..<d {
                        let gi = dofMap[u * d + a]
                        guard gi >= 0 else { continue }
                        for b in 0..<d {
                            let gj = dofMap[v * d + b]
                            if gj >= 0 { upperRows[max(gi, gj)].append(min(gi, gj)) }
                        }
                    }
                }
            }
        }

        let pat = SparseSymmetricPattern(n: activeCount, upperColumnRows: upperRows)
        var vals = [Double](repeating: 0.0, count: pat.nnz)
        for ix in 0..<nxNodes {
            for iy in 0..<nyNodes {
                let u = ix * nyNodes + iy
                let bBase0 = (u * 5) * dd
                for a in 0..<d {
                    let gi = dofMap[u * d + a]
                    guard gi >= 0 else { continue }
                    vals[pat.diagOffsets[gi]] += blocks[bBase0 + a * d + a]
                    for b in (a + 1)..<d {
                        let gj = dofMap[u * d + b]
                        if gj >= 0, let pos = pat.entryIndex(row: gi, col: gj) {
                            vals[pos] += blocks[bBase0 + a * d + b]
                        }
                    }
                }
                for (kOff, (dx, dy)) in offDeltas.enumerated() {
                    let v = neighborNode(ix: ix, iy: iy, dx: dx, dy: dy)
                    guard v >= 0 && v != u else { continue }
                    let bBase = (u * 5 + (kOff + 1)) * dd
                    for a in 0..<d {
                        let gi = dofMap[u * d + a]
                        guard gi >= 0 else { continue }
                        for b in 0..<d {
                            let gj = dofMap[v * d + b]
                            if gj >= 0, let pos = pat.entryIndex(row: gi, col: gj) {
                                vals[pos] += blocks[bBase + a * d + b]
                            }
                        }
                    }
                }
            }
        }

        let csc = SparseSymmetricCSC(pattern: pat, values: vals)
        return (SparseCholeskyFactor(matrix: csc), dofMap, activeCount)
    }
}

/// Variational Galerkin Geometric Multigrid preconditioner `B = B^T > 0` for structured Q1
/// `1-DOF (H_alpha)`, `2-DOF (K_u)`, and `4-DOF (K_mech)` SPD blocks.
public final class StructuredBlockGMG: @unchecked Sendable {
    public let d: Int
    public let freeToNodal: [Int]
    public let nFree: Int
    let levels: [StructuredStencilLevel]
    let prolongX: [AxisCoarsening1D]
    let prolongY: [AxisCoarsening1D]
    let coarseFactor: SparseCholeskyFactor
    let coarseDofMap: [Int]
    let coarseActiveCount: Int

    private init(
        d: Int,
        freeToNodal: [Int],
        levels: [StructuredStencilLevel],
        prolongX: [AxisCoarsening1D],
        prolongY: [AxisCoarsening1D]
    ) {
        self.d = d
        self.freeToNodal = freeToNodal
        self.nFree = freeToNodal.count
        self.levels = levels
        self.prolongX = prolongX
        self.prolongY = prolongY
        let coarsest = levels[levels.count - 1]
        let (fac, cMap, cAct) = coarsest.assembleCoarseCholesky()
        self.coarseFactor = fac
        self.coarseDofMap = cMap
        self.coarseActiveCount = cAct
    }

    /// Maximum cells per axis allowed at the coarsest level before stopping coarsening.
    static let maxCoarseGridNodes = 17

    private static func buildHierarchy(
        from fine: StructuredStencilLevel,
        freeToNodal: [Int]
    ) -> StructuredBlockGMG {
        fine.prepareSmoother()
        var lvls: [StructuredStencilLevel] = [fine]
        var pXs: [AxisCoarsening1D] = []
        var pYs: [AxisCoarsening1D] = []

        var cur = fine
        while cur.nxNodes > maxCoarseGridNodes || cur.nyNodes > maxCoarseGridNodes {
            let canCoarsenX = cur.nxNodes > (cur.periodicX ? 5 : 4)
            let canCoarsenY = cur.nyNodes > (cur.periodicY ? 5 : 4)
            guard canCoarsenX || canCoarsenY else { break }

            let axX = canCoarsenX
                ? AxisCoarsening1D(nFine: cur.nxNodes, periodic: cur.periodicX)
                : AxisCoarsening1D(identity: cur.nxNodes, periodic: cur.periodicX)
            let axY = canCoarsenY
                ? AxisCoarsening1D(nFine: cur.nyNodes, periodic: cur.periodicY)
                : AxisCoarsening1D(identity: cur.nyNodes, periodic: cur.periodicY)

            if cur.periodicX && axX.nCoarse < 3 { break }
            if cur.periodicY && axY.nCoarse < 3 { break }
            if axX.nCoarse == cur.nxNodes && axY.nCoarse == cur.nyNodes { break }

            let coarse = galerkinCoarsen(fine: cur, axX: axX, axY: axY)
            coarse.prepareSmoother()
            lvls.append(coarse)
            pXs.append(axX)
            pYs.append(axY)
            cur = coarse
        }

        return StructuredBlockGMG(
            d: fine.d,
            freeToNodal: freeToNodal,
            levels: lvls,
            prolongX: pXs,
            prolongY: pYs
        )
    }

    /// Exact variational Galerkin product `A_c = P^T A_f P` closed identically on the 9-point stencil.
    private static func galerkinCoarsen(
        fine f: StructuredStencilLevel,
        axX: AxisCoarsening1D,
        axY: AxisCoarsening1D
    ) -> StructuredStencilLevel {
        let d = f.d
        let dd = f.dd
        let nxC = axX.nCoarse
        let nyC = axY.nCoarse
        let nyF = f.nyNodes
        let c = StructuredStencilLevel(nxNodes: nxC, nyNodes: nyC, periodicX: f.periodicX, periodicY: f.periodicY, d: d)

        // Active mask: coarse node (Cx, Cy) component comp active iff fine parent (c2f[Cx], c2f[Cy]) comp active
        for cx in 0..<nxC {
            let fx = axX.coarseToFine[cx]
            for cy in 0..<nyC {
                let fy = axY.coarseToFine[cy]
                let fNode = fx * nyF + fy
                let cNode = cx * nyC + cy
                for comp in 0..<d {
                    c.activeMask[cNode * d + comp] = f.activeMask[fNode * d + comp]
                }
            }
        }

        f.blocks.withUnsafeBufferPointer { fbBuf in
            f.activeMask.withUnsafeBufferPointer { fmBuf in
                c.blocks.withUnsafeMutableBufferPointer { cbBuf in
                    c.activeMask.withUnsafeBufferPointer { cmBuf in
                        nonisolated(unsafe) let fbp = fbBuf.baseAddress!
                        nonisolated(unsafe) let fmp = fmBuf.baseAddress!
                        nonisolated(unsafe) let cbp = cbBuf.baseAddress!
                        nonisolated(unsafe) let cmp = cmBuf.baseAddress!

                        let processCoarseRow: @Sendable (Int) -> Void = { cx in
                            var bBuf = [Double](repeating: 0.0, count: 16)
                            var kAccum = [Double](repeating: 0.0, count: 5 * 16)
                            let sx0 = axX.supportOffsets[cx], sx1 = axX.supportOffsets[cx + 1]

                            for cy in 0..<nyC {
                                let uC = cx * nyC + cy
                                let sy0 = axY.supportOffsets[cy], sy1 = axY.supportOffsets[cy + 1]
                                for idx in 0..<(5 * dd) { kAccum[idx] = 0.0 }

                                // Target neighbor lookup (Vx, Vy) -> offset k in 0..<5
                                var vxList = (-1, -1, -1, -1, -1)
                                var vyList = (-1, -1, -1, -1, -1)
                                vxList.0 = cx; vyList.0 = cy
                                let n1 = c.neighborNode(ix: cx, iy: cy, dx: 1, dy: 0)
                                if n1 >= 0 { vxList.1 = n1 / nyC; vyList.1 = n1 % nyC }
                                let n2 = c.neighborNode(ix: cx, iy: cy, dx: 0, dy: 1)
                                if n2 >= 0 { vxList.2 = n2 / nyC; vyList.2 = n2 % nyC }
                                let n3 = c.neighborNode(ix: cx, iy: cy, dx: 1, dy: 1)
                                if n3 >= 0 { vxList.3 = n3 / nyC; vyList.3 = n3 % nyC }
                                let n4 = c.neighborNode(ix: cx, iy: cy, dx: 1, dy: -1)
                                if n4 >= 0 { vxList.4 = n4 / nyC; vyList.4 = n4 % nyC }

                                @inline(__always)
                                func targetOffset(vx: Int, vy: Int) -> Int {
                                    if vx == vxList.0 && vy == vyList.0 { return 0 }
                                    if vx == vxList.1 && vy == vyList.1 { return 1 }
                                    if vx == vxList.2 && vy == vyList.2 { return 2 }
                                    if vx == vxList.3 && vy == vyList.3 { return 3 }
                                    if vx == vxList.4 && vy == vyList.4 { return 4 }
                                    return -1
                                }

                                for ixS in sx0..<sx1 {
                                    let fx = axX.supportFine[ixS]
                                    let wxU = axX.supportWeight[ixS]
                                    for iyS in sy0..<sy1 {
                                        let fy = axY.supportFine[iyS]
                                        let wU = wxU * axY.supportWeight[iyS]
                                        if wU == 0.0 { continue }
                                        let uF = fx * nyF + fy

                                        for dfx in -1...1 {
                                            for dfy in -1...1 {
                                                let vF = f.loadBlock9Pt(
                                                    blocksPtr: fbp, u: uF, ix: fx, iy: fy,
                                                    dx: dfx, dy: dfy, into: &bBuf
                                                )
                                                guard vF >= 0 else { continue }
                                                let vxF = vF / nyF
                                                let vyF = vF % nyF

                                                let vcxL = axX.prolongLeft[vxF], vcxR = axX.prolongRight[vxF]
                                                let vwxL = axX.prolongWLeft[vxF], vwxR = axX.prolongWRight[vxF]
                                                let vcyL = axY.prolongLeft[vyF], vcyR = axY.prolongRight[vyF]
                                                let vwyL = axY.prolongWLeft[vyF], vwyR = axY.prolongWRight[vyF]

                                                @inline(__always)
                                                func accumToTarget(_ tx: Int, _ ty: Int, _ wV: Double) {
                                                    guard wV != 0.0 else { return }
                                                    let kOff = targetOffset(vx: tx, vy: ty)
                                                    guard kOff >= 0 else { return }
                                                    let vC = tx * nyC + ty
                                                    let wUV = wU * wV
                                                    let kBase = kOff * dd
                                                    for r in 0..<d {
                                                        guard fmp[uF * d + r] && cmp[uC * d + r] else { continue }
                                                        for col in 0..<d {
                                                            guard fmp[vF * d + col] && cmp[vC * d + col] else { continue }
                                                            kAccum[kBase + r * d + col] += wUV * bBuf[r * d + col]
                                                        }
                                                    }
                                                }

                                                accumToTarget(vcxL, vcyL, vwxL * vwyL)
                                                if vcxR != vcxL { accumToTarget(vcxR, vcyL, vwxR * vwyL) }
                                                if vcyR != vcyL { accumToTarget(vcxL, vcyR, vwxL * vwyR) }
                                                if vcxR != vcxL && vcyR != vcyL { accumToTarget(vcxR, vcyR, vwxR * vwyR) }
                                            }
                                        }
                                    }
                                }

                                let dstNodeBase = (uC * 5) * dd
                                for idx in 0..<(5 * dd) {
                                    cbp[dstNodeBase + idx] = kAccum[idx]
                                }
                            }
                        }

                        if nxC >= 16 && nyC >= 16 {
                            DispatchQueue.concurrentPerform(iterations: nxC, execute: processCoarseRow)
                        } else {
                            for cx in 0..<nxC { processCoarseRow(cx) }
                        }
                    }
                }
            }
        }
        return c
    }

    /// Fine-level matrix-vector product `y = A_0 x` on free-DOF packed vectors (`count == nFree`),
    /// matching `SparseSymmetricCSC.matVec` to `< 1e-12` on structured meshes.
    public func fineMatVec(_ xFree: [Double]) -> [Double] {
        let fine = levels[0]
        var xNodal = [Double](repeating: 0.0, count: fine.nNodes * d)
        for fi in 0..<nFree {
            xNodal[freeToNodal[fi]] = xFree[fi]
        }
        var yNodal = [Double](repeating: 0.0, count: fine.nNodes * d)
        fine.matVec(xNodal, into: &yNodal)
        var yFree = [Double](repeating: 0.0, count: nFree)
        for fi in 0..<nFree {
            yFree[fi] = yNodal[freeToNodal[fi]]
        }
        return yFree
    }

    /// Apply symmetric SPD Galerkin V(3,3) Chebyshev V-cycle preconditioner `x = B * b`
    /// on free-DOF packed vectors (`count == nFree`).
    public func solve(_ bFree: [Double]) -> [Double] {
        let fine = levels[0]
        var bNodal = [Double](repeating: 0.0, count: fine.nNodes * d)
        for fi in 0..<nFree {
            bNodal[freeToNodal[fi]] = bFree[fi]
        }
        let xNodal = vCycleLevel(0, b: bNodal)
        var xFree = [Double](repeating: 0.0, count: nFree)
        for fi in 0..<nFree {
            xFree[fi] = xNodal[freeToNodal[fi]]
        }
        return xFree
    }

    private func vCycleLevel(_ levelIdx: Int, b: [Double]) -> [Double] {
        let lvl = levels[levelIdx]
        if levelIdx == levels.count - 1 {
            var bComp = [Double](repeating: 0.0, count: coarseActiveCount)
            for i in 0..<b.count {
                let ci = coarseDofMap[i]
                if ci >= 0 { bComp[ci] = b[i] }
            }
            let xComp = coarseFactor.solve(bComp)
            var xOut = [Double](repeating: 0.0, count: b.count)
            for i in 0..<b.count {
                let ci = coarseDofMap[i]
                if ci >= 0 { xOut[i] = xComp[ci] }
            }
            return xOut
        }

        let nVec = lvl.nNodes * d
        let om = lvl.chebOmega
        var x = [Double](repeating: 0.0, count: nVec)
        var ax = [Double](repeating: 0.0, count: nVec)
        var res = [Double](repeating: 0.0, count: nVec)

        // Pre-smooth (3 Chebyshev steps starting from x = 0; indices 0, 1, 2)
        lvl.applyDiagInvAdd(b, scale: om.0, into: &x)
        for step in 1..<3 {
            let w = (step == 1) ? om.1 : om.2
            lvl.matVec(x, into: &ax)
            for i in 0..<nVec { res[i] = lvl.activeMask[i] ? (b[i] - ax[i]) : 0.0 }
            lvl.applyDiagInvAdd(res, scale: w, into: &x)
        }

        // Residual & restriction r_c = P^T (b - A x)
        lvl.matVec(x, into: &ax)
        for i in 0..<nVec { res[i] = lvl.activeMask[i] ? (b[i] - ax[i]) : 0.0 }
        let axX = prolongX[levelIdx]
        let axY = prolongY[levelIdx]
        let rCoarse = restrict(fineRes: res, lvl: lvl, axX: axX, axY: axY)

        // Coarse solve
        let eCoarse = vCycleLevel(levelIdx + 1, b: rCoarse)

        // Prolongate & add x += P eCoarse (active fine DOFs only)
        prolongateAdd(coarseVec: eCoarse, fineLvl: lvl, axX: axX, axY: axY, into: &x)

        // Post-smooth (REVERSE order 2, 1, 0 for exact symmetry B = B^T > 0)
        let postOmegas = (om.2, om.1, om.0)
        for step in 0..<3 {
            let w = (step == 0) ? postOmegas.0 : ((step == 1) ? postOmegas.1 : postOmegas.2)
            lvl.matVec(x, into: &ax)
            for i in 0..<nVec { res[i] = lvl.activeMask[i] ? (b[i] - ax[i]) : 0.0 }
            lvl.applyDiagInvAdd(res, scale: w, into: &x)
        }
        return x
    }

    private func restrict(
        fineRes: [Double],
        lvl: StructuredStencilLevel,
        axX: AxisCoarsening1D,
        axY: AxisCoarsening1D
    ) -> [Double] {
        let nxC = axX.nCoarse
        let nyC = axY.nCoarse
        let nyF = lvl.nyNodes
        var rc = [Double](repeating: 0.0, count: nxC * nyC * d)
        let dLoc = d

        fineRes.withUnsafeBufferPointer { fBuf in
            rc.withUnsafeMutableBufferPointer { cBuf in
                nonisolated(unsafe) let fp = fBuf.baseAddress!
                nonisolated(unsafe) let cp = cBuf.baseAddress!
                let runRow: @Sendable (Int) -> Void = { cx in
                    let sx0 = axX.supportOffsets[cx], sx1 = axX.supportOffsets[cx + 1]
                    for cy in 0..<nyC {
                        let sy0 = axY.supportOffsets[cy], sy1 = axY.supportOffsets[cy + 1]
                        let cBase = (cx * nyC + cy) * dLoc
                        for ixS in sx0..<sx1 {
                            let fx = axX.supportFine[ixS]
                            let wx = axX.supportWeight[ixS]
                            for iyS in sy0..<sy1 {
                                let fy = axY.supportFine[iyS]
                                let w = wx * axY.supportWeight[iyS]
                                let fBase = (fx * nyF + fy) * dLoc
                                for comp in 0..<dLoc {
                                    cp[cBase + comp] += w * fp[fBase + comp]
                                }
                            }
                        }
                    }
                }
                if lvl.nNodes >= 4096 && nxC >= 8 {
                    DispatchQueue.concurrentPerform(iterations: nxC, execute: runRow)
                } else {
                    for cx in 0..<nxC { runRow(cx) }
                }
            }
        }
        return rc
    }

    private func prolongateAdd(
        coarseVec: [Double],
        fineLvl: StructuredStencilLevel,
        axX: AxisCoarsening1D,
        axY: AxisCoarsening1D,
        into xFine: inout [Double]
    ) {
        let nxF = fineLvl.nxNodes
        let nyF = fineLvl.nyNodes
        let nyC = axY.nCoarse
        let dLoc = d

        coarseVec.withUnsafeBufferPointer { cBuf in
            fineLvl.activeMask.withUnsafeBufferPointer { mBuf in
                xFine.withUnsafeMutableBufferPointer { fBuf in
                    nonisolated(unsafe) let cp = cBuf.baseAddress!
                    nonisolated(unsafe) let mp = mBuf.baseAddress!
                    nonisolated(unsafe) let fp = fBuf.baseAddress!
                    let runRow: @Sendable (Int) -> Void = { fx in
                        let clx = axX.prolongLeft[fx], crx = axX.prolongRight[fx]
                        let wlx = axX.prolongWLeft[fx], wrx = axX.prolongWRight[fx]
                        for fy in 0..<nyF {
                            let cly = axY.prolongLeft[fy], cry = axY.prolongRight[fy]
                            let wly = axY.prolongWLeft[fy], wry = axY.prolongWRight[fy]
                            let fBase = (fx * nyF + fy) * dLoc
                            let bLL = (clx * nyC + cly) * dLoc
                            let bRL = (crx * nyC + cly) * dLoc
                            let bLR = (clx * nyC + cry) * dLoc
                            let bRR = (crx * nyC + cry) * dLoc

                            let wLL = wlx * wly
                            let wRL = (crx != clx) ? (wrx * wly) : 0.0
                            let wLR = (cry != cly) ? (wlx * wry) : 0.0
                            let wRR = (crx != clx && cry != cly) ? (wrx * wry) : 0.0

                            for comp in 0..<dLoc where mp[fBase + comp] {
                                var add = wLL * cp[bLL + comp]
                                if wRL != 0.0 { add += wRL * cp[bRL + comp] }
                                if wLR != 0.0 { add += wLR * cp[bLR + comp] }
                                if wRR != 0.0 { add += wRR * cp[bRR + comp] }
                                fp[fBase + comp] += add
                            }
                        }
                    }
                    if fineLvl.nNodes >= 4096 && nxF >= 8 {
                        DispatchQueue.concurrentPerform(iterations: nxF, execute: runRow)
                    } else {
                        for fx in 0..<nxF { runRow(fx) }
                    }
                }
            }
        }
    }

    // MARK: - Parallel Color-Partitioned Element Assembly into 9-Point Stencil

    private static func elementColorBuckets(mesh: QuadMesh2D) -> [[Int]] {
        let nx = mesh.nx
        let ny = mesh.ny
        let perX = (mesh.bcX == .periodic)
        let perY = (mesh.bcY == .periodic)
        let nColorsX = (perX && (nx & 1) == 1) ? 3 : 2
        let nColorsY = (perY && (ny & 1) == 1) ? 3 : 2
        var buckets = [[Int]](repeating: [], count: nColorsX * nColorsY)
        for ex in 0..<nx {
            let cx = (perX && (nx & 1) == 1 && ex == nx - 1) ? 2 : (ex & 1)
            for ey in 0..<ny {
                let cy = (perY && (ny & 1) == 1 && ey == ny - 1) ? 2 : (ey & 1)
                buckets[cy * nColorsX + cx].append(ex * ny + ey)
            }
        }
        return buckets.filter { !$0.isEmpty }
    }

    /// Accumulate a symmetric `(4*d) x (4*d)` local element matrix `ke` (indexed `(corner * d + comp)`)
    /// into level-0 5-offset symmetric stencil storage.
    @inline(__always)
    private static func accumulateQuadToStencil(
        blocksPtr: UnsafeMutablePointer<Double>,
        maskPtr: UnsafePointer<Bool>,
        nodes: (Int, Int, Int, Int),
        d: Int,
        ke: UnsafePointer<Double>
    ) {
        let dd = d * d
        let strideK = 4 * d
        let nds = (nodes.0, nodes.1, nodes.2, nodes.3)
        @inline(__always) func nodeOf(_ c: Int) -> Int {
            switch c {
            case 0: return nds.0
            case 1: return nds.1
            case 2: return nds.2
            default: return nds.3
            }
        }
        @inline(__always) func addSubBlock(uNode: Int, vNode: Int, kOff: Int, cA: Int, cB: Int) {
            let dst = blocksPtr + (uNode * 5 + kOff) * dd
            let um = uNode * d
            let vm = vNode * d
            let rBase = cA * d
            let cBase = cB * d
            for r in 0..<d where maskPtr[um + r] {
                let keRow = (rBase + r) * strideK + cBase
                let dstRow = r * d
                for c in 0..<d where maskPtr[vm + c] {
                    dst[dstRow + c] += ke[keRow + c]
                }
            }
        }

        // 4 diagonal pairs
        addSubBlock(uNode: nds.0, vNode: nds.0, kOff: 0, cA: 0, cB: 0)
        addSubBlock(uNode: nds.1, vNode: nds.1, kOff: 0, cA: 1, cB: 1)
        addSubBlock(uNode: nds.2, vNode: nds.2, kOff: 0, cA: 2, cB: 2)
        addSubBlock(uNode: nds.3, vNode: nds.3, kOff: 0, cA: 3, cB: 3)

        // 6 upper-half edge/diagonal pairs
        addSubBlock(uNode: nodeOf(0), vNode: nodeOf(1), kOff: 1, cA: 0, cB: 1) // East: (0,0) -> (1,0)
        addSubBlock(uNode: nodeOf(3), vNode: nodeOf(2), kOff: 1, cA: 3, cB: 2) // East: (0,1) -> (1,1)
        addSubBlock(uNode: nodeOf(0), vNode: nodeOf(3), kOff: 2, cA: 0, cB: 3) // North: (0,0) -> (0,1)
        addSubBlock(uNode: nodeOf(1), vNode: nodeOf(2), kOff: 2, cA: 1, cB: 2) // North: (1,0) -> (1,1)
        addSubBlock(uNode: nodeOf(0), vNode: nodeOf(2), kOff: 3, cA: 0, cB: 2) // NE: (0,0) -> (1,1)
        addSubBlock(uNode: nodeOf(3), vNode: nodeOf(1), kOff: 4, cA: 3, cB: 1) // SE: (0,1) -> (1,0)
    }

    // MARK: - Block Builders (3-DOF, 5-DOF, 6/8-DOF)

    public static func isEligible(mesh: QuadMesh2D, minNodes: Int) -> Bool {
        mesh.isStructured && mesh.nx >= 6 && mesh.ny >= 6 && mesh.nNodes >= minNodes
    }

    public static func isEligibleBilayerMech(model: BilayerFracture2DModel, minNodes: Int) -> Bool {
        let fm = model.film.mesh
        let sm = model.subMesh
        return isEligible(mesh: fm, minNodes: minNodes)
            && sm.isStructured
            && model.isMatchedConformal
            && fm.nNodeX == sm.nNodeX
            && fm.nNodeY == sm.nNodeY
            && fm.bcX == sm.bcX
            && fm.bcY == sm.bcY
    }

    /// Build `1-DOF H_alpha` GMG preconditioner matching `assembleDamagePreconditionerOnly` (and optional buckling bending term).
    public static func buildAlphaGMG(
        model: PhaseFieldFracture2DModel,
        zFilm: [Double],
        mu: Double,
        undamaged: Bool,
        alphaDiagExtra: [Double]? = nil,
        buckling: BucklingFracture2DModel? = nil,
        zFull: [Double]? = nil
    ) -> StructuredBlockGMG? {
        let mesh = model.mesh
        guard mesh.isStructured && mesh.nx >= 6 && mesh.ny >= 6 else { return nil }

        let fine = StructuredStencilLevel(
            nxNodes: mesh.nNodeX,
            nyNodes: mesh.nNodeY,
            periodicX: mesh.bcX == .periodic,
            periodicY: mesh.bcY == .periodic,
            d: 1
        )
        let nElems = mesh.elements.count
        let nU = mesh.nFreeU
        var uSubMut = [Double](repeating: 0.0, count: nU)
        var aNodesMut = [Double](repeating: 0.0, count: mesh.nNodes)
        if !undamaged && zFilm.count == mesh.nFree {
            for iu in 0..<nU { uSubMut[iu] = zFilm[mesh.uSubToCoupled[iu]] }
            for nd in 0..<mesh.nNodes {
                aNodesMut[nd] = min(1.0, max(0.0, zFilm[mesh.alphaNodeToCoupled[nd]]))
            }
        }
        let uSub = uSubMut
        let aNodes = aNodesMut

        let colors = elementColorBuckets(mesh: mesh)
        let dLaw = model.damageLaw
        let gradScale = (2.0 * model.ell) / dLaw.cw
        let invCwEll = 1.0 / (dLaw.cw * model.ell)
        let locCoeffBase = undamaged ? (2.0 * invCwEll) : 0.0
        let foldBuckling = (!undamaged && buckling != nil && buckling!.outOfPlane.degradeBending && zFull != nil)
        let pMesh = buckling?.plateMesh
        let zUse = zFull ?? []
        let nPlanar = buckling?.nPlanarDOFs ?? 0
        let usePoly = model.hasPolycrystalElasticContrast
        let cB = buckling?.bendingVoigt ?? Voigt3x3(c00: 0, c01: 0, c02: 0, c11: 0, c12: 0, c22: 0)
        let kSh = buckling?.effectiveShearModulus ?? 0.0

        fine.blocks.withUnsafeMutableBufferPointer { bBuf in
            fine.activeMask.withUnsafeBufferPointer { mBuf in
                nonisolated(unsafe) let bp = bBuf.baseAddress!
                nonisolated(unsafe) let mp = mBuf.baseAddress!

                for bucket in colors {
                    let runElem: @Sendable (Int) -> Void = { bIdx in
                        let ei = bucket[bIdx]
                        let elem = mesh.elements[ei]
                        let gce = model.gcElem[ei]
                        let gradCoeff = gradScale * gce
                        let loc2 = locCoeffBase * gce
                        let matE = model.elementMaterial(ei)
                        let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3

                        let lU1: (Double, Double, Double, Double)
                        let lU2: (Double, Double, Double, Double)
                        let lA: (Double, Double, Double, Double)
                        if undamaged {
                            lU1 = (0, 0, 0, 0); lU2 = (0, 0, 0, 0); lA = (0, 0, 0, 0)
                        } else {
                            lU1 = (
                                mesh.u1SubDOF[n0] >= 0 ? uSub[mesh.u1SubDOF[n0]] : 0.0,
                                mesh.u1SubDOF[n1] >= 0 ? uSub[mesh.u1SubDOF[n1]] : 0.0,
                                mesh.u1SubDOF[n2] >= 0 ? uSub[mesh.u1SubDOF[n2]] : 0.0,
                                mesh.u1SubDOF[n3] >= 0 ? uSub[mesh.u1SubDOF[n3]] : 0.0
                            )
                            lU2 = (
                                mesh.u2SubDOF[n0] >= 0 ? uSub[mesh.u2SubDOF[n0]] : 0.0,
                                mesh.u2SubDOF[n1] >= 0 ? uSub[mesh.u2SubDOF[n1]] : 0.0,
                                mesh.u2SubDOF[n2] >= 0 ? uSub[mesh.u2SubDOF[n2]] : 0.0,
                                mesh.u2SubDOF[n3] >= 0 ? uSub[mesh.u2SubDOF[n3]] : 0.0
                            )
                            lA = (aNodes[n0], aNodes[n1], aNodes[n2], aNodes[n3])
                        }

                        var qPlate = [Double](repeating: 0.0, count: 12)
                        var dtx0 = 0.0, dtx1 = 0.0, dtx2 = 0.0, dtx3 = 0.0
                        var dty0 = 0.0, dty1 = 0.0, dty2 = 0.0, dty3 = 0.0
                        var cBE = cB
                        var kShE = kSh
                        let pElem = foldBuckling ? pMesh!.elements[ei] : nil
                        if let pe = pElem {
                            for s in 0..<12 {
                                let pd = pe.plateDOFs[s]
                                qPlate[s] = pd >= 0 ? zUse[nPlanar + pd] : 0.0
                            }
                            dtx0 = qPlate[4]; dtx1 = qPlate[5]; dtx2 = qPlate[6]; dtx3 = qPlate[7]
                            dty0 = qPlate[8]; dty1 = qPlate[9]; dty2 = qPlate[10]; dty3 = qPlate[11]
                            if usePoly, let bMod = buckling {
                                let gId = model.elemGrain[ei]
                                cBE = bMod.grainBendingVoigts[gId]
                                kShE = bMod.grainEffectiveShears[gId]
                            }
                        }

                        var ke = [Double](repeating: 0.0, count: 16)
                        for gIdx in 0..<elem.gaussPoints.count {
                            let gp = elem.gaussPoints[gIdx]
                            let wt = gp.weight
                            var twoPsi = loc2

                            if !undamaged {
                                let w1x = gp.dNdx.0 * lU1.0 + gp.dNdx.1 * lU1.1 + gp.dNdx.2 * lU1.2 + gp.dNdx.3 * lU1.3
                                let w1y = gp.dNdy.0 * lU1.0 + gp.dNdy.1 * lU1.1 + gp.dNdy.2 * lU1.2 + gp.dNdy.3 * lU1.3
                                let w2x = gp.dNdx.0 * lU2.0 + gp.dNdx.1 * lU2.1 + gp.dNdx.2 * lU2.2 + gp.dNdx.3 * lU2.3
                                let w2y = gp.dNdy.0 * lU2.0 + gp.dNdy.1 * lU2.1 + gp.dNdy.2 * lU2.2 + gp.dNdy.3 * lU2.3
                                let aVal = gp.n.0 * lA.0 + gp.n.1 * lA.1 + gp.n.2 * lA.2 + gp.n.3 * lA.3
                                let baseE = model.baseStrainAtGP(elemIndex: ei, gpIndex: gIdx)
                                let psiP = matE.evaluate(e11: mu * baseE.0 + w1x, e22: mu * baseE.1 + w2y, g12: mu * baseE.2 + w1y + w2x).psiPlus
                                if dLaw.isStandardQuadraticAT1OrAT2 {
                                    twoPsi = 2.0 * psiP + (model.pfKind == .at2 ? 2.0 * gce * invCwEll : 0.0)
                                } else {
                                    let gJ = dLaw.evalG(aVal)
                                    let wJ = dLaw.evalW(aVal)
                                    let locScaleE = gce * invCwEll
                                    twoPsi = max(1e-2 * locScaleE, gJ.d2 * psiP + locScaleE * wJ.d2)
                                }

                                if let pe = pElem {
                                    let gJ2 = dLaw.isStandardQuadraticAT1OrAT2 ? 2.0 : max(0.0, dLaw.evalG(aVal).d2)
                                    let pgp = pe.gaussPoints[gIdx]
                                    let kap0 = pgp.dNdx.0 * dtx0 + pgp.dNdx.1 * dtx1 + pgp.dNdx.2 * dtx2 + pgp.dNdx.3 * dtx3
                                    let kap1 = pgp.dNdy.0 * dty0 + pgp.dNdy.1 * dty1 + pgp.dNdy.2 * dty2 + pgp.dNdy.3 * dty3
                                    let kap2 = pgp.dNdy.0 * dtx0 + pgp.dNdy.1 * dtx1 + pgp.dNdy.2 * dtx2 + pgp.dNdy.3 * dtx3
                                        + pgp.dNdx.0 * dty0 + pgp.dNdx.1 * dty1 + pgp.dNdx.2 * dty2 + pgp.dNdx.3 * dty3
                                    let mom = cBE.matVec(kap0, kap1, kap2)
                                    let psiBend = 0.5 * (kap0 * mom.0 + kap1 * mom.1 + kap2 * mom.2)
                                    var gamX = 0.0, gamY = 0.0
                                    for s in 0..<12 where pe.plateDOFs[s] >= 0 {
                                        gamX += pgp.bGammaX[s] * qPlate[s]
                                        gamY += pgp.bGammaY[s] * qPlate[s]
                                    }
                                    let psiShear = 0.5 * kShE * (gamX * gamX + gamY * gamY)
                                    let twoPsiB = gJ2 * (psiBend + psiShear)
                                    if twoPsiB > 0.0 { twoPsi += twoPsiB }
                                }
                            }

                            let nv = (gp.n.0, gp.n.1, gp.n.2, gp.n.3)
                            let gx = (gp.dNdx.0, gp.dNdx.1, gp.dNdx.2, gp.dNdx.3)
                            let gy = (gp.dNdy.0, gp.dNdy.1, gp.dNdy.2, gp.dNdy.3)

                            @inline(__always) func valN(_ k: Int) -> Double { k == 0 ? nv.0 : (k == 1 ? nv.1 : (k == 2 ? nv.2 : nv.3)) }
                            @inline(__always) func valGx(_ k: Int) -> Double { k == 0 ? gx.0 : (k == 1 ? gx.1 : (k == 2 ? gx.2 : gx.3)) }
                            @inline(__always) func valGy(_ k: Int) -> Double { k == 0 ? gy.0 : (k == 1 ? gy.1 : (k == 2 ? gy.2 : gy.3)) }

                            for a in 0..<4 {
                                let na = valN(a), gxa = valGx(a), gya = valGy(a)
                                for b in a..<4 {
                                    let term = wt * (gradCoeff * (gxa * valGx(b) + gya * valGy(b)) + twoPsi * na * valN(b))
                                    ke[a * 4 + b] += term
                                    if b != a { ke[b * 4 + a] += term }
                                }
                            }
                        }

                        ke.withUnsafeBufferPointer { kBuf in
                            accumulateQuadToStencil(blocksPtr: bp, maskPtr: mp, nodes: elem.nodes, d: 1, ke: kBuf.baseAddress!)
                        }
                    }

                    if nElems >= 2048 && bucket.count >= 64 {
                        DispatchQueue.concurrentPerform(iterations: bucket.count, execute: runElem)
                    } else {
                        for bIdx in 0..<bucket.count { runElem(bIdx) }
                    }
                }
            }
        }

        if !undamaged && dLaw.isStandardQuadraticAT1OrAT2 && model.pfKind == .at1 {
            for nd in 0..<mesh.nNodes {
                fine.blocks[nd * 5] += 1e-2 * model.at1LinearAlphaForce[nd]
            }
        }

        if let extra = alphaDiagExtra, extra.count == mesh.nNodes {
            for nd in 0..<mesh.nNodes where extra[nd] > 0.0 {
                fine.blocks[nd * 5] += extra[nd]
            }
        }

        return buildHierarchy(from: fine, freeToNodal: Array(0..<mesh.nNodes))
    }

    /// Build `2-DOF K_u` GMG preconditioner matching `PhaseFieldFracture2DModel.evalDisplacementSubproblem(preconditionerFloor: true)`.
    public static func buildDisplacement3DOFGMG(
        model: PhaseFieldFracture2DModel,
        zFree: [Double],
        mu: Double,
        undamaged: Bool,
        substrateHistory: SubstratePlasticHistory? = nil
    ) -> StructuredBlockGMG? {
        let mesh = model.mesh
        guard mesh.isStructured && mesh.nx >= 6 && mesh.ny >= 6 && mesh.nFreeU > 0 else { return nil }

        let fine = StructuredStencilLevel(
            nxNodes: mesh.nNodeX,
            nyNodes: mesh.nNodeY,
            periodicX: mesh.bcX == .periodic,
            periodicY: mesh.bcY == .periodic,
            d: 2
        )
        var freeToNodal = [Int](repeating: 0, count: mesh.nFreeU)
        for nd in 0..<mesh.nNodes {
            let d1 = mesh.u1SubDOF[nd]
            let d2 = mesh.u2SubDOF[nd]
            fine.activeMask[nd * 2 + 0] = (d1 >= 0)
            fine.activeMask[nd * 2 + 1] = (d2 >= 0)
            if d1 >= 0 { freeToNodal[d1] = nd * 2 + 0 }
            if d2 >= 0 { freeToNodal[d2] = nd * 2 + 1 }
        }

        let nElems = mesh.elements.count
        let nU = mesh.nFreeU
        var uSubMut = [Double](repeating: 0.0, count: nU)
        var aNodesMut = [Double](repeating: 0.0, count: mesh.nNodes)
        if !undamaged && zFree.count == mesh.nFree {
            for iu in 0..<nU { uSubMut[iu] = zFree[mesh.uSubToCoupled[iu]] }
            for nd in 0..<mesh.nNodes {
                aNodesMut[nd] = min(1.0, max(0.0, zFree[mesh.alphaNodeToCoupled[nd]]))
            }
        }
        let uSub = uSubMut
        let aNodes = aNodesMut
        let muUse = undamaged ? max(1e-3, abs(mu)) : mu
        let nlSub = model.hasNonlinearSubstrate
        let kFound = model.kFound
        let duGPs = mesh.elemGPInterfaceDeltaU0
        let hasSubHist = (!undamaged && model.usesPlasticSubstrateHistory && substrateHistory?.count == 4 * nElems)
        let colors = elementColorBuckets(mesh: mesh)

        fine.blocks.withUnsafeMutableBufferPointer { bBuf in
            fine.activeMask.withUnsafeBufferPointer { mBuf in
                nonisolated(unsafe) let bp = bBuf.baseAddress!
                nonisolated(unsafe) let mp = mBuf.baseAddress!

                for bucket in colors {
                    let runElem: @Sendable (Int) -> Void = { bIdx in
                        let ei = bucket[bIdx]
                        let elem = mesh.elements[ei]
                        let matE = model.elementMaterial(ei)
                        let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3

                        let lU1 = undamaged ? (0.0, 0.0, 0.0, 0.0) : (
                            mesh.u1SubDOF[n0] >= 0 ? uSub[mesh.u1SubDOF[n0]] : 0.0,
                            mesh.u1SubDOF[n1] >= 0 ? uSub[mesh.u1SubDOF[n1]] : 0.0,
                            mesh.u1SubDOF[n2] >= 0 ? uSub[mesh.u1SubDOF[n2]] : 0.0,
                            mesh.u1SubDOF[n3] >= 0 ? uSub[mesh.u1SubDOF[n3]] : 0.0
                        )
                        let lU2 = undamaged ? (0.0, 0.0, 0.0, 0.0) : (
                            mesh.u2SubDOF[n0] >= 0 ? uSub[mesh.u2SubDOF[n0]] : 0.0,
                            mesh.u2SubDOF[n1] >= 0 ? uSub[mesh.u2SubDOF[n1]] : 0.0,
                            mesh.u2SubDOF[n2] >= 0 ? uSub[mesh.u2SubDOF[n2]] : 0.0,
                            mesh.u2SubDOF[n3] >= 0 ? uSub[mesh.u2SubDOF[n3]] : 0.0
                        )
                        let lA = undamaged ? (0.0, 0.0, 0.0, 0.0) : (aNodes[n0], aNodes[n1], aNodes[n2], aNodes[n3])
                        let gpBase = ei * 4
                        var ke = [Double](repeating: 0.0, count: 64)

                        for gIdx in 0..<elem.gaussPoints.count {
                            let gp = elem.gaussPoints[gIdx]
                            let wt = gp.weight
                            let baseE = model.baseStrainAtGP(elemIndex: ei, gpIndex: gIdx)
                            let cEff: Voigt3x3
                            let d11: Double, d12: Double, d22: Double

                            if undamaged {
                                let ev = matE.evaluate(e11: muUse * baseE.0, e22: muUse * baseE.1, g12: muUse * baseE.2)
                                cEff = ev.cPlus.combined(scaleA: 1.0 + model.kRes, with: ev.cMinus, scaleB: 1.0)
                                if nlSub {
                                    let flatGP = gpBase + gIdx
                                    let du0 = (duGPs != nil) ? duGPs![flatGP] : (0.0, 0.0)
                                    let sRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                                        w1: muUse * du0.0, w2: muUse * du0.1,
                                        wp1: 0.0, wp2: 0.0, pOld: 0.0,
                                        kFound: kFound, tauY: model.substrateYieldStress, hardH: model.substrateHardeningH,
                                        preconditionerFloor: true
                                    )
                                    d11 = sRes.d11; d12 = sRes.d12; d22 = sRes.d22
                                } else {
                                    d11 = kFound; d12 = 0.0; d22 = kFound
                                }
                            } else {
                                let w1V = gp.n.0 * lU1.0 + gp.n.1 * lU1.1 + gp.n.2 * lU1.2 + gp.n.3 * lU1.3
                                let w2V = gp.n.0 * lU2.0 + gp.n.1 * lU2.1 + gp.n.2 * lU2.2 + gp.n.3 * lU2.3
                                let w1x = gp.dNdx.0 * lU1.0 + gp.dNdx.1 * lU1.1 + gp.dNdx.2 * lU1.2 + gp.dNdx.3 * lU1.3
                                let w1y = gp.dNdy.0 * lU1.0 + gp.dNdy.1 * lU1.1 + gp.dNdy.2 * lU1.2 + gp.dNdy.3 * lU1.3
                                let w2x = gp.dNdx.0 * lU2.0 + gp.dNdx.1 * lU2.1 + gp.dNdx.2 * lU2.2 + gp.dNdx.3 * lU2.3
                                let w2y = gp.dNdy.0 * lU2.0 + gp.dNdy.1 * lU2.1 + gp.dNdy.2 * lU2.2 + gp.dNdy.3 * lU2.3
                                let aVal = gp.n.0 * lA.0 + gp.n.1 * lA.1 + gp.n.2 * lA.2 + gp.n.3 * lA.3
                                let ev = matE.evaluate(e11: mu * baseE.0 + w1x, e22: mu * baseE.1 + w2y, g12: mu * baseE.2 + w1y + w2x)
                                let gDeg = max(model.kRes, model.damageLaw.evalG(aVal).v + model.kRes)
                                cEff = ev.cPlus.combined(scaleA: gDeg, with: ev.cMinus, scaleB: 1.0)
                                if nlSub {
                                    let flatGP = gpBase + gIdx
                                    let du0 = (duGPs != nil) ? duGPs![flatGP] : (0.0, 0.0)
                                    let sRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                                        w1: w1V + mu * du0.0, w2: w2V + mu * du0.1,
                                        wp1: hasSubHist ? substrateHistory!.wp1[flatGP] : 0.0,
                                        wp2: hasSubHist ? substrateHistory!.wp2[flatGP] : 0.0,
                                        pOld: hasSubHist ? substrateHistory!.p[flatGP] : 0.0,
                                        kFound: kFound, tauY: model.substrateYieldStress, hardH: model.substrateHardeningH,
                                        preconditionerFloor: true
                                    )
                                    d11 = sRes.d11; d12 = sRes.d12; d22 = sRes.d22
                                } else {
                                    d11 = kFound; d12 = 0.0; d22 = kFound
                                }
                            }

                            let sh = (gp.n.0, gp.n.1, gp.n.2, gp.n.3)
                            let b11 = (gp.dNdx.0, gp.dNdx.1, gp.dNdx.2, gp.dNdx.3)
                            let b22 = (gp.dNdy.0, gp.dNdy.1, gp.dNdy.2, gp.dNdy.3)

                            @inline(__always) func t4(_ t: (Double, Double, Double, Double), _ c: Int) -> Double {
                                c == 0 ? t.0 : (c == 1 ? t.1 : (c == 2 ? t.2 : t.3))
                            }

                            for cA in 0..<4 {
                                let bxA = t4(b11, cA), byA = t4(b22, cA), nvA = t4(sh, cA)
                                let row0 = cA * 2, row1 = row0 + 1
                                let cb0 = cEff.matVec(bxA, 0.0, byA)
                                let cb1 = cEff.matVec(0.0, byA, bxA)
                                for cB in cA..<4 {
                                    let bxB = t4(b11, cB), byB = t4(b22, cB), nvB = t4(sh, cB)
                                    let col0 = cB * 2, col1 = col0 + 1
                                    let nvAB = nvA * nvB
                                    let k00 = wt * (cb0.0 * bxB + cb0.2 * byB + d11 * nvAB)
                                    let k01 = wt * (cb0.1 * byB + cb0.2 * bxB + d12 * nvAB)
                                    let k10 = wt * (cb1.0 * bxB + cb1.2 * byB + d12 * nvAB)
                                    let k11 = wt * (cb1.1 * byB + cb1.2 * bxB + d22 * nvAB)

                                    ke[row0 * 8 + col0] += k00
                                    ke[row0 * 8 + col1] += k01
                                    ke[row1 * 8 + col1] += k11
                                    if cB != cA {
                                        ke[row1 * 8 + col0] += k10
                                        ke[col0 * 8 + row0] += k00
                                        ke[col1 * 8 + row0] += k01
                                        ke[col0 * 8 + row1] += k10
                                        ke[col1 * 8 + row1] += k11
                                    } else {
                                        ke[row1 * 8 + col0] += k01
                                    }
                                }
                            }
                        }

                        ke.withUnsafeBufferPointer { kBuf in
                            accumulateQuadToStencil(blocksPtr: bp, maskPtr: mp, nodes: elem.nodes, d: 2, ke: kBuf.baseAddress!)
                        }
                    }

                    if nElems >= 2048 && bucket.count >= 64 {
                        DispatchQueue.concurrentPerform(iterations: bucket.count, execute: runElem)
                    } else {
                        for bIdx in 0..<bucket.count { runElem(bIdx) }
                    }
                }
            }
        }

        if !mesh.hasDirichletU && !mesh.pinRigidModes && kFound == 0.0 {
            var maxDiag = 0.0
            for nd in 0..<mesh.nNodes {
                let b = (nd * 5) * 4
                if fine.activeMask[nd * 2] { maxDiag = max(maxDiag, abs(fine.blocks[b])) }
                if fine.activeMask[nd * 2 + 1] { maxDiag = max(maxDiag, abs(fine.blocks[b + 3])) }
            }
            let reg = max(1e-12, 1e-9 * maxDiag)
            for nd in 0..<mesh.nNodes {
                let b = (nd * 5) * 4
                if fine.activeMask[nd * 2] { fine.blocks[b] += reg }
                if fine.activeMask[nd * 2 + 1] { fine.blocks[b + 3] += reg }
            }
        }

        return buildHierarchy(from: fine, freeToNodal: freeToNodal)
    }

    /// Build `4-DOF K_mech` GMG preconditioner matching `BilayerFracture2DModel.assembleCoupled2BlockSPDPreconditioner`.
    public static func buildMechBilayerGMG(
        model: BilayerFracture2DModel,
        zFree: [Double],
        mu: Double,
        undamaged: Bool,
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil
    ) -> StructuredBlockGMG? {
        let fMesh = model.film.mesh
        let subMesh = model.subMesh
        guard isEligibleBilayerMech(model: model, minNodes: 1) else { return nil }
        let nUf = fMesh.nFreeU
        let nUs = subMesh.nFreeU
        let nMech = nUf + nUs
        guard nMech > 0 else { return nil }

        let fine = StructuredStencilLevel(
            nxNodes: fMesh.nNodeX,
            nyNodes: fMesh.nNodeY,
            periodicX: fMesh.bcX == .periodic,
            periodicY: fMesh.bcY == .periodic,
            d: 4
        )
        var freeToNodal = [Int](repeating: 0, count: nMech)
        for nd in 0..<fMesh.nNodes {
            let f1 = fMesh.u1SubDOF[nd]
            let f2 = fMesh.u2SubDOF[nd]
            let s1 = subMesh.u1SubDOF[nd]
            let s2 = subMesh.u2SubDOF[nd]
            fine.activeMask[nd * 4 + 0] = (f1 >= 0)
            fine.activeMask[nd * 4 + 1] = (f2 >= 0)
            fine.activeMask[nd * 4 + 2] = (s1 >= 0)
            fine.activeMask[nd * 4 + 3] = (s2 >= 0)
            if f1 >= 0 { freeToNodal[f1] = nd * 4 + 0 }
            if f2 >= 0 { freeToNodal[f2] = nd * 4 + 1 }
            if s1 >= 0 { freeToNodal[nUf + s1] = nd * 4 + 2 }
            if s2 >= 0 { freeToNodal[nUf + s2] = nd * 4 + 3 }
        }

        let nElems = fMesh.elements.count
        let nGP = 4 * nElems
        let pHist = (!undamaged && model.substrate.isPlastic && subPlasticHistory?.count == nGP) ? subPlasticHistory : nil
        let iHist = (!undamaged && model.usesPlasticSubstrateHistory && intSlipHistory?.count == nGP) ? intSlipHistory : nil
        let etaEff = model.substrate.thicknessRatio * model.subAreaRatio
        let muUse = undamaged ? max(1e-3, abs(mu)) : mu
        let duGPs = fMesh.elemGPInterfaceDeltaU0
        let hasZ = (zFree.count == model.nFreeDOFs && !undamaged)
        let nFilmDOFs = model.nFilmDOFs
        let colors = elementColorBuckets(mesh: fMesh)

        fine.blocks.withUnsafeMutableBufferPointer { bBuf in
            fine.activeMask.withUnsafeBufferPointer { mBuf in
                nonisolated(unsafe) let bp = bBuf.baseAddress!
                nonisolated(unsafe) let mp = mBuf.baseAddress!

                for bucket in colors {
                    let runElem: @Sendable (Int) -> Void = { bIdx in
                        let ei = bucket[bIdx]
                        let fElem = fMesh.elements[ei]
                        let sElem = subMesh.elements[ei]
                        let n0 = fElem.nodes.0, n1 = fElem.nodes.1, n2 = fElem.nodes.2, n3 = fElem.nodes.3

                        let wf1 = hasZ ? (
                            fMesh.u1DOF[n0] >= 0 ? zFree[fMesh.u1DOF[n0]] : 0.0,
                            fMesh.u1DOF[n1] >= 0 ? zFree[fMesh.u1DOF[n1]] : 0.0,
                            fMesh.u1DOF[n2] >= 0 ? zFree[fMesh.u1DOF[n2]] : 0.0,
                            fMesh.u1DOF[n3] >= 0 ? zFree[fMesh.u1DOF[n3]] : 0.0
                        ) : (0.0, 0.0, 0.0, 0.0)
                        let wf2 = hasZ ? (
                            fMesh.u2DOF[n0] >= 0 ? zFree[fMesh.u2DOF[n0]] : 0.0,
                            fMesh.u2DOF[n1] >= 0 ? zFree[fMesh.u2DOF[n1]] : 0.0,
                            fMesh.u2DOF[n2] >= 0 ? zFree[fMesh.u2DOF[n2]] : 0.0,
                            fMesh.u2DOF[n3] >= 0 ? zFree[fMesh.u2DOF[n3]] : 0.0
                        ) : (0.0, 0.0, 0.0, 0.0)
                        let ws1 = hasZ ? (
                            subMesh.u1SubDOF[n0] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[n0]] : 0.0,
                            subMesh.u1SubDOF[n1] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[n1]] : 0.0,
                            subMesh.u1SubDOF[n2] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[n2]] : 0.0,
                            subMesh.u1SubDOF[n3] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[n3]] : 0.0
                        ) : (0.0, 0.0, 0.0, 0.0)
                        let ws2 = hasZ ? (
                            subMesh.u2SubDOF[n0] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[n0]] : 0.0,
                            subMesh.u2SubDOF[n1] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[n1]] : 0.0,
                            subMesh.u2SubDOF[n2] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[n2]] : 0.0,
                            subMesh.u2SubDOF[n3] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[n3]] : 0.0
                        ) : (0.0, 0.0, 0.0, 0.0)
                        let aN = hasZ ? (
                            min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[n0]])),
                            min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[n1]])),
                            min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[n2]])),
                            min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[n3]]))
                        ) : (0.0, 0.0, 0.0, 0.0)

                        let gpBase = ei * 4
                        let matE = model.film.elementMaterial(ei)
                        var ke = [Double](repeating: 0.0, count: 256)

                        for gIdx in 0..<fElem.gaussPoints.count {
                            let gp = fElem.gaussPoints[gIdx]
                            let sGP = sElem.gaussPoints[gIdx]
                            let wt = gp.weight
                            let sWT = sGP.weight
                            let flatGP = gpBase + gIdx
                            let baseF = model.film.baseStrainAtGP(elemIndex: ei, gpIndex: gIdx)
                            let baseS = model.subBaseStrainAtGP(elemIndex: ei, gpIndex: gIdx)

                            let cEffF: Voigt3x3
                            let d11: Double, d12: Double, d22: Double
                            let cEffS: Voigt3x3

                            if undamaged {
                                let evF = matE.evaluate(e11: muUse * baseF.0, e22: muUse * baseF.1, g12: muUse * baseF.2)
                                cEffF = evF.cPlus.combined(scaleA: 1.0 + model.film.kRes, with: evF.cMinus, scaleB: 1.0)
                                d11 = model.kInt; d12 = 0.0; d22 = model.kInt
                                cEffS = model.substrate.elasticVoigt
                            } else {
                                let wf1x = gp.dNdx.0 * wf1.0 + gp.dNdx.1 * wf1.1 + gp.dNdx.2 * wf1.2 + gp.dNdx.3 * wf1.3
                                let wf1y = gp.dNdy.0 * wf1.0 + gp.dNdy.1 * wf1.1 + gp.dNdy.2 * wf1.2 + gp.dNdy.3 * wf1.3
                                let wf2x = gp.dNdx.0 * wf2.0 + gp.dNdx.1 * wf2.1 + gp.dNdx.2 * wf2.2 + gp.dNdx.3 * wf2.3
                                let wf2y = gp.dNdy.0 * wf2.0 + gp.dNdy.1 * wf2.1 + gp.dNdy.2 * wf2.2 + gp.dNdy.3 * wf2.3
                                let aVal = gp.n.0 * aN.0 + gp.n.1 * aN.1 + gp.n.2 * aN.2 + gp.n.3 * aN.3
                                let evF = matE.evaluate(e11: mu * baseF.0 + wf1x, e22: mu * baseF.1 + wf2y, g12: mu * baseF.2 + wf1y + wf2x)
                                let gDeg = max(model.film.kRes, model.film.damageLaw.evalG(aVal).v + model.film.kRes)
                                cEffF = evF.cPlus.combined(scaleA: gDeg, with: evF.cMinus, scaleB: 1.0)

                                if model.interfacePlasticity == .linearElastic {
                                    d11 = model.kInt; d12 = 0.0; d22 = model.kInt
                                } else {
                                    let wf1V = gp.n.0 * wf1.0 + gp.n.1 * wf1.1 + gp.n.2 * wf1.2 + gp.n.3 * wf1.3
                                    let wf2V = gp.n.0 * wf2.0 + gp.n.1 * wf2.1 + gp.n.2 * wf2.2 + gp.n.3 * wf2.3
                                    let ws1V = sGP.n.0 * ws1.0 + sGP.n.1 * ws1.1 + sGP.n.2 * ws1.2 + sGP.n.3 * ws1.3
                                    let ws2V = sGP.n.0 * ws2.0 + sGP.n.1 * ws2.1 + sGP.n.2 * ws2.2 + sGP.n.3 * ws2.3
                                    let du0 = (duGPs != nil) ? duGPs![flatGP] : (0.0, 0.0)
                                    let iRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                                        w1: wf1V - ws1V + mu * du0.0, w2: wf2V - ws2V + mu * du0.1,
                                        wp1: iHist?.wp1[flatGP] ?? 0.0,
                                        wp2: iHist?.wp2[flatGP] ?? 0.0,
                                        pOld: iHist?.p[flatGP] ?? 0.0,
                                        kFound: model.kInt, tauY: model.interfaceYieldStress, hardH: model.interfaceHardeningH,
                                        preconditionerFloor: true
                                    )
                                    d11 = iRes.d11; d12 = iRes.d12; d22 = iRes.d22
                                }

                                if !model.substrate.isPlastic {
                                    cEffS = model.substrate.elasticVoigt
                                } else {
                                    let ws1x = sGP.dNdx.0 * ws1.0 + sGP.dNdx.1 * ws1.1 + sGP.dNdx.2 * ws1.2 + sGP.dNdx.3 * ws1.3
                                    let ws1y = sGP.dNdy.0 * ws1.0 + sGP.dNdy.1 * ws1.1 + sGP.dNdy.2 * ws1.2 + sGP.dNdy.3 * ws1.3
                                    let ws2x = sGP.dNdx.0 * ws2.0 + sGP.dNdx.1 * ws2.1 + sGP.dNdx.2 * ws2.2 + sGP.dNdx.3 * ws2.3
                                    let ws2y = sGP.dNdy.0 * ws2.0 + sGP.dNdy.1 * ws2.1 + sGP.dNdy.2 * ws2.2 + sGP.dNdy.3 * ws2.3
                                    cEffS = model.substrate.evaluate(
                                        e11: mu * baseS.0 + ws1x, e22: mu * baseS.1 + ws2y, g12: mu * baseS.2 + ws1y + ws2x,
                                        ep11Old: pHist?.ep11[flatGP] ?? 0.0,
                                        ep22Old: pHist?.ep22[flatGP] ?? 0.0,
                                        gp12Old: pHist?.gp12[flatGP] ?? 0.0,
                                        pOld: pHist?.p[flatGP] ?? 0.0,
                                        preconditionerFloor: true
                                    ).cAlg
                                }
                            }

                            @inline(__always) func t4(_ t: (Double, Double, Double, Double), _ c: Int) -> Double {
                                c == 0 ? t.0 : (c == 1 ? t.1 : (c == 2 ? t.2 : t.3))
                            }

                            for cA in 0..<4 {
                                let fxA = t4(gp.dNdx, cA), fyA = t4(gp.dNdy, cA), fnA = t4(gp.n, cA)
                                let sxA = t4(sGP.dNdx, cA), syA = t4(sGP.dNdy, cA), snA = t4(sGP.n, cA)
                                let cbf0 = cEffF.matVec(fxA, 0.0, fyA)
                                let cbf1 = cEffF.matVec(0.0, fyA, fxA)
                                let cbs0 = cEffS.matVec(sxA, 0.0, syA)
                                let cbs1 = cEffS.matVec(0.0, syA, sxA)
                                let r0 = cA * 4

                                for cB in 0..<4 {
                                    let fxB = t4(gp.dNdx, cB), fyB = t4(gp.dNdy, cB), fnB = t4(gp.n, cB)
                                    let sxB = t4(sGP.dNdx, cB), syB = t4(sGP.dNdy, cB), snB = t4(sGP.n, cB)
                                    let q0 = cB * 4

                                    let nnFF = wt * fnA * fnB
                                    let nnSS = wt * snA * snB
                                    let nnFS = -wt * fnA * snB

                                    // Film-Film (0..1, 0..1)
                                    ke[(r0 + 0) * 16 + (q0 + 0)] += wt * (cbf0.0 * fxB + cbf0.2 * fyB) + nnFF * d11
                                    ke[(r0 + 0) * 16 + (q0 + 1)] += wt * (cbf0.1 * fyB + cbf0.2 * fxB) + nnFF * d12
                                    ke[(r0 + 1) * 16 + (q0 + 0)] += wt * (cbf1.0 * fxB + cbf1.2 * fyB) + nnFF * d12
                                    ke[(r0 + 1) * 16 + (q0 + 1)] += wt * (cbf1.1 * fyB + cbf1.2 * fxB) + nnFF * d22

                                    // Sub-Sub (2..3, 2..3)
                                    let subW = sWT * etaEff
                                    ke[(r0 + 2) * 16 + (q0 + 2)] += subW * (cbs0.0 * sxB + cbs0.2 * syB) + nnSS * d11
                                    ke[(r0 + 2) * 16 + (q0 + 3)] += subW * (cbs0.1 * syB + cbs0.2 * sxB) + nnSS * d12
                                    ke[(r0 + 3) * 16 + (q0 + 2)] += subW * (cbs1.0 * sxB + cbs1.2 * syB) + nnSS * d12
                                    ke[(r0 + 3) * 16 + (q0 + 3)] += subW * (cbs1.1 * syB + cbs1.2 * sxB) + nnSS * d22

                                    // Film-Sub (-int) (0..1, 2..3) and symmetric transpose (2..3, 0..1)
                                    let fs00 = nnFS * d11
                                    let fs01 = nnFS * d12
                                    let fs11 = nnFS * d22
                                    ke[(r0 + 0) * 16 + (q0 + 2)] += fs00
                                    ke[(r0 + 0) * 16 + (q0 + 3)] += fs01
                                    ke[(r0 + 1) * 16 + (q0 + 2)] += fs01
                                    ke[(r0 + 1) * 16 + (q0 + 3)] += fs11

                                    ke[(q0 + 2) * 16 + (r0 + 0)] += fs00
                                    ke[(q0 + 3) * 16 + (r0 + 0)] += fs01
                                    ke[(q0 + 2) * 16 + (r0 + 1)] += fs01
                                    ke[(q0 + 3) * 16 + (r0 + 1)] += fs11
                                }
                            }
                        }

                        ke.withUnsafeBufferPointer { kBuf in
                            accumulateQuadToStencil(blocksPtr: bp, maskPtr: mp, nodes: fElem.nodes, d: 4, ke: kBuf.baseAddress!)
                        }
                    }

                    if nElems >= 2048 && bucket.count >= 64 {
                        DispatchQueue.concurrentPerform(iterations: bucket.count, execute: runElem)
                    } else {
                        for bIdx in 0..<bucket.count { runElem(bIdx) }
                    }
                }
            }
        }

        if !fMesh.hasDirichletU && !subMesh.hasDirichletU && !fMesh.pinRigidModes && !subMesh.pinRigidModes {
            var maxDiag = 0.0
            for nd in 0..<fMesh.nNodes {
                let b = (nd * 5) * 16
                for c in 0..<4 where fine.activeMask[nd * 4 + c] {
                    maxDiag = max(maxDiag, abs(fine.blocks[b + c * 4 + c]))
                }
            }
            let reg = max(1e-12, 1e-9 * maxDiag)
            for nd in 0..<fMesh.nNodes {
                let b = (nd * 5) * 16
                for c in 0..<4 where fine.activeMask[nd * 4 + c] {
                    fine.blocks[b + c * 4 + c] += reg
                }
            }
        }

        return buildHierarchy(from: fine, freeToNodal: freeToNodal)
    }
}
