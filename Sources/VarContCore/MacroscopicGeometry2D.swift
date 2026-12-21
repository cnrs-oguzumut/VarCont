import Foundation

/// 2D point in normalized `[0, 1]^2` geometry coordinates (or physical `(x, y)` where noted).
public struct Point2D: Codable, Sendable, Equatable, Hashable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Outer domain silhouette for continuum Q1 finite-element meshing.
public enum MacroscopicShapeKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case rectangle = "Rectangle"
    case roundedRectangle = "Rounded Rectangle"
    case dogbone = "Dogbone Tensile"
    case lShape = "L-Shaped Panel"
    case tShape = "T-Shaped Specimen"
    case disk = "Circular Disk"
    case polygon = "Custom Polygon"

    public var id: String { rawValue }
    public var displayName: String { rawValue }
    public var icon: String {
        switch self {
        case .rectangle: return "rectangle"
        case .roundedRectangle: return "rectangle.roundedtop"
        case .dogbone: return "figure.strengthtraining.traditional"
        case .lShape: return "l.square"
        case .tShape: return "t.square"
        case .disk: return "circle"
        case .polygon: return "skew"
        }
    }
}

/// Subtracted interior cutout or boundary notch primitive (all normalized in `[0, 1]^2`).
public enum GeometryCutoutKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case circle = "Circle"
    case ellipse = "Ellipse"
    case roundedBox = "Rounded Box"
    case polygon = "Polygon"
    case vNotch = "V-Notch"

    public var id: String { rawValue }
    public var displayName: String { rawValue }
}

/// One Boolean-subtracted cutout or boundary notch.
public struct GeometryCutout2D: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var kind: GeometryCutoutKind
    public var enabled: Bool
    /// Normalized center `(cx, cy)` in `[0, 1]^2` (or notch center along edge for `.vNotch`).
    public var cx: Double
    public var cy: Double
    /// Normalized radius / half-width (scaled by `min(lx, ly)` for circle/ellipse, `lx` for box, depth for vNotch).
    public var rx: Double
    /// Normalized radius / half-height (scaled by `min(lx, ly)` for ellipse, `ly` for box, half-mouth for vNotch).
    public var ry: Double
    public var cornerRadius: Double
    public var rotationDeg: Double
    /// Edge identifier (`"left"`, `"right"`, `"bottom"`, `"top"`) for `.vNotch`.
    public var edge: String
    /// Normalized vertices `[0, 1]^2` for `.polygon` cutouts.
    public var vertices: [Point2D]

    public init(
        id: UUID = UUID(),
        kind: GeometryCutoutKind = .circle,
        enabled: Bool = true,
        cx: Double = 0.5,
        cy: Double = 0.5,
        rx: Double = 0.14,
        ry: Double = 0.14,
        cornerRadius: Double = 0.02,
        rotationDeg: Double = 0.0,
        edge: String = "left",
        vertices: [Point2D] = [
            Point2D(x: 0.40, y: 0.40),
            Point2D(x: 0.60, y: 0.40),
            Point2D(x: 0.56, y: 0.60),
            Point2D(x: 0.42, y: 0.58)
        ]
    ) {
        self.id = id
        self.kind = kind
        self.enabled = enabled
        self.cx = cx
        self.cy = cy
        self.rx = rx
        self.ry = ry
        self.cornerRadius = cornerRadius
        self.rotationDeg = rotationDeg
        self.edge = edge
        self.vertices = vertices
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, enabled, cx, cy, rx, ry, cornerRadius, rotationDeg, edge, vertices
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decodeIfPresent(GeometryCutoutKind.self, forKey: .kind) ?? .circle
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        cx = try c.decodeIfPresent(Double.self, forKey: .cx) ?? 0.5
        cy = try c.decodeIfPresent(Double.self, forKey: .cy) ?? 0.5
        rx = try c.decodeIfPresent(Double.self, forKey: .rx) ?? 0.14
        ry = try c.decodeIfPresent(Double.self, forKey: .ry) ?? 0.14
        cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 0.02
        rotationDeg = try c.decodeIfPresent(Double.self, forKey: .rotationDeg) ?? 0.0
        edge = try c.decodeIfPresent(String.self, forKey: .edge) ?? "left"
        vertices = try c.decodeIfPresent([Point2D].self, forKey: .vertices) ?? []
    }
}

/// Representation of an initial sharp pre-crack segment in a Q1 mesh.
public enum PreCrackMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case nodeSplit = "Topological Node Split"
    case damagePin = "Phase-Field Pin (α = 1)"

    public var id: String { rawValue }
}

/// Straight line pre-crack segment normalized in `[0, 1]^2`.
public struct GeometryPreCrack2D: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var enabled: Bool
    public var mode: PreCrackMode
    public var x1: Double
    public var y1: Double
    public var x2: Double
    public var y2: Double
    public var pinRadiusFactor: Double

    public init(
        id: UUID = UUID(),
        enabled: Bool = true,
        mode: PreCrackMode = .nodeSplit,
        x1: Double = 0.0,
        y1: Double = 0.5,
        x2: Double = 0.25,
        y2: Double = 0.5,
        pinRadiusFactor: Double = 0.85
    ) {
        self.id = id
        self.enabled = enabled
        self.mode = mode
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
        self.pinRadiusFactor = pinRadiusFactor
    }

    enum CodingKeys: String, CodingKey {
        case id, enabled, mode, x1, y1, x2, y2, pinRadiusFactor
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        mode = try c.decodeIfPresent(PreCrackMode.self, forKey: .mode) ?? .nodeSplit
        x1 = try c.decodeIfPresent(Double.self, forKey: .x1) ?? 0.0
        y1 = try c.decodeIfPresent(Double.self, forKey: .y1) ?? 0.5
        x2 = try c.decodeIfPresent(Double.self, forKey: .x2) ?? 0.25
        y2 = try c.decodeIfPresent(Double.self, forKey: .y2) ?? 0.5
        pinRadiusFactor = try c.decodeIfPresent(Double.self, forKey: .pinRadiusFactor) ?? 0.85
    }
}

/// Boundary node selector for Dirichlet and roller conditions.
public enum BoundarySideSelector: String, CaseIterable, Codable, Sendable, Identifiable {
    case left = "Left Edge"
    case right = "Right Edge"
    case bottom = "Bottom Edge"
    case top = "Top Edge"
    case box = "Box Region"
    case circleBoundary = "Circular Arc"

    public var id: String { rawValue }
}

/// Displacement constraint semantics along selected boundary nodes.
public enum BoundaryConditionKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case fixed = "Fixed (u₁=0, u₂=0)"
    case rollerX = "Roller X (fix u₂)"
    case rollerY = "Roller Y (fix u₁)"
    case prescribedDisp = "Prescribed (u₁, u₂)"
    case prescribedRadial = "Radial (u_r, u_θ)"
    case free = "Free"

    public var id: String { rawValue }
}

/// One boundary condition rule attached to a side, box region, or circular boundary.
public struct GeometryBCRule2D: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var enabled: Bool
    public var selector: BoundarySideSelector
    public var kind: BoundaryConditionKind
    /// Unit lifting displacement scaled by continuation parameter `mu` (e.g., `u_1 = mu * u1Value`).
    public var u1Value: Double
    public var u2Value: Double
    public var fixWz: Bool
    public var tol: Double
    public var boxXMin: Double
    public var boxXMax: Double
    public var boxYMin: Double
    public var boxYMax: Double
    public var circleCx: Double
    public var circleCy: Double
    public var circleR: Double
    public var label: String

    public init(
        id: UUID = UUID(),
        enabled: Bool = true,
        selector: BoundarySideSelector = .left,
        kind: BoundaryConditionKind = .fixed,
        u1Value: Double = 0.0,
        u2Value: Double = 0.0,
        fixWz: Bool = true,
        tol: Double = 0.03,
        boxXMin: Double = 0.0,
        boxXMax: Double = 0.2,
        boxYMin: Double = 0.0,
        boxYMax: Double = 0.2,
        circleCx: Double = 0.5,
        circleCy: Double = 0.5,
        circleR: Double = 0.15,
        label: String = ""
    ) {
        self.id = id
        self.enabled = enabled
        self.selector = selector
        self.kind = kind
        self.u1Value = u1Value
        self.u2Value = u2Value
        self.fixWz = fixWz
        self.tol = tol
        self.boxXMin = boxXMin
        self.boxXMax = boxXMax
        self.boxYMin = boxYMin
        self.boxYMax = boxYMax
        self.circleCx = circleCx
        self.circleCy = circleCy
        self.circleR = circleR
        self.label = label
    }

    enum CodingKeys: String, CodingKey {
        case id, enabled, selector, kind, u1Value, u2Value, fixWz, tol
        case boxXMin, boxXMax, boxYMin, boxYMax, circleCx, circleCy, circleR, label
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        selector = try c.decodeIfPresent(BoundarySideSelector.self, forKey: .selector) ?? .left
        kind = try c.decodeIfPresent(BoundaryConditionKind.self, forKey: .kind) ?? .fixed
        u1Value = try c.decodeIfPresent(Double.self, forKey: .u1Value) ?? 0.0
        u2Value = try c.decodeIfPresent(Double.self, forKey: .u2Value) ?? 0.0
        fixWz = try c.decodeIfPresent(Bool.self, forKey: .fixWz) ?? true
        tol = try c.decodeIfPresent(Double.self, forKey: .tol) ?? 0.03
        boxXMin = try c.decodeIfPresent(Double.self, forKey: .boxXMin) ?? 0.0
        boxXMax = try c.decodeIfPresent(Double.self, forKey: .boxXMax) ?? 0.2
        boxYMin = try c.decodeIfPresent(Double.self, forKey: .boxYMin) ?? 0.0
        boxYMax = try c.decodeIfPresent(Double.self, forKey: .boxYMax) ?? 0.2
        circleCx = try c.decodeIfPresent(Double.self, forKey: .circleCx) ?? 0.5
        circleCy = try c.decodeIfPresent(Double.self, forKey: .circleCy) ?? 0.5
        circleR = try c.decodeIfPresent(Double.self, forKey: .circleR) ?? 0.15
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
    }
}

/// Bilayer substrate/film carving semantics when custom geometry is enabled.
public enum BilayerGeometryMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case matchedCarved = "Matched Carved Film & Substrate"
    case patternedFilmOnContinuousSubstrate = "Patterned Film on Continuous Substrate"

    public var id: String { rawValue }
}

/// Controls how the thin film's boundary conditions are prescribed when a substrate is active.
public enum FilmBCMode2D: String, CaseIterable, Codable, Sendable, Identifiable {
    case freeEdges = "Free (Shear-Lag)"
    case matchSubstrate = "Match Substrate"
    case custom = "Custom Film"

    public var id: String { rawValue }
}

/// Eight ready-to-run continuum benchmark presets.
public enum MacroscopicGeometryPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case rectangle = "Rectangle"
    case plateWithHole = "Plate with Hole"
    case dogbone = "Dogbone"
    case sent = "SENT"
    case dent = "DENT"
    case lPanel = "L-Panel"
    case brazilianDisk = "Brazilian Disk"
    case patternedIsland = "Patterned Island"

    public var id: String { rawValue }
}

