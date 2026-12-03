import Foundation

/// Protocol for a smooth 1D nonlinear energy density W(x) with exact 0th, 1st, and 2nd derivatives.
public protocol PotentialFunction: Sendable {
    var name: String { get }
    /// Lower admissibility bound (e.g. 0 for Eulerian eta > 0, -infinity for Lagrangian strain).
    var lowerDomainBound: Double { get }
    /// Optional spinodal interval (sMinus, sPlus) where W'' < 0, if known analytically or numerically.
    var spinodalInterval: (Double, Double)? { get }
    /// Evaluate (W(x), W'(x), W''(x)) at scalar x.
    func evaluate(_ x: Double) -> (v: Double, d1: Double, d2: Double)
}

/// Salman & Truskinovsky (JMPS 154, 2021) softening potential:
///   f(eps) = eps^2 / (2 + eps^2)
public struct ST21Potential: PotentialFunction {
    public let name = "ST21 Softening: e^2 / (2 + e^2)"
    public let lowerDomainBound = -Double.infinity
    public let spinodalInterval: (Double, Double)? = (sqrt(2.0 / 3.0), Double.infinity)

    public init() {}

    @inlinable
    public func evaluate(_ e: Double) -> (v: Double, d1: Double, d2: Double) {
        let e2 = e * e
        let d = 2.0 + e2
        let d2 = d * d
        return (
            v: e2 / d,
            d1: 4.0 * e / d2,
            d2: 4.0 * (2.0 - 3.0 * e2) / (d2 * d)
        )
    }
}

/// Eulerian shifted ST21 potential: W(eta) = f(eta - 1) = (eta - 1)^2 / (2 + (eta - 1)^2).
public struct ST21EulerianPotential: PotentialFunction {
    public let name = "ST21 Eulerian: (eta - 1)^2 / (2 + (eta - 1)^2)"
    public let lowerDomainBound = 0.0
    public let spinodalInterval: (Double, Double)? = (1.0 + sqrt(2.0 / 3.0), Double.infinity)

    public init() {}

    @inlinable
    public func evaluate(_ eta: Double) -> (v: Double, d1: Double, d2: Double) {
        let e = eta - 1.0
        let e2 = e * e
        let d = 2.0 + e2
        let d2 = d * d
        return (
            v: e2 / d,
            d1: 4.0 * e / d2,
            d2: 4.0 * (2.0 - 3.0 * e2) / (d2 * d)
        )
    }
}

/// Smooth 2-well Eulerian potential: W_u(eta) = (1 - 1/eta)^2 * (eta - a)^2.
public struct Smooth2WellPotential: PotentialFunction {
    public let a: Double
    public var name: String { "Smooth 2-Well: (1 - 1/eta)^2 * (eta - \(a))^2" }
    public let lowerDomainBound = 0.0
    public let spinodalInterval: (Double, Double)?

    public init(a: Double = 5.0) {
        self.a = a
        // Locate spinodal numerically once
        self.spinodalInterval = Self.findSpinodal(a: a)
    }

    @inlinable
    public func evaluate(_ eta: Double) -> (v: Double, d1: Double, d2: Double) {
        guard eta > 0.0 else { return (.nan, .nan, .nan) }
        let inv = 1.0 / eta
        let inv2 = inv * inv
        let g = eta - a - 1.0 + a * inv
        let dg = 1.0 - a * inv2
        let ddg = 2.0 * a * inv2 * inv
        return (
            v: g * g,
            d1: 2.0 * g * dg,
            d2: 2.0 * (dg * dg + g * ddg)
        )
    }

    private static func findSpinodal(a: Double) -> (Double, Double)? {
        guard a > 0.0, abs(a - 1.0) > 1e-3 else { return nil }
        let nGrid = 4000
        let xMin = min(1.0, a) + 1e-4
        let xMax = max(1.0, a)
        guard xMax > xMin else { return nil }
        let dx = (xMax - xMin) / Double(nGrid)
        func d2(_ eta: Double) -> Double {
            let inv = 1.0 / eta
            let inv2 = inv * inv
            let g = eta - a - 1.0 + a * inv
            let dg = 1.0 - a * inv2
            let ddg = 2.0 * a * inv2 * inv
            return 2.0 * (dg * dg + g * ddg)
        }
        var roots: [Double] = []
        var prevX = xMin
        var prevV = d2(prevX)
        for i in 1...nGrid {
            let x = xMin + Double(i) * dx
            let v = d2(x)
            if prevV * v < 0.0, let r = AccelerateLA.brentq(d2, a: prevX, b: x, xtol: 1e-13) {
                roots.append(r)
            }
            prevX = x
            prevV = v
        }
        guard roots.count >= 2 else { return nil }
        return (roots[0], roots[1])
    }
}

