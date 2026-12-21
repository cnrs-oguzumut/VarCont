import Foundation
import AppKit
import UniformTypeIdentifiers
import VarContCore

/// Complete snapshot of all model, potential, mesh, substrate, disorder, continuation, and L-BFGS settings.
/// Decoupled from `@Observable @MainActor` UI state so models can be built cleanly on background threads when loading `.vc` projects.
public struct SimulationModelConfig: Codable, Sendable, Equatable {
    // Preset & formulation
    public var selectedPreset: BuiltinPreset?
    public var formulation: FormulationKind
    public var potentialSelection: PotentialSelection
    public var customFormula: String
    public var customParameters: [NamedParameterItem]

    // 1D Lagrangian / shared foundation
    public var lam1: Double
    public var useElasticFoundation: Bool
    public var lam2: Double

    // 2D Scalar Lagrangian
    public var potential2DSelection: Potential2DSelection
    public var customFormula2D: String
    public var customParameters2D: [NamedParameterItem]
    public var muY2D: Double
    public var couplingC2D: Double
    public var lx2D: Double
    public var ly2D: Double
    public var nx2D: Int
    public var ny2D: Int
    public var transverseBC2D: TransverseBC2D
    public var loadingThetaDeg2D: Double

    // 2D Vectorial Phase-Field Fracture
    public var pfKind: PhaseFieldModelKind
    public var pfIrreversible: Bool
    public var pfIrreversibilityMode: PhaseFieldIrreversibilityMode
    public var pfPlaneKind: PlaneElasticityKind
    public var pfSplit: ElasticEnergySplit
    public var pfIsotropicPreset: IsotropicMaterialPreset
    public var pfNormalizeIsoE: Bool
    public var pfYoungE: Double
    public var pfPoissonNu: Double
    public var pfCubicPreset: CubicCrystalPreset
    public var pfCubicC11: Double
    public var pfCubicC12: Double
    public var pfCubicC44: Double
    public var pfNormalizeCubicByE: Bool
    public var pfCubicTextureF: Double
    public var pfCubicAngleDeg: Double
    public var pfPolycrystal: PolycrystalConfig2D? = nil
    public var pfGeometry: MacroscopicGeometryConfig2D? = nil
    public var pfGc: Double
    public var pfUseGcDisorder: Bool
    public var pfGcDisorderSigma: Double
    public var pfGcCorrelationLength: Double
    public var pfGcDisorderSeed: Int
    public var pfEll: Double
    public var pfKRes: Double
    public var pfIntactAlphaThreshold: Double? = 0.10
    public var pfDamageLaw: PhaseFieldDamageLawConfig? = nil
    public var pfSubstratePlasticity: SubstratePlasticityKind
    public var pfSubstrateYieldStress: Double
    public var pfSubstrateHardeningH: Double
    public var pfUseBilayerSubstrate: Bool
    public var pfBilayerFreeFilmEdges: Bool? = false
    public var pfSubLaw: ContinuumSubstrateLaw
    public var pfSubYoungE: Double
    public var pfSubPoissonNu: Double
    public var pfSubThicknessRatio: Double
    public var pfSubYieldStress: Double
    public var pfSubHardeningH: Double
    public var pfOutOfPlane: OutOfPlanePlateConfig2D? = nil
    public var pfLoadingKind: PhaseFieldLoadingKind
    public var pfCustomE11: Double
    public var pfCustomE22: Double
    public var pfCustomE12: Double
    public var pfNotchKind: PhaseFieldNotchKind
    public var pfPinholeCount: Int
    public var pfPinholeRadius: Double
    public var pfPinholeSeed: Int
    public var pfBCX: EdgeBC2D
    public var pfBCY: EdgeBC2D
    public var pfLx: Double
    public var pfLy: Double
    public var pfNx: Int
    public var pfNy: Int
    public var pfUseMeshJitter: Bool
    public var pfMeshJitter: Double
    public var pfLastMeshJitter: Double
    public var pfMeshJitterSeed: Int? = 12345
    public var pfElementTopology: ElementTopology2D? = nil
    public var pfTriRefinementRatio: Double? = nil
    public var pfSolverMode: PhaseFieldSolverMode
    public var pfLBFGSBackend: PhaseFieldLBFGSBackend
    public var pfLBFGSPreconditioner: PhaseFieldPreconditionerKind
    public static let defaultLBFGSMaxItersPerStep: Int = 10_000
    public static let minLBFGSMaxItersPerStep: Int = 200
    public static let maxLBFGSMaxItersPerStep: Int = 200_000
    public static let defaultTRONMaxNewtonIters: Int = 120
    public static let minTRONMaxNewtonIters: Int = 10
    public static let maxTRONMaxNewtonIters: Int = 2_000
    public static let defaultTRONMaxCGIters: Int = 80
    public static let minTRONMaxCGIters: Int = 10
    public static let maxTRONMaxCGIters: Int = 500

    public var pfLBFGSLoadSteps: Int
    public var pfLBFGSHistoryM: Int
    public var pfLBFGSMaxItersPerStep: Int? = nil
    public var pfTRONMaxNewtonIters: Int? = nil
    public var pfTRONMaxCGIters: Int? = nil
    public var pfLBFGSGradTol: Double

    public var clampedLBFGSMaxItersPerStep: Int {
        max(
            Self.minLBFGSMaxItersPerStep,
            min(Self.maxLBFGSMaxItersPerStep, pfLBFGSMaxItersPerStep ?? Self.defaultLBFGSMaxItersPerStep)
        )
    }

    public var clampedTRONMaxNewtonIters: Int {
        max(
            Self.minTRONMaxNewtonIters,
            min(Self.maxTRONMaxNewtonIters, pfTRONMaxNewtonIters ?? Self.defaultTRONMaxNewtonIters)
        )
    }

    public var clampedTRONMaxCGIters: Int {
        max(
            Self.minTRONMaxCGIters,
            min(Self.maxTRONMaxCGIters, pfTRONMaxCGIters ?? Self.defaultTRONMaxCGIters)
        )
    }
    public var pfLBFGSNoiseAmp: Double
    public var pfLBFGSNoiseSeed: Int
    public var pfLBFGSComputeStability: Bool
    public var pfLBFGSAlgorithm3Escape: Bool? = false
    public var pfLiveInnerPreview: Bool
    public var pfRecordInnerSteps: Bool
    public var pfInnerFrameStride: Int
    public var pfPDASConicStability: Bool? = true
    public var pfUseGPUAcceleration: Bool? = false
    public var pfAdaptiveLoadStepping: Bool? = false

    // 1D Elastic L-BFGS
    public var oneDSolverMode: PhaseFieldSolverMode
    public var oneDSweepDirection: OneDSweepDirection
    public var oneDLBFGSLoadSteps: Int
    public var oneDLBFGSGradTol: Double
    public var oneDLBFGSNoiseAmp: Double

    // 1D Phase-Field Fracture
    public var pf1DSolverMode: PhaseFieldSolverMode
    public var pf1DKind: PhaseFieldModelKind
    public var pf1DDamageLaw: PhaseFieldDamageLawConfig? = nil
    public var pf1DSplit: PhaseField1DSplitKind
    public var pf1DIrreversible: Bool
    public var pf1DIrreversibilityMode: PhaseFieldIrreversibilityMode
    public var pf1DYoungE: Double
    public var pf1DGc: Double
    public var pf1DEll: Double
    public var pf1DKRes: Double
    public var pf1DLengthL: Double
    public var pf1DNe: Int
    public var pf1DBC: EdgeBC1D
    public var pf1DSubstrateMode: SubstrateMode1D
    public var pf1DInterfaceLaw: SubstratePlasticityKind
    public var pf1DInterfaceYieldStress: Double
    public var pf1DInterfaceHardeningH: Double
    public var pf1DSubLaw: SubstrateLaw1D
    public var pf1DSubYoungE: Double
    public var pf1DSubThicknessRatio: Double
    public var pf1DSubYieldStress: Double
    public var pf1DSubHardeningH: Double
    public var pf1DNotchKind: PhaseField1DNotchKind
    public var pf1DUseGcDisorder: Bool
    public var pf1DGcDisorderSigma: Double
    public var pf1DGcCorrelationLength: Double
    public var pf1DGcDisorderSeed: Int
    public var pf1DSweepDirection: OneDSweepDirection

    // 1D Eulerian & 1D P1/Hermite mesh
    public var alpha: Double
    public var cSym: Double
    public var eulerianParam: EulerianParameterKind
    public var twoWellA: Double
    public var initialMuUnfolded: Double
    public var ne: Int
    public var meshBeta: Double
    public var meshCenterGraded: Bool

    // Continuation & Recursive Bifurcation
    public var muScanMin: Double
    public var muScanMax: Double
    public var muMin: Double
    public var muMax: Double
    public var maxPrimaryModes: Int
    public var maxDepth: Int
    public var maxTotalBranches: Int
    public var traceBothSignsEven: Bool
    public var traceBothSignsOdd: Bool
    public var traceBothSignsSecondary: Bool
    public var deduplicateMirrorTwins: Bool
    public var autoPinEvenInterior: Bool
    public var computeH1: Bool
    public var thetaMu: Double
    public var dsInit: Double
    public var dsMax: Double
    public var maxSteps: Int

    public var pf1DRequiresLBFGS: Bool {
        guard formulation == .phaseField1D else { return false }
        let plasticInt = (pf1DSubstrateMode != .none && pf1DInterfaceLaw == .elastoplastic)
        let plasticSub = (pf1DSubstrateMode == .deformableContinuum && pf1DSubLaw == .elastoplastic)
        return plasticInt || plasticSub
    }

    public func resolvePotential() -> Result<any PotentialFunction, Error> {
        switch potentialSelection {
        case .st21:
            return .success(ST21Potential())
        case .buriedATWReduced:
            return .success(BuriedATWPotential(reduced: true))
        case .buriedATWOriginal:
            return .success(BuriedATWPotential(reduced: false))
        case .smooth2Well:
            return .success(Smooth2WellPotential(a: twoWellA))
        case .st21Eulerian:
            return .success(ST21EulerianPotential())
        case .custom:
            var dict: [String: Double] = [:]
            for item in customParameters {
                let k = item.name.trimmingCharacters(in: .whitespaces)
                if !k.isEmpty { dict[k] = item.value }
            }
            let lowerBound = (formulation == .eulerian) ? 0.0 : -Double.infinity
            let varNames = (formulation == .eulerian) ? ["x", "eta", "u"] : ["x", "eps", "e"]
            let scanMax = max(6.0, muMax)
            do {
                let pot = try CustomExpressionPotential(
                    formula: customFormula,
                    variableNames: varNames,
                    parameters: dict,
                    lowerDomainBound: lowerBound,
                    scanRange: (formulation == .eulerian ? 0.05 : -2.0)...scanMax
                )
                return .success(pot)
            } catch {
                return .failure(error)
            }
        }
    }

    public func resolvePotential2D() -> Result<any Potential2DFunction, Error> {
        switch potential2DSelection {
        case .st21Isotropic:
            return .success(ST21Isotropic2DPotential())
        case .uniaxialDoubleWell:
            return .success(UniaxialDoubleWell2DPotential(muY: muY2D.isFinite ? muY2D : 1.0))
        case .squareFourWell:
            return .success(SquareFourWell2DPotential(couplingC: couplingC2D.isFinite ? couplingC2D : 0.25))
        case .periodicSlip:
            return .success(PeriodicSlip2DPotential(muY: muY2D.isFinite ? muY2D : 1.0))
        case .custom:
            var dict: [String: Double] = [:]
            for item in customParameters2D {
                let k = item.name.trimmingCharacters(in: .whitespaces)
                if !k.isEmpty { dict[k] = item.value }
            }
            do {
                let pot = try CustomExpression2DPotential(formula: customFormula2D, parameters: dict)
                return .success(pot)
            } catch {
                return .failure(error)
            }
        }
    }

