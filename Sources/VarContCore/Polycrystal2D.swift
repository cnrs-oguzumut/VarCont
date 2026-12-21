import Foundation

/// Crystallographic orientation distribution mode for 2D polycrystalline films.
public enum PolycrystalOrientationMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case fiber2D = "2D [001] Fiber"
    case random3D = "3D Random (SO(3))"

    public var id: String { rawValue }
}

/// Configuration for Voronoi polycrystalline thin-film microstructure and optional grain-boundary weakening.
public struct PolycrystalConfig2D: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var orientationMode: PolycrystalOrientationMode
    public var grainCount: Int
    public var minMisorientationDeg: Double
    public var gbToughnessRatio: Double
    public var seed: Int
    public var snapMeshToGB: Bool

    public init(
        enabled: Bool = false,
        orientationMode: PolycrystalOrientationMode = .random3D,
        grainCount: Int = 16,
        minMisorientationDeg: Double = 10.0,
        gbToughnessRatio: Double = 1.0,
        seed: Int = 42,
        snapMeshToGB: Bool = false
    ) {
        self.enabled = enabled
        self.orientationMode = orientationMode
        self.grainCount = grainCount
        self.minMisorientationDeg = minMisorientationDeg
        self.gbToughnessRatio = gbToughnessRatio
        self.seed = seed
        self.snapMeshToGB = snapMeshToGB
    }

    enum CodingKeys: String, CodingKey {
        case enabled, orientationMode, grainCount, minMisorientationDeg, gbToughnessRatio, seed, snapMeshToGB
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        orientationMode = try c.decodeIfPresent(PolycrystalOrientationMode.self, forKey: .orientationMode) ?? .random3D
        grainCount = try c.decodeIfPresent(Int.self, forKey: .grainCount) ?? 16
        minMisorientationDeg = try c.decodeIfPresent(Double.self, forKey: .minMisorientationDeg) ?? 10.0
        gbToughnessRatio = try c.decodeIfPresent(Double.self, forKey: .gbToughnessRatio) ?? 1.0
        seed = try c.decodeIfPresent(Int.self, forKey: .seed) ?? 42
        snapMeshToGB = try c.decodeIfPresent(Bool.self, forKey: .snapMeshToGB) ?? false
    }

    /// Clamps parameters into physically and numerically safe ranges.
    public func sanitized() -> PolycrystalConfig2D {
        let safeN = min(64, max(2, grainCount))
        let maxMis: Double = (orientationMode == .fiber2D) ? 35.0 : 45.0
        let safeMis = min(maxMis, max(0.0, minMisorientationDeg.isFinite ? minMisorientationDeg : 10.0))
        let safeRho = min(1.0, max(0.10, gbToughnessRatio.isFinite ? gbToughnessRatio : 1.0))
        return PolycrystalConfig2D(
            enabled: enabled,
            orientationMode: orientationMode,
            grainCount: safeN,
            minMisorientationDeg: safeMis,
            gbToughnessRatio: safeRho,
            seed: seed,
            snapMeshToGB: snapMeshToGB
        )
    }
}

/// Metadata and precomputed rotated 2D elasticity for one Voronoi grain.
public struct PolycrystalGrain: Sendable, Equatable {
    public let id: Int
    public var seedX: Double
    public var seedY: Double
    /// Scalar orientation summary (degrees): in-plane `[0, 90)` for `fiber2D`, out-of-plane `<001>` tilt `[0, 54.74]` for `random3D`.
    public let angleDeg: Double
    /// In-plane azimuth angle `[0, 90)` for crystal crosshair overlays.
    public let inPlaneAzimuthDeg: Double
    public let axesLab: CrystalAxes3D
    public let material: ElasticMaterial2D
    public let biaxialModulus: Double
    /// RGB color in `[0, 1]^3` for preview visualization (cyclic angle hue for 2D, cubic IPF for 3D).
    public let ipfR: Double
    public let ipfG: Double
    public let ipfB: Double
}

/// Element-level microstructure mapping and area-weighted effective medium for a concrete `QuadMesh2D`.
public struct PolycrystalMeshAssignment: Sendable {
    /// Grain ID per `QuadMesh2D.elements` index `ei = ex * ny + ey`.
    public let elemGrain: [Int]
    /// Grain ID in row-major `iy * nx + ix` order for GPU grain-boundary extraction.
    public let elemGrainRowMajor: [Int]
    /// Smooth GB toughness scale per `QuadMesh2D.elements` index `ei = ex * ny + ey`.
    public let elemGBScale: [Double]
    /// Grain orientation summary in row-major `iy * nx + ix` order for `FieldSnapshot2D`.
    public let elemOrientation: [Double]
    /// Grain biaxial modulus in row-major `iy * nx + ix` order for `FieldSnapshot2D`.
    public let elemBiaxialModulus: [Double]
    public let averageVoigt: Voigt3x3
    public let averagePlaneStressVoigt: Voigt3x3
    public let averageOutOfPlaneShear: Double
    public let voigtAverageMaterial: ElasticMaterial2D
}

/// Fast pixel grid generated for interactive Voronoi preview in Polycrystal Studio.
public struct PolycrystalPreviewGrid: Sendable {
    public let resX: Int
    public let resY: Int
    public let grainID: [Int]
    public let gbScale: [Double]
    public let isBoundary: [Bool]
}

