import Foundation
import Accelerate

/// Fourier linear stability & growth-rate analysis result in wavevector space `(qx, qy)`
/// for a homogeneous 2D phase-field film on a Winkler substrate (Degeiter & Salman Schur-complement growth rate).
public struct PhaseFieldGrowthRateMap2D: Sendable {
    public struct WavevectorSpot: Sendable, Equatable {
        public let qx: Double
        public let qy: Double
        public let sigma: Double
        public init(qx: Double, qy: Double, sigma: Double) {
            self.qx = qx; self.qy = qy; self.sigma = sigma
        }
    }

    public let gridN: Int
    public let qMax: Double
    /// Row-major `iy * gridN + ix` values of `sigma(qx, qy) = -S(qx, qy; muEval)` (growing > 0, decaying < 0).
    public let sigmaGrid: [Double]
    /// Elastic nucleation threshold `mu_e` (`0.0` for AT2; `sqrt(3*Gc / (16*ell*psi+(E0)))` for AT1).
    public let muElasticThreshold: Double
    /// Critical rate-bifurcation strain `mu_b` (`mu_c`) where `min_q S(q; mu_c) = 0` (`NaN` if no instability found).
    public let muThreshold: Double
    /// Unilateral fixed-load stability limit `mu_s >= mu_b` where `F_2[delta_alpha; mu_s] <= 0` first admits
    /// `delta_alpha(x) >= 0, ||delta_alpha||_2 = 1` (`NaN` when `irreversible == false`; `.infinity` if barrier-protected).
    public let muUnilateral: Double
    /// Dominant crack spacing / wavelength `lambda_s = 2*pi / q_growth(mu_s)` at `muUnilateral`.
    public let lambdaUnilateral: Double
    /// Full-width at half-maximum (FWHM) localization width `w_s` of the critical non-negative mode `delta_alpha >= 0`.
    public let widthUnilateral: Double
    /// True when unilateral `delta_alpha >= 0` constraint is enabled.
    public let irreversible: Bool
    /// Strain `muEval = (1 + overdrive) * activeThreshold` at which `sigma(q)` is mapped.
    public let muEval: Double
    /// Marginal-stability wavenumber `|q_thresh|` and wavelength `lambda_thresh = 2*pi / |q_thresh|`.
    public let qThreshold: Double
    public let lambdaThreshold: Double
    public let angleThresholdDeg: Double
    /// Fastest-growing wavenumber `|q_growth|` and wavelength `lambda_growth = 2*pi / |q_growth|` at `muEval`.
    public let qGrowth: Double
    public let lambdaGrowth: Double
    public let angleGrowthDeg: Double
    public let maxGrowthRate: Double
    /// True when Winkler substrate (`kFound > 0`) selects a finite nonzero critical wavenumber `q_c > 0` (Type-I).
    public let hasFiniteWavelength: Bool
    /// True when the growing set breaks rotational isotropy (anisotropy or non-equibiaxial loading).
    public let isOriented: Bool
    public let zenerRatio: Double
    /// Locations of the primary fastest-growing peaks in `(qx, qy)` (2 spots uniaxial, 4 spots cubic equibiaxial).
    public let peakSpots: [WavevectorSpot]
    /// True when evaluated with a deformable 5-DOF continuum bilayer substrate.
    public let isBilayer: Bool
    /// True when the homogeneous J₂ continuum substrate yields at or below `muEval`.
    public let substrateYielded: Bool

    public init(
        gridN: Int,
        qMax: Double,
        sigmaGrid: [Double],
        muElasticThreshold: Double,
        muThreshold: Double,
        muUnilateral: Double,
        lambdaUnilateral: Double,
        widthUnilateral: Double,
        irreversible: Bool,
        muEval: Double,
        qThreshold: Double,
        lambdaThreshold: Double,
        angleThresholdDeg: Double,
        qGrowth: Double,
        lambdaGrowth: Double,
        angleGrowthDeg: Double,
        maxGrowthRate: Double,
        hasFiniteWavelength: Bool,
        isOriented: Bool,
        zenerRatio: Double,
        peakSpots: [WavevectorSpot],
        isBilayer: Bool = false,
        substrateYielded: Bool = false
    ) {
        self.gridN = gridN
        self.qMax = qMax
        self.sigmaGrid = sigmaGrid
        self.muElasticThreshold = muElasticThreshold
        self.muThreshold = muThreshold
        self.muUnilateral = muUnilateral
        self.lambdaUnilateral = lambdaUnilateral
        self.widthUnilateral = widthUnilateral
        self.irreversible = irreversible
        self.muEval = muEval
        self.qThreshold = qThreshold
        self.lambdaThreshold = lambdaThreshold
        self.angleThresholdDeg = angleThresholdDeg
        self.qGrowth = qGrowth
        self.lambdaGrowth = lambdaGrowth
        self.angleGrowthDeg = angleGrowthDeg
        self.maxGrowthRate = maxGrowthRate
        self.hasFiniteWavelength = hasFiniteWavelength
        self.isOriented = isOriented
        self.zenerRatio = zenerRatio
        self.peakSpots = peakSpots
        self.isBilayer = isBilayer
        self.substrateYielded = substrateYielded
    }

    public var isValid: Bool {
        muThreshold.isFinite && qThreshold.isFinite && qMax.isFinite && sigmaGrid.count == gridN * gridN
    }

    public var activeThreshold: Double {
        (irreversible && muUnilateral.isFinite) ? muUnilateral : muThreshold
    }

    /// Relative wavelength tightening `(lambdaGrowth - lambdaThreshold) / lambdaThreshold`.
    public var wavelengthShiftFraction: Double {
        guard lambdaThreshold.isFinite, lambdaThreshold > 1e-12, lambdaGrowth.isFinite else { return .nan }
        return (lambdaGrowth - lambdaThreshold) / lambdaThreshold
    }
}

/// Exact analytical Fourier linear-stability and Schur-complement growth-rate analyzer
/// for 2D vectorial phase-field fracture (`PhaseFieldFracture2DModel`).
///
/// For perturbation `(delta_alpha, delta_w1, delta_w2)` at wavevector `q = (qx, qy)` around the
/// homogeneous equilibrium `(w = 0, alpha = alpha_0(mu))`:
///   `H(q) = [[H_aa(q), b(q)^T], [b(q), A(q)]]`
///   `S(q; mu) = H_aa(q) - b(q)^T A(q)^(-1) b(q)`
///   `sigma(q; mu) = -S(q; mu)` (setting kinetic mobility `M = 1`).
/// Since `A(q)` is strictly positive definite for `kFound > 0` (or `|q| > 0`),
///   `sigma(q) = 0  <=>  S(q) = 0  <=>  det H(q) = 0`.
public enum PhaseFieldStabilityAnalyzer {

    /// Evaluate the homogeneous damage `alpha_0(mu)` for the given constitutive parameters and damage law.
    public static func homogeneousAlpha(
        mu: Double,
        material: ElasticMaterial2D,
        pfKind: PhaseFieldModelKind,
        damageLaw: CompiledDamageLaw? = nil,
        gc: Double,
        ell: Double,
        e0: (Double, Double, Double)
    ) -> Double {
        let ev = material.evaluate(e11: mu * e0.0, e22: mu * e0.1, g12: mu * e0.2)
        let psiP = max(0.0, ev.psiPlus)
        let law = damageLaw ?? CompiledDamageLaw.resolve(
            config: .standardQuadratic, pfKind: pfKind, youngE: material.youngE, gc: gc, ell: ell
        )
        return law.homogeneousAlpha(psiPlus: psiP, gc: gc, ell: ell).alpha
    }

    /// Precomputed homogeneous-state coefficients at fixed `mu` so `(qx, qy)` queries are O(1) flops.
    public struct HomogeneousPointState: Sendable {
        public let mu: Double
        public let alpha0: Double
        public let g0: Double          // g(alpha_0) + k_res
        public let hAA0: Double        // g''(a0)*psi+ + (Gc/(cw*ell))*w''(a0)
        public let hAAGrad: Double     // (2*Gc*ell)/cw
        public let tau11: Double       // g'(a0) * sig+_11
        public let tau22: Double       // g'(a0) * sig+_22
        public let tau12: Double       // g'(a0) * sig+_12
        public let cEff: Voigt3x3      // g(a0) * C+ + C-
        public let kFound: Double
        public let subVoigtWeighted: Voigt3x3?
        public let substrateYielded: Bool
        public let isBelowAT1Threshold: Bool

        public init(
            mu: Double,
            material: ElasticMaterial2D,
            pfKind: PhaseFieldModelKind,
            damageLaw: CompiledDamageLaw? = nil,
            gc: Double,
            ell: Double,
            kRes: Double,
            kFound: Double,
            e0: (Double, Double, Double),
            bilayerSubstrate: J2SubstrateMaterial2D? = nil
        ) {
            self.mu = mu
            self.kFound = max(0.0, kFound)
            let ev = material.evaluate(e11: mu * e0.0, e22: mu * e0.1, g12: mu * e0.2)
            let psiP = max(0.0, ev.psiPlus)
            let law = damageLaw ?? CompiledDamageLaw.resolve(
                config: .standardQuadratic, pfKind: pfKind, youngE: material.youngE, gc: gc, ell: ell
            )
            let hom = law.homogeneousAlpha(psiPlus: psiP, gc: gc, ell: ell)
            let a0 = hom.immediateLocalInstability ? 0.0 : hom.alpha
            self.alpha0 = a0
            self.isBelowAT1Threshold = hom.belowThreshold

            let gJet = law.evalG(a0)
            let wJet = law.evalW(a0)
            let g0Val = gJet.v + kRes
            let dg0 = gJet.d1
            let ddg0 = gJet.d2
            self.g0 = g0Val

            var h0 = ddg0 * psiP + (gc / (law.cw * ell)) * wJet.d2
            if hom.immediateLocalInstability {
                let hAtZero = law.evalG(0.0).d2 * psiP + (gc / (law.cw * ell)) * law.evalW(0.0).d2
                h0 = min(h0, hAtZero)
            }
            self.hAA0 = h0
            self.hAAGrad = (2.0 * gc * ell) / law.cw
            self.tau11 = dg0 * ev.sigPlus.0
            self.tau22 = dg0 * ev.sigPlus.1
            self.tau12 = dg0 * ev.sigPlus.2
            self.cEff = ev.cPlus.combined(scaleA: g0Val, with: ev.cMinus, scaleB: 1.0)

            if let sub = bilayerSubstrate {
                let subT = sub.continuumTangent(e11: mu * e0.0, e22: mu * e0.1, g12: mu * e0.2)
                let eta = sub.thicknessRatio
                let c = subT.tangent
                self.subVoigtWeighted = Voigt3x3(
                    c00: eta * c.c00, c01: eta * c.c01, c02: eta * c.c02,
                    c11: eta * c.c11, c12: eta * c.c12, c22: eta * c.c22
                )
                self.substrateYielded = subT.yielded
            } else {
                self.subVoigtWeighted = nil
                self.substrateYielded = false
            }
        }

        /// Exact Schur complement `S(qx, qy) = H_aa - b^T A^(-1) b` and reduced displacement-block determinant `det(A(q))`.
        /// For the 5-DOF bilayer, `A(q) = Q_f(q) + K_eff(q)` where `K_eff(q) = k I - k^2 (k I + eta_h Q_s(q))^(-1)` is computed
        /// in factored unit-wavevector form without `q -> 0+` or `q -> inf` cancellation.
        @inlinable
        public func evalSchurAndDetA(qx: Double, qy: Double) -> (schur: Double, detA: Double) {
            let q2 = qx * qx + qy * qy
            let hAA = hAA0 + hAAGrad * q2
            if q2 <= 1e-30 {
                return (isBelowAT1Threshold ? max(1e-30, hAA) : hAA, 0.0)
            }

            if let cs = subVoigtWeighted, kFound > 1e-12 {
                let invQ = 1.0 / sqrt(q2)
                let nx = qx * invQ
                let ny = qy * invQ

                let qfXX = cEff.c00 * nx * nx + 2.0 * cEff.c02 * nx * ny + cEff.c22 * ny * ny
                let qfYY = cEff.c22 * nx * nx + 2.0 * cEff.c12 * nx * ny + cEff.c11 * ny * ny
                let qfXY = cEff.c02 * nx * nx + (cEff.c01 + cEff.c22) * nx * ny + cEff.c12 * ny * ny

                let sXX = max(0.0, cs.c00 * nx * nx + 2.0 * cs.c02 * nx * ny + cs.c22 * ny * ny)
                let sYY = max(0.0, cs.c22 * nx * nx + 2.0 * cs.c12 * nx * ny + cs.c11 * ny * ny)
                let rawSXY = cs.c02 * nx * nx + (cs.c01 + cs.c22) * nx * ny + cs.c12 * ny * ny
                let maxSXY = sqrt(sXX * sYY)
                let sXY = min(maxSXY, max(-maxSXY, rawSXY))
                let dS = max(0.0, sXX * sYY - sXY * sXY)

                // Homogeneous scaling immune to overflow/underflow for arbitrary (kFound, q2)
                let u = 1.0 / max(kFound, q2 * max(sXX, max(sYY, 1e-30)))
                let a = kFound * u
                let b = q2 * u
                let detBScaled = a * a + a * b * (sXX + sYY) + b * b * dS
                let invDetB = 1.0 / max(1e-300, detBScaled)
                let kEffXX = a * (a * sXX + b * dS) * invDetB
                let kEffYY = a * (a * sYY + b * dS) * invDetB
                let kEffXY = (a * a * sXY) * invDetB

                let aHatXX = qfXX + kEffXX
                let aHatYY = qfYY + kEffYY
                let aHatXY = qfXY + kEffXY
                let detAHat = aHatXX * aHatYY - aHatXY * aHatXY
                if isBelowAT1Threshold {
                    return (max(1e-30, hAA), max(0.0, q2 * q2 * detAHat))
                }
                if detAHat <= 1e-30 {
                    return (hAA, 0.0)
                }
                let bHatX = tau11 * nx + tau12 * ny
                let bHatY = tau12 * nx + tau22 * ny
                let relax = (aHatYY * bHatX * bHatX - 2.0 * aHatXY * bHatX * bHatY + aHatXX * bHatY * bHatY) / detAHat
                return (hAA - relax, q2 * q2 * detAHat)
            }

            if isBelowAT1Threshold {
                // Below AT1 threshold, alpha = 0 is unilaterally locked (no linear instability).
                let aXX = kFound + cEff.c00 * qx * qx + 2.0 * cEff.c02 * qx * qy + cEff.c22 * qy * qy
                let aYY = kFound + cEff.c22 * qx * qx + 2.0 * cEff.c12 * qx * qy + cEff.c11 * qy * qy
                let aXY = cEff.c02 * qx * qx + (cEff.c01 + cEff.c22) * qx * qy + cEff.c12 * qy * qy
                return (max(1e-30, hAA), max(0.0, aXX * aYY - aXY * aXY))
            }
            let aXX = kFound + cEff.c00 * qx * qx + 2.0 * cEff.c02 * qx * qy + cEff.c22 * qy * qy
            let aYY = kFound + cEff.c22 * qx * qx + 2.0 * cEff.c12 * qx * qy + cEff.c11 * qy * qy
            let aXY = cEff.c02 * qx * qx + (cEff.c01 + cEff.c22) * qx * qy + cEff.c12 * qy * qy
            let detA = aXX * aYY - aXY * aXY
            if detA <= 1e-30 {
                return (hAA, max(0.0, detA))
            }
            let bx = tau11 * qx + tau12 * qy
            let by = tau12 * qx + tau22 * qy
            let relax = (aYY * bx * bx - 2.0 * aXY * bx * by + aXX * by * by) / detA
            return (hAA - relax, detA)
        }

        /// Exact analytical `q -> 0+` composite Schur limit along direction `theta`:
        /// for a 5-DOF bilayer, film and substrate lock (`w^f = w^s`), yielding `A_hat = Q_f_hat + eta_h * Q_s_hat`.
        @inlinable
        public func evalZeroPlusSchur(theta: Double) -> Double {
            if isBelowAT1Threshold { return max(1e-30, hAA0) }
            if subVoigtWeighted == nil && kFound > 1e-12 {
                return hAA0
            }
            let nx = cos(theta)
            let ny = sin(theta)
            var aHatXX = cEff.c00 * nx * nx + 2.0 * cEff.c02 * nx * ny + cEff.c22 * ny * ny
            var aHatYY = cEff.c22 * nx * nx + 2.0 * cEff.c12 * nx * ny + cEff.c11 * ny * ny
            var aHatXY = cEff.c02 * nx * nx + (cEff.c01 + cEff.c22) * nx * ny + cEff.c12 * ny * ny
            if kFound > 1e-12, let cs = subVoigtWeighted {
                let sXX = max(0.0, cs.c00 * nx * nx + 2.0 * cs.c02 * nx * ny + cs.c22 * ny * ny)
                let sYY = max(0.0, cs.c22 * nx * nx + 2.0 * cs.c12 * nx * ny + cs.c11 * ny * ny)
                let rawSXY = cs.c02 * nx * nx + (cs.c01 + cs.c22) * nx * ny + cs.c12 * ny * ny
                let maxSXY = sqrt(sXX * sYY)
                let sXY = min(maxSXY, max(-maxSXY, rawSXY))
                aHatXX += sXX
                aHatYY += sYY
                aHatXY += sXY
            }
            let detA = aHatXX * aHatYY - aHatXY * aHatXY
            if detA <= 1e-30 { return hAA0 }
            let bx = tau11 * nx + tau12 * ny
            let by = tau12 * nx + tau22 * ny
            let relax = (aHatYY * bx * bx - 2.0 * aHatXY * bx * by + aHatXX * by * by) / detA
            return hAA0 - relax
        }

        /// Minimize `evalZeroPlusSchur(theta)` over `theta in [0, pi)`.
        public func minZeroPlusSchur(nAngles: Int = 180) -> (schurMin: Double, theta: Double) {
            if isBelowAT1Threshold { return (max(1e-30, hAA0), 0.0) }
            var bestS = Double.infinity
            var bestT = 0.0
            for ia in 0..<nAngles {
                let th = Double(ia) * Double.pi / Double(nAngles)
                let s = evalZeroPlusSchur(theta: th)
                if s < bestS { bestS = s; bestT = th }
            }
            var dT = Double.pi / Double(nAngles)
            for _ in 0..<10 {
                let sL = evalZeroPlusSchur(theta: bestT - dT)
                let sR = evalZeroPlusSchur(theta: bestT + dT)
                if sL < bestS && sL <= sR { bestS = sL; bestT -= dT }
                else if sR < bestS { bestS = sR; bestT += dT }
                dT *= 0.52
            }
            var canon = bestT.truncatingRemainder(dividingBy: Double.pi)
            if canon < 0.0 { canon += Double.pi }
            return (bestS, canon)
        }

        /// Exact damage mode growth rate `sigma(q) = -S(q)`.
        @inlinable
        public func growthRate(qx: Double, qy: Double) -> Double {
            -evalSchurAndDetA(qx: qx, qy: qy).schur
        }

        /// Reduced `3 x 3` / film-effective Hessian determinant `det(A(q)) * S(q)` (shares zeros and sign with the full coupled Hessian).
        @inlinable
        public func hessianDeterminant(qx: Double, qy: Double) -> Double {
            let (s, dA) = evalSchurAndDetA(qx: qx, qy: qy)
            return dA * s
        }
    }

    /// Minimize `S(q)` over polar `(qMag, theta)` at fixed `mu` to find the most unstable / fastest-growing wavevector.
    public static func findMinSchur(
        state: HomogeneousPointState,
        qMin: Double,
        qMax: Double,
        nAngles: Int = 180,
        nRadii: Int = 96
    ) -> (schurMin: Double, qMag: Double, theta: Double) {
        if state.isBelowAT1Threshold {
            return (max(1e-30, state.hAA0), 0.0, 0.0)
        }
        let safeQMin = max(1e-6, qMin)
        let safeQMax = max(safeQMin * 2.0, qMax)
        let logMin = log(safeQMin)
        let logMax = log(safeQMax)

        var bestS = Double.infinity
        var bestQ = safeQMin
        var bestTheta = 0.0

        // Coarse polar scan on [0, pi) (by inversion symmetry S(-q) == S(q))
        for ia in 0..<nAngles {
            let theta = Double(ia) * Double.pi / Double(nAngles)
            let ct = cos(theta)
            let st = sin(theta)
            for ir in 0..<nRadii {
                let frac = Double(ir) / Double(max(1, nRadii - 1))
                let q = exp(logMin + frac * (logMax - logMin))
                let s = state.evalSchurAndDetA(qx: q * ct, qy: q * st).schur
                if s < bestS {
                    bestS = s
                    bestQ = q
                    bestTheta = theta
                }
            }
        }

        // Local golden-section / coordinate refinement around (bestQ, bestTheta)
        var dTheta = Double.pi / Double(nAngles)
        var dLogQ = (logMax - logMin) / Double(max(1, nRadii - 1))
        var logQ = log(bestQ)

        for _ in 0..<18 {
            // Refine theta
            let tLeft = bestTheta - dTheta
            let tRight = bestTheta + dTheta
            let qCur = exp(logQ)
            let sL = state.evalSchurAndDetA(qx: qCur * cos(tLeft), qy: qCur * sin(tLeft)).schur
            let sR = state.evalSchurAndDetA(qx: qCur * cos(tRight), qy: qCur * sin(tRight)).schur
            if sL < bestS && sL <= sR {
                bestS = sL; bestTheta = tLeft
            } else if sR < bestS {
                bestS = sR; bestTheta = tRight
            }

            // Refine logQ
            let ct = cos(bestTheta)
            let st = sin(bestTheta)
            let qDown = exp(max(logMin - 2.0, logQ - dLogQ))
            let qUp = exp(min(logMax + 2.0, logQ + dLogQ))
            let sD = state.evalSchurAndDetA(qx: qDown * ct, qy: qDown * st).schur
            let sU = state.evalSchurAndDetA(qx: qUp * ct, qy: qUp * st).schur
            if sD < bestS && sD <= sU {
                bestS = sD; logQ = log(qDown)
            } else if sU < bestS {
                bestS = sU; logQ = log(qUp)
            }

            dTheta *= 0.55
            dLogQ *= 0.55
        }

        // Canonicalize angle into [0, pi)
        var canonTheta = bestTheta.truncatingRemainder(dividingBy: Double.pi)
        if canonTheta < 0.0 { canonTheta += Double.pi }
        return (bestS, exp(logQ), canonTheta)
    }

    private static func findMinSchurAlongRay(
        state: HomogeneousPointState,
        theta: Double,
        qMin: Double,
        qMax: Double
    ) -> (schurMin: Double, qMag: Double) {
        if state.isBelowAT1Threshold {
            return (max(1e-30, state.hAA0), 0.0)
        }
        let safeQMin = max(1e-6, qMin)
        let safeQMax = max(safeQMin * 2.0, qMax)
        let logMin = log(safeQMin)
        let logMax = log(safeQMax)
        let ct = cos(theta)
        let st = sin(theta)
        let nRadii = 28
        var bestS = Double.infinity
        var bestQ = safeQMin
        for ir in 0..<nRadii {
            let frac = Double(ir) / Double(nRadii - 1)
            let q = exp(logMin + frac * (logMax - logMin))
            let s = state.evalSchurAndDetA(qx: q * ct, qy: q * st).schur
            if s < bestS { bestS = s; bestQ = q }
        }
        var dLogQ = (logMax - logMin) / Double(nRadii - 1)
        var logQ = log(bestQ)
        for _ in 0..<8 {
            let qD = exp(max(logMin - 1.5, logQ - dLogQ))
            let qU = exp(min(logMax + 1.5, logQ + dLogQ))
            let sD = state.evalSchurAndDetA(qx: qD * ct, qy: qD * st).schur
            let sU = state.evalSchurAndDetA(qx: qU * ct, qy: qU * st).schur
            if sD < bestS && sD <= sU { bestS = sD; logQ = log(qD) }
            else if sU < bestS { bestS = sU; logQ = log(qU) }
            dLogQ *= 0.52
        }
        return (bestS, exp(logQ))
    }

    // MARK: - In-Place Radix-2 FFT & Conic Rayleigh Minimizer (delta_alpha >= 0)

    private static func fft1D(re: inout [Double], im: inout [Double], inverse: Bool) {
        let n = re.count
        guard n > 1, im.count == n, (n & (n - 1)) == 0 else { return }

        // Bit-reversal permutation
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while (j & bit) != 0 {
                j ^= bit
                bit >>= 1
            }
            j ^= bit
            if i < j {
                re.swapAt(i, j)
                im.swapAt(i, j)
            }
        }

        // Iterative Cooley-Tukey butterflies
        var len = 2
        let sign = inverse ? 1.0 : -1.0
        while len <= n {
            let half = len >> 1
            let ang = sign * (2.0 * Double.pi) / Double(len)
            let wLenRe = cos(ang)
            let wLenIm = sin(ang)
            var start = 0
            while start < n {
                var wRe = 1.0
                var wIm = 0.0
                for k in 0..<half {
                    let i0 = start + k
                    let i1 = i0 + half
                    let uRe = re[i0]
                    let uIm = im[i0]
                    let vRe = re[i1] * wRe - im[i1] * wIm
                    let vIm = re[i1] * wIm + im[i1] * wRe
                    re[i0] = uRe + vRe
                    im[i0] = uIm + vIm
                    re[i1] = uRe - vRe
                    im[i1] = uIm - vIm
                    let nextRe = wRe * wLenRe - wIm * wLenIm
                    wIm = wRe * wLenIm + wIm * wLenRe
                    wRe = nextRe
                }
                start += len
            }
            len <<= 1
        }

