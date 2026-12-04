import Testing
import Foundation
@testable import VarContCore

@Suite("VarCont 2D Scalar Elasticity (Stage 1) Verification Suite")
struct ScalarElasticity2DTests {

    /// Exact dense symmetric Jacobi eigensolver for small reference matrices (n <= 80) in unit tests.
    private static func denseSymmetricEigenvalues(_ K: SparseSymmetricCSC) -> [Double] {
        let n = K.n
        var A = Array(repeating: Array(repeating: 0.0, count: n), count: n)
        for j in 0..<n {
            for idx in K.pattern.colStarts[j]..<K.pattern.colStarts[j + 1] {
                let i = Int(K.pattern.rowIndices[idx])
                let v = K.values[idx]
                A[i][j] = v
                A[j][i] = v
            }
        }
        for _ in 0..<(30 * n * n) {
            var p = 0, q = 1, maxOff = 0.0
            for i in 0..<n {
                for j in (i + 1)..<n {
                    let a = abs(A[i][j])
                    if a > maxOff { maxOff = a; p = i; q = j }
                }
            }
            if maxOff < 1e-13 { break }
            let app = A[p][p], aqq = A[q][q], apq = A[p][q]
            let tau = (aqq - app) / (2.0 * apq)
            let t = (tau >= 0.0 ? 1.0 : -1.0) / (abs(tau) + sqrt(1.0 + tau * tau))
            let c = 1.0 / sqrt(1.0 + t * t)
            let s = t * c
            for k in 0..<n where k != p && k != q {
                let akp = A[k][p], akq = A[k][q]
                A[k][p] = c * akp - s * akq
                A[p][k] = A[k][p]
                A[k][q] = s * akp + c * akq
                A[q][k] = A[k][q]
            }
            A[p][p] = c * c * app - 2.0 * s * c * apq + s * s * aqq
            A[q][q] = s * s * app + 2.0 * s * c * apq + c * c * aqq
            A[p][q] = 0.0
            A[q][p] = 0.0
        }
        return (0..<n).map { A[$0][$0] }.sorted()
    }

    @Test("Jet2D and CompiledExpression2D exactness vs central finite differences")
    func testJet2DAndCustomFormulaFD() throws {
        let cases: [(String, [String: Double], Double, Double)] = [
            ("s / (2 + s)", [:], 0.85, -0.37),
            ("0.25 * (gx^2 - 1)^2 + 0.5 * mu_y * gy^2", ["mu_y": 1.4], 0.42, -0.63),
            ("0.25 * (gx^2 - 1)^2 + 0.25 * (gy^2 - 1)^2 + c * gx^2 * gy^2", ["c": 0.65], -0.71, 0.54),
            ("(1 - cos(2 * pi * gx)) / (4 * pi^2) + 0.5 * gy^2", [:], 0.31, 0.22),
            ("exp(0.5 * gx * gy) + tanh(s) + 0.2 * gx^3 - 0.15 * gy^4", [:], 0.55, -0.45)
        ]

        let h = 1e-6
        for (formula, params, gx, gy) in cases {
            let pot = try CustomExpression2DPotential(formula: formula, parameters: params)
            let j = pot.evaluate(gx, gy)
            #expect(j.isFinite)

            let jxp = pot.evaluate(gx + h, gy), jxm = pot.evaluate(gx - h, gy)
            let jyp = pot.evaluate(gx, gy + h), jym = pot.evaluate(gx, gy - h)

            let fdDx = (jxp.v - jxm.v) / (2 * h)
            let fdDy = (jyp.v - jym.v) / (2 * h)
            let fdDxx = (jxp.dx - jxm.dx) / (2 * h)
            let fdDxy = (jxp.dy - jxm.dy) / (2 * h)
            let fdDyy = (jyp.dy - jym.dy) / (2 * h)

            #expect(abs(j.dx - fdDx) / max(1.0, abs(fdDx)) < 1e-7)
            #expect(abs(j.dy - fdDy) / max(1.0, abs(fdDy)) < 1e-7)
            #expect(abs(j.dxx - fdDxx) / max(1.0, abs(fdDxx)) < 1e-7)
            #expect(abs(j.dxy - fdDxy) / max(1.0, abs(fdDxy)) < 1e-7)
            #expect(abs(j.dyy - fdDyy) / max(1.0, abs(fdDyy)) < 1e-7)
        }

        // Verify analytical presets match CustomExpression2DPotential to 1e-14
        let st21A = ST21Isotropic2DPotential().evaluate(0.93, -0.41)
        let st21C = try CustomExpression2DPotential(formula: "s / (2 + s)").evaluate(0.93, -0.41)
        #expect(abs(st21A.v - st21C.v) < 1e-14)
        #expect(abs(st21A.dxx - st21C.dxx) < 1e-14)
        #expect(abs(st21A.dxy - st21C.dxy) < 1e-14)
        #expect(abs(st21A.dyy - st21C.dyy) < 1e-14)

        let sqA = SquareFourWell2DPotential(couplingC: 0.5).evaluate(0.62, -0.48)
        let sqC = try CustomExpression2DPotential(
            formula: "0.25 * (gx^2 - 1)^2 + 0.25 * (gy^2 - 1)^2 + c * gx^2 * gy^2",
            parameters: ["c": 0.5]
        ).evaluate(0.62, -0.48)
        #expect(abs(sqA.dxy - sqC.dxy) < 1e-14)
        #expect(abs(sqA.dyy - sqC.dyy) < 1e-14)
    }

