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
    case cubicNoTension = "Cubic (No-Tension Split)"
    case amor = "Amor (Vol–Dev)"
    case miehe = "Miehe (Spectral)"

    public var id: String { rawValue }

    @inlinable
    public var isCubicAnisotropic: Bool {
        self == .cubic || self == .cubicNoTension
    }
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

    /// Exact symmetric 3×3 Voigt compliance inverse `S = C^(-1)` via scale-normalized analytical cofactors.
    @inlinable
    public func symmetricInverse() -> Voigt3x3 {
        let scale = max(abs(c00), max(abs(c11), abs(c22)))
        guard scale > 0.0 else { return .zero }
        let invS = 1.0 / scale
        let x00 = c00 * invS, x01 = c01 * invS, x02 = c02 * invS
        let x11 = c11 * invS, x12 = c12 * invS, x22 = c22 * invS
        let a00 = x11 * x22 - x12 * x12
        let a01 = x02 * x12 - x01 * x22
        let a02 = x01 * x12 - x02 * x11
        let a11 = x00 * x22 - x02 * x02
        let a12 = x01 * x02 - x00 * x12
        let a22 = x00 * x11 - x01 * x01
        let detHat = x00 * a00 + x01 * a01 + x02 * a02
        guard abs(detHat) > 1e-30 else { return .zero }
        let invDet = invS / detHat
        return Voigt3x3(
            c00: a00 * invDet, c01: a01 * invDet, c02: a02 * invDet,
            c11: a11 * invDet, c12: a12 * invDet, c22: a22 * invDet
        )
    }
}

/// Orthonormal 3D crystal axes `[100], [010], [001]` expressed in lab coordinates (columns of `R in SO(3)`).
public struct CrystalAxes3D: Sendable, Equatable {
    public var a0x: Double, a0y: Double, a0z: Double
    public var a1x: Double, a1y: Double, a1z: Double
    public var a2x: Double, a2y: Double, a2z: Double

    public static let identity = CrystalAxes3D(
        a0x: 1, a0y: 0, a0z: 0,
        a1x: 0, a1y: 1, a1z: 0,
        a2x: 0, a2y: 0, a2z: 1
    )

    @inlinable
    public init(
        a0x: Double, a0y: Double, a0z: Double,
        a1x: Double, a1y: Double, a1z: Double,
        a2x: Double, a2y: Double, a2z: Double
    ) {
        self.a0x = a0x; self.a0y = a0y; self.a0z = a0z
        self.a1x = a1x; self.a1y = a1y; self.a1z = a1z
        self.a2x = a2x; self.a2y = a2y; self.a2z = a2z
    }

    /// In-plane rotation about lab `X3` (`[001]` fiber texture) by `angleDeg`.
    public static func rotationZ(angleDeg: Double) -> CrystalAxes3D {
        let phi = angleDeg * Double.pi / 180.0
        let c = cos(phi)
        let s = sin(phi)
        return CrystalAxes3D(
            a0x: c, a0y: s, a0z: 0.0,
            a1x: -s, a1y: c, a1z: 0.0,
            a2x: 0.0, a2y: 0.0, a2z: 1.0
        )
    }

    /// Rotation matrix `R in SO(3)` from quaternion `(w, x, y, z)` (normalized internally).
    public static func fromUnitQuaternion(w: Double, x: Double, y: Double, z: Double) -> CrystalAxes3D {
        let n = sqrt(w * w + x * x + y * y + z * z)
        guard n > 1e-18 else { return .identity }
        let inv = 1.0 / n
        let qw = w * inv, qx = x * inv, qy = y * inv, qz = z * inv
        let xx = qx * qx, yy = qy * qy, zz = qz * qz
        let xy = qx * qy, xz = qx * qz, yz = qy * qz
        let wx = qw * qx, wy = qw * qy, wz = qw * qz
        return CrystalAxes3D(
            a0x: 1.0 - 2.0 * (yy + zz), a0y: 2.0 * (xy + wz),       a0z: 2.0 * (xz - wy),
            a1x: 2.0 * (xy - wz),       a1y: 1.0 - 2.0 * (xx + zz), a1z: 2.0 * (yz + wx),
            a2x: 2.0 * (xz + wy),       a2y: 2.0 * (yz - wx),       a2z: 1.0 - 2.0 * (xx + yy)
        )
    }

    /// Out-of-plane misorientation tilt (degrees) between lab `Z` and the nearest `<001>` crystal axis (`[0, 54.7356°]`).
    public var outOfPlaneTiltDeg: Double {
        let maxAbsZ = min(1.0, max(abs(a0z), max(abs(a1z), abs(a2z))))
        return acos(maxAbsZ) * 180.0 / Double.pi
    }

    /// In-plane azimuth angle `[0, 90)` (degrees) of the projected crystal axis most aligned with the `XY` plane.
    public var inPlaneAzimuthDeg: Double {
        let m0 = a0x * a0x + a0y * a0y
        let m1 = a1x * a1x + a1y * a1y
        let m2 = a2x * a2x + a2y * a2y
        let (px, py): (Double, Double)
        if m0 >= m1 && m0 >= m2 {
            (px, py) = (a0x, a0y)
        } else if m1 >= m2 {
            (px, py) = (a1x, a1y)
        } else {
            (px, py) = (a2x, a2y)
        }
        var ang = (atan2(py, px) * 180.0 / Double.pi).truncatingRemainder(dividingBy: 90.0)
        if ang < 0.0 { ang += 90.0 }
        return ang
    }
}