/// Deterministic periodic-capable Voronoi polycrystal generator (ported from MTM `MacroscopicGeometry`).
public struct PolycrystalMicrostructure2D: Sendable {
    public let config: PolycrystalConfig2D
    public let originX: Double
    public let originY: Double
    public let lx: Double
    public let ly: Double
    public let periodicX: Bool
    public let periodicY: Bool
    public private(set) var grains: [PolycrystalGrain]
    public let neighborPairs: [(Int, Int)]
    public let pbcSelfContactFree: Bool
    public let minNeighborMisorientationDeg: Double
    public let meanNeighborMisorientationDeg: Double
    public let modulusMin: Double
    public let modulusMax: Double

    public init(
        config: PolycrystalConfig2D,
        baseMaterial: ElasticMaterial2D,
        lx: Double,
        ly: Double,
        originX: Double = 0.0,
        originY: Double = 0.0,
        bcX: EdgeBC2D,
        bcY: EdgeBC2D
    ) {
        let cfg = config.sanitized()
        let safeLx = max(1e-6, lx.isFinite ? lx : 1.0)
        let safeLy = max(1e-6, ly.isFinite ? ly : 1.0)
        let safeOx = originX.isFinite ? originX : 0.0
        let safeOy = originY.isFinite ? originY : 0.0
        let perX = (bcX == .periodic)
        let perY = (bcY == .periodic)

        self.config = cfg
        self.originX = safeOx
        self.originY = safeOy
        self.lx = safeLx
        self.ly = safeLy
        self.periodicX = perX
        self.periodicY = perY

        var rng = SplitMix64RNG(seed: UInt64(bitPattern: Int64(cfg.seed)) ^ 0xA24B_AED4_963E_E407)

        // 1. Stratified-jittered Voronoi seeds with MTM self-contact guard on periodic domains.
        var bestSeeds = Self.generateVoronoiSeeds(
            count: cfg.grainCount,
            lx: safeLx,
            ly: safeLy,
            rng: &rng
        )
        var contactFree = true
        if perX || perY {
            if perX && perY && cfg.grainCount < 4 {
                // On doubly-periodic T^2, fewer than 4 Voronoi cells topologically always self-contact across PBC.
                contactFree = false
            } else {
                contactFree = false
                for attempt in 0..<32 {
                    let cand = (attempt == 0) ? bestSeeds : Self.generateVoronoiSeeds(
                        count: cfg.grainCount,
                        lx: safeLx,
                        ly: safeLy,
                        rng: &rng
                    )
                    if !Self.hasSelfContactingVoronoiCell(
                        seeds: cand,
                        lx: safeLx,
                        ly: safeLy,
                        periodicX: perX,
                        periodicY: perY
                    ) {
                        bestSeeds = cand
                        contactFree = true
                        break
                    }
                }
            }
        }
        self.pbcSelfContactFree = contactFree

        // 2. Periodic Voronoi neighbor adjacency graph on a coarse aspect-matched grid.
        let pairs = Self.voronoiNeighborPairs(
            seeds: bestSeeds,
            lx: safeLx,
            ly: safeLy,
            periodicX: perX,
            periodicY: perY
        )
        self.neighborPairs = pairs

        var adj = Array(repeating: [Int](), count: cfg.grainCount)
        for (a, b) in pairs {
            adj[a].append(b)
            adj[b].append(a)
        }

        // 3. Assign grain orientations sequentially, enforcing neighbor misorientation floor when possible.
        var assignedAxes: [CrystalAxes3D?] = Array(repeating: nil, count: cfg.grainCount)
        var assignedFiberAngles: [Double?] = Array(repeating: nil, count: cfg.grainCount)

        for k in 0..<cfg.grainCount {
            let nbrs = adj[k].filter { assignedAxes[$0] != nil }
            let targetMin = cfg.minMisorientationDeg
            let maxAttempts = (targetMin > 1e-6 && !nbrs.isEmpty) ? 64 : 1

            var bestAxes = CrystalAxes3D.identity
            var bestFiberAngle = 0.0
            var bestMinMis = -1.0

            for _ in 0..<maxAttempts {
                let candFiberAngle: Double
                let candAxes: CrystalAxes3D
                switch cfg.orientationMode {
                case .fiber2D:
                    candFiberAngle = rng.nextUniform01() * 90.0
                    candAxes = CrystalAxes3D.rotationZ(angleDeg: candFiberAngle)
                case .random3D:
                    candAxes = Self.sampleUniformSO3(rng: &rng)
                    candFiberAngle = candAxes.outOfPlaneTiltDeg
                }

                if nbrs.isEmpty || targetMin <= 1e-6 {
                    bestAxes = candAxes
                    bestFiberAngle = candFiberAngle
                    break
                }

                var minMis = Double.infinity
                for nb in nbrs {
                    let mis: Double
                    switch cfg.orientationMode {
                    case .fiber2D:
                        mis = Self.misorientation2DFiberDeg(candFiberAngle, assignedFiberAngles[nb]!)
                    case .random3D:
                        mis = Self.cubicDisorientationDeg(candAxes, assignedAxes[nb]!)
                    }
                    if mis < minMis { minMis = mis }
                }

                if minMis >= targetMin {
                    bestAxes = candAxes
                    bestFiberAngle = candFiberAngle
                    bestMinMis = minMis
                    break
                }
                if minMis > bestMinMis {
                    bestMinMis = minMis
                    bestAxes = candAxes
                    bestFiberAngle = candFiberAngle
                }
            }

            assignedAxes[k] = bestAxes
            assignedFiberAngles[k] = bestFiberAngle
        }

        // 4. Construct per-grain ElasticMaterial2D & display metadata.
        var builtGrains: [PolycrystalGrain] = []
        builtGrains.reserveCapacity(cfg.grainCount)
        var mMin = Double.infinity
        var mMax = -Double.infinity
        for k in 0..<cfg.grainCount {
            let axes = assignedAxes[k]!
            let ang = assignedFiberAngles[k]!
            let az = (cfg.orientationMode == .fiber2D) ? ang : axes.inPlaneAzimuthDeg
            let gMat = baseMaterial.withOrientation3D(axes, angleDeg: ang)
            let bMod = gMat.biaxialModulus
            if bMod < mMin { mMin = bMod }
            if bMod > mMax { mMax = bMod }
            let rgb: (Double, Double, Double)
            switch cfg.orientationMode {
            case .fiber2D:
                rgb = Self.cyclicAngleRGB(angleDeg: ang)
            case .random3D:
                rgb = Self.cubicIPFRGB(axes: axes)
            }
            builtGrains.append(PolycrystalGrain(
                id: k,
                seedX: safeOx + bestSeeds[k].0,
                seedY: safeOy + bestSeeds[k].1,
                angleDeg: ang,
                inPlaneAzimuthDeg: az,
                axesLab: axes,
                material: gMat,
                biaxialModulus: bMod,
                ipfR: rgb.0,
                ipfG: rgb.1,
                ipfB: rgb.2
            ))
        }
        self.grains = builtGrains
        self.modulusMin = mMin.isFinite ? mMin : baseMaterial.biaxialModulus
        self.modulusMax = mMax.isFinite ? mMax : baseMaterial.biaxialModulus

        // 5. Measure achieved neighbor misorientation statistics.
        if pairs.isEmpty {
            self.minNeighborMisorientationDeg = 0.0
            self.meanNeighborMisorientationDeg = 0.0
        } else {
            var minAchieved = Double.infinity
            var sumAchieved = 0.0
            for (a, b) in pairs {
                let mis: Double
                switch cfg.orientationMode {
                case .fiber2D:
                    mis = Self.misorientation2DFiberDeg(builtGrains[a].angleDeg, builtGrains[b].angleDeg)
                case .random3D:
                    mis = Self.cubicDisorientationDeg(builtGrains[a].axesLab, builtGrains[b].axesLab)
                }
                if mis < minAchieved { minAchieved = mis }
                sumAchieved += mis
            }
            self.minNeighborMisorientationDeg = minAchieved.isFinite ? minAchieved : 0.0
            self.meanNeighborMisorientationDeg = sumAchieved / Double(pairs.count)
        }
    }