    /// Reconstructs the concrete `VariationalModel` and returns both the normalized config and any formula error.
    public func buildModel() -> (model: (any VariationalModel)?, normalized: SimulationModelConfig, formulaError: String?) {
        var cfg = self
        if cfg.formulation == .phaseField1D {
            if (cfg.pf1DRequiresLBFGS && cfg.pf1DSolverMode != .quasiStaticLBFGS) || cfg.pf1DSolverMode == .newtonTR {
                cfg.pf1DSolverMode = .quasiStaticLBFGS
            }
            let clampedNe = max(10, min(1000, cfg.pf1DNe))
            if clampedNe != cfg.pf1DNe { cfg.pf1DNe = clampedNe }
            let safeL = max(0.05, cfg.pf1DLengthL.isFinite ? cfg.pf1DLengthL : 1.0)
            if safeL != cfg.pf1DLengthL { cfg.pf1DLengthL = safeL }
            let safeE = max(1e-6, cfg.pf1DYoungE.isFinite ? cfg.pf1DYoungE : 1.0)
            if safeE != cfg.pf1DYoungE { cfg.pf1DYoungE = safeE }
            let safeGc = max(1e-7, cfg.pf1DGc.isFinite ? cfg.pf1DGc : 0.1)
            if safeGc != cfg.pf1DGc { cfg.pf1DGc = safeGc }
            let safeEll = max(1e-4, cfg.pf1DEll.isFinite ? cfg.pf1DEll : 0.04)
            if safeEll != cfg.pf1DEll { cfg.pf1DEll = safeEll }
            let safeKRes = max(1e-9, min(0.05, cfg.pf1DKRes.isFinite ? cfg.pf1DKRes : 1e-6))
            if safeKRes != cfg.pf1DKRes { cfg.pf1DKRes = safeKRes }
            let law1D = cfg.pf1DDamageLaw ?? .standardQuadratic
            let compiled1D = CompiledDamageLaw.resolve(
                config: law1D,
                pfKind: cfg.pf1DKind,
                youngE: safeE,
                gc: safeGc,
                ell: safeEll
            )
            if law1D.kind == .custom {
                let val1D = compiled1D.validate(youngE: safeE, gc: safeGc, ell: safeEll)
                if !val1D.isValid {
                    return (nil, cfg, val1D.errors.joined(separator: " "))
                }
            }
            let needsIrrev1D = compiled1D.requiresIrreversibility
            if needsIrrev1D && !cfg.pf1DIrreversible { cfg.pf1DIrreversible = true }
            let effectiveIrrev = needsIrrev1D ? true : cfg.pf1DIrreversible
            let safeLam2 = max(1e-4, cfg.lam2.isFinite ? cfg.lam2 : 0.1)
            let subMat = SubstrateMaterial1D(
                law: cfg.pf1DSubLaw,
                youngE: max(1e-6, cfg.pf1DSubYoungE.isFinite ? cfg.pf1DSubYoungE : 0.25),
                thicknessRatio: max(1e-4, cfg.pf1DSubThicknessRatio.isFinite ? cfg.pf1DSubThicknessRatio : 3.0),
                yieldStress: max(1e-7, cfg.pf1DSubYieldStress.isFinite ? cfg.pf1DSubYieldStress : 0.08),
                hardeningH: max(0.0, cfg.pf1DSubHardeningH.isFinite ? cfg.pf1DSubHardeningH : 0.02)
            )
            let model = PhaseField1DModel(
                youngE: safeE,
                pfKind: cfg.pf1DKind,
                damageLawConfig: law1D,
                splitKind: cfg.pf1DSplit,
                gc: safeGc,
                ell: safeEll,
                kRes: safeKRes,
                substrateMode: cfg.pf1DSubstrateMode,
                lam2: cfg.pf1DSubstrateMode == .none ? .infinity : safeLam2,
                interfacePlasticity: cfg.pf1DSubstrateMode == .none ? .linearElastic : cfg.pf1DInterfaceLaw,
                interfaceYieldStress: max(1e-6, cfg.pf1DInterfaceYieldStress),
                interfaceHardeningH: max(0.0, cfg.pf1DInterfaceHardeningH),
                substrate: subMat,
                irreversible: effectiveIrrev,
                irreversibilityMode: cfg.pf1DIrreversibilityMode,
                notchKind: cfg.pf1DNotchKind,
                gcDisorderSigma: cfg.pf1DUseGcDisorder ? min(1.0, max(0.0, cfg.pf1DGcDisorderSigma)) : 0.0,
                gcCorrelationLength: max(1e-3, cfg.pf1DGcCorrelationLength),
                gcDisorderSeed: UInt64(bitPattern: Int64(cfg.pf1DGcDisorderSeed)),
                ne: clampedNe,
                lengthL: safeL,
                bc: cfg.pf1DBC,
                meshBeta: 0.0,
                meshCenterGraded: false
            )
            return (model, cfg, nil)
        }

        if cfg.formulation == .phaseField2D {
            let oopEnabled = (cfg.pfOutOfPlane?.enabled == true)
            if oopEnabled {
                if cfg.pfSolverMode != .quasiStaticLBFGS {
                    cfg.pfSolverMode = .quasiStaticLBFGS
                }
                cfg.pfElementTopology = .q1Quad
                if var g = cfg.pfGeometry {
                    g.elementTopology = .q1Quad
                    cfg.pfGeometry = g
                }
            }
            let customGeomActive = (cfg.pfGeometry?.enabled == true)
            let minNx = (!customGeomActive && cfg.pfBCX == .periodic) ? 3 : 4
            let minNy = (!customGeomActive && cfg.pfBCY == .periodic) ? 3 : 4
            let maxMesh = 1024
            let clampedNx = max(minNx, min(maxMesh, cfg.pfNx))
            if clampedNx != cfg.pfNx { cfg.pfNx = clampedNx }
            let clampedNy = max(minNy, min(maxMesh, cfg.pfNy))
            if clampedNy != cfg.pfNy { cfg.pfNy = clampedNy }
            let safeLx = max(0.05, cfg.pfLx.isFinite ? cfg.pfLx : 1.0)
            if safeLx != cfg.pfLx { cfg.pfLx = safeLx }
            let safeLy = max(0.05, cfg.pfLy.isFinite ? cfg.pfLy : 0.6)
            if safeLy != cfg.pfLy { cfg.pfLy = safeLy }
            let safeE = max(1e-6, cfg.pfYoungE.isFinite ? cfg.pfYoungE : 1.0)
            if safeE != cfg.pfYoungE { cfg.pfYoungE = safeE }
            let minNu = (cfg.pfSplit == .miehe) ? 0.0 : -0.95
            let safeNu = min(0.499, max(minNu, cfg.pfPoissonNu.isFinite ? cfg.pfPoissonNu : 0.25))
            if safeNu != cfg.pfPoissonNu { cfg.pfPoissonNu = safeNu }
            let safeGc = max(1e-8, cfg.pfGc.isFinite ? cfg.pfGc : 0.5)
            if safeGc != cfg.pfGc { cfg.pfGc = safeGc }
            let safeEll = max(1e-4, cfg.pfEll.isFinite ? cfg.pfEll : 0.08)
            if safeEll != cfg.pfEll { cfg.pfEll = safeEll }
            let safeKRes = max(0.0, min(0.1, cfg.pfKRes.isFinite ? cfg.pfKRes : 1e-6))
            if safeKRes != cfg.pfKRes { cfg.pfKRes = safeKRes }
            let rawIntactAlphaTh = cfg.pfIntactAlphaThreshold ?? 0.10
            let safeIntactAlphaTh = min(0.99, max(0.01, rawIntactAlphaTh.isFinite ? rawIntactAlphaTh : 0.10))
            if cfg.pfIntactAlphaThreshold != safeIntactAlphaTh { cfg.pfIntactAlphaThreshold = safeIntactAlphaTh }
            let safeLam2 = max(1e-4, cfg.lam2.isFinite ? cfg.lam2 : 0.35)
            if cfg.useElasticFoundation && safeLam2 != cfg.lam2 { cfg.lam2 = safeLam2 }
            let effectiveLam2 = cfg.useElasticFoundation ? safeLam2 : .infinity

            let safeF = min(1.0, max(0.0, cfg.pfCubicTextureF.isFinite ? cfg.pfCubicTextureF : 0.0))
            if safeF != cfg.pfCubicTextureF { cfg.pfCubicTextureF = safeF }
            let safePhi = cfg.pfCubicAngleDeg.isFinite ? cfg.pfCubicAngleDeg : 0.0
            if safePhi != cfg.pfCubicAngleDeg { cfg.pfCubicAngleDeg = safePhi }
            let sc11 = max(1e-6, cfg.pfCubicC11.isFinite ? cfg.pfCubicC11 : 247.0)
            if sc11 != cfg.pfCubicC11 { cfg.pfCubicC11 = sc11 }
            let sc44 = max(1e-6, cfg.pfCubicC44.isFinite ? cfg.pfCubicC44 : 122.0)
            if sc44 != cfg.pfCubicC44 { cfg.pfCubicC44 = sc44 }
            let sc12 = min(0.995 * sc11, max(-0.495 * sc11, cfg.pfCubicC12.isFinite ? cfg.pfCubicC12 : 153.0))
            if sc12 != cfg.pfCubicC12 { cfg.pfCubicC12 = sc12 }
            let sanitizedPoly = cfg.pfPolycrystal?.sanitized()
            if cfg.pfPolycrystal != sanitizedPoly { cfg.pfPolycrystal = sanitizedPoly }

            if !cfg.pfUseMeshJitter && cfg.pfMeshJitter > 1e-4 {
                cfg.pfUseMeshJitter = true
            }
            if cfg.pfUseMeshJitter && cfg.pfMeshJitter < 0.05 {
                cfg.pfMeshJitter = max(0.05, min(0.25, cfg.pfLastMeshJitter))
            }
            let rawJitter = cfg.pfUseMeshJitter ? cfg.pfMeshJitter : 0.0
            let safeJitter = min(0.25, max(0.0, rawJitter.isFinite ? rawJitter : 0.0))
            if cfg.pfUseMeshJitter && safeJitter != cfg.pfMeshJitter { cfg.pfMeshJitter = safeJitter }
            let safeJitterSeed = UInt64(
                bitPattern: Int64(
                    cfg.pfMeshJitterSeed ?? ((cfg.useElasticFoundation && cfg.pfUseBilayerSubstrate && !customGeomActive) ? 42 : 12345)
                )
            )

            let mat = ElasticMaterial2D(
                youngE: safeE,
                poissonNu: safeNu,
                planeKind: cfg.pfPlaneKind,
                split: cfg.pfSplit,
                cubicTextureF: safeF,
                cubicAngleDeg: safePhi,
                cubicSingleCrystal: (sc11, sc12, sc44),
                normalizeCubicByYoungE: cfg.pfNormalizeCubicByE
            )
            let law2D = cfg.pfDamageLaw ?? .standardQuadratic
            let compiled2D = CompiledDamageLaw.resolve(
                config: law2D,
                pfKind: cfg.pfKind,
                youngE: mat.youngE,
                gc: safeGc,
                ell: safeEll
            )
            if law2D.kind == .custom {
                let val2D = compiled2D.validate(youngE: mat.youngE, gc: safeGc, ell: safeEll)
                if !val2D.isValid {
                    return (nil, cfg, val2D.errors.joined(separator: " "))
                }
            }
            let needsIrrev2D = compiled2D.requiresIrreversibility
            if needsIrrev2D && !cfg.pfIrreversible { cfg.pfIrreversible = true }
            let effectiveIrrev = needsIrrev2D ? true : cfg.pfIrreversible
            let safeSigmaG = cfg.pfUseGcDisorder ? min(1.0, max(0.0, cfg.pfGcDisorderSigma.isFinite ? cfg.pfGcDisorderSigma : 0.25)) : 0.0
            if cfg.pfUseGcDisorder && safeSigmaG != cfg.pfGcDisorderSigma { cfg.pfGcDisorderSigma = safeSigmaG }
            let safeXiG = max(1e-3, cfg.pfGcCorrelationLength.isFinite ? cfg.pfGcCorrelationLength : max(2.0 * safeEll, 0.20))
            if cfg.pfUseGcDisorder && safeXiG != cfg.pfGcCorrelationLength { cfg.pfGcCorrelationLength = safeXiG }
            let safePinCount = max(1, min(500, cfg.pfPinholeCount))
            if safePinCount != cfg.pfPinholeCount { cfg.pfPinholeCount = safePinCount }
            let safePinRad = max(0.0, cfg.pfPinholeRadius.isFinite ? cfg.pfPinholeRadius : safeEll)
            if safePinRad != cfg.pfPinholeRadius { cfg.pfPinholeRadius = safePinRad }

            let safeSubTauY = max(1e-5, cfg.pfSubstrateYieldStress.isFinite ? cfg.pfSubstrateYieldStress : 0.5)
            if cfg.useElasticFoundation && cfg.pfSubstratePlasticity != .linearElastic && safeSubTauY != cfg.pfSubstrateYieldStress {
                cfg.pfSubstrateYieldStress = safeSubTauY
            }
            let safeSubHardH = max(0.0, cfg.pfSubstrateHardeningH.isFinite ? cfg.pfSubstrateHardeningH : 0.0)
            if cfg.useElasticFoundation && cfg.pfSubstratePlasticity != .linearElastic && safeSubHardH != cfg.pfSubstrateHardeningH {
                cfg.pfSubstrateHardeningH = safeSubHardH
            }

            if cfg.useElasticFoundation && cfg.pfUseBilayerSubstrate {
                let safeSubE = max(1e-6, cfg.pfSubYoungE.isFinite ? cfg.pfSubYoungE : 0.25)
                if safeSubE != cfg.pfSubYoungE { cfg.pfSubYoungE = safeSubE }
                let safeSubNu = min(0.495, max(-0.9, cfg.pfSubPoissonNu.isFinite ? cfg.pfSubPoissonNu : 0.35))
                if safeSubNu != cfg.pfSubPoissonNu { cfg.pfSubPoissonNu = safeSubNu }
                let safeSubEta = max(1e-4, cfg.pfSubThicknessRatio.isFinite ? cfg.pfSubThicknessRatio : 2.0)
                if safeSubEta != cfg.pfSubThicknessRatio { cfg.pfSubThicknessRatio = safeSubEta }
                let safeSubSigY = max(1e-7, cfg.pfSubYieldStress.isFinite ? cfg.pfSubYieldStress : 0.15)
                if cfg.pfSubLaw == .elastoplasticJ2 && safeSubSigY != cfg.pfSubYieldStress { cfg.pfSubYieldStress = safeSubSigY }
                let safeSubH = max(0.0, cfg.pfSubHardeningH.isFinite ? cfg.pfSubHardeningH : 0.0)
                if cfg.pfSubLaw == .elastoplasticJ2 && safeSubH != cfg.pfSubHardeningH { cfg.pfSubHardeningH = safeSubH }

                let subMat = J2SubstrateMaterial2D(
                    law: cfg.pfSubLaw,
                    youngE: safeSubE,
                    poissonNu: safeSubNu,
                    planeKind: cfg.pfPlaneKind,
                    yieldStress: safeSubSigY,
                    hardeningH: safeSubH,
                    thicknessRatio: safeSubEta
                )
                if customGeomActive, let geomCfg = cfg.pfGeometry {
                    var effGeom = geomCfg
                    if oopEnabled { effGeom.elementTopology = .q1Quad }
                    cfg.pfGeometry = effGeom
                    if oopEnabled { cfg.pfElementTopology = .q1Quad }
                    let biBuilt = MacroscopicQuadMesher2D.buildBilayer(
                        config: effGeom,
                        nx: clampedNx,
                        ny: clampedNy,
                        lx: safeLx,
                        ly: safeLy,
                        meshJitter: safeJitter,
                        meshJitterSeed: safeJitterSeed,
                        polycrystalConfig: sanitizedPoly
                    )
                    let filmModel = PhaseFieldFracture2DModel(
                        material: mat,
                        pfKind: cfg.pfKind,
                        damageLawConfig: law2D,
                        gc: safeGc,
                        ell: safeEll,
                        kRes: safeKRes,
                        intactAlphaThreshold: safeIntactAlphaTh,
                        lam2: .infinity,
                        substratePlasticity: .linearElastic,
                        irreversible: effectiveIrrev,
                        irreversibilityMode: cfg.pfIrreversibilityMode,
                        loadingKind: .uniaxialStrain,
                        customE0: (1.0, 0.0, 0.0),
                        notchKind: .none,
                        gcDisorderSigma: safeSigmaG,
                        gcCorrelationLength: safeXiG,
                        gcDisorderSeed: UInt64(bitPattern: Int64(cfg.pfGcDisorderSeed)),
                        pinholeCount: safePinCount,
                        pinholeRadius: safePinRad,
                        pinholeSeed: UInt64(bitPattern: Int64(cfg.pfPinholeSeed)),
                        polycrystal: sanitizedPoly,
                        mesh: biBuilt.filmMesh,
                        explicitPinnedDamageNodes: biBuilt.pinnedDamageNodes
                    )
                    let model = BilayerFracture2DModel(
                        film: filmModel,
                        subMesh: biBuilt.subMesh,
                        filmToSubElement: biBuilt.filmToSubElement,
                        substrate: subMat,
                        lam2: effectiveLam2,
                        interfacePlasticity: cfg.pfSubstratePlasticity,
                        interfaceYieldStress: safeSubTauY,
                        interfaceHardeningH: safeSubHardH
                    )
                    if oopEnabled, let oop = cfg.pfOutOfPlane {
                        let buckModel = BucklingFracture2DModel(
                            base: .bilayer(model),
                            outOfPlane: oop,
                            fixWz: biBuilt.fixedWzNodes
                        )
                        cfg.pfOutOfPlane = buckModel.outOfPlane
                        return (buckModel, cfg, nil)
                    }
                    return (model, cfg, nil)
                }

                let rectTriTopology = !oopEnabled && ((cfg.pfElementTopology ?? .q1Quad) == .p1Tri)
                let model: BilayerFracture2DModel
                if rectTriTopology {
                    let triBuilt = TriangularMesher2D.buildPlainRect(
                        nx: clampedNx,
                        ny: clampedNy,
                        lx: safeLx,
                        ly: safeLy,
                        bcX: cfg.pfBCX,
                        bcY: cfg.pfBCY,
                        refinementRatio: max(1.0, min(10.0, cfg.pfTriRefinementRatio ?? 3.0)),
                        gradingRate: cfg.pfGeometry?.triGradingRate ?? 1.35,
                        smoothPasses: cfg.pfGeometry?.triSmoothPasses ?? 6,
                        refinementZones: cfg.pfGeometry?.refinementZones ?? [],
                        polycrystalConfig: sanitizedPoly,
                        pinRigidModes: true
                    )
                    let freeFilm = (cfg.pfBilayerFreeFilmEdges ?? false)
                    let filmBCX: EdgeBC2D = (cfg.pfBCX == .periodic) ? .periodic : (freeFilm ? .natural : cfg.pfBCX)
                    let filmBCY: EdgeBC2D = (cfg.pfBCY == .periodic) ? .periodic : (freeFilm ? .natural : cfg.pfBCY)
                    let subM = triBuilt.mesh
                    let tolX = 1e-6 * safeLx
                    let tolY = 1e-6 * safeLy
                    let filmFixU1 = (0..<subM.nNodes).map { nd -> Bool in
                        let onX = (abs(subM.nodeX[nd] - subM.xMin) <= tolX) || (abs(subM.nodeX[nd] - (subM.xMin + safeLx)) <= tolX)
                        let onY = (abs(subM.nodeY[nd] - subM.yMin) <= tolY) || (abs(subM.nodeY[nd] - (subM.yMin + safeLy)) <= tolY)
                        return (filmBCX == .dirichlet && onX) || (filmBCY == .dirichlet && onY)
                    }
                    let filmFixU2 = filmFixU1
                    let filmMesh = QuadMesh2D(
                        triNodeX: subM.nodeX,
                        triNodeY: subM.nodeY,
                        tris: subM.triangleNodeTuples,
                        elemCoords: subM.elemPhysicalCoords,
                        displayVertexX: subM.displayVertexX,
                        displayVertexY: subM.displayVertexY,
                        displayTriIndices: subM.triIndices,
                        displayVertexInterp: subM.displayVertexInterp,
                        displayTriToElement: subM.displayTriToElement,
                        bcX: filmBCX,
                        bcY: filmBCY,
                        lx: subM.lx,
                        ly: subM.ly,
                        xMin: subM.xMin,
                        yMin: subM.yMin,
                        fixedU1Nodes: filmFixU1,
                        fixedU2Nodes: filmFixU2,
                        pinRigidModes: false
                    )
                    let filmModel = PhaseFieldFracture2DModel(
                        material: mat,
                        pfKind: cfg.pfKind,
                        damageLawConfig: law2D,
                        gc: safeGc,
                        ell: safeEll,
                        kRes: safeKRes,
                        intactAlphaThreshold: safeIntactAlphaTh,
                        lam2: .infinity,
                        substratePlasticity: .linearElastic,
                        irreversible: effectiveIrrev,
                        irreversibilityMode: cfg.pfIrreversibilityMode,
                        loadingKind: cfg.pfLoadingKind,
                        customE0: (cfg.pfCustomE11, cfg.pfCustomE22, cfg.pfCustomE12),
                        notchKind: cfg.pfNotchKind,
                        gcDisorderSigma: safeSigmaG,
                        gcCorrelationLength: safeXiG,
                        gcDisorderSeed: UInt64(bitPattern: Int64(cfg.pfGcDisorderSeed)),
                        pinholeCount: safePinCount,
                        pinholeRadius: safePinRad,
                        pinholeSeed: UInt64(bitPattern: Int64(cfg.pfPinholeSeed)),
                        polycrystal: sanitizedPoly,
                        mesh: filmMesh
                    )
                    model = BilayerFracture2DModel(
                        film: filmModel,
                        subMesh: subM,
                        filmToSubElement: Array(0..<filmMesh.elementCount),
                        substrate: subMat,
                        lam2: effectiveLam2,
                        interfacePlasticity: cfg.pfSubstratePlasticity,
                        interfaceYieldStress: safeSubTauY,
                        interfaceHardeningH: safeSubHardH
                    )
                } else {
                    model = BilayerFracture2DModel(
                        material: mat,
                        pfKind: cfg.pfKind,
                        damageLawConfig: law2D,
                        gc: safeGc,
                        ell: safeEll,
                        kRes: safeKRes,
                        intactAlphaThreshold: safeIntactAlphaTh,
                        lam2: effectiveLam2,
                        interfacePlasticity: cfg.pfSubstratePlasticity,
                        interfaceYieldStress: safeSubTauY,
                        interfaceHardeningH: safeSubHardH,
                        substrate: subMat,
                        irreversible: effectiveIrrev,
                        irreversibilityMode: cfg.pfIrreversibilityMode,
                        loadingKind: cfg.pfLoadingKind,
                        customE0: (cfg.pfCustomE11, cfg.pfCustomE22, cfg.pfCustomE12),
                        notchKind: cfg.pfNotchKind,
                        gcDisorderSigma: safeSigmaG,
                        gcCorrelationLength: safeXiG,
                        gcDisorderSeed: UInt64(bitPattern: Int64(cfg.pfGcDisorderSeed)),
                        pinholeCount: safePinCount,
                        pinholeRadius: safePinRad,
                        pinholeSeed: UInt64(bitPattern: Int64(cfg.pfPinholeSeed)),
                        polycrystal: sanitizedPoly,
                        nx: clampedNx,
                        ny: clampedNy,
                        lx: safeLx,
                        ly: safeLy,
                        bcX: cfg.pfBCX,
                        bcY: cfg.pfBCY,
                        filmBCX: (cfg.pfBilayerFreeFilmEdges ?? false) ? .natural : nil,
                        filmBCY: (cfg.pfBilayerFreeFilmEdges ?? false) ? .natural : nil,
                        meshJitter: safeJitter,
                        meshJitterSeed: safeJitterSeed
                    )
                }
                if oopEnabled, let oop = cfg.pfOutOfPlane {
                    let buckModel = BucklingFracture2DModel(base: .bilayer(model), outOfPlane: oop)
                    cfg.pfOutOfPlane = buckModel.outOfPlane
                    return (buckModel, cfg, nil)
                }
                return (model, cfg, nil)
            }

            if customGeomActive, let geomCfg = cfg.pfGeometry {
                var effGeom = geomCfg
                if oopEnabled { effGeom.elementTopology = .q1Quad }
                cfg.pfGeometry = effGeom
                if oopEnabled { cfg.pfElementTopology = .q1Quad }
                let built = MacroscopicQuadMesher2D.buildSingleLayer(
                    config: effGeom,
                    nx: clampedNx,
                    ny: clampedNy,
                    lx: safeLx,
                    ly: safeLy,
                    pinRigidModesIfUnconstrained: !cfg.useElasticFoundation,
                    hasSubstrate: cfg.useElasticFoundation,
                    meshJitter: safeJitter,
                    meshJitterSeed: safeJitterSeed,
                    polycrystalConfig: sanitizedPoly
                )
                let model = PhaseFieldFracture2DModel(
                    material: mat,
                    pfKind: cfg.pfKind,
                    damageLawConfig: law2D,
                    gc: safeGc,
                    ell: safeEll,
                    kRes: safeKRes,
                    intactAlphaThreshold: safeIntactAlphaTh,
                    lam2: effectiveLam2,
                    substratePlasticity: cfg.useElasticFoundation ? cfg.pfSubstratePlasticity : .linearElastic,
                    substrateYieldStress: safeSubTauY,
                    substrateHardeningH: safeSubHardH,
                    irreversible: effectiveIrrev,
                    irreversibilityMode: cfg.pfIrreversibilityMode,
                    loadingKind: .uniaxialStrain,
                    customE0: (1.0, 0.0, 0.0),
                    notchKind: .none,
                    gcDisorderSigma: safeSigmaG,
                    gcCorrelationLength: safeXiG,
                    gcDisorderSeed: UInt64(bitPattern: Int64(cfg.pfGcDisorderSeed)),
                    pinholeCount: safePinCount,
                    pinholeRadius: safePinRad,
                    pinholeSeed: UInt64(bitPattern: Int64(cfg.pfPinholeSeed)),
                    polycrystal: sanitizedPoly,
                    mesh: built.mesh,
                    explicitPinnedDamageNodes: built.pinnedDamageNodes
                )
                if oopEnabled, let oop = cfg.pfOutOfPlane {
                    let buckModel = BucklingFracture2DModel(
                        base: .singleLayer(model),
                        outOfPlane: oop,
                        fixWz: built.fixedWzNodes
                    )
                    cfg.pfOutOfPlane = buckModel.outOfPlane
                    return (buckModel, cfg, nil)
                }
                return (model, cfg, nil)
            }

            let structuredGBPoly: PolycrystalMicrostructure2D? = (sanitizedPoly?.enabled == true && sanitizedPoly?.snapMeshToGB == true)
                ? PolycrystalMicrostructure2D(
                    config: sanitizedPoly!,
                    baseMaterial: mat,
                    lx: safeLx,
                    ly: safeLy,
                    bcX: cfg.pfBCX,
                    bcY: cfg.pfBCY
                )
                : nil
            if !oopEnabled && (cfg.pfElementTopology ?? .q1Quad) == .p1Tri {
                let triBuilt = TriangularMesher2D.buildPlainRect(
                    nx: clampedNx,
                    ny: clampedNy,
                    lx: safeLx,
                    ly: safeLy,
                    bcX: cfg.pfBCX,
                    bcY: cfg.pfBCY,
                    refinementRatio: max(1.0, min(10.0, cfg.pfTriRefinementRatio ?? 3.0)),
                    gradingRate: cfg.pfGeometry?.triGradingRate ?? 1.35,
                    smoothPasses: cfg.pfGeometry?.triSmoothPasses ?? 6,
                    refinementZones: cfg.pfGeometry?.refinementZones ?? [],
                    polycrystalConfig: sanitizedPoly,
                    pinRigidModes: !cfg.useElasticFoundation
                )
                let model = PhaseFieldFracture2DModel(
                    material: mat,
                    pfKind: cfg.pfKind,
                    damageLawConfig: law2D,
                    gc: safeGc,
                    ell: safeEll,
                    kRes: safeKRes,
                    intactAlphaThreshold: safeIntactAlphaTh,
                    lam2: effectiveLam2,
                    substratePlasticity: cfg.useElasticFoundation ? cfg.pfSubstratePlasticity : .linearElastic,
                    substrateYieldStress: safeSubTauY,
                    substrateHardeningH: safeSubHardH,
                    irreversible: effectiveIrrev,
                    irreversibilityMode: cfg.pfIrreversibilityMode,
                    loadingKind: cfg.pfLoadingKind,
                    customE0: (cfg.pfCustomE11, cfg.pfCustomE22, cfg.pfCustomE12),
                    notchKind: cfg.pfNotchKind,
                    gcDisorderSigma: safeSigmaG,
                    gcCorrelationLength: safeXiG,
                    gcDisorderSeed: UInt64(bitPattern: Int64(cfg.pfGcDisorderSeed)),
                    pinholeCount: safePinCount,
                    pinholeRadius: safePinRad,
                    pinholeSeed: UInt64(bitPattern: Int64(cfg.pfPinholeSeed)),
                    polycrystal: sanitizedPoly,
                    mesh: triBuilt.mesh
                )
                return (model, cfg, nil)
            }
            let meshQ1 = QuadMesh2D(
                nx: clampedNx,
                ny: clampedNy,
                lx: safeLx,
                ly: safeLy,
                bcX: cfg.pfBCX,
                bcY: cfg.pfBCY,
                pinRigidModes: !cfg.useElasticFoundation,
                meshJitter: safeJitter,
                meshJitterSeed: safeJitterSeed,
                polycrystalGBSnap: structuredGBPoly
            )
            let model = PhaseFieldFracture2DModel(
                material: mat,
                pfKind: cfg.pfKind,
                damageLawConfig: law2D,
                gc: safeGc,
                ell: safeEll,
                kRes: safeKRes,
                intactAlphaThreshold: safeIntactAlphaTh,
                lam2: effectiveLam2,
                substratePlasticity: cfg.useElasticFoundation ? cfg.pfSubstratePlasticity : .linearElastic,
                substrateYieldStress: safeSubTauY,
                substrateHardeningH: safeSubHardH,
                irreversible: effectiveIrrev,
                irreversibilityMode: cfg.pfIrreversibilityMode,
                loadingKind: cfg.pfLoadingKind,
                customE0: (cfg.pfCustomE11, cfg.pfCustomE22, cfg.pfCustomE12),
                notchKind: cfg.pfNotchKind,
                gcDisorderSigma: safeSigmaG,
                gcCorrelationLength: safeXiG,
                gcDisorderSeed: UInt64(bitPattern: Int64(cfg.pfGcDisorderSeed)),
                pinholeCount: safePinCount,
                pinholeRadius: safePinRad,
                pinholeSeed: UInt64(bitPattern: Int64(cfg.pfPinholeSeed)),
                polycrystal: sanitizedPoly,
                mesh: meshQ1
            )
            if oopEnabled, let oop = cfg.pfOutOfPlane {
                let buckModel = BucklingFracture2DModel(base: .singleLayer(model), outOfPlane: oop)
                cfg.pfOutOfPlane = buckModel.outOfPlane
                return (buckModel, cfg, nil)
            }
            return (model, cfg, nil)
        }

        if cfg.formulation == .lagrangian2D {
            switch cfg.resolvePotential2D() {
            case .failure(let err):
                return (nil, cfg, err.localizedDescription)
            case .success(let pot2D):
                let clampedNx = max(6, min(48, cfg.nx2D))
                if clampedNx != cfg.nx2D { cfg.nx2D = clampedNx }
                let minNy = (cfg.transverseBC2D == .periodic) ? 3 : 4
                let clampedNy = max(minNy, min(48, cfg.ny2D))
                if clampedNy != cfg.ny2D { cfg.ny2D = clampedNy }
                let safeLx = max(0.1, cfg.lx2D.isFinite ? cfg.lx2D : 1.0)
                if safeLx != cfg.lx2D { cfg.lx2D = safeLx }
                let safeLy = max(0.1, cfg.ly2D.isFinite ? cfg.ly2D : 0.7)
                if safeLy != cfg.ly2D { cfg.ly2D = safeLy }
                let safeLam1 = max(1e-4, cfg.lam1.isFinite ? cfg.lam1 : 0.06)
                if safeLam1 != cfg.lam1 { cfg.lam1 = safeLam1 }
                let safeLam2 = max(1e-4, cfg.lam2.isFinite ? cfg.lam2 : 0.65)
                if cfg.useElasticFoundation && safeLam2 != cfg.lam2 { cfg.lam2 = safeLam2 }
                let effectiveLam2 = cfg.useElasticFoundation ? safeLam2 : .infinity
                let safeThetaDeg = cfg.loadingThetaDeg2D.isFinite ? cfg.loadingThetaDeg2D : 0.0
                let mesh2D = BSplineMesh2D(
                    nx: clampedNx,
                    ny: clampedNy,
                    lx: safeLx,
                    ly: safeLy,
                    transverseBC: cfg.transverseBC2D
                )
                let model = ScalarElasticity2DModel(
                    lam1: safeLam1,
                    lam2: effectiveLam2,
                    loadingTheta: safeThetaDeg * Double.pi / 180.0,
                    mesh: mesh2D,
                    potential2D: pot2D
                )
                return (model, cfg, nil)
            }
        }

        switch cfg.resolvePotential() {
        case .failure(let err):
            return (nil, cfg, err.localizedDescription)
        case .success(let pot):
            if cfg.oneDSolverMode == .newtonTR {
                cfg.oneDSolverMode = .quasiStaticLBFGS
            }
            let clampedNe = max(20, min(400, cfg.ne))
            if clampedNe != cfg.ne { cfg.ne = clampedNe }
            let safeBeta = max(0.0, min(12.0, cfg.meshBeta.isFinite ? cfg.meshBeta : 0.0))
            if safeBeta != cfg.meshBeta { cfg.meshBeta = safeBeta }
            let mesh = HermiteMesh1D(ne: clampedNe, beta: safeBeta, center: cfg.meshCenterGraded)
            switch cfg.formulation {
            case .lagrangian, .lagrangian2D, .phaseField2D, .phaseField1D:
                let safeLam1 = max(1e-5, cfg.lam1.isFinite ? cfg.lam1 : 0.0167)
                if safeLam1 != cfg.lam1 { cfg.lam1 = safeLam1 }
                let safeLam2 = max(1e-4, cfg.lam2.isFinite ? cfg.lam2 : 0.45)
                if cfg.useElasticFoundation && safeLam2 != cfg.lam2 { cfg.lam2 = safeLam2 }
                let effectiveLam2 = cfg.useElasticFoundation ? safeLam2 : .infinity
                let model = LagrangianST21Model(lam1: safeLam1, lam2: effectiveLam2, mesh: mesh, potential: pot)
                return (model, cfg, nil)
            case .eulerian:
                let safeAlpha = max(1e-8, cfg.alpha.isFinite ? cfg.alpha : 1.2e-3)
                if safeAlpha != cfg.alpha { cfg.alpha = safeAlpha }
                let safeCSym = max(0.0, cfg.cSym.isFinite ? cfg.cSym : 0.0)
                if safeCSym != cfg.cSym { cfg.cSym = safeCSym }
                let safeLam2 = max(1e-4, cfg.lam2.isFinite ? cfg.lam2 : 0.45)
                if cfg.useElasticFoundation && safeLam2 != cfg.lam2 { cfg.lam2 = safeLam2 }
                let effectiveLam2 = cfg.useElasticFoundation ? safeLam2 : .infinity
                let model = EulerianAntiCrackModel(
                    alpha: safeAlpha,
                    cSym: safeCSym,
                    lam2: effectiveLam2,
                    paramKind: cfg.eulerianParam,
                    mesh: mesh,
                    potential: pot
                )
                return (model, cfg, nil)
            }
        }
    }