/// Out-of-plane stress coupling matrix `C_OI` mapping in-plane engineering strain `(e11, e22, gamma12)`
/// to `(sigma33, sigma23, sigma13)` under 3D Plane Strain (`epsilon_33 = gamma_23 = gamma_13 = 0`).
public struct PlaneStrainOutOfPlane3x3: Sendable, Equatable {
    public var r33_0: Double, r33_1: Double, r33_2: Double
    public var r23_0: Double, r23_1: Double, r23_2: Double
    public var r13_0: Double, r13_1: Double, r13_2: Double

    public static let zero = PlaneStrainOutOfPlane3x3(
        r33_0: 0, r33_1: 0, r33_2: 0,
        r23_0: 0, r23_1: 0, r23_2: 0,
        r13_0: 0, r13_1: 0, r13_2: 0
    )

    @inlinable
    public init(
        r33_0: Double, r33_1: Double, r33_2: Double,
        r23_0: Double, r23_1: Double, r23_2: Double,
        r13_0: Double, r13_1: Double, r13_2: Double
    ) {
        self.r33_0 = r33_0; self.r33_1 = r33_1; self.r33_2 = r33_2
        self.r23_0 = r23_0; self.r23_1 = r23_1; self.r23_2 = r23_2
        self.r13_0 = r13_0; self.r13_1 = r13_1; self.r13_2 = r13_2
    }

    @inlinable
    public func adding(_ other: PlaneStrainOutOfPlane3x3, scale: Double) -> PlaneStrainOutOfPlane3x3 {
        PlaneStrainOutOfPlane3x3(
            r33_0: r33_0 + scale * other.r33_0, r33_1: r33_1 + scale * other.r33_1, r33_2: r33_2 + scale * other.r33_2,
            r23_0: r23_0 + scale * other.r23_0, r23_1: r23_1 + scale * other.r23_1, r23_2: r23_2 + scale * other.r23_2,
            r13_0: r13_0 + scale * other.r13_0, r13_1: r13_1 + scale * other.r13_1, r13_2: r13_2 + scale * other.r13_2
        )
    }

    @inlinable
    public func scaled(by s: Double) -> PlaneStrainOutOfPlane3x3 {
        PlaneStrainOutOfPlane3x3(
            r33_0: r33_0 * s, r33_1: r33_1 * s, r33_2: r33_2 * s,
            r23_0: r23_0 * s, r23_1: r23_1 * s, r23_2: r23_2 * s,
            r13_0: r13_0 * s, r13_1: r13_1 * s, r13_2: r13_2 * s
        )
    }

    @inlinable
    public func mul(_ e0: Double, _ e1: Double, _ e2: Double) -> (s33: Double, s23: Double, s13: Double) {
        (
            r33_0 * e0 + r33_1 * e1 + r33_2 * e2,
            r23_0 * e0 + r23_1 * e1 + r23_2 * e2,
            r13_0 * e0 + r13_1 * e1 + r13_2 * e2
        )
    }
}

/// Single-crystal cubic elasticity presets `(C₁₁, C₁₂, C₄₄)` in GPa.
public enum CubicCrystalPreset: String, CaseIterable, Identifiable, Sendable, Codable {
    case nickel = "Nickel (Ni · A = 2.60)"
    case copper = "Copper (Cu · A = 3.21)"
    case silver = "Silver (Ag · A = 3.01)"
    case gold = "Gold (Au · A = 2.85)"
    case ironBCC = "Iron (α-Fe · A = 2.41)"
    case silicon = "Silicon (Si · A = 1.56)"
    case mgo = "Periclase (MgO · A = 1.55)"
    case aluminum = "Aluminum (Al · A = 1.22)"
    case tungsten = "Tungsten (W · A = 1.00)"
    case molybdenum = "Molybdenum (Mo · A = 0.71)"
    case nacl = "Halite (NaCl · A = 0.70)"
    case niobium = "Niobium (Nb · A = 0.51)"
    case kcl = "Sylvite (KCl · A = 0.37)"
    case lithium = "Lithium (Li · A = 8.38)"
    case custom = "Custom (C₁₁, C₁₂, C₄₄)"

    public var id: String { rawValue }

    /// Single-crystal elastic constants `(C₁₁, C₁₂, C₄₄)` in GPa (`nil` for `.custom`).
    public var singleCrystalConstantsGPa: (c11: Double, c12: Double, c44: Double)? {
        switch self {
        case .nickel:     return (247.0, 153.0, 122.0)
        case .copper:     return (168.4, 121.4, 75.4)
        case .silver:     return (124.0, 93.4, 46.1)
        case .gold:       return (192.9, 163.8, 41.5)
        case .ironBCC:    return (231.4, 134.7, 116.4)
        case .silicon:    return (165.7, 63.9, 79.6)
        case .mgo:        return (297.0, 95.3, 155.7)
        case .aluminum:   return (107.3, 60.9, 28.3)
        case .tungsten:   return (522.4, 204.4, 159.0)
        case .molybdenum: return (463.7, 157.8, 109.2)
        case .nacl:       return (49.1, 12.8, 12.8)
        case .niobium:    return (246.5, 134.5, 28.7)
        case .kcl:        return (40.5, 6.6, 6.3)
        case .lithium:    return (13.5, 11.4, 8.8)
        case .custom:     return nil
        }
    }
}

