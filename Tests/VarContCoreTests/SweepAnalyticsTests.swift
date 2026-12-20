import Testing
import Foundation
@testable import VarContCore

@Suite("Parameter Sweep Analytics Fitting & Heatmap Contours")
struct SweepAnalyticsTests {
    @Test("Power-law, sqrt, inverse-sqrt, and linear scaling fits recover exact parameters")
    func testScalingFits() {
        let xs = [0.25, 0.5, 1.0, 2.0, 4.0]

        // y = 2.5 * x^0.5
        let ysPow = xs.map { 2.5 * pow($0, 0.5) }
        let fitPow = SweepAnalyticsFitter.fit(kind: .powerLaw, xs: xs, ys: ysPow)!
        #expect(abs(fitPow.a - 2.5) < 1e-10)
        #expect(abs(fitPow.b - 0.5) < 1e-10)
        #expect(abs(fitPow.rSquared - 1.0) < 1e-12)

        // sqrt law
        let fitSqrt = SweepAnalyticsFitter.fit(kind: .sqrtLaw, xs: xs, ys: ysPow)!
        #expect(abs(fitSqrt.a - 2.5) < 1e-10)
        #expect(abs(fitSqrt.rSquared - 1.0) < 1e-12)

        // y = 3.0 / sqrt(x)
        let ysInv = xs.map { 3.0 / sqrt($0) }
        let fitInv = SweepAnalyticsFitter.fit(kind: .inverseSqrt, xs: xs, ys: ysInv)!
        #expect(abs(fitInv.a - 3.0) < 1e-10)
        #expect(abs(fitInv.rSquared - 1.0) < 1e-12)

        // y = -1.2 + 0.8 * x
        let ysLin = xs.map { -1.2 + 0.8 * $0 }
        let fitLin = SweepAnalyticsFitter.fit(kind: .linear, xs: xs, ys: ysLin)!
        #expect(abs(fitLin.a - (-1.2)) < 1e-10)
        #expect(abs(fitLin.b - 0.8) < 1e-10)
        #expect(abs(fitLin.rSquared - 1.0) < 1e-12)

        // Sample curve stays finite
        let samples = fitPow.sampleCurve(xMin: 0.25, xMax: 4.0, logX: true, count: 16)
        #expect(samples.count == 16)
    }

    @Test("Scaling fit invalid-input guards")
    func testFitGuards() {
        #expect(SweepAnalyticsFitter.fit(kind: .none, xs: [1, 2], ys: [1, 2]) == nil)
        #expect(SweepAnalyticsFitter.fit(kind: .linear, xs: [1], ys: [2]) == nil)
        #expect(SweepAnalyticsFitter.fit(kind: .powerLaw, xs: [-1, 0, -2], ys: [1, 2, 3]) == nil)
        #expect(SweepAnalyticsFitter.fit(kind: .powerLaw, xs: [1, 2], ys: [-1, -2]) == nil)
        #expect(SweepAnalyticsFitter.fit(kind: .inverseSqrt, xs: [0, -1], ys: [1, 2]) == nil)
        let nanFit = SweepAnalyticsFitter.fit(kind: .linear, xs: [1, .nan, 2, 3], ys: [2, 5, 4, 6])
        #expect(nanFit != nil)
        #expect(nanFit!.nUsed == 3)
        #expect(abs(nanFit!.b - 2.0) < 1e-10)
    }

    @Test("Marching-squares contour extraction on linear ramp, saddle, and NaN-masked grid")
    func testHeatmapContours() {
        // Linear ramp v(ix, iy) = ix + iy -> cell centers (x, y) satisfy (x - 0.5) + (y - 0.5) = x + y - 1 = level
        var ramp: [[Double]] = []
        for iy in 0..<4 {
            ramp.append((0..<4).map { Double($0 + iy) })
        }
        let levels = SweepHeatmapContourExtractor.autoLevels(grid: ramp, count: 3)
        #expect(levels.count == 3)
        let contours = SweepHeatmapContourExtractor.extractContours(grid: ramp, levels: [2.5])
        #expect(contours.count == 1)
        for seg in contours[0].segments {
            #expect(abs((seg.0.0 + seg.0.1 - 1.0) - 2.5) < 1e-9)
            #expect(abs((seg.1.0 + seg.1.1 - 1.0) - 2.5) < 1e-9)
        }

        // Saddle with NaN corner skips only the NaN quad cleanly
        let saddle: [[Double]] = [
            [0.0, 1.0, .nan],
            [1.0, 0.0, 1.0],
            [0.0, 1.0, 0.0]
        ]
        let sCont = SweepHeatmapContourExtractor.extractContours(grid: saddle, levels: [0.5])
        #expect(sCont.count == 1)
        #expect(sCont[0].segments.count >= 4)

        // Exact grid extremum emits no zero-length segments
        let extCont = SweepHeatmapContourExtractor.extractContours(grid: ramp, levels: [0.0, 6.0])
        #expect(extCont.isEmpty)
    }

    @Test("Scaling fit sampleCurve bounds near zero, logX fallback, and tiny-scale R²")
    func testFitSafetyRegressions() {
        let xs = [0.05, 0.1, 0.2, 0.5]
        let ysInv = xs.map { 2.0 / sqrt($0) }
        let fitInv = SweepAnalyticsFitter.fit(kind: .inverseSqrt, xs: xs, ys: ysInv)!
        // Negative padded xMin must NOT explode to 1e6 at x=1e-12
        let samples = fitInv.sampleCurve(xMin: -0.02, xMax: 0.5, logX: false, count: 32)
        #expect(!samples.isEmpty)
        #expect(samples.allSatisfy { $0.0 > 0.0 && $0.1.isFinite && $0.1 < 200.0 })

        // logX with xMin <= 0 keeps strictly positive x samples
        let logSamples = fitInv.sampleCurve(xMin: 0.0, xMax: 0.5, logX: true, count: 24)
        #expect(!logSamples.isEmpty)
        #expect(logSamples.allSatisfy { $0.0 > 0.0 && $0.1.isFinite })

        // Tiny-scale noisy data must NOT falsely return R² = 1.0
        let tinyY = [1e-16, 4e-16, 2e-16, 5e-16]
        let tinyFit = SweepAnalyticsFitter.fit(kind: .linear, xs: [1, 2, 3, 4], ys: tinyY)!
        #expect(tinyFit.rSquared < 0.9)
    }
}
