import Foundation

/// Compact, strongly-typed scalar observables computed during `evalState`.
public struct StateExtra: Sendable, Equatable, Codable {
    public var eHom: Double
    public var dE: Double
    public var maxField: Double
    public var minField: Double
    public var phiL1: Double
    public var normL2: Double
    public var fieldLeft: Double
    public var fieldRight: Double
    public var fieldMid: Double
    public var lam: Double
    public var p: Double
    public var deviceForceP: Double
    public var betaS: Double
    public var nuS: Double

    public static let zero = StateExtra(
        eHom: 0, dE: 0, maxField: 0, minField: 0, phiL1: 0, normL2: 0,
        fieldLeft: 0, fieldRight: 0, fieldMid: 0, lam: 1, p: 0,
        deviceForceP: 0, betaS: .nan, nuS: .nan
    )

    private enum CodingKeys: String, CodingKey {
        case eHom, dE, maxField, minField, phiL1, normL2
        case fieldLeft, fieldRight, fieldMid, lam, p, deviceForceP, betaS, nuS
    }

    public init(
        eHom: Double, dE: Double, maxField: Double, minField: Double, phiL1: Double, normL2: Double,
        fieldLeft: Double, fieldRight: Double, fieldMid: Double, lam: Double, p: Double,
        deviceForceP: Double, betaS: Double, nuS: Double
    ) {
        self.eHom = eHom
        self.dE = dE
        self.maxField = maxField
        self.minField = minField
        self.phiL1 = phiL1
        self.normL2 = normL2
        self.fieldLeft = fieldLeft
        self.fieldRight = fieldRight
        self.fieldMid = fieldMid
        self.lam = lam
        self.p = p
        self.deviceForceP = deviceForceP
        self.betaS = betaS
        self.nuS = nuS
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        eHom = try c.decodeIfPresent(Double.self, forKey: .eHom) ?? .nan
        dE = try c.decodeIfPresent(Double.self, forKey: .dE) ?? .nan
        maxField = try c.decodeIfPresent(Double.self, forKey: .maxField) ?? .nan
        minField = try c.decodeIfPresent(Double.self, forKey: .minField) ?? .nan
        phiL1 = try c.decodeIfPresent(Double.self, forKey: .phiL1) ?? .nan
        normL2 = try c.decodeIfPresent(Double.self, forKey: .normL2) ?? .nan
        fieldLeft = try c.decodeIfPresent(Double.self, forKey: .fieldLeft) ?? .nan
        fieldRight = try c.decodeIfPresent(Double.self, forKey: .fieldRight) ?? .nan
        fieldMid = try c.decodeIfPresent(Double.self, forKey: .fieldMid) ?? .nan
        lam = try c.decodeIfPresent(Double.self, forKey: .lam) ?? .nan
        p = try c.decodeIfPresent(Double.self, forKey: .p) ?? .nan
        deviceForceP = try c.decodeIfPresent(Double.self, forKey: .deviceForceP) ?? .nan
        betaS = try c.decodeIfPresent(Double.self, forKey: .betaS) ?? .nan
        nuS = try c.decodeIfPresent(Double.self, forKey: .nuS) ?? .nan
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(eHom.isFinite ? eHom : nil, forKey: .eHom)
        try c.encode(dE.isFinite ? dE : nil, forKey: .dE)
        try c.encode(maxField.isFinite ? maxField : nil, forKey: .maxField)
        try c.encode(minField.isFinite ? minField : nil, forKey: .minField)
        try c.encode(phiL1.isFinite ? phiL1 : nil, forKey: .phiL1)
        try c.encode(normL2.isFinite ? normL2 : nil, forKey: .normL2)
        try c.encode(fieldLeft.isFinite ? fieldLeft : nil, forKey: .fieldLeft)
        try c.encode(fieldRight.isFinite ? fieldRight : nil, forKey: .fieldRight)
        try c.encode(fieldMid.isFinite ? fieldMid : nil, forKey: .fieldMid)
        try c.encode(lam.isFinite ? lam : nil, forKey: .lam)
        try c.encode(p.isFinite ? p : nil, forKey: .p)
        try c.encode(deviceForceP.isFinite ? deviceForceP : nil, forKey: .deviceForceP)
        try c.encode(betaS.isFinite ? betaS : nil, forKey: .betaS)
        try c.encode(nuS.isFinite ? nuS : nil, forKey: .nuS)
    }
}

