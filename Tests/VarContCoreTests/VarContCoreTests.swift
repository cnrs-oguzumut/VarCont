import Testing
import Foundation
@testable import VarContCore

@Suite("VarContCore Verification & Paper Parity Suite")
struct VarContCoreTests {

    // MARK: - 1. Jet2 AutoDiff & Expression Compiler

    @Test("Expression parser precedence, implicit multiplication, and Jet2 exactness")
    func testExpressionAutoDiff() throws {
        // -x^2 must parse as -(x^2), not (-x)^2
        let negSq = try CompiledExpression(source: "-x^2", variableNames: ["x"])
        let jNeg = negSq.evaluate(3.0)
        #expect(abs(jNeg.v - (-9.0)) < 1e-14)
        #expect(abs(jNeg.d1 - (-6.0)) < 1e-14)
        #expect(abs(jNeg.d2 - (-2.0)) < 1e-14)

        // Right-associative power: 2^3^2 = 512
        let rightPow = try CompiledExpression(source: "2^3^2 + 0*x", variableNames: ["x"])
        #expect(abs(rightPow.evaluate(1.0).v - 512.0) < 1e-12)

        // Negative exponent and implicit multiplication: 2x^-1 + 3(x + 1)
        let impl = try CompiledExpression(source: "2x^-1 + 3(x + 1)", variableNames: ["x"])
        let jImpl = impl.evaluate(2.0)
        #expect(abs(jImpl.v - (1.0 + 9.0)) < 1e-14)
        #expect(abs(jImpl.d1 - (-0.5 + 3.0)) < 1e-14)
        #expect(abs(jImpl.d2 - (0.5)) < 1e-14)

        // powConst at x = 0 and x < 0 must NOT produce NaN for integer exponents
        let st21Custom = try CustomExpressionPotential(formula: "e^2 / (2 + e^2)")
        let st21Exact = ST21Potential()
        for e in [-2.5, -1.0, 0.0, 0.5, 1.25, 4.0] {
            let c = st21Custom.evaluate(e)
            let ex = st21Exact.evaluate(e)
            #expect(c.v.isFinite && c.d1.isFinite && c.d2.isFinite)
            #expect(abs(c.v - ex.v) < 1e-13)
            #expect(abs(c.d1 - ex.d1) < 1e-13)
            #expect(abs(c.d2 - ex.d2) < 1e-13)
        }

        // Smooth 2-well custom formula with named parameter `a`
        let twoWellCustom = try CustomExpressionPotential(
            formula: "(1 - 1/eta)^2 * (eta - a)^2",
            parameters: ["a": 5.0],
            lowerDomainBound: 0.0
        )
        let twoWellExact = Smooth2WellPotential(a: 5.0)
        for eta in [0.5, 1.0, 2.3, 5.0, 6.2] {
            let c = twoWellCustom.evaluate(eta)
            let ex = twoWellExact.evaluate(eta)
            #expect(abs(c.v - ex.v) < 1e-11)
            #expect(abs(c.d1 - ex.d1) < 1e-11)
            #expect(abs(c.d2 - ex.d2) < 1e-10)
        }

        // Transcendental mix vs finite differences
        let mix = try CompiledExpression(source: "exp(-0.5*x^2) + log(x + 2) + sin(2x) - tanh(x) + sqrt(x + 3) + atan(x)", variableNames: ["x"])
        let h = 1e-6
        for x in [0.4, 1.3] {
            let j0 = mix.evaluate(x)
            let jp = mix.evaluate(x + h)
            let jm = mix.evaluate(x - h)
            let fd1 = (jp.v - jm.v) / (2.0 * h)
            let fd2 = (jp.d1 - jm.d1) / (2.0 * h)
            #expect(abs(j0.d1 - fd1) < 1e-8)
            #expect(abs(j0.d2 - fd2) < 1e-8)
        }

        // Domain violation produces NaN cleanly
        let logExpr = try CompiledExpression(source: "log(x)", variableNames: ["x"])
        #expect(!logExpr.evaluate(-0.5).isFinite)

        // Parameter collision throws clean error
        #expect(throws: ExpressionError.self) {
            _ = try CompiledExpression(source: "e^2", variableNames: ["e"], parameters: ["e": 1.0])
        }
    }

    // MARK: - 2. Graded-Mesh Finite Difference Verification (R, K, R_mu, force)

    @Test("Graded-mesh FD verification of E, R, K, R_mu, and conjugate force")
    func testGradedMeshFD() throws {
        let mesh = HermiteMesh1D(ne: 24, beta: 1.5, center: false)
        let customPot = try CustomExpressionPotential(formula: "e^2 / (2 + e^2)")

        let models: [(String, any VariationalModel, Double, Double)] = [
            ("Lagrangian ST21 Sec4", LagrangianST21Model(lam1: 0.03, lam2: 0.5, mesh: mesh, potential: ST21Potential()), 1.4, 0.01),
            ("Lagrangian Custom", LagrangianST21Model(lam1: 0.03, lam2: 0.5, mesh: mesh, potential: customPot), 1.4, 0.01),
            ("Eulerian Buried ATW p", EulerianAntiCrackModel(alpha: 2e-3, cSym: 0.0, paramKind: .meanAntiStrainP, mesh: mesh, potential: BuriedATWPotential(reduced: true)), 1.8, 0.002),
            ("Eulerian SignSym lam", EulerianAntiCrackModel(alpha: 5e-3, cSym: 0.5, paramKind: .lengthLam, mesh: mesh, potential: BuriedATWPotential(reduced: true)), 0.55, 0.002),
        ]

        // Deterministic small perturbation vector
        var w = Array(repeating: 0.0, count: mesh.nFree)
        for i in 0..<w.count {
            w[i] = sin(Double(i + 1) * 1.37)
        }

        for (name, model, mu, amp) in models {
            let wScaled = w.map { $0 * amp }
            let st = model.evalState(wFree: wScaled, mu: mu, needJac: true)
            #expect(st.valid, "\(name) state must be valid")
            let K = st.stiffness!
            let Rmu = st.residualMu!

            // Check force = dE/dmu
            let hMu = 1e-6
            let stP = model.evalState(wFree: wScaled, mu: mu + hMu, needJac: false)
            let stM = model.evalState(wFree: wScaled, mu: mu - hMu, needJac: false)
            let fdForce = (stP.energy - stM.energy) / (2.0 * hMu)
            #expect(abs(st.force - fdForce) < 1e-6 * max(1.0, abs(fdForce)), "\(name) force mismatch")

            // Check R_mu = dR/dmu
            let fdRmu = zip(stP.residual, stM.residual).map { ($0 - $1) / (2.0 * hMu) }
            let errRmu = zip(Rmu, fdRmu).map { abs($0 - $1) }.max() ?? 0.0
            let scaleRmu = Rmu.map { abs($0) }.max() ?? 1.0
            #expect(errRmu < 1e-5 * max(1.0, scaleRmu), "\(name) R_mu mismatch: \(errRmu)")

            // Directional derivative checks for R and K along random direction v
            var v = Array(repeating: 0.0, count: mesh.nFree)
            for i in 0..<v.count { v[i] = cos(Double(i + 1) * 2.13) * 0.05 }
            let hW = 1e-6
            let wp = zip(wScaled, v).map { $0 + hW * $1 }
            let wm = zip(wScaled, v).map { $0 - hW * $1 }
            let swp = model.evalState(wFree: wp, mu: mu, needJac: false)
            let swm = model.evalState(wFree: wm, mu: mu, needJac: false)

            let dotRV = zip(st.residual, v).reduce(0.0) { $0 + $1.0 * $1.1 }
            let fdDE = (swp.energy - swm.energy) / (2.0 * hW)
            #expect(abs(dotRV - fdDE) < 1e-6 * max(1.0, abs(fdDE)), "\(name) R mismatch")

            let kv = K.matVec(v)
            let fdKv = zip(swp.residual, swm.residual).map { ($0 - $1) / (2.0 * hW) }
            let errK = zip(kv, fdKv).map { abs($0 - $1) }.max() ?? 0.0
            let scaleK = kv.map { abs($0) }.max() ?? 1.0
            #expect(errK < 1e-5 * max(1.0, scaleK), "\(name) K mismatch: \(errK)")
        }
    }

    // MARK: - 3. ST21 Section 3 Parity (n=1 & midpoint-pinned n=2 -v)

    @Test("ST21 §3 exact 6-digit parity (n=1 folds/Maxwells & pinned n=2 -v)")
    func testST21Sec3Parity() {
        let mesh = HermiteMesh1D(ne: 160)
        let model = LagrangianST21Model(lam1: 0.02236, lam2: .infinity, mesh: mesh)
        let bifs = ContinuationEngine.findTrivialBifurcations(model: model, muMin: 0.5, muMax: 8.0, nScan: 260)

        let n1Bifs = bifs.filter { $0.modeN == 1 }
        #expect(n1Bifs.count == 2)
        #expect(abs(n1Bifs[0].muC - 0.82129995) < 1e-5)
        #expect(abs(n1Bifs[1].muC - 6.77658946) < 1e-5)

        let sw1 = ContinuationEngine.branchSwitchFromTrivial(model: model, bif: n1Bifs[0], sign: 1, delta: 0.03, thetaMu: 0.05)!
        var opts1 = ContinuationOptions(muMin: 0.1, muMax: 25.0, dsInit: 0.06, dsMax: 0.4, maxSteps: 900, thetaMu: 0.05)
        opts1.muBifStart = n1Bifs[0].muC
        let br1 = ContinuationEngine.continueBranch(
            model: model, wStart: sw1.w, muStart: sw1.mu, tWStart: sw1.tW, tMuStart: sw1.tMu,
            label: "n=1", modeN: 1, sign: 1, options: opts1
        )
        #expect(br1.reconnected)
        #expect(br1.folds.count == 2)
        let folds1 = br1.folds.map(\.mu).sorted()
        #expect(abs(folds1[0] - 0.559293) < 2e-5)
        #expect(abs(folds1[1] - 18.774815) < 2e-4)

        let maxwells1 = br1.maxwells.map(\.mu).sorted()
        #expect(maxwells1.count == 2)
        #expect(abs(maxwells1[0] - 0.596813) < 2e-5)
        #expect(abs(maxwells1[1] - 12.716402) < 2e-4)

        // Check n=2 midpoint-pinned (-v)
        let n2Bifs = bifs.filter { $0.modeN == 2 }
        #expect(n2Bifs.count == 2)
        #expect(abs(n2Bifs[0].muC - 0.83606591) < 1e-5)
        let midPin = [mesh.midpointDisplacementFreeDOF!]
        let sw2 = ContinuationEngine.branchSwitchFromTrivial(
            model: model, bif: n2Bifs[0], sign: -1, delta: 0.03, thetaMu: 0.05, pinDOFs: midPin
        )!
        var opts2 = opts1
        opts2.pinDOFs = midPin
        opts2.muBifStart = n2Bifs[0].muC
        let br2 = ContinuationEngine.continueBranch(
            model: model, wStart: sw2.w, muStart: sw2.mu, tWStart: sw2.tW, tMuStart: sw2.tMu,
            label: "n=2 (-v)", modeN: 2, sign: -1, options: opts2
        )
        #expect(br2.reconnected)
        let folds2 = br2.folds.map(\.mu).sorted()
        #expect(folds2.count == 2)
        #expect(abs(folds2[0] - 0.717703) < 2e-5)
        #expect(abs(folds2[1] - 8.556234) < 2e-4)

        // Verify generalized kappa_H1 agrees in sign with kappa_raw
        let stablePt = br1.points.first { $0.nNeg == 0 && $0.ampS > 0.5 }!
        let stCheck = model.evalState(wFree: stablePt.w, mu: stablePt.mu, needJac: true)
        let kH1 = AccelerateLA.smallestGeneralizedEigenvalue(stCheck.stiffness!, metric: mesh.S)
        #expect(kH1 > 0.0)

        // Regression test: upper folds of ST21 §3 n=1 and n=2 MUST NOT be misclassified as secondary BPs!
        let sec1 = RecursiveExplorer.detectSecondaryBifurcations(model: model, branch: br1, thetaMu: 0.05)
        let sec2 = RecursiveExplorer.detectSecondaryBifurcations(model: model, branch: br2, thetaMu: 0.05)
        #expect(sec1.isEmpty, "ST21 §3 n=1 upper fold must not be flagged as a secondary BP")
        #expect(sec2.isEmpty, "ST21 §3 n=2 (-v) upper fold must not be flagged as a secondary BP")
    }

    // MARK: - 4. ST21 Section 4 Parity + Recursive Secondary Bifurcation Discovery

    @Test("ST21 §4 exact parity (n=3, 4) and automatic recursive secondary BP continuation")
    func testST21Sec4AndRecursiveSecondaryBPs() {
        let mesh = HermiteMesh1D(ne: 180)
        let model = LagrangianST21Model(lam1: 0.0167, lam2: 0.45, mesh: mesh)
        let bifs = ContinuationEngine.findTrivialBifurcations(model: model, muMin: 0.85, muMax: 3.1, nScan: 300)

        let n4Lower = bifs.first { $0.modeN == 4 }!
        let n3Lower = bifs.first { $0.modeN == 3 }!
        #expect(abs(n4Lower.muC - 0.897334) < 1e-5)
        #expect(abs(n3Lower.muC - 0.903472) < 1e-5)

        // Run full recursive explorer up to depth 2 on ST21 Sec 4!
        var cont = ContinuationOptions(
            muMin: 0.5, muMax: 4.0, dsInit: 0.05, dsMax: 0.25, maxSteps: 650, thetaMu: 0.5
        )
        cont.trackedEigsCount = 10
        let expOpts = ExplorerOptions(
            muScanMin: 0.85,
            muScanMax: 1.05,
            nScanTrivial: 180,
            maxPrimaryModes: 4,
            maxDepth: 2,
            maxTotalBranches: 18,
            traceBothSignsForEvenModes: true,
            traceBothSignsForOddModes: false,
            traceBothSignsForSecondary: true,
            deduplicateMirrorTwins: false,
            autoPinEvenInteriorModes: false,
            continuation: cont
        )

        let tree = RecursiveExplorer.explore(model: model, options: expOpts)

        // Check n=3 and n=4 primary branches match paper reconnections & min dE
        let br3 = tree.branches.first { $0.depth == 1 && $0.modeN == 3 }!
        let br4 = tree.branches.first { $0.depth == 1 && $0.modeN == 4 }!
        #expect(br3.reconnected)
        #expect(br4.reconnected)
        #expect(abs((br3.points.last?.mu ?? 0) - 2.926673) < 2e-4)
        #expect(abs((br4.points.last?.mu ?? 0) - 2.997374) < 2e-4)
        let minDE3 = br3.points.map(\.extra.dE).min()!
        let minDE4 = br4.points.map(\.extra.dE).min()!
        #expect(abs(minDE3 - (-0.079442)) < 2e-4)
        #expect(abs(minDE4 - (-0.077426)) < 2e-4)

        // Verify genuine secondary bifurcation points were automatically discovered and traced to Depth 2!
        #expect(!tree.secondaryBifurcations.isEmpty, "ST21 §4 multi-mode branches must yield verified secondary BPs")
        for bp in tree.secondaryBifurcations {
            #expect(bp.fredholmRatio < 0.02)
        }
        let depth2Branches = tree.branches.filter { $0.depth == 2 }
        #expect(!depth2Branches.isEmpty, "RecursiveExplorer must automatically trace Depth-2 child branches")
        #expect(depth2Branches.contains { $0.points.count >= 10 }, "At least one Depth-2 branch should have >= 10 points")
        for child in depth2Branches {
            #expect(child.points.count >= 5)
        }
    }

    // MARK: - 5. Eulerian Buried ATW & ST21 & Sign-Symmetric & Fine Mesh (Ne=320 Sparse LUTPP)

    @Test("Eulerian Buried ATW exact 6-digit parity + fine-mesh Ne=320 Sparse LUTPP")
    func testEulerianBuriedATWParity() {
        let mesh = HermiteMesh1D(ne: 160)
        let model = EulerianAntiCrackModel(
            alpha: 1.2e-3, cSym: 0.0, paramKind: .meanAntiStrainP,
            mesh: mesh, potential: BuriedATWPotential(reduced: true)
        )
        let bifs = ContinuationEngine.findTrivialBifurcations(model: model, muMin: 1.1, muMax: 2.9, nScan: 220)
        let n1 = bifs.filter { $0.modeN == 1 }
        #expect(n1.count == 2)
        #expect(abs(n1[0].muC - 1.464946) < 2e-5)
        #expect(abs(n1[1].muC - 2.486586) < 2e-5)

        let sw = ContinuationEngine.branchSwitchFromTrivial(model: model, bif: n1[0], sign: 1, delta: 0.03, thetaMu: 1.0)!
        var opts = ContinuationOptions(muMin: 0.8, muMax: 3.2, dsInit: 0.04, dsMax: 0.2, maxSteps: 600, thetaMu: 1.0)
        opts.muBifStart = n1[0].muC
        let br = ContinuationEngine.continueBranch(
            model: model, wStart: sw.w, muStart: sw.mu, tWStart: sw.tW, tMuStart: sw.tMu,
            label: "ATW n=1", modeN: 1, sign: 1, options: opts
        )
        #expect(br.reconnected)
        let folds = br.folds.map(\.mu).sorted()
        #expect(folds.count == 2)
        #expect(abs(folds[0] - 1.174815) < 2e-5)
        #expect(abs(folds[1] - 2.716173) < 2e-5)

        let maxwells = br.maxwells.map(\.mu).sorted()
        #expect(maxwells.count == 2)
        #expect(abs(maxwells[0] - 1.238783) < 2e-5)
        #expect(abs(maxwells[1] - 2.650241) < 2e-5)

        // Verify Eulerian measures beta_S and nu_S are finite and in [0, 1]
        let midPt = br.points[br.points.count / 2]
        #expect(midPt.extra.betaS.isFinite && midPt.extra.betaS > 0.0 && midPt.extra.betaS < 1.0)
        #expect(midPt.extra.nuS.isFinite && midPt.extra.nuS > 0.0 && midPt.extra.nuS < 1.0)

        // Verify interior peak n=2 (-v): Goldstone neutral-mode check classifies upper arch as stable
        // and recovers both Maxwell (ΔE = 0) points, while lower barrier legs remain unstable.
        let n2 = bifs.filter { $0.modeN == 2 }
        #expect(n2.count == 2)
        let midPin = [mesh.midpointDisplacementFreeDOF!]
        let sw2 = ContinuationEngine.branchSwitchFromTrivial(
            model: model, bif: n2[0], sign: -1, delta: 0.03, thetaMu: 1.0, pinDOFs: midPin
        )!
        var opts2 = opts
        opts2.pinDOFs = midPin
        opts2.muBifStart = n2[0].muC
        let br2 = ContinuationEngine.continueBranch(
            model: model, wStart: sw2.w, muStart: sw2.mu, tWStart: sw2.tW, tMuStart: sw2.tMu,
            label: "ATW n=2 (-v)", modeN: 2, sign: -1, options: opts2
        )
        #expect(br2.reconnected)
        #expect(br2.folds.count == 2)
        let stableCount2 = br2.points.filter { $0.nNeg == 0 }.count
        let unstableCount2 = br2.points.filter { $0.nNeg > 0 }.count
        #expect(stableCount2 >= 8, "Narrow interior peak arch of n=2 (-v) should be neutrally stable")
        #expect(unstableCount2 >= 4, "Lower barrier legs and boundary-attracted wide peak must remain unstable")
        #expect(br2.maxwells.count == 1, "Left Maxwell crossing on neutrally-stable narrow interior peak must be detected")
        #expect(abs(br2.maxwells[0].mu - 1.368) < 0.01)

        // Fine mesh Ne = 320 (nFree = 640 > 260, exercises macOS 15.5+ SparseFactorizationLUTPP path!)
        let fineMesh = HermiteMesh1D(ne: 320)
        let fineModel = EulerianAntiCrackModel(
            alpha: 1.2e-3, cSym: 0.0, paramKind: .meanAntiStrainP,
            mesh: fineMesh, potential: BuriedATWPotential(reduced: true)
        )
        let fineBifs = ContinuationEngine.findTrivialBifurcations(model: fineModel, muMin: 1.35, muMax: 1.55, nScan: 40)
        let swFine = ContinuationEngine.branchSwitchFromTrivial(model: fineModel, bif: fineBifs[0], sign: 1, delta: 0.03, thetaMu: 1.0)!
        var fineOpts = ContinuationOptions(muMin: 0.8, muMax: 3.2, dsInit: 0.04, dsMax: 0.2, maxSteps: 600, thetaMu: 1.0)
        fineOpts.muBifStart = fineBifs[0].muC
        let brFine = ContinuationEngine.continueBranch(
            model: fineModel, wStart: swFine.w, muStart: swFine.mu, tWStart: swFine.tW, tMuStart: swFine.tMu,
            label: "ATW fine", modeN: 1, sign: 1, options: fineOpts
        )
        #expect(brFine.reconnected)
        let fineFolds = brFine.folds.map(\.mu).sorted()
        #expect(fineFolds.count == 2)
        #expect(abs(fineFolds[0] - 1.174815) < 5e-5)
        #expect(abs(fineFolds[1] - 2.716173) < 5e-5)
    }

    @Test("Eulerian ST21 & Sign-Symmetric BC (c_sym = 0.5) parity")
    func testEulerianST21AndSignSym() {
        // Eulerian ST21
        let mesh160 = HermiteMesh1D(ne: 160)
        let modelST = EulerianAntiCrackModel(
            alpha: 1e-3, cSym: 0.0, paramKind: .meanAntiStrainP,
            mesh: mesh160, potential: ST21EulerianPotential()
        )
        let bifs = ContinuationEngine.findTrivialBifurcations(model: modelST, muMin: 1.6, muMax: 3.8, nScan: 200)
        let n1 = bifs.filter { $0.modeN == 1 }
        #expect(n1.count == 2)
        #expect(abs(n1[0].muC - 1.850632) < 3e-5)
        #expect(abs(n1[1].muC - 3.491183) < 3e-5)

        let sw = ContinuationEngine.branchSwitchFromTrivial(model: modelST, bif: n1[0], sign: 1, delta: 0.03, thetaMu: 0.3)!
        var opts = ContinuationOptions(muMin: 1.2, muMax: 4.2, dsInit: 0.04, dsMax: 0.25, maxSteps: 600, thetaMu: 0.3)
        opts.muBifStart = n1[0].muC
        let br = ContinuationEngine.continueBranch(
            model: modelST, wStart: sw.w, muStart: sw.mu, tWStart: sw.tW, tMuStart: sw.tMu,
            label: "Eul ST21", modeN: 1, sign: 1, options: opts
        )
        #expect(br.reconnected)
        let folds = br.folds.map(\.mu).sorted()
        #expect(abs(folds[0] - 1.777614) < 5e-5)
        #expect(abs(folds[1] - 3.605055) < 5e-5)
        let maxwells = br.maxwells.map(\.mu).sorted()
        #expect(abs(maxwells[0] - 1.793726) < 5e-5)
        #expect(abs(maxwells[1] - 3.568681) < 5e-5)

        // Sign-Symmetric BC (c_sym = 0.5) via RecursiveExplorer unfolded path
        let mesh120 = HermiteMesh1D(ne: 120)
        let modelSym = EulerianAntiCrackModel(
            alpha: 5e-3, cSym: 0.5, paramKind: .meanAntiStrainP,
            mesh: mesh120, potential: BuriedATWPotential(reduced: true)
        )
        let symOpts = ExplorerOptions(
            muScanMin: 1.15,
            muScanMax: 3.0,
            maxDepth: 1,
            continuation: ContinuationOptions(muMin: 1.15, muMax: 3.0, dsInit: 0.04, dsMax: 0.15, maxSteps: 400, thetaMu: 1.0),
            initialMuForNoTrivial: 1.3
        )
        let tree = RecursiveExplorer.explore(model: modelSym, options: symOpts)
        #expect(tree.branches.count == 1)
        let maxPhi = tree.branches[0].points.map(\.extra.phiL1).max() ?? 0.0
        #expect(abs(maxPhi - 0.2331) < 5e-3)
        // Verify merged unfolded branch has consistent tMu orientation (no spurious sign flip at muInit)
        let tMus = tree.branches[0].points.map(\.tMu)
        #expect(tMus.allSatisfy { $0 > 0.0 } || tMus.allSatisfy { $0 < 0.0 })
    }

    // MARK: - 6. Reviewer Coverage: Exporters, Measures, Singular Custom Formulas, Odd-Ne Midpoint, Edge Cases

    @Test("Exporters (CSV/JSON/LaTeX), BifurcationMeasure, Custom Potential Continuation & Edge Cases")
    func testExportersMeasuresAndEdgeCases() throws {
        // AutoDiff & parser edge cases
        let sci = try CompiledExpression(source: "1e-3 + 2e - 1 + sin(e)^2 + --e", variableNames: ["e"])
        let jSci = sci.evaluate(1.5)
        let expectedV = 1e-3 + 3.0 - 1.0 + pow(sin(1.5), 2.0) + 1.5
        #expect(abs(jSci.v - expectedV) < 1e-13)

        let absX = try CompiledExpression(source: "abs(x)", variableNames: ["x"])
        let jAbs0 = absX.evaluate(0.0)
        #expect(jAbs0.v == 0.0 && jAbs0.d1.isNaN && jAbs0.d2.isNaN)

        let absX2 = try CompiledExpression(source: "abs(x^2)", variableNames: ["x"])
        let jAbsX2 = absX2.evaluate(0.0)
        #expect(jAbsX2.v == 0.0 && jAbsX2.d1 == 0.0 && abs(jAbsX2.d2 - 2.0) < 1e-14)

        let powFrac = try CompiledExpression(source: "x^2.5", variableNames: ["x"])
        let jPow0 = powFrac.evaluate(0.0)
        #expect(jPow0.v == 0.0 && jPow0.d1 == 0.0 && jPow0.d2 == 0.0)

        let powVar = try CompiledExpression(source: "x^(1 + x)", variableNames: ["x"])
        #expect(abs(powVar.evaluate(2.0).v - 8.0) < 1e-13)

        // Custom ST21 spinodal should detect upper bound = +infinity (not fake finite scanRange.upperBound)
        let customST21 = try CustomExpressionPotential(formula: "e^2 / (2 + e^2)")
        #expect(customST21.spinodalInterval != nil)
        #expect(customST21.spinodalInterval!.1.isInfinite)

        // Singular / overflowing custom potentials must return invalid state cleanly without crashing
        let meshOdd = HermiteMesh1D(ne: 25)
        let singularPot = try CustomExpressionPotential(formula: "1 / (e - 0.5)")
        let singularModel = LagrangianST21Model(lam1: 0.05, lam2: .infinity, mesh: meshOdd, potential: singularPot)
        let stSing = singularModel.evalState(wFree: Array(repeating: 0.0, count: meshOdd.nFree), mu: 0.5, needJac: true)
        #expect(!stSing.valid)

        let overflowPot = try CustomExpressionPotential(formula: "exp(800 * e)")
        let overflowModel = LagrangianST21Model(lam1: 0.05, lam2: .infinity, mesh: meshOdd, potential: overflowPot)
        let stOver = overflowModel.evalState(wFree: Array(repeating: 0.0, count: meshOdd.nFree), mu: 2.0, needJac: true)
        #expect(!stOver.valid)

        // Odd-Ne midpoint field evaluation matches analytical linear profile exactly
        let linModel = LagrangianST21Model(lam1: 0.05, lam2: .infinity, mesh: meshOdd, potential: customST21)
        let stOdd = linModel.evalState(wFree: Array(repeating: 0.0, count: meshOdd.nFree), mu: 1.25, needJac: true)
        #expect(stOdd.valid)
        #expect(abs(stOdd.extra.fieldMid - 1.25) < 1e-13)
        let prof = linModel.nodalProfile(wFree: Array(repeating: 0.0, count: meshOdd.nFree), mu: 1.25)
        #expect(prof.coordX.count == 26 && abs(prof.stretchF[0] - 2.25) < 1e-13)

        // Analytical bifurcations & original Buried ATW
        let anBifs = linModel.analyticalBifurcations(nModes: 3, epsMax: 10.0)
        #expect(!anBifs.isEmpty)
        let origATW = BuriedATWPotential(reduced: false)
        #expect(origATW.evaluate(1.5).v.isFinite)

        // End-to-end continuation with CustomExpressionPotential + Exporters + Measures
        let meshSmall = HermiteMesh1D(ne: 60)
        let customModel = LagrangianST21Model(lam1: 0.04, lam2: 0.6, mesh: meshSmall, potential: customST21)
        let opts = ExplorerOptions(
            muScanMin: 0.85, muScanMax: 1.3, nScanTrivial: 80,
            maxPrimaryModes: 2, maxDepth: 2, maxTotalBranches: 6,
            continuation: ContinuationOptions(muMin: 0.5, muMax: 4.5, dsInit: 0.06, dsMax: 0.25, maxSteps: 300, thetaMu: 0.5)
        )
        let tree = RecursiveExplorer.explore(model: customModel, options: opts)
        #expect(!tree.branches.isEmpty)

        // Verify all BifurcationMeasures evaluate cleanly
        if let firstPt = tree.branches.first?.points.first {
            for m in BifurcationMeasure.allCases {
                let v = m.value(for: firstPt, ne: meshSmall.ne)
                if m != .betaS && m != .nuS {
                    #expect(v.isFinite, "Measure \(m.rawValue) should be finite")
                }
            }
        }
        for bp in tree.secondaryBifurcations {
            #expect(abs(BifurcationMeasure.ampS.value(for: bp, ne: meshSmall.ne) - meshSmall.normS(bp.w)) < 1e-12)
            if bp.eigIndex > 0 {
                #expect(BifurcationMeasure.kappaRaw.value(for: bp, ne: meshSmall.ne) < 0.0)
            }
        }

        // Verify CSV, JSON, and LaTeX export
        let csv = BranchExporter.exportCSV(tree: tree, ne: meshSmall.ne)
        #expect(csv.hasPrefix("branch_label,depth,mode_n,sign,mu,"))
        #expect(csv.split(separator: "\n").count > 10)

        let jsonData = try BranchExporter.exportJSON(tree: tree)
        let decoded = try JSONDecoder().decode(BranchExporter.JSONReceipt.self, from: jsonData)
        #expect(decoded.branches.count == tree.branches.count)

        let latex = BranchExporter.exportLaTeXSummary(tree: tree, paramSymbol: "\\bar{\\varepsilon}")
        #expect(latex.contains("Folds ($\\bar{\\varepsilon}$)"))
        #expect(!latex.contains("\\(paramSymbol)"))
    }

    // MARK: - 8. State-Dependent Gradient Weight h(e) / h(eta): FD, TB93 Type B, and Eq. 5 vs Eq. 4

    @Test("State-dependent gradient h(e)/h(eta): FD verification, TB93 Type B parity, and Eq. 5 vs Eq. 4")
    func testStateDependentGradientWeight() throws {
        // 1. Finite-difference verification on graded mesh for BOTH Lagrangian and Eulerian with non-constant h
        let gradedMesh = HermiteMesh1D(ne: 14, beta: 1.1, center: false)
        let n = gradedMesh.nFree
        var wTest = Array(repeating: 0.0, count: n)
        for i in 0..<n {
            wTest[i] = 0.025 * sin(Double(i + 1) * 0.71)
        }
        let hFD = 1e-6

        // 1a. Lagrangian with TB93 Type B W(e) and h(e) = 0.5 * e / (1 + e)^3
        let tbW = try CustomExpressionPotential(
            formula: "6 * (ln(1 + e) - e / (1 + e))",
            variableNames: ["e", "eps", "x"],
            lowerDomainBound: -1.0,
            scanRange: 0.05...6.0
        )
        let tbH = try CustomExpressionPotential(
            formula: "0.5 * e / (1 + e)^3",
            variableNames: ["e", "eps", "x"],
            lowerDomainBound: 0.0,
            scanRange: 0.05...6.0
        )
        let lagModel = LagrangianST21Model(lam1: 0.05, lam2: 0.8, mesh: gradedMesh, potential: tbW, gradientWeight: tbH)
        let stLag = lagModel.evalState(wFree: wTest, mu: 1.35, needJac: true)
        #expect(stLag.valid)

        // Check R = dE/dw, K = dR/dw (including cross-term c12!), R_mu = dR/dmu, sigma = dE/dmu
        let stLagP = lagModel.evalState(wFree: wTest, mu: 1.35 + hFD, needJac: false)
        let stLagM = lagModel.evalState(wFree: wTest, mu: 1.35 - hFD, needJac: false)
        let sigFD = (stLagP.energy - stLagM.energy) / (2.0 * hFD)
        #expect(abs(stLag.force - sigFD) < 1e-6 * max(1.0, abs(sigFD)))
        for k in 0..<n {
            let rMuFD = (stLagP.residual[k] - stLagM.residual[k]) / (2.0 * hFD)
            #expect(abs(stLag.residualMu![k] - rMuFD) < 1e-5 * max(1.0, abs(rMuFD)))
        }
        for idx in [0, 3, n / 2, n - 1] {
            var wp = wTest; wp[idx] += hFD
            var wm = wTest; wm[idx] -= hFD
            let sp = lagModel.evalState(wFree: wp, mu: 1.35, needJac: false)
            let sm = lagModel.evalState(wFree: wm, mu: 1.35, needJac: false)
            let rFD = (sp.energy - sm.energy) / (2.0 * hFD)
            #expect(abs(stLag.residual[idx] - rFD) < 1e-6 * max(1.0, abs(rFD)))
            for row in max(0, idx - 3)...min(n - 1, idx + 3) {
                let kFD = (sp.residual[row] - sm.residual[row]) / (2.0 * hFD)
                let kAna = stLag.stiffness![min(row, idx), max(row, idx)]
                #expect(abs(kAna - kFD) < 1e-5 * max(1.0, abs(kFD)))
            }
        }

        // 1b. Eulerian with Eq. (5) W(eta) = eta * f(1/eta - 1) and h(eta) = 1 / eta^5
        let eq5W = try CustomExpressionPotential(
            formula: "eta * (1/eta - 1)^2 / (2 + (1/eta - 1)^2)",
            variableNames: ["eta", "u", "e", "x"],
            lowerDomainBound: 0.0,
            scanRange: 0.1...4.0
        )
        let eq5H = try CustomExpressionPotential(
            formula: "1 / eta^5",
            variableNames: ["eta", "u", "e", "x"],
            lowerDomainBound: 0.0,
            scanRange: 0.1...4.0
        )
        let eulModel = EulerianAntiCrackModel(
            alpha: 0.002, cSym: 0.0, paramKind: .lengthLam,
            mesh: gradedMesh, potential: eq5W, gradientWeight: eq5H
        )
        let lamTest = 2.15
        let stEul = eulModel.evalState(wFree: wTest, mu: lamTest, needJac: true)
        #expect(stEul.valid)
        let stEulP = eulModel.evalState(wFree: wTest, mu: lamTest + hFD, needJac: false)
        let stEulM = eulModel.evalState(wFree: wTest, mu: lamTest - hFD, needJac: false)
        let pFD = (stEulP.energy - stEulM.energy) / (2.0 * hFD)
        #expect(abs(stEul.force - pFD) < 1e-6 * max(1.0, abs(pFD)))
        for k in 0..<n {
            let rMuFD = (stEulP.residual[k] - stEulM.residual[k]) / (2.0 * hFD)
            #expect(abs(stEul.residualMu![k] - rMuFD) < 1e-5 * max(1.0, abs(rMuFD)))
        }
        for idx in [0, 3, n / 2, n - 1] {
            var wp = wTest; wp[idx] += hFD
            var wm = wTest; wm[idx] -= hFD
            let sp = eulModel.evalState(wFree: wp, mu: lamTest, needJac: false)
            let sm = eulModel.evalState(wFree: wm, mu: lamTest, needJac: false)
            let rFD = (sp.energy - sm.energy) / (2.0 * hFD)
            #expect(abs(stEul.residual[idx] - rFD) < 1e-6 * max(1.0, abs(rFD)))
            for row in max(0, idx - 3)...min(n - 1, idx + 3) {
                let kFD = (sp.residual[row] - sm.residual[row]) / (2.0 * hFD)
                let kAna = stEul.stiffness![min(row, idx), max(row, idx)]
                #expect(abs(kAna - kFD) < 1e-5 * max(1.0, abs(kFD)))
            }
        }

        // 2. Exact 6-digit parity with Triantafyllidis & Bardenhagen (1993) §4.3 Type B (p. 286, L = 96)
        let meshTB = HermiteMesh1D(ne: 120)
        let modelTB = LagrangianST21Model(lam1: 1.0 / 96.0, lam2: .infinity, mesh: meshTB, potential: tbW, gradientWeight: tbH)
        let bifsTB = ContinuationEngine.findTrivialBifurcations(model: modelTB, muMin: 0.999, muMax: 1.003, nScan: 200)
        let expectedTB = [1.000089, 1.000357, 1.000804, 1.001430]
        #expect(bifsTB.count >= 4)
        for m in 0..<4 {
            #expect(abs(bifsTB[m].muC - expectedTB[m]) < 2e-6, "TB93 Type B e_\(m+1) mismatch: \(bifsTB[m].muC) vs \(expectedTB[m])")
        }

        // 3. Exact Proposition 1 Coordinate-Invariance Parity: Eq. (5) on Eulerian y-grid vs Eq. (4) on Lagrangian X-grid!
        let meshProp = HermiteMesh1D(ne: 100)
        let lam1Prop = 0.04
        let modelEq4 = LagrangianST21Model(lam1: lam1Prop, lam2: .infinity, mesh: meshProp, potential: ST21Potential())
        let modelEq5 = EulerianAntiCrackModel(
            alpha: lam1Prop * lam1Prop, cSym: 0.0, paramKind: .lengthLam,
            mesh: meshProp, potential: eq5W, gradientWeight: eq5H
        )
        let bifsEq4 = ContinuationEngine.findTrivialBifurcations(model: modelEq4, muMin: 0.80, muMax: 1.20, nScan: 120)
        let bifsEq5 = ContinuationEngine.findTrivialBifurcations(model: modelEq5, muMin: 1.80, muMax: 2.20, nScan: 120)
        #expect(!bifsEq4.isEmpty && !bifsEq5.isEmpty)
        // Exact coordinate relation: lam_c (Eq. 5) == 1 + epsBar_c (Eq. 4)!
        #expect(abs(bifsEq5[0].muC - (1.0 + bifsEq4[0].muC)) < 2e-6, "Eq. 5 BP must equal 1 + Eq. 4 BP")

        // Trace n=1 branch on both Eq. (4) and Eq. (5) and compare exact left fold!
        let sw4 = ContinuationEngine.branchSwitchFromTrivial(model: modelEq4, bif: bifsEq4[0], sign: 1, delta: 0.03, thetaMu: 0.5)!
        let sw5 = ContinuationEngine.branchSwitchFromTrivial(model: modelEq5, bif: bifsEq5[0], sign: 1, delta: 0.03, thetaMu: 0.5)!
        var opts4 = ContinuationOptions(muMin: 0.5, muMax: 1.5, dsInit: 0.04, dsMax: 0.12, maxSteps: 120, thetaMu: 0.5)
        opts4.muBifStart = bifsEq4[0].muC
        var opts5 = ContinuationOptions(muMin: 1.5, muMax: 2.5, dsInit: 0.04, dsMax: 0.12, maxSteps: 120, thetaMu: 0.5)
        opts5.muBifStart = bifsEq5[0].muC
        let br4 = ContinuationEngine.continueBranch(model: modelEq4, wStart: sw4.w, muStart: sw4.mu, tWStart: sw4.tW, tMuStart: sw4.tMu, label: "Eq4", modeN: 1, sign: 1, options: opts4)
        let br5 = ContinuationEngine.continueBranch(model: modelEq5, wStart: sw5.w, muStart: sw5.mu, tWStart: sw5.tW, tMuStart: sw5.tMu, label: "Eq5", modeN: 1, sign: 1, options: opts5)
        #expect(!br4.folds.isEmpty && !br5.folds.isEmpty)
        let fold4 = br4.folds.map(\.mu).min()!
        let fold5 = br5.folds.map(\.mu).min()!
        #expect(abs(fold5 - (1.0 + fold4)) < 5e-5, "Eq. 5 fold \(fold5) must match 1 + Eq. 4 fold \(1.0 + fold4)")
    }
}
