import Foundation

/// A bifurcation point detected along the trivial/homogeneous branch.
public struct BifurcationPoint: Sendable, Identifiable, Codable {
    public let id: UUID
    public let muC: Double
    public let eigIndex: Int
    public let modeN: Int
    public let vC: [Double]       // S-normalized null eigenvector (||vC||_S = 1)
    public let direction: Int     // +1 if entering instability as mu increases, -1 if leaving
    /// Optional equivariant symmetry label (e.g. `"stripe 0°"`, `"square 45°"`) for degenerate periodic BPs.
    public let symmetryTag: String?
    /// Optional symmetry-verified Goldstone pin DOFs for tracing this canonical periodic branch without drift.
    public let suggestedPinDOFs: [Int]

    private enum CodingKeys: String, CodingKey {
        case id, muC, eigIndex, modeN, vCData, direction, symmetryTag, suggestedPinDOFs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        muC = try c.decode(Double.self, forKey: .muC)
        eigIndex = try c.decode(Int.self, forKey: .eigIndex)
        modeN = try c.decode(Int.self, forKey: .modeN)
        vC = try PackedVectorCodec.unpackDoubles(try c.decode(Data.self, forKey: .vCData))
        direction = try c.decode(Int.self, forKey: .direction)
        symmetryTag = try c.decodeIfPresent(String.self, forKey: .symmetryTag)
        suggestedPinDOFs = try c.decode([Int].self, forKey: .suggestedPinDOFs)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(muC, forKey: .muC)
        try c.encode(eigIndex, forKey: .eigIndex)
        try c.encode(modeN, forKey: .modeN)
        try c.encode(PackedVectorCodec.packDoubles(vC), forKey: .vCData)
        try c.encode(direction, forKey: .direction)
        try c.encodeIfPresent(symmetryTag, forKey: .symmetryTag)
        try c.encode(suggestedPinDOFs, forKey: .suggestedPinDOFs)
    }

    public init(
        id: UUID = UUID(),
        muC: Double,
        eigIndex: Int,
        modeN: Int,
        vC: [Double],
        direction: Int,
        symmetryTag: String? = nil,
        suggestedPinDOFs: [Int] = []
    ) {
        self.id = id
        self.muC = muC
        self.eigIndex = eigIndex
        self.modeN = modeN
        self.vC = vC
        self.direction = direction
        self.symmetryTag = symmetryTag
        self.suggestedPinDOFs = suggestedPinDOFs
    }
}

/// A single equilibrium state along a traced branch.
public struct BranchPoint: Sendable, Identifiable, Codable {
    public let id: UUID
    public let mu: Double
    public let w: [Double]
    public let energy: Double
    public let force: Double
    public let ampS: Double
    public let kappaRaw: Double
    public let kappaH1: Double
    public let nNeg: Int
    public let tMu: Double
    public let isFold: Bool
    public let lowestEigs: [Double]
    public let extra: StateExtra
    /// Optional compact nodal accumulated substrate plastic slip `p_s` (`count == mesh.nNodes`), populated only for `.elastoplastic` substrate.
    public let substrateSlip: [Float]?
    /// Optional compact nodal 2D bilayer substrate equivalent plastic strain `p_sub` (`count == mesh.nNodes`).
    public let substratePlasticStrain: [Float]?
    /// Optional compact nodal 2D bilayer substrate von Mises stress `sigma_sub` (`count == mesh.nNodes`).
    public let substrateVonMises: [Float]?
    /// Optional compact nodal pre-escape bifurcation eigenmode `β*^(1)` (`count == mesh.nNodes`, max |β*^(1)| = 1),
    /// populated only on load steps where Algorithm 3 escape succeeded.
    public let escapeEigenmode: [Float]?
    /// Lowest reduced-Hessian eigenvalue `λ₁ < 0` on the unstable pre-escape saddle before jumping.
    public let escapeLambda1: Double?
    /// Negative inertia `n₋ >= 1` on the unstable pre-escape saddle before jumping.
    public let escapeNNeg: Int?

    private enum CodingKeys: String, CodingKey {
        case id, mu, wData, energy, force, ampS, kappaRaw, kappaH1, nNeg, tMu, isFold
        case lowestEigs, extra, substrateSlipData, substratePlasticStrainData, substrateVonMisesData
        case escapeEigenmodeData, escapeLambda1, escapeNNeg
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        mu = try c.decode(Double.self, forKey: .mu)
        w = try PackedVectorCodec.unpackDoubles(try c.decode(Data.self, forKey: .wData))
        energy = try c.decode(Double.self, forKey: .energy)
        force = try c.decode(Double.self, forKey: .force)
        ampS = try c.decode(Double.self, forKey: .ampS)
        kappaRaw = try c.decode(Double.self, forKey: .kappaRaw)
        kappaH1 = try c.decode(Double.self, forKey: .kappaH1)
        nNeg = try c.decode(Int.self, forKey: .nNeg)
        tMu = try c.decode(Double.self, forKey: .tMu)
        isFold = try c.decode(Bool.self, forKey: .isFold)
        lowestEigs = try c.decode([Double].self, forKey: .lowestEigs)
        extra = try c.decode(StateExtra.self, forKey: .extra)
        if let d = try c.decodeIfPresent(Data.self, forKey: .substrateSlipData) {
            substrateSlip = try PackedVectorCodec.unpackFloats(d)
        } else {
            substrateSlip = nil
        }
        if let d = try c.decodeIfPresent(Data.self, forKey: .substratePlasticStrainData) {
            substratePlasticStrain = try PackedVectorCodec.unpackFloats(d)
        } else {
            substratePlasticStrain = nil
        }
        if let d = try c.decodeIfPresent(Data.self, forKey: .substrateVonMisesData) {
            substrateVonMises = try PackedVectorCodec.unpackFloats(d)
        } else {
            substrateVonMises = nil
        }
        if let d = try c.decodeIfPresent(Data.self, forKey: .escapeEigenmodeData) {
            escapeEigenmode = try PackedVectorCodec.unpackFloats(d)
        } else {
            escapeEigenmode = nil
        }
        escapeLambda1 = try c.decodeIfPresent(Double.self, forKey: .escapeLambda1)
        escapeNNeg = try c.decodeIfPresent(Int.self, forKey: .escapeNNeg)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(mu, forKey: .mu)
        try c.encode(PackedVectorCodec.packDoubles(w), forKey: .wData)
        try c.encode(energy, forKey: .energy)
        try c.encode(force, forKey: .force)
        try c.encode(ampS, forKey: .ampS)
        try c.encode(kappaRaw, forKey: .kappaRaw)
        try c.encode(kappaH1, forKey: .kappaH1)
        try c.encode(nNeg, forKey: .nNeg)
        try c.encode(tMu, forKey: .tMu)
        try c.encode(isFold, forKey: .isFold)
        try c.encode(lowestEigs, forKey: .lowestEigs)
        try c.encode(extra, forKey: .extra)
        if let substrateSlip {
            try c.encode(PackedVectorCodec.packFloats(substrateSlip), forKey: .substrateSlipData)
        }
        if let substratePlasticStrain {
            try c.encode(PackedVectorCodec.packFloats(substratePlasticStrain), forKey: .substratePlasticStrainData)
        }
        if let substrateVonMises {
            try c.encode(PackedVectorCodec.packFloats(substrateVonMises), forKey: .substrateVonMisesData)
        }
        if let escapeEigenmode {
            try c.encode(PackedVectorCodec.packFloats(escapeEigenmode), forKey: .escapeEigenmodeData)
        }
        if let escapeLambda1, escapeLambda1.isFinite {
            try c.encode(escapeLambda1, forKey: .escapeLambda1)
        }
        if let escapeNNeg {
            try c.encode(escapeNNeg, forKey: .escapeNNeg)
        }
    }

