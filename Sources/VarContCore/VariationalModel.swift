import Foundation

/// Numerically stable area-weighted Welford + Chan parallel accumulator for intact-film
/// XRD stress statistics `(mean, std)` across `(sigma_11, sigma_22, sigma_vM)`.
public struct IntactStressAccumulator: Sendable {
    public var w: Double = 0.0
    public var mean11: Double = 0.0
    public var m2_11: Double = 0.0
    public var mean22: Double = 0.0
    public var m2_22: Double = 0.0
    public var meanVM: Double = 0.0
    public var m2_VM: Double = 0.0

    @inlinable
    public init() {}

    @inlinable
    public mutating func add(weight: Double, s11: Double, s22: Double, vm: Double) {
        guard weight > 0.0 && weight.isFinite else { return }
        let wNew = w + weight
        let ratio = weight / wNew
        let d11 = s11 - mean11; mean11 += d11 * ratio; m2_11 += weight * d11 * (s11 - mean11)
        let d22 = s22 - mean22; mean22 += d22 * ratio; m2_22 += weight * d22 * (s22 - mean22)
        let dVM = vm - meanVM;  meanVM += dVM * ratio; m2_VM += weight * dVM * (vm - meanVM)
        w = wNew
    }

    @inlinable
    public mutating func merge(_ other: IntactStressAccumulator) {
        guard other.w > 0.0 && other.w.isFinite else { return }
        if w <= 0.0 { self = other; return }
        let wNew = w + other.w
        let ratio = other.w / wNew
        let prod = w * ratio
        let d11 = other.mean11 - mean11; mean11 += d11 * ratio; m2_11 += other.m2_11 + d11 * d11 * prod
        let d22 = other.mean22 - mean22; mean22 += d22 * ratio; m2_22 += other.m2_22 + d22 * d22 * prod
        let dVM = other.meanVM - meanVM; meanVM += dVM * ratio; m2_VM += other.m2_VM + dVM * dVM * prod
        w = wNew
    }

