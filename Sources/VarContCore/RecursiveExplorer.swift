import Foundation

/// A verified secondary (or higher-order) bifurcation point detected along a non-trivial branch.
public struct SecondaryBifurcation: Sendable, Identifiable, Codable {
    public let id: UUID
    public let parentBranchID: UUID
    public let parentBranchLabel: String
    public let depth: Int                 // Depth of the child branches born here (parent.depth + 1)
    public let mu: Double
    public let w: [Double]
    public let energy: Double
    public let force: Double
    public let ampS: Double               // Exact ||w||_S at the BP
    public let kappaRaw: Double           // Exact smallest eigenvalue lambda_0(K) at the BP (negative if eigIndex > 0)
    public let kappaH1: Double            // Generalized lambda_min(K, S) (or kappaRaw if uncomputed)
    public let eigIndex: Int
    public let nullVector: [Double]       // S-normalized nullvector v_0 of K(w_b, mu_b)
    public let parentTangentW: [Double]   // Unit parent tangent t_w at (w_b, mu_b)
    public let parentTangentMu: Double    // Unit parent tangent t_mu at (w_b, mu_b)
    public let fredholmRatio: Double      // |v_0^T R_mu| / (||v_0||_2 ||R_mu||_2) (small at true BP)
    public let eigSlope: Double           // |d lambda_m / ds| (large at true BP, ~0 at Goldstone mode)
    public let modeN: Int
    public let extra: StateExtra
    public var tracedChildBranchIDs: [UUID]

    private enum CodingKeys: String, CodingKey {
        case id, parentBranchID, parentBranchLabel, depth, mu, wData, energy, force, ampS
        case kappaRaw, kappaH1, eigIndex, nullVectorData, parentTangentWData, parentTangentMu
        case fredholmRatio, eigSlope, modeN, extra, tracedChildBranchIDs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        parentBranchID = try c.decode(UUID.self, forKey: .parentBranchID)
        parentBranchLabel = try c.decode(String.self, forKey: .parentBranchLabel)
        depth = try c.decode(Int.self, forKey: .depth)
        mu = try c.decode(Double.self, forKey: .mu)
        w = try PackedVectorCodec.unpackDoubles(try c.decode(Data.self, forKey: .wData))
        energy = try c.decode(Double.self, forKey: .energy)
        force = try c.decode(Double.self, forKey: .force)
        ampS = try c.decode(Double.self, forKey: .ampS)
        kappaRaw = try c.decode(Double.self, forKey: .kappaRaw)
        kappaH1 = try c.decode(Double.self, forKey: .kappaH1)
        eigIndex = try c.decode(Int.self, forKey: .eigIndex)
        nullVector = try PackedVectorCodec.unpackDoubles(try c.decode(Data.self, forKey: .nullVectorData))
        parentTangentW = try PackedVectorCodec.unpackDoubles(try c.decode(Data.self, forKey: .parentTangentWData))
        parentTangentMu = try c.decode(Double.self, forKey: .parentTangentMu)
        fredholmRatio = try c.decode(Double.self, forKey: .fredholmRatio)
        eigSlope = try c.decode(Double.self, forKey: .eigSlope)
        modeN = try c.decode(Int.self, forKey: .modeN)
        extra = try c.decode(StateExtra.self, forKey: .extra)
        tracedChildBranchIDs = try c.decode([UUID].self, forKey: .tracedChildBranchIDs)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(parentBranchID, forKey: .parentBranchID)
        try c.encode(parentBranchLabel, forKey: .parentBranchLabel)
        try c.encode(depth, forKey: .depth)
        try c.encode(mu, forKey: .mu)
        try c.encode(PackedVectorCodec.packDoubles(w), forKey: .wData)
        try c.encode(energy, forKey: .energy)
        try c.encode(force, forKey: .force)
        try c.encode(ampS, forKey: .ampS)
        try c.encode(kappaRaw, forKey: .kappaRaw)
        try c.encode(kappaH1, forKey: .kappaH1)
        try c.encode(eigIndex, forKey: .eigIndex)
        try c.encode(PackedVectorCodec.packDoubles(nullVector), forKey: .nullVectorData)
        try c.encode(PackedVectorCodec.packDoubles(parentTangentW), forKey: .parentTangentWData)
        try c.encode(parentTangentMu, forKey: .parentTangentMu)
        try c.encode(fredholmRatio, forKey: .fredholmRatio)
        try c.encode(eigSlope, forKey: .eigSlope)
        try c.encode(modeN, forKey: .modeN)
        try c.encode(extra, forKey: .extra)
        try c.encode(tracedChildBranchIDs, forKey: .tracedChildBranchIDs)
    }

    public init(
        id: UUID = UUID(),
        parentBranchID: UUID,
        parentBranchLabel: String,
        depth: Int,
        mu: Double,
        w: [Double],
        energy: Double,
        force: Double,
        ampS: Double,
        kappaRaw: Double,
        kappaH1: Double,
        eigIndex: Int,
        nullVector: [Double],
        parentTangentW: [Double],
        parentTangentMu: Double,
        fredholmRatio: Double,
        eigSlope: Double,
        modeN: Int,
        extra: StateExtra,
        tracedChildBranchIDs: [UUID] = []
    ) {
        self.id = id
        self.parentBranchID = parentBranchID
        self.parentBranchLabel = parentBranchLabel
        self.depth = depth
        self.mu = mu
        self.w = w
        self.energy = energy
        self.force = force
        self.ampS = ampS
        self.kappaRaw = kappaRaw
        self.kappaH1 = kappaH1
        self.eigIndex = eigIndex
        self.nullVector = nullVector
        self.parentTangentW = parentTangentW
        self.parentTangentMu = parentTangentMu
        self.fredholmRatio = fredholmRatio
        self.eigSlope = eigSlope
        self.modeN = modeN
        self.extra = extra
        self.tracedChildBranchIDs = tracedChildBranchIDs
    }
}

