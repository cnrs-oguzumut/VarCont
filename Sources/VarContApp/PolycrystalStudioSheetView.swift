import SwiftUI
import AppKit
import VarContCore

/// Colorization modes inside the interactive Polycrystal Microstructure Studio preview.
public enum PolycrystalPreviewColorMode: String, CaseIterable, Identifiable, Sendable {
    case orientation = "Orientation"
    case modulus = "Biaxial Modulus"
    case toughness = "Toughness G_c(X)"

    public var id: String { rawValue }
}

/// Large attached macOS sheet for designing, inspecting, and randomizing 2D polycrystalline film microstructures.
public struct PolycrystalStudioSheetView: View {
    @Bindable var vm: StudioViewModel
    let onDismiss: () -> Void

    @State private var colorMode: PolycrystalPreviewColorMode = .orientation
    @State private var showBoundaries: Bool = true
    @State private var showCrystalAxes: Bool = true
    @State private var showGrainIDs: Bool = false
    @State private var showPeriodicTile: Bool = false
    @State private var previewCache = PolycrystalPreviewCache()

    public init(vm: StudioViewModel, onDismiss: @escaping () -> Void) {
        self.vm = vm
        self.onDismiss = onDismiss
    }

    private var safeLx: Double { max(0.05, vm.pfLx.isFinite ? vm.pfLx : 1.0) }
    private var safeLy: Double { max(0.05, vm.pfLy.isFinite ? vm.pfLy : 0.6) }
    private var safeEll: Double { max(1e-4, vm.pfEll.isFinite ? vm.pfEll : 0.08) }

