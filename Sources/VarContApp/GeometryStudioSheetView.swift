import SwiftUI
import AppKit
import VarContCore

private enum GeoPOSIXFormatters {
    static let decimal: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.maximumFractionDigits = 6
        f.usesGroupingSeparator = false
        return f
    }()

    static let integer: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        f.usesGroupingSeparator = false
        return f
    }()
}

public enum GeometryStudioTab: String, CaseIterable, Identifiable {
    case shape = "Shape & Mesh"
    case cutoutsAndCracks = "Cutouts & Cracks"
    case grains = "Grains"
    case bcs = "BCs"

    public var id: String { rawValue }
}

private enum GeometryDragTarget: Equatable {
    case cutoutCenter(UUID)
    case cutoutRadius(UUID)
    case cutoutSizeX(UUID)
    case cutoutSizeY(UUID)
    case cutoutVNotchTip(UUID)
    case cutoutPolygonVertex(UUID, Int)
    case crackStart(UUID)
    case crackEnd(UUID)
    case outerPolygonVertex(Int)
    case bcBoxCenter(UUID)
    case refinementZoneCenter(UUID)
    case refinementZoneEdgeX(UUID)
    case refinementZoneEdgeY(UUID)
}

private enum StudioBCTarget: String, CaseIterable, Identifiable {
    case substrate = "Substrate"
    case film = "Film"
    var id: String { rawValue }
}

private struct BCReadinessStats {
    let fixedPinCount: Int
    let movingNodeCount: Int
    let filmFixedCount: Int
    let filmMovingCount: Int
    let countU1: Int
    let countU2: Int
    let hasLockedRigidBody: Bool
    let hasRelativeDisplacement: Bool
}

private struct GeometryStudioPreviewData {
    let previewKey: GeometryMeshPreviewCache.PreviewKey
    let buildResult: MacroscopicMeshBuildResult
    let substrateMesh: QuadMesh2D?
    let isPatternedBilayer: Bool
    let polyMicro: PolycrystalMicrostructure2D?
    let polyAssign: PolycrystalMeshAssignment?
    let gbEdgeSegments: [(Double, Double, Double, Double)]
    let grainSolidCentroids: [(grainID: Int, x: Double, y: Double)]
}

@MainActor
private final class GeometryMeshPreviewCache {
    struct PreviewKey: Equatable {
        let customEnabled: Bool
        let hasSubstrate: Bool
        let isBilayer: Bool
        let bilayerMode: BilayerGeometryMode
        let geomSig: String
        let nx: Int
        let ny: Int
        let lx: Double
        let ly: Double
        let bcX: EdgeBC2D
        let bcY: EdgeBC2D
        let jitter: Double
        let jitterSeed: UInt64
        let polyConfig: PolycrystalConfig2D
        let ell: Double
        let split: ElasticEnergySplit
        let youngE: Double
        let poissonNu: Double
        let planeKind: PlaneElasticityKind
        let cubicTextureF: Double
        let cubicAngleDeg: Double
        let cubicC11: Double
        let cubicC12: Double
        let cubicC44: Double
        let normalizeCubicByE: Bool
    }

    private struct VoronoiGridKey: Equatable {
        let previewKey: PreviewKey
        let resX: Int
        let resY: Int
        let ell: Double
        let gbRatio: Double
    }

    private struct VoronoiImageKey: Equatable {
        let gridKey: VoronoiGridKey
        let colorMode: PolycrystalPreviewColorMode
        let showBoundaries: Bool
    }

    private var lastKey: PreviewKey?
    private var cachedData: GeometryStudioPreviewData?
    private var lastVoronoiGridKey: VoronoiGridKey?
    private var cachedVoronoiGrid: PolycrystalPreviewGrid?
    private var lastVoronoiImageKey: VoronoiImageKey?
    private var cachedVoronoiImage: CGImage?

    func previewData(
        customEnabled: Bool,
        hasSubstrate: Bool,
        isBilayer: Bool,
        config: MacroscopicGeometryConfig2D,
        nx: Int,
        ny: Int,
        lx: Double,
        ly: Double,
        bcX: EdgeBC2D,
        bcY: EdgeBC2D,
        jitter: Double,
        jitterSeed: UInt64,
        polyConfig: PolycrystalConfig2D,
        baseMaterial: ElasticMaterial2D,
        ell: Double
    ) -> GeometryStudioPreviewData {
        let cleanPoly = polyConfig.sanitized()
        let key = PreviewKey(
            customEnabled: customEnabled,
            hasSubstrate: hasSubstrate,
            isBilayer: isBilayer,
            bilayerMode: config.bilayerMode,
            geomSig: customEnabled ? config.cacheSignature(nx: nx, ny: ny, lx: lx, ly: ly) : "rect_\(config.elementTopology.rawValue)_\(config.triRefinementRatio)_\(config.triGradingRate)_\(config.triSmoothPasses)_\(config.refinementZones.map { "\($0.enabled)\($0.kind.rawValue)\($0.cx)\($0.cy)\($0.width)\($0.height)\($0.radius)\($0.angleDeg)\($0.refinementRatio)" }.joined(separator: "|"))",
            nx: nx,
            ny: ny,
            lx: lx,
            ly: ly,
            bcX: customEnabled ? .natural : bcX,
            bcY: customEnabled ? .natural : bcY,
            jitter: jitter,
            jitterSeed: jitterSeed,
            polyConfig: cleanPoly,
            ell: ell,
            split: baseMaterial.split,
            youngE: baseMaterial.youngE,
            poissonNu: baseMaterial.poissonNu,
            planeKind: baseMaterial.planeKind,
            cubicTextureF: baseMaterial.cubicTextureF,
            cubicAngleDeg: baseMaterial.cubicAngleDeg,
            cubicC11: baseMaterial.singleCrystalC11,
            cubicC12: baseMaterial.singleCrystalC12,
            cubicC44: baseMaterial.singleCrystalC44,
            normalizeCubicByE: baseMaterial.normalizeCubicByYoungE
        )
        if key == lastKey, let cached = cachedData {
            return cached
        }

        let built: MacroscopicMeshBuildResult
        let substrateMesh: QuadMesh2D?
        let isPatternedBilayer: Bool
        let polyMicro: PolycrystalMicrostructure2D?
        if customEnabled && isBilayer && config.bilayerMode == .patternedFilmOnContinuousSubstrate {
            let biBuilt = MacroscopicQuadMesher2D.buildBilayer(
                config: config,
                nx: nx,
                ny: ny,
                lx: lx,
                ly: ly,
                pinRigidModesIfUnconstrained: false,
                meshJitter: jitter,
                meshJitterSeed: jitterSeed,
                polycrystalConfig: cleanPoly
            )
            built = MacroscopicMeshBuildResult(
                mesh: biBuilt.filmMesh,
                pinnedDamageNodes: biBuilt.pinnedDamageNodes,
                fixedWzNodes: biBuilt.fixedWzNodes,
                bcRuleMatchedCounts: biBuilt.bcRuleMatchedCounts,
                filmBCRuleMatchedCounts: biBuilt.filmBCRuleMatchedCounts,
                elementCount: biBuilt.filmMesh.elementCount,
                vertexCount: biBuilt.filmMesh.nNodes,
                minDetJRatio: biBuilt.minDetJRatio,
                triQuality: biBuilt.triQuality
            )
            substrateMesh = biBuilt.subMesh
            isPatternedBilayer = true
            if cleanPoly.enabled {
                let raw = PolycrystalMicrostructure2D(
                    config: cleanPoly,
                    baseMaterial: baseMaterial,
                    lx: built.mesh.lx,
                    ly: built.mesh.ly,
                    originX: built.mesh.xMin,
                    originY: built.mesh.yMin,
                    bcX: built.mesh.bcX,
                    bcY: built.mesh.bcY
                )
                polyMicro = raw.clampedToSolid(built.mesh)
            } else {
                polyMicro = nil
            }
        } else if customEnabled {
            built = MacroscopicQuadMesher2D.buildSingleLayer(
                config: config,
                nx: nx,
                ny: ny,
                lx: lx,
                ly: ly,
                pinRigidModesIfUnconstrained: false,
                hasSubstrate: hasSubstrate,
                meshJitter: jitter,
                meshJitterSeed: jitterSeed,
                polycrystalConfig: cleanPoly
            )
            substrateMesh = nil
            isPatternedBilayer = false
            if cleanPoly.enabled {
                let raw = PolycrystalMicrostructure2D(
                    config: cleanPoly,
                    baseMaterial: baseMaterial,
                    lx: built.mesh.lx,
                    ly: built.mesh.ly,
                    originX: built.mesh.xMin,
                    originY: built.mesh.yMin,
                    bcX: built.mesh.bcX,
                    bcY: built.mesh.bcY
                )
                polyMicro = raw.clampedToSolid(built.mesh)
            } else {
                polyMicro = nil
            }
        } else {
            substrateMesh = nil
            isPatternedBilayer = false
            let rawPoly: PolycrystalMicrostructure2D? = cleanPoly.enabled
                ? PolycrystalMicrostructure2D(
                    config: cleanPoly,
                    baseMaterial: baseMaterial,
                    lx: lx,
                    ly: ly,
                    bcX: bcX,
                    bcY: bcY
                )
                : nil
            let snapPoly = (cleanPoly.enabled && cleanPoly.snapMeshToGB) ? rawPoly : nil
            if config.elementTopology == .p1Tri {
                built = TriangularMesher2D.buildPlainRect(
                    nx: nx,
                    ny: ny,
                    lx: lx,
                    ly: ly,
                    bcX: bcX,
                    bcY: bcY,
                    refinementRatio: config.triRefinementRatio,
                    gradingRate: config.triGradingRate,
                    smoothPasses: config.triSmoothPasses,
                    refinementZones: config.refinementZones,
                    polycrystalConfig: cleanPoly,
                    pinRigidModes: false
                )
            } else {
                let sMesh = QuadMesh2D(
                    nx: nx,
                    ny: ny,
                    lx: lx,
                    ly: ly,
                    bcX: bcX,
                    bcY: bcY,
                    pinRigidModes: false,
                    meshJitter: jitter,
                    meshJitterSeed: jitterSeed,
                    polycrystalGBSnap: snapPoly
                )
                built = MacroscopicMeshBuildResult(
                    mesh: sMesh,
                    pinnedDamageNodes: [],
                    fixedWzNodes: [],
                    bcRuleMatchedCounts: [],
                    elementCount: sMesh.elementCount,
                    vertexCount: sMesh.nNodes,
                    minDetJRatio: sMesh.elementMinDetJRatio
                )
            }
            polyMicro = rawPoly
        }

        let polyAssign = polyMicro?.assignToMesh(built.mesh, ell: ell)
        let (gbSegs, centroids) = Self.extractGrainGeometry(
            mesh: built.mesh,
            polyMicro: polyMicro,
            polyAssign: polyAssign,
            lx: lx,
            ly: ly
        )

        let data = GeometryStudioPreviewData(
            previewKey: key,
            buildResult: built,
            substrateMesh: substrateMesh,
            isPatternedBilayer: isPatternedBilayer,
            polyMicro: polyMicro,
            polyAssign: polyAssign,
            gbEdgeSegments: gbSegs,
            grainSolidCentroids: centroids
        )
        lastKey = key
        cachedData = data
        return data
    }

    func voronoiCGImage(
        micro: PolycrystalMicrostructure2D,
        previewKey: PreviewKey,
        ell: Double,
        gbRatio: Double,
        colorMode: PolycrystalPreviewColorMode,
        showBoundaries: Bool
    ) -> CGImage? {
        let aspect = max(0.25, min(4.0, micro.lx / max(1e-9, micro.ly)))
        let resX = max(128, min(260, Int((192.0 * sqrt(aspect)).rounded())))
        let resY = max(128, min(260, Int((192.0 / sqrt(aspect)).rounded())))
        let gKey = VoronoiGridKey(previewKey: previewKey, resX: resX, resY: resY, ell: ell, gbRatio: gbRatio)
        let grid: PolycrystalPreviewGrid
        if gKey == lastVoronoiGridKey, let cached = cachedVoronoiGrid {
            grid = cached
        } else {
            let builtGrid = micro.buildPreviewGrid(resX: resX, resY: resY, ell: ell, gbToughnessRatio: gbRatio)
            lastVoronoiGridKey = gKey
            cachedVoronoiGrid = builtGrid
            lastVoronoiImageKey = nil
            cachedVoronoiImage = nil
            grid = builtGrid
        }

        let iKey = VoronoiImageKey(gridKey: gKey, colorMode: colorMode, showBoundaries: showBoundaries)
        if iKey == lastVoronoiImageKey {
            return cachedVoronoiImage
        }

        let w = grid.resX
        let h = grid.resY
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        let mLo = micro.modulusMin
        let mRawSpan = micro.modulusMax - mLo
        let relEps = 1e-6 * max(1.0, abs(mLo))
        let modulusFlat = (mRawSpan <= relEps)
        let mSpan = max(relEps, mRawSpan)
        let rho = min(1.0, max(0.10, gbRatio))
        let rhoSpan = max(1e-9, 1.0 - rho)

        for iy in 0..<h {
            let srcRow = iy * w
            let dstRow = (h - 1 - iy) * w
            for ix in 0..<w {
                let sIdx = srcRow + ix
                let dIdx = (dstRow + ix) * 4

                if showBoundaries && grid.isBoundary[sIdx] {
                    rgba[dIdx] = 28
                    rgba[dIdx + 1] = 32
                    rgba[dIdx + 2] = 40
                    rgba[dIdx + 3] = 255
                    continue
                }

                let g = micro.grains[grid.grainID[sIdx]]
                let r: Double, gr: Double, b: Double
                switch colorMode {
                case .orientation:
                    r = g.ipfR; gr = g.ipfG; b = g.ipfB
                case .modulus:
                    let t: Float = modulusFlat ? 0.5 : Float((g.biaxialModulus - mLo) / mSpan)
                    let c = MeshColormap.viridis.sample(t)
                    r = Double(c.x); gr = Double(c.y); b = Double(c.z)
                case .toughness:
                    let t = Float((grid.gbScale[sIdx] - rho) / rhoSpan)
                    let c = MeshColormap.inferno.sample(rho < 1.0 - 1e-6 ? t : 0.92)
                    r = Double(c.x); gr = Double(c.y); b = Double(c.z)
                }
                rgba[dIdx] = UInt8(min(255, max(0, r * 255.0)))
                rgba[dIdx + 1] = UInt8(min(255, max(0, gr * 255.0)))
                rgba[dIdx + 2] = UInt8(min(255, max(0, b * 255.0)))
                rgba[dIdx + 3] = 255
            }
        }

        let data = Data(rgba) as CFData
        let img: CGImage?
        if let provider = CGDataProvider(data: data) {
            img = CGImage(
                width: w,
                height: h,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            )
        } else {
            img = nil
        }
        lastVoronoiImageKey = iKey
        cachedVoronoiImage = img
        return img
    }

    private static func extractGrainGeometry(
        mesh: QuadMesh2D,
        polyMicro: PolycrystalMicrostructure2D?,
        polyAssign: PolycrystalMeshAssignment?,
        lx: Double,
        ly: Double
    ) -> (gbEdgeSegments: [(Double, Double, Double, Double)], grainSolidCentroids: [(grainID: Int, x: Double, y: Double)]) {
        guard let polyMicro, let polyAssign else { return ([], []) }
        let isTri = mesh.isTriangular
        let tIdx = mesh.triIndices
        let qIdx = mesh.quadIndices
        let vX = isTri ? (mesh.displayVertexX ?? mesh.nodeX) : mesh.nodeX
        let vY = isTri ? (mesh.displayVertexY ?? mesh.nodeY) : mesh.nodeY
        let nE = isTri ? ((tIdx?.count ?? 0) / 3) : (qIdx.count / 4)
        let perX = mesh.isStructured && mesh.bcX == .periodic
        let perY = mesh.isStructured && mesh.bcY == .periodic
        let centroidPerX = (mesh.bcX == .periodic)
        let centroidPerY = (mesh.bcY == .periodic)

        @inline(__always)
        func unwrappedCoord(_ n: Int, refX: Double, refY: Double) -> (Double, Double) {
            var x = vX[n], y = vY[n]
            if perX && (x - refX) < -0.5 * lx { x += lx }
            if perY && (y - refY) < -0.5 * ly { y += ly }
            return (x, y)
        }

        struct EdgeEntry {
            let elem: Int
            let grain: Int
            let x1: Double
            let y1: Double
            let x2: Double
            let y2: Double
        }

        var edgeMap: [UInt64: EdgeEntry] = [:]
        edgeMap.reserveCapacity(nE * 2)
        var gbSegs: [(Double, Double, Double, Double)] = []
        let nGrains = polyMicro.grains.count
        var sumX = [Double](repeating: 0.0, count: nGrains)
        var sumY = [Double](repeating: 0.0, count: nGrains)
        var cosX = [Double](repeating: 0.0, count: nGrains)
        var sinX = [Double](repeating: 0.0, count: nGrains)
        var cosY = [Double](repeating: 0.0, count: nGrains)
        var sinY = [Double](repeating: 0.0, count: nGrains)
        var gCount = [Int](repeating: 0, count: nGrains)

        let dispElemGrain = isTri ? mesh.mapElementIntToDisplay(polyAssign.elemGrain) : polyAssign.elemGrain
        for e in 0..<nE {
            let ns: [Int]
            let pts: [(Double, Double)]
            var cx: Double
            var cy: Double
            if isTri, let tris = tIdx {
                let b = 3 * e
                ns = [Int(tris[b]), Int(tris[b + 1]), Int(tris[b + 2])]
                let p0 = (vX[ns[0]], vY[ns[0]])
                let p1 = (vX[ns[1]], vY[ns[1]])
                let p2 = (vX[ns[2]], vY[ns[2]])
                pts = [p0, p1, p2]
                cx = (p0.0 + p1.0 + p2.0) / 3.0
                cy = (p0.1 + p1.1 + p2.1) / 3.0
            } else {
                let b = 4 * e
                ns = [Int(qIdx[b]), Int(qIdx[b + 1]), Int(qIdx[b + 2]), Int(qIdx[b + 3])]
                let rX = vX[ns[0]], rY = vY[ns[0]]
                let p0 = (rX, rY)
                let p1 = unwrappedCoord(ns[1], refX: rX, refY: rY)
                let p2 = unwrappedCoord(ns[2], refX: rX, refY: rY)
                let p3 = unwrappedCoord(ns[3], refX: rX, refY: rY)
                pts = [p0, p1, p2, p3]
                cx = 0.25 * (p0.0 + p1.0 + p2.0 + p3.0)
                cy = 0.25 * (p0.1 + p1.1 + p2.1 + p3.1)
            }
            let g = (e < dispElemGrain.count) ? dispElemGrain[e] : -1
            if centroidPerX && cx > lx { cx -= lx }
            if centroidPerY && cy > ly { cy -= ly }
            if g >= 0 && g < nGrains {
                if centroidPerX {
                    let ang = (2.0 * Double.pi / max(1e-12, lx)) * cx
                    cosX[g] += cos(ang); sinX[g] += sin(ang)
                } else {
                    sumX[g] += cx
                }
                if centroidPerY {
                    let ang = (2.0 * Double.pi / max(1e-12, ly)) * cy
                    cosY[g] += cos(ang); sinY[g] += sin(ang)
                } else {
                    sumY[g] += cy
                }
                gCount[g] += 1
            }

            let nSides = ns.count
            for k in 0..<nSides {
                let u = ns[k], v = ns[(k + 1) % nSides]
                let lo = min(u, v), hi = max(u, v)
                let key = (UInt64(UInt32(lo)) << 32) | UInt64(UInt32(hi))
                let pa = pts[k], pb = pts[(k + 1) % nSides]
                if let prev = edgeMap[key] {
                    if prev.grain != g {
                        gbSegs.append((prev.x1, prev.y1, prev.x2, prev.y2))
                    }
                    edgeMap.removeValue(forKey: key)
                } else {
                    edgeMap[key] = EdgeEntry(elem: e, grain: g, x1: pa.0, y1: pa.1, x2: pb.0, y2: pb.1)
                }
            }
        }

        var centroids: [(grainID: Int, x: Double, y: Double)] = []
        centroids.reserveCapacity(nGrains)
        for g in 0..<nGrains where gCount[g] > 0 {
            let inv = 1.0 / Double(gCount[g])
            let cx: Double
            if centroidPerX {
                var a = atan2(sinX[g], cosX[g])
                if a < 0.0 { a += 2.0 * Double.pi }
                cx = (a / (2.0 * Double.pi)) * lx
            } else {
                cx = sumX[g] * inv
            }
            let cy: Double
            if centroidPerY {
                var a = atan2(sinY[g], cosY[g])
                if a < 0.0 { a += 2.0 * Double.pi }
                cy = (a / (2.0 * Double.pi)) * ly
            } else {
                cy = sumY[g] * inv
            }
            centroids.append((g, cx, cy))
        }
        return (gbSegs, centroids)
    }
}

