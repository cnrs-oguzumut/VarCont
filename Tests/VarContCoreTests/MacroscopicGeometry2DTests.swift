import Foundation
import Testing
@testable import VarContCore

@Suite("Unstructured All-Quad Continuum Geometries, Lifting & Conformal Bilayer Suite")
struct MacroscopicGeometry2DTests {

    private func verifyFiniteDifference(
        model: any VariationalModel,
        z: [Double],
        mu: Double,
        epsZ: Double = 1e-6,
        epsMu: Double = 1e-6,
        tol: Double = 1e-6,
        label: String
    ) {
        let st = model.evalState(wFree: z, mu: mu, needJac: false)
        #expect(st.valid, "\(label): evalState valid")

        // Check conjugate force dE/dmu
        let stPlusMu = model.evalState(wFree: z, mu: mu + epsMu, needJac: false)
        let stMinusMu = model.evalState(wFree: z, mu: mu - epsMu, needJac: false)
        #expect(stPlusMu.valid && stMinusMu.valid, "\(label): FD mu evals valid")
        let fdForce = (stPlusMu.energy - stMinusMu.energy) / (2.0 * epsMu)
        let relForce = abs(st.force - fdForce) / max(1.0, abs(st.force))
        #expect(relForce < tol, "\(label): dE/dmu analytical=\(st.force) vs FD=\(fdForce) (rel=\(relForce))")

        // Check sample of gradient components across DOF types
        let stepStride = max(1, z.count / 18)
        for i in stride(from: 0, to: z.count, by: stepStride) {
            var zp = z, zm = z
            zp[i] += epsZ
            zm[i] -= epsZ
            let ep = model.evalState(wFree: zp, mu: mu, needJac: false).energy
            let em = model.evalState(wFree: zm, mu: mu, needJac: false).energy
            let fd = (ep - em) / (2.0 * epsZ)
            let relG = abs(st.residual[i] - fd) / max(1.0, abs(st.residual[i]), abs(fd))
            #expect(relG < tol, "\(label): dE/dz[\(i)] analytical=\(st.residual[i]) vs FD=\(fd) (rel=\(relG))")
        }
    }

    // MARK: - 1. Structured vs Unstructured Rectangle Parity

    @Test("Unstructured Q1 rectangle matches structured QuadMesh2D to machine precision (< 1e-13)")
    func testStructuredVsUnstructuredRectangleParity() {
        let nx = 8, ny = 6, lx = 1.4, ly = 0.9
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)