/// Output of evaluating energy, residual, tangent stiffness, and parameter derivative.
public struct EvalState: Sendable {
    public let valid: Bool
    public let energy: Double
    public let force: Double
    public let residual: [Double]
    public let stiffness: UpperBandedMatrix?
    public let residualMu: [Double]?
    public let extra: StateExtra

    public static let invalid = EvalState(
        valid: false,
        energy: .nan,
        force: .nan,
        residual: [],
        stiffness: nil,
        residualMu: nil,
        extra: .zero
    )
}

/// Spatial nodal profile reconstructed on demand for inspection and plotting.
public struct NodalProfile: Sendable, Equatable {
    public let coordX: [Double]      // Reference coordinate X in [0, 1]
    public let coordY: [Double]      // Deformed coordinate y in [0, L]
    public let primaryField: [Double] // eps(X) in Lagrangian or eta(y) in Eulerian
    public let stretchF: [Double]    // F = 1 + eps (Lagrangian) or F = 1 / eta (Eulerian)
    public let displacementW: [Double]
    public let isEulerian: Bool
}

public enum FormulationKind: String, Sendable, CaseIterable, Codable {
    case lagrangian = "Lagrangian (ST21)"
    case eulerian = "Eulerian (Anti-Crack)"
}

public enum EulerianParameterKind: String, Sendable, CaseIterable, Codable {
    case meanAntiStrainP = "p = 1/λ"
    case lengthLam = "λ"
}

/// Problem-agnostic interface for 1D C^1 cubic Hermite variational continuation models.
public protocol VariationalModel: Sendable {
    var mesh: HermiteMesh1D { get }
    var formulation: FormulationKind { get }
    var parameterLabel: String { get }
    var fieldLabel: String { get }
    var forceLabel: String { get }
    var hasTrivialBranch: Bool { get }
    var supportsGoldstoneTranslation: Bool { get }
    var potential: any PotentialFunction { get }

    func evalState(wFree: [Double], mu: Double, needJac: Bool) -> EvalState
    func nodalProfile(wFree: [Double], mu: Double) -> NodalProfile
}

/// Lagrangian Strain-Gradient Continuum Model of Salman & Truskinovsky (JMPS 154, 2021):
///
///   E[w; epsBar] = int_0^1 [ f(epsBar + w') + (lam1^2 / 2) (w'')^2 + (1 / (2 lam2^2)) w^2 ] dX
///
/// with homogeneous-shift decomposition u(X) = epsBar * (X - 0.5) + w(X), w(0) = w(1) = 0,
/// and moment-free natural BCs w''(0) = w''(1) = 0.
public struct LagrangianST21Model: VariationalModel {
    public let lam1: Double
    public let lam2: Double
    public let kFound: Double
    public let mesh: HermiteMesh1D
    public let potential: any PotentialFunction
    public let formulation: FormulationKind = .lagrangian
    public let parameterLabel: String = "ε̄"
    public let fieldLabel: String = "ε(X)"
    public let forceLabel: String = "σ"
    public let hasTrivialBranch: Bool = true
    public var supportsGoldstoneTranslation: Bool { kFound == 0.0 }

    private let kConst: UpperBandedMatrix

    public init(
        lam1: Double,
        lam2: Double = .infinity,
        mesh: HermiteMesh1D,
        potential: any PotentialFunction = ST21Potential()
    ) {
        self.lam1 = lam1
        self.lam2 = lam2
        let rawKf = (lam2.isFinite && lam2 > 0.0) ? (1.0 / (lam2 * lam2)) : 0.0
        let kf = rawKf.isFinite ? rawKf : 0.0
        self.kFound = kf
        self.mesh = mesh
        self.potential = potential

        let nq = mesh.ne * HermiteMesh1D.nGauss
        let c2 = Array(repeating: lam1 * lam1, count: nq)
        let c0: [Double]? = kf > 0.0 ? Array(repeating: kf, count: nq) : nil
        self.kConst = mesh.assembleBandedStiffness(c0: c0, c1: nil, c2: c2)
    }

