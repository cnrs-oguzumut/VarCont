import Foundation
import Accelerate

/// Macroscopic affine loading mode `E0` in `u(X) = mu * E0 * (X - Xc) + w(X)`.
public enum PhaseFieldLoadingKind: String, CaseIterable, Identifiable, Sendable, Codable {
    case uniaxialStress = "Uniaxial Stress (Poisson-Adjusted)"
    case uniaxialStrain = "Uniaxial Strain (E₁₁ = 1)"
    case equibiaxial = "Equibiaxial Tension (E₁₁ = E₂₂ = 1)"
    case pureShear = "Pure Shear (E₁₂ = 1)"
    case custom = "Custom Tensor E₀"

    public var id: String { rawValue }
}

/// Optional initial crack/defect seeding (used for irreversible crack propagation or AT1 seeding).
public enum PhaseFieldNotchKind: String, CaseIterable, Identifiable, Sendable, Codable {
    case none = "None (Homogeneous)"
    case edgeNotch = "Left Edge Notch"
    case centerNotch = "Center Crack"
    case randomPinholes = "Random Pinholes"

    public var id: String { rawValue }
}

/// Irreversibility enforcement law when `irreversible == true`:
/// - `monotoneEverywhere`: strict pointwise `alpha_dot(x) >= 0` (`alpha^(k+1)(x) >= alpha^(k)(x)` everywhere).
/// - `crackSetThreshold`: relaxed crack-set lock (Bourdin–Francfort–Marigo / Degeiter & Salman Eq. 14) —
///   locks `alpha_lower(x) = alpha^(k)(x)` only once `alpha^(k)(x) >= crackLockThreshold` (default `0.95`), allowing
///   partially damaged cell interiors (`alpha < 0.95`) to elastically unload into polygonal/hexagonal cells.
public enum PhaseFieldIrreversibilityMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case monotoneEverywhere = "Pointwise (α̇ ≥ 0)"
    case crackSetThreshold = "Crack-Set (α ≥ 0.95)"

    public var id: String { rawValue }
}

/// Constitutive law for the Winkler / shear-lag substrate (`k_s = lam2^(-2) > 0`):
/// - `linearElastic`: classic linear shear traction `tau_s = k_s * w`.
/// - `huberNonlinear`: path-independent C¹ yielding substrate capping `|tau_s|` at `tau_y` (Kelly–Tyson / Huber)
///   with optional linear hardening `H_s >= 0` (works in both Continuation and Quasi-Static L-BFGS).
/// - `elastoplastic`: exact rate-independent incremental variational J₂ slip plasticity with isotropic linear
///   hardening `H_s >= 0`, storing `(w^p_1, w^p_2, p)` per Gauss point across quasi-static load steps.
public enum SubstratePlasticityKind: String, CaseIterable, Identifiable, Sendable, Codable {
    case linearElastic = "Linear Elastic"
    case huberNonlinear = "Yielding (Reversible Huber)"
    case elastoplastic = "Elastoplastic (J₂ Slip)"

    public var id: String { rawValue }
}

/// Per-Gauss-point plastic slip history `(w^p_1, w^p_2, p)` for the elastoplastic Winkler substrate
/// (indexed `ei * 4 + gpIdx`, length `4 * mesh.elements.count`).
public struct SubstratePlasticHistory: Sendable, Equatable {
    public var wp1: [Double]
    public var wp2: [Double]
    public var p: [Double]

    public var count: Int { p.count }

    public init(wp1: [Double], wp2: [Double], p: [Double]) {
        self.wp1 = wp1
        self.wp2 = wp2
        self.p = p
    }

    public static func zero(nGaussPoints: Int) -> SubstratePlasticHistory {
        let n = max(0, nGaussPoints)
        return SubstratePlasticHistory(
            wp1: [Double](repeating: 0.0, count: n),
            wp2: [Double](repeating: 0.0, count: n),
            p: [Double](repeating: 0.0, count: n)
        )
    }
}

/// 2D Vectorial Linear Elasticity + Phase-Field Fracture Model (AT2 & AT1) with Optional Winkler Substrate
/// on rectangular `Omega = [0, Lx] x [0, Ly]` discretized with C^0 Q1 bilinear quadrilaterals (`QuadMesh2D`).
///
/// Energy functional:
///   E[w, alpha; mu] = (1 / |Omega|) int_Omega [
///       g(alpha) * psi+(eps) + psi-(eps)
///     + (Gc / c_w) * (w(alpha) / ell + ell * |grad alpha|^2)
///     + 0.5 * k_s * |w|^2
///   ] dX1 dX2
///
/// with `g(alpha) = (1 - alpha)^2 + k_res`, `eps(u) = mu * E0 + eps(w)`,
/// and `k_s = lam2^(-2)` when Winkler substrate is enabled (`lam2 < inf`).
public struct PhaseFieldFracture2DModel: PhaseField2DInspectable {
    public let material: ElasticMaterial2D
    public let pfKind: PhaseFieldModelKind
    public let damageLawConfig: PhaseFieldDamageLawConfig
    public let damageLaw: CompiledDamageLaw
    public let gc: Double
    public let ell: Double
    public let kRes: Double
    /// Damage cutoff `alpha_th` used to compute XRD-style undamaged intact-film stress averages `⟨sigma_11⟩, ⟨sigma_22⟩`.
    public let intactAlphaThreshold: Double
    public let lam2: Double
    public let kFound: Double
    /// Substrate shear-lag constitutive law (`.linearElastic`, `.huberNonlinear`, or `.elastoplastic`).
    public let substratePlasticity: SubstratePlasticityKind
    /// Critical interfacial yield shear traction `tau_y > 0` (`w_y = tau_y / k_s`).
    public let substrateYieldStress: Double
    /// Isotropic plastic hardening stiffness `H_s >= 0` (`0` = perfectly plastic Kelly–Tyson).
    public let substrateHardeningH: Double
    public var hasNonlinearSubstrate: Bool { kFound > 0.0 && substratePlasticity != .linearElastic }
    public var usesPlasticSubstrateHistory: Bool { kFound > 0.0 && substratePlasticity == .elastoplastic }
    public var hasPlasticContinuumSubstrate: Bool { false }
    public let irreversible: Bool
    public let irreversibilityMode: PhaseFieldIrreversibilityMode
    public let crackLockThreshold: Double
    public let notchKind: PhaseFieldNotchKind
    public let explicitPinnedDamageNodes: [Int]
    public var hasNotch: Bool { notchKind != .none || !explicitPinnedDamageNodes.isEmpty }
    /// Spatially correlated log-normal quenched toughness disorder amplitude `sigma_G` (`0` = homogeneous `G_c`).
    public let gcDisorderSigma: Double
    /// Physical Gaussian correlation length `xi` for the quenched `G_c(X)` field.
    public let gcCorrelationLength: Double
    /// Deterministic RNG seed for the quenched `G_c(X)` field.
    public let gcDisorderSeed: UInt64
    /// Number of discrete circular pinholes seeded when `notchKind == .randomPinholes`.
    public let pinholeCount: Int
    /// Physical radius `r_p` of each circular pinhole defect when `notchKind == .randomPinholes`.
    public let pinholeRadius: Double
    /// Deterministic RNG seed for discrete pinhole center placement.
    public let pinholeSeed: UInt64

    /// Per-element fracture toughness `G_c^(e) > 0` (`count == mesh.elements.count`).
    public let gcElem: [Double]
    public let gcMin: Double
    public let gcMax: Double
    public var hasHeterogeneousGc: Bool { gcDisorderSigma > 0.0 || hasPolycrystalGBWeakening }
    /// Nodal area-averaged `G_c(X)` on the `(mesh.nx + 1) * (mesh.ny + 1)` display grid (populated when heterogeneous).
    public let gcDisplayGrid: [Double]?

    private final class PolycrystalStorage: Sendable {
        let config: PolycrystalConfig2D
        let microstructure: PolycrystalMicrostructure2D
        let assignment: PolycrystalMeshAssignment
        let grainMaterials: [ElasticMaterial2D]
        let elemGrain: [Int]
        let hasElasticContrast: Bool
        let hasGBWeakening: Bool
        let voigtAverageMaterial: ElasticMaterial2D
        let effectiveGcMean: Double
        let minElementElasticThresholdMu: Double

        init(
            config: PolycrystalConfig2D,
            microstructure: PolycrystalMicrostructure2D,
            assignment: PolycrystalMeshAssignment,
            hasElasticContrast: Bool,
            hasGBWeakening: Bool,
            voigtAverageMaterial: ElasticMaterial2D,
            effectiveGcMean: Double,
            minElementElasticThresholdMu: Double
        ) {
            self.config = config
            self.microstructure = microstructure
            self.assignment = assignment
            self.grainMaterials = microstructure.grains.map(\.material)
            self.elemGrain = assignment.elemGrain
            self.hasElasticContrast = hasElasticContrast
            self.hasGBWeakening = hasGBWeakening
            self.voigtAverageMaterial = voigtAverageMaterial
            self.effectiveGcMean = effectiveGcMean
            self.minElementElasticThresholdMu = minElementElasticThresholdMu
        }
    }

    private let polycrystalStorage: PolycrystalStorage?

    /// Optional polycrystalline microstructure configuration and precomputed per-grain materials.
    public var polycrystalConfig: PolycrystalConfig2D? { polycrystalStorage?.config }
    public var polycrystal: PolycrystalMicrostructure2D? { polycrystalStorage?.microstructure }
    public var polycrystalAssignment: PolycrystalMeshAssignment? { polycrystalStorage?.assignment }
    public var grainMaterials: [ElasticMaterial2D] { polycrystalStorage?.grainMaterials ?? [] }
    public var elemGrain: [Int] { polycrystalStorage?.elemGrain ?? [] }
    public var hasPolycrystal: Bool { polycrystalStorage != nil }
    public var hasPolycrystalElasticContrast: Bool { polycrystalStorage?.hasElasticContrast ?? false }
    public var hasPolycrystalGBWeakening: Bool { polycrystalStorage?.hasGBWeakening ?? false }
    /// Area-weighted Voigt-average film material (equals `material` when single-crystal / uniform).
    public var voigtAverageMaterial: ElasticMaterial2D { polycrystalStorage?.voigtAverageMaterial ?? material }

    @inline(__always)
    public func elementMaterial(_ elementIndex: Int) -> ElasticMaterial2D {
        hasPolycrystalElasticContrast ? grainMaterials[elemGrain[elementIndex]] : material
    }

    /// Macroscopic unit strain tensor `E0` in engineering Voigt `(E11, E22, Gamma12 = 2*E12)`.
    public let e0_11: Double
    public let e0_22: Double
    public let e0_g12: Double

    public let mesh: QuadMesh2D
    private let metricS: SparseSymmetricCSC
    private let gradScratchPool = GradientScratchPool()
    private let gpuEvaluatorCache = MetalLazyCache<MetalPhaseField3DEvaluator?>()
    let kConstCoupled: SparseSymmetricCSC
    /// Pre-assembled linear Winkler interface shift force `int_Omega k_found * Delta u_0 . N dOmega` on coupled DOFs.
    public let winklerShiftForceCoupled: [Double]
    /// Pre-assembled linear Winkler interface shift force on decoupled `uSub` DOFs.
    public let winklerShiftForceSub: [Double]
    /// Pre-assembled quadratic Winkler interface shift scalar `int_Omega k_found * |Delta u_0|^2 dOmega`.
    public let winklerShiftQuadCoeff: Double
    public var hasLinearWinklerShift: Bool { !winklerShiftForceCoupled.isEmpty }
    /// Pre-assembled `G_c(X)`-weighted damage stiffness `L_gc` and mass `M_gc` on `mesh.patternAlpha`
    /// (`nil` when homogeneous, in which case `mesh.LAlpha` / `mesh.MAlpha` scaled by `gc` are reused with zero overhead).
    let lAlphaGcWeighted: SparseSymmetricCSC?
    let mAlphaGcWeighted: SparseSymmetricCSC?
    /// Exact nodal linear AT1 damage force `int_Omega (G_c(X) / (c_w * ell)) N_i dOmega / |Omega|` (`count == mesh.nNodes`).
    let at1LinearAlphaForce: [Double]
    public var hasCoupledSubstrate: Bool { false }

    // MARK: - VariationalModel Conformance

    public let spatialDimension: Int = 2
    public var nFreeDOFs: Int { mesh.nFree }
    public var referenceElementCount: Int { mesh.isStructured ? mesh.nx : max(1, Int(round(sqrt(Double(mesh.elements.count))))) }
    public var metricMatrix: SymmetricStiffness { .sparse(metricS) }
    public let formulation: FormulationKind = .phaseField2D
    public let parameterLabel: String = "ε̄"
    public let fieldLabel: String = "α"
    public let forceLabel: String = "σ"
    public let hasTrivialBranch: Bool
    public var supportsGoldstoneTranslation: Bool {
        mesh.isStructured && mesh.hasPeriodicBC && !mesh.hasPerturbedVertices && !hasHeterogeneousGc && !hasPolycrystal && !hasNotch && !usesPlasticSubstrateHistory
    }
    public var hasPeriodicTransverseSymmetry: Bool {
        mesh.isStructured && mesh.bcY == .periodic && !mesh.hasPerturbedVertices && !hasHeterogeneousGc && !hasPolycrystal && !hasNotch
    }
    public var periodicMultiplicityCap: Int { mesh.periodicMultiplicityCap }
    public var defaultGoldstonePinDOFs: [Int] { [] }

    @inline(__always)
    func baseStrainAtGP(elemIndex: Int, gpIndex: Int) -> (Double, Double, Double) {
        if let lift = mesh.elemGPLiftingStrain {
            return lift[elemIndex * mesh.gpPerElement + gpIndex]
        }
        return (e0_11, e0_22, e0_g12)
    }

