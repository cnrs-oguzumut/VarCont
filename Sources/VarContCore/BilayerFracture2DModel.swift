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

    private let metricS: SparseSymmetricCSC
    private let coupledAssemblyCache = LazyCache<CoupledAssemblyTable>()
    private let mechAssemblyCache = LazyCache<MechAssemblyTable>()

    // MARK: - PhaseField2DInspectable / VariationalModel Conformance

    public let spatialDimension: Int = 2
    public var nFreeDOFs: Int { nFilmDOFs + nSubDOFs }
    public var referenceElementCount: Int { film.mesh.nx }
    public var metricMatrix: SymmetricStiffness { .sparse(metricS) }
    public let formulation: FormulationKind = .phaseField2D
    public let parameterLabel: String = "ε̄"
    public let fieldLabel: String = "α"
    public let forceLabel: String = "σ"
    public let hasTrivialBranch: Bool = false
    public var supportsGoldstoneTranslation: Bool {
        !substrate.isPlastic && !usesPlasticSubstrateHistory && film.supportsGoldstoneTranslation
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
        meshJitter: Double = 0.0,
        meshJitterSeed: UInt64 = 42
    ) {
        let safeLam2 = (lam2.isFinite && lam2 >= 1e-4) ? lam2 : 0.85
        let safeKInt = 1.0 / (safeLam2 * safeLam2)
        self.lam2 = safeLam2
        self.kInt = safeKInt
        self.interfacePlasticity = interfacePlasticity
        self.interfaceYieldStress = max(1e-6, interfaceYieldStress.isFinite ? interfaceYieldStress : 0.5)
        self.interfaceHardeningH = max(0.0, interfaceHardeningH.isFinite ? interfaceHardeningH : 0.0)
        self.substrate = substrate

        // Film mesh: unpinned (no rigid-mode pins, lam2 = .infinity so Winkler is never double-counted in film.kConstCoupled)
        let filmMesh = QuadMesh2D(
            nx: nx, ny: ny, lx: lx, ly: ly,
            bcX: bcX, bcY: bcY,
            pinRigidModes: false,
            meshJitter: meshJitter, meshJitterSeed: meshJitterSeed
        )
        // Substrate mesh: identical nodes/elements/jitter with rigid-mode gauge pins to anchor common-mode translation
        let sMesh = QuadMesh2D(
            nx: nx, ny: ny, lx: lx, ly: ly,
            bcX: bcX, bcY: bcY,
            pinRigidModes: true,
            meshJitter: meshJitter, meshJitterSeed: meshJitterSeed
        )
        self.subMesh = sMesh

        let filmModel = PhaseFieldFracture2DModel(
            material: material,
            pfKind: pfKind,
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
        self.film = filmModel
        let nf = filmModel.nFreeDOFs
        let ns = sMesh.nFreeU
        self.nFilmDOFs = nf
        self.nSubDOFs = ns

        // Build block-diagonal coupled metric matrix [film.metricS, 0; 0, subMesh.MuSub]
        let tot = nf + ns
        var colStarts: [Int] = []
        colStarts.reserveCapacity(tot + 1)
        var rowIndices: [Int32] = []
        var vals: [Double] = []
        if case .sparse(let fMet) = filmModel.metricMatrix {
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
        let sMet = sMesh.MuSub
        let sCS = sMet.pattern.colStarts
        let sRI = sMet.pattern.rowIndices
        for j in 0..<ns {
            colStarts.append(baseOff + sCS[j])
        }
        colStarts.append(baseOff + sCS[ns])
        for r in sRI { rowIndices.append(Int32(nf) + r) }
        vals.append(contentsOf: sMet.values)

        var diags = [Int](repeating: 0, count: tot)
        if case .sparse(let fMet) = filmModel.metricMatrix {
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

    // MARK: - State & History Initialization

    public func homogeneousState(mu: Double) -> [Double] {
        var z = [Double](repeating: 0.0, count: nFreeDOFs)
        let zF = film.homogeneousState(mu: mu)
        for i in 0..<min(nFilmDOFs, zF.count) { z[i] = zF[i] }
        return z
    }

    public func makeZeroSubstratePlasticHistory() -> J2PlasticHistory2D {
        J2PlasticHistory2D.zero(nGaussPoints: 4 * film.mesh.elements.count)
    }

    public func makeZeroInterfaceSlipHistory() -> SubstratePlasticHistory {
        SubstratePlasticHistory.zero(nGaussPoints: 4 * film.mesh.elements.count)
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
        guard supportsGoldstoneTranslation, wFree.count == nFreeDOFs else { return [] }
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

    /// Evaluate exact 5-DOF bilayer energy `E(w^f, alpha, w^s; mu)`, variational conjugate force
    /// `sigma_tot = sigma_film + eta_h * sigma_sub == dE/dmu`, film stress `sigma_film`,
    /// and exact gradient `grad E` across all CPU cores with zero Jacobian assembly.
    public func evalEnergyAndGradient(
        zFree: [Double],
        mu: Double,
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil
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

        let eBar11 = mu * film.e0_11
        let eBar22 = mu * film.e0_22
        let eBarG12 = mu * film.e0_g12
        let invCwEll = 1.0 / (film.pfKind.cw * film.ell)
        let ellOverCw = film.ell / film.pfKind.cw

        var grad = [Double](repeating: 0.0, count: nFree)
        let zFilm = Array(zFree[0..<nFilmDOFs])
        let kConstFilmGrad = film.kConstCoupled.matVec(zFilm)
        for i in 0..<nFilmDOFs { grad[i] = kConstFilmGrad[i] }
        if film.pfKind == .at1 {
            for nd in 0..<film.mesh.nNodes {
                grad[film.mesh.alphaNodeToCoupled[nd]] += film.at1LinearAlphaForce[nd]
            }
        }

        let nElems = film.mesh.elements.count
        let useParallel = nElems >= 512
        let nChunks = useParallel ? min(max(2, ProcessInfo.processInfo.activeProcessorCount), max(2, nElems / 128)) : 1
        let nGP = 4 * nElems
        let pHist = (substrate.isPlastic && subPlasticHistory?.count == nGP) ? subPlasticHistory : nil
        let iHist = (usesPlasticSubstrateHistory && intSlipHistory?.count == nGP) ? intSlipHistory : nil

        struct ChunkResult: Sendable {
            var grad: [Double]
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
        let etaH = substrate.thicknessRatio
        let pfK = film.pfKind
        let kR = film.kRes
        let alphaTh = film.intactAlphaThreshold
        let kI = kInt
        let intLaw = interfacePlasticity
        let intTauY = interfaceYieldStress
        let intHardH = interfaceHardeningH
        let e011 = film.e0_11, e022 = film.e0_22, e0g12 = film.e0_g12
        let nF = nFilmDOFs

        let evalChunk: @Sendable (Int, Int) -> ChunkResult = { startIdx, endIdx in
            var gLoc = [Double](repeating: 0.0, count: nFree)
            var eElF = 0.0, eFr = 0.0, gCrk = 0.0, eSub = 0.0, eInt = 0.0
            var sFilm = 0.0, sSub = 0.0, nW2 = 0.0
            var intactAcc = IntactStressAccumulator()

            for ei in startIdx..<endIdx {
                let elem = elems[ei]
                let gcE = gcArr[ei]
                let gId = usePoly ? elemGrains[ei] : 0
                let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3

                let wf1_0 = fu1DOF[n0] >= 0 ? zFree[fu1DOF[n0]] : 0.0
                let wf1_1 = fu1DOF[n1] >= 0 ? zFree[fu1DOF[n1]] : 0.0
                let wf1_2 = fu1DOF[n2] >= 0 ? zFree[fu1DOF[n2]] : 0.0
                let wf1_3 = fu1DOF[n3] >= 0 ? zFree[fu1DOF[n3]] : 0.0
                let wf2_0 = fu2DOF[n0] >= 0 ? zFree[fu2DOF[n0]] : 0.0
                let wf2_1 = fu2DOF[n1] >= 0 ? zFree[fu2DOF[n1]] : 0.0
                let wf2_2 = fu2DOF[n2] >= 0 ? zFree[fu2DOF[n2]] : 0.0
                let wf2_3 = fu2DOF[n3] >= 0 ? zFree[fu2DOF[n3]] : 0.0

                let sd1_0 = su1SubDOF[n0] >= 0 ? (nF + su1SubDOF[n0]) : -1
                let sd1_1 = su1SubDOF[n1] >= 0 ? (nF + su1SubDOF[n1]) : -1
                let sd1_2 = su1SubDOF[n2] >= 0 ? (nF + su1SubDOF[n2]) : -1
                let sd1_3 = su1SubDOF[n3] >= 0 ? (nF + su1SubDOF[n3]) : -1
                let sd2_0 = su2SubDOF[n0] >= 0 ? (nF + su2SubDOF[n0]) : -1
                let sd2_1 = su2SubDOF[n1] >= 0 ? (nF + su2SubDOF[n1]) : -1
                let sd2_2 = su2SubDOF[n2] >= 0 ? (nF + su2SubDOF[n2]) : -1
                let sd2_3 = su2SubDOF[n3] >= 0 ? (nF + su2SubDOF[n3]) : -1

                let ws1_0 = sd1_0 >= 0 ? zFree[sd1_0] : 0.0
                let ws1_1 = sd1_1 >= 0 ? zFree[sd1_1] : 0.0
                let ws1_2 = sd1_2 >= 0 ? zFree[sd1_2] : 0.0
                let ws1_3 = sd1_3 >= 0 ? zFree[sd1_3] : 0.0
                let ws2_0 = sd2_0 >= 0 ? zFree[sd2_0] : 0.0
                let ws2_1 = sd2_1 >= 0 ? zFree[sd2_1] : 0.0
                let ws2_2 = sd2_2 >= 0 ? zFree[sd2_2] : 0.0
                let ws2_3 = sd2_3 >= 0 ? zFree[sd2_3] : 0.0

                let a0 = zFree[faDOF[n0]], a1 = zFree[faDOF[n1]], a2 = zFree[faDOF[n2]], a3 = zFree[faDOF[n3]]
                let mFilm = elem.activeCoupledDOFs.count
                let gpBase = ei * 4

                for gIdx in 0..<elem.gaussPoints.count {
                    let gp = elem.gaussPoints[gIdx]
                    let wt = gp.weight
                    let flatGP = gpBase + gIdx

                    // 1. Film kinematics & evaluation
                    let wf1Val = gp.n.0 * wf1_0 + gp.n.1 * wf1_1 + gp.n.2 * wf1_2 + gp.n.3 * wf1_3
                    let wf2Val = gp.n.0 * wf2_0 + gp.n.1 * wf2_1 + gp.n.2 * wf2_2 + gp.n.3 * wf2_3
                    let wf1x = gp.dNdx.0 * wf1_0 + gp.dNdx.1 * wf1_1 + gp.dNdx.2 * wf1_2 + gp.dNdx.3 * wf1_3
                    let wf1y = gp.dNdy.0 * wf1_0 + gp.dNdy.1 * wf1_1 + gp.dNdy.2 * wf1_2 + gp.dNdy.3 * wf1_3
                    let wf2x = gp.dNdx.0 * wf2_0 + gp.dNdx.1 * wf2_1 + gp.dNdx.2 * wf2_2 + gp.dNdx.3 * wf2_3
                    let wf2y = gp.dNdy.0 * wf2_0 + gp.dNdy.1 * wf2_1 + gp.dNdy.2 * wf2_2 + gp.dNdy.3 * wf2_3

                    let aVal = gp.n.0 * a0 + gp.n.1 * a1 + gp.n.2 * a2 + gp.n.3 * a3
                    let ax = gp.dNdx.0 * a0 + gp.dNdx.1 * a1 + gp.dNdx.2 * a2 + gp.dNdx.3 * a3
                    let ay = gp.dNdy.0 * a0 + gp.dNdy.1 * a1 + gp.dNdy.2 * a2 + gp.dNdy.3 * a3

                    let e11F = eBar11 + wf1x
                    let e22F = eBar22 + wf2y
                    let g12F = eBarG12 + wf1y + wf2x
                    let matE = grainMats[gId]
                    let evF = matE.evaluate(e11: e11F, e22: e22F, g12: g12F)
                    let oneMinusA = 1.0 - aVal
                    let gDeg = oneMinusA * oneMinusA + kR
                    let dgDeg = -2.0 * oneMinusA

                    let sf11 = gDeg * evF.sigPlus.0 + evF.sigMinus.0
                    let sf22 = gDeg * evF.sigPlus.1 + evF.sigMinus.1
                    let sf12 = gDeg * evF.sigPlus.2 + evF.sigMinus.2

                    eElF += wt * (gDeg * evF.psiPlus + evF.psiMinus)
                    let wLoc = (pfK == .at2) ? (aVal * aVal) : aVal
                    let geomDens = invCwEll * wLoc + ellOverCw * (ax * ax + ay * ay)
                    gCrk += wt * geomDens
                    eFr += wt * (gcE * geomDens)
                    nW2 += wt * (wf1Val * wf1Val + wf2Val * wf2Val)
                    sFilm += wt * (sf11 * e011 + sf22 * e022 + sf12 * e0g12)
                    if aVal < alphaTh {
                        let vmF = matE.vonMisesStress(
                            e11: e11F, e22: e22F, g12: g12F,
                            gDeg: gDeg, ev: evF, s11: sf11, s22: sf22, s12: sf12
                        )
                        intactAcc.add(weight: wt, s11: sf11, s22: sf22, vm: vmF)
                    }

                    // 2. Continuum J2 elastoplastic substrate kinematics & evaluation
                    let ws1Val = gp.n.0 * ws1_0 + gp.n.1 * ws1_1 + gp.n.2 * ws1_2 + gp.n.3 * ws1_3
                    let ws2Val = gp.n.0 * ws2_0 + gp.n.1 * ws2_1 + gp.n.2 * ws2_2 + gp.n.3 * ws2_3
                    let ws1x = gp.dNdx.0 * ws1_0 + gp.dNdx.1 * ws1_1 + gp.dNdx.2 * ws1_2 + gp.dNdx.3 * ws1_3
                    let ws1y = gp.dNdy.0 * ws1_0 + gp.dNdy.1 * ws1_1 + gp.dNdy.2 * ws1_2 + gp.dNdy.3 * ws1_3
                    let ws2x = gp.dNdx.0 * ws2_0 + gp.dNdx.1 * ws2_1 + gp.dNdx.2 * ws2_2 + gp.dNdx.3 * ws2_3
                    let ws2y = gp.dNdy.0 * ws2_0 + gp.dNdy.1 * ws2_1 + gp.dNdy.2 * ws2_2 + gp.dNdy.3 * ws2_3

                    let evS = subMat.evaluate(
                        e11: eBar11 + ws1x,
                        e22: eBar22 + ws2y,
                        g12: eBarG12 + ws1y + ws2x,
                        ep11Old: pHist?.ep11[flatGP] ?? 0.0,
                        ep22Old: pHist?.ep22[flatGP] ?? 0.0,
                        gp12Old: pHist?.gp12[flatGP] ?? 0.0,
                        pOld: pHist?.p[flatGP] ?? 0.0
                    )
                    eSub += wt * etaH * evS.energy
                    sSub += wt * (evS.sig11 * e011 + evS.sig22 * e022 + evS.sig12 * e0g12)

                    // 3. Interfacial shear-lag coupling Phi_int(w^f - w^s)
                    let dw1 = wf1Val - ws1Val
                    let dw2 = wf2Val - ws2Val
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

                    // Scatter film gradients (+ intT on u^f)
                    let dPsiDa = dgDeg * evF.psiPlus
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

                    // Scatter substrate gradients (- intT on u^s + eta_h * sig_s : B)
                    let ss11 = etaH * evS.sig11
                    let ss22 = etaH * evS.sig22
                    let ss12 = etaH * evS.sig12
                    if sd1_0 >= 0 { gLoc[sd1_0] += wt * (ss11 * gp.dNdx.0 + ss12 * gp.dNdy.0 - intT1 * gp.n.0) }
                    if sd1_1 >= 0 { gLoc[sd1_1] += wt * (ss11 * gp.dNdx.1 + ss12 * gp.dNdy.1 - intT1 * gp.n.1) }
                    if sd1_2 >= 0 { gLoc[sd1_2] += wt * (ss11 * gp.dNdx.2 + ss12 * gp.dNdy.2 - intT1 * gp.n.2) }
                    if sd1_3 >= 0 { gLoc[sd1_3] += wt * (ss11 * gp.dNdx.3 + ss12 * gp.dNdy.3 - intT1 * gp.n.3) }
                    if sd2_0 >= 0 { gLoc[sd2_0] += wt * (ss22 * gp.dNdy.0 + ss12 * gp.dNdx.0 - intT2 * gp.n.0) }
                    if sd2_1 >= 0 { gLoc[sd2_1] += wt * (ss22 * gp.dNdy.1 + ss12 * gp.dNdx.1 - intT2 * gp.n.1) }
                    if sd2_2 >= 0 { gLoc[sd2_2] += wt * (ss22 * gp.dNdy.2 + ss12 * gp.dNdx.2 - intT2 * gp.n.2) }
                    if sd2_3 >= 0 { gLoc[sd2_3] += wt * (ss22 * gp.dNdy.3 + ss12 * gp.dNdx.3 - intT2 * gp.n.3) }
                }
            }
            return ChunkResult(
                grad: gLoc,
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

        var energyFilmEl = 0.0, energyFrac = 0.0, geomCrackDensity = 0.0
        var energySub = 0.0, energyInt = 0.0, sigmaFilm = 0.0, sigmaSub = 0.0, normW2 = 0.0
        var intactAcc = IntactStressAccumulator()

        if nChunks == 1 {
            let r = evalChunk(0, nElems)
            for i in 0..<nFree { grad[i] += r.grad[i] }
            energyFilmEl = r.energyFilmEl
            energyFrac = r.energyFrac
            geomCrackDensity = r.geomCrackDensity
            energySub = r.energySub
            energyInt = r.energyInt
            sigmaFilm = r.sigmaFilm
            sigmaSub = r.sigmaSub
            normW2 = r.normW2
            intactAcc = r.intactAcc
        } else {
            let chunkSize = (nElems + nChunks - 1) / nChunks
            let buf = UnsafeMutablePointer<ChunkResult>.allocate(capacity: nChunks)
            buf.initialize(repeating: ChunkResult(grad: []), count: nChunks)
            defer {
                buf.deinitialize(count: nChunks)
                buf.deallocate()
            }
            nonisolated(unsafe) let base = buf
            DispatchQueue.concurrentPerform(iterations: nChunks) { c in
                let s = c * chunkSize
                let e = min(nElems, s + chunkSize)
                if s < e {
                    (base + c).pointee = evalChunk(s, e)
                }
            }
            for c in 0..<nChunks {
                let r = (buf + c).pointee
                if r.grad.count == nFree {
                    for i in 0..<nFree { grad[i] += r.grad[i] }
                }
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
        let (_, hAlpha) = film.assembleBlockSPDPreconditioner(
            zFree: zFilm, mu: mu, undamaged: undamaged, alphaDiagExtra: alphaDiagExtra, substrateHistory: nil
        )

        var kFilmVals = [Double](repeating: 0.0, count: fMesh.patternU.nnz)
        var kSubVals = [Double](repeating: 0.0, count: subMesh.patternU.nnz)

        let eBar11 = (undamaged ? max(1e-3, abs(mu)) : mu) * film.e0_11
        let eBar22 = (undamaged ? max(1e-3, abs(mu)) : mu) * film.e0_22
        let eBarG12 = (undamaged ? max(1e-3, abs(mu)) : mu) * film.e0_g12
        let nElems = fMesh.elements.count
        let nGP = 4 * nElems
        let pHist = (!undamaged && substrate.isPlastic && subPlasticHistory?.count == nGP) ? subPlasticHistory : nil
        let iHist = (!undamaged && usesPlasticSubstrateHistory && intSlipHistory?.count == nGP) ? intSlipHistory : nil
        let etaH = substrate.thicknessRatio

        var fB11 = [Double](repeating: 0.0, count: 8)
        var fB22 = [Double](repeating: 0.0, count: 8)
        var fBg12 = [Double](repeating: 0.0, count: 8)
        var fShN = [Double](repeating: 0.0, count: 8)

        var sB11 = [Double](repeating: 0.0, count: 8)
        var sB22 = [Double](repeating: 0.0, count: 8)
        var sBg12 = [Double](repeating: 0.0, count: 8)
        var sShN = [Double](repeating: 0.0, count: 8)

        let hasZ = (zFree.count == nFreeDOFs && !undamaged)

        for ei in 0..<nElems {
            let fElem = fMesh.elements[ei]
            let sElem = subMesh.elements[ei]
            let n0 = fElem.nodes.0, n1 = fElem.nodes.1, n2 = fElem.nodes.2, n3 = fElem.nodes.3

            let wf1 = hasZ ? (
                fMesh.u1DOF[n0] >= 0 ? zFree[fMesh.u1DOF[n0]] : 0.0,
                fMesh.u1DOF[n1] >= 0 ? zFree[fMesh.u1DOF[n1]] : 0.0,
                fMesh.u1DOF[n2] >= 0 ? zFree[fMesh.u1DOF[n2]] : 0.0,
                fMesh.u1DOF[n3] >= 0 ? zFree[fMesh.u1DOF[n3]] : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)
            let wf2 = hasZ ? (
                fMesh.u2DOF[n0] >= 0 ? zFree[fMesh.u2DOF[n0]] : 0.0,
                fMesh.u2DOF[n1] >= 0 ? zFree[fMesh.u2DOF[n1]] : 0.0,
                fMesh.u2DOF[n2] >= 0 ? zFree[fMesh.u2DOF[n2]] : 0.0,
                fMesh.u2DOF[n3] >= 0 ? zFree[fMesh.u2DOF[n3]] : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)

            let ws1 = hasZ ? (
                subMesh.u1SubDOF[n0] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[n0]] : 0.0,
                subMesh.u1SubDOF[n1] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[n1]] : 0.0,
                subMesh.u1SubDOF[n2] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[n2]] : 0.0,
                subMesh.u1SubDOF[n3] >= 0 ? zFree[nFilmDOFs + subMesh.u1SubDOF[n3]] : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)
            let ws2 = hasZ ? (
                subMesh.u2SubDOF[n0] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[n0]] : 0.0,
                subMesh.u2SubDOF[n1] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[n1]] : 0.0,
                subMesh.u2SubDOF[n2] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[n2]] : 0.0,
                subMesh.u2SubDOF[n3] >= 0 ? zFree[nFilmDOFs + subMesh.u2SubDOF[n3]] : 0.0
            ) : (0.0, 0.0, 0.0, 0.0)

            let aN = hasZ ? (
                min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[n0]])),
                min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[n1]])),
                min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[n2]])),
                min(1.0, max(0.0, zFree[fMesh.alphaNodeToCoupled[n3]]))
            ) : (0.0, 0.0, 0.0, 0.0)

            let mF = fElem.activeUDOFs.count
            let mS = sElem.activeUDOFs.count
            let gpBase = ei * 4

            for gIdx in 0..<fElem.gaussPoints.count {
                let gp = fElem.gaussPoints[gIdx]
                let wt = gp.weight
                let flatGP = gpBase + gIdx

                // Film tangent cEffF
                let cEffF: Voigt3x3
                let matE = film.elementMaterial(ei)
                if undamaged {
                    let evF = matE.evaluate(e11: eBar11, e22: eBar22, g12: eBarG12)
                    cEffF = evF.cPlus.combined(scaleA: 1.0 + film.kRes, with: evF.cMinus, scaleB: 1.0)
                } else {
                    let wf1x = gp.dNdx.0 * wf1.0 + gp.dNdx.1 * wf1.1 + gp.dNdx.2 * wf1.2 + gp.dNdx.3 * wf1.3
                    let wf1y = gp.dNdy.0 * wf1.0 + gp.dNdy.1 * wf1.1 + gp.dNdy.2 * wf1.2 + gp.dNdy.3 * wf1.3
                    let wf2x = gp.dNdx.0 * wf2.0 + gp.dNdx.1 * wf2.1 + gp.dNdx.2 * wf2.2 + gp.dNdx.3 * wf2.3
                    let wf2y = gp.dNdy.0 * wf2.0 + gp.dNdy.1 * wf2.1 + gp.dNdy.2 * wf2.2 + gp.dNdy.3 * wf2.3
                    let aVal = gp.n.0 * aN.0 + gp.n.1 * aN.1 + gp.n.2 * aN.2 + gp.n.3 * aN.3
                    let evF = matE.evaluate(e11: eBar11 + wf1x, e22: eBar22 + wf2y, g12: eBarG12 + wf1y + wf2x)
                    let gDeg = (1.0 - aVal) * (1.0 - aVal) + film.kRes
                    cEffF = evF.cPlus.combined(scaleA: gDeg, with: evF.cMinus, scaleB: 1.0)
                }

                // Substrate algorithmic tangent (preconditionerFloor: true keeps strictly SPD)
                let cEffS: Voigt3x3
                if undamaged || !substrate.isPlastic {
                    cEffS = substrate.elasticVoigt
                } else {
                    let ws1x = gp.dNdx.0 * ws1.0 + gp.dNdx.1 * ws1.1 + gp.dNdx.2 * ws1.2 + gp.dNdx.3 * ws1.3
                    let ws1y = gp.dNdy.0 * ws1.0 + gp.dNdy.1 * ws1.1 + gp.dNdy.2 * ws1.2 + gp.dNdy.3 * ws1.3
                    let ws2x = gp.dNdx.0 * ws2.0 + gp.dNdx.1 * ws2.1 + gp.dNdx.2 * ws2.2 + gp.dNdx.3 * ws2.3
                    let ws2y = gp.dNdy.0 * ws2.0 + gp.dNdy.1 * ws2.1 + gp.dNdy.2 * ws2.2 + gp.dNdy.3 * ws2.3
                    let evS = substrate.evaluate(
                        e11: eBar11 + ws1x, e22: eBar22 + ws2y, g12: eBarG12 + ws1y + ws2x,
                        ep11Old: pHist?.ep11[flatGP] ?? 0.0,
                        ep22Old: pHist?.ep22[flatGP] ?? 0.0,
                        gp12Old: pHist?.gp12[flatGP] ?? 0.0,
                        pOld: pHist?.p[flatGP] ?? 0.0,
                        preconditionerFloor: true
                    )
                    cEffS = evS.cAlg
                }

                // Interface tangent (preconditionerFloor: true keeps strictly SPD even at H_int = 0)
                let d11: Double, d12: Double, d22: Double
                if undamaged || interfacePlasticity == .linearElastic {
                    d11 = kInt; d12 = 0.0; d22 = kInt
                } else {
                    let wf1V = gp.n.0 * wf1.0 + gp.n.1 * wf1.1 + gp.n.2 * wf1.2 + gp.n.3 * wf1.3
                    let wf2V = gp.n.0 * wf2.0 + gp.n.1 * wf2.1 + gp.n.2 * wf2.2 + gp.n.3 * wf2.3
                    let ws1V = gp.n.0 * ws1.0 + gp.n.1 * ws1.1 + gp.n.2 * ws1.2 + gp.n.3 * ws1.3
                    let ws2V = gp.n.0 * ws2.0 + gp.n.1 * ws2.1 + gp.n.2 * ws2.2 + gp.n.3 * ws2.3
                    let iRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                        w1: wf1V - ws1V, w2: wf2V - ws2V,
                        wp1: iHist?.wp1[flatGP] ?? 0.0,
                        wp2: iHist?.wp2[flatGP] ?? 0.0,
                        pOld: iHist?.p[flatGP] ?? 0.0,
                        kFound: kInt, tauY: interfaceYieldStress, hardH: interfaceHardeningH,
                        preconditionerFloor: true
                    )
                    d11 = iRes.d11; d12 = iRes.d12; d22 = iRes.d22
                }

                // Scatter into kFilmU
                for a in 0..<mF {
                    let slot = fElem.activeUSlots[a]
                    let corner = slot % 4
                    let dnx: Double, dny: Double, nv: Double
                    switch corner {
                    case 0: dnx = gp.dNdx.0; dny = gp.dNdy.0; nv = gp.n.0
                    case 1: dnx = gp.dNdx.1; dny = gp.dNdy.1; nv = gp.n.1
                    case 2: dnx = gp.dNdx.2; dny = gp.dNdy.2; nv = gp.n.2
                    default: dnx = gp.dNdx.3; dny = gp.dNdy.3; nv = gp.n.3
                    }
                    fShN[a] = nv
                    if slot < 4 { fB11[a] = dnx; fB22[a] = 0.0; fBg12[a] = dny }
                    else        { fB11[a] = 0.0; fB22[a] = dny; fBg12[a] = dnx }
                }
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

                // Scatter into kSubU (scaled by etaH + interface coupling)
                for a in 0..<mS {
                    let slot = sElem.activeUSlots[a]
                    let corner = slot % 4
                    let dnx: Double, dny: Double, nv: Double
                    switch corner {
                    case 0: dnx = gp.dNdx.0; dny = gp.dNdy.0; nv = gp.n.0
                    case 1: dnx = gp.dNdx.1; dny = gp.dNdy.1; nv = gp.n.1
                    case 2: dnx = gp.dNdx.2; dny = gp.dNdy.2; nv = gp.n.2
                    default: dnx = gp.dNdx.3; dny = gp.dNdy.3; nv = gp.n.3
                    }
                    sShN[a] = nv
                    if slot < 4 { sB11[a] = dnx; sB22[a] = 0.0; sBg12[a] = dny }
                    else        { sB11[a] = 0.0; sB22[a] = dny; sBg12[a] = dnx }
                }
                var sIdxS = 0
                for a in 0..<mS {
                    let slotA = sElem.activeUSlots[a]
                    let cBa = cEffS.matVec(sB11[a], sB22[a], sBg12[a])
                    let shA = sShN[a]
                    for b in a..<mS {
                        let kPos = sElem.scatterU[sIdxS]
                        sIdxS += 1
                        let slotB = sElem.activeUSlots[b]
                        let dInt = (slotA < 4 && slotB < 4) ? d11 : ((slotA >= 4 && slotB >= 4) ? d22 : d12)
                        kSubVals[kPos] += wt * (etaH * (cBa.0 * sB11[b] + cBa.1 * sB22[b] + cBa.2 * sBg12[b]) + dInt * shA * sShN[b])
                    }
                }
            }
        }

        // Guard empty/100% Dirichlet blocks safely
        let kFilmU = (nUf > 0) ? SparseSymmetricCSC(pattern: fMesh.patternU, values: kFilmVals) : SparseSymmetricCSC(pattern: fMesh.patternU)
        let kSubU = (nUs > 0) ? SparseSymmetricCSC(pattern: subMesh.patternU, values: kSubVals) : SparseSymmetricCSC(pattern: subMesh.patternU)
        return (kFilmU, kSubU, hAlpha)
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
            for ei in 0..<nElems {
                let fe = fMesh.elements[ei]
                let se = subMesh.elements[ei]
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
            scatterSS.reserveCapacity(nElems)
            scatterFS.reserveCapacity(nElems)

            for ei in 0..<nElems {
                let fe = fMesh.elements[ei]
                let se = subMesh.elements[ei]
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
            for ei in 0..<nElems {
                let fe = fMesh.elements[ei]
                let se = subMesh.elements[ei]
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
            scatterSS.reserveCapacity(nElems)
            scatterFS.reserveCapacity(nElems)

            for ei in 0..<nElems {
                let fe = fMesh.elements[ei]
                let se = subMesh.elements[ei]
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

        let eBar11 = mu * film.e0_11
        let eBar22 = mu * film.e0_22
        let eBarG12 = mu * film.e0_g12
        let nElems = fMesh.elements.count
        let nGP = 4 * nElems
        let pHist = (substrate.isPlastic && subPlasticHistory?.count == nGP) ? subPlasticHistory : nil
        let iHist = (usesPlasticSubstrateHistory && intSlipHistory?.count == nGP) ? intSlipHistory : nil
        let etaH = substrate.thicknessRatio
        let kR = film.kRes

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

        for ei in 0..<nElems {
            let fElem = fMesh.elements[ei]
            let sElem = subMesh.elements[ei]
            let n0 = fElem.nodes.0, n1 = fElem.nodes.1, n2 = fElem.nodes.2, n3 = fElem.nodes.3

            let wf1 = (
                fu1DOF[n0] >= 0 ? uFilm[fu1DOF[n0]] : 0.0,
                fu1DOF[n1] >= 0 ? uFilm[fu1DOF[n1]] : 0.0,
                fu1DOF[n2] >= 0 ? uFilm[fu1DOF[n2]] : 0.0,
                fu1DOF[n3] >= 0 ? uFilm[fu1DOF[n3]] : 0.0
            )
            let wf2 = (
                fu2DOF[n0] >= 0 ? uFilm[fu2DOF[n0]] : 0.0,
                fu2DOF[n1] >= 0 ? uFilm[fu2DOF[n1]] : 0.0,
                fu2DOF[n2] >= 0 ? uFilm[fu2DOF[n2]] : 0.0,
                fu2DOF[n3] >= 0 ? uFilm[fu2DOF[n3]] : 0.0
            )
            let ws1 = (
                su1DOF[n0] >= 0 ? uSub[su1DOF[n0]] : 0.0,
                su1DOF[n1] >= 0 ? uSub[su1DOF[n1]] : 0.0,
                su1DOF[n2] >= 0 ? uSub[su1DOF[n2]] : 0.0,
                su1DOF[n3] >= 0 ? uSub[su1DOF[n3]] : 0.0
            )
            let ws2 = (
                su2DOF[n0] >= 0 ? uSub[su2DOF[n0]] : 0.0,
                su2DOF[n1] >= 0 ? uSub[su2DOF[n1]] : 0.0,
                su2DOF[n2] >= 0 ? uSub[su2DOF[n2]] : 0.0,
                su2DOF[n3] >= 0 ? uSub[su2DOF[n3]] : 0.0
            )
            let lA = (alphaNodes[n0], alphaNodes[n1], alphaNodes[n2], alphaNodes[n3])
            let matF = film.elementMaterial(ei)
            let mF = fElem.activeUDOFs.count
            let mS = sElem.activeUDOFs.count
            let scFF = table.scatterFF[ei]
            let scSS = table.scatterSS[ei]
            let scFS = table.scatterFS[ei]
            let gpBase = ei * 4

            for gIdx in 0..<fElem.gaussPoints.count {
                let gp = fElem.gaussPoints[gIdx]
                let wt = gp.weight
                let flatGP = gpBase + gIdx

                // 1. Film constitutive state
                let wf1V = gp.n.0 * wf1.0 + gp.n.1 * wf1.1 + gp.n.2 * wf1.2 + gp.n.3 * wf1.3
                let wf2V = gp.n.0 * wf2.0 + gp.n.1 * wf2.1 + gp.n.2 * wf2.2 + gp.n.3 * wf2.3
                let wf1x = gp.dNdx.0 * wf1.0 + gp.dNdx.1 * wf1.1 + gp.dNdx.2 * wf1.2 + gp.dNdx.3 * wf1.3
                let wf1y = gp.dNdy.0 * wf1.0 + gp.dNdy.1 * wf1.1 + gp.dNdy.2 * wf1.2 + gp.dNdy.3 * wf1.3
                let wf2x = gp.dNdx.0 * wf2.0 + gp.dNdx.1 * wf2.1 + gp.dNdx.2 * wf2.2 + gp.dNdx.3 * wf2.3
                let wf2y = gp.dNdy.0 * wf2.0 + gp.dNdy.1 * wf2.1 + gp.dNdy.2 * wf2.2 + gp.dNdy.3 * wf2.3
                let aVal = gp.n.0 * lA.0 + gp.n.1 * lA.1 + gp.n.2 * lA.2 + gp.n.3 * lA.3

                let evF = matF.evaluate(e11: eBar11 + wf1x, e22: eBar22 + wf2y, g12: eBarG12 + wf1y + wf2x)
                let gDeg = (1.0 - aVal) * (1.0 - aVal) + kR
                let sf11 = gDeg * evF.sigPlus.0 + evF.sigMinus.0
                let sf22 = gDeg * evF.sigPlus.1 + evF.sigMinus.1
                let sf12 = gDeg * evF.sigPlus.2 + evF.sigMinus.2
                let cEffF = evF.cPlus.combined(scaleA: gDeg, with: evF.cMinus, scaleB: 1.0)

                // 2. Continuum J2 / elastic substrate
                let ws1V = gp.n.0 * ws1.0 + gp.n.1 * ws1.1 + gp.n.2 * ws1.2 + gp.n.3 * ws1.3
                let ws2V = gp.n.0 * ws2.0 + gp.n.1 * ws2.1 + gp.n.2 * ws2.2 + gp.n.3 * ws2.3
                let ws1x = gp.dNdx.0 * ws1.0 + gp.dNdx.1 * ws1.1 + gp.dNdx.2 * ws1.2 + gp.dNdx.3 * ws1.3
                let ws1y = gp.dNdy.0 * ws1.0 + gp.dNdy.1 * ws1.1 + gp.dNdy.2 * ws1.2 + gp.dNdy.3 * ws1.3
                let ws2x = gp.dNdx.0 * ws2.0 + gp.dNdx.1 * ws2.1 + gp.dNdx.2 * ws2.2 + gp.dNdx.3 * ws2.3
                let ws2y = gp.dNdy.0 * ws2.0 + gp.dNdy.1 * ws2.1 + gp.dNdy.2 * ws2.2 + gp.dNdy.3 * ws2.3
                let evS = substrate.evaluate(
                    e11: eBar11 + ws1x, e22: eBar22 + ws2y, g12: eBarG12 + ws1y + ws2x,
                    ep11Old: pHist?.ep11[flatGP] ?? 0.0,
                    ep22Old: pHist?.ep22[flatGP] ?? 0.0,
                    gp12Old: pHist?.gp12[flatGP] ?? 0.0,
                    pOld: pHist?.p[flatGP] ?? 0.0,
                    preconditionerFloor: preconditionerFloor
                )
                let ss11 = etaH * evS.sig11
                let ss22 = etaH * evS.sig22
                let ss12 = etaH * evS.sig12
                let cEffS = evS.cAlg

                // 3. Interface shear-lag Phi_int(w^f - w^s)
                let dw1 = wf1V - ws1V
                let dw2 = wf2V - ws2V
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

                energyMech += wt * (gDeg * evF.psiPlus + evF.psiMinus + etaH * evS.energy + intE)

                Self.fillDispBasis(
                    activeUSlots: fElem.activeUSlots, gp: gp,
                    shN: &fShN, b11: &fB11, b22: &fB22, bg12: &fBg12
                )
                Self.fillDispBasis(
                    activeUSlots: sElem.activeUSlots, gp: gp,
                    shN: &sShN, b11: &sB11, b22: &sB22, bg12: &sBg12
                )

                // Film & substrate residuals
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
                        rU[dofA] += wt * (ss11 * sB11[a] + ss12 * sBg12[a] - intT1 * sShN[a])
                    } else {
                        rU[dofA] += wt * (ss22 * sB22[a] + ss12 * sBg12[a] - intT2 * sShN[a])
                    }
                }

                if needJac {
                    // O(1) scatter: (w^f, w^f)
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

                    // O(1) scatter: (w^s, w^s)
                    var idxSS = 0
                    for a in 0..<mS {
                        let compA = (sElem.activeUSlots[a] < 4) ? 0 : 1
                        let cBa = cEffS.matVec(sB11[a], sB22[a], sBg12[a])
                        let shA = sShN[a]
                        for b in a..<mS {
                            let kPos = scSS[idxSS]
                            idxSS += 1
                            let compB = (sElem.activeUSlots[b] < 4) ? 0 : 1
                            let dInt = (compA == 0 && compB == 0) ? d11 : ((compA == 1 && compB == 1) ? d22 : d12)
                            kVals[kPos] += wt * (etaH * (cBa.0 * sB11[b] + cBa.1 * sB22[b] + cBa.2 * sBg12[b]) + dInt * shA * sShN[b])
                        }
                    }

                    // O(1) scatter: -(w^f, w^s)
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

        let eBar11 = mu * film.e0_11
        let eBar22 = mu * film.e0_22
        let eBarG12 = mu * film.e0_g12
        let nElems = fMesh.elements.count
        let nGP = 4 * nElems
        let pHist = (substrate.isPlastic && subPlasticHistory?.count == nGP) ? subPlasticHistory : nil
        let iHist = (usesPlasticSubstrateHistory && intSlipHistory?.count == nGP) ? intSlipHistory : nil
        let etaH = substrate.thicknessRatio

        var fShN = [Double](repeating: 0.0, count: 8)
        var sB11 = [Double](repeating: 0.0, count: 8)
        var sB22 = [Double](repeating: 0.0, count: 8)
        var sBg12 = [Double](repeating: 0.0, count: 8)
        var sShN = [Double](repeating: 0.0, count: 8)

        let fu1DOF = fMesh.u1DOF
        let fu2DOF = fMesh.u2DOF
        let su1SubDOF = subMesh.u1SubDOF
        let su2SubDOF = subMesh.u2SubDOF

        for ei in 0..<nElems {
            let fElem = fMesh.elements[ei]
            let sElem = subMesh.elements[ei]
            let n0 = fElem.nodes.0, n1 = fElem.nodes.1, n2 = fElem.nodes.2, n3 = fElem.nodes.3

            let wf1 = (
                fu1DOF[n0] >= 0 ? zFree[fu1DOF[n0]] : 0.0,
                fu1DOF[n1] >= 0 ? zFree[fu1DOF[n1]] : 0.0,
                fu1DOF[n2] >= 0 ? zFree[fu1DOF[n2]] : 0.0,
                fu1DOF[n3] >= 0 ? zFree[fu1DOF[n3]] : 0.0
            )
            let wf2 = (
                fu2DOF[n0] >= 0 ? zFree[fu2DOF[n0]] : 0.0,
                fu2DOF[n1] >= 0 ? zFree[fu2DOF[n1]] : 0.0,
                fu2DOF[n2] >= 0 ? zFree[fu2DOF[n2]] : 0.0,
                fu2DOF[n3] >= 0 ? zFree[fu2DOF[n3]] : 0.0
            )
            let ws1 = (
                su1SubDOF[n0] >= 0 ? zFree[nf + su1SubDOF[n0]] : 0.0,
                su1SubDOF[n1] >= 0 ? zFree[nf + su1SubDOF[n1]] : 0.0,
                su1SubDOF[n2] >= 0 ? zFree[nf + su1SubDOF[n2]] : 0.0,
                su1SubDOF[n3] >= 0 ? zFree[nf + su1SubDOF[n3]] : 0.0
            )
            let ws2 = (
                su2SubDOF[n0] >= 0 ? zFree[nf + su2SubDOF[n0]] : 0.0,
                su2SubDOF[n1] >= 0 ? zFree[nf + su2SubDOF[n1]] : 0.0,
                su2SubDOF[n2] >= 0 ? zFree[nf + su2SubDOF[n2]] : 0.0,
                su2SubDOF[n3] >= 0 ? zFree[nf + su2SubDOF[n3]] : 0.0
            )

            let mF = fElem.activeUDOFs.count
            let mS = sElem.activeUDOFs.count
            let scFF = table.scatterFF[ei]
            let scSS = table.scatterSS[ei]
            let scFS = table.scatterFS[ei]
            let gpBase = ei * 4

            for gIdx in 0..<fElem.gaussPoints.count {
                let gp = fElem.gaussPoints[gIdx]
                let wt = gp.weight
                let flatGP = gpBase + gIdx

                // Exact substrate algorithmic tangent (no artificial preconditioner floor)
                let cEffS: Voigt3x3
                if !substrate.isPlastic {
                    cEffS = substrate.elasticVoigt
                } else {
                    let ws1x = gp.dNdx.0 * ws1.0 + gp.dNdx.1 * ws1.1 + gp.dNdx.2 * ws1.2 + gp.dNdx.3 * ws1.3
                    let ws1y = gp.dNdy.0 * ws1.0 + gp.dNdy.1 * ws1.1 + gp.dNdy.2 * ws1.2 + gp.dNdy.3 * ws1.3
                    let ws2x = gp.dNdx.0 * ws2.0 + gp.dNdx.1 * ws2.1 + gp.dNdx.2 * ws2.2 + gp.dNdx.3 * ws2.3
                    let ws2y = gp.dNdy.0 * ws2.0 + gp.dNdy.1 * ws2.1 + gp.dNdy.2 * ws2.2 + gp.dNdy.3 * ws2.3
                    cEffS = substrate.evaluate(
                        e11: eBar11 + ws1x, e22: eBar22 + ws2y, g12: eBarG12 + ws1y + ws2x,
                        ep11Old: pHist?.ep11[flatGP] ?? 0.0,
                        ep22Old: pHist?.ep22[flatGP] ?? 0.0,
                        gp12Old: pHist?.gp12[flatGP] ?? 0.0,
                        pOld: pHist?.p[flatGP] ?? 0.0,
                        preconditionerFloor: false
                    ).cAlg
                }

                // Exact interface shear-lag tangent (no artificial preconditioner floor)
                let d11: Double, d12: Double, d22: Double
                if interfacePlasticity == .linearElastic {
                    d11 = kInt; d12 = 0.0; d22 = kInt
                } else {
                    let wf1V = gp.n.0 * wf1.0 + gp.n.1 * wf1.1 + gp.n.2 * wf1.2 + gp.n.3 * wf1.3
                    let wf2V = gp.n.0 * wf2.0 + gp.n.1 * wf2.1 + gp.n.2 * wf2.2 + gp.n.3 * wf2.3
                    let ws1V = gp.n.0 * ws1.0 + gp.n.1 * ws1.1 + gp.n.2 * ws1.2 + gp.n.3 * ws1.3
                    let ws2V = gp.n.0 * ws2.0 + gp.n.1 * ws2.1 + gp.n.2 * ws2.2 + gp.n.3 * ws2.3
                    let iRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                        w1: wf1V - ws1V, w2: wf2V - ws2V,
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
                Self.fillDispBasis(
                    activeUSlots: sElem.activeUSlots, gp: gp,
                    shN: &sShN, b11: &sB11, b22: &sB22, bg12: &sBg12
                )

                // (w^f, w^f) interface contribution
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

                // (w^s, w^s) substrate continuum + interface contribution
                var idxSS = 0
                for a in 0..<mS {
                    let compA = (sElem.activeUSlots[a] < 4) ? 0 : 1
                    let cBa = cEffS.matVec(sB11[a], sB22[a], sBg12[a])
                    let shA = sShN[a]
                    for b in a..<mS {
                        let kPos = scSS[idxSS]
                        idxSS += 1
                        let compB = (sElem.activeUSlots[b] < 4) ? 0 : 1
                        let dInt = (compA == 0 && compB == 0) ? d11 : ((compA == 1 && compB == 1) ? d22 : d12)
                        kVals[kPos] += wt * (etaH * (cBa.0 * sB11[b] + cBa.1 * sB22[b] + cBa.2 * sBg12[b]) + dInt * shA * sShN[b])
                    }
                }

                // -(w^f, w^s) cross-coupling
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
        let nGP = 4 * nElems
        let commitSub = substrate.isPlastic && subPlasticHistory.count == nGP
        let commitInt = usesPlasticSubstrateHistory
        guard zFree.count == nFreeDOFs, (commitSub || commitInt) else {
            return (subPlasticHistory, intSlipHistory)
        }
        var nextSub = subPlasticHistory
        let validIntOld = (intSlipHistory?.count == nGP) ? intSlipHistory : nil
        var iOut = commitInt ? (validIntOld ?? makeZeroInterfaceSlipHistory()) : nil

        let eBar11 = mu * film.e0_11
        let eBar22 = mu * film.e0_22
        let eBarG12 = mu * film.e0_g12
        let fu1DOF = fMesh.u1DOF
        let fu2DOF = fMesh.u2DOF
        let su1SubDOF = subMesh.u1SubDOF
        let su2SubDOF = subMesh.u2SubDOF

        for ei in 0..<nElems {
            let elem = fMesh.elements[ei]
            let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3

            let wf1_0 = fu1DOF[n0] >= 0 ? zFree[fu1DOF[n0]] : 0.0
            let wf1_1 = fu1DOF[n1] >= 0 ? zFree[fu1DOF[n1]] : 0.0
            let wf1_2 = fu1DOF[n2] >= 0 ? zFree[fu1DOF[n2]] : 0.0
            let wf1_3 = fu1DOF[n3] >= 0 ? zFree[fu1DOF[n3]] : 0.0
            let wf2_0 = fu2DOF[n0] >= 0 ? zFree[fu2DOF[n0]] : 0.0
            let wf2_1 = fu2DOF[n1] >= 0 ? zFree[fu2DOF[n1]] : 0.0
            let wf2_2 = fu2DOF[n2] >= 0 ? zFree[fu2DOF[n2]] : 0.0
            let wf2_3 = fu2DOF[n3] >= 0 ? zFree[fu2DOF[n3]] : 0.0

            let ws1_0 = su1SubDOF[n0] >= 0 ? zFree[nFilmDOFs + su1SubDOF[n0]] : 0.0
            let ws1_1 = su1SubDOF[n1] >= 0 ? zFree[nFilmDOFs + su1SubDOF[n1]] : 0.0
            let ws1_2 = su1SubDOF[n2] >= 0 ? zFree[nFilmDOFs + su1SubDOF[n2]] : 0.0
            let ws1_3 = su1SubDOF[n3] >= 0 ? zFree[nFilmDOFs + su1SubDOF[n3]] : 0.0
            let ws2_0 = su2SubDOF[n0] >= 0 ? zFree[nFilmDOFs + su2SubDOF[n0]] : 0.0
            let ws2_1 = su2SubDOF[n1] >= 0 ? zFree[nFilmDOFs + su2SubDOF[n1]] : 0.0
            let ws2_2 = su2SubDOF[n2] >= 0 ? zFree[nFilmDOFs + su2SubDOF[n2]] : 0.0
            let ws2_3 = su2SubDOF[n3] >= 0 ? zFree[nFilmDOFs + su2SubDOF[n3]] : 0.0

            let gpBase = ei * 4
            for gIdx in 0..<elem.gaussPoints.count {
                let gp = elem.gaussPoints[gIdx]
                let flatGP = gpBase + gIdx

                if commitSub {
                    let ws1x = gp.dNdx.0 * ws1_0 + gp.dNdx.1 * ws1_1 + gp.dNdx.2 * ws1_2 + gp.dNdx.3 * ws1_3
                    let ws1y = gp.dNdy.0 * ws1_0 + gp.dNdy.1 * ws1_1 + gp.dNdy.2 * ws1_2 + gp.dNdy.3 * ws1_3
                    let ws2x = gp.dNdx.0 * ws2_0 + gp.dNdx.1 * ws2_1 + gp.dNdx.2 * ws2_2 + gp.dNdx.3 * ws2_3
                    let ws2y = gp.dNdy.0 * ws2_0 + gp.dNdy.1 * ws2_1 + gp.dNdy.2 * ws2_2 + gp.dNdy.3 * ws2_3

                    let evS = substrate.evaluate(
                        e11: eBar11 + ws1x, e22: eBar22 + ws2y, g12: eBarG12 + ws1y + ws2x,
                        ep11Old: subPlasticHistory.ep11[flatGP],
                        ep22Old: subPlasticHistory.ep22[flatGP],
                        gp12Old: subPlasticHistory.gp12[flatGP],
                        pOld: subPlasticHistory.p[flatGP]
                    )
                    nextSub.ep11[flatGP] = evS.ep11New
                    nextSub.ep22[flatGP] = evS.ep22New
                    nextSub.gp12[flatGP] = evS.gp12New
                    nextSub.p[flatGP] = evS.pNew
                }

                if commitInt, iOut != nil {
                    let wf1Val = gp.n.0 * wf1_0 + gp.n.1 * wf1_1 + gp.n.2 * wf1_2 + gp.n.3 * wf1_3
                    let wf2Val = gp.n.0 * wf2_0 + gp.n.1 * wf2_1 + gp.n.2 * wf2_2 + gp.n.3 * wf2_3
                    let ws1Val = gp.n.0 * ws1_0 + gp.n.1 * ws1_1 + gp.n.2 * ws1_2 + gp.n.3 * ws1_3
                    let ws2Val = gp.n.0 * ws2_0 + gp.n.1 * ws2_1 + gp.n.2 * ws2_2 + gp.n.3 * ws2_3
                    let iOld = validIntOld
                    let iRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                        w1: wf1Val - ws1Val, w2: wf2Val - ws2Val,
                        wp1: iOld?.wp1[flatGP] ?? 0.0,
                        wp2: iOld?.wp2[flatGP] ?? 0.0,
                        pOld: iOld?.p[flatGP] ?? 0.0,
                        kFound: kInt, tauY: interfaceYieldStress, hardH: interfaceHardeningH
                    )
                    iOut!.wp1[flatGP] = iRes.wp1New
                    iOut!.wp2[flatGP] = iRes.wp2New
                    iOut!.p[flatGP] = iRes.pNew
                }
            }
        }
        return (nextSub, iOut ?? intSlipHistory)
    }

    /// Compute compact nodal fields `(slip?, plasticStrain?, vonMises)` on unique nodes (`count == mesh.nNodes`).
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

        let eBar11 = mu * film.e0_11
        let eBar22 = mu * film.e0_22
        let eBarG12 = mu * film.e0_g12
        let fu1DOF = fMesh.u1DOF
        let fu2DOF = fMesh.u2DOF
        let su1SubDOF = subMesh.u1SubDOF
        let su2SubDOF = subMesh.u2SubDOF

        let pHist = (wantPlastic && subPlasticHistory?.count == 4 * nElems) ? subPlasticHistory : nil
        let iHist = (usesPlasticSubstrateHistory && intSlipHistory?.count == 4 * nElems) ? intSlipHistory : nil

        var pSum = wantPlastic ? [Double](repeating: 0.0, count: nNodes) : []
        var vmSum = [Double](repeating: 0.0, count: nNodes)
        var sSum = wantSlip ? [Double](repeating: 0.0, count: nNodes) : []
        var cnt = [Double](repeating: 0.0, count: nNodes)

        for ei in 0..<nElems {
            let elem = fMesh.elements[ei]
            let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3

            let wf1_0 = fu1DOF[n0] >= 0 ? zFree[fu1DOF[n0]] : 0.0
            let wf1_1 = fu1DOF[n1] >= 0 ? zFree[fu1DOF[n1]] : 0.0
            let wf1_2 = fu1DOF[n2] >= 0 ? zFree[fu1DOF[n2]] : 0.0
            let wf1_3 = fu1DOF[n3] >= 0 ? zFree[fu1DOF[n3]] : 0.0
            let wf2_0 = fu2DOF[n0] >= 0 ? zFree[fu2DOF[n0]] : 0.0
            let wf2_1 = fu2DOF[n1] >= 0 ? zFree[fu2DOF[n1]] : 0.0
            let wf2_2 = fu2DOF[n2] >= 0 ? zFree[fu2DOF[n2]] : 0.0
            let wf2_3 = fu2DOF[n3] >= 0 ? zFree[fu2DOF[n3]] : 0.0

            let ws1_0 = su1SubDOF[n0] >= 0 ? zFree[nFilmDOFs + su1SubDOF[n0]] : 0.0
            let ws1_1 = su1SubDOF[n1] >= 0 ? zFree[nFilmDOFs + su1SubDOF[n1]] : 0.0
            let ws1_2 = su1SubDOF[n2] >= 0 ? zFree[nFilmDOFs + su1SubDOF[n2]] : 0.0
            let ws1_3 = su1SubDOF[n3] >= 0 ? zFree[nFilmDOFs + su1SubDOF[n3]] : 0.0
            let ws2_0 = su2SubDOF[n0] >= 0 ? zFree[nFilmDOFs + su2SubDOF[n0]] : 0.0
            let ws2_1 = su2SubDOF[n1] >= 0 ? zFree[nFilmDOFs + su2SubDOF[n1]] : 0.0
            let ws2_2 = su2SubDOF[n2] >= 0 ? zFree[nFilmDOFs + su2SubDOF[n2]] : 0.0
            let ws2_3 = su2SubDOF[n3] >= 0 ? zFree[nFilmDOFs + su2SubDOF[n3]] : 0.0

            let gpBase = ei * 4
            var pElem = 0.0, vmElem = 0.0, sElem = 0.0
            for gIdx in 0..<4 {
                let gp = elem.gaussPoints[gIdx]
                let flatGP = gpBase + gIdx

                let ws1x = gp.dNdx.0 * ws1_0 + gp.dNdx.1 * ws1_1 + gp.dNdx.2 * ws1_2 + gp.dNdx.3 * ws1_3
                let ws1y = gp.dNdy.0 * ws1_0 + gp.dNdy.1 * ws1_1 + gp.dNdy.2 * ws1_2 + gp.dNdy.3 * ws1_3
                let ws2x = gp.dNdx.0 * ws2_0 + gp.dNdx.1 * ws2_1 + gp.dNdx.2 * ws2_2 + gp.dNdx.3 * ws2_3
                let ws2y = gp.dNdy.0 * ws2_0 + gp.dNdy.1 * ws2_1 + gp.dNdy.2 * ws2_2 + gp.dNdy.3 * ws2_3

                let evS = substrate.evaluate(
                    e11: eBar11 + ws1x, e22: eBar22 + ws2y, g12: eBarG12 + ws1y + ws2x,
                    ep11Old: pHist?.ep11[flatGP] ?? 0.0,
                    ep22Old: pHist?.ep22[flatGP] ?? 0.0,
                    gp12Old: pHist?.gp12[flatGP] ?? 0.0,
                    pOld: pHist?.p[flatGP] ?? 0.0
                )
                if wantPlastic { pElem += 0.25 * evS.pNew }
                vmElem += 0.25 * evS.vonMises

                if wantSlip {
                    let wf1Val = gp.n.0 * wf1_0 + gp.n.1 * wf1_1 + gp.n.2 * wf1_2 + gp.n.3 * wf1_3
                    let wf2Val = gp.n.0 * wf2_0 + gp.n.1 * wf2_1 + gp.n.2 * wf2_2 + gp.n.3 * wf2_3
                    let ws1Val = gp.n.0 * ws1_0 + gp.n.1 * ws1_1 + gp.n.2 * ws1_2 + gp.n.3 * ws1_3
                    let ws2Val = gp.n.0 * ws2_0 + gp.n.1 * ws2_1 + gp.n.2 * ws2_2 + gp.n.3 * ws2_3
                    let iRes = PhaseFieldFracture2DModel.evalSubstratePoint(
                        w1: wf1Val - ws1Val, w2: wf2Val - ws2Val,
                        wp1: iHist?.wp1[flatGP] ?? 0.0,
                        wp2: iHist?.wp2[flatGP] ?? 0.0,
                        pOld: iHist?.p[flatGP] ?? 0.0,
                        kFound: kInt, tauY: interfaceYieldStress, hardH: interfaceHardeningH
                    )
                    sElem += 0.25 * iRes.pNew
                }
            }
            if wantPlastic {
                pSum[n0] += pElem; pSum[n1] += pElem; pSum[n2] += pElem; pSum[n3] += pElem
            }
            vmSum[n0] += vmElem; vmSum[n1] += vmElem; vmSum[n2] += vmElem; vmSum[n3] += vmElem
            if wantSlip {
                sSum[n0] += sElem; sSum[n1] += sElem; sSum[n2] += sElem; sSum[n3] += sElem
            }
            cnt[n0] += 1.0; cnt[n1] += 1.0; cnt[n2] += 1.0; cnt[n3] += 1.0
        }

        var pOut = wantPlastic ? [Float](repeating: 0.0, count: nNodes) : []
        var vmOut = [Float](repeating: 0.0, count: nNodes)
        var sOut = wantSlip ? [Float](repeating: 0.0, count: nNodes) : []
        for nd in 0..<nNodes {
            let invC = 1.0 / max(1.0, cnt[nd])
            if wantPlastic { pOut[nd] = Float(pSum[nd] * invC) }
            vmOut[nd] = Float(vmSum[nd] * invC)
            if wantSlip { sOut[nd] = Float(sSum[nd] * invC) }
        }
        return (wantSlip ? sOut : nil, wantPlastic ? pOut : nil, vmOut)
    }

    public func homogeneousEnergy(mu: Double) -> Double {
        let evS = substrate.evaluate(
            e11: mu * film.e0_11, e22: mu * film.e0_22, g12: mu * film.e0_g12,
            ep11Old: 0.0, ep22Old: 0.0, gp12Old: 0.0, pOld: 0.0
        )
        return film.homogeneousEnergy(mu: mu) + substrate.thicknessRatio * evS.energy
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
        let midNode = (fMesh.nNodeX / 2) * fMesh.nNodeY + (fMesh.nNodeY / 2)
        let leftNode = (fMesh.nNodeY / 2)
        let rightNode = (fMesh.nNodeX - 1) * fMesh.nNodeY + (fMesh.nNodeY / 2)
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
        let zF: [Double] = (zFree.count >= nFilmDOFs) ? Array(zFree[0..<nFilmDOFs]) : film.homogeneousState(mu: mu)
        let base = film.fieldSnapshot2D(zFree: zF, mu: mu, nodalSubstrateSlip: nil)

        let fMesh = film.mesh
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

        let wantPlastic = substrate.isPlastic
        let resolvedFields: (slip: [Float]?, plasticStrain: [Float]?, vonMises: [Float])?
        if (wantPlastic && nodalSubstratePlasticStrain == nil) || nodalSubstrateVonMises == nil || (hasNonlinearSubstrate && nodalSubstrateSlip == nil) {
            resolvedFields = nodalSubstrateFields(zFree: zFree, mu: mu, subPlasticHistory: nil, intSlipHistory: nil)
        } else {
            resolvedFields = nil
        }

        let pSubNodes = wantPlastic ? (nodalSubstratePlasticStrain ?? resolvedFields?.plasticStrain) : nil
        let vmSubNodes = nodalSubstrateVonMises ?? resolvedFields!.vonMises
        let slipNodes = nodalSubstrateSlip ?? resolvedFields?.slip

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
            conicMode: base.conicMode,
            maxAbsU1: base.maxAbsU1,
            maxAbsU2: base.maxAbsU2,
            meshKindLabel: base.meshKindLabel + " · 5-DOF Bilayer",
            meshGeometryTag: base.meshGeometryTag
        )
    }
}
