import Foundation
import Accelerate

/// Compositional 2D Föppl–von Kármán (FvK) nonlinear membrane + locking-free MITC4 Mindlin–Reissner plate
/// variational model coupled to 2D Phase-Field Fracture:
/// - **Single-layer 6-DOF:** `(w^f_1, w^f_2, alpha, w_z, theta_x, theta_y)` wrapping `PhaseFieldFracture2DModel`
/// - **Bilayer 8-DOF:** `(w^f_1, w^f_2, alpha, w^s_1, w^s_2, w_z, theta_x, theta_y)` wrapping `BilayerFracture2DModel`
///
/// Global free DOF layout:
/// - `0 ..< nFilmDOFs`: film `(w^f_1, w^f_2, alpha)` (where Augmented-Lagrangian damage bounds apply)
/// - `nFilmDOFs ..< nPlanarDOFs`: substrate `(w^s_1, w^s_2)` when bilayer is active
/// - `nPlanarDOFs ..< nFreeDOFs`: out-of-plane MITC4 plate `(w_z, theta_x, theta_y)`
public struct BucklingFracture2DModel: PhaseField2DInspectable {
    public enum PlanarBase: Sendable {
        case singleLayer(PhaseFieldFracture2DModel)
        case bilayer(BilayerFracture2DModel)
    }

    public let planarBase: PlanarBase
    public let film: PhaseFieldFracture2DModel
    public let bilayer: BilayerFracture2DModel?
    public let plateMesh: PlateMesh2D
    public let outOfPlane: OutOfPlanePlateConfig2D

    public let thicknessHf: Double
    /// Plane-stress scaled bending Voigt matrix `C_bend = (h_f^2 / 12) * C_plane_stress`.
    public let bendingVoigt: Voigt3x3
    /// Nominal flexural rigidity `D_tilde = bendingVoigt.c00` (`= E h_f^2 / (12 (1 - nu^2))` when isotropic).
    public let bendingModulusD: Double
    /// Transverse shear modulus `kappa_s * G` (`kappa_s = 5/6`).
    public let effectiveShearModulus: Double
    /// Per-grain scaled bending stiffness matrices and transverse shear moduli when polycrystal is active.
    public let grainBendingVoigts: [Voigt3x3]
    public let grainEffectiveShears: [Double]
    /// Tiny diagonal mass floor applied strictly when `hasRigidWzMode` and zero foundation stiffness.
    public let kPerpGauge: Double

    public let nFilmDOFs: Int
    public let nSubDOFs: Int
    public let nPlanarDOFs: Int
    public var nPlateDOFs: Int { plateMesh.nFree }

    private let metricS: SparseSymmetricCSC
    private let kPlateConstUncracked: SparseSymmetricCSC

    // MARK: - PhaseField2DInspectable / VariationalModel Conformance

    public let spatialDimension: Int = 2
    public var nFreeDOFs: Int { nPlanarDOFs + plateMesh.nFree }
    public var referenceElementCount: Int { film.mesh.nx }
    public var metricMatrix: SymmetricStiffness { .sparse(metricS) }
    public let formulation: FormulationKind = .phaseField2D
    public let parameterLabel: String = "ε̄"
    public let fieldLabel: String = "α / w_z"
    public let forceLabel: String = "σ"
    public let hasTrivialBranch: Bool = false
    public let supportsGoldstoneTranslation: Bool = false
    public let hasPeriodicTransverseSymmetry: Bool = false
    public let periodicMultiplicityCap: Int = 1
    public let defaultGoldstonePinDOFs: [Int] = []

    public var mesh: QuadMesh2D { film.mesh }
    public var hasHeterogeneousGc: Bool { film.hasHeterogeneousGc }
    public var hasPolycrystal: Bool { film.hasPolycrystal }
    public var hasNonlinearSubstrate: Bool {
        if let bi = bilayer { return bi.hasNonlinearSubstrate }
        return film.hasNonlinearSubstrate
    }
    public var usesPlasticSubstrateHistory: Bool {
        if let bi = bilayer { return bi.usesPlasticSubstrateHistory }
        return film.usesPlasticSubstrateHistory
    }
    public var hasCoupledSubstrate: Bool { bilayer != nil }
    public var hasPlasticContinuumSubstrate: Bool { bilayer?.hasPlasticContinuumSubstrate ?? false }
    public var hasOutOfPlaneBuckling: Bool { true }

    public var usesPlasticHistory: Bool {
        let intPl = bilayer?.usesPlasticSubstrateHistory ?? film.usesPlasticSubstrateHistory
        return intPl || hasPlasticContinuumSubstrate
    }

    public init(base: PlanarBase, outOfPlane: OutOfPlanePlateConfig2D) {
        var cfg = outOfPlane
        cfg.enabled = true
        let safeHf = max(1e-6, min(0.5, cfg.thicknessHf.isFinite ? cfg.thicknessHf : 0.06))
        let safeKPerp = max(0.0, cfg.kPerp.isFinite ? cfg.kPerp : 2.0)
        let safeGamma = max(1e-8, cfg.cohesiveGamma.isFinite ? cfg.cohesiveGamma : 0.015)
        let safePen = max(1.0, cfg.contactPenaltyRatio.isFinite ? cfg.contactPenaltyRatio : 50.0)
        let safeImp = max(0.0, cfg.imperfectionAmp.isFinite ? cfg.imperfectionAmp : 1e-3)
        cfg.thicknessHf = safeHf
        cfg.kPerp = safeKPerp
        cfg.cohesiveGamma = safeGamma
        cfg.contactPenaltyRatio = safePen
        cfg.imperfectionAmp = safeImp

        self.planarBase = base
        self.outOfPlane = cfg
        switch base {
        case .singleLayer(let f):
            self.film = f
            self.bilayer = nil
            self.nFilmDOFs = f.nFreeDOFs
            self.nSubDOFs = 0
            self.nPlanarDOFs = f.nFreeDOFs
        case .bilayer(let bi):
            self.film = bi.film
            self.bilayer = bi
            self.nFilmDOFs = bi.nFilmDOFs
            self.nSubDOFs = bi.nSubDOFs
            self.nPlanarDOFs = bi.nFreeDOFs
        }

        let pMesh = PlateMesh2D(quadMesh: self.film.mesh)
        self.plateMesh = pMesh
        self.thicknessHf = safeHf

        let hf2Over12 = (safeHf * safeHf) / 12.0
        let mat = self.film.hasPolycrystalElasticContrast ? self.film.voigtAverageMaterial : self.film.material
        let cB: Voigt3x3
        let effG: Double
        if mat.split.isCubicAnisotropic {
            let cv = mat.cubicPlaneStressVoigt
            cB = Voigt3x3(
                c00: cv.c00 * hf2Over12, c01: cv.c01 * hf2Over12, c02: cv.c02 * hf2Over12,
                c11: cv.c11 * hf2Over12, c12: cv.c12 * hf2Over12, c22: cv.c22 * hf2Over12
            )
            // Isotropic trace-average transverse shear (C_2323' + C_1313') / 2; appropriate for thin MITC4 plates.
            effG = (5.0 / 6.0) * mat.cubicOutOfPlaneShear
        } else {
            let eMod = mat.youngE
            let nu = mat.poissonNu
            let dCoeff = (eMod / max(1e-9, 1.0 - nu * nu)) * hf2Over12
            cB = Voigt3x3(
                c00: dCoeff, c01: nu * dCoeff, c02: 0.0,
                c11: dCoeff, c12: 0.0, c22: mat.shearG * hf2Over12
            )
            effG = (5.0 / 6.0) * mat.shearG
        }
        self.bendingVoigt = cB
        self.bendingModulusD = 0.5 * (cB.c00 + cB.c11)
        self.effectiveShearModulus = effG

        if self.film.hasPolycrystalElasticContrast {
            self.grainBendingVoigts = self.film.grainMaterials.map { gMat in
                let cv = gMat.cubicPlaneStressVoigt
                return Voigt3x3(
                    c00: cv.c00 * hf2Over12, c01: cv.c01 * hf2Over12, c02: cv.c02 * hf2Over12,
                    c11: cv.c11 * hf2Over12, c12: cv.c12 * hf2Over12, c22: cv.c22 * hf2Over12
                )
            }
            // Isotropic trace-average transverse shear per grain for thin-film MITC4 constraint.
            self.grainEffectiveShears = self.film.grainMaterials.map { (5.0 / 6.0) * $0.cubicOutOfPlaneShear }
        } else {
            self.grainBendingVoigts = []
            self.grainEffectiveShears = []
        }
        let hasZeroFoundation = (cfg.foundationKind == .none || safeKPerp <= 0.0)
        self.kPerpGauge = ((hasZeroFoundation || cfg.foundationKind == .unilateralCohesiveDelam) && pMesh.hasRigidWzMode) ? 1e-8 : 0.0

        // Assemble constant uncracked linearized plate operator (K_bend + K_shear + max(k_perp, 1e-8) M_z)
        // for SPD preconditioning and H^1-equivalent metric normalization.
        let pPat = pMesh.patternPlate
        var kPVals = [Double](repeating: 0.0, count: pPat.nnz)
        var sPVals = [Double](repeating: 0.0, count: pPat.nnz)
        var b0 = [Double](repeating: 0.0, count: 12)
        var b1 = [Double](repeating: 0.0, count: 12)
        var b2 = [Double](repeating: 0.0, count: 12)

        for ei in 0..<pMesh.elements.count {
            let pe = pMesh.elements[ei]
            let usePoly = self.film.hasPolycrystalElasticContrast
            let gId = usePoly ? self.film.elemGrain[ei] : 0
            let cBE = usePoly ? self.grainBendingVoigts[gId] : cB
            let effGE = usePoly ? self.grainEffectiveShears[gId] : effG
            let mP = pe.activeDOFs.count
            for gp in pe.gaussPoints {
                let wt = gp.weight
                let dnxArr = [gp.dNdx.0, gp.dNdx.1, gp.dNdx.2, gp.dNdx.3]
                let dnyArr = [gp.dNdy.0, gp.dNdy.1, gp.dNdy.2, gp.dNdy.3]
                for a in 0..<mP {
                    let s = pe.activeSlots[a]
                    let c = s % 4
                    if s < 4 {
                        b0[a] = 0.0; b1[a] = 0.0; b2[a] = 0.0
                    } else if s < 8 {
                        b0[a] = dnxArr[c]; b1[a] = 0.0; b2[a] = dnyArr[c]
                    } else {
                        b0[a] = 0.0; b1[a] = dnyArr[c]; b2[a] = dnxArr[c]
                    }
                }
                let kBendNorm = 1.0 // metric S uses unit D + Mz; kPlate uses cB + effG
                var sIdx = 0
                for a in 0..<mP {
                    let sa = pe.activeSlots[a]
                    let cbVec = cBE.matVec(b0[a], b1[a], b2[a])
                    let gxA = gp.bGammaX[sa]
                    let gyA = gp.bGammaY[sa]
                    for b in a..<mP {
                        let sb = pe.activeSlots[b]
                        let scatterK = pe.scatterPlate[sIdx]
                        sIdx += 1
                        let bendVal = cbVec.0 * b0[b] + cbVec.1 * b1[b] + cbVec.2 * b2[b]
                        let shearVal = effGE * (gxA * gp.bGammaX[sb] + gyA * gp.bGammaY[sb])
                        kPVals[scatterK] += wt * (bendVal + shearVal)
                        let sMetric = kBendNorm * (b0[a] * b0[b] + b1[a] * b1[b] + 0.5 * b2[a] * b2[b])
                            + 0.1 * (gxA * gp.bGammaX[sb] + gyA * gp.bGammaY[sb])
                        sPVals[scatterK] += wt * sMetric
                    }
                }
            }
        }
        let mzVals = pMesh.MzPlate.values
        let kPerpMetricFloor = 1.0
        for i in 0..<pPat.nnz {
            sPVals[i] += kPerpMetricFloor * mzVals[i]
        }
        for nd in 0..<pMesh.nNodes {
            let txD = pMesh.txDOF[nd]
            let tyD = pMesh.tyDOF[nd]
            sPVals[pPat.diagOffsets[txD]] += 1e-6
            sPVals[pPat.diagOffsets[tyD]] += 1e-6
        }
        self.kPlateConstUncracked = SparseSymmetricCSC(pattern: pPat, values: kPVals)

        // Coupled metric matrix S = blkdiag(base.metricMatrix, sPlate)
        let nPlanar = self.nPlanarDOFs
        let nPlate = pMesh.nFree
        let nTot = nPlanar + nPlate
        let baseMetric: SparseSymmetricCSC
        switch base {
        case .singleLayer(let f):
            if case .sparse(let sm) = f.metricMatrix { baseMetric = sm }
            else { baseMetric = f.mesh.buildCoupledMetric(ell: f.ell) }
        case .bilayer(let bi):
            if case .sparse(let sm) = bi.metricMatrix { baseMetric = sm }
            else { baseMetric = bi.film.mesh.buildCoupledMetric(ell: bi.film.ell) }
        }
        var cols = Array(repeating: [Int](), count: nTot)
        let bPat = baseMetric.pattern
        for j in 0..<nPlanar {
            for p in bPat.colStarts[j]..<bPat.colStarts[j + 1] {
                cols[j].append(Int(bPat.rowIndices[p]))
            }
        }
        for j in 0..<nPlate {
            for p in pPat.colStarts[j]..<pPat.colStarts[j + 1] {
                cols[nPlanar + j].append(nPlanar + Int(pPat.rowIndices[p]))
            }
        }
        let sPat = SparseSymmetricPattern(n: nTot, upperColumnRows: cols)
        var sMat = SparseSymmetricCSC(pattern: sPat)
        for j in 0..<nPlanar {
            for p in bPat.colStarts[j]..<bPat.colStarts[j + 1] {
                sMat[Int(bPat.rowIndices[p]), j] = baseMetric.values[p]
            }
        }
        for j in 0..<nPlate {
            for p in pPat.colStarts[j]..<pPat.colStarts[j + 1] {
                sMat[nPlanar + Int(pPat.rowIndices[p]), nPlanar + j] = sPVals[p]
            }
        }
        self.metricS = sMat
    }