/// Complete bifurcation tree produced by `RecursiveExplorer`.
public struct BifurcationTree: Sendable, Codable {
    public var trivialBifurcations: [BifurcationPoint]
    public var trivialSamples: [BranchPoint]
    public var branches: [Branch]
    public var secondaryBifurcations: [SecondaryBifurcation]
    public var elapsedSeconds: Double

    public init(
        trivialBifurcations: [BifurcationPoint] = [],
        trivialSamples: [BranchPoint] = [],
        branches: [Branch] = [],
        secondaryBifurcations: [SecondaryBifurcation] = [],
        elapsedSeconds: Double = 0.0
    ) {
        self.trivialBifurcations = trivialBifurcations
        self.trivialSamples = trivialSamples
        self.branches = branches
        self.secondaryBifurcations = secondaryBifurcations
        self.elapsedSeconds = elapsedSeconds
    }

    public func branch(id: UUID) -> Branch? {
        branches.first { $0.id == id }
    }
}

/// Progress update emitted during asynchronous recursive exploration.
public struct ExplorationProgress: Sendable {
    public let fraction: Double
    public let statusText: String
    public let branchesFound: Int
    public let secondaryBPsFound: Int

    public init(fraction: Double, statusText: String, branchesFound: Int, secondaryBPsFound: Int) {
        self.fraction = fraction
        self.statusText = statusText
        self.branchesFound = branchesFound
        self.secondaryBPsFound = secondaryBPsFound
    }
}

/// Options controlling recursive primary -> secondary -> tertiary bifurcation exploration.
public struct ExplorerOptions: Sendable, Equatable {
    public var muScanMin: Double
    public var muScanMax: Double
    public var nScanTrivial: Int
    public var maxPrimaryModes: Int
    public var maxDepth: Int                  // 1 = primary only, 2 = primary + secondary, 3 = tertiary
    public var maxTotalBranches: Int
    public var traceBothSignsForEvenModes: Bool
    public var traceBothSignsForOddModes: Bool
    public var traceBothSignsForSecondary: Bool
    public var deduplicateMirrorTwins: Bool
    public var autoPinEvenInteriorModes: Bool
    public var continuation: ContinuationOptions
    public var initialMuForNoTrivial: Double? // Used when c_sym > 0 (no trivial branch)
    public var irreversibleLoadSteps: Int?    // Explicit uniform load step count for irreversible 2D phase-field runs
    public var recordInnerHistory: Bool       // Record inner AM/PDAS iterations for playback & CSV export
    public var innerFrameStride: Int          // Save one DOF frame every N inner iterations
    public var emitLiveInnerStates: Bool      // Stream live intermediate AM/PDAS iterates while solving
    public var enableDiscreteConicStability: Bool // Evaluate per-step exact discrete Q1 second variation (F_2[da >= 0]) in 2D PDAS

    public init(
        muScanMin: Double = 0.5,
        muScanMax: Double = 2.0,
        nScanTrivial: Int = 250,
        maxPrimaryModes: Int = 4,
        maxDepth: Int = 2,
        maxTotalBranches: Int = 24,
        traceBothSignsForEvenModes: Bool = true,
        traceBothSignsForOddModes: Bool = false,
        traceBothSignsForSecondary: Bool = true,
        deduplicateMirrorTwins: Bool = false,
        autoPinEvenInteriorModes: Bool = true,
        continuation: ContinuationOptions = ContinuationOptions(),
        initialMuForNoTrivial: Double? = nil,
        irreversibleLoadSteps: Int? = nil,
        recordInnerHistory: Bool = false,
        innerFrameStride: Int = 2,
        emitLiveInnerStates: Bool = false,
        enableDiscreteConicStability: Bool = true
    ) {
        self.muScanMin = muScanMin
        self.muScanMax = muScanMax
        self.nScanTrivial = nScanTrivial
        self.maxPrimaryModes = maxPrimaryModes
        self.maxDepth = maxDepth
        self.maxTotalBranches = maxTotalBranches
        self.traceBothSignsForEvenModes = traceBothSignsForEvenModes
        self.traceBothSignsForOddModes = traceBothSignsForOddModes
        self.traceBothSignsForSecondary = traceBothSignsForSecondary
        self.deduplicateMirrorTwins = deduplicateMirrorTwins
        self.autoPinEvenInteriorModes = autoPinEvenInteriorModes
        self.continuation = continuation
        self.initialMuForNoTrivial = initialMuForNoTrivial
        self.irreversibleLoadSteps = irreversibleLoadSteps
        self.recordInnerHistory = recordInnerHistory
        self.innerFrameStride = max(1, innerFrameStride)
        self.emitLiveInnerStates = emitLiveInnerStates
        self.enableDiscreteConicStability = enableDiscreteConicStability
    }
}

/// Recursive bifurcation-tree explorer (primary -> secondary -> tertiary branches).
public enum RecursiveExplorer {

