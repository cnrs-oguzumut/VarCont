import SwiftUI
import AppKit
import CoreGraphics
import UniformTypeIdentifiers
import VarContCore

// MARK: - Colormaps

public enum SweepPlotColormap: String, CaseIterable, Identifiable, Codable, Sendable {
    case viridis = "Viridis"
    case plasma = "Plasma"
    case turbo = "Turbo"
    case categorical = "Categorical"

    public var id: String { rawValue }

    public func color(t rawT: Double, index: Int = 0) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        if self == .categorical {
            let palette: [(CGFloat, CGFloat, CGFloat)] = [
                (0.18, 0.53, 0.96), (0.95, 0.45, 0.21), (0.16, 0.72, 0.49), (0.76, 0.36, 0.90),
                (0.95, 0.76, 0.14), (0.90, 0.28, 0.42), (0.12, 0.73, 0.80), (0.62, 0.78, 0.24)
            ]
            return palette[abs(index) % palette.count]
        }
        let t = min(1.0, max(0.0, rawT.isFinite ? rawT : 0.5))
        let stops: [(CGFloat, CGFloat, CGFloat)]
        switch self {
        case .viridis:
            stops = [
                (0.267, 0.005, 0.329), (0.283, 0.141, 0.458), (0.254, 0.265, 0.530),
                (0.191, 0.407, 0.556), (0.128, 0.567, 0.551), (0.208, 0.718, 0.472),
                (0.565, 0.844, 0.262), (0.993, 0.906, 0.144)
            ]
        case .plasma:
            stops = [
                (0.050, 0.030, 0.528), (0.294, 0.012, 0.616), (0.494, 0.012, 0.659),
                (0.658, 0.134, 0.588), (0.798, 0.280, 0.470), (0.898, 0.436, 0.335),
                (0.973, 0.596, 0.200), (0.940, 0.975, 0.131)
            ]
        case .turbo:
            stops = [
                (0.190, 0.072, 0.232), (0.251, 0.349, 0.816), (0.094, 0.635, 0.945),
                (0.165, 0.847, 0.608), (0.525, 0.941, 0.251), (0.914, 0.816, 0.141),
                (0.976, 0.478, 0.094), (0.722, 0.086, 0.067)
            ]
        case .categorical:
            stops = [(0.18, 0.53, 0.96), (0.95, 0.45, 0.21)]
        }
        let scaled = CGFloat(t) * CGFloat(stops.count - 1)
        let lo = min(stops.count - 1, max(0, Int(floor(scaled))))
        let hi = min(stops.count - 1, lo + 1)
        let f = scaled - CGFloat(lo)
        let a = stops[lo]
        let b = stops[hi]
        return (a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f, a.2 + (b.2 - a.2) * f)
    }

    public func swiftUIColor(t: Double, index: Int = 0) -> Color {
        let c = color(t: t, index: index)
        return Color(red: c.r, green: c.g, blue: c.b)
    }
}

// MARK: - Shared Pure CGContext Helpers

private enum SweepCGDraw {
    static let posix = Locale(identifier: "en_US_POSIX")

    static func fmt(_ v: Double) -> String {
        guard v.isFinite else { return "—" }
        let av = abs(v)
        if av == 0 { return "0" }
        if av >= 1e4 || av < 1e-3 { return String(format: "%.2e", locale: posix, v) }
        if av >= 100 { return String(format: "%.1f", locale: posix, v) }
        if av >= 1 { return String(format: "%.3g", locale: posix, v) }
        return String(format: "%.3g", locale: posix, v)
    }

    static func drawText(
        _ text: String,
        at point: CGPoint,
        in cg: CGContext,
        size: CGFloat = 11,
        weight: NSFont.Weight = .regular,
        color: NSColor = NSColor(white: 0.85, alpha: 1.0),
        align: NSTextAlignment = .left,
        verticalCenter: Bool = true
    ) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let ns = text as NSString
        let sz = ns.size(withAttributes: attrs)
        var x = point.x
        if align == .center { x -= sz.width * 0.5 }
        else if align == .right { x -= sz.width }
        let y = verticalCenter ? (point.y - sz.height * 0.5) : point.y
        ns.draw(at: CGPoint(x: x, y: y), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
    }

    static func niceTicks(lo: Double, hi: Double, targetCount: Int = 5) -> [Double] {
        guard lo.isFinite && hi.isFinite && hi > lo else { return [lo] }
        let span = hi - lo
        let rawStep = span / Double(max(2, targetCount))
        let mag = pow(10.0, floor(log10(rawStep)))
        let norm = rawStep / mag
        let step: Double
        if norm <= 1.5 { step = 1.0 * mag }
        else if norm <= 3.5 { step = 2.0 * mag }
        else if norm <= 7.5 { step = 5.0 * mag }
        else { step = 10.0 * mag }
        let first = ceil(lo / step) * step
        var ticks: [Double] = []
        var v = first
        var guardN = 0
        while v <= hi + step * 1e-9 && guardN < 24 {
            ticks.append(abs(v) < step * 1e-10 ? 0.0 : v)
            v += step
            guardN += 1
        }
        return ticks.isEmpty ? [lo, hi] : ticks
    }

    static func drawColorbar(
        in cg: CGContext,
        rect: CGRect,
        colormap: SweepPlotColormap,
        lo: Double,
        hi: Double,
        title: String,
        lightTheme: Bool
    ) {
        let n = 64
        for i in 0..<n {
            let t = Double(i) / Double(n - 1)
            let c = colormap.color(t: t)
            cg.setFillColor(red: c.r, green: c.g, blue: c.b, alpha: 1.0)
            let y1 = rect.maxY - CGFloat(i + 1) / CGFloat(n) * rect.height
            let h = rect.height / CGFloat(n) + 0.6
            cg.fill(CGRect(x: rect.minX, y: y1, width: rect.width, height: h))
        }
        let border = lightTheme ? NSColor(white: 0.25, alpha: 0.8) : NSColor(white: 0.65, alpha: 0.6)
        let txtColor = lightTheme ? NSColor(white: 0.12, alpha: 1.0) : NSColor(white: 0.88, alpha: 1.0)
        cg.setStrokeColor(border.cgColor)
        cg.setLineWidth(0.75)
        cg.stroke(rect)

        drawText(title, at: CGPoint(x: rect.midX, y: rect.minY - 12), in: cg, size: 10.5, weight: .semibold, color: txtColor, align: .center)
        drawText(fmt(hi), at: CGPoint(x: rect.maxX + 6, y: rect.minY + 4), in: cg, size: 9.5, color: txtColor, align: .left)
        drawText(fmt(0.5 * (lo + hi)), at: CGPoint(x: rect.maxX + 6, y: rect.midY), in: cg, size: 9.5, color: txtColor, align: .left)
        drawText(fmt(lo), at: CGPoint(x: rect.maxX + 6, y: rect.maxY - 4), in: cg, size: 9.5, color: txtColor, align: .left)
    }