/// Full Codable specification of a 2D continuum geometry, cutouts, pre-cracks, and boundary conditions.
public struct MacroscopicGeometryConfig2D: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var preset: MacroscopicGeometryPreset
    public var shape: MacroscopicShapeKind
    public var cornerRadius: Double
    public var dogboneGaugeFraction: Double
    public var dogboneGaugeWidthRatio: Double
    public var dogboneFilletRadius: Double
    public var lCutFractionX: Double
    public var lCutFractionY: Double
    public var tStemWidthRatio: Double
    public var tFlangeHeightRatio: Double
    public var diskRadius: Double
    public var polygonVertices: [Point2D]
    public var cutouts: [GeometryCutout2D]
    public var preCracks: [GeometryPreCrack2D]
    public var bcRules: [GeometryBCRule2D]
    public var filmBCMode: FilmBCMode2D
    public var filmBCRules: [GeometryBCRule2D]
    public var bilayerMode: BilayerGeometryMode
    public var snapBoundaryToSDF: Bool
    public var sdfSmoothPasses: Int
    public var elementTopology: ElementTopology2D
    public var triRefinementRatio: Double
    public var triGradingRate: Double
    public var triRefineCrackTips: Bool
    public var triRefineCutouts: Bool
    public var triRefineCurvedBoundaries: Bool
    public var triRefineGrainBoundaries: Bool
    public var triSmoothPasses: Int
    public var refinementZones: [RefinementZone2D]

    public init(
        enabled: Bool = false,
        preset: MacroscopicGeometryPreset = .plateWithHole,
        shape: MacroscopicShapeKind = .rectangle,
        cornerRadius: Double = 0.08,
        dogboneGaugeFraction: Double = 0.45,
        dogboneGaugeWidthRatio: Double = 0.46,
        dogboneFilletRadius: Double = 0.14,
        lCutFractionX: Double = 0.55,
        lCutFractionY: Double = 0.55,
        tStemWidthRatio: Double = 0.36,
        tFlangeHeightRatio: Double = 0.32,
        diskRadius: Double = 0.48,
        polygonVertices: [Point2D] = [
            Point2D(x: 0.0, y: 0.0),
            Point2D(x: 1.0, y: 0.0),
            Point2D(x: 1.0, y: 1.0),
            Point2D(x: 0.0, y: 1.0)
        ],
        cutouts: [GeometryCutout2D] = [
            GeometryCutout2D(kind: .circle, enabled: true, cx: 0.5, cy: 0.5, rx: 0.16, ry: 0.16)
        ],
        preCracks: [GeometryPreCrack2D] = [],
        bcRules: [GeometryBCRule2D] = [
            GeometryBCRule2D(selector: .left, kind: .fixed, u1Value: 0.0, u2Value: 0.0, label: "Clamp Left"),
            GeometryBCRule2D(selector: .right, kind: .prescribedDisp, u1Value: 1.0, u2Value: 0.0, label: "Pull Right")
        ],
        filmBCMode: FilmBCMode2D = .freeEdges,
        filmBCRules: [GeometryBCRule2D] = [],
        bilayerMode: BilayerGeometryMode = .patternedFilmOnContinuousSubstrate,
        snapBoundaryToSDF: Bool = true,
        sdfSmoothPasses: Int = 4,
        elementTopology: ElementTopology2D = .q1Quad,
        triRefinementRatio: Double = 3.0,
        triGradingRate: Double = 1.35,
        triRefineCrackTips: Bool = true,
        triRefineCutouts: Bool = true,
        triRefineCurvedBoundaries: Bool = true,
        triRefineGrainBoundaries: Bool = true,
        triSmoothPasses: Int = 6,
        refinementZones: [RefinementZone2D] = []
    ) {
        self.enabled = enabled
        self.preset = preset
        self.shape = shape
        self.cornerRadius = cornerRadius
        self.dogboneGaugeFraction = dogboneGaugeFraction
        self.dogboneGaugeWidthRatio = dogboneGaugeWidthRatio
        self.dogboneFilletRadius = dogboneFilletRadius
        self.lCutFractionX = lCutFractionX
        self.lCutFractionY = lCutFractionY
        self.tStemWidthRatio = tStemWidthRatio
        self.tFlangeHeightRatio = tFlangeHeightRatio
        self.diskRadius = diskRadius
        self.polygonVertices = polygonVertices
        self.cutouts = cutouts
        self.preCracks = preCracks
        self.bcRules = bcRules
        self.filmBCMode = filmBCMode
        self.filmBCRules = filmBCRules
        self.bilayerMode = bilayerMode
        self.snapBoundaryToSDF = snapBoundaryToSDF
        self.sdfSmoothPasses = sdfSmoothPasses
        self.elementTopology = elementTopology
        self.triRefinementRatio = triRefinementRatio
        self.triGradingRate = triGradingRate
        self.triRefineCrackTips = triRefineCrackTips
        self.triRefineCutouts = triRefineCutouts
        self.triRefineCurvedBoundaries = triRefineCurvedBoundaries
        self.triRefineGrainBoundaries = triRefineGrainBoundaries
        self.triSmoothPasses = triSmoothPasses
        self.refinementZones = refinementZones
    }

    enum CodingKeys: String, CodingKey {
        case enabled, preset, shape, cornerRadius
        case dogboneGaugeFraction, dogboneGaugeWidthRatio, dogboneFilletRadius
        case lCutFractionX, lCutFractionY, tStemWidthRatio, tFlangeHeightRatio
        case diskRadius, polygonVertices, cutouts, preCracks, bcRules
        case filmBCMode, filmBCRules
        case bilayerMode, snapBoundaryToSDF, sdfSmoothPasses
        case elementTopology, triRefinementRatio, triGradingRate
        case triRefineCrackTips, triRefineCutouts, triRefineCurvedBoundaries, triRefineGrainBoundaries
        case triSmoothPasses, refinementZones
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        preset = try c.decodeIfPresent(MacroscopicGeometryPreset.self, forKey: .preset) ?? .plateWithHole
        shape = try c.decodeIfPresent(MacroscopicShapeKind.self, forKey: .shape) ?? .rectangle
        cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 0.08
        dogboneGaugeFraction = try c.decodeIfPresent(Double.self, forKey: .dogboneGaugeFraction) ?? 0.45
        dogboneGaugeWidthRatio = try c.decodeIfPresent(Double.self, forKey: .dogboneGaugeWidthRatio) ?? 0.46
        dogboneFilletRadius = try c.decodeIfPresent(Double.self, forKey: .dogboneFilletRadius) ?? 0.14
        lCutFractionX = try c.decodeIfPresent(Double.self, forKey: .lCutFractionX) ?? 0.55
        lCutFractionY = try c.decodeIfPresent(Double.self, forKey: .lCutFractionY) ?? 0.55
        tStemWidthRatio = try c.decodeIfPresent(Double.self, forKey: .tStemWidthRatio) ?? 0.36
        tFlangeHeightRatio = try c.decodeIfPresent(Double.self, forKey: .tFlangeHeightRatio) ?? 0.32
        diskRadius = try c.decodeIfPresent(Double.self, forKey: .diskRadius) ?? 0.48
        polygonVertices = try c.decodeIfPresent([Point2D].self, forKey: .polygonVertices) ?? [
            Point2D(x: 0.0, y: 0.0), Point2D(x: 1.0, y: 0.0), Point2D(x: 1.0, y: 1.0), Point2D(x: 0.0, y: 1.0)
        ]
        cutouts = try c.decodeIfPresent([GeometryCutout2D].self, forKey: .cutouts) ?? []
        preCracks = try c.decodeIfPresent([GeometryPreCrack2D].self, forKey: .preCracks) ?? []
        bcRules = try c.decodeIfPresent([GeometryBCRule2D].self, forKey: .bcRules) ?? []
        let decodedBilayer = try c.decodeIfPresent(BilayerGeometryMode.self, forKey: .bilayerMode) ?? .patternedFilmOnContinuousSubstrate
        bilayerMode = decodedBilayer
        filmBCMode = try c.decodeIfPresent(FilmBCMode2D.self, forKey: .filmBCMode)
            ?? ((decodedBilayer == .patternedFilmOnContinuousSubstrate) ? .freeEdges : .matchSubstrate)
        filmBCRules = try c.decodeIfPresent([GeometryBCRule2D].self, forKey: .filmBCRules) ?? []
        snapBoundaryToSDF = try c.decodeIfPresent(Bool.self, forKey: .snapBoundaryToSDF) ?? true
        sdfSmoothPasses = try c.decodeIfPresent(Int.self, forKey: .sdfSmoothPasses) ?? 4
        elementTopology = try c.decodeIfPresent(ElementTopology2D.self, forKey: .elementTopology) ?? .q1Quad
        triRefinementRatio = try c.decodeIfPresent(Double.self, forKey: .triRefinementRatio) ?? 3.0
        triGradingRate = try c.decodeIfPresent(Double.self, forKey: .triGradingRate) ?? 1.35
        triRefineCrackTips = try c.decodeIfPresent(Bool.self, forKey: .triRefineCrackTips) ?? true
        triRefineCutouts = try c.decodeIfPresent(Bool.self, forKey: .triRefineCutouts) ?? true
        triRefineCurvedBoundaries = try c.decodeIfPresent(Bool.self, forKey: .triRefineCurvedBoundaries) ?? true
        triRefineGrainBoundaries = try c.decodeIfPresent(Bool.self, forKey: .triRefineGrainBoundaries) ?? true
        triSmoothPasses = try c.decodeIfPresent(Int.self, forKey: .triSmoothPasses) ?? 6
        refinementZones = try c.decodeIfPresent([RefinementZone2D].self, forKey: .refinementZones) ?? []
    }

    /// Build a standard preset configuration with sensible continuum cutouts, cracks, and BCs.
    public static func preset(_ kind: MacroscopicGeometryPreset, lx: Double = 1.0, ly: Double? = nil, enabled: Bool = true) -> MacroscopicGeometryConfig2D {
        switch kind {
        case .rectangle:
            return MacroscopicGeometryConfig2D(
                enabled: enabled, preset: .rectangle, shape: .rectangle,
                cutouts: [], preCracks: [],
                bcRules: [
                    GeometryBCRule2D(selector: .left, kind: .fixed, u1Value: 0.0, u2Value: 0.0, label: "Left Fixed"),
                    GeometryBCRule2D(selector: .right, kind: .prescribedDisp, u1Value: lx, u2Value: 0.0, label: "Right Pull")
                ],
                bilayerMode: .matchedCarved, snapBoundaryToSDF: false, sdfSmoothPasses: 0
            )
        case .plateWithHole:
            return MacroscopicGeometryConfig2D(
                enabled: enabled, preset: .plateWithHole, shape: .rectangle,
                cutouts: [
                    GeometryCutout2D(kind: .circle, enabled: true, cx: 0.5, cy: 0.5, rx: 0.16, ry: 0.16)
                ],
                preCracks: [],
                bcRules: [
                    GeometryBCRule2D(selector: .left, kind: .fixed, u1Value: 0.0, u2Value: 0.0, label: "Left Clamp"),
                    GeometryBCRule2D(selector: .right, kind: .prescribedDisp, u1Value: lx, u2Value: 0.0, label: "Right Pull")
                ],
                bilayerMode: .matchedCarved, snapBoundaryToSDF: true, sdfSmoothPasses: 4
            )
        case .dogbone:
            return MacroscopicGeometryConfig2D(
                enabled: enabled, preset: .dogbone, shape: .dogbone,
                dogboneGaugeFraction: 0.42, dogboneGaugeWidthRatio: 0.48, dogboneFilletRadius: 0.15,
                cutouts: [], preCracks: [],
                bcRules: [
                    GeometryBCRule2D(selector: .left, kind: .fixed, u1Value: 0.0, u2Value: 0.0, label: "Left Grip"),
                    GeometryBCRule2D(selector: .right, kind: .prescribedDisp, u1Value: lx, u2Value: 0.0, label: "Right Grip")
                ],
                bilayerMode: .matchedCarved, snapBoundaryToSDF: true, sdfSmoothPasses: 4
            )
        case .sent:
            return MacroscopicGeometryConfig2D(
                enabled: enabled, preset: .sent, shape: .rectangle,
                cutouts: [],
                preCracks: [
                    GeometryPreCrack2D(enabled: true, mode: .nodeSplit, x1: 0.0, y1: 0.5, x2: 0.25, y2: 0.5)
                ],
                bcRules: [
                    GeometryBCRule2D(selector: .bottom, kind: .fixed, u1Value: 0.0, u2Value: 0.0, label: "Bottom Fix"),
                    GeometryBCRule2D(selector: .top, kind: .prescribedDisp, u1Value: 0.0, u2Value: 1.0, label: "Top Pull")
                ],
                bilayerMode: .matchedCarved, snapBoundaryToSDF: false, sdfSmoothPasses: 0
            )
        case .dent:
            return MacroscopicGeometryConfig2D(
                enabled: enabled, preset: .dent, shape: .rectangle,
                cutouts: [
                    GeometryCutout2D(kind: .vNotch, enabled: true, cx: 0.5, cy: 0.0, rx: 0.14, ry: 0.06, edge: "bottom"),
                    GeometryCutout2D(kind: .vNotch, enabled: true, cx: 0.5, cy: 1.0, rx: 0.14, ry: 0.06, edge: "top")
                ],
                preCracks: [],
                bcRules: [
                    GeometryBCRule2D(selector: .left, kind: .fixed, u1Value: 0.0, u2Value: 0.0, label: "Left Clamp"),
                    GeometryBCRule2D(selector: .right, kind: .prescribedDisp, u1Value: lx, u2Value: 0.0, label: "Right Pull")
                ],
                bilayerMode: .matchedCarved, snapBoundaryToSDF: true, sdfSmoothPasses: 3
            )
        case .lPanel:
            return MacroscopicGeometryConfig2D(
                enabled: enabled, preset: .lPanel, shape: .lShape,
                lCutFractionX: 0.55, lCutFractionY: 0.55,
                cutouts: [], preCracks: [],
                bcRules: [
                    GeometryBCRule2D(
                        selector: .box, kind: .fixed, u1Value: 0.0, u2Value: 0.0,
                        boxXMin: 0.0, boxXMax: 0.45, boxYMin: 0.0, boxYMax: 0.05, label: "Leg Base Fixed"
                    ),
                    GeometryBCRule2D(selector: .right, kind: .prescribedDisp, u1Value: 0.0, u2Value: 1.0, label: "Arm Pull Up")
                ],
                bilayerMode: .matchedCarved, snapBoundaryToSDF: true, sdfSmoothPasses: 3
            )
        case .brazilianDisk:
            let rNorm = 0.48
            let minL = min(lx, ly ?? lx)
            return MacroscopicGeometryConfig2D(
                enabled: enabled, preset: .brazilianDisk, shape: .disk,
                diskRadius: rNorm,
                cutouts: [], preCracks: [],
                bcRules: [
                    GeometryBCRule2D(
                        selector: .circleBoundary, kind: .prescribedRadial, u1Value: rNorm * minL, u2Value: 0.0,
                        tol: 0.05, circleCx: 0.5, circleCy: 0.5, circleR: rNorm, label: "Radial Rim"
                    )
                ],
                bilayerMode: .matchedCarved, snapBoundaryToSDF: true, sdfSmoothPasses: 4
            )
        case .patternedIsland:
            return MacroscopicGeometryConfig2D(
                enabled: enabled, preset: .patternedIsland, shape: .dogbone,
                dogboneGaugeFraction: 0.45, dogboneGaugeWidthRatio: 0.45, dogboneFilletRadius: 0.14,
                cutouts: [
                    GeometryCutout2D(kind: .circle, enabled: true, cx: 0.5, cy: 0.5, rx: 0.11, ry: 0.11)
                ],
                preCracks: [],
                bcRules: [
                    GeometryBCRule2D(selector: .left, kind: .fixed, u1Value: 0.0, u2Value: 0.0, label: "Sub Left Fix"),
                    GeometryBCRule2D(selector: .right, kind: .prescribedDisp, u1Value: lx, u2Value: 0.0, label: "Sub Right Pull")
                ],
                bilayerMode: .patternedFilmOnContinuousSubstrate, snapBoundaryToSDF: true, sdfSmoothPasses: 4
            )
        }
    }

    public func cacheSignature(nx: Int, ny: Int, lx: Double, ly: Double) -> String {
        var h = Hasher()
        h.combine(enabled)
        h.combine(preset)
        h.combine(shape)
        h.combine(nx); h.combine(ny)
        h.combine(lx.bitPattern); h.combine(ly.bitPattern)
        h.combine(cornerRadius.bitPattern)
        h.combine(dogboneGaugeFraction.bitPattern)
        h.combine(dogboneGaugeWidthRatio.bitPattern)
        h.combine(dogboneFilletRadius.bitPattern)
        h.combine(lCutFractionX.bitPattern)
        h.combine(lCutFractionY.bitPattern)
        h.combine(tStemWidthRatio.bitPattern)
        h.combine(tFlangeHeightRatio.bitPattern)
        h.combine(diskRadius.bitPattern)
        h.combine(polygonVertices.count)
        for p in polygonVertices { h.combine(p.x.bitPattern); h.combine(p.y.bitPattern) }
        h.combine(cutouts.count)
        for c in cutouts {
            h.combine(c.enabled); h.combine(c.kind)
            h.combine(c.cx.bitPattern); h.combine(c.cy.bitPattern)
            h.combine(c.rx.bitPattern); h.combine(c.ry.bitPattern)
            h.combine(c.cornerRadius.bitPattern); h.combine(c.rotationDeg.bitPattern)
            h.combine(c.edge)
            h.combine(c.vertices.count)
            for v in c.vertices { h.combine(v.x.bitPattern); h.combine(v.y.bitPattern) }
        }
        h.combine(preCracks.count)
        for p in preCracks {
            h.combine(p.enabled); h.combine(p.mode)
            h.combine(p.x1.bitPattern); h.combine(p.y1.bitPattern)
            h.combine(p.x2.bitPattern); h.combine(p.y2.bitPattern)
            h.combine(p.pinRadiusFactor.bitPattern)
        }
        h.combine(bcRules.count)
        for r in bcRules {
            h.combine(r.enabled); h.combine(r.selector); h.combine(r.kind)
            h.combine(r.u1Value.bitPattern); h.combine(r.u2Value.bitPattern)
            h.combine(r.fixWz); h.combine(r.tol.bitPattern)
            h.combine(r.boxXMin.bitPattern); h.combine(r.boxXMax.bitPattern)
            h.combine(r.boxYMin.bitPattern); h.combine(r.boxYMax.bitPattern)
            h.combine(r.circleCx.bitPattern); h.combine(r.circleCy.bitPattern); h.combine(r.circleR.bitPattern)
        }
        h.combine(filmBCMode)
        h.combine(filmBCRules.count)
        for r in filmBCRules {
            h.combine(r.enabled); h.combine(r.selector); h.combine(r.kind)
            h.combine(r.u1Value.bitPattern); h.combine(r.u2Value.bitPattern)
            h.combine(r.fixWz); h.combine(r.tol.bitPattern)
            h.combine(r.boxXMin.bitPattern); h.combine(r.boxXMax.bitPattern)
            h.combine(r.boxYMin.bitPattern); h.combine(r.boxYMax.bitPattern)
            h.combine(r.circleCx.bitPattern); h.combine(r.circleCy.bitPattern); h.combine(r.circleR.bitPattern)
        }
        h.combine(bilayerMode)
        h.combine(snapBoundaryToSDF)
        h.combine(sdfSmoothPasses)
        h.combine(elementTopology)
        h.combine(triRefinementRatio.bitPattern)
        h.combine(triGradingRate.bitPattern)
        h.combine(triRefineCrackTips)
        h.combine(triRefineCutouts)
        h.combine(triRefineCurvedBoundaries)
        h.combine(triRefineGrainBoundaries)
        h.combine(triSmoothPasses)
        h.combine(refinementZones.count)
        for z in refinementZones {
            h.combine(z.enabled); h.combine(z.kind)
            h.combine(z.cx.bitPattern); h.combine(z.cy.bitPattern)
            h.combine(z.width.bitPattern); h.combine(z.height.bitPattern)
            h.combine(z.radius.bitPattern); h.combine(z.angleDeg.bitPattern)
            h.combine(z.refinementRatio.bitPattern)
        }
        return String(UInt64(bitPattern: Int64(h.finalize())), radix: 16)
    }
}

