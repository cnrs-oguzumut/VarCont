import SwiftUI
import AppKit
import VarContCore

// MARK: - Focus Tracking for Window-Aware Shortcuts

public struct ActiveSweepCoordinatorKey: FocusedValueKey {
    public typealias Value = ParameterSweepCoordinator
}

public extension FocusedValues {
    var activeSweepCoordinator: ParameterSweepCoordinator? {
        get { self[ActiveSweepCoordinatorKey.self] }
        set { self[ActiveSweepCoordinatorKey.self] = newValue }
    }
}

// MARK: - Pipeline Window View

public struct ParameterSweepWindowView: View {
    @Bindable var coordinator: ParameterSweepCoordinator
    let vm: StudioViewModel
    @Environment(\.openWindow) private var openWindow

    private enum ResultsTab: String, CaseIterable, Identifiable {
        case curves = "Overlaid Curves"
        case metric = "Metric / Heatmap"
        case table = "Results Table"
        case compare = "Compare"
        var id: String { rawValue }
    }

    @State private var activeTab: ResultsTab = .curves
    @State private var tableSortOrder = [KeyPathComparator(\SweepTableRow.index)]
    @State private var compareState = SweepCompareState()

    public init(coordinator: ParameterSweepCoordinator, vm: StudioViewModel) {
        self.coordinator = coordinator
        self.vm = vm
    }