    public init(
        material: ElasticMaterial2D = ElasticMaterial2D(),
        pfKind: PhaseFieldModelKind = .at2,
        damageLawConfig: PhaseFieldDamageLawConfig = .standardQuadratic,
        gc: Double = 0.5,
        ell: Double = 0.08,
        kRes: Double = 1e-6,
        intactAlphaThreshold: Double = 0.10,
        lam2: Double = .infinity,
        substratePlasticity: SubstratePlasticityKind = .linearElastic,
        substrateYieldStress: Double = 0.5,
        substrateHardeningH: Double = 0.0,
        irreversible: Bool = false,
        irreversibilityMode: PhaseFieldIrreversibilityMode = .monotoneEverywhere,
        crackLockThreshold: Double = 0.95,
        loadingKind: PhaseFieldLoadingKind = .uniaxialStress,
        customE0: (Double, Double, Double) = (1.0, 0.0, 0.0),
        notchKind: PhaseFieldNotchKind = .none,
        gcDisorderSigma: Double = 0.0,
        gcCorrelationLength: Double = 0.25,
        gcDisorderSeed: UInt64 = 42,
        pinholeCount: Int = 15,
        pinholeRadius: Double = 0.08,
        pinholeSeed: UInt64 = 42,
        polycrystal polycrystalIn: PolycrystalConfig2D? = nil,
        mesh: QuadMesh2D,
        explicitPinnedDamageNodes: [Int] = []
    ) {
        self.explicitPinnedDamageNodes = explicitPinnedDamageNodes
        self.material = material
        self.pfKind = pfKind
        self.damageLawConfig = damageLawConfig
        let safeGc = max(1e-8, gc.isFinite ? gc : 0.5)
        let safeEll = max(1e-5, ell.isFinite ? ell : 0.08)
        let safeKRes = max(0.0, min(0.1, kRes.isFinite ? kRes : 1e-6))
        self.gc = safeGc
        self.ell = safeEll
        self.kRes = safeKRes
        let compiledLaw = CompiledDamageLaw.resolve(
            config: damageLawConfig,
            pfKind: pfKind,
            youngE: material.youngE,
            gc: safeGc,
            ell: safeEll
        )
        self.damageLaw = compiledLaw
        self.intactAlphaThreshold = min(0.99, max(0.01, intactAlphaThreshold.isFinite ? intactAlphaThreshold : 0.10))
        self.lam2 = lam2
        let rawKf = (lam2.isFinite && lam2 > 0.0) ? (1.0 / (lam2 * lam2)) : 0.0
        self.kFound = rawKf.isFinite ? rawKf : 0.0
        self.substratePlasticity = (self.kFound > 0.0) ? substratePlasticity : .linearElastic
        self.substrateYieldStress = max(1e-6, substrateYieldStress.isFinite ? substrateYieldStress : 0.5)
        self.substrateHardeningH = max(0.0, substrateHardeningH.isFinite ? substrateHardeningH : 0.0)
        self.irreversible = compiledLaw.requiresIrreversibility ? true : irreversible
        self.irreversibilityMode = irreversibilityMode
        self.crackLockThreshold = min(0.999, max(0.5, crackLockThreshold.isFinite ? crackLockThreshold : 0.95))
        self.notchKind = notchKind

        let safeSigmaG = max(0.0, min(1.5, gcDisorderSigma.isFinite ? gcDisorderSigma : 0.0))
        let safeXi = max(1e-4, gcCorrelationLength.isFinite ? gcCorrelationLength : max(2.0 * safeEll, 0.2))
        self.gcDisorderSigma = safeSigmaG
        self.gcCorrelationLength = safeXi
        self.gcDisorderSeed = gcDisorderSeed
        self.pinholeCount = max(1, min(500, pinholeCount))
        self.pinholeRadius = max(0.0, pinholeRadius.isFinite ? pinholeRadius : safeEll)
        self.pinholeSeed = pinholeSeed

        let sanitizedPoly = polycrystalIn?.sanitized()
        let polyActive = (sanitizedPoly?.enabled == true)
        let rawPolyMicro: PolycrystalMicrostructure2D? = polyActive
            ? PolycrystalMicrostructure2D(
                config: sanitizedPoly!,
                baseMaterial: material,
                lx: mesh.lx,
                ly: mesh.ly,
                originX: mesh.xMin,
                originY: mesh.yMin,
                bcX: mesh.bcX,
                bcY: mesh.bcY
            )
            : nil
        let polyMicro: PolycrystalMicrostructure2D? = rawPolyMicro?.clampedToSolid(mesh)
        let polyAssign: PolycrystalMeshAssignment? = polyMicro?.assignToMesh(mesh, ell: safeEll)
        let hasPolyContrast = polyActive && material.split.isCubicAnisotropic && material.cubicTextureF > 1e-9
        let hasPolyGB = polyActive && ((sanitizedPoly?.gbToughnessRatio ?? 1.0) < 1.0 - 1e-9)
        let avgMat = (hasPolyContrast ? polyAssign?.voigtAverageMaterial : nil) ?? material

        switch loadingKind {
        case .uniaxialStress:
            self.e0_11 = 1.0
            if material.split.isCubicAnisotropic {
                // Exact traction-free transverse response sigma_22 = 0, sigma_12 = 0 for cubic C*(phi)
                // (uses area-weighted Voigt average when polycrystal is active to prevent single-grain shear bias).
                let c = avgMat.cubicVoigt
                let det = c.c11 * c.c22 - c.c12 * c.c12
                if abs(det) > 1e-18 {
                    self.e0_22 = -(c.c22 * c.c01 - c.c12 * c.c02) / det
                    self.e0_g12 = -(-c.c12 * c.c01 + c.c11 * c.c02) / det
                } else {
                    self.e0_22 = -c.c01 / max(1e-12, c.c11)
                    self.e0_g12 = 0.0
                }
            } else {
                let nu = material.poissonNu
                if material.planeKind == .planeStress {
                    self.e0_22 = -nu
                } else {
                    self.e0_22 = -nu / max(1e-6, 1.0 - nu)
                }
                self.e0_g12 = 0.0
            }
        case .uniaxialStrain:
            self.e0_11 = 1.0; self.e0_22 = 0.0; self.e0_g12 = 0.0
        case .equibiaxial:
            self.e0_11 = 1.0; self.e0_22 = 1.0; self.e0_g12 = 0.0
        case .pureShear:
            self.e0_11 = 0.0; self.e0_22 = 0.0; self.e0_g12 = 2.0
        case .custom:
            self.e0_11 = customE0.0.isFinite ? customE0.0 : 1.0
            self.e0_22 = customE0.1.isFinite ? customE0.1 : 0.0
            self.e0_g12 = customE0.2.isFinite ? (2.0 * customE0.2) : 0.0
        }

        self.mesh = mesh
        self.metricS = mesh.buildCoupledMetric(ell: safeEll)

        // Generate per-element toughness field G_c^(e) and pre-assemble exact constant operators
        if safeSigmaG > 0.0 || hasPolyGB {
            var elemGc: [Double]
            if safeSigmaG > 0.0 {
                let (disGc, _, _, _) = Self.generateLogNormalGcField(
                    mesh: mesh,
                    gcMean: safeGc,
                    sigmaG: safeSigmaG,
                    corrLength: safeXi,
                    seed: gcDisorderSeed
                )
                elemGc = disGc
            } else {
                elemGc = [Double](repeating: safeGc, count: mesh.elements.count)
            }
            if hasPolyGB, let gbScales = polyAssign?.elemGBScale, gbScales.count == elemGc.count {
                let gcFloor = 1e-4 * safeGc
                for ei in 0..<elemGc.count {
                    elemGc[ei] = max(gcFloor, elemGc[ei] * gbScales[ei])
                }
            }
            let (gMin, gMax, dispGrid) = Self.buildGcDisplayGrid(mesh: mesh, elemGc: elemGc, gcMean: safeGc)
            self.gcElem = elemGc
            self.gcMin = gMin
            self.gcMax = gMax
            self.gcDisplayGrid = dispGrid

            var lAlphaVals = [Double](repeating: 0.0, count: mesh.patternAlpha.nnz)
            var mAlphaVals = [Double](repeating: 0.0, count: mesh.patternAlpha.nnz)
            var kcVals = [Double](repeating: 0.0, count: mesh.patternCoupled.nnz)
            var at1Force = [Double](repeating: 0.0, count: mesh.nNodes)

            let gradScale = (2.0 * safeEll) / compiledLaw.cw
            let locScale = 1.0 / (compiledLaw.cw * safeEll)

            for ei in 0..<mesh.elements.count {
                let elem = mesh.elements[ei]
                let gcE = elemGc[ei]
                let gradC = gradScale * gcE
                let locC = locScale * gcE
                let m = elem.activeCoupledDOFs.count
                let nds = elem.nodes

                for gp in elem.gaussPoints {
                    let wt = gp.weight
                    let nArr = (gp.n.0, gp.n.1, gp.n.2, gp.n.3)
                    let gxArr = (gp.dNdx.0, gp.dNdx.1, gp.dNdx.2, gp.dNdx.3)
                    let gyArr = (gp.dNdy.0, gp.dNdy.1, gp.dNdy.2, gp.dNdy.3)

                    // Reference nodal fracture scale int (G_c(X) / (c_w ell)) N_i dOmega / |Omega|
                    let wLocC = wt * locC
                    at1Force[nds.0] += wLocC * nArr.0
                    at1Force[nds.1] += wLocC * nArr.1
                    at1Force[nds.2] += wLocC * nArr.2
                    if nds.3 >= 0 { at1Force[nds.3] += wLocC * nArr.3 }

                    // Weighted L_alpha and M_alpha on patternAlpha
                    let nA = elem.activeAlphaCorners.count
                    var sIdxA = 0
                    for a in 0..<nA {
                        let ca = elem.activeAlphaCorners[a]
                        let na: Double, gxa: Double, gya: Double
                        switch ca {
                        case 0: na = nArr.0; gxa = gxArr.0; gya = gyArr.0
                        case 1: na = nArr.1; gxa = gxArr.1; gya = gyArr.1
                        case 2: na = nArr.2; gxa = gxArr.2; gya = gyArr.2
                        default: na = nArr.3; gxa = gxArr.3; gya = gyArr.3
                        }
                        for b in a..<nA {
                            let cb = elem.activeAlphaCorners[b]
                            let nb: Double, gxb: Double, gyb: Double
                            switch cb {
                            case 0: nb = nArr.0; gxb = gxArr.0; gyb = gyArr.0
                            case 1: nb = nArr.1; gxb = gxArr.1; gyb = gyArr.1
                            case 2: nb = nArr.2; gxb = gxArr.2; gyb = gyArr.2
                            default: nb = nArr.3; gxb = gxArr.3; gyb = gyArr.3
                            }
                            let pos = elem.scatterAlpha[sIdxA]
                            sIdxA += 1
                            lAlphaVals[pos] += wt * gcE * (gxa * gxb + gya * gyb)
                            mAlphaVals[pos] += wt * gcE * (na * nb)
                        }
                    }

                    // Coupled constant stiffness alpha-alpha block: gradient Laplacian ONLY;
                    // local dissipation w'(alpha), w''(alpha) is evaluated at Gauss points for general w(alpha).
                    var sIdxC = 0
                    for a in 0..<m {
                        let slotA = elem.activeCoupledSlots[a]
                        if slotA < 8 {
                            sIdxC += (m - a)
                            continue
                        }
                        let ca = slotA - 8
                        let gxa: Double, gya: Double
                        switch ca {
                        case 0: gxa = gxArr.0; gya = gyArr.0
                        case 1: gxa = gxArr.1; gya = gyArr.1
                        case 2: gxa = gxArr.2; gya = gyArr.2
                        default: gxa = gxArr.3; gya = gyArr.3
                        }
                        for b in a..<m {
                            let pos = elem.scatterCoupled[sIdxC]
                            sIdxC += 1
                            let slotB = elem.activeCoupledSlots[b]
                            if slotB < 8 { continue }
                            let cb = slotB - 8
                            let gxb: Double, gyb: Double
                            switch cb {
                            case 0: gxb = gxArr.0; gyb = gyArr.0
                            case 1: gxb = gxArr.1; gyb = gyArr.1
                            case 2: gxb = gxArr.2; gyb = gyArr.2
                            default: gxb = gxArr.3; gyb = gyArr.3
                            }
                            kcVals[pos] += wt * gradC * (gxa * gxb + gya * gyb)
                        }
                    }
                }
            }

            var kc = SparseSymmetricCSC(pattern: mesh.patternCoupled, values: kcVals)
            if self.kFound > 0.0 && self.substratePlasticity == .linearElastic {
                kc.addScaled(mesh.MuCoupled, scale: self.kFound)
            }
            self.kConstCoupled = kc
            self.lAlphaGcWeighted = SparseSymmetricCSC(pattern: mesh.patternAlpha, values: lAlphaVals)
            self.mAlphaGcWeighted = SparseSymmetricCSC(pattern: mesh.patternAlpha, values: mAlphaVals)
            self.at1LinearAlphaForce = at1Force
        } else {
            self.gcElem = [Double](repeating: safeGc, count: mesh.elements.count)
            self.gcMin = safeGc
            self.gcMax = safeGc
            self.gcDisplayGrid = nil
            self.lAlphaGcWeighted = nil
            self.mAlphaGcWeighted = nil

            let fracLocCoeff = safeGc / (compiledLaw.cw * safeEll)
            var at1Force = [Double](repeating: 0.0, count: mesh.nNodes)
            for nd in 0..<mesh.nNodes {
                at1Force[nd] = fracLocCoeff * mesh.nodalAreaWeights[nd]
            }
            self.at1LinearAlphaForce = at1Force

            // Constant coupled stiffness: (2 * Gc * ell / c_w) * L_alpha + kFound * M_u
            var kc = SparseSymmetricCSC(pattern: mesh.patternCoupled)
            kc.addScaled(mesh.LAlphaCoupled, scale: (2.0 * safeGc * safeEll) / compiledLaw.cw)
            if self.kFound > 0.0 && self.substratePlasticity == .linearElastic {
                kc.addScaled(mesh.MuCoupled, scale: self.kFound)
            }
            self.kConstCoupled = kc
        }

        if self.kFound > 0.0 && self.substratePlasticity == .linearElastic,
           let gpDu0 = mesh.elemGPInterfaceDeltaU0,
           gpDu0.count == mesh.totalGaussPoints {
            var fC = [Double](repeating: 0.0, count: mesh.nFree)
            var fU = [Double](repeating: 0.0, count: mesh.nFreeU)
            var qCoeff = 0.0
            let kF = self.kFound
            let gpPerElem = mesh.gpPerElement
            for ei in 0..<mesh.elements.count {
                let elem = mesh.elements[ei]
                let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
                let c1 = (mesh.u1DOF[n0], mesh.u1DOF[n1], mesh.u1DOF[n2], n3 >= 0 ? mesh.u1DOF[n3] : -1)
                let c2 = (mesh.u2DOF[n0], mesh.u2DOF[n1], mesh.u2DOF[n2], n3 >= 0 ? mesh.u2DOF[n3] : -1)
                let s1 = (mesh.u1SubDOF[n0], mesh.u1SubDOF[n1], mesh.u1SubDOF[n2], n3 >= 0 ? mesh.u1SubDOF[n3] : -1)
                let s2 = (mesh.u2SubDOF[n0], mesh.u2SubDOF[n1], mesh.u2SubDOF[n2], n3 >= 0 ? mesh.u2SubDOF[n3] : -1)
                let gpBase = ei * gpPerElem
                for gIdx in 0..<elem.gaussPoints.count {
                    let gp = elem.gaussPoints[gIdx]
                    let wt = gp.weight * kF
                    let du = gpDu0[gpBase + gIdx]
                    qCoeff += wt * (du.0 * du.0 + du.1 * du.1)
                    let t1 = wt * du.0
                    let t2 = wt * du.1
                    let nArr = (gp.n.0, gp.n.1, gp.n.2, gp.n.3)
                    if c1.0 >= 0 { fC[c1.0] += t1 * nArr.0 }
                    if c1.1 >= 0 { fC[c1.1] += t1 * nArr.1 }
                    if c1.2 >= 0 { fC[c1.2] += t1 * nArr.2 }
                    if c1.3 >= 0 { fC[c1.3] += t1 * nArr.3 }
                    if c2.0 >= 0 { fC[c2.0] += t2 * nArr.0 }
                    if c2.1 >= 0 { fC[c2.1] += t2 * nArr.1 }
                    if c2.2 >= 0 { fC[c2.2] += t2 * nArr.2 }
                    if c2.3 >= 0 { fC[c2.3] += t2 * nArr.3 }
                    if s1.0 >= 0 { fU[s1.0] += t1 * nArr.0 }
                    if s1.1 >= 0 { fU[s1.1] += t1 * nArr.1 }
                    if s1.2 >= 0 { fU[s1.2] += t1 * nArr.2 }
                    if s1.3 >= 0 { fU[s1.3] += t1 * nArr.3 }
                    if s2.0 >= 0 { fU[s2.0] += t2 * nArr.0 }
                    if s2.1 >= 0 { fU[s2.1] += t2 * nArr.1 }
                    if s2.2 >= 0 { fU[s2.2] += t2 * nArr.2 }
                    if s2.3 >= 0 { fU[s2.3] += t2 * nArr.3 }
                }
            }
            self.winklerShiftForceCoupled = fC
            self.winklerShiftForceSub = fU
            self.winklerShiftQuadCoeff = qCoeff
        } else {
            self.winklerShiftForceCoupled = []
            self.winklerShiftForceSub = []
            self.winklerShiftQuadCoeff = 0.0
        }

        if let sCfg = sanitizedPoly, polyActive, let pMicro = polyMicro, let pAssign = polyAssign {
            let gMats = pMicro.grains.map(\.material)
            let eGrains = pAssign.elemGrain
            var gcSum = 0.0
            var areaSum = 0.0
            var minMuE = compiledLaw.hasElasticThreshold ? Double.infinity : 0.0
            let threshPsi = compiledLaw.elasticThresholdPsi(gc: safeGc, ell: safeEll)
            for ei in 0..<mesh.elements.count {
                var eArea = 0.0
                for gp in mesh.elements[ei].gaussPoints { eArea += gp.weight }
                let gcE = self.gcElem[ei]
                gcSum += eArea * gcE
                areaSum += eArea
                if compiledLaw.hasElasticThreshold && threshPsi.isFinite {
                    let gMat = hasPolyContrast ? gMats[eGrains[ei]] : material
                    let psiUnit = gMat.evaluate(e11: self.e0_11, e22: self.e0_22, g12: self.e0_g12).psiPlus
                    if psiUnit > 1e-18 {
                        let ePsi = compiledLaw.elasticThresholdPsi(gc: gcE, ell: safeEll)
                        let cand = sqrt(ePsi / psiUnit)
                        if cand < minMuE { minMuE = cand }
                    }
                }
            }
            let meanGc = areaSum > 1e-18 ? (gcSum / areaSum) : safeGc
            self.polycrystalStorage = PolycrystalStorage(
                config: sCfg,
                microstructure: pMicro,
                assignment: pAssign,
                hasElasticContrast: hasPolyContrast,
                hasGBWeakening: hasPolyGB,
                voigtAverageMaterial: avgMat,
                effectiveGcMean: meanGc,
                minElementElasticThresholdMu: minMuE
            )
        } else {
            self.polycrystalStorage = nil
        }

        // Determine whether the damaged homogeneous state z_hom(mu) = (0, alpha_hom(mu)) is an exact equilibrium
        // (catches nonzero boundary traction on `.natural` edges under Poisson effect or Miehe split!).
        if mesh.hasCustomLifting || mesh.hasInterfaceDeltaU0 || notchKind != .none || !explicitPinnedDamageNodes.isEmpty || safeSigmaG > 0.0 || polyActive {
            self.hasTrivialBranch = false
        } else if mesh.bcX != .natural && mesh.bcY != .natural {
            self.hasTrivialBranch = true
        } else {
            var isExact = true
            let rawThresh = Self.elasticThresholdMu(
                material: material, damageLaw: compiledLaw, gc: safeGc, ell: safeEll,
                e0: (self.e0_11, self.e0_22, self.e0_g12)
            )
            let p0 = (rawThresh.isFinite && rawThresh > 0.0) ? max(0.2, rawThresh * 1.5) : 0.5
            let probes = [p0, 1.0, 2.0]
            for muProbe in probes {
                let aHom = Self.homogeneousAlpha(
                    mu: muProbe, material: material, damageLaw: compiledLaw, gc: safeGc, ell: safeEll,
                    e0: (self.e0_11, self.e0_22, self.e0_g12)
                )
                let ev = material.evaluate(e11: muProbe * self.e0_11, e22: muProbe * self.e0_22, g12: muProbe * self.e0_g12)
                let gVal = compiledLaw.evalG(aHom).v + safeKRes
                let s11 = gVal * ev.sigPlus.0 + ev.sigMinus.0
                let s22 = gVal * ev.sigPlus.1 + ev.sigMinus.1
                let s12 = gVal * ev.sigPlus.2 + ev.sigMinus.2
                if mesh.bcX == .natural && (abs(s11) > 1e-11 || abs(s12) > 1e-11) {
                    isExact = false; break
                }
                if mesh.bcY == .natural && (abs(s22) > 1e-11 || abs(s12) > 1e-11) {
                    isExact = false; break
                }
            }
            self.hasTrivialBranch = isExact
        }
    }

    // MARK: - Analytical Homogeneous Branch & Elastic Threshold

    /// Exact elastic nucleation threshold `mu_e` where `psi+(mu_e * E0) = psi+_thresh(g, w)`
    /// (returns `0.0` when immediate softening occurs from `0+`; uses the minimum grain/element threshold when polycrystal or heterogeneous `G_c` is active).
    public var elasticThresholdMu: Double {
        guard damageLaw.hasElasticThreshold else { return 0.0 }
        if mesh.hasCustomLifting { return 0.0 }
        if let st = polycrystalStorage {
            return st.minElementElasticThresholdMu
        }
        return Self.elasticThresholdMu(
            material: material,
            damageLaw: damageLaw,
            gc: hasHeterogeneousGc ? gcMin : gc,
            ell: ell,
            e0: (e0_11, e0_22, e0_g12)
        )
    }

    private static func elasticThresholdMu(
        material: ElasticMaterial2D,
        damageLaw: CompiledDamageLaw,
        gc: Double,
        ell: Double,
        e0: (Double, Double, Double)
    ) -> Double {
        guard damageLaw.hasElasticThreshold else { return 0.0 }
        let threshPsi = damageLaw.elasticThresholdPsi(gc: gc, ell: ell)
        guard threshPsi.isFinite && threshPsi > 0.0 else { return .infinity }
        let psiUnit = material.evaluate(e11: e0.0, e22: e0.1, g12: e0.2).psiPlus
        guard psiUnit > 1e-18 else { return .infinity }
        return sqrt(threshPsi / psiUnit)
    }

    /// Exact homogeneous equilibrium damage `alpha_hom(mu) in [0, 1)` for affine strain `mu * E0`
    /// (evaluated at `voigtAverageMaterial` and area-weighted mean `G_c` when polycrystal is active).
    public func homogeneousAlpha(mu: Double) -> Double {
        let refMat = hasPolycrystalElasticContrast ? voigtAverageMaterial : material
        let refGc = polycrystalStorage?.effectiveGcMean ?? gc
        return Self.homogeneousAlpha(
            mu: mu, material: refMat, damageLaw: damageLaw, gc: refGc, ell: ell, e0: (e0_11, e0_22, e0_g12)
        )
    }

    private static func homogeneousAlpha(
        mu: Double,
        material: ElasticMaterial2D,
        damageLaw: CompiledDamageLaw,
        gc: Double,
        ell: Double,
        e0: (Double, Double, Double)
    ) -> Double {
        let ev = material.evaluate(e11: mu * e0.0, e22: mu * e0.1, g12: mu * e0.2)
        return damageLaw.homogeneousAlpha(psiPlus: ev.psiPlus, gc: gc, ell: ell).alpha
    }

    /// Exact homogeneous / Voigt-reference energy density `E_hom(mu)` of `(w = 0, alpha = alpha_hom(mu))`.
    public func homogeneousEnergy(mu: Double) -> Double {
        let refMat = hasPolycrystalElasticContrast ? voigtAverageMaterial : material
        let refGc = polycrystalStorage?.effectiveGcMean ?? gc
        let a = homogeneousAlpha(mu: mu)
        let ev = refMat.evaluate(e11: mu * e0_11, e22: mu * e0_22, g12: mu * e0_g12)
        let gVal = damageLaw.evalG(a).v + kRes
        let wAlpha = damageLaw.evalW(a).v
        return gVal * ev.psiPlus + ev.psiMinus + (refGc / (damageLaw.cw * ell)) * wAlpha
    }

    /// Exact homogeneous DOF state `z_hom(mu) = (w = 0, alpha = alpha_hom(mu))`.
    public func homogeneousState(mu: Double) -> [Double] {
        var z = [Double](repeating: 0.0, count: mesh.nFree)
        guard hasTrivialBranch || !mesh.hasCustomLifting else { return z }
        let aHom = homogeneousAlpha(mu: mu)
        if aHom != 0.0 {
            for da in mesh.alphaNodeToCoupled {
                z[da] = aHom
            }
        }
        return z
    }

