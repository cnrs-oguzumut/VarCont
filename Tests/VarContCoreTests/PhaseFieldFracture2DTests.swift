import Foundation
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
}