/// Unified interactive modal sheet for authoring 2D domains, cutouts, Voronoi polycrystals, random mesh jitter, cracks & BCs.
public struct GeometryStudioSheetView: View {
    @Bindable var vm: StudioViewModel
    let onDismiss: () -> Void

    @State private var activeTab: GeometryStudioTab
    @State private var showQ1Mesh: Bool = true
    @State private var showGrains: Bool = true
    @State private var showDiscreteQ1Grains: Bool = false
    @State private var grainColorMode: PolycrystalPreviewColorMode = .orientation
    @State private var showGrainBoundaries: Bool = true
    @State private var showCrystalAxes: Bool = true
    @State private var showGrainIDs: Bool = false
    @State private var showBCGlyphs: Bool = true
    @State private var activeBCTarget: StudioBCTarget = .substrate
    @State private var dragTarget: GeometryDragTarget? = nil
    @State private var previewCache = GeometryMeshPreviewCache()

    public init(
        vm: StudioViewModel,
        initialTab: GeometryStudioTab = .shape,
        onDismiss: @escaping () -> Void
    ) {
        self.vm = vm
        self._activeTab = State(initialValue: initialTab)
        self.onDismiss = onDismiss
    }

    private var safeLx: Double { max(0.05, vm.pfLx.isFinite ? vm.pfLx : 1.0) }
    private var safeLy: Double { max(0.05, vm.pfLy.isFinite ? vm.pfLy : 0.6) }
    private var safeEll: Double { max(1e-4, vm.pfEll.isFinite ? vm.pfEll : 0.08) }
    private var previewNx: Int { max(6, min(48, vm.pfNx)) }
    private var previewNy: Int { max(6, min(48, vm.pfNy)) }

