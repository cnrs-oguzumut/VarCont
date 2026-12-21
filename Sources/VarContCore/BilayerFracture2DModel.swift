import Foundation
import Accelerate

/// 5-DOF Coupled 2D Bilayer Phase-Field Fracture Model:
/// - **Top layer (Brittle Film):** displacement fluctuation `w^f(X) = (w^f_1, w^f_2)` and phase-field damage `alpha(X)` (`PhaseFieldFracture2DModel`).
/// - **Bottom layer (Elastoplastic J₂ Substrate):** in-plane displacement fluctuation `w^s(X) = (w^s_1, w^s_2)` with `J2SubstrateMaterial2D` (weight `eta_h = h_s / h_f`).
/// - **Interface (Shear-Lag Coupling):** interfacial energy `Phi_int(w^f - w^s)` with stiffness `k_int = lam2^(-2)` (supporting linear elastic, reversible Huber, or J₂ slip).
///
/// Coupled free DOF vector `z` has length `nFree = film.nFreeDOFs + subMesh.nFreeU`:
/// - `0 ..< nFilm`: film `(w^f_1, w^f_2, alpha)`
/// - `nFilm ..< nFilm + nSub`: substrate `(w^s_1, w^s_2)`
public struct BilayerFracture2DModel: PhaseField2DInspectable {
    public let film: PhaseFieldFracture2DModel
    public let subMesh: QuadMesh2D
    public let filmToSubElement: [Int]
    public let subAreaRatio: Double
    public let substrate: J2SubstrateMaterial2D

    public let lam2: Double
    public let kInt: Double
    public let interfacePlasticity: SubstratePlasticityKind
    public let interfaceYieldStress: Double
    public let interfaceHardeningH: Double

    private struct CoupledAssemblyTable: Sendable {
        let pattern: SparseSymmetricPattern
        let filmToFull: [Int]
        let scatterFF: [[Int]]
        let scatterSS: [[Int]]
        let scatterFS: [[Int]]
    }

    private struct MechAssemblyTable: Sendable {
        let pattern: SparseSymmetricPattern
        let scatterFF: [[Int]]
        let scatterSS: [[Int]]
        let scatterFS: [[Int]]
    }

    private final class LazyCache<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var cached: Value? = nil

