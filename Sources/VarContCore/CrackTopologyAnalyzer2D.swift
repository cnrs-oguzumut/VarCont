import Foundation

// MARK: - Options & Result Types

public struct CrackTopologyOptions: Codable, Sendable, Equatable {
    /// Damage threshold `α_th` separating intact film (`α < α_th`) from cracked regions (`α ≥ α_th`).
    public var alphaThreshold: Double = 0.5
    /// Prune degree-1 skeleton spurs attached to a junction shorter than `max(2.2 * hPixel, minSpurLengthFactor * ell)`.
    public var minSpurLengthFactor: Double = 1.5
    /// Upper bound on the longer dimension of the isotropic raster grid used for Zhang–Suen thinning.
    public var maxRasterSide: Int = 384
    /// Number of angular bins over `[0°, 180°)` for the orientation rose diagram.
    public var orientationBins: Int = 18

    public init(
        alphaThreshold: Double = 0.5,
        minSpurLengthFactor: Double = 1.5,
        maxRasterSide: Int = 384,
        orientationBins: Int = 18
    ) {
        self.alphaThreshold = min(0.99, max(0.01, alphaThreshold))
        self.minSpurLengthFactor = max(0.0, minSpurLengthFactor)
        self.maxRasterSide = max(32, min(768, maxRasterSide))
        self.orientationBins = max(6, min(72, orientationBins))
    }
}

public struct FragmentStats2D: Identifiable, Codable, Sendable, Equatable {
    public let id: Int
    public let area: Double
    public let perimeter: Double
    public let equivalentDiameter: Double
    public let circularity: Double
    /// Major/minor inertia-axis aspect ratio (`>= 1`), or `.nan` if the fragment wraps continuously across a periodic torus.
    public let aspectRatio: Double
    public let centroidX: Double
    public let centroidY: Double
    public let touchesDomainBoundary: Bool
    public let elementCount: Int

    public init(
        id: Int,
        area: Double,
        perimeter: Double,
        equivalentDiameter: Double,
        circularity: Double,
        aspectRatio: Double,
        centroidX: Double,
        centroidY: Double,
        touchesDomainBoundary: Bool,
        elementCount: Int
    ) {
        self.id = id
        self.area = area
        self.perimeter = perimeter
        self.equivalentDiameter = equivalentDiameter
        self.circularity = circularity
        self.aspectRatio = aspectRatio
        self.centroidX = centroidX
        self.centroidY = centroidY
        self.touchesDomainBoundary = touchesDomainBoundary
        self.elementCount = elementCount
    }
}

public enum CrackJunctionKind: String, Codable, Sendable, CaseIterable {
    case tJunction = "T"
    case yJunction = "Y"
    case xOrHigher = "X+"
    case otherTriple = "3-way"
}

public struct CrackJunction2D: Codable, Sendable, Equatable {
    public let x: Double
    public let y: Double
    public let degree: Int
    public let kind: CrackJunctionKind
    /// Sorted consecutive inter-branch angles in degrees summing to 360°.
    public let anglesDeg: [Double]

    public init(x: Double, y: Double, degree: Int, kind: CrackJunctionKind, anglesDeg: [Double]) {
        self.x = x
        self.y = y
        self.degree = degree
        self.kind = kind
        self.anglesDeg = anglesDeg
    }
}

public struct CrackTip2D: Codable, Sendable, Equatable {
    public let x: Double
    public let y: Double
    public let touchesBoundary: Bool

    public init(x: Double, y: Double, touchesBoundary: Bool) {
        self.x = x
        self.y = y
        self.touchesBoundary = touchesBoundary
    }
}

public struct CrackBranchSegment2D: Codable, Sendable, Equatable {
    public let xs: [Double]
    public let ys: [Double]
    public let length: Double
    /// Length-weighted mean undirected angle in `[0, 180)` degrees.
    public let meanAngleDeg: Double
    public let isClosedLoop: Bool

    public init(xs: [Double], ys: [Double], length: Double, meanAngleDeg: Double, isClosedLoop: Bool = false) {
        self.xs = xs
        self.ys = ys
        self.length = length
        self.meanAngleDeg = meanAngleDeg
        self.isClosedLoop = isClosedLoop
    }
}

public struct CrackTopologySummary2D: Codable, Sendable, Equatable {
    public var fragmentCount: Int = 0
    public var interiorFragmentCount: Int = 0
    public var meanFragmentArea: Double = .nan
    public var medianFragmentArea: Double = .nan
    public var stdFragmentArea: Double = .nan
    public var largestFragmentFraction: Double = .nan
    public var intactAreaFraction: Double = .nan
    public var meanCircularity: Double = .nan

    public var skeletonLength: Double = 0.0
    public var meanCrackSpacing: Double = .nan
    public var stdCrackSpacing: Double = .nan
    public var medianCrackSpacing: Double = .nan
    public var spacingX: Double = .nan
    public var spacingY: Double = .nan

    public var freeTipCount: Int = 0
    public var boundaryTipCount: Int = 0
    public var tJunctionCount: Int = 0
    public var yJunctionCount: Int = 0
    public var xJunctionCount: Int = 0

    /// Nematic orientation order `S₂ ∈ [0, 1]` (`0` = isotropic, `1` = perfectly aligned).
    public var orientationOrderS2: Double = .nan
    /// Dominant undirected crack orientation in `[0°, 180°)`.
    public var dominantAngleDeg: Double = .nan
    /// Euler characteristic `χ = V - E` of the pruned skeleton graph.
    public var eulerCharacteristic: Int = 0
    /// Number of independent closed crack loops (Betti-1 `b₁ = E - V + C`).
    public var loopCount: Int = 0

    public init() {}
}

public struct CrackTopologyResult2D: Codable, Sendable, Equatable {
    public let summary: CrackTopologySummary2D
    public let fragments: [FragmentStats2D]
    /// Element-wise fragment ID (`-1` for cracked elements, `0..<fragments.count` sorted descending by area).
    /// Ordering matches `QuadMesh2D.elements` when called via `analyze(mesh:)` (column-major on structured meshes),
    /// and matches row-major `(ey * nx + ex)` when called via `analyze(snapshot:)` on structured snapshots.
    public let elementFragmentID: [Int32]
    public let skeletonSegments: [CrackBranchSegment2D]
    public let junctions: [CrackJunction2D]
    public let tips: [CrackTip2D]
    /// Length-weighted fraction per orientation bin over `[0°, 180°)` (sums to `1` if `skeletonLength > 0`).
    public let orientationHistogram: [Double]
    public let alphaThreshold: Double

    public init(
        summary: CrackTopologySummary2D,
        fragments: [FragmentStats2D],
        elementFragmentID: [Int32],
        skeletonSegments: [CrackBranchSegment2D],
        junctions: [CrackJunction2D],
        tips: [CrackTip2D],
        orientationHistogram: [Double],
        alphaThreshold: Double
    ) {
        self.summary = summary
        self.fragments = fragments
        self.elementFragmentID = elementFragmentID
        self.skeletonSegments = skeletonSegments
        self.junctions = junctions
        self.tips = tips
        self.orientationHistogram = orientationHistogram
        self.alphaThreshold = alphaThreshold
    }
}

public struct CrackTopologyEvolutionPoint2D: Codable, Sendable, Equatable {
    public let mu: Double
    public let summary: CrackTopologySummary2D

    public init(mu: Double, summary: CrackTopologySummary2D) {
        self.mu = mu
        self.summary = summary
    }
}

// MARK: - Analyzer

public enum CrackTopologyAnalyzer2D {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    /// Analyzes a 2D phase-field state directly on a `QuadMesh2D` (structured, periodic, jittered, or unstructured).
    public static func analyze(
        mesh: QuadMesh2D,
        alphaAtNodes: [Double],
        ell: Double,
        options: CrackTopologyOptions = .init()
    ) -> CrackTopologyResult2D {
        let nElem = mesh.elements.count
        let nNodes = mesh.nNodes
        guard nElem > 0, nNodes > 0, alphaAtNodes.count >= nNodes else {
            return emptyResult(alphaThreshold: options.alphaThreshold, bins: options.orientationBins)
        }

        if mesh.isTriangular {
            var tris: [(Int, Int, Int)] = []
            tris.reserveCapacity(nElem)
            for el in mesh.elements {
                tris.append((el.nodes.0, el.nodes.1, el.nodes.2))
            }
            let input = MeshInput(
                nodeX: mesh.nodeX,
                nodeY: mesh.nodeY,
                quads: [],
                tris: tris,
                triPhysicalCoords: mesh.elemPhysicalCoords,
                structuredCellCoords: nil,
                canonicalNodeID: { $0 },
                alpha: alphaAtNodes.prefix(nNodes).map { $0.isFinite ? $0 : 0.0 },
                xMin: mesh.xMin,
                yMin: mesh.yMin,
                lx: mesh.lx,
                ly: mesh.ly,
                periodicX: mesh.bcX == .periodic,
                periodicY: mesh.bcY == .periodic,
                isUnstructured: true,
                hasPerturbedVertices: true,
                refNx: 0,
                refNy: 0,
                ell: max(0.0, ell)
            )
            return runAnalysis(input: input, options: options)
        }

        var quads: [(Int, Int, Int, Int)] = []
        quads.reserveCapacity(nElem)
        var cellCoords: [(Int, Int)]? = mesh.isStructured ? [] : nil
        if mesh.isStructured { cellCoords?.reserveCapacity(nElem) }
        for el in mesh.elements {
            quads.append(el.nodes)
            if mesh.isStructured {
                cellCoords?.append((el.ex, el.ey))
            }
        }

        let input = MeshInput(
            nodeX: mesh.nodeX,
            nodeY: mesh.nodeY,
            quads: quads,
            structuredCellCoords: cellCoords,
            canonicalNodeID: { $0 },
            alpha: alphaAtNodes.prefix(nNodes).map { $0.isFinite ? $0 : 0.0 },
            xMin: mesh.xMin,
            yMin: mesh.yMin,
            lx: mesh.lx,
            ly: mesh.ly,
            periodicX: mesh.isStructured && mesh.bcX == .periodic,
            periodicY: mesh.isStructured && mesh.bcY == .periodic,
            isUnstructured: !mesh.isStructured,
            hasPerturbedVertices: mesh.hasPerturbedVertices,
            refNx: mesh.isStructured ? mesh.nx : 0,
            refNy: mesh.isStructured ? mesh.ny : 0,
            ell: max(0.0, ell)
        )
        return runAnalysis(input: input, options: options)
    }