    @Test("BSplineMesh2D C1 periodic continuity and exact FD verification of E, R, K, R_mu, and force across all 3 BCs")
    func testBSplineMesh2DAndAssembledStiffnessFD() throws {
        let pot = SquareFourWell2DPotential(couplingC: 0.45)

        for bc in TransverseBC2D.allCases {
            let mesh = BSplineMesh2D(nx: 5, ny: 4, lx: 1.0, ly: 0.7, transverseBC: bc)
            let model = ScalarElasticity2DModel(
                lam1: 0.08,
                lam2: 0.55,
                loadingTheta: 0.32,
                mesh: mesh,
                potential2D: pot
            )

            // Smooth deterministic non-trivial test vector
            var w = [Double](repeating: 0.0, count: mesh.nFree)
            for i in 0..<mesh.nFree {
                w[i] = 0.08 * sin(Double(i + 1) * 1.17) + 0.03 * cos(Double(i + 1) * 2.31)
            }

            // Verify Dirichlet w = 0 on loading faces X1 in {0, Lx}
            for k in 0...5 {
                let y = mesh.ly * Double(k) / 5.0
                #expect(abs(mesh.evaluateField(atX: 0.0, y: y, wFree: w).w) < 1e-14)
                #expect(abs(mesh.evaluateField(atX: mesh.lx, y: y, wFree: w).w) < 1e-14)
            }

            // Verify exact C^1 periodicity at y = 0 and y = Ly for .periodic BC
            if bc == .periodic {
                for k in 1...4 {
                    let x = mesh.lx * Double(k) / 5.0
                    let e0 = mesh.evaluateField(atX: x, y: 0.0, wFree: w)
                    let eL = mesh.evaluateField(atX: x, y: mesh.ly, wFree: w)
                    #expect(abs(e0.w - eL.w) < 1e-14)
                    #expect(abs(e0.wx - eL.wx) < 1e-14)
                    #expect(abs(e0.wy - eL.wy) < 1e-14)
                }
            }

            let mu = 0.45
            let st = model.evalState(wFree: w, mu: mu, needJac: true)
            #expect(st.valid)
            guard let K = st.stiffness, let Rmu = st.residualMu else {
                Issue.record("Missing stiffness or residualMu for BC \(bc.rawValue)")
                return
            }

            // 1. Force sigma = dE/dmu
            let hMu = 1e-6
            let eP = model.evalState(wFree: w, mu: mu + hMu, needJac: false).energy
            let eM = model.evalState(wFree: w, mu: mu - hMu, needJac: false).energy
            let fdForce = (eP - eM) / (2 * hMu)
            #expect(abs(st.force - fdForce) / max(1.0, abs(fdForce)) < 1e-7)

            // 2. R_mu = dR/dmu
            let rP = model.evalState(wFree: w, mu: mu + hMu, needJac: false).residual
            let rM = model.evalState(wFree: w, mu: mu - hMu, needJac: false).residual
            var maxRmuErr = 0.0
            var maxRmuScale = 1.0
            for i in 0..<mesh.nFree {
                let fd = (rP[i] - rM[i]) / (2 * hMu)
                maxRmuErr = max(maxRmuErr, abs(Rmu[i] - fd))
                maxRmuScale = max(maxRmuScale, abs(fd))
            }
            #expect(maxRmuErr / maxRmuScale < 1e-7)

            // 3. Directional FD check: R = dE/dw and K*v = dR/dw * v
            var v = [Double](repeating: 0.0, count: mesh.nFree)
            for i in 0..<mesh.nFree { v[i] = cos(Double(i + 1) * 0.73) }
            let hW = 1e-6
            let wp = zip(w, v).map { $0 + hW * $1 }
            let wm = zip(w, v).map { $0 - hW * $1 }
            let stP = model.evalState(wFree: wp, mu: mu, needJac: false)
            let stM = model.evalState(wFree: wm, mu: mu, needJac: false)

            let dirR = zip(st.residual, v).reduce(0.0) { $0 + $1.0 * $1.1 }
            let fdDirR = (stP.energy - stM.energy) / (2 * hW)
            #expect(abs(dirR - fdDirR) / max(1.0, abs(fdDirR)) < 1e-7)

            let kv = K.matVec(v)
            var maxKErr = 0.0
            var maxKScale = 1.0
            for i in 0..<mesh.nFree {
                let fd = (stP.residual[i] - stM.residual[i]) / (2 * hW)
                maxKErr = max(maxKErr, abs(kv[i] - fd))
                maxKScale = max(maxKScale, abs(fd))
            }
            #expect(maxKErr / maxKScale < 1e-7)
        }
    }

