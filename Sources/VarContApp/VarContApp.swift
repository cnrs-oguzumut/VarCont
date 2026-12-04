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
                .disabled(vm.isSolving || vm.formulaError != nil)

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

                Button("Toggle Left Sidebar") {
                    vm.showLeftInspector.toggle()
                }
                .keyboardShortcut("s", modifiers: [.command, .option])

                Button("Toggle Right Inspector") {
                    vm.showRightInspector.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])

                Divider()

                Button("Export Vector PDF…") { VectorExporter.exportPDF(vm: vm) }
                    .keyboardShortcut("e", modifiers: .command)
                    .disabled(!vm.hasExportableData || vm.isSolving)
                Button("Copy LaTeX Table") { VectorExporter.copyLaTeXToClipboard(vm: vm) }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                    .disabled(vm.tree.branches.isEmpty || vm.isSolving)
            }
        }
    }
}

struct VarContRootView: View {
    @Bindable var vm: StudioViewModel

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
                    .frame(minHeight: 195, idealHeight: 220, maxHeight: 300)
            }
            .frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)

            if vm.showRightInspector {
                BifurcationTreeView(vm: vm)
                    .frame(minWidth: 250, idealWidth: 290, maxWidth: 360)
            }
        }
    }
}