    /// Analyzes a 2D phase-field `FieldSnapshot2D` (structured or unstructured). Returns `nil` for non-phase-field snapshots.
    public static func analyze(
        snapshot: FieldSnapshot2D,
        options: CrackTopologyOptions = .init()
    ) -> CrackTopologyResult2D? {
        guard snapshot.isPhaseField, let alpha = snapshot.alpha else { return nil }
        let ell = snapshot.pfEll > 0.0 ? snapshot.pfEll : (snapshot.lx / Double(max(1, snapshot.nx)) * 2.0)

        if snapshot.isUnstructured,
           let tIdx = snapshot.triIndices,
           let vx = snapshot.vertexX,
           let vy = snapshot.vertexY,
           !tIdx.isEmpty,
           vx.count == vy.count,
           alpha.count >= vx.count {
            let nElem = tIdx.count / 3
            var tris: [(Int, Int, Int)] = []
            tris.reserveCapacity(nElem)
            for e in 0..<nElem {
                let b = e * 3
                tris.append((Int(tIdx[b]), Int(tIdx[b + 1]), Int(tIdx[b + 2])))
            }
            let perX = snapshot.periodicX
            let perY = snapshot.periodicY
            let canonical: (Int) -> Int
            if perX || perY {
                let tol = max(1e-9, 1e-5 * min(snapshot.lx, snapshot.ly))
                let invTol = 1.0 / tol
                struct QKey: Hashable { let ix: Int64; let iy: Int64 }
                var buckets: [QKey: [Int]] = [:]
                buckets.reserveCapacity(vx.count)
                var wx = [Double](repeating: 0.0, count: vx.count)
                var wy = [Double](repeating: 0.0, count: vx.count)
                var canonIDs = [Int](repeating: 0, count: vx.count)
                for i in 0..<vx.count {
                    var x = vx[i]
                    var y = vy[i]
                    if perX { x = wrapCoord(x, minVal: snapshot.xMin, period: snapshot.lx) }
                    if perY { y = wrapCoord(y, minVal: snapshot.yMin, period: snapshot.ly) }
                    if perX && abs((x - snapshot.xMin) - snapshot.lx) <= tol { x = snapshot.xMin }
                    if perY && abs((y - snapshot.yMin) - snapshot.ly) <= tol { y = snapshot.yMin }
                    wx[i] = x
                    wy[i] = y
                    let ix = Int64(((x - snapshot.xMin) * invTol).rounded())
                    let iy = Int64(((y - snapshot.yMin) * invTol).rounded())
                    var matched = -1
                    outer: for dx in Int64(-1)...Int64(1) {
                        for dy in Int64(-1)...Int64(1) {
                            guard let arr = buckets[QKey(ix: ix + dx, iy: iy + dy)] else { continue }
                            for cand in arr {
                                var rx = x - wx[cand]
                                var ry = y - wy[cand]
                                if perX { rx -= snapshot.lx * (rx / snapshot.lx).rounded() }
                                if perY { ry -= snapshot.ly * (ry / snapshot.ly).rounded() }
                                if hypot(rx, ry) < tol {
                                    matched = cand
                                    break outer
                                }
                            }
                        }
                    }
                    if matched >= 0 {
                        canonIDs[i] = matched
                    } else {
                        buckets[QKey(ix: ix, iy: iy), default: []].append(i)
                        canonIDs[i] = i
                    }
                }
                canonical = { idx in (idx >= 0 && idx < canonIDs.count) ? canonIDs[idx] : idx }
            } else {
                canonical = { $0 }
            }
            let input = MeshInput(
                nodeX: vx,
                nodeY: vy,
                quads: [],
                tris: tris,
                triPhysicalCoords: nil,
                structuredCellCoords: nil,
                canonicalNodeID: canonical,
                alpha: alpha.map { $0.isFinite ? $0 : 0.0 },
                xMin: snapshot.xMin,
                yMin: snapshot.yMin,
                lx: snapshot.lx,
                ly: snapshot.ly,
                periodicX: perX,
                periodicY: perY,
                isUnstructured: true,
                hasPerturbedVertices: true,
                refNx: 0,
                refNy: 0,
                ell: ell
            )
            return runAnalysis(input: input, options: options)
        }

        if snapshot.isUnstructured,
           let qIdx = snapshot.quadIndices,
           let vx = snapshot.vertexX,
           let vy = snapshot.vertexY,
           !qIdx.isEmpty,
           vx.count == vy.count,
           alpha.count >= vx.count {
            let nElem = qIdx.count / 4
            var quads: [(Int, Int, Int, Int)] = []
            quads.reserveCapacity(nElem)
            for e in 0..<nElem {
                let b = e * 4
                quads.append((Int(qIdx[b]), Int(qIdx[b + 1]), Int(qIdx[b + 2]), Int(qIdx[b + 3])))
            }
            let input = MeshInput(
                nodeX: vx,
                nodeY: vy,
                quads: quads,
                structuredCellCoords: nil,
                canonicalNodeID: { $0 },
                alpha: alpha.map { $0.isFinite ? $0 : 0.0 },
                xMin: snapshot.xMin,
                yMin: snapshot.yMin,
                lx: snapshot.lx,
                ly: snapshot.ly,
                periodicX: false,
                periodicY: false,
                isUnstructured: true,
                hasPerturbedVertices: true,
                refNx: 0,
                refNy: 0,
                ell: ell
            )
            return runAnalysis(input: input, options: options)
        }

        // Structured display grid is row-major: idx = iy * gridNx + ix, with duplicated periodic seams.
        let nx = snapshot.nx
        let ny = snapshot.ny
        let gnx = snapshot.gridNx
        let gny = snapshot.gridNy
        guard nx > 0, ny > 0, gnx >= nx + 1, gny >= ny + 1, alpha.count >= gnx * gny else {
            return emptyResult(alphaThreshold: options.alphaThreshold, bins: options.orientationBins)
        }

        var vx: [Double]
        var vy: [Double]
        if let ex = snapshot.vertexX, let ey = snapshot.vertexY, ex.count >= gnx * gny, ey.count >= gnx * gny {
            vx = ex
            vy = ey
        } else {
            vx = [Double](repeating: 0.0, count: gnx * gny)
            vy = [Double](repeating: 0.0, count: gnx * gny)
            for iy in 0..<gny {
                let y = iy < snapshot.ys.count ? snapshot.ys[iy] : (snapshot.yMin + Double(iy) * snapshot.ly / Double(ny))
                let row = iy * gnx
                for ix in 0..<gnx {
                    let x = ix < snapshot.xs.count ? snapshot.xs[ix] : (snapshot.xMin + Double(ix) * snapshot.lx / Double(nx))
                    vx[row + ix] = x
                    vy[row + ix] = y
                }
            }
        }

        let perX = snapshot.periodicX
        let perY = snapshot.periodicY
        let nElem = nx * ny
        var quads: [(Int, Int, Int, Int)] = []
        quads.reserveCapacity(nElem)
        var cellCoords: [(Int, Int)] = []
        cellCoords.reserveCapacity(nElem)
        for ey in 0..<ny {
            for ex in 0..<nx {
                let n0 = ey * gnx + ex
                let n1 = ey * gnx + (ex + 1)
                let n2 = (ey + 1) * gnx + (ex + 1)
                let n3 = (ey + 1) * gnx + ex
                quads.append((n0, n1, n2, n3))
                cellCoords.append((ex, ey))
            }
        }

        let canonical: (Int) -> Int = { idx in
            let iy = idx / gnx
            let ix = idx % gnx
            let cx = perX ? (ix % nx) : ix
            let cy = perY ? (iy % ny) : iy
            return cy * gnx + cx
        }

        let input = MeshInput(
            nodeX: vx,
            nodeY: vy,
            quads: quads,
            structuredCellCoords: cellCoords,
            canonicalNodeID: canonical,
            alpha: alpha.map { $0.isFinite ? $0 : 0.0 },
            xMin: snapshot.xMin,
            yMin: snapshot.yMin,
            lx: snapshot.lx,
            ly: snapshot.ly,
            periodicX: perX,
            periodicY: perY,
            isUnstructured: false,
            hasPerturbedVertices: snapshot.vertexX != nil || snapshot.vertexY != nil,
            refNx: nx,
            refNy: ny,
            ell: ell
        )
        return runAnalysis(input: input, options: options)
    }

