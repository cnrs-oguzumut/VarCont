import Testing
import Foundation
@testable import VarContCore

@Suite("Parameter Sweep Core")
struct ParameterSweepTests {

    private func makePoint(
        mu: Double,
        energy: Double = 0.0,
        force: Double = 0.0,
        dE: Double = 0.0,
        maxDamage: Double = 0.0,
        crackLength: Double = 0.0,
        maxAbsWz: Double = 0.0,
        bendingEnergy: Double = 0.0,
        solverConverged: Double = .nan,
        isFold: Bool = false
    ) -> BranchPoint {
        var extra = StateExtra.zero
        extra.deviceForceP = force
        extra.dE = dE
        extra.maxDamage = maxDamage
        extra.crackLength = crackLength
        extra.maxAbsWz = maxAbsWz
        extra.bendingEnergy = bendingEnergy
        extra.solverConverged = solverConverged
        return BranchPoint(
            mu: mu,
            w: [0.0],
            energy: energy,
            force: force,
            ampS: 0.0,
            kappaRaw: 1.0,
            kappaH1: 1.0,
            nNeg: 0,
            tMu: 1.0,
            isFold: isFold,
            lowestEigs: [],
            extra: extra
        )
    }

    @Test("Axis generator handles linear, log exact endpoints, guards, explicit lists, and integer dedup")
    func testAxisGenerator() {
        // Linear
        let lin = SweepAxisGenerator.generate(spacing: .linear, start: 0.1, end: 0.5, count: 5, explicitText: "")
        guard case .success(let linVals) = lin else { Issue.record("Expected linear success"); return }
        #expect(linVals.count == 5)
        #expect(linVals.first == 0.1)
        #expect(linVals.last == 0.5)
        #expect(abs(linVals[2] - 0.3) < 1e-12)

        // Log exact endpoints
        let lg = SweepAxisGenerator.generate(spacing: .logarithmic, start: 1e-4, end: 1e-1, count: 4, explicitText: "")
        guard case .success(let lgVals) = lg else { Issue.record("Expected log success"); return }
        #expect(lgVals.count == 4)
        #expect(lgVals[0] == 1e-4)
        #expect(lgVals[3] == 1e-1)
        #expect(abs(lgVals[1] - 1e-3) < 1e-12)

        // Log non-positive guard
        let badLog = SweepAxisGenerator.generate(spacing: .logarithmic, start: 0.0, end: 1.0, count: 4, explicitText: "")
        if case .success = badLog { Issue.record("Expected log failure for start=0") }

        // Explicit list with scientific notation, commas, semicolons, whitespace
        let exp = SweepAxisGenerator.generate(spacing: .explicitList, start: 0, end: 1, count: 2, explicitText: "5e-2, 0.1;  0.25\n1.5")
        guard case .success(let expVals) = exp else { Issue.record("Expected explicit list success"); return }
        #expect(expVals == [0.05, 0.1, 0.25, 1.5])

        // Explicit list bad token
        let badExp = SweepAxisGenerator.generate(spacing: .explicitList, start: 0, end: 1, count: 2, explicitText: "0.1, abc, 0.3")
        if case .success = badExp { Issue.record("Expected explicit list failure") }

        // Integer rounding & order-preserving deduplication
        let ints = SweepAxisGenerator.generate(spacing: .linear, start: 10.0, end: 12.0, count: 6, explicitText: "", isInteger: true)
        guard case .success(let intVals) = ints else { Issue.record("Expected integer success"); return }
        #expect(intVals == [10.0, 11.0, 12.0])
    }