// MARK: - Signed Distance Evaluator

extension MacroscopicGeometryConfig2D {

    /// Exact (or bounded Euclidean) signed distance `phi(x, y)` in physical coordinates (`phi <= 0` inside solid).
    public func signedDistance(x: Double, y: Double, lx: Double, ly: Double) -> Double {
        let safeLx = max(1e-6, lx)
        let safeLy = max(1e-6, ly)
        var dOuter = baseOuterSignedDistance(x: x, y: y, lx: safeLx, ly: safeLy)

        for cut in cutouts where cut.enabled {
            let dc = cutoutSignedDistance(cut, x: x, y: y, lx: safeLx, ly: safeLy)
            // Boolean subtraction: A \ B -> max(d_A, -d_B)
            dOuter = max(dOuter, -dc)
        }
        return dOuter
    }

    /// Central-difference outward unit gradient of the signed distance field.
    public func sdfGradient(x: Double, y: Double, lx: Double, ly: Double, eps: Double) -> (nx: Double, ny: Double) {
        let h = max(1e-6, eps)
        let fx = (signedDistance(x: x + h, y: y, lx: lx, ly: ly) - signedDistance(x: x - h, y: y, lx: lx, ly: ly)) / (2.0 * h)
        let fy = (signedDistance(x: x, y: y + h, lx: lx, ly: ly) - signedDistance(x: x, y: y - h, lx: lx, ly: ly)) / (2.0 * h)
        let len = hypot(fx, fy)
        if len > 1e-14 {
            return (fx / len, fy / len)
        }
        return (0.0, 0.0)
    }

    func baseOuterSignedDistance(x: Double, y: Double, lx: Double, ly: Double) -> Double {
        let cx = 0.5 * lx
        let cy = 0.5 * ly
        let minL = min(lx, ly)
        switch shape {
        case .rectangle:
            return Self.sdBox(px: x - cx, py: y - cy, hx: 0.5 * lx, hy: 0.5 * ly)
        case .roundedRectangle:
            let r = min(max(0.0, cornerRadius) * minL, 0.45 * minL)
            return Self.sdBox(px: x - cx, py: y - cy, hx: 0.5 * lx - r, hy: 0.5 * ly - r) - r
        case .dogbone:
            let dBox = Self.sdBox(px: x - cx, py: y - cy, hx: 0.5 * lx, hy: 0.5 * ly)
            let halfG = 0.5 * lx * min(0.75, max(0.15, dogboneGaugeFraction))
            let halfW = 0.5 * ly * min(0.92, max(0.22, dogboneGaugeWidthRatio))
            let maxShoulder = max(1e-4, 0.5 * lx - halfG)
            let rFil = min(max(1e-4, dogboneFilletRadius * minL), 0.92 * maxShoulder)
            let notchHx = halfG + rFil
            let notchHy = 1.5 * ly
            let dTop = Self.sdRoundedBox(
                px: x - cx, py: y - (cy + halfW + notchHy),
                hx: notchHx, hy: notchHy, r: min(rFil, min(notchHx, notchHy))
            )
            let dBot = Self.sdRoundedBox(
                px: x - cx, py: y - (cy - halfW - notchHy),
                hx: notchHx, hy: notchHy, r: min(rFil, min(notchHx, notchHy))
            )
            return max(dBox, max(-dTop, -dBot))
        case .lShape:
            let cxCut = lx * (1.0 - min(0.85, max(0.15, lCutFractionX)))
            let cyCut = ly * (1.0 - min(0.85, max(0.15, lCutFractionY)))
            let poly: [Point2D] = [
                Point2D(x: 0.0, y: 0.0),
                Point2D(x: lx, y: 0.0),
                Point2D(x: lx, y: cyCut),
                Point2D(x: cxCut, y: cyCut),
                Point2D(x: cxCut, y: ly),
                Point2D(x: 0.0, y: ly)
            ]
            return Self.sdPolygon(px: x, py: y, vertices: poly)
        case .tShape:
            let stemW = lx * min(0.85, max(0.15, tStemWidthRatio))
            let flangeH = ly * min(0.80, max(0.15, tFlangeHeightRatio))
            let xLo = 0.5 * (lx - stemW)
            let xHi = 0.5 * (lx + stemW)
            let yShoulder = ly - flangeH
            let poly: [Point2D] = [
                Point2D(x: xLo, y: 0.0),
                Point2D(x: xHi, y: 0.0),
                Point2D(x: xHi, y: yShoulder),
                Point2D(x: lx, y: yShoulder),
                Point2D(x: lx, y: ly),
                Point2D(x: 0.0, y: ly),
                Point2D(x: 0.0, y: yShoulder),
                Point2D(x: xLo, y: yShoulder)
            ]
            return Self.sdPolygon(px: x, py: y, vertices: poly)
        case .disk:
            let r = min(0.495, max(0.08, diskRadius)) * minL
            return hypot(x - cx, y - cy) - r
        case .polygon:
            let pts = polygonVertices.map { Point2D(x: $0.x * lx, y: $0.y * ly) }
            if pts.count >= 3 {
                return Self.sdPolygon(px: x, py: y, vertices: pts)
            }
            return Self.sdBox(px: x - cx, py: y - cy, hx: 0.5 * lx, hy: 0.5 * ly)
        }
    }

    func cutoutSignedDistance(_ cut: GeometryCutout2D, x: Double, y: Double, lx: Double, ly: Double) -> Double {
        let pxCenter = cut.cx * lx
        let pyCenter = cut.cy * ly
        let minL = min(lx, ly)
        let ang = -cut.rotationDeg * Double.pi / 180.0
        let c = cos(ang), s = sin(ang)
        let dx = x - pxCenter
        let dy = y - pyCenter
        let rxLoc = c * dx - s * dy
        let ryLoc = s * dx + c * dy

        switch cut.kind {
        case .circle:
            let r = max(1e-5, cut.rx * minL)
            return hypot(rxLoc, ryLoc) - r
        case .ellipse:
            let a = max(1e-5, cut.rx * minL)
            let b = max(1e-5, cut.ry * minL)
            let qx = abs(rxLoc) / a
            let qy = abs(ryLoc) / b
            let k0 = hypot(qx, qy)
            if k0 < 1e-12 { return -min(a, b) }
            let k1 = hypot(rxLoc / (a * a), ryLoc / (b * b))
            return k0 * (k0 - 1.0) / max(1e-12, k1)
        case .roundedBox:
            let hx = max(1e-5, cut.rx * lx)
            let hy = max(1e-5, cut.ry * ly)
            let r = min(max(0.0, cut.cornerRadius * minL), 0.95 * min(hx, hy))
            return Self.sdRoundedBox(px: rxLoc, py: ryLoc, hx: hx, hy: hy, r: r)
        case .polygon:
            let pts = cut.vertices.map { Point2D(x: $0.x * lx, y: $0.y * ly) }
            if pts.count >= 3 {
                return Self.sdPolygon(px: x, py: y, vertices: pts)
            }
            return 1.0
        case .vNotch:
            let depth = max(1e-5, cut.rx * minL)
            let halfMouth = max(1e-5, cut.ry * minL)
            let pad = 0.05 * minL
            let tri: [Point2D]
            switch cut.edge.lowercased() {
            case "right":
                let ym = cut.cy * ly
                tri = [
                    Point2D(x: lx + pad, y: ym - halfMouth * (1.0 + pad / depth)),
                    Point2D(x: lx + pad, y: ym + halfMouth * (1.0 + pad / depth)),
                    Point2D(x: lx - depth, y: ym)
                ]
            case "bottom":
                let xm = cut.cx * lx
                tri = [
                    Point2D(x: xm - halfMouth * (1.0 + pad / depth), y: -pad),
                    Point2D(x: xm + halfMouth * (1.0 + pad / depth), y: -pad),
                    Point2D(x: xm, y: depth)
                ]
            case "top":
                let xm = cut.cx * lx
                tri = [
                    Point2D(x: xm + halfMouth * (1.0 + pad / depth), y: ly + pad),
                    Point2D(x: xm - halfMouth * (1.0 + pad / depth), y: ly + pad),
                    Point2D(x: xm, y: ly - depth)
                ]
            default: // "left"
                let ym = cut.cy * ly
                tri = [
                    Point2D(x: -pad, y: ym + halfMouth * (1.0 + pad / depth)),
                    Point2D(x: -pad, y: ym - halfMouth * (1.0 + pad / depth)),
                    Point2D(x: depth, y: ym)
                ]
            }
            return Self.sdPolygon(px: x, py: y, vertices: tri)
        }
    }

    @inline(__always)
    private static func sdBox(px: Double, py: Double, hx: Double, hy: Double) -> Double {
        let dx = abs(px) - hx
        let dy = abs(py) - hy
        return hypot(max(dx, 0.0), max(dy, 0.0)) + min(max(dx, dy), 0.0)
    }

    @inline(__always)
    private static func sdRoundedBox(px: Double, py: Double, hx: Double, hy: Double, r: Double) -> Double {
        let rc = min(max(0.0, r), min(hx, hy))
        return sdBox(px: px, py: py, hx: hx - rc, hy: hy - rc) - rc
    }

    /// Exact signed distance to a simple closed polygon (Inigo Quilez exact polygon SDF).
    private static func sdPolygon(px: Double, py: Double, vertices v: [Point2D]) -> Double {
        let n = v.count
        guard n >= 3 else { return 1.0 }
        var d2 = (px - v[0].x) * (px - v[0].x) + (py - v[0].y) * (py - v[0].y)
        var s = 1.0
        var j = n - 1
        for i in 0..<n {
            let ex = v[j].x - v[i].x
            let ey = v[j].y - v[i].y
            let wx = px - v[i].x
            let wy = py - v[i].y
            let denom = ex * ex + ey * ey
            let t = denom > 1e-24 ? min(1.0, max(0.0, (wx * ex + wy * ey) / denom)) : 0.0
            let bx = wx - ex * t
            let by = wy - ey * t
            let segD2 = bx * bx + by * by
            if segD2 < d2 { d2 = segD2 }

            let c0 = (py >= v[i].y)
            let c1 = (py < v[j].y)
            let c2 = (ex * wy > ey * wx)
            if (c0 && c1 && c2) || (!c0 && !c1 && !c2) {
                s = -s
            }
            j = i
        }
        return s * sqrt(d2)
    }
}

// MARK: - Build Results & Mesher

/// Built single-layer unstructured `QuadMesh2D` plus crack pins, plate `w_z` pins, and quality metrics.
public struct MacroscopicMeshBuildResult: Sendable {
    public let mesh: QuadMesh2D
    public let pinnedDamageNodes: [Int]
    public let fixedWzNodes: [Bool]
    public let bcRuleMatchedCounts: [Int]
    public let filmBCRuleMatchedCounts: [Int]
    public let subFixedU1Nodes: [Bool]
    public let subFixedU2Nodes: [Bool]
    public let subU0_1: [Double]?
    public let subU0_2: [Double]?
    public let elementCount: Int
    public let vertexCount: Int
    public let minDetJRatio: Double
    public let triQuality: TriMeshQualityStats?

    public init(
        mesh: QuadMesh2D,
        pinnedDamageNodes: [Int],
        fixedWzNodes: [Bool],
        bcRuleMatchedCounts: [Int] = [],
        filmBCRuleMatchedCounts: [Int] = [],
        subFixedU1Nodes: [Bool] = [],
        subFixedU2Nodes: [Bool] = [],
        subU0_1: [Double]? = nil,
        subU0_2: [Double]? = nil,
        elementCount: Int,
        vertexCount: Int,
        minDetJRatio: Double,
        triQuality: TriMeshQualityStats? = nil
    ) {
        self.mesh = mesh
        self.pinnedDamageNodes = pinnedDamageNodes
        self.fixedWzNodes = fixedWzNodes
        self.bcRuleMatchedCounts = bcRuleMatchedCounts
        self.filmBCRuleMatchedCounts = filmBCRuleMatchedCounts
        self.subFixedU1Nodes = subFixedU1Nodes
        self.subFixedU2Nodes = subFixedU2Nodes
        self.subU0_1 = subU0_1
        self.subU0_2 = subU0_2
        self.elementCount = elementCount
        self.vertexCount = vertexCount
        self.minDetJRatio = minDetJRatio
        self.triQuality = triQuality
    }
}

/// Built conformal bilayer film + substrate unstructured meshes and element map.
public struct MacroscopicBilayerBuildResult: Sendable {
    public let filmMesh: QuadMesh2D
    public let subMesh: QuadMesh2D
    public let filmToSubElement: [Int]
    public let pinnedDamageNodes: [Int]
    public let fixedWzNodes: [Bool]
    public let bcRuleMatchedCounts: [Int]
    public let filmBCRuleMatchedCounts: [Int]
    public let minDetJRatio: Double
    public let triQuality: TriMeshQualityStats?

    public init(
        filmMesh: QuadMesh2D,
        subMesh: QuadMesh2D,
        filmToSubElement: [Int],
        pinnedDamageNodes: [Int],
        fixedWzNodes: [Bool],
        bcRuleMatchedCounts: [Int] = [],
        filmBCRuleMatchedCounts: [Int] = [],
        minDetJRatio: Double,
        triQuality: TriMeshQualityStats? = nil
    ) {
        self.filmMesh = filmMesh
        self.subMesh = subMesh
        self.filmToSubElement = filmToSubElement
        self.pinnedDamageNodes = pinnedDamageNodes
        self.fixedWzNodes = fixedWzNodes
        self.bcRuleMatchedCounts = bcRuleMatchedCounts
        self.filmBCRuleMatchedCounts = filmBCRuleMatchedCounts
        self.minDetJRatio = minDetJRatio
        self.triQuality = triQuality
    }
}

/// Generates boundary-snapped, topologically cracked, harmonically lifted all-quad (`Q1`) meshes
/// directly from a `MacroscopicGeometryConfig2D`.
public enum MacroscopicQuadMesher2D {

    private static let gpCoords = [-1.0 / sqrt(3.0), 1.0 / sqrt(3.0)]