    public init(
        id: UUID = UUID(),
        mu: Double,
        w: [Double],
        energy: Double,
        force: Double,
        ampS: Double,
        kappaRaw: Double,
        kappaH1: Double,
        nNeg: Int,
        tMu: Double,
        isFold: Bool = false,
        lowestEigs: [Double] = [],
        extra: StateExtra,
        substrateSlip: [Float]? = nil,
        substratePlasticStrain: [Float]? = nil,
        substrateVonMises: [Float]? = nil,
        escapeEigenmode: [Float]? = nil,
        escapeLambda1: Double? = nil,
        escapeNNeg: Int? = nil
    ) {
        self.id = id
        self.mu = mu
        self.w = w
        self.energy = energy
        self.force = force
        self.ampS = ampS
        self.kappaRaw = kappaRaw
        self.kappaH1 = kappaH1
        self.nNeg = nNeg
        self.tMu = tMu
        self.isFold = isFold
        self.lowestEigs = lowestEigs
        self.extra = extra
        self.substrateSlip = substrateSlip
        self.substratePlasticStrain = substratePlasticStrain
        self.substrateVonMises = substrateVonMises
        self.escapeEigenmode = escapeEigenmode
        self.escapeLambda1 = escapeLambda1
        self.escapeNNeg = escapeNNeg
    }
}

/// A traced equilibrium branch with refined folds, Maxwell points, and metadata.
public struct Branch: Sendable, Identifiable, Codable {
    public let id: UUID
    public var label: String
    public var depth: Int             // 0 = trivial/root, 1 = primary, 2 = secondary, 3 = tertiary
    public var parentBranchID: UUID?
    public var parentBifurcationID: UUID?
    public var modeN: Int
    public var sign: Int
    public var muStart: Double
    public var points: [BranchPoint]
    public var folds: [BranchPoint]
    public var maxwells: [BranchPoint]
    public var reconnected: Bool
    public var stopReason: String
    public var pinnedDOFs: [Int]

    public init(
        id: UUID = UUID(),
        label: String,
        depth: Int = 1,
        parentBranchID: UUID? = nil,
        parentBifurcationID: UUID? = nil,
        modeN: Int = 1,
        sign: Int = 1,
        muStart: Double,
        points: [BranchPoint] = [],
        folds: [BranchPoint] = [],
        maxwells: [BranchPoint] = [],
        reconnected: Bool = false,
        stopReason: String = "",
        pinnedDOFs: [Int] = []
    ) {
        self.id = id
        self.label = label
        self.depth = depth
        self.parentBranchID = parentBranchID
        self.parentBifurcationID = parentBifurcationID
        self.modeN = modeN
        self.sign = sign
        self.muStart = muStart
        self.points = points
        self.folds = folds
        self.maxwells = maxwells
        self.reconnected = reconnected
        self.stopReason = stopReason
        self.pinnedDOFs = pinnedDOFs
    }
}

/// Configuration for Keller S-weighted pseudo-arclength continuation.
public struct ContinuationOptions: Sendable, Equatable, Codable {
    public var muMin: Double
    public var muMax: Double
    public var dsInit: Double
    public var dsMin: Double
    public var dsMax: Double
    public var maxSteps: Int
    public var thetaMu: Double
    public var stopOnReconnect: Bool
    public var computeH1: Bool
    public var refineFolds: Bool
    public var refineMaxwells: Bool
    public var trackedEigsCount: Int
    public var pinDOFs: [Int]
    public var muBifStart: Double?
    public var startPointOverride: (w: [Double], mu: Double)?

    private enum CodingKeys: String, CodingKey {
        case muMin, muMax, dsInit, dsMin, dsMax, maxSteps, thetaMu
        case stopOnReconnect, computeH1, refineFolds, refineMaxwells, trackedEigsCount
        case pinDOFs, muBifStart, startPointOverrideWData, startPointOverrideMu
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        muMin = try c.decode(Double.self, forKey: .muMin)
        muMax = try c.decode(Double.self, forKey: .muMax)
        dsInit = try c.decode(Double.self, forKey: .dsInit)
        dsMin = try c.decode(Double.self, forKey: .dsMin)
        dsMax = try c.decode(Double.self, forKey: .dsMax)
        maxSteps = try c.decode(Int.self, forKey: .maxSteps)
        thetaMu = try c.decode(Double.self, forKey: .thetaMu)
        stopOnReconnect = try c.decode(Bool.self, forKey: .stopOnReconnect)
        computeH1 = try c.decode(Bool.self, forKey: .computeH1)
        refineFolds = try c.decode(Bool.self, forKey: .refineFolds)
        refineMaxwells = try c.decode(Bool.self, forKey: .refineMaxwells)
        trackedEigsCount = try c.decode(Int.self, forKey: .trackedEigsCount)
        pinDOFs = try c.decode([Int].self, forKey: .pinDOFs)
        muBifStart = try c.decodeIfPresent(Double.self, forKey: .muBifStart)
        if let wData = try c.decodeIfPresent(Data.self, forKey: .startPointOverrideWData),
           let muVal = try c.decodeIfPresent(Double.self, forKey: .startPointOverrideMu) {
            startPointOverride = (w: try PackedVectorCodec.unpackDoubles(wData), mu: muVal)
        } else {
            startPointOverride = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(muMin, forKey: .muMin)
        try c.encode(muMax, forKey: .muMax)
        try c.encode(dsInit, forKey: .dsInit)
        try c.encode(dsMin, forKey: .dsMin)
        try c.encode(dsMax, forKey: .dsMax)
        try c.encode(maxSteps, forKey: .maxSteps)
        try c.encode(thetaMu, forKey: .thetaMu)
        try c.encode(stopOnReconnect, forKey: .stopOnReconnect)
        try c.encode(computeH1, forKey: .computeH1)
        try c.encode(refineFolds, forKey: .refineFolds)
        try c.encode(refineMaxwells, forKey: .refineMaxwells)
        try c.encode(trackedEigsCount, forKey: .trackedEigsCount)
        try c.encode(pinDOFs, forKey: .pinDOFs)
        try c.encodeIfPresent(muBifStart, forKey: .muBifStart)
        if let start = startPointOverride {
            try c.encode(PackedVectorCodec.packDoubles(start.w), forKey: .startPointOverrideWData)
            try c.encode(start.mu, forKey: .startPointOverrideMu)
        }
    }

    public static func == (lhs: ContinuationOptions, rhs: ContinuationOptions) -> Bool {
        lhs.muMin == rhs.muMin &&
        lhs.muMax == rhs.muMax &&
        lhs.dsInit == rhs.dsInit &&
        lhs.dsMin == rhs.dsMin &&
        lhs.dsMax == rhs.dsMax &&
        lhs.maxSteps == rhs.maxSteps &&
        lhs.thetaMu == rhs.thetaMu &&
        lhs.stopOnReconnect == rhs.stopOnReconnect &&
        lhs.computeH1 == rhs.computeH1 &&
        lhs.refineFolds == rhs.refineFolds &&
        lhs.refineMaxwells == rhs.refineMaxwells &&
        lhs.trackedEigsCount == rhs.trackedEigsCount &&
        lhs.pinDOFs == rhs.pinDOFs &&
        lhs.muBifStart == rhs.muBifStart &&
        lhs.startPointOverride?.mu == rhs.startPointOverride?.mu &&
        lhs.startPointOverride?.w == rhs.startPointOverride?.w
    }

    public init(
        muMin: Double = 0.0,
        muMax: Double = 50.0,
        dsInit: Double = 0.05,
        dsMin: Double = 1e-5,
        dsMax: Double = 0.5,
        maxSteps: Int = 800,
        thetaMu: Double = 1.0,
        stopOnReconnect: Bool = true,
        computeH1: Bool = false,
        refineFolds: Bool = true,
        refineMaxwells: Bool = true,
        trackedEigsCount: Int = 8,
        pinDOFs: [Int] = [],
        muBifStart: Double? = nil,
        startPointOverride: (w: [Double], mu: Double)? = nil
    ) {
        self.muMin = muMin
        self.muMax = muMax
        self.dsInit = dsInit
        self.dsMin = dsMin
        self.dsMax = dsMax
        self.maxSteps = maxSteps
        self.thetaMu = thetaMu
        self.stopOnReconnect = stopOnReconnect
        self.computeH1 = computeH1
        self.refineFolds = refineFolds
        self.refineMaxwells = refineMaxwells
        self.trackedEigsCount = trackedEigsCount
        self.pinDOFs = pinDOFs
        self.muBifStart = muBifStart
        self.startPointOverride = startPointOverride
    }
}

/// Core Keller S-weighted pseudo-arclength continuation engine.
public enum ContinuationEngine {

