import Foundation
import Testing
@testable import VarContCore

@Suite("2D Föppl-von Kármán + MITC4 Out-of-Plane Buckling Verification Suite")
struct BucklingFracture2DTests {

    // MARK: - 1. MITC4 Zero-Locking Thin-Plate Bending Test

    @Test("MITC4 simply-supported thin plate (h_f / h = 1e-3) matches Kirchhoff analytic deflection (< 2% error) on uniform and 15%-jittered meshes")
    func testMITC4ZeroLockingThinPlateBending() {
        let lx = 1.0
        let ly = 1.0
        let nx = 20
        let ny = 20
        let hMesh = lx / Double(nx)
        let hf = 1e-3 * hMesh // Extreme Kirchhoff limit h_f / h = 1e-3 (h_f / L = 5e-5)

        for jitter in [0.0, 0.15] {
            let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.30, planeKind: .planeStress, split: .isotropic)
            let mesh = QuadMesh2D(
                nx: nx, ny: ny, lx: lx, ly: ly,
                bcX: .dirichlet, bcY: .dirichlet,
                pinRigidModes: true,
                meshJitter: jitter, meshJitterSeed: 42
            )
            let film = PhaseFieldFracture2DModel(
                material: mat, pfKind: .at2, gc: 0.5, ell: 0.08, kRes: 1e-6,
                lam2: .infinity, loadingKind: .uniaxialStrain, notchKind: .none, mesh: mesh
            )
            let oop = OutOfPlanePlateConfig2D(
                enabled: true, thicknessHf: hf, foundationKind: .none, kPerp: 0.0, degradeBending: false
            )
            let model = BucklingFracture2DModel(base: .singleLayer(film), outOfPlane: oop)

            // Exact Kirchhoff deflection for q(x,y) = q0 * sin(pi x / Lx) * sin(pi y / Ly):
            // w_exact(x,y) = wMax * sin(pi x / Lx) * sin(pi y / Ly)
            // wMax = q0 / (D * pi^4 * (1/Lx^2 + 1/Ly^2)^2)
            let dMod = model.bendingModulusD
            let denom = dMod * pow(Double.pi, 4) * pow(1.0 / (lx * lx) + 1.0 / (ly * ly), 2)
            let q0 = denom * 1.0 // choose q0 so wMax_exact == 1.0

            let pMesh = model.plateMesh
            var qNodal = [Double](repeating: 0.0, count: pMesh.nFree)
            for nd in 0..<pMesh.nNodes {
                let dw = pMesh.wDOF[nd]
                if dw >= 0 {
                    let x = pMesh.quadMesh.nodeX[nd]
                    let y = pMesh.quadMesh.nodeY[nd]
                    qNodal[dw] = q0 * sin(Double.pi * x / lx) * sin(Double.pi * y / ly)
                }
            }
            let rhs = pMesh.MzPlate.matVec(qNodal)
            let zZero = model.homogeneousState(mu: 0.0)
            let blocks = model.assembleBlockPlateSPDPreconditioner(zFree: zZero, mu: 0.0, undamaged: true)
            let sol = SparseCholeskyFactor(matrix: blocks.kPlate).solve(rhs)

            let centerNd = (nx / 2) * pMesh.nNodeY + (ny / 2)
            let wCenter = sol[pMesh.wDOF[centerNd]]
            let relErr = abs(wCenter - 1.0)
            #expect(wCenter.isFinite)
            #expect(relErr < 0.02, "MITC4 shear-locking check failed for jitter=\(jitter): wCenter=\(wCenter), relErr=\(relErr)")
        }
    }

    // MARK: - 2. Exact Central FD Gradient & Conjugate Force Verification

    @Test("Exact central finite-difference gradient and conjugate force dE/dmu agree to < 1e-6 for 6-DOF single-layer and 8-DOF bilayer")
    func testExactFDGradientAndConjugateForce() {
        let eps = 1e-5
        let bcs: [(EdgeBC2D, EdgeBC2D)] = [(.periodic, .periodic), (.periodic, .natural), (.dirichlet, .natural), (.dirichlet, .dirichlet)]
        let foundations: [OutOfPlaneFoundationKind2D] = [.none, .bilateralWinkler, .unilateralContact, .unilateralCohesiveDelam]

        for isBilayer in [false, true] {
            for (bcX, bcY) in bcs {
                for fKind in foundations {
                    for degradeB in [true, false] {
                        let mat = ElasticMaterial2D(youngE: 1.4, poissonNu: 0.27, planeKind: .planeStress, split: .miehe)
                        let baseModel: BucklingFracture2DModel.PlanarBase
                        if isBilayer {
                            let sub = J2SubstrateMaterial2D(
                                law: .elastoplasticJ2, youngE: 0.4, poissonNu: 0.35,
                                planeKind: .planeStress, yieldStress: 0.08, hardeningH: 0.02, thicknessRatio: 1.8
                            )
                            let bi = BilayerFracture2DModel(
                                material: mat, pfKind: .at2, gc: 0.25, ell: 0.09, kRes: 1e-5,
                                lam2: 0.65, interfacePlasticity: .elastoplastic, interfaceYieldStress: 0.06, interfaceHardeningH: 0.01,
                                substrate: sub, loadingKind: .custom, customE0: (1.0, -0.35, 0.25), notchKind: .none,
                                nx: 4, ny: 4, lx: 1.0, ly: 0.8, bcX: bcX, bcY: bcY, meshJitter: 0.15
                            )
                            baseModel = .bilayer(bi)
                        } else {
                            let qMesh = QuadMesh2D(
                                nx: 4, ny: 4, lx: 1.0, ly: 0.8, bcX: bcX, bcY: bcY, pinRigidModes: true, meshJitter: 0.15
                            )
                            let sm = PhaseFieldFracture2DModel(
                                material: mat, pfKind: .at1, gc: 0.25, ell: 0.09, kRes: 1e-5,
                                lam2: .infinity, loadingKind: .pureShear, notchKind: .none, mesh: qMesh
                            )
                            baseModel = .singleLayer(sm)
                        }

                        let oop = OutOfPlanePlateConfig2D(
                            enabled: true, thicknessHf: 0.07, foundationKind: fKind,
                            kPerp: 2.2, cohesiveGamma: 0.02, contactPenaltyRatio: 40.0,
                            degradeBending: degradeB, imperfectionAmp: 1e-2
                        )
                        let model = BucklingFracture2DModel(base: baseModel, outOfPlane: oop)

                        // Smooth mixed perturbation so both positive & negative w_z occur (tests unilateral branches safely away from w_z=0 kink)
                        var z = model.homogeneousState(mu: 0.12)
                        for i in 0..<z.count {
                            let s = sin(0.73 * Double(i + 1))
                            if i < model.nFilmDOFs {
                                z[i] += 0.015 * s
                            } else if i < model.nPlanarDOFs {
                                z[i] += 0.012 * cos(0.51 * Double(i + 1))
                            } else {
                                z[i] += 0.03 * s + 0.008 // nonzero shift so w_z stays off exact 0 kink
                            }
                        }
                        // Clamp alpha to interior (0.15..0.65)
                        for nd in 0..<model.film.mesh.nNodes {
                            z[model.film.mesh.alphaNodeToCoupled[nd]] = 0.25 + 0.15 * sin(0.9 * Double(nd + 1))
                        }

                        let subH = model.makeZeroSubstratePlasticHistory()
                        let intH: SubstratePlasticHistory? = model.usesPlasticSubstrateHistory ? model.makeZeroInterfaceSlipHistory() : nil

                        let mu = -0.09
                        let ge = model.evalEnergyAndGradient(zFree: z, mu: mu, subPlasticHistory: subH, intSlipHistory: intH)
                        #expect(ge.valid)

                        // Spot-check ~18 DOFs spanning film w_f, alpha, optional sub w_s, plate w_z, theta_x, theta_y
                        let strideStep = max(1, z.count / 18)
                        var maxRelErr = 0.0
                        for idx in stride(from: 0, to: z.count, by: strideStep) {
                            var zp = z; zp[idx] += eps
                            var zm = z; zm[idx] -= eps
                            let gp = model.evalEnergyAndGradient(zFree: zp, mu: mu, subPlasticHistory: subH, intSlipHistory: intH)
                            let gm = model.evalEnergyAndGradient(zFree: zm, mu: mu, subPlasticHistory: subH, intSlipHistory: intH)
                            let fd = (gp.energy - gm.energy) / (2.0 * eps)
                            let an = ge.gradient[idx]
                            let rel = abs(fd - an) / max(1e-8, abs(fd) + abs(an))
                            if rel > maxRelErr { maxRelErr = rel }
                        }
                        #expect(maxRelErr < 1e-6, "FD gradient mismatch bilayer=\(isBilayer) bc=(\(bcX),\(bcY)) f=\(fKind) degB=\(degradeB): relErr=\(maxRelErr)")

                        // Conjugate force dE/dmu
                        let gMuP = model.evalEnergyAndGradient(zFree: z, mu: mu + eps, subPlasticHistory: subH, intSlipHistory: intH)
                        let gMuM = model.evalEnergyAndGradient(zFree: z, mu: mu - eps, subPlasticHistory: subH, intSlipHistory: intH)
                        let fdForce = (gMuP.energy - gMuM.energy) / (2.0 * eps)
                        let forceRel = abs(fdForce - ge.force) / max(1e-8, abs(fdForce) + abs(ge.force))
                        #expect(forceRel < 1e-6, "Conjugate force mismatch: relErr=\(forceRel)")
                    }
                }
            }
        }
    }

    // MARK: - 3. Analytic Winkler Wrinkling Onset & 2D DFT Wavevector

    @Test("Periodic film on bilateral Winkler foundation stays flat below |sigma_c|, buckles above |sigma_c|, and locks onto q* = (k_perp / D)^(1/4)")
    func testAnalyticWinklerWrinklingOnsetAndFFTWavevector() {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)
        let lx = 2.4
        let ly = 1.2
        let nx = 36
        let ny = 12
        let qMesh = QuadMesh2D(nx: nx, ny: ny, lx: lx, ly: ly, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        // High G_c so film remains elastic in compression while buckling occurs cleanly
        let film = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 2.0, ell: 0.08, kRes: 1e-6,
            lam2: .infinity, irreversible: false, loadingKind: .uniaxialStrain, notchKind: .none, mesh: qMesh
        )
        let hf = 0.08
        let kPerp = 2.0
        let oop = OutOfPlanePlateConfig2D(
            enabled: true, thicknessHf: hf, foundationKind: .bilateralWinkler,
            kPerp: kPerp, degradeBending: false, imperfectionAmp: 1e-3
        )
        let model = BucklingFracture2DModel(base: .singleLayer(film), outOfPlane: oop)

        // Critical buckling stress: sigma_c = -2*sqrt(D*k_perp) ~ -0.06746 => mu_c = -0.06324
        let qStar = pow(kPerp / model.bendingModulusD, 0.25)

        // Subcritical run: mu = 0 -> -0.04 (well below |mu_c|)
        let subOpts = PhaseFieldLBFGSOptions(
            muMin: -0.04, muMax: 0.0, nLoadSteps: 6,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 15, maxLBFGSIters: 200, gradTol: 1e-6,
            noiseAmplitude: 0.0, computeStability: false
        )
        let (subTree, _) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: model, options: subOpts)
        let subWz = subTree.branches.first?.points.last?.extra.maxAbsWz ?? .infinity
        #expect(subWz < 1e-3 * hf, "Expected unbuckled state below critical stress, got maxAbsWz=\(subWz)")

        // Supercritical run: mu = 0 -> -0.15 (more than 2x |mu_c|)
        let supOpts = PhaseFieldLBFGSOptions(
            muMin: -0.15, muMax: 0.0, nLoadSteps: 14,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 15, maxLBFGSIters: 260, gradTol: 1e-6,
            noiseAmplitude: 0.0, computeStability: false
        )
        let (supTree, _) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: model, options: supOpts)
        let lastPt = supTree.branches.first?.points.last
        #expect(lastPt != nil)
        let maxWz = lastPt?.extra.maxAbsWz ?? 0.0
        #expect(maxWz > 0.08 * hf, "Expected supercritical Winkler buckling, got maxAbsWz=\(maxWz)")

        // Check dominant 1D/2D DFT mode along compressed X-axis matches q* within 1 discrete harmonic
        let snap = model.fieldSnapshot2D(zFree: lastPt!.w, mu: lastPt!.mu)
        let wzGrid = snap.wz ?? []
        let gnx = nx + 1
        var meanProfileX = [Double](repeating: 0.0, count: nx)
        for ix in 0..<nx {
            var s = 0.0
            for iy in 0..<ny { s += wzGrid[iy * gnx + ix] }
            meanProfileX[ix] = s / Double(ny)
        }
        var bestM = 1
        var bestPow = -1.0
        for m in 1...(nx / 2) {
            var re = 0.0, im = 0.0
            let angStep = 2.0 * Double.pi * Double(m) / Double(nx)
            for ix in 0..<nx {
                re += meanProfileX[ix] * cos(angStep * Double(ix))
                im -= meanProfileX[ix] * sin(angStep * Double(ix))
            }
            let pwr = re * re + im * im
            if pwr > bestPow {
                bestPow = pwr
                bestM = m
            }
        }
        let qMeasured = 2.0 * Double.pi * Double(bestM) / lx
        let dq = 2.0 * Double.pi / lx
        #expect(abs(qMeasured - qStar) <= 1.25 * dq, "Dominant wavenumber qMeasured=\(qMeasured) should be near qStar=\(qStar) (dq=\(dq))")
    }

    // MARK: - 4. Unilateral Contact Blistering Asymmetry

    @Test("Unilateral contact penalty suppresses downward penetration so max(w_z) > 3 * |min(w_z)|")
    func testUnilateralContactAsymmetry() {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)
        let qMesh = QuadMesh2D(nx: 24, ny: 10, lx: 2.0, ly: 1.0, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let film = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 2.0, ell: 0.08, kRes: 1e-6,
            lam2: .infinity, irreversible: false, loadingKind: .uniaxialStrain, notchKind: .none, mesh: qMesh
        )
        let oop = OutOfPlanePlateConfig2D(
            enabled: true, thicknessHf: 0.06, foundationKind: .unilateralContact,
            kPerp: 2.0, contactPenaltyRatio: 60.0, degradeBending: false, imperfectionAmp: 2e-3
        )
        let model = BucklingFracture2DModel(base: .singleLayer(film), outOfPlane: oop)
        let opts = PhaseFieldLBFGSOptions(
            muMin: -0.16, muMax: 0.0, nLoadSteps: 16,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 15, maxLBFGSIters: 300, gradTol: 1e-6,
            noiseAmplitude: 0.0, computeStability: false
        )
        let (tree, _) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: model, options: opts)
        let lastPt = tree.branches.first?.points.last
        #expect(lastPt != nil)
        let snap = model.fieldSnapshot2D(zFree: lastPt!.w, mu: lastPt!.mu)
        let wz = snap.wz ?? []
        let wPos = wz.max() ?? 0.0
        let wNeg = abs(wz.min() ?? 0.0)
        #expect(wPos > 0.05 * model.thicknessHf, "Expected clear upward blister, got max w_z=\(wPos)")
        #expect(wPos > 3.0 * wNeg, "Expected unilateral asymmetry max(w_z)=\(wPos) > 3*|min(w_z)|=\(3.0 * wNeg)")
    }

    // MARK: - 5. Tensile Crack-Induced Compressive Buckling (Pure Tension, Pure Shear & Cordill Bilayer)

    @Test("Pure tension & pure shear center-notched thin sheets and Cordill bilayer develop compressive zones and out-of-plane crack buckling")
    func testTensileCrackInducedBuckling() {
        // 5a. Stretched center-notched thin sheet under PURE TENSION (mu >= 0, uniaxialStrain, free Y edges)
        do {
            let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.30, planeKind: .planeStress, split: .miehe)
            let qMesh = QuadMesh2D(nx: 28, ny: 16, lx: 2.0, ly: 1.0, bcX: .dirichlet, bcY: .natural, pinRigidModes: false)
            let film = PhaseFieldFracture2DModel(
                material: mat, pfKind: .at1, gc: 0.015, ell: 0.06, kRes: 1e-6,
                lam2: .infinity, irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch, mesh: qMesh
            )
            let hf = 0.008
            let oop = OutOfPlanePlateConfig2D(
                enabled: true, thicknessHf: hf, foundationKind: .none, kPerp: 0.0,
                degradeBending: true, imperfectionAmp: 2e-3
            )
            let model = BucklingFracture2DModel(base: .singleLayer(film), outOfPlane: oop)
            let opts = PhaseFieldLBFGSOptions(
                muMin: 0.0, muMax: 0.25, nLoadSteps: 18,
                backend: PhaseFieldLBFGSBackend.isWolfeBackendAvailable ? .wolfeMTM : .nativeSwift,
                preconditioner: .adaptiveBlockSPD,
                historyM: 15, maxLBFGSIters: 300, gradTol: 1e-5,
                noiseAmplitude: 0.0, computeStability: false, recordInnerHistory: true, innerFrameStride: 3
            )
            let (tree, stats) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: model, options: opts)
            let pts = tree.branches.first?.points ?? []
            #expect(pts.count >= 10)
            #expect(!stats.innerRecords.isEmpty)
            #expect((stats.innerRecords.last?.funcEvals ?? 0) > 0)
            let lastPt = pts.last!
            let maxWzPeak = pts.map { $0.extra.maxAbsWz }.max() ?? 0.0
            let minSigPeak = pts.map {
                model.fieldSnapshot2D(zFree: $0.w, mu: $0.mu).minPrincipalStress?.min() ?? 0.0
            }.min() ?? 0.0
            let snap = model.fieldSnapshot2D(zFree: lastPt.w, mu: lastPt.mu)
            let minSigFinal = snap.minPrincipalStress?.min() ?? 0.0
            let maxAlpha = lastPt.extra.maxDamage
            print(String(format: "[5a Stretched Crack Buckle] sigC=%.5f minSigPeak=%.5f minSigFinal=%.5f maxWzPeak=%.5f (%.2f*hf) maxAlpha=%.3f",
                         model.criticalBucklingStress, minSigPeak, minSigFinal, maxWzPeak, maxWzPeak / hf, maxAlpha))

            #expect(minSigPeak < -1e-3, "Expected pre-relaxation tensile-crack compressive pocket sigma_min < -1e-3, got \(minSigPeak)")
            #expect(minSigFinal < 0.0, "Expected compressive residual stress sigma_min < 0 after FvK relaxation, got \(minSigFinal)")
            #expect(maxWzPeak > 0.02 * hf, "Expected tensile crack-induced out-of-plane buckling max|w_z| > 0.02*h_f, got \(maxWzPeak)")
            #expect(maxAlpha > 0.5, "Expected tensile crack propagation near center notch, got maxAlpha=\(maxAlpha)")
        }

        // 5b. Pure-shear center-notched sheet under positive mu (principal compression along diagonal)
        do {
            let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.28, planeKind: .planeStress, split: .miehe)
            let qMesh = QuadMesh2D(nx: 18, ny: 18, lx: 1.0, ly: 1.0, bcX: .dirichlet, bcY: .dirichlet, pinRigidModes: false)
            let film = PhaseFieldFracture2DModel(
                material: mat, pfKind: .at2, gc: 0.02, ell: 0.06, kRes: 1e-6,
                lam2: .infinity, irreversible: true, loadingKind: .pureShear, notchKind: .centerNotch, mesh: qMesh
            )
            let hf = 0.025
            let oop = OutOfPlanePlateConfig2D(
                enabled: true, thicknessHf: hf, foundationKind: .bilateralWinkler, kPerp: 0.2,
                degradeBending: true, imperfectionAmp: 2e-3
            )
            let model = BucklingFracture2DModel(base: .singleLayer(film), outOfPlane: oop)
            let opts = PhaseFieldLBFGSOptions(
                muMin: 0.0, muMax: 0.22, nLoadSteps: 14,
                backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
                historyM: 15, maxLBFGSIters: 280, gradTol: 1e-5,
                noiseAmplitude: 0.0, computeStability: false
            )
            let (tree, _) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: model, options: opts)
            let pts = tree.branches.first?.points ?? []
            #expect(!pts.isEmpty)
            let lastPt = pts.last!
            let maxWzPeak = pts.map { $0.extra.maxAbsWz }.max() ?? 0.0
            let snap = model.fieldSnapshot2D(zFree: lastPt.w, mu: lastPt.mu)
            let minSig = snap.minPrincipalStress?.min() ?? 0.0

            #expect(minSig < -1e-3, "Expected pure-shear compressive zone sigma_min < 0, got \(minSig)")
            #expect(maxWzPeak > 0.01 * hf, "Expected pure-shear out-of-plane buckling, got \(maxWzPeak)")
        }

        // 5c. 8-DOF Cordill bilayer channel cracking + J2 high-Poisson substrate under tension
        do {
            let filmMat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)
            let subMat = J2SubstrateMaterial2D(
                law: .elastoplasticJ2, youngE: 0.35, poissonNu: 0.42,
                planeKind: .planeStress, yieldStress: 0.04, hardeningH: 0.005, thicknessRatio: 6.0
            )
            let bi = BilayerFracture2DModel(
                material: filmMat, pfKind: .at2, gc: 0.02, ell: 0.06, kRes: 1e-6,
                lam2: 0.35, interfacePlasticity: .linearElastic,
                substrate: subMat, irreversible: true, irreversibilityMode: .crackSetThreshold,
                loadingKind: .uniaxialStrain, notchKind: .edgeNotch,
                nx: 20, ny: 12, lx: 1.5, ly: 0.8, bcX: .periodic, bcY: .natural
            )
            let hf = 0.018
            let oop = OutOfPlanePlateConfig2D(
                enabled: true, thicknessHf: hf, foundationKind: .unilateralCohesiveDelam,
                kPerp: 0.35, cohesiveGamma: 0.0015, contactPenaltyRatio: 50.0,
                degradeBending: true, imperfectionAmp: 2e-3
            )
            let model = BucklingFracture2DModel(base: .bilayer(bi), outOfPlane: oop)
            let opts = PhaseFieldLBFGSOptions(
                muMin: 0.0, muMax: 0.32, nLoadSteps: 16,
                backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
                historyM: 15, maxLBFGSIters: 280, gradTol: 1e-5,
                noiseAmplitude: 0.0, computeStability: false
            )
            let (tree, _) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: model, options: opts)
            let pts = tree.branches.first?.points ?? []
            #expect(pts.count >= 8)
            let lastPt = pts.last!
            let maxWzPeak = pts.map { $0.extra.maxAbsWz }.max() ?? 0.0
            let snap = model.fieldSnapshot2D(zFree: lastPt.w, mu: lastPt.mu)
            let minSig = snap.minPrincipalStress?.min() ?? 0.0
            print(String(format: "[5c Cordill Bilayer] sigC=%.5f minSig=%.5f maxWzPeak=%.5f (%.2f*hf) maxAlpha=%.3f",
                         model.criticalBucklingStress, minSig, maxWzPeak, maxWzPeak / hf, lastPt.extra.maxDamage))

            #expect(lastPt.energy.isFinite && lastPt.extra.filmStress.isFinite)
            #expect(lastPt.extra.maxDamage > 0.4)
            #expect(minSig < -1e-4, "Expected compressive pocket in Cordill bilayer channel crack, got \(minSig)")
            #expect(maxWzPeak > 0.01 * hf, "Expected Cordill blister buckling max|w_z| > 0.01*h_f, got \(maxWzPeak)")
        }
    }

    // MARK: - 6. Codable & Legacy JSON Backwards-Compatibility

    @Test("OutOfPlanePlateConfig2D, StateExtra, and FieldSnapshot2D round-trip cleanly and preserve legacy JSON defaults")
    func testOutOfPlaneCodableAndLegacyJSON() throws {
        let cfg = OutOfPlanePlateConfig2D(
            enabled: true, thicknessHf: 0.04, foundationKind: .unilateralCohesiveDelam,
            kPerp: 3.2, cohesiveGamma: 0.02, contactPenaltyRatio: 45.0,
            degradeBending: true, imperfectionAmp: 1.5e-3
        )
        let encCfg = try JSONEncoder().encode(cfg)
        let decCfg = try JSONDecoder().decode(OutOfPlanePlateConfig2D.self, from: encCfg)
        #expect(decCfg == cfg)

        // Legacy JSON missing new StateExtra keys must decode cleanly with 0.0 defaults
        let legacyExtraJSON = """
        {"eHom":0.1,"dE":0.02,"maxField":0.5,"minField":0.0,"phiL1":0.1,"normL2":0.2,"fieldLeft":0,"fieldRight":0,"fieldMid":0.5,"lam":1,"p":0.1,"deviceForceP":0.3,"betaS":0,"nuS":0,"transverseNormL2":0,"maxDamage":0.5,"crackLength":0.2,"elasticEnergy":0.08,"fractureEnergy":0.04,"filmStress":0.3}
        """.data(using: .utf8)!
        let legExtra = try JSONDecoder().decode(StateExtra.self, from: legacyExtraJSON)
        #expect(legExtra.maxAbsWz == 0.0)
        #expect(legExtra.bendingEnergy == 0.0)

        let curExtra = StateExtra(
            eHom: 0.1, dE: 0.02, maxField: 0.9, minField: 0.0, phiL1: 0.2, normL2: 0.3,
            fieldLeft: 0, fieldRight: 0, fieldMid: 0.9, lam: 1, p: 0.2, deviceForceP: 0.4,
            betaS: 0, nuS: 0, transverseNormL2: 0, maxDamage: 0.9, crackLength: 0.5,
            elasticEnergy: 0.08, fractureEnergy: 0.04, filmStress: 0.4,
            maxAbsWz: 0.025, bendingEnergy: 0.0012
        )
        let rtExtra = try JSONDecoder().decode(StateExtra.self, from: try JSONEncoder().encode(curExtra))
        #expect(abs(rtExtra.maxAbsWz - 0.025) < 1e-15)
        #expect(abs(rtExtra.bendingEnergy - 0.0012) < 1e-15)

        let snap = FieldSnapshot2D(
            nx: 2, ny: 2, subdivisions: 1, lx: 1.0, ly: 1.0,
            xs: [0, 0.5, 1], ys: [0, 0.5, 1],
            w: [Double](repeating: 0, count: 9), u: [Double](repeating: 0, count: 9),
            gx: [Double](repeating: 0, count: 9), gy: [Double](repeating: 0, count: 9),
            gradNorm: [Double](repeating: 0, count: 9), minEllipticity: [Double](repeating: 1, count: 9),
            alpha: [Double](repeating: 0.2, count: 9),
            wz: [Double](repeating: 0.01, count: 9),
            minPrincipalStress: [Double](repeating: -0.05, count: 9),
            maxAbsWz: 0.01
        )
        #expect(snap.wz?.count == 9)
        #expect(snap.minPrincipalStress?.count == 9)
        #expect(abs(snap.maxAbsWz - 0.01) < 1e-15)

        let bp = BranchPoint(
            mu: 0.15, w: [0.01, -0.02, 0.03], energy: 0.12, force: 0.4, ampS: 0.3,
            kappaRaw: .nan, kappaH1: .nan, nNeg: -1, tMu: 1.0, isFold: false, extra: curExtra
        )
        let tree = BifurcationTree(branches: [Branch(label: "6-DOF FvK", depth: 1, modeN: 1, sign: 1, muStart: 0.0, points: [bp])])
        let archived = try VarContArchiveCodec.encode(tree, compress: true)
        let decodedTree = try VarContArchiveCodec.decode(BifurcationTree.self, from: archived)
        let rtExtraFromTree = decodedTree.branches.first?.points.first?.extra
        #expect(abs((rtExtraFromTree?.maxAbsWz ?? 0.0) - 0.025) < 1e-15)
        #expect(abs((rtExtraFromTree?.bendingEnergy ?? 0.0) - 0.0012) < 1e-15)
    }

    // MARK: - 7. Periodic Pure-Positive Vertical Pull: Horizontal Crack First -> Buckling Second

    @Test("Periodic T^2 with uniaxial vertical stress (E11=-nu, E22=1) saturates horizontal cracks first, then buckles out-of-plane")
    func testPeriodicHorizontalCrackThenBucklingPreset() {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)
        let qMesh = QuadMesh2D(nx: 28, ny: 22, lx: 2.2, ly: 1.8, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let film = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.012, ell: 0.05, kRes: 1e-6,
            lam2: 0.40, irreversible: true,
            loadingKind: .custom, customE0: (-0.25, 1.0, 0.0),
            notchKind: .centerNotch, mesh: qMesh
        )
        let hf = 0.06
        let oop = OutOfPlanePlateConfig2D(
            enabled: true, thicknessHf: hf, foundationKind: .bilateralWinkler, kPerp: 3.0,
            degradeBending: false, imperfectionAmp: 2e-3
        )
        let model = BucklingFracture2DModel(base: .singleLayer(film), outOfPlane: oop)
        let opts = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.45, nLoadSteps: 30,
            backend: PhaseFieldLBFGSBackend.isWolfeBackendAvailable ? .wolfeMTM : .nativeSwift,
            preconditioner: .adaptiveBlockSPD,
            historyM: 15, maxLBFGSIters: 300, gradTol: 1e-5,
            noiseAmplitude: 0.0, computeStability: false
        )
        let (tree, _) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: model, options: opts)
        let pts = tree.branches.first?.points ?? []
        #expect(pts.count >= 20)

        let baseCrack = pts.first!.extra.crackLength
        let crackGrowPt = pts.first { $0.extra.crackLength > baseCrack * 1.15 }
        let buckleOnsetPt = pts.first { $0.extra.maxAbsWz > 0.05 * hf }
        let lastPt = pts.last!
        let snap = model.fieldSnapshot2D(zFree: lastPt.w, mu: lastPt.mu)
        let minSig = snap.minPrincipalStress?.min() ?? 0.0

        print(String(format: "[Periodic Horiz Crack->Buckle] mu_crack=%.3f mu_buckle=%.3f finalCrack=%.3f (init=%.3f) finalMaxWz=%.4f (%.2f*hf) minSig=%.4f",
                     crackGrowPt?.mu ?? -1, buckleOnsetPt?.mu ?? -1, lastPt.extra.crackLength, baseCrack,
                     lastPt.extra.maxAbsWz, lastPt.extra.maxAbsWz / hf, minSig))

        #expect(crackGrowPt != nil, "Expected horizontal crack to grow")
        #expect(buckleOnsetPt != nil, "Expected continued pulling past crack saturation to activate out-of-plane buckling > 0.05*h_f")
        #expect((crackGrowPt?.mu ?? .infinity) < (buckleOnsetPt?.mu ?? -.infinity),
                "Expected horizontal crack onset (mu=\(crackGrowPt?.mu ?? -1)) strictly before buckling onset (mu=\(buckleOnsetPt?.mu ?? -1))")
        #expect(minSig < -1e-2, "Expected compressive strip stress sigma_min < -1e-2, got \(minSig)")
        #expect(lastPt.extra.maxAbsWz > 0.10 * hf, "Expected clear post-saturation strip buckling, got \(lastPt.extra.maxAbsWz)")
    }

    // MARK: - 8. Zero-Imperfection 6-DOF vs 3-DOF Planar Parity (Area-Weighted AL Check)

    @Test("Zero-imperfection 6-DOF model matches 3-DOF planar PhaseFieldFracture2DModel on jittered AT1 periodic mesh")
    func testZeroImperfectionMatchesPlanar3DOFOnJitteredAT1() {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)
        let qMesh = QuadMesh2D(
            nx: 24, ny: 24, lx: 2.0, ly: 2.0,
            bcX: .periodic, bcY: .periodic, pinRigidModes: false,
            meshJitter: 0.15, meshJitterSeed: 42
        )
        let film = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.012, ell: 0.05, kRes: 1e-6,
            lam2: 0.4, irreversible: true,
            loadingKind: .uniaxialStrain, notchKind: .centerNotch, mesh: qMesh
        )
        let oop = OutOfPlanePlateConfig2D(
            enabled: true, thicknessHf: 0.028, foundationKind: .bilateralWinkler,
            kPerp: 0.35, degradeBending: false, imperfectionAmp: 0.0
        )
        let buck = BucklingFracture2DModel(base: .singleLayer(film), outOfPlane: oop)
        let opts = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.25, nLoadSteps: 12,
            backend: PhaseFieldLBFGSBackend.isWolfeBackendAvailable ? .wolfeMTM : .nativeSwift,
            preconditioner: .adaptiveBlockSPD,
            historyM: 15, maxLBFGSIters: 600, gradTol: 1e-6,
            noiseAmplitude: 0.0, computeStability: false
        )

        let (t3, st3) = PhaseFieldLBFGSSolver.runQuasiStatic(model: film, options: opts)
        let (t6, st6) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: buck, options: opts)

        let pts3 = t3.branches.first?.points ?? []
        let pts6 = t6.branches.first?.points ?? []
        #expect(pts3.count == 13 && pts6.count == 13)
        for p in pts6 {
            #expect(p.extra.maxAbsWz == 0.0, "Expected strictly flat w_z = 0 when imperfectionAmp == 0, got \(p.extra.maxAbsWz)")
        }

        let end3 = pts3.last!
        let end6 = pts6.last!
        let relE = abs(end6.energy - end3.energy) / max(1e-8, abs(end3.energy))
        let relF = abs(end6.force - end3.force) / max(1e-8, abs(end3.force))
        let relD = abs(end6.extra.maxDamage - end3.extra.maxDamage)
        let relC = abs(end6.extra.crackLength - end3.extra.crackLength) / max(1e-6, end3.extra.crackLength)
        print(String(format: "[3DOF vs 6DOF Parity] iters3=%d iters6=%d relE=%.2e relF=%.2e dAlpha=%.2e relCrack=%.2e",
                     st3.totalLBFGSIters, st6.totalLBFGSIters, relE, relF, relD, relC))

        #expect(relE < 1e-4, "Energy diverged between 3-DOF and flat 6-DOF: relE=\(relE)")
        #expect(relF < 1e-4, "Force diverged between 3-DOF and flat 6-DOF: relF=\(relF)")
        #expect(relD < 1e-4, "Max damage diverged between 3-DOF and flat 6-DOF: dAlpha=\(relD)")
        #expect(relC < 1e-4, "Crack length diverged between 3-DOF and flat 6-DOF: relCrack=\(relC)")
        #expect(st6.totalLBFGSIters <= max(100, 3 * st3.totalLBFGSIters),
                "6-DOF L-BFGS stalled relative to 3-DOF: iters6=\(st6.totalLBFGSIters) vs iters3=\(st3.totalLBFGSIters)")
    }

    // MARK: - 9. Degrade Bending Hinge Consistency (No Crack-Band Zigzags Under Miehe Split)

    @Test("Degrade bending g(alpha) with Miehe split suppresses spurious sub-grid crack-band zigzags under subcritical compression")
    func testDegradeBendingNoCrackBandZigzagsUnderSubcriticalCompression() {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)
        let qMesh = QuadMesh2D(
            nx: 24, ny: 24, lx: 2.0, ly: 2.0,
            bcX: .periodic, bcY: .periodic, pinRigidModes: false
        )
        // High lambda_2 = 0.4 with center notch produces vertical crack + parallel compression < |sigma_c|
        let film = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.012, ell: 0.06, kRes: 1e-6,
            lam2: 0.4, irreversible: true,
            loadingKind: .uniaxialStress, notchKind: .centerNotch, mesh: qMesh
        )
        let hf = 0.04
        let oop = OutOfPlanePlateConfig2D(
            enabled: true, thicknessHf: hf, foundationKind: .bilateralWinkler,
            kPerp: 14.0, degradeBending: true, imperfectionAmp: 2e-2
        )
        let model = BucklingFracture2DModel(base: .singleLayer(film), outOfPlane: oop)
        let opts = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.30, nLoadSteps: 8,
            backend: PhaseFieldLBFGSBackend.isWolfeBackendAvailable ? .wolfeMTM : .nativeSwift,
            preconditioner: .adaptiveBlockSPD,
            historyM: 15, maxLBFGSIters: 300, gradTol: 1e-6,
            noiseAmplitude: 0.0, computeStability: false
        )
        let (tree, _) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: model, options: opts)
        let lastPt = tree.branches.first?.points.last
        #expect(lastPt != nil)
        let pt = lastPt!
        #expect(pt.extra.maxDamage > 0.9, "Expected damaged crack band with alpha ~ 1, got \(pt.extra.maxDamage)")
        // Without scaling FvK by g_bend(alpha), the crack band zigzags to O(h_f); with the fix, w_z stays damped << 0.02*h_f
        #expect(pt.extra.maxAbsWz < 5e-3 * hf,
                "Expected no crack-band zigzags under subcritical compression with degradeBending=true, got maxAbsWz=\(pt.extra.maxAbsWz) (hf=\(hf))")
    }

    // MARK: - 10. Cubic Plane-Stress Bending/Shear Moduli & Small Compressive Sweep

    @Test("Cubic planeStrain matches planeStress bending modulus at f=0, shear is invariant, and small compressive sweep stays <= 0")
    func testCubicPlaneStressBendingShearAndSmallCompressiveSweep() {
        let qMesh = QuadMesh2D(nx: 12, ny: 8, lx: 1.2, ly: 0.8, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let oop = OutOfPlanePlateConfig2D(enabled: true, thicknessHf: 0.05, foundationKind: .bilateralWinkler, kPerp: 1.5, imperfectionAmp: 1e-4)

        // Check planeStrain vs planeStress bending parity at f = 0 (exact isotropy)
        let cu = CubicCrystalPreset.copper.singleCrystalConstantsGPa!
        let matPS0 = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.3, planeKind: .planeStress, split: .cubic, cubicTextureF: 0.0, cubicAngleDeg: 0.0, cubicSingleCrystal: cu, normalizeCubicByYoungE: true)
        let matPE0 = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.3, planeKind: .planeStrain, split: .cubic, cubicTextureF: 0.0, cubicAngleDeg: 0.0, cubicSingleCrystal: cu, normalizeCubicByYoungE: true)
        let buckPS0 = BucklingFracture2DModel(base: .singleLayer(PhaseFieldFracture2DModel(material: matPS0, mesh: qMesh)), outOfPlane: oop)
        let buckPE0 = BucklingFracture2DModel(base: .singleLayer(PhaseFieldFracture2DModel(material: matPE0, mesh: qMesh)), outOfPlane: oop)
        #expect(abs(buckPE0.bendingModulusD - buckPS0.bendingModulusD) < 1e-12)

        // Check planeStrain == planeStress cubic bending modulus for textured single crystal, and invariant effectiveShearModulus == (5/6)*cubicC44 across phi
        let matPS1_0 = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.3, planeKind: .planeStress, split: .cubic, cubicTextureF: 1.0, cubicAngleDeg: 0.0, cubicSingleCrystal: cu, normalizeCubicByYoungE: true)
        let matPE1_0 = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.3, planeKind: .planeStrain, split: .cubic, cubicTextureF: 1.0, cubicAngleDeg: 0.0, cubicSingleCrystal: cu, normalizeCubicByYoungE: true)
        let matPE1_45 = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.3, planeKind: .planeStrain, split: .cubic, cubicTextureF: 1.0, cubicAngleDeg: 45.0, cubicSingleCrystal: cu, normalizeCubicByYoungE: true)
        let buckPS1_0 = BucklingFracture2DModel(base: .singleLayer(PhaseFieldFracture2DModel(material: matPS1_0, mesh: qMesh)), outOfPlane: oop)
        let buckPE1_0 = BucklingFracture2DModel(base: .singleLayer(PhaseFieldFracture2DModel(material: matPE1_0, mesh: qMesh)), outOfPlane: oop)
        let buckPE1_45 = BucklingFracture2DModel(base: .singleLayer(PhaseFieldFracture2DModel(material: matPE1_45, mesh: qMesh)), outOfPlane: oop)
        #expect(abs(buckPE1_0.bendingModulusD - buckPS1_0.bendingModulusD) < 1e-12)
        #expect(abs(buckPE1_0.effectiveShearModulus - (5.0 / 6.0) * matPE1_0.cubicC44) < 1e-12)
        #expect(abs(buckPE1_45.effectiveShearModulus - (5.0 / 6.0) * matPE1_45.cubicC44) < 1e-12)
        #expect(abs(buckPE1_0.effectiveShearModulus - buckPE1_45.effectiveShearModulus) < 1e-12)

        // Small compressive sweep [-5e-5, 0] must stay strictly compressive (no sign inversion)
        let smallOpts = PhaseFieldLBFGSOptions(
            muMin: -5e-5, muMax: 0.0, nLoadSteps: 4,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 10, maxLBFGSIters: 50, gradTol: 1e-6, computeStability: false
        )
        let (smallTree, _) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: buckPS1_0, options: smallOpts)
        let pts = smallTree.branches.first?.points ?? []
        #expect(pts.count == 5)
        #expect(abs(pts.first!.mu) < 1e-12)
        #expect(pts.last!.mu <= -5e-5 + 1e-12)
        for p in pts { #expect(p.mu <= 1e-12) }
    }

    // MARK: - 11. Compressive Cohesive Delam + Wolfe Trace Integrity & Elastoplastic Bilayer Interface Slip

    @Test("Compressive cohesive delamination under Wolfe MTM preserves trace integrity and 8-DOF bilayer commits plastic interface slip")
    func testCohesiveDelamWolfeTraceIntegrityAndBilayerPlasticSlip() {
        // 11a. Compressive unilateralCohesiveDelam + degradeBending: true + .wolfeMTM + inner trace
        do {
            let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)
            let qMesh = QuadMesh2D(nx: 18, ny: 10, lx: 1.8, ly: 1.0, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
            let film = PhaseFieldFracture2DModel(
                material: mat, pfKind: .at2, gc: 2.0, ell: 0.08, kRes: 1e-6,
                lam2: .infinity, irreversible: false, loadingKind: .uniaxialStrain, notchKind: .none, mesh: qMesh
            )
            let oop = OutOfPlanePlateConfig2D(
                enabled: true, thicknessHf: 0.055, foundationKind: .unilateralCohesiveDelam,
                kPerp: 2.0, cohesiveGamma: 0.015, contactPenaltyRatio: 50.0,
                degradeBending: true, imperfectionAmp: 2e-3
            )
            let model = BucklingFracture2DModel(base: .singleLayer(film), outOfPlane: oop)
            let opts = PhaseFieldLBFGSOptions(
                muMin: -0.14, muMax: 0.0, nLoadSteps: 10,
                backend: PhaseFieldLBFGSBackend.isWolfeBackendAvailable ? .wolfeMTM : .nativeSwift,
                preconditioner: .adaptiveBlockSPD,
                historyM: 15, maxLBFGSIters: 240, gradTol: 1e-5,
                noiseAmplitude: 0.0, computeStability: false, recordInnerHistory: true, innerFrameStride: 4
            )
            let (tree, stats) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: model, options: opts)
            let lastPt = tree.branches.first?.points.last
            #expect(lastPt != nil && lastPt!.energy.isFinite)
            let snap = model.fieldSnapshot2D(zFree: lastPt!.w, mu: lastPt!.mu)
            let wz = snap.wz ?? []
            let wPos = wz.max() ?? 0.0
            let wNeg = abs(wz.min() ?? 0.0)
            #expect(wPos > 0.05 * model.thicknessHf, "Expected upward cohesive delam blister, got max=\(wPos)")
            #expect(wPos > 2.0 * wNeg, "Expected upward blister asymmetry, got pos=\(wPos) neg=\(wNeg)")

            // Verify trace integrity: no duplicate (loadStep, outerPass, innerIter) pairs (outside forced summary when matching), monotonic funcEvals
            var seenKeys = Set<String>()
            var prevFEvals = -1
            for rec in stats.innerRecords {
                #expect(rec.energy.isFinite && rec.alEnergy.isFinite && rec.gradNorm.isFinite)
                #expect(rec.funcEvals >= prevFEvals)
                prevFEvals = rec.funcEvals
                if rec.innerIter == 0 {
                    let key = "\(rec.loadStep)_\(rec.outerPass)_\(rec.innerIter)"
                    #expect(!seenKeys.contains(key), "Duplicate innerIter=0 trace record for \(key)")
                    seenKeys.insert(key)
                }
            }
            #expect(stats.totalFunctionEvals >= (stats.innerRecords.last?.funcEvals ?? 0))
        }

        // 11b. 8-DOF bilayer with elastoplastic interface commits nonzero substrateSlip while buckling
        do {
            let filmMat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)
            let subMat = J2SubstrateMaterial2D(
                law: .elastoplasticJ2, youngE: 0.4, poissonNu: 0.40,
                planeKind: .planeStress, yieldStress: 0.03, hardeningH: 0.005, thicknessRatio: 4.0
            )
            let bi = BilayerFracture2DModel(
                material: filmMat, pfKind: .at2, gc: 0.025, ell: 0.06, kRes: 1e-6,
                lam2: 0.4, interfacePlasticity: .elastoplastic,
                interfaceYieldStress: 0.05, interfaceHardeningH: 0.002,
                substrate: subMat, irreversible: true, irreversibilityMode: .crackSetThreshold,
                loadingKind: .uniaxialStrain, notchKind: .edgeNotch,
                nx: 16, ny: 10, lx: 1.4, ly: 0.8, bcX: .periodic, bcY: .natural
            )
            let oop = OutOfPlanePlateConfig2D(
                enabled: true, thicknessHf: 0.016, foundationKind: .unilateralCohesiveDelam,
                kPerp: 0.35, cohesiveGamma: 0.0015, contactPenaltyRatio: 50.0,
                degradeBending: true, imperfectionAmp: 2e-3
            )
            let model = BucklingFracture2DModel(base: .bilayer(bi), outOfPlane: oop)
            let opts = PhaseFieldLBFGSOptions(
                muMin: 0.0, muMax: 0.32, nLoadSteps: 12,
                backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
                historyM: 12, maxLBFGSIters: 220, gradTol: 1e-5,
                noiseAmplitude: 0.0, computeStability: false
            )
            let (tree, _) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: model, options: opts)
            let lastPt = tree.branches.first?.points.last
            #expect(lastPt != nil && lastPt!.energy.isFinite)
            let maxSlip = lastPt?.substrateSlip?.max() ?? 0.0
            let snapBi = model.fieldSnapshot2D(zFree: lastPt!.w, mu: lastPt!.mu)
            let minSigBi = snapBi.minPrincipalStress?.min() ?? 0.0
            print(String(format: "[11b Bilayer EP-Int] sigC=%.5f minSig=%.5f maxSlip=%.5f maxWz=%.5f (%.2f*hf)",
                         model.criticalBucklingStress, minSigBi, maxSlip, lastPt?.extra.maxAbsWz ?? 0.0, (lastPt?.extra.maxAbsWz ?? 0.0) / model.thicknessHf))
            #expect(maxSlip > 1e-5, "Expected nonzero committed plastic interface slip in 8-DOF bilayer, got \(maxSlip)")
            #expect((lastPt?.extra.maxAbsWz ?? 0.0) > 0.01 * model.thicknessHf,
                    "Expected nonzero buckling in elastoplastic-interface bilayer, got \(lastPt?.extra.maxAbsWz ?? 0.0)")
        }
    }

    @Test("Milestone 4B Metal GPU 6-DOF & 8-DOF eval parity across OOP laws, splits, polycrystals, cohesive expm1/exp & nS=0")
    func testMilestone4BMetalGPU6DOFAnd8DOFParity() throws {
        #expect(MetalComputeSupport.isAvailable)
        guard MetalComputeSupport.isAvailable else { return }

        func assertBucklingParity(
            _ label: String,
            cpu: BucklingFracture2DModel.GradientEval,
            gpu: BucklingFracture2DModel.GradientEval,
            tol: Double = 1e-11
        ) {
            #expect(cpu.valid && gpu.valid, "\(label): invalid eval")
            let relE = abs(gpu.energy - cpu.energy) / max(1.0, abs(cpu.energy))
            let relF = abs(gpu.force - cpu.force) / max(1.0, abs(cpu.force))
            let relFS = abs(gpu.filmStress - cpu.filmStress) / max(1.0, abs(cpu.filmStress))
            let relW = abs(gpu.maxAbsWz - cpu.maxAbsWz) / max(1.0, cpu.maxAbsWz)
            var gDiff = 0.0, gRef = 1.0
            for i in 0..<cpu.gradient.count {
                gDiff = max(gDiff, abs(gpu.gradient[i] - cpu.gradient[i]))
                gRef = max(gRef, abs(cpu.gradient[i]))
            }
            let relG = gDiff / gRef
            #expect(relE < tol, "\(label): relE=\(relE)")
            #expect(relF < tol, "\(label): relF=\(relF)")
            #expect(relFS < tol, "\(label): relFS=\(relFS)")
            #expect(relW < 1e-14, "\(label): relMaxAbsWz=\(relW)")
            #expect(relG < tol, "\(label): relG=\(relG)")
        }

        // 1. 6-DOF matrix: all 4 OOP foundation laws, splits, polycrystal, degradeBending, AT1/AT2, periodic/dirichlet, EP Winkler, cohesive branches
        let meshPer = QuadMesh2D(nx: 18, ny: 12, lx: 1.8, ly: 1.2, bcX: .periodic, bcY: .periodic)
        let meshDir = QuadMesh2D(nx: 16, ny: 10, lx: 1.6, ly: 1.0, bcX: .dirichlet, bcY: .natural)
        let oopLaws: [OutOfPlaneFoundationKind2D] = [.none, .bilateralWinkler, .unilateralContact, .unilateralCohesiveDelam]
        let splits: [ElasticEnergySplit] = [.isotropic, .amor, .miehe, .cubic]

        for (idx, law) in oopLaws.enumerated() {
            let split = splits[idx]
            let isPoly = (split == .cubic)
            let poly = isPoly ? PolycrystalConfig2D(enabled: true, orientationMode: .random3D, grainCount: 5, gbToughnessRatio: 0.7, seed: 29) : nil
            let subLaw: SubstratePlasticityKind = (idx % 2 == 0) ? .linearElastic : .elastoplastic
            let pf = PhaseFieldFracture2DModel(
                material: ElasticMaterial2D(youngE: 1.15, poissonNu: 0.27, planeKind: .planeStress, split: split, cubicTextureF: isPoly ? 0.85 : 0.0, cubicAngleDeg: 19.0),
                pfKind: (idx % 2 == 0) ? .at1 : .at2,
                gc: 0.25, ell: 0.08, kRes: 1e-6, lam2: (idx == 0) ? .infinity : 0.45,
                substratePlasticity: subLaw, substrateYieldStress: 0.04, substrateHardeningH: 0.015,
                irreversible: true, loadingKind: .uniaxialStrain,
                gcDisorderSigma: 0.12, gcCorrelationLength: 0.25, gcDisorderSeed: 51,
                polycrystal: poly,
                mesh: (idx % 2 == 0) ? meshPer : meshDir
            )
            let oop = OutOfPlanePlateConfig2D(
                enabled: true, thicknessHf: 0.05, foundationKind: law,
                kPerp: 1.8, cohesiveGamma: 0.008, contactPenaltyRatio: 40.0,
                degradeBending: (idx != 1), imperfectionAmp: 1e-3
            )
            let m6 = BucklingFracture2DModel(base: .singleLayer(pf), outOfPlane: oop)
            var z = [Double](repeating: 0.0, count: m6.nFreeDOFs)
            for i in 0..<m6.nPlanarDOFs { z[i] = 0.02 * sin(Double(i + 1) * 0.21) }
            for nd in 0..<pf.mesh.nNodes {
                z[pf.mesh.alphaNodeToCoupled[nd]] = 0.08 + 0.65 * (0.5 + 0.5 * cos(Double(nd) * 0.17))
                let dw = m6.plateMesh.wDOF[nd]
                if dw >= 0 {
                    // Span negative contact, tiny expm1, moderate exp, and u > 13 cohesive saturation
                    let pattern = (nd % 5 == 0) ? -0.04 : ((nd % 5 == 1) ? 1e-4 : ((nd % 5 == 2) ? 0.09 : 1.2))
                    z[m6.nPlanarDOFs + dw] = pattern * (0.6 + 0.4 * sin(Double(nd) * 0.27))
                }
                let dtx = m6.plateMesh.txDOF[nd]
                let dty = m6.plateMesh.tyDOF[nd]
                if dtx >= 0 { z[m6.nPlanarDOFs + dtx] = 0.15 * cos(Double(nd + 1) * 0.13) }
                if dty >= 0 { z[m6.nPlanarDOFs + dty] = -0.12 * sin(Double(nd + 2) * 0.19) }
            }
            var iHist: SubstratePlasticHistory? = nil
            if m6.usesPlasticSubstrateHistory {
                let h0 = pf.makeZeroSubstrateHistory()
                iHist = pf.commitSubstrateHistory(zFree: Array(z[0..<m6.nFilmDOFs]), mu: 0.35, previous: h0)
            }

            let cpu = m6.evalEnergyAndGradient(zFree: z, mu: 0.52, intSlipHistory: iHist, computeDiagnostics: false, useGPU: false)
            let gpu = m6.evalEnergyAndGradient(zFree: z, mu: 0.52, intSlipHistory: iHist, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
            assertBucklingParity("6-DOF \(law.rawValue) / \(split.rawValue)", cpu: cpu, gpu: gpu)
        }

        // 2. 6-DOF Custom geometry with hasDeltaU0 == 1 + Huber interface + unilateralCohesiveDelam
        var sentCfg = MacroscopicGeometryConfig2D.preset(.sent, lx: 1.2, enabled: true)
        sentCfg.filmBCMode = .custom
        sentCfg.filmBCRules = sentCfg.bcRules
        for i in sentCfg.filmBCRules.indices where sentCfg.filmBCRules[i].kind != .fixed {
            sentCfg.filmBCRules[i].u1Value *= 0.5
            sentCfg.filmBCRules[i].u2Value += 0.1
        }
        let built6 = MacroscopicQuadMesher2D.buildSingleLayer(config: sentCfg, nx: 16, ny: 10, lx: 1.2, ly: 0.8, hasSubstrate: true)
        let pfBuilt = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.3, ell: 0.08, kRes: 1e-6, lam2: 0.45,
            substratePlasticity: .huberNonlinear, substrateYieldStress: 0.05, substrateHardeningH: 0.01,
            irreversible: true, loadingKind: .uniaxialStrain, mesh: built6.mesh
        )
        let m6Custom = BucklingFracture2DModel(
            base: .singleLayer(pfBuilt),
            outOfPlane: OutOfPlanePlateConfig2D(enabled: true, thicknessHf: 0.04, foundationKind: .unilateralCohesiveDelam, kPerp: 1.2, cohesiveGamma: 0.01, degradeBending: true)
        )
        var zC6 = [Double](repeating: 0.0, count: m6Custom.nFreeDOFs)
        for i in 0..<zC6.count { zC6[i] = 0.025 * sin(Double(i + 1) * 0.19) }
        for nd in 0..<built6.mesh.nNodes { zC6[built6.mesh.alphaNodeToCoupled[nd]] = 0.25 }
        assertBucklingParity(
            "6-DOF custom SENT + hasDeltaU0 + Huber + cohesive",
            cpu: m6Custom.evalEnergyAndGradient(zFree: zC6, mu: 0.45, computeDiagnostics: false, useGPU: false),
            gpu: m6Custom.evalEnergyAndGradient(zFree: zC6, mu: 0.45, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
        )

        // 3. 8-DOF Matched-conformal bilayer matrix: J2 PlaneStress/PlaneStrain + EP Interface + committed history
        for plane in [PlaneElasticityKind.planeStress, .planeStrain] {
            let bi = BilayerFracture2DModel(
                material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: plane, split: .miehe),
                pfKind: .at1, gc: 0.22, ell: 0.07, kRes: 1e-6, lam2: 0.45,
                interfacePlasticity: .elastoplastic, interfaceYieldStress: 0.03, interfaceHardeningH: 0.01,
                substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.28, poissonNu: 0.35, planeKind: plane, yieldStress: 0.04, hardeningH: 0.012, thicknessRatio: 4.0),
                irreversible: true, loadingKind: .uniaxialStrain,
                nx: 18, ny: 10, lx: 1.6, ly: 0.9, bcX: .dirichlet, bcY: .periodic,
                filmBCX: .natural, filmBCY: .periodic
            )
            let m8 = BucklingFracture2DModel(
                base: .bilayer(bi),
                outOfPlane: OutOfPlanePlateConfig2D(enabled: true, thicknessHf: 0.025, foundationKind: .unilateralCohesiveDelam, kPerp: 0.8, cohesiveGamma: 0.004, contactPenaltyRatio: 45.0, degradeBending: (plane == .planeStress))
            )
            var z8 = m8.homogeneousState(mu: 0.4)
            for i in 0..<z8.count { z8[i] += 0.02 * cos(Double(i + 1) * 0.17) }
            for nd in 0..<bi.film.mesh.nNodes {
                z8[bi.film.mesh.alphaNodeToCoupled[nd]] = 0.08 + 0.7 * (0.5 + 0.5 * sin(Double(nd) * 0.23))
                let dw = m8.plateMesh.wDOF[nd]
                if dw >= 0 { z8[m8.nPlanarDOFs + dw] = 0.05 * sin(Double(nd) * 0.31) }
            }
            let h1 = m8.commitStepHistory(
                zFree: z8, mu: 0.4,
                subPlasticHistory: m8.makeZeroSubstratePlasticHistory(),
                intSlipHistory: m8.makeZeroInterfaceSlipHistory()
            )
            for i in 0..<z8.count { z8[i] += 0.015 * sin(Double(i + 2) * 0.11) }
            let cpu8 = m8.evalEnergyAndGradient(
                zFree: z8, mu: 0.65, subPlasticHistory: h1.sub, intSlipHistory: h1.intSlip,
                computeDiagnostics: false, useGPU: false
            )
            let gpu8 = m8.evalEnergyAndGradient(
                zFree: z8, mu: 0.65, subPlasticHistory: h1.sub, intSlipHistory: h1.intSlip,
                computeDiagnostics: false, useGPU: true, gpuMinElements: 1
            )
            assertBucklingParity("8-DOF \(plane.rawValue) EP-Int + J2", cpu: cpu8, gpu: gpu8)
        }

        // 4. 8-DOF Conformal 100% Dirichlet substrate (nSubDOFs == 0) guard
        let filmM = QuadMesh2D(nx: 14, ny: 10, lx: 1.4, ly: 1.0, bcX: .natural, bcY: .periodic)
        let allFix = [Bool](repeating: true, count: filmM.nNodes)
        var qList: [(Int, Int, Int, Int)] = []
        qList.reserveCapacity(filmM.elements.count)
        for ei in 0..<filmM.elements.count {
            qList.append((Int(filmM.quadIndices[ei * 4]), Int(filmM.quadIndices[ei * 4 + 1]), Int(filmM.quadIndices[ei * 4 + 2]), Int(filmM.quadIndices[ei * 4 + 3])))
        }
        let subZeroM = QuadMesh2D(nodeX: filmM.nodeX, nodeY: filmM.nodeY, quads: qList, fixU1: allFix, fixU2: allFix)
        let fZero = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.3, ell: 0.08, kRes: 1e-6, lam2: .infinity, mesh: filmM
        )
        let biZero = BilayerFracture2DModel(
            film: fZero, subMesh: subZeroM, filmToSubElement: Array(0..<filmM.elements.count),
            substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.25, poissonNu: 0.35, planeKind: .planeStress, yieldStress: 0.05, hardeningH: 0.01, thicknessRatio: 3.0),
            lam2: 0.45
        )
        let m8ZeroS = BucklingFracture2DModel(base: .bilayer(biZero), outOfPlane: OutOfPlanePlateConfig2D(enabled: true, thicknessHf: 0.04))
        #expect(m8ZeroS.nSubDOFs == 0 && m8ZeroS.gpuAccelerationStatus(minElements: 1).supported)
        var z8Z = m8ZeroS.homogeneousState(mu: 0.35)
        for i in 0..<z8Z.count { z8Z[i] += 0.02 * sin(Double(i + 1) * 0.29) }
        assertBucklingParity(
            "8-DOF conformal nSubDOFs==0",
            cpu: m8ZeroS.evalEnergyAndGradient(zFree: z8Z, mu: 0.5, computeDiagnostics: false, useGPU: false),
            gpu: m8ZeroS.evalEnergyAndGradient(zFree: z8Z, mu: 0.5, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
        )
    }

    @Test("Milestone 4B Metal GPU 6-DOF & 8-DOF L-BFGS trajectories, Adaptive Δμ buckling & CPU fallback guards")
    func testMilestone4BBucklingGPULBFGSAndAdaptiveDeltaMu() throws {
        #expect(MetalComputeSupport.isAvailable)
        guard MetalComputeSupport.isAvailable else { return }

        // 1. 6-DOF compression buckling L-BFGS parity (GPU vs CPU) + Adaptive Δμ sweep
        let pf6 = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at2, gc: 0.5, ell: 0.08, kRes: 1e-6, lam2: .infinity,
            irreversible: true, loadingKind: .uniaxialStrain,
            mesh: QuadMesh2D(nx: 16, ny: 10, lx: 1.6, ly: 1.0, bcX: .periodic, bcY: .periodic)
        )
        let m6 = BucklingFracture2DModel(
            base: .singleLayer(pf6),
            outOfPlane: OutOfPlanePlateConfig2D(
                enabled: true, thicknessHf: 0.04, foundationKind: .unilateralContact,
                kPerp: 0.4, contactPenaltyRatio: 40.0, degradeBending: true, imperfectionAmp: 1e-3
            )
        )
        let opt6CPU = PhaseFieldLBFGSOptions(
            muMin: -0.25, muMax: 0.0, nLoadSteps: 8,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 12, maxLBFGSIters: 240, gradTol: 1e-5, alConstraintTol: 1e-5,
            noiseAmplitude: 0.0, useGPUAcceleration: false
        )
        var opt6GPU = opt6CPU
        opt6GPU.useGPUAcceleration = true
        opt6GPU.gpuMinElements = 1

        let (t6C, s6C) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: m6, options: opt6CPU)
        let (t6G, s6G) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: m6, options: opt6GPU)
        #expect(!s6C.usedGPUAcceleration && s6G.usedGPUAcceleration)
        let p6C = try #require(t6C.branches.first?.points.last)
        let p6G = try #require(t6G.branches.first?.points.last)
        #expect(p6C.extra.maxAbsWz > 0.05 * m6.thicknessHf)
        #expect(abs(p6G.energy - p6C.energy) / max(1.0, abs(p6C.energy)) < 1e-6)
        #expect(abs(p6G.extra.maxAbsWz - p6C.extra.maxAbsWz) < 1e-5)

        // Adaptive Δμ on 6-DOF reverse compression sweep
        var opt6Adapt = opt6GPU
        opt6Adapt.nLoadSteps = 5
        opt6Adapt.adaptiveLoadStepping = true
        let (t6A, s6A) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: m6, options: opt6Adapt)
        let br6A = try #require(t6A.branches.first)
        let p6A = try #require(br6A.points.last)
        #expect(br6A.stopReason == "completed")
        #expect(abs(p6A.mu - (-0.25)) < 1e-12)
        #expect(s6A.usedGPUAcceleration)
        #expect(p6A.extra.maxAbsWz > 0.05 * m6.thicknessHf)
        for i in 1..<br6A.points.count {
            #expect(br6A.points[i].mu < br6A.points[i - 1].mu)
        }

        // 2. 8-DOF Bilayer tension + crack + delamination trajectory parity (Wolfe MTM when available + trace fallback)
        let bi8 = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.20, ell: 0.08, kRes: 1e-6, lam2: 0.45,
            interfacePlasticity: .linearElastic,
            substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.30, poissonNu: 0.38, planeKind: .planeStress, yieldStress: 0.05, hardeningH: 0.01, thicknessRatio: 3.5),
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            gcDisorderSigma: 0.10, gcCorrelationLength: 0.25, gcDisorderSeed: 37,
            nx: 16, ny: 10, lx: 1.6, ly: 1.0, bcX: .dirichlet, bcY: .periodic,
            filmBCX: .natural, filmBCY: .periodic
        )
        let m8 = BucklingFracture2DModel(
            base: .bilayer(bi8),
            outOfPlane: OutOfPlanePlateConfig2D(enabled: true, thicknessHf: 0.025, foundationKind: .unilateralCohesiveDelam, kPerp: 0.5, cohesiveGamma: 0.004, degradeBending: true, imperfectionAmp: 1e-3)
        )
        let opt8C = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.55, nLoadSteps: 6,
            backend: PhaseFieldLBFGSBackend.isWolfeBackendAvailable ? .wolfeMTM : .nativeSwift,
            preconditioner: .adaptiveBlockSPD, historyM: 12, maxLBFGSIters: 220, gradTol: 1e-5, alConstraintTol: 1e-5,
            noiseAmplitude: 0.0, useGPUAcceleration: false
        )
        var opt8G = opt8C; opt8G.useGPUAcceleration = true; opt8G.gpuMinElements = 1
        var opt8Rec = opt8G; opt8Rec.recordInnerHistory = true
        let (t8C, s8C) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: m8, options: opt8C)
        let (t8G, s8G) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: m8, options: opt8G)
        let (_, s8R) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: m8, options: opt8Rec)
        #expect(!s8C.usedGPUAcceleration && s8G.usedGPUAcceleration && !s8R.usedGPUAcceleration)
        let p8C = try #require(t8C.branches.first?.points.last)
        let p8G = try #require(t8G.branches.first?.points.last)
        #expect(abs(p8G.energy - p8C.energy) / max(1.0, abs(p8C.energy)) < 1e-6)
        #expect(abs(p8G.extra.maxDamage - p8C.extra.maxDamage) < 1e-6)
        #expect(abs(p8G.extra.maxAbsWz - p8C.extra.maxAbsWz) < 1e-5)

        // 3. Fallback guards: small mesh default threshold, cubicNoTension, and non-conformal patterned island
        #expect(!m6.gpuAccelerationStatus().supported)
        #expect(!m8.gpuAccelerationStatus().supported)

        let pfCNT = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .cubicNoTension, cubicTextureF: 0.8),
            pfKind: .at2, gc: 0.4, ell: 0.08, kRes: 1e-6, lam2: .infinity, mesh: QuadMesh2D(nx: 10, ny: 6, lx: 1.0, ly: 0.6, bcX: .periodic, bcY: .periodic)
        )
        let m6CNT = BucklingFracture2DModel(base: .singleLayer(pfCNT), outOfPlane: OutOfPlanePlateConfig2D(enabled: true, thicknessHf: 0.04))
        #expect(!m6CNT.gpuAccelerationStatus(minElements: 1).supported)

        let patCfg = MacroscopicGeometryConfig2D.preset(.patternedIsland, lx: 1.2, enabled: true)
        let biPat = MacroscopicQuadMesher2D.buildBilayer(config: patCfg, nx: 14, ny: 10, lx: 1.2, ly: 0.8)
        let fPat = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.3, ell: 0.08, kRes: 1e-6, lam2: .infinity, mesh: biPat.filmMesh
        )
        let bilPat = BilayerFracture2DModel(
            film: fPat, subMesh: biPat.subMesh, filmToSubElement: biPat.filmToSubElement,
            substrate: J2SubstrateMaterial2D(law: .linearElastic, youngE: 0.3), lam2: 0.5
        )
        let m8Pat = BucklingFracture2DModel(base: .bilayer(bilPat), outOfPlane: OutOfPlanePlateConfig2D(enabled: true, thicknessHf: 0.04))
        #expect(!m8Pat.gpuAccelerationStatus(minElements: 1).supported)
    }
}
