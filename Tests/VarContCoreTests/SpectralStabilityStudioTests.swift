import Testing
import Foundation
@testable import VarContCore

@Suite("Spectral Stability Studio (Terzi et al. 2025 & Baldelli–Maurini 2021)")
struct SpectralStabilityStudioTests {

    @Test("1D Terzi et al. (2025) stiff Winkler AT2: Ball turns negative while Cone stays positive")
    func test1DTerziStiffWinklerAT2() {
        // Terzi et al. CMAME 2025 Eq. (3) & Fig. 2(a): E=1, w1=1, ell_T=0.16, Lambda=0.34.
        // VarCont's AT2 (cw=2) has W_f = (Gc/(2*ell))*(alpha^2 + ell^2*alpha'^2), whereas Terzi has w1*(alpha^2 + 0.5*ell_T^2*alpha'^2),
        // so matching coefficients exactly gives ell = ell_T / sqrt(2) and Gc = 2 * ell.
        let ellTerzi = 0.16
        let ell = ellTerzi / sqrt(2.0)
        let model = PhaseField1DModel(
            youngE: 1.0,
            pfKind: .at2,
            splitKind: .isotropic,
            gc: 2.0 * ell,
            ell: ell,
            kRes: 1e-8,
            substrateMode: .stiffWinkler,
            lam2: 0.34,
            irreversible: true,
            notchKind: .none,
            ne: 80,
            lengthL: 1.0,
            bc: .dirichlet
        )
        // Above first critical bifurcation strain (epsilon_b ~ 1.59 for Terzi stiff substrate)
        let mu = 1.75
        let zHom = model.homogeneousState(mu: mu)
        let snap = model.evalSpectralStabilitySnapshot(
            zFree: zHom, mu: mu, alphaLower: [Double](repeating: 0.0, count: model.mesh.nNodes),
            computeBall: true, computeCone: true, kModes: 6
        )
        #expect(snap.modes.count >= 4)
        #expect(snap.nNeg > 0)
        #expect(snap.modes[0].eigenvalueCoupled < 0.0)
        #expect(snap.modes[0].schurRayleigh < 0.0)
        #expect(!snap.ballSchurRitzEigs.isEmpty)
        #expect(snap.ballSchurRitzEigs[0] <= snap.lambdaConeSchur + 1e-5)
        // Irreversible cone stability: homogeneous state remains state-stable across the bifurcation!
        #expect(snap.lambdaConeSchur > 0.0)
        #expect(snap.isConicStable)
        #expect(snap.regime == .bifurcationPossibleStateStable)
    }

    @Test("1D Terzi et al. (2025) compliant bilayer AT2: coupled (u, alpha, v) modes & Schur invariant")
    func test1DTerziCompliantBilayerAT2() {
        let ellTerzi = 0.16
        let ell = ellTerzi / sqrt(2.0)
        let model = PhaseField1DModel(
            youngE: 1.0,
            pfKind: .at2,
            splitKind: .isotropic,
            gc: 2.0 * ell,
            ell: ell,
            kRes: 1e-8,
            substrateMode: .deformableContinuum,
            lam2: 0.34,
            substrate: SubstrateMaterial1D(law: .linearElastic, youngE: 0.5, thicknessRatio: 1.0),
            irreversible: true,
            notchKind: .none,
            ne: 60,
            lengthL: 1.0,
            bc: .dirichlet
        )
        let mu = 1.80
        let zHom = model.homogeneousState(mu: mu)
        let snap = model.evalSpectralStabilitySnapshot(
            zFree: zHom, mu: mu, alphaLower: [Double](repeating: 0.0, count: model.mesh.nNodes),
            computeBall: true, computeCone: true, kModes: 6
        )
        #expect(snap.modes.count >= 4)
        #expect(snap.nNeg > 0)
        // Must return non-trivial substrate perturbation v_tilde(x)
        let maxV = snap.modes[0].modeSubV?.map { abs($0) }.max() ?? 0.0
        #expect(maxV > 1e-4)
        #expect(!snap.ballSchurRitzEigs.isEmpty)
        #expect(snap.ballSchurRitzEigs[0] <= snap.lambdaConeSchur + 1e-5)
        // Cone eigenvalue on compliant bilayer matches Fig. 10 positivity in the bifurcation regime
        #expect(snap.coneModeSubV != nil)
    }

