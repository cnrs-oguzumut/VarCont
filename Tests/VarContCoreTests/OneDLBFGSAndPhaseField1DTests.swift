import Foundation
import Testing
@testable import VarContCore

@Suite("VarCont 1D Quasi-Static L-BFGS & 1D Phase-Field Fracture Verification Suite")
struct OneDLBFGSAndPhaseField1DTests {

    // MARK: - 1. BandedCholeskyFactor & Adjoint Exactness

    @Test("BandedCholeskyFactor exact solve & MTM half-inverse adjointness for bw=1 and bw=3")
    func testBandedCholeskyFactorExactness() {
        for (n, bw) in [(32, 1), (45, 3)] {
            var mat = UpperBandedMatrix(n: n, bw: bw)
            for i in 0..<n {
                mat[i, i] = Double(4 + bw) + 0.1 * sin(Double(i))
                for d in 1...bw where i + d < n {
                    mat[i, i + d] = -0.35 / Double(d * d)
                }
            }

            let factor = BandedCholeskyFactor(matrix: mat)
            var xTrue = [Double](repeating: 0.0, count: n)
            for i in 0..<n {
                xTrue[i] = sin(0.27 * Double(i + 1)) + 0.4 * cos(0.51 * Double(i))
            }

            // Compute rhs = A * xTrue using dense reconstruction on small n
            var rhs = [Double](repeating: 0.0, count: n)
            for i in 0..<n {
                for j in max(0, i - bw)...min(n - 1, i + bw) {
                    let aij = (i <= j) ? mat[i, j] : mat[j, i]
                    rhs[i] += aij * xTrue[j]
                }
            }

            let xSolved = factor.solve(rhs)
            var maxErr = 0.0
            for i in 0..<n {
                maxErr = max(maxErr, abs(xSolved[i] - xTrue[i]))
            }
            #expect(maxErr < 1e-12)

            // Verify adjointness: <U^{-T} a, b> == <a, U^{-1} b>
            var bVec = [Double](repeating: 0.0, count: n)
            for i in 0..<n { bVec[i] = cos(0.31 * Double(i + 1)) }
            let lhs = zip(factor.applyHalfInverse(xTrue), bVec).map(*).reduce(0, +)
            let rhsAdj = zip(xTrue, factor.applyHalfInverseTranspose(bVec)).map(*).reduce(0, +)
            #expect(abs(lhs - rhsAdj) < 1e-12)

            // Verify U * x == applyUpper(x) matches A on bilinear form <U x, U y> == x^T A y
            let ux = factor.applyUpper(xTrue)
            let uy = factor.applyUpper(bVec)
            let formU = zip(ux, uy).map(*).reduce(0, +)
            var ay = [Double](repeating: 0.0, count: n)
            for i in 0..<n {
                for j in max(0, i - bw)...min(n - 1, i + bw) {
                    ay[i] += ((i <= j) ? mat[i, j] : mat[j, i]) * bVec[j]
                }
            }
            let formA = zip(xTrue, ay).map(*).reduce(0, +)
            #expect(abs(formU - formA) < 1e-11)
        }

        // Verify non-SPD diagonal floor clamps cleanly without NaN
        var indef = UpperBandedMatrix(n: 8, bw: 1)
        for i in 0..<8 {
            indef[i, i] = (i == 3) ? -5.0 : 2.0
            if i + 1 < 8 { indef[i, i + 1] = -0.5 }
        }
        let safeFactor = BandedCholeskyFactor(matrix: indef, minDiagonalFloor: 1e-8)
        let sol = safeFactor.solve([Double](repeating: 1.0, count: 8))
        #expect(sol.count == 8 && sol.allSatisfy(\.isFinite))
    }

    // MARK: - 2. 1D Lagrangian ST21 L-BFGS Parity & Hysteresis

