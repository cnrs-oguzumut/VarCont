import Foundation

/// Constitutive law for the 2D continuum substrate in `BilayerFracture2DModel`.
public enum ContinuumSubstrateLaw: String, CaseIterable, Identifiable, Sendable, Codable {
    case linearElastic = "Linear Elastic"
    case elastoplasticJ2 = "Elastoplastic (J₂)"

    public var id: String { rawValue }
}

/// 2D isotropic continuum substrate material (Linear Elastic or Elastoplastic J₂ with isotropic hardening),
/// supporting both **Plane Strain** (exact closed-form radial return) and **Plane Stress**
/// (exact Simo–Taylor 1986 1D projected radial return).
///
/// Variational structure (Ortiz–Stainier / Miehe incremental condensed potential):
///   `psi_tilde(eps; eps_p_k, p_k) = psi_el(eps - eps_p_new) + 0.5 * H * p_new^2 + sigma_y * p_new`
/// satisfies the exact Envelope Theorem `d(psi_tilde)/d(eps) == sigma` and symmetric algorithmic
/// tangent `C_alg == d(sigma)/d(eps)` across both elastic and plastic regimes, with continuous
/// total energy across load-step history commits.
public struct J2SubstrateMaterial2D: Sendable, Equatable {
    public let law: ContinuumSubstrateLaw
    public let youngE: Double
    public let poissonNu: Double
    public let planeKind: PlaneElasticityKind
    public let yieldStress: Double
    public let hardeningH: Double
    /// Dimensionless substrate-to-film thickness weight `eta_h = h_s / h_f > 0`.
    public let thicknessRatio: Double

    public var isPlastic: Bool { law == .elastoplasticJ2 }

    /// Derived isotropic elastic constants.
    public let shearMu: Double
    public let lameLambda: Double
    public let bulkK3D: Double
    public let elasticVoigt: Voigt3x3

    public init(
        law: ContinuumSubstrateLaw = .elastoplasticJ2,
        youngE: Double = 0.05,
        poissonNu: Double = 0.35,
        planeKind: PlaneElasticityKind = .planeStress,
        yieldStress: Double = 0.04,
        hardeningH: Double = 0.005,
        thicknessRatio: Double = 5.0
    ) {
        self.law = law
        let safeE = max(1e-6, youngE.isFinite ? youngE : 0.05)
        let safeNu = min(0.495, max(-0.9, poissonNu.isFinite ? poissonNu : 0.35))
        let safeSy = max(1e-7, yieldStress.isFinite ? yieldStress : 0.04)
        let safeH = max(0.0, hardeningH.isFinite ? hardeningH : 0.0)
        let safeEta = max(1e-4, thicknessRatio.isFinite ? thicknessRatio : 5.0)

        self.youngE = safeE
        self.poissonNu = safeNu
        self.planeKind = planeKind
        self.yieldStress = safeSy
        self.hardeningH = safeH
        self.thicknessRatio = safeEta

        let mu = safeE / (2.0 * (1.0 + safeNu))
        let lam = (safeE * safeNu) / ((1.0 + safeNu) * (1.0 - 2.0 * safeNu))
        let k3 = safeE / (3.0 * (1.0 - 2.0 * safeNu))
        self.shearMu = mu
        self.lameLambda = lam
        self.bulkK3D = k3

        switch planeKind {
        case .planeStrain:
            self.elasticVoigt = Voigt3x3(
                c00: lam + 2.0 * mu, c01: lam, c02: 0.0,
                c11: lam + 2.0 * mu, c12: 0.0, c22: mu
            )
        case .planeStress:
            let c1 = safeE / (1.0 - safeNu * safeNu)
            self.elasticVoigt = Voigt3x3(
                c00: c1, c01: safeNu * c1, c02: 0.0,
                c11: c1, c12: 0.0, c22: mu
            )
        }
    }

