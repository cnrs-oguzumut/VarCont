import SwiftUI
import AppKit
import MetalKit
import simd
import VarContCore

// MARK: - Scientific Colormaps (256-entry GPU RGBA8 LUT, adapted from MTM LatticeLauncher)

public enum MeshColormap: String, CaseIterable, Identifiable, Sendable, Codable {
    case coolwarm = "Cool–Warm"
    case viridis = "Viridis"
    case plasma = "Plasma"
    case inferno = "Inferno"
    case turbo = "Turbo"
    case grayscale = "Grayscale"
    case cyclic = "Cyclic"

    public var id: String { rawValue }
    public var isCyclic: Bool { self == .cyclic }

    private var stops: [(Float, UInt32)] {
        switch self {
        case .coolwarm:
            return [(0, 0x3B4CC0), (0.25, 0x7B9FF9), (0.5, 0xDDDDDD), (0.75, 0xF49A7B), (1, 0xB40426)]
        case .viridis:
            return [(0, 0x440154), (0.1, 0x482475), (0.2, 0x414487), (0.3, 0x355F8D), (0.4, 0x2A788E),
                    (0.5, 0x21918C), (0.6, 0x22A884), (0.7, 0x44BF70), (0.8, 0x7AD151), (0.9, 0xBDDF26), (1, 0xFDE725)]
        case .plasma:
            return [(0, 0x0D0887), (0.1, 0x41049D), (0.2, 0x6A00A8), (0.3, 0x8F0DA4), (0.4, 0xB12A90),
                    (0.5, 0xCC4778), (0.6, 0xE16462), (0.7, 0xF2844B), (0.8, 0xFCA636), (0.9, 0xFCCE25), (1, 0xF0F921)]
        case .inferno:
            return [(0, 0x000004), (0.1, 0x160B39), (0.2, 0x420A68), (0.3, 0x6A176E), (0.4, 0x932667),
                    (0.5, 0xBC3754), (0.6, 0xDD513A), (0.7, 0xF37819), (0.8, 0xFCA50A), (0.9, 0xF6D746), (1, 0xFCFFA4)]
        case .turbo:
            return [(0, 0x30123B), (0.13, 0x4662D7), (0.25, 0x36AAF9), (0.38, 0x1AE4B6), (0.5, 0x72FE5E),
                    (0.63, 0xC8EF34), (0.75, 0xFABA39), (0.88, 0xF66B19), (1, 0x7A0403)]
        case .grayscale:
            return [(0, 0x000000), (1, 0xFFFFFF)]
        case .cyclic:
            return [(0, 0xD8473C), (1.0 / 6, 0xE3B23C), (2.0 / 6, 0x5DB84E), (3.0 / 6, 0x3AB7C4),
                    (4.0 / 6, 0x4A66D8), (5.0 / 6, 0xB04FC6), (1, 0xD8473C)]
        }
    }

    private static func rgb(_ hex: UInt32) -> SIMD3<Float> {
        SIMD3(Float((hex >> 16) & 0xFF), Float((hex >> 8) & 0xFF), Float(hex & 0xFF)) / 255
    }

    public func sample(_ t: Float) -> SIMD3<Float> {
        let u = min(1, max(0, t.isFinite ? t : 0))
        let s = stops
        for k in 1..<s.count where u <= s[k].0 {
            let (t0, c0) = s[k - 1], (t1, c1) = s[k]
            let f = (u - t0) / max(1e-6, t1 - t0)
            return MeshColormap.rgb(c0) * (1 - f) + MeshColormap.rgb(c1) * f
        }
        return MeshColormap.rgb(s.last!.1)
    }

    func lut() -> [UInt8] {
        var out = [UInt8](repeating: 255, count: 256 * 4)
        for i in 0..<256 {
            let c = sample(Float(i) / 255)
            out[4 * i] = UInt8(min(255, max(0, c.x * 255)))
            out[4 * i + 1] = UInt8(min(255, max(0, c.y * 255)))
            out[4 * i + 2] = UInt8(min(255, max(0, c.z * 255)))
        }
        return out
    }

    public func gradientColors(_ n: Int = 16) -> [Color] {
        (0...n).map { i in
            let c = sample(Float(i) / Float(n))
            return Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z))
        }
    }
}

// MARK: - GPU Geometry, Values, Quiver & Appearance Models

public struct MeshGeometry: Sendable {
    public let id: String
    public var triPositions: [SIMD2<Float>]
    public var edgePositions: [SIMD2<Float>]
    public var outlineSegments: [SIMD2<Float>]
    public var grainBoundarySegments: [SIMD2<Float>]
    public var overlayOutlineSegments: [SIMD2<Float>]
    public let bounds: (min: SIMD2<Float>, max: SIMD2<Float>)

    public var triangleCount: Int { triPositions.count / 3 }

    public init(
        id: String,
        triPositions: [SIMD2<Float>],
        edgePositions: [SIMD2<Float>],
        outlineSegments: [SIMD2<Float>],
        grainBoundarySegments: [SIMD2<Float>] = [],
        overlayOutlineSegments: [SIMD2<Float>] = []
    ) {
        self.id = id
        self.triPositions = triPositions
        self.edgePositions = edgePositions
        self.outlineSegments = outlineSegments
        self.grainBoundarySegments = grainBoundarySegments
        self.overlayOutlineSegments = overlayOutlineSegments

        let all = triPositions.isEmpty ? outlineSegments : triPositions
        if var lo = all.first {
            var hi = lo
            for p in all { lo = simd_min(lo, p); hi = simd_max(hi, p) }
            for p in outlineSegments { lo = simd_min(lo, p); hi = simd_max(hi, p) }
            for p in overlayOutlineSegments { lo = simd_min(lo, p); hi = simd_max(hi, p) }
            self.bounds = (lo, hi)
        } else {
            self.bounds = (.zero, SIMD2(1, 1))
        }
    }
}

public struct MeshValues: Sendable {
    public let version: Int
    public let perVertex: [Float]
    public let alphaOverlay: [Float]?

    public init(version: Int, perVertex: [Float], alphaOverlay: [Float]? = nil) {
        self.version = version
        self.perVertex = perVertex
        self.alphaOverlay = alphaOverlay
    }
}

public struct MeshQuiver: Sendable {
    public let version: Int
    public let arrowCount: Int
    public let maxMagnitude: Double
    public let haloTriangles: [SIMD2<Float>]
    public let arrowTriangles: [SIMD2<Float>]
    public var arrowColor: SIMD4<Float>
    public var haloColor: SIMD4<Float>

    public init(
        version: Int,
        arrowCount: Int,
        maxMagnitude: Double = 0.0,
        haloTriangles: [SIMD2<Float>],
        arrowTriangles: [SIMD2<Float>],
        arrowColor: SIMD4<Float> = SIMD4(0.99, 0.99, 1.0, 0.94),
        haloColor: SIMD4<Float> = SIMD4(0.02, 0.04, 0.09, 0.78)
    ) {
        self.version = version
        self.arrowCount = arrowCount
        self.maxMagnitude = maxMagnitude
        self.haloTriangles = haloTriangles
        self.arrowTriangles = arrowTriangles
        self.arrowColor = arrowColor
        self.haloColor = haloColor
    }
}

/// GPU overlay buffers for 2D crack-network medial-axis skeleton and junction/tip markers.
public struct MeshTopologyOverlay: Sendable {
    public var version: Int
    public var skeletonLines: [SIMD2<Float>]
    public var skeletonDisp: [SIMD2<Float>]
    public var tipTriangles: [SIMD2<Float>]
    public var tipDisp: [SIMD2<Float>]
    public var tJunctionTriangles: [SIMD2<Float>]
    public var tJunctionDisp: [SIMD2<Float>]
    public var yJunctionTriangles: [SIMD2<Float>]
    public var yJunctionDisp: [SIMD2<Float>]
    public var xJunctionTriangles: [SIMD2<Float>]
    public var xJunctionDisp: [SIMD2<Float>]

    public init(
        version: Int,
        skeletonLines: [SIMD2<Float>],
        skeletonDisp: [SIMD2<Float>] = [],
        tipTriangles: [SIMD2<Float>],
        tipDisp: [SIMD2<Float>] = [],
        tJunctionTriangles: [SIMD2<Float>],
        tJunctionDisp: [SIMD2<Float>] = [],
        yJunctionTriangles: [SIMD2<Float>],
        yJunctionDisp: [SIMD2<Float>] = [],
        xJunctionTriangles: [SIMD2<Float>],
        xJunctionDisp: [SIMD2<Float>] = []
    ) {
        self.version = version
        self.skeletonLines = skeletonLines
        self.skeletonDisp = skeletonDisp
        self.tipTriangles = tipTriangles
        self.tipDisp = tipDisp
        self.tJunctionTriangles = tJunctionTriangles
        self.tJunctionDisp = tJunctionDisp
        self.yJunctionTriangles = yJunctionTriangles
        self.yJunctionDisp = yJunctionDisp
        self.xJunctionTriangles = xJunctionTriangles
        self.xJunctionDisp = xJunctionDisp
    }
}

public struct MeshAppearance: Equatable, Sendable {
    public var colormap: MeshColormap = .viridis
    public var rangeMin: Float = 0
    public var rangeMax: Float = 1
    public var showFill = true
    public var showEdges = true
    public var showOutline = true
    public var showArrows = false
    public var showGrainBoundaries = true
    public var showCrackOverlay = true
    public var deformScale: Float = 0.0
    public var solidFill = SIMD4<Float>(0.31, 0.55, 0.85, 0.30)
    public var edgeColor = SIMD4<Float>(1.0, 1.0, 1.0, 0.22)
    public var grainBoundaryColor = SIMD4<Float>(0.05, 0.07, 0.11, 0.84)
    public var outlineColor = SIMD4<Float>(0.45, 0.78, 1.0, 0.92)
    public var overlayOutlineColor = SIMD4<Float>(1.0, 0.90, 0.25, 0.96)
    public var background = SIMD4<Float>(0.055, 0.072, 0.106, 1.0)

    public init() {}
}

/// Optional per-vertex 2D displacements `(u1, u2)` uploaded separately from reference `MeshGeometry`
/// so dragging the deformation amplification slider updates only a GPU uniform with zero buffer/camera thrashing.
public struct MeshDisplacements: Sendable {
    public var version: Int
    public var triDisplacements: [SIMD2<Float>]
    public var edgeDisplacements: [SIMD2<Float>]
    public var outlineDisplacements: [SIMD2<Float>]
    public var grainBoundaryDisplacements: [SIMD2<Float>]
    public var overlayOutlineDisplacements: [SIMD2<Float>]

    public init(
        version: Int,
        triDisplacements: [SIMD2<Float>],
        edgeDisplacements: [SIMD2<Float>],
        outlineDisplacements: [SIMD2<Float>],
        grainBoundaryDisplacements: [SIMD2<Float>] = [],
        overlayOutlineDisplacements: [SIMD2<Float>] = []
    ) {
        self.version = version
        self.triDisplacements = triDisplacements
        self.edgeDisplacements = edgeDisplacements
        self.outlineDisplacements = outlineDisplacements
        self.grainBoundaryDisplacements = grainBoundaryDisplacements
        self.overlayOutlineDisplacements = overlayOutlineDisplacements
    }
}

// MARK: - Selectable 2D Field Modes (Scalar & Vectorial Phase-Field Fracture)

public enum Field2DDisplayMode: String, CaseIterable, Identifiable, Sendable, Codable {
    // Stage 1: 2D Scalar Elasticity
    case gradNorm = "|∇u| (Strain Mag)"
    case gx = "gₓ = u_{,1}"
    case gy = "gᵧ = u_{,2}"
    case perturbationW = "Perturbation w"
    case totalU = "Displacement u"
    case ellipticity = "Ellipticity λ_min"

    // Stage 2: 2D Vectorial Phase-Field Fracture
    case damageAlpha = "α (Damage Phase Field)"
    case vonMises = "σ_eq (Von Mises Stress)"
    case psiPlus = "ψ⁺ (Tensile Energy)"
    case dispMag = "|w| (Fluct. Disp)"
    case dispU1 = "u₁ (X₁ Displacement)"
    case dispU2 = "u₂ (X₂ Displacement)"
    case toughnessGc = "G_c (Toughness Field)"
    case grainOrientation = "φ(X) (Polycrystal Grains)"
    case grainModulus = "M_g (Grain Biaxial Modulus)"
    case substrateSlip = "p_s (Substrate Slip)"
    case substratePlasticStrain = "p_sub (Sub. Plastic Strain)"
    case substrateVonMises = "σ_sub (Sub. Von Mises)"
    case bucklingWz = "w_z (Out-of-Plane Buckling)"
    case minPrincipalStress = "σ_min (Compressive Zone)"
    case conicMode = "δα* (Critical Mode)"
    case escapeEigenmode = "β⁽¹⁾ (Pre-Escape Mode)"
    case fragmentID = "Fragments (Intact Islands)"

    public var id: String { rawValue }

    public static func modes(for snap: FieldSnapshot2D) -> [Field2DDisplayMode] {
        if snap.isPhaseField {
            var list: [Field2DDisplayMode] = [.damageAlpha, .fragmentID, .vonMises, .psiPlus, .dispMag, .dispU1, .dispU2]
            if snap.gcField != nil {
                list.append(.toughnessGc)
            }
            if snap.grainOrientation != nil {
                list.append(.grainOrientation)
            }
            if snap.grainModulus != nil {
                list.append(.grainModulus)
            }
            if snap.substrateSlip != nil {
                list.append(.substrateSlip)
            }
            if snap.substratePlasticStrain != nil {
                list.append(.substratePlasticStrain)
            }
            if snap.substrateVonMises != nil {
                list.append(.substrateVonMises)
            }
            if snap.wz != nil {
                list.append(.bucklingWz)
            }
            if snap.minPrincipalStress != nil {
                list.append(.minPrincipalStress)
            }
            if snap.conicMode != nil {
                list.append(.conicMode)
            }
            if snap.escapeEigenmode != nil {
                list.append(.escapeEigenmode)
            }
            return list
        }
        return [.gradNorm, .gx, .gy, .perturbationW, .totalU, .ellipticity]
    }

    public var shortLabel: String {
        switch self {
        case .gradNorm: return "|∇u|"
        case .gx: return "gₓ"
        case .gy: return "gᵧ"
        case .perturbationW: return "w"
        case .totalU: return "u"
        case .ellipticity: return "λ_min(∇²f)"
        case .damageAlpha: return "α"
        case .vonMises: return "σ_eq"
        case .psiPlus: return "ψ⁺"
        case .dispMag: return "|w|"
        case .dispU1: return "u₁"
        case .dispU2: return "u₂"
        case .toughnessGc: return "G_c"
        case .grainOrientation: return "φ_g"
        case .grainModulus: return "M_g"
        case .substrateSlip: return "p_s"
        case .substratePlasticStrain: return "p_sub"
        case .substrateVonMises: return "σ_sub"
        case .bucklingWz: return "w_z"
        case .minPrincipalStress: return "σ_min"
        case .conicMode: return "β⁽¹⁾/δα*"
        case .escapeEigenmode: return "β⁽¹⁾*"
        case .fragmentID: return "Frag ID"
        }
    }

    /// Snapshot-aware display menu label (keeps `rawValue` stable for Codable `.vc` archives).
    public func menuLabel(for snap: FieldSnapshot2D) -> String {
        if self == .grainOrientation && snap.grainOrientationMode == .random3D {
            return "θ_Z(X) (Polycrystal Grains)"
        }
        if self == .conicMode {
            return "β⁽¹⁾ / δα* (Stability Mode)"
        }
        return rawValue
    }