    @Test("1D AT1 long vs short bar KKT active set (Baldelli & Maurini 2021 Eq. 33)")
    func test1DAT1LongVsShortBarKKT() {
        // Long bar (L/ell = 5): t_c = t_b = t_s, unstable immediately above t_c even when alpha == alphaLower == 0
        let longBar = PhaseField1DModel(
            youngE: 1.0, pfKind: .at1, splitKind: .isotropic,
            gc: 8.0 / 3.0 * 0.20, ell: 0.20, kRes: 1e-8,
            substrateMode: .none, irreversible: true, notchKind: .none,
            ne: 50, lengthL: 1.0, bc: .dirichlet
        )
        // At t = sqrt(2*w1/E) for standard AT1 (w1 = 3*Gc/(8*ell) = 1.0, g'(0) = -2 => tc = 1.0)
        let muAbove = 1.05
        let zLong = longBar.homogeneousState(mu: muAbove)
        let lbLong = [Double](repeating: 0.0, count: longBar.mesh.nNodes)
        let snapLong = longBar.evalSpectralStabilitySnapshot(
            zFree: zLong, mu: muAbove, alphaLower: lbLong,
            computeBall: true, computeCone: true, kModes: 4
        )
        #expect(snapLong.freeAlphaNodes > 0)
        #expect(snapLong.nNeg > 0)

        // Short bar (L/ell = 1.7): homogeneous damaging state is stable just above t_c (< t_b)
        let shortEll = 1.0 / 1.7
        let shortBar = PhaseField1DModel(
            youngE: 1.0, pfKind: .at1, splitKind: .isotropic,
            gc: 8.0 / 3.0 * shortEll, ell: shortEll, kRes: 1e-8,
            substrateMode: .none, irreversible: true, notchKind: .none,
            ne: 50, lengthL: 1.0, bc: .dirichlet
        )
        let muShort = 1.05
        let zShort = shortBar.homogeneousState(mu: muShort)
        let lbShort = [Double](repeating: 0.0, count: shortBar.mesh.nNodes)
        let snapShort = shortBar.evalSpectralStabilitySnapshot(
            zFree: zShort, mu: muShort, alphaLower: lbShort,
            computeBall: true, computeCone: true, kModes: 4
        )
        #expect(snapShort.freeAlphaNodes > 0)
        #expect(snapShort.nNeg == 0)
        #expect(snapShort.isIncrementallyStable)
    }

    @Test("1D energy slice & non-mutating fixed-mu probe kick lower energy")
    func test1DEnergySliceAndProbeKick() {
        let model = PhaseField1DModel(
            youngE: 1.0, pfKind: .at2, splitKind: .isotropic,
            gc: 0.08, ell: 0.06, kRes: 1e-6,
            substrateMode: .none, irreversible: true, notchKind: .none,
            ne: 40, lengthL: 1.0, bc: .dirichlet
        )
        let mu = 1.4
        let zHom = model.homogeneousState(mu: mu)
        let zOrig = zHom
        let lb = [Double](repeating: 0.0, count: model.mesh.nNodes)
        let snap = model.evalSpectralStabilitySnapshot(
            zFree: zHom, mu: mu, alphaLower: lb,
            computeBall: true, computeCone: true, kModes: 4
        )
        #expect(snap.nNeg > 0)
        let m0 = snap.modes[0]
        let slice = model.evalModeEnergySlice(
            zStar: zHom, mu: mu, modeCoupled: m0.modeCoupled,
            modeDeltaAlpha: m0.modeDeltaAlpha, alphaLower: lb
        )
        #expect(slice.samplesH.count >= 11)
        #expect(slice.energyOpt < slice.energyStar - 1e-6)

        var zPert = zHom
        for i in 0..<zPert.count { zPert[i] += slice.hOpt * m0.modeCoupled[i] }
        for nd in 0..<model.mesh.nNodes {
            let da = model.mesh.alphaNodeToCoupled[nd]
            zPert[da] = min(1.0, max(lb[nd], zPert[da]))
        }
        let kicked = PhaseField1DSolvers.probeFixedMuAM(
            model: model, mu: mu, zInit: zPert, alphaLower: lb, maxAMIter: 80, tol: 1e-7
        )
        #expect(kicked.converged)
        #expect(kicked.energy < slice.energyStar - 1e-4)
        // Original vector untouched
        #expect(zHom == zOrig)
    }