    /// Generate a deterministic, mesh-independent, periodic-safe spatially correlated log-normal
    /// fracture toughness field `G_c^(e) = G_{c,0} * exp(sigma_G * eta(X_e) - 0.5 * sigma_G^2)`
    /// with physical Gaussian correlation length `corrLength` (`xi`) on `[0, Lx] x [0, Ly]`.
    private static func generateLogNormalGcField(
        mesh: QuadMesh2D,
        gcMean: Double,
        sigmaG: Double,
        corrLength: Double,
        seed: UInt64
    ) -> (elemGc: [Double], gcMin: Double, gcMax: Double, displayGrid: [Double]) {
        let nElems = mesh.elements.count
        guard nElems > 0 else { return ([], gcMean, gcMean, []) }

        var rngState: UInt64 = seed ^ 0x9E37_79B9_7F4A_7C15
        func nextU64() -> UInt64 {
            rngState &+= 0x9E37_79B9_7F4A_7C15
            var z = rngState
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        func nextUniform01() -> Double {
            let u = Double(nextU64() >> 11) * (1.0 / 9007199254740992.0) // [0, 1)
            return max(1e-15, min(1.0 - 1e-15, u))
        }
        func nextGaussian() -> Double {
            let u1 = nextUniform01()
            let u2 = nextUniform01()
            return sqrt(-2.0 * log(u1)) * cos(2.0 * .pi * u2)
        }

        let lx = mesh.lx
        let ly = mesh.ly
        let xi = max(1e-4, corrLength)
        let twoPiOverLx = (2.0 * .pi) / max(1e-12, lx)
        let twoPiOverLy = (2.0 * .pi) / max(1e-12, ly)

        // Exact spectral representation on the reciprocal lattice of [0, Lx] x [0, Ly]:
        //   E[eta(X) eta(X + r)] = exp(-|r|^2 / (2 xi^2))
        // When the full cutoff disk |k| <= 4/xi has <= 128 half-plane modes, enumerate deterministically;
        // otherwise draw 128 exact importance-sampled wavevectors from N(0, xi^(-2) I_2) snapped to the
        // reciprocal lattice so the correlation length xi stays exact for any domain ratio L / xi.
        let kMax = 4.0 / xi
        let rawNx = ceil(kMax / twoPiOverLx)
        let rawNy = ceil(kMax / twoPiOverLy)
        let useFullLattice: Bool
        let nxMax: Int
        let nyMax: Int
        if rawNx <= 16.0 && rawNy <= 16.0 {
            nxMax = Int(rawNx)
            nyMax = Int(rawNy)
            let estModes = (nxMax + 1) * (2 * nyMax + 1) / 2
            useFullLattice = (estModes <= 128)
        } else {
            nxMax = 0
            nyMax = 0
            useFullLattice = false
        }

        var modeKx: [Double] = []
        var modeKy: [Double] = []
        var modeAmp: [Double] = []
        var modePhase: [Double] = []

        if useFullLattice {
            struct LatticeMode {
                let kx: Double
                let ky: Double
                let k2: Double
                let weight: Double
            }
            var modes: [LatticeMode] = []
            for ix in 0...nxMax {
                let iyStart = (ix == 0) ? 1 : -nyMax
                for iy in iyStart...nyMax {
                    let kx = Double(ix) * twoPiOverLx
                    let ky = Double(iy) * twoPiOverLy
                    let k2 = kx * kx + ky * ky
                    if k2 <= kMax * kMax {
                        let w = exp(-0.25 * xi * xi * k2)
                        modes.append(LatticeMode(kx: kx, ky: ky, k2: k2, weight: w))
                    }
                }
            }
            if modes.isEmpty {
                modes.append(LatticeMode(kx: twoPiOverLx, ky: 0.0, k2: twoPiOverLx * twoPiOverLx, weight: 1.0))
                modes.append(LatticeMode(kx: 0.0, ky: twoPiOverLy, k2: twoPiOverLy * twoPiOverLy, weight: 1.0))
            }
            modeKx.reserveCapacity(modes.count)
            modeKy.reserveCapacity(modes.count)
            modeAmp.reserveCapacity(modes.count)
            modePhase.reserveCapacity(modes.count)
            for m in modes {
                let a = nextGaussian()
                let b = nextGaussian()
                let amp = m.weight * hypot(a, b)
                let phi = atan2(-b, a)
                modeKx.append(m.kx)
                modeKy.append(m.ky)
                modeAmp.append(amp)
                modePhase.append(phi)
            }
        } else {
            let nModes = 128
            let invXi = 1.0 / xi
            let amp = sqrt(2.0 / Double(nModes))
            modeKx.reserveCapacity(nModes)
            modeKy.reserveCapacity(nModes)
            modeAmp.reserveCapacity(nModes)
            modePhase.reserveCapacity(nModes)
            for _ in 0..<nModes {
                var ix = Int((nextGaussian() * invXi / twoPiOverLx).rounded())
                var iy = Int((nextGaussian() * invXi / twoPiOverLy).rounded())
                if ix == 0 && iy == 0 {
                    ix = (nextU64() & 1 == 0) ? 1 : 0
                    iy = (ix == 0) ? 1 : 0
                }
                modeKx.append(Double(ix) * twoPiOverLx)
                modeKy.append(Double(iy) * twoPiOverLy)
                modeAmp.append(amp)
                modePhase.append(2.0 * .pi * nextUniform01())
            }
        }

        let mKx = modeKx
        let mKy = modeKy
        let mAmp = modeAmp
        let mPhase = modePhase
        let mCount = mKx.count
        let elems = mesh.elements
        let nodeX = mesh.nodeX
        let nodeY = mesh.nodeY
        let perX = (mesh.bcX == .periodic)
        let perY = (mesh.bcY == .periodic)
        let hx = mesh.hx
        let hy = mesh.hy

        // Evaluate eta(X_e) at periodic-unwrapped physical centroids X_e (parallelized on large meshes)
        var eta = [Double](repeating: 0.0, count: nElems)
        var elemArea = [Double](repeating: 0.0, count: nElems)

        let evalRange: @Sendable (Int, Int, UnsafeMutablePointer<Double>, UnsafeMutablePointer<Double>) -> Void = { s, e, etaPtr, areaPtr in
            for ei in s..<e {
                let elem = elems[ei]
                let refX = mesh.isStructured ? (Double(elem.ex) * hx) : mesh.xMin
                let refY = mesh.isStructured ? (Double(elem.ey) * hy) : mesh.yMin
                let nds = elem.nodes
                func unwrapX(_ x: Double) -> Double {
                    perX ? (refX + (x - refX) - lx * ((x - refX) / lx).rounded()) : x
                }
                func unwrapY(_ y: Double) -> Double {
                    perY ? (refY + (y - refY) - ly * ((y - refY) / ly).rounded()) : y
                }
                let cx: Double
                let cy: Double
                if let ec = mesh.elemPhysicalCoords, ei < ec.count {
                    let c = ec[ei]
                    var rawX = (c.0.0 + c.1.0 + c.2.0) / 3.0
                    var rawY = (c.0.1 + c.1.1 + c.2.1) / 3.0
                    if perX {
                        rawX = mesh.xMin + (rawX - mesh.xMin).truncatingRemainder(dividingBy: lx)
                        if rawX < mesh.xMin { rawX += lx }
                    }
                    if perY {
                        rawY = mesh.yMin + (rawY - mesh.yMin).truncatingRemainder(dividingBy: ly)
                        if rawY < mesh.yMin { rawY += ly }
                    }
                    cx = rawX
                    cy = rawY
                } else if nds.3 >= 0 {
                    cx = 0.25 * (unwrapX(nodeX[nds.0]) + unwrapX(nodeX[nds.1]) + unwrapX(nodeX[nds.2]) + unwrapX(nodeX[nds.3]))
                    cy = 0.25 * (unwrapY(nodeY[nds.0]) + unwrapY(nodeY[nds.1]) + unwrapY(nodeY[nds.2]) + unwrapY(nodeY[nds.3]))
                } else {
                    cx = (unwrapX(nodeX[nds.0]) + unwrapX(nodeX[nds.1]) + unwrapX(nodeX[nds.2])) / 3.0
                    cy = (unwrapY(nodeY[nds.0]) + unwrapY(nodeY[nds.1]) + unwrapY(nodeY[nds.2])) / 3.0
                }

                var val = 0.0
                for k in 0..<mCount {
                    val += mAmp[k] * cos(mKx[k] * cx + mKy[k] * cy + mPhase[k])
                }
                etaPtr[ei] = val
                var wtSum = 0.0
                for gp in elem.gaussPoints { wtSum += gp.weight }
                areaPtr[ei] = wtSum
            }
        }

        eta.withUnsafeMutableBufferPointer { etaBuf in
            elemArea.withUnsafeMutableBufferPointer { areaBuf in
                nonisolated(unsafe) let ep = etaBuf.baseAddress!
                nonisolated(unsafe) let ap = areaBuf.baseAddress!
                if nElems >= 2048 {
                    let nChunks = min(max(2, ProcessInfo.processInfo.activeProcessorCount), max(2, nElems / 512))
                    let chunk = (nElems + nChunks - 1) / nChunks
                    DispatchQueue.concurrentPerform(iterations: nChunks) { c in
                        let s = c * chunk
                        let e = min(nElems, s + chunk)
                        if s < e { evalRange(s, e, ep, ap) }
                    }
                } else {
                    evalRange(0, nElems, ep, ap)
                }
            }
        }

        // Normalize eta to exact area-weighted zero mean and unit variance
        var wTot = 0.0
        var meanEta = 0.0
        for ei in 0..<nElems {
            let w = elemArea[ei]
            wTot += w
            meanEta += w * eta[ei]
        }
        meanEta /= max(1e-15, wTot)
        var varEta = 0.0
        for ei in 0..<nElems {
            let d = eta[ei] - meanEta
            varEta += elemArea[ei] * d * d
        }
        let stdEta = sqrt(max(1e-18, varEta / max(1e-15, wTot)))

        let gcLo = 0.05 * gcMean
        let gcHi = 20.0 * gcMean
        let shift = -0.5 * sigmaG * sigmaG
        var elemGc = [Double](repeating: gcMean, count: nElems)
        for ei in 0..<nElems {
            let z = (eta[ei] - meanEta) / stdEta
            elemGc[ei] = min(gcHi, max(gcLo, gcMean * exp(sigmaG * z + shift)))
        }

        let (gMin, gMax, displayGrid) = buildGcDisplayGrid(mesh: mesh, elemGc: elemGc, gcMean: gcMean)
        return (elemGc, gMin, gMax, displayGrid)
    }

    private static func buildGcDisplayGrid(
        mesh: QuadMesh2D,
        elemGc: [Double],
        gcMean: Double
    ) -> (gcMin: Double, gcMax: Double, displayGrid: [Double]) {
        let elems = mesh.elements
        let nElems = elems.count
        var gMin = Double.infinity
        var gMax = -Double.infinity
        for gVal in elemGc {
            if gVal < gMin { gMin = gVal }
            if gVal > gMax { gMax = gVal }
        }
        if !gMin.isFinite || !gMax.isFinite {
            gMin = gcMean
            gMax = gcMean
        }

        let perX = (mesh.bcX == .periodic)
        let perY = (mesh.bcY == .periodic)
        var nodeSum = [Double](repeating: 0.0, count: mesh.nNodes)
        var nodeCnt = [Double](repeating: 0.0, count: mesh.nNodes)
        for ei in 0..<nElems {
            let nds = elems[ei].nodes
            let gVal = elemGc[ei]
            nodeSum[nds.0] += gVal; nodeCnt[nds.0] += 1.0
            nodeSum[nds.1] += gVal; nodeCnt[nds.1] += 1.0
            nodeSum[nds.2] += gVal; nodeCnt[nds.2] += 1.0
            if nds.3 >= 0 { nodeSum[nds.3] += gVal; nodeCnt[nds.3] += 1.0 }
        }
        guard mesh.isStructured else {
            var out = [Double](repeating: gcMean, count: mesh.nNodes)
            for nd in 0..<mesh.nNodes {
                out[nd] = nodeSum[nd] / max(1.0, nodeCnt[nd])
            }
            return (gMin, gMax, mesh.mapNodalToDisplay(out))
        }
        let gnx = mesh.nx + 1
        let gny = mesh.ny + 1
        var displayGrid = [Double](repeating: gcMean, count: gnx * gny)
        for iy in 0..<gny {
            let uy = perY ? (iy % mesh.nNodeY) : iy
            let row = iy * gnx
            for ix in 0..<gnx {
                let ux = perX ? (ix % mesh.nNodeX) : ix
                let nd = ux * mesh.nNodeY + uy
                displayGrid[row + ix] = nodeSum[nd] / max(1.0, nodeCnt[nd])
            }
        }
        return (gMin, gMax, displayGrid)
    }

    /// Build initial nodal damage lower bound (all zeros if `.none`, `1.0` along notch slits or inside random pinholes).
    public func initialNotchAlphaLowerBound() -> [Double] {
        var aMin = [Double](repeating: 0.0, count: mesh.nNodes)
        switch notchKind {
        case .none:
            break
        case .edgeNotch:
            let yMid = mesh.yMin + 0.5 * mesh.ly
            let xEnd = mesh.xMin + 0.25 * mesh.lx
            let halfBand = max(0.55 * mesh.hChar, 0.25 * ell)
            for nd in 0..<mesh.nNodes {
                if mesh.nodeX[nd] <= xEnd + 1e-12 && abs(mesh.nodeY[nd] - yMid) <= halfBand {
                    aMin[nd] = 1.0
                }
            }
        case .centerNotch:
            let yMid = mesh.yMin + 0.5 * mesh.ly
            let xLo = mesh.xMin + 0.40 * mesh.lx
            let xHi = mesh.xMin + 0.60 * mesh.lx
            let halfBand = max(0.55 * mesh.hChar, 0.25 * ell)
            for nd in 0..<mesh.nNodes {
                if mesh.nodeX[nd] >= xLo - 1e-12 && mesh.nodeX[nd] <= xHi + 1e-12 && abs(mesh.nodeY[nd] - yMid) <= halfBand {
                    aMin[nd] = 1.0
                }
            }
        case .randomPinholes:
            var rngState: UInt64 = pinholeSeed ^ 0x51A7_1234_9E37_79B9
            func nextUniform01() -> Double {
                rngState &+= 0x9E37_79B9_7F4A_7C15
                var z = rngState
                z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
                z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
                z ^= (z >> 31)
                return Double(z >> 11) * (1.0 / 9007199254740992.0)
            }
            let perX = (mesh.bcX == .periodic)
            let perY = (mesh.bcY == .periodic)
            let lx = mesh.lx
            let ly = mesh.ly
            let effRadius = max(pinholeRadius, 0.55 * min(mesh.hx, mesh.hy))
            let r2 = effRadius * effRadius
            let marginX = perX ? 0.0 : min(0.25 * lx, 1.5 * effRadius)
            let marginY = perY ? 0.0 : min(0.25 * ly, 1.5 * effRadius)
            let spanX = max(1e-12, lx - 2.0 * marginX)
            let spanY = max(1e-12, ly - 2.0 * marginY)
            let minSep2 = (2.5 * effRadius) * (2.5 * effRadius)

            func distSq(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
                var dx = x1 - x2
                var dy = y1 - y2
                if perX { dx -= lx * (dx / lx).rounded() }
                if perY { dy -= ly * (dy / ly).rounded() }
                return dx * dx + dy * dy
            }

            var centers: [(Double, Double)] = []
            centers.reserveCapacity(pinholeCount)
            for _ in 0..<pinholeCount {
                var bestCand = (mesh.xMin + marginX + spanX * nextUniform01(), mesh.yMin + marginY + spanY * nextUniform01())
                var bestMinD2 = -1.0
                for attempt in 0..<24 {
                    let cand = (attempt == 0)
                        ? bestCand
                        : (mesh.xMin + marginX + spanX * nextUniform01(), mesh.yMin + marginY + spanY * nextUniform01())
                    var minD2 = Double.infinity
                    for c in centers {
                        let d2 = distSq(cand.0, cand.1, c.0, c.1)
                        if d2 < minD2 { minD2 = d2 }
                    }
                    if minD2 >= minSep2 {
                        bestCand = cand
                        break
                    }
                    if minD2 > bestMinD2 {
                        bestMinD2 = minD2
                        bestCand = cand
                    }
                }
                centers.append(bestCand)
            }

            let nNodes = mesh.nNodes
            for (cx, cy) in centers {
                var nearestNd = 0
                var nearestD2 = Double.infinity
                var markedAny = false
                for nd in 0..<nNodes {
                    let d2 = distSq(mesh.nodeX[nd], mesh.nodeY[nd], cx, cy)
                    if d2 < nearestD2 {
                        nearestD2 = d2
                        nearestNd = nd
                    }
                    if d2 <= r2 {
                        aMin[nd] = 1.0
                        markedAny = true
                    }
                }
                if !markedAny {
                    aMin[nearestNd] = 1.0
                }
            }
        }
        if !explicitPinnedDamageNodes.isEmpty {
            for nd in explicitPinnedDamageNodes where nd >= 0 && nd < mesh.nNodes {
                aMin[nd] = 1.0
            }
        }
        return aMin
    }

    // MARK: - VariationalModel Geometry & Symmetry Hooks

    public func dotS(_ a: [Double], _ b: [Double]) -> Double {
        metricS.bilinear(a, b)
    }

    public func normS(_ a: [Double]) -> Double {
        sqrt(max(0.0, metricS.bilinear(a, a)))
    }

    public func canonicalizeEigenvectorSign(_ v: inout [Double]) {
        mesh.canonicalizeSign(&v)
    }

    public func modeNumberEstimate(_ v: [Double]) -> Int {
        mesh.modeNumberEstimate(v)
    }

    public func translationModes(of wFree: [Double]) -> [[Double]] {
        mesh.translationModes(of: wFree)
    }

    public func reflect(_ wFree: [Double]) -> [Double]? {
        guard explicitPinnedDamageNodes.isEmpty && notchKind != .edgeNotch && notchKind != .randomPinholes && !hasHeterogeneousGc && !hasPolycrystal else { return nil }
        return mesh.reflect(wFree)
    }

    /// Equivariant decomposition of a degenerate critical kernel on a Doubly-Periodic torus T²:
    /// - For a D₄ 4-spot axial degeneracy (`{(k,0), (0,k)}`), extracts element-centered cosine
    ///   `stripe 0°` (`cos(q_c (x - c_x))`) and `square 45°` (`cos(q_c (x - c_x)) + cos(q_c (y - c_y))`)
    ///   with `c_x = (floor(nx/2) + 0.5) * hx` so even Q1 meshes avoid Peierls–Nabarro node-centered saddles.
    /// - For a 45°-rotated 4-spot degeneracy (`{(k,k), (k,-k)}`), extracts `stripe +45°` and `square 0°/90°`.
    /// - For a 2-spot axial degeneracy (e.g. uniaxial loading on T²), centers the cosine phase on an element center.
    public func decomposeDegenerateKernel(_ kernelVectors: [[Double]]) -> [(tag: String, vector: [Double], pinDOFs: [Int])]? {
        guard mesh.isStructured && mesh.bcX == .periodic && mesh.bcY == .periodic && !mesh.hasPerturbedVertices && !hasHeterogeneousGc && !hasPolycrystal && !hasNotch, kernelVectors.count >= 2 else {
            return nil
        }
        let nNodes = mesh.nNodes
        let nFree = mesh.nFree
        let nx = mesh.nx
        let ny = mesh.ny
        let aMap = mesh.alphaNodeToCoupled

        func dotAlpha(_ a: [Double], _ b: [Double]) -> Double {
            var s = 0.0
            for nd in 0..<nNodes {
                let d = aMap[nd]
                s += a[d] * b[d]
            }
            return s
        }

        // Orthonormalize kernel basis in the alpha-L2 inner product (keeps exact coupled (w, alpha) in ker K)
        var basis: [[Double]] = []
        for raw in kernelVectors {
            guard raw.count == nFree else { continue }
            var v = raw
            for b in basis {
                let c = dotAlpha(v, b)
                for i in 0..<nFree { v[i] -= c * b[i] }
            }
            let nrm = sqrt(max(0.0, dotAlpha(v, v)))
            if nrm > 1e-8 {
                let inv = 1.0 / nrm
                for i in 0..<nFree { v[i] *= inv }
                basis.append(v)
            }
        }
        guard basis.count >= 2 else { return nil }

        // Project a nodal target damage pattern phi[0..<nNodes] onto span(basis), returning (coupled vector, alpha-overlap fraction)
        func projectPattern(_ phi: [Double]) -> (vec: [Double], overlap: Double)? {
            var phiSq = 0.0
            for nd in 0..<nNodes { phiSq += phi[nd] * phi[nd] }
            guard phiSq > 1e-18 else { return nil }

            var out = [Double](repeating: 0.0, count: nFree)
            var projSq = 0.0
            for b in basis {
                var c = 0.0
                for nd in 0..<nNodes { c += phi[nd] * b[aMap[nd]] }
                projSq += c * c
                for i in 0..<nFree { out[i] += c * b[i] }
            }
            let overlap = sqrt(max(0.0, projSq / phiSq))
            guard overlap > 0.30 else { return nil }

            // Orient positive peak to match the target pattern phi (handles both node- and element-centered peaks)
            var align = 0.0
            for nd in 0..<nNodes { align += out[aMap[nd]] * phi[nd] }
            if align < 0.0 {
                for i in 0..<nFree { out[i] = -out[i] }
            }
            let sNorm = normS(out)
            guard sNorm > 1e-12 else { return nil }
            let invS = 1.0 / sNorm
            for i in 0..<nFree { out[i] *= invS }
            return (out, overlap)
        }

        // Exact symmetry-verified Goldstone pin DOFs at origin node (0, 0) when w(0,0) = 0 on the even-cosine subspace
        func symmetryPins(for vec: [Double], needX: Bool, needY: Bool) -> [Int] {
            var maxW = 0.0
            for nd in 0..<nNodes {
                let d1 = mesh.u1DOF[nd]
                let d2 = mesh.u2DOF[nd]
                if d1 >= 0 { maxW = max(maxW, abs(vec[d1])) }
                if d2 >= 0 { maxW = max(maxW, abs(vec[d2])) }
            }
            let tol = max(1e-10, 1e-6 * maxW)
            var pins: [Int] = []
            if needX, mesh.u1DOF[0] >= 0, abs(vec[mesh.u1DOF[0]]) <= tol {
                pins.append(mesh.u1DOF[0])
            }
            if needY, mesh.u2DOF[0] >= 0, abs(vec[mesh.u2DOF[0]]) <= tol {
                pins.append(mesh.u2DOF[0])
            }
            return pins
        }

        // Scan discrete torus Fourier power P(kx, ky) = sum_b |DFT(b_alpha)[kx, ky]|^2 for axial & diagonal modes
        let maxKx = max(1, nx / 2)
        let maxKy = max(1, ny / 2)
        let twoPi = 2.0 * Double.pi
        let halfLx = 0.5 * mesh.lx
        let halfLy = 0.5 * mesh.ly
        let hx = mesh.lx / Double(nx)
        let hy = mesh.ly / Double(ny)
        let elemCenterX = (Double(nx / 2) + 0.5) * hx
        let elemCenterY = (Double(ny / 2) + 0.5) * hy

        func modePower(kx: Int, ky: Int) -> Double {
            var p = 0.0
            let qx = twoPi * Double(kx) / mesh.lx
            let qy = twoPi * Double(ky) / mesh.ly
            for b in basis {
                var re = 0.0, im = 0.0
                for nd in 0..<nNodes {
                    let ang = qx * mesh.nodeX[nd] + qy * mesh.nodeY[nd]
                    let av = b[aMap[nd]]
                    re += av * cos(ang)
                    im += av * sin(ang)
                }
                p += re * re + im * im
            }
            return p
        }

        var bestAxialK = 1
        var bestAxialScore = -1.0
        var bestAxialPx = 0.0
        var bestAxialPy = 0.0
        let kMaxAxial = min(maxKx, maxKy)
        for k in 1...max(1, kMaxAxial) {
            let px = (k <= maxKx) ? modePower(kx: k, ky: 0) : 0.0
            let py = (k <= maxKy) ? modePower(kx: 0, ky: k) : 0.0
            let score = px + py
            if score > bestAxialScore {
                bestAxialScore = score
                bestAxialK = k
                bestAxialPx = px
                bestAxialPy = py
            }
        }
        // Also check rectangular domains where maxKx != maxKy
        if maxKx > kMaxAxial {
            for k in (kMaxAxial + 1)...maxKx {
                let px = modePower(kx: k, ky: 0)
                if px > bestAxialScore {
                    bestAxialScore = px; bestAxialK = k; bestAxialPx = px; bestAxialPy = 0.0
                }
            }
        }
        if maxKy > kMaxAxial {
            for k in (kMaxAxial + 1)...maxKy {
                let py = modePower(kx: 0, ky: k)
                if py > bestAxialScore {
                    bestAxialScore = py; bestAxialK = k; bestAxialPx = 0.0; bestAxialPy = py
                }
            }
        }

        // Check diagonal +/-45 deg modes (e.g., cubic crystal rotated by phi = 45 deg)
        var bestDiagK = 1
        var bestDiagScore = -1.0
        var bestDiagPPlus = 0.0
        var bestDiagPMinus = 0.0
        for k in 1...max(1, kMaxAxial) {
            let pp = modePower(kx: k, ky: k)
            let pm = modePower(kx: k, ky: -k)
            let score = pp + pm
            if score > bestDiagScore {
                bestDiagScore = score
                bestDiagK = k
                bestDiagPPlus = pp
                bestDiagPMinus = pm
            }
        }

        // Case 1: Axial D4 4-spot degeneracy (both (k,0) and (0,k) active in kernel)
        if bestAxialScore >= bestDiagScore && bestAxialPx > 0.20 * bestAxialScore && bestAxialPy > 0.20 * bestAxialScore {
            let qx = twoPi * Double(bestAxialK) / mesh.lx
            let qy = twoPi * Double(bestAxialK) / mesh.ly
            let cx = (2 * bestAxialK < nx) ? elemCenterX : halfLx
            let cy = (2 * bestAxialK < ny) ? elemCenterY : halfLy
            var phiX = [Double](repeating: 0.0, count: nNodes)
            var phiY = [Double](repeating: 0.0, count: nNodes)
            for nd in 0..<nNodes {
                phiX[nd] = cos(qx * (mesh.nodeX[nd] - cx))
                phiY[nd] = cos(qy * (mesh.nodeY[nd] - cy))
            }
            if let px = projectPattern(phiX), let py = projectPattern(phiY) {
                var vSq = zip(px.vec, py.vec).map(+)
                let sqNorm = normS(vSq)
                if sqNorm > 1e-12 {
                    let inv = 1.0 / sqNorm
                    for i in 0..<nFree { vSq[i] *= inv }
                    let pinsStripe = symmetryPins(for: px.vec, needX: true, needY: true)
                    let pinsSquare = symmetryPins(for: vSq, needX: true, needY: true)
                    return [
                        ("stripe 0°", px.vec, pinsStripe),
                        ("square 45°", vSq, pinsSquare)
                    ]
                }
            }
        }

        // Case 2: Rotated diagonal 4-spot degeneracy (both (k,k) and (k,-k) active in kernel)
        if bestDiagScore > bestAxialScore && bestDiagPPlus > 0.20 * bestDiagScore && bestDiagPMinus > 0.20 * bestDiagScore {
            let qx = twoPi * Double(bestDiagK) / mesh.lx
            let qy = twoPi * Double(bestDiagK) / mesh.ly
            var phiP = [Double](repeating: 0.0, count: nNodes)
            var phiM = [Double](repeating: 0.0, count: nNodes)
            for nd in 0..<nNodes {
                let dx = mesh.nodeX[nd] - halfLx
                let dy = mesh.nodeY[nd] - halfLy
                phiP[nd] = cos(qx * dx + qy * dy)
                phiM[nd] = cos(qx * dx - qy * dy)
            }
            if let pp = projectPattern(phiP), let pm = projectPattern(phiM) {
                var vSq = zip(pp.vec, pm.vec).map(+)
                let sqNorm = normS(vSq)
                if sqNorm > 1e-12 {
                    let inv = 1.0 / sqNorm
                    for i in 0..<nFree { vSq[i] *= inv }
                    let pinsStripe = symmetryPins(for: pp.vec, needX: true, needY: true)
                    let pinsSquare = symmetryPins(for: vSq, needX: true, needY: true)
                    return [
                        ("stripe +45°", pp.vec, pinsStripe),
                        ("square 0°/90°", vSq, pinsSquare)
                    ]
                }
            }
        }

        // Case 3: Single axial pair (2-spot degeneracy, e.g. uniaxial loading on T²)
        if bestAxialScore > 0.0 {
            let isX = bestAxialPx >= bestAxialPy
            var phi = [Double](repeating: 0.0, count: nNodes)
            if isX {
                let qx = twoPi * Double(bestAxialK) / mesh.lx
                let cx = (2 * bestAxialK < nx) ? elemCenterX : halfLx
                for nd in 0..<nNodes { phi[nd] = cos(qx * (mesh.nodeX[nd] - cx)) }
            } else {
                let qy = twoPi * Double(bestAxialK) / mesh.ly
                let cy = (2 * bestAxialK < ny) ? elemCenterY : halfLy
                for nd in 0..<nNodes { phi[nd] = cos(qy * (mesh.nodeY[nd] - cy)) }
            }
            if let proj = projectPattern(phi) {
                let pins = symmetryPins(for: proj.vec, needX: isX, needY: !isX)
                return [(isX ? "stripe 0°" : "stripe 90°", proj.vec, pins)]
            }
        }

        return nil
    }

    // MARK: - Elastoplastic / Yielding Winkler Substrate Constitutive Kernel

    /// Exact incremental variational J₂ slip return mapping at a single Gauss point.
    /// Includes cumulative dissipation `tau_y * p_new` so total energy is continuous across load-step commits.
    /// For `.huberNonlinear`, pass `(wp1 = 0, wp2 = 0, pOld = 0)`.
    @inline(__always)
    public static func evalSubstratePoint(
        w1: Double,
        w2: Double,
        wp1: Double,
        wp2: Double,
        pOld: Double,
        kFound: Double,
        tauY: Double,
        hardH: Double,
        preconditionerFloor: Bool = false
    ) -> (energy: Double, t1: Double, t2: Double, d11: Double, d12: Double, d22: Double, wp1New: Double, wp2New: Double, pNew: Double) {
        let we1 = w1 - wp1
        let we2 = w2 - wp2
        let r = hypot(we1, we2)
        let qTr = kFound * r
        let yieldCur = tauY + hardH * pOld
        let fTr = qTr - yieldCur

        if fTr <= 0.0 || r <= 1e-18 {
            let e = 0.5 * kFound * (we1 * we1 + we2 * we2) + 0.5 * hardH * pOld * pOld + tauY * pOld
            return (e, kFound * we1, kFound * we2, kFound, 0.0, kFound, wp1, wp2, pOld)
        }

        let invR = 1.0 / r
        let n1 = we1 * invR
        let n2 = we2 * invR
        let denom = kFound + hardH
        let dp = fTr / denom
        let pNew = pOld + dp
        let wp1New = wp1 + dp * n1
        let wp2New = wp2 + dp * n2
        let rEl = max(0.0, r - dp)
        let tauMag = tauY + hardH * pNew
        let e = 0.5 * kFound * rEl * rEl + 0.5 * hardH * pNew * pNew + tauY * pNew

        let t1 = tauMag * n1
        let t2 = tauMag * n2

        var kTan = (kFound * hardH) / denom
        var kSec = tauMag * invR
        if preconditionerFloor {
            let floorK = 1e-4 * kFound
            kTan = max(kTan, floorK)
            kSec = max(kSec, floorK)
        }
        let dDiff = kTan - kSec
        let d11 = kSec + dDiff * n1 * n1
        let d12 = dDiff * n1 * n2
        let d22 = kSec + dDiff * n2 * n2
        return (e, t1, t2, d11, d12, d22, wp1New, wp2New, pNew)
    }

    public func makeZeroSubstrateHistory() -> SubstratePlasticHistory {
        SubstratePlasticHistory.zero(nGaussPoints: mesh.totalGaussPoints)
    }

    /// Commit converged Gauss-point plastic slip `(w^p_1, w^p_2, p)` at the end of a load step.
    public func commitSubstrateHistory(
        zFree: [Double],
        mu: Double = 0.0,
        previous: SubstratePlasticHistory?
    ) -> SubstratePlasticHistory {
        let nElems = mesh.elements.count
        let gpPerElem = mesh.gpPerElement
        let nGP = mesh.totalGaussPoints
        guard usesPlasticSubstrateHistory, zFree.count == mesh.nFree else {
            return previous ?? makeZeroSubstrateHistory()
        }
        let prev = (previous?.count == nGP) ? previous! : makeZeroSubstrateHistory()
        var out = prev
        let u1DOF = mesh.u1DOF
        let u2DOF = mesh.u2DOF
        let kF = kFound
        let tauY = substrateYieldStress
        let hardH = substrateHardeningH
        let duGPs = mesh.elemGPInterfaceDeltaU0

        for ei in 0..<nElems {
            let elem = mesh.elements[ei]
            let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
            let u10 = u1DOF[n0] >= 0 ? zFree[u1DOF[n0]] : 0.0
            let u11 = u1DOF[n1] >= 0 ? zFree[u1DOF[n1]] : 0.0
            let u12 = u1DOF[n2] >= 0 ? zFree[u1DOF[n2]] : 0.0
            let u13 = (n3 >= 0 && u1DOF[n3] >= 0) ? zFree[u1DOF[n3]] : 0.0
            let u20 = u2DOF[n0] >= 0 ? zFree[u2DOF[n0]] : 0.0
            let u21 = u2DOF[n1] >= 0 ? zFree[u2DOF[n1]] : 0.0
            let u22 = u2DOF[n2] >= 0 ? zFree[u2DOF[n2]] : 0.0
            let u23 = (n3 >= 0 && u2DOF[n3] >= 0) ? zFree[u2DOF[n3]] : 0.0
            let base = ei * gpPerElem
            for gIdx in 0..<gpPerElem {
                let gp = elem.gaussPoints[gIdx]
                let idx = base + gIdx
                let du0 = (duGPs != nil) ? duGPs![idx] : (0.0, 0.0)
                let w1 = gp.n.0 * u10 + gp.n.1 * u11 + gp.n.2 * u12 + gp.n.3 * u13 + mu * du0.0
                let w2 = gp.n.0 * u20 + gp.n.1 * u21 + gp.n.2 * u22 + gp.n.3 * u23 + mu * du0.1
                let res = Self.evalSubstratePoint(
                    w1: w1, w2: w2,
                    wp1: prev.wp1[idx], wp2: prev.wp2[idx], pOld: prev.p[idx],
                    kFound: kF, tauY: tauY, hardH: hardH
                )
                out.wp1[idx] = res.wp1New
                out.wp2[idx] = res.wp2New
                out.p[idx] = res.pNew
            }
        }
        return out
    }

    /// Compute compact nodal area-averaged accumulated plastic slip `p_s` (`count == mesh.nNodes`)
    /// from the current state `zFree` and pre-step history `previous`.
    public func nodalSubstrateSlip(
        zFree: [Double],
        mu: Double = 0.0,
        previous: SubstratePlasticHistory?
    ) -> [Float] {
        let nNodes = mesh.nNodes
        guard hasNonlinearSubstrate, zFree.count == mesh.nFree else { return [] }
        let nElems = mesh.elements.count
        let gpPerElem = mesh.gpPerElement
        let invGP = 1.0 / Double(gpPerElem)
        let hasHist = (usesPlasticSubstrateHistory && previous?.count == mesh.totalGaussPoints)
        var nodeSum = [Double](repeating: 0.0, count: nNodes)
        var nodeCnt = [Double](repeating: 0.0, count: nNodes)
        let u1DOF = mesh.u1DOF
        let u2DOF = mesh.u2DOF
        let kF = kFound
        let tauY = substrateYieldStress
        let hardH = substrateHardeningH
        let duGPs = mesh.elemGPInterfaceDeltaU0

        for ei in 0..<nElems {
            let elem = mesh.elements[ei]
            let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
            let u10 = u1DOF[n0] >= 0 ? zFree[u1DOF[n0]] : 0.0
            let u11 = u1DOF[n1] >= 0 ? zFree[u1DOF[n1]] : 0.0
            let u12 = u1DOF[n2] >= 0 ? zFree[u1DOF[n2]] : 0.0
            let u13 = (n3 >= 0 && u1DOF[n3] >= 0) ? zFree[u1DOF[n3]] : 0.0
            let u20 = u2DOF[n0] >= 0 ? zFree[u2DOF[n0]] : 0.0
            let u21 = u2DOF[n1] >= 0 ? zFree[u2DOF[n1]] : 0.0
            let u22 = u2DOF[n2] >= 0 ? zFree[u2DOF[n2]] : 0.0
            let u23 = (n3 >= 0 && u2DOF[n3] >= 0) ? zFree[u2DOF[n3]] : 0.0
            let base = ei * gpPerElem
            var pElem = 0.0
            for gIdx in 0..<gpPerElem {
                let gp = elem.gaussPoints[gIdx]
                let idx = base + gIdx
                let du0 = (duGPs != nil) ? duGPs![idx] : (0.0, 0.0)
                let w1 = gp.n.0 * u10 + gp.n.1 * u11 + gp.n.2 * u12 + gp.n.3 * u13 + mu * du0.0
                let w2 = gp.n.0 * u20 + gp.n.1 * u21 + gp.n.2 * u22 + gp.n.3 * u23 + mu * du0.1
                let res = Self.evalSubstratePoint(
                    w1: w1, w2: w2,
                    wp1: hasHist ? previous!.wp1[idx] : 0.0,
                    wp2: hasHist ? previous!.wp2[idx] : 0.0,
                    pOld: hasHist ? previous!.p[idx] : 0.0,
                    kFound: kF, tauY: tauY, hardH: hardH
                )
                pElem += invGP * res.pNew
            }
            nodeSum[n0] += pElem; nodeCnt[n0] += 1.0
            nodeSum[n1] += pElem; nodeCnt[n1] += 1.0
            nodeSum[n2] += pElem; nodeCnt[n2] += 1.0
            if n3 >= 0 { nodeSum[n3] += pElem; nodeCnt[n3] += 1.0 }
        }
        var out = [Float](repeating: 0.0, count: nNodes)
        for nd in 0..<nNodes {
            out[nd] = Float(nodeSum[nd] / max(1.0, nodeCnt[nd]))
        }
        return out
    }

    // MARK: - Coupled Zero-Allocation Assembly (E, R, K, R_mu, sigma_mac)

    public func evalState(wFree zFree: [Double], mu: Double, needJac: Bool = true) -> EvalState {
        evalState(wFree: zFree, mu: mu, needJac: needJac, substrateHistory: nil)
    }

    public func evalState(
        wFree zFree: [Double],
        mu: Double,
        needJac: Bool = true,
        substrateHistory: SubstratePlasticHistory?
    ) -> EvalState {
        let nFree = mesh.nFree
        guard mu.isFinite, zFree.count == nFree, zFree.allSatisfy(\.isFinite) else {
            return .invalid
        }

        var rFree = [Double](repeating: 0.0, count: nFree)
        var rMuFree = needJac ? [Double](repeating: 0.0, count: nFree) : []
        var kVals = needJac ? kConstCoupled.values : []

        let invCwEll = 1.0 / (damageLaw.cw * ell)
        let ellOverCw = ell / damageLaw.cw

        // Linear constant contributions: gradient Laplacian (+ linear Winkler mass on coupled DOFs)
        let rConst = kConstCoupled.matVec(zFree)
        for i in 0..<nFree { rFree[i] = rConst[i] }

        if hasLinearWinklerShift {
            for i in 0..<nFree {
                let f = winklerShiftForceCoupled[i]
                if f != 0.0 {
                    rFree[i] += mu * f
                    if needJac { rMuFree[i] += f }
                }
            }
        }

        var energyElastic = 0.0
        var energyFrac = 0.0
        var geomCrackDensity = 0.0
        var energySub = 0.0
        var sigmaMac = 0.0
        if hasLinearWinklerShift {
            var shiftDot = 0.0
            for i in 0..<nFree where winklerShiftForceCoupled[i] != 0.0 {
                shiftDot += zFree[i] * winklerShiftForceCoupled[i]
            }
            energySub += mu * shiftDot + 0.5 * mu * mu * winklerShiftQuadCoeff
            sigmaMac += shiftDot + mu * winklerShiftQuadCoeff
        }
        var normW2 = 0.0
        var intactAcc = IntactStressAccumulator()
        let alphaTh = intactAlphaThreshold

        var localU1 = (0.0, 0.0, 0.0, 0.0)
        var localU2 = (0.0, 0.0, 0.0, 0.0)
        var localA  = (0.0, 0.0, 0.0, 0.0)
        // Reusable 12-slot scratch arrays (avoid heap alloc inside element loop!)
        var b11 = [Double](repeating: 0.0, count: 12)
        var b22 = [Double](repeating: 0.0, count: 12)
        var bg12 = [Double](repeating: 0.0, count: 12)
        var naArr = [Double](repeating: 0.0, count: 12)
        var shapeN = [Double](repeating: 0.0, count: 12)

        let nlSub = hasNonlinearSubstrate
        let gpPerElem = mesh.gpPerElement
        let hasSubHist = (usesPlasticSubstrateHistory && substrateHistory?.count == mesh.totalGaussPoints)
        let duGPs = mesh.elemGPInterfaceDeltaU0

        for ei in 0..<mesh.elements.count {
            let elem = mesh.elements[ei]
            let gcE = gcElem[ei]
            let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
            localU1 = (
                mesh.u1DOF[n0] >= 0 ? zFree[mesh.u1DOF[n0]] : 0.0,
                mesh.u1DOF[n1] >= 0 ? zFree[mesh.u1DOF[n1]] : 0.0,
                mesh.u1DOF[n2] >= 0 ? zFree[mesh.u1DOF[n2]] : 0.0,
                (n3 >= 0 && mesh.u1DOF[n3] >= 0) ? zFree[mesh.u1DOF[n3]] : 0.0
            )
            localU2 = (
                mesh.u2DOF[n0] >= 0 ? zFree[mesh.u2DOF[n0]] : 0.0,
                mesh.u2DOF[n1] >= 0 ? zFree[mesh.u2DOF[n1]] : 0.0,
                mesh.u2DOF[n2] >= 0 ? zFree[mesh.u2DOF[n2]] : 0.0,
                (n3 >= 0 && mesh.u2DOF[n3] >= 0) ? zFree[mesh.u2DOF[n3]] : 0.0
            )
            localA = (
                zFree[mesh.alphaDOF[n0]],
                zFree[mesh.alphaDOF[n1]],
                zFree[mesh.alphaDOF[n2]],
                n3 >= 0 ? zFree[mesh.alphaDOF[n3]] : 0.0
            )

            let m = elem.activeCoupledDOFs.count
            let gpBase = ei * gpPerElem

            for gIdx in 0..<elem.gaussPoints.count {
                let gp = elem.gaussPoints[gIdx]
                let wt = gp.weight
                let w1Val = gp.n.0 * localU1.0 + gp.n.1 * localU1.1 + gp.n.2 * localU1.2 + gp.n.3 * localU1.3
                let w2Val = gp.n.0 * localU2.0 + gp.n.1 * localU2.1 + gp.n.2 * localU2.2 + gp.n.3 * localU2.3
                let w1x = gp.dNdx.0 * localU1.0 + gp.dNdx.1 * localU1.1 + gp.dNdx.2 * localU1.2 + gp.dNdx.3 * localU1.3
                let w1y = gp.dNdy.0 * localU1.0 + gp.dNdy.1 * localU1.1 + gp.dNdy.2 * localU1.2 + gp.dNdy.3 * localU1.3
                let w2x = gp.dNdx.0 * localU2.0 + gp.dNdx.1 * localU2.1 + gp.dNdx.2 * localU2.2 + gp.dNdx.3 * localU2.3
                let w2y = gp.dNdy.0 * localU2.0 + gp.dNdy.1 * localU2.1 + gp.dNdy.2 * localU2.2 + gp.dNdy.3 * localU2.3

                let aVal = gp.n.0 * localA.0 + gp.n.1 * localA.1 + gp.n.2 * localA.2 + gp.n.3 * localA.3
                let ax = gp.dNdx.0 * localA.0 + gp.dNdx.1 * localA.1 + gp.dNdx.2 * localA.2 + gp.dNdx.3 * localA.3
                let ay = gp.dNdy.0 * localA.0 + gp.dNdy.1 * localA.1 + gp.dNdy.2 * localA.2 + gp.dNdy.3 * localA.3

                let baseE = baseStrainAtGP(elemIndex: ei, gpIndex: gIdx)
                let e11 = mu * baseE.0 + w1x
                let e22 = mu * baseE.1 + w2y
                let g12 = mu * baseE.2 + w1y + w2x

                let matE = elementMaterial(ei)
                let ev = matE.evaluate(e11: e11, e22: e22, g12: g12)
                let gJ = damageLaw.evalG(aVal)
                let wJ = damageLaw.evalW(aVal)
                let gDeg = gJ.v + kRes
                let dgDeg = gJ.d1
                let ddgDeg = gJ.d2

                let sig11 = gDeg * ev.sigPlus.0 + ev.sigMinus.0
                let sig22 = gDeg * ev.sigPlus.1 + ev.sigMinus.1
                let sig12 = gDeg * ev.sigPlus.2 + ev.sigMinus.2

                energyElastic += wt * (gDeg * ev.psiPlus + ev.psiMinus)
                let geomDens = invCwEll * wJ.v + ellOverCw * (ax * ax + ay * ay)
                geomCrackDensity += wt * geomDens
                energyFrac += wt * (gcE * geomDens)
                let wSq = w1Val * w1Val + w2Val * w2Val
                normW2 += wt * wSq

                var subT1 = 0.0, subT2 = 0.0
                var subD11 = 0.0, subD12 = 0.0, subD22 = 0.0
                let flatGP = gpBase + gIdx
                let du0 = (duGPs != nil) ? duGPs![flatGP] : (0.0, 0.0)
                if nlSub {
                    let sRes = Self.evalSubstratePoint(
                        w1: w1Val + mu * du0.0, w2: w2Val + mu * du0.1,
                        wp1: hasSubHist ? substrateHistory!.wp1[flatGP] : 0.0,
                        wp2: hasSubHist ? substrateHistory!.wp2[flatGP] : 0.0,
                        pOld: hasSubHist ? substrateHistory!.p[flatGP] : 0.0,
                        kFound: kFound, tauY: substrateYieldStress, hardH: substrateHardeningH
                    )
                    energySub += wt * sRes.energy
                    subT1 = sRes.t1; subT2 = sRes.t2
                    subD11 = sRes.d11; subD12 = sRes.d12; subD22 = sRes.d22
                    if duGPs != nil {
                        sigmaMac += wt * (subT1 * du0.0 + subT2 * du0.1)
                    }
                } else if kFound > 0.0 {
                    energySub += wt * (0.5 * kFound * wSq)
                }
                sigmaMac += wt * (sig11 * baseE.0 + sig22 * baseE.1 + sig12 * baseE.2)
                if aVal < alphaTh {
                    let vm = matE.vonMisesStress(
                        e11: e11, e22: e22, g12: g12,
                        gDeg: gDeg, ev: ev, s11: sig11, s22: sig22, s12: sig12
                    )
                    intactAcc.add(weight: wt, s11: sig11, s22: sig22, vm: vm)
                }

                // Populate active slot shape helpers
                for a in 0..<m {
                    let slot = elem.activeCoupledSlots[a]
                    let comp = slot / 4
                    let corner = slot % 4
                    let dnx: Double
                    let dny: Double
                    let nv: Double
                    switch corner {
                    case 0: dnx = gp.dNdx.0; dny = gp.dNdy.0; nv = gp.n.0
                    case 1: dnx = gp.dNdx.1; dny = gp.dNdy.1; nv = gp.n.1
                    case 2: dnx = gp.dNdx.2; dny = gp.dNdy.2; nv = gp.n.2
                    default: dnx = gp.dNdx.3; dny = gp.dNdy.3; nv = gp.n.3
                    }
                    shapeN[a] = nv
                    if comp == 0 {
                        b11[a] = dnx; b22[a] = 0.0; bg12[a] = dny; naArr[a] = 0.0
                    } else if comp == 1 {
                        b11[a] = 0.0; b22[a] = dny; bg12[a] = dnx; naArr[a] = 0.0
                    } else {
                        b11[a] = 0.0; b22[a] = 0.0; bg12[a] = 0.0; naArr[a] = nv
                    }
                }

                // Residual elastic + nonlinear substrate + damage-coupling + local dissipation terms
                let dPsiDa = dgDeg * ev.psiPlus + gcE * invCwEll * wJ.d1
                for a in 0..<m {
                    let dofA = elem.activeCoupledDOFs[a]
                    let slot = elem.activeCoupledSlots[a]
                    if slot < 4 {
                        var contrib = sig11 * b11[a] + sig12 * bg12[a]
                        if nlSub { contrib += subT1 * shapeN[a] }
                        rFree[dofA] += wt * contrib
                    } else if slot < 8 {
                        var contrib = sig22 * b22[a] + sig12 * bg12[a]
                        if nlSub { contrib += subT2 * shapeN[a] }
                        rFree[dofA] += wt * contrib
                    } else {
                        rFree[dofA] += wt * (dPsiDa * naArr[a])
                    }
                }

                if needJac {
                    let cEff = ev.cPlus.combined(scaleA: gDeg, with: ev.cMinus, scaleB: 1.0)
                    let ce0 = cEff.matVec(baseE.0, baseE.1, baseE.2)
                    let sigPlusDotE0 = ev.sigPlus.0 * baseE.0 + ev.sigPlus.1 * baseE.1 + ev.sigPlus.2 * baseE.2
                    let rMuAlphaCoeff = dgDeg * sigPlusDotE0

                    let dsub1 = (nlSub && duGPs != nil) ? (subD11 * du0.0 + subD12 * du0.1) : 0.0
                    let dsub2 = (nlSub && duGPs != nil) ? (subD12 * du0.0 + subD22 * du0.1) : 0.0

                    for a in 0..<m {
                        let dofA = elem.activeCoupledDOFs[a]
                        let slot = elem.activeCoupledSlots[a]
                        if slot < 8 {
                            var rmu = ce0.0 * b11[a] + ce0.1 * b22[a] + ce0.2 * bg12[a]
                            if nlSub && duGPs != nil {
                                rmu += (slot < 4 ? dsub1 : dsub2) * shapeN[a]
                            }
                            rMuFree[dofA] += wt * rmu
                        } else {
                            rMuFree[dofA] += wt * (rMuAlphaCoeff * naArr[a])
                        }
                    }

                    // Tangent stiffness K_uu, K_ua, K_aa (upper triangle scatter!)
                    let kAAElas = ddgDeg * ev.psiPlus + gcE * invCwEll * wJ.d2
                    var sIdx = 0
                    for a in 0..<m {
                        let slotA = elem.activeCoupledSlots[a]
                        let isUA = slotA < 8
                        let cBa = isUA ? cEff.matVec(b11[a], b22[a], bg12[a]) : (0.0, 0.0, 0.0)
                        let sPa = isUA ? (ev.sigPlus.0 * b11[a] + ev.sigPlus.1 * b22[a] + ev.sigPlus.2 * bg12[a]) : 0.0
                        let nA = naArr[a]
                        let shA = shapeN[a]

                        for b in a..<m {
                            let kPos = elem.scatterCoupled[sIdx]
                            sIdx += 1
                            let slotB = elem.activeCoupledSlots[b]
                            let isUB = slotB < 8
                            if isUA && isUB {
                                var kVal = cBa.0 * b11[b] + cBa.1 * b22[b] + cBa.2 * bg12[b]
                                if nlSub {
                                    let dSub: Double
                                    if slotA < 4 && slotB < 4 {
                                        dSub = subD11
                                    } else if slotA >= 4 && slotB >= 4 {
                                        dSub = subD22
                                    } else {
                                        dSub = subD12
                                    }
                                    kVal += dSub * shA * shapeN[b]
                                }
                                kVals[kPos] += wt * kVal
                            } else if isUA && !isUB {
                                kVals[kPos] += wt * (dgDeg * sPa * naArr[b])
                            } else if !isUA && isUB {
                                let sPb = ev.sigPlus.0 * b11[b] + ev.sigPlus.1 * b22[b] + ev.sigPlus.2 * bg12[b]
                                kVals[kPos] += wt * (dgDeg * nA * sPb)
                            } else {
                                kVals[kPos] += wt * (kAAElas * nA * naArr[b])
                            }
                        }
                    }
                }
            }
        }

        let totalEnergy = energyElastic + energyFrac + energySub
        let eHom = homogeneousEnergy(mu: mu)
        let crackLen = mesh.area * geomCrackDensity

        var maxAlpha = -Double.infinity
        var minAlpha = Double.infinity
        var meanAlpha = 0.0
        for nd in 0..<mesh.nNodes {
            let a = zFree[mesh.alphaNodeToCoupled[nd]]
            if a > maxAlpha { maxAlpha = a }
            if a < minAlpha { minAlpha = a }
            meanAlpha += a * mesh.nodalAreaWeights[nd]
        }

        var KOpt: SymmetricStiffness? = nil
        if needJac {
            guard kVals.allSatisfy(\.isFinite) && rMuFree.allSatisfy(\.isFinite) else { return .invalid }
            KOpt = .sparse(SparseSymmetricCSC(pattern: mesh.patternCoupled, values: kVals))
        }
        guard totalEnergy.isFinite, sigmaMac.isFinite, rFree.allSatisfy(\.isFinite) else { return .invalid }

        let intactStats = intactAcc.finalize()

        let extra = StateExtra(
            eHom: eHom,
            dE: totalEnergy - eHom,
            maxField: maxAlpha,
            minField: minAlpha,
            phiL1: meanAlpha,
            normL2: sqrt(max(0.0, normW2)),
            fieldLeft: zFree[mesh.alphaNodeToCoupled[mesh.probeLeftNode]],
            fieldRight: zFree[mesh.alphaNodeToCoupled[mesh.probeRightNode]],
            fieldMid: zFree[mesh.alphaNodeToCoupled[mesh.probeMidNode]],
            lam: 1.0,
            p: mu,
            deviceForceP: sigmaMac,
            betaS: .nan,
            nuS: .nan,
            transverseNormL2: 0.0,
            maxDamage: maxAlpha,
            crackLength: crackLen,
            elasticEnergy: energyElastic + energySub,
            fractureEnergy: energyFrac,
            filmStress: sigmaMac,
            intactStress11: intactStats.mean11,
            intactStress22: intactStats.mean22,
            intactVonMises: intactStats.meanVM,
            intactStress11Std: intactStats.std11,
            intactStress22Std: intactStats.std22,
            intactVonMisesStd: intactStats.stdVM,
            intactAreaFraction: intactStats.areaFraction
        )
        return EvalState(
            valid: true,
            energy: totalEnergy,
            force: sigmaMac,
            residual: rFree,
            stiffness: KOpt,
            residualMu: needJac ? rMuFree : nil,
            extra: extra
        )
    }

    // MARK: - Decoupled Subproblem Evaluators for Fast Alternate Minimization + PDAS

    /// Evaluate the displacement subproblem `(R_u, K_uu)` at fixed nodal damage `alphaNodes` (`length == mesh.nNodes`).
    public func evalDisplacementSubproblem(
        uSub: [Double],
        alphaNodes: [Double],
        mu: Double,
        substrateHistory: SubstratePlasticHistory? = nil,
        preconditionerFloor: Bool = false
    ) -> (residual: [Double], stiffness: SparseSymmetricCSC, energy: Double) {
        let res = evalDisplacementSubproblemTrackingClamp(
            uSub: uSub, alphaNodes: alphaNodes, mu: mu,
            substrateHistory: substrateHistory, preconditionerFloor: preconditionerFloor
        )
        return (res.residual, res.stiffness, res.energy)
    }

    internal func evalDisplacementSubproblemTrackingClamp(
        uSub: [Double],
        alphaNodes: [Double],
        mu: Double,
        substrateHistory: SubstratePlasticHistory? = nil,
        preconditionerFloor: Bool = false
    ) -> (residual: [Double], stiffness: SparseSymmetricCSC, energy: Double, hadClampedG: Bool) {
        let nU = mesh.nFreeU
        var rU = [Double](repeating: 0.0, count: nU)
        var kVals = [Double](repeating: 0.0, count: mesh.patternU.nnz)
        let nlSub = hasNonlinearSubstrate
        let gpPerElem = mesh.gpPerElement
        let hasSubHist = (usesPlasticSubstrateHistory && substrateHistory?.count == mesh.totalGaussPoints)
        var hadClampedG = false
        if kFound > 0.0 && !nlSub {
            let kSub = mesh.MuSub.values
            for i in 0..<kVals.count { kVals[i] = kFound * kSub[i] }
            let rSub = mesh.MuSub.matVec(uSub)
            for i in 0..<nU { rU[i] = kFound * rSub[i] }
        }

        var energyEl = 0.0
        if hasLinearWinklerShift {
            var shiftDot = 0.0
            for i in 0..<nU where winklerShiftForceSub[i] != 0.0 {
                let f = winklerShiftForceSub[i]
                rU[i] += mu * f
                shiftDot += uSub[i] * f
            }
            energyEl += mu * shiftDot + 0.5 * mu * mu * winklerShiftQuadCoeff
        }
        let duGPs = mesh.elemGPInterfaceDeltaU0
        var b11 = [Double](repeating: 0.0, count: 8)
        var b22 = [Double](repeating: 0.0, count: 8)
        var bg12 = [Double](repeating: 0.0, count: 8)
        var shapeN = [Double](repeating: 0.0, count: 8)

        for ei in 0..<mesh.elements.count {
            let elem = mesh.elements[ei]
            let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
            let lU1 = (
                mesh.u1SubDOF[n0] >= 0 ? uSub[mesh.u1SubDOF[n0]] : 0.0,
                mesh.u1SubDOF[n1] >= 0 ? uSub[mesh.u1SubDOF[n1]] : 0.0,
                mesh.u1SubDOF[n2] >= 0 ? uSub[mesh.u1SubDOF[n2]] : 0.0,
                (n3 >= 0 && mesh.u1SubDOF[n3] >= 0) ? uSub[mesh.u1SubDOF[n3]] : 0.0
            )
            let lU2 = (
                mesh.u2SubDOF[n0] >= 0 ? uSub[mesh.u2SubDOF[n0]] : 0.0,
                mesh.u2SubDOF[n1] >= 0 ? uSub[mesh.u2SubDOF[n1]] : 0.0,
                mesh.u2SubDOF[n2] >= 0 ? uSub[mesh.u2SubDOF[n2]] : 0.0,
                (n3 >= 0 && mesh.u2SubDOF[n3] >= 0) ? uSub[mesh.u2SubDOF[n3]] : 0.0
            )
            let lA = (alphaNodes[n0], alphaNodes[n1], alphaNodes[n2], n3 >= 0 ? alphaNodes[n3] : 0.0)
            let m = elem.activeUDOFs.count
            let gpBase = ei * gpPerElem

            for gIdx in 0..<elem.gaussPoints.count {
                let gp = elem.gaussPoints[gIdx]
                let wt = gp.weight
                let w1Val = gp.n.0 * lU1.0 + gp.n.1 * lU1.1 + gp.n.2 * lU1.2 + gp.n.3 * lU1.3
                let w2Val = gp.n.0 * lU2.0 + gp.n.1 * lU2.1 + gp.n.2 * lU2.2 + gp.n.3 * lU2.3
                let w1x = gp.dNdx.0 * lU1.0 + gp.dNdx.1 * lU1.1 + gp.dNdx.2 * lU1.2 + gp.dNdx.3 * lU1.3
                let w1y = gp.dNdy.0 * lU1.0 + gp.dNdy.1 * lU1.1 + gp.dNdy.2 * lU1.2 + gp.dNdy.3 * lU1.3
                let w2x = gp.dNdx.0 * lU2.0 + gp.dNdx.1 * lU2.1 + gp.dNdx.2 * lU2.2 + gp.dNdx.3 * lU2.3
                let w2y = gp.dNdy.0 * lU2.0 + gp.dNdy.1 * lU2.1 + gp.dNdy.2 * lU2.2 + gp.dNdy.3 * lU2.3
                let aVal = gp.n.0 * lA.0 + gp.n.1 * lA.1 + gp.n.2 * lA.2 + gp.n.3 * lA.3

                let baseE = baseStrainAtGP(elemIndex: ei, gpIndex: gIdx)
                let ev = elementMaterial(ei).evaluate(e11: mu * baseE.0 + w1x, e22: mu * baseE.1 + w2y, g12: mu * baseE.2 + w1y + w2x)
                let gRaw = damageLaw.evalG(aVal).v
                if gRaw < 0.0 { hadClampedG = true }
                let gDeg = preconditionerFloor
                    ? max(kRes, gRaw + kRes)
                    : (gRaw + kRes)
                let sig11 = gDeg * ev.sigPlus.0 + ev.sigMinus.0
                let sig22 = gDeg * ev.sigPlus.1 + ev.sigMinus.1
                let sig12 = gDeg * ev.sigPlus.2 + ev.sigMinus.2

                var subT1 = 0.0, subT2 = 0.0
                var subD11 = 0.0, subD12 = 0.0, subD22 = 0.0
                if nlSub {
                    let flatGP = gpBase + gIdx
                    let du0 = (duGPs != nil) ? duGPs![flatGP] : (0.0, 0.0)
                    let sRes = Self.evalSubstratePoint(
                        w1: w1Val + mu * du0.0, w2: w2Val + mu * du0.1,
                        wp1: hasSubHist ? substrateHistory!.wp1[flatGP] : 0.0,
                        wp2: hasSubHist ? substrateHistory!.wp2[flatGP] : 0.0,
                        pOld: hasSubHist ? substrateHistory!.p[flatGP] : 0.0,
                        kFound: kFound, tauY: substrateYieldStress, hardH: substrateHardeningH,
                        preconditionerFloor: preconditionerFloor
                    )
                    energyEl += wt * (gDeg * ev.psiPlus + ev.psiMinus + sRes.energy)
                    subT1 = sRes.t1; subT2 = sRes.t2
                    subD11 = sRes.d11; subD12 = sRes.d12; subD22 = sRes.d22
                } else {
                    energyEl += wt * (gDeg * ev.psiPlus + ev.psiMinus + 0.5 * kFound * (w1Val * w1Val + w2Val * w2Val))
                }
                let cEff = ev.cPlus.combined(scaleA: gDeg, with: ev.cMinus, scaleB: 1.0)

                for a in 0..<m {
                    let slot = elem.activeUSlots[a]
                    let corner = slot % 4
                    let dnx: Double, dny: Double, nv: Double
                    switch corner {
                    case 0: dnx = gp.dNdx.0; dny = gp.dNdy.0; nv = gp.n.0
                    case 1: dnx = gp.dNdx.1; dny = gp.dNdy.1; nv = gp.n.1
                    case 2: dnx = gp.dNdx.2; dny = gp.dNdy.2; nv = gp.n.2
                    default: dnx = gp.dNdx.3; dny = gp.dNdy.3; nv = gp.n.3
                    }
                    shapeN[a] = nv
                    let dofA = elem.activeUDOFs[a]
                    if slot < 4 {
                        b11[a] = dnx; b22[a] = 0.0; bg12[a] = dny
                        var contrib = sig11 * dnx + sig12 * dny
                        if nlSub { contrib += subT1 * nv }
                        rU[dofA] += wt * contrib
                    } else {
                        b11[a] = 0.0; b22[a] = dny; bg12[a] = dnx
                        var contrib = sig22 * dny + sig12 * dnx
                        if nlSub { contrib += subT2 * nv }
                        rU[dofA] += wt * contrib
                    }
                }

                var sIdx = 0
                for a in 0..<m {
                    let slotA = elem.activeUSlots[a]
                    let cBa = cEff.matVec(b11[a], b22[a], bg12[a])
                    let shA = shapeN[a]
                    for b in a..<m {
                        let kPos = elem.scatterU[sIdx]
                        sIdx += 1
                        var kVal = cBa.0 * b11[b] + cBa.1 * b22[b] + cBa.2 * bg12[b]
                        if nlSub {
                            let slotB = elem.activeUSlots[b]
                            let dSub: Double
                            if slotA < 4 && slotB < 4 {
                                dSub = subD11
                            } else if slotA >= 4 && slotB >= 4 {
                                dSub = subD22
                            } else {
                                dSub = subD12
                            }
                            kVal += dSub * shA * shapeN[b]
                        }
                        kVals[kPos] += wt * kVal
                    }
                }
            }
        }
        return (rU, SparseSymmetricCSC(pattern: mesh.patternU, values: kVals), energyEl, hadClampedG)
    }

    /// Assemble the strictly convex quadratic damage subproblem `0.5 * a^T H_a a - f_a^T a` at fixed `uSub`.
    /// Note: `R_alpha(a) = H_a * a - f_a` is exact for BOTH AT2 and AT1!
    public func assembleDamageQuadraticSubproblem(
        uSub: [Double],
        mu: Double
    ) -> (H: SparseSymmetricCSC, rhs: [Double]) {
        let nA = mesh.nNodes
        var hVals = [Double](repeating: 0.0, count: mesh.patternAlpha.nnz)
        if let lW = lAlphaGcWeighted, let mW = mAlphaGcWeighted {
            let gradScale = (2.0 * ell) / damageLaw.cw
            let loc2Scale = 2.0 / (damageLaw.cw * ell)
            let lVals = lW.values
            let mVals = mW.values
            if pfKind == .at2 {
                for i in 0..<hVals.count {
                    hVals[i] = gradScale * lVals[i] + loc2Scale * mVals[i]
                }
            } else {
                for i in 0..<hVals.count {
                    hVals[i] = gradScale * lVals[i]
                }
            }
        } else {
            let fracGradCoeff = (2.0 * gc * ell) / damageLaw.cw
            let fracLocCoeff = gc / (damageLaw.cw * ell)
            let lVals = mesh.LAlpha.values
            let mVals = mesh.MAlpha.values
            if pfKind == .at2 {
                let loc2 = 2.0 * fracLocCoeff
                for i in 0..<hVals.count {
                    hVals[i] = fracGradCoeff * lVals[i] + loc2 * mVals[i]
                }
            } else {
                for i in 0..<hVals.count {
                    hVals[i] = fracGradCoeff * lVals[i]
                }
            }
        }

        var rhs = [Double](repeating: 0.0, count: nA)
        if pfKind == .at1 {
            for nd in 0..<nA {
                rhs[nd] = -at1LinearAlphaForce[nd]
            }
        }

        for ei in 0..<mesh.elements.count {
            let elem = mesh.elements[ei]
            let matE = elementMaterial(ei)
            let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
            let lU1 = (
                mesh.u1SubDOF[n0] >= 0 ? uSub[mesh.u1SubDOF[n0]] : 0.0,
                mesh.u1SubDOF[n1] >= 0 ? uSub[mesh.u1SubDOF[n1]] : 0.0,
                mesh.u1SubDOF[n2] >= 0 ? uSub[mesh.u1SubDOF[n2]] : 0.0,
                (n3 >= 0 && mesh.u1SubDOF[n3] >= 0) ? uSub[mesh.u1SubDOF[n3]] : 0.0
            )
            let lU2 = (
                mesh.u2SubDOF[n0] >= 0 ? uSub[mesh.u2SubDOF[n0]] : 0.0,
                mesh.u2SubDOF[n1] >= 0 ? uSub[mesh.u2SubDOF[n1]] : 0.0,
                mesh.u2SubDOF[n2] >= 0 ? uSub[mesh.u2SubDOF[n2]] : 0.0,
                (n3 >= 0 && mesh.u2SubDOF[n3] >= 0) ? uSub[mesh.u2SubDOF[n3]] : 0.0
            )

            for (gIdx, gp) in elem.gaussPoints.enumerated() {
                let wt = gp.weight
                let w1x = gp.dNdx.0 * lU1.0 + gp.dNdx.1 * lU1.1 + gp.dNdx.2 * lU1.2 + gp.dNdx.3 * lU1.3
                let w1y = gp.dNdy.0 * lU1.0 + gp.dNdy.1 * lU1.1 + gp.dNdy.2 * lU1.2 + gp.dNdy.3 * lU1.3
                let w2x = gp.dNdx.0 * lU2.0 + gp.dNdx.1 * lU2.1 + gp.dNdx.2 * lU2.2 + gp.dNdx.3 * lU2.3
                let w2y = gp.dNdy.0 * lU2.0 + gp.dNdy.1 * lU2.1 + gp.dNdy.2 * lU2.2 + gp.dNdy.3 * lU2.3

                let baseE = baseStrainAtGP(elemIndex: ei, gpIndex: gIdx)
                let psiP = matE.evaluate(e11: mu * baseE.0 + w1x, e22: mu * baseE.1 + w2y, g12: mu * baseE.2 + w1y + w2x).psiPlus
                let twoPsiP = 2.0 * psiP

                let nA = elem.activeAlphaCorners.count
                for a in 0..<nA {
                    rhs[elem.activeAlphaDOFs[a]] += wt * twoPsiP * q4Val(gp.n, elem.activeAlphaCorners[a])
                }
                var sIdx = 0
                for a in 0..<nA {
                    let nAVal = q4Val(gp.n, elem.activeAlphaCorners[a])
                    for b in a..<nA {
                        hVals[elem.scatterAlpha[sIdx]] += wt * twoPsiP * nAVal * q4Val(gp.n, elem.activeAlphaCorners[b])
                        sIdx += 1
                    }
                }
            }
        }
        return (SparseSymmetricCSC(pattern: mesh.patternAlpha, values: hVals), rhs)
    }

    /// Evaluate exact damage subproblem `(energy, residual, hessian)` at fixed `uSub` for general `g(α), w(α)`
    /// (used by Newton-PDAS when `damageLaw` is non-quadratic, and by SPD preconditioners when `spdFloor == true`).
    public func evalDamageSubproblem(
        alphaNodes: [Double],
        uSub: [Double],
        mu: Double,
        spdFloor: Bool = false,
        minReactionFloorScale: Double = 1e-2
    ) -> (energy: Double, residual: [Double], hessian: SparseSymmetricCSC) {
        let nA = mesh.nNodes
        var hVals = [Double](repeating: 0.0, count: mesh.patternAlpha.nnz)
        if let lW = lAlphaGcWeighted {
            let gradScale = (2.0 * ell) / damageLaw.cw
            let lVals = lW.values
            for i in 0..<hVals.count { hVals[i] = gradScale * lVals[i] }
        } else {
            let fracGradCoeff = (2.0 * gc * ell) / damageLaw.cw
            let lVals = mesh.LAlpha.values
            for i in 0..<hVals.count { hVals[i] = fracGradCoeff * lVals[i] }
        }

        let invCwEll = 1.0 / (damageLaw.cw * ell)
        let ellOverCw = ell / damageLaw.cw
        var grad = SparseSymmetricCSC(pattern: mesh.patternAlpha, values: hVals).matVec(alphaNodes)
        var energy = 0.0
        for i in 0..<nA { energy += 0.5 * alphaNodes[i] * grad[i] }

        for ei in 0..<mesh.elements.count {
            let elem = mesh.elements[ei]
            let gcE = gcElem[ei]
            let locScale = gcE * invCwEll
            let matE = elementMaterial(ei)
            let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
            let lU1 = (
                mesh.u1SubDOF[n0] >= 0 ? uSub[mesh.u1SubDOF[n0]] : 0.0,
                mesh.u1SubDOF[n1] >= 0 ? uSub[mesh.u1SubDOF[n1]] : 0.0,
                mesh.u1SubDOF[n2] >= 0 ? uSub[mesh.u1SubDOF[n2]] : 0.0,
                (n3 >= 0 && mesh.u1SubDOF[n3] >= 0) ? uSub[mesh.u1SubDOF[n3]] : 0.0
            )
            let lU2 = (
                mesh.u2SubDOF[n0] >= 0 ? uSub[mesh.u2SubDOF[n0]] : 0.0,
                mesh.u2SubDOF[n1] >= 0 ? uSub[mesh.u2SubDOF[n1]] : 0.0,
                mesh.u2SubDOF[n2] >= 0 ? uSub[mesh.u2SubDOF[n2]] : 0.0,
                (n3 >= 0 && mesh.u2SubDOF[n3] >= 0) ? uSub[mesh.u2SubDOF[n3]] : 0.0
            )
            let lA = (alphaNodes[n0], alphaNodes[n1], alphaNodes[n2], n3 >= 0 ? alphaNodes[n3] : 0.0)

            for (gIdx, gp) in elem.gaussPoints.enumerated() {
                let wt = gp.weight
                let w1x = gp.dNdx.0 * lU1.0 + gp.dNdx.1 * lU1.1 + gp.dNdx.2 * lU1.2 + gp.dNdx.3 * lU1.3
                let w1y = gp.dNdy.0 * lU1.0 + gp.dNdy.1 * lU1.1 + gp.dNdy.2 * lU1.2 + gp.dNdy.3 * lU1.3
                let w2x = gp.dNdx.0 * lU2.0 + gp.dNdx.1 * lU2.1 + gp.dNdx.2 * lU2.2 + gp.dNdx.3 * lU2.3
                let w2y = gp.dNdy.0 * lU2.0 + gp.dNdy.1 * lU2.1 + gp.dNdy.2 * lU2.2 + gp.dNdy.3 * lU2.3
                let aVal = gp.n.0 * lA.0 + gp.n.1 * lA.1 + gp.n.2 * lA.2 + gp.n.3 * lA.3

                let baseE = baseStrainAtGP(elemIndex: ei, gpIndex: gIdx)
                let ev = matE.evaluate(e11: mu * baseE.0 + w1x, e22: mu * baseE.1 + w2y, g12: mu * baseE.2 + w1y + w2x)
                let gJ = damageLaw.evalG(aVal)
                let wJ = damageLaw.evalW(aVal)
                let psiP = ev.psiPlus

                energy += wt * ((gJ.v + kRes) * psiP + ev.psiMinus + locScale * wJ.v)
                let rCoeff = gJ.d1 * psiP + locScale * wJ.d1
                let hRaw = gJ.d2 * psiP + locScale * wJ.d2
                let hCoeff = spdFloor ? max(minReactionFloorScale * locScale, hRaw) : hRaw

                let nA = elem.activeAlphaCorners.count
                for a in 0..<nA {
                    grad[elem.activeAlphaDOFs[a]] += wt * rCoeff * q4Val(gp.n, elem.activeAlphaCorners[a])
                }
                var sIdx = 0
                for a in 0..<nA {
                    let nAVal = q4Val(gp.n, elem.activeAlphaCorners[a])
                    for b in a..<nA {
                        hVals[elem.scatterAlpha[sIdx]] += wt * hCoeff * nAVal * q4Val(gp.n, elem.activeAlphaCorners[b])
                        sIdx += 1
                    }
                }
            }
        }
        _ = ellOverCw
        return (energy, grad, SparseSymmetricCSC(pattern: mesh.patternAlpha, values: hVals))
    }

    /// Single-pass exact & SPD-floored damage Hessian blocks for non-quadratic/custom damage laws.
    internal func evalDamageHessianExactAndSPD(
        alphaNodes: [Double],
        uSub: [Double],
        mu: Double,
        minReactionFloorScale: Double = 1e-2
    ) -> (exact: SparseSymmetricCSC, spd: SparseSymmetricCSC) {
        var hExact = [Double](repeating: 0.0, count: mesh.patternAlpha.nnz)
        if let lW = lAlphaGcWeighted {
            let gradScale = (2.0 * ell) / damageLaw.cw
            let lVals = lW.values
            for i in 0..<hExact.count { hExact[i] = gradScale * lVals[i] }
        } else {
            let fracGradCoeff = (2.0 * gc * ell) / damageLaw.cw
            let lVals = mesh.LAlpha.values
            for i in 0..<hExact.count { hExact[i] = fracGradCoeff * lVals[i] }
        }
        var hSPD = hExact

        let invCwEll = 1.0 / (damageLaw.cw * ell)
        for ei in 0..<mesh.elements.count {
            let elem = mesh.elements[ei]
            let gcE = gcElem[ei]
            let locScale = gcE * invCwEll
            let matE = elementMaterial(ei)
            let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
            let lU1 = (
                mesh.u1SubDOF[n0] >= 0 ? uSub[mesh.u1SubDOF[n0]] : 0.0,
                mesh.u1SubDOF[n1] >= 0 ? uSub[mesh.u1SubDOF[n1]] : 0.0,
                mesh.u1SubDOF[n2] >= 0 ? uSub[mesh.u1SubDOF[n2]] : 0.0,
                (n3 >= 0 && mesh.u1SubDOF[n3] >= 0) ? uSub[mesh.u1SubDOF[n3]] : 0.0
            )
            let lU2 = (
                mesh.u2SubDOF[n0] >= 0 ? uSub[mesh.u2SubDOF[n0]] : 0.0,
                mesh.u2SubDOF[n1] >= 0 ? uSub[mesh.u2SubDOF[n1]] : 0.0,
                mesh.u2SubDOF[n2] >= 0 ? uSub[mesh.u2SubDOF[n2]] : 0.0,
                (n3 >= 0 && mesh.u2SubDOF[n3] >= 0) ? uSub[mesh.u2SubDOF[n3]] : 0.0
            )
            let lA = (alphaNodes[n0], alphaNodes[n1], alphaNodes[n2], n3 >= 0 ? alphaNodes[n3] : 0.0)
            let floorCoeff = minReactionFloorScale * locScale

            for (gIdx, gp) in elem.gaussPoints.enumerated() {
                let wt = gp.weight
                let w1x = gp.dNdx.0 * lU1.0 + gp.dNdx.1 * lU1.1 + gp.dNdx.2 * lU1.2 + gp.dNdx.3 * lU1.3
                let w1y = gp.dNdy.0 * lU1.0 + gp.dNdy.1 * lU1.1 + gp.dNdy.2 * lU1.2 + gp.dNdy.3 * lU1.3
                let w2x = gp.dNdx.0 * lU2.0 + gp.dNdx.1 * lU2.1 + gp.dNdx.2 * lU2.2 + gp.dNdx.3 * lU2.3
                let w2y = gp.dNdy.0 * lU2.0 + gp.dNdy.1 * lU2.1 + gp.dNdy.2 * lU2.2 + gp.dNdy.3 * lU2.3
                let aVal = gp.n.0 * lA.0 + gp.n.1 * lA.1 + gp.n.2 * lA.2 + gp.n.3 * lA.3

                let baseE = baseStrainAtGP(elemIndex: ei, gpIndex: gIdx)
                let psiP = matE.evaluate(e11: mu * baseE.0 + w1x, e22: mu * baseE.1 + w2y, g12: mu * baseE.2 + w1y + w2x).psiPlus
                let gJ = damageLaw.evalG(aVal)
                let wJ = damageLaw.evalW(aVal)
                let hRaw = gJ.d2 * psiP + locScale * wJ.d2
                let hFloored = max(floorCoeff, hRaw)

                let nA = elem.activeAlphaCorners.count
                var sIdx = 0
                for a in 0..<nA {
                    let nAVal = q4Val(gp.n, elem.activeAlphaCorners[a])
                    for b in a..<nA {
                        let basis = wt * nAVal * q4Val(gp.n, elem.activeAlphaCorners[b])
                        let kPos = elem.scatterAlpha[sIdx]
                        hExact[kPos] += hRaw * basis
                        hSPD[kPos] += hFloored * basis
                        sIdx += 1
                    }
                }
            }
        }
        return (
            exact: SparseSymmetricCSC(pattern: mesh.patternAlpha, values: hExact),
            spd: SparseSymmetricCSC(pattern: mesh.patternAlpha, values: hSPD)
        )
    }

    /// Block-sparse exact monolithic Hessian + SPD preconditioner blocks for 3-DOF TRON.
    public struct MonolithicHessianAndSPDBlocks3DOF: Sendable {
        public let kU: SparseSymmetricCSC
        public let kUSPD: SparseSymmetricCSC
        public let kUA: SparseRectangularCSC
        public let hAlpha: SparseSymmetricCSC
        public let hAlphaSPD: SparseSymmetricCSC
    }

    /// Assemble exact monolithic Hessian blocks `(kU, kUA, hAlpha)` alongside SPD preconditioner blocks
    /// `(kUSPD, hAlphaSPD)`. Exact `kU` is never shifted or floored; `kUSPD` is reused only when strictly
    /// SPD (no nonlinear substrate, no GP-level negative `g(α)`, and no unpinned rigid modes).
    public func assembleMonolithicHessianAndSPDBlocks(
        zFree: [Double],
        mu: Double,
        substrateHistory: SubstratePlasticHistory? = nil,
        kuaPattern: SparseRectangularPattern
    ) -> MonolithicHessianAndSPDBlocks3DOF {
        let nU = mesh.nFreeU
        let nA = mesh.nNodes
        var uSub = [Double](repeating: 0.0, count: nU)
        var aNodes = [Double](repeating: 0.0, count: nA)
        if zFree.count >= mesh.nFree {
            for iu in 0..<nU { uSub[iu] = zFree[mesh.uSubToCoupled[iu]] }
            for nd in 0..<nA { aNodes[nd] = zFree[mesh.alphaNodeToCoupled[nd]] }
        }

        let exactU = evalDisplacementSubproblemTrackingClamp(
            uSub: uSub, alphaNodes: aNodes, mu: mu,
            substrateHistory: substrateHistory, preconditionerFloor: false
        )
        let kU = exactU.stiffness
        let needsRigidShift = !mesh.hasDirichletU && !mesh.pinRigidModes && kFound == 0.0

        var kUSPD: SparseSymmetricCSC
        if !hasNonlinearSubstrate && !exactU.hadClampedG {
            kUSPD = kU
        } else {
            var aClamped = aNodes
            for nd in 0..<nA { aClamped[nd] = min(1.0, max(0.0, aClamped[nd])) }
            kUSPD = evalDisplacementSubproblem(
                uSub: uSub, alphaNodes: aClamped, mu: mu,
                substrateHistory: substrateHistory, preconditionerFloor: true
            ).stiffness
        }
        if needsRigidShift && nU > 0 {
            let reg = max(1e-12, 1e-9 * kUSPD.maxAbsDiagonal())
            for d in 0..<nU {
                kUSPD.values[mesh.patternU.diagOffsets[d]] += reg
            }
        }

        let kUA = assembleCouplingBlockKua(pattern: kuaPattern, zFree: zFree, mu: mu)

        let hAlpha: SparseSymmetricCSC
        var hAlphaSPD: SparseSymmetricCSC
        if damageLaw.isStandardQuadraticAT1OrAT2 {
            hAlpha = assembleDamageQuadraticSubproblem(uSub: uSub, mu: mu).H
            hAlphaSPD = hAlpha
            if pfKind == .at1 {
                for nd in 0..<nA {
                    hAlphaSPD.values[mesh.patternAlpha.diagOffsets[nd]] += 1e-2 * at1LinearAlphaForce[nd]
                }
            }
        } else {
            let pair = evalDamageHessianExactAndSPD(alphaNodes: aNodes, uSub: uSub, mu: mu)
            hAlpha = pair.exact
            hAlphaSPD = pair.spd
        }

        return MonolithicHessianAndSPDBlocks3DOF(
            kU: kU,
            kUSPD: kUSPD,
            kUA: kUA,
            hAlpha: hAlpha,
            hAlphaSPD: hAlphaSPD
        )
    }

    // MARK: - Fast Multi-Core Parallel Energy+Gradient & Block-SPD Preconditioner (for L-BFGS)

    /// Lightweight energy + gradient output (zero Jacobian assembly, parallelized across CPU cores for large meshes).
    public struct GradientEval: Sendable {
        public let valid: Bool
        public let energy: Double
        public let force: Double
        public let gradient: [Double]
        public let elasticEnergy: Double
        public let fractureEnergy: Double
        public let substrateEnergy: Double
        public let normW2: Double
        public let geomCrackDensity: Double
        public let intactStress11: Double
        public let intactStress22: Double
        public let intactVonMises: Double
        public let intactStress11Std: Double
        public let intactStress22Std: Double
        public let intactVonMisesStd: Double
        public let intactAreaFraction: Double
    }

    /// Reports whether Metal GPU evaluation is supported for this model configuration and mesh size.
    public func gpuAccelerationStatus(
        minElements: Int = MetalComputeSupport.defaultMinElements
    ) -> (supported: Bool, reason: String) {
        if !MetalComputeSupport.isAvailable {
            return (false, "Metal device unavailable — auto CPU")
        }
        if mesh.elements.isEmpty || mesh.nFree <= 0 {
            return (false, "Empty mesh — auto CPU")
        }
        if material.split == .cubicNoTension {
            return (false, "Cubic No-Tension split — auto CPU")
        }
        if !damageLaw.supportsMetalGPU {
            return (false, "Custom formula — auto CPU")
        }
        if mesh.elements.count < minElements {
            return (false, "Mesh < \(minElements) elems — auto CPU")
        }
        return (true, "Metal GPU active · \(MetalComputeSupport.deviceName) (double-float)")
    }

    /// Evaluate exact energy `E(z; mu)` and gradient `grad E(z; mu)` with zero Jacobian assembly.
    /// Automatically uses multi-core `DispatchQueue.concurrentPerform` chunked assembly for `>= 512` elements
    /// so `64x64`–`1024x1024` Q1 meshes scale cleanly across Apple Silicon performance cores.
    public func evalEnergyAndGradient(
        zFree: [Double],
        mu: Double,
        substrateHistory: SubstratePlasticHistory? = nil,
        computeDiagnostics: Bool = true,
        useGPU: Bool = false,
        gpuMinElements: Int = MetalComputeSupport.defaultMinElements
    ) -> GradientEval {
        let nFree = mesh.nFree
        guard mu.isFinite, zFree.count == nFree, zFree.allSatisfy(\.isFinite) else {
            return GradientEval(valid: false, energy: .nan, force: .nan, gradient: [],
                                elasticEnergy: .nan, fractureEnergy: .nan, substrateEnergy: .nan, normW2: .nan, geomCrackDensity: .nan,
                                intactStress11: .nan, intactStress22: .nan,
                                intactVonMises: .nan, intactStress11Std: .nan, intactStress22Std: .nan, intactVonMisesStd: .nan,
                                intactAreaFraction: .nan)
        }

        let invCwEll = 1.0 / (damageLaw.cw * ell)
        let ellOverCw = ell / damageLaw.cw
        let nElems = mesh.elements.count

        // GPU fast path for non-diagnostic evaluations above element threshold (with seamless CPU overlap & fallback)
        if useGPU && !computeDiagnostics && nElems >= gpuMinElements && material.split != .cubicNoTension && damageLaw.supportsMetalGPU && MetalComputeSupport.isAvailable {
            if let gpuEval = gpuEvaluatorCache.getOrCreate({ MetalPhaseField3DEvaluator(model: self) }) {
                var gpuGrad = [Double](repeating: 0.0, count: nFree)
                var linShiftEnergy = 0.0
                var linShiftSigma = 0.0
                let subHistGPU = (usesPlasticSubstrateHistory && substrateHistory?.count == mesh.totalGaussPoints) ? substrateHistory : nil
                if let gpuRes = gpuEval.evaluate(
                    zFree: zFree,
                    mu: mu,
                    substrateHistory: subHistGPU,
                    gradAccum: &gpuGrad,
                    cpuOverlap: { gAccum in
                        let kConst = self.kConstCoupled.matVec(zFree)
                        gAccum.withUnsafeMutableBufferPointer { dst in
                            if let dPtr = dst.baseAddress, nFree > 0 {
                                kConst.withUnsafeBufferPointer { src in
                                    if let sPtr = src.baseAddress {
                                        vDSP_vaddD(dPtr, 1, sPtr, 1, dPtr, 1, vDSP_Length(nFree))
                                    }
                                }
                            }
                        }
                        if self.hasLinearWinklerShift {
                            var shiftDot = 0.0
                            for i in 0..<nFree where self.winklerShiftForceCoupled[i] != 0.0 {
                                let f = self.winklerShiftForceCoupled[i]
                                gAccum[i] += mu * f
                                shiftDot += zFree[i] * f
                            }
                            linShiftEnergy = mu * shiftDot + 0.5 * mu * mu * self.winklerShiftQuadCoeff
                            linShiftSigma = shiftDot + mu * self.winklerShiftQuadCoeff
                        }
                    }
                ) {
                    let eSubTot = gpuRes.energySub + linShiftEnergy
                    let sMacTot = gpuRes.sigmaMac + linShiftSigma
                    let eTot = gpuRes.energyElastic + gpuRes.energyFrac + eSubTot
                    if eTot.isFinite && sMacTot.isFinite && gpuGrad.allSatisfy(\.isFinite) {
                        return GradientEval(
                            valid: true,
                            energy: eTot,
                            force: sMacTot,
                            gradient: gpuGrad,
                            elasticEnergy: gpuRes.energyElastic,
                            fractureEnergy: gpuRes.energyFrac,
                            substrateEnergy: eSubTot,
                            normW2: 0.0,
                            geomCrackDensity: 0.0,
                            intactStress11: 0.0,
                            intactStress22: 0.0,
                            intactVonMises: 0.0,
                            intactStress11Std: 0.0,
                            intactStress22Std: 0.0,
                            intactVonMisesStd: 0.0,
                            intactAreaFraction: 0.0
                        )
                    }
                }
            }
        }

        // Constant linear stiffness contribution: kConstCoupled * zFree (+ linear Winkler shift)
        var grad = kConstCoupled.matVec(zFree)
        var linearShiftEnergy = 0.0
        var linearShiftSigma = 0.0
        if hasLinearWinklerShift {
            var shiftDot = 0.0
            for i in 0..<nFree where winklerShiftForceCoupled[i] != 0.0 {
                let f = winklerShiftForceCoupled[i]
                grad[i] += mu * f
                shiftDot += zFree[i] * f
            }
            linearShiftEnergy = mu * shiftDot + 0.5 * mu * mu * winklerShiftQuadCoeff
            linearShiftSigma = shiftDot + mu * winklerShiftQuadCoeff
        }

        let useParallel = nElems >= 512
        let nChunks = useParallel ? min(max(2, ProcessInfo.processInfo.activeProcessorCount), max(2, nElems / 128)) : 1
        let nlSub = hasNonlinearSubstrate
        let gpPerElem = mesh.gpPerElement
        let subHist = (usesPlasticSubstrateHistory && substrateHistory?.count == mesh.totalGaussPoints) ? substrateHistory : nil
        let tauY = substrateYieldStress
        let hardH = substrateHardeningH

        struct ChunkScalars: Sendable {
            var energyElastic: Double = 0.0
            var energyFrac: Double = 0.0
            var geomCrackDensity: Double = 0.0
            var energySub: Double = 0.0
            var sigmaMac: Double = 0.0
            var normW2: Double = 0.0
            var intactAcc = IntactStressAccumulator()
        }

        let evalChunk: @Sendable (Int, Int, UnsafeMutablePointer<Double>) -> ChunkScalars = { startIdx, endIdx, gLoc in
            var eEl = 0.0, eFr = 0.0, gCrk = 0.0, eSub = 0.0, sMac = 0.0, nW2 = 0.0
            var intactAcc = IntactStressAccumulator()
            let elems = self.mesh.elements
            let gcArr = self.gcElem
            let u1DOF = self.mesh.u1DOF
            let u2DOF = self.mesh.u2DOF
            let aDOF = self.mesh.alphaDOF
            let mat = self.material
            let usePoly = self.hasPolycrystalElasticContrast
            let grainMats = usePoly ? self.grainMaterials : [mat]
            let elemGrains = self.elemGrain
            let dLaw = self.damageLaw
            let kR = self.kRes
            let alphaTh = self.intactAlphaThreshold
            let kF = self.kFound
            let e011 = self.e0_11, e022 = self.e0_22, e0g12 = self.e0_g12
            let liftGPs = self.mesh.elemGPLiftingStrain
            let duGPs = self.mesh.elemGPInterfaceDeltaU0

            for ei in startIdx..<endIdx {
                let elem = elems[ei]
                let gcE = gcArr[ei]
                let gId = usePoly ? elemGrains[ei] : 0
                let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
                let u10 = u1DOF[n0] >= 0 ? zFree[u1DOF[n0]] : 0.0
                let u11 = u1DOF[n1] >= 0 ? zFree[u1DOF[n1]] : 0.0
                let u12 = u1DOF[n2] >= 0 ? zFree[u1DOF[n2]] : 0.0
                let u13 = (n3 >= 0 && u1DOF[n3] >= 0) ? zFree[u1DOF[n3]] : 0.0
                let u20 = u2DOF[n0] >= 0 ? zFree[u2DOF[n0]] : 0.0
                let u21 = u2DOF[n1] >= 0 ? zFree[u2DOF[n1]] : 0.0
                let u22 = u2DOF[n2] >= 0 ? zFree[u2DOF[n2]] : 0.0
                let u23 = (n3 >= 0 && u2DOF[n3] >= 0) ? zFree[u2DOF[n3]] : 0.0
                let a0 = zFree[aDOF[n0]], a1 = zFree[aDOF[n1]], a2 = zFree[aDOF[n2]], a3 = n3 >= 0 ? zFree[aDOF[n3]] : 0.0
                let m = elem.activeCoupledDOFs.count
                let gpBase = ei * gpPerElem

                for gIdx in 0..<elem.gaussPoints.count {
                    let gp = elem.gaussPoints[gIdx]
                    let wt = gp.weight
                    let w1Val = gp.n.0 * u10 + gp.n.1 * u11 + gp.n.2 * u12 + gp.n.3 * u13
                    let w2Val = gp.n.0 * u20 + gp.n.1 * u21 + gp.n.2 * u22 + gp.n.3 * u23
                    let w1x = gp.dNdx.0 * u10 + gp.dNdx.1 * u11 + gp.dNdx.2 * u12 + gp.dNdx.3 * u13
                    let w1y = gp.dNdy.0 * u10 + gp.dNdy.1 * u11 + gp.dNdy.2 * u12 + gp.dNdy.3 * u13
                    let w2x = gp.dNdx.0 * u20 + gp.dNdx.1 * u21 + gp.dNdx.2 * u22 + gp.dNdx.3 * u23
                    let w2y = gp.dNdy.0 * u20 + gp.dNdy.1 * u21 + gp.dNdy.2 * u22 + gp.dNdy.3 * u23

                    let aVal = gp.n.0 * a0 + gp.n.1 * a1 + gp.n.2 * a2 + gp.n.3 * a3
                    let ax = gp.dNdx.0 * a0 + gp.dNdx.1 * a1 + gp.dNdx.2 * a2 + gp.dNdx.3 * a3
                    let ay = gp.dNdy.0 * a0 + gp.dNdy.1 * a1 + gp.dNdy.2 * a2 + gp.dNdy.3 * a3

                    let baseE = (liftGPs != nil) ? liftGPs![gpBase + gIdx] : (e011, e022, e0g12)
                    let e11 = mu * baseE.0 + w1x
                    let e22 = mu * baseE.1 + w2y
                    let g12 = mu * baseE.2 + w1y + w2x
                    let matE = grainMats[gId]
                    let ev = matE.evaluate(e11: e11, e22: e22, g12: g12)
                    let gJ = dLaw.evalG(aVal)
                    let wJ = dLaw.evalW(aVal)
                    let gDeg = gJ.v + kR
                    let dgDeg = gJ.d1

                    let sig11 = gDeg * ev.sigPlus.0 + ev.sigMinus.0
                    let sig22 = gDeg * ev.sigPlus.1 + ev.sigMinus.1
                    let sig12 = gDeg * ev.sigPlus.2 + ev.sigMinus.2

                    eEl += wt * (gDeg * ev.psiPlus + ev.psiMinus)
                    let geomDens = invCwEll * wJ.v + ellOverCw * (ax * ax + ay * ay)
                    eFr += wt * (gcE * geomDens)
                    let wSq = w1Val * w1Val + w2Val * w2Val
                    if computeDiagnostics {
                        gCrk += wt * geomDens
                        nW2 += wt * wSq
                    }

                    var subT1 = 0.0, subT2 = 0.0
                    let flatGP = gpBase + gIdx
                    let du0 = (duGPs != nil) ? duGPs![flatGP] : (0.0, 0.0)
                    if nlSub {
                        let sRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                            w1: w1Val + mu * du0.0, w2: w2Val + mu * du0.1,
                            wp1: subHist?.wp1[flatGP] ?? 0.0,
                            wp2: subHist?.wp2[flatGP] ?? 0.0,
                            pOld: subHist?.p[flatGP] ?? 0.0,
                            kFound: kF, tauY: tauY, hardH: hardH
                        )
                        eSub += wt * sRes.energy
                        subT1 = sRes.t1; subT2 = sRes.t2
                        if duGPs != nil {
                            sMac += wt * (subT1 * du0.0 + subT2 * du0.1)
                        }
                    } else if kF > 0.0 {
                        eSub += wt * (0.5 * kF * wSq)
                    }
                    sMac += wt * (sig11 * baseE.0 + sig22 * baseE.1 + sig12 * baseE.2)
                    if computeDiagnostics && aVal < alphaTh {
                        let vm = matE.vonMisesStress(
                            e11: e11, e22: e22, g12: g12,
                            gDeg: gDeg, ev: ev, s11: sig11, s22: sig22, s12: sig12
                        )
                        intactAcc.add(weight: wt, s11: sig11, s22: sig22, vm: vm)
                    }

                    let dPsiDa = dgDeg * ev.psiPlus + gcE * invCwEll * wJ.d1
                    for a in 0..<m {
                        let dofA = elem.activeCoupledDOFs[a]
                        let slot = elem.activeCoupledSlots[a]
                        let comp = slot / 4
                        let corner = slot % 4
                        let dnx: Double
                        let dny: Double
                        let nv: Double
                        switch corner {
                        case 0: dnx = gp.dNdx.0; dny = gp.dNdy.0; nv = gp.n.0
                        case 1: dnx = gp.dNdx.1; dny = gp.dNdy.1; nv = gp.n.1
                        case 2: dnx = gp.dNdx.2; dny = gp.dNdy.2; nv = gp.n.2
                        default: dnx = gp.dNdx.3; dny = gp.dNdy.3; nv = gp.n.3
                        }
                        if comp == 0 {
                            var contrib = sig11 * dnx + sig12 * dny
                            if nlSub { contrib += subT1 * nv }
                            gLoc[dofA] += wt * contrib
                        } else if comp == 1 {
                            var contrib = sig22 * dny + sig12 * dnx
                            if nlSub { contrib += subT2 * nv }
                            gLoc[dofA] += wt * contrib
                        } else {
                            gLoc[dofA] += wt * (dPsiDa * nv)
                        }
                    }
                }
            }
            return ChunkScalars(
                energyElastic: eEl, energyFrac: eFr, geomCrackDensity: gCrk,
                energySub: eSub, sigmaMac: sMac, normW2: nW2,
                intactAcc: intactAcc
            )
        }

        var energyElastic = 0.0
        var energyFrac = 0.0
        var geomCrackDensity = 0.0
        var energySub = 0.0
        var sigmaMac = 0.0
        var normW2 = 0.0
        var intactAcc = IntactStressAccumulator()

        if nChunks == 1 {
            if nElems > 0 {
                let r = grad.withUnsafeMutableBufferPointer { gradBuf -> ChunkScalars in
                    guard let base = gradBuf.baseAddress else { return ChunkScalars() }
                    return evalChunk(0, nElems, base)
                }
                energyElastic = r.energyElastic
                energyFrac = r.energyFrac
                geomCrackDensity = r.geomCrackDensity
                energySub = r.energySub
                sigmaMac = r.sigmaMac
                normW2 = r.normW2
                intactAcc = r.intactAcc
            }
        } else {
            gradScratchPool.withScratch(count: nChunks * nFree) { scratchPtr in
                let chunkSize = (nElems + nChunks - 1) / nChunks
                let buf = UnsafeMutablePointer<ChunkScalars>.allocate(capacity: nChunks)
                buf.initialize(repeating: ChunkScalars(), count: nChunks)
                defer {
                    buf.deinitialize(count: nChunks)
                    buf.deallocate()
                }
                nonisolated(unsafe) let base = buf
                nonisolated(unsafe) let sPtr = scratchPtr
                DispatchQueue.concurrentPerform(iterations: nChunks) { c in
                    let s = c * chunkSize
                    let e = min(nElems, s + chunkSize)
                    let gOut = sPtr + c * nFree
                    vDSP_vclrD(gOut, 1, vDSP_Length(nFree))
                    if s < e {
                        (base + c).pointee = evalChunk(s, e, gOut)
                    }
                }
                parallelReduceChunks(scratch: scratchPtr, nChunks: nChunks, stride: nFree, into: &grad, offset: 0)
                for c in 0..<nChunks {
                    let r = (buf + c).pointee
                    energyElastic += r.energyElastic
                    energyFrac += r.energyFrac
                    geomCrackDensity += r.geomCrackDensity
                    energySub += r.energySub
                    sigmaMac += r.sigmaMac
                    normW2 += r.normW2
                    intactAcc.merge(r.intactAcc)
                }
            }
        }

        energySub += linearShiftEnergy
        sigmaMac += linearShiftSigma
        let totalEnergy = energyElastic + energyFrac + energySub
        let intactStats = intactAcc.finalize()
        guard totalEnergy.isFinite && sigmaMac.isFinite && grad.allSatisfy(\.isFinite) else {
            return GradientEval(valid: false, energy: .nan, force: .nan, gradient: [],
                                elasticEnergy: .nan, fractureEnergy: .nan, substrateEnergy: .nan, normW2: .nan, geomCrackDensity: .nan,
                                intactStress11: .nan, intactStress22: .nan,
                                intactVonMises: .nan, intactStress11Std: .nan, intactStress22Std: .nan, intactVonMisesStd: .nan,
                                intactAreaFraction: .nan)
        }
        return GradientEval(
            valid: true,
            energy: totalEnergy,
            force: sigmaMac,
            gradient: grad,
            elasticEnergy: energyElastic,
            fractureEnergy: energyFrac,
            substrateEnergy: energySub,
            normW2: normW2,
            geomCrackDensity: geomCrackDensity,
            intactStress11: intactStats.mean11,
            intactStress22: intactStats.mean22,
            intactVonMises: intactStats.meanVM,
            intactStress11Std: intactStats.std11,
            intactStress22Std: intactStats.std22,
            intactVonMisesStd: intactStats.stdVM,
            intactAreaFraction: intactStats.areaFraction
        )
    }

