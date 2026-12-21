import SwiftUI
import Observation
import simd
import VarContCore

private let posixLocale = Locale(identifier: "en_US_POSIX")
private func posixFormat(_ format: String, _ args: CVarArg...) -> String {
    String(format: format, locale: posixLocale, arguments: args)
}

/// Isolated 120 Hz HUD state for Metal hover/zoom/box-zoom overlays so pointer movement
/// never invalidates `Field2DInspectorView.body` or rebuilds GPU mesh arrays.
@Observable
@MainActor
private final class Field2DHUDState {
    var hoveredWorld: SIMD2<Float>? = nil
    var zoomRel: Float = 1.0
    var boxMarquee: CGRect? = nil
}

/// Memoizes CPU-side `MeshGeometry`, `MeshValues`, `MeshDisplacements`, and `MeshQuiver` across SwiftUI view updates.
@MainActor
private final class Field2DMeshCache {
    private var lastGeomID: String?
    private var cachedGeometry: MeshGeometry?

    private var lastValKey: Int?
    private var cachedValues: (MeshValues, Float, Float)?

    private var lastDispKey: Int?
    private var cachedDisplacements: MeshDisplacements?

    private var lastQuiverKey: Int?
    private var cachedQuiver: MeshQuiver?

    private var lastFFTKey: Int?
    private var cachedFFT: AlphaFourierSpectrum2D?

    private var lastTopoKey: Int?
    private var cachedTopo: CrackTopologyResult2D?
    private var lastTopoOverlayKey: Int?
    private var cachedTopoOverlay: MeshTopologyOverlay?

    private var lastSpatialKey: (geomID: String, ver: Int, deformBits: UInt32)?
    private var cachedSpatialIndex: QuadSpatialIndex?

    func geometry(for snap: FieldSnapshot2D, filmOutlineSource: FieldSnapshot2D? = nil) -> MeshGeometry {
        let gid = Field2DMeshBuilder.geometryID(for: snap, filmOutlineSource: filmOutlineSource)
        if gid == lastGeomID, let g = cachedGeometry {
            return g
        }
        let g = Field2DMeshBuilder.buildGeometry(for: snap, filmOutlineSource: filmOutlineSource)
        lastGeomID = gid
        cachedGeometry = g
        return g
    }

    func spatialIndex(for snap: FieldSnapshot2D, version: Int, deformScale: Float) -> QuadSpatialIndex? {
        guard snap.isUnstructured else { return nil }
        let gid = Field2DMeshBuilder.geometryID(for: snap)
        let bits = deformScale.bitPattern
        if let lk = lastSpatialKey, lk.geomID == gid && lk.ver == version && lk.deformBits == bits {
            return cachedSpatialIndex
        }
        let idx = QuadSpatialIndex(snap: snap, deformScale: Double(deformScale))
        lastSpatialKey = (gid, version, bits)
        cachedSpatialIndex = idx
        return idx
    }

    func sample(
        snap: FieldSnapshot2D,
        version: Int,
        field: [Double],
        at world: SIMD2<Float>,
        deformScale: Float
    ) -> Double? {
        let sIdx = spatialIndex(for: snap, version: version, deformScale: deformScale)
        return Field2DMeshBuilder.sample(snap: snap, field: field, at: world, deformScale: deformScale, spatialIndex: sIdx)
    }

    func values(
        for snap: FieldSnapshot2D,
        mode: Field2DDisplayMode,
        includeCrackOverlay: Bool,
        version: Int,
        elementFragmentID: [Int32]? = nil
    ) -> (MeshValues, Float, Float) {
        if version == lastValKey, let v = cachedValues {
            return v
        }
        let built = Field2DMeshBuilder.buildValues(
            for: snap,
            mode: mode,
            version: version,
            includeCrackOverlay: includeCrackOverlay,
            elementFragmentID: elementFragmentID
        )
        lastValKey = version
        cachedValues = built
        return built
    }

    func displacements(for snap: FieldSnapshot2D, version: Int, filmOutlineSource: FieldSnapshot2D? = nil) -> MeshDisplacements? {
        guard snap.isPhaseField else { return nil }
        if version == lastDispKey {
            return cachedDisplacements
        }
        let built = Field2DMeshBuilder.buildDisplacements(for: snap, version: version, filmOutlineSource: filmOutlineSource)
        lastDispKey = version
        cachedDisplacements = built
        return built
    }

    func quiver(for snap: FieldSnapshot2D, version: Int, deformScale: Float) -> MeshQuiver {
        var hasher = Hasher()
        hasher.combine(version)
        hasher.combine(Int(round(deformScale * 100)))
        let qKey = hasher.finalize()
        if qKey == lastQuiverKey, let q = cachedQuiver {
            return q
        }
        let built = Field2DMeshBuilder.buildStrainQuiver(for: snap, version: qKey, deformScale: deformScale)
        lastQuiverKey = qKey
        cachedQuiver = built
        return built
    }

    func fftSpectrum(
        for snap: FieldSnapshot2D,
        stabilityMap: PhaseFieldGrowthRateMap2D?,
        version: Int
    ) -> AlphaFourierSpectrum2D? {
        guard snap.isPhaseField else { return nil }
        var hasher = Hasher()
        hasher.combine(version)
        if let sm = stabilityMap, sm.isValid {
            hasher.combine(sm.qMax.bitPattern)
            hasher.combine(sm.lambdaGrowth.bitPattern)
            hasher.combine(sm.muEval.bitPattern)
            hasher.combine(sm.peakSpots.count)
        } else {
            hasher.combine(0)
        }
        let fKey = hasher.finalize()
        if fKey == lastFFTKey {
            return cachedFFT
        }
        let built = AlphaFourierAnalyzer.computeSpectrum(from: snap, stabilityMap: stabilityMap)
        lastFFTKey = fKey
        cachedFFT = built
        return built
    }