    @inlinable
    public func finalize() -> (
        mean11: Double,
        mean22: Double,
        meanVM: Double,
        std11: Double,
        std22: Double,
        stdVM: Double,
        areaFraction: Double
    ) {
        let frac = min(1.0, max(0.0, w))
        guard w > 1e-12 && w.isFinite else { return (.nan, .nan, .nan, .nan, .nan, .nan, frac) }
        return (
            mean11,
            mean22,
            meanVM,
            m2_11.isFinite ? sqrt(max(0.0, m2_11 / w)) : .nan,
            m2_22.isFinite ? sqrt(max(0.0, m2_22 / w)) : .nan,
            m2_VM.isFinite ? sqrt(max(0.0, m2_VM / w)) : .nan,
            frac
        )
    }
}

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
    public var transverseNormL2: Double
    public var maxDamage: Double
    public var crackLength: Double
    public var elasticEnergy: Double
    public var fractureEnergy: Double
    public var filmStress: Double
    public var intactStress11: Double
    public var intactStress22: Double
    public var intactVonMises: Double
    public var intactStress11Std: Double
    public var intactStress22Std: Double
    public var intactVonMisesStd: Double
    public var intactAreaFraction: Double
    public var solverGradNorm: Double
    public var solverKKTGradNorm: Double
    public var solverMaxViol: Double
    public var solverIters: Double
    public var solverConverged: Double
    public var maxAbsWz: Double
    public var bendingEnergy: Double

    public static let zero = StateExtra(
        eHom: 0, dE: 0, maxField: 0, minField: 0, phiL1: 0, normL2: 0,
        fieldLeft: 0, fieldRight: 0, fieldMid: 0, lam: 1, p: 0,
        deviceForceP: 0, betaS: .nan, nuS: .nan, transverseNormL2: 0.0,
        maxDamage: 0.0, crackLength: 0.0, elasticEnergy: 0.0, fractureEnergy: 0.0,
        filmStress: .nan, intactStress11: .nan, intactStress22: .nan,
        intactVonMises: .nan, intactStress11Std: .nan, intactStress22Std: .nan, intactVonMisesStd: .nan,
        intactAreaFraction: .nan,
        solverGradNorm: .nan, solverKKTGradNorm: .nan, solverMaxViol: .nan,
        solverIters: .nan, solverConverged: .nan,
        maxAbsWz: 0.0, bendingEnergy: 0.0
    )

    private enum CodingKeys: String, CodingKey {
        case eHom, dE, maxField, minField, phiL1, normL2
        case fieldLeft, fieldRight, fieldMid, lam, p, deviceForceP, betaS, nuS, transverseNormL2
        case maxDamage, crackLength, elasticEnergy, fractureEnergy, filmStress
        case intactStress11, intactStress22, intactAreaFraction
        case intactVonMises, intactStress11Std, intactStress22Std, intactVonMisesStd
        case solverGradNorm, solverKKTGradNorm, solverMaxViol, solverIters, solverConverged
        case maxAbsWz, bendingEnergy
    }

    public init(
        eHom: Double, dE: Double, maxField: Double, minField: Double, phiL1: Double, normL2: Double,
        fieldLeft: Double, fieldRight: Double, fieldMid: Double, lam: Double, p: Double,
        deviceForceP: Double, betaS: Double, nuS: Double, transverseNormL2: Double = 0.0,
        maxDamage: Double = 0.0, crackLength: Double = 0.0,
        elasticEnergy: Double = 0.0, fractureEnergy: Double = 0.0,
        filmStress: Double = .nan,
        intactStress11: Double = .nan,
        intactStress22: Double = .nan,
        intactVonMises: Double = .nan,
        intactStress11Std: Double = .nan,
        intactStress22Std: Double = .nan,
        intactVonMisesStd: Double = .nan,
        intactAreaFraction: Double = .nan,
        solverGradNorm: Double = .nan,
        solverKKTGradNorm: Double = .nan,
        solverMaxViol: Double = .nan,
        solverIters: Double = .nan,
        solverConverged: Double = .nan,
        maxAbsWz: Double = 0.0,
        bendingEnergy: Double = 0.0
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
        self.transverseNormL2 = transverseNormL2
        self.maxDamage = maxDamage
        self.crackLength = crackLength
        self.elasticEnergy = elasticEnergy
        self.fractureEnergy = fractureEnergy
        self.filmStress = filmStress
        self.intactStress11 = intactStress11
        self.intactStress22 = intactStress22
        self.intactVonMises = intactVonMises
        self.intactStress11Std = intactStress11Std
        self.intactStress22Std = intactStress22Std
        self.intactVonMisesStd = intactVonMisesStd
        self.intactAreaFraction = intactAreaFraction
        self.solverGradNorm = solverGradNorm
        self.solverKKTGradNorm = solverKKTGradNorm
        self.solverMaxViol = solverMaxViol
        self.solverIters = solverIters
        self.solverConverged = solverConverged
        self.maxAbsWz = maxAbsWz
        self.bendingEnergy = bendingEnergy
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
        transverseNormL2 = try c.decodeIfPresent(Double.self, forKey: .transverseNormL2) ?? .nan
        maxDamage = try c.decodeIfPresent(Double.self, forKey: .maxDamage) ?? .nan
        crackLength = try c.decodeIfPresent(Double.self, forKey: .crackLength) ?? .nan
        elasticEnergy = try c.decodeIfPresent(Double.self, forKey: .elasticEnergy) ?? .nan
        fractureEnergy = try c.decodeIfPresent(Double.self, forKey: .fractureEnergy) ?? .nan
        filmStress = try c.decodeIfPresent(Double.self, forKey: .filmStress) ?? .nan
        intactStress11 = try c.decodeIfPresent(Double.self, forKey: .intactStress11) ?? .nan
        intactStress22 = try c.decodeIfPresent(Double.self, forKey: .intactStress22) ?? .nan
        intactVonMises = try c.decodeIfPresent(Double.self, forKey: .intactVonMises) ?? .nan
        intactStress11Std = try c.decodeIfPresent(Double.self, forKey: .intactStress11Std) ?? .nan
        intactStress22Std = try c.decodeIfPresent(Double.self, forKey: .intactStress22Std) ?? .nan
        intactVonMisesStd = try c.decodeIfPresent(Double.self, forKey: .intactVonMisesStd) ?? .nan
        intactAreaFraction = try c.decodeIfPresent(Double.self, forKey: .intactAreaFraction) ?? .nan
        solverGradNorm = try c.decodeIfPresent(Double.self, forKey: .solverGradNorm) ?? .nan
        solverKKTGradNorm = try c.decodeIfPresent(Double.self, forKey: .solverKKTGradNorm) ?? .nan
        solverMaxViol = try c.decodeIfPresent(Double.self, forKey: .solverMaxViol) ?? .nan
        solverIters = try c.decodeIfPresent(Double.self, forKey: .solverIters) ?? .nan
        solverConverged = try c.decodeIfPresent(Double.self, forKey: .solverConverged) ?? .nan
        maxAbsWz = try c.decodeIfPresent(Double.self, forKey: .maxAbsWz) ?? 0.0
        bendingEnergy = try c.decodeIfPresent(Double.self, forKey: .bendingEnergy) ?? 0.0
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
        try c.encode(transverseNormL2.isFinite ? transverseNormL2 : nil, forKey: .transverseNormL2)
        try c.encode(maxDamage.isFinite ? maxDamage : nil, forKey: .maxDamage)
        try c.encode(crackLength.isFinite ? crackLength : nil, forKey: .crackLength)
        try c.encode(elasticEnergy.isFinite ? elasticEnergy : nil, forKey: .elasticEnergy)
        try c.encode(fractureEnergy.isFinite ? fractureEnergy : nil, forKey: .fractureEnergy)
        try c.encode(filmStress.isFinite ? filmStress : nil, forKey: .filmStress)
        try c.encode(intactStress11.isFinite ? intactStress11 : nil, forKey: .intactStress11)
        try c.encode(intactStress22.isFinite ? intactStress22 : nil, forKey: .intactStress22)
        try c.encode(intactVonMises.isFinite ? intactVonMises : nil, forKey: .intactVonMises)
        try c.encode(intactStress11Std.isFinite ? intactStress11Std : nil, forKey: .intactStress11Std)
        try c.encode(intactStress22Std.isFinite ? intactStress22Std : nil, forKey: .intactStress22Std)
        try c.encode(intactVonMisesStd.isFinite ? intactVonMisesStd : nil, forKey: .intactVonMisesStd)
        try c.encode(intactAreaFraction.isFinite ? intactAreaFraction : nil, forKey: .intactAreaFraction)
        try c.encode(solverGradNorm.isFinite ? solverGradNorm : nil, forKey: .solverGradNorm)
        try c.encode(solverKKTGradNorm.isFinite ? solverKKTGradNorm : nil, forKey: .solverKKTGradNorm)
        try c.encode(solverMaxViol.isFinite ? solverMaxViol : nil, forKey: .solverMaxViol)
        try c.encode(solverIters.isFinite ? solverIters : nil, forKey: .solverIters)
        try c.encode(solverConverged.isFinite ? solverConverged : nil, forKey: .solverConverged)
        try c.encode(maxAbsWz.isFinite ? maxAbsWz : 0.0, forKey: .maxAbsWz)
        try c.encode(bendingEnergy.isFinite ? bendingEnergy : 0.0, forKey: .bendingEnergy)
    }
}