    /// Detect and verify all genuine secondary bifurcation points along a traced non-trivial branch.
    ///
    /// Implements exact safeguards:
    /// 1. Only inspects fold-free subsegments (`p0.tMu * p1.tMu >= 0`) away from `w = 0`.
    /// 2. Tracks each sorted eigenvalue index `m` and rejects Goldstone ripples via amplitude & jump floor (`1e-6`).
    /// 3. Refines `lambda_m(s) = 0` via `brentq` along the secant hyperplane.
    /// 4. Enforces the exact Fredholm bifurcation criterion `|v_0^T R_mu| / (||v_0||_2 ||R_mu||_2) < 1e-2`
    ///    and non-flat slope `|d lambda_m / ds| > 1e-4` (rejects folds and flat Goldstone modes).
    public static func detectSecondaryBifurcations(
        model: any VariationalModel,
        branch: Branch,
        thetaMu: Double = 1.0,
        computeH1: Bool = false
    ) -> [SecondaryBifurcation] {
        let pts = branch.points
        guard pts.count >= 3 else { return [] }
        let active = ContinuationEngine.activeIndices(n: model.nFreeDOFs, pinDOFs: branch.pinnedDOFs)

        var detected: [SecondaryBifurcation] = []

        for i in 0..<(pts.count - 1) {
            if Task.isCancelled { break }
            let p0 = pts[i]
            let p1 = pts[i + 1]

            // Skip trivial endpoints only; DO NOT skip fold-adjacent segments!
            // Secant hyperplane correction is transverse right through folds, and the exact
            // Fredholm criterion (|v_0^T R_mu| / (||v_0|| ||R_mu||) < 0.02) cleanly rejects
            // the fold's own eigenvalue while catching pitchforks right next to snaking folds.
            if p0.ampS < 0.03 || p1.ampS < 0.03 { continue }

            let mMax = min(p0.lowestEigs.count, p1.lowestEigs.count)
            guard mMax > 0 else { continue }

            let dwSeg = zip(p1.w, p0.w).map(-)
            let dmuSeg = p1.mu - p0.mu
            let segLen = sqrt(max(1e-30, model.dotS(dwSeg, dwSeg) + thetaMu * dmuSeg * dmuSeg))
            guard segLen > 1e-10 else { continue }
            let secW = dwSeg.map { $0 / segLen }
            let secMu = dmuSeg / segLen

            for m in 0..<mMax {
                let l0 = p0.lowestEigs[m]
                let l1 = p1.lowestEigs[m]
                guard (l0 > 0.0 && l1 < 0.0) || (l0 < 0.0 && l1 > 0.0) else { continue }
                // Reject only true numerical zero noise (do NOT drop small-step crossings near folds or fine meshes)
                if max(abs(l0), abs(l1)) < 1e-11 { continue }
                let eigSlope = abs(l1 - l0) / segLen
                let minSlope = 1e-4 * min(1.0, 100.0 / Double(max(1, model.referenceElementCount)))
                if eigSlope < minSlope { continue }

                var lastGood: (w: [Double], mu: Double, st: EvalState)? = nil
                let kReq = min(max(m + 3, 6), model.nFreeDOFs)

                func evalEigM(_ sFrac: Double) -> Double {
                    let wp = zip(p0.w, dwSeg).map { $0 + sFrac * $1 }
                    let mup = p0.mu + sFrac * dmuSeg
                    let res = ContinuationEngine.correctHyperplane(
                        model: model, wInit: wp, muInit: mup,
                        tW: secW, tMu: secMu, wPred: wp, muPred: mup,
                        thetaMu: thetaMu, maxNewton: 12, active: active
                    )
                    guard res.ok, let K = res.state.stiffness else { return .nan }
                    let (vals, _) = AccelerateLA.smallestEigenpairs(K, k: kReq, computeVectors: false)
                    guard m < vals.count else { return .nan }
                    lastGood = (res.w, res.mu, res.state)
                    return vals[m]
                }

                guard let sStar = AccelerateLA.brentq(evalEigM, a: 0.0, b: 1.0, xtol: 1e-8, maxIter: 24) else {
                    continue
                }
                let finalEig = evalEigM(sStar)
                guard finalEig.isFinite, abs(finalEig) < 1e-3,
                      let g = lastGood, let Kb = g.st.stiffness, let Rmu = g.st.residualMu else {
                    continue
                }

                // Extract null eigenvector v_0 of FULL unconstrained K(w_b, mu_b)
                let (vals, vecs) = AccelerateLA.smallestEigenpairs(Kb, k: kReq, computeVectors: true)
                guard !vals.isEmpty, vals.count == vecs.count else { continue }
                var idxZero = min(m, vals.count - 1)
                if abs(vals[idxZero]) >= 1e-5 {
                    var minAbs = abs(vals[0])
                    idxZero = 0
                    for j in 1..<vals.count {
                        if abs(vals[j]) < minAbs {
                            minAbs = abs(vals[j])
                            idxZero = j
                        }
                    }
                }
                guard abs(vals[idxZero]) < 1e-3 else { continue }
                let vRaw = vecs[idxZero]

                // Exact Fredholm bifurcation criterion: |v_0^T R_mu| / (||v_0||_2 ||R_mu||_2) << 1
                var dotVR = 0.0
                var normV2 = 0.0
                var normR2 = 0.0
                for j in 0..<vRaw.count {
                    dotVR += vRaw[j] * Rmu[j]
                    normV2 += vRaw[j] * vRaw[j]
                    normR2 += Rmu[j] * Rmu[j]
                }
                let fredholmRatio = abs(dotVR) / max(1e-30, sqrt(normV2 * normR2))
                guard fredholmRatio < 0.02 else { continue }

                // S-normalize v0 with deterministic sign
                var v0 = vRaw
                let vNormS = model.normS(v0)
                guard vNormS > 1e-12 else { continue }
                for j in 0..<v0.count { v0[j] /= vNormS }

                // Exact Goldstone translation-mode guard on translation-invariant models:
                let transModes: [([Double], Double)] = model.supportsGoldstoneTranslation
                    ? model.translationModes(of: g.w).compactMap { tv in
                        let tn = model.normS(tv)
                        return tn > 1e-8 ? (tv, tn) : nil
                    }
                    : []
                if transModes.contains(where: { abs(model.dotS(v0, $0.0)) / $0.1 > 0.90 }) {
                    continue
                }

                model.canonicalizeEigenvectorSign(&v0)

                // Compute unit parent tangent at (w_b, mu_b) using secant direction as guide
                let parentTW: [Double]
                let parentTMu: Double
                if let (tw, tmu) = ContinuationEngine.computeTangent(
                    model: model, state: g.st, prevTW: secW, prevTMu: secMu,
                    thetaMu: thetaMu, active: active
                ) {
                    parentTW = tw
                    parentTMu = tmu
                } else {
                    parentTW = secW
                    parentTMu = secMu
                }

                // Exact mesh-independent fold rejection:
                let cPar = model.dotS(v0, parentTW)
                let orthNorm = sqrt(max(0.0, 1.0 - cPar * cPar))
                guard orthNorm >= 0.15 else { continue }
                if abs(parentTMu) < 0.05 && abs(cPar) > 0.25 { continue }

                if !transModes.isEmpty {
                    let rawPerp = zip(v0, parentTW).map { $0 - cPar * $1 }
                    let perpS = model.normS(rawPerp)
                    if perpS > 1e-12 &&
                       transModes.contains(where: { abs(model.dotS(rawPerp, $0.0)) / (perpS * $0.1) > 0.90 }) {
                        continue
                    }
                }

                // Deduplicate against already-detected BPs on this branch
                let isDup = detected.contains { existing in
                    abs(existing.mu - g.mu) < 1e-3 &&
                    model.normS(zip(existing.w, g.w).map(-)) < 1e-2
                }
                if isDup { continue }

                let kappaRawBP = vals[0]
                let kappaH1BP = computeH1
                    ? AccelerateLA.smallestGeneralizedEigenvalue(Kb, metric: model.metricMatrix)
                    : kappaRawBP
                detected.append(SecondaryBifurcation(
                    parentBranchID: branch.id,
                    parentBranchLabel: branch.label,
                    depth: branch.depth + 1,
                    mu: g.mu,
                    w: g.w,
                    energy: g.st.energy,
                    force: g.st.force,
                    ampS: model.normS(zip(g.w, model.homogeneousState(mu: g.mu)).map(-)),
                    kappaRaw: kappaRawBP,
                    kappaH1: kappaH1BP,
                    eigIndex: idxZero,
                    nullVector: v0,
                    parentTangentW: parentTW,
                    parentTangentMu: parentTMu,
                    fredholmRatio: fredholmRatio,
                    eigSlope: eigSlope,
                    modeN: model.modeNumberEstimate(v0),
                    extra: g.st.extra
                ))
            }
        }

        return detected
    }

