import Testing
import Foundation
@testable import VarContCore

@Suite("Crack-Network Topology & Fragmentation Analyzer (2D)")
struct CrackTopologyTests {
    private func makeStructuredMesh(nx: Int, ny: Int, lx: Double, ly: Double, bcX: EdgeBC2D, bcY: EdgeBC2D) -> QuadMesh2D {
        QuadMesh2D(nx: nx, ny: ny, lx: lx, ly: ly, bcX: bcX, bcY: bcY)
    }

    private func makeRowMajorSnapshot(
        nx: Int, ny: Int, lx: Double, ly: Double,
        periodicX: Bool, periodicY: Bool, ell: Double,
        alphaFn: (Double, Double) -> Double
    ) -> FieldSnapshot2D {
        let gnx = nx + 1
        let gny = ny + 1
        var xs = [Double](repeating: 0.0, count: gnx)
        var ys = [Double](repeating: 0.0, count: gny)
        for i in 0..<gnx { xs[i] = lx * Double(i) / Double(nx) }
        for j in 0..<gny { ys[j] = ly * Double(j) / Double(ny) }
        var alpha = [Double](repeating: 0.0, count: gnx * gny)
        for iy in 0..<gny {
            let y = periodicY && iy == ny ? 0.0 : ys[iy]
            for ix in 0..<gnx {
                let x = periodicX && ix == nx ? 0.0 : xs[ix]
                alpha[iy * gnx + ix] = alphaFn(x, y)
            }
        }
        let zeros = [Double](repeating: 0.0, count: gnx * gny)
        return FieldSnapshot2D(
            nx: nx, ny: ny, subdivisions: 1, lx: lx, ly: ly,
            xs: xs, ys: ys, w: zeros, u: zeros, gx: zeros, gy: zeros,
            gradNorm: zeros, minEllipticity: zeros,
            alpha: alpha,
            periodicX: periodicX, periodicY: periodicY, pfEll: ell
        )
    }

    @Test("Parallel vertical channel cracks: periodic vs non-periodic fragments, spacing & S2")
    func testParallelVerticalCracks() {
        let nx = 90, ny = 60, lx = 3.0, ly = 2.0
        let crackXs = [0.5, 1.5, 2.5]
        let halfW = 0.06
        let alphaFn: (Double, Double) -> Double = { x, _ in
            for cx in crackXs {
                let dx = abs(x - cx)
                let wrapDx = min(dx, lx - dx)
                if wrapDx <= halfW { return 1.0 }
            }
            return 0.0
        }

        // Periodic X: 3 cracks divide the cylinder into 3 equal channels of width 1.0
        let snapPer = makeRowMajorSnapshot(nx: nx, ny: ny, lx: lx, ly: ly, periodicX: true, periodicY: false, ell: 0.04, alphaFn: alphaFn)
        let resPer = CrackTopologyAnalyzer2D.analyze(snapshot: snapPer)!
        #expect(resPer.summary.fragmentCount == 3)
        #expect(abs(resPer.summary.meanCrackSpacing - 1.0) < 0.08)
        #expect(resPer.summary.orientationOrderS2 > 0.90)
        #expect(abs(resPer.summary.dominantAngleDeg - 90.0) < 8.0)

        // Non-periodic: 3 cracks divide rectangle into 4 strips
        let snapNonPer = makeRowMajorSnapshot(nx: nx, ny: ny, lx: lx, ly: ly, periodicX: false, periodicY: false, ell: 0.04, alphaFn: alphaFn)
        let resNonPer = CrackTopologyAnalyzer2D.analyze(snapshot: snapNonPer)!
        #expect(resNonPer.summary.fragmentCount == 4)
        #expect(abs(resNonPer.summary.meanCrackSpacing - 1.0) < 0.08)
        #expect(resNonPer.summary.orientationOrderS2 > 0.90)
    }