    /// Assemble the strictly SPD block-diagonal Hessian preconditioner `P = diag(K_uu, H_aa)` for MTM / Preconditioned L-BFGS.
    /// - When `undamaged == true`: builds the constant reference Hessian `K_uu(alpha = 0)` and Helmholtz damage operator
    ///   `H_aa^0 = (2 Gc / (cw ell)) M_alpha + (2 Gc ell / cw) L_alpha` (factored once at t = 0!).
    /// - When `undamaged == false`: builds the exact state-dependent SPD blocks `K_uu(z, mu)` and `H_aa(z, mu)` plus
    ///   optional Augmented-Lagrangian active diagonal weights `alphaDiagExtra[nd]` (`w_nd * gamma`).
    @inline(__always)
    internal func q4Val(_ t: (Double, Double, Double, Double), _ c: Int) -> Double {
        switch c {
        case 0: return t.0
        case 1: return t.1
        case 2: return t.2
        default: return t.3
        }
    }

    public func assembleDamagePreconditionerOnly(
        zFree: [Double],
        mu: Double,
        undamaged: Bool,
        alphaDiagExtra: [Double]? = nil
    ) -> SparseSymmetricCSC {
        let nU = mesh.nFreeU
        let nA = mesh.nNodes
        if undamaged {
            // Reference Helmholtz operator: strictly SPD for every damage law!
            var hVals = [Double](repeating: 0.0, count: mesh.patternAlpha.nnz)
            if let lW = lAlphaGcWeighted, let mW = mAlphaGcWeighted {
                let gradScale = (2.0 * ell) / damageLaw.cw
                let locScale = 2.0 / (damageLaw.cw * ell)
                let lVals = lW.values
                let mVals = mW.values
                for i in 0..<hVals.count {
                    hVals[i] = gradScale * lVals[i] + locScale * mVals[i]
                }
            } else {
                let fracGradCoeff = (2.0 * gc * ell) / damageLaw.cw
                let fracLocCoeff = (2.0 * gc) / (damageLaw.cw * ell)
                let lVals = mesh.LAlpha.values
                let mVals = mesh.MAlpha.values
                for i in 0..<hVals.count {
                    hVals[i] = fracGradCoeff * lVals[i] + fracLocCoeff * mVals[i]
                }
            }
            if let extra = alphaDiagExtra, extra.count == nA {
                for nd in 0..<nA where extra[nd] > 0.0 {
                    hVals[mesh.patternAlpha.diagOffsets[nd]] += extra[nd]
                }
            }
            return SparseSymmetricCSC(pattern: mesh.patternAlpha, values: hVals)
        } else {
            var uSub = [Double](repeating: 0.0, count: nU)
            for iu in 0..<nU { uSub[iu] = zFree[mesh.uSubToCoupled[iu]] }
            var aNodes = [Double](repeating: 0.0, count: nA)
            if zFree.count >= mesh.nFree {
                for nd in 0..<nA { aNodes[nd] = min(1.0, max(0.0, zFree[mesh.alphaNodeToCoupled[nd]])) }
            }
            return assembleDamagePreconditionerFromUSub(uSub: uSub, alphaNodes: aNodes, mu: mu, alphaDiagExtra: alphaDiagExtra)
        }
    }