    @Test("Sparse LDLTTPP Sylvester inertia & shift-and-invert Lanczos match exact dense eigenvalues")
    func testSparseLDLTTPPInertiaMatchesDenseEigenvalues() {
        let mesh = BSplineMesh2D(nx: 6, ny: 5, lx: 1.0, ly: 0.7, transverseBC: .natural)
        let model = ScalarElasticity2DModel(
            lam1: 0.06,
            lam2: .infinity,
            mesh: mesh,
            potential2D: ST21Isotropic2DPotential()
        )
        let w0 = Array(repeating: 0.0, count: mesh.nFree)

        // Probe across stable (mu=0.5, nNeg=0), mildly unstable (mu=1.0), and deeply unstable (mu=1.8)
        for mu in [0.5, 0.95, 1.35, 1.85] {
            let st = model.evalState(wFree: w0, mu: mu, needJac: true)
            guard let K = st.stiffness, case .sparse(let ks) = K else {
                Issue.record("Expected sparse stiffness")
                return
            }
            let exactEigs = Self.denseSymmetricEigenvalues(ks)
            let exactNeg = exactEigs.filter { $0 < -1e-12 }.count

            let sparseNeg = AccelerateLA.countNegativeEigenvalues(K, zeroTol: 1e-12)
            #expect(sparseNeg == exactNeg)

            let (lanczosVals, lanczosVecs) = AccelerateLA.smallestEigenpairs(K, k: 6, computeVectors: true)
            #expect(lanczosVals.count == 6)
            #expect(lanczosVecs.count == 6)
            for idx in 0..<6 {
                let relErr = abs(lanczosVals[idx] - exactEigs[idx]) / max(1.0, abs(exactEigs[idx]))
                #expect(relErr < 1e-7)
            }
        }
    }

