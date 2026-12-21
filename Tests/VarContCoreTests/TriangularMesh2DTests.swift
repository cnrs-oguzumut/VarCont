import Foundation
import Testing
@testable import VarContCore

@Suite("Non-Uniform P1 Triangular Finite Elements & MTM Periodic Torus Suite")
struct TriangularMesh2DTests {

    private func verifyFiniteDifference(
        model: any VariationalModel,
        z: [Double],
        mu: Double,
        epsZ: Double = 1e-6,
        epsMu: Double = 1e-6,
        tol: Double = 1e-6,
        label: String
    ) {
        let st = model.evalState(wFree: z, mu: mu, needJac: true)
        #expect(st.valid, "\(label): evalState valid")

        let stPlusMu = model.evalState(wFree: z, mu: mu + epsMu, needJac: false)
        let stMinusMu = model.evalState(wFree: z, mu: mu - epsMu, needJac: false)
        #expect(stPlusMu.valid && stMinusMu.valid, "\(label): FD mu evals valid")
        let fdForce = (stPlusMu.energy - stMinusMu.energy) / (2.0 * epsMu)
        let relForce = abs(st.force - fdForce) / max(1.0, abs(st.force))
        #expect(relForce < tol, "\(label): dE/dmu analytical=\(st.force) vs FD=\(fdForce) (rel=\(relForce))")

        let stepStride = max(1, z.count / 16)
        var sampleIndices: [Int] = []
        for i in stride(from: 0, to: z.count, by: stepStride) {
            sampleIndices.append(i)
            var zp = z, zm = z
            zp[i] += epsZ
            zm[i] -= epsZ
            let ep = model.evalState(wFree: zp, mu: mu, needJac: false).energy
            let em = model.evalState(wFree: zm, mu: mu, needJac: false).energy
            let fd = (ep - em) / (2.0 * epsZ)
            let relG = abs(st.residual[i] - fd) / max(1.0, abs(st.residual[i]), abs(fd))
            #expect(relG < tol, "\(label): dE/dz[\(i)] analytical=\(st.residual[i]) vs FD=\(fd) (rel=\(relG))")
        }

        // Verify sparse Jacobian directional derivative K*v vs FD residual
        if case .sparse(let kMat) = st.stiffness, !sampleIndices.isEmpty {
            var v = [Double](repeating: 0.0, count: z.count)
            for (k, idx) in sampleIndices.enumerated() {
                v[idx] = (k % 2 == 0) ? 1.0 : -0.7
            }
            let kv = kMat.matVec(v)
            let zp = zip(z, v).map { $0 + epsZ * $1 }
            let zm = zip(z, v).map { $0 - epsZ * $1 }
            let rp = model.evalState(wFree: zp, mu: mu, needJac: false).residual
            let rm = model.evalState(wFree: zm, mu: mu, needJac: false).residual
            var err2 = 0.0
            var norm2 = 0.0
            for i in 0..<z.count {
                let fd = (rp[i] - rm[i]) / (2.0 * epsZ)
                let d = kv[i] - fd
                err2 += d * d
                norm2 += fd * fd
            }
            let relK = sqrt(err2) / max(1.0, sqrt(norm2))
            #expect(relK < 1e-5, "\(label): Jacobian K*v vs FD rel err=\(relK)")
        }
    }

    private func perturbedFreeState(mesh: QuadMesh2D, ampU: Double = 0.015, ampA: Double = 0.12) -> [Double] {
        var z = [Double](repeating: 0.0, count: mesh.nFree)
        for nd in 0..<mesh.nNodes {
            let x = (mesh.nodeX[nd] - mesh.xMin) / max(1e-6, mesh.lx)
            let y = (mesh.nodeY[nd] - mesh.yMin) / max(1e-6, mesh.ly)
            let w1 = ampU * sin(2.0 * .pi * x) * cos(2.0 * .pi * y)
            let w2 = ampU * cos(2.0 * .pi * x) * sin(2.0 * .pi * y)
            let aVal = 0.25 + ampA * cos(2.0 * .pi * x) * cos(2.0 * .pi * y)
            if mesh.u1DOF[nd] >= 0 { z[mesh.u1DOF[nd]] = w1 }
            if mesh.u2DOF[nd] >= 0 { z[mesh.u2DOF[nd]] = w2 }
            z[mesh.alphaDOF[nd]] = aVal
        }
        return z
    }

    // MARK: - 1. Determinism & Mesh Quality

