import SwiftUI
import VarContCore

/// Central multi-panel bifurcation diagram canvas supporting 1×1, 1×2, and 2×2 linked panels,
/// instant zero-recompute X/Y measure switching, drag-to-zoom, and 120 fps linked crosshairs.
public struct BifurcationWorkspaceView: View {
    @Bindable var vm: StudioViewModel
    var sweepCoordinator: ParameterSweepCoordinator? = nil
    @Environment(\.openWindow) private var openWindow

    public init(vm: StudioViewModel, sweepCoordinator: ParameterSweepCoordinator? = nil) {
        self.vm = vm
        self.sweepCoordinator = sweepCoordinator
    }

    public var body: some View {
        VStack(spacing: 0) {
            diagramToolbar
            Divider()

            GeometryReader { _ in
                if vm.tree.branches.isEmpty && vm.tree.trivialSamples.isEmpty {
                    emptyWelcomeState
                } else {
                    panelGrid
                        .padding(8)
                }
            }
        }
        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
    }

    private var diagramToolbar: some View {
        ViewThatFits(in: .horizontal) {
            diagramToolbarRow(compactCore: false, compactWorkspace: false)
            diagramToolbarRow(compactCore: true, compactWorkspace: false)
            diagramToolbarRow(compactCore: true, compactWorkspace: true)
        }
        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func diagramToolbarRow(compactCore: Bool, compactWorkspace: Bool) -> some View {
        HStack(spacing: compactCore ? 5 : 6) {
            Button {
                vm.showLeftInspector.toggle()
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(vm.showLeftInspector ? .primary : .secondary)
            }
            .buttonStyle(.borderless)
            .help("Toggle Left Controls Sidebar (⌥⌘S)")

            Picker("Layout", selection: $vm.layoutMode) {
                ForEach(DiagramLayoutMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            .frame(width: 98)

            Menu {
                Button("ST21 Classic (E, ΔE, σ, κ)") { vm.applyMeasureSuite("ST21 Classic") }
                Button("2D Scalar Classic (E, ΔE, σ, ‖u_{,2}‖_L²)") { vm.applyMeasureSuite("2D Scalar Classic") }
                Button("2D Fracture Classic (σ, E, max α, Γ)") { vm.applyMeasureSuite("2D Fracture Classic") }
                Button("Eulerian Classic (φ_L¹, ΔJ_α, P, κ)") { vm.applyMeasureSuite("Eulerian Classic") }
                Button("Asymmetric Ends (ε/η at 0, 1, 0.5)") { vm.applyMeasureSuite("Asymmetric Ends") }
                Button("Stability & Spectrum (κ, κ_H¹, Morse)") { vm.applyMeasureSuite("Stability & Spectrum") }
                Button("Eulerian Phase Fractions (β_S, ν_S)") { vm.applyMeasureSuite("Eulerian Phases") }
            } label: {
                if compactCore {
                    Image(systemName: "square.grid.2x2")
                        .font(.caption.weight(.medium))
                } else {
                    Label("Suites", systemImage: "square.grid.2x2")
                        .font(.caption.weight(.medium))
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Apply Preset Measure Suite")

            Menu {
                Toggle("Trivial Branch", isOn: $vm.showTrivialBranch)
                Toggle("Fold Markers (▲)", isOn: $vm.showFolds)
                Toggle("Maxwell Markers (◆)", isOn: $vm.showMaxwells)
                Toggle("Trivial BPs (○)", isOn: $vm.showTrivialBPs)
                Toggle("Secondary BPs (■)", isOn: $vm.showSecondaryBPs)
                Divider()
                Toggle("Color by Tree Depth", isOn: $vm.colorByDepth)
                Toggle("Show Legend", isOn: $vm.showLegend)
            } label: {
                if compactCore {
                    Image(systemName: "eye")
                        .font(.caption.weight(.medium))
                } else {
                    Label("Overlays", systemImage: "eye")
                        .font(.caption.weight(.medium))
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Toggle Plot Overlays")

            Button {
                vm.resetAllZooms()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.borderless)
            .help("Reset Zoom on All Panels")

            if let sweep = sweepCoordinator {
                Button {
                    if !sweep.hasInitialized && !sweep.isLoadingStudy {
                        sweep.captureFromStudio(vm, resetStudy: true)
                    }
                    openWindow(id: "sweep-pipeline")
                } label: {
                    if compactWorkspace {
                        Image(systemName: sweep.isRunning ? "square.stack.3d.up.fill" : "square.stack.3d.up")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(sweep.isRunning ? Color.accentColor : Color.primary)
                    } else if sweep.isRunning {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini)
                            Text("\(sweep.completedRunCount)/\(sweep.totalRunCount)")
                                .font(.caption.monospacedDigit().weight(.medium))
                        }
                    } else {
                        Label("Pipeline", systemImage: "square.stack.3d.up")
                            .font(.caption.weight(.medium))
                    }
                }
                .buttonStyle(.borderless)
                .fixedSize()
                .help("Open Parameter Sweep Pipeline (⌥⌘P)")
            }

            if vm.activeModel is PhaseField1DModel || vm.activeModel is PhaseFieldFracture2DModel || vm.activeModel is BilayerFracture2DModel || vm.activeModel is BucklingFracture2DModel {
                Button {
                    openWindow(id: "stability-studio")
                } label: {
                    if compactWorkspace {
                        Image(systemName: "bolt.shield")
                            .font(.caption.weight(.medium))
                    } else {
                        Label("Stability", systemImage: "bolt.shield")
                            .font(.caption.weight(.medium))
                    }
                }
                .buttonStyle(.borderless)
                .fixedSize()
                .help("Open Spectral Stability Studio (⌥⌘K)")
            }

            Spacer(minLength: 4)

            if !compactWorkspace {
                stabilityKeyPill(compact: compactCore)
            }

            Button {
                VarContProjectIO.openProjectPanel(vm: vm)
            } label: {
                if compactCore {
                    Image(systemName: "folder")
                        .font(.caption.weight(.medium))
                } else {
                    Label("Open", systemImage: "folder")
                        .font(.caption.weight(.medium))
                }
            }
            .buttonStyle(.borderless)
            .fixedSize()
            .disabled(vm.isSolving || vm.isExporting)
            .help("Open Saved VarCont Project (.vc) (⌘O)")

            Menu {
                Button("Save Project (.vc)") {
                    VarContProjectIO.saveProject(vm: vm, forceSaveAs: false)
                }
                Button("Save Project As (.vc)…") {
                    VarContProjectIO.saveProject(vm: vm, forceSaveAs: true)
                }
            } label: {
                if compactCore {
                    Image(systemName: "square.and.arrow.down")
                        .font(.caption.weight(.medium))
                } else {
                    Label("Save", systemImage: "square.and.arrow.down")
                        .font(.caption.weight(.medium))
                }
            } primaryAction: {
                VarContProjectIO.saveProject(vm: vm, forceSaveAs: false)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(vm.isSolving || vm.isExporting)
            .help("Save Project (.vc) — all parameters, results & fields (⌘S)")

            Menu {
                VarContExportMenuContent(vm: vm)
            } label: {
                if compactCore {
                    Image(systemName: "square.and.arrow.up")
                        .font(.caption.weight(.medium))
                } else {
                    Label("Export", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.medium))
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled((!vm.hasExportableData && vm.innerFrames.isEmpty) || vm.isSolving || vm.isExporting)
            .help("Export Diagram, Field, Movie, or Results Bundle")

            Button {
                vm.helpGuideTab = .quickStart
                vm.presentSheet(.helpGuide)
            } label: {
                Image(systemName: "questionmark.circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Open VarCont User Guide (⌘/)")

            Button {
                vm.showRightInspector.toggle()
            } label: {
                Image(systemName: "sidebar.right")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(vm.showRightInspector ? .primary : .secondary)
            }
            .buttonStyle(.borderless)
            .help("Toggle Right Bifurcation Tree Inspector (⌥⌘I)")
        }
    }

    private func stabilityKeyPill(compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 10) {
            HStack(spacing: 4) {
                HorizontalLineShape()
                    .stroke(Color.primary, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: 14, height: 4)
                Text(compact ? "Stab." : "Stable")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack(spacing: 4) {
                HorizontalLineShape()
                    .stroke(Color.primary, style: StrokeStyle(lineWidth: 2, lineCap: .butt, dash: [3.5, 2.5]))
                    .frame(width: 16, height: 4)
                Text(compact ? "Unst." : "Unstable")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack(spacing: 3) {
                Rectangle()
                    .fill(Color.orange)
                    .frame(width: 7, height: 7)
                Text("2° BP")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .fixedSize()
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.05))
        .clipShape(Capsule())
    }

    @ViewBuilder
    private var panelGrid: some View {
        switch vm.layoutMode {
        case .single:
            BifurcationPanelView(vm: vm, panelIndex: 0)
        case .dual:
            HStack(spacing: 8) {
                BifurcationPanelView(vm: vm, panelIndex: 0)
                BifurcationPanelView(vm: vm, panelIndex: 1)
            }
        case .quad:
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    BifurcationPanelView(vm: vm, panelIndex: 0)
                    BifurcationPanelView(vm: vm, panelIndex: 1)
                }
                HStack(spacing: 8) {
                    BifurcationPanelView(vm: vm, panelIndex: 2)
                    BifurcationPanelView(vm: vm, panelIndex: 3)
                }
            }
        }
    }

    private var emptyWelcomeState: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform.path.ecg.rectangle")
                .font(.system(size: 46))
                .foregroundStyle(.tint)
            Text("VarCont — Variational Continuation Studio")
                .font(.title2.weight(.semibold))
            Text("Select a verified benchmark preset or enter any custom nonlinear potential W(ε) / W(η), choose recursion depth (Primary → Secondary → Tertiary), and press Run Continuation (⌘R).")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            HStack(spacing: 10) {
                Button("Run ST21 §4 (1D)") {
                    vm.applyPreset(.st21Sec4, autoRun: true)
                }
                .buttonStyle(.borderedProminent)
                Button("Run 2D AT2 Fracture") {
                    vm.applyPreset(.pf2DAT2UniaxialStrip, autoRun: true)
                }
                .buttonStyle(.bordered)
                Button("Run 2D Square 4-Well") {
                    vm.applyPreset(.scalar2DSquare4Well, autoRun: true)
                }
                .buttonStyle(.bordered)
                Button("Quick Start Guide") {
                    vm.presentSheet(.onboarding)
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct HorizontalLineShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return p
    }
}

/// A single interactive bifurcation diagram panel with per-panel X/Y measure pickers,
/// cached CoreGraphics plot rendering, 120 fps linked crosshair overlay, and Shift-drag zoom.
private struct BifurcationPanelView: View {
    @Bindable var vm: StudioViewModel
    let panelIndex: Int
    @Environment(\.colorScheme) private var colorScheme

    @State private var dragStart: CGPoint? = nil
    @State private var dragCurrent: CGPoint? = nil
    @State private var lastClickTime: Date = .distantPast
    @State private var lastClickLoc: CGPoint = .zero

    private var panel: PanelConfig {
        vm.panels[panelIndex]
    }

    private func clampToPlot(_ pt: CGPoint, rect: CGRect) -> CGPoint {
        CGPoint(
            x: min(rect.maxX, max(rect.minX, pt.x)),
            y: min(rect.maxY, max(rect.minY, pt.y))
        )
    }

    private var renderInput: DiagramRenderInput {
        DiagramRenderInput(
            tree: vm.tree,
            ne: vm.activeNe,
            formulation: vm.activeFormulation,
            paramLabel: vm.activeParamLabel,
            panel: panel,
            hiddenBranchIDs: vm.hiddenBranchIDs,
            showTrivialBranch: vm.showTrivialBranch,
            showFolds: vm.showFolds,
            showMaxwells: vm.showMaxwells,
            showTrivialBPs: vm.showTrivialBPs,
            showSecondaryBPs: vm.showSecondaryBPs,
            showLegend: vm.showLegend && (panelIndex == 0 || vm.layoutMode == .single),
            colorByDepth: vm.colorByDepth,
            selectedBranchID: vm.inspection.pinned?.branchID
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            // Compact per-panel measure selector header
            HStack(spacing: 6) {
                Text("Y:")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Picker("Y", selection: Binding(
                    get: { vm.panels[panelIndex].yMeasure },
                    set: { newVal in
                        if vm.panels[panelIndex].yMeasure != newVal {
                            vm.panels[panelIndex].yMeasure = newVal
                            vm.panels[panelIndex].yZoom = nil
                        }
                    }
                )) {
                    ForEach(BifurcationMeasure.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(minWidth: 0)

                Text("vs X:")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Picker("X", selection: Binding(
                    get: { vm.panels[panelIndex].xMeasure },
                    set: { newVal in
                        if vm.panels[panelIndex].xMeasure != newVal {
                            vm.panels[panelIndex].xMeasure = newVal
                            vm.panels[panelIndex].xZoom = nil
                        }
                    }
                )) {
                    ForEach(BifurcationMeasure.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(minWidth: 0)

                Spacer(minLength: 0)

                if panel.xZoom != nil || panel.yZoom != nil {
                    Button {
                        vm.resetZoom(panelID: panel.id)
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("Reset zoom on this panel")
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            // Main diagram canvas + isolated 120fps hover overlay
            GeometryReader { geo in
                let size = geo.size
                let input = renderInput
                let bounds = DiagramRenderer.computeBounds(size: size, input: input)

                ZStack(alignment: .topLeading) {
                    // Layer 1: Static high-DPI scientific diagram
                    Canvas { ctx, sz in
                        let style = DiagramStyle(isDark: colorScheme == .dark, forPrint: false)
                        ctx.withCGContext { cg in
                            DiagramRenderer.draw(in: cg, size: sz, input: input, style: style)
                        }
                    }

                    // Layer 2: Isolated 120 fps linked crosshair overlay
                    CrosshairOverlayView(
                        inspection: vm.inspection,
                        panel: panel,
                        ne: vm.activeNe,
                        bounds: bounds,
                        formulation: vm.activeFormulation,
                        paramLabel: vm.activeParamLabel,
                        showReadout: panelIndex == 0 || vm.layoutMode == .single
                    )

                    // Layer 3: Zoom selection rubber-band rectangle
                    if let s = dragStart, let c = dragCurrent {
                        let zRect = CGRect(
                            x: min(s.x, c.x), y: min(s.y, c.y),
                            width: abs(c.x - s.x), height: abs(c.y - s.y)
                        )
                        Rectangle()
                            .fill(Color.accentColor.opacity(0.14))
                            .overlay(Rectangle().stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                            .frame(width: zRect.width, height: zRect.height)
                            .offset(x: zRect.minX, y: zRect.minY)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let loc):
                        guard bounds.plotRect.contains(loc) else {
                            vm.inspection.hovered = nil
                            return
                        }
                        vm.inspection.hovered = nearestPoint(to: loc, bounds: bounds, input: input)
                    case .ended:
                        vm.inspection.hovered = nil
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard bounds.plotRect.contains(value.startLocation) else { return }
                            let dist = hypot(value.translation.width, value.translation.height)
                            if dist > 6 {
                                dragStart = clampToPlot(value.startLocation, rect: bounds.plotRect)
                                dragCurrent = clampToPlot(value.location, rect: bounds.plotRect)
                            }
                        }
                        .onEnded { value in
                            defer {
                                dragStart = nil
                                dragCurrent = nil
                            }
                            let dist = hypot(value.translation.width, value.translation.height)
                            if dist > 10, let s = dragStart {
                                let endClamped = clampToPlot(value.location, rect: bounds.plotRect)
                                let p1 = bounds.toData(point: CGPoint(x: min(s.x, endClamped.x), y: max(s.y, endClamped.y)))
                                let p2 = bounds.toData(point: CGPoint(x: max(s.x, endClamped.x), y: min(s.y, endClamped.y)))
                                if p2.x > p1.x && p2.y > p1.y {
                                    vm.panels[panelIndex].xZoom = p1.x...p2.x
                                    vm.panels[panelIndex].yZoom = p1.y...p2.y
                                }
                            } else if bounds.plotRect.contains(value.location) {
                                let now = Date()
                                let isDoubleClick = now.timeIntervalSince(lastClickTime) < 0.32 &&
                                    hypot(value.location.x - lastClickLoc.x, value.location.y - lastClickLoc.y) < 8
                                lastClickTime = now
                                lastClickLoc = value.location
                                if isDoubleClick {
                                    vm.resetZoom(panelID: panel.id)
                                } else if let hit = nearestPoint(to: value.location, bounds: bounds, input: input) {
                                    vm.stopTimelinePlayback()
                                    vm.inspectingInnerSteps = false
                                    vm.inspection.pinned = hit
                                }
                            }
                        }
                )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }

    private func nearestPoint(
        to screenPt: CGPoint,
        bounds: PlotBounds,
        input: DiagramRenderInput
    ) -> HoverInspectionState.Target? {
        var bestDistSq: CGFloat = 28 * 28
        var best: HoverInspectionState.Target? = nil
        let xm = input.panel.xMeasure
        let ym = input.panel.yMeasure

        for (bIdx, br) in input.tree.branches.enumerated() where !input.hiddenBranchIDs.contains(br.id) {
            for (pIdx, pt) in br.points.enumerated() {
                let xv = xm.value(for: pt, ne: input.ne)
                let yv = ym.value(for: pt, ne: input.ne)
                guard xv.isFinite && yv.isFinite else { continue }
                let sp = bounds.toScreen(x: xv, y: yv)
                guard bounds.plotRect.contains(sp) else { continue }
                let dx = sp.x - screenPt.x
                let dy = sp.y - screenPt.y
                let d2 = dx * dx + dy * dy
                if d2 < bestDistSq {
                    bestDistSq = d2
                    best = HoverInspectionState.Target(
                        branchID: br.id,
                        branchLabel: br.label,
                        pointIndex: pIdx,
                        point: pt,
                        colorIndex: bIdx
                    )
                }
            }
        }

        if best == nil && input.showTrivialBranch {
            for (pIdx, pt) in input.tree.trivialSamples.enumerated() {
                let xv = xm.value(for: pt, ne: input.ne)
                let yv = ym.value(for: pt, ne: input.ne)
                guard xv.isFinite && yv.isFinite else { continue }
                let sp = bounds.toScreen(x: xv, y: yv)
                guard bounds.plotRect.contains(sp) else { continue }
                let dx = sp.x - screenPt.x
                let dy = sp.y - screenPt.y
                let d2 = dx * dx + dy * dy
                if d2 < bestDistSq {
                    bestDistSq = d2
                    best = HoverInspectionState.Target(
                        branchID: nil,
                        branchLabel: "Trivial (w = 0)",
                        pointIndex: pIdx,
                        point: pt,
                        colorIndex: 0
                    )
                }
            }
        }

        return best
    }
}

/// Separate lightweight view reading ONLY `HoverInspectionState` so 120 fps cursor movement never redraws curves.
private struct CrosshairOverlayView: View {
    let inspection: HoverInspectionState
    let panel: PanelConfig
    let ne: Int
    let bounds: PlotBounds
    let formulation: FormulationKind
    let paramLabel: String
    let showReadout: Bool

    var body: some View {
        if let target = inspection.active {
            let xv = panel.xMeasure.value(for: target.point, ne: ne)
            let yv = panel.yMeasure.value(for: target.point, ne: ne)
            if xv.isFinite && yv.isFinite {
                let sp = bounds.toScreen(x: xv, y: yv)
                ZStack(alignment: .topLeading) {
                    if bounds.plotRect.contains(sp) {
                        Canvas { ctx, _ in
                            var vLine = Path()
                            vLine.move(to: CGPoint(x: sp.x, y: bounds.plotRect.minY))
                            vLine.addLine(to: CGPoint(x: sp.x, y: bounds.plotRect.maxY))
                            var hLine = Path()
                            hLine.move(to: CGPoint(x: bounds.plotRect.minX, y: sp.y))
                            hLine.addLine(to: CGPoint(x: bounds.plotRect.maxX, y: sp.y))
                            let dash = StrokeStyle(lineWidth: 0.9, dash: [3, 3])
                            ctx.stroke(vLine, with: .color(Color.accentColor.opacity(0.65)), style: dash)
                            ctx.stroke(hLine, with: .color(Color.accentColor.opacity(0.65)), style: dash)

                            let ring = CGRect(x: sp.x - 5.5, y: sp.y - 5.5, width: 11, height: 11)
                            let dotColor: Color = target.point.nNeg == 0 ? .green : (target.point.nNeg < 0 ? .accentColor : .red)
                            ctx.fill(Path(ellipseIn: ring), with: .color(dotColor))
                            ctx.stroke(Path(ellipseIn: ring), with: .color(.white), lineWidth: 1.8)
                        }
                        .allowsHitTesting(false)
                    }

                    if showReadout && bounds.plotRect.width > 120 {
                        let pt = target.point
                        let dELabel = (formulation == .eulerian) ? "ΔJ" : "ΔE"
                        let stabColor: Color = pt.nNeg == 0 ? .green : (pt.nNeg < 0 ? .secondary : .red)
                        let stabText = pt.nNeg == 0 ? "STABLE" : (pt.nNeg < 0 ? "UNCHECKED" : "UNSTABLE")
                        HStack(spacing: 7) {
                            Circle()
                                .fill(stabColor)
                                .frame(width: 7, height: 7)
                            Text(target.branchLabel)
                                .font(.caption2.weight(.semibold))
                            Text("\(paramLabel)=\(String(format: "%.5f", pt.mu))")
                            Text("\(dELabel)=\(String(format: "%.5f", pt.extra.dE))")
                            Text("n₋=\(pt.nNeg < 0 ? "?" : "\(pt.nNeg)")")
                            Text(stabText)
                                .fontWeight(.semibold)
                                .foregroundStyle(stabColor)
                            if pt.extra.solverConverged == 0.0 && pt.extra.solverGradNorm.isFinite {
                                Text(String(format: "⚠ UNCONV ‖g‖_P=%.2e", pt.extra.solverGradNorm))
                                    .fontWeight(.semibold)
                                    .foregroundStyle(.orange)
                            }
                        }
                        .font(.system(.caption2, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.12), lineWidth: 0.7))
                        .frame(maxWidth: max(80, bounds.plotRect.width - 16), alignment: .leading)
                        .offset(x: bounds.plotRect.minX + 8, y: bounds.plotRect.minY + 8)
                        .allowsHitTesting(false)
                    }
                }
            }
        }
    }
}