    /// Snapshot-aware colorbar/HUD symbol (`θ_Z (°)` in 3D random mode, `φ_g (°)` in 2D fiber mode).
    public func shortLabel(for snap: FieldSnapshot2D) -> String {
        if self == .grainOrientation {
            return snap.grainOrientationMode == .random3D ? "θ_Z (°)" : "φ_g (°)"
        }
        if self == .conicMode, let cm = snap.conicMode {
            let hasNeg = cm.contains { $0 < -1e-4 }
            return hasNeg ? "β⁽¹⁾" : "δα*"
        }
        return shortLabel
    }

    /// Snapshot-aware default colormap (`turbo` for 3D `[0, 54.7°]` tilt, `cyclic` for 2D `[0, 90°)` fiber azimuth).
    public func defaultColormap(for snap: FieldSnapshot2D) -> MeshColormap {
        if self == .grainOrientation {
            return snap.grainOrientationMode == .random3D ? .turbo : .cyclic
        }
        return defaultColormap
    }

    public var defaultColormap: MeshColormap {
        switch self {
        case .gradNorm, .vonMises, .dispMag, .toughnessGc, .grainModulus, .substrateVonMises: return .viridis
        case .grainOrientation: return .cyclic
        case .substrateSlip, .substratePlasticStrain: return .plasma
        case .damageAlpha, .psiPlus, .conicMode: return .inferno
        case .fragmentID: return .turbo
        case .gx, .gy, .perturbationW, .totalU, .ellipticity, .dispU1, .dispU2, .bucklingWz, .minPrincipalStress, .escapeEigenmode: return .coolwarm
        }
    }

    public var prefersSymmetricRange: Bool {
        switch self {
        case .gy, .perturbationW, .ellipticity, .dispU1, .dispU2, .bucklingWz, .minPrincipalStress, .escapeEigenmode: return true
        default: return false
        }
    }

    public var fixedUnitRange: Bool {
        self == .damageAlpha
    }

    public func values(from snap: FieldSnapshot2D) -> [Double] {
        switch self {
        case .gradNorm: return snap.gradNorm
        case .gx: return snap.gx
        case .gy: return snap.gy
        case .perturbationW: return snap.w
        case .totalU: return snap.u
        case .ellipticity: return snap.minEllipticity
        case .damageAlpha: return snap.alpha ?? snap.w
        case .vonMises: return snap.vonMises ?? snap.gradNorm
        case .psiPlus: return snap.psiPlus ?? snap.gradNorm
        case .dispMag: return snap.w
        case .dispU1: return snap.u1 ?? snap.gx
        case .dispU2: return snap.u2 ?? snap.gy
        case .toughnessGc: return snap.gcField ?? snap.w
        case .grainOrientation: return snap.grainOrientation ?? snap.w
        case .grainModulus: return snap.grainModulus ?? snap.w
        case .substrateSlip: return snap.substrateSlip ?? snap.w
        case .substratePlasticStrain: return snap.substratePlasticStrain ?? snap.w
        case .substrateVonMises: return snap.substrateVonMises ?? snap.w
        case .bucklingWz: return snap.wz ?? snap.w
        case .minPrincipalStress: return snap.minPrincipalStress ?? snap.w
        case .conicMode: return snap.conicMode ?? snap.w
        case .escapeEigenmode: return snap.escapeEigenmode ?? snap.w
        case .fragmentID: return snap.alpha ?? snap.w
        }
    }
}

// MARK: - Fast Builder: FieldSnapshot2D -> Metal Geometry, Values & Quiver

public struct QuadSpatialIndex: Sendable {
    public let xMin: Double
    public let yMin: Double
    public let invCellW: Double
    public let invCellH: Double
    public let nxBins: Int
    public let nyBins: Int
    public let bins: [[Int]]
    public let deformScale: Double

    public init?(snap: FieldSnapshot2D, deformScale: Double) {
        guard snap.isUnstructured,
              let vX = snap.vertexX,
              let vY = snap.vertexY else { return nil }
        let triOpt = snap.triIndices
        let quadOpt = snap.quadIndices
        let isTri = (triOpt != nil)
        let nE: Int
        if let tris = triOpt {
            nE = tris.count / 3
        } else if let quads = quadOpt {
            nE = quads.count / 4
        } else {
            return nil
        }
        let nV = min(vX.count, vY.count)
        let minVerts = isTri ? 3 : 4
        guard nE > 0, nV >= minVerts else { return nil }
        let u1 = snap.u1
        let u2 = snap.u2
        let hasDisp = (deformScale != 0.0 && snap.isPhaseField && u1 != nil && u2 != nil && u1!.count >= nV && u2!.count >= nV)
        var minX = Double.infinity, maxX = -Double.infinity
        var minY = Double.infinity, maxY = -Double.infinity
        for i in 0..<nV {
            let x = vX[i] + (hasDisp ? deformScale * u1![i] : 0.0)
            let y = vY[i] + (hasDisp ? deformScale * u2![i] : 0.0)
            guard x.isFinite && y.isFinite else { continue }
            if x < minX { minX = x }
            if x > maxX { maxX = x }
            if y < minY { minY = y }
            if y > maxY { maxY = y }
        }
        guard minX.isFinite, maxX.isFinite, minY.isFinite, maxY.isFinite else { return nil }
        let padX = max(1e-6, 1e-4 * (maxX - minX))
        let padY = max(1e-6, 1e-4 * (maxY - minY))
        self.xMin = minX - padX
        self.yMin = minY - padY
        let nxB = 32
        let nyB = 32
        self.nxBins = nxB
        self.nyBins = nyB
        self.invCellW = Double(nxB) / max(1e-12, (maxX + padX) - self.xMin)
        self.invCellH = Double(nyB) / max(1e-12, (maxY + padY) - self.yMin)
        self.deformScale = deformScale
        var tempBins = [[Int]](repeating: [], count: nxB * nyB)
        let npe = isTri ? 3 : 4
        let idxArr = isTri ? triOpt! : quadOpt!
        for e in 0..<nE {
            let base = npe * e
            var qMinX = Double.infinity, qMaxX = -Double.infinity
            var qMinY = Double.infinity, qMaxY = -Double.infinity
            for c in 0..<npe {
                let nd = Int(idxArr[base + c])
                guard nd >= 0 && nd < nV else { continue }
                let x = vX[nd] + (hasDisp ? deformScale * u1![nd] : 0.0)
                let y = vY[nd] + (hasDisp ? deformScale * u2![nd] : 0.0)
                guard x.isFinite && y.isFinite else { continue }
                if x < qMinX { qMinX = x }
                if x > qMaxX { qMaxX = x }
                if y < qMinY { qMinY = y }
                if y > qMaxY { qMaxY = y }
            }
            guard qMinX.isFinite && qMaxX.isFinite && qMinY.isFinite && qMaxY.isFinite else { continue }
            let ix0 = max(0, min(nxB - 1, Int(floor((qMinX - self.xMin) * invCellW))))
            let ix1 = max(0, min(nxB - 1, Int(floor((qMaxX - self.xMin) * invCellW))))
            let iy0 = max(0, min(nyB - 1, Int(floor((qMinY - self.yMin) * invCellH))))
            let iy1 = max(0, min(nyB - 1, Int(floor((qMaxY - self.yMin) * invCellH))))
            for by in iy0...iy1 {
                let row = by * nxB
                for bx in ix0...ix1 {
                    tempBins[row + bx].append(e)
                }
            }
        }
        self.bins = tempBins
    }

    public func sample(snap: FieldSnapshot2D, field: [Double], at world: SIMD2<Float>) -> Double? {
        guard let vX = snap.vertexX, let vY = snap.vertexY else { return nil }
        let triOpt = snap.triIndices
        let quadOpt = snap.quadIndices
        let nE: Int
        if let tris = triOpt {
            nE = tris.count / 3
        } else if let quads = quadOpt {
            nE = quads.count / 4
        } else {
            return nil
        }
        let nV = min(vX.count, vY.count)
        let isCellCentered = (field.count == nE)
        guard isCellCentered || field.count >= nV else { return nil }
        let px = Double(world.x)
        let py = Double(world.y)
        guard px.isFinite && py.isFinite else { return nil }
        let fx = (px - xMin) * invCellW
        let fy = (py - yMin) * invCellH
        guard fx >= 0.0 && fx < Double(nxBins) && fy >= 0.0 && fy < Double(nyBins) else { return nil }
        let ix = Int(fx)
        let iy = Int(fy)
        let u1 = snap.u1
        let u2 = snap.u2
        let hasDisp = (deformScale != 0.0 && snap.isPhaseField && u1 != nil && u2 != nil && u1!.count >= nV && u2!.count >= nV)
        @inline(__always) func baryHit(
            _ x0: Double, _ y0: Double, _ f0: Double,
            _ x1: Double, _ y1: Double, _ f1: Double,
            _ x2: Double, _ y2: Double, _ f2: Double
        ) -> Double? {
            let d = (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2)
            guard abs(d) > 1e-18 else { return nil }
            let l0 = ((y1 - y2) * (px - x2) + (x2 - x1) * (py - y2)) / d
            let l1 = ((y2 - y0) * (px - x2) + (x0 - x2) * (py - y2)) / d
            let l2 = 1.0 - l0 - l1
            if l0 >= -1e-4 && l1 >= -1e-4 && l2 >= -1e-4 {
                return l0 * f0 + l1 * f1 + l2 * f2
            }
            return nil
        }
        if let tris = triOpt {
            for e in bins[iy * nxBins + ix] {
                let base = 3 * e
                let i0 = Int(tris[base]), i1 = Int(tris[base + 1]), i2 = Int(tris[base + 2])
                guard i0 >= 0 && i0 < nV && i1 >= 0 && i1 < nV && i2 >= 0 && i2 < nV else { continue }
                let x0 = vX[i0] + (hasDisp ? deformScale * u1![i0] : 0.0)
                let y0 = vY[i0] + (hasDisp ? deformScale * u2![i0] : 0.0)
                let x1 = vX[i1] + (hasDisp ? deformScale * u1![i1] : 0.0)
                let y1 = vY[i1] + (hasDisp ? deformScale * u2![i1] : 0.0)
                let x2 = vX[i2] + (hasDisp ? deformScale * u1![i2] : 0.0)
                let y2 = vY[i2] + (hasDisp ? deformScale * u2![i2] : 0.0)
                guard px >= min(x0, min(x1, x2)) - 1e-9 && px <= max(x0, max(x1, x2)) + 1e-9 &&
                      py >= min(y0, min(y1, y2)) - 1e-9 && py <= max(y0, max(y1, y2)) + 1e-9 else { continue }
                let f0 = isCellCentered ? field[e] : field[i0]
                let f1 = isCellCentered ? field[e] : field[i1]
                let f2 = isCellCentered ? field[e] : field[i2]
                if let hit = baryHit(x0, y0, f0, x1, y1, f1, x2, y2, f2) { return hit }
            }
            return nil
        }
        guard let quads = quadOpt else { return nil }
        for e in bins[iy * nxBins + ix] {
            let base = 4 * e
            let i0 = Int(quads[base]), i1 = Int(quads[base + 1]), i2 = Int(quads[base + 2]), i3 = Int(quads[base + 3])
            guard i0 >= 0 && i0 < nV && i1 >= 0 && i1 < nV && i2 >= 0 && i2 < nV && i3 >= 0 && i3 < nV else { continue }
            let x0 = vX[i0] + (hasDisp ? deformScale * u1![i0] : 0.0)
            let y0 = vY[i0] + (hasDisp ? deformScale * u2![i0] : 0.0)
            let x1 = vX[i1] + (hasDisp ? deformScale * u1![i1] : 0.0)
            let y1 = vY[i1] + (hasDisp ? deformScale * u2![i1] : 0.0)
            let x2 = vX[i2] + (hasDisp ? deformScale * u1![i2] : 0.0)
            let y2 = vY[i2] + (hasDisp ? deformScale * u2![i2] : 0.0)
            let x3 = vX[i3] + (hasDisp ? deformScale * u1![i3] : 0.0)
            let y3 = vY[i3] + (hasDisp ? deformScale * u2![i3] : 0.0)
            guard px >= min(min(x0, x1), min(x2, x3)) - 1e-9 && px <= max(max(x0, x1), max(x2, x3)) + 1e-9 &&
                  py >= min(min(y0, y1), min(y2, y3)) - 1e-9 && py <= max(max(y0, y1), max(y2, y3)) + 1e-9 else { continue }
            let f0 = isCellCentered ? field[e] : field[i0]
            let f1 = isCellCentered ? field[e] : field[i1]
            let f2 = isCellCentered ? field[e] : field[i2]
            let f3 = isCellCentered ? field[e] : field[i3]
            if let hit = baryHit(x0, y0, f0, x1, y1, f1, x2, y2, f2) { return hit }
            if let hit = baryHit(x0, y0, f0, x2, y2, f2, x3, y3, f3) { return hit }
        }
        return nil
    }
}

public enum Field2DMeshBuilder {

    public static func geometryID(for snap: FieldSnapshot2D) -> String {
        "\(snap.isPhaseField ? "pf" : "sc")_\(snap.nx)x\(snap.ny)e\(snap.elementCount)s\(snap.subdivisions)_\(snap.xMin)_\(snap.yMin)_\(snap.lx)_\(snap.ly)_\(snap.meshGeometryTag)"
    }

    public static func geometryID(for snap: FieldSnapshot2D, filmOutlineSource: FieldSnapshot2D?) -> String {
        geometryID(for: snap) + (filmOutlineSource.map { "_ov_" + geometryID(for: $0) } ?? "")
    }

    public static func displaySnapshot(for snap: FieldSnapshot2D, mode: Field2DDisplayMode) -> FieldSnapshot2D {
        guard (mode == .substratePlasticStrain || mode == .substrateVonMises),
              let ov = snap.substrateOverlay else { return snap }
        let nV = min(ov.vertexX.count, ov.vertexY.count)
        let isTriOv = (ov.triIndices != nil)
        let nE = max(1, ov.elementCount)
        let approxN = max(2, Int(Double(nE).squareRoot().rounded()))
        let zeros = [Double](repeating: 0.0, count: nV)
        var gn = [Double](repeating: 0.0, count: nV)
        var maxU1 = 0.0, maxU2 = 0.0
        for i in 0..<nV {
            let w1v = i < ov.w1.count ? ov.w1[i] : 0.0
            let w2v = i < ov.w2.count ? ov.w2[i] : 0.0
            gn[i] = hypot(w1v, w2v)
            if i < ov.u1.count { maxU1 = max(maxU1, abs(ov.u1[i])) }
            if i < ov.u2.count { maxU2 = max(maxU2, abs(ov.u2[i])) }
        }
        return FieldSnapshot2D(
            nx: approxN, ny: approxN, subdivisions: 1,
            lx: ov.lx, ly: ov.ly,
            xs: [ov.xMin, ov.xMin + ov.lx],
            ys: [ov.yMin, ov.yMin + ov.ly],
            w: zeros, u: zeros,
            gx: ov.w1, gy: ov.w2, gradNorm: gn, minEllipticity: zeros,
            u1: ov.u1, u2: ov.u2, w1: ov.w1, w2: ov.w2,
            alpha: zeros,
            substratePlasticStrain: ov.plasticStrain,
            substrateVonMises: ov.vonMises,
            vertexX: ov.vertexX,
            vertexY: ov.vertexY,
            quadIndices: isTriOv ? nil : ov.quadIndices,
            triIndices: ov.triIndices,
            boundaryEdges: ov.boundaryEdges,
            xMin: ov.xMin,
            yMin: ov.yMin,
            substrateOverlay: nil,
            maxAbsU1: maxU1,
            maxAbsU2: maxU2,
            maxAbsWz: 0.0,
            meshKindLabel: isTriOv ? "C⁰ P1 Tri Substrate" : "C⁰ Q1 Substrate",
            meshGeometryTag: "\(snap.meshGeometryTag)_subov"
        )
    }