    @MainActor
    static func savePlotWithPanel(defaultName: String, isPDF: Bool, pageSize: CGSize, draw: (CGContext) -> Void, onStatus: @escaping (String) -> Void) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [isPDF ? .pdf : .png]
        panel.nameFieldStringValue = defaultName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data = isPDF
            ? VectorExporter.makePDFData(pageSize: pageSize, drawFlipped: draw)
            : VectorExporter.makePNGData(pageSize: pageSize, scale: 3.0, drawFlipped: draw)
        guard let data else {
            onStatus("Could not render plot export.")
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try data.write(to: url, options: .atomic)
            onStatus("Saved \(url.lastPathComponent)")
        } catch {
            onStatus("Export failed: \(error.localizedDescription)")
        }
    }
}

// MARK: - Overlaid Curves Plot

private struct OverlayCurveItem {
    let runID: UUID
    let label: String
    let branchLabel: String
    let depth: Int
    let paramT: Double
    let colorIndex: Int
    let points: [(x: Double, y: Double)]
}

private struct OverlayPlotScene {
    let curves: [OverlayCurveItem]
    let ensembleBand: SweepEnsembleBand?
    let xLabel: String
    let yLabel: String
    let colorbarTitle: String
    let paramLo: Double
    let paramHi: Double
    let showColorbar: Bool
    let colormap: SweepPlotColormap
    let selectedRunID: UUID?
    let hoveredRunID: UUID?
    let lightTheme: Bool

    func plotRect(for size: CGSize) -> CGRect {
        let rightPad: CGFloat = showColorbar ? 92 : 24
        return CGRect(x: 68, y: 24, width: max(80, size.width - 68 - rightPad), height: max(80, size.height - 24 - 46))
    }

    func bounds() -> (xLo: Double, xHi: Double, yLo: Double, yHi: Double)? {
        var xLo = Double.infinity, xHi = -Double.infinity
        var yLo = Double.infinity, yHi = -Double.infinity
        for c in curves {
            for p in c.points {
                if p.x < xLo { xLo = p.x }
                if p.x > xHi { xHi = p.x }
                if p.y < yLo { yLo = p.y }
                if p.y > yHi { yHi = p.y }
            }
        }
        if let band = ensembleBand {
            for p in band.points {
                let lo = p.meanY - p.stdY
                let hi = p.meanY + p.stdY
                if lo < yLo { yLo = lo }
                if hi > yHi { yHi = hi }
            }
        }
        guard xLo.isFinite && xHi.isFinite && yLo.isFinite && yHi.isFinite else { return nil }
        if xHi - xLo < 1e-12 { xLo -= 0.5; xHi += 0.5 }
        let yPad = max(1e-9, (yHi - yLo) * 0.08)
        if yHi - yLo < 1e-12 { yLo -= 0.5; yHi += 0.5 } else { yLo -= yPad; yHi += yPad }
        return (xLo, xHi, yLo, yHi)
    }

    func draw(in cg: CGContext, size: CGSize) {
        let bg = lightTheme ? NSColor.white : NSColor(red: 0.09, green: 0.10, blue: 0.12, alpha: 1.0)
        let gridCol = lightTheme ? NSColor(white: 0.85, alpha: 1.0) : NSColor(white: 0.24, alpha: 0.8)
        let axisCol = lightTheme ? NSColor(white: 0.25, alpha: 1.0) : NSColor(white: 0.55, alpha: 1.0)
        let txtCol = lightTheme ? NSColor(white: 0.10, alpha: 1.0) : NSColor(white: 0.86, alpha: 1.0)

        cg.setFillColor(bg.cgColor)
        cg.fill(CGRect(origin: .zero, size: size))

        let rect = plotRect(for: size)
        guard let b = bounds() else {
            SweepCGDraw.drawText("Run sweep to view overlaid curves", at: CGPoint(x: rect.midX, y: rect.midY), in: cg, size: 13, color: txtCol, align: .center)
            return
        }

        func mapX(_ x: Double) -> CGFloat { rect.minX + CGFloat((x - b.xLo) / (b.xHi - b.xLo)) * rect.width }
        func mapY(_ y: Double) -> CGFloat { rect.maxY - CGFloat((y - b.yLo) / (b.yHi - b.yLo)) * rect.height }

        // Grid + ticks
        let xTicks = SweepCGDraw.niceTicks(lo: b.xLo, hi: b.xHi)
        let yTicks = SweepCGDraw.niceTicks(lo: b.yLo, hi: b.yHi)
        cg.setStrokeColor(gridCol.cgColor)
        cg.setLineWidth(0.6)
        for tx in xTicks {
            let px = mapX(tx)
            cg.move(to: CGPoint(x: px, y: rect.minY))
            cg.addLine(to: CGPoint(x: px, y: rect.maxY))
            cg.strokePath()
            SweepCGDraw.drawText(SweepCGDraw.fmt(tx), at: CGPoint(x: px, y: rect.maxY + 12), in: cg, size: 10, color: txtCol, align: .center)
        }
        for ty in yTicks {
            let py = mapY(ty)
            cg.move(to: CGPoint(x: rect.minX, y: py))
            cg.addLine(to: CGPoint(x: rect.maxX, y: py))
            cg.strokePath()
            SweepCGDraw.drawText(SweepCGDraw.fmt(ty), at: CGPoint(x: rect.minX - 8, y: py), in: cg, size: 10, color: txtCol, align: .right)
        }

        // Zero axis highlight if inside range
        if b.yLo < 0 && b.yHi > 0 {
            let py0 = mapY(0)
            cg.setStrokeColor(axisCol.withAlphaComponent(0.55).cgColor)
            cg.setLineDash(phase: 0, lengths: [4, 4])
            cg.move(to: CGPoint(x: rect.minX, y: py0))
            cg.addLine(to: CGPoint(x: rect.maxX, y: py0))
            cg.strokePath()
            cg.setLineDash(phase: 0, lengths: [])
        }

        // Clip curves to plot box
        cg.saveGState()
        cg.clip(to: rect)

        // Ensemble ±1σ shaded band
        if let band = ensembleBand, band.points.count >= 2 {
            cg.beginPath()
            for (i, p) in band.points.enumerated() {
                let pt = CGPoint(x: mapX(p.x), y: mapY(p.meanY + p.stdY))
                if i == 0 { cg.move(to: pt) } else { cg.addLine(to: pt) }
            }
            for p in band.points.reversed() {
                cg.addLine(to: CGPoint(x: mapX(p.x), y: mapY(p.meanY - p.stdY)))
            }
            cg.closePath()
            let bandCol = lightTheme ? NSColor.systemBlue.withAlphaComponent(0.16) : NSColor(red: 0.25, green: 0.62, blue: 0.98, alpha: 0.22)
            cg.setFillColor(bandCol.cgColor)
            cg.fillPath()
        }

        // Individual curves — draw non-highlighted first, selected/hovered LAST so they stay on top
        let hasBand = (ensembleBand != nil)
        let orderedCurves = curves.sorted { a, b in
            let ah = (a.runID == selectedRunID || a.runID == hoveredRunID)
            let bh = (b.runID == selectedRunID || b.runID == hoveredRunID)
            if ah != bh { return !ah }
            return a.depth > b.depth
        }
        for c in orderedCurves {
            guard !c.points.isEmpty else { continue }
            let isSelected = (c.runID == selectedRunID)
            let isHovered = (c.runID == hoveredRunID)
            let isSecondary = (c.depth > 1)
            let col = colormap.color(t: c.paramT, index: c.colorIndex)
            let alpha: CGFloat
            if isSelected || isHovered { alpha = 1.0 }
            else if hasBand { alpha = 0.35 }
            else if hoveredRunID != nil { alpha = 0.42 }
            else { alpha = isSecondary ? 0.70 : 0.88 }
            let lw: CGFloat = (isSelected || isHovered) ? 2.8 : (hasBand ? 1.1 : (isSecondary ? 1.25 : 1.75))

            if c.points.count == 1 {
                let pt = CGPoint(x: mapX(c.points[0].x), y: mapY(c.points[0].y))
                let r: CGFloat = (isSelected || isHovered) ? 5.0 : 3.5
                cg.setFillColor(red: col.r, green: col.g, blue: col.b, alpha: alpha)
                cg.fillEllipse(in: CGRect(x: pt.x - r, y: pt.y - r, width: 2 * r, height: 2 * r))
                continue
            }

            cg.setStrokeColor(red: col.r, green: col.g, blue: col.b, alpha: alpha)
            cg.setLineWidth(lw)
            cg.setLineJoin(.round)
            if isSecondary {
                cg.setLineDash(phase: 0, lengths: [5, 3])
            } else {
                cg.setLineDash(phase: 0, lengths: [])
            }
            cg.beginPath()
            for (i, p) in c.points.enumerated() {
                let pt = CGPoint(x: mapX(p.x), y: mapY(p.y))
                if i == 0 { cg.move(to: pt) } else { cg.addLine(to: pt) }
            }
            cg.strokePath()
        }
        cg.setLineDash(phase: 0, lengths: [])

        // Bold mean curve for ensemble
        if let band = ensembleBand, band.points.count >= 2 {
            let meanCol = lightTheme ? NSColor.black : NSColor.white
            cg.setStrokeColor(meanCol.cgColor)
            cg.setLineWidth(2.4)
            cg.beginPath()
            for (i, p) in band.points.enumerated() {
                let pt = CGPoint(x: mapX(p.x), y: mapY(p.meanY))
                if i == 0 { cg.move(to: pt) } else { cg.addLine(to: pt) }
            }
            cg.strokePath()
        }

        cg.restoreGState()

        // Frame & axis titles
        cg.setStrokeColor(axisCol.cgColor)
        cg.setLineWidth(1.0)
        cg.stroke(rect)

        SweepCGDraw.drawText(xLabel, at: CGPoint(x: rect.midX, y: size.height - 14), in: cg, size: 11.5, weight: .semibold, color: txtCol, align: .center)
        cg.saveGState()
        cg.translateBy(x: 16, y: rect.midY)
        cg.rotate(by: -.pi * 0.5)
        SweepCGDraw.drawText(yLabel, at: .zero, in: cg, size: 11.5, weight: .semibold, color: txtCol, align: .center)
        cg.restoreGState()

        if showColorbar {
            let barRect = CGRect(x: rect.maxX + 18, y: rect.minY + 18, width: 14, height: max(40, rect.height - 32))
            SweepCGDraw.drawColorbar(in: cg, rect: barRect, colormap: colormap, lo: paramLo, hi: paramHi, title: colorbarTitle, lightTheme: lightTheme)
        }
    }