    @Test("Summary extractor handles compression peaks, pre-notches, unreported convergence, refined folds, and empty branches")
    func testSummaryExtractorEdgeCases() {
        // Pure compression (negative deviceForceP), pre-notched step 0 (maxDamage == 1.0), unreported solverConverged (.nan)
        let p0 = makePoint(mu: 0.0, energy: 0.0, force: 0.0, maxDamage: 1.0, crackLength: 1.0, maxAbsWz: 0.0, solverConverged: .nan)
        let p1 = makePoint(mu: -0.2, energy: 0.2, force: -1.5, maxDamage: 1.0, crackLength: 1.02, maxAbsWz: 0.05, solverConverged: .nan)
        let p2 = makePoint(mu: -0.4, energy: 0.3, force: -2.8, maxDamage: 1.0, crackLength: 1.50, maxAbsWz: 0.18, solverConverged: .nan)
        let p3 = makePoint(mu: -0.6, energy: 0.25, force: -0.9, maxDamage: 1.0, crackLength: 2.20, maxAbsWz: 0.25, solverConverged: .nan)
        let foldPt = makePoint(mu: -0.4, energy: 0.3, force: -2.8, maxDamage: 1.0, crackLength: 1.50)

        let br = Branch(label: "Compression", muStart: 0.0, points: [p0, p1, p2, p3], folds: [foldPt])
        let tree = BifurcationTree(branches: [br], elapsedSeconds: 3.5)
        let summary = SweepSummaryExtractor.extract(
            from: tree, ne: 100, elapsedSeconds: 4.0,
            formulation: .phaseField2D, hasBuckling: true, hasSubstrate: false
        )

        #expect(summary.peakForce == -2.8)
        #expect(summary.muAtPeakForce == -0.4)
        #expect(summary.damageOnsetMu.isNaN)   // Pre-notched -> NaN, not 0.0
        #expect(summary.nucleationMu.isNaN)    // Pre-notched -> NaN, not 0.0
        #expect(summary.propagationOnsetMu.isFinite && summary.propagationOnsetMu < -0.2 && summary.propagationOnsetMu > -0.4)
        #expect(summary.convergedStepPercent.isNaN) // Unreported -> NaN, not 0%
        #expect(summary.foldCount == 1)        // Counted from branch.folds, not pt.isFold
        #expect(summary.peakAbsWz == 0.25)

        // Finite solverConverged reporting (2 of 4 converged = 50%)
        let cPts = [
            makePoint(mu: 0.0, force: 0.0, solverConverged: 1.0),
            makePoint(mu: 0.5, force: 1.0, solverConverged: 1.0),
            makePoint(mu: 1.0, force: 2.0, solverConverged: 0.0),
            makePoint(mu: 1.5, force: 0.5, solverConverged: 0.0)
        ]
        let cTree = BifurcationTree(branches: [Branch(label: "LBFGS", muStart: 0.0, points: cPts)])
        let cSum = SweepSummaryExtractor.extract(from: cTree, ne: 50, elapsedSeconds: 1.0)
        #expect(abs(cSum.convergedStepPercent - 50.0) < 1e-12)

        // Empty branches fallback to trivialSamples
        let tTree = BifurcationTree(
            trivialSamples: [
                makePoint(mu: 0.0, energy: 0.0, force: 0.0),
                makePoint(mu: 1.0, energy: 0.5, force: 1.2)
            ],
            branches: []
        )
        let tSum = SweepSummaryExtractor.extract(from: tTree, ne: 40, elapsedSeconds: 0.5)
        #expect(tSum.branchCount == 0)
        #expect(tSum.peakForce == 1.2)
        #expect(tSum.finalEnergy == 0.5)
    }