    private func assembleDamagePreconditionerFromUSub(
        uSub: [Double],
        alphaNodes: [Double],
        mu: Double,
        alphaDiagExtra: [Double]?
    ) -> SparseSymmetricCSC {
        let nA = mesh.nNodes
        var hAlpha: SparseSymmetricCSC
        if damageLaw.isStandardQuadraticAT1OrAT2 {
            hAlpha = assembleDamageQuadraticSubproblem(uSub: uSub, mu: mu).H
            // Ensure AT1 Helmholtz block is strictly SPD even when psi+ == 0 at mu == 0 on Natural/Periodic meshes
            if pfKind == .at1 {
                for nd in 0..<nA {
                    hAlpha.values[mesh.patternAlpha.diagOffsets[nd]] += 1e-2 * at1LinearAlphaForce[nd]
                }
            }
        } else {
            hAlpha = evalDamageSubproblem(alphaNodes: alphaNodes, uSub: uSub, mu: mu, spdFloor: true).hessian
        }
        if let extra = alphaDiagExtra, extra.count == nA {
            for nd in 0..<nA where extra[nd] > 0.0 {
                hAlpha.values[mesh.patternAlpha.diagOffsets[nd]] += extra[nd]
            }
        }
        return hAlpha
    }

    public func assembleBlockSPDPreconditioner(
        zFree: [Double],
        mu: Double,
        undamaged: Bool,
        alphaDiagExtra: [Double]? = nil,
        substrateHistory: SubstratePlasticHistory? = nil
    ) -> (kU: SparseSymmetricCSC, hAlpha: SparseSymmetricCSC) {
        let nU = mesh.nFreeU
        let nA = mesh.nNodes
        if undamaged {
            let zeroU = [Double](repeating: 0.0, count: nU)
            let zeroA = [Double](repeating: 0.0, count: nA)
            let (_, kU, _) = evalDisplacementSubproblem(
                uSub: zeroU, alphaNodes: zeroA, mu: max(1e-3, abs(mu)),
                substrateHistory: nil, preconditionerFloor: true
            )
            let hAlpha = assembleDamagePreconditionerOnly(
                zFree: zFree, mu: mu, undamaged: true, alphaDiagExtra: alphaDiagExtra
            )
            return (kU, hAlpha)
        } else {
            var uSub = [Double](repeating: 0.0, count: nU)
            for iu in 0..<nU { uSub[iu] = zFree[mesh.uSubToCoupled[iu]] }
            var aNodes = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA {
                // Keep alpha clamped to [0, 1] inside preconditioner so K_uu stays strictly SPD
                aNodes[nd] = min(1.0, max(0.0, zFree[mesh.alphaNodeToCoupled[nd]]))
            }
            let (_, kU, _) = evalDisplacementSubproblem(
                uSub: uSub, alphaNodes: aNodes, mu: mu,
                substrateHistory: substrateHistory, preconditionerFloor: true
            )
            let hAlpha = assembleDamagePreconditionerFromUSub(
                uSub: uSub, alphaNodes: aNodes, mu: mu, alphaDiagExtra: alphaDiagExtra
            )
            return (kU, hAlpha)
        }
    }

