import Foundation

/// Smooth 2D local energy density `f(gx, gy)` returning exact `(v, f_x, f_y, f_xx, f_xy, f_yy)`.
public protocol Potential2DFunction: Sendable {
    var name: String { get }
    func evaluate(_ gx: Double, _ gy: Double) -> Jet2D
}

extension Potential2DFunction {
    /// Closed-form smallest eigenvalue of the 2x2 symmetric Hessian `nabla_g^2 f(gx, gy)`.
    @inlinable
    public func minEllipticity(_ gx: Double, _ gy: Double) -> Double {
        evaluate(gx, gy).minHessianEigenvalue
    }

    /// Scans `mu in scanRange` along `(gx, gy) = mu * (cos(theta), sin(theta))` to find the
    /// primary spinodal interval where `lambda_min(nabla_g^2 f) < 0`.
    /// Prefers the first spinodal interval on the non-negative ray (`mu >= 0`) before falling back to `mu < 0`.
    public func spinodalInterval(
        alongTheta theta: Double = 0.0,
        scanRange: ClosedRange<Double> = -2.5...4.5,
        samples: Int = 280
    ) -> (Double, Double)? {
        let ct = cos(theta)
        let st = sin(theta)

        func scanSubrange(_ lo: Double, _ hi: Double, count: Int) -> (Double, Double)? {
            guard hi > lo, count >= 2 else { return nil }
            let denom = Double(count - 1)
            var firstNeg: Double? = nil
            var lastNeg: Double? = nil
            for i in 0..<count {
                let mu = lo + (hi - lo) * Double(i) / denom
                let lamMin = minEllipticity(mu * ct, mu * st)
                if lamMin.isFinite && lamMin < 0.0 {
                    if firstNeg == nil { firstNeg = mu }
                    lastNeg = mu
                } else if firstNeg != nil {
                    break
                }
            }
            guard let a = firstNeg, let b = lastNeg else { return nil }
            return (a, b)
        }

        let lo = scanRange.lowerBound
        let hi = scanRange.upperBound
        if hi > 0.0 && lo < 0.0 {
            if let pos = scanSubrange(0.0, hi, count: max(40, samples * 2 / 3)) {
                return pos
            }
            return scanSubrange(lo, 0.0, count: max(40, samples / 2))
        }
        return scanSubrange(lo, hi, count: samples)
    }
}

/// 1. 2D ST21 Isotropic Softening Potential: `f(gx, gy) = s / (2 + s)` with `s = gx^2 + gy^2`.
/// Direct 2D isotropic lift of Salman & Truskinovsky (JMPS 154, 2021).
/// Along `(gx, gy) = (mu, 0)`, reduces identically to `mu^2 / (2 + mu^2)` with spinodal `mu > sqrt(2/3)`.
public struct ST21Isotropic2DPotential: Potential2DFunction {
    public let name = "2D ST21 Isotropic Softening"
    public init() {}

    @inlinable
    public func evaluate(_ gx: Double, _ gy: Double) -> Jet2D {
        let s = gx * gx + gy * gy
        let denom = 2.0 + s
        let inv1 = 1.0 / denom
        let inv2 = inv1 * inv1
        let inv3 = inv2 * inv1

        // f(s) = s / (2 + s) = 1 - 2/(2 + s)
        // df/ds = 2 / (2 + s)^2,  d^2f/ds^2 = -4 / (2 + s)^3
        let val = s * inv1
        let dfds = 2.0 * inv2
        let d2fds2 = -4.0 * inv3

        let sx = 2.0 * gx
        let sy = 2.0 * gy
        return Jet2D(
            val,
            dx: dfds * sx,
            dy: dfds * sy,
            dxx: d2fds2 * sx * sx + dfds * 2.0,
            dxy: d2fds2 * sx * sy,
            dyy: d2fds2 * sy * sy + dfds * 2.0
        )
    }
}