    @Test("Ensemble aggregator handles descending mu, adaptive partial endpoints, cyclic curves, Welford stats, and multi-branch rejection")
    func testEnsembleAggregator() {
        // Descending monotonic curves (like compression buckling) with different end points (no extrapolation!)
        let t1 = SweepScalarTree(ne: 40, branches: [
            SweepScalarBranch(label: "R1", points: [
                SweepScalarPoint(from: makePoint(mu: 0.0, force: 0.0)),
                SweepScalarPoint(from: makePoint(mu: -1.0, force: -2.0))
            ])
        ])
        let t2 = SweepScalarTree(ne: 40, branches: [
            SweepScalarBranch(label: "R2", points: [
                SweepScalarPoint(from: makePoint(mu: 0.0, force: 0.0)),
                SweepScalarPoint(from: makePoint(mu: -0.5, force: -2.0))
            ])
        ])
        guard let band = SweepEnsembleAggregator.aggregateCurves(trees: [t1, t2], xMeasure: .mu, yMeasure: .force, nSamples: 5) else {
            Issue.record("Expected ensemble band")
            return
        }
        #expect(!band.parameterizedByProgress)
        // At x = -1.0, only t1 covers it (no extrapolation of t2!)
        let leftBin = band.points.first!
        #expect(leftBin.sampleCount == 1)
        #expect(leftBin.stdY == 0.0)
        #expect(abs(leftBin.meanY - (-2.0)) < 1e-12)
        // At x = 0.0, both cover it
        let rightBin = band.points.last!
        #expect(rightBin.sampleCount == 2)
        #expect(abs(rightBin.meanY) < 1e-12)
        // At x = -0.5: t1 = -1.0, t2 = -2.0 -> mean = -1.5, sample std = sqrt(0.5)
        let midBin = band.points.first { abs($0.x - (-0.5)) < 1e-9 }!
        #expect(midBin.sampleCount == 2)
        #expect(abs(midBin.meanY - (-1.5)) < 1e-12)
        #expect(abs(midBin.stdY - sqrt(0.5)) < 1e-12)

        // Non-monotonic cyclic loop falls back to progress parameterization
        let cyc1 = SweepScalarTree(ne: 20, branches: [
            SweepScalarBranch(label: "C1", points: [
                SweepScalarPoint(from: makePoint(mu: 0.0, force: 0.0)),
                SweepScalarPoint(from: makePoint(mu: 1.0, force: 2.0)),
                SweepScalarPoint(from: makePoint(mu: 0.0, force: 0.5))
            ])
        ])
        let cycBand = SweepEnsembleAggregator.aggregateCurves(trees: [cyc1], xMeasure: .mu, yMeasure: .force, nSamples: 11)
        #expect(cycBand?.parameterizedByProgress == true)

        // Multi-branch continuation returns nil
        let mb = SweepScalarTree(ne: 20, branches: [
            SweepScalarBranch(label: "B1", points: [SweepScalarPoint(from: makePoint(mu: 0.0)), SweepScalarPoint(from: makePoint(mu: 1.0))]),
            SweepScalarBranch(label: "B2", points: [SweepScalarPoint(from: makePoint(mu: 0.0)), SweepScalarPoint(from: makePoint(mu: 1.0))])
        ])
        #expect(SweepEnsembleAggregator.aggregateCurves(trees: [mb], xMeasure: .mu, yMeasure: .force) == nil)
    }

    @Test("CSV formatter & RFC-4180 parser handle BOM, CRLF, quotes, non-finite blanks, and error line numbers")
    func testCSVFormatterAndParser() {
        let row = SweepSummaryCSVRow(
            runIndex: 0,
            label: "Gc=0.5, ell=0.04",
            status: "completed",
            parameterValues: ["0.5", "0.04"],
            summary: SweepRunSummary(peakForce: 1.25, nucleationMu: .nan, branchCount: 1, foldCount: 0, elapsedSeconds: 2.5)
        )
        let csv = SweepCSVFormatter.summaryCSV(
            parameterColumns: ["Gc", "ell"],
            rows: [row],
            metrics: [.peakForce, .nucleationMu, .branchCount]
        )
        #expect(csv.contains("\"Gc=0.5, ell=0.04\""))
        #expect(csv.contains("1.25,,1")) // NaN formatted as empty string

        // Parse with UTF-8 BOM, CRLF, quoted commas
        let raw = "\u{FEFF}label,Gc,ell\r\n\"A,1\",0.25,0.04\r\nB,0.5,0.08\r\n\r\n"
        guard case .success(let parsed) = SweepCSVFormatter.parseCustomTableCSV(raw) else {
            Issue.record("Expected CSV parse success")
            return
        }
        #expect(parsed.headers == ["label", "Gc", "ell"])
        #expect(parsed.rows.count == 2)
        #expect(parsed.rows[0] == ["A,1", "0.25", "0.04"])

        // Column mismatch reports line number
        let bad = "a,b\n1,2\n3\n"
        guard case .failure(let err) = SweepCSVFormatter.parseCustomTableCSV(bad) else {
            Issue.record("Expected mismatch failure")
            return
        }
        #expect(err == .columnCountMismatch(line: 3, expected: 2, actual: 1))
    }

