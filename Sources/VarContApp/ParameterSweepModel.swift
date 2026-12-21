import Foundation
import VarContCore

// MARK: - Sweep Modes & Values

public enum SweepMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case sweep1D = "1D Sweep"
    case grid2D = "2D Grid"
    case seedEnsemble = "Ensemble"
    case customTable = "Custom"

    public var id: String { rawValue }
}

public enum SweepParamValue: Codable, Equatable, Hashable, Sendable {
    case double(Double)
    case int(Int)
    case string(String)

    public static func safeInt(_ d: Double) -> Int {
        guard d.isFinite else { return 0 }
        let clamped = min(Double(Int32.max), max(Double(Int32.min), d.rounded()))
        return Int(clamped)
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let d): return d
        case .int(let i): return Double(i)
        case .string(let s): return Double(s)
        }
    }

    public var intValue: Int? {
        switch self {
        case .int(let i): return i
        case .double(let d): return d.isFinite ? Self.safeInt(d) : nil
        case .string(let s):
            if let i = Int(s) { return i }
            if let d = Double(s), d.isFinite { return Self.safeInt(d) }
            return nil
        }
    }

    public var displayString: String {
        switch self {
        case .double(let d): return SweepCSVFormatter.formatDouble(d)
        case .int(let i): return String(i)
        case .string(let s): return s
        }
    }
}

public enum SweepParameterValueKind: Equatable, Sendable {
    case float
    case integer
    case categorical([String])
}

// MARK: - Strongly-Typed Parameter Registry

public enum SweepParameterID: Hashable, Codable, Sendable {
    // Shared
    case lam1
    case lam2
    case muMin
    case muMax

    // 2D Phase-Field (2D pfYoungE is intentionally excluded because Studio normalizes E_f = 1.0)
    case pfEll
    case pfGc
    case pfPoissonNu
    case pfKRes
    case pfLx
    case pfLy
    case pfNx
    case pfNy
    case pfKind
    case pfDamageLawKind
    case pfSplit
    case pfSolverMode
    case pfBordenS
    case pfWuSigmaC
    case pfLorentzPsiC
    case pfLorentzM
    case pfLorentzP
    case pfCubicTextureF
    case pfCubicAngleDeg
    case pfSubstrateYieldStress
    case pfSubstrateHardeningH
    case pfSubYoungE
    case pfSubPoissonNu
    case pfSubThicknessRatio
    case pfSubYieldStress
    case pfSubHardeningH
    case pfThicknessHf
    case pfOOPKPerp
    case pfOOPCohesiveGamma
    case pfGcDisorderSigma
    case pfGcCorrelationLength
    case pfGcDisorderSeed
    case pfPinholeCount
    case pfPinholeRadius
    case pfPinholeSeed
    case pfPolycrystalGrainCount
    case pfPolycrystalGBRatio
    case pfPolycrystalSeed
    case pfMeshJitter
    case pfMeshJitterSeed
    case pfLBFGSNoiseAmp
    case pfLBFGSNoiseSeed
    case pfLBFGSLoadSteps

    // 1D Phase-Field
    case pf1DEll
    case pf1DGc
    case pf1DYoungE
    case pf1DLengthL
    case pf1DNe
    case pf1DKRes
    case pf1DKind
    case pf1DSplit
    case pf1DSolverMode
    case pf1DDamageLawKind
    case pf1DBordenS
    case pf1DWuSigmaC
    case pf1DLorentzPsiC
    case pf1DLorentzM
    case pf1DLorentzP
    case pf1DInterfaceYieldStress
    case pf1DInterfaceHardeningH
    case pf1DSubYoungE
    case pf1DSubThicknessRatio
    case pf1DSubYieldStress
    case pf1DSubHardeningH
    case pf1DGcDisorderSigma
    case pf1DGcCorrelationLength
    case pf1DGcDisorderSeed

    // 1D Elastic / Eulerian
    case alpha
    case cSym
    case twoWellA
    case ne
    case oneDSolverMode
    case oneDLBFGSLoadSteps
    case oneDLBFGSNoiseAmp

    // 2D Scalar Elasticity
    case couplingC2D
    case muY2D
    case loadingThetaDeg2D
    case lx2D
    case ly2D
    case nx2D
    case ny2D

    // Dynamic custom formula parameters
    case customDamageParam(String)
    case customDamage1DParam(String)
    case customPotential1DParam(String)
    case customPotential2DParam(String)

    public var isSeedTarget: Bool {
        switch self {
        case .pfGcDisorderSeed, .pfPolycrystalSeed, .pfMeshJitterSeed,
             .pfPinholeSeed, .pfLBFGSNoiseSeed, .pf1DGcDisorderSeed:
            return true
        default:
            return false
        }
    }

    public var isCategorical: Bool {
        switch self {
        case .pfKind, .pfDamageLawKind, .pfSplit, .pfSolverMode,
             .pf1DKind, .pf1DSplit, .pf1DSolverMode, .pf1DDamageLawKind,
             .oneDSolverMode:
            return true
        default:
            return false
        }
    }

    public var stableKey: String {
        switch self {
        case .lam1: return "lam1"
        case .lam2: return "lam2"
        case .muMin: return "muMin"
        case .muMax: return "muMax"
        case .pfEll: return "ell"
        case .pfGc: return "Gc"
        case .pfPoissonNu: return "nu"
        case .pfKRes: return "k_res"
        case .pfLx: return "Lx"
        case .pfLy: return "Ly"
        case .pfNx: return "Nx"
        case .pfNy: return "Ny"
        case .pfKind: return "pf_kind"
        case .pfDamageLawKind: return "damage_law"
        case .pfSplit: return "energy_split"
        case .pfSolverMode: return "solver_mode"
        case .pfBordenS: return "borden_s"
        case .pfWuSigmaC: return "wu_sigma_c"
        case .pfLorentzPsiC: return "lorentz_psi_c"
        case .pfLorentzM: return "lorentz_m"
        case .pfLorentzP: return "lorentz_p"
        case .pfCubicTextureF: return "cubic_f"
        case .pfCubicAngleDeg: return "cubic_phi_deg"
        case .pfSubstrateYieldStress: return "int_tau_y"
        case .pfSubstrateHardeningH: return "int_H"
        case .pfSubYoungE: return "sub_E"
        case .pfSubPoissonNu: return "sub_nu"
        case .pfSubThicknessRatio: return "hs_over_hf"
        case .pfSubYieldStress: return "sub_sigma_y"
        case .pfSubHardeningH: return "sub_H"
        case .pfThicknessHf: return "h_f"
        case .pfOOPKPerp: return "k_perp"
        case .pfOOPCohesiveGamma: return "gamma_coh"
        case .pfGcDisorderSigma: return "Gc_sigma"
        case .pfGcCorrelationLength: return "Gc_xi"
        case .pfGcDisorderSeed: return "Gc_seed"
        case .pfPinholeCount: return "pinhole_count"
        case .pfPinholeRadius: return "pinhole_radius"
        case .pfPinholeSeed: return "pinhole_seed"
        case .pfPolycrystalGrainCount: return "grain_count"
        case .pfPolycrystalGBRatio: return "gb_toughness_ratio"
        case .pfPolycrystalSeed: return "polycrystal_seed"
        case .pfMeshJitter: return "mesh_jitter"
        case .pfMeshJitterSeed: return "mesh_jitter_seed"
        case .pfLBFGSNoiseAmp: return "noise_amp"
        case .pfLBFGSNoiseSeed: return "noise_seed"
        case .pfLBFGSLoadSteps: return "load_steps"
        case .pf1DEll: return "ell_1d"
        case .pf1DGc: return "Gc_1d"
        case .pf1DYoungE: return "E_1d"
        case .pf1DLengthL: return "L_1d"
        case .pf1DNe: return "ne_1d"
        case .pf1DKRes: return "k_res_1d"
        case .pf1DKind: return "pf1d_kind"
        case .pf1DSplit: return "pf1d_split"
        case .pf1DSolverMode: return "solver_mode_1d"
        case .pf1DDamageLawKind: return "damage_law_1d"
        case .pf1DBordenS: return "borden_s_1d"
        case .pf1DWuSigmaC: return "wu_sigma_c_1d"
        case .pf1DLorentzPsiC: return "lorentz_psi_c_1d"
        case .pf1DLorentzM: return "lorentz_m_1d"
        case .pf1DLorentzP: return "lorentz_p_1d"
        case .pf1DInterfaceYieldStress: return "int_tau_y_1d"
        case .pf1DInterfaceHardeningH: return "int_H_1d"
        case .pf1DSubYoungE: return "sub_E_1d"
        case .pf1DSubThicknessRatio: return "hs_over_hf_1d"
        case .pf1DSubYieldStress: return "sub_sigma_y_1d"
        case .pf1DSubHardeningH: return "sub_H_1d"
        case .pf1DGcDisorderSigma: return "Gc_sigma_1d"
        case .pf1DGcCorrelationLength: return "Gc_xi_1d"
        case .pf1DGcDisorderSeed: return "Gc_seed_1d"
        case .alpha: return "alpha"
        case .cSym: return "c_sym"
        case .twoWellA: return "two_well_a"
        case .ne: return "ne"
        case .oneDSolverMode: return "oned_solver_mode"
        case .oneDLBFGSLoadSteps: return "oned_load_steps"
        case .oneDLBFGSNoiseAmp: return "oned_noise_amp"
        case .couplingC2D: return "coupling_c"
        case .muY2D: return "mu_y"
        case .loadingThetaDeg2D: return "theta_deg"
        case .lx2D: return "Lx_2d"
        case .ly2D: return "Ly_2d"
        case .nx2D: return "Nx_2d"
        case .ny2D: return "Ny_2d"
        case .customDamageParam(let k): return "law_\(k)"
        case .customDamage1DParam(let k): return "law1d_\(k)"
        case .customPotential1DParam(let k): return "pot1d_\(k)"
        case .customPotential2DParam(let k): return "pot2d_\(k)"
        }
    }
}