    private static func buildFilmOutlineOverlayPositions(from src: FieldSnapshot2D?) -> [SIMD2<Float>] {
        guard let src else { return [] }
        if let vX = src.vertexX, let vY = src.vertexY, let bEdges = src.boundaryEdges {
            let nV = min(vX.count, vY.count)
            var segs: [SIMD2<Float>] = []
            segs.reserveCapacity(bEdges.count)
            var i = 0
            while i + 1 < bEdges.count {
                let a = Int(bEdges[i]), b = Int(bEdges[i + 1])
                if a >= 0 && a < nV && b >= 0 && b < nV {
                    segs.append(SIMD2<Float>(Float(vX[a]), Float(vY[a])))
                    segs.append(SIMD2<Float>(Float(vX[b]), Float(vY[b])))
                }
                i += 2
            }
            return segs
        }
        let gnx = src.gridNx, gny = src.gridNy
        guard gnx >= 2, gny >= 2 else { return [] }
        let vX = src.vertexX, vY = src.vertexY
        let hasExp = (vX != nil && vY != nil && vX!.count >= gnx * gny && vY!.count >= gnx * gny)
        @inline(__always) func p(_ ix: Int, _ iy: Int) -> SIMD2<Float> {
            if hasExp {
                let idx = iy * gnx + ix
                return SIMD2<Float>(Float(vX![idx]), Float(vY![idx]))
            }
            return SIMD2<Float>(Float(src.xs[ix]), Float(src.ys[iy]))
        }
        var out: [SIMD2<Float>] = []
        for ix in 0..<(gnx - 1) {
            out.append(p(ix, 0)); out.append(p(ix + 1, 0))
            out.append(p(ix, gny - 1)); out.append(p(ix + 1, gny - 1))
        }
        for iy in 0..<(gny - 1) {
            out.append(p(0, iy)); out.append(p(0, iy + 1))
            out.append(p(gnx - 1, iy)); out.append(p(gnx - 1, iy + 1))
        }
        return out
    }

    private static func buildFilmOutlineOverlayDisplacements(from src: FieldSnapshot2D?) -> [SIMD2<Float>] {
        guard let src, src.isPhaseField, let u1 = src.u1, let u2 = src.u2 else { return [] }
        if let bEdges = src.boundaryEdges {
            let nV = min(u1.count, u2.count)
            var segs: [SIMD2<Float>] = []
            segs.reserveCapacity(bEdges.count)
            var i = 0
            while i + 1 < bEdges.count {
                let a = Int(bEdges[i]), b = Int(bEdges[i + 1])
                if a >= 0 && a < nV && b >= 0 && b < nV {
                    segs.append(SIMD2<Float>(Float(u1[a]), Float(u2[a])))
                    segs.append(SIMD2<Float>(Float(u1[b]), Float(u2[b])))
                }
                i += 2
            }
            return segs
        }
        let gnx = src.gridNx, gny = src.gridNy
        guard gnx >= 2, gny >= 2, u1.count >= gnx * gny, u2.count >= gnx * gny else { return [] }
        @inline(__always) func d(_ ix: Int, _ iy: Int) -> SIMD2<Float> {
            let idx = iy * gnx + ix
            return SIMD2<Float>(Float(u1[idx]), Float(u2[idx]))
        }
        var out: [SIMD2<Float>] = []
        for ix in 0..<(gnx - 1) {
            out.append(d(ix, 0)); out.append(d(ix + 1, 0))
            out.append(d(ix, gny - 1)); out.append(d(ix + 1, gny - 1))
        }
        for iy in 0..<(gny - 1) {
            out.append(d(0, iy)); out.append(d(0, iy + 1))
            out.append(d(gnx - 1, iy)); out.append(d(gnx - 1, iy + 1))
        }
        return out
    }

    /// Builds cached triangle-soup geometry + clean element grid lines + domain outline
    /// (supports both uniform grids, jittered Q1 meshes, and arbitrary unstructured all-quad meshes).
    public static func buildGeometry(for snap: FieldSnapshot2D, filmOutlineSource: FieldSnapshot2D? = nil) -> MeshGeometry {
        let overlaySegs = buildFilmOutlineOverlayPositions(from: filmOutlineSource)
        if snap.isUnstructured,
           let tris = snap.triIndices,
           let vX = snap.vertexX,
           let vY = snap.vertexY {
            let nE = tris.count / 3
            let nV = min(vX.count, vY.count)
            @inline(__always) func posAtNode(_ nd: Int) -> SIMD2<Float> {
                SIMD2<Float>(Float(vX[nd]), Float(vY[nd]))
            }
            var tri: [SIMD2<Float>] = []
            tri.reserveCapacity(nE * 3)
            var edges: [SIMD2<Float>] = []
            edges.reserveCapacity(nE * 3)
            var gbSegments: [SIMD2<Float>] = []
            let gIDs = (snap.grainID?.count == nE) ? snap.grainID : nil
            let gOrient = (snap.grainOrientation?.count == nE) ? snap.grainOrientation : nil
            var seenEdges: [UInt64: Int] = [:]
            seenEdges.reserveCapacity(nE * 2)
            for e in 0..<nE {
                let base = 3 * e
                let i0 = Int(tris[base]), i1 = Int(tris[base + 1]), i2 = Int(tris[base + 2])
                guard i0 >= 0 && i0 < nV && i1 >= 0 && i1 < nV && i2 >= 0 && i2 < nV else { continue }
                let p0 = posAtNode(i0), p1 = posAtNode(i1), p2 = posAtNode(i2)
                tri.append(contentsOf: [p0, p1, p2])
                let corners = [(i0, i1), (i1, i2), (i2, i0)]
                for (a, b) in corners {
                    let lo = min(a, b), hi = max(a, b)
                    let key = (UInt64(UInt32(lo)) << 32) | UInt64(UInt32(hi))
                    if let prevE = seenEdges[key] {
                        if let gIDs, gIDs[prevE] != gIDs[e] {
                            gbSegments.append(posAtNode(a))
                            gbSegments.append(posAtNode(b))
                        } else if let gOrient, gIDs == nil, abs(gOrient[prevE] - gOrient[e]) > 1e-6 {
                            gbSegments.append(posAtNode(a))
                            gbSegments.append(posAtNode(b))
                        }
                    } else {
                        seenEdges[key] = e
                        edges.append(posAtNode(a))
                        edges.append(posAtNode(b))
                    }
                }
            }
            var outline: [SIMD2<Float>] = []
            if let bEdges = snap.boundaryEdges {
                outline.reserveCapacity(bEdges.count)
                var i = 0
                while i + 1 < bEdges.count {
                    let a = Int(bEdges[i]), b = Int(bEdges[i + 1])
                    if a >= 0 && a < nV && b >= 0 && b < nV {
                        outline.append(posAtNode(a))
                        outline.append(posAtNode(b))
                    }
                    i += 2
                }
            }
            return MeshGeometry(
                id: geometryID(for: snap, filmOutlineSource: filmOutlineSource),
                triPositions: tri,
                edgePositions: edges,
                outlineSegments: outline,
                grainBoundarySegments: gbSegments,
                overlayOutlineSegments: overlaySegs
            )
        }
        if snap.isUnstructured,
           let quads = snap.quadIndices,
           let vX = snap.vertexX,
           let vY = snap.vertexY {
            let nE = quads.count / 4
            let nV = min(vX.count, vY.count)
            @inline(__always) func posAtNode(_ nd: Int) -> SIMD2<Float> {
                SIMD2<Float>(Float(vX[nd]), Float(vY[nd]))
            }
            var tri: [SIMD2<Float>] = []
            tri.reserveCapacity(nE * 6)
            var edges: [SIMD2<Float>] = []
            edges.reserveCapacity(nE * 4)
            var gbSegments: [SIMD2<Float>] = []
            let gIDs = (snap.grainID?.count == nE) ? snap.grainID : nil
            let gOrient = (snap.grainOrientation?.count == nE) ? snap.grainOrientation : nil
            var seenEdges: [UInt64: Int] = [:]
            seenEdges.reserveCapacity(nE * 2)
            for e in 0..<nE {
                let base = 4 * e
                let i0 = Int(quads[base]), i1 = Int(quads[base + 1]), i2 = Int(quads[base + 2]), i3 = Int(quads[base + 3])
                guard i0 >= 0 && i0 < nV && i1 >= 0 && i1 < nV && i2 >= 0 && i2 < nV && i3 >= 0 && i3 < nV else { continue }
                let p0 = posAtNode(i0), p1 = posAtNode(i1), p2 = posAtNode(i2), p3 = posAtNode(i3)
                tri.append(contentsOf: [p0, p1, p2, p0, p2, p3])
                let corners = [(i0, i1), (i1, i2), (i2, i3), (i3, i0)]
                for (a, b) in corners {
                    let lo = min(a, b), hi = max(a, b)
                    let key = (UInt64(UInt32(lo)) << 32) | UInt64(UInt32(hi))
                    if let prevE = seenEdges[key] {
                        if let gIDs, gIDs[prevE] != gIDs[e] {
                            gbSegments.append(posAtNode(a))
                            gbSegments.append(posAtNode(b))
                        } else if let gOrient, gIDs == nil, abs(gOrient[prevE] - gOrient[e]) > 1e-6 {
                            gbSegments.append(posAtNode(a))
                            gbSegments.append(posAtNode(b))
                        }
                    } else {
                        seenEdges[key] = e
                        edges.append(posAtNode(a))
                        edges.append(posAtNode(b))
                    }
                }
            }
            var outline: [SIMD2<Float>] = []
            if let bEdges = snap.boundaryEdges {
                outline.reserveCapacity(bEdges.count)
                var i = 0
                while i + 1 < bEdges.count {
                    let a = Int(bEdges[i]), b = Int(bEdges[i + 1])
                    if a >= 0 && a < nV && b >= 0 && b < nV {
                        outline.append(posAtNode(a))
                        outline.append(posAtNode(b))
                    }
                    i += 2
                }
            }
            return MeshGeometry(
                id: geometryID(for: snap, filmOutlineSource: filmOutlineSource),
                triPositions: tri,
                edgePositions: edges,
                outlineSegments: outline,
                grainBoundarySegments: gbSegments,
                overlayOutlineSegments: overlaySegs
            )
        }

        let gnx = snap.gridNx
        let gny = snap.gridNy
        let cellCount = max(0, (gnx - 1) * (gny - 1))
        let vX = snap.vertexX
        let vY = snap.vertexY
        let hasExplicitVerts = (vX != nil && vY != nil && vX!.count >= gnx * gny && vY!.count >= gnx * gny)

        @inline(__always) func posAt(_ ix: Int, _ iy: Int) -> SIMD2<Float> {
            if hasExplicitVerts {
                let idx = iy * gnx + ix
                return SIMD2<Float>(Float(vX![idx]), Float(vY![idx]))
            }
            return SIMD2<Float>(Float(snap.xs[ix]), Float(snap.ys[iy]))
        }

        var tri: [SIMD2<Float>] = []
        tri.reserveCapacity(cellCount * 6)
        for iy in 0..<(gny - 1) {
            for ix in 0..<(gnx - 1) {
                let p00 = posAt(ix, iy)
                let p10 = posAt(ix + 1, iy)
                let p11 = posAt(ix + 1, iy + 1)
                let p01 = posAt(ix, iy + 1)
                tri.append(contentsOf: [p00, p10, p11, p00, p11, p01])
            }
        }

        var edges: [SIMD2<Float>] = []
        var outline: [SIMD2<Float>] = []
        let lxF = Float(snap.lx)
        let lyF = Float(snap.ly)

        if snap.isPhaseField {
            // Per-cell Q1 edges & segmented boundary outline so deformed & jittered wireframes match exactly!
            edges.reserveCapacity(((gnx - 1) * gny + gnx * (gny - 1)) * 2)
            for iy in 0..<gny {
                for ix in 0..<(gnx - 1) {
                    edges.append(posAt(ix, iy))
                    edges.append(posAt(ix + 1, iy))
                }
            }
            for ix in 0..<gnx {
                for iy in 0..<(gny - 1) {
                    edges.append(posAt(ix, iy))
                    edges.append(posAt(ix, iy + 1))
                }
            }
            outline.reserveCapacity(((gnx - 1) * 2 + (gny - 1) * 2) * 2)
            for ix in 0..<(gnx - 1) {
                outline.append(posAt(ix, 0))
                outline.append(posAt(ix + 1, 0))
                outline.append(posAt(ix, gny - 1))
                outline.append(posAt(ix + 1, gny - 1))
            }
            for iy in 0..<(gny - 1) {
                outline.append(posAt(0, iy))
                outline.append(posAt(0, iy + 1))
                outline.append(posAt(gnx - 1, iy))
                outline.append(posAt(gnx - 1, iy + 1))
            }
        } else {
            // B-spline macro-element grid lines
            edges.reserveCapacity((snap.nx + snap.ny + 2) * 2)
            for ex in 1..<snap.nx {
                let x = lxF * Float(ex) / Float(snap.nx)
                edges.append(SIMD2<Float>(x, 0))
                edges.append(SIMD2<Float>(x, lyF))
            }
            for ey in 1..<snap.ny {
                let y = lyF * Float(ey) / Float(snap.ny)
                edges.append(SIMD2<Float>(0, y))
                edges.append(SIMD2<Float>(lxF, y))
            }
            outline = [
                SIMD2(0, 0), SIMD2(lxF, 0),
                SIMD2(lxF, 0), SIMD2(lxF, lyF),
                SIMD2(lxF, lyF), SIMD2(0, lyF),
                SIMD2(0, lyF), SIMD2(0, 0)
            ]
        }

        let cellNx = max(0, gnx - 1)
        let cellNy = max(0, gny - 1)
        var gbSegments: [SIMD2<Float>] = []
        if snap.isPhaseField && gnx >= 2 && gny >= 2 {
            if let gIDs = snap.grainID, gIDs.count == cellNx * cellNy {
                for iy in 0..<cellNy {
                    let row = iy * cellNx
                    for ix in 1..<cellNx where gIDs[row + ix - 1] != gIDs[row + ix] {
                        gbSegments.append(posAt(ix, iy))
                        gbSegments.append(posAt(ix, iy + 1))
                    }
                }
                for iy in 1..<cellNy {
                    let row0 = (iy - 1) * cellNx
                    let row1 = iy * cellNx
                    for ix in 0..<cellNx where gIDs[row0 + ix] != gIDs[row1 + ix] {
                        gbSegments.append(posAt(ix, iy))
                        gbSegments.append(posAt(ix + 1, iy))
                    }
                }
            } else if let gOrient = snap.grainOrientation, gOrient.count == cellNx * cellNy {
                for iy in 0..<cellNy {
                    let row = iy * cellNx
                    for ix in 1..<cellNx where abs(gOrient[row + ix - 1] - gOrient[row + ix]) > 1e-6 {
                        gbSegments.append(posAt(ix, iy))
                        gbSegments.append(posAt(ix, iy + 1))
                    }
                }
                for iy in 1..<cellNy {
                    let row0 = (iy - 1) * cellNx
                    let row1 = iy * cellNx
                    for ix in 0..<cellNx where abs(gOrient[row0 + ix] - gOrient[row1 + ix]) > 1e-6 {
                        gbSegments.append(posAt(ix, iy))
                        gbSegments.append(posAt(ix + 1, iy))
                    }
                }
            }
        }

        let geomID = geometryID(for: snap, filmOutlineSource: filmOutlineSource)
        return MeshGeometry(id: geomID, triPositions: tri, edgePositions: edges, outlineSegments: outline, grainBoundarySegments: gbSegments, overlayOutlineSegments: overlaySegs)
    }

