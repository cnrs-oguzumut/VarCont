import Foundation
import Accelerate

/// 1D strain energy tension/compression split for `PhaseField1DModel`.
public enum PhaseField1DSplitKind: String, CaseIterable, Identifiable, Sendable, Codable {
    case isotropic = "No Split"
    case tensionCompression = "Tension / Compression Split"

    public var id: String { rawValue }
}

/// Optional initial crack/defect seeding in 1D (`PhaseField1DModel`).
public enum PhaseField1DNotchKind: String, CaseIterable, Identifiable, Sendable, Codable {
    case none = "None (Homogeneous)"
    case centerNotch = "Center Defect"
    case periodicDefects = "Periodic Defects"

    public var id: String { rawValue }
}

/// Variational 1D Phase-Field Fracture Model (AT1 & AT2) with Optional Stiff or Deformable Continuum Substrate
/// on `Omega = [0, L]` discretized with C^0 P1 finite elements (`LineMesh1D`).
///
/// Supports three substrate modes:
/// - `.none`: freestanding 1D bar (`w^f, alpha`, 2-DOF/node).
/// - `.stiffWinkler`: rigid base with linear elastic, reversible Huber, or incremental plastic shear-lag (`w^f, alpha`, 2-DOF/node).
/// - `.deformableContinuum`: coupled 3-DOF 1D bilayer combining top brittle film `(w^f, alpha)`,
///   bottom continuum substrate `w^s` (`linearElastic` or rate-independent isotropic `elastoplastic`),
///   and interfacial shear-lag `Phi_int(w^f - w^s)`.
public struct PhaseField1DModel: VariationalModel {
    public let youngE: Double
    public let pfKind: PhaseFieldModelKind
    public let damageLawConfig: PhaseFieldDamageLawConfig
    public let damageLaw: CompiledDamageLaw
    public let splitKind: PhaseField1DSplitKind
    public let gc: Double
    public let ell: Double
    public let kRes: Double
    public let substrateMode: SubstrateMode1D
    public let lam2: Double
    public let kInt: Double
    public let interfacePlasticity: SubstratePlasticityKind
    public let interfaceYieldStress: Double
    public let interfaceHardeningH: Double
    public let substrate: SubstrateMaterial1D

    public let irreversible: Bool
    public let irreversibilityMode: PhaseFieldIrreversibilityMode
    public let crackLockThreshold: Double
    public let notchKind: PhaseField1DNotchKind

    public let gcDisorderSigma: Double
    public let gcCorrelationLength: Double
    public let gcDisorderSeed: UInt64
    public let gcElem: [Double]
    public let gcNodes: [Double]

    public let mesh: LineMesh1D
    public let subMesh: LineMesh1D?

    public let nFilmDOFs: Int
    public let nSubDOFs: Int
    public let isDeformableSubstrate: Bool
    public let hasHeterogeneousGc: Bool

    public let kConstFilm: SparseSymmetricCSC
    public let kConstFilmBanded: UpperBandedMatrix?
    public let at1LinearAlphaForce: [Double]
    private let metricS: SymmetricStiffness
    private let coupledBilayerPattern: SparseSymmetricPattern?

    // MARK: - VariationalModel Conformance

    public let spatialDimension: Int = 1
    public var nFreeDOFs: Int { nFilmDOFs + nSubDOFs }
    public var referenceElementCount: Int { mesh.ne }
    public var metricMatrix: SymmetricStiffness { metricS }
    public let formulation: FormulationKind = .phaseField1D
    public let parameterLabel: String = "ε̄"
    public let fieldLabel: String = "α(X)"
    public let forceLabel: String = "σ"
    public var hasTrivialBranch: Bool { !damageLaw.requiresIrreversibility && !irreversible && notchKind == .none && !hasHeterogeneousGc && !usesPlasticHistory }
    public var supportsGoldstoneTranslation: Bool {
        mesh.bc == .periodic && !hasHeterogeneousGc && notchKind == .none && !usesPlasticHistory
    }
    public var hasPeriodicTransverseSymmetry: Bool { mesh.bc == .periodic && !hasHeterogeneousGc && notchKind == .none }
    public var periodicMultiplicityCap: Int { mesh.bc == .periodic ? 2 : 1 }
    public let spinodalInterval1D: (Double, Double)? = nil
    public let defaultGoldstonePinDOFs: [Int] = []

    public var usesInterfaceSlipHistory: Bool {
        substrateMode != .none && kInt > 0.0 && interfacePlasticity == .elastoplastic
    }
    public var usesSubstratePlasticHistory: Bool {
        substrateMode == .deformableContinuum && substrate.isPlastic
    }
    public var usesPlasticHistory: Bool {
        usesInterfaceSlipHistory || usesSubstratePlasticHistory
    }