    @Test("QuadMesh2D vs FieldSnapshot2D parity (column-major vs row-major orientation)")
    func testQuadMeshVsSnapshotParity() {
        let nx = 36, ny = 36, lx = 1.0, ly = 1.0
        let mesh = makeStructuredMesh(nx: nx, ny: ny, lx: lx, ly: ly, bcX: .natural, bcY: .natural)
        // Asymmetric crack: horizontal bar at y = 0.25 from x = 0.0 to 1.0 (should NOT transpose under column-major vs row-major!)
        var alphaNodes = [Double](repeating: 0.0, count: mesh.nNodes)
        for nd in 0..<mesh.nNodes {
            let y = mesh.nodeY[nd]
            if abs(y - 0.25) < 0.04 { alphaNodes[nd] = 1.0 }
        }
        let resMesh = CrackTopologyAnalyzer2D.analyze(mesh: mesh, alphaAtNodes: alphaNodes, ell: 0.03)
        let snap = makeRowMajorSnapshot(nx: nx, ny: ny, lx: lx, ly: ly, periodicX: false, periodicY: false, ell: 0.03) { _, y in
            abs(y - 0.25) < 0.04 ? 1.0 : 0.0
        }
        let resSnap = CrackTopologyAnalyzer2D.analyze(snapshot: snap)!

        #expect(resMesh.summary.fragmentCount == 2)
        #expect(resSnap.summary.fragmentCount == 2)
        // Horizontal crack -> dominant angle near 0° (or 180°)
        let angMesh = min(resMesh.summary.dominantAngleDeg, 180.0 - resMesh.summary.dominantAngleDeg)
        let angSnap = min(resSnap.summary.dominantAngleDeg, 180.0 - resSnap.summary.dominantAngleDeg)
        #expect(angMesh < 10.0)
        #expect(angSnap < 10.0)
        #expect(abs(resMesh.summary.largestFragmentFraction - resSnap.summary.largestFragmentFraction) < 0.02)
    }

    @Test("Synthetic T-junction and Y-junction classification")
    func testTJunctionAndYJunction() {
        let n = 80, L = 2.0
        // T-junction: horizontal bar across y=1.0, vertical stem from y=1.0 to y=1.9
        let snapT = makeRowMajorSnapshot(nx: n, ny: n, lx: L, ly: L, periodicX: false, periodicY: false, ell: 0.03) { x, y in
            let horiz = (abs(y - 1.0) <= 0.05 && x >= 0.2 && x <= 1.8)
            let stem = (abs(x - 1.0) <= 0.05 && y >= 1.0 && y <= 1.85)
            return (horiz || stem) ? 1.0 : 0.0
        }
        let resT = CrackTopologyAnalyzer2D.analyze(snapshot: snapT)!
        #expect(resT.summary.tJunctionCount >= 1)
        #expect(resT.summary.freeTipCount >= 3)

        // Y-junction: 3 rays at 90°, 210°, 330° from center (1.0, 1.0)
        let dirs: [(Double, Double)] = [
            (0.0, 1.0),
            (cos(210.0 * .pi / 180.0), sin(210.0 * .pi / 180.0)),
            (cos(330.0 * .pi / 180.0), sin(330.0 * .pi / 180.0))
        ]
        let snapY = makeRowMajorSnapshot(nx: n, ny: n, lx: L, ly: L, periodicX: false, periodicY: false, ell: 0.03) { x, y in
            let vx = x - 1.0, vy = y - 1.0
            for (dx, dy) in dirs {
                let proj = vx * dx + vy * dy
                if proj >= -0.02 && proj <= 0.78 {
                    let perp = abs(vx * (-dy) + vy * dx)
                    if perp <= 0.05 { return 1.0 }
                }
            }
            return 0.0
        }
        let resY = CrackTopologyAnalyzer2D.analyze(snapshot: snapY)!
        #expect(resY.summary.yJunctionCount >= 1)
        #expect(resY.summary.freeTipCount >= 3)
    }

    @Test("Carved circular disk (unstructured Q1) bisected by diametral crack")
    func testUnstructuredCircularDisk() {
        var geo = MacroscopicGeometryConfig2D()
        geo.enabled = true
        geo.shape = .disk
        geo.diskRadius = 0.45
        let built = MacroscopicQuadMesher2D.buildSingleLayer(
            config: geo,
            nx: 44, ny: 44, lx: 1.0, ly: 1.0,
            pinRigidModesIfUnconstrained: false
        )
        let mesh = built.mesh
        #expect(!mesh.isStructured)
        var alpha = [Double](repeating: 0.0, count: mesh.nNodes)
        for nd in 0..<mesh.nNodes {
            if abs(mesh.nodeY[nd] - 0.5) < 0.03 {
                alpha[nd] = 1.0
            }
        }
        let res = CrackTopologyAnalyzer2D.analyze(mesh: mesh, alphaAtNodes: alpha, ell: 0.03)
        #expect(res.summary.fragmentCount == 2)
        let a0 = res.fragments[0].area
        let a1 = res.fragments[1].area
        let halfSum = 0.5 * (a0 + a1)
        #expect(abs(a0 - halfSum) / halfSum < 0.06)
        #expect(abs(a1 - halfSum) / halfSum < 0.06)
    }