    public func evalState(wFree: [Double], mu epsBar: Double, needJac: Bool = true) -> EvalState {
        guard epsBar.isFinite, epsBar > potential.lowerDomainBound else { return .invalid }
        let dFull = mesh.toFull(wFree)
        let ne = mesh.ne
        let nGauss = HermiteMesh1D.nGauss
        let nq = ne * nGauss
        let lam1Sq = lam1 * lam1

        let customPot = potential as? CustomExpressionPotential
        var jetStack = customPot != nil ? Array(repeating: Jet2(0), count: customPot!.expression.maxStackDepth) : []

        let homEval: (v: Double, d1: Double, d2: Double) = {
            if let cp = customPot { return cp.evaluateWithScratch(epsBar, stack: &jetStack) }
            return potential.evaluate(epsBar)
        }()
        guard homEval.v.isFinite else { return .invalid }

        var energy = 0.0
        var sigma = 0.0
        var phiL1 = 0.0
        var maxEps = -Double.infinity
        var minEps = Double.infinity

        var rFull = Array(repeating: 0.0, count: mesh.nDof)
        var rMuFull = needJac ? Array(repeating: 0.0, count: mesh.nDof) : []
        var c1Loc = needJac ? Array(repeating: 0.0, count: nq) : []

        for e in 0..<ne {
            let d0 = dFull[2 * e]
            let d1 = dFull[2 * e + 1]
            let d2 = dFull[2 * e + 2]
            let d3 = dFull[2 * e + 3]

            var re0 = 0.0, re1 = 0.0, re2 = 0.0, re3 = 0.0
            var rm0 = 0.0, rm1 = 0.0, rm2 = 0.0, rm3 = 0.0

            for q in 0..<nGauss {
                let eq = e * nGauss + q
                let b = eq * 4
                let n0 = mesh.N[b], n1 = mesh.N[b + 1], n2 = mesh.N[b + 2], n3 = mesh.N[b + 3]
                let b10 = mesh.B1[b], b11 = mesh.B1[b + 1], b12 = mesh.B1[b + 2], b13 = mesh.B1[b + 3]
                let b20 = mesh.B2[b], b21 = mesh.B2[b + 1], b22 = mesh.B2[b + 2], b23 = mesh.B2[b + 3]

                let wVal = d0 * n0 + d1 * n1 + d2 * n2 + d3 * n3
                let ws = d0 * b10 + d1 * b11 + d2 * b12 + d3 * b13
                let wss = d0 * b20 + d1 * b21 + d2 * b22 + d3 * b23
                let eps = epsBar + ws

                if !eps.isFinite || eps <= potential.lowerDomainBound {
                    return .invalid
                }

                let ev = customPot != nil
                    ? customPot!.evaluateWithScratch(eps, stack: &jetStack)
                    : potential.evaluate(eps)

                if !ev.v.isFinite || !ev.d1.isFinite || (needJac && !ev.d2.isFinite) {
                    return .invalid
                }

                let wq = mesh.wq[eq]
                energy += (ev.v + 0.5 * lam1Sq * wss * wss + 0.5 * kFound * wVal * wVal) * wq
                sigma += ev.d1 * wq
                phiL1 += abs(ws) * wq
                if eps > maxEps { maxEps = eps }
                if eps < minEps { minEps = eps }

                let t1 = ev.d1 * wq
                let t2 = lam1Sq * wss * wq
                let t0 = kFound * wVal * wq

                re0 += t1 * b10 + t2 * b20 + t0 * n0
                re1 += t1 * b11 + t2 * b21 + t0 * n1
                re2 += t1 * b12 + t2 * b22 + t0 * n2
                re3 += t1 * b13 + t2 * b23 + t0 * n3

                if needJac {
                    c1Loc[eq] = ev.d2
                    let tm = ev.d2 * wq
                    rm0 += tm * b10
                    rm1 += tm * b11
                    rm2 += tm * b12
                    rm3 += tm * b13
                }
            }

            rFull[2 * e] += re0
            rFull[2 * e + 1] += re1
            rFull[2 * e + 2] += re2
            rFull[2 * e + 3] += re3

            if needJac {
                rMuFull[2 * e] += rm0
                rMuFull[2 * e + 1] += rm1
                rMuFull[2 * e + 2] += rm2
                rMuFull[2 * e + 3] += rm3
            }
        }

        var rFree = Array(repeating: 0.0, count: mesh.nFree)
        for k in 0..<mesh.nFree { rFree[k] = rFull[mesh.freeDofs[k]] }
        guard energy.isFinite, sigma.isFinite, rFree.allSatisfy(\.isFinite) else {
            return .invalid
        }

        var K: UpperBandedMatrix? = nil
        var rMuFree: [Double]? = nil
        if needJac {
            let kMat = mesh.assembleBandedStiffness(c0: nil, c1: c1Loc, c2: nil) + kConst
            var rm = Array(repeating: 0.0, count: mesh.nFree)
            for k in 0..<mesh.nFree { rm[k] = rMuFull[mesh.freeDofs[k]] }
            guard kMat.data.allSatisfy(\.isFinite), rm.allSatisfy(\.isFinite) else {
                return .invalid
            }
            K = kMat
            rMuFree = rm
        }

        let epsLeft = epsBar + dFull[1]
        let epsRight = epsBar + dFull[2 * ne + 1]
        let epsMid = epsBar + mesh.evalSlope(at: 0.5, dFull: dFull)

        let extra = StateExtra(
            eHom: homEval.v,
            dE: energy - homEval.v,
            maxField: maxEps,
            minField: minEps,
            phiL1: phiL1,
            normL2: mesh.normL2(wFree),
            fieldLeft: epsLeft,
            fieldRight: epsRight,
            fieldMid: epsMid,
            lam: 1.0,
            p: epsBar,
            deviceForceP: sigma,
            betaS: .nan,
            nuS: .nan
        )

        return EvalState(
            valid: true,
            energy: energy,
            force: sigma,
            residual: rFree,
            stiffness: K,
            residualMu: rMuFree,
            extra: extra
        )
    }