/// Output of evaluating energy, residual, tangent stiffness, and parameter derivative.
public struct EvalState: Sendable {
    public let valid: Bool
    public let energy: Double
    public let force: Double
    public let residual: [Double]
    public let stiffness: SymmetricStiffness?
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

/// Spatial nodal profile reconstructed on demand for 1D inspection and plotting.
public struct NodalProfile: Sendable, Equatable {
    public let coordX: [Double]      // Reference coordinate X in [0, L]
    public let coordY: [Double]      // Deformed coordinate y in [0, L_def]
    public let primaryField: [Double] // eps(X) in Lagrangian, eta(y) in Eulerian, or eps_f(X) in 1D Phase-Field
    public let stretchF: [Double]    // F = 1 + eps (Lagrangian) or F = 1 / eta (Eulerian)
    public let displacementW: [Double]
    public let isEulerian: Bool

    // Optional 1D Phase-Field & coupled substrate inspection fields (nil for 1D elastic models)
    public let alpha: [Double]?
    public let substrateW: [Double]?
    public let substrateStrain: [Double]?
    public let substratePlasticStrain: [Double]?
    public let interfaceSlip: [Double]?
    public let gcField: [Double]?

    public var isPhaseField1D: Bool { alpha != nil }

    public init(
        coordX: [Double],
        coordY: [Double],
        primaryField: [Double],
        stretchF: [Double],
        displacementW: [Double],
        isEulerian: Bool,
        alpha: [Double]? = nil,
        substrateW: [Double]? = nil,
        substrateStrain: [Double]? = nil,
        substratePlasticStrain: [Double]? = nil,
        interfaceSlip: [Double]? = nil,
        gcField: [Double]? = nil
    ) {
        self.coordX = coordX
        self.coordY = coordY
        self.primaryField = primaryField
        self.stretchF = stretchF
        self.displacementW = displacementW
        self.isEulerian = isEulerian
        self.alpha = alpha
        self.substrateW = substrateW
        self.substrateStrain = substrateStrain
        self.substratePlasticStrain = substratePlasticStrain
        self.interfaceSlip = interfaceSlip
        self.gcField = gcField
    }
}

/// Optional continuous substrate geometry & field overlay attached to patterned-film bilayer snapshots.
public struct UnstructuredSubstrateSnapshot2D: Sendable, Equatable {
    public let vertexX: [Double]
    public let vertexY: [Double]
    public let quadIndices: [Int32]
    public let triIndices: [Int32]?
    public let boundaryEdges: [Int32]
    public let u1: [Double]
    public let u2: [Double]
    public let w1: [Double]
    public let w2: [Double]
    public let plasticStrain: [Double]
    public let vonMises: [Double]
    public let xMin: Double
    public let yMin: Double
    public let lx: Double
    public let ly: Double

    public var isTriangular: Bool { triIndices != nil }
    public var elementCount: Int { triIndices.map { $0.count / 3 } ?? (quadIndices.count / 4) }

    public init(
        vertexX: [Double],
        vertexY: [Double],
        quadIndices: [Int32],
        triIndices: [Int32]? = nil,
        boundaryEdges: [Int32],
        u1: [Double],
        u2: [Double],
        w1: [Double],
        w2: [Double],
        plasticStrain: [Double],
        vonMises: [Double],
        xMin: Double,
        yMin: Double,
        lx: Double,
        ly: Double
    ) {
        self.vertexX = vertexX
        self.vertexY = vertexY
        self.quadIndices = quadIndices
        self.triIndices = triIndices
        self.boundaryEdges = boundaryEdges
        self.u1 = u1
        self.u2 = u2
        self.w1 = w1
        self.w2 = w2
        self.plasticStrain = plasticStrain
        self.vonMises = vonMises
        self.xMin = xMin
        self.yMin = yMin
        self.lx = lx
        self.ly = ly
    }
}

/// Sampled 2D scalar field on a regular sub-element grid or unstructured Q1 quad mesh for GPU Metal FEM rendering & inspection.
public struct FieldSnapshot2D: Sendable, Equatable {
    public let nx: Int          // Number of B-spline / Q1 elements in X (or approx width count when unstructured)
    public let ny: Int          // Number of B-spline / Q1 elements in Y
    public let subdivisions: Int // Sub-cells per B-spline element (e.g. 2)
    public let gridNx: Int      // Vertex count in X (= nx * subdivisions + 1)
    public let gridNy: Int      // Vertex count in Y (= ny * subdivisions + 1)
    public let lx: Double
    public let ly: Double
    public let xs: [Double]              // Length gridNx
    public let ys: [Double]              // Length gridNy
    // Flattened row-major (iy * gridNx + ix) arrays of length gridNx * gridNy (or vertexCount when unstructured):
    public let w: [Double]               // Perturbation w(X1, X2)
    public let u: [Double]               // Total anti-plane displacement u(X1, X2)
    public let gx: [Double]              // Shear strain u_{,1}
    public let gy: [Double]              // Shear strain u_{,2}
    public let gradNorm: [Double]        // |∇u| = sqrt(gx^2 + gy^2) (or |w| in vectorial mode)
    public let minEllipticity: [Double]  // lambda_min(∇^2_g f) (< 0 inside spinodal zone)