        let sMesh = QuadMesh2D(nx: nx, ny: ny, lx: lx, ly: ly, bcX: .dirichlet, bcY: .natural, pinRigidModes: false)
        let sModel = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.5, ell: 0.14, kRes: 1e-6,
            lam2: 0.8, substratePlasticity: .linearElastic,
            loadingKind: .uniaxialStrain, notchKind: .centerNotch, mesh: sMesh
        )

        // Exact same nodes & quads via unstructured init + harmonic lifting u0_1 = x, u0_2 = 0
        var quads: [(Int, Int, Int, Int)] = []
        for ex in 0..<nx {
            for ey in 0..<ny {
                let n0 = ex * (ny + 1) + ey
                let n1 = (ex + 1) * (ny + 1) + ey
                let n2 = (ex + 1) * (ny + 1) + (ey + 1)
                let n3 = ex * (ny + 1) + (ey + 1)
                quads.append((n0, n1, n2, n3))
            }
        }
        let u0_1 = sMesh.nodeX
        let u0_2 = [Double](repeating: 0.0, count: sMesh.nNodes)
        let uMesh = QuadMesh2D(
            nodeX: sMesh.nodeX, nodeY: sMesh.nodeY, quads: quads,
            fixU1: sMesh.fixedU1Nodes, fixU2: sMesh.fixedU2Nodes,
            liftingU0_1: u0_1, liftingU0_2: u0_2,
            pinRigidModes: false
        )
        let uModel = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.5, ell: 0.14, kRes: 1e-6,
            lam2: 0.8, substratePlasticity: .linearElastic,
            loadingKind: .uniaxialStrain, notchKind: .centerNotch, mesh: uMesh
        )

        #expect(sModel.nFreeDOFs == uModel.nFreeDOFs)
        for i in 0..<sMesh.nNodes {
            #expect(abs(sMesh.nodalAreaWeights[i] - uMesh.nodalAreaWeights[i]) < 1e-14)
        }

        // Smooth displacement + damage test vector in free DOF layout
        var zS = [Double](repeating: 0.0, count: sModel.nFreeDOFs)
        var zU = [Double](repeating: 0.0, count: uModel.nFreeDOFs)
        for nd in 0..<sMesh.nNodes {
            let x = sMesh.nodeX[nd], y = sMesh.nodeY[nd]
            let aVal = 0.25 + 0.15 * cos(2.0 * .pi * x / lx) * cos(2.0 * .pi * y / ly)
            let w1Val = 0.03 * sin(.pi * x / lx) * cos(.pi * y / ly)
            let w2Val = 0.02 * sin(2.0 * .pi * x / lx) * sin(.pi * y / ly)
            if sMesh.u1DOF[nd] >= 0 {
                zS[sMesh.u1DOF[nd]] = w1Val
                zU[uMesh.u1DOF[nd]] = w1Val
            }
            if sMesh.u2DOF[nd] >= 0 {
                zS[sMesh.u2DOF[nd]] = w2Val
                zU[uMesh.u2DOF[nd]] = w2Val
            }
            zS[sMesh.alphaDOF[nd]] = aVal
            zU[uMesh.alphaDOF[nd]] = aVal
        }

        let mu = 1.15
        let stS = sModel.evalState(wFree: zS, mu: mu, needJac: true)
        let stU = uModel.evalState(wFree: zU, mu: mu, needJac: true)
        #expect(stS.valid && stU.valid)
        #expect(abs(stS.energy - stU.energy) / max(1.0, abs(stS.energy)) < 1e-13)
        #expect(abs(stS.force - stU.force) / max(1.0, abs(stS.force)) < 1e-13)
        for nd in 0..<sMesh.nNodes {
            if sMesh.u1DOF[nd] >= 0 {
                #expect(abs(stS.residual[sMesh.u1DOF[nd]] - stU.residual[uMesh.u1DOF[nd]]) < 1e-13)
            }
            if sMesh.u2DOF[nd] >= 0 {
                #expect(abs(stS.residual[sMesh.u2DOF[nd]] - stU.residual[uMesh.u2DOF[nd]]) < 1e-13)
            }
            #expect(abs(stS.residual[sMesh.alphaDOF[nd]] - stU.residual[uMesh.alphaDOF[nd]]) < 1e-13)
        }
    }

    // MARK: - 2. Mesh Quality, Solid-Area Weights & Conformal Patterned Bilayer Invariants

    @Test("All 8 presets satisfy area normalization, positive detJ >= 0.05*mean, and conformal bilayer mapping")
    func testAllPresetsAndConformalPatternedBilayerInvariants() {
        for preset in MacroscopicGeometryPreset.allCases {
            let cfg = MacroscopicGeometryConfig2D.preset(preset, lx: 1.4, enabled: true)
            let built = MacroscopicQuadMesher2D.buildSingleLayer(
                config: cfg, nx: 20, ny: 14, lx: 1.4, ly: 1.0
            )
            let sumW = built.mesh.nodalAreaWeights.reduce(0.0, +)
            #expect(abs(sumW - 1.0) < 1e-11, "\(preset.rawValue): area weights sum=\(sumW)")
            #expect(built.minDetJRatio >= 0.05, "\(preset.rawValue): minDetJ/mean=\(built.minDetJRatio)")
            #expect(built.elementCount > 0 && built.vertexCount >= 4)
        }

        // Patterned dogbone+hole film with node-split crack on continuous SDF-snapped substrate
        var pCfg = MacroscopicGeometryConfig2D.preset(.patternedIsland, lx: 1.4, enabled: true)
        pCfg.preCracks = [GeometryPreCrack2D(enabled: true, mode: .nodeSplit, x1: 0.25, y1: 0.5, x2: 0.42, y2: 0.5)]
        let bi = MacroscopicQuadMesher2D.buildBilayer(config: pCfg, nx: 20, ny: 14, lx: 1.4, ly: 1.0)
        #expect(bi.minDetJRatio >= 0.05)
        #expect(bi.filmToSubElement.count == bi.filmMesh.elements.count)
        #expect(bi.subMesh.elements.count == 20 * 14)
        #expect(bi.filmMesh.elements.count < bi.subMesh.elements.count)

        let areaRatio = bi.subMesh.area / bi.filmMesh.area
        for (fEi, sEi) in bi.filmToSubElement.enumerated() {
            let fEl = bi.filmMesh.elements[fEi]
            let sEl = bi.subMesh.elements[sEi]
            let fN = [fEl.nodes.0, fEl.nodes.1, fEl.nodes.2, fEl.nodes.3]
            let sN = [sEl.nodes.0, sEl.nodes.1, sEl.nodes.2, sEl.nodes.3]
            for c in 0..<4 {
                #expect(abs(bi.filmMesh.nodeX[fN[c]] - bi.subMesh.nodeX[sN[c]]) < 1e-13)
                #expect(abs(bi.filmMesh.nodeY[fN[c]] - bi.subMesh.nodeY[sN[c]]) < 1e-13)
            }
            for g in 0..<4 {
                #expect(abs(fEl.gaussPoints[g].weight * bi.filmMesh.area - sEl.gaussPoints[g].weight * bi.subMesh.area) < 1e-13)
            }
        }
        #expect(areaRatio > 1.1)
    }

    // MARK: - 3. Exact Finite-Difference Derivatives Across Unstructured & Buckling Models

    @Test("Exact central FD dE/dz & dE/dmu across Dogbone, SDF-snapped Hole+Polycrystal, Node-Split SENT, Bilayer & FvK Buckling")
    func testExactFiniteDifferencesUnstructuredModels() {
        let matIso = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let matCubic = ElasticMaterial2D(
            youngE: 1.0, poissonNu: 0.30, planeKind: .planeStress,
            split: .cubicNoTension, cubicTextureF: 0.7, cubicSingleCrystal: (247, 153, 122)
        )

        // (a) Dogbone AT1 single-layer
        let dogCfg = MacroscopicGeometryConfig2D.preset(.dogbone, lx: 1.4, enabled: true)
        let dogBuilt = MacroscopicQuadMesher2D.buildSingleLayer(config: dogCfg, nx: 14, ny: 10, lx: 1.4, ly: 1.0)
        let dogModel = PhaseFieldFracture2DModel(
            material: matIso, pfKind: .at1, gc: 0.4, ell: 0.14, kRes: 1e-6, mesh: dogBuilt.mesh
        )
        var zDog = [Double](repeating: 0.0, count: dogModel.nFreeDOFs)
        for i in 0..<zDog.count { zDog[i] = 0.02 * sin(Double(i + 1) * 0.37) }
        for nd in 0..<dogBuilt.mesh.nNodes { zDog[dogBuilt.mesh.alphaNodeToCoupled[nd]] = 0.22 + 0.12 * sin(Double(nd) * 0.5) }
        verifyFiniteDifference(model: dogModel, z: zDog, mu: 0.85, label: "Dogbone AT1")

        // (b) SDF-snapped Plate with Hole + Polycrystal seed clamping
        let holeCfg = MacroscopicGeometryConfig2D.preset(.plateWithHole, lx: 1.4, enabled: true)
        let holeBuilt = MacroscopicQuadMesher2D.buildSingleLayer(config: holeCfg, nx: 14, ny: 10, lx: 1.4, ly: 1.0)
        let polyCfg = PolycrystalConfig2D(enabled: true, orientationMode: .random3D, grainCount: 12, gbToughnessRatio: 0.65, seed: 7)
        let holeModel = PhaseFieldFracture2DModel(
            material: matCubic, pfKind: .at2, gc: 0.45, ell: 0.14, kRes: 1e-6, polycrystal: polyCfg, mesh: holeBuilt.mesh
        )
        var zHole = [Double](repeating: 0.0, count: holeModel.nFreeDOFs)
        for i in 0..<zHole.count { zHole[i] = 0.025 * cos(Double(i + 1) * 0.41) }
        for nd in 0..<holeBuilt.mesh.nNodes { zHole[holeBuilt.mesh.alphaNodeToCoupled[nd]] = 0.3 + 0.1 * sin(Double(nd)) }
        verifyFiniteDifference(model: holeModel, z: zHole, mu: 0.9, label: "Plate-with-Hole Polycrystal")

        // (c) Topological Node-Split SENT crack (top & bottom boundaries separated by split nodes)
        let sentCfg = MacroscopicGeometryConfig2D.preset(.sent, lx: 1.0, enabled: true)
        let sentBuilt = MacroscopicQuadMesher2D.buildSingleLayer(config: sentCfg, nx: 12, ny: 10, lx: 1.0, ly: 1.0)
        #expect(sentBuilt.mesh.nNodes > 13 * 11, "Node-split must duplicate vertices along crack mouth & interior")
        let sentModel = PhaseFieldFracture2DModel(material: matIso, pfKind: .at1, gc: 0.5, ell: 0.15, mesh: sentBuilt.mesh)
        var zSent = [Double](repeating: 0.0, count: sentModel.nFreeDOFs)
        for i in 0..<zSent.count { zSent[i] = 0.015 * sin(Double(i) * 0.73) }
        for nd in 0..<sentBuilt.mesh.nNodes { zSent[sentBuilt.mesh.alphaNodeToCoupled[nd]] = 0.18 + 0.08 * cos(Double(nd)) }
        verifyFiniteDifference(model: sentModel, z: zSent, mu: 0.75, label: "Node-Split SENT")

        // (d) 5-DOF Patterned Bilayer (J2 plastic substrate + plastic interface + patterned dogbone film)
        let subJ2 = J2SubstrateMaterial2D(
            law: .elastoplasticJ2, youngE: 0.35, poissonNu: 0.34, planeKind: .planeStress,
            yieldStress: 0.08, hardeningH: 0.03, thicknessRatio: 1.6
        )
        let patCfg = MacroscopicGeometryConfig2D.preset(.patternedIsland, lx: 1.4, enabled: true)
        let biBuilt = MacroscopicQuadMesher2D.buildBilayer(config: patCfg, nx: 12, ny: 8, lx: 1.4, ly: 1.0)
        let filmMod = PhaseFieldFracture2DModel(
            material: matIso, pfKind: .at1, gc: 0.4, ell: 0.15, lam2: .infinity, mesh: biBuilt.filmMesh
        )
        let biModel = BilayerFracture2DModel(
            film: filmMod, subMesh: biBuilt.subMesh, filmToSubElement: biBuilt.filmToSubElement,
            substrate: subJ2, lam2: 0.6, interfacePlasticity: .elastoplastic,
            interfaceYieldStress: 0.15, interfaceHardeningH: 0.02
        )
        var zBi = [Double](repeating: 0.0, count: biModel.nFreeDOFs)
        for i in 0..<zBi.count { zBi[i] = 0.02 * sin(Double(i + 2) * 0.29) }
        for nd in 0..<biModel.mesh.nNodes { zBi[biModel.mesh.alphaNodeToCoupled[nd]] = 0.25 + 0.1 * sin(Double(nd)) }
        // Commit one prior plastic history state so J2 consistent tangent & return mapping are exercised
        let (pHist, iHist) = biModel.commitHistory(
            zFree: zBi, mu: 0.5,
            subPlasticHistory: biModel.makeZeroSubstratePlasticHistory(),
            intSlipHistory: biModel.makeZeroInterfaceSlipHistory()
        )
        let stBi = biModel.evalState(wFree: zBi, mu: 0.75, needJac: false, subPlasticHistory: pHist, intSlipHistory: iHist)
        let stBiP = biModel.evalState(wFree: zBi, mu: 0.75 + 1e-6, needJac: false, subPlasticHistory: pHist, intSlipHistory: iHist)
        let stBiM = biModel.evalState(wFree: zBi, mu: 0.75 - 1e-6, needJac: false, subPlasticHistory: pHist, intSlipHistory: iHist)
        let fdForceBi = (stBiP.energy - stBiM.energy) / 2e-6
        #expect(abs(stBi.force - fdForceBi) / max(1.0, abs(stBi.force)) < 1e-6)
        let strideBi = max(1, zBi.count / 16)
        for i in stride(from: 0, to: zBi.count, by: strideBi) {
            var zp = zBi, zm = zBi
            zp[i] += 1e-6; zm[i] -= 1e-6
            let ep = biModel.evalState(wFree: zp, mu: 0.75, needJac: false, subPlasticHistory: pHist, intSlipHistory: iHist).energy
            let em = biModel.evalState(wFree: zm, mu: 0.75, needJac: false, subPlasticHistory: pHist, intSlipHistory: iHist).energy
            let fd = (ep - em) / 2e-6
            #expect(abs(stBi.residual[i] - fd) / max(1.0, abs(stBi.residual[i]), abs(fd)) < 1e-6)
        }

        // (e) 8-DOF Buckling + Patterned Bilayer with fixWz boundary pins
        var oopCfg = OutOfPlanePlateConfig2D()
        oopCfg.enabled = true
        oopCfg.thicknessHf = 0.05
        oopCfg.foundationKind = .bilateralWinkler
        oopCfg.kPerp = 1.2
        let buckModel = BucklingFracture2DModel(base: .bilayer(biModel), outOfPlane: oopCfg, fixWz: biBuilt.fixedWzNodes)
        var zBuck = [Double](repeating: 0.0, count: buckModel.nFreeDOFs)
        for i in 0..<biModel.nFreeDOFs { zBuck[i] = zBi[i] }
        for i in biModel.nFreeDOFs..<buckModel.nFreeDOFs { zBuck[i] = 0.015 * cos(Double(i) * 0.43) }
        verifyFiniteDifference(model: buckModel, z: zBuck, mu: 0.7, label: "8-DOF Patterned Bilayer Buckling")
    }

    // MARK: - 4. Snapshots, Substrate Overlay, Unstructured CSV Export & Codable Archive Safety

    @Test("Unstructured FieldSnapshot2D, continuous substrateOverlay, CSV export & legacy JSON decoding")
    func testSnapshotsCSVExportAndCodableDefaults() {
        let patCfg = MacroscopicGeometryConfig2D.preset(.patternedIsland, lx: 1.4, enabled: true)
        let biBuilt = MacroscopicQuadMesher2D.buildBilayer(config: patCfg, nx: 10, ny: 8, lx: 1.4, ly: 1.0)
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let subJ2 = J2SubstrateMaterial2D(
            law: .elastoplasticJ2, youngE: 0.35, poissonNu: 0.34, planeKind: .planeStress,
            yieldStress: 0.08, hardeningH: 0.03, thicknessRatio: 1.6
        )
        let filmMod = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.4, ell: 0.15, lam2: .infinity, mesh: biBuilt.filmMesh
        )
        let biModel = BilayerFracture2DModel(
            film: filmMod, subMesh: biBuilt.subMesh, filmToSubElement: biBuilt.filmToSubElement,
            substrate: subJ2, lam2: 0.6, interfacePlasticity: .linearElastic
        )
        let z = [Double](repeating: 0.0, count: biModel.nFreeDOFs)
        let (pHist, _) = biModel.commitHistory(
            zFree: z, mu: 0.6,
            subPlasticHistory: biModel.makeZeroSubstratePlasticHistory(),
            intSlipHistory: nil
        )
        let subFields = biModel.nodalSubstrateFields(
            zFree: z, mu: 0.6, subPlasticHistory: pHist, intSlipHistory: nil
        )
        let snap = biModel.fieldSnapshot2D(
            zFree: z, mu: 0.6,
            nodalSubstrateSlip: subFields.slip,
            nodalSubstratePlasticStrain: subFields.plasticStrain,
            nodalSubstrateVonMises: subFields.vonMises
        )
        #expect(snap.isUnstructured)
        #expect(!snap.supportsRegularFFT)
        #expect(snap.elementCount == biBuilt.filmMesh.elements.count)
        #expect(snap.vertexCount == biBuilt.filmMesh.nNodes)
        #expect(snap.substrateOverlay != nil)
        #expect(snap.substrateOverlay?.quadIndices.count == 4 * biBuilt.subMesh.elements.count)
        #expect(snap.substrateOverlay?.plasticStrain.count == biBuilt.subMesh.nNodes)

        let csv = BranchExporter.exportFieldSnapshot2DCSV(snapshot: snap, deformScale: 0.2)
        let csvLines = csv.split(separator: "\n", omittingEmptySubsequences: true)
        #expect(csvLines.count == snap.vertexCount + 1)

        // Codable round-trip & empty-object legacy compatibility
        let encoded = try? JSONEncoder().encode(patCfg)
        #expect(encoded != nil)
        if let data = encoded {
            let decoded = try? JSONDecoder().decode(MacroscopicGeometryConfig2D.self, from: data)
            #expect(decoded == patCfg)
        }
        let legacyDecoded = try? JSONDecoder().decode(MacroscopicGeometryConfig2D.self, from: Data("{}".utf8))
        #expect(legacyDecoded != nil)
        #expect(legacyDecoded?.enabled == false)
    }

    // MARK: - 5. Radial / Polar Rim Loading (u_r, u_theta)

    @Test("Radial (u_r, u_theta) loading on circular disk produces exact radial lifting and FD-consistent energies")
    func testRadialLoadingOnCircularDisk() {
        let lx = 1.0, ly = 1.0
        let rule = GeometryBCRule2D(
            selector: .circleBoundary,
            kind: .prescribedRadial,
            u1Value: 1.0,
            u2Value: 0.0,
            tol: 0.05,
            circleCx: 0.5,
            circleCy: 0.5,
            circleR: 0.48,
            label: "Radial Rim"
        )
        let cfg = MacroscopicGeometryConfig2D(
            enabled: true,
            preset: .brazilianDisk,
            shape: .disk,
            diskRadius: 0.48,
            cutouts: [],
            preCracks: [],
            bcRules: [rule],
            bilayerMode: .matchedCarved,
            snapBoundaryToSDF: true,
            sdfSmoothPasses: 4
        )
        let built = MacroscopicQuadMesher2D.buildSingleLayer(config: cfg, nx: 16, ny: 16, lx: lx, ly: ly)
        #expect(built.bcRuleMatchedCounts.count == 1)
        let matched = built.bcRuleMatchedCounts[0]
        #expect(matched > 8)

        let mesh = built.mesh
        let u0_1 = mesh.u0_1 ?? []
        let u0_2 = mesh.u0_2 ?? []
        let cx = 0.5 * lx, cy = 0.5 * ly
        var checkedConstrained = 0
        for nd in 0..<mesh.nNodes where mesh.fixedU1Nodes[nd] && mesh.fixedU2Nodes[nd] {
            let dx = mesh.nodeX[nd] - cx
            let dy = mesh.nodeY[nd] - cy
            let r = hypot(dx, dy)
            #expect(r > 1e-6)
            let erx = dx / r, ery = dy / r
            let etx = -ery, ety = erx
            let ur = u0_1[nd] * erx + u0_2[nd] * ery
            let ut = u0_1[nd] * etx + u0_2[nd] * ety
            #expect(abs(ur - 1.0) < 1e-12)
            #expect(abs(ut) < 1e-12)
            checkedConstrained += 1
        }
        #expect(checkedConstrained == matched)

        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let model = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.5, ell: 0.14, kRes: 1e-6, mesh: mesh
        )
        var z = [Double](repeating: 0.0, count: model.nFreeDOFs)
        let stZero = model.evalState(wFree: z, mu: 0.5, needJac: false)
        #expect(stZero.valid)
        #expect(stZero.energy > 1e-4)

        for i in 0..<z.count { z[i] = 0.015 * sin(Double(i + 1) * 0.47) }
        for nd in 0..<mesh.nNodes { z[mesh.alphaNodeToCoupled[nd]] = 0.2 + 0.1 * cos(Double(nd) * 0.6) }
        verifyFiniteDifference(model: model, z: z, mu: 0.5, label: "Radial Disk AT1")
    }

    // MARK: - 6. Combined Polycrystal + Random Mesh Jitter + Voronoi GB-Snapping

    @Test("Polycrystal + random Q1 jitter + GB-snapping on carved radial disk, structured periodic rectangle, and patterned bilayer")
    func testPolycrystalRandomJitterAndGBSnapping() throws {
        let polyCfg = PolycrystalConfig2D(
            enabled: true, orientationMode: .random3D, grainCount: 8,
            minMisorientationDeg: 15.0, gbToughnessRatio: 0.65, seed: 77, snapMeshToGB: true
        )
        let cubicMat = ElasticMaterial2D(
            youngE: 1.0, poissonNu: 0.30, planeKind: .planeStress,
            split: .cubic, cubicTextureF: 0.9, cubicSingleCrystal: (247, 153, 122)
        )

        // (a) Unstructured carved Radial Disk with 18% random jitter + GB snapping + Polycrystal
        let radialRule = GeometryBCRule2D(
            selector: .circleBoundary, kind: .prescribedRadial, u1Value: 1.0, u2Value: 0.0,
            tol: 0.05, circleCx: 0.5, circleCy: 0.5, circleR: 0.48, label: "Radial Rim"
        )
        let diskCfg = MacroscopicGeometryConfig2D(
            enabled: true, preset: .brazilianDisk, shape: .disk, diskRadius: 0.48,
            cutouts: [], preCracks: [], bcRules: [radialRule],
            bilayerMode: .matchedCarved, snapBoundaryToSDF: true, sdfSmoothPasses: 4
        )
        let diskBuilt = MacroscopicQuadMesher2D.buildSingleLayer(
            config: diskCfg, nx: 16, ny: 16, lx: 1.2, ly: 1.0,
            meshJitter: 0.18, meshJitterSeed: 99, polycrystalConfig: polyCfg
        )
        #expect(diskBuilt.minDetJRatio >= 0.05)
        #expect(diskBuilt.mesh.hasPerturbedVertices)
        #expect(diskBuilt.mesh.hasGBSnap)
        #expect(abs(diskBuilt.mesh.nodalAreaWeights.reduce(0.0, +) - 1.0) < 1e-11)

        let diskModel = PhaseFieldFracture2DModel(
            material: cubicMat, pfKind: .at1, gc: 0.45, ell: 0.14, kRes: 1e-6,
            polycrystal: polyCfg, mesh: diskBuilt.mesh
        )
        let assign = try #require(diskModel.polycrystalAssignment)
        let uniqueGrains = Set(assign.elemGrain)
        #expect(uniqueGrains.count >= 4)
        var zDisk = [Double](repeating: 0.0, count: diskModel.nFreeDOFs)
        for i in 0..<zDisk.count { zDisk[i] = 0.012 * sin(Double(i + 1) * 0.43) }
        for nd in 0..<diskBuilt.mesh.nNodes {
            zDisk[diskBuilt.mesh.alphaNodeToCoupled[nd]] = 0.22 + 0.09 * sin(Double(nd) * 0.51)
        }
        verifyFiniteDifference(model: diskModel, z: zDisk, mu: 0.6, label: "Jittered GB-Snapped Polycrystal Radial Disk")

        // (b) Structured periodic rectangle with 15% jitter + GB snapping
        let rectPoly = PolycrystalMicrostructure2D(
            config: polyCfg, baseMaterial: cubicMat, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic
        )
        let rectMesh = QuadMesh2D(
            nx: 14, ny: 14, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic,
            pinRigidModes: false, meshJitter: 0.15, meshJitterSeed: 123, polycrystalGBSnap: rectPoly
        )
        #expect(rectMesh.elementMinDetJRatio >= 0.05)
        #expect(rectMesh.hasPerturbedVertices)
        #expect(rectMesh.hasGBSnap)
        #expect(abs(rectMesh.nodalAreaWeights.reduce(0.0, +) - 1.0) < 1e-11)
        let rectModel = PhaseFieldFracture2DModel(
            material: cubicMat, pfKind: .at2, gc: 0.5, ell: 0.15, kRes: 1e-6,
            polycrystal: polyCfg, mesh: rectMesh
        )
        var zRect = [Double](repeating: 0.0, count: rectModel.nFreeDOFs)
        for i in 0..<zRect.count { zRect[i] = 0.015 * cos(Double(i + 1) * 0.37) }
        for nd in 0..<rectMesh.nNodes { zRect[rectMesh.alphaNodeToCoupled[nd]] = 0.18 + 0.08 * sin(Double(nd)) }
        verifyFiniteDifference(model: rectModel, z: zRect, mu: 0.75, label: "Structured Jittered GB-Snapped Polycrystal")

        // (c) Conformal Patterned Bilayer preserves 1:1 node correspondence under 15% jitter + GB snapping
        let patCfg = MacroscopicGeometryConfig2D.preset(.patternedIsland, lx: 1.4, enabled: true)
        let biBuilt = MacroscopicQuadMesher2D.buildBilayer(
            config: patCfg, nx: 16, ny: 12, lx: 1.4, ly: 1.0,
            meshJitter: 0.15, meshJitterSeed: 55, polycrystalConfig: polyCfg
        )
        #expect(biBuilt.minDetJRatio >= 0.05)
        #expect(biBuilt.filmMesh.hasPerturbedVertices && biBuilt.subMesh.hasPerturbedVertices)
        #expect(biBuilt.filmMesh.hasGBSnap == biBuilt.subMesh.hasGBSnap)
        for (fEi, sEi) in biBuilt.filmToSubElement.enumerated() {
            let fN = [
                Int(biBuilt.filmMesh.quadIndices[4 * fEi]),
                Int(biBuilt.filmMesh.quadIndices[4 * fEi + 1]),
                Int(biBuilt.filmMesh.quadIndices[4 * fEi + 2]),
                Int(biBuilt.filmMesh.quadIndices[4 * fEi + 3])
            ]
            let sN = [
                Int(biBuilt.subMesh.quadIndices[4 * sEi]),
                Int(biBuilt.subMesh.quadIndices[4 * sEi + 1]),
                Int(biBuilt.subMesh.quadIndices[4 * sEi + 2]),
                Int(biBuilt.subMesh.quadIndices[4 * sEi + 3])
            ]
            for c in 0..<4 {
                #expect(abs(biBuilt.filmMesh.nodeX[fN[c]] - biBuilt.subMesh.nodeX[sN[c]]) < 1e-13)
                #expect(abs(biBuilt.filmMesh.nodeY[fN[c]] - biBuilt.subMesh.nodeY[sN[c]]) < 1e-13)
            }
        }
    }

    // MARK: - 7. Round 1 Audit Regressions

    @Test("clampedToSolid locks grain seeds to mesh.gbSnapSeedCoords on carved GB-snapped domains")
    func testGBSnapSeedCoordsLockInClampedToSolid() {
        let cfg = MacroscopicGeometryConfig2D.preset(.plateWithHole, lx: 1.4, enabled: true)
        let polyCfg = PolycrystalConfig2D(enabled: true, grainCount: 10, seed: 31, snapMeshToGB: true)
        let built = MacroscopicQuadMesher2D.buildSingleLayer(
            config: cfg, nx: 14, ny: 10, lx: 1.4, ly: 0.9, polycrystalConfig: polyCfg
        )
        #expect(built.mesh.hasGBSnap)
        let lockedSeeds = built.mesh.gbSnapSeedCoords
        #expect(lockedSeeds != nil && lockedSeeds!.count == 10)

        let rawMicro = PolycrystalMicrostructure2D(
            config: polyCfg, baseMaterial: ElasticMaterial2D(),
            lx: built.mesh.lx, ly: built.mesh.ly,
            originX: built.mesh.xMin, originY: built.mesh.yMin,
            bcX: built.mesh.bcX, bcY: built.mesh.bcY
        )
        let clamped = rawMicro.clampedToSolid(built.mesh)
        #expect(clamped.grains.count == lockedSeeds!.count)
        for (i, g) in clamped.grains.enumerated() {
            #expect(abs(g.seedX - lockedSeeds![i].0) < 1e-13)
            #expect(abs(g.seedY - lockedSeeds![i].1) < 1e-13)
        }
    }

    @Test("Per-component QuadMesh2D.hasDirichletU and non-collinear PlateMesh2D.hasRigidWzMode")
    func testRigidModeChecksPerComponentAndCollinearWz() {
        let nx: [Double] = [0.0, 1.0, 1.0, 0.0]
        let ny: [Double] = [0.0, 0.0, 1.0, 1.0]
        let quads = [(0, 1, 2, 3)]

        let onlyU1 = QuadMesh2D(
            nodeX: nx, nodeY: ny, quads: quads,
            fixU1: [true, true, true, true],
            fixU2: [false, false, false, false],
            pinRigidModes: false
        )
        #expect(!onlyU1.hasDirichletU, "All-u1 pins leave rigid y-translation unlocked")

        let twoScalar = QuadMesh2D(
            nodeX: nx, nodeY: ny, quads: quads,
            fixU1: [true, false, false, false],
            fixU2: [true, false, false, false],
            pinRigidModes: false
        )
        #expect(!twoScalar.hasDirichletU, "Single node (2 scalar DOFs) leaves rigid rotation unlocked")

        let pinAndRoller = QuadMesh2D(
            nodeX: nx, nodeY: ny, quads: quads,
            fixU1: [true, false, false, false],
            fixU2: [true, true, false, false],
            pinRigidModes: false
        )
        #expect(pinAndRoller.hasDirichletU, "One (u1,u2) pin + one u2 roller locks 2D rigid motion")

        // Collinear pinned wz nodes on bottom edge (y = 0) -> rigid tilt remains
        let q3x = QuadMesh2D(
            nodeX: [0.0, 0.5, 1.0, 0.0, 0.5, 1.0],
            nodeY: [0.0, 0.0, 0.0, 1.0, 1.0, 1.0],
            quads: [(0, 1, 4, 3), (1, 2, 5, 4)],
            fixU1: [true, false, false, false, false, false],
            fixU2: [true, false, true, false, false, false],
            pinRigidModes: false
        )
        let collinearPlate = PlateMesh2D(quadMesh: q3x, fixWz: [true, true, true, false, false, false])
        #expect(collinearPlate.hasRigidWzMode, "3 collinear pinned wz nodes do not prevent out-of-plane roll")

        let nonCollinearPlate = PlateMesh2D(quadMesh: q3x, fixWz: [true, false, true, true, false, false])
        #expect(!nonCollinearPlate.hasRigidWzMode, "3 non-collinear pinned wz nodes eliminate all out-of-plane rigid modes")
    }

    @Test("applyNodeSplitCrack leaves zero orphaned nodes and healthy element Jacobians")
    func testNodeSplitCrackNoOrphanNodes() {
        var cfg = MacroscopicGeometryConfig2D.preset(.sent, lx: 1.0, enabled: true)
        cfg.preCracks = [
            GeometryPreCrack2D(mode: .nodeSplit, x1: 0.0, y1: 0.5, x2: 0.38, y2: 0.5),
            GeometryPreCrack2D(mode: .nodeSplit, x1: 0.40, y1: 0.25, x2: 0.62, y2: 0.75)
        ]
        let built = MacroscopicQuadMesher2D.buildSingleLayer(config: cfg, nx: 16, ny: 12, lx: 1.0, ly: 0.6)
        var valence = [Int](repeating: 0, count: built.mesh.nNodes)
        for q in built.mesh.elements {
            valence[q.nodes.0] += 1
            valence[q.nodes.1] += 1
            valence[q.nodes.2] += 1
            valence[q.nodes.3] += 1
        }
        #expect(valence.allSatisfy { $0 > 0 }, "No zero-valence orphan nodes allowed after node splitting")
        #expect(built.minDetJRatio > 0.01)
    }

    @Test("BC rules anisotropic edge/radial tolerances produce exact counts and finite harmonic lifting")
    func testBCRulesAnisotropicToleranceAndFiniteHarmonicLifting() {
        let cfg = MacroscopicGeometryConfig2D(
            enabled: true,
            preset: .rectangle,
            shape: .rectangle,
            bcRules: [
                GeometryBCRule2D(selector: .left, kind: .fixed, u1Value: 0.0, u2Value: 0.0, label: "Left"),
                GeometryBCRule2D(selector: .right, kind: .prescribedDisp, u1Value: 1.0, u2Value: 0.0, label: "Right")
            ],
            snapBoundaryToSDF: false,
            sdfSmoothPasses: 0
        )
        let nx = 16, ny = 8
        let built = MacroscopicQuadMesher2D.buildSingleLayer(config: cfg, nx: nx, ny: ny, lx: 4.0, ly: 0.5)
        #expect(built.bcRuleMatchedCounts == [ny + 1, ny + 1])
        let u01 = built.mesh.u0_1 ?? []
        let u02 = built.mesh.u0_2 ?? []
        #expect(u01.count == built.mesh.nNodes && u02.count == built.mesh.nNodes)
        #expect(u01.allSatisfy(\.isFinite) && u02.allSatisfy(\.isFinite))
    }

    @Test("Explicit pinned damage sets hasNotch and geometryFingerprint disambiguates meshGeometryTag")
    func testExplicitPinnedDamageHasNotchAndGeometryFingerprint() {
        let cfg = MacroscopicGeometryConfig2D.preset(.rectangle, lx: 1.0, enabled: true)
        let m1 = MacroscopicQuadMesher2D.buildSingleLayer(config: cfg, nx: 8, ny: 8, lx: 1.0, ly: 1.0, meshJitter: 0.0).mesh
        let m2 = MacroscopicQuadMesher2D.buildSingleLayer(config: cfg, nx: 8, ny: 8, lx: 1.0, ly: 1.0, meshJitter: 0.12, meshJitterSeed: 99).mesh
        #expect(m1.nNodes == m2.nNodes && m1.elements.count == m2.elements.count)
        #expect(m1.geometryFingerprint != m2.geometryFingerprint)

        let pfPinned = PhaseFieldFracture2DModel(
            pfKind: .at1,
            gc: 0.5,
            ell: 0.12,
            mesh: m1,
            explicitPinnedDamageNodes: [0, 1]
        )
        #expect(pfPinned.hasNotch)
        #expect(!pfPinned.hasTrivialBranch)
        #expect(pfPinned.elasticThresholdMu == 0.0)
        let pf2 = PhaseFieldFracture2DModel(pfKind: .at1, gc: 0.5, ell: 0.12, mesh: m2)
        let snap1 = pfPinned.fieldSnapshot2D(zFree: pfPinned.homogeneousState(mu: 0.1), mu: 0.1)
        let snap2 = pf2.fieldSnapshot2D(zFree: pf2.homogeneousState(mu: 0.1), mu: 0.1)
        #expect(snap1.meshGeometryTag != snap2.meshGeometryTag)
    }

    @Test("Bilayer validates element map, scales homogeneousEnergy by subAreaRatio, and renders committed plastic overlay")
    func testBilayerValidatesElementMapSubAreaEnergyAndPlasticOverlay() {
        let cfg = MacroscopicGeometryConfig2D.preset(.patternedIsland, lx: 1.2, enabled: true)
        let biBuilt = MacroscopicQuadMesher2D.buildBilayer(config: cfg, nx: 12, ny: 10, lx: 1.2, ly: 0.8)
        let subMat = J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.4, poissonNu: 0.3, yieldStress: 0.05, hardeningH: 0.0, thicknessRatio: 1.5)
        let film = PhaseFieldFracture2DModel(pfKind: .at1, gc: 0.5, ell: 0.10, lam2: .infinity, mesh: biBuilt.filmMesh)

        // (a) Out-of-bounds filmToSubElement must fall back safely instead of crashing
        let badMap = Array(repeating: biBuilt.subMesh.elements.count + 99, count: biBuilt.filmMesh.elements.count)
        let safeBi = BilayerFracture2DModel(film: film, subMesh: biBuilt.subMesh, filmToSubElement: badMap, substrate: subMat, lam2: 0.8)
        #expect(safeBi.filmToSubElement.allSatisfy { $0 >= 0 && $0 < biBuilt.subMesh.elements.count })

        // (b) Exact subAreaRatio scaling in homogeneousEnergy
        let bi = BilayerFracture2DModel(
            film: film, subMesh: biBuilt.subMesh, filmToSubElement: biBuilt.filmToSubElement,
            substrate: subMat, lam2: 0.8
        )
        #expect(bi.subAreaRatio > 1.05)
        let mu = 0.05
        let evS = subMat.evaluate(e11: mu * film.e0_11, e22: mu * film.e0_22, g12: mu * film.e0_g12, ep11Old: 0, ep22Old: 0, gp12Old: 0, pOld: 0)
        let expectedHom = film.homogeneousEnergy(mu: mu) + subMat.thicknessRatio * bi.subAreaRatio * evS.energy
        #expect(abs(bi.homogeneousEnergy(mu: mu) - expectedHom) < 1e-12)

        // (c) Committed J2PlasticHistory2D propagates into substrateOverlay.plasticStrain
        var hist = bi.makeZeroSubstratePlasticHistory()
        for gp in 0..<hist.count {
            hist.p[gp] = 0.025
        }
        let zZero = bi.homogeneousState(mu: 0.01)
        let snapWithHist = bi.fieldSnapshot2D(zFree: zZero, mu: 0.01, subPlasticHistory: hist)
        let maxOverlayP = snapWithHist.substrateOverlay?.plasticStrain.max() ?? 0.0
        #expect(maxOverlayP >= 0.024, "Committed subPlasticHistory should appear in substrateOverlay.plasticStrain (got \(maxOverlayP))")
    }

    // MARK: - 8. Round 2 Audit Regressions

    @Test("Void-clamped Voronoi seeds avoid coincident collapse and preserve interior GB toughness")
    func testVoidClampedSeedsDistinctAndInteriorNotCollapsed() {
        let rho = 0.5
        let polyCfg = PolycrystalConfig2D(enabled: true, grainCount: 16, gbToughnessRatio: rho, seed: 11, snapMeshToGB: false)
        for preset in [MacroscopicGeometryPreset.lPanel] {
            let cfg = MacroscopicGeometryConfig2D.preset(preset, lx: 1.0, enabled: true)
            let built = MacroscopicQuadMesher2D.buildSingleLayer(config: cfg, nx: 20, ny: 20, lx: 1.0, ly: 1.0)
            let raw = PolycrystalMicrostructure2D(
                config: polyCfg, baseMaterial: ElasticMaterial2D(), lx: 1.0, ly: 1.0,
                bcX: .natural, bcY: .natural
            )
            let clamped = raw.clampedToSolid(built.mesh)
            let coords = clamped.grains.map { String(format: "%.9f,%.9f", $0.seedX, $0.seedY) }
            #expect(Set(coords).count == clamped.grains.count, "Clamped seeds on L-panel must remain distinct")

            let assign = clamped.assignToMesh(built.mesh, ell: 0.05)
            #expect(assign.elemGBScale.contains { $0 > rho + 0.05 }, "Grain interiors must retain undamaged Gc scale > rho")
        }
    }

    @Test("Fine-mesh edge BC tolerance prevents orthogonal bleed and L-panel BCs are disjoint")
    func testFineMeshEdgeBCToleranceAndLPanelDisjoint() {
        let rectCfg = MacroscopicGeometryConfig2D(
            enabled: true, preset: .rectangle, shape: .rectangle,
            bcRules: [
                GeometryBCRule2D(selector: .left, kind: .fixed, u1Value: 0.0, u2Value: 0.0, label: "Left"),
                GeometryBCRule2D(selector: .right, kind: .prescribedDisp, u1Value: 1.0, u2Value: 0.0, label: "Right")
            ],
            snapBoundaryToSDF: false, sdfSmoothPasses: 0
        )
        let builtRect = MacroscopicQuadMesher2D.buildSingleLayer(config: rectCfg, nx: 40, ny: 40, lx: 1.0, ly: 1.0)
        #expect(builtRect.bcRuleMatchedCounts == [41, 41], "nx=40 edge rules must match only boundary edge nodes (41), not orthogonal free corners")

        let lCfg = MacroscopicGeometryConfig2D.preset(.lPanel, lx: 1.0, enabled: true)
        let builtL = MacroscopicQuadMesher2D.buildSingleLayer(config: lCfg, nx: 16, ny: 16, lx: 1.0, ly: 1.0)
        #expect(builtL.bcRuleMatchedCounts.count == 2)
        #expect(builtL.bcRuleMatchedCounts[0] > 0 && builtL.bcRuleMatchedCounts[1] > 0)
        let u02 = builtL.mesh.u0_2 ?? []
        for nd in 0..<builtL.mesh.nNodes {
            let x = builtL.mesh.nodeX[nd], y = builtL.mesh.nodeY[nd]
            if x > 0.90 && y < 0.05 && builtL.mesh.fixedU2Nodes[nd] {
                #expect(u02[nd] > 0.5, "Bottom-right arm pull corner must not be clamped to 0")
            }
        }
    }

    @Test("Mixed structured-film & unstructured-substrate snapshots keep structured film grid and substrateOverlay")
    func testMixedStructuredFilmUnstructuredSubstrateSnapshot() throws {
        let filmMesh = QuadMesh2D(nx: 6, ny: 6, lx: 1.0, ly: 1.0, bcX: .natural, bcY: .natural, pinRigidModes: false)
        let subMesh = QuadMesh2D(nx: 8, ny: 6, lx: 1.0, ly: 1.0, bcX: .natural, bcY: .natural, pinRigidModes: true)
        let subMat = J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.4, poissonNu: 0.3, yieldStress: 0.1, hardeningH: 0.0, thicknessRatio: 1.0)
        let film = PhaseFieldFracture2DModel(pfKind: .at1, gc: 0.5, ell: 0.12, lam2: .infinity, mesh: filmMesh)
        let map = Array(0..<filmMesh.elements.count)
        let bi = BilayerFracture2DModel(film: film, subMesh: subMesh, filmToSubElement: map, substrate: subMat, lam2: 0.8)

        let zBi = bi.homogeneousState(mu: 0.1)
        let snapBi = bi.fieldSnapshot2D(zFree: zBi, mu: 0.1)
        #expect(!snapBi.isUnstructured, "Structured film must preserve structured grid layout")
        #expect((snapBi.substrateVonMises?.count ?? 0) == (filmMesh.nx + 1) * (filmMesh.ny + 1))
        #expect(snapBi.substrateOverlay != nil)

        let buck = BucklingFracture2DModel(base: .bilayer(bi), outOfPlane: OutOfPlanePlateConfig2D())
        let zBk = buck.homogeneousState(mu: -0.05)
        let snapBk = buck.fieldSnapshot2D(zFree: zBk, mu: -0.05)
        #expect(!snapBk.isUnstructured)
        #expect((snapBk.wz?.count ?? 0) == (filmMesh.nx + 1) * (filmMesh.ny + 1))
        _ = try #require(snapBk.substrateOverlay)
    }

    @Test("Bilayer preview keeps subMesh unpinned when unconstrained and guards mixed-topology Goldstone modes")
    func testBilayerPreviewUnpinnedSubMeshAndMixedGoldstoneGuard() {
        var patCfg = MacroscopicGeometryConfig2D.preset(.patternedIsland, lx: 1.0, enabled: true)
        patCfg.bcRules = []

        let previewBuilt = MacroscopicQuadMesher2D.buildBilayer(
            config: patCfg, nx: 8, ny: 8, lx: 1.0, ly: 1.0, pinRigidModesIfUnconstrained: false
        )
        #expect(previewBuilt.subMesh.fixedU1Nodes.allSatisfy { !$0 })
        #expect(previewBuilt.subMesh.fixedU2Nodes.allSatisfy { !$0 })

        let solverBuilt = MacroscopicQuadMesher2D.buildBilayer(
            config: patCfg, nx: 8, ny: 8, lx: 1.0, ly: 1.0, pinRigidModesIfUnconstrained: true
        )
        #expect(!solverBuilt.subMesh.hasDirichletU)
        #expect(solverBuilt.subMesh.fixedU1Nodes.contains(true) && solverBuilt.subMesh.fixedU2Nodes.filter { $0 }.count >= 2)

        // Periodic structured film + larger subMesh with linear elastic substrate -> must NOT claim Goldstone translation or crash
        let filmMesh = QuadMesh2D(nx: 4, ny: 4, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic, pinRigidModes: false)
        let subMesh = QuadMesh2D(nx: 6, ny: 6, lx: 1.0, ly: 1.0, bcX: .periodic, bcY: .periodic, pinRigidModes: true)
        let film = PhaseFieldFracture2DModel(pfKind: .at2, gc: 0.5, ell: 0.25, lam2: .infinity, mesh: filmMesh)
        let subMat = J2SubstrateMaterial2D(law: .linearElastic, youngE: 0.4, poissonNu: 0.3, thicknessRatio: 1.0)
        let map = Array(0..<filmMesh.elements.count)
        let bi = BilayerFracture2DModel(film: film, subMesh: subMesh, filmToSubElement: map, substrate: subMat, lam2: 0.8)
        #expect(!bi.supportsGoldstoneTranslation)
        let z0 = bi.homogeneousState(mu: 0.1)
        #expect(bi.translationModes(of: z0).isEmpty)
    }

    // MARK: - 9. Separated Substrate vs Film BCs & Interface Shear Lifting

    @Test("3-DOF Linear and Elastoplastic Winkler separated Film vs Substrate BCs match FD (< 1e-6) and dR/dmu (< 1e-5)")
    func testWinklerSeparatedFilmAndSubstrateBCsFD() {
        for plasticity in [SubstratePlasticityKind.linearElastic, SubstratePlasticityKind.elastoplastic] {
            // (a) .freeEdges (film unconstrained; substrate stretches affinely with zero Δu0)
            var freeCfg = MacroscopicGeometryConfig2D.preset(.plateWithHole, lx: 1.0, enabled: true)
            freeCfg.filmBCMode = .freeEdges
            let builtFree = MacroscopicQuadMesher2D.buildSingleLayer(
                config: freeCfg, nx: 8, ny: 6, lx: 1.0, ly: 0.6,
                pinRigidModesIfUnconstrained: false, hasSubstrate: true
            )
            #expect(builtFree.mesh.fixedU1Nodes.allSatisfy { !$0 })
            #expect(builtFree.mesh.fixedU2Nodes.allSatisfy { !$0 })
            #expect(builtFree.fixedWzNodes.allSatisfy { !$0 })
            #expect(!builtFree.mesh.hasInterfaceDeltaU0)

            let modelFree = PhaseFieldFracture2DModel(
                pfKind: .at2, gc: 0.5, ell: 0.12, lam2: 0.5,
                substratePlasticity: plasticity, substrateYieldStress: 0.08, substrateHardeningH: 0.05,
                mesh: builtFree.mesh, explicitPinnedDamageNodes: builtFree.pinnedDamageNodes
            )
            var zFree = [Double](repeating: 0.0, count: modelFree.nFreeDOFs)
            for i in 0..<zFree.count { zFree[i] = 0.013 * sin(Double(i + 1) * 0.37) }
            verifyFiniteDifference(model: modelFree, z: zFree, mu: 0.18, label: "3DOF-\(plasticity.rawValue)-freeEdges")

            // (b) .custom film BCs producing nonzero Δu0 = u0^f - u0^s
            var customCfg = MacroscopicGeometryConfig2D.preset(.rectangle, lx: 1.0, enabled: true)
            customCfg.filmBCMode = .custom
            customCfg.filmBCRules = [
                GeometryBCRule2D(selector: .left, kind: .prescribedDisp, u1Value: 0.25, u2Value: -0.05, label: "Film Left Slip"),
                GeometryBCRule2D(selector: .right, kind: .prescribedDisp, u1Value: -0.15, u2Value: 0.10, fixWz: true, label: "Film Right")
            ]
            let builtCustom = MacroscopicQuadMesher2D.buildSingleLayer(
                config: customCfg, nx: 8, ny: 6, lx: 1.0, ly: 0.6,
                pinRigidModesIfUnconstrained: false, hasSubstrate: true
            )
            #expect(builtCustom.mesh.hasInterfaceDeltaU0, "Custom film BCs differing from substrate must populate Delta u0")
            #expect(builtCustom.filmBCRuleMatchedCounts == [7, 7])
            let modelCustom = PhaseFieldFracture2DModel(
                pfKind: .at2, gc: 0.5, ell: 0.12, lam2: 0.45,
                substratePlasticity: plasticity, substrateYieldStress: 0.05, substrateHardeningH: 0.02,
                mesh: builtCustom.mesh, explicitPinnedDamageNodes: builtCustom.pinnedDamageNodes
            )
            #expect(!modelCustom.hasTrivialBranch)
            var zCust = [Double](repeating: 0.0, count: modelCustom.nFreeDOFs)
            for i in 0..<zCust.count { zCust[i] = 0.019 * cos(Double(i + 1) * 0.41) }
            let mu = 0.22
            verifyFiniteDifference(model: modelCustom, z: zCust, mu: mu, label: "3DOF-\(plasticity.rawValue)-custom")

            // Also verify residualMu == dR/dmu via central FD on evalState
            let stJac = modelCustom.evalState(wFree: zCust, mu: mu, needJac: true, substrateHistory: nil)
            let epsMu = 1e-6
            let stP = modelCustom.evalState(wFree: zCust, mu: mu + epsMu, needJac: false, substrateHistory: nil)
            let stM = modelCustom.evalState(wFree: zCust, mu: mu - epsMu, needJac: false, substrateHistory: nil)
            let rMu = stJac.residualMu ?? []
            #expect(rMu.count == modelCustom.nFreeDOFs)
            let strideStep = max(1, rMu.count / 20)
            for i in stride(from: 0, to: rMu.count, by: strideStep) {
                let fd = (stP.residual[i] - stM.residual[i]) / (2.0 * epsMu)
                let rel = abs(rMu[i] - fd) / max(1.0, abs(rMu[i]), abs(fd))
                #expect(rel < 1e-5, "3DOF-\(plasticity.rawValue) rMu[\(i)] analytical=\(rMu[i]) vs FD=\(fd)")
            }

            // And verify evalDisplacementSubproblem energy & residual parity with evalState
            var uSub = [Double](repeating: 0.0, count: builtCustom.mesh.nFreeU)
            for iu in 0..<uSub.count { uSub[iu] = zCust[builtCustom.mesh.uSubToCoupled[iu]] }
            var aNodes = [Double](repeating: 0.0, count: builtCustom.mesh.nNodes)
            for nd in 0..<aNodes.count { aNodes[nd] = zCust[builtCustom.mesh.alphaNodeToCoupled[nd]] }
            let subEval = modelCustom.evalDisplacementSubproblem(uSub: uSub, alphaNodes: aNodes, mu: mu, substrateHistory: nil)
            for iu in 0..<min(16, uSub.count) {
                let cDOF = builtCustom.mesh.uSubToCoupled[iu]
                let rel = abs(subEval.residual[iu] - stJac.residual[cDOF]) / max(1.0, abs(stJac.residual[cDOF]))
                #expect(rel < 1e-12, "3DOF-\(plasticity.rawValue) displacement subproblem residual parity")
            }
        }
    }

    @Test("5-DOF Matched and Patterned Bilayer separated Film BCs match FD (< 1e-6)")
    func testBilayerSeparatedFilmBCsFD() {
        let subMat = J2SubstrateMaterial2D(
            law: .elastoplasticJ2, youngE: 0.35, poissonNu: 0.3,
            yieldStress: 0.06, hardeningH: 0.03, thicknessRatio: 1.8
        )
        let configs: [(String, BilayerGeometryMode, FilmBCMode2D, SubstratePlasticityKind)] = [
            ("matched-free", .matchedCarved, .freeEdges, .linearElastic),
            ("matched-custom-EP", .matchedCarved, .custom, .elastoplastic),
            ("patterned-free", .patternedFilmOnContinuousSubstrate, .freeEdges, .linearElastic),
            ("patterned-custom-EP", .patternedFilmOnContinuousSubstrate, .custom, .elastoplastic)
        ]

        for (tag, biMode, fMode, intLaw) in configs {
            var cfg = MacroscopicGeometryConfig2D.preset(
                biMode == .patternedFilmOnContinuousSubstrate ? .patternedIsland : .plateWithHole,
                lx: 1.0, enabled: true
            )
            cfg.bilayerMode = biMode
            cfg.filmBCMode = fMode
            if fMode == .custom {
                cfg.filmBCRules = [
                    GeometryBCRule2D(selector: .box, kind: .prescribedDisp, u1Value: -0.20, u2Value: 0.12,
                                     boxXMin: 0.0, boxXMax: 0.45, boxYMin: 0.0, boxYMax: 1.0, label: "Film Half Pull")
                ]
            }
            let biBuilt = MacroscopicQuadMesher2D.buildBilayer(config: cfg, nx: 8, ny: 6, lx: 1.0, ly: 0.6)
            if fMode == .custom {
                #expect(biBuilt.filmMesh.hasInterfaceDeltaU0, "\(tag): Delta u0 must be populated")
            }
            let film = PhaseFieldFracture2DModel(
                pfKind: .at2, gc: 0.5, ell: 0.12, lam2: .infinity,
                mesh: biBuilt.filmMesh, explicitPinnedDamageNodes: biBuilt.pinnedDamageNodes
            )
            let bi = BilayerFracture2DModel(
                film: film, subMesh: biBuilt.subMesh, filmToSubElement: biBuilt.filmToSubElement,
                substrate: subMat, lam2: 0.55,
                interfacePlasticity: intLaw, interfaceYieldStress: 0.05, interfaceHardeningH: 0.02
            )
            var z = [Double](repeating: 0.0, count: bi.nFreeDOFs)
            for i in 0..<z.count { z[i] = 0.015 * sin(Double(i + 1) * 0.29) }
            verifyFiniteDifference(model: bi, z: z, mu: 0.20, label: "5DOF-\(tag)")
        }
    }

    @Test("6-DOF and 8-DOF Buckling models respect separated Film BCs, free w_z edges, and match FD (< 1e-6)")
    func testBucklingSeparatedFilmBCsAndFreeWzFD() {
        let oop = OutOfPlanePlateConfig2D(enabled: true, thicknessHf: 0.06, foundationKind: .bilateralWinkler, kPerp: 1.8)

        // (a) 6-DOF Winkler + Buckling: .freeEdges leaves w_z completely free
        var wCfg = MacroscopicGeometryConfig2D.preset(.rectangle, lx: 1.0, enabled: true)
        wCfg.filmBCMode = .freeEdges
        let wFreeBuilt = MacroscopicQuadMesher2D.buildSingleLayer(
            config: wCfg, nx: 6, ny: 6, lx: 1.0, ly: 1.0, pinRigidModesIfUnconstrained: false, hasSubstrate: true
        )
        #expect(wFreeBuilt.fixedWzNodes.allSatisfy { !$0 }, ".freeEdges must leave all w_z DOFs free")
        for nl in [SubstratePlasticityKind.linearElastic, SubstratePlasticityKind.elastoplastic] {
            let film = PhaseFieldFracture2DModel(
                pfKind: .at2, gc: 0.5, ell: 0.14, lam2: 0.5,
                substratePlasticity: nl, substrateYieldStress: 0.06, substrateHardeningH: 0.02,
                mesh: wFreeBuilt.mesh
            )
            let buck = BucklingFracture2DModel(base: .singleLayer(film), outOfPlane: oop, fixWz: wFreeBuilt.fixedWzNodes)
            var z = [Double](repeating: 0.0, count: buck.nFreeDOFs)
            for i in 0..<z.count { z[i] = 0.014 * sin(Double(i + 1) * 0.31) }
            verifyFiniteDifference(model: buck, z: z, mu: -0.18, label: "6DOF-free-\(nl.rawValue)")
        }

        // (b) 6-DOF Winkler + Buckling with .custom nonzero Δu0
        wCfg.filmBCMode = .custom
        wCfg.filmBCRules = [
            GeometryBCRule2D(selector: .left, kind: .prescribedDisp, u1Value: 0.18, u2Value: -0.04, fixWz: true, label: "Film Left")
        ]
        let wCustBuilt = MacroscopicQuadMesher2D.buildSingleLayer(
            config: wCfg, nx: 6, ny: 6, lx: 1.0, ly: 1.0, pinRigidModesIfUnconstrained: false, hasSubstrate: true
        )
        #expect(wCustBuilt.mesh.hasInterfaceDeltaU0)
        #expect(wCustBuilt.fixedWzNodes.contains(true))
        for nl in [SubstratePlasticityKind.linearElastic, SubstratePlasticityKind.elastoplastic] {
            let film = PhaseFieldFracture2DModel(
                pfKind: .at2, gc: 0.5, ell: 0.14, lam2: 0.5,
                substratePlasticity: nl, substrateYieldStress: 0.05, substrateHardeningH: 0.02,
                mesh: wCustBuilt.mesh
            )
            let buck = BucklingFracture2DModel(base: .singleLayer(film), outOfPlane: oop, fixWz: wCustBuilt.fixedWzNodes)
            var z = [Double](repeating: 0.0, count: buck.nFreeDOFs)
            for i in 0..<z.count { z[i] = 0.014 * cos(Double(i + 1) * 0.27) }
            verifyFiniteDifference(model: buck, z: z, mu: -0.15, label: "6DOF-custom-\(nl.rawValue)")
        }

        // (c) 8-DOF Bilayer + Buckling with .custom nonzero Δu0
        var biCfg = MacroscopicGeometryConfig2D.preset(.patternedIsland, lx: 1.0, enabled: true)
        biCfg.filmBCMode = .custom
        biCfg.filmBCRules = [
            GeometryBCRule2D(selector: .box, kind: .prescribedDisp, u1Value: 0.12, u2Value: -0.06, fixWz: true,
                             boxXMin: 0.0, boxXMax: 0.35, boxYMin: 0.0, boxYMax: 1.0, label: "Film Edge")
        ]
        let biBuilt = MacroscopicQuadMesher2D.buildBilayer(config: biCfg, nx: 6, ny: 6, lx: 1.0, ly: 1.0)
        #expect(biBuilt.filmMesh.hasInterfaceDeltaU0)
        let filmBi = PhaseFieldFracture2DModel(pfKind: .at2, gc: 0.5, ell: 0.14, lam2: .infinity, mesh: biBuilt.filmMesh)
        let subMat = J2SubstrateMaterial2D(law: .elastoplasticJ2, youngE: 0.35, poissonNu: 0.3, yieldStress: 0.06, hardeningH: 0.02, thicknessRatio: 1.5)
        let bi = BilayerFracture2DModel(
            film: filmBi, subMesh: biBuilt.subMesh, filmToSubElement: biBuilt.filmToSubElement,
            substrate: subMat, lam2: 0.5, interfacePlasticity: .elastoplastic, interfaceYieldStress: 0.05, interfaceHardeningH: 0.02
        )
        let buck8 = BucklingFracture2DModel(base: .bilayer(bi), outOfPlane: oop, fixWz: biBuilt.fixedWzNodes)
        var z8 = [Double](repeating: 0.0, count: buck8.nFreeDOFs)
        for i in 0..<z8.count { z8[i] = 0.012 * sin(Double(i + 1) * 0.23) }
        verifyFiniteDifference(model: buck8, z: z8, mu: -0.16, label: "8DOF-custom-EP")
    }

    @Test("Structured Bilayer with free film edges (pfBilayerFreeFilmEdges) matches FD (< 1e-6) and unlocks film edges")
    func testStructuredBilayerFreeFilmEdges() {
        let subMat = J2SubstrateMaterial2D(law: .linearElastic, youngE: 0.3, poissonNu: 0.3, thicknessRatio: 2.0)
        let biFree = BilayerFracture2DModel(
            pfKind: .at2, gc: 0.5, ell: 0.14, lam2: 0.6,
            substrate: subMat,
            loadingKind: .uniaxialStress,
            nx: 6, ny: 6, lx: 1.0, ly: 1.0,
            bcX: .dirichlet, bcY: .natural,
            filmBCX: .natural, filmBCY: .natural
        )
        #expect(biFree.subMesh.bcX == .dirichlet && biFree.subMesh.bcY == .natural)
        #expect(biFree.film.mesh.bcX == .natural && biFree.film.mesh.bcY == .natural)
        #expect(biFree.film.mesh.fixedU1Nodes.allSatisfy { !$0 } && biFree.film.mesh.fixedU2Nodes.allSatisfy { !$0 })
        #expect(biFree.film.mesh.nFreeU > biFree.subMesh.nFreeU)

        var z = [Double](repeating: 0.0, count: biFree.nFreeDOFs)
        for i in 0..<z.count { z[i] = 0.015 * sin(Double(i + 1) * 0.33) }
        verifyFiniteDifference(model: biFree, z: z, mu: 0.15, label: "StructuredBilayerFreeFilmEdges")

        // Preconditioner SPD inertia has strictly positive eigenvalues (no zero-energy rigid mode failures)
        let prec = biFree.assembleBlock3SPDPreconditioner(zFree: z, mu: 0.15, undamaged: false)
        let inFilm = AccelerateLA.sparseInertia(prec.kFilmU)
        let inSub = AccelerateLA.sparseInertia(prec.kSubU)
        #expect(inFilm?.positive == prec.kFilmU.n && inFilm?.zero == 0 && inFilm?.negative == 0,
                "Film K_uu coupled via interface k_I must be strictly SPD even with all-natural film edges (got \(String(describing: inFilm)))")
        #expect(inSub?.positive == prec.kSubU.n && inSub?.zero == 0 && inSub?.negative == 0)

        // Periodic axes must stay periodic so node/element topology remains conformal
        let biPer = BilayerFracture2DModel(
            pfKind: .at2, gc: 0.5, ell: 0.14, lam2: 0.6,
            substrate: subMat,
            nx: 6, ny: 6, lx: 1.0, ly: 1.0,
            bcX: .periodic, bcY: .dirichlet,
            filmBCX: .natural, filmBCY: .natural
        )
        #expect(biPer.film.mesh.bcX == .periodic && biPer.film.mesh.bcY == .natural)
    }

    @Test("Legacy MacroscopicGeometryConfig2D decodes filmBCMode preserving patterned vs matched defaults")
    func testLegacyFilmBCModeDecoding() throws {
        let jsonPatterned = """
        {
          "enabled": true,
          "preset": "Patterned Island",
          "shape": "Rectangle",
          "bilayerMode": "Patterned Film on Continuous Substrate",
          "cutouts": [],
          "preCracks": [],
          "bcRules": []
        }
        """
        let decodedPat = try JSONDecoder().decode(MacroscopicGeometryConfig2D.self, from: Data(jsonPatterned.utf8))
        #expect(decodedPat.filmBCMode == .freeEdges)
        #expect(decodedPat.filmBCRules.isEmpty)

        let jsonMatched = """
        {
          "enabled": true,
          "preset": "Plate with Hole",
          "shape": "Rectangle",
          "bilayerMode": "Matched Carved Film & Substrate",
          "cutouts": [],
          "preCracks": [],
          "bcRules": []
        }
        """
        let decodedMatch = try JSONDecoder().decode(MacroscopicGeometryConfig2D.self, from: Data(jsonMatched.utf8))
        #expect(decodedMatch.filmBCMode == .matchSubstrate)
        #expect(decodedMatch.filmBCRules.isEmpty)
    }
}