    /// Fast scalar-only normalization and formula/damage-law validation without constructing any FEM mesh or solver matrices.
    /// Used by `SweepPreflightValidator` so `rebuildQueue()` stays instantaneous on `@MainActor`.
    public func normalizedAndValidateFormulas() -> (normalized: SimulationModelConfig, formulaError: String?) {
        var cfg = self
        switch cfg.formulation {
        case .phaseField1D:
            if (cfg.pf1DRequiresLBFGS && cfg.pf1DSolverMode != .quasiStaticLBFGS) || cfg.pf1DSolverMode == .newtonTR {
                cfg.pf1DSolverMode = .quasiStaticLBFGS
            }
            cfg.pf1DNe = max(10, min(1000, cfg.pf1DNe))
            cfg.pf1DLengthL = max(0.05, cfg.pf1DLengthL.isFinite ? cfg.pf1DLengthL : 1.0)
            cfg.pf1DYoungE = max(1e-6, cfg.pf1DYoungE.isFinite ? cfg.pf1DYoungE : 1.0)
            cfg.pf1DGc = max(1e-7, cfg.pf1DGc.isFinite ? cfg.pf1DGc : 0.1)
            cfg.pf1DEll = max(1e-4, cfg.pf1DEll.isFinite ? cfg.pf1DEll : 0.04)
            cfg.pf1DKRes = max(1e-9, min(0.05, cfg.pf1DKRes.isFinite ? cfg.pf1DKRes : 1e-6))
            let law1D = cfg.pf1DDamageLaw ?? .standardQuadratic
            let compiled1D = CompiledDamageLaw.resolve(
                config: law1D,
                pfKind: cfg.pf1DKind,
                youngE: cfg.pf1DYoungE,
                gc: cfg.pf1DGc,
                ell: cfg.pf1DEll
            )
            if law1D.kind == .custom {
                let val1D = compiled1D.validate(youngE: cfg.pf1DYoungE, gc: cfg.pf1DGc, ell: cfg.pf1DEll)
                if !val1D.isValid {
                    return (cfg, val1D.errors.joined(separator: " "))
                }
            }
            if compiled1D.requiresIrreversibility && !cfg.pf1DIrreversible {
                cfg.pf1DIrreversible = true
            }
            return (cfg, nil)

        case .phaseField2D:
            if cfg.pfOutOfPlane?.enabled == true {
                if cfg.pfSolverMode != .quasiStaticLBFGS {
                    cfg.pfSolverMode = .quasiStaticLBFGS
                }
                cfg.pfElementTopology = .q1Quad
                if var g = cfg.pfGeometry {
                    g.elementTopology = .q1Quad
                    cfg.pfGeometry = g
                }
            }
            let customGeomActive = (cfg.pfGeometry?.enabled == true)
            let minNx = (!customGeomActive && cfg.pfBCX == .periodic) ? 3 : 4
            let minNy = (!customGeomActive && cfg.pfBCY == .periodic) ? 3 : 4
            cfg.pfNx = max(minNx, min(1024, cfg.pfNx))
            cfg.pfNy = max(minNy, min(1024, cfg.pfNy))
            cfg.pfLx = max(0.05, cfg.pfLx.isFinite ? cfg.pfLx : 1.0)
            cfg.pfLy = max(0.05, cfg.pfLy.isFinite ? cfg.pfLy : 0.6)
            cfg.pfYoungE = max(1e-6, cfg.pfYoungE.isFinite ? cfg.pfYoungE : 1.0)
            let minNu = (cfg.pfSplit == .miehe) ? 0.0 : -0.95
            cfg.pfPoissonNu = min(0.499, max(minNu, cfg.pfPoissonNu.isFinite ? cfg.pfPoissonNu : 0.25))
            cfg.pfGc = max(1e-8, cfg.pfGc.isFinite ? cfg.pfGc : 0.5)
            cfg.pfEll = max(1e-4, cfg.pfEll.isFinite ? cfg.pfEll : 0.08)
            cfg.pfKRes = max(0.0, min(0.1, cfg.pfKRes.isFinite ? cfg.pfKRes : 1e-6))
            let sc11Val = max(1e-6, cfg.pfCubicC11.isFinite ? cfg.pfCubicC11 : 247.0)
            let sc44Val = max(1e-6, cfg.pfCubicC44.isFinite ? cfg.pfCubicC44 : 122.0)
            let sc12Val = min(0.995 * sc11Val, max(-0.495 * sc11Val, cfg.pfCubicC12.isFinite ? cfg.pfCubicC12 : 153.0))
            let matVal = ElasticMaterial2D(
                youngE: cfg.pfYoungE,
                poissonNu: cfg.pfPoissonNu,
                planeKind: cfg.pfPlaneKind,
                split: cfg.pfSplit,
                cubicTextureF: min(1.0, max(0.0, cfg.pfCubicTextureF.isFinite ? cfg.pfCubicTextureF : 0.0)),
                cubicAngleDeg: cfg.pfCubicAngleDeg.isFinite ? cfg.pfCubicAngleDeg : 0.0,
                cubicSingleCrystal: (sc11Val, sc12Val, sc44Val),
                normalizeCubicByYoungE: cfg.pfNormalizeCubicByE
            )
            let law2D = cfg.pfDamageLaw ?? .standardQuadratic
            let compiled2D = CompiledDamageLaw.resolve(
                config: law2D,
                pfKind: cfg.pfKind,
                youngE: matVal.youngE,
                gc: cfg.pfGc,
                ell: cfg.pfEll
            )
            if law2D.kind == .custom {
                let val2D = compiled2D.validate(youngE: matVal.youngE, gc: cfg.pfGc, ell: cfg.pfEll)
                if !val2D.isValid {
                    return (cfg, val2D.errors.joined(separator: " "))
                }
            }
            if compiled2D.requiresIrreversibility && !cfg.pfIrreversible {
                cfg.pfIrreversible = true
            }
            return (cfg, nil)

        case .lagrangian2D:
            if case .failure(let err) = cfg.resolvePotential2D() {
                return (cfg, err.localizedDescription)
            }
            cfg.nx2D = max(4, min(48, cfg.nx2D))
            cfg.ny2D = max(4, min(48, cfg.ny2D))
            cfg.lx2D = max(0.05, cfg.lx2D.isFinite ? cfg.lx2D : 1.0)
            cfg.ly2D = max(0.05, cfg.ly2D.isFinite ? cfg.ly2D : 1.0)
            return (cfg, nil)

        case .lagrangian, .eulerian:
            if cfg.oneDSolverMode == .newtonTR {
                cfg.oneDSolverMode = .quasiStaticLBFGS
            }
            if case .failure(let err) = cfg.resolvePotential() {
                return (cfg, err.localizedDescription)
            }
            cfg.ne = max(20, min(400, cfg.ne))
            return (cfg, nil)
        }
    }