    internal static func activeIndices(n: Int, pinDOFs: [Int]) -> [Int]? {
        guard !pinDOFs.isEmpty else { return nil }
        let pinSet = Set(pinDOFs)
        return (0..<n).filter { !pinSet.contains($0) }
    }

    /// Locate all bifurcation points along the trivial branch w = 0 in [muMin, muMax].
    /// Uses exact banded inertia n_-(mu), recursively bisects any bracket with |Delta n_-| > 1,
    /// and refines each simple crossing with swap-proof `brentq` on the m-th sorted eigenvalue.
    public static func findTrivialBifurcations(
        model: any VariationalModel,
        muMin: Double,
        muMax: Double,
        nScan: Int = 250,
        maxEigsCheck: Int = 20,
        tol: Double = 1e-11
    ) -> [BifurcationPoint] {
        let nFree = model.nFreeDOFs
        let loMu = min(muMin, muMax)
        let hiMu = max(muMin, muMax)
        guard loMu.isFinite, hiMu.isFinite, hiMu > loMu else { return [] }

        func inertiaOf(_ mu: Double) -> Int? {
            let wHom = model.homogeneousState(mu: mu)
            let st = model.evalState(wFree: wHom, mu: mu, needJac: true)
            guard st.valid, let K = st.stiffness else { return nil }
            return AccelerateLA.countNegativeEigenvalues(K)
        }

        var mus: [Double] = []
        var inerts: [Int] = []
        mus.reserveCapacity(nScan)
        inerts.reserveCapacity(nScan)

        let denom = Double(max(1, nScan - 1))
        for i in 0..<nScan {
            if Task.isCancelled { return [] }
            let mu = loMu + (hiMu - loMu) * Double(i) / denom
            if let nNeg = inertiaOf(mu) {
                mus.append(mu)
                inerts.append(nNeg)
            }
        }
        guard mus.count >= 2 else { return [] }

        var stack: [(Double, Double, Int, Int)] = []
        for i in stride(from: mus.count - 2, through: 0, by: -1) {
            if inerts[i] != inerts[i + 1] {
                stack.append((mus[i], mus[i + 1], inerts[i], inerts[i + 1]))
            }
        }

        var isolated: [(Double, Double, Int, Int)] = []
        while let (a, b, na, nb) = stack.popLast() {
            if Task.isCancelled { return [] }
            if abs(nb - na) == 1 {
                isolated.append((a, b, na, nb))
            } else if abs(nb - na) > 1 && (b - a) > 1e-10 {
                let probeFracs = [0.5, 0.38196601125, 0.61803398875]
                var splitDone = false
                for frac in probeFracs {
                    let mid = a + frac * (b - a)
                    if let nm = inertiaOf(mid) {
                        if nm != nb { stack.append((mid, b, nm, nb)) }
                        if na != nm { stack.append((a, mid, na, nm)) }
                        splitDone = true
                        break
                    }
                }
                if !splitDone {
                    for mIdx in min(na, nb)..<max(na, nb) {
                        isolated.append(nb > na ? (a, b, mIdx, mIdx + 1) : (a, b, mIdx + 1, mIdx))
                    }
                }
            } else {
                let multCap = model.periodicMultiplicityCap
                if multCap > 1 && abs(nb - na) <= multCap && abs(nb - na) >= 2 {
                    // Exact periodic multiplicity-2 (semi-periodic) or multiplicity-4 (T^2) crossing:
                    // keep one canonical representative rather than emitting duplicate orbit modes.
                    let mIdx = min(na, nb)
                    isolated.append(nb > na ? (a, b, mIdx, mIdx + 1) : (a, b, mIdx + 1, mIdx))
                } else {
                    for mIdx in min(na, nb)..<max(na, nb) {
                        isolated.append(nb > na ? (a, b, mIdx, mIdx + 1) : (a, b, mIdx + 1, mIdx))
                    }
                }
            }
        }

        var bifs: [BifurcationPoint] = []
        for (a, b, na, nb) in isolated {
            if Task.isCancelled { break }
            let m = min(na, nb)
            let kReq = min(max(m + 3, 4), nFree)

            func eigM(_ mu: Double) -> Double {
                let wHom = model.homogeneousState(mu: mu)
                let st = model.evalState(wFree: wHom, mu: mu, needJac: true)
                guard st.valid, let K = st.stiffness else { return .nan }
                let (vals, _) = AccelerateLA.smallestEigenpairs(K, k: kReq, computeVectors: false)
                guard m < vals.count else { return .nan }
                return vals[m]
            }

            let fa = eigM(a)
            let fb = eigM(b)
            let muC: Double
            if fa.isFinite && fb.isFinite && ((fa >= 0.0 && fb <= 0.0) || (fa <= 0.0 && fb >= 0.0)),
               let root = AccelerateLA.brentq(eigM, a: a, b: b, xtol: tol, rtol: tol) {
                muC = root
            } else {
                muC = 0.5 * (a + b)
            }

            let wHomC = model.homogeneousState(mu: muC)
            let stC = model.evalState(wFree: wHomC, mu: muC, needJac: true)
            guard stC.valid, let Kc = stC.stiffness else { continue }
            let kVec = min(max(maxEigsCheck, m + 3), nFree)
            let (vals, vecs) = AccelerateLA.smallestEigenpairs(Kc, k: kVec, computeVectors: true)
            guard !vals.isEmpty, vals.count == vecs.count else { continue }

            var idxZero = min(m, vals.count - 1)
            if abs(vals[idxZero]) >= 1e-6 {
                var minAbs = abs(vals[0])
                idxZero = 0
                for i in 1..<vals.count {
                    if abs(vals[i]) < minAbs {
                        minAbs = abs(vals[i])
                        idxZero = i
                    }
                }
            }
            let dir = nb > na ? 1 : -1

            // For degenerate periodic crossings (e.g. D4 4-spot or 2-spot on T²), ask the model
            // for canonical equivariant branch seeds (stripes & squares) before falling back to a single mode.
            let kScale = max(1.0, Kc.maxAbsDiagonal())
            let degTol = max(1e-3, 5e-4 * kScale)
            let kernelCap = max(2, model.periodicMultiplicityCap)
            var kernelVecs: [[Double]] = []
            if abs(vals[idxZero]) <= degTol {
                for j in 0..<vals.count where abs(vals[j] - vals[idxZero]) <= degTol && abs(vals[j]) <= 2.0 * degTol {
                    kernelVecs.append(vecs[j])
                    if kernelVecs.count >= kernelCap { break }
                }
            }
            if kernelVecs.count >= 2,
               let decomposed = model.decomposeDegenerateKernel(kernelVecs),
               !decomposed.isEmpty {
                for item in decomposed {
                    let modeN = model.modeNumberEstimate(item.vector)
                    bifs.append(BifurcationPoint(
                        muC: muC, eigIndex: m, modeN: modeN, vC: item.vector,
                        direction: dir, symmetryTag: item.tag, suggestedPinDOFs: item.pinDOFs
                    ))
                }
            } else {
                var v = vecs[idxZero]
                let vNormS = model.normS(v)
                if vNormS > 0.0 {
                    let inv = 1.0 / vNormS
                    for i in 0..<v.count { v[i] *= inv }
                }

                model.canonicalizeEigenvectorSign(&v)

                let modeN = model.modeNumberEstimate(v)
                bifs.append(BifurcationPoint(muC: muC, eigIndex: m, modeN: modeN, vC: v, direction: dir))
            }
        }

        bifs.sort { $0.muC < $1.muC }
        return bifs
    }

