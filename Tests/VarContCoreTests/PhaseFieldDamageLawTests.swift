import Foundation
import Testing
@testable import VarContCore

@Suite("General Phase-Field Degradation & Dissipation Laws (Jet2, GL c_w, CPU/GPU Parity & Stability)")
struct PhaseFieldDamageLawTests {

    private func allTestLawConfigs() -> [(label: String, pfKind: PhaseFieldModelKind, cfg: PhaseFieldDamageLawConfig)] {
        [
            ("Std AT2", .at2, .standardQuadratic),
            ("Std AT1", .at1, .standardQuadratic),
            ("Borden s=0.1 AT1", .at1, PhaseFieldDamageLawConfig(kind: .bordenCubic, bordenS: 0.1)),
            ("Borden s=1.5 AT2", .at2, PhaseFieldDamageLawConfig(kind: .bordenCubic, bordenS: 1.5)),
            ("Wu Linear", .at2, PhaseFieldDamageLawConfig(kind: .wuPFCZM, wuSigmaC: 1.4, wuSoftening: .linear)),
            ("Wu Exponential p=2.5", .at2, PhaseFieldDamageLawConfig(kind: .wuPFCZM, wuSigmaC: 1.4, wuSoftening: .exponential)),
            ("Wu Hyperbolic p=4", .at2, PhaseFieldDamageLawConfig(kind: .wuPFCZM, wuSigmaC: 1.4, wuSoftening: .hyperbolic)),
            ("Wu Cornelissen", .at2, PhaseFieldDamageLawConfig(kind: .wuPFCZM, wuSigmaC: 1.4, wuSoftening: .cornelissen)),
            ("Hu-Dolbow psi_c", .at1, PhaseFieldDamageLawConfig(kind: .lorentzHuDolbow, lorentzMode: .physicalPsiC, lorentzPsiC: 0.45, lorentzP: 1.0)),
            ("Lorentz m=6 p=2", .at1, PhaseFieldDamageLawConfig(kind: .lorentzHuDolbow, lorentzMode: .directM, lorentzM: 6.0, lorentzP: 2.0)),
            ("KKL Quartic AT2", .at2, PhaseFieldDamageLawConfig(kind: .kklQuartic)),
            (
                "Custom Rational+Wu",
                .at2,
                PhaseFieldDamageLawConfig(
                    kind: .custom,
                    customGFormula: "(1 - a)^2 / ((1 - a)^2 + m*a*(1 + p*a))",
                    customWMode: .customFormula,
                    customWFormula: "2*a - a^2",
                    customParameters: [
                        DamageLawParameter(name: "m", value: 5.0),
                        DamageLawParameter(name: "p", value: 1.5)
                    ]
                )
            )
        ]
    }

    @Test("Jet2 exact 1st & 2nd derivatives match finite differences and C2 Taylor extensions outside [0, 1]")
    func testJet2DerivativesAndC2Continuation() {
        let h = 1e-5
        let interiorAlphas = [0.05, 0.25, 0.5, 0.75, 0.95]

        for (label, pfKind, cfg) in allTestLawConfigs() {
            let law = CompiledDamageLaw.resolve(config: cfg, pfKind: pfKind, youngE: 1.0, gc: 0.25, ell: 0.05)

            for a in interiorAlphas {
                let gC = law.evalG(a)
                let gP = law.evalG(a + h)
                let gM = law.evalG(a - h)
                let g1FD = (gP.v - gM.v) / (2.0 * h)
                let g2FD = (gP.d1 - gM.d1) / (2.0 * h)
                #expect(abs(gC.d1 - g1FD) <= 1e-6 * max(1.0, abs(gC.d1)), "\(label) g' mismatch at a=\(a)")
                #expect(abs(gC.d2 - g2FD) <= 1e-5 * max(1.0, abs(gC.d2)), "\(label) g'' mismatch at a=\(a)")

                let wC = law.evalW(a)
                let wP = law.evalW(a + h)
                let wM = law.evalW(a - h)
                let w1FD = (wP.v - wM.v) / (2.0 * h)
                let w2FD = (wP.d1 - wM.d1) / (2.0 * h)
                #expect(abs(wC.d1 - w1FD) <= 1e-6 * max(1.0, abs(wC.d1)), "\(label) w' mismatch at a=\(a)")
                #expect(abs(wC.d2 - w2FD) <= 1e-5 * max(1.0, abs(wC.d2)), "\(label) w'' mismatch at a=\(a)")
            }

            // Verify smooth finite C2 Taylor continuation outside [0, 1]
            for aOut in [-0.05, 1.05] {
                let gOut = law.evalG(aOut)
                let gP = law.evalG(aOut + h)
                let gM = law.evalG(aOut - h)
                #expect(gOut.isFinite, "\(label) g non-finite at a=\(aOut)")
                #expect(abs(gOut.d1 - (gP.v - gM.v) / (2.0 * h)) <= 1e-6 * max(1.0, abs(gOut.d1)))
                #expect(abs(gOut.d2 - (gP.d1 - gM.d1) / (2.0 * h)) <= 1e-5 * max(1.0, abs(gOut.d2)))

                let wOut = law.evalW(aOut)
                #expect(wOut.isFinite, "\(label) w non-finite at a=\(aOut)")
            }
        }
    }