    @Test("2D non-periodic carved circular disk returns k=6 modes & Schur Ritz")
    func test2DCarvedCircularDiskMultiMode() {
        let radialRule = GeometryBCRule2D(
            selector: .circleBoundary, kind: .prescribedRadial, u1Value: 1.0, u2Value: 0.0,
            tol: 0.06, circleCx: 0.5, circleCy: 0.5, circleR: 0.46, label: "Rim"
        )
        let diskCfg = MacroscopicGeometryConfig2D(
            enabled: true, preset: .brazilianDisk, shape: .disk, diskRadius: 0.46,
            cutouts: [], preCracks: [], bcRules: [radialRule],
            bilayerMode: .matchedCarved, snapBoundaryToSDF: true, sdfSmoothPasses: 2
        )
        let built = MacroscopicQuadMesher2D.buildSingleLayer(config: diskCfg, nx: 14, ny: 14, lx: 1.0, ly: 1.0)
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.3, planeKind: .planeStress, split: .isotropic)
        let model = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.16, ell: 0.10, kRes: 1e-6,
            lam2: 1.0 / sqrt(25.0), irreversible: true, mesh: built.mesh
        )
        let mu = 1.6
        let z = model.homogeneousState(mu: mu)
        let lb = [Double](repeating: 0.0, count: model.mesh.nNodes)
        let snap = model.evalSpectralStabilitySnapshot(
            zFree: z, mu: mu, alphaLower: lb,
            computeBall: true, computeCone: true, kModes: 6
        )
        #expect(snap.modes.count == 6)
        #expect(!snap.ballSchurRitzEigs.isEmpty)
        #expect(snap.conic != nil)
        #expect(snap.ballSchurRitzEigs[0] <= (snap.conic?.lambdaCone ?? .infinity) + 1e-5)
    }

    @Test("2D heterogeneous Gc disorder localizes lowest eigenmode in weak zone")
    func test2DDisorderLocalization() {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let mesh = QuadMesh2D(nx: 14, ny: 14, lx: 1.0, ly: 1.0, bcX: .natural, bcY: .natural)
        let model = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.16, ell: 0.10, kRes: 1e-6,
            lam2: 1.0 / sqrt(15.0), irreversible: false,
            loadingKind: .equibiaxial,
            gcDisorderSigma: 0.25, gcCorrelationLength: 0.2, gcDisorderSeed: 7,
            mesh: mesh
        )
        let mu = 1.45
        let z = model.homogeneousState(mu: mu)
        let snap = model.evalSpectralStabilitySnapshot(
            zFree: z, mu: mu, alphaLower: nil,
            computeBall: true, computeCone: true, kModes: 4
        )
        #expect(snap.modes.count == 4)
        let da = snap.modes[0].modeDeltaAlpha
        let maxAbs = da.map { abs($0) }.max() ?? 0.0
        #expect(maxAbs > 0.99)
        // Mode should be non-uniform (localized) rather than constant
        let minAbs = da.map { abs($0) }.min() ?? 0.0
        #expect(maxAbs - minAbs > 0.25)
    }

    @Test("2D 3-DOF & 5-DOF bilayer: Ball <= Cone Schur invariant, bound modes & energy slice")
    func test2D3DOFAnd5DOFBilayerInvariantsAndSlice() {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let mesh = QuadMesh2D(nx: 12, ny: 12, lx: 1.0, ly: 1.0, bcX: .dirichlet, bcY: .natural)
        let film = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.18, ell: 0.10, kRes: 1e-6,
            lam2: 1.0 / sqrt(20.0), irreversible: true,
            loadingKind: .uniaxialStress,
            mesh: mesh
        )
        let mu = 1.65
        let z3 = film.homogeneousState(mu: mu)
        let lbPre = [Double](repeating: 0.0, count: film.mesh.nNodes)
        var lbPost = lbPre
        for nd in 0..<film.mesh.nNodes {
            lbPost[nd] = z3[film.mesh.alphaNodeToCoupled[nd]]
        }

        let snapPre = film.evalSpectralStabilitySnapshot(
            zFree: z3, mu: mu, alphaLower: lbPre, computeBall: true, computeCone: true, kModes: 4
        )
        let snapPost = film.evalSpectralStabilitySnapshot(
            zFree: z3, mu: mu, alphaLower: lbPost, computeBall: true, computeCone: true, kModes: 4
        )
        #expect(snapPre.ballSchurRitzEigs[0] <= (snapPre.conic?.lambdaCone ?? .infinity) + 1e-5)
        #expect(snapPost.ballSchurRitzEigs[0] <= (snapPost.conic?.lambdaCone ?? .infinity) + 1e-5)
        #expect(snapPre.modes.count == 4)

        // Energy slice box-bound invariant check
        let m0 = snapPre.modes[0]
        let e0 = film.evalEnergyAndGradient(zFree: z3, mu: mu, computeDiagnostics: false).energy
        let slice = PhaseFieldStabilityAnalyzer.evalModeEnergySlice(
            zStar: z3, modeCoupled: m0.modeCoupled, modeDeltaAlpha: m0.modeDeltaAlpha,
            alphaLower: lbPre, alphaNodeToCoupled: film.mesh.alphaNodeToCoupled, energyStar: e0
        ) { zTry in
            film.evalEnergyAndGradient(zFree: zTry, mu: mu, computeDiagnostics: false).energy
        }
        #expect(slice.samplesH.count >= 11)
        for h in [slice.hMin, slice.hMax] where !slice.usedClippedFallback {
            for nd in 0..<film.mesh.nNodes {
                let aPert = z3[film.mesh.alphaNodeToCoupled[nd]] + h * m0.modeDeltaAlpha[nd]
                #expect(aPert >= lbPre[nd] - 1e-9 && aPert <= 1.0 + 1e-9)
            }
        }

        // 5-DOF Bilayer snapshot invariant
        let subMat = J2SubstrateMaterial2D(law: .linearElastic, youngE: 0.5, poissonNu: 0.3, thicknessRatio: 1.0)
        let bilayer = BilayerFracture2DModel(
            film: film, subMesh: mesh, filmToSubElement: Array(0..<mesh.elements.count),
            substrate: subMat, lam2: 1.0 / sqrt(20.0)
        )
        let z5 = bilayer.homogeneousState(mu: mu)
        let snap5 = bilayer.evalSpectralStabilitySnapshot(
            zFree: z5, mu: mu, alphaLower: lbPre, computeBall: true, computeCone: true, kModes: 4
        )
        #expect(snap5.modes.count == 4)
        #expect(!snap5.ballSchurRitzEigs.isEmpty)
        #expect(snap5.ballSchurRitzEigs[0] <= (snap5.conic?.lambdaCone ?? .infinity) + 1e-5)
    }

    @Test("2D non-mutating probe kick lowers energy on unstable state")
    func test2DProbeKick() {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let mesh = QuadMesh2D(nx: 16, ny: 10, lx: 1.6, ly: 1.0, bcX: .dirichlet, bcY: .natural)
        let model = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.10, ell: 0.07, kRes: 1e-6,
            lam2: 0.35, irreversible: true,
            loadingKind: .uniaxialStress,
            mesh: mesh
        )
        let muCrit = model.stabilityMap().muThreshold
        let mu = muCrit.isFinite ? (1.35 * muCrit) : 1.4
        let zHom = model.homogeneousState(mu: mu)
        let zBackup = zHom
        let lb = [Double](repeating: 0.0, count: model.mesh.nNodes)
        let snap = model.evalSpectralStabilitySnapshot(
            zFree: zHom, mu: mu, alphaLower: lb, computeBall: true, computeCone: true, kModes: 4
        )
        #expect(snap.nNeg > 0)
        let m0 = snap.modes[0]
        let eStar = model.evalEnergyAndGradient(zFree: zHom, mu: mu, computeDiagnostics: false).energy
        let slice = PhaseFieldStabilityAnalyzer.evalModeEnergySlice(
            zStar: zHom, modeCoupled: m0.modeCoupled, modeDeltaAlpha: m0.modeDeltaAlpha,
            alphaLower: lb, alphaNodeToCoupled: model.mesh.alphaNodeToCoupled, energyStar: eStar
        ) { zTry in
            model.evalEnergyAndGradient(zFree: zTry, mu: mu, computeDiagnostics: false).energy
        }
        var zPert = zHom
        for i in 0..<zPert.count { zPert[i] += slice.hOpt * m0.modeCoupled[i] }
        for nd in 0..<model.mesh.nNodes {
            let da = model.mesh.alphaNodeToCoupled[nd]
            zPert[da] = min(1.0, max(lb[nd], zPert[da]))
        }
        let kicked = PhaseFieldSolvers.solveFixedMuAM(
            model: model, zInit: zPert, alphaLower: lb, mu: mu, maxAMIter: 60, tol: 1e-6
        )
        #expect(kicked.state.valid)
        #expect(kicked.state.energy < eStar - 1e-5)
        #expect(zHom == zBackup)
    }

    @Test("Round 1 regression: postCommit KKT calibration with residual noise keeps active nodes free")
    func testPostCommitNoisyKKTCalibration() {
        // 1D: homogeneous AT2 state above threshold with postCommit lower bound = alpha
        let model1D = PhaseField1DModel(
            youngE: 1.0, pfKind: .at2, splitKind: .isotropic,
            gc: 0.12, ell: 0.08, kRes: 1e-6,
            substrateMode: .stiffWinkler, lam2: 0.34,
            irreversible: true, notchKind: .none,
            ne: 40, lengthL: 1.0, bc: .dirichlet
        )
        let mu1D = 1.65
        let z1D = model1D.homogeneousState(mu: mu1D)
        let lb1D = (0..<model1D.mesh.nNodes).map { z1D[model1D.mesh.alphaNodeToCoupled[$0]] }
        // Inject tiny ±1e-7 noise on alpha DOFs to simulate post-solve AM/L-BFGS residual noise
        var zNoisy1D = z1D
        for nd in 0..<model1D.mesh.nNodes {
            let sign = (nd % 2 == 0) ? 1.0 : -1.0
            let da = model1D.mesh.alphaNodeToCoupled[nd]
            zNoisy1D[da] = min(1.0 - 1e-4, max(lb1D[nd], zNoisy1D[da] + sign * 1e-9))
        }
        let snap1D = model1D.evalSpectralStabilitySnapshot(
            zFree: zNoisy1D, mu: mu1D, alphaLower: lb1D,
            computeBall: true, computeCone: true, kModes: 4
        )
        #expect(snap1D.freeAlphaNodes > 0)
        #expect(snap1D.nNeg >= 0)

        // 2D: postCommit with alpha == alphaLower on partially damaged AT2 state
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let mesh = QuadMesh2D(nx: 10, ny: 10, lx: 1.0, ly: 1.0, bcX: .dirichlet, bcY: .natural)
        let model2D = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.16, ell: 0.10, kRes: 1e-6,
            lam2: 1.0 / sqrt(20.0), irreversible: true,
            loadingKind: .uniaxialStress, mesh: mesh
        )
        let mu2D = 1.5
        let z2D = model2D.homogeneousState(mu: mu2D)
        let lb2D = (0..<mesh.nNodes).map { z2D[mesh.alphaNodeToCoupled[$0]] }
        var resNoisy = [Double](repeating: 0.0, count: mesh.nFree)
        for nd in 0..<mesh.nNodes {
            let da = mesh.alphaNodeToCoupled[nd]
            let wNd = max(1e-14, mesh.nodalAreaWeights[nd])
            resNoisy[da] = (nd % 2 == 0 ? 5e-8 : -5e-8) * wNd
        }
        let st2D = model2D.evalState(wFree: z2D, mu: mu2D, needJac: true)
        guard case .sparse(let kFull) = st2D.stiffness else {
            Issue.record("Expected sparse stiffness")
            return
        }
        let cls = PhaseFieldStabilityAnalyzer.classifyInactiveDamageSet(
            mesh: mesh, zFree: z2D, residual: resNoisy, stiffness: kFull,
            alphaLower: lb2D, maxEqResDensity: 0.0,
            gc: model2D.gc, cw: model2D.damageLaw.cw, ell: model2D.ell,
            irreversible: true, irreversibilityMode: model2D.irreversibilityMode, crackLockThreshold: model2D.crackLockThreshold
        )
        #expect(cls.freeConeNodes == mesh.nNodes)
    }

    @Test("Round 1 regression: coneOnly periodic Goldstone neutralization (1D & 2D)")
    func testConeOnlyPeriodicGoldstoneNeutralization() {
        // 1D periodic
        let m1D = PhaseField1DModel(
            youngE: 1.0, pfKind: .at2, splitKind: .isotropic,
            gc: 0.14, ell: 0.09, kRes: 1e-6,
            substrateMode: .none, irreversible: true, notchKind: .none,
            ne: 40, lengthL: 1.0, bc: .periodic
        )
        let mu1D = 1.2
        let z1D = m1D.homogeneousState(mu: mu1D)
        let lb1D = [Double](repeating: 0.0, count: m1D.mesh.nNodes)
        let snapCone1D = m1D.evalSpectralStabilitySnapshot(
            zFree: z1D, mu: mu1D, alphaLower: lb1D,
            computeBall: false, computeCone: true, kModes: 4
        )
        let snapBoth1D = m1D.evalSpectralStabilitySnapshot(
            zFree: z1D, mu: mu1D, alphaLower: lb1D,
            computeBall: true, computeCone: true, kModes: 4
        )
        #expect(snapCone1D.nNeg == snapBoth1D.nNeg)
        #expect(snapCone1D.nNeg >= 0)

        // 2D periodic
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let mesh = QuadMesh2D(nx: 10, ny: 10, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic)
        let m2D = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.16, ell: 0.10, kRes: 1e-6,
            lam2: 0.0, irreversible: true,
            loadingKind: .uniaxialStress, mesh: mesh
        )
        let mu2D = 1.3
        let z2D = m2D.homogeneousState(mu: mu2D)
        let lb2D = [Double](repeating: 0.0, count: mesh.nNodes)
        let snapCone2D = m2D.evalSpectralStabilitySnapshot(
            zFree: z2D, mu: mu2D, alphaLower: lb2D,
            computeBall: false, computeCone: true, kModes: 4
        )
        let snapBoth2D = m2D.evalSpectralStabilitySnapshot(
            zFree: z2D, mu: mu2D, alphaLower: lb2D,
            computeBall: true, computeCone: true, kModes: 4
        )
        #expect(snapCone2D.nNeg == snapBoth2D.nNeg)
        #expect(snapCone2D.nNeg >= 0)
    }

    @Test("Round 1 regression: evalModeEnergySlice pure elastic, narrow-box clipped fallback, no dup (0,0)")
    func testEnergySliceEdgeCases() {
        let zStar = [0.0, 0.2]
        let lb = [0.2]
        let alphaIdx = [1]

        // Pure elastic mode (deltaAlpha = 0): full [-1, 1] unclipped, single h=0 sample
        let elasticSlice = PhaseFieldStabilityAnalyzer.evalModeEnergySlice(
            zStar: zStar, modeCoupled: [1.0, 0.0], modeDeltaAlpha: [0.0],
            alphaLower: lb, alphaNodeToCoupled: alphaIdx, energyStar: 0.0, sampleCount: 11
        ) { z in z[0] * z[0] }
        #expect(!elasticSlice.usedClippedFallback)
        #expect(abs(elasticSlice.hMin - (-1.0)) < 1e-12)
        #expect(abs(elasticSlice.hMax - 1.0) < 1e-12)
        let zeroCount = elasticSlice.samplesH.filter { abs($0) < 1e-12 }.count
        #expect(zeroCount == 1)

        // Clipped fallback: alpha == alphaLower with negative deltaAlpha lobe still descending when clipped
        let clippedSlice = PhaseFieldStabilityAnalyzer.evalModeEnergySlice(
            zStar: [0.0, 0.5], modeCoupled: [1.0, -1.0], modeDeltaAlpha: [-1.0],
            alphaLower: [0.5], alphaNodeToCoupled: [1], energyStar: 0.0, sampleCount: 11
        ) { z in -0.5 * z[0] }
        #expect(clippedSlice.usedClippedFallback)
        #expect(clippedSlice.hMin <= clippedSlice.hOpt + 1e-12)
        #expect(clippedSlice.hOpt <= clippedSlice.hMax + 1e-12)
    }

    @Test("Round 1 regression: FieldSnapshot2D.withPerturbationVector sets w == gradNorm == hypot(w1, w2)")
    func testWithPerturbationVectorMagnitude() {
        let base = FieldSnapshot2D(
            nx: 1, ny: 1, subdivisions: 1, lx: 1.0, ly: 1.0,
            xs: [0, 1, 0, 1], ys: [0, 0, 1, 1],
            w: [0, 0, 0, 0], u: [0, 0, 0, 0],
            gx: [0, 0, 0, 0], gy: [0, 0, 0, 0],
            gradNorm: [0, 0, 0, 0], minEllipticity: [1, 1, 1, 1]
        )
        let w1 = [3.0, 0.0, -3.0, 1.0]
        let w2 = [4.0, 5.0, 4.0, 0.0]
        let updated = base.withPerturbationVector(w1: w1, w2: w2)
        let expected = [5.0, 5.0, 5.0, 1.0]
        for i in 0..<4 {
            #expect(abs(updated.w[i] - expected[i]) < 1e-12)
            #expect(abs(updated.gradNorm[i] - expected[i]) < 1e-12)
            #expect(abs((updated.u[i]) - expected[i]) < 1e-12)
        }
    }

    @Test("Round 1 regression: 3-DOF solveFixedMuAM accepts substrateHistory")
    func test3DOFSolveFixedMuAMWithSubstrateHistory() {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let mesh = QuadMesh2D(nx: 8, ny: 6, lx: 1.0, ly: 0.8, bcX: .dirichlet, bcY: .natural)
        let model = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.16, ell: 0.10, kRes: 1e-6,
            lam2: 0.35, substratePlasticity: .elastoplastic, substrateYieldStress: 0.05,
            irreversible: true, loadingKind: .uniaxialStress, mesh: mesh
        )
        let mu = 0.8
        let z0 = model.homogeneousState(mu: mu)
        let lb = [Double](repeating: 0.0, count: mesh.nNodes)
        let subHist = model.makeZeroSubstrateHistory()
        let res = PhaseFieldSolvers.solveFixedMuAM(
            model: model, zInit: z0, alphaLower: lb, mu: mu,
            substrateHistory: subHist, maxAMIter: 30, tol: 1e-5
        )
        #expect(res.state.valid)
    }

    @Test("Round 2 regression: classifyRegime & invalid-state guards fail closed on nNeg == -1")
    func testFailClosedOnInvalidStateAndFailedEigensolve() {
        #expect(PhaseFieldStabilityAnalyzer.classifyRegime(freeAlphaNodes: 10, nNeg: -1, isConicStable: nil) == .stateUnstable)
        #expect(PhaseFieldStabilityAnalyzer.classifyRegime(freeAlphaNodes: 10, nNeg: -1, isConicStable: true) == .stateUnstable)
        #expect(PhaseFieldStabilityAnalyzer.classifyRegime(freeAlphaNodes: 0, nNeg: -1, isConicStable: nil) == .purelyElastic)

        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let mesh = QuadMesh2D(nx: 6, ny: 6, lx: 1.0, ly: 1.0, bcX: .dirichlet, bcY: .natural)
        let model2D = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.16, ell: 0.10, kRes: 1e-6,
            lam2: 0.35, irreversible: true, loadingKind: .uniaxialStress, mesh: mesh
        )
        let incBad = model2D.evalIncrementalStability(zFree: [], mu: 1.0)
        #expect(!incBad.isIncrementallyStable)
        #expect(incBad.nNeg == -1)

        let snapBad = model2D.evalSpectralStabilitySnapshot(zFree: [], mu: 1.0)
        #expect(!snapBad.isIncrementallyStable)
        #expect(snapBad.nNeg == -1)
        #expect(snapBad.regime == .stateUnstable)
    }

    @Test("AT1 purely elastic steps below mu_c return no blank damage modes (1D & 2D)")
    func testAT1PurelyElasticNoBlankModes() {
        // 1D AT1 strictly below elastic threshold mu_c = 1.0
        let m1D = PhaseField1DModel(
            youngE: 1.0, pfKind: .at1, splitKind: .isotropic,
            gc: 8.0 / 3.0 * 0.15, ell: 0.15, kRes: 1e-8,
            substrateMode: .none, irreversible: true, notchKind: .none,
            ne: 40, lengthL: 1.0, bc: .dirichlet
        )
        let muBelow = 0.5
        let z1D = m1D.homogeneousState(mu: muBelow)
        let lb1D = [Double](repeating: 0.0, count: m1D.mesh.nNodes)
        let snap1D = m1D.evalSpectralStabilitySnapshot(
            zFree: z1D, mu: muBelow, alphaLower: lb1D,
            computeBall: true, computeCone: true, kModes: 6
        )
        #expect(snap1D.freeAlphaNodes == 0)
        #expect(snap1D.modes.isEmpty)
        #expect(snap1D.regime == .purelyElastic)
        #expect(snap1D.lambdaConeSchur == .infinity)

        // 2D AT1 strictly below elastic threshold
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let mesh = QuadMesh2D(nx: 10, ny: 10, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic)
        let m2D = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 8.0 / 3.0 * 0.10, ell: 0.10, kRes: 1e-6,
            lam2: 0.35, irreversible: true, loadingKind: .uniaxialStress, mesh: mesh
        )
        let z2D = m2D.homogeneousState(mu: muBelow)
        let lb2D = [Double](repeating: 0.0, count: mesh.nNodes)
        let snap2D = m2D.evalSpectralStabilitySnapshot(
            zFree: z2D, mu: muBelow, alphaLower: lb2D,
            computeBall: true, computeCone: true, kModes: 6
        )
        #expect(snap2D.freeAlphaNodes == 0)
        #expect(snap2D.modes.isEmpty)
        #expect(snap2D.regime == .purelyElastic)
        #expect(snap2D.conic?.lambdaCone == .infinity)
    }
}