    public init(
        youngE: Double = 1.0,
        pfKind: PhaseFieldModelKind = .at2,
        damageLawConfig: PhaseFieldDamageLawConfig = .standardQuadratic,
        splitKind: PhaseField1DSplitKind = .isotropic,
        gc: Double = 0.1,
        ell: Double = 0.04,
        kRes: Double = 1e-6,
        substrateMode: SubstrateMode1D = .none,
        lam2: Double = 0.1,
        interfacePlasticity: SubstratePlasticityKind = .linearElastic,
        interfaceYieldStress: Double = 0.2,
        interfaceHardeningH: Double = 0.0,
        substrate: SubstrateMaterial1D = SubstrateMaterial1D(),
        irreversible: Bool = true,
        irreversibilityMode: PhaseFieldIrreversibilityMode = .monotoneEverywhere,
        crackLockThreshold: Double = 0.95,
        notchKind: PhaseField1DNotchKind = .none,
        gcDisorderSigma: Double = 0.0,
        gcCorrelationLength: Double = 0.1,
        gcDisorderSeed: UInt64 = 42,
        ne: Int = 200,
        lengthL: Double = 1.0,
        bc: EdgeBC1D = .dirichlet,
        meshBeta: Double = 0.0,
        meshCenterGraded: Bool = false
    ) {
        let safeE = max(1e-6, youngE.isFinite ? youngE : 1.0)
        let safeGc = max(1e-8, gc.isFinite ? gc : 0.1)
        let safeEll = max(1e-4, ell.isFinite ? ell : 0.04)
        let safeKRes = max(1e-10, min(0.05, kRes.isFinite ? kRes : 1e-6))
        let safeLam2 = (lam2.isFinite && lam2 >= 1e-4) ? lam2 : 0.1
        let safeKInt = (substrateMode == .none || !lam2.isFinite) ? 0.0 : (1.0 / (safeLam2 * safeLam2))

        self.youngE = safeE
        self.pfKind = pfKind
        self.damageLawConfig = damageLawConfig
        let compiledLaw = CompiledDamageLaw.resolve(
            config: damageLawConfig,
            pfKind: pfKind,
            youngE: safeE,
            gc: safeGc,
            ell: safeEll
        )
        self.damageLaw = compiledLaw
        self.splitKind = splitKind
        self.gc = safeGc
        self.ell = safeEll
        self.kRes = safeKRes
        self.substrateMode = substrateMode
        self.lam2 = (safeKInt <= 0.0) ? .infinity : safeLam2
        self.kInt = safeKInt
        self.interfacePlasticity = interfacePlasticity
        self.interfaceYieldStress = max(1e-8, interfaceYieldStress.isFinite ? interfaceYieldStress : 0.2)
        self.interfaceHardeningH = max(0.0, interfaceHardeningH.isFinite ? interfaceHardeningH : 0.0)
        self.substrate = substrate
        self.irreversible = compiledLaw.requiresIrreversibility ? true : irreversible
        self.irreversibilityMode = irreversibilityMode
        self.crackLockThreshold = min(0.999, max(0.5, crackLockThreshold.isFinite ? crackLockThreshold : 0.95))
        self.notchKind = notchKind

        let safeSigmaG = max(0.0, min(1.5, gcDisorderSigma.isFinite ? gcDisorderSigma : 0.0))
        let safeCorr = max(1e-4, gcCorrelationLength.isFinite ? gcCorrelationLength : 0.1)
        self.gcDisorderSigma = safeSigmaG
        self.gcCorrelationLength = safeCorr
        self.gcDisorderSeed = gcDisorderSeed

        let isDef = (substrateMode == .deformableContinuum)
        self.isDeformableSubstrate = isDef

        // On freestanding/zero-interface periodic bar, pin rigid u_f(0) = 0. On spring-coupled periodic bar, pin u_s(0) = 0 on subMesh.
        let filmMesh = LineMesh1D(
            ne: ne,
            lengthL: lengthL,
            bc: bc,
            pinRigidMode: (bc == .periodic && safeKInt <= 0.0),
            meshBeta: meshBeta,
            meshCenterGraded: meshCenterGraded
        )
        self.mesh = filmMesh

        let sMesh: LineMesh1D? = isDef
            ? LineMesh1D(
                ne: ne,
                lengthL: lengthL,
                bc: bc,
                pinRigidMode: (bc == .periodic),
                meshBeta: meshBeta,
                meshCenterGraded: meshCenterGraded
            )
            : nil
        self.subMesh = sMesh

        let nf = filmMesh.nFree
        let ns = sMesh?.nFreeU ?? 0
        self.nFilmDOFs = nf
        self.nSubDOFs = ns

        // Generate 1D toughness field G_c(X)
        let nElems = filmMesh.elements.count
        var elemGc = [Double](repeating: safeGc, count: nElems)
        var nodeGc = [Double](repeating: safeGc, count: filmMesh.nNodes)
        if safeSigmaG > 1e-6 {
            let (eg, ng) = Self.generateLogNormalGcField(
                mesh: filmMesh, gcMean: safeGc, sigmaG: safeSigmaG, corrLength: safeCorr, seed: gcDisorderSeed
            )
            elemGc = eg
            nodeGc = ng
            self.hasHeterogeneousGc = true
        } else {
            self.hasHeterogeneousGc = false
        }
        self.gcElem = elemGc
        self.gcNodes = nodeGc

        // Constant film fracture gradient stiffness matrix (+ linear elastic Winkler term on stiff substrate)
        // Note: local dissipation w'(alpha), w''(alpha) is evaluated at Gauss points for general g(alpha), w(alpha).
        let ellOverCw = safeEll / compiledLaw.cw
        let invCwEll = 1.0 / (compiledLaw.cw * safeEll)
        var kC = SparseSymmetricCSC(pattern: filmMesh.patternCoupled)
        var kCBand = (bc == .dirichlet) ? UpperBandedMatrix(n: nf, bw: 3) : nil
        var fAt1 = [Double](repeating: 0.0, count: nf)

        for e in 0..<nElems {
            let elem = filmMesh.elements[e]
            let gcE = elemGc[e]
            let cGradA = 2.0 * gcE * ellOverCw
            let linF = gcE * invCwEll
            let kWink = (substrateMode == .stiffWinkler && interfacePlasticity == .linearElastic) ? safeKInt : 0.0

            for gp in elem.gaussPoints {
                let wt = gp.weight
                let nArr = [gp.n0, gp.n1]
                let dArr = [gp.dNdx0, gp.dNdx1]

                for a in 0..<elem.activeCoupledDOFs.count {
                    let slot = elem.activeCoupledSlots[a]
                    if slot >= 2 {
                        let dofA = elem.activeCoupledDOFs[a]
                        fAt1[dofA] += wt * linF * nArr[slot - 2]
                    }
                }

                var idxC = 0
                for a in 0..<elem.activeCoupledDOFs.count {
                    let da = elem.activeCoupledDOFs[a]
                    let sa = elem.activeCoupledSlots[a]
                    let compA = sa < 2 ? 0 : 1
                    let locA = sa & 1
                    for b in a..<elem.activeCoupledDOFs.count {
                        let db = elem.activeCoupledDOFs[b]
                        let sb = elem.activeCoupledSlots[b]
                        let compB = sb < 2 ? 0 : 1
                        let locB = sb & 1
                        let idx = elem.scatterCoupled[idxC]
                        idxC += 1
                        guard compA == compB else { continue }
                        let val: Double
                        if compA == 0 {
                            val = wt * kWink * nArr[locA] * nArr[locB]
                        } else {
                            val = wt * (cGradA * dArr[locA] * dArr[locB])
                        }
                        if val != 0.0 {
                            kC.values[idx] += val
                            if kCBand != nil {
                                kCBand![min(da, db), max(da, db)] += val
                            }
                        }
                    }
                }
            }
        }
        self.kConstFilm = kC
        self.kConstFilmBanded = kCBand
        self.at1LinearAlphaForce = fAt1

        // Metric S and optional coupled bilayer CSC pattern
        if isDef, let sm = sMesh {
            let tot = nf + ns
            var cols = Array(repeating: [Int](), count: tot)
            let fPat = filmMesh.patternCoupled
            for j in 0..<nf {
                for p in fPat.colStarts[j]..<fPat.colStarts[j + 1] {
                    cols[j].append(Int(fPat.rowIndices[p]))
                }
            }
            let sPat = sm.patternU
            for j in 0..<ns {
                for p in sPat.colStarts[j]..<sPat.colStarts[j + 1] {
                    cols[nf + j].append(nf + Int(sPat.rowIndices[p]))
                }
            }
            // Add (w^f, w^s) cross-coupling pairs on every element
            for e in 0..<nElems {
                let fe = filmMesh.elements[e]
                let se = sm.elements[e]
                for a in 0..<fe.activeCoupledDOFs.count where fe.activeCoupledSlots[a] < 2 {
                    let df = fe.activeCoupledDOFs[a]
                    for b in 0..<se.activeUDOFs.count {
                        let ds = nf + se.activeUDOFs[b]
                        cols[max(df, ds)].append(min(df, ds))
                    }
                }
            }
            let fullPat = SparseSymmetricPattern(n: tot, upperColumnRows: cols)
            self.coupledBilayerPattern = fullPat

            var sFull = SparseSymmetricCSC(pattern: fullPat)
            for j in 0..<nf {
                for p in fPat.colStarts[j]..<fPat.colStarts[j + 1] {
                    let r = Int(fPat.rowIndices[p])
                    sFull[r, j] = filmMesh.SCoupled.values[p]
                }
            }
            let sSubPeriodicFloor = (bc == .periodic && !sm.pinRigidMode) ? 1e-2 : 0.0
            for j in 0..<ns {
                for p in sPat.colStarts[j]..<sPat.colStarts[j + 1] {
                    let r = Int(sPat.rowIndices[p])
                    sFull[nf + r, nf + j] = sm.K1U.values[p] + sSubPeriodicFloor * sm.M0U.values[p]
                }
            }
            self.metricS = .sparse(sFull)
        } else {
            self.coupledBilayerPattern = nil
            if let sBand = filmMesh.SCoupledBanded {
                self.metricS = .banded(sBand)
            } else {
                self.metricS = .sparse(filmMesh.SCoupled)
            }
        }
    }

    // MARK: - Spatially Correlated Log-Normal G_c(X)