    public struct EvalResult: Sendable {
        /// Unweighted incremental energy density `psi_tilde` (multiply by `thicknessRatio` for bilayer assembly).
        public let energy: Double
        /// Cauchy stress `(sigma_11, sigma_22, sigma_12)`.
        public let sig11: Double
        public let sig22: Double
        public let sig12: Double
        /// Equivalent von Mises stress `q = sigma_eq`.
        public let vonMises: Double
        /// Symmetric 3x3 consistent algorithmic tangent `d(sigma)/d(eps_Voigt)`.
        public let cAlg: Voigt3x3
        /// Updated plastic strain `(ep11, ep22, gp12)` and accumulated equivalent plastic strain `p >= pOld`.
        public let ep11New: Double
        public let ep22New: Double
        public let gp12New: Double
        public let pNew: Double
    }

    /// Evaluate exact incremental J₂ plasticity at a single Gauss point.
    /// Set `preconditionerFloor = true` only when assembling SPD Cholesky preconditioners (never for true residuals/tangents).
    public func evaluate(
        e11: Double,
        e22: Double,
        g12: Double,
        ep11Old: Double,
        ep22Old: Double,
        gp12Old: Double,
        pOld: Double,
        preconditionerFloor: Bool = false
    ) -> EvalResult {
        if law == .linearElastic {
            return evaluateLinearElastic(e11: e11, e22: e22, g12: g12)
        }
        switch planeKind {
        case .planeStrain:
            return evaluatePlaneStrain(
                e11: e11, e22: e22, g12: g12,
                ep11Old: ep11Old, ep22Old: ep22Old, gp12Old: gp12Old, pOld: pOld,
                preconditionerFloor: preconditionerFloor
            )
        case .planeStress:
            return evaluatePlaneStress(
                e11: e11, e22: e22, g12: g12,
                ep11Old: ep11Old, ep22Old: ep22Old, gp12Old: gp12Old, pOld: pOld,
                preconditionerFloor: preconditionerFloor
            )
        }
    }

    private func evaluateLinearElastic(e11: Double, e22: Double, g12: Double) -> EvalResult {
        let (sig11, sig22, sig12) = elasticVoigt.matVec(e11, e22, g12)
        let energy = 0.5 * (sig11 * e11 + sig22 * e22 + sig12 * g12)
        let sig33 = (planeKind == .planeStrain) ? poissonNu * (sig11 + sig22) : 0.0
        let vmSq = sig11 * sig11 + sig22 * sig22 + sig33 * sig33
            - sig11 * sig22 - sig22 * sig33 - sig33 * sig11
            + 3.0 * sig12 * sig12
        return EvalResult(
            energy: energy,
            sig11: sig11,
            sig22: sig22,
            sig12: sig12,
            vonMises: sqrt(max(0.0, vmSq)),
            cAlg: elasticVoigt,
            ep11New: 0.0,
            ep22New: 0.0,
            gp12New: 0.0,
            pNew: 0.0
        )
    }