        if inverse {
            let invN = 1.0 / Double(n)
            for i in 0..<n {
                re[i] *= invN
                im[i] *= invN
            }
        }
    }

    private static func fft2D(re: inout [Double], im: inout [Double], m: Int, inverse: Bool) {
        guard m > 1, re.count == m * m, im.count == m * m else { return }
        var rowRe = [Double](repeating: 0.0, count: m)
        var rowIm = [Double](repeating: 0.0, count: m)
        for iy in 0..<m {
            let base = iy * m
            for ix in 0..<m {
                rowRe[ix] = re[base + ix]
                rowIm[ix] = im[base + ix]
            }
            fft1D(re: &rowRe, im: &rowIm, inverse: inverse)
            for ix in 0..<m {
                re[base + ix] = rowRe[ix]
                im[base + ix] = rowIm[ix]
            }
        }
        var colRe = [Double](repeating: 0.0, count: m)
        var colIm = [Double](repeating: 0.0, count: m)
        for ix in 0..<m {
            for iy in 0..<m {
                let idx = iy * m + ix
                colRe[iy] = re[idx]
                colIm[iy] = im[idx]
            }
            fft1D(re: &colRe, im: &colIm, inverse: inverse)
            for iy in 0..<m {
                let idx = iy * m + ix
                re[idx] = colRe[iy]
                im[idx] = colIm[iy]
            }
        }
    }

    private static func normalizeNonNegative(_ v: [Double]) -> [Double] {
        var out = [Double](repeating: 0.0, count: v.count)
        var sq = 0.0
        for i in 0..<v.count {
            let p = max(0.0, v[i])
            out[i] = p
            sq += p * p
        }
        if sq <= 1e-30 {
            let inv = 1.0 / sqrt(Double(max(1, v.count)))
            for i in 0..<v.count { out[i] = inv }
            return out
        }
        let inv = 1.0 / sqrt(sq)
        for i in 0..<v.count { out[i] *= inv }
        return out
    }

    private static func fwhmPeriodic1D(_ slice: [Double], length: Double) -> Double {
        let n = slice.count
        guard n >= 4, length > 0.0 else { return .nan }
        var iPeak = 0
        var vPeak = -Double.infinity
        for i in 0..<n where slice[i] > vPeak {
            vPeak = slice[i]
            iPeak = i
        }
        guard vPeak > 1e-18 else { return .nan }
        let half = 0.5 * vPeak
        let h = length / Double(n)

        var stepRight = Double(n) * 0.5
        var prev = vPeak
        for s in 1...(n / 2) {
            let cur = slice[(iPeak + s) % n]
            if cur <= half {
                let denom = max(1e-18, prev - cur)
                stepRight = Double(s - 1) + (prev - half) / denom
                break
            }
            prev = cur
        }

        var stepLeft = Double(n) * 0.5
        prev = vPeak
        for s in 1...(n / 2) {
            let cur = slice[(iPeak - s + n) % n]
            if cur <= half {
                let denom = max(1e-18, prev - cur)
                stepLeft = Double(s - 1) + (prev - half) / denom
                break
            }
            prev = cur
        }

        return min(length, (stepLeft + stepRight) * h)
    }

    /// Minimize Rayleigh quotient `R(v) = v^T S v / ||v||^2` over the non-negative cone `v >= 0, ||v||_2 = 1`
    /// using Barzilai-Borwein Spectral Projected Gradient safeguarded by the strictly decreasing conic step `1/(sMax - r)`.
    public static func minimizeConicRayleigh(
        n: Int,
        sMax: Double,
        maxIters: Int = 45,
        kktTol: Double = 1e-7,
        seeds: [[Double]],
        applyS: ([Double]) -> [Double]
    ) -> (lambda: Double, mode: [Double]) {
        var bestLambda = Double.infinity
        var bestMode = [Double](repeating: 1.0 / sqrt(Double(max(1, n))), count: n)

        for rawSeed in seeds where rawSeed.count == n {
            var v = normalizeNonNegative(rawSeed)
            var sv = applyS(v)
            var r = 0.0
            for i in 0..<n { r += v[i] * sv[i] }

            var grad = [Double](repeating: 0.0, count: n)
            var cand = [Double](repeating: 0.0, count: n)
            var prevEta = 0.0

            for _ in 0..<maxIters {
                let sScale = max(1e-30, abs(sMax), abs(r))
                let eta0 = 1.0 / max(1e-6 * sScale, sMax - r)
                let etaKKT = min(eta0, 1.0 / sScale)
                for i in 0..<n { grad[i] = sv[i] - r * v[i] }

                // Projected-gradient KKT optimality residual
                var sqW0 = 0.0
                for i in 0..<n {
                    let wi = max(0.0, v[i] - etaKKT * grad[i])
                    cand[i] = wi
                    sqW0 += wi * wi
                }
                if sqW0 > 1e-30 {
                    let invW = 1.0 / sqrt(sqW0)
                    var diffSq = 0.0
                    for i in 0..<n {
                        let d = v[i] - cand[i] * invW
                        diffSq += d * d
                    }
                    if sqrt(diffSq) / etaKKT <= kktTol * sScale {
                        break
                    }
                }

                var etaTry = (prevEta > 0.0) ? min(max(prevEta, 0.5 * eta0), 200.0 * eta0) : eta0
                var accepted = false
                var vNext = v
                var svNext = sv
                var rNext = r

                for attempt in 0..<5 {
                    let step = (attempt < 4) ? etaTry : eta0
                    for i in 0..<n { cand[i] = max(0.0, v[i] - step * grad[i]) }
                    let vn = normalizeNonNegative(cand)
                    let svn = applyS(vn)
                    var rn = 0.0
                    for i in 0..<n { rn += vn[i] * svn[i] }
                    if rn <= r - 1e-13 * sScale || attempt == 4 {
                        vNext = vn
                        svNext = svn
                        rNext = rn
                        accepted = true
                        break
                    }
                    etaTry *= 0.45
                }
                if !accepted { break }

                var num = 0.0
                var den = 0.0
                for i in 0..<n {
                    let dv = vNext[i] - v[i]
                    let dg = (svNext[i] - rNext * vNext[i]) - grad[i]
                    num += dv * dv
                    den += dv * dg
                }
                prevEta = (den > 1e-30 * max(1e-30, num) && (num / den).isFinite) ? (num / den) : eta0

                let improved = (r - rNext) > 1e-12 * sScale
                v = vNext
                sv = svNext
                r = rNext
                if !improved && prevEta <= eta0 * 1.1 { break }
            }

            if r < bestLambda {
                bestLambda = r
                bestMode = v
            }
        }
        return (bestLambda, bestMode)
    }

    /// Minimize Rayleigh quotient `R(v) = v^T S v / ||v||^2` over a per-node mixed cone
    /// `coneKind[i] == 0` (`v_i = 0`), `1` (`v_i >= 0`), `2` (`v_i in R`), `||v||_2 = 1`,
    /// screening all candidate seeds with 5 SPG steps then polishing the top 2 seeds for `maxIters`.
    public static func minimizeGeneralConicRayleigh(
        n: Int,
        coneKind: [UInt8],
        sMax: Double,
        maxIters: Int = 40,
        kktTol: Double = 1e-7,
        seeds: [[Double]],
        applyS: ([Double]) -> [Double]
    ) -> (lambda: Double, mode: [Double]) {
        guard n > 0, coneKind.count == n else { return (.infinity, []) }
        func projectNormalize(_ raw: [Double]) -> [Double]? {
            var out = [Double](repeating: 0.0, count: n)
            var sq = 0.0
            for i in 0..<n {
                let x: Double
                switch coneKind[i] {
                case 0: x = 0.0
                case 1: x = max(0.0, raw[i])
                default: x = raw[i]
                }
                out[i] = x
                sq += x * x
            }
            if sq <= 1e-30 {
                // Uniform fallback inside active cone
                var fallbackSq = 0.0
                for i in 0..<n where coneKind[i] != 0 {
                    out[i] = 1.0
                    fallbackSq += 1.0
                }
                guard fallbackSq > 0.0 else { return nil }
                let inv = 1.0 / sqrt(fallbackSq)
                for i in 0..<n { out[i] *= inv }
                return out
            }
            let inv = 1.0 / sqrt(sq)
            for i in 0..<n { out[i] *= inv }
            return out
        }

        func runSPG(initial: [Double], iters: Int) -> (lambda: Double, mode: [Double]) {
            var v = initial
            var sv = applyS(v)
            var r = 0.0
            for i in 0..<n { r += v[i] * sv[i] }

            var grad = [Double](repeating: 0.0, count: n)
            var cand = [Double](repeating: 0.0, count: n)
            var prevEta = 0.0

            for _ in 0..<iters {
                let sScale = max(1e-30, abs(sMax), abs(r))
                let eta0 = 1.0 / max(1e-6 * sScale, sMax - r)
                let etaKKT = min(eta0, 1.0 / sScale)
                for i in 0..<n { grad[i] = sv[i] - r * v[i] }

                // Projected-gradient KKT optimality residual
                var sqW0 = 0.0
                for i in 0..<n {
                    let raw = v[i] - etaKKT * grad[i]
                    let wi: Double
                    switch coneKind[i] {
                    case 0: wi = 0.0
                    case 1: wi = max(0.0, raw)
                    default: wi = raw
                    }
                    cand[i] = wi
                    sqW0 += wi * wi
                }
                if sqW0 > 1e-30 {
                    let invW = 1.0 / sqrt(sqW0)
                    var diffSq = 0.0
                    for i in 0..<n {
                        let d = v[i] - cand[i] * invW
                        diffSq += d * d
                    }
                    if sqrt(diffSq) / etaKKT <= kktTol * sScale {
                        break
                    }
                }

                var etaTry = (prevEta > 0.0) ? min(max(prevEta, 0.5 * eta0), 200.0 * eta0) : eta0
                var accepted = false
                var vNext = v
                var svNext = sv
                var rNext = r

                for attempt in 0..<5 {
                    let step = (attempt < 4) ? etaTry : eta0
                    for i in 0..<n { cand[i] = v[i] - step * grad[i] }
                    guard let vn = projectNormalize(cand) else { break }
                    let svn = applyS(vn)
                    var rn = 0.0
                    for i in 0..<n { rn += vn[i] * svn[i] }
                    if rn <= r - 1e-13 * sScale || attempt == 4 {
                        vNext = vn
                        svNext = svn
                        rNext = rn
                        accepted = true
                        break
                    }
                    etaTry *= 0.45
                }
                if !accepted { break }

                var num = 0.0
                var den = 0.0
                for i in 0..<n {
                    let dv = vNext[i] - v[i]
                    let dg = (svNext[i] - rNext * vNext[i]) - grad[i]
                    num += dv * dv
                    den += dv * dg
                }
                prevEta = (den > 1e-30 * max(1e-30, num) && (num / den).isFinite) ? (num / den) : eta0

                let improved = (r - rNext) > 1e-12 * sScale
                v = vNext
                sv = svNext
                r = rNext
                if !improved && prevEta <= eta0 * 1.1 { break }
            }
            return (r, v)
        }

        var screened: [(lambda: Double, mode: [Double])] = []
        screened.reserveCapacity(seeds.count)
        let screenIters = min(5, max(1, maxIters / 4))
        for rawSeed in seeds where rawSeed.count == n {
            guard let v0 = projectNormalize(rawSeed) else { continue }
            screened.append(runSPG(initial: v0, iters: screenIters))
        }
        if screened.isEmpty {
            guard let vFallback = projectNormalize([Double](repeating: 1.0, count: n)) else {
                return (.infinity, [Double](repeating: 0.0, count: n))
            }
            return runSPG(initial: vFallback, iters: maxIters)
        }
        screened.sort { $0.lambda < $1.lambda }

        let remainIters = max(1, maxIters - screenIters)
        var best = screened[0]
        let polishCount = min(2, screened.count)
        for idx in 0..<polishCount {
            let polished = runSPG(initial: screened[idx].mode, iters: remainIters)
            if polished.lambda < best.lambda {
                best = polished
            }
        }
        return best
    }

    /// Evaluate the exact unilateral conic second-variation infimum `min_{delta_alpha >= 0, ||delta_alpha||=1} F_2[delta_alpha]`
    /// including the strictly positive homogeneous zero-mode penalty `S(0) = H_aa(0) > 0`.
    public static func evalUnilateralConicMin(
        state: HomogeneousPointState,
        hasFinite: Bool,
        safeEll: Double,
        lambdaRef: Double,
        thetaRef: Double,
        domainSize: (Double, Double)? = nil,
        latticeRayPeriod: Double? = nil,
        grid2DSize: Int = 32,
        maxIters: Int = 45
    ) -> (lambdaCone: Double, fwhmWidth: Double) {
        if state.isBelowAT1Threshold {
            return (max(1e-30, state.hAA0), .nan)
        }
        if !hasFinite && domainSize == nil {
            if state.subVoigtWeighted != nil {
                return (state.evalZeroPlusSchur(theta: thetaRef), .infinity)
            }
            let qSearch = findMinSchurAlongRay(state: state, theta: thetaRef, qMin: 1e-4 / safeEll, qMax: 25.0 / safeEll)
            return (qSearch.schurMin, .infinity)
        }

        let ct = cos(thetaRef)
        let st = sin(thetaRef)
        let validLam = (lambdaRef.isFinite && lambdaRef > 1e-4) ? lambdaRef : (8.0 * safeEll)

        var bestLam = Double.infinity
        var bestWidth = Double.nan

        // 1. High-resolution 1D ray conic solver along thetaRef (unbounded domain or admissible reciprocal-lattice ray)
        let runBlock1: Bool
        let l1Box: Double
        let ratio1DBox: Double
        if domainSize == nil {
            runBlock1 = true
            l1Box = max(2.5 * validLam, min(4.0 * validLam, 20.0 * safeEll))
            ratio1DBox = 1.0
        } else if !hasFinite, let domBox = domainSize {
            if let period = latticeRayPeriod, period.isFinite, period > 1e-6 {
                runBlock1 = true
                l1Box = min(period, 36.0 * safeEll)
                ratio1DBox = l1Box / max(1e-9, period)
            } else if abs(st) < 1e-4 || abs(ct) < 1e-4 {
                runBlock1 = true
                let domAxisLen = (abs(ct) >= abs(st)) ? domBox.0 : domBox.1
                l1Box = min(domAxisLen, 36.0 * safeEll)
                ratio1DBox = l1Box / max(1e-9, domAxisLen)
            } else {
                runBlock1 = false
                l1Box = 1.0
                ratio1DBox = 1.0
            }
        } else {
            runBlock1 = false
            l1Box = 1.0
            ratio1DBox = 1.0
        }

        if runBlock1 {
            let n1 = (hasFinite && 2.5 * validLam > 36.0 * safeEll) ? 256 : ((grid2DSize <= 16) ? 64 : 128)
            let l1 = l1Box
            let ratio1D = ratio1DBox
            var s1D = [Double](repeating: 0.0, count: n1)
            var sMax1 = -Double.infinity
            for k in 0..<n1 {
                let mk = (k <= n1 / 2) ? k : (k - n1)
                let q = (2.0 * Double.pi * Double(mk)) / l1
                let sv = state.evalSchurAndDetA(qx: q * ct, qy: q * st).schur
                s1D[k] = sv
                if sv > sMax1 { sMax1 = sv }
            }
            if ratio1D < 1.0 - 1e-9 && n1 > 1 {
                s1D[0] = ratio1D * state.hAA0 + (1.0 - ratio1D) * min(state.hAA0, s1D[1])
                sMax1 = max(sMax1, s1D[0])
            }

            let dx1 = l1 / Double(n1)
            let w0 = max(1.5 * dx1, (!hasFinite && domainSize != nil) ? min(safeEll * 1.1, 0.18 * l1) : min(safeEll, 0.18 * validLam))
            let qW = (!hasFinite && domainSize != nil) ? ((2.0 * Double.pi) / max(1e-4, l1)) : ((2.0 * Double.pi) / validLam)
            var seedG = [Double](repeating: 0.0, count: n1)
            var seedC = [Double](repeating: 0.0, count: n1)
            for i in 0..<n1 {
                let x = (Double(i) + 0.5) * (l1 / Double(n1)) - 0.5 * l1
                seedG[i] = exp(-0.5 * (x * x) / (w0 * w0))
                seedC[i] = max(0.0, cos(qW * x))
            }

            var im1 = [Double](repeating: 0.0, count: n1)
            let res1D = minimizeConicRayleigh(n: n1, sMax: sMax1, maxIters: maxIters, seeds: [seedG, seedC]) { v in
                var re = v
                for k in 0..<n1 { im1[k] = 0.0 }
                fft1D(re: &re, im: &im1, inverse: false)
                for k in 0..<n1 {
                    let sk = s1D[k]
                    re[k] *= sk
                    im1[k] *= sk
                }
                fft1D(re: &re, im: &im1, inverse: true)
                return re
            }
            bestLam = res1D.lambda
            bestWidth = fwhmPeriodic1D(res1D.mode, length: l1)
        }

        // 2. 2D periodic-torus conic solver (16x16 coarse, 32x32 fine)
        let m = (grid2DSize <= 16) ? 16 : 32
        let n2 = m * m
        let lDefault = max(2.0 * validLam, min(3.5 * validLam, 12.0 * safeEll))
        let lx: Double
        let ly: Double
        if !hasFinite, let domBox = domainSize {
            lx = min(domBox.0, 24.0 * safeEll)
            ly = min(domBox.1, 24.0 * safeEll)
        } else {
            lx = domainSize?.0 ?? lDefault
            ly = domainSize?.1 ?? lDefault
        }
        var s2D = [Double](repeating: 0.0, count: n2)
        var sMax2 = -Double.infinity
        for ky in 0..<m {
            let my = (ky <= m / 2) ? ky : (ky - m)
            let qy = (2.0 * Double.pi * Double(my)) / ly
            let row = ky * m
            for kx in 0..<m {
                let mx = (kx <= m / 2) ? kx : (kx - m)
                let qx = (2.0 * Double.pi * Double(mx)) / lx
                let sv = state.evalSchurAndDetA(qx: qx, qy: qy).schur
                s2D[row + kx] = sv
                if sv > sMax2 { sMax2 = sv }
            }
        }
        if !hasFinite, let domBox = domainSize, (lx < domBox.0 - 1e-9 || ly < domBox.1 - 1e-9) {
            let subRatio = (lx * ly) / max(1e-9, domBox.0 * domBox.1)
            let qZeroLim = (state.subVoigtWeighted != nil)
                ? state.evalZeroPlusSchur(theta: thetaRef)
                : findMinSchurAlongRay(state: state, theta: thetaRef, qMin: 1e-4 / safeEll, qMax: 25.0 / safeEll).schurMin
            s2D[0] = subRatio * state.hAA0 + (1.0 - subRatio) * min(state.hAA0, qZeroLim)
            sMax2 = s2D.max() ?? max(sMax2, s2D[0])
        }

        let h2Max = max(lx, ly) / Double(m)
        let w2 = max(1.5 * h2Max, min(safeEll, 0.18 * min(lx, ly)))
        let lam2Seed = (!hasFinite && domainSize != nil) ? min(lx, ly) : min(validLam, min(lx, ly))
        let qC2 = (2.0 * Double.pi) / max(1e-4, lam2Seed)
        var s2Spot = [Double](repeating: 0.0, count: n2)
        var s2Band = [Double](repeating: 0.0, count: n2)
        var s2Sq = [Double](repeating: 0.0, count: n2)
        for iy in 0..<m {
            let dy = (Double(iy) + 0.5) * (ly / Double(m)) - 0.5 * ly
            let row = iy * m
            for ix in 0..<m {
                let dx = (Double(ix) + 0.5) * (lx / Double(m)) - 0.5 * lx
                let idx = row + ix
                let u = dx * ct + dy * st
                let vOrtho = -dx * st + dy * ct
                s2Spot[idx] = exp(-0.5 * (dx * dx + dy * dy) / (w2 * w2))
                s2Band[idx] = exp(-0.5 * (u * u) / (w2 * w2))
                s2Sq[idx] = max(0.0, cos(qC2 * u) + cos(qC2 * vOrtho))
            }
        }

        var im2 = [Double](repeating: 0.0, count: n2)
        let res2D = minimizeConicRayleigh(n: n2, sMax: sMax2, maxIters: maxIters, seeds: [s2Spot, s2Band, s2Sq]) { v in
            var re = v
            for k in 0..<n2 { im2[k] = 0.0 }
            fft2D(re: &re, im: &im2, m: m, inverse: false)
            for k in 0..<n2 {
                let sk = s2D[k]
                re[k] *= sk
                im2[k] *= sk
            }
            fft2D(re: &re, im: &im2, m: m, inverse: true)
            return re
        }

        if res2D.lambda < bestLam {
            bestLam = res2D.lambda
            var ixP = 0, iyP = 0, vP = -Double.infinity
            for iy in 0..<m {
                for ix in 0..<m {
                    let val = res2D.mode[iy * m + ix]
                    if val > vP { vP = val; ixP = ix; iyP = iy }
                }
            }
            let sliceX = (0..<m).map { res2D.mode[iyP * m + $0] }
            let sliceY = (0..<m).map { res2D.mode[$0 * m + ixP] }
            let wx = fwhmPeriodic1D(sliceX, length: lx)
            let wy = fwhmPeriodic1D(sliceY, length: ly)
            bestWidth = min(wx.isFinite ? wx : lx, wy.isFinite ? wy : ly)
        }

        return (bestLam, bestWidth)
    }

    /// Minimum Schur complement over non-zero admissible discrete Fourier modes `(mx, my) != (0, 0)`
    /// on the mirror-extended periodic box `(lxEff, lyEff)` (where `L_eff = L` for periodic BC and `2*L` for Dirichlet/Natural).
    private static func minDiscreteLatticeSchur(
        state: HomogeneousPointState,
        lxEff: Double,
        lyEff: Double
    ) -> (schurMin: Double, qMag: Double, theta: Double) {
        if state.isBelowAT1Threshold {
            return (max(1e-30, state.hAA0), 0.0, 0.0)
        }
        let invX = (2.0 * Double.pi) / max(1e-6, lxEff)
        let invY = (2.0 * Double.pi) / max(1e-6, lyEff)
        var bestS = Double.infinity
        var bestQ = 0.0
        var bestTheta = 0.0
        for mx in 0...32 {
            let myStart = (mx == 0) ? 1 : -32
            let qx = Double(mx) * invX
            for my in myStart...32 {
                let qy = Double(my) * invY
                let sv = state.evalSchurAndDetA(qx: qx, qy: qy).schur
                if sv < bestS {
                    bestS = sv
                    bestQ = hypot(qx, qy)
                    var th = atan2(qy, qx)
                    if th < 0.0 { th += Double.pi }
                    if th >= Double.pi { th -= Double.pi }
                    bestTheta = th
                }
            }
        }
        return (bestS, bestQ, bestTheta)
    }

    /// Compute the complete instability threshold, optional unilateral (`delta_alpha >= 0`) limit, fastest-growing mode,
    /// and `(qx, qy)` growth-rate map. AT1 is always treated as irreversible (`alpha_dot >= 0`).
    /// Pass `bilayerSubstrate` to use the exact 5-DOF deformable film-interface-substrate Schur complement (`K_eff(q)`).
    public static func computeStabilityMap(
        material: ElasticMaterial2D,
        pfKind: PhaseFieldModelKind,
        damageLaw: CompiledDamageLaw? = nil,
        gc: Double,
        ell: Double,
        kRes: Double,
        kFound: Double,
        e0: (Double, Double, Double),
        overdrive: Double = 0.03,
        gridN: Int = 65,
        irreversible: Bool = false,
        irreversibilityMode: PhaseFieldIrreversibilityMode = .monotoneEverywhere,
        crackLockThreshold: Double = 0.95,
        domainSize: (Double, Double)? = nil,
        finiteDomain: (lx: Double, ly: Double, bcX: EdgeBC2D, bcY: EdgeBC2D)? = nil,
        bilayerSubstrate: J2SubstrateMaterial2D? = nil
    ) -> PhaseFieldGrowthRateMap2D {
        let safeGridN = max(17, min(129, gridN))
        let safeEll = max(1e-5, ell)
        let safeGc = max(1e-8, gc)
        let law = damageLaw ?? CompiledDamageLaw.resolve(
            config: .standardQuadratic, pfKind: pfKind, youngE: material.youngE, gc: safeGc, ell: safeEll
        )
        let hasFoundation = kFound > 1e-12
        let isBilayer = (bilayerSubstrate != nil && hasFoundation)
        let effectiveIrreversible = law.requiresIrreversibility ? true : irreversible

        // Characteristic wavenumber scale: q_char ~ (k_found / (C * ell^2))^(1/4), plus bilayer shear-lag scale q_lag
        let psiUnit = max(1e-14, material.evaluate(e11: e0.0, e22: e0.1, g12: e0.2).psiPlus)
        let cScale = max(1e-8, material.youngE)
        let qChar: Double
        let qLag: Double
        if hasFoundation {
            qChar = pow(kFound / (cScale * safeEll * safeEll), 0.25)
            if let sub = bilayerSubstrate {
                qLag = sqrt(kFound / max(1e-12, sub.thicknessRatio * sub.youngE) + kFound / cScale)
            } else {
                qLag = 0.0
            }
        } else {
            qChar = 1.0 / max(0.05, safeEll * 4.0)
            qLag = 0.0
        }
        let qSearchMin = isBilayer
            ? max(1e-5, min(0.01 * min(qChar, max(1e-6, qLag)), 1e-3 / safeEll))
            : (hasFoundation ? max(1e-4, 0.02 * qChar) : max(1e-4, 0.01 / safeEll))
        let qLagMax = hasFoundation ? sqrt(kFound / cScale) : 0.0
        let qSearchMax = max(qSearchMin * 50.0, 25.0 * max(qChar, qLagMax, 1.0 / safeEll))

        func domainBox() -> (Double, Double)? {
            if let ds = domainSize { return ds }
            guard let fd = finiteDomain else { return nil }
            let lxEff = (fd.bcX == .periodic) ? max(1e-4, fd.lx) : (2.0 * max(1e-4, fd.lx))
            let lyEff = (fd.bcY == .periodic) ? max(1e-4, fd.ly) : (2.0 * max(1e-4, fd.ly))
            return (lxEff, lyEff)
        }
        let fixedConicDomainNoFoundation: (Double, Double)? = (!hasFoundation) ? domainBox() : nil

        // Characteristic homogeneous strain scale & elastic nucleation threshold mu_e for any (g, w)
        let psiThresh = law.elasticThresholdPsi(gc: safeGc, ell: safeEll)
        if !psiThresh.isFinite {
            return PhaseFieldGrowthRateMap2D(
                gridN: safeGridN, qMax: max(1e-3, max(qChar, qLag) * 2.0),
                sigmaGrid: [Double](repeating: -1.0, count: safeGridN * safeGridN),
                muElasticThreshold: .infinity,
                muThreshold: .nan,
                muUnilateral: .nan, lambdaUnilateral: .nan, widthUnilateral: .nan, irreversible: effectiveIrreversible,
                muEval: .nan,
                qThreshold: .nan, lambdaThreshold: .nan, angleThresholdDeg: 0.0,
                qGrowth: .nan, lambdaGrowth: .nan, angleGrowthDeg: 0.0,
                maxGrowthRate: .nan, hasFiniteWavelength: hasFoundation,
                isOriented: false, zenerRatio: material.zenerRatio, peakSpots: [],
                isBilayer: isBilayer, substrateYielded: false
            )
        }
        let muElastic = (psiThresh > 0.0) ? sqrt(psiThresh / psiUnit) : 0.0
        let muScale = max(muElastic, sqrt(safeGc / max(1e-18, law.cw * safeEll * psiUnit)))
        let muStart: Double = (muElastic > 0.0) ? (muElastic * (1.0 + 1e-7)) : (1e-3 * muScale)

        func effectiveCScale(for st: HomogeneousPointState) -> Double {
            let gFloor = max(1e-6, st.g0)
            return hasFoundation ? max(qSearchMax, 12.0 * sqrt(kFound / (gFloor * cScale))) : qSearchMax
        }

        func minContinuumSchurAt(_ mu: Double, nAngles: Int = 90, nRadii: Int = 64) -> (st: HomogeneousPointState, res: (schurMin: Double, qMag: Double, theta: Double), isTypeI: Bool) {
            let st = HomogeneousPointState(
                mu: mu, material: material, pfKind: pfKind, damageLaw: law, gc: safeGc, ell: safeEll,
                kRes: kRes, kFound: kFound, e0: e0, bilayerSubstrate: bilayerSubstrate
            )
            if !hasFoundation, let dom = fixedConicDomainNoFoundation {
                let disc = minDiscreteLatticeSchur(state: st, lxEff: dom.0, lyEff: dom.1)
                return (st, disc, false)
            }
            let qHi = effectiveCScale(for: st)
            var r = findMinSchur(state: st, qMin: qSearchMin, qMax: qHi, nAngles: nAngles, nRadii: nRadii)
            var typeI = hasFoundation
            if isBilayer {
                let zp = st.minZeroPlusSchur(nAngles: nAngles)
                let tolRel = 1e-10 * max(1e-18, abs(st.hAA0))
                typeI = (r.qMag > 1.05 * qSearchMin) && (r.schurMin < zp.schurMin - tolRel)
                if zp.schurMin < r.schurMin {
                    r = (zp.schurMin, 0.0, zp.theta)
                }
            }
            return (st, r, typeI)
        }

        // Bracket first crossing S_min(mu) = 0 using logarithmic/geometric sweep
        var muLo = muStart
        let rLo = minContinuumSchurAt(muLo)
        var muHi = muLo
        var bracketFound = false

        if rLo.res.schurMin <= 0.0 {
            // Already unstable right at muStart (typical for AT1 immediately at mu_e)
            muHi = muLo
            bracketFound = true
        } else {
            var probe = max(muStart * 1.05, 0.05 * muScale)
            for _ in 0..<80 {
                let r = minContinuumSchurAt(probe)
                if r.res.schurMin <= 0.0 {
                    muHi = probe
                    bracketFound = true
                    break
                }
                muLo = probe
                probe *= 1.18
                if probe > 500.0 * muScale { break }
            }
        }

        guard bracketFound else {
            return PhaseFieldGrowthRateMap2D(
                gridN: safeGridN, qMax: max(1e-3, max(qChar, qLag) * 2.0),
                sigmaGrid: [Double](repeating: -1.0, count: safeGridN * safeGridN),
                muElasticThreshold: muElastic,
                muThreshold: .nan,
                muUnilateral: .nan, lambdaUnilateral: .nan, widthUnilateral: .nan, irreversible: effectiveIrreversible,
                muEval: .nan,
                qThreshold: .nan, lambdaThreshold: .nan, angleThresholdDeg: 0.0,
                qGrowth: .nan, lambdaGrowth: .nan, angleGrowthDeg: 0.0,
                maxGrowthRate: .nan, hasFiniteWavelength: hasFoundation,
                isOriented: false, zenerRatio: material.zenerRatio, peakSpots: [],
                isBilayer: isBilayer, substrateYielded: rLo.st.substrateYielded
            )
        }

        // Bisect to high accuracy for muThreshold (rate bifurcation epsilon_b)
        var muThreshold: Double
        if muHi > muLo {
            var a = muLo
            var b = muHi
            for _ in 0..<42 {
                let mid = 0.5 * (a + b)
                let rm = minContinuumSchurAt(mid)
                if rm.res.schurMin <= 0.0 {
                    b = mid
                } else {
                    a = mid
                }
                if (b - a) <= 1e-10 * max(1e-12, abs(b)) { break }
            }
            muThreshold = b
        } else {
            muThreshold = muHi
        }

        let safeOverdrive = max(1e-4, min(0.5, overdrive))
        let stThreshCont = minContinuumSchurAt(muThreshold, nAngles: 180, nRadii: 96)
        var stThresh = stThreshCont.st
        var resThresh = stThreshCont.res
        let hasFinite: Bool = isBilayer ? stThreshCont.isTypeI : hasFoundation
        let effectiveConicDomain: (Double, Double)? = (!hasFinite) ? domainBox() : nil

        // If a deformable bilayer is Type-II (q -> 0+ wins) on a finite domain, recompute muThreshold on the discrete reciprocal lattice
        if isBilayer && !hasFinite, let dom = effectiveConicDomain {
            func discSchurAt(_ mu: Double) -> (st: HomogeneousPointState, res: (schurMin: Double, qMag: Double, theta: Double)) {
                let st = HomogeneousPointState(
                    mu: mu, material: material, pfKind: pfKind, damageLaw: law, gc: safeGc, ell: safeEll,
                    kRes: kRes, kFound: kFound, e0: e0, bilayerSubstrate: bilayerSubstrate
                )
                return (st, minDiscreteLatticeSchur(state: st, lxEff: dom.0, lyEff: dom.1))
            }
            var dLo = muThreshold * (1.0 - 1e-6)
            var dHi = muThreshold
            let rD0 = discSchurAt(dHi)
            var foundDisc = rD0.res.schurMin <= 0.0
            if !foundDisc {
                dLo = dHi
                var probe = max(dHi * 1.05, muStart * 1.05)
                for _ in 0..<60 {
                    if discSchurAt(probe).res.schurMin <= 0.0 {
                        dHi = probe
                        foundDisc = true
                        break
                    }
                    dLo = probe
                    probe *= 1.15
                    if probe > 500.0 * muScale { break }
                }
            }
            if foundDisc {
                if dHi > dLo {
                    var a = dLo, b = dHi
                    for _ in 0..<36 {
                        let mid = 0.5 * (a + b)
                        if discSchurAt(mid).res.schurMin <= 0.0 { b = mid } else { a = mid }
                        if (b - a) <= 1e-10 * max(1e-12, abs(b)) { break }
                    }
                    muThreshold = b
                } else {
                    muThreshold = dHi
                }
                let fin = discSchurAt(muThreshold)
                stThresh = fin.st
                resThresh = fin.res
            }
        }

        let qThresh = hasFinite ? resThresh.qMag : 0.0
        let lambdaThresh = (hasFinite && qThresh > 1e-9) ? (2.0 * Double.pi / qThresh) : .infinity

        // When irreversibility (alpha_dot >= 0) is active, compute unilateral stability limit muUnilateral (epsilon_s >= epsilon_b)
        // where F_2[delta_alpha; mu] <= 0 first admits a non-negative perturbation delta_alpha(x) >= 0 despite S(0) > 0.
        var muUnilateral = Double.nan
        var lambdaUnilateral = Double.nan
        var widthUnilateral = Double.nan
        if effectiveIrreversible {
            if !law.requiresIrreversibility && irreversibilityMode == .crackSetThreshold && stThresh.alpha0 > 1e-6 && stThresh.alpha0 < crackLockThreshold - 1e-6 {
                // Interior crack-set mode is unconstrained/bilateral around alpha_0(mu_b) until alpha >= crackLockThreshold
                muUnilateral = muThreshold
                lambdaUnilateral = lambdaThresh
                widthUnilateral = .nan
            } else if !hasFinite && effectiveConicDomain == nil {
                muUnilateral = muThreshold
                lambdaUnilateral = .infinity
                widthUnilateral = .infinity
            } else {
                let lamRef = lambdaThresh.isFinite ? lambdaThresh : (8.0 * safeEll)
                let latticePeriod: Double? = (!hasFinite && effectiveConicDomain != nil && resThresh.qMag > 1e-9)
                    ? (2.0 * Double.pi / resThresh.qMag)
                    : nil
                func classifyState(_ st: HomogeneousPointState) -> (hasFinite: Bool, theta: Double, qDom: Double, domain: (Double, Double)?, latticePeriod: Double?) {
                    let qHi = effectiveCScale(for: st)
                    if isBilayer {
                        let rCont = findMinSchur(state: st, qMin: qSearchMin, qMax: qHi, nAngles: 72, nRadii: 32)
                        let zp = st.minZeroPlusSchur(nAngles: 72)
                        let tolRel = 1e-10 * max(1e-18, abs(st.hAA0))
                        let stIsTypeI = (rCont.qMag > 1.05 * qSearchMin) && (rCont.schurMin < zp.schurMin - tolRel)
                        if stIsTypeI {
                            let ray = findMinSchurAlongRay(state: st, theta: rCont.theta, qMin: qSearchMin, qMax: qHi)
                            return (true, rCont.theta, ray.qMag, nil, nil)
                        } else {
                            let domBox = domainBox()
                            if let domBox {
                                let disc = minDiscreteLatticeSchur(state: st, lxEff: domBox.0, lyEff: domBox.1)
                                let lp = (disc.qMag > 1e-9) ? (2.0 * Double.pi / disc.qMag) : nil
                                return (false, disc.theta, disc.qMag, domBox, lp)
                            }
                            return (false, zp.theta, 0.0, nil, nil)
                        }
                    } else {
                        var thetaUse = resThresh.theta
                        if !hasFinite, let dom = effectiveConicDomain {
                            let disc = minDiscreteLatticeSchur(state: st, lxEff: dom.0, lyEff: dom.1)
                            thetaUse = disc.theta
                            let lp = (disc.qMag > 1e-9) ? (2.0 * Double.pi / disc.qMag) : nil
                            return (false, thetaUse, disc.qMag, dom, lp)
                        }
                        let domRay = findMinSchurAlongRay(state: st, theta: thetaUse, qMin: qSearchMin, qMax: qHi)
                        return (hasFinite, thetaUse, domRay.qMag, effectiveConicDomain, latticePeriod)
                    }
                }

                func evalConeAt(_ mu: Double, fine: Bool) -> (lambdaCone: Double, fwhmWidth: Double, qDominant: Double, hasFinite: Bool) {
                    let st = HomogeneousPointState(
                        mu: mu, material: material, pfKind: pfKind, damageLaw: law, gc: safeGc, ell: safeEll,
                        kRes: kRes, kFound: kFound, e0: e0, bilayerSubstrate: bilayerSubstrate
                    )
                    let cls = classifyState(st)
                    let lamDom = (cls.qDom > 1e-9 && cls.hasFinite) ? (2.0 * Double.pi / cls.qDom) : lamRef
                    let cone = evalUnilateralConicMin(
                        state: st, hasFinite: cls.hasFinite, safeEll: safeEll,
                        lambdaRef: lamDom, thetaRef: cls.theta, domainSize: cls.domain,
                        latticeRayPeriod: cls.latticePeriod,
                        grid2DSize: fine ? 32 : 16, maxIters: fine ? 42 : 28
                    )
                    return (cone.lambdaCone, cone.fwhmWidth, cls.qDom, cls.hasFinite)
                }

                let useFine = (effectiveConicDomain != nil)
                let cThresh = evalConeAt(muThreshold, fine: useFine)
                if cThresh.lambdaCone <= 0.0 {
                    muUnilateral = muThreshold
                    lambdaUnilateral = (cThresh.hasFinite && cThresh.qDominant > 1e-9) ? (2.0 * Double.pi / cThresh.qDominant) : .infinity
                    widthUnilateral = cThresh.fwhmWidth
                } else {
                    var a = muThreshold
                    var probe = muThreshold * 1.04
                    var b = Double.nan
                    var fwhmB = Double.nan
                    for _ in 0..<45 {
                        let cp = evalConeAt(probe, fine: useFine)
                        if cp.lambdaCone <= 0.0 {
                            b = probe
                            fwhmB = cp.fwhmWidth
                            break
                        }
                        a = probe
                        probe *= 1.14
                        if probe > 500.0 * muScale { break }
                    }
                    if b.isFinite {
                        for _ in 0..<14 {
                            let mid = 0.5 * (a + b)
                            let cm = evalConeAt(mid, fine: useFine)
                            if cm.lambdaCone <= 0.0 {
                                b = mid
                                fwhmB = cm.fwhmWidth
                            } else {
                                a = mid
                            }
                            if (b - a) <= 1e-5 * max(1e-12, abs(b)) { break }
                        }
                        if !useFine {
                            var aF = max(muThreshold, a * 0.985)
                            var bF = b * 1.015
                            var cBF = evalConeAt(bF, fine: true)
                            for _ in 0..<4 where cBF.lambdaCone > 0.0 {
                                aF = bF
                                bF *= 1.03
                                cBF = evalConeAt(bF, fine: true)
                            }
                            if cBF.lambdaCone <= 0.0 {
                                b = bF
                                fwhmB = cBF.fwhmWidth
                                for _ in 0..<6 {
                                    let mid = 0.5 * (aF + b)
                                    let cm = evalConeAt(mid, fine: true)
                                    if cm.lambdaCone <= 0.0 {
                                        b = mid
                                        fwhmB = cm.fwhmWidth
                                    } else {
                                        aF = mid
                                    }
                                    if (b - aF) <= 1e-5 * max(1e-12, abs(b)) { break }
                                }
                            }
                        }
                        muUnilateral = b
                        widthUnilateral = fwhmB
                        let stUni = HomogeneousPointState(
                            mu: b, material: material, pfKind: pfKind, damageLaw: law, gc: safeGc, ell: safeEll,
                            kRes: kRes, kFound: kFound, e0: e0, bilayerSubstrate: bilayerSubstrate
                        )
                        let clsUni = classifyState(stUni)
                        lambdaUnilateral = (clsUni.hasFinite && clsUni.qDom > 1e-9) ? (2.0 * Double.pi / clsUni.qDom) : .infinity
                    } else {
                        muUnilateral = .infinity
                        lambdaUnilateral = .infinity
                        widthUnilateral = .nan
                    }
                }
            }
        }

        // Evaluate growth-rate map sigma(q) at muEval = (1 + overdrive) * activeThreshold,
        // clamping inside the unstable window when AT1 restabilizes at high strain on stiff substrates.
        let activeThresh = (effectiveIrreversible && muUnilateral.isFinite) ? muUnilateral : muThreshold
        func evalStateAndMinSchur(_ muVal: Double) -> (
            st: HomogeneousPointState,
            qHi: Double,
            res: (schurMin: Double, qMag: Double, theta: Double),
            isTypeI: Bool
        ) {
            let st = HomogeneousPointState(
                mu: muVal, material: material, pfKind: pfKind, damageLaw: law, gc: safeGc, ell: safeEll,
                kRes: kRes, kFound: kFound, e0: e0, bilayerSubstrate: bilayerSubstrate
            )
            let qHi = effectiveCScale(for: st)
            if !hasFoundation, let dom = fixedConicDomainNoFoundation {
                let res = minDiscreteLatticeSchur(state: st, lxEff: dom.0, lyEff: dom.1)
                return (st, qHi, res, false)
            }
            var res = findMinSchur(state: st, qMin: qSearchMin, qMax: qHi, nAngles: 180, nRadii: 96)
            var evalTypeI = hasFinite
            if isBilayer {
                let zp = st.minZeroPlusSchur(nAngles: 180)
                let tolRel = 1e-10 * max(1e-18, abs(st.hAA0))
                evalTypeI = (res.qMag > 1.05 * qSearchMin) && (res.schurMin < zp.schurMin - tolRel)
                if !evalTypeI {
                    if let dom = domainBox() {
                        res = minDiscreteLatticeSchur(state: st, lxEff: dom.0, lyEff: dom.1)
                    } else if zp.schurMin <= res.schurMin {
                        res = (zp.schurMin, 0.0, zp.theta)
                    } else {
                        res = (res.schurMin, 0.0, res.theta)
                    }
                }
            }
            return (st, qHi, res, evalTypeI)
        }

        var muEval = activeThresh * (1.0 + safeOverdrive)
        var evalCur = evalStateAndMinSchur(muEval)
        let hScaleThresh = max(1e-18, abs(stThresh.hAA0))
        if evalCur.res.schurMin >= -1e-12 * hScaleThresh {
            let fallbackFracs = [0.25 * safeOverdrive, 0.05 * safeOverdrive, 1e-3, 1e-4, 1e-5, 0.0]
            for frac in fallbackFracs {
                let muCand = muThreshold * (1.0 + frac)
                let cand = evalStateAndMinSchur(muCand)
                if cand.res.schurMin < evalCur.res.schurMin {
                    muEval = muCand
                    evalCur = cand
                }
                if evalCur.res.schurMin < -1e-9 * hScaleThresh { break }
            }
        }
        let stEval = evalCur.st
        let resEval = evalCur.res
        let finalHasFinite = isBilayer ? evalCur.isTypeI : hasFinite

        let qGrowth = finalHasFinite ? resEval.qMag : 0.0
        let lambdaGrowth = (finalHasFinite && qGrowth > 1e-9) ? (2.0 * Double.pi / qGrowth) : .infinity
        let maxGrowth = -resEval.schurMin

        // Check rotational isotropy on the peak circle |q| = qRing
        let qRing = finalHasFinite ? qGrowth : ((resEval.qMag > 1e-9) ? resEval.qMag : qSearchMin)
        var minOnRing = Double.infinity
        var maxOnRing = -Double.infinity
        for ia in 0..<72 {
            let th = Double(ia) * Double.pi / 72.0
            let sig = stEval.growthRate(qx: qRing * cos(th), qy: qRing * sin(th))
            if sig < minOnRing { minOnRing = sig }
            if sig > maxOnRing { maxOnRing = sig }
        }
        let isOriented = (maxOnRing - minOnRing) > 1e-4 * max(1e-18, abs(maxOnRing))

        // Locate distinct peak spots on the circle |q| = qGrowth (for visual crosshairs)
        var peakSpots: [PhaseFieldGrowthRateMap2D.WavevectorSpot] = []
        if isOriented && finalHasFinite && qGrowth > 1e-9 {
            let nAngSpot = 360
            var ringSig = [Double](repeating: 0.0, count: nAngSpot)
            for ia in 0..<nAngSpot {
                let th = Double(ia) * (2.0 * Double.pi) / Double(nAngSpot)
                ringSig[ia] = stEval.growthRate(qx: qGrowth * cos(th), qy: qGrowth * sin(th))
            }
            let peakFloor = maxGrowth - 0.08 * max(1e-18, maxOnRing - minOnRing)
            for ia in 0..<nAngSpot {
                let prev = ringSig[(ia + nAngSpot - 1) % nAngSpot]
                let cur = ringSig[ia]
                let next = ringSig[(ia + 1) % nAngSpot]
                if cur >= prev && cur > next && cur >= peakFloor && cur > 0.0 {
                    let th = Double(ia) * (2.0 * Double.pi) / Double(nAngSpot)
                    let qx = qGrowth * cos(th)
                    let qy = qGrowth * sin(th)
                    // Avoid near-duplicate spots
                    let tooClose = peakSpots.contains { hypot($0.qx - qx, $0.qy - qy) < 0.12 * qGrowth }
                    if !tooClose {
                        peakSpots.append(.init(qx: qx, qy: qy, sigma: cur))
                    }
                }
            }
        }

        // Sample 2D map over [-qMapMax, +qMapMax]^2
        let qMapMax = finalHasFinite ? max(1e-3, 2.15 * max(qThresh, qGrowth)) : max(1e-3, max(3.0 / safeEll, 1.6 * resEval.qMag))
        var grid = [Double](repeating: 0.0, count: safeGridN * safeGridN)
        let denom = Double(safeGridN - 1)
        for iy in 0..<safeGridN {
            let qy = -qMapMax + (2.0 * qMapMax) * Double(iy) / denom
            for ix in 0..<safeGridN {
                let qx = -qMapMax + (2.0 * qMapMax) * Double(ix) / denom
                if !finalHasFinite && abs(qx) <= 1e-15 && abs(qy) <= 1e-15 {
                    grid[iy * safeGridN + ix] = isBilayer ? -stEval.minZeroPlusSchur(nAngles: 36).schurMin : maxGrowth
                } else {
                    grid[iy * safeGridN + ix] = stEval.growthRate(qx: qx, qy: qy)
                }
            }
        }

        return PhaseFieldGrowthRateMap2D(
            gridN: safeGridN,
            qMax: qMapMax,
            sigmaGrid: grid,
            muElasticThreshold: muElastic,
            muThreshold: muThreshold,
            muUnilateral: muUnilateral,
            lambdaUnilateral: lambdaUnilateral,
            widthUnilateral: widthUnilateral,
            irreversible: effectiveIrreversible,
            muEval: muEval,
            qThreshold: qThresh,
            lambdaThreshold: lambdaThresh,
            angleThresholdDeg: resThresh.theta * 180.0 / Double.pi,
            qGrowth: qGrowth,
            lambdaGrowth: lambdaGrowth,
            angleGrowthDeg: resEval.theta * 180.0 / Double.pi,
            maxGrowthRate: maxGrowth,
            hasFiniteWavelength: finalHasFinite,
            isOriented: isOriented,
            zenerRatio: material.zenerRatio,
            peakSpots: peakSpots,
            isBilayer: isBilayer,
            substrateYielded: stEval.substrateYielded || stThresh.substrateYielded
        )
    }

    /// Build diverse localized, boundary-band, crack-tip, and eigenvector seeds in `sqrt(W)*da` coordinates.
    package static func buildDiscreteConicSeeds(
        mesh: QuadMesh2D,
        ell: Double,
        coneKind: [UInt8],
        sqrtW: [Double],
        bestTipNd: Int,
        eigSeedV0: [Double]?
    ) -> [[Double]] {
        let nNodes = mesh.nNodes
        var seeds: [[Double]] = []
        if let vEig = eigSeedV0, vEig.count >= mesh.nFree {
            var sPlus = [Double](repeating: 0.0, count: nNodes)
            var sMinus = [Double](repeating: 0.0, count: nNodes)
            for nd in 0..<nNodes where coneKind[nd] != 0 {
                let va = vEig[mesh.alphaNodeToCoupled[nd]] * sqrtW[nd]
                sPlus[nd] = va
                sMinus[nd] = -va
            }
            seeds.append(sPlus)
            seeds.append(sMinus)
        }

        let w0 = max(1.5 * ell, 1.5 * mesh.hChar)
        let invW2 = 0.5 / (w0 * w0)
        var sBandX = [Double](repeating: 0.0, count: nNodes)
        var sBandY = [Double](repeating: 0.0, count: nNodes)
        var sBandLeft = [Double](repeating: 0.0, count: nNodes)
        var sBandBottom = [Double](repeating: 0.0, count: nNodes)
        var sSpotCenter = [Double](repeating: 0.0, count: nNodes)
        var sSpotLeft = [Double](repeating: 0.0, count: nNodes)
        var sSpotTip = [Double](repeating: 0.0, count: nNodes)
        let hxMid = mesh.xMin + 0.5 * mesh.lx
        let hyMid = mesh.yMin + 0.5 * mesh.ly
        let tipX = bestTipNd >= 0 ? mesh.nodeX[bestTipNd] : hxMid
        let tipY = bestTipNd >= 0 ? mesh.nodeY[bestTipNd] : hyMid
        let perX = mesh.isStructured && mesh.bcX == .periodic
        let perY = mesh.isStructured && mesh.bcY == .periodic

        for nd in 0..<nNodes where coneKind[nd] != 0 {
            let x = mesh.nodeX[nd]
            let y = mesh.nodeY[nd]
            let dxC = x - hxMid
            let dyC = y - hyMid
            let relX = x - mesh.xMin
            let relY = y - mesh.yMin
            let dx0 = perX ? min(relX, mesh.lx - relX) : relX
            let dy0 = perY ? min(relY, mesh.ly - relY) : relY
            var dxT = abs(x - tipX)
            var dyT = abs(y - tipY)
            if perX { dxT = min(dxT, mesh.lx - dxT) }
            if perY { dyT = min(dyT, mesh.ly - dyT) }

            let sw = sqrtW[nd]
            sBandX[nd] = sw * exp(-dxC * dxC * invW2)
            sBandY[nd] = sw * exp(-dyC * dyC * invW2)
            sBandLeft[nd] = sw * exp(-dx0 * dx0 * invW2)
            sBandBottom[nd] = sw * exp(-dy0 * dy0 * invW2)
            sSpotCenter[nd] = sw * exp(-(dxC * dxC + dyC * dyC) * invW2)
            sSpotLeft[nd] = sw * exp(-(dx0 * dx0 + dyC * dyC) * invW2)
            sSpotTip[nd] = sw * exp(-(dxT * dxT + dyT * dyT) * invW2)
        }
        seeds.append(contentsOf: [sBandX, sBandY, sBandLeft, sBandBottom, sSpotCenter, sSpotLeft, sSpotTip])
        return seeds
    }

    /// Canonicalize nodal `delta_alpha` mode from SPG output to max magnitude 1.
    package static func canonicalizeConicDeltaAlpha(
        rawTildeMode: [Double],
        coneKind: [UInt8],
        invSqrtW: [Double],
        isPurelyBilateral: Bool
    ) -> (daMode: [Double], invScale: Double) {
        let nNodes = coneKind.count
        var daMode = [Double](repeating: 0.0, count: nNodes)
        var maxAbsDA = 0.0
        var peakSigned = 0.0
        for nd in 0..<nNodes where coneKind[nd] != 0 {
            let v = rawTildeMode[nd] * invSqrtW[nd]
            daMode[nd] = v
            let av = abs(v)
            if av > maxAbsDA {
                maxAbsDA = av
                peakSigned = v
            }
        }
        let signFlip = (isPurelyBilateral && peakSigned < 0.0) ? -1.0 : 1.0
        let invScale = (maxAbsDA > 1e-18) ? (signFlip / maxAbsDA) : signFlip
        for nd in 0..<nNodes { daMode[nd] *= invScale }
        return (daMode, invScale)
    }
}

