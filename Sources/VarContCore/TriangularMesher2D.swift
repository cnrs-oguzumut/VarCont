import Foundation

// MARK: - Refinement Zone & Quality DTOs

/// Shape kind for a user-placed non-uniform mesh refinement zone in Geometry Studio.
public enum RefinementZoneKind2D: String, CaseIterable, Identifiable, Sendable, Codable {
    case box = "Box / Corridor"
    case circle = "Circle / Tip"

    public var id: String { rawValue }
}

/// User-placed non-uniform mesh refinement region (normalized coordinates in `[0, 1]` of domain `Lx × Ly`).
public struct RefinementZone2D: Identifiable, Equatable, Sendable, Codable {
    public var id: UUID
    public var label: String
    public var enabled: Bool
    public var kind: RefinementZoneKind2D
    public var cx: Double
    public var cy: Double
    public var width: Double
    public var height: Double
    public var radius: Double
    public var angleDeg: Double
    /// Local refinement factor `h_max / h_local` (`1.0` = no refinement, up to `10.0`).
    public var refinementRatio: Double

    public init(
        id: UUID = UUID(),
        label: String = "Refinement Zone",
        enabled: Bool = true,
        kind: RefinementZoneKind2D = .box,
        cx: Double = 0.5,
        cy: Double = 0.5,
        width: Double = 0.45,
        height: Double = 0.14,
        radius: Double = 0.18,
        angleDeg: Double = 0.0,
        refinementRatio: Double = 3.0
    ) {
        self.id = id
        self.label = label
        self.enabled = enabled
        self.kind = kind
        self.cx = cx
        self.cy = cy
        self.width = width
        self.height = height
        self.radius = radius
        self.angleDeg = angleDeg
        self.refinementRatio = refinementRatio
    }

    enum CodingKeys: String, CodingKey {
        case id, label, enabled, kind, cx, cy, width, height, radius, angleDeg, refinementRatio
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? "Refinement Zone"
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        kind = try c.decodeIfPresent(RefinementZoneKind2D.self, forKey: .kind) ?? .box
        cx = try c.decodeIfPresent(Double.self, forKey: .cx) ?? 0.5
        cy = try c.decodeIfPresent(Double.self, forKey: .cy) ?? 0.5
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 0.45
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 0.14
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? 0.18
        angleDeg = try c.decodeIfPresent(Double.self, forKey: .angleDeg) ?? 0.0
        refinementRatio = try c.decodeIfPresent(Double.self, forKey: .refinementRatio) ?? 3.0
    }
}

/// Quality and sizing summary for a generated P1 triangular mesh.
public struct TriMeshQualityStats: Sendable, Equatable {
    public let minAngleDeg: Double
    public let minQualityRatio: Double // 4*sqrt(3)*A / sum(l_i^2) in [0, 1]
    public let hMin: Double
    public let hMax: Double
    public let vertexCount: Int
    public let triangleCount: Int

    public init(
        minAngleDeg: Double,
        minQualityRatio: Double,
        hMin: Double,
        hMax: Double,
        vertexCount: Int,
        triangleCount: Int
    ) {
        self.minAngleDeg = minAngleDeg
        self.minQualityRatio = minQualityRatio
        self.hMin = hMin
        self.hMax = hMax
        self.vertexCount = vertexCount
        self.triangleCount = triangleCount
    }
}

// MARK: - Deterministic Mesh Size Field

/// Lipschitz-graded element target size field `h(x, y) ∈ [hMin, hMax]` driven by geometric features,
/// pre-crack tips/segments, Voronoi grain boundaries, and user-placed refinement zones.
struct MeshSizeField2D: Sendable {
    let lx: Double
    let ly: Double
    let hMax: Double
    let hMin: Double
    let gradingRate: Double // >= 1.05
    let periodicX: Bool
    let periodicY: Bool

    let crackSegments: [(x1: Double, y1: Double, x2: Double, y2: Double, hTarget: Double)]
    let crackTips: [(x: Double, y: Double, hTarget: Double)]
    let zones: [(zone: RefinementZone2D, hTarget: Double)]
    let cutoutConfig: MacroscopicGeometryConfig2D?
    let refineCutouts: Bool
    let hCutout: Double
    let refineCurvedOuter: Bool
    let hOuter: Double
    let polycrystal: PolycrystalMicrostructure2D?
    let hGB: Double

    @inline(__always)
    private func deltaPer(_ d: Double, _ period: Double, _ isPer: Bool) -> Double {
        guard isPer else { return d }
        let half = 0.5 * period
        var v = d
        while v > half { v -= period }
        while v < -half { v += period }
        return v
    }

    @inline(__always)
    private func distToSegment(x: Double, y: Double, x1: Double, y1: Double, x2: Double, y2: Double) -> Double {
        let sx = deltaPer(x2 - x1, lx, periodicX)
        let sy = deltaPer(y2 - y1, ly, periodicY)
        let px = deltaPer(x - x1, lx, periodicX)
        let py = deltaPer(y - y1, ly, periodicY)
        let len2 = sx * sx + sy * sy
        let t = len2 > 1e-18 ? min(1.0, max(0.0, (px * sx + py * sy) / len2)) : 0.0
        return hypot(px - t * sx, py - t * sy)
    }

    @inline(__always)
    func targetH(x: Double, y: Double) -> Double {
        let slope = max(0.05, gradingRate - 1.0)
        var h = hMax

        for tip in crackTips {
            let dx = deltaPer(x - tip.x, lx, periodicX)
            let dy = deltaPer(y - tip.y, ly, periodicY)
            let d = hypot(dx, dy)
            let cand = tip.hTarget + slope * max(0.0, d - 1.2 * tip.hTarget)
            if cand < h { h = cand }
        }
        for seg in crackSegments {
            let d = distToSegment(x: x, y: y, x1: seg.x1, y1: seg.y1, x2: seg.x2, y2: seg.y2)
            let cand = seg.hTarget + slope * max(0.0, d - 0.8 * seg.hTarget)
            if cand < h { h = cand }
        }
        for entry in zones {
            let z = entry.zone
            let dx = deltaPer(x - z.cx * lx, lx, periodicX)
            let dy = deltaPer(y - z.cy * ly, ly, periodicY)
            let d: Double
            switch z.kind {
            case .circle:
                let r = max(0.01, z.radius) * min(lx, ly)
                d = max(0.0, hypot(dx, dy) - r)
            case .box:
                let rad = z.angleDeg * (.pi / 180.0)
                let cs = cos(rad), sn = sin(rad)
                let lxR = cs * dx + sn * dy
                let lyR = -sn * dx + cs * dy
                let hw = 0.5 * max(0.01, z.width) * lx
                let hh = 0.5 * max(0.01, z.height) * ly
                let qx = max(0.0, abs(lxR) - hw)
                let qy = max(0.0, abs(lyR) - hh)
                d = hypot(qx, qy)
            }
            let cand = entry.hTarget + slope * d
            if cand < h { h = cand }
        }
        if let cfg = cutoutConfig {
            if refineCutouts {
                for cut in cfg.cutouts where cut.enabled {
                    let dc = abs(cfg.cutoutSignedDistance(cut, x: x, y: y, lx: lx, ly: ly))
                    let cand = hCutout + slope * max(0.0, dc - 0.5 * hCutout)
                    if cand < h { h = cand }
                }
            }
            if refineCurvedOuter && cfg.shape != .rectangle {
                let dO = abs(cfg.baseOuterSignedDistance(x: x, y: y, lx: lx, ly: ly))
                let cand = hOuter + slope * max(0.0, dO - 0.5 * hOuter)
                if cand < h { h = cand }
            }
        }
        if let poly = polycrystal, poly.grains.count > 1 {
            let hit = poly.nearestTwoGrains(x: x, y: y)
            let cand = hGB + slope * max(0.0, hit.dGB - 0.5 * hGB)
            if cand < h { h = cand }
        }
        return min(hMax, max(hMin, h))
    }

    static func make(
        config: MacroscopicGeometryConfig2D?,
        nx: Int,
        ny: Int,
        lx: Double,
        ly: Double,
        periodicX: Bool,
        periodicY: Bool,
        refinementRatio: Double,
        gradingRate: Double,
        refineCrackTips: Bool,
        refineCutouts: Bool,
        refineCurvedBoundaries: Bool,
        refineGrainBoundaries: Bool,
        refinementZones: [RefinementZone2D],
        polycrystal: PolycrystalMicrostructure2D?
    ) -> MeshSizeField2D {
        let safeLx = max(0.05, lx)
        let safeLy = max(0.05, ly)
        let hMax = max(safeLx / Double(max(4, nx)), safeLy / Double(max(4, ny)))
        let safeRatio = min(10.0, max(1.0, refinementRatio.isFinite ? refinementRatio : 1.0))
        let hMinGlobal = hMax / safeRatio
        let safeGrade = min(2.0, max(1.10, gradingRate.isFinite ? gradingRate : 1.35))

        var tips: [(Double, Double, Double)] = []
        var segs: [(Double, Double, Double, Double, Double)] = []
        if let cfg = config, refineCrackTips && safeRatio > 1.01 {
            let hTip = hMinGlobal
            let hSeg = hMax / max(1.0, 0.75 * safeRatio)
            for c in cfg.preCracks where c.enabled {
                let x1 = c.x1 * safeLx, y1 = c.y1 * safeLy
                let x2 = c.x2 * safeLx, y2 = c.y2 * safeLy
                segs.append((x1, y1, x2, y2, hSeg))
                tips.append((x1, y1, hTip))
                tips.append((x2, y2, hTip))
            }
        }

        var zList: [(RefinementZone2D, Double)] = []
        var minZoneH = hMax
        for z in refinementZones where z.enabled {
            let r = min(10.0, max(1.0, z.refinementRatio.isFinite ? z.refinementRatio : 1.0))
            if r > 1.01 {
                let hz = hMax / r
                zList.append((z, hz))
                if hz < minZoneH { minZoneH = hz }
            }
        }

        let hCut = (refineCutouts && safeRatio > 1.01) ? (hMax / max(1.0, 0.85 * safeRatio)) : hMax
        let hOut = (refineCurvedBoundaries && safeRatio > 1.01) ? (hMax / max(1.0, 0.65 * safeRatio)) : hMax
        let hGB = (refineGrainBoundaries && polycrystal != nil && safeRatio > 1.01) ? (hMax / max(1.0, 0.60 * safeRatio)) : hMax

        var actualHMin = hMax
        if !tips.isEmpty { actualHMin = min(actualHMin, hMinGlobal) }
        if !zList.isEmpty && minZoneH < actualHMin { actualHMin = minZoneH }
        if let cfg = config {
            if refineCutouts && safeRatio > 1.01 && cfg.cutouts.contains(where: { $0.enabled }) {
                actualHMin = min(actualHMin, hCut)
            }
            if refineCurvedBoundaries && safeRatio > 1.01 && cfg.shape != .rectangle {
                actualHMin = min(actualHMin, hOut)
            }
        }
        if refineGrainBoundaries && safeRatio > 1.01, let poly = polycrystal, poly.grains.count > 1 {
            actualHMin = min(actualHMin, hGB)
        }

        return MeshSizeField2D(
            lx: safeLx, ly: safeLy, hMax: hMax, hMin: actualHMin,
            gradingRate: safeGrade, periodicX: periodicX, periodicY: periodicY,
            crackSegments: segs, crackTips: tips, zones: zList,
            cutoutConfig: config,
            refineCutouts: refineCutouts && safeRatio > 1.01, hCutout: hCut,
            refineCurvedOuter: refineCurvedBoundaries && safeRatio > 1.01, hOuter: hOut,
            polycrystal: (refineGrainBoundaries && safeRatio > 1.01) ? polycrystal : nil, hGB: hGB
        )
    }
}

// MARK: - Deterministic Constrained Bowyer–Watson Delaunay Mesher

public enum TriangularMesher2D {

    private struct EdgeKey: Hashable, Comparable {
        let a: Int
        let b: Int
        init(_ u: Int, _ v: Int) {
            if u < v { a = u; b = v } else { a = v; b = u }
        }
        static func < (lhs: EdgeKey, rhs: EdgeKey) -> Bool {
            lhs.a != rhs.a ? lhs.a < rhs.a : lhs.b < rhs.b
        }
    }

    private struct SplitMix64 {
        var state: UInt64
        init(seed: UInt64) {
            self.state = (seed == 0) ? 0x9E3779B97F4A7C15 : seed
        }
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func nextUnit() -> Double {
            Double(next() >> 11) * (1.0 / Double(1 << 53))
        }
    }