    func topology(
        for snap: FieldSnapshot2D,
        alphaThreshold: Double,
        version: Int
    ) -> CrackTopologyResult2D? {
        guard snap.isPhaseField else { return nil }
        var hasher = Hasher()
        hasher.combine(version)
        hasher.combine(Int(round(alphaThreshold * 100)))
        let tKey = hasher.finalize()
        if tKey == lastTopoKey {
            return cachedTopo
        }
        let built = CrackTopologyAnalyzer2D.analyze(
            snapshot: snap,
            options: CrackTopologyOptions(alphaThreshold: alphaThreshold)
        )
        lastTopoKey = tKey
        cachedTopo = built
        return built
    }

    func topologyOverlay(
        from result: CrackTopologyResult2D,
        snap: FieldSnapshot2D,
        version: Int
    ) -> MeshTopologyOverlay {
        if version == lastTopoOverlayKey, let ov = cachedTopoOverlay {
            return ov
        }
        let built = Field2DMeshBuilder.buildTopologyOverlay(from: result, snap: snap, version: version)
        lastTopoOverlayKey = version
        cachedTopoOverlay = built
        return built
    }
}

/// Interactive GPU Metal 2D FEM Field Inspector synced at 120 fps with hovered/pinned bifurcation points.
/// Supports both Stage 1 2D Scalar C¹ B-splines and Stage 2 2D Vectorial Phase-Field Fracture Q1 FEM (with GPU deformation).
public struct Field2DInspectorView: View {
    let snapshot: FieldSnapshot2D
    let snapshotKey: Int
    @Binding var deformScale: Double
    @Binding var displayMode: Field2DDisplayMode
    @Binding var colormap: MeshColormap
    @Binding var showWireframe: Bool
    @Binding var showGrainBoundaries: Bool
    @Binding var showCrackOverlay: Bool
    @Binding var showQuiver: Bool
    @Binding var showFFT: Bool
    @Binding var fftLogScale: Bool
    var stabilityMap: PhaseFieldGrowthRateMap2D? = nil
    var autoSelectConicToken: Int = 0
    var suppressAutoDisplaySync: Bool = false
    var paramLabel: String = "ε̄"
    var branchEvolutionKey: Int = 0
    var computeTopologyEvolution: (@MainActor (Double) async -> [CrackTopologyEvolutionPoint2D])? = nil

    @State private var boxZoomActive: Bool = false
    @State private var fitToken: Int = 0
    @State private var zoomInToken: Int = 0
    @State private var zoomOutToken: Int = 0
    @State private var showTopology: Bool = false
    @State private var topologyAlphaTh: Double = 0.5
    @State private var showSkeletonOverlay: Bool = true
    @State private var evolutionPoints: [CrackTopologyEvolutionPoint2D] = []
    @State private var isComputingEvolution: Bool = false
    @State private var evolutionGeneration: Int = 0
    @State private var evolutionTask: Task<Void, Never>? = nil
    @State private var hud = Field2DHUDState()
    @State private var cache = Field2DMeshCache()

    public init(
        snapshot: FieldSnapshot2D,
        snapshotKey: Int,
        deformScale: Binding<Double> = .constant(0.0),
        displayMode: Binding<Field2DDisplayMode> = .constant(.damageAlpha),
        colormap: Binding<MeshColormap> = .constant(.inferno),
        showWireframe: Binding<Bool> = .constant(true),
        showGrainBoundaries: Binding<Bool> = .constant(true),
        showCrackOverlay: Binding<Bool> = .constant(true),
        showQuiver: Binding<Bool> = .constant(false),
        showFFT: Binding<Bool> = .constant(false),
        fftLogScale: Binding<Bool> = .constant(true),
        stabilityMap: PhaseFieldGrowthRateMap2D? = nil,
        autoSelectConicToken: Int = 0,
        suppressAutoDisplaySync: Bool = false,
        paramLabel: String = "ε̄",
        branchEvolutionKey: Int = 0,
        computeTopologyEvolution: (@MainActor (Double) async -> [CrackTopologyEvolutionPoint2D])? = nil
    ) {
        self.snapshot = snapshot
        self.snapshotKey = snapshotKey
        self._deformScale = deformScale
        self._displayMode = displayMode
        self._colormap = colormap
        self._showWireframe = showWireframe
        self._showGrainBoundaries = showGrainBoundaries
        self._showCrackOverlay = showCrackOverlay
        self._showQuiver = showQuiver
        self._showFFT = showFFT
        self._fftLogScale = fftLogScale
        self.stabilityMap = stabilityMap
        self.autoSelectConicToken = autoSelectConicToken
        self.suppressAutoDisplaySync = suppressAutoDisplaySync
        self.paramLabel = paramLabel
        self.branchEvolutionKey = branchEvolutionKey
        self.computeTopologyEvolution = computeTopologyEvolution
    }

    private var availableModes: [Field2DDisplayMode] {
        Field2DDisplayMode.modes(for: snapshot)
    }

    private var effectiveMode: Field2DDisplayMode {
        availableModes.contains(displayMode) ? displayMode : (snapshot.isPhaseField ? .damageAlpha : .gradNorm)
    }

    private var effectiveColormap: MeshColormap {
        availableModes.contains(displayMode) ? colormap : effectiveMode.defaultColormap(for: snapshot)
    }

