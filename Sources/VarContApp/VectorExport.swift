import Foundation
import AppKit
import CoreGraphics
import UniformTypeIdentifiers
import VarContCore

/// Publication-ready Vector PDF, High-DPI PNG, CSV, JSON, and LaTeX exporters using native macOS panels.
@MainActor
public enum VectorExporter {

    /// Immutable snapshot taken BEFORE opening any modal `NSSavePanel` so exports can never race with UI/solver mutations.
    @MainActor
    private struct ExportSnapshot {
        let tree: BifurcationTree
        let ne: Int
        let formulation: FormulationKind
        let paramLabel: String
        let layoutMode: DiagramLayoutMode
        let panels: [PanelConfig]
        let hiddenBranchIDs: Set<UUID>
        let showTrivialBranch: Bool
        let showFolds: Bool
        let showMaxwells: Bool
        let showTrivialBPs: Bool
        let showSecondaryBPs: Bool
        let showLegend: Bool
        let colorByDepth: Bool

        init(vm: StudioViewModel) {
            self.tree = vm.tree
            self.ne = vm.activeNe
            self.formulation = vm.activeFormulation
            self.paramLabel = vm.activeParamLabel
            self.layoutMode = vm.layoutMode
            self.panels = vm.panels
            self.hiddenBranchIDs = vm.hiddenBranchIDs
            self.showTrivialBranch = vm.showTrivialBranch
            self.showFolds = vm.showFolds
            self.showMaxwells = vm.showMaxwells
            self.showTrivialBPs = vm.showTrivialBPs
            self.showSecondaryBPs = vm.showSecondaryBPs
            self.showLegend = vm.showLegend
            self.colorByDepth = vm.colorByDepth
        }
    }

    public static func exportPDF(vm: StudioViewModel) {
        guard !vm.isSolving, vm.hasExportableData else { return }
        let snap = ExportSnapshot(vm: vm)

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "VarCont_Diagram.pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let pageSize: CGSize
        let cols: Int
        let rows: Int
        switch snap.layoutMode {
        case .single:
            pageSize = CGSize(width: 680, height: 460); cols = 1; rows = 1
        case .dual:
            pageSize = CGSize(width: 980, height: 430); cols = 2; rows = 1
        case .quad:
            pageSize = CGSize(width: 980, height: 700); cols = 2; rows = 2
        }

        let pdfData = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let cg = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else {
            vm.statusText = "Export failed: could not allocate PDF writer"
            return
        }

        cg.beginPDFPage(nil)
        // Flip entire page to top-left origin so DiagramRenderer matches SwiftUI Canvas 1:1
        cg.translateBy(x: 0, y: pageSize.height)
        cg.scaleBy(x: 1, y: -1)

        renderGridIntoContext(cg: cg, pageSize: pageSize, cols: cols, rows: rows, snap: snap)
        cg.endPDFPage()
        cg.closePDF()

        do {
            try (pdfData as Data).write(to: url, options: .atomic)
            vm.statusText = "Exported vector PDF to \(url.lastPathComponent)"
        } catch {
            vm.statusText = "PDF export failed: \(error.localizedDescription)"
        }
    }

    public static func exportPNG(vm: StudioViewModel, scale: CGFloat = 3.0) {
        guard !vm.isSolving, vm.hasExportableData else { return }
        let snap = ExportSnapshot(vm: vm)

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "VarCont_Diagram.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let pageSize: CGSize
        let cols: Int
        let rows: Int
        switch snap.layoutMode {
        case .single:
            pageSize = CGSize(width: 680, height: 460); cols = 1; rows = 1
        case .dual:
            pageSize = CGSize(width: 980, height: 430); cols = 2; rows = 1
        case .quad:
            pageSize = CGSize(width: 980, height: 700); cols = 2; rows = 2
        }

        let pxW = Int(pageSize.width * scale)
        let pxH = Int(pageSize.height * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            vm.statusText = "Export failed: could not allocate PNG bitmap context"
            return
        }

        let cg = ctx.cgContext
        cg.saveGState()
        cg.translateBy(x: 0, y: CGFloat(pxH))
        cg.scaleBy(x: scale, y: -scale)
        renderGridIntoContext(cg: cg, pageSize: pageSize, cols: cols, rows: rows, snap: snap)
        cg.restoreGState()

        guard let data = rep.representation(using: .png, properties: [:]) else {
            vm.statusText = "Export failed: could not encode PNG image"
            return
        }
        do {
            try data.write(to: url, options: .atomic)
            vm.statusText = "Exported 3× PNG to \(url.lastPathComponent)"
        } catch {
            vm.statusText = "Export failed: \(error.localizedDescription)"
        }
    }