    // Optional vectorial / phase-field fracture fields (nil for scalar 2D models)
    public let u1: [Double]?
    public let u2: [Double]?
    public let w1: [Double]?
    public let w2: [Double]?
    public let alpha: [Double]?          // Damage phase field in [0, 1]
    public let vonMises: [Double]?       // Equivalent von Mises stress
    public let psiPlus: [Double]?        // Tensile elastic energy density psi+
    public let gcField: [Double]?        // Optional spatially heterogeneous toughness field G_c(X) on display grid
    public let grainOrientation: [Double]? // Optional per-cell polycrystal orientation angle
    public let grainOrientationMode: PolycrystalOrientationMode? // Polycrystal orientation mode (.fiber2D vs .random3D)
    public let grainModulus: [Double]?     // Optional per-cell polycrystal biaxial modulus M_g
    public let grainID: [Int]?             // Optional per-cell polycrystal grain ID
    public let substrateSlip: [Double]?  // Optional substrate plastic/yielded slip field p_s(X) on display grid
    public let substratePlasticStrain: [Double]? // Optional 2D bilayer substrate equivalent plastic strain p_sub(X)
    public let substrateVonMises: [Double]?      // Optional 2D bilayer substrate von Mises stress sigma_sub(X)
    public let wz: [Double]?                     // Optional out-of-plane buckling deflection w_z(X)
    public let minPrincipalStress: [Double]?     // Optional minimum principal stress sigma_min(X) (compressive pockets)
    public let vertexX: [Double]?        // Optional explicit per-vertex X coords (required for jittered & unstructured meshes)
    public let vertexY: [Double]?        // Optional explicit per-vertex Y coords (required for jittered & unstructured meshes)
    public let quadIndices: [Int32]?     // Optional explicit CCW Q1 connectivity (4 * elementCount) when unstructured
    public let triIndices: [Int32]?      // Optional explicit CCW P1 triangular connectivity (3 * elementCount)
    public let boundaryEdges: [Int32]?   // Optional explicit boundary outline segments (2 * edgeCount) when unstructured
    public let xMin: Double              // Domain bbox min X (0.0 for structured rectangular meshes)
    public let yMin: Double              // Domain bbox min Y (0.0 for structured rectangular meshes)
    public let substrateOverlay: UnstructuredSubstrateSnapshot2D? // Continuous substrate overlay for patterned bilayer islands
    public var conicMode: [Double]?      // Optional discrete Q1 unilateral instability mode δα*(x) >= 0 on display grid
    public var escapeEigenmode: [Double]? // Optional captured pre-escape bifurcation eigenmode β*^(1) on display grid
    public let maxAbsU1: Double          // Max |u1| across grid for O(1) deformed hover lookup
    public let maxAbsU2: Double          // Max |u2| across grid for O(1) deformed hover lookup
    public let maxAbsWz: Double          // Max |w_z| across grid for buckling HUD & color range
    public let meshKindLabel: String     // "C¹ B-spline" or "C⁰ Q1 FEM"
    public let meshGeometryTag: String   // Cache-invalidation tag for non-uniform/unstructured mesh geometry
    public let periodicX: Bool           // True iff structured mesh with periodic BC in X
    public let periodicY: Bool           // True iff structured mesh with periodic BC in Y
    public let pfEll: Double             // Phase-field regularization length ℓ (0.0 for scalar models)

    public var isPhaseField: Bool { alpha != nil }
    public var isUnstructured: Bool { quadIndices != nil || triIndices != nil }
    public var isTriangular: Bool { triIndices != nil }
    public var supportsRegularFFT: Bool { isPhaseField && !isUnstructured }
    public var elementCount: Int {
        if let tris = triIndices { return tris.count / 3 }
        return quadIndices.map { $0.count / 4 } ?? (nx * ny)
    }
    public var triangleVertexCount: Int {
        if let tris = triIndices { return tris.count }
        return elementCount * 6
    }
    public var vertexCount: Int { (isUnstructured ? vertexX?.count : nil) ?? (gridNx * gridNy) }

    public var isBilayer: Bool {
        isPhaseField && (substratePlasticStrain != nil || substrateVonMises != nil)
    }

    public var quiverSymbol: String {
        isPhaseField ? (isBilayer ? "wᶠ" : "w") : "∇u"
    }

    public func withConicMode(_ mode: [Double]?) -> FieldSnapshot2D {
        var copy = self
        copy.conicMode = mode
        return copy
    }

    public func withEscapeEigenmode(_ mode: [Double]?) -> FieldSnapshot2D {
        var copy = self
        copy.escapeEigenmode = mode
        return copy
    }