    func nearestRun(to location: CGPoint, in size: CGSize) -> (runID: UUID, label: String, branchLabel: String, x: Double, y: Double)? {
        let rect = plotRect(for: size)
        guard rect.contains(location), let b = bounds() else { return nil }
        func mapX(_ x: Double) -> CGFloat { rect.minX + CGFloat((x - b.xLo) / (b.xHi - b.xLo)) * rect.width }
        func mapY(_ y: Double) -> CGFloat { rect.maxY - CGFloat((y - b.yLo) / (b.yHi - b.yLo)) * rect.height }

        var bestDist = CGFloat(18.0)
        var best: (UUID, String, String, Double, Double)? = nil
        for c in curves {
            for p in c.points {
                let d = hypot(mapX(p.x) - location.x, mapY(p.y) - location.y)
                if d < bestDist {
                    bestDist = d
                    best = (c.runID, c.label, c.branchLabel, p.x, p.y)
                }
            }
        }
        return best
    }
}

public struct SweepOverlayPlotView: View {
    @Bindable var coordinator: ParameterSweepCoordinator
    let vm: StudioViewModel
    let openMainWindow: @MainActor @Sendable () -> Void

    @State private var hoveredInfo: (runID: UUID, label: String, branchLabel: String, x: Double, y: Double)? = nil

    private var selectableMeasures: [BifurcationMeasure] {
        coordinator.availableOverlayMeasures
    }

