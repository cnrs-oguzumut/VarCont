import SwiftUI
import AppKit
import VarContCore

/// Coordinates opening `.vc` project files passed from Finder/Dock before or after the SwiftUI view attaches.
@MainActor
final class VarContProjectLaunchCoordinator {
    static let shared = VarContProjectLaunchCoordinator()
    private var pendingURL: URL? = nil
    private var pendingSweepURL: URL? = nil
    private var lastDeliveredURL: URL? = nil
    private var lastDeliveredAt: Date = .distantPast
    weak var activeViewModel: StudioViewModel? = nil
    weak var activeSweepCoordinator: ParameterSweepCoordinator? = nil
    var openSweepWindowAction: (() -> Void)? = nil

    func enqueueOrOpen(_ url: URL) {
        let stdURL = url.standardizedFileURL
        let now = Date()
        if stdURL == lastDeliveredURL && now.timeIntervalSince(lastDeliveredAt) < 1.0 {
            return
        }
        lastDeliveredURL = stdURL
        lastDeliveredAt = now

        if stdURL.pathExtension.lowercased() == SweepStudyDocument.fileExtension {
            if let sweep = activeSweepCoordinator {
                openSweepWindowAction?()
                sweep.openStudy(from: url)
            } else {
                pendingSweepURL = url
            }
            return
        }

        if let vm = activeViewModel {
            VarContProjectIO.loadProject(vm: vm, from: url)
        } else {
            pendingURL = url
        }
    }

    func attach(_ vm: StudioViewModel, sweepCoordinator: ParameterSweepCoordinator? = nil) {
        activeViewModel = vm
        if let sweepCoordinator {
            activeSweepCoordinator = sweepCoordinator
        }
        if let url = pendingURL {
            pendingURL = nil
            VarContProjectIO.loadProject(vm: vm, from: url)
        }
        if let sweepURL = pendingSweepURL, let sweep = activeSweepCoordinator {
            pendingSweepURL = nil
            openSweepWindowAction?()
            sweep.openStudy(from: sweepURL)
        }
    }
}

/// Ensures launching via SwiftPM (`swift run`) or `.app` bundle activates properly as a foreground macOS GUI app.
final class VarContAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        Task { @MainActor in
            ParameterSweepCoordinator.pruneStaleSpillDirectories()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            VarContProjectLaunchCoordinator.shared.activeSweepCoordinator?.cleanupTempSpills()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        Task { @MainActor in
            VarContProjectLaunchCoordinator.shared.enqueueOrOpen(url)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

struct OpenSweepWindowCommandView: View {
    @Environment(\.openWindow) private var openWindow
    let vm: StudioViewModel
    let sweepCoordinator: ParameterSweepCoordinator

    var body: some View {
        Button("Parameter Sweep Pipeline…") {
            if !sweepCoordinator.hasInitialized && !sweepCoordinator.isLoadingStudy {
                sweepCoordinator.captureFromStudio(vm, resetStudy: true)
            }
            openWindow(id: "sweep-pipeline")
        }
        .keyboardShortcut("p", modifiers: [.command, .option])
    }
}

struct OpenStabilityWindowCommandView: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Spectral Stability Studio…") {
            openWindow(id: "stability-studio")
        }
        .keyboardShortcut("k", modifiers: [.command, .option])
    }
}

struct FocusedOpenCommandView: View {
    let vm: StudioViewModel
    @FocusedValue(\.activeSweepCoordinator) private var focusedSweep

    var body: some View {
        Button(focusedSweep != nil ? "Open Study (.vcsweep)…" : "Open Project (.vc)…") {
            if let sweep = focusedSweep {
                sweep.openStudyPanel()
            } else {
                VarContProjectIO.openProjectPanel(vm: vm)
            }
        }
        .keyboardShortcut("o", modifiers: .command)
        .disabled(focusedSweep?.isRunning ?? (vm.isSolving || vm.isExporting))
    }
}

struct FocusedSaveCommandView: View {
    let vm: StudioViewModel
    @FocusedValue(\.activeSweepCoordinator) private var focusedSweep

