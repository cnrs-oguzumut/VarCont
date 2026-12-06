import Foundation
import Testing
@testable import VarContCore

@Suite("VarCont MTM Shifted-Cholesky 2D L-BFGS Stability Monitor Suite")
struct CholeskyShiftStabilityTests {

    @Test("lowestSparseEigenpairsCholeskyShift matches LDLTTPP makeActiveSetBranchPoint on stable & unstable states")
    func testParityVsLDLTTPP() {
        // 1. Stable relaxed state on Dirichlet mesh + Periodic T^2 mesh
        for (bcX, bcY, name) in [
            (EdgeBC2D.dirichlet, EdgeBC2D.natural, "Dirichlet"),
            (EdgeBC2D.periodic, EdgeBC2D.periodic, "PeriodicT2")
        ] {
            let mesh = QuadMesh2D(
                nx: 12, ny: 8, lx: 1.0, ly: 0.6,
                bcX: bcX, bcY: bcY, pinRigidModes: !(bcX == .periodic && bcY == .periodic)
            )
            let model = PhaseFieldFracture2DModel(
                material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .amor),
                pfKind: .at2,
                gc: 0.25,
                ell: 0.08,
                kRes: 1e-6,
                lam2: 0.85,
                irreversible: false,
                loadingKind: .uniaxialStress,
                notchKind: .edgeNotch,
                mesh: mesh
            )

            // Stable equilibrium at mu = 0.25
            let zStable = model.homogeneousState(mu: 0.25)
            let stStable = model.evalState(wFree: zStable, mu: 0.25, needJac: true)
            #expect(stStable.valid)
            guard case .sparse(let kStable) = stStable.stiffness else {
                Issue.record("Missing sparse stiffness for \(name) stable check")
                continue
            }
            let fixedStable = [Bool](repeating: false, count: kStable.n)
            let bpRef = PhaseFieldSolvers.makeActiveSetBranchPoint(
                model: model, z: zStable, mu: 0.25, state: stStable, fixedMask: fixedStable,
                tMu: 1.0, computeH1: false, trackedEigsCount: 4
            )
            let fixedDiagStable = max(1e4, 1e2 * kStable.maxAbsDiagonal())
            let specStable = AccelerateLA.lowestSparseEigenpairsCholeskyShift(
                kStable, k: 6, fixedMask: fixedStable, fixedDiagCutoff: fixedDiagStable, computeVectors: true
            )
            #expect(specStable.converged)
            #expect(specStable.failedShifts == 0) // Stable state succeeds on 1st unpivoted Cholesky attempt
            #expect(specStable.nNeg == bpRef.nNeg)
            #expect(specStable.eigenvalues.count == 6)
            // Fundamental eigenvalue matches bpRef to < 1e-8
            #expect(abs(specStable.eigenvalues[0] - bpRef.lowestEigs[0]) < 1e-7)
            // Every returned eigenvector satisfies ||K v - lambda v|| < 1e-7 cleanly
            for j in 0..<specStable.eigenvalues.count {
                let lam = specStable.eigenvalues[j]
                let v = specStable.eigenvectors[j]
                let kv = kStable.matVec(v)
                var res2 = 0.0
                for idx in 0..<kv.count {
                    let d = kv[idx] - lam * v[idx]
                    res2 += d * d
                }
                #expect(sqrt(res2) < 1e-7)
            }
            if bcX == .periodic && bcY == .periodic {
                for j in 0..<min(4, min(specStable.eigenvalues.count, bpRef.lowestEigs.count)) {
                    #expect(abs(specStable.eigenvalues[j] - bpRef.lowestEigs[j]) < 1e-7)
                }
            }

            // Unstable post-bifurcation homogeneous AT2 state at mu = 1.6 (multiple negative modes)
            let zUnst = model.homogeneousState(mu: 1.6)
            let stUnst = model.evalState(wFree: zUnst, mu: 1.6, needJac: true)
            #expect(stUnst.valid)
            guard case .sparse(let kUnst) = stUnst.stiffness else {
                Issue.record("Missing sparse stiffness for \(name) unstable check")
                continue
            }
            let bpUnst = PhaseFieldSolvers.makeActiveSetBranchPoint(
                model: model, z: zUnst, mu: 1.6, state: stUnst, fixedMask: fixedStable,
                tMu: 1.0, computeH1: false, trackedEigsCount: 4
            )
            let fixedDiagUnst = max(1e4, 1e2 * kUnst.maxAbsDiagonal())
            let specUnst = AccelerateLA.lowestSparseEigenpairsCholeskyShift(
                kUnst, k: 6, fixedMask: fixedStable, fixedDiagCutoff: fixedDiagUnst, computeVectors: false
            )
            #expect(specUnst.converged)
            #expect(specUnst.failedShifts > 0)
            #expect(bpUnst.nNeg > 0)
            #expect(specUnst.nNeg == bpUnst.nNeg)
            for j in 0..<min(4, min(specUnst.eigenvalues.count, bpUnst.lowestEigs.count)) {
                #expect(abs(specUnst.eigenvalues[j] - bpUnst.lowestEigs[j]) < 1e-6)
            }
        }
    }

    @Test("2D Phase-Field L-BFGS evaluates stability cleanly above 3,600 DOFs (40x40 = 4,900+ DOFs)")
    func testLargeMeshAbove3600DOFs() {
        let mesh = QuadMesh2D(
            nx: 40, ny: 40, lx: 1.0, ly: 1.0, bcX: .dirichlet, bcY: .natural, pinRigidModes: false
        )
        #expect(mesh.nFree > 4_800) // Strictly above the old 3,600-DOF hard cap

        let model = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .amor),
            pfKind: .at1,
            gc: 0.15,
            ell: 0.04,
            kRes: 1e-6,
            lam2: 0.85,
            irreversible: true,
            loadingKind: .uniaxialStress,
            notchKind: .edgeNotch,
            mesh: mesh
        )
        let opts = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.9, nLoadSteps: 6,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 12, maxLBFGSIters: 180, gradTol: 5e-5, alMaxOuter: 5, alConstraintTol: 1e-4,
            noiseAmplitude: 0.0, noiseSeed: 1,
            computeStability: true
        )
        let (tree, _) = PhaseFieldLBFGSSolver.runQuasiStatic(model: model, options: opts)
        let pts = tree.branches[0].points
        #expect(pts.count == 7)
        // Step 0 and final step must be checked with finite kappaRaw and non-negative nNeg (not UNCHECKED -1)
        #expect(pts[0].nNeg >= 0 && pts[0].kappaRaw.isFinite && !pts[0].lowestEigs.isEmpty)
        #expect(pts.last!.nNeg >= 0 && pts.last!.kappaRaw.isFinite && !pts.last!.lowestEigs.isEmpty)
        let checkedCount = pts.filter { $0.nNeg >= 0 }.count
        #expect(checkedCount >= 3)
    }

    @Test("MTM adaptive monitor triggers retroactive evaluation before AT1 fracture jump")
    func testAdaptiveAndRetroactivePreJumpCheck() {
        let mesh = QuadMesh2D(
            nx: 20, ny: 12, lx: 1.0, ly: 0.6, bcX: .dirichlet, bcY: .natural, pinRigidModes: false
        )
        let model = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .amor),
            pfKind: .at1,
            gc: 0.10,
            ell: 0.05,
            kRes: 1e-6,
            lam2: .infinity,
            irreversible: true,
            loadingKind: .uniaxialStress,
            notchKind: .none,
            mesh: mesh
        )
        // Sparse grid stride every=5, retroDepth=3 over 20 steps so defect-free AT1 nucleation jump occurs between grid steps
        let opts = PhaseFieldLBFGSOptions(
            muMin: 0.4, muMax: 1.4, nLoadSteps: 20,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 12, maxLBFGSIters: 200, gradTol: 2e-5, alMaxOuter: 5, alConstraintTol: 1e-4,
            noiseAmplitude: 0.02, noiseSeed: 7,
            computeStability: true, stabilityEvery: 5, stabilityRetroDepth: 3
        )
        let (tree, _) = PhaseFieldLBFGSSolver.runQuasiStatic(model: model, options: opts)
        let pts = tree.branches[0].points
        #expect(pts.count == 21)

        // Find step where major crack jump happens (step-to-step maxDamage jump > 0.15)
        var jumpIdx: Int? = nil
        for i in 1..<pts.count {
            if pts[i].extra.maxDamage - pts[i - 1].extra.maxDamage > 0.15 {
                jumpIdx = i
                break
            }
        }
        #expect(jumpIdx != nil)
        if let j = jumpIdx {
            // Jump step itself AND at least the pre-jump step j-1 must be checked (even if j % 5 != 0)
            #expect(pts[j].nNeg >= 0 && pts[j].kappaRaw.isFinite)
            #expect(pts[j - 1].nNeg >= 0 && pts[j - 1].kappaRaw.isFinite)
        }
    }

    @Test("Bilayer 5-DOF coupled tangent FD exactness & shifted-Cholesky L-BFGS stability")
    func testBilayer5DOFTangentFDAndStability() {
        let subMat = J2SubstrateMaterial2D(
            law: .elastoplasticJ2, youngE: 0.35, poissonNu: 0.32, planeKind: .planeStress,
            yieldStress: 0.08, hardeningH: 0.04, thicknessRatio: 2.0
        )
        let model = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .amor),
            pfKind: .at2, gc: 0.12, ell: 0.08, kRes: 1e-6,
            lam2: 0.65, interfacePlasticity: .elastoplastic, interfaceYieldStress: 0.25, interfaceHardeningH: 0.05,
            substrate: subMat,
            irreversible: true, loadingKind: .equibiaxial, notchKind: .centerNotch,
            nx: 8, ny: 6, lx: 1.0, ly: 0.75, bcX: .dirichlet, bcY: .natural
        )

        var z = [Double](repeating: 0.0, count: model.nFreeDOFs)
        for i in 0..<model.nFreeDOFs {
            z[i] = 0.03 * sin(Double(i + 1) * 0.37)
        }
        for da in model.film.mesh.alphaNodeToCoupled {
            z[da] = 0.12 + 0.04 * cos(Double(da) * 0.29)
        }
        let mu = 0.45
        let pHist = model.makeZeroSubstratePlasticHistory()
        let iHist = model.makeZeroInterfaceSlipHistory()
        let kMatOpt = model.assembleCoupledTangent(zFree: z, mu: mu, subPlasticHistory: pHist, intSlipHistory: iHist)
        #expect(kMatOpt != nil)
        guard let kMat = kMatOpt else { return }

        var dir = [Double](repeating: 0.0, count: model.nFreeDOFs)
        for i in 0..<model.nFreeDOFs {
            dir[i] = cos(Double(i + 1) * 0.51)
        }
        let kv = kMat.matVec(dir)
        let h = 1e-6
        let gp = model.evalEnergyAndGradient(
            zFree: zip(z, dir).map { $0 + h * $1 }, mu: mu, subPlasticHistory: pHist, intSlipHistory: iHist
        )
        let gm = model.evalEnergyAndGradient(
            zFree: zip(z, dir).map { $0 - h * $1 }, mu: mu, subPlasticHistory: pHist, intSlipHistory: iHist
        )
        #expect(gp.valid && gm.valid)
        var maxErr = 0.0
        for i in 0..<model.nFreeDOFs {
            let fd = (gp.gradient[i] - gm.gradient[i]) / (2.0 * h)
            let err = abs(kv[i] - fd)
            if err > maxErr { maxErr = err }
        }
        #expect(maxErr < 1e-6)

        // End-to-end 5-DOF bilayer L-BFGS with computeStability enabled
        let opts = PhaseFieldLBFGSOptions(
            muMin: 0.0, muMax: 0.8, nLoadSteps: 6,
            backend: .nativeSwift, preconditioner: .adaptiveBlockSPD,
            historyM: 10, maxLBFGSIters: 160, gradTol: 5e-5, alMaxOuter: 5, alConstraintTol: 1e-4,
            noiseAmplitude: 0.0, noiseSeed: 1,
            computeStability: true
        )
        let (tree, _) = PhaseFieldLBFGSSolver.runBilayerQuasiStatic(model: model, options: opts)
        let pts = tree.branches[0].points
        #expect(pts.count == 7)
        #expect(pts.allSatisfy { $0.nNeg >= 0 && $0.kappaRaw.isFinite && !$0.lowestEigs.isEmpty })
    }

    @Test("Square periodic T^2 D4 high-multiplicity negative modes match LDLTTPP exactly")
    func testSquareT2HighMultiplicityNegativeModes() {
        let mesh = QuadMesh2D(
            nx: 12, ny: 12, lx: 0.9, ly: 0.9, bcX: .periodic, bcY: .periodic, pinRigidModes: true
        )
        let model = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .cubic, cubicTextureF: 0.5),
            pfKind: .at2, gc: 0.25, ell: 0.05, kRes: 1e-6, lam2: 0.85,
            irreversible: false, loadingKind: .equibiaxial, notchKind: .none, mesh: mesh
        )
        let mu = 1.65
        let z = model.homogeneousState(mu: mu)
        let st = model.evalState(wFree: z, mu: mu, needJac: true)
        #expect(st.valid)
        guard case .sparse(let kFull) = st.stiffness else {
            Issue.record("Missing sparse stiffness for square T^2 test")
            return
        }
        let fixedMask = [Bool](repeating: false, count: kFull.n)
        let bpRef = PhaseFieldSolvers.makeActiveSetBranchPoint(
            model: model, z: z, mu: mu, state: st, fixedMask: fixedMask,
            tMu: 1.0, computeH1: false, trackedEigsCount: 6
        )
        let fixedDiag = max(1e4, 1e2 * kFull.maxAbsDiagonal())
        let spec = AccelerateLA.lowestSparseEigenpairsCholeskyShift(
            kFull, k: 6, fixedMask: fixedMask, fixedDiagCutoff: fixedDiag, computeVectors: true
        )
        #expect(spec.converged)
        #expect(bpRef.nNeg >= 3)
        if bpRef.nNeg < 6 {
            #expect(spec.nNeg == bpRef.nNeg)
            #expect(!spec.nNegIsLowerBound)
        } else {
            #expect(spec.nNeg >= 6)
        }
        for j in 0..<min(4, min(spec.eigenvalues.count, bpRef.lowestEigs.count)) {
            #expect(abs(spec.eigenvalues[j] - bpRef.lowestEigs[j]) < 1e-6)
        }
    }

    @Test("Zero-failed-shift degenerate negatives, deflateModes, freeCount==0 & cancellation guard")
    func testCholeskyShiftEdgeCases() async {
        // 1. Diagonal matrix with scale ~ 10.0 and two small negative eigenvalues at -1e-5
        // (-1e-4 * scale = -1e-3 < -1e-5 < -1e-10 * scale): attempt 1 Cholesky succeeds (failedShifts == 0).
        let n = 16
        var cols: [[Int]] = []
        for j in 0..<n { cols.append([j]) }
        let pat = SparseSymmetricPattern(n: n, upperColumnRows: cols)
        var vals = [Double](repeating: 10.0, count: n)
        vals[0] = 0.0 // zero mode to test deflateModes
        vals[1] = -1e-5
        vals[2] = -1e-5
        vals[3] = 2.0
        let mat = SparseSymmetricCSC(pattern: pat, values: vals)

        var zeroDeflate = [Double](repeating: 0.0, count: n)
        zeroDeflate[0] = 1.0
        let spec = AccelerateLA.lowestSparseEigenpairsCholeskyShift(
            mat, k: 6, deflateModes: [zeroDeflate], computeVectors: false
        )
        #expect(spec.converged)
        #expect(spec.failedShifts == 0)
        #expect(spec.nNeg == 2)
        #expect(!spec.nNegIsLowerBound)
        #expect(spec.eigenvalues.count == 6)
        #expect(abs(spec.eigenvalues[0] - (-1e-5)) < 1e-10)
        #expect(abs(spec.eigenvalues[1] - (-1e-5)) < 1e-10)

        // 2. freeCount == 0 returns converged = true, nNeg = 0
        let allFixed = [Bool](repeating: true, count: n)
        let resAllFixed = AccelerateLA.lowestSparseEigenpairsCholeskyShift(mat, k: 4, fixedMask: allFixed)
        #expect(resAllFixed.converged && resAllFixed.nNeg == 0 && resAllFixed.eigenvalues.isEmpty)

        // 3. Pre-cancelled Task returns nNeg == -1, converged == false
        let task = Task { () -> AccelerateLA.CholeskyShiftSpectrumResult in
            try? await Task.sleep(nanoseconds: 50_000_000)
            return AccelerateLA.lowestSparseEigenpairsCholeskyShift(mat, k: 4)
        }
        task.cancel()
        let cancelRes = await task.value
        #expect(!cancelRes.converged && cancelRes.nNeg == -1)
    }

    @Test("Periodic T^2 Bilayer FD tangent (H=0 & Huber) & Goldstone translation modes")
    func testPeriodicBilayerTangentAndGoldstone() {
        let subPerf = J2SubstrateMaterial2D(
            law: .elastoplasticJ2, youngE: 0.35, poissonNu: 0.32, planeKind: .planeStress,
            yieldStress: 0.06, hardeningH: 0.0, thicknessRatio: 1.5
        )
        let modelP = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .amor),
            pfKind: .at2, gc: 0.15, ell: 0.08, kRes: 1e-6,
            lam2: 0.7, interfacePlasticity: .huberNonlinear, interfaceYieldStress: 0.2,
            substrate: subPerf,
            irreversible: true, loadingKind: .equibiaxial, notchKind: .none,
            nx: 8, ny: 8, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic
        )
        #expect(!modelP.supportsGoldstoneTranslation) // plastic substrate breaks continuous translation invariance

        var z = [Double](repeating: 0.0, count: modelP.nFreeDOFs)
        for i in 0..<modelP.nFreeDOFs { z[i] = 0.04 * sin(Double(i + 1) * 0.43) }
        for da in modelP.film.mesh.alphaNodeToCoupled { z[da] = 0.18 }
        let mu = 0.55
        let pHist = modelP.makeZeroSubstratePlasticHistory()
        guard let kMat = modelP.assembleCoupledTangent(zFree: z, mu: mu, subPlasticHistory: pHist) else {
            Issue.record("assembleCoupledTangent returned nil")
            return
        }
        var dir = [Double](repeating: 0.0, count: modelP.nFreeDOFs)
        for i in 0..<modelP.nFreeDOFs { dir[i] = cos(Double(i + 1) * 0.31) }
        let kv = kMat.matVec(dir)
        let h = 1e-6
        let gp = modelP.evalEnergyAndGradient(zFree: zip(z, dir).map { $0 + h * $1 }, mu: mu, subPlasticHistory: pHist)
        let gm = modelP.evalEnergyAndGradient(zFree: zip(z, dir).map { $0 - h * $1 }, mu: mu, subPlasticHistory: pHist)
        #expect(gp.valid && gm.valid)
        var maxErr = 0.0
        for i in 0..<modelP.nFreeDOFs {
            maxErr = max(maxErr, abs(kv[i] - (gp.gradient[i] - gm.gradient[i]) / (2.0 * h)))
        }
        #expect(maxErr < 1e-6)

        // Elastic periodic bilayer must expose Goldstone translation modes
        let subEl = J2SubstrateMaterial2D(law: .linearElastic, youngE: 0.5, poissonNu: 0.3, planeKind: .planeStress, thicknessRatio: 1.5)
        let modelEl = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .amor),
            pfKind: .at2, gc: 0.15, ell: 0.08, kRes: 1e-6,
            lam2: 0.7, interfacePlasticity: .linearElastic,
            substrate: subEl,
            irreversible: false, loadingKind: .equibiaxial, notchKind: .none,
            nx: 8, ny: 8, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic
        )
        #expect(modelEl.supportsGoldstoneTranslation)
        let tModes = modelEl.translationModes(of: z)
        #expect(tModes.count == 2)
    }
}
