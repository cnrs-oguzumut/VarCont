import Foundation

/// 2D linear elasticity kinematic assumption (Plane Stress for thin films on substrates vs Plane Strain for bulk).
public enum PlaneElasticityKind: String, CaseIterable, Identifiable, Sendable, Codable {
    case planeStress = "Plane Stress"
    case planeStrain = "Plane Strain"

    public var id: String { rawValue }
}

/// Tension–compression elastic energy split / crystal symmetry for 2D vectorial phase-field fracture.
public enum ElasticEnergySplit: String, CaseIterable, Identifiable, Sendable, Codable {
    case isotropic = "Isotropic (No Split)"
    case cubic = "Cubic (Anisotropic)"
    case amor = "Amor (Vol–Dev)"
    case miehe = "Miehe (Spectral)"

    public var id: String { rawValue }
}

/// Phase-field fracture regularization family (`AT2` smooth vs `AT1` with elastic threshold).
public enum PhaseFieldModelKind: String, CaseIterable, Identifiable, Sendable, Codable {
    case at2 = "AT2 (Smooth)"
    case at1 = "AT1 (Elastic Threshold)"

    public var id: String { rawValue }

    /// Normalization constant `c_w = 4 * int_0^1 sqrt(w(s)) ds` (`2` for AT2, `8/3` for AT1).
    @inlinable
    public var cw: Double {
        switch self {
        case .at2: return 2.0
        case .at1: return 8.0 / 3.0
        }
    }
}

/// Symmetric 3x3 Voigt elasticity matrix stored by its 6 upper-triangle entries
/// for engineering strain `(eps_11, eps_22, gamma_12)` where `gamma_12 = 2 * eps_12`.
public struct Voigt3x3: Sendable, Equatable {
    public var c00: Double
    public var c01: Double
    public var c02: Double
    public var c11: Double
    public var c12: Double
    public var c22: Double

    public static let zero = Voigt3x3(c00: 0, c01: 0, c02: 0, c11: 0, c12: 0, c22: 0)

    @inlinable
    public init(c00: Double, c01: Double, c02: Double, c11: Double, c12: Double, c22: Double) {
        self.c00 = c00; self.c01 = c01; self.c02 = c02
        self.c11 = c11; self.c12 = c12; self.c22 = c22
    }

    @inlinable
    public func combined(scaleA: Double, with other: Voigt3x3, scaleB: Double) -> Voigt3x3 {
        Voigt3x3(
            c00: scaleA * c00 + scaleB * other.c00,
            c01: scaleA * c01 + scaleB * other.c01,
            c02: scaleA * c02 + scaleB * other.c02,
            c11: scaleA * c11 + scaleB * other.c11,
            c12: scaleA * c12 + scaleB * other.c12,
            c22: scaleA * c22 + scaleB * other.c22
        )
    }

    /// Matrix-vector product `C * (v0, v1, v2)`.
    @inlinable
    public func matVec(_ v0: Double, _ v1: Double, _ v2: Double) -> (Double, Double, Double) {
        (
            c00 * v0 + c01 * v1 + c02 * v2,
            c01 * v0 + c11 * v1 + c12 * v2,
            c02 * v0 + c12 * v1 + c22 * v2
        )
    }
}

/// Result of evaluating an elastic tension–compression split at engineering strain `(e11, e22, g12)`.
public struct ElasticSplitEval: Sendable {
    public var psiPlus: Double
    public var psiMinus: Double
    /// Engineering Voigt stress `(s11, s22, s12)` = `d(psi+)/d(e11, e22, g12)`.
    public var sigPlus: (Double, Double, Double)
    /// Engineering Voigt stress `(s11, s22, s12)` = `d(psi-)/d(e11, e22, g12)`.
    public var sigMinus: (Double, Double, Double)
    public var cPlus: Voigt3x3
    public var cMinus: Voigt3x3

    @inlinable
    public init(
        psiPlus: Double, psiMinus: Double,
        sigPlus: (Double, Double, Double), sigMinus: (Double, Double, Double),
        cPlus: Voigt3x3, cMinus: Voigt3x3
    ) {
        self.psiPlus = psiPlus; self.psiMinus = psiMinus
        self.sigPlus = sigPlus; self.sigMinus = sigMinus
        self.cPlus = cPlus; self.cMinus = cMinus
    }
}

