import Foundation
import CoreGraphics
import AppKit
import VarContCore

/// High-contrast scientific Okabe-Ito / Tol palette suitable for both macOS Light/Dark UI and vector PDF print.
public enum ScientificPalette {
    public static let branchRGB: [(CGFloat, CGFloat, CGFloat)] = [
        (0.05, 0.45, 0.78), // Cobalt blue
        (0.84, 0.32, 0.12), // Vermilion
        (0.06, 0.58, 0.44), // Emerald teal
        (0.56, 0.25, 0.68), // Royal purple
        (0.82, 0.55, 0.05), // Ochre gold
        (0.16, 0.64, 0.85), // Sky cyan
        (0.78, 0.16, 0.44), // Crimson magenta
        (0.32, 0.54, 0.18), // Olive green
        (0.45, 0.34, 0.24), // Warm umber
        (0.24, 0.30, 0.66), // Indigo
    ]

    public static let depthRGB: [(CGFloat, CGFloat, CGFloat)] = [
        (0.48, 0.50, 0.54), // Depth 0: Trivial
        (0.08, 0.47, 0.80), // Depth 1: Primary
        (0.85, 0.31, 0.12), // Depth 2: Secondary
        (0.56, 0.22, 0.68), // Depth 3: Tertiary
    ]

    public static func cgColor(branchIndex: Int, depth: Int, colorByDepth: Bool) -> CGColor {
        let rgb = colorByDepth
            ? depthRGB[min(max(0, depth), depthRGB.count - 1)]
            : branchRGB[abs(branchIndex) % branchRGB.count]
        return CGColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1.0)
    }

    public static func nsColor(branchIndex: Int, depth: Int, colorByDepth: Bool) -> NSColor {
        let rgb = colorByDepth
            ? depthRGB[min(max(0, depth), depthRGB.count - 1)]
            : branchRGB[abs(branchIndex) % branchRGB.count]
        return NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1.0)
    }
}

/// Plot coordinate transform and bounds for a single bifurcation diagram panel.
public struct PlotBounds: Sendable {
    public let plotRect: CGRect
    public let xMin: Double
    public let xMax: Double
    public let yMin: Double
    public let yMax: Double

    public func toScreen(x: Double, y: Double) -> CGPoint {
        let fx = (x - xMin) / max(1e-15, xMax - xMin)
        let fy = (y - yMin) / max(1e-15, yMax - yMin)
        return CGPoint(
            x: plotRect.minX + CGFloat(fx) * plotRect.width,
            y: plotRect.maxY - CGFloat(fy) * plotRect.height
        )
    }

    public func toData(point: CGPoint) -> (x: Double, y: Double) {
        let fx = Double((point.x - plotRect.minX) / max(1, plotRect.width))
        let fy = Double((plotRect.maxY - point.y) / max(1, plotRect.height))
        return (
            x: xMin + fx * (xMax - xMin),
            y: yMin + fy * (yMax - yMin)
        )
    }
}

public struct DiagramStyle: Sendable {
    public let isDark: Bool
    public let forPrint: Bool

    public var background: CGColor {
        if forPrint { return CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1) }
        return isDark
            ? CGColor(srgbRed: 0.11, green: 0.12, blue: 0.14, alpha: 1)
            : CGColor(srgbRed: 0.99, green: 0.99, blue: 1.00, alpha: 1)
    }

    public var plotBackground: CGColor {
        if forPrint { return CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1) }
        return isDark
            ? CGColor(srgbRed: 0.085, green: 0.095, blue: 0.115, alpha: 1)
            : CGColor(srgbRed: 0.975, green: 0.980, blue: 0.990, alpha: 1)
    }

    public var gridColor: CGColor {
        if forPrint { return CGColor(srgbRed: 0.88, green: 0.89, blue: 0.91, alpha: 1) }
        return isDark
            ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.07)
            : CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.07)
    }

    public var zeroLineColor: CGColor {
        if forPrint { return CGColor(srgbRed: 0.55, green: 0.57, blue: 0.62, alpha: 0.7) }
        return isDark
            ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.25)
            : CGColor(srgbRed: 0.2, green: 0.22, blue: 0.28, alpha: 0.30)
    }

    public var axisColor: CGColor {
        if forPrint { return CGColor(srgbRed: 0.15, green: 0.16, blue: 0.20, alpha: 1) }
        return isDark
            ? CGColor(srgbRed: 0.72, green: 0.76, blue: 0.82, alpha: 0.85)
            : CGColor(srgbRed: 0.25, green: 0.28, blue: 0.34, alpha: 0.85)
    }

    public var labelNSColor: NSColor {
        if forPrint { return NSColor(srgbRed: 0.12, green: 0.13, blue: 0.16, alpha: 1) }
        return isDark
            ? NSColor(srgbRed: 0.84, green: 0.87, blue: 0.92, alpha: 0.92)
            : NSColor(srgbRed: 0.18, green: 0.20, blue: 0.26, alpha: 0.92)
    }

    public var trivialColor: CGColor {
        if forPrint { return CGColor(srgbRed: 0.35, green: 0.38, blue: 0.44, alpha: 0.85) }
        return isDark
            ? CGColor(srgbRed: 0.62, green: 0.66, blue: 0.74, alpha: 0.75)
            : CGColor(srgbRed: 0.38, green: 0.41, blue: 0.48, alpha: 0.75)
    }
}