/// Irreversibility lower-bound convention used when partitioning active vs. inactive damage DOFs.
public enum SpectralStabilityBoundMode: String, Codable, Sendable, CaseIterable {
    /// Incremental time-step bound `alpha >= alpha_{i-1}` (León Baldelli & Maurini 2021 Eq. 21-23).
    case preStep = "α ≥ αᵢ₋₁ (Step)"
    /// Fixed-state directional bound `alpha >= alpha_i` (Terzi et al. 2025 Eq. 28 / state-stability Eq. 16).
    case postCommit = "α ≥ αᵢ (State)"
}

/// Qualitative stability classification combining bilateral ball (`N_i`) and unilateral cone (`N_i ∩ K_0+`).
public enum SpectralStabilityRegime: String, Codable, Sendable, Equatable {
    case purelyElastic = "Purely Elastic"
    case incrementallyAndStateStable = "I-Stable & S-Stable"
    case bifurcationPossibleStateStable = "Bifurcation Possible · S-Stable"
    case stateUnstable = "State-Unstable"
}

/// One canonicalized eigenpair of the reduced coupled FEM Hessian `H_tilde` on `N_i(y_i)`.
public struct SpectralMode2D: Sendable, Identifiable {
    public let index: Int
    public let eigenvalueCoupled: Double
    public let schurRayleigh: Double
    public let modeCoupled: [Double]
    public let modeDeltaAlpha: [Double]
    public let damageFraction: Double
    public let isGoldstone: Bool