    @Test("End-to-end 1D Phase-Field G_c sweep exhibits monotonic sqrt(G_c) peak stress scaling")
    func testEndToEnd1DPhaseFieldSweep() {
        let gcs = [0.25, 0.5, 1.0]
        var peaks: [Double] = []
        for gc in gcs {
            let model = PhaseField1DModel(
                youngE: 1.0,
                pfKind: .at1,
                gc: gc,
                ell: 0.05,
                kRes: 1e-6,
                substrateMode: .stiffWinkler,
                lam2: 1.0,
                irreversible: true,
                ne: 40,
                lengthL: 1.0,
                bc: .dirichlet
            )
            let opts = OneDLBFGSOptions(
                backend: .nativeSwift,
                muStart: 0.0,
                muEnd: 3.5,
                sweepDirection: .forward,
                nSteps: 35,
                maxItersPerStep: 200,
                gradTol: 1e-5,
                computeStability: false,
                recordInnerHistory: false,
                emitLiveInnerStates: false
            )
            let (tree, st) = OneDLBFGSSolver.solvePhaseField1DQuasiStaticLBFGS(model: model, options: opts)
            let summary = SweepSummaryExtractor.extract(
                from: tree, ne: model.referenceElementCount, elapsedSeconds: st.elapsedSeconds,
                formulation: .phaseField1D, hasBuckling: false, hasSubstrate: true
            )
            #expect(summary.peakForce.isFinite && summary.peakForce > 0)
            peaks.append(summary.peakForce)
        }
        #expect(peaks[0] < peaks[1])
        #expect(peaks[1] < peaks[2])
    }

    @Test("1D Elastic Chain (LagrangianST21Model) λ₁ sweep: multi-branch extraction & NaN inapplicable fields")
    func test1DElasticChainLambda1Sweep() {
        let lam1Values = [0.015, 0.03, 0.06]
        let mesh = HermiteMesh1D(ne: 40)
        var csvRows: [SweepSummaryCSVRow] = []
        var firstBPs: [Double] = []

        for (idx, l1) in lam1Values.enumerated() {
            let model = LagrangianST21Model(lam1: l1, lam2: .infinity, mesh: mesh, potential: ST21Potential())
            let opts = ExplorerOptions(
                muScanMin: 0.2,
                muScanMax: 2.0,
                nScanTrivial: 120,
                maxPrimaryModes: 3,
                maxDepth: 1,
                maxTotalBranches: 6,
                continuation: ContinuationOptions(
                    muMin: 0.0, muMax: 2.2, dsInit: 0.05, dsMin: 1e-4, dsMax: 0.2, maxSteps: 200,
                    computeH1: false, refineFolds: true, refineMaxwells: true
                )
            )
            let tree = RecursiveExplorer.explore(model: model, options: opts)
            let scalar = SweepScalarTree(
                from: tree, ne: model.referenceElementCount, elapsedSeconds: tree.elapsedSeconds,
                formulation: .lagrangian, hasBuckling: false, hasSubstrate: false
            )
            let summary = SweepSummaryExtractor.extract(from: scalar)

            // Multi-branch curves must all be returned
            let allCurves = scalar.allBranchCurvesXY(xMeasure: .mu, yMeasure: .deltaEnergy, includeTrivial: true)
            #expect(allCurves.count >= 2)
            #expect(summary.branchCount >= 1)
            #expect(summary.firstBifurcationMu.isFinite)
            #expect(summary.peakForce.isFinite)
            #expect(summary.minDeltaEnergy.isFinite)
            #expect(summary.maxAmpS.isFinite && summary.maxAmpS > 0)

            // Inapplicable PF/buckling/substrate metrics must be .nan (never 0.0!)
            #expect(summary.finalMaxDamage.isNaN)
            #expect(summary.finalCrackLength.isNaN)
            #expect(summary.peakCrackLength.isNaN)
            #expect(summary.finalElasticEnergy.isNaN)
            #expect(summary.finalFractureEnergy.isNaN)
            #expect(summary.finalFilmStress.isNaN)
            #expect(summary.peakAbsWz.isNaN)
            #expect(summary.maxBendingEnergy.isNaN)
            #expect(summary.convergedStepPercent.isNaN)

            firstBPs.append(summary.firstBifurcationMu)
            csvRows.append(SweepSummaryCSVRow(runIndex: idx, label: "lam1=\(l1)", status: "completed", parameterValues: [String(l1)], summary: summary))
        }

        // Larger gradient regularization λ₁ delays the first bifurcation to higher strain μ
        #expect(firstBPs[0] <= firstBPs[1] + 1e-4)
        #expect(firstBPs[1] <= firstBPs[2] + 1e-4)

        let csv = SweepCSVFormatter.summaryCSV(
            parameterColumns: ["lam1"],
            rows: csvRows,
            metrics: [.peakForce, .firstBifurcationMu, .minDeltaEnergy, .branchCount, .foldCount, .maxwellCount]
        )
        #expect(csv.contains("first_bifurcation_mu"))
        #expect(csv.contains("lam1=0.015"))
    }

