import Foundation
import Testing
@testable import VarContCore

@Suite("Projected Trust-Region Newton-CG (TRON)")
struct PhaseFieldNewtonTRTests {

    private func pseudoRandVec(count: Int, seed: UInt64) -> [Double] {
        var s = seed == 0 ? 0x9E3779B97F4A7C15 : seed
        var out = [Double](repeating: 0.0, count: count)
        for i in 0..<count {
            s &+= 0x9E3779B97F4A7C15
            var z = s
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z = z ^ (z >> 31)
            let u = Double(z >> 11) * (1.0 / Double(1 << 53))
            out[i] = 2.0 * u - 1.0
        }
        return out
    }

    private func dot(_ a: [Double], _ b: [Double]) -> Double {
        var s = 0.0
        for i in 0..<a.count { s += a[i] * b[i] }
        return s
    }

    private func norm2(_ a: [Double]) -> Double {
        sqrt(max(0.0, dot(a, a)))
    }

    private func maxRelDiff(_ a: [Double], _ b: [Double]) -> Double {
        var maxErr = 0.0
        var maxRef = 1.0
        for i in 0..<a.count {
            maxErr = max(maxErr, abs(a[i] - b[i]))
            maxRef = max(maxRef, abs(b[i]))
        }
        return maxErr / maxRef
    }

    private func makeInteriorState3DOF(_ model: PhaseFieldFracture2DModel, seed: UInt64, aMin: Double = 0.15, aMax: Double = 0.70) -> [Double] {
        let raw = pseudoRandVec(count: model.mesh.nFree, seed: seed)
        var z = raw
        for iu in 0..<model.mesh.nFreeU {
            z[model.mesh.uSubToCoupled[iu]] *= 0.015
        }
        for nd in 0..<model.mesh.nNodes {
            let da = model.mesh.alphaNodeToCoupled[nd]
            z[da] = aMin + (aMax - aMin) * (0.5 + 0.5 * raw[da])
        }
        return z
    }

    private func makeInteriorState5DOF(_ model: BilayerFracture2DModel, seed: UInt64) -> [Double] {
        let raw = pseudoRandVec(count: model.nFreeDOFs, seed: seed)
        var z = raw
        for iu in 0..<model.film.mesh.nFreeU {
            z[model.film.mesh.uSubToCoupled[iu]] *= 0.015
        }
        for iu in 0..<model.subMesh.nFreeU {
            z[model.nFilmDOFs + iu] *= 0.015
        }
        for nd in 0..<model.film.mesh.nNodes {
            let da = model.film.mesh.alphaNodeToCoupled[nd]
            z[da] = 0.15 + 0.55 * (0.5 + 0.5 * raw[da])
        }
        return z
    }

    // MARK: - 1. Exact Block-Sparse Monolithic Hessian Parity, Symmetry & FD Directional Derivative