    public static func buildSingleLayer(
        config: MacroscopicGeometryConfig2D,
        nx: Int,
        ny: Int,
        lx: Double,
        ly: Double,
        pinRigidModesIfUnconstrained: Bool = true,
        hasSubstrate: Bool = false,
        meshJitter: Double = 0.0,
        meshJitterSeed: UInt64 = 12345,
        polycrystalConfig: PolycrystalConfig2D? = nil
    ) -> MacroscopicMeshBuildResult {
        if config.elementTopology == .p1Tri {
            return TriangularMesher2D.buildSingleLayer(
                config: config, nx: nx, ny: ny, lx: lx, ly: ly,
                pinRigidModesIfUnconstrained: pinRigidModesIfUnconstrained,
                hasSubstrate: hasSubstrate, polycrystalConfig: polycrystalConfig
            )
        }
        let safeNx = max(4, nx)
        let safeNy = max(4, ny)
        let safeLx = max(0.05, lx.isFinite ? lx : 1.0)
        let safeLy = max(0.05, ly.isFinite ? ly : 0.6)

        // 1. Background grid + centroid SDF carving
        let hx = safeLx / Double(safeNx)
        let hy = safeLy / Double(safeNy)
        let hChar = max(hx, hy)

        var activeCells = [[Bool]](repeating: [Bool](repeating: false, count: safeNy), count: safeNx)
        var keptList: [(Int, Int)] = []
        for ix in 0..<safeNx {
            let xc = (Double(ix) + 0.5) * hx
            for iy in 0..<safeNy {
                let yc = (Double(iy) + 0.5) * hy
                if config.signedDistance(x: xc, y: yc, lx: safeLx, ly: safeLy) <= 0.0 {
                    activeCells[ix][iy] = true
                    keptList.append((ix, iy))
                }
            }
        }
        if keptList.isEmpty {
            // Emergency fallback: keep full rectangle so degenerate user shapes never crash the app
            for ix in 0..<safeNx {
                for iy in 0..<safeNy {
                    activeCells[ix][iy] = true
                    keptList.append((ix, iy))
                }
            }
        }

        // 2. Flood-fill largest 4-connected component
        var visited = [[Bool]](repeating: [Bool](repeating: false, count: safeNy), count: safeNx)
        var bestComp: [(Int, Int)] = []
        let dirs = [(1, 0), (-1, 0), (0, 1), (0, -1)]
        for seed in keptList where !visited[seed.0][seed.1] {
            var comp: [(Int, Int)] = [seed]
            visited[seed.0][seed.1] = true
            var head = 0
            while head < comp.count {
                let (cx, cy) = comp[head]
                head += 1
                for (dx, dy) in dirs {
                    let nxI = cx + dx, nyI = cy + dy
                    if nxI >= 0 && nxI < safeNx && nyI >= 0 && nyI < safeNy &&
                       activeCells[nxI][nyI] && !visited[nxI][nyI] {
                        visited[nxI][nyI] = true
                        comp.append((nxI, nyI))
                    }
                }
            }
            if comp.count > bestComp.count {
                bestComp = comp
            }
        }
        bestComp.sort { ($0.0 != $1.0) ? ($0.0 < $1.0) : ($0.1 < $1.1) }

        // 3. Compact grid nodes referenced by the largest component
        var bgToCompact = [Int](repeating: -1, count: (safeNx + 1) * (safeNy + 1))
        var nodeX: [Double] = []
        var nodeY: [Double] = []
        var quads: [(Int, Int, Int, Int)] = []
        quads.reserveCapacity(bestComp.count)

        @inline(__always) func getOrAddBgNode(ix: Int, iy: Int) -> Int {
            let bg = ix * (safeNy + 1) + iy
            if bgToCompact[bg] >= 0 { return bgToCompact[bg] }
            let id = nodeX.count
            bgToCompact[bg] = id
            nodeX.append(Double(ix) * hx)
            nodeY.append(Double(iy) * hy)
            return id
        }

        for (ix, iy) in bestComp {
            let n0 = getOrAddBgNode(ix: ix, iy: iy)
            let n1 = getOrAddBgNode(ix: ix + 1, iy: iy)
            let n2 = getOrAddBgNode(ix: ix + 1, iy: iy + 1)
            let n3 = getOrAddBgNode(ix: ix, iy: iy + 1)
            quads.append((n0, n1, n2, n3))
        }

        // 4. Jacobian-guarded SDF boundary snapping + interior Laplacian smoothing
        if config.snapBoundaryToSDF {
            snapAndSmoothSingle(
                config: config, lx: safeLx, ly: safeLy, hChar: hChar,
                nodeX: &nodeX, nodeY: &nodeY, quads: quads,
                smoothPasses: max(0, min(12, config.sdfSmoothPasses))
            )
        }

        // 4b. Jacobian-guarded interior random mesh jitter
        let safeJitter = min(0.25, max(0.0, meshJitter.isFinite ? meshJitter : 0.0))
        if safeJitter > 0.0 && !quads.isEmpty {
            applyInteriorJitterSingle(
                lx: safeLx, ly: safeLy, hx: hx, hy: hy,
                jitter: safeJitter, seed: meshJitterSeed,
                nodeX: &nodeX, nodeY: &nodeY, quads: quads
            )
        }

        // 4c. Optional Voronoi grain-boundary node snapping
        var didGBSnap = false
        var gbSnapSeeds: [(Double, Double)]? = nil
        if let pCfg = polycrystalConfig?.sanitized(), pCfg.enabled && pCfg.snapMeshToGB && !quads.isEmpty {
            let snapRes = applyInteriorGBSnapSingle(
                polyConfig: pCfg, lx: safeLx, ly: safeLy, hChar: hChar,
                nodeX: &nodeX, nodeY: &nodeY, quads: quads
            )
            didGBSnap = snapRes.didSnap
            gbSnapSeeds = snapRes.lockedSeeds
        }

        // 5. Topological node-split pre-cracks
        for crack in config.preCracks where crack.enabled && crack.mode == .nodeSplit {
            applyNodeSplitCrack(
                crack: crack, lx: safeLx, ly: safeLy,
                nodeX: &nodeX, nodeY: &nodeY, quads: &quads
            )
        }

        // 6. Measure minimum detJ ratio across all 4 GPs
        let minDetRatio = computeMinDetJRatio(nodeX: nodeX, nodeY: nodeY, quads: quads)

        // 7. Damage pins for .damagePin cracks
        let pinnedDamage = collectDamagePinNodes(
            config: config, lx: safeLx, ly: safeLy, hChar: hChar, nodeX: nodeX, nodeY: nodeY
        )

        // 8. Assemble Dirichlet BCs & Harmonic Lifting (supporting separated Substrate vs. Film BCs)
        let bdyNodes = collectBoundaryNodeSet(quads: quads)
        let subBCs = evaluateBCRules(
            rules: config.bcRules, nodeX: nodeX, nodeY: nodeY, bdyNodes: bdyNodes,
            lx: safeLx, ly: safeLy, hx: hx, hy: hy
        )
        let subU0_1 = solveHarmonicLifting(
            nodeX: nodeX, nodeY: nodeY, quads: quads, fixed: subBCs.fixU1, prescribed: subBCs.g1
        )
        let subU0_2 = solveHarmonicLifting(
            nodeX: nodeX, nodeY: nodeY, quads: quads, fixed: subBCs.fixU2, prescribed: subBCs.g2
        )

        if hasSubstrate {
            let filmResolved = resolveFilmMeshBCs(
                config: config,
                filmNodeX: nodeX,
                filmNodeY: nodeY,
                filmQuads: quads,
                filmBdyNodes: bdyNodes,
                mappedSubFixU1: subBCs.fixU1,
                mappedSubFixU2: subBCs.fixU2,
                mappedSubFixWz: subBCs.fixWz,
                mappedSubU0_1: subU0_1,
                mappedSubU0_2: subU0_2,
                lx: safeLx,
                ly: safeLy,
                hx: hx,
                hy: hy
            )
            let mesh = QuadMesh2D(
                nodeX: nodeX, nodeY: nodeY, quads: quads,
                fixU1: filmResolved.fixU1, fixU2: filmResolved.fixU2,
                liftingU0_1: filmResolved.u0_1, liftingU0_2: filmResolved.u0_2,
                interfaceDeltaU0_1: filmResolved.deltaU0_1,
                interfaceDeltaU0_2: filmResolved.deltaU0_2,
                pinRigidModes: false,
                meshJitter: safeJitter,
                meshJitterSeed: meshJitterSeed,
                hasGBSnap: didGBSnap,
                gbSnapSeedCoords: gbSnapSeeds
            )
            return MacroscopicMeshBuildResult(
                mesh: mesh,
                pinnedDamageNodes: pinnedDamage,
                fixedWzNodes: filmResolved.fixWz,
                bcRuleMatchedCounts: subBCs.matchedCounts,
                filmBCRuleMatchedCounts: filmResolved.matchedCounts,
                subFixedU1Nodes: subBCs.fixU1,
                subFixedU2Nodes: subBCs.fixU2,
                subU0_1: subU0_1,
                subU0_2: subU0_2,
                elementCount: mesh.elements.count,
                vertexCount: mesh.nNodes,
                minDetJRatio: minDetRatio
            )
        } else {
            let mesh = QuadMesh2D(
                nodeX: nodeX, nodeY: nodeY, quads: quads,
                fixU1: subBCs.fixU1, fixU2: subBCs.fixU2,
                liftingU0_1: subU0_1, liftingU0_2: subU0_2,
                pinRigidModes: pinRigidModesIfUnconstrained,
                meshJitter: safeJitter,
                meshJitterSeed: meshJitterSeed,
                hasGBSnap: didGBSnap,
                gbSnapSeedCoords: gbSnapSeeds
            )
            return MacroscopicMeshBuildResult(
                mesh: mesh,
                pinnedDamageNodes: pinnedDamage,
                fixedWzNodes: subBCs.fixWz,
                bcRuleMatchedCounts: subBCs.matchedCounts,
                filmBCRuleMatchedCounts: subBCs.matchedCounts,
                subFixedU1Nodes: subBCs.fixU1,
                subFixedU2Nodes: subBCs.fixU2,
                subU0_1: subU0_1,
                subU0_2: subU0_2,
                elementCount: mesh.elements.count,
                vertexCount: mesh.nNodes,
                minDetJRatio: minDetRatio
            )
        }
    }