    /// Build a `BranchPoint` computing lowest eigenvalues, exact Morse index `nNeg`, and optional `kappaH1`.
    public static func makeBranchPoint(
        model: any VariationalModel,
        w: [Double],
        mu: Double,
        state st: EvalState,
        tMu: Double,
        computeH1: Bool = false,
        isFold: Bool = false,
        trackedEigsCount: Int = 8
    ) -> BranchPoint {
        let wHom = model.homogeneousState(mu: mu)
        var wFluct = w
        for i in 0..<min(wFluct.count, wHom.count) { wFluct[i] -= wHom[i] }
        let ampS = model.normS(wFluct)
        let resolvedSt: EvalState = (st.valid && st.stiffness != nil)
            ? st
            : model.evalState(wFree: w, mu: mu, needJac: true)
        guard resolvedSt.valid, let K = resolvedSt.stiffness else {
            return BranchPoint(
                mu: mu, w: w, energy: resolvedSt.energy, force: resolvedSt.force,
                ampS: ampS, kappaRaw: .nan, kappaH1: .nan, nNeg: -1,
                tMu: tMu, isFold: isFold, lowestEigs: [], extra: resolvedSt.extra
            )
        }
        let kQuery = min(max(trackedEigsCount, 4), model.nFreeDOFs)
        let (vals, _) = AccelerateLA.smallestEigenpairs(K, k: kQuery, computeVectors: false)
        let kappaRaw = vals.first ?? .nan

        var nNeg: Int
        if case .sparse = K {
            // For 2D sparse stiffness, always trust exact Sylvester inertia (`SparseGetInertia`)
            // so degenerate multiplicity >= 2 modes can never skew Morse index counts.
            if let exactNeg = AccelerateLA.countNegativeEigenvalues(K) {
                nNeg = exactNeg
            } else if let lastVal = vals.last, lastVal >= -1e-13 {
                nNeg = vals.reduce(0) { $0 + ($1 < -1e-13 ? 1 : 0) }
            } else {
                nNeg = -1
            }
        } else if let lastVal = vals.last, lastVal >= -1e-13 {
            nNeg = vals.reduce(0) { $0 + ($1 < -1e-13 ? 1 : 0) }
        } else if !vals.isEmpty, let exactNeg = AccelerateLA.countNegativeEigenvalues(K) {
            nNeg = exactNeg
        } else {
            // Eigensolver failed — mark unknown (-1) rather than falsely claiming stable (0).
            nNeg = -1
        }

        // Neutralize exponentially small Goldstone translation noise (up to 1 mode in 1D / semi-periodic,
        // or up to 2 modes on doubly-periodic T² for 2D square/checkerboard patterns):
        // check each tiny negative eigenvalue against the S-orthonormalized translation tangent subspace.
        if nNeg > 0,
           model.supportsGoldstoneTranslation,
           ampS > 1e-3,
           !vals.isEmpty {
            let rawTrans = model.translationModes(of: w)
            var qTrans: [[Double]] = []
            for raw in rawTrans {
                var g = raw
                for q in qTrans {
                    let c = model.dotS(g, q)
                    for i in 0..<g.count { g[i] -= c * q[i] }
                }
                let ng = model.normS(g)
                if ng > 1e-8 {
                    let inv = 1.0 / ng
                    for i in 0..<g.count { g[i] *= inv }
                    qTrans.append(g)
                }
            }
            if !qTrans.isEmpty {
                let refPos = vals.first(where: { $0 > 1e-10 }) ?? 0.0
                let tinyTol = max(1e-5, 1e-3 * refPos)
                let checkCount = min(nNeg, vals.count)
                var hasTinyNeg = false
                for j in 0..<checkCount where vals[j] < 0.0 && abs(vals[j]) < tinyTol {
                    hasTinyNeg = true
                    break
                }
                if hasTinyNeg {
                    let (_, vecs) = AccelerateLA.smallestEigenpairs(K, k: checkCount, computeVectors: true)
                    var neutralized = 0
                    for j in 0..<min(checkCount, vecs.count) {
                        guard neutralized < qTrans.count else { break }
                        guard vals[j] < 0.0 && abs(vals[j]) < tinyTol else { continue }
                        let vj = vecs[j]
                        let normV = model.normS(vj)
                        guard normV > 1e-12 else { continue }
                        var projSq = 0.0
                        for q in qTrans {
                            let c = model.dotS(vj, q)
                            projSq += c * c
                        }
                        let cosSubspace = sqrt(max(0.0, projSq)) / normV
                        if cosSubspace > 0.85 {
                            neutralized += 1
                        }
                    }
                    nNeg = max(0, nNeg - neutralized)
                }
            }
        }

        let kappaH1 = computeH1
            ? AccelerateLA.smallestGeneralizedEigenvalue(K, metric: model.metricMatrix)
            : kappaRaw

        return BranchPoint(
            mu: mu,
            w: w,
            energy: resolvedSt.energy,
            force: resolvedSt.force,
            ampS: ampS,
            kappaRaw: kappaRaw,
            kappaH1: kappaH1,
            nNeg: nNeg,
            tMu: tMu,
            isFold: isFold,
            lowestEigs: vals,
            extra: resolvedSt.extra
        )
    }

    /// Row-scaled bordered Newton corrector onto hyperplane:
    ///   R_a(w, mu) = 0,   t_w^T S (w - wPred) + thetaMu * t_mu * (mu - muPred) = 0.
    public static func correctHyperplane(
        model: any VariationalModel,
        wInit: [Double],
        muInit: Double,
        tW: [Double],
        tMu: Double,
        wPred: [Double],
        muPred: Double,
        thetaMu: Double = 1.0,
        maxNewton: Int = 10,
        tolR: Double = 1e-10,
        tolG: Double = 1e-10,
        active: [Int]? = nil
    ) -> (ok: Bool, w: [Double], mu: Double, state: EvalState, iters: Int) {
        var w = wInit
        var mu = muInit
        var st = model.evalState(wFree: w, mu: mu, needJac: true)
        guard st.valid else { return (false, w, mu, st, 0) }

        func maxAbsResidual(_ R: [Double]) -> Double {
            if let active {
                var m = 0.0
                for idx in active {
                    let v = abs(R[idx])
                    if v > m { m = v }
                }
                return m
            }
            var m = 0.0
            for v in R {
                let av = abs(v)
                if av > m { m = av }
            }
            return m
        }

        func maxAbsVec(_ x: [Double]) -> Double {
            var m = 0.0
            for v in x {
                let av = abs(v)
                if av > m { m = av }
            }
            return m
        }

        func diffVec(_ a: [Double], _ b: [Double]) -> [Double] {
            var out = Array(repeating: 0.0, count: a.count)
            for i in 0..<a.count { out[i] = a[i] - b[i] }
            return out
        }

        for it in 0..<maxNewton {
            guard let K = st.stiffness, let Rmu = st.residualMu else {
                return (false, w, mu, st, it)
            }
            let R = st.residual
            let resR = maxAbsResidual(R)
            let gArc = model.dotS(tW, diffVec(w, wPred)) + thetaMu * tMu * (mu - muPred)

            let diagMax = K.maxAbsDiagonal()
            let tolREff = max(tolR, 1e-13 * diagMax * (1.0 + maxAbsVec(w)))
            if resR < tolREff && abs(gArc) < tolG {
                return (true, w, mu, st, it)
            }

            let negR = R.map { -$0 }
            guard let (dw, dmu) = AccelerateLA.solveBordered(
                K: K, Rmu: Rmu, rowW: tW, rowMu: thetaMu * tMu,
                rhsW: negR, rhsArc: -gArc, metricS: model.metricMatrix, active: active
            ) else {
                return (false, w, mu, st, it)
            }

            let stepNorm = max(model.normS(dw), abs(dmu))

            // Admissibility backtracking
            var alphaLS = 1.0
            var accepted = false
            var stNext: EvalState = .invalid
            for _ in 0..<12 {
                var wTry = Array(repeating: 0.0, count: w.count)
                for i in 0..<w.count { wTry[i] = w[i] + alphaLS * dw[i] }
                let muTry = mu + alphaLS * dmu
                let stTry = model.evalState(wFree: wTry, mu: muTry, needJac: alphaLS == 1.0)
                if stTry.valid {
                    let stFull = (alphaLS == 1.0) ? stTry : model.evalState(wFree: wTry, mu: muTry, needJac: true)
                    if stFull.valid {
                        w = wTry
                        mu = muTry
                        stNext = stFull
                        accepted = true
                        break
                    }
                }
                alphaLS *= 0.5
            }
            if !accepted {
                return (false, w, mu, st, it)
            }

            st = stNext
            if stepNorm < 1e-11 {
                let resN = maxAbsResidual(st.residual)
                let gN = model.dotS(tW, diffVec(w, wPred)) + thetaMu * tMu * (mu - muPred)
                if resN < max(1e-7, 1e-11 * diagMax) && abs(gN) < tolG * 10.0 {
                    return (true, w, mu, st, it + 1)
                }
            }
        }

        guard let K = st.stiffness else { return (false, w, mu, st, maxNewton) }
        let diagMax = K.maxAbsDiagonal()
        let tolREff = max(tolR * 10.0, 1e-12 * diagMax * (1.0 + maxAbsVec(w)))
        let gArc = model.dotS(tW, diffVec(w, wPred)) + thetaMu * tMu * (mu - muPred)
        let ok = maxAbsResidual(st.residual) < tolREff && abs(gArc) < tolG * 10.0
        return (ok, w, mu, st, maxNewton)
    }