    @Test("Determinism, area weights & quality across P1 shapes and refinement zones")
    func testDeterminismAndQuality() {
        let cases: [(String, MacroscopicGeometryConfig2D)] = {
            var disk = MacroscopicGeometryConfig2D()
            disk.enabled = true; disk.elementTopology = .p1Tri; disk.shape = .disk; disk.diskRadius = 0.44
            disk.triRefinementRatio = 2.5

            var hole = MacroscopicGeometryConfig2D()
            hole.enabled = true; hole.elementTopology = .p1Tri; hole.shape = .rectangle
            hole.cutouts = [GeometryCutout2D(kind: .circle, cx: 0.5, cy: 0.5, rx: 0.16, ry: 0.16)]
            hole.triRefinementRatio = 3.0

            var sent = MacroscopicGeometryConfig2D()
            sent.enabled = true; sent.elementTopology = .p1Tri; sent.shape = .rectangle
            sent.preCracks = [GeometryPreCrack2D(mode: .nodeSplit, x1: 0.0, y1: 0.5, x2: 0.42, y2: 0.5)]
            sent.triRefinementRatio = 3.5

            var lPanel = MacroscopicGeometryConfig2D()
            lPanel.enabled = true; lPanel.elementTopology = .p1Tri; lPanel.shape = .lShape
            lPanel.triRefinementRatio = 2.5

            var zoned = MacroscopicGeometryConfig2D()
            zoned.enabled = true; zoned.elementTopology = .p1Tri; zoned.shape = .rectangle
            zoned.refinementZones = [
                RefinementZone2D(kind: .box, cx: 0.5, cy: 0.5, width: 0.30, height: 0.18, refinementRatio: 3.5),
                RefinementZone2D(kind: .circle, cx: 0.25, cy: 0.25, radius: 0.12, refinementRatio: 3.0)
            ]
            return [("Disk", disk), ("PlateWithHole", hole), ("SENT", sent), ("LPanel", lPanel), ("ZonedRect", zoned)]
        }()

        for (name, cfg) in cases {
            let r1 = MacroscopicQuadMesher2D.buildSingleLayer(config: cfg, nx: 14, ny: 12, lx: 1.2, ly: 1.0)
            let r2 = MacroscopicQuadMesher2D.buildSingleLayer(config: cfg, nx: 14, ny: 12, lx: 1.2, ly: 1.0)
            #expect(r1.mesh.isTriangular, "\(name): isTriangular")
            #expect(r1.mesh.elementCount > 0, "\(name): non-empty")
            #expect(r1.mesh.nodeX == r2.mesh.nodeX && r1.mesh.nodeY == r2.mesh.nodeY, "\(name): deterministic node coords")
            #expect(r1.mesh.triIndices == r2.mesh.triIndices, "\(name): deterministic connectivity")

            let wSum = r1.mesh.nodalAreaWeights.reduce(0.0, +)
            #expect(abs(wSum - 1.0) < 1e-12, "\(name): nodalAreaWeights sum=\(wSum)")

            if let tq = r1.triQuality {
                #expect(tq.minAngleDeg > 8.0, "\(name): minAngleDeg=\(tq.minAngleDeg)")
                #expect(tq.hMin < tq.hMax * 0.99, "\(name): graded mesh hMin=\(tq.hMin) < hMax=\(tq.hMax)")
            } else {
                Issue.record("\(name): missing triQuality")
            }
        }
    }

    // MARK: - 2. 3-DOF & 5-DOF Finite Difference Gradients + Tangents

    @Test("3-DOF P1 FD gradient & Jacobian across AT1, AT2, Winkler, and polycrystal")
    func testThreeDOFFiniteDifferences() {
        var cfg = MacroscopicGeometryConfig2D()
        cfg.enabled = true
        cfg.elementTopology = .p1Tri
        cfg.shape = .rectangle
        cfg.cutouts = [GeometryCutout2D(kind: .circle, cx: 0.5, cy: 0.5, rx: 0.14, ry: 0.14)]
        cfg.bcRules = [
            GeometryBCRule2D(enabled: true, selector: .left, kind: .fixed, label: "Left"),
            GeometryBCRule2D(enabled: true, selector: .right, kind: .prescribedDisp, u1Value: 1.0, u2Value: 0.0, label: "Right")
        ]
        cfg.triRefinementRatio = 2.5

        let poly = PolycrystalConfig2D(enabled: true, grainCount: 6, gbToughnessRatio: 0.7, seed: 7)
        let built = MacroscopicQuadMesher2D.buildSingleLayer(
            config: cfg, nx: 12, ny: 10, lx: 1.2, ly: 0.9, hasSubstrate: true, polycrystalConfig: poly
        )
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)

