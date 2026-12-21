import Foundation
import AppKit
import SwiftUI
import CoreGraphics
import UniformTypeIdentifiers
import simd
import VarContCore

/// Publication-ready Vector PDF, High-DPI 3× PNG, H.264 `.mp4` Animation, Autoplot-ready CSV, JSON, LaTeX,
/// and complete simulation bundle exporters using native macOS panels.
@MainActor
public enum VectorExporter {

    private final class WeakVMBox: @unchecked Sendable {
        weak var value: StudioViewModel?
        init(_ value: StudioViewModel?) { self.value = value }
    }

    nonisolated private static func resolvedExportFieldAppearance(
        for model: (any VariationalModel)?,
        snapshot: FieldSnapshot2D? = nil,
        mode: Field2DDisplayMode,
        colormap: MeshColormap
    ) -> (Field2DDisplayMode, MeshColormap) {
        if let snap = snapshot {
            let valid = Field2DDisplayMode.modes(for: snap)
            if valid.contains(mode) { return (mode, colormap) }
            let defMode: Field2DDisplayMode = snap.isPhaseField ? .damageAlpha : .gradNorm
            return (defMode, defMode.defaultColormap(for: snap))
        }
        if let f = model?.formulation {
            switch f {
            case .lagrangian2D:
                let validScalar: [Field2DDisplayMode] = [.gradNorm, .gx, .gy, .perturbationW, .totalU, .ellipticity]
                if validScalar.contains(mode) { return (mode, colormap) }
                return (.gradNorm, Field2DDisplayMode.gradNorm.defaultColormap)
            case .phaseField2D:
                var validPF: [Field2DDisplayMode] = [.damageAlpha, .fragmentID, .vonMises, .psiPlus, .dispMag, .dispU1, .dispU2]
                if let pf = model as? any PhaseField2DInspectable {
                    if pf.hasHeterogeneousGc { validPF.append(.toughnessGc) }
                    if pf.hasPolycrystal {
                        validPF.append(.grainOrientation)
                        validPF.append(.grainModulus)
                    }
                    if pf.hasNonlinearSubstrate { validPF.append(.substrateSlip) }
                    if pf.hasPlasticContinuumSubstrate { validPF.append(.substratePlasticStrain) }
                    if pf.hasCoupledSubstrate { validPF.append(.substrateVonMises) }
                    if pf.hasOutOfPlaneBuckling {
                        validPF.append(.bucklingWz)
                        validPF.append(.minPrincipalStress)
                    }
                }
                if validPF.contains(mode) { return (mode, colormap) }
                return (.damageAlpha, Field2DDisplayMode.damageAlpha.defaultColormap)
            case .phaseField1D:
                return (mode, colormap)
            default:
                break
            }
        }
        return (mode, colormap)
    }

    // MARK: - Immutable Diagram Snapshot

    private struct ExportSnapshot: Sendable {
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
        let isBuckling: Bool

        nonisolated init(
            tree: BifurcationTree,
            ne: Int,
            formulation: FormulationKind,
            paramLabel: String,
            layoutMode: DiagramLayoutMode,
            panels: [PanelConfig],
            hiddenBranchIDs: Set<UUID>,
            showTrivialBranch: Bool,
            showFolds: Bool,
            showMaxwells: Bool,
            showTrivialBPs: Bool,
            showSecondaryBPs: Bool,
            showLegend: Bool,
            colorByDepth: Bool,
            isBuckling: Bool = false
        ) {
            self.tree = tree
            self.ne = ne
            self.formulation = formulation
            self.paramLabel = paramLabel
            self.layoutMode = layoutMode
            self.panels = panels
            self.hiddenBranchIDs = hiddenBranchIDs
            self.showTrivialBranch = showTrivialBranch
            self.showFolds = showFolds
            self.showMaxwells = showMaxwells
            self.showTrivialBPs = showTrivialBPs
            self.showSecondaryBPs = showSecondaryBPs
            self.showLegend = showLegend
            self.colorByDepth = colorByDepth
            self.isBuckling = isBuckling
        }