    private func buildScene(lightTheme: Bool) -> OverlayPlotScene {
        let visibleRuns = coordinator.runs.filter { $0.status.isCompleted && $0.isVisibleInPlots && $0.scalarTree != nil }
        let colorParamID: SweepParameterID? = {
            switch coordinator.mode {
            case .sweep1D: return coordinator.axis1.parameterID
            case .grid2D: return coordinator.gridOverlayColorByAxis2 ? coordinator.axis2.parameterID : coordinator.axis1.parameterID
            case .seedEnsemble: return coordinator.ensemble.seedParameterID
            case .customTable: return coordinator.customColumns.first
            }
        }()

        let numericVals: [Double] = visibleRuns.compactMap { r in
            guard let pid = colorParamID else { return nil }
            return r.parameterValues[pid]?.doubleValue
        }
        let pLo = numericVals.min() ?? 0.0
        let pHi = numericVals.max() ?? 1.0
        let hasContinuousColor = coordinator.plotColormap != .categorical && numericVals.count == visibleRuns.count && visibleRuns.count > 1 && (pHi - pLo) > 1e-12

        var curves: [OverlayCurveItem] = []
        for (i, r) in visibleRuns.enumerated() {
            guard let st = r.scalarTree else { continue }
            let branchCurves = st.allBranchCurvesXY(xMeasure: coordinator.plotXMeasure, yMeasure: coordinator.plotYMeasure)
            let t: Double
            if hasContinuousColor, let pid = colorParamID, let v = r.parameterValues[pid]?.doubleValue {
                t = (v - pLo) / (pHi - pLo)
            } else {
                t = visibleRuns.count > 1 ? Double(i) / Double(visibleRuns.count - 1) : 0.5
            }
            for bc in branchCurves {
                curves.append(OverlayCurveItem(
                    runID: r.id,
                    label: r.label,
                    branchLabel: bc.label,
                    depth: bc.depth,
                    paramT: t,
                    colorIndex: i,
                    points: bc.points
                ))
            }
        }

        let band: SweepEnsembleBand? = (coordinator.mode == .seedEnsemble && coordinator.showEnsembleBand && visibleRuns.count >= 2)
            ? SweepEnsembleAggregator.aggregateCurves(
                trees: visibleRuns.compactMap(\.scalarTree),
                xMeasure: coordinator.plotXMeasure,
                yMeasure: coordinator.plotYMeasure,
                nSamples: 200
            )
            : nil

        let cbTitle: String = {
            if let pid = colorParamID, let cfg = coordinator.baseConfig {
                return SweepParameterCatalog.descriptor(for: pid, in: cfg)?.symbol ?? pid.stableKey
            }
            return "Run"
        }()

        return OverlayPlotScene(
            curves: curves,
            ensembleBand: band,
            xLabel: coordinator.plotXMeasure.shortLabel(for: coordinator.activeFormulation, paramLabel: coordinator.activeParamLabel),
            yLabel: coordinator.plotYMeasure.shortLabel(for: coordinator.activeFormulation, paramLabel: coordinator.activeParamLabel),
            colorbarTitle: cbTitle,
            paramLo: pLo,
            paramHi: pHi,
            showColorbar: hasContinuousColor,
            colormap: coordinator.plotColormap,
            selectedRunID: coordinator.selectedRunID,
            hoveredRunID: hoveredInfo?.runID,
            lightTheme: lightTheme
        )
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Y:").font(.caption.bold()).foregroundStyle(.secondary)
                Picker("", selection: $coordinator.plotYMeasure) {
                    ForEach(selectableMeasures) { m in
                        Text(m.shortLabel(for: coordinator.activeFormulation, paramLabel: coordinator.activeParamLabel)).tag(m)
                    }
                }
                .labelsHidden().frame(width: 120)

                Text("vs X:").font(.caption.bold()).foregroundStyle(.secondary)
                Picker("", selection: $coordinator.plotXMeasure) {
                    ForEach(selectableMeasures) { m in
                        Text(m.shortLabel(for: coordinator.activeFormulation, paramLabel: coordinator.activeParamLabel)).tag(m)
                    }
                }
                .labelsHidden().frame(width: 110)

                Picker("", selection: $coordinator.plotColormap) {
                    ForEach(SweepPlotColormap.allCases) { cm in Text(cm.rawValue).tag(cm) }
                }
                .labelsHidden().frame(width: 105)

                if coordinator.mode == .seedEnsemble {
                    Toggle("Mean ±1σ", isOn: $coordinator.showEnsembleBand)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                } else if coordinator.mode == .grid2D {
                    Toggle("Color Axis 2", isOn: $coordinator.gridOverlayColorByAxis2)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }

                Spacer()

                if let selID = coordinator.selectedRunID,
                   let selRun = coordinator.runs.first(where: { $0.id == selID && $0.status.isCompleted }) {
                    Button {
                        coordinator.openRunInMainStudio(selRun, vm: vm, openMainWindow: openMainWindow)
                    } label: {
                        Label("Open in Studio", systemImage: "arrow.up.right.square")
                    }
                    .controlSize(.small)
                    .disabled(!selRun.hasFullSpatialFields)
                }

                Menu {
                    Button("Export PDF (Publication)…") {
                        let scene = buildScene(lightTheme: true)
                        let sz = CGSize(width: 720, height: 460)
                        SweepCGDraw.savePlotWithPanel(defaultName: "sweep_overlay.pdf", isPDF: true, pageSize: sz, draw: { scene.draw(in: $0, size: sz) }) {
                            coordinator.exportStatus = $0
                        }
                    }
                    Button("Export PNG (3×)…") {
                        let scene = buildScene(lightTheme: false)
                        let sz = CGSize(width: 720, height: 460)
                        SweepCGDraw.savePlotWithPanel(defaultName: "sweep_overlay.png", isPDF: false, pageSize: sz, draw: { scene.draw(in: $0, size: sz) }) {
                            coordinator.exportStatus = $0
                        }
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 24)
                .help("Export overlaid curves as PDF or PNG")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)

            Divider()

            GeometryReader { geo in
                let scene = buildScene(lightTheme: false)
                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        ctx.withCGContext { cg in
                            scene.draw(in: cg, size: size)
                        }
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc):
                            hoveredInfo = scene.nearestRun(to: loc, in: geo.size)
                        case .ended:
                            hoveredInfo = nil
                        }
                    }
                    .onTapGesture { loc in
                        if let hit = scene.nearestRun(to: loc, in: geo.size) {
                            coordinator.selectedRunID = hit.runID
                        }
                    }

                    if let info = hoveredInfo {
                        let brTag = info.branchLabel.isEmpty ? "" : " [\(info.branchLabel)]"
                        Text("\(info.label)\(brTag)  ·  x=\(SweepCGDraw.fmt(info.x))  y=\(SweepCGDraw.fmt(info.y))")
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
                            .padding(.leading, 76)
                            .padding(.top, 28)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
    }
}

// MARK: - Metric Plot / 2D Phase-Diagram Heatmap

private struct Metric1DPoint {
    let runID: UUID
    let label: String
    let x: Double
    let y: Double
}

private struct HeatmapCell {
    let runID: UUID
    let ix: Int
    let iy: Int
    let label: String
    let value: Double
    let xLabel: String
    let yLabel: String
}

private struct MetricPlotScene {
    let isHeatmap: Bool
    let isEnsemble: Bool
    let ensembleStats: SweepMetricStats?
    let points1D: [Metric1DPoint]
    let heatmapCells: [HeatmapCell]
    let xLabels: [String]
    let yLabels: [String]
    let xTitle: String
    let yTitle: String
    let metricTitle: String
    let logX: Bool
    let colormap: SweepPlotColormap
    let selectedRunID: UUID?
    let hoveredRunID: UUID?
    let lightTheme: Bool
    let fitKind: SweepFitModelKind
    let contourMode: SweepHeatmapContourMode
    let contourThreshold: Double

    func plotRect(for size: CGSize) -> CGRect {
        let rightPad: CGFloat = isHeatmap ? 94 : 26
        return CGRect(x: 74, y: 26, width: max(80, size.width - 74 - rightPad), height: max(80, size.height - 26 - 48))
    }

    func draw(in cg: CGContext, size: CGSize) {
        let bg = lightTheme ? NSColor.white : NSColor(red: 0.09, green: 0.10, blue: 0.12, alpha: 1.0)
        let txtCol = lightTheme ? NSColor(white: 0.10, alpha: 1.0) : NSColor(white: 0.86, alpha: 1.0)
        let axisCol = lightTheme ? NSColor(white: 0.25, alpha: 1.0) : NSColor(white: 0.55, alpha: 1.0)
        let gridCol = lightTheme ? NSColor(white: 0.86, alpha: 1.0) : NSColor(white: 0.24, alpha: 0.8)

        cg.setFillColor(bg.cgColor)
        cg.fill(CGRect(origin: .zero, size: size))
        let rect = plotRect(for: size)

        if isHeatmap {
            drawHeatmap(in: cg, size: size, rect: rect, txtCol: txtCol, axisCol: axisCol)
        } else {
            draw1D(in: cg, size: size, rect: rect, txtCol: txtCol, axisCol: axisCol, gridCol: gridCol)
        }
    }