    // MARK: - Torus Metric & Seed Placement

    /// Returns a copy with any Voronoi seed sitting outside carved solid elements projected
    /// onto the centroid of the nearest solid element so cutouts do not induce cross-void Voronoi leaks.
    /// If the mesh carries locked `gbSnapSeedCoords` recorded during GB-snapping, uses those exact seeds.
    public func clampedToSolid(_ mesh: QuadMesh2D) -> PolycrystalMicrostructure2D {
        if let locked = mesh.gbSnapSeedCoords, locked.count == grains.count {
            var copy = self
            var updated = copy.grains
            for k in 0..<updated.count {
                updated[k].seedX = locked[k].0
                updated[k].seedY = locked[k].1
            }
            copy.grains = updated
            return copy
        }
        guard !mesh.isStructured, !mesh.hasPeriodicBC, !mesh.elements.isEmpty, !grains.isEmpty else { return self }
        if mesh.isTriangular {
            var cx = [Double](), cy = [Double]()
            cx.reserveCapacity(mesh.elements.count); cy.reserveCapacity(mesh.elements.count)
            for (ei, el) in mesh.elements.enumerated() {
                if let ec = mesh.elemPhysicalCoords {
                    let c = ec[ei]
                    cx.append((c.0.0 + c.1.0 + c.2.0) / 3.0)
                    cy.append((c.0.1 + c.1.1 + c.2.1) / 3.0)
                } else {
                    let nds = el.nodes
                    cx.append((mesh.nodeX[nds.0] + mesh.nodeX[nds.1] + mesh.nodeX[nds.2]) / 3.0)
                    cy.append((mesh.nodeY[nds.0] + mesh.nodeY[nds.1] + mesh.nodeY[nds.2]) / 3.0)
                }
            }
            // Check exact point-in-triangle inclusion before clamping so valid seeds inside coarse graded triangles stay put.
            let nTris = mesh.elements.count
            var needsClampTris = [Bool](repeating: false, count: grains.count)
            var usedCentroids = Set<Int>()
            usedCentroids.reserveCapacity(grains.count)
            for k in 0..<grains.count {
                let px = grains[k].seedX, py = grains[k].seedY
                var inside = false
                for ei in 0..<nTris {
                    let nds = mesh.elements[ei].nodes
                    let x0 = mesh.nodeX[nds.0], y0 = mesh.nodeY[nds.0]
                    let x1 = mesh.nodeX[nds.1], y1 = mesh.nodeY[nds.1]
                    let x2 = mesh.nodeX[nds.2], y2 = mesh.nodeY[nds.2]
                    let det = (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2)
                    guard abs(det) > 1e-24 else { continue }
                    let l0 = ((y1 - y2) * (px - x2) + (x2 - x1) * (py - y2)) / det
                    let l1 = ((y2 - y0) * (px - x2) + (x0 - x2) * (py - y2)) / det
                    let l2 = 1.0 - l0 - l1
                    if l0 >= -1e-6 && l1 >= -1e-6 && l2 >= -1e-6 {
                        inside = true
                        usedCentroids.insert(ei)
                        break
                    }
                }
                if !inside { needsClampTris[k] = true }
            }
            if !needsClampTris.contains(true) { return self }
            var copy = self
            var moved = copy.grains
            for k in 0..<moved.count where needsClampTris[k] {
                let sx = moved[k].seedX, sy = moved[k].seedY
                var bestFreeIdx = -1, bestFreeD2 = Double.infinity
                var bestAnyIdx = 0, bestAnyD2 = Double.infinity
                for ei in 0..<cx.count {
                    let dx = cx[ei] - sx, dy = cy[ei] - sy
                    let d2 = dx * dx + dy * dy
                    if d2 < bestAnyD2 { bestAnyD2 = d2; bestAnyIdx = ei }
                    if !usedCentroids.contains(ei) && d2 < bestFreeD2 { bestFreeD2 = d2; bestFreeIdx = ei }
                }
                let chosen = (bestFreeIdx >= 0) ? bestFreeIdx : bestAnyIdx
                usedCentroids.insert(chosen)
                moved[k].seedX = cx[chosen]
                moved[k].seedY = cy[chosen]
            }
            copy.grains = moved
            return copy
        }
        var quads: [(Int, Int, Int, Int)] = []
        quads.reserveCapacity(mesh.elements.count)
        for el in mesh.elements { quads.append(el.nodes) }
        return clampedToSolid(nodeX: mesh.nodeX, nodeY: mesh.nodeY, quads: quads, hChar: mesh.hChar)
    }