    /// Builds per-vertex total displacements `(u1, u2)` aligned 1:1 with `buildGeometry` for GPU-uniform deformation.
    public static func buildDisplacements(for snap: FieldSnapshot2D, version: Int, filmOutlineSource: FieldSnapshot2D? = nil) -> MeshDisplacements? {
        guard snap.isPhaseField, let u1 = snap.u1, let u2 = snap.u2 else { return nil }
        let overlayDisp = buildFilmOutlineOverlayDisplacements(from: filmOutlineSource)
        if snap.isUnstructured, let tris = snap.triIndices {
            let nE = tris.count / 3
            let nV = min(u1.count, u2.count)
            guard nV >= 3 else { return nil }
            @inline(__always) func dispAtNode(_ nd: Int) -> SIMD2<Float> {
                SIMD2<Float>(Float(u1[nd]), Float(u2[nd]))
            }
            var triD: [SIMD2<Float>] = []
            triD.reserveCapacity(nE * 3)
            var edgeD: [SIMD2<Float>] = []
            edgeD.reserveCapacity(nE * 3)
            var gbD: [SIMD2<Float>] = []
            let gIDs = (snap.grainID?.count == nE) ? snap.grainID : nil
            let gOrient = (snap.grainOrientation?.count == nE) ? snap.grainOrientation : nil
            var seenEdges: [UInt64: Int] = [:]
            seenEdges.reserveCapacity(nE * 2)
            for e in 0..<nE {
                let base = 3 * e
                let i0 = Int(tris[base]), i1 = Int(tris[base + 1]), i2 = Int(tris[base + 2])
                guard i0 >= 0 && i0 < nV && i1 >= 0 && i1 < nV && i2 >= 0 && i2 < nV else { continue }
                let d0 = dispAtNode(i0), d1 = dispAtNode(i1), d2 = dispAtNode(i2)
                triD.append(contentsOf: [d0, d1, d2])
                let corners = [(i0, i1), (i1, i2), (i2, i0)]
                for (a, b) in corners {
                    let lo = min(a, b), hi = max(a, b)
                    let key = (UInt64(UInt32(lo)) << 32) | UInt64(UInt32(hi))
                    if let prevE = seenEdges[key] {
                        if let gIDs, gIDs[prevE] != gIDs[e] {
                            gbD.append(dispAtNode(a))
                            gbD.append(dispAtNode(b))
                        } else if let gOrient, gIDs == nil, abs(gOrient[prevE] - gOrient[e]) > 1e-6 {
                            gbD.append(dispAtNode(a))
                            gbD.append(dispAtNode(b))
                        }
                    } else {
                        seenEdges[key] = e
                        edgeD.append(dispAtNode(a))
                        edgeD.append(dispAtNode(b))
                    }
                }
            }
            var outD: [SIMD2<Float>] = []
            if let bEdges = snap.boundaryEdges {
                outD.reserveCapacity(bEdges.count)
                var i = 0
                while i + 1 < bEdges.count {
                    let a = Int(bEdges[i]), b = Int(bEdges[i + 1])
                    if a >= 0 && a < nV && b >= 0 && b < nV {
                        outD.append(dispAtNode(a))
                        outD.append(dispAtNode(b))
                    }
                    i += 2
                }
            }
            return MeshDisplacements(
                version: version,
                triDisplacements: triD,
                edgeDisplacements: edgeD,
                outlineDisplacements: outD,
                grainBoundaryDisplacements: gbD,
                overlayOutlineDisplacements: overlayDisp
            )
        }
        if snap.isUnstructured, let quads = snap.quadIndices {
            let nE = quads.count / 4
            let nV = min(u1.count, u2.count)
            guard nV >= 4 else { return nil }
            @inline(__always) func dispAtNode(_ nd: Int) -> SIMD2<Float> {
                SIMD2<Float>(Float(u1[nd]), Float(u2[nd]))
            }
            var triD: [SIMD2<Float>] = []
            triD.reserveCapacity(nE * 6)
            var edgeD: [SIMD2<Float>] = []
            edgeD.reserveCapacity(nE * 4)
            var gbD: [SIMD2<Float>] = []
            let gIDs = (snap.grainID?.count == nE) ? snap.grainID : nil
            let gOrient = (snap.grainOrientation?.count == nE) ? snap.grainOrientation : nil
            var seenEdges: [UInt64: Int] = [:]
            seenEdges.reserveCapacity(nE * 2)
            for e in 0..<nE {
                let base = 4 * e
                let i0 = Int(quads[base]), i1 = Int(quads[base + 1]), i2 = Int(quads[base + 2]), i3 = Int(quads[base + 3])
                guard i0 >= 0 && i0 < nV && i1 >= 0 && i1 < nV && i2 >= 0 && i2 < nV && i3 >= 0 && i3 < nV else { continue }
                let d0 = dispAtNode(i0), d1 = dispAtNode(i1), d2 = dispAtNode(i2), d3 = dispAtNode(i3)
                triD.append(contentsOf: [d0, d1, d2, d0, d2, d3])
                let corners = [(i0, i1), (i1, i2), (i2, i3), (i3, i0)]
                for (a, b) in corners {
                    let lo = min(a, b), hi = max(a, b)
                    let key = (UInt64(UInt32(lo)) << 32) | UInt64(UInt32(hi))
                    if let prevE = seenEdges[key] {
                        if let gIDs, gIDs[prevE] != gIDs[e] {
                            gbD.append(dispAtNode(a))
                            gbD.append(dispAtNode(b))
                        } else if let gOrient, gIDs == nil, abs(gOrient[prevE] - gOrient[e]) > 1e-6 {
                            gbD.append(dispAtNode(a))
                            gbD.append(dispAtNode(b))
                        }
                    } else {
                        seenEdges[key] = e
                        edgeD.append(dispAtNode(a))
                        edgeD.append(dispAtNode(b))
                    }
                }
            }
            var outD: [SIMD2<Float>] = []
            if let bEdges = snap.boundaryEdges {
                outD.reserveCapacity(bEdges.count)
                var i = 0
                while i + 1 < bEdges.count {
                    let a = Int(bEdges[i]), b = Int(bEdges[i + 1])
                    if a >= 0 && a < nV && b >= 0 && b < nV {
                        outD.append(dispAtNode(a))
                        outD.append(dispAtNode(b))
                    }
                    i += 2
                }
            }
            return MeshDisplacements(
                version: version,
                triDisplacements: triD,
                edgeDisplacements: edgeD,
                outlineDisplacements: outD,
                grainBoundaryDisplacements: gbD,
                overlayOutlineDisplacements: overlayDisp
            )
        }

        let gnx = snap.gridNx
        let gny = snap.gridNy
        guard gnx >= 2, gny >= 2, u1.count >= gnx * gny, u2.count >= gnx * gny else { return nil }

        @inline(__always) func dispAt(_ ix: Int, _ iy: Int) -> SIMD2<Float> {
            let idx = iy * gnx + ix
            return SIMD2<Float>(Float(u1[idx]), Float(u2[idx]))
        }

        var triD: [SIMD2<Float>] = []
        triD.reserveCapacity((gnx - 1) * (gny - 1) * 6)
        for iy in 0..<(gny - 1) {
            for ix in 0..<(gnx - 1) {
                let d00 = dispAt(ix, iy)
                let d10 = dispAt(ix + 1, iy)
                let d11 = dispAt(ix + 1, iy + 1)
                let d01 = dispAt(ix, iy + 1)
                triD.append(contentsOf: [d00, d10, d11, d00, d11, d01])
            }
        }

        var edgeD: [SIMD2<Float>] = []
        edgeD.reserveCapacity(((gnx - 1) * gny + gnx * (gny - 1)) * 2)
        for iy in 0..<gny {
            for ix in 0..<(gnx - 1) {
                edgeD.append(dispAt(ix, iy))
                edgeD.append(dispAt(ix + 1, iy))
            }
        }
        for ix in 0..<gnx {
            for iy in 0..<(gny - 1) {
                edgeD.append(dispAt(ix, iy))
                edgeD.append(dispAt(ix, iy + 1))
            }
        }

        var outD: [SIMD2<Float>] = []
        outD.reserveCapacity(((gnx - 1) * 2 + (gny - 1) * 2) * 2)
        for ix in 0..<(gnx - 1) {
            outD.append(dispAt(ix, 0))
            outD.append(dispAt(ix + 1, 0))
            outD.append(dispAt(ix, gny - 1))
            outD.append(dispAt(ix + 1, gny - 1))
        }
        for iy in 0..<(gny - 1) {
            outD.append(dispAt(0, iy))
            outD.append(dispAt(0, iy + 1))
            outD.append(dispAt(gnx - 1, iy))
            outD.append(dispAt(gnx - 1, iy + 1))
        }

        let cellNx = max(0, gnx - 1)
        let cellNy = max(0, gny - 1)
        var gbD: [SIMD2<Float>] = []
        if snap.isPhaseField && gnx >= 2 && gny >= 2 {
            if let gIDs = snap.grainID, gIDs.count == cellNx * cellNy {
                for iy in 0..<cellNy {
                    let row = iy * cellNx
                    for ix in 1..<cellNx where gIDs[row + ix - 1] != gIDs[row + ix] {
                        gbD.append(dispAt(ix, iy))
                        gbD.append(dispAt(ix, iy + 1))
                    }
                }
                for iy in 1..<cellNy {
                    let row0 = (iy - 1) * cellNx
                    let row1 = iy * cellNx
                    for ix in 0..<cellNx where gIDs[row0 + ix] != gIDs[row1 + ix] {
                        gbD.append(dispAt(ix, iy))
                        gbD.append(dispAt(ix + 1, iy))
                    }
                }
            } else if let gOrient = snap.grainOrientation, gOrient.count == cellNx * cellNy {
                for iy in 0..<cellNy {
                    let row = iy * cellNx
                    for ix in 1..<cellNx where abs(gOrient[row + ix - 1] - gOrient[row + ix]) > 1e-6 {
                        gbD.append(dispAt(ix, iy))
                        gbD.append(dispAt(ix, iy + 1))
                    }
                }
                for iy in 1..<cellNy {
                    let row0 = (iy - 1) * cellNx
                    let row1 = iy * cellNx
                    for ix in 0..<cellNx where abs(gOrient[row0 + ix] - gOrient[row1 + ix]) > 1e-6 {
                        gbD.append(dispAt(ix, iy))
                        gbD.append(dispAt(ix + 1, iy))
                    }
                }
            }
        }

        return MeshDisplacements(
            version: version,
            triDisplacements: triD,
            edgeDisplacements: edgeD,
            outlineDisplacements: outD,
            grainBoundaryDisplacements: gbD,
            overlayOutlineDisplacements: overlayDisp
        )
    }