/// 2D linear elasticity parameters and exact analytical evaluators for
/// Isotropic (no split), Cubic (anisotropic texture, Degeiter & Salman), Amor (vol–dev),
/// and Miehe (2D reduced spectral) splits.
public struct ElasticMaterial2D: Sendable, Equatable {
    /// Reference isotropic Ni aggregate Young's modulus (GPa) at `f = 0`:
    /// `c11 = 284.5, c12 = 115.5, c44 = 84.5` => `nu = 0.28875`, `E_0 = 217.79875 GPa`.
    public static let niIsoYoungGPa: Double = 217.79875
    public static let niC11IsoGPa: Double = 284.5
    public static let niC12IsoGPa: Double = 115.5
    public static let niC44IsoGPa: Double = 84.5
    public static let niDeltaCGPa: Double = 37.5

    public let youngE: Double
    public let poissonNu: Double
    public let planeKind: PlaneElasticityKind
    public let split: ElasticEnergySplit

    /// In-plane cubic texture order parameter `f in [0, 1]` (used when `split == .cubic`).
    /// Interpolates between isotropic Ni aggregate (`f = 0`, Zener `A = 1.00`) and single-crystal Ni (`f = 1`, `A = 2.60`).
    public let cubicTextureF: Double
    /// In-plane crystal cube-axis rotation angle `phi` in degrees (used when `split == .cubic`).
    public let cubicAngleDeg: Double

    /// Shear modulus `G = E / (2 (1 + nu))`.
    public let shearG: Double
    /// First 2D Lamé constant (`lambda_strain` or `lambda_stress`).
    public let lameLambda: Double
    /// 2D plane bulk modulus `K_2D = lambda + G`.
    public let bulkK2D: Double

    /// Scaled 3D cubic elastic moduli `(c11, c12, c44)` (matching `youngE` scale; in GPa if `youngE = 217.79875`).
    public let cubicC11: Double
    public let cubicC12: Double
    public let cubicC44: Double
    /// Reduced 2D cubic stiffness matrix `C*(phi)` (plane stress Eq. 7 or plane strain), rotated by `cubicAngleDeg`.
    public let cubicVoigt: Voigt3x3

    /// Zener elastic anisotropy ratio `A = 2 c44 / (c11 - c12)` (`1.0` when isotropic, `1.0 .. 2.60` for cubic Ni).
    public var zenerRatio: Double {
        guard split == .cubic else { return 1.0 }
        let denom = max(1e-12, cubicC11 - cubicC12)
        return (2.0 * cubicC44) / denom
    }

    public init(
        youngE: Double = 1.0,
        poissonNu: Double = 0.25,
        planeKind: PlaneElasticityKind = .planeStress,
        split: ElasticEnergySplit = .isotropic,
        cubicTextureF: Double = 0.0,
        cubicAngleDeg: Double = 0.0
    ) {
        let safeE = max(1e-6, youngE.isFinite ? youngE : 1.0)
        // Non-negative nu in [0, 0.499] guarantees convexity of psi+ across all 3 splits (including Miehe)
        let safeNu = min(0.499, max(0.0, poissonNu.isFinite ? poissonNu : 0.25))
        let safeF = min(1.0, max(0.0, cubicTextureF.isFinite ? cubicTextureF : 0.0))
        let safePhi = cubicAngleDeg.isFinite ? cubicAngleDeg : 0.0
        self.youngE = safeE
        self.poissonNu = safeNu
        self.planeKind = planeKind
        self.split = split
        self.cubicTextureF = safeF
        self.cubicAngleDeg = safePhi

        let g = safeE / (2.0 * (1.0 + safeNu))
        let lam: Double
        switch planeKind {
        case .planeStress:
            lam = (safeE * safeNu) / (1.0 - safeNu * safeNu)
        case .planeStrain:
            lam = (safeE * safeNu) / ((1.0 + safeNu) * (1.0 - 2.0 * safeNu))
        }
        self.shearG = g
        self.lameLambda = lam
        self.bulkK2D = lam + g

        // Cubic Ni texture parametrization (Degeiter & Salman, Eq. 4) scaled so that f = 0 has E = safeE
        let scale = safeE / Self.niIsoYoungGPa
        let c11 = scale * (Self.niC11IsoGPa - Self.niDeltaCGPa * safeF)
        let c12 = scale * (Self.niC12IsoGPa + Self.niDeltaCGPa * safeF)
        let c44 = scale * (Self.niC44IsoGPa + Self.niDeltaCGPa * safeF)
        self.cubicC11 = c11
        self.cubicC12 = c12
        self.cubicC44 = c44

        // Plane-stress reduction for a cubic crystal with cube axes along x, y, z (Eq. 7):
        //   c11* = c11 - c12^2 / c11,  c12* = c12 - c12^2 / c11,  c44* = c44
        // Plane strain: (c11, c12, c44) directly.
        let c11Red: Double
        let c12Red: Double
        let c44Red = c44
        switch planeKind {
        case .planeStress:
            let corr = (c12 * c12) / max(1e-18, c11)
            c11Red = c11 - corr
            c12Red = c12 - corr
        case .planeStrain:
            c11Red = c11
            c12Red = c12
        }

        self.cubicVoigt = Self.rotateVoigt(
            Voigt3x3(c00: c11Red, c01: c12Red, c02: 0.0, c11: c11Red, c12: 0.0, c22: c44Red),
            angleDeg: safePhi
        )
    }