    public static func buildBilayer(
        config: MacroscopicGeometryConfig2D,
        nx: Int,
        ny: Int,
        lx: Double,
        ly: Double,
        pinRigidModesIfUnconstrained: Bool = true,
        meshJitter: Double = 0.0,
        meshJitterSeed: UInt64 = 12345,
        polycrystalConfig: PolycrystalConfig2D? = nil
    ) -> MacroscopicBilayerBuildResult {
        if config.elementTopology == .p1Tri {
            return TriangularMesher2D.buildBilayer(
                config: config, nx: nx, ny: ny, lx: lx, ly: ly,
                pinRigidModesIfUnconstrained: pinRigidModesIfUnconstrained,
                polycrystalConfig: polycrystalConfig
            )
        }
        let safeNx = max(4, nx)
        let safeNy = max(4, ny)
        let safeLx = max(0.05, lx.isFinite ? lx : 1.0)
        let safeLy = max(0.05, ly.isFinite ? ly : 0.6)

        if config.bilayerMode == .matchedCarved {
            let built = buildSingleLayer(
                config: config, nx: safeNx, ny: safeNy, lx: safeLx, ly: safeLy,
                pinRigidModesIfUnconstrained: false,
                hasSubstrate: true,
                meshJitter: meshJitter, meshJitterSeed: meshJitterSeed, polycrystalConfig: polycrystalConfig
            )
            let filmMesh = built.mesh
            let subMesh = QuadMesh2D(
                nodeX: built.mesh.nodeX,
                nodeY: built.mesh.nodeY,
                quads: tuplesFromInt32(built.mesh.quadIndices),
                fixU1: built.subFixedU1Nodes,
                fixU2: built.subFixedU2Nodes,
                liftingU0_1: built.subU0_1,
                liftingU0_2: built.subU0_2,
                pinRigidModes: pinRigidModesIfUnconstrained,
                meshJitter: built.mesh.meshJitter,
                meshJitterSeed: built.mesh.meshJitterSeed,
                hasGBSnap: built.mesh.hasGBSnap,
                gbSnapSeedCoords: built.mesh.gbSnapSeedCoords
            )
            return MacroscopicBilayerBuildResult(
                filmMesh: filmMesh,
                subMesh: subMesh,
                filmToSubElement: Array(0..<filmMesh.elements.count),
                pinnedDamageNodes: built.pinnedDamageNodes,
                fixedWzNodes: built.fixedWzNodes,
                bcRuleMatchedCounts: built.bcRuleMatchedCounts,
                filmBCRuleMatchedCounts: built.filmBCRuleMatchedCounts,
                minDetJRatio: built.minDetJRatio
            )
        }

        // Patterned film on continuous full-domain substrate:
        // Keep shared background grid vertices aligned 1:1 with carved film vertices for conformal Gauss points.
        let hx = safeLx / Double(safeNx)
        let hy = safeLy / Double(safeNy)
        let hChar = max(hx, hy)

        var subNodeX: [Double] = []
        var subNodeY: [Double] = []
        subNodeX.reserveCapacity((safeNx + 1) * (safeNy + 1))
        subNodeY.reserveCapacity((safeNx + 1) * (safeNy + 1))
        for ix in 0...safeNx {
            let x = Double(ix) * hx
            for iy in 0...safeNy {
                subNodeX.append(x)
                subNodeY.append(Double(iy) * hy)
            }
        }
        var subQuads: [(Int, Int, Int, Int)] = []
        subQuads.reserveCapacity(safeNx * safeNy)
        for ix in 0..<safeNx {
            for iy in 0..<safeNy {
                let n0 = ix * (safeNy + 1) + iy
                let n1 = (ix + 1) * (safeNy + 1) + iy
                let n2 = (ix + 1) * (safeNy + 1) + (iy + 1)
                let n3 = ix * (safeNy + 1) + (iy + 1)
                subQuads.append((n0, n1, n2, n3))
            }
        }

        var activeCells = [[Bool]](repeating: [Bool](repeating: false, count: safeNy), count: safeNx)
        var keptList: [(Int, Int)] = []
        for ix in 0..<safeNx {
            let xc = (Double(ix) + 0.5) * hx
            for iy in 0..<safeNy {
                let yc = (Double(iy) + 0.5) * hy
                if config.signedDistance(x: xc, y: yc, lx: safeLx, ly: safeLy) <= 0.0 {
                    activeCells[ix][iy] = true
                    keptList.append((ix, iy))
                }
            }
        }
        if keptList.isEmpty {
            for ix in 0..<safeNx {
                for iy in 0..<safeNy {
                    activeCells[ix][iy] = true
                    keptList.append((ix, iy))
                }
            }
        }
        var visited = [[Bool]](repeating: [Bool](repeating: false, count: safeNy), count: safeNx)
        var bestComp: [(Int, Int)] = []
        let dirs = [(1, 0), (-1, 0), (0, 1), (0, -1)]
        for seed in keptList where !visited[seed.0][seed.1] {
            var comp: [(Int, Int)] = [seed]
            visited[seed.0][seed.1] = true
            var head = 0
            while head < comp.count {
                let (cx, cy) = comp[head]
                head += 1
                for (dx, dy) in dirs {
                    let nxI = cx + dx, nyI = cy + dy
                    if nxI >= 0 && nxI < safeNx && nyI >= 0 && nyI < safeNy &&
                       activeCells[nxI][nyI] && !visited[nxI][nyI] {
                        visited[nxI][nyI] = true
                        comp.append((nxI, nyI))
                    }
                }
            }
            if comp.count > bestComp.count { bestComp = comp }
        }
        bestComp.sort { ($0.0 != $1.0) ? ($0.0 < $1.0) : ($0.1 < $1.1) }

        var subToFilmNode = [Int](repeating: -1, count: subNodeX.count)
        var filmToSubNode: [Int] = []
        var filmNodeX: [Double] = []
        var filmNodeY: [Double] = []
        var filmQuads: [(Int, Int, Int, Int)] = []
        var filmToSubElement: [Int] = []
        filmQuads.reserveCapacity(bestComp.count)
        filmToSubElement.reserveCapacity(bestComp.count)

        @inline(__always) func getOrAddFilmNode(subNd: Int) -> Int {
            if subToFilmNode[subNd] >= 0 { return subToFilmNode[subNd] }
            let id = filmNodeX.count
            subToFilmNode[subNd] = id
            filmToSubNode.append(subNd)
            filmNodeX.append(subNodeX[subNd])
            filmNodeY.append(subNodeY[subNd])
            return id
        }

        for (ix, iy) in bestComp {
            let sEi = ix * safeNy + iy
            let sq = subQuads[sEi]
            let f0 = getOrAddFilmNode(subNd: sq.0)
            let f1 = getOrAddFilmNode(subNd: sq.1)
            let f2 = getOrAddFilmNode(subNd: sq.2)
            let f3 = getOrAddFilmNode(subNd: sq.3)
            filmQuads.append((f0, f1, f2, f3))
            filmToSubElement.append(sEi)
        }

        // Conformal SDF snapping: move coinciding vertices in BOTH filmNodeX/Y and subNodeX/Y simultaneously,
        // validating detJ across BOTH film and substrate incident quads so element Gauss points match 1:1!
        if config.snapBoundaryToSDF {
            snapAndSmoothConformalPatterned(
                config: config, lx: safeLx, ly: safeLy, hChar: hChar,
                filmNodeX: &filmNodeX, filmNodeY: &filmNodeY, filmQuads: filmQuads,
                subNodeX: &subNodeX, subNodeY: &subNodeY, subQuads: subQuads,
                filmToSubNode: filmToSubNode, subToFilmNode: subToFilmNode,
                smoothPasses: max(0, min(12, config.sdfSmoothPasses))
            )
        }

        let safeJitter = min(0.25, max(0.0, meshJitter.isFinite ? meshJitter : 0.0))
        var didGBSnap = false
        var gbSnapSeeds: [(Double, Double)]? = nil
        if safeJitter > 0.0 {
            applyConformalPatternedJitter(
                lx: safeLx, ly: safeLy, hx: hx, hy: hy, jitter: safeJitter, seed: meshJitterSeed,
                filmNodeX: &filmNodeX, filmNodeY: &filmNodeY, filmQuads: filmQuads,
                subNodeX: &subNodeX, subNodeY: &subNodeY, subQuads: subQuads,
                subToFilmNode: subToFilmNode
            )
        }
        if let pCfg = polycrystalConfig?.sanitized(), pCfg.enabled && pCfg.snapMeshToGB {
            let snapRes = applyConformalPatternedGBSnap(
                polyConfig: pCfg, lx: safeLx, ly: safeLy, hChar: hChar,
                filmNodeX: &filmNodeX, filmNodeY: &filmNodeY, filmQuads: filmQuads,
                subNodeX: &subNodeX, subNodeY: &subNodeY, subQuads: subQuads,
                filmToSubNode: filmToSubNode
            )
            didGBSnap = snapRes.didSnap
            gbSnapSeeds = snapRes.lockedSeeds
        }

        // Film-only topological node-split pre-cracks (track parent mapping for lifting inheritance)
        var filmOrigParent = Array(0..<filmNodeX.count)
        for crack in config.preCracks where crack.enabled && crack.mode == .nodeSplit {
            applyNodeSplitCrack(
                crack: crack, lx: safeLx, ly: safeLy,
                nodeX: &filmNodeX, nodeY: &filmNodeY, quads: &filmQuads, parentMap: &filmOrigParent
            )
        }

        let minDetRatio = min(
            computeMinDetJRatio(nodeX: filmNodeX, nodeY: filmNodeY, quads: filmQuads),
            computeMinDetJRatio(nodeX: subNodeX, nodeY: subNodeY, quads: subQuads)
        )
        let pinnedDamage = collectDamagePinNodes(
            config: config, lx: safeLx, ly: safeLy, hChar: hChar, nodeX: filmNodeX, nodeY: filmNodeY
        )

        // Boundary conditions apply on the continuous substrate;
        // film islands receive matching lifting u0^f(X) = u0^s(X) with free fluctuation w^f so edges stay stress-free.
        let subBdyNodes = collectBoundaryNodeSet(quads: subQuads)
        let subBCs = evaluateBCRules(
            rules: config.bcRules, nodeX: subNodeX, nodeY: subNodeY, bdyNodes: subBdyNodes,
            lx: safeLx, ly: safeLy, hx: hx, hy: hy
        )
        let subU0_1 = solveHarmonicLifting(
            nodeX: subNodeX, nodeY: subNodeY, quads: subQuads, fixed: subBCs.fixU1, prescribed: subBCs.g1
        )
        let subU0_2 = solveHarmonicLifting(
            nodeX: subNodeX, nodeY: subNodeY, quads: subQuads, fixed: subBCs.fixU2, prescribed: subBCs.g2
        )

        var mappedSubU0_1 = [Double](repeating: 0.0, count: filmNodeX.count)
        var mappedSubU0_2 = [Double](repeating: 0.0, count: filmNodeX.count)
        var mappedSubFixU1 = [Bool](repeating: false, count: filmNodeX.count)
        var mappedSubFixU2 = [Bool](repeating: false, count: filmNodeX.count)
        var mappedSubFixWz = [Bool](repeating: false, count: filmNodeX.count)
        for fNd in 0..<filmNodeX.count {
            let sNd = filmToSubNode[filmOrigParent[fNd]]
            mappedSubU0_1[fNd] = subU0_1[sNd]
            mappedSubU0_2[fNd] = subU0_2[sNd]
            mappedSubFixU1[fNd] = subBCs.fixU1[sNd]
            mappedSubFixU2[fNd] = subBCs.fixU2[sNd]
            mappedSubFixWz[fNd] = subBCs.fixWz[sNd]
        }

        let filmBdyNodes = collectBoundaryNodeSet(quads: filmQuads)
        let filmResolved = resolveFilmMeshBCs(
            config: config,
            filmNodeX: filmNodeX,
            filmNodeY: filmNodeY,
            filmQuads: filmQuads,
            filmBdyNodes: filmBdyNodes,
            mappedSubFixU1: mappedSubFixU1,
            mappedSubFixU2: mappedSubFixU2,
            mappedSubFixWz: mappedSubFixWz,
            mappedSubU0_1: mappedSubU0_1,
            mappedSubU0_2: mappedSubU0_2,
            lx: safeLx,
            ly: safeLy,
            hx: hx,
            hy: hy
        )

        let filmMesh = QuadMesh2D(
            nodeX: filmNodeX, nodeY: filmNodeY, quads: filmQuads,
            fixU1: filmResolved.fixU1, fixU2: filmResolved.fixU2,
            liftingU0_1: filmResolved.u0_1, liftingU0_2: filmResolved.u0_2,
            interfaceDeltaU0_1: filmResolved.deltaU0_1,
            interfaceDeltaU0_2: filmResolved.deltaU0_2,
            pinRigidModes: false,
            meshJitter: safeJitter,
            meshJitterSeed: meshJitterSeed,
            hasGBSnap: didGBSnap,
            gbSnapSeedCoords: gbSnapSeeds
        )
        let subMesh = QuadMesh2D(
            nodeX: subNodeX, nodeY: subNodeY, quads: subQuads,
            fixU1: subBCs.fixU1, fixU2: subBCs.fixU2,
            liftingU0_1: subU0_1, liftingU0_2: subU0_2,
            pinRigidModes: pinRigidModesIfUnconstrained,
            meshJitter: safeJitter,
            meshJitterSeed: meshJitterSeed,
            hasGBSnap: didGBSnap,
            gbSnapSeedCoords: gbSnapSeeds
        )

        return MacroscopicBilayerBuildResult(
            filmMesh: filmMesh,
            subMesh: subMesh,
            filmToSubElement: filmToSubElement,
            pinnedDamageNodes: pinnedDamage,
            fixedWzNodes: filmResolved.fixWz,
            bcRuleMatchedCounts: subBCs.matchedCounts,
            filmBCRuleMatchedCounts: filmResolved.matchedCounts,
            minDetJRatio: minDetRatio
        )
    }

    // MARK: - Internal Geometry Helpers

    private static func resolveFilmMeshBCs(
        config: MacroscopicGeometryConfig2D,
        filmNodeX: [Double],
        filmNodeY: [Double],
        filmQuads: [(Int, Int, Int, Int)],
        filmBdyNodes: Set<Int>,
        mappedSubFixU1: [Bool],
        mappedSubFixU2: [Bool],
        mappedSubFixWz: [Bool],
        mappedSubU0_1: [Double],
        mappedSubU0_2: [Double],
        lx: Double,
        ly: Double,
        hx: Double,
        hy: Double
    ) -> (
        fixU1: [Bool],
        fixU2: [Bool],
        fixWz: [Bool],
        u0_1: [Double],
        u0_2: [Double],
        deltaU0_1: [Double]?,
        deltaU0_2: [Double]?,
        matchedCounts: [Int]
    ) {
        let n = filmNodeX.count
        switch config.filmBCMode {
        case .freeEdges:
            let noFix = [Bool](repeating: false, count: n)
            return (noFix, noFix, noFix, mappedSubU0_1, mappedSubU0_2, nil, nil, [])
        case .matchSubstrate:
            return (mappedSubFixU1, mappedSubFixU2, mappedSubFixWz, mappedSubU0_1, mappedSubU0_2, nil, nil, [])
        case .custom:
            let filmBCs = evaluateBCRules(
                rules: config.filmBCRules,
                nodeX: filmNodeX,
                nodeY: filmNodeY,
                bdyNodes: filmBdyNodes,
                lx: lx,
                ly: ly,
                hx: hx,
                hy: hy
            )
            let hasU1 = filmBCs.fixU1.contains(true)
            let hasU2 = filmBCs.fixU2.contains(true)
            let filmU0_1 = hasU1
                ? solveHarmonicLifting(nodeX: filmNodeX, nodeY: filmNodeY, quads: filmQuads, fixed: filmBCs.fixU1, prescribed: filmBCs.g1)
                : mappedSubU0_1
            let filmU0_2 = hasU2
                ? solveHarmonicLifting(nodeX: filmNodeX, nodeY: filmNodeY, quads: filmQuads, fixed: filmBCs.fixU2, prescribed: filmBCs.g2)
                : mappedSubU0_2
            var du1 = [Double](repeating: 0.0, count: n)
            var du2 = [Double](repeating: 0.0, count: n)
            var maxAbsDelta = 0.0
            for i in 0..<n {
                let d1 = filmU0_1[i] - mappedSubU0_1[i]
                let d2 = filmU0_2[i] - mappedSubU0_2[i]
                du1[i] = d1
                du2[i] = d2
                let m = max(abs(d1), abs(d2))
                if m > maxAbsDelta { maxAbsDelta = m }
            }
            let useDelta = maxAbsDelta > 1e-14
            return (
                filmBCs.fixU1,
                filmBCs.fixU2,
                filmBCs.fixWz,
                filmU0_1,
                filmU0_2,
                useDelta ? du1 : nil,
                useDelta ? du2 : nil,
                filmBCs.matchedCounts
            )
        }
    }