    @Test("32-point Gauss-Legendre s=t^2 quadrature integrates c_w = 4 int_0^1 sqrt(w(s)) ds to machine precision")
    func testCustomCwGaussLegendreExactness() {
        let cases: [(w: String, expected: Double)] = [
            ("a", 8.0 / 3.0),
            ("a^2", 2.0),
            ("2*a - a^2", Double.pi),
            ("a^3", 8.0 / 5.0)
        ]

        for (expr, expected) in cases {
            let cfg = PhaseFieldDamageLawConfig(
                kind: .custom,
                customGFormula: "(1 - a)^2",
                customWMode: .customFormula,
                customWFormula: expr
            )
            let compiled = CompiledDamageLaw.resolve(config: cfg, pfKind: .at2, youngE: 1.0, gc: 0.25, ell: 0.05)
            #expect(abs(compiled.cw - expected) < 1e-10, "w(a)=\(expr): got c_w=\(compiled.cw), expected \(expected)")
        }
    }

    @Test("1D and 2D (3-DOF, 5-DOF, 6-DOF) finite-difference gradient and Hessian parity across all law families")
    func testModelFDGradientAndHessianAcrossLaws() {
        let testSubset: [(String, PhaseFieldModelKind, PhaseFieldDamageLawConfig)] = [
            ("Borden", .at1, PhaseFieldDamageLawConfig(kind: .bordenCubic, bordenS: 0.2)),
            ("Wu Lin", .at2, PhaseFieldDamageLawConfig(kind: .wuPFCZM, wuSigmaC: 1.3, wuSoftening: .linear)),
            ("Wu Exp", .at2, PhaseFieldDamageLawConfig(kind: .wuPFCZM, wuSigmaC: 1.3, wuSoftening: .exponential)),
            ("Hu-Dolbow", .at1, PhaseFieldDamageLawConfig(kind: .lorentzHuDolbow, lorentzMode: .physicalPsiC, lorentzPsiC: 0.5, lorentzP: 1.5)),
            ("KKL", .at2, PhaseFieldDamageLawConfig(kind: .kklQuartic)),
            (
                "Custom",
                .at2,
                PhaseFieldDamageLawConfig(
                    kind: .custom,
                    customGFormula: "(1 - a)^2 / ((1 - a)^2 + 4*a*(1 + a))",
                    customWMode: .customFormula,
                    customWFormula: "2*a - a^2"
                )
            )
        ]

        let h = 1e-6
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)
        let mesh2D = QuadMesh2D(nx: 4, ny: 3, lx: 1.2, ly: 0.9, bcX: .dirichlet, bcY: .natural)