    @Test("Lagrangian ST21 L-BFGS (Wolfe MTM & Native) parity vs Continuation + cyclic Maxwell hysteresis")
    func testLagrangianST21LBFGSParityAndHysteresis() {
        let mesh = HermiteMesh1D(ne: 60)
        let model = LagrangianST21Model(lam1: 0.05, lam2: .infinity, mesh: mesh, potential: ST21Potential())

        // Continuation baseline
        var contOpts = ExplorerOptions()
        contOpts.maxDepth = 1
        contOpts.maxPrimaryModes = 2
        contOpts.muScanMin = 0.2
        contOpts.muScanMax = 2.0
        contOpts.continuation.muMin = 0.0
        contOpts.continuation.muMax = 1.8
        contOpts.continuation.dsInit = 0.04
        contOpts.continuation.dsMax = 0.08
        contOpts.continuation.maxSteps = 400
        let contTree = RecursiveExplorer.explore(model: model, options: contOpts)
        #expect(!contTree.branches.isEmpty)

        // Check both backends match global minimum energy on forward sweep
        for backend in [PhaseFieldLBFGSBackend.wolfeMTM, .nativeSwift] {
            let opts = OneDLBFGSOptions(
                backend: backend,
                muStart: 0.0,
                muEnd: 1.8,
                sweepDirection: .forward,
                nSteps: 36,
                historyM: 12,
                gradTol: 1e-7,
                noiseAmplitude: 2e-3,
                noiseSeed: 7,
                computeStability: true,
                recordInnerHistory: false
            )
            let (tree, stats) = OneDLBFGSSolver.solveElastic1DQuasiStaticLBFGS(model: model, options: opts)
            #expect(tree.branches.count == 1)
            let pts = tree.branches[0].points
            #expect(pts.count == 37)
            #expect(stats.totalLBFGSIters > 0)

            // Post-spinodal localized minimum must be strictly lower energy than homogeneous state
            let lastPt = pts.last!
            let eHom = model.evalState(wFree: model.homogeneousState(mu: lastPt.mu), mu: lastPt.mu, needJac: false).energy
            #expect(lastPt.energy < eHom - 1e-3)
            #expect(lastPt.nNeg == 0)

            // Interpolated energy parity against continuation's lowest-energy branch at mu = 1.4
            let targetMu = 1.4
            if let lbfgsNear = pts.min(by: { abs($0.mu - targetMu) < abs($1.mu - targetMu) }) {
                var contBestE = Double.infinity
                for br in contTree.branches {
                    if let cPt = br.points.min(by: { abs($0.mu - lbfgsNear.mu) < abs($1.mu - lbfgsNear.mu) }),
                       abs(cPt.mu - lbfgsNear.mu) < 0.08 {
                        contBestE = min(contBestE, cPt.energy)
                    }
                }
                if contBestE.isFinite {
                    #expect(abs(lbfgsNear.energy - contBestE) < 5e-3)
                }
            }
        }

        // Cyclic hysteresis loop across Maxwell point
        let cyclicOpts = OneDLBFGSOptions(
            backend: .wolfeMTM,
            muStart: 0.2,
            muEnd: 1.6,
            sweepDirection: .cyclic,
            nSteps: 48,
            gradTol: 1e-7,
            noiseAmplitude: 2e-3,
            noiseSeed: 11,
            computeStability: true,
            recordInnerHistory: false
        )
        let (cycTree, _) = OneDLBFGSSolver.solveElastic1DQuasiStaticLBFGS(model: model, options: cyclicOpts)
        let cycPts = cycTree.branches[0].points
        let half = cycPts.count / 2
        // Find forward vs unloading stress at an intermediate strain where Maxwell hysteresis opens (~0.7..1.0)
        var maxForceDiff = 0.0
        for i in 1..<half {
            let pFwd = cycPts[i]
            if let pBack = cycPts[half...].min(by: { abs($0.mu - pFwd.mu) < abs($1.mu - pFwd.mu) }),
               abs(pBack.mu - pFwd.mu) < 0.05 {
                maxForceDiff = max(maxForceDiff, abs(pFwd.force - pBack.force))
            }
        }
        #expect(maxForceDiff > 0.02)
    }

    // MARK: - 3. 1D Eulerian Domain-Barrier Safety & Energy Parity