    // MARK: - Semantic Equivalence (ignores UUIDs & UI-only preview/recording flags)

    public func isPhysicallyEquivalent(to other: SimulationModelConfig) -> Bool {
        func sameD(_ a: Double, _ b: Double) -> Bool {
            (a.isNaN && b.isNaN) || a == b
        }
        func samePt(_ a: Point2D, _ b: Point2D) -> Bool {
            sameD(a.x, b.x) && sameD(a.y, b.y)
        }
        func samePts(_ a: [Point2D], _ b: [Point2D]) -> Bool {
            guard a.count == b.count else { return false }
            return zip(a, b).allSatisfy(samePt)
        }
        func sameNamedParams(_ a: [NamedParameterItem], _ b: [NamedParameterItem]) -> Bool {
            guard a.count == b.count else { return false }
            for (x, y) in zip(a, b) {
                if x.name != y.name || !sameD(x.value, y.value) { return false }
            }
            return true
        }
        func sameDamageLaw(_ a: PhaseFieldDamageLawConfig?, _ b: PhaseFieldDamageLawConfig?) -> Bool {
            let x = a ?? .standardQuadratic
            let y = b ?? .standardQuadratic
            if x.kind != y.kind || !sameD(x.bordenS, y.bordenS) || !sameD(x.wuSigmaC, y.wuSigmaC) || x.wuSoftening != y.wuSoftening ||
                x.lorentzMode != y.lorentzMode || !sameD(x.lorentzPsiC, y.lorentzPsiC) || !sameD(x.lorentzM, y.lorentzM) || !sameD(x.lorentzP, y.lorentzP) ||
                x.customGFormula != y.customGFormula || x.customWMode != y.customWMode || x.customWFormula != y.customWFormula {
                return false
            }
            guard x.customParameters.count == y.customParameters.count else { return false }
            for (px, py) in zip(x.customParameters, y.customParameters) {
                if px.name != py.name || !sameD(px.value, py.value) { return false }
            }
            return true
        }
        func samePoly(_ a: PolycrystalConfig2D?, _ b: PolycrystalConfig2D?) -> Bool {
            let x = a ?? PolycrystalConfig2D()
            let y = b ?? PolycrystalConfig2D()
            return x.enabled == y.enabled && x.orientationMode == y.orientationMode &&
                x.grainCount == y.grainCount && sameD(x.minMisorientationDeg, y.minMisorientationDeg) &&
                sameD(x.gbToughnessRatio, y.gbToughnessRatio) && x.seed == y.seed && x.snapMeshToGB == y.snapMeshToGB
        }
        func sameOOP(_ a: OutOfPlanePlateConfig2D?, _ b: OutOfPlanePlateConfig2D?) -> Bool {
            let x = a ?? OutOfPlanePlateConfig2D()
            let y = b ?? OutOfPlanePlateConfig2D()
            return x.enabled == y.enabled && sameD(x.thicknessHf, y.thicknessHf) &&
                x.foundationKind == y.foundationKind && sameD(x.kPerp, y.kPerp) &&
                sameD(x.cohesiveGamma, y.cohesiveGamma) && sameD(x.contactPenaltyRatio, y.contactPenaltyRatio) &&
                x.degradeBending == y.degradeBending && sameD(x.imperfectionAmp, y.imperfectionAmp)
        }
        func sameBCRules(_ a: [GeometryBCRule2D], _ b: [GeometryBCRule2D]) -> Bool {
            guard a.count == b.count else { return false }
            for (x, y) in zip(a, b) {
                if x.enabled != y.enabled || x.selector != y.selector || x.kind != y.kind ||
                    !sameD(x.u1Value, y.u1Value) || !sameD(x.u2Value, y.u2Value) || x.fixWz != y.fixWz || !sameD(x.tol, y.tol) ||
                    !sameD(x.boxXMin, y.boxXMin) || !sameD(x.boxXMax, y.boxXMax) || !sameD(x.boxYMin, y.boxYMin) || !sameD(x.boxYMax, y.boxYMax) ||
                    !sameD(x.circleCx, y.circleCx) || !sameD(x.circleCy, y.circleCy) || !sameD(x.circleR, y.circleR) {
                    return false
                }
            }
            return true
        }
        func sameGeometry(_ a: MacroscopicGeometryConfig2D?, _ b: MacroscopicGeometryConfig2D?) -> Bool {
            let x = a ?? MacroscopicGeometryConfig2D()
            let y = b ?? MacroscopicGeometryConfig2D()
            if x.enabled != y.enabled || x.preset != y.preset || x.shape != y.shape ||
                !sameD(x.triGradingRate, y.triGradingRate) ||
                x.triRefineCrackTips != y.triRefineCrackTips ||
                x.triRefineCutouts != y.triRefineCutouts ||
                x.triRefineCurvedBoundaries != y.triRefineCurvedBoundaries ||
                x.triRefineGrainBoundaries != y.triRefineGrainBoundaries ||
                x.triSmoothPasses != y.triSmoothPasses ||
                x.refinementZones.count != y.refinementZones.count ||
                !sameD(x.cornerRadius, y.cornerRadius) || !sameD(x.dogboneGaugeFraction, y.dogboneGaugeFraction) ||
                !sameD(x.dogboneGaugeWidthRatio, y.dogboneGaugeWidthRatio) || !sameD(x.dogboneFilletRadius, y.dogboneFilletRadius) ||
                !sameD(x.lCutFractionX, y.lCutFractionX) || !sameD(x.lCutFractionY, y.lCutFractionY) ||
                !sameD(x.tStemWidthRatio, y.tStemWidthRatio) || !sameD(x.tFlangeHeightRatio, y.tFlangeHeightRatio) ||
                !sameD(x.diskRadius, y.diskRadius) || !samePts(x.polygonVertices, y.polygonVertices) ||
                x.filmBCMode != y.filmBCMode || x.bilayerMode != y.bilayerMode ||
                x.snapBoundaryToSDF != y.snapBoundaryToSDF || x.sdfSmoothPasses != y.sdfSmoothPasses {
                return false
            }
            guard x.cutouts.count == y.cutouts.count, x.preCracks.count == y.preCracks.count else { return false }
            for (cx, cy) in zip(x.cutouts, y.cutouts) {
                if cx.kind != cy.kind || cx.enabled != cy.enabled || !sameD(cx.cx, cy.cx) || !sameD(cx.cy, cy.cy) ||
                    !sameD(cx.rx, cy.rx) || !sameD(cx.ry, cy.ry) || !sameD(cx.cornerRadius, cy.cornerRadius) || !sameD(cx.rotationDeg, cy.rotationDeg) ||
                    cx.edge != cy.edge || !samePts(cx.vertices, cy.vertices) {
                    return false
                }
            }
            for (px, py) in zip(x.preCracks, y.preCracks) {
                if px.enabled != py.enabled || px.mode != py.mode || !sameD(px.x1, py.x1) || !sameD(px.y1, py.y1) ||
                    !sameD(px.x2, py.x2) || !sameD(px.y2, py.y2) || !sameD(px.pinRadiusFactor, py.pinRadiusFactor) {
                    return false
                }
            }
            for (za, zb) in zip(x.refinementZones, y.refinementZones) {
                if za.kind != zb.kind || za.enabled != zb.enabled ||
                    !sameD(za.cx, zb.cx) || !sameD(za.cy, zb.cy) ||
                    !sameD(za.width, zb.width) || !sameD(za.height, zb.height) ||
                    !sameD(za.radius, zb.radius) || !sameD(za.angleDeg, zb.angleDeg) ||
                    !sameD(za.refinementRatio, zb.refinementRatio) {
                    return false
                }
            }
            return sameBCRules(x.bcRules, y.bcRules) && sameBCRules(x.filmBCRules, y.filmBCRules)
        }

        let defaultJitA = (useElasticFoundation && pfUseBilayerSubstrate && pfGeometry?.enabled != true) ? 42 : 12345
        let defaultJitB = (other.useElasticFoundation && other.pfUseBilayerSubstrate && other.pfGeometry?.enabled != true) ? 42 : 12345
        let effTopoA: ElementTopology2D = (pfOutOfPlane?.enabled == true) ? .q1Quad : ((pfGeometry?.enabled == true ? pfGeometry?.elementTopology : pfElementTopology) ?? .q1Quad)
        let effTopoB: ElementTopology2D = (other.pfOutOfPlane?.enabled == true) ? .q1Quad : ((other.pfGeometry?.enabled == true ? other.pfGeometry?.elementTopology : other.pfElementTopology) ?? .q1Quad)
        let effRatioA: Double = (pfGeometry?.enabled == true ? pfGeometry?.triRefinementRatio : pfTriRefinementRatio) ?? 3.0
        let effRatioB: Double = (other.pfGeometry?.enabled == true ? other.pfGeometry?.triRefinementRatio : other.pfTriRefinementRatio) ?? 3.0

        // Compare ignoring UI-only fields: selectedPreset, pfIsotropicPreset, pfCubicPreset, GeometryBCRule2D.label,
        // pfLiveInnerPreview, pfRecordInnerSteps, pfInnerFrameStride, UUIDs
        return formulation == other.formulation &&
            potentialSelection == other.potentialSelection &&
            customFormula == other.customFormula &&
            sameNamedParams(customParameters, other.customParameters) &&
            sameD(lam1, other.lam1) &&
            useElasticFoundation == other.useElasticFoundation &&
            sameD(lam2, other.lam2) &&
            potential2DSelection == other.potential2DSelection &&
            customFormula2D == other.customFormula2D &&
            sameNamedParams(customParameters2D, other.customParameters2D) &&
            sameD(muY2D, other.muY2D) &&
            sameD(couplingC2D, other.couplingC2D) &&
            sameD(lx2D, other.lx2D) &&
            sameD(ly2D, other.ly2D) &&
            nx2D == other.nx2D &&
            ny2D == other.ny2D &&
            transverseBC2D == other.transverseBC2D &&
            sameD(loadingThetaDeg2D, other.loadingThetaDeg2D) &&
            pfKind == other.pfKind &&
            pfIrreversible == other.pfIrreversible &&
            pfIrreversibilityMode == other.pfIrreversibilityMode &&
            pfPlaneKind == other.pfPlaneKind &&
            pfSplit == other.pfSplit &&
            pfNormalizeIsoE == other.pfNormalizeIsoE &&
            sameD(pfYoungE, other.pfYoungE) &&
            sameD(pfPoissonNu, other.pfPoissonNu) &&
            sameD(pfCubicC11, other.pfCubicC11) &&
            sameD(pfCubicC12, other.pfCubicC12) &&
            sameD(pfCubicC44, other.pfCubicC44) &&
            pfNormalizeCubicByE == other.pfNormalizeCubicByE &&
            sameD(pfCubicTextureF, other.pfCubicTextureF) &&
            sameD(pfCubicAngleDeg, other.pfCubicAngleDeg) &&
            samePoly(pfPolycrystal, other.pfPolycrystal) &&
            sameGeometry(pfGeometry, other.pfGeometry) &&
            sameD(pfGc, other.pfGc) &&
            pfUseGcDisorder == other.pfUseGcDisorder &&
            sameD(pfGcDisorderSigma, other.pfGcDisorderSigma) &&
            sameD(pfGcCorrelationLength, other.pfGcCorrelationLength) &&
            pfGcDisorderSeed == other.pfGcDisorderSeed &&
            sameD(pfEll, other.pfEll) &&
            sameD(pfKRes, other.pfKRes) &&
            sameD(pfIntactAlphaThreshold ?? 0.10, other.pfIntactAlphaThreshold ?? 0.10) &&
            sameDamageLaw(pfDamageLaw, other.pfDamageLaw) &&
            pfSubstratePlasticity == other.pfSubstratePlasticity &&
            sameD(pfSubstrateYieldStress, other.pfSubstrateYieldStress) &&
            sameD(pfSubstrateHardeningH, other.pfSubstrateHardeningH) &&
            pfUseBilayerSubstrate == other.pfUseBilayerSubstrate &&
            (pfBilayerFreeFilmEdges ?? false) == (other.pfBilayerFreeFilmEdges ?? false) &&
            pfSubLaw == other.pfSubLaw &&
            sameD(pfSubYoungE, other.pfSubYoungE) &&
            sameD(pfSubPoissonNu, other.pfSubPoissonNu) &&
            sameD(pfSubThicknessRatio, other.pfSubThicknessRatio) &&
            sameD(pfSubYieldStress, other.pfSubYieldStress) &&
            sameD(pfSubHardeningH, other.pfSubHardeningH) &&
            sameOOP(pfOutOfPlane, other.pfOutOfPlane) &&
            pfLoadingKind == other.pfLoadingKind &&
            sameD(pfCustomE11, other.pfCustomE11) &&
            sameD(pfCustomE22, other.pfCustomE22) &&
            sameD(pfCustomE12, other.pfCustomE12) &&
            pfNotchKind == other.pfNotchKind &&
            pfPinholeCount == other.pfPinholeCount &&
            sameD(pfPinholeRadius, other.pfPinholeRadius) &&
            pfPinholeSeed == other.pfPinholeSeed &&
            pfBCX == other.pfBCX &&
            pfBCY == other.pfBCY &&
            sameD(pfLx, other.pfLx) &&
            sameD(pfLy, other.pfLy) &&
            pfNx == other.pfNx &&
            pfNy == other.pfNy &&
            pfUseMeshJitter == other.pfUseMeshJitter &&
            sameD(pfMeshJitter, other.pfMeshJitter) &&
            (pfMeshJitterSeed ?? defaultJitA) == (other.pfMeshJitterSeed ?? defaultJitB) &&
            effTopoA == effTopoB &&
            sameD(effRatioA, effRatioB) &&
            pfSolverMode == other.pfSolverMode &&
            pfLBFGSBackend == other.pfLBFGSBackend &&
            pfLBFGSPreconditioner == other.pfLBFGSPreconditioner &&
            pfLBFGSLoadSteps == other.pfLBFGSLoadSteps &&
            max(3, min(60, pfLBFGSHistoryM)) == max(3, min(60, other.pfLBFGSHistoryM)) &&
            clampedLBFGSMaxItersPerStep == other.clampedLBFGSMaxItersPerStep &&
            clampedTRONMaxNewtonIters == other.clampedTRONMaxNewtonIters &&
            clampedTRONMaxCGIters == other.clampedTRONMaxCGIters &&
            sameD(pfLBFGSGradTol, other.pfLBFGSGradTol) &&
            sameD(pfLBFGSNoiseAmp, other.pfLBFGSNoiseAmp) &&
            pfLBFGSNoiseSeed == other.pfLBFGSNoiseSeed &&
            pfLBFGSComputeStability == other.pfLBFGSComputeStability &&
            (pfLBFGSAlgorithm3Escape ?? false) == (other.pfLBFGSAlgorithm3Escape ?? false) &&
            (pfPDASConicStability ?? true) == (other.pfPDASConicStability ?? true) &&
            (pfUseGPUAcceleration ?? false) == (other.pfUseGPUAcceleration ?? false) &&
            (pfAdaptiveLoadStepping ?? false) == (other.pfAdaptiveLoadStepping ?? false) &&
            oneDSolverMode == other.oneDSolverMode &&
            oneDSweepDirection == other.oneDSweepDirection &&
            oneDLBFGSLoadSteps == other.oneDLBFGSLoadSteps &&
            sameD(oneDLBFGSGradTol, other.oneDLBFGSGradTol) &&
            sameD(oneDLBFGSNoiseAmp, other.oneDLBFGSNoiseAmp) &&
            pf1DSolverMode == other.pf1DSolverMode &&
            pf1DKind == other.pf1DKind &&
            sameDamageLaw(pf1DDamageLaw, other.pf1DDamageLaw) &&
            pf1DSplit == other.pf1DSplit &&
            pf1DIrreversible == other.pf1DIrreversible &&
            pf1DIrreversibilityMode == other.pf1DIrreversibilityMode &&
            sameD(pf1DYoungE, other.pf1DYoungE) &&
            sameD(pf1DGc, other.pf1DGc) &&
            sameD(pf1DEll, other.pf1DEll) &&
            sameD(pf1DKRes, other.pf1DKRes) &&
            sameD(pf1DLengthL, other.pf1DLengthL) &&
            pf1DNe == other.pf1DNe &&
            pf1DBC == other.pf1DBC &&
            pf1DSubstrateMode == other.pf1DSubstrateMode &&
            pf1DInterfaceLaw == other.pf1DInterfaceLaw &&
            sameD(pf1DInterfaceYieldStress, other.pf1DInterfaceYieldStress) &&
            sameD(pf1DInterfaceHardeningH, other.pf1DInterfaceHardeningH) &&
            pf1DSubLaw == other.pf1DSubLaw &&
            sameD(pf1DSubYoungE, other.pf1DSubYoungE) &&
            sameD(pf1DSubThicknessRatio, other.pf1DSubThicknessRatio) &&
            sameD(pf1DSubYieldStress, other.pf1DSubYieldStress) &&
            sameD(pf1DSubHardeningH, other.pf1DSubHardeningH) &&
            pf1DNotchKind == other.pf1DNotchKind &&
            pf1DUseGcDisorder == other.pf1DUseGcDisorder &&
            sameD(pf1DGcDisorderSigma, other.pf1DGcDisorderSigma) &&
            sameD(pf1DGcCorrelationLength, other.pf1DGcCorrelationLength) &&
            pf1DGcDisorderSeed == other.pf1DGcDisorderSeed &&
            pf1DSweepDirection == other.pf1DSweepDirection &&
            sameD(alpha, other.alpha) &&
            sameD(cSym, other.cSym) &&
            eulerianParam == other.eulerianParam &&
            sameD(twoWellA, other.twoWellA) &&
            sameD(initialMuUnfolded, other.initialMuUnfolded) &&
            ne == other.ne &&
            sameD(meshBeta, other.meshBeta) &&
            meshCenterGraded == other.meshCenterGraded &&
            sameD(muScanMin, other.muScanMin) &&
            sameD(muScanMax, other.muScanMax) &&
            sameD(muMin, other.muMin) &&
            sameD(muMax, other.muMax) &&
            maxPrimaryModes == other.maxPrimaryModes &&
            maxDepth == other.maxDepth &&
            maxTotalBranches == other.maxTotalBranches &&
            traceBothSignsEven == other.traceBothSignsEven &&
            traceBothSignsOdd == other.traceBothSignsOdd &&
            traceBothSignsSecondary == other.traceBothSignsSecondary &&
            deduplicateMirrorTwins == other.deduplicateMirrorTwins &&
            autoPinEvenInterior == other.autoPinEvenInterior &&
            computeH1 == other.computeH1 &&
            sameD(thetaMu, other.thetaMu) &&
            sameD(dsInit, other.dsInit) &&
            sameD(dsMax, other.dsMax) &&
            maxSteps == other.maxSteps
    }