public struct DiagramRenderInput: Sendable {
    public let tree: BifurcationTree
    public let ne: Int
    public let formulation: FormulationKind
    public let paramLabel: String
    public let panel: PanelConfig
    public let hiddenBranchIDs: Set<UUID>
    public let showTrivialBranch: Bool
    public let showFolds: Bool
    public let showMaxwells: Bool
    public let showTrivialBPs: Bool
    public let showSecondaryBPs: Bool
    public let showLegend: Bool
    public let colorByDepth: Bool
    public let selectedBranchID: UUID?
}

/// Shared CoreGraphics scientific diagram renderer used by BOTH SwiftUI `Canvas` and vector PDF export.
public enum DiagramRenderer {

    public static func computeBounds(size: CGSize, input: DiagramRenderInput) -> PlotBounds {
        let padL: CGFloat = 76
        let padR: CGFloat = 18
        let padT: CGFloat = 16
        let padB: CGFloat = 40
        let rect = CGRect(
            x: padL,
            y: padT,
            width: max(40, size.width - padL - padR),
            height: max(40, size.height - padT - padB)
        )

        var xMin = Double.infinity
        var xMax = -Double.infinity
        var yMin = Double.infinity
        var yMax = -Double.infinity

        func include(_ x: Double, _ y: Double) {
            guard x.isFinite && y.isFinite else { return }
            if x < xMin { xMin = x }
            if x > xMax { xMax = x }
            if y < yMin { yMin = y }
            if y > yMax { yMax = y }
        }

        let xm = input.panel.xMeasure
        let ym = input.panel.yMeasure

        for br in input.tree.branches where !input.hiddenBranchIDs.contains(br.id) {
            for pt in br.points {
                include(xm.value(for: pt, ne: input.ne), ym.value(for: pt, ne: input.ne))
            }
        }
        if input.showTrivialBranch {
            let branchXMin = xMin
            let branchXMax = xMax
            let hasVisibleBranchBounds = branchXMin.isFinite && branchXMax.isFinite
            let xPad = hasVisibleBranchBounds ? max(0.05, 0.25 * (branchXMax - branchXMin)) : 0.0
            for pt in input.tree.trivialSamples {
                let x = xm.value(for: pt, ne: input.ne)
                let y = ym.value(for: pt, ne: input.ne)
                if !hasVisibleBranchBounds || (x >= branchXMin - xPad && x <= branchXMax + xPad) {
                    include(x, y)
                }
            }
        }

        if !xMin.isFinite || !xMax.isFinite {
            xMin = 0.0; xMax = 1.0
        }
        if !yMin.isFinite || !yMax.isFinite {
            yMin = -1.0; yMax = 1.0
        }

        let dx = max(1e-6, max(xMax - xMin, max(abs(xMin), abs(xMax)) * 1e-9))
        let isTightPosMeasure: Bool
        switch ym {
        case .solverGradNorm,
             .intactStress11Std, .intactStress22Std, .intactVonMisesStd,
             .intactStress11Var, .intactStress22Var, .intactVonMisesVar:
            isTightPosMeasure = true
        default:
            isTightPosMeasure = false
        }
        let isNonNegMeasure = isTightPosMeasure || ym == .intactVonMises || ym == .intactAreaFraction
        let dyFloor = isTightPosMeasure ? 1e-12 : 1e-6
        let dy = max(dyFloor, max(yMax - yMin, max(abs(yMin), abs(yMax)) * 1e-9))
        let autoXMin = xMin - 0.045 * dx
        let autoXMax = xMax + 0.045 * dx
        let autoYMin = (isNonNegMeasure && yMin >= 0.0) ? max(0.0, yMin - 0.08 * dy) : (yMin - 0.08 * dy)
        let autoYMax = yMax + 0.08 * dy

        return PlotBounds(
            plotRect: rect,
            xMin: input.panel.xZoom?.lowerBound ?? autoXMin,
            xMax: input.panel.xZoom?.upperBound ?? autoXMax,
            yMin: input.panel.yZoom?.lowerBound ?? autoYMin,
            yMax: input.panel.yZoom?.upperBound ?? autoYMax
        )
    }