    /// Maps vertex field values to triangle-soup vertex buffer + auto-range `(vmin, vmax)`
    /// (and optional smooth nodal phase-field `alpha` overlay for polycrystal crack composite rendering).
    public static func buildValues(
        for snap: FieldSnapshot2D,
        mode: Field2DDisplayMode,
        version: Int,
        includeCrackOverlay: Bool = false,
        elementFragmentID: [Int32]? = nil
    ) -> (values: MeshValues, vmin: Float, vmax: Float) {
        let gnx = snap.gridNx
        let gny = snap.gridNy
        let cellNx = max(1, gnx - 1)
        let cellNy = max(1, gny - 1)
        let cellCount = snap.isUnstructured ? snap.elementCount : (cellNx * cellNy)

        if mode == .fragmentID, let fragIDs = elementFragmentID, fragIDs.count == cellCount {
            let isTri = snap.isTriangular
            var perV: [Float] = []
            perV.reserveCapacity(cellCount * (isTri ? 3 : 6))
            for e in 0..<cellCount {
                let fid = fragIDs[e]
                let v: Float
                if fid < 0 {
                    v = 0.0
                } else {
                    // Deterministic golden-ratio permutation across [0.08, 0.98] for strong adjacent-island contrast.
                    let frac = (Double(fid) * 0.618033988749895).truncatingRemainder(dividingBy: 1.0)
                    v = Float(0.08 + 0.90 * frac)
                }
                if isTri {
                    perV.append(contentsOf: [v, v, v])
                } else {
                    perV.append(contentsOf: [v, v, v, v, v, v])
                }
            }
            var alphaOv: [Float]? = nil
            if includeCrackOverlay, let alphaArr = snap.alpha {
                if snap.isUnstructured, let tris = snap.triIndices, alphaArr.count >= snap.vertexCount {
                    var ov: [Float] = []
                    ov.reserveCapacity(cellCount * 3)
                    for e in 0..<cellCount {
                        let base = 3 * e
                        let i0 = Int(tris[base]), i1 = Int(tris[base + 1]), i2 = Int(tris[base + 2])
                        let a0 = (i0 >= 0 && i0 < alphaArr.count) ? Float(alphaArr[i0]) : 0
                        let a1 = (i1 >= 0 && i1 < alphaArr.count) ? Float(alphaArr[i1]) : 0
                        let a2 = (i2 >= 0 && i2 < alphaArr.count) ? Float(alphaArr[i2]) : 0
                        ov.append(contentsOf: [a0, a1, a2])
                    }
                    alphaOv = ov
                } else if snap.isUnstructured, let quads = snap.quadIndices, alphaArr.count >= snap.vertexCount {
                    var ov: [Float] = []
                    ov.reserveCapacity(cellCount * 6)
                    for e in 0..<cellCount {
                        let base = 4 * e
                        let i0 = Int(quads[base]), i1 = Int(quads[base + 1])
                        let i2 = Int(quads[base + 2]), i3 = Int(quads[base + 3])
                        let a0 = (i0 >= 0 && i0 < alphaArr.count) ? Float(alphaArr[i0]) : 0
                        let a1 = (i1 >= 0 && i1 < alphaArr.count) ? Float(alphaArr[i1]) : 0
                        let a2 = (i2 >= 0 && i2 < alphaArr.count) ? Float(alphaArr[i2]) : 0
                        let a3 = (i3 >= 0 && i3 < alphaArr.count) ? Float(alphaArr[i3]) : 0
                        ov.append(contentsOf: [a0, a1, a2, a0, a2, a3])
                    }
                    alphaOv = ov
                } else if !snap.isUnstructured && alphaArr.count >= gnx * gny {
                    var ov: [Float] = []
                    ov.reserveCapacity(cellCount * 6)
                    for iy in 0..<cellNy {
                        let r0 = iy * gnx, r1 = (iy + 1) * gnx
                        for ix in 0..<cellNx {
                            let a00 = Float(alphaArr[r0 + ix]), a10 = Float(alphaArr[r0 + ix + 1])
                            let a11 = Float(alphaArr[r1 + ix + 1]), a01 = Float(alphaArr[r1 + ix])
                            ov.append(contentsOf: [a00, a10, a11, a00, a11, a01])
                        }
                    }
                    alphaOv = ov
                }
            }
            return (MeshValues(version: version, perVertex: perV, alphaOverlay: alphaOv), 0.0, 1.0)
        }

        let raw = mode.values(from: snap)
        let isCellCenteredMode = (mode == .grainOrientation || mode == .grainModulus || mode == .fragmentID)
        let isCellCentered = snap.isUnstructured
            ? (raw.count == cellCount && (isCellCenteredMode || raw.count != snap.vertexCount))
            : (gnx >= 2 && gny >= 2 && raw.count == cellCount)
        if snap.isUnstructured {
            let hasIdx = (snap.triIndices.map { !$0.isEmpty } ?? false) || (snap.quadIndices.map { !$0.isEmpty } ?? false)
            guard hasIdx, isCellCentered || raw.count >= snap.vertexCount else {
                return (MeshValues(version: version, perVertex: []), 0, 1)
            }
        } else {
            guard gnx >= 2, gny >= 2, isCellCentered || raw.count >= gnx * gny else {
                return (MeshValues(version: version, perVertex: []), 0, 1)
            }
        }

        var lo = Float.infinity
        var hi = -Float.infinity
        for v in raw where v.isFinite {
            let fv = Float(v)
            guard fv.isFinite else { continue }
            if fv < lo { lo = fv }
            if fv > hi { hi = fv }
        }
        if !lo.isFinite || !hi.isFinite {
            lo = 0; hi = 1
        }
        if mode.fixedUnitRange {
            lo = 0.0
            hi = 1.0
        } else if mode == .grainOrientation {
            if snap.grainOrientationMode == .random3D {
                lo = 0.0
                hi = 54.7356103
            } else if snap.grainOrientationMode == .fiber2D || (lo >= 0.0 && hi <= 90.0 && hi > 56.0) {
                lo = 0.0
                hi = 90.0
            }
        } else if mode.prefersSymmetricRange || (mode == .conicMode && lo < -1e-4) {
            let m = max(abs(lo), abs(hi), 1e-4)
            lo = -m
            hi = m
        } else if hi - lo < 1e-6 {
            if mode == .conicMode && lo >= -1e-6 && hi <= 1e-6 {
                lo = 0.0
                hi = 1.0
            } else {
                let mid = 0.5 * (lo + hi)
                lo = mid - 0.5
                hi = mid + 0.5
            }
        }

        var perV: [Float] = []
        perV.reserveCapacity(cellCount * (snap.isTriangular ? 3 : 6))
        if snap.isUnstructured, let tris = snap.triIndices {
            if isCellCentered {
                for e in 0..<cellCount {
                    let ve = Float(raw[e])
                    perV.append(contentsOf: [ve, ve, ve])
                }
            } else {
                let rCount = raw.count
                for e in 0..<cellCount {
                    let base = 3 * e
                    let i0 = Int(tris[base]), i1 = Int(tris[base + 1]), i2 = Int(tris[base + 2])
                    let v0 = i0 < rCount ? Float(raw[i0]) : 0
                    let v1 = i1 < rCount ? Float(raw[i1]) : 0
                    let v2 = i2 < rCount ? Float(raw[i2]) : 0
                    perV.append(contentsOf: [v0, v1, v2])
                }
            }
        } else if snap.isUnstructured, let quads = snap.quadIndices {
            if isCellCentered {
                for e in 0..<cellCount {
                    let ve = Float(raw[e])
                    perV.append(contentsOf: [ve, ve, ve, ve, ve, ve])
                }
            } else {
                let rCount = raw.count
                for e in 0..<cellCount {
                    let base = 4 * e
                    let i0 = Int(quads[base]), i1 = Int(quads[base + 1]), i2 = Int(quads[base + 2]), i3 = Int(quads[base + 3])
                    let v0 = i0 < rCount ? Float(raw[i0]) : 0
                    let v1 = i1 < rCount ? Float(raw[i1]) : 0
                    let v2 = i2 < rCount ? Float(raw[i2]) : 0
                    let v3 = i3 < rCount ? Float(raw[i3]) : 0
                    perV.append(contentsOf: [v0, v1, v2, v0, v2, v3])
                }
            }
        } else if isCellCentered {
            for iy in 0..<cellNy {
                let row = iy * cellNx
                for ix in 0..<cellNx {
                    let ve = Float(raw[row + ix])
                    perV.append(contentsOf: [ve, ve, ve, ve, ve, ve])
                }
            }
        } else {
            for iy in 0..<cellNy {
                let r0 = iy * gnx
                let r1 = (iy + 1) * gnx
                for ix in 0..<cellNx {
                    let v00 = Float(raw[r0 + ix])
                    let v10 = Float(raw[r0 + ix + 1])
                    let v11 = Float(raw[r1 + ix + 1])
                    let v01 = Float(raw[r1 + ix])
                    perV.append(contentsOf: [v00, v10, v11, v00, v11, v01])
                }
            }
        }
        var alphaOv: [Float]? = nil
        if includeCrackOverlay && snap.isPhaseField && (mode == .grainOrientation || mode == .grainModulus),
           let alphaArr = snap.alpha {
            if snap.isUnstructured, let tris = snap.triIndices, alphaArr.count >= snap.vertexCount {
                var ov: [Float] = []
                ov.reserveCapacity(cellCount * 3)
                for e in 0..<cellCount {
                    let base = 3 * e
                    let i0 = Int(tris[base]), i1 = Int(tris[base + 1]), i2 = Int(tris[base + 2])
                    let a0 = Float(alphaArr[i0]), a1 = Float(alphaArr[i1]), a2 = Float(alphaArr[i2])
                    ov.append(contentsOf: [a0, a1, a2])
                }
                alphaOv = ov
            } else if snap.isUnstructured, let quads = snap.quadIndices, alphaArr.count >= snap.vertexCount {
                var ov: [Float] = []
                ov.reserveCapacity(cellCount * 6)
                for e in 0..<cellCount {
                    let base = 4 * e
                    let i0 = Int(quads[base]), i1 = Int(quads[base + 1]), i2 = Int(quads[base + 2]), i3 = Int(quads[base + 3])
                    let a0 = Float(alphaArr[i0]), a1 = Float(alphaArr[i1]), a2 = Float(alphaArr[i2]), a3 = Float(alphaArr[i3])
                    ov.append(contentsOf: [a0, a1, a2, a0, a2, a3])
                }
                alphaOv = ov
            } else if !snap.isUnstructured && alphaArr.count >= gnx * gny {
                var ov: [Float] = []
                ov.reserveCapacity(cellCount * 6)
                for iy in 0..<cellNy {
                    let r0 = iy * gnx
                    let r1 = (iy + 1) * gnx
                    for ix in 0..<cellNx {
                        let a00 = Float(alphaArr[r0 + ix])
                        let a10 = Float(alphaArr[r0 + ix + 1])
                        let a11 = Float(alphaArr[r1 + ix + 1])
                        let a01 = Float(alphaArr[r1 + ix])
                        ov.append(contentsOf: [a00, a10, a11, a00, a11, a01])
                    }
                }
                alphaOv = ov
            }
        }
        return (MeshValues(version: version, perVertex: perV, alphaOverlay: alphaOv), lo, hi)
    }

    /// Builds GPU line and marker buffers for the pruned crack medial-axis skeleton, tips, and junctions,
    /// including sampled reference-frame displacements so the overlay tracks `deformScale > 0`.
    public static func buildTopologyOverlay(
        from result: CrackTopologyResult2D,
        snap: FieldSnapshot2D,
        version: Int
    ) -> MeshTopologyOverlay {
        let sIdx = snap.isUnstructured ? QuadSpatialIndex(snap: snap, deformScale: 0.0) : nil
        let hasDisp = snap.isPhaseField && snap.u1 != nil && snap.u2 != nil
        func sampleDisp(_ x: Float, _ y: Float) -> SIMD2<Float> {
            guard hasDisp, let u1 = snap.u1, let u2 = snap.u2 else { return .zero }
            let pt = SIMD2(x, y)
            let d1 = sample(snap: snap, field: u1, at: pt, deformScale: 0.0, spatialIndex: sIdx) ?? 0.0
            let d2 = sample(snap: snap, field: u2, at: pt, deformScale: 0.0, spatialIndex: sIdx) ?? 0.0
            return SIMD2(Float(d1), Float(d2))
        }

        var skelLines: [SIMD2<Float>] = []
        var skelDisp: [SIMD2<Float>] = []
        let halfLX = 0.5 * snap.lx
        let halfLY = 0.5 * snap.ly
        for seg in result.skeletonSegments where seg.xs.count >= 2 && seg.ys.count == seg.xs.count {
            for i in 0..<(seg.xs.count - 1) {
                let x0 = seg.xs[i], y0 = seg.ys[i]
                let x1 = seg.xs[i + 1], y1 = seg.ys[i + 1]
                // Skip periodic wraparound jumps so lines never slash across the domain
                if (snap.periodicX && abs(x1 - x0) > halfLX) || (snap.periodicY && abs(y1 - y0) > halfLY) {
                    continue
                }
                let p0 = SIMD2(Float(x0), Float(y0))
                let p1 = SIMD2(Float(x1), Float(y1))
                skelLines.append(p0)
                skelLines.append(p1)
                if hasDisp {
                    skelDisp.append(sampleDisp(p0.x, p0.y))
                    skelDisp.append(sampleDisp(p1.x, p1.y))
                }
            }
        }

        let r = Float(max(snap.lx, snap.ly) * 0.011)
        func appendDiamond(_ dst: inout [SIMD2<Float>], _ dispDst: inout [SIMD2<Float>], cx: Float, cy: Float, rad: Float) {
            let pT = SIMD2(cx, cy + rad)
            let pR = SIMD2(cx + rad, cy)
            let pB = SIMD2(cx, cy - rad)
            let pL = SIMD2(cx - rad, cy)
            dst.append(contentsOf: [pT, pR, pB, pT, pB, pL])
            if hasDisp {
                let d = sampleDisp(cx, cy)
                dispDst.append(contentsOf: [d, d, d, d, d, d])
            }
        }
        func appendSquare(_ dst: inout [SIMD2<Float>], _ dispDst: inout [SIMD2<Float>], cx: Float, cy: Float, rad: Float) {
            let p0 = SIMD2(cx - rad, cy - rad), p1 = SIMD2(cx + rad, cy - rad)
            let p2 = SIMD2(cx + rad, cy + rad), p3 = SIMD2(cx - rad, cy + rad)
            dst.append(contentsOf: [p0, p1, p2, p0, p2, p3])
            if hasDisp {
                let d = sampleDisp(cx, cy)
                dispDst.append(contentsOf: [d, d, d, d, d, d])
            }
        }
        func appendTriangle(_ dst: inout [SIMD2<Float>], _ dispDst: inout [SIMD2<Float>], cx: Float, cy: Float, rad: Float) {
            let p0 = SIMD2(cx, cy + rad * 1.2)
            let p1 = SIMD2(cx - rad * 1.05, cy - rad * 0.85)
            let p2 = SIMD2(cx + rad * 1.05, cy - rad * 0.85)
            dst.append(contentsOf: [p0, p1, p2])
            if hasDisp {
                let d = sampleDisp(cx, cy)
                dispDst.append(contentsOf: [d, d, d])
            }
        }

        var tipTris: [SIMD2<Float>] = [], tipDisp: [SIMD2<Float>] = []
        for t in result.tips where !t.touchesBoundary {
            appendDiamond(&tipTris, &tipDisp, cx: Float(t.x), cy: Float(t.y), rad: r * 0.85)
        }
        var tTris: [SIMD2<Float>] = [], tDisp: [SIMD2<Float>] = []
        var yTris: [SIMD2<Float>] = [], yDisp: [SIMD2<Float>] = []
        var xTris: [SIMD2<Float>] = [], xDisp: [SIMD2<Float>] = []
        for j in result.junctions {
            switch j.kind {
            case .tJunction:
                appendSquare(&tTris, &tDisp, cx: Float(j.x), cy: Float(j.y), rad: r)
            case .yJunction, .otherTriple:
                appendTriangle(&yTris, &yDisp, cx: Float(j.x), cy: Float(j.y), rad: r)
            case .xOrHigher:
                appendDiamond(&xTris, &xDisp, cx: Float(j.x), cy: Float(j.y), rad: r * 1.25)
            }
        }
        return MeshTopologyOverlay(
            version: version,
            skeletonLines: skelLines,
            skeletonDisp: skelDisp,
            tipTriangles: tipTris,
            tipDisp: tipDisp,
            tJunctionTriangles: tTris,
            tJunctionDisp: tDisp,
            yJunctionTriangles: yTris,
            yJunctionDisp: yDisp,
            xJunctionTriangles: xTris,
            xJunctionDisp: xDisp
        )
    }