    private func dismissSheet() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        onDismiss()
    }

    public var body: some View {
        let baseMat = vm.resolvedCurrentCubicMaterial
        let cfg = vm.currentPolycrystalConfig.sanitized()
        let microKey = PolycrystalPreviewCache.MicroKey(
            mode: cfg.orientationMode,
            grainCount: cfg.grainCount,
            minMisorientationDeg: cfg.minMisorientationDeg,
            seed: cfg.seed,
            lx: safeLx,
            ly: safeLy,
            bcX: vm.pfBCX,
            bcY: vm.pfBCY,
            split: baseMat.split,
            youngE: baseMat.youngE,
            poissonNu: baseMat.poissonNu,
            planeKind: baseMat.planeKind,
            cubicTextureF: baseMat.cubicTextureF,
            cubicC11: baseMat.singleCrystalC11,
            cubicC12: baseMat.singleCrystalC12,
            cubicC44: baseMat.singleCrystalC44,
            normalizeCubicByE: baseMat.normalizeCubicByYoungE
        )
        let micro = previewCache.microstructure(key: microKey, config: cfg, baseMaterial: baseMat)

        VStack(spacing: 0) {
            headerBar
            Divider()

            HStack(spacing: 0) {
                previewPane(micro: micro, microKey: microKey, baseMat: baseMat, gbRatio: cfg.gbToughnessRatio)
                    .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor))

                Divider()

                controlsPane(micro: micro, baseMat: baseMat)
                    .frame(width: 340)
                    .frame(maxHeight: .infinity)
                    .background(.quaternary.opacity(0.20))
            }

            Divider()
            footerBar
        }
        .frame(minWidth: 840, idealWidth: 920, minHeight: 560, idealHeight: 620)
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
    }

    // MARK: - Header & Footer

    private var headerBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "hexagon.fill")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text("Polycrystal Microstructure Studio")
                    .font(.headline)
                let polyElemTag = (!vm.pfUseOutOfPlane && (vm.pfGeometry.enabled ? vm.pfGeometry.elementTopology == .p1Tri : vm.pfElementTopology == .p1Tri)) ? "P1 Tri" : "Q1"
                Text(String(
                    format: "Domain %.3g × %.3g · X₁ %@ · X₂ %@ · %dx%d %@",
                    safeLx, safeLy, vm.pfBCX.rawValue, vm.pfBCY.rawValue, vm.pfNx, vm.pfNy, polyElemTag
                ))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Done", action: dismissSheet)
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            let polyElemName = (!vm.pfUseOutOfPlane && (vm.pfGeometry.enabled ? vm.pfGeometry.elementTopology == .p1Tri : vm.pfElementTopology == .p1Tri)) ? "P1" : "Q1"
            Text(
                vm.pfUsePolycrystal
                    ? "Active: each \(polyElemName) element receives its Voronoi grain stiffness and smooth bisector G_c(X)."
                    : "Polycrystal is currently disabled (single-crystal / homogeneous film)."
            )
            .font(.caption)
            .foregroundStyle(.secondary)

            Spacer()

            Button("Reset Defaults") {
                let d = PolycrystalConfig2D()
                vm.pfPolycrystalMode = d.orientationMode
                vm.pfPolycrystalGrainCount = d.grainCount
                vm.pfPolycrystalMinMisorientationDeg = d.minMisorientationDeg
                vm.pfPolycrystalGBRatio = d.gbToughnessRatio
                vm.pfPolycrystalSeed = d.seed
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    // MARK: - Left Preview Pane

    private func previewPane(
        micro: PolycrystalMicrostructure2D,
        microKey: PolycrystalPreviewCache.MicroKey,
        baseMat: ElasticMaterial2D,
        gbRatio: Double
    ) -> some View {
        let tilesX = micro.periodicX ? 3 : 1
        let tilesY = micro.periodicY ? 3 : 1
        let canTilePBC = (tilesX > 1 || tilesY > 1)
        let tileLabel = canTilePBC ? "\(tilesX)×\(tilesY) PBC" : "3×3 PBC"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Picker("Preview Field", selection: $colorMode) {
                    ForEach(PolycrystalPreviewColorMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(maxWidth: 340)

                Spacer()

                Toggle("Bounds", isOn: $showBoundaries)
                Toggle("Axes", isOn: $showCrystalAxes)
                Toggle("IDs", isOn: $showGrainIDs)
                Toggle(tileLabel, isOn: $showPeriodicTile)
                    .disabled(!canTilePBC)
            }
            .toggleStyle(.checkbox)
            .font(.caption)
            .controlSize(.small)

            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .underPageBackgroundColor))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(.quaternary, lineWidth: 1)
                    )

                PolycrystalVoronoiCanvas(
                    micro: micro,
                    microKey: microKey,
                    cache: previewCache,
                    colorMode: colorMode,
                    ell: safeEll,
                    gbRatio: gbRatio,
                    showBoundaries: showBoundaries,
                    showCrystalAxes: showCrystalAxes,
                    showGrainIDs: showGrainIDs,
                    showPeriodicTile: showPeriodicTile && canTilePBC
                )
                .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            legendAndDiagnostics(micro: micro, baseMat: baseMat)
        }
        .padding(16)
    }

    private func legendAndDiagnostics(micro: PolycrystalMicrostructure2D, baseMat: ElasticMaterial2D) -> some View {
        let mRatio = micro.modulusMax / max(1e-12, micro.modulusMin)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                colorLegendStrip(micro: micro, unitLabel: "")
                Spacer()
                let isAnyPeriodic = (vm.pfBCX == .periodic || vm.pfBCY == .periodic)
                if isAnyPeriodic {
                    let badgeText: String = {
                        if micro.pbcSelfContactFree { return "PBC safe" }
                        if micro.periodicX && micro.periodicY && micro.grains.count < 4 { return "PBC (<4G)" }
                        return "PBC tight"
                    }()
                    Label(
                        badgeText,
                        systemImage: micro.pbcSelfContactFree ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(micro.pbcSelfContactFree ? Color.green : Color.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((micro.pbcSelfContactFree ? Color.green : Color.orange).opacity(0.14), in: Capsule())
                }
            }

            HStack(spacing: 14) {
                statPill(label: "Grains", value: "\(micro.grains.count)")
                statPill(
                    label: "min Δθ",
                    value: String(format: "%.1f°", micro.minNeighborMisorientationDeg)
                )
                statPill(
                    label: "mean Δθ",
                    value: String(format: "%.1f°", micro.meanNeighborMisorientationDeg)
                )
                if baseMat.split.isCubicAnisotropic && baseMat.cubicTextureF > 1e-4 {
                    statPill(
                        label: "M_max / M_min",
                        value: String(format: "%.2f×", mRatio)
                    )
                } else {
                    statPill(label: "M_g", value: "Isotropic (1.00×)")
                }
                Spacer()
            }
        }
    }

    @ViewBuilder
    private func colorLegendStrip(micro: PolycrystalMicrostructure2D, unitLabel: String) -> some View {
        switch colorMode {
        case .orientation:
            if vm.pfPolycrystalMode == .fiber2D {
                HStack(spacing: 6) {
                    Text("φ_g ∈ [0°, 90°)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    LinearGradient(
                        colors: MeshColormap.cyclic.gradientColors(12),
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 110, height: 8)
                    .clipShape(Capsule())
                }
            } else {
                HStack(spacing: 8) {
                    Text("IPF Z:")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Label("[001]", systemImage: "circle.fill").foregroundStyle(.red)
                    Label("[011]", systemImage: "circle.fill").foregroundStyle(.green)
                    Label("[111]", systemImage: "circle.fill").foregroundStyle(.blue)
                }
                .font(.caption2.monospaced())
            }
        case .modulus:
            let suffix = unitLabel.isEmpty ? "" : " \(unitLabel)"
            HStack(spacing: 6) {
                Text(String(format: "%.3g%@ … %.3g%@", micro.modulusMin, suffix, micro.modulusMax, suffix))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                LinearGradient(
                    colors: MeshColormap.viridis.gradientColors(12),
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 110, height: 8)
                .clipShape(Capsule())
            }
        case .toughness:
            let rho = vm.currentPolycrystalConfig.sanitized().gbToughnessRatio
            HStack(spacing: 6) {
                Text(String(format: "G_c/G_bulk: %.2f … 1.00", rho))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                LinearGradient(
                    colors: MeshColormap.inferno.gradientColors(12),
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 110, height: 8)
                .clipShape(Capsule())
            }
        }
    }

    private func statPill(label: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(label + ":")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption2.weight(.semibold).monospacedDigit())
        }
    }

    // MARK: - Right Controls Pane

    private func controlsPane(micro: PolycrystalMicrostructure2D, baseMat: ElasticMaterial2D) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Toggle("Enable Polycrystal Film", isOn: $vm.pfUsePolycrystal)
                    .font(.headline)

                if !vm.pfSplit.isCubicAnisotropic || vm.pfCubicTextureF < 0.05 {
                    anisotropyNoticeBanner
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Orientation Distribution")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("Orientation Mode", selection: Binding(
                        get: { vm.pfPolycrystalMode },
                        set: { newMode in
                            if newMode == .fiber2D && vm.pfPolycrystalMinMisorientationDeg > 35.0 {
                                vm.pfPolycrystalMinMisorientationDeg = 35.0
                            }
                            vm.pfPolycrystalMode = newMode
                        }
                    )) {
                        ForEach(PolycrystalOrientationMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)

                    Text(
                        vm.pfPolycrystalMode == .fiber2D
                            ? "Grains share out-of-plane [001] normal and rotate in-plane φ_g ∈ [0°, 90°). Equal biaxial modulus M_g under pure equibiaxial stress; contrast appears in uniaxial/shear loading or Crack kinking."
                            : "Haar-uniform 3D crystal orientations Q_g ∈ SO(3) with exact 2D plane-stress Schur condensation / plane-strain slice — produces strong (111) vs (001) biaxial stiffness contrast even under pure equibiaxial loading."
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Voronoi Grains N_g")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Stepper(value: $vm.pfPolycrystalGrainCount, in: 2...64) {
                            Text("\(vm.pfPolycrystalGrainCount)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                        }
                        .controlSize(.small)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(vm.pfPolycrystalGrainCount) },
                            set: { vm.pfPolycrystalGrainCount = Int($0.rounded()) }
                        ),
                        in: 2...64,
                        step: 1
                    )
                    .controlSize(.small)
                }

                VStack(alignment: .leading, spacing: 4) {
                    let maxMis: Double = (vm.pfPolycrystalMode == .fiber2D) ? 35.0 : 45.0
                    let clampedMis = min(maxMis, max(0.0, vm.pfPolycrystalMinMisorientationDeg))
                    HStack {
                        Text("Min Neighbor Misorientation")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%.0f°", clampedMis))
                            .font(.caption.weight(.semibold).monospacedDigit())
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

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("GB Toughness Ratio G_c^GB / G_c^bulk")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%.2f", vm.pfPolycrystalGBRatio))
                            .font(.caption.weight(.semibold).monospacedDigit())
                    }
                    Slider(value: $vm.pfPolycrystalGBRatio, in: 0.10...1.00, step: 0.05)
                        .controlSize(.small)

                    HStack(spacing: 6) {
                        ForEach([1.0, 0.70, 0.50, 0.30], id: \.self) { val in
                            let isSel = abs(vm.pfPolycrystalGBRatio - val) < 0.015
                            Button(String(format: val == 1.0 ? "1.0 (Trans)" : "%.1f", val)) {
                                vm.pfPolycrystalGBRatio = val
                            }
                            .controlSize(.mini)
                            .buttonStyle(.bordered)
                            .tint(isSel ? .accentColor : .secondary)
                        }
                    }
                    Text("1.00 = pure transgranular fracture governed by rotated C_g(X). Values < 1.0 smoothly weaken grain boundaries along Voronoi bisectors over width w ≈ max(0.75ℓ, h).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                HStack(spacing: 8) {
                    Text("Seed")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("Seed", value: $vm.pfPolycrystalSeed, formatter: Self.posixIntFormatter)
                        .font(.system(.caption, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                    Button {
                        vm.pfPolycrystalSeed = Int.random(in: 1...999_999)
                    } label: {
                        Label("Shuffle", systemImage: "dice")
                    }
                    .controlSize(.small)
                    Spacer()
                }
            }
            .padding(16)
        }
    }

    private var anisotropyNoticeBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.orange)
                Text(!vm.pfSplit.isCubicAnisotropic
                     ? "Isotropic Split Selected"
                     : "Texture Order Parameter f ≈ 0")
                    .font(.caption.weight(.semibold))
            }
            Text(
                !vm.pfSplit.isCubicAnisotropic
                    ? "Elastic stiffness is currently isotropic (identical across grains), though GB toughness weakening (ρ < 1) still applies. Switch to Cubic Anisotropic (f = 1) for full crystal contrast."
                    : "Cubic texture f is near 0, so grains are elastically isotropic. Increase f toward 1.0 to activate single-crystal anisotropy."
            )
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Button(!vm.pfSplit.isCubicAnisotropic ? "Switch to Cubic · f = 1.0" : "Set Texture f = 1.0") {
                if !vm.pfSplit.isCubicAnisotropic {
                    vm.pfSplit = .cubic
                }
                vm.pfCubicTextureF = 1.0
                vm.pfUsePolycrystal = true
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
        }
        .padding(10)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange.opacity(0.30)))
    }

    private static let posixIntFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.allowsFloats = false
        f.usesGroupingSeparator = false
        return f
    }()
}