    public func nodalProfile(wFree: [Double], mu epsBar: Double) -> NodalProfile {
        let dFull = mesh.toFull(wFree)
        let nNodes = mesh.ne + 1
        var xArr = Array(repeating: 0.0, count: nNodes)
        var yArr = Array(repeating: 0.0, count: nNodes)
        var epsArr = Array(repeating: 0.0, count: nNodes)
        var fArr = Array(repeating: 0.0, count: nNodes)
        var wArr = Array(repeating: 0.0, count: nNodes)
        for a in 0..<nNodes {
            let X = mesh.nodes[a]
            let w = dFull[2 * a]
            let eps = epsBar + dFull[2 * a + 1]
            let u = epsBar * (X - 0.5) + w
            xArr[a] = X
            yArr[a] = X + u
            epsArr[a] = eps
            fArr[a] = 1.0 + eps
            wArr[a] = w
        }
        return NodalProfile(
            coordX: xArr,
            coordY: yArr,
            primaryField: epsArr,
            stretchF: fArr,
            displacementW: wArr,
            isEulerian: false
        )
    }

    /// Exact analytical bifurcation points solving:
    ///   lam1^2 * (n*pi)^4 + f''(eps) * (n*pi)^2 + kFound = 0.
    public func analyticalBifurcations(nModes: Int = 8, epsMax: Double = 30.0) -> [(mode: Int, eps: Double)] {
        guard nModes >= 1 else { return [] }
        var out: [(Int, Double)] = []
        let nGrid = 4000
        let lo = max(0.01, potential.lowerDomainBound.isFinite ? potential.lowerDomainBound + 0.01 : 0.01)
        guard epsMax > lo else { return [] }
        let dx = (epsMax - lo) / Double(nGrid - 1)

        for n in 1...nModes {
            let kn2 = Double(n) * Double.pi * Double(n) * Double.pi
            let constTerm = lam1 * lam1 * kn2 * kn2 + kFound
            func g(_ e: Double) -> Double {
                constTerm + potential.evaluate(e).d2 * kn2
            }
            var prevX = lo
            var prevV = g(prevX)
            for i in 1..<nGrid {
                let x = lo + Double(i) * dx
                let v = g(x)
                if prevV.isFinite && v.isFinite {
                    if prevV == 0.0 {
                        out.append((n, prevX))
                    } else if prevV * v < 0.0, let root = AccelerateLA.brentq(g, a: prevX, b: x, xtol: 1e-13) {
                        out.append((n, root))
                    }
                }
                prevX = x
                prevV = v
            }
        }
        out.sort { $0.1 < $1.1 }
        return out
    }
}