    /// Pre-tessellates MTM-style halo + foreground 2D quiver arrows representing strain `nabla u` or displacement `w`.
    public static func buildStrainQuiver(
        for snap: FieldSnapshot2D,
        version: Int,
        deformScale: Float = 0.0
    ) -> MeshQuiver {
        let gnx = snap.gridNx
        let gny = snap.gridNy
        let strideX = max(1, gnx / 14)
        let strideY = max(1, gny / 10)
        let u1Arr = snap.u1
        let u2Arr = snap.u2

        var rawMaxMag: Double = 0.0
        var maxMag: Double = 1e-8
        for idx in 0..<snap.gradNorm.count {
            let m = snap.gradNorm[idx]
            if m.isFinite {
                if m > rawMaxMag { rawMaxMag = m }
                if m > maxMag { maxMag = m }
            }
        }
        let maxArrowLen = Float(min(snap.lx / 14.0, snap.ly / 10.0)) * 0.85

        var haloTris: [SIMD2<Float>] = []
        var arrowTris: [SIMD2<Float>] = []
        var count = 0

        func emitArrow(
            origin: SIMD2<Float>,
            dir: SIMD2<Float>,
            length: Float,
            shaftHalfW: Float,
            headLen: Float,
            headHalfW: Float,
            into out: inout [SIMD2<Float>]
        ) {
            let perp = SIMD2<Float>(-dir.y, dir.x)
            let shaftLen = max(0, length - headLen)
            let p0 = origin - perp * shaftHalfW
            let p1 = origin + perp * shaftHalfW
            let p2 = origin + dir * shaftLen + perp * shaftHalfW
            let p3 = origin + dir * shaftLen - perp * shaftHalfW
            out.append(contentsOf: [p0, p1, p2, p0, p2, p3])

            let hBase = origin + dir * shaftLen
            let hL = hBase + perp * headHalfW
            let hR = hBase - perp * headHalfW
            let tip = origin + dir * length
            out.append(contentsOf: [hL, hR, tip])
        }

        let vX = snap.vertexX
        let vY = snap.vertexY

        if snap.isUnstructured, let vX, let vY {
            let nV = min(vX.count, min(vY.count, min(snap.gx.count, snap.gy.count)))
            let binsX = 14, binsY = 10
            var bestNode = [Int](repeating: -1, count: binsX * binsY)
            var bestDist2 = [Double](repeating: Double.infinity, count: binsX * binsY)
            let invLx = 1.0 / max(1e-12, snap.lx)
            let invLy = 1.0 / max(1e-12, snap.ly)
            for idx in 0..<nV {
                let u = (vX[idx] - snap.xMin) * invLx
                let v = (vY[idx] - snap.yMin) * invLy
                let bx = max(0, min(binsX - 1, Int(floor(u * Double(binsX)))))
                let by = max(0, min(binsY - 1, Int(floor(v * Double(binsY)))))
                let du = u * Double(binsX) - (Double(bx) + 0.5)
                let dv = v * Double(binsY) - (Double(by) + 0.5)
                let d2 = du * du + dv * dv
                let bIdx = by * binsX + bx
                if d2 < bestDist2[bIdx] {
                    bestDist2[bIdx] = d2
                    bestNode[bIdx] = idx
                }
            }
            for idx in bestNode where idx >= 0 {
                let gx = snap.gx[idx]
                let gy = snap.gy[idx]
                let mag = hypot(gx, gy)
                guard mag.isFinite && mag > 1e-6 * maxMag else { continue }
                let len = max(0.22 * maxArrowLen, Float(mag / maxMag) * maxArrowLen)
                let dir = SIMD2<Float>(Float(gx / mag), Float(gy / mag))
                var center = SIMD2<Float>(Float(vX[idx]), Float(vY[idx]))
                if deformScale != 0.0, let u1Arr, let u2Arr, idx < u1Arr.count, idx < u2Arr.count {
                    center += deformScale * SIMD2<Float>(Float(u1Arr[idx]), Float(u2Arr[idx]))
                }
                let origin = center - dir * (0.5 * len)
                let sw = maxArrowLen * 0.065
                let hl = len * 0.34
                let hw = maxArrowLen * 0.165
                emitArrow(origin: origin - dir * (sw * 0.6), dir: dir, length: len + sw * 1.4, shaftHalfW: sw * 1.65, headLen: hl * 1.15, headHalfW: hw * 1.38, into: &haloTris)
                emitArrow(origin: origin, dir: dir, length: len, shaftHalfW: sw, headLen: hl, headHalfW: hw, into: &arrowTris)
                count += 1
            }
            return MeshQuiver(version: version, arrowCount: count, maxMagnitude: rawMaxMag, haloTriangles: haloTris, arrowTriangles: arrowTris)
        }

        let hasExplicitVerts = (vX != nil && vY != nil && vX!.count >= gnx * gny && vY!.count >= gnx * gny)

        for iy in stride(from: strideY / 2, to: gny, by: strideY) {
            for ix in stride(from: strideX / 2, to: gnx, by: strideX) {
                let idx = iy * gnx + ix
                let gx = snap.gx[idx]
                let gy = snap.gy[idx]
                let mag = hypot(gx, gy)
                guard mag.isFinite && mag > 1e-6 * maxMag else { continue }
                let len = max(0.22 * maxArrowLen, Float(mag / maxMag) * maxArrowLen)
                let dir = SIMD2<Float>(Float(gx / mag), Float(gy / mag))
                var center = hasExplicitVerts
                    ? SIMD2<Float>(Float(vX![idx]), Float(vY![idx]))
                    : SIMD2<Float>(Float(snap.xs[ix]), Float(snap.ys[iy]))
                if deformScale != 0.0, let u1Arr, let u2Arr, idx < u1Arr.count, idx < u2Arr.count {
                    center += deformScale * SIMD2<Float>(Float(u1Arr[idx]), Float(u2Arr[idx]))
                }
                let origin = center - dir * (0.5 * len)
                let sw = maxArrowLen * 0.065
                let hl = len * 0.34
                let hw = maxArrowLen * 0.165

                emitArrow(
                    origin: origin - dir * (sw * 0.6),
                    dir: dir,
                    length: len + sw * 1.4,
                    shaftHalfW: sw * 1.65,
                    headLen: hl * 1.15,
                    headHalfW: hw * 1.38,
                    into: &haloTris
                )
                emitArrow(
                    origin: origin,
                    dir: dir,
                    length: len,
                    shaftHalfW: sw,
                    headLen: hl,
                    headHalfW: hw,
                    into: &arrowTris
                )
                count += 1
            }
        }
        return MeshQuiver(version: version, arrowCount: count, maxMagnitude: rawMaxMag, haloTriangles: haloTris, arrowTriangles: arrowTris)
    }

    /// Bilinear / barycentric interpolation of any scalar field at hovered world coordinate `(wx, wy)`
    /// (exact on uniform, non-uniform jittered, and GPU-deformed meshes).
    public static func sample(
        snap: FieldSnapshot2D,
        field: [Double],
        at world: SIMD2<Float>,
        deformScale: Float = 0.0,
        spatialIndex: QuadSpatialIndex? = nil
    ) -> Double? {
        if snap.isUnstructured {
            if let qIdx = spatialIndex {
                return qIdx.sample(snap: snap, field: field, at: world)
            }
            return QuadSpatialIndex(snap: snap, deformScale: Double(deformScale))?.sample(snap: snap, field: field, at: world)
        }
        let gnx = snap.gridNx
        let gny = snap.gridNy
        let cellNx = max(1, gnx - 1)
        let cellNy = max(1, gny - 1)
        let isCellCentered = (gnx >= 2 && gny >= 2 && field.count == cellNx * cellNy)
        guard gnx >= 2, gny >= 2, isCellCentered || field.count >= gnx * gny else { return nil }
        let px = Double(world.x)
        let py = Double(world.y)
        guard px.isFinite && py.isFinite else { return nil }

        let vX = snap.vertexX
        let vY = snap.vertexY
        let hasExplicitVerts = (vX != nil && vY != nil && vX!.count >= gnx * gny && vY!.count >= gnx * gny)

        @inline(__always) func baryHit(
            _ x0: Double, _ y0: Double, _ f0: Double,
            _ x1: Double, _ y1: Double, _ f1: Double,
            _ x2: Double, _ y2: Double, _ f2: Double
        ) -> Double? {
            let d = (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2)
            guard abs(d) > 1e-18 else { return nil }
            let l0 = ((y1 - y2) * (px - x2) + (x2 - x1) * (py - y2)) / d
            let l1 = ((y2 - y0) * (px - x2) + (x0 - x2) * (py - y2)) / d
            let l2 = 1.0 - l0 - l1
            if l0 >= -1e-4 && l1 >= -1e-4 && l2 >= -1e-4 {
                return l0 * f0 + l1 * f1 + l2 * f2
            }
            return nil
        }

        if deformScale != 0.0, snap.isPhaseField, let u1 = snap.u1, let u2 = snap.u2,
           u1.count >= gnx * gny, u2.count >= gnx * gny {
            let ds = Double(deformScale)
            let hx = snap.lx / Double(max(1, gnx - 1))
            let hy = snap.ly / Double(max(1, gny - 1))
            let xLo: Int
            let xHi: Int
            let yLo: Int
            let yHi: Int
            if gnx * gny > 32_768 {
                // O(1) inverse-affine estimate + local neighborhood window keeps 120 Hz hover responsive up to 1024x1024
                let i00 = 0
                let i10 = gnx - 1
                let i01 = (gny - 1) * gnx
                let i11 = gny * gnx - 1
                let dXMin = min(min(u1[i00], u1[i10]), min(u1[i01], u1[i11])) * ds
                let dXSpan = max(1e-6, (snap.lx + max(u1[i10], u1[i11]) * ds) - dXMin)
                let dYMin = min(min(u2[i00], u2[i10]), min(u2[i01], u2[i11])) * ds
                let dYSpan = max(1e-6, (snap.ly + max(u2[i01], u2[i11]) * ds) - dYMin)
                let fx = ((px - dXMin) / dXSpan) * Double(gnx - 1)
                let fy = ((py - dYMin) / dYSpan) * Double(gny - 1)
                let cx = min(gnx - 2, max(0, Int(floor(fx))))
                let cy = min(gny - 2, max(0, Int(floor(fy))))
                let rad = 28
                xLo = max(0, cx - rad)
                xHi = min(gnx - 2, cx + rad)
                yLo = max(0, cy - rad)
                yHi = min(gny - 2, cy + rad)
            } else {
                let padX = abs(ds) * snap.maxAbsU1 + 0.30 * hx
                let padY = abs(ds) * snap.maxAbsU2 + 0.30 * hy
                xLo = max(0, Int(floor(((px - padX) / max(1e-12, snap.lx)) * Double(gnx - 1))))
                xHi = min(gnx - 2, Int(ceil(((px + padX) / max(1e-12, snap.lx)) * Double(gnx - 1))))
                yLo = max(0, Int(floor(((py - padY) / max(1e-12, snap.ly)) * Double(gny - 1))))
                yHi = min(gny - 2, Int(ceil(((py + padY) / max(1e-12, snap.ly)) * Double(gny - 1))))
            }
            guard xLo <= xHi, yLo <= yHi else { return nil }
            for iy in yLo...yHi {
                let r0 = iy * gnx
                let r1 = (iy + 1) * gnx
                for ix in xLo...xHi {
                    let i00 = r0 + ix, i10 = r0 + ix + 1, i11 = r1 + ix + 1, i01 = r1 + ix
                    let x00 = (hasExplicitVerts ? vX![i00] : snap.xs[ix]) + ds * u1[i00]
                    let y00 = (hasExplicitVerts ? vY![i00] : snap.ys[iy]) + ds * u2[i00]
                    let x10 = (hasExplicitVerts ? vX![i10] : snap.xs[ix + 1]) + ds * u1[i10]
                    let y10 = (hasExplicitVerts ? vY![i10] : snap.ys[iy]) + ds * u2[i10]
                    let x11 = (hasExplicitVerts ? vX![i11] : snap.xs[ix + 1]) + ds * u1[i11]
                    let y11 = (hasExplicitVerts ? vY![i11] : snap.ys[iy + 1]) + ds * u2[i11]
                    let x01 = (hasExplicitVerts ? vX![i01] : snap.xs[ix]) + ds * u1[i01]
                    let y01 = (hasExplicitVerts ? vY![i01] : snap.ys[iy + 1]) + ds * u2[i01]
                    let minX = min(min(x00, x10), min(x11, x01))
                    let maxX = max(max(x00, x10), max(x11, x01))
                    guard px >= minX && px <= maxX else { continue }
                    let minY = min(min(y00, y10), min(y11, y01))
                    let maxY = max(max(y00, y10), max(y11, y01))
                    guard py >= minY && py <= maxY else { continue }
                    if let hit = baryHit(x00, y00, isCellCentered ? field[iy * cellNx + ix] : field[i00], x10, y10, isCellCentered ? field[iy * cellNx + ix] : field[i10], x11, y11, isCellCentered ? field[iy * cellNx + ix] : field[i11]) {
                        return hit
                    }
                    if let hit = baryHit(x00, y00, isCellCentered ? field[iy * cellNx + ix] : field[i00], x11, y11, isCellCentered ? field[iy * cellNx + ix] : field[i11], x01, y01, isCellCentered ? field[iy * cellNx + ix] : field[i01]) {
                        return hit
                    }
                }
            }
            return nil
        }

        if hasExplicitVerts {
            // O(1) local 3x3 cell search around nominal cell (valid for any jitter <= 0.25)
            let fx = (px / max(1e-12, snap.lx)) * Double(gnx - 1)
            let fy = (py / max(1e-12, snap.ly)) * Double(gny - 1)
            let cx = min(gnx - 2, max(0, Int(floor(fx))))
            let cy = min(gny - 2, max(0, Int(floor(fy))))
            let yLo = max(0, cy - 1), yHi = min(gny - 2, cy + 1)
            let xLo = max(0, cx - 1), xHi = min(gnx - 2, cx + 1)
            for iy in yLo...yHi {
                let r0 = iy * gnx
                let r1 = (iy + 1) * gnx
                for ix in xLo...xHi {
                    let i00 = r0 + ix, i10 = r0 + ix + 1, i11 = r1 + ix + 1, i01 = r1 + ix
                    if let hit = baryHit(vX![i00], vY![i00], isCellCentered ? field[iy * cellNx + ix] : field[i00], vX![i10], vY![i10], isCellCentered ? field[iy * cellNx + ix] : field[i10], vX![i11], vY![i11], isCellCentered ? field[iy * cellNx + ix] : field[i11]) {
                        return hit
                    }
                    if let hit = baryHit(vX![i00], vY![i00], isCellCentered ? field[iy * cellNx + ix] : field[i00], vX![i11], vY![i11], isCellCentered ? field[iy * cellNx + ix] : field[i11], vX![i01], vY![i01], isCellCentered ? field[iy * cellNx + ix] : field[i01]) {
                        return hit
                    }
                }
            }
            return nil
        }

        guard px >= 0.0 && px <= snap.lx && py >= 0.0 && py <= snap.ly else { return nil }
        let fx = (px / max(1e-12, snap.lx)) * Double(gnx - 1)
        let fy = (py / max(1e-12, snap.ly)) * Double(gny - 1)
        let ix = min(gnx - 2, max(0, Int(floor(fx))))
        let iy = min(gny - 2, max(0, Int(floor(fy))))
        if isCellCentered {
            return field[iy * cellNx + ix]
        }
        let tx = fx - Double(ix)
        let ty = fy - Double(iy)

        let r0 = iy * gnx
        let r1 = (iy + 1) * gnx
        let v00 = field[r0 + ix]
        let v10 = field[r0 + ix + 1]
        let v01 = field[r1 + ix]
        let v11 = field[r1 + ix + 1]
        let a = v00 * (1.0 - tx) + v10 * tx
        let b = v01 * (1.0 - tx) + v11 * tx
        return a * (1.0 - ty) + b * ty
    }
}

// MARK: - SwiftUI Metal Mesh View (Event-Driven, Zero Idle GPU)

public struct MetalMesh2DView: NSViewRepresentable {
    public var geometry: MeshGeometry?
    public var values: MeshValues?
    public var displacements: MeshDisplacements? = nil
    public var quiver: MeshQuiver? = nil
    public var topologyOverlay: MeshTopologyOverlay? = nil
    public var appearance: MeshAppearance
    public var fitToken: Int = 0
    public var zoomInToken: Int = 0
    public var zoomOutToken: Int = 0
    public var boxZoomActive: Bool = false
    public var onHover: ((SIMD2<Float>?) -> Void)? = nil
    public var onZoomChange: ((Float) -> Void)? = nil
    public var onBoxZoomChange: ((CGRect?) -> Void)? = nil
    public var onBoxZoomComplete: (() -> Void)? = nil

    public func makeCoordinator() -> MetalMesh2DRenderer { MetalMesh2DRenderer() }

    public func makeNSView(context: Context) -> NSView {
        guard let device = MTLCreateSystemDefaultDevice(), context.coordinator.setup(device: device) else {
            let label = NSTextField(labelWithString: "Metal is not available on this Mac — 2D mesh view disabled.")
            label.textColor = .secondaryLabelColor
            return label
        }
        let view = InteractiveMTKView2D(frame: .zero, device: device)
        view.renderer = context.coordinator
        view.delegate = context.coordinator
        view.colorPixelFormat = .bgra8Unorm
        view.sampleCount = context.coordinator.sampleCount
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.framebufferOnly = true
        context.coordinator.view = view
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        let r = context.coordinator
        r.onHover = onHover
        r.onZoomChange = onZoomChange
        r.onBoxZoomChange = onBoxZoomChange
        r.onBoxZoomComplete = onBoxZoomComplete
        if let v = nsView as? InteractiveMTKView2D {
            v.boxZoomActive = boxZoomActive
        }
        r.update(
            geometry: geometry,
            values: values,
            displacements: displacements,
            quiver: quiver,
            topologyOverlay: topologyOverlay,
            appearance: appearance,
            fitToken: fitToken,
            zoomInToken: zoomInToken,
            zoomOutToken: zoomOutToken
        )
    }
}

// MARK: - Interactive MTKView (ParaView / MTM Controls)