    /// Compute unit tangent (tW, tMu) in the (S, thetaMu) norm, preserving orientation.
    public static func computeTangent(
        model: any VariationalModel,
        state st: EvalState,
        prevTW: [Double],
        prevTMu: Double,
        thetaMu: Double = 1.0,
        active: [Int]? = nil
    ) -> (tW: [Double], tMu: Double)? {
        guard let K = st.stiffness, let Rmu = st.residualMu else { return nil }
        let zeros = Array(repeating: 0.0, count: model.nFreeDOFs)
        guard var (tw, tmu) = AccelerateLA.solveBordered(
            K: K, Rmu: Rmu, rowW: prevTW, rowMu: thetaMu * prevTMu,
            rhsW: zeros, rhsArc: 1.0, metricS: model.metricMatrix, active: active
        ) else {
            return nil
        }
        let norm = sqrt(max(1e-30, model.dotS(tw, tw) + thetaMu * tmu * tmu))
        let inv = 1.0 / norm
        for i in 0..<tw.count { tw[i] *= inv }
        tmu *= inv
        if model.dotS(tw, prevTW) + thetaMu * tmu * prevTMu < 0.0 {
            for i in 0..<tw.count { tw[i] = -tw[i] }
            tmu = -tmu
        }
        return (tw, tmu)
    }

    /// Solve R(w, mu) = 0 at fixed mu via fast banded/sparse damped Newton.
    public static func solveEquilibriumFixedMu(
        model: any VariationalModel,
        wInit: [Double],
        mu: Double,
        maxNewton: Int = 25,
        tolR: Double = 1e-10,
        pinDOFs: [Int] = []
    ) -> (ok: Bool, w: [Double], state: EvalState) {
        let active = activeIndices(n: model.nFreeDOFs, pinDOFs: pinDOFs)
        var w = wInit
        var st = model.evalState(wFree: w, mu: mu, needJac: true)
        guard st.valid else { return (false, w, st) }

        func maxRes(_ R: [Double]) -> Double {
            if let active { return active.reduce(0.0) { max($0, abs(R[$1])) } }
            return R.reduce(0.0) { max($0, abs($1)) }
        }

        for _ in 0..<maxNewton {
            guard let K = st.stiffness else { return (false, w, st) }
            let diagMax = K.maxAbsDiagonal()
            let maxW = w.reduce(0.0) { max($0, abs($1)) }
            if maxRes(st.residual) < max(tolR, 1e-13 * diagMax * (1.0 + maxW)) {
                return (true, w, st)
            }
            let negR = st.residual.map { -$0 }
            guard let dw = AccelerateLA.solveSymmetric(K, rhs: negR, active: active) else {
                return (false, w, st)
            }
            var alphaLS = 1.0
            var accepted = false
            for _ in 0..<12 {
                var wTry = Array(repeating: 0.0, count: w.count)
                for i in 0..<w.count { wTry[i] = w[i] + alphaLS * dw[i] }
                let stTry = model.evalState(wFree: wTry, mu: mu, needJac: alphaLS == 1.0)
                if stTry.valid {
                    let stFull = (alphaLS == 1.0) ? stTry : model.evalState(wFree: wTry, mu: mu, needJac: true)
                    if stFull.valid {
                        w = wTry
                        st = stFull
                        accepted = true
                        break
                    }
                }
                alphaLS *= 0.5
            }
            if !accepted { return (false, w, st) }
        }
        guard let K = st.stiffness else { return (false, w, st) }
        let diagMax = K.maxAbsDiagonal()
        let maxW = w.reduce(0.0) { max($0, abs($1)) }
        let ok = maxRes(st.residual) < max(1e-8, 1e-12 * diagMax * (1.0 + maxW))
        return (ok, w, st)
    }

    /// Refine exact fold point where tMu = 0 along [(w0, mu0), (w1, mu1)] via `brentq`.
    public static func refineFold(
        model: any VariationalModel,
        w0: [Double], mu0: Double, tw0: [Double], tmu0: Double,
        w1: [Double], mu1: Double, tw1: [Double], tmu1: Double,
        thetaMu: Double = 1.0,
        active: [Int]? = nil,
        computeH1: Bool = false,
        trackedEigsCount: Int = 8
    ) -> BranchPoint? {
        guard tmu0 * tmu1 < 0.0 else { return nil }
        let dwSeg = zip(w1, w0).map(-)
        let dmuSeg = mu1 - mu0
        let segLen = sqrt(max(1e-30, model.dotS(dwSeg, dwSeg) + thetaMu * dmuSeg * dmuSeg))
        let secW = dwSeg.map { $0 / segLen }
        let secMu = dmuSeg / segLen
        let secAlign = model.dotS(secW, tw0) + thetaMu * secMu * tmu0
        let refW = secAlign >= 0.0 ? secW : secW.map { -$0 }
        let refMu = secAlign >= 0.0 ? secMu : -secMu

        var lastGood: (w: [Double], mu: Double, st: EvalState, tmu: Double)? = nil

        func evalTMu(_ sFrac: Double) -> Double {
            let wp = zip(w0, dwSeg).map { $0 + sFrac * $1 }
            let mup = mu0 + sFrac * dmuSeg
            let res = correctHyperplane(
                model: model, wInit: wp, muInit: mup,
                tW: secW, tMu: secMu, wPred: wp, muPred: mup,
                thetaMu: thetaMu, maxNewton: 12, active: active
            )
            guard res.ok, let (_, tmuf) = computeTangent(
                model: model, state: res.state, prevTW: refW, prevTMu: refMu,
                thetaMu: thetaMu, active: active
            ) else {
                return .nan
            }
            lastGood = (res.w, res.mu, res.state, tmuf)
            return tmuf
        }

        guard let sStar = AccelerateLA.brentq(evalTMu, a: 0.0, b: 1.0, xtol: 1e-7, maxIter: 20) else {
            return nil
        }
        let finalTMu = evalTMu(sStar)
        guard finalTMu.isFinite, abs(finalTMu) < 1e-3, let g = lastGood else { return nil }
        return makeBranchPoint(
            model: model, w: g.w, mu: g.mu, state: g.st, tMu: g.tmu,
            computeH1: computeH1, isFold: true, trackedEigsCount: trackedEigsCount
        )
    }