    // MARK: - Single-Source-of-Truth Solver Option Builders & Headless Execution

    public var is1DElasticMode: Bool {
        formulation == .lagrangian || formulation == .eulerian
    }

    public var effectivePF1DSolverMode: PhaseFieldSolverMode {
        if pf1DRequiresLBFGS || pf1DSolverMode == .newtonTR {
            return .quasiStaticLBFGS
        }
        return pf1DSolverMode
    }

    public var pf2DRequiresIrreversibility: Bool {
        let law2D = pfDamageLaw ?? .standardQuadratic
        return CompiledDamageLaw.resolve(
            config: law2D,
            pfKind: pfKind,
            youngE: max(1e-6, pfYoungE.isFinite ? pfYoungE : 1.0),
            gc: max(1e-8, pfGc.isFinite ? pfGc : 0.5),
            ell: max(1e-4, pfEll.isFinite ? pfEll : 0.08)
        ).requiresIrreversibility
    }

    public var pf1DRequiresIrreversibility: Bool {
        let law1D = pf1DDamageLaw ?? .standardQuadratic
        return CompiledDamageLaw.resolve(
            config: law1D,
            pfKind: pf1DKind,
            youngE: max(1e-6, pf1DYoungE.isFinite ? pf1DYoungE : 1.0),
            gc: max(1e-7, pf1DGc.isFinite ? pf1DGc : 0.1),
            ell: max(1e-4, pf1DEll.isFinite ? pf1DEll : 0.04)
        ).requiresIrreversibility
    }