    private func evaluatePlaneStrain(
        e11: Double,
        e22: Double,
        g12: Double,
        ep11Old: Double,
        ep22Old: Double,
        gp12Old: Double,
        pOld: Double,
        preconditionerFloor: Bool
    ) -> EvalResult {
        // Trial elastic strain with plastic incompressibility ep33Old = -(ep11Old + ep22Old)
        let ee11 = e11 - ep11Old
        let ee22 = e22 - ep22Old
        let ee33 = ep11Old + ep22Old
        let ge12 = g12 - gp12Old

        let trE = e11 + e22
        let thirdTr = trE / 3.0
        let ph = bulkK3D * trE

        let twoMu = 2.0 * shearMu
        let s11 = twoMu * (ee11 - thirdTr)
        let s22 = twoMu * (ee22 - thirdTr)
        let s33 = twoMu * (ee33 - thirdTr)
        let s12 = shearMu * ge12

        let qTr = sqrt(max(0.0, 1.5 * (s11 * s11 + s22 * s22 + s33 * s33 + 2.0 * s12 * s12)))
        let yieldCur = yieldStress + hardeningH * pOld
        let fTr = qTr - yieldCur

        if fTr <= 0.0 || qTr <= 1e-18 {
            let energy = 0.5 * bulkK3D * trE * trE + (qTr * qTr) / (6.0 * shearMu)
                + 0.5 * hardeningH * pOld * pOld + yieldStress * pOld
            return EvalResult(
                energy: energy,
                sig11: s11 + ph, sig22: s22 + ph, sig12: s12,
                vonMises: qTr,
                cAlg: elasticVoigt,
                ep11New: ep11Old, ep22New: ep22Old, gp12New: gp12Old, pNew: pOld
            )
        }

        let threeMu = 3.0 * shearMu
        let dp = fTr / (threeMu + hardeningH)
        let pNew = pOld + dp
        let q = yieldStress + hardeningH * pNew
        let beta = q / qTr

        let invQTr = 1.0 / qTr
        let m0 = s11 * invQTr
        let m1 = s22 * invQTr
        let m2 = s12 * invQTr

        let ep11New = ep11Old + dp * (1.5 * m0)
        let ep22New = ep22Old + dp * (1.5 * m1)
        let gp12New = gp12Old + dp * (3.0 * m2)

        let energy = 0.5 * bulkK3D * trE * trE + (q * q) / (6.0 * shearMu)
            + 0.5 * hardeningH * pNew * pNew + yieldStress * pNew

        let hEff = preconditionerFloor ? max(hardeningH, 1e-4 * youngE) : hardeningH
        let betaMu2 = twoMu * beta
        let cN = threeMu * (beta - hEff / (threeMu + hEff))
        let devDiag = (2.0 / 3.0) * betaMu2
        let devOff = -(1.0 / 3.0) * betaMu2

        let cAlg = Voigt3x3(
            c00: bulkK3D + devDiag - cN * m0 * m0,
            c01: bulkK3D + devOff  - cN * m0 * m1,
            c02:                   -cN * m0 * m2,
            c11: bulkK3D + devDiag - cN * m1 * m1,
            c12:                   -cN * m1 * m2,
            c22: beta * shearMu    - cN * m2 * m2
        )

        return EvalResult(
            energy: energy,
            sig11: beta * s11 + ph,
            sig22: beta * s22 + ph,
            sig12: beta * s12,
            vonMises: q,
            cAlg: cAlg,
            ep11New: ep11New, ep22New: ep22New, gp12New: gp12New, pNew: pNew
        )
    }