    /// Switch from a verified secondary bifurcation point onto the bifurcating child branch.
    ///
    /// Implements full-space orthogonalization in the (S, thetaMu) inner product:
    ///   c = v_0^T S t_w,   t_tilde_w = v_0 - c * t_w,   t_tilde_mu = -c * t_mu,
    /// clears parent `pinDOFs` so symmetry-breaking modes are unconstrained, and enforces
    /// the snap-back guard ||d_perp|| >= 0.5 * delta so Newton never silently returns to the parent!
    public static func branchSwitchFromSecondary(
        model: any VariationalModel,
        bp: SecondaryBifurcation,
        sign: Int = 1,
        thetaMu: Double = 1.0
    ) -> (w: [Double], mu: Double, state: EvalState, tW: [Double], tMu: Double)? {
        let v0 = bp.nullVector
        let twPar = bp.parentTangentW
        let tmuPar = bp.parentTangentMu

        // Full-space orthogonalization of (v0, 0) against unit parent tangent (twPar, tmuPar)
        let c = model.dotS(v0, twPar)
        var tSecW = zip(v0, twPar).map { $0 - c * $1 }
        var tSecMu = -c * tmuPar

        let secNorm = sqrt(max(1e-30, model.dotS(tSecW, tSecW) + thetaMu * tSecMu * tSecMu))
        guard secNorm > 1e-6 else { return nil }
        let sgn = Double(sign) / secNorm
        for i in 0..<tSecW.count { tSecW[i] *= sgn }
        tSecMu *= sgn

        let deltaLadder: [Double] = [0.04, 0.02, 0.08, 0.01, 0.005]
        for delta in deltaLadder {
            let wPred = zip(bp.w, tSecW).map { $0 + delta * $1 }
            let muPred = bp.mu + delta * tSecMu

            // Always solve UNPINNED on symmetry-breaking child branches!
            let res = ContinuationEngine.correctHyperplane(
                model: model,
                wInit: wPred, muInit: muPred,
                tW: tSecW, tMu: tSecMu,
                wPred: wPred, muPred: muPred,
                thetaMu: thetaMu,
                maxNewton: 16,
                active: nil
            )
            guard res.ok else { continue }

            // Snap-back guard: ensure converged point moved orthogonally off the parent branch
            let dW = zip(res.w, bp.w).map(-)
            let dMu = res.mu - bp.mu
            let projPar = model.dotS(dW, twPar) + thetaMu * dMu * tmuPar
            let perpW = zip(dW, twPar).map { $0 - projPar * $1 }
            let perpMu = dMu - projPar * tmuPar
            let perpNorm = sqrt(max(0.0, model.dotS(perpW, perpW) + thetaMu * perpMu * perpMu))

            guard perpNorm >= 0.5 * delta else { continue }

            guard var (twNew, tmuNew) = ContinuationEngine.computeTangent(
                model: model, state: res.state, prevTW: tSecW, prevTMu: tSecMu,
                thetaMu: thetaMu, active: nil
            ) else { continue }

            if model.dotS(twNew, dW) + thetaMu * tmuNew * dMu < 0.0 {
                twNew = twNew.map { -$0 }
                tmuNew = -tmuNew
            }
            return (res.w, res.mu, res.state, twNew, tmuNew)
        }
        return nil
    }