public struct SweepParameterDescriptor: Identifiable, Sendable {
    public let id: SweepParameterID
    public let displayName: String
    public let symbol: String
    public let valueKind: SweepParameterValueKind
    public let defaultLog: Bool

    public var isInteger: Bool { valueKind == .integer }
    public var isCategorical: Bool {
        if case .categorical = valueKind { return true }
        return false
    }

    public init(
        id: SweepParameterID,
        displayName: String,
        symbol: String,
        valueKind: SweepParameterValueKind = .float,
        defaultLog: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.symbol = symbol
        self.valueKind = valueKind
        self.defaultLog = defaultLog
    }
}

// MARK: - Parameter Catalog & Safe Mutators

public enum SweepParameterCatalog {
    public static func availableParameters(
        for cfg: SimulationModelConfig,
        includeCategorical: Bool = false
    ) -> [SweepParameterDescriptor] {
        var list: [SweepParameterDescriptor] = []

        switch cfg.formulation {
        case .phaseField2D:
            let law = cfg.pfDamageLaw ?? .standardQuadratic
            let oop = cfg.pfOutOfPlane ?? OutOfPlanePlateConfig2D()
            let oopOn = oop.enabled
            let polyOn = (cfg.pfPolycrystal?.enabled == true)
            let customGeomOn = (cfg.pfGeometry?.enabled == true)
            let bilayerOn = (cfg.useElasticFoundation && cfg.pfUseBilayerSubstrate)
            let hasLoadSteps = (cfg.pfSolverMode == .quasiStaticLBFGS || cfg.pfSolverMode == .newtonTR || cfg.pf2DRequiresIrreversibility || cfg.pfIrreversible || bilayerOn || oopOn)

            list.append(SweepParameterDescriptor(id: .pfGc, displayName: "Toughness G_c", symbol: "G_c"))
            list.append(SweepParameterDescriptor(id: .pfEll, displayName: "Length scale ℓ", symbol: "ℓ"))
            if cfg.useElasticFoundation {
                list.append(SweepParameterDescriptor(id: .lam2, displayName: "Substrate scale λ₂", symbol: "λ₂"))
            }
            if cfg.pfSplit == .isotropic || cfg.pfSplit == .amor || cfg.pfSplit == .miehe {
                list.append(SweepParameterDescriptor(id: .pfPoissonNu, displayName: "Poisson's ratio ν", symbol: "ν"))
            } else {
                list.append(SweepParameterDescriptor(id: .pfCubicTextureF, displayName: "Cubic texture f", symbol: "f"))
                if !polyOn {
                    list.append(SweepParameterDescriptor(id: .pfCubicAngleDeg, displayName: "Cubic angle φ (°)", symbol: "φ"))
                }
            }
            list.append(SweepParameterDescriptor(id: .pfKRes, displayName: "Residual stiffness k_res", symbol: "k_res", defaultLog: true))
            list.append(SweepParameterDescriptor(id: .pfLx, displayName: "Domain Lx", symbol: "L_x"))
            list.append(SweepParameterDescriptor(id: .pfLy, displayName: "Domain Ly", symbol: "L_y"))
            list.append(SweepParameterDescriptor(id: .pfNx, displayName: "Mesh Nx", symbol: "N_x", valueKind: .integer))
            list.append(SweepParameterDescriptor(id: .pfNy, displayName: "Mesh Ny", symbol: "N_y", valueKind: .integer))
            list.append(SweepParameterDescriptor(id: .muMin, displayName: "Min load μ_min", symbol: "μ_min"))
            list.append(SweepParameterDescriptor(id: .muMax, displayName: "Max load μ_max", symbol: "μ_max"))
            if hasLoadSteps {
                list.append(SweepParameterDescriptor(id: .pfLBFGSLoadSteps, displayName: "Load steps", symbol: "N_step", valueKind: .integer))
            }

            // Damage law parameters
            switch law.kind {
            case .bordenCubic:
                list.append(SweepParameterDescriptor(id: .pfBordenS, displayName: "Borden slope s", symbol: "s"))
            case .wuPFCZM:
                list.append(SweepParameterDescriptor(id: .pfWuSigmaC, displayName: "Wu strength σ_c", symbol: "σ_c"))
            case .lorentzHuDolbow:
                if law.lorentzMode == .physicalPsiC {
                    list.append(SweepParameterDescriptor(id: .pfLorentzPsiC, displayName: "Critical energy ψ_c", symbol: "ψ_c"))
                } else {
                    list.append(SweepParameterDescriptor(id: .pfLorentzM, displayName: "Lorentz slope m", symbol: "m"))
                }
                list.append(SweepParameterDescriptor(id: .pfLorentzP, displayName: "Lorentz shape p", symbol: "p"))
            case .custom:
                for p in law.customParameters {
                    let trimmed = p.name.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty {
                        list.append(SweepParameterDescriptor(id: .customDamageParam(trimmed), displayName: "Law param \(trimmed)", symbol: trimmed))
                    }
                }
            case .standardQuadratic, .kklQuartic:
                break
            }

            // Interface plasticity
            if cfg.useElasticFoundation && cfg.pfSubstratePlasticity != .linearElastic {
                list.append(SweepParameterDescriptor(id: .pfSubstrateYieldStress, displayName: "Interface yield τ_y", symbol: "τ_y"))
                list.append(SweepParameterDescriptor(id: .pfSubstrateHardeningH, displayName: "Interface hardening H_i", symbol: "H_i"))
            }

            // Bilayer substrate
            if bilayerOn {
                list.append(SweepParameterDescriptor(id: .pfSubYoungE, displayName: "Substrate Young's E_s", symbol: "E_s"))
                list.append(SweepParameterDescriptor(id: .pfSubPoissonNu, displayName: "Substrate Poisson ν_s", symbol: "ν_s"))
                list.append(SweepParameterDescriptor(id: .pfSubThicknessRatio, displayName: "Thickness ratio h_s/h_f", symbol: "h_s/h_f"))
                if cfg.pfSubLaw == .elastoplasticJ2 {
                    list.append(SweepParameterDescriptor(id: .pfSubYieldStress, displayName: "Substrate yield σ_y", symbol: "σ_y"))
                    list.append(SweepParameterDescriptor(id: .pfSubHardeningH, displayName: "Substrate hardening H_s", symbol: "H_s"))
                }
            }

            // Out-of-plane buckling
            if oopOn {
                list.append(SweepParameterDescriptor(id: .pfThicknessHf, displayName: "Film thickness h_f", symbol: "h_f"))
                if oop.foundationKind != .none {
                    list.append(SweepParameterDescriptor(id: .pfOOPKPerp, displayName: "Out-of-plane stiffness k_⊥", symbol: "k_⊥"))
                }
                if oop.foundationKind == .unilateralCohesiveDelam {
                    list.append(SweepParameterDescriptor(id: .pfOOPCohesiveGamma, displayName: "Cohesive energy γ_coh", symbol: "γ_coh"))
                }
            }

            // Stochastic / microstructure
            if cfg.pfUseGcDisorder {
                list.append(SweepParameterDescriptor(id: .pfGcDisorderSigma, displayName: "G_c disorder σ_G", symbol: "σ_G"))
                list.append(SweepParameterDescriptor(id: .pfGcCorrelationLength, displayName: "G_c corr. length ξ_G", symbol: "ξ_G"))
                list.append(SweepParameterDescriptor(id: .pfGcDisorderSeed, displayName: "G_c disorder seed", symbol: "seed_G", valueKind: .integer))
            }
            if !customGeomOn && cfg.pfNotchKind == .randomPinholes {
                list.append(SweepParameterDescriptor(id: .pfPinholeCount, displayName: "Pinhole count", symbol: "N_pin", valueKind: .integer))
                list.append(SweepParameterDescriptor(id: .pfPinholeRadius, displayName: "Pinhole radius", symbol: "r_pin"))
                list.append(SweepParameterDescriptor(id: .pfPinholeSeed, displayName: "Pinhole seed", symbol: "seed_pin", valueKind: .integer))
            }
            if polyOn {
                list.append(SweepParameterDescriptor(id: .pfPolycrystalGrainCount, displayName: "Grain count", symbol: "N_g", valueKind: .integer))
                list.append(SweepParameterDescriptor(id: .pfPolycrystalGBRatio, displayName: "GB toughness ratio ρ", symbol: "ρ_GB"))
                list.append(SweepParameterDescriptor(id: .pfPolycrystalSeed, displayName: "Polycrystal seed", symbol: "seed_poly", valueKind: .integer))
            }
            if cfg.pfUseMeshJitter {
                list.append(SweepParameterDescriptor(id: .pfMeshJitter, displayName: "Mesh jitter", symbol: "jitter"))
                list.append(SweepParameterDescriptor(id: .pfMeshJitterSeed, displayName: "Mesh jitter seed", symbol: "seed_jit", valueKind: .integer))
            }
            if cfg.pfSolverMode == .quasiStaticLBFGS || cfg.pfSolverMode == .newtonTR || oopOn {
                let noiseLabel = (cfg.pfSolverMode == .newtonTR && !oopOn) ? "Init noise amp" : "L-BFGS noise amp"
                let seedLabel = (cfg.pfSolverMode == .newtonTR && !oopOn) ? "Init noise seed" : "L-BFGS noise seed"
                list.append(SweepParameterDescriptor(id: .pfLBFGSNoiseAmp, displayName: noiseLabel, symbol: "ε_noise"))
                if cfg.pfLBFGSNoiseAmp > 0 {
                    list.append(SweepParameterDescriptor(id: .pfLBFGSNoiseSeed, displayName: seedLabel, symbol: "seed_noise", valueKind: .integer))
                }
            }

            if includeCategorical {
                if !law.overridesDissipation {
                    list.append(SweepParameterDescriptor(
                        id: .pfKind,
                        displayName: "Dissipation model",
                        symbol: "AT",
                        valueKind: .categorical(PhaseFieldModelKind.allCases.map(\.rawValue))
                    ))
                }
                list.append(SweepParameterDescriptor(
                    id: .pfDamageLawKind,
                    displayName: "Damage law",
                    symbol: "law",
                    valueKind: .categorical(PhaseFieldDamageLawKind.allCases.map(\.rawValue))
                ))
                list.append(SweepParameterDescriptor(
                    id: .pfSplit,
                    displayName: "Energy split",
                    symbol: "split",
                    valueKind: .categorical(ElasticEnergySplit.allCases.map(\.rawValue))
                ))
                if !oopOn {
                    list.append(SweepParameterDescriptor(
                        id: .pfSolverMode,
                        displayName: "Solver mode",
                        symbol: "solver",
                        valueKind: .categorical(PhaseFieldSolverMode.allCases.map(\.rawValue))
                    ))
                }
            }

        case .phaseField1D:
            let law = cfg.pf1DDamageLaw ?? .standardQuadratic
            let effSolver = cfg.effectivePF1DSolverMode
            let hasLoadSteps = (effSolver == .quasiStaticLBFGS || cfg.pf1DRequiresIrreversibility || cfg.pf1DIrreversible || cfg.pf1DRequiresLBFGS)

            list.append(SweepParameterDescriptor(id: .pf1DGc, displayName: "Toughness G_c", symbol: "G_c"))
            list.append(SweepParameterDescriptor(id: .pf1DEll, displayName: "Length scale ℓ", symbol: "ℓ"))
            list.append(SweepParameterDescriptor(id: .pf1DYoungE, displayName: "Young's modulus E", symbol: "E"))
            list.append(SweepParameterDescriptor(id: .pf1DLengthL, displayName: "Domain length L", symbol: "L"))
            list.append(SweepParameterDescriptor(id: .pf1DNe, displayName: "Mesh elements Ne", symbol: "N_e", valueKind: .integer))
            list.append(SweepParameterDescriptor(id: .pf1DKRes, displayName: "Residual stiffness k_res", symbol: "k_res", defaultLog: true))
            if cfg.pf1DSubstrateMode != .none {
                list.append(SweepParameterDescriptor(id: .lam2, displayName: "Substrate scale λ₂", symbol: "λ₂"))
                if cfg.pf1DInterfaceLaw != .linearElastic {
                    list.append(SweepParameterDescriptor(id: .pf1DInterfaceYieldStress, displayName: "Interface yield τ_y", symbol: "τ_y"))
                    list.append(SweepParameterDescriptor(id: .pf1DInterfaceHardeningH, displayName: "Interface hardening H_i", symbol: "H_i"))
                }
            }
            if cfg.pf1DSubstrateMode == .deformableContinuum {
                list.append(SweepParameterDescriptor(id: .pf1DSubYoungE, displayName: "Substrate Young's E_s", symbol: "E_s"))
                list.append(SweepParameterDescriptor(id: .pf1DSubThicknessRatio, displayName: "Thickness ratio h_s/h_f", symbol: "h_s/h_f"))
                if cfg.pf1DSubLaw == .elastoplastic {
                    list.append(SweepParameterDescriptor(id: .pf1DSubYieldStress, displayName: "Substrate yield σ_y", symbol: "σ_y"))
                    list.append(SweepParameterDescriptor(id: .pf1DSubHardeningH, displayName: "Substrate hardening H_s", symbol: "H_s"))
                }
            }
            if cfg.pf1DUseGcDisorder {
                list.append(SweepParameterDescriptor(id: .pf1DGcDisorderSigma, displayName: "G_c disorder σ_G", symbol: "σ_G"))
                list.append(SweepParameterDescriptor(id: .pf1DGcCorrelationLength, displayName: "G_c corr. length ξ_G", symbol: "ξ_G"))
                list.append(SweepParameterDescriptor(id: .pf1DGcDisorderSeed, displayName: "G_c disorder seed", symbol: "seed_G", valueKind: .integer))
            }
            list.append(SweepParameterDescriptor(id: .muMin, displayName: "Min load μ_min", symbol: "μ_min"))
            list.append(SweepParameterDescriptor(id: .muMax, displayName: "Max load μ_max", symbol: "μ_max"))
            if hasLoadSteps {
                list.append(SweepParameterDescriptor(id: .pfLBFGSLoadSteps, displayName: "Load steps", symbol: "N_step", valueKind: .integer))
            }
            if effSolver == .quasiStaticLBFGS {
                list.append(SweepParameterDescriptor(id: .pfLBFGSNoiseAmp, displayName: "L-BFGS noise amp", symbol: "ε_noise"))
                if cfg.pfLBFGSNoiseAmp > 0 {
                    list.append(SweepParameterDescriptor(id: .pfLBFGSNoiseSeed, displayName: "L-BFGS noise seed", symbol: "seed_noise", valueKind: .integer))
                }
            }

            switch law.kind {
            case .bordenCubic:
                list.append(SweepParameterDescriptor(id: .pf1DBordenS, displayName: "Borden slope s", symbol: "s"))
            case .wuPFCZM:
                list.append(SweepParameterDescriptor(id: .pf1DWuSigmaC, displayName: "Wu strength σ_c", symbol: "σ_c"))
            case .lorentzHuDolbow:
                if law.lorentzMode == .physicalPsiC {
                    list.append(SweepParameterDescriptor(id: .pf1DLorentzPsiC, displayName: "Critical energy ψ_c", symbol: "ψ_c"))
                } else {
                    list.append(SweepParameterDescriptor(id: .pf1DLorentzM, displayName: "Lorentz slope m", symbol: "m"))
                }
                list.append(SweepParameterDescriptor(id: .pf1DLorentzP, displayName: "Lorentz shape p", symbol: "p"))
            case .custom:
                for p in law.customParameters {
                    let trimmed = p.name.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty {
                        list.append(SweepParameterDescriptor(id: .customDamage1DParam(trimmed), displayName: "Law param \(trimmed)", symbol: trimmed))
                    }
                }
            case .standardQuadratic, .kklQuartic:
                break
            }

            if includeCategorical {
                if !law.overridesDissipation {
                    list.append(SweepParameterDescriptor(
                        id: .pf1DKind,
                        displayName: "Dissipation model",
                        symbol: "AT",
                        valueKind: .categorical(PhaseFieldModelKind.allCases.map(\.rawValue))
                    ))
                }
                list.append(SweepParameterDescriptor(
                    id: .pf1DDamageLawKind,
                    displayName: "Damage law",
                    symbol: "law",
                    valueKind: .categorical(PhaseFieldDamageLawKind.allCases.map(\.rawValue))
                ))
                list.append(SweepParameterDescriptor(
                    id: .pf1DSplit,
                    displayName: "Energy split",
                    symbol: "split",
                    valueKind: .categorical(PhaseField1DSplitKind.allCases.map(\.rawValue))
                ))
                if !cfg.pf1DRequiresLBFGS {
                    list.append(SweepParameterDescriptor(
                        id: .pf1DSolverMode,
                        displayName: "Solver mode",
                        symbol: "solver",
                        valueKind: .categorical([PhaseFieldSolverMode.continuation, .quasiStaticLBFGS].map(\.rawValue))
                    ))
                }
            }

        case .lagrangian:
            list.append(SweepParameterDescriptor(id: .lam1, displayName: "Gradient scale λ₁", symbol: "λ₁", defaultLog: true))
            if cfg.useElasticFoundation {
                list.append(SweepParameterDescriptor(id: .lam2, displayName: "Substrate scale λ₂", symbol: "λ₂"))
            }
            if cfg.potentialSelection == .smooth2Well {
                list.append(SweepParameterDescriptor(id: .twoWellA, displayName: "Double-well a", symbol: "a"))
            }
            if cfg.potentialSelection == .custom {
                for p in cfg.customParameters {
                    let trimmed = p.name.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty {
                        list.append(SweepParameterDescriptor(id: .customPotential1DParam(trimmed), displayName: "Potential \(trimmed)", symbol: trimmed))
                    }
                }
            }
            list.append(SweepParameterDescriptor(id: .ne, displayName: "Mesh elements Ne", symbol: "N_e", valueKind: .integer))
            list.append(SweepParameterDescriptor(id: .muMin, displayName: "Min load μ_min", symbol: "μ_min"))
            list.append(SweepParameterDescriptor(id: .muMax, displayName: "Max load μ_max", symbol: "μ_max"))
            if cfg.oneDSolverMode == .quasiStaticLBFGS {
                list.append(SweepParameterDescriptor(id: .oneDLBFGSLoadSteps, displayName: "Load steps", symbol: "N_step", valueKind: .integer))
                list.append(SweepParameterDescriptor(id: .oneDLBFGSNoiseAmp, displayName: "L-BFGS noise amp", symbol: "ε_noise"))
                if cfg.oneDLBFGSNoiseAmp > 0 {
                    list.append(SweepParameterDescriptor(id: .pfLBFGSNoiseSeed, displayName: "L-BFGS noise seed", symbol: "seed_noise", valueKind: .integer))
                }
            }
            if includeCategorical {
                list.append(SweepParameterDescriptor(
                    id: .oneDSolverMode,
                    displayName: "Solver mode",
                    symbol: "solver",
                    valueKind: .categorical([PhaseFieldSolverMode.continuation, .quasiStaticLBFGS].map(\.rawValue))
                ))
            }

        case .eulerian:
            list.append(SweepParameterDescriptor(id: .alpha, displayName: "Penalty α", symbol: "α", defaultLog: true))
            list.append(SweepParameterDescriptor(id: .cSym, displayName: "Symmetry c_sym", symbol: "c_sym"))
            if cfg.useElasticFoundation {
                list.append(SweepParameterDescriptor(id: .lam2, displayName: "Substrate scale λ₂", symbol: "λ₂"))
            }
            if cfg.potentialSelection == .smooth2Well {
                list.append(SweepParameterDescriptor(id: .twoWellA, displayName: "Double-well a", symbol: "a"))
            }
            if cfg.potentialSelection == .custom {
                for p in cfg.customParameters {
                    let trimmed = p.name.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty {
                        list.append(SweepParameterDescriptor(id: .customPotential1DParam(trimmed), displayName: "Potential \(trimmed)", symbol: trimmed))
                    }
                }
            }
            list.append(SweepParameterDescriptor(id: .ne, displayName: "Mesh elements Ne", symbol: "N_e", valueKind: .integer))
            list.append(SweepParameterDescriptor(id: .muMin, displayName: "Min load μ_min", symbol: "μ_min"))
            list.append(SweepParameterDescriptor(id: .muMax, displayName: "Max load μ_max", symbol: "μ_max"))
            if cfg.oneDSolverMode == .quasiStaticLBFGS {
                list.append(SweepParameterDescriptor(id: .oneDLBFGSLoadSteps, displayName: "Load steps", symbol: "N_step", valueKind: .integer))
                list.append(SweepParameterDescriptor(id: .oneDLBFGSNoiseAmp, displayName: "L-BFGS noise amp", symbol: "ε_noise"))
                if cfg.oneDLBFGSNoiseAmp > 0 {
                    list.append(SweepParameterDescriptor(id: .pfLBFGSNoiseSeed, displayName: "L-BFGS noise seed", symbol: "seed_noise", valueKind: .integer))
                }
            }
            if includeCategorical {
                list.append(SweepParameterDescriptor(
                    id: .oneDSolverMode,
                    displayName: "Solver mode",
                    symbol: "solver",
                    valueKind: .categorical([PhaseFieldSolverMode.continuation, .quasiStaticLBFGS].map(\.rawValue))
                ))
            }

        case .lagrangian2D:
            list.append(SweepParameterDescriptor(id: .lam1, displayName: "Gradient scale λ₁", symbol: "λ₁", defaultLog: true))
            if cfg.useElasticFoundation {
                list.append(SweepParameterDescriptor(id: .lam2, displayName: "Substrate scale λ₂", symbol: "λ₂"))
            }
            list.append(SweepParameterDescriptor(id: .loadingThetaDeg2D, displayName: "Loading angle θ (°)", symbol: "θ"))
            if cfg.potential2DSelection == .squareFourWell {
                list.append(SweepParameterDescriptor(id: .couplingC2D, displayName: "Coupling c", symbol: "c"))
            }
            if cfg.potential2DSelection == .uniaxialDoubleWell || cfg.potential2DSelection == .periodicSlip {
                list.append(SweepParameterDescriptor(id: .muY2D, displayName: "Transverse μ_y", symbol: "μ_y"))
            }
            if cfg.potential2DSelection == .custom {
                for p in cfg.customParameters2D {
                    let trimmed = p.name.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty {
                        list.append(SweepParameterDescriptor(id: .customPotential2DParam(trimmed), displayName: "Potential \(trimmed)", symbol: trimmed))
                    }
                }
            }
            list.append(SweepParameterDescriptor(id: .lx2D, displayName: "Domain Lx", symbol: "L_x"))
            list.append(SweepParameterDescriptor(id: .ly2D, displayName: "Domain Ly", symbol: "L_y"))
            list.append(SweepParameterDescriptor(id: .nx2D, displayName: "Mesh Nx", symbol: "N_x", valueKind: .integer))
            list.append(SweepParameterDescriptor(id: .ny2D, displayName: "Mesh Ny", symbol: "N_y", valueKind: .integer))
            list.append(SweepParameterDescriptor(id: .muMin, displayName: "Min load μ_min", symbol: "μ_min"))
            list.append(SweepParameterDescriptor(id: .muMax, displayName: "Max load μ_max", symbol: "μ_max"))
        }

        return list
    }

