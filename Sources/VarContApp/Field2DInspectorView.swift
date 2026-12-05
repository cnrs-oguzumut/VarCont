import SwiftUI
import Observation
import simd
import VarContCore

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

    func geometry(for snap: FieldSnapshot2D) -> MeshGeometry {
        let gid = "\(snap.isPhaseField ? "pf" : "sc")_\(snap.nx)x\(snap.ny)s\(snap.subdivisions)_\(snap.lx)_\(snap.ly)_\(snap.meshGeometryTag)"
        if gid == lastGeomID, let g = cachedGeometry {
            return g
        }
        let g = Field2DMeshBuilder.buildGeometry(for: snap)
        lastGeomID = gid
        cachedGeometry = g
        return g
    }

    func values(for snap: FieldSnapshot2D, mode: Field2DDisplayMode, version: Int) -> (MeshValues, Float, Float) {
        if version == lastValKey, let v = cachedValues {
            return v
        }
        let built = Field2DMeshBuilder.buildValues(for: snap, mode: mode, version: version)
        lastValKey = version
        cachedValues = built
        return built
    }

    func displacements(for snap: FieldSnapshot2D, version: Int) -> MeshDisplacements? {
        guard snap.isPhaseField else { return nil }
        if version == lastDispKey {
            return cachedDisplacements
        }
        let built = Field2DMeshBuilder.buildDisplacements(for: snap, version: version)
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
    @Binding var showQuiver: Bool
    var autoSelectConicToken: Int = 0

    @State private var boxZoomActive: Bool = false
    @State private var fitToken: Int = 0
    @State private var zoomInToken: Int = 0
    @State private var zoomOutToken: Int = 0
    @State private var hud = Field2DHUDState()
    @State private var cache = Field2DMeshCache()

    public init(
        snapshot: FieldSnapshot2D,
        snapshotKey: Int,
        deformScale: Binding<Double> = .constant(0.0),
        displayMode: Binding<Field2DDisplayMode> = .constant(.damageAlpha),
        colormap: Binding<MeshColormap> = .constant(.inferno),
        showWireframe: Binding<Bool> = .constant(true),
        showQuiver: Binding<Bool> = .constant(false),
        autoSelectConicToken: Int = 0
    ) {
        self.snapshot = snapshot
        self.snapshotKey = snapshotKey
        self._deformScale = deformScale
        self._displayMode = displayMode
        self._colormap = colormap
        self._showWireframe = showWireframe
        self._showQuiver = showQuiver
        self.autoSelectConicToken = autoSelectConicToken
    }

    private var availableModes: [Field2DDisplayMode] {
        Field2DDisplayMode.modes(for: snapshot)
    }

    private var effectiveMode: Field2DDisplayMode {
        availableModes.contains(displayMode) ? displayMode : (snapshot.isPhaseField ? .damageAlpha : .gradNorm)
    }

    private var effectiveColormap: MeshColormap {
        availableModes.contains(displayMode) ? colormap : effectiveMode.defaultColormap
    }

    public var body: some View {
        let mode = effectiveMode
        let cmap = effectiveColormap
        let effDeform = snapshot.isPhaseField ? Float(deformScale) : 0.0
        let geometry = cache.geometry(for: snapshot)
        var valHasher = Hasher()
        valHasher.combine(snapshotKey)
        valHasher.combine(mode)
        let valVersion = valHasher.finalize()
        let (values, vmin, vmax) = cache.values(for: snapshot, mode: mode, version: valVersion)
        let displacements = cache.displacements(for: snapshot, version: snapshotKey)
        let quiver: MeshQuiver? = showQuiver
            ? cache.quiver(for: snapshot, version: snapshotKey, deformScale: effDeform)
            : nil

        var appearance = MeshAppearance()
        appearance.colormap = cmap
        appearance.rangeMin = vmin
        appearance.rangeMax = vmax
        appearance.showEdges = showWireframe
        appearance.showArrows = showQuiver
        appearance.deformScale = effDeform

        return VStack(spacing: 0) {
            // Controls bar
            HStack(spacing: 8) {
                Picker("Field", selection: Binding(
                    get: { effectiveMode },
                    set: { newMode in
                        displayMode = newMode
                        colormap = (newMode == .conicMode && ((snapshot.conicMode?.min() ?? 0.0) < -1e-4))
                            ? .coolwarm
                            : newMode.defaultColormap
                    }
                )) {
                    ForEach(availableModes) { m in
                        Text(m.rawValue).tag(m)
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

                Toggle(snapshot.isPhaseField ? "Quiver w" : "Quiver ∇u", isOn: $showQuiver)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .fixedSize()

                if snapshot.isPhaseField {
                    HStack(spacing: 4) {
                        Text("Deform")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: $deformScale, in: 0.0...2.0, step: 0.05)
                            .frame(width: 68)
                        Text(String(format: "%.2f×", deformScale))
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

                Spacer(minLength: 4)

                Field2DHoverReadoutView(snapshot: snapshot, displayMode: mode, deformScale: effDeform, hud: hud)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))

            Divider()

            HStack(spacing: 0) {
                ZStack {
                    MetalMesh2DView(
                        geometry: geometry,
                        values: values,
                        displacements: displacements,
                        quiver: quiver,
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

                    Field2DBoxMarqueeOverlay(hud: hud)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Compact vertical colorbar
                Colorbar2DView(
                    colormap: cmap,
                    label: mode.shortLabel,
                    vmin: Double(vmin),
                    vmax: Double(vmax)
                )
                .frame(width: 86)
                .padding(.vertical, 10)
                .padding(.horizontal, 6)
                .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .onAppear {
            syncDefaultDisplayMode(forceReset: false)
        }
        .onChange(of: snapshot.isPhaseField) { _, _ in
            syncDefaultDisplayMode(forceReset: true)
        }
        .onChange(of: snapshot.nx * snapshot.ny) { oldCount, newCount in
            if newCount > 3600 {
                showWireframe = false
            } else if oldCount > 3600 {
                showWireframe = true
            }
        }
        .onChange(of: snapshot.conicMode != nil) { _, hasConic in
            if !hasConic && displayMode == .conicMode {
                let fallback: Field2DDisplayMode = snapshot.isPhaseField ? .damageAlpha : .gradNorm
                displayMode = fallback
                colormap = fallback.defaultColormap
            }
        }
        .onChange(of: snapshot.gcField != nil) { _, hasGc in
            if !hasGc && displayMode == .toughnessGc {
                let fallback: Field2DDisplayMode = snapshot.isPhaseField ? .damageAlpha : .gradNorm
                displayMode = fallback
                colormap = fallback.defaultColormap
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
            colormap = target.defaultColormap
        }
        if forceReset {
            showWireframe = (snapshot.nx * snapshot.ny) <= 3600
        }
    }
}

private struct Field2DHoverReadoutView: View {
    let snapshot: FieldSnapshot2D
    let displayMode: Field2DDisplayMode
    let deformScale: Float
    let hud: Field2DHUDState

    var body: some View {
        if let pt = hud.hoveredWorld,
           let val = Field2DMeshBuilder.sample(snap: snapshot, field: displayMode.values(from: snapshot), at: pt, deformScale: deformScale) {
            HStack(spacing: 6) {
                Text(String(format: "(%.3f, %.3f)", pt.x, pt.y))
                Text("\(displayMode.shortLabel)=\(String(format: "%.4g", val))")
                    .fontWeight(.semibold)
                if snapshot.isPhaseField {
                    let aVal: Double? = (displayMode == .damageAlpha)
                        ? val
                        : (snapshot.alpha.flatMap { Field2DMeshBuilder.sample(snap: snapshot, field: $0, at: pt, deformScale: deformScale) })
                    if let aVal, aVal > 0.85 {
                        Text("CRACKED")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.red.opacity(0.22), in: RoundedRectangle(cornerRadius: 3))
                            .foregroundStyle(.red)
                    }
                } else if !snapshot.isPhaseField,
                          let ell = Field2DMeshBuilder.sample(snap: snapshot, field: snapshot.minEllipticity, at: pt),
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
            Text("\(snapshot.nx)×\(snapshot.ny) \(snapshot.meshKindLabel) · \(Int(round(hud.zoomRel * 100)))% · scroll zoom · drag pan · 2×click fit")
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
        if abs(v) >= 100 || abs(v) < 1e-2 { return String(format: "%.2e", v) }
        return String(format: "%.3f", v)
    }
}