    var body: some View {
        Button(focusedSweep != nil ? "Save Study" : "Save Project") {
            if let sweep = focusedSweep {
                sweep.saveStudy(forceSaveAs: false)
            } else {
                VarContProjectIO.saveProject(vm: vm, forceSaveAs: false)
            }
        }
        .keyboardShortcut("s", modifiers: .command)
        .disabled(focusedSweep != nil ? !(focusedSweep?.hasInitialized ?? false) : (vm.isSolving || vm.isExporting))

        Button(focusedSweep != nil ? "Save Study As…" : "Save Project As…") {
            if let sweep = focusedSweep {
                sweep.saveStudy(forceSaveAs: true)
            } else {
                VarContProjectIO.saveProject(vm: vm, forceSaveAs: true)
            }
        }
        .keyboardShortcut("s", modifiers: [.command, .shift])
        .disabled(focusedSweep != nil ? !(focusedSweep?.hasInitialized ?? false) : (vm.isSolving || vm.isExporting))
    }
}

struct FocusedRunCommandView: View {
    let vm: StudioViewModel
    @FocusedValue(\.activeSweepCoordinator) private var focusedSweep

    var body: some View {
        let sweepPausedResumable = (focusedSweep?.isPaused == true) && ((focusedSweep?.completedRunCount ?? 0) < (focusedSweep?.totalRunCount ?? 0))
        let runTitle: String = {
            if focusedSweep != nil {
                return sweepPausedResumable ? "Resume Sweep" : "Run Sweep"
            }
            return "Run Continuation"
        }()
        Button(runTitle) {
            if let sweep = focusedSweep {
                if sweepPausedResumable {
                    sweep.resumePaused()
                } else {
                    sweep.startSweep(onlyIncomplete: false)
                }
            } else {
                vm.runContinuation()
            }
        }
        .keyboardShortcut("r", modifiers: .command)
        .disabled(
            focusedSweep != nil
                ? ((focusedSweep?.isRunning ?? false) || (focusedSweep?.showLicenseSheet ?? false) || (focusedSweep?.runs.isEmpty ?? true) || (focusedSweep?.generationError != nil))
                : (vm.isSolving || vm.isExporting || vm.formulaError != nil)
        )

        Button(focusedSweep != nil ? "Cancel Sweep" : "Cancel Run") {
            if let sweep = focusedSweep {
                sweep.cancelSweep()
            } else {
                vm.cancelSolve()
            }
        }
        .keyboardShortcut(".", modifiers: .command)
        .disabled(focusedSweep != nil ? !(focusedSweep?.isRunning ?? false) : !vm.isSolving)
    }
}

@main
struct VarContApp: App {
    @NSApplicationDelegateAdaptor(VarContAppDelegate.self) private var appDelegate
    @State private var vm = StudioViewModel()
    @State private var sweepCoordinator = ParameterSweepCoordinator()
    @State private var stabilityCoordinator = SpectralStabilityCoordinator()
    #if VARCONT_USE_SPARKLE
    @State private var updaterController = SparkleUpdaterController()
    #endif