    public static func descriptor(for id: SweepParameterID, in cfg: SimulationModelConfig) -> SweepParameterDescriptor? {
        availableParameters(for: cfg, includeCategorical: true).first(where: { $0.id == id })
    }

    public static func seedTargets(for cfg: SimulationModelConfig) -> [(id: SweepParameterID, label: String, isEnabled: Bool)] {
        switch cfg.formulation {
        case .phaseField2D:
            let noiseOn = (cfg.pfSolverMode == .quasiStaticLBFGS || cfg.pfSolverMode == .newtonTR || cfg.pfOutOfPlane?.enabled == true) && cfg.pfLBFGSNoiseAmp > 0
            let seedLabel = (cfg.pfSolverMode == .newtonTR && cfg.pfOutOfPlane?.enabled != true) ? "Init Noise Seed" : "L-BFGS Init Noise Seed"
            var out: [(SweepParameterID, String, Bool)] = [
                (.pfLBFGSNoiseSeed, seedLabel, noiseOn),
                (.pfGcDisorderSeed, "G_c Disorder Seed", cfg.pfUseGcDisorder),
                (.pfPolycrystalSeed, "Voronoi Polycrystal Seed", cfg.pfPolycrystal?.enabled == true),
                (.pfMeshJitterSeed, "Random Mesh Jitter Seed", cfg.pfUseMeshJitter)
            ]
            if cfg.pfGeometry?.enabled != true {
                out.append((.pfPinholeSeed, "Random Pinhole Seed", cfg.pfNotchKind == .randomPinholes))
            }
            return out
        case .phaseField1D:
            let noiseOn = (cfg.effectivePF1DSolverMode == .quasiStaticLBFGS) && cfg.pfLBFGSNoiseAmp > 0
            return [
                (.pf1DGcDisorderSeed, "1D G_c Disorder Seed", cfg.pf1DUseGcDisorder),
                (.pfLBFGSNoiseSeed, "1D L-BFGS Init Noise Seed", noiseOn)
            ]
        case .lagrangian, .eulerian:
            let noiseOn = (cfg.oneDSolverMode == .quasiStaticLBFGS) && cfg.oneDLBFGSNoiseAmp > 0
            return [(.pfLBFGSNoiseSeed, "1D L-BFGS Init Noise Seed", noiseOn)]
        case .lagrangian2D:
            return []
        }
    }

