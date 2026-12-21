import Foundation
import AVFoundation
import CoreGraphics
import Testing
@testable import VarContCore

@Suite("VarCont 2D Vectorial Phase-Field Fracture Verification Suite")
struct PhaseFieldFracture2DTests {

    @Test("Elastic splits (Isotropic, Amor, Miehe) exact energy partition & FD stress/tangent including equal eigenvalues")
    func testElasticSplitsExactFD() {
        let testStrains: [(Double, Double, Double)] = [
            (0.08, 0.03, 0.04),    // Biaxial tension + shear
            (0.07, -0.02, 0.05),   // Mixed tension/compression (tr > 0)
            (-0.08, 0.02, 0.05),   // Mixed tension/compression (tr < 0)
            (-0.06, -0.04, 0.03),  // Biaxial compression + shear
            (0.05, 0.05, 0.0),     // Exact equal positive eigenvalues (e1 == e2 > 0)
            (-0.05, -0.05, 0.0),   // Exact equal negative eigenvalues (e1 == e2 < 0)
        ]

        let h = 1e-6
        for planeKind in PlaneElasticityKind.allCases {
            let matIso = ElasticMaterial2D(youngE: 2.3, poissonNu: 0.28, planeKind: planeKind, split: .isotropic)
            for split in [ElasticEnergySplit.isotropic, .amor, .miehe] {
                let mat = ElasticMaterial2D(youngE: 2.3, poissonNu: 0.28, planeKind: planeKind, split: split)
                for (e11, e22, g12) in testStrains {
                    let ev = mat.evaluate(e11: e11, e22: e22, g12: g12)
                    let evIso = matIso.evaluate(e11: e11, e22: e22, g12: g12)

                    // 1. Exact energy additive partition psi+ + psi- == psi_iso
                    #expect(abs((ev.psiPlus + ev.psiMinus) - evIso.psiPlus) < 1e-13)
                    #expect(ev.psiPlus >= -1e-15 && ev.psiMinus >= -1e-15)

                    // 2. Central FD of stress = d(psi)/d(eps) and tangent = d(sig)/d(eps)
                    let dirs: [(Double, Double, Double)] = [(1, 0, 0), (0, 1, 0), (0, 0, 1)]
                    for (col, d) in dirs.enumerated() {
                        let evP = mat.evaluate(e11: e11 + h * d.0, e22: e22 + h * d.1, g12: g12 + h * d.2)
                        let evM = mat.evaluate(e11: e11 - h * d.0, e22: e22 - h * d.1, g12: g12 - h * d.2)

                        let fdSigP = (evP.psiPlus - evM.psiPlus) / (2 * h)
                        let fdSigM = (evP.psiMinus - evM.psiMinus) / (2 * h)
                        let sigPComp = col == 0 ? ev.sigPlus.0 : (col == 1 ? ev.sigPlus.1 : ev.sigPlus.2)
                        let sigMComp = col == 0 ? ev.sigMinus.0 : (col == 1 ? ev.sigMinus.1 : ev.sigMinus.2)
                        #expect(abs(sigPComp - fdSigP) < 1e-7)
                        #expect(abs(sigMComp - fdSigM) < 1e-7)

                        let fdCp0 = (evP.sigPlus.0 - evM.sigPlus.0) / (2 * h)
                        let fdCp1 = (evP.sigPlus.1 - evM.sigPlus.1) / (2 * h)
                        let fdCp2 = (evP.sigPlus.2 - evM.sigPlus.2) / (2 * h)
                        let cpCol = ev.cPlus.matVec(d.0, d.1, d.2)
                        #expect(abs(cpCol.0 - fdCp0) < 1e-6)
                        #expect(abs(cpCol.1 - fdCp1) < 1e-6)
                        #expect(abs(cpCol.2 - fdCp2) < 1e-6)

                        let fdCm0 = (evP.sigMinus.0 - evM.sigMinus.0) / (2 * h)
                        let fdCm1 = (evP.sigMinus.1 - evM.sigMinus.1) / (2 * h)
                        let fdCm2 = (evP.sigMinus.2 - evM.sigMinus.2) / (2 * h)
                        let cmCol = ev.cMinus.matVec(d.0, d.1, d.2)
                        #expect(abs(cmCol.0 - fdCm0) < 1e-6)
                        #expect(abs(cmCol.1 - fdCm1) < 1e-6)
                        #expect(abs(cmCol.2 - fdCm2) < 1e-6)
                    }
                }
            }

            // Linear elastic continuum substrate mode: zero plastic strain and exact elastic FD at arbitrary strain
            let matEl = J2SubstrateMaterial2D(
                law: .linearElastic, youngE: 1.8, poissonNu: 0.32, planeKind: planeKind,
                yieldStress: 0.14, hardeningH: 0.0, thicknessRatio: 2.0
            )
            let (e11, e22, g12) = testStrains[0]
            let evEl = matEl.evaluate(e11: e11, e22: e22, g12: g12, ep11Old: 0, ep22Old: 0, gp12Old: 0, pOld: 0)
            #expect(evEl.pNew == 0.0 && evEl.ep11New == 0.0 && evEl.ep22New == 0.0 && evEl.gp12New == 0.0)
            let sigEl = [evEl.sig11, evEl.sig22, evEl.sig12]
            let cElRows: [[Double]] = [
                [evEl.cAlg.c00, evEl.cAlg.c01, evEl.cAlg.c02],
                [evEl.cAlg.c01, evEl.cAlg.c11, evEl.cAlg.c12],
                [evEl.cAlg.c02, evEl.cAlg.c12, evEl.cAlg.c22]
            ]
            for (j, d) in [(1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)].enumerated() {
                let evP = matEl.evaluate(e11: e11 + h * d.0, e22: e22 + h * d.1, g12: g12 + h * d.2, ep11Old: 0, ep22Old: 0, gp12Old: 0, pOld: 0)
                let evM = matEl.evaluate(e11: e11 - h * d.0, e22: e22 - h * d.1, g12: g12 - h * d.2, ep11Old: 0, ep22Old: 0, gp12Old: 0, pOld: 0)
                #expect(abs((evP.energy - evM.energy) / (2.0 * h) - sigEl[j]) < 1e-8)
                let sP = [evP.sig11, evP.sig22, evP.sig12]
                let sM = [evM.sig11, evM.sig22, evM.sig12]
                for i in 0..<3 {
                    #expect(abs((sP[i] - sM[i]) / (2.0 * h) - cElRows[i][j]) < 1e-8)
                }
            }
        }
    }

    @Test("Coupled PhaseFieldFracture2DModel exact FD of E, R, K, R_mu, sigma across AT1/AT2, splits, substrate & Doubly-Periodic T^2")
    func testCoupledModelFDAndSymmetry() {
        let configs: [(PhaseFieldModelKind, ElasticEnergySplit, PlaneElasticityKind, EdgeBC2D, EdgeBC2D, Double)] = [
            (.at2, .isotropic, .planeStress, .dirichlet, .natural, .infinity),
            (.at2, .amor,      .planeStrain, .dirichlet, .dirichlet, 0.35),
            (.at1, .miehe,     .planeStrain, .periodic,  .periodic, 0.40), // Doubly-Periodic T^2 + Winkler substrate!
            (.at1, .amor,      .planeStress, .periodic,  .natural, .infinity),
        ]

        for (pfKind, split, planeKind, bcX, bcY, lam2) in configs {
            let mat = ElasticMaterial2D(youngE: 1.4, poissonNu: 0.25, planeKind: planeKind, split: split)
            let mesh = QuadMesh2D(nx: 5, ny: 4, lx: 1.2, ly: 0.8, bcX: bcX, bcY: bcY, pinRigidModes: !lam2.isFinite)
            let model = PhaseFieldFracture2DModel(
                material: mat, pfKind: pfKind, gc: 0.45, ell: 0.12, kRes: 1e-5,
                lam2: lam2, irreversible: false, loadingKind: .equibiaxial, mesh: mesh
            )

            // Smooth nonzero interior state (w1, w2, alpha in (0.1, 0.7))
            var z = [Double](repeating: 0.0, count: model.nFreeDOFs)
            for i in 0..<z.count {
                if mesh.coupledToAlphaNode[i] >= 0 {
                    z[i] = 0.35 + 0.15 * sin(Double(i + 1) * 0.71)
                } else {
                    z[i] = 0.02 * cos(Double(i + 1) * 1.13)
                }
            }
            let mu = 0.85
            let st = model.evalState(wFree: z, mu: mu, needJac: true)
            #expect(st.valid)
            guard let K = st.stiffness, let rMu = st.residualMu else {
                Issue.record("Missing stiffness or residualMu")
                return
            }

            // 1. Conjugate force sigma_mac = dE/dmu and R_mu = dR/dmu
            let hMu = 1e-6
            let stMuP = model.evalState(wFree: z, mu: mu + hMu, needJac: false)
            let stMuM = model.evalState(wFree: z, mu: mu - hMu, needJac: false)
            let fdSigma = (stMuP.energy - stMuM.energy) / (2 * hMu)
            #expect(abs(st.force - fdSigma) / max(1.0, abs(fdSigma)) < 1e-7)

            var maxRmuErr = 0.0
            for i in 0..<z.count {
                let fd = (stMuP.residual[i] - stMuM.residual[i]) / (2 * hMu)
                maxRmuErr = max(maxRmuErr, abs(rMu[i] - fd))
            }
            #expect(maxRmuErr < 1e-6)

            // 2. Directional FD: R = dE/dz and K*v = dR/dz * v
            let v = (0..<z.count).map { sin(Double($0 + 1) * 0.53) }
            let hZ = 1e-6
            let zP = zip(z, v).map { $0 + hZ * $1 }
            let zM = zip(z, v).map { $0 - hZ * $1 }
            let stP = model.evalState(wFree: zP, mu: mu, needJac: false)
            let stM = model.evalState(wFree: zM, mu: mu, needJac: false)

            let dirR = zip(st.residual, v).reduce(0.0) { $0 + $1.0 * $1.1 }
            let fdDirR = (stP.energy - stM.energy) / (2 * hZ)
            #expect(abs(dirR - fdDirR) / max(1.0, abs(fdDirR)) < 1e-7)

            let kv = K.matVec(v)
            var maxKErr = 0.0
            var maxKScale = 1.0
            for i in 0..<z.count {
                let fd = (stP.residual[i] - stM.residual[i]) / (2 * hZ)
                maxKErr = max(maxKErr, abs(kv[i] - fd))
                maxKScale = max(maxKScale, abs(fd))
            }
            #expect(maxKErr / maxKScale < 1e-6)

            // 3. Point-inversion symmetry reflect(z) preserves energy and residual norm identically
            if let zRef = model.reflect(z) {
                let stRef = model.evalState(wFree: zRef, mu: mu, needJac: false)
                #expect(abs(st.energy - stRef.energy) < 1e-12)
                let r1 = sqrt(st.residual.reduce(0.0) { $0 + $1 * $1 })
                let r2 = sqrt(stRef.residual.reduce(0.0) { $0 + $1 * $1 })
                #expect(abs(r1 - r2) < 1e-11)
            }
        }
    }

    @Test("AT2 analytical homogeneous branch, Reversible Keller continuation & AT1 elastic threshold + PDAS snap-back")
    func testReversibleAT2AndAT1Continuation() {
        // 1. Reversible AT2 Uniaxial Stress Strip (exact homogeneous branch + bifurcation + crack nucleation)
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let meshAT2 = QuadMesh2D(nx: 18, ny: 6, lx: 1.0, ly: 0.35, bcX: .dirichlet, bcY: .natural, pinRigidModes: false)
        let modelAT2 = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.5, ell: 0.08, kRes: 1e-6,
            lam2: .infinity, irreversible: false, loadingKind: .uniaxialStress, mesh: meshAT2
        )
        #expect(modelAT2.hasTrivialBranch == true)

        // Check exact residual == 0 on moving homogeneous curve z_hom(mu)
        let zHom = modelAT2.homogeneousState(mu: 1.2)
        let stHom = modelAT2.evalState(wFree: zHom, mu: 1.2, needJac: true)
        let maxHomRes = stHom.residual.map { abs($0) }.max() ?? 1.0
        #expect(maxHomRes < 1e-12)
        #expect(abs(stHom.extra.dE) < 1e-12)

        // Find AT2 trivial bifurcation and trace branch via Keller arclength
        let bifs = ContinuationEngine.findTrivialBifurcations(model: modelAT2, muMin: 0.3, muMax: 2.4, nScan: 60)
        #expect(!bifs.isEmpty)
        if let firstBif = bifs.first {
            let sw = ContinuationEngine.branchSwitchFromTrivial(model: modelAT2, bif: firstBif, sign: 1, delta: 0.05, thetaMu: 0.5)
            #expect(sw != nil)
            if let sw {
                var opts = ContinuationOptions()
                opts.muMin = 0.0
                opts.muMax = 3.0
                opts.dsInit = 0.08
                opts.dsMax = 0.16
                opts.maxSteps = 80
                opts.trackedEigsCount = 6
                let br = ContinuationEngine.continueBranch(
                    model: modelAT2, wStart: sw.w, muStart: sw.mu, tWStart: sw.tW, tMuStart: sw.tMu,
                    label: "AT2 crack", depth: 1, modeN: firstBif.modeN, sign: 1, options: opts
                )
                let peakAlpha = br.points.map(\.extra.maxDamage).max() ?? 0.0
                #expect(br.points.count >= 8)
                #expect(peakAlpha > modelAT2.homogeneousAlpha(mu: firstBif.muC) + 0.1)
            }
        }

        // 2. Irreversible AT1 exact elastic threshold mu_e = sqrt(3*Gc / (8*E*ell)) & enforced irreversibility
        let modelAT1 = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.5, ell: 0.08, kRes: 1e-6,
            lam2: .infinity, irreversible: false, loadingKind: .uniaxialStress, mesh: meshAT2
        )
        #expect(modelAT1.irreversible == true)
        let exactMuE = sqrt((3.0 * 0.5) / (8.0 * 1.0 * 0.08))
        #expect(abs(modelAT1.elasticThresholdMu - exactMuE) < 1e-12)
        #expect(modelAT1.homogeneousAlpha(mu: exactMuE * 0.9) == 0.0)
        #expect(modelAT1.homogeneousAlpha(mu: exactMuE * 1.2) > 0.0)

        var expOpts = ExplorerOptions()
        expOpts.continuation.muMin = 0.0
        expOpts.continuation.muMax = 2.8
        expOpts.continuation.dsInit = 0.08
        expOpts.continuation.dsMax = 0.16
        expOpts.continuation.maxSteps = 45
        expOpts.continuation.trackedEigsCount = 4
        let treeAT1 = PhaseFieldSolvers.explore(model: modelAT1, options: expOpts)
        #expect(!treeAT1.branches.isEmpty)
        let maxAT1Alpha = treeAT1.branches[0].points.map(\.extra.maxDamage).max() ?? 0.0
        #expect(treeAT1.branches[0].points.count >= 6)
        #expect(maxAT1Alpha > 0.5)
    }

    @Test("Irreversible AT1 Amor fracture monotonicity (alpha_dot >= 0) & defect-free T^2 Pure Shear Miehe stability escape")
    func testIrreversibleMonotonicityAndPeriodicStabilityEscape() {
        // 1. Irreversible AT1 Amor + edge notch: verify strict nodal monotonicity alpha^(n) >= alpha^(n-1)
        let matAmor = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStrain, split: .amor)
        let meshNotch = QuadMesh2D(nx: 18, ny: 10, lx: 1.0, ly: 0.6, bcX: .dirichlet, bcY: .natural, pinRigidModes: false)
        let modelIrrev = PhaseFieldFracture2DModel(
            material: matAmor, pfKind: .at1, gc: 0.4, ell: 0.08, kRes: 1e-6,
            lam2: .infinity, irreversible: true, loadingKind: .uniaxialStrain, notchKind: .edgeNotch, mesh: meshNotch
        )
        var opts = ExplorerOptions()
        opts.continuation.muMin = 0.0
        opts.continuation.muMax = 2.0
        opts.continuation.dsInit = 0.12
        opts.continuation.maxSteps = 40
        opts.continuation.trackedEigsCount = 4
        let tree = PhaseFieldSolvers.explore(model: modelIrrev, options: opts)
        #expect(tree.branches.count == 1)
        let pts = tree.branches[0].points
        #expect(pts.count >= 6)

        // Verify alpha_i^(k+1) >= alpha_i^(k) at EVERY node across EVERY step!
        for k in 0..<(pts.count - 1) {
            let z0 = pts[k].w
            let z1 = pts[k + 1].w
            for da in meshNotch.alphaNodeToCoupled {
                #expect(z1[da] >= z0[da] - 1e-11)
                #expect(z1[da] >= -1e-11 && z1[da] <= 1.0 + 1e-11)
            }
        }
        // Crack length must grow as the notch propagates
        let gFirst = pts.first!.extra.crackLength
        let gLast = pts.last!.extra.crackLength
        #expect(gLast > gFirst + 0.05)

        // 2. Defect-free Doubly-Periodic T^2 with Miehe spectral split + Winkler substrate under uniaxial tension:
        // Verify Sylvester-inertia stability escape spontaneously breaks symmetry and nucleates a crack!
        let matMiehe = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)
        let meshT2 = QuadMesh2D(nx: 14, ny: 10, lx: 1.0, ly: 0.6, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let modelT2 = PhaseFieldFracture2DModel(
            material: matMiehe, pfKind: .at2, gc: 0.20, ell: 0.055, kRes: 1e-6,
            lam2: 1.2, irreversible: true, loadingKind: .uniaxialStrain, notchKind: .none, mesh: meshT2
        )
        var optsT2 = ExplorerOptions()
        optsT2.continuation.muMin = 0.0
        optsT2.continuation.muMax = 2.6
        optsT2.continuation.dsInit = 0.16
        optsT2.continuation.maxSteps = 30
        optsT2.continuation.trackedEigsCount = 4
        let t0 = Date()
        let treeT2 = PhaseFieldSolvers.explore(model: modelT2, options: optsT2)
        let dt = Date().timeIntervalSince(t0)
        #expect(treeT2.branches.count == 1)
        let ptsT2 = treeT2.branches[0].points
        #expect(ptsT2.count >= 5)
        let maxContrast = ptsT2.map { $0.extra.maxField - $0.extra.minField }.max() ?? 0.0
        print(String(format: "[2D Phase-Field T^2 Miehe Substrate] pts=%d maxContrast=%.3f elapsed=%.2fs", ptsT2.count, maxContrast, dt))
        #expect(maxContrast > 0.15)
    }

    @Test("Cubic texture anisotropy (Degeiter & Salman): plane-stress moduli, ring-to-4-spot growth rate, and T^2 D4 stripes vs squares")
    func testCubicAnisotropyAndD4StripesVsSquares() {
        // 1. Exact Ni cubic moduli & Zener ratio checks (Eqs. 4–7)
        let isoNi = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.28875, planeKind: .planeStress, split: .isotropic)
        let cub0 = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.28875, planeKind: .planeStress, split: .cubic, cubicTextureF: 0.0, cubicAngleDeg: 27.0)
        let cub03 = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.28875, planeKind: .planeStress, split: .cubic, cubicTextureF: 0.3, cubicAngleDeg: 0.0)
        let cub10 = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.28875, planeKind: .planeStress, split: .cubic, cubicTextureF: 1.0, cubicAngleDeg: 0.0)

        #expect(abs(cub0.zenerRatio - 1.0) < 1e-12)
        #expect(abs(cub03.zenerRatio - 1.31) < 0.01)
        #expect(abs(cub10.zenerRatio - 2.60) < 0.01)

        // At f = 0, rotated cubic must match isotropic plane stress to machine precision
        let evIso = isoNi.evaluate(e11: 0.7, e22: -0.3, g12: 0.4)
        let evCub0 = cub0.evaluate(e11: 0.7, e22: -0.3, g12: 0.4)
        #expect(abs(evIso.psiPlus - evCub0.psiPlus) < 1e-13)
        #expect(abs(evIso.sigPlus.0 - evCub0.sigPlus.0) < 1e-13)
        #expect(abs(evIso.sigPlus.1 - evCub0.sigPlus.1) < 1e-13)
        #expect(abs(evIso.sigPlus.2 - evCub0.sigPlus.2) < 1e-13)

        // Rotated cubic FD check (phi = 30 deg, f = 0.8)
        let cubRot = ElasticMaterial2D(youngE: 1.0, planeKind: .planeStress, split: .cubic, cubicTextureF: 0.8, cubicAngleDeg: 30.0)
        let h = 1e-6
        let e = (0.4, -0.15, 0.25)
        let evR = cubRot.evaluate(e11: e.0, e22: e.1, g12: e.2)
        let fdS11 = (cubRot.evaluate(e11: e.0 + h, e22: e.1, g12: e.2).psiPlus - cubRot.evaluate(e11: e.0 - h, e22: e.1, g12: e.2).psiPlus) / (2 * h)
        let fdS22 = (cubRot.evaluate(e11: e.0, e22: e.1 + h, g12: e.2).psiPlus - cubRot.evaluate(e11: e.0, e22: e.1 - h, g12: e.2).psiPlus) / (2 * h)
        let fdS12 = (cubRot.evaluate(e11: e.0, e22: e.1, g12: e.2 + h).psiPlus - cubRot.evaluate(e11: e.0, e22: e.1, g12: e.2 - h).psiPlus) / (2 * h)
        #expect(abs(evR.sigPlus.0 - fdS11) < 1e-8)
        #expect(abs(evR.sigPlus.1 - fdS22) < 1e-8)
        #expect(abs(evR.sigPlus.2 - fdS12) < 1e-8)

        // 2. Fourier Schur-complement growth-rate analysis: f = 0 ring -> f > 0 four cube-axis spots!
        let lam2 = 0.85
        let kFound = 1.0 / (lam2 * lam2)
        let ell = 0.05
        let map0 = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: cub0, pfKind: .at2, gc: 0.25, ell: ell, kRes: 1e-6, kFound: kFound, e0: (1.0, 1.0, 0.0), overdrive: 0.025, gridN: 45
        )
        let cub05 = ElasticMaterial2D(youngE: 1.0, planeKind: .planeStress, split: .cubic, cubicTextureF: 0.5, cubicAngleDeg: 0.0)
        let map05 = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: cub05, pfKind: .at2, gc: 0.25, ell: ell, kRes: 1e-6, kFound: kFound, e0: (1.0, 1.0, 0.0), overdrive: 0.025, gridN: 45
        )
        let cub05Rot45 = ElasticMaterial2D(youngE: 1.0, planeKind: .planeStress, split: .cubic, cubicTextureF: 0.5, cubicAngleDeg: 45.0)
        let mapRot45 = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: cub05Rot45, pfKind: .at2, gc: 0.25, ell: ell, kRes: 1e-6, kFound: kFound, e0: (1.0, 1.0, 0.0), overdrive: 0.025, gridN: 45
        )

        #expect(map0.isValid && map0.hasFiniteWavelength)
        #expect(!map0.isOriented) // f = 0: degenerate isotropic ring
        #expect(map05.isValid && map05.hasFiniteWavelength)
        #expect(map05.isOriented) // f = 0.5: broken into 4 cube-axis spots
        #expect(map05.peakSpots.count == 4)
        #expect(map05.lambdaGrowth < map05.lambdaThreshold) // growth-rate wavelength strictly tighter than threshold!
        // All 4 spots at phi = 0 lie on cube axes (qx = 0 or qy = 0)
        for sp in map05.peakSpots {
            let axisErr = min(abs(sp.qx), abs(sp.qy)) / max(1e-9, hypot(sp.qx, sp.qy))
            #expect(axisErr < 0.04)
        }
        // Rotating crystal by 45 deg rotates the 4 spots onto +/-45 deg diagonals
        #expect(mapRot45.isOriented && mapRot45.peakSpots.count == 4)
        for sp in mapRot45.peakSpots {
            let diagErr = abs(abs(sp.qx) - abs(sp.qy)) / max(1e-9, hypot(sp.qx, sp.qy))
            #expect(diagErr < 0.04)
        }

        // 3. Direct nonlinear D4 stripes vs squares Keller continuation on T^2 sized to L = lambda_thresh!
        let L = map05.lambdaThreshold
        let mesh = QuadMesh2D(nx: 16, ny: 16, lx: L, ly: L, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let model = PhaseFieldFracture2DModel(
            material: cub05, pfKind: .at2, gc: 0.25, ell: ell, kRes: 1e-6,
            lam2: lam2, irreversible: false, loadingKind: .equibiaxial, notchKind: .none, mesh: mesh
        )
        var opts = ExplorerOptions()
        opts.muScanMin = max(0.2, map05.muThreshold * 0.7)
        opts.muScanMax = map05.muThreshold * 1.3
        opts.nScanTrivial = 80
        opts.maxPrimaryModes = 2
        opts.maxDepth = 1
        opts.maxTotalBranches = 4
        opts.continuation.muMin = 0.0
        opts.continuation.muMax = map05.muThreshold * 1.8
        opts.continuation.dsInit = 0.06
        opts.continuation.dsMax = 0.14
        opts.continuation.maxSteps = 45
        opts.continuation.trackedEigsCount = 6

        let tree = PhaseFieldSolvers.explore(model: model, options: opts)
        // Must detect the D4 bifurcation close to Fourier muThreshold and emit BOTH stripe 0° & square 45°!
        #expect(tree.trivialBifurcations.count >= 2)
        let stripeBP = tree.trivialBifurcations.first { $0.symmetryTag == "stripe 0°" }
        let squareBP = tree.trivialBifurcations.first { $0.symmetryTag == "square 45°" }
        #expect(stripeBP != nil && squareBP != nil)
        if let sBP = stripeBP {
            // Discrete 16x16 Q1 critical strain agrees closely with exact continuum Fourier muThreshold
            #expect(abs(sBP.muC - map05.muThreshold) / map05.muThreshold < 0.06)
        }

        let stripeBr = tree.branches.first { $0.label.contains("stripe 0°") }
        let squareBr = tree.branches.first { $0.label.contains("square 45°") }
        #expect(stripeBr != nil && (stripeBr?.points.count ?? 0) >= 6)
        #expect(squareBr != nil && (squareBr?.points.count ?? 0) >= 6)

        if let sb = stripeBr, let qb = squareBr {
            let sMinDE = sb.points.map(\.extra.dE).min() ?? 0.0
            let qMinDE = qb.points.map(\.extra.dE).min() ?? 0.0
            let sMinNeg = sb.points.dropFirst(2).map(\.nNeg).min() ?? -1
            let qMinNeg = qb.points.dropFirst(2).map(\.nNeg).min() ?? -1
            print(String(
                format: "[D4 Cubic Ni f=0.5 T^2] mu_c(Fourier)=%.4f mu_c(Q1)=%.4f lambda_th=%.3f lambda_g=%.3f | stripe: %d pts minDE=%.5f min_nNeg=%d | square(45°): %d pts minDE=%.5f min_nNeg=%d",
                map05.muThreshold, stripeBP?.muC ?? .nan, map05.lambdaThreshold, map05.lambdaGrowth,
                sb.points.count, sMinDE, sMinNeg, qb.points.count, qMinDE, qMinNeg
            ))
            // Verify that a genuinely strictly stable (nNeg == 0) crossed mud-crack equilibrium exists at mu = 1.60!
            var zMudInit = model.homogeneousState(mu: 1.60)
            for nd in 0..<mesh.nNodes {
                let d = min(abs(mesh.nodeX[nd] - 0.5 * L), abs(mesh.nodeY[nd] - 0.5 * L))
                let crack = 0.95 * exp(-d / ell)
                zMudInit[mesh.alphaNodeToCoupled[nd]] = max(zMudInit[mesh.alphaNodeToCoupled[nd]], crack)
            }
            let (zMud, stMud, _) = PhaseFieldSolvers.solveFixedMuAM(
                model: model, zInit: zMudInit, alphaLower: [Double](repeating: 0.0, count: mesh.nNodes), mu: 1.60
            )
            let ptMud = ContinuationEngine.makeBranchPoint(
                model: model, w: zMud, mu: 1.60, state: stMud, tMu: 1.0, computeH1: false, trackedEigsCount: 6
            )
            #expect(ptMud.nNeg == 0)
            #expect(ptMud.extra.dE < -0.35)
            #expect(ptMud.extra.maxDamage > 0.95)
        }

        // 4. Rotated Ni (phi = 45 deg) on square T^2 sized to L = sqrt(2) * lambda_thresh -> exact 45° diagonal crack!
        let lDiag = sqrt(2.0) * mapRot45.lambdaThreshold
        let mesh45 = QuadMesh2D(nx: 18, ny: 18, lx: lDiag, ly: lDiag, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let model45 = PhaseFieldFracture2DModel(
            material: cub05Rot45, pfKind: .at2, gc: 0.25, ell: ell, kRes: 1e-6,
            lam2: lam2, irreversible: false, loadingKind: .equibiaxial, notchKind: .none, mesh: mesh45
        )
        var opts45 = opts
        opts45.continuation.maxSteps = 120
        let tree45 = PhaseFieldSolvers.explore(model: model45, options: opts45)
        let diagStripe = tree45.branches.first { $0.label.contains("stripe +45°") }
        let diagSquare = tree45.branches.first { $0.label.contains("square 0°/90°") }
        #expect(diagStripe != nil && (diagStripe?.points.count ?? 0) >= 6)
        #expect(diagSquare != nil && (diagSquare?.points.count ?? 0) >= 6)
        if let ds = diagStripe, let pEnd = ds.points.last {
            let maxA = ds.points.map(\.extra.maxDamage).max() ?? 0.0
            let maxC = ds.points.map { $0.extra.maxField - $0.extra.minField }.max() ?? 0.0
            print(String(
                format: "[Rotated Ni phi=45° T^2] L=%.3f stripe+45°: %d pts stop=%@ endMu=%.3f endAmpS=%.3f maxAlpha=%.3f maxContrast=%.3f minDE=%.5f folds=%d",
                lDiag, ds.points.count, ds.stopReason, pEnd.mu, pEnd.ampS, maxA, maxC, ds.points.map(\.extra.dE).min() ?? 0.0, ds.folds.count
            ))
            #expect(maxA > 0.75)
        }
    }

    @Test("Quasi-Static MTM Hessian-Preconditioned L-BFGS + Augmented Lagrangian (parallel gradient, Cholesky, AT1 irreversible, 48x48 cubic T^2)")
    func testPreconditionedLBFGSAndAugmentedLagrangian() {
        // 1. Exact agreement of multi-core parallel evalEnergyAndGradient vs serial evalState on 32x32 (1024 elems -> parallel path!)
        let matCub = ElasticMaterial2D(youngE: 1.0, planeKind: .planeStress, split: .cubic, cubicTextureF: 0.5, cubicAngleDeg: 45.0)
        let mesh32 = QuadMesh2D(nx: 32, ny: 32, lx: 1.31, ly: 1.31, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let model32 = PhaseFieldFracture2DModel(
            material: matCub, pfKind: .at2, gc: 0.25, ell: 0.05, kRes: 1e-6,
            lam2: 0.85, irreversible: true, loadingKind: .equibiaxial, notchKind: .none, mesh: mesh32
        )
        var zTest = model32.homogeneousState(mu: 1.2)
        for i in 0..<mesh32.nFree {
            zTest[i] += 0.05 * sin(Double(i + 1) * 0.37)
        }
        let stRef = model32.evalState(wFree: zTest, mu: 1.2, needJac: false)
        let gPar = model32.evalEnergyAndGradient(zFree: zTest, mu: 1.2)
        #expect(stRef.valid && gPar.valid)
        #expect(abs(stRef.energy - gPar.energy) < 1e-13)
        #expect(abs(stRef.force - gPar.force) < 1e-13)
        var maxGradDiff = 0.0
        for i in 0..<mesh32.nFree {
            maxGradDiff = max(maxGradDiff, abs(stRef.residual[i] - gPar.gradient[i]))
        }
        #expect(maxGradDiff < 1e-13)

        // 2. Exact SparseCholeskyFactor + MTM half-factor identity verification:
        //    (a) A * xChol == rhs,  (b) M^(-T) * (M^(-1) * rhs) == A^(-1) * rhs,  (c) exact adjoint <z, M^(-1)g> == <M^(-T)z, g>
        let (kU0, hA0) = model32.assembleBlockSPDPreconditioner(zFree: zTest, mu: 1.2, undamaged: true)
        let cholU = SparseCholeskyFactor(matrix: kU0)
        let cholA = SparseCholeskyFactor(matrix: hA0)
        #expect(cholU.isCholeskyActive && cholA.isCholeskyActive)
        let rhsA = (0..<mesh32.nNodes).map { cos(Double($0) * 0.23) }
        let zRand = (0..<mesh32.nNodes).map { sin(Double($0) * 0.41) }
        let xChol = cholA.solve(rhsA)
        let axChol = hA0.matVec(xChol)
        var maxCholErr = 0.0
        for i in 0..<rhsA.count { maxCholErr = max(maxCholErr, abs(axChol[i] - rhsA[i])) }
        #expect(maxCholErr < 1e-11)

        let halfG = cholA.applyHalfInverse(rhsA)
        let xFromHalves = cholA.applyHalfInverseTranspose(halfG)
        var maxHalfErr = 0.0
        for i in 0..<rhsA.count { maxHalfErr = max(maxHalfErr, abs(xFromHalves[i] - xChol[i])) }
        #expect(maxHalfErr < 1e-10)
        let halfTZ = cholA.applyHalfInverseTranspose(zRand)
        var adjL = 0.0, adjR = 0.0
        for i in 0..<rhsA.count {
            adjL += zRand[i] * halfG[i]
            adjR += halfTZ[i] * rhsA[i]
        }
        #expect(abs(adjL - adjR) < 1e-11 * max(1.0, abs(adjL)))

        // 3. Irreversible AT1 Amor + edge notch with BOTH backends (Native & Wolfe MTM when present) and BOTH preconditioners
        let matAmor = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStrain, split: .amor)
        let meshNotch = QuadMesh2D(nx: 20, ny: 12, lx: 1.0, ly: 0.6, bcX: .dirichlet, bcY: .natural, pinRigidModes: false)
        let modelAmor = PhaseFieldFracture2DModel(
            material: matAmor, pfKind: .at1, gc: 0.4, ell: 0.07, kRes: 1e-6,
            lam2: .infinity, irreversible: true, loadingKind: .uniaxialStrain, notchKind: .edgeNotch, mesh: meshNotch
        )
        var configs: [(PhaseFieldLBFGSBackend, PhaseFieldPreconditionerKind)] = [
            (.nativeSwift, .fixedUndamagedMTM),
            (.nativeSwift, .adaptiveBlockSPD)
        ]
        if PhaseFieldLBFGSBackend.isWolfeBackendAvailable {
            configs.append((.wolfeMTM, .fixedUndamagedMTM))
            configs.append((.wolfeMTM, .adaptiveBlockSPD))
        }
        for (backend, pKind) in configs {
            let opts = PhaseFieldLBFGSOptions(
                muMin: 0.0, muMax: 2.0, nLoadSteps: 18, backend: backend, preconditioner: pKind,
                historyM: 15, maxLBFGSIters: 250, gradTol: 1e-5, alMaxOuter: 6, alConstraintTol: 1e-4,
                noiseAmplitude: 0.0, noiseSeed: 1, computeStability: false
            )
            let (tree, stats) = PhaseFieldLBFGSSolver.runQuasiStatic(model: modelAmor, options: opts)
            #expect(tree.trivialSamples.isEmpty) // notched mesh has no exact homogeneous branch
            #expect(tree.branches.count == 1)
            let pts = tree.branches[0].points
            #expect(pts.count >= 10)
            #expect(pts.allSatisfy { $0.nNeg == -1 && !$0.kappaRaw.isFinite }) // unchecked stability sentinel
            // Strict nodal irreversibility alpha^(k+1) >= alpha^(k) and bounds [0, 1]
            for k in 0..<(pts.count - 1) {
                for da in meshNotch.alphaNodeToCoupled {
                    #expect(pts[k + 1].w[da] >= pts[k].w[da] - 1e-11)
                    #expect(pts[k + 1].w[da] >= -1e-11 && pts[k + 1].w[da] <= 1.0 + 1e-11)
                }
            }
            let g0 = pts.first!.extra.crackLength
            let g1 = pts.last!.extra.crackLength
            print(String(
                format: "[%@ · AT1 Amor %@] steps=%d iters=%d refreshes=%d maxViol=%.2e Gamma=%.3f->%.3f elapsed=%.2fs",
                backend.rawValue, pKind.rawValue, stats.totalLoadSteps, stats.totalLBFGSIters, stats.preconditionerRefreshes,
                stats.maxConstraintViolation, g0, g1, stats.elapsedSeconds
            ))
            #expect(g1 > g0 + 0.05)
        }

        // Verify irreversible active-set stability evaluation with preStepAlphaLower (must not lock all alpha DOFs)
        let optsStab = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 1.6, nLoadSteps: 8, backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 15, maxLBFGSIters: 220, gradTol: 1e-5, alMaxOuter: 6, alConstraintTol: 1e-4,
            noiseAmplitude: 0.0, noiseSeed: 1, computeStability: true
        )
        let (treeStab, _) = PhaseFieldLBFGSSolver.runQuasiStatic(model: modelAmor, options: optsStab)
        let ptsStab = treeStab.branches[0].points
        #expect(!ptsStab.isEmpty)
        #expect(ptsStab.allSatisfy { $0.nNeg >= 0 })
        #expect(ptsStab.last!.nNeg == 0)
        #expect(ptsStab.last!.kappaRaw.isFinite && ptsStab.last!.kappaRaw > 0.0)

        // 4. Large-scale 48x48 (6,912 DOFs!) defect-free rotated Ni (phi=45°, f=0.5) on T^2: Native vs Wolfe (MTM)!
        let mesh48 = QuadMesh2D(nx: 48, ny: 48, lx: 1.31, ly: 1.31, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let model48 = PhaseFieldFracture2DModel(
            material: matCub, pfKind: .at2, gc: 0.25, ell: 0.05, kRes: 1e-6,
            lam2: 0.85, irreversible: true, loadingKind: .equibiaxial, notchKind: .none, mesh: mesh48
        )
        var backends48: [PhaseFieldLBFGSBackend] = [.nativeSwift]
        if PhaseFieldLBFGSBackend.isWolfeBackendAvailable {
            backends48.append(.wolfeMTM)
        }
        for backend in backends48 {
            let opts48 = PhaseFieldLBFGSOptions(
                muMin: 0.7, muMax: 1.9, nLoadSteps: 16, backend: backend, preconditioner: .adaptiveBlockSPD,
                historyM: 15, maxLBFGSIters: 240, gradTol: 5e-5, alMaxOuter: 5, alConstraintTol: 1e-4,
                noiseAmplitude: 0.015, noiseSeed: 42, computeStability: false
            )
            let (tree48, stats48) = PhaseFieldLBFGSSolver.runQuasiStatic(model: model48, options: opts48)
            let pts48 = tree48.branches[0].points
            let maxA48 = pts48.map(\.extra.maxDamage).max() ?? 0.0
            let maxC48 = pts48.map { $0.extra.maxField - $0.extra.minField }.max() ?? 0.0
            print(String(
                format: "[%@ 48x48 Ni phi=45° T^2 (6912 DOFs)] steps=%d iters=%d refreshes=%d maxAlpha=%.3f maxContrast=%.3f elapsed=%.2fs",
                backend.rawValue, stats48.totalLoadSteps, stats48.totalLBFGSIters, stats48.preconditionerRefreshes, maxA48, maxC48, stats48.elapsedSeconds
            ))
            #expect(maxA48 > 0.90)
            #expect(maxC48 > 0.45)
        }
    }

    @Test("Isoparametric jittered non-uniform Q1 quads: exact T^2 area conservation, zero-patch-test error, FD derivatives, parallel gradient & periodic seams")
    func testIsoparametricJitteredQuadMesh() {
        // 1. Doubly-periodic T^2 mesh with 20% jitter
        let meshT2 = QuadMesh2D(
            nx: 6, ny: 5, lx: 1.2, ly: 0.9,
            bcX: .periodic, bcY: .periodic, pinRigidModes: false,
            meshJitter: 0.20, meshJitterSeed: 98765
        )
        #expect(meshT2.meshJitter == 0.20)
        // Exact area conservation on T^2
        let areaSum = meshT2.nodalAreaWeights.reduce(0.0, +)
        #expect(abs(areaSum - 1.0) < 1e-13)
        // Verify nodes actually moved (non-uniform)
        let maxW = meshT2.nodalAreaWeights.max() ?? 0.0
        let minW = meshT2.nodalAreaWeights.min() ?? 0.0
        #expect(maxW - minW > 1e-3)
        // Point-inversion reflection disabled on jittered mesh
        #expect(meshT2.reflect([Double](repeating: 0.0, count: meshT2.nFree)) == nil)

        // 2. Patch test: homogeneous state z_hom(mu) must be an exact equilibrium on distorted quads (||R||_inf < 1e-13)!
        let mat = ElasticMaterial2D(youngE: 1.3, poissonNu: 0.27, planeKind: .planeStress, split: .cubic, cubicTextureF: 0.6, cubicAngleDeg: 22.0)
        let model = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.35, ell: 0.08, kRes: 1e-6,
            lam2: 0.85, irreversible: false, loadingKind: .equibiaxial, notchKind: .none, mesh: meshT2
        )
        let mu0 = 1.15
        let zHom = model.homogeneousState(mu: mu0)
        let stHom = model.evalState(wFree: zHom, mu: mu0, needJac: true)
        #expect(stHom.valid)
        #expect(abs(stHom.energy - model.homogeneousEnergy(mu: mu0)) < 1e-13)
        let maxHomRes = stHom.residual.map { abs($0) }.max() ?? 1.0
        #expect(maxHomRes < 1e-13)

        // 3. Exact coupled FD verification of R, K, R_mu, and sigma on distorted T^2 mesh at a non-trivial state
        var z = zHom
        for i in 0..<meshT2.nFree {
            z[i] += 0.06 * sin(Double(i + 1) * 0.71)
        }
        let st0 = model.evalState(wFree: z, mu: mu0, needJac: true)
        #expect(st0.valid)
        guard case .sparse(let kSparse) = st0.stiffness, let rMu = st0.residualMu else {
            Issue.record("Missing sparse Jacobian on jittered mesh")
            return
        }
        let eps = 1e-6
        // Verify sigma = dE/dmu and R_mu = dR/dmu
        let stMuP = model.evalState(wFree: z, mu: mu0 + eps, needJac: false)
        let stMuM = model.evalState(wFree: z, mu: mu0 - eps, needJac: false)
        let fdSigma = (stMuP.energy - stMuM.energy) / (2.0 * eps)
        #expect(abs(st0.force - fdSigma) < 1e-7)
        var maxRMuErr = 0.0
        for i in 0..<meshT2.nFree {
            let fd = (stMuP.residual[i] - stMuM.residual[i]) / (2.0 * eps)
            maxRMuErr = max(maxRMuErr, abs(rMu[i] - fd))
        }
        #expect(maxRMuErr < 1e-7)

        // Verify R = dE/dz and K*v = dR/dz * v along a random direction
        var dir = (0..<meshT2.nFree).map { cos(Double($0 + 1) * 1.13) }
        let dnrm = sqrt(dir.reduce(0.0) { $0 + $1 * $1 })
        for i in 0..<dir.count { dir[i] /= dnrm }
        var zP = z, zM = z
        for i in 0..<meshT2.nFree {
            zP[i] += eps * dir[i]
            zM[i] -= eps * dir[i]
        }
        let stP = model.evalState(wFree: zP, mu: mu0, needJac: false)
        let stM = model.evalState(wFree: zM, mu: mu0, needJac: false)
        let fdDE = (stP.energy - stM.energy) / (2.0 * eps)
        var dotR = 0.0
        for i in 0..<meshT2.nFree { dotR += st0.residual[i] * dir[i] }
        #expect(abs(dotR - fdDE) < 1e-7)

        let kv = kSparse.matVec(dir)
        var maxKDirErr = 0.0
        for i in 0..<meshT2.nFree {
            let fd = (stP.residual[i] - stM.residual[i]) / (2.0 * eps)
            maxKDirErr = max(maxKDirErr, abs(kv[i] - fd))
        }
        #expect(maxKDirErr < 1e-7)

        // 4. Snapshot periodic seam wrapping on distorted T^2 mesh
        let snap = model.fieldSnapshot2D(zFree: z, mu: mu0)
        #expect(snap.vertexX != nil && snap.vertexY != nil)
        if let vx = snap.vertexX, let vy = snap.vertexY {
            let gnx = snap.gridNx, gny = snap.gridNy
            for iy in 0..<gny {
                #expect(abs((vx[iy * gnx + meshT2.nx] - vx[iy * gnx]) - meshT2.lx) < 1e-13)
                #expect(abs(vy[iy * gnx + meshT2.nx] - vy[iy * gnx]) < 1e-13)
            }
            for ix in 0..<gnx {
                #expect(abs(vx[meshT2.ny * gnx + ix] - vx[ix]) < 1e-13)
                #expect(abs((vy[meshT2.ny * gnx + ix] - vy[ix]) - meshT2.ly) < 1e-13)
            }
        }

        // 5. Parallel evalEnergyAndGradient parity on 24x24 jittered mesh (576 elems >= 512 parallel threshold)
        //    plus non-periodic boundary edge pinning check
        let meshDir = QuadMesh2D(
            nx: 24, ny: 24, lx: 1.0, ly: 0.8,
            bcX: .dirichlet, bcY: .natural, pinRigidModes: false,
            meshJitter: 0.22, meshJitterSeed: 54321
        )
        #expect(abs(meshDir.nodalAreaWeights.reduce(0.0, +) - 1.0) < 1e-13)
        let modelDir = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStrain, split: .amor),
            pfKind: .at1, gc: 0.4, ell: 0.06, kRes: 1e-6,
            lam2: .infinity, irreversible: true, loadingKind: .uniaxialStrain, notchKind: .edgeNotch, mesh: meshDir
        )
        var zDir = [Double](repeating: 0.0, count: meshDir.nFree)
        for i in 0..<meshDir.nFree { zDir[i] = 0.04 * sin(Double(i + 1) * 0.29) }
        let stDir = modelDir.evalState(wFree: zDir, mu: 1.0, needJac: false)
        let gDir = modelDir.evalEnergyAndGradient(zFree: zDir, mu: 1.0)
        #expect(stDir.valid && gDir.valid)
        #expect(abs(stDir.energy - gDir.energy) < 1e-13)
        #expect(abs(stDir.force - gDir.force) < 1e-13)
        var maxParErr = 0.0
        for i in 0..<meshDir.nFree { maxParErr = max(maxParErr, abs(stDir.residual[i] - gDir.gradient[i])) }
        #expect(maxParErr < 1e-13)

        // 6. Verify Goldstone/symmetry guards on jittered periodic mesh & LaTeX escaping for 2D labels
        #expect(!model.supportsGoldstoneTranslation)
        #expect(meshT2.periodicMultiplicityCap == 1)
        #expect(model.decomposeDegenerateKernel([[Double](repeating: 0.0, count: meshT2.nFree), [Double](repeating: 0.0, count: meshT2.nFree)]) == nil)

        var dummyTree = BifurcationTree()
        dummyTree.branches.append(Branch(label: "AT1 Irreversible (α̇ ≥ 0) + stripe 45°", depth: 1, modeN: 1, sign: 1, muStart: 0.0))
        let tex = BranchExporter.exportLaTeXSummary(tree: dummyTree)
        #expect(tex.contains("$\\dot{\\alpha}$"))
        #expect(tex.contains("$\\ge$"))
        #expect(tex.contains("$^\\circ$"))
    }

    @Test("Unilateral irreversible stability limit (ε̄_s > ε̄_b), discrete Q1 conic second variation F_2[δα] & Eq. 14 crack-set mode")
    func testUnilateralIrreversibleStabilityAndCrackSetMode() {
        // 1. Continuum reversible vs irreversible unilateral stability analysis on Winkler substrate
        let matIso = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let tStart = Date()
        let mapRev = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: matIso, pfKind: .at2, gc: 0.25, ell: 0.055, kRes: 1e-6,
            kFound: 1.0 / (0.65 * 0.65), e0: (1.0, 0.0, 0.0),
            overdrive: 0.025, gridN: 57, irreversible: false
        )
        let mapIrrev = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: matIso, pfKind: .at2, gc: 0.25, ell: 0.055, kRes: 1e-6,
            kFound: 1.0 / (0.65 * 0.65), e0: (1.0, 0.0, 0.0),
            overdrive: 0.025, gridN: 57, irreversible: true
        )
        let elapsedStab = Date().timeIntervalSince(tStart)
        #expect(mapRev.isValid && mapIrrev.isValid)
        #expect(!mapRev.irreversible && !mapRev.muUnilateral.isFinite)
        #expect(mapIrrev.irreversible)
        #expect(abs(mapIrrev.muThreshold - mapRev.muThreshold) < 1e-12)
        #expect(mapIrrev.muUnilateral.isFinite)
        #expect(mapIrrev.muUnilateral > mapIrrev.muThreshold * 1.05)
        #expect(mapIrrev.widthUnilateral.isFinite && mapIrrev.widthUnilateral > 0.0)
        #expect(elapsedStab < 1.0)

        let matCub = ElasticMaterial2D(youngE: 1.0, planeKind: .planeStress, split: .cubic, cubicTextureF: 0.5, cubicAngleDeg: 0.0)
        let mapCub = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: matCub, pfKind: .at2, gc: 0.25, ell: 0.05, kRes: 1e-6,
            kFound: 1.0 / (0.85 * 0.85), e0: (1.0, 1.0, 0.0),
            overdrive: 0.025, gridN: 57, irreversible: true
        )
        #expect(mapCub.isValid && mapCub.muUnilateral.isFinite && mapCub.muUnilateral > mapCub.muThreshold * 1.05)
        print(String(
            format: "[Unilateral Irrev Stability] Iso: eps_b=%.4f eps_s=%.4f w_s=%.3f (dt=%.3fs) | Cubic f=0.5: eps_b=%.4f eps_s=%.4f",
            mapIrrev.muThreshold, mapIrrev.muUnilateral, mapIrrev.widthUnilateral, elapsedStab * 0.5,
            mapCub.muThreshold, mapCub.muUnilateral
        ))

        // 2. Direct discrete 32x32 T^2 Q1 Schur conic minimization F_2^{Q1}[da] with da >= 0
        let lam2Box = 0.85
        let ellBox = 0.08
        let mapRefBox = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: matIso, pfKind: .at2, gc: 0.25, ell: ellBox, kRes: 1e-6,
            kFound: 1.0 / (lam2Box * lam2Box), e0: (1.0, 0.0, 0.0),
            overdrive: 0.025, gridN: 33, irreversible: true
        )
        let boxL = 1.5 * mapRefBox.lambdaThreshold
        let mapBox = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: matIso, pfKind: .at2, gc: 0.25, ell: ellBox, kRes: 1e-6,
            kFound: 1.0 / (lam2Box * lam2Box), e0: (1.0, 0.0, 0.0),
            overdrive: 0.025, gridN: 33, irreversible: true, domainSize: (boxL, boxL)
        )
        #expect(mapBox.muUnilateral.isFinite && mapBox.muUnilateral > mapBox.muThreshold * 1.03)

        let meshBox = QuadMesh2D(nx: 32, ny: 32, lx: boxL, ly: boxL, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let modelBox = PhaseFieldFracture2DModel(
            material: matIso, pfKind: .at2, gc: 0.25, ell: ellBox, kRes: 1e-6,
            lam2: lam2Box, irreversible: true, loadingKind: .uniaxialStrain, notchKind: .none, mesh: meshBox
        )

        func minDiscreteQ1Conic(mu: Double) -> (nNegUnconstrained: Int, minCone: Double, bestDa: [Double], bestDu: [Double], homEnergy: Double) {
            let zHom = modelBox.homogeneousState(mu: mu)
            let st = modelBox.evalState(wFree: zHom, mu: mu, needJac: true)
            guard st.valid, case .sparse(let kFull) = st.stiffness else {
                return (-1, .nan, [], [], .nan)
            }
            let nNeg = AccelerateLA.countNegativeEigenvalues(.sparse(kFull)) ?? -1
            let zeroU = [Double](repeating: 0.0, count: meshBox.nFreeU)
            let aHom = [Double](repeating: modelBox.homogeneousAlpha(mu: mu), count: meshBox.nNodes)
            let (_, kU, _) = modelBox.evalDisplacementSubproblem(uSub: zeroU, alphaNodes: aHom, mu: mu)
            let cholU = SparseCholeskyFactor(matrix: kU)
            let nScale = Double(meshBox.nNodes)

            func applySQ1(_ da: [Double]) -> (sDa: [Double], du: [Double]) {
                var zA = [Double](repeating: 0.0, count: meshBox.nFree)
                for nd in 0..<meshBox.nNodes {
                    zA[meshBox.alphaNodeToCoupled[nd]] = da[nd]
                }
                let kz = kFull.matVec(zA)
                var rhsU = [Double](repeating: 0.0, count: meshBox.nFreeU)
                for iu in 0..<meshBox.nFreeU {
                    rhsU[iu] = kz[meshBox.uSubToCoupled[iu]]
                }
                let du = cholU.solve(rhsU)
                var zFullVec = zA
                for iu in 0..<meshBox.nFreeU {
                    zFullVec[meshBox.uSubToCoupled[iu]] = -du[iu]
                }
                let kTotal = kFull.matVec(zFullVec)
                var sDa = [Double](repeating: 0.0, count: meshBox.nNodes)
                for nd in 0..<meshBox.nNodes {
                    sDa[nd] = nScale * kTotal[meshBox.alphaNodeToCoupled[nd]]
                }
                return (sDa, du)
            }

            // Three localized non-negative seeds (X1-band, 2D Gaussian spot, rectified cosine)
            var seedBand = [Double](repeating: 0.0, count: meshBox.nNodes)
            var seedSpot = [Double](repeating: 0.0, count: meshBox.nNodes)
            var seedRectCos = [Double](repeating: 0.0, count: meshBox.nNodes)
            let w0 = 1.8 * ellBox
            let qC = (2.0 * Double.pi) / max(1e-4, mapRefBox.lambdaThreshold)
            for nd in 0..<meshBox.nNodes {
                let dx = meshBox.nodeX[nd] - 0.5 * boxL
                let dy = meshBox.nodeY[nd] - 0.5 * boxL
                seedBand[nd] = exp(-0.5 * (dx * dx) / (w0 * w0))
                seedSpot[nd] = exp(-0.5 * (dx * dx + dy * dy) / (w0 * w0))
                seedRectCos[nd] = max(0.0, cos(qC * dx))
            }

            var maxDiag = 1e-12
            for nd in 0..<meshBox.nNodes {
                maxDiag = max(maxDiag, abs(kFull.diagonal(meshBox.alphaNodeToCoupled[nd])))
            }
            let sBound = 2.5 * nScale * maxDiag

            let coneRes = PhaseFieldStabilityAnalyzer.minimizeConicRayleigh(
                n: meshBox.nNodes,
                sMax: sBound,
                maxIters: 60,
                kktTol: 1e-8,
                seeds: [seedBand, seedSpot, seedRectCos]
            ) { da in
                applySQ1(da).sDa
            }
            let (_, bestDu) = applySQ1(coneRes.mode)
            return (nNeg, coneRes.lambda, coneRes.mode, bestDu, st.energy)
        }

        // Inside metastable window (eps_b < muMid < eps_s): unconstrained Hessian ALREADY indefinite,
        // yet EVERY non-negative da >= 0 strictly raises the energy!
        let muMid = 0.5 * (mapBox.muThreshold + mapBox.muUnilateral)
        let resMid = minDiscreteQ1Conic(mu: muMid)
        #expect(resMid.nNegUnconstrained >= 2)
        #expect(resMid.minCone > 1e-3)

        // Above unilateral threshold (muAbove > eps_s): admits non-negative da >= 0 with F_2^{Q1}[da] < 0,
        // and nonlinear FEM energy drops strictly along (-du_*, da_*)!
        let muAbove = mapBox.muUnilateral * 1.06
        let resAbove = minDiscreteQ1Conic(mu: muAbove)
        #expect(resAbove.minCone < -1e-3)
        var zPert = modelBox.homogeneousState(mu: muAbove)
        let epsStep = 1e-3
        for iu in 0..<meshBox.nFreeU {
            zPert[meshBox.uSubToCoupled[iu]] -= epsStep * resAbove.bestDu[iu]
        }
        for nd in 0..<meshBox.nNodes {
            #expect(resAbove.bestDa[nd] >= 0.0)
            zPert[meshBox.alphaNodeToCoupled[nd]] += epsStep * resAbove.bestDa[nd]
        }
        let stPert = modelBox.evalState(wFree: zPert, mu: muAbove, needJac: false)
        #expect(stPert.valid && stPert.energy < resAbove.homEnergy)
        print(String(
            format: "[Discrete Q1 Conic F_2] boxL=%.3f | mid=%.4f: nNeg=%d minCone=%.3e (>0!) | above=%.4f: minCone=%.3e dE=%.3e (<0!)",
            boxL, muMid, resMid.nNegUnconstrained, resMid.minCone, muAbove, resAbove.minCone, stPert.energy - resAbove.homEnergy
        ))

        // 3. Eq. 14 Crack-Set Irreversibility Mode (alpha >= 0.95): locks fully cracked nodes while letting
        //    uncracked cell interiors elastically unload below alpha_hom(mu)!
        let meshEq14 = QuadMesh2D(nx: 20, ny: 20, lx: 1.31, ly: 1.31, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let modelEq14 = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, planeKind: .planeStress, split: .cubic, cubicTextureF: 0.5, cubicAngleDeg: 45.0),
            pfKind: .at2, gc: 0.25, ell: 0.05, kRes: 1e-6, lam2: 0.85,
            irreversible: true, irreversibilityMode: .crackSetThreshold, crackLockThreshold: 0.95,
            loadingKind: .equibiaxial, notchKind: .none, mesh: meshEq14
        )
        let optsEq14 = PhaseFieldLBFGSOptions(
            muMin: 0.9, muMax: 2.0, nLoadSteps: 14, backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 15, maxLBFGSIters: 240, gradTol: 5e-5, alMaxOuter: 5, alConstraintTol: 1e-4,
            noiseAmplitude: 0.025, noiseSeed: 42, computeStability: false
        )
        let (treeEq14, _) = PhaseFieldLBFGSSolver.runQuasiStatic(model: modelEq14, options: optsEq14)
        let ptsEq14 = treeEq14.branches[0].points
        #expect(ptsEq14.count >= 8)
        let lastEq14 = ptsEq14.last!
        #expect(lastEq14.extra.maxDamage > 0.95)
        // Crack-set persistence once >= 0.95
        for k in 0..<(ptsEq14.count - 1) {
            for da in meshEq14.alphaNodeToCoupled where ptsEq14[k].w[da] >= 0.95 {
                #expect(ptsEq14[k + 1].w[da] >= 0.95 - 1e-6)
            }
        }
        // Cell interiors unload elastically below homogeneous damage alpha_hom(mu)
        let aHomEnd = modelEq14.homogeneousAlpha(mu: lastEq14.mu)
        #expect(lastEq14.extra.minField < aHomEnd - 0.05)
    }

    @Test("AT1 always-irreversible enforcement, Pham-Marigo finite-domain regimes & stiff-substrate restabilization")
    func testAT1AlwaysIrreversibleAndPhamMarigoRegimes() {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.0, planeKind: .planeStress, split: .isotropic)
        let gc = 0.5
        let ell = 0.08
        let e0 = (1.0, 0.0, 0.0)
        // Exact mu_e = sqrt(3*Gc / (16*ell*0.5)) = sqrt(1.5 / 0.64) = 1.530931089...
        let exactMuE = sqrt((3.0 * gc) / (16.0 * ell * 0.5))
        let lB = Double.pi * sqrt(2.0 / 3.0) * ell
        let lS = (4.0 / 3.0) * lB

        // 1. Short bar (Lx = 0.14 < L_b = 0.2052): mu_e < mu_b(L) < mu_s(L) = (4/3) mu_b(L)
        // Also pass irreversible: false to confirm AT1 always forces irreversible == true.
        let mapShort = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: mat, pfKind: .at1, gc: gc, ell: ell, kRes: 1e-6, kFound: 0.0,
            e0: e0, overdrive: 0.03, gridN: 45, irreversible: false,
            finiteDomain: (lx: 0.14, ly: 0.10, bcX: .dirichlet, bcY: .natural)
        )
        #expect(mapShort.isValid)
        #expect(mapShort.irreversible == true)
        #expect(abs(mapShort.muElasticThreshold - exactMuE) < 1e-10)
        let expectedMuBShort = (lB / 0.14) * exactMuE
        let expectedMuSShort = (4.0 / 3.0) * expectedMuBShort
        #expect(abs(mapShort.muThreshold - expectedMuBShort) / expectedMuBShort < 2e-3)
        #expect(mapShort.muUnilateral.isFinite)
        #expect(mapShort.muUnilateral > 1.25 * mapShort.muThreshold)
        #expect(abs(mapShort.muUnilateral - expectedMuSShort) / expectedMuSShort < 0.025)

        // 2. Intermediate bar (L_b < Lx = 0.23 < L_s = 0.2736): mu_b = mu_e < mu_s(L) = (L_s / Lx) * mu_e
        let mapInter = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: mat, pfKind: .at1, gc: gc, ell: ell, kRes: 1e-6, kFound: 0.0,
            e0: e0, overdrive: 0.03, gridN: 45, irreversible: false,
            finiteDomain: (lx: 0.23, ly: 0.10, bcX: .dirichlet, bcY: .natural)
        )
        #expect(mapInter.isValid)
        #expect(abs(mapInter.muThreshold - exactMuE) / exactMuE < 2e-3)
        let expectedMuSInter = (lS / 0.23) * exactMuE
        #expect(mapInter.muUnilateral > 1.12 * mapInter.muThreshold)
        #expect(abs(mapInter.muUnilateral - expectedMuSInter) / expectedMuSInter < 0.025)

        // 3. Long bar (Lx = 1.0 >> L_s): immediate unilateral snap-through mu_b = mu_s = mu_e
        let mapLong = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: mat, pfKind: .at1, gc: gc, ell: ell, kRes: 1e-6, kFound: 0.0,
            e0: e0, overdrive: 0.03, gridN: 45, irreversible: false,
            finiteDomain: (lx: 1.0, ly: 0.40, bcX: .dirichlet, bcY: .natural)
        )
        #expect(mapLong.isValid)
        #expect(abs(mapLong.muThreshold - exactMuE) / exactMuE < 2e-3)
        #expect(abs(mapLong.muUnilateral - exactMuE) / exactMuE < 0.015)

        // 4. Stiff Winkler substrate near AT1 ceiling (beta = 2 * ell^2 * k_s / E = 0.96 -> k_s = 75.0)
        // High strain restabilizes S(q) for mu >= mu_e / sqrt(0.96) = 1.0206 * mu_e;
        // verify muEval clamps into the unstable pocket so maxGrowthRate > 0 and muUnilateral == .infinity!
        let mapStiff = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: mat, pfKind: .at1, gc: gc, ell: ell, kRes: 1e-6, kFound: 75.0,
            e0: e0, overdrive: 0.03, gridN: 45, irreversible: false
        )
        #expect(mapStiff.isValid)
        #expect(mapStiff.irreversible == true)
        #expect(abs(mapStiff.muThreshold - exactMuE) / exactMuE < 2e-3)
        #expect(mapStiff.muUnilateral == .infinity)
        #expect(mapStiff.maxGrowthRate > 0.0)
    }

    @Test("Per-step & on-demand discrete Q1 conic stability (metastable window, AT1 KKT cone lock & jittered mesh)")
    func testPerStepAndOnDemandDiscreteConicStability() {
        let matIso = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let ellBox = 0.08
        let lam2Box = 1.0
        let mapRef = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: matIso, pfKind: .at2, gc: 0.25, ell: ellBox, kRes: 1e-6,
            kFound: 1.0 / (lam2Box * lam2Box), e0: (1.0, 0.0, 0.0),
            overdrive: 0.025, gridN: 33, irreversible: true
        )
        let boxL = 1.5 * mapRef.lambdaThreshold
        let mapBox = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: matIso, pfKind: .at2, gc: 0.25, ell: ellBox, kRes: 1e-6,
            kFound: 1.0 / (lam2Box * lam2Box), e0: (1.0, 0.0, 0.0),
            overdrive: 0.025, gridN: 33, irreversible: true, domainSize: (boxL, boxL)
        )
        let muMid = 0.5 * (mapBox.muThreshold + mapBox.muUnilateral)
        let muAbove = mapBox.muUnilateral * 1.08

        // 1. Both uniform and jittered (15%) periodic meshes must pass the unilateral metastable window & snap-through check
        for jitter in [0.0, 0.15] {
            let mesh = QuadMesh2D(
                nx: 28, ny: 28, lx: boxL, ly: boxL,
                bcX: .periodic, bcY: .periodic, pinRigidModes: false, meshJitter: jitter
            )
            let model = PhaseFieldFracture2DModel(
                material: matIso, pfKind: .at2, gc: 0.25, ell: ellBox, kRes: 1e-6,
                lam2: lam2Box, irreversible: true, loadingKind: .uniaxialStrain, notchKind: .none, mesh: mesh
            )
            let zMid = model.homogeneousState(mu: muMid)
            let conicMid = model.evalDiscreteConicStability(zFree: zMid, mu: muMid)
            #expect(conicMid.nNegUnconstrained >= 2)
            #expect(conicMid.isUnilaterallyStable == true)
            #expect(conicMid.lambdaCone > 1e-3)

            let zAbove = model.homogeneousState(mu: muAbove)
            let conicAbove = model.evalDiscreteConicStability(zFree: zAbove, mu: muAbove)
            #expect(conicAbove.isUnilaterallyStable == false)
            #expect(conicAbove.lambdaCone < -1e-3)
            #expect(conicAbove.modeDeltaAlpha.allSatisfy { $0 >= -1e-12 })

            // Display grid mapping for conic mode preview has expected (nx+1)*(ny+1) dimensions and non-negativity
            let dispGrid = model.extractAlphaDisplayGrid(conicAbove.modeDeltaAlpha)
            #expect(dispGrid.count == (mesh.nx + 1) * (mesh.ny + 1))
            #expect(dispGrid.allSatisfy { $0 >= -1e-12 })

            // Stepping along coupled (du*, da*) strictly reduces FEM energy
            let stHom = model.evalState(wFree: zAbove, mu: muAbove, needJac: false)
            let zPert = zip(zAbove, conicAbove.modeCoupled).map { $0 + 1e-3 * $1 }
            let stPert = model.evalState(wFree: zPert, mu: muAbove, needJac: false)
            #expect(stPert.valid && stPert.energy < stHom.energy)
        }

        // 2. AT1 below elasticThresholdMu (both 0.75 * mu_e and near-threshold 0.999 * mu_e):
        // KKT positivity locks entire damage cone (freeConeNodes == 0) with no premature sub-threshold unlock!
        let meshAT1 = QuadMesh2D(nx: 12, ny: 8, lx: 1.0, ly: 0.6, bcX: .dirichlet, bcY: .natural, pinRigidModes: false)
        let modelAT1 = PhaseFieldFracture2DModel(
            material: matIso, pfKind: .at1, gc: 0.5, ell: 0.08, kRes: 1e-6,
            lam2: .infinity, irreversible: true, loadingKind: .uniaxialStress, mesh: meshAT1
        )
        for frac in [0.75, 0.999] {
            let muLowAT1 = modelAT1.elasticThresholdMu * frac
            let conicLowAT1 = modelAT1.evalDiscreteConicStability(
                zFree: modelAT1.homogeneousState(mu: muLowAT1), mu: muLowAT1
            )
            #expect(conicLowAT1.freeConeNodes == 0)
            #expect(conicLowAT1.isUnilaterallyStable == true)
        }

        // 3. Per-step solver integration: under León Baldelli & Maurini Algorithm 2+3, irreversible PDAS
        // leaves the homogeneous branch as soon as incremental stability is lost (nNeg > 0 past eps_b)
        // onto a localized branch with strictly lower energy than homogeneous and zero negative eigenvalues.
        let meshSol = QuadMesh2D(nx: 18, ny: 18, lx: boxL, ly: boxL, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let modelSol = PhaseFieldFracture2DModel(
            material: matIso, pfKind: .at2, gc: 0.25, ell: ellBox, kRes: 1e-6,
            lam2: lam2Box, irreversible: true, loadingKind: .uniaxialStrain, notchKind: .none, mesh: meshSol
        )
        var opts = ExplorerOptions()
        opts.continuation.muMin = mapBox.muThreshold * 0.90
        opts.continuation.muMax = mapBox.muUnilateral * 1.25
        opts.continuation.dsInit = 0.06
        opts.continuation.maxSteps = 30
        opts.continuation.trackedEigsCount = 4
        let treeSol = PhaseFieldSolvers.explore(model: modelSol, options: opts)
        #expect(treeSol.branches.count == 1)
        let ptsSol = treeSol.branches[0].points
        let pastBifurc = ptsSol.filter { $0.mu > mapBox.muThreshold * 1.05 }
        #expect(!pastBifurc.isEmpty)
        for pt in pastBifurc where pt.nNeg >= 0 {
            #expect(pt.nNeg == 0)
        }
        let metaPts = ptsSol.filter { $0.mu > mapBox.muThreshold * 1.05 && $0.mu < mapBox.muUnilateral * 0.96 }
        #expect(!metaPts.isEmpty)
        for pt in metaPts {
            #expect((pt.extra.maxField - pt.extra.minField) > 0.15)
            #expect(pt.energy < modelSol.homogeneousEnergy(mu: pt.mu) - 1e-4)
        }
        let maxContrastAfter = ptsSol.map { $0.extra.maxField - $0.extra.minField }.max() ?? 0.0
        #expect(maxContrastAfter > 0.25)

        // 4. Crack-Set (alpha >= 0.95) bilateral AT2: no unilateral metastable barrier around alpha_0(mu_b) < 0.95
        let mapCrackSet = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: matIso, pfKind: .at2, gc: 0.25, ell: ellBox, kRes: 1e-6,
            kFound: 1.0 / (lam2Box * lam2Box), e0: (1.0, 0.0, 0.0),
            overdrive: 0.025, gridN: 33, irreversible: true,
            irreversibilityMode: .crackSetThreshold, crackLockThreshold: 0.95,
            domainSize: (boxL, boxL)
        )
        #expect(abs(mapCrackSet.muUnilateral - mapCrackSet.muThreshold) < 1e-9)
        let modelCrackSet = PhaseFieldFracture2DModel(
            material: matIso, pfKind: .at2, gc: 0.25, ell: ellBox, kRes: 1e-6,
            lam2: lam2Box, irreversible: true, irreversibilityMode: .crackSetThreshold,
            crackLockThreshold: 0.95, loadingKind: .uniaxialStrain, notchKind: .none, mesh: meshSol
        )
        let conicCS = modelCrackSet.evalDiscreteConicStability(
            zFree: modelCrackSet.homogeneousState(mu: muMid), mu: muMid
        )
        #expect(conicCS.isPurelyBilateral == true)
        #expect(conicCS.isUnilaterallyStable == false)
    }

    @Test("Exact uniform load-step fidelity across L-BFGS (>400 steps) and Irreversible PDAS")
    func testExactUniformLoadStepFidelity() {
        let matAmor = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStrain, split: .amor)
        let meshNotch = QuadMesh2D(nx: 14, ny: 8, lx: 1.0, ly: 0.6, bcX: .dirichlet, bcY: .natural, pinRigidModes: false)
        let modelAT1 = PhaseFieldFracture2DModel(
            material: matAmor, pfKind: .at1, gc: 0.4, ell: 0.08, kRes: 1e-6,
            lam2: .infinity, irreversible: true, loadingKind: .uniaxialStrain, notchKind: .edgeNotch, mesh: meshNotch
        )

        // 1. L-BFGS with nLoadSteps = 20 across brittle AT1 propagation: exact 20 increments (21 points), uniform dMu
        let muA = 0.0
        let muB = 2.0
        let nLBFGS = 20
        let optsLBFGS = PhaseFieldLBFGSOptions(
            muMin: muA, muMax: muB, nLoadSteps: nLBFGS, backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 12, maxLBFGSIters: 200, gradTol: 1e-5, alMaxOuter: 6, alConstraintTol: 1e-4,
            noiseAmplitude: 0.0, noiseSeed: 1, computeStability: false
        )
        let (treeLBFGS, statsLBFGS) = PhaseFieldLBFGSSolver.runQuasiStatic(model: modelAT1, options: optsLBFGS)
        let ptsLBFGS = treeLBFGS.branches[0].points
        #expect(statsLBFGS.totalLoadSteps == nLBFGS)
        #expect(ptsLBFGS.count == nLBFGS + 1)
        #expect(abs(ptsLBFGS.first!.mu - muA) < 1e-12)
        #expect(abs(ptsLBFGS.last!.mu - muB) < 1e-12)
        let expectedStep = (muB - muA) / Double(nLBFGS)
        for k in 0..<nLBFGS {
            #expect(abs((ptsLBFGS[k + 1].mu - ptsLBFGS[k].mu) - expectedStep) < 1e-12)
        }

        // 2. High-step count (>400 old cap): nLoadSteps = 450 on compact 6x6 mesh produces exact 450 steps / 451 points
        let meshSmall = QuadMesh2D(nx: 6, ny: 6, lx: 1.0, ly: 0.6, bcX: .dirichlet, bcY: .natural, pinRigidModes: false)
        let modelSmall = PhaseFieldFracture2DModel(
            material: matAmor, pfKind: .at1, gc: 0.4, ell: 0.12, kRes: 1e-6,
            lam2: .infinity, irreversible: true, loadingKind: .uniaxialStrain, notchKind: .none, mesh: meshSmall
        )
        let opts450 = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 1.8, nLoadSteps: 450, backend: .nativeSwift, preconditioner: .fixedUndamagedMTM,
            historyM: 10, maxLBFGSIters: 100, gradTol: 1e-5, alMaxOuter: 4, alConstraintTol: 1e-4,
            noiseAmplitude: 0.0, noiseSeed: 1, computeStability: false
        )
        let (tree450, stats450) = PhaseFieldLBFGSSolver.runQuasiStatic(model: modelSmall, options: opts450)
        #expect(stats450.totalLoadSteps == 450)
        #expect(tree450.branches[0].points.count == 451)

        // 3. Irreversible PDAS via ExplorerOptions.irreversibleLoadSteps = 15: exact 15 increments (16 points)
        var expOpts = ExplorerOptions()
        expOpts.continuation.muMin = 0.0
        expOpts.continuation.muMax = 1.8
        expOpts.irreversibleLoadSteps = 15
        let treePDAS = PhaseFieldSolvers.explore(model: modelAT1, options: expOpts)
        let ptsPDAS = treePDAS.branches[0].points
        #expect(ptsPDAS.count == 16)
        let expectedPDASStep = 1.8 / 15.0
        for k in 0..<15 {
            #expect(abs((ptsPDAS[k + 1].mu - ptsPDAS[k].mu) - expectedPDASStep) < 1e-12)
        }
    }

    @Test("Cubic Ni 2D energy-orthogonal no-tension split: 3 regimes, complementarity, FD tangents & f=0 limit")
    func testCubicNoTensionOrthogonalSplit() {
        let fVal = 0.5
        let phiDeg = 30.0
        let fdEps = 1e-7

        for planeKind in [PlaneElasticityKind.planeStress, PlaneElasticityKind.planeStrain] {
            let mat = ElasticMaterial2D(
                youngE: 1.4, poissonNu: 0.28875, planeKind: planeKind,
                split: .cubicNoTension, cubicTextureF: fVal, cubicAngleDeg: phiDeg
            )
            let matUnsplit = ElasticMaterial2D(
                youngE: 1.4, poissonNu: 0.28875, planeKind: planeKind,
                split: .cubic, cubicTextureF: fVal, cubicAngleDeg: phiDeg
            )
            #expect(abs(mat.zenerRatio - matUnsplit.zenerRatio) < 1e-12)

            // Check C * S == I_3
            let s0 = mat.cubicCompliance.matVec(mat.cubicVoigt.c00, mat.cubicVoigt.c01, mat.cubicVoigt.c02)
            #expect(abs(s0.0 - 1.0) < 1e-13 && abs(s0.1) < 1e-13 && abs(s0.2) < 1e-13)

            // 1. All-tension regime: psi- == 0, c- == 0
            for e in [(0.04, 0.025, 0.015), (0.03, 0.03, 0.0)] {
                let ev = mat.evaluate(e11: e.0, e22: e.1, g12: e.2)
                let evFull = matUnsplit.evaluate(e11: e.0, e22: e.1, g12: e.2)
                #expect(ev.psiMinus == 0.0)
                #expect(abs(ev.psiPlus - evFull.psiPlus) < 1e-14)
                #expect(ev.sigMinus == (0.0, 0.0, 0.0))
                #expect(ev.cMinus == .zero)
                #expect(ev.cPlus == mat.cubicVoigt)
            }

            // 2. All-compression regime: psi+ == 0, c+ == 0
            for e in [(-0.04, -0.03, 0.01), (-0.05, -0.05, 0.0)] {
                let ev = mat.evaluate(e11: e.0, e22: e.1, g12: e.2)
                let evFull = matUnsplit.evaluate(e11: e.0, e22: e.1, g12: e.2)
                #expect(ev.psiPlus == 0.0)
                #expect(abs(ev.psiMinus - evFull.psiPlus) < 1e-14)
                #expect(ev.sigPlus == (0.0, 0.0, 0.0))
                #expect(ev.cPlus == .zero)
                #expect(ev.cMinus == mat.cubicVoigt)
            }

            // 3. Mixed regime: C-orthogonality, complementarity, cone bounds & exact FD verification
            let mixedStrains: [(Double, Double, Double)] = [
                (0.0, 0.0, 0.06),
                (0.01, -0.015, 0.045),
                (0.05, -0.02, 0.01),
                (-0.04, 0.025, -0.02)
            ]
            for e in mixedStrains {
                let ev = mat.evaluate(e11: e.0, e22: e.1, g12: e.2)
                let evFull = matUnsplit.evaluate(e11: e.0, e22: e.1, g12: e.2)
                #expect(ev.psiPlus > 0.0 && ev.psiMinus > 0.0)
                #expect(abs((ev.psiPlus + ev.psiMinus) - evFull.psiPlus) < 1e-13 * max(1.0, evFull.psiPlus))

                // Symmetry of consistent tangents
                #expect(ev.cPlus.c01.isFinite && ev.cMinus.c22.isFinite)

                // Exact complementarity sig- : eps+ == 0, eps+ >= 0, sig- <= 0
                let ep = mat.cubicCompliance.matVec(ev.sigPlus.0, ev.sigPlus.1, ev.sigPlus.2)
                let comp = ev.sigMinus.0 * ep.0 + ev.sigMinus.1 * ep.1 + ev.sigMinus.2 * ep.2
                #expect(abs(comp) < 1e-13)

                let epMean = 0.5 * (ep.0 + ep.1)
                let epRad = hypot(0.5 * (ep.0 - ep.1), 0.5 * ep.2)
                #expect(epMean - epRad >= -1e-12)

                let smMean = 0.5 * (ev.sigMinus.0 + ev.sigMinus.1)
                let smRad = hypot(0.5 * (ev.sigMinus.0 - ev.sigMinus.1), ev.sigMinus.2)
                #expect(smMean + smRad <= 1e-12)

                // Central finite differences of sigPlus, sigMinus, cPlus, cMinus across all 3 strain components
                let comps = [
                    ((fdEps, 0.0, 0.0), (ev.cPlus.c00, ev.cPlus.c01, ev.cPlus.c02), (ev.cMinus.c00, ev.cMinus.c01, ev.cMinus.c02), ev.sigPlus.0, ev.sigMinus.0),
                    ((0.0, fdEps, 0.0), (ev.cPlus.c01, ev.cPlus.c11, ev.cPlus.c12), (ev.cMinus.c01, ev.cMinus.c11, ev.cMinus.c12), ev.sigPlus.1, ev.sigMinus.1),
                    ((0.0, 0.0, fdEps), (ev.cPlus.c02, ev.cPlus.c12, ev.cPlus.c22), (ev.cMinus.c02, ev.cMinus.c12, ev.cMinus.c22), ev.sigPlus.2, ev.sigMinus.2)
                ]
                for (de, cpCol, cmCol, spComp, smComp) in comps {
                    let evP = mat.evaluate(e11: e.0 + de.0, e22: e.1 + de.1, g12: e.2 + de.2)
                    let evM = mat.evaluate(e11: e.0 - de.0, e22: e.1 - de.1, g12: e.2 - de.2)
                    let inv2h = 0.5 / fdEps

                    let fdSP = (evP.psiPlus - evM.psiPlus) * inv2h
                    let fdSM = (evP.psiMinus - evM.psiMinus) * inv2h
                    #expect(abs(spComp - fdSP) < 1e-8)
                    #expect(abs(smComp - fdSM) < 1e-8)

                    let fdCP0 = (evP.sigPlus.0 - evM.sigPlus.0) * inv2h
                    let fdCP1 = (evP.sigPlus.1 - evM.sigPlus.1) * inv2h
                    let fdCP2 = (evP.sigPlus.2 - evM.sigPlus.2) * inv2h
                    #expect(abs(cpCol.0 - fdCP0) < 1e-8)
                    #expect(abs(cpCol.1 - fdCP1) < 1e-8)
                    #expect(abs(cpCol.2 - fdCP2) < 1e-8)

                    let fdCM0 = (evP.sigMinus.0 - evM.sigMinus.0) * inv2h
                    let fdCM1 = (evP.sigMinus.1 - evM.sigMinus.1) * inv2h
                    let fdCM2 = (evP.sigMinus.2 - evM.sigMinus.2) * inv2h
                    #expect(abs(cmCol.0 - fdCM0) < 1e-8)
                    #expect(abs(cmCol.1 - fdCM1) < 1e-8)
                    #expect(abs(cmCol.2 - fdCM2) < 1e-8)
                }
            }
        }

        // 4. Exact reduction to isotropic no-tension at f = 0 (frame-invariant wrt crystal rotation phi)
        let isoE = 1.2
        let matIso0 = ElasticMaterial2D(
            youngE: isoE, poissonNu: 0.28875, planeKind: .planeStress,
            split: .cubicNoTension, cubicTextureF: 0.0, cubicAngleDeg: 0.0
        )
        let matIso37 = ElasticMaterial2D(
            youngE: isoE, poissonNu: 0.28875, planeKind: .planeStress,
            split: .cubicNoTension, cubicTextureF: 0.0, cubicAngleDeg: 37.0
        )
        let eProbe = (0.015, -0.02, 0.04)
        let ev0 = matIso0.evaluate(e11: eProbe.0, e22: eProbe.1, g12: eProbe.2)
        let ev37 = matIso37.evaluate(e11: eProbe.0, e22: eProbe.1, g12: eProbe.2)
        #expect(abs(ev0.psiPlus - ev37.psiPlus) < 1e-13)
        #expect(abs(ev0.psiMinus - ev37.psiMinus) < 1e-13)
        #expect(abs(ev0.sigMinus.0 - ev37.sigMinus.0) < 1e-12)
        #expect(abs(ev0.sigMinus.1 - ev37.sigMinus.1) < 1e-12)
        #expect(abs(ev0.sigMinus.2 - ev37.sigMinus.2) < 1e-12)

        // Analytical plane-stress pure-shear check at f = 0: g12 = 0.04 => p = E * 0.02, psi- = 0.5 * E * 0.02^2
        let evPure = matIso0.evaluate(e11: 0.0, e22: 0.0, g12: 0.04)
        let expectedPsiMin = 0.5 * isoE * 0.02 * 0.02
        #expect(abs(evPure.psiMinus - expectedPsiMin) < 1e-13)
        #expect(abs(evPure.sigMinus.0 - (-0.5 * isoE * 0.02)) < 1e-13)
        #expect(abs(evPure.sigMinus.1 - (-0.5 * isoE * 0.02)) < 1e-13)
        #expect(abs(evPure.sigMinus.2 - (0.5 * isoE * 0.02)) < 1e-13)

        // 5. Full coupled Q1 FEM derivative verification (E, R, K, R_mu, force) for .cubicNoTension
        let matFEM = ElasticMaterial2D(
            youngE: 1.0, poissonNu: 0.28875, planeKind: .planeStress,
            split: .cubicNoTension, cubicTextureF: 0.5, cubicAngleDeg: 30.0
        )
        let mesh6 = QuadMesh2D(nx: 6, ny: 6, lx: 1.0, ly: 0.8, bcX: .dirichlet, bcY: .natural, pinRigidModes: false)
        let modelFEM = PhaseFieldFracture2DModel(
            material: matFEM, pfKind: .at1, gc: 0.3, ell: 0.08, kRes: 1e-6,
            lam2: 1.1, irreversible: true, loadingKind: .pureShear, notchKind: .none, mesh: mesh6
        )
        var zFEM = modelFEM.homogeneousState(mu: 0.85)
        for i in 0..<mesh6.nFree { zFEM[i] += 0.05 * sin(Double(i + 1) * 0.43) }
        let stFEM = modelFEM.evalState(wFree: zFEM, mu: 0.85, needJac: true)
        #expect(stFEM.valid)
        if case .sparse(let kSparse) = stFEM.stiffness {
            let epsQ = 1e-6
            let stMuP = modelFEM.evalState(wFree: zFEM, mu: 0.85 + epsQ, needJac: false)
            let stMuM = modelFEM.evalState(wFree: zFEM, mu: 0.85 - epsQ, needJac: false)
            #expect(abs(stFEM.force - (stMuP.energy - stMuM.energy) / (2.0 * epsQ)) < 1e-7)

            var dirQ = (0..<mesh6.nFree).map { cos(Double($0 + 1) * 0.91) }
            let nrmQ = sqrt(dirQ.reduce(0.0) { $0 + $1 * $1 })
            for i in 0..<dirQ.count { dirQ[i] /= nrmQ }
            let stP = modelFEM.evalState(wFree: zip(zFEM, dirQ).map { $0 + epsQ * $1 }, mu: 0.85, needJac: false)
            let stM = modelFEM.evalState(wFree: zip(zFEM, dirQ).map { $0 - epsQ * $1 }, mu: 0.85, needJac: false)
            let fdE = (stP.energy - stM.energy) / (2.0 * epsQ)
            let dotR = zip(stFEM.residual, dirQ).reduce(0.0) { $0 + $1.0 * $1.1 }
            #expect(abs(dotR - fdE) < 1e-7)
            let kvQ = kSparse.matVec(dirQ)
            var maxKDiff = 0.0
            for i in 0..<mesh6.nFree {
                maxKDiff = max(maxKDiff, abs(kvQ[i] - (stP.residual[i] - stM.residual[i]) / (2.0 * epsQ)))
            }
            #expect(maxKDiff < 1e-7)
        } else {
            Issue.record("Expected sparse stiffness matrix")
        }

        // 6. Scale invariance (0-homogeneity) and cone-boundary PSD checks for C+, C- (P1-1 regression)
        func minEig3x3(_ v: Voigt3x3) -> Double {
            var a = [
                [v.c00, v.c01, v.c02],
                [v.c01, v.c11, v.c12],
                [v.c02, v.c12, v.c22]
            ]
            for _ in 0..<24 {
                var p = 0, q = 1
                var maxOff = abs(a[0][1])
                if abs(a[0][2]) > maxOff { p = 0; q = 2; maxOff = abs(a[0][2]) }
                if abs(a[1][2]) > maxOff { p = 1; q = 2; maxOff = abs(a[1][2]) }
                if maxOff < 1e-16 * max(1.0, max(abs(a[0][0]), max(abs(a[1][1]), abs(a[2][2])))) { break }
                let tau = (a[q][q] - a[p][p]) / (2.0 * a[p][q])
                let t = (tau >= 0.0) ? (1.0 / (tau + hypot(1.0, tau))) : (-1.0 / (-tau + hypot(1.0, tau)))
                let c = 1.0 / hypot(1.0, t)
                let s = t * c
                let app = a[p][p], aqq = a[q][q], apq = a[p][q]
                a[p][p] = c * c * app - 2.0 * s * c * apq + s * s * aqq
                a[q][q] = s * s * app + 2.0 * s * c * apq + c * c * aqq
                a[p][q] = 0.0; a[q][p] = 0.0
                let r = 3 - p - q
                let arp = a[r][p], arq = a[r][q]
                a[r][p] = c * arp - s * arq; a[p][r] = a[r][p]
                a[r][q] = s * arp + c * arq; a[q][r] = a[r][q]
            }
            return min(a[0][0], min(a[1][1], a[2][2]))
        }

        let matBoundary = ElasticMaterial2D(
            youngE: 1.4, poissonNu: 0.28875, planeKind: .planeStress,
            split: .cubicNoTension, cubicTextureF: 0.9, cubicAngleDeg: 22.0
        )
        // Strains touching mixed interior, Regime-1 boundary (eps1 >= 0, eps2 = -delta), and Regime-2 boundary (sig1 = +delta, sig2 < 0)
        let unitDirs: [(Double, Double, Double)] = [
            (0.6, -0.5, 0.4),
            (1.0, -1e-4, 0.0),
            (1.0, -1e-11, 1e-7),
            (-0.28, -0.72, 0.35),
            (0.05, -0.95, 0.12)
        ]
        for uDir in unitDirs {
            let refEval = matBoundary.evaluate(e11: uDir.0, e22: uDir.1, g12: uDir.2)
            #expect(minEig3x3(refEval.cPlus) >= -1e-13 * matBoundary.youngE)
            #expect(minEig3x3(refEval.cMinus) >= -1e-13 * matBoundary.youngE)
            for scale in [1e-22, 1e-12, 1e-6, 1.0, 1e6] {
                let scEval = matBoundary.evaluate(e11: scale * uDir.0, e22: scale * uDir.1, g12: scale * uDir.2)
                let matUns = ElasticMaterial2D(
                    youngE: matBoundary.youngE, poissonNu: matBoundary.poissonNu, planeKind: matBoundary.planeKind,
                    split: .cubic, cubicTextureF: 0.9, cubicAngleDeg: 22.0
                )
                let scTot = matUns.evaluate(e11: scale * uDir.0, e22: scale * uDir.1, g12: scale * uDir.2)
                #expect(abs((scEval.psiPlus + scEval.psiMinus) - scTot.psiPlus) <= 1e-13 * max(1e-300, scTot.psiPlus))
                #expect(minEig3x3(scEval.cPlus) >= -1e-13 * matBoundary.youngE)
                #expect(minEig3x3(scEval.cMinus) >= -1e-13 * matBoundary.youngE)
                #expect(abs(scEval.cMinus.c00 - refEval.cMinus.c00) < 1e-11 * matBoundary.youngE)
                #expect(abs(scEval.cMinus.c01 - refEval.cMinus.c01) < 1e-11 * matBoundary.youngE)
                #expect(abs(scEval.cMinus.c11 - refEval.cMinus.c11) < 1e-11 * matBoundary.youngE)
                #expect(abs(scEval.cMinus.c22 - refEval.cMinus.c22) < 1e-11 * matBoundary.youngE)
            }
        }
    }

    @Test("Substrate-free finite box pure-shear unilateral stability admits no illegal sub-harmonic ray modes")
    func testPureShearFiniteDomainObliqueConicRayStability() {
        let splits: [ElasticEnergySplit] = [.miehe, .cubicNoTension]
        for split in splits {
            let mat = ElasticMaterial2D(
                youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress,
                split: split, cubicTextureF: (split == .cubicNoTension ? 0.5 : 0.0), cubicAngleDeg: 15.0
            )
            let map = PhaseFieldStabilityAnalyzer.computeStabilityMap(
                material: mat,
                pfKind: .at1,
                gc: 0.25,
                ell: 0.14,
                kRes: 1e-6,
                kFound: 0.0,
                e0: (0.0, 0.0, 1.0),
                overdrive: 0.03,
                gridN: 33,
                irreversible: true,
                domainSize: (0.45, 0.45)
            )
            #expect(map.isValid)
            #expect(map.muThreshold.isFinite && map.muUnilateral.isFinite)
            #expect(map.muUnilateral > map.muThreshold * 1.02)
        }
    }

    @Test("Material & crystal presets: Ni exact match, A<1 orientation flip, auxetic isotropic & raw GPa mode")
    func testMaterialAndCrystalPresetsAndArbitraryIsotropic() {
        // 1. Nickel preset matches exact legacy Degeiter & Salman Ni formula
        let niConst = CubicCrystalPreset.nickel.singleCrystalConstantsGPa!
        let matNi = ElasticMaterial2D(
            youngE: 1.0, poissonNu: 0.28875, planeKind: .planeStress,
            split: .cubicNoTension, cubicTextureF: 0.5, cubicAngleDeg: 0.0,
            cubicSingleCrystal: niConst, normalizeCubicByYoungE: true
        )
        #expect(abs(matNi.cubicIsoYoungE - ElasticMaterial2D.niIsoYoungGPa) < 1e-12)
        let scaleNi = 1.0 / ElasticMaterial2D.niIsoYoungGPa
        #expect(abs(matNi.cubicC11 - scaleNi * (284.5 - 37.5 * 0.5)) < 1e-13)
        #expect(abs(matNi.cubicC12 - scaleNi * (115.5 + 37.5 * 0.5)) < 1e-13)
        #expect(abs(matNi.cubicC44 - scaleNi * (84.5 + 37.5 * 0.5)) < 1e-13)

        // 2. Custom & A < 1 crystals (Nb, KCl, Mo) + raw GPa mode + A > 1 vs A < 1 growth-spot orientation
        for preset in [CubicCrystalPreset.niobium, .kcl, .molybdenum, .copper] {
            let c = preset.singleCrystalConstantsGPa!
            let matRaw = ElasticMaterial2D(
                youngE: 1.0, planeKind: .planeStress, split: .cubicNoTension,
                cubicTextureF: 0.75, cubicAngleDeg: 18.0,
                cubicSingleCrystal: c, normalizeCubicByYoungE: false
            )
            #expect(abs(matRaw.youngE - matRaw.cubicIsoYoungE) < 1e-12)
            let idRow0 = matRaw.cubicCompliance.matVec(matRaw.cubicVoigt.c00, matRaw.cubicVoigt.c01, matRaw.cubicVoigt.c02)
            #expect(abs(idRow0.0 - 1.0) < 1e-12 && abs(idRow0.1) < 1e-12 && abs(idRow0.2) < 1e-12)
            let evMix = matRaw.evaluate(e11: 0.002, e22: -0.0015, g12: 0.001)
            let evTot = ElasticMaterial2D(
                youngE: 1.0, planeKind: .planeStress, split: .cubic,
                cubicTextureF: 0.75, cubicAngleDeg: 18.0,
                cubicSingleCrystal: c, normalizeCubicByYoungE: false
            ).evaluate(e11: 0.002, e22: -0.0015, g12: 0.001)
            #expect(abs((evMix.psiPlus + evMix.psiMinus) - evTot.psiPlus) < 1e-11 * max(1.0, evTot.psiPlus))
        }

        // Verify A < 1 (Nb) picks ±45° equibiaxial spots whereas A > 1 (Ni) picks axial 0°/90° spots
        let matNb = ElasticMaterial2D(
            youngE: 1.0, planeKind: .planeStress, split: .cubic,
            cubicTextureF: 0.8, cubicAngleDeg: 0.0,
            cubicSingleCrystal: CubicCrystalPreset.niobium.singleCrystalConstantsGPa!, normalizeCubicByYoungE: true
        )
        let mapNb = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: matNb, pfKind: .at2, gc: 0.25, ell: 0.05, kRes: 1e-6, kFound: 1.4,
            e0: (1.0, 1.0, 0.0), overdrive: 0.03, gridN: 45, irreversible: false
        )
        #expect(mapNb.isValid && !mapNb.peakSpots.isEmpty)
        let spNb = mapNb.peakSpots[0]
        #expect(abs(abs(spNb.qx) - abs(spNb.qy)) < 0.25 * hypot(spNb.qx, spNb.qy))

        // 3. Auxetic isotropic material (nu = -0.30, E = 120) works in .isotropic and .amor with FD consistency
        let matAux = ElasticMaterial2D(youngE: 120.0, poissonNu: -0.30, planeKind: .planeStress, split: .amor)
        #expect(abs(matAux.poissonNu - (-0.30)) < 1e-12)
        let eTest = (0.01, -0.004, 0.006)
        let evAux = matAux.evaluate(e11: eTest.0, e22: eTest.1, g12: eTest.2)
        let hFD = 1e-7
        let evP = matAux.evaluate(e11: eTest.0 + hFD, e22: eTest.1, g12: eTest.2)
        let evM = matAux.evaluate(e11: eTest.0 - hFD, e22: eTest.1, g12: eTest.2)
        #expect(abs(evAux.sigPlus.0 - (evP.psiPlus - evM.psiPlus) / (2.0 * hFD)) < 1e-6)
        #expect(abs(evAux.cPlus.c00 - (evP.sigPlus.0 - evM.sigPlus.0) / (2.0 * hFD)) < 1e-5)

        // 4. Extreme negative-c12 custom crystal with clamped deltaC still preserves exact frame-invariant isotropy at f = 0
        let ext0 = ElasticMaterial2D(
            youngE: 1.0, planeKind: .planeStress, split: .cubicNoTension,
            cubicTextureF: 0.0, cubicAngleDeg: 0.0,
            cubicSingleCrystal: (100.0, -45.0, 100.0), normalizeCubicByYoungE: true
        )
        let ext37 = ElasticMaterial2D(
            youngE: 1.0, planeKind: .planeStress, split: .cubicNoTension,
            cubicTextureF: 0.0, cubicAngleDeg: 37.0,
            cubicSingleCrystal: (100.0, -45.0, 100.0), normalizeCubicByYoungE: true
        )
        #expect(abs(ext0.zenerRatio - 1.0) < 1e-12)
        let evExt0 = ext0.evaluate(e11: 0.015, e22: -0.02, g12: 0.03)
        let evExt37 = ext37.evaluate(e11: 0.015, e22: -0.02, g12: 0.03)
        #expect(abs(evExt0.psiPlus - evExt37.psiPlus) < 1e-12)
        #expect(abs(evExt0.psiMinus - evExt37.psiMinus) < 1e-12)
    }

    @Test("Inner minimization recording, live callbacks & Autoplot CSV exporters across L-BFGS and AM+PDAS")
    func testInnerMinimizationRecordingAndAutoplotCSVExports() {
        let mesh = QuadMesh2D(nx: 8, ny: 6, lx: 1.0, ly: 0.6, bcX: .dirichlet, bcY: .natural, pinRigidModes: false)
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .amor)
        let model = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.4, ell: 0.12, kRes: 1e-6,
            lam2: .infinity, irreversible: true, loadingKind: .uniaxialStrain, notchKind: .edgeNotch, mesh: mesh
        )

        final class LiveBox: @unchecked Sendable {
            let lock = NSLock()
            var stepEvents = 0
            var branchEvents = 0
        }

        // 1. Native L-BFGS inner recording & live streaming
        let liveNative = LiveBox()
        let lbfgsOpts = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 1.2, nLoadSteps: 4, backend: .nativeSwift,
            preconditioner: .adaptiveBlockSPD, historyM: 12, maxLBFGSIters: 120, gradTol: 1e-4,
            recordInnerHistory: true, innerFrameStride: 2, emitLiveInnerStates: true
        )
        let (treeNative, statsNative) = PhaseFieldLBFGSSolver.runQuasiStatic(
            model: model, options: lbfgsOpts,
            onInnerEvent: { ev in
                liveNative.lock.lock()
                if ev.completedBranchPoint != nil { liveNative.branchEvents += 1 }
                if ev.zFree != nil { liveNative.stepEvents += 1 }
                liveNative.lock.unlock()
            }
        )
        #expect(treeNative.branches.first?.points.count == 5)
        #expect(!statsNative.innerRecords.isEmpty)
        #expect(!statsNative.innerFrames.isEmpty)
        #expect(statsNative.innerFrames.allSatisfy { $0.zFree.count == mesh.nFree })
        #expect(liveNative.stepEvents > 0 && liveNative.branchEvents == 5)

        // 2. Wolfe MTM L-BFGS inner recording & live streaming (if available)
        if PhaseFieldLBFGSBackend.isWolfeBackendAvailable {
            let liveWolfe = LiveBox()
            var wolfeOpts = lbfgsOpts
            wolfeOpts.backend = .wolfeMTM
            let (treeW, statsW) = PhaseFieldLBFGSSolver.runQuasiStatic(
                model: model, options: wolfeOpts,
                onInnerEvent: { ev in
                    liveWolfe.lock.lock()
                    if ev.completedBranchPoint != nil { liveWolfe.branchEvents += 1 }
                    if ev.zFree != nil { liveWolfe.stepEvents += 1 }
                    liveWolfe.lock.unlock()
                }
            )
            #expect(treeW.branches.first?.points.count == 5)
            #expect(!statsW.innerRecords.isEmpty)
            #expect(!statsW.innerFrames.isEmpty)
            #expect(statsW.innerFrames.allSatisfy { $0.zFree.count == mesh.nFree })
            #expect(liveWolfe.stepEvents > 0 && liveWolfe.branchEvents == 5)
        }

        // 3. Irreversible AM+PDAS inner recording & live streaming
        let livePDAS = LiveBox()
        var expOpts = ExplorerOptions()
        expOpts.continuation.muMin = 0.0
        expOpts.continuation.muMax = 1.2
        expOpts.irreversibleLoadSteps = 4
        expOpts.recordInnerHistory = true
        expOpts.innerFrameStride = 1
        expOpts.emitLiveInnerStates = true
        let pdasTrace = PhaseFieldSolvers.runIrreversibleEvolutionWithTrace(
            model: model, options: expOpts,
            onInnerEvent: { ev in
                livePDAS.lock.lock()
                if ev.completedBranchPoint != nil { livePDAS.branchEvents += 1 }
                if ev.zFree != nil { livePDAS.stepEvents += 1 }
                livePDAS.lock.unlock()
            }
        )
        #expect(pdasTrace.tree.branches.first?.points.count == 5)
        #expect(!pdasTrace.innerRecords.isEmpty)
        #expect(!pdasTrace.innerFrames.isEmpty)
        #expect(livePDAS.stepEvents > 0 && livePDAS.branchEvents == 5)

        // 4. Autoplot CSV exporters produce valid headers & exact grid/record line counts
        #expect(zip(statsNative.innerRecords, statsNative.innerRecords.dropFirst()).allSatisfy { $1.funcEvals >= $0.funcEvals })
        let innerCSV = BranchExporter.exportInnerMinimizationCSV(records: statsNative.innerRecords)
        let innerLines = innerCSV.split(separator: "\n")
        #expect(innerLines.first == "step_id,load_step,mu,outer_pass,inner_iter,cumul_iter,func_evals,energy,al_energy,grad_norm,max_violation,gamma_al,max_alpha,mean_alpha")
        #expect(innerLines.count == statsNative.innerRecords.count + 1)

        let lastPt = treeNative.branches[0].points.last!
        if case .field2D(let f2d) = model.spatialSnapshot(wFree: lastPt.w, mu: lastPt.mu) {
            let fieldCSV = BranchExporter.exportFieldSnapshot2DCSV(snapshot: f2d, deformScale: 1.0)
            let fieldLines = fieldCSV.split(separator: "\n")
            #expect(fieldLines.first == "ix,iy,x,y,x_deformed,y_deformed,alpha,u1,u2,w1,w2,psi_plus,sigma_vm,conic_delta_alpha")
            #expect(fieldLines.count == f2d.gridNx * f2d.gridNy + 1)
        } else {
            Issue.record("Expected 2D spatial snapshot")
        }

        let stabMap = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: mat, pfKind: .at1, gc: 0.4, ell: 0.12, kRes: 1e-6, kFound: 1.0,
            e0: (1.0, 0.0, 0.0), gridN: 21, irreversible: true
        )
        let mapCSV = BranchExporter.exportPhaseFieldStabilityMapCSV(map: stabMap)
        let mapLines = mapCSV.split(separator: "\n")
        #expect(mapLines.first == "ix,iy,qx,qy,q_mag,theta_deg,growth_rate")
        #expect(mapLines.count == stabMap.gridN * stabMap.gridN + 1)

        let prof1D = NodalProfile(
            coordX: [0.0, 0.5, 1.0],
            coordY: [0.0, 0.6, 1.2],
            primaryField: [0.1, 0.2, 0.3],
            stretchF: [1.1, 1.2, 1.3],
            displacementW: [0.0, 0.1, 0.2],
            isEulerian: false
        )
        let profCSV = BranchExporter.exportProfile1DCSV(profile: prof1D)
        let profLines = profCSV.split(separator: "\n")
        #expect(profLines.first == "index,X_ref,y_eulerian,primary_field,displacement_w,stretch_F")
        #expect(profLines.count == 4)
    }

    @Test("MP4VideoEncoder produces a playable H.264 movie with variable tick holds")
    func mp4VideoEncoderProducesValidH264Movie() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("varcont_mp4_test_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let mp4URL = tmpDir.appendingPathComponent("animation.mp4")
        let repeats = [1, 1, 3, 1, 3, 3]
        try MP4VideoEncoder.encode(
            to: mp4URL,
            logicalSize: CGSize(width: 320, height: 240),
            scale: 2.0,
            fps: 12,
            frameCount: repeats.count,
            frameRepeatCounts: repeats,
            holdFinalTicks: 6
        ) { idx, cg, effSize in
            let t = CGFloat(idx) / CGFloat(max(1, repeats.count - 1))
            cg.setFillColor(CGColor(red: 0.1 + 0.8 * t, green: 0.25, blue: 0.85 - 0.7 * t, alpha: 1.0))
            cg.fill(CGRect(origin: .zero, size: effSize))
            cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            cg.fill(CGRect(x: 20 + 200 * t, y: 80, width: 60, height: 60))
        }

        let attrs = try FileManager.default.attributesOfItem(atPath: mp4URL.path)
        let byteSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        #expect(byteSize > 1024)

        let asset = AVURLAsset(url: mp4URL)
        let tracks = try await asset.load(.tracks)
        let videoTracks = tracks.filter { $0.mediaType == .video }
        #expect(videoTracks.count == 1)
        if let vt = videoTracks.first {
            let nat = try await vt.load(.naturalSize)
            #expect(Int(nat.width.rounded()) == 640)
            #expect(Int(nat.height.rounded()) == 480)
        }
        let duration = try await asset.load(.duration)
        let sec = CMTimeGetSeconds(duration)
        #expect(sec.isFinite && sec > 0.8)

        // Single-frame MP4 must also produce positive >= 1s duration even with holdFinalTicks = 0
        let singleURL = tmpDir.appendingPathComponent("single.mp4")
        try MP4VideoEncoder.encode(
            to: singleURL,
            logicalSize: CGSize(width: 160, height: 120),
            scale: 2.0,
            fps: 10,
            frameCount: 1,
            frameRepeatCounts: [1],
            holdFinalTicks: 0
        ) { _, cg, effSize in
            cg.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1.0))
            cg.fill(CGRect(origin: .zero, size: effSize))
        }
        let singleAsset = AVURLAsset(url: singleURL)
        let singleDur = CMTimeGetSeconds(try await singleAsset.load(.duration))
        #expect(singleDur.isFinite && singleDur >= 0.9)
    }

    @Test("Spatially correlated log-normal G_c(X) field: periodicity, mesh-independence, and exact FD (AT1 & AT2)")
    func heterogeneousGcLogNormalFieldAndExactFD() throws {
        let mat = ElasticMaterial2D(
            youngE: 1.0,
            poissonNu: 0.25,
            planeKind: .planeStress,
            split: .cubicNoTension,
            cubicTextureF: 0.5,
            cubicAngleDeg: 15.0
        )

        // 1. Field statistics, periodicity, and mesh-independence (16x16 vs 32x32)
        let meshCoarse = QuadMesh2D(nx: 16, ny: 16, lx: 2.0, ly: 2.0, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let meshFine = QuadMesh2D(nx: 32, ny: 32, lx: 2.0, ly: 2.0, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let mCoarse = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.5, ell: 0.08, lam2: 0.9,
            loadingKind: .equibiaxial,
            gcDisorderSigma: 0.30, gcCorrelationLength: 0.35, gcDisorderSeed: 123,
            mesh: meshCoarse
        )
        let mFine = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.5, ell: 0.08, lam2: 0.9,
            loadingKind: .equibiaxial,
            gcDisorderSigma: 0.30, gcCorrelationLength: 0.35, gcDisorderSeed: 123,
            mesh: meshFine
        )

        #expect(mCoarse.hasHeterogeneousGc)
        #expect(!mCoarse.hasTrivialBranch)
        #expect(!mCoarse.supportsGoldstoneTranslation)
        #expect(mCoarse.gcElem.count == meshCoarse.elements.count)
        #expect(mCoarse.gcMin > 0.0)
        #expect(mCoarse.gcMax > mCoarse.gcMin * 1.4)
        let meanGc = mCoarse.gcElem.reduce(0.0, +) / Double(mCoarse.gcElem.count)
        #expect(abs(meanGc - 0.5) / 0.5 < 0.08, "Log-normal mean should stay close to G_c0=0.5, got \(meanGc)")

        // Periodic wraparound on display grid
        let gGrid = mCoarse.gcDisplayGrid
        #expect(gGrid != nil)
        if let g = gGrid {
            let gnx = meshCoarse.nx + 1
            let gny = meshCoarse.ny + 1
            #expect(g.count == gnx * gny)
            for iy in 0..<gny {
                #expect(abs(g[iy * gnx] - g[iy * gnx + (gnx - 1)]) < 1e-14)
            }
            for ix in 0..<gnx {
                #expect(abs(g[ix] - g[(gny - 1) * gnx + ix]) < 1e-14)
            }
        }

        // Mesh-independence: 2x2 fine block average should closely match coarse element value
        var maxRelDiff = 0.0
        for ex in 0..<16 {
            for ey in 0..<16 {
                let gC = mCoarse.gcElem[ey * 16 + ex]
                let gF = 0.25 * (
                    mFine.gcElem[(2 * ey) * 32 + (2 * ex)] +
                    mFine.gcElem[(2 * ey) * 32 + (2 * ex + 1)] +
                    mFine.gcElem[(2 * ey + 1) * 32 + (2 * ex)] +
                    mFine.gcElem[(2 * ey + 1) * 32 + (2 * ex + 1)]
                )
                maxRelDiff = max(maxRelDiff, abs(gC - gF) / max(1e-6, gC))
            }
        }
        #expect(maxRelDiff < 0.12, "Coarse and fine meshes should sample the same physical G_c(X) field (maxRelDiff=\(maxRelDiff))")

        // 2. Exact central FD verification for BOTH AT1 and AT2 on a jittered periodic mesh
        let meshFD = QuadMesh2D(
            nx: 6, ny: 5, lx: 1.4, ly: 1.1,
            bcX: .periodic, bcY: .periodic,
            pinRigidModes: false, meshJitter: 0.12, meshJitterSeed: 99
        )
        for kind in [PhaseFieldModelKind.at1, PhaseFieldModelKind.at2] {
            let model = PhaseFieldFracture2DModel(
                material: mat, pfKind: kind, gc: 0.4, ell: 0.10, kRes: 1e-5, lam2: 0.85,
                loadingKind: .equibiaxial,
                gcDisorderSigma: 0.35, gcCorrelationLength: 0.30, gcDisorderSeed: 77,
                mesh: meshFD
            )
            let nFree = model.nFreeDOFs
            var z = [Double](repeating: 0.0, count: nFree)
            for i in 0..<nFree {
                z[i] = 0.12 * sin(Double(i + 1) * 1.13) + 0.05 * cos(Double(i + 2) * 0.71)
            }
            for nd in 0..<meshFD.nNodes {
                let da = meshFD.alphaNodeToCoupled[nd]
                z[da] = 0.35 + 0.25 * sin(Double(nd + 1) * 0.83)
            }
            let mu = 0.95
            let st = model.evalState(wFree: z, mu: mu, needJac: true)
            #expect(st.valid)

            // Compare evalEnergyAndGradient vs evalState (energy, force, gradient, crackLength)
            let ge = model.evalEnergyAndGradient(zFree: z, mu: mu)
            #expect(ge.valid)
            #expect(abs(ge.energy - st.energy) < 1e-12)
            #expect(abs(ge.force - st.force) < 1e-12)
            var maxGradDiff = 0.0
            for i in 0..<nFree { maxGradDiff = max(maxGradDiff, abs(ge.gradient[i] - st.residual[i])) }
            #expect(maxGradDiff < 1e-12, "evalEnergyAndGradient must match evalState residual (\(kind))")
            let exGrad = model.stateExtra(from: ge, zFree: z, mu: mu)
            #expect(abs(exGrad.crackLength - st.extra.crackLength) < 1e-12)

            // Exact FD check on R, K, R_mu, and sigma = dE/dmu
            let eps = 1e-6
            let stP = model.evalState(wFree: z, mu: mu + eps, needJac: false)
            let stM = model.evalState(wFree: z, mu: mu - eps, needJac: false)
            let fdForce = (stP.energy - stM.energy) / (2.0 * eps)
            #expect(abs(st.force - fdForce) / max(1.0, abs(fdForce)) < 1e-7)
            let rMu = try #require(st.residualMu)
            var maxRmuErr = 0.0
            for i in 0..<nFree {
                let fdRmu = (stP.residual[i] - stM.residual[i]) / (2.0 * eps)
                maxRmuErr = max(maxRmuErr, abs(rMu[i] - fdRmu))
            }
            #expect(maxRmuErr < 1e-6)

            // Directional FD for gradient and Hessian-vector product
            var v = [Double](repeating: 0.0, count: nFree)
            for i in 0..<nFree { v[i] = cos(Double(i + 3) * 0.57) }
            let vNorm = sqrt(v.reduce(0.0) { $0 + $1 * $1 })
            for i in 0..<nFree { v[i] /= vNorm }
            var zP = z, zM = z
            for i in 0..<nFree { zP[i] += eps * v[i]; zM[i] -= eps * v[i] }
            let sZP = model.evalState(wFree: zP, mu: mu, needJac: false)
            let sZM = model.evalState(wFree: zM, mu: mu, needJac: false)
            let dirFD = (sZP.energy - sZM.energy) / (2.0 * eps)
            let dirAnal = zip(st.residual, v).reduce(0.0) { $0 + $1.0 * $1.1 }
            #expect(abs(dirAnal - dirFD) / max(1.0, abs(dirFD)) < 1e-7)

            if case .sparse(let kCSC) = st.stiffness {
                let kv = kCSC.matVec(v)
                var maxKvErr = 0.0
                for i in 0..<nFree {
                    let fdKv = (sZP.residual[i] - sZM.residual[i]) / (2.0 * eps)
                    maxKvErr = max(maxKvErr, abs(kv[i] - fdKv))
                }
                #expect(maxKvErr < 1e-6, "Tangent stiffness K*v must match FD for heterogeneous G_c (\(kind)), err=\(maxKvErr)")
            } else {
                Issue.record("Expected sparse stiffness matrix")
            }

            // Damage quadratic subproblem exact identity: H_a * a - rhs == R_alpha
            var uSub = [Double](repeating: 0.0, count: meshFD.nFreeU)
            for iu in 0..<meshFD.nFreeU { uSub[iu] = z[meshFD.uSubToCoupled[iu]] }
            var aNodes = [Double](repeating: 0.0, count: meshFD.nNodes)
            for nd in 0..<meshFD.nNodes { aNodes[nd] = z[meshFD.alphaNodeToCoupled[nd]] }
            let (hA, rhsA) = model.assembleDamageQuadraticSubproblem(uSub: uSub, mu: mu)
            let haA = hA.matVec(aNodes)
            var maxSubErr = 0.0
            for nd in 0..<meshFD.nNodes {
                let rSub = haA[nd] - rhsA[nd]
                let rFull = st.residual[meshFD.alphaNodeToCoupled[nd]]
                maxSubErr = max(maxSubErr, abs(rSub - rFull))
            }
            #expect(maxSubErr < 1e-12, "Damage quadratic subproblem must match R_alpha exactly (\(kind)), err=\(maxSubErr)")
        }
    }

    @Test("Discrete random pinholes: periodic seeding, determinism, and quasi-static L-BFGS convergence")
    func randomPinholesPlacementAndQuasiStaticNucleation() {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.28, planeKind: .planeStress, split: .miehe)
        let mesh = QuadMesh2D(nx: 16, ny: 16, lx: 2.0, ly: 2.0, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let modelA = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.25, ell: 0.12, lam2: 1.0,
            loadingKind: .equibiaxial,
            notchKind: .randomPinholes,
            gcDisorderSigma: 0.20, gcCorrelationLength: 0.35, gcDisorderSeed: 19,
            pinholeCount: 6, pinholeRadius: 0.10, pinholeSeed: 42,
            mesh: mesh
        )
        let modelB = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.25, ell: 0.12, lam2: 1.0,
            loadingKind: .equibiaxial,
            notchKind: .randomPinholes,
            gcDisorderSigma: 0.20, gcCorrelationLength: 0.35, gcDisorderSeed: 19,
            pinholeCount: 6, pinholeRadius: 0.10, pinholeSeed: 99,
            mesh: mesh
        )

        #expect(!modelA.hasTrivialBranch)
        #expect(modelA.reflect([Double](repeating: 0.0, count: modelA.nFreeDOFs)) == nil)

        let lbA1 = modelA.initialNotchAlphaLowerBound()
        let lbA2 = modelA.initialNotchAlphaLowerBound()
        let lbB = modelB.initialNotchAlphaLowerBound()
        #expect(lbA1 == lbA2, "Pinhole seeding must be deterministic for the same seed")
        #expect(lbA1 != lbB, "Different pinhole seeds must produce distinct defect maps")
        let seededCount = lbA1.filter { $0 >= 0.999 }.count
        #expect(seededCount >= 6 && seededCount < mesh.nNodes / 2, "Expected 6 pinholes to mark a bounded subset of nodes, got \(seededCount)")

        // Run a short quasi-static L-BFGS solve combining both randomPinholes + heterogeneous G_c(X)
        let opts = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 1.2, nLoadSteps: 6,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 10, gradTol: 1e-4,
            noiseAmplitude: 0.0, computeStability: false
        )
        let (tree, _) = PhaseFieldLBFGSSolver.runQuasiStatic(model: modelA, options: opts)
        #expect(tree.branches.count == 1)
        let pts = tree.branches[0].points
        #expect(pts.count == 7)
        if let lastPt = pts.last {
            #expect(lastPt.energy.isFinite)
            #expect(lastPt.force.isFinite)
            // Every seeded pinhole node must remain >= 1.0 - tol
            var worstPinViol = 0.0
            for nd in 0..<mesh.nNodes where lbA1[nd] >= 0.999 {
                let a = lastPt.w[mesh.alphaNodeToCoupled[nd]]
                worstPinViol = max(worstPinViol, max(0.0, 1.0 - a))
            }
            #expect(worstPinViol < 1e-2, "Seeded pinhole lower bound must be respected, worstViol=\(worstPinViol)")
        }

        // Snapshot exposes gcField for the 2D viewer
        if let lastPt = pts.last {
            let snap = modelA.fieldSnapshot2D(zFree: lastPt.w, mu: lastPt.mu)
            #expect(snap.gcField != nil)
            #expect(snap.gcField?.count == (mesh.nx + 1) * (mesh.ny + 1))
        }
    }

    @Test("AlphaFourierAnalyzer exact 2D DFT on non-power-of-2 mesh & live analytical mode comparison")
    func alphaFourierSpectrumAndAnalyticalComparison() throws {
        // 1. Exact Parseval & wavevector recovery on a non-power-of-2 grid (30 x 24)
        let nx = 30, ny = 24
        let lx = 3.0, ly = 2.4
        let gnx = nx + 1, gny = ny + 1
        let mxTarget = 3, myTarget = 2
        let qxTarget = Double(mxTarget) * (2.0 * .pi / lx)
        let qyTarget = Double(myTarget) * (2.0 * .pi / ly)
        let amp = 0.30

        var xs = [Double](repeating: 0.0, count: gnx)
        var ys = [Double](repeating: 0.0, count: gny)
        for ix in 0..<gnx { xs[ix] = Double(ix) * (lx / Double(nx)) }
        for iy in 0..<gny { ys[iy] = Double(iy) * (ly / Double(ny)) }
        var alpha = [Double](repeating: 0.0, count: gnx * gny)
        for iy in 0..<gny {
            for ix in 0..<gnx {
                alpha[iy * gnx + ix] = 0.5 + amp * cos(qxTarget * xs[ix] + qyTarget * ys[iy] + 0.4)
            }
        }
        let zeros = [Double](repeating: 0.0, count: gnx * gny)
        let snap = FieldSnapshot2D(
            nx: nx, ny: ny, subdivisions: 1, lx: lx, ly: ly,
            xs: xs, ys: ys, w: zeros, u: zeros, gx: zeros, gy: zeros,
            gradNorm: zeros, minEllipticity: zeros, alpha: alpha
        )
        let spec = try #require(AlphaFourierAnalyzer.computeSpectrum(from: snap))
        #expect(spec.isValid && spec.hasSignal)
        let dom = try #require(spec.dominantPeak)
        #expect(abs(dom.qx - qxTarget) < 1e-12)
        #expect(abs(dom.qy - qyTarget) < 1e-12)
        #expect(abs(dom.power - 0.25 * amp * amp) < 1e-12, "Exact single-side cosine power should be A^2/4 = \(0.25 * amp * amp), got \(dom.power)")
        #expect(abs(spec.totalPower - 0.5 * amp * amp) < 1e-11)

        // 2. Homogeneous field has no signal
        let flatSnap = FieldSnapshot2D(
            nx: nx, ny: ny, subdivisions: 1, lx: lx, ly: ly,
            xs: xs, ys: ys, w: zeros, u: zeros, gx: zeros, gy: zeros,
            gradNorm: zeros, minEllipticity: zeros, alpha: [Double](repeating: 0.4, count: gnx * gny)
        )
        let flatSpec = try #require(AlphaFourierAnalyzer.computeSpectrum(from: flatSnap))
        #expect(!flatSpec.hasSignal)
        #expect(flatSpec.rmsFluctuation < 1e-12)

        // 3. Live comparison against analytical cubic Ni growth-rate map
        let mat = ElasticMaterial2D(
            youngE: 1.0, poissonNu: 0.28875, planeKind: .planeStress,
            split: .cubic, cubicTextureF: 0.5, cubicAngleDeg: 0.0
        )
        let stab = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: mat, pfKind: .at2, gc: 0.25, ell: 0.05, kRes: 1e-6,
            kFound: 1.0 / (0.85 * 0.85), e0: (1.0, 1.0, 0.0), gridN: 51, irreversible: false
        )
        #expect(stab.isValid && !stab.peakSpots.isEmpty)
        let sp0 = stab.peakSpots[0]
        // Choose box Lx = 4 * lambda_g so sp0 lands on the reciprocal lattice
        let lBox = 4.0 * stab.lambdaGrowth
        let nB = 40, gnB = nB + 1
        var xB = [Double](repeating: 0.0, count: gnB)
        var yB = [Double](repeating: 0.0, count: gnB)
        for i in 0..<gnB { xB[i] = Double(i) * (lBox / Double(nB)); yB[i] = xB[i] }
        let mxAn = Int((sp0.qx * lBox / (2.0 * .pi)).rounded())
        let myAn = Int((sp0.qy * lBox / (2.0 * .pi)).rounded())
        let qxAn = Double(mxAn) * (2.0 * .pi / lBox)
        let qyAn = Double(myAn) * (2.0 * .pi / lBox)
        var aB = [Double](repeating: 0.0, count: gnB * gnB)
        for iy in 0..<gnB {
            for ix in 0..<gnB {
                aB[iy * gnB + ix] = 0.5 + 0.2 * cos(qxAn * xB[ix] + qyAn * yB[iy])
            }
        }
        let zB = [Double](repeating: 0.0, count: gnB * gnB)
        let snapAn = FieldSnapshot2D(
            nx: nB, ny: nB, subdivisions: 1, lx: lBox, ly: lBox,
            xs: xB, ys: yB, w: zB, u: zB, gx: zB, gy: zB,
            gradNorm: zB, minEllipticity: zB, alpha: aB
        )
        let specAn = try #require(AlphaFourierAnalyzer.computeSpectrum(from: snapAn, stabilityMap: stab))
        #expect(specAn.powerFractionInUnstableBand > 0.99)
        #expect(abs(specAn.wavelengthDiffFraction) < 0.08)
        #expect(specAn.angleDiffDeg < 5.0)
    }

    @Test("Elastoplastic & Huber yielding Winkler substrate: exact FD (H=0 & H>0), energy continuity across commit, and hysteresis")
    func elastoplasticSubstrateExactFDAndHysteresis() throws {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)
        let mesh = QuadMesh2D(
            nx: 5, ny: 4, lx: 1.2, ly: 1.0,
            bcX: .periodic, bcY: .periodic,
            pinRigidModes: false, meshJitter: 0.10, meshJitterSeed: 31
        )
        let configs: [(SubstratePlasticityKind, Double)] = [
            (.huberNonlinear, 0.0),
            (.huberNonlinear, 0.8),
            (.elastoplastic, 0.0),
            (.elastoplastic, 0.8)
        ]

        for (kind, hardH) in configs {
            let model = PhaseFieldFracture2DModel(
                material: mat, pfKind: .at1, gc: 0.35, ell: 0.10, lam2: 0.70,
                substratePlasticity: kind, substrateYieldStress: 0.12, substrateHardeningH: hardH,
                loadingKind: .equibiaxial,
                gcDisorderSigma: 0.15, gcCorrelationLength: 0.35, gcDisorderSeed: 11,
                mesh: mesh
            )
            let nFree = model.nFreeDOFs
            var z = [Double](repeating: 0.0, count: nFree)
            for i in 0..<nFree {
                // Large w amplitude (~0.25 > w_y = 0.12 * 0.49 = 0.059) so most GPs yield with oblique (w1, w2)
                z[i] = 0.22 * sin(Double(i + 1) * 0.91) + 0.14 * cos(Double(i + 3) * 0.63)
            }
            for nd in 0..<mesh.nNodes {
                z[mesh.alphaNodeToCoupled[nd]] = 0.30 + 0.20 * sin(Double(nd + 1) * 0.77)
            }

            // Build non-trivial prior plastic history for .elastoplastic
            var hist: SubstratePlasticHistory? = nil
            if kind == .elastoplastic {
                var zPrev = z
                for i in 0..<nFree { zPrev[i] *= 0.65 }
                hist = model.commitSubstrateHistory(zFree: zPrev, previous: nil)
                #expect((hist?.p.max() ?? 0.0) > 1e-3, "Prior step should have yielded some Gauss points")
            }

            let mu = 0.90
            let st = model.evalState(wFree: z, mu: mu, needJac: true, substrateHistory: hist)
            #expect(st.valid)

            // 1. evalEnergyAndGradient parity with evalState
            let ge = model.evalEnergyAndGradient(zFree: z, mu: mu, substrateHistory: hist)
            #expect(ge.valid)
            #expect(abs(ge.energy - st.energy) < 1e-12)
            #expect(abs(ge.force - st.force) < 1e-12)
            var maxGradDiff = 0.0
            for i in 0..<nFree { maxGradDiff = max(maxGradDiff, abs(ge.gradient[i] - st.residual[i])) }
            #expect(maxGradDiff < 1e-12, "evalEnergyAndGradient must match evalState (\(kind), H=\(hardH))")

            // 2. evalDisplacementSubproblem parity with evalState (R_u and K_uu including u1-u2 cross-coupling d12)
            var uSub = [Double](repeating: 0.0, count: mesh.nFreeU)
            for iu in 0..<mesh.nFreeU { uSub[iu] = z[mesh.uSubToCoupled[iu]] }
            var aNodes = [Double](repeating: 0.0, count: mesh.nNodes)
            for nd in 0..<mesh.nNodes { aNodes[nd] = z[mesh.alphaNodeToCoupled[nd]] }
            let (rU, kUU, _) = model.evalDisplacementSubproblem(
                uSub: uSub, alphaNodes: aNodes, mu: mu, substrateHistory: hist, preconditionerFloor: false
            )
            var maxRuDiff = 0.0
            for iu in 0..<mesh.nFreeU {
                maxRuDiff = max(maxRuDiff, abs(rU[iu] - st.residual[mesh.uSubToCoupled[iu]]))
            }
            #expect(maxRuDiff < 1e-12)

            // 3. Exact central FD of E -> R and R -> K*v
            let eps = 1e-6
            var v = [Double](repeating: 0.0, count: nFree)
            for i in 0..<nFree { v[i] = sin(Double(i + 2) * 0.47) }
            let vNorm = sqrt(v.reduce(0.0) { $0 + $1 * $1 })
            for i in 0..<nFree { v[i] /= vNorm }
            var zP = z, zM = z
            for i in 0..<nFree { zP[i] += eps * v[i]; zM[i] -= eps * v[i] }
            let sP = model.evalState(wFree: zP, mu: mu, needJac: false, substrateHistory: hist)
            let sM = model.evalState(wFree: zM, mu: mu, needJac: false, substrateHistory: hist)
            let dirFD = (sP.energy - sM.energy) / (2.0 * eps)
            let dirAnal = zip(st.residual, v).reduce(0.0) { $0 + $1.0 * $1.1 }
            #expect(abs(dirAnal - dirFD) / max(1.0, abs(dirFD)) < 1e-7)

            if case .sparse(let kCSC) = st.stiffness {
                let kv = kCSC.matVec(v)
                var maxKvErr = 0.0
                for i in 0..<nFree {
                    let fdKv = (sP.residual[i] - sM.residual[i]) / (2.0 * eps)
                    maxKvErr = max(maxKvErr, abs(kv[i] - fdKv))
                }
                #expect(maxKvErr < 1e-6, "Tangent stiffness K*v must match FD (\(kind), H=\(hardH)), err=\(maxKvErr)")

                // Also verify K_uu * vU matches FD
                var vU = [Double](repeating: 0.0, count: mesh.nFreeU)
                for iu in 0..<mesh.nFreeU { vU[iu] = v[mesh.uSubToCoupled[iu]] }
                let kuVu = kUU.matVec(vU)
                var uP = uSub, uM = uSub
                for iu in 0..<mesh.nFreeU { uP[iu] += eps * vU[iu]; uM[iu] -= eps * vU[iu] }
                let (rUP, _, _) = model.evalDisplacementSubproblem(uSub: uP, alphaNodes: aNodes, mu: mu, substrateHistory: hist)
                let (rUM, _, _) = model.evalDisplacementSubproblem(uSub: uM, alphaNodes: aNodes, mu: mu, substrateHistory: hist)
                var maxKuErr = 0.0
                for iu in 0..<mesh.nFreeU {
                    maxKuErr = max(maxKuErr, abs(kuVu[iu] - (rUP[iu] - rUM[iu]) / (2.0 * eps)))
                }
                #expect(maxKuErr < 1e-6, "K_uu * vU must match FD (\(kind), H=\(hardH)), err=\(maxKuErr)")
            } else {
                Issue.record("Expected sparse stiffness matrix")
            }

            // 4. Energy continuity across commitSubstrateHistory (P1-1: zero sawtooth jump!)
            if kind == .elastoplastic {
                let committed = model.commitSubstrateHistory(zFree: z, previous: hist)
                let stAfter = model.evalState(wFree: z, mu: mu, needJac: false, substrateHistory: committed)
                #expect(abs(stAfter.energy - st.energy) < 1e-12, "Total energy must be continuous across history commit")
                // Unloading hysteresis: returning to w = 0 retains permanent slip p > 0 and nonzero restoring traction
                let zZero = [Double](repeating: 0.0, count: nFree)
                let slipUnloaded = model.nodalSubstrateSlip(zFree: zZero, previous: committed)
                #expect((slipUnloaded.max() ?? 0.0) > 1e-3, "Elastoplastic substrate must retain permanent slip on unloading")
            }
        }
    }

    @Test("Yielding elastoplastic substrate: L-BFGS & AM+PDAS convergence (H=0 perfectly plastic) and slip snapshot")
    func yieldingSubstrateQuasiStaticFractureConvergence() {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let mesh = QuadMesh2D(nx: 12, ny: 10, lx: 2.0, ly: 1.5, bcX: .periodic, bcY: .periodic, pinRigidModes: false)

        let modelElastoplastic = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.25, ell: 0.14, lam2: 0.85,
            substratePlasticity: .elastoplastic, substrateYieldStress: 0.05, substrateHardeningH: 0.0,
            loadingKind: .equibiaxial, notchKind: .centerNotch,
            mesh: mesh
        )

        // 1. Quasi-Static L-BFGS with perfectly plastic (H_s = 0) elastoplastic substrate
        let optsLBFGS = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 1.2, nLoadSteps: 6,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 10, gradTol: 1e-4,
            noiseAmplitude: 0.0, computeStability: false
        )
        let (treeL, _) = PhaseFieldLBFGSSolver.runQuasiStatic(model: modelElastoplastic, options: optsLBFGS)
        #expect(treeL.branches.count == 1)
        let ptsL = treeL.branches[0].points
        #expect(ptsL.count == 7)
        if let last = ptsL.last {
            #expect(last.energy.isFinite && last.force.isFinite)
            #expect(last.substrateSlip?.count == mesh.nNodes)
            #expect((last.substrateSlip?.max() ?? 0.0) > 1e-4, "Yielding substrate around center crack should accumulate plastic slip")
            let snap = modelElastoplastic.fieldSnapshot2D(zFree: last.w, mu: last.mu, nodalSubstrateSlip: last.substrateSlip)
            #expect(snap.substrateSlip?.count == (mesh.nx + 1) * (mesh.ny + 1))
        }

        // 2. Irreversible AM+PDAS with isotropic film + perfectly plastic (H_s = 0) elastoplastic substrate (verifies P0-1 & P0-2!)
        var amOpts = ExplorerOptions()
        amOpts.continuation.muMin = 0.0
        amOpts.continuation.muMax = 1.2
        amOpts.irreversibleLoadSteps = 6
        let treeAM = PhaseFieldSolvers.runIrreversibleEvolution(model: modelElastoplastic, options: amOpts)
        #expect(treeAM.branches.count == 1)
        let ptsAM = treeAM.branches[0].points
        #expect(ptsAM.count == 7)
        if let lastAM = ptsAM.last {
            #expect(lastAM.energy.isFinite && lastAM.force.isFinite)
            #expect((lastAM.substrateSlip?.max() ?? 0.0) > 1e-4)
        }
    }

    @Test("J₂ substrate material exact FD energy/stress/consistent-tangent, commit continuity & unloading hysteresis")
    func testJ2SubstrateMaterialExactFDAndHysteresis() {
        let h = 1e-6
        let testStrains: [(Double, Double, Double)] = [
            (0.28, -0.09, 0.14),   // Deep plastic flow
            (0.18, 0.12, -0.08),   // Biaxial plastic flow
        ]
        let priorStates: [(Double, Double, Double, Double)] = [
            (0.0, 0.0, 0.0, 0.0),
            (0.012, -0.008, 0.006, 0.02)
        ]

        for planeKind in PlaneElasticityKind.allCases {
            for hardH in [0.0, 0.12] {
                let mat = J2SubstrateMaterial2D(
                    youngE: 1.8, poissonNu: 0.32, planeKind: planeKind,
                    yieldStress: 0.14, hardeningH: hardH, thicknessRatio: 2.0
                )
                for (ep11Old, ep22Old, gp12Old, pOld) in priorStates {
                    for (e11, e22, g12) in testStrains {
                        let ev = mat.evaluate(
                            e11: e11, e22: e22, g12: g12,
                            ep11Old: ep11Old, ep22Old: ep22Old, gp12Old: gp12Old, pOld: pOld
                        )
                        #expect(ev.energy.isFinite && ev.vonMises.isFinite && ev.pNew > pOld + 1e-5)

                        let dirs: [(Double, Double, Double)] = [(1, 0, 0), (0, 1, 0), (0, 0, 1)]
                        let sig = [ev.sig11, ev.sig22, ev.sig12]
                        let cRows: [[Double]] = [
                            [ev.cAlg.c00, ev.cAlg.c01, ev.cAlg.c02],
                            [ev.cAlg.c01, ev.cAlg.c11, ev.cAlg.c12],
                            [ev.cAlg.c02, ev.cAlg.c12, ev.cAlg.c22]
                        ]
                        for (j, d) in dirs.enumerated() {
                            let evP = mat.evaluate(
                                e11: e11 + h * d.0, e22: e22 + h * d.1, g12: g12 + h * d.2,
                                ep11Old: ep11Old, ep22Old: ep22Old, gp12Old: gp12Old, pOld: pOld
                            )
                            let evM = mat.evaluate(
                                e11: e11 - h * d.0, e22: e22 - h * d.1, g12: g12 - h * d.2,
                                ep11Old: ep11Old, ep22Old: ep22Old, gp12Old: gp12Old, pOld: pOld
                            )
                            let fdSig = (evP.energy - evM.energy) / (2.0 * h)
                            #expect(abs(fdSig - sig[j]) < 1e-8)

                            let sigP = [evP.sig11, evP.sig22, evP.sig12]
                            let sigM = [evM.sig11, evM.sig22, evM.sig12]
                            for i in 0..<3 {
                                let fdC = (sigP[i] - sigM[i]) / (2.0 * h)
                                #expect(abs(fdC - cRows[i][j]) < 1e-7)
                            }
                        }

                        // Commit continuity: psi(e; ep_new, p_new) == psi(e; ep_old, p_old)
                        let evCont = mat.evaluate(
                            e11: e11, e22: e22, g12: g12,
                            ep11Old: ev.ep11New, ep22Old: ev.ep22New, gp12Old: ev.gp12New, pOld: ev.pNew
                        )
                        #expect(abs(evCont.energy - ev.energy) < 1e-12)
                        #expect(abs(evCont.sig11 - ev.sig11) < 1e-12)
                        #expect(abs(evCont.sig22 - ev.sig22) < 1e-12)
                        #expect(abs(evCont.sig12 - ev.sig12) < 1e-12)
                        #expect(abs(evCont.pNew - ev.pNew) < 1e-14)

                        // Elastic unloading inside yield surface: p freezes when strain returns halfway toward ep_new
                        let evUnload = mat.evaluate(
                            e11: ev.ep11New + 0.5 * (e11 - ev.ep11New),
                            e22: ev.ep22New + 0.5 * (e22 - ev.ep22New),
                            g12: ev.gp12New + 0.5 * (g12 - ev.gp12New),
                            ep11Old: ev.ep11New, ep22Old: ev.ep22New, gp12Old: ev.gp12New, pOld: ev.pNew
                        )
                        #expect(abs(evUnload.pNew - ev.pNew) < 1e-13)
                        #expect(evUnload.vonMises < ev.vonMises * 0.6)

                        // Zero-stress state: in plane stress sigma_33 = 0 so (e11,e22,g12) == ep_new gives exact zero stress;
                        // in plane strain ep_33 = -(ep_11+ep_22) != 0 leaves out-of-plane Poisson self-stress.
                        let evResidual = mat.evaluate(
                            e11: ev.ep11New, e22: ev.ep22New, g12: ev.gp12New,
                            ep11Old: ev.ep11New, ep22Old: ev.ep22New, gp12Old: ev.gp12New, pOld: ev.pNew
                        )
                        #expect(abs(evResidual.pNew - ev.pNew) < 1e-13)
                        if planeKind == .planeStress {
                            #expect(abs(evResidual.sig11) < 1e-12 && abs(evResidual.sig22) < 1e-12 && abs(evResidual.sig12) < 1e-12)
                        }
                        // Returning total strain all the way to 0 leaves non-zero residual stress (reverse hysteresis)
                        let evZero = mat.evaluate(
                            e11: 0.0, e22: 0.0, g12: 0.0,
                            ep11Old: ev.ep11New, ep22Old: ev.ep22New, gp12Old: ev.gp12New, pOld: ev.pNew
                        )
                        #expect(abs(evZero.sig11) > 1e-3 || abs(evZero.sig22) > 1e-3 || abs(evZero.sig12) > 1e-3)
                    }
                }
            }

            // Linear elastic continuum substrate mode: zero plastic strain and exact elastic FD at arbitrary strain
            let matEl = J2SubstrateMaterial2D(
                law: .linearElastic, youngE: 1.8, poissonNu: 0.32, planeKind: planeKind,
                yieldStress: 0.14, hardeningH: 0.0, thicknessRatio: 2.0
            )
            let (e11, e22, g12) = testStrains[0]
            let evEl = matEl.evaluate(e11: e11, e22: e22, g12: g12, ep11Old: 0, ep22Old: 0, gp12Old: 0, pOld: 0)
            #expect(evEl.pNew == 0.0 && evEl.ep11New == 0.0 && evEl.ep22New == 0.0 && evEl.gp12New == 0.0)
            let sigEl = [evEl.sig11, evEl.sig22, evEl.sig12]
            let cElRows: [[Double]] = [
                [evEl.cAlg.c00, evEl.cAlg.c01, evEl.cAlg.c02],
                [evEl.cAlg.c01, evEl.cAlg.c11, evEl.cAlg.c12],
                [evEl.cAlg.c02, evEl.cAlg.c12, evEl.cAlg.c22]
            ]
            for (j, d) in [(1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)].enumerated() {
                let evP = matEl.evaluate(e11: e11 + h * d.0, e22: e22 + h * d.1, g12: g12 + h * d.2, ep11Old: 0, ep22Old: 0, gp12Old: 0, pOld: 0)
                let evM = matEl.evaluate(e11: e11 - h * d.0, e22: e22 - h * d.1, g12: g12 - h * d.2, ep11Old: 0, ep22Old: 0, gp12Old: 0, pOld: 0)
                #expect(abs((evP.energy - evM.energy) / (2.0 * h) - sigEl[j]) < 1e-8)
                let sP = [evP.sig11, evP.sig22, evP.sig12]
                let sM = [evM.sig11, evM.sig22, evM.sig12]
                for i in 0..<3 {
                    #expect(abs((sP[i] - sM[i]) / (2.0 * h) - cElRows[i][j]) < 1e-8)
                }
            }
        }
    }

    @Test("5-DOF Bilayer model exact FD gradient, conjugate force & SPD 3-block Cholesky")
    func testBilayerModelExactFD5DOF() {
        let model = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1,
            gc: 0.45,
            ell: 0.14,
            kRes: 1e-5,
            lam2: 0.45,
            interfacePlasticity: .elastoplastic,
            interfaceYieldStress: 0.12,
            interfaceHardeningH: 0.04,
            substrate: J2SubstrateMaterial2D(
                youngE: 0.45, poissonNu: 0.33, planeKind: .planeStress,
                yieldStress: 0.11, hardeningH: 0.0, thicknessRatio: 1.6
            ),
            loadingKind: .equibiaxial,
            nx: 4, ny: 4, lx: 1.0, ly: 0.85,
            bcX: .periodic, bcY: .periodic,
            meshJitter: 0.15, meshJitterSeed: 77
        )

        let mu = 0.65
        var z = [Double](repeating: 0.0, count: model.nFreeDOFs)
        for i in 0..<model.nFreeDOFs {
            z[i] = 0.045 * sin(Double(i + 1) * 0.73) + 0.025 * cos(Double(i + 2) * 1.19)
        }
        // Shift damage DOFs to moderate values in (0, 0.7) for clean smooth AT1 derivative & Miehe active strain
        let fMesh = model.film.mesh
        for nd in 0..<fMesh.nNodes {
            let da = fMesh.alphaNodeToCoupled[nd]
            z[da] = 0.25 + 0.12 * sin(Double(nd + 1) * 0.61)
        }

        var subHist = model.makeZeroSubstratePlasticHistory()
        var intHist = model.makeZeroInterfaceSlipHistory()
        for gp in 0..<subHist.count {
            subHist.ep11[gp] = 0.004 * cos(Double(gp) * 0.4)
            subHist.ep22[gp] = -0.002 * sin(Double(gp) * 0.5)
            subHist.gp12[gp] = 0.0015 * sin(Double(gp) * 0.7)
            subHist.p[gp] = 0.005
            intHist.wp1[gp] = 0.002 * sin(Double(gp) * 0.3)
            intHist.wp2[gp] = -0.0015 * cos(Double(gp) * 0.8)
            intHist.p[gp] = 0.003
        }

        let eval0 = model.evalEnergyAndGradient(zFree: z, mu: mu, subPlasticHistory: subHist, intSlipHistory: intHist)
        #expect(eval0.valid)
        #expect(eval0.gradient.count == model.nFreeDOFs)
        #expect(abs(eval0.force - (eval0.filmStress + model.substrate.thicknessRatio * eval0.substrateStress)) < 1e-12)

        let h = 1e-6
        var maxGradErr = 0.0
        for dof in 0..<model.nFreeDOFs {
            var zp = z
            zp[dof] += h
            var zm = z
            zm[dof] -= h
            let ep = model.evalEnergyAndGradient(zFree: zp, mu: mu, subPlasticHistory: subHist, intSlipHistory: intHist)
            let em = model.evalEnergyAndGradient(zFree: zm, mu: mu, subPlasticHistory: subHist, intSlipHistory: intHist)
            let fd = (ep.energy - em.energy) / (2.0 * h)
            let err = abs(fd - eval0.gradient[dof])
            if err > maxGradErr { maxGradErr = err }
        }
        #expect(maxGradErr < 1e-7, "Max 5-DOF gradient FD error = \(maxGradErr)")

        // Exact dE/dmu == total conjugate force sigma_tot = sigma_film + eta_h * sigma_sub
        let epMu = model.evalEnergyAndGradient(zFree: z, mu: mu + h, subPlasticHistory: subHist, intSlipHistory: intHist)
        let emMu = model.evalEnergyAndGradient(zFree: z, mu: mu - h, subPlasticHistory: subHist, intSlipHistory: intHist)
        let fdForce = (epMu.energy - emMu.energy) / (2.0 * h)
        #expect(abs(fdForce - eval0.force) < 1e-7)

        // Pre-yield homogeneous state must have zero excess energy ΔE = 0
        let muHom = 0.05
        let zHom = model.homogeneousState(mu: muHom)
        let evalHom = model.evalEnergyAndGradient(zFree: zHom, mu: muHom)
        let extraHom = model.stateExtra(from: evalHom, zFree: zHom, mu: muHom)
        #expect(abs(extraHom.dE) < 1e-12, "Homogeneous bilayer excess energy ΔE should vanish, got \(extraHom.dE)")

        // Strictly SPD 3-block preconditioner must factor cleanly even with H_s = 0 and yielding interface
        let (kUf, kUs, hA) = model.assembleBlock3SPDPreconditioner(
            zFree: z, mu: mu, undamaged: false,
            subPlasticHistory: subHist, intSlipHistory: intHist
        )
        let cholUf = SparseCholeskyFactor(matrix: kUf)
        let cholUs = SparseCholeskyFactor(matrix: kUs)
        let cholA = SparseCholeskyFactor(matrix: hA)
        let rhsU = [Double](repeating: 1.0, count: kUf.n)
        let rhsS = [Double](repeating: 1.0, count: kUs.n)
        let rhsA = [Double](repeating: 1.0, count: hA.n)
        let solUf = cholUf.solve(rhsU)
        let solUs = cholUs.solve(rhsS)
        let solA = cholA.solve(rhsA)
        #expect(solUf.allSatisfy { $0.isFinite })
        #expect(solUs.allSatisfy { $0.isFinite })
        #expect(solA.allSatisfy { $0.isFinite })
    }

    @Test("5-DOF Bilayer Quasi-Static L-BFGS convergence, substrate plastic localization & snapshot fields")
    func testBilayerQuasiStaticLBFGSConvergenceAndLocalization() {
        let configs: [(PlaneElasticityKind, Double)] = [
            (.planeStress, 0.02),
            (.planeStrain, 0.0)
        ]

        for (planeKind, hardH) in configs {
            let model = BilayerFracture2DModel(
                material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: planeKind, split: .isotropic),
                pfKind: .at2,
                gc: 0.35,
                ell: 0.14,
                kRes: 1e-5,
                lam2: 0.55,
                interfacePlasticity: .linearElastic,
                substrate: J2SubstrateMaterial2D(
                    youngE: 0.35, poissonNu: 0.34, planeKind: planeKind,
                    yieldStress: 0.12, hardeningH: hardH, thicknessRatio: 1.8
                ),
                irreversible: true,
                loadingKind: .uniaxialStrain,
                notchKind: .centerNotch,
                nx: 12, ny: 8, lx: 1.6, ly: 1.0,
                bcX: .periodic, bcY: .periodic
            )

            let opts = PhaseFieldLBFGSOptions(
                muMin: 0.0,
                muMax: 1.25,
                nLoadSteps: 10,
                backend: .nativeSwift,
                preconditioner: .adaptiveBlockSPD,
                historyM: 12,
                maxLBFGSIters: 180,
                gradTol: 1e-5,
                noiseAmplitude: 0.0,
                recordInnerHistory: true,
                innerFrameStride: 5
            )

            let (tree, stats) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(model: model, options: opts)
            #expect(tree.branches.count == 1)
            let pts = tree.branches[0].points
            #expect(pts.count == 11)
            #expect(stats.maxConstraintViolation < 1e-4)

            if let last = pts.last {
                #expect(last.energy.isFinite && last.force.isFinite)
                #expect(last.extra.maxDamage > 0.35, "Film should localize crack around center notch")
                #expect(last.extra.filmStress.isFinite)
                #expect(abs(last.force - last.extra.filmStress) > 1e-3, "Thick J2 substrate should contribute to total stress")

                let nNodes = model.mesh.nNodes
                #expect(last.substratePlasticStrain?.count == nNodes)
                #expect(last.substrateVonMises?.count == nNodes)
                let pMax = last.substratePlasticStrain?.max() ?? 0.0
                let pMin = last.substratePlasticStrain?.min() ?? 0.0
                #expect(pMax > 1e-4, "Elastoplastic J2 substrate must yield beneath film crack")
                #expect(pMax > pMin * 1.15, "Plastic strain should localize near the crack zone rather than staying uniform")

                let snap = model.fieldSnapshot2D(
                    zFree: last.w,
                    mu: last.mu,
                    nodalSubstrateSlip: last.substrateSlip,
                    nodalSubstratePlasticStrain: last.substratePlasticStrain,
                    nodalSubstrateVonMises: last.substrateVonMises
                )
                let expectedPts = (model.mesh.nx + 1) * (model.mesh.ny + 1)
                #expect(snap.substratePlasticStrain?.count == expectedPts)
                #expect(snap.substrateVonMises?.count == expectedPts)
                #expect(snap.substratePlasticStrain?.allSatisfy { $0.isFinite && $0 >= 0.0 } == true)
                #expect(snap.substrateVonMises?.allSatisfy { $0.isFinite && $0 >= 0.0 } == true)

                let csv = BranchExporter.exportFieldSnapshot2DCSV(snapshot: snap)
                let firstLine = csv.split(separator: "\n").first.map(String.init) ?? ""
                #expect(firstLine.contains("p_sub") && firstLine.contains("sigma_sub"))
            } else {
                Issue.record("Expected non-empty bilayer trajectory")
            }
        }

        // Elastic-only 5-DOF substrate run skips plastic strain history & omits p_sub while keeping sigma_sub
        let elasticSubModel = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic),
            pfKind: .at2, gc: 0.35, ell: 0.14, kRes: 1e-5, lam2: 0.55,
            interfacePlasticity: .linearElastic,
            substrate: J2SubstrateMaterial2D(
                law: .linearElastic, youngE: 0.35, poissonNu: 0.34, planeKind: .planeStress,
                yieldStress: 0.12, hardeningH: 0.0, thicknessRatio: 1.8
            ),
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            nx: 10, ny: 8, lx: 1.4, ly: 1.0, bcX: .periodic, bcY: .periodic
        )
        let elasticOpts = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 1.15, nLoadSteps: 8, backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 12, maxLBFGSIters: 160, gradTol: 1e-5, noiseAmplitude: 0.0
        )
        let (elTree, _) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(model: elasticSubModel, options: elasticOpts)
        #expect(elTree.branches.count == 1)
        if let lastEl = elTree.branches[0].points.last {
            #expect(lastEl.substratePlasticStrain == nil)
            #expect(lastEl.substrateVonMises?.count == elasticSubModel.mesh.nNodes)
            let snapEl = elasticSubModel.fieldSnapshot2D(
                zFree: lastEl.w, mu: lastEl.mu,
                nodalSubstrateSlip: lastEl.substrateSlip,
                nodalSubstratePlasticStrain: lastEl.substratePlasticStrain,
                nodalSubstrateVonMises: lastEl.substrateVonMises
            )
            #expect(snapEl.substratePlasticStrain == nil)
            #expect(snapEl.substrateVonMises?.count == (elasticSubModel.mesh.nx + 1) * (elasticSubModel.mesh.ny + 1))
            let csvEl = BranchExporter.exportFieldSnapshot2DCSV(snapshot: snapEl)
            let hdrEl = csvEl.split(separator: "\n").first.map(String.init) ?? ""
            #expect(!hdrEl.contains("p_sub") && hdrEl.contains("sigma_sub"))
        } else {
            Issue.record("Expected non-empty elastic-substrate bilayer trajectory")
        }
    }

    @Test("XRD intact-film stress outputs (<sigma_11>, <sigma_22>, f_intact) across 2D models, live traces, CSV, and legacy Codable")
    func testXRDIntactFilmStressOutputs() throws {
        // 1. Homogeneous intact film under Custom Tensor E_0 = (1, -0.35, 0) (Cr nu_f=0.21 on PI nu_s=0.35)
        let nx = 8, ny = 4
        let nuF = 0.21, nuS = 0.35, youngE = 1.0
        let muVal = 0.02
        let mesh = QuadMesh2D(nx: nx, ny: ny, lx: 1.0, ly: 0.5, bcX: .periodic, bcY: .periodic)
        let pfModel = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: youngE, poissonNu: nuF, planeKind: .planeStress, split: .isotropic),
            pfKind: .at1, gc: 1e-4, ell: 0.08, kRes: 1e-6, intactAlphaThreshold: 0.10,
            lam2: .infinity, irreversible: true,
            loadingKind: .custom, customE0: (1.0, -nuS, 0.0),
            mesh: mesh
        )
        let zZero = pfModel.homogeneousState(mu: muVal)
        let geHom = pfModel.evalEnergyAndGradient(zFree: zZero, mu: muVal)
        let stHom = pfModel.evalState(wFree: zZero, mu: muVal, needJac: false)
        let prefactor = (1.0 + pfModel.kRes) * youngE / (1.0 - nuF * nuF)
        let expS11 = prefactor * (1.0 - nuF * nuS) * muVal
        let expS22 = prefactor * (nuF - nuS) * muVal
        let expVM = sqrt(expS11 * expS11 - expS11 * expS22 + expS22 * expS22)
        #expect(abs(geHom.intactAreaFraction - 1.0) < 1e-12)
        #expect(abs(geHom.intactStress11 - expS11) < 1e-12)
        #expect(abs(geHom.intactStress22 - expS22) < 1e-12)
        #expect(abs(geHom.intactVonMises - expVM) < 1e-12)
        #expect(geHom.intactStress11Std < 1e-12 && geHom.intactStress22Std < 1e-12 && geHom.intactVonMisesStd < 1e-12)
        #expect(abs(stHom.extra.intactAreaFraction - 1.0) < 1e-12)
        #expect(abs(stHom.extra.intactStress11 - expS11) < 1e-12)
        #expect(abs(stHom.extra.intactStress22 - expS22) < 1e-12)
        #expect(abs(stHom.extra.intactVonMises - expVM) < 1e-12)
        #expect(stHom.extra.intactStress11Std < 1e-12 && stHom.extra.intactStress22Std < 1e-12 && stHom.extra.intactVonMisesStd < 1e-12)

        // 2. Partially cracked state: set alpha = 1 along a vertical strip of nodes (ix in {3, 4}) -> all GPs in strips ex in {2,3,4} see aVal >= 0.25 > 0.10
        var zCrack = zZero
        for ix in [3, 4] {
            for iy in 0..<mesh.nNodeY {
                let nd = ix * mesh.nNodeY + iy
                zCrack[mesh.alphaNodeToCoupled[nd]] = 1.0
            }
        }
        let geCrk = pfModel.evalEnergyAndGradient(zFree: zCrack, mu: muVal)
        let stCrk = pfModel.evalState(wFree: zCrack, mu: muVal, needJac: false)
        #expect(geCrk.intactAreaFraction > 0.2 && geCrk.intactAreaFraction < 0.8)
        #expect(abs(geCrk.intactAreaFraction - stCrk.extra.intactAreaFraction) < 1e-12)
        // Inside undamaged fragments (aVal == 0), isotropic stress matches exact (expS11, expS22),
        // whereas total-domain average (E_0 projection or raw sigma_11 average) is diluted by the damaged strip.
        #expect(abs(geCrk.intactStress11 - expS11) < 1e-12)
        #expect(abs(geCrk.intactStress22 - expS22) < 1e-12)
        #expect(abs(stCrk.extra.intactStress11 - expS11) < 1e-12)
        #expect(abs(stCrk.extra.intactStress22 - expS22) < 1e-12)
        #expect(geCrk.intactStress11 > stCrk.force)

        // 2b. Heterogeneous intact stress state -> non-zero Std / Var and exact parity across evalState, GE, Bilayer, and Buckling
        var zHet = zCrack
        for ix in 0..<mesh.nNodeX {
            for iy in 0..<mesh.nNodeY {
                let nd = ix * mesh.nNodeY + iy
                let xVal = mesh.nodeX[nd]
                let pert = 0.002 * sin(2.0 * .pi * xVal)
                if mesh.u1DOF[nd] >= 0 {
                    zHet[mesh.u1DOF[nd]] += pert
                }
            }
        }
        let geHet = pfModel.evalEnergyAndGradient(zFree: zHet, mu: muVal)
        let stHet = pfModel.evalState(wFree: zHet, mu: muVal, needJac: false)
        #expect(geHet.intactStress11Std > 1e-4)
        #expect(geHet.intactStress22Std > 1e-5)
        #expect(geHet.intactVonMisesStd > 1e-4)
        #expect(abs(geHet.intactVonMises - stHet.extra.intactVonMises) < 1e-12)
        #expect(abs(geHet.intactStress11Std - stHet.extra.intactStress11Std) < 1e-12)
        #expect(abs(geHet.intactStress22Std - stHet.extra.intactStress22Std) < 1e-12)
        #expect(abs(geHet.intactVonMisesStd - stHet.extra.intactVonMisesStd) < 1e-12)

        // 3. Bilayer (5-DOF) & Buckling (6-DOF) parity on the same cracked & heterogeneous state
        let bilayer = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: youngE, poissonNu: nuF, planeKind: .planeStress, split: .isotropic),
            pfKind: .at1, gc: 1e-4, ell: 0.08, kRes: 1e-6, intactAlphaThreshold: 0.10,
            lam2: 0.80,
            substrate: J2SubstrateMaterial2D(law: .linearElastic, youngE: 0.02, poissonNu: nuS, planeKind: .planeStress, thicknessRatio: 10.0),
            irreversible: true, loadingKind: .custom, customE0: (1.0, -nuS, 0.0),
            nx: nx, ny: ny, lx: 1.0, ly: 0.5, bcX: .periodic, bcY: .periodic
        )
        var zBi = bilayer.homogeneousState(mu: muVal)
        for ix in 0..<bilayer.film.mesh.nNodeX {
            for iy in 0..<bilayer.film.mesh.nNodeY {
                let nd = ix * bilayer.film.mesh.nNodeY + iy
                zBi[bilayer.film.mesh.alphaNodeToCoupled[nd]] = zHet[mesh.alphaNodeToCoupled[nd]]
                if bilayer.film.mesh.u1DOF[nd] >= 0 && mesh.u1DOF[nd] >= 0 {
                    zBi[bilayer.film.mesh.u1DOF[nd]] = zHet[mesh.u1DOF[nd]]
                }
            }
        }
        let geBi = bilayer.evalEnergyAndGradient(zFree: zBi, mu: muVal)
        let exBi = bilayer.stateExtra(from: geBi, zFree: zBi, mu: muVal)
        #expect(abs(geBi.intactAreaFraction - geHet.intactAreaFraction) < 1e-12)
        #expect(abs(geBi.intactStress11 - geHet.intactStress11) < 1e-12)
        #expect(abs(geBi.intactStress22 - geHet.intactStress22) < 1e-12)
        #expect(abs(geBi.intactVonMises - geHet.intactVonMises) < 1e-12)
        #expect(abs(geBi.intactStress11Std - geHet.intactStress11Std) < 1e-12)
        #expect(abs(geBi.intactStress22Std - geHet.intactStress22Std) < 1e-12)
        #expect(abs(geBi.intactVonMisesStd - geHet.intactVonMisesStd) < 1e-12)
        #expect(exBi.intactStress11 == geBi.intactStress11)
        #expect(exBi.intactVonMises == geBi.intactVonMises)
        #expect(exBi.intactStress11Std == geBi.intactStress11Std)

        let buckModel = BucklingFracture2DModel(
            base: .singleLayer(pfModel),
            outOfPlane: OutOfPlanePlateConfig2D(enabled: true, thicknessHf: 0.05, foundationKind: .bilateralWinkler, kPerp: 1.0)
        )
        var zBuck = buckModel.homogeneousState(mu: muVal)
        for i in 0..<zHet.count { zBuck[i] = zHet[i] }
        let geBuck = buckModel.evalEnergyAndGradient(zFree: zBuck, mu: muVal)
        let exBuck = buckModel.stateExtra(from: geBuck, zFree: zBuck, mu: muVal)
        #expect(abs(geBuck.intactAreaFraction - geHet.intactAreaFraction) < 1e-12)
        #expect(abs(geBuck.intactStress11 - geHet.intactStress11) < 1e-12)
        #expect(abs(geBuck.intactStress22 - geHet.intactStress22) < 1e-12)
        #expect(abs(geBuck.intactVonMises - geHet.intactVonMises) < 1e-12)
        #expect(abs(geBuck.intactStress11Std - geHet.intactStress11Std) < 1e-12)
        #expect(abs(geBuck.intactStress22Std - geHet.intactStress22Std) < 1e-12)
        #expect(abs(geBuck.intactVonMisesStd - geHet.intactVonMisesStd) < 1e-12)
        #expect(exBuck.intactStress22 == geBuck.intactStress22)
        #expect(exBuck.intactVonMisesStd == geBuck.intactVonMisesStd)

        // 4. Live inner events + CSV export + BifurcationMeasure + legacy Codable compatibility
        let box = SendableRecordsBox()
        let opts = PhaseFieldLBFGSOptions(
            muMin: 0.01, muMax: 0.02, nLoadSteps: 2, backend: .nativeSwift, preconditioner: .fixedUndamagedMTM,
            historyM: 8, maxLBFGSIters: 40, gradTol: 1e-6, noiseAmplitude: 0.0,
            recordInnerHistory: true, emitLiveInnerStates: true
        )
        let (tree, _) = PhaseFieldLBFGSSolver.runQuasiStatic(
            model: pfModel, options: opts,
            onInnerEvent: { ev in box.append(ev.record) }
        )
        let liveRecords = box.snapshot()
        #expect(!liveRecords.isEmpty)
        #expect(liveRecords.allSatisfy {
            $0.intactStress11.isFinite && $0.intactStress22.isFinite && $0.intactVonMises.isFinite
                && $0.intactStress11Std.isFinite && $0.intactStress22Std.isFinite && $0.intactVonMisesStd.isFinite
                && $0.intactAreaFraction.isFinite
        })

        if let lastBP = tree.branches.first?.points.last {
            #expect(abs(BifurcationMeasure.intactStress11.value(for: lastBP, ne: nx) - lastBP.extra.intactStress11) < 1e-12)
            #expect(abs(BifurcationMeasure.intactStress22.value(for: lastBP, ne: nx) - lastBP.extra.intactStress22) < 1e-12)
            #expect(abs(BifurcationMeasure.intactVonMises.value(for: lastBP, ne: nx) - lastBP.extra.intactVonMises) < 1e-12)
            #expect(abs(BifurcationMeasure.intactStress11Std.value(for: lastBP, ne: nx) - lastBP.extra.intactStress11Std) < 1e-12)
            #expect(abs(BifurcationMeasure.intactStress22Std.value(for: lastBP, ne: nx) - lastBP.extra.intactStress22Std) < 1e-12)
            #expect(abs(BifurcationMeasure.intactVonMisesStd.value(for: lastBP, ne: nx) - lastBP.extra.intactVonMisesStd) < 1e-12)
            #expect(abs(BifurcationMeasure.intactStress11Var.value(for: lastBP, ne: nx) - lastBP.extra.intactStress11Std * lastBP.extra.intactStress11Std) < 1e-12)
            #expect(abs(BifurcationMeasure.intactStress22Var.value(for: lastBP, ne: nx) - lastBP.extra.intactStress22Std * lastBP.extra.intactStress22Std) < 1e-12)
            #expect(abs(BifurcationMeasure.intactVonMisesVar.value(for: lastBP, ne: nx) - lastBP.extra.intactVonMisesStd * lastBP.extra.intactVonMisesStd) < 1e-12)
            #expect(abs(BifurcationMeasure.intactAreaFraction.value(for: lastBP, ne: nx) - lastBP.extra.intactAreaFraction) < 1e-12)
        } else {
            Issue.record("Expected non-empty live sweep branch")
        }

        let csv = BranchExporter.exportCSV(tree: tree, ne: nx, includeTrivial: true)
        let hdr = csv.split(separator: "\n").first.map(String.init) ?? ""
        #expect(hdr.contains("sigma11_intact,sigma22_intact,intact_area_frac,sigma_vm_intact,sigma11_intact_std,sigma22_intact_std,sigma_vm_intact_std,sigma11_intact_var,sigma22_intact_var,sigma_vm_intact_var"))

        // Codable round-trip (including NaN -> nil handling) and decoding legacy JSON without the new keys
        let recWithNaN = InnerIterationRecord(
            id: 7, loadStep: 1, mu: 0.05, outerPass: 0, innerIter: 3, cumulIter: 4, funcEvals: 5,
            energy: 0.1, alEnergy: 0.1, gradNorm: 1e-6, maxViolation: 0.0, gammaAL: 0.0,
            maxAlpha: 0.0, meanAlpha: 0.0
        )
        let encodedRec = try JSONEncoder().encode(recWithNaN)
        let decodedRec = try JSONDecoder().decode(InnerIterationRecord.self, from: encodedRec)
        #expect(decodedRec.intactStress11.isNaN && decodedRec.intactStress22.isNaN && decodedRec.intactVonMises.isNaN && decodedRec.intactAreaFraction.isNaN)
        #expect(decodedRec.intactStress11Std.isNaN && decodedRec.intactStress22Std.isNaN && decodedRec.intactVonMisesStd.isNaN)

        let legacyExtraJSON = """
        {"eHom":0.1,"dE":0.0,"maxField":0.0,"minField":0.0,"phiL1":0.0,"normL2":0.0,"fieldLeft":0.0,"fieldRight":0.0,"fieldMid":0.0,"lam":1.0,"p":0.1,"deviceForceP":0.2}
        """.data(using: .utf8)!
        let decodedLegacyExtra = try JSONDecoder().decode(StateExtra.self, from: legacyExtraJSON)
        #expect(decodedLegacyExtra.intactStress11.isNaN && decodedLegacyExtra.intactStress22.isNaN && decodedLegacyExtra.intactVonMises.isNaN && decodedLegacyExtra.intactAreaFraction.isNaN)
        #expect(decodedLegacyExtra.intactStress11Std.isNaN && decodedLegacyExtra.intactStress22Std.isNaN && decodedLegacyExtra.intactVonMisesStd.isNaN)
        #expect(decodedLegacyExtra.solverGradNorm.isNaN && decodedLegacyExtra.solverConverged.isNaN)

        // 5. Direct IntactStressAccumulator weighted Welford, Chan parallel merge, single GP, zero weight & NaN preservation
        let emptyAcc = IntactStressAccumulator()
        let emptyFin = emptyAcc.finalize()
        #expect(emptyFin.areaFraction == 0.0 && emptyFin.mean11.isNaN && emptyFin.std11.isNaN && emptyFin.stdVM.isNaN)

        var singleAcc = IntactStressAccumulator()
        singleAcc.add(weight: 0.25, s11: 0.3, s22: 0.1, vm: 0.2645751311)
        let singleFin = singleAcc.finalize()
        #expect(abs(singleFin.mean11 - 0.3) < 1e-12 && singleFin.std11 == 0.0 && abs(singleFin.areaFraction - 0.25) < 1e-12)

        let weightedSamples: [(w: Double, s11: Double, s22: Double, vm: Double)] = [
            (0.11, 0.42, -0.05, 0.4471),
            (0.07, 0.18, 0.04, 0.1637),
            (0.19, 0.65, 0.12, 0.5991),
            (0.03, -0.08, -0.02, 0.0721),
            (0.23, 0.51, 0.08, 0.4749),
            (0.17, 0.33, 0.01, 0.3251)
        ]
        var refW = 0.0, refM11 = 0.0, refM22 = 0.0, refMVM = 0.0
        for s in weightedSamples {
            refW += s.w; refM11 += s.w * s.s11; refM22 += s.w * s.s22; refMVM += s.w * s.vm
        }
        refM11 /= refW; refM22 /= refW; refMVM /= refW
        var refV11 = 0.0, refV22 = 0.0, refVVM = 0.0
        for s in weightedSamples {
            refV11 += s.w * (s.s11 - refM11) * (s.s11 - refM11)
            refV22 += s.w * (s.s22 - refM22) * (s.s22 - refM22)
            refVVM += s.w * (s.vm - refMVM) * (s.vm - refMVM)
        }
        let refS11Std = sqrt(refV11 / refW), refS22Std = sqrt(refV22 / refW), refVMStd = sqrt(refVVM / refW)
        var accA = IntactStressAccumulator()
        var accB = IntactStressAccumulator()
        for (idx, s) in weightedSamples.enumerated() {
            if idx < 2 { accA.add(weight: s.w, s11: s.s11, s22: s.s22, vm: s.vm) }
            else { accB.add(weight: s.w, s11: s.s11, s22: s.s22, vm: s.vm) }
        }
        accA.merge(emptyAcc)
        accA.merge(accB)
        let mergedFin = accA.finalize()
        #expect(abs(mergedFin.mean11 - refM11) < 1e-14 && abs(mergedFin.std11 - refS11Std) < 1e-14)
        #expect(abs(mergedFin.mean22 - refM22) < 1e-14 && abs(mergedFin.std22 - refS22Std) < 1e-14)
        #expect(abs(mergedFin.meanVM - refMVM) < 1e-14 && abs(mergedFin.stdVM - refVMStd) < 1e-14)
        #expect(abs(mergedFin.areaFraction - refW) < 1e-14)

        var nanAcc = IntactStressAccumulator()
        nanAcc.add(weight: 0.5, s11: .nan, s22: 0.1, vm: 0.2)
        let nanFin = nanAcc.finalize()
        #expect(nanFin.mean11.isNaN && nanFin.std11.isNaN)

        // 6. Parallel vs serial FEM parity (nElems = 512 >= 512) + fully fractured film (f_int = 0 -> NaN)
        let meshPar = QuadMesh2D(nx: 32, ny: 16, lx: 1.0, ly: 0.5, bcX: .periodic, bcY: .periodic)
        let matPStrain = ElasticMaterial2D(
            youngE: 1.0, poissonNu: 0.30, planeKind: .planeStrain,
            split: .cubic, cubicTextureF: 1.0, cubicAngleDeg: 18.0,
            cubicSingleCrystal: (c11: 247.0, c12: 153.0, c44: 122.0),
            normalizeCubicByYoungE: true
        )
        let pfPar = PhaseFieldFracture2DModel(
            material: matPStrain, pfKind: .at1, gc: 1e-4, ell: 0.08, kRes: 1e-6,
            intactAlphaThreshold: 0.10, lam2: .infinity, irreversible: true,
            loadingKind: .uniaxialStress, mesh: meshPar
        )
        var zPar = pfPar.homogeneousState(mu: muVal)
        for ix in 0..<meshPar.nNodeX {
            for iy in 0..<meshPar.nNodeY {
                let nd = ix * meshPar.nNodeY + iy
                if ix == 6 || ix == 7 { zPar[meshPar.alphaNodeToCoupled[nd]] = 1.0 }
                if meshPar.u1DOF[nd] >= 0 {
                    zPar[meshPar.u1DOF[nd]] += 0.0015 * sin(2.0 * .pi * meshPar.nodeX[nd])
                }
            }
        }
        let gePar = pfPar.evalEnergyAndGradient(zFree: zPar, mu: muVal)
        let stPar = pfPar.evalState(wFree: zPar, mu: muVal, needJac: false)
        #expect(gePar.intactStress11Std > 1e-4 && gePar.intactVonMisesStd > 1e-4)
        #expect(abs(gePar.intactStress11 - stPar.extra.intactStress11) < 1e-12)
        #expect(abs(gePar.intactStress22 - stPar.extra.intactStress22) < 1e-12)
        #expect(abs(gePar.intactVonMises - stPar.extra.intactVonMises) < 1e-12)
        #expect(abs(gePar.intactStress11Std - stPar.extra.intactStress11Std) < 1e-12)
        #expect(abs(gePar.intactStress22Std - stPar.extra.intactStress22Std) < 1e-12)
        #expect(abs(gePar.intactVonMisesStd - stPar.extra.intactVonMisesStd) < 1e-12)
        #expect(abs(gePar.intactAreaFraction - stPar.extra.intactAreaFraction) < 1e-12)

        // Exact planeStrain isotropic von Mises analytic check (s33 = nu * (s11 + s22))
        let matIsoPS = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.30, planeKind: .planeStrain, split: .isotropic)
        let eTest11 = 0.02, eTest22 = -0.006, gTest12 = 0.004
        let evPS = matIsoPS.evaluate(e11: eTest11, e22: eTest22, g12: gTest12)
        let vmPS = matIsoPS.vonMisesStress(
            e11: eTest11, e22: eTest22, g12: gTest12, gDeg: 1.0, ev: evPS,
            s11: evPS.sigPlus.0, s22: evPS.sigPlus.1, s12: evPS.sigPlus.2
        )
        let s33Exp = 0.30 * (evPS.sigPlus.0 + evPS.sigPlus.1)
        let d12 = evPS.sigPlus.0 - evPS.sigPlus.1, d23 = evPS.sigPlus.1 - s33Exp, d31 = s33Exp - evPS.sigPlus.0
        let vmPSExp = sqrt(0.5 * (d12 * d12 + d23 * d23 + d31 * d31) + 3.0 * evPS.sigPlus.2 * evPS.sigPlus.2)
        #expect(abs(vmPS - vmPSExp) < 1e-14)
        #expect(matIsoPS.vonMisesStress(e11: 0, e22: 0, g12: 0, gDeg: 1, ev: evPS, s11: .nan, s22: 0, s12: 0).isNaN)

        // Fully fractured domain -> intactAreaFraction == 0, all means & stds are .nan
        var zFullFrac = zZero
        for nd in 0..<mesh.nNodes { zFullFrac[mesh.alphaNodeToCoupled[nd]] = 1.0 }
        let stFullFrac = pfModel.evalState(wFree: zFullFrac, mu: muVal, needJac: false)
        #expect(stFullFrac.extra.intactAreaFraction == 0.0)
        #expect(stFullFrac.extra.intactStress11.isNaN && stFullFrac.extra.intactVonMises.isNaN && stFullFrac.extra.intactStress11Std.isNaN && stFullFrac.extra.intactVonMisesStd.isNaN)

        // 7. Wolfe MTM + Bilayer 5-DOF + AM-PDAS live InnerIterationRecord propagation
        let biBox = SendableRecordsBox()
        let optsBiWolfe = PhaseFieldLBFGSOptions(
            muMin: 0.005, muMax: 0.015, nLoadSteps: 2, backend: .wolfeMTM, preconditioner: .fixedUndamagedMTM,
            historyM: 8, maxLBFGSIters: 30, gradTol: 1e-6, recordInnerHistory: true, emitLiveInnerStates: true
        )
        let (treeBi, _) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(
            model: bilayer, options: optsBiWolfe, onInnerEvent: { biBox.append($0.record) }
        )
        let biRecs = biBox.snapshot()
        #expect(!biRecs.isEmpty)
        #expect(biRecs.allSatisfy { $0.intactVonMises.isFinite && $0.intactStress11Std.isFinite && $0.intactVonMisesStd.isFinite })
        if let ptBi = treeBi.branches.first?.points.last {
            #expect(ptBi.extra.intactVonMises.isFinite && ptBi.extra.intactStress11Std.isFinite && ptBi.extra.intactVonMisesStd.isFinite)
        }

        let pdasBox = SendableRecordsBox()
        var pdasOpts = ExplorerOptions()
        pdasOpts.continuation.muMin = 0.005
        pdasOpts.continuation.muMax = 0.015
        pdasOpts.irreversibleLoadSteps = 2
        pdasOpts.recordInnerHistory = true
        pdasOpts.emitLiveInnerStates = true
        let pdasRes = PhaseFieldSolvers.runIrreversibleEvolutionWithTrace(
            model: pfModel, options: pdasOpts,
            onInnerEvent: { pdasBox.append($0.record) }
        )
        let pdasRecs = pdasBox.snapshot()
        #expect(!pdasRecs.isEmpty)
        #expect(pdasRecs.allSatisfy { $0.intactVonMises.isFinite && $0.intactStress11Std.isFinite && $0.intactVonMisesStd.isFinite })
        if let ptPDAS = pdasRes.tree.branches.first?.points.last {
            #expect(ptPDAS.extra.intactVonMises.isFinite && ptPDAS.extra.intactStress11Std.isFinite)
        }
    }

    @Test func testSmallGcScaleInvariantConvergenceAndDiagnostics() throws {
        // Reproduces 200 nm Cubic Ni / Kapton physical setup (G_c = 1.2e-5, ell = 0.045, gradTol = 1e-7)
        // across both 3-DOF Winkler and 5-DOF Elastoplastic Bilayer, and both Native and Wolfe MTM backends.
        let matNi = ElasticMaterial2D(
            youngE: 1.0, poissonNu: 0.31, planeKind: .planeStress,
            split: .cubicNoTension, cubicTextureF: 1.0, cubicAngleDeg: 20.0,
            cubicSingleCrystal: (c11: 247.0, c12: 153.0, c44: 122.0),
            normalizeCubicByYoungE: true
        )
        let nx = 18, ny = 18
        let mesh = QuadMesh2D(nx: nx, ny: ny, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic)
        let pf3 = PhaseFieldFracture2DModel(
            material: matNi, pfKind: .at1, gc: 1.2e-5, ell: 0.045, kRes: 1e-6,
            lam2: 1.0, irreversible: true, irreversibilityMode: .monotoneEverywhere,
            loadingKind: .uniaxialStress,
            gcDisorderSigma: 0.08, gcCorrelationLength: 0.15, gcDisorderSeed: 7,
            mesh: mesh
        )
        let bilayer = BilayerFracture2DModel(
            material: matNi, pfKind: .at1, gc: 1.2e-5, ell: 0.045, kRes: 1e-6,
            lam2: 1.0,
            substrate: J2SubstrateMaterial2D(
                law: .linearElastic, youngE: 0.014, poissonNu: 0.35,
                planeKind: .planeStress, thicknessRatio: 250.0
            ),
            irreversible: true, irreversibilityMode: .monotoneEverywhere,
            loadingKind: .uniaxialStress,
            gcDisorderSigma: 0.08, gcCorrelationLength: 0.15, gcDisorderSeed: 7,
            nx: nx, ny: ny, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic
        )

        var backends: [PhaseFieldLBFGSBackend] = [.nativeSwift]
        if PhaseFieldLBFGSBackend.isWolfeBackendAvailable {
            backends.append(.wolfeMTM)
        }

        for backend in backends {
            let opts = PhaseFieldLBFGSOptions(
                muMin: 0.0, muMax: 0.025, nLoadSteps: 6,
                backend: backend, preconditioner: .adaptiveBlockSPD,
                historyM: 15, maxLBFGSIters: 350, gradTol: 1e-7, alMaxOuter: 6, alConstraintTol: 1e-5
            )
            let (tree3, stats3) = PhaseFieldLBFGSSolver.runQuasiStatic(model: pf3, options: opts)
            #expect(stats3.unconvergedSteps == 0, "3-DOF \(backend.rawValue) unconverged steps: \(stats3.unconvergedSteps), maxG=\(stats3.maxStepGradNorm)")
            #expect(stats3.maxStepGradNorm.isFinite && stats3.maxStepGradNorm <= 1.15e-7)
            let pts3 = tree3.branches.first?.points ?? []
            #expect(pts3.count == 7)
            #expect((pts3.last?.extra.maxDamage ?? 0.0) > 0.5, "3-DOF \(backend.rawValue) expected fracture propagation by mu=0.025")
            for pt in pts3 {
                #expect(pt.extra.solverGradNorm.isFinite && pt.extra.solverGradNorm <= 1.15e-7)
                #expect(pt.extra.solverKKTGradNorm.isFinite)
                #expect(pt.extra.solverMaxViol <= 1e-5)
                #expect(pt.extra.solverConverged == 1.0)
                #expect(abs(BifurcationMeasure.solverGradNorm.value(for: pt, ne: nx) - pt.extra.solverGradNorm) < 1e-18)
            }

            let csv3 = BranchExporter.exportCSV(tree: tree3, ne: nx, includeTrivial: false)
            let hdr3 = csv3.split(separator: "\n").first.map(String.init) ?? ""
            #expect(hdr3.contains("solver_grad_norm,solver_kkt_grad_norm,solver_max_viol,solver_iters,solver_converged"))

            let convCSV = BranchExporter.exportLBFGSConvergenceCSV(tree: tree3, gradTol: 1e-7, alTol: 1e-5)
            let convLines = convCSV.split(separator: "\n").map(String.init)
            #expect(convLines.first == "branch_label,step,mu,energy,force,max_alpha,grad_norm_P,kkt_grad_norm_P,grad_tol,max_viol,al_tol,iters,converged")
            #expect(convLines.count == 8) // header + 7 load steps

            let (tree5, stats5) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(model: bilayer, options: opts)
            #expect(stats5.unconvergedSteps == 0, "5-DOF \(backend.rawValue) unconverged steps: \(stats5.unconvergedSteps), maxG=\(stats5.maxStepGradNorm)")
            #expect(stats5.maxStepGradNorm.isFinite && stats5.maxStepGradNorm <= 1.15e-7)
            let pts5 = tree5.branches.first?.points ?? []
            #expect(pts5.count == 7)
            #expect((pts5.last?.extra.maxDamage ?? 0.0) > 0.5, "5-DOF \(backend.rawValue) expected fracture propagation by mu=0.025")
            for pt in pts5 {
                #expect(pt.extra.solverGradNorm.isFinite && pt.extra.solverGradNorm <= 1.15e-7)
                #expect(pt.extra.solverMaxViol <= 1e-5)
                #expect(pt.extra.solverConverged == 1.0)
            }
        }

        // Compact 6-DOF FvK buckling small-Gc convergence check
        let mesh6 = QuadMesh2D(nx: 8, ny: 4, lx: 1.0, ly: 0.5, bcX: .periodic, bcY: .periodic)
        let pf6Base = PhaseFieldFracture2DModel(
            material: matNi, pfKind: .at1, gc: 1.2e-5, ell: 0.045, kRes: 1e-6,
            lam2: 1.0, irreversible: true, irreversibilityMode: .monotoneEverywhere,
            loadingKind: .uniaxialStress,
            gcDisorderSigma: 0.08, gcCorrelationLength: 0.15, gcDisorderSeed: 7,
            mesh: mesh6
        )
        let buckModel = BucklingFracture2DModel(
            base: .singleLayer(pf6Base),
            outOfPlane: OutOfPlanePlateConfig2D(enabled: true, thicknessHf: 0.05, foundationKind: .bilateralWinkler, kPerp: 1.0)
        )
        let opts6 = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.025, nLoadSteps: 4,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 15, maxLBFGSIters: 350, gradTol: 1e-7, alMaxOuter: 6, alConstraintTol: 1e-5
        )
        let (tree6, stats6) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: buckModel, options: opts6)
        #expect(stats6.unconvergedSteps == 0, "6-DOF unconverged steps: \(stats6.unconvergedSteps), maxG=\(stats6.maxStepGradNorm)")
        let pts6 = tree6.branches.first?.points ?? []
        #expect(pts6.count == 5)
        for pt in pts6 {
            #expect(pt.extra.solverGradNorm.isFinite && pt.extra.solverGradNorm <= 1.15e-7)
            #expect(pt.extra.solverConverged == 1.0)
        }

        // NaN/Inf Codable round-trip safety on InnerIterationRecord
        let nanRec = InnerIterationRecord(
            id: 42, loadStep: 3, mu: 0.015, outerPass: 0, innerIter: 5, cumulIter: 12, funcEvals: 20,
            energy: .infinity, alEnergy: .nan, gradNorm: .nan, maxViolation: 0.0, gammaAL: 1.0,
            maxAlpha: 0.25, meanAlpha: 0.05, intactStress11: .nan, intactStress22: 0.01, intactAreaFraction: .nan
        )
        let recData = try JSONEncoder().encode(nanRec)
        let recDec = try JSONDecoder().decode(InnerIterationRecord.self, from: recData)
        #expect(recDec.energy.isNaN && recDec.alEnergy.isNaN && recDec.gradNorm.isNaN && recDec.intactStress11.isNaN)
        #expect(recDec.intactStress22 == 0.01)

        // Failed unconverged steps with non-finite solverGradNorm must still be retained in lbfgs_convergence.csv
        var extraFail = StateExtra.zero
        extraFail.solverGradNorm = .infinity
        extraFail.solverKKTGradNorm = .nan
        extraFail.solverMaxViol = 2.5e-4
        extraFail.solverIters = 350.0
        extraFail.solverConverged = 0.0
        let ptFail = BranchPoint(
            mu: 0.02, w: [], energy: 0.1, force: 0.05, ampS: 0.0,
            kappaRaw: .nan, kappaH1: .nan, nNeg: -1, tMu: 1.0, isFold: false, extra: extraFail
        )
        let treeFail = BifurcationTree(branches: [Branch(label: "2D L-BFGS (Failed)", depth: 0, modeN: 0, sign: 0, muStart: 0.02, points: [ptFail])])
        let failCSV = BranchExporter.exportLBFGSConvergenceCSV(tree: treeFail, gradTol: 1e-5, alTol: 1e-5)
        let failLines = failCSV.split(separator: "\n").map(String.init)
        #expect(failLines.count == 2)
        #expect(failLines[1].contains("350,0"))
    }

    @Test("5-DOF bilayer Fourier stability matches discrete FEM Hessian (elastic & yielded J2) and asymptotic limits")
    func testBilayerFourierStabilityMatchesFEMAndLimits() throws {
        let matIso = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let nx = 16, ny = 8
        let lx = 1.0, ly = 0.5
        let gc = 0.25, ell = 0.08, lam2 = 0.5
        let kInt = 1.0 / (lam2 * lam2)
        let muProbe = 0.60

        func discreteSchurFEM(
            model: BilayerFracture2DModel,
            mu: Double,
            subHistory: J2PlasticHistory2D?,
            qx: Double,
            qy: Double
        ) throws -> Double {
            let zHom = model.homogeneousState(mu: mu)
            let kFull = try #require(model.assembleCoupledTangent(zFree: zHom, mu: mu, subPlasticHistory: subHistory))
            let fMesh = model.film.mesh
            var daCoupled = [Double](repeating: 0.0, count: kFull.n)
            var fixAlpha = [Bool](repeating: false, count: kFull.n)
            var daNormSq = 0.0
            for nd in 0..<fMesh.nNodes {
                let da = cos(qx * fMesh.nodeX[nd] + qy * fMesh.nodeY[nd])
                let idx = fMesh.alphaNodeToCoupled[nd]
                daCoupled[idx] = da
                fixAlpha[idx] = true
                daNormSq += fMesh.nodalAreaWeights[nd] * da * da
            }
            let kDa = kFull.matVec(daCoupled)
            var rhs = [Double](repeating: 0.0, count: kFull.n)
            for i in 0..<kFull.n { rhs[i] = -kDa[i] }
            let uSol = try #require(AccelerateLA.solveSparseFixed(kFull, rhs: rhs, fixedMask: fixAlpha))
            var v = [Double](repeating: 0.0, count: kFull.n)
            for i in 0..<kFull.n { v[i] = daCoupled[i] + uSol[i] }
            let kv = kFull.matVec(v)
            var num = 0.0
            for i in 0..<kFull.n { num += daCoupled[i] * kv[i] }
            return num / daNormSq
        }

        // 1A. Discrete 5-DOF FEM Hessian parity — Linear Elastic substrate
        let subEl = J2SubstrateMaterial2D(
            law: .linearElastic, youngE: 0.25, poissonNu: 0.30, planeKind: .planeStress, thicknessRatio: 4.0
        )
        let biEl = BilayerFracture2DModel(
            material: matIso, pfKind: .at2, gc: gc, ell: ell, kRes: 1e-6, lam2: lam2,
            substrate: subEl, irreversible: false, loadingKind: .uniaxialStress,
            nx: nx, ny: ny, lx: lx, ly: ly, bcX: .periodic, bcY: .periodic
        )
        let e0 = (biEl.film.e0_11, biEl.film.e0_22, biEl.film.e0_g12)
        let qxTest = 2.0 * Double.pi / lx
        let qyTest = 0.0
        let femSEl = try discreteSchurFEM(model: biEl, mu: muProbe, subHistory: nil, qx: qxTest, qy: qyTest)
        let stEl = PhaseFieldStabilityAnalyzer.HomogeneousPointState(
            mu: muProbe, material: matIso, pfKind: .at2, gc: gc, ell: ell, kRes: 1e-6,
            kFound: kInt, e0: e0, bilayerSubstrate: subEl
        )
        let anaSEl = stEl.evalSchurAndDetA(qx: qxTest, qy: qyTest).schur
        #expect(abs(femSEl - anaSEl) <= 0.04 * max(1.0, abs(anaSEl)), "Elastic FEM S=\(femSEl) vs Ana S=\(anaSEl)")

        // Oblique (qx != 0, qy != 0) parity testing kEffXY off-diagonal coupling on square 24x24 Q1 mesh
        let biObl = BilayerFracture2DModel(
            material: matIso, pfKind: .at2, gc: gc, ell: ell, kRes: 1e-6, lam2: lam2,
            substrate: subEl, irreversible: false, loadingKind: .uniaxialStress,
            nx: 24, ny: 24, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic
        )
        let qxObl = 2.0 * Double.pi
        let qyObl = 2.0 * Double.pi
        let femSObl = try discreteSchurFEM(model: biObl, mu: muProbe, subHistory: nil, qx: qxObl, qy: qyObl)
        let anaSObl = stEl.evalSchurAndDetA(qx: qxObl, qy: qyObl).schur
        #expect(abs(femSObl - anaSObl) <= 0.04 * max(1.0, abs(anaSObl)), "Oblique FEM S=\(femSObl) vs Ana S=\(anaSObl)")

        // 1B. Discrete 5-DOF FEM Hessian parity — Yielded J2 Elastoplastic substrate (Prandtl-Reuss / Hill tangent)
        let subJ2 = J2SubstrateMaterial2D(
            law: .elastoplasticJ2, youngE: 0.25, poissonNu: 0.30, planeKind: .planeStress,
            yieldStress: 0.02, hardeningH: 0.005, thicknessRatio: 4.0
        )
        let biJ2 = BilayerFracture2DModel(
            material: matIso, pfKind: .at2, gc: gc, ell: ell, kRes: 1e-6, lam2: lam2,
            substrate: subJ2, irreversible: false, loadingKind: .uniaxialStress,
            nx: nx, ny: ny, lx: lx, ly: ly, bcX: .periodic, bcY: .periodic
        )
        var gpPrev = subJ2.evaluate(e11: 0, e22: 0, g12: 0, ep11Old: 0, ep22Old: 0, gp12Old: 0, pOld: 0)
        let nSubInc = 40
        for step in 1..<nSubInc {
            let mStep = muProbe * Double(step) / Double(nSubInc)
            gpPrev = subJ2.evaluate(
                e11: mStep * e0.0, e22: mStep * e0.1, g12: mStep * e0.2,
                ep11Old: gpPrev.ep11New, ep22Old: gpPrev.ep22New, gp12Old: gpPrev.gp12New, pOld: gpPrev.pNew
            )
        }
        let nGP = 4 * biJ2.film.mesh.elements.count
        let pHist = J2PlasticHistory2D(
            ep11: [Double](repeating: gpPrev.ep11New, count: nGP),
            ep22: [Double](repeating: gpPrev.ep22New, count: nGP),
            gp12: [Double](repeating: gpPrev.gp12New, count: nGP),
            p: [Double](repeating: gpPrev.pNew, count: nGP)
        )
        let femSJ2 = try discreteSchurFEM(model: biJ2, mu: muProbe, subHistory: pHist, qx: qxTest, qy: qyTest)
        let stJ2 = PhaseFieldStabilityAnalyzer.HomogeneousPointState(
            mu: muProbe, material: matIso, pfKind: .at2, gc: gc, ell: ell, kRes: 1e-6,
            kFound: kInt, e0: e0, bilayerSubstrate: subJ2
        )
        #expect(stJ2.substrateYielded)
        let anaSJ2 = stJ2.evalSchurAndDetA(qx: qxTest, qy: qyTest).schur
        #expect(abs(femSJ2 - anaSJ2) <= 0.04 * max(1.0, abs(anaSJ2)), "J2 FEM S=\(femSJ2) vs Ana S=\(anaSJ2)")
        #expect(femSJ2 < femSEl && anaSJ2 < anaSEl)

        // 1C. Direct Prandtl-Reuss continuumTangent parity (planeStrain + planeStress, shear != 0, H=0, small sy=1e-5)
        for pk in [PlaneElasticityKind.planeStrain, .planeStress] {
            for (sy, hVal, scaleE) in [(0.02, 0.005, 0.5), (0.02, 0.0, 0.5), (1e-5, 0.002, 3e-4)] {
                let subT = J2SubstrateMaterial2D(
                    law: .elastoplasticJ2, youngE: 0.25, poissonNu: 0.33, planeKind: pk,
                    yieldStress: sy, hardeningH: hVal, thicknessRatio: 2.0
                )
                let strain = (scaleE * 0.8, scaleE * -0.2, scaleE * 0.35)
                let (ct, yielded) = subT.continuumTangent(e11: strain.0, e22: strain.1, g12: strain.2)
                #expect(yielded)
                let nInc = 240
                var ep11 = 0.0, ep22 = 0.0, gp12 = 0.0, p = 0.0
                for k in 1...nInc {
                    let frac = (k < nInc) ? ((1.0 - 1e-7) * Double(k) / Double(nInc - 1)) : 1.0
                    let ev = subT.evaluate(
                        e11: frac * strain.0, e22: frac * strain.1, g12: frac * strain.2,
                        ep11Old: ep11, ep22Old: ep22, gp12Old: gp12, pOld: p, preconditionerFloor: false
                    )
                    if k < nInc {
                        ep11 = ev.ep11New; ep22 = ev.ep22New; gp12 = ev.gp12New; p = ev.pNew
                    } else {
                        let ref = ev.cAlg
                        let err = max(
                            max(abs(ct.c00 - ref.c00), abs(ct.c01 - ref.c01)),
                            max(abs(ct.c02 - ref.c02), max(abs(ct.c11 - ref.c11), max(abs(ct.c12 - ref.c12), abs(ct.c22 - ref.c22))))
                        )
                        #expect(err <= 2e-3 * subT.youngE, "\(pk) sy=\(sy) H=\(hVal) cEp err=\(err)")
                    }
                }
            }
        }

        // 2. Asymptotic limits & H=0 overflow/negativity immunity
        let subRigid = J2SubstrateMaterial2D(law: .linearElastic, youngE: 1.0, poissonNu: 0.3, planeKind: .planeStress, thicknessRatio: 1e10)
        let stBiRigid = PhaseFieldStabilityAnalyzer.HomogeneousPointState(
            mu: muProbe, material: matIso, pfKind: .at2, gc: gc, ell: ell, kRes: 1e-6, kFound: kInt, e0: e0, bilayerSubstrate: subRigid
        )
        let stWinkler = PhaseFieldStabilityAnalyzer.HomogeneousPointState(
            mu: muProbe, material: matIso, pfKind: .at2, gc: gc, ell: ell, kRes: 1e-6, kFound: kInt, e0: e0, bilayerSubstrate: nil
        )
        let sBiR = stBiRigid.evalSchurAndDetA(qx: 4.5, qy: 2.2).schur
        let sWin = stWinkler.evalSchurAndDetA(qx: 4.5, qy: 2.2).schur
        #expect(abs(sBiR - sWin) <= 1e-8 * max(1.0, abs(sWin)))

        let subSoft = J2SubstrateMaterial2D(law: .linearElastic, youngE: 1e-6, poissonNu: 0.3, planeKind: .planeStress, thicknessRatio: 1e-4)
        let stBiSoft = PhaseFieldStabilityAnalyzer.HomogeneousPointState(
            mu: muProbe, material: matIso, pfKind: .at2, gc: gc, ell: ell, kRes: 1e-6, kFound: kInt, e0: e0, bilayerSubstrate: subSoft
        )
        let stFree = PhaseFieldStabilityAnalyzer.HomogeneousPointState(
            mu: muProbe, material: matIso, pfKind: .at2, gc: gc, ell: ell, kRes: 1e-6, kFound: 0.0, e0: e0, bilayerSubstrate: nil
        )
        let sBiS = stBiSoft.evalSchurAndDetA(qx: 4.5, qy: 2.2).schur
        let sFree = stFree.evalSchurAndDetA(qx: 4.5, qy: 2.2).schur
        #expect(abs(sBiS - sFree) <= 1e-8 * max(1.0, abs(sFree)))

        // Cancellation-free q -> 0+ limit
        let thZP = 0.43
        let sTinyQ = stEl.evalSchurAndDetA(qx: 1e-6 * cos(thZP), qy: 1e-6 * sin(thZP)).schur
        let sExactZP = stEl.evalZeroPlusSchur(theta: thZP)
        #expect(abs(sTinyQ - sExactZP) <= 1e-8 * max(1.0, abs(sExactZP)))

        // H = 0 perfect plasticity stress angles (pure shear 0°, uniaxial ~35.2644° including nu=0.35 PSD check)
        let subH0 = J2SubstrateMaterial2D(
            law: .elastoplasticJ2, youngE: 0.25, poissonNu: 0.30, planeKind: .planeStress,
            yieldStress: 0.02, hardeningH: 0.0, thicknessRatio: 4.0
        )
        for (eShear, ang) in [((0.0, 0.0, 2.0), 0.0), ((1.0, -0.25, 0.0), atan(1.0 / sqrt(2.0)))] {
            let stH0 = PhaseFieldStabilityAnalyzer.HomogeneousPointState(
                mu: 0.5, material: matIso, pfKind: .at2, gc: gc, ell: ell, kRes: 1e-6,
                kFound: 1e8, e0: eShear, bilayerSubstrate: subH0
            )
            let outH0 = stH0.evalSchurAndDetA(qx: 1e4 * cos(ang), qy: 1e4 * sin(ang))
            #expect(outH0.schur.isFinite && outH0.detA.isFinite && outH0.detA >= 0.0)
        }
        let subKapH0 = J2SubstrateMaterial2D(
            law: .elastoplasticJ2, youngE: 0.014, poissonNu: 0.35, planeKind: .planeStress,
            yieldStress: 0.0005, hardeningH: 0.0, thicknessRatio: 250.0
        )
        let stKapH0 = PhaseFieldStabilityAnalyzer.HomogeneousPointState(
            mu: 0.9, material: matIso, pfKind: .at2, gc: 1.2e-5, ell: 0.045, kRes: 1e-6,
            kFound: 100.0, e0: e0, bilayerSubstrate: subKapH0
        )
        let hillAng = atan(1.0 / sqrt(2.0))
        let outKapH0 = stKapH0.evalSchurAndDetA(qx: 10.0 * cos(hillAng), qy: 10.0 * sin(hillAng))
        #expect(outKapH0.schur.isFinite && outKapH0.detA.isFinite && outKapH0.detA >= 0.0)

        // 3. Type-I vs Type-II bilayer classification, J2 yielding, and regime flips (Type-I<->Type-II)
        let matNi = ElasticMaterial2D(
            youngE: 1.0, poissonNu: 0.31, planeKind: .planeStress, split: .cubicNoTension,
            cubicTextureF: 1.0, cubicAngleDeg: 20.0,
            cubicSingleCrystal: (247.0, 153.0, 122.0), normalizeCubicByYoungE: true
        )
        let subKapton = J2SubstrateMaterial2D(
            law: .linearElastic, youngE: 0.014, poissonNu: 0.35, planeKind: .planeStress, thicknessRatio: 250.0
        )
        let biKapton = BilayerFracture2DModel(
            material: matNi, pfKind: .at1, gc: 1.2e-5, ell: 0.045, kRes: 1e-6, lam2: 0.15,
            substrate: subKapton, irreversible: true, loadingKind: .uniaxialStress,
            nx: 12, ny: 12, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic
        )
        let mapKapton = biKapton.stabilityMap(overdrive: 0.03, gridN: 45)
        let mapWinklerKap = PhaseFieldStabilityAnalyzer.computeStabilityMap(
            material: matNi, pfKind: .at1, gc: 1.2e-5, ell: 0.045, kRes: 1e-6,
            kFound: 1.0 / (0.15 * 0.15), e0: (biKapton.film.e0_11, biKapton.film.e0_22, biKapton.film.e0_g12),
            overdrive: 0.03, gridN: 45, irreversible: true
        )
        #expect(mapKapton.isValid && mapKapton.isBilayer && mapKapton.hasFiniteWavelength)
        #expect(mapKapton.muUnilateral.isFinite && mapKapton.muUnilateral >= mapKapton.muThreshold)
        #expect(abs(mapKapton.lambdaGrowth - mapWinklerKap.lambdaGrowth) > 1e-4)

        let subThin = J2SubstrateMaterial2D(
            law: .linearElastic, youngE: 1e-3, poissonNu: 0.3, planeKind: .planeStress, thicknessRatio: 0.05
        )
        let biThin = BilayerFracture2DModel(
            material: matIso, pfKind: .at2, gc: 0.25, ell: 0.06, kRes: 1e-6, lam2: 0.35,
            substrate: subThin, irreversible: false, loadingKind: .uniaxialStress,
            nx: 12, ny: 8, lx: 1.0, ly: 0.6, bcX: .periodic, bcY: .periodic
        )
        let mapThin = biThin.stabilityMap(overdrive: 0.03, gridN: 41)
        #expect(mapThin.isValid && mapThin.isBilayer && !mapThin.hasFiniteWavelength)

        let mapEl2 = biEl.stabilityMap(overdrive: 0.03, gridN: 41)
        let mapJ2_2 = biJ2.stabilityMap(overdrive: 0.03, gridN: 41)
        #expect(mapEl2.isValid && mapJ2_2.isValid && mapJ2_2.substrateYielded && !mapEl2.substrateYielded)
        #expect(mapJ2_2.muThreshold < mapEl2.muThreshold)

        // Regime flip Type-I -> Type-II when J2 substrate yields between muThreshold and muUnilateral/muEval
        let subFlip12 = J2SubstrateMaterial2D(
            law: .elastoplasticJ2, youngE: 0.25, poissonNu: 0.30, planeKind: .planeStress,
            yieldStress: 0.38, hardeningH: 0.0, thicknessRatio: 4.0
        )
        let biFlip12 = BilayerFracture2DModel(
            material: matIso, pfKind: .at2, gc: gc, ell: ell, kRes: 1e-6, lam2: lam2,
            substrate: subFlip12, irreversible: true, loadingKind: .uniaxialStress,
            nx: 12, ny: 12, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic
        )
        let mapFlip12 = biFlip12.stabilityMap(overdrive: 0.03, gridN: 41)
        #expect(mapFlip12.isValid && mapFlip12.isBilayer)
        #expect(mapFlip12.muUnilateral.isFinite && mapFlip12.muUnilateral >= mapFlip12.muThreshold)
        #expect(!mapFlip12.lambdaUnilateral.isFinite || mapFlip12.lambdaUnilateral < 10.0)

        // Regime flip Type-II (at muThreshold) -> Type-I (at higher muEval due to film softening) on finite domain
        let subFlip21 = J2SubstrateMaterial2D(
            law: .linearElastic, youngE: 0.0245, poissonNu: 0.30, planeKind: .planeStress, thicknessRatio: 4.0
        )
        let biFlip21 = BilayerFracture2DModel(
            material: matIso, pfKind: .at2, gc: gc, ell: ell, kRes: 1e-6, lam2: 0.5,
            substrate: subFlip21, irreversible: false, loadingKind: .uniaxialStress,
            nx: 12, ny: 12, lx: 4.0, ly: 4.0, bcX: .periodic, bcY: .periodic
        )
        let mapFlip21AtThresh = biFlip21.stabilityMap(overdrive: 1e-4, gridN: 31)
        let mapFlip21 = biFlip21.stabilityMap(overdrive: 0.20, gridN: 41)
        #expect(mapFlip21AtThresh.isValid && !mapFlip21AtThresh.hasFiniteWavelength,
                "Expected Type-II at threshold: muB=\(mapFlip21AtThresh.muThreshold) finite=\(mapFlip21AtThresh.hasFiniteWavelength)")
        #expect(mapFlip21.isValid && mapFlip21.isBilayer && mapFlip21.hasFiniteWavelength,
                "flip21: muB=\(mapFlip21.muThreshold) muE=\(mapFlip21.muEval) qG=\(mapFlip21.qGrowth) finite=\(mapFlip21.hasFiniteWavelength)")
    }

    @Test("Polycrystal Voronoi PBC wrapping, self-contact guard & misorientation floor (2D Fiber + 3D SO(3))")
    func polycrystalVoronoiPBCAndMisorientation() throws {
        let baseMat = ElasticMaterial2D(
            youngE: 1.0, poissonNu: 0.28, planeKind: .planeStress,
            split: .cubic, cubicTextureF: 1.0,
            cubicSingleCrystal: (247.0, 153.0, 122.0), normalizeCubicByYoungE: false
        )
        let mesh = QuadMesh2D(nx: 24, ny: 12, lx: 2.0, ly: 1.0, bcX: .periodic, bcY: .periodic, pinRigidModes: false)

        for mode in [PolycrystalOrientationMode.fiber2D, PolycrystalOrientationMode.random3D] {
            let cfg = PolycrystalConfig2D(
                enabled: true,
                orientationMode: mode,
                grainCount: 12,
                minMisorientationDeg: 10.0,
                gbToughnessRatio: 0.65,
                seed: 77
            )
            let micro = PolycrystalMicrostructure2D(
                config: cfg,
                baseMaterial: baseMat,
                lx: 2.0,
                ly: 1.0,
                bcX: .periodic,
                bcY: .periodic
            )
            #expect(micro.grains.count == 12)
            #expect(micro.pbcSelfContactFree)
            #expect(micro.minNeighborMisorientationDeg >= 9.9, "Mode \(mode.rawValue) min misorientation=\(micro.minNeighborMisorientationDeg)")

            // Exact periodic seam invariance across X and Y boundaries
            for y in [0.15, 0.45, 0.85] {
                let hL = micro.nearestTwoGrains(x: 0.002, y: y)
                let hR = micro.nearestTwoGrains(x: 2.002, y: y)
                #expect(hL.g1 == hR.g1)
                #expect(abs(hL.dGB - hR.dGB) < 1e-12)
            }
            for x in [0.25, 1.05, 1.75] {
                let hB = micro.nearestTwoGrains(x: x, y: 0.002)
                let hT = micro.nearestTwoGrains(x: x, y: 1.002)
                #expect(hB.g1 == hT.g1)
                #expect(abs(hB.dGB - hT.dGB) < 1e-12)
            }

            let assign = micro.assignToMesh(mesh, ell: 0.08)
            #expect(assign.elemGrain.count == mesh.elements.count)
            #expect(assign.elemGrain.allSatisfy { $0 >= 0 && $0 < 12 })
            #expect(assign.elemOrientation.count == mesh.nx * mesh.ny)
            #expect(assign.elemBiaxialModulus.count == mesh.nx * mesh.ny)
            let minGB = assign.elemGBScale.min() ?? 1.0
            let maxGB = assign.elemGBScale.max() ?? 0.0
            #expect(minGB >= 0.64 && minGB < 0.85)
            #expect(maxGB <= 1.0 && maxGB > 0.92 && maxGB > minGB + 0.20)
        }

        // Test doubly-periodic, semi-periodic, non-periodic, stretched aspect ratio, small/large grain counts, and dGB continuity
        let semiConfigs: [(bcX: EdgeBC2D, bcY: EdgeBC2D, lx: Double, ly: Double, grains: Int, expectSafe: Bool)] = [
            (.periodic, .natural, 4.0, 1.0, 8, true),
            (.dirichlet, .periodic, 1.0, 3.0, 8, true),
            (.dirichlet, .natural, 1.5, 1.0, 6, true),
            (.periodic, .periodic, 1.0, 1.0, 2, false),
            (.periodic, .periodic, 1.0, 1.0, 3, false),
            (.periodic, .periodic, 1.0, 1.0, 64, true)
        ]
        for sc in semiConfigs {
            let cfg = PolycrystalConfig2D(
                enabled: true,
                orientationMode: .random3D,
                grainCount: sc.grains,
                minMisorientationDeg: sc.grains >= 4 ? 8.0 : 0.0,
                gbToughnessRatio: 0.70,
                seed: 101
            )
            let micro = PolycrystalMicrostructure2D(
                config: cfg,
                baseMaterial: baseMat,
                lx: sc.lx,
                ly: sc.ly,
                bcX: sc.bcX,
                bcY: sc.bcY
            )
            #expect(micro.grains.count == sc.grains)
            #expect(micro.pbcSelfContactFree == sc.expectSafe,
                    "Unexpected pbcSelfContactFree for (\(sc.bcX), \(sc.bcY), grains=\(sc.grains))")

            if sc.grains == 64 {
                // Stratified jitter without [0.06, 0.94] pile-up must allow outer seeds closer than 0.06 * L
                let hasNearEdge = micro.grains.contains {
                    $0.seedX < 0.055 * sc.lx || $0.seedX > 0.945 * sc.lx ||
                    $0.seedY < 0.055 * sc.ly || $0.seedY > 0.945 * sc.ly
                }
                #expect(hasNearEdge, "Seeds for grainCount=64 should not pile up inside [0.06, 0.94]")
            }
        }

        // Exact C^0 Lipschitz continuity of dGB along dense slices passing near Voronoi vertices
        let microCont = PolycrystalMicrostructure2D(
            config: PolycrystalConfig2D(enabled: true, orientationMode: .random3D, grainCount: 16, minMisorientationDeg: 10.0, gbToughnessRatio: 0.5, seed: 42),
            baseMaterial: baseMat,
            lx: 1.4,
            ly: 1.0,
            bcX: .periodic,
            bcY: .periodic
        )
        let nSamples = 600
        let ds = 1.4 / Double(nSamples)
        for ySlice in [0.21, 0.49, 0.77] {
            var prevD = microCont.nearestTwoGrains(x: 0.0, y: ySlice).dGB
            for k in 1...nSamples {
                let d = microCont.nearestTwoGrains(x: Double(k) * ds, y: ySlice).dGB
                #expect(abs(d - prevD) <= ds * 1.001 + 1e-11, "dGB jump \(abs(d - prevD)) exceeded step \(ds)")
                prevD = d
            }
        }

        // gbToughnessRatio = 1.0 produces unit GB scale everywhere; 32-grain 3D random Voigt Zener ratio is near 1.0
        let micro32 = PolycrystalMicrostructure2D(
            config: PolycrystalConfig2D(enabled: true, orientationMode: .random3D, grainCount: 32, minMisorientationDeg: 10.0, gbToughnessRatio: 1.0, seed: 99),
            baseMaterial: baseMat,
            lx: 1.0,
            ly: 1.0,
            bcX: .periodic,
            bcY: .periodic
        )
        let assign32 = micro32.assignToMesh(QuadMesh2D(nx: 12, ny: 12, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic, pinRigidModes: false), ell: 0.08)
        #expect(assign32.elemGBScale.allSatisfy { abs($0 - 1.0) < 1e-14 })
        #expect(assign32.voigtAverageMaterial.zenerRatio < 1.35, "32-grain 3D Voigt Zener ratio should be nearly isotropic, got \(assign32.voigtAverageMaterial.zenerRatio)")
        #expect(assign32.voigtAverageMaterial.cubicPlaneStrainOutOfPlane != micro32.grains[0].material.cubicPlaneStrainOutOfPlane)
    }

    @Test("3D SO(3) cubic Bond rotation invariants, 2D rotationZ parity, and exact Ni (001)/(111) biaxial moduli")
    func polycrystal3DRotationInvariantsAndNiModuli() throws {
        // 1. f = 0 exact SO(3) isotropy invariance
        let matIsoF0 = ElasticMaterial2D(
            youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress,
            split: .cubic, cubicTextureF: 0.0, cubicAngleDeg: 0.0,
            cubicSingleCrystal: (247.0, 153.0, 122.0), normalizeCubicByYoungE: true
        )
        let arbitraryAxes = CrystalAxes3D.fromUnitQuaternion(w: 0.5, x: -0.3, y: 0.6, z: 0.54)
        let rotIso = matIsoF0.withOrientation3D(arbitraryAxes)
        #expect(abs(rotIso.cubicVoigt.c00 - matIsoF0.cubicVoigt.c00) < 1e-13)
        #expect(abs(rotIso.cubicVoigt.c01 - matIsoF0.cubicVoigt.c01) < 1e-13)
        #expect(abs(rotIso.cubicVoigt.c02 - matIsoF0.cubicVoigt.c02) < 1e-13)
        #expect(abs(rotIso.cubicVoigt.c11 - matIsoF0.cubicVoigt.c11) < 1e-13)
        #expect(abs(rotIso.cubicVoigt.c22 - matIsoF0.cubicVoigt.c22) < 1e-13)

        // 2. Exact parity between rotationZ(phi) and 2D rotateVoigt in both planeStress and planeStrain
        for pKind in [PlaneElasticityKind.planeStress, PlaneElasticityKind.planeStrain] {
            let matRef = ElasticMaterial2D(
                youngE: 1.0, poissonNu: 0.25, planeKind: pKind,
                split: .cubicNoTension, cubicTextureF: 1.0, cubicAngleDeg: 27.5,
                cubicSingleCrystal: (247.0, 153.0, 122.0), normalizeCubicByYoungE: false
            )
            let matBase0 = ElasticMaterial2D(
                youngE: 1.0, poissonNu: 0.25, planeKind: pKind,
                split: .cubicNoTension, cubicTextureF: 1.0, cubicAngleDeg: 0.0,
                cubicSingleCrystal: (247.0, 153.0, 122.0), normalizeCubicByYoungE: false
            )
            let matZ = matBase0.withOrientation3D(CrystalAxes3D.rotationZ(angleDeg: 27.5), angleDeg: 27.5)
            #expect(abs(matZ.cubicVoigt.c00 - matRef.cubicVoigt.c00) < 1e-11)
            #expect(abs(matZ.cubicVoigt.c01 - matRef.cubicVoigt.c01) < 1e-11)
            #expect(abs(matZ.cubicVoigt.c02 - matRef.cubicVoigt.c02) < 1e-11)
            #expect(abs(matZ.cubicVoigt.c11 - matRef.cubicVoigt.c11) < 1e-11)
            #expect(abs(matZ.cubicVoigt.c12 - matRef.cubicVoigt.c12) < 1e-11)
            #expect(abs(matZ.cubicVoigt.c22 - matRef.cubicVoigt.c22) < 1e-11)
        }

        // 3. Analytical Ni (001) vs (111) plane-stress biaxial moduli
        let c11 = 247.0, c12 = 153.0, c44 = 122.0
        let niMat = ElasticMaterial2D(
            youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress,
            split: .cubic, cubicTextureF: 1.0, cubicAngleDeg: 0.0,
            cubicSingleCrystal: (c11, c12, c44), normalizeCubicByYoungE: false
        )
        let m001Analytic = c11 + c12 - (2.0 * c12 * c12) / c11
        #expect(abs(niMat.biaxialModulus - m001Analytic) < 1e-10)

        let invS2 = 1.0 / sqrt(2.0), invS6 = 1.0 / sqrt(6.0), invS3 = 1.0 / sqrt(3.0)
        let axes111 = CrystalAxes3D(
            a0x: invS2,  a0y: invS6,        a0z: invS3,
            a1x: -invS2, a1y: invS6,        a1z: invS3,
            a2x: 0.0,    a2y: -2.0 * invS6, a2z: invS3
        )
        let ni111 = niMat.withOrientation3D(axes111)
        let m111Analytic = (6.0 * c44 * (c11 + 2.0 * c12)) / (c11 + 2.0 * c12 + 4.0 * c44)
        #expect(abs(ni111.biaxialModulus - m111Analytic) < 1e-10,
                "Expected Ni (111) biaxial modulus \(m111Analytic), got \(ni111.biaxialModulus)")

        // 4. Every random 3D grain is strictly SPD and yields strong biaxial contrast
        let poly3D = PolycrystalMicrostructure2D(
            config: PolycrystalConfig2D(enabled: true, orientationMode: .random3D, grainCount: 16, minMisorientationDeg: 10, gbToughnessRatio: 1.0, seed: 42),
            baseMaterial: niMat,
            lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic
        )
        for g in poly3D.grains {
            let v = g.material.cubicVoigt
            #expect(v.c00 > 0.0)
            let minor2 = v.c00 * v.c11 - v.c01 * v.c01
            #expect(minor2 > 0.0)
            let det = v.c00 * (v.c11 * v.c22 - v.c12 * v.c12)
                - v.c01 * (v.c01 * v.c22 - v.c12 * v.c02)
                + v.c02 * (v.c01 * v.c12 - v.c11 * v.c02)
            #expect(det > 0.0)
        }
        #expect(poly3D.modulusMax > poly3D.modulusMin * 1.35)

        // 5. 3D SO(3) + cubicNoTension explicitly in the mixed tension-compression cone (FD tangents + planeStrain OOI stress)
        let niPlaneStrain = ElasticMaterial2D(
            youngE: 1.0, poissonNu: 0.25, planeKind: .planeStrain,
            split: .cubicNoTension, cubicTextureF: 1.0, cubicAngleDeg: 0.0,
            cubicSingleCrystal: (c11, c12, c44), normalizeCubicByYoungE: false
        )
        let rotNT = niPlaneStrain.withOrientation3D(arbitraryAxes)
        let rotCub = ElasticMaterial2D(
            youngE: 1.0, poissonNu: 0.25, planeKind: .planeStrain,
            split: .cubic, cubicTextureF: 1.0, cubicAngleDeg: 0.0,
            cubicSingleCrystal: (c11, c12, c44), normalizeCubicByYoungE: false
        ).withOrientation3D(arbitraryAxes)

        let eTest = (0.8, -1.2, 0.7) // Mixed tension-compression + shear
        let evNT = rotNT.evaluate(e11: eTest.0, e22: eTest.1, g12: eTest.2)
        // Complementarity sigPlus : eMinus == 0 and mixed partition 0 < psiPlus < psiTotal
        let psiTot = rotCub.evaluate(e11: eTest.0, e22: eTest.1, g12: eTest.2).psiPlus
        #expect(evNT.psiPlus > 1e-4 && evNT.psiMinus > 1e-4)
        #expect(abs((evNT.psiPlus + evNT.psiMinus) - psiTot) < 1e-10)
        let eM = rotNT.cubicCompliance.matVec(evNT.sigMinus.0, evNT.sigMinus.1, evNT.sigMinus.2)
        let comp = evNT.sigPlus.0 * eM.0 + evNT.sigPlus.1 * eM.1 + evNT.sigPlus.2 * eM.2
        #expect(abs(comp) < 1e-10, "Complementarity residual=\(comp)")

        // Central FD tangent parity for cPlus and cMinus on general 3D SO(3) rotated Voigt
        let hStrain = 1e-6
        let dirs: [(Double, Double, Double)] = [(1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)]
        for (idx, d) in dirs.enumerated() {
            let evP = rotNT.evaluate(e11: eTest.0 + hStrain * d.0, e22: eTest.1 + hStrain * d.1, g12: eTest.2 + hStrain * d.2)
            let evM = rotNT.evaluate(e11: eTest.0 - hStrain * d.0, e22: eTest.1 - hStrain * d.1, g12: eTest.2 - hStrain * d.2)
            let fdSigP = ((evP.psiPlus - evM.psiPlus) / (2.0 * hStrain))
            let anSigP = (idx == 0 ? evNT.sigPlus.0 : (idx == 1 ? evNT.sigPlus.1 : evNT.sigPlus.2))
            #expect(abs(anSigP - fdSigP) / max(1.0, abs(fdSigP)) < 1e-6)

            let dSigP = (
                (evP.sigPlus.0 - evM.sigPlus.0) / (2.0 * hStrain),
                (evP.sigPlus.1 - evM.sigPlus.1) / (2.0 * hStrain),
                (evP.sigPlus.2 - evM.sigPlus.2) / (2.0 * hStrain)
            )
            let colP = (
                idx == 0 ? (evNT.cPlus.c00, evNT.cPlus.c01, evNT.cPlus.c02)
                : (idx == 1 ? (evNT.cPlus.c01, evNT.cPlus.c11, evNT.cPlus.c12)
                : (evNT.cPlus.c02, evNT.cPlus.c12, evNT.cPlus.c22))
            )
            #expect(abs(colP.0 - dSigP.0) / max(1.0, abs(dSigP.0)) < 1e-5)
            #expect(abs(colP.1 - dSigP.1) / max(1.0, abs(dSigP.1)) < 1e-5)
            #expect(abs(colP.2 - dSigP.2) / max(1.0, abs(dSigP.2)) < 1e-5)
        }

        // Plane-strain out-of-plane shear stresses s23, s13 must be nonzero for general 3D SO(3) grain
        let ooiCub = rotCub.planeStrainOutOfPlaneStress(
            e11: eTest.0, e22: eTest.1, g12: eTest.2, gDeg: 0.7, ev: rotCub.evaluate(e11: eTest.0, e22: eTest.1, g12: eTest.2),
            s11: 0, s22: 0
        )
        let ooiNT = rotNT.planeStrainOutOfPlaneStress(
            e11: eTest.0, e22: eTest.1, g12: eTest.2, gDeg: 0.7, ev: evNT,
            s11: 0, s22: 0
        )
        #expect(abs(ooiCub.s23) > 1.0 && abs(ooiCub.s13) > 1.0)
        #expect(abs(ooiNT.s23) > 1.0 && abs(ooiNT.s13) > 1.0)
    }

    @Test("Exact analytical gradient & Jacobian parity vs central FD across 3-DOF, 5-DOF & 6-DOF polycrystalline models")
    func polycrystalAnalyticalGradientAndHessianParity() throws {
        let polyCfg = PolycrystalConfig2D(
            enabled: true,
            orientationMode: .random3D,
            grainCount: 8,
            minMisorientationDeg: 10.0,
            gbToughnessRatio: 0.60,
            seed: 314
        )
        let matNoT = ElasticMaterial2D(
            youngE: 1.0, poissonNu: 0.28, planeKind: .planeStrain,
            split: .cubicNoTension, cubicTextureF: 1.0, cubicAngleDeg: 0.0,
            cubicSingleCrystal: (247.0, 153.0, 122.0), normalizeCubicByYoungE: true
        )
        let matCubic = ElasticMaterial2D(
            youngE: 1.0, poissonNu: 0.28, planeKind: .planeStress,
            split: .cubic, cubicTextureF: 1.0, cubicAngleDeg: 0.0,
            cubicSingleCrystal: (247.0, 153.0, 122.0), normalizeCubicByYoungE: true
        )

        // 1. 3-DOF PhaseFieldFracture2DModel (AT1 + cubicNoTension + jittered periodic mesh + GB weakening)
        let mesh3 = QuadMesh2D(
            nx: 6, ny: 5, lx: 1.4, ly: 1.1,
            bcX: .periodic, bcY: .periodic, pinRigidModes: false,
            meshJitter: 0.12, meshJitterSeed: 55
        )
        let model3 = PhaseFieldFracture2DModel(
            material: matNoT, pfKind: .at1, gc: 0.45, ell: 0.10, kRes: 1e-5, lam2: 0.80,
            irreversible: true, loadingKind: .equibiaxial,
            polycrystal: polyCfg, mesh: mesh3
        )
        #expect(model3.hasPolycrystal)
        #expect(model3.hasHeterogeneousGc)
        #expect(!model3.hasTrivialBranch)
        #expect(!model3.supportsGoldstoneTranslation)

        let n3 = model3.nFreeDOFs
        var z3 = [Double](repeating: 0.0, count: n3)
        for i in 0..<n3 { z3[i] = 0.09 * sin(Double(i + 1) * 0.91) }
        for nd in 0..<mesh3.nNodes {
            z3[mesh3.alphaNodeToCoupled[nd]] = 0.30 + 0.22 * cos(Double(nd + 2) * 0.63)
        }
        let mu = 1.05
        let st3 = model3.evalState(wFree: z3, mu: mu, needJac: true)
        let ge3 = model3.evalEnergyAndGradient(zFree: z3, mu: mu)
        #expect(st3.valid && ge3.valid)
        #expect(abs(ge3.energy - st3.energy) < 1e-12)
        #expect(abs(ge3.force - st3.force) < 1e-12)
        for i in 0..<n3 { #expect(abs(ge3.gradient[i] - st3.residual[i]) < 1e-12) }

        let eps = 1e-6
        var dir3 = (0..<n3).map { cos(Double($0 + 1) * 0.47) }
        let dNorm3 = sqrt(dir3.reduce(0.0) { $0 + $1 * $1 })
        for i in 0..<n3 { dir3[i] /= dNorm3 }
        let z3P = zip(z3, dir3).map { $0 + eps * $1 }
        let z3M = zip(z3, dir3).map { $0 - eps * $1 }
        let s3P = model3.evalState(wFree: z3P, mu: mu, needJac: true)
        let s3M = model3.evalState(wFree: z3M, mu: mu, needJac: true)
        let fdGrad3 = (s3P.energy - s3M.energy) / (2.0 * eps)
        let anGrad3 = zip(st3.residual, dir3).reduce(0.0) { $0 + $1.0 * $1.1 }
        #expect(abs(anGrad3 - fdGrad3) / max(1.0, abs(fdGrad3)) < 1e-6)

        let jac3 = try #require(st3.stiffness)
        if case .sparse(let kMat) = jac3 {
            let kDir = kMat.matVec(dir3)
            var maxHessErr = 0.0
            for i in 0..<n3 {
                let fdK = (s3P.residual[i] - s3M.residual[i]) / (2.0 * eps)
                maxHessErr = max(maxHessErr, abs(kDir[i] - fdK))
            }
            #expect(maxHessErr < 1e-5, "3-DOF analytical Hessian-vector mismatch=\(maxHessErr)")
        }

        // Verify decoupled u and alpha subproblems match full coupled gradient
        let uSub = (0..<mesh3.nFreeU).map { z3[mesh3.uSubToCoupled[$0]] }
        let aNodes = (0..<mesh3.nNodes).map { z3[mesh3.alphaNodeToCoupled[$0]] }
        let uEval = model3.evalDisplacementSubproblem(uSub: uSub, alphaNodes: aNodes, mu: mu)
        for iu in 0..<mesh3.nFreeU {
            #expect(abs(uEval.residual[iu] - st3.residual[mesh3.uSubToCoupled[iu]]) < 1e-12)
        }
        let aSub = model3.assembleDamageQuadraticSubproblem(uSub: uSub, mu: mu)
        let hTimesA = aSub.H.matVec(aNodes)
        for nd in 0..<mesh3.nNodes {
            #expect(abs((hTimesA[nd] - aSub.rhs[nd]) - st3.residual[mesh3.alphaNodeToCoupled[nd]]) < 1e-12)
        }

        let snap3 = model3.fieldSnapshot2D(zFree: z3, mu: mu)
        #expect(snap3.grainOrientation?.count == mesh3.nx * mesh3.ny)
        #expect(snap3.grainModulus?.count == mesh3.nx * mesh3.ny)
        #expect(snap3.gcField?.count == (mesh3.nx + 1) * (mesh3.ny + 1))

        // 2. 5-DOF BilayerFracture2DModel
        let biModel = BilayerFracture2DModel(
            material: matCubic, pfKind: .at2, gc: 0.4, ell: 0.09, lam2: 0.65,
            substrate: J2SubstrateMaterial2D(law: .linearElastic, youngE: 0.3, poissonNu: 0.3, thicknessRatio: 2.0),
            loadingKind: .equibiaxial,
            polycrystal: polyCfg,
            nx: 6, ny: 5, lx: 1.4, ly: 1.1, bcX: .periodic, bcY: .periodic
        )
        #expect(biModel.hasPolycrystal)
        let n5 = biModel.nFreeDOFs
        let z5 = (0..<n5).map { 0.08 * sin(Double($0 + 2) * 0.73) }
        var dir5 = (0..<n5).map { cos(Double($0 + 1) * 0.39) }
        let dNorm5 = sqrt(dir5.reduce(0.0) { $0 + $1 * $1 })
        for i in 0..<n5 { dir5[i] /= dNorm5 }
        let ge5 = biModel.evalEnergyAndGradient(zFree: z5, mu: mu)
        let e5P = biModel.evalEnergyAndGradient(zFree: zip(z5, dir5).map { $0 + eps * $1 }, mu: mu).energy
        let e5M = biModel.evalEnergyAndGradient(zFree: zip(z5, dir5).map { $0 - eps * $1 }, mu: mu).energy
        let fdGrad5 = (e5P - e5M) / (2.0 * eps)
        let anGrad5 = zip(ge5.gradient, dir5).reduce(0.0) { $0 + $1.0 * $1.1 }
        #expect(abs(anGrad5 - fdGrad5) / max(1.0, abs(fdGrad5)) < 1e-6)
        let snap5 = biModel.fieldSnapshot2D(zFree: z5, mu: mu)
        #expect(snap5.grainOrientation?.count == 30)
        #expect(snap5.grainModulus?.count == 30)

        // 3. 6-DOF BucklingFracture2DModel (includes per-grain bending + per-grain out-of-plane shear)
        let filmForBuck = PhaseFieldFracture2DModel(
            material: matCubic, pfKind: .at2, gc: 0.4, ell: 0.09, lam2: 0.85,
            loadingKind: .equibiaxial, polycrystal: polyCfg,
            mesh: QuadMesh2D(nx: 6, ny: 5, lx: 1.4, ly: 1.1, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        )
        let buckModel = BucklingFracture2DModel(
            base: .singleLayer(filmForBuck),
            outOfPlane: OutOfPlanePlateConfig2D(enabled: true, thicknessHf: 0.08, foundationKind: .bilateralWinkler, kPerp: 1.5, degradeBending: true)
        )
        #expect(buckModel.hasPolycrystal)
        #expect(buckModel.grainBendingVoigts.count == 8)
        #expect(buckModel.grainEffectiveShears.count == 8)
        let n6 = buckModel.nFreeDOFs
        let z6 = (0..<n6).map { 0.07 * sin(Double($0 + 3) * 0.61) }
        var dir6 = (0..<n6).map { cos(Double($0 + 2) * 0.43) }
        let dNorm6 = sqrt(dir6.reduce(0.0) { $0 + $1 * $1 })
        for i in 0..<n6 { dir6[i] /= dNorm6 }
        let ge6 = buckModel.evalEnergyAndGradient(zFree: z6, mu: -0.4)
        let e6P = buckModel.evalEnergyAndGradient(zFree: zip(z6, dir6).map { $0 + eps * $1 }, mu: -0.4).energy
        let e6M = buckModel.evalEnergyAndGradient(zFree: zip(z6, dir6).map { $0 - eps * $1 }, mu: -0.4).energy
        let fdGrad6 = (e6P - e6M) / (2.0 * eps)
        let anGrad6 = zip(ge6.gradient, dir6).reduce(0.0) { $0 + $1.0 * $1.1 }
        #expect(abs(anGrad6 - fdGrad6) / max(1.0, abs(fdGrad6)) < 1e-6)
        let snap6 = buckModel.fieldSnapshot2D(zFree: z6, mu: -0.4)
        #expect(snap6.grainOrientation?.count == 30)
        #expect(snap6.grainOrientationMode == .random3D)
        #expect(snap6.grainModulus?.count == 30)

        // 4. 5-DOF Bilayer assembleCoupledTangent FD parity + dE/dmu FD parity + gcDisorderSigma
        let biDisorder = BilayerFracture2DModel(
            material: matCubic, pfKind: .at2, gc: 0.4, ell: 0.09, lam2: 0.65,
            substrate: J2SubstrateMaterial2D(law: .linearElastic, youngE: 0.3, poissonNu: 0.3, thicknessRatio: 2.0),
            loadingKind: .equibiaxial,
            gcDisorderSigma: 0.18, gcCorrelationLength: 0.2, gcDisorderSeed: 7,
            polycrystal: polyCfg,
            nx: 6, ny: 5, lx: 1.4, ly: 1.1, bcX: .periodic, bcY: .periodic
        )
        let ge5d = biDisorder.evalEnergyAndGradient(zFree: z5, mu: mu)
        let z5P = (0..<n5).map { z5[$0] + eps * dir5[$0] }
        let z5M = (0..<n5).map { z5[$0] - eps * dir5[$0] }
        let ge5dP = biDisorder.evalEnergyAndGradient(zFree: z5P, mu: mu)
        let ge5dM = biDisorder.evalEnergyAndGradient(zFree: z5M, mu: mu)
        if let k5 = biDisorder.assembleCoupledTangent(zFree: z5, mu: mu) {
            let k5Dir = k5.matVec(dir5)
            var max5Err = 0.0
            for i in 0..<n5 {
                let fd = (ge5dP.gradient[i] - ge5dM.gradient[i]) / (2.0 * eps)
                max5Err = max(max5Err, abs(k5Dir[i] - fd))
            }
            #expect(max5Err < 1e-5, "5-DOF assembleCoupledTangent FD mismatch=\(max5Err)")
        } else {
            Issue.record("Expected non-nil 5-DOF coupled tangent")
        }
        let e5dMuP = biDisorder.evalEnergyAndGradient(zFree: z5, mu: mu + eps).energy
        let e5dMuM = biDisorder.evalEnergyAndGradient(zFree: z5, mu: mu - eps).energy
        let dMu5 = (e5dMuP - e5dMuM) / (2.0 * eps)
        let errMu5 = abs(ge5d.force - dMu5) / max(1.0, abs(dMu5))
        #expect(errMu5 < 1e-6)

        // 5. 8-DOF Bilayer + Buckling (BucklingFracture2DModel(base: .bilayer(...))) with 3D SO(3) polycrystal
        let buck8 = BucklingFracture2DModel(
            base: .bilayer(biDisorder),
            outOfPlane: OutOfPlanePlateConfig2D(enabled: true, thicknessHf: 0.08, foundationKind: .bilateralWinkler, kPerp: 1.5, degradeBending: true)
        )
        #expect(buck8.hasPolycrystal)
        let n8 = buck8.nFreeDOFs
        let z8 = (0..<n8).map { 0.06 * sin(Double($0 + 1) * 0.59) }
        var dir8 = (0..<n8).map { cos(Double($0 + 2) * 0.41) }
        let dNorm8 = sqrt(dir8.reduce(0.0) { $0 + $1 * $1 })
        for i in 0..<n8 { dir8[i] /= dNorm8 }
        let z8P = (0..<n8).map { z8[$0] + eps * dir8[$0] }
        let z8M = (0..<n8).map { z8[$0] - eps * dir8[$0] }
        let ge8 = buck8.evalEnergyAndGradient(zFree: z8, mu: -0.35)
        let e8P = buck8.evalEnergyAndGradient(zFree: z8P, mu: -0.35).energy
        let e8M = buck8.evalEnergyAndGradient(zFree: z8M, mu: -0.35).energy
        let fdGrad8 = (e8P - e8M) / (2.0 * eps)
        var anGrad8 = 0.0
        for i in 0..<n8 { anGrad8 += ge8.gradient[i] * dir8[i] }
        let errGrad8 = abs(anGrad8 - fdGrad8) / max(1.0, abs(fdGrad8))
        #expect(errGrad8 < 1e-6)
        let e8MuP = buck8.evalEnergyAndGradient(zFree: z8, mu: -0.35 + eps).energy
        let e8MuM = buck8.evalEnergyAndGradient(zFree: z8, mu: -0.35 - eps).energy
        let dMu8 = (e8MuP - e8MuM) / (2.0 * eps)
        let errMu8 = abs(ge8.force - dMu8) / max(1.0, abs(dMu8))
        #expect(errMu8 < 1e-6)
        let snap8 = buck8.fieldSnapshot2D(zFree: z8, mu: -0.35)
        #expect(snap8.grainOrientation?.count == 30)
        #expect(snap8.grainOrientationMode == PolycrystalOrientationMode.random3D)
        #expect(snap8.grainModulus?.count == 30)

        // 6. .uniaxialStress polycrystal: Voigt transverse stress neutrality, residualMu FD, elasticThresholdMu, homogeneousEnergy, conic & stabilityMap
        let singleAt1 = PhaseFieldFracture2DModel(
            material: matCubic, pfKind: .at1, gc: 0.45, ell: 0.10, kRes: 1e-5, lam2: 0.80,
            irreversible: true, loadingKind: .uniaxialStress,
            polycrystal: nil, mesh: mesh3
        )
        let polyUniax = PhaseFieldFracture2DModel(
            material: matCubic, pfKind: .at1, gc: 0.45, ell: 0.10, kRes: 1e-5, lam2: 0.80,
            irreversible: true, loadingKind: .uniaxialStress,
            polycrystal: polyCfg, mesh: mesh3
        )
        #expect(polyUniax.elasticThresholdMu < singleAt1.elasticThresholdMu,
                "Polycrystal with stiff grains + weak GB must nucleate strictly below (001) single crystal")

        let zeroZ = [Double](repeating: 0.0, count: polyUniax.nFreeDOFs)
        let stZero = polyUniax.evalState(wFree: zeroZ, mu: 0.35, needJac: false)
        #expect(stZero.energy <= polyUniax.homogeneousEnergy(mu: 0.35) + 1e-12)

        // Area-averaged sigma_22 and sigma_12 at affine E0 must vanish under Voigt-average uniaxial stress
        var sumS22 = 0.0, sumS12 = 0.0, sumWt = 0.0
        for (ei, elem) in mesh3.elements.enumerated() {
            var wE = 0.0
            for gp in elem.gaussPoints { wE += gp.weight }
            let evE = polyUniax.elementMaterial(ei).evaluate(e11: polyUniax.e0_11, e22: polyUniax.e0_22, g12: polyUniax.e0_g12)
            let s = (evE.sigPlus.0 + evE.sigMinus.0, evE.sigPlus.1 + evE.sigMinus.1, evE.sigPlus.2 + evE.sigMinus.2)
            sumS22 += wE * s.1
            sumS12 += wE * s.2
            sumWt += wE
        }
        #expect(abs(sumS22 / sumWt) < 1e-12 && abs(sumS12 / sumWt) < 1e-12)

        // 3-DOF conjugate force & residualMu FD parity on .uniaxialStress
        let stU = polyUniax.evalState(wFree: z3, mu: mu, needJac: true)
        let rMuU = try #require(stU.residualMu)
        let sUP = polyUniax.evalState(wFree: z3, mu: mu + eps, needJac: false)
        let sUM = polyUniax.evalState(wFree: z3, mu: mu - eps, needJac: false)
        let dEMu3 = (sUP.energy - sUM.energy) / (2.0 * eps)
        #expect(abs(stU.force - dEMu3) / max(1.0, abs(dEMu3)) < 1e-6)
        for i in 0..<n3 {
            let fdRMu = (sUP.residual[i] - sUM.residual[i]) / (2.0 * eps)
            #expect(abs(rMuU[i] - fdRMu) < 1e-5)
        }

        // Conic stability & Voigt stability map execute cleanly
        let conicPoly = polyUniax.evalDiscreteConicStability(zFree: zeroZ, mu: 0.35)
        #expect(conicPoly.isUnilaterallyStable)
        let stabPoly = polyUniax.stabilityMap(overdrive: 0.05, gridN: 25)
        #expect(stabPoly.isValid)
        #expect(stabPoly.zenerRatio < 1.5)
    }

    @Test("Polycrystal coarse-step brittle snap-through converges cleanly with Wolfe + Adaptive SPD")
    func testPolycrystalCoarseLoadStepWolfeAdaptiveSPDConverges() throws {
        let polyCfg = PolycrystalConfig2D(
            enabled: true,
            orientationMode: .random3D,
            grainCount: 12,
            minMisorientationDeg: 10.0,
            gbToughnessRatio: 0.35,
            seed: 42
        )
        let matCubic = ElasticMaterial2D(
            youngE: 1.0, poissonNu: 0.28, planeKind: .planeStress,
            split: .cubic, cubicTextureF: 1.0, cubicAngleDeg: 0.0,
            cubicSingleCrystal: (247.0, 153.0, 122.0), normalizeCubicByYoungE: true
        )
        let mesh = QuadMesh2D(nx: 32, ny: 32, lx: 4.0, ly: 4.0, bcX: .periodic, bcY: .periodic)
        let model = PhaseFieldFracture2DModel(
            material: matCubic, pfKind: .at1, gc: 1.0, ell: 0.25, kRes: 1e-6, lam2: 1.0,
            irreversible: true, irreversibilityMode: .monotoneEverywhere,
            loadingKind: .uniaxialStress,
            polycrystal: polyCfg, mesh: mesh
        )
        let backend: PhaseFieldLBFGSBackend = PhaseFieldLBFGSBackend.isWolfeBackendAvailable ? .wolfeMTM : .nativeSwift
        let opts = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 1.5, nLoadSteps: 8,
            backend: backend, preconditioner: .adaptiveBlockSPD,
            historyM: 15, maxLBFGSIters: 500, gradTol: 1e-5, alMaxOuter: 8, alConstraintTol: 1e-5,
            noiseAmplitude: 0.0
        )
        let (tree, stats) = PhaseFieldLBFGSSolver.runQuasiStatic(model: model, options: opts)
        let pts = tree.branches.first?.points ?? []
        #expect(pts.count == 9)
        #expect(stats.unconvergedSteps == 0, "Expected all coarse polycrystal steps to converge, got \(stats.unconvergedSteps) unconverged (maxG=\(stats.maxStepGradNorm))")
        #expect(stats.maxStepGradNorm.isFinite && stats.maxStepGradNorm <= 1.5e-5, "maxStepGradNorm=\(stats.maxStepGradNorm)")
        #expect((pts.last?.extra.maxDamage ?? 0.0) > 0.9, "Expected polycrystal crack nucleation & propagation by mu=1.5")
        #expect(stats.preconditionerRefreshes < 60, "Excessive P refreshes: \(stats.preconditionerRefreshes)")
    }

    @Test("Element-centered periodic T^2 stripe avoids Peierls-Nabarro node-centered saddle on even and odd meshes")
    func testElementCenteredPeriodicStripeAvoidsPeierlsNabarroSaddle() throws {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        for nx in [24, 25] {
            let mesh = QuadMesh2D(nx: nx, ny: 14, lx: 1.0, ly: 0.6, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
            let model = PhaseFieldFracture2DModel(
                material: mat, pfKind: .at2, gc: 0.5, ell: 0.08, kRes: 1e-6,
                lam2: 0.85, irreversible: false, loadingKind: .uniaxialStress, mesh: mesh
            )
            var opts = ExplorerOptions()
            opts.muScanMin = 1.5
            opts.muScanMax = 2.4
            opts.nScanTrivial = 80
            opts.maxPrimaryModes = 2
            opts.maxDepth = 1
            opts.maxTotalBranches = 4
            opts.continuation.muMin = 0.0
            opts.continuation.muMax = 2.0
            opts.continuation.dsInit = 0.06
            opts.continuation.dsMax = 0.06
            opts.continuation.maxSteps = 130
            opts.continuation.thetaMu = 0.5

            let tree = PhaseFieldSolvers.explore(model: model, options: opts)
            let stripeBr = try #require(tree.branches.first { $0.label.contains("stripe 0°") })
            #expect(stripeBr.folds.count >= 1, "nx=\(nx): expected fold on stripe 0° branch")
            let stableCracked = stripeBr.points.filter { $0.nNeg == 0 && $0.extra.maxDamage > 0.90 && $0.extra.dE < -0.10 }
            #expect(!stableCracked.isEmpty, "nx=\(nx): expected genuinely stable (nNeg==0) post-fold cracked states on stripe 0°")
            if nx == 24, let pt = stableCracked.first {
                // Two adjacent columns must share the peak straddling an element center rather than a single node peak
                let row0 = (0..<mesh.nNodes).filter { abs(mesh.nodeY[$0]) < 1e-9 }.sorted {
                    pt.w[mesh.alphaNodeToCoupled[$0]] > pt.w[mesh.alphaNodeToCoupled[$1]]
                }
                let peak0 = pt.w[mesh.alphaNodeToCoupled[row0[0]]]
                let peak1 = pt.w[mesh.alphaNodeToCoupled[row0[1]]]
                #expect(abs(peak0 - peak1) < 1e-4, "Expected element-centered equal peak pair on nx=24, got \(peak0) vs \(peak1)")
            }
        }
    }

    @Test("Bilayer 5-DOF evalMechanicalSubproblem and evalState(needJac: true) match central finite differences")
    func testBilayerMechanicalSubproblemAndCoupledTangentFD() throws {
        struct CaseSpec {
            let split: ElasticEnergySplit
            let subLaw: ContinuumSubstrateLaw
            let subPlane: PlaneElasticityKind
            let subH: Double
            let intLaw: SubstratePlasticityKind
            let intH: Double
            let bcX: EdgeBC2D
            let bcY: EdgeBC2D
            let jitter: Double
            let usePoly: Bool
        }
        let cases: [CaseSpec] = [
            CaseSpec(split: .isotropic, subLaw: .elastoplasticJ2, subPlane: .planeStress, subH: 0.04,
                     intLaw: .linearElastic, intH: 0.0, bcX: .periodic, bcY: .periodic, jitter: 0.0, usePoly: false),
            CaseSpec(split: .miehe, subLaw: .elastoplasticJ2, subPlane: .planeStrain, subH: 0.0,
                     intLaw: .elastoplastic, intH: 0.0, bcX: .natural, bcY: .dirichlet, jitter: 0.08, usePoly: false),
            CaseSpec(split: .isotropic, subLaw: .linearElastic, subPlane: .planeStress, subH: 0.0,
                     intLaw: .huberNonlinear, intH: 0.02, bcX: .periodic, bcY: .natural, jitter: 0.0, usePoly: true)
        ]

        let eps = 1e-6
        for c in cases {
            let poly = c.usePoly ? PolycrystalConfig2D(enabled: true, orientationMode: .fiber2D, grainCount: 4, minMisorientationDeg: 10, gbToughnessRatio: 0.6, seed: 7) : nil
            let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: c.subPlane, split: c.split)
            let sub = J2SubstrateMaterial2D(
                law: c.subLaw, youngE: 0.35, poissonNu: 0.32, planeKind: c.subPlane,
                yieldStress: 0.08, hardeningH: c.subH, thicknessRatio: 2.5
            )
            let model = BilayerFracture2DModel(
                material: mat, pfKind: .at2, gc: 0.35, ell: 0.14, kRes: 1e-5, lam2: 0.65,
                interfacePlasticity: c.intLaw, interfaceYieldStress: 0.12, interfaceHardeningH: c.intH,
                substrate: sub, irreversible: true, loadingKind: .uniaxialStrain,
                polycrystal: poly, nx: 4, ny: 3, lx: 1.2, ly: 0.9,
                bcX: c.bcX, bcY: c.bcY, meshJitter: c.jitter, meshJitterSeed: 13
            )

            let mu = 0.85
            var z0 = model.homogeneousState(mu: mu)
            for i in 0..<z0.count {
                let d: Double = 0.015 * sin(Double(i + 1) * 0.73)
                z0[i] = z0[i] + d
            }
            for nd in 0..<model.mesh.nNodes {
                let da = model.mesh.alphaNodeToCoupled[nd]
                let aVal: Double = 0.12 + 0.05 * cos(Double(nd + 1) * 0.61)
                z0[da] = aVal
            }

            // Generate yielded plastic history prior to FD perturbation
            let pHist0 = model.makeZeroSubstratePlasticHistory()
            let iHist0 = model.usesPlasticSubstrateHistory ? model.makeZeroInterfaceSlipHistory() : nil
            var zPrior = z0.map { $0 * 0.5 }
            for nd in 0..<model.mesh.nNodes {
                let da = model.mesh.alphaNodeToCoupled[nd]
                zPrior[da] = z0[da] * 0.5
            }
            let committed = model.commitHistory(zFree: zPrior, mu: 0.45, subPlasticHistory: pHist0, intSlipHistory: iHist0)
            let pHist = committed.substrate
            let iHist = committed.interface

            // 1. Check evalMechanicalSubproblem residual & K_UU against FD
            let (uFilm, alphaNodes, uSub) = PhaseFieldSolvers.unpackBilayerCoupled(model: model, zFree: z0)
            let (rU, kUU, _) = model.evalMechanicalSubproblem(
                uFilm: uFilm, uSub: uSub, alphaNodes: alphaNodes, mu: mu,
                subPlasticHistory: pHist, intSlipHistory: iHist
            )
            let nUf = model.film.mesh.nFreeU
            let nUs = model.nSubDOFs
            let nU = nUf + nUs
            var vDirU = [Double](repeating: 0.0, count: nU)
            for i in 0..<nU { vDirU[i] = sin(Double(i + 1) * 0.47) }
            let kvU = kUU.matVec(vDirU)

            for i in stride(from: 0, to: nU, by: max(1, nU / 8)) {
                var uFp = uFilm, uSp = uSub, uFm = uFilm, uSm = uSub
                if i < nUf { uFp[i] += eps; uFm[i] -= eps }
                else { uSp[i - nUf] += eps; uSm[i - nUf] -= eps }
                let (_, _, ep) = model.evalMechanicalSubproblem(
                    uFilm: uFp, uSub: uSp, alphaNodes: alphaNodes, mu: mu,
                    subPlasticHistory: pHist, intSlipHistory: iHist
                )
                let (_, _, em) = model.evalMechanicalSubproblem(
                    uFilm: uFm, uSub: uSm, alphaNodes: alphaNodes, mu: mu,
                    subPlasticHistory: pHist, intSlipHistory: iHist
                )
                let fdR = (ep - em) / (2.0 * eps)
                let tolR = 1e-6 * max(1.0, abs(fdR))
                let diffR = abs(rU[i] - fdR)
                #expect(diffR < tolR, "Mechanical residual FD mismatch at \(i): \(rU[i]) vs \(fdR)")
            }

            let uFpDir = zip(uFilm, vDirU[0..<nUf]).map { $0 + eps * $1 }
            let uFmDir = zip(uFilm, vDirU[0..<nUf]).map { $0 - eps * $1 }
            let uSpDir = zip(uSub, vDirU[nUf..<nU]).map { $0 + eps * $1 }
            let uSmDir = zip(uSub, vDirU[nUf..<nU]).map { $0 - eps * $1 }
            let (rUp, _, _) = model.evalMechanicalSubproblem(
                uFilm: uFpDir, uSub: uSpDir, alphaNodes: alphaNodes, mu: mu,
                subPlasticHistory: pHist, intSlipHistory: iHist
            )
            let (rUm, _, _) = model.evalMechanicalSubproblem(
                uFilm: uFmDir, uSub: uSmDir, alphaNodes: alphaNodes, mu: mu,
                subPlasticHistory: pHist, intSlipHistory: iHist
            )
            for i in 0..<nU {
                let fdK = (rUp[i] - rUm[i]) / (2.0 * eps)
                let tolK = 1e-5 * max(1.0, abs(fdK))
                let diffK = abs(kvU[i] - fdK)
                #expect(diffK < tolK, "K_UU * v FD mismatch at \(i): \(kvU[i]) vs \(fdK)")
            }

            // 2. Check full 5-DOF evalState(needJac: true) vs FD & K_UU block equality
            let stFull = model.evalState(wFree: z0, mu: mu, needJac: true, subPlasticHistory: pHist, intSlipHistory: iHist)
            #expect(stFull.valid)
            guard case .sparse(let kFull) = stFull.stiffness else {
                Issue.record("Expected sparse tangent from BilayerFracture2DModel.evalState")
                return
            }
            var vDirFull = [Double](repeating: 0.0, count: model.nFreeDOFs)
            for i in 0..<vDirFull.count { vDirFull[i] = cos(Double(i + 1) * 0.59) }
            let kvFull = kFull.matVec(vDirFull)
            let zp = zip(z0, vDirFull).map { $0 + eps * $1 }
            let zm = zip(z0, vDirFull).map { $0 - eps * $1 }
            let stP = model.evalEnergyAndGradient(zFree: zp, mu: mu, subPlasticHistory: pHist, intSlipHistory: iHist)
            let stM = model.evalEnergyAndGradient(zFree: zm, mu: mu, subPlasticHistory: pHist, intSlipHistory: iHist)
            for i in 0..<model.nFreeDOFs {
                let fdKF = (stP.gradient[i] - stM.gradient[i]) / (2.0 * eps)
                let tolKF = 1e-5 * max(1.0, abs(fdKF))
                let diffKF = abs(kvFull[i] - fdKF)
                #expect(diffKF < tolKF, "K_full * v FD mismatch at \(i): \(kvFull[i]) vs \(fdKF)")
            }
            // Verify mechanical action on kFull matches kUU when delta_alpha == 0
            let zMechDir = PhaseFieldSolvers.packBilayerCoupled(
                model: model, uFilm: Array(vDirU[0..<nUf]),
                alphaNodes: [Double](repeating: 0.0, count: model.mesh.nNodes),
                uSub: Array(vDirU[nUf..<nU])
            )
            let kvFullU = kFull.matVec(zMechDir)
            for i in 0..<nUf {
                let cIdx = model.film.mesh.uSubToCoupled[i]
                #expect(abs(kvFullU[cIdx] - kvU[i]) < 1e-12)
            }
            for j in 0..<nUs {
                #expect(abs(kvFullU[model.nFilmDOFs + j] - kvU[nUf + j]) < 1e-12)
            }
        }
    }

    @Test("Bilayer 5-DOF Discrete Q1 Conic Stability: Schur identity, analytical map, history sensitivity & AT1 lock")
    func testBilayerDiscreteConicStabilityAndHistorySensitivity() throws {
        // 1. Exact Schur identity & unstable cracked mode on J2 bilayer
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let sub = J2SubstrateMaterial2D(
            law: .elastoplasticJ2, youngE: 0.35, poissonNu: 0.34, planeKind: .planeStress,
            yieldStress: 0.12, hardeningH: 0.04, thicknessRatio: 1.8
        )
        let model = BilayerFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.35, ell: 0.14, kRes: 1e-5, lam2: 0.55,
            interfacePlasticity: .elastoplastic, interfaceYieldStress: 0.18, interfaceHardeningH: 0.02,
            substrate: sub, irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            nx: 10, ny: 8, lx: 1.4, ly: 1.0, bcX: .periodic, bcY: .periodic
        )

        var expOpts = ExplorerOptions()
        expOpts.continuation.muMin = 0.0
        expOpts.continuation.muMax = 1.3
        expOpts.irreversibleLoadSteps = 10
        let tree = PhaseFieldSolvers.runBilayerPDAS(model: model, options: expOpts)
        let pts = tree.branches.first?.points ?? []
        #expect(pts.count == 11)

        // Pick a step during fracture growth with interior free cone nodes
        let midPt = pts[5]
        var preSub = model.makeZeroSubstratePlasticHistory()
        var preInt: SubstratePlasticHistory? = model.makeZeroInterfaceSlipHistory()
        var preLB = model.film.initialNotchAlphaLowerBound()
        for k in 0..<5 {
            let pk = pts[k]
            let com = model.commitHistory(zFree: pk.w, mu: pk.mu, subPlasticHistory: preSub, intSlipHistory: preInt)
            preSub = com.substrate
            preInt = com.interface
            for nd in 0..<model.mesh.nNodes {
                let da = model.mesh.alphaNodeToCoupled[nd]
                preLB[nd] = min(1.0, max(preLB[nd], pk.w[da]))
            }
        }
        let conic = model.evalDiscreteConicStability(
            zFree: midPt.w, mu: midPt.mu, alphaLower: preLB,
            skipWhenUnconstrainedStable: false,
            subPlasticHistory: preSub, intSlipHistory: preInt
        )
        #expect(conic.lambdaCone.isFinite)
        #expect(conic.modeCoupled.count == model.nFreeDOFs)
        if conic.freeConeNodes > 0 {
            let stFull = model.evalState(wFree: midPt.w, mu: midPt.mu, needJac: true, subPlasticHistory: preSub, intSlipHistory: preInt)
            if case .sparse(let kFull) = stFull.stiffness {
                let kv = kFull.matVec(conic.modeCoupled)
                var num = 0.0
                for i in 0..<kFull.n { num += conic.modeCoupled[i] * kv[i] }
                var den = 0.0
                for nd in 0..<model.mesh.nNodes {
                    let da = conic.modeDeltaAlpha[nd]
                    den += model.mesh.nodalAreaWeights[nd] * da * da
                }
                let ray = num / max(1e-24, den)
                #expect(abs(ray - conic.lambdaCone) < 1e-6 * max(1.0, abs(conic.lambdaCone)), "5-DOF Schur identity mismatch: \(ray) vs \(conic.lambdaCone)")
            } else {
                Issue.record("Expected sparse tangent")
            }
        }

        // 2. Yielded history sensitivity (pre-step yielded tangent is strictly softer than post-commit elastic tangent)
        //    and H_s == 0, H_int == 0 finite conic stability check
        let perfSub = J2SubstrateMaterial2D(
            law: .elastoplasticJ2, youngE: 0.4, poissonNu: 0.30, planeKind: .planeStress,
            yieldStress: 0.08, hardeningH: 0.0, thicknessRatio: 3.0
        )
        let perfModel = BilayerFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.4, ell: 0.14, kRes: 1e-6, lam2: 0.7,
            interfacePlasticity: .elastoplastic, interfaceYieldStress: 0.10, interfaceHardeningH: 0.0,
            substrate: perfSub, irreversible: true, loadingKind: .uniaxialStrain, notchKind: .none,
            nx: 8, ny: 6, lx: 1.2, ly: 0.9, bcX: .periodic, bcY: .periodic
        )
        let mapPerf = perfModel.stabilityMap(overdrive: 0.05, gridN: 21)
        #expect(mapPerf.isValid)
        let muOver = (mapPerf.muUnilateral.isFinite ? mapPerf.muUnilateral : mapPerf.muThreshold) * 1.15
        var zPert = perfModel.homogeneousState(mu: muOver)
        for j in 0..<perfModel.nSubDOFs { zPert[perfModel.nFilmDOFs + j] += 0.02 * sin(Double(j + 1)) }
        for iu in 0..<perfModel.film.mesh.nFreeU { zPert[perfModel.film.mesh.uSubToCoupled[iu]] += 0.025 * sin(Double(iu + 1)) }
        let zeroSub = perfModel.makeZeroSubstratePlasticHistory()
        let zeroInt = perfModel.makeZeroInterfaceSlipHistory()
        let postCommit = perfModel.commitHistory(zFree: zPert, mu: muOver, subPlasticHistory: zeroSub, intSlipHistory: zeroInt)
        let cPre = perfModel.evalDiscreteConicStability(
            zFree: zPert, mu: muOver, skipWhenUnconstrainedStable: false,
            subPlasticHistory: zeroSub, intSlipHistory: zeroInt
        )
        let cPost = perfModel.evalDiscreteConicStability(
            zFree: zPert, mu: muOver, skipWhenUnconstrainedStable: false,
            subPlasticHistory: postCommit.substrate, intSlipHistory: postCommit.interface
        )
        #expect(cPre.lambdaCone.isFinite && cPost.lambdaCone.isFinite)
        #expect(!cPre.isUnilaterallyStable, "Above muUnilateral on periodic T2 (mu=\(muOver), mu_b=\(mapPerf.muThreshold), mu_s=\(mapPerf.muUnilateral)), discrete Q1 conic check must detect instability")
        #expect(cPre.lambdaCone <= cPost.lambdaCone + 1e-7, "Pre-step yielded tangent should be <= post-commit elastic tangent: \(cPre.lambdaCone) vs \(cPost.lambdaCone)")

        // 3. AT1 analytical lock on periodic mesh vs non-lock on natural edges with Poisson mismatch
        let subEl = J2SubstrateMaterial2D(
            law: .linearElastic, youngE: 0.4, poissonNu: 0.42, planeKind: .planeStress,
            yieldStress: 1.0, hardeningH: 0.0, thicknessRatio: 2.0
        )
        let perAT1 = BilayerFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.5, ell: 0.14, kRes: 1e-6, lam2: 0.6,
            substrate: subEl, irreversible: true, loadingKind: .uniaxialStress, notchKind: .none,
            nx: 6, ny: 6, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic
        )
        let muLowAT1 = perAT1.film.elasticThresholdMu * 0.5
        let conicLock = perAT1.evalDiscreteConicStability(zFree: perAT1.homogeneousState(mu: muLowAT1), mu: muLowAT1)
        #expect(conicLock.isUnilaterallyStable && conicLock.lambdaCone == .infinity)

        let natAT1 = BilayerFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.5, ell: 0.14, kRes: 1e-6, lam2: 0.6,
            substrate: subEl, irreversible: true, loadingKind: .uniaxialStress, notchKind: .none,
            nx: 6, ny: 6, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .natural
        )
        let muNat = natAT1.film.elasticThresholdMu * 0.85
        let zNatHom = natAT1.homogeneousState(mu: muNat)
        let (uFNat, aNat, uSNat) = PhaseFieldSolvers.unpackBilayerCoupled(model: natAT1, zFree: zNatHom)
        let (uFEq, uSEq) = PhaseFieldSolvers.solveBilayerMechanicalFixedAlpha(
            model: natAT1, uFilmInit: uFNat, uSubInit: uSNat, alphaNodes: aNat, mu: muNat,
            subPlasticHistory: J2PlasticHistory2D.zero(nGaussPoints: 0)
        )
        let zNatEq = PhaseFieldSolvers.packBilayerCoupled(model: natAT1, uFilm: uFEq, alphaNodes: aNat, uSub: uSEq)
        let conicNat = natAT1.evalDiscreteConicStability(zFree: zNatEq, mu: muNat)
        #expect(conicNat.isUnilaterallyStable)
    }

    @Test("Bilayer 5-DOF PDAS vs L-BFGS parity, defect-free T^2 conic escape, reversible AT2, and L-BFGS stability monitor")
    func testBilayerPDASIrreversibleAndLBFGSParity() throws {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let sub = J2SubstrateMaterial2D(
            law: .elastoplasticJ2, youngE: 0.35, poissonNu: 0.34, planeKind: .planeStress,
            yieldStress: 0.10, hardeningH: 0.03, thicknessRatio: 1.8
        )
        // 1. Notched irreversible AT1 + J2 substrate + J2 interface: PDAS vs L-BFGS parity + inner records + substrate arrays
        let model = BilayerFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.35, ell: 0.14, kRes: 1e-5, lam2: 0.55,
            interfacePlasticity: .elastoplastic, interfaceYieldStress: 0.18, interfaceHardeningH: 0.02,
            substrate: sub, irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            nx: 10, ny: 8, lx: 1.4, ly: 1.0, bcX: .periodic, bcY: .periodic
        )
        var pdasOpts = ExplorerOptions()
        pdasOpts.continuation.muMin = 0.0
        pdasOpts.continuation.muMax = 1.25
        pdasOpts.irreversibleLoadSteps = 10
        pdasOpts.recordInnerHistory = true
        pdasOpts.innerFrameStride = 4
        let pdasRes = PhaseFieldSolvers.runBilayerPDASWithTrace(model: model, options: pdasOpts)
        let pdasPts = pdasRes.tree.branches.first?.points ?? []
        #expect(pdasPts.count == 11)
        #expect(!pdasRes.innerRecords.isEmpty)
        #expect(!pdasRes.innerFrames.isEmpty)
        // Check irreversibility alpha_dot >= 0 and substrate field attachments
        for step in 1..<pdasPts.count {
            for nd in 0..<model.mesh.nNodes {
                let da = model.mesh.alphaNodeToCoupled[nd]
                #expect(pdasPts[step].w[da] + 1e-7 >= pdasPts[step - 1].w[da])
            }
        }
        let pdasLast = try #require(pdasPts.last)
        #expect(pdasLast.substratePlasticStrain?.count == model.mesh.nNodes)
        #expect(pdasLast.substrateSlip?.count == model.mesh.nNodes)
        #expect(pdasLast.substrateVonMises?.count == model.mesh.nNodes)
        #expect((pdasLast.substratePlasticStrain?.max() ?? 0.0) > 1e-4)

        let lbfgsOpts = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 1.25, nLoadSteps: 10,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 12, maxLBFGSIters: 300, gradTol: 1e-5, noiseAmplitude: 0.0, computeStability: false
        )
        let (lbfgsTree, lbfgsStats) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(model: model, options: lbfgsOpts)
        let lbfgsLast = try #require(lbfgsTree.branches.first?.points.last)
        #expect(lbfgsStats.unconvergedSteps == 0)
        let relE = abs(pdasLast.energy - lbfgsLast.energy) / max(1e-6, abs(lbfgsLast.energy))
        #expect(relE < 1.5e-2, "Bilayer PDAS energy \(pdasLast.energy) vs L-BFGS \(lbfgsLast.energy)")
        #expect(abs(pdasLast.force - lbfgsLast.force) < 0.05, "Bilayer PDAS stress \(pdasLast.force) vs L-BFGS \(lbfgsLast.force)")

        // 2. Defect-free periodic T^2 AT2 bilayer (Lx > lambda_th): stays homogeneous in [0, mu_c) and escapes past mu_c via conic check
        let modelT2 = BilayerFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.35, ell: 0.08, kRes: 1e-6, lam2: 0.85,
            interfacePlasticity: .linearElastic,
            substrate: J2SubstrateMaterial2D(
                law: .linearElastic, youngE: 0.25, poissonNu: 0.25, planeKind: .planeStress,
                yieldStress: 1.0, hardeningH: 0.0, thicknessRatio: 1.5
            ),
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .none,
            nx: 16, ny: 6, lx: 1.8, ly: 0.8, bcX: .periodic, bcY: .periodic
        )
        let mapT2 = modelT2.stabilityMap(overdrive: 0.05, gridN: 25)
        #expect(mapT2.muThreshold.isFinite && mapT2.muUnilateral.isFinite)
        let muEnd = max(2.0, mapT2.muUnilateral * 1.25)
        var t2Opts = ExplorerOptions()
        t2Opts.continuation.muMin = 0.0
        t2Opts.continuation.muMax = muEnd
        t2Opts.irreversibleLoadSteps = 12
        let t2Tree = PhaseFieldSolvers.runBilayerPDAS(model: modelT2, options: t2Opts)
        let t2Pts = t2Tree.branches.first?.points ?? []
        #expect(t2Pts.count == 13)
        if let early = t2Pts.first(where: { $0.mu > 0.2 && $0.mu < 0.8 * mapT2.muThreshold }) {
            #expect(early.ampS < 1e-4 && early.nNeg == 0)
        }
        let t2Last = try #require(t2Pts.last)
        let t2Contrast = t2Last.extra.maxField - t2Last.extra.minField
        #expect(t2Contrast > 0.35 && t2Last.ampS > 0.05 && t2Last.extra.maxDamage > 0.70,
                "Defect-free T2 bilayer PDAS should escape past instability threshold (lam_th=\(mapT2.lambdaThreshold), mu_b=\(mapT2.muThreshold), mu_s=\(mapT2.muUnilateral), muEnd=\(muEnd), maxAlpha=\(t2Last.extra.maxDamage), contrast=\(t2Contrast), ampS=\(t2Last.ampS))")

        // 3. L-BFGS computeStability parity in the metastable window on irreversible AT1 bilayer
        let monoAT1 = BilayerFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.45, ell: 0.14, kRes: 1e-6, lam2: 0.7,
            interfacePlasticity: .linearElastic,
            substrate: J2SubstrateMaterial2D(
                law: .linearElastic, youngE: 0.25, poissonNu: 0.25, planeKind: .planeStress,
                yieldStress: 1.0, hardeningH: 0.0, thicknessRatio: 1.5
            ),
            irreversible: true, loadingKind: .uniaxialStress, notchKind: .none,
            nx: 8, ny: 6, lx: 1.2, ly: 0.9, bcX: .periodic, bcY: .periodic
        )
        let stabOpts = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: monoAT1.film.elasticThresholdMu * 1.15, nLoadSteps: 6,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 10, maxLBFGSIters: 150, gradTol: 1e-5, noiseAmplitude: 0.0, computeStability: true
        )
        let (stabTree, _) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(model: monoAT1, options: stabOpts)
        let stabPts = stabTree.branches.first?.points ?? []
        #expect(!stabPts.isEmpty)
        for pt in stabPts where pt.mu <= monoAT1.film.elasticThresholdMu * 1.05 && pt.ampS < 1e-4 && pt.nNeg >= 0 {
            #expect(pt.nNeg == 0, "Irreversible AT1 metastable state should be unilaterally stable (nNeg==0) in L-BFGS bilayer monitor, got nNeg=\(pt.nNeg) at mu=\(pt.mu)")
        }

        // 4. Reversible AT2 bilayer PDAS with J2 substrate + center notch
        let revModel = BilayerFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.35, ell: 0.14, kRes: 1e-5, lam2: 0.55,
            interfacePlasticity: .elastoplastic, interfaceYieldStress: 0.16, interfaceHardeningH: 0.02,
            substrate: sub, irreversible: false, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            nx: 8, ny: 6, lx: 1.2, ly: 0.9, bcX: .periodic, bcY: .periodic
        )
        var revOpts = ExplorerOptions()
        revOpts.continuation.muMin = 0.0
        revOpts.continuation.muMax = 1.15
        revOpts.irreversibleLoadSteps = 8
        let revTree = PhaseFieldSolvers.runBilayerPDAS(model: revModel, options: revOpts)
        let revLast = try #require(revTree.branches.first?.points.last)
        #expect(revLast.energy.isFinite && revLast.extra.maxDamage > 0.35)
        #expect((revLast.substratePlasticStrain?.max() ?? 0.0) > 1e-4)
        #expect((revLast.substrateSlip?.max() ?? 0.0) >= 0.0)
    }

    @Test("enableDiscreteConicStability toggle ON/OFF controls per-step Q1 conic escape on 3-DOF and 5-DOF PDAS")
    func testPDASDiscreteConicToggleOffSkipsEscape() throws {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        // 1. 3-DOF periodic T^2 AT2
        let mesh3 = QuadMesh2D(nx: 12, ny: 6, lx: 1.8, ly: 0.9, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let m3 = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.35, ell: 0.08, kRes: 1e-6,
            lam2: 0.85, irreversible: true, loadingKind: .uniaxialStrain, notchKind: .none, mesh: mesh3
        )
        let map3 = m3.stabilityMap(overdrive: 0.05, gridN: 25)
        let muEnd3 = max(2.0, (map3.muUnilateral.isFinite ? map3.muUnilateral : map3.muThreshold) * 1.25)
        var opts3Off = ExplorerOptions()
        opts3Off.continuation.muMin = 0.0
        opts3Off.continuation.muMax = muEnd3
        opts3Off.irreversibleLoadSteps = 10
        opts3Off.enableDiscreteConicStability = false
        let tree3Off = PhaseFieldSolvers.explore(model: m3, options: opts3Off)
        let last3Off = try #require(tree3Off.branches.first?.points.last)
        #expect(last3Off.ampS < 1e-4, "3-DOF PDAS with conic stability OFF should stay on homogeneous branch (ampS=\(last3Off.ampS))")

        var opts3On = opts3Off
        opts3On.enableDiscreteConicStability = true
        let tree3On = PhaseFieldSolvers.explore(model: m3, options: opts3On)
        let last3On = try #require(tree3On.branches.first?.points.last)
        #expect(last3On.ampS > 0.05 && (last3On.extra.maxField - last3On.extra.minField) > 0.35)

        // 2. 5-DOF bilayer periodic T^2 AT2
        let m5 = BilayerFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.35, ell: 0.08, kRes: 1e-6, lam2: 0.85,
            interfacePlasticity: .linearElastic,
            substrate: J2SubstrateMaterial2D(
                law: .linearElastic, youngE: 0.25, poissonNu: 0.25, planeKind: .planeStress,
                yieldStress: 1.0, hardeningH: 0.0, thicknessRatio: 1.5
            ),
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .none,
            nx: 14, ny: 6, lx: 1.8, ly: 0.8, bcX: .periodic, bcY: .periodic
        )
        let map5 = m5.stabilityMap(overdrive: 0.05, gridN: 25)
        let muEnd5 = max(2.0, (map5.muUnilateral.isFinite ? map5.muUnilateral : map5.muThreshold) * 1.25)
        var opts5Off = ExplorerOptions()
        opts5Off.continuation.muMin = 0.0
        opts5Off.continuation.muMax = muEnd5
        opts5Off.irreversibleLoadSteps = 10
        opts5Off.enableDiscreteConicStability = false
        let tree5Off = PhaseFieldSolvers.runBilayerPDAS(model: m5, options: opts5Off)
        let last5Off = try #require(tree5Off.branches.first?.points.last)
        #expect(last5Off.ampS < 1e-4, "5-DOF bilayer PDAS with conic stability OFF should stay homogeneous (ampS=\(last5Off.ampS))")

        var opts5On = opts5Off
        opts5On.enableDiscreteConicStability = true
        let tree5On = PhaseFieldSolvers.runBilayerPDAS(model: m5, options: opts5On)
        let last5On = try #require(tree5On.branches.first?.points.last)
        #expect(last5On.ampS > 0.05 && (last5On.extra.maxField - last5On.extra.minField) > 0.35)
    }

    @Test("Coupled 2-block K_mech preconditioner matches evalMechanicalSubproblem tangent and is strictly SPD under H_s=0 + Free Shear-Lag")
    func testCoupled2BlockSPDPreconditionerParityAndInertia() throws {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let model = BilayerFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.4, ell: 0.08, kRes: 1e-6, lam2: 0.85,
            interfacePlasticity: .elastoplastic,
            interfaceYieldStress: 0.02,
            interfaceHardeningH: 0.0,
            substrate: J2SubstrateMaterial2D(
                law: .elastoplasticJ2, youngE: 0.2, poissonNu: 0.35, planeKind: .planeStress,
                yieldStress: 0.015, hardeningH: 0.0, thicknessRatio: 2.0
            ),
            irreversible: true, irreversibilityMode: .monotoneEverywhere,
            loadingKind: .uniaxialStrain, notchKind: .none,
            nx: 12, ny: 6, lx: 1.6, ly: 0.8,
            bcX: .dirichlet, bcY: .periodic, filmBCX: .natural, filmBCY: .periodic
        )
        let fMesh = model.film.mesh
        let nUf = fMesh.nFreeU
        let nUs = model.subMesh.nFreeU
        let nA = fMesh.nNodes
        var z = [Double](repeating: 0.0, count: model.nFreeDOFs)
        for iu in 0..<nUf { z[fMesh.uSubToCoupled[iu]] = 0.08 * sin(Double(iu + 1) * 0.27) }
        for iu in 0..<nUs { z[model.nFilmDOFs + iu] = 0.05 * cos(Double(iu + 1) * 0.19) }

        let precElastic = model.assembleCoupled2BlockSPDPreconditioner(zFree: z, mu: 0.25, undamaged: false)
        var uFilm = [Double](repeating: 0.0, count: nUf)
        for iu in 0..<nUf { uFilm[iu] = z[fMesh.uSubToCoupled[iu]] }
        let uSub = Array(z[model.nFilmDOFs..<(model.nFilmDOFs + nUs)])
        let aZero = [Double](repeating: 0.0, count: nA)
        let mech = model.evalMechanicalSubproblem(
            uFilm: uFilm, uSub: uSub, alphaNodes: aZero, mu: 0.25,
            preconditionerFloor: true, needJac: true
        )
        #expect(precElastic.kMechU.n == mech.stiffness.n)
        #expect(precElastic.kMechU.values.count == mech.stiffness.values.count)
        var maxDiff = 0.0
        for i in 0..<precElastic.kMechU.values.count {
            let d = abs(precElastic.kMechU.values[i] - mech.stiffness.values[i])
            if d > maxDiff { maxDiff = d }
        }
        #expect(maxDiff < 1e-12, "Coupled kMechU should match evalMechanicalSubproblem tangent exactly (maxDiff=\(maxDiff))")

        // Verify off-diagonal K_fs coupling block is populated (row < nUf in col >= nUf)
        var offDiagMax = 0.0
        let pat = precElastic.kMechU.pattern
        for col in nUf..<pat.n {
            for p in pat.colStarts[col]..<pat.colStarts[col + 1] {
                if Int(pat.rowIndices[p]) < nUf {
                    offDiagMax = max(offDiagMax, abs(precElastic.kMechU.values[p]))
                }
            }
        }
        #expect(offDiagMax > 1e-3, "Off-diagonal film-substrate coupling block K_fs must be nonzero")

        // High strain + damage + H_s=0 plastic substrate & interface slip must stay strictly SPD
        for nd in 0..<nA { z[fMesh.alphaNodeToCoupled[nd]] = (nd % 3 == 0) ? 0.85 : 0.15 }
        let precYielded = model.assembleCoupled2BlockSPDPreconditioner(zFree: z, mu: 0.65, undamaged: false)
        let inMech = AccelerateLA.sparseInertia(precYielded.kMechU)
        let inAlpha = AccelerateLA.sparseInertia(precYielded.hAlpha)
        #expect(inMech?.positive == precYielded.kMechU.n && inMech?.zero == 0 && inMech?.negative == 0,
                "Coupled K_mech must be strictly SPD even under H_s=0 plasticity and Free Shear-Lag (got \(String(describing: inMech)))")
        #expect(inAlpha?.positive == precYielded.hAlpha.n && inAlpha?.zero == 0 && inAlpha?.negative == 0,
                "H_alpha must be strictly SPD (got \(String(describing: inAlpha)))")
    }

    @Test("AT1 KKT warm-start & complementarity gate prevent subcritical spurious alpha while allowing nucleation past mu_e")
    func testAT1KKTWarmStartAndComplementarityGate() throws {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)
        let sub = J2SubstrateMaterial2D(
            law: .linearElastic, youngE: 0.15, poissonNu: 0.35, planeKind: .planeStress,
            yieldStress: 0.1, hardeningH: 0.0, thicknessRatio: 5.0
        )
        for freeEdges in [false, true] {
            let model = BilayerFracture2DModel(
                material: mat, pfKind: .at1, gc: 0.25, ell: 0.08, kRes: 1e-6, lam2: freeEdges ? 0.25 : 2.0,
                interfacePlasticity: .linearElastic,
                substrate: sub,
                irreversible: true, irreversibilityMode: .monotoneEverywhere,
                loadingKind: .uniaxialStrain, notchKind: .none,
                nx: 16, ny: 6, lx: 1.6, ly: 0.6,
                bcX: .dirichlet, bcY: .periodic,
                filmBCX: freeEdges ? .natural : .dirichlet, filmBCY: .periodic
            )
            let muE = model.film.elasticThresholdMu
            let muMaxUse = freeEdges ? (muE * 2.0) : (muE * 1.45)
            let opts = PhaseFieldLBFGSOptions(
                muMin: 0.0, muMax: muMaxUse, nLoadSteps: freeEdges ? 14 : 10,
                backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
                historyM: 12, maxLBFGSIters: 200, gradTol: 1e-5, alConstraintTol: 1e-5,
                noiseAmplitude: 0.002
            )
            let (tree, stats) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(model: model, options: opts)
            #expect(tree.branches.count == 1)
            let pts = tree.branches[0].points
            #expect(pts.count == (freeEdges ? 15 : 11))
            #expect(stats.maxConstraintViolation < 1e-4)
            #expect(stats.preconditionerRefreshes <= 15, "Refreshes should stay low with coupled K_mech + refreshAlphaOnly (got \(stats.preconditionerRefreshes))")

            for pt in pts where pt.mu < 0.85 * muE {
                #expect(pt.extra.maxDamage <= 1e-12,
                        "Subcritical AT1 step (freeEdges=\(freeEdges), mu=\(pt.mu) < \(0.85 * muE)) drifted to maxDamage=\(pt.extra.maxDamage)")
            }
            let last = try #require(pts.last)
            #expect(last.extra.maxDamage > 0.5,
                    "AT1 model should nucleate damage above mu_e (freeEdges=\(freeEdges), maxDamage=\(last.extra.maxDamage))")
        }
    }

    @Test("Milestone 2 fast-path parity (computeDiagnostics, scratch-pool, fused J2 loops, parallel commitHistory/nodalFields & workspace SparseSolve)")
    func testMilestone2FastPathAndScratchParity() throws {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)

        // 1. 3-DOF (>= 512 elems -> exercises GradientScratchPool & parallelReduceChunks)
        let mesh3 = QuadMesh2D(nx: 32, ny: 18, lx: 2.0, ly: 1.2, bcX: .dirichlet, bcY: .periodic)
        let m3 = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.4, ell: 0.08, kRes: 1e-6, lam2: 0.5,
            substratePlasticity: .elastoplastic, substrateYieldStress: 0.05, substrateHardeningH: 0.01,
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch, mesh: mesh3
        )
        var z3 = m3.homogeneousState(mu: 0.45)
        for i in 0..<z3.count { z3[i] += 0.02 * sin(Double(i + 1) * 0.23) }
        for nd in 0..<mesh3.nNodes {
            let da = mesh3.alphaNodeToCoupled[nd]
            z3[da] = min(0.95, max(0.05, 0.25 + 0.2 * cos(Double(nd) * 0.13)))
        }
        let h3 = m3.commitSubstrateHistory(zFree: z3, mu: 0.45, previous: nil)
        let ev3Full = m3.evalEnergyAndGradient(zFree: z3, mu: 0.45, substrateHistory: h3, computeDiagnostics: true)
        let ev3Fast = m3.evalEnergyAndGradient(zFree: z3, mu: 0.45, substrateHistory: h3, computeDiagnostics: false)
        #expect(ev3Full.valid && ev3Fast.valid)
        #expect(abs(ev3Full.energy - ev3Fast.energy) < 1e-13)
        #expect(abs(ev3Full.force - ev3Fast.force) < 1e-13)
        var maxG3 = 0.0
        for i in 0..<ev3Full.gradient.count { maxG3 = max(maxG3, abs(ev3Full.gradient[i] - ev3Fast.gradient[i])) }
        #expect(maxG3 < 1e-13, "3-DOF fast-path gradient mismatch: \(maxG3)")

        // 2. 5-DOF Matched Conformal Bilayer (>= 512 elems -> fused Loop 1 + Loop 2, parallel commitHistory & nodalSubstrateFields)
        let subJ2 = J2SubstrateMaterial2D(
            law: .elastoplasticJ2, youngE: 0.3, poissonNu: 0.35, planeKind: .planeStress,
            yieldStress: 0.04, hardeningH: 0.02, thicknessRatio: 3.0
        )
        let m5 = BilayerFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.35, ell: 0.08, kRes: 1e-6, lam2: 0.4,
            interfacePlasticity: .elastoplastic, interfaceYieldStress: 0.03, interfaceHardeningH: 0.01,
            substrate: subJ2, irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            nx: 32, ny: 18, lx: 2.0, ly: 1.2, bcX: .dirichlet, bcY: .periodic, filmBCX: .natural, filmBCY: .periodic
        )
        #expect(m5.isMatchedConformal)
        var z5 = m5.homogeneousState(mu: 0.5)
        for i in 0..<z5.count { z5[i] += 0.025 * sin(Double(i + 1) * 0.19) }
        for nd in 0..<m5.film.mesh.nNodes {
            let da = m5.film.mesh.alphaNodeToCoupled[nd]
            z5[da] = min(0.95, max(0.05, 0.2 + 0.15 * sin(Double(nd) * 0.11)))
        }
        let h5 = m5.commitHistory(
            zFree: z5, mu: 0.5,
            subPlasticHistory: m5.makeZeroSubstratePlasticHistory(),
            intSlipHistory: m5.makeZeroInterfaceSlipHistory()
        )
        #expect((h5.substrate.p.max() ?? 0.0) > 1e-3, "Parallel commitHistory should accumulate substrate J2 plasticity")
        #expect((h5.interface?.p.max() ?? 0.0) > 1e-4, "Parallel commitHistory should accumulate interface plastic slip")

        let ev5Full = m5.evalEnergyAndGradient(
            zFree: z5, mu: 0.5, subPlasticHistory: h5.substrate, intSlipHistory: h5.interface, computeDiagnostics: true
        )
        let ev5Fast = m5.evalEnergyAndGradient(
            zFree: z5, mu: 0.5, subPlasticHistory: h5.substrate, intSlipHistory: h5.interface, computeDiagnostics: false
        )
        #expect(ev5Full.valid && ev5Fast.valid)
        #expect(abs(ev5Full.energy - ev5Fast.energy) < 1e-13)
        #expect(abs(ev5Full.force - ev5Fast.force) < 1e-13)
        var maxG5 = 0.0
        for i in 0..<ev5Full.gradient.count { maxG5 = max(maxG5, abs(ev5Full.gradient[i] - ev5Fast.gradient[i])) }
        #expect(maxG5 < 1e-13, "5-DOF matched fast-path gradient mismatch: \(maxG5)")

        // Determinism of parallel nodalSubstrateFields
        let nfA = m5.nodalSubstrateFields(zFree: z5, mu: 0.5, subPlasticHistory: h5.substrate, intSlipHistory: h5.interface)
        let nfB = m5.nodalSubstrateFields(zFree: z5, mu: 0.5, subPlasticHistory: h5.substrate, intSlipHistory: h5.interface)
        #expect((nfA.plasticStrain?.max() ?? 0.0) > 1e-4)
        #expect((nfA.slip?.max() ?? 0.0) > 1e-4)
        #expect(nfA.vonMises == nfB.vonMises && nfA.plasticStrain == nfB.plasticStrain && nfA.slip == nfB.slip)

        // 3. 5-DOF Unmatched Patterned-Island Bilayer (>= 512 elems -> !isMatchedConformal Loop 1 + Loop 2)
        let patCfg = MacroscopicGeometryConfig2D.preset(.patternedIsland, lx: 1.4, enabled: true)
        let biBuilt = MacroscopicQuadMesher2D.buildBilayer(config: patCfg, nx: 32, ny: 18, lx: 1.4, ly: 1.0)
        let patFilm = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.35, ell: 0.08, kRes: 1e-6, lam2: .infinity, mesh: biBuilt.filmMesh
        )
        let mPat = BilayerFracture2DModel(
            film: patFilm, subMesh: biBuilt.subMesh, filmToSubElement: biBuilt.filmToSubElement,
            substrate: subJ2, lam2: 0.4, interfacePlasticity: .elastoplastic,
            interfaceYieldStress: 0.03, interfaceHardeningH: 0.01
        )
        #expect(!mPat.isMatchedConformal)
        var zPat = mPat.homogeneousState(mu: 0.45)
        for i in 0..<zPat.count { zPat[i] += 0.02 * cos(Double(i + 1) * 0.21) }
        for nd in 0..<mPat.film.mesh.nNodes {
            let da = mPat.film.mesh.alphaNodeToCoupled[nd]
            zPat[da] = min(0.95, max(0.05, 0.22 + 0.1 * sin(Double(nd) * 0.09)))
        }
        let hPat = mPat.commitHistory(
            zFree: zPat, mu: 0.45,
            subPlasticHistory: mPat.makeZeroSubstratePlasticHistory(),
            intSlipHistory: mPat.makeZeroInterfaceSlipHistory()
        )
        let evPatFull = mPat.evalEnergyAndGradient(
            zFree: zPat, mu: 0.45, subPlasticHistory: hPat.substrate, intSlipHistory: hPat.interface, computeDiagnostics: true
        )
        let evPatFast = mPat.evalEnergyAndGradient(
            zFree: zPat, mu: 0.45, subPlasticHistory: hPat.substrate, intSlipHistory: hPat.interface, computeDiagnostics: false
        )
        #expect(evPatFull.valid && evPatFast.valid)
        #expect(abs(evPatFull.energy - evPatFast.energy) < 1e-13)
        #expect(abs(evPatFull.force - evPatFast.force) < 1e-13)
        var maxGPat = 0.0
        for i in 0..<evPatFull.gradient.count { maxGPat = max(maxGPat, abs(evPatFull.gradient[i] - evPatFast.gradient[i])) }
        #expect(maxGPat < 1e-13, "5-DOF patterned-island fast-path gradient mismatch: \(maxGPat)")

        // 4. 8-DOF Buckling (>= 512 elems -> fused continuum J2 loop & scratch pool)
        let oop = OutOfPlanePlateConfig2D(
            enabled: true, thicknessHf: 0.06, foundationKind: .unilateralCohesiveDelam,
            kPerp: 2.0, cohesiveGamma: 0.02, contactPenaltyRatio: 40.0, degradeBending: true, imperfectionAmp: 1e-2
        )
        let m8 = BucklingFracture2DModel(base: .bilayer(m5), outOfPlane: oop)
        var z8 = m8.homogeneousState(mu: 0.45)
        for i in 0..<z5.count { z8[i] = z5[i] }
        for i in m8.nPlanarDOFs..<m8.nFreeDOFs { z8[i] = 0.015 * sin(Double(i) * 0.17) }
        let ev8Full = m8.evalEnergyAndGradient(
            zFree: z8, mu: 0.45, subPlasticHistory: h5.substrate, intSlipHistory: h5.interface, computeDiagnostics: true
        )
        let ev8Fast = m8.evalEnergyAndGradient(
            zFree: z8, mu: 0.45, subPlasticHistory: h5.substrate, intSlipHistory: h5.interface, computeDiagnostics: false
        )
        #expect(ev8Full.valid && ev8Fast.valid)
        #expect(abs(ev8Full.energy - ev8Fast.energy) < 1e-13)
        #expect(abs(ev8Full.force - ev8Fast.force) < 1e-13)
        var maxG8 = 0.0
        for i in 0..<ev8Full.gradient.count { maxG8 = max(maxG8, abs(ev8Full.gradient[i] - ev8Fast.gradient[i])) }
        #expect(maxG8 < 1e-13, "8-DOF Buckling fast-path gradient mismatch: \(maxG8)")

        // 5. Workspace-backed SparseCholeskyFactor parity across concurrent calls
        let pCoupled = m5.assembleCoupled2BlockSPDPreconditioner(zFree: z5, mu: 0.5, undamaged: false)
        let kMat = pCoupled.kMechU
        let chol = SparseCholeskyFactor(matrix: kMat)
        #expect(chol.isCholeskyActive)
        var rhs = [Double](repeating: 0.0, count: kMat.n)
        for i in 0..<kMat.n { rhs[i] = sin(Double(i + 1) * 0.31) }
        let xRef = chol.solve(rhs)
        let xHalfRef = chol.applyHalfInverseTranspose(chol.applyHalfInverse(rhs))
        var maxHalfDiff = 0.0
        for i in 0..<kMat.n { maxHalfDiff = max(maxHalfDiff, abs(xRef[i] - xHalfRef[i])) }
        #expect(maxHalfDiff < 1e-11, "SparseCholeskyFactor workspace M^-T M^-1 vs A^-1 mismatch: \(maxHalfDiff)")
        let resChk = kMat.matVec(xRef)
        var maxResDiff = 0.0
        for i in 0..<kMat.n { maxResDiff = max(maxResDiff, abs(resChk[i] - rhs[i])) }
        #expect(maxResDiff < 1e-10, "SparseCholeskyFactor workspace A*x - b residual: \(maxResDiff)")

        let rhsConst = rhs
        nonisolated(unsafe) var maxConcErr = 0.0
        let errLock = NSLock()
        DispatchQueue.concurrentPerform(iterations: 8) { tid in
            var localRhs = rhsConst
            let s = Double(tid + 1)
            for i in 0..<localRhs.count { localRhs[i] *= s }
            let xC = chol.applyHalfInverseTranspose(chol.applyHalfInverse(localRhs))
            var localErr = 0.0
            for i in 0..<xC.count { localErr = max(localErr, abs(xC[i] - s * xRef[i])) }
            errLock.lock()
            maxConcErr = max(maxConcErr, localErr)
            errLock.unlock()
        }
        #expect(maxConcErr < 1e-11, "Concurrent workspace-backed SparseSolve mismatch: \(maxConcErr)")
    }

    @Test("Locked-crack notch (alphaLower == 1) KKT lamHi warm-start & interior small-mu AT2 non-snap")
    func testLockedCrackWarmStartAndInteriorAT2NonSnap() throws {
        // 1. Center-notched 5-DOF AT1 bilayer exercises alphaLower[nd] == 1.0 under driving force (lamHi warm-start)
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)
        let sub = J2SubstrateMaterial2D(
            law: .linearElastic, youngE: 0.25, poissonNu: 0.35, planeKind: .planeStress,
            yieldStress: 0.1, hardeningH: 0.0, thicknessRatio: 3.0
        )
        let mNotch = BilayerFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.25, ell: 0.08, kRes: 1e-6, lam2: 0.5,
            interfacePlasticity: .linearElastic, substrate: sub,
            irreversible: true, irreversibilityMode: .monotoneEverywhere,
            loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            nx: 16, ny: 10, lx: 1.6, ly: 1.0, bcX: .dirichlet, bcY: .periodic
        )
        let notchOpts = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.9, nLoadSteps: 6,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 12, maxLBFGSIters: 200, gradTol: 1e-5, alConstraintTol: 1e-5,
            noiseAmplitude: 0.0
        )
        let (nTree, nStats) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(model: mNotch, options: notchOpts)
        #expect(nTree.branches.count == 1 && nTree.branches[0].points.count == 7)
        #expect(nStats.unconvergedSteps == 0)
        #expect(nStats.maxConstraintViolation < 1e-4)
        #expect((nTree.branches[0].points.last?.extra.maxDamage ?? 0.0) >= 0.999)

        // 2. Interior AT2 solution with 0 < a_hom < alConstraintTol must NOT be snapped to 0.0 by projectAndSnapALBounds
        let meshAT2 = QuadMesh2D(nx: 8, ny: 4, lx: 1.0, ly: 0.5, bcX: .periodic, bcY: .periodic)
        let mAT2 = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.5, ell: 0.08, kRes: 1e-6, lam2: .infinity,
            irreversible: false, loadingKind: .uniaxialStrain, notchKind: .none, mesh: meshAT2
        )
        let muSmall = 0.005
        let expectedAHom = mAT2.homogeneousAlpha(mu: muSmall)
        #expect(expectedAHom > 1e-7 && expectedAHom < 1e-4, "Test precondition: expected interior a_hom=\(expectedAHom)")
        let at2Opts = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: muSmall, nLoadSteps: 2,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 10, maxLBFGSIters: 100, gradTol: 1e-8, alConstraintTol: 1e-4,
            noiseAmplitude: 0.0
        )
        let (at2Tree, _) = PhaseFieldLBFGSSolver.runQuasiStatic(model: mAT2, options: at2Opts)
        let at2Last = try #require(at2Tree.branches.first?.points.last)
        #expect(at2Last.extra.minField > 0.5 * expectedAHom,
                "Interior AT2 field (minField=\(at2Last.extra.minField), aHom=\(expectedAHom)) was erroneously snapped toward 0")
    }

    @Test("Milestone 3 Metal GPU 3-DOF parity across splits, polycrystals, Winkler laws & custom lifting")
    func testMetalGPU3DOFParityAllSplitsAndSubstrates() throws {
        #expect(MetalComputeSupport.isAvailable)
        guard MetalComputeSupport.isAvailable else { return }

        let mesh = QuadMesh2D(nx: 18, ny: 12, lx: 1.5, ly: 1.0, bcX: .dirichlet, bcY: .natural)
        let splits: [ElasticEnergySplit] = [.isotropic, .amor, .miehe, .cubic]
        let subLaws: [SubstratePlasticityKind] = [.linearElastic, .huberNonlinear, .elastoplastic]

        for (sIdx, split) in splits.enumerated() {
            for (wIdx, subLaw) in subLaws.enumerated() {
                let pfKind: PhaseFieldModelKind = ((sIdx + wIdx) % 2 == 0) ? .at1 : .at2
                let polyCfg: PolycrystalConfig2D? = (split == .cubic && wIdx == 0)
                    ? PolycrystalConfig2D(enabled: true, orientationMode: .random3D, grainCount: 6, gbToughnessRatio: 0.7, seed: 17)
                    : nil
                let mat = ElasticMaterial2D(
                    youngE: 1.2, poissonNu: 0.27, planeKind: (wIdx == 1 ? .planeStrain : .planeStress),
                    split: split, cubicTextureF: (split == .cubic ? 0.85 : 0.0), cubicAngleDeg: 18.0
                )
                let model = PhaseFieldFracture2DModel(
                    material: mat,
                    pfKind: pfKind,
                    gc: 0.35,
                    ell: 0.08,
                    kRes: 1e-6,
                    lam2: (wIdx == 0 && sIdx == 0) ? .infinity : 0.45,
                    substratePlasticity: subLaw,
                    substrateYieldStress: 0.04,
                    substrateHardeningH: 0.015,
                    irreversible: (pfKind == .at1),
                    loadingKind: .uniaxialStrain,
                    gcDisorderSigma: 0.15,
                    gcCorrelationLength: 0.2,
                    gcDisorderSeed: 99,
                    polycrystal: polyCfg,
                    mesh: mesh
                )

                var z = [Double](repeating: 0.0, count: model.nFreeDOFs)
                for i in 0..<z.count {
                    z[i] = 0.03 * sin(Double(i + 1) * 0.23) + 0.01 * cos(Double(i + 3) * 0.07)
                }
                for nd in 0..<mesh.nNodes {
                    z[mesh.alphaNodeToCoupled[nd]] = 0.12 + 0.72 * (0.5 + 0.5 * sin(Double(nd) * 0.19))
                }
                var subHist: SubstratePlasticHistory? = nil
                if model.usesPlasticSubstrateHistory {
                    let h0 = model.makeZeroSubstrateHistory()
                    subHist = model.commitSubstrateHistory(zFree: z, mu: 0.35, previous: h0)
                    for i in 0..<z.count { z[i] += 0.015 * cos(Double(i + 1) * 0.13) }
                    for nd in 0..<mesh.nNodes {
                        z[mesh.alphaNodeToCoupled[nd]] = min(0.96, z[mesh.alphaNodeToCoupled[nd]] + 0.05)
                    }
                }

                let cpu = model.evalEnergyAndGradient(
                    zFree: z, mu: 0.55, substrateHistory: subHist, computeDiagnostics: false, useGPU: false
                )
                let gpu = model.evalEnergyAndGradient(
                    zFree: z, mu: 0.55, substrateHistory: subHist, computeDiagnostics: false, useGPU: true, gpuMinElements: 1
                )
                #expect(cpu.valid && gpu.valid)
                let relE = abs(gpu.energy - cpu.energy) / max(1.0, abs(cpu.energy))
                let relF = abs(gpu.force - cpu.force) / max(1.0, abs(cpu.force))
                var gDiff = 0.0, gRef = 1.0
                for i in 0..<cpu.gradient.count {
                    gDiff = max(gDiff, abs(gpu.gradient[i] - cpu.gradient[i]))
                    gRef = max(gRef, abs(cpu.gradient[i]))
                }
                let relG = gDiff / gRef
                #expect(relE < 1e-11, "3-DOF \(split.rawValue) / \(subLaw.rawValue) relE=\(relE)")
                #expect(relF < 1e-11, "3-DOF \(split.rawValue) / \(subLaw.rawValue) relF=\(relF)")
                #expect(relG < 1e-11, "3-DOF \(split.rawValue) / \(subLaw.rawValue) relG=\(relG)")
            }
        }

        // Custom-geometry harmonic lifting + linear Winkler shift parity
        let sentCfg = MacroscopicGeometryConfig2D.preset(.sent, lx: 1.2, enabled: true)
        let built = MacroscopicQuadMesher2D.buildSingleLayer(config: sentCfg, nx: 20, ny: 14, lx: 1.2, ly: 0.8)
        let sentModel = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.3, ell: 0.07, kRes: 1e-6, lam2: 0.5,
            substratePlasticity: .linearElastic, irreversible: true, loadingKind: .uniaxialStrain, mesh: built.mesh
        )
        var zSent = [Double](repeating: 0.0, count: sentModel.nFreeDOFs)
        for i in 0..<zSent.count { zSent[i] = 0.02 * sin(Double(i + 2) * 0.17) }
        for nd in 0..<built.mesh.nNodes {
            zSent[built.mesh.alphaNodeToCoupled[nd]] = 0.08 + 0.5 * (0.5 + 0.5 * cos(Double(nd) * 0.29))
        }
        let sCpu = sentModel.evalEnergyAndGradient(zFree: zSent, mu: 0.45, computeDiagnostics: false, useGPU: false)
        let sGpu = sentModel.evalEnergyAndGradient(zFree: zSent, mu: 0.45, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
        #expect(sCpu.valid && sGpu.valid)
        #expect(abs(sGpu.energy - sCpu.energy) / max(1.0, abs(sCpu.energy)) < 1e-11)
        #expect(abs(sGpu.force - sCpu.force) / max(1.0, abs(sCpu.force)) < 1e-11)
        var maxG = 0.0, refG = 1.0
        for i in 0..<sCpu.gradient.count {
            maxG = max(maxG, abs(sGpu.gradient[i] - sCpu.gradient[i]))
            refG = max(refG, abs(sCpu.gradient[i]))
        }
        #expect(maxG / refG < 1e-11)
    }

    @Test("Milestone 3 Metal GPU 5-DOF Bilayer parity (J2 PlaneStress/PlaneStrain, slip, node-split & nS=0 guard)")
    func testMetalGPU5DOFBilayerParityAndJ2Plasticity() throws {
        #expect(MetalComputeSupport.isAvailable)
        guard MetalComputeSupport.isAvailable else { return }

        let planes: [PlaneElasticityKind] = [.planeStress, .planeStrain]
        let intLaws: [SubstratePlasticityKind] = [.linearElastic, .elastoplastic]

        for plane in planes {
            for (iIdx, intLaw) in intLaws.enumerated() {
                let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: plane, split: (iIdx == 0 ? .miehe : .amor))
                let subJ2 = J2SubstrateMaterial2D(
                    law: .elastoplasticJ2, youngE: 0.30, poissonNu: 0.35,
                    planeKind: plane, yieldStress: 0.04, hardeningH: 0.015, thicknessRatio: 4.0
                )
                let model = BilayerFracture2DModel(
                    material: mat,
                    pfKind: (iIdx == 0 ? .at1 : .at2),
                    gc: 0.2,
                    ell: 0.08,
                    kRes: 1e-6,
                    lam2: 0.4,
                    interfacePlasticity: intLaw,
                    interfaceYieldStress: 0.025,
                    interfaceHardeningH: 0.008,
                    substrate: subJ2,
                    irreversible: true,
                    loadingKind: .uniaxialStrain,
                    gcDisorderSigma: 0.14,
                    gcCorrelationLength: 0.2,
                    gcDisorderSeed: 73,
                    nx: 18,
                    ny: 10,
                    lx: 1.8,
                    ly: 1.0,
                    bcX: .dirichlet,
                    bcY: .periodic,
                    filmBCX: .natural,
                    filmBCY: .periodic
                )

                var z = model.homogeneousState(mu: 0.35)
                for i in 0..<z.count { z[i] += 0.03 * sin(Double(i + 1) * 0.19) }
                for nd in 0..<model.film.mesh.nNodes {
                    z[model.film.mesh.alphaNodeToCoupled[nd]] = 0.05 + 0.8 * (0.5 + 0.5 * cos(Double(nd) * 0.21))
                }

                // Commit step 1 plastic + interface history (verify active plasticity and CoW cache update)
                let h1 = model.commitHistory(
                    zFree: z, mu: 0.35,
                    subPlasticHistory: model.makeZeroSubstratePlasticHistory(),
                    intSlipHistory: model.makeZeroInterfaceSlipHistory()
                )
                #expect((h1.substrate.p.max() ?? 0.0) > 1e-3, "Expected active J2 yielding in \(plane.rawValue)")

                for i in 0..<z.count { z[i] += 0.02 * cos(Double(i + 2) * 0.11) }
                let gpu1 = model.evalEnergyAndGradient(
                    zFree: z, mu: 0.65, subPlasticHistory: h1.substrate, intSlipHistory: h1.interface,
                    computeDiagnostics: false, useGPU: true, gpuMinElements: 1
                )
                // Re-run with identical history (tests CoW buffer cache hit) and compare vs CPU
                let gpu2 = model.evalEnergyAndGradient(
                    zFree: z, mu: 0.65, subPlasticHistory: h1.substrate, intSlipHistory: h1.interface,
                    computeDiagnostics: false, useGPU: true, gpuMinElements: 1
                )
                let cpu = model.evalEnergyAndGradient(
                    zFree: z, mu: 0.65, subPlasticHistory: h1.substrate, intSlipHistory: h1.interface,
                    computeDiagnostics: false, useGPU: false
                )
                #expect(cpu.valid && gpu1.valid && gpu2.valid)
                #expect(gpu1.energy == gpu2.energy && gpu1.gradient == gpu2.gradient)

                let relE = abs(gpu2.energy - cpu.energy) / max(1.0, abs(cpu.energy))
                let relF = abs(gpu2.force - cpu.force) / max(1.0, abs(cpu.force))
                var gDiff = 0.0, gRef = 1.0
                for i in 0..<cpu.gradient.count {
                    gDiff = max(gDiff, abs(gpu2.gradient[i] - cpu.gradient[i]))
                    gRef = max(gRef, abs(cpu.gradient[i]))
                }
                #expect(relE < 1e-11, "5-DOF \(plane.rawValue) / \(intLaw.rawValue) relE=\(relE)")
                #expect(relF < 1e-11, "5-DOF \(plane.rawValue) / \(intLaw.rawValue) relF=\(relF)")
                #expect(gDiff / gRef < 1e-11, "5-DOF \(plane.rawValue) / \(intLaw.rawValue) relG=\(gDiff / gRef)")

                // Commit step 2 with new history (tests CoW buffer cache invalidation)
                let h2 = model.commitHistory(
                    zFree: z, mu: 0.65, subPlasticHistory: h1.substrate, intSlipHistory: h1.interface
                )
                let gpu3 = model.evalEnergyAndGradient(
                    zFree: z, mu: 0.72, subPlasticHistory: h2.substrate, intSlipHistory: h2.interface,
                    computeDiagnostics: false, useGPU: true, gpuMinElements: 1
                )
                let cpu3 = model.evalEnergyAndGradient(
                    zFree: z, mu: 0.72, subPlasticHistory: h2.substrate, intSlipHistory: h2.interface,
                    computeDiagnostics: false, useGPU: false
                )
                #expect(abs(gpu3.energy - cpu3.energy) / max(1.0, abs(cpu3.energy)) < 1e-11)
            }
        }

        // Film-only node-split pre-crack (matched elements, film.mesh.nNodes > subMesh.nNodes) + independent lifting/DeltaU0
        var splitCfg = MacroscopicGeometryConfig2D.preset(.rectangle, lx: 1.4, enabled: true)
        splitCfg.bilayerMode = .patternedFilmOnContinuousSubstrate
        splitCfg.cutouts = []
        splitCfg.preCracks = [GeometryPreCrack2D(enabled: true, mode: .nodeSplit, x1: 0.0, y1: 0.5, x2: 0.45, y2: 0.5)]
        let biSplit = MacroscopicQuadMesher2D.buildBilayer(config: splitCfg, nx: 20, ny: 12, lx: 1.4, ly: 0.9)
        #expect(biSplit.filmMesh.elements.count == biSplit.subMesh.elements.count)
        #expect(biSplit.filmMesh.nNodes > biSplit.subMesh.nNodes)
        let filmSplit = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.25, ell: 0.08, kRes: 1e-6, lam2: .infinity, mesh: biSplit.filmMesh
        )
        let mSplit = BilayerFracture2DModel(
            film: filmSplit, subMesh: biSplit.subMesh, filmToSubElement: biSplit.filmToSubElement,
            substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.25, poissonNu: 0.35, planeKind: .planeStress, yieldStress: 0.05, hardeningH: 0.01, thicknessRatio: 3.0),
            lam2: 0.45, interfacePlasticity: .elastoplastic, interfaceYieldStress: 0.04, interfaceHardeningH: 0.01
        )
        #expect(mSplit.isMatchedConformal)
        var zSplit = mSplit.homogeneousState(mu: 0.4)
        for i in 0..<zSplit.count { zSplit[i] += 0.025 * sin(Double(i + 1) * 0.27) }
        for nd in 0..<mSplit.film.mesh.nNodes {
            zSplit[mSplit.film.mesh.alphaNodeToCoupled[nd]] = 0.1 + 0.65 * (0.5 + 0.5 * sin(Double(nd) * 0.17))
        }
        let cSplit = mSplit.evalEnergyAndGradient(zFree: zSplit, mu: 0.5, computeDiagnostics: false, useGPU: false)
        let gSplit = mSplit.evalEnergyAndGradient(zFree: zSplit, mu: 0.5, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
        #expect(cSplit.valid && gSplit.valid)
        #expect(abs(gSplit.energy - cSplit.energy) / max(1.0, abs(cSplit.energy)) < 1e-11)
        #expect(abs(gSplit.force - cSplit.force) / max(1.0, abs(cSplit.force)) < 1e-11)
        var maxSG = 0.0, refSG = 1.0
        for i in 0..<cSplit.gradient.count {
            maxSG = max(maxSG, abs(gSplit.gradient[i] - cSplit.gradient[i]))
            refSG = max(refSG, abs(cSplit.gradient[i]))
        }
        #expect(maxSG / refSG < 1e-11)

        // M2 Audit Edge Case (#2, #10): Unmatched >= 512 elems with 100% Dirichlet substrate (nSubDOFs == 0) + empty commitHistory
        let fullPinSubCfg = MacroscopicGeometryConfig2D.preset(.patternedIsland, lx: 1.4, enabled: true)
        let biZeroS = MacroscopicQuadMesher2D.buildBilayer(config: fullPinSubCfg, nx: 32, ny: 18, lx: 1.4, ly: 1.0)
        #expect(biZeroS.subMesh.elements.count >= 512)
        var zeroSQuads: [(Int, Int, Int, Int)] = []
        zeroSQuads.reserveCapacity(biZeroS.subMesh.elements.count)
        let qIdxFlat = biZeroS.subMesh.quadIndices
        for ei in 0..<biZeroS.subMesh.elements.count {
            zeroSQuads.append((Int(qIdxFlat[ei * 4]), Int(qIdxFlat[ei * 4 + 1]), Int(qIdxFlat[ei * 4 + 2]), Int(qIdxFlat[ei * 4 + 3])))
        }
        let allFixedSub = [Bool](repeating: true, count: biZeroS.subMesh.nNodes)
        let subMeshZeroS = QuadMesh2D(
            nodeX: biZeroS.subMesh.nodeX,
            nodeY: biZeroS.subMesh.nodeY,
            quads: zeroSQuads,
            fixU1: allFixedSub,
            fixU2: allFixedSub
        )
        #expect(subMeshZeroS.nFreeU == 0)
        let fZeroS = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.3, ell: 0.08, kRes: 1e-6, lam2: .infinity, mesh: biZeroS.filmMesh
        )
        let mZeroS = BilayerFracture2DModel(
            film: fZeroS, subMesh: subMeshZeroS, filmToSubElement: biZeroS.filmToSubElement,
            substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.3, yieldStress: 0.05, thicknessRatio: 3.0),
            lam2: 0.4
        )
        #expect(mZeroS.nSubDOFs == 0 && !mZeroS.isMatchedConformal)
        let evZeroS = mZeroS.evalEnergyAndGradient(zFree: mZeroS.homogeneousState(mu: 0.3), mu: 0.3, computeDiagnostics: false)
        #expect(evZeroS.valid)
    }

    @Test("Milestone 3 Metal GPU L-BFGS trajectory parity & automatic CPU fallback guards")
    func testMetalGPULBFGSTrajectoryAndFallback() throws {
        #expect(MetalComputeSupport.isAvailable)
        guard MetalComputeSupport.isAvailable else { return }

        // 1. 3-DOF L-BFGS trajectory parity (GPU forced with gpuMinElements: 1 vs CPU)
        let m3 = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.30, ell: 0.08, kRes: 1e-6, lam2: 0.5,
            substratePlasticity: .elastoplastic, substrateYieldStress: 0.08, substrateHardeningH: 0.02,
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            gcDisorderSigma: 0.12, gcCorrelationLength: 0.25, gcDisorderSeed: 42,
            mesh: QuadMesh2D(nx: 18, ny: 12, lx: 1.5, ly: 1.0, bcX: .dirichlet, bcY: .periodic)
        )
        let optCPU3 = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.85, nLoadSteps: 8,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 12, maxLBFGSIters: 200, gradTol: 1e-5, alConstraintTol: 1e-5,
            noiseAmplitude: 0.0, useGPUAcceleration: false
        )
        var optGPU3 = optCPU3
        optGPU3.useGPUAcceleration = true
        optGPU3.gpuMinElements = 1

        let (t3CPU, s3CPU) = PhaseFieldLBFGSSolver.runQuasiStatic(model: m3, options: optCPU3)
        let (t3GPU, s3GPU) = PhaseFieldLBFGSSolver.runQuasiStatic(model: m3, options: optGPU3)
        #expect(!s3CPU.usedGPUAcceleration && s3GPU.usedGPUAcceleration)
        #expect(s3CPU.unconvergedSteps == 0 && s3GPU.unconvergedSteps == 0)
        let p3CPU = try #require(t3CPU.branches.first?.points.last)
        let p3GPU = try #require(t3GPU.branches.first?.points.last)
        #expect(abs(p3GPU.energy - p3CPU.energy) / max(1.0, abs(p3CPU.energy)) < 1e-6)
        #expect(abs(p3GPU.extra.maxDamage - p3CPU.extra.maxDamage) < 1e-6)
        #expect(abs(p3GPU.extra.crackLength - p3CPU.extra.crackLength) < 1e-5)

        // 2. 5-DOF Bilayer L-BFGS trajectory parity (GPU vs CPU)
        let m5 = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.25, ell: 0.08, kRes: 1e-6, lam2: 0.5,
            interfacePlasticity: .linearElastic,
            substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.25, poissonNu: 0.35, planeKind: .planeStress, yieldStress: 0.06, hardeningH: 0.01, thicknessRatio: 3.0),
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            nx: 16, ny: 10, lx: 1.6, ly: 1.0, bcX: .dirichlet, bcY: .periodic,
            filmBCX: .natural, filmBCY: .periodic
        )
        let (t5CPU, s5CPU) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(model: m5, options: optCPU3)
        let (t5GPU, s5GPU) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(model: m5, options: optGPU3)
        #expect(!s5CPU.usedGPUAcceleration && s5GPU.usedGPUAcceleration)
        #expect(s5CPU.unconvergedSteps == 0 && s5GPU.unconvergedSteps == 0)
        let p5CPU = try #require(t5CPU.branches.first?.points.last)
        let p5GPU = try #require(t5GPU.branches.first?.points.last)
        #expect(abs(p5GPU.energy - p5CPU.energy) / max(1.0, abs(p5CPU.energy)) < 1e-6)
        #expect(abs(p5GPU.extra.maxDamage - p5CPU.extra.maxDamage) < 1e-6)
        #expect(abs(p5GPU.extra.crackLength - p5CPU.extra.crackLength) < 1e-5)

        // 3. Fallback checks: small mesh with defaultMinElements & cubicNoTension
        #expect(!m3.gpuAccelerationStatus().supported)
        #expect(!m5.gpuAccelerationStatus().supported)
        var optSmallDefault = optCPU3
        optSmallDefault.useGPUAcceleration = true
        let (_, s5Small) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(model: m5, options: optSmallDefault)
        #expect(!s5Small.usedGPUAcceleration)

        let mCubicNT = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .cubicNoTension, cubicTextureF: 0.8),
            pfKind: .at2, gc: 0.4, ell: 0.08, kRes: 1e-6, lam2: .infinity,
            irreversible: false, loadingKind: .uniaxialStrain,
            mesh: QuadMesh2D(nx: 10, ny: 6, lx: 1.0, ly: 0.6, bcX: .periodic, bcY: .periodic)
        )
        #expect(!mCubicNT.gpuAccelerationStatus(minElements: 1).supported)
        let (_, sCubicNT) = PhaseFieldLBFGSSolver.runQuasiStatic(model: mCubicNT, options: optGPU3)
        #expect(!sCubicNT.usedGPUAcceleration)
    }

    @Test("Milestone 3 Metal GPU edge cases: Huber history ignore, >256 multi-group reduce, subnormals, Wolfe & trace fallback")
    func testMetalGPUEdgeCasesAndMultiGroupReduction() throws {
        #expect(MetalComputeSupport.isAvailable)
        guard MetalComputeSupport.isAvailable else { return }

        func assertParity(
            _ label: String,
            cpuValid: Bool, cpuEnergy: Double, cpuForce: Double, cpuGrad: [Double],
            gpuValid: Bool, gpuEnergy: Double, gpuForce: Double, gpuGrad: [Double],
            tol: Double = 1e-11
        ) {
            #expect(cpuValid && gpuValid, "\(label): invalid result")
            let relE = abs(gpuEnergy - cpuEnergy) / max(1.0, abs(cpuEnergy))
            let relF = abs(gpuForce - cpuForce) / max(1.0, abs(cpuForce))
            var gDiff = 0.0
            var gRef = 1.0
            for i in 0..<cpuGrad.count {
                gDiff = max(gDiff, abs(gpuGrad[i] - cpuGrad[i]))
                gRef = max(gRef, abs(cpuGrad[i]))
            }
            let relG = gDiff / gRef
            #expect(relE < tol, "\(label): relE=\(relE)")
            #expect(relF < tol, "\(label): relF=\(relF)")
            #expect(relG < tol, "\(label): relG=\(relG)")
        }

        // 1. CRITICAL #1 guard: passing non-zero SubstratePlasticHistory / interface history to .huberNonlinear must be ignored cleanly (no OOB, exact CPU parity)
        let mHuber3 = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.1, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.35, ell: 0.08, kRes: 1e-6, lam2: 0.45,
            substratePlasticity: .huberNonlinear, substrateYieldStress: 0.05, substrateHardeningH: 0.01,
            irreversible: true, loadingKind: .uniaxialStrain,
            mesh: QuadMesh2D(nx: 18, ny: 12, lx: 1.5, ly: 1.0, bcX: .dirichlet, bcY: .periodic)
        )
        #expect(!mHuber3.usesPlasticSubstrateHistory)
        var zHuber3 = [Double](repeating: 0.0, count: mHuber3.nFreeDOFs)
        for i in 0..<zHuber3.count { zHuber3[i] = 0.03 * sin(Double(i + 1) * 0.21) }
        for nd in 0..<mHuber3.mesh.nNodes {
            zHuber3[mHuber3.mesh.alphaNodeToCoupled[nd]] = 0.1 + 0.6 * (0.5 + 0.5 * cos(Double(nd) * 0.17))
        }
        var dirtySubHist3 = mHuber3.makeZeroSubstrateHistory()
        for i in 0..<dirtySubHist3.wp1.count {
            dirtySubHist3.wp1[i] = 0.07 * sin(Double(i + 1))
            dirtySubHist3.wp2[i] = -0.05 * cos(Double(i + 2))
            dirtySubHist3.p[i] = 0.14
        }
        let h3c = mHuber3.evalEnergyAndGradient(zFree: zHuber3, mu: 0.5, substrateHistory: dirtySubHist3, computeDiagnostics: false, useGPU: false)
        let h3g = mHuber3.evalEnergyAndGradient(zFree: zHuber3, mu: 0.5, substrateHistory: dirtySubHist3, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
        assertParity(
            "3-DOF Huber w/ non-nil non-zero history",
            cpuValid: h3c.valid, cpuEnergy: h3c.energy, cpuForce: h3c.force, cpuGrad: h3c.gradient,
            gpuValid: h3g.valid, gpuEnergy: h3g.energy, gpuForce: h3g.force, gpuGrad: h3g.gradient
        )

        let mHuber5 = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.25, ell: 0.08, kRes: 1e-6, lam2: 0.45,
            interfacePlasticity: .huberNonlinear, interfaceYieldStress: 0.04, interfaceHardeningH: 0.01,
            substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.25, poissonNu: 0.35, planeKind: .planeStress, yieldStress: 0.05, hardeningH: 0.015, thicknessRatio: 3.0),
            irreversible: true, loadingKind: .uniaxialStrain,
            nx: 18, ny: 10, lx: 1.5, ly: 0.9, bcX: .dirichlet, bcY: .periodic,
            filmBCX: .natural, filmBCY: .periodic
        )
        #expect(!mHuber5.usesPlasticSubstrateHistory)
        var zHuber5 = mHuber5.homogeneousState(mu: 0.45)
        for i in 0..<zHuber5.count { zHuber5[i] += 0.02 * cos(Double(i + 1) * 0.19) }
        var dirtyIntHist5 = mHuber5.makeZeroInterfaceSlipHistory()
        for i in 0..<dirtyIntHist5.wp1.count {
            dirtyIntHist5.wp1[i] = 0.08
            dirtyIntHist5.wp2[i] = -0.04
            dirtyIntHist5.p[i] = 0.19
        }
        let h5c = mHuber5.evalEnergyAndGradient(zFree: zHuber5, mu: 0.45, intSlipHistory: dirtyIntHist5, computeDiagnostics: false, useGPU: false)
        let h5g = mHuber5.evalEnergyAndGradient(zFree: zHuber5, mu: 0.45, intSlipHistory: dirtyIntHist5, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
        assertParity(
            "5-DOF Huber w/ non-nil non-zero interface history",
            cpuValid: h5c.valid, cpuEnergy: h5c.energy, cpuForce: h5c.force, cpuGrad: h5c.gradient,
            gpuValid: h5g.valid, gpuEnergy: h5g.energy, gpuForce: h5g.force, gpuGrad: h5g.gradient
        )

        // 2. Multi-threadgroup reduction (32x20 = 640 elements => nGroups > 1 for 256-thread reduction)
        let mMulti3 = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.3, ell: 0.07, kRes: 1e-6, lam2: 0.5,
            substratePlasticity: .elastoplastic, substrateYieldStress: 0.06, substrateHardeningH: 0.02,
            irreversible: true, loadingKind: .uniaxialStrain,
            mesh: QuadMesh2D(nx: 32, ny: 20, lx: 2.0, ly: 1.2, bcX: .dirichlet, bcY: .periodic)
        )
        #expect(mMulti3.mesh.elements.count == 640)
        var zMulti3 = [Double](repeating: 0.0, count: mMulti3.nFreeDOFs)
        for i in 0..<zMulti3.count { zMulti3[i] = 0.025 * sin(Double(i + 1) * 0.17) }
        for nd in 0..<mMulti3.mesh.nNodes {
            zMulti3[mMulti3.mesh.alphaNodeToCoupled[nd]] = 0.08 + 0.7 * (0.5 + 0.5 * sin(Double(nd) * 0.13))
        }
        let m3c = mMulti3.evalEnergyAndGradient(zFree: zMulti3, mu: 0.55, computeDiagnostics: false, useGPU: false)
        let m3g = mMulti3.evalEnergyAndGradient(zFree: zMulti3, mu: 0.55, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
        assertParity(
            "3-DOF multi-threadgroup 32x20 reduction",
            cpuValid: m3c.valid, cpuEnergy: m3c.energy, cpuForce: m3c.force, cpuGrad: m3c.gradient,
            gpuValid: m3g.valid, gpuEnergy: m3g.energy, gpuForce: m3g.force, gpuGrad: m3g.gradient
        )

        let mMulti5 = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.25, ell: 0.07, kRes: 1e-6, lam2: 0.45,
            interfacePlasticity: .elastoplastic, interfaceYieldStress: 0.03, interfaceHardeningH: 0.01,
            substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.25, poissonNu: 0.35, planeKind: .planeStress, yieldStress: 0.04, hardeningH: 0.015, thicknessRatio: 3.5),
            irreversible: true, loadingKind: .uniaxialStrain,
            nx: 32, ny: 20, lx: 2.0, ly: 1.2, bcX: .dirichlet, bcY: .periodic,
            filmBCX: .natural, filmBCY: .periodic
        )
        #expect(mMulti5.film.mesh.elements.count == 640)
        var zMulti5 = mMulti5.homogeneousState(mu: 0.5)
        for i in 0..<zMulti5.count { zMulti5[i] += 0.02 * sin(Double(i + 3) * 0.11) }
        for nd in 0..<mMulti5.film.mesh.nNodes {
            zMulti5[mMulti5.film.mesh.alphaNodeToCoupled[nd]] = 0.05 + 0.65 * (0.5 + 0.5 * cos(Double(nd) * 0.19))
        }
        let m5c = mMulti5.evalEnergyAndGradient(zFree: zMulti5, mu: 0.55, computeDiagnostics: false, useGPU: false)
        let m5g = mMulti5.evalEnergyAndGradient(zFree: zMulti5, mu: 0.55, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
        assertParity(
            "5-DOF multi-threadgroup 32x20 reduction",
            cpuValid: m5c.valid, cpuEnergy: m5c.energy, cpuForce: m5c.force, cpuGrad: m5c.gradient,
            gpuValid: m5g.valid, gpuEnergy: m5g.energy, gpuForce: m5g.force, gpuGrad: m5g.gradient
        )

        // 3. Subnormal ~1e-40 strain/slip perturbations (df_hypot & J2 sScale overflow guard)
        let zSub3 = [Double](repeating: 1e-40, count: mHuber3.nFreeDOFs)
        let s3c = mHuber3.evalEnergyAndGradient(zFree: zSub3, mu: 0.0, computeDiagnostics: false, useGPU: false)
        let s3g = mHuber3.evalEnergyAndGradient(zFree: zSub3, mu: 0.0, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
        assertParity(
            "3-DOF subnormal ~1e-40 Miehe + Huber",
            cpuValid: s3c.valid, cpuEnergy: s3c.energy, cpuForce: s3c.force, cpuGrad: s3c.gradient,
            gpuValid: s3g.valid, gpuEnergy: s3g.energy, gpuForce: s3g.force, gpuGrad: s3g.gradient
        )
        for planeSub in [PlaneElasticityKind.planeStrain, .planeStress] {
            let mSubJ2 = BilayerFracture2DModel(
                material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: planeSub, split: .miehe),
                pfKind: .at1, gc: 0.25, ell: 0.08, kRes: 1e-6, lam2: 0.5,
                interfacePlasticity: .huberNonlinear, interfaceYieldStress: 0.05,
                substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.25, poissonNu: 0.35, planeKind: planeSub, yieldStress: 0.05, hardeningH: 0.01, thicknessRatio: 3.0),
                irreversible: true, loadingKind: .uniaxialStrain,
                nx: 12, ny: 8, lx: 1.2, ly: 0.8, bcX: .dirichlet, bcY: .periodic,
                filmBCX: .natural, filmBCY: .periodic
            )
            let zSub5 = [Double](repeating: 1e-40, count: mSubJ2.nFreeDOFs)
            let j2c = mSubJ2.evalEnergyAndGradient(zFree: zSub5, mu: 0.0, computeDiagnostics: false, useGPU: false)
            let j2g = mSubJ2.evalEnergyAndGradient(zFree: zSub5, mu: 0.0, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
            assertParity(
                "5-DOF subnormal ~1e-40 J2 \(planeSub.rawValue)",
                cpuValid: j2c.valid, cpuEnergy: j2c.energy, cpuForce: j2c.force, cpuGrad: j2c.gradient,
                gpuValid: j2g.valid, gpuEnergy: j2g.energy, gpuForce: j2g.force, gpuGrad: j2g.gradient
            )
        }

        // 4. 5-DOF linearElastic continuum substrate + Huber interface + H=0 perfect J2 + cubic polycrystal + conformal nSubDOFs==0
        let polyCubic = PolycrystalConfig2D(enabled: true, orientationMode: .random3D, grainCount: 5, gbToughnessRatio: 0.75, seed: 31)
        let mLinSub5 = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.2, poissonNu: 0.26, planeKind: .planeStress, split: .cubic, cubicTextureF: 0.85, cubicAngleDeg: 22.0),
            pfKind: .at2, gc: 0.3, ell: 0.08, kRes: 1e-6, lam2: 0.4,
            interfacePlasticity: .huberNonlinear, interfaceYieldStress: 0.04, interfaceHardeningH: 0.0,
            substrate: J2SubstrateMaterial2D(law: .linearElastic, youngE: 0.3, poissonNu: 0.35, planeKind: .planeStress, yieldStress: 0.05, hardeningH: 0.0, thicknessRatio: 3.0),
            irreversible: true, loadingKind: .equibiaxial,
            polycrystal: polyCubic,
            nx: 16, ny: 10, lx: 1.5, ly: 1.0, bcX: .dirichlet, bcY: .periodic,
            filmBCX: .natural, filmBCY: .periodic
        )
        var zLinSub5 = mLinSub5.homogeneousState(mu: 0.4)
        for i in 0..<zLinSub5.count { zLinSub5[i] += 0.02 * sin(Double(i + 2) * 0.23) }
        let lc5c = mLinSub5.evalEnergyAndGradient(zFree: zLinSub5, mu: 0.45, computeDiagnostics: false, useGPU: false)
        let lc5g = mLinSub5.evalEnergyAndGradient(zFree: zLinSub5, mu: 0.45, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
        assertParity(
            "5-DOF linearElastic substrate + Huber + cubic polycrystal",
            cpuValid: lc5c.valid, cpuEnergy: lc5c.energy, cpuForce: lc5c.force, cpuGrad: lc5c.gradient,
            gpuValid: lc5g.valid, gpuEnergy: lc5g.energy, gpuForce: lc5g.force, gpuGrad: lc5g.gradient
        )

        // Perfect J2 plasticity (hardeningH == 0.0)
        let mPerfJ2 = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.25, ell: 0.08, kRes: 1e-6, lam2: 0.5,
            interfacePlasticity: .linearElastic,
            substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.3, poissonNu: 0.35, planeKind: .planeStress, yieldStress: 0.04, hardeningH: 0.0, thicknessRatio: 3.0),
            irreversible: true, loadingKind: .uniaxialStrain,
            nx: 14, ny: 10, lx: 1.4, ly: 1.0, bcX: .dirichlet, bcY: .periodic,
            filmBCX: .natural, filmBCY: .periodic
        )
        var zPerf = mPerfJ2.homogeneousState(mu: 0.55)
        for i in 0..<zPerf.count { zPerf[i] += 0.025 * cos(Double(i + 1) * 0.17) }
        let pfc = mPerfJ2.evalEnergyAndGradient(zFree: zPerf, mu: 0.6, computeDiagnostics: false, useGPU: false)
        let pfg = mPerfJ2.evalEnergyAndGradient(zFree: zPerf, mu: 0.6, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
        assertParity(
            "5-DOF J2 perfect plasticity H=0",
            cpuValid: pfc.valid, cpuEnergy: pfc.energy, cpuForce: pfc.force, cpuGrad: pfc.gradient,
            gpuValid: pfg.valid, gpuEnergy: pfg.energy, gpuForce: pfg.force, gpuGrad: pfg.gradient
        )

        // Matched conformal 5-DOF with 100% Dirichlet substrate (nSubDOFs == 0)
        let baseFilmMesh = QuadMesh2D(nx: 14, ny: 10, lx: 1.4, ly: 1.0, bcX: .natural, bcY: .periodic)
        let allFixedConf = [Bool](repeating: true, count: baseFilmMesh.nNodes)
        var confQuads: [(Int, Int, Int, Int)] = []
        confQuads.reserveCapacity(baseFilmMesh.elements.count)
        for ei in 0..<baseFilmMesh.elements.count {
            confQuads.append((
                Int(baseFilmMesh.quadIndices[ei * 4]),
                Int(baseFilmMesh.quadIndices[ei * 4 + 1]),
                Int(baseFilmMesh.quadIndices[ei * 4 + 2]),
                Int(baseFilmMesh.quadIndices[ei * 4 + 3])
            ))
        }
        let confSubMesh = QuadMesh2D(nodeX: baseFilmMesh.nodeX, nodeY: baseFilmMesh.nodeY, quads: confQuads, fixU1: allFixedConf, fixU2: allFixedConf)
        let confFilm = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.3, ell: 0.08, kRes: 1e-6, lam2: .infinity, mesh: baseFilmMesh
        )
        let confBilayer = BilayerFracture2DModel(
            film: confFilm, subMesh: confSubMesh, filmToSubElement: Array(0..<baseFilmMesh.elements.count),
            substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.3, poissonNu: 0.35, planeKind: .planeStress, yieldStress: 0.05, hardeningH: 0.01, thicknessRatio: 3.0),
            lam2: 0.45
        )
        #expect(confBilayer.isMatchedConformal && confBilayer.nSubDOFs == 0)
        var zConf = confBilayer.homogeneousState(mu: 0.4)
        for i in 0..<zConf.count { zConf[i] += 0.015 * sin(Double(i + 1) * 0.23) }
        let cfc = confBilayer.evalEnergyAndGradient(zFree: zConf, mu: 0.5, computeDiagnostics: false, useGPU: false)
        let cfg = confBilayer.evalEnergyAndGradient(zFree: zConf, mu: 0.5, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
        assertParity(
            "5-DOF matched conformal nSubDOFs==0",
            cpuValid: cfc.valid, cpuEnergy: cfc.energy, cpuForce: cfc.force, cpuGrad: cfc.gradient,
            gpuValid: cfg.valid, gpuEnergy: cfg.energy, gpuForce: cfg.force, gpuGrad: cfg.gradient
        )

        // 5. 3-DOF custom geometry with hasSubstrate: true (hasDeltaU0 == 1) + elastoplastic Winkler
        var sentCfgSub = MacroscopicGeometryConfig2D.preset(.sent, lx: 1.2, enabled: true)
        sentCfgSub.filmBCMode = .custom
        sentCfgSub.filmBCRules = sentCfgSub.bcRules
        for i in sentCfgSub.filmBCRules.indices where sentCfgSub.filmBCRules[i].kind != .fixed {
            sentCfgSub.filmBCRules[i].u1Value *= 0.4
            sentCfgSub.filmBCRules[i].u2Value += 0.15
        }
        let builtSub = MacroscopicQuadMesher2D.buildSingleLayer(config: sentCfgSub, nx: 18, ny: 12, lx: 1.2, ly: 0.8, hasSubstrate: true)
        #expect(builtSub.mesh.elemGPInterfaceDeltaU0?.count == 4 * builtSub.mesh.elements.count)
        let sentEPModel = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.3, ell: 0.07, kRes: 1e-6, lam2: 0.45,
            substratePlasticity: .elastoplastic, substrateYieldStress: 0.05, substrateHardeningH: 0.01,
            irreversible: true, loadingKind: .uniaxialStrain, mesh: builtSub.mesh
        )
        var zSentEP = [Double](repeating: 0.0, count: sentEPModel.nFreeDOFs)
        for i in 0..<zSentEP.count { zSentEP[i] = 0.02 * cos(Double(i + 1) * 0.19) }
        for nd in 0..<builtSub.mesh.nNodes {
            zSentEP[builtSub.mesh.alphaNodeToCoupled[nd]] = 0.06 + 0.5 * (0.5 + 0.5 * sin(Double(nd) * 0.23))
        }
        let sec = sentEPModel.evalEnergyAndGradient(zFree: zSentEP, mu: 0.45, computeDiagnostics: false, useGPU: false)
        let seg = sentEPModel.evalEnergyAndGradient(zFree: zSentEP, mu: 0.45, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
        assertParity(
            "3-DOF custom geometry hasSubstrate==true + elastoplastic Winkler",
            cpuValid: sec.valid, cpuEnergy: sec.energy, cpuForce: sec.force, cpuGrad: sec.gradient,
            gpuValid: seg.valid, gpuEnergy: seg.energy, gpuForce: seg.force, gpuGrad: seg.gradient
        )

        // 6. Wolfe (MTM) backend GPU parity + recordInnerHistory CPU fallback
        if PhaseFieldLBFGSBackend.isWolfeBackendAvailable {
            let mWolfe = PhaseFieldFracture2DModel(
                material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
                pfKind: .at1, gc: 0.30, ell: 0.08, kRes: 1e-6, lam2: 0.5,
                substratePlasticity: .linearElastic,
                irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
                mesh: QuadMesh2D(nx: 16, ny: 10, lx: 1.5, ly: 1.0, bcX: .dirichlet, bcY: .periodic)
            )
            let optWCPU = PhaseFieldLBFGSOptions(
                muMin: 0.0, muMax: 0.85, nLoadSteps: 5,
                backend: .wolfeMTM, preconditioner: .adaptiveBlockSPD,
                historyM: 12, maxLBFGSIters: 200, gradTol: 1e-5, alConstraintTol: 1e-5,
                noiseAmplitude: 0.0, useGPUAcceleration: false
            )
            var optWGPU = optWCPU
            optWGPU.useGPUAcceleration = true
            optWGPU.gpuMinElements = 1
            var optWRec = optWGPU
            optWRec.recordInnerHistory = true

            let (tWC, sWC) = PhaseFieldLBFGSSolver.runQuasiStatic(model: mWolfe, options: optWCPU)
            let (tWG, sWG) = PhaseFieldLBFGSSolver.runQuasiStatic(model: mWolfe, options: optWGPU)
            let (_, sWR) = PhaseFieldLBFGSSolver.runQuasiStatic(model: mWolfe, options: optWRec)
            #expect(!sWC.usedGPUAcceleration && sWG.usedGPUAcceleration && !sWR.usedGPUAcceleration)
            #expect(sWC.unconvergedSteps == 0 && sWG.unconvergedSteps == 0)
            let pWC = try #require(tWC.branches.first?.points.last)
            let pWG = try #require(tWG.branches.first?.points.last)
            #expect(abs(pWG.energy - pWC.energy) / max(1.0, abs(pWC.energy)) < 1e-6)
            #expect(abs(pWG.extra.maxDamage - pWC.extra.maxDamage) < 1e-6)
        }
    }

    @Test("Milestone 4A Adaptive Δμ load stepping: elastic growth, crack cutback without history leak & muMax hit")
    func testMilestone4AAdaptiveDeltaMu3DOFAnd5DOF() throws {
        // 1. 3-DOF AT1 + EP Winkler with center notch + disorder (coarse nLoadSteps=8 triggers adaptive cutback on crack advance)
        let m3 = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.25, ell: 0.08, kRes: 1e-6, lam2: 0.5,
            substratePlasticity: .elastoplastic, substrateYieldStress: 0.06, substrateHardeningH: 0.015,
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            gcDisorderSigma: 0.12, gcCorrelationLength: 0.25, gcDisorderSeed: 42,
            mesh: QuadMesh2D(nx: 18, ny: 12, lx: 1.5, ly: 1.0, bcX: .dirichlet, bcY: .periodic)
        )
        let opt3Adapt = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.85, nLoadSteps: 8,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 12, maxLBFGSIters: 220, gradTol: 1e-5, alConstraintTol: 1e-5,
            noiseAmplitude: 0.0, adaptiveLoadStepping: true, adaptiveMaxDeltaAlpha: 0.18
        )
        let opt3Fine = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.85, nLoadSteps: 32,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 12, maxLBFGSIters: 220, gradTol: 1e-5, alConstraintTol: 1e-5,
            noiseAmplitude: 0.0, adaptiveLoadStepping: false
        )
        let (t3A, s3A) = PhaseFieldLBFGSSolver.runQuasiStatic(model: m3, options: opt3Adapt)
        let (t3F, _) = PhaseFieldLBFGSSolver.runQuasiStatic(model: m3, options: opt3Fine)
        let br3A = try #require(t3A.branches.first)
        let last3A = try #require(br3A.points.last)
        let last3F = try #require(t3F.branches.first?.points.last)
        #expect(br3A.stopReason == "mu_bounds")
        #expect(abs(last3A.mu - 0.85) < 1e-12)
        #expect(s3A.unconvergedSteps == 0)
        #expect(last3A.extra.maxDamage > 0.90)
        #expect(s3A.rejectedLoadSteps >= 1, "Expected adaptive Δμ cutback on coarse crack jump")
        #expect(abs(last3A.energy - last3F.energy) / max(1.0, abs(last3F.energy)) < 0.025)
        for i in 1..<br3A.points.count {
            #expect(br3A.points[i].mu > br3A.points[i - 1].mu)
        }

        // 2. 5-DOF Bilayer (AT1 + J2 PlaneStress + EP Interface + recordInnerHistory rollback safety)
        let m5 = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.22, ell: 0.08, kRes: 1e-6, lam2: 0.5,
            interfacePlasticity: .elastoplastic, interfaceYieldStress: 0.04, interfaceHardeningH: 0.01,
            substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.25, poissonNu: 0.35, planeKind: .planeStress, yieldStress: 0.05, hardeningH: 0.01, thicknessRatio: 3.0),
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            gcDisorderSigma: 0.10, gcCorrelationLength: 0.25, gcDisorderSeed: 19,
            nx: 16, ny: 10, lx: 1.6, ly: 1.0, bcX: .dirichlet, bcY: .periodic,
            filmBCX: .natural, filmBCY: .periodic
        )
        let opt5Adapt = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.80, nLoadSteps: 6,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 12, maxLBFGSIters: 240, gradTol: 1e-5, alConstraintTol: 1e-5,
            noiseAmplitude: 0.0, recordInnerHistory: true, innerFrameStride: 4,
            adaptiveLoadStepping: true, adaptiveMaxDeltaAlpha: 0.18
        )
        let opt5Fine = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.80, nLoadSteps: 28,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 12, maxLBFGSIters: 240, gradTol: 1e-5, alConstraintTol: 1e-5,
            noiseAmplitude: 0.0, adaptiveLoadStepping: false
        )
        let (t5A, s5A) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(model: m5, options: opt5Adapt)
        let (t5F, _) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(model: m5, options: opt5Fine)
        let br5A = try #require(t5A.branches.first)
        let last5A = try #require(br5A.points.last)
        let last5F = try #require(t5F.branches.first?.points.last)
        #expect(br5A.stopReason == "mu_bounds")
        #expect(abs(last5A.mu - 0.80) < 1e-12)
        #expect(s5A.unconvergedSteps == 0)
        #expect(last5A.extra.maxDamage > 0.85)
        #expect(abs(last5A.energy - last5F.energy) / max(1.0, abs(last5F.energy)) < 0.03)
        // Verify accepted loadSteps strictly cover trace records (zero orphaned rejected-step records)
        let maxAcceptedStepIdx = br5A.points.count - 1
        for rec in s5A.innerRecords {
            #expect(rec.loadStep >= 0 && rec.loadStep <= maxAcceptedStepIdx)
            #expect(rec.mu >= -1e-12 && rec.mu <= 0.80 + 1e-12)
        }
    }

    // MARK: - Milestone 4C: Structured 9-Pt Galerkin GMG Parity, SPD Symmetry & Solver Convergence

    @Test("Milestone 4C GMG: exact 9-pt stencil fineMatVec parity (<1e-12), SPD symmetry B=B^T>0 (d=1,2,4) & PCG residual contraction")
    func testMilestone4CGMGStencilSymmetrySPDAndParity() throws {
        func dotVec(_ a: [Double], _ b: [Double]) -> Double {
            var s = 0.0
            for i in 0..<a.count { s += a[i] * b[i] }
            return s
        }
        func normVec(_ a: [Double]) -> Double { sqrt(max(0.0, dotVec(a, a))) }
        func relMatVecErr(_ a: [Double], _ b: [Double]) -> Double {
            var diff2 = 0.0, ref2 = 0.0
            for i in 0..<a.count {
                let d = a[i] - b[i]
                diff2 += d * d
                ref2 += b[i] * b[i]
            }
            return sqrt(diff2) / max(1e-30, sqrt(ref2))
        }
        func detVec(_ n: Int, seed: Double) -> [Double] {
            (0..<n).map { i in
                0.7 * sin(Double(i + 1) * (0.37 + seed)) + 0.3 * cos(Double(i + 2) * (0.83 - 0.5 * seed))
            }
        }
        func verifySymmetrySPDAndPCG(_ gmg: StructuredBlockGMG, _ csc: SparseSymmetricCSC, maxPCGIters: Int = 18) {
            let n = csc.n
            let v1 = detVec(n, seed: 0.1)
            let v2 = detVec(n, seed: 1.7)
            let v3 = detVec(n, seed: -0.9)

            // 1. Exact fineMatVec vs SparseSymmetricCSC.matVec parity
            let mvGMG = gmg.fineMatVec(v1)
            let mvCSC = csc.matVec(v1)
            let rErr = relMatVecErr(mvGMG, mvCSC)
            #expect(rErr < 1e-12)

            // 2. Exact V-cycle symmetry x^T B y == y^T B x and strict positivity x^T B x > 0
            let b1 = gmg.solve(v1)
            let b2 = gmg.solve(v2)
            let b3 = gmg.solve(v3)
            let sym12 = abs(dotVec(v1, b2) - dotVec(v2, b1)) / max(1e-30, normVec(v1) * normVec(b2))
            let sym23 = abs(dotVec(v2, b3) - dotVec(v3, b2)) / max(1e-30, normVec(v2) * normVec(b3))
            #expect(sym12 < 1e-11)
            #expect(sym23 < 1e-11)
            #expect(dotVec(v1, b1) > 0.0)
            #expect(dotVec(v2, b2) > 0.0)
            #expect(dotVec(v3, b3) > 0.0)

            // 3. Preconditioned CG convergence check confirms strong spectral conditioning
            let rhs = v1
            var x = [Double](repeating: 0.0, count: n)
            var r = rhs
            var z = gmg.solve(r)
            var p = z
            var rz = dotVec(r, z)
            let r0Norm = normVec(r)
            var rNorm = r0Norm
            for _ in 0..<maxPCGIters {
                if rNorm <= 1e-7 * r0Norm { break }
                let ap = gmg.fineMatVec(p)
                let pap = dotVec(p, ap)
                guard pap > 1e-30 else { break }
                let alpha = rz / pap
                for i in 0..<n {
                    x[i] += alpha * p[i]
                    r[i] -= alpha * ap[i]
                }
                rNorm = normVec(r)
                let zNext = gmg.solve(r)
                let rzNext = dotVec(r, zNext)
                let beta = rzNext / max(1e-30, rz)
                for i in 0..<n { p[i] = zNext[i] + beta * p[i] }
                z = zNext
                rz = rzNext
            }
            #expect(rNorm < 1e-4 * r0Norm)
        }

        // (a1) 3-DOF periodic AT1 (24x24, damaged + AL penalty diagonal + jitter)
        let mesh3Per = QuadMesh2D(nx: 24, ny: 24, lx: 2.0, ly: 2.0, bcX: .periodic, bcY: .periodic, meshJitter: 0.08)
        let m3Per = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.3, ell: 0.10, kRes: 1e-6, lam2: 1.5,
            substratePlasticity: .huberNonlinear, substrateYieldStress: 0.08,
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            mesh: mesh3Per
        )
        var z3Per = detVec(m3Per.nFreeDOFs, seed: 0.3).map { 0.02 * $0 }
        for nd in 0..<m3Per.mesh.nNodes {
            z3Per[m3Per.mesh.alphaNodeToCoupled[nd]] = 0.35 + 0.25 * sin(Double(nd) * 0.21)
        }
        let extra3Per = (0..<m3Per.mesh.nNodes).map { ($0 % 5 == 0) ? 12.5 : 0.0 }
        let (kU3Per, hA3Per) = m3Per.assembleBlockSPDPreconditioner(zFree: z3Per, mu: 0.65, undamaged: false, alphaDiagExtra: extra3Per)
        let gmgA3Per = try #require(StructuredBlockGMG.buildAlphaGMG(model: m3Per, zFilm: z3Per, mu: 0.65, undamaged: false, alphaDiagExtra: extra3Per))
        let gmgU3Per = try #require(StructuredBlockGMG.buildDisplacement3DOFGMG(model: m3Per, zFree: z3Per, mu: 0.65, undamaged: false))
        verifySymmetrySPDAndPCG(gmgA3Per, hA3Per)
        verifySymmetrySPDAndPCG(gmgU3Per, kU3Per)

        // (a2) 3-DOF odd-grid Dirichlet/Natural AT2 (27x21) + heterogeneous G_c(X)
        let mesh3Odd = QuadMesh2D(nx: 27, ny: 21, lx: 2.7, ly: 2.1, bcX: .dirichlet, bcY: .natural)
        let m3Odd = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.28, planeKind: .planeStrain, split: .amor),
            pfKind: .at2, gc: 0.45, ell: 0.12, kRes: 1e-6,
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .edgeNotch,
            gcDisorderSigma: 0.15, gcCorrelationLength: 0.25, gcDisorderSeed: 9,
            mesh: mesh3Odd
        )
        var z3Odd = detVec(m3Odd.nFreeDOFs, seed: -0.4).map { 0.015 * $0 }
        for nd in 0..<m3Odd.mesh.nNodes {
            z3Odd[m3Odd.mesh.alphaNodeToCoupled[nd]] = 0.28 + 0.18 * cos(Double(nd) * 0.17)
        }
        let (kU3Odd, hA3Odd) = m3Odd.assembleBlockSPDPreconditioner(zFree: z3Odd, mu: 0.72, undamaged: false)
        let gmgA3Odd = try #require(StructuredBlockGMG.buildAlphaGMG(model: m3Odd, zFilm: z3Odd, mu: 0.72, undamaged: false))
        let gmgU3Odd = try #require(StructuredBlockGMG.buildDisplacement3DOFGMG(model: m3Odd, zFree: z3Odd, mu: 0.72, undamaged: false))
        verifySymmetrySPDAndPCG(gmgA3Odd, hA3Odd)
        verifySymmetrySPDAndPCG(gmgU3Odd, kU3Odd)

        // (b) 5-DOF matched conformal bilayer K_mech (d = 4) with J2 PlaneStrain substrate + Huber interface
        let m5Match = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.35, ell: 0.12, kRes: 1e-6, lam2: 0.55,
            interfacePlasticity: .huberNonlinear, interfaceYieldStress: 0.08, interfaceHardeningH: 0.02,
            substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.35, poissonNu: 0.34, planeKind: .planeStrain, yieldStress: 0.06, hardeningH: 0.02, thicknessRatio: 3.0),
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            nx: 18, ny: 18, lx: 1.8, ly: 1.8, bcX: .periodic, bcY: .periodic
        )
        var z5 = detVec(m5Match.nFreeDOFs, seed: 0.5).map { 0.01 * $0 }
        for nd in 0..<m5Match.film.mesh.nNodes {
            z5[m5Match.film.mesh.alphaNodeToCoupled[nd]] = 0.25 + 0.2 * sin(Double(nd) * 0.29)
        }
        let (kMech5, hA5) = m5Match.assembleCoupled2BlockSPDPreconditioner(zFree: z5, mu: 0.55, undamaged: false)
        let gmgMech5 = try #require(StructuredBlockGMG.buildMechBilayerGMG(model: m5Match, zFree: z5, mu: 0.55, undamaged: false))
        let gmgA5 = try #require(StructuredBlockGMG.buildAlphaGMG(model: m5Match.film, zFilm: Array(z5[0..<m5Match.nFilmDOFs]), mu: 0.55, undamaged: false))
        verifySymmetrySPDAndPCG(gmgMech5, kMech5, maxPCGIters: 24)
        verifySymmetrySPDAndPCG(gmgA5, hA5)

        // (c) 6-DOF FvK+MITC4 buckling H_alpha with degradeBending == true (folded bending+shear energy parity)
        let f6Mesh = QuadMesh2D(nx: 24, ny: 18, lx: 2.4, ly: 1.8, bcX: .dirichlet, bcY: .natural)
        let f6 = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.4, ell: 0.12, kRes: 1e-6,
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            mesh: f6Mesh
        )
        let oopCfg = OutOfPlanePlateConfig2D(enabled: true, thicknessHf: 0.06, foundationKind: .bilateralWinkler, kPerp: 2.0, degradeBending: true)
        let m6 = BucklingFracture2DModel(base: .singleLayer(f6), outOfPlane: oopCfg)
        var z6 = detVec(m6.nFreeDOFs, seed: 0.9).map { 0.03 * $0 }
        for nd in 0..<f6.mesh.nNodes {
            z6[f6.mesh.alphaNodeToCoupled[nd]] = 0.2 + 0.15 * sin(Double(nd) * 0.31)
        }
        let extra6 = (0..<f6.mesh.nNodes).map { ($0 % 7 == 0) ? 8.0 : 0.0 }
        let hA6 = m6.assembleDamagePreconditionerOnly(zFree: z6, mu: -0.45, undamaged: false, alphaDiagExtra: extra6)
        let gmgA6 = try #require(StructuredBlockGMG.buildAlphaGMG(
            model: f6, zFilm: Array(z6[0..<m6.nFilmDOFs]), mu: -0.45, undamaged: false, alphaDiagExtra: extra6, buckling: m6, zFull: z6
        ))
        verifySymmetrySPDAndPCG(gmgA6, hA6)
    }

    @Test("Milestone 4C GMG L-BFGS: 3/5/6-DOF trajectory parity, Wolfe->Native routing & small/unstructured auto-fallback")
    func testMilestone4CGMGLBFGSConvergenceAndFallback() throws {
        // 1. 3-DOF periodic AT1 with Wolfe request -> routes to Native + GMG cleanly and matches Adaptive SPD
        let m3Mesh = QuadMesh2D(nx: 20, ny: 20, lx: 2.0, ly: 2.0, bcX: .periodic, bcY: .periodic)
        let m3 = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.30, ell: 0.10, kRes: 1e-6, lam2: 1.8,
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            mesh: m3Mesh
        )
        let opt3Ref = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 1.0, nLoadSteps: 10, backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 12, maxLBFGSIters: 250, gradTol: 1e-5, alConstraintTol: 1e-5, noiseAmplitude: 0.0
        )
        let opt3GMG = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 1.0, nLoadSteps: 10, backend: .wolfeMTM, preconditioner: .geometricMultigrid,
            historyM: 12, maxLBFGSIters: 250, gradTol: 1e-5, alConstraintTol: 1e-5, noiseAmplitude: 0.0, gmgMinNodes: 1
        )
        let (t3Ref, _) = PhaseFieldLBFGSSolver.runQuasiStatic(model: m3, options: opt3Ref)
        let (t3GMG, s3GMG) = PhaseFieldLBFGSSolver.runQuasiStatic(model: m3, options: opt3GMG)
        #expect(s3GMG.usedGeometricMultigrid == true)
        #expect(s3GMG.unconvergedSteps == 0)
        let last3R = try #require(t3Ref.branches.first?.points.last)
        let last3G = try #require(t3GMG.branches.first?.points.last)
        let eRel3 = abs(last3G.energy - last3R.energy) / max(1.0, abs(last3R.energy))
        let aDiff3 = abs(last3G.extra.maxDamage - last3R.extra.maxDamage)
        #expect(eRel3 < 5e-3)
        #expect(aDiff3 < 5e-3)

        // 2. 5-DOF matched conformal bilayer GMG run
        let m5 = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.28, ell: 0.12, kRes: 1e-6, lam2: 0.6,
            interfacePlasticity: .elastoplastic, interfaceYieldStress: 0.05, interfaceHardeningH: 0.01,
            substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.3, poissonNu: 0.35, planeKind: .planeStress, yieldStress: 0.06, hardeningH: 0.02, thicknessRatio: 3.0),
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            nx: 18, ny: 14, lx: 1.8, ly: 1.4, bcX: .dirichlet, bcY: .periodic
        )
        let opt5Ref = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.90, nLoadSteps: 14, backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 12, maxLBFGSIters: 280, gradTol: 1e-6, alConstraintTol: 1e-6, noiseAmplitude: 0.0
        )
        var opt5GMG = opt5Ref
        opt5GMG.preconditioner = .geometricMultigrid
        opt5GMG.gmgMinNodes = 1
        let (t5Ref, _) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(model: m5, options: opt5Ref)
        let (t5GMG, s5GMG) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(model: m5, options: opt5GMG)
        #expect(s5GMG.usedGeometricMultigrid == true)
        #expect(s5GMG.unconvergedSteps == 0)
        let last5R = try #require(t5Ref.branches.first?.points.last)
        let last5G = try #require(t5GMG.branches.first?.points.last)
        let eRel5 = abs(last5G.energy - last5R.energy) / max(1.0, abs(last5R.energy))
        let aDiff5 = abs(last5G.extra.maxDamage - last5R.extra.maxDamage)
        #expect(eRel5 < 2e-2)
        #expect(aDiff5 < 5e-3)

        // 3. 6-DOF FvK+MITC4 hybrid (GMG + Cholesky) buckling run
        let f6Mesh = QuadMesh2D(nx: 18, ny: 14, lx: 1.8, ly: 1.4, bcX: .dirichlet, bcY: .natural)
        let f6 = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at1, gc: 0.35, ell: 0.14, kRes: 1e-6,
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            mesh: f6Mesh
        )
        let m6 = BucklingFracture2DModel(
            base: .singleLayer(f6),
            outOfPlane: OutOfPlanePlateConfig2D(enabled: true, thicknessHf: 0.06, foundationKind: .bilateralWinkler, kPerp: 2.5, degradeBending: true)
        )
        let opt6GMG = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.65, nLoadSteps: 6, backend: .nativeSwift, preconditioner: .geometricMultigrid,
            historyM: 12, maxLBFGSIters: 280, gradTol: 1e-5, alConstraintTol: 1e-5, noiseAmplitude: 0.0, gmgMinNodes: 1
        )
        var opt6Ref = opt6GMG
        opt6Ref.preconditioner = .adaptiveBlockSPD
        let (t6Ref, _) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: m6, options: opt6Ref)
        let (t6GMG, s6GMG) = PhaseFieldLBFGSSolver.runBucklingQuasiStatic(model: m6, options: opt6GMG)
        #expect(s6GMG.usedGeometricMultigrid == true)
        #expect(s6GMG.unconvergedSteps == 0)
        let last6R = try #require(t6Ref.branches.first?.points.last)
        let last6G = try #require(t6GMG.branches.first?.points.last)
        let eRel6 = abs(last6G.energy - last6R.energy) / max(1.0, abs(last6R.energy))
        #expect(eRel6 < 5e-3)

        // 4a. Automatic fallback when below default threshold (gmgMinNodes == nil)
        let smallMesh = QuadMesh2D(nx: 10, ny: 8, lx: 1.0, ly: 0.8, bcX: .dirichlet, bcY: .natural)
        let mSmall = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at2, gc: 0.5, ell: 0.14, kRes: 1e-6,
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            mesh: smallMesh
        )
        let optDefaultThresh = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.5, nLoadSteps: 4, backend: .nativeSwift, preconditioner: .geometricMultigrid,
            historyM: 10, maxLBFGSIters: 160, gradTol: 1e-5, alConstraintTol: 1e-5, noiseAmplitude: 0.0, gmgMinNodes: nil
        )
        let (_, sSmall) = PhaseFieldLBFGSSolver.runQuasiStatic(model: mSmall, options: optDefaultThresh)
        #expect(sSmall.usedGeometricMultigrid == false)
        #expect(sSmall.unconvergedSteps == 0)

        // 4b. Automatic fallback on unstructured carved geometry (isStructured == false)
        let holeCfg = MacroscopicGeometryConfig2D.preset(.plateWithHole, lx: 1.4, enabled: true)
        let holeBuilt = MacroscopicQuadMesher2D.buildSingleLayer(config: holeCfg, nx: 12, ny: 10, lx: 1.4, ly: 1.0)
        let mHole = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe),
            pfKind: .at2, gc: 0.45, ell: 0.14, kRes: 1e-6, mesh: holeBuilt.mesh
        )
        let optHole = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.4, nLoadSteps: 4, backend: .nativeSwift, preconditioner: .geometricMultigrid,
            historyM: 10, maxLBFGSIters: 160, gradTol: 1e-5, alConstraintTol: 1e-5, noiseAmplitude: 0.0, gmgMinNodes: 1
        )
        let (_, sHole) = PhaseFieldLBFGSSolver.runQuasiStatic(model: mHole, options: optHole)
        #expect(sHole.usedGeometricMultigrid == false)
        #expect(sHole.unconvergedSteps == 0)
    }

    @Test("León Baldelli & Maurini (2021) Fig. 6 Short Bar: Algorithm 2 incremental instability at t_b < t_s & Algorithm 3 jump")
    func testLBMShortBarIncrementalBifurcation() throws {
        let ell = 0.59
        let gc = (8.0 / 3.0) * ell // w1 = 1
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.0, planeKind: .planeStress, split: .isotropic)
        let mesh = QuadMesh2D(nx: 20, ny: 2, lx: 1.0, ly: 0.1, bcX: .dirichlet, bcY: .natural)
        let model = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: gc, ell: ell, kRes: 1e-6,
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .none, mesh: mesh
        )
        let tb = Double.pi * sqrt(2.0 / 3.0) * ell // ~ 1.513
        let ts = (4.0 / 3.0) * tb                  // ~ 2.018
        let muWhite = 0.5 * (tb + ts)              // inside incrementally-unstable, state-stable window

        let zHom = model.homogeneousState(mu: muWhite)
        let aLower0 = [Double](repeating: 0.0, count: mesh.nNodes)
        let conicWhite = model.evalDiscreteConicStability(zFree: zHom, mu: muWhite, alphaLower: aLower0)
        #expect(conicWhite.isUnilaterallyStable == true)

        let incWhite = model.evalIncrementalStability(zFree: zHom, mu: muWhite, alphaLower: aLower0, computeSpectrumWhenStable: true)
        #expect(incWhite.isIncrementallyStable == false)
        #expect(incWhite.nNeg >= 1)
        #expect((incWhite.eigenvalues.first ?? 0.0) < 0.0)

        let stepOpt = try #require(PhaseFieldStabilityAnalyzer.findOptimalEigenmodeStep(
            zStar: zHom,
            modeCoupled: incWhite.modeCoupled,
            modeDeltaAlpha: incWhite.modeDeltaAlpha,
            alphaLower: aLower0,
            alphaNodeToCoupled: mesh.alphaNodeToCoupled,
            energyStar: model.homogeneousEnergy(mu: muWhite),
            evalEnergy: { zCand in
                let st = model.evalState(wFree: zCand, mu: muWhite, needJac: false)
                return st.valid ? st.energy : .infinity
            }
        ))
        #expect(abs(stepOpt.hOpt) > 1e-4)
        #expect(stepOpt.energyPerturbed < model.homogeneousEnergy(mu: muWhite))

        // PDAS & L-BFGS (Algorithm 3 ON, zero noise) both escape before t_s to a localized incrementally-stable crack
        var pdasOpts = ExplorerOptions()
        pdasOpts.continuation.muMin = 0.8
        pdasOpts.continuation.muMax = 2.4
        pdasOpts.continuation.maxSteps = 20
        pdasOpts.irreversibleLoadSteps = 16
        let pdasTree = PhaseFieldSolvers.runIrreversibleEvolution(model: model, options: pdasOpts)
        let pdasPts = try #require(pdasTree.branches.first?.points)
        let pdasLast = try #require(pdasPts.last)
        #expect(pdasLast.extra.maxDamage > 0.85)
        #expect((pdasLast.extra.maxField - pdasLast.extra.minField) > 0.40)
        #expect(pdasLast.nNeg == 0)
        #expect(pdasLast.energy < model.homogeneousEnergy(mu: pdasLast.mu) - 1e-3)
        #expect(pdasPts.first?.escapeEigenmode == nil)
        let pdasEscPt = try #require(pdasPts.first(where: { $0.escapeEigenmode != nil }))
        #expect(pdasEscPt.escapeEigenmode?.count == model.mesh.nNodes)
        #expect((pdasEscPt.escapeLambda1 ?? 0.0) < 0.0)
        #expect((pdasEscPt.escapeNNeg ?? 0) >= 1)

        let lbfgsOpts = PhaseFieldLBFGSOptions(
            muMin: 0.8, muMax: 2.4, nLoadSteps: 16,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 12, maxLBFGSIters: 300, gradTol: 1e-5, alConstraintTol: 1e-5,
            noiseAmplitude: 0.0, computeStability: true, enableAlgorithm3Escape: true
        )
        let (lbfgsTree, _) = PhaseFieldLBFGSSolver.runQuasiStatic(model: model, options: lbfgsOpts)
        let lbfgsPts = try #require(lbfgsTree.branches.first?.points)
        let lbfgsLast = try #require(lbfgsPts.last)
        #expect(lbfgsLast.extra.maxDamage > 0.85)
        #expect((lbfgsLast.extra.maxField - lbfgsLast.extra.minField) > 0.40)
        #expect(lbfgsLast.nNeg == 0)
        #expect(lbfgsLast.energy < model.homogeneousEnergy(mu: lbfgsLast.mu) - 1e-3)
        #expect(lbfgsPts.first?.escapeEigenmode == nil)
        let lbfgsEscPt = try #require(lbfgsPts.first(where: { $0.escapeEigenmode != nil }))
        #expect(lbfgsEscPt.escapeEigenmode?.count == model.mesh.nNodes)
        #expect((lbfgsEscPt.escapeLambda1 ?? 0.0) < 0.0)
        #expect((lbfgsEscPt.escapeNNeg ?? 0) >= 1)
    }

    @Test("León Baldelli & Maurini (2021) Fig. 12 Circular Disk Thin Film (>7500 DOFs): Algorithm 2 eigenmode & Algorithm 3 multifissuration")
    func testLBMCircularDiskThinFilmMultifissuration() throws {
        // R = 1.0 disk via Brazilian Disk (rNorm = 0.48, L = 2/0.96 = 2.083333) + Free (Shear-Lag) edges + Winkler foundation
        let boxL = 2.0 / (2.0 * 0.48) // diameter = 2.0 -> R = 1.0
        var diskCfg = MacroscopicGeometryConfig2D.preset(.brazilianDisk, lx: boxL, ly: boxL, enabled: true)
        diskCfg.filmBCMode = .freeEdges
        diskCfg.snapBoundaryToSDF = true
        let built = MacroscopicQuadMesher2D.buildSingleLayer(
            config: diskCfg, nx: 64, ny: 64, lx: boxL, ly: boxL,
            pinRigidModesIfUnconstrained: false, hasSubstrate: true
        )
        let ell = 0.075
        let gc = (8.0 / 3.0) * ell // w1 = 1
        let lam2 = 0.25            // elastic foundation length ell_e = 0.25 < R = 1
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.3, planeKind: .planeStress, split: .isotropic)
        let model = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: gc, ell: ell, kRes: 1e-6, lam2: lam2,
            irreversible: true, loadingKind: .equibiaxial, notchKind: .none, mesh: built.mesh
        )
        #expect(model.nFreeDOFs > 8000)

        // 1. Below t_c = sqrt((1-nu)/2) ~ 0.5916: purely elastic and incrementally stable (nNeg == 0)
        //    Wait: past t_c without Algorithm 3 or noise, L-BFGS stays on an unstable axisymmetric branch with nNeg >= 2.
        let optsOff = PhaseFieldLBFGSOptions(
            muMin: 0.45, muMax: 0.72, nLoadSteps: 3,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 12, maxLBFGSIters: 250, gradTol: 1e-5, alConstraintTol: 1e-5,
            noiseAmplitude: 0.0, computeStability: false, enableAlgorithm3Escape: false
        )
        let (treeOff, _) = PhaseFieldLBFGSSolver.runQuasiStatic(model: model, options: optsOff)
        let ptsOff = try #require(treeOff.branches.first?.points)
        #expect(ptsOff.count >= 2)
        let ptElastic = ptsOff[0]
        #expect(ptElastic.extra.maxDamage < 1e-5)
        let incElastic = model.evalIncrementalStability(
            zFree: ptElastic.w, mu: ptElastic.mu,
            alphaLower: [Double](repeating: 0.0, count: model.mesh.nNodes),
            computeSpectrumWhenStable: false
        )
        #expect(incElastic.isIncrementallyStable == true)
        #expect(incElastic.nNeg == 0)

        let ptUnstable = try #require(ptsOff.last)
        let lbPre = Array(repeating: 0.0, count: model.mesh.nNodes)
        let incUnstable = model.evalIncrementalStability(
            zFree: ptUnstable.w, mu: ptUnstable.mu, alphaLower: lbPre,
            kEigenpairs: 6, computeSpectrumWhenStable: true
        )
        #expect(incUnstable.isIncrementallyStable == false)
        #expect(incUnstable.nNeg >= 2)
        #expect((incUnstable.modeDeltaAlpha.min() ?? 0.0) < -0.1)
        #expect((incUnstable.modeDeltaAlpha.max() ?? 0.0) > 0.1)

        // 2. Algorithm 3 escape enabled on exact same schedule (zero noise): jumps off the unstable saddle at 0.72
        //    to a localized crack network with strictly lower energy and positive post-bifurcation stability.
        var optsOn = optsOff
        optsOn.computeStability = true
        optsOn.enableAlgorithm3Escape = true
        let (treeOn, _) = PhaseFieldLBFGSSolver.runQuasiStatic(model: model, options: optsOn)
        let ptsOn = try #require(treeOn.branches.first?.points)
        let ptEscaped = try #require(ptsOn.last)
        print("[LBM Disk >7500 DOFs] nFree=\(model.nFreeDOFs) mu=\(ptEscaped.mu) nNegOff=\(incUnstable.nNeg) E_off=\(ptUnstable.energy) aMaxOff=\(ptUnstable.extra.maxDamage) | nNegOn=\(ptEscaped.nNeg) E_on=\(ptEscaped.energy) aMaxOn=\(ptEscaped.extra.maxDamage)")
        #expect(ptEscaped.extra.maxDamage > 0.85)
        #expect((ptEscaped.extra.maxField - ptEscaped.extra.minField) > 0.65)
        #expect(ptEscaped.energy < ptUnstable.energy - 1e-3)
        #expect(ptEscaped.nNeg == 0)
        #expect(ptsOn[0].escapeEigenmode == nil)
        let escCaptured = try #require(ptEscaped.escapeEigenmode)
        #expect(escCaptured.count == model.mesh.nNodes)
        #expect((escCaptured.min() ?? 0.0) < -0.1)
        #expect((escCaptured.max() ?? 0.0) > 0.1)
        #expect((ptEscaped.escapeLambda1 ?? 0.0) < 0.0)
        #expect((ptEscaped.escapeNNeg ?? 0) >= 2)

        // Stable post-bifurcation check still surfaces softest incipient eigenmode beta^(1) for Check Eigenmode inspection
        let prevIdx = max(0, ptsOn.count - 2)
        var lbEscaped = Array(repeating: 0.0, count: model.mesh.nNodes)
        for nd in 0..<model.mesh.nNodes {
            lbEscaped[nd] = ptsOn[prevIdx].w[model.mesh.alphaNodeToCoupled[nd]]
        }
        let incEscapedStable = model.evalIncrementalStability(
            zFree: ptEscaped.w, mu: ptEscaped.mu, alphaLower: lbEscaped,
            kEigenpairs: 6, computeSpectrumWhenStable: true
        )
        #expect(incEscapedStable.isIncrementallyStable == true)
        #expect(incEscapedStable.nNeg == 0)
        if incEscapedStable.freeAlphaNodes > 0 {
            let maxAbsDa = incEscapedStable.modeDeltaAlpha.map(abs).max() ?? 0.0
            #expect(maxAbsDa > 0.99)
        }
    }

    @Test("PhaseFieldLBFGSOptions maxStepIters clamping and explicit per-step iteration cap")
    func testLBFGSMaxStepItersCapAndExtension() throws {
        // Default nil preserves legacy cap semantics; explicit values clamp cleanly to [60, 200_000]
        let defaultOpts = PhaseFieldLBFGSOptions()
        #expect(defaultOpts.maxStepIters == nil)
        let lowOpts = PhaseFieldLBFGSOptions(maxStepIters: 5)
        #expect(lowOpts.maxStepIters == 60)
        let highOpts = PhaseFieldLBFGSOptions(maxStepIters: 999_999)
        #expect(highOpts.maxStepIters == 200_000)

        // Small notched AT1 problem with tight gradTol so solver uses its full step budget
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let mesh = QuadMesh2D(nx: 16, ny: 16, lx: 1.0, ly: 1.0, bcX: .dirichlet, bcY: .dirichlet, pinRigidModes: false)
        let model = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.5, ell: 0.08, kRes: 1e-6, lam2: 0.5,
            irreversible: true, loadingKind: .equibiaxial, notchKind: .centerNotch,
            mesh: mesh
        )

        // 1. Tight explicit cap strictly bounds total iterations on every solved load step
        //    (runQuasiStatic enforces nBaseSteps >= 4, so 5 solved states: 0...4, totalLoadSteps == 4)
        let cappedOpts = PhaseFieldLBFGSOptions(
            muMin: 1.2, muMax: 1.2, nLoadSteps: 4,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 10, maxLBFGSIters: 60, maxStepIters: 60, gradTol: 1e-13,
            alMaxOuter: 1, alConstraintTol: 1e-13,
            noiseAmplitude: 0.01, noiseSeed: 42,
            computeStability: false
        )
        let (cappedTree, cappedStats) = PhaseFieldLBFGSSolver.runQuasiStatic(model: model, options: cappedOpts)
        let cappedSolvedStates = try #require(cappedTree.branches.first?.points.count)
        #expect(cappedSolvedStates == 5)
        #expect(cappedStats.totalLBFGSIters > 0)
        #expect(cappedStats.totalLBFGSIters <= 60 * cappedSolvedStates)

        // 2. Raising maxStepIters allows multi-pass continuation within the same step
        let extendedOpts = PhaseFieldLBFGSOptions(
            muMin: 1.2, muMax: 1.2, nLoadSteps: 4,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 10, maxLBFGSIters: 60, maxStepIters: 180, gradTol: 1e-13,
            alMaxOuter: 4, alConstraintTol: 1e-13,
            noiseAmplitude: 0.01, noiseSeed: 42,
            computeStability: false
        )
        let (extendedTree, extendedStats) = PhaseFieldLBFGSSolver.runQuasiStatic(model: model, options: extendedOpts)
        let extendedSolvedStates = try #require(extendedTree.branches.first?.points.count)
        #expect(extendedSolvedStates == cappedSolvedStates)
        #expect(extendedStats.totalLBFGSIters > 60 * extendedSolvedStates)
        #expect(extendedStats.totalLBFGSIters <= 180 * extendedSolvedStates)
    }

    @Test("Block-LDU Coupled Preconditioner: exact K_uα parity, adjointness, decoupling & AT1 convergence")
    func testCoupledLDUPreconditionerAlgebraAndConvergence() throws {
        // Helper for deterministic pseudo-random vectors
        func pseudoRandVec(count: Int, seed: UInt64) -> [Double] {
            var s = seed
            return (0..<count).map { _ in
                s = s &* 6364136223846793005 &+ 1442695040888963407
                return Double(Int64(bitPattern: s >> 12)) / Double(1 << 51) - 1.0
            }
        }
        func vecDot(_ a: [Double], _ b: [Double]) -> Double {
            var acc = 0.0
            for i in 0..<a.count { acc += a[i] * b[i] }
            return acc
        }
        func vecNorm(_ a: [Double]) -> Double { sqrt(max(0.0, vecDot(a, a))) }

        // 1. Exact K_uα parity (< 1e-12) against evalState monolithic Hessian on:
        //    (a) Q1 periodic T^2 (tension & compression mu < 0 & mu == 0)
        //    (b) P1 Tri Dirichlet (3-GP Dunavant)
        let matIso = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let meshPer = QuadMesh2D(nx: 5, ny: 5, lx: 1.2, ly: 1.0, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let modelPer = PhaseFieldFracture2DModel(
            material: matIso, pfKind: .at1, gc: 0.4, ell: 0.14, kRes: 1e-5, lam2: 0.6,
            irreversible: true, loadingKind: .equibiaxial, mesh: meshPer
        )
        let zPerRaw = pseudoRandVec(count: modelPer.mesh.nFree, seed: 101)
        var zPer = zPerRaw
        for iu in 0..<modelPer.mesh.nFreeU { zPer[modelPer.mesh.uSubToCoupled[iu]] *= 0.02 }
        for nd in 0..<modelPer.mesh.nNodes {
            zPer[modelPer.mesh.alphaNodeToCoupled[nd]] = 0.15 + 0.55 * (0.5 + 0.5 * zPerRaw[modelPer.mesh.alphaNodeToCoupled[nd]])
        }
        let patPer = modelPer.buildCouplingKuaPattern()

        func checkKuaParity(model: PhaseFieldFracture2DModel, pat: SparseRectangularPattern, zState: [Double], mu: Double) throws {
            let kua = model.assembleCouplingBlockKua(pattern: pat, zFree: zState, mu: mu)
            let st = model.evalState(wFree: zState, mu: mu, needJac: true)
            guard case .sparse(let kFull) = st.stiffness else {
                Issue.record("Expected sparse stiffness")
                return
            }
            let xA = pseudoRandVec(count: model.mesh.nNodes, seed: 303)
            var fullX = [Double](repeating: 0.0, count: model.mesh.nFree)
            for nd in 0..<model.mesh.nNodes { fullX[model.mesh.alphaNodeToCoupled[nd]] = xA[nd] }
            let hFullX = kFull.matVec(fullX)
            let kuaX = kua.matVec(xA)
            var maxErr = 0.0
            var maxRef = 0.0
            for iu in 0..<model.mesh.nFreeU {
                let ref = hFullX[model.mesh.uSubToCoupled[iu]]
                maxErr = max(maxErr, abs(kuaX[iu] - ref))
                maxRef = max(maxRef, abs(ref))
            }
            #expect(maxErr <= 1e-12 * max(1.0, maxRef))
        }

        // Tension (mu > 0)
        try checkKuaParity(model: modelPer, pat: patPer, zState: zPer, mu: 0.85)
        // Compression (mu < 0, Amor split so compression produces partial tension/shear!)
        let matAmor = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .amor)
        let modelPerComp = PhaseFieldFracture2DModel(
            material: matAmor, pfKind: .at1, gc: 0.4, ell: 0.14, kRes: 1e-5, lam2: 0.6,
            irreversible: true, loadingKind: .pureShear, mesh: meshPer
        )
        try checkKuaParity(model: modelPerComp, pat: patPer, zState: zPer, mu: -0.7)
        // Exact mu == 0 with zero displacement -> K_uα == 0 identically
        var zZeroU = [Double](repeating: 0.0, count: modelPer.mesh.nFree)
        for nd in 0..<modelPer.mesh.nNodes { zZeroU[modelPer.mesh.alphaNodeToCoupled[nd]] = 0.3 }
        let kuaZero = modelPer.assembleCouplingBlockKua(pattern: patPer, zFree: zZeroU, mu: 0.0)
        #expect(kuaZero.values.allSatisfy { abs($0) < 1e-15 })

        // P1 Tri Dirichlet (3-GP Dunavant quadrature)
        let triBuilt = TriangularMesher2D.buildPlainRect(
            nx: 5, ny: 4, lx: 1.0, ly: 0.8, bcX: .dirichlet, bcY: .dirichlet,
            refinementRatio: 1.5, pinRigidModes: false
        )
        let modelTri = PhaseFieldFracture2DModel(
            material: matIso, pfKind: .at2, gc: 0.5, ell: 0.12, kRes: 1e-5, lam2: 0.8,
            irreversible: false, loadingKind: .uniaxialStrain, mesh: triBuilt.mesh
        )
        let zTriRaw = pseudoRandVec(count: modelTri.mesh.nFree, seed: 202)
        var zTri = zTriRaw
        for iu in 0..<modelTri.mesh.nFreeU { zTri[modelTri.mesh.uSubToCoupled[iu]] *= 0.02 }
        for nd in 0..<modelTri.mesh.nNodes {
            zTri[modelTri.mesh.alphaNodeToCoupled[nd]] = 0.1 + 0.6 * (0.5 + 0.5 * zTriRaw[modelTri.mesh.alphaNodeToCoupled[nd]])
        }
        let patTri = modelTri.buildCouplingKuaPattern()
        try checkKuaParity(model: modelTri, pat: patTri, zState: zTri, mu: 0.75)

        // 2. Exact Block-LDU operator identities: adjointness, inverse consistency & decoupling (< 1e-11)
        //    (a) 3-DOF Q1 periodic T^2
        let g3 = pseudoRandVec(count: modelPer.mesh.nFree, seed: 401)
        let z3 = pseudoRandVec(count: modelPer.mesh.nFree, seed: 402)
        let b3 = pseudoRandVec(count: modelPer.mesh.nFree, seed: 403)
        let v3 = PhaseFieldLBFGSSolver.verifyCoupledLDU3DOF(
            model: modelPer, zRef: zPer, mu: 0.85, g: g3, z: z3, b: b3
        )
        #expect(v3.hasKUA == true)
        let adjErr3 = abs(vecDot(v3.mInvG, z3) - vecDot(g3, v3.mInvTZ))
        let adjScale3 = max(1.0, abs(vecDot(v3.mInvG, z3)))
        #expect(adjErr3 <= 1e-12 * adjScale3)

        var invDiff3 = 0.0
        for i in 0..<b3.count { invDiff3 = max(invDiff3, abs(v3.mInvT_mInvB[i] - v3.pInvB[i])) }
        #expect(invDiff3 <= 1e-12 * max(1.0, vecNorm(v3.pInvB)))

        // Pure-u probe: (M_LDU^-1 H M_LDU^-T) [v_u; 0] == [v_u; 0] identically!
        var pureU3 = [Double](repeating: 0.0, count: modelPer.mesh.nFree)
        for iu in 0..<modelPer.mesh.nFreeU { pureU3[modelPer.mesh.uSubToCoupled[iu]] = b3[modelPer.mesh.uSubToCoupled[iu]] }
        let resU3 = v3.applyTransformedH(pureU3)
        var uuErr3 = 0.0, uaErr3 = 0.0
        for iu in 0..<modelPer.mesh.nFreeU {
            let d = modelPer.mesh.uSubToCoupled[iu]
            uuErr3 = max(uuErr3, abs(resU3[d] - pureU3[d]))
        }
        for nd in 0..<modelPer.mesh.nNodes {
            uaErr3 = max(uaErr3, abs(resU3[modelPer.mesh.alphaNodeToCoupled[nd]]))
        }
        #expect(uuErr3 <= 1e-11 * max(1.0, vecNorm(pureU3)))
        #expect(uaErr3 <= 1e-11 * max(1.0, vecNorm(pureU3)))

        // Pure-alpha probe: u-components of (M_LDU^-1 H M_LDU^-T) [0; v_a] == 0 identically!
        var pureA3 = [Double](repeating: 0.0, count: modelPer.mesh.nFree)
        for nd in 0..<modelPer.mesh.nNodes { pureA3[modelPer.mesh.alphaNodeToCoupled[nd]] = b3[modelPer.mesh.alphaNodeToCoupled[nd]] }
        let resA3 = v3.applyTransformedH(pureA3)
        var auErr3 = 0.0
        for iu in 0..<modelPer.mesh.nFreeU { auErr3 = max(auErr3, abs(resA3[modelPer.mesh.uSubToCoupled[iu]])) }
        #expect(auErr3 <= 1e-11 * max(1.0, vecNorm(pureA3)))

        //    (b) 5-DOF Bilayer (elastic substrate)
        let bilayer = BilayerFracture2DModel(
            material: matIso, pfKind: .at2, gc: 0.5, ell: 0.14, kRes: 1e-5, lam2: 0.5,
            interfacePlasticity: .linearElastic,
            substrate: J2SubstrateMaterial2D(law: .linearElastic, youngE: 0.8, poissonNu: 0.3, thicknessRatio: 2.0),
            irreversible: false, loadingKind: .equibiaxial,
            nx: 4, ny: 4, lx: 1.0, ly: 1.0, bcX: .dirichlet, bcY: .dirichlet
        )
        let zBiRaw = pseudoRandVec(count: bilayer.nFreeDOFs, seed: 501)
        var zBi = zBiRaw
        for iu in 0..<bilayer.film.mesh.nFreeU { zBi[bilayer.film.mesh.uSubToCoupled[iu]] *= 0.02 }
        for iu in 0..<bilayer.subMesh.nFreeU { zBi[bilayer.nFilmDOFs + iu] *= 0.02 }
        for nd in 0..<bilayer.film.mesh.nNodes {
            zBi[bilayer.film.mesh.alphaNodeToCoupled[nd]] = 0.1 + 0.5 * (0.5 + 0.5 * zBiRaw[bilayer.film.mesh.alphaNodeToCoupled[nd]])
        }
        let g5 = pseudoRandVec(count: bilayer.nFreeDOFs, seed: 502)
        let z5 = pseudoRandVec(count: bilayer.nFreeDOFs, seed: 503)
        let b5 = pseudoRandVec(count: bilayer.nFreeDOFs, seed: 504)
        let v5 = PhaseFieldLBFGSSolver.verifyCoupledLDU5DOF(
            model: bilayer, zRef: zBi, mu: 0.8, g: g5, z: z5, b: b5
        )
        #expect(v5.hasKUA == true)
        let adjErr5 = abs(vecDot(v5.mInvG, z5) - vecDot(g5, v5.mInvTZ))
        #expect(adjErr5 <= 1e-12 * max(1.0, abs(vecDot(v5.mInvG, z5))))

        var invDiff5 = 0.0
        for i in 0..<b5.count { invDiff5 = max(invDiff5, abs(v5.mInvT_mInvB[i] - v5.pInvB[i])) }
        #expect(invDiff5 <= 1e-12 * max(1.0, vecNorm(v5.pInvB)))

        var pureM5 = [Double](repeating: 0.0, count: bilayer.nFreeDOFs)
        for iu in 0..<bilayer.film.mesh.nFreeU { let d = bilayer.film.mesh.uSubToCoupled[iu]; pureM5[d] = b5[d] }
        for iu in 0..<bilayer.subMesh.nFreeU { let d = bilayer.nFilmDOFs + iu; pureM5[d] = b5[d] }
        let resM5 = v5.applyTransformedH(pureM5)
        var mmErr5 = 0.0, maErr5 = 0.0
        for iu in 0..<bilayer.film.mesh.nFreeU { let d = bilayer.film.mesh.uSubToCoupled[iu]; mmErr5 = max(mmErr5, abs(resM5[d] - pureM5[d])) }
        for iu in 0..<bilayer.subMesh.nFreeU { let d = bilayer.nFilmDOFs + iu; mmErr5 = max(mmErr5, abs(resM5[d] - pureM5[d])) }
        for nd in 0..<bilayer.film.mesh.nNodes { maErr5 = max(maErr5, abs(resM5[bilayer.film.mesh.alphaNodeToCoupled[nd]])) }
        #expect(mmErr5 <= 1e-11 * max(1.0, vecNorm(pureM5)))
        #expect(maErr5 <= 1e-11 * max(1.0, vecNorm(pureM5)))

        // 3. End-to-end convergence & benchmark (Wolfe MTM + Native, historyM = 50)
        let benchMesh = QuadMesh2D(nx: 18, ny: 18, lx: 1.5, ly: 1.5, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let benchModel = PhaseFieldFracture2DModel(
            material: matIso, pfKind: .at1, gc: 0.5, ell: 0.08, kRes: 1e-6, lam2: 0.35,
            irreversible: true, loadingKind: .equibiaxial, mesh: benchMesh
        )
        for backend in [PhaseFieldLBFGSBackend.nativeSwift, .wolfeMTM] {
            let optSPD = PhaseFieldLBFGSOptions(
                muMin: 0.85, muMax: 1.15, nLoadSteps: 10,
                backend: backend, preconditioner: .adaptiveBlockSPD,
                historyM: 50, maxLBFGSIters: 600, maxStepIters: 6000, gradTol: 1e-5,
                alMaxOuter: 8, alConstraintTol: 1e-5,
                noiseAmplitude: 0.01, noiseSeed: 42, computeStability: false
            )
            var optLDU = optSPD
            optLDU.preconditioner = .coupledLDU
            let (treeSPD, statsSPD) = PhaseFieldLBFGSSolver.runQuasiStatic(model: benchModel, options: optSPD)
            let (treeLDU, statsLDU) = PhaseFieldLBFGSSolver.runQuasiStatic(model: benchModel, options: optLDU)
            let lastSPD = try #require(treeSPD.branches.first?.points.last)
            let lastLDU = try #require(treeLDU.branches.first?.points.last)
            print("[CoupledLDU \(backend.rawValue) m=50] SPD: iters=\(statsSPD.totalLBFGSIters) unconv=\(statsSPD.unconvergedSteps) E=\(lastSPD.energy) aMax=\(lastSPD.extra.maxDamage) | LDU: iters=\(statsLDU.totalLBFGSIters) unconv=\(statsLDU.unconvergedSteps) E=\(lastLDU.energy) aMax=\(lastLDU.extra.maxDamage)")
            #expect(statsLDU.unconvergedSteps == 0)
            #expect(lastLDU.extra.maxDamage > 0.5)
            #expect(abs(lastLDU.energy - lastSPD.energy) < 0.05)
        }
    }
}

private final class SendableRecordsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [InnerIterationRecord] = []
    func append(_ r: InnerIterationRecord) {
        lock.lock(); items.append(r); lock.unlock()
    }
    func snapshot() -> [InnerIterationRecord] {
        lock.lock(); defer { lock.unlock() }
        return items
    }
}