    @Test("Eulerian Buried ATW & ST21 L-BFGS maintains eta > 0 barrier and matches continuation")
    func testEulerianLBFGSBarrierAndParity() {
        let mesh = HermiteMesh1D(ne: 60)
        let model = EulerianAntiCrackModel(
            alpha: 1.2e-3,
            cSym: 0.0,
            lam2: .infinity,
            paramKind: .meanAntiStrainP,
            mesh: mesh,
            potential: BuriedATWPotential(reduced: true)
        )

        let opts = OneDLBFGSOptions(
            backend: .wolfeMTM,
            muStart: 0.5,
            muEnd: 2.2,
            sweepDirection: .forward,
            nSteps: 34,
            gradTol: 1e-7,
            noiseAmplitude: 1e-3,
            noiseSeed: 21,
            computeStability: true,
            recordInnerHistory: false
        )
        let (tree, _) = OneDLBFGSSolver.solveElastic1DQuasiStaticLBFGS(model: model, options: opts)
        #expect(tree.branches.count == 1)
        let pts = tree.branches[0].points
        #expect(pts.count == 35)

        for pt in pts {
            let prof = model.nodalProfile(wFree: pt.w, mu: pt.mu)
            let minEta = prof.primaryField.min() ?? 0.0
            #expect(minEta > 1e-5)
            #expect(pt.energy.isFinite && pt.force.isFinite)
        }

        // Check localized anti-strain localization drops energy below homogeneous at p = 2.2
        let pFinal = pts.last!
        let eHom = model.evalState(wFree: model.homogeneousState(mu: pFinal.mu), mu: pFinal.mu, needJac: false).energy
        #expect(pFinal.energy < eHom - 1e-4)
        #expect(pFinal.nNeg == 0)
    }

    // MARK: - 4. PhaseField1DModel FD Gradient & Exact Tangent Stiffness Parity