    public static func enableSubsystem(for seedID: SweepParameterID, on cfg: inout SimulationModelConfig) {
        switch seedID {
        case .pfLBFGSNoiseSeed:
            switch cfg.formulation {
            case .phaseField2D:
                if cfg.pfSolverMode == .continuation {
                    cfg.pfSolverMode = .quasiStaticLBFGS
                }
                if cfg.pfLBFGSNoiseAmp <= 0 { cfg.pfLBFGSNoiseAmp = 0.01 }
            case .phaseField1D:
                cfg.pf1DSolverMode = .quasiStaticLBFGS
                if cfg.pfLBFGSNoiseAmp <= 0 { cfg.pfLBFGSNoiseAmp = 0.01 }
            case .lagrangian, .eulerian:
                cfg.oneDSolverMode = .quasiStaticLBFGS
                if cfg.oneDLBFGSNoiseAmp <= 0 { cfg.oneDLBFGSNoiseAmp = 1e-4 }
            case .lagrangian2D:
                break
            }
        case .pfGcDisorderSeed:
            cfg.pfUseGcDisorder = true
            if cfg.pfGcDisorderSigma <= 1e-6 { cfg.pfGcDisorderSigma = 0.2 }
        case .pfPolycrystalSeed:
            var poly = cfg.pfPolycrystal ?? PolycrystalConfig2D()
            poly.enabled = true
            cfg.pfPolycrystal = poly.sanitized()
        case .pfMeshJitterSeed:
            cfg.pfUseMeshJitter = true
            if cfg.pfMeshJitter < 0.05 { cfg.pfMeshJitter = max(0.05, min(0.25, cfg.pfLastMeshJitter)) }
        case .pfPinholeSeed:
            cfg.pfNotchKind = .randomPinholes
            if cfg.pfPinholeCount < 1 { cfg.pfPinholeCount = 5 }
        case .pf1DGcDisorderSeed:
            cfg.pf1DUseGcDisorder = true
            if cfg.pf1DGcDisorderSigma <= 1e-6 { cfg.pf1DGcDisorderSigma = 0.08 }
        default:
            break
        }
    }