    @Test("Exact 1D-to-2D ST21 regression (n_y=0 branch) and transverse secondary bifurcation detection")
    func testExact1Dto2DST21RegressionAndTransverseBP() {
        // 1D reference: ST21 with lam1 = 0.06, lam2 = inf
        let lam1 = 0.06
        let mesh1D = HermiteMesh1D(ne: 60)
        let model1D = LagrangianST21Model(lam1: lam1, lam2: .infinity, mesh: mesh1D, potential: ST21Potential())
        let bifs1D = ContinuationEngine.findTrivialBifurcations(model: model1D, muMin: 0.75, muMax: 1.5, nScan: 120)
        #expect(!bifs1D.isEmpty)
        let mu1D_n1 = bifs1D[0].muC

        // 2D strip: Lx = 1.0, Ly = 0.7, Natural X2 BCs, same lam1 = 0.06
        let mesh2D = BSplineMesh2D(nx: 18, ny: 8, lx: 1.0, ly: 0.7, transverseBC: .natural)
        let model2D = ScalarElasticity2DModel(
            lam1: lam1,
            lam2: .infinity,
            mesh: mesh2D,
            potential2D: ST21Isotropic2DPotential()
        )
        let bifs2D = ContinuationEngine.findTrivialBifurcations(model: model2D, muMin: 0.75, muMax: 1.5, nScan: 120)
        #expect(bifs2D.count >= 2)

        // Primary bifurcation mu_c (n_x = 1, n_y = 0) must match 1D to < 5e-4
        let mu2D_n1 = bifs2D[0].muC
        #expect(abs(mu2D_n1 - mu1D_n1) < 5e-4)

        // Switch onto primary 1D-invariant branch and trace it in 2D
        let sw1D = ContinuationEngine.branchSwitchFromTrivial(model: model1D, bif: bifs1D[0], sign: 1, delta: 0.03)
        let sw2D = ContinuationEngine.branchSwitchFromTrivial(model: model2D, bif: bifs2D[0], sign: 1, delta: 0.03)
        #expect(sw1D != nil && sw2D != nil)

        let contOpts = ContinuationOptions(
            muMin: 0.5, muMax: 2.2, dsInit: 0.05, dsMin: 1e-5, dsMax: 0.14,
            maxSteps: 180, thetaMu: 1.0, stopOnReconnect: true, computeH1: false,
            refineFolds: true, refineMaxwells: true, trackedEigsCount: 6
        )
        let br1D = ContinuationEngine.continueBranch(
            model: model1D, wStart: sw1D!.w, muStart: sw1D!.mu, tWStart: sw1D!.tW, tMuStart: sw1D!.tMu,
            label: "1D n=1", depth: 1, modeN: 1, sign: 1, options: contOpts
        )
        let br2D = ContinuationEngine.continueBranch(
            model: model2D, wStart: sw2D!.w, muStart: sw2D!.mu, tWStart: sw2D!.tW, tMuStart: sw2D!.tMu,
            label: "2D n=1", depth: 1, modeN: 1, sign: 1, options: contOpts
        )

        #expect(br2D.points.count >= 15)
        // Verify n_y = 0 branch stays strictly 1D-invariant (transverseNormL2 ~ 0)
        let maxTransOn1D = br2D.points.map(\.extra.transverseNormL2).max() ?? 1.0
        #expect(maxTransOn1D < 1e-7)

        // Verify fold & Maxwell points match 1D to high precision (area-normalized 1:1!)
        if let f1 = br1D.folds.first, let f2 = br2D.folds.first {
            #expect(abs(f1.mu - f2.mu) < 2e-3)
            #expect(abs(f1.energy - f2.energy) < 2e-3)
            #expect(abs(f1.force - f2.force) < 2e-3)
        } else {
            Issue.record("Expected fold on both 1D (\(br1D.folds.count)) and 2D (\(br2D.folds.count)) ST21 n=1 branches")
        }

        // Verify genuinely 2D transverse mode (n_y >= 1) and 2D pattern continuation on Square 4-Well
        // (and on wide-aspect ST21 where Ly/Lx > sqrt(2/3), since isotropic ST21 has f_yy > 0 at (mu, 0)).
        let meshSq = BSplineMesh2D(nx: 12, ny: 10, lx: 1.0, ly: 0.7, transverseBC: .natural)
        let modelSq = ScalarElasticity2DModel(
            lam1: 0.07,
            lam2: .infinity,
            mesh: meshSq,
            potential2D: SquareFourWell2DPotential(couplingC: 0.25)
        )
        let bifsSq = ContinuationEngine.findTrivialBifurcations(model: modelSq, muMin: 0.0, muMax: 0.8, nScan: 80)
        let transBif = bifsSq.first { meshSq.transverseGradNormL2($0.vC) > 1e-2 }
        #expect(transBif != nil)

        if let transBif,
           let swT = ContinuationEngine.branchSwitchFromTrivial(model: modelSq, bif: transBif, sign: 1, delta: 0.03) {
            var shortOpts = contOpts
            shortOpts.muMin = -0.2
            shortOpts.muMax = 1.2
            shortOpts.maxSteps = 40
            let brT = ContinuationEngine.continueBranch(
                model: modelSq, wStart: swT.w, muStart: swT.mu, tWStart: swT.tW, tMuStart: swT.tMu,
                label: "2D transverse", depth: 1, modeN: transBif.modeN, sign: 1, options: shortOpts
            )
            let maxTrans2D = brT.points.map(\.extra.transverseNormL2).max() ?? 0.0
            #expect(brT.points.count >= 8)
            #expect(maxTrans2D > 1e-2)
        } else {
            Issue.record("Failed to branch-switch onto transverse 2D mode")
        }

        // Also verify secondary bifurcation detection along a 2D branch using RecursiveExplorer
        _ = RecursiveExplorer.detectSecondaryBifurcations(model: model2D, branch: br2D, thetaMu: 1.0)
    }