    @Test("1D Eulerian Anti-Crack Chain (EulerianAntiCrackModel) α sweep & CSV round-trip")
    func test1DEulerianChainAlphaSweep() {
        let alphas = [1e-3, 4e-3]
        let mesh = HermiteMesh1D(ne: 40)
        var curveRuns: [SweepCurveCSVRun] = []

        for (idx, a) in alphas.enumerated() {
            let model = EulerianAntiCrackModel(
                alpha: a, cSym: 0.0, lam2: .infinity, paramKind: .meanAntiStrainP,
                mesh: mesh, potential: ST21EulerianPotential()
            )
            let opts = ExplorerOptions(
                muScanMin: 0.1,
                muScanMax: 1.5,
                nScanTrivial: 100,
                maxPrimaryModes: 2,
                maxDepth: 1,
                maxTotalBranches: 4,
                continuation: ContinuationOptions(
                    muMin: 0.05, muMax: 1.8, dsInit: 0.05, dsMin: 1e-4, dsMax: 0.2, maxSteps: 180,
                    computeH1: false, refineFolds: true, refineMaxwells: false
                )
            )
            let tree = RecursiveExplorer.explore(model: model, options: opts)
            let scalar = SweepScalarTree(
                from: tree, ne: model.referenceElementCount, elapsedSeconds: tree.elapsedSeconds,
                formulation: .eulerian, hasBuckling: false, hasSubstrate: false
            )
            let summary = SweepSummaryExtractor.extract(from: scalar)
            #expect(summary.peakForce.isFinite)
            #expect(summary.finalMaxDamage.isNaN)
            #expect(summary.firstBifurcationMu.isFinite || summary.branchCount == 0)

            curveRuns.append(SweepCurveCSVRun(runIndex: idx, label: "alpha=\(a)", parameterValues: [String(a)], tree: scalar))
        }

        let curvesCSV = SweepCSVFormatter.curvesCSV(parameterColumns: ["alpha"], runs: curveRuns, measures: [.mu, .force, .deltaEnergy])
        guard case .success(let parsed) = SweepCSVFormatter.parseCustomTableCSV(curvesCSV) else {
            Issue.record("Failed to parse generated curves CSV")
            return
        }
        #expect(!parsed.rows.isEmpty)
        #expect(parsed.headers.contains("branch_label"))
    }