    public func withAlpha(_ newAlpha: [Double]?) -> FieldSnapshot2D {
        FieldSnapshot2D(
            nx: nx, ny: ny, subdivisions: subdivisions,
            lx: lx, ly: ly, xs: xs, ys: ys,
            w: w, u: u, gx: gx, gy: gy,
            gradNorm: gradNorm, minEllipticity: minEllipticity,
            u1: u1, u2: u2, w1: w1, w2: w2,
            alpha: newAlpha, vonMises: vonMises, psiPlus: psiPlus,
            gcField: gcField, grainOrientation: grainOrientation,
            grainOrientationMode: grainOrientationMode, grainModulus: grainModulus,
            grainID: grainID, substrateSlip: substrateSlip,
            substratePlasticStrain: substratePlasticStrain,
            substrateVonMises: substrateVonMises, wz: wz,
            minPrincipalStress: minPrincipalStress,
            vertexX: vertexX, vertexY: vertexY,
            quadIndices: quadIndices, triIndices: triIndices, boundaryEdges: boundaryEdges,
            xMin: xMin, yMin: yMin,
            substrateOverlay: substrateOverlay,
            conicMode: conicMode, escapeEigenmode: escapeEigenmode,
            maxAbsU1: maxAbsU1, maxAbsU2: maxAbsU2, maxAbsWz: maxAbsWz,
            meshKindLabel: meshKindLabel, meshGeometryTag: meshGeometryTag,
            periodicX: periodicX, periodicY: periodicY, pfEll: pfEll
        )
    }

    public func withPerturbationVector(w1 newW1: [Double], w2 newW2: [Double]) -> FieldSnapshot2D {
        let max1 = newW1.reduce(0.0) { max($0, abs($1)) }
        let max2 = newW2.reduce(0.0) { max($0, abs($1)) }
        let mag = zip(newW1, newW2).map(hypot)
        return FieldSnapshot2D(
            nx: nx, ny: ny, subdivisions: subdivisions,
            lx: lx, ly: ly, xs: xs, ys: ys,
            w: mag, u: mag, gx: newW1, gy: newW2,
            gradNorm: mag, minEllipticity: minEllipticity,
            u1: newW1, u2: newW2, w1: newW1, w2: newW2,
            alpha: alpha, vonMises: nil, psiPlus: nil,
            gcField: gcField, grainOrientation: grainOrientation,
            grainOrientationMode: grainOrientationMode, grainModulus: grainModulus,
            grainID: grainID, substrateSlip: nil,
            substratePlasticStrain: nil, substrateVonMises: nil, wz: nil,
            minPrincipalStress: nil,
            vertexX: vertexX, vertexY: vertexY,
            quadIndices: quadIndices, triIndices: triIndices, boundaryEdges: boundaryEdges,
            xMin: xMin, yMin: yMin,
            substrateOverlay: substrateOverlay,
            conicMode: conicMode, escapeEigenmode: escapeEigenmode,
            maxAbsU1: max1, maxAbsU2: max2, maxAbsWz: 0.0,
            meshKindLabel: meshKindLabel, meshGeometryTag: meshGeometryTag,
            periodicX: periodicX, periodicY: periodicY, pfEll: pfEll
        )
    }