    public func buildExplorerOptions() -> ExplorerOptions {
        var lo = min(muMin, muMax)
        var hi = max(muMin, muMax)
        if !lo.isFinite { lo = formulation == .eulerian ? 0.1 : -1.0 }
        if !hi.isFinite { hi = lo + 2.0 }
        if formulation == .eulerian {
            lo = max(1e-6, lo)
        }
        if hi <= lo + 1e-6 {
            hi = lo + max(0.5, abs(lo) * 0.5)
        }

        var scanLo = min(muScanMin, muScanMax)
        var scanHi = max(muScanMin, muScanMax)
        if !scanLo.isFinite { scanLo = lo }
        if !scanHi.isFinite { scanHi = hi }
        if formulation == .eulerian {
            scanLo = max(1e-6, scanLo)
        }
        // Clamp scan interval into continuation bounds [lo, hi] so sweeping muMin/muMax never scans out of range.
        scanLo = max(lo, scanLo)
        scanHi = min(hi, scanHi)
        if scanHi <= scanLo + 1e-6 {
            scanLo = lo
            scanHi = hi
        }

        let safeMaxSteps = max(50, min(20_000, maxSteps))
        let safeDsInit = max(1e-4, dsInit.isFinite ? dsInit : 0.05)
        let safeDsMax = max(safeDsInit, max(1e-3, dsMax.isFinite ? dsMax : 0.25))
        let safeTheta = max(1e-4, thetaMu.isFinite ? thetaMu : 0.5)
        let safeInitMu = (initialMuUnfolded.isFinite && initialMuUnfolded >= lo && initialMuUnfolded <= hi)
            ? initialMuUnfolded
            : 0.5 * (scanLo + scanHi)

        let cont = ContinuationOptions(
            muMin: lo,
            muMax: hi,
            dsInit: safeDsInit,
            dsMin: 1e-5,
            dsMax: safeDsMax,
            maxSteps: safeMaxSteps,
            thetaMu: safeTheta,
            stopOnReconnect: true,
            computeH1: computeH1,
            refineFolds: true,
            refineMaxwells: true,
            trackedEigsCount: 10
        )
        let clampedLoadSteps = max(4, min(5000, pfLBFGSLoadSteps))
        let irrevSteps: Int? = ((formulation == .phaseField2D && (pf2DRequiresIrreversibility || pfIrreversible || (useElasticFoundation && pfUseBilayerSubstrate)))
            || (formulation == .phaseField1D && (pf1DRequiresIrreversibility || pf1DIrreversible || pf1DRequiresLBFGS))) ? clampedLoadSteps : nil
        return ExplorerOptions(
            muScanMin: scanLo,
            muScanMax: scanHi,
            nScanTrivial: 220,
            maxPrimaryModes: max(1, min(16, maxPrimaryModes)),
            maxDepth: max(1, min(3, maxDepth)),
            maxTotalBranches: max(1, min(60, maxTotalBranches)),
            traceBothSignsForEvenModes: traceBothSignsEven,
            traceBothSignsForOddModes: traceBothSignsOdd,
            traceBothSignsForSecondary: traceBothSignsSecondary,
            deduplicateMirrorTwins: deduplicateMirrorTwins,
            autoPinEvenInteriorModes: autoPinEvenInterior,
            continuation: cont,
            initialMuForNoTrivial: safeInitMu,
            irreversibleLoadSteps: irrevSteps,
            enableDiscreteConicStability: pfPDASConicStability ?? true
        )
    }