    @Test("1D Phase-Field 2×2 Grid sweep (G_c × ℓ) follows √(G_c / ℓ) peak stress trend")
    func test1DPhaseFieldGridSweep() {
        let gcs = [0.25, 0.5]
        let ells = [0.04, 0.08]
        var peakGrid: [[Double]] = Array(repeating: Array(repeating: 0.0, count: 2), count: 2)

        for (iy, ell) in ells.enumerated() {
            for (ix, gc) in gcs.enumerated() {
                let model = PhaseField1DModel(
                    youngE: 1.0, pfKind: .at1, gc: gc, ell: ell, kRes: 1e-6,
                    substrateMode: .stiffWinkler, lam2: 1.0, irreversible: true,
                    ne: 40, lengthL: 1.0, bc: .dirichlet
                )
                let opts = OneDLBFGSOptions(
                    backend: .nativeSwift, muStart: 0.0, muEnd: 3.5, sweepDirection: .forward,
                    nSteps: 30, maxItersPerStep: 200, gradTol: 1e-5, computeStability: false,
                    recordInnerHistory: false, emitLiveInnerStates: false
                )
                let (tree, st) = OneDLBFGSSolver.solvePhaseField1DQuasiStaticLBFGS(model: model, options: opts)
                let summary = SweepSummaryExtractor.extract(
                    from: tree, ne: model.referenceElementCount, elapsedSeconds: st.elapsedSeconds,
                    formulation: .phaseField1D, hasBuckling: false, hasSubstrate: true
                )
                #expect(summary.peakForce.isFinite && summary.peakForce > 0)
                #expect(summary.peakAbsWz.isNaN) // non-buckling
                peakGrid[iy][ix] = summary.peakForce
            }
        }
        // Higher G_c increases peak stress at fixed ℓ
        #expect(peakGrid[0][1] > peakGrid[0][0])
        #expect(peakGrid[1][1] > peakGrid[1][0])
        // Larger ℓ lowers peak stress at fixed G_c
        #expect(peakGrid[1][0] < peakGrid[0][0])
        #expect(peakGrid[1][1] < peakGrid[0][1])
    }

    @Test("1D Phase-Field stochastic seed ensemble produces non-zero variance band")
    func test1DPhaseFieldSeedEnsemble() {
        var trees: [SweepScalarTree] = []
        var summaries: [SweepRunSummary] = []

        for seed in 1...4 {
            let model = PhaseField1DModel(
                youngE: 1.0, pfKind: .at1, gc: 0.25, ell: 0.05, kRes: 1e-6,
                substrateMode: .stiffWinkler, lam2: 1.0, irreversible: true,
                gcDisorderSigma: 0.12, gcCorrelationLength: 0.12, gcDisorderSeed: UInt64(seed),
                ne: 40, lengthL: 1.0, bc: .dirichlet
            )
            let opts = OneDLBFGSOptions(
                backend: .nativeSwift, muStart: 0.0, muEnd: 2.5, sweepDirection: .forward,
                nSteps: 25, maxItersPerStep: 200, gradTol: 1e-5, computeStability: false,
                recordInnerHistory: false, emitLiveInnerStates: false
            )
            let (tree, st) = OneDLBFGSSolver.solvePhaseField1DQuasiStaticLBFGS(model: model, options: opts)
            let sc = SweepScalarTree(
                from: tree, ne: model.referenceElementCount, elapsedSeconds: st.elapsedSeconds,
                formulation: .phaseField1D, hasBuckling: false, hasSubstrate: true
            )
            trees.append(sc)
            summaries.append(SweepSummaryExtractor.extract(from: sc))
        }

        guard let band = SweepEnsembleAggregator.aggregateCurves(trees: trees, xMeasure: .mu, yMeasure: .force, nSamples: 50) else {
            Issue.record("Expected ensemble band")
            return
        }
        #expect(band.points.count == 50)
        #expect(band.points.contains { $0.stdY > 1e-6 })

        let agg = SweepEnsembleAggregator.aggregateSummaries(summaries)
        guard let peakStats = agg[.peakForce] else {
            Issue.record("Expected peakForce summary stats")
            return
        }
        #expect(peakStats.count == 4)
        #expect(peakStats.std > 1e-6)
        #expect(peakStats.min <= peakStats.mean && peakStats.mean <= peakStats.max)
    }