/// Eulerian Density-Gradient C^1 Cubic Hermite FEM Model on fixed coordinate s = y / lam in [0, 1]:
///
///   X(s) = s + w(s),  w(0) = w(1) = 0,  eta(s) = (1 + w_s(s)) / lam > 0,  q(s) = w_ss(s) / lam^2
///
///   J_alpha[w; lam] = int_0^1 [ lam * W(eta) + (alpha / (2 lam^3)) (w_ss)^2 + (lam^2 / (2 lam2^2)) w^2 ] ds
///                     + (alpha * cSym / lam) * (2 + w_s(0) + w_s(1))
///
/// Exact material Winkler substrate identity:
///   (1 / (2 lam2^2)) int_0^1 (y(X) - lam * X)^2 dX
///     = (lam^2 / (2 lam2^2)) int_0^1 w(s)^2 (1 + w_s(s)) ds
///     = (lam^2 / (2 lam2^2)) int_0^1 w(s)^2 ds   (since int_0^1 w^2 w_s ds = [w^3 / 3]_0^1 = 0).
public struct EulerianAntiCrackModel: VariationalModel {
    public let alpha: Double
    public let cSym: Double
    public let lam2: Double
    public let kFound: Double
    public let paramKind: EulerianParameterKind
    public let mesh: HermiteMesh1D
    public let potential: any PotentialFunction

    public let formulation: FormulationKind = .eulerian
    public var parameterLabel: String { paramKind == .meanAntiStrainP ? "p = 1/λ" : "λ" }
    public let fieldLabel: String = "η(y)"
    public var forceLabel: String { paramKind == .meanAntiStrainP ? "dJ/dp" : "P" }
    public var hasTrivialBranch: Bool { abs(cSym) < 1e-15 }
    public var supportsGoldstoneTranslation: Bool { abs(cSym) < 1e-15 && kFound == 0.0 }

    private let idxSlope0: Int
    private let idxSlopeN: Int
    private let kB2Unit: UpperBandedMatrix
    private let etaMidSpinodal: Double?

    public init(
        alpha: Double,
        cSym: Double = 0.0,
        lam2: Double = .infinity,
        paramKind: EulerianParameterKind = .meanAntiStrainP,
        mesh: HermiteMesh1D,
        potential: any PotentialFunction = BuriedATWPotential(reduced: true)
    ) {
        self.alpha = alpha
        self.cSym = cSym
        self.lam2 = lam2
        let rawKf = (lam2.isFinite && lam2 > 0.0) ? (1.0 / (lam2 * lam2)) : 0.0
        self.kFound = rawKf.isFinite ? rawKf : 0.0
        self.paramKind = paramKind
        self.mesh = mesh
        self.potential = potential
        self.idxSlope0 = mesh.boundarySlope0FreeDOF
        self.idxSlopeN = mesh.boundarySlopeNFreeDOF

        let nq = mesh.ne * HermiteMesh1D.nGauss
        self.kB2Unit = mesh.assembleBandedStiffness(c0: nil, c1: nil, c2: Array(repeating: 1.0, count: nq))

        if let (sM, sP) = potential.spinodalInterval, sM.isFinite && sP.isFinite {
            self.etaMidSpinodal = 0.5 * (sM + sP)
        } else {
            self.etaMidSpinodal = nil
        }
    }

