import Foundation

// MARK: - Analytical Scaling-Law Fits

public enum SweepFitModelKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case none = "Off"
    case powerLaw = "Power (A·xᵖ)"
    case sqrtLaw = "Sqrt (A·√x)"
    case inverseSqrt = "Inv Sqrt (A/√x)"
    case linear = "Linear (a + b·x)"

    public var id: String { rawValue }
}

public struct SweepCurveFitResult: Sendable, Equatable {
    public let kind: SweepFitModelKind
    /// Leading coefficient (`A` for power/sqrt/invSqrt; intercept `a` for linear).
    public let a: Double
    /// Exponent `p` for power law, `0.5`/`-0.5` for sqrt/invSqrt, or slope `b` for linear.
    public let b: Double
    /// Coefficient of determination `R²` evaluated in original `(x, y)` coordinates.
    public let rSquared: Double
    public let rmse: Double
    public let nUsed: Int
    public let formulaLabel: String

    public init(
        kind: SweepFitModelKind,
        a: Double,
        b: Double,
        rSquared: Double,
        rmse: Double,
        nUsed: Int,
        formulaLabel: String
    ) {
        self.kind = kind
        self.a = a
        self.b = b
        self.rSquared = rSquared
        self.rmse = rmse
        self.nUsed = nUsed
        self.formulaLabel = formulaLabel
    }

    public func evaluate(at x: Double) -> Double {
        guard x.isFinite else { return .nan }
        switch kind {
        case .none:
            return .nan
        case .powerLaw:
            guard x > 0.0 else { return .nan }
            return a * pow(x, b)
        case .sqrtLaw:
            guard x >= 0.0 else { return .nan }
            return a * sqrt(x)
        case .inverseSqrt:
            guard x > 0.0 else { return .nan }
            return a / sqrt(x)
        case .linear:
            return a + b * x
        }
    }

    public func sampleCurve(xMin: Double, xMax: Double, logX: Bool, count: Int = 80) -> [(Double, Double)] {
        guard kind != .none, xMin.isFinite, xMax.isFinite, xMax > xMin else { return [] }
        let n = max(8, count)
        var out: [(Double, Double)] = []
        out.reserveCapacity(n)
        if logX {
            guard xMax > 0.0 else { return [] }
            let safeLo = max(xMin, xMax * 1e-6, 1e-12)
            guard xMax > safeLo else { return [] }
            let lo = log10(safeLo)
            let hi = log10(xMax)
            for i in 0..<n {
                let t = Double(i) / Double(n - 1)
                let x = pow(10.0, lo + t * (hi - lo))
                let y = evaluate(at: x)
                if y.isFinite { out.append((x, y)) }
            }
        } else {
            let safeLo: Double
            if kind == .powerLaw || kind == .inverseSqrt {
                guard xMax > 0.0 else { return [] }
                safeLo = max(xMin, xMax * 1e-3)
            } else if kind == .sqrtLaw {
                safeLo = max(xMin, 0.0)
            } else {
                safeLo = xMin
            }
            guard xMax > safeLo else { return [] }
            for i in 0..<n {
                let t = Double(i) / Double(n - 1)
                let x = safeLo + t * (xMax - safeLo)
                let y = evaluate(at: x)
                if y.isFinite { out.append((x, y)) }
            }
        }
        return out
    }
}

public enum SweepAnalyticsFitter {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    private static func fmt(_ v: Double, digits: Int = 4) -> String {
        guard v.isFinite else { return "NaN" }
        return String(format: "%.\(digits)g", locale: posixLocale, v)
    }