/// 2. Uniaxial Landau Double-Well + Transverse Shear:
/// `f(gx, gy) = 0.25 * (gx^2 - 1)^2 + 0.5 * mu_y * gy^2`.
/// Spinodal in `gx`: `|gx| < 1 / sqrt(3)`.
public struct UniaxialDoubleWell2DPotential: Potential2DFunction {
    public let muY: Double
    public let name = "Uniaxial Double-Well + Shear"

    public init(muY: Double = 1.0) {
        self.muY = muY
    }

    @inlinable
    public func evaluate(_ gx: Double, _ gy: Double) -> Jet2D {
        let u = gx * gx - 1.0
        return Jet2D(
            0.25 * u * u + 0.5 * muY * gy * gy,
            dx: gx * u,
            dy: muY * gy,
            dxx: 3.0 * gx * gx - 1.0,
            dxy: 0.0,
            dyy: muY
        )
    }
}

/// 3. Square 4-Well Crystal Potential:
/// `f(gx, gy) = 0.25 * (gx^2 - 1)^2 + 0.25 * (gy^2 - 1)^2 + c * gx^2 * gy^2`.
public struct SquareFourWell2DPotential: Potential2DFunction {
    public let couplingC: Double
    public let name = "Square 4-Well Crystal"

    public init(couplingC: Double = 0.5) {
        self.couplingC = couplingC
    }

    @inlinable
    public func evaluate(_ gx: Double, _ gy: Double) -> Jet2D {
        let ux = gx * gx - 1.0
        let uy = gy * gy - 1.0
        let gx2 = gx * gx
        let gy2 = gy * gy
        return Jet2D(
            0.25 * ux * ux + 0.25 * uy * uy + couplingC * gx2 * gy2,
            dx: gx * ux + 2.0 * couplingC * gx * gy2,
            dy: gy * uy + 2.0 * couplingC * gx2 * gy,
            dxx: 3.0 * gx2 - 1.0 + 2.0 * couplingC * gy2,
            dxy: 4.0 * couplingC * gx * gy,
            dyy: 3.0 * gy2 - 1.0 + 2.0 * couplingC * gx2
        )
    }
}

/// 4. Periodic Slip / 2D Frenkel-Kontorova Potential:
/// `f(gx, gy) = (1 - cos(2*pi*gx)) / (4*pi^2) + 0.5 * mu_y * gy^2`.
public struct PeriodicSlip2DPotential: Potential2DFunction {
    public let muY: Double
    public let name = "Periodic Slip (2D Frenkel–Kontorova)"

    public init(muY: Double = 1.0) {
        self.muY = muY
    }

    @inlinable
    public func evaluate(_ gx: Double, _ gy: Double) -> Jet2D {
        let twoPi = 2.0 * Double.pi
        let inv4Pi2 = 1.0 / (twoPi * twoPi)
        let arg = twoPi * gx
        let c = cos(arg)
        let s = sin(arg)
        return Jet2D(
            (1.0 - c) * inv4Pi2 + 0.5 * muY * gy * gy,
            dx: s / twoPi,
            dy: muY * gy,
            dxx: c,
            dxy: 0.0,
            dyy: muY
        )
    }
}

/// 5. Custom User Formula 2D Potential backed by stack-allocated `CompiledExpression2D` (`Jet2D`).
public struct CustomExpression2DPotential: Potential2DFunction {
    public let name: String
    public let expression: CompiledExpression2D

    public init(formula: String, parameters: [String: Double] = [:]) throws {
        self.name = "Custom 2D: \(formula)"
        self.expression = try CompiledExpression2D(source: formula, parameters: parameters)
    }

    @inlinable
    public func evaluate(_ gx: Double, _ gy: Double) -> Jet2D {
        expression.evaluate(gx, gy)
    }

    @inlinable
    public func evaluateWithScratch(_ gx: Double, _ gy: Double, stack: inout [Jet2D]) -> Jet2D {
        expression.evaluate(gx, gy, stack: &stack)
    }
}