    public static func readValue(id: SweepParameterID, from cfg: SimulationModelConfig) -> SweepParamValue {
        switch id {
        case .lam1: return .double(cfg.lam1)
        case .lam2: return .double(cfg.lam2)
        case .muMin: return .double(cfg.muMin)
        case .muMax: return .double(cfg.muMax)
        case .pfEll: return .double(cfg.pfEll)
        case .pfGc: return .double(cfg.pfGc)
        case .pfPoissonNu: return .double(cfg.pfPoissonNu)
        case .pfKRes: return .double(cfg.pfKRes)
        case .pfLx: return .double(cfg.pfLx)
        case .pfLy: return .double(cfg.pfLy)
        case .pfNx: return .int(cfg.pfNx)
        case .pfNy: return .int(cfg.pfNy)
        case .pfKind: return .string(cfg.pfKind.rawValue)
        case .pfDamageLawKind: return .string((cfg.pfDamageLaw ?? .standardQuadratic).kind.rawValue)
        case .pfSplit: return .string(cfg.pfSplit.rawValue)
        case .pfSolverMode: return .string(cfg.pfSolverMode.rawValue)
        case .pfBordenS: return .double((cfg.pfDamageLaw ?? .standardQuadratic).bordenS)
        case .pfWuSigmaC: return .double((cfg.pfDamageLaw ?? .standardQuadratic).wuSigmaC)
        case .pfLorentzPsiC: return .double((cfg.pfDamageLaw ?? .standardQuadratic).lorentzPsiC)
        case .pfLorentzM: return .double((cfg.pfDamageLaw ?? .standardQuadratic).lorentzM)
        case .pfLorentzP: return .double((cfg.pfDamageLaw ?? .standardQuadratic).lorentzP)
        case .pfCubicTextureF: return .double(cfg.pfCubicTextureF)
        case .pfCubicAngleDeg: return .double(cfg.pfCubicAngleDeg)
        case .pfSubstrateYieldStress: return .double(cfg.pfSubstrateYieldStress)
        case .pfSubstrateHardeningH: return .double(cfg.pfSubstrateHardeningH)
        case .pfSubYoungE: return .double(cfg.pfSubYoungE)
        case .pfSubPoissonNu: return .double(cfg.pfSubPoissonNu)
        case .pfSubThicknessRatio: return .double(cfg.pfSubThicknessRatio)
        case .pfSubYieldStress: return .double(cfg.pfSubYieldStress)
        case .pfSubHardeningH: return .double(cfg.pfSubHardeningH)
        case .pfThicknessHf: return .double((cfg.pfOutOfPlane ?? OutOfPlanePlateConfig2D()).thicknessHf)
        case .pfOOPKPerp: return .double((cfg.pfOutOfPlane ?? OutOfPlanePlateConfig2D()).kPerp)
        case .pfOOPCohesiveGamma: return .double((cfg.pfOutOfPlane ?? OutOfPlanePlateConfig2D()).cohesiveGamma)
        case .pfGcDisorderSigma: return .double(cfg.pfGcDisorderSigma)
        case .pfGcCorrelationLength: return .double(cfg.pfGcCorrelationLength)
        case .pfGcDisorderSeed: return .int(cfg.pfGcDisorderSeed)
        case .pfPinholeCount: return .int(cfg.pfPinholeCount)
        case .pfPinholeRadius: return .double(cfg.pfPinholeRadius)
        case .pfPinholeSeed: return .int(cfg.pfPinholeSeed)
        case .pfPolycrystalGrainCount: return .int((cfg.pfPolycrystal ?? PolycrystalConfig2D()).grainCount)
        case .pfPolycrystalGBRatio: return .double((cfg.pfPolycrystal ?? PolycrystalConfig2D()).gbToughnessRatio)
        case .pfPolycrystalSeed: return .int((cfg.pfPolycrystal ?? PolycrystalConfig2D()).seed)
        case .pfMeshJitter: return .double(cfg.pfUseMeshJitter ? cfg.pfMeshJitter : 0.0)
        case .pfMeshJitterSeed: return .int(cfg.pfMeshJitterSeed ?? 12345)
        case .pfLBFGSNoiseAmp: return .double(cfg.pfLBFGSNoiseAmp)
        case .pfLBFGSNoiseSeed: return .int(max(0, cfg.pfLBFGSNoiseSeed))
        case .pfLBFGSLoadSteps: return .int(cfg.pfLBFGSLoadSteps)
        case .pf1DEll: return .double(cfg.pf1DEll)
        case .pf1DGc: return .double(cfg.pf1DGc)
        case .pf1DYoungE: return .double(cfg.pf1DYoungE)
        case .pf1DLengthL: return .double(cfg.pf1DLengthL)
        case .pf1DNe: return .int(cfg.pf1DNe)
        case .pf1DKRes: return .double(cfg.pf1DKRes)
        case .pf1DKind: return .string(cfg.pf1DKind.rawValue)
        case .pf1DSplit: return .string(cfg.pf1DSplit.rawValue)
        case .pf1DSolverMode: return .string(cfg.pf1DSolverMode.rawValue)
        case .pf1DDamageLawKind: return .string((cfg.pf1DDamageLaw ?? .standardQuadratic).kind.rawValue)
        case .pf1DBordenS: return .double((cfg.pf1DDamageLaw ?? .standardQuadratic).bordenS)
        case .pf1DWuSigmaC: return .double((cfg.pf1DDamageLaw ?? .standardQuadratic).wuSigmaC)
        case .pf1DLorentzPsiC: return .double((cfg.pf1DDamageLaw ?? .standardQuadratic).lorentzPsiC)
        case .pf1DLorentzM: return .double((cfg.pf1DDamageLaw ?? .standardQuadratic).lorentzM)
        case .pf1DLorentzP: return .double((cfg.pf1DDamageLaw ?? .standardQuadratic).lorentzP)
        case .pf1DInterfaceYieldStress: return .double(cfg.pf1DInterfaceYieldStress)
        case .pf1DInterfaceHardeningH: return .double(cfg.pf1DInterfaceHardeningH)
        case .pf1DSubYoungE: return .double(cfg.pf1DSubYoungE)
        case .pf1DSubThicknessRatio: return .double(cfg.pf1DSubThicknessRatio)
        case .pf1DSubYieldStress: return .double(cfg.pf1DSubYieldStress)
        case .pf1DSubHardeningH: return .double(cfg.pf1DSubHardeningH)
        case .pf1DGcDisorderSigma: return .double(cfg.pf1DGcDisorderSigma)
        case .pf1DGcCorrelationLength: return .double(cfg.pf1DGcCorrelationLength)
        case .pf1DGcDisorderSeed: return .int(cfg.pf1DGcDisorderSeed)
        case .alpha: return .double(cfg.alpha)
        case .cSym: return .double(cfg.cSym)
        case .twoWellA: return .double(cfg.twoWellA)
        case .ne: return .int(cfg.ne)
        case .oneDSolverMode: return .string(cfg.oneDSolverMode.rawValue)
        case .oneDLBFGSLoadSteps: return .int(cfg.oneDLBFGSLoadSteps)
        case .oneDLBFGSNoiseAmp: return .double(cfg.oneDLBFGSNoiseAmp)
        case .couplingC2D: return .double(cfg.couplingC2D)
        case .muY2D: return .double(cfg.muY2D)
        case .loadingThetaDeg2D: return .double(cfg.loadingThetaDeg2D)
        case .lx2D: return .double(cfg.lx2D)
        case .ly2D: return .double(cfg.ly2D)
        case .nx2D: return .int(cfg.nx2D)
        case .ny2D: return .int(cfg.ny2D)
        case .customDamageParam(let name):
            let v = (cfg.pfDamageLaw?.customParameters.first { $0.name.trimmingCharacters(in: .whitespaces) == name })?.value ?? 0.0
            return .double(v)
        case .customDamage1DParam(let name):
            let v = (cfg.pf1DDamageLaw?.customParameters.first { $0.name.trimmingCharacters(in: .whitespaces) == name })?.value ?? 0.0
            return .double(v)
        case .customPotential1DParam(let name):
            let v = (cfg.customParameters.first { $0.name.trimmingCharacters(in: .whitespaces) == name })?.value ?? 0.0
            return .double(v)
        case .customPotential2DParam(let name):
            let v = (cfg.customParameters2D.first { $0.name.trimmingCharacters(in: .whitespaces) == name })?.value ?? 0.0
            return .double(v)
        }
    }