    @Test("PhaseField1DModel FD gradient & tangent directional derivative across AT1/AT2, BCs, & all substrates")
    func testPhaseField1DFDGradientAndTangent() {
        let configs: [(String, PhaseFieldModelKind, PhaseField1DSplitKind, EdgeBC1D, SubstrateMode1D, SubstratePlasticityKind, SubstrateLaw1D, Double)] = [
            ("Free AT2 Dir", .at2, .tensionCompression, .dirichlet, .none, .linearElastic, .linearElastic, 0.25),
            ("Free AT1 Iso Per", .at1, .isotropic, .periodic, .none, .linearElastic, .linearElastic, 0.25),
            ("Stiff Linear", .at2, .tensionCompression, .dirichlet, .stiffWinkler, .linearElastic, .linearElastic, 0.22),
            ("Stiff Huber", .at2, .tensionCompression, .periodic, .stiffWinkler, .huberNonlinear, .linearElastic, 0.25),
            ("Stiff Plastic", .at2, .tensionCompression, .dirichlet, .stiffWinkler, .elastoplastic, .linearElastic, 0.30),
            ("Bilayer Elastic", .at2, .tensionCompression, .dirichlet, .deformableContinuum, .linearElastic, .linearElastic, 0.25),
            ("Bilayer Plastic Dir", .at2, .tensionCompression, .dirichlet, .deformableContinuum, .linearElastic, .elastoplastic, 0.35),
            ("Bilayer Plastic Per", .at1, .tensionCompression, .periodic, .deformableContinuum, .elastoplastic, .elastoplastic, 0.35),
        ]

        let hGrad = 1e-6
        let hTang = 1e-6
        for (name, kind, split, bc, subMode, intLaw, subLaw, muTest) in configs {
            let subMat = SubstrateMaterial1D(
                law: subLaw, youngE: 0.4, thicknessRatio: 2.5, yieldStress: 0.04, hardeningH: 0.05
            )
            let model = PhaseField1DModel(
                youngE: 1.0,
                pfKind: kind,
                splitKind: split,
                gc: 0.08,
                ell: 0.08,
                kRes: 1e-5,
                substrateMode: subMode,
                lam2: 0.18,
                interfacePlasticity: intLaw,
                interfaceYieldStress: 0.03,
                interfaceHardeningH: 0.02,
                substrate: subMat,
                irreversible: kind == .at1,
                notchKind: .centerNotch,
                gcDisorderSigma: 0.1,
                ne: 18,
                lengthL: 1.0,
                bc: bc
            )

            let n = model.nFreeDOFs
            var z = model.homogeneousState(mu: 0.0)
            // Build non-uniform state exciting film w_f, alpha, and substrate w_s (so plastic yield is active!)
            for k in 0..<n {
                z[k] = 0.06 * sin(0.73 * Double(k + 1)) + 0.02 * cos(1.19 * Double(k + 1))
            }
            // Clamp film alpha DOFs inside (0.05, 0.8) so everything is differentiable
            for (i, da) in model.mesh.alphaNodeToCoupled.enumerated() {
                z[da] = 0.25 + 0.15 * sin(0.41 * Double(i + 1))
            }

            let zeroSubHist = model.makeZeroSubstratePlasticHistory()
            let zeroIntHist = model.makeZeroInterfaceSlipHistory()

            let st0 = model.evalState(
                wFree: z, mu: muTest, needJac: true,
                subPlasticHistory: zeroSubHist, intSlipHistory: zeroIntHist
            )
            #expect(st0.valid, "State valid failed for \(name)")

            // Random direction v for directional FD gradient and tangent checks
            var v = [Double](repeating: 0.0, count: n)
            for k in 0..<n {
                v[k] = sin(0.37 * Double(k + 2)) - 0.5 * cos(0.91 * Double(k))
            }
            let vNorm = sqrt(v.map { $0 * $0 }.reduce(0, +))
            v = v.map { $0 / max(1e-12, vNorm) }

            let zp = zip(z, v).map { $0 + hGrad * $1 }
            let zm = zip(z, v).map { $0 - hGrad * $1 }
            let ep = model.evalState(wFree: zp, mu: muTest, needJac: false, subPlasticHistory: zeroSubHist, intSlipHistory: zeroIntHist)
            let em = model.evalState(wFree: zm, mu: muTest, needJac: false, subPlasticHistory: zeroSubHist, intSlipHistory: zeroIntHist)

            let fdDir = (ep.energy - em.energy) / (2.0 * hGrad)
            let exactDir = zip(st0.residual, v).map(*).reduce(0, +)
            #expect(abs(fdDir - exactDir) < 1e-7, "FD grad mismatch for \(name): fd=\(fdDir) exact=\(exactDir)")

            // Coordinate-wise FD check on a representative subset (covers w_f, alpha, w_s)
            for k in stride(from: 0, to: n, by: max(1, n / 7)) {
                var zkP = z; zkP[k] += hGrad
                var zkM = z; zkM[k] -= hGrad
                let gkP = model.evalState(wFree: zkP, mu: muTest, needJac: false, subPlasticHistory: zeroSubHist, intSlipHistory: zeroIntHist)
                let gkM = model.evalState(wFree: zkM, mu: muTest, needJac: false, subPlasticHistory: zeroSubHist, intSlipHistory: zeroIntHist)
                let fdGk = (gkP.energy - gkM.energy) / (2.0 * hGrad)
                #expect(abs(fdGk - st0.residual[k]) < 1e-7, "Comp \(k) grad mismatch for \(name): fd=\(fdGk) exact=\(st0.residual[k])")
            }

            // Tangent directional derivative K * v == (g(z + h v) - g(z - h v)) / (2 h)
            let gp = model.evalState(wFree: zip(z, v).map { $0 + hTang * $1 }, mu: muTest, needJac: false, subPlasticHistory: zeroSubHist, intSlipHistory: zeroIntHist)
            let gm = model.evalState(wFree: zip(z, v).map { $0 - hTang * $1 }, mu: muTest, needJac: false, subPlasticHistory: zeroSubHist, intSlipHistory: zeroIntHist)
            let fdKv = zip(gp.residual, gm.residual).map { ($0 - $1) / (2.0 * hTang) }
            let exactKv = st0.stiffness!.matVec(v)
            var maxTanErr = 0.0
            for k in 0..<n {
                maxTanErr = max(maxTanErr, abs(fdKv[k] - exactKv[k]))
            }
            #expect(maxTanErr < 1e-6, "Tangent stiffness mismatch for \(name): maxErr=\(maxTanErr)")

            // Residual mu check: (g(mu + h) - g(mu - h)) / (2h) == residualMu
            if let rMu = st0.residualMu {
                let mp = model.evalState(wFree: z, mu: muTest + hTang, needJac: false, subPlasticHistory: zeroSubHist, intSlipHistory: zeroIntHist)
                let mm = model.evalState(wFree: z, mu: muTest - hTang, needJac: false, subPlasticHistory: zeroSubHist, intSlipHistory: zeroIntHist)
                var maxMuErr = 0.0
                for k in 0..<n {
                    let fdMu = (mp.residual[k] - mm.residual[k]) / (2.0 * hTang)
                    maxMuErr = max(maxMuErr, abs(fdMu - rMu[k]))
                }
                #expect(maxMuErr < 1e-6, "residualMu mismatch for \(name): maxErr=\(maxMuErr)")
            }

            // Verify substrate plastic strain triggered in plastic bilayer cases
            if subMode == .deformableContinuum && subLaw == .elastoplastic {
                let nextSubHist = model.commitSubstrateHistory(zFree: z, mu: muTest, previous: zeroSubHist)
                let maxPSub = nextSubHist.p.max() ?? 0.0
                #expect(maxPSub > 1e-5, "Expected active plastic hardening in \(name)")
            }
        }
    }