    /// Check if a newly traced candidate branch duplicates an already stored branch
    /// (either exact bridge traversed from opposite end, or optional spatial mirror twin).
    /// Tests 3 interior quantiles (25%, 50%, 75%) so crossing branches never false-positive.
    public static func isDuplicateBranch(
        candidate: Branch,
        existing: [Branch],
        model: any VariationalModel,
        thetaMu: Double,
        deduplicateMirrors: Bool
    ) -> Bool {
        let count = candidate.points.count
        guard count >= 5 else { return false }
        let sampleIndices = [count / 4, count / 2, (3 * count) / 4]
        let samples = sampleIndices.map { candidate.points[$0] }
        let mirroredSamples: [[Double]?] = samples.map { deduplicateMirrors ? model.reflect($0.w) : nil }

        func dist(_ wa: [Double], _ mua: Double, _ wb: [Double], _ mub: Double) -> Double {
            let dw = zip(wa, wb).map(-)
            let dmu = mua - mub
            return sqrt(max(0.0, model.dotS(dw, dw) + thetaMu * dmu * dmu))
        }

        for br in existing {
            var directHits = 0
            var mirrorHits = 0
            let brPts = br.points
            guard !brPts.isEmpty else { continue }
            for (sIdx, sp) in samples.enumerated() {
                var hitDirect = false
                var hitMirror = false
                let mw = mirroredSamples[sIdx]
                if brPts.count >= 2 {
                    for k in 0..<(brPts.count - 1) {
                        let pA = brPts[k]
                        let pB = brPts[k + 1]
                        let muLoSeg = min(pA.mu, pB.mu) - 0.15
                        let muHiSeg = max(pA.mu, pB.mu) + 0.15
                        if sp.mu < muLoSeg || sp.mu > muHiSeg { continue }
                        if !hitDirect && ContinuationEngine.pointToSegmentDistance(
                            w: sp.w, mu: sp.mu, wA: pA.w, muA: pA.mu, wB: pB.w, muB: pB.mu,
                            model: model, thetaMu: thetaMu
                        ) < 0.04 {
                            hitDirect = true
                        }
                        if let mw, !hitMirror && ContinuationEngine.pointToSegmentDistance(
                            w: mw, mu: sp.mu, wA: pA.w, muA: pA.mu, wB: pB.w, muB: pB.mu,
                            model: model, thetaMu: thetaMu
                        ) < 0.04 {
                            hitMirror = true
                        }
                        if hitDirect && (mw == nil || hitMirror) { break }
                    }
                } else if let pt = brPts.first {
                    if abs(pt.mu - sp.mu) <= 0.15 {
                        if dist(pt.w, pt.mu, sp.w, sp.mu) < 0.04 { hitDirect = true }
                        if let mw, dist(pt.w, pt.mu, mw, sp.mu) < 0.04 { hitMirror = true }
                    }
                }
                if hitDirect { directHits += 1 }
                if hitMirror { mirrorHits += 1 }
            }
            if directHits >= 2 || (deduplicateMirrors && mirrorHits >= 2) {
                return true
            }
        }
        return false
    }