    public static func applyValue(
        _ value: SweepParamValue,
        for id: SweepParameterID,
        to cfg: inout SimulationModelConfig
    ) {
        let d = value.doubleValue ?? 0.0
        func intVal() -> Int { value.intValue ?? SweepParamValue.safeInt(d) }

        switch id {
        case .lam1: cfg.lam1 = d
        case .lam2: cfg.lam2 = d
        case .muMin:
            cfg.muMin = d
        case .muMax:
            cfg.muMax = d
        case .pfEll: cfg.pfEll = d
        case .pfGc: cfg.pfGc = d
        case .pfPoissonNu: cfg.pfPoissonNu = d
        case .pfKRes: cfg.pfKRes = d
        case .pfLx: cfg.pfLx = d
        case .pfLy: cfg.pfLy = d
        case .pfNx: cfg.pfNx = intVal()
        case .pfNy: cfg.pfNy = intVal()
        case .pfKind:
            if case .string(let s) = value, let k = PhaseFieldModelKind(rawValue: s) { cfg.pfKind = k }
        case .pfDamageLawKind:
            if case .string(let s) = value, let k = PhaseFieldDamageLawKind(rawValue: s) {
                var law = cfg.pfDamageLaw ?? .standardQuadratic
                law.kind = k
                cfg.pfDamageLaw = law
            }
        case .pfSplit:
            if case .string(let s) = value, let sp = ElasticEnergySplit(rawValue: s) { cfg.pfSplit = sp }
        case .pfSolverMode:
            if case .string(let s) = value, let sm = PhaseFieldSolverMode(rawValue: s) {
                cfg.pfSolverMode = (cfg.pfOutOfPlane?.enabled == true && sm == .newtonTR) ? .quasiStaticLBFGS : sm
            }
        case .pfBordenS:
            var law = cfg.pfDamageLaw ?? .standardQuadratic
            law.bordenS = d
            cfg.pfDamageLaw = law
        case .pfWuSigmaC:
            var law = cfg.pfDamageLaw ?? .standardQuadratic
            law.wuSigmaC = d
            cfg.pfDamageLaw = law
        case .pfLorentzPsiC:
            var law = cfg.pfDamageLaw ?? .standardQuadratic
            law.lorentzPsiC = d
            cfg.pfDamageLaw = law
        case .pfLorentzM:
            var law = cfg.pfDamageLaw ?? .standardQuadratic
            law.lorentzM = d
            cfg.pfDamageLaw = law
        case .pfLorentzP:
            var law = cfg.pfDamageLaw ?? .standardQuadratic
            law.lorentzP = d
            cfg.pfDamageLaw = law
        case .pfCubicTextureF: cfg.pfCubicTextureF = d
        case .pfCubicAngleDeg: cfg.pfCubicAngleDeg = d
        case .pfSubstrateYieldStress: cfg.pfSubstrateYieldStress = d
        case .pfSubstrateHardeningH: cfg.pfSubstrateHardeningH = d
        case .pfSubYoungE: cfg.pfSubYoungE = d
        case .pfSubPoissonNu: cfg.pfSubPoissonNu = d
        case .pfSubThicknessRatio: cfg.pfSubThicknessRatio = d
        case .pfSubYieldStress: cfg.pfSubYieldStress = d
        case .pfSubHardeningH: cfg.pfSubHardeningH = d
        case .pfThicknessHf:
            var oop = cfg.pfOutOfPlane ?? OutOfPlanePlateConfig2D()
            oop.thicknessHf = d
            cfg.pfOutOfPlane = oop
        case .pfOOPKPerp:
            var oop = cfg.pfOutOfPlane ?? OutOfPlanePlateConfig2D()
            oop.kPerp = d
            cfg.pfOutOfPlane = oop
        case .pfOOPCohesiveGamma:
            var oop = cfg.pfOutOfPlane ?? OutOfPlanePlateConfig2D()
            oop.cohesiveGamma = d
            cfg.pfOutOfPlane = oop
        case .pfGcDisorderSigma:
            cfg.pfGcDisorderSigma = d
            if d > 0.0 { cfg.pfUseGcDisorder = true }
        case .pfGcCorrelationLength: cfg.pfGcCorrelationLength = d
        case .pfGcDisorderSeed: cfg.pfGcDisorderSeed = intVal()
        case .pfPinholeCount: cfg.pfPinholeCount = intVal()
        case .pfPinholeRadius: cfg.pfPinholeRadius = d
        case .pfPinholeSeed: cfg.pfPinholeSeed = intVal()
        case .pfPolycrystalGrainCount:
            var poly = cfg.pfPolycrystal ?? PolycrystalConfig2D()
            poly.grainCount = intVal()
            cfg.pfPolycrystal = poly.sanitized()
        case .pfPolycrystalGBRatio:
            var poly = cfg.pfPolycrystal ?? PolycrystalConfig2D()
            poly.gbToughnessRatio = d
            cfg.pfPolycrystal = poly.sanitized()
        case .pfPolycrystalSeed:
            var poly = cfg.pfPolycrystal ?? PolycrystalConfig2D()
            poly.seed = intVal()
            cfg.pfPolycrystal = poly.sanitized()
        case .pfMeshJitter:
            // Fix pfMeshJitter snap-back trap in VarContProject.buildModel()
            if d > 1e-4 {
                let clamped = max(0.05, min(0.25, d))
                cfg.pfUseMeshJitter = true
                cfg.pfMeshJitter = clamped
                cfg.pfLastMeshJitter = clamped
            } else {
                cfg.pfUseMeshJitter = false
                cfg.pfMeshJitter = 0.0
            }
        case .pfMeshJitterSeed: cfg.pfMeshJitterSeed = intVal()
        case .pfLBFGSNoiseAmp: cfg.pfLBFGSNoiseAmp = d
        case .pfLBFGSNoiseSeed: cfg.pfLBFGSNoiseSeed = max(0, intVal())
        case .pfLBFGSLoadSteps: cfg.pfLBFGSLoadSteps = intVal()
        case .pf1DEll: cfg.pf1DEll = d
        case .pf1DGc: cfg.pf1DGc = d
        case .pf1DYoungE: cfg.pf1DYoungE = d
        case .pf1DLengthL: cfg.pf1DLengthL = d
        case .pf1DNe: cfg.pf1DNe = intVal()
        case .pf1DKRes: cfg.pf1DKRes = d
        case .pf1DKind:
            if case .string(let s) = value, let k = PhaseFieldModelKind(rawValue: s) { cfg.pf1DKind = k }
        case .pf1DSplit:
            if case .string(let s) = value, let sp = PhaseField1DSplitKind(rawValue: s) { cfg.pf1DSplit = sp }
        case .pf1DSolverMode:
            if case .string(let s) = value, let sm = PhaseFieldSolverMode(rawValue: s) {
                cfg.pf1DSolverMode = (sm == .newtonTR) ? .quasiStaticLBFGS : sm
            }
        case .pf1DDamageLawKind:
            if case .string(let s) = value, let k = PhaseFieldDamageLawKind(rawValue: s) {
                var law = cfg.pf1DDamageLaw ?? .standardQuadratic
                law.kind = k
                cfg.pf1DDamageLaw = law
            }
        case .pf1DBordenS:
            var law = cfg.pf1DDamageLaw ?? .standardQuadratic
            law.bordenS = d
            cfg.pf1DDamageLaw = law
        case .pf1DWuSigmaC:
            var law = cfg.pf1DDamageLaw ?? .standardQuadratic
            law.wuSigmaC = d
            cfg.pf1DDamageLaw = law
        case .pf1DLorentzPsiC:
            var law = cfg.pf1DDamageLaw ?? .standardQuadratic
            law.lorentzPsiC = d
            cfg.pf1DDamageLaw = law
        case .pf1DLorentzM:
            var law = cfg.pf1DDamageLaw ?? .standardQuadratic
            law.lorentzM = d
            cfg.pf1DDamageLaw = law
        case .pf1DLorentzP:
            var law = cfg.pf1DDamageLaw ?? .standardQuadratic
            law.lorentzP = d
            cfg.pf1DDamageLaw = law
        case .pf1DInterfaceYieldStress: cfg.pf1DInterfaceYieldStress = d
        case .pf1DInterfaceHardeningH: cfg.pf1DInterfaceHardeningH = d
        case .pf1DSubYoungE: cfg.pf1DSubYoungE = d
        case .pf1DSubThicknessRatio: cfg.pf1DSubThicknessRatio = d
        case .pf1DSubYieldStress: cfg.pf1DSubYieldStress = d
        case .pf1DSubHardeningH: cfg.pf1DSubHardeningH = d
        case .pf1DGcDisorderSigma:
            cfg.pf1DGcDisorderSigma = d
            if d > 0.0 { cfg.pf1DUseGcDisorder = true }
        case .pf1DGcCorrelationLength: cfg.pf1DGcCorrelationLength = d
        case .pf1DGcDisorderSeed: cfg.pf1DGcDisorderSeed = intVal()
        case .alpha: cfg.alpha = d
        case .cSym: cfg.cSym = d
        case .twoWellA: cfg.twoWellA = d
        case .ne: cfg.ne = intVal()
        case .oneDSolverMode:
            if case .string(let s) = value, let sm = PhaseFieldSolverMode(rawValue: s) {
                cfg.oneDSolverMode = (sm == .newtonTR) ? .quasiStaticLBFGS : sm
            }
        case .oneDLBFGSLoadSteps: cfg.oneDLBFGSLoadSteps = intVal()
        case .oneDLBFGSNoiseAmp: cfg.oneDLBFGSNoiseAmp = d
        case .couplingC2D: cfg.couplingC2D = d
        case .muY2D: cfg.muY2D = d
        case .loadingThetaDeg2D: cfg.loadingThetaDeg2D = d
        case .lx2D: cfg.lx2D = d
        case .ly2D: cfg.ly2D = d
        case .nx2D: cfg.nx2D = intVal()
        case .ny2D: cfg.ny2D = intVal()
        case .customDamageParam(let name):
            var law = cfg.pfDamageLaw ?? .standardQuadratic
            if let idx = law.customParameters.firstIndex(where: { $0.name.trimmingCharacters(in: .whitespaces) == name }) {
                law.customParameters[idx].value = d
            } else {
                law.customParameters.append(DamageLawParameter(name: name, value: d))
            }
            cfg.pfDamageLaw = law
        case .customDamage1DParam(let name):
            var law = cfg.pf1DDamageLaw ?? .standardQuadratic
            if let idx = law.customParameters.firstIndex(where: { $0.name.trimmingCharacters(in: .whitespaces) == name }) {
                law.customParameters[idx].value = d
            } else {
                law.customParameters.append(DamageLawParameter(name: name, value: d))
            }
            cfg.pf1DDamageLaw = law
        case .customPotential1DParam(let name):
            if let idx = cfg.customParameters.firstIndex(where: { $0.name.trimmingCharacters(in: .whitespaces) == name }) {
                cfg.customParameters[idx].value = d
            } else {
                cfg.customParameters.append(NamedParameterItem(name: name, value: d))
            }
        case .customPotential2DParam(let name):
            if let idx = cfg.customParameters2D.firstIndex(where: { $0.name.trimmingCharacters(in: .whitespaces) == name }) {
                cfg.customParameters2D[idx].value = d
            } else {
                cfg.customParameters2D.append(NamedParameterItem(name: name, value: d))
            }
        }
    }