final class InteractiveMTKView2D: MTKView {
    weak var renderer: MetalMesh2DRenderer?
    var boxZoomActive: Bool = false
    private var lastDrag: CGPoint?
    private var rightDragAnchor: CGPoint?
    private var lastRightY: CGFloat?
    private var boxStart: CGPoint?
    private var tracking: NSTrackingArea?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    private func local(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    private func swiftUIRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        let minX = min(a.x, b.x)
        let maxX = max(a.x, b.x)
        let minY = min(a.y, b.y)
        let maxY = max(a.y, b.y)
        let h = bounds.height
        return CGRect(x: minX, y: h - maxY, width: maxX - minX, height: maxY - minY)
    }

    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2 {
            boxStart = nil
            renderer?.onBoxZoomChange?(nil)
            renderer?.fit()
            return
        }
        let p = local(e)
        if e.modifierFlags.contains(.control) {
            rightDragAnchor = p
            lastRightY = p.y
            return
        }
        if boxZoomActive || e.modifierFlags.contains(.shift) {
            boxStart = p
            renderer?.onBoxZoomChange?(CGRect(x: p.x, y: bounds.height - p.y, width: 0, height: 0))
            return
        }
        lastDrag = p
    }

    override func mouseDragged(with e: NSEvent) {
        let p = local(e)
        if let anchor = rightDragAnchor, let ly = lastRightY {
            let dy = Float(p.y - ly) * 0.015
            renderer?.zoom(by: exp(dy), around: anchor)
            lastRightY = p.y
            return
        }
        if let start = boxStart {
            renderer?.onBoxZoomChange?(swiftUIRect(from: start, to: p))
            return
        }
        if let l = lastDrag { renderer?.pan(dx: Float(p.x - l.x), dy: Float(p.y - l.y)) }
        lastDrag = p
    }

    override func mouseUp(with e: NSEvent) {
        let p = local(e)
        if let start = boxStart {
            boxStart = nil
            renderer?.onBoxZoomChange?(nil)
            let rect = CGRect(
                x: min(start.x, p.x),
                y: min(start.y, p.y),
                width: abs(p.x - start.x),
                height: abs(p.y - start.y)
            )
            if rect.width >= 6 && rect.height >= 6 {
                renderer?.zoomToViewRect(rect)
                renderer?.onBoxZoomComplete?()
            }
            return
        }
        lastDrag = nil
        rightDragAnchor = nil
        lastRightY = nil
    }

    override func rightMouseDown(with e: NSEvent) {
        let p = local(e)
        rightDragAnchor = p
        lastRightY = p.y
    }

    override func rightMouseDragged(with e: NSEvent) {
        let p = local(e)
        if let anchor = rightDragAnchor, let ly = lastRightY {
            let dy = Float(p.y - ly) * 0.015
            renderer?.zoom(by: exp(dy), around: anchor)
            lastRightY = p.y
        }
    }

    override func rightMouseUp(with e: NSEvent) {
        rightDragAnchor = nil
        lastRightY = nil
    }

    override func mouseMoved(with e: NSEvent) { renderer?.hover(at: local(e)) }
    override func mouseExited(with e: NSEvent) { renderer?.onHover?(nil) }

    override func scrollWheel(with e: NSEvent) {
        if e.modifierFlags.contains(.option) {
            renderer?.pan(dx: Float(e.scrollingDeltaX), dy: Float(-e.scrollingDeltaY))
        } else {
            let dy = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY * 0.012 : e.scrollingDeltaY * 0.12
            guard abs(dy) > 1e-6 else { return }
            renderer?.zoom(by: Float(exp(dy)), around: local(e))
        }
    }

    override func magnify(with e: NSEvent) {
        renderer?.zoom(by: Float(1 + e.magnification), around: local(e))
    }
}

// MARK: - GPU Metal Renderer

@MainActor
public final class MetalMesh2DRenderer: NSObject, MTKViewDelegate {
    struct Uniforms {
        var center: SIMD2<Float>
        var scale: SIMD2<Float>
        var vmin: Float
        var vmax: Float
        var deformScale: Float
        var hasDisp: Int32
        var color: SIMD4<Float>
    }

    weak var view: MTKView?
    var onHover: ((SIMD2<Float>?) -> Void)?
    var onZoomChange: ((Float) -> Void)?
    var onBoxZoomChange: ((CGRect?) -> Void)?
    var onBoxZoomComplete: (() -> Void)?
    private(set) var sampleCount = 4

    private var device: MTLDevice!
    private var queue: MTLCommandQueue!
    private var fillPipeline: MTLRenderPipelineState!
    private var solidPipeline: MTLRenderPipelineState!
    private var crackOverlayPipeline: MTLRenderPipelineState!
    private var lutTexture: MTLTexture?
    private var lutColormap: MeshColormap?

    private var triBuffer: MTLBuffer?, triCount = 0
    private var edgeBuffer: MTLBuffer?, edgeCount = 0
    private var outlineBuffer: MTLBuffer?, outlineCount = 0
    private var overlayOutlineBuffer: MTLBuffer?, overlayOutlineCount = 0
    private var gbBuffer: MTLBuffer?, gbCount = 0
    private var valueBuffer: MTLBuffer?
    private var alphaOverlayBuffer: MTLBuffer?
    private var triDispBuffer: MTLBuffer?
    private var edgeDispBuffer: MTLBuffer?
    private var outlineDispBuffer: MTLBuffer?
    private var overlayOutlineDispBuffer: MTLBuffer?
    private var gbDispBuffer: MTLBuffer?
    private var quiverHaloBuffer: MTLBuffer?, quiverHaloCount = 0
    private var quiverArrowBuffer: MTLBuffer?, quiverArrowCount = 0
    private var quiverArrowColor = SIMD4<Float>(0.99, 0.99, 1.0, 0.94)
    private var quiverHaloColor = SIMD4<Float>(0.02, 0.04, 0.09, 0.78)
    private var topoSkelBuffer: MTLBuffer?, topoSkelDispBuffer: MTLBuffer?, topoSkelCount = 0
    private var topoTipBuffer: MTLBuffer?, topoTipDispBuffer: MTLBuffer?, topoTipCount = 0
    private var topoTBuffer: MTLBuffer?, topoTDispBuffer: MTLBuffer?, topoTCount = 0
    private var topoYBuffer: MTLBuffer?, topoYDispBuffer: MTLBuffer?, topoYCount = 0
    private var topoXBuffer: MTLBuffer?, topoXDispBuffer: MTLBuffer?, topoXCount = 0

    private var geometryID: String?
    private var valuesVersion: Int?
    private var displacementsVersion: Int?
    private var quiverVersion: Int?
    private var topoVersion: Int?
    private var appearance = MeshAppearance()
    private var fitToken = -1
    private var zoomInToken = 0
    private var zoomOutToken = 0
    private var bounds: (min: SIMD2<Float>, max: SIMD2<Float>) = (.zero, SIMD2(1, 0.7))
    private var refTriPositions: [SIMD2<Float>] = []
    private var refTriDisplacements: [SIMD2<Float>] = []

    private var center = SIMD2<Float>(0.5, 0.35)
    private var zoom: Float = 100
    private var lastReportedZoomPct: Int = -1
    private var needsFit = true
    private var cachedDeformBoundsKey: (geomID: String?, dispVer: Int?, scaleBits: UInt32)? = nil
    private var cachedDeformBounds: (min: SIMD2<Float>, max: SIMD2<Float>)? = nil