    public static func niceTicks(min lo: Double, max hi: Double, targetCount: Int = 6) -> [Double] {
        guard lo.isFinite && hi.isFinite && hi > lo else { return [] }
        let rawStep = (hi - lo) / Double(max(2, targetCount))
        let mag = pow(10.0, floor(log10(rawStep)))
        let norm = rawStep / mag
        let step: Double
        if norm < 1.5 { step = 1.0 * mag }
        else if norm < 3.5 { step = 2.0 * mag }
        else if norm < 7.5 { step = 5.0 * mag }
        else { step = 10.0 * mag }

        let first = ceil(lo / step - 1e-9) * step
        var ticks: [Double] = []
        var cur = first
        var guardCount = 0
        while cur <= hi + 1e-9 * step && guardCount < 40 {
            ticks.append(abs(cur) < 1e-12 * step ? 0.0 : cur)
            cur += step
            guardCount += 1
        }
        return ticks
    }

    public static func formatTick(_ v: Double, step: Double? = nil) -> String {
        let zeroEps = (step != nil && step! > 0 && step!.isFinite) ? (1e-9 * step!) : 1e-15
        if abs(v) < zeroEps { return "0" }
        let av = abs(v)
        if av >= 1e4 || (av < 1e-3 && (step ?? av) < 1e-3) {
            if let step, step > 0 {
                let sig = max(1, min(5, Int(ceil(log10(av / step))) + 1))
                return String(format: "%.\(sig)e", v)
            }
            return String(format: "%.1e", v)
        }
        if let step, step > 0, step.isFinite {
            let decimals = max(0, min(6, Int(ceil(-log10(step) - 1e-9))))
            return String(format: "%.\(decimals)f", v)
        }
        if abs(v - v.rounded()) < 1e-9 {
            return String(format: "%.0f", v)
        }
        if av >= 10.0 {
            return String(format: "%.1f", v)
        }
        if av >= 1.0 {
            return String(format: "%.2f", v)
        }
        return String(format: "%.3f", v)
    }