    private static func generateLogNormalGcField(
        mesh: LineMesh1D,
        gcMean: Double,
        sigmaG: Double,
        corrLength: Double,
        seed: UInt64
    ) -> (elemGc: [Double], nodeGc: [Double]) {
        let ne = mesh.ne
        let len = mesh.lengthL
        let nModes = min(96, max(16, ne / 2))
        var rng = seed ^ 0x9E37_79B9_7F4A_7C15
        func nextU() -> UInt64 {
            rng &+= 0x9E37_79B9_7F4A_7C15
            var z = rng
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        func next01() -> Double {
            max(1e-15, min(1.0 - 1e-15, Double(nextU() >> 11) * (1.0 / 9007199254740992.0)))
        }
        func nextNormal() -> Double {
            sqrt(-2.0 * log(next01())) * cos(2.0 * .pi * next01())
        }

        // Karhunen-Loeve / spectral cosine synthesis with Gaussian kernel exp(-0.5 * (k * corrLength)^2)
        var modes: [(k: Double, a: Double, b: Double)] = []
        modes.reserveCapacity(nModes)
        var weightSum = 0.0
        for m in 1...nModes {
            let k = 2.0 * .pi * Double(m) / len
            let spec = exp(-0.5 * k * k * corrLength * corrLength)
            if spec < 1e-10 { break }
            let amp = sqrt(spec)
            modes.append((k: k, a: amp * nextNormal(), b: amp * nextNormal()))
            weightSum += spec
        }
        let normFactor = weightSum > 1e-15 ? (1.0 / sqrt(weightSum)) : 1.0

        func evalGcAt(_ x: Double) -> Double {
            var eta = 0.0
            for m in modes {
                eta += m.a * cos(m.k * x) + m.b * sin(m.k * x)
            }
            eta *= normFactor
            let clamped = max(-4.0, min(4.0, eta))
            return gcMean * exp(sigmaG * clamped - 0.5 * sigmaG * sigmaG)
        }

        var eg = [Double](repeating: gcMean, count: ne)
        for e in 0..<ne {
            let xm = 0.5 * (mesh.nodes[e] + mesh.nodes[e + 1])
            eg[e] = evalGcAt(xm)
        }
        var ng = [Double](repeating: gcMean, count: mesh.nNodes)
        for nd in 0..<mesh.nNodes {
            ng[nd] = evalGcAt(mesh.nodes[nd])
        }
        return (eg, ng)
    }

    // MARK: - Film Split & Homogeneous Branch

    @inlinable
    func evalFilmPoint(eps: Double) -> (psiPlus: Double, psiMinus: Double, sigPlus: Double, sigMinus: Double, cPlus: Double, cMinus: Double) {
        switch splitKind {
        case .tensionCompression:
            if eps >= 0.0 {
                let s = youngE * eps
                return (0.5 * s * eps, 0.0, s, 0.0, youngE, 0.0)
            } else {
                let s = youngE * eps
                return (0.0, 0.5 * s * eps, 0.0, s, 0.0, youngE)
            }
        case .isotropic:
            let s = youngE * eps
            return (0.5 * s * eps, 0.0, s, 0.0, youngE, 0.0)
        }
    }

    public func homogeneousAlpha(mu: Double) -> Double {
        let ev = evalFilmPoint(eps: mu)
        return damageLaw.homogeneousAlpha(psiPlus: ev.psiPlus, gc: gc, ell: ell).alpha
    }

    public func homogeneousState(mu: Double) -> [Double] {
        var z = [Double](repeating: 0.0, count: nFreeDOFs)
        let aHom = homogeneousAlpha(mu: mu)
        if aHom != 0.0 {
            for da in mesh.alphaNodeToCoupled {
                z[da] = aHom
            }
        }
        return z
    }

    public func homogeneousEnergy(mu: Double) -> Double {
        let a = homogeneousAlpha(mu: mu)
        let evF = evalFilmPoint(eps: mu)
        let gVal = damageLaw.evalG(a).v + kRes
        let wAlpha = damageLaw.evalW(a).v
        var e = gVal * evF.psiPlus + evF.psiMinus + (gc / (damageLaw.cw * ell)) * wAlpha
        if isDeformableSubstrate {
            let evS = substrate.evaluate(eps: mu, epOld: 0.0, pOld: 0.0)
            e += substrate.thicknessRatio * evS.energy
        }
        return e
    }

    public func initialDamageLowerBound() -> [Double] {
        var lower = [Double](repeating: 0.0, count: mesh.nNodes)
        guard notchKind != .none else { return lower }
        let len = mesh.lengthL
        let hw = max(mesh.he.max() ?? (len / Double(mesh.ne)), 0.75 * ell)
        let centers: [Double] = (notchKind == .centerNotch)
            ? [0.5 * len]
            : [0.25 * len, 0.75 * len]
        for nd in 0..<mesh.nNodes {
            let x = mesh.nodes[nd]
            for c in centers {
                var d = abs(x - c)
                if mesh.bc == .periodic {
                    d = min(d, len - d)
                }
                if d <= hw {
                    let val = exp(-(d * d) / (0.35 * hw * hw))
                    if val > lower[nd] { lower[nd] = min(0.995, val) }
                }
            }
        }
        return lower
    }

    public func makeZeroSubstratePlasticHistory() -> PlasticHistory1D {
        PlasticHistory1D.zero(nGaussPoints: LineMesh1D.nGauss * mesh.elements.count)
    }

    public func makeZeroInterfaceSlipHistory() -> InterfaceSlipHistory1D {
        InterfaceSlipHistory1D.zero(nGaussPoints: LineMesh1D.nGauss * mesh.elements.count)
    }

    // MARK: - Gradient, Energy & Variational Tangent Evaluation

    public struct GradientEval1D: Sendable {
        public let valid: Bool
        public let energy: Double
        public let force: Double          // Variational total stress sigma_tot = sigma_film + eta_h * sigma_sub
        public let filmStress: Double
        public let substrateStress: Double
        public let gradient: [Double]
        public let elasticEnergy: Double
        public let fractureEnergy: Double
        public let substrateEnergy: Double
        public let interfaceEnergy: Double
        public let maxDamage: Double
        public let crackCountEstimate: Double
        public let normW2: Double
    }

    public func evalEnergyAndGradient(
        zFree: [Double],
        mu: Double,
        subPlasticHistory: PlasticHistory1D? = nil,
        intSlipHistory: InterfaceSlipHistory1D? = nil
    ) -> GradientEval1D {
        let nTot = nFreeDOFs
        guard mu.isFinite, zFree.count == nTot, zFree.allSatisfy(\.isFinite) else {
            return GradientEval1D(
                valid: false, energy: .nan, force: .nan, filmStress: .nan, substrateStress: .nan,
                gradient: [], elasticEnergy: .nan, fractureEnergy: .nan,
                substrateEnergy: .nan, interfaceEnergy: .nan,
                maxDamage: .nan, crackCountEstimate: .nan, normW2: .nan
            )
        }

        let invCwEll = 1.0 / (damageLaw.cw * ell)
        let ellOverCw = ell / damageLaw.cw
        let nElems = mesh.elements.count
        let nGP = LineMesh1D.nGauss * nElems
        let pHist = (usesSubstratePlasticHistory && subPlasticHistory?.count == nGP) ? subPlasticHistory : nil
        let iHist = (usesInterfaceSlipHistory && intSlipHistory?.count == nGP) ? intSlipHistory : nil

        var grad = [Double](repeating: 0.0, count: nTot)
        let zFilm = (nSubDOFs > 0) ? Array(zFree[0..<nFilmDOFs]) : zFree
        let kConstGrad = kConstFilm.matVec(zFilm)
        for i in 0..<nFilmDOFs { grad[i] = kConstGrad[i] }

        var eElF = 0.0, eFr = 0.0, eSub = 0.0, eInt = 0.0
        var sFilm = 0.0, sSub = 0.0, gCrk = 0.0, nW2 = 0.0
        var maxA = 0.0
        for nd in 0..<mesh.nNodes {
            let av = zFree[mesh.alphaNodeToCoupled[nd]]
            if av > maxA { maxA = av }
        }

        let etaH = substrate.thicknessRatio
        let fuDOF = mesh.uDOF
        let faDOF = mesh.alphaDOF
        let suSubDOF = subMesh?.uSubDOF

        for ei in 0..<nElems {
            let elem = mesh.elements[ei]
            let gcE = gcElem[ei]
            let n0 = elem.leftNode
            let n1 = elem.rightNode

            let wf0 = fuDOF[n0] >= 0 ? zFree[fuDOF[n0]] : 0.0
            let wf1 = fuDOF[n1] >= 0 ? zFree[fuDOF[n1]] : 0.0
            let a0 = zFree[faDOF[n0]]
            let a1 = zFree[faDOF[n1]]

            let sDof0 = (suSubDOF != nil && suSubDOF![n0] >= 0) ? (nFilmDOFs + suSubDOF![n0]) : -1
            let sDof1 = (suSubDOF != nil && suSubDOF![n1] >= 0) ? (nFilmDOFs + suSubDOF![n1]) : -1
            let ws0 = sDof0 >= 0 ? zFree[sDof0] : 0.0
            let ws1 = sDof1 >= 0 ? zFree[sDof1] : 0.0

            let gpBase = ei * LineMesh1D.nGauss
            for gIdx in 0..<elem.gaussPoints.count {
                let gp = elem.gaussPoints[gIdx]
                let wt = gp.weight
                let flatGP = gpBase + gIdx

                let wfVal = gp.n0 * wf0 + gp.n1 * wf1
                let wfX = gp.dNdx0 * wf0 + gp.dNdx1 * wf1
                let aVal = gp.n0 * a0 + gp.n1 * a1
                let aX = gp.dNdx0 * a0 + gp.dNdx1 * a1

                let evF = evalFilmPoint(eps: mu + wfX)
                let gJ = damageLaw.evalG(aVal)
                let wJ = damageLaw.evalW(aVal)
                let gDeg = gJ.v + kRes
                let dgDeg = gJ.d1

                let sigF = gDeg * evF.sigPlus + evF.sigMinus
                eElF += wt * (gDeg * evF.psiPlus + evF.psiMinus)
                let geomDens = invCwEll * wJ.v + ellOverCw * (aX * aX)
                gCrk += wt * geomDens
                eFr += wt * (gcE * geomDens)
                sFilm += wt * sigF
                nW2 += wt * (wfVal * wfVal)

                let dPsiDa = dgDeg * evF.psiPlus + gcE * invCwEll * wJ.d1

                var intT = 0.0
                if substrateMode == .stiffWinkler && kInt > 0.0 {
                    if interfacePlasticity == .linearElastic {
                        eInt += wt * 0.5 * kInt * wfVal * wfVal
                        // kConstFilm already scatters linear Winkler traction!
                    } else {
                        let iRes = InterfaceLaw1D.evaluate(
                            w: wfVal,
                            wpOld: iHist?.wp[flatGP] ?? 0.0,
                            pOld: iHist?.p[flatGP] ?? 0.0,
                            kInt: kInt,
                            law: interfacePlasticity,
                            tauY: interfaceYieldStress,
                            hardH: interfaceHardeningH
                        )
                        eInt += wt * iRes.energy
                        intT = iRes.traction
                    }
                } else if isDeformableSubstrate {
                    let wsVal = gp.n0 * ws0 + gp.n1 * ws1
                    let wsX = gp.dNdx0 * ws0 + gp.dNdx1 * ws1
                    let evS = substrate.evaluate(
                        eps: mu + wsX,
                        epOld: pHist?.ep[flatGP] ?? 0.0,
                        pOld: pHist?.p[flatGP] ?? 0.0
                    )
                    eSub += wt * etaH * evS.energy
                    sSub += wt * evS.stress

                    if kInt > 0.0 {
                        let dw = wfVal - wsVal
                        let iRes = InterfaceLaw1D.evaluate(
                            w: dw,
                            wpOld: iHist?.wp[flatGP] ?? 0.0,
                            pOld: iHist?.p[flatGP] ?? 0.0,
                            kInt: kInt,
                            law: interfacePlasticity,
                            tauY: interfaceYieldStress,
                            hardH: interfaceHardeningH
                        )
                        eInt += wt * iRes.energy
                        intT = iRes.traction
                    }

                    let ss = etaH * evS.stress
                    if sDof0 >= 0 { grad[sDof0] += wt * (ss * gp.dNdx0 - intT * gp.n0) }
                    if sDof1 >= 0 { grad[sDof1] += wt * (ss * gp.dNdx1 - intT * gp.n1) }
                }

                if fuDOF[n0] >= 0 { grad[fuDOF[n0]] += wt * (sigF * gp.dNdx0 + intT * gp.n0) }
                if fuDOF[n1] >= 0 { grad[fuDOF[n1]] += wt * (sigF * gp.dNdx1 + intT * gp.n1) }
                grad[faDOF[n0]] += wt * (dPsiDa * gp.n0)
                grad[faDOF[n1]] += wt * (dPsiDa * gp.n1)
            }
        }

        let totEnergy = eElF + eFr + eSub + eInt
        let totForce = sFilm + etaH * sSub
        return GradientEval1D(
            valid: totEnergy.isFinite && totForce.isFinite && grad.allSatisfy(\.isFinite),
            energy: totEnergy,
            force: totForce,
            filmStress: sFilm,
            substrateStress: sSub,
            gradient: grad,
            elasticEnergy: eElF + eSub + eInt,
            fractureEnergy: eFr,
            substrateEnergy: eSub,
            interfaceEnergy: eInt,
            maxDamage: maxA,
            crackCountEstimate: gCrk * mesh.lengthL,
            normW2: sqrt(max(0.0, nW2))
        )
    }

    /// Full VariationalModel evaluation including exact analytical tangent stiffness (`SymmetricStiffness`)
    /// and `residualMu` for Keller continuation and active-set PDAS inertia checks.
    public func evalState(wFree zFree: [Double], mu: Double, needJac: Bool = true) -> EvalState {
        evalState(wFree: zFree, mu: mu, needJac: needJac, subPlasticHistory: nil, intSlipHistory: nil)
    }

    public func evalState(
        wFree zFree: [Double],
        mu: Double,
        needJac: Bool = true,
        subPlasticHistory: PlasticHistory1D? = nil,
        intSlipHistory: InterfaceSlipHistory1D? = nil
    ) -> EvalState {
        let ge = evalEnergyAndGradient(
            zFree: zFree, mu: mu, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
        )
        guard ge.valid else { return .invalid }

        var stiffOut: SymmetricStiffness? = nil
        var rMuOut: [Double]? = nil

        if needJac {
            let nTot = nFreeDOFs
            let useBanded = !isDeformableSubstrate && (kConstFilmBanded != nil)
            var kBand = useBanded ? kConstFilmBanded! : UpperBandedMatrix(n: 0, bw: 3)
            let sparsePat = isDeformableSubstrate ? coupledBilayerPattern! : mesh.patternCoupled
            var kSparse = useBanded ? SparseSymmetricCSC(pattern: mesh.patternCoupled) : SparseSymmetricCSC(pattern: sparsePat)
            if !useBanded && !isDeformableSubstrate {
                kSparse = kConstFilm
            } else if !useBanded && isDeformableSubstrate {
                let fPat = mesh.patternCoupled
                for j in 0..<nFilmDOFs {
                    for p in fPat.colStarts[j]..<fPat.colStarts[j + 1] {
                        kSparse[Int(fPat.rowIndices[p]), j] = kConstFilm.values[p]
                    }
                }
            }
            var rMu = [Double](repeating: 0.0, count: nTot)

            let nElems = mesh.elements.count
            let nGP = LineMesh1D.nGauss * nElems
            let pHist = (usesSubstratePlasticHistory && subPlasticHistory?.count == nGP) ? subPlasticHistory : nil
            let iHist = (usesInterfaceSlipHistory && intSlipHistory?.count == nGP) ? intSlipHistory : nil
            let etaH = substrate.thicknessRatio
            let fuDOF = mesh.uDOF
            let faDOF = mesh.alphaDOF
            let suSubDOF = subMesh?.uSubDOF

            @inline(__always)
            func addK(_ i: Int, _ j: Int, _ val: Double) {
                guard val != 0.0 else { return }
                let r = min(i, j), c = max(i, j)
                if useBanded {
                    kBand[r, c] += val
                } else {
                    kSparse[r, c] += val
                }
            }

            for ei in 0..<nElems {
                let elem = mesh.elements[ei]
                let gcE = gcElem[ei]
                let locScale1D = gcE / (damageLaw.cw * ell)
                let n0 = elem.leftNode
                let n1 = elem.rightNode
                let wf0 = fuDOF[n0] >= 0 ? zFree[fuDOF[n0]] : 0.0
                let wf1 = fuDOF[n1] >= 0 ? zFree[fuDOF[n1]] : 0.0
                let a0 = zFree[faDOF[n0]]
                let a1 = zFree[faDOF[n1]]
                let sDof0 = (suSubDOF != nil && suSubDOF![n0] >= 0) ? (nFilmDOFs + suSubDOF![n0]) : -1
                let sDof1 = (suSubDOF != nil && suSubDOF![n1] >= 0) ? (nFilmDOFs + suSubDOF![n1]) : -1
                let ws0 = sDof0 >= 0 ? zFree[sDof0] : 0.0
                let ws1 = sDof1 >= 0 ? zFree[sDof1] : 0.0

                let gpBase = ei * LineMesh1D.nGauss
                for gIdx in 0..<elem.gaussPoints.count {
                    let gp = elem.gaussPoints[gIdx]
                    let wt = gp.weight
                    let flatGP = gpBase + gIdx

                    let wfVal = gp.n0 * wf0 + gp.n1 * wf1
                    let wfX = gp.dNdx0 * wf0 + gp.dNdx1 * wf1
                    let aVal = gp.n0 * a0 + gp.n1 * a1
                    let evF = evalFilmPoint(eps: mu + wfX)
                    let gJ = damageLaw.evalG(aVal)
                    let wJ = damageLaw.evalW(aVal)
                    let gDeg = gJ.v + kRes
                    let dgDeg = gJ.d1

                    let kEE = gDeg * evF.cPlus + evF.cMinus
                    let kEA = dgDeg * evF.sigPlus
                    let kAA = gJ.d2 * evF.psiPlus + locScale1D * wJ.d2

                    let fDOFs = [fuDOF[n0], fuDOF[n1]]
                    let aDOFs = [faDOF[n0], faDOF[n1]]
                    let nArr = [gp.n0, gp.n1]
                    let dArr = [gp.dNdx0, gp.dNdx1]

                    // rMu for film u and alpha
                    for i in 0..<2 {
                        if fDOFs[i] >= 0 { rMu[fDOFs[i]] += wt * kEE * dArr[i] }
                        rMu[aDOFs[i]] += wt * kEA * nArr[i]
                    }

                    // Stiffness blocks K_uf_uf, K_uf_alpha, K_alpha_alpha
                    for i in 0..<2 {
                        for j in i..<2 {
                            addK(aDOFs[i], aDOFs[j], wt * kAA * nArr[i] * nArr[j])
                            if fDOFs[i] >= 0 && fDOFs[j] >= 0 {
                                addK(fDOFs[i], fDOFs[j], wt * kEE * dArr[i] * dArr[j])
                            }
                        }
                        if fDOFs[i] >= 0 {
                            for j in 0..<2 {
                                addK(fDOFs[i], aDOFs[j], wt * kEA * dArr[i] * nArr[j])
                            }
                        }
                    }

                    if substrateMode == .stiffWinkler && kInt > 0.0 && interfacePlasticity != .linearElastic {
                        let iRes = InterfaceLaw1D.evaluate(
                            w: wfVal,
                            wpOld: iHist?.wp[flatGP] ?? 0.0,
                            pOld: iHist?.p[flatGP] ?? 0.0,
                            kInt: kInt,
                            law: interfacePlasticity,
                            tauY: interfaceYieldStress,
                            hardH: interfaceHardeningH
                        )
                        for i in 0..<2 where fDOFs[i] >= 0 {
                            for j in i..<2 where fDOFs[j] >= 0 {
                                addK(fDOFs[i], fDOFs[j], wt * iRes.tangent * nArr[i] * nArr[j])
                            }
                        }
                    } else if isDeformableSubstrate {
                        let wsVal = gp.n0 * ws0 + gp.n1 * ws1
                        let wsX = gp.dNdx0 * ws0 + gp.dNdx1 * ws1
                        let evS = substrate.evaluate(
                            eps: mu + wsX,
                            epOld: pHist?.ep[flatGP] ?? 0.0,
                            pOld: pHist?.p[flatGP] ?? 0.0
                        )
                        let sDOFs = [sDof0, sDof1]
                        let kSS = etaH * evS.tangentModulus
                        for i in 0..<2 where sDOFs[i] >= 0 {
                            rMu[sDOFs[i]] += wt * kSS * dArr[i]
                            for j in i..<2 where sDOFs[j] >= 0 {
                                addK(sDOFs[i], sDOFs[j], wt * kSS * dArr[i] * dArr[j])
                            }
                        }
                        if kInt > 0.0 {
                            let iRes = InterfaceLaw1D.evaluate(
                                w: wfVal - wsVal,
                                wpOld: iHist?.wp[flatGP] ?? 0.0,
                                pOld: iHist?.p[flatGP] ?? 0.0,
                                kInt: kInt,
                                law: interfacePlasticity,
                                tauY: interfaceYieldStress,
                                hardH: interfaceHardeningH
                            )
                            let kT = iRes.tangent
                            for i in 0..<2 {
                                for j in i..<2 {
                                    if fDOFs[i] >= 0 && fDOFs[j] >= 0 {
                                        addK(fDOFs[i], fDOFs[j], wt * kT * nArr[i] * nArr[j])
                                    }
                                    if sDOFs[i] >= 0 && sDOFs[j] >= 0 {
                                        addK(sDOFs[i], sDOFs[j], wt * kT * nArr[i] * nArr[j])
                                    }
                                }
                                if fDOFs[i] >= 0 {
                                    for j in 0..<2 where sDOFs[j] >= 0 {
                                        addK(fDOFs[i], sDOFs[j], -wt * kT * nArr[i] * nArr[j])
                                    }
                                }
                            }
                        }
                    }
                }
            }

            stiffOut = useBanded ? .banded(kBand) : .sparse(kSparse)
            rMuOut = rMu
        }

        let extra = stateExtra(from: ge, zFree: zFree, mu: mu)
        return EvalState(
            valid: true,
            energy: ge.energy,
            force: ge.force,
            residual: ge.gradient,
            stiffness: stiffOut,
            residualMu: rMuOut,
            extra: extra
        )
    }

    public func stateExtra(from ge: GradientEval1D, zFree: [Double], mu: Double) -> StateExtra {
        let eHom = homogeneousEnergy(mu: mu)
        var meanA = 0.0
        for elem in mesh.elements {
            let a0 = zFree[mesh.alphaDOF[elem.leftNode]]
            let a1 = zFree[mesh.alphaDOF[elem.rightNode]]
            for gp in elem.gaussPoints {
                meanA += gp.weight * (gp.n0 * a0 + gp.n1 * a1)
            }
        }
        let aL = zFree[mesh.alphaDOF[0]]
        let aR = zFree[mesh.alphaDOF[mesh.bc == .periodic ? 0 : (mesh.nNodes - 1)]]
        let aMid = zFree[mesh.alphaDOF[mesh.nNodes / 2]]
        var minA = Double.infinity
        for nd in 0..<mesh.nNodes {
            let av = zFree[mesh.alphaNodeToCoupled[nd]]
            if av < minA { minA = av }
        }

        return StateExtra(
            eHom: eHom,
            dE: ge.energy - eHom,
            maxField: ge.maxDamage,
            minField: minA.isFinite ? minA : 0.0,
            phiL1: meanA,
            normL2: ge.normW2,
            fieldLeft: aL,
            fieldRight: aR,
            fieldMid: aMid,
            lam: 1.0 + mu,
            p: mu,
            deviceForceP: ge.force,
            betaS: .nan,
            nuS: .nan,
            transverseNormL2: 0.0,
            maxDamage: ge.maxDamage,
            crackLength: ge.crackCountEstimate,
            elasticEnergy: ge.elasticEnergy,
            fractureEnergy: ge.fractureEnergy,
            filmStress: isDeformableSubstrate ? ge.filmStress : .nan
        )
    }

    // MARK: - Block-SPD Preconditioner Assembly (2-Block or 3-Block)

    func assembleBlockSPDPreconditioner(
        zFree: [Double],
        mu: Double,
        undamaged: Bool,
        alphaDiagExtra: [Double]? = nil,
        subPlasticHistory: PlasticHistory1D? = nil,
        intSlipHistory: InterfaceSlipHistory1D? = nil
    ) -> (kUf: SPDBlockFactor, kUs: SPDBlockFactor?, hA: SPDBlockFactor) {
        let isDirichlet = (mesh.bc == .dirichlet)
        let nUf = mesh.nFreeU
        let nA = mesh.nFreeAlpha
        let useBandedU = isDirichlet
        let useBandedA = isDirichlet

        var kUfBand = useBandedU ? UpperBandedMatrix(n: nUf, bw: 1) : UpperBandedMatrix(n: 0, bw: 1)
        var kUfSparse = useBandedU ? SparseSymmetricCSC(pattern: mesh.patternU) : SparseSymmetricCSC(pattern: mesh.patternU)
        var hABand = useBandedA ? UpperBandedMatrix(n: nA, bw: 1) : UpperBandedMatrix(n: 0, bw: 1)
        var hASparse = useBandedA ? SparseSymmetricCSC(pattern: mesh.patternAlpha) : SparseSymmetricCSC(pattern: mesh.patternAlpha)

        let nUs = subMesh?.nFreeU ?? 0
        var kUsBand = (isDeformableSubstrate && isDirichlet) ? UpperBandedMatrix(n: nUs, bw: 1) : UpperBandedMatrix(n: 0, bw: 1)
        var kUsSparse = SparseSymmetricCSC(pattern: subMesh?.patternU ?? mesh.patternU)

        let invCwEll = 1.0 / (damageLaw.cw * ell)
        let ellOverCw = ell / damageLaw.cw
        let etaH = substrate.thicknessRatio
        let nElems = mesh.elements.count
        let nGP = LineMesh1D.nGauss * nElems
        let pHist = (usesSubstratePlasticHistory && subPlasticHistory?.count == nGP) ? subPlasticHistory : nil
        let iHist = (usesInterfaceSlipHistory && intSlipHistory?.count == nGP) ? intSlipHistory : nil

        let fuSubDOF = mesh.uSubDOF
        let faDOF = mesh.alphaDOF
        let fuDOF = mesh.uDOF
        let suSubDOF = subMesh?.uSubDOF

        let cFloor = 1e-3 * youngE
        let sFloor = 1e-3 * substrate.youngE
        let uPeriodicFloor = (mesh.bc == .periodic && kInt <= 0.0 && !mesh.pinRigidMode) ? (1e-4 * youngE) : 0.0
        let subPeriodicFloor = (isDeformableSubstrate && mesh.bc == .periodic && kInt <= 0.0 && !(subMesh?.pinRigidMode ?? false)) ? (1e-4 * etaH * substrate.youngE) : 0.0

        for ei in 0..<nElems {
            let elem = mesh.elements[ei]
            let gcE = gcElem[ei]
            let n0 = elem.leftNode
            let n1 = elem.rightNode
            let wf0 = (!undamaged && fuDOF[n0] >= 0) ? zFree[fuDOF[n0]] : 0.0
            let wf1 = (!undamaged && fuDOF[n1] >= 0) ? zFree[fuDOF[n1]] : 0.0
            let a0 = undamaged ? 0.0 : zFree[faDOF[n0]]
            let a1 = undamaged ? 0.0 : zFree[faDOF[n1]]
            let ws0 = (!undamaged && suSubDOF != nil && suSubDOF![n0] >= 0) ? zFree[nFilmDOFs + suSubDOF![n0]] : 0.0
            let ws1 = (!undamaged && suSubDOF != nil && suSubDOF![n1] >= 0) ? zFree[nFilmDOFs + suSubDOF![n1]] : 0.0

            let cGradA = 2.0 * gcE * ellOverCw
            let locScale = gcE * invCwEll
            let cMassA = undamaged ? (2.0 * locScale) : 0.0
            let gpBase = ei * LineMesh1D.nGauss

            for gIdx in 0..<elem.gaussPoints.count {
                let gp = elem.gaussPoints[gIdx]
                let wt = gp.weight
                let flatGP = gpBase + gIdx
                let nArr = [gp.n0, gp.n1]
                let dArr = [gp.dNdx0, gp.dNdx1]

                let wfVal = gp.n0 * wf0 + gp.n1 * wf1
                let wfX = gp.dNdx0 * wf0 + gp.dNdx1 * wf1
                let aVal = gp.n0 * a0 + gp.n1 * a1
                let gJ = damageLaw.evalG(aVal)
                let wJ = damageLaw.evalW(aVal)
                let gDeg = max(kRes, gJ.v + kRes)

                let evF = evalFilmPoint(eps: undamaged ? 1.0 : (mu + wfX))
                let cFilmEff = undamaged ? youngE : max(cFloor, gDeg * evF.cPlus + evF.cMinus)
                let hReact = undamaged ? cMassA : max(1e-2 * locScale, gJ.d2 * max(0.0, evF.psiPlus) + locScale * wJ.d2)

                var kIntTan = kInt
                if substrateMode != .none && kInt > 0.0 && !undamaged && interfacePlasticity != .linearElastic {
                    let wsVal = gp.n0 * ws0 + gp.n1 * ws1
                    let iRes = InterfaceLaw1D.evaluate(
                        w: wfVal - (isDeformableSubstrate ? wsVal : 0.0),
                        wpOld: iHist?.wp[flatGP] ?? 0.0,
                        pOld: iHist?.p[flatGP] ?? 0.0,
                        kInt: kInt,
                        law: interfacePlasticity,
                        tauY: interfaceYieldStress,
                        hardH: interfaceHardeningH,
                        preconditionerFloor: true
                    )
                    kIntTan = iRes.tangent
                }

                // Scatter H_alpha
                let aDOFs = [n0, n1]
                for i in 0..<2 {
                    for j in i..<2 {
                        let v = wt * (cGradA * dArr[i] * dArr[j] + hReact * nArr[i] * nArr[j])
                        let r = min(aDOFs[i], aDOFs[j]), c = max(aDOFs[i], aDOFs[j])
                        if useBandedA { hABand[r, c] += v } else { hASparse[r, c] += v }
                    }
                }

                // Scatter K_uf
                let uDOFs = [fuSubDOF[n0], fuSubDOF[n1]]
                for i in 0..<2 where uDOFs[i] >= 0 {
                    for j in i..<2 where uDOFs[j] >= 0 {
                        let v = wt * (cFilmEff * dArr[i] * dArr[j] + (kIntTan + uPeriodicFloor) * nArr[i] * nArr[j])
                        let r = min(uDOFs[i], uDOFs[j]), c = max(uDOFs[i], uDOFs[j])
                        if useBandedU { kUfBand[r, c] += v } else { kUfSparse[r, c] += v }
                    }
                }

                // Scatter K_us if deformable substrate
                if isDeformableSubstrate, let suDOF = suSubDOF {
                    let sDOFs = [suDOF[n0], suDOF[n1]]
                    let wsX = gp.dNdx0 * ws0 + gp.dNdx1 * ws1
                    let eSubEff: Double
                    if undamaged || !substrate.isPlastic {
                        eSubEff = substrate.youngE
                    } else {
                        let evS = substrate.evaluate(
                            eps: mu + wsX, epOld: pHist?.ep[flatGP] ?? 0.0, pOld: pHist?.p[flatGP] ?? 0.0
                        )
                        eSubEff = max(sFloor, evS.tangentModulus)
                    }
                    let cSub = etaH * eSubEff
                    for i in 0..<2 where sDOFs[i] >= 0 {
                        for j in i..<2 where sDOFs[j] >= 0 {
                            let v = wt * (cSub * dArr[i] * dArr[j] + (kIntTan + subPeriodicFloor) * nArr[i] * nArr[j])
                            let r = min(sDOFs[i], sDOFs[j]), c = max(sDOFs[i], sDOFs[j])
                            if isDirichlet { kUsBand[r, c] += v } else { kUsSparse[r, c] += v }
                        }
                    }
                }
            }
        }

        if let extra = alphaDiagExtra, extra.count == nA {
            for nd in 0..<nA {
                if useBandedA {
                    hABand[nd, nd] += extra[nd]
                } else {
                    hASparse[nd, nd] += extra[nd]
                }
            }
        }

        let kUfFactor: SPDBlockFactor = useBandedU
            ? .banded(BandedCholeskyFactor(matrix: kUfBand))
            : .sparse(SparseCholeskyFactor(matrix: kUfSparse))
        let hAFactor: SPDBlockFactor = useBandedA
            ? .banded(BandedCholeskyFactor(matrix: hABand))
            : .sparse(SparseCholeskyFactor(matrix: hASparse))
        let kUsFactor: SPDBlockFactor? = isDeformableSubstrate
            ? (isDirichlet ? .banded(BandedCholeskyFactor(matrix: kUsBand)) : .sparse(SparseCholeskyFactor(matrix: kUsSparse)))
            : nil

        return (kUfFactor, kUsFactor, hAFactor)
    }

    /// Evaluate exact 1D damage subproblem `(energy, residual, hessian)` at fixed displacement `zFull`
    /// (used by Newton-PDAS when `damageLaw` is non-quadratic or `w(alpha)` is general).
    public func evalDamageSubproblem1D(
        alphaNodes: [Double],
        zFull: [Double],
        mu: Double,
        spdFloor: Bool = false,
        minReactionFloorScale: Double = 1e-2
    ) -> (energy: Double, residual: [Double], hessian: SparseSymmetricCSC) {
        let nNodes = mesh.nNodes
        var H = SparseSymmetricCSC(pattern: mesh.patternAlpha)
        var rhs = [Double](repeating: 0.0, count: nNodes)
        var energy = 0.0

        let invCwEll = 1.0 / (damageLaw.cw * ell)
        let ellOverCw = ell / damageLaw.cw
        let fuDOF = mesh.uDOF

        for ei in 0..<mesh.elements.count {
            let elem = mesh.elements[ei]
            let gcE = gcElem[ei]
            let locScale = gcE * invCwEll
            let cGradA = 2.0 * gcE * ellOverCw
            let n0 = elem.leftNode, n1 = elem.rightNode
            let wf0 = fuDOF[n0] >= 0 ? zFull[fuDOF[n0]] : 0.0
            let wf1 = fuDOF[n1] >= 0 ? zFull[fuDOF[n1]] : 0.0
            let a0 = alphaNodes[n0], a1 = alphaNodes[n1]
            let nodesLoc = [n0, n1]

            for gp in elem.gaussPoints {
                let wt = gp.weight
                let wfX = gp.dNdx0 * wf0 + gp.dNdx1 * wf1
                let aVal = gp.n0 * a0 + gp.n1 * a1
                let aX = gp.dNdx0 * a0 + gp.dNdx1 * a1
                let evF = evalFilmPoint(eps: mu + wfX)
                let psiP = evF.psiPlus
                let gJ = damageLaw.evalG(aVal)
                let wJ = damageLaw.evalW(aVal)

                energy += wt * ((gJ.v + kRes) * psiP + evF.psiMinus + locScale * wJ.v + gcE * ellOverCw * aX * aX)
                let rCoeff = gJ.d1 * psiP + locScale * wJ.d1
                let hRaw = gJ.d2 * psiP + locScale * wJ.d2
                let hCoeff = spdFloor ? max(minReactionFloorScale * locScale, hRaw) : hRaw

                let nArr = [gp.n0, gp.n1]
                let dArr = [gp.dNdx0, gp.dNdx1]
                for i in 0..<2 {
                    let gGrad = (i == 0 ? gp.dNdx0 : gp.dNdx1) * cGradA * aX
                    rhs[nodesLoc[i]] += wt * (rCoeff * nArr[i] + gGrad)
                    for j in i..<2 {
                        let val = wt * (cGradA * dArr[i] * dArr[j] + hCoeff * nArr[i] * nArr[j])
                        let r = min(nodesLoc[i], nodesLoc[j]), c = max(nodesLoc[i], nodesLoc[j])
                        H[r, c] += val
                    }
                }
            }
        }
        return (energy, rhs, H)
    }

    // MARK: - Incremental History Commits & Nodal Inspection

    public func commitSubstrateHistory(zFree: [Double], mu: Double, previous: PlasticHistory1D) -> PlasticHistory1D {
        guard usesSubstratePlasticHistory, let sm = subMesh else { return previous }
        var next = previous
        let nElems = mesh.elements.count
        let suSubDOF = sm.uSubDOF
        for ei in 0..<nElems {
            let elem = mesh.elements[ei]
            let n0 = elem.leftNode, n1 = elem.rightNode
            let ws0 = suSubDOF[n0] >= 0 ? zFree[nFilmDOFs + suSubDOF[n0]] : 0.0
            let ws1 = suSubDOF[n1] >= 0 ? zFree[nFilmDOFs + suSubDOF[n1]] : 0.0
            let gpBase = ei * LineMesh1D.nGauss
            for gIdx in 0..<elem.gaussPoints.count {
                let gp = elem.gaussPoints[gIdx]
                let flatGP = gpBase + gIdx
                let wsX = gp.dNdx0 * ws0 + gp.dNdx1 * ws1
                let evS = substrate.evaluate(eps: mu + wsX, epOld: previous.ep[flatGP], pOld: previous.p[flatGP])
                next.ep[flatGP] = evS.epNew
                next.p[flatGP] = evS.pNew
            }
        }
        return next
    }

    public func commitInterfaceSlipHistory(zFree: [Double], previous: InterfaceSlipHistory1D) -> InterfaceSlipHistory1D {
        guard usesInterfaceSlipHistory else { return previous }
        var next = previous
        let nElems = mesh.elements.count
        let fuDOF = mesh.uDOF
        let suSubDOF = subMesh?.uSubDOF
        for ei in 0..<nElems {
            let elem = mesh.elements[ei]
            let n0 = elem.leftNode, n1 = elem.rightNode
            let wf0 = fuDOF[n0] >= 0 ? zFree[fuDOF[n0]] : 0.0
            let wf1 = fuDOF[n1] >= 0 ? zFree[fuDOF[n1]] : 0.0
            let ws0 = (suSubDOF != nil && suSubDOF![n0] >= 0) ? zFree[nFilmDOFs + suSubDOF![n0]] : 0.0
            let ws1 = (suSubDOF != nil && suSubDOF![n1] >= 0) ? zFree[nFilmDOFs + suSubDOF![n1]] : 0.0
            let gpBase = ei * LineMesh1D.nGauss
            for gIdx in 0..<elem.gaussPoints.count {
                let gp = elem.gaussPoints[gIdx]
                let flatGP = gpBase + gIdx
                let dw = gp.n0 * (wf0 - ws0) + gp.n1 * (wf1 - ws1)
                let iRes = InterfaceLaw1D.evaluate(
                    w: dw,
                    wpOld: previous.wp[flatGP],
                    pOld: previous.p[flatGP],
                    kInt: kInt,
                    law: interfacePlasticity,
                    tauY: interfaceYieldStress,
                    hardH: interfaceHardeningH
                )
                next.wp[flatGP] = iRes.wpNew
                next.p[flatGP] = iRes.pNew
            }
        }
        return next
    }

    public func nodalPlasticFields(
        zFree: [Double],
        mu: Double,
        subHistory: PlasticHistory1D?,
        intHistory: InterfaceSlipHistory1D?
    ) -> (slip: [Float]?, subPlastic: [Float]?) {
        let wantSubP = usesSubstratePlasticHistory
        let wantSlip = usesInterfaceSlipHistory
        guard wantSubP || wantSlip else { return (nil, nil) }

        let nNodes = mesh.nNodes
        let nElems = mesh.elements.count
        var subSum = wantSubP ? [Double](repeating: 0.0, count: nNodes) : []
        var intSum = wantSlip ? [Double](repeating: 0.0, count: nNodes) : []
        var cnt = [Double](repeating: 0.0, count: nNodes)

        let fuDOF = mesh.uDOF
        let suSubDOF = subMesh?.uSubDOF
        for ei in 0..<nElems {
            let elem = mesh.elements[ei]
            let n0 = elem.leftNode, n1 = elem.rightNode
            let wf0 = fuDOF[n0] >= 0 ? zFree[fuDOF[n0]] : 0.0
            let wf1 = fuDOF[n1] >= 0 ? zFree[fuDOF[n1]] : 0.0
            let ws0 = (suSubDOF != nil && suSubDOF![n0] >= 0) ? zFree[nFilmDOFs + suSubDOF![n0]] : 0.0
            let ws1 = (suSubDOF != nil && suSubDOF![n1] >= 0) ? zFree[nFilmDOFs + suSubDOF![n1]] : 0.0
            let gpBase = ei * LineMesh1D.nGauss
            var sElem = 0.0, iElem = 0.0
            for gIdx in 0..<elem.gaussPoints.count {
                let gp = elem.gaussPoints[gIdx]
                let flatGP = gpBase + gIdx
                if wantSubP {
                    let wsX = gp.dNdx0 * ws0 + gp.dNdx1 * ws1
                    let evS = substrate.evaluate(
                        eps: mu + wsX,
                        epOld: subHistory?.ep[flatGP] ?? 0.0,
                        pOld: subHistory?.p[flatGP] ?? 0.0
                    )
                    sElem += 0.5 * evS.pNew
                }
                if wantSlip {
                    let dw = gp.n0 * (wf0 - ws0) + gp.n1 * (wf1 - ws1)
                    let iRes = InterfaceLaw1D.evaluate(
                        w: dw,
                        wpOld: intHistory?.wp[flatGP] ?? 0.0,
                        pOld: intHistory?.p[flatGP] ?? 0.0,
                        kInt: kInt,
                        law: interfacePlasticity,
                        tauY: interfaceYieldStress,
                        hardH: interfaceHardeningH
                    )
                    iElem += 0.5 * iRes.pNew
                }
            }
            if wantSubP { subSum[n0] += sElem; subSum[n1] += sElem }
            if wantSlip { intSum[n0] += iElem; intSum[n1] += iElem }
            cnt[n0] += 1.0; cnt[n1] += 1.0
        }

        let slipOut: [Float]? = wantSlip ? (0..<nNodes).map { Float(intSum[$0] / max(1.0, cnt[$0])) } : nil
        let subOut: [Float]? = wantSubP ? (0..<nNodes).map { Float(subSum[$0] / max(1.0, cnt[$0])) } : nil
        return (slipOut, subOut)
    }

    public func nodalProfile(wFree zFree: [Double], mu: Double) -> NodalProfile {
        nodalProfile(wFree: zFree, mu: mu, nodalSlip: nil, nodalSubPlastic: nil)
    }

    public func nodalProfile(
        wFree zFree: [Double],
        mu: Double,
        nodalSlip: [Float]?,
        nodalSubPlastic: [Float]?
    ) -> NodalProfile {
        let ne = mesh.ne
        let nPts = ne + 1
        let isPer = (mesh.bc == .periodic)

        var xArr = [Double](repeating: 0.0, count: nPts)
        var yArr = [Double](repeating: 0.0, count: nPts)
        var epsFArr = [Double](repeating: 0.0, count: nPts)
        var stretchArr = [Double](repeating: 0.0, count: nPts)
        var wfArr = [Double](repeating: 0.0, count: nPts)
        var alphaArr = [Double](repeating: 0.0, count: nPts)
        var wsArr: [Double]? = isDeformableSubstrate ? [Double](repeating: 0.0, count: nPts) : nil
        var epsSArr: [Double]? = isDeformableSubstrate ? [Double](repeating: 0.0, count: nPts) : nil
        var cnt = [Double](repeating: 0.0, count: nPts)

        let fuDOF = mesh.uDOF
        let faDOF = mesh.alphaDOF
        let suSubDOF = subMesh?.uSubDOF

        // Node values
        for a in 0..<nPts {
            let nd = (isPer && a == ne) ? 0 : a
            let x = mesh.nodes[a]
            let wf = (fuDOF[nd] >= 0 && fuDOF[nd] < zFree.count) ? zFree[fuDOF[nd]] : 0.0
            let av = (faDOF[nd] >= 0 && faDOF[nd] < zFree.count) ? zFree[faDOF[nd]] : 0.0
            xArr[a] = x
            wfArr[a] = wf
            alphaArr[a] = av
            yArr[a] = x + mu * (x - 0.5 * mesh.lengthL) + wf
            if isDeformableSubstrate, let suDOF = suSubDOF {
                let ws = (suDOF[nd] >= 0 && nFilmDOFs + suDOF[nd] < zFree.count) ? zFree[nFilmDOFs + suDOF[nd]] : 0.0
                wsArr?[a] = ws
            }
        }

        // Nodal strain by averaging adjacent element slopes
        for ei in 0..<ne {
            let elem = mesh.elements[ei]
            let nL = elem.leftNode
            let nR = elem.rightNode
            let wfL = (fuDOF[nL] >= 0 && fuDOF[nL] < zFree.count) ? zFree[fuDOF[nL]] : 0.0
            let wfR = (fuDOF[nR] >= 0 && fuDOF[nR] < zFree.count) ? zFree[fuDOF[nR]] : 0.0
            let ef = mu + (wfR - wfL) / elem.h
            epsFArr[ei] += ef; epsFArr[ei + 1] += ef
            if isDeformableSubstrate, let suDOF = suSubDOF {
                let wsL = (suDOF[nL] >= 0 && nFilmDOFs + suDOF[nL] < zFree.count) ? zFree[nFilmDOFs + suDOF[nL]] : 0.0
                let wsR = (suDOF[nR] >= 0 && nFilmDOFs + suDOF[nR] < zFree.count) ? zFree[nFilmDOFs + suDOF[nR]] : 0.0
                let es = mu + (wsR - wsL) / elem.h
                epsSArr?[ei] += es; epsSArr?[ei + 1] += es
            }
            cnt[ei] += 1.0; cnt[ei + 1] += 1.0
        }
        if isPer {
            let totalF = epsFArr[0] + epsFArr[ne]
            let totalCnt = cnt[0] + cnt[ne]
            epsFArr[0] = totalF; epsFArr[ne] = totalF
            cnt[0] = totalCnt; cnt[ne] = totalCnt
            if epsSArr != nil {
                let totalS = epsSArr![0] + epsSArr![ne]
                epsSArr![0] = totalS; epsSArr![ne] = totalS
            }
        }
        for a in 0..<nPts {
            let inv = 1.0 / max(1.0, cnt[a])
            epsFArr[a] *= inv
            stretchArr[a] = 1.0 + epsFArr[a]
            if epsSArr != nil { epsSArr![a] *= inv }
        }

        func expandToPts(_ arr: [Float]?) -> [Double]? {
            guard let arr, arr.count == mesh.nNodes else { return nil }
            return (0..<nPts).map { Double(arr[(isPer && $0 == ne) ? 0 : $0]) }
        }

        return NodalProfile(
            coordX: xArr,
            coordY: yArr,
            primaryField: epsFArr,
            stretchF: stretchArr,
            displacementW: wfArr,
            isEulerian: false,
            alpha: alphaArr,
            substrateW: wsArr,
            substrateStrain: epsSArr,
            substratePlasticStrain: expandToPts(nodalSubPlastic),
            interfaceSlip: expandToPts(nodalSlip),
            gcField: hasHeterogeneousGc ? (0..<nPts).map { gcNodes[(isPer && $0 == ne) ? 0 : $0] } : nil
        )
    }

    public func spatialSnapshot(wFree: [Double], mu: Double) -> SpatialSnapshot {
        .profile1D(nodalProfile(wFree: wFree, mu: mu))
    }

    // MARK: - VariationalModel Symmetry Hooks

    public func canonicalizeEigenvectorSign(_ v: inout [Double]) {
        mesh.canonicalizeSign(&v)
    }

    public func modeNumberEstimate(_ v: [Double]) -> Int {
        mesh.modeNumberEstimate(v)
    }

    public func translationModes(of wFree: [Double]) -> [[Double]] {
        guard supportsGoldstoneTranslation, wFree.count == nFreeDOFs else { return [] }
        let n = mesh.nNodes
        guard n >= 4 else { return [] }
        var g = [Double](repeating: 0.0, count: nFreeDOFs)
        func nodalDeriv(_ vals: [Double], _ m: LineMesh1D, _ i: Int) -> Double {
            let prev = (i + m.nNodes - 1) % m.nNodes
            let next = (i + 1) % m.nNodes
            let dx = max(1e-12, m.he[prev] + m.he[i])
            return (vals[next] - vals[prev]) / dx
        }
        var uVals = [Double](repeating: 0.0, count: n)
        var aVals = [Double](repeating: 0.0, count: n)
        for nd in 0..<n {
            let uIdx = mesh.uDOF[nd]
            uVals[nd] = uIdx >= 0 ? wFree[uIdx] : 0.0
            aVals[nd] = wFree[mesh.alphaNodeToCoupled[nd]]
        }
        var uShift = 0.0
        if mesh.pinRigidMode {
            uShift = nodalDeriv(uVals, mesh, 0)
        }
        var sShift = 0.0
        var sVals: [Double] = []
        if isDeformableSubstrate, let sm = subMesh {
            sVals = [Double](repeating: 0.0, count: sm.nNodes)
            for nd in 0..<sm.nNodes {
                let sIdx = sm.uSubDOF[nd]
                sVals[nd] = sIdx >= 0 ? wFree[nFilmDOFs + sIdx] : 0.0
            }
            if sm.pinRigidMode {
                sShift = nodalDeriv(sVals, sm, 0)
            }
        }
        for nd in 0..<n {
            let uIdx = mesh.uDOF[nd]
            if uIdx >= 0 {
                g[uIdx] = nodalDeriv(uVals, mesh, nd) - (isDeformableSubstrate ? sShift : uShift)
            }
            g[mesh.alphaNodeToCoupled[nd]] = nodalDeriv(aVals, mesh, nd)
        }
        if isDeformableSubstrate, let sm = subMesh {
            for nd in 0..<sm.nNodes {
                let sIdx = sm.uSubDOF[nd]
                if sIdx >= 0 {
                    g[nFilmDOFs + sIdx] = nodalDeriv(sVals, sm, nd) - sShift
                }
            }
        }
        return [g]
    }
    public func reflect(_ wFree: [Double]) -> [Double]? { nil }
}