    @Test("2D Phase-Field mini sweep (12×12 AT1 L-BFGS) & SweepScalarTree JSON round-trip")
    func test2DPhaseFieldMiniSweep() throws {
        let gcs = [0.3, 0.6]
        var peaks: [Double] = []
        var lastScalar: SweepScalarTree? = nil

        for gc in gcs {
            let mesh = QuadMesh2D(nx: 12, ny: 12, lx: 1.0, ly: 1.0, bcX: .dirichlet, bcY: .natural)
            let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
            let model = PhaseFieldFracture2DModel(
                material: mat,
                pfKind: .at1,
                gc: gc,
                ell: 0.16,
                kRes: 1e-5,
                lam2: .infinity,
                irreversible: true,
                loadingKind: .uniaxialStrain,
                notchKind: .none,
                mesh: mesh
            )
            let opts = PhaseFieldLBFGSOptions(
                muMin: 0.0, muMax: 2.2, nLoadSteps: 14, backend: .nativeSwift,
                maxLBFGSIters: 200, gradTol: 1e-4, noiseAmplitude: 0.01, noiseSeed: 42,
                computeStability: false, recordInnerHistory: false, emitLiveInnerStates: false,
                useGPUAcceleration: false
            )
            let (tree, st) = PhaseFieldLBFGSSolver.runQuasiStatic(model: model, options: opts)
            let sc = SweepScalarTree(
                from: tree, ne: model.referenceElementCount, elapsedSeconds: st.elapsedSeconds,
                formulation: .phaseField2D, hasBuckling: false, hasSubstrate: false
            )
            let summary = SweepSummaryExtractor.extract(from: sc)
            #expect(summary.peakForce.isFinite && summary.peakForce > 0)
            #expect(summary.convergedStepPercent.isFinite)
            #expect(summary.peakAbsWz.isNaN)
            peaks.append(summary.peakForce)
            lastScalar = sc
        }
        #expect(peaks[1] > peaks[0])

        // JSON round-trip preserves formulation metadata & metrics
        if let sc = lastScalar {
            let data = try JSONEncoder().encode(sc)
            let decoded = try JSONDecoder().decode(SweepScalarTree.self, from: data)
            #expect(decoded.formulation == .phaseField2D)
            #expect(decoded.ne == sc.ne)
            #expect(decoded.branches.count == sc.branches.count)
        }
    }

    @Test("Ensemble aggregator handles mixed directions, vertical plateaus, and floating-point jitter")
    func testEnsembleAggregatorHardenedEdgeCases() {
        // Mixed ascending + descending -> progress fallback (does NOT reverse one onto the other)
        let asc = SweepScalarTree(ne: 10, branches: [
            SweepScalarBranch(label: "Asc", points: [
                SweepScalarPoint(from: makePoint(mu: 0.0, force: 0.0)),
                SweepScalarPoint(from: makePoint(mu: 1.0, force: 2.0))
            ])
        ])
        let desc = SweepScalarTree(ne: 10, branches: [
            SweepScalarBranch(label: "Desc", points: [
                SweepScalarPoint(from: makePoint(mu: 1.0, force: 1.0)),
                SweepScalarPoint(from: makePoint(mu: 0.0, force: 0.0))
            ])
        ])
        let mixed = SweepEnsembleAggregator.aggregateCurves(trees: [asc, desc], xMeasure: .mu, yMeasure: .force, nSamples: 5)
        #expect(mixed?.parameterizedByProgress == true)

        // Vertical x-plateau (constant x=0 across multiple rising y points) -> progress fallback
        let vert = SweepScalarTree(ne: 10, branches: [
            SweepScalarBranch(label: "Vert", points: [
                SweepScalarPoint(from: makePoint(mu: 0.0, force: 0.0, crackLength: 0.0)),
                SweepScalarPoint(from: makePoint(mu: 0.5, force: 1.0, crackLength: 0.0)),
                SweepScalarPoint(from: makePoint(mu: 1.0, force: 2.0, crackLength: 0.0)),
                SweepScalarPoint(from: makePoint(mu: 1.5, force: 0.5, crackLength: 1.0))
            ])
        ])
        let vertBand = SweepEnsembleAggregator.aggregateCurves(trees: [vert], xMeasure: .crackLength, yMeasure: .force, nSamples: 9)
        #expect(vertBand?.parameterizedByProgress == true)
    }

