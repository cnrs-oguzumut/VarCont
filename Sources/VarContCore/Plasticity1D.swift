import Foundation

/// Substrate coupling topology for 1D Phase-Field Fracture (`PhaseField1DModel`).
public enum SubstrateMode1D: String, CaseIterable, Identifiable, Sendable, Codable {
    case none = "Freestanding (λ₂ = ∞)"
    case stiffWinkler = "Stiff Substrate (Shear-Lag)"
    case deformableContinuum = "Deformable 1D Substrate"

    public var id: String { rawValue }
}

/// Constitutive material law for the bottom 1D deformable substrate layer.
public enum SubstrateLaw1D: String, CaseIterable, Identifiable, Sendable, Codable {
    case linearElastic = "Linear Elastic"
    case elastoplastic = "Elastoplastic (Isotropic)"

    public var id: String { rawValue }
}

/// Pointwise constitutive evaluation result for 1D continuum substrate elasticity/plasticity.
public struct Substrate1DEvalResult: Sendable {
    public let energy: Double
    public let stress: Double
    public let tangentModulus: Double
    public let epNew: Double
    public let pNew: Double
    public let yielded: Bool

    public init(energy: Double, stress: Double, tangentModulus: Double, epNew: Double, pNew: Double, yielded: Bool) {
        self.energy = energy
        self.stress = stress
        self.tangentModulus = tangentModulus
        self.epNew = epNew
        self.pNew = pNew
        self.yielded = yielded
    }
}

/// Rate-independent 1D continuum material with optional linear isotropic hardening plasticity.
///
/// Incremental variational potential:
///   psi_inc(eps; ep_old, p_old) = 0.5 * E_s * (eps - ep_new)^2 + sigY * p_new + 0.5 * H_s * p_new^2
/// satisfies exact variational parity `d(psi_inc)/d(eps) == stress` across both elastic and plastic branches.
public struct SubstrateMaterial1D: Sendable, Equatable, Codable {
    public var law: SubstrateLaw1D
    public var youngE: Double
    public var thicknessRatio: Double // eta_h = h_s / h_f
    public var yieldStress: Double    // sigY > 0
    public var hardeningH: Double     // H_s >= 0 (linear isotropic hardening)

    public var isPlastic: Bool { law == .elastoplastic }

    public init(
        law: SubstrateLaw1D = .elastoplastic,
        youngE: Double = 0.25,
        thicknessRatio: Double = 3.0,
        yieldStress: Double = 0.08,
        hardeningH: Double = 0.02
    ) {
        self.law = law
        self.youngE = max(1e-6, youngE.isFinite ? youngE : 0.25)
        self.thicknessRatio = max(1e-4, thicknessRatio.isFinite ? thicknessRatio : 3.0)
        self.yieldStress = max(1e-8, yieldStress.isFinite ? yieldStress : 0.08)
        self.hardeningH = max(0.0, hardeningH.isFinite ? hardeningH : 0.02)
    }

    @inlinable
    public func evaluate(eps: Double, epOld: Double, pOld: Double) -> Substrate1DEvalResult {
        guard law == .elastoplastic else {
            let s = youngE * eps
            let e = 0.5 * youngE * eps * eps
            return Substrate1DEvalResult(
                energy: e, stress: s, tangentModulus: youngE, epNew: 0.0, pNew: 0.0, yielded: false
            )
        }

        let eeTr = eps - epOld
        let sigTr = youngE * eeTr
        let yieldCur = yieldStress + hardeningH * pOld
        let fTr = abs(sigTr) - yieldCur

        if fTr <= 0.0 {
            let e = 0.5 * youngE * eeTr * eeTr + yieldStress * pOld + 0.5 * hardeningH * pOld * pOld
            return Substrate1DEvalResult(
                energy: e, stress: sigTr, tangentModulus: youngE, epNew: epOld, pNew: pOld, yielded: false
            )
        }

        let sgn = sigTr >= 0.0 ? 1.0 : -1.0
        let denom = youngE + hardeningH
        let dp = fTr / denom
        let pNew = pOld + dp
        let epNew = epOld + dp * sgn
        let eeNew = eeTr - dp * sgn
        let sig = youngE * eeNew
        let e = 0.5 * youngE * eeNew * eeNew + yieldStress * pNew + 0.5 * hardeningH * pNew * pNew
        let eAlg = (youngE * hardeningH) / denom
        return Substrate1DEvalResult(
            energy: e, stress: sig, tangentModulus: eAlg, epNew: epNew, pNew: pNew, yielded: true
        )
    }
}

/// Per-Gauss-point 1D substrate plastic history `(ep, p)` (`count == 2 * ne`).
public struct PlasticHistory1D: Sendable, Equatable {
    public var ep: [Double]
    public var p: [Double]

    public var count: Int { p.count }

    public init(ep: [Double], p: [Double]) {
        self.ep = ep
        self.p = p
    }

    public static func zero(nGaussPoints: Int) -> PlasticHistory1D {
        let n = max(0, nGaussPoints)
        return PlasticHistory1D(
            ep: [Double](repeating: 0.0, count: n),
            p: [Double](repeating: 0.0, count: n)
        )
    }
}

/// Per-Gauss-point 1D interfacial slip history `(wp, p)` (`count == 2 * ne`).
public struct InterfaceSlipHistory1D: Sendable, Equatable {
    public var wp: [Double]
    public var p: [Double]

    public var count: Int { p.count }

    public init(wp: [Double], p: [Double]) {
        self.wp = wp
        self.p = p
    }

    public static func zero(nGaussPoints: Int) -> InterfaceSlipHistory1D {
        let n = max(0, nGaussPoints)
        return InterfaceSlipHistory1D(
            wp: [Double](repeating: 0.0, count: n),
            p: [Double](repeating: 0.0, count: n)
        )
    }
}

/// Exact 1D shear-lag interface point evaluation for linear, reversible Huber, or elastoplastic slip.
public enum InterfaceLaw1D {
    @inlinable
    public static func evaluate(
        w: Double,
        wpOld: Double,
        pOld: Double,
        kInt: Double,
        law: SubstratePlasticityKind,
        tauY: Double,
        hardH: Double,
        preconditionerFloor: Bool = false
    ) -> (energy: Double, traction: Double, tangent: Double, wpNew: Double, pNew: Double) {
        if law == .linearElastic || kInt <= 0.0 {
            let e = 0.5 * kInt * w * w
            return (e, kInt * w, kInt, 0.0, 0.0)
        }

        let wpUse = (law == .elastoplastic) ? wpOld : 0.0
        let pUse = (law == .elastoplastic) ? pOld : 0.0

        let weTr = w - wpUse
        let tauTr = kInt * weTr
        let yieldCur = tauY + hardH * pUse
        let fTr = abs(tauTr) - yieldCur

        if fTr <= 0.0 {
            let e = 0.5 * kInt * weTr * weTr + tauY * pUse + 0.5 * hardH * pUse * pUse
            return (e, tauTr, kInt, wpUse, pUse)
        }

        let sgn = tauTr >= 0.0 ? 1.0 : -1.0
        let denom = kInt + hardH
        let dp = fTr / denom
        let pNew = pUse + dp
        let wpNew = wpUse + dp * sgn
        let weNew = weTr - dp * sgn
        let tau = kInt * weNew
        let e = 0.5 * kInt * weNew * weNew + tauY * pNew + 0.5 * hardH * pNew * pNew
        var kTan = (kInt * hardH) / denom
        if preconditionerFloor {
            kTan = max(kTan, 1e-4 * kInt)
        }
        return (e, tau, kTan, wpNew, pNew)
    }
}