    private func drawHeatmap(in cg: CGContext, size: CGSize, rect: CGRect, txtCol: NSColor, axisCol: NSColor) {
        let nx = max(1, xLabels.count)
        let ny = max(1, yLabels.count)
        let finiteVals = heatmapCells.map(\.value).filter(\.isFinite)
        guard let vLo = finiteVals.min(), let vHi = finiteVals.max() else {
            SweepCGDraw.drawText("Run 2D Grid sweep to view phase diagram", at: CGPoint(x: rect.midX, y: rect.midY), in: cg, size: 13, color: txtCol, align: .center)
            return
        }
        let span = max(1e-12, vHi - vLo)
        let cw = rect.width / CGFloat(nx)
        let ch = rect.height / CGFloat(ny)
        let showAnnotations = (nx <= 10 && ny <= 10)

        for cell in heatmapCells {
            let rx = rect.minX + CGFloat(cell.ix) * cw
            let ry = rect.maxY - CGFloat(cell.iy + 1) * ch
            let cellRect = CGRect(x: rx, y: ry, width: cw, height: ch)
            if cell.value.isFinite {
                let t = (cell.value - vLo) / span
                let col = colormap.color(t: t)
                cg.setFillColor(red: col.r, green: col.g, blue: col.b, alpha: 1.0)
                cg.fill(cellRect)
                if showAnnotations {
                    let lum = 0.299 * col.r + 0.587 * col.g + 0.114 * col.b
                    let annotCol = lum > 0.55 ? NSColor(white: 0.08, alpha: 1.0) : NSColor(white: 0.96, alpha: 1.0)
                    SweepCGDraw.drawText(SweepCGDraw.fmt(cell.value), at: CGPoint(x: cellRect.midX, y: cellRect.midY), in: cg, size: 10, weight: .semibold, color: annotCol, align: .center)
                }
            } else {
                cg.setFillColor(gray: 0.2, alpha: 0.4)
                cg.fill(cellRect)
            }
            if cell.runID == selectedRunID || cell.runID == hoveredRunID {
                cg.setStrokeColor(NSColor.white.cgColor)
                cg.setLineWidth(2.4)
                cg.stroke(cellRect.insetBy(dx: 1.2, dy: 1.2))
            }
        }

        cg.setStrokeColor(axisCol.cgColor)
        cg.setLineWidth(1.0)
        cg.stroke(rect)

        // Marching-squares iso-contour / regime-boundary overlay
        if contourMode != .off && nx >= 2 && ny >= 2 {
            var grid = [[Double]](repeating: [Double](repeating: .nan, count: nx), count: ny)
            for cell in heatmapCells where cell.iy >= 0 && cell.iy < ny && cell.ix >= 0 && cell.ix < nx {
                grid[cell.iy][cell.ix] = cell.value
            }
            let levels: [Double] = (contourMode == .auto)
                ? SweepHeatmapContourExtractor.autoLevels(grid: grid, count: 5)
                : (contourThreshold.isFinite ? [contourThreshold] : [])
            let contours = SweepHeatmapContourExtractor.extractContours(grid: grid, levels: levels)
            let isThresh = (contourMode == .threshold)
            cg.saveGState()
            cg.clip(to: rect)
            for contour in contours {
                // Dark halo for contrast on bright viridis/turbo cells
                cg.setStrokeColor(NSColor.black.withAlphaComponent(0.60).cgColor)
                cg.setLineWidth(isThresh ? 3.8 : 2.2)
                if isThresh { cg.setLineDash(phase: 0, lengths: [7, 4]) }
                cg.beginPath()
                for seg in contour.segments {
                    let p0 = CGPoint(x: rect.minX + CGFloat(seg.0.0) * cw, y: rect.maxY - CGFloat(seg.0.1) * ch)
                    let p1 = CGPoint(x: rect.minX + CGFloat(seg.1.0) * cw, y: rect.maxY - CGFloat(seg.1.1) * ch)
                    cg.move(to: p0)
                    cg.addLine(to: p1)
                }
                cg.strokePath()

                cg.setStrokeColor((isThresh ? NSColor.systemYellow : NSColor.white).withAlphaComponent(0.95).cgColor)
                cg.setLineWidth(isThresh ? 2.0 : 1.1)
                cg.beginPath()
                for seg in contour.segments {
                    let p0 = CGPoint(x: rect.minX + CGFloat(seg.0.0) * cw, y: rect.maxY - CGFloat(seg.0.1) * ch)
                    let p1 = CGPoint(x: rect.minX + CGFloat(seg.1.0) * cw, y: rect.maxY - CGFloat(seg.1.1) * ch)
                    cg.move(to: p0)
                    cg.addLine(to: p1)
                }
                cg.strokePath()
                cg.setLineDash(phase: 0, lengths: [])

                if let mid = contour.segments.element(at: contour.segments.count / 2) {
                    let rawMX = rect.minX + CGFloat(0.5 * (mid.0.0 + mid.1.0)) * cw
                    let rawMY = rect.maxY - CGFloat(0.5 * (mid.0.1 + mid.1.1)) * ch
                    let txt = SweepCGDraw.fmt(contour.value)
                    let font = NSFont.systemFont(ofSize: 8.5, weight: .semibold)
                    let txtSize = (txt as NSString).size(withAttributes: [.font: font])
                    let pw = max(24, txtSize.width + 8)
                    let ph: CGFloat = 14
                    let inner = rect.insetBy(dx: 4, dy: 4)
                    let mx = min(max(inner.minX + pw * 0.5, rawMX), max(inner.minX + pw * 0.5, inner.maxX - pw * 0.5))
                    let my = min(max(inner.minY + ph * 0.5, rawMY), max(inner.minY + ph * 0.5, inner.maxY - ph * 0.5))
                    let pill = CGRect(x: mx - pw * 0.5, y: my - ph * 0.5, width: pw, height: ph)
                    cg.setFillColor(NSColor.black.withAlphaComponent(0.68).cgColor)
                    cg.fill(pill)
                    SweepCGDraw.drawText(txt, at: CGPoint(x: mx, y: my), in: cg, size: 8.5, weight: .semibold, color: isThresh ? .systemYellow : .white, align: .center)
                }
            }
            cg.restoreGState()
        }

        for (ix, lbl) in xLabels.enumerated() {
            let stride = max(1, Int(ceil(Double(nx) / 10.0)))
            if ix % stride == 0 || ix == nx - 1 {
                SweepCGDraw.drawText(lbl, at: CGPoint(x: rect.minX + (CGFloat(ix) + 0.5) * cw, y: rect.maxY + 12), in: cg, size: 9.5, color: txtCol, align: .center)
            }
        }
        for (iy, lbl) in yLabels.enumerated() {
            let stride = max(1, Int(ceil(Double(ny) / 10.0)))
            if iy % stride == 0 || iy == ny - 1 {
                SweepCGDraw.drawText(lbl, at: CGPoint(x: rect.minX - 8, y: rect.maxY - (CGFloat(iy) + 0.5) * ch), in: cg, size: 9.5, color: txtCol, align: .right)
            }
        }

        SweepCGDraw.drawText(xTitle, at: CGPoint(x: rect.midX, y: size.height - 14), in: cg, size: 11.5, weight: .semibold, color: txtCol, align: .center)
        cg.saveGState()
        cg.translateBy(x: 16, y: rect.midY)
        cg.rotate(by: -.pi * 0.5)
        SweepCGDraw.drawText(yTitle, at: .zero, in: cg, size: 11.5, weight: .semibold, color: txtCol, align: .center)
        cg.restoreGState()

        let barRect = CGRect(x: rect.maxX + 18, y: rect.minY + 18, width: 14, height: max(40, rect.height - 32))
        SweepCGDraw.drawColorbar(in: cg, rect: barRect, colormap: colormap, lo: vLo, hi: vHi, title: metricTitle, lightTheme: lightTheme)
    }