    public var id: Int { index }

    public init(
        index: Int,
        eigenvalueCoupled: Double,
        schurRayleigh: Double,
        modeCoupled: [Double],
        modeDeltaAlpha: [Double],
        damageFraction: Double,
        isGoldstone: Bool
    ) {
        self.index = index
        self.eigenvalueCoupled = eigenvalueCoupled
        self.schurRayleigh = schurRayleigh
        self.modeCoupled = modeCoupled
        self.modeDeltaAlpha = modeDeltaAlpha
        self.damageFraction = damageFraction
        self.isGoldstone = isGoldstone
    }
}

/// 1D energy slice `E_i(y_* + h z^(m)) - E_i(y_*)` over admissible irreversibility bounds `[hMin, hMax]`.
public struct ModeEnergySliceResult: Sendable {
    public let hMin: Double
    public let hMax: Double
    public let hOpt: Double
    public let energyStar: Double
    public let energyOpt: Double
    public let usedClippedFallback: Bool
    public let samplesH: [Double]
    public let samplesDeltaE: [Double]

    public init(
        hMin: Double,
        hMax: Double,
        hOpt: Double,
        energyStar: Double,
        energyOpt: Double,
        usedClippedFallback: Bool,
        samplesH: [Double],
        samplesDeltaE: [Double]
    ) {
        self.hMin = hMin
        self.hMax = hMax
        self.hOpt = hOpt
        self.energyStar = energyStar
        self.energyOpt = energyOpt
        self.usedClippedFallback = usedClippedFallback
        self.samplesH = samplesH
        self.samplesDeltaE = samplesDeltaE
    }
}

/// Combined single-pass spectral stability snapshot (Ball `N_i` + Cone `N_i ∩ K_0+` + Schur `L^2` Ritz) for 2D models.
public struct SpectralStabilitySnapshot2D: Sendable {
    public let mu: Double
    public let maxAlpha: Double
    public let freeAlphaNodes: Int
    public let freeCoupledDOFs: Int
    public let nNeg: Int
    public let isIncrementallyStable: Bool
    public let modes: [SpectralMode2D]
    public let ballSchurRitzEigs: [Double]
    public let conic: DiscreteConicStabilityResult?
    public let lambdaConeCoupled: Double
    public let regime: SpectralStabilityRegime

    public init(
        mu: Double,
        maxAlpha: Double,
        freeAlphaNodes: Int,
        freeCoupledDOFs: Int,
        nNeg: Int,
        isIncrementallyStable: Bool,
        modes: [SpectralMode2D],
        ballSchurRitzEigs: [Double],
        conic: DiscreteConicStabilityResult?,
        lambdaConeCoupled: Double,
        regime: SpectralStabilityRegime
    ) {
        self.mu = mu
        self.maxAlpha = maxAlpha
        self.freeAlphaNodes = freeAlphaNodes
        self.freeCoupledDOFs = freeCoupledDOFs
        self.nNeg = nNeg
        self.isIncrementallyStable = isIncrementallyStable
        self.modes = modes
        self.ballSchurRitzEigs = ballSchurRitzEigs
        self.conic = conic
        self.lambdaConeCoupled = lambdaConeCoupled
        self.regime = regime
    }
}

/// Result of a discrete Q1 FEM unilateral conic stability check on an arbitrary (possibly inhomogeneous/notched/jittered) state.
public struct DiscreteConicStabilityResult: Sendable {
    public let lambdaCone: Double
    public let nNegUnconstrained: Int
    public let isUnilaterallyStable: Bool
    public let isPurelyBilateral: Bool
    public let modeDeltaAlpha: [Double]
    public let modeCoupled: [Double]
    public let freeConeNodes: Int
}

/// Time-discrete incremental stability result on the reduced Hessian `H_tilde` restricted to the inactive constraint set `N_i`
/// (León Baldelli & Maurini, JMPS 2021, Algorithm 2).
public struct IncrementalStabilityResult: Sendable {
    public let isIncrementallyStable: Bool
    public let nNeg: Int
    public let eigenvalues: [Double]
    public let modeCoupled: [Double]
    public let modeDeltaAlpha: [Double]
    public let freeAlphaNodes: Int
    public let freeCoupledDOFs: Int
    public let fixedMask: [Bool]
    public let modes: [SpectralMode2D]

    public init(
        isIncrementallyStable: Bool,
        nNeg: Int,
        eigenvalues: [Double],
        modeCoupled: [Double],
        modeDeltaAlpha: [Double],
        freeAlphaNodes: Int,
        freeCoupledDOFs: Int,
        fixedMask: [Bool],
        modes: [SpectralMode2D] = []
    ) {
        self.isIncrementallyStable = isIncrementallyStable
        self.nNeg = nNeg
        self.eigenvalues = eigenvalues
        self.modeCoupled = modeCoupled
        self.modeDeltaAlpha = modeDeltaAlpha
        self.freeAlphaNodes = freeAlphaNodes
        self.freeCoupledDOFs = freeCoupledDOFs
        self.fixedMask = fixedMask
        self.modes = modes
    }
}

extension PhaseFieldStabilityAnalyzer {
    /// Partition nodal damage DOFs into active (locked at `alpha_lower` with positive KKT gradient or `alpha == 1`)
    /// vs inactive `N_i(y_i)` (León Baldelli & Maurini 2021, Eq. 13–14).
    package static func classifyInactiveDamageSet(
        mesh: QuadMesh2D,
        zFree: [Double],
        residual: [Double],
        stiffness: SparseSymmetricCSC,
        alphaLower: [Double]?,
        maxEqResDensity: Double,
        gc: Double,
        cw: Double,
        ell: Double,
        irreversible: Bool,
        irreversibilityMode: PhaseFieldIrreversibilityMode,
        crackLockThreshold: Double
    ) -> (
        coneKind: [UInt8],
        fixedMask: [Bool],
        freeConeNodes: Int,
        hasUnilateralNode: Bool,
        minA: Double,
        maxA: Double,
        bestTipNd: Int
    ) {
        let nNodes = mesh.nNodes
        let nFree = residual.count
        var localMaxEqRes = maxEqResDensity
        var hasStrictlyInteriorDamage = false
        var hasPartiallyDamaged = false
        let hasAlphaLower = (alphaLower != nil && alphaLower!.count == nNodes)
        for nd in 0..<nNodes {
            let daIdx = mesh.alphaNodeToCoupled[nd]
            let aVal = zFree[daIdx]
            let lb = hasAlphaLower ? alphaLower![nd] : 0.0
            let wNd = max(1e-14, mesh.nodalAreaWeights[nd])
            let gNd = residual[daIdx] / wNd
            if aVal < 1.0 - 1e-5 {
                if aVal > lb + 1e-5 {
                    hasStrictlyInteriorDamage = true
                    hasPartiallyDamaged = true
                    let rD = abs(gNd)
                    if rD > localMaxEqRes { localMaxEqRes = rD }
                } else if aVal > 1e-5 {
                    hasPartiallyDamaged = true
                    if gNd < 0.0 {
                        let rD = abs(gNd)
                        if rD > localMaxEqRes { localMaxEqRes = rD }
                    }
                } else if gNd < 0.0 {
                    let rD = abs(gNd)
                    if rD > localMaxEqRes { localMaxEqRes = rD }
                }
            }
        }
        let fracScale = gc / max(1e-8, cw * ell)
        let floorRel = (!hasStrictlyInteriorDamage && hasPartiallyDamaged) ? 1e-6 : 1e-9
        let kktTol = max(floorRel * fracScale, 12.0 * localMaxEqRes)

        var coneKind = [UInt8](repeating: 1, count: nNodes)
        var fixedMask = [Bool](repeating: false, count: nFree)
        var freeConeNodes = 0
        var hasUnilateralNode = false
        var minA = Double.infinity
        var maxA = -Double.infinity
        var bestTipNd = -1
        var bestTipScore = Double.infinity

        for nd in 0..<nNodes {
            let daIdx = mesh.alphaNodeToCoupled[nd]
            let aVal = zFree[daIdx]
            if aVal < minA { minA = aVal }
            if aVal > maxA { maxA = aVal }

            let wNd = max(1e-14, mesh.nodalAreaWeights[nd])
            let gNd = residual[daIdx] / wNd

            if aVal >= 1.0 - 1e-6 {
                coneKind[nd] = 0
                fixedMask[daIdx] = true
            } else {
                let lb = hasAlphaLower ? alphaLower![nd] : 0.0
                let atLowerBound = (aVal <= lb + 1e-5)
                let lowerUnilateralActive: Bool
                if !irreversible {
                    lowerUnilateralActive = (aVal <= 1e-6)
                } else if irreversibilityMode == .monotoneEverywhere {
                    lowerUnilateralActive = true
                } else {
                    lowerUnilateralActive = (aVal <= 1e-6 || aVal >= crackLockThreshold - 1e-6)
                }

                if lowerUnilateralActive && atLowerBound && gNd > kktTol {
                    coneKind[nd] = 0
                    fixedMask[daIdx] = true
                } else {
                    coneKind[nd] = lowerUnilateralActive ? 1 : 2
                    if lowerUnilateralActive { hasUnilateralNode = true }
                    freeConeNodes += 1
                    let diagScore = abs(stiffness.diagonal(daIdx)) / wNd + gNd
                    if diagScore < bestTipScore {
                        bestTipScore = diagScore
                        bestTipNd = nd
                    }
                }
            }
        }
        return (coneKind, fixedMask, freeConeNodes, hasUnilateralNode, minA, maxA, bestTipNd)
    }

    /// Filter pure Goldstone rigid translation zero/near-zero modes on periodic inhomogeneous meshes.
    package static func neutralizePeriodicGoldstoneModes<M: VariationalModel>(
        model: M,
        z: [Double],
        fixedMask: [Bool],
        vals: [Double],
        vecs: [[Double]],
        nNeg: Int
    ) -> (nNeg: Int, firstPhysicalNegIndex: Int?, seedMode: [Double]?, goldstoneIndices: Set<Int>) {
        guard nNeg > 0, !vals.isEmpty, !vecs.isEmpty else {
            return (nNeg, vals.first.map { $0 < 0.0 } == true ? 0 : nil, vecs.first, [])
        }
        let rawTrans = model.translationModes(of: z)
        var qTrans: [[Double]] = []
        for raw in rawTrans {
            var g = raw
            for i in 0..<g.count where i < fixedMask.count && fixedMask[i] { g[i] = 0.0 }
            for q in qTrans {
                let c = model.dotS(g, q)
                for i in 0..<g.count { g[i] -= c * q[i] }
            }
            let ng = model.normS(g)
            if ng > 1e-8 {
                let inv = 1.0 / ng
                for i in 0..<g.count { g[i] *= inv }
                qTrans.append(g)
            }
        }
        guard !qTrans.isEmpty else {
            return (nNeg, vals.first.map { $0 < 0.0 } == true ? 0 : nil, vecs.first, [])
        }
        let refPos = vals.first(where: { $0 > 1e-10 }) ?? 0.0
        let tinyTol = max(1e-5, 1e-3 * refPos)
        let checkCount = min(nNeg, min(vals.count, vecs.count))
        var neutralized = 0
        var firstIdx: Int? = nil
        var seedMode: [Double]? = nil
        var goldstoneIndices: Set<Int> = []
        for j in 0..<checkCount {
            guard vals[j] < 0.0 else { continue }
            if abs(vals[j]) < tinyTol, neutralized < qTrans.count {
                var vj = vecs[j]
                for i in 0..<vj.count where i < fixedMask.count && fixedMask[i] { vj[i] = 0.0 }
                let normV = model.normS(vj)
                if normV > 1e-12 {
                    var projSq = 0.0
                    for q in qTrans {
                        let c = model.dotS(vj, q)
                        projSq += c * c
                    }
                    if sqrt(max(0.0, projSq)) / normV > 0.85 {
                        neutralized += 1
                        goldstoneIndices.insert(j)
                        continue
                    }
                }
            }
            if firstIdx == nil {
                firstIdx = j
                seedMode = vecs[j]
            }
        }
        return (max(0, nNeg - neutralized), firstIdx, seedMode ?? vecs.first, goldstoneIndices)
    }

    /// Small dense symmetric eigensolver (via `UpperBandedMatrix` LAPACK `dsbevx_`) for Rayleigh–Ritz matrices `r <= 12`.
    package static func symmetricDenseEigenvalues(_ symMatrix: [Double], n: Int) -> [Double] {
        guard n > 0, symMatrix.count == n * n else { return [] }
        if n == 1 { return [symMatrix[0]] }
        var band = UpperBandedMatrix(n: n, bw: n - 1)
        for i in 0..<n {
            band[i, i] = symMatrix[i * n + i]
            for j in (i + 1)..<n {
                band[i, j] = 0.5 * (symMatrix[j * n + i] + symMatrix[i * n + j])
            }
        }
        return AccelerateLA.smallestEigenpairs(band, k: n, computeVectors: false).values.sorted()
    }

    /// Compute exact Rayleigh quotient `tv^T S_tilde tv / ||tv||^2` and Ritz eigenvalues on the `W`-orthonormalized span.
    package static func computeSchurRayleighAndRitz(
        nNodes: Int,
        coneKind: [UInt8],
        sqrtW: [Double],
        modeDeltaAlphas: [[Double]],
        isGoldstoneFlags: [Bool],
        extraRitzDeltaAlpha: [Double]? = nil,
        applySymS: ([Double]) -> [Double]
    ) -> (perModeRayleigh: [Double], ritzEigs: [Double]) {
        var perMode = [Double](repeating: .nan, count: modeDeltaAlphas.count)
        var basis: [[Double]] = []
        var sBasis: [[Double]] = []

        func toTilde(_ da: [Double]) -> [Double] {
            var tv = [Double](repeating: 0.0, count: nNodes)
            for nd in 0..<nNodes where coneKind[nd] != 0 {
                tv[nd] = sqrtW[nd] * da[nd]
            }
            return tv
        }
        func dot(_ a: [Double], _ b: [Double]) -> Double {
            var s = 0.0
            for i in 0..<nNodes { s += a[i] * b[i] }
            return s
        }

        for (idx, da) in modeDeltaAlphas.enumerated() where da.count == nNodes {
            var tv = toTilde(da)
            let n2 = dot(tv, tv)
            guard n2 > 1e-24 else { continue }
            let invN = 1.0 / sqrt(n2)
            for i in 0..<nNodes { tv[i] *= invN }
            let stv = applySymS(tv)
            perMode[idx] = dot(tv, stv)

            if idx < isGoldstoneFlags.count && isGoldstoneFlags[idx] { continue }
            var q = tv
            for b in basis {
                let c = dot(q, b)
                for i in 0..<nNodes { q[i] -= c * b[i] }
            }
            for b in basis {
                let c = dot(q, b)
                for i in 0..<nNodes { q[i] -= c * b[i] }
            }
            let qn = sqrt(dot(q, q))
            if qn > 1e-6 {
                let invQ = 1.0 / qn
                for i in 0..<nNodes { q[i] *= invQ }
                let sq = applySymS(q)
                basis.append(q)
                sBasis.append(sq)
            }
        }

        // Including any admissible cone vector in the bilateral Ritz basis guarantees min(ritzEigs) <= lambdaConeSchur.
        if let extra = extraRitzDeltaAlpha, extra.count == nNodes {
            let tv = toTilde(extra)
            let n2 = dot(tv, tv)
            if n2 > 1e-24 {
                var q = tv
                let invN = 1.0 / sqrt(n2)
                for i in 0..<nNodes { q[i] *= invN }
                for b in basis {
                    let c = dot(q, b)
                    for i in 0..<nNodes { q[i] -= c * b[i] }
                }
                for b in basis {
                    let c = dot(q, b)
                    for i in 0..<nNodes { q[i] -= c * b[i] }
                }
                let qn = sqrt(dot(q, q))
                if qn > 1e-6 {
                    let invQ = 1.0 / qn
                    for i in 0..<nNodes { q[i] *= invQ }
                    let sq = applySymS(q)
                    basis.append(q)
                    sBasis.append(sq)
                }
            }
        }

        let r = basis.count
        guard r > 0 else { return (perMode, []) }
        var g = [Double](repeating: 0.0, count: r * r)
        for i in 0..<r {
            for j in i..<r {
                let val = 0.5 * (dot(basis[i], sBasis[j]) + dot(basis[j], sBasis[i]))
                g[j * r + i] = val
                g[i * r + j] = val
            }
        }
        return (perMode, symmetricDenseEigenvalues(g, n: r))
    }

    /// Classify combined Ball (`N_i`) and Cone (`N_i ∩ K_0+`) stability regime.
    package static func classifyRegime(
        freeAlphaNodes: Int,
        nNeg: Int,
        isConicStable: Bool?
    ) -> SpectralStabilityRegime {
        if freeAlphaNodes == 0 { return .purelyElastic }
        if nNeg < 0 { return .stateUnstable }
        if let cs = isConicStable {
            if !cs { return .stateUnstable }
            return nNeg > 0 ? .bifurcationPossibleStateStable : .incrementallyAndStateStable
        }
        return nNeg > 0 ? .stateUnstable : .incrementallyAndStateStable
    }

    /// Compute coupled Rayleigh quotient `(z)^T K_red z / ||z||_2^2` ignoring fixed DOFs.
    package static func coupledRayleighQuotient(
        kFull: SparseSymmetricCSC,
        fixedMask: [Bool],
        vector: [Double]
    ) -> Double {
        let n = min(kFull.n, vector.count)
        guard n > 0 else { return .nan }
        var z = [Double](repeating: 0.0, count: kFull.n)
        var norm2 = 0.0
        for i in 0..<n {
            if i < fixedMask.count && fixedMask[i] { continue }
            z[i] = vector[i]
            norm2 += z[i] * z[i]
        }
        guard norm2 > 1e-24 else { return .nan }
        let kz = kFull.matVec(z)
        var num = 0.0
        for i in 0..<n {
            if i < fixedMask.count && fixedMask[i] { continue }
            num += z[i] * kz[i]
        }
        return num / norm2
    }

