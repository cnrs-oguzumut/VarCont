import Foundation
import Accelerate
import CAlglib

/// L-BFGS optimization backend for Quasi-Static Phase-Field Fracture.
public enum PhaseFieldLBFGSBackend: String, CaseIterable, Identifiable, Sendable, Codable {
    case nativeSwift = "Native L-BFGS"
    case wolfeMTM = "Wolfe L-BFGS (MTM)"

    public var id: String { rawValue }

    /// True when the local compiled Wolfe L-BFGS backend is available in this build.
    public static var isWolfeBackendAvailable: Bool {
        vc_wolfe_is_available() != 0
    }
}

/// Top-level solver strategy for 2D Vectorial Phase-Field Fracture.
public enum PhaseFieldSolverMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case continuation = "Continuation"
    case quasiStaticLBFGS = "Quasi-Static L-BFGS"
    case newtonTR = "Newton-TR (TRON)"

    public var id: String { rawValue }
}

/// Hessian preconditioning policy for MTM-style variable-scaled L-BFGS.
///
/// Mathematically, rescaling variables via `z_tilde = L^T z` where `P = L L^T` is the reference
/// block-SPD Hessian `P = diag(K_uu, H_aa)` is algebraically identical to Preconditioned L-BFGS
/// with initial inverse Hessian `H_0 = gamma * P^(-1)` in the two-loop recursion.
public enum PhaseFieldPreconditionerKind: String, CaseIterable, Identifiable, Sendable, Codable {
    case fixedUndamagedMTM = "Fixed MTM"
    case adaptiveBlockSPD = "Adaptive SPD"
    case coupledLDU = "Coupled LDU"
    case geometricMultigrid = "Geometric MG"

    public var id: String { rawValue }
    public var allowsAdaptiveRefresh: Bool { self != .fixedUndamagedMTM }
}

/// Single recorded inner minimization iteration record (shared by Preconditioned L-BFGS and AM + PDAS).
public struct InnerIterationRecord: Sendable, Codable, Identifiable, Equatable {
    public let id: Int
    public let loadStep: Int
    public let mu: Double
    public let outerPass: Int
    public let innerIter: Int
    public let cumulIter: Int
    public let funcEvals: Int
    public let energy: Double
    public let alEnergy: Double
    public let gradNorm: Double
    public let maxViolation: Double
    public let gammaAL: Double
    public let maxAlpha: Double
    public let meanAlpha: Double
    public let intactStress11: Double
    public let intactStress22: Double
    public let intactVonMises: Double
    public let intactStress11Std: Double
    public let intactStress22Std: Double
    public let intactVonMisesStd: Double
    public let intactAreaFraction: Double

    private enum CodingKeys: String, CodingKey {
        case id, loadStep, mu, outerPass, innerIter, cumulIter, funcEvals
        case energy, alEnergy, gradNorm, maxViolation, gammaAL, maxAlpha, meanAlpha
        case intactStress11, intactStress22, intactAreaFraction
        case intactVonMises, intactStress11Std, intactStress22Std, intactVonMisesStd
    }

    public init(
        id: Int,
        loadStep: Int,
        mu: Double,
        outerPass: Int,
        innerIter: Int,
        cumulIter: Int,
        funcEvals: Int,
        energy: Double,
        alEnergy: Double,
        gradNorm: Double,
        maxViolation: Double,
        gammaAL: Double,
        maxAlpha: Double,
        meanAlpha: Double,
        intactStress11: Double = .nan,
        intactStress22: Double = .nan,
        intactVonMises: Double = .nan,
        intactStress11Std: Double = .nan,
        intactStress22Std: Double = .nan,
        intactVonMisesStd: Double = .nan,
        intactAreaFraction: Double = .nan
    ) {
        self.id = id
        self.loadStep = loadStep
        self.mu = mu
        self.outerPass = outerPass
        self.innerIter = innerIter
        self.cumulIter = cumulIter
        self.funcEvals = funcEvals
        self.energy = energy
        self.alEnergy = alEnergy
        self.gradNorm = gradNorm
        self.maxViolation = maxViolation
        self.gammaAL = gammaAL
        self.maxAlpha = maxAlpha
        self.meanAlpha = meanAlpha
        self.intactStress11 = intactStress11
        self.intactStress22 = intactStress22
        self.intactVonMises = intactVonMises
        self.intactStress11Std = intactStress11Std
        self.intactStress22Std = intactStress22Std
        self.intactVonMisesStd = intactVonMisesStd
        self.intactAreaFraction = intactAreaFraction
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        loadStep = try c.decode(Int.self, forKey: .loadStep)
        mu = try c.decodeIfPresent(Double.self, forKey: .mu) ?? .nan
        outerPass = try c.decode(Int.self, forKey: .outerPass)
        innerIter = try c.decode(Int.self, forKey: .innerIter)
        cumulIter = try c.decode(Int.self, forKey: .cumulIter)
        funcEvals = try c.decode(Int.self, forKey: .funcEvals)
        energy = try c.decodeIfPresent(Double.self, forKey: .energy) ?? .nan
        alEnergy = try c.decodeIfPresent(Double.self, forKey: .alEnergy) ?? .nan
        gradNorm = try c.decodeIfPresent(Double.self, forKey: .gradNorm) ?? .nan
        maxViolation = try c.decodeIfPresent(Double.self, forKey: .maxViolation) ?? .nan
        gammaAL = try c.decodeIfPresent(Double.self, forKey: .gammaAL) ?? .nan
        maxAlpha = try c.decodeIfPresent(Double.self, forKey: .maxAlpha) ?? .nan
        meanAlpha = try c.decodeIfPresent(Double.self, forKey: .meanAlpha) ?? .nan
        intactStress11 = try c.decodeIfPresent(Double.self, forKey: .intactStress11) ?? .nan
        intactStress22 = try c.decodeIfPresent(Double.self, forKey: .intactStress22) ?? .nan
        intactVonMises = try c.decodeIfPresent(Double.self, forKey: .intactVonMises) ?? .nan
        intactStress11Std = try c.decodeIfPresent(Double.self, forKey: .intactStress11Std) ?? .nan
        intactStress22Std = try c.decodeIfPresent(Double.self, forKey: .intactStress22Std) ?? .nan
        intactVonMisesStd = try c.decodeIfPresent(Double.self, forKey: .intactVonMisesStd) ?? .nan
        intactAreaFraction = try c.decodeIfPresent(Double.self, forKey: .intactAreaFraction) ?? .nan
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(loadStep, forKey: .loadStep)
        try c.encode(mu.isFinite ? mu : nil, forKey: .mu)
        try c.encode(outerPass, forKey: .outerPass)
        try c.encode(innerIter, forKey: .innerIter)
        try c.encode(cumulIter, forKey: .cumulIter)
        try c.encode(funcEvals, forKey: .funcEvals)
        try c.encode(energy.isFinite ? energy : nil, forKey: .energy)
        try c.encode(alEnergy.isFinite ? alEnergy : nil, forKey: .alEnergy)
        try c.encode(gradNorm.isFinite ? gradNorm : nil, forKey: .gradNorm)
        try c.encode(maxViolation.isFinite ? maxViolation : nil, forKey: .maxViolation)
        try c.encode(gammaAL.isFinite ? gammaAL : nil, forKey: .gammaAL)
        try c.encode(maxAlpha.isFinite ? maxAlpha : nil, forKey: .maxAlpha)
        try c.encode(meanAlpha.isFinite ? meanAlpha : nil, forKey: .meanAlpha)
        try c.encode(intactStress11.isFinite ? intactStress11 : nil, forKey: .intactStress11)
        try c.encode(intactStress22.isFinite ? intactStress22 : nil, forKey: .intactStress22)
        try c.encode(intactVonMises.isFinite ? intactVonMises : nil, forKey: .intactVonMises)
        try c.encode(intactStress11Std.isFinite ? intactStress11Std : nil, forKey: .intactStress11Std)
        try c.encode(intactStress22Std.isFinite ? intactStress22Std : nil, forKey: .intactStress22Std)
        try c.encode(intactVonMisesStd.isFinite ? intactVonMisesStd : nil, forKey: .intactVonMisesStd)
        try c.encode(intactAreaFraction.isFinite ? intactAreaFraction : nil, forKey: .intactAreaFraction)
    }

    public static func == (lhs: InnerIterationRecord, rhs: InnerIterationRecord) -> Bool {
        @inline(__always) func eqD(_ a: Double, _ b: Double) -> Bool {
            (a == b) || (a.isNaN && b.isNaN)
        }
        return lhs.id == rhs.id &&
            lhs.loadStep == rhs.loadStep &&
            eqD(lhs.mu, rhs.mu) &&
            lhs.outerPass == rhs.outerPass &&
            lhs.innerIter == rhs.innerIter &&
            lhs.cumulIter == rhs.cumulIter &&
            lhs.funcEvals == rhs.funcEvals &&
            eqD(lhs.energy, rhs.energy) &&
            eqD(lhs.alEnergy, rhs.alEnergy) &&
            eqD(lhs.gradNorm, rhs.gradNorm) &&
            eqD(lhs.maxViolation, rhs.maxViolation) &&
            eqD(lhs.gammaAL, rhs.gammaAL) &&
            eqD(lhs.maxAlpha, rhs.maxAlpha) &&
            eqD(lhs.meanAlpha, rhs.meanAlpha) &&
            eqD(lhs.intactStress11, rhs.intactStress11) &&
            eqD(lhs.intactStress22, rhs.intactStress22) &&
            eqD(lhs.intactVonMises, rhs.intactVonMises) &&
            eqD(lhs.intactStress11Std, rhs.intactStress11Std) &&
            eqD(lhs.intactStress22Std, rhs.intactStress22Std) &&
            eqD(lhs.intactVonMisesStd, rhs.intactVonMisesStd) &&
            eqD(lhs.intactAreaFraction, rhs.intactAreaFraction)
    }
}

/// Full spatial DOF snapshot captured during inner minimization for live playback & CSV/PNG frame export.
public struct InnerMinimizationFrame: Sendable, Identifiable, Codable {
    public let id: Int
    public let loadStep: Int
    public let mu: Double
    public let outerPass: Int
    public let innerIter: Int
    public let cumulIter: Int
    public let energy: Double
    public let gradNorm: Double
    public let maxViolation: Double
    public let maxAlpha: Double
    public let meanAlpha: Double
    public let zFree: [Double]
    public let substrateSlip: [Float]?
    public let substratePlasticStrain: [Float]?
    public let substrateVonMises: [Float]?

    private enum CodingKeys: String, CodingKey {
        case id, loadStep, mu, outerPass, innerIter, cumulIter
        case energy, gradNorm, maxViolation, maxAlpha, meanAlpha
        case zFreeData, substrateSlipData, substratePlasticStrainData, substrateVonMisesData
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        loadStep = try c.decode(Int.self, forKey: .loadStep)
        mu = try c.decode(Double.self, forKey: .mu)
        outerPass = try c.decode(Int.self, forKey: .outerPass)
        innerIter = try c.decode(Int.self, forKey: .innerIter)
        cumulIter = try c.decode(Int.self, forKey: .cumulIter)
        energy = try c.decode(Double.self, forKey: .energy)
        gradNorm = try c.decode(Double.self, forKey: .gradNorm)
        maxViolation = try c.decode(Double.self, forKey: .maxViolation)
        maxAlpha = try c.decode(Double.self, forKey: .maxAlpha)
        meanAlpha = try c.decode(Double.self, forKey: .meanAlpha)
        zFree = try PackedVectorCodec.unpackDoubles(try c.decode(Data.self, forKey: .zFreeData))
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
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(loadStep, forKey: .loadStep)
        try c.encode(mu, forKey: .mu)
        try c.encode(outerPass, forKey: .outerPass)
        try c.encode(innerIter, forKey: .innerIter)
        try c.encode(cumulIter, forKey: .cumulIter)
        try c.encode(energy, forKey: .energy)
        try c.encode(gradNorm, forKey: .gradNorm)
        try c.encode(maxViolation, forKey: .maxViolation)
        try c.encode(maxAlpha, forKey: .maxAlpha)
        try c.encode(meanAlpha, forKey: .meanAlpha)
        try c.encode(PackedVectorCodec.packDoubles(zFree), forKey: .zFreeData)
        if let substrateSlip {
            try c.encode(PackedVectorCodec.packFloats(substrateSlip), forKey: .substrateSlipData)
        }
        if let substratePlasticStrain {
            try c.encode(PackedVectorCodec.packFloats(substratePlasticStrain), forKey: .substratePlasticStrainData)
        }
        if let substrateVonMises {
            try c.encode(PackedVectorCodec.packFloats(substrateVonMises), forKey: .substrateVonMisesData)
        }
    }

    public init(
        id: Int,
        loadStep: Int,
        mu: Double,
        outerPass: Int,
        innerIter: Int,
        cumulIter: Int,
        energy: Double,
        gradNorm: Double,
        maxViolation: Double,
        maxAlpha: Double,
        meanAlpha: Double,
        zFree: [Double],
        substrateSlip: [Float]? = nil,
        substratePlasticStrain: [Float]? = nil,
        substrateVonMises: [Float]? = nil
    ) {
        self.id = id
        self.loadStep = loadStep
        self.mu = mu
        self.outerPass = outerPass
        self.innerIter = innerIter
        self.cumulIter = cumulIter
        self.energy = energy
        self.gradNorm = gradNorm
        self.maxViolation = maxViolation
        self.maxAlpha = maxAlpha
        self.meanAlpha = meanAlpha
        self.zFree = zFree
        self.substrateSlip = substrateSlip
        self.substratePlasticStrain = substratePlasticStrain
        self.substrateVonMises = substrateVonMises
    }
}

/// Live progress event emitted from inner solver iterations or upon completion/patching of a load step.
public struct InnerStepLiveEvent: Sendable {
    public let record: InnerIterationRecord
    public let zFree: [Double]?
    public let substrateSlip: [Float]?
    public let substratePlasticStrain: [Float]?
    public let substrateVonMises: [Float]?
    public let completedBranchPoint: BranchPoint?
    public let patchedPointIndex: Int?

    public init(
        record: InnerIterationRecord,
        zFree: [Double]? = nil,
        substrateSlip: [Float]? = nil,
        substratePlasticStrain: [Float]? = nil,
        substrateVonMises: [Float]? = nil,
        completedBranchPoint: BranchPoint? = nil,
        patchedPointIndex: Int? = nil
    ) {
        self.record = record
        self.zFree = zFree
        self.substrateSlip = substrateSlip
        self.substratePlasticStrain = substratePlasticStrain
        self.substrateVonMises = substrateVonMises
        self.completedBranchPoint = completedBranchPoint
        self.patchedPointIndex = patchedPointIndex
    }
}

/// Thread-local collector for inner minimization history and throttled live visualization events.
package final class InnerTraceCollector: @unchecked Sendable {
    let recordHistory: Bool
    let emitLive: Bool
    let frameStride: Int
    let maxRecords: Int = 50_000
    let maxFrameBytes: Int
    let liveMinInterval: TimeInterval = 0.06
    let onLive: (@Sendable (InnerStepLiveEvent) -> Void)?

    var records: [InnerIterationRecord] = []
    var frames: [InnerMinimizationFrame] = []
    private var storedBytes: Int = 0
    private var nextRecordID: Int = 0
    private var nextFrameID: Int = 0
    var cumulIter: Int = 0
    private var lastLivePush: Date = .distantPast
    var totalFEvalsCount: Int = 0

    init(
        recordHistory: Bool,
        emitLive: Bool,
        frameStride: Int,
        maxFrameBytes: Int = 384 * 1024 * 1024,
        onLive: (@Sendable (InnerStepLiveEvent) -> Void)? = nil
    ) {
        self.recordHistory = recordHistory
        self.emitLive = emitLive
        self.frameStride = max(1, frameStride)
        self.maxFrameBytes = max(16 * 1024 * 1024, maxFrameBytes)
        self.onLive = onLive
    }

    var isActive: Bool { recordHistory || emitLive }

    static func alphaStats(
        model: PhaseFieldFracture2DModel,
        z: [Double],
        alphaLower: [Double]
    ) -> (maxAlpha: Double, meanAlpha: Double, maxViolation: Double) {
        alphaStats(mesh: model.mesh, z: z, alphaLower: alphaLower)
    }

    static func alphaStats(
        mesh: QuadMesh2D,
        z: [Double],
        alphaLower: [Double]
    ) -> (maxAlpha: Double, meanAlpha: Double, maxViolation: Double) {
        var maxA = 0.0
        var meanA = 0.0
        var maxV = 0.0
        for nd in 0..<mesh.nNodes {
            let a = z[mesh.alphaNodeToCoupled[nd]]
            if a > maxA { maxA = a }
            meanA += mesh.nodalAreaWeights[nd] * a
            let v = max(alphaLower[nd] - a, a - 1.0)
            if v > maxV { maxV = v }
        }
        return (maxA, meanA, maxV)
    }

    private func appendAndEmit(
        mesh: QuadMesh2D,
        loadStep: Int,
        mu: Double,
        outerPass: Int,
        innerIter: Int,
        funcEvals: Int,
        energy: Double,
        alEnergy: Double,
        gradNorm: Double,
        gammaAL: Double,
        z: [Double],
        alphaLower: [Double],
        intactStress11: Double = .nan,
        intactStress22: Double = .nan,
        intactVonMises: Double = .nan,
        intactStress11Std: Double = .nan,
        intactStress22Std: Double = .nan,
        intactVonMisesStd: Double = .nan,
        intactAreaFraction: Double = .nan,
        forceFrame: Bool,
        resolveSubstrate: () -> (slip: [Float]?, plasticStrain: [Float]?, vonMises: [Float]?)
    ) {
        guard isActive else { return }
        cumulIter += 1
        let stats = Self.alphaStats(mesh: mesh, z: z, alphaLower: alphaLower)
        let rec = InnerIterationRecord(
            id: nextRecordID,
            loadStep: loadStep,
            mu: mu,
            outerPass: outerPass,
            innerIter: innerIter,
            cumulIter: cumulIter,
            funcEvals: funcEvals,
            energy: energy,
            alEnergy: alEnergy,
            gradNorm: gradNorm,
            maxViolation: stats.maxViolation,
            gammaAL: gammaAL,
            maxAlpha: stats.maxAlpha,
            meanAlpha: stats.meanAlpha,
            intactStress11: intactStress11,
            intactStress22: intactStress22,
            intactVonMises: intactVonMises,
            intactStress11Std: intactStress11Std,
            intactStress22Std: intactStress22Std,
            intactVonMisesStd: intactVonMisesStd,
            intactAreaFraction: intactAreaFraction
        )
        nextRecordID += 1

        var cached: (slip: [Float]?, plasticStrain: [Float]?, vonMises: [Float]?)? = nil
        func resolved() -> (slip: [Float]?, plasticStrain: [Float]?, vonMises: [Float]?) {
            if let c = cached { return c }
            let c = resolveSubstrate()
            cached = c
            return c
        }

        if recordHistory {
            if records.count < maxRecords {
                records.append(rec)
            }
            if forceFrame || innerIter == 0 || (innerIter % frameStride == 0) {
                let sub = resolved()
                let floatCount = (sub.slip?.count ?? 0) + (sub.plasticStrain?.count ?? 0) + (sub.vonMises?.count ?? 0)
                let bytes = z.count * MemoryLayout<Double>.stride + floatCount * MemoryLayout<Float>.stride
                if storedBytes + bytes > maxFrameBytes && frames.count >= 4 {
                    // Thin odd intermediate frames while keeping first/last/step-boundary frames
                    var kept: [InnerMinimizationFrame] = []
                    kept.reserveCapacity(frames.count / 2 + 2)
                    for (idx, fr) in frames.enumerated() {
                        let isFirst = (idx == 0)
                        let isLast = (idx == frames.count - 1)
                        let isStepEdge = (idx > 0 && frames[idx - 1].loadStep != fr.loadStep)
                        if isFirst || isLast || isStepEdge || (idx % 2 == 0) {
                            kept.append(fr)
                        } else {
                            let frFloats = (fr.substrateSlip?.count ?? 0)
                                + (fr.substratePlasticStrain?.count ?? 0)
                                + (fr.substrateVonMises?.count ?? 0)
                            storedBytes -= fr.zFree.count * MemoryLayout<Double>.stride
                                + frFloats * MemoryLayout<Float>.stride
                        }
                    }
                    frames = kept
                }
                if storedBytes + bytes <= maxFrameBytes {
                    frames.append(InnerMinimizationFrame(
                        id: nextFrameID,
                        loadStep: loadStep,
                        mu: mu,
                        outerPass: outerPass,
                        innerIter: innerIter,
                        cumulIter: cumulIter,
                        energy: energy,
                        gradNorm: gradNorm,
                        maxViolation: stats.maxViolation,
                        maxAlpha: stats.maxAlpha,
                        meanAlpha: stats.meanAlpha,
                        zFree: z,
                        substrateSlip: sub.slip,
                        substratePlasticStrain: sub.plasticStrain,
                        substrateVonMises: sub.vonMises
                    ))
                    nextFrameID += 1
                    storedBytes += bytes
                }
            }
        }

        if emitLive, let onLive {
            let now = Date()
            if forceFrame || now.timeIntervalSince(lastLivePush) >= liveMinInterval {
                lastLivePush = now
                let sub = resolved()
                onLive(InnerStepLiveEvent(
                    record: rec,
                    zFree: z,
                    substrateSlip: sub.slip,
                    substratePlasticStrain: sub.plasticStrain,
                    substrateVonMises: sub.vonMises,
                    completedBranchPoint: nil
                ))
            }
        }
    }

    func recordStep(
        model: PhaseFieldFracture2DModel,
        loadStep: Int,
        mu: Double,
        outerPass: Int,
        innerIter: Int,
        funcEvals: Int,
        energy: Double,
        alEnergy: Double,
        gradNorm: Double,
        gammaAL: Double,
        z: [Double],
        alphaLower: [Double],
        substrateHistory: SubstratePlasticHistory? = nil,
        intactStress11: Double = .nan,
        intactStress22: Double = .nan,
        intactVonMises: Double = .nan,
        intactStress11Std: Double = .nan,
        intactStress22Std: Double = .nan,
        intactVonMisesStd: Double = .nan,
        intactAreaFraction: Double = .nan,
        forceFrame: Bool = false
    ) {
        appendAndEmit(
            mesh: model.mesh,
            loadStep: loadStep,
            mu: mu,
            outerPass: outerPass,
            innerIter: innerIter,
            funcEvals: funcEvals,
            energy: energy,
            alEnergy: alEnergy,
            gradNorm: gradNorm,
            gammaAL: gammaAL,
            z: z,
            alphaLower: alphaLower,
            intactStress11: intactStress11,
            intactStress22: intactStress22,
            intactVonMises: intactVonMises,
            intactStress11Std: intactStress11Std,
            intactStress22Std: intactStress22Std,
            intactVonMisesStd: intactVonMisesStd,
            intactAreaFraction: intactAreaFraction,
            forceFrame: forceFrame
        ) {
            let slip = model.usesPlasticSubstrateHistory
                ? model.nodalSubstrateSlip(zFree: z, mu: mu, previous: substrateHistory)
                : nil
            return (slip, nil, nil)
        }
    }

    func recordBilayerStep(
        model: BilayerFracture2DModel,
        loadStep: Int,
        mu: Double,
        outerPass: Int,
        innerIter: Int,
        funcEvals: Int,
        energy: Double,
        alEnergy: Double,
        gradNorm: Double,
        gammaAL: Double,
        z: [Double],
        alphaLower: [Double],
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory? = nil,
        intactStress11: Double = .nan,
        intactStress22: Double = .nan,
        intactVonMises: Double = .nan,
        intactStress11Std: Double = .nan,
        intactStress22Std: Double = .nan,
        intactVonMisesStd: Double = .nan,
        intactAreaFraction: Double = .nan,
        forceFrame: Bool = false
    ) {
        appendAndEmit(
            mesh: model.film.mesh,
            loadStep: loadStep,
            mu: mu,
            outerPass: outerPass,
            innerIter: innerIter,
            funcEvals: funcEvals,
            energy: energy,
            alEnergy: alEnergy,
            gradNorm: gradNorm,
            gammaAL: gammaAL,
            z: z,
            alphaLower: alphaLower,
            intactStress11: intactStress11,
            intactStress22: intactStress22,
            intactVonMises: intactVonMises,
            intactStress11Std: intactStress11Std,
            intactStress22Std: intactStress22Std,
            intactVonMisesStd: intactVonMisesStd,
            intactAreaFraction: intactAreaFraction,
            forceFrame: forceFrame
        ) {
            let fields = model.nodalSubstrateFields(
                zFree: z, mu: mu,
                subPlasticHistory: subPlasticHistory,
                intSlipHistory: intSlipHistory
            )
            return (fields.slip, fields.plasticStrain, fields.vonMises)
        }
    }

    func recordBuckling2DStep(
        model: BucklingFracture2DModel,
        loadStep: Int,
        mu: Double,
        outerPass: Int,
        innerIter: Int,
        funcEvals: Int,
        energy: Double,
        alEnergy: Double,
        gradNorm: Double,
        gammaAL: Double,
        z: [Double],
        alphaLower: [Double],
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory? = nil,
        intactStress11: Double = .nan,
        intactStress22: Double = .nan,
        intactVonMises: Double = .nan,
        intactStress11Std: Double = .nan,
        intactStress22Std: Double = .nan,
        intactVonMisesStd: Double = .nan,
        intactAreaFraction: Double = .nan,
        forceFrame: Bool = false
    ) {
        appendAndEmit(
            mesh: model.film.mesh,
            loadStep: loadStep,
            mu: mu,
            outerPass: outerPass,
            innerIter: innerIter,
            funcEvals: funcEvals,
            energy: energy,
            alEnergy: alEnergy,
            gradNorm: gradNorm,
            gammaAL: gammaAL,
            z: z,
            alphaLower: alphaLower,
            intactStress11: intactStress11,
            intactStress22: intactStress22,
            intactVonMises: intactVonMises,
            intactStress11Std: intactStress11Std,
            intactStress22Std: intactStress22Std,
            intactVonMisesStd: intactVonMisesStd,
            intactAreaFraction: intactAreaFraction,
            forceFrame: forceFrame
        ) {
            if let bi = model.bilayer {
                let zPl = z.count >= model.nPlanarDOFs ? Array(z[0..<model.nPlanarDOFs]) : bi.homogeneousState(mu: mu)
                let fields = bi.nodalSubstrateFields(
                    zFree: zPl, mu: mu,
                    subPlasticHistory: subPlasticHistory,
                    intSlipHistory: intSlipHistory
                )
                return (fields.slip, fields.plasticStrain, fields.vonMises)
            } else if model.film.hasNonlinearSubstrate {
                let zFl = z.count >= model.nFilmDOFs ? Array(z[0..<model.nFilmDOFs]) : model.film.homogeneousState(mu: mu)
                return (model.film.nodalSubstrateSlip(zFree: zFl, mu: mu, previous: intSlipHistory), nil, nil)
            }
            return (nil, nil, nil)
        }
    }

    func emitCompletedBranchPoint(_ bp: BranchPoint, loadStep: Int) {
        guard emitLive, let onLive else { return }
        let rec = InnerIterationRecord(
            id: nextRecordID,
            loadStep: loadStep,
            mu: bp.mu,
            outerPass: -1,
            innerIter: 0,
            cumulIter: cumulIter,
            funcEvals: totalFEvalsCount,
            energy: bp.energy,
            alEnergy: bp.energy,
            gradNorm: bp.extra.solverGradNorm.isFinite ? bp.extra.solverGradNorm : .nan,
            maxViolation: bp.extra.solverMaxViol.isFinite ? bp.extra.solverMaxViol : 0.0,
            gammaAL: 0.0,
            maxAlpha: bp.extra.maxDamage.isFinite ? bp.extra.maxDamage : bp.extra.maxField,
            meanAlpha: bp.extra.phiL1,
            intactStress11: bp.extra.intactStress11,
            intactStress22: bp.extra.intactStress22,
            intactVonMises: bp.extra.intactVonMises,
            intactStress11Std: bp.extra.intactStress11Std,
            intactStress22Std: bp.extra.intactStress22Std,
            intactVonMisesStd: bp.extra.intactVonMisesStd,
            intactAreaFraction: bp.extra.intactAreaFraction
        )
        nextRecordID += 1
        onLive(InnerStepLiveEvent(
            record: rec,
            zFree: nil,
            substrateSlip: bp.substrateSlip,
            substratePlasticStrain: bp.substratePlasticStrain,
            substrateVonMises: bp.substrateVonMises,
            completedBranchPoint: bp
        ))
    }

    func emitPatchedBranchPoint(_ bp: BranchPoint, at pointIndex: Int, loadStep: Int) {
        guard emitLive, let onLive else { return }
        let rec = InnerIterationRecord(
            id: nextRecordID,
            loadStep: loadStep,
            mu: bp.mu,
            outerPass: -1,
            innerIter: 0,
            cumulIter: cumulIter,
            funcEvals: totalFEvalsCount,
            energy: bp.energy,
            alEnergy: bp.energy,
            gradNorm: bp.extra.solverGradNorm.isFinite ? bp.extra.solverGradNorm : .nan,
            maxViolation: bp.extra.solverMaxViol.isFinite ? bp.extra.solverMaxViol : 0.0,
            gammaAL: 0.0,
            maxAlpha: bp.extra.maxDamage.isFinite ? bp.extra.maxDamage : bp.extra.maxField,
            meanAlpha: bp.extra.phiL1,
            intactStress11: bp.extra.intactStress11,
            intactStress22: bp.extra.intactStress22,
            intactVonMises: bp.extra.intactVonMises,
            intactStress11Std: bp.extra.intactStress11Std,
            intactStress22Std: bp.extra.intactStress22Std,
            intactVonMisesStd: bp.extra.intactVonMisesStd,
            intactAreaFraction: bp.extra.intactAreaFraction
        )
        nextRecordID += 1
        onLive(InnerStepLiveEvent(
            record: rec,
            zFree: nil,
            substrateSlip: bp.substrateSlip,
            substratePlasticStrain: bp.substratePlasticStrain,
            substrateVonMises: bp.substrateVonMises,
            completedBranchPoint: bp,
            patchedPointIndex: pointIndex
        ))
    }

    func rollbackLoadStep(_ loadStep: Int) {
        if !records.isEmpty {
            records.removeAll { $0.loadStep == loadStep }
        }
        if !frames.isEmpty {
            frames.removeAll { $0.loadStep == loadStep }
            var bytes = 0
            for fr in frames {
                let fl = (fr.substrateSlip?.count ?? 0)
                    + (fr.substratePlasticStrain?.count ?? 0)
                    + (fr.substrateVonMises?.count ?? 0)
                bytes += fr.zFree.count * MemoryLayout<Double>.stride + fl * MemoryLayout<Float>.stride
            }
            storedBytes = bytes
        }
    }
}

/// Configuration for the Quasi-Static Augmented-Lagrangian Hessian-Preconditioned L-BFGS solver.
public struct PhaseFieldLBFGSOptions: Sendable, Equatable {
    public var muMin: Double
    public var muMax: Double
    public var nLoadSteps: Int
    public var backend: PhaseFieldLBFGSBackend
    public var preconditioner: PhaseFieldPreconditionerKind
    public var historyM: Int
    public var maxLBFGSIters: Int
    /// Optional total per-load-step iteration cap across all Augmented-Lagrangian outer passes.
    /// When `nil`, the legacy cap `max(maxLBFGSIters * alMaxOuter, min(6000, maxLBFGSIters * 8))` is used.
    public var maxStepIters: Int?
    public var gradTol: Double
    public var alMaxOuter: Int
    public var alConstraintTol: Double
    /// Amplitude of deterministic zero-mean damage perturbation used to break symmetry on defect-free T² meshes.
    public var noiseAmplitude: Double
    public var noiseSeed: UInt64
    /// Optional MTM-style shifted-Cholesky stability monitoring (disabled by default; no hard DOF cap).
    public var computeStability: Bool
    /// León Baldelli & Maurini (2021) Algorithm 2 + Algorithm 3 incremental stability bifurcation escape (disabled by default; no hard DOF cap).
    public var enableAlgorithm3Escape: Bool
    /// Explicit load-step stride for stability evaluation (`nil` = automatic by DOF count: 1 / 3 / 5 / 8).
    public var stabilityEvery: Int?
    /// Number of pre-jump load steps retained in the retroactive ring buffer for pre-instability backfill.
    public var stabilityRetroDepth: Int
    /// Record per-iteration convergence logs and selected DOF snapshots for playback/CSV export.
    public var recordInnerHistory: Bool
    /// Save one full `zFree` frame every `innerFrameStride` accepted inner iterations.
    public var innerFrameStride: Int
    /// Memory cap (bytes) for stored `InnerMinimizationFrame` vectors.
    public var maxInnerFrameBytes: Int
    /// Stream intermediate states to the UI while solving.
    public var emitLiveInnerStates: Bool
    /// Enable Metal GPU double-float element & gradient evaluation on 3-DOF and 5-DOF models above `gpuMinElements`.
    public var useGPUAcceleration: Bool
    /// Minimum element count threshold before offloading to Metal GPU.
    public var gpuMinElements: Int
    /// Enable adaptive Δμ load stepping (auto-grow on smooth elastic ramps; cut back & retry on crack jumps or unconverged steps).
    public var adaptiveLoadStepping: Bool
    /// Minimum step size as a fraction of the initial step Δμ₀ (default `1/32`).
    public var adaptiveMinStepFactor: Double
    /// Maximum step size as a multiple of the initial step Δμ₀ (default `4.0`, also capped at 10% of `|muMax - muMin|`).
    public var adaptiveMaxStepFactor: Double
    /// Maximum tolerated single-node Δα jump before cutting back Δμ (default `0.35`).
    public var adaptiveMaxDeltaAlpha: Double
    /// Optional minimum node threshold override before activating Geometric MG (default `nil` -> 16384 for 3-DOF, 8192 for 5/6/8-DOF).
    public var gmgMinNodes: Int?
    /// Dispatch 3-DOF / 5-DOF inner load-step solves to Projected Trust-Region Newton–CG (TRON) instead of AL + L-BFGS.
    /// When `true`, `maxLBFGSIters` and `maxStepIters` are superseded by `tronMaxNewtonIters` and `tronMaxCGIters`.
    public var useNewtonTR: Bool
    /// Maximum accepted outer Newton iterations per load step in TRON mode (clamped `10...2000`).
    public var tronMaxNewtonIters: Int
    /// Maximum inner preconditioned Steihaug–Toint CG iterations per Newton step in TRON mode (clamped `10...500`).
    public var tronMaxCGIters: Int

    public init(
        muMin: Double = 0.0,
        muMax: Double = 2.6,
        nLoadSteps: Int = 50,
        backend: PhaseFieldLBFGSBackend = .nativeSwift,
        preconditioner: PhaseFieldPreconditionerKind = .adaptiveBlockSPD,
        historyM: Int = 15,
        maxLBFGSIters: Int = 500,
        maxStepIters: Int? = nil,
        gradTol: Double = 1e-5,
        alMaxOuter: Int = 8,
        alConstraintTol: Double = 1e-5,
        noiseAmplitude: Double = 0.01,
        noiseSeed: UInt64 = 42,
        computeStability: Bool = false,
        enableAlgorithm3Escape: Bool = false,
        stabilityEvery: Int? = nil,
        stabilityRetroDepth: Int = 3,
        recordInnerHistory: Bool = false,
        innerFrameStride: Int = 5,
        maxInnerFrameBytes: Int = 384 * 1024 * 1024,
        emitLiveInnerStates: Bool = false,
        useGPUAcceleration: Bool = false,
        gpuMinElements: Int = MetalComputeSupport.defaultMinElements,
        adaptiveLoadStepping: Bool = false,
        adaptiveMinStepFactor: Double = 1.0 / 32.0,
        adaptiveMaxStepFactor: Double = 4.0,
        adaptiveMaxDeltaAlpha: Double = 0.35,
        gmgMinNodes: Int? = nil,
        useNewtonTR: Bool = false,
        tronMaxNewtonIters: Int = 120,
        tronMaxCGIters: Int = 80
    ) {
        self.muMin = muMin
        self.muMax = muMax
        self.nLoadSteps = nLoadSteps
        self.backend = backend
        self.preconditioner = preconditioner
        self.historyM = historyM
        self.maxLBFGSIters = maxLBFGSIters
        self.maxStepIters = maxStepIters.map { max(60, min(200_000, $0)) }
        self.gradTol = gradTol
        self.alMaxOuter = alMaxOuter
        self.alConstraintTol = alConstraintTol
        self.noiseAmplitude = noiseAmplitude
        self.noiseSeed = noiseSeed
        self.computeStability = computeStability
        self.enableAlgorithm3Escape = enableAlgorithm3Escape
        self.stabilityEvery = stabilityEvery.map { max(1, $0) }
        self.stabilityRetroDepth = max(0, min(12, stabilityRetroDepth))
        self.recordInnerHistory = recordInnerHistory
        self.innerFrameStride = max(1, innerFrameStride)
        self.maxInnerFrameBytes = max(16 * 1024 * 1024, maxInnerFrameBytes)
        self.emitLiveInnerStates = emitLiveInnerStates
        self.useGPUAcceleration = useGPUAcceleration
        self.gpuMinElements = max(1, gpuMinElements)
        self.adaptiveLoadStepping = adaptiveLoadStepping
        self.adaptiveMinStepFactor = max(1e-4, min(1.0, adaptiveMinStepFactor.isFinite ? adaptiveMinStepFactor : (1.0 / 32.0)))
        self.adaptiveMaxStepFactor = max(1.0, min(32.0, adaptiveMaxStepFactor.isFinite ? adaptiveMaxStepFactor : 4.0))
        self.adaptiveMaxDeltaAlpha = max(0.05, min(1.0, adaptiveMaxDeltaAlpha.isFinite ? adaptiveMaxDeltaAlpha : 0.35))
        self.gmgMinNodes = gmgMinNodes.map { max(1, $0) }
        self.useNewtonTR = useNewtonTR
        self.tronMaxNewtonIters = max(10, min(2000, tronMaxNewtonIters))
        self.tronMaxCGIters = max(10, min(500, tronMaxCGIters))
    }
}

/// Summary statistics returned alongside a Quasi-Static L-BFGS / Newton-TR (TRON) run.
public struct PhaseFieldLBFGSStats: Sendable {
    public let totalLoadSteps: Int
    public let totalLBFGSIters: Int
    public let totalFunctionEvals: Int
    public let preconditionerRefreshes: Int
    public let maxConstraintViolation: Double
    public let elapsedSeconds: Double
    public let innerRecords: [InnerIterationRecord]
    public let innerFrames: [InnerMinimizationFrame]
    public let unconvergedSteps: Int
    public let maxStepGradNorm: Double
    public let usedGPUAcceleration: Bool
    public let rejectedLoadSteps: Int
    public let usedGeometricMultigrid: Bool
    public let totalCGIters: Int
    public let usedNewtonTR: Bool

    public init(
        totalLoadSteps: Int,
        totalLBFGSIters: Int,
        totalFunctionEvals: Int,
        preconditionerRefreshes: Int,
        maxConstraintViolation: Double,
        elapsedSeconds: Double,
        innerRecords: [InnerIterationRecord] = [],
        innerFrames: [InnerMinimizationFrame] = [],
        unconvergedSteps: Int = 0,
        maxStepGradNorm: Double = .nan,
        usedGPUAcceleration: Bool = false,
        rejectedLoadSteps: Int = 0,
        usedGeometricMultigrid: Bool = false,
        totalCGIters: Int = 0,
        usedNewtonTR: Bool = false
    ) {
        self.totalLoadSteps = totalLoadSteps
        self.totalLBFGSIters = totalLBFGSIters
        self.totalFunctionEvals = totalFunctionEvals
        self.preconditionerRefreshes = preconditionerRefreshes
        self.maxConstraintViolation = maxConstraintViolation
        self.elapsedSeconds = elapsedSeconds
        self.innerRecords = innerRecords
        self.innerFrames = innerFrames
        self.unconvergedSteps = unconvergedSteps
        self.maxStepGradNorm = maxStepGradNorm
        self.usedGPUAcceleration = usedGPUAcceleration
        self.rejectedLoadSteps = rejectedLoadSteps
        self.usedGeometricMultigrid = usedGeometricMultigrid
        self.totalCGIters = totalCGIters
        self.usedNewtonTR = usedNewtonTR
    }
}

private struct AdaptiveLoadStepper {
    let enabled: Bool
    let isBuckling: Bool
    let thicknessHf: Double
    let muStart: Double
    let muEnd: Double
    let muDir: Double
    let span: Double
    let dMu0: Double
    let dMuMin: Double
    let dMuMax: Double
    let maxAcceptedSteps: Int
    let maxTotalAttempts: Int
    let maxDeltaAlphaLimit: Double

    var dMu: Double
    var acceptedCount: Int = 0
    var rejectedCount: Int = 0
    var totalAttempts: Int = 0
    var cutbacksAtCurrentMu: Int = 0
    var consecutiveEasySteps: Int = 0

    init(
        muStart: Double,
        muEnd: Double,
        nBaseSteps: Int,
        options: PhaseFieldLBFGSOptions,
        isBuckling: Bool = false,
        thicknessHf: Double = 1.0
    ) {
        self.enabled = options.adaptiveLoadStepping
        self.isBuckling = isBuckling
        self.thicknessHf = max(1e-8, thicknessHf)
        self.muStart = muStart
        self.muEnd = muEnd
        let rawSpan = muEnd - muStart
        self.muDir = rawSpan >= 0.0 ? 1.0 : -1.0
        self.span = abs(rawSpan)
        let safeN = max(1, nBaseSteps)
        let base = self.span / Double(safeN)
        self.dMu0 = base
        self.dMuMin = max(1e-6 * self.span, base * options.adaptiveMinStepFactor)
        self.dMuMax = max(base, min(0.10 * self.span, base * options.adaptiveMaxStepFactor))
        self.maxAcceptedSteps = min(10_000, max(500, safeN * 8))
        self.maxTotalAttempts = self.maxAcceptedSteps * 3
        self.maxDeltaAlphaLimit = options.adaptiveMaxDeltaAlpha
        self.dMu = base
    }

    func isFinished(muPrev: Double, nBaseSteps: Int) -> Bool {
        if !enabled {
            return acceptedCount > nBaseSteps
        }
        return acceptedCount > 0 && abs(muEnd - muPrev) <= 1e-12 * max(1.0, span)
    }

    func canProceed() -> Bool {
        !enabled || (acceptedCount <= maxAcceptedSteps && totalAttempts < maxTotalAttempts)
    }

    func nextTrialMu(muPrev: Double, nBaseSteps: Int) -> Double {
        let stepIdx = acceptedCount
        if !enabled {
            return (stepIdx == nBaseSteps)
                ? muEnd
                : (muStart + (muEnd - muStart) * Double(stepIdx) / Double(nBaseSteps))
        }
        if stepIdx == 0 { return muStart }
        let rem = abs(muEnd - muPrev)
        if (rem <= 1.25 * dMu && rem <= dMuMax) || rem <= dMu {
            return muEnd
        }
        let cand = muPrev + muDir * dMu
        if (muDir > 0.0 && cand >= muEnd) || (muDir < 0.0 && cand <= muEnd) {
            return muEnd
        }
        return cand
    }

    func canCutBack(trialDeltaMu: Double) -> Bool {
        enabled && acceptedCount > 0 && trialDeltaMu > dMuMin * 1.01 && cutbacksAtCurrentMu < 6
    }

    mutating func shouldRejectAndCutBack(
        valid: Bool,
        converged: Bool,
        didConicKick: Bool,
        trialDeltaMu: Double,
        trialMaxDeltaAlpha: Double,
        trialDeltaMeanAlpha: Double,
        trialMaxDeltaWz: Double
    ) -> Bool {
        guard canCutBack(trialDeltaMu: trialDeltaMu) else { return false }
        let baseStep = min(dMu, trialDeltaMu)
        if !valid {
            dMu = max(dMuMin, 0.25 * baseStep)
            rejectedCount += 1
            cutbacksAtCurrentMu += 1
            consecutiveEasySteps = 0
            return true
        }
        if !converged {
            dMu = max(dMuMin, 0.5 * baseStep)
            rejectedCount += 1
            cutbacksAtCurrentMu += 1
            consecutiveEasySteps = 0
            return true
        }
        if !(didConicKick && converged) {
            let tooBigAlpha = trialMaxDeltaAlpha > maxDeltaAlphaLimit
            let tooBigMeanAlpha = trialDeltaMeanAlpha > 0.04
            let tooBigWz = isBuckling && (trialMaxDeltaWz > 1.5 * thicknessHf)
            if tooBigAlpha || tooBigMeanAlpha || tooBigWz {
                dMu = max(dMuMin, 0.5 * baseStep)
                rejectedCount += 1
                cutbacksAtCurrentMu += 1
                consecutiveEasySteps = 0
                return true
            }
        }
        return false
    }

    mutating func recordAcceptedAndAdjust(
        converged: Bool,
        iters: Int,
        maxDeltaAlpha: Double,
        didJumpOrKick: Bool,
        maxDeltaWz: Double
    ) {
        acceptedCount += 1
        cutbacksAtCurrentMu = 0
        guard enabled && acceptedCount > 1 else { return }
        let dW = isBuckling ? (maxDeltaWz / thicknessHf) : 0.0
        if !converged || iters > 180 || maxDeltaAlpha > 0.20 || didJumpOrKick || (isBuckling && dW > 0.5) {
            dMu = max(dMuMin, 0.5 * dMu)
            consecutiveEasySteps = 0
        } else if converged && iters <= 30 && maxDeltaAlpha < 0.02 && (!isBuckling || dW < 0.05) {
            consecutiveEasySteps += 1
            if consecutiveEasySteps >= 2 {
                let factor = (iters <= 12 && maxDeltaAlpha < 1e-3) ? 1.8 : 1.4
                dMu = min(dMuMax, dMu * factor)
            }
        } else {
            consecutiveEasySteps = 0
        }
    }
}

@inline(__always)
private func trialAlphaJumps(
    zTrial: [Double],
    prevAlphaNodes: [Double],
    mesh: QuadMesh2D
) -> (maxDeltaAlpha: Double, deltaMeanAlpha: Double) {
    var maxD = 0.0
    var weightedSum = 0.0
    var totalWeight = 0.0
    let weights = mesh.nodalAreaWeights
    for nd in 0..<mesh.nNodes {
        let d = abs(zTrial[mesh.alphaNodeToCoupled[nd]] - prevAlphaNodes[nd])
        if d > maxD { maxD = d }
        let w = nd < weights.count ? weights[nd] : 1.0
        weightedSum += w * d
        totalWeight += w
    }
    return (maxD, totalWeight > 0.0 ? weightedSum / totalWeight : maxD)
}

/// Quasi-Static Monolithic Variational Fracture Solver using:
/// 1. **MTM Hessian-Preconditioned L-BFGS** (`H_0 = gamma * P^(-1)` with `P = diag(K_uu, H_aa)`
///    factored via Apple Accelerate `SparseFactorizationCholesky`, supporting both Fixed Undamaged MTM
///    and Adaptive Block-SPD Refresh policies).
/// 2. **Exact Variational Augmented Lagrangian (Gerasimov & De Lorenzis)** for unilateral bounds
///    `alpha_lower <= alpha <= 1` (enforcing both AT1 `alpha >= 0` and irreversibility `alpha_dot >= 0`
///    inside a 100% smooth `C^1` unconstrained inner problem).
/// 3. **Multi-core parallel Q1 element gradient evaluation** (`PhaseFieldFracture2DModel.evalEnergyAndGradient`)
///    scaling smoothly up to `1024 x 1024` Q1 meshes.
public enum PhaseFieldLBFGSSolver {

    private static func resolveStepIterationBudget(
        options: PhaseFieldLBFGSOptions
    ) -> (perPassMax: Int, maxTotalStepIters: Int, maxTotalPasses: Int) {
        let maxOuter = max(1, options.alMaxOuter)
        let perPassMax = max(60, options.maxLBFGSIters)
        if let explicitCap = options.maxStepIters {
            let maxTotalStepIters = max(60, min(200_000, explicitCap))
            let passesForBudget = (maxTotalStepIters + perPassMax - 1) / perPassMax
            let maxTotalPasses = max(maxOuter + 8, passesForBudget + 4)
            return (perPassMax, maxTotalStepIters, maxTotalPasses)
        } else {
            let maxTotalStepIters = max(options.maxLBFGSIters * maxOuter, min(6000, options.maxLBFGSIters * 8))
            let maxTotalPasses = maxOuter + 8
            return (perPassMax, maxTotalStepIters, maxTotalPasses)
        }
    }

    // MARK: - Block-SPD Preconditioner Wrapper

    private final class BlockSPDPreconditioner {
        let mesh: QuadMesh2D
        let useGMGU: Bool
        let useGMGA: Bool
        let usesCoupledLDU: Bool
        let kuaPattern: SparseRectangularPattern?
        var kUA: SparseRectangularCSC?
        var cholU: SparseCholeskyFactor?
        var cholA: SparseCholeskyFactor?
        var gmgU: StructuredBlockGMG?
        var gmgA: StructuredBlockGMG?
        var usesGMG: Bool { gmgU != nil || gmgA != nil }
        var refreshCount: Int = 1
        private(set) var lastBakedALDiag: [Double]? = nil
        private(set) var lastMechAlpha: [Double]
        private(set) var lastMechSubP: [Double] = []
        private(set) var lastMechMu: Double = .nan
        var hasALDiagBaked: Bool { lastBakedALDiag != nil }

        init(
            model: PhaseFieldFracture2DModel,
            zRef: [Double],
            muRef: Double,
            undamaged: Bool,
            kind: PhaseFieldPreconditionerKind = .adaptiveBlockSPD,
            gmgMinNodes: Int? = nil,
            alphaDiagExtra: [Double]? = nil
        ) {
            self.mesh = model.mesh
            let gmgMin = gmgMinNodes ?? 16_384
            let eligible = (kind == .geometricMultigrid) && StructuredBlockGMG.isEligible(mesh: mesh, minNodes: gmgMin)
            self.useGMGU = eligible && mesh.nFreeU > 0
            self.useGMGA = eligible
            self.usesCoupledLDU = (kind == .coupledLDU) && mesh.nFreeU > 0 && !self.useGMGU && !self.useGMGA
            self.kuaPattern = self.usesCoupledLDU ? model.buildCouplingKuaPattern() : nil

            if useGMGU || useGMGA {
                let (builtU, builtA) = PhaseFieldLBFGSSolver.run2Parallel(parallel: mesh.nFree >= 8192) {
                    StructuredBlockGMG.buildDisplacement3DOFGMG(model: model, zFree: zRef, mu: muRef, undamaged: undamaged)
                } _: {
                    StructuredBlockGMG.buildAlphaGMG(model: model, zFilm: zRef, mu: muRef, undamaged: undamaged, alphaDiagExtra: alphaDiagExtra)
                }
                self.gmgU = builtU
                self.gmgA = builtA
                if builtU == nil || builtA == nil {
                    let (kU, hA) = model.assembleBlockSPDPreconditioner(zFree: zRef, mu: muRef, undamaged: undamaged, alphaDiagExtra: alphaDiagExtra)
                    if builtU == nil { self.cholU = SparseCholeskyFactor(matrix: kU) }
                    if builtA == nil { self.cholA = SparseCholeskyFactor(matrix: hA) }
                }
            } else {
                let (kU, hA) = model.assembleBlockSPDPreconditioner(
                    zFree: zRef, mu: muRef, undamaged: undamaged, alphaDiagExtra: alphaDiagExtra
                )
                let (fU, fA) = PhaseFieldLBFGSSolver.factor2Blocks(kU, hA, parallel: mesh.nFree >= 8192)
                self.cholU = fU
                self.cholA = fA
            }

            if self.usesCoupledLDU, !undamaged, let pat = self.kuaPattern {
                let built = model.assembleCouplingBlockKua(pattern: pat, zFree: zRef, mu: muRef)
                self.kUA = built.values.allSatisfy(\.isFinite) ? built : nil
                self.lastMechMu = muRef
            } else {
                self.kUA = nil
                self.lastMechMu = .nan
            }

            self.lastBakedALDiag = alphaDiagExtra
            var aRef = [Double](repeating: 0.0, count: mesh.nNodes)
            if !undamaged && zRef.count == mesh.nFree {
                for nd in 0..<mesh.nNodes {
                    aRef[nd] = min(1.0, max(0.0, zRef[mesh.alphaNodeToCoupled[nd]]))
                }
            }
            self.lastMechAlpha = aRef
        }

        func refresh(
            model: PhaseFieldFracture2DModel,
            zRef: [Double],
            muRef: Double,
            alphaDiagExtra: [Double]? = nil,
            substrateHistory: SubstratePlasticHistory? = nil
        ) {
            if useGMGU || useGMGA {
                let uFlag = self.useGMGU
                let aFlag = self.useGMGA
                let (builtU, builtA) = PhaseFieldLBFGSSolver.run2Parallel(parallel: mesh.nFree >= 8192) {
                    uFlag
                        ? StructuredBlockGMG.buildDisplacement3DOFGMG(
                            model: model, zFree: zRef, mu: muRef, undamaged: false, substrateHistory: substrateHistory
                        ) : nil
                } _: {
                    aFlag
                        ? StructuredBlockGMG.buildAlphaGMG(
                            model: model, zFilm: zRef, mu: muRef, undamaged: false, alphaDiagExtra: alphaDiagExtra
                        ) : nil
                }
                self.gmgU = builtU
                self.gmgA = builtA
                if builtU == nil || builtA == nil {
                    let (kU, hA) = model.assembleBlockSPDPreconditioner(
                        zFree: zRef, mu: muRef, undamaged: false, alphaDiagExtra: alphaDiagExtra, substrateHistory: substrateHistory
                    )
                    if builtU == nil { self.cholU = SparseCholeskyFactor(matrix: kU) }
                    if builtA == nil { self.cholA = SparseCholeskyFactor(matrix: hA) }
                }
            } else {
                let (kU, hA) = model.assembleBlockSPDPreconditioner(
                    zFree: zRef, mu: muRef, undamaged: false,
                    alphaDiagExtra: alphaDiagExtra, substrateHistory: substrateHistory
                )
                let (fU, fA) = PhaseFieldLBFGSSolver.factor2Blocks(kU, hA, parallel: mesh.nFree >= 8192)
                self.cholU = fU
                self.cholA = fA
            }
            if self.usesCoupledLDU, let pat = self.kuaPattern {
                let built = model.assembleCouplingBlockKua(pattern: pat, zFree: zRef, mu: muRef)
                self.kUA = built.values.allSatisfy(\.isFinite) ? built : nil
                self.lastMechMu = muRef
            }
            self.lastBakedALDiag = alphaDiagExtra
            for nd in 0..<mesh.nNodes {
                lastMechAlpha[nd] = min(1.0, max(0.0, zRef[mesh.alphaNodeToCoupled[nd]]))
            }
            self.lastMechSubP = substrateHistory?.p ?? []
            self.refreshCount += 1
        }

        func refreshCouplingOnly(
            model: PhaseFieldFracture2DModel,
            zRef: [Double],
            muRef: Double
        ) {
            guard usesCoupledLDU, let pat = kuaPattern else { return }
            let built = model.assembleCouplingBlockKua(pattern: pat, zFree: zRef, mu: muRef)
            self.kUA = built.values.allSatisfy(\.isFinite) ? built : nil
            self.lastMechMu = muRef
        }

        func needsCouplingRefresh(muRef: Double) -> Bool {
            guard usesCoupledLDU else { return false }
            return !lastMechMu.isFinite || abs(muRef - lastMechMu) > 0.02 * max(0.25, abs(lastMechMu))
        }

        func needsAlphaRefresh(_ alphaDiagExtra: [Double]?) -> Bool {
            PhaseFieldLBFGSSolver.alphaDiagWeightsDiffer(lastBakedALDiag, alphaDiagExtra)
        }

        func needsMechanicalRefresh(
            zRef: [Double],
            substrateHistory: SubstratePlasticHistory?,
            alphaThreshold: Double = 0.08,
            plasticThreshold: Double = 1e-3
        ) -> Bool {
            let effAlphaThresh = usesCoupledLDU ? min(alphaThreshold, 0.05) : alphaThreshold
            for nd in 0..<mesh.nNodes {
                let a = min(1.0, max(0.0, zRef[mesh.alphaNodeToCoupled[nd]]))
                if abs(a - lastMechAlpha[nd]) > effAlphaThresh { return true }
            }
            if let sh = substrateHistory {
                if PhaseFieldLBFGSSolver.maxPlasticHistoryDelta(current: sh.p, previous: lastMechSubP) > plasticThreshold {
                    return true
                }
            }
            return false
        }

        func refreshAlphaOnly(
            model: PhaseFieldFracture2DModel,
            zRef: [Double],
            muRef: Double,
            alphaDiagExtra: [Double]? = nil
        ) {
            if useGMGA, let gA = StructuredBlockGMG.buildAlphaGMG(
                model: model, zFilm: zRef, mu: muRef, undamaged: false, alphaDiagExtra: alphaDiagExtra
            ) {
                self.gmgA = gA
            } else {
                let hA = model.assembleDamagePreconditionerOnly(
                    zFree: zRef, mu: muRef, undamaged: false, alphaDiagExtra: alphaDiagExtra
                )
                self.cholA = SparseCholeskyFactor(matrix: hA)
            }
            self.lastBakedALDiag = alphaDiagExtra
        }

        private func mapCholeskyBlocks(_ v: [Double], _ fn: @Sendable (SparseCholeskyFactor, [Double]) -> [Double]) -> [Double] {
            let nU = mesh.nFreeU
            let nA = mesh.nNodes
            var bUMut = [Double](repeating: 0.0, count: nU)
            for iu in 0..<nU { bUMut[iu] = v[mesh.uSubToCoupled[iu]] }
            var bAMut = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA { bAMut[nd] = v[mesh.alphaNodeToCoupled[nd]] }
            let bU = bUMut
            let bA = bAMut

            let cU = cholU!
            let cA = cholA!
            let (yU, yA) = PhaseFieldLBFGSSolver.run2Parallel(parallel: mesh.nFree >= 16384) {
                fn(cU, bU)
            } _: {
                fn(cA, bA)
            }

            var out = [Double](repeating: 0.0, count: mesh.nFree)
            for iu in 0..<nU { out[mesh.uSubToCoupled[iu]] = yU[iu] }
            for nd in 0..<nA { out[mesh.alphaNodeToCoupled[nd]] = yA[nd] }
            return out
        }

        /// Apply `x = P^(-1) * b` using cached Cholesky factors (block-diagonal or exact Block-LDU) or O(N) GMG V-cycles.
        func applyInverse(_ b: [Double]) -> [Double] {
            if !usesGMG {
                if usesCoupledLDU, let kua = kUA, let cU = cholU, let cA = cholA {
                    let nU = mesh.nFreeU
                    let nA = mesh.nNodes
                    var bU = [Double](repeating: 0.0, count: nU)
                    for iu in 0..<nU { bU[iu] = b[mesh.uSubToCoupled[iu]] }
                    var rA = [Double](repeating: 0.0, count: nA)
                    for nd in 0..<nA { rA[nd] = b[mesh.alphaNodeToCoupled[nd]] }

                    let u0 = cU.solve(bU)
                    let kAuU = kua.transposeMatVec(u0)
                    for nd in 0..<nA { rA[nd] -= kAuU[nd] }
                    let xA = cA.solve(rA)
                    let corrU = cU.solve(kua.matVec(xA))

                    var out = [Double](repeating: 0.0, count: mesh.nFree)
                    for iu in 0..<nU { out[mesh.uSubToCoupled[iu]] = u0[iu] - corrU[iu] }
                    for nd in 0..<nA { out[mesh.alphaNodeToCoupled[nd]] = xA[nd] }
                    return out
                }
                return mapCholeskyBlocks(b) { $0.solve($1) }
            }
            let nU = mesh.nFreeU
            let nA = mesh.nNodes
            var bUMut = [Double](repeating: 0.0, count: nU)
            for iu in 0..<nU { bUMut[iu] = b[mesh.uSubToCoupled[iu]] }
            var bAMut = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA { bAMut[nd] = b[mesh.alphaNodeToCoupled[nd]] }
            let bU = bUMut
            let bA = bAMut

            let gu = gmgU, ga = gmgA, cu = cholU, ca = cholA
            let (yU, yA) = PhaseFieldLBFGSSolver.run2Parallel(parallel: mesh.nFree >= 16384) {
                if let gu { return gu.solve(bU) }
                return cu!.solve(bU)
            } _: {
                if let ga { return ga.solve(bA) }
                return ca!.solve(bA)
            }

            var out = [Double](repeating: 0.0, count: mesh.nFree)
            for iu in 0..<nU { out[mesh.uSubToCoupled[iu]] = yU[iu] }
            for nd in 0..<nA { out[mesh.alphaNodeToCoupled[nd]] = yA[nd] }
            return out
        }

        func preconditionedNorm(_ v: [Double]) -> Double {
            if usesGMG {
                let pv = applyInverse(v)
                return sqrt(max(0.0, PhaseFieldLBFGSSolver.dot(v, pv)))
            }
            let gz = applyHalfInverse(v)
            return sqrt(max(0.0, PhaseFieldLBFGSSolver.dot(gz, gz)))
        }

        /// MTM Cholesky half-factor gradient map `g_z = M^(-1) g_x` where `P = M M^T`.
        func applyHalfInverse(_ g: [Double]) -> [Double] {
            if usesCoupledLDU, let kua = kUA, !usesGMG, let cU = cholU, let cA = cholA {
                let nU = mesh.nFreeU
                let nA = mesh.nNodes
                var bU = [Double](repeating: 0.0, count: nU)
                for iu in 0..<nU { bU[iu] = g[mesh.uSubToCoupled[iu]] }
                var rA = [Double](repeating: 0.0, count: nA)
                for nd in 0..<nA { rA[nd] = g[mesh.alphaNodeToCoupled[nd]] }

                let yU = cU.applyHalfInverse(bU)
                let uSol = cU.applyHalfInverseTranspose(yU)
                let kAuU = kua.transposeMatVec(uSol)
                for nd in 0..<nA { rA[nd] -= kAuU[nd] }
                let yA = cA.applyHalfInverse(rA)

                var out = [Double](repeating: 0.0, count: mesh.nFree)
                for iu in 0..<nU { out[mesh.uSubToCoupled[iu]] = yU[iu] }
                for nd in 0..<nA { out[mesh.alphaNodeToCoupled[nd]] = yA[nd] }
                return out
            }
            return mapCholeskyBlocks(g) { $0.applyHalfInverse($1) }
        }

        /// MTM Cholesky half-factor displacement map `dx = M^(-T) z` (exact adjoint of `applyHalfInverse`).
        func applyHalfInverseTranspose(_ z: [Double]) -> [Double] {
            if usesCoupledLDU, let kua = kUA, !usesGMG, let cU = cholU, let cA = cholA {
                let nU = mesh.nFreeU
                let nA = mesh.nNodes
                var tmpU = [Double](repeating: 0.0, count: nU)
                for iu in 0..<nU { tmpU[iu] = z[mesh.uSubToCoupled[iu]] }
                var bA = [Double](repeating: 0.0, count: nA)
                for nd in 0..<nA { bA[nd] = z[mesh.alphaNodeToCoupled[nd]] }

                let dxA = cA.applyHalfInverseTranspose(bA)
                let wU = cU.applyHalfInverse(kua.matVec(dxA))
                for iu in 0..<nU { tmpU[iu] -= wU[iu] }
                let dxU = cU.applyHalfInverseTranspose(tmpU)

                var out = [Double](repeating: 0.0, count: mesh.nFree)
                for iu in 0..<nU { out[mesh.uSubToCoupled[iu]] = dxU[iu] }
                for nd in 0..<nA { out[mesh.alphaNodeToCoupled[nd]] = dxA[nd] }
                return out
            }
            return mapCholeskyBlocks(z) { $0.applyHalfInverseTranspose($1) }
        }
    }

    internal static func run2Parallel<A: Sendable, B: Sendable>(
        parallel: Bool,
        _ task0: @Sendable () -> A,
        _ task1: @Sendable () -> B
    ) -> (A, B) {
        if !parallel { return (task0(), task1()) }
        let p0 = UnsafeMutablePointer<A?>.allocate(capacity: 1)
        let p1 = UnsafeMutablePointer<B?>.allocate(capacity: 1)
        p0.initialize(to: nil)
        p1.initialize(to: nil)
        defer { p0.deinitialize(count: 1); p0.deallocate(); p1.deinitialize(count: 1); p1.deallocate() }
        nonisolated(unsafe) let u0 = p0
        nonisolated(unsafe) let u1 = p1
        DispatchQueue.concurrentPerform(iterations: 2) { idx in
            if idx == 0 { u0.pointee = task0() } else { u1.pointee = task1() }
        }
        return (p0.pointee!, p1.pointee!)
    }

    private static func run3Parallel<A: Sendable, B: Sendable, C: Sendable>(
        parallel: Bool,
        _ task0: @Sendable () -> A,
        _ task1: @Sendable () -> B,
        _ task2: @Sendable () -> C
    ) -> (A, B, C) {
        if !parallel { return (task0(), task1(), task2()) }
        let p0 = UnsafeMutablePointer<A?>.allocate(capacity: 1)
        let p1 = UnsafeMutablePointer<B?>.allocate(capacity: 1)
        let p2 = UnsafeMutablePointer<C?>.allocate(capacity: 1)
        p0.initialize(to: nil); p1.initialize(to: nil); p2.initialize(to: nil)
        defer {
            p0.deinitialize(count: 1); p0.deallocate()
            p1.deinitialize(count: 1); p1.deallocate()
            p2.deinitialize(count: 1); p2.deallocate()
        }
        nonisolated(unsafe) let u0 = p0
        nonisolated(unsafe) let u1 = p1
        nonisolated(unsafe) let u2 = p2
        DispatchQueue.concurrentPerform(iterations: 3) { idx in
            switch idx {
            case 0: u0.pointee = task0()
            case 1: u1.pointee = task1()
            default: u2.pointee = task2()
            }
        }
        return (p0.pointee!, p1.pointee!, p2.pointee!)
    }

    private static func factor2Blocks(
        _ m0: SparseSymmetricCSC,
        _ m1: SparseSymmetricCSC,
        parallel: Bool
    ) -> (SparseCholeskyFactor, SparseCholeskyFactor) {
        run2Parallel(parallel: parallel) {
            SparseCholeskyFactor(matrix: m0)
        } _: {
            SparseCholeskyFactor(matrix: m1)
        }
    }

    private static func factor3Blocks(
        _ m0: SparseSymmetricCSC,
        _ m1: SparseSymmetricCSC,
        _ m2: SparseSymmetricCSC,
        parallel: Bool
    ) -> (SparseCholeskyFactor, SparseCholeskyFactor, SparseCholeskyFactor) {
        run3Parallel(parallel: parallel) {
            SparseCholeskyFactor(matrix: m0)
        } _: {
            SparseCholeskyFactor(matrix: m1)
        } _: {
            SparseCholeskyFactor(matrix: m2)
        }
    }

    private static func apply2Blocks(
        _ c0: SparseCholeskyFactor,
        _ b0: [Double],
        _ c1: SparseCholeskyFactor,
        _ b1: [Double],
        parallel: Bool,
        _ fn: @Sendable (SparseCholeskyFactor, [Double]) -> [Double]
    ) -> ([Double], [Double]) {
        run2Parallel(parallel: parallel) { fn(c0, b0) } _: { fn(c1, b1) }
    }

    private static func apply3Blocks(
        _ c0: SparseCholeskyFactor,
        _ b0: [Double],
        _ c1: SparseCholeskyFactor,
        _ b1: [Double],
        _ c2: SparseCholeskyFactor,
        _ b2: [Double],
        parallel: Bool,
        _ fn: @Sendable (SparseCholeskyFactor, [Double]) -> [Double]
    ) -> ([Double], [Double], [Double]) {
        run3Parallel(parallel: parallel) { fn(c0, b0) } _: { fn(c1, b1) } _: { fn(c2, b2) }
    }

    private static func alphaDiagWeightsDiffer(_ a: [Double]?, _ b: [Double]?) -> Bool {
        if a == nil && b == nil { return false }
        let n = max(a?.count ?? 0, b?.count ?? 0)
        for i in 0..<n {
            let va = (a != nil && i < a!.count) ? a![i] : 0.0
            let vb = (b != nil && i < b!.count) ? b![i] : 0.0
            if abs(va - vb) > 1e-12 * (1.0 + max(va, vb)) { return true }
        }
        return false
    }

    private static func maxPlasticHistoryDelta(current: [Double], previous: [Double]) -> Double {
        if previous.count != current.count {
            var m = 0.0
            for v in current where v > m { m = v }
            return m
        }
        var maxD = 0.0
        for i in 0..<current.count {
            let d = abs(current[i] - previous[i])
            if d > maxD { maxD = d }
        }
        return maxD
    }

    /// Initialize AL dual multipliers `(lamLo, lamHi)` directly from the KKT complementarity
    /// conditions on the unpenalized gradient `g = dE/dz` at `(zInit, mu)`.
    @discardableResult
    private static func warmStartALMultipliers(
        mesh: QuadMesh2D,
        z: [Double],
        gradient: [Double],
        alphaLower: [Double],
        lamLo: inout [Double],
        lamHi: inout [Double]
    ) -> Bool {
        var anyActive = false
        for nd in 0..<mesh.nNodes {
            let da = mesh.alphaNodeToCoupled[nd]
            let a = z[da]
            let wNd = max(1e-18, mesh.nodalAreaWeights[nd])
            let lLo = (a <= alphaLower[nd] + 1e-12) ? max(0.0, gradient[da] / wNd) : 0.0
            let lHi = (a >= 1.0 - 1e-12) ? max(0.0, -gradient[da] / wNd) : 0.0
            lamLo[nd] = lLo
            lamHi[nd] = lHi
            if lLo > 0.0 || lHi > 0.0 { anyActive = true }
        }
        return anyActive
    }

    /// Exact primal-dual complementarity residual max_nd max(|max(0, aLo - a + lamLo/gamma) - lamLo/gamma|,
    /// |max(0, a - 1 + lamHi/gamma) - lamHi/gamma|), catching both bound violations and stale positive multipliers.
    private static func computeALPrimalDualError(
        mesh: QuadMesh2D,
        z: [Double],
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        gamma: Double
    ) -> Double {
        let invGamma = 1.0 / max(1e-18, gamma)
        var maxErr = 0.0
        for nd in 0..<mesh.nNodes {
            let aVal = z[mesh.alphaNodeToCoupled[nd]]
            let lLo = lamLo[nd] * invGamma
            let lHi = lamHi[nd] * invGamma
            let errLo = abs(max(0.0, alphaLower[nd] - aVal + lLo) - lLo)
            let errHi = abs(max(0.0, aVal - 1.0 + lHi) - lHi)
            if errLo > maxErr { maxErr = errLo }
            if errHi > maxErr { maxErr = errHi }
        }
        return maxErr
    }

    /// Exact projection onto [alphaLower, 1] with active-set KKT snap for tiny positive AL complementarity
    /// offsets within `snapTol` where the true physical gradient opposes drift from the bound.
    private static func projectAndSnapALBounds(
        mesh: QuadMesh2D,
        z: inout [Double],
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        lastGradient: [Double]?,
        snapTol: Double
    ) {
        let gradOK = (lastGradient?.count == z.count)
        for nd in 0..<mesh.nNodes {
            let da = mesh.alphaNodeToCoupled[nd]
            var a = min(1.0, max(alphaLower[nd], z[da]))
            if gradOK, let g = lastGradient {
                if lamLo[nd] > 0.0 && a <= alphaLower[nd] + snapTol && g[da] > 0.0 {
                    a = alphaLower[nd]
                } else if lamHi[nd] > 0.0 && a >= 1.0 - snapTol && g[da] < 0.0 {
                    a = 1.0
                }
            }
            z[da] = a
        }
    }

    // MARK: - Deterministic Reproducible Noise (SplitMix64)

    private static func makeZeroMeanNoise(count: Int, seed: UInt64, areaWeights: [Double]) -> [Double] {
        guard count > 0 else { return [] }
        var state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
        var arr = [Double](repeating: 0.0, count: count)
        for i in 0..<count {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z = z ^ (z >> 31)
            let u = Double(z >> 11) * (1.0 / Double(1 << 53)) // in [0, 1)
            arr[i] = 2.0 * u - 1.0 // in [-1, 1)
        }
        let mean: Double
        if areaWeights.count == count {
            var weighted = 0.0
            for i in 0..<count { weighted += arr[i] * areaWeights[i] }
            mean = weighted
        } else {
            mean = arr.reduce(0.0, +) / Double(count)
        }
        for i in 0..<count { arr[i] -= mean }
        return arr
    }

    // MARK: - Augmented Lagrangian Objective + Gradient

    private static func applyALBounds(
        mesh: QuadMesh2D,
        z: [Double],
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        gamma: Double,
        alVal: inout Double,
        grad: inout [Double]
    ) {
        let inv2Gamma = 0.5 / gamma
        for nd in 0..<mesh.nNodes {
            let da = mesh.alphaNodeToCoupled[nd]
            let aVal = z[da]
            let w = mesh.nodalAreaWeights[nd]

            // Lower bound: alpha >= alphaLower[nd]
            let lLo = lamLo[nd]
            let effLo = lLo + gamma * (alphaLower[nd] - aVal)
            if effLo > 0.0 {
                alVal += (w * inv2Gamma) * (effLo * effLo - lLo * lLo)
                grad[da] -= w * effLo
            } else if lLo > 0.0 {
                alVal -= (w * inv2Gamma) * (lLo * lLo)
            }

            // Upper bound: alpha <= 1.0
            let lHi = lamHi[nd]
            let effHi = lHi + gamma * (aVal - 1.0)
            if effHi > 0.0 {
                alVal += (w * inv2Gamma) * (effHi * effHi - lHi * lHi)
                grad[da] += w * effHi
            } else if lHi > 0.0 {
                alVal -= (w * inv2Gamma) * (lHi * lHi)
            }
        }
    }

    /// Compute the scalar Augmented Lagrangian energy without re-evaluating the FEM gradient.
    private static func computeALScalarEnergy(
        mesh: QuadMesh2D,
        z: [Double],
        baseEnergy: Double,
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        gamma: Double
    ) -> Double {
        let inv2Gamma = 0.5 / gamma
        var alVal = baseEnergy
        for nd in 0..<mesh.nNodes {
            let aVal = z[mesh.alphaNodeToCoupled[nd]]
            let w = mesh.nodalAreaWeights[nd]
            let lLo = lamLo[nd]
            let effLo = lLo + gamma * (alphaLower[nd] - aVal)
            if effLo > 0.0 {
                alVal += (w * inv2Gamma) * (effLo * effLo - lLo * lLo)
            } else if lLo > 0.0 {
                alVal -= (w * inv2Gamma) * (lLo * lLo)
            }
            let lHi = lamHi[nd]
            let effHi = lHi + gamma * (aVal - 1.0)
            if effHi > 0.0 {
                alVal += (w * inv2Gamma) * (effHi * effHi - lHi * lHi)
            } else if lHi > 0.0 {
                alVal -= (w * inv2Gamma) * (lHi * lHi)
            }
        }
        return alVal
    }

    private static func computeMaxBoundViolation(mesh: QuadMesh2D, z: [Double], alphaLower: [Double]) -> Double {
        var maxViol = 0.0
        for nd in 0..<mesh.nNodes {
            let aVal = z[mesh.alphaNodeToCoupled[nd]]
            let vLo = max(0.0, alphaLower[nd] - aVal)
            let vHi = max(0.0, aVal - 1.0)
            if vLo > maxViol { maxViol = vLo }
            if vHi > maxViol { maxViol = vHi }
        }
        return maxViol
    }

    private static func snapshotNodalAlpha(mesh: QuadMesh2D, z: [Double]) -> [Double] {
        var out = [Double](repeating: 0.0, count: mesh.nNodes)
        for nd in 0..<mesh.nNodes {
            out[nd] = z[mesh.alphaNodeToCoupled[nd]]
        }
        return out
    }

    private static func maxNodalAlphaShift(mesh: QuadMesh2D, z: [Double], ref: [Double]) -> Double {
        var maxShift = 0.0
        for nd in 0..<mesh.nNodes {
            let sh = abs(z[mesh.alphaNodeToCoupled[nd]] - ref[nd])
            if sh > maxShift { maxShift = sh }
        }
        return maxShift
    }

    private static func evalAugmentedLagrangian(
        model: PhaseFieldFracture2DModel,
        z: [Double],
        mu: Double,
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        gamma: Double,
        substrateHistory: SubstratePlasticHistory? = nil,
        computeDiagnostics: Bool = false,
        useGPU: Bool = false,
        gpuMinElements: Int = MetalComputeSupport.defaultMinElements
    ) -> (valid: Bool, alEnergy: Double, grad: [Double], baseEval: PhaseFieldFracture2DModel.GradientEval) {
        let base = model.evalEnergyAndGradient(
            zFree: z, mu: mu, substrateHistory: substrateHistory, computeDiagnostics: computeDiagnostics,
            useGPU: useGPU, gpuMinElements: gpuMinElements
        )
        guard base.valid else {
            return (false, .nan, [], base)
        }
        var grad = base.gradient
        var alVal = base.energy
        applyALBounds(
            mesh: model.mesh, z: z, alphaLower: alphaLower,
            lamLo: lamLo, lamHi: lamHi, gamma: gamma, alVal: &alVal, grad: &grad
        )
        return (true, alVal, grad, base)
    }

    @inline(__always)
    private static func dot(_ a: [Double], _ b: [Double]) -> Double {
        var res = 0.0
        vDSP_dotprD(a, 1, b, 1, &res, vDSP_Length(a.count))
        return res
    }

    // MARK: - Inner Preconditioned L-BFGS Minimizer (H_0 = gamma * P^(-1))

    private struct LBFGSResult {
        var z: [Double]
        var baseEval: PhaseFieldFracture2DModel.GradientEval
        var iters: Int
        var funcEvals: Int
        var precondNorm: Double
    }

    private static func minimizePreconditionedLBFGS(
        model: PhaseFieldFracture2DModel,
        zInit: [Double],
        mu: Double,
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        gammaAL: Double,
        precond: BlockSPDPreconditioner,
        allowAdaptiveRefresh: Bool,
        historyM: Int,
        maxIters: Int,
        gradTol: Double,
        substrateHistory: SubstratePlasticHistory? = nil,
        loadStep: Int = 0,
        outerPass: Int = 0,
        innerIterOffset: Int = 0,
        trace: InnerTraceCollector? = nil,
        useGPU: Bool = false,
        gpuMinElements: Int = MetalComputeSupport.defaultMinElements
    ) -> LBFGSResult {
        let n = model.mesh.nFree
        let mCap = max(3, min(60, historyM))
        var z = zInit
        var ev = evalAugmentedLagrangian(
            model: model, z: z, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL,
            substrateHistory: substrateHistory, computeDiagnostics: (trace?.isActive == true),
            useGPU: useGPU, gpuMinElements: gpuMinElements
        )
        var fEvals = 1
        guard ev.valid else {
            return LBFGSResult(z: z, baseEval: ev.baseEval, iters: 0, funcEvals: fEvals, precondNorm: .nan)
        }

        // L-BFGS ring buffers (storing s, y, rho = 1/(s^T y), and yPy = y^T P^(-1) y for BB scaling)
        var sList: [[Double]] = []
        var yList: [[Double]] = []
        var rhoList: [Double] = []
        var yPyList: [Double] = []
        sList.reserveCapacity(mCap)
        yList.reserveCapacity(mCap)
        rhoList.reserveCapacity(mCap)
        yPyList.reserveCapacity(mCap)

        var pg = precond.applyInverse(ev.grad)
        var gNormP = sqrt(max(0.0, dot(ev.grad, pg)))
        var iters = 0
        var itersSinceRefresh = 0
        var lastRefreshAlpha = [Double](repeating: 0.0, count: model.mesh.nNodes)
        for nd in 0..<model.mesh.nNodes { lastRefreshAlpha[nd] = z[model.mesh.alphaNodeToCoupled[nd]] }

        trace?.recordStep(
            model: model,
            loadStep: loadStep,
            mu: mu,
            outerPass: outerPass,
            innerIter: innerIterOffset,
            funcEvals: (trace?.totalFEvalsCount ?? 0) + fEvals,
            energy: ev.baseEval.energy,
            alEnergy: ev.alEnergy,
            gradNorm: gNormP,
            gammaAL: gammaAL,
            z: z,
            alphaLower: alphaLower,
            substrateHistory: substrateHistory,
            intactStress11: ev.baseEval.intactStress11,
            intactStress22: ev.baseEval.intactStress22,
            intactVonMises: ev.baseEval.intactVonMises,
            intactStress11Std: ev.baseEval.intactStress11Std,
            intactStress22Std: ev.baseEval.intactStress22Std,
            intactVonMisesStd: ev.baseEval.intactVonMisesStd,
            intactAreaFraction: ev.baseEval.intactAreaFraction,
            forceFrame: false
        )

        while iters < maxIters && gNormP > gradTol {
            if Task.isCancelled { break }

            // Preconditioned L-BFGS two-loop recursion with H_0 = bbScale * P^(-1)
            let kHist = sList.count
            var q = ev.grad
            var alphas = [Double](repeating: 0.0, count: kHist)
            for i in stride(from: kHist - 1, through: 0, by: -1) {
                let ai = rhoList[i] * dot(sList[i], q)
                alphas[i] = ai
                let yi = yList[i]
                var negAi = -ai
                vDSP_vsmaD(yi, 1, &negAi, q, 1, &q, 1, vDSP_Length(n))
            }

            var r = precond.applyInverse(q)
            if kHist > 0 {
                let lastSy = 1.0 / rhoList[kHist - 1]
                let lastYPy = yPyList[kHist - 1]
                if lastYPy > 0.0 && lastYPy.isFinite && lastSy > 0.0 {
                    var bb = min(1e3, max(1e-3, lastSy / lastYPy))
                    vDSP_vsmulD(r, 1, &bb, &r, 1, vDSP_Length(n))
                }
            }

            for i in 0..<kHist {
                let beta = rhoList[i] * dot(yList[i], r)
                var diff = alphas[i] - beta
                vDSP_vsmaD(sList[i], 1, &diff, r, 1, &r, 1, vDSP_Length(n))
            }

            // Search direction d = -r; verify strict descent g^T d < 0
            var d = [Double](repeating: 0.0, count: n)
            var negOne = -1.0
            vDSP_vsmulD(r, 1, &negOne, &d, 1, vDSP_Length(n))
            var gDotD = dot(ev.grad, d)
            if !(gDotD < 0.0) || !gDotD.isFinite {
                // Reset history and fall back to preconditioned steepest descent -P^(-1) g
                sList.removeAll(keepingCapacity: true)
                yList.removeAll(keepingCapacity: true)
                rhoList.removeAll(keepingCapacity: true)
                yPyList.removeAll(keepingCapacity: true)
                vDSP_vsmulD(pg, 1, &negOne, &d, 1, vDSP_Length(n))
                gDotD = dot(ev.grad, d)
                if !(gDotD < 0.0) || !gDotD.isFinite { break }
            }

            // Armijo backtracking line search (unit step tau = 1.0 tried first!)
            let c1 = 1e-4
            var tau = 1.0
            var zNext = [Double](repeating: 0.0, count: n)
            var evNext = ev
            var accepted = false

            for _ in 0..<26 {
                vDSP_vsmaD(d, 1, &tau, z, 1, &zNext, 1, vDSP_Length(n))
                let cand = evalAugmentedLagrangian(
                    model: model, z: zNext, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL,
                    substrateHistory: substrateHistory, computeDiagnostics: (trace?.isActive == true),
                    useGPU: useGPU, gpuMinElements: gpuMinElements
                )
                fEvals += 1
                if cand.valid && cand.alEnergy <= ev.alEnergy + c1 * tau * gDotD + 1e-13 * max(abs(ev.alEnergy), abs(ev.baseEval.energy)) {
                    evNext = cand
                    accepted = true
                    break
                }
                tau *= 0.5
            }

            if !accepted {
                // If quasi-Newton step failed line search, first drop L-BFGS history and retry preconditioned steepest descent -pg
                if !sList.isEmpty {
                    sList.removeAll(keepingCapacity: true)
                    yList.removeAll(keepingCapacity: true)
                    rhoList.removeAll(keepingCapacity: true)
                    yPyList.removeAll(keepingCapacity: true)
                    continue
                }
                // If steepest descent also stalls with adaptive preconditioning, refresh SPD Hessian once and retry
                if allowAdaptiveRefresh && itersSinceRefresh >= 4 {
                    let alDiag = buildALDiagWeights(model: model, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL)
                    precond.refresh(model: model, zRef: z, muRef: mu, alphaDiagExtra: alDiag, substrateHistory: substrateHistory)
                    for nd in 0..<model.mesh.nNodes { lastRefreshAlpha[nd] = z[model.mesh.alphaNodeToCoupled[nd]] }
                    pg = precond.applyInverse(ev.grad)
                    gNormP = sqrt(max(0.0, dot(ev.grad, pg)))
                    itersSinceRefresh = 0
                    continue
                }
                break
            }

            // Compute secant pair (s, y)
            var sVec = [Double](repeating: 0.0, count: n)
            var yVec = [Double](repeating: 0.0, count: n)
            vDSP_vsubD(z, 1, zNext, 1, &sVec, 1, vDSP_Length(n))
            vDSP_vsubD(ev.grad, 1, evNext.grad, 1, &yVec, 1, vDSP_Length(n))

            let sy = dot(sVec, yVec)
            let ss = dot(sVec, sVec)
            let yy = dot(yVec, yVec)

            z = zNext
            ev = evNext
            iters += 1
            itersSinceRefresh += 1

            // Adaptive block-SPD / Block-LDU refresh during violent snap-through crack propagation
            var didRefresh = false
            let minRefreshIters = precond.usesCoupledLDU ? 40 : 60
            let shiftRefreshThresh = precond.usesCoupledLDU ? 0.05 : 0.15
            let maxRefreshIters = precond.usesCoupledLDU ? 120 : 180
            if allowAdaptiveRefresh && itersSinceRefresh >= minRefreshIters {
                let maxShift = maxNodalAlphaShift(mesh: model.mesh, z: z, ref: lastRefreshAlpha)
                if maxShift > shiftRefreshThresh || itersSinceRefresh >= maxRefreshIters {
                    let alDiag = buildALDiagWeights(model: model, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL)
                    precond.refresh(model: model, zRef: z, muRef: mu, alphaDiagExtra: alDiag, substrateHistory: substrateHistory)
                    sList.removeAll(keepingCapacity: true)
                    yList.removeAll(keepingCapacity: true)
                    rhoList.removeAll(keepingCapacity: true)
                    yPyList.removeAll(keepingCapacity: true)
                    for nd in 0..<model.mesh.nNodes { lastRefreshAlpha[nd] = z[model.mesh.alphaNodeToCoupled[nd]] }
                    itersSinceRefresh = 0
                    didRefresh = true
                }
            }

            if !didRefresh && ss > 0.0 && yy > 0.0 && sy > 1e-13 * sqrt(ss) * sqrt(yy) {
                let pY = precond.applyInverse(yVec)
                let yPy = dot(yVec, pY)
                if yPy > 0.0 && yPy.isFinite {
                    if sList.count == mCap {
                        sList.removeFirst()
                        yList.removeFirst()
                        rhoList.removeFirst()
                        yPyList.removeFirst()
                    }
                    sList.append(sVec)
                    yList.append(yVec)
                    rhoList.append(1.0 / sy)
                    yPyList.append(yPy)
                }
            }

            pg = precond.applyInverse(ev.grad)
            gNormP = sqrt(max(0.0, dot(ev.grad, pg)))
            trace?.recordStep(
                model: model,
                loadStep: loadStep,
                mu: mu,
                outerPass: outerPass,
                innerIter: innerIterOffset + iters,
                funcEvals: (trace?.totalFEvalsCount ?? 0) + fEvals,
                energy: ev.baseEval.energy,
                alEnergy: ev.alEnergy,
                gradNorm: gNormP,
                gammaAL: gammaAL,
                z: z,
                alphaLower: alphaLower,
                substrateHistory: substrateHistory,
                intactStress11: ev.baseEval.intactStress11,
                intactStress22: ev.baseEval.intactStress22,
                intactVonMises: ev.baseEval.intactVonMises,
                intactStress11Std: ev.baseEval.intactStress11Std,
                intactStress22Std: ev.baseEval.intactStress22Std,
                intactVonMisesStd: ev.baseEval.intactVonMisesStd,
                intactAreaFraction: ev.baseEval.intactAreaFraction,
                forceFrame: (gNormP <= gradTol || iters >= maxIters)
            )
        }

        return LBFGSResult(z: z, baseEval: ev.baseEval, iters: iters, funcEvals: fEvals, precondNorm: gNormP)
    }

    private final class WolfeCallbackContext {
        let model: PhaseFieldFracture2DModel
        let mu: Double
        let alphaLower: [Double]
        let lamLo: [Double]
        let lamHi: [Double]
        let gammaAL: Double
        let precond: BlockSPDPreconditioner
        let substrateHistory: SubstratePlasticHistory?
        var x0: [Double]
        let loadStep: Int
        let outerPass: Int
        let trace: InnerTraceCollector?
        let baseFEvalCount: Int
        let useGPU: Bool
        let gpuMinElements: Int
        var runIter: Int = 0
        var runFEvals: Int = 0
        var lastEvalZ: [Double] = []
        var lastEvalX: [Double] = []
        var lastEvalEnergy: Double = .nan
        var lastEvalAlEnergy: Double = .nan
        var lastEvalNormP: Double = .nan
        var lastEvalIntactS11: Double = .nan
        var lastEvalIntactS22: Double = .nan
        var lastEvalIntactVM: Double = .nan
        var lastEvalIntactS11Std: Double = .nan
        var lastEvalIntactS22Std: Double = .nan
        var lastEvalIntactVMStd: Double = .nan
        var lastEvalIntactFrac: Double = .nan

        init(
            model: PhaseFieldFracture2DModel,
            mu: Double,
            alphaLower: [Double],
            lamLo: [Double],
            lamHi: [Double],
            gammaAL: Double,
            precond: BlockSPDPreconditioner,
            substrateHistory: SubstratePlasticHistory?,
            x0: [Double],
            loadStep: Int,
            outerPass: Int,
            trace: InnerTraceCollector?,
            baseFEvalCount: Int,
            useGPU: Bool,
            gpuMinElements: Int
        ) {
            self.model = model
            self.mu = mu
            self.alphaLower = alphaLower
            self.lamLo = lamLo
            self.lamHi = lamHi
            self.gammaAL = gammaAL
            self.precond = precond
            self.substrateHistory = substrateHistory
            self.x0 = x0
            self.loadStep = loadStep
            self.outerPass = outerPass
            self.trace = trace
            self.baseFEvalCount = baseFEvalCount
            self.useGPU = useGPU
            self.gpuMinElements = gpuMinElements
        }
    }

    /// Wolfe L-BFGS in exact MTM Cholesky-scaled coordinates `x = x0 + M^(-T) z`, `grad_z = M^(-1) grad_x`,
    /// with automatic MTM stall-restart and adaptive SPD preconditioner refresh.
    private static func minimizeWolfeMTM(
        model: PhaseFieldFracture2DModel,
        zInit: [Double],
        mu: Double,
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        gammaAL: Double,
        precond: BlockSPDPreconditioner,
        allowAdaptiveRefresh: Bool,
        historyM: Int,
        maxIters: Int,
        gradTol: Double,
        substrateHistory: SubstratePlasticHistory? = nil,
        loadStep: Int = 0,
        outerPass: Int = 0,
        innerIterOffset: Int = 0,
        trace: InnerTraceCollector? = nil,
        useGPU: Bool = false,
        gpuMinElements: Int = MetalComputeSupport.defaultMinElements
    ) -> LBFGSResult {
        let n = model.mesh.nFree
        var xCur = zInit
        let ev0 = evalAugmentedLagrangian(
            model: model, z: xCur, mu: mu,
            alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL,
            substrateHistory: substrateHistory, computeDiagnostics: false,
            useGPU: useGPU, gpuMinElements: gpuMinElements
        )
        var totalIters = 0
        var totalFEvals = 1
        guard ev0.valid else {
            return LBFGSResult(z: xCur, baseEval: ev0.baseEval, iters: 0, funcEvals: totalFEvals, precondNorm: .nan)
        }
        var lastBase = ev0.baseEval
        let gz0 = precond.applyHalfInverse(ev0.grad)
        var lastNormP = sqrt(max(0.0, dot(gz0, gz0)))
        if lastNormP <= gradTol {
            return LBFGSResult(z: xCur, baseEval: lastBase, iters: 0, funcEvals: totalFEvals, precondNorm: lastNormP)
        }

        var prevRunAlEnergy = ev0.alEnergy
        var lastRefreshAlpha = snapshotNodalAlpha(mesh: model.mesh, z: xCur)
        var itersRemaining = max(1, maxIters)
        var refreshesUsed = 0
        let maxRefreshes = allowAdaptiveRefresh ? (precond.usesCoupledLDU ? 8 : 6) : 1

        let cCallback: vc_wolfe_fg_callback = { zPtr, nCount, outF, outG, shouldStop, rawCtx in
            guard let zPtr, let outF, let outG, let shouldStop, let rawCtx else { return }
            let ctx = Unmanaged<WolfeCallbackContext>.fromOpaque(rawCtx).takeUnretainedValue()
            let nInt = Int(nCount)
            var zArr = [Double](repeating: 0.0, count: nInt)
            for i in 0..<nInt { zArr[i] = zPtr[i] }

            // Map transformed coordinates z -> physical x = x0 + M^(-T) z
            let dx = ctx.precond.applyHalfInverseTranspose(zArr)
            var xArr = [Double](repeating: 0.0, count: nInt)
            vDSP_vaddD(ctx.x0, 1, dx, 1, &xArr, 1, vDSP_Length(nInt))

            let ev = PhaseFieldLBFGSSolver.evalAugmentedLagrangian(
                model: ctx.model,
                z: xArr,
                mu: ctx.mu,
                alphaLower: ctx.alphaLower,
                lamLo: ctx.lamLo,
                lamHi: ctx.lamHi,
                gamma: ctx.gammaAL,
                substrateHistory: ctx.substrateHistory,
                computeDiagnostics: (ctx.trace?.isActive == true),
                useGPU: ctx.useGPU,
                gpuMinElements: ctx.gpuMinElements
            )
            ctx.runFEvals += 1
            guard ev.valid else {
                outF.pointee = 1e30
                for i in 0..<nInt { outG[i] = 0.0 }
                shouldStop.pointee = 1
                return
            }

            // Map physical gradient g_x -> transformed gradient g_z = M^(-1) g_x
            let gz = ctx.precond.applyHalfInverse(ev.grad)
            outF.pointee = ev.alEnergy
            for i in 0..<nInt { outG[i] = gz[i] }

            if ctx.trace?.isActive == true {
                var normSq = 0.0
                vDSP_dotprD(gz, 1, gz, 1, &normSq, vDSP_Length(nInt))
                ctx.lastEvalZ = zArr
                ctx.lastEvalX = xArr
                ctx.lastEvalEnergy = ev.baseEval.energy
                ctx.lastEvalAlEnergy = ev.alEnergy
                ctx.lastEvalNormP = sqrt(max(0.0, normSq))
                ctx.lastEvalIntactS11 = ev.baseEval.intactStress11
                ctx.lastEvalIntactS22 = ev.baseEval.intactStress22
                ctx.lastEvalIntactVM = ev.baseEval.intactVonMises
                ctx.lastEvalIntactS11Std = ev.baseEval.intactStress11Std
                ctx.lastEvalIntactS22Std = ev.baseEval.intactStress22Std
                ctx.lastEvalIntactVMStd = ev.baseEval.intactVonMisesStd
                ctx.lastEvalIntactFrac = ev.baseEval.intactAreaFraction
            }

            if Task.isCancelled {
                shouldStop.pointee = 1
            }
        }

        let cStepCallback: vc_wolfe_step_callback = { zPtr, nCount, fVal, rawCtx in
            guard let zPtr, let rawCtx else { return }
            let ctx = Unmanaged<WolfeCallbackContext>.fromOpaque(rawCtx).takeUnretainedValue()
            guard let trace = ctx.trace, trace.isActive else { return }
            let nInt = Int(nCount)
            var matched = (ctx.lastEvalZ.count == nInt && ctx.lastEvalX.count == nInt)
            if matched {
                for i in 0..<nInt {
                    if zPtr[i] != ctx.lastEvalZ[i] {
                        matched = false
                        break
                    }
                }
            }
            let xArr: [Double]
            let energyVal: Double
            let alVal: Double
            let gNormVal: Double
            let s11IntVal: Double
            let s22IntVal: Double
            let vmIntVal: Double
            let s11StdVal: Double
            let s22StdVal: Double
            let vmStdVal: Double
            let fracIntVal: Double
            if matched {
                xArr = ctx.lastEvalX
                energyVal = ctx.lastEvalEnergy
                alVal = ctx.lastEvalAlEnergy
                gNormVal = ctx.lastEvalNormP
                s11IntVal = ctx.lastEvalIntactS11
                s22IntVal = ctx.lastEvalIntactS22
                vmIntVal = ctx.lastEvalIntactVM
                s11StdVal = ctx.lastEvalIntactS11Std
                s22StdVal = ctx.lastEvalIntactS22Std
                vmStdVal = ctx.lastEvalIntactVMStd
                fracIntVal = ctx.lastEvalIntactFrac
            } else {
                var zArr = [Double](repeating: 0.0, count: nInt)
                for i in 0..<nInt { zArr[i] = zPtr[i] }
                let dx = ctx.precond.applyHalfInverseTranspose(zArr)
                var xTmp = [Double](repeating: 0.0, count: nInt)
                vDSP_vaddD(ctx.x0, 1, dx, 1, &xTmp, 1, vDSP_Length(nInt))
                xArr = xTmp
                let ev = PhaseFieldLBFGSSolver.evalAugmentedLagrangian(
                    model: ctx.model,
                    z: xArr,
                    mu: ctx.mu,
                    alphaLower: ctx.alphaLower,
                    lamLo: ctx.lamLo,
                    lamHi: ctx.lamHi,
                    gamma: ctx.gammaAL,
                    substrateHistory: ctx.substrateHistory,
                    computeDiagnostics: true
                )
                ctx.runFEvals += 1
                if ev.valid {
                    let gz = ctx.precond.applyHalfInverse(ev.grad)
                    var normSq = 0.0
                    vDSP_dotprD(gz, 1, gz, 1, &normSq, vDSP_Length(nInt))
                    energyVal = ev.baseEval.energy
                    alVal = ev.alEnergy
                    gNormVal = sqrt(max(0.0, normSq))
                    s11IntVal = ev.baseEval.intactStress11
                    s22IntVal = ev.baseEval.intactStress22
                    vmIntVal = ev.baseEval.intactVonMises
                    s11StdVal = ev.baseEval.intactStress11Std
                    s22StdVal = ev.baseEval.intactStress22Std
                    vmStdVal = ev.baseEval.intactVonMisesStd
                    fracIntVal = ev.baseEval.intactAreaFraction
                } else {
                    energyVal = fVal
                    alVal = fVal
                    gNormVal = .nan
                    s11IntVal = .nan
                    s22IntVal = .nan
                    vmIntVal = .nan
                    s11StdVal = .nan
                    s22StdVal = .nan
                    vmStdVal = .nan
                    fracIntVal = .nan
                }
            }
            let iterIdx = ctx.runIter
            ctx.runIter += 1
            trace.recordStep(
                model: ctx.model,
                loadStep: ctx.loadStep,
                mu: ctx.mu,
                outerPass: ctx.outerPass,
                innerIter: iterIdx,
                funcEvals: ctx.baseFEvalCount + ctx.runFEvals,
                energy: energyVal,
                alEnergy: alVal,
                gradNorm: gNormVal,
                gammaAL: ctx.gammaAL,
                z: xArr,
                alphaLower: ctx.alphaLower,
                substrateHistory: ctx.substrateHistory,
                intactStress11: s11IntVal,
                intactStress22: s22IntVal,
                intactVonMises: vmIntVal,
                intactStress11Std: s11StdVal,
                intactStress22Std: s22StdVal,
                intactVonMisesStd: vmStdVal,
                intactAreaFraction: fracIntVal,
                forceFrame: false
            )
        }

        let wantStepCB = (trace?.isActive == true)
        var runIterBase = 0
        while itersRemaining > 0 && !Task.isCancelled {
            let runBudget: Int
            if allowAdaptiveRefresh {
                runBudget = precond.usesCoupledLDU
                    ? min(itersRemaining, max(120, min(200, maxIters / 3)))
                    : min(itersRemaining, max(180, maxIters / 2))
            } else {
                runBudget = itersRemaining
            }
            let ctx = WolfeCallbackContext(
                model: model, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi,
                gammaAL: gammaAL, precond: precond, substrateHistory: substrateHistory, x0: xCur,
                loadStep: loadStep, outerPass: outerPass, trace: trace,
                baseFEvalCount: (trace?.totalFEvalsCount ?? 0) + totalFEvals,
                useGPU: useGPU, gpuMinElements: gpuMinElements
            )
            ctx.runIter = runIterBase
            var zTrans = [Double](repeating: 0.0, count: n) // starts at z = 0 (x = x0)
            var itersOut: Int32 = 0
            var nfevOut: Int32 = 0
            var termOut: Int32 = 0

            // Because ||g_z||_2 = sqrt(g_x^T P^(-1) g_x) == gNormP identically, passing epsg = gradTol
            // guarantees Wolfe L-BFGS terminates strictly on an accepted Wolfe iterate!
            let opaque = Unmanaged.passUnretained(ctx).toOpaque()
            _ = vc_wolfe_minlbfgs(
                Int32(n),
                &zTrans,
                Int32(max(3, min(60, historyM))),
                gradTol,
                0.0,
                0.0,
                Int32(runBudget),
                cCallback,
                wantStepCB ? cStepCallback : nil,
                opaque,
                &itersOut,
                &nfevOut,
                &termOut
            )

            runIterBase = ctx.runIter
            let iterDelta = Int(itersOut)
            totalIters += iterDelta
            totalFEvals += Int(nfevOut) + max(0, ctx.runFEvals - Int(nfevOut))
            itersRemaining -= max(1, iterDelta)

            let xPrev = xCur
            let dx = precond.applyHalfInverseTranspose(zTrans)
            vDSP_vaddD(xCur, 1, dx, 1, &xCur, 1, vDSP_Length(n))

            // Evaluate exact AL state & preconditioned norm at the accepted iterate xCur
            let evAcc = evalAugmentedLagrangian(
                model: model, z: xCur, mu: mu,
                alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL,
                substrateHistory: substrateHistory,
                computeDiagnostics: false,
                useGPU: useGPU, gpuMinElements: gpuMinElements
            )
            totalFEvals += 1
            guard evAcc.valid else {
                xCur = xPrev
                lastNormP = Double.infinity
                break
            }
            lastBase = evAcc.baseEval
            let gzAcc = precond.applyHalfInverse(evAcc.grad)
            lastNormP = sqrt(max(0.0, dot(gzAcc, gzAcc)))

            if lastNormP <= gradTol || itersRemaining <= 0 || Task.isCancelled {
                break
            }

            let stalledEarly = (iterDelta < runBudget)
            let energyImproved = (evAcc.alEnergy < prevRunAlEnergy - 1e-12 * max(1.0, abs(prevRunAlEnergy)))
            prevRunAlEnergy = evAcc.alEnergy
            let maxAlphaShift = maxNodalAlphaShift(mesh: model.mesh, z: xCur, ref: lastRefreshAlpha)

            if allowAdaptiveRefresh {
                if refreshesUsed >= maxRefreshes { break }
                if stalledEarly && !energyImproved && iterDelta == 0 { break }
                let fullRefreshThresh = precond.usesCoupledLDU ? 0.04 : 0.06
                if maxAlphaShift > fullRefreshThresh || stalledEarly {
                    let alDiag = buildALDiagWeights(model: model, z: xCur, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL)
                    precond.refresh(model: model, zRef: xCur, muRef: mu, alphaDiagExtra: alDiag, substrateHistory: substrateHistory)
                    lastRefreshAlpha = snapshotNodalAlpha(mesh: model.mesh, z: xCur)
                } else if precond.usesCoupledLDU && (maxAlphaShift > 0.005 || precond.needsCouplingRefresh(muRef: mu)) {
                    precond.refreshCouplingOnly(model: model, zRef: xCur, muRef: mu)
                }
                refreshesUsed += 1
            } else {
                if stalledEarly && energyImproved && refreshesUsed < 1 && itersRemaining >= 15 {
                    refreshesUsed += 1
                } else {
                    break
                }
            }
        }

        return LBFGSResult(z: xCur, baseEval: lastBase, iters: totalIters, funcEvals: totalFEvals, precondNorm: lastNormP)
    }

    private static func buildALDiagWeights(
        model: PhaseFieldFracture2DModel,
        z: [Double],
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        gamma: Double
    ) -> [Double] {
        buildALDiagWeights(mesh: model.mesh, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
    }

    private static func buildALDiagWeights(
        mesh: QuadMesh2D,
        z: [Double],
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        gamma: Double
    ) -> [Double] {
        var diag = [Double](repeating: 0.0, count: mesh.nNodes)
        for nd in 0..<mesh.nNodes {
            let aVal = z[mesh.alphaNodeToCoupled[nd]]
            let actLo = (lamLo[nd] + gamma * (alphaLower[nd] - aVal)) > 0.0
            let actHi = (lamHi[nd] + gamma * (aVal - 1.0)) > 0.0
            if actLo || actHi {
                diag[nd] = mesh.nodalAreaWeights[nd] * gamma
            }
        }
        return diag
    }

    // MARK: - Single Load Step (Augmented Lagrangian + Preconditioned L-BFGS)

    private static func solveLoadStepAL(
        model: PhaseFieldFracture2DModel,
        zInit: [Double],
        mu: Double,
        alphaLower: [Double],
        precond: BlockSPDPreconditioner,
        options: PhaseFieldLBFGSOptions,
        substrateHistory: SubstratePlasticHistory? = nil,
        loadStep: Int = 0,
        trace: InnerTraceCollector? = nil
    ) -> (z: [Double], baseEval: PhaseFieldFracture2DModel.GradientEval, iters: Int, fEvals: Int, maxViolation: Double, finalGradNorm: Double, kktGradNorm: Double, converged: Bool) {
        let mesh = model.mesh
        let nA = mesh.nNodes
        let allowRefresh = options.preconditioner.allowsAdaptiveRefresh

        // Mesh-independent initial AL penalty scaled to Gc / ell (no 1.0 clamp!)
        let gammaBase = 80.0 * max(1e-12, model.gc / max(1e-5, model.ell))
        var gamma = gammaBase
        var lamLo = [Double](repeating: 0.0, count: nA)
        var lamHi = [Double](repeating: 0.0, count: nA)
        var z = zInit
        var totalIters = 0
        var totalFEvals = 0
        var lastBase = model.evalEnergyAndGradient(
            zFree: z, mu: mu, substrateHistory: substrateHistory, computeDiagnostics: false,
            useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
        )
        totalFEvals += 1
        trace?.totalFEvalsCount += 1
        var maxViol = computeMaxBoundViolation(mesh: mesh, z: z, alphaLower: alphaLower)
        var lastPrecondNorm = Double.infinity
        var stepConverged = false

        var hasActiveMultipliers = false
        if lastBase.valid {
            hasActiveMultipliers = warmStartALMultipliers(
                mesh: mesh, z: z, gradient: lastBase.gradient,
                alphaLower: alphaLower, lamLo: &lamLo, lamHi: &lamHi
            )
        }
        var maxPDViol = computeALPrimalDualError(
            mesh: mesh, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma
        )
        if allowRefresh {
            let alDiag0 = buildALDiagWeights(mesh: mesh, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
            if precond.needsMechanicalRefresh(zRef: z, substrateHistory: substrateHistory) {
                precond.refresh(
                    model: model, zRef: z, muRef: mu,
                    alphaDiagExtra: alDiag0, substrateHistory: substrateHistory
                )
            } else if precond.needsAlphaRefresh(alDiag0) {
                precond.refreshAlphaOnly(model: model, zRef: z, muRef: mu, alphaDiagExtra: alDiag0)
                if precond.needsCouplingRefresh(muRef: mu) {
                    precond.refreshCouplingOnly(model: model, zRef: z, muRef: mu)
                }
            } else if precond.needsCouplingRefresh(muRef: mu) {
                precond.refreshCouplingOnly(model: model, zRef: z, muRef: mu)
            }
        }

        let initViol = max(maxViol, maxPDViol)
        var prevAlEnergy = lastBase.valid
            ? computeALScalarEnergy(mesh: mesh, z: z, baseEnergy: lastBase.energy, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
            : Double.infinity
        var prevPrecondNorm = Double.infinity

        let maxOuter = max(1, options.alMaxOuter)
        let (perPassMax, maxTotalStepIters, maxTotalPasses) = resolveStepIterationBudget(options: options)
        var lastOuterPass = 0

        for outer in 0..<maxTotalPasses {
            if Task.isCancelled || totalIters >= maxTotalStepIters { break }
            lastOuterPass = outer

            let remainingStepIters = max(1, maxTotalStepIters - totalIters)
            // Only relax outer == 0 tolerance if initial iterate violates bounds; otherwise converge in 1 pass
            let innerTol = (outer == 0 && initViol > options.alConstraintTol) ? max(options.gradTol, 1e-4) : options.gradTol
            let innerBudget = min(remainingStepIters, perPassMax)

            var res: LBFGSResult
            let effectiveALBackend: PhaseFieldLBFGSBackend =
                (options.backend == .wolfeMTM && PhaseFieldLBFGSBackend.isWolfeBackendAvailable && !precond.usesGMG)
                ? .wolfeMTM : .nativeSwift
            switch effectiveALBackend {
            case .nativeSwift:
                res = minimizePreconditionedLBFGS(
                    model: model,
                    zInit: z,
                    mu: mu,
                    alphaLower: alphaLower,
                    lamLo: lamLo,
                    lamHi: lamHi,
                    gammaAL: gamma,
                    precond: precond,
                    allowAdaptiveRefresh: allowRefresh,
                    historyM: options.historyM,
                    maxIters: innerBudget,
                    gradTol: innerTol,
                    substrateHistory: substrateHistory,
                    loadStep: loadStep,
                    outerPass: outer,
                    trace: trace,
                    useGPU: options.useGPUAcceleration,
                    gpuMinElements: options.gpuMinElements
                )
                totalIters += res.iters
                totalFEvals += res.funcEvals
                trace?.totalFEvalsCount += res.funcEvals
            case .wolfeMTM:
                if PhaseFieldLBFGSBackend.isWolfeBackendAvailable {
                    res = minimizeWolfeMTM(
                        model: model,
                        zInit: z,
                        mu: mu,
                        alphaLower: alphaLower,
                        lamLo: lamLo,
                        lamHi: lamHi,
                        gammaAL: gamma,
                        precond: precond,
                        allowAdaptiveRefresh: allowRefresh,
                        historyM: options.historyM,
                        maxIters: innerBudget,
                        gradTol: innerTol,
                        substrateHistory: substrateHistory,
                        loadStep: loadStep,
                        outerPass: outer,
                        trace: trace,
                        useGPU: options.useGPUAcceleration,
                        gpuMinElements: options.gpuMinElements
                    )
                    totalIters += res.iters
                    totalFEvals += res.funcEvals
                    trace?.totalFEvalsCount += res.funcEvals
                    if Task.isCancelled {
                        return (z, lastBase, totalIters, totalFEvals, maxViol, lastPrecondNorm, .nan, false)
                    }
                    let curPassAl = res.baseEval.valid
                        ? computeALScalarEnergy(mesh: mesh, z: res.z, baseEnergy: res.baseEval.energy, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
                        : prevAlEnergy
                    let alDrop = prevAlEnergy - curPassAl
                    if totalIters < maxTotalStepIters && (!res.baseEval.valid || !res.precondNorm.isFinite
                        || (res.iters < max(4, innerBudget / 12)
                            && res.precondNorm > options.gradTol * 1.15
                            && alDrop <= 1e-12 * max(1.0, abs(prevAlEnergy))))
                    {
                        let rescueStart = res.baseEval.valid ? res.z : z
                        let natRes = minimizePreconditionedLBFGS(
                            model: model,
                            zInit: rescueStart,
                            mu: mu,
                            alphaLower: alphaLower,
                            lamLo: lamLo,
                            lamHi: lamHi,
                            gammaAL: gamma,
                            precond: precond,
                            allowAdaptiveRefresh: allowRefresh,
                            historyM: options.historyM,
                            maxIters: max(1, min(maxTotalStepIters - totalIters, min(80, max(30, innerBudget / 3)))),
                            gradTol: innerTol,
                            substrateHistory: substrateHistory,
                            loadStep: loadStep,
                            outerPass: outer,
                            innerIterOffset: res.iters,
                            trace: trace,
                            useGPU: options.useGPUAcceleration,
                            gpuMinElements: options.gpuMinElements
                        )
                        res.z = natRes.z
                        res.baseEval = natRes.baseEval
                        res.iters += natRes.iters
                        res.funcEvals += natRes.funcEvals
                        res.precondNorm = natRes.precondNorm
                        totalIters += natRes.iters
                        totalFEvals += natRes.funcEvals
                        trace?.totalFEvalsCount += natRes.funcEvals
                    }
                } else {
                    res = minimizePreconditionedLBFGS(
                        model: model,
                        zInit: z,
                        mu: mu,
                        alphaLower: alphaLower,
                        lamLo: lamLo,
                        lamHi: lamHi,
                        gammaAL: gamma,
                        precond: precond,
                        allowAdaptiveRefresh: allowRefresh,
                        historyM: options.historyM,
                        maxIters: innerBudget,
                        gradTol: innerTol,
                        substrateHistory: substrateHistory,
                        loadStep: loadStep,
                        outerPass: outer,
                        trace: trace,
                        useGPU: options.useGPUAcceleration,
                        gpuMinElements: options.gpuMinElements
                    )
                    totalIters += res.iters
                    totalFEvals += res.funcEvals
                    trace?.totalFEvalsCount += res.funcEvals
                }
            }
            z = res.z
            lastBase = res.baseEval
            lastPrecondNorm = res.precondNorm
            if Task.isCancelled {
                return (z, lastBase, totalIters, totalFEvals, maxViol, lastPrecondNorm, .nan, false)
            }

            // Measure unilateral bound violation & exact primal-dual complementarity across all nodes
            let prevViol = (outer == 0) ? Double.infinity : max(maxViol, maxPDViol)
            maxViol = computeMaxBoundViolation(mesh: mesh, z: z, alphaLower: alphaLower)
            maxPDViol = computeALPrimalDualError(mesh: mesh, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)

            stepConverged = (maxViol <= options.alConstraintTol && maxPDViol <= options.alConstraintTol && res.precondNorm <= options.gradTol * 1.15)
            if stepConverged {
                break
            }

            let curAlEnergy = lastBase.valid
                ? computeALScalarEnergy(mesh: mesh, z: z, baseEnergy: lastBase.energy, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
                : prevAlEnergy
            let alEnergyDrop = prevAlEnergy - curAlEnergy
            let curCompViol = max(maxViol, maxPDViol)
            let madeProgress = (alEnergyDrop > 1e-8 * max(1.0, abs(prevAlEnergy)))
                || (res.precondNorm < 0.80 * prevPrecondNorm)
                || (curCompViol > options.alConstraintTol && curCompViol < 0.80 * prevViol)
            prevAlEnergy = curAlEnergy
            prevPrecondNorm = res.precondNorm

            if outer + 1 >= maxTotalPasses || totalIters >= maxTotalStepIters { break }
            if outer + 1 >= maxOuter && !madeProgress { break }

            // Augmented Lagrangian dual multiplier update when constraints are active/violated
            var multipliersOrGammaUpdated = false
            if curCompViol > options.alConstraintTol * 0.5 || hasActiveMultipliers {
                var stillActive = false
                for nd in 0..<nA {
                    let aVal = z[mesh.alphaNodeToCoupled[nd]]
                    let nLo = max(0.0, lamLo[nd] + gamma * (alphaLower[nd] - aVal))
                    let nHi = max(0.0, lamHi[nd] + gamma * (aVal - 1.0))
                    lamLo[nd] = nLo
                    lamHi[nd] = nHi
                    if nLo > 0.0 || nHi > 0.0 { stillActive = true }
                }
                hasActiveMultipliers = stillActive
                multipliersOrGammaUpdated = true
            }

            // Escalate gamma only if constraint violation did not contract and remains above alConstraintTol
            if maxViol > options.alConstraintTol && maxViol > 0.20 * prevViol {
                gamma = min(gammaBase * 1e4, gamma * 4.0)
                multipliersOrGammaUpdated = true
            }
            if multipliersOrGammaUpdated && lastBase.valid {
                prevAlEnergy = computeALScalarEnergy(mesh: mesh, z: z, baseEnergy: lastBase.energy, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
            }

            if allowRefresh {
                let alDiag = buildALDiagWeights(model: model, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
                if precond.needsMechanicalRefresh(zRef: z, substrateHistory: substrateHistory) || (!multipliersOrGammaUpdated && res.iters < innerBudget / 2) {
                    precond.refresh(
                        model: model, zRef: z, muRef: mu,
                        alphaDiagExtra: alDiag,
                        substrateHistory: substrateHistory
                    )
                } else if precond.needsAlphaRefresh(alDiag) {
                    precond.refreshAlphaOnly(
                        model: model, zRef: z, muRef: mu,
                        alphaDiagExtra: alDiag
                    )
                    if precond.needsCouplingRefresh(muRef: mu) {
                        precond.refreshCouplingOnly(model: model, zRef: z, muRef: mu)
                    }
                } else if precond.needsCouplingRefresh(muRef: mu) {
                    precond.refreshCouplingOnly(model: model, zRef: z, muRef: mu)
                }
            }
        }

        if Task.isCancelled { return (z, lastBase, totalIters, totalFEvals, maxViol, lastPrecondNorm, .nan, false) }

        // Exact final projection onto [alphaLower, 1] and unconditional projected KKT gradient norm evaluation
        projectAndSnapALBounds(
            mesh: mesh, z: &z, alphaLower: alphaLower,
            lamLo: lamLo, lamHi: lamHi,
            lastGradient: lastBase.valid ? lastBase.gradient : nil,
            snapTol: options.alConstraintTol
        )
        lastBase = model.evalEnergyAndGradient(zFree: z, mu: mu, substrateHistory: substrateHistory)
        totalFEvals += 1
        trace?.totalFEvalsCount += 1
        var kktFinNorm = Double.nan
        if lastBase.valid {
            var gProj = lastBase.gradient
            for nd in 0..<mesh.nNodes {
                let da = mesh.alphaNodeToCoupled[nd]
                let a = z[da]
                if a <= alphaLower[nd] + 1e-12 && gProj[da] > 0.0 {
                    gProj[da] = 0.0
                } else if a >= 1.0 - 1e-12 && gProj[da] < 0.0 {
                    gProj[da] = 0.0
                }
            }
            kktFinNorm = precond.preconditionedNorm(gProj)
        }
        if let trace, trace.isActive, lastBase.valid, (totalIters > 0 || loadStep == 0) {
            trace.recordStep(
                model: model,
                loadStep: loadStep,
                mu: mu,
                outerPass: lastOuterPass,
                innerIter: totalIters,
                funcEvals: trace.totalFEvalsCount,
                energy: lastBase.energy,
                alEnergy: lastBase.energy,
                gradNorm: kktFinNorm,
                gammaAL: gamma,
                z: z,
                alphaLower: alphaLower,
                substrateHistory: substrateHistory,
                intactStress11: lastBase.intactStress11,
                intactStress22: lastBase.intactStress22,
                intactVonMises: lastBase.intactVonMises,
                intactStress11Std: lastBase.intactStress11Std,
                intactStress22Std: lastBase.intactStress22Std,
                intactVonMisesStd: lastBase.intactVonMisesStd,
                intactAreaFraction: lastBase.intactAreaFraction,
                forceFrame: true
            )
        }

        return (z, lastBase, totalIters, totalFEvals, maxViol, lastPrecondNorm, kktFinNorm, stepConverged)
    }

    // MARK: - Public Quasi-Static Evolution Driver

    /// Run a complete quasi-static load sweep `muMin -> muMax` using Hessian-Preconditioned L-BFGS + Augmented Lagrangian.
    /// Returns a standard `BifurcationTree` compatible with all VarCont diagrams, Metal GPU rendering, and exporters.
    public static func runQuasiStatic(
        model: PhaseFieldFracture2DModel,
        options: PhaseFieldLBFGSOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil,
        onInnerEvent: (@Sendable (InnerStepLiveEvent) -> Void)? = nil
    ) -> (tree: BifurcationTree, stats: PhaseFieldLBFGSStats) {
        let t0 = Date()
        var tree = BifurcationTree()
        let mesh = model.mesh

        let muLo = max(0.0, min(options.muMin, options.muMax))
        let muHi = max(muLo + 1e-3, max(options.muMin, options.muMax))
        let nBaseSteps = max(4, min(5000, options.nLoadSteps))

        // 1. Lightweight analytical homogeneous reference curve (no FEM solves needed!)
        if model.hasTrivialBranch {
            let nRef = 80
            for i in 0..<nRef {
                let mu = muLo + (muHi - muLo) * Double(i) / Double(max(1, nRef - 1))
                let aH = model.homogeneousAlpha(mu: mu)
                let eH = model.homogeneousEnergy(mu: mu)
                let evH = model.material.evaluate(e11: mu * model.e0_11, e22: mu * model.e0_22, g12: mu * model.e0_g12)
                let gH = model.damageLaw.evalG(aH).v + model.kRes
                let sigH = (gH * evH.sigPlus.0 + evH.sigMinus.0) * model.e0_11
                         + (gH * evH.sigPlus.1 + evH.sigMinus.1) * model.e0_22
                         + (gH * evH.sigPlus.2 + evH.sigMinus.2) * model.e0_g12
                let sig11H = gH * evH.sigPlus.0 + evH.sigMinus.0
                let sig22H = gH * evH.sigPlus.1 + evH.sigMinus.1
                let sig12H = gH * evH.sigPlus.2 + evH.sigMinus.2
                let vmH = model.material.vonMisesStress(
                    e11: mu * model.e0_11, e22: mu * model.e0_22, g12: mu * model.e0_g12,
                    gDeg: gH, ev: evH, s11: sig11H, s22: sig22H, s12: sig12H
                )
                let isIntactH = (aH < model.intactAlphaThreshold)
                let wLoc = model.damageLaw.evalW(aH).v
                let eFrac = (model.gc / (model.damageLaw.cw * model.ell)) * wLoc
                let extra = StateExtra(
                    eHom: eH, dE: 0.0, maxField: aH, minField: aH, phiL1: aH, normL2: 0.0,
                    fieldLeft: aH, fieldRight: aH, fieldMid: aH, lam: 1.0, p: mu, deviceForceP: sigH,
                    betaS: .nan, nuS: .nan, transverseNormL2: 0.0,
                    maxDamage: aH, crackLength: (eFrac * mesh.area) / max(1e-12, model.gc),
                    elasticEnergy: max(0.0, eH - eFrac), fractureEnergy: eFrac,
                    filmStress: sigH,
                    intactStress11: isIntactH ? sig11H : .nan,
                    intactStress22: isIntactH ? sig22H : .nan,
                    intactVonMises: isIntactH ? vmH : .nan,
                    intactStress11Std: isIntactH ? 0.0 : .nan,
                    intactStress22Std: isIntactH ? 0.0 : .nan,
                    intactVonMisesStd: isIntactH ? 0.0 : .nan,
                    intactAreaFraction: isIntactH ? 1.0 : 0.0
                )
                tree.trivialSamples.append(BranchPoint(
                    mu: mu, w: [], energy: eH, force: sigH, ampS: 0.0,
                    kappaRaw: .nan, kappaH1: .nan, nNeg: -1, tMu: 1.0, isFold: false, lowestEigs: [], extra: extra
                ))
            }
        }

        // 2. Factor reference undamaged SPD Hessian once (MTM preconditioner for L-BFGS, or TRON run context)
        let useTRON = options.useNewtonTR
        onProgress?(ExplorationProgress(
            fraction: 0.04,
            statusText: useTRON
                ? "Preparing Newton-TR (TRON) solver (\(options.preconditioner.rawValue), \(mesh.nFree) DOFs)..."
                : "Factoring SPD Hessian preconditioner (\(options.preconditioner.rawValue), \(mesh.nFree) DOFs)...",
            branchesFound: 0, secondaryBPsFound: 0
        ))
        let zZero = [Double](repeating: 0.0, count: mesh.nFree)
        let precond: BlockSPDPreconditioner? = useTRON
            ? nil
            : BlockSPDPreconditioner(
                model: model, zRef: zZero, muRef: max(0.5, 0.5 * (muLo + muHi)), undamaged: true,
                kind: options.preconditioner, gmgMinNodes: options.gmgMinNodes
            )
        let tronCtx: PhaseFieldNewtonTRSolver.TRONRunContext3DOF? = useTRON
            ? PhaseFieldNewtonTRSolver.TRONRunContext3DOF(
                model: model, muRef: max(0.5, 0.5 * (muLo + muHi)), options: options
            )
            : nil

        let notchLower = model.initialNotchAlphaLowerBound()
        var alphaLower = notchLower
        var zCur = model.homogeneousState(mu: muLo)
        for nd in 0..<mesh.nNodes {
            let da = mesh.alphaNodeToCoupled[nd]
            zCur[da] = max(alphaLower[nd], zCur[da])
        }

        let effectiveBackend: PhaseFieldLBFGSBackend =
            (options.backend == .wolfeMTM && (!PhaseFieldLBFGSBackend.isWolfeBackendAvailable || (precond?.usesGMG == true)))
            ? .nativeSwift
            : options.backend

        let noise = makeZeroMeanNoise(count: mesh.nNodes, seed: options.noiseSeed, areaWeights: mesh.nodalAreaWeights)
        let noiseAmp = max(0.0, min(0.25, options.noiseAmplitude.isFinite ? options.noiseAmplitude : 0.0))

        let irrevTag = model.irreversible
            ? (model.irreversibilityMode == .crackSetThreshold ? "Irrev(α≥0.95)" : "Irrev")
            : "Rev"
        let lawTag = model.damageLaw.isStandardQuadraticAT1OrAT2
            ? (model.pfKind == .at1 ? "AT1" : "AT2")
            : model.damageLaw.shortBadge
        let modeTag = useTRON
            ? "\(lawTag) \(irrevTag) Newton-TR (\(options.preconditioner.rawValue))"
            : "\(lawTag) \(irrevTag) \(effectiveBackend.rawValue) (\(options.preconditioner.rawValue))"
        var branch = Branch(label: modeTag, depth: 1, modeN: 1, sign: 1, muStart: muLo)

        let nSteps = nBaseSteps
        var muPrev = muLo

        var totalIters = 0
        var totalFEvals = 0
        var worstViol = 0.0
        var unconvergedSteps = 0
        var maxStepGradNorm = 0.0
        var lastStepGradText = ""
        var subHistory: SubstratePlasticHistory? = model.usesPlasticSubstrateHistory ? model.makeZeroSubstrateHistory() : nil
        var hasOneAccepted = false
        var hasTwoAccepted = false
        var zMinus2 = zCur
        var muMinus2 = muLo
        var forceMinus1 = 0.0
        var forceMinus2 = 0.0
        var prevStepSafeForSecant = false
        var stabMonitor = options.computeStability
            ? AdaptiveStabilityMonitor<MonitorSnapshot3DOF>(nFreeDOFs: mesh.nFree, options: options)
            : nil
        var prevAlphaNodes = [Double](repeating: 0.0, count: mesh.nNodes)
        var hasPrevAlpha = false
        let trace = (options.recordInnerHistory || (options.emitLiveInnerStates && onInnerEvent != nil))
            ? InnerTraceCollector(
                recordHistory: options.recordInnerHistory,
                emitLive: options.emitLiveInnerStates && onInnerEvent != nil,
                frameStride: options.innerFrameStride,
                maxFrameBytes: options.maxInnerFrameBytes,
                onLive: onInnerEvent
            )
            : nil

        var stepper = AdaptiveLoadStepper(
            muStart: muLo, muEnd: muHi, nBaseSteps: nSteps, options: options, isBuckling: false
        )

        while !stepper.isFinished(muPrev: muPrev, nBaseSteps: nSteps) && stepper.canProceed() {
            if Task.isCancelled {
                branch.stopReason = "cancelled"
                break
            }

            let stepIdx = stepper.acceptedCount
            stepper.totalAttempts += 1
            let muCur = stepper.nextTrialMu(muPrev: muPrev, nBaseSteps: nSteps)
            let frac = stepper.enabled
                ? (0.06 + 0.90 * min(1.0, abs(muCur - stepper.muStart) / max(1e-12, stepper.span)))
                : (0.06 + 0.90 * (Double(stepIdx) / Double(max(1, nSteps))))
            let stepPrefix = useTRON ? "TRON step" : "L-BFGS step"
            let progressLabel = stepper.enabled
                ? String(format: "%@ %d (Δ%@=%.3g, rej=%d) · %@ = %.3f (iters=%d)%@...", stepPrefix, stepIdx, model.parameterLabel, stepper.dMu, stepper.rejectedCount, model.parameterLabel, muCur, totalIters, lastStepGradText)
                : String(format: "%@ %d/%d · %@ = %.3f (iters=%d)%@...", stepPrefix, stepIdx, nSteps, model.parameterLabel, muCur, totalIters, lastStepGradText)
            onProgress?(ExplorationProgress(
                fraction: frac,
                statusText: progressLabel,
                branchesFound: 1, secondaryBPsFound: 0
            ))

            // Build initial guess: warm-start from zCur; if still near-homogeneous on defect-free mesh,
            // inject tiny deterministic noise so L-BFGS spontaneously nucleates cracks right past mu_c!
            var zGuess = zCur
            var curMinA = Double.infinity, curMaxA = -Double.infinity
            for nd in 0..<mesh.nNodes {
                let a = zCur[mesh.alphaNodeToCoupled[nd]]
                if a < curMinA { curMinA = a }
                if a > curMaxA { curMaxA = a }
            }
            let isNearHomogeneous = model.hasTrivialBranch && (curMaxA - curMinA) < 1e-3 && !model.hasNotch
            if isNearHomogeneous {
                let aHom = model.homogeneousAlpha(mu: muCur)
                let allowNoise = (!model.damageLaw.hasElasticThreshold || aHom > 0.0 || abs(muCur) >= 0.9 * model.elasticThresholdMu)
                for nd in 0..<mesh.nNodes {
                    let da = mesh.alphaNodeToCoupled[nd]
                    let pert = (noiseAmp > 0.0 && muCur > 1e-6 && allowNoise) ? (noiseAmp * noise[nd]) : 0.0
                    zGuess[da] = min(1.0, max(alphaLower[nd], aHom + pert))
                }
            } else {
                for nd in 0..<mesh.nNodes {
                    let da = mesh.alphaNodeToCoupled[nd]
                    zGuess[da] = min(1.0, max(alphaLower[nd], zGuess[da]))
                }
            }

            // Safeguarded mechanical-only 2-point secant predictor (only on smooth non-snap branches)
            if stepIdx >= 2 && hasTwoAccepted && !isNearHomogeneous && prevStepSafeForSecant
                && forceMinus1 >= forceMinus2 - 1e-9 && abs(muPrev - muMinus2) > 1e-12 {
                var ratio = min(1.5, max(0.0, (muCur - muPrev) / (muPrev - muMinus2)))
                if subHistory?.p.contains(where: { $0 > 1e-12 }) == true {
                    ratio *= 0.7
                }
                if ratio > 1e-4 {
                    var zCand = zGuess
                    for iu in 0..<mesh.nFreeU {
                        let d = mesh.uSubToCoupled[iu]
                        zCand[d] = zCur[d] + ratio * (zCur[d] - zMinus2[d])
                    }
                    let evGuess = model.evalEnergyAndGradient(
                        zFree: zGuess, mu: muCur, substrateHistory: subHistory, computeDiagnostics: false,
                        useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
                    )
                    let evCand = model.evalEnergyAndGradient(
                        zFree: zCand, mu: muCur, substrateHistory: subHistory, computeDiagnostics: false,
                        useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
                    )
                    totalFEvals += 2
                    if evGuess.valid && evCand.valid && evCand.energy < evGuess.energy {
                        zGuess = zCand
                    }
                }
            }

            func solveStep(zStart: [Double], muVal: Double, stepID: Int, useTrace: InnerTraceCollector?) -> (
                z: [Double], baseEval: PhaseFieldFracture2DModel.GradientEval,
                iters: Int, fEvals: Int, maxViolation: Double,
                finalGradNorm: Double, kktGradNorm: Double, converged: Bool
            ) {
                if let ctx = tronCtx {
                    return PhaseFieldNewtonTRSolver.solveLoadStep3DOF(
                        model: model, zInit: zStart, mu: muVal, alphaLower: alphaLower,
                        context: ctx, options: options, substrateHistory: subHistory,
                        loadStep: stepID, trace: useTrace
                    )
                }
                return solveLoadStepAL(
                    model: model, zInit: zStart, mu: muVal, alphaLower: alphaLower,
                    precond: precond!, options: options, substrateHistory: subHistory,
                    loadStep: stepID, trace: useTrace
                )
            }

            var stepRes = solveStep(zStart: zGuess, muVal: muCur, stepID: stepIdx, useTrace: trace)
            totalIters += stepRes.iters
            totalFEvals += stepRes.fEvals
            if Task.isCancelled {
                branch.stopReason = "cancelled"
                break
            }

            // Rescue midpoint bridge only if numerical evaluation actually failed and we are not cutting back adaptively
            let trialDeltaMu = abs(muCur - muPrev)
            if !stepRes.baseEval.valid && stepIdx > 0 && !stepper.canCutBack(trialDeltaMu: trialDeltaMu) {
                let muMid = 0.5 * (muPrev + muCur)
                let midRes = solveStep(zStart: zCur, muVal: muMid, stepID: 0, useTrace: nil)
                totalIters += midRes.iters
                totalFEvals += midRes.fEvals
                if midRes.baseEval.valid {
                    let retryRes = solveStep(zStart: midRes.z, muVal: muCur, stepID: 0, useTrace: nil)
                    totalIters += retryRes.iters
                    totalFEvals += retryRes.fEvals
                    stepRes = retryRes
                }
            }

            // León Baldelli & Maurini (2021) Algorithm 2 + Algorithm 3 incremental stability escape:
            // check reduced-Hessian inertia on N_i(y_i) and, if unstable, run exact bound-constrained
            // 1D line search h_opt along lowest eigenmode (v*^(1), beta*^(1)) and re-solve until I-Stable.
            var didAlg3Escape = false
            var acceptedInc: IncrementalStabilityResult? = nil
            var capturedEscapeInc: IncrementalStabilityResult? = nil
            if options.enableAlgorithm3Escape && stepRes.baseEval.valid && model.irreversible && !Task.isCancelled {
                for round in 0..<3 {
                    acceptedInc = nil
                    let inc = model.evalIncrementalStability(
                        zFree: stepRes.z,
                        mu: muCur,
                        alphaLower: alphaLower,
                        substrateHistory: subHistory,
                        kEigenpairs: 6,
                        computeSpectrumWhenStable: options.computeStability
                    )
                    if inc.isIncrementallyStable {
                        acceptedInc = inc
                        break
                    }

                    var rMaxA = 0.0
                    for nd in 0..<mesh.nNodes {
                        let a = stepRes.z[mesh.alphaNodeToCoupled[nd]]
                        if a > rMaxA { rMaxA = a }
                    }
                    let headroom = max(0.05, 1.0 - rMaxA)
                    var escaped = false

                    if let stepOpt = PhaseFieldStabilityAnalyzer.findOptimalEigenmodeStep(
                        zStar: stepRes.z,
                        modeCoupled: inc.modeCoupled,
                        modeDeltaAlpha: inc.modeDeltaAlpha,
                        alphaLower: alphaLower,
                        alphaNodeToCoupled: mesh.alphaNodeToCoupled,
                        energyStar: stepRes.baseEval.energy,
                        evalEnergy: { zCand in
                            let ev = model.evalEnergyAndGradient(
                                zFree: zCand, mu: muCur, substrateHistory: subHistory, computeDiagnostics: false,
                                useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
                            )
                            totalFEvals += 1
                            return ev.valid ? ev.energy : .infinity
                        }
                    ) {
                        var seeds: [[Double]] = [stepOpt.zPerturbed]
                        if !stepOpt.usedClippedFallback && abs(stepOpt.hOpt) < 0.02 * headroom {
                            for sgn in [1.0, -1.0] {
                                var zClip = zip(stepRes.z, inc.modeCoupled).map { $0 + sgn * 0.20 * headroom * $1 }
                                for nd in 0..<mesh.nNodes {
                                    let da = mesh.alphaNodeToCoupled[nd]
                                    zClip[da] = min(1.0, max(alphaLower[nd], zClip[da]))
                                }
                                seeds.append(zClip)
                            }
                        }
                        for zSeed in seeds {
                            if !useTRON && options.preconditioner.allowsAdaptiveRefresh {
                                precond?.refresh(model: model, zRef: zSeed, muRef: muCur, substrateHistory: subHistory)
                            }
                            let candRes = solveStep(zStart: zSeed, muVal: muCur, stepID: stepIdx, useTrace: trace)
                            totalIters += candRes.iters
                            totalFEvals += candRes.fEvals
                            if candRes.baseEval.valid && candRes.baseEval.energy < stepRes.baseEval.energy - 1e-9 {
                                stepRes = candRes
                                didAlg3Escape = true
                                escaped = true
                                break
                            }
                        }
                    }

                    if !escaped && round == 0 {
                        for sgn in [1.0, -1.0] {
                            var zNarrow = stepRes.z
                            for nd in 0..<mesh.nNodes {
                                let da = mesh.alphaNodeToCoupled[nd]
                                let posPart = max(0.0, sgn * inc.modeDeltaAlpha[nd])
                                let ridge = posPart * posPart * posPart
                                zNarrow[da] = min(1.0, max(alphaLower[nd], stepRes.z[da] + 0.9 * (1.0 - stepRes.z[da]) * ridge))
                            }
                            if !useTRON && options.preconditioner.allowsAdaptiveRefresh {
                                precond?.refresh(model: model, zRef: zNarrow, muRef: muCur, substrateHistory: subHistory)
                            }
                            let candRes = solveStep(zStart: zNarrow, muVal: muCur, stepID: stepIdx, useTrace: trace)
                            totalIters += candRes.iters
                            totalFEvals += candRes.fEvals
                            if candRes.baseEval.valid && candRes.baseEval.energy < stepRes.baseEval.energy - 1e-9 {
                                stepRes = candRes
                                didAlg3Escape = true
                                escaped = true
                                break
                            }
                        }
                    }
                    if escaped && capturedEscapeInc == nil && !inc.modeDeltaAlpha.isEmpty {
                        capturedEscapeInc = inc
                    }
                    if !escaped {
                        acceptedInc = inc
                        break
                    }
                }
            }

            let trialJumps = hasPrevAlpha
                ? trialAlphaJumps(zTrial: stepRes.z, prevAlphaNodes: prevAlphaNodes, mesh: mesh)
                : (maxDeltaAlpha: 0.0, deltaMeanAlpha: 0.0)
            if stepper.shouldRejectAndCutBack(
                valid: stepRes.baseEval.valid,
                converged: stepRes.converged,
                didConicKick: didAlg3Escape,
                trialDeltaMu: trialDeltaMu,
                trialMaxDeltaAlpha: trialJumps.maxDeltaAlpha,
                trialDeltaMeanAlpha: trialJumps.deltaMeanAlpha,
                trialMaxDeltaWz: 0.0
            ) {
                trace?.rollbackLoadStep(stepIdx)
                continue
            }

            guard stepRes.baseEval.valid else {
                branch.stopReason = "eval_failed"
                break
            }
            if stepRes.maxViolation > worstViol { worstViol = stepRes.maxViolation }

            // Accept step and update irreversible lower bound & elastoplastic substrate slip history
            let preStepAlphaLower = alphaLower
            let preStepSubHistory = subHistory
            let zBeforeStep = zCur
            let muBeforeStep = muPrev
            muPrev = muCur
            zCur = stepRes.z
            if hasOneAccepted {
                zMinus2 = zBeforeStep
                muMinus2 = muBeforeStep
                forceMinus2 = forceMinus1
                hasTwoAccepted = true
            }
            forceMinus1 = stepRes.baseEval.force
            hasOneAccepted = true
            if model.irreversible {
                switch model.irreversibilityMode {
                case .monotoneEverywhere:
                    for nd in 0..<mesh.nNodes {
                        let da = mesh.alphaNodeToCoupled[nd]
                        let aNew = min(1.0, max(alphaLower[nd], zCur[da]))
                        alphaLower[nd] = aNew
                        zCur[da] = aNew
                    }
                case .crackSetThreshold:
                    for nd in 0..<mesh.nNodes {
                        let da = mesh.alphaNodeToCoupled[nd]
                        let aNew = min(1.0, max(alphaLower[nd], zCur[da]))
                        zCur[da] = aNew
                        if aNew >= model.crackLockThreshold {
                            alphaLower[nd] = max(alphaLower[nd], aNew)
                        }
                    }
                }
            }
            let stepSlip: [Float]? = model.usesPlasticSubstrateHistory
                ? model.nodalSubstrateSlip(zFree: zCur, mu: muCur, previous: preStepSubHistory)
                : nil
            if model.usesPlasticSubstrateHistory {
                subHistory = model.commitSubstrateHistory(zFree: zCur, mu: muCur, previous: preStepSubHistory)
            }

            if stepRes.baseEval.valid {
                let maxDeltaAlpha = trialJumps.maxDeltaAlpha
                for nd in 0..<mesh.nNodes {
                    prevAlphaNodes[nd] = zCur[mesh.alphaNodeToCoupled[nd]]
                }
                hasPrevAlpha = true
                prevStepSafeForSecant = (!didAlg3Escape && stepRes.converged && maxDeltaAlpha <= 0.05)

                var kappaRaw = Double.nan
                var kappaH1 = Double.nan
                var nNeg = -1
                var lowestEigs: [Double] = []
                var stabilityComputed = false

                if var mon = stabMonitor, !Task.isCancelled {
                    let jumped = mon.recordStepDeltaAndCheckJump(
                        stepIdx: stepIdx, mu: muCur, stress: stepRes.baseEval.force, maxDeltaAlpha: maxDeltaAlpha,
                        normalizeByDeltaMu: stepper.enabled
                    )
                    if jumped {
                        let retroList = mon.uncomputedRetroEntries(beforeStep: stepIdx)
                        for entry in retroList {
                            if Task.isCancelled { break }
                            let res = evaluateLBFGSStability3DOF(
                                model: model,
                                z: entry.payload.z,
                                mu: entry.payload.mu,
                                preStepAlphaLower: entry.payload.preStepAlphaLower,
                                preStepSubHistory: entry.payload.preStepSubHistory
                            )
                            if Task.isCancelled { break }
                            let oldPt = branch.points[entry.pointIndex]
                            let patched = BranchPoint(
                                id: oldPt.id,
                                mu: oldPt.mu,
                                w: oldPt.w,
                                energy: oldPt.energy,
                                force: oldPt.force,
                                ampS: oldPt.ampS,
                                kappaRaw: res.kappaRaw,
                                kappaH1: res.kappaH1,
                                nNeg: res.nNeg,
                                tMu: oldPt.tMu,
                                isFold: oldPt.isFold,
                                lowestEigs: res.lowestEigs,
                                extra: oldPt.extra,
                                substrateSlip: oldPt.substrateSlip,
                                substratePlasticStrain: oldPt.substratePlasticStrain,
                                substrateVonMises: oldPt.substrateVonMises,
                                escapeEigenmode: oldPt.escapeEigenmode,
                                escapeLambda1: oldPt.escapeLambda1,
                                escapeNNeg: oldPt.escapeNNeg
                            )
                            branch.points[entry.pointIndex] = patched
                            trace?.emitPatchedBranchPoint(patched, at: entry.pointIndex, loadStep: entry.stepIdx)
                            mon.markRetroComputed(pointIndex: entry.pointIndex)
                        }
                        mon.startNewBranch(at: stepIdx)
                    }

                    let isFinal = stepper.enabled
                        ? (abs(muCur - muHi) <= 1e-12 * max(1.0, stepper.span))
                        : (stepIdx == nSteps)
                    if mon.shouldEvaluateCurrent(stepIdx: stepIdx, isFinalStep: isFinal, jumped: jumped) && !Task.isCancelled {
                        if let cached = acceptedInc, !cached.eigenvalues.isEmpty, cached.nNeg >= 0 {
                            kappaRaw = cached.eigenvalues.first ?? .nan
                            kappaH1 = kappaRaw
                            nNeg = cached.nNeg
                            lowestEigs = Array(cached.eigenvalues.prefix(4))
                            stabilityComputed = true
                            if kappaRaw.isFinite {
                                mon.updateRefinement(stepIdx: stepIdx, lambdaMin: kappaRaw, freeCount: cached.freeCoupledDOFs)
                            }
                        } else {
                            let res = evaluateLBFGSStability3DOF(
                                model: model,
                                z: zCur,
                                mu: muCur,
                                preStepAlphaLower: preStepAlphaLower,
                                preStepSubHistory: preStepSubHistory
                            )
                            if !Task.isCancelled {
                                kappaRaw = res.kappaRaw
                                kappaH1 = res.kappaH1
                                nNeg = res.nNeg
                                lowestEigs = res.lowestEigs
                                stabilityComputed = true
                                if kappaRaw.isFinite {
                                    mon.updateRefinement(stepIdx: stepIdx, lambdaMin: kappaRaw, freeCount: res.freeCount)
                                }
                            }
                        }
                    }

                    let ptIdx = branch.points.count
                    mon.pushKept(
                        stepIdx: stepIdx,
                        pointIndex: ptIdx,
                        payload: MonitorSnapshot3DOF(
                            z: zCur, mu: muCur,
                            preStepAlphaLower: preStepAlphaLower,
                            preStepSubHistory: preStepSubHistory
                        ),
                        computed: stabilityComputed
                    )
                    stabMonitor = mon
                }

                var extra = model.stateExtra(from: stepRes.baseEval, zFree: zCur, mu: muCur)
                extra.solverGradNorm = stepRes.finalGradNorm
                extra.solverKKTGradNorm = stepRes.kktGradNorm
                extra.solverMaxViol = stepRes.maxViolation
                extra.solverIters = Double(stepRes.iters)
                extra.solverConverged = stepRes.converged ? 1.0 : 0.0
                if !stepRes.converged { unconvergedSteps += 1 }
                if stepRes.finalGradNorm.isFinite && stepRes.finalGradNorm > maxStepGradNorm {
                    maxStepGradNorm = stepRes.finalGradNorm
                }
                if stepRes.finalGradNorm.isFinite {
                    let sym = stepRes.converged ? "✓" : "⚠"
                    lastStepGradText = String(format: " · ‖g‖_P=%.2e%@", stepRes.finalGradNorm, sym)
                }
                let zHom = model.homogeneousState(mu: muCur)
                let ampEst = model.normS(zip(zCur, zHom).map(-))
                let bp = BranchPoint(
                    mu: muCur,
                    w: zCur,
                    energy: stepRes.baseEval.energy,
                    force: stepRes.baseEval.force,
                    ampS: ampEst,
                    kappaRaw: kappaRaw,
                    kappaH1: kappaH1,
                    nNeg: nNeg,
                    tMu: 1.0,
                    isFold: false,
                    lowestEigs: lowestEigs,
                    extra: extra,
                    substrateSlip: stepSlip,
                    escapeEigenmode: capturedEscapeInc.map { $0.modeDeltaAlpha.map(Float.init) },
                    escapeLambda1: capturedEscapeInc?.eigenvalues.first,
                    escapeNNeg: capturedEscapeInc?.nNeg
                )
                branch.points.append(bp)
                trace?.emitCompletedBranchPoint(bp, loadStep: stepIdx)
                stepper.recordAcceptedAndAdjust(
                    converged: stepRes.converged,
                    iters: stepRes.iters,
                    maxDeltaAlpha: maxDeltaAlpha,
                    didJumpOrKick: didAlg3Escape,
                    maxDeltaWz: 0.0
                )
            }
        }

        if branch.stopReason.isEmpty {
            branch.stopReason = stepper.isFinished(muPrev: muPrev, nBaseSteps: nSteps) ? "mu_bounds" : "max_steps"
        }
        tree.branches.append(branch)
        let elapsed = Date().timeIntervalSince(t0)
        tree.elapsedSeconds = elapsed

        let gpuWasActive = options.useGPUAcceleration
            && !(options.recordInnerHistory || options.emitLiveInnerStates)
            && model.gpuAccelerationStatus(minElements: options.gpuMinElements).supported
        let stats = PhaseFieldLBFGSStats(
            totalLoadSteps: max(0, branch.points.count - 1),
            totalLBFGSIters: totalIters,
            totalFunctionEvals: totalFEvals,
            preconditionerRefreshes: tronCtx?.factorizationCount ?? precond?.refreshCount ?? 0,
            maxConstraintViolation: worstViol,
            elapsedSeconds: elapsed,
            innerRecords: trace?.records ?? [],
            innerFrames: trace?.frames ?? [],
            unconvergedSteps: unconvergedSteps,
            maxStepGradNorm: branch.points.isEmpty ? .nan : maxStepGradNorm,
            usedGPUAcceleration: gpuWasActive,
            rejectedLoadSteps: stepper.rejectedCount,
            usedGeometricMultigrid: tronCtx?.usedGMG ?? precond?.usesGMG ?? false,
            totalCGIters: tronCtx?.totalCGIters ?? 0,
            usedNewtonTR: useTRON
        )
        return (tree, stats)
    }

    // MARK: - 5-DOF Coupled Bilayer Solver (Brittle Film + Elastoplastic J₂ Substrate)

    private final class Block3SPDPreconditioner {
        let filmMesh: QuadMesh2D
        let subMesh: QuadMesh2D
        let nFilm: Int
        let nMech: Int
        let nFree: Int
        let useGMGMech: Bool
        let useGMGA: Bool
        let usesCoupledLDU: Bool
        let kuaPattern: SparseRectangularPattern?
        var kUA: SparseRectangularCSC?
        var cholMech: SparseCholeskyFactor?
        var cholA: SparseCholeskyFactor?
        var gmgMech: StructuredBlockGMG?
        var gmgA: StructuredBlockGMG?
        var usesGMG: Bool { gmgMech != nil || gmgA != nil }
        var refreshCount: Int = 1
        private(set) var lastBakedALDiag: [Double]? = nil
        private(set) var lastMechAlpha: [Double]
        private(set) var lastMechSubP: [Double] = []
        private(set) var lastMechIntP: [Double] = []
        private(set) var lastMechMu: Double = .nan
        var hasALDiagBaked: Bool { lastBakedALDiag != nil }

        init(
            model: BilayerFracture2DModel,
            zRef: [Double],
            muRef: Double,
            undamaged: Bool,
            kind: PhaseFieldPreconditionerKind = .adaptiveBlockSPD,
            gmgMinNodes: Int? = nil,
            alphaDiagExtra: [Double]? = nil,
            subPlasticHistory: J2PlasticHistory2D? = nil,
            intSlipHistory: SubstratePlasticHistory? = nil
        ) {
            self.filmMesh = model.film.mesh
            self.subMesh = model.subMesh
            self.nFilm = model.nFilmDOFs
            self.nMech = model.film.mesh.nFreeU + model.subMesh.nFreeU
            self.nFree = model.nFreeDOFs
            let gmgMin = gmgMinNodes ?? 8_192
            self.useGMGA = (kind == .geometricMultigrid) && StructuredBlockGMG.isEligible(mesh: filmMesh, minNodes: gmgMin)
            self.useGMGMech = (kind == .geometricMultigrid) && StructuredBlockGMG.isEligibleBilayerMech(model: model, minNodes: gmgMin) && (nMech > 0)
            self.usesCoupledLDU = (kind == .coupledLDU) && filmMesh.nFreeU > 0 && !self.useGMGMech && !self.useGMGA
            self.kuaPattern = self.usesCoupledLDU ? model.film.buildCouplingKuaPattern() : nil

            let built = Self.buildBlocks(
                model: model, zRef: zRef, muRef: muRef, undamaged: undamaged,
                useGMGMech: useGMGMech, useGMGA: useGMGA, alphaDiagExtra: alphaDiagExtra,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
            )
            self.gmgMech = built.gmgM
            self.gmgA = built.gmgA
            self.cholMech = built.cholM
            self.cholA = built.cholA

            if self.usesCoupledLDU, !undamaged, let pat = self.kuaPattern {
                let zFilm: [Double] = zRef.count >= nFilm ? Array(zRef[0..<nFilm]) : [Double](repeating: 0.0, count: nFilm)
                let kuaBuilt = model.film.assembleCouplingBlockKua(pattern: pat, zFree: zFilm, mu: muRef)
                self.kUA = kuaBuilt.values.allSatisfy(\.isFinite) ? kuaBuilt : nil
                self.lastMechMu = muRef
            } else {
                self.kUA = nil
                self.lastMechMu = .nan
            }

            self.lastBakedALDiag = alphaDiagExtra
            var aRef = [Double](repeating: 0.0, count: filmMesh.nNodes)
            if !undamaged && zRef.count == nFree {
                for nd in 0..<filmMesh.nNodes {
                    aRef[nd] = min(1.0, max(0.0, zRef[filmMesh.alphaNodeToCoupled[nd]]))
                }
            }
            self.lastMechAlpha = aRef
            if !undamaged {
                self.lastMechSubP = subPlasticHistory?.p ?? []
                self.lastMechIntP = intSlipHistory?.p ?? []
            }
        }

        private static func buildBlocks(
            model: BilayerFracture2DModel,
            zRef: [Double],
            muRef: Double,
            undamaged: Bool,
            useGMGMech: Bool,
            useGMGA: Bool,
            alphaDiagExtra: [Double]?,
            subPlasticHistory: J2PlasticHistory2D?,
            intSlipHistory: SubstratePlasticHistory?
        ) -> (gmgM: StructuredBlockGMG?, gmgA: StructuredBlockGMG?, cholM: SparseCholeskyFactor?, cholA: SparseCholeskyFactor?) {
            let nFree = model.nFreeDOFs
            if useGMGMech || useGMGA {
                let zFilm: [Double] = zRef.count >= model.nFilmDOFs ? Array(zRef[0..<model.nFilmDOFs]) : []
                let (builtM, builtA) = PhaseFieldLBFGSSolver.run2Parallel(parallel: nFree >= 8192) {
                    useGMGMech
                        ? StructuredBlockGMG.buildMechBilayerGMG(
                            model: model, zFree: zRef, mu: muRef, undamaged: undamaged,
                            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                        ) : nil
                } _: {
                    useGMGA
                        ? StructuredBlockGMG.buildAlphaGMG(
                            model: model.film, zFilm: zFilm, mu: muRef, undamaged: undamaged, alphaDiagExtra: alphaDiagExtra
                        ) : nil
                }
                var cM: SparseCholeskyFactor? = nil
                var cA: SparseCholeskyFactor? = nil
                if builtM == nil || builtA == nil {
                    let (kMechU, hA) = model.assembleCoupled2BlockSPDPreconditioner(
                        zFree: zRef, mu: muRef, undamaged: undamaged, alphaDiagExtra: alphaDiagExtra,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                    )
                    if builtM == nil { cM = SparseCholeskyFactor(matrix: kMechU) }
                    if builtA == nil { cA = SparseCholeskyFactor(matrix: hA) }
                }
                return (builtM, builtA, cM, cA)
            } else {
                let (kMechU, hA) = model.assembleCoupled2BlockSPDPreconditioner(
                    zFree: zRef, mu: muRef, undamaged: undamaged, alphaDiagExtra: alphaDiagExtra,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                )
                let (fMech, fA) = PhaseFieldLBFGSSolver.factor2Blocks(kMechU, hA, parallel: nFree >= 8192)
                return (nil, nil, fMech, fA)
            }
        }

        func refresh(
            model: BilayerFracture2DModel,
            zRef: [Double],
            muRef: Double,
            alphaDiagExtra: [Double]? = nil,
            subPlasticHistory: J2PlasticHistory2D? = nil,
            intSlipHistory: SubstratePlasticHistory? = nil
        ) {
            let built = Self.buildBlocks(
                model: model, zRef: zRef, muRef: muRef, undamaged: false,
                useGMGMech: useGMGMech, useGMGA: useGMGA, alphaDiagExtra: alphaDiagExtra,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
            )
            self.gmgMech = built.gmgM
            self.gmgA = built.gmgA
            self.cholMech = built.cholM
            self.cholA = built.cholA
            if self.usesCoupledLDU, let pat = self.kuaPattern {
                let zFilm: [Double] = zRef.count >= nFilm ? Array(zRef[0..<nFilm]) : [Double](repeating: 0.0, count: nFilm)
                let kuaBuilt = model.film.assembleCouplingBlockKua(pattern: pat, zFree: zFilm, mu: muRef)
                self.kUA = kuaBuilt.values.allSatisfy(\.isFinite) ? kuaBuilt : nil
                self.lastMechMu = muRef
            }
            self.lastBakedALDiag = alphaDiagExtra
            for nd in 0..<filmMesh.nNodes {
                lastMechAlpha[nd] = min(1.0, max(0.0, zRef[filmMesh.alphaNodeToCoupled[nd]]))
            }
            self.lastMechSubP = subPlasticHistory?.p ?? []
            self.lastMechIntP = intSlipHistory?.p ?? []
            self.refreshCount += 1
        }

        func refreshCouplingOnly(
            model: BilayerFracture2DModel,
            zRef: [Double],
            muRef: Double
        ) {
            guard usesCoupledLDU, let pat = kuaPattern else { return }
            let zFilm: [Double] = zRef.count >= nFilm ? Array(zRef[0..<nFilm]) : [Double](repeating: 0.0, count: nFilm)
            let kuaBuilt = model.film.assembleCouplingBlockKua(pattern: pat, zFree: zFilm, mu: muRef)
            self.kUA = kuaBuilt.values.allSatisfy(\.isFinite) ? kuaBuilt : nil
            self.lastMechMu = muRef
        }

        func needsCouplingRefresh(muRef: Double) -> Bool {
            guard usesCoupledLDU else { return false }
            return !lastMechMu.isFinite || abs(muRef - lastMechMu) > 0.02 * max(0.25, abs(lastMechMu))
        }

        func needsAlphaRefresh(_ alphaDiagExtra: [Double]?) -> Bool {
            PhaseFieldLBFGSSolver.alphaDiagWeightsDiffer(lastBakedALDiag, alphaDiagExtra)
        }

        func needsMechanicalRefresh(
            zRef: [Double],
            subPlasticHistory: J2PlasticHistory2D?,
            intSlipHistory: SubstratePlasticHistory?,
            alphaThreshold: Double = 0.08,
            plasticThreshold: Double = 1e-3
        ) -> Bool {
            let effAlphaThresh = usesCoupledLDU ? min(alphaThreshold, 0.05) : alphaThreshold
            for nd in 0..<filmMesh.nNodes {
                let a = min(1.0, max(0.0, zRef[filmMesh.alphaNodeToCoupled[nd]]))
                if abs(a - lastMechAlpha[nd]) > effAlphaThresh { return true }
            }
            if let sp = subPlasticHistory, !sp.p.isEmpty {
                if PhaseFieldLBFGSSolver.maxPlasticHistoryDelta(current: sp.p, previous: lastMechSubP) > plasticThreshold {
                    return true
                }
            }
            if let ip = intSlipHistory, !ip.p.isEmpty {
                if PhaseFieldLBFGSSolver.maxPlasticHistoryDelta(current: ip.p, previous: lastMechIntP) > plasticThreshold {
                    return true
                }
            }
            return false
        }

        func refreshAlphaOnly(
            model: BilayerFracture2DModel,
            zRef: [Double],
            muRef: Double,
            alphaDiagExtra: [Double]? = nil
        ) {
            let zFilm: [Double] = zRef.count >= nFilm ? Array(zRef[0..<nFilm]) : []
            if useGMGA, let gA = StructuredBlockGMG.buildAlphaGMG(
                model: model.film, zFilm: zFilm, mu: muRef, undamaged: false, alphaDiagExtra: alphaDiagExtra
            ) {
                self.gmgA = gA
            } else {
                let hA = model.assembleDamagePreconditionerOnly(
                    zFree: zRef, mu: muRef, undamaged: false, alphaDiagExtra: alphaDiagExtra
                )
                self.cholA = SparseCholeskyFactor(matrix: hA)
            }
            self.lastBakedALDiag = alphaDiagExtra
        }

        private func mapCholeskyBlocks(_ v: [Double], _ fn: @Sendable (SparseCholeskyFactor, [Double]) -> [Double]) -> [Double] {
            let nUf = filmMesh.nFreeU
            let nUs = subMesh.nFreeU
            let nA = filmMesh.nNodes
            var bMech = [Double](repeating: 0.0, count: nMech)
            for iu in 0..<nUf { bMech[iu] = v[filmMesh.uSubToCoupled[iu]] }
            for iu in 0..<nUs { bMech[nUf + iu] = v[nFilm + iu] }
            var bA = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA { bA[nd] = v[filmMesh.alphaNodeToCoupled[nd]] }

            let cM = cholMech!, cA = cholA!
            let (yMech, yA) = PhaseFieldLBFGSSolver.apply2Blocks(
                cM, bMech, cA, bA, parallel: nFree >= 16384, fn
            )

            var out = [Double](repeating: 0.0, count: nFree)
            for iu in 0..<nUf { out[filmMesh.uSubToCoupled[iu]] = yMech[iu] }
            for iu in 0..<nUs { out[nFilm + iu] = yMech[nUf + iu] }
            for nd in 0..<nA { out[filmMesh.alphaNodeToCoupled[nd]] = yA[nd] }
            return out
        }

        func applyInverse(_ b: [Double]) -> [Double] {
            if !usesGMG {
                if usesCoupledLDU, let kua = kUA, let cM = cholMech, let cA = cholA {
                    let nUf = filmMesh.nFreeU
                    let nUs = subMesh.nFreeU
                    let nA = filmMesh.nNodes
                    var bMech = [Double](repeating: 0.0, count: nMech)
                    for iu in 0..<nUf { bMech[iu] = b[filmMesh.uSubToCoupled[iu]] }
                    for iu in 0..<nUs { bMech[nUf + iu] = b[nFilm + iu] }
                    var rA = [Double](repeating: 0.0, count: nA)
                    for nd in 0..<nA { rA[nd] = b[filmMesh.alphaNodeToCoupled[nd]] }

                    let u0 = cM.solve(bMech)
                    let kAuU = kua.transposeMatVecPrefix(u0, prefixCount: nUf)
                    for nd in 0..<nA { rA[nd] -= kAuU[nd] }
                    let xA = cA.solve(rA)
                    let vF = kua.matVec(xA)
                    var vMech = [Double](repeating: 0.0, count: nMech)
                    for iu in 0..<nUf { vMech[iu] = vF[iu] }
                    let corrM = cM.solve(vMech)

                    var out = [Double](repeating: 0.0, count: nFree)
                    for iu in 0..<nUf { out[filmMesh.uSubToCoupled[iu]] = u0[iu] - corrM[iu] }
                    for iu in 0..<nUs { out[nFilm + iu] = u0[nUf + iu] - corrM[nUf + iu] }
                    for nd in 0..<nA { out[filmMesh.alphaNodeToCoupled[nd]] = xA[nd] }
                    return out
                }
                return mapCholeskyBlocks(b) { $0.solve($1) }
            }
            let nUf = filmMesh.nFreeU
            let nUs = subMesh.nFreeU
            let nA = filmMesh.nNodes
            var bMechMut = [Double](repeating: 0.0, count: nMech)
            for iu in 0..<nUf { bMechMut[iu] = b[filmMesh.uSubToCoupled[iu]] }
            for iu in 0..<nUs { bMechMut[nUf + iu] = b[nFilm + iu] }
            var bAMut = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA { bAMut[nd] = b[filmMesh.alphaNodeToCoupled[nd]] }
            let bMech = bMechMut
            let bA = bAMut

            let gm = gmgMech, ga = gmgA, cm = cholMech, ca = cholA
            let (yMech, yA) = PhaseFieldLBFGSSolver.run2Parallel(parallel: nFree >= 16384) {
                if let gm { return gm.solve(bMech) }
                return cm!.solve(bMech)
            } _: {
                if let ga { return ga.solve(bA) }
                return ca!.solve(bA)
            }

            var out = [Double](repeating: 0.0, count: nFree)
            for iu in 0..<nUf { out[filmMesh.uSubToCoupled[iu]] = yMech[iu] }
            for iu in 0..<nUs { out[nFilm + iu] = yMech[nUf + iu] }
            for nd in 0..<nA { out[filmMesh.alphaNodeToCoupled[nd]] = yA[nd] }
            return out
        }

        func preconditionedNorm(_ v: [Double]) -> Double {
            if usesGMG {
                let pv = applyInverse(v)
                return sqrt(max(0.0, PhaseFieldLBFGSSolver.dot(v, pv)))
            }
            let gz = applyHalfInverse(v)
            return sqrt(max(0.0, PhaseFieldLBFGSSolver.dot(gz, gz)))
        }

        func applyHalfInverse(_ g: [Double]) -> [Double] {
            if usesCoupledLDU, let kua = kUA, !usesGMG, let cM = cholMech, let cA = cholA {
                let nUf = filmMesh.nFreeU
                let nUs = subMesh.nFreeU
                let nA = filmMesh.nNodes
                var bMech = [Double](repeating: 0.0, count: nMech)
                for iu in 0..<nUf { bMech[iu] = g[filmMesh.uSubToCoupled[iu]] }
                for iu in 0..<nUs { bMech[nUf + iu] = g[nFilm + iu] }
                var rA = [Double](repeating: 0.0, count: nA)
                for nd in 0..<nA { rA[nd] = g[filmMesh.alphaNodeToCoupled[nd]] }

                let yMech = cM.applyHalfInverse(bMech)
                let uMechSol = cM.applyHalfInverseTranspose(yMech)
                let kAuU = kua.transposeMatVecPrefix(uMechSol, prefixCount: nUf)
                for nd in 0..<nA { rA[nd] -= kAuU[nd] }
                let yA = cA.applyHalfInverse(rA)

                var out = [Double](repeating: 0.0, count: nFree)
                for iu in 0..<nUf { out[filmMesh.uSubToCoupled[iu]] = yMech[iu] }
                for iu in 0..<nUs { out[nFilm + iu] = yMech[nUf + iu] }
                for nd in 0..<nA { out[filmMesh.alphaNodeToCoupled[nd]] = yA[nd] }
                return out
            }
            return mapCholeskyBlocks(g) { $0.applyHalfInverse($1) }
        }

        func applyHalfInverseTranspose(_ z: [Double]) -> [Double] {
            if usesCoupledLDU, let kua = kUA, !usesGMG, let cM = cholMech, let cA = cholA {
                let nUf = filmMesh.nFreeU
                let nUs = subMesh.nFreeU
                let nA = filmMesh.nNodes
                var tmpMech = [Double](repeating: 0.0, count: nMech)
                for iu in 0..<nUf { tmpMech[iu] = z[filmMesh.uSubToCoupled[iu]] }
                for iu in 0..<nUs { tmpMech[nUf + iu] = z[nFilm + iu] }
                var bA = [Double](repeating: 0.0, count: nA)
                for nd in 0..<nA { bA[nd] = z[filmMesh.alphaNodeToCoupled[nd]] }

                let dxA = cA.applyHalfInverseTranspose(bA)
                let vF = kua.matVec(dxA)
                var vMech = [Double](repeating: 0.0, count: nMech)
                for iu in 0..<nUf { vMech[iu] = vF[iu] }
                let wMech = cM.applyHalfInverse(vMech)
                for iu in 0..<nMech { tmpMech[iu] -= wMech[iu] }
                let dxMech = cM.applyHalfInverseTranspose(tmpMech)

                var out = [Double](repeating: 0.0, count: nFree)
                for iu in 0..<nUf { out[filmMesh.uSubToCoupled[iu]] = dxMech[iu] }
                for iu in 0..<nUs { out[nFilm + iu] = dxMech[nUf + iu] }
                for nd in 0..<nA { out[filmMesh.alphaNodeToCoupled[nd]] = dxA[nd] }
                return out
            }
            return mapCholeskyBlocks(z) { $0.applyHalfInverseTranspose($1) }
        }
    }

    private struct BilayerLBFGSResult {
        var z: [Double]
        var baseEval: BilayerFracture2DModel.BilayerGradientEval
        var iters: Int
        var funcEvals: Int
        var precondNorm: Double
    }

    private static func evalBilayerAugmentedLagrangian(
        model: BilayerFracture2DModel,
        z: [Double],
        mu: Double,
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        gamma: Double,
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory?,
        computeDiagnostics: Bool = false,
        useGPU: Bool = false,
        gpuMinElements: Int = MetalComputeSupport.defaultMinElements
    ) -> (valid: Bool, alEnergy: Double, grad: [Double], baseEval: BilayerFracture2DModel.BilayerGradientEval) {
        let base = model.evalEnergyAndGradient(
            zFree: z, mu: mu, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
            computeDiagnostics: computeDiagnostics,
            useGPU: useGPU, gpuMinElements: gpuMinElements
        )
        guard base.valid else {
            return (false, .nan, [], base)
        }
        var grad = base.gradient
        var alVal = base.energy
        applyALBounds(
            mesh: model.film.mesh, z: z, alphaLower: alphaLower,
            lamLo: lamLo, lamHi: lamHi, gamma: gamma, alVal: &alVal, grad: &grad
        )
        return (true, alVal, grad, base)
    }

    private static func minimizeBilayerPreconditionedLBFGS(
        model: BilayerFracture2DModel,
        zInit: [Double],
        mu: Double,
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        gammaAL: Double,
        precond: Block3SPDPreconditioner,
        allowAdaptiveRefresh: Bool,
        historyM: Int,
        maxIters: Int,
        gradTol: Double,
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory?,
        loadStep: Int = 0,
        outerPass: Int = 0,
        innerIterOffset: Int = 0,
        trace: InnerTraceCollector? = nil,
        useGPU: Bool = false,
        gpuMinElements: Int = MetalComputeSupport.defaultMinElements
    ) -> BilayerLBFGSResult {
        let fMesh = model.film.mesh
        let n = model.nFreeDOFs
        let mCap = max(3, min(60, historyM))
        var z = zInit
        var ev = evalBilayerAugmentedLagrangian(
            model: model, z: z, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL,
            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
            computeDiagnostics: (trace?.isActive == true),
            useGPU: useGPU, gpuMinElements: gpuMinElements
        )
        var fEvals = 1
        guard ev.valid else {
            return BilayerLBFGSResult(z: z, baseEval: ev.baseEval, iters: 0, funcEvals: fEvals, precondNorm: .nan)
        }

        var sList: [[Double]] = []
        var yList: [[Double]] = []
        var rhoList: [Double] = []
        var yPyList: [Double] = []
        sList.reserveCapacity(mCap)
        yList.reserveCapacity(mCap)
        rhoList.reserveCapacity(mCap)
        yPyList.reserveCapacity(mCap)

        var pg = precond.applyInverse(ev.grad)
        var gNormP = sqrt(max(0.0, dot(ev.grad, pg)))
        var iters = 0
        var itersSinceRefresh = 0
        var lastRefreshAlpha = [Double](repeating: 0.0, count: fMesh.nNodes)
        for nd in 0..<fMesh.nNodes { lastRefreshAlpha[nd] = z[fMesh.alphaNodeToCoupled[nd]] }

        trace?.recordBilayerStep(
            model: model, loadStep: loadStep, mu: mu, outerPass: outerPass, innerIter: innerIterOffset,
            funcEvals: (trace?.totalFEvalsCount ?? 0) + fEvals,
            energy: ev.baseEval.energy, alEnergy: ev.alEnergy, gradNorm: gNormP, gammaAL: gammaAL,
            z: z, alphaLower: alphaLower, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
            intactStress11: ev.baseEval.intactStress11, intactStress22: ev.baseEval.intactStress22,
            intactVonMises: ev.baseEval.intactVonMises,
            intactStress11Std: ev.baseEval.intactStress11Std, intactStress22Std: ev.baseEval.intactStress22Std,
            intactVonMisesStd: ev.baseEval.intactVonMisesStd,
            intactAreaFraction: ev.baseEval.intactAreaFraction,
            forceFrame: false
        )

        while iters < maxIters && gNormP > gradTol {
            if Task.isCancelled { break }

            let kHist = sList.count
            var q = ev.grad
            var alphas = [Double](repeating: 0.0, count: kHist)
            for i in stride(from: kHist - 1, through: 0, by: -1) {
                let ai = rhoList[i] * dot(sList[i], q)
                alphas[i] = ai
                let yi = yList[i]
                var negAi = -ai
                vDSP_vsmaD(yi, 1, &negAi, q, 1, &q, 1, vDSP_Length(n))
            }

            var r = precond.applyInverse(q)
            if kHist > 0 {
                let lastSy = 1.0 / rhoList[kHist - 1]
                let lastYPy = yPyList[kHist - 1]
                if lastYPy > 0.0 && lastYPy.isFinite && lastSy > 0.0 {
                    var bb = min(1e3, max(1e-3, lastSy / lastYPy))
                    vDSP_vsmulD(r, 1, &bb, &r, 1, vDSP_Length(n))
                }
            }

            for i in 0..<kHist {
                let beta = rhoList[i] * dot(yList[i], r)
                var diff = alphas[i] - beta
                vDSP_vsmaD(sList[i], 1, &diff, r, 1, &r, 1, vDSP_Length(n))
            }

            var d = [Double](repeating: 0.0, count: n)
            var negOne = -1.0
            vDSP_vsmulD(r, 1, &negOne, &d, 1, vDSP_Length(n))
            var gDotD = dot(ev.grad, d)
            if !(gDotD < 0.0) || !gDotD.isFinite {
                sList.removeAll(keepingCapacity: true)
                yList.removeAll(keepingCapacity: true)
                rhoList.removeAll(keepingCapacity: true)
                yPyList.removeAll(keepingCapacity: true)
                vDSP_vsmulD(pg, 1, &negOne, &d, 1, vDSP_Length(n))
                gDotD = dot(ev.grad, d)
                if !(gDotD < 0.0) || !gDotD.isFinite { break }
            }

            let c1 = 1e-4
            var tau = 1.0
            var zNext = [Double](repeating: 0.0, count: n)
            var evNext = ev
            var accepted = false

            for _ in 0..<26 {
                vDSP_vsmaD(d, 1, &tau, z, 1, &zNext, 1, vDSP_Length(n))
                let cand = evalBilayerAugmentedLagrangian(
                    model: model, z: zNext, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                    computeDiagnostics: (trace?.isActive == true),
                    useGPU: useGPU, gpuMinElements: gpuMinElements
                )
                fEvals += 1
                if cand.valid && cand.alEnergy <= ev.alEnergy + c1 * tau * gDotD + 1e-13 * max(abs(ev.alEnergy), abs(ev.baseEval.energy)) {
                    evNext = cand
                    accepted = true
                    break
                }
                tau *= 0.5
            }

            if !accepted {
                if !sList.isEmpty {
                    sList.removeAll(keepingCapacity: true)
                    yList.removeAll(keepingCapacity: true)
                    rhoList.removeAll(keepingCapacity: true)
                    yPyList.removeAll(keepingCapacity: true)
                    continue
                }
                if allowAdaptiveRefresh && itersSinceRefresh >= 4 {
                    let alDiag = buildALDiagWeights(mesh: fMesh, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL)
                    precond.refresh(
                        model: model, zRef: z, muRef: mu, alphaDiagExtra: alDiag,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                    )
                    for nd in 0..<fMesh.nNodes { lastRefreshAlpha[nd] = z[fMesh.alphaNodeToCoupled[nd]] }
                    pg = precond.applyInverse(ev.grad)
                    gNormP = sqrt(max(0.0, dot(ev.grad, pg)))
                    itersSinceRefresh = 0
                    continue
                }
                break
            }

            var sVec = [Double](repeating: 0.0, count: n)
            var yVec = [Double](repeating: 0.0, count: n)
            vDSP_vsubD(z, 1, zNext, 1, &sVec, 1, vDSP_Length(n))
            vDSP_vsubD(ev.grad, 1, evNext.grad, 1, &yVec, 1, vDSP_Length(n))

            let sy = dot(sVec, yVec)
            let ss = dot(sVec, sVec)
            let yy = dot(yVec, yVec)

            z = zNext
            ev = evNext
            iters += 1
            itersSinceRefresh += 1

            var didRefresh = false
            let minRefreshIters = precond.usesCoupledLDU ? 40 : 60
            let shiftRefreshThresh = precond.usesCoupledLDU ? 0.05 : 0.15
            let maxRefreshIters = precond.usesCoupledLDU ? 120 : 180
            if allowAdaptiveRefresh && itersSinceRefresh >= minRefreshIters {
                let maxShift = maxNodalAlphaShift(mesh: fMesh, z: z, ref: lastRefreshAlpha)
                if maxShift > shiftRefreshThresh || itersSinceRefresh >= maxRefreshIters {
                    let alDiag = buildALDiagWeights(mesh: fMesh, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL)
                    precond.refresh(
                        model: model, zRef: z, muRef: mu, alphaDiagExtra: alDiag,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                    )
                    sList.removeAll(keepingCapacity: true)
                    yList.removeAll(keepingCapacity: true)
                    rhoList.removeAll(keepingCapacity: true)
                    yPyList.removeAll(keepingCapacity: true)
                    for nd in 0..<fMesh.nNodes { lastRefreshAlpha[nd] = z[fMesh.alphaNodeToCoupled[nd]] }
                    itersSinceRefresh = 0
                    didRefresh = true
                }
            }

            if !didRefresh && ss > 0.0 && yy > 0.0 && sy > 1e-13 * sqrt(ss) * sqrt(yy) {
                let pY = precond.applyInverse(yVec)
                let yPy = dot(yVec, pY)
                if yPy > 0.0 && yPy.isFinite {
                    if sList.count == mCap {
                        sList.removeFirst()
                        yList.removeFirst()
                        rhoList.removeFirst()
                        yPyList.removeFirst()
                    }
                    sList.append(sVec)
                    yList.append(yVec)
                    rhoList.append(1.0 / sy)
                    yPyList.append(yPy)
                }
            }

            pg = precond.applyInverse(ev.grad)
            gNormP = sqrt(max(0.0, dot(ev.grad, pg)))
            trace?.recordBilayerStep(
                model: model, loadStep: loadStep, mu: mu, outerPass: outerPass, innerIter: innerIterOffset + iters,
                funcEvals: (trace?.totalFEvalsCount ?? 0) + fEvals,
                energy: ev.baseEval.energy, alEnergy: ev.alEnergy, gradNorm: gNormP, gammaAL: gammaAL,
                z: z, alphaLower: alphaLower, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                intactStress11: ev.baseEval.intactStress11, intactStress22: ev.baseEval.intactStress22,
                intactVonMises: ev.baseEval.intactVonMises,
                intactStress11Std: ev.baseEval.intactStress11Std, intactStress22Std: ev.baseEval.intactStress22Std,
                intactVonMisesStd: ev.baseEval.intactVonMisesStd,
                intactAreaFraction: ev.baseEval.intactAreaFraction,
                forceFrame: (gNormP <= gradTol || iters >= maxIters)
            )
        }

        return BilayerLBFGSResult(z: z, baseEval: ev.baseEval, iters: iters, funcEvals: fEvals, precondNorm: gNormP)
    }

    private final class BilayerWolfeCallbackContext {
        let model: BilayerFracture2DModel
        let mu: Double
        let alphaLower: [Double]
        let lamLo: [Double]
        let lamHi: [Double]
        let gammaAL: Double
        let precond: Block3SPDPreconditioner
        let subPlasticHistory: J2PlasticHistory2D
        let intSlipHistory: SubstratePlasticHistory?
        var x0: [Double]
        let loadStep: Int
        let outerPass: Int
        let trace: InnerTraceCollector?
        let baseFEvalCount: Int
        let useGPU: Bool
        let gpuMinElements: Int
        var runIter: Int = 0
        var runFEvals: Int = 0
        var lastEvalZ: [Double] = []
        var lastEvalX: [Double] = []
        var lastEvalEnergy: Double = .nan
        var lastEvalAlEnergy: Double = .nan
        var lastEvalNormP: Double = .nan
        var lastEvalIntactS11: Double = .nan
        var lastEvalIntactS22: Double = .nan
        var lastEvalIntactVM: Double = .nan
        var lastEvalIntactS11Std: Double = .nan
        var lastEvalIntactS22Std: Double = .nan
        var lastEvalIntactVMStd: Double = .nan
        var lastEvalIntactFrac: Double = .nan

        init(
            model: BilayerFracture2DModel,
            mu: Double,
            alphaLower: [Double],
            lamLo: [Double],
            lamHi: [Double],
            gammaAL: Double,
            precond: Block3SPDPreconditioner,
            subPlasticHistory: J2PlasticHistory2D,
            intSlipHistory: SubstratePlasticHistory?,
            x0: [Double],
            loadStep: Int,
            outerPass: Int,
            trace: InnerTraceCollector?,
            baseFEvalCount: Int,
            useGPU: Bool,
            gpuMinElements: Int
        ) {
            self.model = model
            self.mu = mu
            self.alphaLower = alphaLower
            self.lamLo = lamLo
            self.lamHi = lamHi
            self.gammaAL = gammaAL
            self.precond = precond
            self.subPlasticHistory = subPlasticHistory
            self.intSlipHistory = intSlipHistory
            self.x0 = x0
            self.loadStep = loadStep
            self.outerPass = outerPass
            self.trace = trace
            self.baseFEvalCount = baseFEvalCount
            self.useGPU = useGPU
            self.gpuMinElements = gpuMinElements
        }
    }

    private static func minimizeBilayerWolfeMTM(
        model: BilayerFracture2DModel,
        zInit: [Double],
        mu: Double,
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        gammaAL: Double,
        precond: Block3SPDPreconditioner,
        allowAdaptiveRefresh: Bool,
        historyM: Int,
        maxIters: Int,
        gradTol: Double,
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory?,
        loadStep: Int = 0,
        outerPass: Int = 0,
        innerIterOffset: Int = 0,
        trace: InnerTraceCollector? = nil,
        useGPU: Bool = false,
        gpuMinElements: Int = MetalComputeSupport.defaultMinElements
    ) -> BilayerLBFGSResult {
        let fMesh = model.film.mesh
        let n = model.nFreeDOFs
        var xCur = zInit
        let ev0 = evalBilayerAugmentedLagrangian(
            model: model, z: xCur, mu: mu,
            alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL,
            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
            computeDiagnostics: false,
            useGPU: useGPU, gpuMinElements: gpuMinElements
        )
        var totalIters = 0
        var totalFEvals = 1
        guard ev0.valid else {
            return BilayerLBFGSResult(z: xCur, baseEval: ev0.baseEval, iters: 0, funcEvals: totalFEvals, precondNorm: .nan)
        }
        var lastBase = ev0.baseEval
        let gz0 = precond.applyHalfInverse(ev0.grad)
        var lastNormP = sqrt(max(0.0, dot(gz0, gz0)))
        if lastNormP <= gradTol {
            return BilayerLBFGSResult(z: xCur, baseEval: lastBase, iters: 0, funcEvals: totalFEvals, precondNorm: lastNormP)
        }

        var prevRunAlEnergy = ev0.alEnergy
        var lastRefreshAlpha = snapshotNodalAlpha(mesh: fMesh, z: xCur)
        var itersRemaining = max(1, maxIters)
        var refreshesUsed = 0
        let maxRefreshes = allowAdaptiveRefresh ? (precond.usesCoupledLDU ? 8 : 6) : 1

        let cCallback: vc_wolfe_fg_callback = { zPtr, nCount, outF, outG, shouldStop, rawCtx in
            guard let zPtr, let outF, let outG, let shouldStop, let rawCtx else { return }
            let ctx = Unmanaged<BilayerWolfeCallbackContext>.fromOpaque(rawCtx).takeUnretainedValue()
            let nInt = Int(nCount)
            var zArr = [Double](repeating: 0.0, count: nInt)
            for i in 0..<nInt { zArr[i] = zPtr[i] }

            let dx = ctx.precond.applyHalfInverseTranspose(zArr)
            var xArr = [Double](repeating: 0.0, count: nInt)
            vDSP_vaddD(ctx.x0, 1, dx, 1, &xArr, 1, vDSP_Length(nInt))

            let ev = PhaseFieldLBFGSSolver.evalBilayerAugmentedLagrangian(
                model: ctx.model,
                z: xArr,
                mu: ctx.mu,
                alphaLower: ctx.alphaLower,
                lamLo: ctx.lamLo,
                lamHi: ctx.lamHi,
                gamma: ctx.gammaAL,
                subPlasticHistory: ctx.subPlasticHistory,
                intSlipHistory: ctx.intSlipHistory,
                computeDiagnostics: (ctx.trace?.isActive == true),
                useGPU: ctx.useGPU,
                gpuMinElements: ctx.gpuMinElements
            )
            ctx.runFEvals += 1
            guard ev.valid else {
                outF.pointee = 1e30
                for i in 0..<nInt { outG[i] = 0.0 }
                shouldStop.pointee = 1
                return
            }

            let gz = ctx.precond.applyHalfInverse(ev.grad)
            outF.pointee = ev.alEnergy
            for i in 0..<nInt { outG[i] = gz[i] }

            if ctx.trace?.isActive == true {
                var normSq = 0.0
                vDSP_dotprD(gz, 1, gz, 1, &normSq, vDSP_Length(nInt))
                ctx.lastEvalZ = zArr
                ctx.lastEvalX = xArr
                ctx.lastEvalEnergy = ev.baseEval.energy
                ctx.lastEvalAlEnergy = ev.alEnergy
                ctx.lastEvalNormP = sqrt(max(0.0, normSq))
                ctx.lastEvalIntactS11 = ev.baseEval.intactStress11
                ctx.lastEvalIntactS22 = ev.baseEval.intactStress22
                ctx.lastEvalIntactVM = ev.baseEval.intactVonMises
                ctx.lastEvalIntactS11Std = ev.baseEval.intactStress11Std
                ctx.lastEvalIntactS22Std = ev.baseEval.intactStress22Std
                ctx.lastEvalIntactVMStd = ev.baseEval.intactVonMisesStd
                ctx.lastEvalIntactFrac = ev.baseEval.intactAreaFraction
            }

            if Task.isCancelled {
                shouldStop.pointee = 1
            }
        }

        let cStepCallback: vc_wolfe_step_callback = { zPtr, nCount, fVal, rawCtx in
            guard let zPtr, let rawCtx else { return }
            let ctx = Unmanaged<BilayerWolfeCallbackContext>.fromOpaque(rawCtx).takeUnretainedValue()
            guard let trace = ctx.trace, trace.isActive else { return }
            let nInt = Int(nCount)
            var matched = (ctx.lastEvalZ.count == nInt && ctx.lastEvalX.count == nInt)
            if matched {
                for i in 0..<nInt {
                    if zPtr[i] != ctx.lastEvalZ[i] {
                        matched = false
                        break
                    }
                }
            }
            let xArr: [Double]
            let energyVal: Double
            let alVal: Double
            let gNormVal: Double
            let s11IntVal: Double
            let s22IntVal: Double
            let vmIntVal: Double
            let s11StdVal: Double
            let s22StdVal: Double
            let vmStdVal: Double
            let fracIntVal: Double
            if matched {
                xArr = ctx.lastEvalX
                energyVal = ctx.lastEvalEnergy
                alVal = ctx.lastEvalAlEnergy
                gNormVal = ctx.lastEvalNormP
                s11IntVal = ctx.lastEvalIntactS11
                s22IntVal = ctx.lastEvalIntactS22
                vmIntVal = ctx.lastEvalIntactVM
                s11StdVal = ctx.lastEvalIntactS11Std
                s22StdVal = ctx.lastEvalIntactS22Std
                vmStdVal = ctx.lastEvalIntactVMStd
                fracIntVal = ctx.lastEvalIntactFrac
            } else {
                var zArr = [Double](repeating: 0.0, count: nInt)
                for i in 0..<nInt { zArr[i] = zPtr[i] }
                let dx = ctx.precond.applyHalfInverseTranspose(zArr)
                var xTmp = [Double](repeating: 0.0, count: nInt)
                vDSP_vaddD(ctx.x0, 1, dx, 1, &xTmp, 1, vDSP_Length(nInt))
                xArr = xTmp
                let ev = PhaseFieldLBFGSSolver.evalBilayerAugmentedLagrangian(
                    model: ctx.model,
                    z: xArr,
                    mu: ctx.mu,
                    alphaLower: ctx.alphaLower,
                    lamLo: ctx.lamLo,
                    lamHi: ctx.lamHi,
                    gamma: ctx.gammaAL,
                    subPlasticHistory: ctx.subPlasticHistory,
                    intSlipHistory: ctx.intSlipHistory,
                    computeDiagnostics: true
                )
                ctx.runFEvals += 1
                if ev.valid {
                    let gz = ctx.precond.applyHalfInverse(ev.grad)
                    var normSq = 0.0
                    vDSP_dotprD(gz, 1, gz, 1, &normSq, vDSP_Length(nInt))
                    energyVal = ev.baseEval.energy
                    alVal = ev.alEnergy
                    gNormVal = sqrt(max(0.0, normSq))
                    s11IntVal = ev.baseEval.intactStress11
                    s22IntVal = ev.baseEval.intactStress22
                    vmIntVal = ev.baseEval.intactVonMises
                    s11StdVal = ev.baseEval.intactStress11Std
                    s22StdVal = ev.baseEval.intactStress22Std
                    vmStdVal = ev.baseEval.intactVonMisesStd
                    fracIntVal = ev.baseEval.intactAreaFraction
                } else {
                    energyVal = fVal
                    alVal = fVal
                    gNormVal = .nan
                    s11IntVal = .nan
                    s22IntVal = .nan
                    vmIntVal = .nan
                    s11StdVal = .nan
                    s22StdVal = .nan
                    vmStdVal = .nan
                    fracIntVal = .nan
                }
            }
            let iterIdx = ctx.runIter
            ctx.runIter += 1
            trace.recordBilayerStep(
                model: ctx.model,
                loadStep: ctx.loadStep,
                mu: ctx.mu,
                outerPass: ctx.outerPass,
                innerIter: iterIdx,
                funcEvals: ctx.baseFEvalCount + ctx.runFEvals,
                energy: energyVal,
                alEnergy: alVal,
                gradNorm: gNormVal,
                gammaAL: ctx.gammaAL,
                z: xArr,
                alphaLower: ctx.alphaLower,
                subPlasticHistory: ctx.subPlasticHistory,
                intSlipHistory: ctx.intSlipHistory,
                intactStress11: s11IntVal,
                intactStress22: s22IntVal,
                intactVonMises: vmIntVal,
                intactStress11Std: s11StdVal,
                intactStress22Std: s22StdVal,
                intactVonMisesStd: vmStdVal,
                intactAreaFraction: fracIntVal,
                forceFrame: false
            )
        }

        let wantStepCB = (trace?.isActive == true)
        var runIterBase = 0
        while itersRemaining > 0 && !Task.isCancelled {
            let runBudget: Int
            if allowAdaptiveRefresh {
                runBudget = precond.usesCoupledLDU
                    ? min(itersRemaining, max(120, min(200, maxIters / 3)))
                    : min(itersRemaining, max(180, maxIters / 2))
            } else {
                runBudget = itersRemaining
            }
            let ctx = BilayerWolfeCallbackContext(
                model: model, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi,
                gammaAL: gammaAL, precond: precond,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                x0: xCur, loadStep: loadStep, outerPass: outerPass, trace: trace,
                baseFEvalCount: (trace?.totalFEvalsCount ?? 0) + totalFEvals,
                useGPU: useGPU, gpuMinElements: gpuMinElements
            )
            ctx.runIter = runIterBase
            var zTrans = [Double](repeating: 0.0, count: n)
            var itersOut: Int32 = 0
            var nfevOut: Int32 = 0
            var termOut: Int32 = 0

            let opaque = Unmanaged.passUnretained(ctx).toOpaque()
            _ = vc_wolfe_minlbfgs(
                Int32(n),
                &zTrans,
                Int32(max(3, min(60, historyM))),
                gradTol,
                0.0,
                0.0,
                Int32(runBudget),
                cCallback,
                wantStepCB ? cStepCallback : nil,
                opaque,
                &itersOut,
                &nfevOut,
                &termOut
            )

            runIterBase = ctx.runIter
            let iterDelta = Int(itersOut)
            totalIters += iterDelta
            totalFEvals += Int(nfevOut) + max(0, ctx.runFEvals - Int(nfevOut))
            itersRemaining -= max(1, iterDelta)

            let xPrev = xCur
            let dx = precond.applyHalfInverseTranspose(zTrans)
            vDSP_vaddD(xCur, 1, dx, 1, &xCur, 1, vDSP_Length(n))

            let evAcc = evalBilayerAugmentedLagrangian(
                model: model, z: xCur, mu: mu,
                alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                computeDiagnostics: false,
                useGPU: useGPU, gpuMinElements: gpuMinElements
            )
            totalFEvals += 1
            guard evAcc.valid else {
                xCur = xPrev
                lastNormP = Double.infinity
                break
            }
            lastBase = evAcc.baseEval
            let gzAcc = precond.applyHalfInverse(evAcc.grad)
            lastNormP = sqrt(max(0.0, dot(gzAcc, gzAcc)))

            if lastNormP <= gradTol || itersRemaining <= 0 || Task.isCancelled {
                break
            }

            let stalledEarly = (iterDelta < runBudget)
            let energyImproved = (evAcc.alEnergy < prevRunAlEnergy - 1e-12 * max(1.0, abs(prevRunAlEnergy)))
            prevRunAlEnergy = evAcc.alEnergy
            let maxAlphaShift = maxNodalAlphaShift(mesh: fMesh, z: xCur, ref: lastRefreshAlpha)

            if allowAdaptiveRefresh {
                if refreshesUsed >= maxRefreshes { break }
                if stalledEarly && !energyImproved && iterDelta == 0 { break }
                let fullRefreshThresh = precond.usesCoupledLDU ? 0.04 : 0.06
                if maxAlphaShift > fullRefreshThresh || stalledEarly {
                    let alDiag = buildALDiagWeights(mesh: fMesh, z: xCur, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL)
                    precond.refresh(
                        model: model, zRef: xCur, muRef: mu, alphaDiagExtra: alDiag,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                    )
                    lastRefreshAlpha = snapshotNodalAlpha(mesh: fMesh, z: xCur)
                } else if precond.usesCoupledLDU && (maxAlphaShift > 0.005 || precond.needsCouplingRefresh(muRef: mu)) {
                    precond.refreshCouplingOnly(model: model, zRef: xCur, muRef: mu)
                }
                refreshesUsed += 1
            } else {
                if stalledEarly && energyImproved && refreshesUsed < 1 && itersRemaining >= 15 {
                    refreshesUsed += 1
                } else {
                    break
                }
            }
        }

        return BilayerLBFGSResult(z: xCur, baseEval: lastBase, iters: totalIters, funcEvals: totalFEvals, precondNorm: lastNormP)
    }

    private static func solveBilayerLoadStepAL(
        model: BilayerFracture2DModel,
        zInit: [Double],
        mu: Double,
        alphaLower: [Double],
        precond: Block3SPDPreconditioner,
        options: PhaseFieldLBFGSOptions,
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory?,
        loadStep: Int = 0,
        trace: InnerTraceCollector? = nil
    ) -> (z: [Double], baseEval: BilayerFracture2DModel.BilayerGradientEval, iters: Int, fEvals: Int, maxViolation: Double, finalGradNorm: Double, kktGradNorm: Double, converged: Bool) {
        let fMesh = model.film.mesh
        let nA = fMesh.nNodes
        let allowRefresh = options.preconditioner.allowsAdaptiveRefresh

        let gammaBase = 80.0 * max(1e-12, model.film.gc / max(1e-5, model.film.ell))
        var gamma = gammaBase
        var lamLo = [Double](repeating: 0.0, count: nA)
        var lamHi = [Double](repeating: 0.0, count: nA)
        var z = zInit
        var totalIters = 0
        var totalFEvals = 0
        var lastBase = model.evalEnergyAndGradient(
            zFree: z, mu: mu, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
            computeDiagnostics: false,
            useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
        )
        totalFEvals += 1
        trace?.totalFEvalsCount += 1
        var maxViol = computeMaxBoundViolation(mesh: fMesh, z: z, alphaLower: alphaLower)
        var lastPrecondNorm = Double.infinity
        var stepConverged = false

        var hasActiveMultipliers = false
        if lastBase.valid {
            hasActiveMultipliers = warmStartALMultipliers(
                mesh: fMesh, z: z, gradient: lastBase.gradient,
                alphaLower: alphaLower, lamLo: &lamLo, lamHi: &lamHi
            )
        }
        var maxPDViol = computeALPrimalDualError(
            mesh: fMesh, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma
        )
        if allowRefresh {
            let alDiag0 = buildALDiagWeights(mesh: fMesh, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
            if precond.needsMechanicalRefresh(
                zRef: z, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
            ) {
                precond.refresh(
                    model: model, zRef: z, muRef: mu, alphaDiagExtra: alDiag0,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                )
            } else if precond.needsAlphaRefresh(alDiag0) {
                precond.refreshAlphaOnly(model: model, zRef: z, muRef: mu, alphaDiagExtra: alDiag0)
                if precond.needsCouplingRefresh(muRef: mu) {
                    precond.refreshCouplingOnly(model: model, zRef: z, muRef: mu)
                }
            } else if precond.needsCouplingRefresh(muRef: mu) {
                precond.refreshCouplingOnly(model: model, zRef: z, muRef: mu)
            }
        }

        let initViol = max(maxViol, maxPDViol)
        var prevAlEnergy = lastBase.valid
            ? computeALScalarEnergy(mesh: fMesh, z: z, baseEnergy: lastBase.energy, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
            : Double.infinity
        var prevPrecondNorm = Double.infinity

        let maxOuter = max(1, options.alMaxOuter)
        let (perPassMax, maxTotalStepIters, maxTotalPasses) = resolveStepIterationBudget(options: options)
        var lastOuterPass = 0

        for outer in 0..<maxTotalPasses {
            if Task.isCancelled || totalIters >= maxTotalStepIters { break }
            lastOuterPass = outer

            let remainingStepIters = max(1, maxTotalStepIters - totalIters)
            let innerTol = (outer == 0 && initViol > options.alConstraintTol) ? max(options.gradTol, 1e-4) : options.gradTol
            let innerBudget = min(remainingStepIters, perPassMax)

            var res: BilayerLBFGSResult
            let effectiveALBackend: PhaseFieldLBFGSBackend =
                (options.backend == .wolfeMTM && PhaseFieldLBFGSBackend.isWolfeBackendAvailable && !precond.usesGMG)
                ? .wolfeMTM : .nativeSwift
            switch effectiveALBackend {
            case .nativeSwift:
                res = minimizeBilayerPreconditionedLBFGS(
                    model: model, zInit: z, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi,
                    gammaAL: gamma, precond: precond, allowAdaptiveRefresh: allowRefresh,
                    historyM: options.historyM, maxIters: innerBudget, gradTol: innerTol,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                    loadStep: loadStep, outerPass: outer, trace: trace,
                    useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
                )
                totalIters += res.iters
                totalFEvals += res.funcEvals
                trace?.totalFEvalsCount += res.funcEvals
            case .wolfeMTM:
                if PhaseFieldLBFGSBackend.isWolfeBackendAvailable {
                    res = minimizeBilayerWolfeMTM(
                        model: model, zInit: z, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi,
                        gammaAL: gamma, precond: precond, allowAdaptiveRefresh: allowRefresh,
                        historyM: options.historyM, maxIters: innerBudget, gradTol: innerTol,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                        loadStep: loadStep, outerPass: outer, trace: trace,
                        useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
                    )
                    totalIters += res.iters
                    totalFEvals += res.funcEvals
                    trace?.totalFEvalsCount += res.funcEvals
                    if Task.isCancelled {
                        return (z, lastBase, totalIters, totalFEvals, maxViol, lastPrecondNorm, .nan, false)
                    }
                    let curPassAl = res.baseEval.valid
                        ? computeALScalarEnergy(mesh: fMesh, z: res.z, baseEnergy: res.baseEval.energy, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
                        : prevAlEnergy
                    let alDrop = prevAlEnergy - curPassAl
                    if totalIters < maxTotalStepIters && (!res.baseEval.valid || !res.precondNorm.isFinite
                        || (res.iters < max(4, innerBudget / 12)
                            && res.precondNorm > options.gradTol * 1.15
                            && alDrop <= 1e-12 * max(1.0, abs(prevAlEnergy))))
                    {
                        let rescueStart = res.baseEval.valid ? res.z : z
                        let natRes = minimizeBilayerPreconditionedLBFGS(
                            model: model, zInit: rescueStart, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi,
                            gammaAL: gamma, precond: precond, allowAdaptiveRefresh: allowRefresh,
                            historyM: options.historyM, maxIters: max(1, min(maxTotalStepIters - totalIters, min(80, max(30, innerBudget / 3)))), gradTol: innerTol,
                            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                            loadStep: loadStep, outerPass: outer, innerIterOffset: res.iters, trace: trace,
                            useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
                        )
                        res.z = natRes.z
                        res.baseEval = natRes.baseEval
                        res.iters += natRes.iters
                        res.funcEvals += natRes.funcEvals
                        res.precondNorm = natRes.precondNorm
                        totalIters += natRes.iters
                        totalFEvals += natRes.funcEvals
                        trace?.totalFEvalsCount += natRes.funcEvals
                    }
                } else {
                    res = minimizeBilayerPreconditionedLBFGS(
                        model: model, zInit: z, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi,
                        gammaAL: gamma, precond: precond, allowAdaptiveRefresh: allowRefresh,
                        historyM: options.historyM, maxIters: innerBudget, gradTol: innerTol,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                        loadStep: loadStep, outerPass: outer, trace: trace,
                        useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
                    )
                    totalIters += res.iters
                    totalFEvals += res.funcEvals
                    trace?.totalFEvalsCount += res.funcEvals
                }
            }
            z = res.z
            lastBase = res.baseEval
            lastPrecondNorm = res.precondNorm
            if Task.isCancelled {
                return (z, lastBase, totalIters, totalFEvals, maxViol, lastPrecondNorm, .nan, false)
            }

            let prevViol = (outer == 0) ? Double.infinity : max(maxViol, maxPDViol)
            maxViol = computeMaxBoundViolation(mesh: fMesh, z: z, alphaLower: alphaLower)
            maxPDViol = computeALPrimalDualError(mesh: fMesh, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)

            stepConverged = (maxViol <= options.alConstraintTol && maxPDViol <= options.alConstraintTol && res.precondNorm <= options.gradTol * 1.15)
            if stepConverged {
                break
            }

            let curAlEnergy = lastBase.valid
                ? computeALScalarEnergy(mesh: fMesh, z: z, baseEnergy: lastBase.energy, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
                : prevAlEnergy
            let alEnergyDrop = prevAlEnergy - curAlEnergy
            let curCompViol = max(maxViol, maxPDViol)
            let madeProgress = (alEnergyDrop > 1e-8 * max(1.0, abs(prevAlEnergy)))
                || (res.precondNorm < 0.80 * prevPrecondNorm)
                || (curCompViol > options.alConstraintTol && curCompViol < 0.80 * prevViol)
            prevAlEnergy = curAlEnergy
            prevPrecondNorm = res.precondNorm

            if outer + 1 >= maxTotalPasses || totalIters >= maxTotalStepIters { break }
            if outer + 1 >= maxOuter && !madeProgress { break }

            var multipliersOrGammaUpdated = false
            if curCompViol > options.alConstraintTol * 0.5 || hasActiveMultipliers {
                var stillActive = false
                for nd in 0..<nA {
                    let aVal = z[fMesh.alphaNodeToCoupled[nd]]
                    let nLo = max(0.0, lamLo[nd] + gamma * (alphaLower[nd] - aVal))
                    let nHi = max(0.0, lamHi[nd] + gamma * (aVal - 1.0))
                    lamLo[nd] = nLo
                    lamHi[nd] = nHi
                    if nLo > 0.0 || nHi > 0.0 { stillActive = true }
                }
                hasActiveMultipliers = stillActive
                multipliersOrGammaUpdated = true
            }

            if maxViol > options.alConstraintTol && maxViol > 0.20 * prevViol {
                gamma = min(gammaBase * 1e4, gamma * 4.0)
                multipliersOrGammaUpdated = true
            }
            if multipliersOrGammaUpdated && lastBase.valid {
                prevAlEnergy = computeALScalarEnergy(mesh: fMesh, z: z, baseEnergy: lastBase.energy, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
            }

            if allowRefresh {
                let alDiag = buildALDiagWeights(mesh: fMesh, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
                if precond.needsMechanicalRefresh(
                    zRef: z, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                ) || (!multipliersOrGammaUpdated && res.iters < innerBudget / 2) {
                    precond.refresh(
                        model: model, zRef: z, muRef: mu, alphaDiagExtra: alDiag,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                    )
                } else if precond.needsAlphaRefresh(alDiag) {
                    precond.refreshAlphaOnly(
                        model: model, zRef: z, muRef: mu, alphaDiagExtra: alDiag
                    )
                    if precond.needsCouplingRefresh(muRef: mu) {
                        precond.refreshCouplingOnly(model: model, zRef: z, muRef: mu)
                    }
                } else if precond.needsCouplingRefresh(muRef: mu) {
                    precond.refreshCouplingOnly(model: model, zRef: z, muRef: mu)
                }
            }
        }

        if Task.isCancelled { return (z, lastBase, totalIters, totalFEvals, maxViol, lastPrecondNorm, .nan, false) }

        projectAndSnapALBounds(
            mesh: fMesh, z: &z, alphaLower: alphaLower,
            lamLo: lamLo, lamHi: lamHi,
            lastGradient: lastBase.valid ? lastBase.gradient : nil,
            snapTol: options.alConstraintTol
        )
        lastBase = model.evalEnergyAndGradient(
            zFree: z, mu: mu, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
        )
        totalFEvals += 1
        trace?.totalFEvalsCount += 1
        var kktFinNorm = Double.nan
        if lastBase.valid {
            var gProj = lastBase.gradient
            for nd in 0..<nA {
                let da = fMesh.alphaNodeToCoupled[nd]
                let a = z[da]
                if a <= alphaLower[nd] + 1e-12 && gProj[da] > 0.0 {
                    gProj[da] = 0.0
                } else if a >= 1.0 - 1e-12 && gProj[da] < 0.0 {
                    gProj[da] = 0.0
                }
            }
            kktFinNorm = precond.preconditionedNorm(gProj)
        }
        if let trace, trace.isActive, lastBase.valid, (totalIters > 0 || loadStep == 0) {
            trace.recordBilayerStep(
                model: model,
                loadStep: loadStep,
                mu: mu,
                outerPass: lastOuterPass,
                innerIter: totalIters,
                funcEvals: trace.totalFEvalsCount,
                energy: lastBase.energy,
                alEnergy: lastBase.energy,
                gradNorm: kktFinNorm,
                gammaAL: gamma,
                z: z,
                alphaLower: alphaLower,
                subPlasticHistory: subPlasticHistory,
                intSlipHistory: intSlipHistory,
                intactStress11: lastBase.intactStress11,
                intactStress22: lastBase.intactStress22,
                intactVonMises: lastBase.intactVonMises,
                intactStress11Std: lastBase.intactStress11Std,
                intactStress22Std: lastBase.intactStress22Std,
                intactVonMisesStd: lastBase.intactVonMisesStd,
                intactAreaFraction: lastBase.intactAreaFraction,
                forceFrame: true
            )
        }

        return (z, lastBase, totalIters, totalFEvals, maxViol, lastPrecondNorm, kktFinNorm, stepConverged)
    }

    /// Run a complete quasi-static load sweep `muMin -> muMax` for the 5-DOF Coupled Bilayer model
    /// (`BilayerFracture2DModel`) using 3-block SPD Cholesky preconditioned L-BFGS + Augmented Lagrangian.
    public static func runBilayerQuasiStatic(
        model: BilayerFracture2DModel,
        options: PhaseFieldLBFGSOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil,
        onInnerEvent: (@Sendable (InnerStepLiveEvent) -> Void)? = nil
    ) -> (tree: BifurcationTree, stats: PhaseFieldLBFGSStats) {
        let t0 = Date()
        var tree = BifurcationTree()
        let film = model.film
        let fMesh = film.mesh

        let muLo = max(0.0, min(options.muMin, options.muMax))
        let muHi = max(muLo + 1e-3, max(options.muMin, options.muMax))
        let nBaseSteps = max(4, min(5000, options.nLoadSteps))

        let useTRON = options.useNewtonTR
        onProgress?(ExplorationProgress(
            fraction: 0.04,
            statusText: useTRON
                ? "Preparing Bilayer 5-DOF Newton-TR (TRON) solver (\(options.preconditioner.rawValue), \(model.nFreeDOFs) DOFs)..."
                : "Factoring coupled 2-block SPD Hessian preconditioner (\(options.preconditioner.rawValue), \(model.nFreeDOFs) DOFs)...",
            branchesFound: 0, secondaryBPsFound: 0
        ))
        let zZero = [Double](repeating: 0.0, count: model.nFreeDOFs)
        let precond: Block3SPDPreconditioner? = useTRON
            ? nil
            : Block3SPDPreconditioner(
                model: model, zRef: zZero, muRef: max(0.5, 0.5 * (muLo + muHi)), undamaged: true,
                kind: options.preconditioner, gmgMinNodes: options.gmgMinNodes
            )
        let tronCtx: PhaseFieldNewtonTRSolver.TRONRunContext5DOF? = useTRON
            ? PhaseFieldNewtonTRSolver.TRONRunContext5DOF(
                model: model, muRef: max(0.5, 0.5 * (muLo + muHi)), options: options
            )
            : nil

        var alphaLower = film.initialNotchAlphaLowerBound()
        var zCur = model.homogeneousState(mu: muLo)
        for nd in 0..<fMesh.nNodes {
            let da = fMesh.alphaNodeToCoupled[nd]
            zCur[da] = max(alphaLower[nd], zCur[da])
        }

        let effectiveBackend: PhaseFieldLBFGSBackend =
            (options.backend == .wolfeMTM && (!PhaseFieldLBFGSBackend.isWolfeBackendAvailable || (precond?.usesGMG == true)))
            ? .nativeSwift
            : options.backend

        let noise = makeZeroMeanNoise(count: fMesh.nNodes, seed: options.noiseSeed, areaWeights: fMesh.nodalAreaWeights)
        let noiseAmp = max(0.0, min(0.25, options.noiseAmplitude.isFinite ? options.noiseAmplitude : 0.0))

        let irrevTag = film.irreversible
            ? (film.irreversibilityMode == .crackSetThreshold ? "Irrev(α≥0.95)" : "Irrev")
            : "Rev"
        let lawTag5 = film.damageLaw.isStandardQuadraticAT1OrAT2
            ? (film.pfKind == .at1 ? "AT1" : "AT2")
            : film.damageLaw.shortBadge
        let modeTag = useTRON
            ? "Bilayer5DOF \(lawTag5) \(irrevTag) Newton-TR (\(options.preconditioner.rawValue))"
            : "Bilayer5DOF \(lawTag5) \(irrevTag) \(effectiveBackend.rawValue) (\(options.preconditioner.rawValue))"
        var branch = Branch(label: modeTag, depth: 1, modeN: 1, sign: 1, muStart: muLo)

        let nSteps = nBaseSteps
        var muPrev = muLo

        var totalIters = 0
        var totalFEvals = 0
        var worstViol = 0.0
        var unconvergedSteps = 0
        var maxStepGradNorm = 0.0
        var lastStepGradText = ""
        var subPlasticHistory = model.hasPlasticContinuumSubstrate
            ? model.makeZeroSubstratePlasticHistory()
            : J2PlasticHistory2D.zero(nGaussPoints: 0)
        var intSlipHistory: SubstratePlasticHistory? = model.usesPlasticSubstrateHistory ? model.makeZeroInterfaceSlipHistory() : nil
        var hasYieldedSubstrate = false
        var hasOneAccepted = false
        var hasTwoAccepted = false
        var zMinus2 = zCur
        var muMinus2 = muLo
        var forceMinus1 = 0.0
        var forceMinus2 = 0.0
        var prevStepSafeForSecant = false
        var stabMonitor = options.computeStability
            ? AdaptiveStabilityMonitor<MonitorSnapshotBilayer>(nFreeDOFs: model.nFreeDOFs, options: options)
            : nil
        var prevAlphaNodes = [Double](repeating: 0.0, count: fMesh.nNodes)
        var hasPrevAlpha = false

        let trace = (options.recordInnerHistory || (options.emitLiveInnerStates && onInnerEvent != nil))
            ? InnerTraceCollector(
                recordHistory: options.recordInnerHistory,
                emitLive: options.emitLiveInnerStates && onInnerEvent != nil,
                frameStride: options.innerFrameStride,
                maxFrameBytes: options.maxInnerFrameBytes,
                onLive: onInnerEvent
            )
            : nil

        var stepper = AdaptiveLoadStepper(
            muStart: muLo, muEnd: muHi, nBaseSteps: nSteps, options: options, isBuckling: false
        )

        while !stepper.isFinished(muPrev: muPrev, nBaseSteps: nSteps) && stepper.canProceed() {
            if Task.isCancelled {
                branch.stopReason = "cancelled"
                break
            }

            let stepIdx = stepper.acceptedCount
            stepper.totalAttempts += 1
            let muCur = stepper.nextTrialMu(muPrev: muPrev, nBaseSteps: nSteps)
            let frac = stepper.enabled
                ? (0.06 + 0.90 * min(1.0, abs(muCur - stepper.muStart) / max(1e-12, stepper.span)))
                : (0.06 + 0.90 * (Double(stepIdx) / Double(max(1, nSteps))))
            let stepPrefix = useTRON ? "Bilayer 5-DOF TRON step" : "Bilayer 5-DOF L-BFGS step"
            let progressLabel = stepper.enabled
                ? String(format: "%@ %d (Δ%@=%.3g, rej=%d) · %@ = %.3f (iters=%d)%@...", stepPrefix, stepIdx, model.parameterLabel, stepper.dMu, stepper.rejectedCount, model.parameterLabel, muCur, totalIters, lastStepGradText)
                : String(format: "%@ %d/%d · %@ = %.3f (iters=%d)%@...", stepPrefix, stepIdx, nSteps, model.parameterLabel, muCur, totalIters, lastStepGradText)
            onProgress?(ExplorationProgress(
                fraction: frac,
                statusText: progressLabel,
                branchesFound: 1, secondaryBPsFound: 0
            ))

            var zGuess = zCur
            var curMinA = Double.infinity, curMaxA = -Double.infinity
            for nd in 0..<fMesh.nNodes {
                let a = zCur[fMesh.alphaNodeToCoupled[nd]]
                if a < curMinA { curMinA = a }
                if a > curMaxA { curMaxA = a }
            }
            let isNearHomogeneous = film.hasTrivialBranch && (curMaxA - curMinA) < 1e-3 && !film.hasNotch
            if isNearHomogeneous {
                let aHom = film.homogeneousAlpha(mu: muCur)
                let allowNoise = (!film.damageLaw.hasElasticThreshold || aHom > 0.0 || abs(muCur) >= 0.9 * film.elasticThresholdMu)
                for nd in 0..<fMesh.nNodes {
                    let da = fMesh.alphaNodeToCoupled[nd]
                    let pert = (noiseAmp > 0.0 && muCur > 1e-6 && allowNoise) ? (noiseAmp * noise[nd]) : 0.0
                    zGuess[da] = min(1.0, max(alphaLower[nd], aHom + pert))
                }
            } else {
                for nd in 0..<fMesh.nNodes {
                    let da = fMesh.alphaNodeToCoupled[nd]
                    zGuess[da] = min(1.0, max(alphaLower[nd], zGuess[da]))
                }
            }

            if stepIdx >= 2 && hasTwoAccepted && !isNearHomogeneous && prevStepSafeForSecant
                && forceMinus1 >= forceMinus2 - 1e-9 && abs(muPrev - muMinus2) > 1e-12 {
                var ratio = min(1.5, max(0.0, (muCur - muPrev) / (muPrev - muMinus2)))
                if hasYieldedSubstrate || (intSlipHistory?.p.contains(where: { $0 > 1e-12 }) == true) {
                    ratio *= 0.7
                }
                if ratio > 1e-4 {
                    var zCand = zGuess
                    for iu in 0..<fMesh.nFreeU {
                        let d = fMesh.uSubToCoupled[iu]
                        zCand[d] = zCur[d] + ratio * (zCur[d] - zMinus2[d])
                    }
                    let nUs = model.subMesh.nFreeU
                    for iu in 0..<nUs {
                        let d = model.nFilmDOFs + iu
                        zCand[d] = zCur[d] + ratio * (zCur[d] - zMinus2[d])
                    }
                    let evGuess = model.evalEnergyAndGradient(
                        zFree: zGuess, mu: muCur, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                        computeDiagnostics: false,
                        useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
                    )
                    let evCand = model.evalEnergyAndGradient(
                        zFree: zCand, mu: muCur, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                        computeDiagnostics: false,
                        useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
                    )
                    totalFEvals += 2
                    if evGuess.valid && evCand.valid && evCand.energy < evGuess.energy {
                        zGuess = zCand
                    }
                }
            }

            func solveStep(zStart: [Double], muVal: Double, stepID: Int, useTrace: InnerTraceCollector?) -> (
                z: [Double], baseEval: BilayerFracture2DModel.BilayerGradientEval,
                iters: Int, fEvals: Int, maxViolation: Double,
                finalGradNorm: Double, kktGradNorm: Double, converged: Bool
            ) {
                if let ctx = tronCtx {
                    return PhaseFieldNewtonTRSolver.solveLoadStep5DOF(
                        model: model, zInit: zStart, mu: muVal, alphaLower: alphaLower,
                        context: ctx, options: options,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                        loadStep: stepID, trace: useTrace
                    )
                }
                return solveBilayerLoadStepAL(
                    model: model, zInit: zStart, mu: muVal, alphaLower: alphaLower,
                    precond: precond!, options: options,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                    loadStep: stepID, trace: useTrace
                )
            }

            var stepRes = solveStep(zStart: zGuess, muVal: muCur, stepID: stepIdx, useTrace: trace)
            totalIters += stepRes.iters
            totalFEvals += stepRes.fEvals
            if Task.isCancelled {
                branch.stopReason = "cancelled"
                break
            }

            let trialDeltaMu = abs(muCur - muPrev)
            if !stepRes.baseEval.valid && stepIdx > 0 && !stepper.canCutBack(trialDeltaMu: trialDeltaMu) {
                let muMid = 0.5 * (muPrev + muCur)
                let midRes = solveStep(zStart: zCur, muVal: muMid, stepID: 0, useTrace: nil)
                totalIters += midRes.iters
                totalFEvals += midRes.fEvals
                if midRes.baseEval.valid {
                    let retryRes = solveStep(zStart: midRes.z, muVal: muCur, stepID: 0, useTrace: nil)
                    totalIters += retryRes.iters
                    totalFEvals += retryRes.fEvals
                    stepRes = retryRes
                }
            }

            // León Baldelli & Maurini (2021) Algorithm 2 + Algorithm 3 incremental stability escape (5-DOF Bilayer)
            var didAlg3Escape = false
            var acceptedInc: IncrementalStabilityResult? = nil
            var capturedEscapeInc: IncrementalStabilityResult? = nil
            if options.enableAlgorithm3Escape && stepRes.baseEval.valid && model.film.irreversible && !Task.isCancelled {
                for round in 0..<3 {
                    acceptedInc = nil
                    let inc = model.evalIncrementalStability(
                        zFree: stepRes.z,
                        mu: muCur,
                        alphaLower: alphaLower,
                        subPlasticHistory: subPlasticHistory,
                        intSlipHistory: intSlipHistory,
                        kEigenpairs: 6,
                        computeSpectrumWhenStable: options.computeStability
                    )
                    if inc.isIncrementallyStable {
                        acceptedInc = inc
                        break
                    }

                    var rMaxA = 0.0
                    for nd in 0..<fMesh.nNodes {
                        let a = stepRes.z[fMesh.alphaNodeToCoupled[nd]]
                        if a > rMaxA { rMaxA = a }
                    }
                    let headroom = max(0.05, 1.0 - rMaxA)
                    var escaped = false

                    if let stepOpt = PhaseFieldStabilityAnalyzer.findOptimalEigenmodeStep(
                        zStar: stepRes.z,
                        modeCoupled: inc.modeCoupled,
                        modeDeltaAlpha: inc.modeDeltaAlpha,
                        alphaLower: alphaLower,
                        alphaNodeToCoupled: fMesh.alphaNodeToCoupled,
                        energyStar: stepRes.baseEval.energy,
                        evalEnergy: { zCand in
                            let ev = model.evalEnergyAndGradient(
                                zFree: zCand, mu: muCur, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                                computeDiagnostics: false,
                                useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
                            )
                            totalFEvals += 1
                            return ev.valid ? ev.energy : .infinity
                        }
                    ) {
                        var seeds: [[Double]] = [stepOpt.zPerturbed]
                        if !stepOpt.usedClippedFallback && abs(stepOpt.hOpt) < 0.02 * headroom {
                            for sgn in [1.0, -1.0] {
                                var zClip = zip(stepRes.z, inc.modeCoupled).map { $0 + sgn * 0.20 * headroom * $1 }
                                for nd in 0..<fMesh.nNodes {
                                    let da = fMesh.alphaNodeToCoupled[nd]
                                    zClip[da] = min(1.0, max(alphaLower[nd], zClip[da]))
                                }
                                seeds.append(zClip)
                            }
                        }
                        for zSeed in seeds {
                            let candRes = solveStep(zStart: zSeed, muVal: muCur, stepID: stepIdx, useTrace: trace)
                            totalIters += candRes.iters
                            totalFEvals += candRes.fEvals
                            if candRes.baseEval.valid && candRes.baseEval.energy < stepRes.baseEval.energy - 1e-9 {
                                stepRes = candRes
                                didAlg3Escape = true
                                escaped = true
                                break
                            }
                        }
                    }

                    if !escaped && round == 0 {
                        for sgn in [1.0, -1.0] {
                            var zNarrow = stepRes.z
                            for nd in 0..<fMesh.nNodes {
                                let da = fMesh.alphaNodeToCoupled[nd]
                                let posPart = max(0.0, sgn * inc.modeDeltaAlpha[nd])
                                let ridge = posPart * posPart * posPart
                                zNarrow[da] = min(1.0, max(alphaLower[nd], stepRes.z[da] + 0.9 * (1.0 - stepRes.z[da]) * ridge))
                            }
                            let candRes = solveStep(zStart: zNarrow, muVal: muCur, stepID: stepIdx, useTrace: trace)
                            totalIters += candRes.iters
                            totalFEvals += candRes.fEvals
                            if candRes.baseEval.valid && candRes.baseEval.energy < stepRes.baseEval.energy - 1e-9 {
                                stepRes = candRes
                                didAlg3Escape = true
                                escaped = true
                                break
                            }
                        }
                    }
                    if escaped && capturedEscapeInc == nil && !inc.modeDeltaAlpha.isEmpty {
                        capturedEscapeInc = inc
                    }
                    if !escaped {
                        acceptedInc = inc
                        break
                    }
                }
            }

            let trialJumps = hasPrevAlpha
                ? trialAlphaJumps(zTrial: stepRes.z, prevAlphaNodes: prevAlphaNodes, mesh: fMesh)
                : (maxDeltaAlpha: 0.0, deltaMeanAlpha: 0.0)
            if stepper.shouldRejectAndCutBack(
                valid: stepRes.baseEval.valid,
                converged: stepRes.converged,
                didConicKick: didAlg3Escape,
                trialDeltaMu: trialDeltaMu,
                trialMaxDeltaAlpha: trialJumps.maxDeltaAlpha,
                trialDeltaMeanAlpha: trialJumps.deltaMeanAlpha,
                trialMaxDeltaWz: 0.0
            ) {
                trace?.rollbackLoadStep(stepIdx)
                continue
            }

            guard stepRes.baseEval.valid else {
                branch.stopReason = "eval_failed"
                break
            }
            if stepRes.maxViolation > worstViol { worstViol = stepRes.maxViolation }

            let preStepAlphaLower = alphaLower
            let preStepSubHistory = subPlasticHistory
            let preStepIntHistory = intSlipHistory
            let zBeforeStep = zCur
            let muBeforeStep = muPrev
            muPrev = muCur
            zCur = stepRes.z
            if hasOneAccepted {
                zMinus2 = zBeforeStep
                muMinus2 = muBeforeStep
                forceMinus2 = forceMinus1
                hasTwoAccepted = true
            }
            forceMinus1 = stepRes.baseEval.force
            hasOneAccepted = true
            if film.irreversible {
                switch film.irreversibilityMode {
                case .monotoneEverywhere:
                    for nd in 0..<fMesh.nNodes {
                        let da = fMesh.alphaNodeToCoupled[nd]
                        let aNew = min(1.0, max(alphaLower[nd], zCur[da]))
                        alphaLower[nd] = aNew
                        zCur[da] = aNew
                    }
                case .crackSetThreshold:
                    for nd in 0..<fMesh.nNodes {
                        let da = fMesh.alphaNodeToCoupled[nd]
                        let aNew = min(1.0, max(alphaLower[nd], zCur[da]))
                        zCur[da] = aNew
                        if aNew >= film.crackLockThreshold {
                            alphaLower[nd] = max(alphaLower[nd], aNew)
                        }
                    }
                }
            }

            let subFields = model.nodalSubstrateFields(
                zFree: zCur, mu: muCur,
                subPlasticHistory: preStepSubHistory,
                intSlipHistory: preStepIntHistory
            )
            if model.hasPlasticContinuumSubstrate || model.usesPlasticSubstrateHistory {
                let committed = model.commitHistory(
                    zFree: zCur, mu: muCur,
                    subPlasticHistory: preStepSubHistory,
                    intSlipHistory: preStepIntHistory
                )
                subPlasticHistory = committed.substrate
                intSlipHistory = committed.interface
                if model.hasPlasticContinuumSubstrate && !hasYieldedSubstrate {
                    hasYieldedSubstrate = subPlasticHistory.p.contains { $0 > 1e-12 }
                }
            }

            if stepRes.baseEval.valid {
                let maxDeltaAlpha = trialJumps.maxDeltaAlpha
                for nd in 0..<fMesh.nNodes {
                    prevAlphaNodes[nd] = zCur[fMesh.alphaNodeToCoupled[nd]]
                }
                hasPrevAlpha = true
                prevStepSafeForSecant = (!didAlg3Escape && stepRes.converged && maxDeltaAlpha <= 0.05)

                var kappaRaw = Double.nan
                var kappaH1 = Double.nan
                var nNeg = -1
                var lowestEigs: [Double] = []
                var stabilityComputed = false

                if var mon = stabMonitor, !Task.isCancelled {
                    let jumped = mon.recordStepDeltaAndCheckJump(
                        stepIdx: stepIdx, mu: muCur, stress: stepRes.baseEval.force, maxDeltaAlpha: maxDeltaAlpha,
                        normalizeByDeltaMu: stepper.enabled
                    )
                    if jumped {
                        let retroList = mon.uncomputedRetroEntries(beforeStep: stepIdx)
                        for entry in retroList {
                            if Task.isCancelled { break }
                            let res = evaluateLBFGSStabilityBilayer(
                                model: model,
                                z: entry.payload.z,
                                mu: entry.payload.mu,
                                preStepAlphaLower: entry.payload.preStepAlphaLower,
                                preStepSubHistory: entry.payload.preStepSubHistory,
                                preStepIntHistory: entry.payload.preStepIntHistory
                            )
                            if Task.isCancelled { break }
                            let oldPt = branch.points[entry.pointIndex]
                            let patched = BranchPoint(
                                id: oldPt.id,
                                mu: oldPt.mu,
                                w: oldPt.w,
                                energy: oldPt.energy,
                                force: oldPt.force,
                                ampS: oldPt.ampS,
                                kappaRaw: res.kappaRaw,
                                kappaH1: res.kappaH1,
                                nNeg: res.nNeg,
                                tMu: oldPt.tMu,
                                isFold: oldPt.isFold,
                                lowestEigs: res.lowestEigs,
                                extra: oldPt.extra,
                                substrateSlip: oldPt.substrateSlip,
                                substratePlasticStrain: oldPt.substratePlasticStrain,
                                substrateVonMises: oldPt.substrateVonMises,
                                escapeEigenmode: oldPt.escapeEigenmode,
                                escapeLambda1: oldPt.escapeLambda1,
                                escapeNNeg: oldPt.escapeNNeg
                            )
                            branch.points[entry.pointIndex] = patched
                            trace?.emitPatchedBranchPoint(patched, at: entry.pointIndex, loadStep: entry.stepIdx)
                            mon.markRetroComputed(pointIndex: entry.pointIndex)
                        }
                        mon.startNewBranch(at: stepIdx)
                    }

                    let isFinal = stepper.enabled
                        ? (abs(muCur - muHi) <= 1e-12 * max(1.0, stepper.span))
                        : (stepIdx == nSteps)
                    if mon.shouldEvaluateCurrent(stepIdx: stepIdx, isFinalStep: isFinal, jumped: jumped) && !Task.isCancelled {
                        if let cached = acceptedInc, !cached.eigenvalues.isEmpty, cached.nNeg >= 0 {
                            kappaRaw = cached.eigenvalues.first ?? .nan
                            kappaH1 = kappaRaw
                            nNeg = cached.nNeg
                            lowestEigs = Array(cached.eigenvalues.prefix(4))
                            stabilityComputed = true
                            if kappaRaw.isFinite {
                                mon.updateRefinement(stepIdx: stepIdx, lambdaMin: kappaRaw, freeCount: cached.freeCoupledDOFs)
                            }
                        } else {
                            let res = evaluateLBFGSStabilityBilayer(
                                model: model,
                                z: zCur,
                                mu: muCur,
                                preStepAlphaLower: preStepAlphaLower,
                                preStepSubHistory: preStepSubHistory,
                                preStepIntHistory: preStepIntHistory
                            )
                            if !Task.isCancelled {
                                kappaRaw = res.kappaRaw
                                kappaH1 = res.kappaH1
                                nNeg = res.nNeg
                                lowestEigs = res.lowestEigs
                                stabilityComputed = true
                                if kappaRaw.isFinite {
                                    mon.updateRefinement(stepIdx: stepIdx, lambdaMin: kappaRaw, freeCount: res.freeCount)
                                }
                            }
                        }
                    }

                    let ptIdx = branch.points.count
                    mon.pushKept(
                        stepIdx: stepIdx,
                        pointIndex: ptIdx,
                        payload: MonitorSnapshotBilayer(
                            z: zCur, mu: muCur,
                            preStepAlphaLower: preStepAlphaLower,
                            preStepSubHistory: preStepSubHistory,
                            preStepIntHistory: preStepIntHistory
                        ),
                        computed: stabilityComputed
                    )
                    stabMonitor = mon
                }

                var extra = model.stateExtra(from: stepRes.baseEval, zFree: zCur, mu: muCur)
                extra.solverGradNorm = stepRes.finalGradNorm
                extra.solverKKTGradNorm = stepRes.kktGradNorm
                extra.solverMaxViol = stepRes.maxViolation
                extra.solverIters = Double(stepRes.iters)
                extra.solverConverged = stepRes.converged ? 1.0 : 0.0
                if !stepRes.converged { unconvergedSteps += 1 }
                if stepRes.finalGradNorm.isFinite && stepRes.finalGradNorm > maxStepGradNorm {
                    maxStepGradNorm = stepRes.finalGradNorm
                }
                if stepRes.finalGradNorm.isFinite {
                    let sym = stepRes.converged ? "✓" : "⚠"
                    lastStepGradText = String(format: " · ‖g‖_P=%.2e%@", stepRes.finalGradNorm, sym)
                }
                let zHom = model.homogeneousState(mu: muCur)
                let ampEst = model.normS(zip(zCur, zHom).map(-))
                let bp = BranchPoint(
                    mu: muCur,
                    w: zCur,
                    energy: stepRes.baseEval.energy,
                    force: stepRes.baseEval.force,
                    ampS: ampEst,
                    kappaRaw: kappaRaw,
                    kappaH1: kappaH1,
                    nNeg: nNeg,
                    tMu: 1.0,
                    isFold: false,
                    lowestEigs: lowestEigs,
                    extra: extra,
                    substrateSlip: subFields.slip,
                    substratePlasticStrain: subFields.plasticStrain,
                    substrateVonMises: subFields.vonMises,
                    escapeEigenmode: capturedEscapeInc.map { $0.modeDeltaAlpha.map(Float.init) },
                    escapeLambda1: capturedEscapeInc?.eigenvalues.first,
                    escapeNNeg: capturedEscapeInc?.nNeg
                )
                branch.points.append(bp)
                trace?.emitCompletedBranchPoint(bp, loadStep: stepIdx)
                stepper.recordAcceptedAndAdjust(
                    converged: stepRes.converged,
                    iters: stepRes.iters,
                    maxDeltaAlpha: maxDeltaAlpha,
                    didJumpOrKick: didAlg3Escape,
                    maxDeltaWz: 0.0
                )
            }
        }

        if branch.stopReason.isEmpty {
            branch.stopReason = stepper.isFinished(muPrev: muPrev, nBaseSteps: nSteps) ? "mu_bounds" : "max_steps"
        }
        tree.branches.append(branch)
        let elapsed = Date().timeIntervalSince(t0)
        tree.elapsedSeconds = elapsed

        let gpuWasActive = options.useGPUAcceleration
            && !(options.recordInnerHistory || options.emitLiveInnerStates)
            && model.gpuAccelerationStatus(minElements: options.gpuMinElements).supported
        let stats = PhaseFieldLBFGSStats(
            totalLoadSteps: max(0, branch.points.count - 1),
            totalLBFGSIters: totalIters,
            totalFunctionEvals: totalFEvals,
            preconditionerRefreshes: tronCtx?.factorizationCount ?? precond?.refreshCount ?? 0,
            maxConstraintViolation: worstViol,
            elapsedSeconds: elapsed,
            innerRecords: trace?.records ?? [],
            innerFrames: trace?.frames ?? [],
            unconvergedSteps: unconvergedSteps,
            maxStepGradNorm: branch.points.isEmpty ? .nan : maxStepGradNorm,
            usedGPUAcceleration: gpuWasActive,
            rejectedLoadSteps: stepper.rejectedCount,
            usedGeometricMultigrid: tronCtx?.usedGMG ?? precond?.usesGMG ?? false,
            totalCGIters: tronCtx?.totalCGIters ?? 0,
            usedNewtonTR: useTRON
        )
        return (tree, stats)
    }

    // MARK: - MTM-Style Shifted-Cholesky Adaptive & Retroactive Stability Monitor

    private struct MonitorSnapshot3DOF {
        let z: [Double]
        let mu: Double
        let preStepAlphaLower: [Double]
        let preStepSubHistory: SubstratePlasticHistory?
    }

    private struct MonitorSnapshotBilayer {
        let z: [Double]
        let mu: Double
        let preStepAlphaLower: [Double]
        let preStepSubHistory: J2PlasticHistory2D
        let preStepIntHistory: SubstratePlasticHistory?
    }

    /// Mirrors MTM `StabilityMonitor`: stride scheduling, saddle-node `lambda_min^2` adaptive refinement,
    /// median-increment stress-drop detection, and bounded retroactive pre-jump evaluation.
    private struct AdaptiveStabilityMonitor<Payload> {
        struct KeptEntry {
            let stepIdx: Int
            let pointIndex: Int
            let payload: Payload
            var computed: Bool
        }

        let every: Int
        let retroDepth: Int
        private let refineFraction: Double = 0.2
        private let refineAhead: Double = 2.0
        private let jumpTol: Double = 2.0
        private let deltaAlphaJumpThreshold: Double = 0.15

        private var lambdaRef: Double? = nil
        private var lastFreeCount: Int = -1
        private var lastCheckedStep: Int = -1
        private var lastLambda: Double = 0.0
        private var refining: Bool = false
        private var branchStartStep: Int = 0

        private var havePrevStress: Bool = false
        private var prevMu: Double = 0.0
        private var prevStress: Double = 0.0
        private var positiveIncrements: [Double] = []
        private var incrementWritePos: Int = 0
        private var kept: [KeptEntry] = []

        init(nFreeDOFs: Int, options: PhaseFieldLBFGSOptions) {
            if let explicitEvery = options.stabilityEvery {
                self.every = max(1, explicitEvery)
                self.retroDepth = max(0, options.stabilityRetroDepth)
            } else if nFreeDOFs <= 3_600 {
                self.every = 1
                self.retroDepth = 0
            } else if nFreeDOFs <= 16_000 {
                self.every = 3
                self.retroDepth = max(3, options.stabilityRetroDepth)
            } else if nFreeDOFs <= 60_000 {
                self.every = 5
                self.retroDepth = max(4, options.stabilityRetroDepth)
            } else {
                self.every = 8
                self.retroDepth = max(4, options.stabilityRetroDepth)
            }
        }

        mutating func recordStepDeltaAndCheckJump(
            stepIdx: Int,
            mu: Double,
            stress: Double,
            maxDeltaAlpha: Double,
            normalizeByDeltaMu: Bool = false
        ) -> Bool {
            var stressJumpDetected = false
            if havePrevStress && mu != prevMu && stress.isFinite && prevStress.isFinite {
                let dir = (mu > prevMu) ? 1.0 : -1.0
                let rawInc = dir * (stress - prevStress)
                let increment = normalizeByDeltaMu ? (rawInc / max(1e-12, abs(mu - prevMu))) : rawInc
                var median = 0.0
                if !positiveIncrements.isEmpty {
                    let sorted = positiveIncrements.sorted()
                    median = sorted[sorted.count / 2]
                }
                if median > 0.0 && increment < -jumpTol * median {
                    stressJumpDetected = true
                } else if increment > 0.0 {
                    if positiveIncrements.count < 256 {
                        positiveIncrements.append(increment)
                    } else {
                        positiveIncrements[incrementWritePos % 256] = increment
                        incrementWritePos += 1
                    }
                }
            }
            havePrevStress = true
            prevMu = mu
            prevStress = stress

            guard stepIdx > 0 else { return false }
            return maxDeltaAlpha > deltaAlphaJumpThreshold || stressJumpDetected
        }

        mutating func startNewBranch(at stepIdx: Int) {
            lambdaRef = nil
            lastFreeCount = -1
            lastCheckedStep = -1
            refining = false
            branchStartStep = stepIdx
            positiveIncrements.removeAll(keepingCapacity: true)
            incrementWritePos = 0
        }

        func shouldEvaluateCurrent(stepIdx: Int, isFinalStep: Bool, jumped: Bool) -> Bool {
            stepIdx == 0 || isFinalStep || jumped || (stepIdx % every == 0) || refining
        }

        func uncomputedRetroEntries(beforeStep stepIdx: Int) -> [KeptEntry] {
            guard retroDepth > 0 else { return [] }
            let cutoff = max(branchStartStep, stepIdx - retroDepth)
            return kept.filter { !$0.computed && $0.stepIdx >= cutoff && $0.stepIdx < stepIdx }
        }

        mutating func markRetroComputed(pointIndex: Int) {
            if let idx = kept.firstIndex(where: { $0.pointIndex == pointIndex }) {
                kept[idx].computed = true
            }
        }

        mutating func updateRefinement(stepIdx: Int, lambdaMin: Double, freeCount: Int) {
            guard lambdaMin.isFinite else { return }
            if lastFreeCount > 0 && freeCount > lastFreeCount {
                lambdaRef = nil
                lastCheckedStep = -1
            }
            lastFreeCount = freeCount
            if lambdaRef == nil && lambdaMin > 0.0 {
                lambdaRef = lambdaMin
            }
            let below = (lambdaRef.map { $0 > 0.0 && lambdaMin < refineFraction * $0 } ?? false)
            var approaching = false
            if lastCheckedStep >= 0 && stepIdx > lastCheckedStep && lambdaMin < lastLambda && lambdaMin > 0.0 {
                let l2 = lambdaMin * lambdaMin
                let dropPerStep = (lastLambda * lastLambda - l2) / Double(stepIdx - lastCheckedStep)
                if dropPerStep > 1e-30 && (l2 / dropPerStep) < refineAhead * Double(every) {
                    approaching = true
                }
            }
            lastCheckedStep = stepIdx
            lastLambda = lambdaMin
            refining = (below || approaching || lambdaMin <= 0.0)
        }

        mutating func pushKept(stepIdx: Int, pointIndex: Int, payload: Payload, computed: Bool) {
            guard retroDepth > 0 else { return }
            kept.append(KeptEntry(stepIdx: stepIdx, pointIndex: pointIndex, payload: payload, computed: computed))
            if kept.count > retroDepth {
                kept.removeFirst(kept.count - retroDepth)
            }
        }
    }

    private static func evaluateLBFGSStability3DOF(
        model: PhaseFieldFracture2DModel,
        z: [Double],
        mu: Double,
        preStepAlphaLower: [Double],
        preStepSubHistory: SubstratePlasticHistory?
    ) -> (kappaRaw: Double, kappaH1: Double, nNeg: Int, lowestEigs: [Double], freeCount: Int) {
        let inc = model.evalIncrementalStability(
            zFree: z,
            mu: mu,
            alphaLower: preStepAlphaLower,
            substrateHistory: preStepSubHistory,
            kEigenpairs: 6,
            computeSpectrumWhenStable: true
        )
        if inc.nNeg < 0 || inc.eigenvalues.isEmpty {
            return (.nan, .nan, inc.nNeg, [], inc.freeCoupledDOFs)
        }
        let kappaRaw = inc.eigenvalues.first ?? .nan
        return (kappaRaw, kappaRaw, inc.nNeg, Array(inc.eigenvalues.prefix(4)), inc.freeCoupledDOFs)
    }

    private static func evaluateLBFGSStabilityBilayer(
        model: BilayerFracture2DModel,
        z: [Double],
        mu: Double,
        preStepAlphaLower: [Double],
        preStepSubHistory: J2PlasticHistory2D,
        preStepIntHistory: SubstratePlasticHistory?
    ) -> (kappaRaw: Double, kappaH1: Double, nNeg: Int, lowestEigs: [Double], freeCount: Int) {
        let inc = model.evalIncrementalStability(
            zFree: z,
            mu: mu,
            alphaLower: preStepAlphaLower,
            subPlasticHistory: preStepSubHistory,
            intSlipHistory: preStepIntHistory,
            kEigenpairs: 6,
            computeSpectrumWhenStable: true
        )
        if inc.nNeg < 0 || inc.eigenvalues.isEmpty {
            return (.nan, .nan, inc.nNeg, [], inc.freeCoupledDOFs)
        }
        let kappaRaw = inc.eigenvalues.first ?? .nan
        return (kappaRaw, kappaRaw, inc.nNeg, Array(inc.eigenvalues.prefix(4)), inc.freeCoupledDOFs)
    }

    // MARK: - 2D Out-of-Plane Buckling + Phase-Field Fracture Solver (6-DOF & 8-DOF)

    private final class BlockPlateSPDPreconditioner {
        let filmMesh: QuadMesh2D
        let subMesh: QuadMesh2D?
        let plateMesh: PlateMesh2D
        let nFilm: Int
        let nMech: Int
        let nPlanar: Int
        let nPlate: Int
        let nFree: Int
        let isUnilateralOOP: Bool
        let degradeBending: Bool
        let thicknessHf: Double
        let useGMGMech: Bool
        let useGMGA: Bool
        var cholMech: SparseCholeskyFactor?
        var cholA: SparseCholeskyFactor?
        var cholPlate: SparseCholeskyFactor
        var gmgMech: StructuredBlockGMG?
        var gmgA: StructuredBlockGMG?
        var usesGMG: Bool { gmgMech != nil || gmgA != nil }
        var refreshCount: Int = 1
        private(set) var lastBakedALDiag: [Double]? = nil
        private(set) var lastMechAlpha: [Double]
        private(set) var lastMechWz: [Double]
        private(set) var lastMechSubP: [Double] = []
        private(set) var lastMechIntP: [Double] = []
        private var lastPlateDegradedActive: Bool = false
        var hasALDiagBaked: Bool { lastBakedALDiag != nil }

        init(
            model: BucklingFracture2DModel,
            zRef: [Double],
            muRef: Double,
            undamaged: Bool,
            kind: PhaseFieldPreconditionerKind = .adaptiveBlockSPD,
            gmgMinNodes: Int? = nil,
            alphaDiagExtra: [Double]? = nil,
            subPlasticHistory: J2PlasticHistory2D? = nil,
            intSlipHistory: SubstratePlasticHistory? = nil
        ) {
            self.filmMesh = model.film.mesh
            self.subMesh = model.bilayer?.subMesh
            self.plateMesh = model.plateMesh
            self.nFilm = model.nFilmDOFs
            self.nMech = model.film.mesh.nFreeU + (model.bilayer?.subMesh.nFreeU ?? 0)
            self.nPlanar = model.nPlanarDOFs
            self.nPlate = model.nPlateDOFs
            self.nFree = model.nFreeDOFs
            let fOOP = model.outOfPlane.foundationKind
            self.isUnilateralOOP = (fOOP == .unilateralContact || fOOP == .unilateralCohesiveDelam)
            self.degradeBending = model.outOfPlane.degradeBending
            self.thicknessHf = model.thicknessHf
            let gmgMin = gmgMinNodes ?? 8_192
            self.useGMGA = (kind == .geometricMultigrid) && StructuredBlockGMG.isEligible(mesh: filmMesh, minNodes: gmgMin)
            if let bi = model.bilayer {
                self.useGMGMech = (kind == .geometricMultigrid) && StructuredBlockGMG.isEligibleBilayerMech(model: bi, minNodes: gmgMin) && (nMech > 0)
            } else {
                self.useGMGMech = (kind == .geometricMultigrid) && StructuredBlockGMG.isEligible(mesh: filmMesh, minNodes: gmgMin) && (nMech > 0)
            }

            let built = Self.buildBlocks(
                model: model, zRef: zRef, muRef: muRef, undamaged: undamaged,
                useGMGMech: useGMGMech, useGMGA: useGMGA, alphaDiagExtra: alphaDiagExtra,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
            )
            self.gmgMech = built.gmgM
            self.gmgA = built.gmgA
            self.cholMech = built.cholM
            self.cholA = built.cholA
            self.cholPlate = built.cholP
            self.lastBakedALDiag = alphaDiagExtra

            var aRef = [Double](repeating: 0.0, count: filmMesh.nNodes)
            var wRef = [Double](repeating: 0.0, count: plateMesh.nNodes)
            if !undamaged && zRef.count == nFree {
                var maxAInit = 0.0
                for nd in 0..<filmMesh.nNodes {
                    let a = min(1.0, max(0.0, zRef[filmMesh.alphaNodeToCoupled[nd]]))
                    aRef[nd] = a
                    if a > maxAInit { maxAInit = a }
                }
                var maxAbsWInit = 0.0
                for nd in 0..<plateMesh.nNodes {
                    let dw = plateMesh.wDOF[nd]
                    let w = dw >= 0 ? zRef[nPlanar + dw] : 0.0
                    wRef[nd] = w
                    if abs(w) > maxAbsWInit { maxAbsWInit = abs(w) }
                }
                self.lastMechSubP = subPlasticHistory?.p ?? []
                self.lastMechIntP = intSlipHistory?.p ?? []
                self.lastPlateDegradedActive = (degradeBending && maxAbsWInit > 0.05 * thicknessHf && maxAInit > 0.2)
            }
            self.lastMechAlpha = aRef
            self.lastMechWz = wRef
        }

        private static func buildBlocks(
            model: BucklingFracture2DModel,
            zRef: [Double],
            muRef: Double,
            undamaged: Bool,
            useGMGMech: Bool,
            useGMGA: Bool,
            alphaDiagExtra: [Double]?,
            subPlasticHistory: J2PlasticHistory2D?,
            intSlipHistory: SubstratePlasticHistory?
        ) -> (gmgM: StructuredBlockGMG?, gmgA: StructuredBlockGMG?, cholM: SparseCholeskyFactor?, cholA: SparseCholeskyFactor?, cholP: SparseCholeskyFactor) {
            let nFree = model.nFreeDOFs
            if useGMGMech || useGMGA {
                let zPlanar: [Double] = zRef.count >= model.nPlanarDOFs ? Array(zRef[0..<model.nPlanarDOFs]) : []
                let zFilm: [Double] = zPlanar.count >= model.nFilmDOFs ? Array(zPlanar[0..<model.nFilmDOFs]) : []
                let (builtM, builtA, fP) = PhaseFieldLBFGSSolver.run3Parallel(parallel: nFree >= 8192) { () -> StructuredBlockGMG? in
                    guard useGMGMech else { return nil }
                    if let bi = model.bilayer {
                        return StructuredBlockGMG.buildMechBilayerGMG(
                            model: bi, zFree: zPlanar, mu: muRef, undamaged: undamaged,
                            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                        )
                    } else {
                        let sHist = (intSlipHistory?.count == 4 * model.film.mesh.elements.count) ? intSlipHistory : nil
                        return StructuredBlockGMG.buildDisplacement3DOFGMG(
                            model: model.film, zFree: zPlanar, mu: muRef, undamaged: undamaged, substrateHistory: sHist
                        )
                    }
                } _: { () -> StructuredBlockGMG? in
                    guard useGMGA else { return nil }
                    return StructuredBlockGMG.buildAlphaGMG(
                        model: model.film, zFilm: zFilm, mu: muRef, undamaged: undamaged,
                        alphaDiagExtra: alphaDiagExtra, buckling: model, zFull: undamaged ? nil : zRef
                    )
                } _: {
                    SparseCholeskyFactor(matrix: model.assemblePlateBlockOnly(zFree: zRef, mu: muRef, undamaged: undamaged))
                }
                if builtM != nil && builtA != nil {
                    return (builtM, builtA, nil, nil, fP)
                }
                let blocks = model.assembleCoupledPlateSPDPreconditioner(
                    zFree: zRef, mu: muRef, undamaged: undamaged, alphaDiagExtra: alphaDiagExtra,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                )
                let cM = builtM == nil ? SparseCholeskyFactor(matrix: blocks.kMechU) : nil
                let cA = builtA == nil ? SparseCholeskyFactor(matrix: blocks.hAlpha) : nil
                return (builtM, builtA, cM, cA, fP)
            } else {
                let blocks = model.assembleCoupledPlateSPDPreconditioner(
                    zFree: zRef, mu: muRef, undamaged: undamaged, alphaDiagExtra: alphaDiagExtra,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                )
                let (fMech, fA, fP) = PhaseFieldLBFGSSolver.factor3Blocks(
                    blocks.kMechU, blocks.hAlpha, blocks.kPlate, parallel: nFree >= 8192
                )
                return (nil, nil, fMech, fA, fP)
            }
        }

        func refresh(
            model: BucklingFracture2DModel,
            zRef: [Double],
            muRef: Double,
            alphaDiagExtra: [Double]? = nil,
            subPlasticHistory: J2PlasticHistory2D? = nil,
            intSlipHistory: SubstratePlasticHistory? = nil
        ) {
            let built = Self.buildBlocks(
                model: model, zRef: zRef, muRef: muRef, undamaged: false,
                useGMGMech: useGMGMech, useGMGA: useGMGA, alphaDiagExtra: alphaDiagExtra,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
            )
            self.gmgMech = built.gmgM
            self.gmgA = built.gmgA
            self.cholMech = built.cholM
            self.cholA = built.cholA
            self.cholPlate = built.cholP
            self.lastBakedALDiag = alphaDiagExtra
            var maxA = 0.0
            for nd in 0..<filmMesh.nNodes {
                let a = min(1.0, max(0.0, zRef[filmMesh.alphaNodeToCoupled[nd]]))
                lastMechAlpha[nd] = a
                if a > maxA { maxA = a }
            }
            var maxAbsW = 0.0
            for nd in 0..<plateMesh.nNodes {
                let dw = plateMesh.wDOF[nd]
                let w = dw >= 0 ? zRef[nPlanar + dw] : 0.0
                lastMechWz[nd] = w
                if abs(w) > maxAbsW { maxAbsW = abs(w) }
            }
            self.lastMechSubP = subPlasticHistory?.p ?? []
            self.lastMechIntP = intSlipHistory?.p ?? []
            self.lastPlateDegradedActive = (degradeBending && maxAbsW > 0.05 * thicknessHf && maxA > 0.2)
            self.refreshCount += 1
        }

        func needsAlphaRefresh(_ alphaDiagExtra: [Double]?) -> Bool {
            PhaseFieldLBFGSSolver.alphaDiagWeightsDiffer(lastBakedALDiag, alphaDiagExtra)
        }

        func needsMechanicalRefresh(
            zRef: [Double],
            subPlasticHistory: J2PlasticHistory2D?,
            intSlipHistory: SubstratePlasticHistory?,
            alphaThreshold: Double = 0.08,
            plasticThreshold: Double = 1e-3
        ) -> Bool {
            var curMaxA = 0.0
            for nd in 0..<filmMesh.nNodes {
                let a = min(1.0, max(0.0, zRef[filmMesh.alphaNodeToCoupled[nd]]))
                if a > curMaxA { curMaxA = a }
                if abs(a - lastMechAlpha[nd]) > alphaThreshold { return true }
            }
            if let sp = subPlasticHistory, !sp.p.isEmpty {
                if PhaseFieldLBFGSSolver.maxPlasticHistoryDelta(current: sp.p, previous: lastMechSubP) > plasticThreshold {
                    return true
                }
            }
            if let ip = intSlipHistory, !ip.p.isEmpty {
                if PhaseFieldLBFGSSolver.maxPlasticHistoryDelta(current: ip.p, previous: lastMechIntP) > plasticThreshold {
                    return true
                }
            }
            var maxAbsW = 0.0
            if isUnilateralOOP || degradeBending {
                for nd in 0..<plateMesh.nNodes {
                    let dw = plateMesh.wDOF[nd]
                    let wNow = dw >= 0 ? zRef[nPlanar + dw] : 0.0
                    let wOld = lastMechWz[nd]
                    if abs(wNow) > maxAbsW { maxAbsW = abs(wNow) }
                    if abs(wNow - wOld) > 0.1 * thicknessHf { return true }
                    if isUnilateralOOP && ((wNow < -1e-6 * thicknessHf) != (wOld < -1e-6 * thicknessHf)) { return true }
                }
            }
            if degradeBending && !lastPlateDegradedActive && maxAbsW > 0.05 * thicknessHf && curMaxA > 0.2 {
                return true
            }
            return false
        }

        func refreshAlphaOnly(
            model: BucklingFracture2DModel,
            zRef: [Double],
            muRef: Double,
            alphaDiagExtra: [Double]? = nil
        ) {
            let zFilm: [Double] = zRef.count >= nFilm ? Array(zRef[0..<nFilm]) : []
            if useGMGA, let gA = StructuredBlockGMG.buildAlphaGMG(
                model: model.film, zFilm: zFilm, mu: muRef, undamaged: false,
                alphaDiagExtra: alphaDiagExtra, buckling: model, zFull: zRef
            ) {
                self.gmgA = gA
            } else {
                let hA = model.assembleDamagePreconditionerOnly(
                    zFree: zRef, mu: muRef, undamaged: false, alphaDiagExtra: alphaDiagExtra
                )
                self.cholA = SparseCholeskyFactor(matrix: hA)
            }
            self.lastBakedALDiag = alphaDiagExtra
        }

        private func mapCholeskyBlocks(_ v: [Double], _ fn: @Sendable (SparseCholeskyFactor, [Double]) -> [Double]) -> [Double] {
            let nUf = filmMesh.nFreeU
            let nA = filmMesh.nNodes
            var bMech = [Double](repeating: 0.0, count: nMech)
            for iu in 0..<nUf { bMech[iu] = v[filmMesh.uSubToCoupled[iu]] }
            if let sm = subMesh {
                let nUs = sm.nFreeU
                for iu in 0..<nUs { bMech[nUf + iu] = v[nFilm + iu] }
            }
            var bA = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA { bA[nd] = v[filmMesh.alphaNodeToCoupled[nd]] }

            let (yMech, yA, yP) = PhaseFieldLBFGSSolver.apply3Blocks(
                cholMech!, bMech, cholA!, bA, cholPlate, Array(v[nPlanar..<(nPlanar + nPlate)]),
                parallel: nFree >= 16384, fn
            )

            var out = [Double](repeating: 0.0, count: nFree)
            for iu in 0..<nUf { out[filmMesh.uSubToCoupled[iu]] = yMech[iu] }
            if let sm = subMesh {
                let nUs = sm.nFreeU
                for iu in 0..<nUs { out[nFilm + iu] = yMech[nUf + iu] }
            }
            for nd in 0..<nA { out[filmMesh.alphaNodeToCoupled[nd]] = yA[nd] }
            for i in 0..<nPlate { out[nPlanar + i] = yP[i] }
            return out
        }

        func applyInverse(_ b: [Double]) -> [Double] {
            if !usesGMG {
                return mapCholeskyBlocks(b) { $0.solve($1) }
            }
            let nUf = filmMesh.nFreeU
            let nA = filmMesh.nNodes
            var bMechMut = [Double](repeating: 0.0, count: nMech)
            for iu in 0..<nUf { bMechMut[iu] = b[filmMesh.uSubToCoupled[iu]] }
            if let sm = subMesh {
                let nUs = sm.nFreeU
                for iu in 0..<nUs { bMechMut[nUf + iu] = b[nFilm + iu] }
            }
            var bAMut = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA { bAMut[nd] = b[filmMesh.alphaNodeToCoupled[nd]] }
            let bMech = bMechMut
            let bA = bAMut
            let bP = Array(b[nPlanar..<(nPlanar + nPlate)])

            let gm = gmgMech, ga = gmgA, cm = cholMech, ca = cholA, cp = cholPlate
            let (yMech, yA, yP) = PhaseFieldLBFGSSolver.run3Parallel(parallel: nFree >= 16384) {
                if let gm { return gm.solve(bMech) }
                return cm!.solve(bMech)
            } _: {
                if let ga { return ga.solve(bA) }
                return ca!.solve(bA)
            } _: {
                cp.solve(bP)
            }

            var out = [Double](repeating: 0.0, count: nFree)
            for iu in 0..<nUf { out[filmMesh.uSubToCoupled[iu]] = yMech[iu] }
            if let sm = subMesh {
                let nUs = sm.nFreeU
                for iu in 0..<nUs { out[nFilm + iu] = yMech[nUf + iu] }
            }
            for nd in 0..<nA { out[filmMesh.alphaNodeToCoupled[nd]] = yA[nd] }
            for i in 0..<nPlate { out[nPlanar + i] = yP[i] }
            return out
        }

        func preconditionedNorm(_ v: [Double]) -> Double {
            if usesGMG {
                let pv = applyInverse(v)
                return sqrt(max(0.0, PhaseFieldLBFGSSolver.dot(v, pv)))
            }
            let gz = applyHalfInverse(v)
            return sqrt(max(0.0, PhaseFieldLBFGSSolver.dot(gz, gz)))
        }

        func applyHalfInverse(_ g: [Double]) -> [Double] { mapCholeskyBlocks(g) { $0.applyHalfInverse($1) } }
        func applyHalfInverseTranspose(_ z: [Double]) -> [Double] { mapCholeskyBlocks(z) { $0.applyHalfInverseTranspose($1) } }
    }

    private struct BucklingLBFGSResult {
        var z: [Double]
        var baseEval: BucklingFracture2DModel.GradientEval
        var iters: Int
        var funcEvals: Int
        var precondNorm: Double
    }

    private static func evalBucklingAugmentedLagrangian(
        model: BucklingFracture2DModel,
        z: [Double],
        mu: Double,
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        gamma: Double,
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory?,
        computeDiagnostics: Bool = false,
        useGPU: Bool = false,
        gpuMinElements: Int = MetalComputeSupport.defaultMinElements
    ) -> (valid: Bool, alEnergy: Double, grad: [Double], baseEval: BucklingFracture2DModel.GradientEval) {
        let base = model.evalEnergyAndGradient(
            zFree: z, mu: mu, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
            computeDiagnostics: computeDiagnostics,
            useGPU: useGPU, gpuMinElements: gpuMinElements
        )
        guard base.valid else { return (false, .nan, [], base) }

        var g = base.gradient
        var alVal = base.energy
        applyALBounds(
            mesh: model.film.mesh, z: z, alphaLower: alphaLower,
            lamLo: lamLo, lamHi: lamHi, gamma: gamma, alVal: &alVal, grad: &g
        )
        return (true, alVal, g, base)
    }

    private final class BucklingWolfeCallbackContext {
        let model: BucklingFracture2DModel
        let mu: Double
        let alphaLower: [Double]
        let lamLo: [Double]
        let lamHi: [Double]
        let gammaAL: Double
        let precond: BlockPlateSPDPreconditioner
        let subPlasticHistory: J2PlasticHistory2D
        let intSlipHistory: SubstratePlasticHistory?
        var x0: [Double]
        let loadStep: Int
        let outerPass: Int
        let trace: InnerTraceCollector?
        let baseFEvalCount: Int
        let useGPU: Bool
        let gpuMinElements: Int
        var runIter: Int = 0
        var runFEvals: Int = 0
        var lastEvalZ: [Double] = []
        var lastEvalX: [Double] = []
        var lastEvalEnergy: Double = .nan
        var lastEvalAlEnergy: Double = .nan
        var lastEvalNormP: Double = .nan
        var lastEvalIntactS11: Double = .nan
        var lastEvalIntactS22: Double = .nan
        var lastEvalIntactVM: Double = .nan
        var lastEvalIntactS11Std: Double = .nan
        var lastEvalIntactS22Std: Double = .nan
        var lastEvalIntactVMStd: Double = .nan
        var lastEvalIntactFrac: Double = .nan

        init(
            model: BucklingFracture2DModel,
            mu: Double,
            alphaLower: [Double],
            lamLo: [Double],
            lamHi: [Double],
            gammaAL: Double,
            precond: BlockPlateSPDPreconditioner,
            subPlasticHistory: J2PlasticHistory2D,
            intSlipHistory: SubstratePlasticHistory?,
            x0: [Double],
            loadStep: Int,
            outerPass: Int,
            trace: InnerTraceCollector?,
            baseFEvalCount: Int,
            useGPU: Bool,
            gpuMinElements: Int
        ) {
            self.model = model
            self.mu = mu
            self.alphaLower = alphaLower
            self.lamLo = lamLo
            self.lamHi = lamHi
            self.gammaAL = gammaAL
            self.precond = precond
            self.subPlasticHistory = subPlasticHistory
            self.intSlipHistory = intSlipHistory
            self.x0 = x0
            self.loadStep = loadStep
            self.outerPass = outerPass
            self.trace = trace
            self.baseFEvalCount = baseFEvalCount
            self.useGPU = useGPU
            self.gpuMinElements = gpuMinElements
        }
    }

    private static func minimizeBucklingNativeLBFGS(
        model: BucklingFracture2DModel,
        zInit: [Double],
        mu: Double,
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        gammaAL: Double,
        precond: BlockPlateSPDPreconditioner,
        allowAdaptiveRefresh: Bool,
        historyM: Int,
        maxIters: Int,
        gradTol: Double,
        forceDownhillIters: Int = 0,
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory?,
        loadStep: Int = 0,
        outerPass: Int = 0,
        innerIterOffset: Int = 0,
        trace: InnerTraceCollector? = nil,
        useGPU: Bool = false,
        gpuMinElements: Int = MetalComputeSupport.defaultMinElements
    ) -> BucklingLBFGSResult {
        let fMesh = model.film.mesh
        let pMesh = model.plateMesh
        let n = model.nFreeDOFs
        let mCap = max(3, min(60, historyM))
        var z = zInit
        var ev = evalBucklingAugmentedLagrangian(
            model: model, z: z, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL,
            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
            computeDiagnostics: (trace?.isActive == true),
            useGPU: useGPU, gpuMinElements: gpuMinElements
        )
        var fEvals = 1
        guard ev.valid else {
            return BucklingLBFGSResult(z: z, baseEval: ev.baseEval, iters: 0, funcEvals: fEvals, precondNorm: .nan)
        }

        var sList: [[Double]] = []
        var yList: [[Double]] = []
        var rhoList: [Double] = []
        var yPyList: [Double] = []
        sList.reserveCapacity(mCap); yList.reserveCapacity(mCap)
        rhoList.reserveCapacity(mCap); yPyList.reserveCapacity(mCap)

        var pg = precond.applyInverse(ev.grad)
        var gNormP = sqrt(max(0.0, dot(ev.grad, pg)))
        var iters = 0
        var itersSinceRefresh = 0
        var lastRefreshAlpha = [Double](repeating: 0.0, count: fMesh.nNodes)
        for nd in 0..<fMesh.nNodes { lastRefreshAlpha[nd] = z[fMesh.alphaNodeToCoupled[nd]] }
        var lastRefreshWz = [Double](repeating: 0.0, count: pMesh.nNodes)
        for nd in 0..<pMesh.nNodes {
            let dw = pMesh.wDOF[nd]
            lastRefreshWz[nd] = dw >= 0 ? z[model.nPlanarDOFs + dw] : 0.0
        }

        trace?.recordBuckling2DStep(
            model: model, loadStep: loadStep, mu: mu, outerPass: outerPass, innerIter: innerIterOffset,
            funcEvals: (trace?.totalFEvalsCount ?? 0) + fEvals,
            energy: ev.baseEval.energy, alEnergy: ev.alEnergy, gradNorm: gNormP, gammaAL: gammaAL,
            z: z, alphaLower: alphaLower, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
            intactStress11: ev.baseEval.intactStress11, intactStress22: ev.baseEval.intactStress22,
            intactVonMises: ev.baseEval.intactVonMises,
            intactStress11Std: ev.baseEval.intactStress11Std, intactStress22Std: ev.baseEval.intactStress22Std,
            intactVonMisesStd: ev.baseEval.intactVonMisesStd,
            intactAreaFraction: ev.baseEval.intactAreaFraction,
            forceFrame: false
        )

        while iters < maxIters && (gNormP > gradTol || iters < forceDownhillIters) {
            if Task.isCancelled { break }
            let kHist = sList.count
            var q = ev.grad
            var alphas = [Double](repeating: 0.0, count: kHist)
            for i in stride(from: kHist - 1, through: 0, by: -1) {
                let ai = rhoList[i] * dot(sList[i], q)
                alphas[i] = ai
                let yi = yList[i]
                var negAi = -ai
                vDSP_vsmaD(yi, 1, &negAi, q, 1, &q, 1, vDSP_Length(n))
            }

            var r = precond.applyInverse(q)
            if kHist > 0 {
                let lastSy = 1.0 / rhoList[kHist - 1]
                let lastYPy = yPyList[kHist - 1]
                if lastYPy > 0.0 && lastYPy.isFinite && lastSy > 0.0 {
                    var bb = min(1e3, max(1e-3, lastSy / lastYPy))
                    vDSP_vsmulD(r, 1, &bb, &r, 1, vDSP_Length(n))
                }
            }
            for i in 0..<kHist {
                let beta = rhoList[i] * dot(yList[i], r)
                var diff = alphas[i] - beta
                vDSP_vsmaD(sList[i], 1, &diff, r, 1, &r, 1, vDSP_Length(n))
            }

            var d = [Double](repeating: 0.0, count: n)
            var negOne = -1.0
            vDSP_vsmulD(r, 1, &negOne, &d, 1, vDSP_Length(n))
            var gDotD = dot(ev.grad, d)
            if !(gDotD < 0.0) || !gDotD.isFinite {
                sList.removeAll(keepingCapacity: true); yList.removeAll(keepingCapacity: true)
                rhoList.removeAll(keepingCapacity: true); yPyList.removeAll(keepingCapacity: true)
                vDSP_vsmulD(pg, 1, &negOne, &d, 1, vDSP_Length(n))
                gDotD = dot(ev.grad, d)
                if !(gDotD < 0.0) || !gDotD.isFinite { break }
            }

            let c1 = 1e-4
            var tau = 1.0
            var zNext = [Double](repeating: 0.0, count: n)
            var evNext = ev
            var accepted = false
            for _ in 0..<26 {
                vDSP_vsmaD(d, 1, &tau, z, 1, &zNext, 1, vDSP_Length(n))
                let cand = evalBucklingAugmentedLagrangian(
                    model: model, z: zNext, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                    computeDiagnostics: (trace?.isActive == true),
                    useGPU: useGPU, gpuMinElements: gpuMinElements
                )
                fEvals += 1
                if cand.valid && cand.alEnergy <= ev.alEnergy + c1 * tau * gDotD + 1e-13 * max(abs(ev.alEnergy), abs(ev.baseEval.energy)) {
                    evNext = cand; accepted = true; break
                }
                tau *= 0.5
            }

            if !accepted {
                if !sList.isEmpty {
                    sList.removeAll(keepingCapacity: true); yList.removeAll(keepingCapacity: true)
                    rhoList.removeAll(keepingCapacity: true); yPyList.removeAll(keepingCapacity: true)
                    continue
                }
                if allowAdaptiveRefresh && itersSinceRefresh >= 4 {
                    let alDiag = buildALDiagWeights(mesh: fMesh, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL)
                    precond.refresh(
                        model: model, zRef: z, muRef: mu, alphaDiagExtra: alDiag,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                    )
                    for nd in 0..<fMesh.nNodes { lastRefreshAlpha[nd] = z[fMesh.alphaNodeToCoupled[nd]] }
                    for nd in 0..<pMesh.nNodes {
                        let dw = pMesh.wDOF[nd]
                        lastRefreshWz[nd] = dw >= 0 ? z[model.nPlanarDOFs + dw] : 0.0
                    }
                    pg = precond.applyInverse(ev.grad)
                    gNormP = sqrt(max(0.0, dot(ev.grad, pg)))
                    itersSinceRefresh = 0
                    continue
                }
                break
            }

            var sVec = [Double](repeating: 0.0, count: n)
            var yVec = [Double](repeating: 0.0, count: n)
            vDSP_vsubD(z, 1, zNext, 1, &sVec, 1, vDSP_Length(n))
            vDSP_vsubD(ev.grad, 1, evNext.grad, 1, &yVec, 1, vDSP_Length(n))
            let sy = dot(sVec, yVec)
            let ss = dot(sVec, sVec)
            let yy = dot(yVec, yVec)
            if ss > 0.0 && yy > 0.0 && sy > 1e-13 * sqrt(ss) * sqrt(yy) {
                let pY = precond.applyInverse(yVec)
                let yPy = dot(yVec, pY)
                if yPy > 0.0 && yPy.isFinite {
                    if sList.count == mCap {
                        sList.removeFirst(); yList.removeFirst(); rhoList.removeFirst(); yPyList.removeFirst()
                    }
                    sList.append(sVec); yList.append(yVec); rhoList.append(1.0 / sy); yPyList.append(yPy)
                }
            }

            z = zNext; ev = evNext; iters += 1; itersSinceRefresh += 1
            pg = precond.applyInverse(ev.grad)
            gNormP = sqrt(max(0.0, dot(ev.grad, pg)))

            if allowAdaptiveRefresh && itersSinceRefresh >= 40 {
                let maxShift = maxNodalAlphaShift(mesh: fMesh, z: z, ref: lastRefreshAlpha)
                var maxWzShift = 0.0
                if model.outOfPlane.foundationKind == .unilateralContact || model.outOfPlane.foundationKind == .unilateralCohesiveDelam {
                    for nd in 0..<pMesh.nNodes {
                        let dw = pMesh.wDOF[nd]
                        if dw >= 0 {
                            let shW = abs(z[model.nPlanarDOFs + dw] - lastRefreshWz[nd])
                            if shW > maxWzShift { maxWzShift = shW }
                        }
                    }
                }
                if maxShift > 0.12 || maxWzShift > 0.1 * model.thicknessHf || itersSinceRefresh >= 180 {
                    let alDiag = buildALDiagWeights(mesh: fMesh, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL)
                    precond.refresh(
                        model: model, zRef: z, muRef: mu, alphaDiagExtra: alDiag,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                    )
                    for nd in 0..<fMesh.nNodes { lastRefreshAlpha[nd] = z[fMesh.alphaNodeToCoupled[nd]] }
                    for nd in 0..<pMesh.nNodes {
                        let dw = pMesh.wDOF[nd]
                        lastRefreshWz[nd] = dw >= 0 ? z[model.nPlanarDOFs + dw] : 0.0
                    }
                    sList.removeAll(keepingCapacity: true); yList.removeAll(keepingCapacity: true)
                    rhoList.removeAll(keepingCapacity: true); yPyList.removeAll(keepingCapacity: true)
                    pg = precond.applyInverse(ev.grad)
                    gNormP = sqrt(max(0.0, dot(ev.grad, pg)))
                    itersSinceRefresh = 0
                }
            }

            trace?.recordBuckling2DStep(
                model: model, loadStep: loadStep, mu: mu, outerPass: outerPass, innerIter: innerIterOffset + iters,
                funcEvals: (trace?.totalFEvalsCount ?? 0) + fEvals,
                energy: ev.baseEval.energy, alEnergy: ev.alEnergy, gradNorm: gNormP, gammaAL: gammaAL,
                z: z, alphaLower: alphaLower, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                intactStress11: ev.baseEval.intactStress11, intactStress22: ev.baseEval.intactStress22,
                intactVonMises: ev.baseEval.intactVonMises,
                intactStress11Std: ev.baseEval.intactStress11Std, intactStress22Std: ev.baseEval.intactStress22Std,
                intactVonMisesStd: ev.baseEval.intactVonMisesStd,
                intactAreaFraction: ev.baseEval.intactAreaFraction,
                forceFrame: false
            )
        }

        return BucklingLBFGSResult(z: z, baseEval: ev.baseEval, iters: iters, funcEvals: fEvals, precondNorm: gNormP)
    }

    private static func minimizeBucklingWolfeMTM(
        model: BucklingFracture2DModel,
        zInit: [Double],
        mu: Double,
        alphaLower: [Double],
        lamLo: [Double],
        lamHi: [Double],
        gammaAL: Double,
        precond: BlockPlateSPDPreconditioner,
        allowAdaptiveRefresh: Bool,
        historyM: Int,
        maxIters: Int,
        gradTol: Double,
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory?,
        loadStep: Int = 0,
        outerPass: Int = 0,
        trace: InnerTraceCollector? = nil,
        useGPU: Bool = false,
        gpuMinElements: Int = MetalComputeSupport.defaultMinElements
    ) -> BucklingLBFGSResult {
        let fMesh = model.film.mesh
        let n = model.nFreeDOFs

        var xCur = zInit
        var totalIters = 0
        var totalFEvals = 0

        let ev0 = evalBucklingAugmentedLagrangian(
            model: model, z: xCur, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL,
            subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
            useGPU: useGPU, gpuMinElements: gpuMinElements
        )
        totalFEvals += 1
        guard ev0.valid else {
            return BucklingLBFGSResult(z: xCur, baseEval: ev0.baseEval, iters: 0, funcEvals: totalFEvals, precondNorm: .nan)
        }
        var lastBase = ev0.baseEval
        let gz0 = precond.applyHalfInverse(ev0.grad)
        var lastNormP = sqrt(max(0.0, dot(gz0, gz0)))
        if lastNormP <= gradTol {
            return BucklingLBFGSResult(z: xCur, baseEval: lastBase, iters: 0, funcEvals: totalFEvals, precondNorm: lastNormP)
        }

        var prevRunAlEnergy = ev0.alEnergy
        var lastRefreshAlpha = snapshotNodalAlpha(mesh: fMesh, z: xCur)
        var itersRemaining = max(1, maxIters)
        var refreshesUsed = 0
        let maxRefreshes = allowAdaptiveRefresh ? 6 : 1

        let cCallback: vc_wolfe_fg_callback = { zPtr, nCount, outF, outG, shouldStop, rawCtx in
            guard let zPtr, let outF, let outG, let shouldStop, let rawCtx else { return }
            let ctx = Unmanaged<BucklingWolfeCallbackContext>.fromOpaque(rawCtx).takeUnretainedValue()
            let nInt = Int(nCount)
            var zArr = [Double](repeating: 0.0, count: nInt)
            for i in 0..<nInt { zArr[i] = zPtr[i] }
            let dx = ctx.precond.applyHalfInverseTranspose(zArr)
            var xArr = [Double](repeating: 0.0, count: nInt)
            vDSP_vaddD(ctx.x0, 1, dx, 1, &xArr, 1, vDSP_Length(nInt))
            let ev = PhaseFieldLBFGSSolver.evalBucklingAugmentedLagrangian(
                model: ctx.model, z: xArr, mu: ctx.mu,
                alphaLower: ctx.alphaLower, lamLo: ctx.lamLo, lamHi: ctx.lamHi, gamma: ctx.gammaAL,
                subPlasticHistory: ctx.subPlasticHistory, intSlipHistory: ctx.intSlipHistory,
                computeDiagnostics: (ctx.trace?.isActive == true),
                useGPU: ctx.useGPU, gpuMinElements: ctx.gpuMinElements
            )
            ctx.runFEvals += 1
            guard ev.valid else {
                outF.pointee = 1e30
                for i in 0..<nInt { outG[i] = 0.0 }
                shouldStop.pointee = 1
                return
            }
            let gz = ctx.precond.applyHalfInverse(ev.grad)
            outF.pointee = ev.alEnergy
            for i in 0..<nInt { outG[i] = gz[i] }
            if ctx.trace?.isActive == true {
                var normSq = 0.0
                vDSP_dotprD(gz, 1, gz, 1, &normSq, vDSP_Length(nInt))
                ctx.lastEvalZ = zArr; ctx.lastEvalX = xArr
                ctx.lastEvalEnergy = ev.baseEval.energy; ctx.lastEvalAlEnergy = ev.alEnergy
                ctx.lastEvalNormP = sqrt(max(0.0, normSq))
                ctx.lastEvalIntactS11 = ev.baseEval.intactStress11
                ctx.lastEvalIntactS22 = ev.baseEval.intactStress22
                ctx.lastEvalIntactVM = ev.baseEval.intactVonMises
                ctx.lastEvalIntactS11Std = ev.baseEval.intactStress11Std
                ctx.lastEvalIntactS22Std = ev.baseEval.intactStress22Std
                ctx.lastEvalIntactVMStd = ev.baseEval.intactVonMisesStd
                ctx.lastEvalIntactFrac = ev.baseEval.intactAreaFraction
            }
            if Task.isCancelled { shouldStop.pointee = 1 }
        }

        let cStepCallback: vc_wolfe_step_callback = { zPtr, nCount, fVal, rawCtx in
            guard let zPtr, let rawCtx else { return }
            let ctx = Unmanaged<BucklingWolfeCallbackContext>.fromOpaque(rawCtx).takeUnretainedValue()
            guard let trace = ctx.trace, trace.isActive else { return }
            let nInt = Int(nCount)
            let matched = (ctx.lastEvalZ.count == nInt && zip(0..<nInt, ctx.lastEvalZ).allSatisfy { zPtr[$0.0] == $0.1 })
            let xArr: [Double]; let energyVal: Double; let alVal: Double; let gNormVal: Double
            let s11IntVal: Double; let s22IntVal: Double; let vmIntVal: Double
            let s11StdVal: Double; let s22StdVal: Double; let vmStdVal: Double; let fracIntVal: Double
            if matched {
                xArr = ctx.lastEvalX; energyVal = ctx.lastEvalEnergy; alVal = ctx.lastEvalAlEnergy; gNormVal = ctx.lastEvalNormP
                s11IntVal = ctx.lastEvalIntactS11; s22IntVal = ctx.lastEvalIntactS22; vmIntVal = ctx.lastEvalIntactVM
                s11StdVal = ctx.lastEvalIntactS11Std; s22StdVal = ctx.lastEvalIntactS22Std; vmStdVal = ctx.lastEvalIntactVMStd
                fracIntVal = ctx.lastEvalIntactFrac
            } else {
                var zArr = [Double](repeating: 0.0, count: nInt)
                for i in 0..<nInt { zArr[i] = zPtr[i] }
                let dx = ctx.precond.applyHalfInverseTranspose(zArr)
                var tmp = [Double](repeating: 0.0, count: nInt)
                vDSP_vaddD(ctx.x0, 1, dx, 1, &tmp, 1, vDSP_Length(nInt))
                xArr = tmp
                let evStep = PhaseFieldLBFGSSolver.evalBucklingAugmentedLagrangian(
                    model: ctx.model, z: xArr, mu: ctx.mu,
                    alphaLower: ctx.alphaLower, lamLo: ctx.lamLo, lamHi: ctx.lamHi, gamma: ctx.gammaAL,
                    subPlasticHistory: ctx.subPlasticHistory, intSlipHistory: ctx.intSlipHistory,
                    computeDiagnostics: true
                )
                ctx.runFEvals += 1
                if evStep.valid {
                    let gz = ctx.precond.applyHalfInverse(evStep.grad)
                    var n2 = 0.0
                    vDSP_dotprD(gz, 1, gz, 1, &n2, vDSP_Length(nInt))
                    energyVal = evStep.baseEval.energy
                    alVal = evStep.alEnergy
                    gNormVal = sqrt(max(0.0, n2))
                    s11IntVal = evStep.baseEval.intactStress11
                    s22IntVal = evStep.baseEval.intactStress22
                    vmIntVal = evStep.baseEval.intactVonMises
                    s11StdVal = evStep.baseEval.intactStress11Std
                    s22StdVal = evStep.baseEval.intactStress22Std
                    vmStdVal = evStep.baseEval.intactVonMisesStd
                    fracIntVal = evStep.baseEval.intactAreaFraction
                } else {
                    energyVal = fVal; alVal = fVal; gNormVal = .nan
                    s11IntVal = .nan; s22IntVal = .nan; vmIntVal = .nan
                    s11StdVal = .nan; s22StdVal = .nan; vmStdVal = .nan; fracIntVal = .nan
                }
            }
            let iterIdx = ctx.runIter; ctx.runIter += 1
            trace.recordBuckling2DStep(
                model: ctx.model, loadStep: ctx.loadStep, mu: ctx.mu, outerPass: ctx.outerPass, innerIter: iterIdx,
                funcEvals: ctx.baseFEvalCount + ctx.runFEvals, energy: energyVal, alEnergy: alVal, gradNorm: gNormVal,
                gammaAL: ctx.gammaAL, z: xArr, alphaLower: ctx.alphaLower,
                subPlasticHistory: ctx.subPlasticHistory, intSlipHistory: ctx.intSlipHistory,
                intactStress11: s11IntVal, intactStress22: s22IntVal, intactVonMises: vmIntVal,
                intactStress11Std: s11StdVal, intactStress22Std: s22StdVal, intactVonMisesStd: vmStdVal,
                intactAreaFraction: fracIntVal,
                forceFrame: false
            )
        }

        let wantStepCB = (trace?.isActive == true)
        var runIterBase = 0
        while itersRemaining > 0 && !Task.isCancelled {
            let runBudget = allowAdaptiveRefresh ? min(itersRemaining, max(180, maxIters / 2)) : itersRemaining
            let ctx = BucklingWolfeCallbackContext(
                model: model, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gammaAL: gammaAL,
                precond: precond, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                x0: xCur, loadStep: loadStep, outerPass: outerPass, trace: trace,
                baseFEvalCount: (trace?.totalFEvalsCount ?? 0) + totalFEvals,
                useGPU: useGPU, gpuMinElements: gpuMinElements
            )
            ctx.runIter = runIterBase
            var zTrans = [Double](repeating: 0.0, count: n)
            var itersOut: Int32 = 0, nfevOut: Int32 = 0, termOut: Int32 = 0
            let opaque = Unmanaged.passUnretained(ctx).toOpaque()
            _ = vc_wolfe_minlbfgs(
                Int32(n), &zTrans, Int32(max(3, min(60, historyM))), gradTol, 0.0, 0.0, Int32(runBudget),
                cCallback, wantStepCB ? cStepCallback : nil, opaque, &itersOut, &nfevOut, &termOut
            )
            runIterBase = ctx.runIter
            let iterDelta = Int(itersOut)
            totalIters += iterDelta
            totalFEvals += Int(nfevOut) + max(0, ctx.runFEvals - Int(nfevOut))
            itersRemaining -= max(1, iterDelta)

            let xPrev = xCur
            let dx = precond.applyHalfInverseTranspose(zTrans)
            vDSP_vaddD(xCur, 1, dx, 1, &xCur, 1, vDSP_Length(n))

            let evAcc = evalBucklingAugmentedLagrangian(
                model: model, z: xCur, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                useGPU: useGPU, gpuMinElements: gpuMinElements
            )
            totalFEvals += 1
            guard evAcc.valid else {
                xCur = xPrev
                lastNormP = Double.infinity
                break
            }
            lastBase = evAcc.baseEval
            let gzAcc = precond.applyHalfInverse(evAcc.grad)
            lastNormP = sqrt(max(0.0, dot(gzAcc, gzAcc)))

            if lastNormP <= gradTol || itersRemaining <= 0 || Task.isCancelled { break }

            let stalledEarly = (iterDelta < runBudget)
            let energyImproved = (evAcc.alEnergy < prevRunAlEnergy - 1e-12 * max(1.0, abs(prevRunAlEnergy)))
            prevRunAlEnergy = evAcc.alEnergy
            let maxAlphaShift = maxNodalAlphaShift(mesh: fMesh, z: xCur, ref: lastRefreshAlpha)

            if allowAdaptiveRefresh {
                if refreshesUsed >= maxRefreshes { break }
                if stalledEarly && !energyImproved && iterDelta == 0 { break }
                if maxAlphaShift > 0.06 || stalledEarly {
                    let alDiag = buildALDiagWeights(mesh: fMesh, z: xCur, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gammaAL)
                    precond.refresh(
                        model: model, zRef: xCur, muRef: mu, alphaDiagExtra: alDiag,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                    )
                    lastRefreshAlpha = snapshotNodalAlpha(mesh: fMesh, z: xCur)
                }
                refreshesUsed += 1
            } else {
                if stalledEarly && energyImproved && refreshesUsed < 1 && itersRemaining >= 15 {
                    refreshesUsed += 1
                } else {
                    break
                }
            }
        }
        return BucklingLBFGSResult(z: xCur, baseEval: lastBase, iters: totalIters, funcEvals: totalFEvals, precondNorm: lastNormP)
    }

    private static func solveBucklingLoadStepAL(
        model: BucklingFracture2DModel,
        zInit: [Double],
        mu: Double,
        alphaLower: [Double],
        precond: BlockPlateSPDPreconditioner,
        options: PhaseFieldLBFGSOptions,
        didSeedBuckling: Bool,
        subPlasticHistory: J2PlasticHistory2D,
        intSlipHistory: SubstratePlasticHistory?,
        loadStep: Int = 0,
        trace: InnerTraceCollector? = nil
    ) -> (z: [Double], baseEval: BucklingFracture2DModel.GradientEval, iters: Int, fEvals: Int, maxViolation: Double, finalGradNorm: Double, kktGradNorm: Double, converged: Bool) {
        let fMesh = model.film.mesh
        let nA = fMesh.nNodes
        let allowRefresh = options.preconditioner.allowsAdaptiveRefresh
        let gammaBase = 80.0 * max(1e-12, model.film.gc / max(1e-5, model.film.ell))
        var gamma = gammaBase
        var lamLo = [Double](repeating: 0.0, count: nA)
        var lamHi = [Double](repeating: 0.0, count: nA)
        var z = zInit
        var totalIters = 0
        var totalFEvals = 0
        var lastBase = model.evalEnergyAndGradient(
            zFree: z, mu: mu, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
            computeDiagnostics: false,
            useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
        )
        totalFEvals += 1
        trace?.totalFEvalsCount += 1
        var maxViol = computeMaxBoundViolation(mesh: fMesh, z: z, alphaLower: alphaLower)
        var lastPrecondNorm = Double.infinity
        var stepConverged = false

        var hasActiveMultipliers = false
        if lastBase.valid {
            hasActiveMultipliers = warmStartALMultipliers(
                mesh: fMesh, z: z, gradient: lastBase.gradient,
                alphaLower: alphaLower, lamLo: &lamLo, lamHi: &lamHi
            )
        }
        var maxPDViol = computeALPrimalDualError(
            mesh: fMesh, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma
        )
        if allowRefresh {
            let alDiag0 = buildALDiagWeights(mesh: fMesh, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
            if precond.needsMechanicalRefresh(
                zRef: z, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
            ) {
                precond.refresh(
                    model: model, zRef: z, muRef: mu, alphaDiagExtra: alDiag0,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                )
            } else if precond.needsAlphaRefresh(alDiag0) {
                precond.refreshAlphaOnly(model: model, zRef: z, muRef: mu, alphaDiagExtra: alDiag0)
            }
        }

        let initViol = max(maxViol, maxPDViol)
        var prevAlEnergy = lastBase.valid
            ? computeALScalarEnergy(mesh: fMesh, z: z, baseEnergy: lastBase.energy, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
            : Double.infinity
        var prevPrecondNorm = Double.infinity

        let effectiveBackend: PhaseFieldLBFGSBackend =
            (options.backend == .wolfeMTM && (!PhaseFieldLBFGSBackend.isWolfeBackendAvailable || precond.usesGMG))
            ? .nativeSwift : options.backend

        let maxOuter = max(1, options.alMaxOuter)
        let (perPassMax, maxTotalStepIters, maxTotalPasses) = resolveStepIterationBudget(options: options)
        var lastOuterPass = 0

        for outerPass in 0..<maxTotalPasses {
            if Task.isCancelled || totalIters >= maxTotalStepIters { break }
            lastOuterPass = outerPass

            let remainingStepIters = max(1, maxTotalStepIters - totalIters)
            var tolInner = (outerPass == 0 && initViol > options.alConstraintTol) ? max(options.gradTol, 1e-4) : options.gradTol
            if didSeedBuckling && outerPass == 0 {
                tolInner = min(tolInner, 1e-10)
            }
            let innerBudget = min(remainingStepIters, perPassMax)
            var res: BucklingLBFGSResult
            if effectiveBackend == .wolfeMTM {
                res = minimizeBucklingWolfeMTM(
                    model: model, zInit: z, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gammaAL: gamma,
                    precond: precond, allowAdaptiveRefresh: allowRefresh, historyM: options.historyM,
                    maxIters: innerBudget, gradTol: tolInner,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                    loadStep: loadStep, outerPass: outerPass, trace: trace,
                    useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
                )
                totalIters += res.iters
                totalFEvals += res.funcEvals
                trace?.totalFEvalsCount += res.funcEvals
                if Task.isCancelled { return (z, lastBase, totalIters, totalFEvals, maxViol, lastPrecondNorm, .nan, false) }
                let curPassAl = res.baseEval.valid
                    ? computeALScalarEnergy(mesh: fMesh, z: res.z, baseEnergy: res.baseEval.energy, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
                    : prevAlEnergy
                let alDrop = prevAlEnergy - curPassAl
                let wolfeShortStall = res.iters < max(4, innerBudget / 12)
                    && res.precondNorm > options.gradTol * 1.15
                    && alDrop <= 1e-12 * max(1.0, abs(prevAlEnergy))
                if totalIters < maxTotalStepIters && (!res.baseEval.valid || !res.precondNorm.isFinite || (didSeedBuckling && outerPass == 0 && res.iters < 2) || wolfeShortStall) {
                    let natRes = minimizeBucklingNativeLBFGS(
                        model: model, zInit: res.baseEval.valid ? res.z : z, mu: mu,
                        alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gammaAL: gamma, precond: precond,
                        allowAdaptiveRefresh: allowRefresh, historyM: options.historyM,
                        maxIters: max(1, min(maxTotalStepIters - totalIters, min(80, max(30, innerBudget / 3)))), gradTol: tolInner,
                        forceDownhillIters: (didSeedBuckling && outerPass == 0) ? 5 : 0,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                        loadStep: loadStep, outerPass: outerPass, innerIterOffset: res.iters, trace: trace,
                        useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
                    )
                    res.z = natRes.z; res.baseEval = natRes.baseEval
                    res.iters += natRes.iters; res.funcEvals += natRes.funcEvals; res.precondNorm = natRes.precondNorm
                    totalIters += natRes.iters
                    totalFEvals += natRes.funcEvals
                    trace?.totalFEvalsCount += natRes.funcEvals
                }
            } else {
                res = minimizeBucklingNativeLBFGS(
                    model: model, zInit: z, mu: mu, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gammaAL: gamma,
                    precond: precond, allowAdaptiveRefresh: allowRefresh, historyM: options.historyM,
                    maxIters: innerBudget, gradTol: tolInner,
                    forceDownhillIters: (didSeedBuckling && outerPass == 0) ? 5 : 0,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                    loadStep: loadStep, outerPass: outerPass, trace: trace,
                    useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
                )
                totalIters += res.iters
                totalFEvals += res.funcEvals
                trace?.totalFEvalsCount += res.funcEvals
            }
            if Task.isCancelled { return (z, lastBase, totalIters, totalFEvals, maxViol, lastPrecondNorm, .nan, false) }
            guard res.baseEval.valid else {
                lastBase = res.baseEval; return (z, lastBase, totalIters, totalFEvals, maxViol, res.precondNorm, .nan, false)
            }
            z = res.z; lastBase = res.baseEval; lastPrecondNorm = res.precondNorm

            let prevViol = (outerPass == 0) ? Double.infinity : max(maxViol, maxPDViol)
            let viol = computeMaxBoundViolation(mesh: fMesh, z: z, alphaLower: alphaLower)
            maxViol = viol
            maxPDViol = computeALPrimalDualError(mesh: fMesh, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
            let buckledOnSeed = didSeedBuckling && outerPass == 0 &&
                (lastBase.maxAbsWz > max(2.0 * model.outOfPlane.imperfectionAmp, 1e-2) * model.thicknessHf)
            stepConverged = (viol <= options.alConstraintTol && maxPDViol <= options.alConstraintTol && res.precondNorm <= options.gradTol * 1.15)
            if stepConverged && !buckledOnSeed { break }

            let curAlEnergy = computeALScalarEnergy(mesh: fMesh, z: z, baseEnergy: lastBase.energy, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
            let alEnergyDrop = prevAlEnergy - curAlEnergy
            let curCompViol = max(viol, maxPDViol)
            let madeProgress = (alEnergyDrop > 1e-8 * max(1.0, abs(prevAlEnergy)))
                || (res.precondNorm < 0.80 * prevPrecondNorm)
                || (curCompViol > options.alConstraintTol && curCompViol < 0.80 * prevViol)
                || buckledOnSeed
            prevAlEnergy = curAlEnergy
            prevPrecondNorm = res.precondNorm

            if outerPass + 1 >= maxTotalPasses || totalIters >= maxTotalStepIters { break }
            if outerPass + 1 >= maxOuter && !madeProgress { break }

            var multipliersOrGammaUpdated = false
            if curCompViol > options.alConstraintTol * 0.5 || hasActiveMultipliers {
                var stillActive = false
                for nd in 0..<nA {
                    let da = fMesh.alphaNodeToCoupled[nd]
                    let aVal = z[da]
                    let nLo = max(0.0, lamLo[nd] + gamma * (alphaLower[nd] - aVal))
                    let nHi = max(0.0, lamHi[nd] + gamma * (aVal - 1.0))
                    lamLo[nd] = nLo
                    lamHi[nd] = nHi
                    if nLo > 0.0 || nHi > 0.0 { stillActive = true }
                }
                hasActiveMultipliers = stillActive
                multipliersOrGammaUpdated = true
            }

            if viol > options.alConstraintTol && viol > 0.20 * prevViol {
                gamma = min(1e5 * gammaBase, 4.0 * gamma)
                multipliersOrGammaUpdated = true
            }
            if multipliersOrGammaUpdated {
                prevAlEnergy = computeALScalarEnergy(mesh: fMesh, z: z, baseEnergy: lastBase.energy, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
            }
            if allowRefresh {
                let alDiag = buildALDiagWeights(mesh: fMesh, z: z, alphaLower: alphaLower, lamLo: lamLo, lamHi: lamHi, gamma: gamma)
                if precond.needsMechanicalRefresh(
                    zRef: z, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                ) || (!multipliersOrGammaUpdated && res.iters < innerBudget / 2) {
                    precond.refresh(
                        model: model, zRef: z, muRef: mu, alphaDiagExtra: alDiag,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                    )
                } else if precond.needsAlphaRefresh(alDiag) {
                    precond.refreshAlphaOnly(
                        model: model, zRef: z, muRef: mu, alphaDiagExtra: alDiag
                    )
                }
            }
        }

        if Task.isCancelled { return (z, lastBase, totalIters, totalFEvals, maxViol, lastPrecondNorm, .nan, false) }

        projectAndSnapALBounds(
            mesh: fMesh, z: &z, alphaLower: alphaLower,
            lamLo: lamLo, lamHi: lamHi,
            lastGradient: lastBase.valid ? lastBase.gradient : nil,
            snapTol: options.alConstraintTol
        )
        lastBase = model.evalEnergyAndGradient(
            zFree: z, mu: mu, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
        )
        totalFEvals += 1
        trace?.totalFEvalsCount += 1
        var kktFinNorm = Double.nan
        if lastBase.valid {
            var gProj = lastBase.gradient
            for nd in 0..<nA {
                let da = fMesh.alphaNodeToCoupled[nd]
                let a = z[da]
                if a <= alphaLower[nd] + 1e-12 && gProj[da] > 0.0 {
                    gProj[da] = 0.0
                } else if a >= 1.0 - 1e-12 && gProj[da] < 0.0 {
                    gProj[da] = 0.0
                }
            }
            kktFinNorm = precond.preconditionedNorm(gProj)
        }
        if let trace, trace.isActive, lastBase.valid, (totalIters > 0 || loadStep == 0) {
            trace.recordBuckling2DStep(
                model: model,
                loadStep: loadStep,
                mu: mu,
                outerPass: lastOuterPass,
                innerIter: totalIters,
                funcEvals: trace.totalFEvalsCount,
                energy: lastBase.energy,
                alEnergy: lastBase.energy,
                gradNorm: kktFinNorm,
                gammaAL: gamma,
                z: z,
                alphaLower: alphaLower,
                subPlasticHistory: subPlasticHistory,
                intSlipHistory: intSlipHistory,
                intactStress11: lastBase.intactStress11,
                intactStress22: lastBase.intactStress22,
                intactVonMises: lastBase.intactVonMises,
                intactStress11Std: lastBase.intactStress11Std,
                intactStress22Std: lastBase.intactStress22Std,
                intactVonMisesStd: lastBase.intactVonMisesStd,
                intactAreaFraction: lastBase.intactAreaFraction,
                forceFrame: true
            )
        }
        return (z, lastBase, totalIters, totalFEvals, maxViol, lastPrecondNorm, kktFinNorm, stepConverged)
    }

    /// Runs Monolithic Preconditioned Quasi-Static L-BFGS + Augmented-Lagrangian damage bounds on
    /// `BucklingFracture2DModel` (6-DOF single-layer or 8-DOF coupled bilayer FvK + MITC4 plate).
    public static func runBucklingQuasiStatic(
        model: BucklingFracture2DModel,
        options: PhaseFieldLBFGSOptions,
        onProgress: (@Sendable (ExplorationProgress) -> Void)? = nil,
        onInnerEvent: (@Sendable (InnerStepLiveEvent) -> Void)? = nil
    ) -> (tree: BifurcationTree, stats: PhaseFieldLBFGSStats) {
        let t0 = Date()
        var tree = BifurcationTree()
        let film = model.film
        let fMesh = film.mesh

        let rawLo = min(options.muMin, options.muMax)
        let rawHi = max(options.muMin, options.muMax)
        let isPureCompression = (rawHi <= 0.0 && rawLo < 0.0)
        let muLo = isPureCompression ? min(rawLo, rawHi - 1e-4) : rawLo
        let muHi = isPureCompression ? rawHi : max(rawLo + 1e-4, rawHi)
        let muStartVal = isPureCompression ? muHi : muLo
        let muEndVal = isPureCompression ? muLo : muHi
        let nSteps = max(4, min(5000, options.nLoadSteps))

        onProgress?(ExplorationProgress(
            fraction: 0.04,
            statusText: "Factoring FvK+MITC4 SPD preconditioner (\(model.nFreeDOFs) DOFs)...",
            branchesFound: 0, secondaryBPsFound: 0
        ))

        let zZero = [Double](repeating: 0.0, count: model.nFreeDOFs)
        let precond = BlockPlateSPDPreconditioner(
            model: model, zRef: zZero, muRef: max(0.5, 0.5 * (abs(muLo) + abs(muHi))), undamaged: true,
            kind: options.preconditioner, gmgMinNodes: options.gmgMinNodes
        )

        var alphaLower = model.initialNotchAlphaLowerBound()
        var zCur = model.homogeneousState(mu: muStartVal)
        for nd in 0..<fMesh.nNodes {
            let da = fMesh.alphaNodeToCoupled[nd]
            zCur[da] = max(alphaLower[nd], zCur[da])
        }
        if abs(muStartVal) > 1e-4 {
            model.addSmoothPlateImperfection(to: &zCur)
        }

        let effectiveBackend: PhaseFieldLBFGSBackend =
            (options.backend == .wolfeMTM && (!PhaseFieldLBFGSBackend.isWolfeBackendAvailable || precond.usesGMG))
            ? .nativeSwift : options.backend
        let noise = makeZeroMeanNoise(count: fMesh.nNodes, seed: options.noiseSeed, areaWeights: fMesh.nodalAreaWeights)
        let noiseAmp = max(0.0, min(0.25, options.noiseAmplitude.isFinite ? options.noiseAmplitude : 0.0))

        let dofTag = (model.bilayer != nil) ? "8-DOF Bilayer FvK+MITC4" : "6-DOF FvK+MITC4"
        let irrevTag = film.irreversible ? (film.irreversibilityMode == .crackSetThreshold ? "Irrev(α≥0.95)" : "Irrev") : "Rev"
        let lawTagB = film.damageLaw.isStandardQuadraticAT1OrAT2
            ? (film.pfKind == .at1 ? "AT1" : "AT2")
            : film.damageLaw.shortBadge
        let modeTag = "\(dofTag) \(lawTagB) \(irrevTag) \(effectiveBackend.rawValue) (\(options.preconditioner.rawValue))"
        var branch = Branch(label: modeTag, depth: 1, modeN: 1, sign: 1, muStart: muStartVal)

        var muPrev = muStartVal
        var totalIters = 0
        var totalFEvals = 0
        var worstViol = 0.0
        var unconvergedSteps = 0
        var maxStepGradNorm = 0.0
        var lastStepGradText = ""
        var subPlasticHistory = model.makeZeroSubstratePlasticHistory()
        var intSlipHistory: SubstratePlasticHistory? = model.usesPlasticSubstrateHistory ? model.makeZeroInterfaceSlipHistory() : nil
        var hasYieldedSubstrate = false
        var hasOneAccepted = false
        var hasTwoAccepted = false
        var zMinus2 = zCur
        var muMinus2 = muStartVal
        var forceMinus1 = 0.0
        var forceMinus2 = 0.0
        var prevAlphaNodes = [Double](repeating: 0.0, count: fMesh.nNodes)
        var prevWzNodes = [Double](repeating: 0.0, count: model.plateMesh.nNodes)
        var hasPrevState = false
        var prevStepSafeForSecant = false
        let trace = (options.recordInnerHistory || (options.emitLiveInnerStates && onInnerEvent != nil))
            ? InnerTraceCollector(
                recordHistory: options.recordInnerHistory,
                emitLive: options.emitLiveInnerStates && onInnerEvent != nil,
                frameStride: options.innerFrameStride,
                maxFrameBytes: options.maxInnerFrameBytes,
                onLive: onInnerEvent
            ) : nil

        var stepper = AdaptiveLoadStepper(
            muStart: muStartVal, muEnd: muEndVal, nBaseSteps: nSteps, options: options,
            isBuckling: true, thicknessHf: model.thicknessHf
        )

        while !stepper.isFinished(muPrev: muPrev, nBaseSteps: nSteps) && stepper.canProceed() {
            if Task.isCancelled { branch.stopReason = "cancelled"; break }

            let stepIdx = stepper.acceptedCount
            stepper.totalAttempts += 1
            let muCur = stepper.nextTrialMu(muPrev: muPrev, nBaseSteps: nSteps)
            let frac = stepper.enabled
                ? (0.06 + 0.90 * min(1.0, abs(muCur - stepper.muStart) / max(1e-12, stepper.span)))
                : (0.06 + 0.90 * (Double(stepIdx) / Double(max(1, nSteps))))
            let progressLabel = stepper.enabled
                ? String(format: "%@ step %d (Δ%@=%.3g, rej=%d) · %@ = %.3f (iters=%d)%@...", dofTag, stepIdx, model.parameterLabel, stepper.dMu, stepper.rejectedCount, model.parameterLabel, muCur, totalIters, lastStepGradText)
                : String(format: "%@ step %d/%d · %@ = %.3f (iters=%d)%@...", dofTag, stepIdx, nSteps, model.parameterLabel, muCur, totalIters, lastStepGradText)
            onProgress?(ExplorationProgress(
                fraction: frac,
                statusText: progressLabel,
                branchesFound: 1, secondaryBPsFound: 0
            ))

            var zGuess = zCur
            var maxAbsW = 0.0
            for nd in 0..<model.plateMesh.nNodes {
                let dw = model.plateMesh.wDOF[nd]
                if dw >= 0 { maxAbsW = max(maxAbsW, abs(zGuess[model.nPlanarDOFs + dw])) }
            }

            var curMinA = Double.infinity, curMaxA = -Double.infinity
            for nd in 0..<fMesh.nNodes {
                let a = zCur[fMesh.alphaNodeToCoupled[nd]]
                if a < curMinA { curMinA = a }
                if a > curMaxA { curMaxA = a }
            }
            let isNearHomogeneous = film.hasTrivialBranch && (curMaxA - curMinA) < 1e-3 && !film.hasNotch && maxAbsW < 1e-3 * model.thicknessHf
            if isNearHomogeneous {
                let aHom = film.homogeneousAlpha(mu: muCur)
                let allowNoise = (!film.damageLaw.hasElasticThreshold || aHom > 0.0 || abs(muCur) >= 0.9 * film.elasticThresholdMu)
                for nd in 0..<fMesh.nNodes {
                    let da = fMesh.alphaNodeToCoupled[nd]
                    let pert = (noiseAmp > 0.0 && abs(muCur) > 1e-6 && allowNoise) ? (noiseAmp * noise[nd]) : 0.0
                    zGuess[da] = min(1.0, max(alphaLower[nd], aHom + pert))
                }
            } else {
                for nd in 0..<fMesh.nNodes {
                    let da = fMesh.alphaNodeToCoupled[nd]
                    zGuess[da] = min(1.0, max(alphaLower[nd], zGuess[da]))
                }
            }

            // Re-seed transverse w_z imperfection cleanly if plate is still flat once loading develops
            var didSeedBuckling = false
            let impAmp = model.outOfPlane.imperfectionAmp
            let flatTol = min(1e-3, 0.25 * impAmp) * model.thicknessHf
            if impAmp > 0.0 && abs(muCur) > 1e-4 && maxAbsW < flatTol {
                for i in model.nPlanarDOFs..<model.nFreeDOFs { zGuess[i] = 0.0 }
                model.addSmoothPlateImperfection(to: &zGuess, amplitudeScale: impAmp)
                didSeedBuckling = true
            }

            if stepIdx >= 2 && hasTwoAccepted && !isNearHomogeneous && !didSeedBuckling && prevStepSafeForSecant
                && (forceMinus1 - forceMinus2) * (isPureCompression ? -1.0 : 1.0) >= -1e-9 && abs(muPrev - muMinus2) > 1e-12 {
                var ratio = min(1.5, max(0.0, (muCur - muPrev) / (muPrev - muMinus2)))
                if hasYieldedSubstrate || (intSlipHistory?.p.contains(where: { $0 > 1e-12 }) == true) {
                    ratio *= 0.7
                }
                if ratio > 1e-4 {
                    var zCand = zGuess
                    for iu in 0..<fMesh.nFreeU {
                        let d = fMesh.uSubToCoupled[iu]
                        zCand[d] = zCur[d] + ratio * (zCur[d] - zMinus2[d])
                    }
                    if let bi = model.bilayer {
                        for iu in 0..<bi.subMesh.nFreeU {
                            let d = model.nFilmDOFs + iu
                            zCand[d] = zCur[d] + ratio * (zCur[d] - zMinus2[d])
                        }
                    }
                    for d in model.nPlanarDOFs..<model.nFreeDOFs {
                        zCand[d] = zCur[d] + ratio * (zCur[d] - zMinus2[d])
                    }
                    let evGuess = model.evalEnergyAndGradient(
                        zFree: zGuess, mu: muCur, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                        computeDiagnostics: false,
                        useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
                    )
                    let evCand = model.evalEnergyAndGradient(
                        zFree: zCand, mu: muCur, subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                        computeDiagnostics: false,
                        useGPU: options.useGPUAcceleration, gpuMinElements: options.gpuMinElements
                    )
                    totalFEvals += 2
                    if evGuess.valid && evCand.valid && evCand.energy < evGuess.energy {
                        zGuess = zCand
                    }
                }
            }

            var stepRes = solveBucklingLoadStepAL(
                model: model, zInit: zGuess, mu: muCur, alphaLower: alphaLower, precond: precond,
                options: options, didSeedBuckling: didSeedBuckling,
                subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                loadStep: stepIdx, trace: trace
            )
            totalIters += stepRes.iters; totalFEvals += stepRes.fEvals
            if Task.isCancelled { branch.stopReason = "cancelled"; break }

            let trialDeltaMu = abs(muCur - muPrev)
            if !stepRes.baseEval.valid && stepIdx > 0 && !stepper.canCutBack(trialDeltaMu: trialDeltaMu) {
                let muMid = 0.5 * (muPrev + muCur)
                let midRes = solveBucklingLoadStepAL(
                    model: model, zInit: zCur, mu: muMid, alphaLower: alphaLower, precond: precond,
                    options: options, didSeedBuckling: false,
                    subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory
                )
                totalIters += midRes.iters; totalFEvals += midRes.fEvals
                if Task.isCancelled { branch.stopReason = "cancelled"; break }
                if midRes.baseEval.valid {
                    let retryRes = solveBucklingLoadStepAL(
                        model: model, zInit: midRes.z, mu: muCur, alphaLower: alphaLower, precond: precond,
                        options: options, didSeedBuckling: didSeedBuckling,
                        subPlasticHistory: subPlasticHistory, intSlipHistory: intSlipHistory,
                        loadStep: stepIdx, trace: trace
                    )
                    totalIters += retryRes.iters; totalFEvals += retryRes.fEvals
                    if Task.isCancelled { branch.stopReason = "cancelled"; break }
                    stepRes = retryRes
                }
            }

            let trialJumps = hasPrevState
                ? trialAlphaJumps(zTrial: stepRes.z, prevAlphaNodes: prevAlphaNodes, mesh: fMesh)
                : (maxDeltaAlpha: 0.0, deltaMeanAlpha: 0.0)
            var trialMaxDeltaWz = 0.0
            if hasPrevState && stepRes.baseEval.valid {
                for nd in 0..<model.plateMesh.nNodes {
                    let dw = model.plateMesh.wDOF[nd]
                    let wNow = dw >= 0 ? stepRes.z[model.nPlanarDOFs + dw] : 0.0
                    let d = abs(wNow - prevWzNodes[nd])
                    if d > trialMaxDeltaWz { trialMaxDeltaWz = d }
                }
            }
            if stepper.shouldRejectAndCutBack(
                valid: stepRes.baseEval.valid,
                converged: stepRes.converged,
                didConicKick: false,
                trialDeltaMu: trialDeltaMu,
                trialMaxDeltaAlpha: trialJumps.maxDeltaAlpha,
                trialDeltaMeanAlpha: trialJumps.deltaMeanAlpha,
                trialMaxDeltaWz: trialMaxDeltaWz
            ) {
                trace?.rollbackLoadStep(stepIdx)
                continue
            }

            guard stepRes.baseEval.valid else { branch.stopReason = "eval_failed"; break }
            if stepRes.maxViolation > worstViol { worstViol = stepRes.maxViolation }

            let preSubH = subPlasticHistory
            let preIntH = intSlipHistory
            let zBeforeStep = zCur
            let muBeforeStep = muPrev
            muPrev = muCur
            zCur = stepRes.z
            if hasOneAccepted {
                zMinus2 = zBeforeStep
                muMinus2 = muBeforeStep
                forceMinus2 = forceMinus1
                hasTwoAccepted = true
            }
            forceMinus1 = stepRes.baseEval.force
            hasOneAccepted = true
            let maxDeltaAlpha = trialJumps.maxDeltaAlpha
            let maxDeltaWz = trialMaxDeltaWz
            for nd in 0..<fMesh.nNodes { prevAlphaNodes[nd] = zCur[fMesh.alphaNodeToCoupled[nd]] }
            for nd in 0..<model.plateMesh.nNodes {
                let dw = model.plateMesh.wDOF[nd]
                prevWzNodes[nd] = dw >= 0 ? zCur[model.nPlanarDOFs + dw] : 0.0
            }
            hasPrevState = true
            prevStepSafeForSecant = (!didSeedBuckling && stepRes.converged && maxDeltaAlpha <= 0.05 && maxDeltaWz <= 0.25 * model.thicknessHf)
            if film.irreversible {
                switch film.irreversibilityMode {
                case .monotoneEverywhere:
                    for nd in 0..<fMesh.nNodes {
                        let da = fMesh.alphaNodeToCoupled[nd]
                        let aNew = min(1.0, max(alphaLower[nd], zCur[da]))
                        alphaLower[nd] = aNew; zCur[da] = aNew
                    }
                case .crackSetThreshold:
                    for nd in 0..<fMesh.nNodes {
                        let da = fMesh.alphaNodeToCoupled[nd]
                        let aNew = min(1.0, max(alphaLower[nd], zCur[da]))
                        zCur[da] = aNew
                        if aNew >= film.crackLockThreshold { alphaLower[nd] = max(alphaLower[nd], aNew) }
                    }
                }
            }

            let stepSlip: [Float]?
            let stepSubP: [Float]?
            let stepSubVM: [Float]?
            if let bi = model.bilayer {
                let zPl = Array(zCur[0..<model.nPlanarDOFs])
                let flds = bi.nodalSubstrateFields(zFree: zPl, mu: muCur, subPlasticHistory: preSubH, intSlipHistory: preIntH)
                stepSlip = flds.slip; stepSubP = flds.plasticStrain; stepSubVM = flds.vonMises
            } else if film.hasNonlinearSubstrate {
                stepSlip = film.nodalSubstrateSlip(zFree: Array(zCur[0..<model.nFilmDOFs]), mu: muCur, previous: preIntH)
                stepSubP = nil; stepSubVM = nil
            } else {
                stepSlip = nil; stepSubP = nil; stepSubVM = nil
            }

            if model.usesPlasticHistory {
                let committed = model.commitStepHistory(zFree: zCur, mu: muCur, subPlasticHistory: preSubH, intSlipHistory: preIntH)
                subPlasticHistory = committed.sub
                intSlipHistory = committed.intSlip
                if model.hasPlasticContinuumSubstrate && !hasYieldedSubstrate {
                    hasYieldedSubstrate = subPlasticHistory.p.contains { $0 > 1e-12 }
                }
            }

            let fluct = zip(zCur, model.homogeneousState(mu: muCur)).map(-)
            let ampS = model.normS(fluct)
            var extra = model.stateExtra(from: stepRes.baseEval, zFree: zCur, mu: muCur)
            extra.solverGradNorm = stepRes.finalGradNorm
            extra.solverKKTGradNorm = stepRes.kktGradNorm
            extra.solverMaxViol = stepRes.maxViolation
            extra.solverIters = Double(stepRes.iters)
            extra.solverConverged = stepRes.converged ? 1.0 : 0.0
            if !stepRes.converged { unconvergedSteps += 1 }
            if stepRes.finalGradNorm.isFinite && stepRes.finalGradNorm > maxStepGradNorm {
                maxStepGradNorm = stepRes.finalGradNorm
            }
            if stepRes.finalGradNorm.isFinite {
                let sym = stepRes.converged ? "✓" : "⚠"
                lastStepGradText = String(format: " · ‖g‖_P=%.2e%@", stepRes.finalGradNorm, sym)
            }
            let bp = BranchPoint(
                mu: muCur, w: zCur, energy: stepRes.baseEval.energy, force: stepRes.baseEval.force, ampS: ampS,
                kappaRaw: .nan, kappaH1: .nan, nNeg: -1, tMu: isPureCompression ? -1.0 : 1.0,
                isFold: false, lowestEigs: [], extra: extra,
                substrateSlip: stepSlip, substratePlasticStrain: stepSubP, substrateVonMises: stepSubVM
            )
            branch.points.append(bp)
            trace?.emitCompletedBranchPoint(bp, loadStep: stepIdx)
            stepper.recordAcceptedAndAdjust(
                converged: stepRes.converged,
                iters: stepRes.iters,
                maxDeltaAlpha: maxDeltaAlpha,
                didJumpOrKick: false,
                maxDeltaWz: maxDeltaWz
            )
        }

        if branch.stopReason.isEmpty {
            branch.stopReason = stepper.isFinished(muPrev: muPrev, nBaseSteps: nSteps) ? "completed" : "max_steps"
        }
        tree.branches.append(branch)
        let elapsed = Date().timeIntervalSince(t0)
        tree.elapsedSeconds = elapsed
        let gpuWasActive = options.useGPUAcceleration
            && !(options.recordInnerHistory || options.emitLiveInnerStates)
            && model.gpuAccelerationStatus(minElements: options.gpuMinElements).supported
        let stats = PhaseFieldLBFGSStats(
            totalLoadSteps: max(0, branch.points.count - 1),
            totalLBFGSIters: totalIters,
            totalFunctionEvals: totalFEvals,
            preconditionerRefreshes: precond.refreshCount,
            maxConstraintViolation: worstViol,
            elapsedSeconds: elapsed,
            innerRecords: trace?.records ?? [],
            innerFrames: trace?.frames ?? [],
            unconvergedSteps: unconvergedSteps,
            maxStepGradNorm: branch.points.isEmpty ? .nan : maxStepGradNorm,
            usedGPUAcceleration: gpuWasActive,
            rejectedLoadSteps: stepper.rejectedCount,
            usedGeometricMultigrid: precond.usesGMG
        )
        return (tree, stats)
    }

    /// Non-mutating fixed-load 3-DOF AL + L-BFGS probe relaxation for Spectral Stability Studio.
    public static func probeFixedMuAL(
        model: PhaseFieldFracture2DModel,
        mu: Double,
        zInit: [Double],
        alphaLower: [Double],
        substrateHistory: SubstratePlasticHistory? = nil,
        options: PhaseFieldLBFGSOptions = PhaseFieldLBFGSOptions()
    ) -> (z: [Double], energy: Double, force: Double, converged: Bool) {
        let precond = BlockSPDPreconditioner(
            model: model, zRef: zInit, muRef: mu, undamaged: false,
            kind: options.preconditioner, gmgMinNodes: options.gmgMinNodes
        )
        let res = solveLoadStepAL(
            model: model, zInit: zInit, mu: mu, alphaLower: alphaLower,
            precond: precond, options: options, substrateHistory: substrateHistory
        )
        let force = model.evalState(wFree: res.z, mu: mu, needJac: false, substrateHistory: substrateHistory).force
        return (res.z, res.baseEval.energy, force, res.converged && res.baseEval.valid)
    }

    /// Non-mutating fixed-load 5-DOF bilayer AL + L-BFGS probe relaxation for Spectral Stability Studio.
    public static func probeBilayerFixedMuAL(
        model: BilayerFracture2DModel,
        mu: Double,
        zInit: [Double],
        alphaLower: [Double],
        subPlasticHistory: J2PlasticHistory2D? = nil,
        intSlipHistory: SubstratePlasticHistory? = nil,
        options: PhaseFieldLBFGSOptions = PhaseFieldLBFGSOptions()
    ) -> (z: [Double], energy: Double, force: Double, converged: Bool) {
        let subHist = subPlasticHistory ?? model.makeZeroSubstratePlasticHistory()
        let precond = Block3SPDPreconditioner(
            model: model, zRef: zInit, muRef: mu, undamaged: false,
            kind: options.preconditioner, gmgMinNodes: options.gmgMinNodes,
            subPlasticHistory: subHist, intSlipHistory: intSlipHistory
        )
        let res = solveBilayerLoadStepAL(
            model: model, zInit: zInit, mu: mu, alphaLower: alphaLower,
            precond: precond, options: options,
            subPlasticHistory: subHist, intSlipHistory: intSlipHistory
        )
        let force = model.evalState(
            wFree: res.z, mu: mu, needJac: false,
            subPlasticHistory: subHist, intSlipHistory: intSlipHistory
        ).force
        return (res.z, res.baseEval.energy, force, res.converged && res.baseEval.valid)
    }

    // MARK: - Internal Test Helpers for Block-LDU Operator Identities

    internal static func verifyCoupledLDU3DOF(
        model: PhaseFieldFracture2DModel,
        zRef: [Double],
        mu: Double,
        g: [Double],
        z: [Double],
        b: [Double]
    ) -> (
        hasKUA: Bool,
        mInvG: [Double],
        mInvTZ: [Double],
        mInvT_mInvB: [Double],
        pInvB: [Double],
        applyTransformedH: ([Double]) -> [Double],
        applyFullKua: [Double]
    ) {
        let precond = BlockSPDPreconditioner(
            model: model, zRef: zRef, muRef: mu, undamaged: false, kind: .coupledLDU
        )
        let mInvG = precond.applyHalfInverse(g)
        let mInvTZ = precond.applyHalfInverseTranspose(z)
        let mInvT_mInvB = precond.applyHalfInverseTranspose(precond.applyHalfInverse(b))
        let pInvB = precond.applyInverse(b)
        let st = model.evalState(wFree: zRef, mu: mu, needJac: true)
        guard case .sparse(let kFull) = st.stiffness else {
            return (precond.kUA != nil, mInvG, mInvTZ, mInvT_mInvB, pInvB, { $0 }, [])
        }
        let applyTransformed: ([Double]) -> [Double] = { v in
            let w = precond.applyHalfInverseTranspose(v)
            let hv = kFull.matVec(w)
            return precond.applyHalfInverse(hv)
        }
        return (precond.kUA != nil, mInvG, mInvTZ, mInvT_mInvB, pInvB, applyTransformed, precond.kUA?.values ?? [])
    }

    internal static func verifyCoupledLDU5DOF(
        model: BilayerFracture2DModel,
        zRef: [Double],
        mu: Double,
        g: [Double],
        z: [Double],
        b: [Double]
    ) -> (
        hasKUA: Bool,
        mInvG: [Double],
        mInvTZ: [Double],
        mInvT_mInvB: [Double],
        pInvB: [Double],
        applyTransformedH: ([Double]) -> [Double]
    ) {
        let subHist = model.makeZeroSubstratePlasticHistory()
        let intHist = model.makeZeroInterfaceSlipHistory()
        let precond = Block3SPDPreconditioner(
            model: model, zRef: zRef, muRef: mu, undamaged: false, kind: .coupledLDU,
            subPlasticHistory: subHist, intSlipHistory: intHist
        )
        let mInvG = precond.applyHalfInverse(g)
        let mInvTZ = precond.applyHalfInverseTranspose(z)
        let mInvT_mInvB = precond.applyHalfInverseTranspose(precond.applyHalfInverse(b))
        let pInvB = precond.applyInverse(b)
        let st = model.evalState(wFree: zRef, mu: mu, needJac: true, subPlasticHistory: subHist, intSlipHistory: intHist)
        guard case .sparse(let kFull) = st.stiffness else {
            return (precond.kUA != nil, mInvG, mInvTZ, mInvT_mInvB, pInvB, { $0 })
        }
        let applyTransformed: ([Double]) -> [Double] = { v in
            let w = precond.applyHalfInverseTranspose(v)
            let hv = kFull.matVec(w)
            return precond.applyHalfInverse(hv)
        }
        return (precond.kUA != nil, mInvG, mInvTZ, mInvT_mInvB, pInvB, applyTransformed)
    }
}