    public func buildLBFGSOptions(
        expOpts: ExplorerOptions,
        forceCPU: Bool = false,
        recordInner: Bool? = nil,
        livePreview: Bool? = nil
    ) -> PhaseFieldLBFGSOptions {
        let strideVal = max(1, min(50, pfInnerFrameStride))
        let gradTol = pfLBFGSGradTol.isFinite ? pfLBFGSGradTol : 1e-5
        let noiseAmp = pfLBFGSNoiseAmp.isFinite ? pfLBFGSNoiseAmp : 0.01
        let useTRON = (formulation == .phaseField2D && pfOutOfPlane?.enabled != true && pfSolverMode == .newtonTR)
        return PhaseFieldLBFGSOptions(
            muMin: expOpts.continuation.muMin,
            muMax: expOpts.continuation.muMax,
            nLoadSteps: max(4, min(5000, pfLBFGSLoadSteps)),
            backend: pfLBFGSBackend,
            preconditioner: pfLBFGSPreconditioner,
            historyM: max(3, min(60, pfLBFGSHistoryM)),
            maxLBFGSIters: 600,
            maxStepIters: clampedLBFGSMaxItersPerStep,
            gradTol: max(1e-9, min(1e-2, gradTol)),
            alMaxOuter: 8,
            alConstraintTol: 1e-5,
            noiseAmplitude: max(0.0, min(0.25, noiseAmp)),
            noiseSeed: UInt64(max(0, pfLBFGSNoiseSeed)),
            computeStability: pfLBFGSComputeStability,
            enableAlgorithm3Escape: pfLBFGSAlgorithm3Escape ?? false,
            recordInnerHistory: recordInner ?? pfRecordInnerSteps,
            innerFrameStride: strideVal,
            emitLiveInnerStates: livePreview ?? pfLiveInnerPreview,
            useGPUAcceleration: forceCPU ? false : (pfUseGPUAcceleration ?? false),
            adaptiveLoadStepping: pfAdaptiveLoadStepping ?? false,
            useNewtonTR: useTRON,
            tronMaxNewtonIters: clampedTRONMaxNewtonIters,
            tronMaxCGIters: clampedTRONMaxCGIters
        )
    }

    public func buildOneDLBFGSOptions(
        expOpts: ExplorerOptions,
        recordInner: Bool? = nil,
        livePreview: Bool? = nil
    ) -> OneDLBFGSOptions {
        let strideVal = max(1, min(50, pfInnerFrameStride))
        let elastic = is1DElasticMode
        let rawGrad = elastic ? oneDLBFGSGradTol : pfLBFGSGradTol
        let safeGrad = rawGrad.isFinite ? rawGrad : 1e-5
        let rawNoise = elastic ? oneDLBFGSNoiseAmp : pfLBFGSNoiseAmp
        let safeNoise = rawNoise.isFinite ? rawNoise : 0.01
        return OneDLBFGSOptions(
            backend: pfLBFGSBackend,
            preconditioner: pfLBFGSPreconditioner,
            muStart: expOpts.continuation.muMin,
            muEnd: expOpts.continuation.muMax,
            sweepDirection: (formulation == .phaseField1D) ? pf1DSweepDirection : oneDSweepDirection,
            nSteps: max(4, min(5000, elastic ? oneDLBFGSLoadSteps : pfLBFGSLoadSteps)),
            historyM: max(3, min(60, pfLBFGSHistoryM)),
            maxItersPerStep: clampedLBFGSMaxItersPerStep,
            gradTol: max(1e-10, min(1e-2, safeGrad)),
            alConstraintTol: 1e-5,
            noiseAmplitude: max(0.0, min(0.25, safeNoise)),
            noiseSeed: UInt64(max(0, pfLBFGSNoiseSeed)),
            computeStability: elastic ? pfLBFGSComputeStability : (pfLBFGSComputeStability && !pf1DRequiresLBFGS),
            recordInnerHistory: recordInner ?? pfRecordInnerSteps,
            innerFrameStride: strideVal,
            emitLiveInnerStates: livePreview ?? pfLiveInnerPreview
        )
    }

    public struct HeadlessSolveOutput: Sendable {
        public let normalizedConfig: SimulationModelConfig
        public let tree: BifurcationTree
        public let activeContinuationOptions: ContinuationOptions
        public let activeFormulation: FormulationKind
        public let activeParamLabel: String
        public let activeNe: Int
        public let statusText: String
        public let elapsedSeconds: Double
        public let wasCancelled: Bool
        public let finalTopology: CrackTopologySummary2D?

        public init(
            normalizedConfig: SimulationModelConfig,
            tree: BifurcationTree,
            activeContinuationOptions: ContinuationOptions,
            activeFormulation: FormulationKind,
            activeParamLabel: String,
            activeNe: Int,
            statusText: String,
            elapsedSeconds: Double,
            wasCancelled: Bool,
            finalTopology: CrackTopologySummary2D? = nil
        ) {
            self.normalizedConfig = normalizedConfig
            self.tree = tree
            self.activeContinuationOptions = activeContinuationOptions
            self.activeFormulation = activeFormulation
            self.activeParamLabel = activeParamLabel
            self.activeNe = activeNe
            self.statusText = statusText
            self.elapsedSeconds = elapsedSeconds
            self.wasCancelled = wasCancelled
            self.finalTopology = finalTopology
        }
    }

    public enum HeadlessSolveError: Error, Sendable, LocalizedError {
        case invalidModel(String)

        public var errorDescription: String? {
            switch self {
            case .invalidModel(let msg): return msg
            }
        }
    }

    public static func formatLBFGSConvergenceSuffix(_ st: PhaseFieldLBFGSStats) -> String {
        let gmgTag = st.usedGeometricMultigrid ? " · GMG" : ""
        let cutbackTag = st.rejectedLoadSteps > 0 ? " · \(st.rejectedLoadSteps) cutbacks" : ""
        guard st.maxStepGradNorm.isFinite else { return gmgTag + cutbackTag }
        let nPts = st.totalLoadSteps + 1
        let convTag = st.unconvergedSteps == 0 ? "all conv ✓" : "⚠ \(st.unconvergedSteps)/\(nPts) unconv"
        return String(format: "%@%@ · max ‖g‖_P=%.2e (%@)", locale: Locale(identifier: "en_US_POSIX"), gmgTag, cutbackTag, st.maxStepGradNorm, convTag)
    }

    /// Runs any configured 1D/2D model headlessly off-MainActor with full parity to `StudioViewModel.runContinuation()`.
    /// Never retains `VariationalModel` caches beyond return.
    public func runHeadless(
        forceCPU: Bool = false,
        onProgress: @escaping @Sendable (ExplorationProgress) -> Void = { _ in }
    ) -> Result<HeadlessSolveOutput, HeadlessSolveError> {
        let wallStart = Date()
        let built = self.buildModel()
        guard let model = built.model else {
            return .failure(.invalidModel(built.formulaError ?? "Invalid model configuration."))
        }
        let norm = built.normalized
        var expOpts = norm.buildExplorerOptions()
        expOpts.recordInnerHistory = false
        expOpts.emitLiveInnerStates = false

        let posix = Locale(identifier: "en_US_POSIX")
        let isTRON2D = (norm.formulation == .phaseField2D && norm.pfOutOfPlane?.enabled != true && norm.pfSolverMode == .newtonTR)
        let isQuasiStatic2D = (norm.formulation == .phaseField2D && (norm.pfSolverMode == .quasiStaticLBFGS || isTRON2D))
        let isLBFGS1DElastic = (norm.is1DElasticMode && norm.oneDSolverMode == .quasiStaticLBFGS)
        let isLBFGS1DPF = (norm.formulation == .phaseField1D && norm.effectivePF1DSolverMode == .quasiStaticLBFGS)

        let lbfgsOpts = norm.buildLBFGSOptions(expOpts: expOpts, forceCPU: forceCPU, recordInner: false, livePreview: false)
        let oneDLBFGSOpts = norm.buildOneDLBFGSOptions(expOpts: expOpts, recordInner: false, livePreview: false)

        let resultTree: BifurcationTree
        var statusText: String

        if let buckModel = model as? BucklingFracture2DModel {
            let (t, st) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(
                model: buckModel, options: lbfgsOpts, onProgress: onProgress, onInnerEvent: nil
            )
            resultTree = t
            let usedBackend: PhaseFieldLBFGSBackend =
                (lbfgsOpts.backend == .wolfeMTM && (!PhaseFieldLBFGSBackend.isWolfeBackendAvailable || st.usedGeometricMultigrid))
                ? .nativeSwift : lbfgsOpts.backend
            let dofTag = (buckModel.bilayer != nil) ? "8-DOF FvK+MITC4" : "6-DOF FvK+MITC4"
            let gpuSuffix = st.usedGPUAcceleration ? " · Metal GPU" : ""
            statusText = String(
                format: "%@ %@ · %d steps · %d iters · %d P-refreshes · %.2fs%@%@",
                dofTag, usedBackend.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.preconditionerRefreshes, st.elapsedSeconds,
                gpuSuffix, Self.formatLBFGSConvergenceSuffix(st)
            )
        } else if let bilayerModel = model as? BilayerFracture2DModel {
            if isQuasiStatic2D {
                let (t, st) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(
                    model: bilayerModel, options: lbfgsOpts, onProgress: onProgress, onInnerEvent: nil
                )
                resultTree = t
                let gpuSuffix = st.usedGPUAcceleration ? " · Metal GPU" : ""
                if st.usedNewtonTR {
                    statusText = String(
                        format: "5-DOF Newton-TR (%@) · %d steps · %d Newton (%d CG) · %d fact · %.2fs%@%@",
                        locale: posix,
                        lbfgsOpts.preconditioner.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.totalCGIters,
                        st.preconditionerRefreshes, st.elapsedSeconds, gpuSuffix, Self.formatLBFGSConvergenceSuffix(st)
                    )
                } else {
                    let usedBackend: PhaseFieldLBFGSBackend =
                        (lbfgsOpts.backend == .wolfeMTM && (!PhaseFieldLBFGSBackend.isWolfeBackendAvailable || st.usedGeometricMultigrid))
                        ? .nativeSwift : lbfgsOpts.backend
                    statusText = String(
                        format: "5-DOF %@ · %d steps · %d iters · %d P-refreshes · %.2fs%@%@",
                        usedBackend.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.preconditionerRefreshes, st.elapsedSeconds,
                        gpuSuffix, Self.formatLBFGSConvergenceSuffix(st)
                    )
                }
            } else {
                let tr = PhaseFieldSolvers.runBilayerPDASWithTrace(
                    model: bilayerModel, options: expOpts, onProgress: onProgress, onInnerEvent: nil
                )
                resultTree = tr.tree
                statusText = String(format: "5-DOF PDAS · %d branches · %.2fs", resultTree.branches.count, resultTree.elapsedSeconds)
            }
        } else if let pfModel = model as? PhaseFieldFracture2DModel {
            if isQuasiStatic2D {
                let (t, st) = PhaseFieldLBFGSSolver.runQuasiStatic(
                    model: pfModel, options: lbfgsOpts, onProgress: onProgress, onInnerEvent: nil
                )
                resultTree = t
                let gpuSuffix = st.usedGPUAcceleration ? " · Metal GPU" : ""
                if st.usedNewtonTR {
                    statusText = String(
                        format: "Newton-TR (%@) · %d steps · %d Newton (%d CG) · %d fact · %.2fs%@%@",
                        locale: posix,
                        lbfgsOpts.preconditioner.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.totalCGIters,
                        st.preconditionerRefreshes, st.elapsedSeconds, gpuSuffix, Self.formatLBFGSConvergenceSuffix(st)
                    )
                } else {
                    let usedBackend: PhaseFieldLBFGSBackend =
                        (lbfgsOpts.backend == .wolfeMTM && (!PhaseFieldLBFGSBackend.isWolfeBackendAvailable || st.usedGeometricMultigrid))
                        ? .nativeSwift : lbfgsOpts.backend
                    statusText = String(
                        format: "%@ · %d steps · %d iters · %d P-refreshes · %.2fs%@%@",
                        usedBackend.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.preconditionerRefreshes, st.elapsedSeconds,
                        gpuSuffix, Self.formatLBFGSConvergenceSuffix(st)
                    )
                }
            } else if pfModel.irreversible {
                let tr = PhaseFieldSolvers.runIrreversibleEvolutionWithTrace(
                    model: pfModel, options: expOpts, onProgress: onProgress, onInnerEvent: nil
                )
                resultTree = tr.tree
                statusText = String(format: "PDAS · %d branches · %.2fs", resultTree.branches.count, resultTree.elapsedSeconds)
            } else {
                resultTree = PhaseFieldSolvers.explore(model: pfModel, options: expOpts, onProgress: onProgress)
                statusText = String(format: "%d branches · %d secondary BPs · %.2fs", resultTree.branches.count, resultTree.secondaryBifurcations.count, resultTree.elapsedSeconds)
            }
        } else if let pf1DModel = model as? PhaseField1DModel {
            if isLBFGS1DPF {
                let (t, st) = OneDLBFGSSolver.solvePhaseField1DQuasiStaticLBFGS(
                    model: pf1DModel, options: oneDLBFGSOpts, onProgress: onProgress, onLivePreview: nil
                )
                resultTree = t
                let usedBackend: PhaseFieldLBFGSBackend =
                    (oneDLBFGSOpts.backend == .wolfeMTM && !PhaseFieldLBFGSBackend.isWolfeBackendAvailable)
                    ? .nativeSwift : oneDLBFGSOpts.backend
                statusText = String(
                    format: "1D Fracture %@ · %d steps · %d iters · %.2fs",
                    usedBackend.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.elapsedSeconds
                )
            } else {
                resultTree = PhaseField1DSolvers.explore(
                    model: pf1DModel, options: expOpts, onProgress: onProgress, onLivePreview: nil
                )
                statusText = String(format: "1D PDAS · %d branches · %.2fs", resultTree.branches.count, resultTree.elapsedSeconds)
            }
        } else if isLBFGS1DElastic, let m1D = model as? any VariationalModel1D {
            let (t, st) = OneDLBFGSSolver.solveElastic1DQuasiStaticLBFGS(
                model: m1D, options: oneDLBFGSOpts, onProgress: onProgress, onLivePreview: nil
            )
            resultTree = t
            let usedBackend: PhaseFieldLBFGSBackend =
                (oneDLBFGSOpts.backend == .wolfeMTM && !PhaseFieldLBFGSBackend.isWolfeBackendAvailable)
                ? .nativeSwift : oneDLBFGSOpts.backend
            statusText = String(
                format: "1D %@ · %d steps · %d iters · %.2fs",
                usedBackend.rawValue, st.totalLoadSteps, st.totalLBFGSIters, st.elapsedSeconds
            )
        } else {
            resultTree = RecursiveExplorer.explore(model: model, options: expOpts, onProgress: onProgress)
            statusText = String(
                format: "%d branches · %d secondary BPs · %.2fs",
                resultTree.branches.count, resultTree.secondaryBifurcations.count, resultTree.elapsedSeconds
            )
        }

        let cancelled = Task.isCancelled || resultTree.branches.contains(where: { $0.stopReason == "cancelled" })
        let wallElapsed = Date().timeIntervalSince(wallStart)
        if cancelled {
            statusText = "Cancelled"
        }

        var finalTopo: CrackTopologySummary2D? = nil
        if !cancelled,
           let pfInspect = model as? any PhaseField2DInspectable,
           let lastPt = resultTree.branches.first?.points.last ?? resultTree.trivialSamples.last {
            let filmMesh = pfInspect.mesh
            let nNodes = filmMesh.nNodes
            var alphaNodes = [Double](repeating: 0.0, count: nNodes)
            for nd in 0..<nNodes {
                let dof = filmMesh.alphaNodeToCoupled[nd]
                if dof >= 0 && dof < lastPt.w.count {
                    alphaNodes[nd] = lastPt.w[dof]
                }
            }
            finalTopo = CrackTopologyAnalyzer2D.analyze(
                mesh: filmMesh,
                alphaAtNodes: alphaNodes,
                ell: norm.pfEll
            ).summary
        }

        return .success(HeadlessSolveOutput(
            normalizedConfig: norm,
            tree: resultTree,
            activeContinuationOptions: expOpts.continuation,
            activeFormulation: model.formulation,
            activeParamLabel: model.parameterLabel,
            activeNe: model.referenceElementCount,
            statusText: statusText,
            elapsedSeconds: wallElapsed,
            wasCancelled: cancelled,
            finalTopology: finalTopo
        ))
    }
}