    // MARK: - Analytic Buckling Diagnostics

    /// Linearized bilateral critical compressive stress `|sigma_c| = 2 * sqrt(D_tilde * k_perp)` (`< 0`),
    /// or freestanding Euler critical stress accounting for periodic `2*pi/L` vs simply-supported/free `pi/L`.
    public var criticalBucklingStress: Double {
        if outOfPlane.foundationKind != .none && outOfPlane.kPerp > 0.0 {
            return -2.0 * sqrt(bendingModulusD * outOfPlane.kPerp)
        }
        let kx = (plateMesh.bcX == .periodic ? 2.0 : 1.0) * Double.pi / max(1e-8, film.mesh.lx)
        let ky = (plateMesh.bcY == .periodic ? 2.0 : 1.0) * Double.pi / max(1e-8, film.mesh.ly)
        return -min(kx * kx, ky * ky) * bendingModulusD
    }

    /// Analytic Winkler wrinkling wavelength `2 * pi * (D_tilde / k_perp)^(1/4)` (or `.infinity` if freestanding).
    public var wrinkleWavelength: Double {
        guard outOfPlane.foundationKind != .none, outOfPlane.kPerp > 0.0 else {
            return .infinity
        }
        return 2.0 * Double.pi * pow(bendingModulusD / outOfPlane.kPerp, 0.25)
    }

    // MARK: - Homogeneous State & Imperfection Seeding

    public func homogeneousEnergy(mu: Double) -> Double {
        if let bi = bilayer { return bi.homogeneousEnergy(mu: mu) }
        return film.homogeneousEnergy(mu: mu)
    }

    public func homogeneousState(mu: Double) -> [Double] {
        var z = [Double](repeating: 0.0, count: nFreeDOFs)
        let zBase: [Double] = bilayer?.homogeneousState(mu: mu) ?? film.homogeneousState(mu: mu)
        for i in 0..<min(nPlanarDOFs, zBase.count) { z[i] = zBase[i] }
        return z
    }

    /// Deterministic smooth symmetry-breaking perturbation on `(w_z, theta_x = dw_z/dx, theta_y = dw_z/dy)`
    /// honoring periodic and simply-supported (`w_z = 0`) boundary conditions.
    public func addSmoothPlateImperfection(to z: inout [Double], amplitudeScale: Double? = nil) {
        let amp = (amplitudeScale ?? outOfPlane.imperfectionAmp) * thicknessHf
        guard amp > 0.0, z.count == nFreeDOFs else { return }

        let pm = plateMesh
        let lx = pm.lx
        let ly = pm.ly
        let dirX = (pm.bcX == .dirichlet)
        let dirY = (pm.bcY == .dirichlet)

        // Include resonant Winkler wavenumber so arbitrary wrinkling wavelengths lock cleanly
        let maxMx = max(1, pm.nx / 4)
        let maxMy = max(1, pm.ny / 4)
        let mxRes: Int
        let myRes: Int
        if outOfPlane.foundationKind != .none, wrinkleWavelength.isFinite, wrinkleWavelength > 1e-12 {
            let rawX = ((dirX ? 2.0 : 1.0) * lx / wrinkleWavelength).rounded()
            mxRes = rawX.isFinite ? Int(min(Double(maxMx), max(1.0, rawX))) : maxMx
            let rawY = ((dirY ? 2.0 : 1.0) * ly / wrinkleWavelength).rounded()
            myRes = rawY.isFinite ? Int(min(Double(maxMy), max(1.0, rawY))) : maxMy
        } else {
            mxRes = min(2, maxMx)
            myRes = min(2, maxMy)
        }

        let twoPi = 2.0 * Double.pi
        let h2XWeight = (pm.nx >= 8) ? 1.0 : 0.0
        let h2YWeight = (pm.ny >= 8) ? 1.0 : 0.0
        for nd in 0..<pm.nNodes {
            let x = pm.quadMesh.nodeX[nd]
            let y = pm.quadMesh.nodeY[nd]
            let sx = x / lx
            let sy = y / ly

            let fx: Double
            let dfx: Double
            if dirX {
                let mF = Double(max(1, mxRes))
                fx = sin(Double.pi * sx) + 0.45 * h2XWeight * sin(2.0 * Double.pi * sx) + 0.35 * sin(Double.pi * mF * sx)
                dfx = (Double.pi / lx) * (cos(Double.pi * sx) + 0.90 * h2XWeight * cos(2.0 * Double.pi * sx) + 0.35 * mF * cos(Double.pi * mF * sx))
            } else {
                let mF = Double(max(1, mxRes))
                fx = cos(twoPi * sx) + 0.55 * h2XWeight * sin(twoPi * 2.0 * sx) + 0.45 * cos(twoPi * mF * sx)
                dfx = (twoPi / lx) * (-sin(twoPi * sx) + 1.10 * h2XWeight * cos(twoPi * 2.0 * sx) - 0.45 * mF * sin(twoPi * mF * sx))
            }

            let fy: Double
            let dfy: Double
            let fyOsc: Double
            let dfyOsc: Double
            if dirY {
                let mF = Double(max(1, myRes))
                fy = sin(Double.pi * sy) + 0.45 * h2YWeight * sin(2.0 * Double.pi * sy) + 0.35 * sin(Double.pi * mF * sy)
                dfy = (Double.pi / ly) * (cos(Double.pi * sy) + 0.90 * h2YWeight * cos(2.0 * Double.pi * sy) + 0.35 * mF * cos(Double.pi * mF * sy))
                fyOsc = 0.0
                dfyOsc = 0.0
            } else {
                let mF = Double(max(1, myRes))
                fyOsc = 0.45 * cos(twoPi * sy) + 0.30 * h2YWeight * sin(twoPi * 2.0 * sy) + 0.40 * cos(twoPi * mF * sy)
                dfyOsc = (twoPi / ly) * (-0.45 * sin(twoPi * sy) + 0.60 * h2YWeight * cos(twoPi * 2.0 * sy) - 0.40 * mF * sin(twoPi * mF * sy))
                fy = 0.65 + fyOsc
                dfy = dfyOsc
            }

            // Include zero-mean pure-y term when !dirX && !dirY so pure y-compression has a direct 1D q_x=0 seed
            let extraYWeight = (!dirX && !dirY) ? 0.65 : 0.0
            let wzVal = 0.5 * amp * (fx * fy + extraYWeight * fyOsc)
            let txVal = 0.5 * amp * dfx * fy
            let tyVal = 0.5 * amp * (fx * dfy + extraYWeight * dfyOsc)

            let dw = pm.wDOF[nd]
            if dw >= 0 { z[nPlanarDOFs + dw] += wzVal }
            z[nPlanarDOFs + pm.txDOF[nd]] += txVal
            z[nPlanarDOFs + pm.tyDOF[nd]] += tyVal
        }
    }