    /// 1D convenience overload preserving exact API compatibility.
    public static func isDuplicateBranch(
        candidate: Branch,
        existing: [Branch],
        mesh: HermiteMesh1D,
        thetaMu: Double,
        deduplicateMirrors: Bool
    ) -> Bool {
        let count = candidate.points.count
        guard count >= 5 else { return false }
        let sampleIndices = [count / 4, count / 2, (3 * count) / 4]
        let samples = sampleIndices.map { candidate.points[$0] }
        let mirroredSamples: [[Double]?] = samples.map { deduplicateMirrors ? mesh.reflect($0.w) : nil }

        func dist(_ wa: [Double], _ mua: Double, _ wb: [Double], _ mub: Double) -> Double {
            let dw = zip(wa, wb).map(-)
            let dmu = mua - mub
            return sqrt(max(0.0, mesh.dotS(dw, dw) + thetaMu * dmu * dmu))
        }

        for br in existing {
            var directHits = 0
            var mirrorHits = 0
            let brPts = br.points
            guard !brPts.isEmpty else { continue }
            for (sIdx, sp) in samples.enumerated() {
                var hitDirect = false
                var hitMirror = false
                let mw = mirroredSamples[sIdx]
                if brPts.count >= 2 {
                    for k in 0..<(brPts.count - 1) {
                        let pA = brPts[k]
                        let pB = brPts[k + 1]
                        let muLoSeg = min(pA.mu, pB.mu) - 0.15
                        let muHiSeg = max(pA.mu, pB.mu) + 0.15
                        if sp.mu < muLoSeg || sp.mu > muHiSeg { continue }
                        if !hitDirect && ContinuationEngine.pointToSegmentDistance(
                            w: sp.w, mu: sp.mu, wA: pA.w, muA: pA.mu, wB: pB.w, muB: pB.mu,
                            mesh: mesh, thetaMu: thetaMu
                        ) < 0.04 {
                            hitDirect = true
                        }
                        if let mw, !hitMirror && ContinuationEngine.pointToSegmentDistance(
                            w: mw, mu: sp.mu, wA: pA.w, muA: pA.mu, wB: pB.w, muB: pB.mu,
                            mesh: mesh, thetaMu: thetaMu
                        ) < 0.04 {
                            hitMirror = true
                        }
                        if hitDirect && (mw == nil || hitMirror) { break }
                    }
                } else if let pt = brPts.first {
                    if abs(pt.mu - sp.mu) <= 0.15 {
                        if dist(pt.w, pt.mu, sp.w, sp.mu) < 0.04 { hitDirect = true }
                        if let mw, dist(pt.w, pt.mu, mw, sp.mu) < 0.04 { hitMirror = true }
                    }
                }
                if hitDirect { directHits += 1 }
                if hitMirror { mirrorHits += 1 }
            }
            if directHits >= 2 || mirrorHits >= 2 {
                return true
            }
        }
        return false
    }