    public var body: some View {
        let mode = effectiveMode
        let cmap = effectiveColormap
        let activeSnap = Field2DMeshBuilder.displaySnapshot(for: snapshot, mode: mode)
        let filmOutlineSource: FieldSnapshot2D? = (activeSnap.meshGeometryTag != snapshot.meshGeometryTag) ? snapshot : nil
        var activeKeyHasher = Hasher()
        activeKeyHasher.combine(snapshotKey)
        activeKeyHasher.combine(filmOutlineSource != nil)
        let activeSnapKey = activeKeyHasher.finalize()
        let effDeform = activeSnap.isPhaseField ? Float(deformScale) : 0.0
        let hasGrainGeometry = (activeSnap.grainID != nil || activeSnap.grainOrientation != nil)
        let supportsCrackOverlay = activeSnap.isPhaseField && (mode == .grainOrientation || mode == .grainModulus || mode == .fragmentID)
        let includeCrackOverlay = showCrackOverlay && supportsCrackOverlay
        let needTopology = snapshot.isPhaseField && (showTopology || mode == .fragmentID)
        let topoResult: CrackTopologyResult2D? = needTopology
            ? cache.topology(for: snapshot, alphaThreshold: topologyAlphaTh, version: snapshotKey)
            : nil
        let topoOverlay: MeshTopologyOverlay? = (showTopology && showSkeletonOverlay && topoResult != nil && filmOutlineSource == nil)
            ? cache.topologyOverlay(
                from: topoResult!,
                snap: snapshot,
                version: snapshotKey &+ Int(round(topologyAlphaTh * 100)) &* 31
            )
            : nil
        let geometry = cache.geometry(for: activeSnap, filmOutlineSource: filmOutlineSource)
        var valHasher = Hasher()
        valHasher.combine(activeSnapKey)
        valHasher.combine(mode)
        valHasher.combine(includeCrackOverlay)
        if mode == .fragmentID {
            valHasher.combine(Int(round(topologyAlphaTh * 100)))
        }
        let valVersion = valHasher.finalize()
        let (values, vmin, vmax) = cache.values(
            for: activeSnap,
            mode: mode,
            includeCrackOverlay: includeCrackOverlay,
            version: valVersion,
            elementFragmentID: (mode == .fragmentID) ? topoResult?.elementFragmentID : nil
        )
        let displacements = cache.displacements(for: activeSnap, version: activeSnapKey, filmOutlineSource: filmOutlineSource)
        let quiver: MeshQuiver? = showQuiver
            ? cache.quiver(for: activeSnap, version: activeSnapKey, deformScale: effDeform)
            : nil

        var appearance = MeshAppearance()
        appearance.colormap = cmap
        appearance.rangeMin = vmin
        appearance.rangeMax = vmax
        appearance.showEdges = showWireframe
        appearance.showGrainBoundaries = showGrainBoundaries && hasGrainGeometry
        let isBrightCmap = (cmap == .viridis || cmap == .turbo || cmap == .coolwarm || cmap == .cyclic)
        appearance.grainBoundaryColor = isBrightCmap
            ? SIMD4<Float>(0.05, 0.07, 0.11, 0.84)
            : SIMD4<Float>(0.92, 0.97, 1.0, 0.82)
        appearance.showCrackOverlay = includeCrackOverlay
        appearance.showArrows = showQuiver
        appearance.deformScale = effDeform

        return VStack(spacing: 0) {
            // Controls bar (overlay-isolated so unscrolled width never pushes HSplitView/VSplitView bounds)
            Color.clear
                .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, minHeight: 30, maxHeight: 30)
                .overlay(alignment: .leading) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Picker("Field", selection: Binding(
                                get: { effectiveMode },
                                set: { newMode in
                                    displayMode = newMode
                                    colormap = (newMode == .conicMode && ((snapshot.conicMode?.min() ?? 0.0) < -1e-4))
                                        ? .coolwarm
                                        : newMode.defaultColormap(for: snapshot)
                                }
                            )) {
                                ForEach(availableModes) { m in
                                    Text(m.menuLabel(for: snapshot)).tag(m)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .controlSize(.small)
                            .frame(width: 158)

                            Picker("Colormap", selection: $colormap) {
                                ForEach(MeshColormap.allCases) { c in
                                    Text(c.rawValue).tag(c)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .controlSize(.small)
                            .frame(width: 102)

                            Toggle("Mesh", isOn: $showWireframe)
                                .toggleStyle(.checkbox)
                                .font(.caption)
                                .fixedSize()

                            if hasGrainGeometry {
                                Toggle("GBs", isOn: $showGrainBoundaries)
                                    .toggleStyle(.checkbox)
                                    .font(.caption)
                                    .fixedSize()
                                    .help("Overlay polycrystal Voronoi grain boundaries on the 2D field")
                            }

                            if supportsCrackOverlay {
                                Toggle("Cracks α", isOn: $showCrackOverlay)
                                    .toggleStyle(.checkbox)
                                    .font(.caption)
                                    .fixedSize()
                                    .help("Overlay damage phase field α(X) directly onto the polycrystal grains")
                            }

                            let isSubOv = activeSnap.meshKindLabel.contains("Substrate")
                            let quiverSym = isSubOv ? "wˢ" : activeSnap.quiverSymbol
                            let quiverHelp = activeSnap.isPhaseField
                                ? (isSubOv
                                    ? "Overlay arrows for the substrate in-plane displacement fluctuation wˢ = uˢ − ε̄E₀(X − X_c), scaled to max |wˢ|."
                                    : (activeSnap.isBilayer
                                        ? "Overlay arrows for the film in-plane displacement fluctuation wᶠ = uᶠ − ε̄E₀(X − X_c), scaled to max |wᶠ|."
                                        : "Overlay arrows for the in-plane displacement fluctuation w = u − ε̄E₀(X − X_c), scaled to max |w|."))
                                : "Overlay arrows for the 2D strain gradient ∇u = (u,₁, u,₂), scaled to max |∇u|."
                            Toggle("Quiver \(quiverSym)", isOn: $showQuiver)
                                .toggleStyle(.checkbox)
                                .font(.caption)
                                .fixedSize()
                                .help(quiverHelp)

                            if snapshot.supportsRegularFFT {
                                Toggle("FFT(α)", isOn: $showFFT)
                                    .toggleStyle(.checkbox)
                                    .font(.caption)
                                    .fixedSize()
                                    .help("Show live 2D Fourier power spectrum |α̂(q)|² with analytical linear-stability modes overlaid.")
                            }

                            if snapshot.isPhaseField {
                                Toggle("Topology", isOn: $showTopology)
                                    .toggleStyle(.checkbox)
                                    .font(.caption)
                                    .fixedSize()
                                    .help("Analyze crack-network fragmentation, medial-axis skeleton, spacing, tips, T/Y junctions, and orientation rose diagram.")
                            }

                            if snapshot.isPhaseField {
                                HStack(spacing: 4) {
                                    Text("Deform")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Slider(value: $deformScale, in: 0.0...2.0, step: 0.05)
                                        .controlSize(.small)
                                        .frame(width: 68)
                                    Text(posixFormat("%.2f×", deformScale))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 34, alignment: .trailing)
                                }
                                .fixedSize()
                            }

                            Divider().frame(height: 14)

                            Button { zoomInToken += 1 } label: { Image(systemName: "plus.magnifyingglass") }
                                .buttonStyle(.borderless).help("Zoom In")
                            Button { zoomOutToken += 1 } label: { Image(systemName: "minus.magnifyingglass") }
                                .buttonStyle(.borderless).help("Zoom Out")
                            Button { boxZoomActive.toggle() } label: {
                                Image(systemName: "rectangle.dashed")
                                    .foregroundStyle(boxZoomActive ? Color.accentColor : Color.primary)
                            }
                            .buttonStyle(.borderless)
                            .help("Box Zoom (or hold Shift + drag)")
                            Button { fitToken += 1 } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                                .buttonStyle(.borderless).help("Fit to View (or double-click)")
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 30, alignment: .center)
                    }
                }
                .clipped()
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))

            Divider()

            HStack(spacing: 0) {
                ZStack {
                    MetalMesh2DView(
                        geometry: geometry,
                        values: values,
                        displacements: displacements,
                        quiver: quiver,
                        topologyOverlay: topoOverlay,
                        appearance: appearance,
                        fitToken: fitToken,
                        zoomInToken: zoomInToken,
                        zoomOutToken: zoomOutToken,
                        boxZoomActive: boxZoomActive,
                        onHover: { hud.hoveredWorld = $0 },
                        onZoomChange: { hud.zoomRel = $0 },
                        onBoxZoomChange: { hud.boxMarquee = $0 },
                        onBoxZoomComplete: { boxZoomActive = false }
                    )

                    if showQuiver {
                        Field2DQuiverLegendPill(
                            snapshot: activeSnap,
                            snapshotKey: activeSnapKey,
                            cache: cache,
                            quiver: quiver,
                            deformScale: effDeform,
                            hud: hud
                        )
                    }

                    Field2DBoxMarqueeOverlay(hud: hud)
                }
                .frame(minWidth: 90, idealWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)

                // Compact vertical colorbar
                Colorbar2DView(
                    colormap: cmap,
                    label: mode.shortLabel(for: snapshot),
                    vmin: Double(vmin),
                    vmax: Double(vmax)
                )
                .frame(width: 86)
                .padding(.vertical, 10)
                .padding(.horizontal, 6)
                .background(Color(nsColor: .windowBackgroundColor))

                if snapshot.supportsRegularFFT && showFFT {
                    Divider()
                    let fft = cache.fftSpectrum(for: snapshot, stabilityMap: stabilityMap, version: snapshotKey)
                    AlphaFourierSpectrumPanelView(
                        spectrum: fft,
                        stabilityMap: stabilityMap,
                        logScale: $fftLogScale
                    )
                    .frame(minWidth: 165, idealWidth: 248, maxWidth: 248)
                    .background(Color(nsColor: .windowBackgroundColor))
                }

                if snapshot.isPhaseField && showTopology, let topo = topoResult {
                    Divider()
                    CrackTopologyPanelView(
                        result: topo,
                        alphaThreshold: $topologyAlphaTh,
                        showSkeletonOverlay: $showSkeletonOverlay,
                        paramLabel: paramLabel,
                        canComputeEvolution: computeTopologyEvolution != nil,
                        evolutionPoints: $evolutionPoints,
                        isComputingEvolution: $isComputingEvolution,
                        onComputeEvolution: {
                            guard let fn = computeTopologyEvolution, !isComputingEvolution else { return }
                            let th = topologyAlphaTh
                            evolutionGeneration &+= 1
                            let gen = evolutionGeneration
                            evolutionTask?.cancel()
                            isComputingEvolution = true
                            evolutionTask = Task { @MainActor in
                                let pts = await fn(th)
                                guard evolutionGeneration == gen, !Task.isCancelled else { return }
                                evolutionPoints = pts
                                isComputingEvolution = false
                            }
                        }
                    )
                    .frame(minWidth: 170, idealWidth: 258, maxWidth: 258)
                    .background(Color(nsColor: .windowBackgroundColor))
                }
            }

            Divider()
            Color.clear
                .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, minHeight: 22, maxHeight: 22)
                .overlay(alignment: .leading) {
                    Field2DHoverReadoutView(
                        snapshot: activeSnap,
                        snapshotKey: activeSnapKey,
                        cache: cache,
                        displayMode: mode,
                        deformScale: effDeform,
                        hud: hud,
                        topoResult: topoResult
                    )
                    .truncationMode(.tail)
                    .padding(.horizontal, 10)
                }
                .clipped()
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        }
        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: branchEvolutionKey) { _, _ in
            evolutionGeneration &+= 1
            evolutionTask?.cancel()
            evolutionTask = nil
            isComputingEvolution = false
            evolutionPoints = []
        }
        .onChange(of: topologyAlphaTh) { _, _ in
            evolutionGeneration &+= 1
            evolutionTask?.cancel()
            evolutionTask = nil
            isComputingEvolution = false
            evolutionPoints = []
        }
        .onDisappear {
            evolutionGeneration &+= 1
            evolutionTask?.cancel()
            evolutionTask = nil
        }
        .onAppear {
            syncDefaultDisplayMode(forceReset: false)
        }
        .onChange(of: snapshot.isPhaseField) { _, _ in
            guard !suppressAutoDisplaySync else { return }
            syncDefaultDisplayMode(forceReset: true)
        }
        .onChange(of: snapshot.elementCount) { oldCount, newCount in
            guard !suppressAutoDisplaySync else { return }
            let wfCap = snapshot.isTriangular ? 7200 : 3600
            if newCount > wfCap {
                showWireframe = false
            } else if oldCount > wfCap {
                showWireframe = true
            }
        }
        .onChange(of: snapshot.conicMode != nil) { _, hasConic in
            if !hasConic && displayMode == .conicMode {
                let fallback: Field2DDisplayMode = snapshot.isPhaseField ? .damageAlpha : .gradNorm
                displayMode = fallback
                colormap = fallback.defaultColormap(for: snapshot)
            }
        }
        .onChange(of: snapshot.escapeEigenmode != nil) { _, hasEsc in
            if !hasEsc && displayMode == .escapeEigenmode {
                let fallback: Field2DDisplayMode = snapshot.isPhaseField ? .damageAlpha : .gradNorm
                displayMode = fallback
                colormap = fallback.defaultColormap(for: snapshot)
            }
        }
        .onChange(of: snapshot.gcField != nil) { _, hasGc in
            if !hasGc && displayMode == .toughnessGc {
                let fallback: Field2DDisplayMode = snapshot.isPhaseField ? .damageAlpha : .gradNorm
                displayMode = fallback
                colormap = fallback.defaultColormap(for: snapshot)
            }
        }
        .onChange(of: snapshot.grainOrientation != nil) { _, hasOrient in
            if !hasOrient && displayMode == .grainOrientation {
                let fallback: Field2DDisplayMode = snapshot.isPhaseField ? .damageAlpha : .gradNorm
                displayMode = fallback
                colormap = fallback.defaultColormap(for: snapshot)
            }
        }
        .onChange(of: snapshot.grainOrientationMode) { _, _ in
            if displayMode == .grainOrientation {
                colormap = displayMode.defaultColormap(for: snapshot)
            }
        }
        .onChange(of: snapshot.grainModulus != nil) { _, hasMod in
            if !hasMod && displayMode == .grainModulus {
                let fallback: Field2DDisplayMode = snapshot.isPhaseField ? .damageAlpha : .gradNorm
                displayMode = fallback
                colormap = fallback.defaultColormap(for: snapshot)
            }
        }
        .onChange(of: snapshot.substrateSlip != nil) { _, hasSlip in
            if !hasSlip && displayMode == .substrateSlip {
                let fallback: Field2DDisplayMode = snapshot.isPhaseField ? .damageAlpha : .gradNorm
                displayMode = fallback
                colormap = fallback.defaultColormap(for: snapshot)
            }
        }
        .onChange(of: snapshot.substratePlasticStrain != nil) { _, hasPSub in
            if !hasPSub && displayMode == .substratePlasticStrain {
                let fallback: Field2DDisplayMode = snapshot.isPhaseField ? .damageAlpha : .gradNorm
                displayMode = fallback
                colormap = fallback.defaultColormap(for: snapshot)
            }
        }
        .onChange(of: snapshot.substrateVonMises != nil) { _, hasVMSub in
            if !hasVMSub && displayMode == .substrateVonMises {
                let fallback: Field2DDisplayMode = snapshot.isPhaseField ? .damageAlpha : .gradNorm
                displayMode = fallback
                colormap = fallback.defaultColormap(for: snapshot)
            }
        }
        .onChange(of: snapshot.wz != nil) { _, hasWz in
            if !hasWz && displayMode == .bucklingWz {
                let fallback: Field2DDisplayMode = snapshot.isPhaseField ? .damageAlpha : .gradNorm
                displayMode = fallback
                colormap = fallback.defaultColormap(for: snapshot)
            }
        }
        .onChange(of: snapshot.minPrincipalStress != nil) { _, hasSigMin in
            if !hasSigMin && displayMode == .minPrincipalStress {
                let fallback: Field2DDisplayMode = snapshot.isPhaseField ? .damageAlpha : .gradNorm
                displayMode = fallback
                colormap = fallback.defaultColormap(for: snapshot)
            }
        }
        .onChange(of: autoSelectConicToken) { _, _ in
            if let cm = snapshot.conicMode {
                displayMode = .conicMode
                colormap = ((cm.min() ?? 0.0) < -1e-4) ? .coolwarm : .inferno
            }
        }
    }

    private func syncDefaultDisplayMode(forceReset: Bool) {
        let wantConic = (snapshot.isPhaseField && snapshot.conicMode != nil && autoSelectConicToken > 0)
        if wantConic {
            displayMode = .conicMode
            colormap = ((snapshot.conicMode?.min() ?? 0.0) < -1e-4) ? .coolwarm : .inferno
        } else if forceReset || !availableModes.contains(displayMode) {
            let target: Field2DDisplayMode = snapshot.isPhaseField ? .damageAlpha : .gradNorm
            displayMode = target
            colormap = target.defaultColormap(for: snapshot)
        }
        if forceReset {
            let wfCap = snapshot.isTriangular ? 7200 : 3600
            showWireframe = snapshot.elementCount <= wfCap
        }
    }
}