/// Identifies the currently pinned/selected point in the workspace so it restores cleanly on load.
public struct PinnedInspectionState: Codable, Sendable, Equatable {
    public let branchID: UUID?
    public let pointID: UUID?
    public let pointIndex: Int
    public let isTrivial: Bool

    public init(branchID: UUID?, pointID: UUID?, pointIndex: Int, isTrivial: Bool) {
        self.branchID = branchID
        self.pointID = pointID
        self.pointIndex = pointIndex
        self.isTrivial = isTrivial
    }
}

/// Workspace panel configuration, overlays, spatial visualization settings, and timeline playback state.
public struct WorkspaceDisplayState: Codable, Sendable {
    public var layoutMode: DiagramLayoutMode
    public var panels: [PanelConfig]
    public var showTrivialBranch: Bool
    public var showFolds: Bool
    public var showMaxwells: Bool
    public var showTrivialBPs: Bool
    public var showSecondaryBPs: Bool
    public var showLegend: Bool
    public var colorByDepth: Bool
    public var hiddenBranchIDs: [UUID]
    public var showStretchFInProfile: Bool
    public var pf1DProfileDisplayMode: Profile1DDisplayMode
    public var field2DDeformScale: Double
    public var field2DDisplayMode: Field2DDisplayMode
    public var field2DColormap: MeshColormap
    public var field2DShowWireframe: Bool
    public var field2DShowQuiver: Bool
    public var field2DShowFFT: Bool
    public var field2DFFTLogScale: Bool
    public var showLeftInspector: Bool
    public var showRightInspector: Bool
    public var showAdvancedContinuation: Bool
    public var rightInspectorTab: Int
    public var pinned: PinnedInspectionState?
    public var inspectingInnerSteps: Bool
    public var selectedInnerFrameIndex: Int
    public var playbackMode: PlaybackTimelineMode
    public var conicInspection: StudioViewModel.ConicInspectionReadout?
}

/// Complete solved simulation results stored inside a `.vc` project file.
public struct SolvedSimulationResults: Codable, Sendable {
    public var solvedConfig: SimulationModelConfig
    public var activeContinuationOptions: ContinuationOptions?
    public var activeFormulation: FormulationKind
    public var activeParamLabel: String
    public var activeNe: Int
    public var statusText: String
    public var tree: BifurcationTree
    public var innerRecords: [InnerIterationRecord]
    public var innerFrames: [InnerMinimizationFrame]
}

/// Self-contained `.vc` project document capturing full configuration, workspace state, and solved results.
public struct VarContProjectDocument: Codable, Sendable {
    public static let currentSchemaVersion: Int = 1

    public var schemaVersion: Int
    public var savedAtISO8601: String
    public var appVersion: String
    public var editorConfig: SimulationModelConfig
    public var display: WorkspaceDisplayState
    public var solved: SolvedSimulationResults?

    public init(
        schemaVersion: Int = VarContProjectDocument.currentSchemaVersion,
        savedAtISO8601: String,
        appVersion: String,
        editorConfig: SimulationModelConfig,
        display: WorkspaceDisplayState,
        solved: SolvedSimulationResults?
    ) {
        self.schemaVersion = schemaVersion
        self.savedAtISO8601 = savedAtISO8601
        self.appVersion = appVersion
        self.editorConfig = editorConfig
        self.display = display
        self.solved = solved
    }
}

/// Handles modal save/open dialogs and background-threaded `.vc` encoding/decoding.
public enum VarContProjectIO {
    public static var projectUTType: UTType {
        UTType("org.cnrs.varcont.project")
            ?? UTType(filenameExtension: VarContArchiveCodec.fileExtension, conformingTo: .data)
            ?? .data
    }

    public static var openAllowedContentTypes: [UTType] {
        var types: [UTType] = []
        for candidate in [
            UTType("org.cnrs.varcont.project"),
            UTType(filenameExtension: VarContArchiveCodec.fileExtension, conformingTo: .data),
            UTType(filenameExtension: VarContArchiveCodec.fileExtension)
        ] {
            if let t = candidate, !types.contains(t) {
                types.append(t)
            }
        }
        return types.isEmpty ? [.data] : types
    }

    @MainActor
    public static func saveProject(vm: StudioViewModel, forceSaveAs: Bool = false) {
        guard !vm.isSolving && !vm.isExporting else { return }
        NSApp?.keyWindow?.makeFirstResponder(nil)

        let targetURL: URL
        if !forceSaveAs, let existing = vm.currentProjectURL {
            targetURL = normalizedProjectURL(existing)
        } else {
            let panel = NSSavePanel()
            panel.title = forceSaveAs ? "Save VarCont Project As" : "Save VarCont Project"
            panel.message = "Save all model parameters, workspace settings, bifurcation tree, spatial fields, and inner minimization history."
            panel.allowedContentTypes = openAllowedContentTypes
            panel.allowsOtherFileTypes = false
            panel.canCreateDirectories = true
            panel.isExtensionHidden = false
            if let existing = vm.currentProjectURL {
                panel.directoryURL = existing.deletingLastPathComponent()
                panel.nameFieldStringValue = existing.lastPathComponent
            } else {
                panel.nameFieldStringValue = defaultProjectFileName(vm: vm)
            }
            guard panel.runModal() == .OK, let url = panel.url else { return }
            targetURL = normalizedProjectURL(url)
        }

        let doc = vm.captureProjectDocument()
        vm.isExporting = true
        let prevStatus = vm.statusText
        vm.statusText = "Saving \(targetURL.lastPathComponent)..."

        Task.detached(priority: .userInitiated) {
            do {
                let archiveData = try VarContArchiveCodec.encode(doc, compress: true)
                let didAccess = targetURL.startAccessingSecurityScopedResource()
                defer {
                    if didAccess { targetURL.stopAccessingSecurityScopedResource() }
                }
                try archiveData.write(to: targetURL, options: .atomic)
                await MainActor.run {
                    vm.isExporting = false
                    vm.currentProjectURL = targetURL
                    vm.hasUnsavedProjectChanges = false
                    NSDocumentController.shared.noteNewRecentDocumentURL(targetURL)
                    let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(archiveData.count), countStyle: .file)
                    let pts = doc.solved?.tree.branches.reduce(0) { $0 + $1.points.count } ?? 0
                    if pts > 0 {
                        vm.statusText = "Saved \(targetURL.lastPathComponent) (\(sizeStr), \(pts) pts)"
                    } else {
                        vm.statusText = "Saved configuration \(targetURL.lastPathComponent) (\(sizeStr))"
                    }
                }
            } catch {
                await MainActor.run {
                    vm.isExporting = false
                    vm.statusText = prevStatus
                    presentErrorAlert(
                        title: "Could Not Save VarCont Project",
                        message: error.localizedDescription
                    )
                }
            }
        }
    }

    @MainActor
    public static func openProjectPanel(vm: StudioViewModel) {
        guard !vm.isSolving && !vm.isExporting else { return }
        let panel = NSOpenPanel()
        panel.title = "Open VarCont Project (.vc)"
        panel.message = "Choose a saved VarCont (.vc) project file."
        panel.allowedContentTypes = openAllowedContentTypes
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        if let existing = vm.currentProjectURL {
            panel.directoryURL = existing.deletingLastPathComponent()
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadProject(vm: vm, from: url)
    }

    @MainActor
    public static func loadProject(vm: StudioViewModel, from url: URL) {
        guard !vm.isSolving && !vm.isExporting else {
            presentErrorAlert(
                title: "Cannot Open Project Right Now",
                message: "Please wait for the active solve or export to finish before opening another project."
            )
            return
        }

        vm.cancelSolve()
        vm.isExporting = true
        let prevStatus = vm.statusText
        vm.statusText = "Loading \(url.lastPathComponent)..."

        Task.detached(priority: .userInitiated) {
            do {
                let didAccess = url.startAccessingSecurityScopedResource()
                defer {
                    if didAccess { url.stopAccessingSecurityScopedResource() }
                }
                let rawData = try Data(contentsOf: url)
                let doc = try VarContArchiveCodec.decode(VarContProjectDocument.self, from: rawData)
                guard doc.schemaVersion >= 1 && doc.schemaVersion <= VarContProjectDocument.currentSchemaVersion else {
                    throw VarContProjectError.unsupportedVersion(UInt32(max(0, doc.schemaVersion)))
                }

                var rebuiltModel: (any VariationalModel)? = nil
                if let solved = doc.solved {
                    let built = solved.solvedConfig.buildModel()
                    guard let model = built.model else {
                        throw VarContProjectError.modelReconstructionFailed(
                            built.formulaError ?? "Invalid saved model specification."
                        )
                    }
                    try VarContArchiveCodec.validateDOFCounts(
                        tree: solved.tree,
                        innerFrames: solved.innerFrames,
                        expectedDOFs: model.nFreeDOFs
                    )
                    rebuiltModel = model
                }

                let finalModel = rebuiltModel
                await MainActor.run {
                    vm.isExporting = false
                    vm.applyProjectDocument(doc, rebuiltModel: finalModel, from: url)
                    NSDocumentController.shared.noteNewRecentDocumentURL(url)
                }
            } catch {
                await MainActor.run {
                    vm.isExporting = false
                    vm.statusText = prevStatus
                    presentErrorAlert(
                        title: "Could Not Open \(url.lastPathComponent)",
                        message: error.localizedDescription
                    )
                }
            }
        }
    }

    private static func normalizedProjectURL(_ url: URL) -> URL {
        if url.pathExtension.lowercased() == VarContArchiveCodec.fileExtension {
            return url
        }
        return url.appendingPathExtension(VarContArchiveCodec.fileExtension)
    }

    @MainActor
    private static func defaultProjectFileName(vm: StudioViewModel) -> String {
        if let preset = vm.selectedPreset {
            let clean = preset.rawValue
                .components(separatedBy: "—").first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "VarCont"
            let safe = clean
                .replacingOccurrences(of: " ", with: "_")
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: "§", with: "Sec")
            if !safe.isEmpty {
                return "\(safe).\(VarContArchiveCodec.fileExtension)"
            }
        }
        let stem: String
        switch vm.formulation {
        case .lagrangian: stem = "VarCont_1D_Lagrangian"
        case .eulerian: stem = "VarCont_1D_Eulerian"
        case .phaseField1D: stem = "VarCont_1D_PhaseField"
        case .lagrangian2D: stem = "VarCont_2D_Scalar"
        case .phaseField2D: stem = "VarCont_2D_PhaseField"
        }
        return "\(stem).\(VarContArchiveCodec.fileExtension)"
    }

    @MainActor
    private static func presentErrorAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
