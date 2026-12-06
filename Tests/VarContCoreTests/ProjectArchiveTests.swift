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
            substrateVonMises: (0..<meshA.nNodes).map { Float($0) * 0.05 + 0.1 }
        )

        let packed = try VarContArchiveCodec.encode(pt, compress: true)
        let unpacked = try VarContArchiveCodec.decode(BranchPoint.self, from: packed)
        #expect(unpacked.id == pt.id)
        #expect(unpacked.w == pt.w)
        #expect(unpacked.kappaH1.isNaN)
        #expect(unpacked.substrateSlip == pt.substrateSlip)
        #expect(unpacked.substratePlasticStrain == pt.substratePlasticStrain)
        #expect(unpacked.substrateVonMises == pt.substrateVonMises)
    }
}
