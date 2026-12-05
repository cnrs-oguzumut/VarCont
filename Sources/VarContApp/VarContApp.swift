import SwiftUI
import AppKit
import VarContCore

/// Ensures launching via SwiftPM (`swift run`) or `.app` bundle activates properly as a foreground macOS GUI app.
final class VarContAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct VarContApp: App {
    @NSApplicationDelegateAdaptor(VarContAppDelegate.self) private var appDelegate
    @State private var vm = StudioViewModel()

    var body: some Scene {
        Window("VarCont — Variational Continuation Studio", id: "main") {
            VarContRootView(vm: vm)
                .frame(minWidth: 1120, minHeight: 720)
        }
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandMenu("Continuation") {
                Button("Run Continuation") {
                    vm.runContinuation()
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(vm.isSolving || vm.isExporting || vm.formulaError != nil)

                Button("Cancel Run") {
                    vm.cancelSolve()
                }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!vm.isSolving)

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
    }
}

struct VarContRootView: View {
    @Bindable var vm: StudioViewModel
    @AppStorage("varcont.hasSeenOnboarding.v1") private var hasSeenOnboarding: Bool = false
    @State private var lastPresentedSheet: ActiveStudioSheet? = nil

    var body: some View {
        HSplitView {
            if vm.showLeftInspector {
                SidebarInspector(vm: vm)
                    .frame(minWidth: 270, idealWidth: 300, maxWidth: 360)
            }

            VSplitView {
                BifurcationWorkspaceView(vm: vm)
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
        .onAppear {
            if !hasSeenOnboarding {
                vm.presentSheet(.onboarding)
            }
        }
        .onChange(of: vm.activeSheet) { _, newValue in
            if let newValue {
                lastPresentedSheet = newValue
            }
        }
        .sheet(item: $vm.activeSheet, onDismiss: {
            if lastPresentedSheet == .onboarding {
                hasSeenOnboarding = true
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