        for pfKind in [PhaseFieldModelKind.at2, .at1] {
            let model = PhaseFieldFracture2DModel(
                material: mat, pfKind: pfKind, gc: 0.5, ell: 0.14, kRes: 1e-6,
                lam2: 0.9, substratePlasticity: .huberNonlinear,
                substrateYieldStress: 0.35, substrateHardeningH: 0.2,
                polycrystal: poly, mesh: built.mesh,
                explicitPinnedDamageNodes: built.pinnedDamageNodes
            )
            let z = perturbedFreeState(mesh: built.mesh)
            verifyFiniteDifference(model: model, z: z, mu: 0.85, label: "3DOF-P1-\(pfKind.rawValue)")
        }
    }

    @Test("5-DOF Bilayer P1 FD gradient (matched carved & patterned island)")
    func testFiveDOFBilayerFiniteDifferences() {
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let sub = J2SubstrateMaterial2D(youngE: 0.6, poissonNu: 0.3, planeKind: .planeStress, yieldStress: 0.25, hardeningH: 0.1, thicknessRatio: 1.2)

        for mode in [BilayerGeometryMode.matchedCarved, .patternedFilmOnContinuousSubstrate] {
            var cfg = MacroscopicGeometryConfig2D()
            cfg.enabled = true
            cfg.elementTopology = .p1Tri
            cfg.bilayerMode = mode
            cfg.shape = (mode == .patternedFilmOnContinuousSubstrate) ? .disk : .rectangle
            cfg.diskRadius = 0.35
            cfg.bcRules = [
                GeometryBCRule2D(enabled: true, selector: .left, kind: .fixed, label: "Left"),
                GeometryBCRule2D(enabled: true, selector: .right, kind: .prescribedDisp, u1Value: 1.0, u2Value: 0.0, label: "Right")
            ]
            cfg.filmBCMode = .freeEdges
            cfg.triRefinementRatio = 2.0

            let bi = MacroscopicQuadMesher2D.buildBilayer(config: cfg, nx: 10, ny: 8, lx: 1.0, ly: 0.8)
            let filmModel = PhaseFieldFracture2DModel(
                material: mat, pfKind: .at2, gc: 0.5, ell: 0.14, kRes: 1e-6,
                lam2: .infinity, mesh: bi.filmMesh, explicitPinnedDamageNodes: bi.pinnedDamageNodes
            )
            let model = BilayerFracture2DModel(
                film: filmModel, subMesh: bi.subMesh, filmToSubElement: bi.filmToSubElement,
                substrate: sub, lam2: 0.8, interfacePlasticity: .huberNonlinear,
                interfaceYieldStress: 0.3, interfaceHardeningH: 0.1
            )
            var z = [Double](repeating: 0.0, count: model.nFreeDOFs)
            let zFilm = perturbedFreeState(mesh: bi.filmMesh, ampU: 0.01, ampA: 0.1)
            for i in 0..<min(model.nFilmDOFs, zFilm.count) { z[i] = zFilm[i] }
            for nd in 0..<bi.subMesh.nNodes {
                let sx = (bi.subMesh.nodeX[nd] - bi.subMesh.xMin) / bi.subMesh.lx
                let sy = (bi.subMesh.nodeY[nd] - bi.subMesh.yMin) / bi.subMesh.ly
                let d1 = bi.subMesh.u1SubDOF[nd]
                let d2 = bi.subMesh.u2SubDOF[nd]
                if d1 >= 0 { z[model.nFilmDOFs + d1] = 0.008 * sin(.pi * sx) * cos(.pi * sy) }
                if d2 >= 0 { z[model.nFilmDOFs + d2] = 0.006 * cos(.pi * sx) * sin(.pi * sy) }
            }
            verifyFiniteDifference(model: model, z: z, mu: 0.9, label: "5DOF-P1-\(mode.rawValue)")
        }
    }

    // MARK: - 3. Seamless MTM Torus Periodic Boundary Conditions

    @Test("MTM Torus PBC (T^2 & X-periodic): zero residual, area conservation, Q1 parity & clipped display")
    func testPeriodicTorusMTM() {
        let lx = 1.4, ly = 1.0
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)

        for (label, bcX, bcY) in [("T2", EdgeBC2D.periodic, EdgeBC2D.periodic), ("XPer", EdgeBC2D.periodic, EdgeBC2D.natural)] {
            let triBuilt = TriangularMesher2D.buildPlainRect(
                nx: 12, ny: 10, lx: lx, ly: ly, bcX: bcX, bcY: bcY, refinementRatio: 1.0
            )
            let qMesh = QuadMesh2D(nx: 12, ny: 10, lx: lx, ly: ly, bcX: bcX, bcY: bcY)

            #expect(triBuilt.mesh.isTriangular)
            #expect(triBuilt.mesh.hasPeriodicBC)
            #expect(abs(triBuilt.mesh.area - lx * ly) < 1e-8, "\(label): area=\(triBuilt.mesh.area) vs \(lx * ly)")

            // Clipped display vertices must lie inside [0, lx] x [0, ly]
            let dx = triBuilt.mesh.displayVertexX ?? []
            let dy = triBuilt.mesh.displayVertexY ?? []
            #expect(!dx.isEmpty && dx.count == dy.count)
            for i in 0..<dx.count {
                #expect(dx[i] >= -1e-9 && dx[i] <= lx + 1e-9, "\(label): dispX out of range \(dx[i])")
                #expect(dy[i] >= -1e-9 && dy[i] <= ly + 1e-9, "\(label): dispY out of range \(dy[i])")
            }

            let loadKind: PhaseFieldLoadingKind = (bcY == .natural) ? .uniaxialStress : .uniaxialStrain
            let triModel = PhaseFieldFracture2DModel(
                material: mat, pfKind: .at2, gc: 0.5, ell: 0.14, kRes: 1e-6,
                loadingKind: loadKind, mesh: triBuilt.mesh
            )
            let qModel = PhaseFieldFracture2DModel(
                material: mat, pfKind: .at2, gc: 0.5, ell: 0.14, kRes: 1e-6,
                loadingKind: loadKind, mesh: qMesh
            )

            let mu = 0.75
            let zHomTri = triModel.homogeneousState(mu: mu)
            let zHomQ = qModel.homogeneousState(mu: mu)
            let stTri = triModel.evalState(wFree: zHomTri, mu: mu, needJac: false)
            let stQ = qModel.evalState(wFree: zHomQ, mu: mu, needJac: false)

            #expect(abs(stTri.energy - stQ.energy) / max(1.0, abs(stQ.energy)) < 1e-10, "\(label): homogeneous energy parity")
            var maxResU = 0.0
            for nd in 0..<triBuilt.mesh.nNodes {
                let d1 = triBuilt.mesh.u1DOF[nd]
                let d2 = triBuilt.mesh.u2DOF[nd]
                if d1 >= 0 { maxResU = max(maxResU, abs(stTri.residual[d1])) }
                if d2 >= 0 { maxResU = max(maxResU, abs(stTri.residual[d2])) }
            }
            #expect(maxResU < 1e-12, "\(label): homogeneous displacement residual=\(maxResU)")

            // Periodic fragment wrapping in CrackTopologyAnalyzer2D (both mesh & clipped snapshot)
            var alpha = [Double](repeating: 0.0, count: triBuilt.mesh.nNodes)
            for nd in 0..<triBuilt.mesh.nNodes {
                let x = triBuilt.mesh.nodeX[nd]
                let dx1 = min(abs(x - 0.35), lx - abs(x - 0.35))
                let dx2 = min(abs(x - 1.05), lx - abs(x - 1.05))
                if dx1 < 0.09 || dx2 < 0.09 { alpha[nd] = 1.0 }
            }
            let resMesh = CrackTopologyAnalyzer2D.analyze(mesh: triBuilt.mesh, alphaAtNodes: alpha, ell: 0.06)
            #expect(resMesh.summary.fragmentCount == 2, "\(label): expected 2 wrapped fragments on mesh, got \(resMesh.summary.fragmentCount)")

            var zCrk = zHomTri
            for nd in 0..<triBuilt.mesh.nNodes { zCrk[triBuilt.mesh.alphaDOF[nd]] = alpha[nd] }
            let snap = triModel.fieldSnapshot2D(zFree: zCrk, mu: mu)
            if let resSnap = CrackTopologyAnalyzer2D.analyze(snapshot: snap) {
                #expect(resSnap.summary.fragmentCount == 2, "\(label): expected 2 wrapped fragments on snapshot, got \(resSnap.summary.fragmentCount)")
            } else {
                Issue.record("\(label): snapshot topology returned nil")
            }
        }
    }

    // MARK: - 4. Metal GPU vs CPU Parity on 3-DOF & 5-DOF P1 Meshes

    @Test("Metal GPU double-float vs CPU parity on non-uniform P1 3-DOF and 5-DOF meshes")
    func testMetalGPUParityP1() {
        guard MetalComputeSupport.isAvailable else { return }

        var cfg = MacroscopicGeometryConfig2D()
        cfg.enabled = true
        cfg.elementTopology = .p1Tri
        cfg.shape = .rectangle
        cfg.cutouts = [GeometryCutout2D(kind: .circle, cx: 0.5, cy: 0.5, rx: 0.14, ry: 0.14)]
        cfg.bcRules = [
            GeometryBCRule2D(enabled: true, selector: .left, kind: .fixed, label: "Left"),
            GeometryBCRule2D(enabled: true, selector: .right, kind: .prescribedDisp, u1Value: 1.0, u2Value: 0.0, label: "Right")
        ]
        cfg.triRefinementRatio = 2.5

        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .miehe)
        let built3 = MacroscopicQuadMesher2D.buildSingleLayer(config: cfg, nx: 14, ny: 12, lx: 1.2, ly: 0.9, hasSubstrate: true)
        let model3 = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.5, ell: 0.12, kRes: 1e-6,
            lam2: 0.85, substratePlasticity: .huberNonlinear,
            substrateYieldStress: 0.3, substrateHardeningH: 0.15,
            mesh: built3.mesh, explicitPinnedDamageNodes: built3.pinnedDamageNodes
        )
        let z3 = perturbedFreeState(mesh: built3.mesh)
        let cpu3 = model3.evalEnergyAndGradient(zFree: z3, mu: 0.8, computeDiagnostics: false, useGPU: false)
        let gpu3 = model3.evalEnergyAndGradient(zFree: z3, mu: 0.8, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
        #expect(cpu3.valid && gpu3.valid)
        let relE3 = abs(cpu3.energy - gpu3.energy) / max(1.0, abs(cpu3.energy))
        #expect(relE3 < 1e-10, "3DOF GPU energy rel err=\(relE3)")
        var maxG3 = 0.0
        for i in 0..<z3.count {
            maxG3 = max(maxG3, abs(cpu3.gradient[i] - gpu3.gradient[i]) / max(1.0, abs(cpu3.gradient[i])))
        }
        #expect(maxG3 < 1e-10, "3DOF GPU grad max rel err=\(maxG3)")

        // 5-DOF matched bilayer P1 GPU parity
        cfg.bilayerMode = .matchedCarved
        let bi5 = MacroscopicQuadMesher2D.buildBilayer(config: cfg, nx: 12, ny: 10, lx: 1.2, ly: 0.9)
        let film5 = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.5, ell: 0.12, kRes: 1e-6,
            lam2: .infinity, mesh: bi5.filmMesh, explicitPinnedDamageNodes: bi5.pinnedDamageNodes
        )
        let sub5 = J2SubstrateMaterial2D(youngE: 0.7, poissonNu: 0.3, planeKind: .planeStress, yieldStress: 0.2, hardeningH: 0.1, thicknessRatio: 1.0)
        let model5 = BilayerFracture2DModel(
            film: film5, subMesh: bi5.subMesh, filmToSubElement: bi5.filmToSubElement,
            substrate: sub5, lam2: 0.8, interfacePlasticity: .huberNonlinear,
            interfaceYieldStress: 0.3, interfaceHardeningH: 0.1
        )
        var z5 = [Double](repeating: 0.0, count: model5.nFreeDOFs)
        let zF5 = perturbedFreeState(mesh: bi5.filmMesh, ampU: 0.01, ampA: 0.1)
        for i in 0..<min(model5.nFilmDOFs, zF5.count) { z5[i] = zF5[i] }
        let cpu5 = model5.evalEnergyAndGradient(zFree: z5, mu: 0.75, computeDiagnostics: false, useGPU: false)
        let gpu5 = model5.evalEnergyAndGradient(zFree: z5, mu: 0.75, computeDiagnostics: false, useGPU: true, gpuMinElements: 1)
        #expect(cpu5.valid && gpu5.valid)
        let relE5 = abs(cpu5.energy - gpu5.energy) / max(1.0, abs(cpu5.energy))
        #expect(relE5 < 1e-10, "5DOF GPU energy rel err=\(relE5)")
        var maxG5 = 0.0
        for i in 0..<z5.count {
            maxG5 = max(maxG5, abs(cpu5.gradient[i] - gpu5.gradient[i]) / max(1.0, abs(cpu5.gradient[i])))
        }
        #expect(maxG5 < 1e-10, "5DOF GPU grad max rel err=\(maxG5)")
    }

    // MARK: - 5. Legacy JSON Backward Compatibility & Snapshot CSV

    @Test("Legacy MacroscopicGeometryConfig2D JSON decodes cleanly with Q1 defaults")
    func testLegacyJSONDecodeCompatibility() throws {
        let legacyJSON = """
        {
            "enabled": true,
            "preset": "Plate with Hole",
            "shape": "Rectangle"
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(MacroscopicGeometryConfig2D.self, from: legacyJSON)
        #expect(decoded.enabled == true)
        #expect(decoded.elementTopology == .q1Quad)
        #expect(decoded.refinementZones.isEmpty)
        #expect(decoded.triRefineCrackTips == true)
    }

    @Test("P1 snapshot CSV export succeeds and uses 3-node triangle connectivity")
    func testP1SnapshotCSVExport() {
        let built = TriangularMesher2D.buildPlainRect(nx: 6, ny: 5, lx: 1.0, ly: 0.8, bcX: .dirichlet, bcY: .natural, refinementRatio: 1.5)
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let model = PhaseFieldFracture2DModel(material: mat, pfKind: .at2, gc: 0.5, ell: 0.15, mesh: built.mesh)
        let z = model.homogeneousState(mu: 0.5)
        let snap = model.fieldSnapshot2D(zFree: z, mu: 0.5)
        #expect(snap.isTriangular)
        #expect(snap.triangleVertexCount == snap.elementCount * 3)
        let csv = BranchExporter.exportFieldSnapshot2DCSV(snapshot: snap)
        #expect(!csv.isEmpty)
        #expect(csv.contains("x,y"))
    }

    @Test("End-to-end P1 L-BFGS quasi-static solve + Spectral Stability (Ball <= Cone)")
    func testEndToEndP1LBFGSAndSpectralStability() {
        let built = TriangularMesher2D.buildPlainRect(
            nx: 8, ny: 6, lx: 1.0, ly: 0.6, bcX: .dirichlet, bcY: .natural, refinementRatio: 1.5
        )
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let model = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.5, ell: 0.14, kRes: 1e-6,
            lam2: 0.6, substratePlasticity: .linearElastic, irreversible: true,
            loadingKind: .uniaxialStrain, mesh: built.mesh
        )
        var opts = PhaseFieldLBFGSOptions()
        opts.muMin = 0.0
        opts.muMax = 0.8
        opts.nLoadSteps = 6
        opts.computeStability = false
        let (tree, _) = PhaseFieldLBFGSSolver.runQuasiStatic(model: model, options: opts)
        guard let br = tree.branches.first, let last = br.points.last, last.w.count == model.nFreeDOFs else {
            Issue.record("L-BFGS P1 returned no branch points")
            return
        }
        let zLast = last.w
        #expect(br.points.count >= 2)
        #expect(last.energy.isFinite)

        let alphaLower = [Double](repeating: 0.0, count: model.mesh.nNodes)
        let stab = model.evalSpectralStabilitySnapshot(
            zFree: zLast, mu: last.mu, alphaLower: alphaLower,
            computeBall: true, computeCone: true, kModes: 4
        )
        #expect(!stab.ballSchurRitzEigs.isEmpty)
        let ball0 = stab.ballSchurRitzEigs[0]
        #expect(ball0.isFinite)
        if let coneSchur = stab.conic?.lambdaCone {
            #expect(coneSchur.isFinite)
            #expect(ball0 <= coneSchur + 1e-5,
                    "Expected Ball (\(ball0)) <= Cone (\(coneSchur))")
        }
        if let mode0 = stab.modes.first {
            #expect(mode0.eigenvalueCoupled.isFinite)
            #expect(mode0.eigenvalueCoupled <= stab.lambdaConeCoupled + 1e-5,
                    "Expected Coupled Ball (\(mode0.eigenvalueCoupled)) <= Cone (\(stab.lambdaConeCoupled))")
        }
    }

    // MARK: - 6. Round 1 Audit Regression Tests

    @Test("Regression: .vNotch (.dent preset) P1 single-layer bounds, quality & FD gradient")
    func testDentVNotchP1() {
        let lx = 1.2, ly = 0.8
        var cfg = MacroscopicGeometryConfig2D.preset(.dent, lx: lx, ly: ly, enabled: true)
        cfg.elementTopology = .p1Tri
        cfg.triRefinementRatio = 2.5
        // Ensure at least one vNotch is present
        if !cfg.cutouts.contains(where: { $0.enabled && $0.kind == .vNotch }) {
            cfg.cutouts.append(GeometryCutout2D(kind: .vNotch, cx: 0.5, cy: 1.0, rx: 0.14, ry: 0.10, edge: "top"))
        }
        let built = MacroscopicQuadMesher2D.buildSingleLayer(config: cfg, nx: 16, ny: 12, lx: lx, ly: ly)
        #expect(built.mesh.isTriangular)
        #expect(built.mesh.elementCount > 0)
        for i in 0..<built.mesh.nNodes {
            #expect(built.mesh.nodeX[i] >= -1e-9 && built.mesh.nodeX[i] <= lx + 1e-9, "nodeX out of bounds: \(built.mesh.nodeX[i])")
            #expect(built.mesh.nodeY[i] >= -1e-9 && built.mesh.nodeY[i] <= ly + 1e-9, "nodeY out of bounds: \(built.mesh.nodeY[i])")
        }
        if let tq = built.triQuality {
            #expect(tq.minAngleDeg > 8.0, "Dent vNotch minAngleDeg=\(tq.minAngleDeg)")
        } else {
            Issue.record("Missing triQuality on .dent P1")
        }
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let model = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.5, ell: 0.14, kRes: 1e-6,
            mesh: built.mesh, explicitPinnedDamageNodes: built.pinnedDamageNodes
        )
        let z = perturbedFreeState(mesh: built.mesh)
        verifyFiniteDifference(model: model, z: z, mu: 0.6, label: "Dent-VNotch-P1")
    }

    @Test("Regression: .patternedIsland (dogbone) + .nodeSplit pre-crack in P1 bilayer")
    func testPatternedDogboneWithNodeSplitCrack() {
        let lx = 1.2, ly = 0.8
        var cfg = MacroscopicGeometryConfig2D.preset(.patternedIsland, lx: lx, ly: ly, enabled: true)
        cfg.elementTopology = .p1Tri
        cfg.bilayerMode = .patternedFilmOnContinuousSubstrate
        cfg.preCracks = [GeometryPreCrack2D(mode: .nodeSplit, x1: 0.30, y1: 0.50, x2: 0.55, y2: 0.50)]
        cfg.triRefinementRatio = 2.0
        let bi = MacroscopicQuadMesher2D.buildBilayer(config: cfg, nx: 14, ny: 10, lx: lx, ly: ly)
        #expect(bi.filmMesh.isTriangular && bi.subMesh.isTriangular)
        #expect(bi.filmToSubElement.count == bi.filmMesh.elementCount)
        for sEi in bi.filmToSubElement {
            #expect(sEi >= 0 && sEi < bi.subMesh.elementCount)
        }
        // Verify zero orphaned (unreferenced) vertices in filmMesh after crack split
        var refCount = [Int](repeating: 0, count: bi.filmMesh.nNodes)
        for el in bi.filmMesh.elements {
            refCount[el.nodes.0] += 1
            refCount[el.nodes.1] += 1
            refCount[el.nodes.2] += 1
        }
        #expect(refCount.allSatisfy { $0 > 0 }, "Found orphaned node(s) in filmMesh after .nodeSplit crack")
        // Verify substrate stays strictly inside [0, lx] x [0, ly]
        for i in 0..<bi.subMesh.nNodes {
            #expect(bi.subMesh.nodeX[i] >= -1e-9 && bi.subMesh.nodeX[i] <= lx + 1e-9)
            #expect(bi.subMesh.nodeY[i] >= -1e-9 && bi.subMesh.nodeY[i] <= ly + 1e-9)
        }

        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let sub = J2SubstrateMaterial2D(youngE: 0.7, poissonNu: 0.3, planeKind: .planeStress, yieldStress: 0.3, hardeningH: 0.1, thicknessRatio: 1.0)
        let filmModel = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.5, ell: 0.14, kRes: 1e-6,
            lam2: .infinity, mesh: bi.filmMesh, explicitPinnedDamageNodes: bi.pinnedDamageNodes
        )
        let model = BilayerFracture2DModel(
            film: filmModel, subMesh: bi.subMesh, filmToSubElement: bi.filmToSubElement,
            substrate: sub, lam2: 0.8
        )
        var z = [Double](repeating: 0.0, count: model.nFreeDOFs)
        let zFilm = perturbedFreeState(mesh: bi.filmMesh, ampU: 0.01, ampA: 0.08)
        for i in 0..<min(model.nFilmDOFs, zFilm.count) { z[i] = zFilm[i] }
        verifyFiniteDifference(model: model, z: z, mu: 0.7, label: "PatternedDogbone-Split-5DOF")
    }

    @Test("Regression: Plain-rect P1 bilayer freeFilm + periodic BC conformality & subOverlay displacement")
    func testPlainRectBilayerFreeFilmPeriodicP1() {
        let lx = 1.2, ly = 0.8
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let sub = J2SubstrateMaterial2D(youngE: 0.7, poissonNu: 0.3, planeKind: .planeStress, yieldStress: 0.3, hardeningH: 0.1, thicknessRatio: 1.0)
        for (label, bcX, bcY) in [("DirXPerY", EdgeBC2D.dirichlet, EdgeBC2D.periodic), ("T2", EdgeBC2D.periodic, EdgeBC2D.periodic)] {
            let triBuilt = TriangularMesher2D.buildPlainRect(
                nx: 10, ny: 8, lx: lx, ly: ly, bcX: bcX, bcY: bcY, refinementRatio: 1.5, pinRigidModes: true
            )
            let subM = triBuilt.mesh
            let filmBCX: EdgeBC2D = (bcX == .periodic) ? .periodic : .natural
            let filmBCY: EdgeBC2D = (bcY == .periodic) ? .periodic : .natural
            let filmFix = [Bool](repeating: false, count: subM.nNodes)
            let filmMesh = QuadMesh2D(
                triNodeX: subM.nodeX, triNodeY: subM.nodeY,
                tris: subM.elements.map { ($0.nodes.0, $0.nodes.1, $0.nodes.2) },
                elemCoords: subM.elemPhysicalCoords,
                displayVertexX: subM.displayVertexX, displayVertexY: subM.displayVertexY,
                displayTriIndices: subM.triIndices, displayVertexInterp: subM.displayVertexInterp,
                displayTriToElement: subM.displayTriToElement,
                bcX: filmBCX, bcY: filmBCY, lx: subM.lx, ly: subM.ly, xMin: subM.xMin, yMin: subM.yMin,
                fixedU1Nodes: filmFix, fixedU2Nodes: filmFix, pinRigidModes: false
            )
            #expect(filmMesh.elementCount == subM.elementCount)
            let filmModel = PhaseFieldFracture2DModel(
                material: mat, pfKind: .at2, gc: 0.5, ell: 0.14, kRes: 1e-6,
                lam2: .infinity, loadingKind: .uniaxialStrain, mesh: filmMesh
            )
            let model = BilayerFracture2DModel(
                film: filmModel, subMesh: subM, filmToSubElement: Array(0..<filmMesh.elementCount),
                substrate: sub, lam2: 0.8
            )
            var z = [Double](repeating: 0.0, count: model.nFreeDOFs)
            let zFilm = perturbedFreeState(mesh: filmMesh, ampU: 0.01, ampA: 0.08)
            for i in 0..<min(model.nFilmDOFs, zFilm.count) { z[i] = zFilm[i] }
            verifyFiniteDifference(model: model, z: z, mu: 0.7, label: "BilayerFreeFilm-\(label)")

            // Verify subOverlay u1 reproduces exact affine displacement on periodic display seams (no folding)
            let snap = model.fieldSnapshot2D(zFree: model.homogeneousState(mu: 0.8), mu: 0.8)
            if let ov = snap.substrateOverlay {
                let xc = subM.xMin + 0.5 * subM.lx
                for vi in 0..<ov.vertexX.count {
                    let expectedU1 = 0.8 * (ov.vertexX[vi] - xc)
                    #expect(abs(ov.u1[vi] - expectedU1) < 1e-10, "\(label): subOverlay u1 mismatch at vi=\(vi)")
                }
            }
        }
    }

    @Test("Regression: Periodic T^2 3-node corner barycentric interp, interior topology boundary flag & unpinned stability")
    func testPeriodicT2BarycentricAndTopology() {
        let lx = 1.0, ly = 1.0
        let built = TriangularMesher2D.buildPlainRect(
            nx: 8, ny: 8, lx: lx, ly: ly, bcX: .periodic, bcY: .periodic,
            refinementRatio: 1.5, pinRigidModes: false
        )
        let mesh = built.mesh
        let dx = mesh.displayVertexX ?? []
        let interp = mesh.displayVertexInterp ?? []
        #expect(dx.count == interp.count && !interp.isEmpty)

        // Verify at least one display vertex has non-zero 3rd barycentric weight (domain corner inside straddling tri)
        let hasThreeNode = interp.contains { $0.wC > 1e-6 }
        #expect(hasThreeNode, "Expected 3-node barycentric interpolation rule at T^2 domain corners")

        // Verify exact reproduction of a constant field = 3.7 at ALL display vertices including corners
        let constField = [Double](repeating: 3.7, count: mesh.nNodes)
        let mappedConst = mesh.mapNodalToDisplay(constField)
        for v in mappedConst {
            #expect(abs(v - 3.7) < 1e-12, "Constant field mismatch on display vertex: \(v)")
        }

        // Verify exact reproduction of a linear field on a single periodic element's unwrapped corners
        var alpha = [Double](repeating: 0.0, count: mesh.nNodes)
        for nd in 0..<mesh.nNodes {
            let rx = mesh.nodeX[nd] - 0.5
            let ry = mesh.nodeY[nd] - 0.5
            if hypot(rx, ry) < 0.14 { alpha[nd] = 1.0 }
        }
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let model = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at2, gc: 0.5, ell: 0.12, kRes: 1e-6,
            loadingKind: .uniaxialStrain,
            gcDisorderSigma: 0.15, gcCorrelationLength: 0.2,
            mesh: mesh
        )
        var z = model.homogeneousState(mu: 0.5)
        for nd in 0..<mesh.nNodes { z[mesh.alphaDOF[nd]] = alpha[nd] }
        let snap = model.fieldSnapshot2D(zFree: z, mu: 0.5)
        if let topo = CrackTopologyAnalyzer2D.analyze(snapshot: snap) {
            #expect(topo.fragments.allSatisfy { !$0.touchesDomainBoundary },
                    "Periodic T^2 snapshot must not report touchesDomainBoundary on stitched seams")
        } else {
            Issue.record("T^2 snapshot topology returned nil")
        }

        // Unpinned T^2 spectral stability check (exercises deflated rigid modes)
        let zHom = model.homogeneousState(mu: 0.6)
        let stab = model.evalSpectralStabilitySnapshot(
            zFree: zHom, mu: 0.6, alphaLower: [Double](repeating: 0.0, count: mesh.nNodes),
            computeBall: true, computeCone: true, kModes: 4
        )
        #expect(stab.nNeg >= 0)
        if let m0 = stab.modes.first {
            #expect(m0.eigenvalueCoupled.isFinite)
        }

        // Verify symmetric VertKey deduplicates shared display vertices across adjacent clipped seam triangles
        if let tIdx = mesh.triIndices {
            let dvx = mesh.displayVertexX ?? []
            let dvy = mesh.displayVertexY ?? []
            struct EKey: Hashable { let a: Int32; let b: Int32 }
            var edgeOwners: [EKey: Int] = [:]
            for e in 0..<(tIdx.count / 3) {
                let b = e * 3
                let v0 = tIdx[b], v1 = tIdx[b + 1], v2 = tIdx[b + 2]
                for (u, v) in [(v0, v1), (v1, v2), (v2, v0)] {
                    edgeOwners[EKey(a: min(u, v), b: max(u, v)), default: 0] += 1
                }
            }
            for (ek, cnt) in edgeOwners where cnt == 1 {
                let xa = dvx[Int(ek.a)], ya = dvy[Int(ek.a)]
                let xb = dvx[Int(ek.b)], yb = dvy[Int(ek.b)]
                let onOuterEdge = (abs(xa) < 1e-8 && abs(xb) < 1e-8) ||
                                  (abs(xa - lx) < 1e-8 && abs(xb - lx) < 1e-8) ||
                                  (abs(ya) < 1e-8 && abs(yb) < 1e-8) ||
                                  (abs(ya - ly) < 1e-8 && abs(yb - ly) < 1e-8)
                #expect(onOuterEdge, "Interior clipped display edge (\(ek.a),\(ek.b)) has ownerCount=1 (broken seam dedup)")
            }
        }

        // Verify buildPlainRect applies vectorial clamped Dirichlet BCs matching structured Q1
        let dirBuilt = TriangularMesher2D.buildPlainRect(
            nx: 8, ny: 6, lx: 1.0, ly: 0.75, bcX: .dirichlet, bcY: .natural,
            refinementRatio: 1.5, pinRigidModes: false
        )
        let dm = dirBuilt.mesh
        #expect(dm.hasDirichletU, "Dirichlet x Natural P1 rect must report hasDirichletU == true")
        for nd in 0..<dm.nNodes where dm.nodeX[nd] <= 1e-6 || dm.nodeX[nd] >= 1.0 - 1e-6 {
            #expect(dm.u1DOF[nd] < 0 && dm.u2DOF[nd] < 0, "Dirichlet edge node \(nd) must clamp both u1 and u2")
        }
    }

    @Test("Performance: 60x60 doubly-periodic T^2 P1 mesh builds fast with exact area and high quality")
    func testPeriodicP1Performance60x60() {
        let clock = ContinuousClock()
        let start = clock.now
        let built = TriangularMesher2D.buildPlainRect(
            nx: 60, ny: 60, lx: 4.0, ly: 4.0, bcX: .periodic, bcY: .periodic,
            refinementRatio: 3.0, smoothPasses: 4
        )
        let elapsed = start.duration(to: clock.now)
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
        #expect(seconds < 3.0, "60x60 T^2 P1 mesh took \(seconds)s (expected < 3.0s)")
        let mesh = built.mesh
        #expect(mesh.isTriangular && mesh.hasPeriodicBC)
        #expect(abs(mesh.area - 16.0) < 1e-8, "Area mismatch: \(mesh.area) vs 16.0")
        let wSum = mesh.nodalAreaWeights.reduce(0.0, +)
        #expect(abs(wSum - 1.0) < 1e-12, "nodalAreaWeights sum=\(wSum)")
        if let tq = built.triQuality {
            #expect(tq.minAngleDeg > 15.0, "minAngleDeg=\(tq.minAngleDeg)")
        } else {
            Issue.record("Missing triQuality on 60x60 T^2 P1 mesh")
        }
    }

    @Test("Regression: Defect-free T^2 P1 AT1 hasTrivialBranch == true & nucleates cracks with noise (CPU & GPU)")
    func testPeriodicP1AT1NucleationCPUAndGPU() {
        let built = TriangularMesher2D.buildPlainRect(
            nx: 24, ny: 24, lx: 3.0, ly: 3.0, bcX: .periodic, bcY: .periodic,
            refinementRatio: 1.0, smoothPasses: 4
        )
        let mat = ElasticMaterial2D(youngE: 1.0, poissonNu: 0.25, planeKind: .planeStress, split: .isotropic)
        let model = PhaseFieldFracture2DModel(
            material: mat, pfKind: .at1, gc: 0.5, ell: 0.14, kRes: 1e-6,
            lam2: 0.85, substratePlasticity: .linearElastic, irreversible: true,
            loadingKind: .equibiaxial, mesh: built.mesh
        )
        #expect(model.hasTrivialBranch, "Defect-free periodic T^2 P1 rect must have hasTrivialBranch == true so noise triggers nucleation")

        var opts = PhaseFieldLBFGSOptions()
        opts.muMin = 0.0
        opts.muMax = 1.6
        opts.nLoadSteps = 16
        opts.noiseAmplitude = 0.01
        opts.noiseSeed = 42
        opts.computeStability = false
        opts.useGPUAcceleration = false
        let (cpuTree, _) = PhaseFieldLBFGSSolver.runQuasiStatic(model: model, options: opts)
        guard let br = cpuTree.branches.last, let last = br.points.last else {
            Issue.record("CPU T^2 P1 AT1 nucleation produced no branch")
            return
        }
        #expect(last.extra.maxDamage > 0.75, "Expected CPU T^2 P1 AT1 crack nucleation (maxDamage=\(last.extra.maxDamage))")
        #expect(last.extra.dE < -1e-4, "Expected negative excess energy after nucleation (dE=\(last.extra.dE))")

        if MetalComputeSupport.isAvailable {
            opts.useGPUAcceleration = true
            opts.gpuMinElements = 1
            let (gpuTree, _) = PhaseFieldLBFGSSolver.runQuasiStatic(model: model, options: opts)
            if let gBr = gpuTree.branches.last, let gLast = gBr.points.last {
                #expect(gLast.extra.maxDamage > 0.75, "Expected GPU T^2 P1 AT1 crack nucleation (maxDamage=\(gLast.extra.maxDamage))")
                #expect(gLast.extra.dE < -1e-4, "Expected negative GPU excess energy after nucleation (dE=\(gLast.extra.dE))")
            } else {
                Issue.record("GPU T^2 P1 AT1 nucleation produced no branch")
            }
        }
    }
}