    /// Rotate a 2D Voigt stiffness matrix `C` by crystal angle `phi` (degrees):
    /// `C(phi) = R_eps(phi)^T * C(0) * R_eps(phi)` where `eps' = R_eps(phi) * eps` maps lab -> crystal frame.
    private static func rotateVoigt(_ c0: Voigt3x3, angleDeg: Double) -> Voigt3x3 {
        if abs(angleDeg) < 1e-14 { return c0 }
        let phi = angleDeg * Double.pi / 180.0
        let c = cos(phi)
        let s = sin(phi)
        let c2 = c * c
        let s2 = s * s
        let cs = c * s
        // Engineering strain transformation R_eps(phi) for (e11, e22, gamma12):
        //   e11' = c^2 e11 + s^2 e22 + c s gamma12
        //   e22' = s^2 e11 + c^2 e22 - c s gamma12
        //   g12' = -2 c s e11 + 2 c s e22 + (c^2 - s^2) gamma12
        let r00 = c2, r01 = s2, r02 = cs
        let r10 = s2, r11 = c2, r12 = -cs
        let r20 = -2.0 * cs, r21 = 2.0 * cs, r22 = c2 - s2

        // Columns of C0 * R_eps:
        let col0 = c0.matVec(r00, r10, r20)
        let col1 = c0.matVec(r01, r11, r21)
        let col2 = c0.matVec(r02, r12, r22)

        func dot3(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
            a.0 * b.0 + a.1 * b.1 + a.2 * b.2
        }
        let rCol0 = (r00, r10, r20)
        let rCol1 = (r01, r11, r21)
        let rCol2 = (r02, r12, r22)

        return Voigt3x3(
            c00: dot3(rCol0, col0),
            c01: dot3(rCol0, col1),
            c02: dot3(rCol0, col2),
            c11: dot3(rCol1, col1),
            c12: dot3(rCol1, col2),
            c22: dot3(rCol2, col2)
        )
    }

    /// Evaluate `(psi+, psi-, sig+, sig-, C+, C-)` at engineering strain `(e11, e22, g12)` (`g12 = 2 * e12`).
    public func evaluate(e11: Double, e22: Double, g12: Double) -> ElasticSplitEval {
        switch split {
        case .isotropic:
            return evalIsotropic(e11: e11, e22: e22, g12: g12)
        case .cubic:
            return evalCubic(e11: e11, e22: e22, g12: g12)
        case .amor:
            return evalAmor(e11: e11, e22: e22, g12: g12)
        case .miehe:
            return evalMiehe(e11: e11, e22: e22, g12: g12)
        }
    }