/// Smooth Buried ATW potential from grad-model-brief-v4.pdf Eq. (30) (exact match to Python reference).
/// Uses 40-point Golub-Welsch Gauss-Legendre integration for the C^2 quintic blend and exact Brent
/// common-tangent reduction when `reduced == true`.
public struct BuriedATWPotential: PotentialFunction {
    public struct Metadata: Sendable, Equatable {
        public let eScale: Double
        public let rRatio: Double
        public let etaMinus: Double
        public let etaPlus: Double
        public let tauM: Double
        public let sigM: Double
        public let sMinus: Double
        public let sPlus: Double
        public let shMinus: Double
        public let shPlus: Double
        public let reduced: Bool
    }

    public let reduced: Bool
    public let meta: Metadata
    public var name: String {
        reduced ? "Buried ATW (Reduced Variables)" : "Buried ATW (Original Variables)"
    }
    public let lowerDomainBound = 0.0
    public var spinodalInterval: (Double, Double)? {
        reduced ? (meta.shMinus, meta.shPlus) : (meta.sMinus, meta.sPlus)
    }

    private let k1 = 0.8
    private let c0 = 0.45
    private let a2 = 3.2
    private let b2 = 0.7
    private let qb = 3.7
    private let lb = 2.7
    private let cPar: Double
    private let glx40: [Double]
    private let glw40: [Double]

    private static let cachedGL40: (nodes: [Double], weights: [Double]) = AccelerateLA.gaussLegendre(order: 40)

    public init(reduced: Bool = true) {
        self.reduced = reduced
        let (glx, glw) = Self.cachedGL40
        self.glx40 = glx
        self.glw40 = glw

        let k1 = 0.8, c0 = 0.45, a2 = 3.2, b2 = 0.7, qb = 3.7, lb = 2.7

        func w1(_ e: Double) -> Double { k1 * (e - 1.0) * (e - 1.0) + c0 * (e - 2.0 + 1.0 / e) }
        func w1d(_ e: Double) -> Double { 2.0 * k1 * (e - 1.0) + c0 * (1.0 - 1.0 / (e * e)) }
        func w1dd(_ e: Double) -> Double { 2.0 * k1 + 2.0 * c0 / (e * e * e) }
        func blendS(_ e: Double) -> (Double, Double) {
            let t = min(1.0, max(0.0, (e - 1.0) / lb))
            let s = t * t * t * (10.0 - 15.0 * t + 6.0 * t * t)
            let s1 = (e > 1.0 && e < qb) ? (30.0 * t * t * (1.0 - t) * (1.0 - t) / lb) : 0.0
            return (s, s1)
        }
        func rb(_ e: Double) -> Double { b2 * (e - a2) - w1d(e) }
        func blendInt(_ e: Double) -> Double {
            let b = min(qb, max(1.0, e))
            let half = 0.5 * (b - 1.0)
            let mid = 0.5 * (b + 1.0)
            var sum = 0.0
            for q in 0..<40 {
                let x = half * glx[q] + mid
                sum += glw[q] * blendS(x).0 * rb(x)
            }
            return half * sum
        }

        let cParLocal = w1(qb) + blendInt(qb) - 0.5 * b2 * (qb - a2) * (qb - a2)
        self.cPar = cParLocal

        func wOrig(_ e: Double) -> Double {
            if e <= 1.0 { return w1(e) }
            if e >= qb { return 0.5 * b2 * (e - a2) * (e - a2) + cParLocal }
            return w1(e) + blendInt(e)
        }
        func dWOrig(_ e: Double) -> Double {
            w1d(e) + blendS(e).0 * rb(e)
        }
        func ddWOrig(_ e: Double) -> Double {
            let (s, s1) = blendS(e)
            let wdd = w1dd(e)
            return wdd + s1 * rb(e) + s * (b2 - wdd)
        }

        // Exact spinodal roots
        let nScan = 20000
        let gStart = 1.0 + 1e-5
        let gEnd = qb - 1e-5
        let dg = (gEnd - gStart) / Double(nScan - 1)
        var flips: [Double] = []
        var prevX = gStart
        var prevV = ddWOrig(prevX)
        for i in 1..<nScan {
            let x = gStart + Double(i) * dg
            let v = ddWOrig(x)
            if prevV * v < 0.0, let r = AccelerateLA.brentq(ddWOrig, a: prevX, b: x, xtol: 1e-14) {
                flips.append(r)
            }
            prevX = x
            prevV = v
        }
        let sMinus = flips[0]
        let sPlus = flips[1]

        // Exact Maxwell common tangent
        func tres(_ em: Double) -> Double {
            let tau = dWOrig(em)
            let ep = a2 + tau / b2
            return wOrig(ep) - wOrig(em) - tau * (ep - em)
        }
        let etaMinus = AccelerateLA.brentq(tres, a: 1.0 + 1e-8, b: sMinus, xtol: 1e-14)!
        let tauM = dWOrig(etaMinus)
        let etaPlus = a2 + tauM / b2
        let sigM = wOrig(etaMinus) - tauM * etaMinus
        let eScale = etaMinus
        let rRatio = etaPlus / etaMinus

        self.meta = Metadata(
            eScale: eScale,
            rRatio: rRatio,
            etaMinus: etaMinus,
            etaPlus: etaPlus,
            tauM: tauM,
            sigM: sigM,
            sMinus: sMinus,
            sPlus: sPlus,
            shMinus: sMinus / eScale,
            shPlus: sPlus / eScale,
            reduced: reduced
        )
    }