    /// Build the immutable rectangular CSC sparsity pattern for the displacement–damage coupling block
    /// `K_uα` (`mesh.nFreeU × mesh.nNodes`), supporting both Q1 (`n3 >= 0`) and P1 Tri (`n3 < 0`),
    /// periodic `T²`/X/Y, and carved/cutout meshes without inflating `QuadMesh2D`.
    public func buildCouplingKuaPattern() -> SparseRectangularPattern {
        let nU = mesh.nFreeU
        let nA = mesh.nNodes
        let npe = mesh.nodesPerElement
        var elemEntries: [[(row: Int, col: Int)]] = []
        elemEntries.reserveCapacity(mesh.elements.count)
        for elem in mesh.elements {
            let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
            let mU = elem.activeUDOFs.count
            var entries: [(row: Int, col: Int)] = []
            entries.reserveCapacity(mU * npe)
            for a in 0..<mU {
                let row = elem.activeUDOFs[a]
                entries.append((row: row, col: n0))
                entries.append((row: row, col: n1))
                entries.append((row: row, col: n2))
                if npe > 3 && n3 >= 0 {
                    entries.append((row: row, col: n3))
                }
            }
            elemEntries.append(entries)
        }
        return SparseRectangularPattern(nRows: nU, nCols: nA, elementEntries: elemEntries)
    }