// MARK: - Memoized Microstructure & Preview Image Cache

@MainActor
private final class PolycrystalPreviewCache {
    struct MicroKey: Equatable {
        let mode: PolycrystalOrientationMode
        let grainCount: Int
        let minMisorientationDeg: Double
        let seed: Int
        let lx: Double
        let ly: Double
        let bcX: EdgeBC2D
        let bcY: EdgeBC2D
        let split: ElasticEnergySplit
        let youngE: Double
        let poissonNu: Double
        let planeKind: PlaneElasticityKind
        let cubicTextureF: Double
        let cubicC11: Double
        let cubicC12: Double
        let cubicC44: Double
        let normalizeCubicByE: Bool
    }

    struct GridKey: Equatable {
        let microKey: MicroKey
        let resX: Int
        let resY: Int
        let ell: Double
        let gbRatio: Double
    }

    struct ImageKey: Equatable {
        let gridKey: GridKey
        let colorMode: PolycrystalPreviewColorMode
        let showBoundaries: Bool
    }

    private var cachedMicroKey: MicroKey?
    private var cachedMicro: PolycrystalMicrostructure2D?
    private var cachedGridKey: GridKey?
    private var cachedGrid: PolycrystalPreviewGrid?
    private var cachedImageKey: ImageKey?
    private var cachedImage: CGImage?