    /// Render the complete diagram into a top-left-origin CoreGraphics context (SwiftUI Canvas or flipped PDF context).
    @discardableResult
    public static func draw(
        in cg: CGContext,
        size: CGSize,
        input: DiagramRenderInput,
        style: DiagramStyle
    ) -> PlotBounds {
        let bounds = computeBounds(size: size, input: input)
        let rect = bounds.plotRect

        // Panel background & plot surface
        cg.saveGState()
        cg.setFillColor(style.background)
        cg.fill(CGRect(origin: .zero, size: size))
        cg.setFillColor(style.plotBackground)
        cg.fill(rect)

        let xTicks = niceTicks(min: bounds.xMin, max: bounds.xMax, targetCount: max(4, Int(rect.width / 85)))
        let yTicks = niceTicks(min: bounds.yMin, max: bounds.yMax, targetCount: max(4, Int(rect.height / 55)))

        // Gridlines
        cg.setStrokeColor(style.gridColor)
        cg.setLineWidth(0.75)
        for xt in xTicks {
            let p = bounds.toScreen(x: xt, y: bounds.yMin)
            cg.move(to: CGPoint(x: p.x, y: rect.minY))
            cg.addLine(to: CGPoint(x: p.x, y: rect.maxY))
        }
        for yt in yTicks {
            let p = bounds.toScreen(x: bounds.xMin, y: yt)
            cg.move(to: CGPoint(x: rect.minX, y: p.y))
            cg.addLine(to: CGPoint(x: rect.maxX, y: p.y))
        }
        cg.strokePath()

        // Zero reference line (for dE = 0, kappa = 0, etc.)
        if bounds.yMin < 0.0 && bounds.yMax > 0.0 {
            let py0 = bounds.toScreen(x: bounds.xMin, y: 0.0).y
            cg.saveGState()
            cg.setStrokeColor(style.zeroLineColor)
            cg.setLineWidth(1.0)
            cg.setLineDash(phase: 0, lengths: [4, 3])
            cg.move(to: CGPoint(x: rect.minX, y: py0))
            cg.addLine(to: CGPoint(x: rect.maxX, y: py0))
            cg.strokePath()
            cg.restoreGState()
        }

        // Clip curves and markers inside plotRect
        cg.saveGState()
        cg.clip(to: rect)

        let xm = input.panel.xMeasure
        let ym = input.panel.yMeasure

        // 1. Trivial branch (thin solid stable / thin dotted unstable)
        if input.showTrivialBranch && input.tree.trivialSamples.count >= 2 {
            drawCurveSegmented(
                cg: cg, points: input.tree.trivialSamples,
                xm: xm, ym: ym, ne: input.ne, bounds: bounds,
                color: style.trivialColor, lineWidth: 1.35, dashPattern: [2.5, 3.0]
            )
        }

        // 2. Traced equilibrium branches
        for (idx, br) in input.tree.branches.enumerated() where !input.hiddenBranchIDs.contains(br.id) {
            let color = ScientificPalette.cgColor(branchIndex: idx, depth: br.depth, colorByDepth: input.colorByDepth)
            let isSelected = (input.selectedBranchID == br.id)
            let width: CGFloat = isSelected ? 2.8 : (br.depth >= 2 ? 2.0 : 2.1)
            drawCurveSegmented(
                cg: cg, points: br.points,
                xm: xm, ym: ym, ne: input.ne, bounds: bounds,
                color: color, lineWidth: width, dashPattern: [5.5, 4.0]
            )
        }

        // 3. Trivial Bifurcation Points (hollow circles, linearly interpolated onto trivialSamples)
        if input.showTrivialBPs && !input.tree.trivialBifurcations.isEmpty && !input.tree.trivialSamples.isEmpty {
            let triv = input.tree.trivialSamples
            func interpTrivial(_ measure: BifurcationMeasure, at muC: Double) -> Double {
                if measure == .mu { return muC }
                if triv.count == 1 { return measure.value(for: triv[0], ne: input.ne) }
                // Find bracketing pair in sorted trivialSamples
                var lo = 0
                var hi = triv.count - 2
                while lo < hi {
                    let mid = (lo + hi) / 2
                    if triv[mid + 1].mu < muC { lo = mid + 1 } else { hi = mid }
                }
                let p0 = triv[lo]
                let p1 = triv[lo + 1]
                let v0 = measure.value(for: p0, ne: input.ne)
                let v1 = measure.value(for: p1, ne: input.ne)
                let dm = p1.mu - p0.mu
                if abs(dm) > 1e-12, v0.isFinite, v1.isFinite {
                    let t = min(1.0, max(0.0, (muC - p0.mu) / dm))
                    return v0 + t * (v1 - v0)
                }
                return abs(muC - p0.mu) <= abs(muC - p1.mu) ? v0 : v1
            }

            for bif in input.tree.trivialBifurcations {
                let xv = interpTrivial(xm, at: bif.muC)
                let yv = interpTrivial(ym, at: bif.muC)
                guard xv.isFinite && yv.isFinite else { continue }
                let p = bounds.toScreen(x: xv, y: yv)
                cg.setFillColor(style.plotBackground)
                cg.setStrokeColor(style.axisColor)
                cg.setLineWidth(1.5)
                let r: CGFloat = 3.8
                cg.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
                cg.drawPath(using: .fillStroke)
            }
        }

        // 4. Fold (▲) and Maxwell (◆) markers on visible branches
        for (idx, br) in input.tree.branches.enumerated() where !input.hiddenBranchIDs.contains(br.id) {
            let color = ScientificPalette.cgColor(branchIndex: idx, depth: br.depth, colorByDepth: input.colorByDepth)

            if input.showFolds {
                for fp in br.folds {
                    let xv = xm.value(for: fp, ne: input.ne)
                    let yv = ym.value(for: fp, ne: input.ne)
                    guard xv.isFinite && yv.isFinite else { continue }
                    let p = bounds.toScreen(x: xv, y: yv)
                    drawTriangle(cg: cg, center: p, radius: 4.5, fill: color, stroke: style.plotBackground)
                }
            }

            if input.showMaxwells {
                for mp in br.maxwells {
                    let xv = xm.value(for: mp, ne: input.ne)
                    let yv = ym.value(for: mp, ne: input.ne)
                    guard xv.isFinite && yv.isFinite else { continue }
                    let p = bounds.toScreen(x: xv, y: yv)
                    drawDiamond(cg: cg, center: p, radius: 4.8, fill: CGColor(srgbRed: 0.12, green: 0.68, blue: 0.45, alpha: 1), stroke: style.plotBackground)
                }
            }
        }

        // 5. Secondary / Higher-order Bifurcation Points (golden amber squares with halo)
        if input.showSecondaryBPs {
            let gold = CGColor(srgbRed: 0.96, green: 0.66, blue: 0.10, alpha: 1.0)
            let goldHalo = CGColor(srgbRed: 0.96, green: 0.66, blue: 0.10, alpha: 0.28)
            for bp in input.tree.secondaryBifurcations {
                if input.hiddenBranchIDs.contains(bp.parentBranchID) { continue }
                let xv = xm.value(for: bp, ne: input.ne)
                let yv = ym.value(for: bp, ne: input.ne)
                guard xv.isFinite && yv.isFinite else { continue }
                let p = bounds.toScreen(x: xv, y: yv)
                cg.setFillColor(goldHalo)
                cg.fillEllipse(in: CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16))
                cg.setFillColor(gold)
                cg.setStrokeColor(CGColor(srgbRed: 0.15, green: 0.12, blue: 0.05, alpha: 0.9))
                cg.setLineWidth(1.1)
                cg.addRect(CGRect(x: p.x - 3.8, y: p.y - 3.8, width: 7.6, height: 7.6))
                cg.drawPath(using: .fillStroke)
            }
        }