    @Test func testExactMonolithicHessianParity3DOF() throws {
        let matIso = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let matAmor = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .amor)
        let matMiehe = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)

        var wuCfg = PhaseFieldDamageLawConfig.standardQuadratic
        wuCfg.kind = .wuPFCZM
        wuCfg.wuSigmaC = 0.85

        var customNegCfg = PhaseFieldDamageLawConfig.standardQuadratic
        customNegCfg.kind = .custom
        customNegCfg.customGFormula = "(1 - a)^2 - 0.1 * a * (1 - a)"
        customNegCfg.customWMode = .wuQuadratic

        let q1Per = QuadMesh2D(nx: 5, ny: 5, lx: 1.2, ly: 1.0, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let q1Dir = QuadMesh2D(nx: 4, ny: 4, lx: 1.0, ly: 1.0, bcX: .dirichlet, bcY: .dirichlet, pinRigidModes: false)
        let triMesh = TriangularMesher2D.buildPlainRect(
            nx: 5, ny: 4, lx: 1.0, ly: 0.8, bcX: .dirichlet, bcY: .dirichlet,
            refinementRatio: 1.4, pinRigidModes: false
        ).mesh

        let cases: [(name: String, model: PhaseFieldFracture2DModel, mu: Double, unpinnedRigid: Bool)] = [
            ("Q1 Periodic AT1 Unpinned", PhaseFieldFracture2DModel(
                material: matIso, pfKind: .at1, gc: 0.4, ell: 0.14, kRes: 1e-5, lam2: .infinity,
                irreversible: true, loadingKind: .equibiaxial, mesh: q1Per
            ), 0.85, true),
            ("Q1 Periodic Amor Compression", PhaseFieldFracture2DModel(
                material: matAmor, pfKind: .at1, gc: 0.4, ell: 0.14, kRes: 1e-5, lam2: 0.6,
                irreversible: true, loadingKind: .pureShear, mesh: q1Per
            ), -0.65, false),
            ("Q1 Dirichlet Miehe AT2", PhaseFieldFracture2DModel(
                material: matMiehe, pfKind: .at2, gc: 0.5, ell: 0.15, kRes: 1e-5, lam2: 0.7,
                irreversible: false, loadingKind: .equibiaxial, mesh: q1Dir
            ), 0.90, false),
            ("Q1 Dirichlet Plastic Winkler", PhaseFieldFracture2DModel(
                material: matIso, pfKind: .at2, gc: 0.5, ell: 0.15, kRes: 1e-5, lam2: 0.5,
                substratePlasticity: .elastoplastic, substrateYieldStress: 0.004, substrateHardeningH: 0.05,
                irreversible: true, loadingKind: .uniaxialStrain, mesh: q1Dir
            ), 0.80, false),
            ("Q1 Dirichlet Wu PF-CZM", PhaseFieldFracture2DModel(
                material: matIso, pfKind: .at1, damageLawConfig: wuCfg, gc: 0.5, ell: 0.15, kRes: 1e-5, lam2: 0.8,
                irreversible: true, loadingKind: .equibiaxial, mesh: q1Dir
            ), 0.75, false),
            ("Q1 Dirichlet Custom Non-Quadratic", PhaseFieldFracture2DModel(
                material: matIso, pfKind: .at2, damageLawConfig: customNegCfg, gc: 0.5, ell: 0.15, kRes: 1e-5, lam2: 0.8,
                irreversible: true, loadingKind: .equibiaxial, mesh: q1Dir
            ), 0.80, false),
            ("P1 Tri Dirichlet AT2", PhaseFieldFracture2DModel(
                material: matIso, pfKind: .at2, gc: 0.5, ell: 0.12, kRes: 1e-5, lam2: 0.8,
                irreversible: false, loadingKind: .uniaxialStrain, mesh: triMesh
            ), 0.70, false)
        ]

        for (idx, tc) in cases.enumerated() {
            let m = tc.model
            let z = makeInteriorState3DOF(m, seed: UInt64(100 + idx * 17))
            let subHist: SubstratePlasticHistory? = m.usesPlasticSubstrateHistory ? m.makeZeroSubstrateHistory() : nil
            let pat = m.buildCouplingKuaPattern()
            let blocks = m.assembleMonolithicHessianAndSPDBlocks(
                zFree: z, mu: tc.mu, substrateHistory: subHist, kuaPattern: pat
            )
            let hess = PhaseFieldNewtonTRSolver.ExactMonolithicHessian3DOF(
                mesh: m.mesh, kU: blocks.kU, kUA: blocks.kUA, hAlpha: blocks.hAlpha
            )

            let st = m.evalState(wFree: z, mu: tc.mu, needJac: true, substrateHistory: subHist)
            guard case .sparse(let kFull) = st.stiffness else {
                Issue.record("\(tc.name): expected sparse stiffness")
                continue
            }

            let v = pseudoRandVec(count: m.mesh.nFree, seed: UInt64(900 + idx))
            let w = pseudoRandVec(count: m.mesh.nFree, seed: UInt64(950 + idx))
            let hv = hess.matVec(v)
            let hw = hess.matVec(w)
            let kv = kFull.matVec(v)

            let relMatVecErr = maxRelDiff(hv, kv)
            #expect(relMatVecErr <= 1e-12, "\(tc.name): H*v mismatch \(relMatVecErr)")

            let symErr = abs(dot(w, hv) - dot(v, hw)) / max(1.0, abs(dot(w, hv)))
            #expect(symErr <= 1e-14, "\(tc.name): symmetry error \(symErr)")

            // Unpinned rigid-mode case: exact kU must be unshifted, while kUSPD MUST carry diagonal shift
            if tc.unpinnedRigid {
                var maxDiagDiff = 0.0
                for d in 0..<m.mesh.nFreeU {
                    maxDiagDiff = max(maxDiagDiff, abs(blocks.kUSPD.diagonal(d) - blocks.kU.diagonal(d)))
                }
                #expect(maxDiagDiff > 0.0, "\(tc.name): expected rigid-mode shift strictly on kUSPD")
                let cholSPD = SparseCholeskyFactor(matrix: blocks.kUSPD)
                #expect(cholSPD.isCholeskyActive, "\(tc.name): kUSPD must factor with Cholesky")
            }

            // Central FD directional derivative check on gradient
            let eps = 1e-6
            let vScale = eps / max(1.0, norm2(v))
            let vStep = v.map { $0 * vScale }
            let zPlus = zip(z, vStep).map(+)
            let zMinus = zip(z, vStep).map(-)
            let evP = m.evalEnergyAndGradient(zFree: zPlus, mu: tc.mu, substrateHistory: subHist, computeDiagnostics: false)
            let evM = m.evalEnergyAndGradient(zFree: zMinus, mu: tc.mu, substrateHistory: subHist, computeDiagnostics: false)
            var fdHv = [Double](repeating: 0.0, count: m.mesh.nFree)
            for i in 0..<m.mesh.nFree { fdHv[i] = (evP.gradient[i] - evM.gradient[i]) / (2.0 * vScale) }
            let fdErr = maxRelDiff(hv, fdHv)
            #expect(fdErr <= 1e-5, "\(tc.name): FD derivative error \(fdErr)")
        }
    }

    @Test func testExactMonolithicHessianParity5DOFBilayer() throws {
        let matIso = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        var wuCfg = PhaseFieldDamageLawConfig.standardQuadratic
        wuCfg.kind = .wuPFCZM
        wuCfg.wuSigmaC = 0.85

        // Conformal J2 plastic bilayer (unpinned? substrate pins rigid modes; also test exact tangent without floor)
        let biPlastic = BilayerFracture2DModel(
            material: matIso, pfKind: .at1, damageLawConfig: wuCfg, gc: 0.5, ell: 0.14, kRes: 1e-5, lam2: 0.6,
            interfacePlasticity: .elastoplastic, interfaceYieldStress: 0.005, interfaceHardeningH: 0.05,
            substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.8, poissonNu: 0.3, yieldStress: 0.015, hardeningH: 0.08, thicknessRatio: 2.0),
            irreversible: true, loadingKind: .equibiaxial,
            nx: 4, ny: 4, lx: 1.0, ly: 1.0, bcX: .dirichlet, bcY: .dirichlet
        )
        let biElastic = BilayerFracture2DModel(
            material: matIso, pfKind: .at2, gc: 0.5, ell: 0.14, kRes: 1e-5, lam2: 0.5,
            interfacePlasticity: .linearElastic,
            substrate: J2SubstrateMaterial2D(law: .linearElastic, youngE: 0.8, poissonNu: 0.3, thicknessRatio: 2.0),
            irreversible: false, loadingKind: .equibiaxial,
            nx: 4, ny: 4, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic
        )

        for (idx, m) in [biPlastic, biElastic].enumerated() {
            let z = makeInteriorState5DOF(m, seed: UInt64(1200 + idx * 31))
            let subHist = m.hasPlasticContinuumSubstrate ? m.makeZeroSubstratePlasticHistory() : J2PlasticHistory2D.zero(nGaussPoints: 0)
            let intHist = m.usesPlasticSubstrateHistory ? m.makeZeroInterfaceSlipHistory() : nil
            let mu = 0.82
            let pat = m.film.buildCouplingKuaPattern()
            let blocks = m.assembleMonolithicHessianAndSPDBlocks(
                zFree: z, mu: mu, subPlasticHistory: subHist, intSlipHistory: intHist, kuaPattern: pat
            )
            let hess = PhaseFieldNewtonTRSolver.ExactMonolithicHessian5DOF(
                filmMesh: m.film.mesh, subMesh: m.subMesh, nFilm: m.nFilmDOFs, nFree: m.nFreeDOFs,
                kMech: blocks.kMech, kUA: blocks.kUA, hAlpha: blocks.hAlpha
            )

            let st = m.evalState(wFree: z, mu: mu, needJac: true, subPlasticHistory: subHist, intSlipHistory: intHist)
            guard case .sparse(let kFull) = st.stiffness else {
                Issue.record("Expected sparse stiffness on bilayer")
                continue
            }
            let v = pseudoRandVec(count: m.nFreeDOFs, seed: UInt64(1300 + idx))
            let w = pseudoRandVec(count: m.nFreeDOFs, seed: UInt64(1350 + idx))
            let hv = hess.matVec(v)
            let hw = hess.matVec(w)
            let kv = kFull.matVec(v)

            #expect(maxRelDiff(hv, kv) <= 1e-12, "5-DOF H*v mismatch")
            let symErr = abs(dot(w, hv) - dot(v, hw)) / max(1.0, abs(dot(w, hv)))
            #expect(symErr <= 1e-14, "5-DOF symmetry error \(symErr)")

            let eps = 1e-6
            let vScale = eps / max(1.0, norm2(v))
            let vStep = v.map { $0 * vScale }
            let evP = m.evalEnergyAndGradient(zFree: zip(z, vStep).map(+), mu: mu, subPlasticHistory: subHist, intSlipHistory: intHist, computeDiagnostics: false)
            let evM = m.evalEnergyAndGradient(zFree: zip(z, vStep).map(-), mu: mu, subPlasticHistory: subHist, intSlipHistory: intHist, computeDiagnostics: false)
            var fdHv = [Double](repeating: 0.0, count: m.nFreeDOFs)
            for i in 0..<m.nFreeDOFs { fdHv[i] = (evP.gradient[i] - evM.gradient[i]) / (2.0 * vScale) }
            #expect(maxRelDiff(hv, fdHv) <= 1e-5, "5-DOF FD derivative error")
        }
    }

    // MARK: - 2. TRON Building Blocks (dcauchy, dtrpcg negative-curvature escape, dprsrch, active-set SPD)

    @Test func testActiveSetPreconditionersAndTRONBlocks() throws {
        let matIso = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        // 8x8 structured Q1 periodic T^2 (eligible for GMG with gmgMinNodes: 1)
        let mesh = QuadMesh2D(nx: 8, ny: 8, lx: 1.2, ly: 1.2, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let model = PhaseFieldFracture2DModel(
            material: matIso, pfKind: .at1, gc: 0.5, ell: 0.12, kRes: 1e-5, lam2: 0.4,
            irreversible: true, loadingKind: .equibiaxial, mesh: mesh
        )
        let z = makeInteriorState3DOF(model, seed: 2026, aMin: 0.0, aMax: 0.8)
        let mu = 1.05
        let ev = model.evalEnergyAndGradient(zFree: z, mu: mu, computeDiagnostics: false)
        #expect(ev.valid)

        var alphaLower = [Double](repeating: 0.0, count: mesh.nNodes)
        var activeMask = [Bool](repeating: false, count: mesh.nNodes)
        for nd in 0..<mesh.nNodes {
            let da = mesh.alphaNodeToCoupled[nd]
            if nd % 3 == 0 {
                alphaLower[nd] = min(0.9, max(0.0, z[da]))
                activeMask[nd] = true
            }
        }

        // Verify SPD symmetry of M_F^-1 across all 4 preconditioner kinds (incl. Coupled LDU & GMG)
        let g1 = pseudoRandVec(count: mesh.nFree, seed: 3001)
        let g2 = pseudoRandVec(count: mesh.nFree, seed: 3002)
        for kind in PhaseFieldPreconditionerKind.allCases {
            let opts = PhaseFieldLBFGSOptions(
                muMin: 0.8, muMax: 1.1, nLoadSteps: 4, preconditioner: kind, gmgMinNodes: 1
            )
            let ctx = PhaseFieldNewtonTRSolver.TRONRunContext3DOF(model: model, muRef: mu, options: opts)
            let blocks = model.assembleMonolithicHessianAndSPDBlocks(zFree: z, mu: mu, kuaPattern: ctx.kuaPattern)
            let pc = PhaseFieldNewtonTRSolver.ActiveSetPreconditioner3DOF(
                model: model, blocks: blocks, zRef: z, muRef: mu,
                substrateHistory: nil, options: opts, context: ctx
            )
            if kind == .geometricMultigrid {
                #expect(pc.usedGMG == true, "8x8 structured Q1 with gmgMinNodes=1 must activate GMG")
            }

            var r1 = g1, r2 = g2
            for nd in 0..<mesh.nNodes where activeMask[nd] {
                r1[mesh.alphaNodeToCoupled[nd]] = 0.0
                r2[mesh.alphaNodeToCoupled[nd]] = 0.0
            }
            let x1 = pc.applyInverseFree(r1, activeAlpha: activeMask)
            let x2 = pc.applyInverseFree(r2, activeAlpha: activeMask)
            let symErr = abs(dot(r1, x2) - dot(r2, x1)) / max(1.0, abs(dot(r1, x2)))
            #expect(symErr <= 1e-11, "\(kind.rawValue): M_F^-1 not symmetric (\(symErr))")
            #expect(dot(r1, x1) > 0.0, "\(kind.rawValue): M_F^-1 not positive definite")
            for nd in 0..<mesh.nNodes where activeMask[nd] {
                #expect(x1[mesh.alphaNodeToCoupled[nd]] == 0.0)
            }

            // Test dcauchy descent + dprsrch strict box feasibility
            let hess = PhaseFieldNewtonTRSolver.ExactMonolithicHessian3DOF(
                mesh: mesh, kU: blocks.kU, kUA: blocks.kUA, hAlpha: blocks.hAlpha
            )
            let dC = PhaseFieldNewtonTRSolver.computeCauchyDirection(
                g: ev.gradient, filmMesh: mesh, subMesh: nil, nFilm: mesh.nFree, precond: pc
            )
            let delta = 0.5
            let cauchy = PhaseFieldNewtonTRSolver.computeGeneralizedCauchyPoint(
                z: z, g: ev.gradient, dC: dC, filmMesh: mesh,
                alphaLower: alphaLower, delta: delta, hessian: hess, precond: pc
            )
            #expect(cauchy.qC <= 0.0, "\(kind.rawValue): Cauchy point must not increase quadratic model")
            #expect(cauchy.sCNorm <= delta * (1.0 + 1e-10))

            var activeC = [Bool](repeating: false, count: mesh.nNodes)
            for nd in 0..<mesh.nNodes {
                let aC = cauchy.xC[mesh.alphaNodeToCoupled[nd]]
                if aC <= alphaLower[nd] + 1e-14 || aC >= 1.0 - 1e-14 { activeC[nd] = true }
            }
            var gC = ev.gradient
            for i in 0..<mesh.nFree { gC[i] += cauchy.HsC[i] }
            let deltaCG = sqrt(max(0.0, delta * delta - cauchy.sCNorm * cauchy.sCNorm))
            let cgRes = PhaseFieldNewtonTRSolver.solveSteihaugTointCG(
                gC: gC, activeC: activeC, filmMesh: mesh,
                deltaCG: deltaCG, deltaTotal: delta, projGradNorm: 1.0,
                gradTol: 1e-6, maxCGIters: 40, hessian: hess, precond: pc
            )
            let ps = PhaseFieldNewtonTRSolver.projectedSearch(
                z: z, g: ev.gradient, xC: cauchy.xC, sC: cauchy.sC, qC: cauchy.qC,
                p: cgRes.p, filmMesh: mesh, alphaLower: alphaLower, hessian: hess, precond: pc
            )
            #expect(ps.qTrial <= cauchy.qC + 1e-14)
            for nd in 0..<mesh.nNodes {
                let aT = ps.xTrial[mesh.alphaNodeToCoupled[nd]]
                #expect(aT >= alphaLower[nd] && aT <= 1.0)
            }
        }
    }

    @Test func testSteihaugNegativeCurvatureEscape() throws {
        // Construct a synthetic 1-DOF damage negative-curvature Hessian (d^T H d < 0)
        // and verify dtrpcg immediately hits the trust-region boundary along a descent direction.
        let matIso = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let mesh = QuadMesh2D(nx: 4, ny: 4, lx: 1.0, ly: 1.0, bcX: .dirichlet, bcY: .dirichlet, pinRigidModes: false)
        let model = PhaseFieldFracture2DModel(
            material: matIso, pfKind: .at2, gc: 0.5, ell: 0.2, kRes: 1e-5, lam2: 0.5,
            irreversible: false, loadingKind: .equibiaxial, mesh: mesh
        )
        let ctx = PhaseFieldNewtonTRSolver.TRONRunContext3DOF(
            model: model, muRef: 0.5, options: PhaseFieldLBFGSOptions(preconditioner: .adaptiveBlockSPD)
        )
        let z0 = [Double](repeating: 0.0, count: mesh.nFree)
        var blocks = model.assembleMonolithicHessianAndSPDBlocks(zFree: z0, mu: 0.5, kuaPattern: ctx.kuaPattern)
        // Negate exact H_alpha to guarantee strong negative curvature on the damage block
        let negHAlpha = SparseSymmetricCSC(pattern: blocks.hAlpha.pattern, values: blocks.hAlpha.values.map { -$0 })
        let zeroKUA = SparseRectangularCSC(pattern: blocks.kUA.pattern, values: [Double](repeating: 0.0, count: blocks.kUA.pattern.nnz))
        blocks = PhaseFieldFracture2DModel.MonolithicHessianAndSPDBlocks3DOF(
            kU: blocks.kU, kUSPD: blocks.kUSPD, kUA: zeroKUA, hAlpha: negHAlpha, hAlphaSPD: blocks.hAlphaSPD
        )
        let hess = PhaseFieldNewtonTRSolver.ExactMonolithicHessian3DOF(
            mesh: mesh, kU: blocks.kU, kUA: zeroKUA, hAlpha: negHAlpha
        )
        let pc = PhaseFieldNewtonTRSolver.ActiveSetPreconditioner3DOF(
            model: model, blocks: blocks, zRef: z0, muRef: 0.5,
            substrateHistory: nil, options: PhaseFieldLBFGSOptions(preconditioner: .adaptiveBlockSPD), context: ctx
        )
        var gC = [Double](repeating: 0.0, count: mesh.nFree)
        for nd in 0..<mesh.nNodes { gC[mesh.alphaNodeToCoupled[nd]] = -0.1 }
        let activeC = [Bool](repeating: false, count: mesh.nNodes)
        let cgRes = PhaseFieldNewtonTRSolver.solveSteihaugTointCG(
            gC: gC, activeC: activeC, filmMesh: mesh,
            deltaCG: 0.5, deltaTotal: 0.5, projGradNorm: 1.0,
            gradTol: 1e-6, maxCGIters: 20, hessian: hess, precond: pc
        )
        #expect(cgRes.hitBoundary == true, "Negative curvature must trigger TR boundary exit")
        #expect(cgRes.cgIters == 1, "Pure negative curvature on iter 1 must exit immediately")
        #expect(dot(gC, cgRes.p) < 0.0, "Negative-curvature escape step must be downhill")
    }

    // MARK: - 3. End-to-End 3-DOF & 5-DOF TRON vs L-BFGS Parity

    @Test func testTRON3DOFParityAcrossPreconditionersAndModels() throws {
        let matIso = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let meshPer = QuadMesh2D(nx: 12, ny: 12, lx: 1.4, ly: 1.4, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let modelAT1 = PhaseFieldFracture2DModel(
            material: matIso, pfKind: .at1, gc: 0.5, ell: 0.12, kRes: 1e-6, lam2: 0.4,
            irreversible: true, loadingKind: .equibiaxial, mesh: meshPer
        )

        let lbfgsOpts = PhaseFieldLBFGSOptions(
            muMin: 0.85, muMax: 1.15, nLoadSteps: 8,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 30, maxLBFGSIters: 600, maxStepIters: 6000, gradTol: 1e-5,
            noiseAmplitude: 0.01, noiseSeed: 42
        )
        let (lbfgsTree, lbfgsStats) = PhaseFieldLBFGSSolver.runQuasiStatic(model: modelAT1, options: lbfgsOpts)
        let lastLBFGS = try #require(lbfgsTree.branches.first?.points.last)

        for kind in PhaseFieldPreconditionerKind.allCases {
            var tronOpts = lbfgsOpts
            tronOpts.preconditioner = kind
            tronOpts.tronMaxNewtonIters = 120
            tronOpts.tronMaxCGIters = 80
            tronOpts.gmgMinNodes = (kind == .geometricMultigrid) ? 1 : nil
            let (tronTree, tronStats) = PhaseFieldNewtonTRSolver.runQuasiStatic(model: modelAT1, options: tronOpts)
            let lastTRON = try #require(tronTree.branches.first?.points.last)

            #expect(tronStats.usedNewtonTR == true)
            #expect(tronStats.maxConstraintViolation == 0.0)
            #expect(tronStats.unconvergedSteps == 0, "\(kind.rawValue): unconverged=\(tronStats.unconvergedSteps) maxG=\(tronStats.maxStepGradNorm)")
            #expect(tronStats.totalCGIters > 0 || tronStats.totalLBFGSIters == 0)
            if kind == .geometricMultigrid {
                #expect(tronStats.usedGeometricMultigrid == true)
                #expect(tronStats.preconditionerRefreshes > 0, "GMG must still count active-set cholA_F factorizations")
            }
            #expect(abs(lastTRON.energy - lastLBFGS.energy) < 0.05, "\(kind.rawValue): E_TRON=\(lastTRON.energy) E_LBFGS=\(lastLBFGS.energy)")
            print("[TRON 3-DOF 12x12 \(kind.rawValue)] N=\(tronStats.totalLBFGSIters) CG=\(tronStats.totalCGIters) fact=\(tronStats.preconditionerRefreshes) E=\(lastTRON.energy) aMax=\(lastTRON.extra.maxDamage) | LBFGS iters=\(lbfgsStats.totalLBFGSIters) E=\(lastLBFGS.energy)")
        }

        // Fixed-mu probe parity:
        // (a) With locked lower bound = converged state's own damage, stationary equilibrium stays put.
        let zProbe = lastLBFGS.w
        var lbLocked = [Double](repeating: 0.0, count: meshPer.nNodes)
        for nd in 0..<meshPer.nNodes { lbLocked[nd] = min(1.0, max(0.0, zProbe[meshPer.alphaNodeToCoupled[nd]])) }
        let probeLocked = PhaseFieldNewtonTRSolver.probeFixedMuTRON(
            model: modelAT1, mu: lastLBFGS.mu, zInit: zProbe, alphaLower: lbLocked,
            options: PhaseFieldLBFGSOptions(preconditioner: .coupledLDU, gradTol: 1e-5)
        )
        #expect(probeLocked.converged == true)
        #expect(abs(probeLocked.energy - lastLBFGS.energy) < 1e-5)
        // (b) With relaxed lower bound = 0, TRON must converge to energy <= starting energy.
        let lbZero = [Double](repeating: 0.0, count: meshPer.nNodes)
        let probeRelax = PhaseFieldNewtonTRSolver.probeFixedMuTRON(
            model: modelAT1, mu: lastLBFGS.mu, zInit: zProbe, alphaLower: lbZero,
            options: PhaseFieldLBFGSOptions(preconditioner: .coupledLDU, gradTol: 1e-5)
        )
        #expect(probeRelax.converged == true)
        #expect(probeRelax.energy <= lastLBFGS.energy + 1e-6, "probeRelax E=\(probeRelax.energy) > LBFGS E=\(lastLBFGS.energy)")

        // P1 Tri + Wu PF-CZM + Adaptive Δμ
        let triMesh = TriangularMesher2D.buildPlainRect(
            nx: 8, ny: 6, lx: 1.0, ly: 0.8, bcX: .dirichlet, bcY: .dirichlet,
            refinementRatio: 1.3, pinRigidModes: false
        ).mesh
        var wuCfg = PhaseFieldDamageLawConfig.standardQuadratic
        wuCfg.kind = .wuPFCZM
        wuCfg.wuSigmaC = 0.85
        let modelTriWu = PhaseFieldFracture2DModel(
            material: matIso, pfKind: .at1, damageLawConfig: wuCfg, gc: 0.5, ell: 0.14, kRes: 1e-5, lam2: 0.6,
            irreversible: true, loadingKind: .equibiaxial, mesh: triMesh
        )
        let triOpts = PhaseFieldLBFGSOptions(
            muMin: 0.2, muMax: 0.9, nLoadSteps: 6, preconditioner: .coupledLDU,
            gradTol: 1e-5, adaptiveLoadStepping: true, useNewtonTR: true
        )
        let (triTree, triStats) = PhaseFieldNewtonTRSolver.runQuasiStatic(model: modelTriWu, options: triOpts)
        #expect(triStats.unconvergedSteps == 0)
        #expect(triStats.maxConstraintViolation == 0.0)
        #expect((triTree.branches.first?.points.count ?? 0) >= 6)
    }

    @Test func testTRON5DOFBilayerJ2AndProbe() throws {
        let matIso = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let bilayer = BilayerFracture2DModel(
            material: matIso, pfKind: .at1, gc: 0.5, ell: 0.14, kRes: 1e-5, lam2: 0.5,
            interfacePlasticity: .elastoplastic, interfaceYieldStress: 0.01, interfaceHardeningH: 0.05,
            substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.8, poissonNu: 0.3, yieldStress: 0.02, hardeningH: 0.08, thicknessRatio: 2.0),
            irreversible: true, loadingKind: .equibiaxial,
            nx: 6, ny: 6, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic
        )
        let opts = PhaseFieldLBFGSOptions(
            muMin: 0.3, muMax: 1.05, nLoadSteps: 6, preconditioner: .coupledLDU,
            gradTol: 1e-5, noiseAmplitude: 0.01, noiseSeed: 42, useNewtonTR: true
        )
        let (treeTRON, statsTRON) = PhaseFieldNewtonTRSolver.runBilayerQuasiStatic(model: bilayer, options: opts)
        var lbfgsOpts = opts
        lbfgsOpts.useNewtonTR = false
        lbfgsOpts.backend = .nativeSwift
        lbfgsOpts.historyM = 30
        lbfgsOpts.maxStepIters = 5000
        let (treeLBFGS, _) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(model: bilayer, options: lbfgsOpts)

        let lastTRON = try #require(treeTRON.branches.first?.points.last)
        let lastLBFGS = try #require(treeLBFGS.branches.first?.points.last)
        #expect(statsTRON.usedNewtonTR == true)
        #expect(statsTRON.maxConstraintViolation == 0.0)
        #expect(statsTRON.unconvergedSteps == 0)
        #expect(abs(lastTRON.energy - lastLBFGS.energy) < 0.05)

        let lbZero = [Double](repeating: 0.0, count: bilayer.film.mesh.nNodes)
        let probe = PhaseFieldNewtonTRSolver.probeBilayerFixedMuTRON(
            model: bilayer, mu: lastTRON.mu, zInit: lastTRON.w, alphaLower: lbZero,
            options: PhaseFieldLBFGSOptions(preconditioner: .adaptiveBlockSPD, gradTol: 1e-5)
        )
        #expect(probe.converged == true)
    }

    @Test func testTRONGPUParityAndAlg3Escape() throws {
        let matIso = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        // 1. CPU vs GPU parity on TRON (if Metal available)
        if MetalComputeSupport.isAvailable {
            let mesh = QuadMesh2D(nx: 16, ny: 16, lx: 1.6, ly: 1.6, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
            let model = PhaseFieldFracture2DModel(
                material: matIso, pfKind: .at1, gc: 0.5, ell: 0.12, kRes: 1e-6, lam2: 0.35,
                irreversible: true, loadingKind: .equibiaxial, mesh: mesh
            )
            let baseOpts = PhaseFieldLBFGSOptions(
                muMin: 0.85, muMax: 1.10, nLoadSteps: 6, preconditioner: .coupledLDU,
                gradTol: 1e-5, noiseAmplitude: 0.01, noiseSeed: 42,
                useGPUAcceleration: false, gpuMinElements: 1, useNewtonTR: true
            )
            var gpuOpts = baseOpts
            gpuOpts.useGPUAcceleration = true
            let (tCPU, sCPU) = PhaseFieldNewtonTRSolver.runQuasiStatic(model: model, options: baseOpts)
            let (tGPU, sGPU) = PhaseFieldNewtonTRSolver.runQuasiStatic(model: model, options: gpuOpts)
            let lastCPU = try #require(tCPU.branches.first?.points.last)
            let lastGPU = try #require(tGPU.branches.first?.points.last)
            #expect(sGPU.usedGPUAcceleration == true)
            #expect(sCPU.unconvergedSteps == 0 && sGPU.unconvergedSteps == 0)
            #expect(abs(lastCPU.energy - lastGPU.energy) < 1e-5)
        }

        // 2. Algorithm 3 incremental stability escape works seamlessly under TRON
        let escMesh = QuadMesh2D(nx: 10, ny: 10, lx: 1.2, ly: 1.2, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let escModel = PhaseFieldFracture2DModel(
            material: matIso, pfKind: .at1, gc: 0.5, ell: 0.12, kRes: 1e-6, lam2: 0.4,
            irreversible: true, loadingKind: .equibiaxial, mesh: escMesh
        )
        let escOpts = PhaseFieldLBFGSOptions(
            muMin: 0.85, muMax: 1.12, nLoadSteps: 6, preconditioner: .adaptiveBlockSPD,
            gradTol: 1e-5, noiseAmplitude: 0.01, noiseSeed: 42,
            computeStability: true, enableAlgorithm3Escape: true, useNewtonTR: true
        )
        let (escTree, escStats) = PhaseFieldNewtonTRSolver.runQuasiStatic(model: escModel, options: escOpts)
        #expect(escStats.usedNewtonTR == true)
        #expect(escStats.maxConstraintViolation == 0.0)
        #expect((escTree.branches.first?.points.count ?? 0) >= 6)
    }
}