    func microstructure(
        key: MicroKey,
        config: PolycrystalConfig2D,
        baseMaterial: ElasticMaterial2D
    ) -> PolycrystalMicrostructure2D {
        if cachedMicroKey == key, let m = cachedMicro {
            return m
        }
        let m = PolycrystalMicrostructure2D(
            config: config,
            baseMaterial: baseMaterial,
            lx: key.lx,
            ly: key.ly,
            bcX: key.bcX,
            bcY: key.bcY
        )
        cachedMicroKey = key
        cachedMicro = m
        cachedGridKey = nil
        cachedImageKey = nil
        return m
    }

    func previewGrid(
        micro: PolycrystalMicrostructure2D,
        key: GridKey
    ) -> PolycrystalPreviewGrid {
        if cachedGridKey == key, let g = cachedGrid {
            return g
        }
        let g = micro.buildPreviewGrid(
            resX: key.resX,
            resY: key.resY,
            ell: key.ell,
            gbToughnessRatio: key.gbRatio
        )
        cachedGridKey = key
        cachedGrid = g
        cachedImageKey = nil
        return g
    }

    func cgImage(
        key: ImageKey,
        builder: () -> CGImage?
    ) -> CGImage? {
        if cachedImageKey == key {
            return cachedImage
        }
        let img = builder()
        cachedImageKey = key
        cachedImage = img
        return img
    }
}