    public init(
        nx: Int, ny: Int, subdivisions: Int,
        lx: Double, ly: Double,
        xs: [Double], ys: [Double],
        w: [Double], u: [Double],
        gx: [Double], gy: [Double],
        gradNorm: [Double], minEllipticity: [Double],
        u1: [Double]? = nil, u2: [Double]? = nil,
        w1: [Double]? = nil, w2: [Double]? = nil,
        alpha: [Double]? = nil,
        vonMises: [Double]? = nil,
        psiPlus: [Double]? = nil,
        gcField: [Double]? = nil,
        grainOrientation: [Double]? = nil,
        grainOrientationMode: PolycrystalOrientationMode? = nil,
        grainModulus: [Double]? = nil,
        grainID: [Int]? = nil,
        substrateSlip: [Double]? = nil,
        substratePlasticStrain: [Double]? = nil,
        substrateVonMises: [Double]? = nil,
        wz: [Double]? = nil,
        minPrincipalStress: [Double]? = nil,
        vertexX: [Double]? = nil,
        vertexY: [Double]? = nil,
        quadIndices: [Int32]? = nil,
        triIndices: [Int32]? = nil,
        boundaryEdges: [Int32]? = nil,
        xMin: Double = 0.0,
        yMin: Double = 0.0,
        substrateOverlay: UnstructuredSubstrateSnapshot2D? = nil,
        conicMode: [Double]? = nil,
        escapeEigenmode: [Double]? = nil,
        maxAbsU1: Double = 0.0,
        maxAbsU2: Double = 0.0,
        maxAbsWz: Double = 0.0,
        meshKindLabel: String = "C¹ B-spline",
        meshGeometryTag: String = "",
        periodicX: Bool = false,
        periodicY: Bool = false,
        pfEll: Double = 0.0
    ) {
        self.nx = nx
        self.ny = ny
        self.subdivisions = subdivisions
        self.gridNx = xs.count
        self.gridNy = ys.count
        self.lx = lx
        self.ly = ly
        self.xs = xs
        self.ys = ys
        self.w = w
        self.u = u
        self.gx = gx
        self.gy = gy
        self.gradNorm = gradNorm
        self.minEllipticity = minEllipticity
        self.u1 = u1
        self.u2 = u2
        self.w1 = w1
        self.w2 = w2
        self.alpha = alpha
        self.vonMises = vonMises
        self.psiPlus = psiPlus
        self.gcField = gcField
        self.grainOrientation = grainOrientation
        self.grainOrientationMode = grainOrientationMode
        self.grainModulus = grainModulus
        self.grainID = grainID
        self.substrateSlip = substrateSlip
        self.substratePlasticStrain = substratePlasticStrain
        self.substrateVonMises = substrateVonMises
        self.wz = wz
        self.minPrincipalStress = minPrincipalStress
        self.vertexX = vertexX
        self.vertexY = vertexY
        self.quadIndices = quadIndices
        self.triIndices = triIndices
        self.boundaryEdges = boundaryEdges
        self.xMin = xMin
        self.yMin = yMin
        self.substrateOverlay = substrateOverlay
        self.conicMode = conicMode
        self.escapeEigenmode = escapeEigenmode
        self.maxAbsU1 = maxAbsU1
        self.maxAbsU2 = maxAbsU2
        self.maxAbsWz = maxAbsWz
        self.meshKindLabel = meshKindLabel
        self.meshGeometryTag = meshGeometryTag
        self.periodicX = periodicX
        self.periodicY = periodicY
        self.pfEll = pfEll
    }
}

/// Unified spatial state snapshot returned by any 1D or 2D variational model.
public enum SpatialSnapshot: Sendable, Equatable {
    case profile1D(NodalProfile)
    case field2D(FieldSnapshot2D)
}

public enum FormulationKind: String, Sendable, CaseIterable, Codable {
    case lagrangian = "Lagrangian (ST21)"
    case eulerian = "Eulerian (Anti-Crack)"
    case phaseField1D = "1D Phase-Field Fracture"
    case lagrangian2D = "2D Scalar Elasticity"
    case phaseField2D = "2D Phase-Field Fracture"
}

public enum EulerianParameterKind: String, Sendable, CaseIterable, Codable {
    case meanAntiStrainP = "p = 1/λ"
    case lengthLam = "λ"
}

/// Problem-agnostic interface for 1D and 2D variational continuation models.
public protocol VariationalModel: Sendable {
    var spatialDimension: Int { get }
    var nFreeDOFs: Int { get }
    var referenceElementCount: Int { get }
    var metricMatrix: SymmetricStiffness { get }
    var formulation: FormulationKind { get }
    var parameterLabel: String { get }
    var fieldLabel: String { get }
    var forceLabel: String { get }
    var hasTrivialBranch: Bool { get }
    var supportsGoldstoneTranslation: Bool { get }
    var hasPeriodicTransverseSymmetry: Bool { get }
    var periodicMultiplicityCap: Int { get }
    var spinodalInterval1D: (Double, Double)? { get }
    var defaultGoldstonePinDOFs: [Int] { get }

    func homogeneousState(mu: Double) -> [Double]
    func evalState(wFree: [Double], mu: Double, needJac: Bool) -> EvalState
    func spatialSnapshot(wFree: [Double], mu: Double) -> SpatialSnapshot

    func dotS(_ a: [Double], _ b: [Double]) -> Double
    func normS(_ a: [Double]) -> Double
    func canonicalizeEigenvectorSign(_ v: inout [Double])
    func modeNumberEstimate(_ v: [Double]) -> Int
    func translationModes(of wFree: [Double]) -> [[Double]]
    func reflect(_ wFree: [Double]) -> [Double]?
    func decomposeDegenerateKernel(_ kernelVectors: [[Double]]) -> [(tag: String, vector: [Double], pinDOFs: [Int])]?
}

extension VariationalModel {
    public var spatialDimension: Int { 1 }
    public var hasPeriodicTransverseSymmetry: Bool { false }
    public var periodicMultiplicityCap: Int { hasPeriodicTransverseSymmetry ? 2 : 1 }
    public var spinodalInterval1D: (Double, Double)? { nil }
    public var defaultGoldstonePinDOFs: [Int] { [] }

    public func decomposeDegenerateKernel(_ kernelVectors: [[Double]]) -> [(tag: String, vector: [Double], pinDOFs: [Int])]? {
        nil
    }

    public func homogeneousState(mu: Double) -> [Double] {
        Array(repeating: 0.0, count: nFreeDOFs)
    }

    public func dotS(_ a: [Double], _ b: [Double]) -> Double {
        metricMatrix.bilinear(a, b)
    }