    /// Overload operating directly on raw vertex arrays and quad tuples (used during mesh construction before `QuadMesh2D` is finalized).
    public func clampedToSolid(
        nodeX: [Double],
        nodeY: [Double],
        quads: [(Int, Int, Int, Int)],
        hChar: Double
    ) -> PolycrystalMicrostructure2D {
        guard !quads.isEmpty, !grains.isEmpty else { return self }
        var centroidsX: [Double] = []
        var centroidsY: [Double] = []
        centroidsX.reserveCapacity(quads.count)
        centroidsY.reserveCapacity(quads.count)
        for q in quads {
            centroidsX.append(0.25 * (nodeX[q.0] + nodeX[q.1] + nodeX[q.2] + nodeX[q.3]))
            centroidsY.append(0.25 * (nodeY[q.0] + nodeY[q.1] + nodeY[q.2] + nodeY[q.3]))
        }
        let maxSnapThresh2 = (0.75 * hChar) * (0.75 * hChar)
        var copy = self
        var moved = copy.grains
        var usedCentroids = Set<Int>()
        usedCentroids.reserveCapacity(moved.count)
        var needsClamp: [(grainIdx: Int, fallbackIdx: Int)] = []

        for k in 0..<moved.count {
            let sx = moved[k].seedX
            let sy = moved[k].seedY
            var bestIdx = 0
            var bestD2 = Double.infinity
            for ei in 0..<centroidsX.count {
                let dx = centroidsX[ei] - sx
                let dy = centroidsY[ei] - sy
                let d2 = dx * dx + dy * dy
                if d2 < bestD2 { bestD2 = d2; bestIdx = ei }
            }
            if bestD2 <= maxSnapThresh2 {
                usedCentroids.insert(bestIdx)
            } else {
                needsClamp.append((k, bestIdx))
            }
        }

        for item in needsClamp {
            let k = item.grainIdx
            let sx = moved[k].seedX
            let sy = moved[k].seedY
            var bestFreeIdx = -1
            var bestFreeD2 = Double.infinity
            for ei in 0..<centroidsX.count where !usedCentroids.contains(ei) {
                let dx = centroidsX[ei] - sx
                let dy = centroidsY[ei] - sy
                let d2 = dx * dx + dy * dy
                if d2 < bestFreeD2 { bestFreeD2 = d2; bestFreeIdx = ei }
            }
            let chosen = (bestFreeIdx >= 0) ? bestFreeIdx : item.fallbackIdx
            usedCentroids.insert(chosen)
            moved[k].seedX = centroidsX[chosen]
            moved[k].seedY = centroidsY[chosen]
        }
        copy.grains = moved
        return copy
    }

    /// Computes exact perpendicular distance and displacement vector from `(x, y)` onto its nearest Voronoi bisector.
    @inline(__always)
    public func nearestGBProjection(x: Double, y: Double) -> (dist: Double, projDx: Double, projDy: Double) {
        guard grains.count > 1 else { return (Double.infinity, 0.0, 0.0) }
        var g1 = 0
        var d1Sq = Double.infinity
        var r1x = 0.0, r1y = 0.0
        for i in 0..<grains.count {
            let s = grains[i]
            let dx = Self.minImage(x - s.seedX, lx, periodic: periodicX)
            let dy = Self.minImage(y - s.seedY, ly, periodic: periodicY)
            let dSq = dx * dx + dy * dy
            if dSq < d1Sq {
                d1Sq = dSq; g1 = i; r1x = dx; r1y = dy
            }
        }
        var bestDist = Double.infinity
        var bestDx = 0.0
        var bestDy = 0.0
        for j in 0..<grains.count where j != g1 {
            let sj = grains[j]
            let dxj = Self.minImage(x - sj.seedX, lx, periodic: periodicX)
            let dyj = Self.minImage(y - sj.seedY, ly, periodic: periodicY)
            let dSq = dxj * dxj + dyj * dyj
            let sx = r1x - dxj
            let sy = r1y - dyj
            let sep = hypot(sx, sy)
            guard sep > 1e-12 else { continue }
            let dist = max(0.0, (dSq - d1Sq) / (2.0 * sep))
            if dist < bestDist {
                bestDist = dist
                bestDx = dist * (sx / sep)
                bestDy = dist * (sy / sep)
            }
        }
        return (bestDist, bestDx, bestDy)
    }