private struct Field2DQuiverLegendPill: View {
    let snapshot: FieldSnapshot2D
    let snapshotKey: Int
    let cache: Field2DMeshCache
    let quiver: MeshQuiver?
    let deformScale: Float
    let hud: Field2DHUDState

    var body: some View {
        let isSubOv = snapshot.meshKindLabel.contains("Substrate")
        let sym = isSubOv ? "wˢ" : snapshot.quiverSymbol
        let baseText: String = {
            if let q = quiver, q.arrowCount > 0 {
                let magStr = posixFormat("%.3g", q.maxMagnitude)
                if snapshot.isPhaseField {
                    let desc = isSubOv
                        ? "wˢ = uˢ−ε̄E₀(X−X_c)"
                        : (snapshot.isBilayer ? "wᶠ = uᶠ−ε̄E₀(X−X_c)" : "w = u−ε̄E₀(X−X_c)")
                    return "\(desc) · max |\(sym)| = \(magStr)"
                }
                return "∇u = (u,₁, u,₂) · max |∇u| = \(magStr)"
            } else if let q = quiver, q.maxMagnitude > 1e-12 {
                return "Quiver \(sym): localized off-grid · max |\(sym)| = \(posixFormat("%.3g", q.maxMagnitude))"
            } else if snapshot.isPhaseField {
                return "Quiver \(sym): zero fluctuation (homogeneous)"
            } else {
                return "Quiver ∇u: zero strain"
            }
        }()
        let hoverSuffix: String = {
            guard let pt = hud.hoveredWorld,
                  let qxVal = cache.sample(snap: snapshot, version: snapshotKey, field: snapshot.gx, at: pt, deformScale: deformScale),
                  let qyVal = cache.sample(snap: snapshot, version: snapshotKey, field: snapshot.gy, at: pt, deformScale: deformScale) else {
                return ""
            }
            return " · \(sym)=\(posixFormat("(%.3g, %.3g)", qxVal, qyVal))"
        }()

        HStack(spacing: 5) {
            Image(systemName: "arrow.right")
                .font(.system(size: 10, weight: .bold))
            Text(baseText + hoverSuffix)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .font(.system(size: 10, design: .monospaced))
        .foregroundStyle(.primary)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.18), lineWidth: 0.6))
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .allowsHitTesting(false)
    }
}