    @Test("Closed square mudcrack loop yields interior island, loopCount >= 1, and circularity near π/4")
    func testClosedLoopInteriorIsland() {
        let n = 80, L = 2.0
        let snap = makeRowMajorSnapshot(nx: n, ny: n, lx: L, ly: L, periodicX: false, periodicY: false, ell: 0.03) { x, y in
            let onLeft = abs(x - 0.5) <= 0.05 && y >= 0.45 && y <= 1.55
            let onRight = abs(x - 1.5) <= 0.05 && y >= 0.45 && y <= 1.55
            let onBot = abs(y - 0.5) <= 0.05 && x >= 0.45 && x <= 1.55
            let onTop = abs(y - 1.5) <= 0.05 && x >= 0.45 && x <= 1.55
            return (onLeft || onRight || onBot || onTop) ? 1.0 : 0.0
        }
        let res = CrackTopologyAnalyzer2D.analyze(snapshot: snap)!
        #expect(res.summary.interiorFragmentCount == 1)
        #expect(res.summary.loopCount >= 1)
        if let inner = res.fragments.first(where: { !$0.touchesDomainBoundary }) {
            #expect(inner.circularity > 0.65 && inner.circularity < 0.88)
        } else {
            Issue.record("Expected an interior fragment")
        }
    }