        for (label, pfKind, cfg) in testSubset {
            // 1. 1D PhaseField1DModel FD Energy-Gradient + Hessian check
            let m1D = PhaseField1DModel(
                youngE: 1.0, pfKind: pfKind, damageLawConfig: cfg, splitKind: .tensionCompression,
                gc: 0.08, ell: 0.06, kRes: 1e-6, substrateMode: .stiffWinkler, lam2: 0.25,
                ne: 14, lengthL: 1.0, bc: .dirichlet
            )
            var z1 = m1D.homogeneousState(mu: 0.25)
            var v1 = [Double](repeating: 0.0, count: m1D.nFreeDOFs)
            for i in 0..<m1D.nFreeDOFs {
                z1[i] += 0.04 * sin(Double(i + 1) * 0.41)
                v1[i] = cos(Double(i + 1) * 0.37)
            }
            for nd in 0..<m1D.mesh.nNodes {
                let da = m1D.mesh.alphaDOF[nd]
                z1[da] = 0.15 + 0.5 * (0.5 + 0.5 * sin(Double(nd) * 0.6))
            }
            let ev1 = m1D.evalState(wFree: z1, mu: 0.25, needJac: true)
            let eg1 = m1D.evalEnergyAndGradient(zFree: z1, mu: 0.25)
            #expect(ev1.valid && eg1.valid, "\(label) 1D invalid eval")
            let eP1 = m1D.evalEnergyAndGradient(zFree: zip(z1, v1).map { $0 + h * $1 }, mu: 0.25).energy
            let eM1 = m1D.evalEnergyAndGradient(zFree: zip(z1, v1).map { $0 - h * $1 }, mu: 0.25).energy
            let dir1 = zip(eg1.gradient, v1).map(*).reduce(0.0, +)
            #expect(abs((eP1 - eM1) / (2.0 * h) - dir1) <= 1e-6 * max(1.0, abs(dir1)), "\(label) 1D FD grad failed")

            var uFull1 = [Double](repeating: 0.0, count: m1D.mesh.nNodes)
            for nd in 0..<m1D.mesh.nNodes {
                let du = m1D.mesh.uDOF[nd]
                uFull1[nd] = du >= 0 ? z1[du] : 0.0
            }
            let a1 = (0..<m1D.mesh.nNodes).map { z1[m1D.mesh.alphaDOF[$0]] }
            let va1 = (0..<m1D.mesh.nNodes).map { 0.3 * sin(Double($0 + 1) * 0.53) }
            let sub1 = m1D.evalDamageSubproblem1D(alphaNodes: a1, zFull: z1, mu: 0.25, spdFloor: false)
            let sub1P = m1D.evalDamageSubproblem1D(alphaNodes: zip(a1, va1).map { $0 + h * $1 }, zFull: z1, mu: 0.25, spdFloor: false)
            let sub1M = m1D.evalDamageSubproblem1D(alphaNodes: zip(a1, va1).map { $0 - h * $1 }, zFull: z1, mu: 0.25, spdFloor: false)
            let hv1 = sub1.hessian.matVec(va1)
            for i in 0..<a1.count {
                let fdH = (sub1P.residual[i] - sub1M.residual[i]) / (2.0 * h)
                #expect(abs(hv1[i] - fdH) <= 1e-5 * max(1.0, abs(fdH)), "\(label) 1D subproblem Hessian mismatch")
            }

            // 2. 2D 3-DOF PhaseFieldFracture2DModel FD Energy-Gradient + Subproblem Hessian check
            let m3 = PhaseFieldFracture2DModel(
                material: mat, pfKind: pfKind, damageLawConfig: cfg,
                gc: 0.25, ell: 0.12, kRes: 1e-6, lam2: 0.6,
                irreversible: true, loadingKind: .uniaxialStrain, mesh: mesh2D
            )
            var z3 = [Double](repeating: 0.0, count: m3.mesh.nFree)
            var v3 = [Double](repeating: 0.0, count: m3.mesh.nFree)
            for i in 0..<m3.mesh.nFree {
                z3[i] = 0.03 * sin(Double(i + 1) * 0.29)
                v3[i] = cos(Double(i + 2) * 0.23)
            }
            for nd in 0..<m3.mesh.nNodes {
                z3[m3.mesh.alphaNodeToCoupled[nd]] = 0.12 + 0.6 * (0.5 + 0.5 * cos(Double(nd) * 0.43))
            }
            let eg3 = m3.evalEnergyAndGradient(zFree: z3, mu: 0.45, useGPU: false)
            #expect(eg3.valid, "\(label) 3-DOF invalid eval")
            let eP3 = m3.evalEnergyAndGradient(zFree: zip(z3, v3).map { $0 + h * $1 }, mu: 0.45, useGPU: false).energy
            let eM3 = m3.evalEnergyAndGradient(zFree: zip(z3, v3).map { $0 - h * $1 }, mu: 0.45, useGPU: false).energy
            let dir3 = zip(eg3.gradient, v3).map(*).reduce(0.0, +)
            #expect(abs((eP3 - eM3) / (2.0 * h) - dir3) <= 1e-6 * max(1.0, abs(dir3)), "\(label) 3-DOF FD grad failed")

            let a3 = (0..<m3.mesh.nNodes).map { z3[m3.mesh.alphaNodeToCoupled[$0]] }
            let uSub3 = (0..<m3.mesh.nFreeU).map { z3[m3.mesh.uSubToCoupled[$0]] }
            let va3 = (0..<m3.mesh.nNodes).map { 0.4 * cos(Double($0 + 1) * 0.31) }
            let sub3 = m3.evalDamageSubproblem(alphaNodes: a3, uSub: uSub3, mu: 0.45, spdFloor: false)
            let sub3P = m3.evalDamageSubproblem(alphaNodes: zip(a3, va3).map { $0 + h * $1 }, uSub: uSub3, mu: 0.45, spdFloor: false)
            let sub3M = m3.evalDamageSubproblem(alphaNodes: zip(a3, va3).map { $0 - h * $1 }, uSub: uSub3, mu: 0.45, spdFloor: false)
            let hv3 = sub3.hessian.matVec(va3)
            for i in 0..<a3.count {
                let fdH = (sub3P.residual[i] - sub3M.residual[i]) / (2.0 * h)
                #expect(abs(hv3[i] - fdH) <= 1e-5 * max(1.0, abs(fdH)), "\(label) 3-DOF subproblem Hessian mismatch")
            }

            // 3. 2D 5-DOF Bilayer FD Energy-Gradient check
            let m5 = BilayerFracture2DModel(
                material: mat, pfKind: pfKind, damageLawConfig: cfg,
                gc: 0.25, ell: 0.12, kRes: 1e-6, lam2: 0.6,
                substrate: J2SubstrateMaterial2D(law: .linearElastic, youngE: 0.35, poissonNu: 0.33, planeKind: .planeStress, thicknessRatio: 2.0),
                irreversible: true, nx: 4, ny: 3, lx: 1.2, ly: 0.9, bcX: .dirichlet, bcY: .periodic
            )
            var z5 = [Double](repeating: 0.0, count: m5.nFreeDOFs)
            var v5 = [Double](repeating: 0.0, count: m5.nFreeDOFs)
            for i in 0..<m5.nFreeDOFs {
                z5[i] = 0.025 * sin(Double(i + 1) * 0.33)
                v5[i] = sin(Double(i + 3) * 0.19)
            }
            for nd in 0..<m5.film.mesh.nNodes {
                z5[m5.film.mesh.alphaNodeToCoupled[nd]] = 0.15 + 0.55 * (0.5 + 0.5 * sin(Double(nd) * 0.51))
            }
            let eg5 = m5.evalEnergyAndGradient(zFree: z5, mu: 0.4, computeDiagnostics: false, useGPU: false)
            #expect(eg5.valid, "\(label) 5-DOF invalid eval")
            let eP5 = m5.evalEnergyAndGradient(zFree: zip(z5, v5).map { $0 + h * $1 }, mu: 0.4, computeDiagnostics: false, useGPU: false).energy
            let eM5 = m5.evalEnergyAndGradient(zFree: zip(z5, v5).map { $0 - h * $1 }, mu: 0.4, computeDiagnostics: false, useGPU: false).energy
            let dir5 = zip(eg5.gradient, v5).map(*).reduce(0.0, +)
            #expect(abs((eP5 - eM5) / (2.0 * h) - dir5) <= 1e-6 * max(1.0, abs(dir5)), "\(label) 5-DOF FD grad failed")

            // 4. 2D 6-DOF Buckling FD Energy-Gradient check
            let m6 = BucklingFracture2DModel(
                base: .singleLayer(m3),
                outOfPlane: OutOfPlanePlateConfig2D(enabled: true, thicknessHf: 0.04, foundationKind: .bilateralWinkler, kPerp: 1.5, degradeBending: true)
            )
            var z6 = [Double](repeating: 0.0, count: m6.nFreeDOFs)
            var v6 = [Double](repeating: 0.0, count: m6.nFreeDOFs)
            for i in 0..<z3.count {
                z6[i] = z3[i]
                v6[i] = v3[i]
            }
            for i in z3.count..<m6.nFreeDOFs {
                z6[i] = 0.04 * cos(Double(i) * 0.27)
                v6[i] = sin(Double(i) * 0.41)
            }
            let eg6 = m6.evalEnergyAndGradient(zFree: z6, mu: 0.45, computeDiagnostics: false, useGPU: false)
            #expect(eg6.valid, "\(label) 6-DOF invalid eval")
            let eP6 = m6.evalEnergyAndGradient(zFree: zip(z6, v6).map { $0 + h * $1 }, mu: 0.45, computeDiagnostics: false, useGPU: false).energy
            let eM6 = m6.evalEnergyAndGradient(zFree: zip(z6, v6).map { $0 - h * $1 }, mu: 0.45, computeDiagnostics: false, useGPU: false).energy
            let dir6 = zip(eg6.gradient, v6).map(*).reduce(0.0, +)
            #expect(abs((eP6 - eM6) / (2.0 * h) - dir6) <= 1e-6 * max(1.0, abs(dir6)), "\(label) 6-DOF FD grad failed")
        }
    }

    @Test("Metal GPU double-float parity across all 5 built-in laws (3/5/6/8-DOF) and Custom CPU fallback")
    func testMetalGPUvsCPUParityAllBuiltInLawsAndCustomFallback() {
        #expect(MetalComputeSupport.isAvailable)
        guard MetalComputeSupport.isAvailable else { return }

        let mesh = QuadMesh2D(nx: 8, ny: 6, lx: 1.6, ly: 1.2, bcX: .dirichlet, bcY: .periodic)
        let mat = ElasticMaterial2D(youngE: 1.1, poissonNu: 0.26, planeKind: .planeStress, split: .miehe)
        let builtinPresets: [(String, PhaseFieldModelKind, PhaseFieldDamageLawConfig)] = [
            ("Std AT2", .at2, .standardQuadratic),
            ("Std AT1", .at1, .standardQuadratic),
            ("Borden s=0.1", .at1, PhaseFieldDamageLawConfig(kind: .bordenCubic, bordenS: 0.1)),
            ("Wu Lin", .at2, PhaseFieldDamageLawConfig(kind: .wuPFCZM, wuSigmaC: 1.35, wuSoftening: .linear)),
            ("Wu Exp p=2.5", .at2, PhaseFieldDamageLawConfig(kind: .wuPFCZM, wuSigmaC: 1.35, wuSoftening: .exponential)),
            ("Wu Hyp p=4", .at2, PhaseFieldDamageLawConfig(kind: .wuPFCZM, wuSigmaC: 1.35, wuSoftening: .hyperbolic)),
            ("Hu-Dolbow", .at1, PhaseFieldDamageLawConfig(kind: .lorentzHuDolbow, lorentzMode: .physicalPsiC, lorentzPsiC: 0.42, lorentzP: 1.5)),
            ("KKL", .at2, PhaseFieldDamageLawConfig(kind: .kklQuartic))
        ]

        func checkRel(_ label: String, eCPU: Double, eGPU: Double, gCPU: [Double], gGPU: [Double], tol: Double = 1e-10) {
            let relE = abs(eGPU - eCPU) / max(1.0, abs(eCPU))
            var maxD = 0.0, maxR = 1.0
            for i in 0..<gCPU.count {
                maxD = max(maxD, abs(gGPU[i] - gCPU[i]))
                maxR = max(maxR, abs(gCPU[i]))
            }
            let relG = maxD / maxR
            #expect(relE < tol, "\(label): relE=\(relE)")
            #expect(relG < tol, "\(label): relG=\(relG)")
        }

        // Alpha samples covering <0, 0, interior, and >1 to verify GPU C^2 extensions too
        let alphaCycle = [-0.02, 0.0, 0.18, 0.57, 0.89, 1.02]

        for (label, pfKind, cfg) in builtinPresets {
            // 3-DOF
            let m3 = PhaseFieldFracture2DModel(
                material: mat, pfKind: pfKind, damageLawConfig: cfg,
                gc: 0.25, ell: 0.08, kRes: 1e-6, lam2: 0.45,
                irreversible: true, loadingKind: .uniaxialStrain, mesh: mesh
            )
            var z3 = [Double](repeating: 0.0, count: m3.mesh.nFree)
            for i in 0..<m3.mesh.nFree { z3[i] = 0.03 * sin(Double(i + 1) * 0.19) }
            for nd in 0..<m3.mesh.nNodes {
                z3[m3.mesh.alphaNodeToCoupled[nd]] = alphaCycle[nd % alphaCycle.count]
            }
            let c3 = m3.evalEnergyAndGradient(zFree: z3, mu: 0.48, useGPU: false)
            let g3 = m3.evalEnergyAndGradient(zFree: z3, mu: 0.48, useGPU: true, gpuMinElements: 1)
            checkRel("3-DOF \(label)", eCPU: c3.energy, eGPU: g3.energy, gCPU: c3.gradient, gGPU: g3.gradient)

            // 5-DOF
            let m5 = BilayerFracture2DModel(
                material: mat, pfKind: pfKind, damageLawConfig: cfg,
                gc: 0.25, ell: 0.08, kRes: 1e-6, lam2: 0.45,
                substrate: J2SubstrateMaterial2D(law: .linearElastic, youngE: 0.35, poissonNu: 0.34, planeKind: .planeStress, thicknessRatio: 2.0),
                irreversible: true, nx: 8, ny: 6, lx: 1.6, ly: 1.2, bcX: .dirichlet, bcY: .periodic
            )
            var z5 = [Double](repeating: 0.0, count: m5.nFreeDOFs)
            for i in 0..<m5.nFreeDOFs { z5[i] = 0.025 * cos(Double(i + 1) * 0.23) }
            for nd in 0..<m5.film.mesh.nNodes {
                z5[m5.film.mesh.alphaNodeToCoupled[nd]] = alphaCycle[(nd + 1) % alphaCycle.count]
            }
            let c5 = m5.evalEnergyAndGradient(zFree: z5, mu: 0.44, computeDiagnostics: false, useGPU: false)
            let g5 = m5.evalEnergyAndGradient(zFree: z5, mu: 0.44, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
            checkRel("5-DOF \(label)", eCPU: c5.energy, eGPU: g5.energy, gCPU: c5.gradient, gGPU: g5.gradient)

            // 6-DOF
            let oop = OutOfPlanePlateConfig2D(enabled: true, thicknessHf: 0.04, foundationKind: .unilateralCohesiveDelam, kPerp: 1.6, cohesiveGamma: 0.008, degradeBending: true)
            let m6 = BucklingFracture2DModel(base: .singleLayer(m3), outOfPlane: oop)
            var z6 = [Double](repeating: 0.0, count: m6.nFreeDOFs)
            for i in 0..<z3.count { z6[i] = z3[i] }
            for i in z3.count..<m6.nFreeDOFs { z6[i] = 0.05 * sin(Double(i) * 0.31) }
            let c6 = m6.evalEnergyAndGradient(zFree: z6, mu: 0.48, computeDiagnostics: false, useGPU: false)
            let g6 = m6.evalEnergyAndGradient(zFree: z6, mu: 0.48, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
            checkRel("6-DOF \(label)", eCPU: c6.energy, eGPU: g6.energy, gCPU: c6.gradient, gGPU: g6.gradient)

            // 8-DOF
            let m8 = BucklingFracture2DModel(base: .bilayer(m5), outOfPlane: oop)
            var z8 = [Double](repeating: 0.0, count: m8.nFreeDOFs)
            for i in 0..<z5.count { z8[i] = z5[i] }
            for i in z5.count..<m8.nFreeDOFs { z8[i] = 0.04 * cos(Double(i) * 0.27) }
            let c8 = m8.evalEnergyAndGradient(zFree: z8, mu: 0.44, computeDiagnostics: false, useGPU: false)
            let g8 = m8.evalEnergyAndGradient(zFree: z8, mu: 0.44, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
            checkRel("8-DOF \(label)", eCPU: c8.energy, eGPU: g8.energy, gCPU: c8.gradient, gGPU: g8.gradient)
        }

        // Custom symbolic formula must disable Metal GPU and auto-fallback to CPU cleanly
        let customCfg = PhaseFieldDamageLawConfig(
            kind: .custom,
            customGFormula: "(1 - a)^2 / ((1 - a)^2 + 5*a*(1 + a))",
            customWMode: .customFormula,
            customWFormula: "2*a - a^2"
        )
        let custom3 = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, damageLawConfig: customCfg,
            gc: 0.25, ell: 0.08, kRes: 1e-6, mesh: mesh
        )
        #expect(!custom3.damageLaw.supportsMetalGPU)
        #expect(!custom3.gpuAccelerationStatus().supported)
        var zC = [Double](repeating: 0.02, count: custom3.mesh.nFree)
        for nd in 0..<custom3.mesh.nNodes { zC[custom3.mesh.alphaNodeToCoupled[nd]] = 0.25 }
        let eCPU = custom3.evalEnergyAndGradient(zFree: zC, mu: 0.4, useGPU: false)
        let eFallback = custom3.evalEnergyAndGradient(zFree: zC, mu: 0.4, useGPU: true, gpuMinElements: 1)
        #expect(eCPU.energy == eFallback.energy)
        #expect(eCPU.gradient == eFallback.gradient)
    }

    @Test("Wu PF-CZM strength ell-independence and Hu-Dolbow Eq. A.7 ell_max validation")
    func testWuStrengthEllIndependenceAndHuDolbowBounds() {
        let youngE = 1.2
        let gc = 0.30
        let sigmaC = 1.6
        let psiExpectedWu = (sigmaC * sigmaC) / (2.0 * youngE)

        let wuCfg = PhaseFieldDamageLawConfig(kind: .wuPFCZM, wuSigmaC: sigmaC, wuSoftening: .linear)
        let wu1 = CompiledDamageLaw.resolve(config: wuCfg, pfKind: .at2, youngE: youngE, gc: gc, ell: 0.03)
        let wu2 = CompiledDamageLaw.resolve(config: wuCfg, pfKind: .at2, youngE: youngE, gc: gc, ell: 0.06)

        #expect(abs(wu1.elasticThresholdPsi(gc: gc, ell: 0.03) - psiExpectedWu) < 1e-12)
        #expect(abs(wu2.elasticThresholdPsi(gc: gc, ell: 0.06) - psiExpectedWu) < 1e-12)

        let wuValid = wu1.validate(youngE: youngE, gc: gc, ell: 0.03)
        #expect(wuValid.isValid && wuValid.warnings.isEmpty)
        let hugeEll = (wuValid.ellMax ?? 0.1) * 1.5
        let wuTooBig = CompiledDamageLaw.resolve(config: wuCfg, pfKind: .at2, youngE: youngE, gc: gc, ell: hugeEll)
        #expect(!wuTooBig.validate(youngE: youngE, gc: gc, ell: hugeEll).warnings.isEmpty)

        // Hu-Dolbow (CMAME 2020) psi_c & Eq. A.7 ell_max = 3 G_c / (8 (p + 2) psi_c)
        let psiC = 0.45
        let pVal = 2.0
        let hdCfg = PhaseFieldDamageLawConfig(kind: .lorentzHuDolbow, lorentzMode: .physicalPsiC, lorentzPsiC: psiC, lorentzP: pVal)
        let expectedEllMax = (3.0 * gc) / (8.0 * (pVal + 2.0) * psiC)
        let hdOk = CompiledDamageLaw.resolve(config: hdCfg, pfKind: .at1, youngE: youngE, gc: gc, ell: 0.5 * expectedEllMax)
        let hdValOk = hdOk.validate(youngE: youngE, gc: gc, ell: 0.5 * expectedEllMax)
        #expect(abs(hdOk.elasticThresholdPsi(gc: gc, ell: 0.5 * expectedEllMax) - psiC) < 1e-12)
        #expect(abs((hdValOk.ellMax ?? 0.0) - expectedEllMax) < 1e-12)
        #expect(hdValOk.warnings.isEmpty)

        let hdBad = CompiledDamageLaw.resolve(config: hdCfg, pfKind: .at1, youngE: youngE, gc: gc, ell: 1.25 * expectedEllMax)
        #expect(!hdBad.validate(youngE: youngE, gc: gc, ell: 1.25 * expectedEllMax).warnings.isEmpty)
    }

    @Test("Nonlinear PDAS, L-BFGS, Fourier/unilateral stability map, Algorithm 2 & Discrete Q1 Conic across non-standard laws")
    func testNonlinearPDASLBFGSAndStabilityAnalysis() {
        // 1. 1D PDAS with Hu-Dolbow & Wu PF-CZM
        for cfg in [
            PhaseFieldDamageLawConfig(kind: .lorentzHuDolbow, lorentzMode: .physicalPsiC, lorentzPsiC: 0.45, lorentzP: 1.0),
            PhaseFieldDamageLawConfig(kind: .wuPFCZM, wuSigmaC: 1.3, wuSoftening: .linear)
        ] {
            let m1 = PhaseField1DModel(
                youngE: 1.0, pfKind: .at1, damageLawConfig: cfg, splitKind: .isotropic,
                gc: 0.20, ell: 0.04, kRes: 1e-6, substrateMode: .stiffWinkler, lam2: 0.35,
                irreversible: true, notchKind: .centerNotch, ne: 40, lengthL: 1.0, bc: .dirichlet
            )
            var opts = ExplorerOptions()
            opts.continuation.muMin = 0.0
            opts.continuation.muMax = 1.6
            opts.irreversibleLoadSteps = 12
            let tree = PhaseField1DSolvers.explore(model: m1, options: opts)
            #expect(tree.branches.count == 1)
            let last = tree.branches[0].points.last!
            let maxAlpha1D = (0..<m1.mesh.nNodes).map { last.w[m1.mesh.alphaDOF[$0]] }.max() ?? 0.0
            #expect(last.energy.isFinite && maxAlpha1D > 0.05)
        }

        // 2. 2D Stability Map for Wu, Hu-Dolbow, KKL+AT2, and Custom
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        for (pfKind, cfg) in [
            (PhaseFieldModelKind.at2, PhaseFieldDamageLawConfig(kind: .wuPFCZM, wuSigmaC: 1.3, wuSoftening: .linear)),
            (.at1, PhaseFieldDamageLawConfig(kind: .lorentzHuDolbow, lorentzMode: .physicalPsiC, lorentzPsiC: 0.45, lorentzP: 1.0)),
            (.at2, PhaseFieldDamageLawConfig(kind: .kklQuartic)),
            (.at2, PhaseFieldDamageLawConfig(kind: .custom, customGFormula: "(1 - a)^2 / ((1 - a)^2 + 5*a*(1 + a))", customWMode: .customFormula, customWFormula: "a"))
        ] {
            let law = CompiledDamageLaw.resolve(config: cfg, pfKind: pfKind, youngE: 1.0, gc: 0.25, ell: 0.05)
            let stab = PhaseFieldStabilityAnalyzer.computeStabilityMap(
                material: mat, pfKind: pfKind, damageLaw: law,
                gc: 0.25, ell: 0.05, kRes: 1e-6, kFound: 1.0, e0: (1.0, 0.0, 0.0),
                gridN: 33, irreversible: true
            )
            #expect(stab.isValid)
            #expect(stab.muElasticThreshold > 0.0 && stab.muElasticThreshold.isFinite)
            #expect(stab.muThreshold.isFinite && stab.muThreshold >= stab.muElasticThreshold * (1.0 - 1e-6))
        }

        // 3. 2D 3-DOF PDAS + Algorithm 2 + Q1 Conic + L-BFGS with Hu-Dolbow & Custom rational
        let mesh = QuadMesh2D(nx: 8, ny: 6, lx: 1.0, ly: 0.75, bcX: .dirichlet, bcY: .periodic)
        let hdCfg = PhaseFieldDamageLawConfig(kind: .lorentzHuDolbow, lorentzMode: .physicalPsiC, lorentzPsiC: 0.40, lorentzP: 1.0)
        let m3HD = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, damageLawConfig: hdCfg,
            gc: 0.25, ell: 0.06, kRes: 1e-6, lam2: .infinity,
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch, mesh: mesh
        )
        var pdasOpts = ExplorerOptions()
        pdasOpts.continuation.muMin = 0.0
        pdasOpts.continuation.muMax = 1.4
        pdasOpts.irreversibleLoadSteps = 10
        let pdasTree = PhaseFieldSolvers.explore(model: m3HD, options: pdasOpts)
        #expect(pdasTree.branches.count == 1)
        let lastPDAS = pdasTree.branches[0].points.last!
        #expect(lastPDAS.energy.isFinite)

        let incStab = m3HD.evalIncrementalStability(zFree: lastPDAS.w, mu: lastPDAS.mu)
        #expect(incStab.nNeg >= 0)
        let conicStab = m3HD.evalDiscreteConicStability(zFree: lastPDAS.w, mu: lastPDAS.mu)
        #expect(conicStab.lambdaCone.isFinite)

        let customCfg = PhaseFieldDamageLawConfig(
            kind: .custom,
            customGFormula: "(1 - a)^2 / ((1 - a)^2 + 5*a*(1 + a))",
            customWMode: .wuQuadratic
        )
        let m3Cust = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, damageLawConfig: customCfg,
            gc: 0.25, ell: 0.06, kRes: 1e-6, lam2: 0.8,
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch, mesh: mesh
        )
        let lbfgsOpts = PhaseFieldLBFGSOptions(muMin: 0.0, muMax: 1.2, nLoadSteps: 6, maxLBFGSIters: 250, computeStability: false)
        let lbfgsRes = PhaseFieldLBFGSSolver.runQuasiStatic(model: m3Cust, options: lbfgsOpts)
        #expect(lbfgsRes.tree.branches.last?.points.last?.energy.isFinite == true)
    }

    @Test("Round 1 Audit Regressions: PDAS w/ substrate+bilayer, convex continuation, KKL/Borden AT2 branches, Wu Schur below threshold, singular rejection & snapshot stress")
    func testRound1AuditRegressions() {
        // 1. solveDamageNonlinearPDAS with nonzero substrate & interface energy (1D stiffWinkler without notch, 2D lam2=0.5, 5-DOF Bilayer)
        let hdCfg = PhaseFieldDamageLawConfig(kind: .lorentzHuDolbow, lorentzMode: .physicalPsiC, lorentzPsiC: 0.40, lorentzP: 1.0)
        let wuCfg = PhaseFieldDamageLawConfig(kind: .wuPFCZM, wuSigmaC: 1.2, wuSoftening: .linear)

        for cfg in [hdCfg, wuCfg] {
            // Notch-free 1D stiffWinkler: initial alpha = 0 everywhere; PDAS must nucleate > 0.1 past threshold!
            let m1NoNotch = PhaseField1DModel(
                youngE: 1.0, pfKind: .at1, damageLawConfig: cfg, splitKind: .isotropic,
                gc: 0.20, ell: 0.05, kRes: 1e-6, substrateMode: .stiffWinkler, lam2: 0.35,
                irreversible: true, notchKind: .none, ne: 32, lengthL: 1.0, bc: .dirichlet
            )
            var o1 = ExplorerOptions()
            o1.continuation.muMin = 0.0
            o1.continuation.muMax = 1.6
            o1.irreversibleLoadSteps = 10
            let t1 = PhaseField1DSolvers.explore(model: m1NoNotch, options: o1)
            let last1 = t1.branches.last?.points.last
            let maxA1 = (last1 != nil) ? ((0..<m1NoNotch.mesh.nNodes).map { last1!.w[m1NoNotch.mesh.alphaDOF[$0]] }.max() ?? 0.0) : 0.0
            #expect(maxA1 > 0.1, "1D PDAS w/ stiffWinkler stalled at alpha=\(maxA1)")
        }

        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let mesh = QuadMesh2D(nx: 8, ny: 6, lx: 1.2, ly: 0.9, bcX: .dirichlet, bcY: .periodic)

        // 2D Single-layer PDAS with Winkler substrate (lam2 = 0.5, no notch)
        let m3Wink = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, damageLawConfig: wuCfg,
            gc: 0.25, ell: 0.06, kRes: 1e-6, lam2: 0.5,
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .none, mesh: mesh
        )
        var o2 = ExplorerOptions()
        o2.continuation.muMin = 0.0
        o2.continuation.muMax = 1.6
        o2.irreversibleLoadSteps = 10
        let t3Wink = PhaseFieldSolvers.explore(model: m3Wink, options: o2)
        let last3Wink = t3Wink.branches.last!.points.last!
        let maxA3Wink = (0..<m3Wink.mesh.nNodes).map { last3Wink.w[m3Wink.mesh.alphaNodeToCoupled[$0]] }.max() ?? 0.0
        #expect(maxA3Wink > 0.1, "2D 3-DOF PDAS w/ Winkler stalled at alpha=\(maxA3Wink)")

        // 2D 5-DOF Bilayer PDAS with Hu-Dolbow (nonzero substrate + interface energy)
        let m5HD = BilayerFracture2DModel(
            material: mat, pfKind: .at1, damageLawConfig: hdCfg,
            gc: 0.25, ell: 0.08, kRes: 1e-6, lam2: 0.55,
            substrate: J2SubstrateMaterial2D(law: .linearElastic, youngE: 0.4, poissonNu: 0.33, planeKind: .planeStress, thicknessRatio: 2.0),
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .none,
            nx: 6, ny: 4, lx: 1.2, ly: 0.8, bcX: .dirichlet, bcY: .periodic
        )
        let t5HD = PhaseFieldSolvers.runBilayerPDAS(model: m5HD, options: o2)
        let last5HD = t5HD.branches.last!.points.last!
        let maxA5HD = (0..<m5HD.film.mesh.nNodes).map { last5HD.w[m5HD.film.mesh.alphaNodeToCoupled[$0]] }.max() ?? 0.0
        #expect(maxA5HD > 0.1, "2D 5-DOF Bilayer PDAS stalled at alpha=\(maxA5HD)")

        // 2. Bounded-below convex boundary continuation for Borden s=0.1 & KKL at a = -0.5, +1.5
        for (pfK, cfg) in [
            (PhaseFieldModelKind.at1, PhaseFieldDamageLawConfig(kind: .bordenCubic, bordenS: 0.1)),
            (.at2, PhaseFieldDamageLawConfig(kind: .kklQuartic))
        ] {
            let law = CompiledDamageLaw.resolve(config: cfg, pfKind: pfK, youngE: 1.0, gc: 0.25, ell: 0.05)
            let gNeg = law.evalG(-0.5)
            let gPos = law.evalG(1.5)
            #expect(gNeg.v >= 1.0 && gNeg.d2 >= 0.0)
            #expect(gPos.v >= 0.0 && gPos.d1 >= 0.0 && gPos.d2 >= 0.0)
        }

        // 3. KKL + AT2 & Borden(s=0.1) + AT2 smooth continuous equilibrium branch (immediateLocalInstability == false)
        let kklAT2 = CompiledDamageLaw.resolve(config: PhaseFieldDamageLawConfig(kind: .kklQuartic), pfKind: .at2, youngE: 1.0, gc: 0.25, ell: 0.05)
        let bordenAT2 = CompiledDamageLaw.resolve(config: PhaseFieldDamageLawConfig(kind: .bordenCubic, bordenS: 0.1), pfKind: .at2, youngE: 1.0, gc: 0.25, ell: 0.05)
        let homKKL = kklAT2.homogeneousAlpha(psiPlus: 0.9, gc: 0.25, ell: 0.05)
        #expect(homKKL.alpha > 0.0 && !homKKL.belowThreshold && !homKKL.immediateLocalInstability)
        let homBorden = bordenAT2.homogeneousAlpha(psiPlus: 2.0, gc: 0.25, ell: 0.05)
        #expect(homBorden.alpha > 0.0 && !homBorden.immediateLocalInstability)

        // 4. Wu PF-CZM below-threshold Schur & unilateral conic checks must stay > 0 (not negative hAA0 = -2M!)
        let wuLaw = CompiledDamageLaw.resolve(config: wuCfg, pfKind: .at2, youngE: 1.0, gc: 0.25, ell: 0.05)
        let wuStateSub = PhaseFieldStabilityAnalyzer.HomogeneousPointState(
            mu: 0.2, material: mat, pfKind: .at2, damageLaw: wuLaw,
            gc: 0.25, ell: 0.05, kRes: 1e-6, kFound: 1.0, e0: (1.0, 0.0, 0.0)
        )
        #expect(wuStateSub.isBelowAT1Threshold)
        #expect(PhaseFieldStabilityAnalyzer.findMinSchur(state: wuStateSub, qMin: 0.1, qMax: 10.0).schurMin > 0.0)
        #expect(PhaseFieldStabilityAnalyzer.evalUnilateralConicMin(state: wuStateSub, hasFinite: false, safeEll: 0.05, lambdaRef: 1.0, thetaRef: 0.0).lambdaCone > 0.0)

        // 5. Singular & negative custom formulas rejected as invalid and non-GPU
        let singularCfg = PhaseFieldDamageLawConfig(
            kind: .custom,
            customGFormula: "(1 - a) / a",
            customWMode: .customFormula,
            customWFormula: "-a"
        )
        let badLaw = CompiledDamageLaw.resolve(config: singularCfg, pfKind: .at2, youngE: 1.0, gc: 0.25, ell: 0.05)
        let badVal = badLaw.validate(youngE: 1.0, gc: 0.25, ell: 0.05)
        #expect(!badLaw.supportsMetalGPU)
        #expect(!badVal.isValid && !badVal.errors.isEmpty)

        // 6. fieldSnapshot2D von Mises stress uses damageLaw.evalG(a) instead of hardcoded (1-a)^2
        let m3WuSnap = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, damageLawConfig: wuCfg,
            gc: 0.25, ell: 0.06, kRes: 1e-6, lam2: .infinity, mesh: mesh
        )
        var zSnap = [Double](repeating: 0.0, count: m3WuSnap.mesh.nFree)
        for nd in 0..<m3WuSnap.mesh.nNodes {
            zSnap[m3WuSnap.mesh.alphaNodeToCoupled[nd]] = 0.25
        }
        let m3QuadSnap = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, damageLawConfig: .standardQuadratic,
            gc: 0.25, ell: 0.06, kRes: 1e-6, lam2: .infinity, mesh: mesh
        )
        let snapWu = m3WuSnap.fieldSnapshot2D(zFree: zSnap, mu: 0.5)
        let snapQuad = m3QuadSnap.fieldSnapshot2D(zFree: zSnap, mu: 0.5)
        let gWu025 = m3WuSnap.damageLaw.evalG(0.25).v + m3WuSnap.kRes
        let gQuad025 = (1.0 - 0.25) * (1.0 - 0.25) + m3WuSnap.kRes
        #expect(abs(gWu025 - gQuad025) > 0.05)
        if let vmWu = snapWu.vonMises, let vmQ = snapQuad.vonMises, !vmWu.isEmpty, !vmQ.isEmpty {
            #expect(vmWu[0] > 0.0 && vmQ[0] > 0.0)
            #expect(abs((vmWu[0] / vmQ[0]) - (gWu025 / gQuad025)) < 1e-10)
        } else {
            Issue.record("Expected non-nil vonMises arrays on fieldSnapshot2D")
        }
    }
}