    @inline(__always)
    private static func orient2D(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double, _ cx: Double, _ cy: Double) -> Double {
        (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
    }

    /// Positive iff `d` lies strictly inside the circumcircle of CCW triangle `(a, b, c)`.
    @inline(__always)
    private static func inCircle(
        _ ax: Double, _ ay: Double,
        _ bx: Double, _ by: Double,
        _ cx: Double, _ cy: Double,
        _ dx: Double, _ dy: Double
    ) -> Double {
        let adx = ax - dx, ady = ay - dy
        let bdx = bx - dx, bdy = by - dy
        let cdx = cx - dx, cdy = cy - dy
        let alift = adx * adx + ady * ady
        let blift = bdx * bdx + bdy * bdy
        let clift = cdx * cdx + cdy * cdy
        return adx * (bdy * clift - blift * cdy)
             - ady * (bdx * clift - blift * cdx)
             + alift * (bdx * cdy - bdy * cdx)
    }

    @inline(__always)
    private static func segmentsProperlyIntersect(
        _ ax: Double, _ ay: Double, _ bx: Double, _ by: Double,
        _ cx: Double, _ cy: Double, _ dx: Double, _ dy: Double,
        tol: Double = 1e-13
    ) -> Bool {
        let o1 = orient2D(ax, ay, bx, by, cx, cy)
        let o2 = orient2D(ax, ay, bx, by, dx, dy)
        let o3 = orient2D(cx, cy, dx, dy, ax, ay)
        let o4 = orient2D(cx, cy, dx, dy, bx, by)
        return ((o1 > tol && o2 < -tol) || (o1 < -tol && o2 > tol)) &&
               ((o3 > tol && o4 < -tol) || (o3 < -tol && o4 > tol))
    }

    /// Strictly deterministic Bowyer–Watson Delaunay triangulation of `(xs, ys)` with optional constrained edge recovery.
    private static func delaunayTriangulate(
        xs: [Double],
        ys: [Double],
        constraints: [(Int, Int)] = []
    ) -> [(Int, Int, Int)] {
        let n = xs.count
        guard n >= 3 else { return [] }

        var minX = Double.infinity, maxX = -Double.infinity
        var minY = Double.infinity, maxY = -Double.infinity
        for i in 0..<n {
            if xs[i] < minX { minX = xs[i] }
            if xs[i] > maxX { maxX = xs[i] }
            if ys[i] < minY { minY = ys[i] }
            if ys[i] > maxY { maxY = ys[i] }
        }
        let cx = 0.5 * (minX + maxX)
        let cy = 0.5 * (minY + maxY)
        let span = max(1e-4, max(maxX - minX, maxY - minY))
        let R = 25.0 * span

        var px = xs
        var py = ys
        let s0 = n, s1 = n + 1, s2 = n + 2
        px.append(cx - R); py.append(cy - R)
        px.append(cx + R); py.append(cy - R)
        px.append(cx);       py.append(cy + 2.0 * R)

        // Spatial insertion order via Morton-like deterministic sort keeps cavity sizes O(1)
        let invSpan = 1.0 / span
        let order = (0..<n).sorted { i, j in
            let gxI = Int(((px[i] - minX) * invSpan * 64.0).rounded(.down))
            let gyI = Int(((py[i] - minY) * invSpan * 64.0).rounded(.down))
            let gxJ = Int(((px[j] - minX) * invSpan * 64.0).rounded(.down))
            let gyJ = Int(((py[j] - minY) * invSpan * 64.0).rounded(.down))
            if gxI != gxJ { return gxI < gxJ }
            if gyI != gyJ { return (gxI & 1 == 0) ? (gyI < gyJ) : (gyI > gyJ) }
            if px[i] != px[j] { return px[i] < px[j] }
            return py[i] < py[j]
        }

        // Circumcircle cache & adjacency per triangle for O(N) walk-and-BFS Bowyer–Watson.
        // Invariant: (a, b, c) is CCW; n0 is opposite a (across b->c), n1 opposite b (c->a), n2 opposite c (a->b).
        struct Tri {
            var a: Int
            var b: Int
            var c: Int
            var n0: Int
            var n1: Int
            var n2: Int
            var ccx: Double
            var ccy: Double
            var r2: Double
            var alive: Bool
        }
        @inline(__always) func makeTri(_ a: Int, _ b: Int, _ c: Int, n0: Int = -1, n1: Int = -1, n2: Int = -1) -> Tri {
            var i0 = a, i1 = b, i2 = c
            var m0 = n0, m1 = n1, m2 = n2
            let o = orient2D(px[i0], py[i0], px[i1], py[i1], px[i2], py[i2])
            if o < 0.0 {
                swap(&i1, &i2)
                swap(&m1, &m2)
            }
            let ax = px[i0], ay = py[i0]
            let bxL = px[i1] - ax, byL = py[i1] - ay
            let cxL = px[i2] - ax, cyL = py[i2] - ay
            let d = 2.0 * (bxL * cyL - byL * cxL)
            if abs(d) < 1e-24 {
                return Tri(a: i0, b: i1, c: i2, n0: m0, n1: m1, n2: m2, ccx: ax + (bxL + cxL) / 3.0, ccy: ay + (byL + cyL) / 3.0, r2: 1e30, alive: true)
            }
            let b2 = bxL * bxL + byL * byL
            let c2 = cxL * cxL + cyL * cyL
            let uxL = (cyL * b2 - byL * c2) / d
            let uyL = (bxL * c2 - cxL * b2) / d
            return Tri(a: i0, b: i1, c: i2, n0: m0, n1: m1, n2: m2, ccx: ax + uxL, ccy: ay + uyL, r2: uxL * uxL + uyL * uyL, alive: true)
        }

        let span2 = span * span
        let span4 = span2 * span2
        let walkTol = -1e-14 * span2
        let dupTol2 = (1e-12 * span) * (1e-12 * span)
        let icTol = 1e-14 * span4
        let edgeDegTol = 1e-16 * span2

        var tris: [Tri] = [makeTri(s0, s1, s2)]
        tris.reserveCapacity(n * 2 + 8)
        var freeSlots: [Int] = []
        var badStamp: [Int] = [0]
        badStamp.reserveCapacity(n * 2 + 8)
        var stamp = 0
        var lastTri = 0
        var badIdx: [Int] = []
        var queue: [Int] = []

        struct BdyEdge {
            var u: Int
            var v: Int
            var outTri: Int
            var badTri: Int
        }
        var bdyEdges: [BdyEdge] = []
        var fanSlots: [Int] = []

        @inline(__always) func inCavity(_ ti: Int, _ qx: Double, _ qy: Double) -> Bool {
            let t = tris[ti]
            let dx = qx - t.ccx, dy = qy - t.ccy
            let d2 = dx * dx + dy * dy
            let tol = 1e-11 * max(1e-24 * span2, t.r2)
            if d2 <= t.r2 + tol {
                let ic = inCircle(px[t.a], py[t.a], px[t.b], py[t.b], px[t.c], py[t.c], qx, qy)
                if ic > icTol { return true }
                if abs(ic) <= icTol && d2 < t.r2 - tol { return true }
            }
            return false
        }

        @inline(__always) func replaceNeighbor(_ ti: Int, oldNb: Int, u: Int, v: Int, newNb: Int) {
            let t = tris[ti]
            if t.n0 == oldNb && ((t.b == u && t.c == v) || (t.b == v && t.c == u)) {
                tris[ti].n0 = newNb
            } else if t.n1 == oldNb && ((t.c == u && t.a == v) || (t.c == v && t.a == u)) {
                tris[ti].n1 = newNb
            } else if t.n2 == oldNb && ((t.a == u && t.b == v) || (t.a == v && t.b == u)) {
                tris[ti].n2 = newNb
            }
        }

        func collectBoundaryEdges() {
            bdyEdges.removeAll(keepingCapacity: true)
            for ti in badIdx {
                let t = tris[ti]
                // Directed CCW boundary edges (u -> v) leaving bad cavity keep cavity interior on left.
                if t.n0 < 0 || !tris[t.n0].alive || badStamp[t.n0] != stamp {
                    let outT = (t.n0 >= 0 && tris[t.n0].alive) ? t.n0 : -1
                    bdyEdges.append(BdyEdge(u: t.b, v: t.c, outTri: outT, badTri: ti))
                }
                if t.n1 < 0 || !tris[t.n1].alive || badStamp[t.n1] != stamp {
                    let outT = (t.n1 >= 0 && tris[t.n1].alive) ? t.n1 : -1
                    bdyEdges.append(BdyEdge(u: t.c, v: t.a, outTri: outT, badTri: ti))
                }
                if t.n2 < 0 || !tris[t.n2].alive || badStamp[t.n2] != stamp {
                    let outT = (t.n2 >= 0 && tris[t.n2].alive) ? t.n2 : -1
                    bdyEdges.append(BdyEdge(u: t.a, v: t.b, outTri: outT, badTri: ti))
                }
            }
        }

        for pIdx in order {
            let qx = px[pIdx], qy = py[pIdx]

            // 1. O(1)-amortized walk point location from last inserted triangle
            var cur = lastTri
            if cur < 0 || cur >= tris.count || !tris[cur].alive {
                cur = -1
                for ti in 0..<tris.count where tris[ti].alive { cur = ti; break }
            }
            guard cur >= 0 else { continue }

            let maxWalk = max(64, tris.count)
            var walkSteps = 0
            while walkSteps < maxWalk {
                walkSteps += 1
                let t = tris[cur]
                if t.n0 >= 0 && orient2D(px[t.b], py[t.b], px[t.c], py[t.c], qx, qy) < walkTol {
                    cur = t.n0
                } else if t.n1 >= 0 && orient2D(px[t.c], py[t.c], px[t.a], py[t.a], qx, qy) < walkTol {
                    cur = t.n1
                } else if t.n2 >= 0 && orient2D(px[t.a], py[t.a], px[t.b], py[t.b], qx, qy) < walkTol {
                    cur = t.n2
                } else {
                    break
                }
            }

            // Duplicate guard against located triangle vertices
            let ct = tris[cur]
            let d0 = (px[ct.a] - qx) * (px[ct.a] - qx) + (py[ct.a] - qy) * (py[ct.a] - qy)
            let d1 = (px[ct.b] - qx) * (px[ct.b] - qx) + (py[ct.b] - qy) * (py[ct.b] - qy)
            let d2 = (px[ct.c] - qx) * (px[ct.c] - qx) + (py[ct.c] - qy) * (py[ct.c] - qy)
            if d0 <= dupTol2 || d1 <= dupTol2 || d2 <= dupTol2 { continue }

            // Confirm seed triangle is in cavity; rare fallback scan if nearly cocircular/collinear walk missed
            var startTri = -1
            if inCavity(cur, qx, qy) {
                startTri = cur
            } else {
                for ti in 0..<tris.count where tris[ti].alive {
                    if inCavity(ti, qx, qy) {
                        startTri = ti
                        break
                    }
                }
            }
            guard startTri >= 0 else { continue }
            if startTri != cur {
                let st = tris[startTri]
                let sd0 = (px[st.a] - qx) * (px[st.a] - qx) + (py[st.a] - qy) * (py[st.a] - qy)
                let sd1 = (px[st.b] - qx) * (px[st.b] - qx) + (py[st.b] - qy) * (py[st.b] - qy)
                let sd2 = (px[st.c] - qx) * (px[st.c] - qx) + (py[st.c] - qy) * (py[st.c] - qy)
                if sd0 <= dupTol2 || sd1 <= dupTol2 || sd2 <= dupTol2 { continue }
            }

            // 2. O(1)-amortized BFS cavity expansion using neighbor links
            stamp &+= 1
            if stamp == Int.max {
                for i in 0..<badStamp.count { badStamp[i] = 0 }
                stamp = 1
            }
            badIdx.removeAll(keepingCapacity: true)
            queue.removeAll(keepingCapacity: true)
            badStamp[startTri] = stamp
            badIdx.append(startTri)
            queue.append(startTri)
            var qHead = 0
            while qHead < queue.count {
                let ti = queue[qHead]
                qHead += 1
                let t = tris[ti]
                let nb0 = t.n0, nb1 = t.n1, nb2 = t.n2
                if nb0 >= 0 && tris[nb0].alive && badStamp[nb0] != stamp && inCavity(nb0, qx, qy) {
                    badStamp[nb0] = stamp
                    badIdx.append(nb0)
                    queue.append(nb0)
                }
                if nb1 >= 0 && tris[nb1].alive && badStamp[nb1] != stamp && inCavity(nb1, qx, qy) {
                    badStamp[nb1] = stamp
                    badIdx.append(nb1)
                    queue.append(nb1)
                }
                if nb2 >= 0 && tris[nb2].alive && badStamp[nb2] != stamp && inCavity(nb2, qx, qy) {
                    badStamp[nb2] = stamp
                    badIdx.append(nb2)
                    queue.append(nb2)
                }
            }

            // 3. Star-shaped cavity repair (ensures every fan triangle has strictly positive area)
            var validCavity = false
            let maxRepairRings = max(32, min(tris.count, 256))
            for _ in 0..<maxRepairRings {
                collectBoundaryEdges()
                guard bdyEdges.count >= 3 else { break }
                var addedAny = false
                for e in bdyEdges {
                    if orient2D(px[e.u], py[e.u], px[e.v], py[e.v], qx, qy) <= edgeDegTol {
                        if e.outTri >= 0 && tris[e.outTri].alive && badStamp[e.outTri] != stamp {
                            badStamp[e.outTri] = stamp
                            badIdx.append(e.outTri)
                            addedAny = true
                        }
                    }
                }
                if !addedAny {
                    validCavity = bdyEdges.allSatisfy { orient2D(px[$0.u], py[$0.u], px[$0.v], py[$0.v], qx, qy) > edgeDegTol }
                    break
                }
            }
            guard validCavity else { continue }

            // 4. Mark bad triangles dead and create fan triangles with exact neighbor links
            for ti in badIdx {
                tris[ti].alive = false
                freeSlots.append(ti)
            }
            fanSlots.removeAll(keepingCapacity: true)
            for e in bdyEdges {
                // orient2D(u, v, pIdx) > edgeDegTol guarantees no swap inside makeTri:
                // (a, b, c) == (u, v, pIdx), so n2 = outTri (opposite pIdx), n0 across v->pIdx, n1 across pIdx->u.
                let nt = makeTri(e.u, e.v, pIdx, n0: -1, n1: -1, n2: e.outTri)
                let slot: Int
                if let reused = freeSlots.popLast() {
                    tris[reused] = nt
                    slot = reused
                } else {
                    slot = tris.count
                    tris.append(nt)
                    badStamp.append(0)
                }
                fanSlots.append(slot)
                if e.outTri >= 0 && tris[e.outTri].alive {
                    replaceNeighbor(e.outTri, oldNb: e.badTri, u: e.u, v: e.v, newNb: slot)
                }
            }

            // Link adjacent fan triangles around pIdx
            let nFan = bdyEdges.count
            if nFan <= 24 {
                for i in 0..<nFan {
                    let vEnd = bdyEdges[i].v
                    let si = fanSlots[i]
                    for j in 0..<nFan where j != i && bdyEdges[j].u == vEnd {
                        let sj = fanSlots[j]
                        tris[si].n0 = sj
                        tris[sj].n1 = si
                        break
                    }
                }
            } else {
                var startMap: [Int: Int] = [:]
                startMap.reserveCapacity(nFan)
                for j in 0..<nFan { startMap[bdyEdges[j].u] = fanSlots[j] }
                for i in 0..<nFan {
                    if let sj = startMap[bdyEdges[i].v] {
                        let si = fanSlots[i]
                        tris[si].n0 = sj
                        tris[sj].n1 = si
                    }
                }
            }
            if let firstFan = fanSlots.first {
                lastTri = firstFan
            }
        }

        // Remove super-triangle vertices
        var out: [(Int, Int, Int)] = []
        out.reserveCapacity(tris.count)
        for t in tris where t.alive && t.a < n && t.b < n && t.c < n {
            if orient2D(px[t.a], py[t.a], px[t.b], py[t.b], px[t.c], py[t.c]) > edgeDegTol {
                out.append((t.a, t.b, t.c))
            }
        }

        if !constraints.isEmpty {
            recoverConstraints(xs: xs, ys: ys, tris: &out, constraints: constraints)
        }
        return out
    }

    /// Deterministic edge-flip recovery for constrained boundary/cutout/pre-crack segments.
    private static func recoverConstraints(
        xs: [Double],
        ys: [Double],
        tris: inout [(Int, Int, Int)],
        constraints: [(Int, Int)]
    ) {
        let locked = Set(constraints.map { EdgeKey($0.0, $0.1) })
        func buildEdgeMap(_ ts: [(Int, Int, Int)]) -> [EdgeKey: [Int]] {
            var map: [EdgeKey: [Int]] = [:]
            map.reserveCapacity(ts.count * 2)
            for (ti, t) in ts.enumerated() {
                map[EdgeKey(t.0, t.1), default: []].append(ti)
                map[EdgeKey(t.1, t.2), default: []].append(ti)
                map[EdgeKey(t.2, t.0), default: []].append(ti)
            }
            return map
        }
        func oppositeVertex(_ t: (Int, Int, Int), _ a: Int, _ b: Int) -> Int {
            if t.0 != a && t.0 != b { return t.0 }
            if t.1 != a && t.1 != b { return t.1 }
            return t.2
        }

        var minBX = Double.infinity, maxBX = -Double.infinity
        var minBY = Double.infinity, maxBY = -Double.infinity
        for i in 0..<xs.count {
            if xs[i] < minBX { minBX = xs[i] }
            if xs[i] > maxBX { maxBX = xs[i] }
            if ys[i] < minBY { minBY = ys[i] }
            if ys[i] > maxBY { maxBY = ys[i] }
        }
        let span = max(1e-6, max(maxBX - minBX, maxBY - minBY))
        let oTol = 1e-14 * span * span

        var edgeMap = buildEdgeMap(tris)
        for (cu, cv) in constraints {
            let ck = EdgeKey(cu, cv)
            if cu == cv || edgeMap[ck] != nil { continue }

            let ux = xs[cu], uy = ys[cu]
            let vx = xs[cv], vy = ys[cv]
            var guardIters = 0
            while edgeMap[ck] == nil && guardIters < 64 {
                guardIters += 1
                // Collect crossing non-locked interior edges in deterministic sorted order
                var crossing: [EdgeKey] = []
                for (ek, owners) in edgeMap where owners.count == 2 && !locked.contains(ek) {
                    if ek.a == cu || ek.a == cv || ek.b == cu || ek.b == cv { continue }
                    if segmentsProperlyIntersect(ux, uy, vx, vy, xs[ek.a], ys[ek.a], xs[ek.b], ys[ek.b], tol: 1e-13 * span * span) {
                        crossing.append(ek)
                    }
                }
                if crossing.isEmpty { break }
                crossing.sort()

                var flipped = false
                for ek in crossing {
                    guard let owners = edgeMap[ek], owners.count == 2 else { continue }
                    let t1Idx = owners[0], t2Idx = owners[1]
                    let t1 = tris[t1Idx], t2 = tris[t2Idx]
                    let p = ek.a, q = ek.b
                    let r = oppositeVertex(t1, p, q)
                    let s = oppositeVertex(t2, p, q)
                    guard r != s else { continue }
                    // Strictly convex quad check
                    let o1 = orient2D(xs[r], ys[r], xs[s], ys[s], xs[p], ys[p])
                    let o2 = orient2D(xs[r], ys[r], xs[s], ys[s], xs[q], ys[q])
                    if (o1 > oTol && o2 < -oTol) || (o1 < -oTol && o2 > oTol) {
                        var nt1 = (r, s, p)
                        if orient2D(xs[nt1.0], ys[nt1.0], xs[nt1.1], ys[nt1.1], xs[nt1.2], ys[nt1.2]) < 0 { nt1 = (r, p, s) }
                        var nt2 = (r, s, q)
                        if orient2D(xs[nt2.0], ys[nt2.0], xs[nt2.1], ys[nt2.1], xs[nt2.2], ys[nt2.2]) < 0 { nt2 = (r, q, s) }
                        tris[t1Idx] = nt1
                        tris[t2Idx] = nt2
                        edgeMap = buildEdgeMap(tris)
                        flipped = true
                        break
                    }
                }
                if !flipped { break }
            }
        }
    }

    /// Constrained Lawson Delaunay edge flips preserving locked edges.
    private static func lawsonFlip(
        xs: [Double],
        ys: [Double],
        tris: inout [(Int, Int, Int)],
        lockedEdges: Set<EdgeKey>,
        maxPasses: Int = 8
    ) {
        func opposite(_ t: (Int, Int, Int), _ a: Int, _ b: Int) -> Int {
            if t.0 != a && t.0 != b { return t.0 }
            if t.1 != a && t.1 != b { return t.1 }
            return t.2
        }
        for _ in 0..<maxPasses {
            var edgeMap: [EdgeKey: [Int]] = [:]
            edgeMap.reserveCapacity(tris.count * 2)
            for (ti, t) in tris.enumerated() {
                edgeMap[EdgeKey(t.0, t.1), default: []].append(ti)
                edgeMap[EdgeKey(t.1, t.2), default: []].append(ti)
                edgeMap[EdgeKey(t.2, t.0), default: []].append(ti)
            }
            let keys = edgeMap.keys.sorted()
            var anyFlip = false
            var touched = [Bool](repeating: false, count: tris.count)
            for ek in keys where !lockedEdges.contains(ek) {
                guard let owners = edgeMap[ek], owners.count == 2 else { continue }
                let i1 = owners[0], i2 = owners[1]
                if touched[i1] || touched[i2] { continue }
                let t1 = tris[i1], t2 = tris[i2]
                let p = ek.a, q = ek.b
                let r = opposite(t1, p, q)
                let s = opposite(t2, p, q)
                guard r != s else { continue }
                // Ensure t1 is CCW as (p, q, r) or (q, p, r)
                let oPQR = orient2D(xs[p], ys[p], xs[q], ys[q], xs[r], ys[r])
                let ic: Double
                if oPQR > 0 {
                    ic = inCircle(xs[p], ys[p], xs[q], ys[q], xs[r], ys[r], xs[s], ys[s])
                } else {
                    ic = inCircle(xs[q], ys[q], xs[p], ys[p], xs[r], ys[r], xs[s], ys[s])
                }
                let edX = xs[q] - xs[p], edY = ys[q] - ys[p]
                let eLen2 = max(1e-18, edX * edX + edY * edY)
                let icTol = 1e-12 * eLen2 * eLen2
                let oTol = 1e-14 * eLen2
                if ic > icTol {
                    let o1 = orient2D(xs[r], ys[r], xs[s], ys[s], xs[p], ys[p])
                    let o2 = orient2D(xs[r], ys[r], xs[s], ys[s], xs[q], ys[q])
                    if (o1 > oTol && o2 < -oTol) || (o1 < -oTol && o2 > oTol) {
                        var nt1 = (r, s, p)
                        if orient2D(xs[nt1.0], ys[nt1.0], xs[nt1.1], ys[nt1.1], xs[nt1.2], ys[nt1.2]) < 0 { nt1 = (r, p, s) }
                        var nt2 = (r, s, q)
                        if orient2D(xs[nt2.0], ys[nt2.0], xs[nt2.1], ys[nt2.1], xs[nt2.2], ys[nt2.2]) < 0 { nt2 = (r, q, s) }
                        tris[i1] = nt1
                        tris[i2] = nt2
                        touched[i1] = true
                        touched[i2] = true
                        anyFlip = true
                    }
                }
            }
            if !anyFlip { break }
        }
    }

    /// Size-weighted Laplacian smoothing of free interior nodes guarded against triangle inversion.
    private static func smoothInterior(
        xs: inout [Double],
        ys: inout [Double],
        tris: inout [(Int, Int, Int)],
        pinned: [Bool],
        lockedEdges: Set<EdgeKey>,
        sizeField: MeshSizeField2D,
        passes: Int
    ) {
        let n = xs.count
        guard passes > 0, !tris.isEmpty else { return }
        var adj: [[Int]] = Array(repeating: [], count: n)
        var incTris: [[Int]] = Array(repeating: [], count: n)
        func rebuildAdj() {
            for i in 0..<n { adj[i].removeAll(keepingCapacity: true); incTris[i].removeAll(keepingCapacity: true) }
            for (ti, t) in tris.enumerated() {
                incTris[t.0].append(ti); incTris[t.1].append(ti); incTris[t.2].append(ti)
                adj[t.0].append(t.1); adj[t.0].append(t.2)
                adj[t.1].append(t.0); adj[t.1].append(t.2)
                adj[t.2].append(t.0); adj[t.2].append(t.1)
            }
            for i in 0..<n where !adj[i].isEmpty {
                adj[i].sort()
                var dedup: [Int] = [adj[i][0]]
                for k in 1..<adj[i].count where adj[i][k] != adj[i][k - 1] { dedup.append(adj[i][k]) }
                adj[i] = dedup
            }
        }

        for _ in 0..<passes {
            rebuildAdj()
            for v in 0..<n where !pinned[v] && !adj[v].isEmpty {
                var sx = 0.0, sy = 0.0, sw = 0.0
                for nb in adj[v] {
                    let hNb = max(1e-6, sizeField.targetH(x: xs[nb], y: ys[nb]))
                    let w = 1.0 / (hNb * hNb)
                    sx += w * xs[nb]
                    sy += w * ys[nb]
                    sw += w
                }
                guard sw > 1e-18 else { continue }
                let candX = xs[v] + 0.55 * (sx / sw - xs[v])
                let candY = ys[v] + 0.55 * (sy / sw - ys[v])
                var minOld = Double.infinity
                var minNew = Double.infinity
                for ti in incTris[v] {
                    let t = tris[ti]
                    let aOld = orient2D(xs[t.0], ys[t.0], xs[t.1], ys[t.1], xs[t.2], ys[t.2])
                    if aOld < minOld { minOld = aOld }
                    let x0 = (t.0 == v) ? candX : xs[t.0], y0 = (t.0 == v) ? candY : ys[t.0]
                    let x1 = (t.1 == v) ? candX : xs[t.1], y1 = (t.1 == v) ? candY : ys[t.1]
                    let x2 = (t.2 == v) ? candX : xs[t.2], y2 = (t.2 == v) ? candY : ys[t.2]
                    let aNew = orient2D(x0, y0, x1, y1, x2, y2)
                    if aNew < minNew { minNew = aNew }
                }
                let hLocal = max(1e-6, sizeField.targetH(x: xs[v], y: ys[v]))
                if minNew > 0.25 * max(0.0, minOld) && minNew > 1e-14 * hLocal * hLocal {
                    xs[v] = candX
                    ys[v] = candY
                }
            }
            lawsonFlip(xs: xs, ys: ys, tris: &tris, lockedEdges: lockedEdges, maxPasses: 4)
        }
    }

    // MARK: - Graded Interior Seeding (Spatial Hash)

    private struct SpatialHash2D {
        let cell: Double
        let invCell: Double
        var buckets: [Int64: [Int]] = [:]

        init(cellSize: Double) {
            self.cell = max(1e-5, cellSize)
            self.invCell = 1.0 / self.cell
        }

        @inline(__always)
        private func key(_ ix: Int, _ iy: Int) -> Int64 {
            (Int64(ix) << 32) ^ (Int64(iy) & 0xFFFFFFFF)
        }

        mutating func insert(idx: Int, x: Double, y: Double) {
            let ix = Int((x * invCell).rounded(.down))
            let iy = Int((y * invCell).rounded(.down))
            buckets[key(ix, iy), default: []].append(idx)
        }

        func hasNeighborCloserThan(
            x: Double, y: Double, dist: Double, xs: [Double], ys: [Double],
            periodicX: Bool = false, periodicY: Bool = false, lx: Double = 1.0, ly: Double = 1.0
        ) -> Bool {
            let r = max(1, Int((dist * invCell).rounded(.up)))
            let ix0 = Int((x * invCell).rounded(.down))
            let iy0 = Int((y * invCell).rounded(.down))
            let d2 = dist * dist
            for dx in -r...r {
                for dy in -r...r {
                    guard let arr = buckets[key(ix0 + dx, iy0 + dy)] else { continue }
                    for j in arr {
                        var rx = xs[j] - x, ry = ys[j] - y
                        if periodicX { rx -= lx * (rx / lx).rounded() }
                        if periodicY { ry -= ly * (ry / ly).rounded() }
                        if rx * rx + ry * ry < d2 { return true }
                    }
                }
            }
            return false
        }
    }

    private static func seedInteriorPoints(
        xs: inout [Double],
        ys: inout [Double],
        lx: Double,
        ly: Double,
        sizeField: MeshSizeField2D,
        periodicX: Bool,
        periodicY: Bool,
        seed: UInt64,
        acceptPoint: (Double, Double, Double) -> Bool
    ) {
        var rng = SplitMix64(seed: seed)
        let hMin = max(1e-4, sizeField.hMin)
        let hMax = max(hMin, sizeField.hMax)
        var grid = SpatialHash2D(cellSize: hMax * 0.55)
        for i in 0..<xs.count {
            grid.insert(idx: i, x: xs[i], y: ys[i])
            if periodicX {
                grid.insert(idx: i, x: xs[i] - lx, y: ys[i])
                grid.insert(idx: i, x: xs[i] + lx, y: ys[i])
            }
            if periodicY {
                grid.insert(idx: i, x: xs[i], y: ys[i] - ly)
                grid.insert(idx: i, x: xs[i], y: ys[i] + ly)
            }
            if periodicX && periodicY {
                grid.insert(idx: i, x: xs[i] - lx, y: ys[i] - ly)
                grid.insert(idx: i, x: xs[i] + lx, y: ys[i] - ly)
                grid.insert(idx: i, x: xs[i] - lx, y: ys[i] + ly)
                grid.insert(idx: i, x: xs[i] + lx, y: ys[i] + ly)
            }
        }

        // Multi-level staggered equilateral lattice from finest hMin up to coarsest hMax
        var levels: [Double] = []
        var cur = hMin
        while cur < hMax * 0.92 {
            levels.append(cur)
            cur *= 1.40
        }
        levels.append(hMax)

        for hLev in levels {
            let dx = hLev
            let dy = hLev * 0.8660254037844386
            let nxL = max(1, Int((lx / dx).rounded(.up)))
            let nyL = max(1, Int((ly / dy).rounded(.up)))
            let actualDx = lx / Double(nxL)
            let actualDy = ly / Double(nyL)
            for iy in 0..<nyL {
                let yBase = (Double(iy) + (periodicY ? 0.5 : 0.0)) * actualDy
                let rowShift = (iy & 1 == 1) ? (0.5 * actualDx) : 0.0
                for ix in 0..<nxL {
                    let jitter = 0.06 * hLev
                    var x = Double(ix) * actualDx + rowShift + (rng.nextUnit() - 0.5) * jitter
                    var y = yBase + (rng.nextUnit() - 0.5) * jitter
                    if periodicX {
                        x = x.truncatingRemainder(dividingBy: lx)
                        if x < 0 { x += lx }
                        if x >= lx { x = 0.0 }
                    } else if x <= 0.0 || x >= lx {
                        continue
                    }
                    if periodicY {
                        y = y.truncatingRemainder(dividingBy: ly)
                        if y < 0 { y += ly }
                        if y >= ly { y = 0.0 }
                    } else if y <= 0.0 || y >= ly {
                        continue
                    }
                    let hLoc = sizeField.targetH(x: x, y: y)
                    // Only populate from levels matched to local target size
                    if hLoc > hLev * 1.48 && hLev < hMax * 0.99 { continue }
                    guard acceptPoint(x, y, hLoc) else { continue }
                    let minSep = 0.78 * hLoc
                    if grid.hasNeighborCloserThan(
                        x: x, y: y, dist: minSep, xs: xs, ys: ys,
                        periodicX: periodicX, periodicY: periodicY, lx: lx, ly: ly
                    ) { continue }
                    let newIdx = xs.count
                    xs.append(x)
                    ys.append(y)
                    grid.insert(idx: newIdx, x: x, y: y)
                    if periodicX {
                        grid.insert(idx: newIdx, x: x - lx, y: y)
                        grid.insert(idx: newIdx, x: x + lx, y: y)
                    }
                    if periodicY {
                        grid.insert(idx: newIdx, x: x, y: y - ly)
                        grid.insert(idx: newIdx, x: x, y: y + ly)
                    }
                    if periodicX && periodicY {
                        grid.insert(idx: newIdx, x: x - lx, y: y - ly)
                        grid.insert(idx: newIdx, x: x + lx, y: y - ly)
                        grid.insert(idx: newIdx, x: x - lx, y: y + ly)
                        grid.insert(idx: newIdx, x: x + lx, y: y + ly)
                    }
                }
            }
        }
    }

    // MARK: - Quality Metrics & Sutherland–Hodgman Periodic Clipping

    public static func computeQualityStats(
        tris: [(Int, Int, Int)],
        coords: [((Double, Double), (Double, Double), (Double, Double))],
        vertexCount: Int
    ) -> TriMeshQualityStats {
        guard !tris.isEmpty else {
            return TriMeshQualityStats(minAngleDeg: 0, minQualityRatio: 0, hMin: 0, hMax: 0, vertexCount: vertexCount, triangleCount: 0)
        }
        var minAngle = 180.0
        var minQ = 1.0
        var hMin = Double.infinity
        var hMax = 0.0
        let fourSqrt3 = 4.0 * sqrt(3.0)
        for c in coords {
            let l0 = hypot(c.1.0 - c.0.0, c.1.1 - c.0.1)
            let l1 = hypot(c.2.0 - c.1.0, c.2.1 - c.1.1)
            let l2 = hypot(c.0.0 - c.2.0, c.0.1 - c.2.1)
            let area = 0.5 * abs((c.1.0 - c.0.0) * (c.2.1 - c.0.1) - (c.1.1 - c.0.1) * (c.2.0 - c.0.0))
            let denom = max(1e-24, l0 * l0 + l1 * l1 + l2 * l2)
            let q = fourSqrt3 * area / denom
            if q < minQ { minQ = q }
            let eMin = min(l0, min(l1, l2))
            let eMax = max(l0, max(l1, l2))
            if eMin < hMin { hMin = eMin }
            if eMax > hMax { hMax = eMax }

            if l0 > 1e-18 && l1 > 1e-18 && l2 > 1e-18 {
                let c0 = min(1.0, max(-1.0, (l0 * l0 + l2 * l2 - l1 * l1) / (2.0 * l0 * l2)))
                let c1 = min(1.0, max(-1.0, (l0 * l0 + l1 * l1 - l2 * l2) / (2.0 * l0 * l1)))
                let c2 = min(1.0, max(-1.0, (l1 * l1 + l2 * l2 - l0 * l0) / (2.0 * l1 * l2)))
                let aMin = min(acos(c0), min(acos(c1), acos(c2))) * (180.0 / .pi)
                if aMin < minAngle { minAngle = aMin }
            }
        }
        return TriMeshQualityStats(
            minAngleDeg: minAngle,
            minQualityRatio: min(1.0, max(0.0, minQ)),
            hMin: hMin.isFinite ? hMin : 0.0,
            hMax: hMax,
            vertexCount: vertexCount,
            triangleCount: tris.count
        )
    }

    /// Clip periodic torus triangles against `[0, lx] × [0, ly]` via exact Sutherland–Hodgman clipping
    /// so every rendered triangle stays strictly inside the domain box with exact linear P1 interpolation.
    private static func buildPeriodicDisplayMesh(
        tris: [(Int, Int, Int)],
        elemCoords: [((Double, Double), (Double, Double), (Double, Double))],
        lx: Double,
        ly: Double,
        periodicX: Bool,
        periodicY: Bool
    ) -> (
        vx: [Double],
        vy: [Double],
        triIdx: [Int32],
        interp: [DisplayVertexInterp2D],
        triToElem: [Int]
    ) {
        struct PolyV {
            var x: Double
            var y: Double
            var nodeA: Int
            var nodeB: Int
            var t: Double
        }
        func lerpV(_ p: PolyV, _ q: PolyV, _ s: Double) -> PolyV {
            // Preserve exact endpoint/edge interpolation inside the same source triangle
            let x = p.x + s * (q.x - p.x)
            let y = p.y + s * (q.y - p.y)
            return PolyV(x: x, y: y, nodeA: p.nodeA, nodeB: q.nodeA, t: s)
        }
        func clipHalfPlane(_ poly: [PolyV], inside: (PolyV) -> Bool, intersect: (PolyV, PolyV) -> Double) -> [PolyV] {
            guard !poly.isEmpty else { return [] }
            var out: [PolyV] = []
            for i in 0..<poly.count {
                let curr = poly[i]
                let prev = poly[(i + poly.count - 1) % poly.count]
                let cIn = inside(curr)
                let pIn = inside(prev)
                if cIn {
                    if !pIn {
                        let s = min(1.0, max(0.0, intersect(prev, curr)))
                        out.append(lerpV(prev, curr, s))
                    }
                    out.append(curr)
                } else if pIn {
                    let s = min(1.0, max(0.0, intersect(prev, curr)))
                    out.append(lerpV(prev, curr, s))
                }
            }
            return out
        }

        // Exact barycentric interpolation helper on source triangle `c` with unique node IDs `u0, u1, u2`
        func exactBaryInterp(x: Double, y: Double, c: ((Double, Double), (Double, Double), (Double, Double)), t: (Int, Int, Int)) -> DisplayVertexInterp2D {
            let x0 = c.0.0, y0 = c.0.1
            let x1 = c.1.0, y1 = c.1.1
            let x2 = c.2.0, y2 = c.2.1
            let det = (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2)
            guard abs(det) > 1e-24 else { return DisplayVertexInterp2D(nodeA: t.0, nodeB: t.0, t: 0.0) }
            let l0 = ((y1 - y2) * (x - x2) + (x2 - x1) * (y - y2)) / det
            let l1 = ((y2 - y0) * (x - x2) + (x0 - x2) * (y - y2)) / det
            let l2 = 1.0 - l0 - l1
            if l0 > 0.9999 { return DisplayVertexInterp2D(nodeA: t.0, nodeB: t.0, t: 0.0) }
            if l1 > 0.9999 { return DisplayVertexInterp2D(nodeA: t.1, nodeB: t.1, t: 0.0) }
            if l2 > 0.9999 { return DisplayVertexInterp2D(nodeA: t.2, nodeB: t.2, t: 0.0) }
            // Check edge matches (Sutherland-Hodgman clips on triangle edges)
            let eps = 1e-6
            if abs(l2) <= eps { return DisplayVertexInterp2D(nodeA: t.0, nodeB: t.1, t: min(1.0, max(0.0, l1))) }
            if abs(l0) <= eps { return DisplayVertexInterp2D(nodeA: t.1, nodeB: t.2, t: min(1.0, max(0.0, l2))) }
            if abs(l1) <= eps { return DisplayVertexInterp2D(nodeA: t.2, nodeB: t.0, t: min(1.0, max(0.0, l0))) }
            // Interior corner point of a straddling triangle (e.g., 4 domain corners on T^2):
            // preserve all 3 barycentric weights exactly.
            let w0 = max(0.0, l0)
            let w1 = max(0.0, l1)
            let w2 = max(0.0, l2)
            let wSum = w0 + w1 + w2
            if wSum > 1e-12 {
                return DisplayVertexInterp2D(
                    nodeA: t.0, nodeB: t.1, nodeC: t.2,
                    wA: w0 / wSum, wB: w1 / wSum, wC: w2 / wSum
                )
            }
            return DisplayVertexInterp2D(nodeA: t.2, nodeB: t.2, t: 0.0)
        }

        var outX: [Double] = []
        var outY: [Double] = []
        var outIdx: [Int32] = []
        var outInterp: [DisplayVertexInterp2D] = []
        var outTriToElem: [Int] = []
        outX.reserveCapacity(tris.count * 2)
        outY.reserveCapacity(tris.count * 2)
        outIdx.reserveCapacity(tris.count * 4)

        struct VertKey: Hashable {
            let qx: Int64
            let qy: Int64
            let a: Int
            let b: Int
            let c: Int
        }
        var vertCache: [VertKey: Int32] = [:]
        vertCache.reserveCapacity(tris.count * 2)

        func addVert(_ x: Double, _ y: Double, _ interp: DisplayVertexInterp2D) -> Int32 {
            let qx = Int64((x / max(1e-6, lx) * 1e7).rounded())
            let qy = Int64((y / max(1e-6, ly) * 1e7).rounded())
            let na = interp.nodeA
            let nb = interp.nodeB
            let nc = interp.wC > 1e-12 ? interp.nodeC : -1
            let s0 = min(na, min(nb, nc))
            let s2 = max(na, max(nb, nc))
            let s1 = na + nb + nc - s0 - s2
            let k = VertKey(qx: qx, qy: qy, a: s0, b: s1, c: s2)
            if let existing = vertCache[k] { return existing }
            let id = Int32(outX.count)
            outX.append(min(lx, max(0.0, x)))
            outY.append(min(ly, max(0.0, y)))
            outInterp.append(interp)
            vertCache[k] = id
            return id
        }

        let sxRange = periodicX ? -1...1 : 0...0
        let syRange = periodicY ? -1...1 : 0...0
        let eps = 1e-12

        for ei in 0..<tris.count {
            let t = tris[ei]
            let c0 = elemCoords[ei]
            for sx in sxRange {
                let ox = Double(sx) * lx
                for sy in syRange {
                    let oy = Double(sy) * ly
                    let sc = (
                        (c0.0.0 + ox, c0.0.1 + oy),
                        (c0.1.0 + ox, c0.1.1 + oy),
                        (c0.2.0 + ox, c0.2.1 + oy)
                    )
                    let minTx = min(sc.0.0, min(sc.1.0, sc.2.0))
                    let maxTx = max(sc.0.0, max(sc.1.0, sc.2.0))
                    let minTy = min(sc.0.1, min(sc.1.1, sc.2.1))
                    let maxTy = max(sc.0.1, max(sc.1.1, sc.2.1))
                    if maxTx <= eps || minTx >= lx - eps || maxTy <= eps || minTy >= ly - eps {
                        continue
                    }

                    var poly: [PolyV] = [
                        PolyV(x: sc.0.0, y: sc.0.1, nodeA: t.0, nodeB: t.0, t: 0.0),
                        PolyV(x: sc.1.0, y: sc.1.1, nodeA: t.1, nodeB: t.1, t: 0.0),
                        PolyV(x: sc.2.0, y: sc.2.1, nodeA: t.2, nodeB: t.2, t: 0.0)
                    ]
                    if minTx < 0.0 {
                        poly = clipHalfPlane(poly, inside: { $0.x >= 0.0 }) { p, q in (0.0 - p.x) / (q.x - p.x) }
                    }
                    if maxTx > lx {
                        poly = clipHalfPlane(poly, inside: { $0.x <= lx }) { p, q in (lx - p.x) / (q.x - p.x) }
                    }
                    if minTy < 0.0 {
                        poly = clipHalfPlane(poly, inside: { $0.y >= 0.0 }) { p, q in (0.0 - p.y) / (q.y - p.y) }
                    }
                    if maxTy > ly {
                        poly = clipHalfPlane(poly, inside: { $0.y <= ly }) { p, q in (ly - p.y) / (q.y - p.y) }
                    }
                    guard poly.count >= 3 else { continue }

                    var vIDs: [Int32] = []
                    vIDs.reserveCapacity(poly.count)
                    for pv in poly {
                        let ip = exactBaryInterp(x: pv.x, y: pv.y, c: sc, t: t)
                        vIDs.append(addVert(pv.x, pv.y, ip))
                    }
                    for k in 1..<(poly.count - 1) {
                        let a = vIDs[0], b = vIDs[k], c = vIDs[k + 1]
                        if a == b || b == c || c == a { continue }
                        let area2 = orient2D(outX[Int(a)], outY[Int(a)], outX[Int(b)], outY[Int(b)], outX[Int(c)], outY[Int(c)])
                        guard area2 > 1e-16 * lx * ly else { continue }
                        outIdx.append(a); outIdx.append(b); outIdx.append(c)
                        outTriToElem.append(ei)
                    }
                }
            }
        }
        return (outX, outY, outIdx, outInterp, outTriToElem)
    }

    // MARK: - Topological Node-Split Pre-Crack for P1 Triangles

    private static func applyNodeSplitCrack(
        crack: GeometryPreCrack2D,
        exactChainNodeIDs: [Int],
        lx: Double,
        ly: Double,
        nodeX: inout [Double],
        nodeY: inout [Double],
        tris: inout [(Int, Int, Int)],
        parentMap: inout [Int]
    ) {
        guard exactChainNodeIDs.count >= 2 else { return }
        let x1 = crack.x1 * lx, y1 = crack.y1 * ly
        let x2 = crack.x2 * lx, y2 = crack.y2 * ly
        let dx = x2 - x1, dy = y2 - y1
        let len = hypot(dx, dy)
        guard len > 1e-9 else { return }
        let tx = dx / len, ty = dy / len
        let nx = -ty, ny = tx

        // Collect boundary nodes so crack endpoints sitting on the outer boundary open completely
        var edgeCounts: [EdgeKey: Int] = [:]
        for t in tris {
            edgeCounts[EdgeKey(t.0, t.1), default: 0] += 1
            edgeCounts[EdgeKey(t.1, t.2), default: 0] += 1
            edgeCounts[EdgeKey(t.2, t.0), default: 0] += 1
        }
        var bdyNodes = Set<Int>()
        for (ek, cnt) in edgeCounts where cnt == 1 {
            bdyNodes.insert(ek.a); bdyNodes.insert(ek.b)
        }

        // Split strictly vertices tracked on this exact crack polyline (interior always, endpoints only if on boundary)
        var candidates = Set<Int>()
        let nMax = nodeX.count
        if exactChainNodeIDs.count >= 3 {
            for k in 1..<(exactChainNodeIDs.count - 1) {
                let nd = exactChainNodeIDs[k]
                if nd >= 0 && nd < nMax { candidates.insert(nd) }
            }
        }
        let firstNd = exactChainNodeIDs.first!
        let lastNd = exactChainNodeIDs.last!
        if firstNd >= 0 && firstNd < nMax && bdyNodes.contains(firstNd) { candidates.insert(firstNd) }
        if lastNd >= 0 && lastNd < nMax && bdyNodes.contains(lastNd) { candidates.insert(lastNd) }
        guard !candidates.isEmpty else { return }

        // Only emit a split copy for vertices that actually have incident triangles on BOTH sides (no orphan nodes)
        var hasPos = Set<Int>()
        var hasNeg = Set<Int>()
        for t in tris {
            let cx = (nodeX[t.0] + nodeX[t.1] + nodeX[t.2]) / 3.0
            let cy = (nodeY[t.0] + nodeY[t.1] + nodeY[t.2]) / 3.0
            let side = (cx - x1) * nx + (cy - y1) * ny
            if side > 0.0 {
                if candidates.contains(t.0) { hasPos.insert(t.0) }
                if candidates.contains(t.1) { hasPos.insert(t.1) }
                if candidates.contains(t.2) { hasPos.insert(t.2) }
            } else {
                if candidates.contains(t.0) { hasNeg.insert(t.0) }
                if candidates.contains(t.1) { hasNeg.insert(t.1) }
                if candidates.contains(t.2) { hasNeg.insert(t.2) }
            }
        }
        let slitVertices = candidates.intersection(hasPos).intersection(hasNeg)
        guard !slitVertices.isEmpty else { return }

        var splitMap: [Int: Int] = [:]
        for nd in slitVertices.sorted() {
            let newID = nodeX.count
            nodeX.append(nodeX[nd])
            nodeY.append(nodeY[nd])
            parentMap.append(parentMap[nd])
            splitMap[nd] = newID
        }

        for ti in 0..<tris.count {
            var t = tris[ti]
            let cx = (nodeX[t.0] + nodeX[t.1] + nodeX[t.2]) / 3.0
            let cy = (nodeY[t.0] + nodeY[t.1] + nodeY[t.2]) / 3.0
            let side = (cx - x1) * nx + (cy - y1) * ny
            if side > 0.0 {
                if let m = splitMap[t.0] { t.0 = m }
                if let m = splitMap[t.1] { t.1 = m }
                if let m = splitMap[t.2] { t.2 = m }
                tris[ti] = t
            }
        }
    }

    // MARK: - Feature-Conforming Contour Sampling Helpers

    private static func sampleSegmentGraded(
        x1: Double, y1: Double, x2: Double, y2: Double,
        sizeField: MeshSizeField2D,
        includeStart: Bool, includeEnd: Bool
    ) -> [(Double, Double)] {
        let len = hypot(x2 - x1, y2 - y1)
        guard len > 1e-9 else { return includeStart ? [(x1, y1)] : [] }
        let nFine = max(16, Int((len / max(1e-5, 0.20 * sizeField.hMin)).rounded(.up)))
        var cumU = [Double](repeating: 0.0, count: nFine + 1)
        for k in 1...nFine {
            let tm = (Double(k) - 0.5) / Double(nFine)
            let xm = x1 + tm * (x2 - x1)
            let ym = y1 + tm * (y2 - y1)
            let hLoc = sizeField.targetH(x: xm, y: ym)
            cumU[k] = cumU[k - 1] + (len / Double(nFine)) / max(1e-5, hLoc)
        }
        let totalU = cumU[nFine]
        let nSeg = max(1, Int(totalU.rounded()))
        var pts: [(Double, Double)] = []
        pts.reserveCapacity(nSeg + 1)
        if includeStart { pts.append((x1, y1)) }
        if nSeg > 1 {
            var j = 1
            for s in 1..<nSeg {
                let target = Double(s) * totalU / Double(nSeg)
                while j < nFine && cumU[j] < target { j += 1 }
                let u0 = cumU[j - 1]
                let u1 = cumU[j]
                let frac = (u1 > u0 + 1e-18) ? min(1.0, max(0.0, (target - u0) / (u1 - u0))) : 0.0
                let t = (Double(j - 1) + frac) / Double(nFine)
                pts.append((x1 + t * (x2 - x1), y1 + t * (y2 - y1)))
            }
        }
        if includeEnd { pts.append((x2, y2)) }
        return pts
    }

    private static func exactOuterPolygon(
        config: MacroscopicGeometryConfig2D,
        lx: Double,
        ly: Double
    ) -> [(Double, Double)]? {
        switch config.shape {
        case .rectangle:
            return [(0, 0), (lx, 0), (lx, ly), (0, ly)]
        case .lShape:
            let cxCut = lx * (1.0 - min(0.85, max(0.15, config.lCutFractionX)))
            let cyCut = ly * (1.0 - min(0.85, max(0.15, config.lCutFractionY)))
            return [(0, 0), (lx, 0), (lx, cyCut), (cxCut, cyCut), (cxCut, ly), (0, ly)]
        case .tShape:
            let stemW = lx * min(0.85, max(0.15, config.tStemWidthRatio))
            let flangeH = ly * min(0.80, max(0.15, config.tFlangeHeightRatio))
            let xLo = 0.5 * (lx - stemW)
            let xHi = 0.5 * (lx + stemW)
            let yShoulder = ly - flangeH
            return [(xLo, 0), (xHi, 0), (xHi, yShoulder), (lx, yShoulder), (lx, ly), (0, ly), (0, yShoulder), (xLo, yShoulder)]
        case .polygon:
            guard config.polygonVertices.count >= 3 else { return nil }
            return config.polygonVertices.map { ($0.x * lx, $0.y * ly) }
        case .roundedRectangle, .dogbone, .disk:
            return nil
        }
    }

    private static func samplePolygonGraded(
        _ vertices: [(Double, Double)],
        sizeField: MeshSizeField2D
    ) -> [(Double, Double)] {
        guard vertices.count >= 3 else { return vertices }
        var out: [(Double, Double)] = []
        for i in 0..<vertices.count {
            let a = vertices[i]
            let b = vertices[(i + 1) % vertices.count]
            out.append(contentsOf: sampleSegmentGraded(
                x1: a.0, y1: a.1, x2: b.0, y2: b.1,
                sizeField: sizeField, includeStart: true, includeEnd: false
            ))
        }
        return out
    }

    /// March all closed 0-isosurface contours of `sdf(x, y)` via grid edge crossings & ordered segment chaining,
    /// returning loops sorted largest-first and resampled to preserve corners and small cutouts.
    private static func extractSDFBoundaryLoops(
        sdf: (Double, Double) -> Double,
        lx: Double,
        ly: Double,
        hSample: Double,
        clampToBox: Bool = false
    ) -> [[(Double, Double)]] {
        let nx = max(24, min(160, Int((lx / max(1e-4, 0.65 * hSample)).rounded(.up))))
        let ny = max(24, min(160, Int((ly / max(1e-4, 0.65 * hSample)).rounded(.up))))
        let hx = lx / Double(nx)
        let hy = ly / Double(ny)
        let padX = max(hx, 0.08 * min(lx, ly))
        let padY = max(hy, 0.08 * min(lx, ly))
        let nxPad = Int((padX / hx).rounded(.up))
        let nyPad = Int((padY / hy).rounded(.up))
        let xOrigin = -Double(nxPad) * hx
        let yOrigin = -Double(nyPad) * hy
        let gx = nx + 2 * nxPad
        let gy = ny + 2 * nyPad
        var phi = [Double](repeating: 0.0, count: (gx + 1) * (gy + 1))
        for ix in 0...gx {
            let x = xOrigin + Double(ix) * hx
            for iy in 0...gy {
                let y = yOrigin + Double(iy) * hy
                phi[ix * (gy + 1) + iy] = sdf(x, y)
            }
        }
        @inline(__always) func P(_ ix: Int, _ iy: Int) -> Double { phi[ix * (gy + 1) + iy] }
        @inline(__always) func interp(_ p0: (Double, Double), _ v0: Double, _ p1: (Double, Double), _ v1: Double) -> (Double, Double) {
            let denom = v1 - v0
            let t = abs(denom) > 1e-18 ? min(1.0, max(0.0, -v0 / denom)) : 0.5
            return (p0.0 + t * (p1.0 - p0.0), p0.1 + t * (p1.1 - p0.1))
        }
        var segs: [((Double, Double), (Double, Double))] = []
        for ix in 0..<gx {
            let x0 = xOrigin + Double(ix) * hx, x1 = x0 + hx
            for iy in 0..<gy {
                let y0 = yOrigin + Double(iy) * hy, y1 = y0 + hy
                let v0 = P(ix, iy), v1 = P(ix + 1, iy), v2 = P(ix + 1, iy + 1), v3 = P(ix, iy + 1)
                let mask = (v0 <= 0 ? 1 : 0) | (v1 <= 0 ? 2 : 0) | (v2 <= 0 ? 4 : 0) | (v3 <= 0 ? 8 : 0)
                if mask == 0 || mask == 15 { continue }
                let e0 = interp((x0, y0), v0, (x1, y0), v1)
                let e1 = interp((x1, y0), v1, (x1, y1), v2)
                let e2 = interp((x1, y1), v2, (x0, y1), v3)
                let e3 = interp((x0, y1), v3, (x0, y0), v0)
                switch mask {
                case 1, 14: segs.append((e3, e0))
                case 2, 13: segs.append((e0, e1))
                case 3, 12: segs.append((e3, e1))
                case 4, 11: segs.append((e1, e2))
                case 5: segs.append((e3, e2)); segs.append((e0, e1))
                case 6, 9: segs.append((e0, e2))
                case 7, 8: segs.append((e3, e2))
                case 10: segs.append((e3, e0)); segs.append((e1, e2))
                default: break
                }
            }
        }
        guard !segs.isEmpty else { return [] }
        struct PKey: Hashable { let qx: Int64; let qy: Int64 }
        func pk(_ p: (Double, Double)) -> PKey {
            PKey(qx: Int64((p.0 / max(1e-6, lx) * 1e6).rounded()), qy: Int64((p.1 / max(1e-6, ly) * 1e6).rounded()))
        }
        var adj: [PKey: [(PKey, (Double, Double))]] = [:]
        var posMap: [PKey: (Double, Double)] = [:]
        for (a, b) in segs {
            let ka = pk(a), kb = pk(b)
            if ka == kb { continue }
            posMap[ka] = a; posMap[kb] = b
            adj[ka, default: []].append((kb, b))
            adj[kb, default: []].append((ka, a))
        }
        let sortedKeys = adj.keys.sorted { $0.qx != $1.qx ? $0.qx < $1.qx : $0.qy < $1.qy }
        var used = Set<PKey>()
        var rawLoops: [[(Double, Double)]] = []
        for start in sortedKeys where !used.contains(start) {
            var loop: [(Double, Double)] = []
            var cur = start
            var prev: PKey? = nil
            while true {
                used.insert(cur)
                if let p = posMap[cur] { loop.append(p) }
                guard let nbs = adj[cur] else { break }
                var next: PKey? = nil
                for (nk, _) in nbs where nk != prev && !used.contains(nk) {
                    next = nk; break
                }
                if let nxK = next {
                    prev = cur
                    cur = nxK
                } else {
                    break
                }
            }
            if loop.count >= 4 { rawLoops.append(loop) }
        }
        rawLoops.sort { $0.count > $1.count }

        let cornerCos = cos(40.0 * Double.pi / 180.0)
        var result: [[(Double, Double)]] = []
        for loop in rawLoops {
            var rawPts = loop
            if clampToBox {
                rawPts = rawPts.map { (min(lx, max(0.0, $0.0)), min(ly, max(0.0, $0.1))) }
            }
            guard rawPts.count >= 6 else {
                result.append(rawPts)
                continue
            }
            // Cap effective hSample by loop perimeter so small cutouts never vanish when refinement is coarse
            var perim = 0.0
            for i in 0..<rawPts.count {
                let a = rawPts[i], b = rawPts[(i + 1) % rawPts.count]
                perim += hypot(b.0 - a.0, b.1 - a.1)
            }
            let effH = min(hSample, max(1e-5, perim / 12.0))
            let minSpacing = 0.55 * effH
            let nRaw = rawPts.count
            var out: [(Double, Double)] = [rawPts[0]]
            var isCornerFlag: [Bool] = [false]
            var acc = 0.0
            for i in 1..<nRaw {
                let prev = rawPts[i - 1]
                let cur = rawPts[i]
                let next = rawPts[(i + 1) % nRaw]
                let d = hypot(cur.0 - prev.0, cur.1 - prev.1)
                acc += d
                let chord = hypot(cur.0 - out.last!.0, cur.1 - out.last!.1)
                let v1x = cur.0 - prev.0, v1y = cur.1 - prev.1
                let v2x = next.0 - cur.0, v2y = next.1 - cur.1
                let l1 = hypot(v1x, v1y), l2 = hypot(v2x, v2y)
                let isCorner: Bool
                if l1 > 1e-12 && l2 > 1e-12 {
                    let cosA = (v1x * v2x + v1y * v2y) / (l1 * l2)
                    isCorner = cosA < cornerCos
                } else {
                    isCorner = false
                }
                if isCorner {
                    if chord >= minSpacing {
                        out.append(cur)
                        isCornerFlag.append(true)
                        acc = 0.0
                    } else if out.count >= 2 && !isCornerFlag[out.count - 1] {
                        out[out.count - 1] = cur
                        isCornerFlag[out.count - 1] = true
                        acc = 0.0
                    }
                } else if acc >= effH * 0.88 && chord >= minSpacing {
                    out.append(cur)
                    isCornerFlag.append(false)
                    acc = 0.0
                }
            }
            while out.count >= 4 && !(isCornerFlag.last ?? false) && hypot(out.last!.0 - out.first!.0, out.last!.1 - out.first!.1) < minSpacing {
                out.removeLast()
                isCornerFlag.removeLast()
            }
            if out.count >= 3 { result.append(out) }
        }
        return result
    }

    // MARK: - Public Entry Points

    /// Build a deterministic uniform or non-uniform P1 triangular mesh on a plain rectangle `[0, lx] × [0, ly]`,
    /// supporting **seamless MTM-style torus PBC** (`bcX == .periodic` and/or `bcY == .periodic`).
    public static func buildPlainRect(
        nx: Int,
        ny: Int,
        lx: Double,
        ly: Double,
        bcX: EdgeBC2D,
        bcY: EdgeBC2D,
        refinementRatio: Double = 1.0,
        gradingRate: Double = 1.35,
        smoothPasses: Int = 6,
        seed: UInt64 = 12345,
        refinementZones: [RefinementZone2D] = [],
        polycrystalConfig: PolycrystalConfig2D? = nil,
        pinRigidModes: Bool = true
    ) -> MacroscopicMeshBuildResult {
        let safeLx = max(0.05, lx.isFinite ? lx : 1.0)
        let safeLy = max(0.05, ly.isFinite ? ly : 0.6)
        let perX = (bcX == .periodic)
        let perY = (bcY == .periodic)
        let poly = (polycrystalConfig?.sanitized().enabled == true)
            ? PolycrystalMicrostructure2D(
                config: polycrystalConfig!,
                baseMaterial: ElasticMaterial2D(),
                lx: safeLx,
                ly: safeLy,
                originX: 0.0,
                originY: 0.0,
                bcX: bcX,
                bcY: bcY
            )
            : nil

        let sizeField = MeshSizeField2D.make(
            config: nil, nx: nx, ny: ny, lx: safeLx, ly: safeLy,
            periodicX: perX, periodicY: perY,
            refinementRatio: refinementRatio, gradingRate: gradingRate,
            refineCrackTips: false, refineCutouts: false, refineCurvedBoundaries: false,
            refineGrainBoundaries: true, refinementZones: refinementZones, polycrystal: poly
        )

        var xs: [Double] = []
        var ys: [Double] = []
        var pinned: [Bool] = []
        var fixedConstraints: [(Int, Int)] = []

        if !perX && !perY {
            let bot = sampleSegmentGraded(x1: 0, y1: 0, x2: safeLx, y2: 0, sizeField: sizeField, includeStart: true, includeEnd: false)
            let right = sampleSegmentGraded(x1: safeLx, y1: 0, x2: safeLx, y2: safeLy, sizeField: sizeField, includeStart: true, includeEnd: false)
            let top = sampleSegmentGraded(x1: safeLx, y1: safeLy, x2: 0, y2: safeLy, sizeField: sizeField, includeStart: true, includeEnd: false)
            let left = sampleSegmentGraded(x1: 0, y1: safeLy, x2: 0, y2: 0, sizeField: sizeField, includeStart: true, includeEnd: false)
            let ring = bot + right + top + left
            for (k, p) in ring.enumerated() {
                xs.append(p.0); ys.append(p.1); pinned.append(true)
                fixedConstraints.append((k, (k + 1) % ring.count))
            }
            seedInteriorPoints(xs: &xs, ys: &ys, lx: safeLx, ly: safeLy, sizeField: sizeField, periodicX: false, periodicY: false, seed: seed) { x, y, hLoc in
                min(min(x, safeLx - x), min(y, safeLy - y)) >= 0.45 * hLoc
            }
            while pinned.count < xs.count { pinned.append(false) }

            var tris = delaunayTriangulate(xs: xs, ys: ys, constraints: fixedConstraints)
            let locked = Set(fixedConstraints.map { EdgeKey($0.0, $0.1) })
            smoothInterior(xs: &xs, ys: &ys, tris: &tris, pinned: pinned, lockedEdges: locked, sizeField: sizeField, passes: max(0, min(12, smoothPasses)))

            let tolX = 1e-6 * safeLx, tolY = 1e-6 * safeLy
            var fixU1 = [Bool](repeating: false, count: xs.count)
            var fixU2 = [Bool](repeating: false, count: xs.count)
            if bcX == .dirichlet {
                for i in 0..<xs.count where xs[i] <= tolX || xs[i] >= safeLx - tolX {
                    fixU1[i] = true
                    fixU2[i] = true
                }
            }
            if bcY == .dirichlet {
                for i in 0..<xs.count where ys[i] <= tolY || ys[i] >= safeLy - tolY {
                    fixU1[i] = true
                    fixU2[i] = true
                }
            }
            let coords = tris.map { ((xs[$0.0], ys[$0.0]), (xs[$0.1], ys[$0.1]), (xs[$0.2], ys[$0.2])) }
            let stats = computeQualityStats(tris: tris, coords: coords, vertexCount: xs.count)
            let mesh = QuadMesh2D(
                triNodeX: xs, triNodeY: ys, tris: tris,
                bcX: bcX, bcY: bcY, lx: safeLx, ly: safeLy, xMin: 0.0, yMin: 0.0,
                fixedU1Nodes: fixU1, fixedU2Nodes: fixU2, pinRigidModes: pinRigidModes
            )
            return MacroscopicMeshBuildResult(
                mesh: mesh, pinnedDamageNodes: [], fixedWzNodes: [Bool](repeating: false, count: xs.count),
                elementCount: mesh.elements.count, vertexCount: mesh.nNodes, minDetJRatio: stats.minQualityRatio,
                triQuality: stats
            )
        }

        // Seamless MTM Torus / Cylinder PBC (3×3 doubly-periodic or 3×1 / 1×3 semi-periodic)
        if !perX {
            let leftPts = sampleSegmentGraded(x1: 0, y1: 0, x2: 0, y2: safeLy, sizeField: sizeField, includeStart: true, includeEnd: false)
            let rightPts = sampleSegmentGraded(x1: safeLx, y1: 0, x2: safeLx, y2: safeLy, sizeField: sizeField, includeStart: true, includeEnd: false)
            for p in leftPts { xs.append(p.0); ys.append(p.1); pinned.append(true) }
            for p in rightPts { xs.append(p.0); ys.append(p.1); pinned.append(true) }
        }
        if !perY {
            let botPts = sampleSegmentGraded(x1: 0, y1: 0, x2: safeLx, y2: 0, sizeField: sizeField, includeStart: true, includeEnd: false)
            let topPts = sampleSegmentGraded(x1: 0, y1: safeLy, x2: safeLx, y2: safeLy, sizeField: sizeField, includeStart: true, includeEnd: false)
            for p in botPts { xs.append(p.0); ys.append(p.1); pinned.append(true) }
            for p in topPts { xs.append(p.0); ys.append(p.1); pinned.append(true) }
        }

        seedInteriorPoints(xs: &xs, ys: &ys, lx: safeLx, ly: safeLy, sizeField: sizeField, periodicX: perX, periodicY: perY, seed: seed) { x, y, hLoc in
            let okX = perX || (x >= 0.45 * hLoc && x <= safeLx - 0.45 * hLoc)
            let okY = perY || (y >= 0.45 * hLoc && y <= safeLy - 0.45 * hLoc)
            return okX && okY
        }
        while pinned.count < xs.count { pinned.append(false) }

        let nUnique = xs.count
        let sxShifts = perX ? [-1, 0, 1] : [0]
        let syShifts = perY ? [-1, 0, 1] : [0]
        let padX = min(safeLx, max(4.5 * sizeField.hMax, 0.16 * safeLx))
        let padY = min(safeLy, max(4.5 * sizeField.hMax, 0.16 * safeLy))

        func tileAndTriangulate(_ uX: [Double], _ uY: [Double], fullTile: Bool = false) -> (tx: [Double], ty: [Double], baseID: [Int], tris: [(Int, Int, Int)]) {
            var tx: [Double] = []
            var ty: [Double] = []
            var baseID: [Int] = []
            let estCap = fullTile ? (uX.count * sxShifts.count * syShifts.count) : (uX.count * 2)
            tx.reserveCapacity(estCap)
            ty.reserveCapacity(estCap)
            baseID.reserveCapacity(estCap)
            for sx in sxShifts {
                let ox = Double(sx) * safeLx
                for sy in syShifts {
                    let oy = Double(sy) * safeLy
                    let isCenter = (sx == 0 && sy == 0)
                    for i in 0..<uX.count {
                        if !fullTile && !isCenter {
                            if sx == -1 && uX[i] < safeLx - padX { continue }
                            if sx == 1 && uX[i] > padX { continue }
                            if sy == -1 && uY[i] < safeLy - padY { continue }
                            if sy == 1 && uY[i] > padY { continue }
                        }
                        tx.append(uX[i] + ox)
                        ty.append(uY[i] + oy)
                        baseID.append(i)
                    }
                }
            }
            let ts = delaunayTriangulate(xs: tx, ys: ty)
            return (tx, ty, baseID, ts)
        }

        // Periodic Laplacian smoothing passes (thin-halo ghost copies keep periodic seams synchronized at ~1.5x node count)
        for _ in 0..<max(0, min(4, smoothPasses)) {
            let tiled = tileAndTriangulate(xs, ys, fullTile: false)
            var sumX = [Double](repeating: 0.0, count: nUnique)
            var sumY = [Double](repeating: 0.0, count: nUnique)
            var sumW = [Double](repeating: 0.0, count: nUnique)
            for t in tiled.tris {
                let arr = (t.0, t.1, t.2)
                let ids = [arr.0, arr.1, arr.2]
                for a in 0..<3 {
                    let ia = ids[a]
                    let ua = tiled.baseID[ia]
                    if pinned[ua] { continue }
                    // Only accumulate from central tile copy so periodic images stay strictly synchronized
                    if (perX && (tiled.tx[ia] < 0.0 || tiled.tx[ia] >= safeLx)) ||
                       (perY && (tiled.ty[ia] < 0.0 || tiled.ty[ia] >= safeLy)) { continue }
                    for b in 0..<3 where b != a {
                        let ib = ids[b]
                        let dx = tiled.tx[ib] - tiled.tx[ia]
                        let dy = tiled.ty[ib] - tiled.ty[ia]
                        let hNb = max(1e-6, sizeField.targetH(x: xs[tiled.baseID[ib]], y: ys[tiled.baseID[ib]]))
                        let w = 1.0 / (hNb * hNb)
                        sumX[ua] += w * dx
                        sumY[ua] += w * dy
                        sumW[ua] += w
                    }
                }
            }
            for i in 0..<nUnique where !pinned[i] && sumW[i] > 1e-18 {
                var nxP = xs[i] + 0.45 * (sumX[i] / sumW[i])
                var nyP = ys[i] + 0.45 * (sumY[i] / sumW[i])
                if perX {
                    nxP = nxP.truncatingRemainder(dividingBy: safeLx)
                    if nxP < 0 { nxP += safeLx }
                    if nxP >= safeLx { nxP = 0.0 }
                } else {
                    nxP = min(safeLx - 1e-4, max(1e-4, nxP))
                }
                if perY {
                    nyP = nyP.truncatingRemainder(dividingBy: safeLy)
                    if nyP < 0 { nyP += safeLy }
                    if nyP >= safeLy { nyP = 0.0 }
                } else {
                    nyP = min(safeLy - 1e-4, max(1e-4, nyP))
                }
                xs[i] = nxP
                ys[i] = nyP
            }
        }

        // Extract unique torus triangles canonically (centroid in [0, Lx) × [0, Ly) + shift-dedup)
        struct TorusTriKey: Hashable {
            let u0: Int; let u1: Int; let u2: Int
            let sx1: Int; let sy1: Int; let sx2: Int; let sy2: Int
        }
        func extractTorusTris(from tiled: (tx: [Double], ty: [Double], baseID: [Int], tris: [(Int, Int, Int)])) -> (
            tris: [(Int, Int, Int)],
            coords: [((Double, Double), (Double, Double), (Double, Double))],
            area: Double
        ) {
            var seen = Set<TorusTriKey>()
            var outTris: [(Int, Int, Int)] = []
            var outCoords: [((Double, Double), (Double, Double), (Double, Double))] = []
            var totalArea = 0.0
            for t in tiled.tris {
                let x0 = tiled.tx[t.0], y0 = tiled.ty[t.0]
                let x1 = tiled.tx[t.1], y1 = tiled.ty[t.1]
                let x2 = tiled.tx[t.2], y2 = tiled.ty[t.2]
                let cx = (x0 + x1 + x2) / 3.0
                let cy = (y0 + y1 + y2) / 3.0
                if cx < -1e-12 || cx >= safeLx - 1e-12 || cy < -1e-12 || cy >= safeLy - 1e-12 {
                    continue
                }
                let u0 = tiled.baseID[t.0], u1 = tiled.baseID[t.1], u2 = tiled.baseID[t.2]
                let sx0 = perX ? Int(((x0 - xs[u0]) / safeLx).rounded()) : 0
                let sy0 = perY ? Int(((y0 - ys[u0]) / safeLy).rounded()) : 0
                let sx1 = perX ? Int(((x1 - xs[u1]) / safeLx).rounded()) : 0
                let sy1 = perY ? Int(((y1 - ys[u1]) / safeLy).rounded()) : 0
                let sx2 = perX ? Int(((x2 - xs[u2]) / safeLx).rounded()) : 0
                let sy2 = perY ? Int(((y2 - ys[u2]) / safeLy).rounded()) : 0
                let rU: (Int, Int, Int); let rS: (Int, Int, Int, Int)
                let p0 = (xs[u0] + Double(sx0) * safeLx, ys[u0] + Double(sy0) * safeLy)
                let p1 = (xs[u1] + Double(sx1) * safeLx, ys[u1] + Double(sy1) * safeLy)
                let p2 = (xs[u2] + Double(sx2) * safeLx, ys[u2] + Double(sy2) * safeLy)
                let shiftedCoords: ((Double, Double), (Double, Double), (Double, Double))
                let rot0 = (u0, u1, u2), rot1 = (u1, u2, u0), rot2 = (u2, u0, u1)
                func lessRot(_ a: (Int, Int, Int), _ b: (Int, Int, Int)) -> Bool {
                    if a.0 != b.0 { return a.0 < b.0 }
                    if a.1 != b.1 { return a.1 < b.1 }
                    return a.2 < b.2
                }
                if lessRot(rot0, rot1) && lessRot(rot0, rot2) {
                    rU = rot0; rS = (sx1 - sx0, sy1 - sy0, sx2 - sx0, sy2 - sy0)
                    shiftedCoords = (p0, p1, p2)
                } else if lessRot(rot1, rot2) {
                    rU = rot1; rS = (sx2 - sx1, sy2 - sy1, sx0 - sx1, sy0 - sy1)
                    shiftedCoords = (p1, p2, p0)
                } else {
                    rU = rot2; rS = (sx0 - sx2, sy0 - sy2, sx1 - sx2, sy1 - sy2)
                    shiftedCoords = (p2, p0, p1)
                }
                let key = TorusTriKey(u0: rU.0, u1: rU.1, u2: rU.2, sx1: rS.0, sy1: rS.1, sx2: rS.2, sy2: rS.3)
                if seen.insert(key).inserted {
                    let ax = perX ? Double(Int(((shiftedCoords.0.0 - xs[rU.0]) / safeLx).rounded())) * safeLx : 0.0
                    let ay = perY ? Double(Int(((shiftedCoords.0.1 - ys[rU.0]) / safeLy).rounded())) * safeLy : 0.0
                    let c = (
                        (shiftedCoords.0.0 - ax, shiftedCoords.0.1 - ay),
                        (shiftedCoords.1.0 - ax, shiftedCoords.1.1 - ay),
                        (shiftedCoords.2.0 - ax, shiftedCoords.2.1 - ay)
                    )
                    totalArea += 0.5 * abs(orient2D(c.0.0, c.0.1, c.1.0, c.1.1, c.2.0, c.2.1))
                    outTris.append(rU)
                    outCoords.append(c)
                }
            }
            return (outTris, outCoords, totalArea)
        }

        struct TorusEdgeKey: Hashable {
            let a: Int; let b: Int
            let dsx: Int; let dsy: Int
        }
        func isTorusManifold(_ res: (tris: [(Int, Int, Int)], coords: [((Double, Double), (Double, Double), (Double, Double))], area: Double)) -> Bool {
            let targetArea = safeLx * safeLy
            guard abs(res.area - targetArea) <= 1e-5 * targetArea else { return false }
            let tolB = 1e-5 * min(safeLx, safeLy)
            var edgeCounts: [TorusEdgeKey: Int] = [:]
            edgeCounts.reserveCapacity(res.tris.count * 2)
            var edgePts: [TorusEdgeKey: ((Double, Double), (Double, Double))] = [:]
            for ei in 0..<res.tris.count {
                let u = res.tris[ei]
                let c = res.coords[ei]
                let edges: [(Int, Int, (Double, Double), (Double, Double))] = [
                    (u.0, u.1, c.0, c.1),
                    (u.1, u.2, c.1, c.2),
                    (u.2, u.0, c.2, c.0)
                ]
                for (uA, uB, pA, pB) in edges {
                    let sAx = perX ? Int(((pA.0 - xs[uA]) / safeLx).rounded()) : 0
                    let sAy = perY ? Int(((pA.1 - ys[uA]) / safeLy).rounded()) : 0
                    let sBx = perX ? Int(((pB.0 - xs[uB]) / safeLx).rounded()) : 0
                    let sBy = perY ? Int(((pB.1 - ys[uB]) / safeLy).rounded()) : 0
                    var dsx = sBx - sAx, dsy = sBy - sAy
                    var a = uA, b = uB
                    if a > b || (a == b && (dsx < 0 || (dsx == 0 && dsy < 0))) {
                        swap(&a, &b)
                        dsx = -dsx; dsy = -dsy
                    }
                    let ek = TorusEdgeKey(a: a, b: b, dsx: dsx, dsy: dsy)
                    edgeCounts[ek, default: 0] += 1
                    if edgePts[ek] == nil { edgePts[ek] = (pA, pB) }
                }
            }
            for (ek, cnt) in edgeCounts {
                if cnt == 2 { continue }
                if cnt == 1, let pts = edgePts[ek] {
                    let onNonPerX = !perX && ((abs(pts.0.0) <= tolB && abs(pts.1.0) <= tolB) || (abs(pts.0.0 - safeLx) <= tolB && abs(pts.1.0 - safeLx) <= tolB))
                    let onNonPerY = !perY && ((abs(pts.0.1) <= tolB && abs(pts.1.1) <= tolB) || (abs(pts.0.1 - safeLy) <= tolB && abs(pts.1.1 - safeLy) <= tolB))
                    if onNonPerX || onNonPerY { continue }
                }
                return false
            }
            return true
        }

        var extracted = extractTorusTris(from: tileAndTriangulate(xs, ys, fullTile: false))
        if !isTorusManifold(extracted) {
            extracted = extractTorusTris(from: tileAndTriangulate(xs, ys, fullTile: true))
        }
        let torusTris = extracted.tris
        let torusCoords = extracted.coords

        let display = buildPeriodicDisplayMesh(
            tris: torusTris, elemCoords: torusCoords, lx: safeLx, ly: safeLy, periodicX: perX, periodicY: perY
        )

        var fixU1 = [Bool](repeating: false, count: nUnique)
        var fixU2 = [Bool](repeating: false, count: nUnique)
        let tolX = 1e-6 * safeLx, tolY = 1e-6 * safeLy
        if bcX == .dirichlet {
            for i in 0..<nUnique where xs[i] <= tolX || xs[i] >= safeLx - tolX {
                fixU1[i] = true
                fixU2[i] = true
            }
        }
        if bcY == .dirichlet {
            for i in 0..<nUnique where ys[i] <= tolY || ys[i] >= safeLy - tolY {
                fixU1[i] = true
                fixU2[i] = true
            }
        }

        let stats = computeQualityStats(tris: torusTris, coords: torusCoords, vertexCount: nUnique)
        let mesh = QuadMesh2D(
            triNodeX: xs, triNodeY: ys, tris: torusTris, elemCoords: torusCoords,
            displayVertexX: display.vx, displayVertexY: display.vy,
            displayTriIndices: display.triIdx, displayVertexInterp: display.interp,
            displayTriToElement: display.triToElem,
            bcX: bcX, bcY: bcY, lx: safeLx, ly: safeLy, xMin: 0.0, yMin: 0.0,
            fixedU1Nodes: fixU1, fixedU2Nodes: fixU2, pinRigidModes: pinRigidModes
        )
        return MacroscopicMeshBuildResult(
            mesh: mesh, pinnedDamageNodes: [], fixedWzNodes: [Bool](repeating: false, count: nUnique),
            elementCount: mesh.elements.count, vertexCount: mesh.nNodes, minDetJRatio: stats.minQualityRatio,
            triQuality: stats
        )
    }

    /// Build a non-uniform P1 triangular single-layer mesh from a `MacroscopicGeometryConfig2D`.
    public static func buildSingleLayer(
        config: MacroscopicGeometryConfig2D,
        nx: Int,
        ny: Int,
        lx: Double,
        ly: Double,
        pinRigidModesIfUnconstrained: Bool = true,
        hasSubstrate: Bool = false,
        polycrystalConfig: PolycrystalConfig2D? = nil
    ) -> MacroscopicMeshBuildResult {
        let safeLx = max(0.05, lx.isFinite ? lx : 1.0)
        let safeLy = max(0.05, ly.isFinite ? ly : 0.6)
        let poly = (polycrystalConfig?.sanitized().enabled == true)
            ? PolycrystalMicrostructure2D(
                config: polycrystalConfig!,
                baseMaterial: ElasticMaterial2D(),
                lx: safeLx,
                ly: safeLy,
                originX: 0.0,
                originY: 0.0,
                bcX: .natural,
                bcY: .natural
            )
            : nil

        let sizeField = MeshSizeField2D.make(
            config: config, nx: nx, ny: ny, lx: safeLx, ly: safeLy,
            periodicX: false, periodicY: false,
            refinementRatio: config.triRefinementRatio, gradingRate: config.triGradingRate,
            refineCrackTips: config.triRefineCrackTips,
            refineCutouts: config.triRefineCutouts,
            refineCurvedBoundaries: config.triRefineCurvedBoundaries,
            refineGrainBoundaries: config.triRefineGrainBoundaries,
            refinementZones: config.refinementZones,
            polycrystal: poly
        )

        var xs: [Double] = []
        var ys: [Double] = []
        var pinned: [Bool] = []
        var constraints: [(Int, Int)] = []

        func addLoop(_ pts: [(Double, Double)]) {
            guard pts.count >= 3 else { return }
            let base = xs.count
            for p in pts {
                xs.append(p.0); ys.append(p.1); pinned.append(true)
            }
            for k in 0..<pts.count {
                constraints.append((base + k, base + (k + 1) % pts.count))
            }
        }

        // 1 & 2. Outer silhouette & cutout contours.
        // If any cutout touches/intersects the outer boundary (e.g. .vNotch / .dent preset),
        // extract ALL closed loops of the combined SDF so outer + notch form non-crossing loops.
        let hOuter = config.triRefineCurvedBoundaries ? sizeField.hOuter : sizeField.hMax
        let hCut = config.triRefineCutouts ? sizeField.hCutout : sizeField.hMax
        let enabledCutouts = config.cutouts.filter { $0.enabled }
        var interiorCutoutLoops: [[(Double, Double)]] = []
        var hasEdgeTouchingCutout = false
        for cut in enabledCutouts {
            if cut.kind == .vNotch {
                hasEdgeTouchingCutout = true
                break
            }
            let loops = extractSDFBoundaryLoops(
                sdf: { x, y in config.cutoutSignedDistance(cut, x: x, y: y, lx: safeLx, ly: safeLy) },
                lx: safeLx, ly: safeLy, hSample: hCut, clampToBox: false
            )
            var touches = false
            for lp in loops {
                if lp.contains(where: { config.baseOuterSignedDistance(x: $0.0, y: $0.1, lx: safeLx, ly: safeLy) >= -0.5 * hCut }) {
                    touches = true
                    break
                }
            }
            if touches {
                hasEdgeTouchingCutout = true
                break
            }
            interiorCutoutLoops.append(contentsOf: loops)
        }
        if hasEdgeTouchingCutout {
            let combinedLoops = extractSDFBoundaryLoops(
                sdf: { x, y in config.signedDistance(x: x, y: y, lx: safeLx, ly: safeLy) },
                lx: safeLx, ly: safeLy, hSample: min(hOuter, hCut), clampToBox: true
            )
            for lp in combinedLoops { addLoop(lp) }
        } else {
            if let poly = exactOuterPolygon(config: config, lx: safeLx, ly: safeLy) {
                addLoop(samplePolygonGraded(poly, sizeField: sizeField))
            } else {
                let outerLoops = extractSDFBoundaryLoops(
                    sdf: { x, y in config.baseOuterSignedDistance(x: x, y: y, lx: safeLx, ly: safeLy) },
                    lx: safeLx, ly: safeLy, hSample: hOuter, clampToBox: true
                )
                for lp in outerLoops { addLoop(lp) }
            }
            for lp in interiorCutoutLoops { addLoop(lp) }
        }

        // 3. .nodeSplit pre-crack polylines (added as constrained interior segments with exact tracked IDs)
        var crackSpecs: [(GeometryPreCrack2D, [Int])] = []
        for crack in config.preCracks where crack.enabled && crack.mode == .nodeSplit {
            let x1 = crack.x1 * safeLx, y1 = crack.y1 * safeLy
            let x2 = crack.x2 * safeLx, y2 = crack.y2 * safeLy
            let pts = sampleSegmentGraded(x1: x1, y1: y1, x2: x2, y2: y2, sizeField: sizeField, includeStart: true, includeEnd: true)
            guard pts.count >= 2 else { continue }
            var ids: [Int] = []
            for p in pts {
                var found = -1
                let mergeTol2 = (0.28 * sizeField.hMin) * (0.28 * sizeField.hMin)
                for i in 0..<xs.count {
                    let dx = xs[i] - p.0, dy = ys[i] - p.1
                    if dx * dx + dy * dy <= mergeTol2 { found = i; break }
                }
                if found >= 0 {
                    ids.append(found)
                } else {
                    ids.append(xs.count)
                    xs.append(p.0); ys.append(p.1); pinned.append(true)
                }
            }
            var dedupIDs: [Int] = []
            for id in ids {
                if dedupIDs.last != id { dedupIDs.append(id) }
            }
            for k in 0..<(dedupIDs.count - 1) {
                constraints.append((dedupIDs[k], dedupIDs[k + 1]))
            }
            if dedupIDs.count >= 2 {
                crackSpecs.append((crack, dedupIDs))
            }
        }

        // 4. Seed graded interior vertices strictly inside solid
        seedInteriorPoints(xs: &xs, ys: &ys, lx: safeLx, ly: safeLy, sizeField: sizeField, periodicX: false, periodicY: false, seed: 12345) { x, y, hLoc in
            config.signedDistance(x: x, y: y, lx: safeLx, ly: safeLy) <= -0.40 * hLoc
        }
        while pinned.count < xs.count { pinned.append(false) }

        // 5. Constrained Delaunay triangulation + domain carving
        let rawTris = delaunayTriangulate(xs: xs, ys: ys, constraints: constraints)
        var tris: [(Int, Int, Int)] = []
        tris.reserveCapacity(rawTris.count)
        for t in rawTris {
            let cx = (xs[t.0] + xs[t.1] + xs[t.2]) / 3.0
            let cy = (ys[t.0] + ys[t.1] + ys[t.2]) / 3.0
            if config.signedDistance(x: cx, y: cy, lx: safeLx, ly: safeLy) <= 0.0 {
                tris.append(t)
            }
        }
        if tris.isEmpty { tris = rawTris }

        // 6. Compact unused vertices and remap constraints
        var used = [Bool](repeating: false, count: xs.count)
        for t in tris { used[t.0] = true; used[t.1] = true; used[t.2] = true }
        var remap = [Int](repeating: -1, count: xs.count)
        var cX: [Double] = [], cY: [Double] = [], cPin: [Bool] = []
        for i in 0..<xs.count where used[i] {
            remap[i] = cX.count
            cX.append(xs[i]); cY.append(ys[i]); cPin.append(pinned[i])
        }
        tris = tris.map { (remap[$0.0], remap[$0.1], remap[$0.2]) }
        let locked = Set(constraints.compactMap { e -> EdgeKey? in
            let a = remap[e.0], b = remap[e.1]
            return (a >= 0 && b >= 0 && a != b) ? EdgeKey(a, b) : nil
        })

        // 7. Smooth interior & apply Lawson flips
        smoothInterior(xs: &cX, ys: &cY, tris: &tris, pinned: cPin, lockedEdges: locked, sizeField: sizeField, passes: max(0, min(12, config.triSmoothPasses)))

        // 8. Topological node-split pre-cracks (strictly using tracked exact vertex chains)
        var parentMap = Array(0..<cX.count)
        for (crack, origChain) in crackSpecs {
            let remapped = origChain.compactMap { id -> Int? in
                let r = remap[id]
                return r >= 0 ? r : nil
            }
            var dedup: [Int] = []
            for id in remapped {
                if dedup.last != id { dedup.append(id) }
            }
            applyNodeSplitCrack(
                crack: crack, exactChainNodeIDs: dedup,
                lx: safeLx, ly: safeLy, nodeX: &cX, nodeY: &cY, tris: &tris, parentMap: &parentMap
            )
        }

        let coords = tris.map { ((cX[$0.0], cY[$0.0]), (cX[$0.1], cY[$0.1]), (cX[$0.2], cY[$0.2])) }
        let stats = computeQualityStats(tris: tris, coords: coords, vertexCount: cX.count)
        let hChar = max(1e-5, stats.hMax)
        let pinnedDamage = MacroscopicQuadMesher2D.collectDamagePinNodes(
            config: config, lx: safeLx, ly: safeLy, hChar: hChar, nodeX: cX, nodeY: cY
        )

        let bdyNodes = MacroscopicQuadMesher2D.collectBoundaryNodeSet(tris: tris)
        let subBCs = MacroscopicQuadMesher2D.evaluateBCRules(
            rules: config.bcRules, nodeX: cX, nodeY: cY, bdyNodes: bdyNodes,
            lx: safeLx, ly: safeLy, hx: hChar, hy: hChar
        )
        let subU0_1 = MacroscopicQuadMesher2D.solveHarmonicLiftingTris(
            nodeX: cX, nodeY: cY, tris: tris, fixed: subBCs.fixU1, prescribed: subBCs.g1
        )
        let subU0_2 = MacroscopicQuadMesher2D.solveHarmonicLiftingTris(
            nodeX: cX, nodeY: cY, tris: tris, fixed: subBCs.fixU2, prescribed: subBCs.g2
        )

        if hasSubstrate {
            let filmResolved = MacroscopicQuadMesher2D.resolveFilmMeshBCsTris(
                config: config, filmNodeX: cX, filmNodeY: cY, filmTris: tris, filmBdyNodes: bdyNodes,
                mappedSubFixU1: subBCs.fixU1, mappedSubFixU2: subBCs.fixU2, mappedSubFixWz: subBCs.fixWz,
                mappedSubU0_1: subU0_1, mappedSubU0_2: subU0_2,
                lx: safeLx, ly: safeLy, hx: hChar, hy: hChar
            )
            let mesh = QuadMesh2D(
                triNodeX: cX, triNodeY: cY, tris: tris,
                bcX: .natural, bcY: .natural, lx: safeLx, ly: safeLy, xMin: 0.0, yMin: 0.0,
                fixedU1Nodes: filmResolved.fixU1, fixedU2Nodes: filmResolved.fixU2,
                liftingU0_1: filmResolved.u0_1, liftingU0_2: filmResolved.u0_2,
                interfaceDeltaU0_1: filmResolved.deltaU0_1, interfaceDeltaU0_2: filmResolved.deltaU0_2,
                pinRigidModes: false
            )
            return MacroscopicMeshBuildResult(
                mesh: mesh, pinnedDamageNodes: pinnedDamage, fixedWzNodes: filmResolved.fixWz,
                bcRuleMatchedCounts: subBCs.matchedCounts, filmBCRuleMatchedCounts: filmResolved.matchedCounts,
                subFixedU1Nodes: subBCs.fixU1, subFixedU2Nodes: subBCs.fixU2,
                subU0_1: subU0_1, subU0_2: subU0_2,
                elementCount: mesh.elements.count, vertexCount: mesh.nNodes, minDetJRatio: stats.minQualityRatio,
                triQuality: stats
            )
        } else {
            let mesh = QuadMesh2D(
                triNodeX: cX, triNodeY: cY, tris: tris,
                bcX: .natural, bcY: .natural, lx: safeLx, ly: safeLy, xMin: 0.0, yMin: 0.0,
                fixedU1Nodes: subBCs.fixU1, fixedU2Nodes: subBCs.fixU2,
                liftingU0_1: subU0_1, liftingU0_2: subU0_2,
                pinRigidModes: pinRigidModesIfUnconstrained
            )
            return MacroscopicMeshBuildResult(
                mesh: mesh, pinnedDamageNodes: pinnedDamage, fixedWzNodes: subBCs.fixWz,
                bcRuleMatchedCounts: subBCs.matchedCounts, filmBCRuleMatchedCounts: subBCs.matchedCounts,
                subFixedU1Nodes: subBCs.fixU1, subFixedU2Nodes: subBCs.fixU2,
                subU0_1: subU0_1, subU0_2: subU0_2,
                elementCount: mesh.elements.count, vertexCount: mesh.nNodes, minDetJRatio: stats.minQualityRatio,
                triQuality: stats
            )
        }
    }

    /// Build a conformal P1 triangular bilayer mesh (both `.matchedCarved` and `.patternedFilmOnContinuousSubstrate`).
    public static func buildBilayer(
        config: MacroscopicGeometryConfig2D,
        nx: Int,
        ny: Int,
        lx: Double,
        ly: Double,
        pinRigidModesIfUnconstrained: Bool = true,
        polycrystalConfig: PolycrystalConfig2D? = nil
    ) -> MacroscopicBilayerBuildResult {
        if config.bilayerMode == .matchedCarved {
            let single = buildSingleLayer(
                config: config, nx: nx, ny: ny, lx: lx, ly: ly,
                pinRigidModesIfUnconstrained: pinRigidModesIfUnconstrained,
                hasSubstrate: true, polycrystalConfig: polycrystalConfig
            )
            let subMesh = QuadMesh2D(
                triNodeX: single.mesh.nodeX, triNodeY: single.mesh.nodeY,
                tris: single.mesh.elements.map { ($0.nodes.0, $0.nodes.1, $0.nodes.2) },
                bcX: .natural, bcY: .natural, lx: single.mesh.lx, ly: single.mesh.ly,
                xMin: single.mesh.xMin, yMin: single.mesh.yMin,
                fixedU1Nodes: single.subFixedU1Nodes, fixedU2Nodes: single.subFixedU2Nodes,
                liftingU0_1: single.subU0_1, liftingU0_2: single.subU0_2,
                pinRigidModes: pinRigidModesIfUnconstrained
            )
            return MacroscopicBilayerBuildResult(
                filmMesh: single.mesh, subMesh: subMesh,
                filmToSubElement: Array(0..<single.mesh.elements.count),
                pinnedDamageNodes: single.pinnedDamageNodes, fixedWzNodes: single.fixedWzNodes,
                bcRuleMatchedCounts: single.bcRuleMatchedCounts,
                filmBCRuleMatchedCounts: single.filmBCRuleMatchedCounts,
                minDetJRatio: single.minDetJRatio,
                triQuality: single.triQuality
            )
        }

        // Patterned film island on continuous rectangular substrate with conformal internal contour edges
        let safeLx = max(0.05, lx.isFinite ? lx : 1.0)
        let safeLy = max(0.05, ly.isFinite ? ly : 0.6)
        let poly = (polycrystalConfig?.sanitized().enabled == true)
            ? PolycrystalMicrostructure2D(
                config: polycrystalConfig!,
                baseMaterial: ElasticMaterial2D(),
                lx: safeLx,
                ly: safeLy,
                originX: 0.0,
                originY: 0.0,
                bcX: .natural,
                bcY: .natural
            )
            : nil
        let sizeField = MeshSizeField2D.make(
            config: config, nx: nx, ny: ny, lx: safeLx, ly: safeLy,
            periodicX: false, periodicY: false,
            refinementRatio: config.triRefinementRatio, gradingRate: config.triGradingRate,
            refineCrackTips: config.triRefineCrackTips,
            refineCutouts: config.triRefineCutouts,
            refineCurvedBoundaries: config.triRefineCurvedBoundaries,
            refineGrainBoundaries: config.triRefineGrainBoundaries,
            refinementZones: config.refinementZones,
            polycrystal: poly
        )

        var xs: [Double] = [], ys: [Double] = [], pinned: [Bool] = [], constraints: [(Int, Int)] = []
        let edgeTol = 1e-4 * min(safeLx, safeLy)
        let mergeTol = 0.28 * sizeField.hMin
        let mergeTol2 = mergeTol * mergeTol

        var botEdge: [(Double, Int)] = []
        var rightEdge: [(Double, Int)] = []
        var topEdge: [(Double, Int)] = []
        var leftEdge: [(Double, Int)] = []

        func registerOuterEdges(_ id: Int, _ x: Double, _ y: Double) {
            if abs(y) <= edgeTol { botEdge.append((x, id)) }
            if abs(x - safeLx) <= edgeTol { rightEdge.append((y, id)) }
            if abs(y - safeLy) <= edgeTol { topEdge.append((x, id)) }
            if abs(x) <= edgeTol { leftEdge.append((y, id)) }
        }

        func addOuterPt(_ x: Double, _ y: Double) {
            let sx = abs(x) <= edgeTol ? 0.0 : (abs(x - safeLx) <= edgeTol ? safeLx : x)
            let sy = abs(y) <= edgeTol ? 0.0 : (abs(y - safeLy) <= edgeTol ? safeLy : y)
            for i in 0..<xs.count {
                let dx = xs[i] - sx, dy = ys[i] - sy
                if dx * dx + dy * dy <= mergeTol2 { return }
            }
            let id = xs.count
            xs.append(sx); ys.append(sy); pinned.append(true)
            registerOuterEdges(id, sx, sy)
        }

        // Outer continuous substrate rectangle (4 corners + graded edge samples)
        addOuterPt(0, 0); addOuterPt(safeLx, 0); addOuterPt(safeLx, safeLy); addOuterPt(0, safeLy)
        for p in sampleSegmentGraded(x1: 0, y1: 0, x2: safeLx, y2: 0, sizeField: sizeField, includeStart: false, includeEnd: false) { addOuterPt(p.0, p.1) }
        for p in sampleSegmentGraded(x1: safeLx, y1: 0, x2: safeLx, y2: safeLy, sizeField: sizeField, includeStart: false, includeEnd: false) { addOuterPt(p.0, p.1) }
        for p in sampleSegmentGraded(x1: safeLx, y1: safeLy, x2: 0, y2: safeLy, sizeField: sizeField, includeStart: false, includeEnd: false) { addOuterPt(p.0, p.1) }
        for p in sampleSegmentGraded(x1: 0, y1: safeLy, x2: 0, y2: 0, sizeField: sizeField, includeStart: false, includeEnd: false) { addOuterPt(p.0, p.1) }

        func onSameOuterEdge(_ a: (Double, Double), _ b: (Double, Double)) -> Bool {
            if abs(a.1) <= edgeTol && abs(b.1) <= edgeTol { return true }
            if abs(a.1 - safeLy) <= edgeTol && abs(b.1 - safeLy) <= edgeTol { return true }
            if abs(a.0) <= edgeTol && abs(b.0) <= edgeTol { return true }
            if abs(a.0 - safeLx) <= edgeTol && abs(b.0 - safeLx) <= edgeTol { return true }
            return false
        }

        func resolveContourVertex(_ p: (Double, Double)) -> Int {
            var sx = min(safeLx, max(0.0, p.0))
            var sy = min(safeLy, max(0.0, p.1))
            let onB = abs(sy) <= edgeTol
            let onT = abs(sy - safeLy) <= edgeTol
            let onL = abs(sx) <= edgeTol
            let onR = abs(sx - safeLx) <= edgeTol
            if onB { sy = 0.0 }
            if onT { sy = safeLy }
            if onL { sx = 0.0 }
            if onR { sx = safeLx }
            let onOuter = onB || onT || onL || onR
            var found = -1
            var bestD2 = mergeTol2
            for i in 0..<xs.count {
                let dx = xs[i] - sx, dy = ys[i] - sy
                let d2 = dx * dx + dy * dy
                if d2 <= bestD2 {
                    bestD2 = d2
                    found = i
                }
            }
            if found >= 0 {
                if onOuter { registerOuterEdges(found, xs[found], ys[found]) }
                return found
            }
            let id = xs.count
            xs.append(sx); ys.append(sy); pinned.append(true)
            if onOuter { registerOuterEdges(id, sx, sy) }
            return id
        }

        var constraintSet = Set<EdgeKey>()
        func addConstraintUnique(_ a: Int, _ b: Int) {
            guard a != b else { return }
            let ek = EdgeKey(a, b)
            if constraintSet.insert(ek).inserted {
                constraints.append((a, b))
            }
        }

        // Internal conformal film island silhouette & cutouts (skipping segments overlapping outer rect edges)
        let hOuter = config.triRefineCurvedBoundaries ? sizeField.hOuter : sizeField.hMax
        let hCut = config.triRefineCutouts ? sizeField.hCutout : sizeField.hMax
        let hasCutouts = config.cutouts.contains(where: { $0.enabled })
        var filmLoops: [[(Double, Double)]] = []
        if !hasCutouts, config.shape != .rectangle, let poly = exactOuterPolygon(config: config, lx: safeLx, ly: safeLy) {
            filmLoops.append(samplePolygonGraded(poly, sizeField: sizeField))
        } else if hasCutouts || config.shape != .rectangle {
            filmLoops = extractSDFBoundaryLoops(
                sdf: { x, y in config.signedDistance(x: x, y: y, lx: safeLx, ly: safeLy) },
                lx: safeLx, ly: safeLy, hSample: min(hOuter, hCut), clampToBox: true
            )
        }
        for lp in filmLoops where lp.count >= 3 {
            for k in 0..<lp.count {
                let a = lp[k]
                let b = lp[(k + 1) % lp.count]
                if onSameOuterEdge(a, b) { continue }
                let idA = resolveContourVertex(a)
                let idB = resolveContourVertex(b)
                addConstraintUnique(idA, idB)
            }
        }

        // Constrain .nodeSplit pre-cracks in the substrate triangulation before Delaunay so film splits align exactly
        var crackSpecs: [(GeometryPreCrack2D, [Int])] = []
        for crack in config.preCracks where crack.enabled && crack.mode == .nodeSplit {
            let x1 = crack.x1 * safeLx, y1 = crack.y1 * safeLy
            let x2 = crack.x2 * safeLx, y2 = crack.y2 * safeLy
            let pts = sampleSegmentGraded(x1: x1, y1: y1, x2: x2, y2: y2, sizeField: sizeField, includeStart: true, includeEnd: true)
            guard pts.count >= 2 else { continue }
            var dedup: [Int] = []
            for p in pts {
                let id = resolveContourVertex(p)
                if dedup.last != id { dedup.append(id) }
            }
            for k in 0..<(dedup.count - 1) {
                addConstraintUnique(dedup[k], dedup[k + 1])
            }
            if dedup.count >= 2 {
                crackSpecs.append((crack, dedup))
            }
        }

        // Emit sorted, subdivided outer rectangle edge constraints (zero overlapping segments)
        func emitEdgeChain(_ items: [(Double, Int)], ascending: Bool) {
            let sorted = items.sorted { ascending ? ($0.0 < $1.0) : ($0.0 > $1.0) }
            var unique: [Int] = []
            for (_, id) in sorted {
                if unique.last != id { unique.append(id) }
            }
            for k in 0..<max(0, unique.count - 1) {
                addConstraintUnique(unique[k], unique[k + 1])
            }
        }
        emitEdgeChain(botEdge, ascending: true)
        emitEdgeChain(rightEdge, ascending: true)
        emitEdgeChain(topEdge, ascending: false)
        emitEdgeChain(leftEdge, ascending: false)

        seedInteriorPoints(xs: &xs, ys: &ys, lx: safeLx, ly: safeLy, sizeField: sizeField, periodicX: false, periodicY: false, seed: 12345) { x, y, hLoc in
            min(min(x, safeLx - x), min(y, safeLy - y)) >= 0.40 * hLoc
        }
        while pinned.count < xs.count { pinned.append(false) }

        var subTris = delaunayTriangulate(xs: xs, ys: ys, constraints: constraints)
        let locked = Set(constraints.map { EdgeKey($0.0, $0.1) })
        smoothInterior(xs: &xs, ys: &ys, tris: &subTris, pinned: pinned, lockedEdges: locked, sizeField: sizeField, passes: max(0, min(12, config.triSmoothPasses)))

        // Extract film subset conforming to the continuous substrate triangulation
        var filmToSubElem: [Int] = []
        var filmToSubNode: [Int] = []
        var subToFilmNode = [Int](repeating: -1, count: xs.count)
        var filmNodeX: [Double] = [], filmNodeY: [Double] = []
        var filmTris: [(Int, Int, Int)] = []

        func getFilmNode(_ sNd: Int) -> Int {
            if subToFilmNode[sNd] >= 0 { return subToFilmNode[sNd] }
            let id = filmNodeX.count
            subToFilmNode[sNd] = id
            filmToSubNode.append(sNd)
            filmNodeX.append(xs[sNd])
            filmNodeY.append(ys[sNd])
            return id
        }
        for (sEi, t) in subTris.enumerated() {
            let cx = (xs[t.0] + xs[t.1] + xs[t.2]) / 3.0
            let cy = (ys[t.0] + ys[t.1] + ys[t.2]) / 3.0
            if config.signedDistance(x: cx, y: cy, lx: safeLx, ly: safeLy) <= 0.0 {
                filmToSubElem.append(sEi)
                filmTris.append((getFilmNode(t.0), getFilmNode(t.1), getFilmNode(t.2)))
            }
        }
        if filmTris.isEmpty {
            for (sEi, t) in subTris.enumerated() {
                filmToSubElem.append(sEi)
                filmTris.append((getFilmNode(t.0), getFilmNode(t.1), getFilmNode(t.2)))
            }
        }

        // Film-only node-split pre-cracks using exact tracked vertex chains
        var filmOrigParent = Array(0..<filmNodeX.count)
        for (crack, sChain) in crackSpecs {
            let fChain = sChain.compactMap { sNd -> Int? in
                let fNd = subToFilmNode[sNd]
                return fNd >= 0 ? fNd : nil
            }
            var dedup: [Int] = []
            for id in fChain {
                if dedup.last != id { dedup.append(id) }
            }
            applyNodeSplitCrack(
                crack: crack, exactChainNodeIDs: dedup,
                lx: safeLx, ly: safeLy, nodeX: &filmNodeX, nodeY: &filmNodeY, tris: &filmTris, parentMap: &filmOrigParent
            )
        }

        let fCoords = filmTris.map { ((filmNodeX[$0.0], filmNodeY[$0.0]), (filmNodeX[$0.1], filmNodeY[$0.1]), (filmNodeX[$0.2], filmNodeY[$0.2])) }
        let sCoords = subTris.map { ((xs[$0.0], ys[$0.0]), (xs[$0.1], ys[$0.1]), (xs[$0.2], ys[$0.2])) }
        let fStats = computeQualityStats(tris: filmTris, coords: fCoords, vertexCount: filmNodeX.count)
        let sStats = computeQualityStats(tris: subTris, coords: sCoords, vertexCount: xs.count)
        let minQ = min(fStats.minQualityRatio, sStats.minQualityRatio)
        let hChar = max(1e-5, sStats.hMax)

        let pinnedDamage = MacroscopicQuadMesher2D.collectDamagePinNodes(
            config: config, lx: safeLx, ly: safeLy, hChar: hChar, nodeX: filmNodeX, nodeY: filmNodeY
        )
        let subBdyNodes = MacroscopicQuadMesher2D.collectBoundaryNodeSet(tris: subTris)
        let subBCs = MacroscopicQuadMesher2D.evaluateBCRules(
            rules: config.bcRules, nodeX: xs, nodeY: ys, bdyNodes: subBdyNodes,
            lx: safeLx, ly: safeLy, hx: hChar, hy: hChar
        )
        let subU0_1 = MacroscopicQuadMesher2D.solveHarmonicLiftingTris(nodeX: xs, nodeY: ys, tris: subTris, fixed: subBCs.fixU1, prescribed: subBCs.g1)
        let subU0_2 = MacroscopicQuadMesher2D.solveHarmonicLiftingTris(nodeX: xs, nodeY: ys, tris: subTris, fixed: subBCs.fixU2, prescribed: subBCs.g2)

        var mappedSubU0_1 = [Double](repeating: 0.0, count: filmNodeX.count)
        var mappedSubU0_2 = [Double](repeating: 0.0, count: filmNodeX.count)
        var mappedSubFixU1 = [Bool](repeating: false, count: filmNodeX.count)
        var mappedSubFixU2 = [Bool](repeating: false, count: filmNodeX.count)
        var mappedSubFixWz = [Bool](repeating: false, count: filmNodeX.count)
        for fNd in 0..<filmNodeX.count {
            let sNd = filmToSubNode[filmOrigParent[fNd]]
            mappedSubU0_1[fNd] = subU0_1[sNd]
            mappedSubU0_2[fNd] = subU0_2[sNd]
            mappedSubFixU1[fNd] = subBCs.fixU1[sNd]
            mappedSubFixU2[fNd] = subBCs.fixU2[sNd]
            mappedSubFixWz[fNd] = subBCs.fixWz[sNd]
        }

        let filmBdyNodes = MacroscopicQuadMesher2D.collectBoundaryNodeSet(tris: filmTris)
        let filmResolved = MacroscopicQuadMesher2D.resolveFilmMeshBCsTris(
            config: config, filmNodeX: filmNodeX, filmNodeY: filmNodeY, filmTris: filmTris, filmBdyNodes: filmBdyNodes,
            mappedSubFixU1: mappedSubFixU1, mappedSubFixU2: mappedSubFixU2, mappedSubFixWz: mappedSubFixWz,
            mappedSubU0_1: mappedSubU0_1, mappedSubU0_2: mappedSubU0_2,
            lx: safeLx, ly: safeLy, hx: hChar, hy: hChar
        )

        let filmMesh = QuadMesh2D(
            triNodeX: filmNodeX, triNodeY: filmNodeY, tris: filmTris,
            bcX: .natural, bcY: .natural, lx: safeLx, ly: safeLy, xMin: 0.0, yMin: 0.0,
            fixedU1Nodes: filmResolved.fixU1, fixedU2Nodes: filmResolved.fixU2,
            liftingU0_1: filmResolved.u0_1, liftingU0_2: filmResolved.u0_2,
            interfaceDeltaU0_1: filmResolved.deltaU0_1, interfaceDeltaU0_2: filmResolved.deltaU0_2,
            pinRigidModes: false
        )
        let subMesh = QuadMesh2D(
            triNodeX: xs, triNodeY: ys, tris: subTris,
            bcX: .natural, bcY: .natural, lx: safeLx, ly: safeLy, xMin: 0.0, yMin: 0.0,
            fixedU1Nodes: subBCs.fixU1, fixedU2Nodes: subBCs.fixU2,
            liftingU0_1: subU0_1, liftingU0_2: subU0_2,
            pinRigidModes: pinRigidModesIfUnconstrained
        )
        return MacroscopicBilayerBuildResult(
            filmMesh: filmMesh, subMesh: subMesh, filmToSubElement: filmToSubElem,
            pinnedDamageNodes: pinnedDamage, fixedWzNodes: filmResolved.fixWz,
            bcRuleMatchedCounts: subBCs.matchedCounts, filmBCRuleMatchedCounts: filmResolved.matchedCounts,
            minDetJRatio: minQ, triQuality: fStats
        )
    }
}