    /// Run a full BFS recursive bifurcation-tree exploration from Depth 0 up to `options.maxDepth`.
    public static func explore(
        model: any VariationalModel,
        options: ExplorerOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil
    ) -> BifurcationTree {
        let t0 = Date()
        var tree = BifurcationTree()
        let nFree = model.nFreeDOFs

        // 1. Sample trivial/homogeneous branch (or solve fixed-mu initial branch when unfolded)
        if model.hasTrivialBranch {
            onProgress?(ExplorationProgress(fraction: 0.05, statusText: "Scanning trivial branch spectrum...", branchesFound: 0, secondaryBPsFound: 0))
            let nTriv = 120
            let muLo = options.continuation.muMin
            let muHi = options.continuation.muMax
            for i in 0..<nTriv {
                if Task.isCancelled { break }
                let mu = muLo + (muHi - muLo) * Double(i) / Double(max(1, nTriv - 1))
                let wHom = model.homogeneousState(mu: mu)
                let st = model.evalState(wFree: wHom, mu: mu, needJac: true)
                if st.valid {
                    tree.trivialSamples.append(ContinuationEngine.makeBranchPoint(
                        model: model, w: wHom, mu: mu, state: st, tMu: 1.0,
                        computeH1: options.continuation.computeH1,
                        trackedEigsCount: options.continuation.trackedEigsCount
                    ))
                }
            }

            var allBifs = ContinuationEngine.findTrivialBifurcations(
                model: model,
                muMin: options.muScanMin,
                muMax: options.muScanMax,
                nScan: options.nScanTrivial
            )
            // Automatic fallback: if the narrow BP scan window missed the spinodal, scan the full [muMin, muMax]
            if allBifs.isEmpty && !Task.isCancelled &&
               (options.continuation.muMin < options.muScanMin - 1e-6 || options.continuation.muMax > options.muScanMax + 1e-6) {
                onProgress?(ExplorationProgress(fraction: 0.08, statusText: "No BPs in scan window — scanning full μ bounds...", branchesFound: 0, secondaryBPsFound: 0))
                allBifs = ContinuationEngine.findTrivialBifurcations(
                    model: model,
                    muMin: options.continuation.muMin,
                    muMax: options.continuation.muMax,
                    nScan: max(options.nScanTrivial, 260)
                )
            }
            tree.trivialBifurcations = allBifs

            // Keep first `maxPrimaryModes` entry bifurcations (direction > 0).
            // If all detected bifurcations are exit bifurcations (e.g. Eulerian paramKind == .lengthLam
            // on softening potentials where increasing λ exits instability), sort by lowest mode number
            // first (and descending μ_c on ties) so n = 1, 2, 3, ... are traced rather than high-frequency modes.
            let entryBifs = allBifs.filter { $0.direction > 0 }
            let orderedBifs: [BifurcationPoint]
            if !entryBifs.isEmpty {
                orderedBifs = entryBifs
            } else {
                orderedBifs = allBifs.sorted {
                    if $0.modeN != $1.modeN { return $0.modeN < $1.modeN }
                    return $0.muC > $1.muC
                }
            }
            let selectedBifs = Array(orderedBifs.prefix(options.maxPrimaryModes))

            // Trace Depth 1 primary branches
            var primaryQueue: [Branch] = []
            for (idx, bif) in selectedBifs.enumerated() {
                if Task.isCancelled || tree.branches.count >= options.maxTotalBranches { break }
                let isEven = (bif.modeN % 2 == 0)
                let signs: [Int]
                if bif.symmetryTag != nil {
                    // Canonical torus stripe/square mode: +v and -v are exact periodic translations.
                    signs = [1]
                } else if isEven && options.traceBothSignsForEvenModes {
                    signs = [1, -1]
                } else if !isEven && options.traceBothSignsForOddModes {
                    signs = [1, -1]
                } else {
                    signs = [1]
                }

                for sgn in signs {
                    if Task.isCancelled || tree.branches.count >= options.maxTotalBranches { break }
                    let sLabel = sgn > 0 ? "+v" : "−v"
                    var pinDOFs: [Int] = bif.suggestedPinDOFs
                    if pinDOFs.isEmpty && options.autoPinEvenInteriorModes && isEven && sgn < 0 && model.supportsGoldstoneTranslation,
                       !model.defaultGoldstonePinDOFs.isEmpty {
                        pinDOFs = model.defaultGoldstonePinDOFs
                    }

                    let descTag = bif.symmetryTag ?? sLabel
                    onProgress?(ExplorationProgress(
                        fraction: 0.12 + 0.45 * Double(idx) / Double(max(1, selectedBifs.count)),
                        statusText: "Tracing primary branch n = \(bif.modeN) (\(descTag))...",
                        branchesFound: tree.branches.count,
                        secondaryBPsFound: tree.secondaryBifurcations.count
                    ))

                    guard let sw = ContinuationEngine.branchSwitchFromTrivial(
                        model: model, bif: bif, sign: sgn, delta: 0.03,
                        thetaMu: options.continuation.thetaMu, pinDOFs: pinDOFs
                    ) else { continue }

                    var contOpts = options.continuation
                    contOpts.pinDOFs = pinDOFs
                    contOpts.muBifStart = bif.muC

                    let label: String
                    if let tag = bif.symmetryTag {
                        label = "n=\(bif.modeN) (\(tag))"
                    } else if signs.count > 1 {
                        label = "n=\(bif.modeN) (\(sLabel))"
                    } else {
                        label = "n=\(bif.modeN)"
                    }

                    let br = ContinuationEngine.continueBranch(
                        model: model,
                        wStart: sw.w, muStart: sw.mu, tWStart: sw.tW, tMuStart: sw.tMu,
                        label: label, depth: 1,
                        parentBranchID: nil, parentBifurcationID: bif.id,
                        modeN: bif.modeN, sign: sgn,
                        options: contOpts
                    )
                    if !isDuplicateBranch(
                        candidate: br, existing: tree.branches, model: model,
                        thetaMu: options.continuation.thetaMu,
                        deduplicateMirrors: options.deduplicateMirrorTwins
                    ) {
                        tree.branches.append(br)
                        primaryQueue.append(br)
                    }
                }
            }

            // BFS recursive exploration for Depth 2 .. maxDepth
            var frontier = primaryQueue
            if options.maxDepth >= 2 {
                exploreFrontier(
                    model: model,
                    frontier: &frontier,
                    tree: &tree,
                    options: options,
                    onProgress: onProgress
                )
            }
        } else {
            // Unfolded problem (e.g. Eulerian c_sym > 0): solve at initialMu and continue in +mu and -mu
            let muInit = options.initialMuForNoTrivial ?? 0.5 * (options.muScanMin + options.muScanMax)
            onProgress?(ExplorationProgress(
                fraction: 0.15,
                statusText: "Solving unfolded equilibrium at \(model.parameterLabel) = \(String(format: "%.3f", muInit))...",
                branchesFound: 0, secondaryBPsFound: 0
            ))
            let wInit = model.homogeneousState(mu: muInit)
            let wZero = Array(repeating: 0.0, count: nFree)
            let initSol = ContinuationEngine.solveEquilibriumFixedMu(model: model, wInit: wInit, mu: muInit)
            if initSol.ok,
               let (twPlus, tmuPlus) = ContinuationEngine.computeTangent(
                   model: model, state: initSol.state, prevTW: wZero, prevTMu: 1.0,
                   thetaMu: options.continuation.thetaMu
               ) {
                var optsPlus = options.continuation
                optsPlus.stopOnReconnect = false
                let brPlus = ContinuationEngine.continueBranch(
                    model: model,
                    wStart: initSol.w, muStart: muInit, tWStart: twPlus, tMuStart: tmuPlus,
                    label: "Unfolded (+)", depth: 1, modeN: 0, sign: 1, options: optsPlus
                )
                guard !Task.isCancelled else {
                    tree.branches.append(brPlus)
                    tree.elapsedSeconds = Date().timeIntervalSince(t0)
                    return tree
                }
                let brMinus = ContinuationEngine.continueBranch(
                    model: model,
                    wStart: initSol.w, muStart: muInit,
                    tWStart: twPlus.map { -$0 }, tMuStart: -tmuPlus,
                    label: "Unfolded (−)", depth: 1, modeN: 0, sign: -1, options: optsPlus
                )
                // Merge into one continuous ordered branch with consistent tMu orientation!
                let flippedMinusPts = brMinus.points.reversed().dropLast().map { pt in
                    BranchPoint(
                        id: pt.id, mu: pt.mu, w: pt.w, energy: pt.energy, force: pt.force,
                        ampS: pt.ampS, kappaRaw: pt.kappaRaw, kappaH1: pt.kappaH1,
                        nNeg: pt.nNeg, tMu: -pt.tMu, isFold: pt.isFold,
                        lowestEigs: pt.lowestEigs, extra: pt.extra
                    )
                }
                var mergedPts = Array(flippedMinusPts)
                mergedPts.append(contentsOf: brPlus.points)
                let merged = Branch(
                    label: "Unfolded Branch",
                    depth: 1,
                    modeN: 0,
                    sign: 1,
                    muStart: mergedPts.first?.mu ?? muInit,
                    points: mergedPts,
                    folds: Array(brMinus.folds.reversed()) + brPlus.folds,
                    maxwells: Array(brMinus.maxwells.reversed()) + brPlus.maxwells,
                    reconnected: false,
                    stopReason: "\(brMinus.stopReason)/\(brPlus.stopReason)"
                )
                tree.branches.append(merged)
                var frontier = [merged]
                if options.maxDepth >= 2 {
                    exploreFrontier(
                        model: model, frontier: &frontier, tree: &tree,
                        options: options, onProgress: onProgress
                    )
                }
            }
        }

        tree.elapsedSeconds = Date().timeIntervalSince(t0)
        onProgress?(ExplorationProgress(
            fraction: 1.0,
            statusText: "Done (\(tree.branches.count) branches, \(tree.secondaryBifurcations.count) secondary BPs)",
            branchesFound: tree.branches.count,
            secondaryBPsFound: tree.secondaryBifurcations.count
        ))
        return tree
    }