    @inline(__always)
    public static func minImage(_ d: Double, _ length: Double, periodic: Bool) -> Double {
        guard periodic && length > 1e-18 else { return d }
        return d - length * (d / length).rounded()
    }

    @inline(__always)
    public func nearestTwoGrains(x: Double, y: Double) -> (g1: Int, g2: Int, d1Sq: Double, d2Sq: Double, dGB: Double) {
        var g1 = 0
        var g2 = 0
        var d1Sq = Double.infinity
        var d2Sq = Double.infinity
        var r1x = 0.0, r1y = 0.0

        for i in 0..<grains.count {
            let s = grains[i]
            let dx = Self.minImage(x - s.seedX, lx, periodic: periodicX)
            let dy = Self.minImage(y - s.seedY, ly, periodic: periodicY)
            let dSq = dx * dx + dy * dy
            if dSq < d1Sq {
                d2Sq = d1Sq; g2 = g1
                d1Sq = dSq; g1 = i; r1x = dx; r1y = dy
            } else if dSq < d2Sq {
                d2Sq = dSq; g2 = i
            }
        }

        guard grains.count > 1 else {
            return (0, 0, d1Sq, d1Sq, Double.infinity)
        }
        // Exact globally C^0 Euclidean distance from (x, y) to the convex Voronoi boundary ∂V(g1) = min_{j != g1} dist(x, ∂H_{g1,j}).
        var dGB = Double.infinity
        for j in 0..<grains.count where j != g1 {
            let sj = grains[j]
            let dx = Self.minImage(x - sj.seedX, lx, periodic: periodicX)
            let dy = Self.minImage(y - sj.seedY, ly, periodic: periodicY)
            let dSq = dx * dx + dy * dy
            let sep = hypot(dx - r1x, dy - r1y)
            guard sep > 1e-12 else { continue }
            let dist = max(0.0, (dSq - d1Sq) / (2.0 * sep))
            if dist < dGB { dGB = dist }
        }
        return (g1, g2, d1Sq, d2Sq, dGB)
    }

    /// Assigns Voronoi grain IDs, smooth bisector GB toughness multipliers, and exact area-weighted Voigt average to a `QuadMesh2D`.
    public func assignToMesh(_ mesh: QuadMesh2D, ell: Double) -> PolycrystalMeshAssignment {
        let nElems = mesh.elements.count
        var elemGrain = [Int](repeating: 0, count: nElems)
        var elemGrainRM = [Int](repeating: 0, count: nElems)
        var elemGBScale = [Double](repeating: 1.0, count: nElems)
        var elemOrient = [Double](repeating: 0.0, count: nElems)
        var elemMod = [Double](repeating: 0.0, count: nElems)

        let perX = mesh.isStructured && (mesh.bcX == .periodic)
        let perY = mesh.isStructured && (mesh.bcY == .periodic)
        let nodeX = mesh.nodeX
        let nodeY = mesh.nodeY
        let rho = config.gbToughnessRatio
        let hasGB = (rho < 1.0 - 1e-9) && grains.count > 1
        let wGB = max(0.75 * max(1e-6, ell), mesh.hChar)
        let inv2W2 = 0.5 / (wGB * wGB)

        var avgVoigt = Voigt3x3.zero
        var avgPS = Voigt3x3.zero
        var avgOI = PlaneStrainOutOfPlane3x3.zero
        var avgShear = 0.0
        var totalWeight = 0.0

        for ei in 0..<nElems {
            let elem = mesh.elements[ei]
            let nds = elem.nodes
            let cx: Double
            let cy: Double
            if mesh.isTriangular {
                let perTX = (mesh.bcX == .periodic)
                let perTY = (mesh.bcY == .periodic)
                let cxRaw: Double
                let cyRaw: Double
                if let ec = mesh.elemPhysicalCoords {
                    let c = ec[ei]
                    cxRaw = (c.0.0 + c.1.0 + c.2.0) / 3.0
                    cyRaw = (c.0.1 + c.1.1 + c.2.1) / 3.0
                } else {
                    cxRaw = (nodeX[nds.0] + nodeX[nds.1] + nodeX[nds.2]) / 3.0
                    cyRaw = (nodeY[nds.0] + nodeY[nds.1] + nodeY[nds.2]) / 3.0
                }
                cx = perTX ? Self.wrapPos(cxRaw, mesh.lx) : cxRaw
                cy = perTY ? Self.wrapPos(cyRaw, mesh.ly) : cyRaw
            } else {
                // Exact seam unwrap matching QuadMesh2D so jittered periodic boundary elements wrap cleanly.
                let wrapX1 = (perX && elem.ex == mesh.nx - 1) ? mesh.lx : 0.0
                let wrapY1 = (perY && elem.ey == mesh.ny - 1) ? mesh.ly : 0.0
                let cxRaw = 0.25 * (nodeX[nds.0] + nodeX[nds.1] + wrapX1 + nodeX[nds.2] + wrapX1 + nodeX[nds.3])
                let cyRaw = 0.25 * (nodeY[nds.0] + nodeY[nds.1] + nodeY[nds.2] + wrapY1 + nodeY[nds.3] + wrapY1)
                cx = perX ? Self.wrapPos(cxRaw, mesh.lx) : cxRaw
                cy = perY ? Self.wrapPos(cyRaw, mesh.ly) : cyRaw
            }

            let hit = nearestTwoGrains(x: cx, y: cy)
            let g = hit.g1
            elemGrain[ei] = g
            let gr = grains[g]
            let rowMajorIdx = mesh.isStructured ? (elem.ey * mesh.nx + elem.ex) : ei
            elemGrainRM[rowMajorIdx] = g
            elemOrient[rowMajorIdx] = gr.angleDeg
            elemMod[rowMajorIdx] = gr.biaxialModulus

            if hasGB {
                let dGB = hit.dGB
                let wFactor = 1.0 - (1.0 - rho) * exp(-(dGB * dGB) * inv2W2)
                elemGBScale[ei] = min(1.0, max(0.05, wFactor))
            }

            var eWeight = 0.0
            for gp in elem.gaussPoints { eWeight += gp.weight }
            totalWeight += eWeight
            avgVoigt = avgVoigt.combined(scaleA: 1.0, with: gr.material.cubicVoigt, scaleB: eWeight)
            avgPS = avgPS.combined(scaleA: 1.0, with: gr.material.cubicPlaneStressVoigt, scaleB: eWeight)
            avgOI = avgOI.adding(gr.material.cubicPlaneStrainOutOfPlane, scale: eWeight)
            avgShear += eWeight * gr.material.cubicOutOfPlaneShear
        }

        let invW = totalWeight > 1e-18 ? (1.0 / totalWeight) : 1.0
        let finalVoigt = avgVoigt.combined(scaleA: invW, with: .zero, scaleB: 0.0)
        let finalPS = avgPS.combined(scaleA: invW, with: .zero, scaleB: 0.0)
        let finalOI = avgOI.scaled(by: invW)
        let finalShear = avgShear * invW
        let avgMat = (grains.first?.material ?? ElasticMaterial2D()).withCustomCubicVoigt(
            finalVoigt,
            planeStressVoigt: finalPS,
            outOfPlaneShear: finalShear,
            planeStrainOutOfPlane: finalOI
        )

        return PolycrystalMeshAssignment(
            elemGrain: elemGrain,
            elemGrainRowMajor: elemGrainRM,
            elemGBScale: elemGBScale,
            elemOrientation: elemOrient,
            elemBiaxialModulus: elemMod,
            averageVoigt: finalVoigt,
            averagePlaneStressVoigt: finalPS,
            averageOutOfPlaneShear: finalShear,
            voigtAverageMaterial: avgMat
        )
    }