    // MARK: - Parallel Coupled Energy & Exact Variational Gradient

    public struct GradientEval: Sendable {
        public let valid: Bool
        public let energy: Double
        public let force: Double
        public let filmStress: Double
        public let gradient: [Double]
        public let elasticEnergy: Double
        public let membraneEnergy: Double
        public let bendingEnergy: Double
        public let foundationPerpEnergy: Double
        public let fractureEnergy: Double
        public let substrateEnergy: Double
        public let interfaceEnergy: Double
        public let geomCrackDensity: Double
        public let normW2: Double
        public let maxAbsWz: Double
        public let minPrincipalStress: Double
        public let intactStress11: Double
        public let intactStress22: Double
        public let intactVonMises: Double
        public let intactStress11Std: Double
        public let intactStress22Std: Double
        public let intactVonMisesStd: Double
        public let intactAreaFraction: Double
    }

    public func evalEnergyAndGradient(
        zFree: [Double],
        mu: Double,
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil
    ) -> GradientEval {
        let nTot = nFreeDOFs
        guard mu.isFinite, zFree.count == nTot, zFree.allSatisfy(\.isFinite) else {
            return GradientEval(
                valid: false, energy: .nan, force: .nan, filmStress: .nan, gradient: [],
                elasticEnergy: .nan, membraneEnergy: .nan, bendingEnergy: .nan, foundationPerpEnergy: .nan,
                fractureEnergy: .nan, substrateEnergy: .nan, interfaceEnergy: .nan,
                geomCrackDensity: .nan, normW2: .nan, maxAbsWz: .nan, minPrincipalStress: .nan,
                intactStress11: .nan, intactStress22: .nan,
                intactVonMises: .nan, intactStress11Std: .nan, intactStress22Std: .nan, intactVonMisesStd: .nan,
                intactAreaFraction: .nan
            )
        }

        let zFilm = Array(zFree[0..<nFilmDOFs])
        var grad = [Double](repeating: 0.0, count: nTot)

        // Constant fracture Laplacian/mass + (in singleLayer linear Winkler) film mass + AT1 linear force
        let gConstFilm = film.kConstCoupled.matVec(zFilm)
        for i in 0..<nFilmDOFs { grad[i] = gConstFilm[i] }
        if film.pfKind == .at1 {
            for nd in 0..<film.mesh.nNodes {
                grad[film.mesh.alphaNodeToCoupled[nd]] += film.at1LinearAlphaForce[nd]
            }
        }

        let fMesh = film.mesh
        let pMesh = plateMesh
        let nElems = fMesh.elements.count
        let nGP = 4 * nElems

        let isBilayer = (bilayer != nil)
        let subMat = bilayer?.substrate
        let pHist: J2PlasticHistory2D? = (isBilayer && subMat?.isPlastic == true && subPlasticHistory?.count == nGP)
            ? subPlasticHistory : nil
        let iHist: SubstratePlasticHistory? = (usesPlasticSubstrateHistory && intSlipHistory?.count == nGP)
            ? intSlipHistory : nil

        let useParallel = nElems >= 512
        let nChunks = useParallel ? min(max(2, ProcessInfo.processInfo.activeProcessorCount), max(2, nElems / 128)) : 1

        var eMem = 0.0, eBend = 0.0, ePerp = 0.0, eFrac = 0.0, gCrk = 0.0
        var eSub = 0.0, eInt = 0.0, sigF = 0.0, sigT = 0.0, normW2 = 0.0
        var minSigP = Double.infinity
        var intactAcc = IntactStressAccumulator()

        if nChunks == 1 {
            let r = evalEnergyAndGradientChunk(
                startIdx: 0,
                endIdx: nElems,
                zFree: zFree,
                mu: mu,
                subPlasticHistory: pHist,
                intSlipHistory: iHist
            )
            for i in 0..<nTot { grad[i] += r.grad[i] }
            eMem = r.eMem; eBend = r.eBend; ePerp = r.ePerp; eFrac = r.eFrac; gCrk = r.gCrk
            eSub = r.eSub; eInt = r.eInt; sigF = r.sigFilm; sigT = r.sigTot; normW2 = r.normW2
            minSigP = r.minPrinSig
            intactAcc = r.intactAcc
        } else {
            let chunkSize = (nElems + nChunks - 1) / nChunks
            let buf = UnsafeMutablePointer<BucklingChunkResult>.allocate(capacity: nChunks)
            buf.initialize(repeating: BucklingChunkResult(grad: []), count: nChunks)
            defer { buf.deinitialize(count: nChunks); buf.deallocate() }
            nonisolated(unsafe) let basePtr = buf
            DispatchQueue.concurrentPerform(iterations: nChunks) { c in
                let s = c * chunkSize
                let e = min(nElems, s + chunkSize)
                if s < e {
                    (basePtr + c).pointee = self.evalEnergyAndGradientChunk(
                        startIdx: s,
                        endIdx: e,
                        zFree: zFree,
                        mu: mu,
                        subPlasticHistory: pHist,
                        intSlipHistory: iHist
                    )
                }
            }
            for c in 0..<nChunks {
                let r = (buf + c).pointee
                if r.grad.count == nTot {
                    for i in 0..<nTot { grad[i] += r.grad[i] }
                }
                eMem += r.eMem; eBend += r.eBend; ePerp += r.ePerp; eFrac += r.eFrac; gCrk += r.gCrk
                eSub += r.eSub; eInt += r.eInt; sigF += r.sigFilm; sigT += r.sigTot; normW2 += r.normW2
                if r.minPrinSig < minSigP { minSigP = r.minPrinSig }
                intactAcc.merge(r.intactAcc)
            }
        }

        var maxAbsW = 0.0
        for nd in 0..<pMesh.nNodes {
            let dw = pMesh.wDOF[nd]
            if dw >= 0 {
                let v = abs(zFree[nPlanarDOFs + dw])
                if v > maxAbsW { maxAbsW = v }
            }
        }

        let elasticTot = eMem + eBend + ePerp
        let totalE = elasticTot + eFrac + eSub + eInt
        let forceVal = isBilayer ? sigT : sigF
        let intactStats = intactAcc.finalize()
        guard totalE.isFinite && forceVal.isFinite && grad.allSatisfy(\.isFinite) else {
            return GradientEval(
                valid: false, energy: .nan, force: .nan, filmStress: .nan, gradient: [],
                elasticEnergy: .nan, membraneEnergy: .nan, bendingEnergy: .nan, foundationPerpEnergy: .nan,
                fractureEnergy: .nan, substrateEnergy: .nan, interfaceEnergy: .nan,
                geomCrackDensity: .nan, normW2: .nan, maxAbsWz: .nan, minPrincipalStress: .nan,
                intactStress11: .nan, intactStress22: .nan,
                intactVonMises: .nan, intactStress11Std: .nan, intactStress22Std: .nan, intactVonMisesStd: .nan,
                intactAreaFraction: .nan
            )
        }
        return GradientEval(
            valid: true,
            energy: totalE,
            force: forceVal,
            filmStress: sigF,
            gradient: grad,
            elasticEnergy: elasticTot,
            membraneEnergy: eMem,
            bendingEnergy: eBend,
            foundationPerpEnergy: ePerp,
            fractureEnergy: eFrac,
            substrateEnergy: eSub,
            interfaceEnergy: eInt,
            geomCrackDensity: gCrk,
            normW2: normW2,
            maxAbsWz: maxAbsW,
            minPrincipalStress: minSigP.isFinite ? minSigP : 0.0,
            intactStress11: intactStats.mean11,
            intactStress22: intactStats.mean22,
            intactVonMises: intactStats.meanVM,
            intactStress11Std: intactStats.std11,
            intactStress22Std: intactStats.std22,
            intactVonMisesStd: intactStats.stdVM,
            intactAreaFraction: intactStats.areaFraction
        )
    }