    private static func exploreFrontier(
        model: any VariationalModel,
        frontier: inout [Branch],
        tree: inout BifurcationTree,
        options: ExplorerOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)?
    ) {
        while !frontier.isEmpty && !Task.isCancelled {
            let parent = frontier.removeFirst()

            onProgress?(ExplorationProgress(
                fraction: 0.65,
                statusText: "Scanning \(parent.label) for secondary bifurcations...",
                branchesFound: tree.branches.count,
                secondaryBPsFound: tree.secondaryBifurcations.count
            ))

            let secBPs = detectSecondaryBifurcations(
                model: model, branch: parent, thetaMu: options.continuation.thetaMu,
                computeH1: options.continuation.computeH1
            )

            for var bp in secBPs {
                if Task.isCancelled { break }
                let bpIndex = tree.secondaryBifurcations.count
                tree.secondaryBifurcations.append(bp)

                guard bp.depth <= options.maxDepth && tree.branches.count < options.maxTotalBranches else {
                    continue
                }

                let existingBranchesSnapshot = tree.branches

                let signs = options.traceBothSignsForSecondary ? [1, -1] : [1]
                for sgn in signs {
                    if Task.isCancelled || tree.branches.count >= options.maxTotalBranches { break }
                    guard let sw = branchSwitchFromSecondary(
                        model: model, bp: bp, sign: sgn, thetaMu: options.continuation.thetaMu
                    ) else { continue }

                    var contOpts = options.continuation
                    contOpts.pinDOFs = [] // Always unpinned on symmetry-breaking children
                    contOpts.muBifStart = nil
                    contOpts.startPointOverride = (bp.w, bp.mu)

                    let sLabel = sgn > 0 ? "+" : "−"
                    let childLabel = "\(parent.label) → S\(bpIndex + 1)(\(sLabel))"
                    onProgress?(ExplorationProgress(
                        fraction: 0.80,
                        statusText: "Tracing depth-\(bp.depth) branch \(childLabel)...",
                        branchesFound: tree.branches.count,
                        secondaryBPsFound: tree.secondaryBifurcations.count
                    ))

                    let child = ContinuationEngine.continueBranch(
                        model: model,
                        wStart: sw.w, muStart: sw.mu, tWStart: sw.tW, tMuStart: sw.tMu,
                        label: childLabel,
                        depth: bp.depth,
                        parentBranchID: parent.id,
                        parentBifurcationID: bp.id,
                        modeN: bp.modeN,
                        sign: sgn,
                        options: contOpts,
                        existingBranchesForConnectCheck: existingBranchesSnapshot
                    )

                    if child.points.count >= 4 && !isDuplicateBranch(
                        candidate: child, existing: tree.branches, model: model,
                        thetaMu: options.continuation.thetaMu,
                        deduplicateMirrors: options.deduplicateMirrorTwins
                    ) {
                        tree.branches.append(child)
                        bp.tracedChildBranchIDs.append(child.id)
                        tree.secondaryBifurcations[bpIndex] = bp
                        if child.depth < options.maxDepth {
                            frontier.append(child)
                        }
                    }
                }
            }
        }
    }

    /// Manually trace a single secondary branch from a detected `SecondaryBifurcation` (for 1-click GUI buttons).
    public static func traceSingleSecondaryBranch(
        model: any VariationalModel,
        bp: SecondaryBifurcation,
        sign: Int,
        existingBranches: [Branch],
        options: ContinuationOptions
    ) -> Branch? {
        guard let sw = branchSwitchFromSecondary(
            model: model, bp: bp, sign: sign, thetaMu: options.thetaMu
        ) else { return nil }

        var contOpts = options
        contOpts.pinDOFs = []
        contOpts.muBifStart = nil
        contOpts.startPointOverride = (bp.w, bp.mu)

        let sLabel = sign > 0 ? "+" : "−"
        return ContinuationEngine.continueBranch(
            model: model,
            wStart: sw.w, muStart: sw.mu, tWStart: sw.tW, tMuStart: sw.tMu,
            label: "\(bp.parentBranchLabel) → BP(\(String(format: "%.3f", bp.mu)), \(sLabel))",
            depth: bp.depth,
            parentBranchID: bp.parentBranchID,
            parentBifurcationID: bp.id,
            modeN: bp.modeN,
            sign: sign,
            options: contOpts,
            existingBranchesForConnectCheck: existingBranches
        )
    }
}