    /// Generates an interactive preview grid for SwiftUI Canvas visualization.
    public func buildPreviewGrid(resX: Int, resY: Int, ell: Double, gbToughnessRatio overrideRho: Double? = nil) -> PolycrystalPreviewGrid {
        let nx = max(8, resX)
        let ny = max(8, resY)
        var grainID = [Int](repeating: 0, count: nx * ny)
        var gbScale = [Double](repeating: 1.0, count: nx * ny)
        var isBoundary = [Bool](repeating: false, count: nx * ny)

        let rho = min(1.0, max(0.10, overrideRho ?? config.gbToughnessRatio))
        let hasGB = (rho < 1.0 - 1e-9) && grains.count > 1
        let wGB = max(0.75 * max(1e-4, ell), max(lx / Double(nx), ly / Double(ny)))
        let inv2W2 = 0.5 / (wGB * wGB)

        for iy in 0..<ny {
            let y = originY + (Double(iy) + 0.5) * ly / Double(ny)
            let row = iy * nx
            for ix in 0..<nx {
                let x = originX + (Double(ix) + 0.5) * lx / Double(nx)
                let hit = nearestTwoGrains(x: x, y: y)
                grainID[row + ix] = hit.g1
                if hasGB {
                    let dGB = hit.dGB
                    gbScale[row + ix] = 1.0 - (1.0 - rho) * exp(-(dGB * dGB) * inv2W2)
                }
            }
        }

        for iy in 0..<ny {
            let row = iy * nx
            let rowUp = ((iy + 1) % ny) * nx
            for ix in 0..<nx {
                let g = grainID[row + ix]
                if ix + 1 < nx || periodicX {
                    let gx = grainID[row + ((ix + 1) % nx)]
                    if gx != g { isBoundary[row + ix] = true }
                }
                if iy + 1 < ny || periodicY {
                    let gy = grainID[rowUp + ix]
                    if gy != g { isBoundary[row + ix] = true }
                }
            }
        }

        return PolycrystalPreviewGrid(
            resX: nx,
            resY: ny,
            grainID: grainID,
            gbScale: gbScale,
            isBoundary: isBoundary
        )
    }

    // MARK: - MTM Seed Generation, Self-Contact Check & Neighbor Graph

    @inline(__always)
    private static func wrapPos(_ x: Double, _ length: Double) -> Double {
        let r = x.truncatingRemainder(dividingBy: length)
        return r >= 0.0 ? r : (r + length)
    }

    private static func generateVoronoiSeeds(
        count: Int,
        lx: Double,
        ly: Double,
        rng: inout SplitMix64RNG
    ) -> [(Double, Double)] {
        let aspect = max(0.25, min(4.0, lx / max(1e-9, ly)))
        let cols = max(1, Int(ceil(sqrt(Double(count) * aspect))))
        let rows = max(1, (count + cols - 1) / cols)

        var cells: [(Int, Int)] = []
        cells.reserveCapacity(cols * rows)
        for r in 0..<rows {
            for c in 0..<cols {
                cells.append((c, r))
            }
        }
        // Fisher-Yates shuffle so any unused trailing grid cells are spatially random
        if cells.count > 1 {
            for i in stride(from: cells.count - 1, through: 1, by: -1) {
                let j = Int(rng.nextU64() % UInt64(i + 1))
                if i != j { cells.swapAt(i, j) }
            }
        }

        var seeds: [(Double, Double)] = []
        seeds.reserveCapacity(count)
        for k in 0..<count {
            let (c, r) = cells[k]
            let jitterX = 0.20 + 0.60 * rng.nextUniform01()
            let jitterY = 0.20 + 0.60 * rng.nextUniform01()
            let fx = (Double(c) + jitterX) / Double(cols)
            let fy = (Double(r) + jitterY) / Double(rows)
            seeds.append((fx * lx, fy * ly))
        }
        return seeds
    }