    private func evaluatePlaneStress(
        e11: Double,
        e22: Double,
        g12: Double,
        ep11Old: Double,
        ep22Old: Double,
        gp12Old: Double,
        pOld: Double,
        preconditionerFloor: Bool
    ) -> EvalResult {
        let ee11 = e11 - ep11Old
        let ee22 = e22 - ep22Old
        let ge12 = g12 - gp12Old

        // Trial stress in orthogonal basis (sig+, sig-, sig12)
        let hPlus0 = youngE / (2.0 * (1.0 - poissonNu))
        let sigPlusTr = hPlus0 * (ee11 + ee22)
        let sigMinusTr = shearMu * (ee11 - ee22)
        let sig12Tr = shearMu * ge12

        let aCoef = sigPlusTr * sigPlusTr
        let bCoef = 3.0 * (sigMinusTr * sigMinusTr + sig12Tr * sig12Tr)
        let qTr = sqrt(max(0.0, aCoef + bCoef))
        let yieldCur = yieldStress + hardeningH * pOld
        let fTr = qTr - yieldCur

        if fTr <= 0.0 || qTr <= 1e-18 {
            let sig11 = sigPlusTr + sigMinusTr
            let sig22 = sigPlusTr - sigMinusTr
            let psiEl = 0.5 * (sig11 * ee11 + sig22 * ee22 + sig12Tr * ge12)
            let energy = psiEl + 0.5 * hardeningH * pOld * pOld + yieldStress * pOld
            return EvalResult(
                energy: energy,
                sig11: sig11, sig22: sig22, sig12: sig12Tr,
                vonMises: qTr,
                cAlg: elasticVoigt,
                ep11New: ep11Old, ep22New: ep22Old, gp12New: gp12Old, pNew: pOld
            )
        }

        // Exact Simo–Taylor 1D return mapping:
        //   g(dGamma) = q(dGamma) * (1 - (2/3) * H * dGamma) - (sigma_y + H * p_k) = 0
        //   with exact 3D equivalent plastic strain increment dp = (2/3) * dGamma * q(dGamma)
        let a1 = youngE / (3.0 * (1.0 - poissonNu))
        let a2 = 2.0 * shearMu
        let twoThirdsH = (2.0 / 3.0) * hardeningH

        func evalG(_ dg: Double) -> (g: Double, gp: Double, q: Double, d1: Double, d2: Double) {
            let d1 = 1.0 + a1 * dg
            let d2 = 1.0 + a2 * dg
            let q2 = aCoef / (d1 * d1) + bCoef / (d2 * d2)
            let q = sqrt(max(1e-36, q2))
            let dq2 = -2.0 * a1 * aCoef / (d1 * d1 * d1) - 2.0 * a2 * bCoef / (d2 * d2 * d2)
            let dq = 0.5 * dq2 / q
            let factor = 1.0 - twoThirdsH * dg
            let gVal = q * factor - yieldCur
            let gpVal = dq * factor - twoThirdsH * q
            return (gVal, gpVal, q, d1, d2)
        }

        // Safe upper bracket dgHi where g(dgHi) <= 0
        var dgLo = 0.0
        let minA = min(a1, a2)
        var dgHi = (qTr - yieldCur) / max(1e-18, minA * yieldCur)
        if twoThirdsH > 0.0 {
            dgHi = min(dgHi, 1.0 / twoThirdsH)
        }
        while evalG(dgHi).g > 0.0 {
            dgHi *= 2.0
            if twoThirdsH > 0.0 && dgHi >= 1.0 / twoThirdsH {
                dgHi = 1.0 / twoThirdsH
                break
            }
        }

        var dg = min(dgHi, fTr / max(1e-18, 3.0 * shearMu * yieldCur + hardeningH * qTr))
        if dg <= dgLo || dg >= dgHi { dg = 0.5 * (dgLo + dgHi) }

        var res = evalG(dg)
        let tolG = 1e-14 * max(1e-30, yieldCur)
        for _ in 0..<24 {
            if abs(res.g) <= tolG { break }
            if res.g > 0.0 { dgLo = dg } else { dgHi = dg }
            var dgNext = (abs(res.gp) > 1e-30) ? (dg - res.g / res.gp) : 0.5 * (dgLo + dgHi)
            if !(dgNext > dgLo && dgNext < dgHi) || !dgNext.isFinite {
                dgNext = 0.5 * (dgLo + dgHi)
            }
            dg = dgNext
            res = evalG(dg)
        }

        let d1 = res.d1
        let d2 = res.d2
        let q = res.q
        let sigPlus = sigPlusTr / d1
        let sigMinus = sigMinusTr / d2
        let sig12 = sig12Tr / d2
        let sig11 = sigPlus + sigMinus
        let sig22 = sigPlus - sigMinus

        // Exact P * sigma (in Voigt engineering-strain flow direction)
        let ps0 = (2.0 * sig11 - sig22) / 3.0
        let ps1 = (2.0 * sig22 - sig11) / 3.0
        let ps2 = 2.0 * sig12

        let dp = (2.0 / 3.0) * dg * q
        let pNew = pOld + dp
        let ep11New = ep11Old + dg * ps0
        let ep22New = ep22Old + dg * ps1
        let gp12New = gp12Old + dg * ps2

        let psiEl = (sig11 * sig11 - 2.0 * poissonNu * sig11 * sig22 + sig22 * sig22
                     + 2.0 * (1.0 + poissonNu) * sig12 * sig12) / (2.0 * youngE)
        let energy = psiEl + 0.5 * hardeningH * pNew * pNew + yieldStress * pNew

        // Exact closed-form H = (C_ps^(-1) + dg * P)^(-1)
        let hPlus = hPlus0 / d1
        let hMinus = shearMu / d2
        let h00 = hPlus + hMinus
        let h01 = hPlus - hMinus
        let h22 = hMinus

        // v = H * (P * sigma)
        let v0 = h00 * ps0 + h01 * ps1
        let v1 = h01 * ps0 + h00 * ps1
        let v2 = h22 * ps2
        let pSHps = ps0 * v0 + ps1 * v1 + ps2 * v2

        let hEff = preconditionerFloor ? max(hardeningH, 1e-4 * youngE) : hardeningH
        let denomFactor = max(1e-12, 1.0 - (2.0 / 3.0) * hEff * dg)
        let hardTerm = (4.0 / 9.0) * hEff * q * q / denomFactor
        let invDen = 1.0 / max(1e-30, pSHps + hardTerm)

        let cAlg = Voigt3x3(
            c00: h00 - v0 * v0 * invDen,
            c01: h01 - v0 * v1 * invDen,
            c02:     -v0 * v2 * invDen,
            c11: h00 - v1 * v1 * invDen,
            c12:     -v1 * v2 * invDen,
            c22: h22 - v2 * v2 * invDen
        )

        return EvalResult(
            energy: energy,
            sig11: sig11, sig22: sig22, sig12: sig12,
            vonMises: q,
            cAlg: cAlg,
            ep11New: ep11New, ep22New: ep22New, gp12New: gp12New, pNew: pNew
        )
    }