    /// Assemble the exact displacement–damage coupling block `K_uα(z, mu)` (`nFreeU × nNodes`)
    /// matching `evalState(..., needJac: true)` with nodal `alpha` clamped to `[0, 1]` identically to
    /// `assembleBlockSPDPreconditioner`. Always uses signed `mu` so compression (`mu < 0`) keeps exact signs.
    public func assembleCouplingBlockKua(
        pattern: SparseRectangularPattern,
        zFree: [Double],
        mu: Double
    ) -> SparseRectangularCSC {
        let nU = mesh.nFreeU
        let nA = mesh.nNodes
        var vals = [Double](repeating: 0.0, count: pattern.nnz)
        guard pattern.nRows == nU && pattern.nCols == nA && nU > 0 && nA > 0 && pattern.nnz > 0 else {
            return SparseRectangularCSC(pattern: pattern, values: vals)
        }

        var uSub = [Double](repeating: 0.0, count: nU)
        var aNodes = [Double](repeating: 0.0, count: nA)
        if zFree.count >= mesh.nFree {
            for iu in 0..<nU { uSub[iu] = zFree[mesh.uSubToCoupled[iu]] }
            for nd in 0..<nA {
                aNodes[nd] = min(1.0, max(0.0, zFree[mesh.alphaNodeToCoupled[nd]]))
            }
        }

        let npe = mesh.nodesPerElement
        let elemOffs = pattern.elemOffsets
        let elemScatter = pattern.elemScatter
        let law = damageLaw

        for ei in 0..<mesh.elements.count {
            let elem = mesh.elements[ei]
            let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
            let lU1 = (
                mesh.u1SubDOF[n0] >= 0 ? uSub[mesh.u1SubDOF[n0]] : 0.0,
                mesh.u1SubDOF[n1] >= 0 ? uSub[mesh.u1SubDOF[n1]] : 0.0,
                mesh.u1SubDOF[n2] >= 0 ? uSub[mesh.u1SubDOF[n2]] : 0.0,
                (n3 >= 0 && mesh.u1SubDOF[n3] >= 0) ? uSub[mesh.u1SubDOF[n3]] : 0.0
            )
            let lU2 = (
                mesh.u2SubDOF[n0] >= 0 ? uSub[mesh.u2SubDOF[n0]] : 0.0,
                mesh.u2SubDOF[n1] >= 0 ? uSub[mesh.u2SubDOF[n1]] : 0.0,
                mesh.u2SubDOF[n2] >= 0 ? uSub[mesh.u2SubDOF[n2]] : 0.0,
                (n3 >= 0 && mesh.u2SubDOF[n3] >= 0) ? uSub[mesh.u2SubDOF[n3]] : 0.0
            )
            let lA = (aNodes[n0], aNodes[n1], aNodes[n2], n3 >= 0 ? aNodes[n3] : 0.0)
            let mU = elem.activeUDOFs.count
            let elemOff = elemOffs[ei]
            let mat = elementMaterial(ei)

            for gIdx in 0..<elem.gaussPoints.count {
                let gp = elem.gaussPoints[gIdx]
                let wt = gp.weight
                let w1x = gp.dNdx.0 * lU1.0 + gp.dNdx.1 * lU1.1 + gp.dNdx.2 * lU1.2 + gp.dNdx.3 * lU1.3
                let w1y = gp.dNdy.0 * lU1.0 + gp.dNdy.1 * lU1.1 + gp.dNdy.2 * lU1.2 + gp.dNdy.3 * lU1.3
                let w2x = gp.dNdx.0 * lU2.0 + gp.dNdx.1 * lU2.1 + gp.dNdx.2 * lU2.2 + gp.dNdx.3 * lU2.3
                let w2y = gp.dNdy.0 * lU2.0 + gp.dNdy.1 * lU2.1 + gp.dNdy.2 * lU2.2 + gp.dNdy.3 * lU2.3
                let aVal = gp.n.0 * lA.0 + gp.n.1 * lA.1 + gp.n.2 * lA.2 + gp.n.3 * lA.3

                let baseE = baseStrainAtGP(elemIndex: ei, gpIndex: gIdx)
                let ev = mat.evaluate(
                    e11: mu * baseE.0 + w1x,
                    e22: mu * baseE.1 + w2y,
                    g12: mu * baseE.2 + w1y + w2x
                )
                let dgDeg = law.evalG(aVal).d1
                if dgDeg == 0.0 { continue }
                let scale = wt * dgDeg
                let s0 = ev.sigPlus.0
                let s1 = ev.sigPlus.1
                let s2 = ev.sigPlus.2

                for a in 0..<mU {
                    let slot = elem.activeUSlots[a]
                    let corner = slot % 4
                    let dnx: Double, dny: Double
                    switch corner {
                    case 0: dnx = gp.dNdx.0; dny = gp.dNdy.0
                    case 1: dnx = gp.dNdx.1; dny = gp.dNdy.1
                    case 2: dnx = gp.dNdx.2; dny = gp.dNdy.2
                    default: dnx = gp.dNdx.3; dny = gp.dNdy.3
                    }
                    let sPa: Double
                    if slot < 4 {
                        sPa = s0 * dnx + s2 * dny
                    } else {
                        sPa = s1 * dny + s2 * dnx
                    }
                    let cA = scale * sPa
                    let rowBase = elemOff + a * npe
                    vals[elemScatter[rowBase]] += cA * gp.n.0
                    vals[elemScatter[rowBase + 1]] += cA * gp.n.1
                    vals[elemScatter[rowBase + 2]] += cA * gp.n.2
                    if npe > 3 && n3 >= 0 {
                        vals[elemScatter[rowBase + 3]] += cA * gp.n.3
                    }
                }
            }
        }
        return SparseRectangularCSC(pattern: pattern, values: vals)
    }

    /// Build a lightweight `StateExtra` from a `GradientEval` without needing Jacobian assembly.
    public func stateExtra(from eval: GradientEval, zFree: [Double], mu: Double) -> StateExtra {
        let eHom = homogeneousEnergy(mu: mu)
        var maxA = -Double.infinity
        var minA = Double.infinity
        var meanA = 0.0
        for nd in 0..<mesh.nNodes {
            let a = zFree[mesh.alphaNodeToCoupled[nd]]
            if a > maxA { maxA = a }
            if a < minA { minA = a }
            meanA += a * mesh.nodalAreaWeights[nd]
        }
        let midNode = mesh.probeMidNode
        let leftNode = mesh.probeLeftNode
        let rightNode = mesh.probeRightNode
        let crackLen = eval.geomCrackDensity * mesh.area
        return StateExtra(
            eHom: eHom,
            dE: eval.energy - eHom,
            maxField: maxA.isFinite ? maxA : 0.0,
            minField: minA.isFinite ? minA : 0.0,
            phiL1: meanA,
            normL2: sqrt(max(0.0, eval.normW2)),
            fieldLeft: zFree[mesh.alphaNodeToCoupled[leftNode]],
            fieldRight: zFree[mesh.alphaNodeToCoupled[rightNode]],
            fieldMid: zFree[mesh.alphaNodeToCoupled[midNode]],
            lam: 1.0,
            p: mu,
            deviceForceP: eval.force,
            betaS: .nan,
            nuS: .nan,
            transverseNormL2: 0.0,
            maxDamage: maxA.isFinite ? maxA : 0.0,
            crackLength: crackLen,
            elasticEnergy: eval.elasticEnergy + eval.substrateEnergy,
            fractureEnergy: eval.fractureEnergy,
            filmStress: eval.force,
            intactStress11: eval.intactStress11,
            intactStress22: eval.intactStress22,
            intactVonMises: eval.intactVonMises,
            intactStress11Std: eval.intactStress11Std,
            intactStress22Std: eval.intactStress22Std,
            intactVonMisesStd: eval.intactVonMisesStd,
            intactAreaFraction: eval.intactAreaFraction
        )
    }

