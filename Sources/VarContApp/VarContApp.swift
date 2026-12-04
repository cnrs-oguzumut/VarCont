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
        WindowGroup("VarCont — Variational Continuation Studio") {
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
                .disabled(vm.isSolving || vm.formulaError != nil || vm.gradientWeightError != nil)

                Button("Cancel Run") {
                    vm.cancelSolve()
                }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!vm.isSolving)

                Divider()

                Menu("Load Preset") {
                    ForEach(BuiltinPreset.allCases) { preset in
                        Button(preset.rawValue) {
                            vm.applyPreset(preset, autoRun: true)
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

                Button("Export Vector PDF…") { VectorExporter.exportPDF(vm: vm) }
                    .keyboardShortcut("e", modifiers: .command)
                    .disabled(vm.tree.branches.isEmpty)
                Button("Copy LaTeX Table") { VectorExporter.copyLaTeXToClipboard(vm: vm) }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                    .disabled(vm.tree.branches.isEmpty)
            }
        }
    }
}

struct VarContRootView: View {
    @Bindable var vm: StudioViewModel

    var body: some View {
        HSplitView {
            SidebarInspector(vm: vm)
                .frame(minWidth: 270, idealWidth: 300, maxWidth: 360)

            VSplitView {
                BifurcationWorkspaceView(vm: vm)
                    .frame(minHeight: 380)

                ProfileInspectorView(vm: vm)
                    .frame(minHeight: 175, idealHeight: 205, maxHeight: 290)
            }
            .frame(minWidth: 540)

            if vm.showRightInspector {
                BifurcationTreeView(vm: vm)
                    .frame(minWidth: 250, idealWidth: 290, maxWidth: 360)
            }
        }
    }
}