    func setup(device: MTLDevice) -> Bool {
        self.device = device
        self.sampleCount = device.supportsTextureSampleCount(4) ? 4 : 1
        guard let q = device.makeCommandQueue() else { return false }
        queue = q
        do {
            let lib = try device.makeLibrary(source: Self.shaderSource, options: nil)
            func pipe(_ v: String, _ f: String) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = lib.makeFunction(name: v)
                d.fragmentFunction = lib.makeFunction(name: f)
                d.rasterSampleCount = sampleCount
                let ca = d.colorAttachments[0]!
                ca.pixelFormat = .bgra8Unorm
                ca.isBlendingEnabled = true
                ca.rgbBlendOperation = .add
                ca.alphaBlendOperation = .add
                ca.sourceRGBBlendFactor = .sourceAlpha
                ca.sourceAlphaBlendFactor = .one
                ca.destinationRGBBlendFactor = .oneMinusSourceAlpha
                ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                return try device.makeRenderPipelineState(descriptor: d)
            }
            fillPipeline = try pipe("fill_vertex", "fill_fragment")
            solidPipeline = try pipe("solid_vertex", "solid_fragment")
            crackOverlayPipeline = try pipe("crack_overlay_vertex", "crack_overlay_fragment")
        } catch {
            NSLog("MetalMesh2DRenderer shader compile error: \(error)")
            return false
        }
        return true
    }

    private func makeBuffer<T>(_ array: [T]) -> MTLBuffer? {
        guard !array.isEmpty else { return nil }
        return array.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
    }

    func update(
        geometry: MeshGeometry?,
        values: MeshValues?,
        displacements: MeshDisplacements?,
        quiver: MeshQuiver?,
        topologyOverlay: MeshTopologyOverlay? = nil,
        appearance newAppearance: MeshAppearance,
        fitToken newFit: Int,
        zoomInToken newZoomIn: Int,
        zoomOutToken newZoomOut: Int
    ) {
        var dirty = false
        if geometry?.id != geometryID {
            geometryID = geometry?.id
            upload(geometry)
            valuesVersion = nil
            displacementsVersion = nil
            dirty = true
        }
        if values?.version != valuesVersion {
            valuesVersion = values?.version
            if let v = values, v.perVertex.count == triCount {
                valueBuffer = makeBuffer(v.perVertex)
            } else {
                valueBuffer = nil
            }
            if let v = values, let ov = v.alphaOverlay, ov.count == triCount {
                alphaOverlayBuffer = makeBuffer(ov)
            } else {
                alphaOverlayBuffer = nil
            }
            dirty = true
        }
        if displacements?.version != displacementsVersion {
            displacementsVersion = displacements?.version
            if let d = displacements, d.triDisplacements.count == triCount {
                triDispBuffer = makeBuffer(d.triDisplacements)
                edgeDispBuffer = (d.edgeDisplacements.count == edgeCount) ? makeBuffer(d.edgeDisplacements) : nil
                outlineDispBuffer = (d.outlineDisplacements.count == outlineCount) ? makeBuffer(d.outlineDisplacements) : nil
                overlayOutlineDispBuffer = (d.overlayOutlineDisplacements.count == overlayOutlineCount) ? makeBuffer(d.overlayOutlineDisplacements) : nil
                gbDispBuffer = (d.grainBoundaryDisplacements.count == gbCount) ? makeBuffer(d.grainBoundaryDisplacements) : nil
                refTriDisplacements = d.triDisplacements
            } else {
                triDispBuffer = nil
                edgeDispBuffer = nil
                outlineDispBuffer = nil
                overlayOutlineDispBuffer = nil
                gbDispBuffer = nil
                refTriDisplacements = []
            }
            dirty = true
        }
        if quiver?.version != quiverVersion {
            quiverVersion = quiver?.version
            if let q = quiver {
                quiverHaloBuffer = makeBuffer(q.haloTriangles)
                quiverHaloCount = q.haloTriangles.count
                quiverArrowBuffer = makeBuffer(q.arrowTriangles)
                quiverArrowCount = q.arrowTriangles.count
                quiverArrowColor = q.arrowColor
                quiverHaloColor = q.haloColor
            } else {
                quiverHaloBuffer = nil; quiverHaloCount = 0
                quiverArrowBuffer = nil; quiverArrowCount = 0
            }
            dirty = true
        }
        if topologyOverlay?.version != topoVersion {
            topoVersion = topologyOverlay?.version
            if let t = topologyOverlay {
                topoSkelBuffer = makeBuffer(t.skeletonLines); topoSkelCount = t.skeletonLines.count
                topoSkelDispBuffer = (t.skeletonDisp.count == topoSkelCount) ? makeBuffer(t.skeletonDisp) : nil
                topoTipBuffer = makeBuffer(t.tipTriangles); topoTipCount = t.tipTriangles.count
                topoTipDispBuffer = (t.tipDisp.count == topoTipCount) ? makeBuffer(t.tipDisp) : nil
                topoTBuffer = makeBuffer(t.tJunctionTriangles); topoTCount = t.tJunctionTriangles.count
                topoTDispBuffer = (t.tJunctionDisp.count == topoTCount) ? makeBuffer(t.tJunctionDisp) : nil
                topoYBuffer = makeBuffer(t.yJunctionTriangles); topoYCount = t.yJunctionTriangles.count
                topoYDispBuffer = (t.yJunctionDisp.count == topoYCount) ? makeBuffer(t.yJunctionDisp) : nil
                topoXBuffer = makeBuffer(t.xJunctionTriangles); topoXCount = t.xJunctionTriangles.count
                topoXDispBuffer = (t.xJunctionDisp.count == topoXCount) ? makeBuffer(t.xJunctionDisp) : nil
            } else {
                topoSkelBuffer = nil; topoSkelDispBuffer = nil; topoSkelCount = 0
                topoTipBuffer = nil; topoTipDispBuffer = nil; topoTipCount = 0
                topoTBuffer = nil; topoTDispBuffer = nil; topoTCount = 0
                topoYBuffer = nil; topoYDispBuffer = nil; topoYCount = 0
                topoXBuffer = nil; topoXDispBuffer = nil; topoXCount = 0
            }
            dirty = true
        }
        let scaleChanged = newAppearance.deformScale != appearance.deformScale
        if newAppearance != appearance { appearance = newAppearance; dirty = true }
        if newFit != fitToken { fitToken = newFit; needsFit = true; dirty = true }
        if newZoomIn != zoomInToken {
            zoomInToken = newZoomIn
            let s = viewSize
            zoom(by: 1.35, around: CGPoint(x: CGFloat(s.x * 0.5), y: CGFloat(s.y * 0.5)))
        }
        if newZoomOut != zoomOutToken {
            zoomOutToken = newZoomOut
            let s = viewSize
            zoom(by: 1.0 / 1.35, around: CGPoint(x: CGFloat(s.x * 0.5), y: CGFloat(s.y * 0.5)))
        }
        if scaleChanged && !needsFit { notifyZoom() }
        if dirty { view?.needsDisplay = true }
    }

    private func upload(_ g: MeshGeometry?) {
        guard let g else {
            triBuffer = nil; edgeBuffer = nil; outlineBuffer = nil; overlayOutlineBuffer = nil; gbBuffer = nil
            triCount = 0; edgeCount = 0; outlineCount = 0; overlayOutlineCount = 0; gbCount = 0
            refTriPositions = []; refTriDisplacements = []
            return
        }
        triBuffer = makeBuffer(g.triPositions)
        triCount = g.triPositions.count
        refTriPositions = g.triPositions
        edgeBuffer = makeBuffer(g.edgePositions)
        edgeCount = g.edgePositions.count
        outlineBuffer = makeBuffer(g.outlineSegments)
        outlineCount = g.outlineSegments.count
        overlayOutlineBuffer = makeBuffer(g.overlayOutlineSegments)
        overlayOutlineCount = g.overlayOutlineSegments.count
        gbBuffer = makeBuffer(g.grainBoundarySegments)
        gbCount = g.grainBoundarySegments.count
        let newBounds = g.bounds
        let ext = newBounds.max - newBounds.min
        let oldExt = bounds.max - bounds.min
        if simd_length(ext - oldExt) > 0.05 * max(1e-6, simd_length(oldExt)) ||
           simd_length(newBounds.min - bounds.min) > 0.05 * max(1e-6, simd_length(oldExt)) {
            needsFit = true
        }
        bounds = newBounds
    }

    private var activeFitBounds: (min: SIMD2<Float>, max: SIMD2<Float>) {
        let s = appearance.deformScale
        guard abs(s) > 1e-6, refTriPositions.count == refTriDisplacements.count, !refTriPositions.isEmpty else {
            return bounds
        }
        let key = (geometryID, displacementsVersion, s.bitPattern)
        if let ck = cachedDeformBoundsKey, ck == key, let cb = cachedDeformBounds {
            return cb
        }
        var bMin = SIMD2<Float>(Float.greatestFiniteMagnitude, Float.greatestFiniteMagnitude)
        var bMax = SIMD2<Float>(-Float.greatestFiniteMagnitude, -Float.greatestFiniteMagnitude)
        for i in 0..<refTriPositions.count {
            let p = refTriPositions[i] + s * refTriDisplacements[i]
            if p.x.isFinite && p.y.isFinite {
                bMin = simd_min(bMin, p)
                bMax = simd_max(bMax, p)
            }
        }
        guard bMin.x.isFinite, bMax.x >= bMin.x else { return bounds }
        let res = (bMin, bMax)
        cachedDeformBoundsKey = key
        cachedDeformBounds = res
        return res
    }

    private var viewSize: SIMD2<Float> {
        guard let v = view else { return SIMD2(1, 1) }
        return SIMD2(Float(max(1, v.bounds.width)), Float(max(1, v.bounds.height)))
    }

    private var fitZoomValue: Float {
        let size = viewSize
        let b = activeFitBounds
        let ext = simd_max(b.max - b.min, SIMD2(1e-6, 1e-6))
        return max(1e-6, min(size.x / ext.x, size.y / ext.y) * 0.90)
    }

    private func notifyZoom(fitZoom: Float? = nil) {
        let fz = fitZoom ?? fitZoomValue
        let rel = zoom / fz
        let pct = Int(round(rel * 100))
        guard pct != lastReportedZoomPct else { return }
        lastReportedZoomPct = pct
        let cb = onZoomChange
        Task { @MainActor in
            cb?(rel)
        }
    }

    func fit(redraw: Bool = true) {
        let b = activeFitBounds
        let size = viewSize
        let ext = simd_max(b.max - b.min, SIMD2(1e-6, 1e-6))
        let fz = max(1e-6, min(size.x / ext.x, size.y / ext.y) * 0.90)
        zoom = fz
        center = (b.min + b.max) * 0.5
        needsFit = false
        if redraw {
            view?.needsDisplay = true
        }
        notifyZoom(fitZoom: fz)
    }

    func pan(dx: Float, dy: Float) {
        center -= SIMD2(dx, dy) / zoom
        view?.needsDisplay = true
    }

    func zoom(by factor: Float, around p: CGPoint) {
        guard factor.isFinite, factor > 0 else { return }
        let size = viewSize
        let offset = SIMD2(Float(p.x), Float(p.y)) - size * 0.5
        let world = center + offset / zoom
        let fz = fitZoomValue
        zoom = min(fz * 250.0, max(fz * 0.1, zoom * factor))
        center = world - offset / zoom
        view?.needsDisplay = true
        notifyZoom(fitZoom: fz)
    }

    func zoomToViewRect(_ r: CGRect) {
        let size = viewSize
        guard r.width >= 6, r.height >= 6 else { return }
        let mid = SIMD2(Float(r.midX), Float(r.midY))
        let offset = mid - size * 0.5
        let newCenter = center + offset / zoom
        let factor = min(size.x / Float(r.width), size.y / Float(r.height)) * 0.95
        let fz = fitZoomValue
        zoom = min(fz * 250.0, max(fz * 0.1, zoom * factor))
        center = newCenter
        needsFit = false
        view?.needsDisplay = true
        notifyZoom(fitZoom: fz)
    }

    func hover(at p: CGPoint) {
        guard let cb = onHover else { return }
        let offset = SIMD2(Float(p.x), Float(p.y)) - viewSize * 0.5
        cb(center + offset / zoom)
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        view.needsDisplay = true
    }

    public func draw(in view: MTKView) {
        guard view.drawableSize.width >= 1, view.drawableSize.height >= 1 else { return }
        if needsFit && view.bounds.width > 2 && view.bounds.height > 2 && triCount + outlineCount > 0 {
            fit(redraw: false)
        }
        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmd = queue.makeCommandBuffer() else { return }
        let bg = appearance.background
        pass.colorAttachments[0].clearColor = MTLClearColor(
            red: Double(bg.x), green: Double(bg.y), blue: Double(bg.z), alpha: Double(bg.w)
        )
        pass.colorAttachments[0].loadAction = .clear
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }

        let size = viewSize
        let scale = SIMD2(2 * zoom / size.x, 2 * zoom / size.y)
        func uniforms(_ color: SIMD4<Float>, hasDisp: Bool = false) -> Uniforms {
            Uniforms(
                center: center, scale: scale,
                vmin: appearance.rangeMin, vmax: appearance.rangeMax,
                deformScale: appearance.deformScale,
                hasDisp: (hasDisp && appearance.deformScale != 0.0) ? 1 : 0,
                color: color
            )
        }
        func setU(_ u: Uniforms) {
            var u = u
            enc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 2)
            enc.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        }

        // 1. Filled triangles (smooth B-spline or Q1 FEM, optionally GPU-deformed)
        if appearance.showFill, let tb = triBuffer, triCount > 0 {
            let hasD = triDispBuffer != nil
            if let vb = valueBuffer {
                if lutColormap != appearance.colormap { makeLUT(appearance.colormap) }
                if let lut = lutTexture {
                    enc.setRenderPipelineState(fillPipeline)
                    enc.setVertexBuffer(tb, offset: 0, index: 0)
                    enc.setVertexBuffer(vb, offset: 0, index: 1)
                    enc.setVertexBuffer(triDispBuffer ?? tb, offset: 0, index: 3)
                    enc.setFragmentTexture(lut, index: 0)
                    setU(uniforms(SIMD4(1, 1, 1, 1), hasDisp: hasD))
                } else {
                    enc.setRenderPipelineState(solidPipeline)
                    enc.setVertexBuffer(tb, offset: 0, index: 0)
                    enc.setVertexBuffer(triDispBuffer ?? tb, offset: 0, index: 3)
                    setU(uniforms(appearance.solidFill, hasDisp: hasD))
                }
            } else {
                enc.setRenderPipelineState(solidPipeline)
                enc.setVertexBuffer(tb, offset: 0, index: 0)
                enc.setVertexBuffer(triDispBuffer ?? tb, offset: 0, index: 3)
                setU(uniforms(appearance.solidFill, hasDisp: hasD))
            }
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: triCount)
        }

        // 2. Element wireframe overlay
        if appearance.showEdges, let eb = edgeBuffer, edgeCount > 0 {
            let hasD = edgeDispBuffer != nil
            enc.setRenderPipelineState(solidPipeline)
            enc.setVertexBuffer(eb, offset: 0, index: 0)
            enc.setVertexBuffer(edgeDispBuffer ?? eb, offset: 0, index: 3)
            setU(uniforms(appearance.edgeColor, hasDisp: hasD))
            enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: edgeCount)
        }

        // 2b. Polycrystal Voronoi grain boundaries
        if appearance.showGrainBoundaries, let gb = gbBuffer, gbCount > 0 {
            let hasD = gbDispBuffer != nil
            enc.setRenderPipelineState(solidPipeline)
            enc.setVertexBuffer(gb, offset: 0, index: 0)
            enc.setVertexBuffer(gbDispBuffer ?? gb, offset: 0, index: 3)
            setU(uniforms(appearance.grainBoundaryColor, hasDisp: hasD))
            enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: gbCount)
        }

        // 2c. Smooth phase-field crack overlay alpha(X) directly over colored polycrystal grains
        if appearance.showCrackOverlay, let tb = triBuffer, let ab = alphaOverlayBuffer, triCount > 0 {
            let hasD = triDispBuffer != nil
            enc.setRenderPipelineState(crackOverlayPipeline)
            enc.setVertexBuffer(tb, offset: 0, index: 0)
            enc.setVertexBuffer(ab, offset: 0, index: 1)
            enc.setVertexBuffer(triDispBuffer ?? tb, offset: 0, index: 3)
            setU(uniforms(SIMD4(1, 1, 1, 1), hasDisp: hasD))
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: triCount)
        }

        // 3. Domain border outline
        if appearance.showOutline, let ob = outlineBuffer, outlineCount > 0 {
            let hasD = outlineDispBuffer != nil
            enc.setRenderPipelineState(solidPipeline)
            enc.setVertexBuffer(ob, offset: 0, index: 0)
            enc.setVertexBuffer(outlineDispBuffer ?? ob, offset: 0, index: 3)
            setU(uniforms(appearance.outlineColor, hasDisp: hasD))
            enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: outlineCount)
        }

        // 3b. Carved film outline overlay (patterned bilayer continuous-substrate inspection)
        if appearance.showOutline, let oob = overlayOutlineBuffer, overlayOutlineCount > 0 {
            let hasD = overlayOutlineDispBuffer != nil
            enc.setRenderPipelineState(solidPipeline)
            enc.setVertexBuffer(oob, offset: 0, index: 0)
            enc.setVertexBuffer(overlayOutlineDispBuffer ?? oob, offset: 0, index: 3)
            setU(uniforms(appearance.overlayOutlineColor, hasDisp: hasD))
            enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: overlayOutlineCount)
        }

        // 4. Quiver arrows (already positioned in deformed coordinates when deformScale != 0)
        if appearance.showArrows, let ab = quiverArrowBuffer, quiverArrowCount > 0 {
            enc.setRenderPipelineState(solidPipeline)
            if let hb = quiverHaloBuffer, quiverHaloCount > 0, quiverHaloColor.w > 0.001 {
                enc.setVertexBuffer(hb, offset: 0, index: 0)
                enc.setVertexBuffer(hb, offset: 0, index: 3)
                setU(uniforms(quiverHaloColor, hasDisp: false))
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: quiverHaloCount)
            }
            enc.setVertexBuffer(ab, offset: 0, index: 0)
            enc.setVertexBuffer(ab, offset: 0, index: 3)
            setU(uniforms(quiverArrowColor, hasDisp: false))
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: quiverArrowCount)
        }

        // 5. Crack-network topology skeleton & junction/tip markers (GPU-deformed with mesh)
        if topoSkelCount + topoTipCount + topoTCount + topoYCount + topoXCount > 0 {
            enc.setRenderPipelineState(solidPipeline)
            if let sb = topoSkelBuffer, topoSkelCount > 0 {
                enc.setVertexBuffer(sb, offset: 0, index: 0)
                enc.setVertexBuffer(topoSkelDispBuffer ?? sb, offset: 0, index: 3)
                setU(uniforms(SIMD4(0.05, 0.96, 0.88, 0.96), hasDisp: topoSkelDispBuffer != nil))
                enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: topoSkelCount)
            }
            if let tb = topoTipBuffer, topoTipCount > 0 {
                enc.setVertexBuffer(tb, offset: 0, index: 0)
                enc.setVertexBuffer(topoTipDispBuffer ?? tb, offset: 0, index: 3)
                setU(uniforms(SIMD4(1.0, 0.92, 0.25, 0.98), hasDisp: topoTipDispBuffer != nil))
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: topoTipCount)
            }
            if let jb = topoTBuffer, topoTCount > 0 {
                enc.setVertexBuffer(jb, offset: 0, index: 0)
                enc.setVertexBuffer(topoTDispBuffer ?? jb, offset: 0, index: 3)
                setU(uniforms(SIMD4(1.0, 0.35, 0.25, 0.98), hasDisp: topoTDispBuffer != nil))
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: topoTCount)
            }
            if let yb = topoYBuffer, topoYCount > 0 {
                enc.setVertexBuffer(yb, offset: 0, index: 0)
                enc.setVertexBuffer(topoYDispBuffer ?? yb, offset: 0, index: 3)
                setU(uniforms(SIMD4(0.95, 0.40, 1.0, 0.98), hasDisp: topoYDispBuffer != nil))
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: topoYCount)
            }
            if let xb = topoXBuffer, topoXCount > 0 {
                enc.setVertexBuffer(xb, offset: 0, index: 0)
                enc.setVertexBuffer(topoXDispBuffer ?? xb, offset: 0, index: 3)
                setU(uniforms(SIMD4(1.0, 1.0, 1.0, 0.98), hasDisp: topoXDispBuffer != nil))
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: topoXCount)
            }
        }

        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }

    private func makeLUT(_ cmap: MeshColormap) {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 256, height: 1, mipmapped: false)
        d.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: d) else { return }
        let bytes = cmap.lut()
        bytes.withUnsafeBytes {
            tex.replace(region: MTLRegionMake2D(0, 0, 256, 1), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 256 * 4)
        }
        lutTexture = tex
        lutColormap = cmap
    }

    static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;
    struct Uniforms { float2 center; float2 scale; float vmin; float vmax; float deformScale; int hasDisp; float4 color; };
    struct VOut { float4 pos [[position]]; float t; float4 color; };

    vertex VOut fill_vertex(uint vid [[vertex_id]], const device float2* pos [[buffer(0)]],
                            const device float* val [[buffer(1)]], constant Uniforms& u [[buffer(2)]],
                            const device float2* disp [[buffer(3)]]) {
        VOut o;
        float2 p = pos[vid];
        if (u.hasDisp != 0) { p += u.deformScale * disp[vid]; }
        o.pos = float4((p - u.center) * u.scale, 0.0, 1.0);
        float v = val[vid];
        o.t = isfinite(v) ? clamp((v - u.vmin) / max(u.vmax - u.vmin, 1e-20), 0.0, 1.0) : 0.0;
        o.color = u.color;
        return o;
    }
    fragment float4 fill_fragment(VOut in [[stage_in]], texture2d<float> lut [[texture(0)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        return lut.sample(s, float2(in.t, 0.5));
    }
    vertex VOut solid_vertex(uint vid [[vertex_id]], const device float2* pos [[buffer(0)]],
                             constant Uniforms& u [[buffer(2)]], const device float2* disp [[buffer(3)]]) {
        VOut o;
        float2 p = pos[vid];
        if (u.hasDisp != 0) { p += u.deformScale * disp[vid]; }
        o.pos = float4((p - u.center) * u.scale, 0.0, 1.0);
        o.t = 0.0;
        o.color = u.color;
        return o;
    }
    fragment float4 solid_fragment(VOut in [[stage_in]]) { return in.color; }
    vertex VOut crack_overlay_vertex(uint vid [[vertex_id]], const device float2* pos [[buffer(0)]],
                                     const device float* alphaVal [[buffer(1)]], constant Uniforms& u [[buffer(2)]],
                                     const device float2* disp [[buffer(3)]]) {
        VOut o;
        float2 p = pos[vid];
        if (u.hasDisp != 0) { p += u.deformScale * disp[vid]; }
        o.pos = float4((p - u.center) * u.scale, 0.0, 1.0);
        o.t = isfinite(alphaVal[vid]) ? clamp(alphaVal[vid], 0.0, 1.0) : 0.0;
        o.color = u.color;
        return o;
    }
    fragment float4 crack_overlay_fragment(VOut in [[stage_in]]) {
        float a = smoothstep(0.12, 0.90, in.t);
        if (a <= 0.002) { discard_fragment(); }
        float3 col = mix(float3(0.08, 0.08, 0.11), float3(0.01, 0.01, 0.02), smoothstep(0.35, 0.85, in.t));
        return float4(col, a * 0.94);
    }
    """
}