    /// Evaluate the exact **Prandtl–Reuss / Hill continuum elastoplastic tangent** `C_ep` (`Delta mu -> 0` limit
    /// matching incremental multi-step L-BFGS) along proportional strain `(e11, e22, g12)` starting from `pOld = 0`.
    public func continuumTangent(
        e11: Double,
        e22: Double,
        g12: Double
    ) -> (tangent: Voigt3x3, yielded: Bool) {
        if law == .linearElastic {
            return (elasticVoigt, false)
        }

        switch planeKind {
        case .planeStrain:
            let res = evaluate(
                e11: e11, e22: e22, g12: g12,
                ep11Old: 0.0, ep22Old: 0.0, gp12Old: 0.0, pOld: 0.0,
                preconditionerFloor: false
            )
            guard res.pNew > 0.0, res.vonMises > 1e-18 else {
                return (elasticVoigt, false)
            }
            let ee11 = e11 - res.ep11New
            let ee22 = e22 - res.ep22New
            let ee33 = res.ep11New + res.ep22New
            let ge12 = g12 - res.gp12New
            let thirdTr = (e11 + e22) / 3.0
            let twoMu = 2.0 * shearMu
            let s11 = twoMu * (ee11 - thirdTr)
            let s22 = twoMu * (ee22 - thirdTr)
            let s33 = twoMu * (ee33 - thirdTr)
            let s12 = shearMu * ge12
            let qCheck = sqrt(max(0.0, 1.5 * (s11 * s11 + s22 * s22 + s33 * s33 + 2.0 * s12 * s12)))
            guard qCheck > 1e-18 else { return (elasticVoigt, false) }
            let invQ = 1.0 / qCheck
            let m0 = s11 * invQ
            let m1 = s22 * invQ
            let m2 = s12 * invQ
            let threeMu = 3.0 * shearMu
            let cN = (threeMu * threeMu) / max(1e-30, threeMu + hardeningH)
            let cEp = Voigt3x3(
                c00: elasticVoigt.c00 - cN * m0 * m0,
                c01: elasticVoigt.c01 - cN * m0 * m1,
                c02:                 -cN * m0 * m2,
                c11: elasticVoigt.c11 - cN * m1 * m1,
                c12:                 -cN * m1 * m2,
                c22: elasticVoigt.c22 - cN * m2 * m2
            )
            return (cEp, true)

        case .planeStress:
            // In plane stress (a1 != a2 when nu != 0.5), the stress ratio rotates along proportional straining.
            // Integrate in 24 proportional substeps from yield onset so C_ep matches the true Delta mu -> 0 limit.
            let (s00, s11, s12) = elasticVoigt.matVec(e11, e22, g12)
            let qEl = sqrt(max(0.0, s00 * s00 - s00 * s11 + s11 * s11 + 3.0 * s12 * s12))
            guard qEl > yieldStress, qEl > 1e-18 else {
                return (elasticVoigt, false)
            }
            let tYield = yieldStress / qEl
            let nSub = 24
            var ep11 = 0.0, ep22 = 0.0, gp12 = 0.0, p = 0.0
            var lastRes = evaluateLinearElastic(e11: tYield * e11, e22: tYield * e22, g12: tYield * g12)
            for k in 1...nSub {
                let t = tYield + (1.0 - tYield) * Double(k) / Double(nSub)
                lastRes = evaluate(
                    e11: t * e11, e22: t * e22, g12: t * g12,
                    ep11Old: ep11, ep22Old: ep22, gp12Old: gp12, pOld: p,
                    preconditionerFloor: false
                )
                ep11 = lastRes.ep11New
                ep22 = lastRes.ep22New
                gp12 = lastRes.gp12New
                p = lastRes.pNew
            }
            guard lastRes.pNew > 0.0, lastRes.vonMises > 1e-18 else {
                return (elasticVoigt, false)
            }
            let ps0 = (2.0 * lastRes.sig11 - lastRes.sig22) / 3.0
            let ps1 = (2.0 * lastRes.sig22 - lastRes.sig11) / 3.0
            let ps2 = 2.0 * lastRes.sig12
            let v0 = elasticVoigt.c00 * ps0 + elasticVoigt.c01 * ps1
            let v1 = elasticVoigt.c01 * ps0 + elasticVoigt.c00 * ps1
            let v2 = elasticVoigt.c22 * ps2
            let pSCps = ps0 * v0 + ps1 * v1 + ps2 * v2
            let hardTerm = (4.0 / 9.0) * hardeningH * lastRes.vonMises * lastRes.vonMises
            let invDen = 1.0 / max(1e-30, pSCps + hardTerm)
            let cEp = Voigt3x3(
                c00: elasticVoigt.c00 - v0 * v0 * invDen,
                c01: elasticVoigt.c01 - v0 * v1 * invDen,
                c02:                 -v0 * v2 * invDen,
                c11: elasticVoigt.c11 - v1 * v1 * invDen,
                c12:                 -v1 * v2 * invDen,
                c22: elasticVoigt.c22 - v2 * v2 * invDen
            )
            return (cEp, true)
        }
    }
}

/// Per-Gauss-point 2D J₂ plastic strain history `(ep11, ep22, gp12, p)` for the continuum substrate layer
/// (indexed `ei * 4 + gpIdx`, length `4 * mesh.elements.count`).
public struct J2PlasticHistory2D: Sendable, Equatable {
    public var ep11: [Double]
    public var ep22: [Double]
    public var gp12: [Double]
    public var p: [Double]

    public var count: Int { p.count }

    public init(ep11: [Double], ep22: [Double], gp12: [Double], p: [Double]) {
        self.ep11 = ep11
        self.ep22 = ep22
        self.gp12 = gp12
        self.p = p
    }

    public static func zero(nGaussPoints: Int) -> J2PlasticHistory2D {
        let n = max(0, nGaussPoints)
        return J2PlasticHistory2D(
            ep11: [Double](repeating: 0.0, count: n),
            ep22: [Double](repeating: 0.0, count: n),
            gp12: [Double](repeating: 0.0, count: n),
            p: [Double](repeating: 0.0, count: n)
        )
    }
}