private struct Field2DHoverReadoutView: View {
    let snapshot: FieldSnapshot2D
    let snapshotKey: Int
    let cache: Field2DMeshCache
    let displayMode: Field2DDisplayMode
    let deformScale: Float
    let hud: Field2DHUDState
    var topoResult: CrackTopologyResult2D? = nil

    var body: some View {
        if let pt = hud.hoveredWorld,
           displayMode == .fragmentID,
           let topo = topoResult {
            let fragField = topo.elementFragmentID.map(Double.init)
            let sampledID = cache.sample(snap: snapshot, version: snapshotKey, field: fragField, at: pt, deformScale: deformScale)
            let aVal = snapshot.alpha.flatMap { cache.sample(snap: snapshot, version: snapshotKey, field: $0, at: pt, deformScale: deformScale) }
            HStack(spacing: 6) {
                Text(posixFormat("(%.3f, %.3f)", pt.x, pt.y))
                if let fidRaw = sampledID {
                    let fid = Int(fidRaw.rounded())
                    if fid < 0 {
                        Text("Cracked")
                            .fontWeight(.semibold)
                            .foregroundStyle(.red)
                    } else if fid < topo.fragments.count {
                        let area = topo.fragments[fid].area
                        Text(posixFormat("Frag #%d (A=%.3g)", fid, area))
                            .fontWeight(.semibold)
                    }
                }
                if let aVal {
                    Text(posixFormat("α=%.2f", aVal))
                        .foregroundStyle(.primary)
                }
            }
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        } else if let pt = hud.hoveredWorld,
                  let val = cache.sample(snap: snapshot, version: snapshotKey, field: displayMode.values(from: snapshot), at: pt, deformScale: deformScale) {
            HStack(spacing: 6) {
                Text(posixFormat("(%.3f, %.3f)", pt.x, pt.y))
                Text("\(displayMode.shortLabel(for: snapshot))=\(posixFormat("%.4g", val))")
                    .fontWeight(.semibold)
                if snapshot.isPhaseField {
                    let aVal: Double? = (displayMode == .damageAlpha)
                        ? val
                        : (snapshot.alpha.flatMap { cache.sample(snap: snapshot, version: snapshotKey, field: $0, at: pt, deformScale: deformScale) })
                    if (displayMode == .grainOrientation || displayMode == .grainModulus), let aVal {
                        Text(posixFormat("α=%.2f", aVal))
                            .foregroundStyle(.primary)
                    }
                    if let aVal, aVal > 0.85 {
                        Text("CRACKED")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.red.opacity(0.22), in: RoundedRectangle(cornerRadius: 3))
                            .foregroundStyle(.red)
                    }
                } else if !snapshot.isPhaseField,
                          let ell = cache.sample(snap: snapshot, version: snapshotKey, field: snapshot.minEllipticity, at: pt, deformScale: 0.0),
                          ell < 0 {
                    Text("SPINODAL")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.orange.opacity(0.22), in: RoundedRectangle(cornerRadius: 3))
                        .foregroundStyle(.orange)
                }
            }
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        } else {
            let wzSuffix = (snapshot.wz != nil) ? posixFormat(" · max|w_z|=%.3g", snapshot.maxAbsWz) : ""
            let dimLabel = snapshot.isUnstructured ? "\(snapshot.elementCount) \(snapshot.isTriangular ? "tris" : "quads")" : "\(snapshot.nx)×\(snapshot.ny)"
            Text("\(dimLabel) \(snapshot.meshKindLabel)\(wzSuffix) · \(Int(round(hud.zoomRel * 100)))% · scroll zoom · drag pan · 2×click fit")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }
}