    /// Evaluate Algorithm 2 (`I-StabilityCheck`) reduced-Hessian inertia, spectrum, and canonicalized lowest eigenmode
    /// on the inactive constraint subspace `N_i(y_i)` (shared by 3-DOF and 5-DOF models).
    package static func runReducedHessianCheck<M: VariationalModel>(
        model: M,
        mesh: QuadMesh2D,
        zFree: [Double],
        kFull: SparseSymmetricCSC,
        fixedMask: [Bool],
        freeAlphaNodes: Int,
        minA: Double,
        maxA: Double,
        deflateModes: [[Double]],
        kEigenpairs: Int,
        computeSpectrumWhenStable: Bool
    ) -> IncrementalStabilityResult {
        let nNodes = mesh.nNodes
        let nFree = zFree.count
        let zerosA = [Double](repeating: 0.0, count: nNodes)
        let zerosCoupled = [Double](repeating: 0.0, count: nFree)
        let freeCoupledDOFs = fixedMask.reduce(0) { $0 + ($1 ? 0 : 1) }

        if freeCoupledDOFs == 0 || (freeAlphaNodes == 0 && !computeSpectrumWhenStable) {
            return IncrementalStabilityResult(
                isIncrementallyStable: true,
                nNeg: 0,
                eigenvalues: [],
                modeCoupled: zerosCoupled,
                modeDeltaAlpha: zerosA,
                freeAlphaNodes: freeAlphaNodes,
                freeCoupledDOFs: freeCoupledDOFs,
                fixedMask: fixedMask
            )
        }

        let fixedDiag = max(1e6, 1e3 * kFull.maxAbsDiagonal())
        let kRed = kFull.withFixedDOFs(fixedMask, diagonal: fixedDiag)

        if !computeSpectrumWhenStable && deflateModes.isEmpty {
            let check = AccelerateLA.fastIsPositiveDefiniteOrInertia(kRed)
            if check.isPositiveDefinite {
                return IncrementalStabilityResult(
                    isIncrementallyStable: true,
                    nNeg: 0,
                    eigenvalues: [],
                    modeCoupled: zerosCoupled,
                    modeDeltaAlpha: zerosA,
                    freeAlphaNodes: freeAlphaNodes,
                    freeCoupledDOFs: freeCoupledDOFs,
                    fixedMask: fixedMask
                )
            }
        }

        let kQuery = min(max(kEigenpairs, 6), freeCoupledDOFs)
        let spec = AccelerateLA.lowestSparseEigenpairsCholeskyShift(
            kRed,
            k: kQuery,
            fixedMask: fixedMask,
            fixedDiagCutoff: fixedDiag,
            deflateModes: deflateModes,
            computeVectors: true
        )
        if spec.nNeg < 0 || (!spec.converged && spec.eigenvalues.isEmpty) {
            return IncrementalStabilityResult(
                isIncrementallyStable: false,
                nNeg: -1,
                eigenvalues: [],
                modeCoupled: zerosCoupled,
                modeDeltaAlpha: zerosA,
                freeAlphaNodes: freeAlphaNodes,
                freeCoupledDOFs: freeCoupledDOFs,
                fixedMask: fixedMask
            )
        }

        var nNeg = spec.nNeg
        let vals = spec.eigenvalues
        let vecs = spec.eigenvectors
        var chosenVec: [Double]? = vecs.first
        var goldstoneIndices: Set<Int> = []

        if nNeg > 0 && model.supportsGoldstoneTranslation && (maxA - minA > 1e-3) && !vals.isEmpty && !vecs.isEmpty {
            let gold = neutralizePeriodicGoldstoneModes(
                model: model, z: zFree, fixedMask: fixedMask, vals: vals, vecs: vecs, nNeg: nNeg
            )
            nNeg = gold.nNeg
            goldstoneIndices = gold.goldstoneIndices
            if let idx = gold.firstPhysicalNegIndex, idx < vecs.count {
                chosenVec = vecs[idx]
            } else {
                chosenVec = gold.seedMode
            }
        }

        func canonicalizeVector(_ raw: [Double]) -> (vec: [Double], da: [Double], damageFrac: Double) {
            var mv = raw
            for i in 0..<nFree where fixedMask[i] { mv[i] = 0.0 }
            var da = [Double](repeating: 0.0, count: nNodes)
            var maxAbsDa = 0.0
            var peakSignedDa = 0.0
            for nd in 0..<nNodes {
                let v = mv[mesh.alphaNodeToCoupled[nd]]
                da[nd] = v
                let av = abs(v)
                if av > maxAbsDa {
                    maxAbsDa = av
                    peakSignedDa = v
                }
            }
            var maxAbsFull = 0.0
            for i in 0..<nFree where !fixedMask[i] {
                let av = abs(mv[i])
                if av > maxAbsFull { maxAbsFull = av }
            }
            let dmgFrac = maxAbsFull > 1e-18 ? min(1.0, maxAbsDa / maxAbsFull) : 0.0
            if maxAbsDa > 1e-14 {
                let signFlip = (peakSignedDa < 0.0) ? -1.0 : 1.0
                let inv = signFlip / maxAbsDa
                for i in 0..<nFree { mv[i] *= inv }
                for nd in 0..<nNodes { da[nd] *= inv }
            } else if maxAbsFull > 1e-14 {
                let inv = 1.0 / maxAbsFull
                for i in 0..<nFree { mv[i] *= inv }
            }
            return (mv, da, dmgFrac)
        }

        var allModes: [SpectralMode2D] = []
        let keepCount = min(max(1, kEigenpairs), min(vals.count, vecs.count))
        allModes.reserveCapacity(keepCount)
        for j in 0..<keepCount {
            guard vecs[j].count == nFree else { continue }
            let canon = canonicalizeVector(vecs[j])
            allModes.append(SpectralMode2D(
                index: j + 1,
                eigenvalueCoupled: vals[j],
                schurRayleigh: .nan,
                modeCoupled: canon.vec,
                modeDeltaAlpha: canon.da,
                damageFraction: canon.damageFrac,
                isGoldstone: goldstoneIndices.contains(j)
            ))
        }

        guard var modeVec = chosenVec, modeVec.count == nFree else {
            return IncrementalStabilityResult(
                isIncrementallyStable: (nNeg == 0),
                nNeg: nNeg,
                eigenvalues: vals,
                modeCoupled: zerosCoupled,
                modeDeltaAlpha: zerosA,
                freeAlphaNodes: freeAlphaNodes,
                freeCoupledDOFs: freeCoupledDOFs,
                fixedMask: fixedMask,
                modes: allModes
            )
        }

        if nNeg == 0 && freeAlphaNodes > 0 && vecs.count > 1 {
            func daVsFullRatio(_ v: [Double]) -> Double {
                var maxDa = 0.0
                var maxAll = 0.0
                for i in 0..<nFree where !fixedMask[i] {
                    let av = abs(v[i])
                    if av > maxAll { maxAll = av }
                }
                for nd in 0..<nNodes {
                    let da = mesh.alphaNodeToCoupled[nd]
                    if !fixedMask[da] {
                        let av = abs(v[da])
                        if av > maxDa { maxDa = av }
                    }
                }
                return maxAll > 1e-18 ? (maxDa / maxAll) : 0.0
            }
            if daVsFullRatio(modeVec) < 1e-6 {
                for cand in vecs where cand.count == nFree {
                    if daVsFullRatio(cand) >= 1e-6 {
                        modeVec = cand
                        break
                    }
                }
            }
        }

        let primary = canonicalizeVector(modeVec)

        return IncrementalStabilityResult(
            isIncrementallyStable: (nNeg == 0),
            nNeg: nNeg,
            eigenvalues: vals,
            modeCoupled: primary.vec,
            modeDeltaAlpha: primary.da,
            freeAlphaNodes: freeAlphaNodes,
            freeCoupledDOFs: freeCoupledDOFs,
            fixedMask: fixedMask,
            modes: allModes
        )
    }

    /// León Baldelli & Maurini (2021) Algorithm 3 bound-constrained 1D energy line search:
    /// finds `h_opt = argmin_{h in [h_min, h_max]} E_i(y_* + h z_*^(1))` subject to `alpha_{i-1} <= alpha_* + h beta_*^(1) <= 1`,
    /// with a clipped one-sided fallback if `h_opt == 0` because `alpha_*` touches `alpha_{i-1}` at some node.
    public static func findOptimalEigenmodeStep(
        zStar: [Double],
        modeCoupled: [Double],
        modeDeltaAlpha: [Double],
        alphaLower: [Double],
        alphaNodeToCoupled: [Int],
        energyStar: Double,
        evalEnergy: ([Double]) -> Double
    ) -> (zPerturbed: [Double], hOpt: Double, energyPerturbed: Double, usedClippedFallback: Bool)? {
        let nFree = zStar.count
        let nNodes = alphaNodeToCoupled.count
        guard nFree == modeCoupled.count, nNodes == modeDeltaAlpha.count, nNodes == alphaLower.count else {
            return nil
        }

        // Exact feasible interval [hMin, hMax] so alphaLower[nd] <= alphaStar[nd] + h * beta[nd] <= 1 everywhere.
        var hMin = -Double.infinity
        var hMax = Double.infinity
        var maxAlphaStar = 0.0
        for nd in 0..<nNodes {
            let aStar = zStar[alphaNodeToCoupled[nd]]
            if aStar > maxAlphaStar { maxAlphaStar = aStar }
            let beta = modeDeltaAlpha[nd]
            if abs(beta) <= 1e-14 { continue }
            let loGap = min(0.0, alphaLower[nd] - aStar)
            let hiGap = max(0.0, 1.0 - aStar)
            if beta > 0.0 {
                hMin = max(hMin, loGap / beta)
                hMax = min(hMax, hiGap / beta)
            } else {
                hMin = max(hMin, hiGap / beta)
                hMax = min(hMax, loGap / beta)
            }
        }
        hMin = hMin.isFinite ? min(0.0, hMin) : -1.0
        hMax = hMax.isFinite ? max(0.0, hMax) : 1.0

        func buildPoint(h: Double, clipSign: Double?) -> [Double] {
            var z = zStar
            if let sgn = clipSign {
                let sh = sgn * h
                for i in 0..<nFree { z[i] += sh * modeCoupled[i] }
            } else {
                for i in 0..<nFree { z[i] += h * modeCoupled[i] }
            }
            for nd in 0..<nNodes {
                let da = alphaNodeToCoupled[nd]
                z[da] = min(1.0, max(alphaLower[nd], z[da]))
            }
            return z
        }

        func minimize1D(lo: Double, hi: Double, evalH: (Double) -> Double) -> (h: Double, e: Double) {
            let nProbe = 6 // 7 evenly spaced probe points [lo ... hi]
            var hs = [Double](repeating: 0.0, count: nProbe + 1)
            var es = [Double](repeating: .infinity, count: nProbe + 1)
            var bestIdx = 0
            for j in 0...nProbe {
                let hj = lo + (hi - lo) * (Double(j) / Double(nProbe))
                hs[j] = hj
                let ej = evalH(hj)
                es[j] = ej
                if ej.isFinite && (!es[bestIdx].isFinite || ej < es[bestIdx]) { bestIdx = j }
            }
            var bestH = hs[bestIdx]
            var bestE = es[bestIdx]

            var a = hs[max(0, bestIdx - 1)]
            var b = hs[min(nProbe, bestIdx + 1)]
            if b > a + 1e-14 {
                let invPhi = 0.6180339887498949
                let invPhi2 = 0.3819660112501051
                var x1 = a + invPhi2 * (b - a)
                var x2 = a + invPhi * (b - a)
                var f1 = evalH(x1)
                var f2 = evalH(x2)
                if f1.isFinite && f1 < bestE { bestE = f1; bestH = x1 }
                if f2.isFinite && f2 < bestE { bestE = f2; bestH = x2 }
                for _ in 0..<10 {
                    if !f1.isFinite && !f2.isFinite { break }
                    if f1 <= f2 {
                        b = x2
                        x2 = x1
                        f2 = f1
                        x1 = a + invPhi2 * (b - a)
                        f1 = evalH(x1)
                        if f1.isFinite && f1 < bestE { bestE = f1; bestH = x1 }
                    } else {
                        a = x1
                        x1 = x2
                        f1 = f2
                        x2 = a + invPhi * (b - a)
                        f2 = evalH(x2)
                        if f2.isFinite && f2 < bestE { bestE = f2; bestH = x2 }
                    }
                }
            }
            return (bestH, bestE)
        }

        var bestH = 0.0
        var bestE = energyStar
        var bestZ: [Double]? = nil

        if hMax > 1e-12 {
            let res = minimize1D(lo: 0.0, hi: hMax) { h in
                h == 0.0 ? energyStar : evalEnergy(buildPoint(h: h, clipSign: nil))
            }
            if res.e.isFinite && res.e < bestE - 1e-12 && res.h > 1e-12 {
                bestE = res.e
                bestH = res.h
                bestZ = buildPoint(h: res.h, clipSign: nil)
            }
        }
        if hMin < -1e-12 {
            let res = minimize1D(lo: hMin, hi: 0.0) { h in
                h == 0.0 ? energyStar : evalEnergy(buildPoint(h: h, clipSign: nil))
            }
            if res.e.isFinite && res.e < bestE - 1e-12 && res.h < -1e-12 {
                bestE = res.e
                bestH = res.h
                bestZ = buildPoint(h: res.h, clipSign: nil)
            }
        }

        if let zExact = bestZ {
            return (zExact, bestH, bestE, false)
        }

        // Algorithm 3 safeguard: when alpha_* hits alpha_{i-1} on a negative lobe (hMin == hMax == 0),
        // perform bounded clipped 1D line search along both +/- directions of the unstable eigenmode.
        let hCap = max(0.05, 1.0 - maxAlphaStar)
        var bestClipSgn = 1.0
        var bestClipH = 0.0
        var bestClipE = energyStar
        for sgn in [1.0, -1.0] {
            let res = minimize1D(lo: 0.0, hi: hCap) { h in
                h == 0.0 ? energyStar : evalEnergy(buildPoint(h: h, clipSign: sgn))
            }
            if res.e.isFinite && res.e < bestClipE - 1e-12 && res.h > 1e-12 {
                bestClipE = res.e
                bestClipH = res.h
                bestClipSgn = sgn
            }
        }
        if bestClipE < energyStar - 1e-12 && bestClipH > 1e-12 {
            return (
                buildPoint(h: bestClipH, clipSign: bestClipSgn),
                bestClipSgn * bestClipH,
                bestClipE,
                true
            )
        }
        return nil
    }

    /// Dimension-agnostic 1D energy slice `E_i(y_* + h z^(m)) - E_i(y_*)` over exact feasible box bounds `[hMin, hMax]`.
    public static func evalModeEnergySlice(
        zStar: [Double],
        modeCoupled: [Double],
        modeDeltaAlpha: [Double],
        alphaLower: [Double],
        alphaNodeToCoupled: [Int],
        energyStar: Double,
        sampleCount: Int = 31,
        evalEnergy: ([Double]) -> Double
    ) -> ModeEnergySliceResult {
        let nNodes = alphaNodeToCoupled.count
        let nFree = zStar.count
        guard nNodes > 0, modeCoupled.count == nFree, modeDeltaAlpha.count == nNodes, alphaLower.count == nNodes else {
            return ModeEnergySliceResult(
                hMin: 0.0, hMax: 0.0, hOpt: 0.0,
                energyStar: energyStar, energyOpt: energyStar,
                usedClippedFallback: false, samplesH: [0.0], samplesDeltaE: [0.0]
            )
        }

        var hMin = -Double.infinity
        var hMax = Double.infinity
        var maxAlphaStar = 0.0
        for nd in 0..<nNodes {
            let daIdx = alphaNodeToCoupled[nd]
            let a = zStar[daIdx]
            if a > maxAlphaStar { maxAlphaStar = a }
            let lb = min(1.0, max(0.0, alphaLower[nd]))
            let b = modeDeltaAlpha[nd]
            if b > 1e-12 {
                hMax = min(hMax, (1.0 - a) / b)
                hMin = max(hMin, (lb - a) / b)
            } else if b < -1e-12 {
                hMax = min(hMax, (lb - a) / b)
                hMin = max(hMin, (1.0 - a) / b)
            }
        }
        if !hMin.isFinite { hMin = -1.0 }
        if !hMax.isFinite { hMax = 1.0 }
        if hMin > 0.0 { hMin = 0.0 }
        if hMax < 0.0 { hMax = 0.0 }
        // Cap unbounded purely-elastic rays so the plot stays focused around unit-mode scale
        hMin = max(hMin, -1.0)
        hMax = min(hMax, 1.0)

        let nSamples = max(11, sampleCount)
        func buildPoint(h: Double, clipSign: Double?) -> [Double] {
            var z = zStar
            if let sgn = clipSign {
                let step = sgn * h
                for i in 0..<nFree { z[i] += step * modeCoupled[i] }
            } else {
                for i in 0..<nFree { z[i] += h * modeCoupled[i] }
            }
            for nd in 0..<nNodes {
                let daIdx = alphaNodeToCoupled[nd]
                z[daIdx] = min(1.0, max(alphaLower[nd], z[daIdx]))
            }
            return z
        }

        let opt = findOptimalEigenmodeStep(
            zStar: zStar,
            modeCoupled: modeCoupled,
            modeDeltaAlpha: modeDeltaAlpha,
            alphaLower: alphaLower,
            alphaNodeToCoupled: alphaNodeToCoupled,
            energyStar: energyStar,
            evalEnergy: evalEnergy
        )

        var hs: [Double] = []
        var dEs: [Double] = []
        hs.reserveCapacity(nSamples + 1)
        dEs.reserveCapacity(nSamples + 1)

        let useClippedBranch = (hMax - hMin <= 1e-10) || (opt?.usedClippedFallback == true)
        if !useClippedBranch {
            if let optH = opt?.hOpt, optH.isFinite {
                if optH < hMin { hMin = optH }
                if optH > hMax { hMax = optH }
            }
            var insertedZero = false
            for i in 0..<nSamples {
                let t = Double(i) / Double(nSamples - 1)
                let h = hMin + t * (hMax - hMin)
                if abs(h) < 1e-15 {
                    hs.append(0.0)
                    dEs.append(0.0)
                    insertedZero = true
                    continue
                }
                if !insertedZero && h > 0.0 && hMin < -1e-12 && hMax > 1e-12 {
                    hs.append(0.0)
                    dEs.append(0.0)
                    insertedZero = true
                }
                let e = evalEnergy(buildPoint(h: h, clipSign: nil))
                hs.append(h)
                dEs.append(e.isFinite ? (e - energyStar) : .nan)
            }
            return ModeEnergySliceResult(
                hMin: hMin,
                hMax: hMax,
                hOpt: opt?.hOpt ?? 0.0,
                energyStar: energyStar,
                energyOpt: opt?.energyPerturbed ?? energyStar,
                usedClippedFallback: false,
                samplesH: hs,
                samplesDeltaE: dEs
            )
        } else {
            let hCap = max(max(0.05, 1.0 - maxAlphaStar), abs(opt?.hOpt ?? 0.0))
            let useSign: Double = (opt.map { $0.hOpt < 0.0 ? -1.0 : 1.0 }) ?? 1.0
            for i in 0..<nSamples {
                let t = Double(i) / Double(nSamples - 1)
                let hMag = t * hCap
                let hSigned = useSign * hMag
                let e = (i == 0) ? energyStar : evalEnergy(buildPoint(h: hMag, clipSign: useSign))
                hs.append(hSigned)
                dEs.append(e.isFinite ? (e - energyStar) : .nan)
            }
            if useSign < 0.0 {
                hs.reverse()
                dEs.reverse()
            }
            return ModeEnergySliceResult(
                hMin: useSign < 0.0 ? -hCap : 0.0,
                hMax: useSign < 0.0 ? 0.0 : hCap,
                hOpt: opt?.hOpt ?? 0.0,
                energyStar: energyStar,
                energyOpt: opt?.energyPerturbed ?? energyStar,
                usedClippedFallback: true,
                samplesH: hs,
                samplesDeltaE: dEs
            )
        }
    }
}

extension PhaseFieldFracture2DModel {
    /// Compute the exact Fourier Schur-complement growth-rate map `sigma(qx, qy) = -S(q)` for this model.
    public func stabilityMap(overdrive: Double = 0.03, gridN: Int = 65) -> PhaseFieldGrowthRateMap2D {
        PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: hasPolycrystalElasticContrast ? voigtAverageMaterial : material,
            pfKind: pfKind,
            damageLaw: damageLaw,
            gc: gc,
            ell: ell,
            kRes: kRes,
            kFound: kFound,
            e0: (e0_11, e0_22, e0_g12),
            overdrive: overdrive,
            gridN: gridN,
            irreversible: irreversible,
            irreversibilityMode: irreversibilityMode,
            crackLockThreshold: crackLockThreshold,
            finiteDomain: kFound > 1e-12 ? nil : (mesh.lx, mesh.ly, mesh.bcX, mesh.bcY)
        )
    }

    /// Evaluate León Baldelli & Maurini (2021) Algorithm 2 (`I-StabilityCheck`) on the reduced Hessian `H_tilde`
    /// restricted to the inactive constraint set `N_i(y_i)` (exact `LDL^T` inertia + shifted-Cholesky Lanczos eigenmode).
    public func evalIncrementalStability(
        zFree: [Double],
        mu: Double,
        state: EvalState? = nil,
        alphaLower: [Double]? = nil,
        substrateHistory: SubstratePlasticHistory? = nil,
        kEigenpairs: Int = 6,
        computeSpectrumWhenStable: Bool = false
    ) -> IncrementalStabilityResult {
        let nNodes = mesh.nNodes
        let nFree = mesh.nFree
        let zerosA = [Double](repeating: 0.0, count: nNodes)
        let zerosCoupled = [Double](repeating: 0.0, count: nFree)

        guard zFree.count == nFree else {
            return IncrementalStabilityResult(
                isIncrementallyStable: false, nNeg: -1, eigenvalues: [],
                modeCoupled: zerosCoupled, modeDeltaAlpha: zerosA,
                freeAlphaNodes: 0, freeCoupledDOFs: nFree, fixedMask: [Bool](repeating: false, count: nFree)
            )
        }
        let st = state ?? evalState(wFree: zFree, mu: mu, needJac: true, substrateHistory: substrateHistory)
        guard st.valid, case .sparse(let kFull) = st.stiffness, st.residual.count == nFree else {
            return IncrementalStabilityResult(
                isIncrementallyStable: false, nNeg: -1, eigenvalues: [],
                modeCoupled: zerosCoupled, modeDeltaAlpha: zerosA,
                freeAlphaNodes: 0, freeCoupledDOFs: nFree, fixedMask: [Bool](repeating: false, count: nFree)
            )
        }

        if damageLaw.hasElasticThreshold && elasticThresholdMu > 0.0 && hasTrivialBranch && mu < elasticThresholdMu * (1.0 - 1e-12) && !computeSpectrumWhenStable {
            var maxAlphaZ = 0.0
            for nd in 0..<nNodes {
                let a = zFree[mesh.alphaNodeToCoupled[nd]]
                if a > maxAlphaZ { maxAlphaZ = a }
            }
            if maxAlphaZ <= 1e-7 {
                return IncrementalStabilityResult(
                    isIncrementallyStable: true, nNeg: 0, eigenvalues: [],
                    modeCoupled: zerosCoupled, modeDeltaAlpha: zerosA,
                    freeAlphaNodes: 0, freeCoupledDOFs: mesh.nFreeU,
                    fixedMask: [Bool](repeating: false, count: nFree)
                )
            }
        }

        var maxEqResDensity = 0.0
        for iu in 0..<mesh.nFreeU {
            let rD = abs(st.residual[mesh.uSubToCoupled[iu]]) * Double(max(1, nNodes))
            if rD > maxEqResDensity { maxEqResDensity = rD }
        }
        let inactive = PhaseFieldStabilityAnalyzer.classifyInactiveDamageSet(
            mesh: mesh, zFree: zFree, residual: st.residual, stiffness: kFull,
            alphaLower: alphaLower, maxEqResDensity: maxEqResDensity,
            gc: gc, cw: damageLaw.cw, ell: ell,
            irreversible: irreversible, irreversibilityMode: irreversibilityMode, crackLockThreshold: crackLockThreshold
        )

        var deflateModes: [[Double]] = []
        if mesh.isStructured && !mesh.pinRigidModes && kFound == 0.0 && mesh.bcX == .periodic && mesh.bcY == .periodic {
            var r1 = [Double](repeating: 0.0, count: kFull.n)
            var r2 = [Double](repeating: 0.0, count: kFull.n)
            for nd in 0..<mesh.nNodes {
                let du1 = mesh.u1DOF[nd]
                if du1 >= 0 && !inactive.fixedMask[du1] { r1[du1] = 1.0 }
                let du2 = mesh.u2DOF[nd]
                if du2 >= 0 && !inactive.fixedMask[du2] { r2[du2] = 1.0 }
            }
            deflateModes = [r1, r2]
        }

        return PhaseFieldStabilityAnalyzer.runReducedHessianCheck(
            model: self,
            mesh: mesh,
            zFree: zFree,
            kFull: kFull,
            fixedMask: inactive.fixedMask,
            freeAlphaNodes: inactive.freeConeNodes,
            minA: inactive.minA,
            maxA: inactive.maxA,
            deflateModes: deflateModes,
            kEigenpairs: kEigenpairs,
            computeSpectrumWhenStable: computeSpectrumWhenStable
        )
    }
}