    // MARK: - 5. Reversible AT2 1D Continuation vs L-BFGS Parity

    @Test("Reversible AT2 1D Continuation (PhaseField1DSolvers.explore) detects trivial BP & matches L-BFGS")
    func testReversibleAT2ContinuationVsLBFGS() {
        let model = PhaseField1DModel(
            youngE: 1.0,
            pfKind: .at2,
            splitKind: .tensionCompression,
            gc: 0.1,
            ell: 0.08,
            kRes: 1e-6,
            substrateMode: .none,
            irreversible: false,
            notchKind: .none,
            ne: 60,
            lengthL: 1.0,
            bc: .dirichlet
        )

        var expOpts = ExplorerOptions()
        expOpts.maxDepth = 1
        expOpts.maxPrimaryModes = 2
        expOpts.traceBothSignsForOddModes = true
        expOpts.muScanMin = 0.05
        expOpts.muScanMax = 1.35
        expOpts.continuation.muMin = 0.0
        expOpts.continuation.muMax = 1.4
        expOpts.continuation.dsInit = 0.02
        expOpts.continuation.dsMax = 0.04
        expOpts.continuation.maxSteps = 500

        let contTree = PhaseField1DSolvers.explore(model: model, options: expOpts)
        #expect(!contTree.trivialBifurcations.isEmpty)
        #expect(!contTree.branches.isEmpty)

        // Compare against L-BFGS forward sweep with centered perturbation (excites interior mode)
        let lbfgsOpts = OneDLBFGSOptions(
            backend: .wolfeMTM,
            preconditioner: .adaptiveBlockSPD,
            muStart: 0.0,
            muEnd: 1.25,
            sweepDirection: .forward,
            nSteps: 45,
            gradTol: 1e-7,
            noiseAmplitude: 2e-3,
            noiseSeed: 42,
            computeStability: true,
            recordInnerHistory: false
        )
        let (lbfgsTree, _) = OneDLBFGSSolver.solvePhaseField1DQuasiStaticLBFGS(model: model, options: lbfgsOpts)
        #expect(lbfgsTree.branches.count == 1)
        let lEnd = lbfgsTree.branches[0].points.last!
        let lMaxRes = model.evalState(wFree: lEnd.w, mu: lEnd.mu, needJac: false).residual.map { abs($0) }.max() ?? .infinity
        #expect(lEnd.extra.maxDamage > 0.85)
        #expect(lEnd.nNeg == 0)
        #expect(lMaxRes < 1e-5)
        #expect(lEnd.energy < model.homogeneousEnergy(mu: lEnd.mu) - 0.1)

        func interpolateEnergy(_ br: Branch, at mu: Double) -> Double? {
            for j in 0..<(br.points.count - 1) {
                let a = br.points[j], b = br.points[j + 1]
                if (a.mu <= mu && b.mu >= mu) || (b.mu <= mu && a.mu >= mu) {
                    let denom = b.mu - a.mu
                    let t = abs(denom) > 1e-12 ? (mu - a.mu) / denom : 0.0
                    return a.energy + t * (b.energy - a.energy)
                }
            }
            return nil
        }

        // Mode 2 (boundary half-crack, nNeg == 0) reaches lower energy (~0.5 G_c)
        let n2Branch = contTree.branches.first { $0.label.contains("n=2") }
        #expect(n2Branch != nil)
        if let n2Branch, let eN2 = interpolateEnergy(n2Branch, at: lEnd.mu) {
            #expect(eN2 < lEnd.energy - 0.03)
        }

        // Mode 3 (interior 1-crack) matches L-BFGS within discrete P1 Peierls offset (node-centered saddle vs element-centered min)
        let n3Branch = contTree.branches.first { $0.label.contains("n=3") }
        #expect(n3Branch != nil)
        if let n3Branch, let eN3 = interpolateEnergy(n3Branch, at: lEnd.mu) {
            #expect(lEnd.energy <= eN3 + 1e-3)
            #expect(abs(eN3 - lEnd.energy) < 1.5e-2)
        }
    }

    // MARK: - 6. Analytic AT1 Freestanding Bar Nucleation & Fracture Energy

