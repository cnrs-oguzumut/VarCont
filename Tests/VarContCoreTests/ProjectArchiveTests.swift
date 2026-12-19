import Foundation
import Testing
@testable import VarContCore

@Suite("VarCont .vc Binary Archive & Lossless Serialization Suite")
struct ProjectArchiveTests {

    @Test("PackedVectorCodec preserves Double and Float bit patterns including -0.0, NaN, and +-Infinity")
    func testPackedVectorCodecBitExactness() throws {
        // Double edge cases + large array
        var dVals: [Double] = [0.0, -0.0, 1.0, -1.0, .pi, -.greatestFiniteMagnitude, .leastNonzeroMagnitude, .infinity, -.infinity, .nan]
        for i in 0..<10_000 {
            dVals.append(sin(Double(i) * 0.0137) * 1e4 - 0.5 * Double(i))
        }
        let dData = PackedVectorCodec.packDoubles(dVals)
        #expect(dData.count == dVals.count * 8)
        let dDecoded = try PackedVectorCodec.unpackDoubles(dData)
        #expect(dDecoded.count == dVals.count)
        for i in 0..<dVals.count {
            #expect(dDecoded[i].bitPattern == dVals[i].bitPattern)
        }

        // Empty Double vector
        #expect(try PackedVectorCodec.unpackDoubles(PackedVectorCodec.packDoubles([])).isEmpty)

        // Float edge cases + large array
        var fVals: [Float] = [0.0, -0.0, 1.5, -2.25, .infinity, -.infinity, .nan]
        for i in 0..<4096 {
            fVals.append(Float(cos(Double(i) * 0.031)))
        }
        let fData = PackedVectorCodec.packFloats(fVals)
        #expect(fData.count == fVals.count * 4)
        let fDecoded = try PackedVectorCodec.unpackFloats(fData)
        #expect(fDecoded.count == fVals.count)
        for i in 0..<fVals.count {
            #expect(fDecoded[i].bitPattern == fVals[i].bitPattern)
        }

        // Malformed lengths reject cleanly
        #expect(throws: VarContProjectError.self) {
            _ = try PackedVectorCodec.unpackDoubles(Data([1, 2, 3]))
        }
        #expect(throws: VarContProjectError.self) {
            _ = try PackedVectorCodec.unpackFloats(Data([1, 2, 3, 4, 5]))
        }
    }

    @Test("VarContArchiveCodec validates magic header, version, and corrupt zlib payloads")
    func testArchiveHeaderAndErrorHandling() throws {
        struct Sample: Codable, Equatable {
            let title: String
            let values: [Double]
            let nanVal: Double
        }

        let input = Sample(title: "Test Archive", values: (0..<500).map { Double($0) * 0.1 }, nanVal: .nan)
        let compressed = try VarContArchiveCodec.encode(input, compress: true)
        let raw = try VarContArchiveCodec.encode(input, compress: false)
        #expect(compressed.count < raw.count)

        let decComp = try VarContArchiveCodec.decode(Sample.self, from: compressed)
        let decRaw = try VarContArchiveCodec.decode(Sample.self, from: raw)
        #expect(decComp.title == input.title)
        #expect(decComp.values == input.values)
        #expect(decComp.nanVal.isNaN)
        #expect(decRaw.values == input.values)

        // Wrong magic bytes
        var badMagic = compressed
        badMagic[0] = 0x41
        #expect(throws: VarContProjectError.invalidMagic) {
            _ = try VarContArchiveCodec.decode(Sample.self, from: badMagic)
        }

        // Truncated header
        #expect(throws: VarContProjectError.invalidMagic) {
            _ = try VarContArchiveCodec.decode(Sample.self, from: Data([0x56, 0x41]))
        }

        // Unsupported version
        var badVer = compressed
        badVer[8] = 99
        #expect(throws: VarContProjectError.unsupportedVersion(99)) {
            _ = try VarContArchiveCodec.decode(Sample.self, from: badVer)
        }

        // Corrupt compressed payload
        var corruptBody = compressed
        corruptBody[16] ^= 0xFF
        corruptBody[17] ^= 0xFF
        #expect(throws: VarContProjectError.decompressionFailed) {
            _ = try VarContArchiveCodec.decode(Sample.self, from: corruptBody)
        }
    }

    @Test("Lossless BifurcationTree & ContinuationOptions .vc round-trip on 1D ST21 continuation")
    func testContinuationTreeLosslessRoundTrip() throws {
        let model = LagrangianST21Model(
            lam1: 0.0167,
            lam2: 0.45,
            mesh: HermiteMesh1D(ne: 60),
            potential: ST21Potential()
        )
        var opts = ExplorerOptions(
            muScanMin: 0.85,
            muScanMax: 1.05,
            nScanTrivial: 180,
            maxPrimaryModes: 2,
            maxDepth: 2,
            maxTotalBranches: 6,
            continuation: ContinuationOptions(muMin: 0.5, muMax: 3.5, dsInit: 0.05, dsMax: 0.2, maxSteps: 120, thetaMu: 0.5)
        )

        let tree = RecursiveExplorer.explore(model: model, options: opts)
        #expect(!tree.trivialBifurcations.isEmpty)
        #expect(!tree.branches.isEmpty)

        opts.continuation.muBifStart = 0.9
        opts.continuation.startPointOverride = (w: [0.01, -0.02, 0.03], mu: 1.05)

        struct Bundle: Codable {
            let preset: BuiltinPreset
            let cont: ContinuationOptions
            let tree: BifurcationTree
        }
        let orig = Bundle(preset: .st21Sec4, cont: opts.continuation, tree: tree)
        let data = try VarContArchiveCodec.encode(orig, compress: true)
        let decoded = try VarContArchiveCodec.decode(Bundle.self, from: data)

        #expect(decoded.preset == BuiltinPreset.st21Sec4)
        #expect(decoded.cont == opts.continuation)
        #expect(decoded.tree.trivialBifurcations.count == tree.trivialBifurcations.count)
        #expect(decoded.tree.trivialSamples.count == tree.trivialSamples.count)
        #expect(decoded.tree.branches.count == tree.branches.count)
        #expect(decoded.tree.secondaryBifurcations.count == tree.secondaryBifurcations.count)

        for (b0, b1) in zip(tree.branches, decoded.tree.branches) {
            #expect(b0.id == b1.id)
            #expect(b0.label == b1.label)
            #expect(b0.points.count == b1.points.count)
            #expect(b0.folds.count == b1.folds.count)
            #expect(b0.maxwells.count == b1.maxwells.count)
            for (p0, p1) in zip(b0.points, b1.points) {
                #expect(p0.id == p1.id)
                #expect(p0.mu.bitPattern == p1.mu.bitPattern)
                #expect(p0.energy.bitPattern == p1.energy.bitPattern)
                #expect(p0.force.bitPattern == p1.force.bitPattern)
                #expect(p0.kappaRaw.bitPattern == p1.kappaRaw.bitPattern)
                #expect(p0.kappaH1.bitPattern == p1.kappaH1.bitPattern)
                #expect(p0.w.count == p1.w.count)
                for k in 0..<p0.w.count {
                    #expect(p0.w[k].bitPattern == p1.w[k].bitPattern)
                }
            }
        }
        for (s0, s1) in zip(tree.secondaryBifurcations, decoded.tree.secondaryBifurcations) {
            #expect(s0.id == s1.id)
            #expect(s0.mu.bitPattern == s1.mu.bitPattern)
            #expect(s0.nullVector == s1.nullVector)
            #expect(s0.parentTangentW == s1.parentTangentW)
            #expect(s0.tracedChildBranchIDs == s1.tracedChildBranchIDs)
        }
    }

    @Test("Lossless 1D Bilayer Phase-Field + InnerHistory + Plasticity .vc round-trip")
    func testPhaseField1DBilayerArchiveRoundTrip() throws {
        let subMat = SubstrateMaterial1D(
            law: .elastoplastic, youngE: 0.25, thicknessRatio: 3.0, yieldStress: 0.08, hardeningH: 0.02
        )
        let model = PhaseField1DModel(
            youngE: 1.0,
            pfKind: .at1,
            splitKind: .tensionCompression,
            gc: 0.05,
            ell: 0.03,
            kRes: 1e-6,
            substrateMode: .deformableContinuum,
            lam2: 0.14,
            interfacePlasticity: .elastoplastic,
            interfaceYieldStress: 0.25,
            interfaceHardeningH: 0.05,
            substrate: subMat,
            irreversible: true,
            notchKind: .centerNotch,
            ne: 60,
            lengthL: 1.0,
            bc: .dirichlet
        )

        let opts = OneDLBFGSOptions(
            backend: .nativeSwift,
            preconditioner: .adaptiveBlockSPD,
            muStart: 0.0,
            muEnd: 1.2,
            sweepDirection: .forward,
            nSteps: 10,
            historyM: 10,
            gradTol: 1e-5,
            alConstraintTol: 1e-4,
            noiseAmplitude: 0.0,
            noiseSeed: 42,
            computeStability: false,
            recordInnerHistory: true,
            innerFrameStride: 4
        )
        let (tree, inner) = OneDLBFGSSolver.solvePhaseField1DQuasiStaticLBFGS(model: model, options: opts)
        #expect(!tree.branches.isEmpty)
        #expect(!inner.innerRecords.isEmpty)
        #expect(!inner.innerFrames.isEmpty)

        struct PF1DBundle: Codable {
            let tree: BifurcationTree
            let records: [InnerIterationRecord]
            let frames: [InnerMinimizationFrame]
        }
        let encoded = try VarContArchiveCodec.encode(
            PF1DBundle(tree: tree, records: inner.innerRecords, frames: inner.innerFrames), compress: true
        )
        let decoded = try VarContArchiveCodec.decode(PF1DBundle.self, from: encoded)

        let origLast = tree.branches[0].points.last!
        let decLast = decoded.tree.branches[0].points.last!
        #expect(origLast.substrateSlip == decLast.substrateSlip)
        #expect(origLast.substratePlasticStrain == decLast.substratePlasticStrain)
        #expect(decoded.records == inner.innerRecords)
        #expect(decoded.frames.count == inner.innerFrames.count)
        #expect(decoded.frames.last?.zFree == inner.innerFrames.last?.zFree)
        #expect(decoded.frames.last?.substratePlasticStrain == inner.innerFrames.last?.substratePlasticStrain)

        // Verify reconstructed nodalProfile from restored DOF vector & plastic arrays matches exactly
        let profOrig = model.nodalProfile(
            wFree: origLast.w, mu: origLast.mu,
            nodalSlip: origLast.substrateSlip, nodalSubPlastic: origLast.substratePlasticStrain
        )
        let profDec = model.nodalProfile(
            wFree: decLast.w, mu: decLast.mu,
            nodalSlip: decLast.substrateSlip, nodalSubPlastic: decLast.substratePlasticStrain
        )
        #expect(profOrig.alpha == profDec.alpha)
        #expect(profOrig.substratePlasticStrain == profDec.substratePlasticStrain)
        #expect(profOrig.interfaceSlip == profDec.interfaceSlip)
    }

    @Test("Lossless 2D Bilayer BranchPoint with substrateVonMises & deterministic jittered QuadMesh2D")
    func testBilayer2DVonMisesAndJitterRoundTrip() throws {
        let meshA = QuadMesh2D(nx: 8, ny: 6, lx: 1.0, ly: 0.7, bcX: .dirichlet, bcY: .natural, pinRigidModes: false, meshJitter: 0.12)
        let meshB = QuadMesh2D(nx: 8, ny: 6, lx: 1.0, ly: 0.7, bcX: .dirichlet, bcY: .natural, pinRigidModes: false, meshJitter: 0.12)
        #expect(meshA.nodeX == meshB.nodeX)
        #expect(meshA.nodeY == meshB.nodeY)

        let pt = BranchPoint(
            mu: 1.35,
            w: (0..<meshA.nFree).map { sin(Double($0) * 0.1) * 1e-2 },
            energy: 0.42,
            force: 0.87,
            ampS: 0.15,
            kappaRaw: 0.04,
            kappaH1: .nan,
            nNeg: 0,
            tMu: 0.99,
            isFold: false,
            lowestEigs: [0.04, 0.12],
            extra: StateExtra(
                eHom: 0.4, dE: 0.02, maxField: 0.95, minField: 0.0, phiL1: 0.1, normL2: 0.05,
                fieldLeft: 0.0, fieldRight: 0.0, fieldMid: 0.5, lam: 1.35, p: 0.87,
                deviceForceP: 0.87, betaS: 0.0, nuS: 0.0,
                maxDamage: 0.95, crackLength: 1.0, elasticEnergy: 0.22, fractureEnergy: 0.5, filmStress: 0.61
            ),
            substrateSlip: (0..<meshA.nNodes).map { Float($0) * 0.001 },
            substratePlasticStrain: (0..<meshA.nNodes).map { Float($0) * 0.002 },
            substrateVonMises: (0..<meshA.nNodes).map { Float($0) * 0.05 + 0.1 },
            escapeEigenmode: (0..<meshA.nNodes).map { sin(Float($0) * 0.2) },
            escapeLambda1: -0.0425,
            escapeNNeg: 3
        )

        let packed = try VarContArchiveCodec.encode(pt, compress: true)
        let unpacked = try VarContArchiveCodec.decode(BranchPoint.self, from: packed)
        #expect(unpacked.id == pt.id)
        #expect(unpacked.w == pt.w)
        #expect(unpacked.kappaH1.isNaN)
        #expect(unpacked.substrateSlip == pt.substrateSlip)
        #expect(unpacked.substratePlasticStrain == pt.substratePlasticStrain)
        #expect(unpacked.substrateVonMises == pt.substrateVonMises)
        #expect(unpacked.escapeEigenmode == pt.escapeEigenmode)
        #expect(unpacked.escapeLambda1 == pt.escapeLambda1)
        #expect(unpacked.escapeNNeg == pt.escapeNNeg)

        // Verify optional escape fields default cleanly to nil when omitted
        let ptNoEsc = BranchPoint(
            mu: 0.4, w: pt.w, energy: 0.1, force: 0.2, ampS: 0.0,
            kappaRaw: 0.1, kappaH1: 0.1, nNeg: 0, tMu: 1.0, extra: pt.extra
        )
        let packedNoEsc = try VarContArchiveCodec.encode(ptNoEsc, compress: true)
        let unpackedNoEsc = try VarContArchiveCodec.decode(BranchPoint.self, from: packedNoEsc)
        #expect(unpackedNoEsc.escapeEigenmode == nil)
        #expect(unpackedNoEsc.escapeLambda1 == nil)
        #expect(unpackedNoEsc.escapeNNeg == nil)
    }

    @Test("2D 3-DOF L-BFGS trivialSamples (w: []), validateDOFCounts, XRD stresses & NaN diagnostics .vc round-trip")
    func testPhaseField2DLBFGSTrivialSamplesAndDiagnosticsRoundTrip() throws {
        let mesh = QuadMesh2D(
            nx: 6, ny: 4, lx: 1.0, ly: 0.7,
            bcX: .periodic, bcY: .periodic, pinRigidModes: false
        )
        let model = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic),
            pfKind: .at2,
            gc: 0.25,
            ell: 0.08,
            kRes: 1e-6,
            intactAlphaThreshold: 0.12,
            lam2: 0.45,
            irreversible: false,
            loadingKind: .uniaxialStress,
            notchKind: .none,
            mesh: mesh
        )
        #expect(model.hasTrivialBranch)

        let opts = PhaseFieldLBFGSOptions(
            muMin: 0.0,
            muMax: 1.4,
            nLoadSteps: 4,
            backend: .nativeSwift,
            preconditioner: .adaptiveBlockSPD,
            historyM: 10,
            maxLBFGSIters: 80,
            gradTol: 1e-5,
            noiseAmplitude: 0.01,
            computeStability: false,
            recordInnerHistory: true,
            innerFrameStride: 2
        )
        let (tree, stats) = PhaseFieldLBFGSSolver.runQuasiStatic(model: model, options: opts)
        #expect(!tree.trivialSamples.isEmpty)
        #expect(tree.trivialSamples.allSatisfy { $0.w.isEmpty })
        #expect(!tree.branches.isEmpty)
        #expect(!stats.innerRecords.isEmpty)

        // Previously threw "DOF count mismatch in trivial branch samples (0 vs rebuilt mesh N)"
        try VarContArchiveCodec.validateDOFCounts(
            tree: tree,
            innerFrames: stats.innerFrames,
            expectedDOFs: model.nFreeDOFs
        )

        // Genuine DOF mismatch must still be rejected cleanly
        #expect(throws: VarContProjectError.self) {
            try VarContArchiveCodec.validateDOFCounts(
                tree: tree,
                innerFrames: stats.innerFrames,
                expectedDOFs: model.nFreeDOFs + 1
            )
        }
        var badTrivTree = tree
        let sample = badTrivTree.trivialSamples[0]
        badTrivTree.trivialSamples[0] = BranchPoint(
            id: sample.id, mu: sample.mu, w: [1.0, 2.0], energy: sample.energy, force: sample.force,
            ampS: sample.ampS, kappaRaw: sample.kappaRaw, kappaH1: sample.kappaH1, nNeg: sample.nNeg,
            tMu: sample.tMu, isFold: sample.isFold, lowestEigs: sample.lowestEigs, extra: sample.extra
        )
        #expect(throws: VarContProjectError.self) {
            try VarContArchiveCodec.validateDOFCounts(
                tree: badTrivTree,
                innerFrames: stats.innerFrames,
                expectedDOFs: model.nFreeDOFs
            )
        }

        // Round-trip via .vc binary plist including NaN + finite XRD & L-BFGS diagnostics
        var recordsWithNaN = stats.innerRecords
        recordsWithNaN.append(InnerIterationRecord(
            id: 999_999, loadStep: 4, mu: .nan, outerPass: 0, innerIter: 1, cumulIter: 10, funcEvals: 12,
            energy: .nan, alEnergy: .infinity, gradNorm: .nan, maxViolation: 0.0, gammaAL: 1.0,
            maxAlpha: 0.1, meanAlpha: 0.05, intactStress11: 0.42, intactStress22: .nan, intactAreaFraction: 0.95
        ))
        struct Bundle2D: Codable {
            let tree: BifurcationTree
            let records: [InnerIterationRecord]
            let frames: [InnerMinimizationFrame]
        }
        let data = try VarContArchiveCodec.encode(
            Bundle2D(tree: tree, records: recordsWithNaN, frames: stats.innerFrames), compress: true
        )
        let decoded = try VarContArchiveCodec.decode(Bundle2D.self, from: data)
        try VarContArchiveCodec.validateDOFCounts(
            tree: decoded.tree,
            innerFrames: decoded.frames,
            expectedDOFs: model.nFreeDOFs
        )

        let lastOrig = tree.branches[0].points.last!
        let lastDec = decoded.tree.branches[0].points.last!
        #expect(lastOrig.extra.intactStress11.bitPattern == lastDec.extra.intactStress11.bitPattern)
        #expect(lastOrig.extra.intactVonMises.bitPattern == lastDec.extra.intactVonMises.bitPattern)
        #expect(lastOrig.extra.intactStress11Std.bitPattern == lastDec.extra.intactStress11Std.bitPattern)
        #expect(lastOrig.extra.intactStress22Std.bitPattern == lastDec.extra.intactStress22Std.bitPattern)
        #expect(lastOrig.extra.intactVonMisesStd.bitPattern == lastDec.extra.intactVonMisesStd.bitPattern)
        #expect(lastOrig.extra.intactAreaFraction.bitPattern == lastDec.extra.intactAreaFraction.bitPattern)
        #expect(lastOrig.extra.solverGradNorm.bitPattern == lastDec.extra.solverGradNorm.bitPattern)
        #expect(lastOrig.extra.solverKKTGradNorm.bitPattern == lastDec.extra.solverKKTGradNorm.bitPattern)
        #expect(lastOrig.extra.solverIters.bitPattern == lastDec.extra.solverIters.bitPattern)
        #expect(lastOrig.extra.solverConverged.bitPattern == lastDec.extra.solverConverged.bitPattern)
        #expect(decoded.records.count == recordsWithNaN.count)
        #expect(Array(decoded.records.dropLast()) == Array(recordsWithNaN.dropLast()))
        let nanRec = decoded.records.last!
        #expect(nanRec.mu.isNaN)
        #expect(nanRec.energy.isNaN)
        #expect(nanRec.alEnergy.isNaN)
        #expect(nanRec.gradNorm.isNaN)
        #expect(nanRec.intactStress11 == 0.42)
        #expect(nanRec.intactStress22.isNaN)
        #expect(nanRec.intactAreaFraction == 0.95)
    }

    @Test("6-DOF and 8-DOF BucklingFracture2DModel + OutOfPlanePlateConfig2D .vc round-trip")
    func testBuckling6DOFAnd8DOFArchiveRoundTrip() throws {
        let filmMesh = QuadMesh2D(nx: 4, ny: 4, lx: 1.0, ly: 1.0, bcX: .dirichlet, bcY: .natural, pinRigidModes: false)
        let filmModel = PhaseFieldFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic),
            pfKind: .at1, gc: 0.1, ell: 0.08, lam2: .infinity, loadingKind: .uniaxialStress, mesh: filmMesh
        )
        let oopEnabled = OutOfPlanePlateConfig2D(
            enabled: true, thicknessHf: 0.04, foundationKind: .unilateralCohesiveDelam,
            kPerp: 3.5, cohesiveGamma: 0.02, contactPenaltyRatio: 40.0, degradeBending: false, imperfectionAmp: 2e-3
        )
        let oopDisabled = OutOfPlanePlateConfig2D(
            enabled: false, thicknessHf: 0.04, foundationKind: .unilateralCohesiveDelam,
            kPerp: 3.5, cohesiveGamma: 0.02, contactPenaltyRatio: 40.0, degradeBending: false, imperfectionAmp: 2e-3
        )
        let buck6 = BucklingFracture2DModel(base: .singleLayer(filmModel), outOfPlane: oopEnabled)

        let bilayerModel = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic),
            pfKind: .at2, gc: 0.2, ell: 0.08, lam2: 0.5,
            substrate: J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.25, poissonNu: 0.35, yieldStress: 0.15, hardeningH: 0.02, thicknessRatio: 4.0),
            nx: 4, ny: 4, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic
        )
        let buck8 = BucklingFracture2DModel(base: .bilayer(bilayerModel), outOfPlane: oopEnabled)

        func makeBuckPoint(model: BucklingFracture2DModel, withSub: Bool) -> BranchPoint {
            let extra = StateExtra(
                eHom: 0.5, dE: -0.05, maxField: 0.8, minField: 0.01, phiL1: 0.12, normL2: 0.04,
                fieldLeft: 0.0, fieldRight: 0.0, fieldMid: 0.3, lam: 1.0, p: 1.2,
                deviceForceP: 0.45, betaS: .nan, nuS: .nan,
                intactStress11: 0.55, intactStress22: 0.12, intactAreaFraction: 0.88,
                solverGradNorm: 3.4e-7, solverKKTGradNorm: 1.2e-7, solverMaxViol: 0.0, solverIters: 28, solverConverged: 1.0,
                maxAbsWz: 0.075, bendingEnergy: 0.0042
            )
            return BranchPoint(
                mu: 1.2,
                w: (0..<model.nFreeDOFs).map { Double($0 % 7) * 1e-3 },
                energy: 0.45, force: 0.45, ampS: 0.11, kappaRaw: 0.02, kappaH1: .nan, nNeg: 0, tMu: 1.0,
                isFold: false, lowestEigs: [0.02], extra: extra,
                substrateSlip: withSub ? [Float](repeating: 0.01, count: model.mesh.nNodes) : nil,
                substratePlasticStrain: withSub ? [Float](repeating: 0.03, count: model.mesh.nNodes) : nil,
                substrateVonMises: withSub ? [Float](repeating: 0.18, count: model.mesh.nNodes) : nil
            )
        }

        struct BuckArchive: Codable {
            let cfgEnabled: OutOfPlanePlateConfig2D
            let cfgDisabled: OutOfPlanePlateConfig2D
            let tree6: BifurcationTree
            let tree8: BifurcationTree
        }
        let t6 = BifurcationTree(branches: [Branch(label: "6-DOF", depth: 1, modeN: 1, sign: 1, muStart: 0.0, points: [makeBuckPoint(model: buck6, withSub: false)])])
        let t8 = BifurcationTree(branches: [Branch(label: "8-DOF", depth: 1, modeN: 1, sign: 1, muStart: 0.0, points: [makeBuckPoint(model: buck8, withSub: true)])])

        let packed = try VarContArchiveCodec.encode(
            BuckArchive(cfgEnabled: oopEnabled, cfgDisabled: oopDisabled, tree6: t6, tree8: t8), compress: true
        )
        let unpacked = try VarContArchiveCodec.decode(BuckArchive.self, from: packed)

        #expect(unpacked.cfgEnabled == oopEnabled)
        #expect(unpacked.cfgDisabled == oopDisabled)
        try VarContArchiveCodec.validateDOFCounts(tree: unpacked.tree6, innerFrames: [], expectedDOFs: buck6.nFreeDOFs)
        try VarContArchiveCodec.validateDOFCounts(tree: unpacked.tree8, innerFrames: [], expectedDOFs: buck8.nFreeDOFs)

        let p8 = unpacked.tree8.branches[0].points[0]
        #expect(p8.extra.maxAbsWz == 0.075)
        #expect(p8.extra.bendingEnergy == 0.0042)
        #expect(p8.substratePlasticStrain?.count == buck8.mesh.nNodes)
        #expect(p8.substrateVonMises?.count == buck8.mesh.nNodes)
    }

    @Test("Legacy binary plists missing XRD, L-BFGS diagnostic, and OOP keys decode with safe defaults")
    func testLegacyBinaryPlistBackwardCompatibility() throws {
        // Legacy StateExtra without intactStress*, solver*, maxAbsWz, bendingEnergy
        let legacyExtraDict: [String: Any] = [
            "eHom": 1.0, "dE": -0.1, "maxField": 0.9, "minField": 0.0, "phiL1": 0.2, "normL2": 0.05,
            "fieldLeft": 0.0, "fieldRight": 0.0, "fieldMid": 0.5, "lam": 1.0, "p": 0.7,
            "deviceForceP": 0.7, "transverseNormL2": 0.0, "maxDamage": 0.9, "crackLength": 1.0,
            "elasticEnergy": 0.4, "fractureEnergy": 0.5
        ]
        let extraData = try PropertyListSerialization.data(fromPropertyList: legacyExtraDict, format: .binary, options: 0)
        let extraDec = try PropertyListDecoder().decode(StateExtra.self, from: extraData)
        #expect(extraDec.eHom == 1.0)
        #expect(extraDec.intactStress11.isNaN)
        #expect(extraDec.intactStress22.isNaN)
        #expect(extraDec.intactVonMises.isNaN)
        #expect(extraDec.intactStress11Std.isNaN)
        #expect(extraDec.intactStress22Std.isNaN)
        #expect(extraDec.intactVonMisesStd.isNaN)
        #expect(extraDec.intactAreaFraction.isNaN)
        #expect(extraDec.solverGradNorm.isNaN)
        #expect(extraDec.solverKKTGradNorm.isNaN)
        #expect(extraDec.solverMaxViol.isNaN)
        #expect(extraDec.solverIters.isNaN)
        #expect(extraDec.solverConverged.isNaN)
        #expect(extraDec.maxAbsWz == 0.0)
        #expect(extraDec.bendingEnergy == 0.0)

        // Legacy InnerIterationRecord without intactStress*, intactAreaFraction
        let legacyRecDict: [String: Any] = [
            "id": 1, "loadStep": 2, "mu": 1.1, "outerPass": 0, "innerIter": 5, "cumulIter": 15, "funcEvals": 20,
            "energy": 0.3, "alEnergy": 0.31, "gradNorm": 1e-6, "maxViolation": 0.0, "gammaAL": 1.0,
            "maxAlpha": 0.4, "meanAlpha": 0.1
        ]
        let recData = try PropertyListSerialization.data(fromPropertyList: legacyRecDict, format: .binary, options: 0)
        let recDec = try PropertyListDecoder().decode(InnerIterationRecord.self, from: recData)
        #expect(recDec.mu == 1.1)
        #expect(recDec.intactStress11.isNaN)
        #expect(recDec.intactStress22.isNaN)
        #expect(recDec.intactVonMises.isNaN)
        #expect(recDec.intactStress11Std.isNaN)
        #expect(recDec.intactStress22Std.isNaN)
        #expect(recDec.intactVonMisesStd.isNaN)
        #expect(recDec.intactAreaFraction.isNaN)

        // Empty OutOfPlanePlateConfig2D dict decodes to safe defaults
        let emptyOOPData = try PropertyListSerialization.data(fromPropertyList: [String: Any](), format: .binary, options: 0)
        let oopDec = try PropertyListDecoder().decode(OutOfPlanePlateConfig2D.self, from: emptyOOPData)
        #expect(oopDec == OutOfPlanePlateConfig2D())
    }

    @Test("All BifurcationMeasure cases round-trip through VarContArchiveCodec")
    func testAllBifurcationMeasuresArchiveRoundTrip() throws {
        let all = BifurcationMeasure.allCases
        let packed = try VarContArchiveCodec.encode(all, compress: true)
        let unpacked = try VarContArchiveCodec.decode([BifurcationMeasure].self, from: packed)
        #expect(unpacked == all)
        #expect(unpacked.contains(.intactStress11))
        #expect(unpacked.contains(.intactStress22))
        #expect(unpacked.contains(.intactVonMises))
        #expect(unpacked.contains(.intactStress11Std))
        #expect(unpacked.contains(.intactStress22Std))
        #expect(unpacked.contains(.intactVonMisesStd))
        #expect(unpacked.contains(.intactStress11Var))
        #expect(unpacked.contains(.intactStress22Var))
        #expect(unpacked.contains(.intactVonMisesVar))
        #expect(unpacked.contains(.intactAreaFraction))
        #expect(unpacked.contains(.solverGradNorm))
        #expect(unpacked.contains(.maxAbsWz))
        #expect(unpacked.contains(.bendingEnergy))
    }

    @Test("PolycrystalConfig2D archive round-trip & legacy default decoding")
    func testPolycrystalConfigArchiveRoundTrip() throws {
        let cfg = PolycrystalConfig2D(
            enabled: true,
            orientationMode: .random3D,
            grainCount: 24,
            minMisorientationDeg: 14.0,
            gbToughnessRatio: 0.65,
            seed: 777
        )
        let packed = try VarContArchiveCodec.encode(cfg, compress: true)
        let unpacked = try VarContArchiveCodec.decode(PolycrystalConfig2D.self, from: packed)
        #expect(unpacked == cfg)

        // Legacy / minimal dictionary with missing keys decodes to disabled safe defaults
        let emptyData = try PropertyListSerialization.data(fromPropertyList: [String: Any](), format: .binary, options: 0)
        let legacyDec = try PropertyListDecoder().decode(PolycrystalConfig2D.self, from: emptyData)
        #expect(legacyDec == PolycrystalConfig2D())
        #expect(!legacyDec.enabled)
        #expect(legacyDec.gbToughnessRatio == 1.0)
    }

    @Test("End-to-end polycrystalline 2D model .vc archive round-trip & deterministic FieldSnapshot2D reconstruction")
    func testPolycrystalEndToEndModelArchiveRoundTrip() throws {
        struct PolyModelBundle: Codable {
            let poly: PolycrystalConfig2D
            let tree: BifurcationTree
        }
        for mode in [PolycrystalOrientationMode.fiber2D, PolycrystalOrientationMode.random3D] {
            let polyCfg = PolycrystalConfig2D(
                enabled: true,
                orientationMode: mode,
                grainCount: 10,
                minMisorientationDeg: 10.0,
                gbToughnessRatio: 0.72,
                seed: 515
            )
            let mat = ElasticMaterial2D(
                youngE: 1.0, poissonNu: 0.28, planeKind: .planeStrain,
                split: .cubic, cubicTextureF: 1.0, cubicAngleDeg: 0.0,
                cubicSingleCrystal: (247.0, 153.0, 122.0), normalizeCubicByYoungE: true
            )
            let mesh = QuadMesh2D(
                nx: 6, ny: 5, lx: 1.3, ly: 1.0,
                bcX: .periodic, bcY: .periodic, pinRigidModes: false
            )
            let modelOrig = PhaseFieldFracture2DModel(
                material: mat, pfKind: .at1, gc: 0.4, ell: 0.09, kRes: 1e-6, lam2: 0.8,
                irreversible: true, loadingKind: .equibiaxial,
                polycrystal: polyCfg, mesh: mesh
            )
            let wState = (0..<modelOrig.nFreeDOFs).map { 0.02 * sin(Double($0 + 1) * 0.43) }
            let stOrig = modelOrig.evalState(wFree: wState, mu: 0.9, needJac: false)
            let ptOrig = BranchPoint(
                mu: 0.9, w: wState, energy: stOrig.energy, force: stOrig.force,
                ampS: 0.05, kappaRaw: 0.01, kappaH1: .nan, nNeg: 0, tMu: 1.0,
                isFold: false, lowestEigs: [], extra: stOrig.extra
            )
            let treeOrig = BifurcationTree(branches: [Branch(label: "poly", depth: 0, modeN: 1, sign: 1, muStart: 0.0, points: [ptOrig])])
            let packed = try VarContArchiveCodec.encode(PolyModelBundle(poly: polyCfg, tree: treeOrig), compress: true)
            let decoded = try VarContArchiveCodec.decode(PolyModelBundle.self, from: packed)

            let modelDec = PhaseFieldFracture2DModel(
                material: mat, pfKind: .at1, gc: 0.4, ell: 0.09, kRes: 1e-6, lam2: 0.8,
                irreversible: true, loadingKind: .equibiaxial,
                polycrystal: decoded.poly, mesh: mesh
            )
            try VarContArchiveCodec.validateDOFCounts(tree: decoded.tree, innerFrames: [], expectedDOFs: modelDec.nFreeDOFs)
            let ptDec = decoded.tree.branches[0].points[0]
            let snapOrig = modelOrig.fieldSnapshot2D(zFree: ptOrig.w, mu: ptOrig.mu)
            let snapDec = modelDec.fieldSnapshot2D(zFree: ptDec.w, mu: ptDec.mu)

            #expect(snapDec.grainOrientationMode == mode)
            #expect(snapOrig.grainOrientation == snapDec.grainOrientation)
            #expect(snapOrig.grainModulus == snapDec.grainModulus)
            #expect(snapOrig.vonMises == snapDec.vonMises)
        }
    }

    @Test("End-to-end 5-DOF Bilayer PDAS trajectory, InnerHistory & substrate fields .vc archive round-trip")
    func testBilayerPDASArchiveRoundTrip() throws {
        let model = BilayerFracture2DModel(
            material: ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic),
            pfKind: .at1, gc: 0.35, ell: 0.14, kRes: 1e-5, lam2: 0.55,
            interfacePlasticity: .elastoplastic, interfaceYieldStress: 0.18, interfaceHardeningH: 0.02,
            substrate: J2SubstrateMaterial2D(
                law: .elastoplasticJ2, youngE: 0.35, poissonNu: 0.34, planeKind: .planeStress,
                yieldStress: 0.10, hardeningH: 0.03, thicknessRatio: 1.8
            ),
            irreversible: true, loadingKind: .uniaxialStrain, notchKind: .centerNotch,
            nx: 6, ny: 4, lx: 1.2, ly: 0.8, bcX: .periodic, bcY: .periodic
        )
        var opts = ExplorerOptions()
        opts.continuation.muMin = 0.0
        opts.continuation.muMax = 1.1
        opts.irreversibleLoadSteps = 6
        opts.recordInnerHistory = true
        opts.innerFrameStride = 4

        let res = PhaseFieldSolvers.runBilayerPDASWithTrace(model: model, options: opts)
        #expect(res.tree.branches.count == 1)
        #expect(!res.innerRecords.isEmpty)
        #expect(!res.innerFrames.isEmpty)

        struct BilayerPDASBundle: Codable {
            let tree: BifurcationTree
            let records: [InnerIterationRecord]
            let frames: [InnerMinimizationFrame]
        }
        let packed = try VarContArchiveCodec.encode(
            BilayerPDASBundle(tree: res.tree, records: res.innerRecords, frames: res.innerFrames),
            compress: true
        )
        let decoded = try VarContArchiveCodec.decode(BilayerPDASBundle.self, from: packed)
        try VarContArchiveCodec.validateDOFCounts(tree: decoded.tree, innerFrames: decoded.frames, expectedDOFs: model.nFreeDOFs)

        let origLast = res.tree.branches[0].points.last!
        let decLast = decoded.tree.branches[0].points.last!
        #expect(decLast.w == origLast.w)
        #expect(decLast.substrateSlip == origLast.substrateSlip)
        #expect(decLast.substratePlasticStrain == origLast.substratePlasticStrain)
        #expect(decLast.substrateVonMises == origLast.substrateVonMises)
        #expect(decoded.records == res.innerRecords)
        #expect(decoded.frames.last?.zFree == res.innerFrames.last?.zFree)
        #expect(decoded.frames.last?.substratePlasticStrain == res.innerFrames.last?.substratePlasticStrain)

        let snapOrig = model.fieldSnapshot2D(
            zFree: origLast.w, mu: origLast.mu,
            nodalSubstrateSlip: origLast.substrateSlip,
            nodalSubstratePlasticStrain: origLast.substratePlasticStrain,
            nodalSubstrateVonMises: origLast.substrateVonMises
        )
        let snapDec = model.fieldSnapshot2D(
            zFree: decLast.w, mu: decLast.mu,
            nodalSubstrateSlip: decLast.substrateSlip,
            nodalSubstratePlasticStrain: decLast.substratePlasticStrain,
            nodalSubstrateVonMises: decLast.substrateVonMises
        )
        #expect(snapOrig.alpha == snapDec.alpha)
        #expect(snapOrig.substratePlasticStrain == snapDec.substratePlasticStrain)
        #expect(snapOrig.substrateVonMises == snapDec.substrateVonMises)
        #expect(snapOrig.substrateSlip == snapDec.substrateSlip)
    }

    @Test("PhaseFieldDamageLawConfig JSON & archive round-trip plus legacy nil compatibility")
    func testDamageLawConfigCodableAndLegacyFallback() throws {
        struct LegacyProjectMock: Codable, Equatable {
            var pfKind: PhaseFieldModelKind
            var pfDamageLaw: PhaseFieldDamageLawConfig? = nil
        }

        let configs: [PhaseFieldDamageLawConfig] = [
            .standardQuadratic,
            PhaseFieldDamageLawConfig(kind: .bordenCubic, bordenS: 0.25),
            PhaseFieldDamageLawConfig(kind: .wuPFCZM, wuSigmaC: 1.45, wuSoftening: .cornelissen),
            PhaseFieldDamageLawConfig(kind: .lorentzHuDolbow, lorentzMode: .physicalPsiC, lorentzPsiC: 0.42, lorentzP: 2.0),
            PhaseFieldDamageLawConfig(kind: .kklQuartic),
            PhaseFieldDamageLawConfig(
                kind: .custom,
                customGFormula: "(1 - a)^2 / ((1 - a)^2 + m*a*(1 + p*a))",
                customWMode: .customFormula,
                customWFormula: "2*a - a^2",
                customParameters: [
                    DamageLawParameter(name: "m", value: 4.5),
                    DamageLawParameter(name: "p", value: 1.25)
                ]
            )
        ]

        let enc = JSONEncoder()
        let dec = JSONDecoder()
        for cfg in configs {
            let json = try enc.encode(cfg)
            let round = try dec.decode(PhaseFieldDamageLawConfig.self, from: json)
            #expect(round == cfg)

            let archived = try VarContArchiveCodec.encode(cfg, compress: true)
            let restored = try VarContArchiveCodec.decode(PhaseFieldDamageLawConfig.self, from: archived)
            #expect(restored == cfg)
        }

        // Legacy JSON missing pfDamageLaw decodes safely to nil -> defaults to standardQuadratic
        let legacyJSON = Data("{\"pfKind\":\"\(PhaseFieldModelKind.at1.rawValue)\"}".utf8)
        let decodedLegacy = try dec.decode(LegacyProjectMock.self, from: legacyJSON)
        #expect(decodedLegacy.pfKind == .at1)
        #expect(decodedLegacy.pfDamageLaw == nil)
    }
}