    public func evalState(wFree: [Double], mu: Double, needJac: Bool = true) -> EvalState {
        guard mu.isFinite && mu > 1e-6 else { return .invalid }
        let lam = (paramKind == .meanAntiStrainP) ? (1.0 / mu) : mu
        guard lam.isFinite && lam > 1e-6 else { return .invalid }

        let dFull = mesh.toFull(wFree)
        let ne = mesh.ne
        let nGauss = HermiteMesh1D.nGauss
        let nq = ne * nGauss
        let invLam = 1.0 / lam
        let invLam2 = invLam * invLam
        let invLam3 = invLam2 * invLam
        let invLam4 = invLam2 * invLam2

        let customPot = potential as? CustomExpressionPotential
        var jetStack = customPot != nil ? Array(repeating: Jet2(0), count: customPot!.expression.maxStackDepth) : []
        let etaMinDomain = max(1e-6, potential.lowerDomainBound.isFinite ? potential.lowerDomainBound + 1e-6 : 1e-6)
        guard invLam > etaMinDomain else { return .invalid }

        let homEval: (v: Double, d1: Double, d2: Double) = {
            if let cp = customPot { return cp.evaluateWithScratch(invLam, stack: &jetStack) }
            return potential.evaluate(invLam)
        }()
        guard homEval.v.isFinite else { return .invalid }

        var energySum = 0.0
        var pSum = 0.0
        var phiL1 = 0.0
        var maxEta = -Double.infinity
        var minEta = Double.infinity
        var betaSAccum = 0.0
        var nuSAccum = 0.0

        var rFull = Array(repeating: 0.0, count: mesh.nDof)
        var rLamFull = needJac ? Array(repeating: 0.0, count: mesh.nDof) : []
        var c1Loc = needJac ? Array(repeating: 0.0, count: nq) : []

        let alphaInvLam3 = alpha * invLam3
        let neg3AlphaInvLam4 = -3.0 * alpha * invLam4

        for e in 0..<ne {
            let d0 = dFull[2 * e]
            let d1 = dFull[2 * e + 1]
            let d2 = dFull[2 * e + 2]
            let d3 = dFull[2 * e + 3]

            var re0 = 0.0, re1 = 0.0, re2 = 0.0, re3 = 0.0
            var rl0 = 0.0, rl1 = 0.0, rl2 = 0.0, rl3 = 0.0

            for q in 0..<nGauss {
                let eq = e * nGauss + q
                let b = eq * 4
                let b10 = mesh.B1[b], b11 = mesh.B1[b + 1], b12 = mesh.B1[b + 2], b13 = mesh.B1[b + 3]
                let b20 = mesh.B2[b], b21 = mesh.B2[b + 1], b22 = mesh.B2[b + 2], b23 = mesh.B2[b + 3]

                let ws = d0 * b10 + d1 * b11 + d2 * b12 + d3 * b13
                let wss = d0 * b20 + d1 * b21 + d2 * b22 + d3 * b23
                let eta = (1.0 + ws) * invLam
                if !eta.isFinite || eta <= etaMinDomain {
                    return .invalid
                }

                let ev = customPot != nil
                    ? customPot!.evaluateWithScratch(eta, stack: &jetStack)
                    : potential.evaluate(eta)
                if !ev.v.isFinite || !ev.d1.isFinite || (needJac && !ev.d2.isFinite) {
                    return .invalid
                }

                let qVal = wss * invLam2
                let wq = mesh.wq[eq]
                energySum += (ev.v + 0.5 * alpha * qVal * qVal) * wq
                pSum += (ev.v - eta * ev.d1 - 1.5 * alpha * qVal * qVal) * wq
                phiL1 += abs(ws) * wq
                if eta > maxEta { maxEta = eta }
                if eta < minEta { minEta = eta }

                if let mid = etaMidSpinodal {
                    if eta > mid {
                        betaSAccum += wq
                    } else {
                        nuSAccum += lam * eta * wq
                    }
                }

                let t1 = ev.d1 * wq
                let t2 = alphaInvLam3 * wss * wq
                re0 += t1 * b10 + t2 * b20
                re1 += t1 * b11 + t2 * b21
                re2 += t1 * b12 + t2 * b22
                re3 += t1 * b13 + t2 * b23

                if needJac {
                    c1Loc[eq] = ev.d2 * invLam
                    let tl1 = -(eta * invLam) * ev.d2 * wq
                    let tl2 = neg3AlphaInvLam4 * wss * wq
                    rl0 += tl1 * b10 + tl2 * b20
                    rl1 += tl1 * b11 + tl2 * b21
                    rl2 += tl1 * b12 + tl2 * b22
                    rl3 += tl1 * b13 + tl2 * b23
                }
            }

            rFull[2 * e] += re0
            rFull[2 * e + 1] += re1
            rFull[2 * e + 2] += re2
            rFull[2 * e + 3] += re3

            if needJac {
                rLamFull[2 * e] += rl0
                rLamFull[2 * e + 1] += rl1
                rLamFull[2 * e + 2] += rl2
                rLamFull[2 * e + 3] += rl3
            }
        }

        var J = lam * energySum
        var P = pSum

        var rFree = Array(repeating: 0.0, count: mesh.nFree)
        for k in 0..<mesh.nFree { rFree[k] = rFull[mesh.freeDofs[k]] }

        var mwSub: [Double] = []
        var computedNormL2: Double? = nil
        if kFound > 0.0 {
            mwSub = mesh.M.matVec(wFree)
            var wL2Sq = 0.0
            for k in 0..<mesh.nFree { wL2Sq += wFree[k] * mwSub[k] }
            computedNormL2 = sqrt(max(0.0, wL2Sq))
            let kLam2 = kFound * lam * lam
            J += 0.5 * kLam2 * wL2Sq
            P += kFound * lam * wL2Sq
            for k in 0..<mesh.nFree { rFree[k] += kLam2 * mwSub[k] }
        }

        if cSym != 0.0 {
            let sSum = 2.0 + dFull[1] + dFull[2 * ne + 1]
            J += (alpha * cSym * invLam) * sSum
            P -= (alpha * cSym * invLam2) * sSum
            rFree[idxSlope0] += alpha * cSym * invLam
            rFree[idxSlopeN] += alpha * cSym * invLam
        }

        let force = (paramKind == .meanAntiStrainP) ? (-lam * lam * P) : P
        guard J.isFinite, P.isFinite, force.isFinite, rFree.allSatisfy(\.isFinite) else {
            return .invalid
        }

        var K: UpperBandedMatrix? = nil
        var rMuFree: [Double]? = nil
        if needJac {
            var kLoc = mesh.assembleBandedStiffness(c0: nil, c1: c1Loc, c2: nil)
            // Add (alpha / lam^3) * kB2Unit (+ kFound * lam^2 * M if substrate enabled)
            if kFound > 0.0 {
                let kLam2 = kFound * lam * lam
                for idx in 0..<kLoc.data.count {
                    kLoc.data[idx] += alphaInvLam3 * kB2Unit.data[idx] + kLam2 * mesh.M.data[idx]
                }
            } else {
                for idx in 0..<kLoc.data.count {
                    kLoc.data[idx] += alphaInvLam3 * kB2Unit.data[idx]
                }
            }

            var rLamFree = Array(repeating: 0.0, count: mesh.nFree)
            for k in 0..<mesh.nFree { rLamFree[k] = rLamFull[mesh.freeDofs[k]] }
            if kFound > 0.0 {
                let twoKLam = 2.0 * kFound * lam
                for k in 0..<mesh.nFree { rLamFree[k] += twoKLam * mwSub[k] }
            }
            if cSym != 0.0 {
                rLamFree[idxSlope0] -= alpha * cSym * invLam2
                rLamFree[idxSlopeN] -= alpha * cSym * invLam2
            }
            if paramKind == .meanAntiStrainP {
                let factor = -lam * lam
                for k in 0..<mesh.nFree { rLamFree[k] *= factor }
            }
            guard kLoc.data.allSatisfy(\.isFinite), rLamFree.allSatisfy(\.isFinite) else {
                return .invalid
            }
            K = kLoc
            rMuFree = rLamFree
        }

        let jHom = lam * homEval.v + (cSym != 0.0 ? (2.0 * alpha * cSym * invLam) : 0.0)

        let etaLeft = (1.0 + dFull[1]) * invLam
        let etaRight = (1.0 + dFull[2 * ne + 1]) * invLam
        let etaMid = (1.0 + mesh.evalSlope(at: 0.5, dFull: dFull)) * invLam

        let extra = StateExtra(
            eHom: jHom,
            dE: J - jHom,
            maxField: maxEta,
            minField: minEta,
            phiL1: phiL1,
            normL2: computedNormL2 ?? mesh.normL2(wFree),
            fieldLeft: etaLeft,
            fieldRight: etaRight,
            fieldMid: etaMid,
            lam: lam,
            p: invLam,
            deviceForceP: P,
            betaS: etaMidSpinodal != nil ? betaSAccum : .nan,
            nuS: etaMidSpinodal != nil ? nuSAccum : .nan
        )

        return EvalState(
            valid: true,
            energy: J,
            force: force,
            residual: rFree,
            stiffness: K,
            residualMu: rMuFree,
            extra: extra
        )
    }