    private func evalCubic(e11: Double, e22: Double, g12: Double) -> ElasticSplitEval {
        let (s11, s22, s12) = cubicVoigt.matVec(e11, e22, g12)
        let psi = 0.5 * (s11 * e11 + s22 * e22 + s12 * g12)
        return ElasticSplitEval(
            psiPlus: psi,
            psiMinus: 0.0,
            sigPlus: (s11, s22, s12),
            sigMinus: (0.0, 0.0, 0.0),
            cPlus: cubicVoigt,
            cMinus: .zero
        )
    }

    private func evalIsotropic(e11: Double, e22: Double, g12: Double) -> ElasticSplitEval {
        let l2g = lameLambda + 2.0 * shearG
        let s11 = l2g * e11 + lameLambda * e22
        let s22 = lameLambda * e11 + l2g * e22
        let s12 = shearG * g12
        let psi = 0.5 * (s11 * e11 + s22 * e22 + s12 * g12)
        let cFull = Voigt3x3(c00: l2g, c01: lameLambda, c02: 0.0, c11: l2g, c12: 0.0, c22: shearG)
        return ElasticSplitEval(
            psiPlus: psi,
            psiMinus: 0.0,
            sigPlus: (s11, s22, s12),
            sigMinus: (0.0, 0.0, 0.0),
            cPlus: cFull,
            cMinus: .zero
        )
    }

    private func evalAmor(e11: Double, e22: Double, g12: Double) -> ElasticSplitEval {
        let tr = e11 + e22
        let diff = e11 - e22
        let trPos = tr > 0.0 ? tr : 0.0
        let trNeg = tr < 0.0 ? tr : 0.0
        let hPos = tr >= 0.0 ? 1.0 : 0.0
        let hNeg = tr < 0.0 ? 1.0 : 0.0

        let psiPos = 0.5 * bulkK2D * trPos * trPos + 0.5 * shearG * (diff * diff + g12 * g12)
        let psiNeg = 0.5 * bulkK2D * trNeg * trNeg

        let sPos11 = bulkK2D * trPos + shearG * diff
        let sPos22 = bulkK2D * trPos - shearG * diff
        let sPos12 = shearG * g12

        let sNeg11 = bulkK2D * trNeg
        let sNeg22 = bulkK2D * trNeg

        let kP = bulkK2D * hPos
        let kN = bulkK2D * hNeg
        let cPos = Voigt3x3(
            c00: kP + shearG, c01: kP - shearG, c02: 0.0,
            c11: kP + shearG, c12: 0.0,
            c22: shearG
        )
        let cNeg = Voigt3x3(
            c00: kN, c01: kN, c02: 0.0,
            c11: kN, c12: 0.0,
            c22: 0.0
        )
        return ElasticSplitEval(
            psiPlus: psiPos,
            psiMinus: psiNeg,
            sigPlus: (sPos11, sPos22, sPos12),
            sigMinus: (sNeg11, sNeg22, 0.0),
            cPlus: cPos,
            cMinus: cNeg
        )
    }