extension BilayerFracture2DModel {
    /// Compute the exact 5-DOF film-interface-substrate Fourier Schur-complement growth-rate map `sigma(qx, qy) = -S(q)`.
    public func stabilityMap(overdrive: Double = 0.03, gridN: Int = 65) -> PhaseFieldGrowthRateMap2D {
        PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: film.hasPolycrystalElasticContrast ? film.voigtAverageMaterial : film.material,
            pfKind: film.pfKind,
            damageLaw: film.damageLaw,
            gc: film.gc,
            ell: film.ell,
            kRes: film.kRes,
            kFound: kInt,
            e0: (film.e0_11, film.e0_22, film.e0_g12),
            overdrive: overdrive,
            gridN: gridN,
            irreversible: film.irreversible,
            irreversibilityMode: film.irreversibilityMode,
            crackLockThreshold: film.crackLockThreshold,
            finiteDomain: (film.mesh.lx, film.mesh.ly, film.mesh.bcX, film.mesh.bcY),
            bilayerSubstrate: substrate
        )
    }

    /// Evaluate León Baldelli & Maurini (2021) Algorithm 2 (`I-StabilityCheck`) on the 5-DOF bilayer reduced Hessian `H_tilde`
    /// restricted to the inactive constraint set `N_i(y_i)`.
    public func evalIncrementalStability(
        zFree: [Double],
        mu: Double,
        state: EvalState? = nil,
        alphaLower: [Double]? = nil,
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil,
        kEigenpairs: Int = 6,
        computeSpectrumWhenStable: Bool = false
    ) -> IncrementalStabilityResult {
        let fMesh = film.mesh
        let nNodes = fMesh.nNodes
        let nFree = nFreeDOFs
        let zerosA = [Double](repeating: 0.0, count: nNodes)
        let zerosCoupled = [Double](repeating: 0.0, count: nFree)

        guard zFree.count == nFree else {
            return IncrementalStabilityResult(
                isIncrementallyStable: false, nNeg: -1, eigenvalues: [],
                modeCoupled: zerosCoupled, modeDeltaAlpha: zerosA,
                freeAlphaNodes: 0, freeCoupledDOFs: nFree, fixedMask: [Bool](repeating: false, count: nFree)
            )
        }
        let kFull: SparseSymmetricCSC
        let residual: [Double]
        if let st = state, st.valid, case .sparse(let kf) = st.stiffness, st.residual.count == nFree {
            kFull = kf
            residual = st.residual
        } else {
            let subHist = subPlasticHistory ?? (hasPlasticContinuumSubstrate ? makeZeroSubstratePlasticHistory() : J2PlasticHistory2D.zero(nGaussPoints: 0))
            let ge = evalEnergyAndGradient(zFree: zFree, mu: mu, subPlasticHistory: subHist, intSlipHistory: intSlipHistory)
            guard ge.valid, let kf = assembleCoupledTangent(zFree: zFree, mu: mu, subPlasticHistory: subHist, intSlipHistory: intSlipHistory) else {
                return IncrementalStabilityResult(
                    isIncrementallyStable: false, nNeg: -1, eigenvalues: [],
                    modeCoupled: zerosCoupled, modeDeltaAlpha: zerosA,
                    freeAlphaNodes: 0, freeCoupledDOFs: nFree, fixedMask: [Bool](repeating: false, count: nFree)
                )
            }
            kFull = kf
            residual = ge.gradient
        }

        if film.damageLaw.hasElasticThreshold && film.elasticThresholdMu > 0.0 && film.hasTrivialBranch && mu < film.elasticThresholdMu * (1.0 - 1e-12) && !computeSpectrumWhenStable {
            var maxAlphaZ = 0.0
            var allAlphaResPos = true
            for nd in 0..<nNodes {
                let daIdx = fMesh.alphaNodeToCoupled[nd]
                let a = zFree[daIdx]
                if a > maxAlphaZ { maxAlphaZ = a }
                if residual[daIdx] <= 0.0 { allAlphaResPos = false }
            }
            var maxFilmU = 0.0
            for iu in 0..<fMesh.nFreeU {
                let au = abs(zFree[fMesh.uSubToCoupled[iu]])
                if au > maxFilmU { maxFilmU = au }
            }
            let uLockTol = 1e-9 * min(1.0, fMesh.hChar)
            if maxAlphaZ <= 1e-7 && maxFilmU <= uLockTol && allAlphaResPos {
                return IncrementalStabilityResult(
                    isIncrementallyStable: true, nNeg: 0, eigenvalues: [],
                    modeCoupled: zerosCoupled, modeDeltaAlpha: zerosA,
                    freeAlphaNodes: 0, freeCoupledDOFs: fMesh.nFreeU + nSubDOFs,
                    fixedMask: [Bool](repeating: false, count: nFree)
                )
            }
        }

        var maxEqResDensity = 0.0
        for iu in 0..<fMesh.nFreeU {
            let rD = abs(residual[fMesh.uSubToCoupled[iu]]) * Double(max(1, nNodes))
            if rD > maxEqResDensity { maxEqResDensity = rD }
        }
        let invEtaNorm = 1.0 / max(1.0, substrate.thicknessRatio)
        for js in 0..<nSubDOFs {
            let rD = abs(residual[nFilmDOFs + js]) * invEtaNorm * Double(max(1, nNodes))
            if rD > maxEqResDensity { maxEqResDensity = rD }
        }
        let inactive = PhaseFieldStabilityAnalyzer.classifyInactiveDamageSet(
            mesh: fMesh, zFree: zFree, residual: residual, stiffness: kFull,
            alphaLower: alphaLower, maxEqResDensity: maxEqResDensity,
            gc: film.gc, cw: film.damageLaw.cw, ell: film.ell,
            irreversible: film.irreversible, irreversibilityMode: film.irreversibilityMode, crackLockThreshold: film.crackLockThreshold
        )

        return PhaseFieldStabilityAnalyzer.runReducedHessianCheck(
            model: self,
            mesh: fMesh,
            zFree: zFree,
            kFull: kFull,
            fixedMask: inactive.fixedMask,
            freeAlphaNodes: inactive.freeConeNodes,
            minA: inactive.minA,
            maxA: inactive.maxA,
            deflateModes: [],
            kEigenpairs: kEigenpairs,
            computeSpectrumWhenStable: computeSpectrumWhenStable
        )
    }

    /// Solve the exact 5-DOF discrete Q1 FEM conic Rayleigh stability problem on the coupled tangent:
    ///   `lambda_cone = min_{da in C} (da^T (K_aa - K_aU K_UU^(-1) K_Ua) da) / (da^T W da)`
    /// where `K_UU` is the joint 4-DOF film+substrate mechanical tangent factored once outside SPG iterations.
    public func evalDiscreteConicStability(
        zFree: [Double],
        mu: Double,
        state: EvalState? = nil,
        alphaLower: [Double]? = nil,
        skipWhenUnconstrainedStable: Bool = false,
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil,
        precomputedUnconstrainedNNeg: Int? = nil,
        precomputedSeedMode: [Double]? = nil
    ) -> DiscreteConicStabilityResult {
        let fMesh = film.mesh
        let nNodes = fMesh.nNodes
        let nFree = nFreeDOFs
        let zerosA = [Double](repeating: 0.0, count: nNodes)
        let zerosCoupled = [Double](repeating: 0.0, count: nFree)

        guard zFree.count == nFree else {
            return DiscreteConicStabilityResult(
                lambdaCone: .nan, nNegUnconstrained: -1, isUnilaterallyStable: false,
                isPurelyBilateral: false, modeDeltaAlpha: zerosA, modeCoupled: zerosCoupled, freeConeNodes: 0
            )
        }
        let st = state ?? evalState(
            wFree: zFree, mu: mu, needJac: true,
            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
        )
        guard st.valid, case .sparse(let kFull) = st.stiffness, st.residual.count == nFree else {
            return DiscreteConicStabilityResult(
                lambdaCone: .nan, nNegUnconstrained: -1, isUnilaterallyStable: false,
                isPurelyBilateral: false, modeDeltaAlpha: zerosA, modeCoupled: zerosCoupled, freeConeNodes: 0
            )
        }

        // Exact analytical lock below AT1 homogeneous elastic threshold only when state is genuinely elastic & alpha residual > 0
        if film.damageLaw.hasElasticThreshold && film.elasticThresholdMu > 0.0 && film.hasTrivialBranch && mu < film.elasticThresholdMu * (1.0 - 1e-12) {
            var maxAlphaZ = 0.0
            var allAlphaResidualPos = true
            for nd in 0..<nNodes {
                let daIdx = fMesh.alphaNodeToCoupled[nd]
                let a = zFree[daIdx]
                if a > maxAlphaZ { maxAlphaZ = a }
                if st.residual[daIdx] <= 0.0 { allAlphaResidualPos = false }
            }
            var maxFilmU = 0.0
            for iu in 0..<fMesh.nFreeU {
                let au = abs(zFree[fMesh.uSubToCoupled[iu]])
                if au > maxFilmU { maxFilmU = au }
            }
            let uLockTol = 1e-9 * min(1.0, fMesh.hChar)
            if maxAlphaZ <= 1e-7 && maxFilmU <= uLockTol && allAlphaResidualPos {
                return DiscreteConicStabilityResult(
                    lambdaCone: .infinity, nNegUnconstrained: 0, isUnilaterallyStable: true,
                    isPurelyBilateral: false, modeDeltaAlpha: zerosA, modeCoupled: zerosCoupled, freeConeNodes: 0
                )
            }
        }

        // Calibrate KKT tolerance against measured equilibrium residual density (normalizing thick substrates by max(1, eta_h))
        var maxEqResDensity = 0.0
        for iu in 0..<fMesh.nFreeU {
            let rD = abs(st.residual[fMesh.uSubToCoupled[iu]]) * Double(max(1, nNodes))
            if rD > maxEqResDensity { maxEqResDensity = rD }
        }
        let invEtaNorm = 1.0 / max(1.0, substrate.thicknessRatio)
        for js in 0..<nSubDOFs {
            let rD = abs(st.residual[nFilmDOFs + js]) * invEtaNorm * Double(max(1, nNodes))
            if rD > maxEqResDensity { maxEqResDensity = rD }
        }
        let cls = PhaseFieldStabilityAnalyzer.classifyInactiveDamageSet(
            mesh: fMesh, zFree: zFree, residual: st.residual, stiffness: kFull,
            alphaLower: alphaLower, maxEqResDensity: maxEqResDensity,
            gc: film.gc, cw: film.damageLaw.cw, ell: film.ell,
            irreversible: film.irreversible, irreversibilityMode: film.irreversibilityMode, crackLockThreshold: film.crackLockThreshold
        )
        let coneKind = cls.coneKind
        let fixedMask = cls.fixedMask
        let freeConeNodes = cls.freeConeNodes
        let hasUnilateralNode = cls.hasUnilateralNode
        let minA = cls.minA
        let maxA = cls.maxA
        let bestTipNd = cls.bestTipNd
        let isPurelyBilateral = !hasUnilateralNode

        guard freeConeNodes > 0 else {
            return DiscreteConicStabilityResult(
                lambdaCone: .infinity, nNegUnconstrained: 0, isUnilaterallyStable: true,
                isPurelyBilateral: false, modeDeltaAlpha: zerosA, modeCoupled: zerosCoupled, freeConeNodes: 0
            )
        }

        var nNegUnconstrained = precomputedUnconstrainedNNeg ?? -1
        var eigSeedV0: [Double]? = precomputedSeedMode
        if precomputedUnconstrainedNNeg == nil {
            let kRed = kFull.withFixedDOFs(fixedMask)
            nNegUnconstrained = AccelerateLA.countNegativeEigenvalues(.sparse(kRed)) ?? -1

            if nNegUnconstrained > 0 && supportsGoldstoneTranslation && (maxA - minA > 1e-3) {
                let rawTrans = translationModes(of: zFree)
                var qTrans: [[Double]] = []
                for raw in rawTrans {
                    var g = raw
                    for i in 0..<g.count where fixedMask[i] { g[i] = 0.0 }
                    for q in qTrans {
                        let c = dotS(g, q)
                        for i in 0..<g.count { g[i] -= c * q[i] }
                    }
                    let ng = normS(g)
                    if ng > 1e-8 {
                        let inv = 1.0 / ng
                        for i in 0..<g.count { g[i] *= inv }
                        qTrans.append(g)
                    }
                }
                if !qTrans.isEmpty {
                    let checkK = min(max(nNegUnconstrained, 1), 4)
                    let fixedDiag = max(1e6, 1e3 * kFull.maxAbsDiagonal())
                    let kRedEig = kFull.withFixedDOFs(fixedMask, diagonal: fixedDiag)
                    let spec = AccelerateLA.lowestSparseEigenpairsCholeskyShift(
                        kRedEig, k: checkK, fixedMask: fixedMask, fixedDiagCutoff: fixedDiag, computeVectors: true
                    )
                    let vals = spec.eigenvalues
                    let vecs = spec.eigenvectors
                    let refPos = vals.first(where: { $0 > 1e-10 }) ?? 0.0
                    let tinyTol = max(1e-5, 1e-3 * refPos)
                    var neutralized = 0
                    for j in 0..<min(checkK, vecs.count) {
                        guard vals[j] < 0.0 else { continue }
                        if abs(vals[j]) < tinyTol, neutralized < qTrans.count {
                            var vj = vecs[j]
                            for i in 0..<vj.count where fixedMask[i] { vj[i] = 0.0 }
                            let normV = normS(vj)
                            if normV > 1e-12 {
                                var projSq = 0.0
                                for q in qTrans {
                                    let c = dotS(vj, q)
                                    projSq += c * c
                                }
                                if sqrt(max(0.0, projSq)) / normV > 0.85 {
                                    neutralized += 1
                                    continue
                                }
                            }
                        }
                        if eigSeedV0 == nil { eigSeedV0 = vecs[j] }
                    }
                    nNegUnconstrained = max(0, nNegUnconstrained - neutralized)
                }
            } else if nNegUnconstrained > 0 && eigSeedV0 == nil {
                let fixedDiag = max(1e6, 1e3 * kFull.maxAbsDiagonal())
                let kRedEig = kFull.withFixedDOFs(fixedMask, diagonal: fixedDiag)
                let spec = AccelerateLA.lowestSparseEigenpairsCholeskyShift(
                    kRedEig, k: 1, fixedMask: fixedMask, fixedDiagCutoff: fixedDiag, computeVectors: true
                )
                eigSeedV0 = spec.eigenvectors.first
            }
        }
        if skipWhenUnconstrainedStable && nNegUnconstrained == 0 {
            return DiscreteConicStabilityResult(
                lambdaCone: .nan, nNegUnconstrained: 0, isUnilaterallyStable: true,
                isPurelyBilateral: isPurelyBilateral, modeDeltaAlpha: zerosA, modeCoupled: zerosCoupled, freeConeNodes: freeConeNodes
            )
        }

        // Factor joint 4-DOF mechanical tangent K_UU once outside SPG iterations
        let nUf = fMesh.nFreeU
        let nUs = nSubDOFs
        let nU = nUf + nUs
        var uFilm = [Double](repeating: 0.0, count: nUf)
        for iu in 0..<nUf { uFilm[iu] = zFree[fMesh.uSubToCoupled[iu]] }
        var uSub = [Double](repeating: 0.0, count: nUs)
        for js in 0..<nUs { uSub[js] = zFree[nFilmDOFs + js] }
        var aNodes = [Double](repeating: 0.0, count: nNodes)
        for nd in 0..<nNodes { aNodes[nd] = min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[nd]])) }

        var (_, kU, _) = evalMechanicalSubproblem(
            uFilm: uFilm, uSub: uSub, alphaNodes: aNodes, mu: mu,
            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory, preconditionerFloor: false
        )
        let diagScale = max(kInt, kU.maxAbsDiagonal())
        if !fMesh.pinRigidModes && !subMesh.pinRigidModes && kU.n > 0 {
            let reg0 = max(1e-10, 1e-9 * diagScale)
            for iu in 0..<kU.n { kU.values[kU.pattern.diagOffsets[iu]] += reg0 }
        }
        var cholU = SparseCholeskyFactor(matrix: kU)
        if !cholU.isCholeskyActive && kU.n > 0 {
            for shiftFactor in [1e-6, 1e-4] {
                var kReg = kU
                let regU = max(1e-10, shiftFactor * diagScale)
                for iu in 0..<kReg.n { kReg.values[kReg.pattern.diagOffsets[iu]] += regU }
                let cand = SparseCholeskyFactor(matrix: kReg)
                if cand.isCholeskyActive {
                    cholU = cand
                    break
                }
            }
        }
        let ldltU: AccelerateLA.SparseLDLTFactor? = (!cholU.isCholeskyActive && kU.n > 0)
            ? AccelerateLA.makeLDLTFactor(kU)
            : nil

        var sqrtW = [Double](repeating: 1.0, count: nNodes)
        var invSqrtW = [Double](repeating: 1.0, count: nNodes)
        var sDiagMax = 1e-12
        for nd in 0..<nNodes {
            let wNd = max(1e-14, fMesh.nodalAreaWeights[nd])
            let sw = sqrt(wNd)
            sqrtW[nd] = sw
            invSqrtW[nd] = 1.0 / sw
            if coneKind[nd] != 0 {
                let d = abs(kFull.diagonal(fMesh.alphaNodeToCoupled[nd])) / wNd
                if d > sDiagMax { sDiagMax = d }
            }
        }
        let sBound = 3.5 * sDiagMax

        func solveMechanicalRelax(_ rhsU: [Double]) -> [Double] {
            if cholU.isCholeskyActive {
                return cholU.solve(rhsU)
            }
            if let ldlt = ldltU, let du = ldlt.solve(rhsU) {
                return du
            }
            return [Double](repeating: 0.0, count: nU)
        }

        func applySymS(_ tildeV: [Double]) -> (sTildeV: [Double], du: [Double]) {
            var zA = [Double](repeating: 0.0, count: nFree)
            for nd in 0..<nNodes where coneKind[nd] != 0 {
                zA[fMesh.alphaNodeToCoupled[nd]] = tildeV[nd] * invSqrtW[nd]
            }
            let kz = kFull.matVec(zA)
            var rhsU = [Double](repeating: 0.0, count: nU)
            for iu in 0..<nUf { rhsU[iu] = kz[fMesh.uSubToCoupled[iu]] }
            for js in 0..<nUs { rhsU[nUf + js] = kz[nFilmDOFs + js] }
            let du = solveMechanicalRelax(rhsU)
            var zFullVec = zA
            for iu in 0..<nUf { zFullVec[fMesh.uSubToCoupled[iu]] = -du[iu] }
            for js in 0..<nUs { zFullVec[nFilmDOFs + js] = -du[nUf + js] }
            let kTotal = kFull.matVec(zFullVec)
            var sTildeV = [Double](repeating: 0.0, count: nNodes)
            for nd in 0..<nNodes where coneKind[nd] != 0 {
                sTildeV[nd] = invSqrtW[nd] * kTotal[fMesh.alphaNodeToCoupled[nd]]
            }
            return (sTildeV, du)
        }

        let seeds = PhaseFieldStabilityAnalyzer.buildDiscreteConicSeeds(
            mesh: fMesh, ell: film.ell, coneKind: coneKind,
            sqrtW: sqrtW, bestTipNd: bestTipNd, eigSeedV0: eigSeedV0
        )

        let conicRes = PhaseFieldStabilityAnalyzer.minimizeGeneralConicRayleigh(
            n: nNodes,
            coneKind: coneKind,
            sMax: sBound,
            maxIters: 40,
            kktTol: 1e-7,
            seeds: seeds
        ) { tv in
            applySymS(tv).sTildeV
        }

        let (daMode, invScale) = PhaseFieldStabilityAnalyzer.canonicalizeConicDeltaAlpha(
            rawTildeMode: conicRes.mode,
            coneKind: coneKind,
            invSqrtW: invSqrtW,
            isPurelyBilateral: isPurelyBilateral
        )

        let (_, duRaw) = applySymS(conicRes.mode)
        var modeCoupled = [Double](repeating: 0.0, count: nFree)
        for nd in 0..<nNodes {
            modeCoupled[fMesh.alphaNodeToCoupled[nd]] = daMode[nd]
        }
        for iu in 0..<nUf {
            modeCoupled[fMesh.uSubToCoupled[iu]] = -duRaw[iu] * invScale
        }
        for js in 0..<nUs {
            modeCoupled[nFilmDOFs + js] = -duRaw[nUf + js] * invScale
        }

        let stabTol = max(1e-5, 1e-5 * sDiagMax)
        return DiscreteConicStabilityResult(
            lambdaCone: conicRes.lambda,
            nNegUnconstrained: nNegUnconstrained,
            isUnilaterallyStable: conicRes.lambda >= -stabTol,
            isPurelyBilateral: isPurelyBilateral,
            modeDeltaAlpha: daMode,
            modeCoupled: modeCoupled,
            freeConeNodes: freeConeNodes
        )
    }

    /// Unified single-pass Ball (`N_i`) + Cone (`N_i ∩ K_0+`) + Schur `L^2` Ritz stability snapshot
    /// sharing one Hessian assembly, one KKT active-set partition, and one factored mechanical block `K_UU`.
    public func evalSpectralStabilitySnapshot(
        zFree: [Double],
        mu: Double,
        alphaLower: [Double]? = nil,
        computeBall: Bool = true,
        computeCone: Bool = true,
        kModes: Int = 6,
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil
    ) -> SpectralStabilitySnapshot2D {
        let fMesh = film.mesh
        let nNodes = fMesh.nNodes
        let nFree = nFreeDOFs
        guard zFree.count == nFree else {
            return SpectralStabilitySnapshot2D(
                mu: mu, maxAlpha: 0.0, freeAlphaNodes: 0, freeCoupledDOFs: nFree,
                nNeg: -1, isIncrementallyStable: false, modes: [], ballSchurRitzEigs: [],
                conic: nil, lambdaConeCoupled: .nan, regime: .stateUnstable
            )
        }
        let maxAlpha = (0..<nNodes).reduce(0.0) { max($0, zFree[fMesh.alphaNodeToCoupled[$1]]) }

        let st = evalState(
            wFree: zFree, mu: mu, needJac: true,
            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
        )
        guard st.valid, case .sparse(let kFull) = st.stiffness, st.residual.count == nFree else {
            return SpectralStabilitySnapshot2D(
                mu: mu, maxAlpha: maxAlpha, freeAlphaNodes: 0, freeCoupledDOFs: nFree,
                nNeg: -1, isIncrementallyStable: false, modes: [], ballSchurRitzEigs: [],
                conic: nil, lambdaConeCoupled: .nan, regime: .stateUnstable
            )
        }

        var maxEqResDensity = 0.0
        for iu in 0..<fMesh.nFreeU {
            let rD = abs(st.residual[fMesh.uSubToCoupled[iu]]) * Double(max(1, nNodes))
            if rD > maxEqResDensity { maxEqResDensity = rD }
        }
        let invEtaNorm = 1.0 / max(1.0, substrate.thicknessRatio)
        for js in 0..<nSubDOFs {
            let rD = abs(st.residual[nFilmDOFs + js]) * invEtaNorm * Double(max(1, nNodes))
            if rD > maxEqResDensity { maxEqResDensity = rD }
        }
        let cls = PhaseFieldStabilityAnalyzer.classifyInactiveDamageSet(
            mesh: fMesh, zFree: zFree, residual: st.residual, stiffness: kFull,
            alphaLower: alphaLower, maxEqResDensity: maxEqResDensity,
            gc: film.gc, cw: film.damageLaw.cw, ell: film.ell,
            irreversible: film.irreversible, irreversibilityMode: film.irreversibilityMode, crackLockThreshold: film.crackLockThreshold
        )
        let coneKind = cls.coneKind
        let fixedMask = cls.fixedMask
        let freeConeNodes = cls.freeConeNodes
        let isPurelyBilateral = !cls.hasUnilateralNode

        var nNeg = 0
        var ballModes: [SpectralMode2D] = []
        var ballPrimarySeed: [Double]? = nil
        var freeCoupledDOFs = fixedMask.reduce(0) { $0 + ($1 ? 0 : 1) }

        if computeBall {
            let inc = PhaseFieldStabilityAnalyzer.runReducedHessianCheck(
                model: self, mesh: fMesh, zFree: zFree, kFull: kFull,
                fixedMask: fixedMask, freeAlphaNodes: freeConeNodes,
                minA: cls.minA, maxA: cls.maxA, deflateModes: [],
                kEigenpairs: max(1, kModes), computeSpectrumWhenStable: (freeConeNodes > 0)
            )
            nNeg = inc.nNeg
            ballModes = inc.modes
            freeCoupledDOFs = inc.freeCoupledDOFs
            if nNeg > 0 { ballPrimarySeed = inc.modeCoupled }
        }

        guard freeConeNodes > 0 else {
            let conicEmpty = computeCone ? DiscreteConicStabilityResult(
                lambdaCone: .infinity, nNegUnconstrained: max(0, nNeg), isUnilaterallyStable: true,
                isPurelyBilateral: false,
                modeDeltaAlpha: [Double](repeating: 0.0, count: nNodes),
                modeCoupled: [Double](repeating: 0.0, count: nFree),
                freeConeNodes: 0
            ) : nil
            return SpectralStabilitySnapshot2D(
                mu: mu, maxAlpha: maxAlpha, freeAlphaNodes: 0, freeCoupledDOFs: freeCoupledDOFs,
                nNeg: nNeg, isIncrementallyStable: (nNeg == 0), modes: ballModes, ballSchurRitzEigs: [],
                conic: conicEmpty, lambdaConeCoupled: .infinity, regime: .purelyElastic
            )
        }

        let nUf = fMesh.nFreeU
        let nUs = nSubDOFs
        let nU = nUf + nUs
        var uFilm = [Double](repeating: 0.0, count: nUf)
        for iu in 0..<nUf { uFilm[iu] = zFree[fMesh.uSubToCoupled[iu]] }
        var uSub = [Double](repeating: 0.0, count: nUs)
        for js in 0..<nUs { uSub[js] = zFree[nFilmDOFs + js] }
        var aNodes = [Double](repeating: 0.0, count: nNodes)
        for nd in 0..<nNodes { aNodes[nd] = min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[nd]])) }

        var (_, kU, _) = evalMechanicalSubproblem(
            uFilm: uFilm, uSub: uSub, alphaNodes: aNodes, mu: mu,
            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory, preconditionerFloor: false
        )
        let diagScale = max(kInt, kU.maxAbsDiagonal())
        if !fMesh.pinRigidModes && !subMesh.pinRigidModes && kU.n > 0 {
            let reg0 = max(1e-10, 1e-9 * diagScale)
            for iu in 0..<kU.n { kU.values[kU.pattern.diagOffsets[iu]] += reg0 }
        }
        var cholU = SparseCholeskyFactor(matrix: kU)
        if !cholU.isCholeskyActive && kU.n > 0 {
            for shiftFactor in [1e-6, 1e-4] {
                var kReg = kU
                let regU = max(1e-10, shiftFactor * diagScale)
                for iu in 0..<kReg.n { kReg.values[kReg.pattern.diagOffsets[iu]] += regU }
                let cand = SparseCholeskyFactor(matrix: kReg)
                if cand.isCholeskyActive { cholU = cand; break }
            }
        }
        let ldltU: AccelerateLA.SparseLDLTFactor? = (!cholU.isCholeskyActive && kU.n > 0)
            ? AccelerateLA.makeLDLTFactor(kU) : nil

        var sqrtW = [Double](repeating: 1.0, count: nNodes)
        var invSqrtW = [Double](repeating: 1.0, count: nNodes)
        var sDiagMax = 1e-12
        for nd in 0..<nNodes {
            let wNd = max(1e-14, fMesh.nodalAreaWeights[nd])
            let sw = sqrt(wNd)
            sqrtW[nd] = sw
            invSqrtW[nd] = 1.0 / sw
            if coneKind[nd] != 0 {
                let d = abs(kFull.diagonal(fMesh.alphaNodeToCoupled[nd])) / wNd
                if d > sDiagMax { sDiagMax = d }
            }
        }
        let sBound = 3.5 * sDiagMax

        func solveMechanicalRelax(_ rhsU: [Double]) -> [Double] {
            if cholU.isCholeskyActive { return cholU.solve(rhsU) }
            if let ldlt = ldltU, let du = ldlt.solve(rhsU) { return du }
            return [Double](repeating: 0.0, count: nU)
        }
        func applySymS(_ tildeV: [Double]) -> (sTildeV: [Double], du: [Double]) {
            var zA = [Double](repeating: 0.0, count: nFree)
            for nd in 0..<nNodes where coneKind[nd] != 0 {
                zA[fMesh.alphaNodeToCoupled[nd]] = tildeV[nd] * invSqrtW[nd]
            }
            let kz = kFull.matVec(zA)
            var rhsU = [Double](repeating: 0.0, count: nU)
            for iu in 0..<nUf { rhsU[iu] = kz[fMesh.uSubToCoupled[iu]] }
            for js in 0..<nUs { rhsU[nUf + js] = kz[nFilmDOFs + js] }
            let du = solveMechanicalRelax(rhsU)
            var zFullVec = zA
            for iu in 0..<nUf { zFullVec[fMesh.uSubToCoupled[iu]] = -du[iu] }
            for js in 0..<nUs { zFullVec[nFilmDOFs + js] = -du[nUf + js] }
            let kTotal = kFull.matVec(zFullVec)
            var sTildeV = [Double](repeating: 0.0, count: nNodes)
            for nd in 0..<nNodes where coneKind[nd] != 0 {
                sTildeV[nd] = invSqrtW[nd] * kTotal[fMesh.alphaNodeToCoupled[nd]]
            }
            return (sTildeV, du)
        }

        var conicResult: DiscreteConicStabilityResult? = nil
        var lambdaConeCoupled = Double.nan
        if computeCone {
            if !computeBall {
                let inc = PhaseFieldStabilityAnalyzer.runReducedHessianCheck(
                    model: self, mesh: fMesh, zFree: zFree, kFull: kFull,
                    fixedMask: fixedMask, freeAlphaNodes: freeConeNodes,
                    minA: cls.minA, maxA: cls.maxA, deflateModes: [],
                    kEigenpairs: 1, computeSpectrumWhenStable: false
                )
                nNeg = inc.nNeg
                freeCoupledDOFs = inc.freeCoupledDOFs
                if nNeg > 0 { ballPrimarySeed = inc.modeCoupled }
            }
            let seeds = PhaseFieldStabilityAnalyzer.buildDiscreteConicSeeds(
                mesh: fMesh, ell: film.ell, coneKind: coneKind,
                sqrtW: sqrtW, bestTipNd: cls.bestTipNd, eigSeedV0: ballPrimarySeed
            )
            let conicRes = PhaseFieldStabilityAnalyzer.minimizeGeneralConicRayleigh(
                n: nNodes, coneKind: coneKind, sMax: sBound, maxIters: 40, kktTol: 1e-7, seeds: seeds
            ) { tv in applySymS(tv).sTildeV }
            let (daMode, invScale) = PhaseFieldStabilityAnalyzer.canonicalizeConicDeltaAlpha(
                rawTildeMode: conicRes.mode, coneKind: coneKind, invSqrtW: invSqrtW, isPurelyBilateral: isPurelyBilateral
            )
            let (_, duRaw) = applySymS(conicRes.mode)
            var modeCoupled = [Double](repeating: 0.0, count: nFree)
            for nd in 0..<nNodes { modeCoupled[fMesh.alphaNodeToCoupled[nd]] = daMode[nd] }
            for iu in 0..<nUf { modeCoupled[fMesh.uSubToCoupled[iu]] = -duRaw[iu] * invScale }
            for js in 0..<nUs { modeCoupled[nFilmDOFs + js] = -duRaw[nUf + js] * invScale }
            let stabTol = max(1e-5, 1e-5 * sDiagMax)
            conicResult = DiscreteConicStabilityResult(
                lambdaCone: conicRes.lambda, nNegUnconstrained: nNeg,
                isUnilaterallyStable: conicRes.lambda >= -stabTol,
                isPurelyBilateral: isPurelyBilateral,
                modeDeltaAlpha: daMode, modeCoupled: modeCoupled, freeConeNodes: freeConeNodes
            )
            lambdaConeCoupled = PhaseFieldStabilityAnalyzer.coupledRayleighQuotient(
                kFull: kFull, fixedMask: fixedMask, vector: modeCoupled
            )
        }

        let ritz: (perModeRayleigh: [Double], ritzEigs: [Double])
        if ballModes.isEmpty && conicResult == nil {
            ritz = ([], [])
        } else {
            ritz = PhaseFieldStabilityAnalyzer.computeSchurRayleighAndRitz(
                nNodes: nNodes, coneKind: coneKind, sqrtW: sqrtW,
                modeDeltaAlphas: ballModes.map(\.modeDeltaAlpha),
                isGoldstoneFlags: ballModes.map(\.isGoldstone),
                extraRitzDeltaAlpha: conicResult?.modeDeltaAlpha
            ) { tv in applySymS(tv).sTildeV }
        }

        var enrichedModes: [SpectralMode2D] = []
        enrichedModes.reserveCapacity(ballModes.count)
        for (i, m) in ballModes.enumerated() {
            enrichedModes.append(SpectralMode2D(
                index: m.index,
                eigenvalueCoupled: m.eigenvalueCoupled,
                schurRayleigh: ritz.perModeRayleigh[i],
                modeCoupled: m.modeCoupled,
                modeDeltaAlpha: m.modeDeltaAlpha,
                damageFraction: m.damageFraction,
                isGoldstone: m.isGoldstone
            ))
        }

        let regime = PhaseFieldStabilityAnalyzer.classifyRegime(
            freeAlphaNodes: freeConeNodes,
            nNeg: nNeg,
            isConicStable: conicResult?.isUnilaterallyStable
        )
        return SpectralStabilitySnapshot2D(
            mu: mu, maxAlpha: maxAlpha, freeAlphaNodes: freeConeNodes, freeCoupledDOFs: freeCoupledDOFs,
            nNeg: nNeg, isIncrementallyStable: (nNeg == 0), modes: enrichedModes,
            ballSchurRitzEigs: ritz.ritzEigs, conic: conicResult,
            lambdaConeCoupled: lambdaConeCoupled, regime: regime
        )
    }
}