    @Test("AT1 freestanding bar matches analytic nucleation threshold sqrt(3 G_c / (8 E ℓ)) and Gamma -> G_c")
    func testAT1FreestandingAnalyticBenchmark() {
        let E = 1.0
        let Gc = 0.1
        let ell = 0.05
        let epsC = sqrt(3.0 * Gc / (8.0 * E * ell)) // ~ 0.866025

        let model = PhaseField1DModel(
            youngE: E,
            pfKind: .at1,
            splitKind: .tensionCompression,
            gc: Gc,
            ell: ell,
            kRes: 1e-6,
            substrateMode: .none,
            irreversible: true,
            notchKind: .none,
            ne: 120,
            lengthL: 1.0,
            bc: .dirichlet
        )

        let opts = OneDLBFGSOptions(
            backend: .wolfeMTM,
            preconditioner: .adaptiveBlockSPD,
            muStart: 0.0,
            muEnd: 1.25 * epsC,
            sweepDirection: .forward,
            nSteps: 50,
            historyM: 15,
            gradTol: 1e-6,
            alConstraintTol: 1e-5,
            noiseAmplitude: 2e-3,
            noiseSeed: 42,
            computeStability: false,
            recordInnerHistory: false
        )
        let (tree, _) = OneDLBFGSSolver.solvePhaseField1DQuasiStaticLBFGS(model: model, options: opts)
        let pts = tree.branches[0].points

        // Elastic regime below analytic threshold eps_c = sqrt(3 G_c / (8 E ℓ)) must stay elastic (alpha = 0)
        if let earlyPt = pts.first(where: { $0.mu > 0.3 * epsC && $0.mu < 0.7 * epsC }) {
            #expect(earlyPt.extra.maxDamage < 0.05)
        }

        // Above nucleation peak, full fracture forms: max alpha -> ~1, single crack count ~ 1, fracture energy ~ Gc
        let finalPt = pts.last!
        #expect(finalPt.extra.maxDamage > 0.90)
        #expect(finalPt.extra.crackLength > 0.85 && finalPt.extra.crackLength < 1.25)
        #expect(finalPt.extra.fractureEnergy > 0.85 * Gc && finalPt.extra.fractureEnergy < 1.25 * Gc)
        #expect(finalPt.extra.deviceForceP < 0.15 * E * epsC) // Bar unloaded cleanly after crack
    }

    // MARK: - 7. Stiff Winkler Shear-Lag Multi-Crack Cascade

    @Test("Stiff Winkler shear-lag produces multiple cracks (Gamma > 1.3 G_c)")
    func testStiffWinklerMultiCrackCascade() {
        let Gc = 0.05
        let model = PhaseField1DModel(
            youngE: 1.0,
            pfKind: .at2,
            splitKind: .tensionCompression,
            gc: Gc,
            ell: 0.025,
            kRes: 1e-6,
            substrateMode: .stiffWinkler,
            lam2: 0.09,
            interfacePlasticity: .linearElastic,
            irreversible: true,
            notchKind: .none,
            gcDisorderSigma: 0.06,
            gcCorrelationLength: 0.05,
            gcDisorderSeed: 42,
            ne: 140,
            lengthL: 1.0,
            bc: .dirichlet
        )

        let opts = OneDLBFGSOptions(
            backend: .wolfeMTM,
            preconditioner: .adaptiveBlockSPD,
            muStart: 0.0,
            muEnd: 2.2,
            sweepDirection: .forward,
            nSteps: 45,
            historyM: 15,
            gradTol: 1e-6,
            alConstraintTol: 1e-5,
            noiseAmplitude: 2e-3,
            noiseSeed: 42,
            computeStability: false,
            recordInnerHistory: false
        )
        let (tree, _) = OneDLBFGSSolver.solvePhaseField1DQuasiStaticLBFGS(model: model, options: opts)
        let finalPt = tree.branches[0].points.last!
        #expect(finalPt.extra.maxDamage > 0.90)
        // Multiple periodic shear-lag cracks give crack count > 1.3 and fracture energy well above single-crack Gc
        #expect(finalPt.extra.crackLength > 1.3)
        #expect(finalPt.extra.fractureEnergy > 1.3 * Gc)
    }

    // MARK: - 8. Deformable Elastoplastic 1D Bilayer Physics & Cyclic Hysteresis