    public func normS(_ a: [Double]) -> Double {
        sqrt(max(0.0, dotS(a, a)))
    }
}

/// Shared UI/export inspection interface for both 3-DOF single-layer (`PhaseFieldFracture2DModel`)
/// and 5-DOF coupled bilayer (`BilayerFracture2DModel`) 2D phase-field fracture models.
public protocol PhaseField2DInspectable: VariationalModel {
    var mesh: QuadMesh2D { get }
    var hasHeterogeneousGc: Bool { get }
    var hasNonlinearSubstrate: Bool { get }
    var usesPlasticSubstrateHistory: Bool { get }
    var hasCoupledSubstrate: Bool { get }
    var hasPlasticContinuumSubstrate: Bool { get }
    var hasOutOfPlaneBuckling: Bool { get }
    var hasPolycrystal: Bool { get }
    func fieldSnapshot2D(
        zFree: [Double],
        mu: Double,
        nodalSubstrateSlip: [Float]?,
        nodalSubstratePlasticStrain: [Float]?,
        nodalSubstrateVonMises: [Float]?
    ) -> FieldSnapshot2D
    func extractAlphaDisplayGrid(_ alphaNodes: [Double]) -> [Double]
}

extension PhaseField2DInspectable {
    public var hasOutOfPlaneBuckling: Bool { false }
    public var hasPolycrystal: Bool { false }
}

/// Specialized protocol for 1D C^1 cubic Hermite variational models (preserves exact 1D APIs).
public protocol VariationalModel1D: VariationalModel {
    var mesh: HermiteMesh1D { get }
    var potential: any PotentialFunction { get }
    func nodalProfile(wFree: [Double], mu: Double) -> NodalProfile
}

extension VariationalModel1D {
    public var spatialDimension: Int { 1 }
    public var nFreeDOFs: Int { mesh.nFree }
    public var referenceElementCount: Int { mesh.ne }
    public var metricMatrix: SymmetricStiffness { .banded(mesh.S) }
    public var spinodalInterval1D: (Double, Double)? { potential.spinodalInterval }
    public var defaultGoldstonePinDOFs: [Int] {
        if let mid = mesh.midpointDisplacementFreeDOF { return [mid] }
        return []
    }

    public func spatialSnapshot(wFree: [Double], mu: Double) -> SpatialSnapshot {
        .profile1D(nodalProfile(wFree: wFree, mu: mu))
    }

    public func dotS(_ a: [Double], _ b: [Double]) -> Double {
        mesh.dotS(a, b)
    }

    public func normS(_ a: [Double]) -> Double {
        mesh.normS(a)
    }

    public func canonicalizeEigenvectorSign(_ v: inout [Double]) {
        let dFull = mesh.toFull(v)
        let maxAbs = dFull.reduce(0.0) { max($0, abs($1)) }
        let thresh = 1e-3 * maxAbs
        if let firstSig = dFull.first(where: { abs($0) > thresh }), firstSig < 0.0 {
            for k in 0..<v.count { v[k] = -v[k] }
        }
    }

    public func modeNumberEstimate(_ v: [Double]) -> Int {
        mesh.modeNumberEstimate(v)
    }

    public func translationModes(of wFree: [Double]) -> [[Double]] {
        [mesh.translationMode(of: wFree)]
    }

    public func reflect(_ wFree: [Double]) -> [Double]? {
        mesh.reflect(wFree)
    }
}

/// Lagrangian Strain-Gradient Continuum Model of Salman & Truskinovsky (JMPS 154, 2021):
///
///   E[w; epsBar] = int_0^1 [ f(epsBar + w') + (lam1^2 / 2) (w'')^2 + (1 / (2 lam2^2)) w^2 ] dX
///
/// with homogeneous-shift decomposition u(X) = epsBar * (X - 0.5) + w(X), w(0) = w(1) = 0,
/// and moment-free natural BCs w''(0) = w''(1) = 0.
public struct LagrangianST21Model: VariationalModel1D {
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
            stiffness: K.map { .banded($0) },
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
public struct EulerianAntiCrackModel: VariationalModel1D {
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
            stiffness: K.map { .banded($0) },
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
public enum BuiltinPreset: String, CaseIterable, Identifiable, Sendable, Codable {
    case st21Sec3 = "ST21 §3 — Softening Bar (λ₂ = ∞)"
    case st21Sec4 = "ST21 §4 — Winkler Foundation (λ₂ = 0.45)"
    case eulerianBuriedATW = "Eulerian Anti-Crack — Buried ATW"
    case eulerianST21 = "Eulerian Anti-Crack — ST21 f(η−1)"
    case eulerianSignSym = "Eulerian Sign-Symmetric BC (c = 0.5)"

    case scalar2DST21Strip = "2D ST21 Softening Strip (Natural BC)"
    case scalar2DSquare4Well = "2D Square 4-Well Crystal (2D Modes)"
    case scalar2DPeriodicSlip = "2D Periodic Slip Strip (Periodic BC)"
    case scalar2DUniaxialShear = "2D Uniaxial Double-Well (θ = 20°)"

    case pf2DNiCubicAnisotropic = "2D Ni Cubic Anisotropic Thin Film (Equi-Biaxial, T²)"
    case pf2DAT2UniaxialStrip = "2D AT2 Uniaxial Strip (Reversible Keller)"
    case pf2DAT2ThinFilmSubstrate = "2D AT2 Thin-Film Fragmentation (Substrate, T²)"
    case pf2DAT1UniaxialStrip = "2D AT1 Uniaxial Strip (Threshold Nucleation)"
    case pf2DAT1IrreversibleAmor = "2D AT1 Irreversible Fracture (Amor Split)"
    case pf2DPureShearMiehe = "2D Pure Shear Notched Fracture (Miehe Split)"
    case pf2DStretchedCrackBuckle = "2D Stretched Cracked Sheet — Flank Buckling"
    case pf2DPeriodicHorizCrackBuckle = "2D Periodic Horizontal Crack → Flank Buckling"
    case pf2DCordillChannelBuckle = "2D Bilayer Channel Cracks + Poisson Buckling (Cordill)"
    case pf2DPureShearBuckle = "2D Pure Shear Notched Film — Tip Buckling (Brighenti)"