    public static func fit(kind: SweepFitModelKind, xs: [Double], ys: [Double]) -> SweepCurveFitResult? {
        guard kind != .none, xs.count == ys.count else { return nil }
        var fx: [Double] = []
        var fy: [Double] = []
        fx.reserveCapacity(xs.count)
        fy.reserveCapacity(ys.count)
        for i in 0..<xs.count {
            let x = xs[i], y = ys[i]
            guard x.isFinite && y.isFinite else { continue }
            switch kind {
            case .powerLaw:
                if x > 0.0 && y > 0.0 { fx.append(x); fy.append(y) }
            case .inverseSqrt:
                if x > 0.0 { fx.append(x); fy.append(y) }
            case .sqrtLaw:
                if x >= 0.0 { fx.append(x); fy.append(y) }
            case .linear:
                fx.append(x); fy.append(y)
            case .none:
                break
            }
        }
        let n = fx.count
        guard n >= 2 else { return nil }

        let a: Double
        let b: Double
        let label: String
        switch kind {
        case .none:
            return nil
        case .powerLaw:
            let lx = fx.map { log($0) }
            let ly = fy.map { log($0) }
            guard let (intercept, slope) = olsLinear(lx, ly) else { return nil }
            a = exp(intercept)
            b = slope
            guard a.isFinite && b.isFinite else { return nil }
            label = "y = \(fmt(a, digits: 3))·x^\(fmt(b, digits: 3))"
        case .sqrtLaw:
            var num = 0.0, den = 0.0
            for i in 0..<n {
                num += fy[i] * sqrt(fx[i])
                den += fx[i]
            }
            guard den > 1e-30 else { return nil }
            a = num / den
            b = 0.5
            guard a.isFinite else { return nil }
            label = "y = \(fmt(a, digits: 3))·√x"
        case .inverseSqrt:
            var num = 0.0, den = 0.0
            for i in 0..<n {
                let s = 1.0 / sqrt(fx[i])
                num += fy[i] * s
                den += s * s
            }
            guard den > 1e-30 else { return nil }
            a = num / den
            b = -0.5
            guard a.isFinite else { return nil }
            label = "y = \(fmt(a, digits: 3))/√x"
        case .linear:
            guard let (intercept, slope) = olsLinear(fx, fy) else { return nil }
            a = intercept
            b = slope
            guard a.isFinite && b.isFinite else { return nil }
            let sign = b >= 0.0 ? "+" : "−"
            label = "y = \(fmt(a, digits: 3)) \(sign) \(fmt(abs(b), digits: 3))·x"
        }

        // Evaluate R² and RMSE in original (x, y) coordinates.
        let meanY = fy.reduce(0.0, +) / Double(n)
        var ssRes = 0.0
        var ssTot = 0.0
        for i in 0..<n {
            let pred: Double
            switch kind {
            case .none: return nil
            case .powerLaw: pred = a * pow(fx[i], b)
            case .sqrtLaw: pred = a * sqrt(fx[i])
            case .inverseSqrt: pred = a / sqrt(fx[i])
            case .linear: pred = a + b * fx[i]
            }
            guard pred.isFinite else { return nil }
            let err = fy[i] - pred
            ssRes += err * err
            let dev = fy[i] - meanY
            ssTot += dev * dev
        }
        let rmse = sqrt(ssRes / Double(n))
        let ssScale = max(1e-300, meanY * meanY * Double(n))
        let r2 = ssTot > 1e-30 * ssScale ? (1.0 - ssRes / ssTot) : (ssRes <= 1e-30 * ssScale ? 1.0 : 0.0)
        guard rmse.isFinite && r2.isFinite else { return nil }
        return SweepCurveFitResult(
            kind: kind,
            a: a,
            b: b,
            rSquared: r2,
            rmse: rmse,
            nUsed: n,
            formulaLabel: label
        )
    }

    private static func olsLinear(_ xs: [Double], _ ys: [Double]) -> (intercept: Double, slope: Double)? {
        let n = xs.count
        guard n >= 2 else { return nil }
        let mx = xs.reduce(0.0, +) / Double(n)
        let my = ys.reduce(0.0, +) / Double(n)
        var sxx = 0.0, sxy = 0.0
        for i in 0..<n {
            let dx = xs[i] - mx
            sxx += dx * dx
            sxy += dx * (ys[i] - my)
        }
        guard sxx > 1e-30 else { return nil }
        let slope = sxy / sxx
        let intercept = my - slope * mx
        return (intercept, slope)
    }
}

// MARK: - 2D Heatmap Marching-Squares Contours

public enum SweepHeatmapContourMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case off = "Off"
    case auto = "Auto"
    case threshold = "Threshold"

    public var id: String { rawValue }
}

public struct SweepContourLevel: Sendable, Equatable {
    public let value: Double
    /// Line segments in grid-cell coordinates `[0.5, nx - 0.5] × [0.5, ny - 0.5]` (matching cell centers `(ix + 0.5, iy + 0.5)`).
    public let segments: [((Double, Double), (Double, Double))]

    public init(value: Double, segments: [((Double, Double), (Double, Double))]) {
        self.value = value
        self.segments = segments
    }

    public static func == (lhs: SweepContourLevel, rhs: SweepContourLevel) -> Bool {
        guard lhs.value == rhs.value, lhs.segments.count == rhs.segments.count else { return false }
        for i in 0..<lhs.segments.count {
            let a = lhs.segments[i], b = rhs.segments[i]
            if a.0 != b.0 || a.1 != b.1 { return false }
        }
        return true
    }
}