    private static func tuplesFromInt32(_ arr: [Int32]) -> [(Int, Int, Int, Int)] {
        let n = arr.count / 4
        var out: [(Int, Int, Int, Int)] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            let b = 4 * i
            out.append((Int(arr[b]), Int(arr[b + 1]), Int(arr[b + 2]), Int(arr[b + 3])))
        }
        return out
    }

    private static func collectBoundaryNodeSet(quads: [(Int, Int, Int, Int)]) -> Set<Int> {
        var edgeCounts: [UInt64: (Int, Int, Int)] = [:]
        edgeCounts.reserveCapacity(quads.count * 2)
        for q in quads {
            let cs = [(q.0, q.1), (q.1, q.2), (q.2, q.3), (q.3, q.0)]
            for (u, v) in cs {
                let lo = min(u, v), hi = max(u, v)
                let key = (UInt64(UInt32(lo)) << 32) | UInt64(UInt32(hi))
                if let prev = edgeCounts[key] {
                    edgeCounts[key] = (prev.0, prev.1, prev.2 + 1)
                } else {
                    edgeCounts[key] = (u, v, 1)
                }
            }
        }
        var bdy = Set<Int>()
        for (_, info) in edgeCounts where info.2 == 1 {
            bdy.insert(info.0)
            bdy.insert(info.1)
        }
        return bdy
    }

    private static func computeSolidHChar(
        nodeX: [Double],
        nodeY: [Double],
        quads: [(Int, Int, Int, Int)]
    ) -> Double {
        guard !quads.isEmpty else { return 0.1 }
        var totalArea = 0.0
        for q in quads {
            let x0 = nodeX[q.0], y0 = nodeY[q.0]
            let x1 = nodeX[q.1], y1 = nodeY[q.1]
            let x2 = nodeX[q.2], y2 = nodeY[q.2]
            let x3 = nodeX[q.3], y3 = nodeY[q.3]
            totalArea += 0.5 * abs((x2 - x0) * (y3 - y1) - (x3 - x1) * (y2 - y0))
        }
        return max(1e-6, sqrt(totalArea / Double(quads.count)))
    }

    private static func minQuadDetJ(
        q: (Int, Int, Int, Int),
        nodeX: [Double],
        nodeY: [Double]
    ) -> Double {
        let x0 = nodeX[q.0], x1 = nodeX[q.1], x2 = nodeX[q.2], x3 = nodeX[q.3]
        let y0 = nodeY[q.0], y1 = nodeY[q.1], y2 = nodeY[q.2], y3 = nodeY[q.3]
        var minD = Double.infinity
        for eta in gpCoords {
            for xi in gpCoords {
                let dN_dxi_0 = -0.25 * (1.0 - eta)
                let dN_dxi_1 =  0.25 * (1.0 - eta)
                let dN_dxi_2 =  0.25 * (1.0 + eta)
                let dN_dxi_3 = -0.25 * (1.0 + eta)

                let dN_deta_0 = -0.25 * (1.0 - xi)
                let dN_deta_1 = -0.25 * (1.0 + xi)
                let dN_deta_2 =  0.25 * (1.0 + xi)
                let dN_deta_3 =  0.25 * (1.0 - xi)

                let dx_dxi = dN_dxi_0 * x0 + dN_dxi_1 * x1 + dN_dxi_2 * x2 + dN_dxi_3 * x3
                let dx_deta = dN_deta_0 * x0 + dN_deta_1 * x1 + dN_deta_2 * x2 + dN_deta_3 * x3
                let dy_dxi = dN_dxi_0 * y0 + dN_dxi_1 * y1 + dN_dxi_2 * y2 + dN_dxi_3 * y3
                let dy_deta = dN_deta_0 * y0 + dN_deta_1 * y1 + dN_deta_2 * y2 + dN_deta_3 * y3
                let detJ = dx_dxi * dy_deta - dx_deta * dy_dxi
                if detJ < minD { minD = detJ }
            }
        }
        return minD
    }

    private static func computeMinDetJRatio(nodeX: [Double], nodeY: [Double], quads: [(Int, Int, Int, Int)]) -> Double {
        guard !quads.isEmpty else { return 1.0 }
        var minD = Double.infinity
        var sumD = 0.0
        for q in quads {
            let md = minQuadDetJ(q: q, nodeX: nodeX, nodeY: nodeY)
            if md < minD { minD = md }
            sumD += max(0.0, md)
        }
        let meanD = max(1e-18, sumD / Double(quads.count))
        return minD / meanD
    }

    private static func buildNodeIncidentData(
        nNodes: Int,
        quads: [(Int, Int, Int, Int)]
    ) -> (incidentQuads: [[Int]], neighbors: [[Int]]) {
        var inc = [[Int]](repeating: [], count: nNodes)
        var nbrSet = [Set<Int>](repeating: [], count: nNodes)
        for (ei, q) in quads.enumerated() {
            let ns = [q.0, q.1, q.2, q.3]
            for i in 0..<4 {
                let nd = ns[i]
                inc[nd].append(ei)
                nbrSet[nd].insert(ns[(i + 1) % 4])
                nbrSet[nd].insert(ns[(i + 3) % 4])
            }
        }
        return (inc, nbrSet.map { Array($0).sorted() })
    }

    private static func snapAndSmoothSingle(
        config: MacroscopicGeometryConfig2D,
        lx: Double,
        ly: Double,
        hChar: Double,
        nodeX: inout [Double],
        nodeY: inout [Double],
        quads: [(Int, Int, Int, Int)],
        smoothPasses: Int
    ) {
        let nNodes = nodeX.count
        guard !quads.isEmpty else { return }
        let bdyNodes = collectBoundaryNodeSet(quads: quads)
        let (incQuads, neighbors) = buildNodeIncidentData(nNodes: nNodes, quads: quads)
        var meanDet = 0.0
        for q in quads { meanDet += minQuadDetJ(q: q, nodeX: nodeX, nodeY: nodeY) }
        meanDet = max(1e-16, meanDet / Double(quads.count))
        let detFloor = 0.05 * meanDet
        let epsGrad = 0.05 * hChar
        let maxStep = 0.45 * hChar

        func tryMoveNode(_ nd: Int, dx: Double, dy: Double) {
            let ox = nodeX[nd], oy = nodeY[nd]
            var scale = 1.0
            for _ in 0..<6 {
                let nx = min(lx, max(0.0, ox + scale * dx))
                let ny = min(ly, max(0.0, oy + scale * dy))
                nodeX[nd] = nx
                nodeY[nd] = ny
                var ok = true
                for ei in incQuads[nd] {
                    if minQuadDetJ(q: quads[ei], nodeX: nodeX, nodeY: nodeY) < detFloor {
                        ok = false
                        break
                    }
                }
                if ok { return }
                scale *= 0.5
            }
            nodeX[nd] = ox
            nodeY[nd] = oy
        }

        // Two SDF projection sweeps on boundary vertices
        for _ in 0..<2 {
            for nd in bdyNodes.sorted() {
                let x = nodeX[nd], y = nodeY[nd]
                let phi = config.signedDistance(x: x, y: y, lx: lx, ly: ly)
                if abs(phi) < 1e-6 * hChar || abs(phi) > 0.75 * hChar { continue }
                let g = config.sdfGradient(x: x, y: y, lx: lx, ly: ly, eps: epsGrad)
                let stepLen = max(-maxStep, min(maxStep, -phi))
                tryMoveNode(nd, dx: stepLen * g.nx, dy: stepLen * g.ny)
            }
        }

        // Interior Laplacian smoothing alternating with gentle boundary projection
        for _ in 0..<smoothPasses {
            for nd in 0..<nNodes where !bdyNodes.contains(nd) {
                let nbrs = neighbors[nd]
                guard !nbrs.isEmpty else { continue }
                var sx = 0.0, sy = 0.0
                for nb in nbrs { sx += nodeX[nb]; sy += nodeY[nb] }
                let inv = 1.0 / Double(nbrs.count)
                let dx = 0.35 * (sx * inv - nodeX[nd])
                let dy = 0.35 * (sy * inv - nodeY[nd])
                tryMoveNode(nd, dx: dx, dy: dy)
            }
        }
    }

    private static func snapAndSmoothConformalPatterned(
        config: MacroscopicGeometryConfig2D,
        lx: Double,
        ly: Double,
        hChar: Double,
        filmNodeX: inout [Double],
        filmNodeY: inout [Double],
        filmQuads: [(Int, Int, Int, Int)],
        subNodeX: inout [Double],
        subNodeY: inout [Double],
        subQuads: [(Int, Int, Int, Int)],
        filmToSubNode: [Int],
        subToFilmNode: [Int],
        smoothPasses: Int
    ) {
        guard !filmQuads.isEmpty && !subQuads.isEmpty else { return }
        let filmBdy = collectBoundaryNodeSet(quads: filmQuads)
        let (fInc, _) = buildNodeIncidentData(nNodes: filmNodeX.count, quads: filmQuads)
        let (sInc, sNbrs) = buildNodeIncidentData(nNodes: subNodeX.count, quads: subQuads)
        let subBdy = collectBoundaryNodeSet(quads: subQuads)

        var meanDetF = 0.0
        for q in filmQuads { meanDetF += minQuadDetJ(q: q, nodeX: filmNodeX, nodeY: filmNodeY) }
        meanDetF = max(1e-16, meanDetF / Double(filmQuads.count))
        var meanDetS = 0.0
        for q in subQuads { meanDetS += minQuadDetJ(q: q, nodeX: subNodeX, nodeY: subNodeY) }
        meanDetS = max(1e-16, meanDetS / Double(subQuads.count))

        let detFloorF = 0.05 * meanDetF
        let detFloorS = 0.05 * meanDetS
        let epsGrad = 0.05 * hChar
        let maxStep = 0.40 * hChar

        func tryMoveSubNode(_ sNd: Int, dx: Double, dy: Double) {
            let ox = subNodeX[sNd], oy = subNodeY[sNd]
            let fNd = subToFilmNode[sNd]
            // Lock outer continuous substrate perimeter coordinates on domain edges cleanly
            let onLeft = ox <= 1e-8 * hChar, onRight = ox >= lx - 1e-8 * hChar
            let onBot = oy <= 1e-8 * hChar, onTop = oy >= ly - 1e-8 * hChar
            let lockX = (onLeft || onRight)
            let lockY = (onBot || onTop)
            let cDx = lockX ? 0.0 : dx
            let cDy = lockY ? 0.0 : dy
            if abs(cDx) < 1e-15 && abs(cDy) < 1e-15 { return }

            var scale = 1.0
            for _ in 0..<6 {
                let nx = min(lx, max(0.0, ox + scale * cDx))
                let ny = min(ly, max(0.0, oy + scale * cDy))
                subNodeX[sNd] = nx; subNodeY[sNd] = ny
                if fNd >= 0 {
                    filmNodeX[fNd] = nx; filmNodeY[fNd] = ny
                }
                var ok = true
                for ei in sInc[sNd] {
                    if minQuadDetJ(q: subQuads[ei], nodeX: subNodeX, nodeY: subNodeY) < detFloorS {
                        ok = false; break
                    }
                }
                if ok && fNd >= 0 {
                    for ei in fInc[fNd] {
                        if minQuadDetJ(q: filmQuads[ei], nodeX: filmNodeX, nodeY: filmNodeY) < detFloorF {
                            ok = false; break
                        }
                    }
                }
                if ok { return }
                scale *= 0.5
            }
            subNodeX[sNd] = ox; subNodeY[sNd] = oy
            if fNd >= 0 { filmNodeX[fNd] = ox; filmNodeY[fNd] = oy }
        }

        for _ in 0..<2 {
            for fNd in filmBdy.sorted() {
                let sNd = filmToSubNode[fNd]
                let x = subNodeX[sNd], y = subNodeY[sNd]
                let phi = config.signedDistance(x: x, y: y, lx: lx, ly: ly)
                if abs(phi) < 1e-6 * hChar || abs(phi) > 0.75 * hChar { continue }
                let g = config.sdfGradient(x: x, y: y, lx: lx, ly: ly, eps: epsGrad)
                let stepLen = max(-maxStep, min(maxStep, -phi))
                tryMoveSubNode(sNd, dx: stepLen * g.nx, dy: stepLen * g.ny)
            }
        }

        for _ in 0..<smoothPasses {
            for sNd in 0..<subNodeX.count {
                let fNd = subToFilmNode[sNd]
                if subBdy.contains(sNd) || (fNd >= 0 && filmBdy.contains(fNd)) { continue }
                let nbrs = sNbrs[sNd]
                guard !nbrs.isEmpty else { continue }
                var sx = 0.0, sy = 0.0
                for nb in nbrs { sx += subNodeX[nb]; sy += subNodeY[nb] }
                let inv = 1.0 / Double(nbrs.count)
                tryMoveSubNode(sNd, dx: 0.35 * (sx * inv - subNodeX[sNd]), dy: 0.35 * (sy * inv - subNodeY[sNd]))
            }
        }
    }

    private static func applyInteriorJitterSingle(
        lx: Double,
        ly: Double,
        hx: Double,
        hy: Double,
        jitter: Double,
        seed: UInt64,
        nodeX: inout [Double],
        nodeY: inout [Double],
        quads: [(Int, Int, Int, Int)]
    ) {
        let nNodes = nodeX.count
        guard !quads.isEmpty else { return }
        let bdyNodes = collectBoundaryNodeSet(quads: quads)
        let (incQuads, _) = buildNodeIncidentData(nNodes: nNodes, quads: quads)
        var meanDet = 0.0
        for q in quads { meanDet += minQuadDetJ(q: q, nodeX: nodeX, nodeY: nodeY) }
        let detFloor = 0.08 * max(1e-16, meanDet / Double(quads.count))

        var rngState: UInt64 = (seed == 0 ? 0x9E3779B97F4A7C15 : seed)
        @inline(__always) func nextSignedUnit() -> Double {
            rngState &+= 0x9E3779B97F4A7C15
            var z = rngState
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z = z ^ (z >> 31)
            let u = Double(z >> 11) * (1.0 / Double(1 << 53))
            return 2.0 * u - 1.0
        }

        for nd in 0..<nNodes where !bdyNodes.contains(nd) {
            let ox = nodeX[nd], oy = nodeY[nd]
            let dx = jitter * hx * nextSignedUnit()
            let dy = jitter * hy * nextSignedUnit()
            var scale = 1.0
            var accepted = false
            for _ in 0..<6 {
                nodeX[nd] = min(lx, max(0.0, ox + scale * dx))
                nodeY[nd] = min(ly, max(0.0, oy + scale * dy))
                var ok = true
                for ei in incQuads[nd] {
                    if minQuadDetJ(q: quads[ei], nodeX: nodeX, nodeY: nodeY) < detFloor {
                        ok = false; break
                    }
                }
                if ok { accepted = true; break }
                scale *= 0.5
            }
            if !accepted {
                nodeX[nd] = ox; nodeY[nd] = oy
            }
        }
    }

    private static func applyInteriorGBSnapSingle(
        polyConfig: PolycrystalConfig2D,
        lx: Double,
        ly: Double,
        hChar: Double,
        nodeX: inout [Double],
        nodeY: inout [Double],
        quads: [(Int, Int, Int, Int)]
    ) -> (didSnap: Bool, lockedSeeds: [(Double, Double)]?) {
        let nNodes = nodeX.count
        guard !quads.isEmpty, polyConfig.grainCount > 1 else { return (false, nil) }
        var minX = Double.infinity, maxX = -Double.infinity
        var minY = Double.infinity, maxY = -Double.infinity
        for i in 0..<nNodes {
            if nodeX[i] < minX { minX = nodeX[i] }
            if nodeX[i] > maxX { maxX = nodeX[i] }
            if nodeY[i] < minY { minY = nodeY[i] }
            if nodeY[i] > maxY { maxY = nodeY[i] }
        }
        let solidHChar = computeSolidHChar(nodeX: nodeX, nodeY: nodeY, quads: quads)
        let rawPoly = PolycrystalMicrostructure2D(
            config: polyConfig,
            baseMaterial: ElasticMaterial2D(),
            lx: max(1e-4, maxX - minX),
            ly: max(1e-4, maxY - minY),
            originX: minX,
            originY: minY,
            bcX: .natural,
            bcY: .natural
        )
        let poly = rawPoly.clampedToSolid(nodeX: nodeX, nodeY: nodeY, quads: quads, hChar: solidHChar)
        let lockedSeeds = poly.grains.map { ($0.seedX, $0.seedY) }
        let bdyNodes = collectBoundaryNodeSet(quads: quads)
        let (incQuads, _) = buildNodeIncidentData(nNodes: nNodes, quads: quads)
        var meanDet = 0.0
        for q in quads { meanDet += minQuadDetJ(q: q, nodeX: nodeX, nodeY: nodeY) }
        let detFloor = 0.08 * max(1e-16, meanDet / Double(quads.count))
        let snapMin = 1e-6 * hChar
        let snapMax = 0.45 * hChar

        var didSnap = false
        for nd in 0..<nNodes where !bdyNodes.contains(nd) {
            let ox = nodeX[nd], oy = nodeY[nd]
            let (dist, dx, dy) = poly.nearestGBProjection(x: ox, y: oy)
            guard dist > snapMin && dist <= snapMax else { continue }
            var scale = 1.0
            var accepted = false
            for _ in 0..<6 {
                nodeX[nd] = min(lx, max(0.0, ox + scale * dx))
                nodeY[nd] = min(ly, max(0.0, oy + scale * dy))
                var ok = true
                for ei in incQuads[nd] {
                    if minQuadDetJ(q: quads[ei], nodeX: nodeX, nodeY: nodeY) < detFloor {
                        ok = false; break
                    }
                }
                if ok { accepted = true; didSnap = true; break }
                scale *= 0.5
            }
            if !accepted {
                nodeX[nd] = ox; nodeY[nd] = oy
            }
        }
        return (didSnap, lockedSeeds)
    }

    private static func applyConformalPatternedJitter(
        lx: Double,
        ly: Double,
        hx: Double,
        hy: Double,
        jitter: Double,
        seed: UInt64,
        filmNodeX: inout [Double],
        filmNodeY: inout [Double],
        filmQuads: [(Int, Int, Int, Int)],
        subNodeX: inout [Double],
        subNodeY: inout [Double],
        subQuads: [(Int, Int, Int, Int)],
        subToFilmNode: [Int]
    ) {
        guard !filmQuads.isEmpty && !subQuads.isEmpty else { return }
        let filmBdy = collectBoundaryNodeSet(quads: filmQuads)
        let subBdy = collectBoundaryNodeSet(quads: subQuads)
        let (fInc, _) = buildNodeIncidentData(nNodes: filmNodeX.count, quads: filmQuads)
        let (sInc, _) = buildNodeIncidentData(nNodes: subNodeX.count, quads: subQuads)
        var meanDetF = 0.0
        for q in filmQuads { meanDetF += minQuadDetJ(q: q, nodeX: filmNodeX, nodeY: filmNodeY) }
        let detFloorF = 0.08 * max(1e-16, meanDetF / Double(filmQuads.count))
        var meanDetS = 0.0
        for q in subQuads { meanDetS += minQuadDetJ(q: q, nodeX: subNodeX, nodeY: subNodeY) }
        let detFloorS = 0.08 * max(1e-16, meanDetS / Double(subQuads.count))

        var rngState: UInt64 = (seed == 0 ? 0x9E3779B97F4A7C15 : seed)
        @inline(__always) func nextSignedUnit() -> Double {
            rngState &+= 0x9E3779B97F4A7C15
            var z = rngState
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z = z ^ (z >> 31)
            let u = Double(z >> 11) * (1.0 / Double(1 << 53))
            return 2.0 * u - 1.0
        }

        for sNd in 0..<subNodeX.count {
            let fNd = subToFilmNode[sNd]
            if subBdy.contains(sNd) || (fNd >= 0 && filmBdy.contains(fNd)) { continue }
            let ox = subNodeX[sNd], oy = subNodeY[sNd]
            let dx = jitter * hx * nextSignedUnit()
            let dy = jitter * hy * nextSignedUnit()
            var scale = 1.0
            var accepted = false
            for _ in 0..<6 {
                let nx = min(lx, max(0.0, ox + scale * dx))
                let ny = min(ly, max(0.0, oy + scale * dy))
                subNodeX[sNd] = nx; subNodeY[sNd] = ny
                if fNd >= 0 { filmNodeX[fNd] = nx; filmNodeY[fNd] = ny }
                var ok = true
                for ei in sInc[sNd] {
                    if minQuadDetJ(q: subQuads[ei], nodeX: subNodeX, nodeY: subNodeY) < detFloorS {
                        ok = false; break
                    }
                }
                if ok && fNd >= 0 {
                    for ei in fInc[fNd] {
                        if minQuadDetJ(q: filmQuads[ei], nodeX: filmNodeX, nodeY: filmNodeY) < detFloorF {
                            ok = false; break
                        }
                    }
                }
                if ok { accepted = true; break }
                scale *= 0.5
            }
            if !accepted {
                subNodeX[sNd] = ox; subNodeY[sNd] = oy
                if fNd >= 0 { filmNodeX[fNd] = ox; filmNodeY[fNd] = oy }
            }
        }
    }

    private static func applyConformalPatternedGBSnap(
        polyConfig: PolycrystalConfig2D,
        lx: Double,
        ly: Double,
        hChar: Double,
        filmNodeX: inout [Double],
        filmNodeY: inout [Double],
        filmQuads: [(Int, Int, Int, Int)],
        subNodeX: inout [Double],
        subNodeY: inout [Double],
        subQuads: [(Int, Int, Int, Int)],
        filmToSubNode: [Int]
    ) -> (didSnap: Bool, lockedSeeds: [(Double, Double)]?) {
        guard !filmQuads.isEmpty && !subQuads.isEmpty, polyConfig.grainCount > 1 else { return (false, nil) }
        var fMinX = Double.infinity, fMaxX = -Double.infinity
        var fMinY = Double.infinity, fMaxY = -Double.infinity
        for i in 0..<filmNodeX.count {
            if filmNodeX[i] < fMinX { fMinX = filmNodeX[i] }
            if filmNodeX[i] > fMaxX { fMaxX = filmNodeX[i] }
            if filmNodeY[i] < fMinY { fMinY = filmNodeY[i] }
            if filmNodeY[i] > fMaxY { fMaxY = filmNodeY[i] }
        }
        let solidHChar = computeSolidHChar(nodeX: filmNodeX, nodeY: filmNodeY, quads: filmQuads)
        let rawPoly = PolycrystalMicrostructure2D(
            config: polyConfig,
            baseMaterial: ElasticMaterial2D(),
            lx: max(1e-4, fMaxX - fMinX),
            ly: max(1e-4, fMaxY - fMinY),
            originX: fMinX,
            originY: fMinY,
            bcX: .natural,
            bcY: .natural
        )
        let poly = rawPoly.clampedToSolid(nodeX: filmNodeX, nodeY: filmNodeY, quads: filmQuads, hChar: solidHChar)
        let lockedSeeds = poly.grains.map { ($0.seedX, $0.seedY) }
        let filmBdy = collectBoundaryNodeSet(quads: filmQuads)
        let subBdy = collectBoundaryNodeSet(quads: subQuads)
        let (fInc, _) = buildNodeIncidentData(nNodes: filmNodeX.count, quads: filmQuads)
        let (sInc, _) = buildNodeIncidentData(nNodes: subNodeX.count, quads: subQuads)
        var meanDetF = 0.0
        for q in filmQuads { meanDetF += minQuadDetJ(q: q, nodeX: filmNodeX, nodeY: filmNodeY) }
        let detFloorF = 0.08 * max(1e-16, meanDetF / Double(filmQuads.count))
        var meanDetS = 0.0
        for q in subQuads { meanDetS += minQuadDetJ(q: q, nodeX: subNodeX, nodeY: subNodeY) }
        let detFloorS = 0.08 * max(1e-16, meanDetS / Double(subQuads.count))
        let snapMin = 1e-6 * hChar
        let snapMax = 0.45 * hChar

        var didSnap = false
        for fNd in 0..<filmNodeX.count where !filmBdy.contains(fNd) {
            let sNd = filmToSubNode[fNd]
            if subBdy.contains(sNd) { continue }
            let ox = filmNodeX[fNd], oy = filmNodeY[fNd]
            let (dist, dx, dy) = poly.nearestGBProjection(x: ox, y: oy)
            guard dist > snapMin && dist <= snapMax else { continue }
            var scale = 1.0
            var accepted = false
            for _ in 0..<6 {
                let nx = min(lx, max(0.0, ox + scale * dx))
                let ny = min(ly, max(0.0, oy + scale * dy))
                filmNodeX[fNd] = nx; filmNodeY[fNd] = ny
                subNodeX[sNd] = nx; subNodeY[sNd] = ny
                var ok = true
                for ei in fInc[fNd] {
                    if minQuadDetJ(q: filmQuads[ei], nodeX: filmNodeX, nodeY: filmNodeY) < detFloorF {
                        ok = false; break
                    }
                }
                if ok {
                    for ei in sInc[sNd] {
                        if minQuadDetJ(q: subQuads[ei], nodeX: subNodeX, nodeY: subNodeY) < detFloorS {
                            ok = false; break
                        }
                    }
                }
                if ok { accepted = true; didSnap = true; break }
                scale *= 0.5
            }
            if !accepted {
                filmNodeX[fNd] = ox; filmNodeY[fNd] = oy
                subNodeX[sNd] = ox; subNodeY[sNd] = oy
            }
        }
        return (didSnap, lockedSeeds)
    }

    // MARK: - Topological Node-Split Pre-Crack

    private static func applyNodeSplitCrack(
        crack: GeometryPreCrack2D,
        lx: Double,
        ly: Double,
        nodeX: inout [Double],
        nodeY: inout [Double],
        quads: inout [(Int, Int, Int, Int)],
        parentMap: inout [Int]
    ) {
        let p1x = crack.x1 * lx, p1y = crack.y1 * ly
        let p2x = crack.x2 * lx, p2y = crack.y2 * ly
        let segDx = p2x - p1x, segDy = p2y - p1y
        let segLen2 = segDx * segDx + segDy * segDy
        guard segLen2 > 1e-16 else { return }

        let bdyNodes = collectBoundaryNodeSet(quads: quads)
        let (_, nbrs) = buildNodeIncidentData(nNodes: nodeX.count, quads: quads)

        @inline(__always) func dist2(_ nd: Int, _ px: Double, _ py: Double) -> Double {
            let dx = nodeX[nd] - px, dy = nodeY[nd] - py
            return dx * dx + dy * dy
        }
        @inline(__always) func distToSegment2(_ px: Double, _ py: Double) -> Double {
            let t = min(1.0, max(0.0, ((px - p1x) * segDx + (py - p1y) * segDy) / segLen2))
            let qx = p1x + t * segDx, qy = p1y + t * segDy
            let dx = px - qx, dy = py - qy
            return dx * dx + dy * dy
        }

        // Find nearest nodes to start and tip
        var startNd = 0, tipNd = 0
        var bestStart = Double.infinity, bestTip = Double.infinity
        for nd in 0..<nodeX.count {
            let ds = dist2(nd, p1x, p1y)
            if ds < bestStart { bestStart = ds; startNd = nd }
            let dt = dist2(nd, p2x, p2y)
            if dt < bestTip { bestTip = dt; tipNd = nd }
        }
        guard startNd != tipNd else { return }

        // Walk edge chain from startNd toward tipNd staying close to segment [P1, P2]
        var chain: [Int] = [startNd]
        var inChain: Set<Int> = [startNd]
        var cur = startNd
        let maxHops = max(8, nodeX.count)
        for _ in 0..<maxHops {
            if cur == tipNd { break }
            let curDistTip2 = dist2(cur, nodeX[tipNd], nodeY[tipNd])
            var bestNext = -1
            var bestScore = Double.infinity
            for nb in nbrs[cur] where !inChain.contains(nb) {
                let dTip2 = dist2(nb, nodeX[tipNd], nodeY[tipNd])
                guard dTip2 < curDistTip2 + 1e-12 else { continue }
                let score = distToSegment2(nodeX[nb], nodeY[nb]) + 0.05 * dTip2
                if score < bestScore {
                    bestScore = score
                    bestNext = nb
                }
            }
            guard bestNext >= 0 else { break }
            chain.append(bestNext)
            inChain.insert(bestNext)
            cur = bestNext
        }
        guard chain.count >= 2 else { return }

        // Nodes to duplicate: split start only if on boundary, never split crack tip unless through-cut ending on boundary?
        // Always keep end tip unsplit so crack tip concentrates stress, and split start if on boundary (edge notch) or skip if interior.
        var splitVertices: Set<Int> = []
        let startIsBdy = bdyNodes.contains(chain[0])
        if startIsBdy { splitVertices.insert(chain[0]) }
        for i in 1..<(chain.count - 1) {
            splitVertices.insert(chain[i])
        }
        guard !splitVertices.isEmpty else { return }

        // Build chain edge segments to classify every element cleanly relative to its nearest slit edge
        var chainEdgeData: [(ax: Double, ay: Double, dx: Double, dy: Double, mx: Double, my: Double)] = []
        chainEdgeData.reserveCapacity(max(1, chain.count - 1))
        for i in 0..<(chain.count - 1) {
            let u = chain[i], v = chain[i + 1]
            let ax = nodeX[u], ay = nodeY[u]
            let dx = nodeX[v] - ax, dy = nodeY[v] - ay
            chainEdgeData.append((ax, ay, dx, dy, ax + 0.5 * dx, ay + 0.5 * dy))
        }

        // Signed side of each element relative to the nearest walked chain edge (or chord fallback)
        var elemSide = [Int](repeating: 0, count: quads.count) // +1 or -1
        for (ei, q) in quads.enumerated() {
            let cx = 0.25 * (nodeX[q.0] + nodeX[q.1] + nodeX[q.2] + nodeX[q.3])
            let cy = 0.25 * (nodeY[q.0] + nodeY[q.1] + nodeY[q.2] + nodeY[q.3])
            var bestEdge = 0
            var bestD2 = Double.infinity
            for (k, seg) in chainEdgeData.enumerated() {
                let len2 = seg.dx * seg.dx + seg.dy * seg.dy
                let t = len2 > 1e-24 ? min(1.0, max(0.0, ((cx - seg.ax) * seg.dx + (cy - seg.ay) * seg.dy) / len2)) : 0.0
                let px = seg.ax + t * seg.dx, py = seg.ay + t * seg.dy
                let d2 = (cx - px) * (cx - px) + (cy - py) * (cy - py)
                if d2 < bestD2 { bestD2 = d2; bestEdge = k }
            }
            let seg = chainEdgeData[bestEdge]
            let cross = seg.dx * (cy - seg.ay) - seg.dy * (cx - seg.ax)
            if abs(cross) > 1e-14 {
                elemSide[ei] = (cross > 0.0) ? 1 : -1
            } else {
                let cGlobal = segDx * (cy - p1y) - segDy * (cx - p1x)
                elemSide[ei] = (cGlobal >= 0.0) ? 1 : -1
            }
        }

        // Only duplicate vertices that touch elements on BOTH sides ('+' and '-') so no zero-valence orphans are created
        var hasPos = Set<Int>()
        var hasNeg = Set<Int>()
        for (ei, q) in quads.enumerated() {
            if elemSide[ei] == 1 {
                hasPos.insert(q.0); hasPos.insert(q.1); hasPos.insert(q.2); hasPos.insert(q.3)
            } else {
                hasNeg.insert(q.0); hasNeg.insert(q.1); hasNeg.insert(q.2); hasNeg.insert(q.3)
            }
        }

        // Duplicate split vertices and rewire '+' side elements
        var dupMap: [Int: Int] = [:]
        dupMap.reserveCapacity(splitVertices.count)
        for nd in splitVertices.sorted() where hasPos.contains(nd) && hasNeg.contains(nd) {
            let dupNd = nodeX.count
            nodeX.append(nodeX[nd])
            nodeY.append(nodeY[nd])
            parentMap.append(parentMap[nd])
            dupMap[nd] = dupNd
        }
        guard !dupMap.isEmpty else { return }
        for ei in 0..<quads.count where elemSide[ei] == 1 {
            var q = quads[ei]
            if let d0 = dupMap[q.0] { q.0 = d0 }
            if let d1 = dupMap[q.1] { q.1 = d1 }
            if let d2 = dupMap[q.2] { q.2 = d2 }
            if let d3 = dupMap[q.3] { q.3 = d3 }
            quads[ei] = q
        }
    }

    private static func applyNodeSplitCrack(
        crack: GeometryPreCrack2D,
        lx: Double,
        ly: Double,
        nodeX: inout [Double],
        nodeY: inout [Double],
        quads: inout [(Int, Int, Int, Int)]
    ) {
        var dummyParent = Array(0..<nodeX.count)
        applyNodeSplitCrack(
            crack: crack, lx: lx, ly: ly,
            nodeX: &nodeX, nodeY: &nodeY, quads: &quads, parentMap: &dummyParent
        )
    }

    static func collectDamagePinNodes(
        config: MacroscopicGeometryConfig2D,
        lx: Double,
        ly: Double,
        hChar: Double,
        nodeX: [Double],
        nodeY: [Double]
    ) -> [Int] {
        var pinned = Set<Int>()
        for crack in config.preCracks where crack.enabled && crack.mode == .damagePin {
            let p1x = crack.x1 * lx, p1y = crack.y1 * ly
            let p2x = crack.x2 * lx, p2y = crack.y2 * ly
            let dx = p2x - p1x, dy = p2y - p1y
            let len2 = dx * dx + dy * dy
            let tol = max(0.5 * hChar, crack.pinRadiusFactor * hChar)
            let tol2 = tol * tol
            for nd in 0..<nodeX.count {
                let x = nodeX[nd], y = nodeY[nd]
                let t = (len2 > 1e-18) ? min(1.0, max(0.0, ((x - p1x) * dx + (y - p1y) * dy) / len2)) : 0.0
                let qx = p1x + t * dx, qy = p1y + t * dy
                let d2 = (x - qx) * (x - qx) + (y - qy) * (y - qy)
                if d2 <= tol2 { pinned.insert(nd) }
            }
        }
        return pinned.sorted()
    }

    // MARK: - BC Evaluation & Harmonic Lifting

    static func evaluateBCRules(
        rules: [GeometryBCRule2D],
        nodeX: [Double],
        nodeY: [Double],
        bdyNodes: Set<Int>,
        lx: Double,
        ly: Double,
        hx: Double,
        hy: Double
    ) -> (fixU1: [Bool], fixU2: [Bool], fixWz: [Bool], g1: [Double], g2: [Double], matchedCounts: [Int]) {
        let n = nodeX.count
        var fixU1 = [Bool](repeating: false, count: n)
        var fixU2 = [Bool](repeating: false, count: n)
        var fixWz = [Bool](repeating: false, count: n)
        var g1 = [Double](repeating: 0.0, count: n)
        var g2 = [Double](repeating: 0.0, count: n)
        var matchedCounts = [Int](repeating: 0, count: rules.count)
        guard n > 0 else { return (fixU1, fixU2, fixWz, g1, g2, matchedCounts) }

        var minX = Double.infinity, maxX = -Double.infinity
        var minY = Double.infinity, maxY = -Double.infinity
        for nd in 0..<n {
            if nodeX[nd] < minX { minX = nodeX[nd] }
            if nodeX[nd] > maxX { maxX = nodeX[nd] }
            if nodeY[nd] < minY { minY = nodeY[nd] }
            if nodeY[nd] > maxY { maxY = nodeY[nd] }
        }
        let minL = min(lx, ly)
        let minH = min(hx, hy)

        for (rIdx, rule) in rules.enumerated() where rule.enabled && rule.kind != .free {
            let safeTol = rule.tol.isFinite ? max(1e-5, rule.tol) : 0.03
            let tolX = min(max(safeTol * minL, 0.35 * hx), 0.49 * hx)
            let tolY = min(max(safeTol * minL, 0.35 * hy), 0.49 * hy)
            let tolR = max(safeTol * minL, 0.35 * minH)
            let u1Val = rule.u1Value.isFinite ? rule.u1Value : 0.0
            let u2Val = rule.u2Value.isFinite ? rule.u2Value : 0.0
            let rawBx0 = rule.boxXMin.isFinite ? rule.boxXMin : 0.0
            let rawBx1 = rule.boxXMax.isFinite ? rule.boxXMax : 0.2
            let rawBy0 = rule.boxYMin.isFinite ? rule.boxYMin : 0.0
            let rawBy1 = rule.boxYMax.isFinite ? rule.boxYMax : 0.2
            let cCx = (rule.circleCx.isFinite ? rule.circleCx : 0.5) * lx
            let cCy = (rule.circleCy.isFinite ? rule.circleCy : 0.5) * ly
            let cRad = (rule.circleR.isFinite ? max(0.0, rule.circleR) : 0.15) * minL

            for nd in 0..<n {
                let x = nodeX[nd], y = nodeY[nd]
                let hit: Bool
                switch rule.selector {
                case .left:
                    hit = bdyNodes.contains(nd) && (x <= minX + tolX)
                case .right:
                    hit = bdyNodes.contains(nd) && (x >= maxX - tolX)
                case .bottom:
                    hit = bdyNodes.contains(nd) && (y <= minY + tolY)
                case .top:
                    hit = bdyNodes.contains(nd) && (y >= maxY - tolY)
                case .box:
                    let bx0 = min(rawBx0, rawBx1) * lx - 1e-6 * minL
                    let bx1 = max(rawBx0, rawBx1) * lx + 1e-6 * minL
                    let by0 = min(rawBy0, rawBy1) * ly - 1e-6 * minL
                    let by1 = max(rawBy0, rawBy1) * ly + 1e-6 * minL
                    hit = bdyNodes.contains(nd) && (x >= bx0 && x <= bx1 && y >= by0 && y <= by1)
                case .circleBoundary:
                    let r = hypot(x - cCx, y - cCy)
                    hit = bdyNodes.contains(nd) && abs(r - cRad) <= tolR
                }
                guard hit else { continue }
                matchedCounts[rIdx] += 1

                switch rule.kind {
                case .fixed:
                    fixU1[nd] = true; g1[nd] = 0.0
                    fixU2[nd] = true; g2[nd] = 0.0
                    if rule.fixWz { fixWz[nd] = true }
                case .rollerX:
                    fixU2[nd] = true; g2[nd] = u2Val
                    if rule.fixWz { fixWz[nd] = true }
                case .rollerY:
                    fixU1[nd] = true; g1[nd] = u1Val
                    if rule.fixWz { fixWz[nd] = true }
                case .prescribedDisp:
                    fixU1[nd] = true; g1[nd] = u1Val
                    fixU2[nd] = true; g2[nd] = u2Val
                    if rule.fixWz { fixWz[nd] = true }
                case .prescribedRadial:
                    let dxR = x - cCx
                    let dyR = y - cCy
                    let rLen = hypot(dxR, dyR)
                    let erx = rLen > 1e-12 ? dxR / rLen : 0.0
                    let ery = rLen > 1e-12 ? dyR / rLen : 0.0
                    let etx = -ery
                    let ety = erx
                    fixU1[nd] = true; g1[nd] = u1Val * erx + u2Val * etx
                    fixU2[nd] = true; g2[nd] = u1Val * ery + u2Val * ety
                    if rule.fixWz { fixWz[nd] = true }
                case .free:
                    break
                }
            }
        }
        return (fixU1, fixU2, fixWz, g1, g2, matchedCounts)
    }

    static func collectBoundaryNodeSet(tris: [(Int, Int, Int)]) -> Set<Int> {
        var edgeCounts: [UInt64: (Int, Int, Int)] = [:]
        edgeCounts.reserveCapacity(tris.count * 2)
        for t in tris {
            let cs = [(t.0, t.1), (t.1, t.2), (t.2, t.0)]
            for (u, v) in cs {
                let lo = min(u, v), hi = max(u, v)
                let key = (UInt64(UInt32(lo)) << 32) | UInt64(UInt32(hi))
                if let prev = edgeCounts[key] {
                    edgeCounts[key] = (prev.0, prev.1, prev.2 + 1)
                } else {
                    edgeCounts[key] = (u, v, 1)
                }
            }
        }
        var bdy = Set<Int>()
        for (_, info) in edgeCounts where info.2 == 1 {
            bdy.insert(info.0)
            bdy.insert(info.1)
        }
        return bdy
    }

    static func solveHarmonicLiftingTris(
        nodeX: [Double],
        nodeY: [Double],
        tris: [(Int, Int, Int)],
        fixed: [Bool],
        prescribed: [Double]
    ) -> [Double] {
        let nNodes = nodeX.count
        var u0 = prescribed
        var freeIdx = [Int](repeating: -1, count: nNodes)
        var nFree = 0
        var fixedCount = 0
        var hasNonZero = false
        for nd in 0..<nNodes {
            if fixed[nd] {
                fixedCount += 1
                if abs(prescribed[nd]) > 1e-15 { hasNonZero = true }
            } else {
                freeIdx[nd] = nFree
                nFree += 1
            }
        }
        if nFree == 0 || fixedCount == 0 || !hasNonZero {
            if fixedCount == 0 { return [Double](repeating: 0.0, count: nNodes) }
            return u0
        }

        var colSets = Array(repeating: Set<Int>(), count: nFree)
        for t in tris {
            let ns = [t.0, t.1, t.2]
            for i in 0..<3 {
                let fi = freeIdx[ns[i]]
                guard fi >= 0 else { continue }
                for j in 0..<3 {
                    let fj = freeIdx[ns[j]]
                    if fj >= 0 && fj <= fi { colSets[fi].insert(fj) }
                }
            }
        }
        let pat = SparseSymmetricPattern(n: nFree, upperColumnRows: colSets.map { Array($0) })
        var vals = [Double](repeating: 0.0, count: pat.nnz)
        var rhs = [Double](repeating: 0.0, count: nFree)

        for t in tris {
            let ns = [t.0, t.1, t.2]
            let x0 = nodeX[ns[0]], y0 = nodeY[ns[0]]
            let x1 = nodeX[ns[1]], y1 = nodeY[ns[1]]
            let x2 = nodeX[ns[2]], y2 = nodeY[ns[2]]
            let twiceA = max(1e-18, abs((x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0)))
            let inv2A = 1.0 / twiceA
            let area = 0.5 * twiceA
            let gx = [(y1 - y2) * inv2A, (y2 - y0) * inv2A, (y0 - y1) * inv2A]
            let gy = [(x2 - x1) * inv2A, (x0 - x2) * inv2A, (x1 - x0) * inv2A]
            for a in 0..<3 {
                let fa = freeIdx[ns[a]]
                guard fa >= 0 else { continue }
                for b in 0..<3 {
                    let ke = area * (gx[a] * gx[b] + gy[a] * gy[b])
                    let fb = freeIdx[ns[b]]
                    if fb >= 0 {
                        if fa <= fb, let p = pat.entryIndex(row: fa, col: fb) { vals[p] += ke }
                    } else {
                        rhs[fa] -= ke * prescribed[ns[b]]
                    }
                }
            }
        }
        var maxD = 1.0
        for p in pat.diagOffsets {
            let av = abs(vals[p])
            if av > maxD { maxD = av }
        }
        let reg = 1e-13 * maxD
        for p in pat.diagOffsets { vals[p] += reg }
        let chol = SparseCholeskyFactor(matrix: SparseSymmetricCSC(pattern: pat, values: vals))
        let freeSol = chol.solve(rhs)
        for nd in 0..<nNodes {
            let fi = freeIdx[nd]
            if fi >= 0 {
                let val = freeSol[fi]
                u0[nd] = val.isFinite ? val : 0.0
            } else if !u0[nd].isFinite {
                u0[nd] = 0.0
            }
        }
        return u0
    }

    static func resolveFilmMeshBCsTris(
        config: MacroscopicGeometryConfig2D,
        filmNodeX: [Double],
        filmNodeY: [Double],
        filmTris: [(Int, Int, Int)],
        filmBdyNodes: Set<Int>,
        mappedSubFixU1: [Bool],
        mappedSubFixU2: [Bool],
        mappedSubFixWz: [Bool],
        mappedSubU0_1: [Double],
        mappedSubU0_2: [Double],
        lx: Double,
        ly: Double,
        hx: Double,
        hy: Double
    ) -> (
        fixU1: [Bool],
        fixU2: [Bool],
        fixWz: [Bool],
        u0_1: [Double],
        u0_2: [Double],
        deltaU0_1: [Double]?,
        deltaU0_2: [Double]?,
        matchedCounts: [Int]
    ) {
        let n = filmNodeX.count
        switch config.filmBCMode {
        case .freeEdges:
            let noFix = [Bool](repeating: false, count: n)
            return (noFix, noFix, noFix, mappedSubU0_1, mappedSubU0_2, nil, nil, [])
        case .matchSubstrate:
            return (mappedSubFixU1, mappedSubFixU2, mappedSubFixWz, mappedSubU0_1, mappedSubU0_2, nil, nil, [])
        case .custom:
            let filmBCs = evaluateBCRules(
                rules: config.filmBCRules, nodeX: filmNodeX, nodeY: filmNodeY, bdyNodes: filmBdyNodes,
                lx: lx, ly: ly, hx: hx, hy: hy
            )
            let hasU1 = filmBCs.fixU1.contains(true)
            let hasU2 = filmBCs.fixU2.contains(true)
            let filmU0_1 = hasU1
                ? solveHarmonicLiftingTris(nodeX: filmNodeX, nodeY: filmNodeY, tris: filmTris, fixed: filmBCs.fixU1, prescribed: filmBCs.g1)
                : mappedSubU0_1
            let filmU0_2 = hasU2
                ? solveHarmonicLiftingTris(nodeX: filmNodeX, nodeY: filmNodeY, tris: filmTris, fixed: filmBCs.fixU2, prescribed: filmBCs.g2)
                : mappedSubU0_2
            var du1 = [Double](repeating: 0.0, count: n)
            var du2 = [Double](repeating: 0.0, count: n)
            var maxAbsDelta = 0.0
            for i in 0..<n {
                let d1 = filmU0_1[i] - mappedSubU0_1[i]
                let d2 = filmU0_2[i] - mappedSubU0_2[i]
                du1[i] = d1; du2[i] = d2
                let m = max(abs(d1), abs(d2))
                if m > maxAbsDelta { maxAbsDelta = m }
            }
            let useDelta = maxAbsDelta > 1e-14
            return (filmBCs.fixU1, filmBCs.fixU2, filmBCs.fixWz, filmU0_1, filmU0_2, useDelta ? du1 : nil, useDelta ? du2 : nil, filmBCs.matchedCounts)
        }
    }

    private static func solveHarmonicLifting(
        nodeX: [Double],
        nodeY: [Double],
        quads: [(Int, Int, Int, Int)],
        fixed: [Bool],
        prescribed: [Double]
    ) -> [Double] {
        let nNodes = nodeX.count
        var u0 = prescribed
        var freeIdx = [Int](repeating: -1, count: nNodes)
        var nFree = 0
        var fixedCount = 0
        var hasNonZero = false
        for nd in 0..<nNodes {
            if fixed[nd] {
                fixedCount += 1
                if abs(prescribed[nd]) > 1e-15 { hasNonZero = true }
            } else {
                freeIdx[nd] = nFree
                nFree += 1
            }
        }
        if nFree == 0 || fixedCount == 0 || !hasNonZero {
            if fixedCount == 0 { return [Double](repeating: 0.0, count: nNodes) }
            return u0
        }

        var colSets = Array(repeating: Set<Int>(), count: nFree)
        for q in quads {
            let ns = [q.0, q.1, q.2, q.3]
            for i in 0..<4 {
                let fi = freeIdx[ns[i]]
                guard fi >= 0 else { continue }
                for j in 0..<4 {
                    let fj = freeIdx[ns[j]]
                    if fj >= 0 && fj <= fi {
                        colSets[fi].insert(fj)
                    }
                }
            }
        }
        let pat = SparseSymmetricPattern(n: nFree, upperColumnRows: colSets.map { Array($0) })
        var vals = [Double](repeating: 0.0, count: pat.nnz)
        var rhs = [Double](repeating: 0.0, count: nFree)

        for q in quads {
            let ns = (q.0, q.1, q.2, q.3)
            let x0 = nodeX[ns.0], x1 = nodeX[ns.1], x2 = nodeX[ns.2], x3 = nodeX[ns.3]
            let y0 = nodeY[ns.0], y1 = nodeY[ns.1], y2 = nodeY[ns.2], y3 = nodeY[ns.3]
            let ndArr = [ns.0, ns.1, ns.2, ns.3]
            var dNdx = [Double](repeating: 0.0, count: 4)
            var dNdy = [Double](repeating: 0.0, count: 4)

            for eta in gpCoords {
                for xi in gpCoords {
                    let g0xi = -0.25 * (1.0 - eta), g1xi = 0.25 * (1.0 - eta), g2xi = 0.25 * (1.0 + eta), g3xi = -0.25 * (1.0 + eta)
                    let g0et = -0.25 * (1.0 - xi),  g1et = -0.25 * (1.0 + xi), g2et = 0.25 * (1.0 + xi),  g3et = 0.25 * (1.0 - xi)
                    let dx_dxi  = g0xi * x0 + g1xi * x1 + g2xi * x2 + g3xi * x3
                    let dx_deta = g0et * x0 + g1et * x1 + g2et * x2 + g3et * x3
                    let dy_dxi  = g0xi * y0 + g1xi * y1 + g2xi * y2 + g3xi * y3
                    let dy_deta = g0et * y0 + g1et * y1 + g2et * y2 + g3et * y3
                    let detJ = max(1e-18, dx_dxi * dy_deta - dx_deta * dy_dxi)
                    let invJ = 1.0 / detJ

                    dNdx[0] = ( dy_deta * g0xi - dy_dxi * g0et) * invJ
                    dNdx[1] = ( dy_deta * g1xi - dy_dxi * g1et) * invJ
                    dNdx[2] = ( dy_deta * g2xi - dy_dxi * g2et) * invJ
                    dNdx[3] = ( dy_deta * g3xi - dy_dxi * g3et) * invJ
                    dNdy[0] = (-dx_deta * g0xi + dx_dxi * g0et) * invJ
                    dNdy[1] = (-dx_deta * g1xi + dx_dxi * g1et) * invJ
                    dNdy[2] = (-dx_deta * g2xi + dx_dxi * g2et) * invJ
                    dNdy[3] = (-dx_deta * g3xi + dx_dxi * g3et) * invJ

                    for a in 0..<4 {
                        let fa = freeIdx[ndArr[a]]
                        guard fa >= 0 else { continue }
                        for b in 0..<4 {
                            let ke = detJ * (dNdx[a] * dNdx[b] + dNdy[a] * dNdy[b])
                            let fb = freeIdx[ndArr[b]]
                            if fb >= 0 {
                                if fa <= fb, let p = pat.entryIndex(row: fa, col: fb) {
                                    vals[p] += ke
                                }
                            } else {
                                rhs[fa] -= ke * prescribed[ndArr[b]]
                            }
                        }
                    }
                }
            }
        }

        // Tiny diagonal guard for any floating sub-island without Dirichlet pinning
        var maxD = 1.0
        for p in pat.diagOffsets {
            let av = abs(vals[p])
            if av > maxD { maxD = av }
        }
        let reg = 1e-13 * maxD
        for p in pat.diagOffsets { vals[p] += reg }

        let laplacian = SparseSymmetricCSC(pattern: pat, values: vals)
        let chol = SparseCholeskyFactor(matrix: laplacian)
        let freeSol = chol.solve(rhs)
        for nd in 0..<nNodes {
            let fi = freeIdx[nd]
            if fi >= 0 {
                let val = freeSol[fi]
                u0[nd] = val.isFinite ? val : 0.0
            } else if !u0[nd].isFinite {
                u0[nd] = 0.0
            }
        }
        return u0
    }
}