    private func bounds1D(valid: [Metric1DPoint]) -> (xLo: Double, xHi: Double, yLo: Double, yHi: Double)? {
        guard !valid.isEmpty else { return nil }
        let txVals = valid.map { logX ? log10($0.x) : $0.x }
        var xLo = txVals.min()!, xHi = txVals.max()!
        var yLo = valid.map(\.y).min()!, yHi = valid.map(\.y).max()!
        if let st = ensembleStats {
            yLo = min(yLo, st.mean - st.std)
            yHi = max(yHi, st.mean + st.std)
        }
        if xHi - xLo < 1e-12 { xLo -= 0.5; xHi += 0.5 } else { let p = (xHi - xLo) * 0.06; xLo -= p; xHi += p }
        if yHi - yLo < 1e-12 { yLo -= 0.5; yHi += 0.5 } else { let p = (yHi - yLo) * 0.1; yLo -= p; yHi += p }
        return (xLo, xHi, yLo, yHi)
    }

    private func draw1D(in cg: CGContext, size: CGSize, rect: CGRect, txtCol: NSColor, axisCol: NSColor, gridCol: NSColor) {
        let valid = points1D.filter { $0.x.isFinite && $0.y.isFinite && (!logX || $0.x > 0) }
        guard !valid.isEmpty, let b = bounds1D(valid: valid) else {
            SweepCGDraw.drawText("Run sweep to view metric vs parameter", at: CGPoint(x: rect.midX, y: rect.midY), in: cg, size: 13, color: txtCol, align: .center)
            return
        }
        let sorted = valid.sorted { $0.x < $1.x }
        let xLo = b.xLo, xHi = b.xHi, yLo = b.yLo, yHi = b.yHi

        func mapX(_ x: Double) -> CGFloat {
            let tx = logX ? log10(x) : x
            return rect.minX + CGFloat((tx - xLo) / (xHi - xLo)) * rect.width
        }
        func mapY(_ y: Double) -> CGFloat { rect.maxY - CGFloat((y - yLo) / (yHi - yLo)) * rect.height }

        let xTicks = SweepCGDraw.niceTicks(lo: xLo, hi: xHi)
        let yTicks = SweepCGDraw.niceTicks(lo: yLo, hi: yHi)
        cg.setStrokeColor(gridCol.cgColor)
        cg.setLineWidth(0.6)
        for tx in xTicks {
            let px = rect.minX + CGFloat((tx - xLo) / (xHi - xLo)) * rect.width
            cg.move(to: CGPoint(x: px, y: rect.minY))
            cg.addLine(to: CGPoint(x: px, y: rect.maxY))
            cg.strokePath()
            let lbl = SweepCGDraw.fmt(logX ? pow(10.0, tx) : tx)
            SweepCGDraw.drawText(lbl, at: CGPoint(x: px, y: rect.maxY + 12), in: cg, size: 10, color: txtCol, align: .center)
        }
        for ty in yTicks {
            let py = mapY(ty)
            cg.move(to: CGPoint(x: rect.minX, y: py))
            cg.addLine(to: CGPoint(x: rect.maxX, y: py))
            cg.strokePath()
            SweepCGDraw.drawText(SweepCGDraw.fmt(ty), at: CGPoint(x: rect.minX - 8, y: py), in: cg, size: 10, color: txtCol, align: .right)
        }

        cg.saveGState()
        cg.clip(to: rect)

        let lineCol = lightTheme ? NSColor.systemBlue : NSColor(red: 0.25, green: 0.65, blue: 0.98, alpha: 1.0)
        if isEnsemble, let st = ensembleStats {
            // Shaded ±1σ band and horizontal mean line across seed realizations (no connecting polyline!)
            let yTop = mapY(st.mean + st.std)
            let yBot = mapY(st.mean - st.std)
            let yMean = mapY(st.mean)
            cg.setFillColor(lineCol.withAlphaComponent(0.18).cgColor)
            cg.fill(CGRect(x: rect.minX, y: yTop, width: rect.width, height: max(1, yBot - yTop)))
            cg.setStrokeColor(lineCol.cgColor)
            cg.setLineWidth(1.8)
            cg.setLineDash(phase: 0, lengths: [6, 4])
            cg.move(to: CGPoint(x: rect.minX, y: yMean))
            cg.addLine(to: CGPoint(x: rect.maxX, y: yMean))
            cg.strokePath()
            cg.setLineDash(phase: 0, lengths: [])
        } else {
            cg.setStrokeColor(lineCol.cgColor)
            cg.setLineWidth(2.0)
            cg.beginPath()
            for (i, p) in sorted.enumerated() {
                let pt = CGPoint(x: mapX(p.x), y: mapY(p.y))
                if i == 0 { cg.move(to: pt) } else { cg.addLine(to: pt) }
            }
            cg.strokePath()
        }

        for p in sorted {
            let pt = CGPoint(x: mapX(p.x), y: mapY(p.y))
            let isSel = (p.runID == selectedRunID || p.runID == hoveredRunID)
            let r: CGFloat = isSel ? 6.5 : 4.5
            cg.setFillColor((isSel ? NSColor.systemOrange : lineCol).cgColor)
            cg.fillEllipse(in: CGRect(x: pt.x - r, y: pt.y - r, width: 2 * r, height: 2 * r))
            cg.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
            cg.setLineWidth(1.2)
            cg.strokeEllipse(in: CGRect(x: pt.x - r, y: pt.y - r, width: 2 * r, height: 2 * r))
        }

        var activeFit: SweepCurveFitResult? = nil
        if !isEnsemble && fitKind != .none,
           let fit = SweepAnalyticsFitter.fit(kind: fitKind, xs: sorted.map(\.x), ys: sorted.map(\.y)) {
            activeFit = fit
            let domLoRaw = logX ? pow(10.0, xLo) : xLo
            let domHi = logX ? pow(10.0, xHi) : xHi
            // Never extrapolate power/invSqrt below positive data domain into near-zero singularity (prevents CG dash freeze).
            let minPosX = sorted.first(where: { $0.x > 0 })?.x ?? domLoRaw
            let domLo: Double = (fitKind == .powerLaw || fitKind == .inverseSqrt)
                ? max(domLoRaw, minPosX)
                : (logX ? max(domLoRaw, minPosX) : domLoRaw)
            let samples = fit.sampleCurve(xMin: domLo, xMax: max(domHi, sorted.last!.x), logX: logX, count: 96)
            if samples.count >= 2 {
                let yBandLo = yLo - 2.0 * (yHi - yLo)
                let yBandHi = yHi + 2.0 * (yHi - yLo)
                let fitCol = lightTheme ? NSColor.systemRed : NSColor(red: 1.0, green: 0.62, blue: 0.18, alpha: 0.96)
                cg.setStrokeColor(fitCol.cgColor)
                cg.setLineWidth(2.0)
                cg.setLineDash(phase: 0, lengths: [6, 4])
                cg.beginPath()
                var penDown = false
                for sp in samples {
                    guard sp.0.isFinite, sp.1.isFinite, (!logX || sp.0 > 0), sp.1 >= yBandLo, sp.1 <= yBandHi else {
                        penDown = false
                        continue
                    }
                    let pt = CGPoint(x: mapX(sp.0), y: mapY(sp.1))
                    guard pt.x.isFinite && pt.y.isFinite else { penDown = false; continue }
                    if !penDown { cg.move(to: pt); penDown = true } else { cg.addLine(to: pt) }
                }
                cg.strokePath()
                cg.setLineDash(phase: 0, lengths: [])
            }
        }

        cg.restoreGState()

        cg.setStrokeColor(axisCol.cgColor)
        cg.setLineWidth(1.0)
        cg.stroke(rect)

        if !isEnsemble && fitKind != .none {
            let badgeText: String
            let strokeCol: NSColor
            if let fit = activeFit {
                let r2Str = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), fit.rSquared)
                badgeText = "\(fit.formulaLabel)   R² = \(r2Str)"
                strokeCol = lightTheme ? .systemRed : .systemOrange
            } else {
                badgeText = "Fit N/A for current data"
                strokeCol = .secondaryLabelColor
            }
            let font = NSFont.systemFont(ofSize: 10, weight: .semibold)
            let measured = (badgeText as NSString).size(withAttributes: [.font: font])
            let bw = min(rect.width - 12, max(120, measured.width + 18))
            let bx = max(rect.minX + 6, rect.maxX - bw - 8)
            let badgeRect = CGRect(x: bx, y: rect.minY + 8, width: bw, height: 22)
            let bFill = lightTheme ? NSColor.white.withAlphaComponent(0.92) : NSColor.black.withAlphaComponent(0.70)
            cg.setFillColor(bFill.cgColor)
            let path = CGPath(roundedRect: badgeRect, cornerWidth: 5, cornerHeight: 5, transform: nil)
            cg.addPath(path)
            cg.fillPath()
            cg.setStrokeColor(strokeCol.withAlphaComponent(0.75).cgColor)
            cg.setLineWidth(1.0)
            cg.addPath(path)
            cg.strokePath()
            SweepCGDraw.drawText(badgeText, at: CGPoint(x: badgeRect.midX, y: badgeRect.midY), in: cg, size: 10, weight: .semibold, color: strokeCol, align: .center)
        }

        SweepCGDraw.drawText(logX ? "log \(xTitle)" : xTitle, at: CGPoint(x: rect.midX, y: size.height - 14), in: cg, size: 11.5, weight: .semibold, color: txtCol, align: .center)
        cg.saveGState()
        cg.translateBy(x: 16, y: rect.midY)
        cg.rotate(by: -.pi * 0.5)
        SweepCGDraw.drawText(metricTitle, at: .zero, in: cg, size: 11.5, weight: .semibold, color: txtCol, align: .center)
        cg.restoreGState()
    }

    func hitTest(location: CGPoint, in size: CGSize) -> (runID: UUID, label: String, value: Double)? {
        let rect = plotRect(for: size)
        guard rect.contains(location) else { return nil }
        if isHeatmap {
            let nx = max(1, xLabels.count)
            let ny = max(1, yLabels.count)
            let ix = min(nx - 1, max(0, Int((location.x - rect.minX) / (rect.width / CGFloat(nx)))))
            let iy = min(ny - 1, max(0, Int((rect.maxY - location.y) / (rect.height / CGFloat(ny)))))
            if let cell = heatmapCells.first(where: { $0.ix == ix && $0.iy == iy }) {
                return (cell.runID, cell.label, cell.value)
            }
            return nil
        } else {
            let valid = points1D.filter { $0.x.isFinite && $0.y.isFinite && (!logX || $0.x > 0) }
            guard let b = bounds1D(valid: valid) else { return nil }
            let xLo = b.xLo, xHi = b.xHi, yLo = b.yLo, yHi = b.yHi
            var bestDist: CGFloat = 22
            var best: (UUID, String, Double)? = nil
            for p in valid {
                let tx = logX ? log10(p.x) : p.x
                let px = rect.minX + CGFloat((tx - xLo) / (xHi - xLo)) * rect.width
                let py = rect.maxY - CGFloat((p.y - yLo) / (yHi - yLo)) * rect.height
                let d = hypot(px - location.x, py - location.y)
                if d < bestDist { bestDist = d; best = (p.runID, p.label, p.y) }
            }
            return best
        }
    }
}