    public var body: some View {
        VStack(spacing: 0) {
            topControlBar
            Divider()

            HSplitView {
                leftConfigAndQueuePane
                    .frame(minWidth: 320, idealWidth: 350, maxWidth: 420)

                rightResultsPane
                    .frame(minWidth: 680, maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()
            bottomStatusBar
        }
        .focusedSceneValue(\.activeSweepCoordinator, coordinator)
        .onAppear {
            if !coordinator.hasInitialized && !coordinator.isLoadingStudy {
                coordinator.captureFromStudio(vm, resetStudy: true)
            }
        }
        #if VARCONT_DIRECT_LICENSING
        .sheet(isPresented: $coordinator.showLicenseSheet) {
            LicenseActivationSheetView {
                coordinator.showLicenseSheet = false
            }
        }
        #endif
    }

    // MARK: - Top Control Bar

    private var topControlBar: some View {
        HStack(spacing: 10) {
            // Captured base model pill + sync button
            HStack(spacing: 6) {
                Image(systemName: "square.stack.3d.up.fill")
                    .foregroundStyle(Color.accentColor)
                Text(coordinator.baseConfigSummaryBadge)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))

            Button {
                coordinator.captureFromStudio(vm, resetStudy: false)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                    Text("Capture Studio")
                    if coordinator.studioHasDrifted(relativeTo: vm) {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 6, height: 6)
                    }
                }
            }
            .controlSize(.small)
            .disabled(coordinator.isRunning)
            .help(coordinator.studioHasDrifted(relativeTo: vm)
                  ? "Main Studio configuration changed since capture — click to re-capture."
                  : "Copy current Main Studio parameters into the sweep baseline.")

            Divider().frame(height: 18)

            // Mode picker
            Picker("", selection: $coordinator.mode) {
                ForEach(SweepMode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 280)
            .disabled(coordinator.isRunning)

            Spacer(minLength: 8)

            // Worker concurrency selector
            Picker("Workers", selection: $coordinator.maxConcurrency) {
                Text("1 (Default)").tag(1)
                Text("2 (CPU)").tag(2)
                Text("4 (CPU)").tag(4)
            }
            .labelsHidden()
            .frame(width: 102)
            .disabled(coordinator.isRunning)
            .help("Sequential (1 worker) uses full CPU + Metal GPU. Parallel (2 or 4 workers) runs on CPU per worker to avoid GPU/VRAM contention.")

            // Transport controls
            if coordinator.isRunning {
                Button {
                    coordinator.togglePause()
                } label: {
                    Label(coordinator.isPaused ? "Pausing…" : "Pause", systemImage: "pause.fill")
                }
                .controlSize(.small)
                .disabled(coordinator.isPaused)

                Button(role: .destructive) {
                    coordinator.cancelSweep()
                } label: {
                    Label("Cancel", systemImage: "stop.fill")
                }
                .controlSize(.small)
            } else if coordinator.isPaused && coordinator.completedRunCount < coordinator.totalRunCount {
                Button {
                    coordinator.resumePaused()
                } label: {
                    Label("Resume", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    coordinator.startSweep(onlyIncomplete: false)
                } label: {
                    Label("Restart", systemImage: "arrow.counterclockwise")
                }
                .controlSize(.small)
            } else {
                Button {
                    coordinator.startSweep(onlyIncomplete: false)
                } label: {
                    Label("Run Sweep (\(coordinator.totalRunCount))", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(coordinator.runs.isEmpty || coordinator.generationError != nil)
            }

            // Study & Export menus
            Menu("Study") {
                Button("Open Study (.vcsweep)…") { coordinator.openStudyPanel() }
                    .disabled(coordinator.isRunning)
                Button("Save Study (.vcsweep)…") { coordinator.saveStudy(forceSaveAs: false) }
                    .disabled(!coordinator.hasInitialized)
                Button("Save Study As…") { coordinator.saveStudy(forceSaveAs: true) }
                    .disabled(!coordinator.hasInitialized)
                Divider()
                Toggle("Spill fields to temp disk", isOn: $coordinator.spillFieldsToDisk)
                    .help("Writes completed full-DOF trees immediately to uncompressed temp .vc files to minimize RAM.")
            }
            .controlSize(.small)

            Menu("Export") {
                Button("Summary CSV…") { coordinator.exportSummaryCSV() }
                    .disabled(coordinator.runs.isEmpty)
                Button("All Curves CSV…") { coordinator.exportAllCurvesCSV() }
                    .disabled(coordinator.completedRunCount == 0)
                Divider()
                Button("Export Study Folder (.csv + .vcsweep)…") { coordinator.exportStudyFolder() }
                    .disabled(coordinator.runs.isEmpty)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Left Pane: Config & Run Queue

    private var leftConfigAndQueuePane: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if coordinator.willDisableGPUForParallel {
                        HStack(spacing: 6) {
                            Image(systemName: "cpu")
                                .foregroundStyle(.orange)
                            Text("Parallel mode uses CPU workers (Metal GPU disabled to avoid VRAM contention).")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    }

                    switch coordinator.mode {
                    case .sweep1D:
                        axisEditorCard(title: "SWEEP AXIS", axis: $coordinator.axis1, onResetRange: { coordinator.applyDefaultRangeToAxis1() })
                    case .grid2D:
                        axisEditorCard(title: "AXIS 1 (X / COLUMNS)", axis: $coordinator.axis1, onResetRange: { coordinator.applyDefaultRangeToAxis1() })
                        axisEditorCard(title: "AXIS 2 (Y / ROWS)", axis: $coordinator.axis2, onResetRange: { coordinator.applyDefaultRangeToAxis2() })
                    case .seedEnsemble:
                        ensembleEditorCard
                    case .customTable:
                        customTableEditorCard
                    }

                    if coordinator.mode != .seedEnsemble &&
                        (coordinator.activeFormulation == .phaseField2D || coordinator.activeFormulation == .phaseField1D || coordinator.activeFormulation == .lagrangian2D) {
                        linkedOptionsCard
                    }

                    if let err = coordinator.generationError {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Text(err).font(.caption).foregroundStyle(.red)
                        }
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(10)
            }
            .frame(minHeight: 220, maxHeight: 370)

            Divider()

            // Run Queue
            VStack(spacing: 0) {
                HStack {
                    Text("RUN QUEUE (\(coordinator.completedRunCount)/\(coordinator.totalRunCount))")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !coordinator.isRunning && (coordinator.failedRunCount > 0 || coordinator.runs.contains { $0.status == .cancelled }) {
                        Button("Retry Incomplete") {
                            coordinator.retryFailedOrCancelled()
                        }
                        .controlSize(.mini)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.bar)

                Divider()

                List(selection: $coordinator.selectedRunID) {
                    ForEach(coordinator.runs) { run in
                        queueRow(run)
                            .tag(run.id)
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private func axisEditorCard(title: String, axis: Binding<SweepAxisSpec>, onResetRange: @escaping () -> Void) -> some View {
        let params = coordinator.availableParameters
        let desc = coordinator.baseConfig.flatMap { SweepParameterCatalog.descriptor(for: axis.wrappedValue.parameterID, in: $0) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 10.5, weight: .bold)).foregroundStyle(.secondary)
                Spacer()
                Button("Default Range", action: onResetRange)
                    .controlSize(.mini)
                    .disabled(coordinator.isRunning)
            }

            Picker("Parameter", selection: Binding(
                get: { axis.wrappedValue.parameterID },
                set: { newID in
                    if newID != axis.wrappedValue.parameterID {
                        axis.wrappedValue.parameterID = newID
                        onResetRange()
                    }
                }
            )) {
                ForEach(params) { p in
                    Text("\(p.displayName) (\(p.symbol))").tag(p.id)
                }
            }
            .labelsHidden()
            .disabled(coordinator.isRunning)

            Picker("", selection: Binding(
                get: { axis.wrappedValue.spacing },
                set: { newSpacing in
                    if newSpacing != axis.wrappedValue.spacing {
                        axis.wrappedValue.spacing = newSpacing
                        coordinator.rebuildQueue()
                    }
                }
            )) {
                ForEach(SweepSpacingKind.allCases) { sp in Text(sp.rawValue).tag(sp) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(coordinator.isRunning)

            if axis.wrappedValue.spacing == .explicitList {
                SweepExplicitListField(
                    committedText: axis.wrappedValue.explicitText,
                    disabled: coordinator.isRunning
                ) { newText in
                    if newText != axis.wrappedValue.explicitText {
                        axis.wrappedValue.explicitText = newText
                        coordinator.rebuildQueue()
                    }
                }
            } else {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Start").font(.caption2).foregroundStyle(.secondary)
                        SweepNumericField(
                            placeholder: "Start",
                            committedText: SweepCSVFormatter.formatDouble(axis.wrappedValue.start),
                            disabled: coordinator.isRunning
                        ) { newVal in
                            if newVal != axis.wrappedValue.start {
                                axis.wrappedValue.start = newVal
                                coordinator.rebuildQueue()
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("End").font(.caption2).foregroundStyle(.secondary)
                        SweepNumericField(
                            placeholder: "End",
                            committedText: SweepCSVFormatter.formatDouble(axis.wrappedValue.end),
                            disabled: coordinator.isRunning
                        ) { newVal in
                            if newVal != axis.wrappedValue.end {
                                axis.wrappedValue.end = newVal
                                coordinator.rebuildQueue()
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Count").font(.caption2).foregroundStyle(.secondary)
                        Stepper(value: Binding(
                            get: { axis.wrappedValue.count },
                            set: { newCount in
                                if newCount != axis.wrappedValue.count {
                                    axis.wrappedValue.count = newCount
                                    coordinator.rebuildQueue()
                                }
                            }
                        ), in: 1...50) {
                            Text("\(axis.wrappedValue.count)")
                                .font(.system(size: 11, design: .monospaced))
                        }
                    }
                }
                .disabled(coordinator.isRunning)
            }

            if desc?.isInteger == true {
                Text("Integer axis — rounded & deduplicated automatically.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private var ensembleEditorCard: some View {
        let targets = coordinator.baseConfig.map { SweepParameterCatalog.seedTargets(for: $0) } ?? []
        let selectedTarget = targets.first(where: { $0.id == coordinator.ensemble.seedParameterID })
        return VStack(alignment: .leading, spacing: 8) {
            Text("SEED ENSEMBLE").font(.system(size: 10.5, weight: .bold)).foregroundStyle(.secondary)
            if targets.isEmpty {
                Text("No stochastic seed parameters for this formulation.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Picker("Seed Target", selection: Binding(
                    get: { coordinator.ensemble.seedParameterID },
                    set: { newID in
                        if newID != coordinator.ensemble.seedParameterID {
                            coordinator.ensemble.seedParameterID = newID
                            coordinator.rebuildQueue()
                        }
                    }
                )) {
                    ForEach(targets, id: \.id) { t in
                        Text(t.isEnabled ? t.label : "\(t.label) (OFF)").tag(t.id)
                    }
                }
                .labelsHidden()
                .disabled(coordinator.isRunning)

                if let t = selectedTarget, !t.isEnabled {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text("\(t.label) is OFF in base config — runs would be identical.")
                            .font(.caption2)
                        Spacer()
                        Button("Enable") {
                            coordinator.enableEnsembleSubsystem(t.id)
                        }
                        .controlSize(.mini)
                    }
                    .padding(6)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                }

                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Start Seed").font(.caption2).foregroundStyle(.secondary)
                        SweepNumericField(
                            placeholder: "1",
                            committedText: String(coordinator.ensemble.startSeed),
                            disabled: coordinator.isRunning
                        ) { newVal in
                            let nextSeed = SweepParamValue.safeInt(newVal)
                            if nextSeed != coordinator.ensemble.startSeed {
                                coordinator.ensemble.startSeed = nextSeed
                                coordinator.rebuildQueue()
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Realizations").font(.caption2).foregroundStyle(.secondary)
                        Stepper(value: Binding(
                            get: { coordinator.ensemble.count },
                            set: { newCount in
                                if newCount != coordinator.ensemble.count {
                                    coordinator.ensemble.count = newCount
                                    coordinator.rebuildQueue()
                                }
                            }
                        ), in: 1...100) {
                            Text("\(coordinator.ensemble.count)")
                                .font(.system(size: 11, design: .monospaced))
                        }
                    }
                }
                .disabled(coordinator.isRunning)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private var customTableEditorCard: some View {
        let allParams = coordinator.availableCustomParameters
        let unused = allParams.filter { !coordinator.customColumns.contains($0.id) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("CUSTOM RUN TABLE").font(.system(size: 10.5, weight: .bold)).foregroundStyle(.secondary)
                Spacer()
                Button("Import CSV…") { coordinator.importCustomTableCSV() }
                    .controlSize(.mini)
                    .disabled(coordinator.isRunning)
            }

            // Column chips + Add Column
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(coordinator.customColumns, id: \.self) { cid in
                        let sym = coordinator.baseConfig.flatMap { SweepParameterCatalog.descriptor(for: cid, in: $0)?.symbol } ?? cid.stableKey
                        HStack(spacing: 3) {
                            Text(sym).font(.caption2.bold())
                            Button {
                                coordinator.removeCustomColumn(cid)
                            } label: {
                                Image(systemName: "xmark").font(.system(size: 8))
                            }
                            .buttonStyle(.plain)
                            .disabled(coordinator.isRunning)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                    }
                    if !unused.isEmpty {
                        Menu("+ Param") {
                            ForEach(unused) { p in
                                Button("\(p.displayName) (\(p.symbol))") {
                                    coordinator.addCustomColumn(p.id)
                                }
                            }
                        }
                        .controlSize(.mini)
                        .disabled(coordinator.isRunning)
                    }
                }
            }

            // Editable rows — keyed by row.id (never array indices!) to avoid crashes on delete
            VStack(spacing: 4) {
                ForEach(coordinator.customRows) { row in
                    let rowID = row.id
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            TextField("Label", text: Binding(
                                get: { coordinator.customRows.first(where: { $0.id == rowID })?.label ?? "" },
                                set: { coordinator.updateCustomRowLabel(id: rowID, label: $0) }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            Button { coordinator.duplicateCustomRow(rowID) } label: {
                                Image(systemName: "plus.square.on.square").font(.caption2)
                            }
                            .buttonStyle(.borderless)
                            Button { coordinator.deleteCustomRow(rowID) } label: {
                                Image(systemName: "trash").font(.caption2).foregroundStyle(.red)
                            }
                            .buttonStyle(.borderless)
                        }
                        HStack(spacing: 4) {
                            ForEach(coordinator.customColumns, id: \.self) { cid in
                                customCellEditor(rowID: rowID, paramID: cid)
                            }
                        }
                    }
                    .padding(6)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            .disabled(coordinator.isRunning)

            Button("+ Add Row") { coordinator.addCustomRow() }
                .controlSize(.small)
                .disabled(coordinator.isRunning || coordinator.customColumns.isEmpty)
        }
        .padding(8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func customCellEditor(rowID: UUID, paramID: SweepParameterID) -> some View {
        let desc = coordinator.baseConfig.flatMap { SweepParameterCatalog.descriptor(for: paramID, in: $0) }
        if case .categorical(let options) = desc?.valueKind {
            Picker("", selection: Binding(
                get: {
                    coordinator.customRows.first(where: { $0.id == rowID })?.values[paramID]?.displayString ?? (options.first ?? "")
                },
                set: { newVal in
                    guard let idx = coordinator.customRows.firstIndex(where: { $0.id == rowID }) else { return }
                    coordinator.customRows[idx].values[paramID] = .string(newVal)
                    coordinator.rebuildQueue()
                }
            )) {
                ForEach(options, id: \.self) { opt in Text(opt).tag(opt) }
            }
            .labelsHidden()
            .controlSize(.mini)
        } else {
            let committedText = coordinator.customRows.first(where: { $0.id == rowID })?.values[paramID]?.displayString ?? ""
            CustomNumericCellField(
                placeholder: desc?.symbol ?? paramID.stableKey,
                committedText: committedText,
                isInteger: desc?.isInteger == true
            ) { newVal in
                guard let idx = coordinator.customRows.firstIndex(where: { $0.id == rowID }) else { return }
                coordinator.customRows[idx].values[paramID] = newVal
                coordinator.rebuildQueue()
            }
        }
    }

    private var linkedOptionsCard: some View {
        let swept = Set(coordinator.activeParameterColumns)
        let multiAxis = (coordinator.mode == .grid2D || coordinator.mode == .customTable)
        let lockLxLy = multiAxis && (swept.contains(.pfLy) || swept.contains(.ly2D))
        let lockNxNy = multiAxis && (swept.contains(.pfNy) || swept.contains(.ny2D))
        let lockEllH = swept.contains(.pfNx) || swept.contains(.pfNy) || swept.contains(.pf1DNe)

        return VStack(alignment: .leading, spacing: 4) {
            Text("LINKED CONSTRAINTS").font(.system(size: 10.5, weight: .bold)).foregroundStyle(.secondary)
            if coordinator.activeFormulation == .phaseField2D || coordinator.activeFormulation == .lagrangian2D {
                Toggle("Keep Lx = Ly when sweeping Lx", isOn: Binding(
                    get: { coordinator.linkedOptions.linkLxLy },
                    set: { newVal in
                        if newVal != coordinator.linkedOptions.linkLxLy {
                            coordinator.linkedOptions.linkLxLy = newVal
                            coordinator.rebuildQueue()
                        }
                    }
                ))
                    .toggleStyle(.checkbox).font(.caption)
                    .disabled(coordinator.isRunning || lockLxLy)
                Toggle("Keep Nx = Ny when sweeping Nx", isOn: Binding(
                    get: { coordinator.linkedOptions.linkNxNy },
                    set: { newVal in
                        if newVal != coordinator.linkedOptions.linkNxNy {
                            coordinator.linkedOptions.linkNxNy = newVal
                            coordinator.rebuildQueue()
                        }
                    }
                ))
                    .toggleStyle(.checkbox).font(.caption)
                    .disabled(coordinator.isRunning || lockNxNy)
            }
            if coordinator.activeFormulation == .phaseField2D || coordinator.activeFormulation == .phaseField1D {
                Toggle("Keep ℓ/h fixed when sweeping ℓ/L", isOn: Binding(
                    get: { coordinator.linkedOptions.keepEllOverHConstant },
                    set: { newVal in
                        if newVal != coordinator.linkedOptions.keepEllOverHConstant {
                            coordinator.linkedOptions.keepEllOverHConstant = newVal
                            coordinator.rebuildQueue()
                        }
                    }
                ))
                    .toggleStyle(.checkbox).font(.caption)
                    .disabled(coordinator.isRunning || lockEllH)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private func queueRow(_ run: SweepRunItem) -> some View {
        HStack(spacing: 6) {
            statusIcon(for: run.status)
                .frame(width: 14)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text("#\(run.index + 1) \(run.label)")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                    if !run.warnings.isEmpty {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .help(run.warnings.joined(separator: "\n"))
                    }
                }
                if run.status == .running {
                    ProgressView(value: run.progress)
                        .controlSize(.mini)
                } else if !run.statusMessage.isEmpty {
                    Text(run.statusMessage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            if run.status.isCompleted {
                Button {
                    if let idx = coordinator.runs.firstIndex(where: { $0.id == run.id }) {
                        coordinator.runs[idx].isVisibleInPlots.toggle()
                    }
                } label: {
                    Image(systemName: run.isVisibleInPlots ? "eye" : "eye.slash")
                        .font(.caption2)
                        .foregroundStyle(run.isVisibleInPlots ? Color.primary : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help("Toggle curve visibility in plot")

                Button {
                    coordinator.openRunInMainStudio(run, vm: vm, openMainWindow: { openWindow(id: "main") })
                } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .disabled(!run.hasFullSpatialFields)
                .help(run.hasFullSpatialFields ? "Open run in Main Studio" : "Summary-only from .vcsweep — re-run for fields")
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if run.status.isCompleted && run.hasFullSpatialFields {
                coordinator.openRunInMainStudio(run, vm: vm, openMainWindow: { openWindow(id: "main") })
            }
        }
    }

    @ViewBuilder
    private func statusIcon(for status: SweepRunStatus) -> some View {
        switch status {
        case .queued:
            Image(systemName: "circle").foregroundStyle(.secondary).font(.caption)
        case .running:
            ProgressView().controlSize(.mini)
        case .completed:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.caption)
        case .failed(let msg):
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red).font(.caption).help(msg)
        case .cancelled:
            Image(systemName: "minus.circle.fill").foregroundStyle(.orange).font(.caption)
        }
    }

    // MARK: - Right Results Explorer

    private var rightResultsPane: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $activeTab) {
                    ForEach(ResultsTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 430)

                Spacer()

                if coordinator.retainedMemoryMB > 1.0 {
                    Text(String(format: "RAM cache: %.0f MB", coordinator.retainedMemoryMB))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.bar)

            Divider()

            switch activeTab {
            case .curves:
                SweepOverlayPlotView(coordinator: coordinator, vm: vm, openMainWindow: { openWindow(id: "main") })
            case .metric:
                SweepMetricPlotView(coordinator: coordinator, vm: vm, openMainWindow: { openWindow(id: "main") })
            case .table:
                resultsTableView
            case .compare:
                SweepCompareView(coordinator: coordinator, state: compareState)
            }
        }
    }

    /// Total-order wrapper placing non-finite/missing values consistently at the end.
    private struct SortableDouble: Comparable {
        let raw: Double
        static func < (lhs: SortableDouble, rhs: SortableDouble) -> Bool {
            switch (lhs.raw.isFinite, rhs.raw.isFinite) {
            case (true, true): return lhs.raw < rhs.raw
            case (true, false): return true
            case (false, true): return false
            case (false, false): return false
            }
        }
    }

    private struct SweepTableRow: Identifiable {
        let id: UUID
        let index: Int
        let label: String
        let status: String
        let statusError: String?
        let isFailed: Bool
        let isCancelled: Bool
        let peakForce: SortableDouble
        let muAtPeak: SortableDouble
        let firstBifMu: SortableDouble
        let nucleationMu: SortableDouble
        let finalCrackLength: SortableDouble
        let minDE: SortableDouble
        let convergedPct: SortableDouble
        let branches: Int
        let folds: Int
        let elapsed: SortableDouble
        let fragmentCount: Int
        let crackSpacing: SortableDouble
        let sortFragOrTime: SortableDouble
        let topoTooltip: String
        let hasFields: Bool
        let isCompleted: Bool
    }

    private var resultsTableRows: [SweepTableRow] {
        let raw = coordinator.runs.map { r in
            let errMsg: String? = { if case .failed(let m) = r.status { return m }; return nil }()
            let isFail = (errMsg != nil)
            let isCanc = (r.status == .cancelled)
            let sum = r.summary
            let tipParts: String = {
                guard let s = sum, s.finalFragmentCount > 0 || s.meanCrackSpacing.isFinite else { return "" }
                let sp = s.meanCrackSpacing.isFinite ? SweepCSVFormatter.formatDouble(s.meanCrackSpacing) : "—"
                let s2 = s.crackOrientationOrder.isFinite ? String(format: "%.2f", s.crackOrientationOrder) : "—"
                return "Fragments: \(s.finalFragmentCount) · λ: \(sp) · Tips: \(s.crackTipCount) · T/Y: \(s.tJunctionCount)/\(s.yJunctionCount) · S₂: \(s2)"
            }()
            return SweepTableRow(
                id: r.id,
                index: r.index + 1,
                label: r.label,
                status: r.status.label,
                statusError: errMsg,
                isFailed: isFail,
                isCancelled: isCanc,
                peakForce: SortableDouble(raw: sum?.peakForce ?? .nan),
                muAtPeak: SortableDouble(raw: sum?.muAtPeakForce ?? .nan),
                firstBifMu: SortableDouble(raw: sum?.firstBifurcationMu ?? .nan),
                nucleationMu: SortableDouble(raw: sum?.nucleationMu ?? .nan),
                finalCrackLength: SortableDouble(raw: sum?.finalCrackLength ?? .nan),
                minDE: SortableDouble(raw: sum?.minDeltaEnergy ?? .nan),
                convergedPct: SortableDouble(raw: sum?.convergedStepPercent ?? .nan),
                branches: sum?.branchCount ?? 0,
                folds: sum?.foldCount ?? 0,
                elapsed: SortableDouble(raw: sum?.elapsedSeconds ?? .nan),
                fragmentCount: sum?.finalFragmentCount ?? 0,
                crackSpacing: SortableDouble(raw: sum?.meanCrackSpacing ?? .nan),
                sortFragOrTime: SortableDouble(raw: coordinator.activeFormulation == .phaseField2D ? Double(sum?.finalFragmentCount ?? 0) : (sum?.elapsedSeconds ?? .nan)),
                topoTooltip: tipParts,
                hasFields: r.hasFullSpatialFields,
                isCompleted: r.status.isCompleted
            )
        }
        return raw.sorted(using: tableSortOrder)
    }

    @ViewBuilder
    private var resultsTableView: some View {
        let fmt: (SortableDouble) -> String = { $0.raw.isFinite ? SweepCSVFormatter.formatDouble($0.raw) : "—" }
        let form = coordinator.activeFormulation
        let param = coordinator.activeParamLabel
        let isPF = (form == .phaseField2D || form == .phaseField1D)

        if isPF {
            Table(resultsTableRows, selection: $coordinator.selectedRunID, sortOrder: $tableSortOrder) {
                TableColumn("#", value: \.index) { row in
                    Text("\(row.index)").font(.system(size: 11, design: .monospaced))
                }
                .width(min: 34, ideal: 40, max: 52)

                TableColumn("Parameters", value: \.label) { row in
                    Text(row.label).font(.system(size: 11, design: .monospaced)).lineLimit(1)
                }
                .width(min: 140, ideal: 190)

                TableColumn("Status", value: \.status) { row in
                    let timeSuffix = (form == .phaseField2D && row.elapsed.raw.isFinite) ? String(format: " · %.1fs", row.elapsed.raw) : ""
                    Text(row.status + timeSuffix).font(.caption)
                        .foregroundStyle(row.isCompleted ? Color.green : (row.isFailed ? Color.red : (row.isCancelled ? Color.orange : Color.secondary)))
                        .help(row.statusError ?? "")
                }
                .width(min: 74, ideal: 94, max: 118)

                TableColumn("σ_peak", value: \.peakForce) { row in
                    Text(fmt(row.peakForce)).font(.system(size: 11, design: .monospaced))
                }
                .width(min: 72, ideal: 84)

                TableColumn("\(param)_nuc", value: \.nucleationMu) { row in
                    Text(fmt(row.nucleationMu)).font(.system(size: 11, design: .monospaced))
                }
                .width(min: 68, ideal: 78)

                TableColumn(form == .phaseField1D ? "N_c,f" : "Γ_final", value: \.finalCrackLength) { row in
                    Text(fmt(row.finalCrackLength)).font(.system(size: 11, design: .monospaced))
                }
                .width(min: 68, ideal: 80)

                TableColumn("ΔE_min", value: \.minDE) { row in
                    Text(fmt(row.minDE)).font(.system(size: 11, design: .monospaced))
                }
                .width(min: 72, ideal: 84)

                TableColumn("Conv %", value: \.convergedPct) { row in
                    Text(row.convergedPct.raw.isFinite ? String(format: "%.0f%%", row.convergedPct.raw) : "—")
                        .font(.system(size: 11, design: .monospaced))
                }
                .width(min: 54, ideal: 62)

                TableColumn(form == .phaseField2D ? "Frag / λ" : "Time (s)", value: \.sortFragOrTime) { row in
                    if form == .phaseField2D {
                        let sp = row.crackSpacing.raw.isFinite ? String(format: "%.2g", row.crackSpacing.raw) : "—"
                        Text(row.isCompleted ? "\(row.fragmentCount) / \(sp)" : "—")
                            .font(.system(size: 11, design: .monospaced))
                            .help(row.topoTooltip)
                    } else {
                        Text(row.elapsed.raw.isFinite ? String(format: "%.2f", row.elapsed.raw) : "—")
                            .font(.system(size: 11, design: .monospaced))
                    }
                }
                .width(min: 66, ideal: 82)

                TableColumn("Actions") { row in
                    HStack(spacing: 6) {
                        if row.isCompleted, let run = coordinator.runs.first(where: { $0.id == row.id }) {
                            Button("Open") {
                                coordinator.openRunInMainStudio(run, vm: vm, openMainWindow: { openWindow(id: "main") })
                            }
                            .controlSize(.mini)
                            .disabled(!row.hasFields)

                            Button(".vc") {
                                coordinator.exportRunAsVC(run)
                            }
                            .controlSize(.mini)
                            .disabled(!row.hasFields)
                        }
                    }
                }
                .width(min: 92, ideal: 102)
            }
        } else {
            Table(resultsTableRows, selection: $coordinator.selectedRunID, sortOrder: $tableSortOrder) {
                TableColumn("#", value: \.index) { row in
                    Text("\(row.index)").font(.system(size: 11, design: .monospaced))
                }
                .width(min: 34, ideal: 40, max: 52)

                TableColumn("Parameters", value: \.label) { row in
                    Text(row.label).font(.system(size: 11, design: .monospaced)).lineLimit(1)
                }
                .width(min: 140, ideal: 190)

                TableColumn("Status", value: \.status) { row in
                    Text(row.status).font(.caption)
                        .foregroundStyle(row.isCompleted ? Color.green : (row.isFailed ? Color.red : (row.isCancelled ? Color.orange : Color.secondary)))
                        .help(row.statusError ?? "")
                }
                .width(min: 70, ideal: 80, max: 96)

                TableColumn(form == .eulerian ? "P_peak" : "σ_peak", value: \.peakForce) { row in
                    Text(fmt(row.peakForce)).font(.system(size: 11, design: .monospaced))
                }
                .width(min: 70, ideal: 80)

                TableColumn("\(param)(peak)", value: \.muAtPeak) { row in
                    Text(fmt(row.muAtPeak)).font(.system(size: 11, design: .monospaced))
                }
                .width(min: 66, ideal: 76)

                TableColumn("\(param)_BP1", value: \.firstBifMu) { row in
                    Text(fmt(row.firstBifMu)).font(.system(size: 11, design: .monospaced))
                }
                .width(min: 68, ideal: 78)

                TableColumn(form == .eulerian ? "ΔJ_min" : "ΔE_min", value: \.minDE) { row in
                    Text(fmt(row.minDE)).font(.system(size: 11, design: .monospaced))
                }
                .width(min: 70, ideal: 82)

                TableColumn("Br / F", value: \.branches) { row in
                    Text(row.isCompleted ? "\(row.branches) / \(row.folds)" : "—")
                        .font(.system(size: 11, design: .monospaced))
                }
                .width(min: 58, ideal: 68)

                TableColumn("Time (s)", value: \.elapsed) { row in
                    Text(row.elapsed.raw.isFinite ? String(format: "%.2f", row.elapsed.raw) : "—")
                        .font(.system(size: 11, design: .monospaced))
                }
                .width(min: 56, ideal: 66)

                TableColumn("Actions") { row in
                    HStack(spacing: 6) {
                        if row.isCompleted, let run = coordinator.runs.first(where: { $0.id == row.id }) {
                            Button("Open") {
                                coordinator.openRunInMainStudio(run, vm: vm, openMainWindow: { openWindow(id: "main") })
                            }
                            .controlSize(.mini)
                            .disabled(!row.hasFields)

                            Button(".vc") {
                                coordinator.exportRunAsVC(run)
                            }
                            .controlSize(.mini)
                            .disabled(!row.hasFields)
                        }
                    }
                }
                .width(min: 92, ideal: 102)
            }
        }
    }

    // MARK: - Bottom Status Bar

    private var bottomStatusBar: some View {
        HStack(spacing: 12) {
            if coordinator.isRunning {
                ProgressView(value: coordinator.overallProgress)
                    .frame(width: 140)
                    .controlSize(.small)
                Text(String(format: "%.0f%%", coordinator.overallProgress * 100))
                    .font(.system(size: 11, design: .monospaced))
                if let eta = coordinator.etaText {
                    Text(eta).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(coordinator.statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            if let exp = coordinator.exportStatus {
                Text(exp)
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }
}

/// Local-buffer numeric text field for Start, End, and Start Seed inputs.
/// Uses strict POSIX dot / scientific notation (`0.001`, `1e-6`, `-1.5`) without grouping spaces or comma decimals.
private struct SweepNumericField: View {
    let placeholder: String
    let committedText: String
    let disabled: Bool
    let onCommit: (Double) -> Void

    @State private var text: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 11, design: .monospaced))
            .disabled(disabled)
            .focused($isFocused)
            .onAppear { text = committedText }
            .onChange(of: committedText) { _, newVal in
                if !isFocused { text = newVal }
            }
            .onSubmit { commit() }
            .onChange(of: isFocused) { _, focused in
                if !focused { commit() }
            }
    }

    private func commit() {
        guard let d = SweepAxisGenerator.parsePOSIXDouble(text) else {
            text = committedText
            return
        }
        onCommit(d)
    }
}

/// Local-buffer explicit list field committing on Return, focus loss, or valid edits so clicking Run Sweep never drops edits.
private struct SweepExplicitListField: View {
    let committedText: String
    let disabled: Bool
    let onCommit: (String) -> Void

    @State private var text: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("e.g. 0.05, 0.1, 0.2, 0.5", text: $text)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 11.5, design: .monospaced))
            .disabled(disabled)
            .focused($isFocused)
            .onAppear { text = committedText }
            .onChange(of: committedText) { _, newVal in
                if !isFocused { text = newVal }
            }
            .onChange(of: text) { _, newVal in
                // Commit synchronously whenever the draft text parses cleanly so clicking Run Sweep never runs stale values.
                if case .success = SweepAxisGenerator.generate(spacing: .explicitList, start: 0, end: 1, count: 1, explicitText: newVal) {
                    onCommit(newVal)
                }
            }
            .onSubmit { onCommit(text) }
            .onChange(of: isFocused) { _, focused in
                if !focused { onCommit(text) }
            }
    }
}

/// Local-buffer numeric text field so typing "-", "0.", "1e-4", or clearing never snaps back mid-keystroke.
/// Accepts strict POSIX dot / scientific notation only.
private struct CustomNumericCellField: View {
    let placeholder: String
    let committedText: String
    let isInteger: Bool
    let onCommit: (SweepParamValue) -> Void

    @State private var text: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 10.5, design: .monospaced))
            .focused($isFocused)
            .onAppear { text = committedText }
            .onChange(of: committedText) { _, newVal in
                if !isFocused { text = newVal }
            }
            .onSubmit { commit() }
            .onChange(of: isFocused) { _, focused in
                if !focused { commit() }
            }
    }

    private func commit() {
        guard let d = SweepAxisGenerator.parsePOSIXDouble(text) else {
            text = committedText
            return
        }
        onCommit(isInteger ? .int(SweepParamValue.safeInt(d)) : .double(d))
    }
}