    private struct BucklingChunkResult: Sendable {
        var grad: [Double]
        var eMem: Double = 0.0
        var eBend: Double = 0.0
        var ePerp: Double = 0.0
        var eFrac: Double = 0.0
        var gCrk: Double = 0.0
        var eSub: Double = 0.0
        var eInt: Double = 0.0
        var sigFilm: Double = 0.0
        var sigTot: Double = 0.0
        var normW2: Double = 0.0
        var minPrinSig: Double = .infinity
        var intactAcc = IntactStressAccumulator()
    }

    @inline(never)
    private func evalEnergyAndGradientChunk(
        startIdx: Int,
        endIdx: Int,
        zFree: [Double],
        mu: Double,
        subPlasticHistory pHist: J2PlasticHistory2D?,
        intSlipHistory iHist: SubstratePlasticHistory?
    ) -> BucklingChunkResult {
        let nTot = nFreeDOFs
        let fMesh = film.mesh
        let pMesh = plateMesh
        let fElems = fMesh.elements
        let pElems = pMesh.elements
        let u1DOF = fMesh.u1DOF
        let u2DOF = fMesh.u2DOF
        let aDOF = fMesh.alphaDOF
        let nPlanar = nPlanarDOFs
        let nFilm = nFilmDOFs
        let isBilayer = (bilayer != nil)
        let su1SubDOF = bilayer?.subMesh.u1SubDOF
        let su2SubDOF = bilayer?.subMesh.u2SubDOF

        var acc = BucklingChunkResult(grad: [Double](repeating: 0.0, count: nTot))
        var qPlate = [Double](repeating: 0.0, count: 12)
        var dtx = [Double](repeating: 0.0, count: 4)
        var dty = [Double](repeating: 0.0, count: 4)
        var dwz = [Double](repeating: 0.0, count: 4)

        for ei in startIdx..<endIdx {
            let fe = fElems[ei]
            let pe = pElems[ei]
            let n0 = fe.nodes.0, n1 = fe.nodes.1, n2 = fe.nodes.2, n3 = fe.nodes.3

            let wf1 = (
                u1DOF[n0] >= 0 ? zFree[u1DOF[n0]] : 0.0,
                u1DOF[n1] >= 0 ? zFree[u1DOF[n1]] : 0.0,
                u1DOF[n2] >= 0 ? zFree[u1DOF[n2]] : 0.0,
                u1DOF[n3] >= 0 ? zFree[u1DOF[n3]] : 0.0
            )
            let wf2 = (
                u2DOF[n0] >= 0 ? zFree[u2DOF[n0]] : 0.0,
                u2DOF[n1] >= 0 ? zFree[u2DOF[n1]] : 0.0,
                u2DOF[n2] >= 0 ? zFree[u2DOF[n2]] : 0.0,
                u2DOF[n3] >= 0 ? zFree[u2DOF[n3]] : 0.0
            )
            let aLoc = (zFree[aDOF[n0]], zFree[aDOF[n1]], zFree[aDOF[n2]], zFree[aDOF[n3]])

            let ws1: (Double, Double, Double, Double)
            let ws2: (Double, Double, Double, Double)
            if isBilayer, let su1 = su1SubDOF, let su2 = su2SubDOF {
                ws1 = (
                    su1[n0] >= 0 ? zFree[nFilm + su1[n0]] : 0.0,
                    su1[n1] >= 0 ? zFree[nFilm + su1[n1]] : 0.0,
                    su1[n2] >= 0 ? zFree[nFilm + su1[n2]] : 0.0,
                    su1[n3] >= 0 ? zFree[nFilm + su1[n3]] : 0.0
                )
                ws2 = (
                    su2[n0] >= 0 ? zFree[nFilm + su2[n0]] : 0.0,
                    su2[n1] >= 0 ? zFree[nFilm + su2[n1]] : 0.0,
                    su2[n2] >= 0 ? zFree[nFilm + su2[n2]] : 0.0,
                    su2[n3] >= 0 ? zFree[nFilm + su2[n3]] : 0.0
                )
            } else {
                ws1 = (0, 0, 0, 0)
                ws2 = (0, 0, 0, 0)
            }

            for s in 0..<12 {
                let pd = pe.plateDOFs[s]
                qPlate[s] = pd >= 0 ? zFree[nPlanar + pd] : 0.0
            }
            for c in 0..<4 {
                dwz[c] = qPlate[c]
                dtx[c] = qPlate[4 + c]
                dty[c] = qPlate[8 + c]
            }

            let isBi = (bilayer != nil)
            let hasSub = isBi || film.hasNonlinearSubstrate || film.kFound > 0.0
            for gIdx in 0..<fe.gaussPoints.count {
                let fp = evalBucklingFilmAndPlateGP(
                    ei: ei, gIdx: gIdx, mu: mu,
                    wf1: wf1, wf2: wf2, aLoc: aLoc,
                    qPlate: qPlate, dwz: dwz, dtx: dtx, dty: dty,
                    acc: &acc
                )
                let sr: BucklingSubstrateGPResult = hasSub
                    ? evalBucklingSubstrateGP(
                        ei: ei, gIdx: gIdx, mu: mu, wt: fp.wt,
                        wf1Val: fp.wf1Val, wf2Val: fp.wf2Val,
                        ws1: ws1, ws2: ws2,
                        pHist: pHist, iHist: iHist, acc: &acc
                    )
                    : BucklingSubstrateGPResult()

                let sigFGP = fp.sig11 * film.e0_11 + fp.sig22 * film.e0_22 + fp.sig12 * film.e0_g12
                acc.sigFilm += fp.wt * sigFGP
                acc.sigTot += fp.wt * (sigFGP + (sr.subS11 * film.e0_11 + sr.subS22 * film.e0_22 + sr.subS12 * film.e0_g12))
                if fp.aVal < film.intactAlphaThreshold {
                    acc.intactAcc.add(weight: fp.wt, s11: fp.sig11, s22: fp.sig22, vm: fp.sigVM)
                }

                let gpRes = BucklingGPResult(
                    wt: fp.wt,
                    sig11: fp.sig11, sig22: fp.sig22, sig12: fp.sig12,
                    wzx: fp.wzx, wzy: fp.wzy,
                    gBend: fp.gBend,
                    dPsiDa: fp.dPsiDa,
                    tFilm1: isBi ? sr.intT1 : sr.subT1,
                    tFilm2: isBi ? sr.intT2 : sr.subT2,
                    subS11: sr.subS11, subS22: sr.subS22, subS12: sr.subS12,
                    intT1: sr.intT1, intT2: sr.intT2,
                    gshX: fp.gshX, gshY: fp.gshY,
                    fEvalD1: fp.fEvalD1,
                    mom0: fp.mom0, mom1: fp.mom1, mom2: fp.mom2
                )
                accumulateBucklingGPGradients(
                    ei: ei,
                    gIdx: gIdx,
                    gpRes: gpRes,
                    grad: &acc.grad
                )
            }
        }
        return acc
    }

    private struct BucklingGPResult {
        var wt: Double
        var sig11: Double
        var sig22: Double
        var sig12: Double
        var wzx: Double
        var wzy: Double
        var gBend: Double
        var dPsiDa: Double
        var tFilm1: Double
        var tFilm2: Double
        var subS11: Double
        var subS22: Double
        var subS12: Double
        var intT1: Double
        var intT2: Double
        var gshX: Double
        var gshY: Double
        var fEvalD1: Double
        var mom0: Double
        var mom1: Double
        var mom2: Double
    }

    private struct BucklingFilmPlateGPResult {
        var wt: Double
        var wf1Val: Double
        var wf2Val: Double
        var aVal: Double
        var sig11: Double
        var sig22: Double
        var sig12: Double
        var sigVM: Double
        var wzx: Double
        var wzy: Double
        var gBend: Double
        var dPsiDa: Double
        var gshX: Double
        var gshY: Double
        var fEvalD1: Double
        var mom0: Double
        var mom1: Double
        var mom2: Double
    }

    private struct BucklingSubstrateGPResult {
        var subT1: Double = 0.0
        var subT2: Double = 0.0
        var subS11: Double = 0.0
        var subS22: Double = 0.0
        var subS12: Double = 0.0
        var intT1: Double = 0.0
        var intT2: Double = 0.0
    }