    /// Formats fragment statistics as strict POSIX CSV.
    public static func formatFragmentsCSV(_ result: CrackTopologyResult2D) -> String {
        func f(_ v: Double) -> String { v.isFinite ? String(format: "%.10g", locale: posixLocale, v) : "" }
        var lines: [String] = []
        lines.reserveCapacity(result.fragments.count + 1)
        lines.append("fragment_id,area,perimeter,equivalent_diameter,circularity,aspect_ratio,centroid_x,centroid_y,touches_boundary,element_count")
        for frag in result.fragments {
            lines.append([
                String(frag.id),
                f(frag.area),
                f(frag.perimeter),
                f(frag.equivalentDiameter),
                f(frag.circularity),
                f(frag.aspectRatio),
                f(frag.centroidX),
                f(frag.centroidY),
                frag.touchesDomainBoundary ? "true" : "false",
                String(frag.elementCount)
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Encodes a `CrackTopologyResult2D` as pretty-printed JSON with safe non-conforming float handling.
    public static func encodeJSON(_ result: CrackTopologyResult2D) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "Inf",
            negativeInfinity: "-Inf",
            nan: "NaN"
        )
        return try enc.encode(result)
    }

    // MARK: - Internal Pipeline

    private struct MeshInput {
        let nodeX: [Double]
        let nodeY: [Double]
        let quads: [(Int, Int, Int, Int)]
        var tris: [(Int, Int, Int)]? = nil
        var triPhysicalCoords: [((Double, Double), (Double, Double), (Double, Double))]? = nil
        let structuredCellCoords: [(Int, Int)]?
        let canonicalNodeID: (Int) -> Int
        let alpha: [Double]
        let xMin: Double
        let yMin: Double
        let lx: Double
        let ly: Double
        let periodicX: Bool
        let periodicY: Bool
        let isUnstructured: Bool
        let hasPerturbedVertices: Bool
        let refNx: Int
        let refNy: Int
        let ell: Double
    }

    private struct EdgeKey: Hashable {
        let a: Int
        let b: Int
        init(_ u: Int, _ v: Int) {
            if u < v { a = u; b = v } else { a = v; b = u }
        }
    }

    private struct EdgeAdj {
        let neighbor: Int
        let length: Double
        let shiftX: Double
        let shiftY: Double
    }

    private static func emptyResult(alphaThreshold: Double, bins: Int) -> CrackTopologyResult2D {
        CrackTopologyResult2D(
            summary: CrackTopologySummary2D(),
            fragments: [],
            elementFragmentID: [],
            skeletonSegments: [],
            junctions: [],
            tips: [],
            orientationHistogram: [Double](repeating: 0.0, count: max(6, bins)),
            alphaThreshold: alphaThreshold
        )
    }

    private static func runAnalysis(input: MeshInput, options rawOptions: CrackTopologyOptions) -> CrackTopologyResult2D {
        // Re-clamp mutable public option fields defensively.
        let options = CrackTopologyOptions(
            alphaThreshold: rawOptions.alphaThreshold.isFinite ? rawOptions.alphaThreshold : 0.5,
            minSpurLengthFactor: rawOptions.minSpurLengthFactor.isFinite ? rawOptions.minSpurLengthFactor : 1.5,
            maxRasterSide: rawOptions.maxRasterSide,
            orientationBins: rawOptions.orientationBins
        )
        let trisOpt = input.tris
        let nElem = trisOpt?.count ?? input.quads.count
        guard nElem > 0, input.lx > 0.0, input.ly > 0.0 else {
            return emptyResult(alphaThreshold: options.alphaThreshold, bins: options.orientationBins)
        }

        // 1. Element geometry (periodic-unwrapped coordinates) + mean alpha
        var elemArea = [Double](repeating: 0.0, count: nElem)
        var elemCX = [Double](repeating: 0.0, count: nElem)
        var elemCY = [Double](repeating: 0.0, count: nElem)
        var elemIxx = [Double](repeating: 0.0, count: nElem)
        var elemIyy = [Double](repeating: 0.0, count: nElem)
        var elemAlpha = [Double](repeating: 0.0, count: nElem)
        var elemIntact = [Bool](repeating: false, count: nElem)
        var totalArea = 0.0
        var intactArea = 0.0

        if let tris = trisOpt {
            let phys = input.triPhysicalCoords
            for e in 0..<nElem {
                let (n0, n1, n2) = tris[e]
                let x0: Double, y0: Double, x1: Double, y1: Double, x2: Double, y2: Double
                if let p = phys, e < p.count {
                    let c = p[e]
                    x0 = c.0.0; y0 = c.0.1; x1 = c.1.0; y1 = c.1.1; x2 = c.2.0; y2 = c.2.1
                } else {
                    let rx = input.nodeX[n0], ry = input.nodeY[n0]
                    x0 = rx; y0 = ry
                    x1 = input.periodicX ? unwrapPeriodic(input.nodeX[n1], ref: rx, period: input.lx) : input.nodeX[n1]
                    x2 = input.periodicX ? unwrapPeriodic(input.nodeX[n2], ref: rx, period: input.lx) : input.nodeX[n2]
                    y1 = input.periodicY ? unwrapPeriodic(input.nodeY[n1], ref: ry, period: input.ly) : input.nodeY[n1]
                    y2 = input.periodicY ? unwrapPeriodic(input.nodeY[n2], ref: ry, period: input.ly) : input.nodeY[n2]
                }
                let a = 0.5 * abs((x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0))
                let safeA = max(0.0, a.isFinite ? a : 0.0)
                elemArea[e] = safeA
                let minEX = min(x0, min(x1, x2)), maxEX = max(x0, max(x1, x2))
                let minEY = min(y0, min(y1, y2)), maxEY = max(y0, max(y1, y2))
                let exSpan = max(0.0, maxEX - minEX)
                let eySpan = max(0.0, maxEY - minEY)
                elemIxx[e] = safeA * (exSpan * exSpan / 18.0)
                elemIyy[e] = safeA * (eySpan * eySpan / 18.0)
                var cx = (x0 + x1 + x2) / 3.0
                var cy = (y0 + y1 + y2) / 3.0
                if input.periodicX { cx = wrapCoord(cx, minVal: input.xMin, period: input.lx) }
                if input.periodicY { cy = wrapCoord(cy, minVal: input.yMin, period: input.ly) }
                elemCX[e] = cx
                elemCY[e] = cy
                let am = (input.alpha[n0] + input.alpha[n1] + input.alpha[n2]) / 3.0
                elemAlpha[e] = am
                let intact = am < options.alphaThreshold
                elemIntact[e] = intact
                totalArea += safeA
                if intact { intactArea += safeA }
            }
        } else {
            for e in 0..<nElem {
                let (n0, n1, n2, n3) = input.quads[e]
                let x0 = input.nodeX[n0], y0 = input.nodeY[n0]
                var xs = (x0, input.nodeX[n1], input.nodeX[n2], input.nodeX[n3])
                var ys = (y0, input.nodeY[n1], input.nodeY[n2], input.nodeY[n3])
                if input.periodicX {
                    xs.1 = unwrapPeriodic(xs.1, ref: x0, period: input.lx)
                    xs.2 = unwrapPeriodic(xs.2, ref: x0, period: input.lx)
                    xs.3 = unwrapPeriodic(xs.3, ref: x0, period: input.lx)
                }
                if input.periodicY {
                    ys.1 = unwrapPeriodic(ys.1, ref: y0, period: input.ly)
                    ys.2 = unwrapPeriodic(ys.2, ref: y0, period: input.ly)
                    ys.3 = unwrapPeriodic(ys.3, ref: y0, period: input.ly)
                }
                let a = 0.5 * abs(
                    (xs.0 * ys.1 - xs.1 * ys.0) +
                    (xs.1 * ys.2 - xs.2 * ys.1) +
                    (xs.2 * ys.3 - xs.3 * ys.2) +
                    (xs.3 * ys.0 - xs.0 * ys.3)
                )
                let safeA = max(0.0, a.isFinite ? a : 0.0)
                elemArea[e] = safeA
                let minEX = min(min(xs.0, xs.1), min(xs.2, xs.3))
                let maxEX = max(max(xs.0, xs.1), max(xs.2, xs.3))
                let minEY = min(min(ys.0, ys.1), min(ys.2, ys.3))
                let maxEY = max(max(ys.0, ys.1), max(ys.2, ys.3))
                let exSpan = max(0.0, maxEX - minEX)
                let eySpan = max(0.0, maxEY - minEY)
                elemIxx[e] = safeA * (exSpan * exSpan / 12.0)
                elemIyy[e] = safeA * (eySpan * eySpan / 12.0)
                var cx = 0.25 * (xs.0 + xs.1 + xs.2 + xs.3)
                var cy = 0.25 * (ys.0 + ys.1 + ys.2 + ys.3)
                if input.periodicX {
                    cx = wrapCoord(cx, minVal: input.xMin, period: input.lx)
                }
                if input.periodicY {
                    cy = wrapCoord(cy, minVal: input.yMin, period: input.ly)
                }
                elemCX[e] = cx
                elemCY[e] = cy
                let am = 0.25 * (input.alpha[n0] + input.alpha[n1] + input.alpha[n2] + input.alpha[n3])
                elemAlpha[e] = am
                let intact = am < options.alphaThreshold
                elemIntact[e] = intact
                totalArea += safeA
                if intact { intactArea += safeA }
            }
        }

        // 2. Canonical edge incidence for exact fragment BFS (works on periodic & unstructured meshes)
        var edgeOwners: [EdgeKey: [Int]] = [:]
        edgeOwners.reserveCapacity(nElem * 2)
        var elemEdgeLengths: [[Double]] = Array(repeating: [0, 0, 0, 0], count: nElem)
        var elemEdgeKeys: [[EdgeKey]] = Array(repeating: [], count: nElem)

        if let tris = trisOpt {
            let phys = input.triPhysicalCoords
            for e in 0..<nElem {
                let (n0, n1, n2) = tris[e]
                let rawNodes = (n0, n1, n2)
                var keys: [EdgeKey] = []
                keys.reserveCapacity(3)
                let edges = [(rawNodes.0, rawNodes.1), (rawNodes.1, rawNodes.2), (rawNodes.2, rawNodes.0)]
                let pCoords: ((Double, Double), (Double, Double), (Double, Double))? = (phys != nil && e < phys!.count) ? phys![e] : nil
                let pxArr = pCoords.map { [$0.0, $0.1, $0.2] }
                for k in 0..<3 {
                    let (u, v) = edges[k]
                    let key = EdgeKey(input.canonicalNodeID(u), input.canonicalNodeID(v))
                    keys.append(key)
                    edgeOwners[key, default: []].append(e)
                    var dx: Double
                    var dy: Double
                    if let pc = pxArr {
                        let p0 = pc[k]
                        let p1 = pc[(k + 1) % 3]
                        dx = p1.0 - p0.0
                        dy = p1.1 - p0.1
                    } else {
                        dx = input.nodeX[v] - input.nodeX[u]
                        dy = input.nodeY[v] - input.nodeY[u]
                        if input.periodicX { dx -= (dx / input.lx).rounded() * input.lx }
                        if input.periodicY { dy -= (dy / input.ly).rounded() * input.ly }
                    }
                    elemEdgeLengths[e][k] = hypot(dx, dy)
                }
                elemEdgeKeys[e] = keys
            }
        } else {
            for e in 0..<nElem {
                let (n0, n1, n2, n3) = input.quads[e]
                let rawNodes = [n0, n1, n2, n3]
                var keys: [EdgeKey] = []
                keys.reserveCapacity(4)
                for k in 0..<4 {
                    let u = rawNodes[k]
                    let v = rawNodes[(k + 1) & 3]
                    let key = EdgeKey(input.canonicalNodeID(u), input.canonicalNodeID(v))
                    keys.append(key)
                    edgeOwners[key, default: []].append(e)
                    var dx = input.nodeX[v] - input.nodeX[u]
                    var dy = input.nodeY[v] - input.nodeY[u]
                    if input.periodicX { dx -= (dx / input.lx).rounded() * input.lx }
                    if input.periodicY { dy -= (dy / input.ly).rounded() * input.ly }
                    elemEdgeLengths[e][k] = hypot(dx, dy)
                }
                elemEdgeKeys[e] = keys
            }
        }

        // Compute connected components of intact elements
        var rawFragID = [Int](repeating: -1, count: nElem)
        var rawFragments: [(area: Double, perim: Double, cx: Double, cy: Double, aspect: Double, touchesBdy: Bool, elemCount: Int)] = []
        var queue: [Int] = []
        var relX = [Double](repeating: 0.0, count: nElem)
        var relY = [Double](repeating: 0.0, count: nElem)
        var assignedPos = [Bool](repeating: false, count: nElem)

        for start in 0..<nElem where elemIntact[start] && rawFragID[start] < 0 {
            let fid = rawFragments.count
            rawFragID[start] = fid
            queue.removeAll(keepingCapacity: true)
            queue.append(start)
            relX[start] = elemCX[start]
            relY[start] = elemCY[start]
            assignedPos[start] = true

            var head = 0
            var area = 0.0
            var perim = 0.0
            var touchesBdy = false
            var torusWrapped = false
            var sumAX = 0.0
            var sumAY = 0.0
            var elemList: [Int] = []

            while head < queue.count {
                let e = queue[head]
                head += 1
                elemList.append(e)
                let ae = elemArea[e]
                area += ae
                sumAX += ae * relX[e]
                sumAY += ae * relY[e]

                let keys = elemEdgeKeys[e]
                for k in 0..<keys.count {
                    let key = keys[k]
                    let owners = edgeOwners[key] ?? []
                    if owners.count == 1 {
                        // True free/Dirichlet outer boundary (never a periodic seam, since canonical IDs stitch seams)
                        perim += elemEdgeLengths[e][k]
                        touchesBdy = true
                    } else {
                        var hasIntactNeighbor = false
                        for nb in owners where nb != e {
                            if elemIntact[nb] {
                                hasIntactNeighbor = true
                                var dx = elemCX[nb] - elemCX[e]
                                var dy = elemCY[nb] - elemCY[e]
                                if input.periodicX { dx -= (dx / input.lx).rounded() * input.lx }
                                if input.periodicY { dy -= (dy / input.ly).rounded() * input.ly }
                                let candX = relX[e] + dx
                                let candY = relY[e] + dy
                                if rawFragID[nb] < 0 {
                                    rawFragID[nb] = fid
                                    relX[nb] = candX
                                    relY[nb] = candY
                                    assignedPos[nb] = true
                                    queue.append(nb)
                                } else if rawFragID[nb] == fid && assignedPos[nb] {
                                    if input.periodicX && abs(candX - relX[nb]) > 0.25 * input.lx {
                                        torusWrapped = true
                                    }
                                    if input.periodicY && abs(candY - relY[nb]) > 0.25 * input.ly {
                                        torusWrapped = true
                                    }
                                }
                            }
                        }
                        if !hasIntactNeighbor {
                            // Exposed crack edge
                            perim += elemEdgeLengths[e][k]
                        }
                    }
                }
            }

            let invA = area > 1e-18 ? (1.0 / area) : 0.0
            let meanX = sumAX * invA
            let meanY = sumAY * invA
            var aspect = Double.nan
            if !torusWrapped && area > 1e-18 {
                var ixx = 0.0, iyy = 0.0, ixy = 0.0
                for e in elemList {
                    let ae = elemArea[e]
                    let dx = relX[e] - meanX
                    let dy = relY[e] - meanY
                    ixx += ae * dx * dx + elemIxx[e]
                    iyy += ae * dy * dy + elemIyy[e]
                    ixy += ae * dx * dy
                }
                let tr = ixx + iyy
                let disc = sqrt(max(0.0, (ixx - iyy) * (ixx - iyy) + 4.0 * ixy * ixy))
                let lamMax = 0.5 * (tr + disc)
                let lamMin = 0.5 * (tr - disc)
                if lamMax > 1e-30 {
                    aspect = sqrt(max(1.0, lamMax / max(1e-30 * lamMax, lamMin)))
                } else {
                    aspect = 1.0
                }
            }
            let cxWrapped = input.periodicX ? wrapCoord(meanX, minVal: input.xMin, period: input.lx) : meanX
            let cyWrapped = input.periodicY ? wrapCoord(meanY, minVal: input.yMin, period: input.ly) : meanY
            rawFragments.append((area, perim, cxWrapped, cyWrapped, aspect, touchesBdy, elemList.count))
        }

        // Sort fragments descending by area and remap elementFragmentID
        let order = rawFragments.indices.sorted { rawFragments[$0].area > rawFragments[$1].area }
        var remap = [Int32](repeating: -1, count: rawFragments.count)
        var fragments: [FragmentStats2D] = []
        fragments.reserveCapacity(order.count)
        for (newID, oldID) in order.enumerated() {
            remap[oldID] = Int32(newID)
            let rf = rawFragments[oldID]
            let eqD = rf.area > 0.0 ? sqrt(4.0 * rf.area / .pi) : 0.0
            let circ = rf.perim > 1e-15 ? min(1.0, (4.0 * .pi * rf.area) / (rf.perim * rf.perim)) : 0.0
            fragments.append(FragmentStats2D(
                id: newID,
                area: rf.area,
                perimeter: rf.perim,
                equivalentDiameter: eqD,
                circularity: circ,
                aspectRatio: rf.aspect,
                centroidX: rf.cx,
                centroidY: rf.cy,
                touchesDomainBoundary: rf.touchesBdy,
                elementCount: rf.elemCount
            ))
        }
        var elemFragID = [Int32](repeating: -1, count: nElem)
        for e in 0..<nElem where rawFragID[e] >= 0 {
            elemFragID[e] = remap[rawFragID[e]]
        }

        // 3. Isotropic rasterization + Zhang–Suen skeletonization
        let raster = rasterizeCrackMask(input: input, alphaThreshold: options.alphaThreshold, maxSide: options.maxRasterSide)
        let skelResult = extractSkeletonAndGraph(
            raster: raster,
            periodicX: input.periodicX,
            periodicY: input.periodicY,
            ell: input.ell,
            options: options
        )

        // 4. Crack spacing via scanlines
        let spacing = computeCrackSpacing(
            raster: raster,
            skeleton: skelResult.skeleton,
            periodicX: input.periodicX,
            periodicY: input.periodicY,
            orientationOrderS2: skelResult.orientationOrderS2,
            dominantAngleDeg: skelResult.dominantAngleDeg
        )

        // 5. Assemble summary
        var summary = CrackTopologySummary2D()
        summary.fragmentCount = fragments.count
        summary.interiorFragmentCount = fragments.filter { !$0.touchesDomainBoundary }.count
        summary.intactAreaFraction = totalArea > 1e-18 ? (intactArea / totalArea) : .nan
        if !fragments.isEmpty {
            let areas = fragments.map(\.area)
            let meanA = areas.reduce(0.0, +) / Double(areas.count)
            summary.meanFragmentArea = meanA
            summary.medianFragmentArea = median(areas)
            if areas.count > 1 {
                let varA = areas.reduce(0.0) { $0 + ($1 - meanA) * ($1 - meanA) } / Double(areas.count)
                summary.stdFragmentArea = sqrt(varA)
            } else {
                summary.stdFragmentArea = 0.0
            }
            summary.largestFragmentFraction = totalArea > 1e-18 ? (areas[0] / totalArea) : .nan
            summary.meanCircularity = fragments.reduce(0.0) { $0 + $1.circularity } / Double(fragments.count)
        }
        summary.skeletonLength = skelResult.totalLength
        summary.meanCrackSpacing = spacing.mean
        summary.stdCrackSpacing = spacing.std
        summary.medianCrackSpacing = spacing.median
        summary.spacingX = spacing.spacingX
        summary.spacingY = spacing.spacingY
        summary.freeTipCount = skelResult.tips.filter { !$0.touchesBoundary }.count
        summary.boundaryTipCount = skelResult.tips.filter(\.touchesBoundary).count
        summary.tJunctionCount = skelResult.junctions.filter { $0.kind == .tJunction }.count
        summary.yJunctionCount = skelResult.junctions.filter { $0.kind == .yJunction }.count
        summary.xJunctionCount = skelResult.junctions.filter { $0.kind == .xOrHigher }.count
        summary.orientationOrderS2 = skelResult.orientationOrderS2
        summary.dominantAngleDeg = skelResult.dominantAngleDeg
        summary.eulerCharacteristic = skelResult.eulerCharacteristic
        summary.loopCount = skelResult.loopCount

        return CrackTopologyResult2D(
            summary: summary,
            fragments: fragments,
            elementFragmentID: elemFragID,
            skeletonSegments: skelResult.segments,
            junctions: skelResult.junctions,
            tips: skelResult.tips,
            orientationHistogram: skelResult.histogram,
            alphaThreshold: options.alphaThreshold
        )
    }

    // MARK: - Isotropic Rasterization

    private struct RasterGrid {
        let width: Int
        let height: Int
        let xMin: Double
        let yMin: Double
        let dx: Double
        let dy: Double
        let lx: Double
        let ly: Double
        let domainMask: [Bool]
        let crackMask: [Bool]
    }

    private static func rasterizeCrackMask(input: MeshInput, alphaThreshold: Double, maxSide: Int) -> RasterGrid {
        let lx = input.lx
        let ly = input.ly
        let maxDim = max(lx, ly)

        // Fast exact cell grid when structured, unperturbed, and nearly isotropic
        if !input.isUnstructured && !input.hasPerturbedVertices && input.refNx > 0 && input.refNy > 0 {
            let hx = lx / Double(input.refNx)
            let hy = ly / Double(input.refNy)
            let aspect = max(hx, hy) / max(1e-18, min(hx, hy))
            if aspect < 1.05 && max(input.refNx, input.refNy) <= maxSide,
               let coords = input.structuredCellCoords, coords.count == input.quads.count {
                let w = input.refNx
                let h = input.refNy
                let domainMask = [Bool](repeating: true, count: w * h)
                var crackMask = [Bool](repeating: false, count: w * h)
                for e in 0..<input.quads.count {
                    let (n0, n1, n2, n3) = input.quads[e]
                    let am = 0.25 * (input.alpha[n0] + input.alpha[n1] + input.alpha[n2] + input.alpha[n3])
                    if am >= alphaThreshold {
                        let (ex, ey) = coords[e]
                        crackMask[ey * w + ex] = true
                    }
                }
                return RasterGrid(
                    width: w, height: h,
                    xMin: input.xMin, yMin: input.yMin,
                    dx: hx, dy: hy, lx: lx, ly: ly,
                    domainMask: domainMask, crackMask: crackMask
                )
            }
        }

        // General isotropic grid (unstructured, carved, jittered, or non-square aspect ratio)
        let nElemRaster = input.tris?.count ?? input.quads.count
        let approxSide: Int
        if input.isUnstructured {
            approxSide = Int((sqrt(Double(max(1, nElemRaster))) * 1.4).rounded())
        } else {
            let refLong = max(input.refNx, input.refNy)
            approxSide = max(refLong, 64)
        }
        let longSide = max(64, min(maxSide, approxSide))
        let h = maxDim / Double(longSide)
        let w = max(16, Int((lx / h).rounded()))
        let ht = max(16, Int((ly / h).rounded()))
        let dx = lx / Double(w)
        let dy = ly / Double(ht)

        var domainMask = [Bool](repeating: false, count: w * ht)
        var crackMask = [Bool](repeating: false, count: w * ht)

        if let tris = input.tris {
            let phys = input.triPhysicalCoords
            for e in 0..<tris.count {
                let (n0, n1, n2) = tris[e]
                let x0: Double, y0: Double, x1: Double, y1: Double, x2: Double, y2: Double
                if let p = phys, e < p.count {
                    let c = p[e]
                    x0 = c.0.0; y0 = c.0.1; x1 = c.1.0; y1 = c.1.1; x2 = c.2.0; y2 = c.2.1
                } else {
                    let rx = input.nodeX[n0], ry = input.nodeY[n0]
                    x0 = rx; y0 = ry
                    x1 = input.periodicX ? unwrapPeriodic(input.nodeX[n1], ref: rx, period: lx) : input.nodeX[n1]
                    x2 = input.periodicX ? unwrapPeriodic(input.nodeX[n2], ref: rx, period: lx) : input.nodeX[n2]
                    y1 = input.periodicY ? unwrapPeriodic(input.nodeY[n1], ref: ry, period: ly) : input.nodeY[n1]
                    y2 = input.periodicY ? unwrapPeriodic(input.nodeY[n2], ref: ry, period: ly) : input.nodeY[n2]
                }
                let det = (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2)
                guard abs(det) > 1e-24 else { continue }
                let invDet = 1.0 / det
                let minX = min(x0, min(x1, x2)), maxX = max(x0, max(x1, x2))
                let minY = min(y0, min(y1, y2)), maxY = max(y0, max(y1, y2))
                guard minX.isFinite && maxX.isFinite && minY.isFinite && maxY.isFinite else { continue }
                var ix0 = Int(floor((minX - input.xMin) / dx))
                var ix1 = Int(ceil((maxX - input.xMin) / dx))
                var iy0 = Int(floor((minY - input.yMin) / dy))
                var iy1 = Int(ceil((maxY - input.yMin) / dy))
                if input.periodicX {
                    if ix1 - ix0 >= w { ix0 = 0; ix1 = w - 1 }
                } else {
                    ix0 = max(0, ix0); ix1 = min(w - 1, ix1)
                }
                if input.periodicY {
                    if iy1 - iy0 >= ht { iy0 = 0; iy1 = ht - 1 }
                } else {
                    iy0 = max(0, iy0); iy1 = min(ht - 1, iy1)
                }
                if ix0 > ix1 || iy0 > iy1 { continue }

                let a0 = input.alpha[n0], a1 = input.alpha[n1], a2 = input.alpha[n2]
                let isElemAllHigh = min(a0, min(a1, a2)) >= alphaThreshold
                let isElemAllLow = max(a0, max(a1, a2)) < alphaThreshold

                for iy in iy0...iy1 {
                    let py = input.yMin + (Double(iy) + 0.5) * dy
                    let wy = input.periodicY ? (((iy % ht) + ht) % ht) : iy
                    let row = wy * w
                    for ix in ix0...ix1 {
                        let px = input.xMin + (Double(ix) + 0.5) * dx
                        let wx = input.periodicX ? (((ix % w) + w) % w) : ix
                        let l0 = ((y1 - y2) * (px - x2) + (x2 - x1) * (py - y2)) * invDet
                        let l1 = ((y2 - y0) * (px - x2) + (x0 - x2) * (py - y2)) * invDet
                        let l2 = 1.0 - l0 - l1
                        if l0 >= -1e-9 && l1 >= -1e-9 && l2 >= -1e-9 {
                            domainMask[row + wx] = true
                            if isElemAllHigh {
                                crackMask[row + wx] = true
                            } else if !isElemAllLow {
                                if l0 * a0 + l1 * a1 + l2 * a2 >= alphaThreshold {
                                    crackMask[row + wx] = true
                                }
                            }
                        }
                    }
                }
            }
            return RasterGrid(
                width: w, height: ht,
                xMin: input.xMin, yMin: input.yMin,
                dx: dx, dy: dy, lx: lx, ly: ly,
                domainMask: domainMask, crackMask: crackMask
            )
        }

        for e in 0..<input.quads.count {
            let (n0, n1, n2, n3) = input.quads[e]
            let x0 = input.nodeX[n0], y0 = input.nodeY[n0]
            var xs = (x0, input.nodeX[n1], input.nodeX[n2], input.nodeX[n3])
            var ys = (y0, input.nodeY[n1], input.nodeY[n2], input.nodeY[n3])
            if input.periodicX {
                xs.1 = unwrapPeriodic(xs.1, ref: x0, period: lx)
                xs.2 = unwrapPeriodic(xs.2, ref: x0, period: lx)
                xs.3 = unwrapPeriodic(xs.3, ref: x0, period: lx)
            }
            if input.periodicY {
                ys.1 = unwrapPeriodic(ys.1, ref: y0, period: ly)
                ys.2 = unwrapPeriodic(ys.2, ref: y0, period: ly)
                ys.3 = unwrapPeriodic(ys.3, ref: y0, period: ly)
            }
            let minX = min(min(xs.0, xs.1), min(xs.2, xs.3))
            let maxX = max(max(xs.0, xs.1), max(xs.2, xs.3))
            let minY = min(min(ys.0, ys.1), min(ys.2, ys.3))
            let maxY = max(max(ys.0, ys.1), max(ys.2, ys.3))
            guard minX.isFinite && maxX.isFinite && minY.isFinite && maxY.isFinite else { continue }
            let bboxArea = max(1e-30, (maxX - minX) * (maxY - minY))
            var ix0 = Int(floor((minX - input.xMin) / dx))
            var ix1 = Int(ceil((maxX - input.xMin) / dx))
            var iy0 = Int(floor((minY - input.yMin) / dy))
            var iy1 = Int(ceil((maxY - input.yMin) / dy))
            if input.periodicX {
                if ix1 - ix0 >= w { ix0 = 0; ix1 = w - 1 }
            } else {
                ix0 = max(0, ix0); ix1 = min(w - 1, ix1)
            }
            if input.periodicY {
                if iy1 - iy0 >= ht { iy0 = 0; iy1 = ht - 1 }
            } else {
                iy0 = max(0, iy0); iy1 = min(ht - 1, iy1)
            }
            if ix0 > ix1 || iy0 > iy1 { continue }

            let am = 0.25 * (input.alpha[n0] + input.alpha[n1] + input.alpha[n2] + input.alpha[n3])
            let aVals = (input.alpha[n0], input.alpha[n1], input.alpha[n2], input.alpha[n3])
            let isElemAllHigh = min(min(aVals.0, aVals.1), min(aVals.2, aVals.3)) >= alphaThreshold
            let isElemAllLow = max(max(aVals.0, aVals.1), max(aVals.2, aVals.3)) < alphaThreshold

            for iy in iy0...iy1 {
                let py = input.yMin + (Double(iy) + 0.5) * dy
                let wy = input.periodicY ? (((iy % ht) + ht) % ht) : iy
                let row = wy * w
                for ix in ix0...ix1 {
                    let px = input.xMin + (Double(ix) + 0.5) * dx
                    let wx = input.periodicX ? (((ix % w) + w) % w) : ix
                    if pointInQuad(px: px, py: py, xs: xs, ys: ys, bboxArea: bboxArea) {
                        domainMask[row + wx] = true
                        if isElemAllHigh {
                            crackMask[row + wx] = true
                        } else if !isElemAllLow {
                            let val = approxQuadAlpha(px: px, py: py, xs: xs, ys: ys, a: aVals, fallback: am, bboxArea: bboxArea)
                            if val >= alphaThreshold {
                                crackMask[row + wx] = true
                            }
                        }
                    }
                }
            }
        }

        return RasterGrid(
            width: w, height: ht,
            xMin: input.xMin, yMin: input.yMin,
            dx: dx, dy: dy, lx: lx, ly: ly,
            domainMask: domainMask, crackMask: crackMask
        )
    }

    @inline(__always)
    private static func pointInQuad(
        px: Double, py: Double,
        xs: (Double, Double, Double, Double),
        ys: (Double, Double, Double, Double),
        bboxArea: Double
    ) -> Bool {
        let c0 = (xs.1 - xs.0) * (py - ys.0) - (ys.1 - ys.0) * (px - xs.0)
        let c1 = (xs.2 - xs.1) * (py - ys.1) - (ys.2 - ys.1) * (px - xs.1)
        let c2 = (xs.3 - xs.2) * (py - ys.2) - (ys.3 - ys.2) * (px - xs.2)
        let c3 = (xs.0 - xs.3) * (py - ys.3) - (ys.0 - ys.3) * (px - xs.3)
        let eps = -1e-12 * bboxArea
        return (c0 >= eps && c1 >= eps && c2 >= eps && c3 >= eps) ||
               (c0 <= -eps && c1 <= -eps && c2 <= -eps && c3 <= -eps)
    }

    @inline(__always)
    private static func approxQuadAlpha(
        px: Double, py: Double,
        xs: (Double, Double, Double, Double),
        ys: (Double, Double, Double, Double),
        a: (Double, Double, Double, Double),
        fallback: Double,
        bboxArea: Double
    ) -> Double {
        // Scale-relative inverse-distance weighting over the 4 quad corners.
        let floorD2 = 1e-12 * bboxArea
        let snapD2 = 1e-10 * bboxArea
        let d0 = max(floorD2, (px - xs.0) * (px - xs.0) + (py - ys.0) * (py - ys.0))
        let d1 = max(floorD2, (px - xs.1) * (px - xs.1) + (py - ys.1) * (py - ys.1))
        let d2 = max(floorD2, (px - xs.2) * (px - xs.2) + (py - ys.2) * (py - ys.2))
        let d3 = max(floorD2, (px - xs.3) * (px - xs.3) + (py - ys.3) * (py - ys.3))
        if d0 <= snapD2 { return a.0 }
        if d1 <= snapD2 { return a.1 }
        if d2 <= snapD2 { return a.2 }
        if d3 <= snapD2 { return a.3 }
        let w0 = 1.0 / d0, w1 = 1.0 / d1, w2 = 1.0 / d2, w3 = 1.0 / d3
        let ws = w0 + w1 + w2 + w3
        guard ws > 0.0 else { return fallback }
        return (w0 * a.0 + w1 * a.1 + w2 * a.2 + w3 * a.3) / ws
    }

    // MARK: - Zhang–Suen Thinning & Graph Extraction

    private struct SkeletonGraphResult {
        let skeleton: [Bool]
        let segments: [CrackBranchSegment2D]
        let junctions: [CrackJunction2D]
        let tips: [CrackTip2D]
        let histogram: [Double]
        let totalLength: Double
        let orientationOrderS2: Double
        let dominantAngleDeg: Double
        let eulerCharacteristic: Int
        let loopCount: Int
    }

    private static let nbr8: [(Int, Int)] = [
        (0, 1), (1, 1), (1, 0), (1, -1), (0, -1), (-1, -1), (-1, 0), (-1, 1)
    ]

    private static func zhangSuenThin(
        mask: [Bool],
        width w: Int,
        height h: Int,
        periodicX: Bool,
        periodicY: Bool
    ) -> [Bool] {
        var img = mask
        var toRemove: [Int] = []
        toRemove.reserveCapacity(w + h)

        @inline(__always)
        func sample(_ x: Int, _ y: Int) -> Int {
            var xx = x
            var yy = y
            if xx < 0 || xx >= w {
                if periodicX { xx = (xx % w + w) % w } else { return 0 }
            }
            if yy < 0 || yy >= h {
                if periodicY { yy = (yy % h + h) % h } else { return 0 }
            }
            return img[yy * w + xx] ? 1 : 0
        }

        let maxIters = max(32, min(256, max(w, h)))
        for _ in 0..<maxIters {
            var changed = false
            for pass in 0..<2 {
                toRemove.removeAll(keepingCapacity: true)
                for y in 0..<h {
                    let row = y * w
                    for x in 0..<w {
                        let idx = row + x
                        if !img[idx] { continue }
                        let p2 = sample(x, y + 1)
                        let p3 = sample(x + 1, y + 1)
                        let p4 = sample(x + 1, y)
                        let p5 = sample(x + 1, y - 1)
                        let p6 = sample(x, y - 1)
                        let p7 = sample(x - 1, y - 1)
                        let p8 = sample(x - 1, y)
                        let p9 = sample(x - 1, y + 1)
                        let b = p2 + p3 + p4 + p5 + p6 + p7 + p8 + p9
                        if b < 2 || b > 6 { continue }

                        let a = (p2 == 0 && p3 == 1 ? 1 : 0)
                            + (p3 == 0 && p4 == 1 ? 1 : 0)
                            + (p4 == 0 && p5 == 1 ? 1 : 0)
                            + (p5 == 0 && p6 == 1 ? 1 : 0)
                            + (p6 == 0 && p7 == 1 ? 1 : 0)
                            + (p7 == 0 && p8 == 1 ? 1 : 0)
                            + (p8 == 0 && p9 == 1 ? 1 : 0)
                            + (p9 == 0 && p2 == 1 ? 1 : 0)
                        if a != 1 { continue }

                        if pass == 0 {
                            if (p2 * p4 * p6) != 0 || (p4 * p6 * p8) != 0 { continue }
                        } else {
                            if (p2 * p4 * p8) != 0 || (p2 * p6 * p8) != 0 { continue }
                        }
                        toRemove.append(idx)
                    }
                }
                if !toRemove.isEmpty {
                    changed = true
                    for idx in toRemove { img[idx] = false }
                }
            }
            if !changed { break }
        }

        // Sequential in-place L-corner staircase cleanup (preserves 8-connectivity, tips, T/Y junctions, and loops).
        for _ in 0..<4 {
            var removed = false
            for y in 0..<h {
                let row = y * w
                for x in 0..<w {
                    let idx = row + x
                    if !img[idx] { continue }
                    let p2 = sample(x, y + 1)
                    let p3 = sample(x + 1, y + 1)
                    let p4 = sample(x + 1, y)
                    let p5 = sample(x + 1, y - 1)
                    let p6 = sample(x, y - 1)
                    let p7 = sample(x - 1, y - 1)
                    let p8 = sample(x - 1, y)
                    let p9 = sample(x - 1, y + 1)
                    let n4 = p2 + p4 + p6 + p8
                    guard n4 == 2 else { continue }
                    let adjPair = (p2 == 1 && p4 == 1) || (p4 == 1 && p6 == 1)
                        || (p6 == 1 && p8 == 1) || (p8 == 1 && p2 == 1)
                    guard adjPair else { continue }
                    let c8 = ((p2 == 0 && (p3 == 1 || p4 == 1)) ? 1 : 0)
                        + ((p4 == 0 && (p5 == 1 || p6 == 1)) ? 1 : 0)
                        + ((p6 == 0 && (p7 == 1 || p8 == 1)) ? 1 : 0)
                        + ((p8 == 0 && (p9 == 1 || p2 == 1)) ? 1 : 0)
                    if c8 == 1 {
                        img[idx] = false
                        removed = true
                    }
                }
            }
            if !removed { break }
        }
        return img
    }

    private static func extractSkeletonAndGraph(
        raster: RasterGrid,
        periodicX: Bool,
        periodicY: Bool,
        ell: Double,
        options: CrackTopologyOptions
    ) -> SkeletonGraphResult {
        let w = raster.width
        let h = raster.height
        let hPixel = 0.5 * (raster.dx + raster.dy)
        var skel = zhangSuenThin(mask: raster.crackMask, width: w, height: h, periodicX: periodicX, periodicY: periodicY)

        @inline(__always)
        func neighbors(_ idx: Int) -> [Int] {
            let x = idx % w
            let y = idx / w
            var out: [Int] = []
            out.reserveCapacity(8)
            for (ox, oy) in nbr8 {
                var nx = x + ox
                var ny = y + oy
                if nx < 0 || nx >= w {
                    if periodicX { nx = (nx % w + w) % w } else { continue }
                }
                if ny < 0 || ny >= h {
                    if periodicY { ny = (ny % h + h) % h } else { continue }
                }
                let nIdx = ny * w + nx
                if skel[nIdx] { out.append(nIdx) }
            }
            return out
        }

        @inline(__always)
        func pixelPos(_ idx: Int) -> (Double, Double) {
            let x = raster.xMin + (Double(idx % w) + 0.5) * raster.dx
            let y = raster.yMin + (Double(idx / w) + 0.5) * raster.dy
            return (x, y)
        }

        @inline(__always)
        func stepDelta(_ a: Int, _ b: Int) -> (Double, Double) {
            var dx = Double(b % w - a % w)
            var dy = Double(b / w - a / w)
            if periodicX {
                if dx > 0.5 * Double(w) { dx -= Double(w) }
                if dx < -0.5 * Double(w) { dx += Double(w) }
            }
            if periodicY {
                if dy > 0.5 * Double(h) { dy -= Double(h) }
                if dy < -0.5 * Double(h) { dy += Double(h) }
            }
            return (dx * raster.dx, dy * raster.dy)
        }

        @inline(__always)
        func touchesDomainEdge(_ idx: Int) -> Bool {
            let x = idx % w
            let y = idx / w
            if (!periodicX && (x == 0 || x == w - 1)) || (!periodicY && (y == 0 || y == h - 1)) {
                return true
            }
            for (ox, oy) in nbr8 {
                let nx = x + ox
                let ny = y + oy
                if nx >= 0 && nx < w && ny >= 0 && ny < h {
                    if !raster.domainMask[ny * w + nx] { return true }
                }
            }
            return false
        }

        // Remove tiny isolated 1-2 pixel specks
        var changed = true
        let spurLenThreshold = max(2.2 * hPixel, options.minSpurLengthFactor * max(ell, hPixel))
        while changed {
            changed = false
            var deg = [Int](repeating: 0, count: w * h)
            for idx in 0..<(w * h) where skel[idx] {
                deg[idx] = neighbors(idx).count
            }
            var toClear: [Int] = []
            for idx in 0..<(w * h) where skel[idx] && deg[idx] == 1 {
                // Trace forward from tip until hitting a junction (deg >= 3) or another tip
                var chain: [Int] = [idx]
                var prev = -1
                var cur = idx
                var len = 0.0
                var hitJunction = false
                while true {
                    let nbs = neighbors(cur).filter { $0 != prev }
                    guard let nxt = nbs.first else { break }
                    let (ddx, ddy) = stepDelta(cur, nxt)
                    len += hypot(ddx, ddy)
                    if deg[nxt] >= 3 {
                        hitJunction = true
                        break
                    }
                    chain.append(nxt)
                    prev = cur
                    cur = nxt
                    if len > spurLenThreshold * 1.5 || chain.count > 128 { break }
                    if deg[cur] == 1 { break }
                }
                if hitJunction && len < spurLenThreshold {
                    toClear.append(contentsOf: chain)
                }
            }
            if !toClear.isEmpty {
                for idx in toClear { skel[idx] = false }
                changed = true
            }
        }

        // Post-pruning redundant deg-2 shortcut cleanup (prevents phantom 2-pixel loops flanking junctions)
        for _ in 0..<4 {
            var prunedShortcut = false
            for idx in 0..<(w * h) where skel[idx] {
                let nbs = neighbors(idx)
                guard nbs.count == 2 else { continue }
                let a = nbs[0], b = nbs[1]
                var ddx = abs(a % w - b % w)
                var ddy = abs(a / w - b / w)
                if periodicX { ddx = min(ddx, w - ddx) }
                if periodicY { ddy = min(ddy, h - ddy) }
                if ddx <= 1 && ddy <= 1 {
                    skel[idx] = false
                    prunedShortcut = true
                }
            }
            if !prunedShortcut { break }
        }

        // Recompute degrees after pruning and clear orphan deg==0 specks so spacing scanlines ignore them
        var deg = [Int](repeating: 0, count: w * h)
        var activePixels: [Int] = []
        for idx in 0..<(w * h) where skel[idx] {
            let d = neighbors(idx).count
            deg[idx] = d
            if d > 0 {
                activePixels.append(idx)
            } else {
                skel[idx] = false
            }
        }

        // Cluster adjacent junction pixels (deg >= 3) into unique junction nodes
        var pixelToJunction = [Int](repeating: -1, count: w * h)
        var junctionClusters: [[Int]] = []
        for idx in activePixels where deg[idx] >= 3 && pixelToJunction[idx] < 0 {
            let jID = junctionClusters.count
            var q: [Int] = [idx]
            pixelToJunction[idx] = jID
            var head = 0
            while head < q.count {
                let c = q[head]; head += 1
                for nb in neighbors(c) where deg[nb] >= 3 && pixelToJunction[nb] < 0 {
                    pixelToJunction[nb] = jID
                    q.append(nb)
                }
            }
            junctionClusters.append(q)
        }

        // Assign tip vertices
        var pixelToTip = [Int](repeating: -1, count: w * h)
        var tipPixels: [Int] = []
        for idx in activePixels where deg[idx] == 1 {
            pixelToTip[idx] = tipPixels.count
            tipPixels.append(idx)
        }

        // Node coordinates: 0..<J are junctions, J..<(J+T) are tips
        let nJ = junctionClusters.count
        let nT = tipPixels.count
        var junctionCenters: [(Double, Double)] = []
        junctionCenters.reserveCapacity(nJ)
        for cluster in junctionClusters {
            let ref = pixelPos(cluster[0])
            var sx = 0.0, sy = 0.0
            for p in cluster {
                let pp = pixelPos(p)
                let px = periodicX ? unwrapPeriodic(pp.0, ref: ref.0, period: raster.lx) : pp.0
                let py = periodicY ? unwrapPeriodic(pp.1, ref: ref.1, period: raster.ly) : pp.1
                sx += px; sy += py
            }
            let cx = sx / Double(cluster.count)
            let cy = sy / Double(cluster.count)
            junctionCenters.append((
                periodicX ? wrapCoord(cx, minVal: raster.xMin, period: raster.lx) : cx,
                periodicY ? wrapCoord(cy, minVal: raster.yMin, period: raster.ly) : cy
            ))
        }

        var tips: [CrackTip2D] = []
        tips.reserveCapacity(nT)
        for p in tipPixels {
            let (tx, ty) = pixelPos(p)
            tips.append(CrackTip2D(x: tx, y: ty, touchesBoundary: touchesDomainEdge(p)))
        }

        // Mark skeleton edges as visited to trace every branch exactly once
        struct PixEdge: Hashable {
            let a: Int; let b: Int
            init(_ u: Int, _ v: Int) { if u < v { a = u; b = v } else { a = v; b = u } }
        }
        var visitedEdges: Set<PixEdge> = []
        var segments: [CrackBranchSegment2D] = []
        var junctionAngles: [[Double]] = Array(repeating: [], count: nJ)
        var histogram = [Double](repeating: 0.0, count: options.orientationBins)
        var totalLength = 0.0
        var sumCos2 = 0.0
        var sumSin2 = 0.0

        func accumulateOrientation(xs: [Double], ys: [Double]) -> (Double, Double) {
            guard xs.count >= 2, xs.count == ys.count else { return (0.0, 0.0) }
            // Unwrap continuously across periodic seams and simplify staircase via Ramer–Douglas–Peucker
            // so oblique cracks yield unbiased orientation histograms, S₂ ≈ 1, and accurate arc length.
            var ux = [Double](repeating: 0.0, count: xs.count)
            var uy = [Double](repeating: 0.0, count: ys.count)
            ux[0] = xs[0]; uy[0] = ys[0]
            for i in 1..<xs.count {
                var dx = xs[i] - xs[i - 1]
                var dy = ys[i] - ys[i - 1]
                if periodicX { dx -= (dx / raster.lx).rounded() * raster.lx }
                if periodicY { dy -= (dy / raster.ly).rounded() * raster.ly }
                ux[i] = ux[i - 1] + dx
                uy[i] = uy[i - 1] + dy
            }
            let simpIdx = rdpSimplifyIndices(xs: ux, ys: uy, epsilon: 0.65 * hPixel)

            var segLen = 0.0
            var lc2 = 0.0
            var ls2 = 0.0
            for k in 0..<(simpIdx.count - 1) {
                let i0 = simpIdx[k], i1 = simpIdx[k + 1]
                let dx = ux[i1] - ux[i0]
                let dy = uy[i1] - uy[i0]
                let ds = hypot(dx, dy)
                if ds <= 1e-12 { continue }
                segLen += ds
                var ang = atan2(dy, dx)
                if ang < 0.0 { ang += .pi }
                if ang >= .pi { ang -= .pi }
                let c2 = cos(2.0 * ang)
                let s2 = sin(2.0 * ang)
                lc2 += ds * c2
                ls2 += ds * s2
                sumCos2 += ds * c2
                sumSin2 += ds * s2
                let degAng = ang * 180.0 / .pi
                let bin = min(options.orientationBins - 1, max(0, Int(floor(degAng / (180.0 / Double(options.orientationBins))))))
                histogram[bin] += ds
            }
            var meanAng = 0.5 * atan2(ls2, lc2) * 180.0 / .pi
            if meanAng < 0.0 { meanAng += 180.0 }
            if meanAng >= 180.0 { meanAng -= 180.0 }
            return (segLen, meanAng)
        }

        func recordOutgoingAngle(jID: Int, fromStart: Bool, xs: [Double], ys: [Double], branchLen: Double, isSelfLoop: Bool) {
            guard xs.count >= 2 else { return }
            let fracCap = isSelfLoop ? 0.25 : 0.6
            let targetArc = min(max(1.5 * hPixel, min(branchLen * fracCap, max(3.0 * ell, 4.0 * hPixel))), max(1.5 * hPixel, branchLen * (isSelfLoop ? 0.45 : 1.0)))
            var acc = 0.0
            let originX = fromStart ? xs[0] : xs[xs.count - 1]
            let originY = fromStart ? ys[0] : ys[ys.count - 1]
            var rx = originX
            var ry = originY
            if fromStart {
                for i in 1..<xs.count {
                    var dx = xs[i] - xs[i - 1]
                    var dy = ys[i] - ys[i - 1]
                    if periodicX { dx -= (dx / raster.lx).rounded() * raster.lx }
                    if periodicY { dy -= (dy / raster.ly).rounded() * raster.ly }
                    rx += dx; ry += dy
                    acc += hypot(dx, dy)
                    if acc >= targetArc || i == xs.count - 1 { break }
                }
            } else {
                for i in stride(from: xs.count - 2, through: 0, by: -1) {
                    var dx = xs[i] - xs[i + 1]
                    var dy = ys[i] - ys[i + 1]
                    if periodicX { dx -= (dx / raster.lx).rounded() * raster.lx }
                    if periodicY { dy -= (dy / raster.ly).rounded() * raster.ly }
                    rx += dx; ry += dy
                    acc += hypot(dx, dy)
                    if acc >= targetArc || i == 0 { break }
                }
            }
            let vx = rx - originX
            let vy = ry - originY
            if hypot(vx, vy) > 1e-12 {
                var ang = atan2(vy, vx) * 180.0 / .pi
                if ang < 0.0 { ang += 360.0 }
                junctionAngles[jID].append(ang)
            }
        }

        // Helper: trace a branch starting from vertex pixel `start` across neighbor `firstStep`
        func traceFromVertex(start: Int, firstStep: Int, startJID: Int) {
            let pe = PixEdge(start, firstStep)
            if visitedEdges.contains(pe) { return }
            visitedEdges.insert(pe)

            var pxList: [Double] = []
            var pyList: [Double] = []
            let sPos = startJID >= 0 ? junctionCenters[startJID] : pixelPos(start)
            pxList.append(sPos.0); pyList.append(sPos.1)

            var prev = start
            var cur = firstStep
            var endJID = -1
            while true {
                if pixelToJunction[cur] >= 0 {
                    endJID = pixelToJunction[cur]
                    let jp = junctionCenters[endJID]
                    pxList.append(jp.0); pyList.append(jp.1)
                    break
                }
                let cp = pixelPos(cur)
                pxList.append(cp.0); pyList.append(cp.1)
                if pixelToTip[cur] >= 0 { break }

                let nexts = neighbors(cur).filter { $0 != prev }
                guard let nxt = nexts.first else { break }
                let edge = PixEdge(cur, nxt)
                if visitedEdges.contains(edge) { break }
                visitedEdges.insert(edge)
                prev = cur
                cur = nxt
            }

            // Ignore degenerate micro-self-loops flanking a clustered junction
            if startJID >= 0 && endJID == startJID && pxList.count <= 4 { return }

            let (len, meanAng) = accumulateOrientation(xs: pxList, ys: pyList)
            if len > 1e-12 {
                let isSelfLoop = (startJID >= 0 && endJID == startJID)
                totalLength += len
                segments.append(CrackBranchSegment2D(xs: pxList, ys: pyList, length: len, meanAngleDeg: meanAng, isClosedLoop: isSelfLoop))
                if startJID >= 0 {
                    recordOutgoingAngle(jID: startJID, fromStart: true, xs: pxList, ys: pyList, branchLen: len, isSelfLoop: isSelfLoop)
                }
                if endJID >= 0 {
                    recordOutgoingAngle(jID: endJID, fromStart: false, xs: pxList, ys: pyList, branchLen: len, isSelfLoop: isSelfLoop)
                }
            }
        }

        // Trace all branches starting from junctions and tips
        for (jID, cluster) in junctionClusters.enumerated() {
            for p in cluster {
                for nb in neighbors(p) where pixelToJunction[nb] != jID {
                    traceFromVertex(start: p, firstStep: nb, startJID: jID)
                }
            }
        }
        for p in tipPixels {
            for nb in neighbors(p) {
                traceFromVertex(start: p, firstStep: nb, startJID: -1)
            }
        }

        // Trace pure closed loops (no junctions, no tips)
        var pureLoopCount = 0
        for p in activePixels where deg[p] == 2 {
            let nbs = neighbors(p)
            guard let first = nbs.first else { continue }
            let startEdge = PixEdge(p, first)
            if visitedEdges.contains(startEdge) { continue }
            var pxList: [Double] = [pixelPos(p).0]
            var pyList: [Double] = [pixelPos(p).1]
            var prev = p
            var cur = first
            visitedEdges.insert(startEdge)
            var guardSteps = 0
            while cur != p && guardSteps < w * h {
                guardSteps += 1
                let cp = pixelPos(cur)
                pxList.append(cp.0); pyList.append(cp.1)
                let nexts = neighbors(cur).filter { $0 != prev }
                guard let nxt = nexts.first else { break }
                let e = PixEdge(cur, nxt)
                if visitedEdges.contains(e) { break }
                visitedEdges.insert(e)
                prev = cur
                cur = nxt
            }
            pxList.append(pixelPos(p).0); pyList.append(pixelPos(p).1)
            let (len, meanAng) = accumulateOrientation(xs: pxList, ys: pyList)
            if len > 1e-12 {
                totalLength += len
                pureLoopCount += 1
                segments.append(CrackBranchSegment2D(xs: pxList, ys: pyList, length: len, meanAngleDeg: meanAng, isClosedLoop: true))
            }
        }

        // Classify junctions using sorted inter-branch angles
        var junctions: [CrackJunction2D] = []
        junctions.reserveCapacity(nJ)
        for jID in 0..<nJ {
            let rawAngs = junctionAngles[jID].sorted()
            guard rawAngs.count >= 3 else { continue }
            var gaps: [Double] = []
            gaps.reserveCapacity(rawAngs.count)
            for i in 0..<rawAngs.count {
                let nxt = (i + 1 < rawAngs.count) ? rawAngs[i + 1] : (rawAngs[0] + 360.0)
                gaps.append(nxt - rawAngs[i])
            }
            let sortedGaps = gaps.sorted()
            let kind: CrackJunctionKind
            if rawAngs.count >= 4 {
                kind = .xOrHigher
            } else if sortedGaps[2] >= 150.0 {
                kind = .tJunction
            } else if sortedGaps[0] >= 85.0 && sortedGaps[2] < 150.0 {
                kind = .yJunction
            } else {
                kind = .otherTriple
            }
            junctions.append(CrackJunction2D(
                x: junctionCenters[jID].0,
                y: junctionCenters[jID].1,
                degree: rawAngs.count,
                kind: kind,
                anglesDeg: sortedGaps
            ))
        }

        // Normalize orientation histogram and compute nematic order S₂
        var orderS2 = Double.nan
        var dominantDeg = Double.nan
        if totalLength > 1e-12 {
            for i in 0..<histogram.count { histogram[i] /= totalLength }
            let c2 = sumCos2 / totalLength
            let s2 = sumSin2 / totalLength
            orderS2 = min(1.0, hypot(c2, s2))
            var ang = 0.5 * atan2(s2, c2) * 180.0 / .pi
            if ang < 0.0 { ang += 180.0 }
            if ang >= 180.0 { ang -= 180.0 }
            dominantDeg = ang
        }

        // Connected components of skeleton pixels for Betti-1 loop count
        var skelComp = 0
        var seenPix = [Bool](repeating: false, count: w * h)
        for p in activePixels where !seenPix[p] {
            skelComp += 1
            var q: [Int] = [p]
            seenPix[p] = true
            var hd = 0
            while hd < q.count {
                let c = q[hd]; hd += 1
                for nb in neighbors(c) where !seenPix[nb] {
                    seenPix[nb] = true
                    q.append(nb)
                }
            }
        }
        let V = nJ + nT + pureLoopCount
        let E = segments.count
        let euler = V - E
        let loopCount = max(0, E - V + skelComp)

        return SkeletonGraphResult(
            skeleton: skel,
            segments: segments,
            junctions: junctions,
            tips: tips,
            histogram: histogram,
            totalLength: totalLength,
            orientationOrderS2: orderS2,
            dominantAngleDeg: dominantDeg,
            eulerCharacteristic: euler,
            loopCount: loopCount
        )
    }

    // MARK: - Scanline Crack Spacing

    private static func computeCrackSpacing(
        raster: RasterGrid,
        skeleton: [Bool],
        periodicX: Bool,
        periodicY: Bool,
        orientationOrderS2: Double,
        dominantAngleDeg: Double
    ) -> (mean: Double, std: Double, median: Double, spacingX: Double, spacingY: Double) {
        let w = raster.width
        let h = raster.height
        let nLines = 32

        func collectScanlineGaps(
            lineLength n: Int,
            dStep: Double,
            period: Double,
            isPeriodic: Bool,
            sampleAt: (Int) -> (inDomain: Bool, isSkel: Bool)
        ) -> [Double] {
            var gaps: [Double] = []
            // Partition scanline into contiguous in-domain runs so spacing NEVER bridges across holes/voids.
            var runs: [[(start: Int, end: Int)]] = []
            var fullDomain = true
            var i = 0
            while i < n {
                if !sampleAt(i).inDomain {
                    fullDomain = false
                    i += 1
                    continue
                }
                let runStart = i
                var hits: [(start: Int, end: Int)] = []
                while i < n && sampleAt(i).inDomain {
                    if sampleAt(i).isSkel {
                        let hs = i
                        while i < n && sampleAt(i).inDomain && sampleAt(i).isSkel { i += 1 }
                        hits.append((hs, i))
                    } else {
                        i += 1
                    }
                }
                // Skip completely cracked full-length spans (e.g., α=1 everywhere on periodic mesh)
                if !(hits.count == 1 && hits[0].start == runStart && hits[0].end == i && (i - runStart) >= n) {
                    runs.append(hits)
                }
            }

            if isPeriodic && fullDomain && runs.count == 1 {
                var hits = runs[0]
                // Merge skeleton hit straddling periodic seam (ix == 0 and ix == n-1)
                if hits.count >= 2 && hits.first!.start == 0 && hits.last!.end == n {
                    let first = hits.removeFirst()
                    let last = hits.removeLast()
                    let mergedLen = (last.end - last.start) + (first.end - first.start)
                    if mergedLen < 4 && mergedLen < n {
                        let center = Double(last.start) + 0.5 * Double(mergedLen)
                        let wrappedPos = (center * dStep).truncatingRemainder(dividingBy: period)
                        hits.append((Int(wrappedPos / dStep), Int(wrappedPos / dStep) + 1))
                    }
                } else {
                    // Reject wide longitudinal runs tangent to the scanline
                    hits = hits.filter { ($0.end - $0.start) < 4 }
                }
                if hits.count >= 1 {
                    let centers = hits.map { (0.5 * Double($0.start + $0.end)) * dStep }.sorted()
                    if centers.count == 1 {
                        gaps.append(period)
                    } else {
                        for k in 0..<(centers.count - 1) {
                            gaps.append(centers[k + 1] - centers[k])
                        }
                        gaps.append((centers[0] + period) - centers[centers.count - 1])
                    }
                }
                return gaps
            }

            for rawHits in runs {
                let valid = rawHits.filter { ($0.end - $0.start) < 4 }
                if valid.count >= 2 {
                    let centers = valid.map { (0.5 * Double($0.start + $0.end)) * dStep }
                    for k in 0..<(centers.count - 1) {
                        gaps.append(centers[k + 1] - centers[k])
                    }
                }
            }
            return gaps
        }

        // Scanlines along X (measures spacing between vertical/transverse cracks)
        var gapsX: [Double] = []
        for l in 0..<nLines {
            let iy = min(h - 1, Int((Double(l) + 0.5) * Double(h) / Double(nLines)))
            let row = iy * w
            gapsX.append(contentsOf: collectScanlineGaps(lineLength: w, dStep: raster.dx, period: raster.lx, isPeriodic: periodicX) { ix in
                (raster.domainMask[row + ix], skeleton[row + ix])
            })
        }

        // Scanlines along Y (measures spacing between horizontal cracks)
        var gapsY: [Double] = []
        for l in 0..<nLines {
            let ix = min(w - 1, Int((Double(l) + 0.5) * Double(w) / Double(nLines)))
            gapsY.append(contentsOf: collectScanlineGaps(lineLength: h, dStep: raster.dy, period: raster.ly, isPeriodic: periodicY) { iy in
                (raster.domainMask[iy * w + ix], skeleton[iy * w + ix])
            })
        }

        let spX = gapsX.isEmpty ? Double.nan : (gapsX.reduce(0.0, +) / Double(gapsX.count))
        let spY = gapsY.isEmpty ? Double.nan : (gapsY.reduce(0.0, +) / Double(gapsY.count))

        // Select primary spacing family
        var primaryGaps: [Double] = []
        if orientationOrderS2.isFinite && orientationOrderS2 >= 0.25 && dominantAngleDeg.isFinite {
            // Normal to dominant crack orientation
            let normalRad = (dominantAngleDeg + 90.0) * .pi / 180.0
            let nxDir = cos(normalRad)
            let nyDir = sin(normalRad)
            if abs(nxDir) >= abs(nyDir) && !gapsX.isEmpty {
                primaryGaps = gapsX.map { $0 * max(0.35, abs(nxDir)) }
            } else if abs(nyDir) > abs(nxDir) && !gapsY.isEmpty {
                primaryGaps = gapsY.map { $0 * max(0.35, abs(nyDir)) }
            }
        }
        if primaryGaps.isEmpty {
            if gapsX.count >= gapsY.count {
                primaryGaps = orientationOrderS2.isFinite && orientationOrderS2 < 0.25 ? (gapsX + gapsY) : gapsX
            } else {
                primaryGaps = orientationOrderS2.isFinite && orientationOrderS2 < 0.25 ? (gapsX + gapsY) : gapsY
            }
        }

        guard !primaryGaps.isEmpty else {
            return (.nan, .nan, .nan, spX, spY)
        }
        let meanG = primaryGaps.reduce(0.0, +) / Double(primaryGaps.count)
        let varG = primaryGaps.count > 1
            ? primaryGaps.reduce(0.0) { $0 + ($1 - meanG) * ($1 - meanG) } / Double(primaryGaps.count)
            : 0.0
        return (meanG, sqrt(varG), median(primaryGaps), spX, spY)
    }

    // MARK: - Small Math Helpers

    /// Iterative Ramer–Douglas–Peucker polyline simplification returning kept vertex indices in ascending order.
    private static func rdpSimplifyIndices(xs: [Double], ys: [Double], epsilon: Double) -> [Int] {
        let n = xs.count
        guard n > 2, epsilon > 0.0 else { return Array(0..<n) }
        var keep = [Bool](repeating: false, count: n)
        keep[0] = true
        keep[n - 1] = true
        var stack: [(Int, Int)] = [(0, n - 1)]
        while let (lo, hi) = stack.popLast() {
            guard hi - lo > 1 else { continue }
            let x0 = xs[lo], y0 = ys[lo]
            let dx = xs[hi] - x0, dy = ys[hi] - y0
            let len = hypot(dx, dy)
            var maxDist = -1.0
            var split = lo
            for i in (lo + 1)..<hi {
                let d: Double
                if len > 1e-12 {
                    d = abs((xs[i] - x0) * dy - (ys[i] - y0) * dx) / len
                } else {
                    d = hypot(xs[i] - x0, ys[i] - y0)
                }
                if d > maxDist {
                    maxDist = d
                    split = i
                }
            }
            if maxDist > epsilon && split > lo && split < hi {
                keep[split] = true
                stack.append((lo, split))
                stack.append((split, hi))
            }
        }
        var out: [Int] = []
        for i in 0..<n where keep[i] { out.append(i) }
        return out
    }

    @inline(__always)
    private static func unwrapPeriodic(_ val: Double, ref: Double, period: Double) -> Double {
        let d = val - ref
        return val - (d / period).rounded() * period
    }

    @inline(__always)
    private static func wrapCoord(_ val: Double, minVal: Double, period: Double) -> Double {
        guard period > 0.0 else { return val }
        var r = (val - minVal).truncatingRemainder(dividingBy: period)
        if r < 0.0 { r += period }
        return minVal + r
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return .nan }
        let s = values.sorted()
        let m = s.count / 2
        if s.count % 2 == 1 { return s[m] }
        return 0.5 * (s[m - 1] + s[m])
    }
}