        func getOrCreate(_ build: () -> Value) -> Value {
            lock.lock()
            defer { lock.unlock() }
            if let existing = cached { return existing }
            let created = build()
            cached = created
            return created
        }
    }

    public let nFilmDOFs: Int
    public let nSubDOFs: Int

    public let isMatchedConformal: Bool
    private let hasMatchedPeriodicSubstrateTopology: Bool
    private let metricS: SparseSymmetricCSC
    private let coupledAssemblyCache = LazyCache<CoupledAssemblyTable>()
    private let mechAssemblyCache = LazyCache<MechAssemblyTable>()
    private let gradScratchPool = GradientScratchPool()
    private let gpuEvaluatorCache = MetalLazyCache<MetalBilayer5DEvaluator?>()

    // MARK: - PhaseField2DInspectable / VariationalModel Conformance

    public let spatialDimension: Int = 2
    public var nFreeDOFs: Int { nFilmDOFs + nSubDOFs }
    public var referenceElementCount: Int { film.referenceElementCount }
    public var metricMatrix: SymmetricStiffness { .sparse(metricS) }
    public let formulation: FormulationKind = .phaseField2D
    public let parameterLabel: String = "ε̄"
    public let fieldLabel: String = "α"
    public let forceLabel: String = "σ"
    public let hasTrivialBranch: Bool = false
    public var supportsGoldstoneTranslation: Bool {
        hasMatchedPeriodicSubstrateTopology && !substrate.isPlastic && !usesPlasticSubstrateHistory && film.supportsGoldstoneTranslation
    }
    public let hasPeriodicTransverseSymmetry: Bool = false
    public let periodicMultiplicityCap: Int = 1
    public let defaultGoldstonePinDOFs: [Int] = []

    public var mesh: QuadMesh2D { film.mesh }
    public var hasHeterogeneousGc: Bool { film.hasHeterogeneousGc }
    public var hasPolycrystal: Bool { film.hasPolycrystal }
    public var hasNonlinearSubstrate: Bool { kInt > 0.0 && interfacePlasticity != .linearElastic }
    public var usesPlasticSubstrateHistory: Bool { kInt > 0.0 && interfacePlasticity == .elastoplastic }
    public var hasCoupledSubstrate: Bool { true }
    public var hasPlasticContinuumSubstrate: Bool { substrate.isPlastic }

    public init(
        material: ElasticMaterial2D = ElasticMaterial2D(),
        pfKind: PhaseFieldModelKind = .at2,
        damageLawConfig: PhaseFieldDamageLawConfig = .standardQuadratic,
        gc: Double = 0.5,
        ell: Double = 0.08,
        kRes: Double = 1e-6,
        intactAlphaThreshold: Double = 0.10,
        lam2: Double = 0.85,
        interfacePlasticity: SubstratePlasticityKind = .linearElastic,
        interfaceYieldStress: Double = 0.5,
        interfaceHardeningH: Double = 0.0,
        substrate: J2SubstrateMaterial2D = J2SubstrateMaterial2D(),
        irreversible: Bool = true,
        irreversibilityMode: PhaseFieldIrreversibilityMode = .monotoneEverywhere,
        crackLockThreshold: Double = 0.95,
        loadingKind: PhaseFieldLoadingKind = .equibiaxial,
        customE0: (Double, Double, Double) = (1.0, 0.0, 0.0),
        notchKind: PhaseFieldNotchKind = .none,
        gcDisorderSigma: Double = 0.0,
        gcCorrelationLength: Double = 0.25,
        gcDisorderSeed: UInt64 = 42,
        pinholeCount: Int = 15,
        pinholeRadius: Double = 0.08,
        pinholeSeed: UInt64 = 42,
        polycrystal: PolycrystalConfig2D? = nil,
        nx: Int = 24,
        ny: Int = 16,
        lx: Double = 1.0,
        ly: Double = 0.6,
        bcX: EdgeBC2D = .periodic,
        bcY: EdgeBC2D = .periodic,
        filmBCX: EdgeBC2D? = nil,
        filmBCY: EdgeBC2D? = nil,
        meshJitter: Double = 0.0,
        meshJitterSeed: UInt64 = 42
    ) {
        let resolvedFilmBCX: EdgeBC2D = (bcX == .periodic) ? .periodic : ((filmBCX == .periodic ? nil : filmBCX) ?? bcX)
        let resolvedFilmBCY: EdgeBC2D = (bcY == .periodic) ? .periodic : ((filmBCY == .periodic ? nil : filmBCY) ?? bcY)
        let gbPoly: PolycrystalMicrostructure2D? = (polycrystal?.enabled == true && polycrystal?.snapMeshToGB == true)
            ? PolycrystalMicrostructure2D(
                config: polycrystal!.sanitized(),
                baseMaterial: material,
                lx: lx,
                ly: ly,
                bcX: bcX,
                bcY: bcY
            )
            : nil

        // Film mesh: unpinned (no rigid-mode pins, lam2 = .infinity so Winkler is never double-counted in film.kConstCoupled)
        let filmMesh = QuadMesh2D(
            nx: nx, ny: ny, lx: lx, ly: ly,
            bcX: resolvedFilmBCX, bcY: resolvedFilmBCY,
            pinRigidModes: false,
            meshJitter: meshJitter, meshJitterSeed: meshJitterSeed, polycrystalGBSnap: gbPoly
        )
        // Substrate mesh: identical nodes/elements/jitter/GB-snap with rigid-mode gauge pins to anchor common-mode translation
        let sMesh = QuadMesh2D(
            nx: nx, ny: ny, lx: lx, ly: ly,
            bcX: bcX, bcY: bcY,
            pinRigidModes: true,
            meshJitter: meshJitter, meshJitterSeed: meshJitterSeed, polycrystalGBSnap: gbPoly
        )

        let filmModel = PhaseFieldFracture2DModel(
            material: material,
            pfKind: pfKind,
            damageLawConfig: damageLawConfig,
            gc: gc,
            ell: ell,
            kRes: kRes,
            intactAlphaThreshold: intactAlphaThreshold,
            lam2: .infinity,
            substratePlasticity: .linearElastic,
            irreversible: irreversible,
            irreversibilityMode: irreversibilityMode,
            crackLockThreshold: crackLockThreshold,
            loadingKind: loadingKind,
            customE0: customE0,
            notchKind: notchKind,
            gcDisorderSigma: gcDisorderSigma,
            gcCorrelationLength: gcCorrelationLength,
            gcDisorderSeed: gcDisorderSeed,
            pinholeCount: pinholeCount,
            pinholeRadius: pinholeRadius,
            pinholeSeed: pinholeSeed,
            polycrystal: polycrystal,
            mesh: filmMesh
        )
        self.init(
            film: filmModel,
            subMesh: sMesh,
            filmToSubElement: Array(0..<filmMesh.elements.count),
            substrate: substrate,
            lam2: lam2,
            interfacePlasticity: interfacePlasticity,
            interfaceYieldStress: interfaceYieldStress,
            interfaceHardeningH: interfaceHardeningH
        )
    }

    /// General unstructured / patterned bilayer initializer supporting arbitrary film/substrate element mappings
    /// (matched carved domains, film-only node-split pre-cracks, or patterned film islands on a continuous substrate).
    public init(
        film: PhaseFieldFracture2DModel,
        subMesh: QuadMesh2D,
        filmToSubElement: [Int],
        substrate: J2SubstrateMaterial2D = J2SubstrateMaterial2D(),
        lam2: Double = 0.85,
        interfacePlasticity: SubstratePlasticityKind = .linearElastic,
        interfaceYieldStress: Double = 0.5,
        interfaceHardeningH: Double = 0.0
    ) {
        let safeLam2 = (lam2.isFinite && lam2 >= 1e-4) ? lam2 : 0.85
        let safeKInt = 1.0 / (safeLam2 * safeLam2)
        self.lam2 = safeLam2
        self.kInt = safeKInt
        self.interfacePlasticity = interfacePlasticity
        self.interfaceYieldStress = max(1e-6, interfaceYieldStress.isFinite ? interfaceYieldStress : 0.5)
        self.interfaceHardeningH = max(0.0, interfaceHardeningH.isFinite ? interfaceHardeningH : 0.0)
        self.substrate = substrate
        self.film = film
        self.subMesh = subMesh
        let nSubEl = subMesh.elements.count
        let validMap: [Int]
        if filmToSubElement.count == film.mesh.elements.count &&
            filmToSubElement.allSatisfy({ $0 >= 0 && $0 < nSubEl }) {
            validMap = filmToSubElement
        } else if nSubEl > 0 {
            validMap = (0..<film.mesh.elements.count).map { min($0, nSubEl - 1) }
        } else {
            validMap = []
        }
        self.filmToSubElement = validMap
        self.subAreaRatio = subMesh.area / max(1e-18, film.mesh.area)
        self.isMatchedConformal =
            (subMesh.elements.count == film.mesh.elements.count)
            && (validMap.count == film.mesh.elements.count)
            && validMap.enumerated().allSatisfy { $0.offset == $0.element }
        self.hasMatchedPeriodicSubstrateTopology =
            subMesh.isStructured
            && !subMesh.hasPerturbedVertices
            && !subMesh.hasCustomLifting
            && subMesh.nx == film.mesh.nx
            && subMesh.ny == film.mesh.ny
            && subMesh.bcX == film.mesh.bcX
            && subMesh.bcY == film.mesh.bcY
            && !film.mesh.hasInterfaceDeltaU0
            && subMesh.nNodes == film.mesh.nNodes
            && validMap.count == film.mesh.elements.count
            && validMap.enumerated().allSatisfy { $0.offset == $0.element }

        let nf = film.nFreeDOFs
        let ns = subMesh.nFreeU
        self.nFilmDOFs = nf
        self.nSubDOFs = ns

        // Build block-diagonal coupled metric matrix [film.metricS, 0; 0, subMesh.MuSub * subAreaRatio]
        let tot = nf + ns
        var colStarts: [Int] = []
        colStarts.reserveCapacity(tot + 1)
        var rowIndices: [Int32] = []
        var vals: [Double] = []
        if case .sparse(let fMet) = film.metricMatrix {
            colStarts.append(contentsOf: fMet.pattern.colStarts.dropLast())
            rowIndices.append(contentsOf: fMet.pattern.rowIndices)
            vals.append(contentsOf: fMet.values)
        } else {
            for j in 0..<nf {
                colStarts.append(rowIndices.count)
                rowIndices.append(Int32(j))
                vals.append(1.0)
            }
        }
        let baseOff = rowIndices.count
        let sMet = subMesh.MuSub
        let sCS = sMet.pattern.colStarts
        let sRI = sMet.pattern.rowIndices
        for j in 0..<ns {
            colStarts.append(baseOff + sCS[j])
        }
        colStarts.append(baseOff + sCS[ns])
        for r in sRI { rowIndices.append(Int32(nf) + r) }
        let ratio = self.subAreaRatio
        if abs(ratio - 1.0) < 1e-14 {
            vals.append(contentsOf: sMet.values)
        } else {
            for v in sMet.values { vals.append(v * ratio) }
        }

        var diags = [Int](repeating: 0, count: tot)
        if case .sparse(let fMet) = film.metricMatrix {
            for j in 0..<nf { diags[j] = fMet.pattern.diagOffsets[j] }
        } else {
            for j in 0..<nf { diags[j] = j }
        }
        let sDiags = sMet.pattern.diagOffsets
        for j in 0..<ns { diags[nf + j] = baseOff + sDiags[j] }

        let pat = SparseSymmetricPattern(
            n: tot, colStarts: colStarts, rowIndices: rowIndices, diagOffsets: diags
        )
        self.metricS = SparseSymmetricCSC(pattern: pat, values: vals)
    }

    @inline(__always)
    func subBaseStrainAtGP(elemIndex sEi: Int, gpIndex gIdx: Int) -> (Double, Double, Double) {
        if let lift = subMesh.elemGPLiftingStrain {
            return lift[sEi * subMesh.gpPerElement + gIdx]
        }
        return (film.e0_11, film.e0_22, film.e0_g12)
    }

    // MARK: - State & History Initialization

    public func homogeneousState(mu: Double) -> [Double] {
        var z = [Double](repeating: 0.0, count: nFreeDOFs)
        let zF = film.homogeneousState(mu: mu)
        for i in 0..<min(nFilmDOFs, zF.count) { z[i] = zF[i] }
        return z
    }

    public func makeZeroSubstratePlasticHistory() -> J2PlasticHistory2D {
        J2PlasticHistory2D.zero(nGaussPoints: subMesh.totalGaussPoints)
    }

    public func makeZeroInterfaceSlipHistory() -> SubstratePlasticHistory {
        SubstratePlasticHistory.zero(nGaussPoints: film.mesh.totalGaussPoints)
    }

    // MARK: - Symmetry Hooks

    public func canonicalizeEigenvectorSign(_ v: inout [Double]) {
        film.mesh.canonicalizeSign(&v)
    }

    public func modeNumberEstimate(_ v: [Double]) -> Int {
        guard v.count >= nFilmDOFs else { return 0 }
        return film.mesh.modeNumberEstimate(Array(v[0..<nFilmDOFs]))
    }

    public func translationModes(of wFree: [Double]) -> [[Double]] {
        guard hasMatchedPeriodicSubstrateTopology, supportsGoldstoneTranslation, wFree.count == nFreeDOFs else { return [] }
        let fMesh = film.mesh
        let nf = nFilmDOFs
        let nx = fMesh.nx, ny = fMesh.ny, nNodeY = fMesh.nNodeY
        let hasOriginPin = subMesh.pinRigidModes && fMesh.bcX != .dirichlet && fMesh.bcY != .dirichlet
        var modes: [[Double]] = []

        if fMesh.bcX == .periodic {
            var dx = [Double](repeating: 0.0, count: nFreeDOFs)
            let nd0P = (1 % nx) * nNodeY
            let nd0M = ((nx - 1) % nx) * nNodeY
            let xSpan0 = (fMesh.nodeX[nd0P] + (nx == 1 ? fMesh.lx : 0.0)) - (fMesh.nodeX[nd0M] - fMesh.lx)
            let invSpan0 = 1.0 / max(1e-12, xSpan0)
            let gaugeS1: Double
            let gaugeS2: Double
            if hasOriginPin {
                let s1P = subMesh.u1SubDOF[nd0P] >= 0 ? wFree[nf + subMesh.u1SubDOF[nd0P]] : 0.0
                let s1M = subMesh.u1SubDOF[nd0M] >= 0 ? wFree[nf + subMesh.u1SubDOF[nd0M]] : 0.0
                let s2P = subMesh.u2SubDOF[nd0P] >= 0 ? wFree[nf + subMesh.u2SubDOF[nd0P]] : 0.0
                let s2M = subMesh.u2SubDOF[nd0M] >= 0 ? wFree[nf + subMesh.u2SubDOF[nd0M]] : 0.0
                gaugeS1 = (s1P - s1M) * invSpan0
                gaugeS2 = (s2P - s2M) * invSpan0
            } else {
                gaugeS1 = 0.0
                gaugeS2 = 0.0
            }

            for ix in 0..<fMesh.nNodeX {
                let ixP = (ix + 1) % nx
                let ixM = (ix + nx - 1) % nx
                let wrapP = (ix == nx - 1) ? fMesh.lx : 0.0
                let wrapM = (ix == 0) ? fMesh.lx : 0.0
                for iy in 0..<nNodeY {
                    let nd = ix * nNodeY + iy
                    let ndP = ixP * nNodeY + iy
                    let ndM = ixM * nNodeY + iy
                    let invSpan = 1.0 / max(1e-12, (fMesh.nodeX[ndP] + wrapP) - (fMesh.nodeX[ndM] - wrapM))

                    if fMesh.u1DOF[nd] >= 0 {
                        let vp = fMesh.u1DOF[ndP] >= 0 ? wFree[fMesh.u1DOF[ndP]] : 0.0
                        let vm = fMesh.u1DOF[ndM] >= 0 ? wFree[fMesh.u1DOF[ndM]] : 0.0
                        dx[fMesh.u1DOF[nd]] = (vp - vm) * invSpan - gaugeS1
                    }
                    if fMesh.u2DOF[nd] >= 0 {
                        let vp = fMesh.u2DOF[ndP] >= 0 ? wFree[fMesh.u2DOF[ndP]] : 0.0
                        let vm = fMesh.u2DOF[ndM] >= 0 ? wFree[fMesh.u2DOF[ndM]] : 0.0
                        dx[fMesh.u2DOF[nd]] = (vp - vm) * invSpan - gaugeS2
                    }
                    let da = fMesh.alphaDOF[nd]
                    dx[da] = (wFree[fMesh.alphaDOF[ndP]] - wFree[fMesh.alphaDOF[ndM]]) * invSpan

                    if subMesh.u1SubDOF[nd] >= 0 {
                        let vp = subMesh.u1SubDOF[ndP] >= 0 ? wFree[nf + subMesh.u1SubDOF[ndP]] : 0.0
                        let vm = subMesh.u1SubDOF[ndM] >= 0 ? wFree[nf + subMesh.u1SubDOF[ndM]] : 0.0
                        dx[nf + subMesh.u1SubDOF[nd]] = (vp - vm) * invSpan - gaugeS1
                    }
                    if subMesh.u2SubDOF[nd] >= 0 {
                        let vp = subMesh.u2SubDOF[ndP] >= 0 ? wFree[nf + subMesh.u2SubDOF[ndP]] : 0.0
                        let vm = subMesh.u2SubDOF[ndM] >= 0 ? wFree[nf + subMesh.u2SubDOF[ndM]] : 0.0
                        dx[nf + subMesh.u2SubDOF[nd]] = (vp - vm) * invSpan - gaugeS2
                    }
                }
            }
            modes.append(dx)
        }

        if fMesh.bcY == .periodic {
            var dy = [Double](repeating: 0.0, count: nFreeDOFs)
            let nd0P = 1 % ny
            let nd0M = (ny - 1) % ny
            let ySpan0 = (fMesh.nodeY[nd0P] + (ny == 1 ? fMesh.ly : 0.0)) - (fMesh.nodeY[nd0M] - fMesh.ly)
            let invSpan0 = 1.0 / max(1e-12, ySpan0)
            let gaugeS1: Double
            let gaugeS2: Double
            if hasOriginPin {
                let s1P = subMesh.u1SubDOF[nd0P] >= 0 ? wFree[nf + subMesh.u1SubDOF[nd0P]] : 0.0
                let s1M = subMesh.u1SubDOF[nd0M] >= 0 ? wFree[nf + subMesh.u1SubDOF[nd0M]] : 0.0
                let s2P = subMesh.u2SubDOF[nd0P] >= 0 ? wFree[nf + subMesh.u2SubDOF[nd0P]] : 0.0
                let s2M = subMesh.u2SubDOF[nd0M] >= 0 ? wFree[nf + subMesh.u2SubDOF[nd0M]] : 0.0
                gaugeS1 = (s1P - s1M) * invSpan0
                gaugeS2 = (s2P - s2M) * invSpan0
            } else {
                gaugeS1 = 0.0
                gaugeS2 = 0.0
            }

            for ix in 0..<fMesh.nNodeX {
                for iy in 0..<nNodeY {
                    let iyP = (iy + 1) % ny
                    let iyM = (iy + ny - 1) % ny
                    let wrapP = (iy == ny - 1) ? fMesh.ly : 0.0
                    let wrapM = (iy == 0) ? fMesh.ly : 0.0
                    let nd = ix * nNodeY + iy
                    let ndP = ix * nNodeY + iyP
                    let ndM = ix * nNodeY + iyM
                    let invSpan = 1.0 / max(1e-12, (fMesh.nodeY[ndP] + wrapP) - (fMesh.nodeY[ndM] - wrapM))

                    if fMesh.u1DOF[nd] >= 0 {
                        let vp = fMesh.u1DOF[ndP] >= 0 ? wFree[fMesh.u1DOF[ndP]] : 0.0
                        let vm = fMesh.u1DOF[ndM] >= 0 ? wFree[fMesh.u1DOF[ndM]] : 0.0
                        dy[fMesh.u1DOF[nd]] = (vp - vm) * invSpan - gaugeS1
                    }
                    if fMesh.u2DOF[nd] >= 0 {
                        let vp = fMesh.u2DOF[ndP] >= 0 ? wFree[fMesh.u2DOF[ndP]] : 0.0
                        let vm = fMesh.u2DOF[ndM] >= 0 ? wFree[fMesh.u2DOF[ndM]] : 0.0
                        dy[fMesh.u2DOF[nd]] = (vp - vm) * invSpan - gaugeS2
                    }
                    let da = fMesh.alphaDOF[nd]
                    dy[da] = (wFree[fMesh.alphaDOF[ndP]] - wFree[fMesh.alphaDOF[ndM]]) * invSpan

                    if subMesh.u1SubDOF[nd] >= 0 {
                        let vp = subMesh.u1SubDOF[ndP] >= 0 ? wFree[nf + subMesh.u1SubDOF[ndP]] : 0.0
                        let vm = subMesh.u1SubDOF[ndM] >= 0 ? wFree[nf + subMesh.u1SubDOF[ndM]] : 0.0
                        dy[nf + subMesh.u1SubDOF[nd]] = (vp - vm) * invSpan - gaugeS1
                    }
                    if subMesh.u2SubDOF[nd] >= 0 {
                        let vp = subMesh.u2SubDOF[ndP] >= 0 ? wFree[nf + subMesh.u2SubDOF[ndP]] : 0.0
                        let vm = subMesh.u2SubDOF[ndM] >= 0 ? wFree[nf + subMesh.u2SubDOF[ndM]] : 0.0
                        dy[nf + subMesh.u2SubDOF[nd]] = (vp - vm) * invSpan - gaugeS2
                    }
                }
            }
            modes.append(dy)
        }
        return modes
    }
    public func reflect(_ wFree: [Double]) -> [Double]? { nil }

    // MARK: - Multi-Core Parallel Energy & Gradient Evaluation

    public struct BilayerGradientEval: Sendable {
        public let valid: Bool
        public let energy: Double
        public let force: Double
        public let filmStress: Double
        public let substrateStress: Double
        public let gradient: [Double]
        public let elasticEnergy: Double
        public let fractureEnergy: Double
        public let substrateEnergy: Double
        public let interfaceEnergy: Double
        public let geomCrackDensity: Double
        public let normW2: Double
        public let intactStress11: Double
        public let intactStress22: Double
        public let intactVonMises: Double
        public let intactStress11Std: Double
        public let intactStress22Std: Double
        public let intactVonMisesStd: Double
        public let intactAreaFraction: Double
    }

    public func evalState(wFree zFree: [Double], mu: Double, needJac: Bool = true) -> EvalState {
        evalState(wFree: zFree, mu: mu, needJac: needJac, subPlasticHistory: nil, intSlipHistory: nil)
    }

    public func evalState(
        wFree zFree: [Double],
        mu: Double,
        needJac: Bool = true,
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil
    ) -> EvalState {
        let ge = evalEnergyAndGradient(
            zFree: zFree, mu: mu, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
        )
        guard ge.valid else { return .invalid }
        var stiffness: SymmetricStiffness? = nil
        if needJac {
            guard let kFull = assembleCoupledTangent(
                zFree: zFree, mu: mu, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
            ) else {
                return .invalid
            }
            stiffness = .sparse(kFull)
        }
        return EvalState(
            valid: true,
            energy: ge.energy,
            force: ge.force,
            residual: ge.gradient,
            stiffness: stiffness,
            residualMu: nil,
            extra: stateExtra(from: ge, zFree: zFree, mu: mu)
        )
    }

    /// Reports whether Metal GPU evaluation is supported for this 5-DOF bilayer configuration and mesh size.
    public func gpuAccelerationStatus(
        minElements: Int = MetalComputeSupport.defaultMinElements
    ) -> (supported: Bool, reason: String) {
        if !MetalComputeSupport.isAvailable {
            return (false, "Metal device unavailable — auto CPU")
        }
        if film.mesh.elements.isEmpty || nFreeDOFs <= 0 {
            return (false, "Empty mesh — auto CPU")
        }
        if !isMatchedConformal {
            return (false, "Patterned / non-conformal island — auto CPU")
        }
        if film.material.split == .cubicNoTension {
            return (false, "Cubic No-Tension split — auto CPU")
        }
        if !film.damageLaw.supportsMetalGPU {
            return (false, "Custom formula — auto CPU")
        }
        if film.mesh.elements.count < minElements {
            return (false, "Mesh < \(minElements) elems — auto CPU")
        }
        return (true, "Metal GPU active · \(MetalComputeSupport.deviceName) (double-float)")
    }

    /// Evaluate exact 5-DOF bilayer energy `E(w^f, alpha, w^s; mu)`, variational conjugate force
    /// `sigma_tot = sigma_film + eta_h * sigma_sub == dE/dmu`, film stress `sigma_film`,
    /// and exact gradient `grad E` across all CPU cores with zero Jacobian assembly.
    public func evalEnergyAndGradient(
        zFree: [Double],
        mu: Double,
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil,
        computeDiagnostics: Bool = true,
        useGPU: Bool = false,
        gpuMinElements: Int = MetalComputeSupport.defaultMinElements
    ) -> BilayerGradientEval {
        let nFree = nFreeDOFs
        guard mu.isFinite, zFree.count == nFree, zFree.allSatisfy(\.isFinite) else {
            return BilayerGradientEval(
                valid: false, energy: .nan, force: .nan, filmStress: .nan, substrateStress: .nan, gradient: [],
                elasticEnergy: .nan, fractureEnergy: .nan, substrateEnergy: .nan, interfaceEnergy: .nan,
                geomCrackDensity: .nan, normW2: .nan,
                intactStress11: .nan, intactStress22: .nan,
                intactVonMises: .nan, intactStress11Std: .nan, intactStress22Std: .nan, intactVonMisesStd: .nan,
                intactAreaFraction: .nan
            )
        }

        let invCwEll = 1.0 / (film.damageLaw.cw * film.ell)
        let ellOverCw = film.ell / film.damageLaw.cw
        let nElems = film.mesh.elements.count
        let nSubElems = subMesh.elements.count
        let fusedSub = isMatchedConformal

        let fGPPerElem = film.mesh.gpPerElement
        let sGPPerElem = subMesh.gpPerElement
        if useGPU && !computeDiagnostics && fusedSub && film.mesh.elementTopology == subMesh.elementTopology && nElems >= gpuMinElements && film.material.split != .cubicNoTension && film.damageLaw.supportsMetalGPU && MetalComputeSupport.isAvailable {
            if let gpuEval = gpuEvaluatorCache.getOrCreate({ MetalBilayer5DEvaluator(model: self) }) {
                var gpuGrad = [Double](repeating: 0.0, count: nFree)
                let pHistGPU = (substrate.isPlastic && subPlasticHistory?.count == subMesh.totalGaussPoints) ? subPlasticHistory : nil
                let iHistGPU = (usesPlasticSubstrateHistory && intSlipHistory?.count == film.mesh.totalGaussPoints) ? intSlipHistory : nil
                if let gpuRes = gpuEval.evaluate(
                    zFree: zFree,
                    mu: mu,
                    subPlasticHistory: pHistGPU,
                    intSlipHistory: iHistGPU,
                    gradAccum: &gpuGrad,
                    cpuOverlap: { gAccum in
                        let zFilm = Array(zFree[0..<self.nFilmDOFs])
                        let kConstFilmGrad = self.film.kConstCoupled.matVec(zFilm)
                        gAccum.withUnsafeMutableBufferPointer { dst in
                            if let dPtr = dst.baseAddress, self.nFilmDOFs > 0 {
                                kConstFilmGrad.withUnsafeBufferPointer { src in
                                    if let sPtr = src.baseAddress {
                                        vDSP_vaddD(dPtr, 1, sPtr, 1, dPtr, 1, vDSP_Length(self.nFilmDOFs))
                                    }
                                }
                            }
                        }
                    }
                ) {
                    let totE = gpuRes.energyFilmEl + gpuRes.energyFrac + gpuRes.energySub + gpuRes.energyInt
                    let totF = gpuRes.sigmaFilm + substrate.thicknessRatio * gpuRes.sigmaSub
                    if totE.isFinite && totF.isFinite && gpuGrad.allSatisfy(\.isFinite) {
                        return BilayerGradientEval(
                            valid: true,
                            energy: totE,
                            force: totF,
                            filmStress: gpuRes.sigmaFilm,
                            substrateStress: gpuRes.sigmaSub,
                            gradient: gpuGrad,
                            elasticEnergy: gpuRes.energyFilmEl,
                            fractureEnergy: gpuRes.energyFrac,
                            substrateEnergy: gpuRes.energySub,
                            interfaceEnergy: gpuRes.energyInt,
                            geomCrackDensity: 0.0,
                            normW2: 0.0,
                            intactStress11: 0.0,
                            intactStress22: 0.0,
                            intactVonMises: 0.0,
                            intactStress11Std: 0.0,
                            intactStress22Std: 0.0,
                            intactVonMisesStd: 0.0,
                            intactAreaFraction: 0.0
                        )
                    }
                }
            }
        }

        var grad = [Double](repeating: 0.0, count: nFree)
        let zFilm = Array(zFree[0..<nFilmDOFs])
        let kConstFilmGrad = film.kConstCoupled.matVec(zFilm)
        for i in 0..<nFilmDOFs { grad[i] = kConstFilmGrad[i] }

        let useParallel = nElems >= 512
        let nChunks = useParallel ? min(max(2, ProcessInfo.processInfo.activeProcessorCount), max(2, nElems / 128)) : 1
        let nFilmGP = film.mesh.totalGaussPoints
        let nSubGP = subMesh.totalGaussPoints
        let pHist = (substrate.isPlastic && subPlasticHistory?.count == nSubGP) ? subPlasticHistory : nil
        let iHist = (usesPlasticSubstrateHistory && intSlipHistory?.count == nFilmGP) ? intSlipHistory : nil

        struct ChunkScalars: Sendable {
            var energyFilmEl: Double = 0.0
            var energyFrac: Double = 0.0
            var geomCrackDensity: Double = 0.0
            var energySub: Double = 0.0
            var energyInt: Double = 0.0
            var sigmaFilm: Double = 0.0
            var sigmaSub: Double = 0.0
            var normW2: Double = 0.0
            var intactAcc = IntactStressAccumulator()
        }

        let elems = film.mesh.elements
        let sElems = subMesh.elements
        let fToS = self.filmToSubElement
        let gcArr = film.gcElem
        let fu1DOF = film.mesh.u1DOF
        let fu2DOF = film.mesh.u2DOF
        let faDOF = film.mesh.alphaDOF
        let su1SubDOF = subMesh.u1SubDOF
        let su2SubDOF = subMesh.u2SubDOF
        let filmMat = film.material
        let usePoly = film.hasPolycrystalElasticContrast
        let grainMats = usePoly ? film.grainMaterials : [filmMat]
        let elemGrains = film.elemGrain
        let subMat = substrate
        let areaRatio = self.subAreaRatio
        let etaEff = substrate.thicknessRatio * areaRatio
        let dLaw = film.damageLaw
        let kR = film.kRes
        let alphaTh = film.intactAlphaThreshold
        let kI = kInt
        let intLaw = interfacePlasticity
        let intTauY = interfaceYieldStress
        let intHardH = interfaceHardeningH
        let e011 = film.e0_11, e022 = film.e0_22, e0g12 = film.e0_g12
        let fLift = film.mesh.elemGPLiftingStrain
        let duGPs = film.mesh.elemGPInterfaceDeltaU0
        let sLift = subMesh.elemGPLiftingStrain
        let nF = nFilmDOFs
        let nS = nSubDOFs

        // Loop 1: Film elasticity + phase-field damage + interfacial shear-lag coupling
        // (and when isMatchedConformal == true, fused continuum J2 substrate evaluation in the same pass)
        let evalFilmIntChunk: @Sendable (Int, Int, UnsafeMutablePointer<Double>) -> ChunkScalars = { startIdx, endIdx, gLoc in
            var eElF = 0.0, eFr = 0.0, gCrk = 0.0, eInt = 0.0, eSub = 0.0
            var sFilm = 0.0, sSub = 0.0, nW2 = 0.0
            var intactAcc = IntactStressAccumulator()

            for ei in startIdx..<endIdx {
                let elem = elems[ei]
                let sElem = sElems[fusedSub ? ei : fToS[ei]]
                let gcE = gcArr[ei]
                let gId = usePoly ? elemGrains[ei] : 0
                let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
                let sn0 = sElem.nodes.0, sn1 = sElem.nodes.1, sn2 = sElem.nodes.2, sn3 = sElem.nodes.3

                let wf1_0 = fu1DOF[n0] >= 0 ? zFree[fu1DOF[n0]] : 0.0
                let wf1_1 = fu1DOF[n1] >= 0 ? zFree[fu1DOF[n1]] : 0.0
                let wf1_2 = fu1DOF[n2] >= 0 ? zFree[fu1DOF[n2]] : 0.0
                let wf1_3 = (n3 >= 0 && fu1DOF[n3] >= 0) ? zFree[fu1DOF[n3]] : 0.0
                let wf2_0 = fu2DOF[n0] >= 0 ? zFree[fu2DOF[n0]] : 0.0
                let wf2_1 = fu2DOF[n1] >= 0 ? zFree[fu2DOF[n1]] : 0.0
                let wf2_2 = fu2DOF[n2] >= 0 ? zFree[fu2DOF[n2]] : 0.0
                let wf2_3 = (n3 >= 0 && fu2DOF[n3] >= 0) ? zFree[fu2DOF[n3]] : 0.0

                let sd1_0 = su1SubDOF[sn0] >= 0 ? (nF + su1SubDOF[sn0]) : -1
                let sd1_1 = su1SubDOF[sn1] >= 0 ? (nF + su1SubDOF[sn1]) : -1
                let sd1_2 = su1SubDOF[sn2] >= 0 ? (nF + su1SubDOF[sn2]) : -1
                let sd1_3 = (sn3 >= 0 && su1SubDOF[sn3] >= 0) ? (nF + su1SubDOF[sn3]) : -1
                let sd2_0 = su2SubDOF[sn0] >= 0 ? (nF + su2SubDOF[sn0]) : -1
                let sd2_1 = su2SubDOF[sn1] >= 0 ? (nF + su2SubDOF[sn1]) : -1
                let sd2_2 = su2SubDOF[sn2] >= 0 ? (nF + su2SubDOF[sn2]) : -1
                let sd2_3 = (sn3 >= 0 && su2SubDOF[sn3] >= 0) ? (nF + su2SubDOF[sn3]) : -1

                let ws1_0 = sd1_0 >= 0 ? zFree[sd1_0] : 0.0
                let ws1_1 = sd1_1 >= 0 ? zFree[sd1_1] : 0.0
                let ws1_2 = sd1_2 >= 0 ? zFree[sd1_2] : 0.0
                let ws1_3 = sd1_3 >= 0 ? zFree[sd1_3] : 0.0
                let ws2_0 = sd2_0 >= 0 ? zFree[sd2_0] : 0.0
                let ws2_1 = sd2_1 >= 0 ? zFree[sd2_1] : 0.0
                let ws2_2 = sd2_2 >= 0 ? zFree[sd2_2] : 0.0
                let ws2_3 = sd2_3 >= 0 ? zFree[sd2_3] : 0.0

                let a0 = zFree[faDOF[n0]], a1 = zFree[faDOF[n1]], a2 = zFree[faDOF[n2]], a3 = n3 >= 0 ? zFree[faDOF[n3]] : 0.0
                let mFilm = elem.activeCoupledDOFs.count
                let gpBase = ei * fGPPerElem

                for gIdx in 0..<elem.gaussPoints.count {
                    let gp = elem.gaussPoints[gIdx]
                    let sGP = sElem.gaussPoints[gIdx]
                    let wt = gp.weight
                    let flatGP = gpBase + gIdx
                    let baseF = (fLift != nil) ? fLift![flatGP] : (e011, e022, e0g12)

                    let wf1Val = gp.n.0 * wf1_0 + gp.n.1 * wf1_1 + gp.n.2 * wf1_2 + gp.n.3 * wf1_3
                    let wf2Val = gp.n.0 * wf2_0 + gp.n.1 * wf2_1 + gp.n.2 * wf2_2 + gp.n.3 * wf2_3
                    let wf1x = gp.dNdx.0 * wf1_0 + gp.dNdx.1 * wf1_1 + gp.dNdx.2 * wf1_2 + gp.dNdx.3 * wf1_3
                    let wf1y = gp.dNdy.0 * wf1_0 + gp.dNdy.1 * wf1_1 + gp.dNdy.2 * wf1_2 + gp.dNdy.3 * wf1_3
                    let wf2x = gp.dNdx.0 * wf2_0 + gp.dNdx.1 * wf2_1 + gp.dNdx.2 * wf2_2 + gp.dNdx.3 * wf2_3
                    let wf2y = gp.dNdy.0 * wf2_0 + gp.dNdy.1 * wf2_1 + gp.dNdy.2 * wf2_2 + gp.dNdy.3 * wf2_3

                    let aVal = gp.n.0 * a0 + gp.n.1 * a1 + gp.n.2 * a2 + gp.n.3 * a3
                    let ax = gp.dNdx.0 * a0 + gp.dNdx.1 * a1 + gp.dNdx.2 * a2 + gp.dNdx.3 * a3
                    let ay = gp.dNdy.0 * a0 + gp.dNdy.1 * a1 + gp.dNdy.2 * a2 + gp.dNdy.3 * a3

                    let e11F = mu * baseF.0 + wf1x
                    let e22F = mu * baseF.1 + wf2y
                    let g12F = mu * baseF.2 + wf1y + wf2x
                    let matE = grainMats[gId]
                    let evF = matE.evaluate(e11: e11F, e22: e22F, g12: g12F)
                    let gJ = dLaw.evalG(aVal)
                    let wJ = dLaw.evalW(aVal)
                    let gDeg = gJ.v + kR
                    let dgDeg = gJ.d1

                    let sf11 = gDeg * evF.sigPlus.0 + evF.sigMinus.0
                    let sf22 = gDeg * evF.sigPlus.1 + evF.sigMinus.1
                    let sf12 = gDeg * evF.sigPlus.2 + evF.sigMinus.2

                    eElF += wt * (gDeg * evF.psiPlus + evF.psiMinus)
                    let geomDens = invCwEll * wJ.v + ellOverCw * (ax * ax + ay * ay)
                    eFr += wt * (gcE * geomDens)
                    sFilm += wt * (sf11 * baseF.0 + sf22 * baseF.1 + sf12 * baseF.2)
                    if computeDiagnostics {
                        gCrk += wt * geomDens
                        nW2 += wt * (wf1Val * wf1Val + wf2Val * wf2Val)
                        if aVal < alphaTh {
                            let vmF = matE.vonMisesStress(
                                e11: e11F, e22: e22F, g12: g12F,
                                gDeg: gDeg, ev: evF, s11: sf11, s22: sf22, s12: sf12
                            )
                            intactAcc.add(weight: wt, s11: sf11, s22: sf22, vm: vmF)
                        }
                    }

                    let ws1Val = sGP.n.0 * ws1_0 + sGP.n.1 * ws1_1 + sGP.n.2 * ws1_2 + sGP.n.3 * ws1_3
                    let ws2Val = sGP.n.0 * ws2_0 + sGP.n.1 * ws2_1 + sGP.n.2 * ws2_2 + sGP.n.3 * ws2_3
                    let du0 = (duGPs != nil) ? duGPs![flatGP] : (0.0, 0.0)
                    let dw1 = wf1Val - ws1Val + mu * du0.0
                    let dw2 = wf2Val - ws2Val + mu * du0.1
                    let intT1: Double
                    let intT2: Double
                    if intLaw == .linearElastic {
                        eInt += wt * (0.5 * kI * (dw1 * dw1 + dw2 * dw2))
                        intT1 = kI * dw1
                        intT2 = kI * dw2
                    } else {
                        let iRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                            w1: dw1, w2: dw2,
                            wp1: iHist?.wp1[flatGP] ?? 0.0,
                            wp2: iHist?.wp2[flatGP] ?? 0.0,
                            pOld: iHist?.p[flatGP] ?? 0.0,
                            kFound: kI, tauY: intTauY, hardH: intHardH
                        )
                        eInt += wt * iRes.energy
                        intT1 = iRes.t1
                        intT2 = iRes.t2
                    }
                    if duGPs != nil {
                        sFilm += wt * (intT1 * du0.0 + intT2 * du0.1)
                    }

                    let dPsiDa = dgDeg * evF.psiPlus + gcE * invCwEll * wJ.d1
                    for a in 0..<mFilm {
                        let dofA = elem.activeCoupledDOFs[a]
                        let slot = elem.activeCoupledSlots[a]
                        let comp = slot / 4
                        let corner = slot % 4
                        let dnx: Double, dny: Double, nv: Double
                        switch corner {
                        case 0: dnx = gp.dNdx.0; dny = gp.dNdy.0; nv = gp.n.0
                        case 1: dnx = gp.dNdx.1; dny = gp.dNdy.1; nv = gp.n.1
                        case 2: dnx = gp.dNdx.2; dny = gp.dNdy.2; nv = gp.n.2
                        default: dnx = gp.dNdx.3; dny = gp.dNdy.3; nv = gp.n.3
                        }
                        if comp == 0 {
                            gLoc[dofA] += wt * (sf11 * dnx + sf12 * dny + intT1 * nv)
                        } else if comp == 1 {
                            gLoc[dofA] += wt * (sf22 * dny + sf12 * dnx + intT2 * nv)
                        } else {
                            gLoc[dofA] += wt * (dPsiDa * nv)
                        }
                    }

                    if fusedSub {
                        let sWT = sGP.weight
                        let baseS = (sLift != nil) ? sLift![flatGP] : (e011, e022, e0g12)
                        let ws1x = sGP.dNdx.0 * ws1_0 + sGP.dNdx.1 * ws1_1 + sGP.dNdx.2 * ws1_2 + sGP.dNdx.3 * ws1_3
                        let ws1y = sGP.dNdy.0 * ws1_0 + sGP.dNdy.1 * ws1_1 + sGP.dNdy.2 * ws1_2 + sGP.dNdy.3 * ws1_3
                        let ws2x = sGP.dNdx.0 * ws2_0 + sGP.dNdx.1 * ws2_1 + sGP.dNdx.2 * ws2_2 + sGP.dNdx.3 * ws2_3
                        let ws2y = sGP.dNdy.0 * ws2_0 + sGP.dNdy.1 * ws2_1 + sGP.dNdy.2 * ws2_2 + sGP.dNdy.3 * ws2_3
                        let evS = subMat.evaluate(
                            e11: mu * baseS.0 + ws1x,
                            e22: mu * baseS.1 + ws2y,
                            g12: mu * baseS.2 + ws1y + ws2x,
                            ep11Old: pHist?.ep11[flatGP] ?? 0.0,
                            ep22Old: pHist?.ep22[flatGP] ?? 0.0,
                            gp12Old: pHist?.gp12[flatGP] ?? 0.0,
                            pOld: pHist?.p[flatGP] ?? 0.0
                        )
                        eSub += sWT * etaEff * evS.energy
                        sSub += sWT * areaRatio * (evS.sig11 * baseS.0 + evS.sig22 * baseS.1 + evS.sig12 * baseS.2)
                        let ss11 = etaEff * evS.sig11, ss22 = etaEff * evS.sig22, ss12 = etaEff * evS.sig12
                        if sd1_0 >= 0 { gLoc[sd1_0] += sWT * (ss11 * sGP.dNdx.0 + ss12 * sGP.dNdy.0) - wt * intT1 * sGP.n.0 }
                        if sd1_1 >= 0 { gLoc[sd1_1] += sWT * (ss11 * sGP.dNdx.1 + ss12 * sGP.dNdy.1) - wt * intT1 * sGP.n.1 }
                        if sd1_2 >= 0 { gLoc[sd1_2] += sWT * (ss11 * sGP.dNdx.2 + ss12 * sGP.dNdy.2) - wt * intT1 * sGP.n.2 }
                        if sd1_3 >= 0 { gLoc[sd1_3] += sWT * (ss11 * sGP.dNdx.3 + ss12 * sGP.dNdy.3) - wt * intT1 * sGP.n.3 }
                        if sd2_0 >= 0 { gLoc[sd2_0] += sWT * (ss22 * sGP.dNdy.0 + ss12 * sGP.dNdx.0) - wt * intT2 * sGP.n.0 }
                        if sd2_1 >= 0 { gLoc[sd2_1] += sWT * (ss22 * sGP.dNdy.1 + ss12 * sGP.dNdx.1) - wt * intT2 * sGP.n.1 }
                        if sd2_2 >= 0 { gLoc[sd2_2] += sWT * (ss22 * sGP.dNdy.2 + ss12 * sGP.dNdx.2) - wt * intT2 * sGP.n.2 }
                        if sd2_3 >= 0 { gLoc[sd2_3] += sWT * (ss22 * sGP.dNdy.3 + ss12 * sGP.dNdx.3) - wt * intT2 * sGP.n.3 }
                    } else {
                        if sd1_0 >= 0 { gLoc[sd1_0] -= wt * intT1 * sGP.n.0 }
                        if sd1_1 >= 0 { gLoc[sd1_1] -= wt * intT1 * sGP.n.1 }
                        if sd1_2 >= 0 { gLoc[sd1_2] -= wt * intT1 * sGP.n.2 }
                        if sd1_3 >= 0 { gLoc[sd1_3] -= wt * intT1 * sGP.n.3 }
                        if sd2_0 >= 0 { gLoc[sd2_0] -= wt * intT2 * sGP.n.0 }
                        if sd2_1 >= 0 { gLoc[sd2_1] -= wt * intT2 * sGP.n.1 }
                        if sd2_2 >= 0 { gLoc[sd2_2] -= wt * intT2 * sGP.n.2 }
                        if sd2_3 >= 0 { gLoc[sd2_3] -= wt * intT2 * sGP.n.3 }
                    }
                }
            }
            return ChunkScalars(
                energyFilmEl: eElF,
                energyFrac: eFr,
                geomCrackDensity: gCrk,
                energySub: eSub,
                energyInt: eInt,
                sigmaFilm: sFilm,
                sigmaSub: sSub,
                normW2: nW2,
                intactAcc: intactAcc
            )
        }

        // Loop 2 (unmatched / patterned islands only): Continuum J2 substrate written into subGrad[0..<nS]
        let evalSubChunk: @Sendable (Int, Int, UnsafeMutablePointer<Double>) -> (energySub: Double, sigmaSub: Double) = { startIdx, endIdx, subLoc in
            var eSub = 0.0
            var sSub = 0.0
            for sEi in startIdx..<endIdx {
                let sElem = sElems[sEi]
                let sn0 = sElem.nodes.0, sn1 = sElem.nodes.1, sn2 = sElem.nodes.2, sn3 = sElem.nodes.3
                let sd1_0 = su1SubDOF[sn0], sd1_1 = su1SubDOF[sn1], sd1_2 = su1SubDOF[sn2], sd1_3 = sn3 >= 0 ? su1SubDOF[sn3] : -1
                let sd2_0 = su2SubDOF[sn0], sd2_1 = su2SubDOF[sn1], sd2_2 = su2SubDOF[sn2], sd2_3 = sn3 >= 0 ? su2SubDOF[sn3] : -1

                let ws1_0 = sd1_0 >= 0 ? zFree[nF + sd1_0] : 0.0
                let ws1_1 = sd1_1 >= 0 ? zFree[nF + sd1_1] : 0.0
                let ws1_2 = sd1_2 >= 0 ? zFree[nF + sd1_2] : 0.0
                let ws1_3 = sd1_3 >= 0 ? zFree[nF + sd1_3] : 0.0
                let ws2_0 = sd2_0 >= 0 ? zFree[nF + sd2_0] : 0.0
                let ws2_1 = sd2_1 >= 0 ? zFree[nF + sd2_1] : 0.0
                let ws2_2 = sd2_2 >= 0 ? zFree[nF + sd2_2] : 0.0
                let ws2_3 = sd2_3 >= 0 ? zFree[nF + sd2_3] : 0.0

                let gpBase = sEi * sGPPerElem
                for gIdx in 0..<sElem.gaussPoints.count {
                    let sGP = sElem.gaussPoints[gIdx]
                    let sWT = sGP.weight
                    let flatGP = gpBase + gIdx
                    let baseS = (sLift != nil) ? sLift![flatGP] : (e011, e022, e0g12)

                    let ws1x = sGP.dNdx.0 * ws1_0 + sGP.dNdx.1 * ws1_1 + sGP.dNdx.2 * ws1_2 + sGP.dNdx.3 * ws1_3
                    let ws1y = sGP.dNdy.0 * ws1_0 + sGP.dNdy.1 * ws1_1 + sGP.dNdy.2 * ws1_2 + sGP.dNdy.3 * ws1_3
                    let ws2x = sGP.dNdx.0 * ws2_0 + sGP.dNdx.1 * ws2_1 + sGP.dNdx.2 * ws2_2 + sGP.dNdx.3 * ws2_3
                    let ws2y = sGP.dNdy.0 * ws2_0 + sGP.dNdy.1 * ws2_1 + sGP.dNdy.2 * ws2_2 + sGP.dNdy.3 * ws2_3

                    let evS = subMat.evaluate(
                        e11: mu * baseS.0 + ws1x,
                        e22: mu * baseS.1 + ws2y,
                        g12: mu * baseS.2 + ws1y + ws2x,
                        ep11Old: pHist?.ep11[flatGP] ?? 0.0,
                        ep22Old: pHist?.ep22[flatGP] ?? 0.0,
                        gp12Old: pHist?.gp12[flatGP] ?? 0.0,
                        pOld: pHist?.p[flatGP] ?? 0.0
                    )
                    eSub += sWT * etaEff * evS.energy
                    sSub += sWT * areaRatio * (evS.sig11 * baseS.0 + evS.sig22 * baseS.1 + evS.sig12 * baseS.2)

                    let ss11 = etaEff * evS.sig11
                    let ss22 = etaEff * evS.sig22
                    let ss12 = etaEff * evS.sig12
                    if sd1_0 >= 0 { subLoc[sd1_0] += sWT * (ss11 * sGP.dNdx.0 + ss12 * sGP.dNdy.0) }
                    if sd1_1 >= 0 { subLoc[sd1_1] += sWT * (ss11 * sGP.dNdx.1 + ss12 * sGP.dNdy.1) }
                    if sd1_2 >= 0 { subLoc[sd1_2] += sWT * (ss11 * sGP.dNdx.2 + ss12 * sGP.dNdy.2) }
                    if sd1_3 >= 0 { subLoc[sd1_3] += sWT * (ss11 * sGP.dNdx.3 + ss12 * sGP.dNdy.3) }
                    if sd2_0 >= 0 { subLoc[sd2_0] += sWT * (ss22 * sGP.dNdy.0 + ss12 * sGP.dNdx.0) }
                    if sd2_1 >= 0 { subLoc[sd2_1] += sWT * (ss22 * sGP.dNdy.1 + ss12 * sGP.dNdx.1) }
                    if sd2_2 >= 0 { subLoc[sd2_2] += sWT * (ss22 * sGP.dNdy.2 + ss12 * sGP.dNdx.2) }
                    if sd2_3 >= 0 { subLoc[sd2_3] += sWT * (ss22 * sGP.dNdy.3 + ss12 * sGP.dNdx.3) }
                }
            }
            return (eSub, sSub)
        }

        var energyFilmEl = 0.0, energyFrac = 0.0, geomCrackDensity = 0.0
        var energySub = 0.0, energyInt = 0.0, sigmaFilm = 0.0, sigmaSub = 0.0, normW2 = 0.0
        var intactAcc = IntactStressAccumulator()

        if nChunks == 1 {
            if nElems > 0 {
                let r = grad.withUnsafeMutableBufferPointer { gradBuf -> ChunkScalars in
                    guard let base = gradBuf.baseAddress else { return ChunkScalars() }
                    return evalFilmIntChunk(0, nElems, base)
                }
                energyFilmEl = r.energyFilmEl
                energyFrac = r.energyFrac
                geomCrackDensity = r.geomCrackDensity
                energySub = r.energySub
                energyInt = r.energyInt
                sigmaFilm = r.sigmaFilm
                sigmaSub = r.sigmaSub
                normW2 = r.normW2
                intactAcc = r.intactAcc
            }
        } else {
            gradScratchPool.withScratch(count: nChunks * nFree) { scratchPtr in
                let chunkSize = (nElems + nChunks - 1) / nChunks
                let buf = UnsafeMutablePointer<ChunkScalars>.allocate(capacity: nChunks)
                buf.initialize(repeating: ChunkScalars(), count: nChunks)
                defer {
                    buf.deinitialize(count: nChunks)
                    buf.deallocate()
                }
                nonisolated(unsafe) let base = buf
                nonisolated(unsafe) let sPtr = scratchPtr
                DispatchQueue.concurrentPerform(iterations: nChunks) { c in
                    let s = c * chunkSize
                    let e = min(nElems, s + chunkSize)
                    let gOut = sPtr + c * nFree
                    vDSP_vclrD(gOut, 1, vDSP_Length(nFree))
                    if s < e {
                        (base + c).pointee = evalFilmIntChunk(s, e, gOut)
                    }
                }
                parallelReduceChunks(scratch: scratchPtr, nChunks: nChunks, stride: nFree, into: &grad, offset: 0)
                for c in 0..<nChunks {
                    let r = (buf + c).pointee
                    energyFilmEl += r.energyFilmEl
                    energyFrac += r.energyFrac
                    geomCrackDensity += r.geomCrackDensity
                    energySub += r.energySub
                    energyInt += r.energyInt
                    sigmaFilm += r.sigmaFilm
                    sigmaSub += r.sigmaSub
                    normW2 += r.normW2
                    intactAcc.merge(r.intactAcc)
                }
            }
        }

        if !fusedSub {
            let nSubChunks = (nSubElems >= 512) ? min(max(2, ProcessInfo.processInfo.activeProcessorCount), max(2, nSubElems / 128)) : 1
            if nSubChunks == 1 {
                if nSubElems > 0, nS > 0 {
                    let rs = grad.withUnsafeMutableBufferPointer { gradBuf -> (energySub: Double, sigmaSub: Double) in
                        guard let base = gradBuf.baseAddress else { return (0.0, 0.0) }
                        return evalSubChunk(0, nSubElems, base + nF)
                    }
                    energySub = rs.energySub
                    sigmaSub = rs.sigmaSub
                } else if nSubElems > 0 {
                    var dummy = 0.0
                    let rs = withUnsafeMutablePointer(to: &dummy) { dummyPtr in
                        evalSubChunk(0, nSubElems, dummyPtr)
                    }
                    energySub = rs.energySub
                    sigmaSub = rs.sigmaSub
                }
            } else {
                gradScratchPool.withScratch(count: nSubChunks * nS) { scratchS in
                    let chunkSize = (nSubElems + nSubChunks - 1) / nSubChunks
                    let bufS = UnsafeMutablePointer<(energySub: Double, sigmaSub: Double)>.allocate(capacity: nSubChunks)
                    bufS.initialize(repeating: (0.0, 0.0), count: nSubChunks)
                    defer {
                        bufS.deinitialize(count: nSubChunks)
                        bufS.deallocate()
                    }
                    nonisolated(unsafe) let baseS = bufS
                    nonisolated(unsafe) let sPtrS = scratchS
                    DispatchQueue.concurrentPerform(iterations: nSubChunks) { c in
                        let s = c * chunkSize
                        let e = min(nSubElems, s + chunkSize)
                        let subOut = sPtrS + c * nS
                        if nS > 0 { vDSP_vclrD(subOut, 1, vDSP_Length(nS)) }
                        if s < e {
                            (baseS + c).pointee = evalSubChunk(s, e, subOut)
                        }
                    }
                    parallelReduceChunks(scratch: scratchS, nChunks: nSubChunks, stride: nS, into: &grad, offset: nF)
                    for c in 0..<nSubChunks {
                        let rs = (bufS + c).pointee
                        energySub += rs.energySub
                        sigmaSub += rs.sigmaSub
                    }
                }
            }
        }

        let totalEnergy = energyFilmEl + energyFrac + energySub + energyInt
        let totalForce = sigmaFilm + substrate.thicknessRatio * sigmaSub
        let intactStats = intactAcc.finalize()
        guard totalEnergy.isFinite, totalForce.isFinite, grad.allSatisfy(\.isFinite) else {
            return BilayerGradientEval(
                valid: false, energy: .nan, force: .nan, filmStress: .nan, substrateStress: .nan, gradient: [],
                elasticEnergy: .nan, fractureEnergy: .nan, substrateEnergy: .nan, interfaceEnergy: .nan,
                geomCrackDensity: .nan, normW2: .nan,
                intactStress11: .nan, intactStress22: .nan,
                intactVonMises: .nan, intactStress11Std: .nan, intactStress22Std: .nan, intactVonMisesStd: .nan,
                intactAreaFraction: .nan
            )
        }
        return BilayerGradientEval(
            valid: true,
            energy: totalEnergy,
            force: totalForce,
            filmStress: sigmaFilm,
            substrateStress: sigmaSub,
            gradient: grad,
            elasticEnergy: energyFilmEl,
            fractureEnergy: energyFrac,
            substrateEnergy: energySub,
            interfaceEnergy: energyInt,
            geomCrackDensity: geomCrackDensity,
            normW2: normW2,
            intactStress11: intactStats.mean11,
            intactStress22: intactStats.mean22,
            intactVonMises: intactStats.meanVM,
            intactStress11Std: intactStats.std11,
            intactStress22Std: intactStats.std22,
            intactVonMisesStd: intactStats.stdVM,
            intactAreaFraction: intactStats.areaFraction
        )
    }

    // MARK: - Strictly SPD 3-Block Preconditioner diag(K_ff, K_ss, H_aa)

    /// Assemble strictly SPD 3-block Hessian preconditioner `(kFilmU, kSubU, hAlpha)` on
    /// `(film.mesh.patternU, subMesh.patternU, film.mesh.patternAlpha)`.
    /// Always includes `+ dInt * N_a N_b` (floored via `preconditionerFloor: true`) on BOTH `kFilmU` and `kSubU`
    /// and floors hardening on `kSubU` so all 3 blocks are strictly SPD even at `H = 0` and on periodic domains!
    public func assembleBlock3SPDPreconditioner(
        zFree: [Double],
        mu: Double,
        undamaged: Bool,
        alphaDiagExtra: [Double]? = nil,
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil
    ) -> (kFilmU: SparseSymmetricCSC, kSubU: SparseSymmetricCSC, hAlpha: SparseSymmetricCSC) {
        let fMesh = film.mesh
        let nUf = fMesh.nFreeU
        let nUs = subMesh.nFreeU

        var zFilm = [Double](repeating: 0.0, count: nFilmDOFs)
        if zFree.count >= nFilmDOFs {
            for i in 0..<nFilmDOFs { zFilm[i] = zFree[i] }
        }
        let hAlpha = film.assembleDamagePreconditionerOnly(
            zFree: zFilm, mu: mu, undamaged: undamaged, alphaDiagExtra: alphaDiagExtra
        )

        var kFilmVals = [Double](repeating: 0.0, count: fMesh.patternU.nnz)
        var kSubVals = [Double](repeating: 0.0, count: subMesh.patternU.nnz)

        let nElems = fMesh.elements.count
        let nSubElems = subMesh.elements.count
        let nFilmGP = film.mesh.totalGaussPoints
        let nSubGP = subMesh.totalGaussPoints
        let pHist = (!undamaged && substrate.isPlastic && subPlasticHistory?.count == nSubGP) ? subPlasticHistory : nil
        let iHist = (!undamaged && usesPlasticSubstrateHistory && intSlipHistory?.count == nFilmGP) ? intSlipHistory : nil
        let etaEff = substrate.thicknessRatio * subAreaRatio
        let muUse = undamaged ? max(1e-3, abs(mu)) : mu
        let duGPs = fMesh.elemGPInterfaceDeltaU0

        var fB11 = [Double](repeating: 0.0, count: 8)
        var fB22 = [Double](repeating: 0.0, count: 8)
        var fBg12 = [Double](repeating: 0.0, count: 8)
        var fShN = [Double](repeating: 0.0, count: 8)

        var sB11 = [Double](repeating: 0.0, count: 8)
        var sB22 = [Double](repeating: 0.0, count: 8)
        var sBg12 = [Double](repeating: 0.0, count: 8)
        var sShN = [Double](repeating: 0.0, count: 8)

        let fGPPerElem = fMesh.gpPerElement
        let sGPPerElem = subMesh.gpPerElement
        let hasZ = (zFree.count == nFreeDOFs && !undamaged)

        // 1. Film + Interface contribution to kFilmU and kSubU
        for ei in 0..<nElems {
            let fElem = fMesh.elements[ei]
            let sElem = subMesh.elements[filmToSubElement[ei]]
            let n0 = fElem.nodes.0, n1 = fElem.nodes.1, n2 = fElem.nodes.2, n3 = fElem.nodes.3
            let sn0 = sElem.nodes.0, sn1 = sElem.nodes.1, sn2 = sElem.nodes.2, sn3 = sElem.nodes.3

            let wf1 = hasZ ? (
                fMesh.u1DOF[n0] >= 0 ? zFree[fMesh.u1DOF[n0]] : 0.0,
                fMesh.u1DOF[n1] >= 0 ? zFree[fMesh.u1DOF[n1]] : 0.0,
                fMesh.u1DOF[n2] >= 0 ? zFree[fMesh.u1DOF[n2]] : 0.0,
                (n3 >= 0 && fMesh.u1DOF[n3] >= 0) ? zFree[fMesh.u1DOF[n3]] : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)
            let wf2 = hasZ ? (
                fMesh.u2DOF[n0] >= 0 ? zFree[fMesh.u2DOF[n0]] : 0.0,
                fMesh.u2DOF[n1] >= 0 ? zFree[fMesh.u2DOF[n1]] : 0.0,
                fMesh.u2DOF[n2] >= 0 ? zFree[fMesh.u2DOF[n2]] : 0.0,
                (n3 >= 0 && fMesh.u2DOF[n3] >= 0) ? zFree[fMesh.u2DOF[n3]] : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)

            let ws1 = hasZ ? (
                subMesh.u1SubDOF[sn0] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[sn0]] : 0.0,
                subMesh.u1SubDOF[sn1] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[sn1]] : 0.0,
                subMesh.u1SubDOF[sn2] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[sn2]] : 0.0,
                (sn3 >= 0 && subMesh.u1SubDOF[sn3] >= 0) ? zFree[nFilmDOFs + subMesh.u1SubDOF[sn3]] : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)
            let ws2 = hasZ ? (
                subMesh.u2SubDOF[sn0] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[sn0]] : 0.0,
                subMesh.u2SubDOF[sn1] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[sn1]] : 0.0,
                subMesh.u2SubDOF[sn2] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[sn2]] : 0.0,
                (sn3 >= 0 && subMesh.u2SubDOF[sn3] >= 0) ? zFree[nFilmDOFs + subMesh.u2SubDOF[sn3]] : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)

            let aN = hasZ ? (
                min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[n0]])),
                min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[n1]])),
                min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[n2]])),
                n3 >= 0 ? min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[n3]])) : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)

            let mF = fElem.activeUDOFs.count
            let mS = sElem.activeUDOFs.count
            let gpBase = ei * fGPPerElem

            for gIdx in 0..<fElem.gaussPoints.count {
                let gp = fElem.gaussPoints[gIdx]
                let sGP = sElem.gaussPoints[gIdx]
                let wt = gp.weight
                let flatGP = gpBase + gIdx
                let baseF = film.baseStrainAtGP(elemIndex: ei, gpIndex: gIdx)

                let cEffF: Voigt3x3
                let matE = film.elementMaterial(ei)
                if undamaged {
                    let evF = matE.evaluate(e11: muUse * baseF.0, e22: muUse * baseF.1, g12: muUse * baseF.2)
                    cEffF = evF.cPlus.combined(scaleA: 1.0 + film.kRes, with: evF.cMinus, scaleB: 1.0)
                } else {
                    let wf1x = gp.dNdx.0 * wf1.0 + gp.dNdx.1 * wf1.1 + gp.dNdx.2 * wf1.2 + gp.dNdx.3 * wf1.3
                    let wf1y = gp.dNdy.0 * wf1.0 + gp.dNdy.1 * wf1.1 + gp.dNdy.2 * wf1.2 + gp.dNdy.3 * wf1.3
                    let wf2x = gp.dNdx.0 * wf2.0 + gp.dNdx.1 * wf2.1 + gp.dNdx.2 * wf2.2 + gp.dNdx.3 * wf2.3
                    let wf2y = gp.dNdy.0 * wf2.0 + gp.dNdy.1 * wf2.1 + gp.dNdy.2 * wf2.2 + gp.dNdy.3 * wf2.3
                    let aVal = gp.n.0 * aN.0 + gp.n.1 * aN.1 + gp.n.2 * aN.2 + gp.n.3 * aN.3
                    let evF = matE.evaluate(e11: mu * baseF.0 + wf1x, e22: mu * baseF.1 + wf2y, g12: mu * baseF.2 + wf1y + wf2x)
                    let gDeg = max(film.kRes, film.damageLaw.evalG(aVal).v + film.kRes)
                    cEffF = evF.cPlus.combined(scaleA: gDeg, with: evF.cMinus, scaleB: 1.0)
                }

                let d11: Double, d12: Double, d22: Double
                if undamaged || interfacePlasticity == .linearElastic {
                    d11 = kInt; d12 = 0.0; d22 = kInt
                } else {
                    let wf1V = gp.n.0 * wf1.0 + gp.n.1 * wf1.1 + gp.n.2 * wf1.2 + gp.n.3 * wf1.3
                    let wf2V = gp.n.0 * wf2.0 + gp.n.1 * wf2.1 + gp.n.2 * wf2.2 + gp.n.3 * wf2.3
                    let ws1V = sGP.n.0 * ws1.0 + sGP.n.1 * ws1.1 + sGP.n.2 * ws1.2 + sGP.n.3 * ws1.3
                    let ws2V = sGP.n.0 * ws2.0 + sGP.n.1 * ws2.1 + sGP.n.2 * ws2.2 + sGP.n.3 * ws2.3
                    let du0 = (duGPs != nil) ? duGPs![flatGP] : (0.0, 0.0)
                    let iRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                        w1: wf1V - ws1V + mu * du0.0, w2: wf2V - ws2V + mu * du0.1,
                        wp1: iHist?.wp1[flatGP] ?? 0.0,
                        wp2: iHist?.wp2[flatGP] ?? 0.0,
                        pOld: iHist?.p[flatGP] ?? 0.0,
                        kFound: kInt, tauY: interfaceYieldStress, hardH: interfaceHardeningH,
                        preconditionerFloor: true
                    )
                    d11 = iRes.d11; d12 = iRes.d12; d22 = iRes.d22
                }

                Self.fillDispBasis(activeUSlots: fElem.activeUSlots, gp: gp, shN: &fShN, b11: &fB11, b22: &fB22, bg12: &fBg12)
                var sIdxF = 0
                for a in 0..<mF {
                    let slotA = fElem.activeUSlots[a]
                    let cBa = cEffF.matVec(fB11[a], fB22[a], fBg12[a])
                    let shA = fShN[a]
                    for b in a..<mF {
                        let kPos = fElem.scatterU[sIdxF]
                        sIdxF += 1
                        let slotB = fElem.activeUSlots[b]
                        let dInt = (slotA < 4 && slotB < 4) ? d11 : ((slotA >= 4 && slotB >= 4) ? d22 : d12)
                        kFilmVals[kPos] += wt * (cBa.0 * fB11[b] + cBa.1 * fB22[b] + cBa.2 * fBg12[b] + dInt * shA * fShN[b])
                    }
                }

                for a in 0..<mS {
                    let corner = sElem.activeUSlots[a] % 4
                    switch corner {
                    case 0: sShN[a] = sGP.n.0
                    case 1: sShN[a] = sGP.n.1
                    case 2: sShN[a] = sGP.n.2
                    default: sShN[a] = sGP.n.3
                    }
                }
                var sIdxS = 0
                for a in 0..<mS {
                    let slotA = sElem.activeUSlots[a]
                    let shA = sShN[a]
                    for b in a..<mS {
                        let kPos = sElem.scatterU[sIdxS]
                        sIdxS += 1
                        let slotB = sElem.activeUSlots[b]
                        let dInt = (slotA < 4 && slotB < 4) ? d11 : ((slotA >= 4 && slotB >= 4) ? d22 : d12)
                        kSubVals[kPos] += wt * dInt * shA * sShN[b]
                    }
                }
            }
        }

        // 2. Continuum J2 substrate contribution to kSubU (all substrate elements)
        for sEi in 0..<nSubElems {
            let sElem = subMesh.elements[sEi]
            let sn0 = sElem.nodes.0, sn1 = sElem.nodes.1, sn2 = sElem.nodes.2, sn3 = sElem.nodes.3
            let ws1 = hasZ ? (
                subMesh.u1SubDOF[sn0] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[sn0]] : 0.0,
                subMesh.u1SubDOF[sn1] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[sn1]] : 0.0,
                subMesh.u1SubDOF[sn2] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[sn2]] : 0.0,
                (sn3 >= 0 && subMesh.u1SubDOF[sn3] >= 0) ? zFree[nFilmDOFs + subMesh.u1SubDOF[sn3]] : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)
            let ws2 = hasZ ? (
                subMesh.u2SubDOF[sn0] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[sn0]] : 0.0,
                subMesh.u2SubDOF[sn1] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[sn1]] : 0.0,
                subMesh.u2SubDOF[sn2] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[sn2]] : 0.0,
                (sn3 >= 0 && subMesh.u2SubDOF[sn3] >= 0) ? zFree[nFilmDOFs + subMesh.u2SubDOF[sn3]] : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)
            let mS = sElem.activeUDOFs.count
            let gpBase = sEi * sGPPerElem
            for gIdx in 0..<sElem.gaussPoints.count {
                let sGP = sElem.gaussPoints[gIdx]
                let sWT = sGP.weight
                let flatGP = gpBase + gIdx
                let baseS = subBaseStrainAtGP(elemIndex: sEi, gpIndex: gIdx)
                let cEffS: Voigt3x3
                if undamaged || !substrate.isPlastic {
                    cEffS = substrate.elasticVoigt
                } else {
                    let ws1x = sGP.dNdx.0 * ws1.0 + sGP.dNdx.1 * ws1.1 + sGP.dNdx.2 * ws1.2 + sGP.dNdx.3 * ws1.3
                    let ws1y = sGP.dNdy.0 * ws1.0 + sGP.dNdy.1 * ws1.1 + sGP.dNdy.2 * ws1.2 + sGP.dNdy.3 * ws1.3
                    let ws2x = sGP.dNdx.0 * ws2.0 + sGP.dNdx.1 * ws2.1 + sGP.dNdx.2 * ws2.2 + sGP.dNdx.3 * ws2.3
                    let ws2y = sGP.dNdy.0 * ws2.0 + sGP.dNdy.1 * ws2.1 + sGP.dNdy.2 * ws2.2 + sGP.dNdy.3 * ws2.3
                    cEffS = substrate.evaluate(
                        e11: mu * baseS.0 + ws1x, e22: mu * baseS.1 + ws2y, g12: mu * baseS.2 + ws1y + ws2x,
                        ep11Old: pHist?.ep11[flatGP] ?? 0.0,
                        ep22Old: pHist?.ep22[flatGP] ?? 0.0,
                        gp12Old: pHist?.gp12[flatGP] ?? 0.0,
                        pOld: pHist?.p[flatGP] ?? 0.0,
                        preconditionerFloor: true
                    ).cAlg
                }
                Self.fillDispBasis(activeUSlots: sElem.activeUSlots, gp: sGP, shN: &sShN, b11: &sB11, b22: &sB22, bg12: &sBg12)
                var sIdxS = 0
                for a in 0..<mS {
                    let cBa = cEffS.matVec(sB11[a], sB22[a], sBg12[a])
                    for b in a..<mS {
                        let kPos = sElem.scatterU[sIdxS]
                        sIdxS += 1
                        kSubVals[kPos] += sWT * etaEff * (cBa.0 * sB11[b] + cBa.1 * sB22[b] + cBa.2 * sBg12[b])
                    }
                }
            }
        }

        // Guard empty/100% Dirichlet blocks safely
        let kFilmU = (nUf > 0) ? SparseSymmetricCSC(pattern: fMesh.patternU, values: kFilmVals) : SparseSymmetricCSC(pattern: fMesh.patternU)
        let kSubU = (nUs > 0) ? SparseSymmetricCSC(pattern: subMesh.patternU, values: kSubVals) : SparseSymmetricCSC(pattern: subMesh.patternU)
        return (kFilmU, kSubU, hAlpha)
    }

    /// Assemble only the 1-DOF damage preconditioner block `H_alpha` (delegating to film).
    public func assembleDamagePreconditionerOnly(
        zFree: [Double],
        mu: Double,
        undamaged: Bool,
        alphaDiagExtra: [Double]? = nil
    ) -> SparseSymmetricCSC {
        var zFilm = [Double](repeating: 0.0, count: nFilmDOFs)
        if zFree.count >= nFilmDOFs {
            for i in 0..<nFilmDOFs { zFilm[i] = zFree[i] }
        }
        return film.assembleDamagePreconditionerOnly(
            zFree: zFilm, mu: mu, undamaged: undamaged, alphaDiagExtra: alphaDiagExtra
        )
    }

    /// Assemble strictly SPD 2-block coupled Hessian preconditioner `(kMechU, hAlpha)` on
    /// `(getOrBuildMechAssemblyTable().pattern, film.mesh.patternAlpha)`, capturing the exact
    /// film-substrate off-diagonal shear coupling `K_fs = -int dInt N_f N_s dA` in `kMechU`.
    public func assembleCoupled2BlockSPDPreconditioner(
        zFree: [Double],
        mu: Double,
        undamaged: Bool,
        alphaDiagExtra: [Double]? = nil,
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil,
        preconditionerFloor: Bool = true
    ) -> (kMechU: SparseSymmetricCSC, hAlpha: SparseSymmetricCSC) {
        let hAlpha = assembleDamagePreconditionerOnly(
            zFree: zFree, mu: mu, undamaged: undamaged, alphaDiagExtra: alphaDiagExtra
        )
        let mech = assembleMechBlock(
            zFree: zFree, mu: mu, undamaged: undamaged,
            preconditionerFloor: preconditionerFloor,
            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
        )
        return (mech.kMech, hAlpha)
    }

    /// Block-sparse exact monolithic Hessian + SPD preconditioner blocks for 5-DOF Bilayer TRON.
    public struct MonolithicHessianAndSPDBlocks5DOF: Sendable {
        public let kMech: SparseSymmetricCSC
        public let kMechSPD: SparseSymmetricCSC
        public let kUA: SparseRectangularCSC
        public let hAlpha: SparseSymmetricCSC
        public let hAlphaSPD: SparseSymmetricCSC
    }

    /// Assemble exact monolithic Hessian blocks `(kMech, kUA, hAlpha)` alongside SPD preconditioner blocks
    /// `(kMechSPD, hAlphaSPD)`. All 4 flooring/shift sites are gated on `preconditionerFloor`.
    public func assembleMonolithicHessianAndSPDBlocks(
        zFree: [Double],
        mu: Double,
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil,
        kuaPattern: SparseRectangularPattern
    ) -> MonolithicHessianAndSPDBlocks5DOF {
        let fMesh = film.mesh
        let nUf = fMesh.nFreeU
        let nA = fMesh.nNodes
        let exactMech = assembleMechBlock(
            zFree: zFree, mu: mu, undamaged: false,
            preconditionerFloor: false,
            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
        )
        let kMech = exactMech.kMech
        let needsRigidShift = !fMesh.hasDirichletU && !subMesh.hasDirichletU && !fMesh.pinRigidModes && !subMesh.pinRigidModes
        let hasNonlinMech = usesPlasticSubstrateHistory || substrate.isPlastic

        var kMechSPD: SparseSymmetricCSC
        if !hasNonlinMech && !exactMech.hadClampedG && !needsRigidShift {
            kMechSPD = kMech
        } else if !hasNonlinMech && !exactMech.hadClampedG {
            kMechSPD = kMech
            let nU = kMechSPD.n
            if nU > 0 {
                let reg = max(1e-12, 1e-9 * kMechSPD.maxAbsDiagonal())
                for d in 0..<nU {
                    kMechSPD.values[kMechSPD.pattern.diagOffsets[d]] += reg
                }
            }
        } else {
            kMechSPD = assembleMechBlock(
                zFree: zFree, mu: mu, undamaged: false,
                preconditionerFloor: true,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
            ).kMech
        }

        let zFilm: [Double] = zFree.count >= nFilmDOFs ? Array(zFree[0..<nFilmDOFs]) : [Double](repeating: 0.0, count: nFilmDOFs)
        let kUA = film.assembleCouplingBlockKua(pattern: kuaPattern, zFree: zFilm, mu: mu)

        var uSubF = [Double](repeating: 0.0, count: nUf)
        var aNodes = [Double](repeating: 0.0, count: nA)
        if zFree.count >= nFilmDOFs {
            for iu in 0..<nUf { uSubF[iu] = zFree[fMesh.uSubToCoupled[iu]] }
            for nd in 0..<nA { aNodes[nd] = zFree[fMesh.alphaNodeToCoupled[nd]] }
        }
        let hAlpha: SparseSymmetricCSC
        var hAlphaSPD: SparseSymmetricCSC
        if film.damageLaw.isStandardQuadraticAT1OrAT2 {
            hAlpha = film.assembleDamageQuadraticSubproblem(uSub: uSubF, mu: mu).H
            hAlphaSPD = hAlpha
            if film.pfKind == .at1 {
                for nd in 0..<nA {
                    hAlphaSPD.values[fMesh.patternAlpha.diagOffsets[nd]] += 1e-2 * film.at1LinearAlphaForce[nd]
                }
            }
        } else {
            let pair = film.evalDamageHessianExactAndSPD(alphaNodes: aNodes, uSub: uSubF, mu: mu)
            hAlpha = pair.exact
            hAlphaSPD = pair.spd
        }

        return MonolithicHessianAndSPDBlocks5DOF(
            kMech: kMech,
            kMechSPD: kMechSPD,
            kUA: kUA,
            hAlpha: hAlpha,
            hAlphaSPD: hAlphaSPD
        )
    }

    internal func assembleMechBlock(
        zFree: [Double],
        mu: Double,
        undamaged: Bool,
        preconditionerFloor: Bool,
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil
    ) -> (kMech: SparseSymmetricCSC, hadClampedG: Bool) {
        let fMesh = film.mesh
        let nUf = fMesh.nFreeU
        let nUs = subMesh.nFreeU
        let nU = nUf + nUs
        let table = getOrBuildMechAssemblyTable()
        guard nU > 0 else {
            return (SparseSymmetricCSC(pattern: table.pattern), false)
        }

        var kVals = [Double](repeating: 0.0, count: table.pattern.nnz)
        var hadClampedG = false
        let nElems = fMesh.elements.count
        let nSubElems = subMesh.elements.count
        let nFilmGP = film.mesh.totalGaussPoints
        let nSubGP = subMesh.totalGaussPoints
        let pHist = (!undamaged && substrate.isPlastic && subPlasticHistory?.count == nSubGP) ? subPlasticHistory : nil
        let iHist = (!undamaged && usesPlasticSubstrateHistory && intSlipHistory?.count == nFilmGP) ? intSlipHistory : nil
        let etaEff = substrate.thicknessRatio * subAreaRatio
        let muUse = undamaged ? max(1e-3, abs(mu)) : mu
        let duGPs = fMesh.elemGPInterfaceDeltaU0

        var fB11 = [Double](repeating: 0.0, count: 8)
        var fB22 = [Double](repeating: 0.0, count: 8)
        var fBg12 = [Double](repeating: 0.0, count: 8)
        var fShN = [Double](repeating: 0.0, count: 8)

        var sB11 = [Double](repeating: 0.0, count: 8)
        var sB22 = [Double](repeating: 0.0, count: 8)
        var sBg12 = [Double](repeating: 0.0, count: 8)
        var sShN = [Double](repeating: 0.0, count: 8)

        let fGPPerElem = fMesh.gpPerElement
        let sGPPerElem = subMesh.gpPerElement
        let hasZ = (zFree.count == nFreeDOFs && !undamaged)

        // 1. Film + Interface contribution to K_ff, K_ss, and off-diagonal K_fs
        for ei in 0..<nElems {
            let fElem = fMesh.elements[ei]
            let sEi = filmToSubElement[ei]
            let sElem = subMesh.elements[sEi]
            let n0 = fElem.nodes.0, n1 = fElem.nodes.1, n2 = fElem.nodes.2, n3 = fElem.nodes.3
            let sn0 = sElem.nodes.0, sn1 = sElem.nodes.1, sn2 = sElem.nodes.2, sn3 = sElem.nodes.3

            let wf1 = hasZ ? (
                fMesh.u1DOF[n0] >= 0 ? zFree[fMesh.u1DOF[n0]] : 0.0,
                fMesh.u1DOF[n1] >= 0 ? zFree[fMesh.u1DOF[n1]] : 0.0,
                fMesh.u1DOF[n2] >= 0 ? zFree[fMesh.u1DOF[n2]] : 0.0,
                (n3 >= 0 && fMesh.u1DOF[n3] >= 0) ? zFree[fMesh.u1DOF[n3]] : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)
            let wf2 = hasZ ? (
                fMesh.u2DOF[n0] >= 0 ? zFree[fMesh.u2DOF[n0]] : 0.0,
                fMesh.u2DOF[n1] >= 0 ? zFree[fMesh.u2DOF[n1]] : 0.0,
                fMesh.u2DOF[n2] >= 0 ? zFree[fMesh.u2DOF[n2]] : 0.0,
                (n3 >= 0 && fMesh.u2DOF[n3] >= 0) ? zFree[fMesh.u2DOF[n3]] : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)

            let ws1 = hasZ ? (
                subMesh.u1SubDOF[sn0] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[sn0]] : 0.0,
                subMesh.u1SubDOF[sn1] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[sn1]] : 0.0,
                subMesh.u1SubDOF[sn2] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[sn2]] : 0.0,
                (sn3 >= 0 && subMesh.u1SubDOF[sn3] >= 0) ? zFree[nFilmDOFs + subMesh.u1SubDOF[sn3]] : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)
            let ws2 = hasZ ? (
                subMesh.u2SubDOF[sn0] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[sn0]] : 0.0,
                subMesh.u2SubDOF[sn1] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[sn1]] : 0.0,
                subMesh.u2SubDOF[sn2] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[sn2]] : 0.0,
                (sn3 >= 0 && subMesh.u2SubDOF[sn3] >= 0) ? zFree[nFilmDOFs + subMesh.u2SubDOF[sn3]] : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)

            let aN: (Double, Double, Double, Double)
            if hasZ {
                if preconditionerFloor {
                    aN = (
                        min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[n0]])),
                        min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[n1]])),
                        min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[n2]])),
                        n3 >= 0 ? min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[n3]])) : 0.0
                    )
                } else {
                    aN = (
                        zFree[fMesh.alphaNodeToCoupled[n0]],
                        zFree[fMesh.alphaNodeToCoupled[n1]],
                        zFree[fMesh.alphaNodeToCoupled[n2]],
                        n3 >= 0 ? zFree[fMesh.alphaNodeToCoupled[n3]] : 0.0
                    )
                }
            } else {
                aN = (0.0, 0.0, 0.0, 0.0)
            }

            let mF = fElem.activeUDOFs.count
            let mS = sElem.activeUDOFs.count
            let scFF = table.scatterFF[ei]
            let scSS = table.scatterSS[sEi]
            let scFS = table.scatterFS[ei]
            let gpBase = ei * fGPPerElem
            let matE = film.elementMaterial(ei)

            for gIdx in 0..<fElem.gaussPoints.count {
                let gp = fElem.gaussPoints[gIdx]
                let sGP = sElem.gaussPoints[gIdx]
                let wt = gp.weight
                let flatGP = gpBase + gIdx
                let baseF = film.baseStrainAtGP(elemIndex: ei, gpIndex: gIdx)

                let cEffF: Voigt3x3
                if undamaged {
                    let evF = matE.evaluate(e11: muUse * baseF.0, e22: muUse * baseF.1, g12: muUse * baseF.2)
                    cEffF = evF.cPlus.combined(scaleA: 1.0 + film.kRes, with: evF.cMinus, scaleB: 1.0)
                } else {
                    let wf1x = gp.dNdx.0 * wf1.0 + gp.dNdx.1 * wf1.1 + gp.dNdx.2 * wf1.2 + gp.dNdx.3 * wf1.3
                    let wf1y = gp.dNdy.0 * wf1.0 + gp.dNdy.1 * wf1.1 + gp.dNdy.2 * wf1.2 + gp.dNdy.3 * wf1.3
                    let wf2x = gp.dNdx.0 * wf2.0 + gp.dNdx.1 * wf2.1 + gp.dNdx.2 * wf2.2 + gp.dNdx.3 * wf2.3
                    let wf2y = gp.dNdy.0 * wf2.0 + gp.dNdy.1 * wf2.1 + gp.dNdy.2 * wf2.2 + gp.dNdy.3 * wf2.3
                    let aVal = gp.n.0 * aN.0 + gp.n.1 * aN.1 + gp.n.2 * aN.2 + gp.n.3 * aN.3
                    let evF = matE.evaluate(e11: mu * baseF.0 + wf1x, e22: mu * baseF.1 + wf2y, g12: mu * baseF.2 + wf1y + wf2x)
                    let gRaw = film.damageLaw.evalG(aVal).v
                    if gRaw < 0.0 { hadClampedG = true }
                    let gDeg = preconditionerFloor ? max(film.kRes, gRaw + film.kRes) : (gRaw + film.kRes)
                    cEffF = evF.cPlus.combined(scaleA: gDeg, with: evF.cMinus, scaleB: 1.0)
                }

                let d11: Double, d12: Double, d22: Double
                if undamaged || interfacePlasticity == .linearElastic {
                    d11 = kInt; d12 = 0.0; d22 = kInt
                } else {
                    let wf1V = gp.n.0 * wf1.0 + gp.n.1 * wf1.1 + gp.n.2 * wf1.2 + gp.n.3 * wf1.3
                    let wf2V = gp.n.0 * wf2.0 + gp.n.1 * wf2.1 + gp.n.2 * wf2.2 + gp.n.3 * wf2.3
                    let ws1V = sGP.n.0 * ws1.0 + sGP.n.1 * ws1.1 + sGP.n.2 * ws1.2 + sGP.n.3 * ws1.3
                    let ws2V = sGP.n.0 * ws2.0 + sGP.n.1 * ws2.1 + sGP.n.2 * ws2.2 + sGP.n.3 * ws2.3
                    let du0 = (duGPs != nil) ? duGPs![flatGP] : (0.0, 0.0)
                    let iRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                        w1: wf1V - ws1V + mu * du0.0, w2: wf2V - ws2V + mu * du0.1,
                        wp1: iHist?.wp1[flatGP] ?? 0.0,
                        wp2: iHist?.wp2[flatGP] ?? 0.0,
                        pOld: iHist?.p[flatGP] ?? 0.0,
                        kFound: kInt, tauY: interfaceYieldStress, hardH: interfaceHardeningH,
                        preconditionerFloor: preconditionerFloor
                    )
                    d11 = iRes.d11; d12 = iRes.d12; d22 = iRes.d22
                }

                Self.fillDispBasis(activeUSlots: fElem.activeUSlots, gp: gp, shN: &fShN, b11: &fB11, b22: &fB22, bg12: &fBg12)
                for a in 0..<mS {
                    let corner = sElem.activeUSlots[a] % 4
                    switch corner {
                    case 0: sShN[a] = sGP.n.0
                    case 1: sShN[a] = sGP.n.1
                    case 2: sShN[a] = sGP.n.2
                    default: sShN[a] = sGP.n.3
                    }
                }

                var idxFF = 0
                for a in 0..<mF {
                    let compA = (fElem.activeUSlots[a] < 4) ? 0 : 1
                    let cBa = cEffF.matVec(fB11[a], fB22[a], fBg12[a])
                    let shA = fShN[a]
                    for b in a..<mF {
                        let kPos = scFF[idxFF]
                        idxFF += 1
                        let compB = (fElem.activeUSlots[b] < 4) ? 0 : 1
                        let dInt = (compA == 0 && compB == 0) ? d11 : ((compA == 1 && compB == 1) ? d22 : d12)
                        kVals[kPos] += wt * (cBa.0 * fB11[b] + cBa.1 * fB22[b] + cBa.2 * fBg12[b] + dInt * shA * fShN[b])
                    }
                }

                var idxSS = 0
                for a in 0..<mS {
                    let compA = (sElem.activeUSlots[a] < 4) ? 0 : 1
                    let shA = sShN[a]
                    for b in a..<mS {
                        let kPos = scSS[idxSS]
                        idxSS += 1
                        let compB = (sElem.activeUSlots[b] < 4) ? 0 : 1
                        let dInt = (compA == 0 && compB == 0) ? d11 : ((compA == 1 && compB == 1) ? d22 : d12)
                        kVals[kPos] += wt * dInt * shA * sShN[b]
                    }
                }

                var idxFS = 0
                for a in 0..<mF {
                    let compA = (fElem.activeUSlots[a] < 4) ? 0 : 1
                    let shA = fShN[a]
                    for b in 0..<mS {
                        let kPos = scFS[idxFS]
                        idxFS += 1
                        let compB = (sElem.activeUSlots[b] < 4) ? 0 : 1
                        let dInt = (compA == 0 && compB == 0) ? d11 : ((compA == 1 && compB == 1) ? d22 : d12)
                        kVals[kPos] -= wt * dInt * shA * sShN[b]
                    }
                }
            }
        }

        // 2. Continuum J2 substrate contribution to K_ss (all substrate elements)
        for sEi in 0..<nSubElems {
            let sElem = subMesh.elements[sEi]
            let sn0 = sElem.nodes.0, sn1 = sElem.nodes.1, sn2 = sElem.nodes.2, sn3 = sElem.nodes.3
            let ws1 = hasZ ? (
                subMesh.u1SubDOF[sn0] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[sn0]] : 0.0,
                subMesh.u1SubDOF[sn1] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[sn1]] : 0.0,
                subMesh.u1SubDOF[sn2] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[sn2]] : 0.0,
                (sn3 >= 0 && subMesh.u1SubDOF[sn3] >= 0) ? zFree[nFilmDOFs + subMesh.u1SubDOF[sn3]] : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)
            let ws2 = hasZ ? (
                subMesh.u2SubDOF[sn0] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[sn0]] : 0.0,
                subMesh.u2SubDOF[sn1] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[sn1]] : 0.0,
                subMesh.u2SubDOF[sn2] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[sn2]] : 0.0,
                (sn3 >= 0 && subMesh.u2SubDOF[sn3] >= 0) ? zFree[nFilmDOFs + subMesh.u2SubDOF[sn3]] : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)
            let mS = sElem.activeUDOFs.count
            let scSS = table.scatterSS[sEi]
            let gpBase = sEi * sGPPerElem
            for gIdx in 0..<sElem.gaussPoints.count {
                let sGP = sElem.gaussPoints[gIdx]
                let sWT = sGP.weight
                let flatGP = gpBase + gIdx
                let baseS = subBaseStrainAtGP(elemIndex: sEi, gpIndex: gIdx)
                let cEffS: Voigt3x3
                if undamaged || !substrate.isPlastic {
                    cEffS = substrate.elasticVoigt
                } else {
                    let ws1x = sGP.dNdx.0 * ws1.0 + sGP.dNdx.1 * ws1.1 + sGP.dNdx.2 * ws1.2 + sGP.dNdx.3 * ws1.3
                    let ws1y = sGP.dNdy.0 * ws1.0 + sGP.dNdy.1 * ws1.1 + sGP.dNdy.2 * ws1.2 + sGP.dNdy.3 * ws1.3
                    let ws2x = sGP.dNdx.0 * ws2.0 + sGP.dNdx.1 * ws2.1 + sGP.dNdx.2 * ws2.2 + sGP.dNdx.3 * ws2.3
                    let ws2y = sGP.dNdy.0 * ws2.0 + sGP.dNdy.1 * ws2.1 + sGP.dNdy.2 * ws2.2 + sGP.dNdy.3 * ws2.3
                    cEffS = substrate.evaluate(
                        e11: mu * baseS.0 + ws1x, e22: mu * baseS.1 + ws2y, g12: mu * baseS.2 + ws1y + ws2x,
                        ep11Old: pHist?.ep11[flatGP] ?? 0.0,
                        ep22Old: pHist?.ep22[flatGP] ?? 0.0,
                        gp12Old: pHist?.gp12[flatGP] ?? 0.0,
                        pOld: pHist?.p[flatGP] ?? 0.0,
                        preconditionerFloor: preconditionerFloor
                    ).cAlg
                }
                Self.fillDispBasis(activeUSlots: sElem.activeUSlots, gp: sGP, shN: &sShN, b11: &sB11, b22: &sB22, bg12: &sBg12)
                var idxSS = 0
                for a in 0..<mS {
                    let cBa = cEffS.matVec(sB11[a], sB22[a], sBg12[a])
                    for b in a..<mS {
                        let kPos = scSS[idxSS]
                        idxSS += 1
                        kVals[kPos] += sWT * etaEff * (cBa.0 * sB11[b] + cBa.1 * sB22[b] + cBa.2 * sBg12[b])
                    }
                }
            }
        }

        // Rigid-mode diagonal regularization only for SPD preconditioner (never exact Hessian!)
        if preconditionerFloor && !fMesh.hasDirichletU && !subMesh.hasDirichletU && !fMesh.pinRigidModes && !subMesh.pinRigidModes {
            var maxDiag = 0.0
            for d in 0..<nU {
                let av = abs(kVals[table.pattern.diagOffsets[d]])
                if av > maxDiag { maxDiag = av }
            }
            let reg = max(1e-12, 1e-9 * maxDiag)
            for d in 0..<nU {
                kVals[table.pattern.diagOffsets[d]] += reg
            }
        }

        return (SparseSymmetricCSC(pattern: table.pattern, values: kVals), hadClampedG)
    }

    /// Fill Q1 shape values and Voigt B-matrix entries for a displacement element at one Gauss point.
    @inline(__always)
    private static func fillDispBasis(
        activeUSlots: [Int],
        gp: QuadQ1GaussPoint,
        shN: inout [Double],
        b11: inout [Double],
        b22: inout [Double],
        bg12: inout [Double]
    ) {
        let m = activeUSlots.count
        for a in 0..<m {
            let slot = activeUSlots[a]
            let corner = slot % 4
            let dnx: Double, dny: Double, nv: Double
            switch corner {
            case 0: dnx = gp.dNdx.0; dny = gp.dNdy.0; nv = gp.n.0
            case 1: dnx = gp.dNdx.1; dny = gp.dNdy.1; nv = gp.n.1
            case 2: dnx = gp.dNdx.2; dny = gp.dNdy.2; nv = gp.n.2
            default: dnx = gp.dNdx.3; dny = gp.dNdy.3; nv = gp.n.3
            }
            shN[a] = nv
            if slot < 4 { b11[a] = dnx; b22[a] = 0.0; bg12[a] = dny }
            else        { b11[a] = 0.0; b22[a] = dny; bg12[a] = dnx }
        }
    }

    /// Lazily construct and cache the full 5-DOF coupled sparse pattern and O(1) scatter tables.
    private func getOrBuildCoupledAssemblyTable() -> CoupledAssemblyTable {
        coupledAssemblyCache.getOrCreate {
            let fMesh = film.mesh
            let nf = nFilmDOFs
            let ns = nSubDOFs
            let tot = nf + ns
            var cols = Array(repeating: [Int](), count: tot)

            let fPat = fMesh.patternCoupled
            for j in 0..<nf {
                for p in fPat.colStarts[j]..<fPat.colStarts[j + 1] {
                    cols[j].append(Int(fPat.rowIndices[p]))
                }
            }
            let sPat = subMesh.patternU
            for j in 0..<ns {
                for p in sPat.colStarts[j]..<sPat.colStarts[j + 1] {
                    cols[nf + j].append(nf + Int(sPat.rowIndices[p]))
                }
            }
            let nElems = fMesh.elements.count
            let nSubElems = subMesh.elements.count
            for ei in 0..<nElems {
                let fe = fMesh.elements[ei]
                let se = subMesh.elements[filmToSubElement[ei]]
                for a in 0..<fe.activeUDOFs.count {
                    let df = fMesh.uSubToCoupled[fe.activeUDOFs[a]]
                    for b in 0..<se.activeUDOFs.count {
                        let ds = nf + se.activeUDOFs[b]
                        cols[ds].append(df)
                    }
                }
            }
            let pat = SparseSymmetricPattern(n: tot, upperColumnRows: cols)

            var filmToFull = [Int](repeating: 0, count: fPat.nnz)
            for j in 0..<nf {
                for p in fPat.colStarts[j]..<fPat.colStarts[j + 1] {
                    let r = Int(fPat.rowIndices[p])
                    filmToFull[p] = pat.entryIndex(row: r, col: j)!
                }
            }

            var scatterFF: [[Int]] = []
            var scatterSS: [[Int]] = []
            var scatterFS: [[Int]] = []
            scatterFF.reserveCapacity(nElems)
            scatterSS.reserveCapacity(nSubElems)
            scatterFS.reserveCapacity(nElems)

            for ei in 0..<nElems {
                let fe = fMesh.elements[ei]
                let se = subMesh.elements[filmToSubElement[ei]]
                let mF = fe.activeUDOFs.count
                let mS = se.activeUDOFs.count

                var ff: [Int] = []
                ff.reserveCapacity(mF * (mF + 1) / 2)
                for a in 0..<mF {
                    let dfA = fMesh.uSubToCoupled[fe.activeUDOFs[a]]
                    for b in a..<mF {
                        let dfB = fMesh.uSubToCoupled[fe.activeUDOFs[b]]
                        ff.append(pat.entryIndex(row: dfA, col: dfB)!)
                    }
                }
                scatterFF.append(ff)

                var fs: [Int] = []
                fs.reserveCapacity(mF * mS)
                for a in 0..<mF {
                    let dfA = fMesh.uSubToCoupled[fe.activeUDOFs[a]]
                    for b in 0..<mS {
                        let dsB = nf + se.activeUDOFs[b]
                        fs.append(pat.entryIndex(row: dfA, col: dsB)!)
                    }
                }
                scatterFS.append(fs)
            }
            for sEi in 0..<nSubElems {
                let se = subMesh.elements[sEi]
                let mS = se.activeUDOFs.count
                var ss: [Int] = []
                ss.reserveCapacity(mS * (mS + 1) / 2)
                for a in 0..<mS {
                    let dsA = nf + se.activeUDOFs[a]
                    for b in a..<mS {
                        let dsB = nf + se.activeUDOFs[b]
                        ss.append(pat.entryIndex(row: dsA, col: dsB)!)
                    }
                }
                scatterSS.append(ss)
            }

            return CoupledAssemblyTable(
                pattern: pat, filmToFull: filmToFull,
                scatterFF: scatterFF, scatterSS: scatterSS, scatterFS: scatterFS
            )
        }
    }

    /// Lazily construct and cache the joint 4-DOF mechanical pattern `(w^f_1, w^f_2, w^s_1, w^s_2)`
    /// and O(1) scatter tables for fixed-alpha PDAS mechanical Newton subproblems.
    private func getOrBuildMechAssemblyTable() -> MechAssemblyTable {
        mechAssemblyCache.getOrCreate {
            let fMesh = film.mesh
            let nUf = fMesh.nFreeU
            let nUs = subMesh.nFreeU
            let tot = nUf + nUs
            var cols = Array(repeating: [Int](), count: tot)

            let fPatU = fMesh.patternU
            for j in 0..<nUf {
                for p in fPatU.colStarts[j]..<fPatU.colStarts[j + 1] {
                    cols[j].append(Int(fPatU.rowIndices[p]))
                }
            }
            let sPatU = subMesh.patternU
            for j in 0..<nUs {
                for p in sPatU.colStarts[j]..<sPatU.colStarts[j + 1] {
                    cols[nUf + j].append(nUf + Int(sPatU.rowIndices[p]))
                }
            }
            let nElems = fMesh.elements.count
            let nSubElems = subMesh.elements.count
            for ei in 0..<nElems {
                let fe = fMesh.elements[ei]
                let se = subMesh.elements[filmToSubElement[ei]]
                for a in 0..<fe.activeUDOFs.count {
                    let df = fe.activeUDOFs[a]
                    for b in 0..<se.activeUDOFs.count {
                        let ds = nUf + se.activeUDOFs[b]
                        cols[ds].append(df)
                    }
                }
            }
            let pat = SparseSymmetricPattern(n: tot, upperColumnRows: cols)

            var scatterFF: [[Int]] = []
            var scatterSS: [[Int]] = []
            var scatterFS: [[Int]] = []
            scatterFF.reserveCapacity(nElems)
            scatterSS.reserveCapacity(nSubElems)
            scatterFS.reserveCapacity(nElems)

            for ei in 0..<nElems {
                let fe = fMesh.elements[ei]
                let se = subMesh.elements[filmToSubElement[ei]]
                let mF = fe.activeUDOFs.count
                let mS = se.activeUDOFs.count

                var ff: [Int] = []
                ff.reserveCapacity(mF * (mF + 1) / 2)
                for a in 0..<mF {
                    let dfA = fe.activeUDOFs[a]
                    for b in a..<mF {
                        let dfB = fe.activeUDOFs[b]
                        ff.append(pat.entryIndex(row: dfA, col: dfB)!)
                    }
                }
                scatterFF.append(ff)

                var fs: [Int] = []
                fs.reserveCapacity(mF * mS)
                for a in 0..<mF {
                    let dfA = fe.activeUDOFs[a]
                    for b in 0..<mS {
                        let dsB = nUf + se.activeUDOFs[b]
                        fs.append(pat.entryIndex(row: dfA, col: dsB)!)
                    }
                }
                scatterFS.append(fs)
            }
            for sEi in 0..<nSubElems {
                let se = subMesh.elements[sEi]
                let mS = se.activeUDOFs.count
                var ss: [Int] = []
                ss.reserveCapacity(mS * (mS + 1) / 2)
                for a in 0..<mS {
                    let dsA = nUf + se.activeUDOFs[a]
                    for b in a..<mS {
                        let dsB = nUf + se.activeUDOFs[b]
                        ss.append(pat.entryIndex(row: dsA, col: dsB)!)
                    }
                }
                scatterSS.append(ss)
            }

            return MechAssemblyTable(
                pattern: pat, scatterFF: scatterFF, scatterSS: scatterSS, scatterFS: scatterFS
            )
        }
    }

    /// Evaluate the coupled 4-DOF mechanical subproblem `(R_U, K_UU, E_mech)` for joint `(w^f, w^s)`
    /// at fixed nodal damage `alphaNodes` (`length == film.mesh.nNodes`).
    public func evalMechanicalSubproblem(
        uFilm: [Double],
        uSub: [Double],
        alphaNodes: [Double],
        mu: Double,
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil,
        preconditionerFloor: Bool = false,
        needJac: Bool = true
    ) -> (residual: [Double], stiffness: SparseSymmetricCSC, energy: Double) {
        let fMesh = film.mesh
        let nUf = fMesh.nFreeU
        let nUs = subMesh.nFreeU
        let nU = nUf + nUs
        let table = getOrBuildMechAssemblyTable()
        guard mu.isFinite,
              uFilm.count == nUf, uSub.count == nUs, alphaNodes.count == fMesh.nNodes,
              uFilm.allSatisfy(\.isFinite), uSub.allSatisfy(\.isFinite), alphaNodes.allSatisfy(\.isFinite) else {
            return ([Double](repeating: 0.0, count: nU), SparseSymmetricCSC(pattern: table.pattern), .nan)
        }

        var rU = [Double](repeating: 0.0, count: nU)
        var kVals = needJac ? [Double](repeating: 0.0, count: table.pattern.nnz) : []
        var energyMech = 0.0

        let nElems = fMesh.elements.count
        let nSubElems = subMesh.elements.count
        let nFilmGP = film.mesh.totalGaussPoints
        let nSubGP = subMesh.totalGaussPoints
        let pHist = (substrate.isPlastic && subPlasticHistory?.count == nSubGP) ? subPlasticHistory : nil
        let iHist = (usesPlasticSubstrateHistory && intSlipHistory?.count == nFilmGP) ? intSlipHistory : nil
        let etaEff = substrate.thicknessRatio * subAreaRatio
        let kR = film.kRes
        let duGPs = fMesh.elemGPInterfaceDeltaU0

        let fu1DOF = fMesh.u1SubDOF
        let fu2DOF = fMesh.u2SubDOF
        let su1DOF = subMesh.u1SubDOF
        let su2DOF = subMesh.u2SubDOF

        var fB11 = [Double](repeating: 0.0, count: 8)
        var fB22 = [Double](repeating: 0.0, count: 8)
        var fBg12 = [Double](repeating: 0.0, count: 8)
        var fShN = [Double](repeating: 0.0, count: 8)

        var sB11 = [Double](repeating: 0.0, count: 8)
        var sB22 = [Double](repeating: 0.0, count: 8)
        var sBg12 = [Double](repeating: 0.0, count: 8)
        var sShN = [Double](repeating: 0.0, count: 8)

        let fGPPerElem = fMesh.gpPerElement
        let sGPPerElem = subMesh.gpPerElement
        // 1. Film + Interface loop
        for ei in 0..<nElems {
            let fElem = fMesh.elements[ei]
            let sEi = filmToSubElement[ei]
            let sElem = subMesh.elements[sEi]
            let n0 = fElem.nodes.0, n1 = fElem.nodes.1, n2 = fElem.nodes.2, n3 = fElem.nodes.3
            let sn0 = sElem.nodes.0, sn1 = sElem.nodes.1, sn2 = sElem.nodes.2, sn3 = sElem.nodes.3

            let wf1 = (
                fu1DOF[n0] >= 0 ? uFilm[fu1DOF[n0]] : 0.0,
                fu1DOF[n1] >= 0 ? uFilm[fu1DOF[n1]] : 0.0,
                fu1DOF[n2] >= 0 ? uFilm[fu1DOF[n2]] : 0.0,
                (n3 >= 0 && fu1DOF[n3] >= 0) ? uFilm[fu1DOF[n3]] : 0.0
            )
            let wf2 = (
                fu2DOF[n0] >= 0 ? uFilm[fu2DOF[n0]] : 0.0,
                fu2DOF[n1] >= 0 ? uFilm[fu2DOF[n1]] : 0.0,
                fu2DOF[n2] >= 0 ? uFilm[fu2DOF[n2]] : 0.0,
                (n3 >= 0 && fu2DOF[n3] >= 0) ? uFilm[fu2DOF[n3]] : 0.0
            )
            let ws1 = (
                su1DOF[sn0] >= 0 ? uSub[su1DOF[sn0]] : 0.0,
                su1DOF[sn1] >= 0 ? uSub[su1DOF[sn1]] : 0.0,
                su1DOF[sn2] >= 0 ? uSub[su1DOF[sn2]] : 0.0,
                (sn3 >= 0 && su1DOF[sn3] >= 0) ? uSub[su1DOF[sn3]] : 0.0
            )
            let ws2 = (
                su2DOF[sn0] >= 0 ? uSub[su2DOF[sn0]] : 0.0,
                su2DOF[sn1] >= 0 ? uSub[su2DOF[sn1]] : 0.0,
                su2DOF[sn2] >= 0 ? uSub[su2DOF[sn2]] : 0.0,
                (sn3 >= 0 && su2DOF[sn3] >= 0) ? uSub[su2DOF[sn3]] : 0.0
            )
            let lA = (alphaNodes[n0], alphaNodes[n1], alphaNodes[n2], n3 >= 0 ? alphaNodes[n3] : 0.0)
            let matF = film.elementMaterial(ei)
            let mF = fElem.activeUDOFs.count
            let mS = sElem.activeUDOFs.count
            let scFF = table.scatterFF[ei]
            let scSS = table.scatterSS[sEi]
            let scFS = table.scatterFS[ei]
            let gpBase = ei * fGPPerElem

            for gIdx in 0..<fElem.gaussPoints.count {
                let gp = fElem.gaussPoints[gIdx]
                let sGP = sElem.gaussPoints[gIdx]
                let wt = gp.weight
                let flatGP = gpBase + gIdx
                let baseF = film.baseStrainAtGP(elemIndex: ei, gpIndex: gIdx)

                let wf1V = gp.n.0 * wf1.0 + gp.n.1 * wf1.1 + gp.n.2 * wf1.2 + gp.n.3 * wf1.3
                let wf2V = gp.n.0 * wf2.0 + gp.n.1 * wf2.1 + gp.n.2 * wf2.2 + gp.n.3 * wf2.3
                let wf1x = gp.dNdx.0 * wf1.0 + gp.dNdx.1 * wf1.1 + gp.dNdx.2 * wf1.2 + gp.dNdx.3 * wf1.3
                let wf1y = gp.dNdy.0 * wf1.0 + gp.dNdy.1 * wf1.1 + gp.dNdy.2 * wf1.2 + gp.dNdy.3 * wf1.3
                let wf2x = gp.dNdx.0 * wf2.0 + gp.dNdx.1 * wf2.1 + gp.dNdx.2 * wf2.2 + gp.dNdx.3 * wf2.3
                let wf2y = gp.dNdy.0 * wf2.0 + gp.dNdy.1 * wf2.1 + gp.dNdy.2 * wf2.2 + gp.dNdy.3 * wf2.3
                let aVal = gp.n.0 * lA.0 + gp.n.1 * lA.1 + gp.n.2 * lA.2 + gp.n.3 * lA.3

                let evF = matF.evaluate(e11: mu * baseF.0 + wf1x, e22: mu * baseF.1 + wf2y, g12: mu * baseF.2 + wf1y + wf2x)
                let rawG = film.damageLaw.evalG(aVal).v + kR
                let gDeg = preconditionerFloor ? max(kR, rawG) : rawG
                let sf11 = gDeg * evF.sigPlus.0 + evF.sigMinus.0
                let sf22 = gDeg * evF.sigPlus.1 + evF.sigMinus.1
                let sf12 = gDeg * evF.sigPlus.2 + evF.sigMinus.2
                let cEffF = evF.cPlus.combined(scaleA: gDeg, with: evF.cMinus, scaleB: 1.0)

                let ws1V = sGP.n.0 * ws1.0 + sGP.n.1 * ws1.1 + sGP.n.2 * ws1.2 + sGP.n.3 * ws1.3
                let ws2V = sGP.n.0 * ws2.0 + sGP.n.1 * ws2.1 + sGP.n.2 * ws2.2 + sGP.n.3 * ws2.3
                let du0 = (duGPs != nil) ? duGPs![flatGP] : (0.0, 0.0)
                let dw1 = wf1V - ws1V + mu * du0.0
                let dw2 = wf2V - ws2V + mu * du0.1
                let intE: Double
                let intT1: Double, intT2: Double
                let d11: Double, d12: Double, d22: Double
                if interfacePlasticity == .linearElastic {
                    intE = 0.5 * kInt * (dw1 * dw1 + dw2 * dw2)
                    intT1 = kInt * dw1
                    intT2 = kInt * dw2
                    d11 = kInt; d12 = 0.0; d22 = kInt
                } else {
                    let iRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                        w1: dw1, w2: dw2,
                        wp1: iHist?.wp1[flatGP] ?? 0.0,
                        wp2: iHist?.wp2[flatGP] ?? 0.0,
                        pOld: iHist?.p[flatGP] ?? 0.0,
                        kFound: kInt, tauY: interfaceYieldStress, hardH: interfaceHardeningH,
                        preconditionerFloor: preconditionerFloor
                    )
                    intE = iRes.energy
                    intT1 = iRes.t1; intT2 = iRes.t2
                    d11 = iRes.d11; d12 = iRes.d12; d22 = iRes.d22
                }

                energyMech += wt * (gDeg * evF.psiPlus + evF.psiMinus + intE)

                Self.fillDispBasis(activeUSlots: fElem.activeUSlots, gp: gp, shN: &fShN, b11: &fB11, b22: &fB22, bg12: &fBg12)
                for a in 0..<mS {
                    let corner = sElem.activeUSlots[a] % 4
                    switch corner {
                    case 0: sShN[a] = sGP.n.0
                    case 1: sShN[a] = sGP.n.1
                    case 2: sShN[a] = sGP.n.2
                    default: sShN[a] = sGP.n.3
                    }
                }

                for a in 0..<mF {
                    let dofA = fElem.activeUDOFs[a]
                    if fElem.activeUSlots[a] < 4 {
                        rU[dofA] += wt * (sf11 * fB11[a] + sf12 * fBg12[a] + intT1 * fShN[a])
                    } else {
                        rU[dofA] += wt * (sf22 * fB22[a] + sf12 * fBg12[a] + intT2 * fShN[a])
                    }
                }
                for a in 0..<mS {
                    let dofA = nUf + sElem.activeUDOFs[a]
                    if sElem.activeUSlots[a] < 4 {
                        rU[dofA] -= wt * intT1 * sShN[a]
                    } else {
                        rU[dofA] -= wt * intT2 * sShN[a]
                    }
                }

                if needJac {
                    var idxFF = 0
                    for a in 0..<mF {
                        let compA = (fElem.activeUSlots[a] < 4) ? 0 : 1
                        let cBa = cEffF.matVec(fB11[a], fB22[a], fBg12[a])
                        let shA = fShN[a]
                        for b in a..<mF {
                            let kPos = scFF[idxFF]
                            idxFF += 1
                            let compB = (fElem.activeUSlots[b] < 4) ? 0 : 1
                            let dInt = (compA == 0 && compB == 0) ? d11 : ((compA == 1 && compB == 1) ? d22 : d12)
                            kVals[kPos] += wt * (cBa.0 * fB11[b] + cBa.1 * fB22[b] + cBa.2 * fBg12[b] + dInt * shA * fShN[b])
                        }
                    }

                    var idxSS = 0
                    for a in 0..<mS {
                        let compA = (sElem.activeUSlots[a] < 4) ? 0 : 1
                        let shA = sShN[a]
                        for b in a..<mS {
                            let kPos = scSS[idxSS]
                            idxSS += 1
                            let compB = (sElem.activeUSlots[b] < 4) ? 0 : 1
                            let dInt = (compA == 0 && compB == 0) ? d11 : ((compA == 1 && compB == 1) ? d22 : d12)
                            kVals[kPos] += wt * dInt * shA * sShN[b]
                        }
                    }

                    var idxFS = 0
                    for a in 0..<mF {
                        let compA = (fElem.activeUSlots[a] < 4) ? 0 : 1
                        let shA = fShN[a]
                        for b in 0..<mS {
                            let kPos = scFS[idxFS]
                            idxFS += 1
                            let compB = (sElem.activeUSlots[b] < 4) ? 0 : 1
                            let dInt = (compA == 0 && compB == 0) ? d11 : ((compA == 1 && compB == 1) ? d22 : d12)
                            kVals[kPos] -= wt * dInt * shA * sShN[b]
                        }
                    }
                }
            }
        }

        // 2. Continuum J2 substrate loop across all substrate elements
        for sEi in 0..<nSubElems {
            let sElem = subMesh.elements[sEi]
            let sn0 = sElem.nodes.0, sn1 = sElem.nodes.1, sn2 = sElem.nodes.2, sn3 = sElem.nodes.3
            let ws1 = (
                su1DOF[sn0] >= 0 ? uSub[su1DOF[sn0]] : 0.0,
                su1DOF[sn1] >= 0 ? uSub[su1DOF[sn1]] : 0.0,
                su1DOF[sn2] >= 0 ? uSub[su1DOF[sn2]] : 0.0,
                (sn3 >= 0 && su1DOF[sn3] >= 0) ? uSub[su1DOF[sn3]] : 0.0
            )
            let ws2 = (
                su2DOF[sn0] >= 0 ? uSub[su2DOF[sn0]] : 0.0,
                su2DOF[sn1] >= 0 ? uSub[su2DOF[sn1]] : 0.0,
                su2DOF[sn2] >= 0 ? uSub[su2DOF[sn2]] : 0.0,
                (sn3 >= 0 && su2DOF[sn3] >= 0) ? uSub[su2DOF[sn3]] : 0.0
            )
            let mS = sElem.activeUDOFs.count
            let scSS = table.scatterSS[sEi]
            let gpBase = sEi * sGPPerElem
            for gIdx in 0..<sElem.gaussPoints.count {
                let sGP = sElem.gaussPoints[gIdx]
                let sWT = sGP.weight
                let flatGP = gpBase + gIdx
                let baseS = subBaseStrainAtGP(elemIndex: sEi, gpIndex: gIdx)
                let ws1x = sGP.dNdx.0 * ws1.0 + sGP.dNdx.1 * ws1.1 + sGP.dNdx.2 * ws1.2 + sGP.dNdx.3 * ws1.3
                let ws1y = sGP.dNdy.0 * ws1.0 + sGP.dNdy.1 * ws1.1 + sGP.dNdy.2 * ws1.2 + sGP.dNdy.3 * ws1.3
                let ws2x = sGP.dNdx.0 * ws2.0 + sGP.dNdx.1 * ws2.1 + sGP.dNdx.2 * ws2.2 + sGP.dNdx.3 * ws2.3
                let ws2y = sGP.dNdy.0 * ws2.0 + sGP.dNdy.1 * ws2.1 + sGP.dNdy.2 * ws2.2 + sGP.dNdy.3 * ws2.3
                let evS = substrate.evaluate(
                    e11: mu * baseS.0 + ws1x, e22: mu * baseS.1 + ws2y, g12: mu * baseS.2 + ws1y + ws2x,
                    ep11Old: pHist?.ep11[flatGP] ?? 0.0,
                    ep22Old: pHist?.ep22[flatGP] ?? 0.0,
                    gp12Old: pHist?.gp12[flatGP] ?? 0.0,
                    pOld: pHist?.p[flatGP] ?? 0.0,
                    preconditionerFloor: preconditionerFloor
                )
                let ss11 = etaEff * evS.sig11
                let ss22 = etaEff * evS.sig22
                let ss12 = etaEff * evS.sig12
                let cEffS = evS.cAlg
                energyMech += sWT * etaEff * evS.energy

                Self.fillDispBasis(activeUSlots: sElem.activeUSlots, gp: sGP, shN: &sShN, b11: &sB11, b22: &sB22, bg12: &sBg12)
                for a in 0..<mS {
                    let dofA = nUf + sElem.activeUDOFs[a]
                    if sElem.activeUSlots[a] < 4 {
                        rU[dofA] += sWT * (ss11 * sB11[a] + ss12 * sBg12[a])
                    } else {
                        rU[dofA] += sWT * (ss22 * sB22[a] + ss12 * sBg12[a])
                    }
                }
                if needJac {
                    var idxSS = 0
                    for a in 0..<mS {
                        let cBa = cEffS.matVec(sB11[a], sB22[a], sBg12[a])
                        for b in a..<mS {
                            let kPos = scSS[idxSS]
                            idxSS += 1
                            kVals[kPos] += sWT * etaEff * (cBa.0 * sB11[b] + cBa.1 * sB22[b] + cBa.2 * sBg12[b])
                        }
                    }
                }
            }
        }
        let stiffness = needJac ? SparseSymmetricCSC(pattern: table.pattern, values: kVals) : SparseSymmetricCSC(pattern: table.pattern)
        return (rU, stiffness, energyMech)
    }

    /// On-demand assembly of the exact 5-DOF coupled tangent stiffness matrix (without preconditioner artificial floors)
    /// using cached O(1) scatter tables.
    public func assembleCoupledTangent(
        zFree: [Double],
        mu: Double,
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil
    ) -> SparseSymmetricCSC? {
        guard zFree.count == nFreeDOFs else { return nil }
        let fMesh = film.mesh
        let nf = nFilmDOFs
        let zFilm = Array(zFree[0..<nf])
        let filmSt = film.evalState(wFree: zFilm, mu: mu, needJac: true, substrateHistory: nil)
        guard filmSt.valid, case .sparse(let kFilm) = filmSt.stiffness else { return nil }

        let table = getOrBuildCoupledAssemblyTable()
        var kVals = [Double](repeating: 0.0, count: table.pattern.nnz)
        let filmToFull = table.filmToFull
        let kFilmVals = kFilm.values
        for p in 0..<filmToFull.count {
            kVals[filmToFull[p]] = kFilmVals[p]
        }

        let nElems = fMesh.elements.count
        let nSubElems = subMesh.elements.count
        let nFilmGP = film.mesh.totalGaussPoints
        let nSubGP = subMesh.totalGaussPoints
        let pHist = (substrate.isPlastic && subPlasticHistory?.count == nSubGP) ? subPlasticHistory : nil
        let iHist = (usesPlasticSubstrateHistory && intSlipHistory?.count == nFilmGP) ? intSlipHistory : nil
        let etaEff = substrate.thicknessRatio * subAreaRatio

        var fShN = [Double](repeating: 0.0, count: 8)
        var sB11 = [Double](repeating: 0.0, count: 8)
        var sB22 = [Double](repeating: 0.0, count: 8)
        var sBg12 = [Double](repeating: 0.0, count: 8)
        var sShN = [Double](repeating: 0.0, count: 8)

        let fu1DOF = fMesh.u1DOF
        let fu2DOF = fMesh.u2DOF
        let su1SubDOF = subMesh.u1SubDOF
        let su2SubDOF = subMesh.u2SubDOF
        let duGPs = fMesh.elemGPInterfaceDeltaU0

        let fGPPerElem = fMesh.gpPerElement
        let sGPPerElem = subMesh.gpPerElement
        // 1. Interface contribution over film elements
        for ei in 0..<nElems {
            let fElem = fMesh.elements[ei]
            let sEi = filmToSubElement[ei]
            let sElem = subMesh.elements[sEi]
            let n0 = fElem.nodes.0, n1 = fElem.nodes.1, n2 = fElem.nodes.2, n3 = fElem.nodes.3
            let sn0 = sElem.nodes.0, sn1 = sElem.nodes.1, sn2 = sElem.nodes.2, sn3 = sElem.nodes.3

            let wf1 = (
                fu1DOF[n0] >= 0 ? zFree[fu1DOF[n0]] : 0.0,
                fu1DOF[n1] >= 0 ? zFree[fu1DOF[n1]] : 0.0,
                fu1DOF[n2] >= 0 ? zFree[fu1DOF[n2]] : 0.0,
                (n3 >= 0 && fu1DOF[n3] >= 0) ? zFree[fu1DOF[n3]] : 0.0
            )
            let wf2 = (
                fu2DOF[n0] >= 0 ? zFree[fu2DOF[n0]] : 0.0,
                fu2DOF[n1] >= 0 ? zFree[fu2DOF[n1]] : 0.0,
                fu2DOF[n2] >= 0 ? zFree[fu2DOF[n2]] : 0.0,
                (n3 >= 0 && fu2DOF[n3] >= 0) ? zFree[fu2DOF[n3]] : 0.0
            )
            let ws1 = (
                su1SubDOF[sn0] >= 0 ? zFree[nf + su1SubDOF[sn0]] : 0.0,
                su1SubDOF[sn1] >= 0 ? zFree[nf + su1SubDOF[sn1]] : 0.0,
                su1SubDOF[sn2] >= 0 ? zFree[nf + su1SubDOF[sn2]] : 0.0,
                (sn3 >= 0 && su1SubDOF[sn3] >= 0) ? zFree[nf + su1SubDOF[sn3]] : 0.0
            )
            let ws2 = (
                su2SubDOF[sn0] >= 0 ? zFree[nf + su2SubDOF[sn0]] : 0.0,
                su2SubDOF[sn1] >= 0 ? zFree[nf + su2SubDOF[sn1]] : 0.0,
                su2SubDOF[sn2] >= 0 ? zFree[nf + su2SubDOF[sn2]] : 0.0,
                (sn3 >= 0 && su2SubDOF[sn3] >= 0) ? zFree[nf + su2SubDOF[sn3]] : 0.0
            )

            let mF = fElem.activeUDOFs.count
            let mS = sElem.activeUDOFs.count
            let scFF = table.scatterFF[ei]
            let scSS = table.scatterSS[sEi]
            let scFS = table.scatterFS[ei]
            let gpBase = ei * fGPPerElem

            for gIdx in 0..<fElem.gaussPoints.count {
                let gp = fElem.gaussPoints[gIdx]
                let sGP = sElem.gaussPoints[gIdx]
                let wt = gp.weight
                let flatGP = gpBase + gIdx

                let d11: Double, d12: Double, d22: Double
                if interfacePlasticity == .linearElastic {
                    d11 = kInt; d12 = 0.0; d22 = kInt
                } else {
                    let wf1V = gp.n.0 * wf1.0 + gp.n.1 * wf1.1 + gp.n.2 * wf1.2 + gp.n.3 * wf1.3
                    let wf2V = gp.n.0 * wf2.0 + gp.n.1 * wf2.1 + gp.n.2 * wf2.2 + gp.n.3 * wf2.3
                    let ws1V = sGP.n.0 * ws1.0 + sGP.n.1 * ws1.1 + sGP.n.2 * ws1.2 + sGP.n.3 * ws1.3
                    let ws2V = sGP.n.0 * ws2.0 + sGP.n.1 * ws2.1 + sGP.n.2 * ws2.2 + sGP.n.3 * ws2.3
                    let du0 = (duGPs != nil) ? duGPs![flatGP] : (0.0, 0.0)
                    let iRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                        w1: wf1V - ws1V + mu * du0.0, w2: wf2V - ws2V + mu * du0.1,
                        wp1: iHist?.wp1[flatGP] ?? 0.0,
                        wp2: iHist?.wp2[flatGP] ?? 0.0,
                        pOld: iHist?.p[flatGP] ?? 0.0,
                        kFound: kInt, tauY: interfaceYieldStress, hardH: interfaceHardeningH,
                        preconditionerFloor: false
                    )
                    d11 = iRes.d11; d12 = iRes.d12; d22 = iRes.d22
                }

                for a in 0..<mF {
                    let corner = fElem.activeUSlots[a] % 4
                    switch corner {
                    case 0: fShN[a] = gp.n.0
                    case 1: fShN[a] = gp.n.1
                    case 2: fShN[a] = gp.n.2
                    default: fShN[a] = gp.n.3
                    }
                }
                for a in 0..<mS {
                    let corner = sElem.activeUSlots[a] % 4
                    switch corner {
                    case 0: sShN[a] = sGP.n.0
                    case 1: sShN[a] = sGP.n.1
                    case 2: sShN[a] = sGP.n.2
                    default: sShN[a] = sGP.n.3
                    }
                }

                var idxFF = 0
                for a in 0..<mF {
                    let compA = (fElem.activeUSlots[a] < 4) ? 0 : 1
                    let shA = fShN[a]
                    for b in a..<mF {
                        let kPos = scFF[idxFF]
                        idxFF += 1
                        let compB = (fElem.activeUSlots[b] < 4) ? 0 : 1
                        let dInt = (compA == 0 && compB == 0) ? d11 : ((compA == 1 && compB == 1) ? d22 : d12)
                        kVals[kPos] += wt * dInt * shA * fShN[b]
                    }
                }

                var idxSS = 0
                for a in 0..<mS {
                    let compA = (sElem.activeUSlots[a] < 4) ? 0 : 1
                    let shA = sShN[a]
                    for b in a..<mS {
                        let kPos = scSS[idxSS]
                        idxSS += 1
                        let compB = (sElem.activeUSlots[b] < 4) ? 0 : 1
                        let dInt = (compA == 0 && compB == 0) ? d11 : ((compA == 1 && compB == 1) ? d22 : d12)
                        kVals[kPos] += wt * dInt * shA * sShN[b]
                    }
                }

                var idxFS = 0
                for a in 0..<mF {
                    let compA = (fElem.activeUSlots[a] < 4) ? 0 : 1
                    let shA = fShN[a]
                    for b in 0..<mS {
                        let kPos = scFS[idxFS]
                        idxFS += 1
                        let compB = (sElem.activeUSlots[b] < 4) ? 0 : 1
                        let dInt = (compA == 0 && compB == 0) ? d11 : ((compA == 1 && compB == 1) ? d22 : d12)
                        kVals[kPos] -= wt * dInt * shA * sShN[b]
                    }
                }
            }
        }

        // 2. Continuum substrate contribution over all substrate elements
        for sEi in 0..<nSubElems {
            let sElem = subMesh.elements[sEi]
            let sn0 = sElem.nodes.0, sn1 = sElem.nodes.1, sn2 = sElem.nodes.2, sn3 = sElem.nodes.3
            let ws1 = (
                su1SubDOF[sn0] >= 0 ? zFree[nf + su1SubDOF[sn0]] : 0.0,
                su1SubDOF[sn1] >= 0 ? zFree[nf + su1SubDOF[sn1]] : 0.0,
                su1SubDOF[sn2] >= 0 ? zFree[nf + su1SubDOF[sn2]] : 0.0,
                (sn3 >= 0 && su1SubDOF[sn3] >= 0) ? zFree[nf + su1SubDOF[sn3]] : 0.0
            )
            let ws2 = (
                su2SubDOF[sn0] >= 0 ? zFree[nf + su2SubDOF[sn0]] : 0.0,
                su2SubDOF[sn1] >= 0 ? zFree[nf + su2SubDOF[sn1]] : 0.0,
                su2SubDOF[sn2] >= 0 ? zFree[nf + su2SubDOF[sn2]] : 0.0,
                (sn3 >= 0 && su2SubDOF[sn3] >= 0) ? zFree[nf + su2SubDOF[sn3]] : 0.0
            )
            let mS = sElem.activeUDOFs.count
            let scSS = table.scatterSS[sEi]
            let gpBase = sEi * sGPPerElem
            for gIdx in 0..<sElem.gaussPoints.count {
                let sGP = sElem.gaussPoints[gIdx]
                let sWT = sGP.weight
                let flatGP = gpBase + gIdx
                let baseS = subBaseStrainAtGP(elemIndex: sEi, gpIndex: gIdx)
                let cEffS: Voigt3x3
                if !substrate.isPlastic {
                    cEffS = substrate.elasticVoigt
                } else {
                    let ws1x = sGP.dNdx.0 * ws1.0 + sGP.dNdx.1 * ws1.1 + sGP.dNdx.2 * ws1.2 + sGP.dNdx.3 * ws1.3
                    let ws1y = sGP.dNdy.0 * ws1.0 + sGP.dNdy.1 * ws1.1 + sGP.dNdy.2 * ws1.2 + sGP.dNdy.3 * ws1.3
                    let ws2x = sGP.dNdx.0 * ws2.0 + sGP.dNdx.1 * ws2.1 + sGP.dNdx.2 * ws2.2 + sGP.dNdx.3 * ws2.3
                    let ws2y = sGP.dNdy.0 * ws2.0 + sGP.dNdy.1 * ws2.1 + sGP.dNdy.2 * ws2.2 + sGP.dNdy.3 * ws2.3
                    cEffS = substrate.evaluate(
                        e11: mu * baseS.0 + ws1x, e22: mu * baseS.1 + ws2y, g12: mu * baseS.2 + ws1y + ws2x,
                        ep11Old: pHist?.ep11[flatGP] ?? 0.0,
                        ep22Old: pHist?.ep22[flatGP] ?? 0.0,
                        gp12Old: pHist?.gp12[flatGP] ?? 0.0,
                        pOld: pHist?.p[flatGP] ?? 0.0,
                        preconditionerFloor: false
                    ).cAlg
                }
                Self.fillDispBasis(activeUSlots: sElem.activeUSlots, gp: sGP, shN: &sShN, b11: &sB11, b22: &sB22, bg12: &sBg12)
                var idxSS = 0
                for a in 0..<mS {
                    let cBa = cEffS.matVec(sB11[a], sB22[a], sBg12[a])
                    for b in a..<mS {
                        let kPos = scSS[idxSS]
                        idxSS += 1
                        kVals[kPos] += sWT * etaEff * (cBa.0 * sB11[b] + cBa.1 * sB22[b] + cBa.2 * sBg12[b])
                    }
                }
            }
        }
        return SparseSymmetricCSC(pattern: table.pattern, values: kVals)
    }

    /// Detailed PDAS complementarity active-set mask for 5-DOF bilayer (only film damage `alpha` DOFs can be bound-active).
    public func computeCoupledActiveMaskDetailed(
        zFree: [Double],
        residual: [Double],
        stiffness: SparseSymmetricCSC,
        alphaLower: [Double],
        alphaUpper: Double = 1.0
    ) -> (fixedMask: [Bool], activeLower: [Bool], activeUpper: [Bool], maxFreeResidual: Double) {
        let nTot = nFreeDOFs
        var fixedMask = [Bool](repeating: false, count: nTot)
        var activeL = [Bool](repeating: false, count: nTot)
        var activeU = [Bool](repeating: false, count: nTot)
        var maxFreeRes = 0.0

        for i in 0..<nTot {
            let nd = (i < nFilmDOFs) ? film.mesh.coupledToAlphaNode[i] : -1
            if nd >= 0 {
                let cScale = 1.0 / max(1e-12, abs(stiffness.diagonal(i)))
                let dual = zFree[i] - cScale * residual[i]
                if dual <= alphaLower[nd] {
                    fixedMask[i] = true
                    activeL[i] = true
                } else if dual >= alphaUpper {
                    fixedMask[i] = true
                    activeU[i] = true
                } else {
                    maxFreeRes = max(maxFreeRes, abs(residual[i]))
                }
            } else {
                maxFreeRes = max(maxFreeRes, abs(residual[i]))
            }
        }
        return (fixedMask, activeL, activeU, maxFreeRes)
    }

    /// PDAS complementarity active-set mask for 5-DOF bilayer (only film damage `alpha` DOFs can be bound-active).
    public func computeCoupledActiveMask(
        zFree: [Double],
        residual: [Double],
        stiffness: SparseSymmetricCSC,
        alphaLower: [Double],
        alphaUpper: Double = 1.0
    ) -> [Bool] {
        computeCoupledActiveMaskDetailed(
            zFree: zFree, residual: residual, stiffness: stiffness,
            alphaLower: alphaLower, alphaUpper: alphaUpper
        ).fixedMask
    }

    /// Expand a nodal `alpha` perturbation vector onto the display grid `(nx+1) x (ny+1)` for 2D preview.
    public func extractAlphaDisplayGrid(_ nodalAlpha: [Double]) -> [Double] {
        film.extractAlphaDisplayGrid(nodalAlpha)
    }

    // MARK: - History Commit & Nodal Field Extraction

    public func commitHistory(
        zFree: [Double],
        mu: Double,
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory?
    ) -> (substrate: J2PlasticHistory2D, interface: SubstratePlasticHistory?) {
        let fMesh = film.mesh
        let nElems = fMesh.elements.count
        let nSubElems = subMesh.elements.count
        let nFilmGP = film.mesh.totalGaussPoints
        let nSubGP = subMesh.totalGaussPoints
        let commitSub = substrate.isPlastic && nSubElems > 0 && subPlasticHistory.count == nSubGP
        let commitInt = usesPlasticSubstrateHistory && nElems > 0
        guard zFree.count == nFreeDOFs, (commitSub || commitInt) else {
            return (subPlasticHistory, intSlipHistory)
        }
        var nextSub = subPlasticHistory
        let validIntOld = (intSlipHistory?.count == nFilmGP) ? intSlipHistory : nil
        var iOut = commitInt ? (validIntOld ?? makeZeroInterfaceSlipHistory()) : nil

        let fu1DOF = fMesh.u1DOF
        let fu2DOF = fMesh.u2DOF
        let su1SubDOF = subMesh.u1SubDOF
        let su2SubDOF = subMesh.u2SubDOF
        let sElems = subMesh.elements
        let fElems = fMesh.elements
        let subMat = substrate
        let nF = nFilmDOFs

        let fGPPerElem = fMesh.gpPerElement
        let sGPPerElem = subMesh.gpPerElement
        if commitSub {
            let oldEp11 = subPlasticHistory.ep11
            let oldEp22 = subPlasticHistory.ep22
            let oldGp12 = subPlasticHistory.gp12
            let oldP = subPlasticHistory.p
            let evalSubRange: @Sendable (Int, Int, UnsafeMutablePointer<Double>, UnsafeMutablePointer<Double>, UnsafeMutablePointer<Double>, UnsafeMutablePointer<Double>) -> Void = { start, end, pEp11, pEp22, pGp12, pP in
                for sEi in start..<end {
                    let sElem = sElems[sEi]
                    let sn0 = sElem.nodes.0, sn1 = sElem.nodes.1, sn2 = sElem.nodes.2, sn3 = sElem.nodes.3
                    let ws1_0 = su1SubDOF[sn0] >= 0 ? zFree[nF + su1SubDOF[sn0]] : 0.0
                    let ws1_1 = su1SubDOF[sn1] >= 0 ? zFree[nF + su1SubDOF[sn1]] : 0.0
                    let ws1_2 = su1SubDOF[sn2] >= 0 ? zFree[nF + su1SubDOF[sn2]] : 0.0
                    let ws1_3 = (sn3 >= 0 && su1SubDOF[sn3] >= 0) ? zFree[nF + su1SubDOF[sn3]] : 0.0
                    let ws2_0 = su2SubDOF[sn0] >= 0 ? zFree[nF + su2SubDOF[sn0]] : 0.0
                    let ws2_1 = su2SubDOF[sn1] >= 0 ? zFree[nF + su2SubDOF[sn1]] : 0.0
                    let ws2_2 = su2SubDOF[sn2] >= 0 ? zFree[nF + su2SubDOF[sn2]] : 0.0
                    let ws2_3 = (sn3 >= 0 && su2SubDOF[sn3] >= 0) ? zFree[nF + su2SubDOF[sn3]] : 0.0
                    let gpBase = sEi * sGPPerElem
                    for gIdx in 0..<sElem.gaussPoints.count {
                        let sGP = sElem.gaussPoints[gIdx]
                        let flatGP = gpBase + gIdx
                        let baseS = self.subBaseStrainAtGP(elemIndex: sEi, gpIndex: gIdx)
                        let ws1x = sGP.dNdx.0 * ws1_0 + sGP.dNdx.1 * ws1_1 + sGP.dNdx.2 * ws1_2 + sGP.dNdx.3 * ws1_3
                        let ws1y = sGP.dNdy.0 * ws1_0 + sGP.dNdy.1 * ws1_1 + sGP.dNdy.2 * ws1_2 + sGP.dNdy.3 * ws1_3
                        let ws2x = sGP.dNdx.0 * ws2_0 + sGP.dNdx.1 * ws2_1 + sGP.dNdx.2 * ws2_2 + sGP.dNdx.3 * ws2_3
                        let ws2y = sGP.dNdy.0 * ws2_0 + sGP.dNdy.1 * ws2_1 + sGP.dNdy.2 * ws2_2 + sGP.dNdy.3 * ws2_3
                        let evS = subMat.evaluate(
                            e11: mu * baseS.0 + ws1x, e22: mu * baseS.1 + ws2y, g12: mu * baseS.2 + ws1y + ws2x,
                            ep11Old: oldEp11[flatGP],
                            ep22Old: oldEp22[flatGP],
                            gp12Old: oldGp12[flatGP],
                            pOld: oldP[flatGP]
                        )
                        pEp11[flatGP] = evS.ep11New
                        pEp22[flatGP] = evS.ep22New
                        pGp12[flatGP] = evS.gp12New
                        pP[flatGP] = evS.pNew
                    }
                }
            }
            let nSubChunks = (nSubElems >= 512) ? min(max(2, ProcessInfo.processInfo.activeProcessorCount), max(2, nSubElems / 128)) : 1
            nextSub.ep11.withUnsafeMutableBufferPointer { ep11B in
                nextSub.ep22.withUnsafeMutableBufferPointer { ep22B in
                    nextSub.gp12.withUnsafeMutableBufferPointer { gp12B in
                        nextSub.p.withUnsafeMutableBufferPointer { pB in
                            nonisolated(unsafe) let p11 = ep11B.baseAddress!
                            nonisolated(unsafe) let p22 = ep22B.baseAddress!
                            nonisolated(unsafe) let p12 = gp12B.baseAddress!
                            nonisolated(unsafe) let pp = pB.baseAddress!
                            if nSubChunks == 1 {
                                evalSubRange(0, nSubElems, p11, p22, p12, pp)
                            } else {
                                let cs = (nSubElems + nSubChunks - 1) / nSubChunks
                                DispatchQueue.concurrentPerform(iterations: nSubChunks) { c in
                                    let s = c * cs
                                    let e = min(nSubElems, s + cs)
                                    if s < e { evalSubRange(s, e, p11, p22, p12, pp) }
                                }
                            }
                        }
                    }
                }
            }
        }

        if commitInt, var iVal = iOut {
            let oldWp1 = validIntOld?.wp1 ?? []
            let oldWp2 = validIntOld?.wp2 ?? []
            let oldP = validIntOld?.p ?? []
            let hasOld = (validIntOld != nil)
            let duGPs = fMesh.elemGPInterfaceDeltaU0
            let fToS = self.filmToSubElement
            let kI = self.kInt
            let intTauY = self.interfaceYieldStress
            let intHardH = self.interfaceHardeningH
            let evalIntRange: @Sendable (Int, Int, UnsafeMutablePointer<Double>, UnsafeMutablePointer<Double>, UnsafeMutablePointer<Double>) -> Void = { start, end, pW1, pW2, pP in
                for ei in start..<end {
                    let elem = fElems[ei]
                    let sElem = sElems[fToS[ei]]
                    let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
                    let sn0 = sElem.nodes.0, sn1 = sElem.nodes.1, sn2 = sElem.nodes.2, sn3 = sElem.nodes.3
                    let wf1_0 = fu1DOF[n0] >= 0 ? zFree[fu1DOF[n0]] : 0.0
                    let wf1_1 = fu1DOF[n1] >= 0 ? zFree[fu1DOF[n1]] : 0.0
                    let wf1_2 = fu1DOF[n2] >= 0 ? zFree[fu1DOF[n2]] : 0.0
                    let wf1_3 = (n3 >= 0 && fu1DOF[n3] >= 0) ? zFree[fu1DOF[n3]] : 0.0
                    let wf2_0 = fu2DOF[n0] >= 0 ? zFree[fu2DOF[n0]] : 0.0
                    let wf2_1 = fu2DOF[n1] >= 0 ? zFree[fu2DOF[n1]] : 0.0
                    let wf2_2 = fu2DOF[n2] >= 0 ? zFree[fu2DOF[n2]] : 0.0
                    let wf2_3 = (n3 >= 0 && fu2DOF[n3] >= 0) ? zFree[fu2DOF[n3]] : 0.0
                    let ws1_0 = su1SubDOF[sn0] >= 0 ? zFree[nF + su1SubDOF[sn0]] : 0.0
                    let ws1_1 = su1SubDOF[sn1] >= 0 ? zFree[nF + su1SubDOF[sn1]] : 0.0
                    let ws1_2 = su1SubDOF[sn2] >= 0 ? zFree[nF + su1SubDOF[sn2]] : 0.0
                    let ws1_3 = (sn3 >= 0 && su1SubDOF[sn3] >= 0) ? zFree[nF + su1SubDOF[sn3]] : 0.0
                    let ws2_0 = su2SubDOF[sn0] >= 0 ? zFree[nF + su2SubDOF[sn0]] : 0.0
                    let ws2_1 = su2SubDOF[sn1] >= 0 ? zFree[nF + su2SubDOF[sn1]] : 0.0
                    let ws2_2 = su2SubDOF[sn2] >= 0 ? zFree[nF + su2SubDOF[sn2]] : 0.0
                    let ws2_3 = (sn3 >= 0 && su2SubDOF[sn3] >= 0) ? zFree[nF + su2SubDOF[sn3]] : 0.0
                    let gpBase = ei * fGPPerElem
                    for gIdx in 0..<elem.gaussPoints.count {
                        let gp = elem.gaussPoints[gIdx]
                        let sGP = sElem.gaussPoints[gIdx]
                        let flatGP = gpBase + gIdx
                        let wf1Val = gp.n.0 * wf1_0 + gp.n.1 * wf1_1 + gp.n.2 * wf1_2 + gp.n.3 * wf1_3
                        let wf2Val = gp.n.0 * wf2_0 + gp.n.1 * wf2_1 + gp.n.2 * wf2_2 + gp.n.3 * wf2_3
                        let ws1Val = sGP.n.0 * ws1_0 + sGP.n.1 * ws1_1 + sGP.n.2 * ws1_2 + sGP.n.3 * ws1_3
                        let ws2Val = sGP.n.0 * ws2_0 + sGP.n.1 * ws2_1 + sGP.n.2 * ws2_2 + sGP.n.3 * ws2_3
                        let du0 = (duGPs != nil) ? duGPs![flatGP] : (0.0, 0.0)
                        let iRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                            w1: wf1Val - ws1Val + mu * du0.0, w2: wf2Val - ws2Val + mu * du0.1,
                            wp1: hasOld ? oldWp1[flatGP] : 0.0,
                            wp2: hasOld ? oldWp2[flatGP] : 0.0,
                            pOld: hasOld ? oldP[flatGP] : 0.0,
                            kFound: kI, tauY: intTauY, hardH: intHardH
                        )
                        pW1[flatGP] = iRes.wp1New
                        pW2[flatGP] = iRes.wp2New
                        pP[flatGP] = iRes.pNew
                    }
                }
            }
            let nIntChunks = (nElems >= 512) ? min(max(2, ProcessInfo.processInfo.activeProcessorCount), max(2, nElems / 128)) : 1
            iVal.wp1.withUnsafeMutableBufferPointer { w1B in
                iVal.wp2.withUnsafeMutableBufferPointer { w2B in
                    iVal.p.withUnsafeMutableBufferPointer { pB in
                        nonisolated(unsafe) let pw1 = w1B.baseAddress!
                        nonisolated(unsafe) let pw2 = w2B.baseAddress!
                        nonisolated(unsafe) let pp = pB.baseAddress!
                        if nIntChunks == 1 {
                            evalIntRange(0, nElems, pw1, pw2, pp)
                        } else {
                            let cs = (nElems + nIntChunks - 1) / nIntChunks
                            DispatchQueue.concurrentPerform(iterations: nIntChunks) { c in
                                let s = c * cs
                                let e = min(nElems, s + cs)
                                if s < e { evalIntRange(s, e, pw1, pw2, pp) }
                            }
                        }
                    }
                }
            }
            iOut = iVal
        }
        return (nextSub, iOut ?? intSlipHistory)
    }

    /// Compute substrate fields across ALL substrate elements on `subMesh.nNodes` (for continuous overlays).
    public func continuousSubstrateFields(
        zFree: [Double],
        mu: Double,
        subPlasticHistory: J2PlasticHistory2D?
    ) -> (plasticStrain: [Double], vonMises: [Double], u1: [Double], u2: [Double], w1: [Double], w2: [Double]) {
        let sNodes = subMesh.nNodes
        let sElems = subMesh.elements.count
        var pSum = [Double](repeating: 0.0, count: sNodes)
        var vmSum = [Double](repeating: 0.0, count: sNodes)
        var cnt = [Double](repeating: 0.0, count: sNodes)
        var w1S = [Double](repeating: 0.0, count: sNodes)
        var w2S = [Double](repeating: 0.0, count: sNodes)
        var u1S = [Double](repeating: 0.0, count: sNodes)
        var u2S = [Double](repeating: 0.0, count: sNodes)

        let su1SubDOF = subMesh.u1SubDOF
        let su2SubDOF = subMesh.u2SubDOF
        let hasZ = zFree.count == nFreeDOFs
        let xc = subMesh.xMin + 0.5 * subMesh.lx
        let yc = subMesh.yMin + 0.5 * subMesh.ly
        let eBar11 = mu * film.e0_11, eBar22 = mu * film.e0_22, eBar12 = 0.5 * mu * film.e0_g12
        for nd in 0..<sNodes {
            let ws1 = (hasZ && su1SubDOF[nd] >= 0) ? zFree[nFilmDOFs + su1SubDOF[nd]] : 0.0
            let ws2 = (hasZ && su2SubDOF[nd] >= 0) ? zFree[nFilmDOFs + su2SubDOF[nd]] : 0.0
            w1S[nd] = ws1; w2S[nd] = ws2
            if let l1 = subMesh.u0_1, let l2 = subMesh.u0_2 {
                u1S[nd] = mu * l1[nd] + ws1
                u2S[nd] = mu * l2[nd] + ws2
            } else {
                let dx = subMesh.nodeX[nd] - xc, dy = subMesh.nodeY[nd] - yc
                u1S[nd] = eBar11 * dx + eBar12 * dy + ws1
                u2S[nd] = eBar12 * dx + eBar22 * dy + ws2
            }
        }

        let sGPPerElem = subMesh.gpPerElement
        let invSGP = 1.0 / Double(sGPPerElem)
        let pHist = (substrate.isPlastic && subPlasticHistory?.count == subMesh.totalGaussPoints) ? subPlasticHistory : nil
        for sEi in 0..<sElems {
            let sElem = subMesh.elements[sEi]
            let sn0 = sElem.nodes.0, sn1 = sElem.nodes.1, sn2 = sElem.nodes.2, sn3 = sElem.nodes.3
            let ws1_0 = w1S[sn0], ws1_1 = w1S[sn1], ws1_2 = w1S[sn2], ws1_3 = sn3 >= 0 ? w1S[sn3] : 0.0
            let ws2_0 = w2S[sn0], ws2_1 = w2S[sn1], ws2_2 = w2S[sn2], ws2_3 = sn3 >= 0 ? w2S[sn3] : 0.0
            var pEl = 0.0, vmEl = 0.0
            let gpBase = sEi * sGPPerElem
            for gIdx in 0..<sGPPerElem {
                let sGP = sElem.gaussPoints[gIdx]
                let flatGP = gpBase + gIdx
                let baseS = subBaseStrainAtGP(elemIndex: sEi, gpIndex: gIdx)
                let ws1x = sGP.dNdx.0 * ws1_0 + sGP.dNdx.1 * ws1_1 + sGP.dNdx.2 * ws1_2 + sGP.dNdx.3 * ws1_3
                let ws1y = sGP.dNdy.0 * ws1_0 + sGP.dNdy.1 * ws1_1 + sGP.dNdy.2 * ws1_2 + sGP.dNdy.3 * ws1_3
                let ws2x = sGP.dNdx.0 * ws2_0 + sGP.dNdx.1 * ws2_1 + sGP.dNdx.2 * ws2_2 + sGP.dNdx.3 * ws2_3
                let ws2y = sGP.dNdy.0 * ws2_0 + sGP.dNdy.1 * ws2_1 + sGP.dNdy.2 * ws2_2 + sGP.dNdy.3 * ws2_3
                let evS = substrate.evaluate(
                    e11: mu * baseS.0 + ws1x, e22: mu * baseS.1 + ws2y, g12: mu * baseS.2 + ws1y + ws2x,
                    ep11Old: pHist?.ep11[flatGP] ?? 0.0,
                    ep22Old: pHist?.ep22[flatGP] ?? 0.0,
                    gp12Old: pHist?.gp12[flatGP] ?? 0.0,
                    pOld: pHist?.p[flatGP] ?? 0.0
                )
                pEl += invSGP * evS.pNew
                vmEl += invSGP * evS.vonMises
            }
            pSum[sn0] += pEl; pSum[sn1] += pEl; pSum[sn2] += pEl
            vmSum[sn0] += vmEl; vmSum[sn1] += vmEl; vmSum[sn2] += vmEl
            cnt[sn0] += 1.0; cnt[sn1] += 1.0; cnt[sn2] += 1.0
            if sn3 >= 0 {
                pSum[sn3] += pEl; vmSum[sn3] += vmEl; cnt[sn3] += 1.0
            }
        }
        var pOut = [Double](repeating: 0.0, count: sNodes)
        var vmOut = [Double](repeating: 0.0, count: sNodes)
        for nd in 0..<sNodes {
            let inv = 1.0 / max(1.0, cnt[nd])
            pOut[nd] = pSum[nd] * inv
            vmOut[nd] = vmSum[nd] * inv
        }
        return (pOut, vmOut, u1S, u2S, w1S, w2S)
    }

    /// Compute compact nodal fields `(slip?, plasticStrain?, vonMises)` on film unique nodes (`count == film.mesh.nNodes`).
    public func nodalSubstrateFields(
        zFree: [Double],
        mu: Double,
        subPlasticHistory: J2PlasticHistory2D?,
        intSlipHistory: SubstratePlasticHistory?
    ) -> (slip: [Float]?, plasticStrain: [Float]?, vonMises: [Float]) {
        let fMesh = film.mesh
        let nNodes = fMesh.nNodes
        let nElems = fMesh.elements.count
        let wantPlastic = substrate.isPlastic
        let wantSlip = hasNonlinearSubstrate
        guard zFree.count == nFreeDOFs else {
            return (nil, wantPlastic ? [Float](repeating: 0.0, count: nNodes) : nil, [Float](repeating: 0.0, count: nNodes))
        }

        let fu1DOF = fMesh.u1DOF
        let fu2DOF = fMesh.u2DOF
        let su1SubDOF = subMesh.u1SubDOF
        let su2SubDOF = subMesh.u2SubDOF

        let fGPPerElem = fMesh.gpPerElement
        let sGPPerElem = subMesh.gpPerElement
        let invFGP = 1.0 / Double(fGPPerElem)
        let pHist = (wantPlastic && subPlasticHistory?.count == subMesh.totalGaussPoints) ? subPlasticHistory : nil
        let iHist = (usesPlasticSubstrateHistory && intSlipHistory?.count == fMesh.totalGaussPoints) ? intSlipHistory : nil
        let duGPs = fMesh.elemGPInterfaceDeltaU0

        let fElems = fMesh.elements
        let sElems = subMesh.elements
        let fToS = self.filmToSubElement
        let subMat = substrate
        let nF = nFilmDOFs
        let kI = kInt
        let intTauY = interfaceYieldStress
        let intHardH = interfaceHardeningH
        let pOffset = 2 * nNodes
        let sOffset = pOffset + (wantPlastic ? nNodes : 0)
        let stride = sOffset + (wantSlip ? nNodes : 0)

        let accumRange: @Sendable (Int, Int, UnsafeMutablePointer<Double>) -> Void = { start, end, buf in
            let vmBase = buf
            let cntBase = buf + nNodes
            let pBase = wantPlastic ? (buf + pOffset) : buf
            let sBase = wantSlip ? (buf + sOffset) : buf
            for ei in start..<end {
                let elem = fElems[ei]
                let sEi = fToS[ei]
                let sElem = sElems[sEi]
                let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
                let sn0 = sElem.nodes.0, sn1 = sElem.nodes.1, sn2 = sElem.nodes.2, sn3 = sElem.nodes.3

                let wf1_0 = fu1DOF[n0] >= 0 ? zFree[fu1DOF[n0]] : 0.0
                let wf1_1 = fu1DOF[n1] >= 0 ? zFree[fu1DOF[n1]] : 0.0
                let wf1_2 = fu1DOF[n2] >= 0 ? zFree[fu1DOF[n2]] : 0.0
                let wf1_3 = (n3 >= 0 && fu1DOF[n3] >= 0) ? zFree[fu1DOF[n3]] : 0.0
                let wf2_0 = fu2DOF[n0] >= 0 ? zFree[fu2DOF[n0]] : 0.0
                let wf2_1 = fu2DOF[n1] >= 0 ? zFree[fu2DOF[n1]] : 0.0
                let wf2_2 = fu2DOF[n2] >= 0 ? zFree[fu2DOF[n2]] : 0.0
                let wf2_3 = (n3 >= 0 && fu2DOF[n3] >= 0) ? zFree[fu2DOF[n3]] : 0.0

                let ws1_0 = su1SubDOF[sn0] >= 0 ? zFree[nF + su1SubDOF[sn0]] : 0.0
                let ws1_1 = su1SubDOF[sn1] >= 0 ? zFree[nF + su1SubDOF[sn1]] : 0.0
                let ws1_2 = su1SubDOF[sn2] >= 0 ? zFree[nF + su1SubDOF[sn2]] : 0.0
                let ws1_3 = (sn3 >= 0 && su1SubDOF[sn3] >= 0) ? zFree[nF + su1SubDOF[sn3]] : 0.0
                let ws2_0 = su2SubDOF[sn0] >= 0 ? zFree[nF + su2SubDOF[sn0]] : 0.0
                let ws2_1 = su2SubDOF[sn1] >= 0 ? zFree[nF + su2SubDOF[sn1]] : 0.0
                let ws2_2 = su2SubDOF[sn2] >= 0 ? zFree[nF + su2SubDOF[sn2]] : 0.0
                let ws2_3 = (sn3 >= 0 && su2SubDOF[sn3] >= 0) ? zFree[nF + su2SubDOF[sn3]] : 0.0

                let fGpBase = ei * fGPPerElem
                let sGpBase = sEi * sGPPerElem
                var pElem = 0.0, vmElem = 0.0, sElemVal = 0.0
                for gIdx in 0..<fGPPerElem {
                    let gp = elem.gaussPoints[gIdx]
                    let sGP = sElem.gaussPoints[gIdx]
                    let fFlatGP = fGpBase + gIdx
                    let sFlatGP = sGpBase + gIdx
                    let baseS = self.subBaseStrainAtGP(elemIndex: sEi, gpIndex: gIdx)

                    let ws1x = sGP.dNdx.0 * ws1_0 + sGP.dNdx.1 * ws1_1 + sGP.dNdx.2 * ws1_2 + sGP.dNdx.3 * ws1_3
                    let ws1y = sGP.dNdy.0 * ws1_0 + sGP.dNdy.1 * ws1_1 + sGP.dNdy.2 * ws1_2 + sGP.dNdy.3 * ws1_3
                    let ws2x = sGP.dNdx.0 * ws2_0 + sGP.dNdx.1 * ws2_1 + sGP.dNdx.2 * ws2_2 + sGP.dNdx.3 * ws2_3
                    let ws2y = sGP.dNdy.0 * ws2_0 + sGP.dNdy.1 * ws2_1 + sGP.dNdy.2 * ws2_2 + sGP.dNdy.3 * ws2_3

                    let evS = subMat.evaluate(
                        e11: mu * baseS.0 + ws1x, e22: mu * baseS.1 + ws2y, g12: mu * baseS.2 + ws1y + ws2x,
                        ep11Old: pHist?.ep11[sFlatGP] ?? 0.0,
                        ep22Old: pHist?.ep22[sFlatGP] ?? 0.0,
                        gp12Old: pHist?.gp12[sFlatGP] ?? 0.0,
                        pOld: pHist?.p[sFlatGP] ?? 0.0
                    )
                    if wantPlastic { pElem += invFGP * evS.pNew }
                    vmElem += invFGP * evS.vonMises

                    if wantSlip {
                        let wf1Val = gp.n.0 * wf1_0 + gp.n.1 * wf1_1 + gp.n.2 * wf1_2 + gp.n.3 * wf1_3
                        let wf2Val = gp.n.0 * wf2_0 + gp.n.1 * wf2_1 + gp.n.2 * wf2_2 + gp.n.3 * wf2_3
                        let ws1Val = sGP.n.0 * ws1_0 + sGP.n.1 * ws1_1 + sGP.n.2 * ws1_2 + sGP.n.3 * ws1_3
                        let ws2Val = sGP.n.0 * ws2_0 + sGP.n.1 * ws2_1 + sGP.n.2 * ws2_2 + sGP.n.3 * ws2_3
                        let du0 = (duGPs != nil) ? duGPs![fFlatGP] : (0.0, 0.0)
                        let iRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                            w1: wf1Val - ws1Val + mu * du0.0, w2: wf2Val - ws2Val + mu * du0.1,
                            wp1: iHist?.wp1[fFlatGP] ?? 0.0,
                            wp2: iHist?.wp2[fFlatGP] ?? 0.0,
                            pOld: iHist?.p[fFlatGP] ?? 0.0,
                            kFound: kI, tauY: intTauY, hardH: intHardH
                        )
                        sElemVal += invFGP * iRes.pNew
                    }
                }
                if wantPlastic {
                    pBase[n0] += pElem; pBase[n1] += pElem; pBase[n2] += pElem
                    if n3 >= 0 { pBase[n3] += pElem }
                }
                vmBase[n0] += vmElem; vmBase[n1] += vmElem; vmBase[n2] += vmElem
                if n3 >= 0 { vmBase[n3] += vmElem }
                if wantSlip {
                    sBase[n0] += sElemVal; sBase[n1] += sElemVal; sBase[n2] += sElemVal
                    if n3 >= 0 { sBase[n3] += sElemVal }
                }
                cntBase[n0] += 1.0; cntBase[n1] += 1.0; cntBase[n2] += 1.0
                if n3 >= 0 { cntBase[n3] += 1.0 }
            }
        }

        let nChunks = (nElems >= 512) ? min(max(2, ProcessInfo.processInfo.activeProcessorCount), max(2, nElems / 128)) : 1
        var pOut = wantPlastic ? [Float](repeating: 0.0, count: nNodes) : []
        var vmOut = [Float](repeating: 0.0, count: nNodes)
        var sOut = wantSlip ? [Float](repeating: 0.0, count: nNodes) : []

        gradScratchPool.withScratch(count: nChunks * stride) { scratchPtr in
            nonisolated(unsafe) let sPtr = scratchPtr
            if nChunks == 1 {
                vDSP_vclrD(sPtr, 1, vDSP_Length(stride))
                accumRange(0, nElems, sPtr)
                let vmBase = sPtr
                let cntBase = sPtr + nNodes
                let pBase = sPtr + pOffset
                let sBase = sPtr + sOffset
                for nd in 0..<nNodes {
                    let invC = 1.0 / max(1.0, cntBase[nd])
                    if wantPlastic { pOut[nd] = Float(pBase[nd] * invC) }
                    vmOut[nd] = Float(vmBase[nd] * invC)
                    if wantSlip { sOut[nd] = Float(sBase[nd] * invC) }
                }
            } else {
                let cs = (nElems + nChunks - 1) / nChunks
                DispatchQueue.concurrentPerform(iterations: nChunks) { c in
                    let s = c * cs
                    let e = min(nElems, s + cs)
                    let out = sPtr + c * stride
                    vDSP_vclrD(out, 1, vDSP_Length(stride))
                    if s < e { accumRange(s, e, out) }
                }
                for nd in 0..<nNodes {
                    var vmSum = 0.0, cnt = 0.0, pSum = 0.0, sSum = 0.0
                    for c in 0..<nChunks {
                        let baseC = sPtr + c * stride
                        vmSum += baseC[nd]
                        cnt += baseC[nNodes + nd]
                        if wantPlastic { pSum += baseC[pOffset + nd] }
                        if wantSlip { sSum += baseC[sOffset + nd] }
                    }
                    let invC = 1.0 / max(1.0, cnt)
                    if wantPlastic { pOut[nd] = Float(pSum * invC) }
                    vmOut[nd] = Float(vmSum * invC)
                    if wantSlip { sOut[nd] = Float(sSum * invC) }
                }
            }
        }
        return (wantSlip ? sOut : nil, wantPlastic ? pOut : nil, vmOut)
    }

    public func homogeneousEnergy(mu: Double) -> Double {
        let evS = substrate.evaluate(
            e11: mu * film.e0_11, e22: mu * film.e0_22, g12: mu * film.e0_g12,
            ep11Old: 0.0, ep22Old: 0.0, gp12Old: 0.0, pOld: 0.0
        )
        return film.homogeneousEnergy(mu: mu) + substrate.thicknessRatio * subAreaRatio * evS.energy
    }

    public func stateExtra(from eval: BilayerGradientEval, zFree: [Double], mu: Double) -> StateExtra {
        let fMesh = film.mesh
        let eHom = homogeneousEnergy(mu: mu)
        var maxA = -Double.infinity
        var minA = Double.infinity
        var meanA = 0.0
        if zFree.count >= nFilmDOFs {
            for nd in 0..<fMesh.nNodes {
                let a = zFree[fMesh.alphaNodeToCoupled[nd]]
                if a > maxA { maxA = a }
                if a < minA { minA = a }
                meanA += a * fMesh.nodalAreaWeights[nd]
            }
        } else {
            maxA = 0.0; minA = 0.0
        }
        let midNode = fMesh.probeMidNode
        let leftNode = fMesh.probeLeftNode
        let rightNode = fMesh.probeRightNode
        let fLeft = zFree.count >= nFilmDOFs ? zFree[fMesh.alphaNodeToCoupled[leftNode]] : 0.0
        let fRight = zFree.count >= nFilmDOFs ? zFree[fMesh.alphaNodeToCoupled[rightNode]] : 0.0
        let fMid = zFree.count >= nFilmDOFs ? zFree[fMesh.alphaNodeToCoupled[midNode]] : 0.0

        return StateExtra(
            eHom: eHom,
            dE: eval.energy - eHom,
            maxField: maxA.isFinite ? maxA : 0.0,
            minField: minA.isFinite ? minA : 0.0,
            phiL1: meanA,
            normL2: sqrt(max(0.0, eval.normW2)),
            fieldLeft: fLeft,
            fieldRight: fRight,
            fieldMid: fMid,
            lam: 1.0,
            p: mu,
            deviceForceP: eval.force,
            betaS: .nan,
            nuS: .nan,
            transverseNormL2: 0.0,
            maxDamage: maxA.isFinite ? maxA : 0.0,
            crackLength: eval.geomCrackDensity * fMesh.area,
            elasticEnergy: eval.elasticEnergy + eval.substrateEnergy + eval.interfaceEnergy,
            fractureEnergy: eval.fractureEnergy,
            filmStress: eval.filmStress,
            intactStress11: eval.intactStress11,
            intactStress22: eval.intactStress22,
            intactVonMises: eval.intactVonMises,
            intactStress11Std: eval.intactStress11Std,
            intactStress22Std: eval.intactStress22Std,
            intactVonMisesStd: eval.intactVonMisesStd,
            intactAreaFraction: eval.intactAreaFraction
        )
    }

    // MARK: - 2D Field Snapshot for Metal FEM Renderer

    public func spatialSnapshot(wFree zFree: [Double], mu: Double) -> SpatialSnapshot {
        .field2D(fieldSnapshot2D(zFree: zFree, mu: mu, nodalSubstrateSlip: nil, nodalSubstratePlasticStrain: nil, nodalSubstrateVonMises: nil))
    }

    public func fieldSnapshot2D(
        zFree: [Double],
        mu: Double,
        nodalSubstrateSlip: [Float]? = nil,
        nodalSubstratePlasticStrain: [Float]? = nil,
        nodalSubstrateVonMises: [Float]? = nil
    ) -> FieldSnapshot2D {
        fieldSnapshot2D(
            zFree: zFree,
            mu: mu,
            nodalSubstrateSlip: nodalSubstrateSlip,
            nodalSubstratePlasticStrain: nodalSubstratePlasticStrain,
            nodalSubstrateVonMises: nodalSubstrateVonMises,
            subPlasticHistory: nil
        )
    }

    public func fieldSnapshot2D(
        zFree: [Double],
        mu: Double,
        nodalSubstrateSlip: [Float]? = nil,
        nodalSubstratePlasticStrain: [Float]? = nil,
        nodalSubstrateVonMises: [Float]? = nil,
        subPlasticHistory: J2PlasticHistory2D?
    ) -> FieldSnapshot2D {
        let zF: [Double] = (zFree.count >= nFilmDOFs) ? Array(zFree[0..<nFilmDOFs]) : film.homogeneousState(mu: mu)
        let base = film.fieldSnapshot2D(zFree: zF, mu: mu, nodalSubstrateSlip: nil)

        let fMesh = film.mesh
        let wantPlastic = substrate.isPlastic
        let resolvedFields: (slip: [Float]?, plasticStrain: [Float]?, vonMises: [Float])?
        if (wantPlastic && nodalSubstratePlasticStrain == nil) || nodalSubstrateVonMises == nil || (hasNonlinearSubstrate && nodalSubstrateSlip == nil) {
            resolvedFields = nodalSubstrateFields(zFree: zFree, mu: mu, subPlasticHistory: subPlasticHistory, intSlipHistory: nil)
        } else {
            resolvedFields = nil
        }

        let pSubNodes = wantPlastic ? (nodalSubstratePlasticStrain ?? resolvedFields?.plasticStrain) : nil
        let vmSubNodes = nodalSubstrateVonMises ?? resolvedFields!.vonMises
        let slipNodes = nodalSubstrateSlip ?? resolvedFields?.slip

        let hasPatternedSub = (subMesh.elements.count != fMesh.elements.count || fMesh.nNodes != subMesh.nNodes || !subMesh.isStructured)
        let subOverlay: UnstructuredSubstrateSnapshot2D?
        if hasPatternedSub {
            let cs = continuousSubstrateFields(zFree: zFree, mu: mu, subPlasticHistory: subPlasticHistory)
            var overlayP = cs.plasticStrain
            if subPlasticHistory == nil && wantPlastic,
               let pFilm = pSubNodes, pFilm.count == fMesh.nNodes {
                // Preserve committed history plastic strain on substrate nodes covered by film elements
                // when re-evaluating snapshot from saved BranchPoint arrays without full J2PlasticHistory2D.
                let sCount = subMesh.nNodes
                var pCov = [Double](repeating: 0.0, count: sCount)
                var covCnt = [Double](repeating: 0.0, count: sCount)
                let invNPE = 1.0 / Double(fMesh.nodesPerElement)
                for ei in 0..<fMesh.elements.count {
                    let sEi = filmToSubElement[ei]
                    guard sEi >= 0 && sEi < subMesh.elements.count else { continue }
                    let fNd = fMesh.elements[ei].nodes
                    let fP3 = fNd.3 >= 0 ? Double(pFilm[fNd.3]) : 0.0
                    let avgP = invNPE * (Double(pFilm[fNd.0]) + Double(pFilm[fNd.1]) + Double(pFilm[fNd.2]) + fP3)
                    let sNd = subMesh.elements[sEi].nodes
                    pCov[sNd.0] += avgP; covCnt[sNd.0] += 1.0
                    pCov[sNd.1] += avgP; covCnt[sNd.1] += 1.0
                    pCov[sNd.2] += avgP; covCnt[sNd.2] += 1.0
                    if sNd.3 >= 0 { pCov[sNd.3] += avgP; covCnt[sNd.3] += 1.0 }
                }
                for sNd in 0..<sCount where covCnt[sNd] > 0.0 {
                    overlayP[sNd] = max(overlayP[sNd], pCov[sNd] / covCnt[sNd])
                }
            }
            let dispX = subMesh.displayVertexX ?? subMesh.nodeX
            let dispY = subMesh.displayVertexY ?? subMesh.nodeY
            let dispW1 = subMesh.mapNodalToDisplay(cs.w1)
            let dispW2 = subMesh.mapNodalToDisplay(cs.w2)
            let dispU1: [Double]
            let dispU2: [Double]
            if subMesh.hasPeriodicBC && subMesh.u0_1 == nil {
                let xcSub = subMesh.xMin + 0.5 * subMesh.lx
                let ycSub = subMesh.yMin + 0.5 * subMesh.ly
                let eBar11 = mu * film.e0_11
                let eBar22 = mu * film.e0_22
                let eBar12 = 0.5 * mu * film.e0_g12
                var du1 = [Double](repeating: 0.0, count: dispX.count)
                var du2 = [Double](repeating: 0.0, count: dispX.count)
                for vi in 0..<dispX.count {
                    let dx = dispX[vi] - xcSub
                    let dy = dispY[vi] - ycSub
                    du1[vi] = eBar11 * dx + eBar12 * dy + dispW1[vi]
                    du2[vi] = eBar12 * dx + eBar22 * dy + dispW2[vi]
                }
                dispU1 = du1
                dispU2 = du2
            } else {
                dispU1 = subMesh.mapNodalToDisplay(cs.u1)
                dispU2 = subMesh.mapNodalToDisplay(cs.u2)
            }
            subOverlay = UnstructuredSubstrateSnapshot2D(
                vertexX: dispX,
                vertexY: dispY,
                quadIndices: subMesh.isTriangular ? [] : subMesh.quadIndices,
                triIndices: subMesh.triIndices,
                boundaryEdges: subMesh.boundaryEdges,
                u1: dispU1,
                u2: dispU2,
                w1: dispW1,
                w2: dispW2,
                plasticStrain: subMesh.mapNodalToDisplay(overlayP),
                vonMises: subMesh.mapNodalToDisplay(cs.vonMises),
                xMin: subMesh.xMin,
                yMin: subMesh.yMin,
                lx: subMesh.lx,
                ly: subMesh.ly
            )
        } else {
            subOverlay = nil
        }

        if !fMesh.isStructured {
            return FieldSnapshot2D(
                nx: base.nx,
                ny: base.ny,
                subdivisions: base.subdivisions,
                lx: base.lx,
                ly: base.ly,
                xs: base.xs,
                ys: base.ys,
                w: base.w,
                u: base.u,
                gx: base.gx,
                gy: base.gy,
                gradNorm: base.gradNorm,
                minEllipticity: base.minEllipticity,
                u1: base.u1,
                u2: base.u2,
                w1: base.w1,
                w2: base.w2,
                alpha: base.alpha,
                vonMises: base.vonMises,
                psiPlus: base.psiPlus,
                gcField: base.gcField,
                grainOrientation: base.grainOrientation,
                grainOrientationMode: base.grainOrientationMode,
                grainModulus: base.grainModulus,
                grainID: base.grainID,
                substrateSlip: slipNodes.map { fMesh.mapNodalToDisplay($0.map(Double.init)) },
                substratePlasticStrain: pSubNodes.map { fMesh.mapNodalToDisplay($0.map(Double.init)) },
                substrateVonMises: fMesh.mapNodalToDisplay(vmSubNodes.map(Double.init)),
                vertexX: base.vertexX,
                vertexY: base.vertexY,
                quadIndices: base.quadIndices,
                triIndices: base.triIndices,
                boundaryEdges: base.boundaryEdges,
                xMin: base.xMin,
                yMin: base.yMin,
                substrateOverlay: subOverlay,
                conicMode: base.conicMode,
                escapeEigenmode: base.escapeEigenmode,
                maxAbsU1: base.maxAbsU1,
                maxAbsU2: base.maxAbsU2,
                meshKindLabel: base.meshKindLabel + " · 5-DOF Bilayer",
                meshGeometryTag: base.meshGeometryTag + (subOverlay != nil ? "_pat\(subMesh.elements.count)" : ""),
                periodicX: base.periodicX,
                periodicY: base.periodicY,
                pfEll: base.pfEll
            )
        }

        let gnx = fMesh.nx + 1
        let gny = fMesh.ny + 1
        let nPts = gnx * gny

        func wrapToGrid(_ nodal: [Float]) -> [Double] {
            var out = [Double](repeating: 0.0, count: nPts)
            guard nodal.count == fMesh.nNodes else { return out }
            for iy in 0..<gny {
                let uy = (fMesh.bcY == .periodic) ? (iy % fMesh.nNodeY) : iy
                let row = iy * gnx
                for ix in 0..<gnx {
                    let ux = (fMesh.bcX == .periodic) ? (ix % fMesh.nNodeX) : ix
                    let nd = ux * fMesh.nNodeY + uy
                    out[row + ix] = Double(nodal[nd])
                }
            }
            return out
        }

        let pSubGrid = pSubNodes.map(wrapToGrid)
        let vmSubGrid = wrapToGrid(vmSubNodes)
        let slipGrid = slipNodes.map(wrapToGrid)

        return FieldSnapshot2D(
            nx: base.nx,
            ny: base.ny,
            subdivisions: base.subdivisions,
            lx: base.lx,
            ly: base.ly,
            xs: base.xs,
            ys: base.ys,
            w: base.w,
            u: base.u,
            gx: base.gx,
            gy: base.gy,
            gradNorm: base.gradNorm,
            minEllipticity: base.minEllipticity,
            u1: base.u1,
            u2: base.u2,
            w1: base.w1,
            w2: base.w2,
            alpha: base.alpha,
            vonMises: base.vonMises,
            psiPlus: base.psiPlus,
            gcField: base.gcField,
            grainOrientation: base.grainOrientation,
            grainOrientationMode: base.grainOrientationMode,
            grainModulus: base.grainModulus,
            grainID: base.grainID,
            substrateSlip: slipGrid,
            substratePlasticStrain: pSubGrid,
            substrateVonMises: vmSubGrid,
            vertexX: base.vertexX,
            vertexY: base.vertexY,
            substrateOverlay: subOverlay,
            conicMode: base.conicMode,
            escapeEigenmode: base.escapeEigenmode,
            maxAbsU1: base.maxAbsU1,
            maxAbsU2: base.maxAbsU2,
            meshKindLabel: base.meshKindLabel + " · 5-DOF Bilayer",
            meshGeometryTag: base.meshGeometryTag + (subOverlay != nil ? "_pat\(subMesh.elements.count)" : ""),
            periodicX: base.periodicX,
            periodicY: base.periodicY,
            pfEll: base.pfEll
        )
    }
}