        cg.restoreGState() // End plot clip

        // Plot border frame
        cg.setStrokeColor(style.axisColor)
        cg.setLineWidth(1.0)
        cg.stroke(rect)

        // Tick marks & labels using NSAttributedString drawn in flipped NSGraphicsContext
        let tickFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)
        let axisFont = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        let tickAttrs: [NSAttributedString.Key: Any] = [.font: tickFont, .foregroundColor: style.labelNSColor]
        let axisAttrs: [NSAttributedString.Key: Any] = [.font: axisFont, .foregroundColor: style.labelNSColor]

        NSGraphicsContext.saveGraphicsState()
        let nsCtx = NSGraphicsContext(cgContext: cg, flipped: true)
        NSGraphicsContext.current = nsCtx

        let xStep: Double? = xTicks.count >= 2 ? abs(xTicks[1] - xTicks[0]) : nil
        let yStep: Double? = yTicks.count >= 2 ? abs(yTicks[1] - yTicks[0]) : nil

        for xt in xTicks {
            let px = bounds.toScreen(x: xt, y: bounds.yMin).x
            cg.setStrokeColor(style.axisColor)
            cg.setLineWidth(0.9)
            cg.move(to: CGPoint(x: px, y: rect.maxY))
            cg.addLine(to: CGPoint(x: px, y: rect.maxY + 4))
            cg.strokePath()

            let str = formatTick(xt, step: xStep) as NSString
            let sz = str.size(withAttributes: tickAttrs)
            let drawX = min(size.width - sz.width - 2, max(rect.minX - 10, px - sz.width * 0.5))
            str.draw(at: CGPoint(x: drawX, y: rect.maxY + 5), withAttributes: tickAttrs)
        }

        for yt in yTicks {
            let py = bounds.toScreen(x: bounds.xMin, y: yt).y
            cg.setStrokeColor(style.axisColor)
            cg.setLineWidth(0.9)
            cg.move(to: CGPoint(x: rect.minX - 4, y: py))
            cg.addLine(to: CGPoint(x: rect.minX, y: py))
            cg.strokePath()

            let str = formatTick(yt, step: yStep) as NSString
            let sz = str.size(withAttributes: tickAttrs)
            let drawX = max(18, rect.minX - sz.width - 7)
            str.draw(at: CGPoint(x: drawX, y: py - sz.height * 0.5), withAttributes: tickAttrs)
        }

        // X Axis Title
        let xTitle = xm.shortLabel(for: input.formulation, paramLabel: input.paramLabel) as NSString
        let xSz = xTitle.size(withAttributes: axisAttrs)
        xTitle.draw(at: CGPoint(x: rect.midX - xSz.width * 0.5, y: rect.maxY + 21), withAttributes: axisAttrs)

        // Y Axis Title (rotated 90 deg CCW)
        let yTitle = ym.shortLabel(for: input.formulation, paramLabel: input.paramLabel) as NSString
        let ySz = yTitle.size(withAttributes: axisAttrs)
        cg.saveGState()
        cg.translateBy(x: 4, y: rect.midY + ySz.width * 0.5)
        cg.rotate(by: -.pi / 2)
        yTitle.draw(at: .zero, withAttributes: axisAttrs)
        cg.restoreGState()

        // Compact Legend (top-right inside plot, clipped safely to plotRect)
        if input.showLegend && !input.tree.branches.isEmpty && rect.width > 120 && rect.height > 70 {
            let visible = input.tree.branches.enumerated().filter { !input.hiddenBranchIDs.contains($0.element.id) }
            let rowH: CGFloat = 13.0
            let maxRows = max(1, min(7, Int((rect.height - 26) / rowH)))
            let shown = Array(visible.prefix(maxRows))
            if !shown.isEmpty {
                let legFont = NSFont.systemFont(ofSize: 9.0, weight: .medium)
                let legAttrs: [NSAttributedString.Key: Any] = [.font: legFont, .foregroundColor: style.labelNSColor]
                var maxW: CGFloat = 56.0
                for (_, br) in shown {
                    let w = (br.label as NSString).size(withAttributes: legAttrs).width
                    if w > maxW { maxW = w }
                }
                let boxW = min(rect.width - 16, maxW + 28)
                let boxH = CGFloat(shown.count) * rowH + 10
                let boxRect = CGRect(x: rect.maxX - boxW - 8, y: rect.minY + 8, width: boxW, height: boxH)

                cg.saveGState()
                cg.clip(to: rect)
                cg.setFillColor(style.background.copy(alpha: 0.86) ?? style.background)
                cg.setStrokeColor(style.gridColor)
                cg.setLineWidth(0.8)
                let path = CGPath(roundedRect: boxRect, cornerWidth: 5, cornerHeight: 5, transform: nil)
                cg.addPath(path)
                cg.drawPath(using: .fillStroke)

                cg.clip(to: boxRect)
                for (rIdx, (bIdx, br)) in shown.enumerated() {
                    let cy = boxRect.minY + 5 + (CGFloat(rIdx) + 0.5) * rowH
                    let col = ScientificPalette.cgColor(branchIndex: bIdx, depth: br.depth, colorByDepth: input.colorByDepth)
                    cg.setStrokeColor(col)
                    cg.setLineWidth(2.2)
                    cg.move(to: CGPoint(x: boxRect.minX + 7, y: cy))
                    cg.addLine(to: CGPoint(x: boxRect.minX + 19, y: cy))
                    cg.strokePath()
                    (br.label as NSString).draw(at: CGPoint(x: boxRect.minX + 23, y: cy - 6.0), withAttributes: legAttrs)
                }
                cg.restoreGState()
            }
        }

        NSGraphicsContext.restoreGraphicsState()
        cg.restoreGState()
        return bounds
    }

    private static func drawCurveSegmented(
        cg: CGContext,
        points: [BranchPoint],
        xm: BifurcationMeasure,
        ym: BifurcationMeasure,
        ne: Int,
        bounds: PlotBounds,
        color: CGColor,
        lineWidth: CGFloat,
        dashPattern: [CGFloat]
    ) {
        guard points.count >= 2 else { return }
        cg.saveGState()
        cg.setStrokeColor(color)
        cg.setFillColor(color)
        cg.setLineWidth(lineWidth)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)

        // Forward-fill / backfill last known checked stability so strided unchecked points (nNeg == -1)
        // inherit surrounding checked stability instead of falsely flickering solid as if nNeg <= 0.
        var resolved: [Bool?] = Array(repeating: nil, count: points.count)
        var lastChecked: Bool? = nil
        var firstChecked: Bool? = nil
        for i in 0..<points.count {
            let n = points[i].nNeg
            if n >= 0 {
                let s = (n == 0)
                lastChecked = s
                if firstChecked == nil { firstChecked = s }
                resolved[i] = s
            } else if let prev = lastChecked {
                resolved[i] = prev
            }
        }
        let fallbackStable = firstChecked ?? true
        let effStable: [Bool] = resolved.map { $0 ?? fallbackStable }

        // Collect finite (x, y) samples so stability curves (κ_raw, κ_H1, κ_ST21, n₋) connect across
        // strided unchecked points (nNeg < 0), while still breaking on checked non-finite gaps.
        var finiteSamples: [(idx: Int, p: CGPoint)] = []
        finiteSamples.reserveCapacity(points.count)
        for i in 0..<points.count {
            let xv = xm.value(for: points[i], ne: ne)
            let yv = ym.value(for: points[i], ne: ne)
            if xv.isFinite && yv.isFinite {
                finiteSamples.append((idx: i, p: bounds.toScreen(x: xv, y: yv)))
            }
        }

        var bridgedAcrossUnchecked = false
        if finiteSamples.count >= 2 {
            var s = 0
            while s < finiteSamples.count - 1 {
                let idxStart = finiteSamples[s].idx
                let idxNext = finiteSamples[s + 1].idx
                let stable = effStable[idxStart] && effStable[idxNext]
                cg.setLineDash(phase: 0, lengths: stable ? [] : dashPattern)
                cg.beginPath()
                var started = false
                var hasSegments = false
                while s < finiteSamples.count - 1 {
                    let i0 = finiteSamples[s].idx
                    let i1 = finiteSamples[s + 1].idx
                    let segStable = effStable[i0] && effStable[i1]
                    if segStable != stable { break }

                    var canBridge = true
                    if i1 - i0 > 1 {
                        for k in (i0 + 1)..<i1 {
                            if points[k].nNeg >= 0 {
                                canBridge = false
                                break
                            }
                        }
                        if canBridge { bridgedAcrossUnchecked = true }
                    }

                    if canBridge {
                        if !started {
                            cg.move(to: finiteSamples[s].p)
                            started = true
                        }
                        cg.addLine(to: finiteSamples[s + 1].p)
                        hasSegments = true
                    } else {
                        started = false
                    }
                    s += 1
                }
                if hasSegments { cg.strokePath() }
            }
        }

        if finiteSamples.count >= 1 && finiteSamples.count < points.count && (bridgedAcrossUnchecked || finiteSamples.count == 1 && points.contains(where: { $0.nNeg < 0 })) {
            let r: CGFloat = 2.0
            for sample in finiteSamples where points[sample.idx].nNeg >= 0 {
                cg.fillEllipse(in: CGRect(x: sample.p.x - r, y: sample.p.y - r, width: 2 * r, height: 2 * r))
            }
        }
        cg.restoreGState()
    }

    private static func drawTriangle(cg: CGContext, center: CGPoint, radius r: CGFloat, fill: CGColor, stroke: CGColor) {
        cg.saveGState()
        cg.setFillColor(fill)
        cg.setStrokeColor(stroke)
        cg.setLineWidth(1.0)
        cg.beginPath()
        cg.move(to: CGPoint(x: center.x, y: center.y - r))
        cg.addLine(to: CGPoint(x: center.x + r * 0.9, y: center.y + r * 0.75))
        cg.addLine(to: CGPoint(x: center.x - r * 0.9, y: center.y + r * 0.75))
        cg.closePath()
        cg.drawPath(using: .fillStroke)
        cg.restoreGState()
    }

    private static func drawDiamond(cg: CGContext, center: CGPoint, radius r: CGFloat, fill: CGColor, stroke: CGColor) {
        cg.saveGState()
        cg.setFillColor(fill)
        cg.setStrokeColor(stroke)
        cg.setLineWidth(1.0)
        cg.beginPath()
        cg.move(to: CGPoint(x: center.x, y: center.y - r))
        cg.addLine(to: CGPoint(x: center.x + r, y: center.y))
        cg.addLine(to: CGPoint(x: center.x, y: center.y + r))
        cg.addLine(to: CGPoint(x: center.x - r, y: center.y))
        cg.closePath()
        cg.drawPath(using: .fillStroke)
        cg.restoreGState()
    }
}