    /// MTM `findSelfContactingVoronoiCell` port: verifies no Voronoi cell wraps around a periodic axis
    /// to touch its own periodic image.
    private static func hasSelfContactingVoronoiCell(
        seeds: [(Double, Double)],
        lx: Double,
        ly: Double,
        periodicX: Bool,
        periodicY: Bool
    ) -> Bool {
        let n = seeds.count
        guard periodicX || periodicY else { return false }
        if (periodicX && periodicY && n < 4) || n < 2 {
            return true
        }
        let nSamples = 32
        let tol = 1e-12 * max(lx * lx, ly * ly)

        for i in 0..<n {
            let sx = seeds[i].0
            let sy = seeds[i].1

            func hasCloserOther(px: Double, py: Double, dSelfSq: Double) -> Bool {
                for j in 0..<n where j != i {
                    let dx = minImage(px - seeds[j].0, lx, periodic: periodicX)
                    let dy = minImage(py - seeds[j].1, ly, periodic: periodicY)
                    if dx * dx + dy * dy + tol < dSelfSq {
                        return true
                    }
                }
                return false
            }

            if periodicX {
                let halfLx = 0.5 * lx
                let px = wrapPos(sx + halfLx, lx)
                for t in 0..<nSamples {
                    let py: Double
                    let dyTrue: Double
                    if periodicY {
                        dyTrue = ((Double(t) + 0.5) / Double(nSamples) - 0.5) * ly
                        py = wrapPos(sy + dyTrue, ly)
                    } else {
                        py = ((Double(t) + 0.5) / Double(nSamples)) * ly
                        dyTrue = py - sy
                    }
                    let dSelfSq = halfLx * halfLx + dyTrue * dyTrue
                    if !hasCloserOther(px: px, py: py, dSelfSq: dSelfSq) {
                        return true
                    }
                }
            }
            if periodicY {
                let halfLy = 0.5 * ly
                let py = wrapPos(sy + halfLy, ly)
                for t in 0..<nSamples {
                    let px: Double
                    let dxTrue: Double
                    if periodicX {
                        dxTrue = ((Double(t) + 0.5) / Double(nSamples) - 0.5) * lx
                        px = wrapPos(sx + dxTrue, lx)
                    } else {
                        px = ((Double(t) + 0.5) / Double(nSamples)) * lx
                        dxTrue = px - sx
                    }
                    let dSelfSq = dxTrue * dxTrue + halfLy * halfLy
                    if !hasCloserOther(px: px, py: py, dSelfSq: dSelfSq) {
                        return true
                    }
                }
            }
        }
        return false
    }

    private static func voronoiNeighborPairs(
        seeds: [(Double, Double)],
        lx: Double,
        ly: Double,
        periodicX: Bool,
        periodicY: Bool
    ) -> [(Int, Int)] {
        let n = seeds.count
        guard n > 1 else { return [] }
        let aspect = max(0.35, min(3.0, lx / max(1e-9, ly)))
        let nx = max(48, min(120, Int((72.0 * sqrt(aspect)).rounded())))
        let ny = max(48, min(120, Int((72.0 / sqrt(aspect)).rounded())))
        var grid = [Int](repeating: 0, count: nx * ny)

        for iy in 0..<ny {
            let y = (Double(iy) + 0.5) * ly / Double(ny)
            let row = iy * nx
            for ix in 0..<nx {
                let x = (Double(ix) + 0.5) * lx / Double(nx)
                var best = 0
                var bestD = Double.infinity
                for i in 0..<n {
                    let dx = minImage(x - seeds[i].0, lx, periodic: periodicX)
                    let dy = minImage(y - seeds[i].1, ly, periodic: periodicY)
                    let d = dx * dx + dy * dy
                    if d < bestD { bestD = d; best = i }
                }
                grid[row + ix] = best
            }
        }

        var edgeSet = Set<Int>()
        @inline(__always) func addPair(_ a: Int, _ b: Int) {
            guard a != b else { return }
            let lo = min(a, b)
            let hi = max(a, b)
            edgeSet.insert((lo << 16) | hi)
        }

        for iy in 0..<ny {
            let row = iy * nx
            let nextRow = ((iy + 1) % ny) * nx
            for ix in 0..<nx {
                let g = grid[row + ix]
                if ix + 1 < nx || periodicX {
                    addPair(g, grid[row + ((ix + 1) % nx)])
                }
                if iy + 1 < ny || periodicY {
                    addPair(g, grid[nextRow + ix])
                }
            }
        }

        return edgeSet.sorted().map { ($0 >> 16, $0 & 0xFFFF) }
    }

    // MARK: - Orientation Sampling & Cubic Symmetry Disorientation

    /// Haar-uniform random `R in SO(3)` via Shoemake's Marsaglia subgroup method.
    private static func sampleUniformSO3(rng: inout SplitMix64RNG) -> CrystalAxes3D {
        let u1 = rng.nextUniform01()
        let u2 = rng.nextUniform01() * 2.0 * .pi
        let u3 = rng.nextUniform01() * 2.0 * .pi
        let s1 = sqrt(max(0.0, 1.0 - u1))
        let s2 = sqrt(max(0.0, u1))
        let qx = s1 * sin(u2)
        let qy = s1 * cos(u2)
        let qz = s2 * sin(u3)
        let qw = s2 * cos(u3)
        return CrystalAxes3D.fromUnitQuaternion(w: qw, x: qx, y: qy, z: qz)
    }