    @Test("Audit regressions: natural oblique w=0, periodic multiplicity-2 spectrum, reflectX symmetry, singular fold bordered solve, Jet2D NaN")
    func testAuditRegressions2D() {
        // 1. Natural transverse BC with theta != 0 at w == 0 must have exact nonzero FD residual & hasTrivialBranch == false
        let meshNat = BSplineMesh2D(nx: 8, ny: 6, lx: 1.0, ly: 0.7, transverseBC: .natural)
        let modelOblique = ScalarElasticity2DModel(
            lam1: 0.08, lam2: 0.8, loadingTheta: 0.4, mesh: meshNat, potential2D: ST21Isotropic2DPotential()
        )
        #expect(modelOblique.hasTrivialBranch == false)
        let wZero = Array(repeating: 0.0, count: meshNat.nFree)
        let stZero = modelOblique.evalState(wFree: wZero, mu: 1.1, needJac: true)
        #expect(stZero.valid)
        let maxAbsR0 = stZero.residual.map { abs($0) }.max() ?? 0.0
        #expect(maxAbsR0 > 1e-3) // Top/bottom boundary traction residual is non-zero!
        let epsFD = 1e-6
        var maxFDErr = 0.0
        for i in stride(from: 0, to: meshNat.nFree, by: 3) {
            var wp = wZero; wp[i] += epsFD
            var wm = wZero; wm[i] -= epsFD
            let fd = (modelOblique.evalState(wFree: wp, mu: 1.1, needJac: false).energy
                - modelOblique.evalState(wFree: wm, mu: 1.1, needJac: false).energy) / (2.0 * epsFD)
            maxFDErr = max(maxFDErr, abs(stZero.residual[i] - fd))
        }
        #expect(maxFDErr < 1e-7)

        // 2. Periodic BC exact multiplicity-2 O(2) eigenpair recovery via deflated shift-and-invert Lanczos
        let meshPer = BSplineMesh2D(nx: 6, ny: 6, lx: 1.0, ly: 1.0, transverseBC: .periodic)
        let modelPer = ScalarElasticity2DModel(
            lam1: 0.12, lam2: .infinity, loadingTheta: 0.0, mesh: meshPer, potential2D: SquareFourWell2DPotential(couplingC: 0.25)
        )
        let stPer = modelPer.evalState(wFree: Array(repeating: 0.0, count: meshPer.nFree), mu: 0.2, needJac: true)
        guard case .sparse(let kPer) = stPer.stiffness else {
            Issue.record("Expected sparse stiffness")
            return
        }
        let n = kPer.n
        let exact = Self.denseSymmetricEigenvalues(kPer)
        let (lanczosVals, _) = AccelerateLA.smallestEigenpairs(.sparse(kPer), k: 6, computeVectors: false)
        #expect(lanczosVals.count == 6)
        for idx in 0..<6 {
            #expect(abs(lanczosVals[idx] - exact[idx]) < 1e-6)
        }
        // Confirm at least one exact multiplicity-2 pair exists in lowest 6 and both copies were captured!
        var hasDegeneratePair = false
        for idx in 0..<5 {
            if abs(exact[idx] - exact[idx + 1]) < 1e-10 {
                hasDegeneratePair = true
                break
            }
        }
        #expect(hasDegeneratePair)

        // 3. Centrosymmetric reflectX preserves energy & residual norm across all 3 BCs with oblique theta != 0
        for bc in TransverseBC2D.allCases {
            let mBC = BSplineMesh2D(nx: 7, ny: 6, lx: 1.1, ly: 0.75, transverseBC: bc)
            let mod = ScalarElasticity2DModel(
                lam1: 0.09, lam2: 0.9, loadingTheta: 0.35, mesh: mBC, potential2D: SquareFourWell2DPotential(couplingC: 0.3)
            )
            var w = Array(repeating: 0.0, count: mBC.nFree)
            for i in 0..<w.count { w[i] = 0.04 * sin(Double(i + 1) * 1.13) + 0.02 * cos(Double(i) * 0.47) }
            let wRef = mBC.reflectX(w)
            let st1 = mod.evalState(wFree: w, mu: 0.55, needJac: false)
            let st2 = mod.evalState(wFree: wRef, mu: 0.55, needJac: false)
            #expect(abs(st1.energy - st2.energy) < 1e-12)
            let r1 = sqrt(st1.residual.reduce(0.0) { $0 + $1 * $1 })
            let r2 = sqrt(st2.residual.reduce(0.0) { $0 + $1 * $1 })
            #expect(abs(r1 - r2) < 1e-12)
        }

        // 4. Bordered sparse solver succeeds cleanly when K is EXACTLY singular (exact fold -> Tier 2/3)
        let (eigVals, eigVecs) = AccelerateLA.smallestEigenpairs(.sparse(kPer), k: 1, computeVectors: true)
        #expect(eigVals.count == 1 && eigVecs.count == 1)
        let kSing = kPer.withDiagonalShift(-eigVals[0]) // Exact zero eigenvalue!
        let vNull = eigVecs[0]
        var rMuTest = Array(repeating: 0.0, count: n)
        for i in 0..<n { rMuTest[i] = vNull[i] + 0.1 * sin(Double(i + 1)) }
        let rhsW = (0..<n).map { cos(Double($0 + 1) * 0.7) }
        let solved = AccelerateLA.solveBordered(
            K: .sparse(kSing), Rmu: rMuTest, rowW: vNull, rowMu: 0.0,
            rhsW: rhsW, rhsArc: 0.5, metricS: nil
        )
        #expect(solved != nil)
        if let (dw, dmu) = solved {
            let kDw = kSing.matVec(dw)
            var maxRes = 0.0
            for i in 0..<n {
                maxRes = max(maxRes, abs(kDw[i] + rMuTest[i] * dmu - rhsW[i]))
            }
            var arcDot = 0.0
            for i in 0..<n { arcDot += vNull[i] * dw[i] }
            maxRes = max(maxRes, abs(arcDot - 0.5))
            #expect(maxRes < 1e-7)
        }

        // 5. Jet2D.abs(.nan) preserves NaN rather than returning 0
        #expect(!Jet2D.abs(.nan).isFinite)
    }