/// Isotropic linear elasticity material presets `(E in GPa, ν)`. Any custom `(E, ν)` can also be entered directly.
public enum IsotropicMaterialPreset: String, CaseIterable, Identifiable, Sendable, Codable {
    case custom = "Custom (Any E, ν)"
    case normalizedDefault = "Normalized Reference (E=1, ν=0.25)"
    case fusedSilica = "Fused Silica Glass (ν=0.17, E=72)"
    case ceramicSiC = "Silicon Carbide SiC (ν=0.19, E=410)"
    case granite = "Granite / Rock (ν=0.20, E=50)"
    case sodaLimeGlass = "Soda-Lime Glass (ν=0.23, E=70)"
    case nickelAggregate = "Nickel Polycrystal (ν=0.289, E=217.8)"
    case steel = "Structural Steel (ν=0.30, E=200)"
    case aluminumAlloy = "Aluminum Alloy (ν=0.33, E=70)"
    case pmma = "PMMA Acrylic (ν=0.37, E=3.2)"
    case auxetic = "Auxetic Metamaterial (ν=−0.30, E=1)"

    public var id: String { rawValue }

    /// Reference `(E in GPa, ν)` (`nil` for `.custom`).
    public var constants: (eGPa: Double, nu: Double)? {
        switch self {
        case .custom:            return nil
        case .normalizedDefault: return (1.0, 0.25)
        case .fusedSilica:       return (72.0, 0.17)
        case .ceramicSiC:        return (410.0, 0.19)
        case .granite:           return (50.0, 0.20)
        case .sodaLimeGlass:     return (70.0, 0.23)
        case .nickelAggregate:   return (217.79875, 0.28875)
        case .steel:             return (200.0, 0.30)
        case .aluminumAlloy:     return (70.0, 0.33)
        case .pmma:              return (3.2, 0.37)
        case .auxetic:           return (1.0, -0.30)
        }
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

    /// In-plane cubic texture order parameter `f in [0, 1]` (used when `split.isCubicAnisotropic`).
    /// Interpolates between isotropic Ni aggregate (`f = 0`, Zener `A = 1.00`) and single-crystal Ni (`f = 1`, `A = 2.60`).
    public let cubicTextureF: Double
    /// In-plane crystal cube-axis rotation angle `phi` in degrees (used when `split.isCubicAnisotropic`).
    public let cubicAngleDeg: Double

    /// Shear modulus `G = E / (2 (1 + nu))`.
    public let shearG: Double
    /// First 2D Lamé constant (`lambda_strain` or `lambda_stress`).
    public let lameLambda: Double
    /// 2D plane bulk modulus `K_2D = lambda + G`.
    public let bulkK2D: Double

    /// Base single-crystal 3D cubic constants `(C₁₁, C₁₂, C₄₄)` supplied before texture blending / `youngE` scaling.
    public let singleCrystalC11: Double
    public let singleCrystalC12: Double
    public let singleCrystalC44: Double
    /// When `true`, scales the cubic aggregate modulus `E_iso` to match `youngE`; when `false`, uses unscaled `(C₁₁, C₁₂, C₄₄)`.
    public let normalizeCubicByYoungE: Bool
    /// Unscaled isotropic aggregate Young's modulus `E_iso` computed from `(singleCrystalC11, singleCrystalC12, singleCrystalC44)`.
    public let cubicIsoYoungE: Double

    /// Scaled 3D cubic elastic moduli `(c11, c12, c44)` (matching `youngE` scale when `normalizeCubicByYoungE == true`).
    public let cubicC11: Double
    public let cubicC12: Double
    public let cubicC44: Double
    /// Reduced 2D cubic stiffness matrix `C*(phi)` (plane stress Eq. 7 or plane strain), rotated by `cubicAngleDeg`.
    public let cubicVoigt: Voigt3x3
    /// Plane-stress reduced 2D cubic stiffness matrix `C_PS(phi)` (used for thin-plate FvK bending regardless of `planeKind`).
    public let cubicPlaneStressVoigt: Voigt3x3
    /// Exact 2D cubic compliance matrix `S*(phi) = C*(phi)^(-1)`.
    public let cubicCompliance: Voigt3x3
    /// Boxed optional 3D orientation extras so `ElasticMaterial2D` stays compact in value-type structs.
    private final class Cubic3DExtras: Sendable, Equatable {
        let planeStrainOutOfPlane: PlaneStrainOutOfPlane3x3
        let outOfPlaneShear: Double
        let effectiveZenerRatio: Double?

        init(
            planeStrainOutOfPlane: PlaneStrainOutOfPlane3x3,
            outOfPlaneShear: Double,
            effectiveZenerRatio: Double? = nil
        ) {
            self.planeStrainOutOfPlane = planeStrainOutOfPlane
            self.outOfPlaneShear = outOfPlaneShear
            self.effectiveZenerRatio = effectiveZenerRatio
        }

        static func == (lhs: Cubic3DExtras, rhs: Cubic3DExtras) -> Bool {
            lhs.planeStrainOutOfPlane == rhs.planeStrainOutOfPlane &&
                lhs.outOfPlaneShear == rhs.outOfPlaneShear &&
                lhs.effectiveZenerRatio == rhs.effectiveZenerRatio
        }
    }

    private let cubic3DExtras: Cubic3DExtras?

    /// Out-of-plane stress coupling matrix `C_OI` for exact 3D plane-strain von Mises evaluation.
    public var cubicPlaneStrainOutOfPlane: PlaneStrainOutOfPlane3x3 {
        if let ext = cubic3DExtras { return ext.planeStrainOutOfPlane }
        return PlaneStrainOutOfPlane3x3(
            r33_0: cubicC12, r33_1: cubicC12, r33_2: 0.0,
            r23_0: 0.0, r23_1: 0.0, r23_2: 0.0,
            r13_0: 0.0, r13_1: 0.0, r13_2: 0.0
        )
    }

    /// Effective out-of-plane transverse shear modulus `(C44' + C55') / 2` for Mindlin-Reissner plate buckling.
    public var cubicOutOfPlaneShear: Double {
        cubic3DExtras?.outOfPlaneShear ?? cubicC44
    }

    /// In-plane equibiaxial modulus `M = (C_00 + 2*C_01 + C_11) / 2` in current 2D elasticity (`planeStress` or `planeStrain`).
    public var biaxialModulus: Double {
        if split.isCubicAnisotropic {
            return 0.5 * (cubicVoigt.c00 + 2.0 * cubicVoigt.c01 + cubicVoigt.c11)
        }
        return 2.0 * bulkK2D
    }

    /// Zener elastic anisotropy ratio `A = 2 c44 / (c11 - c12)` (`1.0` when isotropic, or effective average for Voigt polycrystals).
    public var zenerRatio: Double {
        guard split.isCubicAnisotropic else { return 1.0 }
        if let customA = cubic3DExtras?.effectiveZenerRatio { return customA }
        let denom = max(1e-12, cubicC11 - cubicC12)
        return (2.0 * cubicC44) / denom
    }

    /// Single-crystal Zener anisotropy ratio `A_sc = 2 C44 / (C11 - C12)` (`f = 1`).
    public var singleCrystalZenerRatio: Double {
        (2.0 * singleCrystalC44) / max(1e-12, singleCrystalC11 - singleCrystalC12)
    }

    public init(
        youngE: Double = 1.0,
        poissonNu: Double = 0.25,
        planeKind: PlaneElasticityKind = .planeStress,
        split: ElasticEnergySplit = .isotropic,
        cubicTextureF: Double = 0.0,
        cubicAngleDeg: Double = 0.0,
        cubicSingleCrystal: (c11: Double, c12: Double, c44: Double)? = nil,
        normalizeCubicByYoungE: Bool = true
    ) {
        let safeE = max(1e-6, youngE.isFinite ? youngE : 1.0)
        // Allow arbitrary physical isotropic nu in [-0.95, 0.499]; Miehe requires nu >= 0 for spectral psi+ convexity
        let minNu = (split == .miehe) ? 0.0 : -0.95
        let safeNu = min(0.499, max(minNu, poissonNu.isFinite ? poissonNu : 0.25))
        let safeF = min(1.0, max(0.0, cubicTextureF.isFinite ? cubicTextureF : 0.0))
        let safePhi = cubicAngleDeg.isFinite ? cubicAngleDeg : 0.0
        self.poissonNu = safeNu
        self.planeKind = planeKind
        self.split = split
        self.cubicTextureF = safeF
        self.cubicAngleDeg = safePhi
        self.normalizeCubicByYoungE = normalizeCubicByYoungE

        let raw11 = cubicSingleCrystal?.c11 ?? 247.0
        let raw12 = cubicSingleCrystal?.c12 ?? 153.0
        let raw44 = cubicSingleCrystal?.c44 ?? 122.0
        // Enforce 3D cubic Born stability: c11 > 0, c44 > 0, -0.5*c11 < c12 < c11
        let scC11 = max(1e-6, raw11.isFinite ? raw11 : 247.0)
        let scC44 = max(1e-6, raw44.isFinite ? raw44 : 122.0)
        let scC12 = min(0.995 * scC11, max(-0.495 * scC11, raw12.isFinite ? raw12 : 153.0))
        self.singleCrystalC11 = scC11
        self.singleCrystalC12 = scC12
        self.singleCrystalC44 = scC44

        // General [001]-fiber Voigt isotropic aggregate and cubic texture interpolation (Degeiter & Salman, Eq. 4)
        let rawDeltaC = 0.25 * (2.0 * scC44 - (scC11 - scC12))
        let deltaC = min(rawDeltaC, 0.98 * (scC11 + 2.0 * scC12))
        let c11Iso = max(1e-9, scC11 + deltaC)
        let c12Iso = scC12 - deltaC
        // Enforce exact Zener isotropy c11Iso - c12Iso == 2*c44Iso at f = 0 (equals scC44 - rawDeltaC when unclamped)
        let c44Iso = max(1e-9, 0.5 * (c11Iso - c12Iso))
        let eIso = max(1e-12, ((c11Iso - c12Iso) * (c11Iso + 2.0 * c12Iso)) / max(1e-12, c11Iso + c12Iso))
        self.cubicIsoYoungE = eIso

        let effE = (split.isCubicAnisotropic && !normalizeCubicByYoungE) ? eIso : safeE
        self.youngE = effE

        let g = effE / (2.0 * (1.0 + safeNu))
        let lam: Double
        switch planeKind {
        case .planeStress:
            lam = (effE * safeNu) / (1.0 - safeNu * safeNu)
        case .planeStrain:
            lam = (effE * safeNu) / ((1.0 + safeNu) * (1.0 - 2.0 * safeNu))
        }
        self.shearG = g
        self.lameLambda = lam
        self.bulkK2D = lam + g

        let scale = normalizeCubicByYoungE ? (safeE / eIso) : 1.0
        let c11 = scale * (c11Iso - deltaC * safeF)
        let c12 = scale * (c12Iso + deltaC * safeF)
        let c44 = scale * (c44Iso + deltaC * safeF)
        self.cubicC11 = c11
        self.cubicC12 = c12
        self.cubicC44 = c44

        let corr = (c12 * c12) / max(1e-18, c11)
        let c11PS = c11 - corr
        let c12PS = c12 - corr
        let cPSMat = Self.rotateVoigt(
            Voigt3x3(c00: c11PS, c01: c12PS, c02: 0.0, c11: c11PS, c12: 0.0, c22: c44),
            angleDeg: safePhi
        )
        self.cubicPlaneStressVoigt = cPSMat

        let cMat: Voigt3x3
        switch planeKind {
        case .planeStress:
            cMat = cPSMat
        case .planeStrain:
            cMat = Self.rotateVoigt(
                Voigt3x3(c00: c11, c01: c12, c02: 0.0, c11: c11, c12: 0.0, c22: c44),
                angleDeg: safePhi
            )
        }
        self.cubicVoigt = cMat
        self.cubicCompliance = cMat.symmetricInverse()
        self.cubic3DExtras = nil
    }

    private init(
        template: ElasticMaterial2D,
        angleDeg: Double,
        cubicVoigt: Voigt3x3,
        cubicPlaneStressVoigt: Voigt3x3,
        cubic3DExtras: Cubic3DExtras?
    ) {
        self.youngE = template.youngE
        self.poissonNu = template.poissonNu
        self.planeKind = template.planeKind
        self.split = template.split
        self.cubicTextureF = template.cubicTextureF
        self.cubicAngleDeg = angleDeg
        self.shearG = template.shearG
        self.lameLambda = template.lameLambda
        self.bulkK2D = template.bulkK2D
        self.singleCrystalC11 = template.singleCrystalC11
        self.singleCrystalC12 = template.singleCrystalC12
        self.singleCrystalC44 = template.singleCrystalC44
        self.normalizeCubicByYoungE = template.normalizeCubicByYoungE
        self.cubicIsoYoungE = template.cubicIsoYoungE
        self.cubicC11 = template.cubicC11
        self.cubicC12 = template.cubicC12
        self.cubicC44 = template.cubicC44
        self.cubicPlaneStressVoigt = cubicPlaneStressVoigt
        self.cubicVoigt = cubicVoigt
        self.cubicCompliance = cubicVoigt.symmetricInverse()
        self.cubic3DExtras = cubic3DExtras
    }

    /// Returns a copy oriented by arbitrary 3D crystal axes `R in SO(3)` using the exact Bond-equivalent
    /// 4th-order cubic tensor decomposition and analytical plane-stress Schur condensation / plane-strain projection.
    public func withOrientation3D(_ axes: CrystalAxes3D, angleDeg: Double? = nil) -> ElasticMaterial2D {
        guard split.isCubicAnisotropic else { return self }

        let c11 = cubicC11
        let c12 = cubicC12
        let c44 = cubicC44
        let deltaA = c11 - c12 - 2.0 * c44

        // Engineering Voigt pairs I in {0..5}: 0:(0,0), 1:(1,1), 2:(2,2), 3:(1,2), 4:(0,2), 5:(0,1)
        let a0 = (axes.a0x, axes.a0y, axes.a0z)
        let a1 = (axes.a1x, axes.a1y, axes.a1z)
        let a2 = (axes.a2x, axes.a2y, axes.a2z)

        @inline(__always) func voigtVec(_ a: (Double, Double, Double)) -> (Double, Double, Double, Double, Double, Double) {
            (a.0 * a.0, a.1 * a.1, a.2 * a.2, a.1 * a.2, a.0 * a.2, a.0 * a.1)
        }
        let v0 = voigtVec(a0)
        let v1 = voigtVec(a1)
        let v2 = voigtVec(a2)
        let vv0 = [v0.0, v0.1, v0.2, v0.3, v0.4, v0.5]
        let vv1 = [v1.0, v1.1, v1.2, v1.3, v1.4, v1.5]
        let vv2 = [v2.0, v2.1, v2.2, v2.3, v2.4, v2.5]

        @inline(__always) func c6(_ i: Int, _ j: Int) -> Double {
            var val = deltaA * (vv0[i] * vv0[j] + vv1[i] * vv1[j] + vv2[i] * vv2[j])
            if i < 3 && j < 3 {
                val += c12 + (i == j ? 2.0 * c44 : 0.0)
            } else if i >= 3 && j >= 3 && i == j {
                val += c44
            }
            return val
        }

        // In-plane I = (0, 1, 5), Out-of-plane O = (2, 3, 4)
        let cII = Voigt3x3(
            c00: c6(0, 0), c01: c6(0, 1), c02: c6(0, 5),
            c11: c6(1, 1), c12: c6(1, 5), c22: c6(5, 5)
        )
        let cOO = Voigt3x3(
            c00: c6(2, 2), c01: c6(2, 3), c02: c6(2, 4),
            c11: c6(3, 3), c12: c6(3, 4), c22: c6(4, 4)
        )
        let invCOO = cOO.symmetricInverse()

        // Columns of C_OI (rows 2, 3, 4; cols 0, 1, 5)
        let oi0 = (c6(2, 0), c6(3, 0), c6(4, 0))
        let oi1 = (c6(2, 1), c6(3, 1), c6(4, 1))
        let oi2 = (c6(2, 5), c6(3, 5), c6(4, 5))

        let z0 = invCOO.matVec(oi0.0, oi0.1, oi0.2)
        let z1 = invCOO.matVec(oi1.0, oi1.1, oi1.2)
        let z2 = invCOO.matVec(oi2.0, oi2.1, oi2.2)

        @inline(__always) func dot(_ x: (Double, Double, Double), _ y: (Double, Double, Double)) -> Double {
            x.0 * y.0 + x.1 * y.1 + x.2 * y.2
        }
        let s01 = 0.5 * (dot(oi0, z1) + dot(oi1, z0))
        let s02 = 0.5 * (dot(oi0, z2) + dot(oi2, z0))
        let s12 = 0.5 * (dot(oi1, z2) + dot(oi2, z1))
        let cPS = Voigt3x3(
            c00: cII.c00 - dot(oi0, z0),
            c01: cII.c01 - s01,
            c02: cII.c02 - s02,
            c11: cII.c11 - dot(oi1, z1),
            c12: cII.c12 - s12,
            c22: cII.c22 - dot(oi2, z2)
        )

        let cOI = PlaneStrainOutOfPlane3x3(
            r33_0: oi0.0, r33_1: oi1.0, r33_2: oi2.0,
            r23_0: oi0.1, r23_1: oi1.1, r23_2: oi2.1,
            r13_0: oi0.2, r13_1: oi1.2, r13_2: oi2.2
        )
        let cChosen = (planeKind == .planeStress) ? cPS : cII
        let effAngle = angleDeg ?? axes.outOfPlaneTiltDeg
        let avgShear = 0.5 * (cOO.c11 + cOO.c22)

        return ElasticMaterial2D(
            template: self,
            angleDeg: effAngle,
            cubicVoigt: cChosen,
            cubicPlaneStressVoigt: cPS,
            cubic3DExtras: Cubic3DExtras(planeStrainOutOfPlane: cOI, outOfPlaneShear: avgShear)
        )
    }

    /// Returns a copy with custom precomputed 2D cubic Voigt stiffness matrices (e.g., Voigt area average).
    public func withCustomCubicVoigt(
        _ voigt: Voigt3x3,
        planeStressVoigt: Voigt3x3,
        outOfPlaneShear: Double? = nil,
        planeStrainOutOfPlane: PlaneStrainOutOfPlane3x3? = nil
    ) -> ElasticMaterial2D {
        let effA = (2.0 * voigt.c22) / max(1e-12, 0.5 * (voigt.c00 + voigt.c11) - voigt.c01)
        let extras = Cubic3DExtras(
            planeStrainOutOfPlane: planeStrainOutOfPlane ?? cubicPlaneStrainOutOfPlane,
            outOfPlaneShear: outOfPlaneShear ?? cubicOutOfPlaneShear,
            effectiveZenerRatio: effA
        )
        return ElasticMaterial2D(
            template: self,
            angleDeg: 0.0,
            cubicVoigt: voigt,
            cubicPlaneStressVoigt: planeStressVoigt,
            cubic3DExtras: extras
        )
    }

    /// Evaluates exact 3D out-of-plane stresses `(s33, s23, s13)` under 2D plane strain (`(0,0,0)` for plane stress).
    public func planeStrainOutOfPlaneStress(
        e11: Double, e22: Double, g12: Double,
        gDeg: Double, ev: ElasticSplitEval,
        s11: Double, s22: Double
    ) -> (s33: Double, s23: Double, s13: Double) {
        guard planeKind == .planeStrain else { return (0.0, 0.0, 0.0) }
        if split == .cubic {
            let raw = cubicPlaneStrainOutOfPlane.mul(e11, e22, g12)
            return (gDeg * raw.s33, gDeg * raw.s23, gDeg * raw.s13)
        } else if split == .cubicNoTension {
            let eM = cubicCompliance.matVec(ev.sigMinus.0, ev.sigMinus.1, ev.sigMinus.2)
            let raw = cubicPlaneStrainOutOfPlane.mul(
                gDeg * (e11 - eM.0) + eM.0,
                gDeg * (e22 - eM.1) + eM.1,
                gDeg * (g12 - eM.2) + eM.2
            )
            return raw
        }
        return (poissonNu * (s11 + s22), 0.0, 0.0)
    }

    /// Evaluates exact 3D-consistent von Mises stress `sigma_vM` (handling both plane stress and plane strain).
    @inlinable
    public func vonMisesStress(
        e11: Double, e22: Double, g12: Double,
        gDeg: Double, ev: ElasticSplitEval,
        s11: Double, s22: Double, s12: Double
    ) -> Double {
        if planeKind == .planeStrain {
            let (s33, s23, s13) = planeStrainOutOfPlaneStress(
                e11: e11, e22: e22, g12: g12,
                gDeg: gDeg, ev: ev, s11: s11, s22: s22
            )
            let d12 = s11 - s22
            let d23 = s22 - s33
            let d31 = s33 - s11
            let rad = 0.5 * (d12 * d12 + d23 * d23 + d31 * d31) + 3.0 * (s12 * s12 + s23 * s23 + s13 * s13)
            return rad.isFinite ? sqrt(max(0.0, rad)) : .nan
        }
        let rad = s11 * s11 - s11 * s22 + s22 * s22 + 3.0 * s12 * s12
        return rad.isFinite ? sqrt(max(0.0, rad)) : .nan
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
        case .cubicNoTension:
            return evalCubicNoTension(e11: e11, e22: e22, g12: g12)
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

    /// Exact C-orthogonal / no-tension split (Freddi & Royer-Carfagni 2010; Vicentini et al. 2024)
    /// for 2D rotated cubic elasticity: `eps = eps+ + eps-`, `eps+ >= 0`, `sig- = C eps- <= 0`, `sig- : eps+ = 0`.
    private func evalCubicNoTension(e11: Double, e22: Double, g12: Double) -> ElasticSplitEval {
        let (s11, s22, s12) = cubicVoigt.matVec(e11, e22, g12)
        let psiTotal = 0.5 * (s11 * e11 + s22 * e22 + s12 * g12)

        // 1. All-tension cone: lambda_min(eps) >= 0 => eps- = 0, sig- = 0, psi- = 0
        let eMean = 0.5 * (e11 + e22)
        let eRad = hypot(0.5 * (e11 - e22), 0.5 * g12)
        if eMean - eRad >= 0.0 {
            return ElasticSplitEval(
                psiPlus: psiTotal,
                psiMinus: 0.0,
                sigPlus: (s11, s22, s12),
                sigMinus: (0.0, 0.0, 0.0),
                cPlus: cubicVoigt,
                cMinus: .zero
            )
        }

        // 2. All-compression dual cone: lambda_max(C * eps) <= 0 => eps+ = 0, psi+ = 0, sig- = C eps
        let sMean = 0.5 * (s11 + s22)
        let sRad = hypot(0.5 * (s11 - s22), s12)
        if sMean + sRad <= 0.0 {
            return ElasticSplitEval(
                psiPlus: 0.0,
                psiMinus: psiTotal,
                sigPlus: (0.0, 0.0, 0.0),
                sigMinus: (s11, s22, s12),
                cPlus: .zero,
                cMinus: cubicVoigt
            )
        }

        // 3. Mixed tension-compression cone: rank-1 eps+ = gamma (n x n), sig- = -p (t x t),
        //    normalized to strictly 0-homogeneous dimensionless variables (u = e / ||e||, sHat = cScale * S).
        let eNorm = hypot(e11, hypot(e22, g12))
        let cScale = max(cubicVoigt.c00, max(cubicVoigt.c11, cubicVoigt.c22))
        guard eNorm > 0.0, cScale > 0.0 else {
            return ElasticSplitEval(
                psiPlus: psiTotal,
                psiMinus: 0.0,
                sigPlus: (s11, s22, s12),
                sigMinus: (0.0, 0.0, 0.0),
                cPlus: cubicVoigt,
                cMinus: .zero
            )
        }
        let invENorm = 1.0 / eNorm
        let u0 = e11 * invENorm
        let u1 = e22 * invENorm
        let u2 = g12 * invENorm
        let sHat = Voigt3x3(
            c00: cubicCompliance.c00 * cScale,
            c01: cubicCompliance.c01 * cScale,
            c02: cubicCompliance.c02 * cScale,
            c11: cubicCompliance.c11 * cScale,
            c12: cubicCompliance.c12 * cScale,
            c22: cubicCompliance.c22 * cScale
        )

        @inline(__always) func stressBasis(_ th: Double) -> (
            m: (Double, Double, Double),
            mp: (Double, Double, Double),
            mpp: (Double, Double, Double)
        ) {
            let twoT = 2.0 * th
            let c2 = cos(twoT)
            let s2 = sin(twoT)
            return (
                m: (0.5 * (1.0 - c2), 0.5 * (1.0 + c2), -0.5 * s2),
                mp: (s2, -s2, -c2),
                mpp: (2.0 * c2, -2.0 * c2, 2.0 * s2)
            )
        }

        @inline(__always) func dualObj(_ th: Double) -> (w: Double, a: Double, f: Double) {
            let m = stressBasis(th).m
            let w = -(m.0 * u0 + m.1 * u1 + m.2 * u2)
            guard w > 0.0 else { return (w, 1.0, -1.0) }
            let sm = sHat.matVec(m.0, m.1, m.2)
            let a = max(1e-30, m.0 * sm.0 + m.1 * sm.1 + m.2 * sm.2)
            return (w, a, (0.5 * w * w) / a)
        }

        @inline(__always) func wrapPi(_ x: Double) -> Double {
            var r = x.truncatingRemainder(dividingBy: Double.pi)
            if r < 0.0 { r += Double.pi }
            return r
        }

        // Seed from compressive principal strain direction + uniform 24-angle grid on [0, pi)
        var theta = wrapPi(0.5 * atan2(u2, u0 - u1))
        var bestF = dualObj(theta).f
        for k in 0..<24 {
            let thCand = Double(k) * (Double.pi / 24.0)
            let fCand = dualObj(thCand).f
            if fCand > bestF {
                bestF = fCand
                theta = thCand
            }
        }
        guard bestF > 0.0 else {
            return ElasticSplitEval(
                psiPlus: psiTotal,
                psiMinus: 0.0,
                sigPlus: (s11, s22, s12),
                sigMinus: (0.0, 0.0, 0.0),
                cPlus: cubicVoigt,
                cMinus: .zero
            )
        }

        // Safeguarded 1D Newton maximization of dimensionless dual objective f(th) to machine precision
        for _ in 0..<16 {
            let basis = stressBasis(theta)
            let m = basis.m
            let mp = basis.mp
            let mpp = basis.mpp
            let smHat = sHat.matVec(m.0, m.1, m.2)
            let smpHat = sHat.matVec(mp.0, mp.1, mp.2)
            let aHat = max(1e-30, m.0 * smHat.0 + m.1 * smHat.1 + m.2 * smHat.2)
            let bHat = mp.0 * smHat.0 + mp.1 * smHat.1 + mp.2 * smHat.2
            let cHat = mp.0 * smpHat.0 + mp.1 * smpHat.1 + mp.2 * smpHat.2
            let wHat = -(m.0 * u0 + m.1 * u1 + m.2 * u2)
            guard wHat > 0.0 else { break }
            let pHat = wHat / aHat
            let fCur = 0.5 * pHat * wHat
            let g = -(mp.0 * u0 + mp.1 * u1 + mp.2 * u2) - pHat * bHat
            if abs(g) <= 1e-14 {
                break
            }

            let ep0 = u0 + pHat * smHat.0
            let ep1 = u1 + pHat * smHat.1
            let ep2 = u2 + pHat * smHat.2
            let schurCHat = max(0.0, cHat - (bHat * bHat) / aHat)
            let kappaHat = (mpp.0 * ep0 + mpp.1 * ep1 + mpp.2 * ep2) + pHat * schurCHat
            let denom = kappaHat + (bHat / aHat) * g
            var step = (denom > 1e-12) ? max(-0.35, min(0.35, g / denom)) : (g >= 0.0 ? 0.05 : -0.05)

            var accepted = false
            for _ in 0..<12 {
                let fTry = dualObj(theta + step).f
                if fTry >= fCur * (1.0 - 1e-15) {
                    accepted = true
                    break
                }
                step *= 0.5
            }
            guard accepted else { break }
            theta = wrapPi(theta + step)
            if abs(step) < 1e-15 { break }
        }

        // Evaluate exact primal/dual fields and scale-invariant PSD consistent tangent
        let finalBasis = stressBasis(theta)
        let m = finalBasis.m
        let mp = finalBasis.mp
        let mpp = finalBasis.mpp
        let smHat = sHat.matVec(m.0, m.1, m.2)
        let smpHat = sHat.matVec(mp.0, mp.1, mp.2)
        let aHat = max(1e-30, m.0 * smHat.0 + m.1 * smHat.1 + m.2 * smHat.2)
        let bHat = mp.0 * smHat.0 + mp.1 * smHat.1 + mp.2 * smHat.2
        let cHat = mp.0 * smpHat.0 + mp.1 * smpHat.1 + mp.2 * smpHat.2
        let wHat = max(0.0, -(m.0 * u0 + m.1 * u1 + m.2 * u2))
        let pHat = wHat / aHat

        let p = pHat * (eNorm * cScale)
        let sigMin0 = -p * m.0
        let sigMin1 = -p * m.1
        let sigMin2 = -p * m.2
        let psiMinus = min(max(0.0, psiTotal), 0.5 * p * (wHat * eNorm))
        let psiPlus = max(0.0, psiTotal - psiMinus)
        let sigPlus = (s11 - sigMin0, s22 - sigMin1, s12 - sigMin2)

        let ep0 = u0 + pHat * smHat.0
        let ep1 = u1 + pHat * smHat.1
        let ep2 = u2 + pHat * smHat.2
        let curvHat = max(0.0, mpp.0 * ep0 + mpp.1 * ep1 + mpp.2 * ep2)
        let schurCHat = max(1e-30, cHat - (bHat * bHat) / aHat)
        let kappaHat = curvHat + pHat * schurCHat
        let ba = bHat / aHat
        let v0 = mp.0 - ba * m.0
        let v1 = mp.1 - ba * m.1
        let v2 = mp.2 - ba * m.2

        let invAScale = cScale / aHat
        let pkScale = (kappaHat > 0.0) ? (cScale * (pHat / kappaHat)) : 0.0
        let cMinus = Voigt3x3(
            c00: invAScale * m.0 * m.0 + pkScale * v0 * v0,
            c01: invAScale * m.0 * m.1 + pkScale * v0 * v1,
            c02: invAScale * m.0 * m.2 + pkScale * v0 * v2,
            c11: invAScale * m.1 * m.1 + pkScale * v1 * v1,
            c12: invAScale * m.1 * m.2 + pkScale * v1 * v2,
            c22: invAScale * m.2 * m.2 + pkScale * v2 * v2
        )
        let cPlus = cubicVoigt.combined(scaleA: 1.0, with: cMinus, scaleB: -1.0)

        return ElasticSplitEval(
            psiPlus: psiPlus,
            psiMinus: psiMinus,
            sigPlus: sigPlus,
            sigMinus: (sigMin0, sigMin1, sigMin2),
            cPlus: cPlus,
            cMinus: cMinus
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