    var body: some Scene {
        Window("VarCont — Variational Continuation Studio", id: "main") {
            VarContRootView(vm: vm, sweepCoordinator: sweepCoordinator)
                .frame(minWidth: 1120, minHeight: 720)
                #if VARCONT_USE_SPARKLE
                .onAppear {
                    let viewModel = vm
                    let sweep = sweepCoordinator
                    let stability = stabilityCoordinator
                    let updater = updaterController
                    updater.isBusySolving = { [weak viewModel, weak sweep, weak stability] in
                        (viewModel?.isSolving ?? false) || (sweep?.isRunning ?? false) || (stability?.isScanningBranch ?? false) || (stability?.isProbing ?? false)
                    }
                    sweep.onRunStateChanged = { [weak updater] running in
                        if !running {
                            updater?.notifySolveFinished()
                        }
                    }
                }
                .onChange(of: vm.isSolving) { _, solving in
                    if !solving && !sweepCoordinator.isRunning && !stabilityCoordinator.isScanningBranch && !stabilityCoordinator.isProbing {
                        updaterController.notifySolveFinished()
                    }
                }
                #endif
        }
        .defaultSize(width: 1440, height: 900)
        .commands {
            #if VARCONT_USE_SPARKLE
            CommandGroup(after: .appInfo) {
                CheckForUpdatesCommandView(updater: updaterController)
            }
            #endif
            CommandGroup(replacing: .newItem) {
                FocusedOpenCommandView(vm: vm)
            }

            CommandGroup(replacing: .saveItem) {
                FocusedSaveCommandView(vm: vm)
            }

            CommandMenu("Continuation") {
                FocusedRunCommandView(vm: vm)

                Divider()

                OpenSweepWindowCommandView(vm: vm, sweepCoordinator: sweepCoordinator)
                OpenStabilityWindowCommandView()

                Divider()

                Menu("Load Preset") {
                    Section("1D Elastic Benchmarks") {
                        ForEach(BuiltinPreset.allCases.filter { !$0.is2D && !$0.isPhaseField2D && !$0.isPhaseField1D }) { preset in
                            Button(preset.rawValue) {
                                vm.applyPreset(preset, autoRun: true)
                            }
                        }
                    }
                    Divider()
                    Section("1D Phase-Field Fracture") {
                        ForEach(BuiltinPreset.allCases.filter(\.isPhaseField1D)) { preset in
                            Button(preset.rawValue) {
                                vm.applyPreset(preset, autoRun: true)
                            }
                        }
                    }
                    Divider()
                    Section("2D Scalar (C¹ B-Spline)") {
                        ForEach(BuiltinPreset.allCases.filter(\.is2D)) { preset in
                            Button(preset.rawValue) {
                                vm.applyPreset(preset, autoRun: true)
                            }
                        }
                    }
                    Divider()
                    Section("2D Phase-Field Fracture (Q1)") {
                        ForEach(BuiltinPreset.allCases.filter(\.isPhaseField2D)) { preset in
                            Button(preset.rawValue) {
                                vm.applyPreset(preset, autoRun: true)
                            }
                        }
                    }
                }

                Divider()

                Button("Single Panel (1×1)") { vm.layoutMode = .single }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Dual Panel (1×2)") { vm.layoutMode = .dual }
                    .keyboardShortcut("2", modifiers: .command)
                Button("Quad Panel (2×2)") { vm.layoutMode = .quad }
                    .keyboardShortcut("4", modifiers: .command)

                Divider()

                Button("Toggle Left Sidebar") {
                    vm.showLeftInspector.toggle()
                }
                .keyboardShortcut("s", modifiers: [.command, .option])

                Button("Toggle Right Inspector") {
                    vm.showRightInspector.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])

                Button("Sidebar: Physics") {
                    NSApp?.keyWindow?.makeFirstResponder(nil)
                    vm.showLeftInspector = true
                    vm.sidebarTab = .physics
                }
                .keyboardShortcut("1", modifiers: [.command, .option])

                Button("Sidebar: Mesh") {
                    NSApp?.keyWindow?.makeFirstResponder(nil)
                    vm.showLeftInspector = true
                    vm.sidebarTab = .mesh
                }
                .keyboardShortcut("2", modifiers: [.command, .option])

                Button("Sidebar: Solver") {
                    NSApp?.keyWindow?.makeFirstResponder(nil)
                    vm.showLeftInspector = true
                    vm.sidebarTab = .solver
                }
                .keyboardShortcut("3", modifiers: [.command, .option])

                Button("Sidebar: Output") {
                    NSApp?.keyWindow?.makeFirstResponder(nil)
                    vm.showLeftInspector = true
                    vm.sidebarTab = .output
                }
                .keyboardShortcut("4", modifiers: [.command, .option])

                Divider()

                Button("Export Diagram Vector PDF…") { VectorExporter.exportPDF(vm: vm) }
                    .keyboardShortcut("e", modifiers: .command)
                    .disabled(!vm.hasExportableData || vm.isSolving || vm.isExporting)
                Button("Export Active Field / Profile PDF…") { VectorExporter.exportActiveSpatialPDF(vm: vm) }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(vm.resolvedActiveSpatialSnapshot() == nil || vm.isSolving || vm.isExporting)
                Button("Export Simulation Animation Movie (.mp4)…") {
                    VectorExporter.exportAnimationMovieMP4(vm: vm, includeInner: true, innerOnly: false, composite: true)
                }
                .keyboardShortcut("m", modifiers: [.command, .option])
                .disabled(((vm.activeInspectedBranchInfo?.branch.points.count ?? 0) < 2 && vm.innerFrames.isEmpty) || vm.isSolving || vm.isExporting)
                Button("Export All Animation Images (PNG Sequence)…") {
                    VectorExporter.exportAllAnimationImagesFolder(vm: vm, includeInner: true, composite: false)
                }
                .disabled(((vm.activeInspectedBranchInfo?.branch.points.count ?? 0) < 2 && vm.innerFrames.isEmpty) || vm.isSolving || vm.isExporting)
                Button("Export Full Simulation Results Folder…") { VectorExporter.exportSimulationBundleFolder(vm: vm) }
                    .disabled(!vm.hasExportableData || vm.isSolving || vm.isExporting)
                Button("Copy LaTeX Table") { VectorExporter.copyLaTeXToClipboard(vm: vm) }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                    .disabled(vm.tree.branches.isEmpty || vm.isSolving || vm.isExporting)
                #if VARCONT_DIRECT_LICENSING

                Divider()

                Button("License & Activation…") {
                    vm.presentSheet(.license)
                }
                #endif
            }

            CommandGroup(replacing: .help) {
                Button("VarCont User Guide") {
                    vm.helpGuideTab = .quickStart
                    vm.presentSheet(.helpGuide)
                }
                .keyboardShortcut("/", modifiers: .command)

                Button("Welcome & Quick Start…") {
                    vm.presentSheet(.onboarding)
                }

                Divider()

                Button("Energy Functionals & Substrate") {
                    vm.helpGuideTab = .functionals
                    vm.presentSheet(.helpGuide)
                }
                Button("Formula Syntax Reference") {
                    vm.helpGuideTab = .formulas
                    vm.presentSheet(.helpGuide)
                }
                Button("Keyboard Shortcuts") {
                    vm.helpGuideTab = .shortcuts
                    vm.presentSheet(.helpGuide)
                }

                Divider()

                Button("VarCont Support") {
                    if let url = URL(string: "https://siliconsuite.app/VarCont/support.html") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("Privacy Policy") {
                    if let url = URL(string: "https://siliconsuite.app/VarCont/privacy.html") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }

        Window("VarCont — Parameter Sweep Pipeline", id: "sweep-pipeline") {
            ParameterSweepWindowView(coordinator: sweepCoordinator, vm: vm)
                .frame(minWidth: 1100, minHeight: 700)
                .onAppear {
                    VarContProjectLaunchCoordinator.shared.attach(vm, sweepCoordinator: sweepCoordinator)
                    #if VARCONT_USE_SPARKLE
                    let viewModel = vm
                    let sweep = sweepCoordinator
                    let stability = stabilityCoordinator
                    let updater = updaterController
                    updater.isBusySolving = { [weak viewModel, weak sweep, weak stability] in
                        (viewModel?.isSolving ?? false) || (sweep?.isRunning ?? false) || (stability?.isScanningBranch ?? false) || (stability?.isProbing ?? false)
                    }
                    sweep.onRunStateChanged = { [weak updater] running in
                        if !running {
                            updater?.notifySolveFinished()
                        }
                    }
                    #endif
                }
                .onOpenURL { url in
                    VarContProjectLaunchCoordinator.shared.enqueueOrOpen(url)
                }
        }
        .defaultSize(width: 1280, height: 820)

        Window("VarCont — Spectral Stability Studio", id: "stability-studio") {
            SpectralStabilityWindowView(coordinator: stabilityCoordinator, vm: vm)
                .frame(minWidth: 1120, minHeight: 720)
                #if VARCONT_USE_SPARKLE
                .onChange(of: stabilityCoordinator.isScanningBranch) { _, scanning in
                    if !scanning && !vm.isSolving && !sweepCoordinator.isRunning && !stabilityCoordinator.isProbing {
                        updaterController.notifySolveFinished()
                    }
                }
                .onChange(of: stabilityCoordinator.isProbing) { _, probing in
                    if !probing && !vm.isSolving && !sweepCoordinator.isRunning && !stabilityCoordinator.isScanningBranch {
                        updaterController.notifySolveFinished()
                    }
                }
                #endif
                .onOpenURL { url in
                    VarContProjectLaunchCoordinator.shared.enqueueOrOpen(url)
                }
        }
        .defaultSize(width: 1320, height: 840)
    }
}

struct VarContRootView: View {
    @Bindable var vm: StudioViewModel
    let sweepCoordinator: ParameterSweepCoordinator
    @Environment(\.openWindow) private var openWindow
    @AppStorage("varcont.hasSeenOnboarding.v1") private var hasSeenOnboarding: Bool = false
    @State private var lastPresentedSheet: ActiveStudioSheet? = nil

    var body: some View {
        HSplitView {
            if vm.showLeftInspector {
                SidebarInspector(vm: vm, sweepCoordinator: sweepCoordinator)
                    .frame(minWidth: 270, idealWidth: 300, maxWidth: 360)
            }

            VSplitView {
                BifurcationWorkspaceView(vm: vm, sweepCoordinator: sweepCoordinator)
                    .frame(minHeight: 380, maxHeight: .infinity)
                    .layoutPriority(1)

                ProfileInspectorView(vm: vm)
                    .frame(
                        minHeight: 195,
                        idealHeight: (vm.activeFormulation == .lagrangian2D || vm.activeFormulation == .phaseField2D) ? 310 : 220,
                        maxHeight: 540
                    )
            }
            .frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)

            if vm.showRightInspector {
                BifurcationTreeView(vm: vm)
                    .frame(minWidth: 250, idealWidth: 290, maxWidth: 360)
            }
        }
        .navigationTitle(vm.windowTitle)
        .onAppear {
            VarContProjectLaunchCoordinator.shared.openSweepWindowAction = { [openWindow] in
                openWindow(id: "sweep-pipeline")
            }
            VarContProjectLaunchCoordinator.shared.attach(vm, sweepCoordinator: sweepCoordinator)
            if !hasSeenOnboarding {
                vm.presentSheet(.onboarding)
            }
        }
        .onOpenURL { url in
            VarContProjectLaunchCoordinator.shared.enqueueOrOpen(url)
        }
        .onChange(of: vm.activeSheet) { _, newValue in
            if let newValue {
                lastPresentedSheet = newValue
            }
        }
        .sheet(item: $vm.activeSheet, onDismiss: {
            if lastPresentedSheet == .onboarding {
                hasSeenOnboarding = true
            } else if lastPresentedSheet == .polycrystal || lastPresentedSheet == .geometry || lastPresentedSheet == .damageLaw2D || lastPresentedSheet == .damageLaw1D {
                vm.refreshPotentialPreview()
            }
            if let next = vm.pendingSheet {
                vm.pendingSheet = nil
                vm.activeSheet = next
            }
        }) { sheet in
            switch sheet {
            case .onboarding:
                OnboardingSheetView(vm: vm) {
                    hasSeenOnboarding = true
                    vm.activeSheet = nil
                }
            case .helpGuide:
                HelpGuideSheetView(vm: vm) {
                    vm.activeSheet = nil
                }
            case .polycrystal:
                GeometryStudioSheetView(vm: vm, initialTab: .grains) {
                    vm.activeSheet = nil
                }
            case .geometry:
                GeometryStudioSheetView(vm: vm, initialTab: .shape) {
                    vm.activeSheet = nil
                }
            case .damageLaw2D:
                DamageLawStudioSheetView(vm: vm, is1D: false) {
                    vm.activeSheet = nil
                }
            case .damageLaw1D:
                DamageLawStudioSheetView(vm: vm, is1D: true) {
                    vm.activeSheet = nil
                }
            #if VARCONT_DIRECT_LICENSING
            case .license:
                LicenseActivationSheetView {
                    vm.activeSheet = nil
                }
            #endif
            }
        }
    }
}