    /// Refine every Maxwell (GEM) crossing where dE = E - E_hom = 0 on stable segments via `brentq`.
    public static func refineMaxwellPoints(
        model: any VariationalModel,
        branch: Branch,
        thetaMu: Double = 1.0,
        pinDOFs: [Int] = [],
        computeH1: Bool = false,
        trackedEigsCount: Int = 8
    ) -> [BranchPoint] {
        let active = activeIndices(n: model.nFreeDOFs, pinDOFs: pinDOFs)
        let pts = branch.points
        guard pts.count >= 2 else { return [] }
        var refined: [BranchPoint] = []

        for i in 0..<(pts.count - 1) {
            if Task.isCancelled { break }
            let p0 = pts[i]
            let p1 = pts[i + 1]
            let d0 = p0.extra.dE
            let d1 = p1.extra.dE
            if (p0.nNeg == 0 || p1.nNeg == 0) && d0 * d1 <= 0.0 && p0.ampS > 0.05 && p1.ampS > 0.05 {
                let dwSeg = zip(p1.w, p0.w).map(-)
                let dmuSeg = p1.mu - p0.mu
                let segLen = sqrt(max(1e-30, model.dotS(dwSeg, dwSeg) + thetaMu * dmuSeg * dmuSeg))
                let secW = dwSeg.map { $0 / segLen }
                let secMu = dmuSeg / segLen

                var lastGood: (w: [Double], mu: Double, st: EvalState)? = nil

                func evalDE(_ sFrac: Double) -> Double {
                    let wp = zip(p0.w, dwSeg).map { $0 + sFrac * $1 }
                    let mup = p0.mu + sFrac * dmuSeg
                    let res = correctHyperplane(
                        model: model, wInit: wp, muInit: mup,
                        tW: secW, tMu: secMu, wPred: wp, muPred: mup,
                        thetaMu: thetaMu, maxNewton: 12, active: active
                    )
                    guard res.ok else { return .nan }
                    lastGood = (res.w, res.mu, res.state)
                    return res.state.extra.dE
                }

                if let sStar = AccelerateLA.brentq(evalDE, a: 0.0, b: 1.0, xtol: 1e-9, maxIter: 25) {
                    let finalDE = evalDE(sStar)
                    if finalDE.isFinite, abs(finalDE) < 1e-5, let g = lastGood {
                        let bp = makeBranchPoint(
                            model: model, w: g.w, mu: g.mu, state: g.st, tMu: p0.tMu,
                            computeH1: computeH1, isFold: false, trackedEigsCount: trackedEigsCount
                        )
                        let isDup = refined.contains {
                            abs($0.mu - bp.mu) < 1e-6 &&
                            model.normS(zip($0.w, bp.w).map(-)) < 1e-3
                        }
                        if bp.nNeg == 0 && !isDup {
                            refined.append(bp)
                        }
                    }
                }
            }
        }
        return refined
    }

    /// Distance from `(w, mu)` to the line segment `[(wA, muA), (wB, muB)]` in the `(S, thetaMu)` metric.
    public static func pointToSegmentDistance(
        w: [Double],
        mu: Double,
        wA: [Double],
        muA: Double,
        wB: [Double],
        muB: Double,
        model: any VariationalModel,
        thetaMu: Double
    ) -> Double {
        let dW = zip(wB, wA).map(-)
        let dMu = muB - muA
        let pW = zip(w, wA).map(-)
        let pMu = mu - muA
        let segLenSq = model.dotS(dW, dW) + thetaMu * dMu * dMu
        if segLenSq <= 1e-24 {
            return sqrt(max(0.0, model.dotS(pW, pW) + thetaMu * pMu * pMu))
        }
        let proj = (model.dotS(pW, dW) + thetaMu * pMu * dMu) / segLenSq
        let t = min(1.0, max(0.0, proj))
        let rW = zip(pW, dW).map { $0 - t * $1 }
        let rMu = pMu - t * dMu
        return sqrt(max(0.0, model.dotS(rW, rW) + thetaMu * rMu * rMu))
    }

    /// 1D convenience overload preserving exact API compatibility.
    public static func pointToSegmentDistance(
        w: [Double],
        mu: Double,
        wA: [Double],
        muA: Double,
        wB: [Double],
        muB: Double,
        mesh: HermiteMesh1D,
        thetaMu: Double
    ) -> Double {
        let dW = zip(wB, wA).map(-)
        let dMu = muB - muA
        let pW = zip(w, wA).map(-)
        let pMu = mu - muA
        let segLenSq = mesh.dotS(dW, dW) + thetaMu * dMu * dMu
        if segLenSq <= 1e-24 {
            return sqrt(max(0.0, mesh.dotS(pW, pW) + thetaMu * pMu * pMu))
        }
        let proj = (mesh.dotS(pW, dW) + thetaMu * pMu * dMu) / segLenSq
        let t = min(1.0, max(0.0, proj))
        let rW = zip(pW, dW).map { $0 - t * $1 }
        let rMu = pMu - t * dMu
        return sqrt(max(0.0, mesh.dotS(rW, rW) + thetaMu * rMu * rMu))
    }

    /// Switch from trivial branch (0, muC) onto the bifurcating branch along `sign * bif.vC`.
    public static func branchSwitchFromTrivial(
        model: any VariationalModel,
        bif: BifurcationPoint,
        sign: Int = 1,
        delta: Double = 0.03,
        thetaMu: Double = 1.0,
        pinDOFs: [Int] = []
    ) -> (w: [Double], mu: Double, state: EvalState, tW: [Double], tMu: Double)? {
        let active = activeIndices(n: model.nFreeDOFs, pinDOFs: pinDOFs)
        let wHomC = model.homogeneousState(mu: bif.muC)
        var v = bif.vC.map { Double(sign) * $0 }
        for idx in pinDOFs where idx >= 0 && idx < v.count {
            v[idx] = 0.0
        }
        let vNorm = model.normS(v)
        guard vNorm > 0.0 else { return nil }
        let invV = 1.0 / vNorm
        for i in 0..<v.count { v[i] *= invV }

        // If the homogeneous branch moves with mu (e.g. AT2/AT1 alpha_hom(mu) != const),
        // orthogonalize the switching predictor (v, 0) against the unit homogeneous tangent (tW_hom, tMu_hom)
        // so the hyperplane corrector cannot slide back onto the homogeneous curve.
        let epsHom = max(1e-6, 1e-5 * max(1.0, abs(bif.muC)))
        let muPlus = bif.muC + epsHom
        let muMinus = (model.formulation == .eulerian) ? max(1e-9, bif.muC - epsHom) : (bif.muC - epsHom)
        let wHomPlus = model.homogeneousState(mu: muPlus)
        let wHomMinus = model.homogeneousState(mu: muMinus)
        let dMuSpan = muPlus - muMinus
        var homSlope = Array(repeating: 0.0, count: v.count)
        if dMuSpan > 1e-12 {
            for i in 0..<v.count { homSlope[i] = (wHomPlus[i] - wHomMinus[i]) / dMuSpan }
        }
        let homNorm = sqrt(max(1e-30, model.dotS(homSlope, homSlope) + thetaMu))
        let tHomW = homSlope.map { $0 / homNorm }
        let tHomMu = 1.0 / homNorm

        let projHom = model.dotS(v, tHomW)
        var tSwitchW = zip(v, tHomW).map { $0 - projHom * $1 }
        var tSwitchMu = -projHom * tHomMu
        let swNorm = sqrt(max(1e-30, model.dotS(tSwitchW, tSwitchW) + thetaMu * tSwitchMu * tSwitchMu))
        for i in 0..<tSwitchW.count { tSwitchW[i] /= swNorm }
        tSwitchMu /= swNorm

        var dCur = delta
        for _ in 0..<6 {
            let wPred = zip(wHomC, tSwitchW).map { $0 + dCur * $1 }
            let muPred = bif.muC + dCur * tSwitchMu
            let res = correctHyperplane(
                model: model, wInit: wPred, muInit: muPred,
                tW: tSwitchW, tMu: tSwitchMu, wPred: wPred, muPred: muPred,
                thetaMu: thetaMu, maxNewton: 14, active: active
            )
            if res.ok {
                let wHomRes = model.homogeneousState(mu: res.mu)
                let wFluct = zip(res.w, wHomRes).map(-)
                let amp = model.normS(wFluct)
                let align = abs(model.dotS(v, wFluct)) / max(amp, 1e-15)
                if amp > 0.25 * dCur && align > 0.80,
                   var (tw, tmu) = computeTangent(
                       model: model, state: res.state, prevTW: tSwitchW, prevTMu: tSwitchMu,
                       thetaMu: thetaMu, active: active
                   ) {
                    let dWFromBif = zip(res.w, wHomC).map(-)
                    let dMuFromBif = res.mu - bif.muC
                    if model.dotS(tw, dWFromBif) + thetaMu * tmu * dMuFromBif < 0.0 {
                        tw = tw.map { -$0 }
                        tmu = -tmu
                    }
                    return (res.w, res.mu, res.state, tw, tmu)
                }
            }
            dCur *= 0.5
        }
        return nil
    }