extension PhaseFieldFracture2DModel {

    /// Solve the discrete Q1 FEM conic Rayleigh stability problem directly on the assembled sparse Hessian:
    ///   `lambda_cone = min_{da in C} (da^T (K_aa - K_au K_uu^(-1) K_ua) da) / (da^T W da)`
    /// where `K_uu` is factored once and active nodal bounds are enforced via first-order KKT multipliers.
    public func evalDiscreteConicStability(
        zFree: [Double],
        mu: Double,
        state: EvalState? = nil,
        alphaLower: [Double]? = nil,
        skipWhenUnconstrainedStable: Bool = false,
        substrateHistory: SubstratePlasticHistory? = nil,
        precomputedUnconstrainedNNeg: Int? = nil,
        precomputedSeedMode: [Double]? = nil
    ) -> DiscreteConicStabilityResult {
        let nNodes = mesh.nNodes
        let nFree = mesh.nFree
        let zerosA = [Double](repeating: 0.0, count: nNodes)
        let zerosCoupled = [Double](repeating: 0.0, count: nFree)

        let st = state ?? evalState(wFree: zFree, mu: mu, needJac: true, substrateHistory: substrateHistory)
        guard st.valid, case .sparse(let kFull) = st.stiffness, st.residual.count == nFree else {
            return DiscreteConicStabilityResult(
                lambdaCone: .nan, nNegUnconstrained: -1, isUnilaterallyStable: true,
                isPurelyBilateral: false, modeDeltaAlpha: zerosA, modeCoupled: zerosCoupled, freeConeNodes: 0
            )
        }

        // Exact analytical lock below elastic threshold when alpha == 0 everywhere
        if damageLaw.hasElasticThreshold && elasticThresholdMu > 0.0 && hasTrivialBranch && mu < elasticThresholdMu * (1.0 - 1e-12) {
            var maxAlphaZ = 0.0
            for nd in 0..<nNodes {
                let a = zFree[mesh.alphaNodeToCoupled[nd]]
                if a > maxAlphaZ { maxAlphaZ = a }
            }
            if maxAlphaZ <= 1e-7 {
                return DiscreteConicStabilityResult(
                    lambdaCone: .infinity, nNegUnconstrained: 0, isUnilaterallyStable: true,
                    isPurelyBilateral: false, modeDeltaAlpha: zerosA, modeCoupled: zerosCoupled, freeConeNodes: 0
                )
            }
        }

        // Calibrate KKT tolerance against measured equilibrium residual density on unconstrained DOFs
        var maxEqResDensity = 0.0
        for iu in 0..<mesh.nFreeU {
            let rD = abs(st.residual[mesh.uSubToCoupled[iu]]) * Double(max(1, nNodes))
            if rD > maxEqResDensity { maxEqResDensity = rD }
        }
        let cls = PhaseFieldStabilityAnalyzer.classifyInactiveDamageSet(
            mesh: mesh, zFree: zFree, residual: st.residual, stiffness: kFull,
            alphaLower: alphaLower, maxEqResDensity: maxEqResDensity,
            gc: gc, cw: damageLaw.cw, ell: ell,
            irreversible: irreversible, irreversibilityMode: irreversibilityMode, crackLockThreshold: crackLockThreshold
        )
        let coneKind = cls.coneKind
        let fixedMask = cls.fixedMask
        let freeConeNodes = cls.freeConeNodes
        let hasUnilateralNode = cls.hasUnilateralNode
        let minA = cls.minA
        let maxA = cls.maxA
        let bestTipNd = cls.bestTipNd
        let isPurelyBilateral = !hasUnilateralNode

        guard freeConeNodes > 0 else {
            return DiscreteConicStabilityResult(
                lambdaCone: .infinity, nNegUnconstrained: 0, isUnilaterallyStable: true,
                isPurelyBilateral: false, modeDeltaAlpha: zerosA, modeCoupled: zerosCoupled, freeConeNodes: 0
            )
        }

        var nNegUnconstrained = precomputedUnconstrainedNNeg ?? -1
        var eigSeedV0: [Double]? = precomputedSeedMode
        if precomputedUnconstrainedNNeg == nil {
            let kRed = kFull.withFixedDOFs(fixedMask)
            nNegUnconstrained = AccelerateLA.countNegativeEigenvalues(.sparse(kRed)) ?? -1

            // Neutralize pure Goldstone rigid translations on inhomogeneous periodic domains (with full S-orthonormalization)
            if nNegUnconstrained > 0 && supportsGoldstoneTranslation && (maxA - minA > 1e-3) {
                let rawTrans = translationModes(of: zFree)
                var qTrans: [[Double]] = []
                for raw in rawTrans {
                    var g = raw
                    for i in 0..<g.count where fixedMask[i] { g[i] = 0.0 }
                    for q in qTrans {
                        let c = dotS(g, q)
                        for i in 0..<g.count { g[i] -= c * q[i] }
                    }
                    let ng = normS(g)
                    if ng > 1e-8 {
                        let inv = 1.0 / ng
                        for i in 0..<g.count { g[i] *= inv }
                        qTrans.append(g)
                    }
                }
                if !qTrans.isEmpty {
                    let checkK = min(max(nNegUnconstrained, 1), 4)
                    let fixedDiag = max(1e6, 1e3 * kFull.maxAbsDiagonal())
                    let kRedEig = kFull.withFixedDOFs(fixedMask, diagonal: fixedDiag)
                    let spec = AccelerateLA.lowestSparseEigenpairsCholeskyShift(
                        kRedEig, k: checkK, fixedMask: fixedMask, fixedDiagCutoff: fixedDiag, computeVectors: true
                    )
                    let vals = spec.eigenvalues
                    let vecs = spec.eigenvectors
                    let refPos = vals.first(where: { $0 > 1e-10 }) ?? 0.0
                    let tinyTol = max(1e-5, 1e-3 * refPos)
                    var neutralized = 0
                    for j in 0..<min(checkK, vecs.count) {
                        guard vals[j] < 0.0 else { continue }
                        if abs(vals[j]) < tinyTol, neutralized < qTrans.count {
                            var vj = vecs[j]
                            for i in 0..<vj.count where fixedMask[i] { vj[i] = 0.0 }
                            let normV = normS(vj)
                            if normV > 1e-12 {
                                var projSq = 0.0
                                for q in qTrans {
                                    let c = dotS(vj, q)
                                    projSq += c * c
                                }
                                if sqrt(max(0.0, projSq)) / normV > 0.85 {
                                    neutralized += 1
                                    continue
                                }
                            }
                        }
                        if eigSeedV0 == nil { eigSeedV0 = vecs[j] }
                    }
                    nNegUnconstrained = max(0, nNegUnconstrained - neutralized)
                }
            } else if nNegUnconstrained > 0 && eigSeedV0 == nil {
                let fixedDiag = max(1e6, 1e3 * kFull.maxAbsDiagonal())
                let kRedEig = kFull.withFixedDOFs(fixedMask, diagonal: fixedDiag)
                let spec = AccelerateLA.lowestSparseEigenpairsCholeskyShift(
                    kRedEig, k: 1, fixedMask: fixedMask, fixedDiagCutoff: fixedDiag, computeVectors: true
                )
                eigSeedV0 = spec.eigenvectors.first
            }
        }
        if skipWhenUnconstrainedStable && nNegUnconstrained == 0 {
            return DiscreteConicStabilityResult(
                lambdaCone: .nan, nNegUnconstrained: 0, isUnilaterallyStable: true,
                isPurelyBilateral: isPurelyBilateral, modeDeltaAlpha: zerosA, modeCoupled: zerosCoupled, freeConeNodes: freeConeNodes
            )
        }

        // Factor K_uu once at current (u, alpha) state (regularizing rigid modes only if completely unpinned)
        var uSub = [Double](repeating: 0.0, count: mesh.nFreeU)
        for iu in 0..<mesh.nFreeU { uSub[iu] = zFree[mesh.uSubToCoupled[iu]] }
        var aNodes = [Double](repeating: 0.0, count: nNodes)
        for nd in 0..<nNodes { aNodes[nd] = min(1.0, max(0.0, zFree[mesh.alphaNodeToCoupled[nd]])) }
        var (_, kU, _) = evalDisplacementSubproblem(
            uSub: uSub, alphaNodes: aNodes, mu: mu,
            substrateHistory: substrateHistory, preconditionerFloor: false
        )
        let rigidSlideRisk = (kFound == 0.0 || (hasNonlinearSubstrate && substrateHardeningH == 0.0))
        let needRigidFilter = (mesh.isStructured && !mesh.pinRigidModes && kFound == 0.0 && mesh.bcX == .periodic && mesh.bcY == .periodic)
        if !mesh.pinRigidModes && rigidSlideRisk && (mesh.isStructured ? (mesh.bcX != .dirichlet && mesh.bcY != .dirichlet) : !mesh.hasDirichletU) && kU.n > 0 {
            let regU = max(1e-10, 1e-9 * kU.maxAbsDiagonal())
            for iu in 0..<kU.n {
                kU.values[kU.pattern.diagOffsets[iu]] += regU
            }
        }
        let cholU = SparseCholeskyFactor(matrix: kU)
        let ldltU: AccelerateLA.SparseLDLTFactor? = (!cholU.isCholeskyActive && kU.n > 0)
            ? AccelerateLA.makeLDLTFactor(kU) : nil

        // Exact area-weighted coordinates vTilde_nd = sqrt(w_nd) * da_nd so S_tilde = W^(-1/2) S_Q1 W^(-1/2) is symmetric in O(1) units
        var sqrtW = [Double](repeating: 1.0, count: nNodes)
        var invSqrtW = [Double](repeating: 1.0, count: nNodes)
        var sDiagMax = 1e-12
        for nd in 0..<nNodes {
            let wNd = max(1e-14, mesh.nodalAreaWeights[nd])
            let sw = sqrt(wNd)
            sqrtW[nd] = sw
            invSqrtW[nd] = 1.0 / sw
            if coneKind[nd] != 0 {
                let d = abs(kFull.diagonal(mesh.alphaNodeToCoupled[nd])) / wNd
                if d > sDiagMax { sDiagMax = d }
            }
        }
        let sBound = 3.5 * sDiagMax

        func solveDisplacementRelax(_ rhsU: [Double]) -> [Double] {
            var du: [Double]
            if cholU.isCholeskyActive {
                du = cholU.solve(rhsU)
            } else if let ldlt = ldltU, let directDU = ldlt.solve(rhsU) {
                du = directDU
            } else {
                du = [Double](repeating: 0.0, count: mesh.nFreeU)
            }
            if needRigidFilter && nNodes > 0 {
                var sum1 = 0.0, sum2 = 0.0, wSum = 0.0
                for nd in 0..<nNodes {
                    let w = mesh.nodalAreaWeights[nd]
                    let i1 = mesh.u1SubDOF[nd]
                    let i2 = mesh.u2SubDOF[nd]
                    if i1 >= 0 { sum1 += w * du[i1] }
                    if i2 >= 0 { sum2 += w * du[i2] }
                    wSum += w
                }
                if wSum > 1e-14 {
                    let mean1 = sum1 / wSum
                    let mean2 = sum2 / wSum
                    for nd in 0..<nNodes {
                        let i1 = mesh.u1SubDOF[nd]
                        let i2 = mesh.u2SubDOF[nd]
                        if i1 >= 0 { du[i1] -= mean1 }
                        if i2 >= 0 { du[i2] -= mean2 }
                    }
                }
            }
            return du
        }

        func applySymS(_ tildeV: [Double]) -> (sTildeV: [Double], du: [Double]) {
            var zA = [Double](repeating: 0.0, count: nFree)
            for nd in 0..<nNodes where coneKind[nd] != 0 {
                zA[mesh.alphaNodeToCoupled[nd]] = tildeV[nd] * invSqrtW[nd]
            }
            let kz = kFull.matVec(zA)
            var rhsU = [Double](repeating: 0.0, count: mesh.nFreeU)
            for iu in 0..<mesh.nFreeU {
                rhsU[iu] = kz[mesh.uSubToCoupled[iu]]
            }
            let du = solveDisplacementRelax(rhsU)
            var zFullVec = zA
            for iu in 0..<mesh.nFreeU {
                zFullVec[mesh.uSubToCoupled[iu]] = -du[iu]
            }
            let kTotal = kFull.matVec(zFullVec)
            var sTildeV = [Double](repeating: 0.0, count: nNodes)
            for nd in 0..<nNodes where coneKind[nd] != 0 {
                sTildeV[nd] = invSqrtW[nd] * kTotal[mesh.alphaNodeToCoupled[nd]]
            }
            return (sTildeV, du)
        }

        let seeds = PhaseFieldStabilityAnalyzer.buildDiscreteConicSeeds(
            mesh: mesh, ell: ell, coneKind: coneKind,
            sqrtW: sqrtW, bestTipNd: bestTipNd, eigSeedV0: eigSeedV0
        )

        let conicRes = PhaseFieldStabilityAnalyzer.minimizeGeneralConicRayleigh(
            n: nNodes,
            coneKind: coneKind,
            sMax: sBound,
            maxIters: 40,
            kktTol: 1e-7,
            seeds: seeds
        ) { tv in
            applySymS(tv).sTildeV
        }

        // Recover physical nodal mode scaled to max |delta_alpha| = 1 (with positive peak canonicalization if bilateral)
        let (daMode, invScale) = PhaseFieldStabilityAnalyzer.canonicalizeConicDeltaAlpha(
            rawTildeMode: conicRes.mode,
            coneKind: coneKind,
            invSqrtW: invSqrtW,
            isPurelyBilateral: isPurelyBilateral
        )

        let (_, duRaw) = applySymS(conicRes.mode)
        var modeCoupled = [Double](repeating: 0.0, count: nFree)
        for nd in 0..<nNodes {
            modeCoupled[mesh.alphaNodeToCoupled[nd]] = daMode[nd]
        }
        for iu in 0..<mesh.nFreeU {
            modeCoupled[mesh.uSubToCoupled[iu]] = -duRaw[iu] * invScale
        }

        let stabTol = max(1e-5, 1e-5 * sDiagMax)
        return DiscreteConicStabilityResult(
            lambdaCone: conicRes.lambda,
            nNegUnconstrained: nNegUnconstrained,
            isUnilaterallyStable: conicRes.lambda >= -stabTol,
            isPurelyBilateral: isPurelyBilateral,
            modeDeltaAlpha: daMode,
            modeCoupled: modeCoupled,
            freeConeNodes: freeConeNodes
        )
    }