private struct Field2DBoxMarqueeOverlay: View {
    let hud: Field2DHUDState

    var body: some View {
        if let r = hud.boxMarquee, r.width > 1, r.height > 1 {
            Rectangle()
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                .background(Color.accentColor.opacity(0.12))
                .frame(width: r.width, height: r.height)
                .position(x: r.midX, y: r.midY)
                .allowsHitTesting(false)
        }
    }
}

private struct Colorbar2DView: View {
    let colormap: MeshColormap
    let label: String
    let vmin: Double
    let vmax: Double

    var body: some View {
        VStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            HStack(spacing: 5) {
                LinearGradient(
                    colors: colormap.gradientColors(16).reversed(),
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(width: 14)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.primary.opacity(0.2), lineWidth: 0.5))

                VStack(alignment: .leading, spacing: 0) {
                    Text(formatTick(vmax))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 4)
                    Text(formatTick(0.5 * (vmin + vmax)))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text(formatTick(vmin))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.primary)
                }
                .lineLimit(1)
            }
        }
    }

    private func formatTick(_ v: Double) -> String {
        guard v.isFinite else { return "—" }
        if abs(v) < 1e-12 { return "0" }
        if abs(v) >= 100 || abs(v) < 1e-2 { return posixFormat("%.2e", v) }
        return posixFormat("%.3f", v)
    }
}