    private static func renderGridIntoContext(
        cg: CGContext,
        pageSize: CGSize,
        cols: Int,
        rows: Int,
        snap: ExportSnapshot
    ) {
        let style = DiagramStyle(isDark: false, forPrint: true)
        cg.setFillColor(style.background)
        cg.fill(CGRect(origin: .zero, size: pageSize))

        let margin: CGFloat = 14
        let gap: CGFloat = 12
        let cellW = (pageSize.width - 2 * margin - CGFloat(cols - 1) * gap) / CGFloat(cols)
        let cellH = (pageSize.height - 2 * margin - CGFloat(rows - 1) * gap) / CGFloat(rows)

        for idx in 0..<min(cols * rows, snap.panels.count) {
            let r = idx / cols
            let c = idx % cols
            let origin = CGPoint(
                x: margin + CGFloat(c) * (cellW + gap),
                y: margin + CGFloat(r) * (cellH + gap)
            )
            let input = DiagramRenderInput(
                tree: snap.tree,
                ne: snap.ne,
                formulation: snap.formulation,
                paramLabel: snap.paramLabel,
                panel: snap.panels[idx],
                hiddenBranchIDs: snap.hiddenBranchIDs,
                showTrivialBranch: snap.showTrivialBranch,
                showFolds: snap.showFolds,
                showMaxwells: snap.showMaxwells,
                showTrivialBPs: snap.showTrivialBPs,
                showSecondaryBPs: snap.showSecondaryBPs,
                showLegend: snap.showLegend && (idx == 0),
                colorByDepth: snap.colorByDepth,
                selectedBranchID: nil
            )
            cg.saveGState()
            cg.translateBy(x: origin.x, y: origin.y)
            DiagramRenderer.draw(in: cg, size: CGSize(width: cellW, height: cellH), input: input, style: style)
            cg.restoreGState()
        }
    }

    public static func exportCSV(vm: StudioViewModel) {
        guard !vm.isSolving, !vm.tree.branches.isEmpty else { return }
        let snap = ExportSnapshot(vm: vm)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "VarCont_Branches.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let csv = BranchExporter.exportCSV(tree: snap.tree, ne: snap.ne)
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            vm.statusText = "Exported CSV to \(url.lastPathComponent)"
        } catch {
            vm.statusText = "CSV export failed: \(error.localizedDescription)"
        }
    }

    public static func exportJSON(vm: StudioViewModel) {
        guard !vm.isSolving, vm.hasExportableData else { return }
        let snap = ExportSnapshot(vm: vm)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "VarCont_Summary.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try BranchExporter.exportJSON(tree: snap.tree)
            try data.write(to: url, options: .atomic)
            vm.statusText = "Exported JSON receipt to \(url.lastPathComponent)"
        } catch {
            vm.statusText = "JSON export failed: \(error.localizedDescription)"
        }
    }

    public static func copyLaTeXToClipboard(vm: StudioViewModel) {
        guard !vm.isSolving, !vm.tree.branches.isEmpty else { return }
        let sym: String
        switch vm.activeFormulation {
        case .lagrangian, .phaseField2D:
            sym = "\\bar{\\varepsilon}"
        case .lagrangian2D:
            sym = "\\bar{\\gamma}"
        case .eulerian:
            sym = vm.activeParamLabel.hasPrefix("p") ? "p" : "\\lambda"
        }
        let tex = BranchExporter.exportLaTeXSummary(tree: vm.tree, paramSymbol: sym)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(tex, forType: .string)
        vm.statusText = "Copied LaTeX summary table to clipboard"
    }
}