public struct SweepMetricPlotView: View {
    @Bindable var coordinator: ParameterSweepCoordinator
    let vm: StudioViewModel
    let openMainWindow: @MainActor @Sendable () -> Void

    @State private var hoveredInfo: (runID: UUID, label: String, value: Double)? = nil

    private func buildScene(lightTheme: Bool) -> MetricPlotScene {
        let metric = coordinator.plotMetric
        let metricTitle = metric.shortLabel(for: coordinator.activeFormulation, paramLabel: coordinator.activeParamLabel)
        let isHeatmap = (coordinator.mode == .grid2D)

        if isHeatmap {
            let xID = coordinator.axis1.parameterID
            let yID = coordinator.axis2.parameterID
            let xDesc = coordinator.baseConfig.flatMap { SweepParameterCatalog.descriptor(for: xID, in: $0) }
            let yDesc = coordinator.baseConfig.flatMap { SweepParameterCatalog.descriptor(for: yID, in: $0) }
            var xLblsByIx: [Int: String] = [:]
            var yLblsByIy: [Int: String] = [:]
            var cells: [HeatmapCell] = []
            for r in coordinator.runs {
                guard let gc = r.gridCoord else { continue }
                let xl = r.parameterValues[xID]?.displayString ?? "\(gc.ix)"
                let yl = r.parameterValues[yID]?.displayString ?? "\(gc.iy)"
                xLblsByIx[gc.ix] = xl
                yLblsByIy[gc.iy] = yl
                let val = r.summary.map { metric.value(from: $0) } ?? .nan
                cells.append(HeatmapCell(runID: r.id, ix: gc.ix, iy: gc.iy, label: r.label, value: val, xLabel: xl, yLabel: yl))
            }
            let maxIx = (xLblsByIx.keys.max() ?? 0)
            let maxIy = (yLblsByIy.keys.max() ?? 0)
            let xLabels = (0...maxIx).map { xLblsByIx[$0] ?? "\($0)" }
            let yLabels = (0...maxIy).map { yLblsByIy[$0] ?? "\($0)" }
            return MetricPlotScene(
                isHeatmap: true,
                isEnsemble: false,
                ensembleStats: nil,
                points1D: [],
                heatmapCells: cells,
                xLabels: xLabels,
                yLabels: yLabels,
                xTitle: xDesc?.symbol ?? xID.stableKey,
                yTitle: yDesc?.symbol ?? yID.stableKey,
                metricTitle: metricTitle,
                logX: false,
                colormap: coordinator.plotColormap == .categorical ? .viridis : coordinator.plotColormap,
                selectedRunID: coordinator.selectedRunID,
                hoveredRunID: hoveredInfo?.runID,
                lightTheme: lightTheme,
                fitKind: .none,
                contourMode: coordinator.heatmapContourMode,
                contourThreshold: coordinator.heatmapThresholdValue
            )
        } else {
            let xID = coordinator.activeParameterColumns.first
            let xTitle = xID.flatMap { id in coordinator.baseConfig.flatMap { SweepParameterCatalog.descriptor(for: id, in: $0)?.symbol } } ?? "Run #"
            let visibleCompleted = coordinator.runs.filter { $0.status.isCompleted && $0.isVisibleInPlots && $0.summary != nil }
            let pts: [Metric1DPoint] = visibleCompleted.compactMap { r in
                guard let s = r.summary else { return nil }
                let x = xID.flatMap { r.parameterValues[$0]?.doubleValue } ?? Double(r.index + 1)
                return Metric1DPoint(runID: r.id, label: r.label, x: x, y: metric.value(from: s))
            }
            let isEns = (coordinator.mode == .seedEnsemble)
            let stats = isEns ? SweepEnsembleAggregator.aggregateSummaries(visibleCompleted.compactMap(\.summary))[metric] : nil
            return MetricPlotScene(
                isHeatmap: false,
                isEnsemble: isEns,
                ensembleStats: stats,
                points1D: pts,
                heatmapCells: [],
                xLabels: [],
                yLabels: [],
                xTitle: xTitle,
                yTitle: metricTitle,
                metricTitle: metricTitle,
                logX: !isEns && coordinator.plotLogX,
                colormap: coordinator.plotColormap,
                selectedRunID: coordinator.selectedRunID,
                hoveredRunID: hoveredInfo?.runID,
                lightTheme: lightTheme,
                fitKind: isEns ? .none : coordinator.plotFitKind,
                contourMode: .off,
                contourThreshold: 0.0
            )
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Metric:").font(.caption.bold()).foregroundStyle(.secondary)
                Picker("", selection: $coordinator.plotMetric) {
                    ForEach(coordinator.availableMetrics) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .labelsHidden().frame(width: 210)

                if coordinator.mode == .seedEnsemble {
                    let visSummaries = coordinator.runs.filter { $0.status.isCompleted && $0.isVisibleInPlots }.compactMap(\.summary)
                    if let st = SweepEnsembleAggregator.aggregateSummaries(visSummaries)[coordinator.plotMetric] {
                        Text("μ=\(SweepCGDraw.fmt(st.mean)) ± \(SweepCGDraw.fmt(st.std)) (n=\(st.count))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                } else if coordinator.mode != .grid2D {
                    Toggle("Log X", isOn: $coordinator.plotLogX)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                    Divider().frame(height: 14)
                    Text("Fit:").font(.caption).foregroundStyle(.secondary)
                    Picker("", selection: $coordinator.plotFitKind) {
                        ForEach(SweepFitModelKind.allCases) { fk in
                            Text(fk.rawValue).tag(fk)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 126)
                } else {
                    Picker("", selection: Binding(
                        get: { coordinator.plotColormap == .categorical ? .viridis : coordinator.plotColormap },
                        set: { coordinator.plotColormap = $0 }
                    )) {
                        ForEach([SweepPlotColormap.viridis, .plasma, .turbo]) { cm in
                            Text(cm.rawValue).tag(cm)
                        }
                    }
                    .labelsHidden().frame(width: 100)
                    Divider().frame(height: 14)
                    Text("Contours:").font(.caption).foregroundStyle(.secondary)
                    Picker("", selection: Binding(
                        get: { coordinator.heatmapContourMode },
                        set: { newMode in
                            coordinator.heatmapContourMode = newMode
                            if newMode == .threshold {
                                let metric = coordinator.plotMetric
                                let finite = coordinator.runs.compactMap { $0.summary.map { metric.value(from: $0) } }.filter(\.isFinite)
                                if let lo = finite.min(), let hi = finite.max(), hi > lo,
                                   (!coordinator.heatmapThresholdValue.isFinite || coordinator.heatmapThresholdValue < lo || coordinator.heatmapThresholdValue > hi) {
                                    coordinator.heatmapThresholdValue = 0.5 * (lo + hi)
                                }
                            }
                        }
                    )) {
                        ForEach(SweepHeatmapContourMode.allCases) { cm in
                            Text(cm.rawValue).tag(cm)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 90)
                    if coordinator.heatmapContourMode == .threshold {
                        HeatmapThresholdField(value: $coordinator.heatmapThresholdValue)
                            .frame(width: 64)
                    }
                }

                Spacer()

                if let selID = coordinator.selectedRunID,
                   let selRun = coordinator.runs.first(where: { $0.id == selID && $0.status.isCompleted }) {
                    Button {
                        coordinator.openRunInMainStudio(selRun, vm: vm, openMainWindow: openMainWindow)
                    } label: {
                        Label("Open in Studio", systemImage: "arrow.up.right.square")
                    }
                    .controlSize(.small)
                    .disabled(!selRun.hasFullSpatialFields)
                }

                Menu {
                    Button("Export PDF (Publication)…") {
                        let scene = buildScene(lightTheme: true)
                        let sz = CGSize(width: 720, height: 460)
                        SweepCGDraw.savePlotWithPanel(defaultName: "sweep_metric.pdf", isPDF: true, pageSize: sz, draw: { scene.draw(in: $0, size: sz) }) {
                            coordinator.exportStatus = $0
                        }
                    }
                    Button("Export PNG (3×)…") {
                        let scene = buildScene(lightTheme: false)
                        let sz = CGSize(width: 720, height: 460)
                        SweepCGDraw.savePlotWithPanel(defaultName: "sweep_metric.png", isPDF: false, pageSize: sz, draw: { scene.draw(in: $0, size: sz) }) {
                            coordinator.exportStatus = $0
                        }
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 24)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)

            Divider()

            GeometryReader { geo in
                let scene = buildScene(lightTheme: false)
                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        ctx.withCGContext { cg in
                            scene.draw(in: cg, size: size)
                        }
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc):
                            hoveredInfo = scene.hitTest(location: loc, in: geo.size)
                        case .ended:
                            hoveredInfo = nil
                        }
                    }
                    .onTapGesture { loc in
                        if let hit = scene.hitTest(location: loc, in: geo.size) {
                            coordinator.selectedRunID = hit.runID
                        }
                    }

                    if let info = hoveredInfo {
                        Text("\(info.label)  ·  \(coordinator.plotMetric.shortLabel(for: coordinator.activeFormulation, paramLabel: coordinator.activeParamLabel))=\(SweepCGDraw.fmt(info.value))")
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
                            .padding(.leading, 82)
                            .padding(.top, 30)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
    }
}

private extension Array {
    func element(at index: Int) -> Element? {
        guard index >= 0 && index < count else { return nil }
        return self[index]
    }
}

/// Strict POSIX dot-notation numeric field for heatmap contour threshold.
private struct HeatmapThresholdField: View {
    @Binding var value: Double
    @State private var text: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("0.5", text: $text)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 11, design: .monospaced))
            .controlSize(.small)
            .focused($isFocused)
            .onAppear { text = SweepCSVFormatter.formatDouble(value) }
            .onChange(of: value) { _, nv in if !isFocused { text = SweepCSVFormatter.formatDouble(nv) } }
            .onChange(of: text) { _, nv in
                if let d = SweepAxisGenerator.parsePOSIXDouble(nv) {
                    value = d
                }
            }
            .onSubmit { commit() }
            .onChange(of: isFocused) { _, f in if !f { commit() } }
    }

    private func commit() {
        if let d = SweepAxisGenerator.parsePOSIXDouble(text) {
            value = d
        } else {
            text = SweepCSVFormatter.formatDouble(value)
        }
    }
}