/// Live 2D Fourier power spectrum `|α̂(qx, qy)|²` panel with analytical linear-stability overlay
/// (`σ(q) = 0` contour + gold analytical peak spots + cyan observed FFT peak crosshairs).
private struct AlphaFourierSpectrumPanelView: View {
    let spectrum: AlphaFourierSpectrum2D?
    let stabilityMap: PhaseFieldGrowthRateMap2D?
    @Binding var logScale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("FFT |α̂(q)|²")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()
                if let spec = spectrum, spec.isValid {
                    Text(posixFormat("±%.1f", spec.qMax))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Button {
                    logScale.toggle()
                } label: {
                    Text(logScale ? "Log" : "Lin")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.accentColor.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .help("Toggle logarithmic vs linear power spectrum scaling.")
            }

            if let spec = spectrum, spec.isValid {
                Canvas { ctx, size in
                    let padL: CGFloat = 34
                    let padB: CGFloat = 26
                    let padT: CGFloat = 6
                    let padR: CGFloat = 8
                    let plotW = max(20, size.width - padL - padR)
                    let plotH = max(20, size.height - padT - padB)
                    let side = min(plotW, plotH)
                    let rect = CGRect(
                        x: padL + 0.5 * (plotW - side),
                        y: padT + 0.5 * (plotH - side),
                        width: side,
                        height: side
                    )
                    ctx.fill(Path(rect), with: .color(Color(red: 0.04, green: 0.04, blue: 0.07)))

                    let qMax = spec.qMax
                    let ox = rect.midX
                    let oy = rect.midY
                    let scale = (0.5 * side) / CGFloat(qMax)

                    // 1. Draw observed 2D power spectrum |α̂(qx, qy)|² (clipped cleanly to plot rect)
                    if spec.hasSignal {
                        let cellW = max(1.2, CGFloat(spec.dqx) * scale)
                        let cellH = max(1.2, CGFloat(spec.dqy) * scale)
                        let invMaxP = 1.0 / max(1e-30, spec.maxPower)
                        let logDenom = log1p(1000.0)
                        ctx.drawLayer { layerCtx in
                            layerCtx.clip(to: Path(rect))
                            for iyIdx in 0..<spec.nKy {
                                let qy = Double(iyIdx - spec.kMaxY) * spec.dqy
                                if abs(qy) > qMax + spec.dqy { continue }
                                let row = iyIdx * spec.nKx
                                let py = oy - CGFloat(qy) * scale
                                for ixIdx in 0..<spec.nKx {
                                    let qx = Double(ixIdx - spec.kMaxX) * spec.dqx
                                    if abs(qx) > qMax + spec.dqx { continue }
                                    let p = spec.powerGrid[row + ixIdx]
                                    guard p > 0.0 else { continue }
                                    let norm = p * invMaxP
                                    let t: Float = logScale
                                        ? Float(log1p(1000.0 * norm) / logDenom)
                                        : Float(min(1.0, max(0.0, norm)))
                                    let rgb = MeshColormap.inferno.sample(t)
                                    let px = ox + CGFloat(qx) * scale
                                    let cellRect = CGRect(
                                        x: px - 0.5 * cellW,
                                        y: py - 0.5 * cellH,
                                        width: cellW + 0.5,
                                        height: cellH + 0.5
                                    )
                                    layerCtx.fill(
                                        Path(cellRect),
                                        with: .color(Color(red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z)))
                                    )
                                }
                            }
                        }
                    }

                    // 2–5. Overlay analytical contour, axes, peak ring/spots, and observed FFT peaks clipped to plot rect
                    ctx.drawLayer { layerCtx in
                        layerCtx.clip(to: Path(rect))

                        if let sm = stabilityMap, sm.isValid, sm.qMax > 1e-9 {
                            let gn = sm.gridN
                            let smCell = (CGFloat(sm.qMax) * 2.0 * scale) / CGFloat(gn)
                            let smLeft = ox - CGFloat(sm.qMax) * scale
                            let smBottom = oy + CGFloat(sm.qMax) * scale
                            for iy in 1..<(gn - 1) {
                                let row = iy * gn
                                for ix in 1..<(gn - 1) {
                                    let v = sm.sigmaGrid[row + ix]
                                    guard v.isFinite && v > 0.0 else { continue }
                                    if sm.sigmaGrid[row + (ix - 1)] <= 0.0
                                        || sm.sigmaGrid[row + (ix + 1)] <= 0.0
                                        || sm.sigmaGrid[(iy - 1) * gn + ix] <= 0.0
                                        || sm.sigmaGrid[(iy + 1) * gn + ix] <= 0.0 {
                                        let rx = smLeft + CGFloat(ix) * smCell
                                        let ry = smBottom - CGFloat(iy + 1) * smCell
                                        let cr = CGRect(x: rx, y: ry, width: max(1.0, smCell + 0.4), height: max(1.0, smCell + 0.4))
                                        if rect.intersects(cr) {
                                            layerCtx.fill(Path(cr), with: .color(Color.white.opacity(0.68)))
                                        }
                                    }
                                }
                            }
                        }

                        var axes = Path()
                        axes.move(to: CGPoint(x: rect.minX, y: oy))
                        axes.addLine(to: CGPoint(x: rect.maxX, y: oy))
                        axes.move(to: CGPoint(x: ox, y: rect.minY))
                        axes.addLine(to: CGPoint(x: ox, y: rect.maxY))
                        layerCtx.stroke(axes, with: .color(Color.white.opacity(0.24)), style: StrokeStyle(lineWidth: 0.6, dash: [2, 2]))

                        if let sm = stabilityMap, sm.isValid {
                            if !sm.isOriented && sm.hasFiniteWavelength && sm.qGrowth > 1e-9 {
                                let ringR = CGFloat(sm.qGrowth) * scale
                                if ringR <= 0.5 * side * 1.45 {
                                    let ringRect = CGRect(x: ox - ringR, y: oy - ringR, width: 2.0 * ringR, height: 2.0 * ringR)
                                    layerCtx.stroke(Path(ellipseIn: ringRect), with: .color(Color.yellow.opacity(0.85)), style: StrokeStyle(lineWidth: 1.15, dash: [3, 2]))
                                }
                            }
                            for spot in sm.peakSpots {
                                let sx = ox + CGFloat(spot.qx) * scale
                                let sy = oy - CGFloat(spot.qy) * scale
                                let r: CGFloat = 4.5
                                var circ = Path()
                                circ.addEllipse(in: CGRect(x: sx - r, y: sy - r, width: 2 * r, height: 2 * r))
                                layerCtx.stroke(circ, with: .color(Color.yellow.opacity(0.95)), lineWidth: 1.35)
                            }
                        }

                        if spec.hasSignal {
                            for (idx, pk) in spec.observedPeaks.enumerated() {
                                let sx = ox + CGFloat(pk.qx) * scale
                                let sy = oy - CGFloat(pk.qy) * scale
                                let arm: CGFloat = (idx < 2) ? 4.5 : 3.0
                                let alphaCol: Double = (idx < 2) ? 0.95 : 0.65
                                var cross = Path()
                                cross.move(to: CGPoint(x: sx - arm, y: sy))
                                cross.addLine(to: CGPoint(x: sx + arm, y: sy))
                                cross.move(to: CGPoint(x: sx, y: sy - arm))
                                cross.addLine(to: CGPoint(x: sx, y: sy + arm))
                                layerCtx.stroke(cross, with: .color(Color.cyan.opacity(alphaCol)), lineWidth: idx < 2 ? 1.4 : 1.0)
                            }
                        }
                    }

                    // Border & numeric qx / qy tick marks
                    ctx.stroke(Path(rect), with: .color(Color.primary.opacity(0.24)), lineWidth: 0.8)
                    let tickFracs: [Double] = [-1.0, -0.5, 0.0, 0.5, 1.0]
                    func fmtQ(_ v: Double) -> String {
                        if abs(v) < 1e-6 { return "0" }
                        return abs(qMax) >= 10.0 ? posixFormat("%.0f", v) : posixFormat("%.1f", v)
                    }
                    var tickPath = Path()
                    for f in tickFracs {
                        let qVal = f * qMax
                        let tx = ox + CGFloat(qVal) * scale
                        let ty = oy - CGFloat(qVal) * scale
                        tickPath.move(to: CGPoint(x: tx, y: rect.maxY))
                        tickPath.addLine(to: CGPoint(x: tx, y: rect.maxY + 2.5))
                        tickPath.move(to: CGPoint(x: rect.minX - 2.5, y: ty))
                        tickPath.addLine(to: CGPoint(x: rect.minX, y: ty))
                        if f == -1.0 || f == 0.0 || f == 1.0 {
                            ctx.draw(
                                Text(fmtQ(qVal)).font(.system(size: 7.5, design: .monospaced)).foregroundStyle(.secondary),
                                at: CGPoint(x: tx, y: rect.maxY + 8)
                            )
                            ctx.draw(
                                Text(fmtQ(qVal)).font(.system(size: 7.5, design: .monospaced)).foregroundStyle(.secondary),
                                at: CGPoint(x: rect.minX - 4, y: ty),
                                anchor: .trailing
                            )
                        }
                    }
                    ctx.stroke(tickPath, with: .color(Color.secondary.opacity(0.6)), lineWidth: 0.7)
                    ctx.draw(Text("qx").font(.system(size: 8, weight: .medium, design: .monospaced)).foregroundStyle(.secondary),
                             at: CGPoint(x: rect.midX, y: rect.maxY + 19))
                    ctx.draw(Text("qy").font(.system(size: 8, weight: .medium, design: .monospaced)).foregroundStyle(.secondary),
                             at: CGPoint(x: max(14, rect.minX - 15), y: rect.midY),
                             anchor: .trailing)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Compact FFT power mini-colorbar (separate scale from real-space α)
                HStack(spacing: 4) {
                    Text("0")
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(.secondary)
                    LinearGradient(
                        colors: MeshColormap.inferno.gradientColors(16),
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(height: 6)
                    .clipShape(RoundedRectangle(cornerRadius: 2))
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.primary.opacity(0.18), lineWidth: 0.5))
                    Text(spec.hasSignal ? posixFormat("%.1e", spec.maxPower) : "P_max")
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                // Legend strip
                HStack(spacing: 8) {
                    HStack(spacing: 3) {
                        Text("+").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(.cyan)
                        Text("FFT").font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                    if stabilityMap?.isValid == true {
                        HStack(spacing: 3) {
                            Text("○").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.yellow)
                            Text("Analyt.").font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 3) {
                            Text("─").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.primary.opacity(0.75))
                            Text("σ=0").font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                    }
                }

                // Live quantitative mode comparison
                VStack(alignment: .leading, spacing: 2) {
                    if let dom = spec.dominantPeak, spec.hasSignal {
                        Text(posixFormat("q_obs=(%.2f, %.2f) · |q|=%.2f", dom.qx, dom.qy, dom.qMag))
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundStyle(.cyan)
                            .lineLimit(1)
                            .minimumScaleFactor(0.80)
                        if let sm = stabilityMap, sm.isValid, sm.lambdaGrowth.isFinite {
                            let pctStr = spec.wavelengthDiffFraction.isFinite
                                ? posixFormat(" (%+.1f%%)", spec.wavelengthDiffFraction * 100.0)
                                : ""
                            Text(posixFormat("λ=%.3f · λ_an=%.3f%@", dom.wavelength, sm.lambdaGrowth, pctStr))
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                            Text(posixFormat("⟨|q|⟩=%.2f · |q|_an=%.2f", spec.meanWavenumber, sm.qGrowth))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                            let angStr = spec.angleDiffDeg.isFinite
                                ? posixFormat("θ=%.1f° (Δθ=%.1f°)", dom.angleDeg, spec.angleDiffDeg)
                                : posixFormat("θ=%.1f°", dom.angleDeg)
                            let inBandStr = spec.powerFractionInUnstableBand.isFinite
                                ? posixFormat(" · in σ>0: %.0f%%", spec.powerFractionInUnstableBand * 100.0)
                                : ""
                            Text(angStr + inBandStr)
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(
                                    (spec.powerFractionInUnstableBand.isFinite && spec.powerFractionInUnstableBand >= 0.60)
                                        ? Color.green
                                        : Color.secondary
                                )
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                        } else {
                            Text(posixFormat("λ_obs=%.3f · ⟨|q|⟩=%.2f · θ=%.1f°", dom.wavelength, spec.meanWavenumber, dom.angleDeg))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                        }
                    } else {
                        Text("Homogeneous α (no spatial modes yet)")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("FFT unavailable for current field.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}