        @MainActor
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
            self.isBuckling = (vm.activeModel is BucklingFracture2DModel)
        }
    }

    // MARK: - Shared PDF & PNG Rasterization Helpers

    nonisolated static func makePDFData(pageSize: CGSize, drawFlipped: (CGContext) -> Void) -> Data? {
        let pdfData = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let cg = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return nil
        }
        cg.beginPDFPage(nil)
        cg.translateBy(x: 0, y: pageSize.height)
        cg.scaleBy(x: 1, y: -1)
        drawFlipped(cg)
        cg.endPDFPage()
        cg.closePDF()
        return pdfData as Data
    }

    nonisolated static func makePNGData(pageSize: CGSize, scale: CGFloat = 3.0, drawFlipped: (CGContext) -> Void) -> Data? {
        let pxW = max(16, Int((pageSize.width * scale).rounded()))
        let pxH = max(16, Int((pageSize.height * scale).rounded()))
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
            return nil
        }
        let cg = ctx.cgContext
        cg.saveGState()
        cg.translateBy(x: 0, y: CGFloat(pxH))
        cg.scaleBy(x: scale, y: -scale)
        drawFlipped(cg)
        cg.restoreGState()
        return rep.representation(using: .png, properties: [:])
    }

    private static func saveDataWithPanel(
        data: Data?,
        defaultName: String,
        contentType: UTType,
        vm: StudioViewModel,
        successLabel: String
    ) {
        guard let data else {
            vm.statusText = "Export failed: could not generate \(defaultName)"
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [contentType]
        panel.nameFieldStringValue = defaultName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            vm.statusText = "Exported \(successLabel) to \(url.lastPathComponent)"
        } catch {
            vm.statusText = "Export failed: \(error.localizedDescription)"
        }
    }

    private static func saveTextWithPanel(
        text: String,
        defaultName: String,
        contentType: UTType,
        vm: StudioViewModel,
        successLabel: String
    ) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [contentType]
        panel.nameFieldStringValue = defaultName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            vm.statusText = "Exported \(successLabel) to \(url.lastPathComponent)"
        } catch {
            vm.statusText = "Export failed: \(error.localizedDescription)"
        }
    }

    // MARK: - 1. Bifurcation Diagram Exports

    nonisolated private static func diagramPageLayout(for mode: DiagramLayoutMode) -> (CGSize, Int, Int) {
        switch mode {
        case .single: return (CGSize(width: 680, height: 460), 1, 1)
        case .dual:   return (CGSize(width: 980, height: 430), 2, 1)
        case .quad:   return (CGSize(width: 980, height: 700), 2, 2)
        }
    }

    public static func exportPDF(vm: StudioViewModel) {
        guard !vm.isSolving, vm.hasExportableData else { return }
        let snap = ExportSnapshot(vm: vm)
        let (pageSize, cols, rows) = diagramPageLayout(for: snap.layoutMode)
        let data = makePDFData(pageSize: pageSize) { cg in
            renderGridIntoContext(cg: cg, pageSize: pageSize, cols: cols, rows: rows, snap: snap)
        }
        saveDataWithPanel(data: data, defaultName: "VarCont_Diagram.pdf", contentType: .pdf, vm: vm, successLabel: "vector PDF")
    }

    public static func exportPNG(vm: StudioViewModel, scale: CGFloat = 3.0) {
        guard !vm.isSolving, vm.hasExportableData else { return }
        let snap = ExportSnapshot(vm: vm)
        let (pageSize, cols, rows) = diagramPageLayout(for: snap.layoutMode)
        let data = makePNGData(pageSize: pageSize, scale: scale) { cg in
            renderGridIntoContext(cg: cg, pageSize: pageSize, cols: cols, rows: rows, snap: snap)
        }
        saveDataWithPanel(data: data, defaultName: "VarCont_Diagram.png", contentType: .png, vm: vm, successLabel: "3× PNG")
    }

    nonisolated private static func renderGridIntoContext(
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

    // MARK: - 2. 2D Spatial Field Publication Renderer (PDF + 3× PNG)

    nonisolated internal static func rasterizeTriangleSoupCGImage(
        triPositions: [SIMD2<Float>],
        vertexValues: [Float],
        alphaOverlay: [Float]? = nil,
        vmin: Float,
        vmax: Float,
        colormap: MeshColormap,
        xMin: Float,
        xMax: Float,
        yMin: Float,
        yMax: Float,
        imgW: Int,
        imgH: Int
    ) -> CGImage? {
        guard imgW >= 8, imgH >= 8, triPositions.count >= 3, vertexValues.count == triPositions.count else {
            return nil
        }
        let lut = colormap.lut()
        var pixels = [UInt8](repeating: 255, count: imgW * imgH * 4)
        // Subtle light-paper background behind empty margins
        for idx in 0..<(imgW * imgH) {
            pixels[4 * idx] = 248
            pixels[4 * idx + 1] = 249
            pixels[4 * idx + 2] = 251
            pixels[4 * idx + 3] = 255
        }

        let spanX = max(1e-12, xMax - xMin)
        let spanY = max(1e-12, yMax - yMin)
        let scaleX = Float(imgW) / spanX
        let scaleY = Float(imgH) / spanY
        let invValSpan = 1.0 / max(1e-20, vmax - vmin)

        @inline(__always) func sampleLUT(_ tRaw: Float) -> (UInt8, UInt8, UInt8) {
            let t = tRaw.isFinite ? min(1.0, max(0.0, tRaw)) : 0.0
            let pos = t * 255.0
            let i0 = min(255, max(0, Int(pos)))
            let i1 = min(255, i0 + 1)
            let f = pos - Float(i0)
            let o0 = 4 * i0
            let o1 = 4 * i1
            let r = UInt8(min(255, max(0, Int((Float(lut[o0]) * (1.0 - f) + Float(lut[o1]) * f).rounded()))))
            let g = UInt8(min(255, max(0, Int((Float(lut[o0 + 1]) * (1.0 - f) + Float(lut[o1 + 1]) * f).rounded()))))
            let b = UInt8(min(255, max(0, Int((Float(lut[o0 + 2]) * (1.0 - f) + Float(lut[o1 + 2]) * f).rounded()))))
            return (r, g, b)
        }

        let hasOverlay = (alphaOverlay?.count == triPositions.count)
        @inline(__always) func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
            let t = min(1.0, max(0.0, (x - edge0) / max(1e-6, edge1 - edge0)))
            return t * t * (3.0 - 2.0 * t)
        }

        let nTris = triPositions.count / 3
        let epsEdge: Float = -2e-3
        for tIdx in 0..<nTris {
            let v0 = triPositions[3 * tIdx]
            let v1 = triPositions[3 * tIdx + 1]
            let v2 = triPositions[3 * tIdx + 2]

            let x0 = (v0.x - xMin) * scaleX
            let y0 = Float(imgH) - (v0.y - yMin) * scaleY
            let x1 = (v1.x - xMin) * scaleX
            let y1 = Float(imgH) - (v1.y - yMin) * scaleY
            let x2 = (v2.x - xMin) * scaleX
            let y2 = Float(imgH) - (v2.y - yMin) * scaleY
            guard x0.isFinite, y0.isFinite, x1.isFinite, y1.isFinite, x2.isFinite, y2.isFinite else { continue }

            let area2 = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0)
            if abs(area2) < 1e-9 { continue }
            let invArea = 1.0 / area2

            let tVal0 = (vertexValues[3 * tIdx] - vmin) * invValSpan
            let tVal1 = (vertexValues[3 * tIdx + 1] - vmin) * invValSpan
            let tVal2 = (vertexValues[3 * tIdx + 2] - vmin) * invValSpan
            let aOv0 = hasOverlay ? alphaOverlay![3 * tIdx] : 0.0
            let aOv1 = hasOverlay ? alphaOverlay![3 * tIdx + 1] : 0.0
            let aOv2 = hasOverlay ? alphaOverlay![3 * tIdx + 2] : 0.0

            let minPx = max(0, Int(floor(min(x0, min(x1, x2)))))
            let maxPx = min(imgW - 1, Int(ceil(max(x0, max(x1, x2)))))
            let minPy = max(0, Int(floor(min(y0, min(y1, y2)))))
            let maxPy = min(imgH - 1, Int(ceil(max(y0, max(y1, y2)))))
            if minPx > maxPx || minPy > maxPy { continue }

            for py in minPy...maxPy {
                let pY = Float(py) + 0.5
                let rowOff = py * imgW
                for px in minPx...maxPx {
                    let pX = Float(px) + 0.5
                    let w0 = ((x1 - pX) * (y2 - pY) - (y1 - pY) * (x2 - pX)) * invArea
                    let w1 = ((x2 - pX) * (y0 - pY) - (y2 - pY) * (x0 - pX)) * invArea
                    let w2 = 1.0 - w0 - w1
                    if w0 >= epsEdge && w1 >= epsEdge && w2 >= epsEdge {
                        let c = sampleLUT(w0 * tVal0 + w1 * tVal1 + w2 * tVal2)
                        var rOut = c.0, gOut = c.1, bOut = c.2
                        if hasOverlay {
                            let aVal = min(1.0, max(0.0, w0 * aOv0 + w1 * aOv1 + w2 * aOv2))
                            let aBlend = smoothstep(0.12, 0.90, aVal) * 0.94
                            if aBlend > 0.002 {
                                let tCol = smoothstep(0.35, 0.85, aVal)
                                let cr = (0.08 * (1.0 - tCol) + 0.01 * tCol) * 255.0
                                let cgC = (0.08 * (1.0 - tCol) + 0.01 * tCol) * 255.0
                                let cb = (0.11 * (1.0 - tCol) + 0.02 * tCol) * 255.0
                                let invA = 1.0 - aBlend
                                rOut = UInt8(min(255, max(0, Int((Float(rOut) * invA + cr * aBlend).rounded()))))
                                gOut = UInt8(min(255, max(0, Int((Float(gOut) * invA + cgC * aBlend).rounded()))))
                                bOut = UInt8(min(255, max(0, Int((Float(bOut) * invA + cb * aBlend).rounded()))))
                            }
                        }
                        let o = (rowOff + px) * 4
                        pixels[o] = rOut
                        pixels[o + 1] = gOut
                        pixels[o + 2] = bOut
                        pixels[o + 3] = 255
                    }
                }
            }
        }

        let cfData = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: cfData) else { return nil }
        return CGImage(
            width: imgW,
            height: imgH,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: imgW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    nonisolated internal static func drawVerticalColorbar(
        cg: CGContext,
        barRect: CGRect,
        colormap: MeshColormap,
        label: String,
        vmin: Double,
        vmax: Double,
        midValue: Double? = nil,
        tRange: ClosedRange<Float> = 0.0...1.0,
        textColor: NSColor
    ) {
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: textColor
        ]
        let tickAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 9.5, weight: .regular),
            .foregroundColor: textColor
        ]
        (label as NSString).draw(at: CGPoint(x: barRect.minX, y: barRect.minY - 18), withAttributes: titleAttrs)

        let steps = 64
        let stripW = min(16.0, barRect.width * 0.45)
        let stripH = barRect.height / CGFloat(steps)
        let tSpan = tRange.upperBound - tRange.lowerBound
        for i in 0..<steps {
            let frac = Float(steps - 1 - i) / Float(max(1, steps - 1))
            let t = tRange.lowerBound + frac * tSpan
            let rgb = colormap.sample(t)
            cg.setFillColor(CGColor(red: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z), alpha: 1.0))
            cg.fill(CGRect(x: barRect.minX, y: barRect.minY + CGFloat(i) * stripH, width: stripW, height: stripH + 0.6))
        }
        cg.setStrokeColor(CGColor(gray: 0.25, alpha: 0.65))
        cg.setLineWidth(0.8)
        cg.stroke(CGRect(x: barRect.minX, y: barRect.minY, width: stripW, height: barRect.height))

        func fmtBar(_ v: Double) -> String {
            guard v.isFinite else { return "—" }
            if abs(v) <= 1e-29 { return "0" }
            if abs(v) >= 100 || abs(v) < 1e-2 { return String(format: "%.2e", v) }
            return String(format: "%.4g", v)
        }
        let mid = midValue ?? (0.5 * (vmin + vmax))
        let ticks: [(Double, CGFloat)] = [
            (vmax, barRect.minY - 5),
            (mid, barRect.midY - 6),
            (vmin, barRect.maxY - 7)
        ]
        for (val, py) in ticks {
            (fmtBar(val) as NSString).draw(at: CGPoint(x: barRect.minX + stripW + 6, y: py), withAttributes: tickAttrs)
        }
    }

    nonisolated private static func renderField2DFigure(
        cg: CGContext,
        pageSize: CGSize,
        targetRect: CGRect? = nil,
        snapshot: FieldSnapshot2D,
        precomputedGeometry: MeshGeometry? = nil,
        title: String,
        mode: Field2DDisplayMode,
        colormap: MeshColormap,
        showWireframe: Bool,
        showGrainBoundaries: Bool = true,
        showCrackOverlay: Bool = true,
        showQuiver: Bool,
        deformScale: Float,
        rasterScale: CGFloat = 3.0,
        forcedRange: (Float, Float)? = nil,
        forcedValues: MeshValues? = nil,
        colorbarLabelOverride: String? = nil
    ) {
        let localSize = targetRect?.size ?? pageSize
        cg.saveGState()
        if let tr = targetRect {
            cg.clip(to: tr)
            cg.translateBy(x: tr.minX, y: tr.minY)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)

        cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        cg.fill(CGRect(origin: .zero, size: localSize))

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.0, weight: .semibold),
            .foregroundColor: NSColor.black
        ]
        let axisAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: NSColor.darkGray
        ]
        let tickAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 9.0, weight: .regular),
            .foregroundColor: NSColor.darkGray
        ]
        (title as NSString).draw(at: CGPoint(x: 56, y: 10), withAttributes: titleAttrs)

        let renderSnap = Field2DMeshBuilder.displaySnapshot(for: snapshot, mode: mode)
        let filmOutlineSource: FieldSnapshot2D? = (renderSnap.meshGeometryTag != snapshot.meshGeometryTag) ? snapshot : nil
        let expectedGeomID = Field2DMeshBuilder.geometryID(for: renderSnap, filmOutlineSource: filmOutlineSource)
        let geom: MeshGeometry = {
            if let pre = precomputedGeometry,
               pre.id == expectedGeomID,
               pre.triPositions.count == renderSnap.triangleVertexCount {
                return pre
            }
            return Field2DMeshBuilder.buildGeometry(for: renderSnap, filmOutlineSource: filmOutlineSource)
        }()
        let supportsCrackOverlay = renderSnap.isPhaseField && (mode == .grainOrientation || mode == .grainModulus || mode == .fragmentID)
        let includeCrackOverlay = showCrackOverlay && supportsCrackOverlay
        let (values, vmin, vmax): (MeshValues, Float, Float) = {
            if let fv = forcedValues {
                let lo = forcedRange?.0 ?? 0.0
                let hi = forcedRange?.1 ?? 1.0
                return (fv, lo, hi)
            }
            let fragIDs: [Int32]? = (mode == .fragmentID)
                ? CrackTopologyAnalyzer2D.analyze(snapshot: renderSnap)?.elementFragmentID
                : nil
            let built = Field2DMeshBuilder.buildValues(
                for: renderSnap,
                mode: mode,
                version: 1,
                includeCrackOverlay: includeCrackOverlay,
                elementFragmentID: fragIDs
            )
            return (built.values, forcedRange?.0 ?? built.vmin, forcedRange?.1 ?? built.vmax)
        }()
        let disps = renderSnap.isPhaseField ? Field2DMeshBuilder.buildDisplacements(for: renderSnap, version: 1, filmOutlineSource: filmOutlineSource) : nil
        let quiver = showQuiver ? Field2DMeshBuilder.buildStrainQuiver(for: renderSnap, version: 1, deformScale: deformScale) : nil

        var deformedTris = geom.triPositions
        if renderSnap.isPhaseField, deformScale != 0.0, let td = disps?.triDisplacements, td.count == deformedTris.count {
            for i in 0..<deformedTris.count {
                deformedTris[i] += deformScale * td[i]
            }
        }
        var deformedEdges = geom.edgePositions
        if renderSnap.isPhaseField, deformScale != 0.0, let ed = disps?.edgeDisplacements, ed.count == deformedEdges.count {
            for i in 0..<deformedEdges.count {
                deformedEdges[i] += deformScale * ed[i]
            }
        }
        var deformedGBs = geom.grainBoundarySegments
        if renderSnap.isPhaseField, deformScale != 0.0, let gbd = disps?.grainBoundaryDisplacements, gbd.count == deformedGBs.count {
            for i in 0..<deformedGBs.count {
                deformedGBs[i] += deformScale * gbd[i]
            }
        }
        var deformedOutline = geom.outlineSegments
        if renderSnap.isPhaseField, deformScale != 0.0, let od = disps?.outlineDisplacements, od.count == deformedOutline.count {
            for i in 0..<deformedOutline.count {
                deformedOutline[i] += deformScale * od[i]
            }
        }
        var deformedOverlayOutline = geom.overlayOutlineSegments
        if renderSnap.isPhaseField, deformScale != 0.0, let ood = disps?.overlayOutlineDisplacements, ood.count == deformedOverlayOutline.count {
            for i in 0..<deformedOverlayOutline.count {
                deformedOverlayOutline[i] += deformScale * ood[i]
            }
        }

        var wMin = SIMD2<Float>(Float.infinity, Float.infinity)
        var wMax = SIMD2<Float>(-Float.infinity, -Float.infinity)
        for p in deformedTris { wMin = simd_min(wMin, p); wMax = simd_max(wMax, p) }
        for p in deformedOutline { wMin = simd_min(wMin, p); wMax = simd_max(wMax, p) }
        for p in deformedOverlayOutline { wMin = simd_min(wMin, p); wMax = simd_max(wMax, p) }
        if !wMin.x.isFinite || !wMax.x.isFinite {
            wMin = SIMD2<Float>(Float(renderSnap.xMin), Float(renderSnap.yMin))
            wMax = SIMD2<Float>(Float(renderSnap.xMin + max(0.1, renderSnap.lx)), Float(renderSnap.yMin + max(0.1, renderSnap.ly)))
        }
        let spanX = max(1e-5, wMax.x - wMin.x)
        let spanY = max(1e-5, wMax.y - wMin.y)

        let padL: CGFloat = 56
        let padR: CGFloat = 104
        let padT: CGFloat = 36
        let padB: CGFloat = 44
        let availW = max(80, localSize.width - padL - padR)
        let availH = max(80, localSize.height - padT - padB)

        // Preserve physical aspect ratio 1:1
        let pxPerWorld = min(availW / CGFloat(spanX), availH / CGFloat(spanY))
        let plotW = CGFloat(spanX) * pxPerWorld
        let plotH = CGFloat(spanY) * pxPerWorld
        let plotRect = CGRect(
            x: padL + 0.5 * (availW - plotW),
            y: padT + 0.5 * (availH - plotH),
            width: plotW,
            height: plotH
        )

        let imgW = max(32, Int((plotRect.width * rasterScale).rounded()))
        let imgH = max(32, Int((plotRect.height * rasterScale).rounded()))
        if let cgImg = rasterizeTriangleSoupCGImage(
            triPositions: deformedTris,
            vertexValues: values.perVertex,
            alphaOverlay: values.alphaOverlay,
            vmin: vmin,
            vmax: vmax,
            colormap: colormap,
            xMin: wMin.x, xMax: wMax.x,
            yMin: wMin.y, yMax: wMax.y,
            imgW: imgW, imgH: imgH
        ) {
            cg.saveGState()
            cg.translateBy(x: 0, y: plotRect.minY + plotRect.maxY)
            cg.scaleBy(x: 1, y: -1)
            cg.draw(cgImg, in: plotRect)
            cg.restoreGState()
        }

        @inline(__always) func toPage(_ p: SIMD2<Float>) -> CGPoint {
            CGPoint(
                x: plotRect.minX + CGFloat(p.x - wMin.x) * pxPerWorld,
                y: plotRect.maxY - CGFloat(p.y - wMin.y) * pxPerWorld
            )
        }

        // Vector wireframe (drawn sharply up to 65,536 elements)
        let isBrightCmap = (colormap == .viridis || colormap == .turbo || colormap == .coolwarm || colormap == .cyclic)
        if showWireframe && renderSnap.elementCount <= 65_536 && deformedEdges.count >= 2 {
            cg.saveGState()
            cg.clip(to: plotRect)
            cg.setStrokeColor(isBrightCmap ? CGColor(gray: 0.0, alpha: 0.22) : CGColor(gray: 1.0, alpha: 0.28))
            cg.setLineWidth(renderSnap.elementCount > 3600 ? 0.25 : 0.45)
            cg.beginPath()
            var i = 0
            while i + 1 < deformedEdges.count {
                cg.move(to: toPage(deformedEdges[i]))
                cg.addLine(to: toPage(deformedEdges[i + 1]))
                i += 2
            }
            cg.strokePath()
            cg.restoreGState()
        }

        // Vector Voronoi grain boundaries
        if showGrainBoundaries && deformedGBs.count >= 2 {
            cg.saveGState()
            cg.clip(to: plotRect)
            cg.setStrokeColor(
                isBrightCmap
                    ? CGColor(red: 0.05, green: 0.07, blue: 0.11, alpha: 0.84)
                    : CGColor(red: 0.92, green: 0.97, blue: 1.0, alpha: 0.82)
            )
            cg.setLineWidth(0.9)
            cg.beginPath()
            var i = 0
            while i + 1 < deformedGBs.count {
                cg.move(to: toPage(deformedGBs[i]))
                cg.addLine(to: toPage(deformedGBs[i + 1]))
                i += 2
            }
            cg.strokePath()
            cg.restoreGState()
        }

        // Domain outline segments
        if deformedOutline.count >= 2 {
            cg.saveGState()
            cg.setStrokeColor(CGColor(red: 0.12, green: 0.16, blue: 0.24, alpha: 0.90))
            cg.setLineWidth(1.2)
            cg.beginPath()
            var i = 0
            while i + 1 < deformedOutline.count {
                cg.move(to: toPage(deformedOutline[i]))
                cg.addLine(to: toPage(deformedOutline[i + 1]))
                i += 2
            }
            cg.strokePath()
            cg.restoreGState()
        }

        // Carved film outline overlay (for patterned bilayer continuous-substrate inspection)
        if deformedOverlayOutline.count >= 2 {
            cg.saveGState()
            cg.setStrokeColor(CGColor(red: 0.96, green: 0.72, blue: 0.10, alpha: 0.96))
            cg.setLineWidth(1.5)
            cg.beginPath()
            var i = 0
            while i + 1 < deformedOverlayOutline.count {
                cg.move(to: toPage(deformedOverlayOutline[i]))
                cg.addLine(to: toPage(deformedOverlayOutline[i + 1]))
                i += 2
            }
            cg.strokePath()
            cg.restoreGState()
        }

        // Quiver arrows (vector triangles)
        if let qv = quiver, qv.arrowTriangles.count >= 3 {
            cg.saveGState()
            cg.clip(to: plotRect)
            cg.setFillColor(CGColor(gray: 1.0, alpha: 0.92))
            cg.setStrokeColor(CGColor(gray: 0.05, alpha: 0.85))
            cg.setLineWidth(0.5)
            var t = 0
            while t + 2 < qv.arrowTriangles.count {
                let p0 = toPage(qv.arrowTriangles[t])
                let p1 = toPage(qv.arrowTriangles[t + 1])
                let p2 = toPage(qv.arrowTriangles[t + 2])
                cg.beginPath()
                cg.move(to: p0); cg.addLine(to: p1); cg.addLine(to: p2); cg.closePath()
                cg.drawPath(using: .fillStroke)
                t += 3
            }
            cg.restoreGState()
        }

        if showQuiver {
            let isSubOv = (filmOutlineSource != nil)
            let sym = isSubOv ? "wˢ" : renderSnap.quiverSymbol
            let qCaption: String = {
                if let qv = quiver, qv.arrowCount > 0 {
                    return "→ \(sym) · max |\(sym)| = \(String(format: "%.3g", qv.maxMagnitude))"
                } else if let qv = quiver, qv.maxMagnitude > 1e-12 {
                    return "→ \(sym): off-grid · max = \(String(format: "%.3g", qv.maxMagnitude))"
                } else {
                    return renderSnap.isPhaseField ? "→ \(sym) = 0" : "→ ∇u = 0"
                }
            }()
            let qAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 8.5, weight: .medium),
                .foregroundColor: NSColor.black
            ]
            let qStr = qCaption as NSString
            let qSz = qStr.size(withAttributes: qAttrs)
            let pillRect = CGRect(
                x: plotRect.minX + 6,
                y: plotRect.maxY - qSz.height - 10,
                width: qSz.width + 10,
                height: qSz.height + 4
            )
            cg.saveGState()
            cg.clip(to: plotRect)
            let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil)
            cg.setFillColor(CGColor(gray: 1.0, alpha: 0.86))
            cg.addPath(pillPath)
            cg.fillPath()
            cg.setStrokeColor(CGColor(gray: 0.35, alpha: 0.6))
            cg.setLineWidth(0.6)
            cg.addPath(pillPath)
            cg.strokePath()
            qStr.draw(at: CGPoint(x: pillRect.minX + 5, y: pillRect.minY + 2), withAttributes: qAttrs)
            cg.restoreGState()
        }

        // Outer axes frame + ticks
        cg.setStrokeColor(CGColor(gray: 0.25, alpha: 0.85))
        cg.setLineWidth(0.9)
        cg.stroke(plotRect)

        let nTicks = 4
        for k in 0...nTicks {
            let frac = CGFloat(k) / CGFloat(nTicks)
            let xv = Double(wMin.x) + Double(frac) * Double(spanX)
            let px = plotRect.minX + frac * plotRect.width
            cg.move(to: CGPoint(x: px, y: plotRect.maxY))
            cg.addLine(to: CGPoint(x: px, y: plotRect.maxY + 4))
            cg.strokePath()
            let xLbl = DiagramRenderer.formatTick(xv) as NSString
            let xSz = xLbl.size(withAttributes: tickAttrs)
            xLbl.draw(at: CGPoint(x: px - 0.5 * xSz.width, y: plotRect.maxY + 6), withAttributes: tickAttrs)

            let yv = Double(wMin.y) + Double(frac) * Double(spanY)
            let py = plotRect.maxY - frac * plotRect.height
            cg.move(to: CGPoint(x: plotRect.minX - 4, y: py))
            cg.addLine(to: CGPoint(x: plotRect.minX, y: py))
            cg.strokePath()
            let yLbl = DiagramRenderer.formatTick(yv) as NSString
            let ySz = yLbl.size(withAttributes: tickAttrs)
            yLbl.draw(at: CGPoint(x: plotRect.minX - ySz.width - 7, y: py - 0.5 * ySz.height), withAttributes: tickAttrs)
        }

        let xAxisLbl = "X₁" as NSString
        let xAxisSz = xAxisLbl.size(withAttributes: axisAttrs)
        xAxisLbl.draw(at: CGPoint(x: plotRect.midX - 0.5 * xAxisSz.width, y: plotRect.maxY + 23), withAttributes: axisAttrs)

        let yAxisLbl = "X₂" as NSString
        let yAxisSz = yAxisLbl.size(withAttributes: axisAttrs)
        cg.saveGState()
        cg.translateBy(x: 12, y: plotRect.midY + 0.5 * yAxisSz.width)
        cg.rotate(by: -.pi / 2)
        yAxisLbl.draw(at: .zero, withAttributes: axisAttrs)
        cg.restoreGState()

        let barRect = CGRect(x: plotRect.maxX + 16, y: plotRect.minY + 14, width: 76, height: max(40, plotRect.height - 20))
        drawVerticalColorbar(cg: cg, barRect: barRect, colormap: colormap, label: colorbarLabelOverride ?? mode.shortLabel(for: snapshot), vmin: Double(vmin), vmax: Double(vmax), textColor: .black)

        NSGraphicsContext.restoreGraphicsState()
        cg.restoreGState()
    }

    // MARK: - 3. 1D Spatial Profile Vector Renderer (PDF + 3× PNG)

    nonisolated private static func renderProfile1DFigure(
        cg: CGContext,
        pageSize: CGSize,
        targetRect: CGRect? = nil,
        profile: NodalProfile,
        spinodal: (Double, Double)?,
        showStretchF: Bool,
        fieldLabel: String,
        title: String,
        pf1DDisplayMode: Profile1DDisplayMode = .damageAndStrain
    ) {
        let localSize = targetRect?.size ?? pageSize
        cg.saveGState()
        if let tr = targetRect {
            cg.clip(to: tr)
            cg.translateBy(x: tr.minX, y: tr.minY)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)

        cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        cg.fill(CGRect(origin: .zero, size: localSize))

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.0, weight: .semibold),
            .foregroundColor: NSColor.black
        ]
        let tickAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 9.5, weight: .regular),
            .foregroundColor: NSColor.darkGray
        ]
        let axisAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: NSColor.darkGray
        ]
        let secAxisAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.0, weight: .semibold),
            .foregroundColor: NSColor(red: 0.78, green: 0.12, blue: 0.12, alpha: 1.0)
        ]

        (title as NSString).draw(at: CGPoint(x: 58, y: 10), withAttributes: titleAttrs)

        let xs = profile.isEulerian ? profile.coordY : profile.coordX
        let ys: [Double]
        let secYs: [Double]?
        let primaryRGB: (CGFloat, CGFloat, CGFloat)
        let secondaryRGB: (CGFloat, CGFloat, CGFloat)
        let primaryLabel: String
        let secondaryLabel: String?
        let secondaryFixedZeroOne: Bool

        if profile.isPhaseField1D {
            let effMode: Profile1DDisplayMode = {
                switch pf1DDisplayMode {
                case .subPlasticStrain where profile.substratePlasticStrain == nil: return .damageAndStrain
                case .interfaceSlip where profile.interfaceSlip == nil: return .damageAndStrain
                case .toughnessGc where profile.gcField == nil: return .damageAndStrain
                default: return pf1DDisplayMode
                }
            }()
            switch effMode {
            case .damageAndStrain:
                ys = profile.primaryField
                secYs = profile.alpha
                primaryRGB = (0.08, 0.36, 0.82)
                secondaryRGB = (0.82, 0.14, 0.14)
                primaryLabel = "ε_f(X)"
                secondaryLabel = "α(X) ∈ [0,1]"
                secondaryFixedZeroOne = true
            case .damageAlpha:
                ys = profile.alpha ?? profile.primaryField
                secYs = nil
                primaryRGB = (0.82, 0.14, 0.14)
                secondaryRGB = (0.0, 0.55, 0.55)
                primaryLabel = "α(X)"
                secondaryLabel = nil
                secondaryFixedZeroOne = false
            case .filmStrain:
                ys = profile.primaryField
                secYs = nil
                primaryRGB = (0.08, 0.36, 0.82)
                secondaryRGB = (0.0, 0.55, 0.55)
                primaryLabel = "ε_f(X)"
                secondaryLabel = nil
                secondaryFixedZeroOne = false
            case .displacements:
                ys = profile.displacementW
                secYs = profile.substrateW
                primaryRGB = (0.08, 0.36, 0.82)
                secondaryRGB = (0.0, 0.55, 0.55)
                primaryLabel = "w_f(X)"
                secondaryLabel = profile.substrateW != nil ? "w_s(X)" : nil
                secondaryFixedZeroOne = false
            case .subPlasticStrain:
                ys = profile.substratePlasticStrain ?? profile.primaryField
                secYs = nil
                primaryRGB = (0.85, 0.42, 0.08)
                secondaryRGB = (0.0, 0.55, 0.55)
                primaryLabel = "p_sub(X)"
                secondaryLabel = nil
                secondaryFixedZeroOne = false
            case .interfaceSlip:
                ys = profile.interfaceSlip ?? profile.displacementW
                secYs = nil
                primaryRGB = (0.50, 0.18, 0.72)
                secondaryRGB = (0.0, 0.55, 0.55)
                primaryLabel = "p_int(X)"
                secondaryLabel = nil
                secondaryFixedZeroOne = false
            case .toughnessGc:
                ys = profile.gcField ?? profile.primaryField
                secYs = nil
                primaryRGB = (0.12, 0.58, 0.24)
                secondaryRGB = (0.0, 0.55, 0.55)
                primaryLabel = "G_c(X)"
                secondaryLabel = nil
                secondaryFixedZeroOne = false
            }
        } else {
            ys = profile.primaryField
            secYs = showStretchF ? profile.stretchF : nil
            primaryRGB = (0.08, 0.36, 0.82)
            secondaryRGB = (0.0, 0.55, 0.55)
            primaryLabel = fieldLabel
            secondaryLabel = showStretchF ? "F(X)" : nil
            secondaryFixedZeroOne = false
        }

        let isBilayerStrip = profile.isPhaseField1D && profile.substrateW != nil
        let padL: CGFloat = 62, padR: CGFloat = secondaryFixedZeroOne ? 46 : 24, padT: CGFloat = 36, padB: CGFloat = isBilayerStrip ? 80 : 68
        let rect = CGRect(x: padL, y: padT, width: max(80, localSize.width - padL - padR), height: max(80, localSize.height - padT - padB))

        if xs.count >= 2, ys.count == xs.count,
           let xMin = xs.filter(\.isFinite).min(),
           let xMaxRaw = xs.filter(\.isFinite).max() {
            let xMax = max(xMin + 1e-6, xMaxRaw)
            var finiteYs = ys.filter(\.isFinite)
            if let secYs, !secondaryFixedZeroOne { finiteYs.append(contentsOf: secYs.filter(\.isFinite)) }
            if var yLo = finiteYs.min(), var yHi = finiteYs.max() {
                let minSpan = profile.isPhaseField1D ? 0.02 : 0.2
                let dy = max(minSpan, max(yHi - yLo, max(abs(yLo), abs(yHi)) * 1e-6))
                yLo -= 0.1 * dy; yHi += 0.1 * dy
                if profile.isPhaseField1D && pf1DDisplayMode == .damageAlpha {
                    yLo = min(yLo, -0.05); yHi = max(yHi, 1.05)
                }

                func pt(_ x: Double, _ y: Double) -> CGPoint {
                    CGPoint(
                        x: rect.minX + CGFloat((x - xMin) / (xMax - xMin)) * rect.width,
                        y: rect.maxY - CGFloat((y - yLo) / (yHi - yLo)) * rect.height
                    )
                }

                func ptSec(_ x: Double, _ y: Double) -> CGPoint {
                    guard secondaryFixedZeroOne else { return pt(x, y) }
                    return CGPoint(
                        x: rect.minX + CGFloat((x - xMin) / (xMax - xMin)) * rect.width,
                        y: rect.maxY - CGFloat((y + 0.05) / 1.10) * rect.height
                    )
                }

                if !profile.isPhaseField1D, let (sM, sP) = spinodal, sM.isFinite {
                    let bLo = max(yLo, sM)
                    let bHi = min(yHi, sP.isFinite ? sP : yHi)
                    if bHi > bLo {
                        let yTop = pt(xMin, bHi).y
                        let yBot = pt(xMin, bLo).y
                        cg.setFillColor(CGColor(red: 0.95, green: 0.55, blue: 0.1, alpha: 0.13))
                        cg.fill(CGRect(x: rect.minX, y: yTop, width: rect.width, height: yBot - yTop))
                    }
                }

                cg.setStrokeColor(CGColor(gray: 0.25, alpha: 0.85))
                cg.setLineWidth(1.0)
                cg.stroke(rect)

                // Primary curve
                cg.setStrokeColor(CGColor(red: primaryRGB.0, green: primaryRGB.1, blue: primaryRGB.2, alpha: 1.0))
                cg.setLineWidth(2.2)
                cg.beginPath()
                var started = false
                for i in 0..<xs.count where xs[i].isFinite && ys[i].isFinite {
                    let p = pt(xs[i], ys[i])
                    if !started { cg.move(to: p); started = true } else { cg.addLine(to: p) }
                }
                cg.strokePath()

                if let secYs {
                    cg.setStrokeColor(CGColor(red: secondaryRGB.0, green: secondaryRGB.1, blue: secondaryRGB.2, alpha: 0.95))
                    cg.setLineWidth(secondaryFixedZeroOne ? 1.9 : 1.6)
                    if !secondaryFixedZeroOne {
                        cg.setLineDash(phase: 0, lengths: [5, 3])
                    }
                    cg.beginPath()
                    var sStart = false
                    for i in 0..<min(xs.count, secYs.count) where xs[i].isFinite && secYs[i].isFinite {
                        let p = ptSec(xs[i], secYs[i])
                        if !sStart { cg.move(to: p); sStart = true } else { cg.addLine(to: p) }
                    }
                    cg.strokePath()
                    cg.setLineDash(phase: 0, lengths: [])
                }

                // Ticks & axis labels
                for k in 0...4 {
                    let frac = CGFloat(k) / 4.0
                    let xv = xMin + Double(frac) * (xMax - xMin)
                    let px = rect.minX + frac * rect.width
                    let yv = yLo + Double(frac) * (yHi - yLo)
                    let py = rect.maxY - frac * rect.height
                    let xsLbl = DiagramRenderer.formatTick(xv) as NSString
                    let xsSz = xsLbl.size(withAttributes: tickAttrs)
                    xsLbl.draw(at: CGPoint(x: px - 0.5 * xsSz.width, y: rect.maxY + 4), withAttributes: tickAttrs)
                    let ysLbl = DiagramRenderer.formatTick(yv) as NSString
                    let ysSz = ysLbl.size(withAttributes: tickAttrs)
                    ysLbl.draw(at: CGPoint(x: rect.minX - ysSz.width - 7, y: py - 0.5 * ysSz.height), withAttributes: tickAttrs)
                }
                if secondaryFixedZeroOne {
                    let topLbl = "1.0" as NSString
                    let botLbl = "0.0" as NSString
                    topLbl.draw(at: CGPoint(x: rect.maxX + 6, y: rect.minY + 2), withAttributes: secAxisAttrs)
                    botLbl.draw(at: CGPoint(x: rect.maxX + 6, y: rect.maxY - 14), withAttributes: secAxisAttrs)
                    if let secondaryLabel {
                        let sLbl = secondaryLabel as NSString
                        sLbl.draw(at: CGPoint(x: rect.maxX - sLbl.size(withAttributes: secAxisAttrs).width - 6, y: rect.minY + 6), withAttributes: secAxisAttrs)
                    }
                } else if let secondaryLabel {
                    let sLbl = secondaryLabel as NSString
                    let sAttrs: [NSAttributedString.Key: Any] = [
                        .font: NSFont.systemFont(ofSize: 10.0, weight: .semibold),
                        .foregroundColor: NSColor(red: secondaryRGB.0, green: secondaryRGB.1, blue: secondaryRGB.2, alpha: 1.0)
                    ]
                    sLbl.draw(at: CGPoint(x: rect.maxX - sLbl.size(withAttributes: sAttrs).width - 6, y: rect.minY + 6), withAttributes: sAttrs)
                }

                let xLblStr = profile.isEulerian
                    ? "y ∈ [0, λ]"
                    : (abs(xMax - 1.0) < 1e-6 ? "X ∈ [0, 1]" : String(format: "X ∈ [0, %.2g]", xMax))
                let xLbl = xLblStr as NSString
                xLbl.draw(at: CGPoint(x: rect.midX - 0.5 * xLbl.size(withAttributes: axisAttrs).width, y: rect.maxY + 19), withAttributes: axisAttrs)
                (primaryLabel as NSString).draw(at: CGPoint(x: 12, y: rect.midY - 6), withAttributes: axisAttrs)

                // Deformed bar strip(s) underneath
                let coordY = profile.coordY
                if let fYLo = coordY.filter(\.isFinite).min(), let fYHi = coordY.filter(\.isFinite).max() {
                    var yLoB = fYLo, yHiB = fYHi
                    let wFilm = profile.displacementW
                    var ySubArr: [Double]? = nil
                    if let wSub = profile.substrateW, wSub.count == xs.count {
                        let arr: [Double] = (0..<xs.count).map { i in
                            (wFilm.count == xs.count ? (coordY[i] - wFilm[i]) : xs[i]) + wSub[i]
                        }
                        if let sLo = arr.filter(\.isFinite).min(), let sHi = arr.filter(\.isFinite).max() {
                            yLoB = min(yLoB, sLo); yHiB = max(yHiB, sHi)
                        }
                        ySubArr = arr
                    }
                    let ySpanB = max(1e-6, yHiB - yLoB)

                    func fillDamageRGB(_ aRaw: Double) -> CGColor {
                        let a = min(1.0, max(0.0, aRaw))
                        if a < 0.5 {
                            let s = a / 0.5
                            return CGColor(red: 0.18 + 0.72 * s, green: 0.45 - 0.15 * s, blue: 0.78 - 0.58 * s, alpha: 1.0)
                        } else {
                            let s = (a - 0.5) / 0.5
                            return CGColor(red: 0.90 - 0.65 * s, green: 0.30 - 0.25 * s, blue: 0.20 - 0.15 * s, alpha: 1.0)
                        }
                    }

                    if let ySub = ySubArr {
                        let alphaArr = profile.alpha ?? Array(repeating: 0.0, count: xs.count)
                        let subScalar = profile.substratePlasticStrain ?? profile.substrateStrain ?? Array(repeating: 0.0, count: xs.count)
                        let isPlastic = profile.substratePlasticStrain != nil
                        let finSc = subScalar.filter(\.isFinite)
                        let scLo = isPlastic ? 0.0 : (finSc.min() ?? 0.0)
                        let scSpan = (finSc.max() ?? 0.0) - scLo
                        let barTopY = rect.maxY + 40
                        let barSubY = rect.maxY + 54
                        for i in 0..<(coordY.count - 1) where coordY[i].isFinite && coordY[i + 1].isFinite {
                            let x0 = rect.minX + CGFloat((coordY[i] - yLoB) / ySpanB) * rect.width
                            let x1 = rect.minX + CGFloat((coordY[i + 1] - yLoB) / ySpanB) * rect.width
                            cg.setFillColor(fillDamageRGB(0.5 * (alphaArr[i] + alphaArr[i + 1])))
                            cg.fill(CGRect(x: min(x0, x1), y: barTopY, width: max(1.0, abs(x1 - x0)), height: 10))
                        }
                        cg.setStrokeColor(CGColor(gray: 0.25, alpha: 0.7))
                        cg.stroke(CGRect(x: rect.minX, y: barTopY, width: rect.width, height: 10))
                        for i in 0..<(ySub.count - 1) where ySub[i].isFinite && ySub[i + 1].isFinite {
                            let x0 = rect.minX + CGFloat((ySub[i] - yLoB) / ySpanB) * rect.width
                            let x1 = rect.minX + CGFloat((ySub[i + 1] - yLoB) / ySpanB) * rect.width
                            let v = 0.5 * (subScalar[i] + subScalar[i + 1])
                            let t = scSpan > 1e-12 ? min(1.0, max(0.0, (v - scLo) / scSpan)) : (isPlastic ? 0.0 : 0.5)
                            let col = isPlastic
                                ? CGColor(red: 0.22 + 0.73 * t, green: 0.30 + 0.28 * t * (1.0 - t), blue: 0.38 - 0.32 * t, alpha: 1.0)
                                : CGColor(red: 0.12 + 0.80 * t, green: 0.45 - 0.18 * t, blue: 0.82 - 0.68 * t, alpha: 1.0)
                            cg.setFillColor(col)
                            cg.fill(CGRect(x: min(x0, x1), y: barSubY, width: max(1.0, abs(x1 - x0)), height: 10))
                        }
                        cg.setStrokeColor(CGColor(gray: 0.25, alpha: 0.7))
                        cg.stroke(CGRect(x: rect.minX, y: barSubY, width: rect.width, height: 10))
                    } else if let alphaArr = profile.alpha, alphaArr.count == xs.count {
                        let barY = rect.maxY + 44
                        for i in 0..<(coordY.count - 1) where coordY[i].isFinite && coordY[i + 1].isFinite {
                            let x0 = rect.minX + CGFloat((coordY[i] - yLoB) / ySpanB) * rect.width
                            let x1 = rect.minX + CGFloat((coordY[i + 1] - yLoB) / ySpanB) * rect.width
                            cg.setFillColor(fillDamageRGB(0.5 * (alphaArr[i] + alphaArr[i + 1])))
                            cg.fill(CGRect(x: min(x0, x1), y: barY, width: max(1.0, abs(x1 - x0)), height: 11))
                        }
                        cg.setStrokeColor(CGColor(gray: 0.25, alpha: 0.7))
                        cg.stroke(CGRect(x: rect.minX, y: barY, width: rect.width, height: 11))
                    } else if let fLoB = ys.filter(\.isFinite).min(), let fHiB = ys.filter(\.isFinite).max() {
                        let fSpanB = fHiB - fLoB
                        let barY = rect.maxY + 44
                        for i in 0..<(coordY.count - 1) where coordY[i].isFinite && coordY[i + 1].isFinite && ys[i].isFinite && ys[i + 1].isFinite {
                            let x0 = rect.minX + CGFloat((coordY[i] - yLoB) / ySpanB) * rect.width
                            let x1 = rect.minX + CGFloat((coordY[i + 1] - yLoB) / ySpanB) * rect.width
                            let t = fSpanB > 1e-12 ? min(1.0, max(0.0, (0.5 * (ys[i] + ys[i + 1]) - fLoB) / fSpanB)) : 0.5
                            cg.setFillColor(CGColor(red: 0.12 + 0.80 * t, green: 0.45 - 0.18 * t, blue: 0.82 - 0.68 * t, alpha: 1.0))
                            cg.fill(CGRect(x: min(x0, x1), y: barY, width: max(1.0, abs(x1 - x0)), height: 11))
                        }
                        cg.setStrokeColor(CGColor(gray: 0.25, alpha: 0.7))
                        cg.stroke(CGRect(x: rect.minX, y: barY, width: rect.width, height: 11))
                    }
                }
            }
        }

        NSGraphicsContext.restoreGraphicsState()
        cg.restoreGState()
    }

    // MARK: - 4. Stability / Growth-Rate Map Renderer (PDF + 3× PNG)

    nonisolated private static func renderStabilityMapFigure(
        cg: CGContext,
        pageSize: CGSize,
        map: PhaseFieldGrowthRateMap2D,
        rasterScale: CGFloat = 3.0
    ) {
        cg.saveGState()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)

        cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        cg.fill(CGRect(origin: .zero, size: pageSize))

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.black
        ]
        let subtitleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 9.5, weight: .regular),
            .foregroundColor: NSColor.darkGray
        ]
        let tickAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 9.0, weight: .regular),
            .foregroundColor: NSColor.darkGray
        ]
        let biTag = map.isBilayer ? (map.substrateYielded ? " · 5-DOF Bilayer (J₂ yielded)" : " · 5-DOF Bilayer") : ""
        let headerTitle = "Schur Growth Rate σ(q)" + biTag
        let headerSub = String(
            format: "ε̄_b=%.4g · ε̄_s=%@ · λ_g=%@ · max σ=%.3g",
            map.muThreshold,
            map.muUnilateral.isFinite ? String(format: "%.4g", map.muUnilateral) : "∞",
            map.hasFiniteWavelength ? String(format: "%.4g", map.lambdaGrowth) : "∞",
            map.maxGrowthRate
        )
        (headerTitle as NSString).draw(at: CGPoint(x: 56, y: 8), withAttributes: titleAttrs)
        (headerSub as NSString).draw(at: CGPoint(x: 56, y: 24), withAttributes: subtitleAttrs)

        let padL: CGFloat = 58, padR: CGFloat = 104, padT: CGFloat = 46, padB: CGFloat = 46
        let side = min(max(80, pageSize.width - padL - padR), max(80, pageSize.height - padT - padB))
        let plotRect = CGRect(
            x: padL + 0.5 * (max(80, pageSize.width - padL - padR) - side),
            y: padT + 0.5 * (max(80, pageSize.height - padT - padB) - side),
            width: side,
            height: side
        )

        let gN = max(2, map.gridN)
        let finiteSig = map.sigmaGrid.filter(\.isFinite)
        let sMinRaw = finiteSig.min() ?? -1.0
        let sMaxRaw = finiteSig.max() ?? 1.0
        let hasNeg = sMinRaw < -1e-29
        let hasPos = sMaxRaw > 1e-29
        let sMin = hasNeg ? sMinRaw : 0.0
        let sMax = hasPos ? sMaxRaw : 0.0
        let sNegSpan = max(1e-30, abs(sMin))
        let sPosSpan = max(1e-30, sMax)
        var pixels = [UInt8](repeating: 255, count: gN * gN * 4)
        for iy in 0..<gN {
            let outRow = gN - 1 - iy
            let srcRow = iy * gN
            for ix in 0..<gN {
                let s = map.sigmaGrid[srcRow + ix]
                let rgb: (UInt8, UInt8, UInt8)
                if !s.isFinite {
                    rgb = (225, 225, 230)
                } else {
                    // Zero-anchored mapping into .coolwarm (t = 0.5 strictly at sigma = 0)
                    let t: Float = (s >= 0.0)
                        ? Float(0.5 + 0.5 * min(1.0, max(0.0, s / sPosSpan)))
                        : Float(0.5 * (1.0 - min(1.0, max(0.0, abs(s) / sNegSpan))))
                    let c = MeshColormap.coolwarm.sample(t)
                    rgb = (
                        UInt8(max(0, min(255, Int((c.x * 255.0).rounded())))),
                        UInt8(max(0, min(255, Int((c.y * 255.0).rounded())))),
                        UInt8(max(0, min(255, Int((c.z * 255.0).rounded()))))
                    )
                }
                let o = (outRow * gN + ix) * 4
                pixels[o] = rgb.0; pixels[o + 1] = rgb.1; pixels[o + 2] = rgb.2; pixels[o + 3] = 255
            }
        }
        let cfData = Data(pixels) as CFData
        if let provider = CGDataProvider(data: cfData),
           let cgImg = CGImage(
               width: gN, height: gN, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: gN * 4,
               space: CGColorSpaceCreateDeviceRGB(),
               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
           ) {
            cg.saveGState()
            cg.translateBy(x: 0, y: plotRect.minY + plotRect.maxY)
            cg.scaleBy(x: 1, y: -1)
            cg.draw(cgImg, in: plotRect)
            cg.restoreGState()
        }

        // Unstable contour outline & fastest-growing spots / isotropic peak ring
        cg.saveGState()
        cg.clip(to: plotRect)
        if !map.isOriented && map.hasFiniteWavelength && map.qGrowth > 1e-9 && map.qMax > 1e-9 {
            let rx = CGFloat(map.qGrowth / (2.0 * map.qMax)) * plotRect.width
            let ry = CGFloat(map.qGrowth / (2.0 * map.qMax)) * plotRect.height
            cg.setStrokeColor(CGColor(red: 0.95, green: 0.80, blue: 0.10, alpha: 0.92))
            cg.setLineWidth(1.4)
            cg.setLineDash(phase: 0, lengths: [4.0, 3.0])
            cg.strokeEllipse(in: CGRect(x: plotRect.midX - rx, y: plotRect.midY - ry, width: 2.0 * rx, height: 2.0 * ry))
            cg.setLineDash(phase: 0, lengths: [])
        }
        cg.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 0.95))
        cg.setStrokeColor(CGColor(gray: 1.0, alpha: 0.95))
        cg.setLineWidth(1.2)
        for sp in map.peakSpots {
            let fx = CGFloat((sp.qx + map.qMax) / max(1e-12, 2.0 * map.qMax))
            let fy = CGFloat((sp.qy + map.qMax) / max(1e-12, 2.0 * map.qMax))
            let px = plotRect.minX + fx * plotRect.width
            let py = plotRect.maxY - fy * plotRect.height
            let r = CGRect(x: px - 4.0, y: py - 4.0, width: 8.0, height: 8.0)
            cg.fillEllipse(in: r)
            cg.strokeEllipse(in: r)
        }
        cg.restoreGState()

        cg.setStrokeColor(CGColor(gray: 0.25, alpha: 0.85))
        cg.setLineWidth(1.0)
        cg.stroke(plotRect)

        for (frac, val) in [(0.0, -map.qMax), (0.5, 0.0), (1.0, map.qMax)] {
            let s = DiagramRenderer.formatTick(val) as NSString
            let sz = s.size(withAttributes: tickAttrs)
            s.draw(at: CGPoint(x: plotRect.minX + CGFloat(frac) * plotRect.width - 0.5 * sz.width, y: plotRect.maxY + 5), withAttributes: tickAttrs)
            s.draw(at: CGPoint(x: plotRect.minX - sz.width - 7, y: plotRect.maxY - CGFloat(frac) * plotRect.height - 0.5 * sz.height), withAttributes: tickAttrs)
        }
        ("qₓ" as NSString).draw(at: CGPoint(x: plotRect.midX - 6, y: plotRect.maxY + 21), withAttributes: tickAttrs)
        ("qᵧ" as NSString).draw(at: CGPoint(x: 12, y: plotRect.midY - 6), withAttributes: tickAttrs)

        let barRect = CGRect(x: plotRect.maxX + 16, y: plotRect.minY + 14, width: 76, height: max(40, plotRect.height - 20))
        let barTRange: ClosedRange<Float> = (hasNeg && hasPos) ? (0.0...1.0) : (hasNeg ? (0.0...0.5) : (0.5...1.0))
        let barMid: Double? = (hasNeg && hasPos) ? 0.0 : nil
        drawVerticalColorbar(cg: cg, barRect: barRect, colormap: .coolwarm, label: "σ(q)", vmin: sMin, vmax: sMax, midValue: barMid, tRange: barTRange, textColor: .black)

        _ = rasterScale
        NSGraphicsContext.restoreGraphicsState()
        cg.restoreGState()
    }

    // MARK: - 5. Active Spatial Figure / Stability Map / Inner CSV Exports

    public static func exportActiveSpatialPDF(vm: StudioViewModel) {
        guard !vm.isSolving, let resolved = vm.resolvedActiveSpatialSnapshot() else { return }
        switch resolved.snapshot {
        case .field2D(let snap):
            let app = resolvedExportFieldAppearance(for: vm.activeModel, snapshot: snap, mode: vm.field2DDisplayMode, colormap: vm.field2DColormap)
            let pageSize = CGSize(width: 720, height: 520)
            let title = "\(resolved.titleTag) · \(app.0.rawValue)"
            let data = makePDFData(pageSize: pageSize) { cg in
                renderField2DFigure(
                    cg: cg, pageSize: pageSize, snapshot: snap, title: title,
                    mode: app.0, colormap: app.1,
                    showWireframe: vm.field2DShowWireframe,
                    showGrainBoundaries: vm.field2DShowGrainBoundaries,
                    showCrackOverlay: vm.field2DShowCrackOverlay,
                    showQuiver: vm.field2DShowQuiver,
                    deformScale: Float(vm.field2DDeformScale)
                )
            }
            saveDataWithPanel(data: data, defaultName: "VarCont_Field2D.pdf", contentType: .pdf, vm: vm, successLabel: "2D field PDF")
        case .profile1D(let profile):
            let pageSize = CGSize(width: 680, height: 420)
            let lbl = vm.activeModel?.fieldLabel ?? "ε"
            let spin = vm.activeModel?.spinodalInterval1D
            let data = makePDFData(pageSize: pageSize) { cg in
                renderProfile1DFigure(cg: cg, pageSize: pageSize, profile: profile, spinodal: spin, showStretchF: vm.showStretchFInProfile, fieldLabel: lbl, title: resolved.titleTag, pf1DDisplayMode: vm.pf1DProfileDisplayMode)
            }
            saveDataWithPanel(data: data, defaultName: "VarCont_Profile1D.pdf", contentType: .pdf, vm: vm, successLabel: "1D profile PDF")
        }
    }

    public static func exportActiveSpatialPNG(vm: StudioViewModel, scale: CGFloat = 3.0) {
        guard !vm.isSolving, let resolved = vm.resolvedActiveSpatialSnapshot() else { return }
        switch resolved.snapshot {
        case .field2D(let snap):
            let app = resolvedExportFieldAppearance(for: vm.activeModel, snapshot: snap, mode: vm.field2DDisplayMode, colormap: vm.field2DColormap)
            let pageSize = CGSize(width: 720, height: 520)
            let title = "\(resolved.titleTag) · \(app.0.rawValue)"
            let data = makePNGData(pageSize: pageSize, scale: scale) { cg in
                renderField2DFigure(
                    cg: cg, pageSize: pageSize, snapshot: snap, title: title,
                    mode: app.0, colormap: app.1,
                    showWireframe: vm.field2DShowWireframe,
                    showGrainBoundaries: vm.field2DShowGrainBoundaries,
                    showCrackOverlay: vm.field2DShowCrackOverlay,
                    showQuiver: vm.field2DShowQuiver,
                    deformScale: Float(vm.field2DDeformScale), rasterScale: scale
                )
            }
            saveDataWithPanel(data: data, defaultName: "VarCont_Field2D.png", contentType: .png, vm: vm, successLabel: "3× 2D field PNG")
        case .profile1D(let profile):
            let pageSize = CGSize(width: 680, height: 420)
            let lbl = vm.activeModel?.fieldLabel ?? "ε"
            let spin = vm.activeModel?.spinodalInterval1D
            let data = makePNGData(pageSize: pageSize, scale: scale) { cg in
                renderProfile1DFigure(cg: cg, pageSize: pageSize, profile: profile, spinodal: spin, showStretchF: vm.showStretchFInProfile, fieldLabel: lbl, title: resolved.titleTag, pf1DDisplayMode: vm.pf1DProfileDisplayMode)
            }
            saveDataWithPanel(data: data, defaultName: "VarCont_Profile1D.png", contentType: .png, vm: vm, successLabel: "3× 1D profile PNG")
        }
    }

    public static func exportActiveSpatialCSV(vm: StudioViewModel) {
        guard !vm.isSolving, let resolved = vm.resolvedActiveSpatialSnapshot() else { return }
        switch resolved.snapshot {
        case .field2D(let snap):
            let csv = BranchExporter.exportFieldSnapshot2DCSV(snapshot: snap, deformScale: vm.field2DDeformScale)
            saveTextWithPanel(text: csv, defaultName: "VarCont_Field2D.csv", contentType: .commaSeparatedText, vm: vm, successLabel: "2D field Autoplot CSV")
        case .profile1D(let profile):
            let csv = BranchExporter.exportProfile1DCSV(profile: profile)
            saveTextWithPanel(text: csv, defaultName: "VarCont_Profile1D.csv", contentType: .commaSeparatedText, vm: vm, successLabel: "1D profile Autoplot CSV")
        }
    }

    public static func exportStabilityMapPDF(vm: StudioViewModel) {
        guard !vm.isSolving, let map = vm.pfStabilityMap, map.isValid else { return }
        let pageSize = CGSize(width: 620, height: 540)
        let data = makePDFData(pageSize: pageSize) { cg in
            renderStabilityMapFigure(cg: cg, pageSize: pageSize, map: map)
        }
        saveDataWithPanel(data: data, defaultName: "VarCont_StabilityMap.pdf", contentType: .pdf, vm: vm, successLabel: "stability map PDF")
    }

    public static func exportStabilityMapPNG(vm: StudioViewModel, scale: CGFloat = 3.0) {
        guard !vm.isSolving, let map = vm.pfStabilityMap, map.isValid else { return }
        let pageSize = CGSize(width: 620, height: 540)
        let data = makePNGData(pageSize: pageSize, scale: scale) { cg in
            renderStabilityMapFigure(cg: cg, pageSize: pageSize, map: map, rasterScale: scale)
        }
        saveDataWithPanel(data: data, defaultName: "VarCont_StabilityMap.png", contentType: .png, vm: vm, successLabel: "3× stability map PNG")
    }

    public static func exportStabilityMapCSV(vm: StudioViewModel) {
        guard !vm.isSolving else { return }
        if vm.isPhaseField2DMode, let map = vm.pfStabilityMap, map.isValid {
            let csv = BranchExporter.exportPhaseFieldStabilityMapCSV(map: map)
            saveTextWithPanel(text: csv, defaultName: "VarCont_StabilityMap.csv", contentType: .commaSeparatedText, vm: vm, successLabel: "stability map CSV")
        } else if vm.is2DMode, let sp = vm.spinodalMap2D {
            let csv = BranchExporter.exportSpinodalMap2DCSV(gridN: sp.gridN, gMin: sp.gMin, gMax: sp.gMax, minEllipticity: sp.minEllipticity)
            saveTextWithPanel(text: csv, defaultName: "VarCont_SpinodalMap.csv", contentType: .commaSeparatedText, vm: vm, successLabel: "spinodal map CSV")
        }
    }

    public static func exportCSV(vm: StudioViewModel) {
        guard !vm.isSolving, vm.hasExportableData else { return }
        let snap = ExportSnapshot(vm: vm)
        let csv = BranchExporter.exportCSV(tree: snap.tree, ne: snap.ne, includeTrivial: true, includeBuckling: snap.isBuckling)
        saveTextWithPanel(text: csv, defaultName: "VarCont_Branches.csv", contentType: .commaSeparatedText, vm: vm, successLabel: "Autoplot CSV")
    }

    public static func exportInnerMinimizationCSV(vm: StudioViewModel) {
        guard !vm.isSolving, !vm.innerRecords.isEmpty else { return }
        let csv = BranchExporter.exportInnerMinimizationCSV(records: vm.innerRecords)
        saveTextWithPanel(text: csv, defaultName: "VarCont_InnerMinimization.csv", contentType: .commaSeparatedText, vm: vm, successLabel: "inner minimization CSV")
    }

    public static func exportLBFGSConvergenceCSV(vm: StudioViewModel) {
        guard !vm.isSolving, vm.hasLBFGSConvergenceData else { return }
        let snap = ExportSnapshot(vm: vm)
        let rawTol = vm.lastSolvedConfig?.pfLBFGSGradTol ?? vm.pfLBFGSGradTol
        let solvedGradTol = max(1e-9, min(1e-2, rawTol.isFinite ? rawTol : 1e-5))
        let csv = BranchExporter.exportLBFGSConvergenceCSV(tree: snap.tree, gradTol: solvedGradTol, alTol: 1e-5)
        saveTextWithPanel(text: csv, defaultName: "lbfgs_convergence.csv", contentType: .commaSeparatedText, vm: vm, successLabel: "L-BFGS convergence CSV")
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

    public static func exportParametersJSON(vm: StudioViewModel) {
        guard !vm.isSolving else { return }
        let receipt = vm.makeSimulationParametersReceipt()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "VarCont_Parameters.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(receipt)
            try data.write(to: url, options: .atomic)
            vm.statusText = "Exported simulation parameters JSON to \(url.lastPathComponent)"
        } catch {
            vm.statusText = "Parameters JSON export failed: \(error.localizedDescription)"
        }
    }

    public static func copyLaTeXToClipboard(vm: StudioViewModel) {
        guard !vm.isSolving, !vm.tree.branches.isEmpty else { return }
        let sym: String
        switch vm.activeFormulation {
        case .lagrangian, .phaseField2D, .phaseField1D:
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

    // MARK: - 6. Unified Chronological Animation Timeline & MP4 Movie Exporters

    private struct ResolvedAnimationFrame: Sendable {
        let kindLabel: String     // "load_step" or "inner_iter"
        let isInner: Bool
        let loadStep: Int
        let innerIter: Int?
        let mu: Double
        let wFree: [Double]
        let plotPoint: BranchPoint
        let gradNorm: Double?
        let titleHeader: String
        let repeatTicks: Int
    }

    private struct ExportRenderSettings: Sendable {
        let activeNe: Int
        let field2DMode: Field2DDisplayMode
        let field2DColormap: MeshColormap
        let showWireframe: Bool
        let showGrainBoundaries: Bool
        let showCrackOverlay: Bool
        let showQuiver: Bool
        let deformScale: Double
        let showStretchF: Bool
        let fieldLabel: String
        let spinodal1D: (Double, Double)?
        let paramLabel: String
        let pf1DDisplayMode: Profile1DDisplayMode
    }

    nonisolated private static func csvEscape(_ raw: String) -> String {
        if raw.contains(",") || raw.contains("\"") || raw.contains("\n") || raw.contains("\r") {
            return "\"" + raw.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return raw
    }

    nonisolated private static func buildAnimationFrames(
        branch: Branch?,
        innerFrames: [InnerMinimizationFrame],
        model: any VariationalModel,
        paramLabel: String,
        includeInner: Bool,
        innerOnly: Bool,
        evaluateInnerPlotMeasures: Bool
    ) -> [ResolvedAnimationFrame] {
        let pfModel = model as? PhaseFieldFracture2DModel
        let bilayerModel = model as? BilayerFracture2DModel
        let buckModel = model as? BucklingFracture2DModel
        let pf1DModel = model as? PhaseField1DModel
        let m1DModel = model as? any VariationalModel1D
        let nDOFs = model.nFreeDOFs

        @inline(__always) func makeInnerPlotPoint(_ fr: InnerMinimizationFrame) -> BranchPoint {
            if evaluateInnerPlotMeasures, let pfModel, fr.zFree.count == nDOFs {
                let g = pfModel.evalEnergyAndGradient(zFree: fr.zFree, mu: fr.mu)
                if g.valid {
                    let effEnergy = pfModel.usesPlasticSubstrateHistory ? fr.energy : g.energy
                    var ex = pfModel.stateExtra(from: g, zFree: fr.zFree, mu: fr.mu)
                    if pfModel.usesPlasticSubstrateHistory { ex.dE = effEnergy - ex.eHom }
                    ex.solverGradNorm = fr.gradNorm
                    return BranchPoint(
                        mu: fr.mu,
                        w: [],
                        energy: effEnergy,
                        force: g.force,
                        ampS: ex.normL2,
                        kappaRaw: .nan,
                        kappaH1: .nan,
                        nNeg: -1,
                        tMu: 1.0,
                        isFold: false,
                        extra: ex,
                        substrateSlip: fr.substrateSlip
                    )
                }
            } else if evaluateInnerPlotMeasures, let bilayerModel, fr.zFree.count == nDOFs {
                let g = bilayerModel.evalEnergyAndGradient(zFree: fr.zFree, mu: fr.mu)
                if g.valid {
                    let effEnergy = fr.energy
                    var ex = bilayerModel.stateExtra(from: g, zFree: fr.zFree, mu: fr.mu)
                    ex.dE = effEnergy - ex.eHom
                    ex.solverGradNorm = fr.gradNorm
                    return BranchPoint(
                        mu: fr.mu,
                        w: [],
                        energy: effEnergy,
                        force: g.force,
                        ampS: ex.normL2,
                        kappaRaw: .nan,
                        kappaH1: .nan,
                        nNeg: -1,
                        tMu: 1.0,
                        isFold: false,
                        extra: ex,
                        substrateSlip: fr.substrateSlip,
                        substratePlasticStrain: fr.substratePlasticStrain,
                        substrateVonMises: fr.substrateVonMises
                    )
                }
            } else if evaluateInnerPlotMeasures, let buckModel, fr.zFree.count == nDOFs {
                let g = buckModel.evalEnergyAndGradient(zFree: fr.zFree, mu: fr.mu)
                if g.valid {
                    let effEnergy = buckModel.usesPlasticHistory ? fr.energy : g.energy
                    var ex = buckModel.stateExtra(from: g, zFree: fr.zFree, mu: fr.mu)
                    if buckModel.usesPlasticHistory { ex.dE = effEnergy - ex.eHom }
                    ex.solverGradNorm = fr.gradNorm
                    return BranchPoint(
                        mu: fr.mu,
                        w: [],
                        energy: effEnergy,
                        force: g.force,
                        ampS: ex.normL2,
                        kappaRaw: .nan,
                        kappaH1: .nan,
                        nNeg: -1,
                        tMu: 1.0,
                        isFold: false,
                        extra: ex,
                        substrateSlip: fr.substrateSlip,
                        substratePlasticStrain: fr.substratePlasticStrain,
                        substrateVonMises: fr.substrateVonMises
                    )
                }
            } else if evaluateInnerPlotMeasures, let pf1DModel, fr.zFree.count == nDOFs {
                let g = pf1DModel.evalEnergyAndGradient(zFree: fr.zFree, mu: fr.mu)
                if g.valid {
                    let effEnergy = pf1DModel.usesPlasticHistory ? fr.energy : g.energy
                    var ex = pf1DModel.stateExtra(from: g, zFree: fr.zFree, mu: fr.mu)
                    if pf1DModel.usesPlasticHistory { ex.dE = effEnergy - ex.eHom }
                    ex.solverGradNorm = fr.gradNorm
                    return BranchPoint(
                        mu: fr.mu,
                        w: [],
                        energy: effEnergy,
                        force: g.force,
                        ampS: ex.normL2,
                        kappaRaw: .nan,
                        kappaH1: .nan,
                        nNeg: -1,
                        tMu: 1.0,
                        isFold: false,
                        extra: ex,
                        substrateSlip: fr.substrateSlip,
                        substratePlasticStrain: fr.substratePlasticStrain
                    )
                }
            } else if evaluateInnerPlotMeasures, let m1DModel, fr.zFree.count == nDOFs {
                let st = m1DModel.evalState(wFree: fr.zFree, mu: fr.mu, needJac: false)
                if st.valid {
                    var ex = st.extra
                    ex.solverGradNorm = fr.gradNorm
                    return BranchPoint(
                        mu: fr.mu,
                        w: [],
                        energy: st.energy,
                        force: st.force,
                        ampS: m1DModel.normS(fr.zFree),
                        kappaRaw: .nan,
                        kappaH1: .nan,
                        nNeg: -1,
                        tMu: 1.0,
                        isFold: false,
                        extra: ex
                    )
                }
            }
            let exFallback = StateExtra(
                eHom: pfModel?.homogeneousEnergy(mu: fr.mu)
                    ?? bilayerModel?.homogeneousEnergy(mu: fr.mu)
                    ?? pf1DModel?.homogeneousEnergy(mu: fr.mu)
                    ?? m1DModel.map { $0.evalState(wFree: $0.homogeneousState(mu: fr.mu), mu: fr.mu, needJac: false).energy }
                    ?? 0.0,
                dE: .nan,
                maxField: fr.maxAlpha,
                minField: 0.0,
                phiL1: fr.meanAlpha,
                normL2: 0.0,
                fieldLeft: 0.0,
                fieldRight: 0.0,
                fieldMid: 0.0,
                lam: 1.0,
                p: fr.mu,
                deviceForceP: .nan,
                betaS: .nan,
                nuS: .nan,
                transverseNormL2: 0.0,
                maxDamage: fr.maxAlpha,
                crackLength: .nan,
                elasticEnergy: .nan,
                fractureEnergy: .nan,
                solverGradNorm: fr.gradNorm
            )
            return BranchPoint(
                mu: fr.mu,
                w: [],
                energy: fr.energy,
                force: .nan,
                ampS: 0.0,
                kappaRaw: .nan,
                kappaH1: .nan,
                nNeg: -1,
                tMu: 1.0,
                isFold: false,
                extra: exFallback,
                substrateSlip: fr.substrateSlip,
                substratePlasticStrain: fr.substratePlasticStrain,
                substrateVonMises: fr.substrateVonMises
            )
        }

        if innerOnly {
            var out: [ResolvedAnimationFrame] = []
            out.reserveCapacity(innerFrames.count)
            for fr in innerFrames where fr.zFree.count == nDOFs {
                let title = String(
                    format: "Inner · step %d · %@=%.4g · iter %d · E=%.5g · ‖g‖=%.2e",
                    fr.loadStep, paramLabel, fr.mu, fr.innerIter, fr.energy, fr.gradNorm
                )
                out.append(ResolvedAnimationFrame(
                    kindLabel: "inner_iter",
                    isInner: true,
                    loadStep: fr.loadStep,
                    innerIter: fr.innerIter,
                    mu: fr.mu,
                    wFree: fr.zFree,
                    plotPoint: makeInnerPlotPoint(fr),
                    gradNorm: fr.gradNorm,
                    titleHeader: title,
                    repeatTicks: 1
                ))
            }
            return out
        }

        let brPoints = branch?.points ?? []
        let brLabel = branch?.label ?? "Evolution"
        let hasInner = includeInner && !innerFrames.isEmpty

        if !hasInner {
            var out: [ResolvedAnimationFrame] = []
            out.reserveCapacity(brPoints.count)
            for (idx, pt) in brPoints.enumerated() {
                let wUse: [Double] = (pt.w.count == nDOFs) ? pt.w : (pt.w.isEmpty ? model.homogeneousState(mu: pt.mu) : [])
                guard wUse.count == nDOFs else { continue }
                let title = String(
                    format: "%@ · step %d/%d · %@=%.4g · E=%.5g · %@=%.4g",
                    brLabel, idx, max(0, brPoints.count - 1), paramLabel, pt.mu, pt.energy, model.forceLabel, pt.extra.deviceForceP
                )
                out.append(ResolvedAnimationFrame(
                    kindLabel: "load_step",
                    isInner: false,
                    loadStep: idx,
                    innerIter: nil,
                    mu: pt.mu,
                    wFree: wUse,
                    plotPoint: pt,
                    gradNorm: nil,
                    titleHeader: title,
                    repeatTicks: 1
                ))
            }
            return out
        }

        var grouped: [Int: [InnerMinimizationFrame]] = [:]
        var trailing: [InnerMinimizationFrame] = []
        for fr in innerFrames where fr.zFree.count == nDOFs {
            if fr.loadStep >= 0 && fr.loadStep < brPoints.count {
                grouped[fr.loadStep, default: []].append(fr)
            } else {
                trailing.append(fr)
            }
        }

        var out: [ResolvedAnimationFrame] = []
        out.reserveCapacity(brPoints.count + innerFrames.count)
        for (idx, pt) in brPoints.enumerated() {
            if let list = grouped[idx] {
                for (pos, fr) in list.enumerated() {
                    if pos == list.count - 1, pt.w.count == nDOFs {
                        var maxDiff = 0.0
                        for k in 0..<nDOFs {
                            let d = abs(pt.w[k] - fr.zFree[k])
                            if d > maxDiff { maxDiff = d }
                            if maxDiff > 1e-10 { break }
                        }
                        if maxDiff <= 1e-10 { continue }
                    }
                    let title = String(
                        format: "%@ · step %d · inner %d · %@=%.4g · ‖g‖=%.2e",
                        brLabel, idx, fr.innerIter, paramLabel, fr.mu, fr.gradNorm
                    )
                    out.append(ResolvedAnimationFrame(
                        kindLabel: "inner_iter",
                        isInner: true,
                        loadStep: idx,
                        innerIter: fr.innerIter,
                        mu: fr.mu,
                        wFree: fr.zFree,
                        plotPoint: makeInnerPlotPoint(fr),
                        gradNorm: fr.gradNorm,
                        titleHeader: title,
                        repeatTicks: 1
                    ))
                }
            }
            let wUse: [Double] = (pt.w.count == nDOFs) ? pt.w : (pt.w.isEmpty ? model.homogeneousState(mu: pt.mu) : [])
            if wUse.count == nDOFs {
                let title = String(
                    format: "%@ · converged step %d/%d · %@=%.4g · %@=%.4g",
                    brLabel, idx, max(0, brPoints.count - 1), paramLabel, pt.mu, model.forceLabel, pt.extra.deviceForceP
                )
                out.append(ResolvedAnimationFrame(
                    kindLabel: "load_step",
                    isInner: false,
                    loadStep: idx,
                    innerIter: nil,
                    mu: pt.mu,
                    wFree: wUse,
                    plotPoint: pt,
                    gradNorm: nil,
                    titleHeader: title,
                    repeatTicks: 3
                ))
            }
        }

        for fr in trailing {
            let title = String(
                format: "Inner · step %d · iter %d · %@=%.4g · ‖g‖=%.2e",
                fr.loadStep, fr.innerIter, paramLabel, fr.mu, fr.gradNorm
            )
            out.append(ResolvedAnimationFrame(
                kindLabel: "inner_iter",
                isInner: true,
                loadStep: fr.loadStep,
                innerIter: fr.innerIter,
                mu: fr.mu,
                wFree: fr.zFree,
                plotPoint: makeInnerPlotPoint(fr),
                gradNorm: fr.gradNorm,
                titleHeader: title,
                repeatTicks: 1
            ))
        }
        return out
    }

    nonisolated private static func resolveSpatialSnapshot(
        model: any VariationalModel,
        wFree: [Double],
        mu: Double,
        substrateSlip: [Float]? = nil,
        substratePlasticStrain: [Float]? = nil,
        substrateVonMises: [Float]? = nil,
        escapeEigenmode: [Float]? = nil
    ) -> SpatialSnapshot {
        if let pf = model as? any PhaseField2DInspectable {
            var snap2D = pf.fieldSnapshot2D(
                zFree: wFree,
                mu: mu,
                nodalSubstrateSlip: substrateSlip,
                nodalSubstratePlasticStrain: substratePlasticStrain,
                nodalSubstrateVonMises: substrateVonMises
            )
            if let esc = escapeEigenmode {
                snap2D = snap2D.withEscapeEigenmode(pf.extractAlphaDisplayGrid(esc.map(Double.init)))
            }
            return .field2D(snap2D)
        } else if let pf1D = model as? PhaseField1DModel {
            return .profile1D(pf1D.nodalProfile(
                wFree: wFree,
                mu: mu,
                nodalSlip: substrateSlip,
                nodalSubPlastic: substratePlasticStrain
            ))
        }
        return model.spatialSnapshot(wFree: wFree, mu: mu)
    }

    nonisolated private static func resolvePrecomputedGeometry(
        firstFrame: ResolvedAnimationFrame?,
        model: any VariationalModel,
        mode: Field2DDisplayMode
    ) -> MeshGeometry? {
        guard let firstFrame else { return nil }
        if case .field2D(let f2d) = resolveSpatialSnapshot(
            model: model,
            wFree: firstFrame.wFree,
            mu: firstFrame.mu,
            substrateSlip: firstFrame.plotPoint.substrateSlip,
            substratePlasticStrain: firstFrame.plotPoint.substratePlasticStrain,
            substrateVonMises: firstFrame.plotPoint.substrateVonMises,
            escapeEigenmode: firstFrame.plotPoint.escapeEigenmode
        ) {
            let disp = Field2DMeshBuilder.displaySnapshot(for: f2d, mode: mode)
            let outlineSrc: FieldSnapshot2D? = (disp.meshGeometryTag != f2d.meshGeometryTag) ? f2d : nil
            return Field2DMeshBuilder.buildGeometry(for: disp, filmOutlineSource: outlineSrc)
        }
        return nil
    }

    nonisolated private static func resolveCompositeTopPanels(for snap: ExportSnapshot) -> (PanelConfig, PanelConfig) {
        let p0 = snap.panels.first ?? PanelConfig(id: 0, xMeasure: .mu, yMeasure: .force)
        if snap.layoutMode != .single && snap.panels.count > 1 &&
            (snap.panels[1].xMeasure != p0.xMeasure || snap.panels[1].yMeasure != p0.yMeasure) {
            return (p0, snap.panels[1])
        }
        let altY: BifurcationMeasure
        if snap.formulation == .phaseField2D || snap.formulation == .phaseField1D {
            altY = (p0.yMeasure == .maxDamage) ? .force : .maxDamage
        } else {
            altY = (p0.yMeasure == .force) ? .deltaEnergy : .force
        }
        let p1 = PanelConfig(id: 99, xMeasure: p0.xMeasure, yMeasure: altY, xZoom: p0.xZoom, yZoom: nil)
        return (p0, p1)
    }

    nonisolated private static func renderCompositeAnimationFrame(
        cg: CGContext,
        pageSize: CGSize,
        frame: ResolvedAnimationFrame,
        snap: ExportSnapshot,
        model: any VariationalModel,
        settings: ExportRenderSettings,
        precomputedGeometry: MeshGeometry?,
        rasterScale: CGFloat = 2.0
    ) {
        let printStyle = DiagramStyle(isDark: false, forPrint: true)
        cg.setFillColor(printStyle.background)
        cg.fill(CGRect(origin: .zero, size: pageSize))

        // Top row: 2 side-by-side bifurcation panels with synchronized cursor tracking load + inner descent
        let topH: CGFloat = min(306, pageSize.height * 0.375)
        let margin: CGFloat = 12
        let gap: CGFloat = 10
        let cellW = max(120, (pageSize.width - 2 * margin - gap) * 0.5)
        let cellH = max(120, topH - 16)
        let cellSize = CGSize(width: cellW, height: cellH)
        let (pA, pB) = resolveCompositeTopPanels(for: snap)

        for (idx, panel) in [pA, pB].enumerated() {
            let origin = CGPoint(x: margin + CGFloat(idx) * (cellW + gap), y: 8)
            let input = DiagramRenderInput(
                tree: snap.tree,
                ne: snap.ne,
                formulation: snap.formulation,
                paramLabel: snap.paramLabel,
                panel: panel,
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
            DiagramRenderer.draw(in: cg, size: cellSize, input: input, style: printStyle)

            let bounds = DiagramRenderer.computeBounds(size: cellSize, input: input)
            let vx = panel.xMeasure.value(for: frame.plotPoint, ne: snap.ne)
            let vy = panel.yMeasure.value(for: frame.plotPoint, ne: snap.ne)
            if vx.isFinite && vy.isFinite {
                let rawScreen = bounds.toScreen(x: vx, y: vy)
                let clampedX = min(bounds.plotRect.maxX - 1, max(bounds.plotRect.minX + 1, rawScreen.x))
                let clampedY = min(bounds.plotRect.maxY - 2, max(bounds.plotRect.minY + 2, rawScreen.y))

                cg.saveGState()
                cg.clip(to: bounds.plotRect)
                cg.setStrokeColor(
                    frame.isInner
                        ? CGColor(red: 0.92, green: 0.45, blue: 0.08, alpha: 0.65)
                        : CGColor(red: 0.05, green: 0.45, blue: 0.78, alpha: 0.55)
                )
                cg.setLineWidth(1.1)
                cg.setLineDash(phase: 0, lengths: [4, 3])
                cg.move(to: CGPoint(x: clampedX, y: bounds.plotRect.minY))
                cg.addLine(to: CGPoint(x: clampedX, y: bounds.plotRect.maxY))
                cg.strokePath()
                cg.setLineDash(phase: 0, lengths: [])

                let r: CGFloat = frame.isInner ? 4.2 : 4.8
                let dotRect = CGRect(x: clampedX - r, y: clampedY - r, width: 2 * r, height: 2 * r)
                cg.setFillColor(
                    frame.isInner
                        ? CGColor(red: 0.95, green: 0.48, blue: 0.08, alpha: 1.0)
                        : CGColor(red: 0.05, green: 0.45, blue: 0.78, alpha: 1.0)
                )
                cg.fillEllipse(in: dotRect)
                cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
                cg.setLineWidth(1.5)
                cg.strokeEllipse(in: dotRect)
                cg.restoreGState()
            }
            cg.restoreGState()
        }

        // Subtle divider between bifurcation curves and spatial state
        cg.saveGState()
        cg.setStrokeColor(CGColor(gray: 0.84, alpha: 1.0))
        cg.setLineWidth(1.0)
        cg.move(to: CGPoint(x: 16, y: topH + 2))
        cg.addLine(to: CGPoint(x: pageSize.width - 16, y: topH + 2))
        cg.strokePath()
        cg.restoreGState()

        let bottomRect = CGRect(
            x: 0,
            y: topH + 6,
            width: pageSize.width,
            height: max(120, pageSize.height - topH - 6)
        )
        switch resolveSpatialSnapshot(
            model: model,
            wFree: frame.wFree,
            mu: frame.mu,
            substrateSlip: frame.plotPoint.substrateSlip,
            substratePlasticStrain: frame.plotPoint.substratePlasticStrain,
            substrateVonMises: frame.plotPoint.substrateVonMises,
            escapeEigenmode: frame.plotPoint.escapeEigenmode
        ) {
        case .field2D(let f2d):
            renderField2DFigure(
                cg: cg,
                pageSize: pageSize,
                targetRect: bottomRect,
                snapshot: f2d,
                precomputedGeometry: precomputedGeometry,
                title: "\(frame.titleHeader) · \(settings.field2DMode.shortLabel(for: f2d))",
                mode: settings.field2DMode,
                colormap: settings.field2DColormap,
                showWireframe: settings.showWireframe,
                showGrainBoundaries: settings.showGrainBoundaries,
                showCrackOverlay: settings.showCrackOverlay,
                showQuiver: settings.showQuiver,
                deformScale: Float(settings.deformScale),
                rasterScale: rasterScale
            )
        case .profile1D(let prof):
            renderProfile1DFigure(
                cg: cg,
                pageSize: pageSize,
                targetRect: bottomRect,
                profile: prof,
                spinodal: settings.spinodal1D,
                showStretchF: settings.showStretchF,
                fieldLabel: settings.fieldLabel,
                title: frame.titleHeader,
                pf1DDisplayMode: settings.pf1DDisplayMode
            )
        }
    }

    nonisolated private static func writeSingleCurveFigurePair(
        dir: URL,
        stem: String,
        xMeasure: BifurcationMeasure,
        yMeasure: BifurcationMeasure,
        snap: ExportSnapshot
    ) throws {
        let singleSnap = ExportSnapshot(
            tree: snap.tree,
            ne: snap.ne,
            formulation: snap.formulation,
            paramLabel: snap.paramLabel,
            layoutMode: .single,
            panels: [PanelConfig(id: 0, xMeasure: xMeasure, yMeasure: yMeasure, xZoom: nil, yZoom: nil)],
            hiddenBranchIDs: snap.hiddenBranchIDs,
            showTrivialBranch: snap.showTrivialBranch,
            showFolds: snap.showFolds,
            showMaxwells: snap.showMaxwells,
            showTrivialBPs: snap.showTrivialBPs,
            showSecondaryBPs: snap.showSecondaryBPs,
            showLegend: snap.showLegend,
            colorByDepth: snap.colorByDepth
        )
        let pageSize = CGSize(width: 680, height: 460)
        if let pdf = makePDFData(pageSize: pageSize, drawFlipped: {
            renderGridIntoContext(cg: $0, pageSize: pageSize, cols: 1, rows: 1, snap: singleSnap)
        }) {
            try pdf.write(to: dir.appendingPathComponent("\(stem).pdf"), options: .atomic)
        }
        if let png = makePNGData(pageSize: pageSize, scale: 3.0, drawFlipped: {
            renderGridIntoContext(cg: $0, pageSize: pageSize, cols: 1, rows: 1, snap: singleSnap)
        }) {
            try png.write(to: dir.appendingPathComponent("\(stem).png"), options: .atomic)
        }
    }

    public static func exportAnimationMovieMP4(
        vm: StudioViewModel,
        includeInner: Bool = true,
        innerOnly: Bool = false,
        composite: Bool = true
    ) {
        guard !vm.isSolving, !vm.isExporting, let model = vm.activeModel else { return }
        let br = vm.activeInspectedBranchInfo?.branch
        let innerFrames = vm.innerFrames
        if innerOnly && innerFrames.isEmpty {
            vm.statusText = "No saved inner minimization frames to export (enable Record Inner Trajectory first)."
            return
        }
        if !innerOnly && (br?.points.count ?? 0) < 1 && innerFrames.isEmpty {
            vm.statusText = "No simulation frames available to animate."
            return
        }

        let snap = ExportSnapshot(vm: vm)
        let app2D = resolvedExportFieldAppearance(for: model, mode: vm.field2DDisplayMode, colormap: vm.field2DColormap)
        let settings = ExportRenderSettings(
            activeNe: vm.activeNe,
            field2DMode: app2D.0,
            field2DColormap: app2D.1,
            showWireframe: vm.field2DShowWireframe,
            showGrainBoundaries: vm.field2DShowGrainBoundaries,
            showCrackOverlay: vm.field2DShowCrackOverlay,
            showQuiver: vm.field2DShowQuiver,
            deformScale: vm.field2DDeformScale,
            showStretchF: vm.showStretchFInProfile,
            fieldLabel: model.fieldLabel,
            spinodal1D: model.spinodalInterval1D,
            paramLabel: vm.activeParamLabel,
            pf1DDisplayMode: vm.pf1DProfileDisplayMode
        )
        let hasInner = includeInner && !innerFrames.isEmpty
        let defaultName: String = {
            if innerOnly { return "VarCont_InnerMinimization.mp4" }
            if !includeInner { return composite ? "VarCont_LoadSteps.mp4" : "VarCont_FieldLoadSteps.mp4" }
            return composite ? "VarCont_Simulation.mp4" : "VarCont_FieldAnimation.mp4"
        }()

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = defaultName
        panel.title = innerOnly
            ? "Export Inner Minimization Movie (.mp4)"
            : (hasInner ? "Export Complete Animation Movie (Load Steps + Inner, .mp4)" : "Export Simulation Animation Movie (.mp4)")
        guard panel.runModal() == .OK, let url = panel.url else { return }

        vm.isExporting = true
        vm.statusText = "Preparing frames for \(url.lastPathComponent)..."
        let vmBox = WeakVMBox(vm)

        Task.detached(priority: .userInitiated) {
            let scopedFile = url.startAccessingSecurityScopedResource()
            defer {
                if scopedFile { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let frames = buildAnimationFrames(
                    branch: br,
                    innerFrames: innerFrames,
                    model: model,
                    paramLabel: settings.paramLabel,
                    includeInner: includeInner,
                    innerOnly: innerOnly,
                    evaluateInnerPlotMeasures: composite
                )
                guard !frames.isEmpty else {
                    throw NSError(domain: "VarContExport", code: 2, userInfo: [NSLocalizedDescriptionKey: "No valid simulation frames found to encode."])
                }
                let preGeom = resolvePrecomputedGeometry(firstFrame: frames.first, model: model, mode: settings.field2DMode)
                let is2D = (model.spatialDimension == 2)
                let logicalSize = composite
                    ? CGSize(width: 780, height: 820)
                    : (is2D ? CGSize(width: 720, height: 520) : CGSize(width: 680, height: 420))
                let fps: Int32 = innerOnly ? 20 : (hasInner ? 18 : Int32(max(6, min(20, max(1, frames.count / 5)))))
                let repeats: [Int]? = (hasInner && !innerOnly) ? frames.map(\.repeatTicks) : nil
                let holdTail = Int(fps)
                let filename = url.lastPathComponent

                let progLock = NSLock()
                nonisolated(unsafe) var lastUpdate = Date.distantPast
                try MP4VideoEncoder.encode(
                    to: url,
                    logicalSize: logicalSize,
                    scale: 2.0,
                    fps: fps,
                    frameCount: frames.count,
                    frameRepeatCounts: repeats,
                    holdFinalTicks: holdTail,
                    onProgress: { done, total in
                        progLock.lock()
                        let now = Date()
                        let push = (done == 1 || done == total || now.timeIntervalSince(lastUpdate) >= 0.25)
                        if push { lastUpdate = now }
                        progLock.unlock()
                        if push {
                            Task { @MainActor in
                                vmBox.value?.statusText = "Encoding \(filename) (\(done)/\(total) frames)..."
                            }
                        }
                    },
                    drawFrameFlipped: { fIdx, cg, effSize in
                        let fr = frames[fIdx]
                        if composite {
                            renderCompositeAnimationFrame(
                                cg: cg,
                                pageSize: effSize,
                                frame: fr,
                                snap: snap,
                                model: model,
                                settings: settings,
                                precomputedGeometry: preGeom,
                                rasterScale: 2.0
                            )
                        } else {
                            switch resolveSpatialSnapshot(model: model, wFree: fr.wFree, mu: fr.mu, substrateSlip: fr.plotPoint.substrateSlip, substratePlasticStrain: fr.plotPoint.substratePlasticStrain, substrateVonMises: fr.plotPoint.substrateVonMises, escapeEigenmode: fr.plotPoint.escapeEigenmode) {
                            case .field2D(let f2d):
                                renderField2DFigure(
                                    cg: cg,
                                    pageSize: effSize,
                                    snapshot: f2d,
                                    precomputedGeometry: preGeom,
                                    title: "\(fr.titleHeader) · \(settings.field2DMode.rawValue)",
                                    mode: settings.field2DMode,
                                    colormap: settings.field2DColormap,
                                    showWireframe: settings.showWireframe,
                                    showGrainBoundaries: settings.showGrainBoundaries,
                                    showCrackOverlay: settings.showCrackOverlay,
                                    showQuiver: settings.showQuiver,
                                    deformScale: Float(settings.deformScale),
                                    rasterScale: 2.0
                                )
                            case .profile1D(let prof):
                                renderProfile1DFigure(
                                    cg: cg,
                                    pageSize: effSize,
                                    profile: prof,
                                    spinodal: settings.spinodal1D,
                                    showStretchF: settings.showStretchF,
                                    fieldLabel: settings.fieldLabel,
                                    title: fr.titleHeader,
                                    pf1DDisplayMode: settings.pf1DDisplayMode
                                )
                            }
                        }
                    }
                )

                await MainActor.run {
                    vmBox.value?.isExporting = false
                    vmBox.value?.statusText = "Exported MP4 movie (\(frames.count) frames) to \(url.lastPathComponent)"
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            } catch {
                await MainActor.run {
                    vmBox.value?.isExporting = false
                    vmBox.value?.statusText = "Movie export failed: \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - 7. All-Image Sequence & Complete Simulation Results Bundle Folders

    private static func chooseFolder(title: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Export Here"
        return (panel.runModal() == .OK) ? panel.url : nil
    }

    nonisolated private static func timestampTag() -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyyMMdd_HHmmss"
        return fmt.string(from: Date())
    }

    public static func exportAllAnimationImagesFolder(
        vm: StudioViewModel,
        includeInner: Bool = true,
        composite: Bool = false
    ) {
        guard !vm.isSolving, !vm.isExporting, let model = vm.activeModel else { return }
        let br = vm.activeInspectedBranchInfo?.branch
        let innerFrames = vm.innerFrames
        guard (br?.points.isEmpty == false) || (includeInner && !innerFrames.isEmpty) else { return }

        let snap = ExportSnapshot(vm: vm)
        let app2D = resolvedExportFieldAppearance(for: model, mode: vm.field2DDisplayMode, colormap: vm.field2DColormap)
        let settings = ExportRenderSettings(
            activeNe: vm.activeNe,
            field2DMode: app2D.0,
            field2DColormap: app2D.1,
            showWireframe: vm.field2DShowWireframe,
            showGrainBoundaries: vm.field2DShowGrainBoundaries,
            showCrackOverlay: vm.field2DShowCrackOverlay,
            showQuiver: vm.field2DShowQuiver,
            deformScale: vm.field2DDeformScale,
            showStretchF: vm.showStretchFInProfile,
            fieldLabel: model.fieldLabel,
            spinodal1D: model.spinodalInterval1D,
            paramLabel: vm.activeParamLabel,
            pf1DDisplayMode: vm.pf1DProfileDisplayMode
        )
        guard let parentDir = chooseFolder(title: "Choose Destination for All Animation Images (PNG Sequence)") else { return }
        vm.isExporting = true
        vm.statusText = "Exporting animation PNG sequence..."
        let vmBox = WeakVMBox(vm)

        Task.detached(priority: .userInitiated) {
            let scoped = parentDir.startAccessingSecurityScopedResource()
            defer {
                if scoped { parentDir.stopAccessingSecurityScopedResource() }
            }
            do {
                let outDir = parentDir.appendingPathComponent("VarCont_Frames_\(timestampTag())", isDirectory: true)
                try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

                let frames = buildAnimationFrames(
                    branch: br,
                    innerFrames: innerFrames,
                    model: model,
                    paramLabel: settings.paramLabel,
                    includeInner: includeInner,
                    innerOnly: false,
                    evaluateInnerPlotMeasures: composite
                )
                let preGeom = resolvePrecomputedGeometry(firstFrame: frames.first, model: model, mode: settings.field2DMode)
                let is2D = (model.spatialDimension == 2)
                let frameSize = composite
                    ? CGSize(width: 780, height: 820)
                    : (is2D ? CGSize(width: 720, height: 520) : CGSize(width: 680, height: 420))

                var manifest = "frame_index,kind,load_step,inner_iter,mu,energy,grad_norm,filename\n"
                for (idx, fr) in frames.enumerated() {
                    let fname = String(format: "frame_%05d.png", idx)
                    try autoreleasepool {
                        if let png = makePNGData(pageSize: frameSize, scale: 2.0, drawFlipped: { cg in
                            if composite {
                                renderCompositeAnimationFrame(
                                    cg: cg, pageSize: frameSize, frame: fr, snap: snap, model: model,
                                    settings: settings, precomputedGeometry: preGeom, rasterScale: 2.0
                                )
                            } else {
                                switch resolveSpatialSnapshot(model: model, wFree: fr.wFree, mu: fr.mu, substrateSlip: fr.plotPoint.substrateSlip, substratePlasticStrain: fr.plotPoint.substratePlasticStrain, substrateVonMises: fr.plotPoint.substrateVonMises, escapeEigenmode: fr.plotPoint.escapeEigenmode) {
                                case .field2D(let f2d):
                                    renderField2DFigure(
                                        cg: cg, pageSize: frameSize, snapshot: f2d, precomputedGeometry: preGeom,
                                        title: "\(fr.titleHeader) · \(settings.field2DMode.rawValue)",
                                        mode: settings.field2DMode, colormap: settings.field2DColormap,
                                        showWireframe: settings.showWireframe,
                                        showGrainBoundaries: settings.showGrainBoundaries,
                                        showCrackOverlay: settings.showCrackOverlay,
                                        showQuiver: settings.showQuiver,
                                        deformScale: Float(settings.deformScale), rasterScale: 2.0
                                    )
                                case .profile1D(let prof):
                                    renderProfile1DFigure(
                                        cg: cg, pageSize: frameSize, profile: prof, spinodal: settings.spinodal1D,
                                        showStretchF: settings.showStretchF, fieldLabel: settings.fieldLabel, title: fr.titleHeader, pf1DDisplayMode: settings.pf1DDisplayMode
                                    )
                                }
                            }
                        }) {
                            try png.write(to: outDir.appendingPathComponent(fname), options: .atomic)
                        }
                    }
                    let innerStr = fr.innerIter.map(String.init) ?? ""
                    let gStr = fr.gradNorm.map { String(format: "%.6e", $0) } ?? ""
                    manifest += "\(idx),\(fr.kindLabel),\(fr.loadStep),\(innerStr),\(fr.mu),\(fr.plotPoint.energy),\(gStr),\(csvEscape(fname))\n"
                    if idx == 0 || idx == frames.count - 1 || idx % 10 == 0 {
                        let cur = idx + 1
                        let tot = frames.count
                        await MainActor.run {
                            vmBox.value?.statusText = "Exporting animation images (\(cur)/\(tot))..."
                        }
                    }
                }
                try manifest.write(to: outDir.appendingPathComponent("frames_manifest.csv"), atomically: true, encoding: .utf8)

                await MainActor.run {
                    vmBox.value?.isExporting = false
                    vmBox.value?.statusText = "Exported \(frames.count) animation images to \(outDir.lastPathComponent)/"
                    NSWorkspace.shared.activateFileViewerSelecting([outDir])
                }
            } catch {
                await MainActor.run {
                    vmBox.value?.isExporting = false
                    vmBox.value?.statusText = "Image sequence export failed: \(error.localizedDescription)"
                }
            }
        }
    }

    public static func exportSimulationBundleFolder(vm: StudioViewModel) {
        guard !vm.isSolving, !vm.isExporting, vm.hasExportableData else { return }
        let snap = ExportSnapshot(vm: vm)
        let paramsReceipt = vm.makeSimulationParametersReceipt()
        let activeSpatial = vm.resolvedActiveSpatialSnapshot()
        let model = vm.activeModel
        let branch = vm.activeInspectedBranchInfo?.branch
        let innerFrames = vm.innerFrames
        let stabMap = vm.pfStabilityMap
        let spinMap = vm.spinodalMap2D
        let innerRecs = vm.innerRecords
        let hasLBFGSConv = vm.hasLBFGSConvergenceData
        let rawGradTol = vm.lastSolvedConfig?.pfLBFGSGradTol ?? vm.pfLBFGSGradTol
        let lbfgsGradTol = max(1e-9, min(1e-2, rawGradTol.isFinite ? rawGradTol : 1e-5))
        let app2D = resolvedExportFieldAppearance(for: model, mode: vm.field2DDisplayMode, colormap: vm.field2DColormap)
        let settings = ExportRenderSettings(
            activeNe: vm.activeNe,
            field2DMode: app2D.0,
            field2DColormap: app2D.1,
            showWireframe: vm.field2DShowWireframe,
            showGrainBoundaries: vm.field2DShowGrainBoundaries,
            showCrackOverlay: vm.field2DShowCrackOverlay,
            showQuiver: vm.field2DShowQuiver,
            deformScale: vm.field2DDeformScale,
            showStretchF: vm.showStretchFInProfile,
            fieldLabel: model?.fieldLabel ?? "ε",
            spinodal1D: model?.spinodalInterval1D,
            paramLabel: vm.activeParamLabel,
            pf1DDisplayMode: vm.pf1DProfileDisplayMode
        )

        guard let parentDir = chooseFolder(title: "Choose Destination for Full Simulation Results Folder") else { return }
        vm.isExporting = true
        vm.statusText = "Preparing full simulation results bundle..."
        let vmBox = WeakVMBox(vm)

        Task.detached(priority: .userInitiated) {
            let scoped = parentDir.startAccessingSecurityScopedResource()
            defer {
                if scoped { parentDir.stopAccessingSecurityScopedResource() }
            }
            do {
                let fm = FileManager.default
                let rootDir = parentDir.appendingPathComponent("VarCont_Results_\(timestampTag())", isDirectory: true)
                let figDir = rootDir.appendingPathComponent("figures", isDirectory: true)
                let movDir = rootDir.appendingPathComponent("movies", isDirectory: true)
                let framesDir = rootDir.appendingPathComponent("frames", isDirectory: true)
                let stepsDir = rootDir.appendingPathComponent("steps", isDirectory: true)
                try fm.createDirectory(at: figDir, withIntermediateDirectories: true)

                // 1. Parameters receipt, summary JSON, all-branches CSV & standard curve figures
                await MainActor.run { vmBox.value?.statusText = "Bundle [1/4]: writing CSVs, parameters & figures..." }
                try autoreleasepool {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                    try encoder.encode(paramsReceipt).write(to: rootDir.appendingPathComponent("simulation_parameters.json"), options: .atomic)
                    try BranchExporter.exportCSV(tree: snap.tree, ne: snap.ne, includeTrivial: true, includeBuckling: snap.isBuckling)
                        .write(to: rootDir.appendingPathComponent("branches.csv"), atomically: true, encoding: .utf8)
                    try BranchExporter.exportJSON(tree: snap.tree)
                        .write(to: rootDir.appendingPathComponent("summary.json"), options: .atomic)
                    if !innerRecs.isEmpty {
                        try BranchExporter.exportInnerMinimizationCSV(records: innerRecs)
                            .write(to: rootDir.appendingPathComponent("inner_minimization.csv"), atomically: true, encoding: .utf8)
                    }
                    if hasLBFGSConv {
                        try BranchExporter.exportLBFGSConvergenceCSV(tree: snap.tree, gradTol: lbfgsGradTol, alTol: 1e-5)
                            .write(to: rootDir.appendingPathComponent("lbfgs_convergence.csv"), atomically: true, encoding: .utf8)
                    }

                    let (pageSize, cols, rows) = diagramPageLayout(for: snap.layoutMode)
                    if let dPDF = makePDFData(pageSize: pageSize, drawFlipped: { renderGridIntoContext(cg: $0, pageSize: pageSize, cols: cols, rows: rows, snap: snap) }) {
                        try dPDF.write(to: figDir.appendingPathComponent("diagram_workspace.pdf"), options: .atomic)
                    }
                    if let dPNG = makePNGData(pageSize: pageSize, scale: 3.0, drawFlipped: { renderGridIntoContext(cg: $0, pageSize: pageSize, cols: cols, rows: rows, snap: snap) }) {
                        try dPNG.write(to: figDir.appendingPathComponent("diagram_workspace.png"), options: .atomic)
                    }

                    let standardCurves: [(stem: String, x: BifurcationMeasure, y: BifurcationMeasure)] = {
                        switch snap.formulation {
                        case .phaseField2D:
                            var curves: [(stem: String, x: BifurcationMeasure, y: BifurcationMeasure)] = [
                                ("stress_vs_strain", .mu, .force)
                            ]
                            let all2DPts = snap.tree.branches.flatMap(\.points) + snap.tree.trivialSamples
                            let hasS11 = all2DPts.contains { $0.extra.intactStress11.isFinite }
                            let hasS11Std = all2DPts.contains { $0.extra.intactStress11Std.isFinite }
                            let hasS22 = all2DPts.contains { $0.extra.intactStress22.isFinite }
                            let hasS22Std = all2DPts.contains { $0.extra.intactStress22Std.isFinite }
                            let hasVM = all2DPts.contains { $0.extra.intactVonMises.isFinite }
                            let hasVMStd = all2DPts.contains { $0.extra.intactVonMisesStd.isFinite }
                            if hasS11 { curves.append(("xrd_sigma11_vs_strain", .mu, .intactStress11)) }
                            if hasS11Std {
                                curves.append(("xrd_sigma11_std_vs_strain", .mu, .intactStress11Std))
                                curves.append(("xrd_sigma11_var_vs_strain", .mu, .intactStress11Var))
                            }
                            if hasS22 { curves.append(("xrd_sigma22_vs_strain", .mu, .intactStress22)) }
                            if hasS22Std {
                                curves.append(("xrd_sigma22_std_vs_strain", .mu, .intactStress22Std))
                                curves.append(("xrd_sigma22_var_vs_strain", .mu, .intactStress22Var))
                            }
                            if hasVM { curves.append(("xrd_sigma_vm_vs_strain", .mu, .intactVonMises)) }
                            if hasVMStd {
                                curves.append(("xrd_sigma_vm_std_vs_strain", .mu, .intactVonMisesStd))
                                curves.append(("xrd_sigma_vm_var_vs_strain", .mu, .intactVonMisesVar))
                            }
                            curves.append(contentsOf: [
                                ("energy_vs_strain", .mu, .energy),
                                ("excess_energy_vs_strain", .mu, .deltaEnergy),
                                ("max_damage_vs_strain", .mu, .maxDamage),
                                ("crack_length_vs_strain", .mu, .crackLength)
                            ])
                            if model is BilayerFracture2DModel {
                                curves.append(("film_stress_vs_strain", .mu, .filmStress))
                            } else if let buck = model as? BucklingFracture2DModel {
                                curves.append(("max_wz_vs_strain", .mu, .maxAbsWz))
                                curves.append(("bending_energy_vs_strain", .mu, .bendingEnergy))
                                if buck.bilayer != nil {
                                    curves.append(("film_stress_vs_strain", .mu, .filmStress))
                                }
                            }
                            if hasLBFGSConv {
                                curves.append(("solver_grad_norm_vs_strain", .mu, .solverGradNorm))
                            }
                            return curves
                        case .lagrangian2D:
                            return [
                                ("energy_vs_param", .mu, .energy),
                                ("excess_energy_vs_param", .mu, .deltaEnergy),
                                ("force_vs_param", .mu, .force),
                                ("transverse_norm_vs_param", .mu, .transverseNorm)
                            ]
                        case .phaseField1D:
                            var curves: [(stem: String, x: BifurcationMeasure, y: BifurcationMeasure)] = [
                                ("stress_vs_strain", .mu, .force),
                                ("energy_vs_strain", .mu, .energy),
                                ("excess_energy_vs_strain", .mu, .deltaEnergy),
                                ("max_damage_vs_strain", .mu, .maxDamage),
                                ("crack_length_vs_strain", .mu, .crackLength)
                            ]
                            if let pf1d = model as? PhaseField1DModel, pf1d.isDeformableSubstrate {
                                curves.append(("film_stress_vs_strain", .mu, .filmStress))
                            }
                            return curves
                        case .lagrangian, .eulerian:
                            return [
                                ("energy_vs_param", .mu, .energy),
                                ("excess_energy_vs_param", .mu, .deltaEnergy),
                                ("force_vs_param", .mu, .force),
                                ("amplitude_vs_param", .mu, .ampS),
                                ("stability_kappa_vs_param", .mu, .kappaST21)
                            ]
                        }
                    }()
                    for item in standardCurves {
                        try writeSingleCurveFigurePair(dir: figDir, stem: item.stem, xMeasure: item.x, yMeasure: item.y, snap: snap)
                    }
                }

                if let resolved = activeSpatial {
                    try autoreleasepool {
                        switch resolved.snapshot {
                        case .field2D(let f2d):
                            try BranchExporter.exportFieldSnapshot2DCSV(snapshot: f2d, deformScale: settings.deformScale)
                                .write(to: figDir.appendingPathComponent("active_spatial.csv"), atomically: true, encoding: .utf8)
                            let fSize = CGSize(width: 720, height: 520)
                            let title = "\(resolved.titleTag) · \(settings.field2DMode.rawValue)"
                            if let fPDF = makePDFData(pageSize: fSize, drawFlipped: {
                                renderField2DFigure(cg: $0, pageSize: fSize, snapshot: f2d, title: title, mode: settings.field2DMode, colormap: settings.field2DColormap, showWireframe: settings.showWireframe, showGrainBoundaries: settings.showGrainBoundaries, showCrackOverlay: settings.showCrackOverlay, showQuiver: settings.showQuiver, deformScale: Float(settings.deformScale))
                            }) {
                                try fPDF.write(to: figDir.appendingPathComponent("active_spatial.pdf"), options: .atomic)
                            }
                            if let fPNG = makePNGData(pageSize: fSize, scale: 3.0, drawFlipped: {
                                renderField2DFigure(cg: $0, pageSize: fSize, snapshot: f2d, title: title, mode: settings.field2DMode, colormap: settings.field2DColormap, showWireframe: settings.showWireframe, showGrainBoundaries: settings.showGrainBoundaries, showCrackOverlay: settings.showCrackOverlay, showQuiver: settings.showQuiver, deformScale: Float(settings.deformScale), rasterScale: 3.0)
                            }) {
                                try fPNG.write(to: figDir.appendingPathComponent("active_spatial.png"), options: .atomic)
                            }
                        case .profile1D(let prof):
                            try BranchExporter.exportProfile1DCSV(profile: prof)
                                .write(to: figDir.appendingPathComponent("active_spatial.csv"), atomically: true, encoding: .utf8)
                            let pSize = CGSize(width: 680, height: 420)
                            if let pPDF = makePDFData(pageSize: pSize, drawFlipped: {
                                renderProfile1DFigure(cg: $0, pageSize: pSize, profile: prof, spinodal: settings.spinodal1D, showStretchF: settings.showStretchF, fieldLabel: settings.fieldLabel, title: resolved.titleTag, pf1DDisplayMode: settings.pf1DDisplayMode)
                            }) {
                                try pPDF.write(to: figDir.appendingPathComponent("active_spatial.pdf"), options: .atomic)
                            }
                            if let pPNG = makePNGData(pageSize: pSize, scale: 3.0, drawFlipped: {
                                renderProfile1DFigure(cg: $0, pageSize: pSize, profile: prof, spinodal: settings.spinodal1D, showStretchF: settings.showStretchF, fieldLabel: settings.fieldLabel, title: resolved.titleTag, pf1DDisplayMode: settings.pf1DDisplayMode)
                            }) {
                                try pPNG.write(to: figDir.appendingPathComponent("active_spatial.png"), options: .atomic)
                            }
                        }
                    }
                }

                if let map = stabMap, map.isValid {
                    try autoreleasepool {
                        try BranchExporter.exportPhaseFieldStabilityMapCSV(map: map)
                            .write(to: figDir.appendingPathComponent("stability_map.csv"), atomically: true, encoding: .utf8)
                        let mSize = CGSize(width: 620, height: 540)
                        if let mPDF = makePDFData(pageSize: mSize, drawFlipped: { renderStabilityMapFigure(cg: $0, pageSize: mSize, map: map) }) {
                            try mPDF.write(to: figDir.appendingPathComponent("stability_map.pdf"), options: .atomic)
                        }
                        if let mPNG = makePNGData(pageSize: mSize, scale: 3.0, drawFlipped: { renderStabilityMapFigure(cg: $0, pageSize: mSize, map: map, rasterScale: 3.0) }) {
                            try mPNG.write(to: figDir.appendingPathComponent("stability_map.png"), options: .atomic)
                        }
                    }
                } else if let sp = spinMap {
                    try BranchExporter.exportSpinodalMap2DCSV(gridN: sp.gridN, gMin: sp.gMin, gMax: sp.gMax, minEllipticity: sp.minEllipticity)
                        .write(to: figDir.appendingPathComponent("spinodal_map.csv"), atomically: true, encoding: .utf8)
                }

                // 2. Chronological animation movies (.mp4) + numbered PNG frames (including inner steps when saved!)
                if let model {
                    let allFrames = buildAnimationFrames(
                        branch: branch,
                        innerFrames: innerFrames,
                        model: model,
                        paramLabel: settings.paramLabel,
                        includeInner: true,
                        innerOnly: false,
                        evaluateInnerPlotMeasures: true
                    )
                    if !allFrames.isEmpty {
                        try fm.createDirectory(at: movDir, withIntermediateDirectories: true)
                        try fm.createDirectory(at: framesDir, withIntermediateDirectories: true)
                        let preGeom = resolvePrecomputedGeometry(firstFrame: allFrames.first, model: model, mode: settings.field2DMode)
                        let hasInner = !innerFrames.isEmpty
                        let fps: Int32 = hasInner ? 18 : Int32(max(6, min(20, max(1, allFrames.count / 5))))
                        let repeats: [Int]? = hasInner ? allFrames.map(\.repeatTicks) : nil

                        let simProgLock = NSLock()
                        nonisolated(unsafe) var lastSimPush = Date.distantPast
                        await MainActor.run {
                            vmBox.value?.statusText = "Bundle [2/4]: encoding simulation_animation.mp4 (\(allFrames.count) frames)..."
                        }
                        try MP4VideoEncoder.encode(
                            to: movDir.appendingPathComponent("simulation_animation.mp4"),
                            logicalSize: CGSize(width: 780, height: 820),
                            scale: 2.0,
                            fps: fps,
                            frameCount: allFrames.count,
                            frameRepeatCounts: repeats,
                            holdFinalTicks: Int(fps),
                            onProgress: { done, total in
                                simProgLock.lock()
                                let now = Date()
                                let push = (done == 1 || done == total || now.timeIntervalSince(lastSimPush) >= 0.35)
                                if push { lastSimPush = now }
                                simProgLock.unlock()
                                if push {
                                    Task { @MainActor in
                                        vmBox.value?.statusText = "Bundle [2/4]: simulation_animation.mp4 (\(done)/\(total))..."
                                    }
                                }
                            },
                            drawFrameFlipped: { idx, cg, effSize in
                                renderCompositeAnimationFrame(
                                    cg: cg, pageSize: effSize, frame: allFrames[idx], snap: snap, model: model,
                                    settings: settings, precomputedGeometry: preGeom, rasterScale: 2.0
                                )
                            }
                        )

                        let is2D = (model.spatialDimension == 2)
                        let fieldSize = is2D ? CGSize(width: 720, height: 520) : CGSize(width: 680, height: 420)
                        nonisolated(unsafe) var lastFieldPush = Date.distantPast
                        try MP4VideoEncoder.encode(
                            to: movDir.appendingPathComponent("field_animation.mp4"),
                            logicalSize: fieldSize,
                            scale: 2.0,
                            fps: fps,
                            frameCount: allFrames.count,
                            frameRepeatCounts: repeats,
                            holdFinalTicks: Int(fps),
                            onProgress: { done, total in
                                simProgLock.lock()
                                let now = Date()
                                let push = (done == 1 || done == total || now.timeIntervalSince(lastFieldPush) >= 0.35)
                                if push { lastFieldPush = now }
                                simProgLock.unlock()
                                if push {
                                    Task { @MainActor in
                                        vmBox.value?.statusText = "Bundle [3/4]: field_animation.mp4 (\(done)/\(total))..."
                                    }
                                }
                            },
                            drawFrameFlipped: { idx, cg, effSize in
                                let fr = allFrames[idx]
                                switch resolveSpatialSnapshot(model: model, wFree: fr.wFree, mu: fr.mu, substrateSlip: fr.plotPoint.substrateSlip, substratePlasticStrain: fr.plotPoint.substratePlasticStrain, substrateVonMises: fr.plotPoint.substrateVonMises, escapeEigenmode: fr.plotPoint.escapeEigenmode) {
                                case .field2D(let f2d):
                                    renderField2DFigure(
                                        cg: cg, pageSize: effSize, snapshot: f2d, precomputedGeometry: preGeom,
                                        title: "\(fr.titleHeader) · \(settings.field2DMode.rawValue)",
                                        mode: settings.field2DMode, colormap: settings.field2DColormap,
                                        showWireframe: settings.showWireframe,
                                        showGrainBoundaries: settings.showGrainBoundaries,
                                        showCrackOverlay: settings.showCrackOverlay,
                                        showQuiver: settings.showQuiver,
                                        deformScale: Float(settings.deformScale), rasterScale: 2.0
                                    )
                                case .profile1D(let prof):
                                    renderProfile1DFigure(
                                        cg: cg, pageSize: effSize, profile: prof, spinodal: settings.spinodal1D,
                                        showStretchF: settings.showStretchF, fieldLabel: settings.fieldLabel, title: fr.titleHeader, pf1DDisplayMode: settings.pf1DDisplayMode
                                    )
                                }
                            }
                        )

                        if hasInner, let branch, branch.points.count >= 2 {
                            let stepFrames = buildAnimationFrames(
                                branch: branch, innerFrames: [], model: model, paramLabel: settings.paramLabel,
                                includeInner: false, innerOnly: false, evaluateInnerPlotMeasures: true
                            )
                            if !stepFrames.isEmpty {
                                let stepFPS = Int32(max(6, min(20, max(1, stepFrames.count / 5))))
                                try MP4VideoEncoder.encode(
                                    to: movDir.appendingPathComponent("load_steps_only.mp4"),
                                    logicalSize: CGSize(width: 780, height: 820),
                                    scale: 2.0,
                                    fps: stepFPS,
                                    frameCount: stepFrames.count,
                                    frameRepeatCounts: nil,
                                    holdFinalTicks: Int(stepFPS),
                                    drawFrameFlipped: { idx, cg, effSize in
                                        renderCompositeAnimationFrame(
                                            cg: cg, pageSize: effSize, frame: stepFrames[idx], snap: snap, model: model,
                                            settings: settings, precomputedGeometry: preGeom, rasterScale: 2.0
                                        )
                                    }
                                )
                            }
                        }

                        var manifest = "frame_index,kind,load_step,inner_iter,mu,energy,grad_norm,filename\n"
                        for (idx, fr) in allFrames.enumerated() {
                            let fname = String(format: "frame_%05d.png", idx)
                            try autoreleasepool {
                                if let png = makePNGData(pageSize: fieldSize, scale: 2.0, drawFlipped: { cg in
                                    switch resolveSpatialSnapshot(model: model, wFree: fr.wFree, mu: fr.mu, substrateSlip: fr.plotPoint.substrateSlip, substratePlasticStrain: fr.plotPoint.substratePlasticStrain, substrateVonMises: fr.plotPoint.substrateVonMises, escapeEigenmode: fr.plotPoint.escapeEigenmode) {
                                    case .field2D(let f2d):
                                        renderField2DFigure(
                                            cg: cg, pageSize: fieldSize, snapshot: f2d, precomputedGeometry: preGeom,
                                            title: "\(fr.titleHeader) · \(settings.field2DMode.rawValue)",
                                            mode: settings.field2DMode, colormap: settings.field2DColormap,
                                            showWireframe: settings.showWireframe,
                                            showGrainBoundaries: settings.showGrainBoundaries,
                                            showCrackOverlay: settings.showCrackOverlay,
                                            showQuiver: settings.showQuiver,
                                            deformScale: Float(settings.deformScale), rasterScale: 2.0
                                        )
                                    case .profile1D(let prof):
                                        renderProfile1DFigure(
                                            cg: cg, pageSize: fieldSize, profile: prof, spinodal: settings.spinodal1D,
                                            showStretchF: settings.showStretchF, fieldLabel: settings.fieldLabel, title: fr.titleHeader, pf1DDisplayMode: settings.pf1DDisplayMode
                                        )
                                    }
                                }) {
                                    try png.write(to: framesDir.appendingPathComponent(fname), options: .atomic)
                                }
                            }
                            let innerStr = fr.innerIter.map(String.init) ?? ""
                            let gStr = fr.gradNorm.map { String(format: "%.6e", $0) } ?? ""
                            manifest += "\(idx),\(fr.kindLabel),\(fr.loadStep),\(innerStr),\(fr.mu),\(fr.plotPoint.energy),\(gStr),\(csvEscape(fname))\n"
                            if idx == 0 || idx == allFrames.count - 1 || idx % 10 == 0 {
                                let cur = idx + 1
                                let tot = allFrames.count
                                await MainActor.run {
                                    vmBox.value?.statusText = "Bundle [3/4]: PNG frames (\(cur)/\(tot))..."
                                }
                            }
                        }
                        try manifest.write(to: framesDir.appendingPathComponent("frames_manifest.csv"), atomically: true, encoding: .utf8)
                    }

                    // 3. Per-step CSV tables in steps/ (cap huge ultra-fine meshes automatically to avoid multi-GB text explosions)
                    if let branch, !branch.points.isEmpty {
                        try fm.createDirectory(at: stepsDir, withIntermediateDirectories: true)
                        await MainActor.run {
                            vmBox.value?.statusText = "Bundle [4/4]: exporting per-step CSV data..."
                        }
                        let subTree = BifurcationTree(branches: [branch])
                        try BranchExporter.exportCSV(tree: subTree, ne: settings.activeNe, includeTrivial: false, includeBuckling: model is BucklingFracture2DModel)
                            .write(to: stepsDir.appendingPathComponent("steps_summary.csv"), atomically: true, encoding: .utf8)

                        let estRowsPerStep: Int = {
                            if let pf = model as? any PhaseField2DInspectable {
                                return (pf.mesh.nx + 1) * (pf.mesh.ny + 1)
                            }
                            return max(100, settings.activeNe * 2)
                        }()
                        let writeAllStepCSVs = (estRowsPerStep * branch.points.count) <= 6_000_000
                        for (idx, pt) in branch.points.enumerated() {
                            if !writeAllStepCSVs && idx != 0 && idx != branch.points.count - 1 { continue }
                            let wUse: [Double] = (pt.w.count == model.nFreeDOFs) ? pt.w : (pt.w.isEmpty ? model.homogeneousState(mu: pt.mu) : [])
                            guard wUse.count == model.nFreeDOFs else { continue }
                            try autoreleasepool {
                                let stem = String(format: "step_%04d", idx)
                                switch resolveSpatialSnapshot(model: model, wFree: wUse, mu: pt.mu, substrateSlip: pt.substrateSlip, substratePlasticStrain: pt.substratePlasticStrain, substrateVonMises: pt.substrateVonMises, escapeEigenmode: pt.escapeEigenmode) {
                                case .field2D(let f2d):
                                    try BranchExporter.exportFieldSnapshot2DCSV(snapshot: f2d, deformScale: settings.deformScale)
                                        .write(to: stepsDir.appendingPathComponent("\(stem).csv"), atomically: true, encoding: .utf8)
                                case .profile1D(let prof):
                                    try BranchExporter.exportProfile1DCSV(profile: prof)
                                        .write(to: stepsDir.appendingPathComponent("\(stem).csv"), atomically: true, encoding: .utf8)
                                }
                            }
                        }
                    }
                }

                await MainActor.run {
                    vmBox.value?.isExporting = false
                    vmBox.value?.statusText = "Exported full simulation results to \(rootDir.lastPathComponent)/"
                    NSWorkspace.shared.activateFileViewerSelecting([rootDir])
                }
            } catch {
                await MainActor.run {
                    vmBox.value?.isExporting = false
                    vmBox.value?.statusText = "Bundle export failed: \(error.localizedDescription)"
                }
            }
        }
    }

    public static func exportBranchFieldSequenceFolder(vm: StudioViewModel) {
        guard !vm.isSolving, !vm.isExporting, let model = vm.activeModel else { return }
        guard let br = vm.activeInspectedBranchInfo?.branch, !br.points.isEmpty else { return }
        // Snapshot all UI/model settings before modal NSOpenPanel wait
        let activeNe = vm.activeNe
        let app2D = resolvedExportFieldAppearance(for: model, mode: vm.field2DDisplayMode, colormap: vm.field2DColormap)
        let mode = app2D.0
        let cmap = app2D.1
        let wire = vm.field2DShowWireframe
        let showGBs = vm.field2DShowGrainBoundaries
        let showCracks = vm.field2DShowCrackOverlay
        let quiv = vm.field2DShowQuiver
        let defScale = vm.field2DDeformScale
        let showStretch = vm.showStretchFInProfile
        let fieldLbl = model.fieldLabel
        let spin1D = model.spinodalInterval1D
        let pf1DMode = vm.pf1DProfileDisplayMode
        let pLabel = vm.activeParamLabel

        guard let parentDir = chooseFolder(title: "Export Load-Step Sequence (\(br.points.count) Steps)") else { return }
        vm.isExporting = true
        vm.statusText = "Exporting \(br.points.count) step snapshots..."
        let vmBox = WeakVMBox(vm)

        Task.detached(priority: .userInitiated) {
            let scoped = parentDir.startAccessingSecurityScopedResource()
            defer {
                if scoped { parentDir.stopAccessingSecurityScopedResource() }
            }
            do {
                let outDir = parentDir.appendingPathComponent("VarCont_LoadSteps_\(timestampTag())", isDirectory: true)
                try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

                let subTree = BifurcationTree(branches: [br])
                try BranchExporter.exportCSV(tree: subTree, ne: activeNe, includeTrivial: false, includeBuckling: model is BucklingFracture2DModel)
                    .write(to: outDir.appendingPathComponent("steps_summary.csv"), atomically: true, encoding: .utf8)

                var preGeom: MeshGeometry? = nil
                var savedCount = 0
                for (idx, pt) in br.points.enumerated() {
                    let wUse: [Double] = (pt.w.count == model.nFreeDOFs) ? pt.w : (pt.w.isEmpty ? model.homogeneousState(mu: pt.mu) : [])
                    guard wUse.count == model.nFreeDOFs else { continue }
                    try autoreleasepool {
                        let stem = String(format: "step_%04d", idx)
                        let title = String(format: "%@ · step %d · %@=%.4g", br.label, idx, pLabel, pt.mu)
                        switch resolveSpatialSnapshot(model: model, wFree: wUse, mu: pt.mu, substrateSlip: pt.substrateSlip, substratePlasticStrain: pt.substratePlasticStrain, substrateVonMises: pt.substrateVonMises, escapeEigenmode: pt.escapeEigenmode) {
                        case .field2D(let f2d):
                            if preGeom == nil {
                                let disp = Field2DMeshBuilder.displaySnapshot(for: f2d, mode: mode)
                                let outlineSrc: FieldSnapshot2D? = (disp.meshGeometryTag != f2d.meshGeometryTag) ? f2d : nil
                                preGeom = Field2DMeshBuilder.buildGeometry(for: disp, filmOutlineSource: outlineSrc)
                            }
                            try BranchExporter.exportFieldSnapshot2DCSV(snapshot: f2d, deformScale: defScale)
                                .write(to: outDir.appendingPathComponent("\(stem).csv"), atomically: true, encoding: .utf8)
                            let fSize = CGSize(width: 680, height: 490)
                            if let png = makePNGData(pageSize: fSize, scale: 2.0, drawFlipped: {
                                renderField2DFigure(cg: $0, pageSize: fSize, snapshot: f2d, precomputedGeometry: preGeom, title: "\(title) · \(mode.rawValue)", mode: mode, colormap: cmap, showWireframe: wire, showGrainBoundaries: showGBs, showCrackOverlay: showCracks, showQuiver: quiv, deformScale: Float(defScale), rasterScale: 2.0)
                            }) {
                                try png.write(to: outDir.appendingPathComponent("\(stem).png"), options: .atomic)
                            }
                        case .profile1D(let prof):
                            try BranchExporter.exportProfile1DCSV(profile: prof)
                                .write(to: outDir.appendingPathComponent("\(stem).csv"), atomically: true, encoding: .utf8)
                            let pSize = CGSize(width: 640, height: 390)
                            if let png = makePNGData(pageSize: pSize, scale: 2.0, drawFlipped: {
                                renderProfile1DFigure(cg: $0, pageSize: pSize, profile: prof, spinodal: spin1D, showStretchF: showStretch, fieldLabel: fieldLbl, title: title, pf1DDisplayMode: pf1DMode)
                            }) {
                                try png.write(to: outDir.appendingPathComponent("\(stem).png"), options: .atomic)
                            }
                        }
                    }
                    savedCount += 1
                    if idx == 0 || idx == br.points.count - 1 || idx % 8 == 0 {
                        let cur = savedCount
                        let tot = br.points.count
                        await MainActor.run {
                            vmBox.value?.statusText = "Exporting load-step snapshots (\(cur)/\(tot))..."
                        }
                    }
                }
                let totalSaved = savedCount
                await MainActor.run {
                    vmBox.value?.isExporting = false
                    vmBox.value?.statusText = "Exported \(totalSaved) step snapshots (CSV + PNG) to \(outDir.lastPathComponent)/"
                    NSWorkspace.shared.activateFileViewerSelecting([outDir])
                }
            } catch {
                await MainActor.run {
                    vmBox.value?.isExporting = false
                    vmBox.value?.statusText = "Step sequence export failed: \(error.localizedDescription)"
                }
            }
        }
    }

    public static func exportInnerFramesFolder(vm: StudioViewModel) {
        guard !vm.isSolving, !vm.isExporting, !vm.innerFrames.isEmpty, let model = vm.activeModel else { return }
        // Snapshot all UI/frame state before modal NSOpenPanel wait
        let recs = vm.innerRecords
        let frames = vm.innerFrames
        let app2D = resolvedExportFieldAppearance(for: model, mode: vm.field2DDisplayMode, colormap: vm.field2DColormap)
        let mode = app2D.0
        let cmap = app2D.1
        let wire = vm.field2DShowWireframe
        let showGBs = vm.field2DShowGrainBoundaries
        let showCracks = vm.field2DShowCrackOverlay
        let quiv = vm.field2DShowQuiver
        let defScale = vm.field2DDeformScale
        let showStretch = vm.showStretchFInProfile
        let fieldLbl = model.fieldLabel
        let spin1D = model.spinodalInterval1D
        let pf1DMode = vm.pf1DProfileDisplayMode
        let pLabel = vm.activeParamLabel

        guard let parentDir = chooseFolder(title: "Export Inner Minimization Trajectory (\(frames.count) Frames)") else { return }
        vm.isExporting = true
        vm.statusText = "Exporting \(frames.count) inner frames..."
        let vmBox = WeakVMBox(vm)

        Task.detached(priority: .userInitiated) {
            let scoped = parentDir.startAccessingSecurityScopedResource()
            defer {
                if scoped { parentDir.stopAccessingSecurityScopedResource() }
            }
            do {
                let outDir = parentDir.appendingPathComponent("VarCont_InnerFrames_\(timestampTag())", isDirectory: true)
                try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

                try BranchExporter.exportInnerMinimizationCSV(records: recs)
                    .write(to: outDir.appendingPathComponent("inner_minimization.csv"), atomically: true, encoding: .utf8)

                var preGeom: MeshGeometry? = nil
                var exported = 0
                for (idx, fr) in frames.enumerated() where fr.zFree.count == model.nFreeDOFs {
                    try autoreleasepool {
                        let stem = String(format: "inner_%04d", idx)
                        let title = String(format: "step %d · %@=%.4g · iter %d · E=%.5g · ‖g‖=%.2e",
                                             fr.loadStep, pLabel, fr.mu, fr.innerIter, fr.energy, fr.gradNorm)
                        switch resolveSpatialSnapshot(
                            model: model,
                            wFree: fr.zFree,
                            mu: fr.mu,
                            substrateSlip: fr.substrateSlip,
                            substratePlasticStrain: fr.substratePlasticStrain,
                            substrateVonMises: fr.substrateVonMises
                        ) {
                        case .field2D(let f2d):
                            if preGeom == nil {
                                let disp = Field2DMeshBuilder.displaySnapshot(for: f2d, mode: mode)
                                let outlineSrc: FieldSnapshot2D? = (disp.meshGeometryTag != f2d.meshGeometryTag) ? f2d : nil
                                preGeom = Field2DMeshBuilder.buildGeometry(for: disp, filmOutlineSource: outlineSrc)
                            }
                            try BranchExporter.exportFieldSnapshot2DCSV(snapshot: f2d, deformScale: defScale)
                                .write(to: outDir.appendingPathComponent("\(stem).csv"), atomically: true, encoding: .utf8)
                            let fSize = CGSize(width: 680, height: 490)
                            if let png = makePNGData(pageSize: fSize, scale: 2.0, drawFlipped: {
                                renderField2DFigure(cg: $0, pageSize: fSize, snapshot: f2d, precomputedGeometry: preGeom, title: "\(title) · \(mode.rawValue)", mode: mode, colormap: cmap, showWireframe: wire, showGrainBoundaries: showGBs, showCrackOverlay: showCracks, showQuiver: quiv, deformScale: Float(defScale), rasterScale: 2.0)
                            }) {
                                try png.write(to: outDir.appendingPathComponent("\(stem).png"), options: .atomic)
                            }
                        case .profile1D(let prof):
                            try BranchExporter.exportProfile1DCSV(profile: prof)
                                .write(to: outDir.appendingPathComponent("\(stem).csv"), atomically: true, encoding: .utf8)
                            let pSize = CGSize(width: 640, height: 390)
                            if let png = makePNGData(pageSize: pSize, scale: 2.0, drawFlipped: {
                                renderProfile1DFigure(cg: $0, pageSize: pSize, profile: prof, spinodal: spin1D, showStretchF: showStretch, fieldLabel: fieldLbl, title: title, pf1DDisplayMode: pf1DMode)
                            }) {
                                try png.write(to: outDir.appendingPathComponent("\(stem).png"), options: .atomic)
                            }
                        }
                        exported += 1
                    }
                    if idx == 0 || idx == frames.count - 1 || idx % 10 == 0 {
                        let cur = exported
                        let tot = frames.count
                        await MainActor.run {
                            vmBox.value?.statusText = "Exporting inner frames (\(cur)/\(tot))..."
                        }
                    }
                }
                let totalExported = exported
                await MainActor.run {
                    vmBox.value?.isExporting = false
                    vmBox.value?.statusText = "Exported \(totalExported) inner frames + CSV to \(outDir.lastPathComponent)/"
                    NSWorkspace.shared.activateFileViewerSelecting([outDir])
                }
            } catch {
                await MainActor.run {
                    vmBox.value?.isExporting = false
                    vmBox.value?.statusText = "Inner frames export failed: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Exports a synchronized side-by-side (A | B) or 3-panel (A | B | Δ = A − B) H.264 `.mp4` comparison movie.
    public static func exportSideBySideComparisonMP4(
        labelA: String,
        labelB: String,
        modelA: any VariationalModel,
        modelB: any VariationalModel,
        pointsA: [BranchPoint],
        pointsB: [BranchPoint],
        syncByMu: Bool,
        includeDiff: Bool,
        mode: Field2DDisplayMode,
        colormap: MeshColormap,
        showWireframe: Bool,
        deformScale: Float,
        lockColorRange: Bool,
        paramLabel: String,
        onStatus: @MainActor @escaping (String) -> Void,
        onFinished: @MainActor @escaping () -> Void = {}
    ) {
        guard !pointsA.isEmpty, !pointsB.isEmpty else {
            onStatus("Both comparison slots need at least one branch point.")
            onFinished()
            return
        }
        guard modelA.spatialDimension == 2, modelB.spatialDimension == 2 else {
            onStatus("Side-by-side .mp4 export currently supports 2D spatial fields.")
            onFinished()
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "varcont_compare.mp4"
        panel.title = "Export Synchronized Comparison Movie (.mp4)"
        guard panel.runModal() == .OK, let url = panel.url else {
            onFinished()
            return
        }

        // Build matched (ptA, ptB, muLabel) frame sequence on MainActor before spawning detached encode
        let finiteA = pointsA.filter { $0.mu.isFinite }
        let finiteB = pointsB.filter { $0.mu.isFinite }
        var fallbackNotice = ""
        let pairs: [(a: BranchPoint, b: BranchPoint, label: String)] = {
            if syncByMu && !finiteA.isEmpty && !finiteB.isEmpty {
                let loA = finiteA.map(\.mu).min()!, hiA = finiteA.map(\.mu).max()!
                let loB = finiteB.map(\.mu).min()!, hiB = finiteB.map(\.mu).max()!
                let lo = max(loA, loB)
                let hi = min(hiA, hiB)
                let descending = finiteA.last!.mu < finiteA.first!.mu
                let nFrames = max(2, min(120, max(finiteA.count, finiteB.count)))
                func nearest(_ pts: [BranchPoint], to target: Double) -> BranchPoint {
                    pts.min(by: { abs($0.mu - target) < abs($1.mu - target) }) ?? pts[0]
                }
                if hi > lo + 1e-12 {
                    return (0..<nFrames).map { i in
                        let t = Double(i) / Double(nFrames - 1)
                        let mu = descending ? (hi - (hi - lo) * t) : (lo + (hi - lo) * t)
                        return (nearest(finiteA, to: mu), nearest(finiteB, to: mu), String(format: "%@ = %.4g", paramLabel, mu))
                    }
                } else {
                    fallbackNotice = " (disjoint \(paramLabel) — paired by step)"
                }
            }
            let nFrames = min(120, max(pointsA.count, pointsB.count))
            return (0..<nFrames).map { i in
                let iA = min(pointsA.count - 1, Int(Double(i) / Double(max(1, nFrames - 1)) * Double(pointsA.count - 1)))
                let iB = min(pointsB.count - 1, Int(Double(i) / Double(max(1, nFrames - 1)) * Double(pointsB.count - 1)))
                let pa = pointsA[iA], pb = pointsB[iB]
                return (pa, pb, String(format: "step %d/%d", i + 1, nFrames))
            }
        }()

        onStatus("Encoding \(url.lastPathComponent) (\(pairs.count) frames)\(fallbackNotice)…")
        Task.detached(priority: .userInitiated) {
            let scopedFile = url.startAccessingSecurityScopedResource()
            defer { if scopedFile { url.stopAccessingSecurityScopedResource() } }

            func snap2D(model: any VariationalModel, pt: BranchPoint) -> FieldSnapshot2D? {
                if let pf = model as? any PhaseField2DInspectable {
                    return pf.fieldSnapshot2D(
                        zFree: pt.w,
                        mu: pt.mu,
                        nodalSubstrateSlip: pt.substrateSlip,
                        nodalSubstratePlasticStrain: pt.substratePlasticStrain,
                        nodalSubstrateVonMises: pt.substrateVonMises
                    )
                }
                if case .field2D(let s) = model.spatialSnapshot(wFree: pt.w, mu: pt.mu) {
                    return s
                }
                return nil
            }

            do {
                let firstA = snap2D(model: modelA, pt: pairs[0].a)
                let firstB = snap2D(model: modelB, pt: pairs[0].b)
                let modeA: Field2DDisplayMode = firstA.map { Field2DDisplayMode.modes(for: $0).contains(mode) ? mode : ($0.isPhaseField ? .damageAlpha : .gradNorm) } ?? mode
                let modeB: Field2DDisplayMode = firstB.map { Field2DDisplayMode.modes(for: $0).contains(mode) ? mode : ($0.isPhaseField ? .damageAlpha : .gradNorm) } ?? mode
                let preGeomA: MeshGeometry? = firstA.map {
                    let ds = Field2DMeshBuilder.displaySnapshot(for: $0, mode: modeA)
                    let fo: FieldSnapshot2D? = (ds.meshGeometryTag != $0.meshGeometryTag) ? $0 : nil
                    return Field2DMeshBuilder.buildGeometry(for: ds, filmOutlineSource: fo)
                }
                let preGeomB: MeshGeometry? = firstB.map {
                    let ds = Field2DMeshBuilder.displaySnapshot(for: $0, mode: modeB)
                    let fo: FieldSnapshot2D? = (ds.meshGeometryTag != $0.meshGeometryTag) ? $0 : nil
                    return Field2DMeshBuilder.buildGeometry(for: ds, filmOutlineSource: fo)
                }
                let logicalSize = includeDiff ? CGSize(width: 1480, height: 490) : CGSize(width: 1080, height: 520)
                let fps: Int32 = Int32(max(6, min(16, max(1, pairs.count / 5))))
                let filename = url.lastPathComponent

                try MP4VideoEncoder.encode(
                    to: url,
                    logicalSize: logicalSize,
                    scale: 2.0,
                    fps: fps,
                    frameCount: pairs.count,
                    frameRepeatCounts: nil,
                    holdFinalTicks: Int(fps),
                    onProgress: { done, total in
                        if done == 1 || done == total || done % 10 == 0 {
                            Task { @MainActor in onStatus("Encoding \(filename) (\(done)/\(total))…") }
                        }
                    },
                    drawFrameFlipped: { fIdx, cg, effSize in
                        let pair = pairs[fIdx]
                        cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                        cg.fill(CGRect(origin: .zero, size: effSize))
                        guard let sA = snap2D(model: modelA, pt: pair.a),
                              let sB = snap2D(model: modelB, pt: pair.b) else { return }

                        let dsA = Field2DMeshBuilder.displaySnapshot(for: sA, mode: modeA)
                        let dsB = Field2DMeshBuilder.displaySnapshot(for: sB, mode: modeB)
                        let fragA: [Int32]? = (modeA == .fragmentID) ? CrackTopologyAnalyzer2D.analyze(snapshot: dsA)?.elementFragmentID : nil
                        let fragB: [Int32]? = (modeB == .fragmentID) ? CrackTopologyAnalyzer2D.analyze(snapshot: dsB)?.elementFragmentID : nil
                        let rA = Field2DMeshBuilder.buildValues(for: dsA, mode: modeA, version: fIdx &* 3 &+ 1, elementFragmentID: fragA)
                        let rB = Field2DMeshBuilder.buildValues(for: dsB, mode: modeB, version: fIdx &* 3 &+ 2, elementFragmentID: fragB)
                        let sharedRange: (Float, Float)? = (lockColorRange && modeA == modeB)
                            ? (min(rA.vmin, rB.vmin), max(rA.vmax, rB.vmax))
                            : nil
                        let nPanels: CGFloat = includeDiff ? 3.0 : 2.0
                        let pw = effSize.width / nPanels

                        renderField2DFigure(
                            cg: cg, pageSize: effSize,
                            targetRect: CGRect(x: 0, y: 0, width: pw, height: effSize.height),
                            snapshot: sA, precomputedGeometry: preGeomA,
                            title: "A: \(labelA) · \(pair.label)",
                            mode: modeA, colormap: colormap,
                            showWireframe: showWireframe, showQuiver: false,
                            deformScale: deformScale, rasterScale: 2.0,
                            forcedRange: sharedRange ?? (rA.vmin, rA.vmax),
                            forcedValues: rA.values
                        )
                        renderField2DFigure(
                            cg: cg, pageSize: effSize,
                            targetRect: CGRect(x: pw, y: 0, width: pw, height: effSize.height),
                            snapshot: sB, precomputedGeometry: preGeomB,
                            title: "B: \(labelB) · \(pair.label)",
                            mode: modeB, colormap: colormap,
                            showWireframe: showWireframe, showQuiver: false,
                            deformScale: deformScale, rasterScale: 2.0,
                            forcedRange: sharedRange ?? (rB.vmin, rB.vmax),
                            forcedValues: rB.values
                        )
                        if includeDiff {
                            let diffRect = CGRect(x: pw * 2, y: 0, width: pw, height: effSize.height)
                            if modeA == modeB,
                               let diff = SweepCompareDiffHelper.computeDiff(
                                snapA: sA, snapB: sB, mode: modeA,
                                version: fIdx &* 3 &+ 3,
                                precomputedA: rA.values.perVertex,
                                precomputedB: rB.values.perVertex
                               ) {
                                let maxD = max(1e-5, diff.maxAbs)
                                renderField2DFigure(
                                    cg: cg, pageSize: effSize,
                                    targetRect: diffRect,
                                    snapshot: sA, precomputedGeometry: preGeomA,
                                    title: diff.isResampled ? "Δ = A − B (resampled)" : "Δ = A − B",
                                    mode: modeA, colormap: .coolwarm,
                                    showWireframe: false, showQuiver: false,
                                    deformScale: deformScale, rasterScale: 2.0,
                                    forcedRange: (-maxD, maxD),
                                    forcedValues: diff.values,
                                    colorbarLabelOverride: "Δ\(modeA.shortLabel(for: sA))"
                                )
                            } else {
                                NSGraphicsContext.saveGraphicsState()
                                NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
                                cg.setFillColor(CGColor(red: 0.96, green: 0.97, blue: 0.98, alpha: 1))
                                cg.fill(diffRect)
                                let msg = (modeA != modeB) ? "Field modes differ — Δ unavailable" : "Meshes differ — nodal Δ unavailable"
                                let attrs: [NSAttributedString.Key: Any] = [
                                    .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                                    .foregroundColor: NSColor.darkGray
                                ]
                                let sz = (msg as NSString).size(withAttributes: attrs)
                                (msg as NSString).draw(at: CGPoint(x: diffRect.midX - sz.width * 0.5, y: diffRect.midY - sz.height * 0.5), withAttributes: attrs)
                                NSGraphicsContext.restoreGraphicsState()
                            }
                        }
                    }
                )
                await MainActor.run {
                    onStatus("Exported \(filename) (\(pairs.count) frames)\(fallbackNotice)")
                    onFinished()
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            } catch {
                await MainActor.run {
                    onStatus("Comparison movie failed: \(error.localizedDescription)")
                    onFinished()
                }
            }
        }
    }
}

/// Shared SwiftUI Export menu contents used across the top workspace toolbar and bottom spatial inspector.
public struct VarContExportMenuContent: View {
    @Bindable var vm: StudioViewModel

    public init(vm: StudioViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let hasSpatial = vm.resolvedActiveSpatialSnapshot() != nil
        let stepCount = vm.activeInspectedBranchInfo?.branch.points.count ?? 0
        let hasInnerFrames = !vm.innerFrames.isEmpty
        let canAnimate = (stepCount >= 2 || hasInnerFrames) && !vm.isSolving && !vm.isExporting

        Section("Complete Simulation Results") {
            Button("Export Full Simulation Results Folder (Figures + CSV + MP4)…") {
                VectorExporter.exportSimulationBundleFolder(vm: vm)
            }
            .disabled(!vm.hasExportableData || vm.isSolving || vm.isExporting)

            Button("Export Converged Load-Steps Folder (CSV + PNG)…") {
                VectorExporter.exportBranchFieldSequenceFolder(vm: vm)
            }
            .disabled(stepCount < 1 || vm.isSolving || vm.isExporting)

            if hasInnerFrames {
                Button("Export Inner Minimization Frames Folder (CSV + PNG)…") {
                    VectorExporter.exportInnerFramesFolder(vm: vm)
                }
                .disabled(vm.isSolving || vm.isExporting)
            }
        }

        Divider()

        Section("Animations & Movies (.mp4)") {
            Button(hasInnerFrames
                ? "Simulation Movie — Diagram + Field + Inner (.mp4)…"
                : "Simulation Movie — Diagram + Field (.mp4)…") {
                VectorExporter.exportAnimationMovieMP4(vm: vm, includeInner: true, innerOnly: false, composite: true)
            }
            .disabled(!canAnimate)

            Button(hasInnerFrames
                ? "Field Evolution Movie — All + Inner (.mp4)…"
                : "Field Evolution Movie — All Load Steps (.mp4)…") {
                VectorExporter.exportAnimationMovieMP4(vm: vm, includeInner: true, innerOnly: false, composite: false)
            }
            .disabled(!canAnimate)

            if hasInnerFrames {
                if stepCount >= 2 {
                    Button("Load-Steps Only Movie (.mp4)…") {
                        VectorExporter.exportAnimationMovieMP4(vm: vm, includeInner: false, innerOnly: false, composite: true)
                    }
                    .disabled(vm.isSolving || vm.isExporting)
                }

                Button("Inner Minimization Only Movie (.mp4)…") {
                    VectorExporter.exportAnimationMovieMP4(vm: vm, includeInner: true, innerOnly: true, composite: true)
                }
                .disabled(vm.isSolving || vm.isExporting)
            }

            Button(hasInnerFrames
                ? "All Animation Images Sequence (+ Inner, PNG Folder)…"
                : "All Animation Images Sequence (PNG Folder)…") {
                VectorExporter.exportAllAnimationImagesFolder(vm: vm, includeInner: true, composite: false)
            }
            .disabled(!canAnimate)
        }

        Divider()

        Section("Current Figures (PDF & 3× PNG)") {
            Button("Active Field / Profile PDF…") { VectorExporter.exportActiveSpatialPDF(vm: vm) }
                .disabled(!hasSpatial || vm.isSolving)
            Button("Active Field / Profile PNG (3×)…") { VectorExporter.exportActiveSpatialPNG(vm: vm) }
                .disabled(!hasSpatial || vm.isSolving)
            Button("Bifurcation Diagram PDF…") { VectorExporter.exportPDF(vm: vm) }
                .disabled(!vm.hasExportableData || vm.isSolving)
            Button("Bifurcation Diagram PNG (3×)…") { VectorExporter.exportPNG(vm: vm) }
                .disabled(!vm.hasExportableData || vm.isSolving)
            if vm.isPhaseField2DMode && vm.pfStabilityMap?.isValid == true {
                Button("Stability Map σ(q) PDF…") { VectorExporter.exportStabilityMapPDF(vm: vm) }
                    .disabled(vm.isSolving)
                Button("Stability Map σ(q) PNG (3×)…") { VectorExporter.exportStabilityMapPNG(vm: vm) }
                    .disabled(vm.isSolving)
            }
        }

        Divider()

        Section("Autoplot CSV & Scientific Data") {
            Button("Branches / Load-Steps CSV (Autoplot)…") { VectorExporter.exportCSV(vm: vm) }
                .disabled(!vm.hasExportableData || vm.isSolving)
            Button("Active Field / Profile CSV (Autoplot)…") { VectorExporter.exportActiveSpatialCSV(vm: vm) }
                .disabled(!hasSpatial || vm.isSolving)
            if (vm.isPhaseField2DMode && vm.pfStabilityMap?.isValid == true) || (vm.is2DMode && vm.spinodalMap2D != nil) {
                Button("Stability / Spinodal Map CSV…") { VectorExporter.exportStabilityMapCSV(vm: vm) }
                    .disabled(vm.isSolving)
            }
            if vm.hasLBFGSConvergenceData {
                Button("L-BFGS Convergence CSV…") { VectorExporter.exportLBFGSConvergenceCSV(vm: vm) }
                    .disabled(vm.isSolving)
            }
            if !vm.innerRecords.isEmpty {
                Button("Inner Minimization Convergence CSV…") { VectorExporter.exportInnerMinimizationCSV(vm: vm) }
                    .disabled(vm.isSolving)
            }
            Button("Simulation Parameters JSON…") { VectorExporter.exportParametersJSON(vm: vm) }
                .disabled(vm.isSolving)
            Button("Summary Receipt JSON…") { VectorExporter.exportJSON(vm: vm) }
                .disabled(!vm.hasExportableData || vm.isSolving)
            Button("Copy LaTeX Summary Table") { VectorExporter.copyLaTeXToClipboard(vm: vm) }
                .disabled(vm.tree.branches.isEmpty || vm.isSolving)
        }
    }
}

// MARK: - Spectral Stability Studio Thumbnail & Publication Figure Export

extension VectorExporter {
    /// Fast off-main-thread CPU thumbnail rasterizer for a 2D eigenmode or damage field, reusing a cached `MeshGeometry`.
    nonisolated internal static func renderSpectralModeThumbnailCGImage(
        snapshot: FieldSnapshot2D,
        geometry: MeshGeometry,
        displayMode: Field2DDisplayMode,
        colormap: MeshColormap,
        symmetric: Bool,
        showGBs: Bool,
        maxSide: Int = 260
    ) -> CGImage? {
        let built = Field2DMeshBuilder.buildValues(for: snapshot, mode: displayMode, version: 1)
        let vmin: Float
        let vmax: Float
        if symmetric {
            let m = max(1e-6, max(abs(built.vmin), abs(built.vmax)))
            vmin = -m
            vmax = m
        } else {
            vmin = built.vmin
            vmax = max(built.vmin + 1e-6, built.vmax)
        }
        let xMin = geometry.bounds.min.x
        let xMax = geometry.bounds.max.x
        let yMin = geometry.bounds.min.y
        let yMax = geometry.bounds.max.y
        let spanX = max(1e-5, xMax - xMin)
        let spanY = max(1e-5, yMax - yMin)
        let aspect = spanX / spanY
        let imgW: Int
        let imgH: Int
        if aspect >= 1.0 {
            imgW = max(32, maxSide)
            imgH = max(32, Int(round(Double(imgW) / Double(aspect))))
        } else {
            imgH = max(32, maxSide)
            imgW = max(32, Int(round(Double(imgH) * Double(aspect))))
        }
        guard let baseImg = rasterizeTriangleSoupCGImage(
            triPositions: geometry.triPositions,
            vertexValues: built.values.perVertex,
            vmin: vmin,
            vmax: vmax,
            colormap: colormap,
            xMin: xMin,
            xMax: xMax,
            yMin: yMin,
            yMax: yMax,
            imgW: imgW,
            imgH: imgH
        ) else {
            return nil
        }
        guard (showGBs && !geometry.grainBoundarySegments.isEmpty) || !geometry.outlineSegments.isEmpty else {
            return baseImg
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: imgW, height: imgH, bitsPerComponent: 8, bytesPerRow: imgW * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return baseImg
        }
        ctx.draw(baseImg, in: CGRect(x: 0, y: 0, width: imgW, height: imgH))
        let sx = CGFloat(imgW) / CGFloat(spanX)
        let sy = CGFloat(imgH) / CGFloat(spanY)

        if showGBs && !geometry.grainBoundarySegments.isEmpty {
            let gbColor = colormap == .coolwarm
                ? CGColor(red: 0.12, green: 0.15, blue: 0.22, alpha: 0.65)
                : CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.55)
            ctx.setStrokeColor(gbColor)
            ctx.setLineWidth(max(0.75, CGFloat(maxSide) / 280.0))
            ctx.beginPath()
            let segs = geometry.grainBoundarySegments
            var idx = 0
            while idx + 1 < segs.count {
                let p0 = segs[idx]
                let p1 = segs[idx + 1]
                ctx.move(to: CGPoint(x: CGFloat(p0.x - xMin) * sx, y: CGFloat(p0.y - yMin) * sy))
                ctx.addLine(to: CGPoint(x: CGFloat(p1.x - xMin) * sx, y: CGFloat(p1.y - yMin) * sy))
                idx += 2
            }
            ctx.strokePath()
        }
        if !geometry.outlineSegments.isEmpty {
            ctx.setStrokeColor(CGColor(red: 0.18, green: 0.20, blue: 0.25, alpha: 0.45))
            ctx.setLineWidth(1.0)
            ctx.beginPath()
            let segs = geometry.outlineSegments
            var idx = 0
            while idx + 1 < segs.count {
                let p0 = segs[idx]
                let p1 = segs[idx + 1]
                ctx.move(to: CGPoint(x: CGFloat(p0.x - xMin) * sx, y: CGFloat(p0.y - yMin) * sy))
                ctx.addLine(to: CGPoint(x: CGFloat(p1.x - xMin) * sx, y: CGFloat(p1.y - yMin) * sy))
                idx += 2
            }
            ctx.strokePath()
        }
        return ctx.makeImage() ?? baseImg
    }

    /// Lightweight DTO for exporting a Spectral Stability Studio publication figure (PDF or 3× PNG).
    internal struct SpectralExportFigureData: Sendable {
        let title: String
        let subtitle: String
        let axisLabel: String
        let mus: [Double]
        let ballSeries: [[Double]] // [modeIdx][stepIdx]
        let coneSeries: [Double]
        let maxAlphas: [Double]
        let activeMu: Double
        let modeCards: [(label: String, valueText: String, image: CGImage?, profileX: [Double]?, profileY: [Double]?, isNonNegative: Bool)]
        let sliceTitle: String
        let sliceH: [Double]
        let sliceDeltaE: [Double]
        let sliceHOpt: Double
    }

    nonisolated internal static func exportSpectralStabilityFigureData(
        _ data: SpectralExportFigureData,
        asPDF: Bool
    ) -> Data? {
        let pageSize = CGSize(width: 1120, height: 760)
        let draw: (CGContext) -> Void = { cg in
            let w = pageSize.width
            let h = pageSize.height
            cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            cg.fill(CGRect(x: 0, y: 0, width: w, height: h))

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
            defer { NSGraphicsContext.restoreGraphicsState() }

            let ink = NSColor(calibratedWhite: 0.12, alpha: 1)
            let muted = NSColor(calibratedWhite: 0.42, alpha: 1)
            let titleAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 16, weight: .semibold), .foregroundColor: ink]
            let subAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular), .foregroundColor: muted]
            let labelAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 9.5, weight: .medium), .foregroundColor: ink]
            let tinyAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 8.5, weight: .regular), .foregroundColor: muted]

            (data.title as NSString).draw(at: CGPoint(x: 32, y: 18), withAttributes: titleAttrs)
            (data.subtitle as NSString).draw(at: CGPoint(x: 32, y: 40), withAttributes: subAttrs)

            // Top: Spectrum vs Load μ
            let specRect = CGRect(x: 72, y: 74, width: w - 130, height: 290)
            cg.setFillColor(CGColor(red: 0.985, green: 0.988, blue: 0.992, alpha: 1))
            cg.fill(specRect)
            cg.setStrokeColor(CGColor(red: 0.78, green: 0.80, blue: 0.84, alpha: 1))
            cg.setLineWidth(1.0)
            cg.stroke(specRect)

            let posix = Locale(identifier: "en_US_POSIX")
            let finiteMus = data.mus.filter(\.isFinite)
            var allVals: [Double] = []
            for s in data.ballSeries { for v in s where v.isFinite { allVals.append(v) } }
            for v in data.coneSeries where v.isFinite { allVals.append(v) }
            if !finiteMus.isEmpty && !allVals.isEmpty {
                let muMin = finiteMus.min()!
                let muMax = max(muMin + 1e-6, finiteMus.max()!)
                var yMin = min(0.0, allVals.min()!)
                var yMax = max(0.0, allVals.max()!)
                let yPad = max(1e-6, 0.12 * (yMax - yMin))
                yMin -= yPad
                yMax += yPad
                let ySpan = max(1e-9, yMax - yMin)

                func px(_ mu: Double) -> CGFloat { specRect.minX + CGFloat((mu - muMin) / (muMax - muMin)) * specRect.width }
                func py(_ v: Double) -> CGFloat { specRect.maxY - CGFloat((v - yMin) / ySpan) * specRect.height }

                // Zero reference line
                let y0 = py(0.0)
                cg.saveGState()
                cg.setStrokeColor(CGColor(red: 0.35, green: 0.38, blue: 0.44, alpha: 0.75))
                cg.setLineDash(phase: 0, lengths: [5, 4])
                cg.move(to: CGPoint(x: specRect.minX, y: y0))
                cg.addLine(to: CGPoint(x: specRect.maxX, y: y0))
                cg.strokePath()
                cg.restoreGState()

                // Active mu cursor
                if data.activeMu.isFinite && data.activeMu >= muMin && data.activeMu <= muMax {
                    let xa = px(data.activeMu)
                    cg.saveGState()
                    cg.setStrokeColor(CGColor(red: 0.15, green: 0.42, blue: 0.85, alpha: 0.7))
                    cg.setLineDash(phase: 0, lengths: [4, 3])
                    cg.move(to: CGPoint(x: xa, y: specRect.minY))
                    cg.addLine(to: CGPoint(x: xa, y: specRect.maxY))
                    cg.strokePath()
                    cg.restoreGState()
                }

                // max alpha right-axis cyan curve
                if data.maxAlphas.count == data.mus.count && data.mus.count >= 2 {
                    cg.saveGState()
                    cg.setStrokeColor(CGColor(red: 0.05, green: 0.62, blue: 0.78, alpha: 0.72))
                    cg.setLineWidth(1.4)
                    var startedA = false
                    for i in 0..<data.mus.count {
                        let mu = data.mus[i], a = data.maxAlphas[i]
                        guard mu.isFinite && a.isFinite else { startedA = false; continue }
                        let pt = CGPoint(x: px(mu), y: specRect.maxY - CGFloat(min(1.0, max(0.0, a))) * specRect.height)
                        if !startedA { cg.move(to: pt); startedA = true } else { cg.addLine(to: pt) }
                    }
                    cg.strokePath()
                    cg.restoreGState()
                    let cyanAttrs: [NSAttributedString.Key: Any] = [
                        .font: NSFont.monospacedSystemFont(ofSize: 8.5, weight: .regular),
                        .foregroundColor: NSColor(calibratedRed: 0.05, green: 0.56, blue: 0.72, alpha: 1.0)
                    ]
                    ("1.0" as NSString).draw(at: CGPoint(x: specRect.maxX + 6, y: specRect.minY - 4), withAttributes: cyanAttrs)
                    ("0.0" as NSString).draw(at: CGPoint(x: specRect.maxX + 6, y: specRect.maxY - 8), withAttributes: cyanAttrs)
                    ("max α" as NSString).draw(at: CGPoint(x: specRect.maxX + 6, y: specRect.midY - 5), withAttributes: cyanAttrs)
                }

                // Ball curves (green >= 0, red < 0)
                for (mIdx, series) in data.ballSeries.enumerated() {
                    let alphaLine: CGFloat = (mIdx == 0) ? 0.9 : 0.42
                    let lw: CGFloat = (mIdx == 0) ? 1.8 : 1.0
                    cg.setLineWidth(lw)
                    cg.setStrokeColor(CGColor(red: 0.22, green: 0.46, blue: 0.72, alpha: alphaLine))
                    var started = false
                    for i in 0..<min(data.mus.count, series.count) {
                        let mu = data.mus[i], v = series[i]
                        guard mu.isFinite && v.isFinite else { started = false; continue }
                        let pt = CGPoint(x: px(mu), y: py(v))
                        if !started { cg.move(to: pt); started = true } else { cg.addLine(to: pt) }
                    }
                    cg.strokePath()
                    for i in 0..<min(data.mus.count, series.count) {
                        let mu = data.mus[i], v = series[i]
                        guard mu.isFinite && v.isFinite else { continue }
                        let col = v < 0.0
                            ? CGColor(red: 0.82, green: 0.18, blue: 0.16, alpha: alphaLine)
                            : CGColor(red: 0.14, green: 0.58, blue: 0.30, alpha: alphaLine)
                        cg.setFillColor(col)
                        let r: CGFloat = (mIdx == 0) ? 2.8 : 1.9
                        cg.fillEllipse(in: CGRect(x: px(mu) - r, y: py(v) - r, width: 2 * r, height: 2 * r))
                    }
                }

                // Cone curve (amber >= 0, bright red < 0 diamonds)
                cg.setLineWidth(2.0)
                cg.setStrokeColor(CGColor(red: 0.88, green: 0.48, blue: 0.08, alpha: 0.92))
                var started = false
                for i in 0..<min(data.mus.count, data.coneSeries.count) {
                    let mu = data.mus[i], v = data.coneSeries[i]
                    guard mu.isFinite && v.isFinite else { started = false; continue }
                    let pt = CGPoint(x: px(mu), y: py(v))
                    if !started { cg.move(to: pt); started = true } else { cg.addLine(to: pt) }
                }
                cg.strokePath()
                for i in 0..<min(data.mus.count, data.coneSeries.count) {
                    let mu = data.mus[i], v = data.coneSeries[i]
                    guard mu.isFinite && v.isFinite else { continue }
                    let c = CGPoint(x: px(mu), y: py(v))
                    let d: CGFloat = 3.6
                    cg.setFillColor(v < 0.0
                        ? CGColor(red: 0.88, green: 0.10, blue: 0.12, alpha: 1)
                        : CGColor(red: 0.92, green: 0.52, blue: 0.06, alpha: 1))
                    cg.move(to: CGPoint(x: c.x, y: c.y - d))
                    cg.addLine(to: CGPoint(x: c.x + d, y: c.y))
                    cg.addLine(to: CGPoint(x: c.x, y: c.y + d))
                    cg.addLine(to: CGPoint(x: c.x - d, y: c.y))
                    cg.closePath()
                    cg.fillPath()
                }

                // Axis ticks
                (String(format: "%.3g", locale: posix, yMax) as NSString).draw(at: CGPoint(x: 16, y: specRect.minY - 5), withAttributes: tinyAttrs)
                ("0" as NSString).draw(at: CGPoint(x: 42, y: y0 - 5), withAttributes: tinyAttrs)
                (String(format: "%.3g", locale: posix, yMin) as NSString).draw(at: CGPoint(x: 16, y: specRect.maxY - 8), withAttributes: tinyAttrs)
                (String(format: "μ = %.4g", locale: posix, muMin) as NSString).draw(at: CGPoint(x: specRect.minX, y: specRect.maxY + 6), withAttributes: tinyAttrs)
                (String(format: "μ = %.4g", locale: posix, muMax) as NSString).draw(at: CGPoint(x: specRect.maxX - 72, y: specRect.maxY + 6), withAttributes: tinyAttrs)
                (data.axisLabel as NSString).draw(at: CGPoint(x: specRect.minX + 6, y: specRect.minY + 4), withAttributes: labelAttrs)
            } else if data.mus.isEmpty && data.activeMu.isFinite {
                let singleMsg = String(format: "Single-step inspection at μ = %.4g (run Scan Spectrum vs. μ for full curve)", locale: posix, data.activeMu)
                (singleMsg as NSString).draw(at: CGPoint(x: specRect.minX + 12, y: specRect.midY - 8), withAttributes: subAttrs)
            }

            // Bottom-left: Mode Cards (up to 6 cards in 3x2 grid)
            let gridRect = CGRect(x: 32, y: 400, width: 720, height: 328)
            let cards = Array(data.modeCards.prefix(6))
            let cols = 3
            let rows = max(1, (cards.count + cols - 1) / cols)
            let gap: CGFloat = 12
            let cellW = (gridRect.width - gap * CGFloat(cols - 1)) / CGFloat(cols)
            let cellH = (gridRect.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
            for (idx, card) in cards.enumerated() {
                let r = idx / cols
                let c = idx % cols
                let cr = CGRect(x: gridRect.minX + CGFloat(c) * (cellW + gap), y: gridRect.minY + CGFloat(r) * (cellH + gap), width: cellW, height: cellH)
                cg.setFillColor(CGColor(red: 0.97, green: 0.975, blue: 0.985, alpha: 1))
                cg.fill(cr)
                cg.setStrokeColor(CGColor(red: 0.80, green: 0.82, blue: 0.86, alpha: 1))
                cg.stroke(cr)
                (card.label as NSString).draw(at: CGPoint(x: cr.minX + 6, y: cr.minY + 4), withAttributes: labelAttrs)
                (card.valueText as NSString).draw(at: CGPoint(x: cr.minX + 6, y: cr.minY + 17), withAttributes: tinyAttrs)
                let plotR = cr.insetBy(dx: 8, dy: 8)
                let bodyR = CGRect(x: plotR.minX, y: cr.minY + 32, width: plotR.width, height: max(20, cr.maxY - cr.minY - 38))
                if let img = card.image {
                    let iw = CGFloat(img.width), ih = CGFloat(img.height)
                    let scale = min(bodyR.width / max(1, iw), bodyR.height / max(1, ih))
                    let dw = iw * scale, dh = ih * scale
                    let dr = CGRect(x: bodyR.midX - dw * 0.5, y: bodyR.midY - dh * 0.5, width: dw, height: dh)
                    cg.saveGState()
                    cg.translateBy(x: 0, y: dr.minY + dr.maxY)
                    cg.scaleBy(x: 1, y: -1)
                    cg.draw(img, in: dr)
                    cg.restoreGState()
                } else if let xs = card.profileX, let ys = card.profileY, xs.count >= 2, xs.count == ys.count {
                    let x0 = xs.min() ?? 0, x1 = max(x0 + 1e-9, xs.max() ?? 1)
                    let maxA = max(1e-6, ys.map { abs($0) }.max() ?? 1)
                    let y0Line = card.isNonNegative ? (bodyR.maxY - 6) : bodyR.midY
                    cg.setStrokeColor(CGColor(red: 0.65, green: 0.68, blue: 0.72, alpha: 0.8))
                    cg.move(to: CGPoint(x: bodyR.minX, y: y0Line))
                    cg.addLine(to: CGPoint(x: bodyR.maxX, y: y0Line))
                    cg.strokePath()
                    cg.setStrokeColor(card.isNonNegative
                        ? CGColor(red: 0.90, green: 0.45, blue: 0.08, alpha: 1)
                        : CGColor(red: 0.14, green: 0.52, blue: 0.45, alpha: 1))
                    cg.setLineWidth(1.6)
                    for i in 0..<xs.count {
                        let px = bodyR.minX + CGFloat((xs[i] - x0) / (x1 - x0)) * bodyR.width
                        let py = card.isNonNegative
                            ? (y0Line - CGFloat(ys[i] / maxA) * (bodyR.height - 14))
                            : (y0Line - CGFloat(ys[i] / maxA) * (bodyR.height * 0.42))
                        if i == 0 { cg.move(to: CGPoint(x: px, y: py)) } else { cg.addLine(to: CGPoint(x: px, y: py)) }
                    }
                    cg.strokePath()
                }
            }

            // Bottom-right: Energy Slice ΔE(h)
            let sliceBox = CGRect(x: 774, y: 400, width: w - 806, height: 328)
            cg.setFillColor(CGColor(red: 0.985, green: 0.988, blue: 0.992, alpha: 1))
            cg.fill(sliceBox)
            cg.setStrokeColor(CGColor(red: 0.78, green: 0.80, blue: 0.84, alpha: 1))
            cg.stroke(sliceBox)
            (data.sliceTitle as NSString).draw(at: CGPoint(x: sliceBox.minX + 10, y: sliceBox.minY + 8), withAttributes: labelAttrs)
            let sPlot = CGRect(x: sliceBox.minX + 34, y: sliceBox.minY + 34, width: sliceBox.width - 48, height: sliceBox.height - 64)
            let validPairs = zip(data.sliceH, data.sliceDeltaE).filter { $0.0.isFinite && $0.1.isFinite }
            if validPairs.count >= 2 {
                let hMin = validPairs.map(\.0).min()!
                let hMax = max(hMin + 1e-9, validPairs.map(\.0).max()!)
                let eVals = validPairs.map(\.1)
                var eMin = min(0.0, eVals.min()!)
                var eMax = max(0.0, eVals.max()!)
                let ePad = max(1e-8, 0.12 * (eMax - eMin))
                eMin -= ePad; eMax += ePad
                func spx(_ hv: Double) -> CGFloat { sPlot.minX + CGFloat((hv - hMin) / (hMax - hMin)) * sPlot.width }
                func spy(_ ev: Double) -> CGFloat { sPlot.maxY - CGFloat((ev - eMin) / max(1e-12, eMax - eMin)) * sPlot.height }
                cg.setStrokeColor(CGColor(red: 0.65, green: 0.68, blue: 0.72, alpha: 0.75))
                cg.move(to: CGPoint(x: sPlot.minX, y: spy(0)))
                cg.addLine(to: CGPoint(x: sPlot.maxX, y: spy(0)))
                cg.strokePath()
                cg.setStrokeColor(CGColor(red: 0.15, green: 0.42, blue: 0.85, alpha: 1))
                cg.setLineWidth(1.8)
                for (i, p) in validPairs.enumerated() {
                    let pt = CGPoint(x: spx(p.0), y: spy(p.1))
                    if i == 0 { cg.move(to: pt) } else { cg.addLine(to: pt) }
                }
                cg.strokePath()
                if data.sliceHOpt.isFinite {
                    let xo = spx(data.sliceHOpt)
                    cg.saveGState()
                    cg.clip(to: sPlot)
                    cg.setStrokeColor(CGColor(red: 0.88, green: 0.42, blue: 0.06, alpha: 0.9))
                    cg.setLineDash(phase: 0, lengths: [4, 3])
                    cg.move(to: CGPoint(x: xo, y: sPlot.minY))
                    cg.addLine(to: CGPoint(x: xo, y: sPlot.maxY))
                    cg.strokePath()
                    cg.restoreGState()
                    (String(format: "h_opt = %+.3g", locale: posix, data.sliceHOpt) as NSString).draw(at: CGPoint(x: sPlot.minX, y: sPlot.maxY + 8), withAttributes: tinyAttrs)
                }
            }
        }
        return asPDF ? makePDFData(pageSize: pageSize, drawFlipped: draw) : makePNGData(pageSize: pageSize, scale: 3.0, drawFlipped: draw)
    }
}