    @Test("Strict POSIX dot-decimal parsing, explicit lists, axis edge cases, and JSON/CSV edge cases")
    func testPOSIXParsingAndSerializationEdgeCases() throws {
        // Single-value strict POSIX dot decimals and scientific notation; comma decimals rejected
        #expect(SweepAxisGenerator.parsePOSIXDouble("0.05") == 0.05)
        #expect(SweepAxisGenerator.parsePOSIXDouble("-1.5e-3") == -1.5e-3)
        #expect(SweepAxisGenerator.parsePOSIXDouble("1e-6") == 1e-6)
        #expect(SweepAxisGenerator.parsePOSIXDouble("0,05") == nil)
        #expect(SweepAxisGenerator.parsePOSIXDouble("-1,5e-3") == nil)
        #expect(SweepAxisGenerator.parsePOSIXDouble("abc") == nil)
        #expect(SweepAxisGenerator.parsePOSIXDouble("") == nil)

        // Comma-separated POSIX explicit list
        let listRes = SweepAxisGenerator.generate(spacing: .explicitList, start: 0, end: 1, count: 1, explicitText: "0.05, 0.1, 1.5e-1")
        guard case .success(let listVals) = listRes else {
            Issue.record("Expected POSIX explicit list parse success")
            return
        }
        #expect(listVals.count == 3)
        #expect(abs(listVals[0] - 0.05) < 1e-12)
        #expect(abs(listVals[1] - 0.1) < 1e-12)
        #expect(abs(listVals[2] - 0.15) < 1e-12)

        // Count == 1 & descending linear/log
        if case .success(let single) = SweepAxisGenerator.generate(spacing: .linear, start: 0.42, end: 1.0, count: 1, explicitText: "") {
            #expect(single == [0.42])
        } else { Issue.record("Expected count=1 success") }

        if case .success(let desc) = SweepAxisGenerator.generate(spacing: .linear, start: 2.0, end: 0.0, count: 3, explicitText: "") {
            #expect(desc == [2.0, 1.0, 0.0])
        } else { Issue.record("Expected descending linear success") }

        // SweepRunSummary JSON round-trip with .nan fields
        let sum = SweepRunSummary(peakForce: 1.25, firstBifurcationMu: .nan, nucleationMu: .nan, convergedStepPercent: .nan, branchCount: 2, foldCount: 1, maxwellCount: 1, secondaryBifCount: 3, elapsedSeconds: 0.5)
        let data = try JSONEncoder().encode(sum)
        let decoded = try JSONDecoder().decode(SweepRunSummary.self, from: data)
        #expect(decoded.peakForce == 1.25)
        #expect(decoded.firstBifurcationMu.isNaN)
        #expect(decoded.convergedStepPercent.isNaN)
        #expect(decoded.branchCount == 2 && decoded.maxwellCount == 1 && decoded.secondaryBifCount == 3)

        // CSV parser edge cases: empty input, unterminated quote, doubled quotes
        if case .failure(.emptyInput) = SweepCSVFormatter.parseCustomTableCSV("   \n\n") {} else {
            Issue.record("Expected emptyInput error")
        }
        if case .failure(.unterminatedQuote(line: 2)) = SweepCSVFormatter.parseCustomTableCSV("a,b\n\"oops,1\n") {} else {
            Issue.record("Expected unterminatedQuote error")
        }
        if case .success(let quoted) = SweepCSVFormatter.parseCustomTableCSV("label,Gc\n\"Say \"\"Hi\"\"\",0.5\n") {
            #expect(quoted.rows[0][0] == "Say \"Hi\"")
        } else {
            Issue.record("Expected doubled-quote CSV success")
        }
    }
}