public enum SweepHeatmapContourExtractor {
    /// Generates evenly spaced interior iso-levels strictly inside the finite `[min, max]` range of `grid`.
    public static func autoLevels(grid: [[Double]], count: Int = 5) -> [Double] {
        var lo = Double.infinity
        var hi = -Double.infinity
        for row in grid {
            for v in row where v.isFinite {
                if v < lo { lo = v }
                if v > hi { hi = v }
            }
        }
        guard lo.isFinite, hi.isFinite, hi > lo else { return [] }
        let n = max(1, count)
        var out: [Double] = []
        out.reserveCapacity(n)
        for i in 1...n {
            out.append(lo + (hi - lo) * Double(i) / Double(n + 1))
        }
        return out
    }

    /// Extracts marching-squares contour segments over `grid[iy][ix]` cell centers `(ix + 0.5, iy + 0.5)`.
    /// Quads with any non-finite corner are skipped cleanly.
    public static func extractContours(grid: [[Double]], levels: [Double]) -> [SweepContourLevel] {
        let ny = grid.count
        guard ny >= 2, let nx = grid.first?.count, nx >= 2, !levels.isEmpty else { return [] }

        var results: [SweepContourLevel] = []
        results.reserveCapacity(levels.count)

        @inline(__always)
        func interp(_ x1: Double, _ y1: Double, _ v1: Double, _ x2: Double, _ y2: Double, _ v2: Double, _ lvl: Double) -> (Double, Double) {
            let dv = v2 - v1
            let t = abs(dv) > 1e-30 ? min(1.0, max(0.0, (lvl - v1) / dv)) : 0.5
            return (x1 + t * (x2 - x1), y1 + t * (y2 - y1))
        }

        for lvl in levels where lvl.isFinite {
            var segs: [((Double, Double), (Double, Double))] = []
            for iy in 0..<(ny - 1) {
                let row0 = grid[iy]
                let row1 = grid[iy + 1]
                guard row0.count == nx, row1.count == nx else { continue }
                let y0 = Double(iy) + 0.5
                let y1 = Double(iy + 1) + 0.5
                for ix in 0..<(nx - 1) {
                    let v0 = row0[ix]       // bottom-left
                    let v1 = row0[ix + 1]   // bottom-right
                    let v2 = row1[ix + 1]   // top-right
                    let v3 = row1[ix]       // top-left
                    guard v0.isFinite && v1.isFinite && v2.isFinite && v3.isFinite else { continue }

                    var mask = 0
                    if v0 >= lvl { mask |= 1 }
                    if v1 >= lvl { mask |= 2 }
                    if v2 >= lvl { mask |= 4 }
                    if v3 >= lvl { mask |= 8 }
                    if mask == 0 || mask == 15 { continue }

                    let x0 = Double(ix) + 0.5
                    let x1 = Double(ix + 1) + 0.5
                    // Edge points: bottom (0-1), right (1-2), top (3-2), left (0-3)
                    let pB = interp(x0, y0, v0, x1, y0, v1, lvl)
                    let pR = interp(x1, y0, v1, x1, y1, v2, lvl)
                    let pT = interp(x0, y1, v3, x1, y1, v2, lvl)
                    let pL = interp(x0, y0, v0, x0, y1, v3, lvl)

                    switch mask {
                    case 1, 14: segs.append((pL, pB))
                    case 2, 13: segs.append((pB, pR))
                    case 3, 12: segs.append((pL, pR))
                    case 4, 11: segs.append((pR, pT))
                    case 5:
                        let center = 0.25 * (v0 + v1 + v2 + v3)
                        if center >= lvl {
                            segs.append((pL, pT))
                            segs.append((pB, pR))
                        } else {
                            segs.append((pL, pB))
                            segs.append((pR, pT))
                        }
                    case 6, 9: segs.append((pB, pT))
                    case 7, 8: segs.append((pL, pT))
                    case 10:
                        let center = 0.25 * (v0 + v1 + v2 + v3)
                        if center >= lvl {
                            segs.append((pL, pB))
                            segs.append((pR, pT))
                        } else {
                            segs.append((pL, pT))
                            segs.append((pB, pR))
                        }
                    default:
                        break
                    }
                }
            }
            let filtered = segs.filter { hypot($0.1.0 - $0.0.0, $0.1.1 - $0.0.1) > 1e-12 }
            if !filtered.isEmpty {
                results.append(SweepContourLevel(value: lvl, segments: filtered))
            }
        }
        return results
    }
}