// MARK: - Live Periodic Voronoi Canvas

private struct PolycrystalVoronoiCanvas: View {
    let micro: PolycrystalMicrostructure2D
    let microKey: PolycrystalPreviewCache.MicroKey
    let cache: PolycrystalPreviewCache
    let colorMode: PolycrystalPreviewColorMode
    let ell: Double
    let gbRatio: Double
    let showBoundaries: Bool
    let showCrystalAxes: Bool
    let showGrainIDs: Bool
    let showPeriodicTile: Bool

    var body: some View {
        Canvas { ctx, size in
            guard size.width > 12, size.height > 12 else { return }

            let tilesX = (showPeriodicTile && micro.periodicX) ? 3 : 1
            let tilesY = (showPeriodicTile && micro.periodicY) ? 3 : 1
            let isTiled = (tilesX > 1 || tilesY > 1)
            let worldW = micro.lx * Double(tilesX)
            let worldH = micro.ly * Double(tilesY)
            let scale = min(size.width / max(1e-9, worldW), size.height / max(1e-9, worldH))
            let drawW = worldW * scale
            let drawH = worldH * scale
            let originX = 0.5 * (size.width - drawW)
            let originY = 0.5 * (size.height - drawH)

            let tileW = drawW / Double(tilesX)
            let tileH = drawH / Double(tilesY)
            let centerTX = tilesX / 2
            let centerTY = tilesY / 2

            let aspect = max(0.25, min(4.0, micro.lx / max(1e-9, micro.ly)))
            let resX = max(96, min(260, Int((180.0 * sqrt(aspect)).rounded())))
            let resY = max(96, min(260, Int((180.0 / sqrt(aspect)).rounded())))
            let gridKey = PolycrystalPreviewCache.GridKey(
                microKey: microKey,
                resX: resX,
                resY: resY,
                ell: ell,
                gbRatio: gbRatio
            )
            let grid = cache.previewGrid(micro: micro, key: gridKey)
            let imgKey = PolycrystalPreviewCache.ImageKey(
                gridKey: gridKey,
                colorMode: colorMode,
                showBoundaries: showBoundaries
            )

            if let cgImg = cache.cgImage(key: imgKey, builder: { makePreviewCGImage(grid: grid) }) {
                let nsImg = NSImage(cgImage: cgImg, size: NSSize(width: resX, height: resY))
                let resolvedImg = ctx.resolve(Image(nsImage: nsImg))

                if isTiled {
                    for ty in 0..<tilesY {
                        for tx in 0..<tilesX {
                            let isCenter = (tx == centerTX && ty == centerTY)
                            let rect = CGRect(
                                x: originX + Double(tx) * tileW,
                                y: originY + Double(tilesY - 1 - ty) * tileH,
                                width: tileW,
                                height: tileH
                            )
                            ctx.opacity = isCenter ? 1.0 : 0.48
                            ctx.draw(resolvedImg, in: rect)
                        }
                    }
                    ctx.opacity = 1.0
                    let primaryRect = CGRect(
                        x: originX + Double(centerTX) * tileW,
                        y: originY + Double(tilesY - 1 - centerTY) * tileH,
                        width: tileW,
                        height: tileH
                    )
                    ctx.stroke(
                        Path(primaryRect),
                        with: .color(.white.opacity(0.90)),
                        style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                    )
                } else {
                    let rect = CGRect(x: originX, y: originY, width: tileW, height: tileH)
                    ctx.draw(resolvedImg, in: rect)
                    ctx.stroke(Path(rect), with: .color(.secondary.opacity(0.45)), lineWidth: 1.0)
                }
            }

            let centerOriginX = originX + Double(centerTX) * tileW
            let centerOriginY = originY + Double(tilesY - 1 - centerTY) * tileH

            // Draw crystal axes crosshairs (2D orthogonal cross or 3D projected <100> axes) and optional grain IDs.
            if showCrystalAxes || showGrainIDs {
                let armLen = max(6.0, min(tileW, tileH) * 0.042 / max(0.35, sqrt(Double(micro.grains.count) / 16.0)))
                let is3D = (micro.config.orientationMode == .random3D)
                for g in micro.grains {
                    let px = centerOriginX + (g.seedX / micro.lx) * tileW
                    let py = centerOriginY + (1.0 - g.seedY / micro.ly) * tileH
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
                                cross.move(to: CGPoint(x: px - dx, y: py - dy))
                                cross.addLine(to: CGPoint(x: px + dx, y: py + dy))
                            }
                        } else {
                            let rad = g.inPlaneAzimuthDeg * Double.pi / 180.0
                            let dx1 = armLen * cos(rad), dy1 = -armLen * sin(rad)
                            let dx2 = -armLen * sin(rad), dy2 = -armLen * cos(rad)
                            cross.move(to: CGPoint(x: px - dx1, y: py - dy1))
                            cross.addLine(to: CGPoint(x: px + dx1, y: py + dy1))
                            cross.move(to: CGPoint(x: px - dx2, y: py - dy2))
                            cross.addLine(to: CGPoint(x: px + dx2, y: py + dy2))
                        }
                        ctx.stroke(cross, with: .color(.black.opacity(0.55)), lineWidth: 2.2)
                        ctx.stroke(cross, with: .color(.white.opacity(0.92)), lineWidth: 1.1)
                    }
                    if showGrainIDs {
                        let labelY = max(centerOriginY + 9.0, py - (showCrystalAxes ? armLen + 7.0 : 0.0))
                        let shadowTxt = Text("\(g.id + 1)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.black.opacity(0.85))
                        for (ox, oy) in [(-0.8, 0.0), (0.8, 0.0), (0.0, -0.8), (0.0, 0.8)] {
                            ctx.draw(shadowTxt, at: CGPoint(x: px + ox, y: labelY + oy))
                        }
                        let txt = Text("\(g.id + 1)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                        ctx.draw(txt, at: CGPoint(x: px, y: labelY))
                    }
                }
            }
        }
    }

    private func makePreviewCGImage(grid: PolycrystalPreviewGrid) -> CGImage? {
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

        // Flip Y row order when filling bitmap so y=0 sits at the bottom visually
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
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(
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
    }
}