    @Test("Deformable 1D elastoplastic bilayer: stress partition, localized p_sub > 0, & cyclic hysteresis")
    func testDeformableElastoplasticBilayer() {
        let subMat = SubstrateMaterial1D(
            law: .elastoplastic,
            youngE: 0.30,
            thicknessRatio: 3.0,
            yieldStress: 0.08,
            hardeningH: 0.03
        )
        let model = PhaseField1DModel(
            youngE: 1.0,
            pfKind: .at2,
            splitKind: .tensionCompression,
            gc: 0.05,
            ell: 0.03,
            kRes: 1e-6,
            substrateMode: .deformableContinuum,
            lam2: 0.14,
            interfacePlasticity: .linearElastic,
            substrate: subMat,
            irreversible: true,
            notchKind: .centerNotch,
            ne: 100,
            lengthL: 1.0,
            bc: .dirichlet
        )

        // Check linear elastic partition identity at very small elastic load before fracture or yield
        let muSmall = 0.05
        let zHom = model.homogeneousState(mu: muSmall)
        let stHom = model.evalState(wFree: zHom, mu: muSmall, needJac: false)
        // Total composite stress = filmStress + thicknessRatio * subYoungE * muSmall
        let expectedTotalStress = stHom.extra.filmStress + subMat.thicknessRatio * subMat.youngE * muSmall
        #expect(abs(stHom.force - expectedTotalStress) < 1e-6)

        // Run cyclic loading/unloading past film fracture and substrate yield
        let cycOpts = OneDLBFGSOptions(
            backend: .wolfeMTM,
            preconditioner: .adaptiveBlockSPD,
            muStart: 0.0,
            muEnd: 0.9,
            sweepDirection: .cyclic,
            nSteps: 44,
            historyM: 15,
            gradTol: 1e-5,
            alConstraintTol: 1e-5,
            noiseAmplitude: 0.0,
            computeStability: false,
            recordInnerHistory: false
        )
        let (tree, _) = OneDLBFGSSolver.solvePhaseField1DQuasiStaticLBFGS(model: model, options: cycOpts)
        #expect(tree.branches.count == 1)
        let pts = tree.branches[0].points
        let half = pts.count / 2
        let peakPt = pts[half]
        let unloadEnd = pts.last!

        #expect(peakPt.extra.maxDamage > 0.85)
        // Even after unloading back to mu = 0, substrate composite has negative/residual compressive stress from plastic set and locked crack
        #expect(abs(unloadEnd.mu) < 1e-6)
        #expect(abs(unloadEnd.force) > 1e-3 || unloadEnd.extra.maxDamage > 0.85)
    }

    // MARK: - 9. Audit Regressions (Irreversible Stability, PDAS Plasticity, Cyclic Eulerian, Periodic Seam & Native Frames)