    case pf1DReversibleAT2Continuation = "1D AT2 Reversible Bar (Keller + BPs)"
    case pf1DFreestandingAT1 = "1D AT1 Freestanding Bar (Single Crack)"
    case pf1DStiffWinklerCascade = "1D Film on Stiff Winkler Substrate (Cascade)"
    case pf1DStiffPlasticSlip = "1D Film on Stiff Substrate (Plastic Slip)"
    case pf1DDeformablePlasticBilayer = "1D Film on Deformable Elastoplastic Substrate"

    public var id: String { rawValue }

    public var isPhaseField1D: Bool {
        switch self {
        case .pf1DReversibleAT2Continuation, .pf1DFreestandingAT1,
             .pf1DStiffWinklerCascade, .pf1DStiffPlasticSlip, .pf1DDeformablePlasticBilayer:
            return true
        default:
            return false
        }
    }

    public var is2D: Bool {
        switch self {
        case .scalar2DST21Strip, .scalar2DSquare4Well, .scalar2DPeriodicSlip, .scalar2DUniaxialShear:
            return true
        default:
            return false
        }
    }

    public var isPhaseField2D: Bool {
        switch self {
        case .pf2DNiCubicAnisotropic, .pf2DAT2UniaxialStrip, .pf2DAT2ThinFilmSubstrate,
             .pf2DAT1UniaxialStrip, .pf2DAT1IrreversibleAmor, .pf2DPureShearMiehe,
             .pf2DStretchedCrackBuckle, .pf2DPeriodicHorizCrackBuckle, .pf2DCordillChannelBuckle, .pf2DPureShearBuckle:
            return true
        default:
            return false
        }
    }

    public var subtitle: String {
        switch self {
        case .st21Sec3: return "Salman & Truskinovsky (2021) Figs. 7–8 · λ₁ = 0.02236"
        case .st21Sec4: return "Salman & Truskinovsky (2021) Figs. 11–12 · λ₁ = 0.0167, λ₂ = 0.45"
        case .eulerianBuriedATW: return "Reduced Buried ATW · α̂ = 1.2×10⁻³, p = 1/Λ"
        case .eulerianST21: return "Eulerian ST21 Potential · α = 10⁻³, p = 1/λ"
        case .eulerianSignSym: return "Unfolded Sign-Symmetric BC · α̂ = 5×10⁻³, c = 0.5"
        case .scalar2DST21Strip: return "2D C¹ B-spline lift of ST21 · 20×14, λ₁ = 0.055, λ₂ = 0.65"
        case .scalar2DSquare4Well: return "4-well crystal f(gx,gy) · c = 0.25, 18×16, transverse 2D branches"
        case .scalar2DPeriodicSlip: return "2D Frenkel–Kontorova · Periodic X₂ seam, 20×12, λ₁ = 0.045"
        case .scalar2DUniaxialShear: return "Landau double-well + shear · Dirichlet X₂, θ = 20°, 18×14"
        case .pf2DNiCubicAnisotropic: return "Degeiter & Salman · Cubic Ni (f = 0.5, A = 1.60), T², stripes (0°) vs squares (45°)"
        case .pf2DAT2UniaxialStrip: return "2D Vectorial AT2 · Isotropic, Plane Stress, 24×14 Q1, snap-back & Morse index"
        case .pf2DAT2ThinFilmSubstrate: return "2D AT2 + Winkler substrate (λ₂ = 0.65) · Doubly-Periodic T², crack arrays"
        case .pf2DAT1UniaxialStrip: return "2D Vectorial AT1 · Exact elastic threshold ε̄ₑ & unilateral localization (α̇ ≥ 0)"
        case .pf2DAT1IrreversibleAmor: return "2D AT1 Irreversible (α̇ ≥ 0) · Amor split, Plane Strain, 32×18 Q1"
        case .pf2DPureShearMiehe: return "2D Pure Shear Irreversible (SENS) · Miehe spectral split, Edge Notch, 24×24 Q1"
        case .pf2DStretchedCrackBuckle: return "6-DOF FvK+MITC4 Sheet · Pure tension crack opening → compressive flank buckling w_z"
        case .pf2DPeriodicHorizCrackBuckle: return "6-DOF FvK+MITC4 · Periodic T², uniaxial vertical stress (E₁₁=-ν, E₂₂=1) → horizontal crack saturation → strip buckling w_z"
        case .pf2DCordillChannelBuckle: return "8-DOF FvK Bilayer · Channel cracks + J₂/Poisson transverse σ₂₂ < 0 → blister buckling"
        case .pf2DPureShearBuckle: return "6-DOF FvK+MITC4 Shear · Center crack → diagonal compressive tip buckling w_z"
        case .pf1DReversibleAT2Continuation: return "1D AT2 + Winkler (λ₂ = 0.22) · Reversible Keller continuation & secondary BPs"
        case .pf1DFreestandingAT1: return "1D AT1 Irreversible · ℓ = 0.025, center defect, analytic σ_c & G_c snap-down"
        case .pf1DStiffWinklerCascade: return "1D AT1 + Stiff Winkler (λ₂ = 0.08) · Quenched G_c disorder, multi-crack cascade"
        case .pf1DStiffPlasticSlip: return "1D AT1 + Shear-Lag Plastic Slip · Huber/EP interface, stress transfer saturation"
        case .pf1DDeformablePlasticBilayer: return "3-DOF 1D Bilayer · Elastoplastic substrate (h_s/h_f = 3, E_s = 0.25), localized p_sub"
        }
    }
}