    @Test("SweepRunSummary backward-compatible JSON decode without topology keys + CSV/JSON export")
    func testSweepSummaryLegacyDecodeAndExport() throws {
        let legacyJSON = """
        {"peakForce":1.5,"muAtPeakForce":0.8,"branchCount":1,"foldCount":0,"maxwellCount":0,"secondaryBifCount":0,"pointCount":20,"elapsedSeconds":0.42}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SweepRunSummary.self, from: legacyJSON)
        #expect(decoded.peakForce == 1.5)
        #expect(decoded.finalFragmentCount == 0)
        #expect(decoded.meanCrackSpacing.isNaN)
        #expect(decoded.meanFragmentArea.isNaN)
        #expect(decoded.crackOrientationOrder.isNaN)

        let snap = makeRowMajorSnapshot(nx: 24, ny: 24, lx: 1.0, ly: 1.0, periodicX: false, periodicY: false, ell: 0.05) { x, _ in
            abs(x - 0.5) < 0.06 ? 1.0 : 0.0
        }
        let res = CrackTopologyAnalyzer2D.analyze(snapshot: snap)!
        let csv = CrackTopologyAnalyzer2D.formatFragmentsCSV(res)
        #expect(csv.hasPrefix("fragment_id,area,perimeter"))
        let jsonData = try CrackTopologyAnalyzer2D.encodeJSON(res)
        #expect(!jsonData.isEmpty)
    }

    @Test("Oblique 22.5° crack: RDP smoothing yields accurate angle, S2, rose peak & arc length")
    func testObliqueCrackOrientation() {
        let n = 100, L = 2.0
        let theta = 22.5 * .pi / 180.0
        let dx = cos(theta), dy = sin(theta)
        let cx = 1.0, cy = 1.0
        let halfLen = 0.72
        let snap = makeRowMajorSnapshot(nx: n, ny: n, lx: L, ly: L, periodicX: false, periodicY: false, ell: 0.025) { x, y in
            let vx = x - cx, vy = y - cy
            let proj = vx * dx + vy * dy
            let perp = abs(vx * (-dy) + vy * dx)
            return (abs(proj) <= halfLen && perp <= 0.04) ? 1.0 : 0.0
        }
        let res = CrackTopologyAnalyzer2D.analyze(snapshot: snap)!
        #expect(abs(res.summary.dominantAngleDeg - 22.5) < 4.5)
        #expect(res.summary.orientationOrderS2 > 0.94)
        // [20°, 30°) is bin 2 for 18 bins
        #expect(res.orientationHistogram[2] > 0.5)
        let trueLen = 2.0 * halfLen
        // Allow ~10% for Zhang–Suen thinning shortening each open crack end by ~half the crack band width (~0.04).
        #expect(abs(res.summary.skeletonLength - trueLen) / trueLen < 0.10)
    }

    @Test("All-intact, all-cracked periodic, NaN alpha, and narrow strip aspectRatio regressions")
    func testEdgeCasesAndAspectRatio() {
        let n = 24, L = 1.0
        // All-intact (α = 0)
        let intact = makeRowMajorSnapshot(nx: n, ny: n, lx: L, ly: L, periodicX: false, periodicY: false, ell: 0.05) { _, _ in 0.0 }
        let resIntact = CrackTopologyAnalyzer2D.analyze(snapshot: intact)!
        #expect(resIntact.summary.fragmentCount == 1)
        #expect(resIntact.summary.skeletonLength == 0.0)
        #expect(resIntact.summary.meanCrackSpacing.isNaN)

        // All-cracked doubly-periodic (α = 1): must report 0 fragments and NaN spacing (NOT lx)
        let cracked = makeRowMajorSnapshot(nx: n, ny: n, lx: L, ly: L, periodicX: true, periodicY: true, ell: 0.05) { _, _ in 1.0 }
        let resCracked = CrackTopologyAnalyzer2D.analyze(snapshot: cracked)!
        #expect(resCracked.summary.fragmentCount == 0)
        #expect(resCracked.summary.meanCrackSpacing.isNaN)

        // NaN alpha handled safely
        var nanSnap = intact
        var badAlpha = nanSnap.alpha!
        badAlpha[0] = .nan
        nanSnap = FieldSnapshot2D(
            nx: n, ny: n, subdivisions: 1, lx: L, ly: L,
            xs: nanSnap.xs, ys: nanSnap.ys, w: nanSnap.w, u: nanSnap.u,
            gx: nanSnap.gx, gy: nanSnap.gy, gradNorm: nanSnap.gradNorm, minEllipticity: nanSnap.minEllipticity,
            alpha: badAlpha, periodicX: false, periodicY: false, pfEll: 0.05
        )
        let resNaN = CrackTopologyAnalyzer2D.analyze(snapshot: nanSnap)!
        #expect(resNaN.summary.fragmentCount == 1)

        // Narrow 10×1 intact strip: aspect ratio must reflect elongation (> 6.0), not collapse to 1.0
        let stripMesh = makeStructuredMesh(nx: 10, ny: 3, lx: 10.0, ly: 3.0, bcX: .natural, bcY: .natural)
        var stripAlpha = [Double](repeating: 1.0, count: stripMesh.nNodes)
        for nd in 0..<stripMesh.nNodes {
            let y = stripMesh.nodeY[nd]
            if y < 0.1 || (y > 0.9 && y < 1.1) { stripAlpha[nd] = 0.0 }
        }
        let resStrip = CrackTopologyAnalyzer2D.analyze(mesh: stripMesh, alphaAtNodes: stripAlpha, ell: 0.5)
        #expect(resStrip.summary.fragmentCount == 1)
        #expect(resStrip.fragments[0].aspectRatio > 6.0)
    }

    @Test("Jittered doubly-periodic mesh rasterizes seam without punching domain holes")
    func testJitteredPeriodicSeamRaster() {
        let mesh = QuadMesh2D(nx: 32, ny: 24, lx: 2.0, ly: 1.5, bcX: .periodic, bcY: .periodic, meshJitter: 0.15, meshJitterSeed: 42)
        var alpha = [Double](repeating: 0.0, count: mesh.nNodes)
        for nd in 0..<mesh.nNodes {
            let dx = min(abs(mesh.nodeX[nd] - 0.0), abs(mesh.nodeX[nd] - 2.0))
            if dx < 0.08 { alpha[nd] = 1.0 }
        }
        let res = CrackTopologyAnalyzer2D.analyze(mesh: mesh, alphaAtNodes: alpha, ell: 0.04)
        #expect(res.summary.fragmentCount == 1)
        #expect(res.summary.interiorFragmentCount == 1)
        #expect(res.summary.boundaryTipCount == 0)
    }

    @Test("Crack spacing never bridges across a circular cutout hole")
    func testSpacingDoesNotBridgeHole() {
        var geo = MacroscopicGeometryConfig2D()
        geo.enabled = true
        geo.shape = .rectangle
        geo.cutouts = [GeometryCutout2D(kind: .circle, cx: 0.5, cy: 0.5, rx: 0.16, ry: 0.16)]
        let built = MacroscopicQuadMesher2D.buildSingleLayer(
            config: geo,
            nx: 56, ny: 40, lx: 1.0, ly: 1.0,
            pinRigidModesIfUnconstrained: false
        )
        let mesh = built.mesh
        // Two cracks on far left (x=0.15) and far right (x=0.85) separated by the central hole (diameter=0.32).
        // Along rows crossing the hole, domainMask splits into two runs each containing only 1 crack -> no gap across hole!
        var alpha = [Double](repeating: 0.0, count: mesh.nNodes)
        for nd in 0..<mesh.nNodes {
            let x = mesh.nodeX[nd], y = mesh.nodeY[nd]
            if (abs(x - 0.15) < 0.025 || abs(x - 0.85) < 0.025) && (y > 0.38 && y < 0.62) {
                alpha[nd] = 1.0
            }
        }
        let res = CrackTopologyAnalyzer2D.analyze(mesh: mesh, alphaAtNodes: alpha, ell: 0.02)
        #expect(res.summary.spacingX.isNaN)
    }
}