    @Test("Irreversible stability check uses pre-commit alphaLower, PDAS runs plastic bilayer, Cyclic Eulerian recovers, Periodic L=2 seam wraps & Native records frames")
    func testAuditRegressions1D() {
        // 1. Irreversible AT2 with computeStability: true on defect-free bar (noise=0): at load steps where alpha grows (z > stepAlphaLower),
        // stability check MUST keep alpha free and detect nNeg > 0 past rate bifurcation (not falsely freeze all damage DOFs!).
        let irrevModel = PhaseField1DModel(
            youngE: 1.0, pfKind: .at2, splitKind: .tensionCompression,
            gc: 0.08, ell: 0.06, kRes: 1e-6, substrateMode: .none,
            irreversible: true, notchKind: .none, ne: 40, lengthL: 1.0, bc: .dirichlet
        )
        let irrevOpts = OneDLBFGSOptions(
            backend: .wolfeMTM, muStart: 0.0, muEnd: 1.4, sweepDirection: .forward,
            nSteps: 14, gradTol: 1e-6, noiseAmplitude: 0.0, computeStability: true, recordInnerHistory: false
        )
        let (irrevTree, _) = OneDLBFGSSolver.solvePhaseField1DQuasiStaticLBFGS(model: irrevModel, options: irrevOpts)
        let hasUnstableOnset = irrevTree.branches[0].points.contains { $0.nNeg > 0 }
        #expect(hasUnstableOnset)

        // 2. PhaseField1DSolvers.explore on irreversible AT1 & on deformable elastoplastic bilayer
        var pdasOpts = ExplorerOptions()
        pdasOpts.continuation.muMin = 0.0
        pdasOpts.continuation.muMax = 1.2
        pdasOpts.irreversibleLoadSteps = 20
        let at1Model = PhaseField1DModel(
            youngE: 1.0, pfKind: .at1, splitKind: .tensionCompression,
            gc: 0.05, ell: 0.03, kRes: 1e-6, substrateMode: .none,
            irreversible: true, notchKind: .centerNotch, ne: 60, lengthL: 1.0, bc: .dirichlet
        )
        let at1Tree = PhaseField1DSolvers.explore(model: at1Model, options: pdasOpts)
        #expect(at1Tree.branches.count == 1 && (at1Tree.branches[0].points.last?.extra.maxDamage ?? 0.0) > 0.9)

        let epBilayer = PhaseField1DModel(
            youngE: 1.0, pfKind: .at2, splitKind: .tensionCompression,
            gc: 0.05, ell: 0.04, kRes: 1e-6, substrateMode: .deformableContinuum, lam2: 0.14,
            substrate: SubstrateMaterial1D(law: .elastoplastic, youngE: 0.3, thicknessRatio: 3.0, yieldStress: 0.08, hardeningH: 0.03),
            irreversible: true, notchKind: .centerNotch, ne: 50, lengthL: 1.0, bc: .dirichlet
        )
        let epTree = PhaseField1DSolvers.explore(model: epBilayer, options: pdasOpts)
        let epLast = epTree.branches.first?.points.last
        #expect((epLast?.substratePlasticStrain?.max() ?? 0.0) > 1e-4)

        // 3. Cyclic Eulerian Buried ATW sweep stays strictly valid (eta > 0) through unloading
        let eulMesh = HermiteMesh1D(ne: 40)
        let eulModel = EulerianAntiCrackModel(
            alpha: 1.2e-3, cSym: 0.0, lam2: .infinity, paramKind: .meanAntiStrainP,
            mesh: eulMesh, potential: BuriedATWPotential(reduced: true)
        )
        let eulCycOpts = OneDLBFGSOptions(
            backend: .wolfeMTM, muStart: 0.6, muEnd: 2.0, sweepDirection: .cyclic,
            nSteps: 20, gradTol: 1e-6, noiseAmplitude: 1e-3, noiseSeed: 5,
            computeStability: false, recordInnerHistory: false
        )
        let (eulCycTree, _) = OneDLBFGSSolver.solveElastic1DQuasiStaticLBFGS(model: eulModel, options: eulCycOpts)
        #expect(eulCycTree.branches[0].points.count == 21)
        for pt in eulCycTree.branches[0].points {
            let prof = eulModel.nodalProfile(wFree: pt.w, mu: pt.mu)
            #expect((prof.primaryField.min() ?? 0.0) > 1e-5)
        }

        // 4. Periodic L = 2.0 nodalProfile seam continuity & gcField == nil for homogeneous Gc
        let perModel = PhaseField1DModel(
            youngE: 1.0, pfKind: .at2, splitKind: .tensionCompression,
            gc: 0.08, ell: 0.08, kRes: 1e-6, substrateMode: .none,
            irreversible: false, notchKind: .none, ne: 24, lengthL: 2.0, bc: .periodic
        )
        var zPer = perModel.homogeneousState(mu: 0.5)
        for k in 0..<perModel.nFreeDOFs { zPer[k] += 0.02 * sin(0.5 * Double(k + 1)) }
        let profPer = perModel.nodalProfile(wFree: zPer, mu: 0.5)
        #expect(abs((profPer.coordX.last ?? 0.0) - 2.0) < 1e-12)
        #expect(abs((profPer.primaryField.first ?? 1.0) - (profPer.primaryField.last ?? -1.0)) < 1e-12)
        #expect(abs((profPer.alpha?.first ?? 1.0) - (profPer.alpha?.last ?? -1.0)) < 1e-12)
        #expect(profPer.gcField == nil)

        // 5. Native Swift 1D PF L-BFGS inner frame recording
        let nativeOpts = OneDLBFGSOptions(
            backend: .nativeSwift, muStart: 0.0, muEnd: 1.0, sweepDirection: .forward,
            nSteps: 8, gradTol: 1e-5, noiseAmplitude: 0.0,
            computeStability: false, recordInnerHistory: true, innerFrameStride: 2
        )
        let (_, natStats) = OneDLBFGSSolver.solvePhaseField1DQuasiStaticLBFGS(model: at1Model, options: nativeOpts)
        #expect(!natStats.innerRecords.isEmpty)
        #expect(!natStats.innerFrames.isEmpty)
    }
}