    private func evalMiehe(e11: Double, e22: Double, g12: Double) -> ElasticSplitEval {
        let m = 0.5 * (e11 + e22)
        let rx = 0.5 * (e11 - e22)
        let ry = 0.5 * g12
        let rad = hypot(rx, ry)

        let lam1 = m + rad
        let lam2 = m - rad
        let tr = e11 + e22

        let n1x: Double
        let n1y: Double
        if rad > 1e-14 * max(1.0, abs(m)) {
            let phi = 0.5 * atan2(ry, rx)
            n1x = cos(phi)
            n1y = sin(phi)
        } else {
            n1x = 1.0
            n1y = 0.0
        }
        let n2x = -n1y
        let n2y = n1x

        // Eigenprojection vectors in engineering Voigt: P_a = (n_ax^2, n_ay^2, n_ax * n_ay)
        let p10 = n1x * n1x, p11 = n1y * n1y, p12 = n1x * n1y
        let p20 = n2x * n2x, p21 = n2y * n2y, p22 = n2x * n2y
        // Cross-mode shear vector: s12 = (2 n1x n2x, 2 n1y n2y, n1x n2y + n1y n2x)
        let q0 = 2.0 * n1x * n2x
        let q1 = 2.0 * n1y * n2y
        let q2 = n1x * n2y + n1y * n2x

        let trPos = tr > 0.0 ? tr : 0.0
        let trNeg = tr < 0.0 ? tr : 0.0
        let hTrPos = tr >= 0.0 ? 1.0 : 0.0
        let hTrNeg = tr < 0.0 ? 1.0 : 0.0

        let e1Pos = lam1 > 0.0 ? lam1 : 0.0
        let e2Pos = lam2 > 0.0 ? lam2 : 0.0
        let e1Neg = lam1 < 0.0 ? lam1 : 0.0
        let e2Neg = lam2 < 0.0 ? lam2 : 0.0

        let h1Pos = lam1 >= 0.0 ? 1.0 : 0.0
        let h2Pos = lam2 >= 0.0 ? 1.0 : 0.0
        let h1Neg = lam1 < 0.0 ? 1.0 : 0.0
        let h2Neg = lam2 < 0.0 ? 1.0 : 0.0

        let psiPos = 0.5 * lameLambda * trPos * trPos + shearG * (e1Pos * e1Pos + e2Pos * e2Pos)
        let psiNeg = 0.5 * lameLambda * trNeg * trNeg + shearG * (e1Neg * e1Neg + e2Neg * e2Neg)

        let twoG = 2.0 * shearG
        let sPos11 = lameLambda * trPos + twoG * (e1Pos * p10 + e2Pos * p20)
        let sPos22 = lameLambda * trPos + twoG * (e1Pos * p11 + e2Pos * p21)
        let sPos12 = twoG * (e1Pos * p12 + e2Pos * p22)

        let sNeg11 = lameLambda * trNeg + twoG * (e1Neg * p10 + e2Neg * p20)
        let sNeg22 = lameLambda * trNeg + twoG * (e1Neg * p11 + e2Neg * p21)
        let sNeg12 = twoG * (e1Neg * p12 + e2Neg * p22)

        // Divided difference with smooth L'Hopital limit as lam1 -> lam2
        let gap = lam1 - lam2 // == 2 * rad >= 0
        let tolGap = 1e-12 * max(1.0, abs(lam1) + abs(lam2))
        let qPlus: Double
        let qMinus: Double
        if gap > tolGap {
            qPlus = (e1Pos - e2Pos) / gap
            qMinus = (e1Neg - e2Neg) / gap
        } else {
            qPlus = h1Pos
            qMinus = h1Neg
        }

        let lamP = lameLambda * hTrPos
        let lamN = lameLambda * hTrNeg
        let w1P = twoG * h1Pos, w2P = twoG * h2Pos, wsP = shearG * qPlus
        let w1N = twoG * h1Neg, w2N = twoG * h2Neg, wsN = shearG * qMinus

        let cPos = Voigt3x3(
            c00: lamP + w1P * p10 * p10 + w2P * p20 * p20 + wsP * q0 * q0,
            c01: lamP + w1P * p10 * p11 + w2P * p20 * p21 + wsP * q0 * q1,
            c02:        w1P * p10 * p12 + w2P * p20 * p22 + wsP * q0 * q2,
            c11: lamP + w1P * p11 * p11 + w2P * p21 * p21 + wsP * q1 * q1,
            c12:        w1P * p11 * p12 + w2P * p21 * p22 + wsP * q1 * q2,
            c22:        w1P * p12 * p12 + w2P * p22 * p22 + wsP * q2 * q2
        )
        let cNeg = Voigt3x3(
            c00: lamN + w1N * p10 * p10 + w2N * p20 * p20 + wsN * q0 * q0,
            c01: lamN + w1N * p10 * p11 + w2N * p20 * p21 + wsN * q0 * q1,
            c02:        w1N * p10 * p12 + w2N * p20 * p22 + wsN * q0 * q2,
            c11: lamN + w1N * p11 * p11 + w2N * p21 * p21 + wsN * q1 * q1,
            c12:        w1N * p11 * p12 + w2N * p21 * p22 + wsN * q1 * q2,
            c22:        w1N * p12 * p12 + w2N * p22 * p22 + wsN * q2 * q2
        )

        return ElasticSplitEval(
            psiPlus: psiPos,
            psiMinus: psiNeg,
            sigPlus: (sPos11, sPos22, sPos12),
            sigMinus: (sNeg11, sNeg22, sNeg12),
            cPlus: cPos,
            cMinus: cNeg
        )
    }
}