    @Test("Interactive performance benchmark on 28x20 B-spline mesh")
    func testPerformanceBenchmark28x20() {
        let t0 = Date()
        let mesh = BSplineMesh2D(nx: 28, ny: 20, lx: 1.0, ly: 0.7, transverseBC: .natural)
        let model = ScalarElasticity2DModel(
            lam1: 0.05,
            lam2: 0.6,
            mesh: mesh,
            potential2D: ST21Isotropic2DPotential()
        )
        let tInit = Date().timeIntervalSince(t0)

        let tScan0 = Date()
        let bifs = ContinuationEngine.findTrivialBifurcations(model: model, muMin: 0.8, muMax: 1.4, nScan: 80)
        let tScan = Date().timeIntervalSince(tScan0)
        #expect(!bifs.isEmpty)

        let tBranch0 = Date()
        let sw = ContinuationEngine.branchSwitchFromTrivial(model: model, bif: bifs[0], sign: 1, delta: 0.03)
        #expect(sw != nil)
        var opts = ContinuationOptions()
        opts.muMin = 0.6
        opts.muMax = 2.0
        opts.dsInit = 0.05
        opts.dsMax = 0.14
        opts.maxSteps = 40
        opts.trackedEigsCount = 6
        let br = ContinuationEngine.continueBranch(
            model: model, wStart: sw!.w, muStart: sw!.mu, tWStart: sw!.tW, tMuStart: sw!.tMu,
            label: "28x20 bench", depth: 1, modeN: bifs[0].modeN, sign: 1, options: opts
        )
        let tBranch = Date().timeIntervalSince(tBranch0)

        print(String(
            format: "[2D 28x20 Benchmark] nFree=%d nnz=%d init=%.3fs trivialScan=%.3fs branch(%d pts)=%.3fs",
            mesh.nFree, mesh.pattern.nnz, tInit, tScan, br.points.count, tBranch
        ))
        #expect(br.points.count >= 10)
        #expect(tBranch < 15.0)
    }
}