    public static func misorientation2DFiberDeg(_ aDeg: Double, _ bDeg: Double) -> Double {
        var d = abs((aDeg - bDeg).truncatingRemainder(dividingBy: 90.0))
        if d > 45.0 { d = 90.0 - d }
        return d
    }

    /// 24 cubic rotational symmetry elements in `O subset SO(3)`: `(perm0, perm1, perm2, sign0, sign1, sign2)`.
    private static let cubicSymmetryOps: [(Int, Int, Int, Double, Double, Double)] = {
        let perms: [(Int, Int, Int, Double)] = [
            (0, 1, 2,  1.0), (1, 2, 0,  1.0), (2, 0, 1,  1.0),
            (0, 2, 1, -1.0), (2, 1, 0, -1.0), (1, 0, 2, -1.0)
        ]
        var ops: [(Int, Int, Int, Double, Double, Double)] = []
        ops.reserveCapacity(24)
        for (p0, p1, p2, detP) in perms {
            for s0 in [-1.0, 1.0] {
                for s1 in [-1.0, 1.0] {
                    let s2 = detP * s0 * s1
                    ops.append((p0, p1, p2, s0, s1, s2))
                }
            }
        }
        return ops
    }()

    /// Exact Mackenzie disorientation angle (degrees, in `[0, 62.8°]`) between two 3D cubic orientations.
    public static func cubicDisorientationDeg(_ a: CrystalAxes3D, _ b: CrystalAxes3D) -> Double {
        // Compute M = R_A^T * R_B (rows = columns of A, cols = columns of B)
        let ax = [a.a0x, a.a1x, a.a2x]
        let ay = [a.a0y, a.a1y, a.a2y]
        let az = [a.a0z, a.a1z, a.a2z]
        let bx = [b.a0x, b.a1x, b.a2x]
        let by = [b.a0y, b.a1y, b.a2y]
        let bz = [b.a0z, b.a1z, b.a2z]

        let m00 = ax[0] * bx[0] + ay[0] * by[0] + az[0] * bz[0]
        let m01 = ax[0] * bx[1] + ay[0] * by[1] + az[0] * bz[1]
        let m02 = ax[0] * bx[2] + ay[0] * by[2] + az[0] * bz[2]
        let m10 = ax[1] * bx[0] + ay[1] * by[0] + az[1] * bz[0]
        let m11 = ax[1] * bx[1] + ay[1] * by[1] + az[1] * bz[1]
        let m12 = ax[1] * bx[2] + ay[1] * by[2] + az[1] * bz[2]
        let m20 = ax[2] * bx[0] + ay[2] * by[0] + az[2] * bz[0]
        let m21 = ax[2] * bx[1] + ay[2] * by[1] + az[2] * bz[1]
        let m22 = ax[2] * bx[2] + ay[2] * by[2] + az[2] * bz[2]
        let m = [[m00, m01, m02], [m10, m11, m12], [m20, m21, m22]]

        var maxTrace = -3.0
        for (p0, p1, p2, s0, s1, s2) in cubicSymmetryOps {
            let tr = s0 * m[0][p0] + s1 * m[1][p1] + s2 * m[2][p2]
            if tr > maxTrace { maxTrace = tr }
        }
        let cosTheta = min(1.0, max(-1.0, 0.5 * (maxTrace - 1.0)))
        return acos(cosTheta) * 180.0 / Double.pi
    }

    // MARK: - Orientation Coloring Helpers

    private static func cyclicAngleRGB(angleDeg: Double) -> (Double, Double, Double) {
        var h = (angleDeg / 90.0).truncatingRemainder(dividingBy: 1.0)
        if h < 0.0 { h += 1.0 }
        let s = 0.72
        let v = 0.88
        let i = Int(floor(h * 6.0)) % 6
        let f = h * 6.0 - floor(h * 6.0)
        let p = v * (1.0 - s)
        let q = v * (1.0 - f * s)
        let t = v * (1.0 - (1.0 - f) * s)
        switch i {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }

    /// Standard cubic IPF `[001]=red, [011]=green, [111]=blue` coloring along lab normal `Z`.
    private static func cubicIPFRGB(axes: CrystalAxes3D) -> (Double, Double, Double) {
        var c0 = abs(axes.a0z)
        var c1 = abs(axes.a1z)
        var c2 = abs(axes.a2z)
        // Sort descending: u >= v >= w >= 0
        if c0 < c1 { swap(&c0, &c1) }
        if c1 < c2 { swap(&c1, &c2) }
        if c0 < c1 { swap(&c0, &c1) }
        let rRaw = max(0.0, c0 - c1)
        let gRaw = max(0.0, c1 - c2)
        let bRaw = max(0.0, c2)
        let m = max(1e-12, max(rRaw, max(gRaw, bRaw)))
        let r = pow(rRaw / m, 0.80)
        let g = pow(gRaw / m, 0.80)
        let b = pow(bRaw / m, 0.80)
        return (0.14 + 0.82 * r, 0.14 + 0.82 * g, 0.14 + 0.82 * b)
    }
}

/// Fast deterministic SplitMix64 PRNG matching `QuadMesh2D` and `PhaseFieldFracture2DModel`.
private struct SplitMix64RNG {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = (seed == 0) ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    mutating func nextU64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func nextUniform01() -> Double {
        Double(nextU64() >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }
}