    private func evaluateOrig(_ e: Double) -> (v: Double, d1: Double, d2: Double) {
        guard e > 0.0 else { return (.nan, .nan, .nan) }
        let inv = 1.0 / e
        let inv2 = inv * inv
        let w1 = k1 * (e - 1.0) * (e - 1.0) + c0 * (e - 2.0 + inv)
        let w1d = 2.0 * k1 * (e - 1.0) + c0 * (1.0 - inv2)
        let w1dd = 2.0 * k1 + 2.0 * c0 * inv2 * inv

        let t = min(1.0, max(0.0, (e - 1.0) / lb))
        let t2 = t * t
        let s = t2 * t * (10.0 - 15.0 * t + 6.0 * t2)
        let s1 = (e > 1.0 && e < qb) ? (30.0 * t2 * (1.0 - t) * (1.0 - t) / lb) : 0.0
        let rb = b2 * (e - a2) - w1d

        let d1 = w1d + s * rb
        let d2 = w1dd + s1 * rb + s * (b2 - w1dd)

        let v: Double
        if e <= 1.0 {
            v = w1
        } else if e >= qb {
            let d = e - a2
            v = 0.5 * b2 * d * d + cPar
        } else {
            let half = 0.5 * (e - 1.0)
            let mid = 0.5 * (e + 1.0)
            var sum = 0.0
            for q in 0..<40 {
                let x = half * glx40[q] + mid
                let tx = (x - 1.0) / lb
                let tx2 = tx * tx
                let sx = tx2 * tx * (10.0 - 15.0 * tx + 6.0 * tx2)
                let w1dx = 2.0 * k1 * (x - 1.0) + c0 * (1.0 - 1.0 / (x * x))
                let rbx = b2 * (x - a2) - w1dx
                sum += glw40[q] * sx * rbx
            }
            v = w1 + half * sum
        }
        return (v, d1, d2)
    }

    public func evaluate(_ u: Double) -> (v: Double, d1: Double, d2: Double) {
        if !reduced {
            return evaluateOrig(u)
        }
        let eu = meta.eScale * u
        let orig = evaluateOrig(eu)
        let invE = 1.0 / meta.eScale
        return (
            v: (orig.v - (meta.tauM * eu + meta.sigM)) * (invE * invE),
            d1: (orig.d1 - meta.tauM) * invE,
            d2: orig.d2
        )
    }
}

/// User-defined nonlinear potential compiled from a string formula with automatic 2nd-order Forward AutoDiff.
public struct CustomExpressionPotential: PotentialFunction {
    public let expression: CompiledExpression
    public let name: String
    public let lowerDomainBound: Double
    public let spinodalInterval: (Double, Double)?

    public init(
        formula: String,
        variableNames: [String] = ["e", "eps", "x", "eta", "u"],
        parameters: [String: Double] = [:],
        lowerDomainBound: Double = -Double.infinity,
        scanRange: ClosedRange<Double> = 0.05...10.0
    ) throws {
        let compiled = try CompiledExpression(
            source: formula,
            variableNames: variableNames,
            parameters: parameters
        )
        self.expression = compiled
        self.name = "Custom: \(compiled.source)"
        self.lowerDomainBound = lowerDomainBound
        self.spinodalInterval = Self.detectSpinodal(
            compiled: compiled,
            range: scanRange,
            lowerDomainBound: lowerDomainBound
        )
    }

    public func evaluate(_ x: Double) -> (v: Double, d1: Double, d2: Double) {
        let j = expression.evaluate(x)
        return (j.v, j.d1, j.d2)
    }

    /// Fast batch evaluation reusing a single scratch stack across Gauss points.
    public func evaluateWithScratch(_ x: Double, stack: inout [Jet2]) -> (v: Double, d1: Double, d2: Double) {
        let j = expression.evaluateJet(x, stack: &stack)
        return (j.v, j.d1, j.d2)
    }

    private static func detectSpinodal(
        compiled: CompiledExpression,
        range: ClosedRange<Double>,
        lowerDomainBound: Double
    ) -> (Double, Double)? {
        var stack = Array(repeating: Jet2(0), count: compiled.maxStackDepth)
        let n = 600
        let lo = lowerDomainBound.isFinite ? max(range.lowerBound, lowerDomainBound + 1e-4) : range.lowerBound
        guard range.upperBound > lo else { return nil }
        let dx = (range.upperBound - lo) / Double(n)
        var sStart: Double? = nil
        var sEnd: Double? = nil
        var exitedSpinodal = false
        for i in 0...n {
            let x = lo + Double(i) * dx
            let j = compiled.evaluateJet(x, stack: &stack)
            if j.d2.isFinite && j.d2 < 0.0 {
                if sStart == nil { sStart = x }
                sEnd = x
            } else if sStart != nil && j.d2.isFinite {
                exitedSpinodal = true
                break
            }
        }
        if let a = sStart, let b = sEnd, b > a {
            return (a, exitedSpinodal ? b : .infinity)
        }
        return nil
    }
}