    private func dismissSheet() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        onDismiss()
    }

    private func rules(for target: StudioBCTarget) -> [GeometryBCRule2D] {
        (target == .film && vm.useElasticFoundation && vm.pfGeometry.filmBCMode == .custom)
            ? vm.pfGeometry.filmBCRules
            : vm.pfGeometry.bcRules
    }

    private func setRules(_ newList: [GeometryBCRule2D], for target: StudioBCTarget) {
        if target == .film && vm.useElasticFoundation && vm.pfGeometry.filmBCMode == .custom {
            vm.pfGeometry.filmBCRules = newList
        } else {
            vm.pfGeometry.bcRules = newList
        }
    }

    private func matchedCounts(for target: StudioBCTarget, buildResult: MacroscopicMeshBuildResult) -> [Int] {
        (target == .film && vm.useElasticFoundation && vm.pfGeometry.filmBCMode == .custom)
            ? buildResult.filmBCRuleMatchedCounts
            : buildResult.bcRuleMatchedCounts
    }

    private func bcRuleBinding<T>(
        target: StudioBCTarget,
        id: UUID,
        _ keyPath: WritableKeyPath<GeometryBCRule2D, T>,
        fallback: T
    ) -> Binding<T> {
        Binding(
            get: {
                rules(for: target).first(where: { $0.id == id })?[keyPath: keyPath] ?? fallback
            },
            set: { newValue in
                var list = rules(for: target)
                guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
                list[idx][keyPath: keyPath] = newValue
                setRules(list, for: target)
            }
        )
    }

    private func substrateBCData(for previewData: GeometryStudioPreviewData) -> (
        nNodes: Int, nodeX: [Double], nodeY: [Double],
        fixU1: [Bool], fixU2: [Bool], u0_1: [Double]?, u0_2: [Double]?
    ) {
        if previewData.isPatternedBilayer, let sMesh = previewData.substrateMesh {
            return (sMesh.nNodes, sMesh.nodeX, sMesh.nodeY, sMesh.fixedU1Nodes, sMesh.fixedU2Nodes, sMesh.u0_1, sMesh.u0_2)
        }
        let m = previewData.buildResult.mesh
        let hasSepSub = vm.useElasticFoundation && previewData.buildResult.subFixedU1Nodes.count == m.nNodes
        if hasSepSub {
            return (
                m.nNodes, m.nodeX, m.nodeY,
                previewData.buildResult.subFixedU1Nodes,
                previewData.buildResult.subFixedU2Nodes,
                previewData.buildResult.subU0_1,
                previewData.buildResult.subU0_2
            )
        }
        return (m.nNodes, m.nodeX, m.nodeY, m.fixedU1Nodes, m.fixedU2Nodes, m.u0_1, m.u0_2)
    }

    private func filmBCData(for previewData: GeometryStudioPreviewData) -> (
        nNodes: Int, nodeX: [Double], nodeY: [Double],
        fixU1: [Bool], fixU2: [Bool], u0_1: [Double]?, u0_2: [Double]?
    ) {
        let m = previewData.buildResult.mesh
        return (m.nNodes, m.nodeX, m.nodeY, m.fixedU1Nodes, m.fixedU2Nodes, m.u0_1, m.u0_2)
    }

    private func bcReadinessStats(previewData: GeometryStudioPreviewData) -> BCReadinessStats {
        let bcData = substrateBCData(for: previewData)
        let u0_1 = bcData.u0_1
        let u0_2 = bcData.u0_2
        var fixedPinCount = 0
        var movingNodeCount = 0
        var countU1 = 0
        var countU2 = 0
        var minG1 = Double.infinity, maxG1 = -Double.infinity
        var minG2 = Double.infinity, maxG2 = -Double.infinity
        for nd in 0..<bcData.nNodes {
            let fx = bcData.fixU1[nd], fy = bcData.fixU2[nd]
            if fx {
                countU1 += 1
                let g1 = (u0_1 != nil) ? u0_1![nd] : 0.0
                if g1 < minG1 { minG1 = g1 }
                if g1 > maxG1 { maxG1 = g1 }
            }
            if fy {
                countU2 += 1
                let g2 = (u0_2 != nil) ? u0_2![nd] : 0.0
                if g2 < minG2 { minG2 = g2 }
                if g2 > maxG2 { maxG2 = g2 }
            }
            guard fx || fy else { continue }
            let g1 = (u0_1 != nil && fx) ? u0_1![nd] : 0.0
            let g2 = (u0_2 != nil && fy) ? u0_2![nd] : 0.0
            if hypot(g1, g2) <= 1e-6 {
                fixedPinCount += 1
            } else {
                movingNodeCount += 1
            }
        }
        var filmFixedCount = 0
        var filmMovingCount = 0
        let isWinkler = vm.useElasticFoundation && !vm.pfUseBilayerSubstrate
        if isWinkler {
            // Anchored Winkler bed fixes u^s = 0 along any component unconstrained by Substrate rules.
            if countU1 == 0 {
                minG1 = min(minG1, 0.0); maxG1 = max(maxG1, 0.0)
            }
            if countU2 == 0 {
                minG2 = min(minG2, 0.0); maxG2 = max(maxG2, 0.0)
            }
        }
        if vm.useElasticFoundation && vm.pfGeometry.filmBCMode == .custom {
            let fBC = filmBCData(for: previewData)
            for nd in 0..<fBC.nNodes {
                let fx = fBC.fixU1[nd], fy = fBC.fixU2[nd]
                if fx {
                    if vm.pfUseBilayerSubstrate { countU1 += 1 }
                    let g1 = (fBC.u0_1 != nil) ? fBC.u0_1![nd] : 0.0
                    if g1 < minG1 { minG1 = g1 }
                    if g1 > maxG1 { maxG1 = g1 }
                }
                if fy {
                    if vm.pfUseBilayerSubstrate { countU2 += 1 }
                    let g2 = (fBC.u0_2 != nil) ? fBC.u0_2![nd] : 0.0
                    if g2 < minG2 { minG2 = g2 }
                    if g2 > maxG2 { maxG2 = g2 }
                }
                guard fx || fy else { continue }
                let g1 = (fBC.u0_1 != nil && fx) ? fBC.u0_1![nd] : 0.0
                let g2 = (fBC.u0_2 != nil && fy) ? fBC.u0_2![nd] : 0.0
                if hypot(g1, g2) <= 1e-6 {
                    filmFixedCount += 1
                } else {
                    filmMovingCount += 1
                }
            }
        }
        let hasRelativeDisplacement =
            (minG1.isFinite && maxG1 - minG1 > 1e-6) ||
            (minG2.isFinite && maxG2 - minG2 > 1e-6)
        let hasLockedRigidBody = isWinkler || (countU1 >= 1 && countU2 >= 1 && countU1 + countU2 >= 3)
        return BCReadinessStats(
            fixedPinCount: fixedPinCount,
            movingNodeCount: movingNodeCount,
            filmFixedCount: filmFixedCount,
            filmMovingCount: filmMovingCount,
            countU1: countU1,
            countU2: countU2,
            hasLockedRigidBody: hasLockedRigidBody,
            hasRelativeDisplacement: hasRelativeDisplacement
        )
    }

    private func readinessWarningMessage(stats: BCReadinessStats, zeroRules: [String]) -> String? {
        guard vm.pfGeometry.enabled else { return nil }
        let isCustomFilm = vm.useElasticFoundation && vm.pfGeometry.filmBCMode == .custom
        let subConstrained = stats.fixedPinCount + stats.movingNodeCount
        let totalConstrained = subConstrained + (isCustomFilm ? (stats.filmFixedCount + stats.filmMovingCount) : 0)
        if totalConstrained == 0 {
            return vm.useElasticFoundation
                ? "No boundary nodes constrained — enable a Substrate BC (or Custom Film BC) to apply loading."
                : "No boundary nodes constrained — enable a rule or adjust its zone to overlap the shape."
        }
        if !stats.hasLockedRigidBody {
            return "Rigid-body mode unlocked (u₁ pins: \(stats.countU1), u₂ pins: \(stats.countU2)) — constrain ≥1 u₁ and ≥1 u₂ DOF across ≥3 scalar components (e.g. a Fixed pin + roller/pull)."
        }
        let totalMoving = stats.movingNodeCount + (isCustomFilm ? stats.filmMovingCount : 0)
        if totalMoving == 0 {
            return "All constrained nodes have u₀ = (0, 0) — increasing μ will apply zero load. Set u_x, u_y, or u_r ≠ 0 on a loaded boundary."
        }
        if !stats.hasRelativeDisplacement {
            return "All constrained nodes share the same uniform u₀ — the shape will translate rigidly with zero strain. Add a Fixed support or switch to Radial (u_r, u_θ)."
        }
        if !zeroRules.isEmpty {
            return "Rule '\(zeroRules[0])' matched 0 nodes — widen its selector tolerance or box."
        }
        return nil
    }

    private func zeroMatchedBCRuleLabels(buildResult: MacroscopicMeshBuildResult) -> [String] {
        guard vm.pfGeometry.enabled else { return [] }
        var labels: [String] = []
        for (idx, rule) in vm.pfGeometry.bcRules.enumerated() where rule.enabled && rule.kind != .free {
            let matched = (idx < buildResult.bcRuleMatchedCounts.count) ? buildResult.bcRuleMatchedCounts[idx] : 0
            if matched == 0 {
                let prefix = vm.useElasticFoundation ? "Substrate: " : ""
                labels.append(prefix + (rule.label.isEmpty ? "Rule \(idx + 1)" : rule.label))
            }
        }
        if vm.useElasticFoundation && vm.pfGeometry.filmBCMode == .custom {
            for (idx, rule) in vm.pfGeometry.filmBCRules.enumerated() where rule.enabled && rule.kind != .free {
                let matched = (idx < buildResult.filmBCRuleMatchedCounts.count) ? buildResult.filmBCRuleMatchedCounts[idx] : 0
                if matched == 0 {
                    labels.append("Film: " + (rule.label.isEmpty ? "Rule \(idx + 1)" : rule.label))
                }
            }
        }
        return labels
    }

    private func cutoutCenterWorld(_ cut: GeometryCutout2D) -> (x: Double, y: Double) {
        if cut.kind == .vNotch {
            switch cut.edge.lowercased() {
            case "right": return (safeLx, cut.cy * safeLy)
            case "bottom": return (cut.cx * safeLx, 0.0)
            case "top": return (cut.cx * safeLx, safeLy)
            default: return (0.0, cut.cy * safeLy)
            }
        }
        return (cut.cx * safeLx, cut.cy * safeLy)
    }

    private func cutoutHandlePointsWorld(_ cut: GeometryCutout2D) -> (primary: (x: Double, y: Double)?, secondary: (x: Double, y: Double)?) {
        let minL = min(safeLx, safeLy)
        let cxW = cut.cx * safeLx
        let cyW = cut.cy * safeLy
        switch cut.kind {
        case .circle:
            return ((cxW + cut.rx * minL, cyW), nil)
        case .ellipse:
            return ((cxW + cut.rx * minL, cyW), (cxW, cyW + cut.ry * minL))
        case .roundedBox:
            return ((cxW + cut.rx * safeLx, cyW), (cxW, cyW + cut.ry * safeLy))
        case .vNotch:
            let depth = cut.rx * minL
            let tip: (Double, Double) = switch cut.edge.lowercased() {
            case "right": (safeLx - depth, cyW)
            case "bottom": (cxW, depth)
            case "top": (cxW, safeLy - depth)
            default: (depth, cyW)
            }
            return (tip, nil)
        case .polygon:
            return (nil, nil)
        }
    }

    private func cutoutBinding<T>(
        id: UUID,
        _ keyPath: WritableKeyPath<GeometryCutout2D, T>,
        fallback: T
    ) -> Binding<T> {
        Binding(
            get: {
                vm.pfGeometry.cutouts.first(where: { $0.id == id })?[keyPath: keyPath] ?? fallback
            },
            set: { newValue in
                var list = vm.pfGeometry.cutouts
                guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
                list[idx][keyPath: keyPath] = newValue
                vm.pfGeometry.cutouts = list
            }
        )
    }

    private func preCrackBinding<T>(
        id: UUID,
        _ keyPath: WritableKeyPath<GeometryPreCrack2D, T>,
        fallback: T
    ) -> Binding<T> {
        Binding(
            get: {
                vm.pfGeometry.preCracks.first(where: { $0.id == id })?[keyPath: keyPath] ?? fallback
            },
            set: { newValue in
                var list = vm.pfGeometry.preCracks
                guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
                list[idx][keyPath: keyPath] = newValue
                vm.pfGeometry.preCracks = list
            }
        )
    }

    private func polygonVertexBinding(
        index: Int,
        _ keyPath: WritableKeyPath<Point2D, Double>
    ) -> Binding<Double> {
        Binding(
            get: {
                let verts = vm.pfGeometry.polygonVertices
                guard index >= 0 && index < verts.count else { return 0.5 }
                return verts[index][keyPath: keyPath]
            },
            set: { newValue in
                var verts = vm.pfGeometry.polygonVertices
                guard index >= 0 && index < verts.count else { return }
                verts[index][keyPath: keyPath] = newValue
                vm.pfGeometry.polygonVertices = verts
            }
        )
    }

    private var effectiveTopology: ElementTopology2D {
        if vm.pfUseOutOfPlane { return .q1Quad }
        return vm.pfGeometry.enabled ? vm.pfGeometry.elementTopology : vm.pfElementTopology
    }

    private func refinementZoneBinding<T>(id: UUID, _ keyPath: WritableKeyPath<RefinementZone2D, T>, fallback: T) -> Binding<T> {
        Binding(
            get: {
                guard let z = vm.pfGeometry.refinementZones.first(where: { $0.id == id }) else { return fallback }
                return z[keyPath: keyPath]
            },
            set: { newValue in
                guard let idx = vm.pfGeometry.refinementZones.firstIndex(where: { $0.id == id }) else { return }
                var list = vm.pfGeometry.refinementZones
                list[idx][keyPath: keyPath] = newValue
                vm.pfGeometry.refinementZones = list
            }
        )
    }

    public var body: some View {
        let jitterAmp = vm.pfUseMeshJitter ? max(0.05, min(0.25, vm.pfMeshJitter)) : 0.0
        let jitterSeed = UInt64(bitPattern: Int64(vm.pfMeshJitterSeed))
        let isBilayer = vm.useElasticFoundation && vm.pfUseBilayerSubstrate
        let previewKeyConfig: MacroscopicGeometryConfig2D = {
            var c = vm.pfGeometry
            if !vm.pfGeometry.enabled {
                c.elementTopology = vm.pfUseOutOfPlane ? .q1Quad : vm.pfElementTopology
                c.triRefinementRatio = vm.pfTriRefinementRatio
            } else if vm.pfUseOutOfPlane {
                c.elementTopology = .q1Quad
            }
            return c
        }()
        let previewData = previewCache.previewData(
            customEnabled: vm.pfGeometry.enabled,
            hasSubstrate: vm.useElasticFoundation,
            isBilayer: isBilayer,
            config: previewKeyConfig,
            nx: previewNx,
            ny: previewNy,
            lx: safeLx,
            ly: safeLy,
            bcX: vm.pfBCX,
            bcY: vm.pfBCY,
            jitter: jitterAmp,
            jitterSeed: jitterSeed,
            polyConfig: vm.currentPolycrystalConfig,
            baseMaterial: vm.resolvedCurrentCubicMaterial,
            ell: safeEll
        )

        VStack(spacing: 0) {
            headerBar
            Divider()
            presetStrip
            Divider()

            HStack(spacing: 0) {
                previewPane(previewData: previewData)
                    .frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor))

                Divider()

                controlsPane(previewData: previewData)
                    .frame(width: 370)
                    .frame(maxHeight: .infinity)
                    .background(.quaternary.opacity(0.18))
            }

            Divider()
            footerBar(previewData: previewData)
        }
        .frame(minWidth: 920, idealWidth: 1020, minHeight: 600, idealHeight: 680)
        .onChange(of: vm.pfGeometry) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfGeometry.filmBCMode) { _, mode in
            if mode != .custom { activeBCTarget = .substrate }
        }
        .onChange(of: vm.pfUsePolycrystal) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfPolycrystalMode) { _, mode in
            if mode == .fiber2D && vm.pfPolycrystalMinMisorientationDeg > 35.0 {
                vm.pfPolycrystalMinMisorientationDeg = 35.0
            }
            vm.noteUserConfigEdit()
        }
        .onChange(of: vm.pfPolycrystalGrainCount) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfPolycrystalMinMisorientationDeg) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfPolycrystalGBRatio) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfPolycrystalSeed) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfPolycrystalSnapMeshToGB) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfUseMeshJitter) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfMeshJitter) { _, _ in vm.noteUserConfigEdit() }
        .onChange(of: vm.pfMeshJitterSeed) { _, _ in vm.noteUserConfigEdit() }
    }

    // MARK: - Header & Preset Strip

    private var headerBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.on.circle")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("2D Geometry & Microstructure Studio")
                    .font(.headline)
                Text("Carved Q1 domains · Voronoi polycrystals · Random jittered mesh · Pre-cracks & BCs")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 14) {
                Toggle("Custom Geometry", isOn: $vm.pfGeometry.enabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.callout.weight(.medium))
                Toggle("Polycrystal", isOn: $vm.pfUsePolycrystal)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.callout.weight(.medium))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var presetStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("Presets:")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 2)
                ForEach(MacroscopicGeometryPreset.allCases) { preset in
                    let isSelected = (vm.pfGeometry.preset == preset && vm.pfGeometry.enabled)
                    if isSelected {
                        Button {
                            NSApp.keyWindow?.makeFirstResponder(nil)
                            let prevTopo = effectiveTopology
                            let prevRatio = vm.pfGeometry.enabled ? vm.pfGeometry.triRefinementRatio : vm.pfTriRefinementRatio
                            var next = MacroscopicGeometryConfig2D.preset(preset, lx: safeLx, ly: safeLy, enabled: true)
                            next.elementTopology = prevTopo
                            next.triRefinementRatio = prevRatio
                            vm.pfGeometry = next
                            vm.pfElementTopology = prevTopo
                            vm.pfTriRefinementRatio = prevRatio
                        } label: {
                            Text(preset.rawValue)
                                .font(.caption)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else {
                        Button {
                            NSApp.keyWindow?.makeFirstResponder(nil)
                            let prevTopo = effectiveTopology
                            let prevRatio = vm.pfGeometry.enabled ? vm.pfGeometry.triRefinementRatio : vm.pfTriRefinementRatio
                            var next = MacroscopicGeometryConfig2D.preset(preset, lx: safeLx, ly: safeLy, enabled: true)
                            next.elementTopology = prevTopo
                            next.triRefinementRatio = prevRatio
                            vm.pfGeometry = next
                            vm.pfElementTopology = prevTopo
                            vm.pfTriRefinementRatio = prevRatio
                        } label: {
                            Text(preset.rawValue)
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .tint(.secondary)
                        .controlSize(.small)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(.quaternary.opacity(0.12))
    }

    // MARK: - Left Interactive Canvas

    private struct CanvasTransform {
        let scale: CGFloat
        let originX: CGFloat
        let originY: CGFloat
        let lx: Double
        let ly: Double

        func toScreen(_ wx: Double, _ wy: Double) -> CGPoint {
            CGPoint(
                x: originX + CGFloat(wx) * scale,
                y: originY + CGFloat(ly - wy) * scale
            )
        }

        func toNorm(_ pt: CGPoint) -> (x: Double, y: Double) {
            let wx = Double((pt.x - originX) / max(1e-6, scale))
            let wy = ly - Double((pt.y - originY) / max(1e-6, scale))
            return (min(1.0, max(0.0, wx / lx)), min(1.0, max(0.0, wy / ly)))
        }
    }

    private func drawGeometryPreview(
        ctx: inout GraphicsContext,
        size: CGSize,
        previewData: GeometryStudioPreviewData,
        xf: CanvasTransform
    ) {
        let buildResult = previewData.buildResult
        let bboxRect = CGRect(
            x: xf.originX, y: xf.originY,
            width: CGFloat(safeLx) * xf.scale, height: CGFloat(safeLy) * xf.scale
        )
        ctx.stroke(Path(bboxRect), with: .color(.secondary.opacity(0.28)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        ctx.draw(
            Text("(0, 0)").font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.secondary),
            at: CGPoint(x: bboxRect.minX, y: bboxRect.maxY + 4),
            anchor: .topLeading
        )
        ctx.draw(
            Text(String(format: "Lx=%.2g", safeLx)).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.secondary),
            at: CGPoint(x: bboxRect.maxX, y: bboxRect.maxY + 4),
            anchor: .topTrailing
        )
        ctx.draw(
            Text(String(format: "Ly=%.2g", safeLy)).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.secondary),
            at: CGPoint(x: bboxRect.minX, y: bboxRect.minY - 4),
            anchor: .bottomLeading
        )

        let qMesh = buildResult.mesh
        if previewData.isPatternedBilayer, let sMesh = previewData.substrateMesh {
            let sIsTri = sMesh.isTriangular
            let svX = sIsTri ? (sMesh.displayVertexX ?? sMesh.nodeX) : sMesh.nodeX
            let svY = sIsTri ? (sMesh.displayVertexY ?? sMesh.nodeY) : sMesh.nodeY
            var subFill = Path()
            var subEdges = Path()
            if sIsTri, let stIdx = sMesh.triIndices {
                let snE = stIdx.count / 3
                for e in 0..<snE {
                    let b = 3 * e
                    let p0 = xf.toScreen(svX[Int(stIdx[b])], svY[Int(stIdx[b])])
                    let p1 = xf.toScreen(svX[Int(stIdx[b + 1])], svY[Int(stIdx[b + 1])])
                    let p2 = xf.toScreen(svX[Int(stIdx[b + 2])], svY[Int(stIdx[b + 2])])
                    subFill.move(to: p0); subFill.addLine(to: p1); subFill.addLine(to: p2); subFill.closeSubpath()
                    if showQ1Mesh {
                        subEdges.move(to: p0); subEdges.addLine(to: p1)
                        subEdges.move(to: p1); subEdges.addLine(to: p2)
                        subEdges.move(to: p2); subEdges.addLine(to: p0)
                    }
                }
            } else {
                let sqIdx = sMesh.quadIndices
                let snE = sqIdx.count / 4
                for e in 0..<snE {
                    let b = 4 * e
                    let p0 = xf.toScreen(svX[Int(sqIdx[b])], svY[Int(sqIdx[b])])
                    let p1 = xf.toScreen(svX[Int(sqIdx[b + 1])], svY[Int(sqIdx[b + 1])])
                    let p2 = xf.toScreen(svX[Int(sqIdx[b + 2])], svY[Int(sqIdx[b + 2])])
                    let p3 = xf.toScreen(svX[Int(sqIdx[b + 3])], svY[Int(sqIdx[b + 3])])
                    subFill.move(to: p0); subFill.addLine(to: p1); subFill.addLine(to: p2); subFill.addLine(to: p3); subFill.closeSubpath()
                    if showQ1Mesh {
                        subEdges.move(to: p0); subEdges.addLine(to: p1)
                        subEdges.move(to: p1); subEdges.addLine(to: p2)
                        subEdges.move(to: p2); subEdges.addLine(to: p3)
                        subEdges.move(to: p3); subEdges.addLine(to: p0)
                    }
                }
            }
            ctx.fill(subFill, with: .color(Color.teal.opacity(0.08)))
            if showQ1Mesh {
                ctx.stroke(subEdges, with: .color(Color.teal.opacity(0.24)), lineWidth: 0.6)
            }
            var sbPath = Path()
            let sbEdges = sMesh.boundaryEdges
            var si = 0
            while si + 1 < sbEdges.count {
                let a = Int(sbEdges[si]), b = Int(sbEdges[si + 1])
                sbPath.move(to: xf.toScreen(svX[a], svY[a]))
                sbPath.addLine(to: xf.toScreen(svX[b], svY[b]))
                si += 2
            }
            ctx.stroke(sbPath, with: .color(Color.teal.opacity(0.75)), style: StrokeStyle(lineWidth: 1.4, dash: [5, 3]))
        }
        let isTri = qMesh.isTriangular
        let tIdxOpt = qMesh.triIndices
        let qIdx = qMesh.quadIndices
        let vX = isTri ? (qMesh.displayVertexX ?? qMesh.nodeX) : qMesh.nodeX
        let vY = isTri ? (qMesh.displayVertexY ?? qMesh.nodeY) : qMesh.nodeY
        let nE = isTri ? ((tIdxOpt?.count ?? 0) / 3) : (qIdx.count / 4)
        let perX = qMesh.isStructured && qMesh.bcX == .periodic
        let perY = qMesh.isStructured && qMesh.bcY == .periodic
        @inline(__always)
        func unwrapped(_ n: Int, refX: Double, refY: Double) -> CGPoint {
            var x = vX[n], y = vY[n]
            if perX && (x - refX) < -0.5 * safeLx { x += safeLx }
            if perY && (y - refY) < -0.5 * safeLy { y += safeLy }
            return xf.toScreen(x, y)
        }

        let drawPolycrystal = vm.pfUsePolycrystal && showGrains && previewData.polyMicro != nil && previewData.polyAssign != nil
        let useSmoothVoronoi = drawPolycrystal && !showDiscreteQ1Grains
        var fillPath = Path()
        var edgePath = Path()

        let polyMicro = previewData.polyMicro
        let polyAssign = previewData.polyAssign
        let dispElemGrain = (isTri && polyAssign != nil) ? qMesh.mapElementIntToDisplay(polyAssign!.elemGrain) : (polyAssign?.elemGrain ?? [])
        let dispElemGB = (isTri && polyAssign != nil) ? qMesh.mapElementToDisplay(polyAssign!.elemGBScale) : (polyAssign?.elemGBScale ?? [])
        let mLo = polyMicro?.modulusMin ?? 1.0
        let mRawSpan = (polyMicro?.modulusMax ?? 1.0) - mLo
        let relEps = 1e-6 * max(1.0, abs(mLo))
        let modulusFlat = (mRawSpan <= relEps)
        let mSpan = max(relEps, mRawSpan)
        let rho = min(1.0, max(0.10, vm.pfPolycrystalGBRatio))
        let rhoSpan = max(1e-9, 1.0 - rho)

        for e in 0..<nE {
            if isTri, let tIdx = tIdxOpt {
                let b = 3 * e
                let i0 = Int(tIdx[b]), i1 = Int(tIdx[b + 1]), i2 = Int(tIdx[b + 2])
                let p0 = xf.toScreen(vX[i0], vY[i0])
                let p1 = xf.toScreen(vX[i1], vY[i1])
                let p2 = xf.toScreen(vX[i2], vY[i2])
                if !useSmoothVoronoi, drawPolycrystal, let pm = polyMicro, e < dispElemGrain.count {
                    var tPath = Path()
                    tPath.move(to: p0); tPath.addLine(to: p1); tPath.addLine(to: p2); tPath.closeSubpath()
                    let g = pm.grains[max(0, min(pm.grains.count - 1, dispElemGrain[e]))]
                    let rgb: (Double, Double, Double)
                    switch grainColorMode {
                    case .orientation:
                        rgb = (g.ipfR, g.ipfG, g.ipfB)
                    case .modulus:
                        let t: Float = modulusFlat ? 0.5 : Float((g.biaxialModulus - mLo) / mSpan)
                        let c = MeshColormap.viridis.sample(t)
                        rgb = (Double(c.x), Double(c.y), Double(c.z))
                    case .toughness:
                        let gbVal = e < dispElemGB.count ? dispElemGB[e] : 1.0
                        let t = Float((gbVal - rho) / rhoSpan)
                        let c = MeshColormap.inferno.sample(rho < 1.0 - 1e-6 ? t : 0.92)
                        rgb = (Double(c.x), Double(c.y), Double(c.z))
                    }
                    ctx.fill(tPath, with: .color(Color(red: rgb.0, green: rgb.1, blue: rgb.2).opacity(0.88)))
                } else {
                    fillPath.move(to: p0); fillPath.addLine(to: p1); fillPath.addLine(to: p2); fillPath.closeSubpath()
                }
                if showQ1Mesh {
                    edgePath.move(to: p0); edgePath.addLine(to: p1)
                    edgePath.move(to: p1); edgePath.addLine(to: p2)
                    edgePath.move(to: p2); edgePath.addLine(to: p0)
                }
                continue
            }
            let b = 4 * e
            let i0 = Int(qIdx[b]), i1 = Int(qIdx[b + 1]), i2 = Int(qIdx[b + 2]), i3 = Int(qIdx[b + 3])
            let rX = vX[i0], rY = vY[i0]
            let p0 = xf.toScreen(rX, rY)
            let p1 = unwrapped(i1, refX: rX, refY: rY)
            let p2 = unwrapped(i2, refX: rX, refY: rY)
            let p3 = unwrapped(i3, refX: rX, refY: rY)

            if !useSmoothVoronoi, drawPolycrystal, let pm = polyMicro, let pa = polyAssign {
                var qPath = Path()
                qPath.move(to: p0)
                qPath.addLine(to: p1)
                qPath.addLine(to: p2)
                qPath.addLine(to: p3)
                qPath.closeSubpath()

                let g = pm.grains[pa.elemGrain[e]]
                let rgb: (Double, Double, Double)
                switch grainColorMode {
                case .orientation:
                    rgb = (g.ipfR, g.ipfG, g.ipfB)
                case .modulus:
                    let t: Float = modulusFlat ? 0.5 : Float((g.biaxialModulus - mLo) / mSpan)
                    let c = MeshColormap.viridis.sample(t)
                    rgb = (Double(c.x), Double(c.y), Double(c.z))
                case .toughness:
                    let t = Float((pa.elemGBScale[e] - rho) / rhoSpan)
                    let c = MeshColormap.inferno.sample(rho < 1.0 - 1e-6 ? t : 0.92)
                    rgb = (Double(c.x), Double(c.y), Double(c.z))
                }
                ctx.fill(qPath, with: .color(Color(red: rgb.0, green: rgb.1, blue: rgb.2).opacity(0.88)))
            } else {
                fillPath.move(to: p0)
                fillPath.addLine(to: p1)
                fillPath.addLine(to: p2)
                fillPath.addLine(to: p3)
                fillPath.closeSubpath()
            }

            if showQ1Mesh {
                edgePath.move(to: p0); edgePath.addLine(to: p1)
                edgePath.move(to: p1); edgePath.addLine(to: p2)
                edgePath.move(to: p2); edgePath.addLine(to: p3)
                edgePath.move(to: p3); edgePath.addLine(to: p0)
            }
        }
        if useSmoothVoronoi, let pm = polyMicro,
           let cgImg = previewCache.voronoiCGImage(
               micro: pm,
               previewKey: previewData.previewKey,
               ell: safeEll,
               gbRatio: rho,
               colorMode: grainColorMode,
               showBoundaries: showGrainBoundaries
           ) {
            let nsImg = NSImage(cgImage: cgImg, size: NSSize(width: cgImg.width, height: cgImg.height))
            let resolvedImg = ctx.resolve(Image(nsImage: nsImg))
            let tl = xf.toScreen(pm.originX, pm.originY + pm.ly)
            let br = xf.toScreen(pm.originX + pm.lx, pm.originY)
            let imgRect = CGRect(x: tl.x, y: tl.y, width: max(1, br.x - tl.x), height: max(1, br.y - tl.y))
            ctx.drawLayer { layerCtx in
                layerCtx.clip(to: fillPath)
                layerCtx.draw(resolvedImg, in: imgRect)
            }
        } else if !drawPolycrystal {
            ctx.fill(fillPath, with: .color(Color.accentColor.opacity(0.22)))
        }
        if showQ1Mesh {
            ctx.stroke(
                edgePath,
                with: .color(drawPolycrystal ? .black.opacity(useSmoothVoronoi ? 0.16 : 0.24) : .primary.opacity(0.18)),
                lineWidth: 0.7
            )
        }

        if drawPolycrystal && showDiscreteQ1Grains && showGrainBoundaries && !previewData.gbEdgeSegments.isEmpty {
            var gbPath = Path()
            for seg in previewData.gbEdgeSegments {
                gbPath.move(to: xf.toScreen(seg.0, seg.1))
                gbPath.addLine(to: xf.toScreen(seg.2, seg.3))
            }
            ctx.stroke(gbPath, with: .color(.black.opacity(0.75)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            ctx.stroke(gbPath, with: .color(.white.opacity(0.92)), style: StrokeStyle(lineWidth: 1.0, lineCap: .round))
        }

        if drawPolycrystal, let pm = polyMicro, (showCrystalAxes || showGrainIDs) {
            let domW = CGFloat(safeLx) * xf.scale
            let domH = CGFloat(safeLy) * xf.scale
            let armLen = Double(max(6.0, min(domW, domH) * 0.042 / max(0.35, sqrt(Double(pm.grains.count) / 16.0))))
            let is3D = (pm.config.orientationMode == .random3D)
            for c in previewData.grainSolidCentroids {
                guard c.grainID >= 0 && c.grainID < pm.grains.count else { continue }
                let g = pm.grains[c.grainID]
                let pt = xf.toScreen(c.x, c.y)
                if showCrystalAxes {
                    var cross = Path()
                    if is3D {
                        let ax = g.axesLab
                        let arms: [(Double, Double)] = [
                            (armLen * ax.a0x, -armLen * ax.a0y),
                            (armLen * ax.a1x, -armLen * ax.a1y),
                            (armLen * ax.a2x, -armLen * ax.a2y)
                        ]
                        for (dx, dy) in arms {
                            cross.move(to: CGPoint(x: pt.x - CGFloat(dx), y: pt.y - CGFloat(dy)))
                            cross.addLine(to: CGPoint(x: pt.x + CGFloat(dx), y: pt.y + CGFloat(dy)))
                        }
                    } else {
                        let rad = g.inPlaneAzimuthDeg * Double.pi / 180.0
                        let dx1 = armLen * cos(rad), dy1 = -armLen * sin(rad)
                        let dx2 = -armLen * sin(rad), dy2 = -armLen * cos(rad)
                        cross.move(to: CGPoint(x: pt.x - CGFloat(dx1), y: pt.y - CGFloat(dy1)))
                        cross.addLine(to: CGPoint(x: pt.x + CGFloat(dx1), y: pt.y + CGFloat(dy1)))
                        cross.move(to: CGPoint(x: pt.x - CGFloat(dx2), y: pt.y - CGFloat(dy2)))
                        cross.addLine(to: CGPoint(x: pt.x + CGFloat(dx2), y: pt.y + CGFloat(dy2)))
                    }
                    ctx.stroke(cross, with: .color(.black.opacity(0.6)), lineWidth: 2.2)
                    ctx.stroke(cross, with: .color(.white.opacity(0.95)), lineWidth: 1.1)
                }
                if showGrainIDs {
                    let labelY = pt.y - CGFloat(showCrystalAxes ? armLen + 7.0 : 0.0)
                    let shadowTxt = Text("\(g.id + 1)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.black.opacity(0.85))
                    for (ox, oy) in [(-0.8, 0.0), (0.8, 0.0), (0.0, -0.8), (0.0, 0.8)] {
                        ctx.draw(shadowTxt, at: CGPoint(x: pt.x + ox, y: labelY + oy))
                    }
                    let txt = Text("\(g.id + 1)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                    ctx.draw(txt, at: CGPoint(x: pt.x, y: labelY))
                }
            }
        }

        let bEdges = qMesh.boundaryEdges
        var bPath = Path()
        var ei = 0
        while ei + 1 < bEdges.count {
            let a = Int(bEdges[ei]), b = Int(bEdges[ei + 1])
            var ax = vX[a], ay = vY[a]
            var bx = vX[b], by = vY[b]
            if perX {
                if bx - ax < -0.5 * safeLx { bx += safeLx }
                else if bx - ax > 0.5 * safeLx { ax += safeLx }
            }
            if perY {
                if by - ay < -0.5 * safeLy { by += safeLy }
                else if by - ay > 0.5 * safeLy { ay += safeLy }
            }
            bPath.move(to: xf.toScreen(ax, ay))
            bPath.addLine(to: xf.toScreen(bx, by))
            ei += 2
        }
        ctx.stroke(bPath, with: .color(Color.accentColor.opacity(0.95)), lineWidth: 2.0)

        if vm.pfGeometry.enabled {
            for cut in vm.pfGeometry.cutouts where cut.enabled {
                if cut.kind != .polygon {
                    let cWorld = cutoutCenterWorld(cut)
                    let cPt = xf.toScreen(cWorld.x, cWorld.y)
                    ctx.fill(Path(ellipseIn: CGRect(x: cPt.x - 5, y: cPt.y - 5, width: 10, height: 10)), with: .color(.blue))
                    ctx.stroke(Path(ellipseIn: CGRect(x: cPt.x - 5, y: cPt.y - 5, width: 10, height: 10)), with: .color(.white), lineWidth: 1.2)
                }
                let handles = cutoutHandlePointsWorld(cut)
                if let p = handles.primary {
                    let rPt = xf.toScreen(p.x, p.y)
                    let hPath = Path(CGRect(x: rPt.x - 4, y: rPt.y - 4, width: 8, height: 8))
                    ctx.fill(hPath, with: .color(.orange))
                    ctx.stroke(hPath, with: .color(.white), lineWidth: 1.0)
                }
                if let s = handles.secondary {
                    let sPt = xf.toScreen(s.x, s.y)
                    let hPath = Path(CGRect(x: sPt.x - 4, y: sPt.y - 4, width: 8, height: 8))
                    ctx.fill(hPath, with: .color(.purple))
                    ctx.stroke(hPath, with: .color(.white), lineWidth: 1.0)
                }
                if cut.kind == .polygon {
                    for v in cut.vertices {
                        let vPt = xf.toScreen(v.x * safeLx, v.y * safeLy)
                        let r = CGRect(x: vPt.x - 4.5, y: vPt.y - 4.5, width: 9, height: 9)
                        ctx.fill(Path(r), with: .color(.blue))
                        ctx.stroke(Path(r), with: .color(.white), lineWidth: 1.0)
                    }
                }
            }

            if vm.pfGeometry.shape == .polygon {
                for v in vm.pfGeometry.polygonVertices {
                    let pt = xf.toScreen(v.x * safeLx, v.y * safeLy)
                    let r = CGRect(x: pt.x - 5, y: pt.y - 5, width: 10, height: 10)
                    ctx.fill(Path(r), with: .color(.cyan))
                    ctx.stroke(Path(r), with: .color(.white), lineWidth: 1.2)
                }
            }

            for crack in vm.pfGeometry.preCracks where crack.enabled {
                let p1 = xf.toScreen(crack.x1 * safeLx, crack.y1 * safeLy)
                let p2 = xf.toScreen(crack.x2 * safeLx, crack.y2 * safeLy)
                var cPath = Path()
                cPath.move(to: p1); cPath.addLine(to: p2)
                let dashStyle = (crack.mode == .nodeSplit)
                    ? StrokeStyle(lineWidth: 2.5, lineCap: .round)
                    : StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [5, 4])
                ctx.stroke(cPath, with: .color(.red), style: dashStyle)
                ctx.fill(Path(ellipseIn: CGRect(x: p1.x - 5, y: p1.y - 5, width: 10, height: 10)), with: .color(.red))
                ctx.fill(Path(ellipseIn: CGRect(x: p2.x - 5, y: p2.y - 5, width: 10, height: 10)), with: .color(.yellow))
            }

            for nd in buildResult.pinnedDamageNodes where nd < vX.count {
                let pt = xf.toScreen(vX[nd], vY[nd])
                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 2.5, y: pt.y - 2.5, width: 5, height: 5)), with: .color(.red.opacity(0.85)))
            }
        }

        if showBCGlyphs {
            func drawBCRuleZones(
                _ ruleList: [GeometryBCRule2D],
                matchedCounts: [Int],
                pinColor: Color,
                arrowColor: Color
            ) {
                for (rIdx, rule) in ruleList.enumerated() where rule.enabled && rule.kind != .free {
                    let matched = (rIdx < matchedCounts.count) ? matchedCounts[rIdx] : 0
                    let isNonZeroDisp: Bool = switch rule.kind {
                    case .fixed, .free: false
                    case .rollerX: abs(rule.u2Value) > 1e-6
                    case .rollerY: abs(rule.u1Value) > 1e-6
                    case .prescribedDisp, .prescribedRadial: hypot(rule.u1Value, rule.u2Value) > 1e-6
                    }
                    let zoneColor: Color = (matched == 0) ? .red : (isNonZeroDisp ? arrowColor : pinColor)

                    if rule.selector == .box {
                        let bx0 = min(rule.boxXMin, rule.boxXMax) * safeLx
                        let bx1 = max(rule.boxXMin, rule.boxXMax) * safeLx
                        let by0 = min(rule.boxYMin, rule.boxYMax) * safeLy
                        let by1 = max(rule.boxYMin, rule.boxYMax) * safeLy
                        let pBL = xf.toScreen(bx0, by0)
                        let pTR = xf.toScreen(bx1, by1)
                        let rect = CGRect(
                            x: min(pBL.x, pTR.x),
                            y: min(pBL.y, pTR.y),
                            width: max(4, abs(pTR.x - pBL.x)),
                            height: max(4, abs(pTR.y - pBL.y))
                        )
                        let rPath = Path(rect)
                        ctx.fill(rPath, with: .color(zoneColor.opacity(0.14)))
                        ctx.stroke(rPath, with: .color(zoneColor.opacity(0.85)), style: StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
                        let cPt = CGPoint(x: rect.midX, y: rect.midY)
                        ctx.fill(Path(CGRect(x: cPt.x - 3, y: cPt.y - 3, width: 6, height: 6)), with: .color(zoneColor))
                        ctx.stroke(Path(CGRect(x: cPt.x - 3, y: cPt.y - 3, width: 6, height: 6)), with: .color(.white.opacity(0.85)), lineWidth: 0.9)
                    } else if rule.selector == .circleBoundary {
                        let minL = min(safeLx, safeLy)
                        let cPt = xf.toScreen(rule.circleCx * safeLx, rule.circleCy * safeLy)
                        let rPx = CGFloat(max(0.01, rule.circleR) * minL) * xf.scale
                        let cPath = Path(ellipseIn: CGRect(x: cPt.x - rPx, y: cPt.y - rPx, width: 2 * rPx, height: 2 * rPx))
                        ctx.stroke(cPath, with: .color(zoneColor.opacity(0.85)), style: StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
                    }
                }
            }

            func drawBCNodes(
                nNodes: Int,
                vX: [Double],
                vY: [Double],
                fixU1: [Bool],
                fixU2: [Bool],
                u0_1: [Double]?,
                u0_2: [Double]?,
                pinColor: Color,
                arrowColor: Color,
                arrowLen: CGFloat,
                pinRadius: CGFloat
            ) {
                var pinPath = Path()
                var arrowPath = Path()
                for nd in 0..<nNodes {
                    let fx = fixU1[nd], fy = fixU2[nd]
                    guard fx || fy else { continue }
                    let pt = xf.toScreen(vX[nd], vY[nd])
                    let g1 = (u0_1 != nil && fx) ? u0_1![nd] : 0.0
                    let g2 = (u0_2 != nil && fy) ? u0_2![nd] : 0.0
                    let mag = hypot(g1, g2)
                    if mag > 1e-6 {
                        let dx = CGFloat(g1 / mag)
                        let dy = -CGFloat(g2 / mag)
                        let tip = CGPoint(x: pt.x + dx * arrowLen, y: pt.y + dy * arrowLen)
                        arrowPath.move(to: pt)
                        arrowPath.addLine(to: tip)
                        let barb: CGFloat = 4.5
                        let px = -dy, py = dx
                        arrowPath.move(to: CGPoint(x: tip.x - dx * barb + px * 0.55 * barb, y: tip.y - dy * barb + py * 0.55 * barb))
                        arrowPath.addLine(to: tip)
                        arrowPath.addLine(to: CGPoint(x: tip.x - dx * barb - px * 0.55 * barb, y: tip.y - dy * barb - py * 0.55 * barb))
                    } else {
                        pinPath.addEllipse(in: CGRect(x: pt.x - pinRadius, y: pt.y - pinRadius, width: 2 * pinRadius, height: 2 * pinRadius))
                    }
                }
                ctx.fill(pinPath, with: .color(pinColor.opacity(0.92)))
                ctx.stroke(arrowPath, with: .color(arrowColor), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }

            if vm.pfGeometry.enabled {
                drawBCRuleZones(vm.pfGeometry.bcRules, matchedCounts: buildResult.bcRuleMatchedCounts, pinColor: .green, arrowColor: .orange)
            }
            let subBC = substrateBCData(for: previewData)
            drawBCNodes(
                nNodes: subBC.nNodes, vX: subBC.nodeX, vY: subBC.nodeY,
                fixU1: subBC.fixU1, fixU2: subBC.fixU2, u0_1: subBC.u0_1, u0_2: subBC.u0_2,
                pinColor: .green, arrowColor: .orange, arrowLen: 15.0, pinRadius: 3.5
            )
            if vm.pfGeometry.enabled && vm.useElasticFoundation && vm.pfGeometry.filmBCMode == .custom {
                drawBCRuleZones(vm.pfGeometry.filmBCRules, matchedCounts: buildResult.filmBCRuleMatchedCounts, pinColor: .purple, arrowColor: .cyan)
                let fBC = filmBCData(for: previewData)
                drawBCNodes(
                    nNodes: fBC.nNodes, vX: fBC.nodeX, vY: fBC.nodeY,
                    fixU1: fBC.fixU1, fixU2: fBC.fixU2, u0_1: fBC.u0_1, u0_2: fBC.u0_2,
                    pinColor: .purple, arrowColor: .cyan, arrowLen: 12.0, pinRadius: 2.8
                )
            }
        }
        if effectiveTopology == .p1Tri {
            let minL = min(safeLx, safeLy)
            for zone in vm.pfGeometry.refinementZones where zone.enabled {
                let cxW = zone.cx * safeLx
                let cyW = zone.cy * safeLy
                let cPt = xf.toScreen(cxW, cyW)
                var zPath = Path()
                let hX: CGPoint
                let hY: CGPoint?
                switch zone.kind {
                case .box:
                    let hw = 0.5 * zone.width
                    let hh = 0.5 * zone.height
                    let p0 = xf.toScreen((zone.cx - hw) * safeLx, (zone.cy - hh) * safeLy)
                    let p1 = xf.toScreen((zone.cx + hw) * safeLx, (zone.cy + hh) * safeLy)
                    let rect = CGRect(x: min(p0.x, p1.x), y: min(p0.y, p1.y), width: max(4, abs(p1.x - p0.x)), height: max(4, abs(p1.y - p0.y)))
                    zPath.addRect(rect)
                    hX = xf.toScreen((zone.cx + hw) * safeLx, cyW)
                    hY = xf.toScreen(cxW, (zone.cy + hh) * safeLy)
                case .circle:
                    let rW = max(0.02, zone.radius) * minL
                    let rPx = CGFloat(rW) * xf.scale
                    zPath.addEllipse(in: CGRect(x: cPt.x - rPx, y: cPt.y - rPx, width: 2 * rPx, height: 2 * rPx))
                    hX = xf.toScreen(cxW + rW, cyW)
                    hY = nil
                }
                ctx.fill(zPath, with: .color(Color.cyan.opacity(0.08)))
                ctx.stroke(zPath, with: .color(Color.cyan.opacity(0.88)), style: StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
                ctx.fill(Path(ellipseIn: CGRect(x: cPt.x - 4, y: cPt.y - 4, width: 8, height: 8)), with: .color(.cyan))
                ctx.fill(Path(ellipseIn: CGRect(x: hX.x - 3.5, y: hX.y - 3.5, width: 7, height: 7)), with: .color(.orange))
                if let hY {
                    ctx.fill(Path(ellipseIn: CGRect(x: hY.x - 3.5, y: hY.y - 3.5, width: 7, height: 7)), with: .color(.orange))
                }
                ctx.draw(
                    Text(String(format: "%.1f×", locale: Locale(identifier: "en_US_POSIX"), zone.refinementRatio))
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.cyan),
                    at: CGPoint(x: cPt.x, y: cPt.y - 8),
                    anchor: .bottom
                )
            }
        }
    }

    private func handleCanvasDrag(_ value: DragGesture.Value, xf: CanvasTransform) {
        let hitRadius: CGFloat = 14.0
        if dragTarget == nil && effectiveTopology == .p1Tri {
            let minL = min(safeLx, safeLy)
            for zone in vm.pfGeometry.refinementZones where zone.enabled {
                let cxW = zone.cx * safeLx
                let cyW = zone.cy * safeLy
                let hX = zone.kind == .circle
                    ? xf.toScreen(cxW + max(0.02, zone.radius) * minL, cyW)
                    : xf.toScreen((zone.cx + 0.5 * zone.width) * safeLx, cyW)
                if hypot(hX.x - value.startLocation.x, hX.y - value.startLocation.y) <= hitRadius {
                    dragTarget = .refinementZoneEdgeX(zone.id); break
                }
                if zone.kind == .box {
                    let hY = xf.toScreen(cxW, (zone.cy + 0.5 * zone.height) * safeLy)
                    if hypot(hY.x - value.startLocation.x, hY.y - value.startLocation.y) <= hitRadius {
                        dragTarget = .refinementZoneEdgeY(zone.id); break
                    }
                }
                let cPt = xf.toScreen(cxW, cyW)
                if hypot(cPt.x - value.startLocation.x, cPt.y - value.startLocation.y) <= hitRadius {
                    dragTarget = .refinementZoneCenter(zone.id); break
                }
            }
        }
        guard vm.pfGeometry.enabled || dragTarget != nil else { return }
        if dragTarget == nil {
            if vm.pfGeometry.shape == .polygon {
                for (idx, v) in vm.pfGeometry.polygonVertices.enumerated() {
                    let sp = xf.toScreen(v.x * safeLx, v.y * safeLy)
                    if hypot(sp.x - value.startLocation.x, sp.y - value.startLocation.y) <= hitRadius {
                        dragTarget = .outerPolygonVertex(idx)
                        break
                    }
                }
            }
            if dragTarget == nil {
                for crack in vm.pfGeometry.preCracks where crack.enabled {
                    let sp1 = xf.toScreen(crack.x1 * safeLx, crack.y1 * safeLy)
                    if hypot(sp1.x - value.startLocation.x, sp1.y - value.startLocation.y) <= hitRadius {
                        dragTarget = .crackStart(crack.id); break
                    }
                    let sp2 = xf.toScreen(crack.x2 * safeLx, crack.y2 * safeLy)
                    if hypot(sp2.x - value.startLocation.x, sp2.y - value.startLocation.y) <= hitRadius {
                        dragTarget = .crackEnd(crack.id); break
                    }
                }
            }
            if dragTarget == nil {
                for cut in vm.pfGeometry.cutouts where cut.enabled {
                    let handles = cutoutHandlePointsWorld(cut)
                    if let s = handles.secondary {
                        let spS = xf.toScreen(s.x, s.y)
                        if hypot(spS.x - value.startLocation.x, spS.y - value.startLocation.y) <= hitRadius {
                            dragTarget = .cutoutSizeY(cut.id); break
                        }
                    }
                    if let p = handles.primary {
                        let spP = xf.toScreen(p.x, p.y)
                        if hypot(spP.x - value.startLocation.x, spP.y - value.startLocation.y) <= hitRadius {
                            switch cut.kind {
                            case .circle, .ellipse: dragTarget = .cutoutRadius(cut.id)
                            case .roundedBox: dragTarget = .cutoutSizeX(cut.id)
                            case .vNotch: dragTarget = .cutoutVNotchTip(cut.id)
                            case .polygon: break
                            }
                            break
                        }
                    }
                    if cut.kind == .polygon {
                        var hitPoly = false
                        for (vIdx, v) in cut.vertices.enumerated() {
                            let spV = xf.toScreen(v.x * safeLx, v.y * safeLy)
                            if hypot(spV.x - value.startLocation.x, spV.y - value.startLocation.y) <= hitRadius {
                                dragTarget = .cutoutPolygonVertex(cut.id, vIdx)
                                hitPoly = true
                                break
                            }
                        }
                        if hitPoly { break }
                    } else {
                        let cW = cutoutCenterWorld(cut)
                        let spC = xf.toScreen(cW.x, cW.y)
                        if hypot(spC.x - value.startLocation.x, spC.y - value.startLocation.y) <= hitRadius {
                            dragTarget = .cutoutCenter(cut.id); break
                        }
                    }
                }
            }
            if dragTarget == nil && showBCGlyphs {
                let candidateTargets: [StudioBCTarget] = (vm.useElasticFoundation && vm.pfGeometry.filmBCMode == .custom)
                    ? [activeBCTarget, (activeBCTarget == .film ? .substrate : .film)]
                    : [.substrate]
                for target in candidateTargets where dragTarget == nil {
                    for rule in rules(for: target) where rule.enabled && rule.kind != .free && rule.selector == .box {
                        let bx0 = min(rule.boxXMin, rule.boxXMax) * safeLx
                        let bx1 = max(rule.boxXMin, rule.boxXMax) * safeLx
                        let by0 = min(rule.boxYMin, rule.boxYMax) * safeLy
                        let by1 = max(rule.boxYMin, rule.boxYMax) * safeLy
                        let pBL = xf.toScreen(bx0, by0)
                        let pTR = xf.toScreen(bx1, by1)
                        let rect = CGRect(
                            x: min(pBL.x, pTR.x),
                            y: min(pBL.y, pTR.y),
                            width: max(4, abs(pTR.x - pBL.x)),
                            height: max(4, abs(pTR.y - pBL.y))
                        ).insetBy(dx: -8, dy: -8)
                        if rect.contains(value.startLocation) {
                            dragTarget = .bcBoxCenter(rule.id)
                            break
                        }
                    }
                }
            }
        }
        let nPt = xf.toNorm(value.location)
        switch dragTarget {
        case .cutoutCenter(let id):
            if let i = vm.pfGeometry.cutouts.firstIndex(where: { $0.id == id }) {
                vm.pfGeometry.cutouts[i].cx = nPt.x
                vm.pfGeometry.cutouts[i].cy = nPt.y
            }
        case .cutoutRadius(let id):
            if let i = vm.pfGeometry.cutouts.firstIndex(where: { $0.id == id }) {
                let minL = min(safeLx, safeLy)
                let dx = abs(nPt.x * safeLx - vm.pfGeometry.cutouts[i].cx * safeLx)
                let rNew = min(0.45, max(0.03, dx / max(1e-6, minL)))
                vm.pfGeometry.cutouts[i].rx = rNew
                if vm.pfGeometry.cutouts[i].kind == .circle {
                    vm.pfGeometry.cutouts[i].ry = rNew
                }
            }
        case .cutoutSizeX(let id):
            if let i = vm.pfGeometry.cutouts.firstIndex(where: { $0.id == id }) {
                let dxNorm = abs(nPt.x - vm.pfGeometry.cutouts[i].cx)
                vm.pfGeometry.cutouts[i].rx = min(0.45, max(0.02, dxNorm))
            }
        case .cutoutSizeY(let id):
            if let i = vm.pfGeometry.cutouts.firstIndex(where: { $0.id == id }) {
                if vm.pfGeometry.cutouts[i].kind == .ellipse {
                    let minL = min(safeLx, safeLy)
                    let dy = abs(nPt.y * safeLy - vm.pfGeometry.cutouts[i].cy * safeLy)
                    vm.pfGeometry.cutouts[i].ry = min(0.45, max(0.03, dy / max(1e-6, minL)))
                } else {
                    let dyNorm = abs(nPt.y - vm.pfGeometry.cutouts[i].cy)
                    vm.pfGeometry.cutouts[i].ry = min(0.45, max(0.02, dyNorm))
                }
            }
        case .cutoutVNotchTip(let id):
            if let i = vm.pfGeometry.cutouts.firstIndex(where: { $0.id == id }) {
                let minL = min(safeLx, safeLy)
                let pxW = nPt.x * safeLx, pyW = nPt.y * safeLy
                switch vm.pfGeometry.cutouts[i].edge.lowercased() {
                case "right":
                    vm.pfGeometry.cutouts[i].rx = min(0.45, max(0.03, (safeLx - pxW) / max(1e-6, minL)))
                    vm.pfGeometry.cutouts[i].cy = nPt.y
                case "bottom":
                    vm.pfGeometry.cutouts[i].rx = min(0.45, max(0.03, pyW / max(1e-6, minL)))
                    vm.pfGeometry.cutouts[i].cx = nPt.x
                case "top":
                    vm.pfGeometry.cutouts[i].rx = min(0.45, max(0.03, (safeLy - pyW) / max(1e-6, minL)))
                    vm.pfGeometry.cutouts[i].cx = nPt.x
                default:
                    vm.pfGeometry.cutouts[i].rx = min(0.45, max(0.03, pxW / max(1e-6, minL)))
                    vm.pfGeometry.cutouts[i].cy = nPt.y
                }
            }
        case .cutoutPolygonVertex(let id, let vIdx):
            if let i = vm.pfGeometry.cutouts.firstIndex(where: { $0.id == id }),
               vIdx >= 0 && vIdx < vm.pfGeometry.cutouts[i].vertices.count {
                vm.pfGeometry.cutouts[i].vertices[vIdx] = Point2D(x: nPt.x, y: nPt.y)
            }
        case .crackStart(let id):
            if let i = vm.pfGeometry.preCracks.firstIndex(where: { $0.id == id }) {
                vm.pfGeometry.preCracks[i].x1 = nPt.x
                vm.pfGeometry.preCracks[i].y1 = nPt.y
            }
        case .crackEnd(let id):
            if let i = vm.pfGeometry.preCracks.firstIndex(where: { $0.id == id }) {
                vm.pfGeometry.preCracks[i].x2 = nPt.x
                vm.pfGeometry.preCracks[i].y2 = nPt.y
            }
        case .outerPolygonVertex(let idx):
            if idx >= 0 && idx < vm.pfGeometry.polygonVertices.count {
                vm.pfGeometry.polygonVertices[idx] = Point2D(x: nPt.x, y: nPt.y)
            }
        case .bcBoxCenter(let id):
            let editTarget: StudioBCTarget = (vm.useElasticFoundation && vm.pfGeometry.filmBCMode == .custom && rules(for: .film).contains(where: { $0.id == id })) ? .film : .substrate
            var ruleList = rules(for: editTarget)
            if let i = ruleList.firstIndex(where: { $0.id == id }) {
                let w = min(1.0, max(0.02, abs(ruleList[i].boxXMax - ruleList[i].boxXMin)))
                let h = min(1.0, max(0.02, abs(ruleList[i].boxYMax - ruleList[i].boxYMin)))
                let cx = min(1.0 - 0.5 * w, max(0.5 * w, nPt.x))
                let cy = min(1.0 - 0.5 * h, max(0.5 * h, nPt.y))
                ruleList[i].boxXMin = cx - 0.5 * w
                ruleList[i].boxXMax = cx + 0.5 * w
                ruleList[i].boxYMin = cy - 0.5 * h
                ruleList[i].boxYMax = cy + 0.5 * h
                setRules(ruleList, for: editTarget)
            }
        case .refinementZoneCenter(let id):
            if let i = vm.pfGeometry.refinementZones.firstIndex(where: { $0.id == id }) {
                vm.pfGeometry.refinementZones[i].cx = max(0.0, min(1.0, nPt.x))
                vm.pfGeometry.refinementZones[i].cy = max(0.0, min(1.0, nPt.y))
            }
        case .refinementZoneEdgeX(let id):
            if let i = vm.pfGeometry.refinementZones.firstIndex(where: { $0.id == id }) {
                let z = vm.pfGeometry.refinementZones[i]
                if z.kind == .circle {
                    let minL = min(safeLx, safeLy)
                    let dx = abs(nPt.x * safeLx - z.cx * safeLx)
                    vm.pfGeometry.refinementZones[i].radius = min(0.45, max(0.02, dx / max(1e-6, minL)))
                } else {
                    vm.pfGeometry.refinementZones[i].width = min(0.96, max(0.04, 2.0 * abs(nPt.x - z.cx)))
                }
            }
        case .refinementZoneEdgeY(let id):
            if let i = vm.pfGeometry.refinementZones.firstIndex(where: { $0.id == id }) {
                vm.pfGeometry.refinementZones[i].height = min(0.96, max(0.04, 2.0 * abs(nPt.y - vm.pfGeometry.refinementZones[i].cy)))
            }
        case .none:
            break
        }
    }

    private func previewPane(previewData: GeometryStudioPreviewData) -> some View {
        let buildResult = previewData.buildResult
        let dofsPerNode = ((vm.useElasticFoundation && vm.pfUseBilayerSubstrate) ? 5 : 3) + (vm.pfUseOutOfPlane ? 3 : 0)
        return VStack(spacing: 0) {
            GeometryReader { geo in
                let sidePad: CGFloat = 36
                let topPad: CGFloat = 48
                let bottomPad: CGFloat = 24
                let availW = max(40, geo.size.width - 2 * sidePad)
                let availH = max(40, geo.size.height - topPad - bottomPad)
                let scale = min(availW / CGFloat(safeLx), availH / CGFloat(safeLy))
                let originX = sidePad + 0.5 * (availW - CGFloat(safeLx) * scale)
                let originY = topPad + 0.5 * (availH - CGFloat(safeLy) * scale)
                let xf = CanvasTransform(scale: scale, originX: originX, originY: originY, lx: safeLx, ly: safeLy)

                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        drawGeometryPreview(ctx: &ctx, size: size, previewData: previewData, xf: xf)
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in handleCanvasDrag(value, xf: xf) }
                            .onEnded { _ in dragTarget = nil }
                    )

                    let hasCutouts = vm.pfGeometry.enabled && vm.pfGeometry.cutouts.contains(where: \.enabled)
                    let hasCracks = vm.pfGeometry.enabled && vm.pfGeometry.preCracks.contains(where: \.enabled)
                    if showBCGlyphs || hasCutouts || hasCracks {
                        HStack(spacing: 10) {
                            if showBCGlyphs {
                                HStack(spacing: 4) {
                                    Circle().fill(Color.green).frame(width: 7, height: 7)
                                    Text(vm.pfGeometry.enabled && vm.useElasticFoundation ? "Sub u=0" : "Fixed u=0")
                                }
                                if vm.pfGeometry.enabled {
                                    HStack(spacing: 4) {
                                        Image(systemName: "arrow.right").foregroundStyle(.orange)
                                        Text(vm.useElasticFoundation ? "Sub u₀" : "Prescribed u₀")
                                    }
                                    if vm.useElasticFoundation {
                                        switch vm.pfGeometry.filmBCMode {
                                        case .freeEdges:
                                            Text("Film: Free (shear-lag)")
                                                .foregroundStyle(.secondary)
                                        case .matchSubstrate:
                                            Text("Film: Match Sub")
                                                .foregroundStyle(.secondary)
                                        case .custom:
                                            HStack(spacing: 4) {
                                                Circle().fill(Color.purple).frame(width: 6, height: 6)
                                                Image(systemName: "arrow.right").foregroundStyle(.cyan)
                                                Text("Film BCs")
                                            }
                                        }
                                    }
                                    HStack(spacing: 4) {
                                        Rectangle()
                                            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 9, height: 9)
                                        Text("Drag Box BC")
                                    }
                                }
                            }
                            if hasCutouts {
                                HStack(spacing: 4) {
                                    Circle().fill(Color.blue).frame(width: 7, height: 7)
                                    Text("Cutout")
                                }
                            }
                            if hasCracks {
                                HStack(spacing: 4) {
                                    Rectangle().fill(Color.red).frame(width: 10, height: 2)
                                    Text("Crack")
                                }
                            }
                        }
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(10)
                        .allowsHitTesting(false)
                    }
                }
            }

            Divider()

            HStack(spacing: 10) {
                Toggle(effectiveTopology == .p1Tri ? "P1 Mesh" : "Q1 Mesh", isOn: $showQ1Mesh)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .help("Overlay the finite element mesh edges.")
                if vm.pfUsePolycrystal {
                    Toggle("Grains", isOn: $showGrains)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                        .help("Overlay Voronoi grain orientations, modulus, or GB toughness.")
                    if showGrains {
                        Toggle(effectiveTopology == .p1Tri ? "Tri Cells" : "Q1 Cells", isOn: $showDiscreteQ1Grains)
                            .toggleStyle(.checkbox)
                            .font(.caption)
                            .help("Inspect discrete element grain assignment instead of smooth Voronoi polygons.")
                    }
                }
                Toggle("BCs", isOn: $showBCGlyphs)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .help("Overlay boundary pins (green = fixed u=0), displacement arrows (orange = u₀ direction), and selector zones on the canvas.")
                Spacer()
                let posixLoc = Locale(identifier: "en_US_POSIX")
                let detColor: Color = {
                    if let tq = buildResult.triQuality {
                        return tq.minAngleDeg < 15.0 ? .orange : .secondary
                    }
                    return (buildResult.minDetJRatio < 0.05) ? .orange : .secondary
                }()
                let statsText: String = {
                    if let tq = buildResult.triQuality {
                        let prefix = (vm.pfNx != previewNx || vm.pfNy != previewNy)
                            ? String(format: "Preview %dx%d (solver %dx%d) · ", locale: posixLoc, previewNx, previewNy, vm.pfNx, vm.pfNy)
                            : ""
                        let approxDOFs: Int = {
                            if let sMesh = previewData.substrateMesh, previewData.isPatternedBilayer {
                                return buildResult.vertexCount * 3 + sMesh.nNodes * 2
                            }
                            return buildResult.vertexCount * dofsPerNode
                        }()
                        return prefix + String(
                            format: "%d tris (%d nodes) · ~%d DOFs · θ_min=%.1f° · q_min=%.2f · h=%.3g..%.3g",
                            locale: posixLoc,
                            tq.triangleCount, tq.vertexCount, approxDOFs,
                            tq.minAngleDeg, tq.minQualityRatio, tq.hMin, tq.hMax
                        )
                    }
                    if let sMesh = previewData.substrateMesh, previewData.isPatternedBilayer {
                        let filmDofsPerNode = 3 + (vm.pfUseOutOfPlane ? 3 : 0)
                        let approxDOFs = buildResult.vertexCount * filmDofsPerNode + sMesh.nNodes * 2
                        let prefix = (vm.pfNx != previewNx || vm.pfNy != previewNy)
                            ? String(format: "Preview %dx%d (solver %dx%d)", locale: posixLoc, previewNx, previewNy, vm.pfNx, vm.pfNy)
                            : String(format: "Preview %dx%d", locale: posixLoc, previewNx, previewNy)
                        return String(format: "%@: Film %dq (%dn) on Sub %dq · ~%d DOFs · minJ/meanJ=%.2f",
                                      locale: posixLoc,
                                      prefix, buildResult.elementCount, buildResult.vertexCount,
                                      sMesh.elementCount, approxDOFs, buildResult.minDetJRatio)
                    } else if vm.pfNx != previewNx || vm.pfNy != previewNy {
                        return String(format: "Preview %dx%d (solver %dx%d): %d quads · %d nodes · ~%d DOFs · minJ/meanJ=%.2f",
                                      locale: posixLoc,
                                      previewNx, previewNy, vm.pfNx, vm.pfNy, buildResult.elementCount, buildResult.vertexCount,
                                      buildResult.vertexCount * dofsPerNode, buildResult.minDetJRatio)
                    } else {
                        return String(format: "Preview %dx%d: %d quads · %d nodes · ~%d DOFs · minJ/meanJ=%.2f",
                                      locale: posixLoc,
                                      previewNx, previewNy, buildResult.elementCount, buildResult.vertexCount,
                                      buildResult.vertexCount * dofsPerNode, buildResult.minDetJRatio)
                    }
                }()
                Text(statsText)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(detColor)
                    .help("Preview resolution is capped at 48×48 for interactive speed; the solver builds the full Nx×Ny mesh. minJ/meanJ measures element quality (≥ 0.05 is healthy).")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.15))
        }
    }

    // MARK: - Right 4-Tab Inspector

    private func controlsPane(previewData: GeometryStudioPreviewData) -> some View {
        VStack(spacing: 0) {
            Picker("Tab", selection: $activeTab) {
                ForEach(GeometryStudioTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .padding(10)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch activeTab {
                    case .shape:
                        shapeInspectorTab
                    case .cutoutsAndCracks:
                        cutoutsAndCracksTab
                    case .grains:
                        grainsTab(previewData: previewData)
                    case .bcs:
                        bcsTab(previewData: previewData)
                    }
                }
                .padding(12)
            }
        }
    }

    private var customGeometryDisabledBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(Color.accentColor)
                Text("Standard Rectangular Mesh Mode")
                    .font(.caption.weight(.semibold))
            }
            Text("Custom Geometry is off — Random Mesh Jitter and Polycrystal Grains still apply directly to the rectangular Q1 domain. Enable Custom Geometry to carve shapes, cutouts, node-split cracks, or regional/radial BCs.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Enable Custom Geometry") {
                vm.pfGeometry.enabled = true
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.25)))
    }

    private var shapeInspectorTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !vm.pfGeometry.enabled {
                customGeometryDisabledBanner
            }

            GroupBox("Outer Silhouette") {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Shape", selection: $vm.pfGeometry.shape) {
                        ForEach(MacroscopicShapeKind.allCases) { sk in
                            Label(sk.displayName, systemImage: sk.icon).tag(sk)
                        }
                    }
                    .pickerStyle(.menu)

                    switch vm.pfGeometry.shape {
                    case .roundedRectangle:
                        LabeledSliderRow(label: "Corner radius", value: $vm.pfGeometry.cornerRadius, range: 0.0...0.40)
                    case .dogbone:
                        LabeledSliderRow(label: "Gauge length", value: $vm.pfGeometry.dogboneGaugeFraction, range: 0.20...0.75)
                        LabeledSliderRow(label: "Gauge width", value: $vm.pfGeometry.dogboneGaugeWidthRatio, range: 0.25...0.85)
                        LabeledSliderRow(label: "Fillet radius", value: $vm.pfGeometry.dogboneFilletRadius, range: 0.02...0.30)
                    case .lShape:
                        LabeledSliderRow(label: "Cut X frac", value: $vm.pfGeometry.lCutFractionX, range: 0.20...0.80)
                        LabeledSliderRow(label: "Cut Y frac", value: $vm.pfGeometry.lCutFractionY, range: 0.20...0.80)
                    case .tShape:
                        LabeledSliderRow(label: "Stem width", value: $vm.pfGeometry.tStemWidthRatio, range: 0.18...0.75)
                        LabeledSliderRow(label: "Flange height", value: $vm.pfGeometry.tFlangeHeightRatio, range: 0.18...0.70)
                    case .disk:
                        LabeledSliderRow(label: "Disk radius", value: $vm.pfGeometry.diskRadius, range: 0.15...0.49)
                        Text(String(format: "Fraction of min(Lx, Ly) → diameter = %.3g", 2.0 * vm.pfGeometry.diskRadius * min(safeLx, safeLy)))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    case .polygon:
                        Text("Drag cyan handles on the canvas or edit normalized coordinates (0–1):")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        ForEach(Array(vm.pfGeometry.polygonVertices.enumerated()), id: \.offset) { idx, _ in
                            HStack(spacing: 4) {
                                Text("V\(idx)").font(.system(size: 10, design: .monospaced)).frame(width: 24)
                                Text("x").font(.caption2).foregroundStyle(.secondary)
                                TextField("", value: polygonVertexBinding(index: idx, \.x), formatter: GeoPOSIXFormatters.decimal)
                                    .font(.system(.caption, design: .monospaced)).textFieldStyle(.roundedBorder)
                                Text("y").font(.caption2).foregroundStyle(.secondary)
                                TextField("", value: polygonVertexBinding(index: idx, \.y), formatter: GeoPOSIXFormatters.decimal)
                                    .font(.system(.caption, design: .monospaced)).textFieldStyle(.roundedBorder)
                                if vm.pfGeometry.polygonVertices.count > 3 {
                                    Button(role: .destructive) {
                                        NSApp.keyWindow?.makeFirstResponder(nil)
                                        var verts = vm.pfGeometry.polygonVertices
                                        if idx >= 0 && idx < verts.count && verts.count > 3 {
                                            verts.remove(at: idx)
                                            vm.pfGeometry.polygonVertices = verts
                                        }
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                        Button("+ Add Vertex") {
                            vm.pfGeometry.polygonVertices.append(Point2D(x: 0.5, y: 0.5))
                        }
                        .controlSize(.small)
                    case .rectangle:
                        EmptyView()
                    }
                }
                .padding(6)
            }
            .disabled(!vm.pfGeometry.enabled)
            .opacity(vm.pfGeometry.enabled ? 1.0 : 0.48)

            GroupBox("Domain & Finite Element Discretization") {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Element Type", selection: Binding(
                        get: { effectiveTopology },
                        set: { newVal in
                            vm.pfGeometry.elementTopology = newVal
                            vm.pfElementTopology = newVal
                        }
                    )) {
                        Text("Q1 Quads").tag(ElementTopology2D.q1Quad)
                        Text("P1 Triangles").tag(ElementTopology2D.p1Tri)
                    }
                    .pickerStyle(.segmented)
                    .disabled(vm.pfUseOutOfPlane)
                    .help(vm.pfUseOutOfPlane
                          ? "Out-of-plane FvK+MITC4 buckling requires structured Q1 quadrilaterals."
                          : "Use bilinear Q1 quads or graded non-uniform P1 triangles with automatic feature refinement & seamless torus PBC.")

                    if effectiveTopology == .p1Tri {
                        let posixLoc = Locale(identifier: "en_US_POSIX")
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text("Refinement ratio").font(.caption2).foregroundStyle(.secondary)
                                Slider(value: Binding(
                                    get: { vm.pfGeometry.enabled ? vm.pfGeometry.triRefinementRatio : vm.pfTriRefinementRatio },
                                    set: { val in
                                        vm.pfGeometry.triRefinementRatio = val
                                        vm.pfTriRefinementRatio = val
                                    }
                                ), in: 1.0...10.0, step: 0.5)
                                Text(String(format: "%.1f×", locale: posixLoc, vm.pfGeometry.enabled ? vm.pfGeometry.triRefinementRatio : vm.pfTriRefinementRatio))
                                    .font(.system(.caption2, design: .monospaced))
                                    .frame(width: 34, alignment: .trailing)
                            }
                            HStack(spacing: 6) {
                                Text("Grading rate").font(.caption2).foregroundStyle(.secondary)
                                Slider(value: $vm.pfGeometry.triGradingRate, in: 1.15...1.80, step: 0.05)
                                Text(String(format: "%.2f", locale: posixLoc, vm.pfGeometry.triGradingRate))
                                    .font(.system(.caption2, design: .monospaced))
                                    .frame(width: 34, alignment: .trailing)
                            }
                            Stepper("Smoothing passes: \(vm.pfGeometry.triSmoothPasses)", value: $vm.pfGeometry.triSmoothPasses, in: 0...10)
                                .font(.caption)

                            if vm.pfGeometry.enabled {
                                Text("Auto-refine near:").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                HStack(spacing: 10) {
                                    Toggle("Crack tips", isOn: $vm.pfGeometry.triRefineCrackTips).font(.caption2)
                                    Toggle("Cutouts", isOn: $vm.pfGeometry.triRefineCutouts).font(.caption2)
                                }
                                HStack(spacing: 10) {
                                    Toggle("Curved outer", isOn: $vm.pfGeometry.triRefineCurvedBoundaries).font(.caption2)
                                    Toggle("Grain bdry", isOn: $vm.pfGeometry.triRefineGrainBoundaries).font(.caption2)
                                }
                            }

                            Divider()
                            HStack {
                                Text("Refinement Zones").font(.caption2.weight(.semibold))
                                Spacer()
                                Button("+ Box") {
                                    vm.pfGeometry.refinementZones.append(
                                        RefinementZone2D(kind: .box, cx: 0.5, cy: 0.5, width: 0.32, height: 0.20, refinementRatio: 3.0)
                                    )
                                }
                                .controlSize(.mini)
                                Button("+ Circle") {
                                    vm.pfGeometry.refinementZones.append(
                                        RefinementZone2D(kind: .circle, cx: 0.5, cy: 0.5, radius: 0.14, refinementRatio: 3.0)
                                    )
                                }
                                .controlSize(.mini)
                            }
                            ForEach(vm.pfGeometry.refinementZones) { zone in
                                let zid = zone.id
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Toggle(zone.kind.rawValue, isOn: refinementZoneBinding(id: zid, \.enabled, fallback: zone.enabled))
                                            .font(.caption2.weight(.medium))
                                        Spacer()
                                        Text(String(format: "%.1f×", locale: posixLoc, zone.refinementRatio))
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(.cyan)
                                        Button(role: .destructive) {
                                            NSApp.keyWindow?.makeFirstResponder(nil)
                                            var list = vm.pfGeometry.refinementZones
                                            list.removeAll { $0.id == zid }
                                            vm.pfGeometry.refinementZones = list
                                        } label: {
                                            Image(systemName: "trash")
                                        }
                                        .buttonStyle(.borderless)
                                        .controlSize(.mini)
                                    }
                                    Slider(value: refinementZoneBinding(id: zid, \.refinementRatio, fallback: zone.refinementRatio), in: 1.5...10.0, step: 0.5)
                                    HStack(spacing: 4) {
                                        Text("cx").font(.system(size: 9)).foregroundStyle(.secondary)
                                        TextField("", value: refinementZoneBinding(id: zid, \.cx, fallback: zone.cx), formatter: GeoPOSIXFormatters.decimal)
                                            .font(.system(size: 10, design: .monospaced)).textFieldStyle(.roundedBorder)
                                        Text("cy").font(.system(size: 9)).foregroundStyle(.secondary)
                                        TextField("", value: refinementZoneBinding(id: zid, \.cy, fallback: zone.cy), formatter: GeoPOSIXFormatters.decimal)
                                            .font(.system(size: 10, design: .monospaced)).textFieldStyle(.roundedBorder)
                                        if zone.kind == .circle {
                                            Text("r").font(.system(size: 9)).foregroundStyle(.secondary)
                                            TextField("", value: refinementZoneBinding(id: zid, \.radius, fallback: zone.radius), formatter: GeoPOSIXFormatters.decimal)
                                                .font(.system(size: 10, design: .monospaced)).textFieldStyle(.roundedBorder)
                                        } else {
                                            Text("w").font(.system(size: 9)).foregroundStyle(.secondary)
                                            TextField("", value: refinementZoneBinding(id: zid, \.width, fallback: zone.width), formatter: GeoPOSIXFormatters.decimal)
                                                .font(.system(size: 10, design: .monospaced)).textFieldStyle(.roundedBorder)
                                            Text("h").font(.system(size: 9)).foregroundStyle(.secondary)
                                            TextField("", value: refinementZoneBinding(id: zid, \.height, fallback: zone.height), formatter: GeoPOSIXFormatters.decimal)
                                                .font(.system(size: 10, design: .monospaced)).textFieldStyle(.roundedBorder)
                                        }
                                    }
                                }
                                .padding(6)
                                .background(Color.cyan.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                            }

                            if vm.pfPlaneKind == .planeStrain && vm.useElasticFoundation && vm.pfUseBilayerSubstrate && vm.pfSubLaw != .linearElastic {
                                Label("Tip: linear P1 triangles can exhibit mild volumetric locking in nearly incompressible plane-strain J₂ plasticity.", systemImage: "info.circle")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, 2)
                        Divider()
                    }

                    HStack {
                        Text("Domain Lx × Ly").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        TextField("Lx", value: $vm.pfLx, formatter: GeoPOSIXFormatters.decimal)
                            .font(.system(.caption, design: .monospaced)).frame(width: 56).textFieldStyle(.roundedBorder)
                        Text("×").font(.caption).foregroundStyle(.secondary)
                        TextField("Ly", value: $vm.pfLy, formatter: GeoPOSIXFormatters.decimal)
                            .font(.system(.caption, design: .monospaced)).frame(width: 56).textFieldStyle(.roundedBorder)
                    }
                    HStack {
                        Text("Background Nx × Ny").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        TextField("Nx", value: $vm.pfNx, formatter: GeoPOSIXFormatters.integer)
                            .font(.system(.caption, design: .monospaced)).frame(width: 56).textFieldStyle(.roundedBorder)
                        Text("×").font(.caption).foregroundStyle(.secondary)
                        TextField("Ny", value: $vm.pfNy, formatter: GeoPOSIXFormatters.integer)
                            .font(.system(.caption, design: .monospaced)).frame(width: 56).textFieldStyle(.roundedBorder)
                    }
                    if effectiveTopology == .q1Quad {
                        Toggle("Random mesh jitter", isOn: Binding(
                            get: { vm.pfUseMeshJitter },
                            set: { newVal in vm.setUseMeshJitter(newVal) }
                        ))
                        .font(.caption)
                        .help("Perturb interior Q1 node coordinates randomly (Jacobian-guarded, eliminating Cartesian 0°/90° grid bias on crack angles).")

                        if vm.pfUseMeshJitter {
                            HStack(spacing: 6) {
                                Text("Amplitude")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Slider(value: Binding(
                                    get: { max(0.05, vm.pfMeshJitter) },
                                    set: { newVal in
                                        vm.pfMeshJitter = newVal
                                        vm.pfLastMeshJitter = newVal
                                    }
                                ), in: 0.05...0.25, step: 0.05)
                                Text(String(format: "%.0f%%", max(0.05, vm.pfMeshJitter) * 100.0))
                                    .font(.system(.caption2, design: .monospaced))
                                    .frame(width: 34, alignment: .trailing)
                            }
                            HStack(spacing: 6) {
                                Text("Jitter seed")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                TextField("", value: $vm.pfMeshJitterSeed, formatter: GeoPOSIXFormatters.integer)
                                    .font(.system(.caption, design: .monospaced))
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 80)
                                Button {
                                    vm.pfMeshJitterSeed = Int.random(in: 1...999_999)
                                } label: {
                                    Label("Shuffle", systemImage: "dice")
                                }
                                .controlSize(.mini)
                            }
                        }
                    }

                    if vm.pfGeometry.enabled {
                        if effectiveTopology == .q1Quad {
                            Toggle("Snap boundary to smooth contour", isOn: $vm.pfGeometry.snapBoundaryToSDF)
                                .font(.caption)
                                .help("Projects carved boundary nodes onto the exact analytical shape contour (signed distance field) with Jacobian guards and interior Laplacian smoothing.")
                            if vm.pfGeometry.snapBoundaryToSDF {
                                Stepper("Smoothing passes: \(vm.pfGeometry.sdfSmoothPasses)", value: $vm.pfGeometry.sdfSmoothPasses, in: 0...10)
                                    .font(.caption)
                            }
                        }
                        if vm.useElasticFoundation && vm.pfUseBilayerSubstrate {
                            Picker("Bilayer Domain Mode", selection: $vm.pfGeometry.bilayerMode) {
                                ForEach(BilayerGeometryMode.allCases) { bm in
                                    Text(bm.rawValue).tag(bm)
                                }
                            }
                            .pickerStyle(.menu)
                            .font(.caption)
                        }
                    }
                }
                .padding(6)
            }
        }
    }

    private var cutoutsAndCracksTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !vm.pfGeometry.enabled {
                customGeometryDisabledBanner
            }

            Group {
                GroupBox("Cutouts & Edge Notches") {
                    VStack(alignment: .leading, spacing: 8) {
                    Text("Drag blue center / orange radius handles on the canvas, or edit normalized coordinates (0–1) and press Return.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 4) {
                        Button("+ Circle") {
                            vm.pfGeometry.cutouts.append(GeometryCutout2D(kind: .circle, cx: 0.5, cy: 0.5, rx: 0.14, ry: 0.14))
                        }
                        Button("+ Ellipse") {
                            vm.pfGeometry.cutouts.append(GeometryCutout2D(kind: .ellipse, cx: 0.5, cy: 0.5, rx: 0.18, ry: 0.10))
                        }
                        Button("+ Slot") {
                            vm.pfGeometry.cutouts.append(GeometryCutout2D(kind: .roundedBox, cx: 0.5, cy: 0.5, rx: 0.15, ry: 0.08, cornerRadius: 0.02))
                        }
                        Button("+ V-Notch") {
                            vm.pfGeometry.cutouts.append(GeometryCutout2D(kind: .vNotch, cx: 0.5, cy: 0.5, rx: 0.14, ry: 0.06, edge: "left"))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    ForEach(vm.pfGeometry.cutouts) { cut in
                        let cutID = cut.id
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Toggle("", isOn: cutoutBinding(id: cutID, \.enabled, fallback: cut.enabled)).labelsHidden()
                                Picker("Kind", selection: cutoutBinding(id: cutID, \.kind, fallback: cut.kind)) {
                                    ForEach(GeometryCutoutKind.allCases) { k in
                                        Text(k.displayName).tag(k)
                                    }
                                }
                                .labelsHidden()
                                .controlSize(.small)
                                Spacer()
                                if !cut.enabled {
                                    Text("Disabled")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Button(role: .destructive) {
                                    NSApp.keyWindow?.makeFirstResponder(nil)
                                    var list = vm.pfGeometry.cutouts
                                    list.removeAll { $0.id == cutID }
                                    vm.pfGeometry.cutouts = list
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                            if cut.kind != .polygon {
                                HStack(spacing: 4) {
                                    Text(cut.kind == .vNotch ? "Position (0–1)" : "Center (0–1)")
                                        .font(.caption2).foregroundStyle(.secondary)
                                    Spacer(minLength: 4)
                                    Text("x").font(.caption2).foregroundStyle(.secondary)
                                    TextField("", value: cutoutBinding(id: cutID, \.cx, fallback: cut.cx), formatter: GeoPOSIXFormatters.decimal).frame(width: 52)
                                    Text("y").font(.caption2).foregroundStyle(.secondary)
                                    TextField("", value: cutoutBinding(id: cutID, \.cy, fallback: cut.cy), formatter: GeoPOSIXFormatters.decimal).frame(width: 52)
                                }
                                .font(.system(.caption, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                            }
                            switch cut.kind {
                            case .circle:
                                HStack(spacing: 4) {
                                    Text("Radius (×min L)").font(.caption2).foregroundStyle(.secondary)
                                    Spacer(minLength: 4)
                                    Text("r").font(.caption2).foregroundStyle(.secondary)
                                    TextField("", value: Binding(
                                        get: { vm.pfGeometry.cutouts.first(where: { $0.id == cutID })?.rx ?? cut.rx },
                                        set: { newVal in
                                            var list = vm.pfGeometry.cutouts
                                            guard let idx = list.firstIndex(where: { $0.id == cutID }) else { return }
                                            list[idx].rx = newVal
                                            list[idx].ry = newVal
                                            vm.pfGeometry.cutouts = list
                                        }
                                    ), formatter: GeoPOSIXFormatters.decimal).frame(width: 64)
                                }
                                .font(.system(.caption, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                            case .ellipse:
                                HStack(spacing: 4) {
                                    Text("Semi-axes (×min L)").font(.caption2).foregroundStyle(.secondary)
                                    Spacer(minLength: 4)
                                    Text("rx").font(.caption2).foregroundStyle(.secondary)
                                    TextField("", value: cutoutBinding(id: cutID, \.rx, fallback: cut.rx), formatter: GeoPOSIXFormatters.decimal).frame(width: 48)
                                    Text("ry").font(.caption2).foregroundStyle(.secondary)
                                    TextField("", value: cutoutBinding(id: cutID, \.ry, fallback: cut.ry), formatter: GeoPOSIXFormatters.decimal).frame(width: 48)
                                }
                                .font(.system(.caption, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                            case .roundedBox:
                                HStack(spacing: 4) {
                                    Text("Half-size (×L)").font(.caption2).foregroundStyle(.secondary)
                                    Spacer(minLength: 4)
                                    Text("rx").font(.caption2).foregroundStyle(.secondary)
                                    TextField("", value: cutoutBinding(id: cutID, \.rx, fallback: cut.rx), formatter: GeoPOSIXFormatters.decimal).frame(width: 48)
                                    Text("ry").font(.caption2).foregroundStyle(.secondary)
                                    TextField("", value: cutoutBinding(id: cutID, \.ry, fallback: cut.ry), formatter: GeoPOSIXFormatters.decimal).frame(width: 48)
                                }
                                .font(.system(.caption, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                            case .vNotch:
                                HStack(spacing: 4) {
                                    Text("Size (×min L)").font(.caption2).foregroundStyle(.secondary)
                                    Spacer(minLength: 4)
                                    Text("depth").font(.caption2).foregroundStyle(.secondary)
                                    TextField("", value: cutoutBinding(id: cutID, \.rx, fallback: cut.rx), formatter: GeoPOSIXFormatters.decimal).frame(width: 46)
                                    Text("half-w").font(.caption2).foregroundStyle(.secondary)
                                    TextField("", value: cutoutBinding(id: cutID, \.ry, fallback: cut.ry), formatter: GeoPOSIXFormatters.decimal).frame(width: 46)
                                }
                                .font(.system(.caption, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                                Picker("Edge", selection: cutoutBinding(id: cutID, \.edge, fallback: cut.edge)) {
                                    Text("Left").tag("left")
                                    Text("Right").tag("right")
                                    Text("Bottom").tag("bottom")
                                    Text("Top").tag("top")
                                }
                                .pickerStyle(.segmented)
                                .controlSize(.mini)
                            case .polygon:
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Cutout polygon vertices (0–1); drag square handles on canvas:")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    ForEach(Array(cut.vertices.enumerated()), id: \.offset) { vIdx, _ in
                                        HStack(spacing: 4) {
                                            Text("V\(vIdx)").font(.system(size: 10, design: .monospaced)).frame(width: 24)
                                            Text("x").font(.caption2).foregroundStyle(.secondary)
                                            TextField("", value: Binding(
                                                get: {
                                                    guard let c = vm.pfGeometry.cutouts.first(where: { $0.id == cutID }),
                                                          vIdx < c.vertices.count else { return 0.5 }
                                                    return c.vertices[vIdx].x
                                                },
                                                set: { newVal in
                                                    var list = vm.pfGeometry.cutouts
                                                    guard let idx = list.firstIndex(where: { $0.id == cutID }),
                                                          vIdx < list[idx].vertices.count else { return }
                                                    list[idx].vertices[vIdx].x = newVal
                                                    vm.pfGeometry.cutouts = list
                                                }
                                            ), formatter: GeoPOSIXFormatters.decimal)
                                            .font(.system(.caption, design: .monospaced)).textFieldStyle(.roundedBorder)
                                            Text("y").font(.caption2).foregroundStyle(.secondary)
                                            TextField("", value: Binding(
                                                get: {
                                                    guard let c = vm.pfGeometry.cutouts.first(where: { $0.id == cutID }),
                                                          vIdx < c.vertices.count else { return 0.5 }
                                                    return c.vertices[vIdx].y
                                                },
                                                set: { newVal in
                                                    var list = vm.pfGeometry.cutouts
                                                    guard let idx = list.firstIndex(where: { $0.id == cutID }),
                                                          vIdx < list[idx].vertices.count else { return }
                                                    list[idx].vertices[vIdx].y = newVal
                                                    vm.pfGeometry.cutouts = list
                                                }
                                            ), formatter: GeoPOSIXFormatters.decimal)
                                            .font(.system(.caption, design: .monospaced)).textFieldStyle(.roundedBorder)
                                            if cut.vertices.count > 3 {
                                                Button(role: .destructive) {
                                                    NSApp.keyWindow?.makeFirstResponder(nil)
                                                    var list = vm.pfGeometry.cutouts
                                                    guard let idx = list.firstIndex(where: { $0.id == cutID }),
                                                          vIdx < list[idx].vertices.count,
                                                          list[idx].vertices.count > 3 else { return }
                                                    list[idx].vertices.remove(at: vIdx)
                                                    vm.pfGeometry.cutouts = list
                                                } label: { Image(systemName: "trash") }
                                                .buttonStyle(.borderless)
                                            }
                                        }
                                    }
                                    Button("+ Add Vertex") {
                                        var list = vm.pfGeometry.cutouts
                                        guard let idx = list.firstIndex(where: { $0.id == cutID }) else { return }
                                        list[idx].vertices.append(Point2D(x: 0.5, y: 0.5))
                                        vm.pfGeometry.cutouts = list
                                    }
                                    .controlSize(.mini)
                                }
                            }
                        }
                        .padding(6)
                        .opacity(cut.enabled ? 1.0 : 0.55)
                        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(6)
            }

            GroupBox("Initial Pre-Cracks") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Node-Split cuts a zero-thickness mesh slit; Damage Pin fixes α = 1 along the segment. Drag red/yellow endpoints on the canvas.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack {
                        Button("+ Node-Split Crack") {
                            vm.pfGeometry.preCracks.append(GeometryPreCrack2D(mode: .nodeSplit, x1: 0.0, y1: 0.5, x2: 0.25, y2: 0.5))
                        }
                        Button("+ Damage Pin (α=1)") {
                            vm.pfGeometry.preCracks.append(GeometryPreCrack2D(mode: .damagePin, x1: 0.4, y1: 0.5, x2: 0.6, y2: 0.5))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    ForEach(vm.pfGeometry.preCracks) { crack in
                        let crackID = crack.id
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Toggle("", isOn: preCrackBinding(id: crackID, \.enabled, fallback: crack.enabled)).labelsHidden()
                                Picker("Mode", selection: preCrackBinding(id: crackID, \.mode, fallback: crack.mode)) {
                                    ForEach(PreCrackMode.allCases) { m in
                                        Text(m.rawValue).tag(m)
                                    }
                                }
                                .labelsHidden()
                                .controlSize(.small)
                                Spacer()
                                if !crack.enabled {
                                    Text("Disabled")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Button(role: .destructive) {
                                    NSApp.keyWindow?.makeFirstResponder(nil)
                                    var list = vm.pfGeometry.preCracks
                                    list.removeAll { $0.id == crackID }
                                    vm.pfGeometry.preCracks = list
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                            HStack(spacing: 4) {
                                Text("Start P1 (0–1)").font(.caption2).foregroundStyle(.secondary)
                                Spacer(minLength: 4)
                                Text("x").font(.caption2).foregroundStyle(.secondary)
                                TextField("", value: preCrackBinding(id: crackID, \.x1, fallback: crack.x1), formatter: GeoPOSIXFormatters.decimal).frame(width: 52)
                                Text("y").font(.caption2).foregroundStyle(.secondary)
                                TextField("", value: preCrackBinding(id: crackID, \.y1, fallback: crack.y1), formatter: GeoPOSIXFormatters.decimal).frame(width: 52)
                            }
                            .font(.system(.caption, design: .monospaced))
                            .textFieldStyle(.roundedBorder)
                            HStack(spacing: 4) {
                                Text("Tip P2 (0–1)").font(.caption2).foregroundStyle(.secondary)
                                Spacer(minLength: 4)
                                Text("x").font(.caption2).foregroundStyle(.secondary)
                                TextField("", value: preCrackBinding(id: crackID, \.x2, fallback: crack.x2), formatter: GeoPOSIXFormatters.decimal).frame(width: 52)
                                Text("y").font(.caption2).foregroundStyle(.secondary)
                                TextField("", value: preCrackBinding(id: crackID, \.y2, fallback: crack.y2), formatter: GeoPOSIXFormatters.decimal).frame(width: 52)
                            }
                            .font(.system(.caption, design: .monospaced))
                            .textFieldStyle(.roundedBorder)
                        }
                        .padding(6)
                        .opacity(crack.enabled ? 1.0 : 0.55)
                        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(6)
            }
            }
            .disabled(!vm.pfGeometry.enabled)
            .opacity(vm.pfGeometry.enabled ? 1.0 : 0.48)
        }
    }

    private func grainsTab(previewData: GeometryStudioPreviewData) -> some View {
        let baseMat = vm.resolvedCurrentCubicMaterial
        let noElasticContrast = (!vm.pfSplit.isCubicAnisotropic || vm.pfCubicTextureF < 0.05)
        let maxMis: Double = (vm.pfPolycrystalMode == .fiber2D) ? 35.0 : 45.0
        let clampedMis = min(maxMis, max(0.0, vm.pfPolycrystalMinMisorientationDeg))

        return VStack(alignment: .leading, spacing: 10) {
            GroupBox("Voronoi Polycrystal Microstructure") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Enable Polycrystal Film", isOn: $vm.pfUsePolycrystal)
                        .font(.caption.weight(.semibold))

                    if noElasticContrast {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Image(systemName: "info.circle.fill")
                                    .foregroundStyle(.orange)
                                Text(!vm.pfSplit.isCubicAnisotropic ? "Isotropic Split Selected" : "Texture Order Parameter f ≈ 0")
                                    .font(.caption.weight(.semibold))
                            }
                            Text(!vm.pfSplit.isCubicAnisotropic
                                 ? "Elastic stiffness is currently isotropic across grains, though GB weakening (ρ < 1) still applies. Switch to Cubic Anisotropic (f = 1) for full crystal contrast."
                                 : "Cubic texture f is near 0. Increase f toward 1.0 to activate single-crystal anisotropy.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button(!vm.pfSplit.isCubicAnisotropic ? "Switch to Cubic · f = 1.0" : "Set Texture f = 1.0") {
                                if !vm.pfSplit.isCubicAnisotropic { vm.pfSplit = .cubic }
                                vm.pfCubicTextureF = 1.0
                                vm.pfUsePolycrystal = true
                            }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(8)
                        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Orientation Distribution")
                            .font(.caption2).foregroundStyle(.secondary)
                        Picker("Orientation Mode", selection: $vm.pfPolycrystalMode) {
                            ForEach(PolycrystalOrientationMode.allCases) { m in
                                Text(m.rawValue).tag(m)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)
                    }

                    HStack(spacing: 6) {
                        Text("Grains N")
                            .font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Stepper(value: $vm.pfPolycrystalGrainCount, in: 2...64, step: 2) {
                            Text("\(vm.pfPolycrystalGrainCount)")
                                .font(.system(.caption, design: .monospaced))
                        }
                        .controlSize(.small)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Min Neighbor Misorientation").font(.caption2).foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%.0f°", clampedMis)).font(.system(.caption2, design: .monospaced))
                        }
                        Slider(
                            value: Binding(
                                get: { min(maxMis, max(0.0, vm.pfPolycrystalMinMisorientationDeg)) },
                                set: { vm.pfPolycrystalMinMisorientationDeg = $0 }
                            ),
                            in: 0.0...maxMis,
                            step: 1.0
                        )
                        .controlSize(.small)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("GB Toughness Ratio G_c^GB / G_c^bulk").font(.caption2).foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%.2f", vm.pfPolycrystalGBRatio)).font(.system(.caption2, design: .monospaced))
                        }
                        Slider(value: $vm.pfPolycrystalGBRatio, in: 0.10...1.00, step: 0.05)
                            .controlSize(.small)
                        HStack(spacing: 4) {
                            ForEach([1.0, 0.70, 0.50, 0.30], id: \.self) { val in
                                let isSel = abs(vm.pfPolycrystalGBRatio - val) < 0.015
                                Button(val == 1.0 ? "1.0" : String(format: "%.1f", val)) {
                                    vm.pfPolycrystalGBRatio = val
                                }
                                .controlSize(.mini)
                                .buttonStyle(.bordered)
                                .tint(isSel ? .accentColor : .secondary)
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        Text("Grain seed")
                            .font(.caption2).foregroundStyle(.secondary)
                        TextField("", value: $vm.pfPolycrystalSeed, formatter: GeoPOSIXFormatters.integer)
                            .font(.system(.caption, design: .monospaced))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                        Button {
                            vm.pfPolycrystalSeed = Int.random(in: 1...999_999)
                        } label: {
                            Label("Shuffle", systemImage: "dice")
                        }
                        .controlSize(.mini)
                    }
                }
                .padding(6)
            }

            GroupBox("Random Mesh & Grain-Boundary Coupling") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Random mesh jitter", isOn: Binding(
                        get: { vm.pfUseMeshJitter },
                        set: { newVal in vm.setUseMeshJitter(newVal) }
                    ))
                    .font(.caption)
                    .disabled(effectiveTopology == .p1Tri)
                    .help(effectiveTopology == .p1Tri
                          ? "Not needed for unstructured P1 triangular meshes (already non-Cartesian)."
                          : "Perturb interior Q1 node coordinates randomly (Jacobian-guarded) to combine random geometry with Voronoi grains like MTM.")

                    if effectiveTopology == .q1Quad && vm.pfUseMeshJitter {
                        HStack(spacing: 6) {
                            Text("Amplitude").font(.caption2).foregroundStyle(.secondary)
                            Slider(value: Binding(
                                get: { max(0.05, vm.pfMeshJitter) },
                                set: { newVal in
                                    vm.pfMeshJitter = newVal
                                    vm.pfLastMeshJitter = newVal
                                }
                            ), in: 0.05...0.25, step: 0.05)
                            Text(String(format: "%.0f%%", max(0.05, vm.pfMeshJitter) * 100.0))
                                .font(.system(.caption2, design: .monospaced))
                                .frame(width: 34, alignment: .trailing)
                        }
                        HStack(spacing: 6) {
                            Text("Jitter seed").font(.caption2).foregroundStyle(.secondary)
                            TextField("", value: $vm.pfMeshJitterSeed, formatter: GeoPOSIXFormatters.integer)
                                .font(.system(.caption, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 80)
                            Button {
                                vm.pfMeshJitterSeed = Int.random(in: 1...999_999)
                            } label: {
                                Label("Shuffle", systemImage: "dice")
                            }
                            .controlSize(.mini)
                        }
                    }

                    Toggle("Snap mesh nodes to grain boundaries", isOn: $vm.pfPolycrystalSnapMeshToGB)
                        .font(.caption)
                        .disabled(!vm.pfUsePolycrystal || effectiveTopology == .p1Tri)
                        .help(effectiveTopology == .p1Tri
                              ? "Use 'Grain bdry' auto-refinement under Domain & Finite Element Discretization for P1 triangular meshes."
                              : "Jacobian-guarded projection of nearby interior Q1 nodes onto Voronoi grain bisectors so quad edges align with grain boundaries.")
                }
                .padding(6)
            }

            GroupBox("Grain Preview Overlay") {
                VStack(alignment: .leading, spacing: 6) {
                    Picker("Color by", selection: $grainColorMode) {
                        ForEach(PolycrystalPreviewColorMode.allCases) { cm in
                            Text(cm.rawValue).tag(cm)
                        }
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.small)

                    HStack(spacing: 12) {
                        Toggle("Boundaries", isOn: $showGrainBoundaries).toggleStyle(.checkbox).font(.caption2)
                        Toggle("Axes", isOn: $showCrystalAxes).toggleStyle(.checkbox).font(.caption2)
                        Toggle("IDs", isOn: $showGrainIDs).toggleStyle(.checkbox).font(.caption2)
                    }

                    if let pm = previewData.polyMicro, let pa = previewData.polyAssign {
                        let activeGrains = previewData.grainSolidCentroids.count
                        let effMod = pa.voigtAverageMaterial.biaxialModulus
                        Text(String(format: "%d/%d active grains · min/mean Δθ = %.1f°/%.1f° · M_Voigt=%.3g (base %.3g)",
                                    activeGrains, pm.grains.count, pm.minNeighborMisorientationDeg,
                                    pm.meanNeighborMisorientationDeg, effMod, baseMat.biaxialModulus))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(6)
            }
        }
    }

    private func bcsTab(previewData: GeometryStudioPreviewData) -> some View {
        let buildResult = previewData.buildResult
        let stats = bcReadinessStats(previewData: previewData)
        let zeroRules = zeroMatchedBCRuleLabels(buildResult: buildResult)
        let warningMsg = readinessWarningMessage(stats: stats, zeroRules: zeroRules)
        let statusIsWarning = (warningMsg != nil)
        let statusMessage: String = {
            if !vm.pfGeometry.enabled {
                return "Custom Geometry is off — standard rectangular X₁/X₂ edge BCs are active."
            }
            if let warn = warningMsg {
                return warn
            }
            let totalPins = stats.fixedPinCount + stats.filmFixedCount
            let totalLoaded = stats.movingNodeCount + stats.filmMovingCount
            if totalPins > 0 {
                return "Ready: \(totalPins) fixed pins · \(totalLoaded) loaded nodes (u = μ·u₀)."
            }
            return "Ready: \(totalLoaded) loaded nodes with relative deformation (u = μ·u₀)."
        }()

        let activeTarget: StudioBCTarget = (vm.useElasticFoundation && vm.pfGeometry.filmBCMode == .custom)
            ? activeBCTarget
            : .substrate
        let activeRuleList = rules(for: activeTarget)
        let activeMatchedCounts = matchedCounts(for: activeTarget, buildResult: buildResult)
        let fBC = filmBCData(for: previewData)
        let filmConstrainedCount = (0..<fBC.nNodes).filter { fBC.fixU1[$0] || fBC.fixU2[$0] }.count
        let nSubActiveRules = vm.pfGeometry.bcRules.filter { $0.enabled && $0.kind != .free }.count
        let nFilmActiveRules = vm.pfGeometry.filmBCRules.filter { $0.enabled && $0.kind != .free }.count

        let groupTitle: String = {
            if !vm.useElasticFoundation { return "Dirichlet & Roller Rules (u = μ·u₀ + w)" }
            if vm.pfGeometry.filmBCMode == .custom {
                return (activeTarget == .film)
                    ? "Film Boundary Conditions (uᶠ = μ·u₀ᶠ + wᶠ)"
                    : "Substrate Boundary Conditions (uˢ = μ·u₀ˢ + wˢ)"
            }
            return "Substrate Boundary Conditions (uˢ = μ·u₀ˢ + wˢ)"
        }()

        return VStack(alignment: .leading, spacing: 10) {
            if !vm.pfGeometry.enabled {
                customGeometryDisabledBanner
            }

            if vm.useElasticFoundation {
                GroupBox("Film Edge Constraint Mode") {
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("Film BCs", selection: $vm.pfGeometry.filmBCMode) {
                            ForEach(FilmBCMode2D.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)

                        let modeHint: String = switch vm.pfGeometry.filmBCMode {
                        case .freeEdges:
                            "Film edges are traction-free (Δu₀ = 0, wᶠ unconstrained). Load enters solely by interfacial shear k_s / k_I from the stretched substrate."
                            + (vm.pfUseOutOfPlane ? " Out-of-plane w_z remains free on film edges for natural lift-off." : "")
                        case .matchSubstrate:
                            "Film boundary nodes mirror the Substrate BCs below (uᶠ = uˢ on constrained edges)."
                            + (vm.pfUseOutOfPlane ? " Fix w_z follows each active rule." : "")
                        case .custom:
                            "Film uses independent rules with exact interfacial shear lifting (wᶠ - wˢ + μ·(u₀ᶠ - u₀ˢ)). Unconstrained film edges remain stress-free."
                        }
                        Text(modeHint)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                }
                .disabled(!vm.pfGeometry.enabled)
                .opacity(vm.pfGeometry.enabled ? 1.0 : 0.48)

                if vm.pfGeometry.filmBCMode == .custom {
                    Picker("BC Target", selection: $activeBCTarget) {
                        Text("Substrate (\(nSubActiveRules))").tag(StudioBCTarget.substrate)
                        Text("Film (\(nFilmActiveRules))").tag(StudioBCTarget.film)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .disabled(!vm.pfGeometry.enabled)
                    .opacity(vm.pfGeometry.enabled ? 1.0 : 0.48)
                }
            }

            GroupBox(groupTitle) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Quasi-static loading sweeps μ from μ_min to μ_max with boundary displacement u(X; μ) = μ·u₀(X) (press Return after editing). Set u₀ = L or R so μ equals engineering strain ε̄.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if !vm.pfGeometry.enabled {
                        Label(statusMessage, systemImage: "info.circle")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if activeTarget == .film {
                        let zeroFilmLabel = vm.pfGeometry.filmBCRules.enumerated().first { (idx, r) in
                            r.enabled && r.kind != .free && (idx >= buildResult.filmBCRuleMatchedCounts.count || buildResult.filmBCRuleMatchedCounts[idx] == 0)
                        }.map { (idx, r) in r.label.isEmpty ? "Rule \(idx + 1)" : r.label }
                        if let zf = zeroFilmLabel {
                            Label("Film rule '\(zf)' matched 0 nodes — widen its selector tolerance or box.", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if let warn = warningMsg {
                            Label(warn, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            let filmSummary = (filmConstrainedCount > 0)
                                ? "Film: \(filmConstrainedCount) constrained nodes · unconstrained film edges stay traction-free via shear-lag."
                                : "Film: 0 constrained nodes — all film edges are traction-free (shear-lag transfer from substrate)."
                            Label(filmSummary, systemImage: "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.purple)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Label(statusMessage, systemImage: statusIsWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(statusIsWarning ? Color.orange : Color.green)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: 6) {
                        Button("+ Add BC Rule") {
                            var list = rules(for: activeTarget)
                            list.append(
                                GeometryBCRule2D(selector: .left, kind: .fixed, u1Value: 0.0, u2Value: 0.0, label: activeTarget == .film ? "Film BC" : "New BC")
                            )
                            setRules(list, for: activeTarget)
                        }
                        Button("+ Radial Rim") {
                            let rNorm = (vm.pfGeometry.shape == .disk) ? vm.pfGeometry.diskRadius : 0.48
                            var list = rules(for: activeTarget)
                            list.append(
                                GeometryBCRule2D(
                                    selector: .circleBoundary,
                                    kind: .prescribedRadial,
                                    u1Value: rNorm * min(safeLx, safeLy),
                                    u2Value: 0.0,
                                    tol: 0.05,
                                    circleCx: 0.5,
                                    circleCy: 0.5,
                                    circleR: rNorm,
                                    label: activeTarget == .film ? "Film Radial Rim" : "Radial Rim"
                                )
                            )
                            setRules(list, for: activeTarget)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    ForEach(Array(activeRuleList.enumerated()), id: \.element.id) { idx, rule in
                        let ruleID = rule.id
                        let matched = (idx < activeMatchedCounts.count) ? activeMatchedCounts[idx] : 0
                        let titleText = rule.label.isEmpty ? "Rule \(idx + 1)" : rule.label
                        let badgeText: String = {
                            if !rule.enabled { return "Disabled" }
                            if rule.kind == .free { return "Free" }
                            if matched == 0 { return "0 nodes!" }
                            return "\(matched) \(matched == 1 ? "node" : "nodes")"
                        }()
                        let badgeColor: Color = {
                            if !rule.enabled || rule.kind == .free { return .secondary }
                            if matched == 0 { return .orange }
                            return (activeTarget == .film) ? .purple : .green
                        }()

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Toggle("", isOn: bcRuleBinding(target: activeTarget, id: ruleID, \.enabled, fallback: rule.enabled)).labelsHidden()
                                Text(titleText)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Spacer()
                                Text(badgeText)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(badgeColor)
                                Button(role: .destructive) {
                                    NSApp.keyWindow?.makeFirstResponder(nil)
                                    var list = rules(for: activeTarget)
                                    list.removeAll { $0.id == ruleID }
                                    setRules(list, for: activeTarget)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }

                            HStack(spacing: 6) {
                                Picker("Selector", selection: bcRuleBinding(target: activeTarget, id: ruleID, \.selector, fallback: rule.selector)) {
                                    ForEach(BoundarySideSelector.allCases) { s in
                                        Text(s.rawValue).tag(s)
                                    }
                                }
                                .labelsHidden()
                                .controlSize(.small)

                                Picker("Condition", selection: bcRuleBinding(target: activeTarget, id: ruleID, \.kind, fallback: rule.kind)) {
                                    ForEach(BoundaryConditionKind.allCases) { k in
                                        Text(k.rawValue).tag(k)
                                    }
                                }
                                .labelsHidden()
                                .controlSize(.small)
                            }

                            switch rule.kind {
                            case .fixed:
                                Text("Clamps u_x = 0, u_y = 0")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            case .prescribedDisp:
                                HStack(spacing: 6) {
                                    Text("u_x").font(.caption2).foregroundStyle(.secondary)
                                    TextField("", value: bcRuleBinding(target: activeTarget, id: ruleID, \.u1Value, fallback: rule.u1Value), formatter: GeoPOSIXFormatters.decimal).frame(width: 56)
                                    Text("u_y").font(.caption2).foregroundStyle(.secondary)
                                    TextField("", value: bcRuleBinding(target: activeTarget, id: ruleID, \.u2Value, fallback: rule.u2Value), formatter: GeoPOSIXFormatters.decimal).frame(width: 56)
                                }
                                .font(.system(.caption, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                            case .prescribedRadial:
                                let minL = min(safeLx, safeLy)
                                let refRNorm = (rule.selector == .circleBoundary) ? rule.circleR : ((vm.pfGeometry.shape == .disk) ? vm.pfGeometry.diskRadius : rule.circleR)
                                let physR = max(1e-6, refRNorm * minL)
                                let urOverR = rule.u1Value / physR
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text("u_r").font(.caption2).foregroundStyle(.secondary)
                                        TextField("", value: bcRuleBinding(target: activeTarget, id: ruleID, \.u1Value, fallback: rule.u1Value), formatter: GeoPOSIXFormatters.decimal).frame(width: 52)
                                        Text("u_θ").font(.caption2).foregroundStyle(.secondary)
                                        TextField("", value: bcRuleBinding(target: activeTarget, id: ruleID, \.u2Value, fallback: rule.u2Value), formatter: GeoPOSIXFormatters.decimal).frame(width: 52)
                                        Text("(+out / −in)").font(.caption2).foregroundStyle(.secondary)
                                    }
                                    HStack(spacing: 6) {
                                        Text(String(format: "R=%.3g · ε_r=%.3g·μ", physR, urOverR))
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                        Spacer(minLength: 4)
                                        if abs(rule.u1Value - physR) > 1e-4 * max(1.0, physR) {
                                            Button("Set u_r = R") {
                                                var list = rules(for: activeTarget)
                                                if let i = list.firstIndex(where: { $0.id == ruleID }) {
                                                    list[i].u1Value = physR
                                                    setRules(list, for: activeTarget)
                                                }
                                            }
                                            .controlSize(.mini)
                                            .buttonStyle(.bordered)
                                        }
                                    }
                                    if rule.selector != .circleBoundary {
                                        HStack(spacing: 4) {
                                            Text("Center (0–1)").font(.caption2).foregroundStyle(.secondary)
                                            Spacer(minLength: 4)
                                            Text("cx").font(.caption2).foregroundStyle(.secondary)
                                            TextField("", value: bcRuleBinding(target: activeTarget, id: ruleID, \.circleCx, fallback: rule.circleCx), formatter: GeoPOSIXFormatters.decimal).frame(width: 52)
                                            Text("cy").font(.caption2).foregroundStyle(.secondary)
                                            TextField("", value: bcRuleBinding(target: activeTarget, id: ruleID, \.circleCy, fallback: rule.circleCy), formatter: GeoPOSIXFormatters.decimal).frame(width: 52)
                                        }
                                    }
                                }
                                .font(.system(.caption, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                            case .rollerX:
                                HStack(spacing: 6) {
                                    Text("u_y").font(.caption2).foregroundStyle(.secondary)
                                    TextField("", value: bcRuleBinding(target: activeTarget, id: ruleID, \.u2Value, fallback: rule.u2Value), formatter: GeoPOSIXFormatters.decimal).frame(width: 56)
                                    Text("(u_x free)").font(.caption2).foregroundStyle(.secondary)
                                }
                                .font(.system(.caption, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                            case .rollerY:
                                HStack(spacing: 6) {
                                    Text("u_x").font(.caption2).foregroundStyle(.secondary)
                                    TextField("", value: bcRuleBinding(target: activeTarget, id: ruleID, \.u1Value, fallback: rule.u1Value), formatter: GeoPOSIXFormatters.decimal).frame(width: 56)
                                    Text("(u_y free)").font(.caption2).foregroundStyle(.secondary)
                                }
                                .font(.system(.caption, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                            case .free:
                                EmptyView()
                            }

                            if vm.pfUseOutOfPlane && rule.kind != .free
                                && (!vm.useElasticFoundation || vm.pfGeometry.filmBCMode == .matchSubstrate || (vm.pfGeometry.filmBCMode == .custom && activeTarget == .film)) {
                                Toggle("Fix w_z", isOn: bcRuleBinding(target: activeTarget, id: ruleID, \.fixWz, fallback: rule.fixWz))
                                    .font(.caption2)
                            }

                            if rule.selector == .box {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 4) {
                                        Text("x (0–1)").font(.caption2).foregroundStyle(.secondary).frame(width: 48, alignment: .leading)
                                        TextField("", value: bcRuleBinding(target: activeTarget, id: ruleID, \.boxXMin, fallback: rule.boxXMin), formatter: GeoPOSIXFormatters.decimal)
                                        Text("–").font(.caption2).foregroundStyle(.secondary)
                                        TextField("", value: bcRuleBinding(target: activeTarget, id: ruleID, \.boxXMax, fallback: rule.boxXMax), formatter: GeoPOSIXFormatters.decimal)
                                    }
                                    HStack(spacing: 4) {
                                        Text("y (0–1)").font(.caption2).foregroundStyle(.secondary).frame(width: 48, alignment: .leading)
                                        TextField("", value: bcRuleBinding(target: activeTarget, id: ruleID, \.boxYMin, fallback: rule.boxYMin), formatter: GeoPOSIXFormatters.decimal)
                                        Text("–").font(.caption2).foregroundStyle(.secondary)
                                        TextField("", value: bcRuleBinding(target: activeTarget, id: ruleID, \.boxYMax, fallback: rule.boxYMax), formatter: GeoPOSIXFormatters.decimal)
                                    }
                                }
                                .font(.system(.caption2, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                            } else if rule.selector == .circleBoundary {
                                HStack(spacing: 4) {
                                    Text("cx").font(.caption2).foregroundStyle(.secondary)
                                    TextField("", value: bcRuleBinding(target: activeTarget, id: ruleID, \.circleCx, fallback: rule.circleCx), formatter: GeoPOSIXFormatters.decimal)
                                    Text("cy").font(.caption2).foregroundStyle(.secondary)
                                    TextField("", value: bcRuleBinding(target: activeTarget, id: ruleID, \.circleCy, fallback: rule.circleCy), formatter: GeoPOSIXFormatters.decimal)
                                    Text("r").font(.caption2).foregroundStyle(.secondary)
                                    TextField("", value: bcRuleBinding(target: activeTarget, id: ruleID, \.circleR, fallback: rule.circleR), formatter: GeoPOSIXFormatters.decimal)
                                }
                                .font(.system(.caption2, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                            }
                        }
                        .padding(6)
                        .opacity(rule.enabled ? 1.0 : 0.55)
                        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(6)
            }
            .disabled(!vm.pfGeometry.enabled)
            .opacity(vm.pfGeometry.enabled ? 1.0 : 0.48)
        }
    }

    // MARK: - Footer

    private func footerBar(previewData: GeometryStudioPreviewData) -> some View {
        let stats = bcReadinessStats(previewData: previewData)
        let zeroRules = zeroMatchedBCRuleLabels(buildResult: previewData.buildResult)
        let missingLoadWarning = readinessWarningMessage(stats: stats, zeroRules: zeroRules)
            .map { "Warning: \($0)" }

        return HStack {
            if let warn = missingLoadWarning {
                Label(warn, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                let polyNote = vm.pfUsePolycrystal ? " · \(vm.pfPolycrystalGrainCount) grains" : ""
                let jitNote = vm.pfUseMeshJitter ? String(format: " · %.0f%% random mesh", max(0.05, vm.pfMeshJitter) * 100.0) : ""
                Text(vm.pfGeometry.enabled
                     ? "Custom geometry active (harmonic lifting u₀)\(polyNote)\(jitNote)."
                     : "Rectangular mesh active (X₁/X₂ edge BCs)\(polyNote)\(jitNote).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Reset to Plate w/ Hole") {
                NSApp.keyWindow?.makeFirstResponder(nil)
                let prevTopo = effectiveTopology
                let prevRatio = vm.pfGeometry.enabled ? vm.pfGeometry.triRefinementRatio : vm.pfTriRefinementRatio
                var next = MacroscopicGeometryConfig2D.preset(.plateWithHole, lx: safeLx, ly: safeLy, enabled: vm.pfGeometry.enabled)
                next.elementTopology = prevTopo
                next.triRefinementRatio = prevRatio
                vm.pfGeometry = next
                vm.pfElementTopology = prevTopo
                vm.pfTriRefinementRatio = prevRatio
            }
            .buttonStyle(.bordered)
            Button("Done") {
                dismissSheet()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

private struct LabeledSliderRow: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .leading)
            Slider(value: $value, in: range)
            Text(String(format: "%.2f", value))
                .font(.system(.caption2, design: .monospaced))
                .frame(width: 34, alignment: .trailing)
        }
    }
}