    public static func defaultAxisRange(for id: SweepParameterID, baseConfig: SimulationModelConfig) -> (start: Double, end: Double, count: Int, spacing: SweepSpacingKind) {
        let current = readValue(id: id, from: baseConfig).doubleValue ?? 1.0
        let desc = descriptor(for: id, in: baseConfig)

        // Parameter-specific safe bounds prevent silent clamping & duplicate runs
        switch id {
        case .pfPinholeCount:
            return (1, 12, 4, .linear)
        case .pfPolycrystalGrainCount:
            return (4, 32, 4, .linear)
        case .nx2D, .ny2D:
            let lo = max(8.0, min(40.0, (current * 0.5).rounded()))
            let hi = min(48.0, max(lo + 8.0, (current * 1.5).rounded()))
            return (lo, hi, 3, .linear)
        case .pfPoissonNu:
            let minNu = (baseConfig.pfSplit == .miehe) ? 0.0 : -0.5
            let lo = max(minNu, min(0.42, current - 0.1))
            let hi = min(0.48, max(lo + 0.05, current + 0.1))
            return (lo, hi, 5, .linear)
        case .pfSubPoissonNu:
            return (0.1, 0.45, 5, .linear)
        case .pfPolycrystalGBRatio:
            return (0.3, 1.0, 5, .linear)
        case .pfCubicTextureF:
            return (0.0, 1.0, 5, .linear)
        case .pfGcDisorderSigma, .pf1DGcDisorderSigma:
            return (0.05, 0.45, 5, .linear)
        case .pfMeshJitter:
            return (0.05, 0.20, 4, .linear)
        case .pfBordenS, .pf1DBordenS:
            return (0.0, 2.0, 5, .linear)
        case .pfLBFGSNoiseAmp, .oneDLBFGSNoiseAmp:
            let hi = min(0.25, max(0.05, current > 0 ? current * 2.0 : 0.05))
            return (0.0, hi, 5, .linear)
        case .pfKRes, .pf1DKRes:
            if current > 0 {
                return (max(1e-9, current * 0.1), min(0.05, current * 10.0), 5, .logarithmic)
            }
            return (1e-7, 1e-3, 5, .logarithmic)
        default:
            break
        }

        if desc?.isInteger == true {
            if id.isSeedTarget {
                let s = max(1, SweepParamValue.safeInt(current))
                return (Double(s), Double(s + 4), 5, .linear)
            }
            let lo = max(10.0, (current * 0.5).rounded())
            let hi = max(lo + 10.0, (current * 1.5).rounded())
            return (lo, hi, 3, .linear)
        }
        if desc?.defaultLog == true && current > 0 {
            return (current * 0.1, current * 10.0, 5, .logarithmic)
        }
        if abs(current) > 1e-12 {
            let lo = current * 0.5
            let hi = current * 1.5
            return (min(lo, hi), max(lo, hi), 5, .linear)
        }
        return (0.0, 1.0, 5, .linear)
    }
}

// MARK: - Sweep Specifications

public struct SweepLinkedOptions: Codable, Equatable, Sendable {
    public var linkLxLy: Bool = false
    public var linkNxNy: Bool = false
    public var keepEllOverHConstant: Bool = false

    public init(linkLxLy: Bool = false, linkNxNy: Bool = false, keepEllOverHConstant: Bool = false) {
        self.linkLxLy = linkLxLy
        self.linkNxNy = linkNxNy
        self.keepEllOverHConstant = keepEllOverHConstant
    }

    /// Applies linked constraints after primary parameter mutations, respecting explicitly swept axes.
    public func apply(
        to cfg: inout SimulationModelConfig,
        baseConfig: SimulationModelConfig,
        sweptIDs: Set<SweepParameterID>
    ) {
        if linkLxLy {
            if cfg.formulation == .phaseField2D && sweptIDs.contains(.pfLx) && !sweptIDs.contains(.pfLy) {
                cfg.pfLy = cfg.pfLx
            } else if cfg.formulation == .lagrangian2D && sweptIDs.contains(.lx2D) && !sweptIDs.contains(.ly2D) {
                cfg.ly2D = cfg.lx2D
            }
        }
        if linkNxNy {
            if cfg.formulation == .phaseField2D && sweptIDs.contains(.pfNx) && !sweptIDs.contains(.pfNy) {
                cfg.pfNy = cfg.pfNx
            } else if cfg.formulation == .lagrangian2D && sweptIDs.contains(.nx2D) && !sweptIDs.contains(.ny2D) {
                cfg.ny2D = cfg.nx2D
            }
        }
        if keepEllOverHConstant && !sweptIDs.contains(.pfNx) && !sweptIDs.contains(.pfNy) && !sweptIDs.contains(.pf1DNe) {
            if cfg.formulation == .phaseField2D &&
                (sweptIDs.contains(.pfEll) || sweptIDs.contains(.pfLx) || sweptIDs.contains(.pfLy)) {
                let baseHx = baseConfig.pfLx / Double(max(1, baseConfig.pfNx))
                let baseHy = baseConfig.pfLy / Double(max(1, baseConfig.pfNy))
                let baseRatioX = max(1.0, baseConfig.pfEll / max(1e-9, baseHx))
                let baseRatioY = max(1.0, baseConfig.pfEll / max(1e-9, baseHy))
                let targetHx = max(1e-6, cfg.pfEll / baseRatioX)
                let targetHy = max(1e-6, cfg.pfEll / baseRatioY)
                let rawNx = cfg.pfLx / targetHx
                let rawNy = cfg.pfLy / targetHy
                cfg.pfNx = rawNx.isFinite ? Int(min(1024.0, max(8.0, rawNx.rounded()))) : baseConfig.pfNx
                cfg.pfNy = rawNy.isFinite ? Int(min(1024.0, max(8.0, rawNy.rounded()))) : baseConfig.pfNy
            } else if cfg.formulation == .phaseField1D &&
                (sweptIDs.contains(.pf1DEll) || sweptIDs.contains(.pf1DLengthL)) {
                let baseH = baseConfig.pf1DLengthL / Double(max(1, baseConfig.pf1DNe))
                let baseRatio = max(1.0, baseConfig.pf1DEll / max(1e-9, baseH))
                let targetH = max(1e-6, cfg.pf1DEll / baseRatio)
                let rawNe = cfg.pf1DLengthL / targetH
                cfg.pf1DNe = rawNe.isFinite ? Int(min(1000.0, max(10.0, rawNe.rounded()))) : baseConfig.pf1DNe
            }
        }
    }
}

public struct SweepAxisSpec: Codable, Equatable, Sendable {
    public var parameterID: SweepParameterID
    public var spacing: SweepSpacingKind
    public var start: Double
    public var end: Double
    public var count: Int
    public var explicitText: String

    public init(
        parameterID: SweepParameterID,
        spacing: SweepSpacingKind = .linear,
        start: Double = 0.2,
        end: Double = 1.0,
        count: Int = 5,
        explicitText: String = "0.2, 0.4, 0.6, 0.8, 1.0"
    ) {
        self.parameterID = parameterID
        self.spacing = spacing
        self.start = start
        self.end = end
        self.count = count
        self.explicitText = explicitText
    }

    public func resolvedValues(isInteger: Bool) -> Result<[Double], SweepAxisError> {
        SweepAxisGenerator.generate(
            spacing: spacing,
            start: start,
            end: end,
            count: count,
            explicitText: explicitText,
            isInteger: isInteger
        )
    }
}

public struct SweepEnsembleSpec: Codable, Equatable, Sendable {
    public var seedParameterID: SweepParameterID
    public var startSeed: Int
    public var count: Int

    public init(seedParameterID: SweepParameterID = .pfLBFGSNoiseSeed, startSeed: Int = 1, count: Int = 8) {
        self.seedParameterID = seedParameterID
        self.startSeed = startSeed
        self.count = count
    }
}

public struct SweepCustomRow: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var label: String
    public var values: [SweepParameterID: SweepParamValue]

    public init(id: UUID = UUID(), label: String = "", values: [SweepParameterID: SweepParamValue] = [:]) {
        self.id = id
        self.label = label
        self.values = values
    }
}

// MARK: - Run Items & Status