    @inline(never)
    private func evalBucklingFilmAndPlateGP(
        ei: Int,
        gIdx: Int,
        mu: Double,
        wf1: (Double, Double, Double, Double),
        wf2: (Double, Double, Double, Double),
        aLoc: (Double, Double, Double, Double),
        qPlate: [Double],
        dwz: [Double],
        dtx: [Double],
        dty: [Double],
        acc: inout BucklingChunkResult
    ) -> BucklingFilmPlateGPResult {
        let pe = plateMesh.elements[ei]
        let pGP = pe.gaussPoints[gIdx]
        let wt = pGP.weight

        let usePoly = film.hasPolycrystalElasticContrast
        let gId = usePoly ? film.elemGrain[ei] : 0
        let gcE = film.gcElem[ei]
        let kShE = usePoly ? grainEffectiveShears[gId] : effectiveShearModulus
        let cBE = usePoly ? grainBendingVoigts[gId] : bendingVoigt

        let wf1Val = pGP.n.0 * wf1.0 + pGP.n.1 * wf1.1 + pGP.n.2 * wf1.2 + pGP.n.3 * wf1.3
        let wf2Val = pGP.n.0 * wf2.0 + pGP.n.1 * wf2.1 + pGP.n.2 * wf2.2 + pGP.n.3 * wf2.3
        let w1x = pGP.dNdx.0 * wf1.0 + pGP.dNdx.1 * wf1.1 + pGP.dNdx.2 * wf1.2 + pGP.dNdx.3 * wf1.3
        let w1y = pGP.dNdy.0 * wf1.0 + pGP.dNdy.1 * wf1.1 + pGP.dNdy.2 * wf1.2 + pGP.dNdy.3 * wf1.3
        let w2x = pGP.dNdx.0 * wf2.0 + pGP.dNdx.1 * wf2.1 + pGP.dNdx.2 * wf2.2 + pGP.dNdx.3 * wf2.3
        let w2y = pGP.dNdy.0 * wf2.0 + pGP.dNdy.1 * wf2.1 + pGP.dNdy.2 * wf2.2 + pGP.dNdy.3 * wf2.3

        let wzVal = pGP.n.0 * dwz[0] + pGP.n.1 * dwz[1] + pGP.n.2 * dwz[2] + pGP.n.3 * dwz[3]
        let wzx = pGP.dNdx.0 * dwz[0] + pGP.dNdx.1 * dwz[1] + pGP.dNdx.2 * dwz[2] + pGP.dNdx.3 * dwz[3]
        let wzy = pGP.dNdy.0 * dwz[0] + pGP.dNdy.1 * dwz[1] + pGP.dNdy.2 * dwz[2] + pGP.dNdy.3 * dwz[3]

        let aVal = pGP.n.0 * aLoc.0 + pGP.n.1 * aLoc.1 + pGP.n.2 * aLoc.2 + pGP.n.3 * aLoc.3
        let ax = pGP.dNdx.0 * aLoc.0 + pGP.dNdx.1 * aLoc.1 + pGP.dNdx.2 * aLoc.2 + pGP.dNdx.3 * aLoc.3
        let ay = pGP.dNdy.0 * aLoc.0 + pGP.dNdy.1 * aLoc.1 + pGP.dNdy.2 * aLoc.2 + pGP.dNdy.3 * aLoc.3

        let oneMinusA = 1.0 - aVal
        let gDeg = oneMinusA * oneMinusA + film.kRes
        let dgDeg = -2.0 * oneMinusA
        let degradeB = outOfPlane.degradeBending
        let gBend = degradeB ? gDeg : 1.0
        let dgBend = degradeB ? dgDeg : 0.0

        let e11 = mu * film.e0_11 + w1x + 0.5 * gBend * wzx * wzx
        let e22 = mu * film.e0_22 + w2y + 0.5 * gBend * wzy * wzy
        let g12 = mu * film.e0_g12 + w1y + w2x + gBend * wzx * wzy
        let matE = usePoly ? film.grainMaterials[gId] : film.material
        let ev = matE.evaluate(e11: e11, e22: e22, g12: g12)

        let sig11 = gDeg * ev.sigPlus.0 + ev.sigMinus.0
        let sig22 = gDeg * ev.sigPlus.1 + ev.sigMinus.1
        let sig12 = gDeg * ev.sigPlus.2 + ev.sigMinus.2
        let sigVM = (aVal < film.intactAlphaThreshold)
            ? matE.vonMisesStress(
                e11: e11, e22: e22, g12: g12,
                gDeg: gDeg, ev: ev, s11: sig11, s22: sig22, s12: sig12
            )
            : 0.0
        let sigPrinMin = 0.5 * (sig11 + sig22) - hypot(0.5 * (sig11 - sig22), sig12)
        if sigPrinMin < acc.minPrinSig { acc.minPrinSig = sigPrinMin }

        acc.eMem += wt * (gDeg * ev.psiPlus + ev.psiMinus)
        let pfK = film.pfKind
        let wLoc = (pfK == .at2) ? (aVal * aVal) : aVal
        let geomDens = (wLoc / (pfK.cw * film.ell)) + (film.ell / pfK.cw) * (ax * ax + ay * ay)
        acc.gCrk += wt * geomDens
        acc.eFrac += wt * (gcE * geomDens)
        acc.normW2 += wt * (wf1Val * wf1Val + wf2Val * wf2Val + wzVal * wzVal)

        let kap0 = pGP.dNdx.0 * dtx[0] + pGP.dNdx.1 * dtx[1] + pGP.dNdx.2 * dtx[2] + pGP.dNdx.3 * dtx[3]
        let kap1 = pGP.dNdy.0 * dty[0] + pGP.dNdy.1 * dty[1] + pGP.dNdy.2 * dty[2] + pGP.dNdy.3 * dty[3]
        let kap2 = pGP.dNdy.0 * dtx[0] + pGP.dNdy.1 * dtx[1] + pGP.dNdy.2 * dtx[2] + pGP.dNdy.3 * dtx[3]
            + pGP.dNdx.0 * dty[0] + pGP.dNdx.1 * dty[1] + pGP.dNdx.2 * dty[2] + pGP.dNdx.3 * dty[3]
        let mom = cBE.matVec(kap0, kap1, kap2)
        let psiBend = 0.5 * (kap0 * mom.0 + kap1 * mom.1 + kap2 * mom.2)

        var gamX = 0.0, gamY = 0.0
        for s in 0..<12 where pe.plateDOFs[s] >= 0 {
            gamX += pGP.bGammaX[s] * qPlate[s]
            gamY += pGP.bGammaY[s] * qPlate[s]
        }
        let psiShear = 0.5 * kShE * (gamX * gamX + gamY * gamY)
        acc.eBend += wt * (gBend * (psiBend + psiShear))

        let fEval = OutOfPlaneFoundationKind2D.evaluate(
            wz: wzVal, kind: outOfPlane.foundationKind, kPerp: outOfPlane.kPerp,
            cohesiveGamma: outOfPlane.cohesiveGamma, penaltyRatio: outOfPlane.contactPenaltyRatio, gaugeFloor: kPerpGauge
        )
        acc.ePerp += wt * fEval.energy

        let fvkStrainStress = 0.5 * (sig11 * wzx * wzx + sig22 * wzy * wzy) + sig12 * wzx * wzy
        return BucklingFilmPlateGPResult(
            wt: wt, wf1Val: wf1Val, wf2Val: wf2Val, aVal: aVal,
            sig11: sig11, sig22: sig22, sig12: sig12, sigVM: sigVM,
            wzx: wzx, wzy: wzy, gBend: gBend,
            dPsiDa: dgDeg * ev.psiPlus + dgBend * (psiBend + psiShear + fvkStrainStress),
            gshX: gBend * kShE * gamX, gshY: gBend * kShE * gamY,
            fEvalD1: fEval.d1,
            mom0: mom.0, mom1: mom.1, mom2: mom.2
        )
    }