    // MARK: - 2D Field Snapshot for Metal FEM Renderer

    public func spatialSnapshot(wFree zFree: [Double], mu: Double) -> SpatialSnapshot {
        .field2D(fieldSnapshot2D(zFree: zFree, mu: mu))
    }

    public func fieldSnapshot2D(
        zFree: [Double],
        mu: Double,
        nodalSubstrateSlip: [Float]?,
        nodalSubstratePlasticStrain: [Float]?,
        nodalSubstrateVonMises: [Float]?
    ) -> FieldSnapshot2D {
        fieldSnapshot2D(zFree: zFree, mu: mu, nodalSubstrateSlip: nodalSubstrateSlip)
    }

    public func fieldSnapshot2D(
        zFree: [Double],
        mu: Double,
        nodalSubstrateSlip: [Float]? = nil
    ) -> FieldSnapshot2D {
        let zUse = (zFree.count == mesh.nFree) ? zFree : homogeneousState(mu: mu)

        if !mesh.isStructured {
            let nPts = mesh.nNodes
            let (w1N, w2N, aN) = mesh.extractNodalFields(zUse)
            let xc = mesh.xMin + 0.5 * mesh.lx
            let yc = mesh.yMin + 0.5 * mesh.ly
            let eBar11 = mu * e0_11
            let eBar22 = mu * e0_22
            let eBar12 = 0.5 * mu * e0_g12
            let u0_1Arr = mesh.u0_1
            let u0_2Arr = mesh.u0_2

            var u1N = [Double](repeating: 0.0, count: nPts)
            var u2N = [Double](repeating: 0.0, count: nPts)
            var wMag = [Double](repeating: 0.0, count: nPts)
            var uMag = [Double](repeating: 0.0, count: nPts)
            var maxAbsU1 = 0.0
            var maxAbsU2 = 0.0
            for nd in 0..<nPts {
                let u1: Double
                let u2: Double
                if let l1 = u0_1Arr, let l2 = u0_2Arr {
                    u1 = mu * l1[nd] + w1N[nd]
                    u2 = mu * l2[nd] + w2N[nd]
                } else {
                    let dx = mesh.nodeX[nd] - xc
                    let dy = mesh.nodeY[nd] - yc
                    u1 = eBar11 * dx + eBar12 * dy + w1N[nd]
                    u2 = eBar12 * dx + eBar22 * dy + w2N[nd]
                }
                u1N[nd] = u1
                u2N[nd] = u2
                maxAbsU1 = max(maxAbsU1, abs(u1))
                maxAbsU2 = max(maxAbsU2, abs(u2))
                wMag[nd] = hypot(w1N[nd], w2N[nd])
                uMag[nd] = hypot(u1, u2)
            }

            var vmNodeSum = [Double](repeating: 0.0, count: nPts)
            var psiNodeSum = [Double](repeating: 0.0, count: nPts)
            var nodeCounts = [Double](repeating: 0.0, count: nPts)

            let invNPE = 1.0 / Double(mesh.nodesPerElement)
            for ei in 0..<mesh.elements.count {
                let elem = mesh.elements[ei]
                let matE = elementMaterial(ei)
                let nds = elem.nodes
                let gx = elem.centroidGradX
                let gy = elem.centroidGradY
                let w1_3 = nds.3 >= 0 ? w1N[nds.3] : 0.0
                let w2_3 = nds.3 >= 0 ? w2N[nds.3] : 0.0
                let a_3 = nds.3 >= 0 ? aN[nds.3] : 0.0
                let w1x = gx.0 * w1N[nds.0] + gx.1 * w1N[nds.1] + gx.2 * w1N[nds.2] + gx.3 * w1_3
                let w1y = gy.0 * w1N[nds.0] + gy.1 * w1N[nds.1] + gy.2 * w1N[nds.2] + gy.3 * w1_3
                let w2x = gx.0 * w2N[nds.0] + gx.1 * w2N[nds.1] + gx.2 * w2N[nds.2] + gx.3 * w2_3
                let w2y = gy.0 * w2N[nds.0] + gy.1 * w2N[nds.1] + gy.2 * w2N[nds.2] + gy.3 * w2_3
                let aC = invNPE * (aN[nds.0] + aN[nds.1] + aN[nds.2] + a_3)

                let cE0_11: Double
                let cE0_22: Double
                let cE0_g12: Double
                if let l1 = u0_1Arr, let l2 = u0_2Arr {
                    let l1_3 = nds.3 >= 0 ? l1[nds.3] : 0.0
                    let l2_3 = nds.3 >= 0 ? l2[nds.3] : 0.0
                    cE0_11 = gx.0 * l1[nds.0] + gx.1 * l1[nds.1] + gx.2 * l1[nds.2] + gx.3 * l1_3
                    cE0_22 = gy.0 * l2[nds.0] + gy.1 * l2[nds.1] + gy.2 * l2[nds.2] + gy.3 * l2_3
                    let u1y0 = gy.0 * l1[nds.0] + gy.1 * l1[nds.1] + gy.2 * l1[nds.2] + gy.3 * l1_3
                    let u2x0 = gx.0 * l2[nds.0] + gx.1 * l2[nds.1] + gx.2 * l2[nds.2] + gx.3 * l2_3
                    cE0_g12 = u1y0 + u2x0
                } else {
                    cE0_11 = e0_11
                    cE0_22 = e0_22
                    cE0_g12 = e0_g12
                }
                let e11 = mu * cE0_11 + w1x
                let e22 = mu * cE0_22 + w2y
                let g12 = mu * cE0_g12 + w1y + w2x
                let ev = matE.evaluate(e11: e11, e22: e22, g12: g12)
                let gDeg = damageLaw.evalG(aC).v + kRes
                let s11 = gDeg * ev.sigPlus.0 + ev.sigMinus.0
                let s22 = gDeg * ev.sigPlus.1 + ev.sigMinus.1
                let s12 = gDeg * ev.sigPlus.2 + ev.sigMinus.2
                let vm = matE.vonMisesStress(e11: e11, e22: e22, g12: g12, gDeg: gDeg, ev: ev, s11: s11, s22: s22, s12: s12)

                vmNodeSum[nds.0] += vm; psiNodeSum[nds.0] += ev.psiPlus; nodeCounts[nds.0] += 1.0
                vmNodeSum[nds.1] += vm; psiNodeSum[nds.1] += ev.psiPlus; nodeCounts[nds.1] += 1.0
                vmNodeSum[nds.2] += vm; psiNodeSum[nds.2] += ev.psiPlus; nodeCounts[nds.2] += 1.0
                if nds.3 >= 0 { vmNodeSum[nds.3] += vm; psiNodeSum[nds.3] += ev.psiPlus; nodeCounts[nds.3] += 1.0 }
            }

            var vmN = [Double](repeating: 0.0, count: nPts)
            var psiN = [Double](repeating: 0.0, count: nPts)
            for nd in 0..<nPts {
                let c = max(1.0, nodeCounts[nd])
                vmN[nd] = vmNodeSum[nd] / c
                psiN[nd] = psiNodeSum[nd] / c
            }

            let slipGrid: [Double]?
            if hasNonlinearSubstrate {
                let slipNodes = (nodalSubstrateSlip?.count == nPts) ? nodalSubstrateSlip! : self.nodalSubstrateSlip(zFree: zUse, mu: mu, previous: nil)
                slipGrid = slipNodes.map(Double.init)
            } else {
                slipGrid = nil
            }

            var geomTag = String(format: "unstr_%d_%d_g%016llx", nPts, mesh.elements.count, mesh.geometryFingerprint)
            if mesh.meshJitter > 0.0 {
                geomTag += String(format: "_j%.4f_%llu", mesh.meshJitter, mesh.meshJitterSeed)
            }
            if mesh.hasGBSnap {
                geomTag += "_gbsnap"
            }
            if let pc = polycrystalStorage?.config {
                geomTag += "_p\(pc.grainCount)_\(pc.seed)_\(pc.orientationMode.rawValue)_\(Int(round(pc.minMisorientationDeg)))"
            }

            let dispX = mesh.displayVertexX ?? mesh.nodeX
            let dispY = mesh.displayVertexY ?? mesh.nodeY
            let dispCount = dispX.count
            let dispW1 = mesh.mapNodalToDisplay(w1N)
            let dispW2 = mesh.mapNodalToDisplay(w2N)
            let dispA = mesh.mapNodalToDisplay(aN)
            let dispVM = mesh.mapNodalToDisplay(vmN)
            let dispPsi = mesh.mapNodalToDisplay(psiN)
            let dispSlip = slipGrid.map { mesh.mapNodalToDisplay($0) }
            let dispU1: [Double]
            let dispU2: [Double]
            let dispWMag: [Double]
            let dispUMag: [Double]
            if dispCount == nPts && !mesh.hasPeriodicBC {
                dispU1 = u1N
                dispU2 = u2N
                dispWMag = wMag
                dispUMag = uMag
            } else {
                var du1 = [Double](repeating: 0.0, count: dispCount)
                var du2 = [Double](repeating: 0.0, count: dispCount)
                var dwm = [Double](repeating: 0.0, count: dispCount)
                var dum = [Double](repeating: 0.0, count: dispCount)
                maxAbsU1 = 0.0
                maxAbsU2 = 0.0
                for vi in 0..<dispCount {
                    let dx = dispX[vi] - xc
                    let dy = dispY[vi] - yc
                    let u1 = eBar11 * dx + eBar12 * dy + dispW1[vi]
                    let u2 = eBar12 * dx + eBar22 * dy + dispW2[vi]
                    du1[vi] = u1
                    du2[vi] = u2
                    maxAbsU1 = max(maxAbsU1, abs(u1))
                    maxAbsU2 = max(maxAbsU2, abs(u2))
                    dwm[vi] = hypot(dispW1[vi], dispW2[vi])
                    dum[vi] = hypot(u1, u2)
                }
                dispU1 = du1
                dispU2 = du2
                dispWMag = dwm
                dispUMag = dum
            }
            let dispGrainOrient = polycrystalAssignment.map { mesh.mapElementToDisplay($0.elemOrientation) }
            let dispGrainMod = polycrystalAssignment.map { mesh.mapElementToDisplay($0.elemBiaxialModulus) }
            let dispGrainID = polycrystalAssignment.map { mesh.mapElementIntToDisplay($0.elemGrainRowMajor) }
            let meshLabel: String = mesh.isTriangular
                ? (mesh.hasPeriodicBC ? "C⁰ P1 Tri Periodic" : "C⁰ P1 Tri Non-Uniform")
                : "C⁰ Q1 Unstructured"

            return FieldSnapshot2D(
                nx: mesh.nx,
                ny: mesh.ny,
                subdivisions: 1,
                lx: mesh.lx,
                ly: mesh.ly,
                xs: [mesh.xMin, mesh.xMin + mesh.lx],
                ys: [mesh.yMin, mesh.yMin + mesh.ly],
                w: dispWMag,
                u: dispUMag,
                gx: dispW1,
                gy: dispW2,
                gradNorm: dispWMag,
                minEllipticity: [Double](repeating: 1.0, count: dispCount),
                u1: dispU1,
                u2: dispU2,
                w1: dispW1,
                w2: dispW2,
                alpha: dispA,
                vonMises: dispVM,
                psiPlus: dispPsi,
                gcField: gcDisplayGrid,
                grainOrientation: dispGrainOrient,
                grainOrientationMode: polycrystalStorage?.config.orientationMode,
                grainModulus: dispGrainMod,
                grainID: dispGrainID,
                substrateSlip: dispSlip,
                vertexX: dispX,
                vertexY: dispY,
                quadIndices: mesh.isTriangular ? nil : mesh.quadIndices,
                triIndices: mesh.triIndices,
                boundaryEdges: mesh.boundaryEdges,
                xMin: mesh.xMin,
                yMin: mesh.yMin,
                maxAbsU1: maxAbsU1,
                maxAbsU2: maxAbsU2,
                meshKindLabel: meshLabel,
                meshGeometryTag: geomTag,
                periodicX: mesh.bcX == .periodic,
                periodicY: mesh.bcY == .periodic,
                pfEll: ell
            )
        }

        let gnx = mesh.nx + 1
        let gny = mesh.ny + 1
        let nPts = gnx * gny

        let xs = (0..<gnx).map { Double($0) * mesh.hx }
        let ys = (0..<gny).map { Double($0) * mesh.hy }
        let (w1G, w2G, aG) = mesh.extractDisplayGridFields(zUse)
        let explicitVerts: (vertexX: [Double], vertexY: [Double])? = mesh.hasPerturbedVertices
            ? mesh.extractDisplayGridCoordinates()
            : nil

        let xc = 0.5 * mesh.lx
        let yc = 0.5 * mesh.ly
        let eBar11 = mu * e0_11
        let eBar22 = mu * e0_22
        let eBar12 = 0.5 * mu * e0_g12

        var u1G = [Double](repeating: 0.0, count: nPts)
        var u2G = [Double](repeating: 0.0, count: nPts)
        var wMag = [Double](repeating: 0.0, count: nPts)
        var uMag = [Double](repeating: 0.0, count: nPts)
        var maxAbsU1 = 0.0
        var maxAbsU2 = 0.0
        for iy in 0..<gny {
            let row = iy * gnx
            for ix in 0..<gnx {
                let idx = row + ix
                let px = explicitVerts?.vertexX[idx] ?? xs[ix]
                let py = explicitVerts?.vertexY[idx] ?? ys[iy]
                let dx = px - xc
                let dy = py - yc
                let u1 = eBar11 * dx + eBar12 * dy + w1G[idx]
                let u2 = eBar12 * dx + eBar22 * dy + w2G[idx]
                u1G[idx] = u1
                u2G[idx] = u2
                let aU1 = abs(u1), aU2 = abs(u2)
                if aU1 > maxAbsU1 { maxAbsU1 = aU1 }
                if aU2 > maxAbsU2 { maxAbsU2 = aU2 }
                wMag[idx] = hypot(w1G[idx], w2G[idx])
                uMag[idx] = hypot(u1, u2)
            }
        }

        // Nodal area-averaged von Mises stress and psi+ across adjacent Q1 elements on unique nodes
        // (avoids one-sided stress averaging across periodic seams, includes exact plane-strain sigma_33,
        // and uses exact isoparametric centroid gradients on both uniform and jittered quads).
        var vmNodeSum = [Double](repeating: 0.0, count: mesh.nNodes)
        var psiNodeSum = [Double](repeating: 0.0, count: mesh.nNodes)
        var nodeCounts = [Double](repeating: 0.0, count: mesh.nNodes)

        for ei in 0..<mesh.elements.count {
            let elem = mesh.elements[ei]
            let matE = elementMaterial(ei)
            let r0 = elem.ey * gnx
            let r1 = (elem.ey + 1) * gnx
            let i00 = r0 + elem.ex
            let i10 = r0 + elem.ex + 1
            let i11 = r1 + elem.ex + 1
            let i01 = r1 + elem.ex

            let gx = elem.centroidGradX
            let gy = elem.centroidGradY
            let w1x = gx.0 * w1G[i00] + gx.1 * w1G[i10] + gx.2 * w1G[i11] + gx.3 * w1G[i01]
            let w1y = gy.0 * w1G[i00] + gy.1 * w1G[i10] + gy.2 * w1G[i11] + gy.3 * w1G[i01]
            let w2x = gx.0 * w2G[i00] + gx.1 * w2G[i10] + gx.2 * w2G[i11] + gx.3 * w2G[i01]
            let w2y = gy.0 * w2G[i00] + gy.1 * w2G[i10] + gy.2 * w2G[i11] + gy.3 * w2G[i01]
            let aC = 0.25 * (aG[i00] + aG[i10] + aG[i11] + aG[i01])

            let e11 = eBar11 + w1x
            let e22 = eBar22 + w2y
            let g12 = (2.0 * eBar12) + w1y + w2x
            let ev = matE.evaluate(e11: e11, e22: e22, g12: g12)
            let gDeg = damageLaw.evalG(aC).v + kRes
            let s11 = gDeg * ev.sigPlus.0 + ev.sigMinus.0
            let s22 = gDeg * ev.sigPlus.1 + ev.sigMinus.1
            let s12 = gDeg * ev.sigPlus.2 + ev.sigMinus.2
            let vm = matE.vonMisesStress(
                e11: e11, e22: e22, g12: g12,
                gDeg: gDeg, ev: ev, s11: s11, s22: s22, s12: s12
            )

            let nds = elem.nodes
            vmNodeSum[nds.0] += vm; psiNodeSum[nds.0] += ev.psiPlus; nodeCounts[nds.0] += 1.0
            vmNodeSum[nds.1] += vm; psiNodeSum[nds.1] += ev.psiPlus; nodeCounts[nds.1] += 1.0
            vmNodeSum[nds.2] += vm; psiNodeSum[nds.2] += ev.psiPlus; nodeCounts[nds.2] += 1.0
            vmNodeSum[nds.3] += vm; psiNodeSum[nds.3] += ev.psiPlus; nodeCounts[nds.3] += 1.0
        }
        var vmG = [Double](repeating: 0.0, count: nPts)
        var psiG = [Double](repeating: 0.0, count: nPts)
        for iy in 0..<gny {
            let uy = (mesh.bcY == .periodic) ? (iy % mesh.nNodeY) : iy
            let row = iy * gnx
            for ix in 0..<gnx {
                let ux = (mesh.bcX == .periodic) ? (ix % mesh.nNodeX) : ix
                let nd = ux * mesh.nNodeY + uy
                let c = max(1.0, nodeCounts[nd])
                vmG[row + ix] = vmNodeSum[nd] / c
                psiG[row + ix] = psiNodeSum[nd] / c
            }
        }

        var meshLabel: String
        if mesh.meshJitter > 0.0 {
            meshLabel = String(format: "C⁰ Q1 Jitter %.0f%%", mesh.meshJitter * 100.0)
        } else {
            meshLabel = "C⁰ Q1 FEM"
        }
        if mesh.hasGBSnap {
            meshLabel += "+GB"
        }
        var geomTag = mesh.meshJitter > 0.0
            ? String(format: "j%.4f_%llu", mesh.meshJitter, mesh.meshJitterSeed)
            : ""
        if mesh.hasPerturbedVertices || mesh.hasCustomLifting {
            geomTag += String(format: "_g%016llx", mesh.geometryFingerprint)
        }
        if mesh.hasGBSnap {
            geomTag += "_gbsnap"
        }
        if let pc = polycrystalStorage?.config {
            geomTag += "_p\(pc.grainCount)_\(pc.seed)_\(pc.orientationMode.rawValue)_\(Int(round(pc.minMisorientationDeg)))"
        }

        let slipGrid: [Double]?
        if hasNonlinearSubstrate {
            let slipNodes: [Float]
            if let provided = nodalSubstrateSlip, provided.count == mesh.nNodes {
                slipNodes = provided
            } else {
                slipNodes = self.nodalSubstrateSlip(zFree: zUse, mu: mu, previous: nil)
            }
            var sG = [Double](repeating: 0.0, count: nPts)
            for iy in 0..<gny {
                let uy = (mesh.bcY == .periodic) ? (iy % mesh.nNodeY) : iy
                let row = iy * gnx
                for ix in 0..<gnx {
                    let ux = (mesh.bcX == .periodic) ? (ix % mesh.nNodeX) : ix
                    let nd = ux * mesh.nNodeY + uy
                    sG[row + ix] = Double(slipNodes[nd])
                }
            }
            slipGrid = sG
        } else {
            slipGrid = nil
        }

        // Fill base gx/gy with w1/w2 so the Metal quiver pass renders displacement fluctuation vectors
        return FieldSnapshot2D(
            nx: mesh.nx,
            ny: mesh.ny,
            subdivisions: 1,
            lx: mesh.lx,
            ly: mesh.ly,
            xs: xs,
            ys: ys,
            w: wMag,
            u: uMag,
            gx: w1G,
            gy: w2G,
            gradNorm: wMag,
            minEllipticity: [Double](repeating: 1.0, count: nPts),
            u1: u1G,
            u2: u2G,
            w1: w1G,
            w2: w2G,
            alpha: aG,
            vonMises: vmG,
            psiPlus: psiG,
            gcField: gcDisplayGrid,
            grainOrientation: polycrystalAssignment?.elemOrientation,
            grainOrientationMode: polycrystalStorage?.config.orientationMode,
            grainModulus: polycrystalAssignment?.elemBiaxialModulus,
            grainID: polycrystalAssignment?.elemGrainRowMajor,
            substrateSlip: slipGrid,
            vertexX: explicitVerts?.vertexX,
            vertexY: explicitVerts?.vertexY,
            maxAbsU1: maxAbsU1,
            maxAbsU2: maxAbsU2,
            meshKindLabel: meshLabel,
            meshGeometryTag: geomTag,
            periodicX: mesh.isStructured && mesh.bcX == .periodic,
            periodicY: mesh.isStructured && mesh.bcY == .periodic,
            pfEll: ell
        )
    }

    /// Map a nodal scalar field (`count == mesh.nNodes`, e.g. conic mode `delta_alpha* >= 0`)
    /// onto the `(mesh.nx + 1) * (mesh.ny + 1)` display grid with exact periodic seam wraparound.
    public func extractAlphaDisplayGrid(_ alphaNodes: [Double]) -> [Double] {
        guard mesh.isStructured else {
            let safe = alphaNodes.count == mesh.nNodes ? alphaNodes : [Double](repeating: 0.0, count: mesh.nNodes)
            return mesh.mapNodalToDisplay(safe)
        }
        let gnx = mesh.nx + 1
        let gny = mesh.ny + 1
        var out = [Double](repeating: 0.0, count: gnx * gny)
        guard alphaNodes.count == mesh.nNodes else { return out }
        for iy in 0..<gny {
            let uy = (mesh.bcY == .periodic) ? (iy % mesh.nNodeY) : iy
            let row = iy * gnx
            for ix in 0..<gnx {
                let ux = (mesh.bcX == .periodic) ? (ix % mesh.nNodeX) : ix
                let nd = ux * mesh.nNodeY + uy
                out[row + ix] = alphaNodes[nd]
            }
        }
        return out
    }
}