public enum SweepRunStatus: Codable, Equatable, Sendable {
    case queued
    case running
    case completed
    case failed(String)
    case cancelled

    public var label: String {
        switch self {
        case .queued: return "queued"
        case .running: return "running"
        case .completed: return "completed"
        case .failed: return "failed"
        case .cancelled: return "cancelled"
        }
    }

    public var isCompleted: Bool {
        if case .completed = self { return true }
        return false
    }

    public var isTerminal: Bool {
        switch self {
        case .completed, .failed, .cancelled: return true
        case .queued, .running: return false
        }
    }
}

public struct SweepGridCoord: Codable, Equatable, Sendable {
    public var ix: Int
    public var iy: Int
    public init(ix: Int, iy: Int) { self.ix = ix; self.iy = iy }
}

public struct SweepRunItem: Identifiable, Sendable {
    public let id: UUID
    public var index: Int
    public var label: String
    public var gridCoord: SweepGridCoord?
    public var parameterValues: [SweepParameterID: SweepParamValue]
    public var config: SimulationModelConfig
    public var status: SweepRunStatus = .queued
    public var progress: Double = 0.0
    public var statusMessage: String = ""
    public var warnings: [String] = []
    public var summary: SweepRunSummary? = nil
    public var scalarTree: SweepScalarTree? = nil
    public var isVisibleInPlots: Bool = true
    public var fullTree: BifurcationTree? = nil
    public var activeContinuationOptions: ContinuationOptions? = nil
    public var activeFormulation: FormulationKind? = nil
    public var activeParamLabel: String? = nil
    public var activeNe: Int? = nil
    public var spilledVCURL: URL? = nil
    public var retainedByteEstimate: Int = 0
    public var isSummaryOnlyFromFile: Bool = false

    public var hasFullSpatialFields: Bool {
        fullTree != nil || spilledVCURL != nil
    }

    public init(
        id: UUID = UUID(),
        index: Int,
        label: String,
        gridCoord: SweepGridCoord? = nil,
        parameterValues: [SweepParameterID: SweepParamValue],
        config: SimulationModelConfig,
        warnings: [String] = []
    ) {
        self.id = id
        self.index = index
        self.label = label
        self.gridCoord = gridCoord
        self.parameterValues = parameterValues
        self.config = config
        self.warnings = warnings
    }
}

// MARK: - Pre-Flight Validation

public enum SweepPreflightValidator {
    public static func validate(
        config: SimulationModelConfig,
        requestedValues: [SweepParameterID: SweepParamValue] = [:]
    ) -> [String] {
        var warnings: [String] = []

        // Flag jitter values in (1e-4, 0.05) that clamp silently up to 0.05
        if let jv = requestedValues[.pfMeshJitter]?.doubleValue, jv > 1e-4 && jv < 0.05 {
            warnings.append(String(format: "Mesh jitter %.3g clamped to 0.05", jv))
        }

        let built = config.normalizedAndValidateFormulas()
        if let err = built.formulaError {
            warnings.append("Invalid model: \(err)")
            return warnings
        }
        let n = built.normalized

        switch n.formulation {
        case .phaseField2D:
            let hx = n.pfLx / Double(max(1, n.pfNx))
            let hy = n.pfLy / Double(max(1, n.pfNy))
            let h = max(hx, hy)
            let ratio = n.pfEll / max(1e-9, h)
            if ratio < 2.0 {
                warnings.append(String(format: "Under-resolved ℓ/h=%.2f (<2)", ratio))
            }
            if n.pfNx >= 1024 || n.pfNy >= 1024 {
                warnings.append("Mesh clamped to 1024")
            }
            let law = n.pfDamageLaw ?? .standardQuadratic
            let compiled = CompiledDamageLaw.resolve(config: law, pfKind: n.pfKind, youngE: n.pfYoungE, gc: n.pfGc, ell: n.pfEll)
            let val = compiled.validate(youngE: n.pfYoungE, gc: n.pfGc, ell: n.pfEll)
            if let ellMax = val.ellMax, n.pfEll > ellMax {
                warnings.append(String(format: "ℓ=%.3g > ℓ_max=%.3g", n.pfEll, ellMax))
            }
            if !val.isValid {
                warnings.append(contentsOf: val.errors)
            }
        case .phaseField1D:
            let h = n.pf1DLengthL / Double(max(1, n.pf1DNe))
            let ratio = n.pf1DEll / max(1e-9, h)
            if ratio < 2.0 {
                warnings.append(String(format: "Under-resolved ℓ/h=%.2f (<2)", ratio))
            }
            if n.pf1DNe >= 1000 {
                warnings.append("Ne clamped to 1000")
            }
            let law = n.pf1DDamageLaw ?? .standardQuadratic
            let compiled = CompiledDamageLaw.resolve(config: law, pfKind: n.pf1DKind, youngE: n.pf1DYoungE, gc: n.pf1DGc, ell: n.pf1DEll)
            let val = compiled.validate(youngE: n.pf1DYoungE, gc: n.pf1DGc, ell: n.pf1DEll)
            if let ellMax = val.ellMax, n.pf1DEll > ellMax {
                warnings.append(String(format: "ℓ=%.3g > ℓ_max=%.3g", n.pf1DEll, ellMax))
            }
            if !val.isValid {
                warnings.append(contentsOf: val.errors)
            }
        default:
            break
        }
        return warnings
    }

    public static func estimateTreeBytes(_ tree: BifurcationTree) -> Int {
        func pointBytes(_ pt: BranchPoint) -> Int {
            var b = pt.w.count * 8 + pt.lowestEigs.count * 8 + 256
            b += (pt.substrateSlip?.count ?? 0) * 4
            b += (pt.substratePlasticStrain?.count ?? 0) * 4
            b += (pt.substrateVonMises?.count ?? 0) * 4
            b += (pt.escapeEigenmode?.count ?? 0) * 4
            return b
        }
        var total = 0
        for br in tree.branches {
            for pt in br.points { total += pointBytes(pt) }
            for pt in br.folds { total += pointBytes(pt) }
            for pt in br.maxwells { total += pointBytes(pt) }
        }
        for pt in tree.trivialSamples { total += pointBytes(pt) }
        for sbp in tree.secondaryBifurcations {
            total += (sbp.w.count + sbp.nullVector.count) * 8 + 256
        }
        for tbp in tree.trivialBifurcations {
            total += tbp.vC.count * 8 + 128
        }
        return total
    }
}

// MARK: - Persistent Study Document (.vcsweep)

public struct SweepStudyRunRecord: Codable, Sendable {
    public var index: Int
    public var label: String
    public var gridCoord: SweepGridCoord?
    public var parameterValues: [SweepParameterID: SweepParamValue]
    public var status: SweepRunStatus
    public var summary: SweepRunSummary?
    public var scalarTree: SweepScalarTree?
    public var isVisibleInPlots: Bool
}

public struct SweepStudyDocument: Codable, Sendable {
    public static let fileExtension = "vcsweep"
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var baseConfig: SimulationModelConfig
    public var mode: SweepMode
    public var axis1: SweepAxisSpec
    public var axis2: SweepAxisSpec
    public var ensemble: SweepEnsembleSpec
    public var customColumns: [SweepParameterID]
    public var customRows: [SweepCustomRow]
    public var linkedOptions: SweepLinkedOptions
    public var maxConcurrency: Int
    public var runs: [SweepStudyRunRecord]

    public init(
        schemaVersion: Int = currentSchemaVersion,
        baseConfig: SimulationModelConfig,
        mode: SweepMode,
        axis1: SweepAxisSpec,
        axis2: SweepAxisSpec,
        ensemble: SweepEnsembleSpec,
        customColumns: [SweepParameterID],
        customRows: [SweepCustomRow],
        linkedOptions: SweepLinkedOptions,
        maxConcurrency: Int,
        runs: [SweepStudyRunRecord]
    ) {
        self.schemaVersion = schemaVersion
        self.baseConfig = baseConfig
        self.mode = mode
        self.axis1 = axis1
        self.axis2 = axis2
        self.ensemble = ensemble
        self.customColumns = customColumns
        self.customRows = customRows
        self.linkedOptions = linkedOptions
        self.maxConcurrency = maxConcurrency
        self.runs = runs
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, baseConfig, mode, axis1, axis2, ensemble
        case customColumns, customRows, linkedOptions, maxConcurrency, runs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        baseConfig = try c.decode(SimulationModelConfig.self, forKey: .baseConfig)
        mode = try c.decodeIfPresent(SweepMode.self, forKey: .mode) ?? .sweep1D
        axis1 = try c.decode(SweepAxisSpec.self, forKey: .axis1)
        axis2 = try c.decode(SweepAxisSpec.self, forKey: .axis2)
        ensemble = try c.decodeIfPresent(SweepEnsembleSpec.self, forKey: .ensemble) ?? SweepEnsembleSpec()
        customColumns = try c.decodeIfPresent([SweepParameterID].self, forKey: .customColumns) ?? []
        customRows = try c.decodeIfPresent([SweepCustomRow].self, forKey: .customRows) ?? []
        linkedOptions = try c.decodeIfPresent(SweepLinkedOptions.self, forKey: .linkedOptions) ?? SweepLinkedOptions()
        maxConcurrency = try c.decodeIfPresent(Int.self, forKey: .maxConcurrency) ?? 1
        runs = try c.decodeIfPresent([SweepStudyRunRecord].self, forKey: .runs) ?? []
    }
}