    @inline(never)
    private func evalBucklingSubstrateGP(
        ei: Int,
        gIdx: Int,
        mu: Double,
        wt: Double,
        wf1Val: Double,
        wf2Val: Double,
        ws1: (Double, Double, Double, Double),
        ws2: (Double, Double, Double, Double),
        pHist: J2PlasticHistory2D?,
        iHist: SubstratePlasticHistory?,
        acc: inout BucklingChunkResult
    ) -> BucklingSubstrateGPResult {
        var res = BucklingSubstrateGPResult()
        let flatGP = ei * 4 + gIdx
        if let bi = bilayer {
            let pGP = plateMesh.elements[ei].gaussPoints[gIdx]
            let etaH = bi.substrate.thicknessRatio
            let ws1Val = pGP.n.0 * ws1.0 + pGP.n.1 * ws1.1 + pGP.n.2 * ws1.2 + pGP.n.3 * ws1.3
            let ws2Val = pGP.n.0 * ws2.0 + pGP.n.1 * ws2.1 + pGP.n.2 * ws2.2 + pGP.n.3 * ws2.3
            let ws1x = pGP.dNdx.0 * ws1.0 + pGP.dNdx.1 * ws1.1 + pGP.dNdx.2 * ws1.2 + pGP.dNdx.3 * ws1.3
            let ws1y = pGP.dNdy.0 * ws1.0 + pGP.dNdy.1 * ws1.1 + pGP.dNdy.2 * ws1.2 + pGP.dNdy.3 * ws1.3
            let ws2x = pGP.dNdx.0 * ws2.0 + pGP.dNdx.1 * ws2.1 + pGP.dNdx.2 * ws2.2 + pGP.dNdx.3 * ws2.3
            let ws2y = pGP.dNdy.0 * ws2.0 + pGP.dNdy.1 * ws2.1 + pGP.dNdy.2 * ws2.2 + pGP.dNdy.3 * ws2.3
            let evS = bi.substrate.evaluate(
                e11: mu * film.e0_11 + ws1x, e22: mu * film.e0_22 + ws2y, g12: mu * film.e0_g12 + ws1y + ws2x,
                ep11Old: pHist?.ep11[flatGP] ?? 0.0,
                ep22Old: pHist?.ep22[flatGP] ?? 0.0,
                gp12Old: pHist?.gp12[flatGP] ?? 0.0,
                pOld: pHist?.p[flatGP] ?? 0.0
            )
            acc.eSub += wt * etaH * evS.energy
            res.subS11 = etaH * evS.sig11
            res.subS22 = etaH * evS.sig22
            res.subS12 = etaH * evS.sig12

            if bi.kInt > 0.0 {
                let dw1 = wf1Val - ws1Val
                let dw2 = wf2Val - ws2Val
                if bi.interfacePlasticity == .linearElastic {
                    acc.eInt += wt * (0.5 * bi.kInt * (dw1 * dw1 + dw2 * dw2))
                    res.intT1 = bi.kInt * dw1
                    res.intT2 = bi.kInt * dw2
                } else {
                    let iRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                        w1: dw1, w2: dw2,
                        wp1: iHist?.wp1[flatGP] ?? 0.0,
                        wp2: iHist?.wp2[flatGP] ?? 0.0,
                        pOld: iHist?.p[flatGP] ?? 0.0,
                        kFound: bi.kInt, tauY: bi.interfaceYieldStress, hardH: bi.interfaceHardeningH
                    )
                    acc.eInt += wt * iRes.energy
                    res.intT1 = iRes.t1
                    res.intT2 = iRes.t2
                }
            }
        } else if film.hasNonlinearSubstrate {
            let sRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                w1: wf1Val, w2: wf2Val,
                wp1: iHist?.wp1[flatGP] ?? 0.0,
                wp2: iHist?.wp2[flatGP] ?? 0.0,
                pOld: iHist?.p[flatGP] ?? 0.0,
                kFound: film.kFound, tauY: film.substrateYieldStress, hardH: film.substrateHardeningH
            )
            acc.eSub += wt * sRes.energy
            res.subT1 = sRes.t1
            res.subT2 = sRes.t2
        } else if film.kFound > 0.0 {
            acc.eSub += wt * (0.5 * film.kFound * (wf1Val * wf1Val + wf2Val * wf2Val))
        }
        return res
    }

    @inline(never)
    private func accumulateBucklingGPGradients(
        ei: Int,
        gIdx: Int,
        gpRes: BucklingGPResult,
        grad gLoc: inout [Double]
    ) {
        let fe = film.mesh.elements[ei]
        let pe = plateMesh.elements[ei]
        let pGP = pe.gaussPoints[gIdx]
        let wt = gpRes.wt

        @inline(__always) func shapeAt(_ corner: Int) -> (Double, Double, Double) {
            switch corner {
            case 0: return (pGP.dNdx.0, pGP.dNdy.0, pGP.n.0)
            case 1: return (pGP.dNdx.1, pGP.dNdy.1, pGP.n.1)
            case 2: return (pGP.dNdx.2, pGP.dNdy.2, pGP.n.2)
            default: return (pGP.dNdx.3, pGP.dNdy.3, pGP.n.3)
            }
        }

        for a in 0..<fe.activeCoupledDOFs.count {
            let dofA = fe.activeCoupledDOFs[a]
            let slot = fe.activeCoupledSlots[a]
            let comp = slot / 4
            let (dnx, dny, nv) = shapeAt(slot % 4)
            if comp == 0 {
                gLoc[dofA] += wt * (gpRes.sig11 * dnx + gpRes.sig12 * dny + gpRes.tFilm1 * nv)
            } else if comp == 1 {
                gLoc[dofA] += wt * (gpRes.sig22 * dny + gpRes.sig12 * dnx + gpRes.tFilm2 * nv)
            } else {
                gLoc[dofA] += wt * (gpRes.dPsiDa * nv)
            }
        }

        if let se = bilayer?.subMesh.elements[ei] {
            let nFilm = nFilmDOFs
            for a in 0..<se.activeUDOFs.count {
                let dofA = nFilm + se.activeUDOFs[a]
                let slot = se.activeUSlots[a]
                let (dnx, dny, nv) = shapeAt(slot % 4)
                if slot < 4 {
                    gLoc[dofA] += wt * (gpRes.subS11 * dnx + gpRes.subS12 * dny - gpRes.intT1 * nv)
                } else {
                    gLoc[dofA] += wt * (gpRes.subS22 * dny + gpRes.subS12 * dnx - gpRes.intT2 * nv)
                }
            }
        }

        let nPlanar = nPlanarDOFs
        let fvkX = gpRes.gBend * (gpRes.sig11 * gpRes.wzx + gpRes.sig12 * gpRes.wzy)
        let fvkY = gpRes.gBend * (gpRes.sig12 * gpRes.wzx + gpRes.sig22 * gpRes.wzy)
        for a in 0..<pe.activeDOFs.count {
            let pSlot = pe.activeSlots[a]
            let dofA = nPlanar + pe.activeDOFs[a]
            let (dnx, dny, nv) = shapeAt(pSlot % 4)
            var val = gpRes.gshX * pGP.bGammaX[pSlot] + gpRes.gshY * pGP.bGammaY[pSlot]
            if pSlot < 4 {
                val += fvkX * dnx + fvkY * dny + gpRes.fEvalD1 * nv
            } else if pSlot < 8 {
                val += gpRes.gBend * (gpRes.mom0 * dnx + gpRes.mom2 * dny)
            } else {
                val += gpRes.gBend * (gpRes.mom1 * dny + gpRes.mom2 * dnx)
            }
            gLoc[dofA] += wt * val
        }
    }

    // MARK: - VariationalModel Required Evaluation & Metric

    public func evalState(wFree zFree: [Double], mu: Double, needJac: Bool = true) -> EvalState {
        let ge = evalEnergyAndGradient(zFree: zFree, mu: mu)
        guard ge.valid else { return .invalid }
        return EvalState(
            valid: true,
            energy: ge.energy,
            force: ge.force,
            residual: ge.gradient,
            stiffness: nil,
            residualMu: nil,
            extra: stateExtra(from: ge, zFree: zFree, mu: mu)
        )
    }

    public func dotS(_ a: [Double], _ b: [Double]) -> Double {
        let mb = metricS.matVec(b)
        var s = 0.0
        vDSP_dotprD(a, 1, mb, 1, &s, vDSP_Length(min(a.count, mb.count)))
        return s
    }
    public func normS(_ a: [Double]) -> Double { sqrt(max(0.0, dotS(a, a))) }

    public func canonicalizeEigenvectorSign(_ v: inout [Double]) {
        guard let first = v.first(where: { abs($0) > 1e-12 }), first < 0.0 else { return }
        for i in 0..<v.count { v[i] = -v[i] }
    }

    public func modeNumberEstimate(_ v: [Double]) -> Int { 1 }
    public func translationModes(of wFree: [Double]) -> [[Double]] { [] }
    public func reflect(_ wFree: [Double]) -> [Double]? { nil }

    // MARK: - Strictly SPD Block Preconditioner (Planar Blocks + SPD Plate Block)

    /// Builds strictly SPD preconditioning blocks for monolithic L-BFGS:
    /// - Single-layer 6-DOF: `(kFilmU, nil, hAlpha, kPlate)`
    /// - Bilayer 8-DOF: `(kFilmU, kSubU, hAlpha, kPlate)`
    /// Note: `kPlate` NEVER includes the indefinite FvK geometric stress term `int sigma^f : (grad w_z x grad w_z) dA`.
    public func assembleBlockPlateSPDPreconditioner(
        zFree: [Double],
        mu: Double,
        undamaged: Bool,
        alphaDiagExtra: [Double]? = nil,
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil
    ) -> (kFilmU: SparseSymmetricCSC, kSubU: SparseSymmetricCSC?, hAlpha: SparseSymmetricCSC, kPlate: SparseSymmetricCSC) {
        let kFilmU: SparseSymmetricCSC
        let kSubU: SparseSymmetricCSC?
        var hAlpha: SparseSymmetricCSC

        let zUse = (zFree.count == nFreeDOFs) ? zFree : homogeneousState(mu: mu)
        let zPlanar = Array(zUse[0..<nPlanarDOFs])
        if let bi = bilayer {
            let p3 = bi.assembleBlock3SPDPreconditioner(
                zFree: zPlanar, mu: mu, undamaged: undamaged, alphaDiagExtra: alphaDiagExtra,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
            )
            kFilmU = p3.kFilmU
            kSubU = p3.kSubU
            hAlpha = p3.hAlpha
        } else {
            let sHist = (intSlipHistory?.count == 4 * film.mesh.elements.count) ? intSlipHistory : nil
            let p2 = film.assembleBlockSPDPreconditioner(
                zFree: zPlanar, mu: mu, undamaged: undamaged, alphaDiagExtra: alphaDiagExtra,
                substrateHistory: sHist
            )
            kFilmU = p2.kU
            kSubU = nil
            hAlpha = p2.hAlpha
        }

        // Build strictly SPD K_plate = K_bend(gb_eff) + K_shear(gb_eff) + kPerpEff * M_z
        // (and fold positive 2*(psiBend + psiShear) into H_alpha when degradeBending == true)
        let pMesh = plateMesh
        let pPat = pMesh.patternPlate
        let kPerpBase = (outOfPlane.foundationKind != .none && outOfPlane.kPerp > 0.0)
            ? outOfPlane.kPerp
            : kPerpGauge

        if undamaged || (!outOfPlane.degradeBending && outOfPlane.foundationKind != .unilateralContact && outOfPlane.foundationKind != .unilateralCohesiveDelam) {
            var kPVals = kPlateConstUncracked.values
            let mzVals = pMesh.MzPlate.values
            for i in 0..<kPVals.count {
                kPVals[i] += kPerpBase * mzVals[i]
            }
            return (kFilmU, kSubU, hAlpha, SparseSymmetricCSC(pattern: pPat, values: kPVals))
        }

        var kPVals = [Double](repeating: 0.0, count: pPat.nnz)
        let fMesh = film.mesh
        let aDOF = fMesh.alphaDOF
        let cB = bendingVoigt
        let kSh = effectiveShearModulus
        let degradeB = outOfPlane.degradeBending
        let gbFloor = max(1e-3, film.kRes)
        let fKindOOP = outOfPlane.foundationKind
        let kP = outOfPlane.kPerp
        let pen = max(1.0, outOfPlane.contactPenaltyRatio)
        let nPlanar = nPlanarDOFs

        var qPlate = [Double](repeating: 0.0, count: 12)
        var dtx = [Double](repeating: 0.0, count: 4)
        var dty = [Double](repeating: 0.0, count: 4)
        var b0 = [Double](repeating: 0.0, count: 12)
        var b1 = [Double](repeating: 0.0, count: 12)
        var b2 = [Double](repeating: 0.0, count: 12)

        let usePoly = film.hasPolycrystalElasticContrast
        for ei in 0..<pMesh.elements.count {
            let pe = pMesh.elements[ei]
            let nds = pe.nodes
            let aN = (
                min(1.0, max(0.0, zUse[aDOF[nds.0]])),
                min(1.0, max(0.0, zUse[aDOF[nds.1]])),
                min(1.0, max(0.0, zUse[aDOF[nds.2]])),
                min(1.0, max(0.0, zUse[aDOF[nds.3]]))
            )
            for s in 0..<12 {
                let pd = pe.plateDOFs[s]
                qPlate[s] = pd >= 0 ? zUse[nPlanar + pd] : 0.0
            }
            for c in 0..<4 {
                dtx[c] = qPlate[4 + c]
                dty[c] = qPlate[8 + c]
            }
            let mP = pe.activeDOFs.count
            let fEi = pe.ex * fMesh.ny + pe.ey
            let fElem = fMesh.elements[fEi]
            let gId = usePoly ? film.elemGrain[fEi] : 0
            let cBE = usePoly ? grainBendingVoigts[gId] : cB
            let kShE = usePoly ? grainEffectiveShears[gId] : kSh

            for gp in pe.gaussPoints {
                let wt = gp.weight
                let nVec = [gp.n.0, gp.n.1, gp.n.2, gp.n.3]
                let dnxArr = [gp.dNdx.0, gp.dNdx.1, gp.dNdx.2, gp.dNdx.3]
                let dnyArr = [gp.dNdy.0, gp.dNdy.1, gp.dNdy.2, gp.dNdy.3]
                let aVal = gp.n.0 * aN.0 + gp.n.1 * aN.1 + gp.n.2 * aN.2 + gp.n.3 * aN.3
                let gb = degradeB ? max(gbFloor, (1.0 - aVal) * (1.0 - aVal) + film.kRes) : 1.0

                let wzVal = gp.n.0 * qPlate[0] + gp.n.1 * qPlate[1] + gp.n.2 * qPlate[2] + gp.n.3 * qPlate[3]
                var kPerpEff = kPerpBase
                if fKindOOP == .unilateralContact && wzVal < 0.0 {
                    kPerpEff = max(kPerpGauge, pen * kP)
                } else if fKindOOP == .unilateralCohesiveDelam {
                    kPerpEff = (wzVal < 0.0) ? max(kPerpGauge, pen * kP) : max(kPerpGauge, 0.25 * kP)
                }

                for a in 0..<mP {
                    let s = pe.activeSlots[a]
                    let c = s % 4
                    if s < 4 {
                        b0[a] = 0.0; b1[a] = 0.0; b2[a] = 0.0
                    } else if s < 8 {
                        b0[a] = dnxArr[c]; b1[a] = 0.0; b2[a] = dnyArr[c]
                    } else {
                        b0[a] = 0.0; b1[a] = dnyArr[c]; b2[a] = dnxArr[c]
                    }
                }

                var sIdx = 0
                for a in 0..<mP {
                    let sa = pe.activeSlots[a]
                    let cbVec = cBE.matVec(b0[a], b1[a], b2[a])
                    let gxA = gp.bGammaX[sa]
                    let gyA = gp.bGammaY[sa]
                    for b in a..<mP {
                        let sb = pe.activeSlots[b]
                        let kIdx = pe.scatterPlate[sIdx]
                        sIdx += 1
                        var val = gb * (cbVec.0 * b0[b] + cbVec.1 * b1[b] + cbVec.2 * b2[b]
                            + kShE * (gxA * gp.bGammaX[sb] + gyA * gp.bGammaY[sb]))
                        if sa < 4 && sb < 4 {
                            val += kPerpEff * nVec[sa] * nVec[sb]
                        }
                        kPVals[kIdx] += wt * val
                    }
                }

                if degradeB {
                    let kap0 = dnxArr[0] * dtx[0] + dnxArr[1] * dtx[1] + dnxArr[2] * dtx[2] + dnxArr[3] * dtx[3]
                    let kap1 = dnyArr[0] * dty[0] + dnyArr[1] * dty[1] + dnyArr[2] * dty[2] + dnyArr[3] * dty[3]
                    let kap2 = dnyArr[0] * dtx[0] + dnyArr[1] * dtx[1] + dnyArr[2] * dtx[2] + dnyArr[3] * dtx[3]
                        + dnxArr[0] * dty[0] + dnxArr[1] * dty[1] + dnxArr[2] * dty[2] + dnxArr[3] * dty[3]
                    let mom = cBE.matVec(kap0, kap1, kap2)
                    let psiBend = 0.5 * (kap0 * mom.0 + kap1 * mom.1 + kap2 * mom.2)
                    var gamX = 0.0, gamY = 0.0
                    for s in 0..<12 where pe.plateDOFs[s] >= 0 {
                        gamX += gp.bGammaX[s] * qPlate[s]
                        gamY += gp.bGammaY[s] * qPlate[s]
                    }
                    let psiShear = 0.5 * kShE * (gamX * gamX + gamY * gamY)
                    let twoPsiB = 2.0 * (psiBend + psiShear)
                    if twoPsiB > 0.0 {
                        var sAIdx = 0
                        for a in 0..<4 {
                            let nA = nVec[fElem.activeAlphaCorners[a]]
                            for b in a..<4 {
                                hAlpha.values[fElem.scatterAlpha[sAIdx]] += wt * twoPsiB * nA * nVec[fElem.activeAlphaCorners[b]]
                                sAIdx += 1
                            }
                        }
                    }
                }
            }
        }
        return (kFilmU, kSubU, hAlpha, SparseSymmetricCSC(pattern: pPat, values: kPVals))
    }

    // MARK: - Diagnostics & 2D Field Snapshot

    public func initialNotchAlphaLowerBound() -> [Double] {
        film.initialNotchAlphaLowerBound()
    }

    public func makeZeroSubstratePlasticHistory() -> J2PlasticHistory2D {
        bilayer?.makeZeroSubstratePlasticHistory() ?? J2PlasticHistory2D.zero(nGaussPoints: 0)
    }

    public func makeZeroInterfaceSlipHistory() -> SubstratePlasticHistory {
        if let bi = bilayer { return bi.makeZeroInterfaceSlipHistory() }
        return film.makeZeroSubstrateHistory()
    }

    public func commitStepHistory(
        zFree: [Double],
        mu: Double,
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory?
    ) -> (sub: J2PlasticHistory2D, intSlip: SubstratePlasticHistory?) {
        if let bi = bilayer {
            let zPl = zFree.count >= nPlanarDOFs ? Array(zFree[0..<nPlanarDOFs]) : bi.homogeneousState(mu: mu)
            let committed = bi.commitHistory(zFree: zPl, mu: mu, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory)
            return (committed.substrate, committed.interface)
        } else if film.usesPlasticSubstrateHistory, let prev = intSlipHistory {
            let zFl = zFree.count >= nFilmDOFs ? Array(zFree[0..<nFilmDOFs]) : film.homogeneousState(mu: mu)
            return (subPlasticHistory, film.commitSubstrateHistory(zFree: zFl, previous: prev))
        }
        return (subPlasticHistory, intSlipHistory)
    }

    public func stateExtra(from ge: GradientEval, zFree: [Double], mu: Double) -> StateExtra {
        let fMesh = film.mesh
        let eHom = homogeneousEnergy(mu: mu)
        var maxA = -Double.infinity
        var minA = Double.infinity
        var meanA = 0.0
        if zFree.count >= nFilmDOFs {
            for nd in 0..<fMesh.nNodes {
                let a = zFree[fMesh.alphaNodeToCoupled[nd]]
                if a > maxA { maxA = a }
                if a < minA { minA = a }
                meanA += a * fMesh.nodalAreaWeights[nd]
            }
        } else {
            maxA = 0.0; minA = 0.0
        }
        let midNode = (fMesh.nNodeX / 2) * fMesh.nNodeY + (fMesh.nNodeY / 2)
        let leftNode = (fMesh.nNodeY / 2)
        let rightNode = (fMesh.nNodeX - 1) * fMesh.nNodeY + (fMesh.nNodeY / 2)
        let fLeft = zFree.count >= nFilmDOFs ? zFree[fMesh.alphaNodeToCoupled[leftNode]] : 0.0
        let fRight = zFree.count >= nFilmDOFs ? zFree[fMesh.alphaNodeToCoupled[rightNode]] : 0.0
        let fMid = zFree.count >= nFilmDOFs ? zFree[fMesh.alphaNodeToCoupled[midNode]] : 0.0

        return StateExtra(
            eHom: eHom,
            dE: ge.energy - eHom,
            maxField: maxA.isFinite ? maxA : 0.0,
            minField: minA.isFinite ? minA : 0.0,
            phiL1: meanA,
            normL2: sqrt(max(0.0, ge.normW2)),
            fieldLeft: fLeft,
            fieldRight: fRight,
            fieldMid: fMid,
            lam: 1.0,
            p: mu,
            deviceForceP: ge.force,
            betaS: .nan,
            nuS: .nan,
            transverseNormL2: 0.0,
            maxDamage: maxA.isFinite ? maxA : 0.0,
            crackLength: ge.geomCrackDensity * fMesh.area,
            elasticEnergy: ge.elasticEnergy + ge.substrateEnergy + ge.interfaceEnergy,
            fractureEnergy: ge.fractureEnergy,
            filmStress: ge.filmStress,
            intactStress11: ge.intactStress11,
            intactStress22: ge.intactStress22,
            intactVonMises: ge.intactVonMises,
            intactStress11Std: ge.intactStress11Std,
            intactStress22Std: ge.intactStress22Std,
            intactVonMisesStd: ge.intactVonMisesStd,
            intactAreaFraction: ge.intactAreaFraction,
            maxAbsWz: ge.maxAbsWz,
            bendingEnergy: ge.bendingEnergy
        )
    }

    public func spatialSnapshot(wFree zFree: [Double], mu: Double) -> SpatialSnapshot {
        .field2D(fieldSnapshot2D(zFree: zFree, mu: mu, nodalSubstrateSlip: nil, nodalSubstratePlasticStrain: nil, nodalSubstrateVonMises: nil))
    }

    public func fieldSnapshot2D(
        zFree: [Double],
        mu: Double,
        nodalSubstrateSlip: [Float]? = nil,
        nodalSubstratePlasticStrain: [Float]? = nil,
        nodalSubstrateVonMises: [Float]? = nil
    ) -> FieldSnapshot2D {
        let fMesh = film.mesh
        let pMesh = plateMesh
        let gnx = fMesh.nx + 1
        let gny = fMesh.ny + 1
        let nPts = gnx * gny

        let base: FieldSnapshot2D
        if let bi = bilayer {
            let zPl = (zFree.count >= nPlanarDOFs) ? Array(zFree[0..<nPlanarDOFs]) : bi.homogeneousState(mu: mu)
            base = bi.fieldSnapshot2D(
                zFree: zPl, mu: mu,
                nodalSubstrateSlip: nodalSubstrateSlip,
                nodalSubstratePlasticStrain: nodalSubstratePlasticStrain,
                nodalSubstrateVonMises: nodalSubstrateVonMises
            )
        } else {
            let zFl = (zFree.count >= nFilmDOFs) ? Array(zFree[0..<nFilmDOFs]) : film.homogeneousState(mu: mu)
            base = film.fieldSnapshot2D(
                zFree: zFl, mu: mu, nodalSubstrateSlip: nodalSubstrateSlip,
                nodalSubstratePlasticStrain: nil, nodalSubstrateVonMises: nil
            )
        }

        let zPlate: [Double] = (zFree.count >= nFreeDOFs)
            ? Array(zFree[nPlanarDOFs..<nFreeDOFs])
            : [Double](repeating: 0.0, count: pMesh.nFree)
        let wzGrid = pMesh.extractDisplayGridWz(zPlate)
        var maxAbsW = 0.0
        for v in wzGrid where v.isFinite {
            let av = abs(v)
            if av > maxAbsW { maxAbsW = av }
        }

        // Compute FvK minimum principal film stress sigma_min(X) and updated von Mises / psi+
        // accounting for the nonlinear 0.5 * |grad(w_z)|^2 membrane relief!
        let w1G = base.w1 ?? [Double](repeating: 0.0, count: nPts)
        let w2G = base.w2 ?? [Double](repeating: 0.0, count: nPts)
        let aG = base.alpha ?? [Double](repeating: 0.0, count: nPts)
        let eBar11 = mu * film.e0_11
        let eBar22 = mu * film.e0_22
        let eBarG12 = mu * film.e0_g12

        var sMinSum = [Double](repeating: 0.0, count: fMesh.nNodes)
        var vmSum = [Double](repeating: 0.0, count: fMesh.nNodes)
        var psiSum = [Double](repeating: 0.0, count: fMesh.nNodes)
        var cnt = [Double](repeating: 0.0, count: fMesh.nNodes)

        for ei in 0..<fMesh.elements.count {
            let elem = fMesh.elements[ei]
            let matE = film.elementMaterial(ei)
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
            let wzx = gx.0 * wzGrid[i00] + gx.1 * wzGrid[i10] + gx.2 * wzGrid[i11] + gx.3 * wzGrid[i01]
            let wzy = gy.0 * wzGrid[i00] + gy.1 * wzGrid[i10] + gy.2 * wzGrid[i11] + gy.3 * wzGrid[i01]
            let aC = 0.25 * (aG[i00] + aG[i10] + aG[i11] + aG[i01])
            let gDeg = (1.0 - aC) * (1.0 - aC) + film.kRes
            let gBend = outOfPlane.degradeBending ? gDeg : 1.0

            let e11 = eBar11 + w1x + 0.5 * gBend * wzx * wzx
            let e22 = eBar22 + w2y + 0.5 * gBend * wzy * wzy
            let g12 = eBarG12 + w1y + w2x + gBend * wzx * wzy
            let ev = matE.evaluate(e11: e11, e22: e22, g12: g12)
            let s11 = gDeg * ev.sigPlus.0 + ev.sigMinus.0
            let s22 = gDeg * ev.sigPlus.1 + ev.sigMinus.1
            let s12 = gDeg * ev.sigPlus.2 + ev.sigMinus.2
            let sigMin = 0.5 * (s11 + s22) - hypot(0.5 * (s11 - s22), s12)
            let vm: Double
            if matE.planeKind == .planeStrain {
                let (s33, s23, s13) = matE.planeStrainOutOfPlaneStress(
                    e11: e11, e22: e22, g12: g12,
                    gDeg: gDeg, ev: ev, s11: s11, s22: s22
                )
                let d12 = s11 - s22, d23 = s22 - s33, d31 = s33 - s11
                vm = sqrt(max(0.0, 0.5 * (d12 * d12 + d23 * d23 + d31 * d31) + 3.0 * (s12 * s12 + s23 * s23 + s13 * s13)))
            } else {
                vm = sqrt(max(0.0, s11 * s11 - s11 * s22 + s22 * s22 + 3.0 * s12 * s12))
            }

            for nd in [elem.nodes.0, elem.nodes.1, elem.nodes.2, elem.nodes.3] {
                sMinSum[nd] += sigMin
                vmSum[nd] += vm
                psiSum[nd] += ev.psiPlus
                cnt[nd] += 1.0
            }
        }

        var sigMinGrid = [Double](repeating: 0.0, count: nPts)
        var vmGrid = [Double](repeating: 0.0, count: nPts)
        var psiGrid = [Double](repeating: 0.0, count: nPts)
        for iy in 0..<gny {
            let uy = (fMesh.bcY == .periodic) ? (iy % fMesh.nNodeY) : iy
            let row = iy * gnx
            for ix in 0..<gnx {
                let ux = (fMesh.bcX == .periodic) ? (ix % fMesh.nNodeX) : ix
                let nd = ux * fMesh.nNodeY + uy
                let w = max(1.0, cnt[nd])
                sigMinGrid[row + ix] = sMinSum[nd] / w
                vmGrid[row + ix] = vmSum[nd] / w
                psiGrid[row + ix] = psiSum[nd] / w
            }
        }

        return FieldSnapshot2D(
            nx: base.nx, ny: base.ny, subdivisions: base.subdivisions,
            lx: base.lx, ly: base.ly,
            xs: base.xs, ys: base.ys,
            w: base.w, u: base.u, gx: base.gx, gy: base.gy,
            gradNorm: base.gradNorm, minEllipticity: base.minEllipticity,
            u1: base.u1, u2: base.u2, w1: base.w1, w2: base.w2,
            alpha: base.alpha,
            vonMises: vmGrid,
            psiPlus: psiGrid,
            gcField: base.gcField,
            grainOrientation: base.grainOrientation,
            grainOrientationMode: base.grainOrientationMode,
            grainModulus: base.grainModulus,
            grainID: base.grainID,
            substrateSlip: base.substrateSlip,
            substratePlasticStrain: base.substratePlasticStrain,
            substrateVonMises: base.substrateVonMises,
            wz: wzGrid,
            minPrincipalStress: sigMinGrid,
            vertexX: base.vertexX,
            vertexY: base.vertexY,
            conicMode: base.conicMode,
            maxAbsU1: base.maxAbsU1,
            maxAbsU2: base.maxAbsU2,
            maxAbsWz: maxAbsW,
            meshKindLabel: base.meshKindLabel + " + FvK",
            meshGeometryTag: base.meshGeometryTag
        )
    }
}