    /// Unified single-pass Ball (`N_i`) + Cone (`N_i ∩ K_0+`) + Schur `L^2` Ritz stability snapshot
    /// sharing one Hessian assembly, one KKT active-set partition, and one factored `K_UU` block.
    public func evalSpectralStabilitySnapshot(
        zFree: [Double],
        mu: Double,
        alphaLower: [Double]? = nil,
        computeBall: Bool = true,
        computeCone: Bool = true,
        kModes: Int = 6,
        substrateHistory: SubstratePlasticHistory? = nil
    ) -> SpectralStabilitySnapshot2D {
        let nNodes = mesh.nNodes
        let nFree = mesh.nFree
        guard zFree.count == nFree else {
            return SpectralStabilitySnapshot2D(
                mu: mu, maxAlpha: 0.0, freeAlphaNodes: 0, freeCoupledDOFs: nFree,
                nNeg: -1, isIncrementallyStable: false, modes: [], ballSchurRitzEigs: [],
                conic: nil, lambdaConeCoupled: .nan, regime: .stateUnstable
            )
        }
        let maxAlpha = (0..<nNodes).reduce(0.0) { max($0, zFree[mesh.alphaNodeToCoupled[$1]]) }

        let st = evalState(wFree: zFree, mu: mu, needJac: true, substrateHistory: substrateHistory)
        guard st.valid, case .sparse(let kFull) = st.stiffness, st.residual.count == nFree else {
            return SpectralStabilitySnapshot2D(
                mu: mu, maxAlpha: maxAlpha, freeAlphaNodes: 0, freeCoupledDOFs: nFree,
                nNeg: -1, isIncrementallyStable: false, modes: [], ballSchurRitzEigs: [],
                conic: nil, lambdaConeCoupled: .nan, regime: .stateUnstable
            )
        }

        var maxEqResDensity = 0.0
        for iu in 0..<mesh.nFreeU {
            let rD = abs(st.residual[mesh.uSubToCoupled[iu]]) * Double(max(1, nNodes))
            if rD > maxEqResDensity { maxEqResDensity = rD }
        }
        let cls = PhaseFieldStabilityAnalyzer.classifyInactiveDamageSet(
            mesh: mesh, zFree: zFree, residual: st.residual, stiffness: kFull,
            alphaLower: alphaLower, maxEqResDensity: maxEqResDensity,
            gc: gc, cw: damageLaw.cw, ell: ell,
            irreversible: irreversible, irreversibilityMode: irreversibilityMode, crackLockThreshold: crackLockThreshold
        )
        let coneKind = cls.coneKind
        let fixedMask = cls.fixedMask
        let freeConeNodes = cls.freeConeNodes
        let isPurelyBilateral = !cls.hasUnilateralNode

        var deflateModes: [[Double]] = []
        if mesh.isStructured && !mesh.pinRigidModes && kFound == 0.0 && mesh.bcX == .periodic && mesh.bcY == .periodic {
            var r1 = [Double](repeating: 0.0, count: kFull.n)
            var r2 = [Double](repeating: 0.0, count: kFull.n)
            for nd in 0..<nNodes {
                let du1 = mesh.u1DOF[nd]
                if du1 >= 0 && !fixedMask[du1] { r1[du1] = 1.0 }
                let du2 = mesh.u2DOF[nd]
                if du2 >= 0 && !fixedMask[du2] { r2[du2] = 1.0 }
            }
            deflateModes = [r1, r2]
        }

        var nNeg = 0
        var ballModes: [SpectralMode2D] = []
        var ballPrimarySeed: [Double]? = nil
        var freeCoupledDOFs = fixedMask.reduce(0) { $0 + ($1 ? 0 : 1) }

        if computeBall {
            let inc = PhaseFieldStabilityAnalyzer.runReducedHessianCheck(
                model: self, mesh: mesh, zFree: zFree, kFull: kFull,
                fixedMask: fixedMask, freeAlphaNodes: freeConeNodes,
                minA: cls.minA, maxA: cls.maxA, deflateModes: deflateModes,
                kEigenpairs: max(1, kModes), computeSpectrumWhenStable: (freeConeNodes > 0)
            )
            nNeg = inc.nNeg
            ballModes = inc.modes
            freeCoupledDOFs = inc.freeCoupledDOFs
            if nNeg > 0 { ballPrimarySeed = inc.modeCoupled }
        }

        guard freeConeNodes > 0 else {
            let conicEmpty = computeCone ? DiscreteConicStabilityResult(
                lambdaCone: .infinity, nNegUnconstrained: max(0, nNeg), isUnilaterallyStable: true,
                isPurelyBilateral: false,
                modeDeltaAlpha: [Double](repeating: 0.0, count: nNodes),
                modeCoupled: [Double](repeating: 0.0, count: nFree),
                freeConeNodes: 0
            ) : nil
            return SpectralStabilitySnapshot2D(
                mu: mu, maxAlpha: maxAlpha, freeAlphaNodes: 0, freeCoupledDOFs: freeCoupledDOFs,
                nNeg: nNeg, isIncrementallyStable: (nNeg == 0), modes: ballModes, ballSchurRitzEigs: [],
                conic: conicEmpty, lambdaConeCoupled: .infinity, regime: .purelyElastic
            )
        }

        var uSub = [Double](repeating: 0.0, count: mesh.nFreeU)
        for iu in 0..<mesh.nFreeU { uSub[iu] = zFree[mesh.uSubToCoupled[iu]] }
        var aNodes = [Double](repeating: 0.0, count: nNodes)
        for nd in 0..<nNodes { aNodes[nd] = min(1.0, max(0.0, zFree[mesh.alphaNodeToCoupled[nd]])) }
        var (_, kU, _) = evalDisplacementSubproblem(
            uSub: uSub, alphaNodes: aNodes, mu: mu,
            substrateHistory: substrateHistory, preconditionerFloor: false
        )
        let rigidSlideRisk = (kFound == 0.0 || (hasNonlinearSubstrate && substrateHardeningH == 0.0))
        let needRigidFilter = (mesh.isStructured && !mesh.pinRigidModes && kFound == 0.0 && mesh.bcX == .periodic && mesh.bcY == .periodic)
        if !mesh.pinRigidModes && rigidSlideRisk && (mesh.isStructured ? (mesh.bcX != .dirichlet && mesh.bcY != .dirichlet) : !mesh.hasDirichletU) && kU.n > 0 {
            let regU = max(1e-10, 1e-9 * kU.maxAbsDiagonal())
            for iu in 0..<kU.n { kU.values[kU.pattern.diagOffsets[iu]] += regU }
        }
        let cholU = SparseCholeskyFactor(matrix: kU)
        let ldltU: AccelerateLA.SparseLDLTFactor? = (!cholU.isCholeskyActive && kU.n > 0)
            ? AccelerateLA.makeLDLTFactor(kU) : nil

        var sqrtW = [Double](repeating: 1.0, count: nNodes)
        var invSqrtW = [Double](repeating: 1.0, count: nNodes)
        var sDiagMax = 1e-12
        for nd in 0..<nNodes {
            let wNd = max(1e-14, mesh.nodalAreaWeights[nd])
            let sw = sqrt(wNd)
            sqrtW[nd] = sw
            invSqrtW[nd] = 1.0 / sw
            if coneKind[nd] != 0 {
                let d = abs(kFull.diagonal(mesh.alphaNodeToCoupled[nd])) / wNd
                if d > sDiagMax { sDiagMax = d }
            }
        }
        let sBound = 3.5 * sDiagMax

        func solveDisplacementRelax(_ rhsU: [Double]) -> [Double] {
            var du: [Double]
            if cholU.isCholeskyActive {
                du = cholU.solve(rhsU)
            } else if let ldlt = ldltU, let directDU = ldlt.solve(rhsU) {
                du = directDU
            } else {
                du = [Double](repeating: 0.0, count: mesh.nFreeU)
            }
            if needRigidFilter && nNodes > 0 {
                var sum1 = 0.0, sum2 = 0.0, wSum = 0.0
                for nd in 0..<nNodes {
                    let w = mesh.nodalAreaWeights[nd]
                    let i1 = mesh.u1SubDOF[nd]
                    let i2 = mesh.u2SubDOF[nd]
                    if i1 >= 0 { sum1 += w * du[i1] }
                    if i2 >= 0 { sum2 += w * du[i2] }
                    wSum += w
                }
                if wSum > 1e-14 {
                    let mean1 = sum1 / wSum
                    let mean2 = sum2 / wSum
                    for nd in 0..<nNodes {
                        let i1 = mesh.u1SubDOF[nd]
                        let i2 = mesh.u2SubDOF[nd]
                        if i1 >= 0 { du[i1] -= mean1 }
                        if i2 >= 0 { du[i2] -= mean2 }
                    }
                }
            }
            return du
        }
        func applySymS(_ tildeV: [Double]) -> (sTildeV: [Double], du: [Double]) {
            var zA = [Double](repeating: 0.0, count: nFree)
            for nd in 0..<nNodes where coneKind[nd] != 0 {
                zA[mesh.alphaNodeToCoupled[nd]] = tildeV[nd] * invSqrtW[nd]
            }
            let kz = kFull.matVec(zA)
            var rhsU = [Double](repeating: 0.0, count: mesh.nFreeU)
            for iu in 0..<mesh.nFreeU { rhsU[iu] = kz[mesh.uSubToCoupled[iu]] }
            let du = solveDisplacementRelax(rhsU)
            var zFullVec = zA
            for iu in 0..<mesh.nFreeU { zFullVec[mesh.uSubToCoupled[iu]] = -du[iu] }
            let kTotal = kFull.matVec(zFullVec)
            var sTildeV = [Double](repeating: 0.0, count: nNodes)
            for nd in 0..<nNodes where coneKind[nd] != 0 {
                sTildeV[nd] = invSqrtW[nd] * kTotal[mesh.alphaNodeToCoupled[nd]]
            }
            return (sTildeV, du)
        }

        var conicResult: DiscreteConicStabilityResult? = nil
        var lambdaConeCoupled = Double.nan
        if computeCone {
            if !computeBall {
                let inc = PhaseFieldStabilityAnalyzer.runReducedHessianCheck(
                    model: self, mesh: mesh, zFree: zFree, kFull: kFull,
                    fixedMask: fixedMask, freeAlphaNodes: freeConeNodes,
                    minA: cls.minA, maxA: cls.maxA, deflateModes: deflateModes,
                    kEigenpairs: 1, computeSpectrumWhenStable: false
                )
                nNeg = inc.nNeg
                freeCoupledDOFs = inc.freeCoupledDOFs
                if nNeg > 0 { ballPrimarySeed = inc.modeCoupled }
            }
            let seeds = PhaseFieldStabilityAnalyzer.buildDiscreteConicSeeds(
                mesh: mesh, ell: ell, coneKind: coneKind,
                sqrtW: sqrtW, bestTipNd: cls.bestTipNd, eigSeedV0: ballPrimarySeed
            )
            let conicRes = PhaseFieldStabilityAnalyzer.minimizeGeneralConicRayleigh(
                n: nNodes, coneKind: coneKind, sMax: sBound, maxIters: 40, kktTol: 1e-7, seeds: seeds
            ) { tv in applySymS(tv).sTildeV }
            let (daMode, invScale) = PhaseFieldStabilityAnalyzer.canonicalizeConicDeltaAlpha(
                rawTildeMode: conicRes.mode, coneKind: coneKind, invSqrtW: invSqrtW, isPurelyBilateral: isPurelyBilateral
            )
            let (_, duRaw) = applySymS(conicRes.mode)
            var modeCoupled = [Double](repeating: 0.0, count: nFree)
            for nd in 0..<nNodes { modeCoupled[mesh.alphaNodeToCoupled[nd]] = daMode[nd] }
            for iu in 0..<mesh.nFreeU { modeCoupled[mesh.uSubToCoupled[iu]] = -duRaw[iu] * invScale }
            let stabTol = max(1e-5, 1e-5 * sDiagMax)
            conicResult = DiscreteConicStabilityResult(
                lambdaCone: conicRes.lambda, nNegUnconstrained: nNeg,
                isUnilaterallyStable: conicRes.lambda >= -stabTol,
                isPurelyBilateral: isPurelyBilateral,
                modeDeltaAlpha: daMode, modeCoupled: modeCoupled, freeConeNodes: freeConeNodes
            )
            lambdaConeCoupled = PhaseFieldStabilityAnalyzer.coupledRayleighQuotient(
                kFull: kFull, fixedMask: fixedMask, vector: modeCoupled
            )
        }

        let ritz: (perModeRayleigh: [Double], ritzEigs: [Double])
        if ballModes.isEmpty && conicResult == nil {
            ritz = ([], [])
        } else {
            ritz = PhaseFieldStabilityAnalyzer.computeSchurRayleighAndRitz(
                nNodes: nNodes, coneKind: coneKind, sqrtW: sqrtW,
                modeDeltaAlphas: ballModes.map(\.modeDeltaAlpha),
                isGoldstoneFlags: ballModes.map(\.isGoldstone),
                extraRitzDeltaAlpha: conicResult?.modeDeltaAlpha
            ) { tv in applySymS(tv).sTildeV }
        }

        var enrichedModes: [SpectralMode2D] = []
        enrichedModes.reserveCapacity(ballModes.count)
        for (i, m) in ballModes.enumerated() {
            enrichedModes.append(SpectralMode2D(
                index: m.index,
                eigenvalueCoupled: m.eigenvalueCoupled,
                schurRayleigh: ritz.perModeRayleigh[i],
                modeCoupled: m.modeCoupled,
                modeDeltaAlpha: m.modeDeltaAlpha,
                damageFraction: m.damageFraction,
                isGoldstone: m.isGoldstone
            ))
        }

        let regime = PhaseFieldStabilityAnalyzer.classifyRegime(
            freeAlphaNodes: freeConeNodes,
            nNeg: nNeg,
            isConicStable: conicResult?.isUnilaterallyStable
        )
        return SpectralStabilitySnapshot2D(
            mu: mu, maxAlpha: maxAlpha, freeAlphaNodes: freeConeNodes, freeCoupledDOFs: freeCoupledDOFs,
            nNeg: nNeg, isIncrementallyStable: (nNeg == 0), modes: enrichedModes,
            ballSchurRitzEigs: ritz.ritzEigs, conic: conicResult,
            lambdaConeCoupled: lambdaConeCoupled, regime: regime
        )
    }
}

// MARK: - Live 2D Fourier Spectrum |α̂(q)|² & Analytical Mode Comparison

/// 2D Discrete Fourier power spectrum `|α̂(qx, qy)|²` of the damage field `α(X)` on `[0, Lx] × [0, Ly]`
/// together with live quantitative comparison against the analytical linear-stability modes `PhaseFieldGrowthRateMap2D`.
public struct AlphaFourierSpectrum2D: Sendable {
    public struct ModePeak: Sendable, Equatable {
        public let qx: Double
        public let qy: Double
        public let power: Double
        public var qMag: Double { hypot(qx, qy) }
        public var wavelength: Double { qMag > 1e-12 ? (2.0 * .pi / qMag) : .infinity }
        public var angleDeg: Double {
            var a = atan2(qy, qx) * (180.0 / .pi)
            if a <= -90.0 { a += 180.0 }
            if a > 90.0 { a -= 180.0 }
            return a
        }
        public init(qx: Double, qy: Double, power: Double) {
            self.qx = qx; self.qy = qy; self.power = power
        }
    }

    /// Number of frequency bins along `qx` (`2 * kMaxX + 1`) and `qy` (`2 * kMaxY + 1`).
    public let nKx: Int
    public let nKy: Int
    public let kMaxX: Int
    public let kMaxY: Int
    /// Physical wavevector step `dqx = 2π / Lx`, `dqy = 2π / Ly`.
    public let dqx: Double
    public let dqy: Double
    /// Display half-width `qMax` (matches `stabilityMap.qMax` when available).
    public let qMax: Double
    /// Row-major `iy * nKx + ix` power spectrum `|α̂(qx, qy)|²` (DC mode `(0, 0)` set to `0`).
    public let powerGrid: [Double]
    public let maxPower: Double
    public let totalPower: Double
    /// RMS spatial fluctuation `sqrt(Var(α))` (zero on a homogeneous state).
    public let rmsFluctuation: Double
    /// Top observed peaks in `(qx, qy)` (including `±q` conjugate pairs for display).
    public let observedPeaks: [ModePeak]
    /// Primary dominant mode in the upper half-plane (`nil` if field is flat/homogeneous).
    public let dominantPeak: ModePeak?
    /// Power-weighted mean wavenumber `⟨|q|⟩` over modes with `P(q) >= 0.1 * maxPower`.
    public let meanWavenumber: Double
    public var meanWavelength: Double { meanWavenumber > 1e-12 ? (2.0 * .pi / meanWavenumber) : .infinity }
    /// Fraction of spectral power inside the analytical unstable band `σ(q) > 0` (`NaN` if no stability map).
    public let powerFractionInUnstableBand: Double
    /// Relative wavelength difference `(λ_obs - λ_an) / λ_an` (`NaN` if unavailable).
    public let wavelengthDiffFraction: Double
    /// Minimum angle difference (degrees, `0...90°`) between `dominantPeak` and nearest analytical `peakSpot` (`NaN` if unavailable).
    public let angleDiffDeg: Double

    public var isValid: Bool {
        nKx >= 3 && nKy >= 3 && powerGrid.count == nKx * nKy && qMax > 1e-9
    }

    public var hasSignal: Bool {
        rmsFluctuation > 1e-8 && maxPower > 1e-16 && dominantPeak != nil
    }
}

public enum AlphaFourierAnalyzer {
    /// Compute the exact separable 2D DFT power spectrum `|α̂(qx, qy)|²` on the physical reciprocal lattice
    /// `(qx, qy) = (2π mx / Lx, 2π my / Ly)` using BLAS `cblas_dgemm` (handles arbitrary non-power-of-2 `nx × ny`
    /// with zero padding distortion and `< 1 ms` runtime on `400×320` meshes).
    public static func computeSpectrum(
        from snapshot: FieldSnapshot2D,
        stabilityMap: PhaseFieldGrowthRateMap2D? = nil
    ) -> AlphaFourierSpectrum2D? {
        guard snapshot.supportsRegularFFT, let alpha = snapshot.alpha else { return nil }
        let nx = snapshot.nx
        let ny = snapshot.ny
        let gnx = snapshot.gridNx
        let gny = snapshot.gridNy
        guard nx >= 4, ny >= 4, gnx >= nx, gny >= ny, alpha.count >= gnx * gny else { return nil }
        guard snapshot.lx > 1e-12, snapshot.ly > 1e-12 else { return nil }

        let nTotal = nx * ny
        let invN = 1.0 / Double(nTotal)

        // Extract nx × ny cell-periodic samples and remove spatial mean (DC)
        var meanA = 0.0
        for iy in 0..<ny {
            let row = iy * gnx
            for ix in 0..<nx {
                meanA += alpha[row + ix]
            }
        }
        meanA *= invN

        var aMat = [Double](repeating: 0.0, count: nTotal)
        var sumSq = 0.0
        for iy in 0..<ny {
            let srcRow = iy * gnx
            let dstRow = iy * nx
            for ix in 0..<nx {
                let d = alpha[srcRow + ix] - meanA
                aMat[dstRow + ix] = d
                sumSq += d * d
            }
        }
        let rms = sqrt(max(0.0, sumSq * invN))

        let dqx = (2.0 * .pi) / snapshot.lx
        let dqy = (2.0 * .pi) / snapshot.ly
        let nyqX = Double(nx / 2) * dqx
        let nyqY = Double(ny / 2) * dqy

        let qMax: Double
        if let sm = stabilityMap, sm.isValid, sm.qMax > 1e-6 {
            qMax = sm.qMax
        } else {
            qMax = min(min(nyqX, nyqY), max(8.0 * max(dqx, dqy), 12.0))
        }

        let kMaxX = max(2, min(nx / 2, min(48, Int(ceil(qMax / dqx)))))
        let kMaxY = max(2, min(ny / 2, min(48, Int(ceil(qMax / dqy)))))
        let nKx = 2 * kMaxX + 1
        let nKy = 2 * kMaxY + 1

        // Build separable cosine/sine transforms:
        //   CxT[j, mx] = cos(2π mx j / nx),  SxT[j, mx] = -sin(2π mx j / nx)   (nx × nKx, row-major)
        //   Cy[my, l]  = cos(2π my l / ny),  Sy[my, l]  = -sin(2π my l / ny)   (nKy × ny, row-major)
        var cxT = [Double](repeating: 0.0, count: nx * nKx)
        var sxT = [Double](repeating: 0.0, count: nx * nKx)
        let twoPiOverNx = (2.0 * .pi) / Double(nx)
        for j in 0..<nx {
            let row = j * nKx
            let base = twoPiOverNx * Double(j)
            for ixIdx in 0..<nKx {
                let ang = base * Double(ixIdx - kMaxX)
                cxT[row + ixIdx] = cos(ang)
                sxT[row + ixIdx] = -sin(ang)
            }
        }

        var cy = [Double](repeating: 0.0, count: nKy * ny)
        var sy = [Double](repeating: 0.0, count: nKy * ny)
        let twoPiOverNy = (2.0 * .pi) / Double(ny)
        for iyIdx in 0..<nKy {
            let my = Double(iyIdx - kMaxY)
            let w = twoPiOverNy * my
            let row = iyIdx * ny
            for l in 0..<ny {
                let ang = w * Double(l)
                cy[row + l] = cos(ang)
                sy[row + l] = -sin(ang)
            }
        }

        // Step 1: Rx = A * CxT  (ny × nKx),  Ix = A * SxT  (ny × nKx)
        var rx = [Double](repeating: 0.0, count: ny * nKx)
        var ixMat = [Double](repeating: 0.0, count: ny * nKx)
        vDSP_mmulD(aMat, 1, cxT, 1, &rx, 1, vDSP_Length(ny), vDSP_Length(nKx), vDSP_Length(nx))
        vDSP_mmulD(aMat, 1, sxT, 1, &ixMat, 1, vDSP_Length(ny), vDSP_Length(nKx), vDSP_Length(nx))

        // Step 2: Re = Cy * Rx - Sy * Ix,  Im = Sy * Rx + Cy * Ix  (nKy × nKx)
        let nSpec = nKy * nKx
        var re1 = [Double](repeating: 0.0, count: nSpec)
        var re2 = [Double](repeating: 0.0, count: nSpec)
        var im1 = [Double](repeating: 0.0, count: nSpec)
        var im2 = [Double](repeating: 0.0, count: nSpec)
        vDSP_mmulD(cy, 1, rx, 1, &re1, 1, vDSP_Length(nKy), vDSP_Length(nKx), vDSP_Length(ny))
        vDSP_mmulD(sy, 1, ixMat, 1, &re2, 1, vDSP_Length(nKy), vDSP_Length(nKx), vDSP_Length(ny))
        vDSP_mmulD(sy, 1, rx, 1, &im1, 1, vDSP_Length(nKy), vDSP_Length(nKx), vDSP_Length(ny))
        vDSP_mmulD(cy, 1, ixMat, 1, &im2, 1, vDSP_Length(nKy), vDSP_Length(nKx), vDSP_Length(ny))

        var re = [Double](repeating: 0.0, count: nSpec)
        var im = [Double](repeating: 0.0, count: nSpec)
        for i in 0..<nSpec {
            re[i] = re1[i] - re2[i]
            im[i] = im1[i] + im2[i]
        }

        let invN2 = invN * invN
        var powerGrid = [Double](repeating: 0.0, count: nKy * nKx)
        var maxP = 0.0
        var totP = 0.0
        for iyIdx in 0..<nKy {
            let my = iyIdx - kMaxY
            let row = iyIdx * nKx
            for ixIdx in 0..<nKx {
                let mx = ixIdx - kMaxX
                if mx == 0 && my == 0 {
                    powerGrid[row + ixIdx] = 0.0
                    continue
                }
                let r = re[row + ixIdx]
                let j = im[row + ixIdx]
                let p = (r * r + j * j) * invN2
                powerGrid[row + ixIdx] = p
                totP += p
                if p > maxP { maxP = p }
            }
        }

        // Extract top symmetric peaks in upper half-plane (my > 0 || (my == 0 && mx > 0))
        var candidates: [AlphaFourierSpectrum2D.ModePeak] = []
        var qWeightedSum = 0.0
        var qWeightTot = 0.0
        let pThresh = 0.10 * maxP
        if maxP > 1e-18 {
            for iyIdx in 0..<nKy {
                let my = iyIdx - kMaxY
                let qy = Double(my) * dqy
                let row = iyIdx * nKx
                for ixIdx in 0..<nKx {
                    let mx = ixIdx - kMaxX
                    let p = powerGrid[row + ixIdx]
                    if p >= pThresh {
                        let qx = Double(mx) * dqx
                        let qm = hypot(qx, qy)
                        qWeightedSum += qm * p
                        qWeightTot += p
                    }
                    if my > 0 || (my == 0 && mx > 0) {
                        if p >= 0.05 * maxP {
                            candidates.append(AlphaFourierSpectrum2D.ModePeak(
                                qx: Double(mx) * dqx,
                                qy: qy,
                                power: p
                            ))
                        }
                    }
                }
            }
        }
        candidates.sort { $0.power > $1.power }

        // Select up to 3 distinct upper-half-plane peaks separated by >= 1.5 * max(dqx, dqy)
        let minSep = 1.5 * max(dqx, dqy)
        var upperPeaks: [AlphaFourierSpectrum2D.ModePeak] = []
        for cand in candidates {
            if upperPeaks.count >= 3 { break }
            let tooClose = upperPeaks.contains { hypot($0.qx - cand.qx, $0.qy - cand.qy) < minSep }
            if !tooClose {
                upperPeaks.append(cand)
            }
        }

        var displayPeaks: [AlphaFourierSpectrum2D.ModePeak] = []
        displayPeaks.reserveCapacity(upperPeaks.count * 2)
        for pk in upperPeaks {
            displayPeaks.append(pk)
            displayPeaks.append(AlphaFourierSpectrum2D.ModePeak(qx: -pk.qx, qy: -pk.qy, power: pk.power))
        }

        let dominant = upperPeaks.first
        let meanQ = (qWeightTot > 1e-18) ? (qWeightedSum / qWeightTot) : 0.0

        // Live comparison against analytical stability map
        var fracInUnstable = Double.nan
        var lamDiff = Double.nan
        var angDiff = Double.nan

        if let sm = stabilityMap, sm.isValid, totP > 1e-18 {
            let gn = sm.gridN
            let smQMax = sm.qMax
            var pInside = 0.0
            for iyIdx in 0..<nKy {
                let qy = Double(iyIdx - kMaxY) * dqy
                let row = iyIdx * nKx
                for ixIdx in 0..<nKx {
                    let p = powerGrid[row + ixIdx]
                    if p <= 0.0 { continue }
                    let qx = Double(ixIdx - kMaxX) * dqx
                    if abs(qx) <= smQMax && abs(qy) <= smQMax {
                        // Bilinear lookup in sm.sigmaGrid
                        let fx = ((qx / smQMax) * 0.5 + 0.5) * Double(gn - 1)
                        let fy = ((qy / smQMax) * 0.5 + 0.5) * Double(gn - 1)
                        let x0 = max(0, min(gn - 2, Int(floor(fx))))
                        let y0 = max(0, min(gn - 2, Int(floor(fy))))
                        let tx = max(0.0, min(1.0, fx - Double(x0)))
                        let ty = max(0.0, min(1.0, fy - Double(y0)))
                        let s00 = sm.sigmaGrid[y0 * gn + x0]
                        let s10 = sm.sigmaGrid[y0 * gn + (x0 + 1)]
                        let s01 = sm.sigmaGrid[(y0 + 1) * gn + x0]
                        let s11 = sm.sigmaGrid[(y0 + 1) * gn + (x0 + 1)]
                        let sVal = (1 - tx) * (1 - ty) * s00 + tx * (1 - ty) * s10
                            + (1 - tx) * ty * s01 + tx * ty * s11
                        if sVal > 0.0 {
                            pInside += p
                        }
                    }
                }
            }
            fracInUnstable = pInside / totP

            if let dom = dominant {
                if sm.lambdaGrowth.isFinite && sm.lambdaGrowth > 1e-12 && dom.wavelength.isFinite {
                    lamDiff = (dom.wavelength - sm.lambdaGrowth) / sm.lambdaGrowth
                }
                if !sm.peakSpots.isEmpty {
                    var bestAng = 90.0
                    let obsA = dom.angleDeg
                    for sp in sm.peakSpots {
                        var spA = atan2(sp.qy, sp.qx) * (180.0 / .pi)
                        if spA <= -90.0 { spA += 180.0 }
                        if spA > 90.0 { spA -= 180.0 }
                        var d = abs(obsA - spA)
                        if d > 90.0 { d = 180.0 - d }
                        if d < bestAng { bestAng = d }
                    }
                    angDiff = bestAng
                }
            }
        }

        return AlphaFourierSpectrum2D(
            nKx: nKx,
            nKy: nKy,
            kMaxX: kMaxX,
            kMaxY: kMaxY,
            dqx: dqx,
            dqy: dqy,
            qMax: qMax,
            powerGrid: powerGrid,
            maxPower: maxP,
            totalPower: totP,
            rmsFluctuation: rms,
            observedPeaks: displayPeaks,
            dominantPeak: dominant,
            meanWavenumber: meanQ,
            powerFractionInUnstableBand: fracInUnstable,
            wavelengthDiffFraction: lamDiff,
            angleDiffDeg: angDiff
        )
    }
}