    public func nodalProfile(wFree: [Double], mu: Double) -> NodalProfile {
        let lam = (paramKind == .meanAntiStrainP) ? (1.0 / mu) : mu
        let dFull = mesh.toFull(wFree)
        let nNodes = mesh.ne + 1
        var xArr = Array(repeating: 0.0, count: nNodes)
        var yArr = Array(repeating: 0.0, count: nNodes)
        var etaArr = Array(repeating: 0.0, count: nNodes)
        var fArr = Array(repeating: 0.0, count: nNodes)
        var wArr = Array(repeating: 0.0, count: nNodes)
        for a in 0..<nNodes {
            let s = mesh.nodes[a]
            let w = dFull[2 * a]
            let eta = (1.0 + dFull[2 * a + 1]) / lam
            yArr[a] = lam * s
            xArr[a] = s + w
            etaArr[a] = eta
            fArr[a] = 1.0 / max(eta, 1e-12)
            wArr[a] = w
        }
        return NodalProfile(
            coordX: xArr,
            coordY: yArr,
            primaryField: etaArr,
            stretchF: fArr,
            displacementW: wArr,
            isEulerian: true
        )
    }
}

/// Built-in benchmark presets with calibrated continuation settings matching the verified papers.
public enum BuiltinPreset: String, CaseIterable, Identifiable, Sendable {
    case st21Sec3 = "ST21 §3 — Softening Bar (λ₂ = ∞)"
    case st21Sec4 = "ST21 §4 — Winkler Foundation (λ₂ = 0.45)"
    case eulerianBuriedATW = "Eulerian Anti-Crack — Buried ATW"
    case eulerianST21 = "Eulerian Anti-Crack — ST21 f(η−1)"
    case eulerianSignSym = "Eulerian Sign-Symmetric BC (c = 0.5)"

    public var id: String { rawValue }

    public var subtitle: String {
        switch self {
        case .st21Sec3: return "Salman & Truskinovsky (2021) Figs. 7–8 · λ₁ = 0.02236"
        case .st21Sec4: return "Salman & Truskinovsky (2021) Figs. 11–12 · λ₁ = 0.0167, λ₂ = 0.45"
        case .eulerianBuriedATW: return "Reduced Buried ATW · α̂ = 1.2×10⁻³, p = 1/Λ"
        case .eulerianST21: return "Eulerian ST21 Potential · α = 10⁻³, p = 1/λ"
        case .eulerianSignSym: return "Unfolded Sign-Symmetric BC · α̂ = 5×10⁻³, c = 0.5"
        }
    }
}