    /// Trace an equilibrium branch via Keller's S-weighted pseudo-arclength continuation.
    /// Supports cancellation via `Task.isCancelled`, exact fold & Maxwell refinement,
    /// trivial reconnection snapping, closed-loop isola detection, and optional parent-branch connection stop.
    public static func continueBranch(
        model: any VariationalModel,
        wStart: [Double],
        muStart: Double,
        tWStart: [Double],
        tMuStart: Double,
        label: String = "branch",
        depth: Int = 1,
        parentBranchID: UUID? = nil,
        parentBifurcationID: UUID? = nil,
        modeN: Int = 1,
        sign: Int = 1,
        options: ContinuationOptions = ContinuationOptions(),
        existingPointsForConnectCheck: [(w: [Double], mu: Double)] = [],
        existingBranchesForConnectCheck: [Branch] = []
    ) -> Branch {
        let nFree = model.nFreeDOFs
        let active = activeIndices(n: nFree, pinDOFs: options.pinDOFs)
        let muLoBound = min(options.muMin, options.muMax)
        let muHiBound = max(options.muMin, options.muMax)

        var branch = Branch(
            label: label,
            depth: depth,
            parentBranchID: parentBranchID,
            parentBifurcationID: parentBifurcationID,
            modeN: modeN,
            sign: sign,
            muStart: options.muBifStart ?? muStart,
            pinnedDOFs: options.pinDOFs
        )

        var w = wStart
        var mu = muStart
        var tw = tWStart
        var tmu = tMuStart
        let tnorm = sqrt(max(1e-30, model.dotS(tw, tw) + options.thetaMu * tmu * tmu))
        for i in 0..<tw.count { tw[i] /= tnorm }
        tmu /= tnorm

        let twInitial = tw
        let tmuInitial = tmu

        if let startOv = options.startPointOverride {
            let stOv = model.evalState(wFree: startOv.w, mu: startOv.mu, needJac: true)
            if stOv.valid {
                branch.points.append(makeBranchPoint(
                    model: model, w: startOv.w, mu: startOv.mu, state: stOv, tMu: 0.0,
                    computeH1: options.computeH1, trackedEigsCount: options.trackedEigsCount
                ))
            }
        } else if let muBif = options.muBifStart {
            let w0 = model.homogeneousState(mu: muBif)
            let st0 = model.evalState(wFree: w0, mu: muBif, needJac: true)
            if st0.valid {
                branch.points.append(makeBranchPoint(
                    model: model, w: w0, mu: muBif, state: st0, tMu: 0.0,
                    computeH1: options.computeH1, trackedEigsCount: options.trackedEigsCount
                ))
            }
        }

        var st = model.evalState(wFree: w, mu: mu, needJac: true)
        guard st.valid else {
            branch.stopReason = "invalid_start"
            return branch
        }
        branch.points.append(makeBranchPoint(
            model: model, w: w, mu: mu, state: st, tMu: tmu,
            computeH1: options.computeH1, trackedEigsCount: options.trackedEigsCount
        ))

        let dsMin = max(1e-10, options.dsMin)
        let dsMax = max(dsMin, options.dsMax)
        var ds = min(dsMax, max(dsMin, options.dsInit))
        let wHomInit = model.homogeneousState(mu: mu)
        let ampInit = model.normS(zip(w, wHomInit).map(-))
        var maxAmpSeen = ampInit
        var leftTrivial = false
        var leftParent = (depth <= 1)
        let originW = options.startPointOverride?.w ?? wStart
        let originMu = options.startPointOverride?.mu ?? muStart
        var maxDistFromStart = 0.0

        func metricDist(_ wa: [Double], _ mua: Double, _ wb: [Double], _ mub: Double) -> Double {
            let dw = zip(wa, wb).map(-)
            let dmu = mua - mub
            return sqrt(max(0.0, model.dotS(dw, dw) + options.thetaMu * dmu * dmu))
        }

        func extrapMuReconnect(_ fallbackMu: Double) -> Double {
            var muEst = fallbackMu
            if branch.points.count >= 2 {
                let p1 = branch.points[branch.points.count - 2]
                let p2 = branch.points[branch.points.count - 1]
                let a1Sq = p1.ampS * p1.ampS
                let a2Sq = p2.ampS * p2.ampS
                if a1Sq > 1.2 * a2Sq && a2Sq > 1e-12 {
                    let muExt = (a1Sq * p2.mu - a2Sq * p1.mu) / (a1Sq - a2Sq)
                    if abs(muExt - p2.mu) < 0.5 {
                        muEst = muExt
                    }
                }
            }
            if model.hasTrivialBranch {
                let span = max(0.05, 0.03 * abs(muEst))
                let lo = max(muLoBound, muEst - span)
                let hi = min(muHiBound, muEst + span)
                if hi > lo {
                    let localBifs = findTrivialBifurcations(
                        model: model, muMin: lo, muMax: hi, nScan: 15, tol: 1e-11
                    )
                    if !localBifs.isEmpty {
                        let sameMode = localBifs.filter { $0.modeN == modeN }
                        let cands = sameMode.isEmpty ? localBifs : sameMode
                        if let best = cands.min(by: { abs($0.muC - muEst) < abs($1.muC - muEst) }),
                           abs(best.muC - muEst) < span {
                            return best.muC
                        }
                    }
                }
            }
            return muEst
        }

        var stepCount = 0
        for _ in 0..<options.maxSteps {
            if Task.isCancelled {
                branch.stopReason = "cancelled"
                break
            }
            if mu < muLoBound || mu > muHiBound {
                branch.stopReason = "mu_bounds"
                break
            }

            var accepted = false
            while ds >= dsMin {
                if Task.isCancelled {
                    branch.stopReason = "cancelled"
                    break
                }
                let wPred = zip(w, tw).map { $0 + ds * $1 }
                let muPred = mu + ds * tmu
                let res = correctHyperplane(
                    model: model, wInit: wPred, muInit: muPred,
                    tW: tw, tMu: tmu, wPred: wPred, muPred: muPred,
                    thetaMu: options.thetaMu, active: active
                )
                if !res.ok {
                    ds *= 0.5
                    continue
                }

                let wNew = res.w
                let muNew = res.mu
                let stNew = res.state
                let nIt = res.iters

                let wHomPrev = model.homogeneousState(mu: mu)
                let wHomNew = model.homogeneousState(mu: muNew)
                let fluctPrev = zip(w, wHomPrev).map(-)
                let fluctNew = zip(wNew, wHomNew).map(-)
                let ampPrev = model.normS(fluctPrev)
                let ampNew = model.normS(fluctNew)

                if options.stopOnReconnect && model.hasTrivialBranch && leftTrivial && ampNew < 1e-6 && ampPrev > 0.20 {
                    ds *= 0.5
                    continue
                }

                // Check reconnection via sign flip across homogeneous branch onto -fluct twin
                if options.stopOnReconnect && model.hasTrivialBranch && leftTrivial && ampPrev > 1e-9 && ampNew > 1e-9 {
                    let cosW = model.dotS(fluctPrev, fluctNew) / (ampPrev * ampNew)
                    if cosW < -0.25 && min(ampPrev, ampNew) < 2.0 {
                        if ampPrev > 0.05 && ds > dsMin * 4.0 {
                            ds *= 0.4
                            continue
                        }
                        let frac = ampPrev / (ampPrev + ampNew)
                        let muRec = extrapMuReconnect(mu + frac * (muNew - mu))
                        let w0 = model.homogeneousState(mu: muRec)
                        let st0 = model.evalState(wFree: w0, mu: muRec, needJac: true)
                        if st0.valid {
                            branch.points.append(makeBranchPoint(
                                model: model, w: w0, mu: muRec, state: st0, tMu: 0.0,
                                computeH1: options.computeH1, trackedEigsCount: options.trackedEigsCount
                            ))
                        }
                        branch.reconnected = true
                        branch.stopReason = "reconnected_cross"
                        if options.refineMaxwells {
                            branch.maxwells = refineMaxwellPoints(
                                model: model, branch: branch, thetaMu: options.thetaMu, pinDOFs: options.pinDOFs,
                                computeH1: options.computeH1, trackedEigsCount: options.trackedEigsCount
                            )
                        }
                        return branch
                    }
                }

                // Check clean reconnection directly onto homogeneous branch
                if options.stopOnReconnect && model.hasTrivialBranch && leftTrivial && ampNew < 5e-4 {
                    let muRec = extrapMuReconnect(muNew)
                    let w0 = model.homogeneousState(mu: muRec)
                    let st0 = model.evalState(wFree: w0, mu: muRec, needJac: true)
                    if st0.valid {
                        branch.points.append(makeBranchPoint(
                            model: model, w: w0, mu: muRec, state: st0, tMu: 0.0,
                            computeH1: options.computeH1, trackedEigsCount: options.trackedEigsCount
                        ))
                    }
                    branch.reconnected = true
                    branch.stopReason = "reconnected"
                    if options.refineMaxwells {
                        branch.maxwells = refineMaxwellPoints(
                            model: model, branch: branch, thetaMu: options.thetaMu, pinDOFs: options.pinDOFs,
                            computeH1: options.computeH1, trackedEigsCount: options.trackedEigsCount
                        )
                    }
                    return branch
                }

                guard let (twNew, tmuNew) = computeTangent(
                    model: model, state: stNew, prevTW: tw, prevTMu: tmu,
                    thetaMu: options.thetaMu, active: active
                ) else {
                    ds *= 0.5
                    continue
                }

                let cosAng = model.dotS(tw, twNew) + options.thetaMu * tmu * tmuNew
                if !cosAng.isFinite || (cosAng < 0.50 && ds > dsMin * 2.0) {
                    ds *= 0.5
                    continue
                }

                // Refine fold precisely whenever tMu changes sign
                var isFold = (tmu * tmuNew < 0.0)
                if isFold && options.refineFolds {
                    if let bpFold = refineFold(
                        model: model,
                        w0: w, mu0: mu, tw0: tw, tmu0: tmu,
                        w1: wNew, mu1: muNew, tw1: twNew, tmu1: tmuNew,
                        thetaMu: options.thetaMu, active: active,
                        computeH1: options.computeH1,
                        trackedEigsCount: options.trackedEigsCount
                    ) {
                        branch.points.append(bpFold)
                        branch.folds.append(bpFold)
                        isFold = false
                    }
                }

                let bp = makeBranchPoint(
                    model: model, w: wNew, mu: muNew, state: stNew, tMu: tmuNew,
                    computeH1: options.computeH1, isFold: isFold,
                    trackedEigsCount: options.trackedEigsCount
                )
                branch.points.append(bp)
                if isFold {
                    branch.folds.append(bp)
                }

                w = wNew
                mu = muNew
                st = stNew
                tw = twNew
                tmu = tmuNew
                stepCount += 1

                maxAmpSeen = max(maxAmpSeen, ampNew)
                if maxAmpSeen > max(0.05, 1.8 * ampInit) {
                    leftTrivial = true
                }

                // Track departure from parent BP for secondary/tertiary branches
                if !leftParent {
                    let distOrigin = metricDist(w, mu, originW, originMu)
                    if stepCount >= 5 && distOrigin > max(0.05, 2.5 * options.dsInit) {
                        leftParent = true
                    }
                }

                // Closed-loop isola guard (require genuine excursion + capped return radius)
                let distStart = metricDist(w, mu, wStart, muStart)
                if distStart > maxDistFromStart { maxDistFromStart = distStart }
                if stepCount > 12 && maxDistFromStart > 0.20 {
                    let alignStart = model.dotS(tw, twInitial) + options.thetaMu * tmu * tmuInitial
                    let isolaTol = min(0.10, max(ds * 1.2, 0.04))
                    if distStart < isolaTol && alignStart > 0.7 {
                        branch.reconnected = true
                        branch.stopReason = "closed_isola"
                        if options.refineMaxwells {
                            branch.maxwells = refineMaxwellPoints(
                                model: model, branch: branch, thetaMu: options.thetaMu, pinDOFs: options.pinDOFs,
                                computeH1: options.computeH1, trackedEigsCount: options.trackedEigsCount
                            )
                        }
                        return branch
                    }
                }

                // Secondary/tertiary bridge reconnection to an existing parent/sibling branch (point-to-segment)
                if depth >= 2 && leftParent && (!existingBranchesForConnectCheck.isEmpty || !existingPointsForConnectCheck.isEmpty) {
                    let connectTol = 0.015
                    var connected = false
                    if !existingBranchesForConnectCheck.isEmpty {
                        outerBranches: for exBr in existingBranchesForConnectCheck {
                            let exPts = exBr.points
                            if exPts.count >= 2 {
                                for k in 0..<(exPts.count - 1) {
                                    let pA = exPts[k]
                                    let pB = exPts[k + 1]
                                    let muLoSeg = min(pA.mu, pB.mu) - 0.08
                                    let muHiSeg = max(pA.mu, pB.mu) + 0.08
                                    if mu < muLoSeg || mu > muHiSeg { continue }
                                    let d = pointToSegmentDistance(
                                        w: w, mu: mu, wA: pA.w, muA: pA.mu, wB: pB.w, muB: pB.mu,
                                        model: model, thetaMu: options.thetaMu
                                    )
                                    if d < connectTol {
                                        connected = true
                                        break outerBranches
                                    }
                                }
                            } else if let pt = exPts.first {
                                if abs(pt.mu - mu) < 0.08 && metricDist(w, mu, pt.w, pt.mu) < connectTol {
                                    connected = true
                                    break outerBranches
                                }
                            }
                        }
                    } else {
                        for pt in existingPointsForConnectCheck {
                            if abs(pt.mu - mu) < 0.08 && metricDist(w, mu, pt.w, pt.mu) < connectTol {
                                connected = true
                                break
                            }
                        }
                    }
                    if connected {
                        branch.reconnected = true
                        branch.stopReason = "connected_to_existing_branch"
                        if options.refineMaxwells {
                            branch.maxwells = refineMaxwellPoints(
                                model: model, branch: branch, thetaMu: options.thetaMu, pinDOFs: options.pinDOFs,
                                computeH1: options.computeH1, trackedEigsCount: options.trackedEigsCount
                            )
                        }
                        return branch
                    }
                }

                if nIt <= 3 && cosAng > 0.96 {
                    ds = min(dsMax, ds * 1.3)
                } else if nIt >= 6 || cosAng < 0.85 {
                    ds = max(dsMin, ds * 0.7)
                }
                if options.stopOnReconnect && model.hasTrivialBranch && leftTrivial && ampNew < ampPrev && ampNew < 0.8 {
                    ds = max(dsMin, min(ds, 0.45 * ampNew))
                }
                accepted = true
                break
            }

            if !accepted {
                if branch.stopReason.isEmpty {
                    branch.stopReason = "ds_min_reached"
                }
                break
            }
        }

        if branch.stopReason.isEmpty {
            branch.stopReason = "max_steps"
        }
        if options.refineMaxwells {
            branch.maxwells = refineMaxwellPoints(
                model: model, branch: branch, thetaMu: options.thetaMu, pinDOFs: options.pinDOFs,
                computeH1: options.computeH1, trackedEigsCount: options.trackedEigsCount
            )
        }
        return branch
    }
}
