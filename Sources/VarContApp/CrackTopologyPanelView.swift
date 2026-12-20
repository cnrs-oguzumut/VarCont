import SwiftUI
import AppKit
import UniformTypeIdentifiers
import VarContCore

/// Compact collapsible side drawer displaying 2D crack-network topology & fragmentation observables
/// (fragments, spacing, skeleton length, tips, T/Y junctions, orientation rose diagram, area histogram,
/// and optional evolution vs. load parameter `μ`).
public struct CrackTopologyPanelView: View {
    let result: CrackTopologyResult2D
    @Binding var alphaThreshold: Double
    @Binding var showSkeletonOverlay: Bool
    let paramLabel: String
    let canComputeEvolution: Bool
    @Binding var evolutionPoints: [CrackTopologyEvolutionPoint2D]
    @Binding var isComputingEvolution: Bool
    let onComputeEvolution: (() -> Void)?

    public init(
        result: CrackTopologyResult2D,
        alphaThreshold: Binding<Double>,
        showSkeletonOverlay: Binding<Bool>,
        paramLabel: String = "ε̄",
        canComputeEvolution: Bool = false,
        evolutionPoints: Binding<[CrackTopologyEvolutionPoint2D]> = .constant([]),
        isComputingEvolution: Binding<Bool> = .constant(false),
        onComputeEvolution: (() -> Void)? = nil
    ) {
        self.result = result
        self._alphaThreshold = alphaThreshold
        self._showSkeletonOverlay = showSkeletonOverlay
        self.paramLabel = paramLabel
        self.canComputeEvolution = canComputeEvolution
        self._evolutionPoints = evolutionPoints
        self._isComputingEvolution = isComputingEvolution
        self.onComputeEvolution = onComputeEvolution
    }

    @State private var exportMessage: String? = nil
    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private func fmt(_ v: Double, digits: Int = 3) -> String {
        v.isFinite ? String(format: "%.\(digits)g", locale: Self.posixLocale, v) : "—"
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                // Header
                HStack {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .foregroundStyle(Color.cyan)
                    Text("Crack Topology")
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    Toggle("Skel", isOn: $showSkeletonOverlay)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                        .help("Overlay pruned medial-axis skeleton, tips (yellow ◇), T-junctions (red □), and Y-junctions (magenta △)")
                }

                // Threshold slider
                HStack(spacing: 6) {
                    Text("α_th")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Slider(value: $alphaThreshold, in: 0.20...0.90, step: 0.05)
                        .controlSize(.small)
                    Text(String(format: "%.2f", locale: Self.posixLocale, alphaThreshold))
                        .font(.system(size: 10.5, design: .monospaced))
                        .frame(width: 34, alignment: .trailing)
                }

                // KPI Grid
                let s = result.summary
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 5) {
                    kpiCell("Fragments", "\(s.fragmentCount) (\(s.interiorFragmentCount) int.)")
                    kpiCell("Mean Area", fmt(s.meanFragmentArea))
                    kpiCell("Intact f", s.intactAreaFraction.isFinite ? String(format: "%.1f%%", locale: Self.posixLocale, s.intactAreaFraction * 100) : "—")
                    kpiCell("Largest f", s.largestFragmentFraction.isFinite ? String(format: "%.1f%%", locale: Self.posixLocale, s.largestFragmentFraction * 100) : "—")
                    kpiCell("Spacing λ", s.meanCrackSpacing.isFinite ? "\(fmt(s.meanCrackSpacing))±\(fmt(s.stdCrackSpacing, digits: 2))" : "—")
                    kpiCell("L_skel", fmt(s.skeletonLength))
                    kpiCell("Free Tips", "\(s.freeTipCount) (bdy \(s.boundaryTipCount))")
                    kpiCell("T / Y / X+", "\(s.tJunctionCount) / \(s.yJunctionCount) / \(s.xJunctionCount)")
                    kpiCell("Order S₂", s.orientationOrderS2.isFinite ? String(format: "%.3f", locale: Self.posixLocale, s.orientationOrderS2) : "—")
                    kpiCell("Loops / χ", "\(s.loopCount) / \(s.eulerCharacteristic)")
                }

                // Legend row for skeleton overlay
                if showSkeletonOverlay {
                    HStack(spacing: 8) {
                        legendItem(color: .cyan, symbol: "━", text: "Skel")
                        legendItem(color: .yellow, symbol: "◆", text: "Tip")
                        legendItem(color: Color(red: 1.0, green: 0.35, blue: 0.25), symbol: "■", text: "T")
                        legendItem(color: Color(red: 0.95, green: 0.40, blue: 1.0), symbol: "▲", text: "Y")
                        legendItem(color: .white, symbol: "◆", text: "X+")
                    }
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                }

                Divider()

                // Orientation Rose Diagram
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("Orientation Rose")
                            .font(.system(size: 10.5, weight: .semibold))
                        Spacer()
                        if s.dominantAngleDeg.isFinite {
                            Text(String(format: "θ=%.0f°", locale: Self.posixLocale, s.dominantAngleDeg))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    OrientationRoseCanvas(histogram: result.orientationHistogram)
                        .frame(height: 112)
                        .frame(maxWidth: .infinity)
                        .background(Color(nsColor: .textBackgroundColor).opacity(0.45))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }

                // Fragment Area Histogram
                if !result.fragments.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Fragment Area Distribution")
                            .font(.system(size: 10.5, weight: .semibold))
                        FragmentAreaHistogramCanvas(fragments: result.fragments)
                            .frame(height: 76)
                            .frame(maxWidth: .infinity)
                            .background(Color(nsColor: .textBackgroundColor).opacity(0.45))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                }

                // On-demand evolution vs mu
                if canComputeEvolution, let onCompute = onComputeEvolution {
                    Divider()
                    HStack {
                        Button {
                            onCompute()
                        } label: {
                            HStack(spacing: 4) {
                                if isComputingEvolution {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "chart.line.uptrend.xyaxis")
                                }
                                Text(isComputingEvolution ? "Computing…" : "Evolution vs. \(paramLabel)")
                            }
                        }
                        .controlSize(.small)
                        .disabled(isComputingEvolution)
                        Spacer()
                    }
                    if !evolutionPoints.isEmpty {
                        TopologyEvolutionCanvas(points: evolutionPoints, paramLabel: paramLabel)
                            .frame(height: 92)
                            .frame(maxWidth: .infinity)
                            .background(Color(nsColor: .textBackgroundColor).opacity(0.45))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                }

                Divider()

                // Exports
                HStack(spacing: 6) {
                    Button("Export JSON") { exportJSON() }
                        .controlSize(.small)
                    Button("Export CSV") { exportCSV() }
                        .controlSize(.small)
                }
                if let msg = exportMessage {
                    Text(msg)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(10)
        }
    }

    private func kpiCell(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private func legendItem(color: Color, symbol: String, text: String) -> some View {
        HStack(spacing: 2) {
            Text(symbol).foregroundStyle(color)
            Text(text)
        }
    }

    private func exportJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "crack_topology.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try CrackTopologyAnalyzer2D.encodeJSON(result)
            try data.write(to: url, options: .atomic)
            exportMessage = "Saved \(url.lastPathComponent)"
        } catch {
            exportMessage = "Export failed: \(error.localizedDescription)"
        }
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "crack_fragments.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let csv = CrackTopologyAnalyzer2D.formatFragmentsCSV(result)
            try csv.write(to: url, atomically: true, encoding: .utf8)
            exportMessage = "Saved \(url.lastPathComponent)"
        } catch {
            exportMessage = "Export failed: \(error.localizedDescription)"
        }
    }
}

private struct OrientationRoseCanvas: View {
    let histogram: [Double]

    var body: some View {
        Canvas { ctx, size in
            let cx = size.width * 0.5
            let cy = size.height * 0.5
            let R = min(size.width, size.height) * 0.42
            guard R > 4 else { return }

            // Concentric guide circles
            for frac in [0.5, 1.0] {
                let rr = R * frac
                let circle = Path(ellipseIn: CGRect(x: cx - rr, y: cy - rr, width: 2 * rr, height: 2 * rr))
                ctx.stroke(circle, with: .color(.secondary.opacity(0.25)), lineWidth: 0.7)
            }
            // Cross axes
            var axes = Path()
            axes.move(to: CGPoint(x: cx - R, y: cy))
            axes.addLine(to: CGPoint(x: cx + R, y: cy))
            axes.move(to: CGPoint(x: cx, y: cy - R))
            axes.addLine(to: CGPoint(x: cx, y: cy + R))
            ctx.stroke(axes, with: .color(.secondary.opacity(0.25)), lineWidth: 0.7)

            let n = histogram.count
            guard n > 0 else { return }
            let maxVal = histogram.max() ?? 0.0
            guard maxVal > 1e-12 else { return }
            let dTheta = Double.pi / Double(n)
            for i in 0..<n {
                let frac = histogram[i] / maxVal
                if frac <= 0.0 { continue }
                let rr = R * frac
                let a0 = Double(i) * dTheta
                let a1 = a0 + dTheta * 0.92
                // Symmetric rose draws both θ and θ + π
                for shift in [0.0, Double.pi] {
                    var wedge = Path()
                    wedge.move(to: CGPoint(x: cx, y: cy))
                    wedge.addLine(to: CGPoint(x: cx + rr * cos(a0 + shift), y: cy - rr * sin(a0 + shift)))
                    wedge.addLine(to: CGPoint(x: cx + rr * cos(a1 + shift), y: cy - rr * sin(a1 + shift)))
                    wedge.closeSubpath()
                    ctx.fill(wedge, with: .color(.cyan.opacity(0.75)))
                    ctx.stroke(wedge, with: .color(.cyan), lineWidth: 0.5)
                }
            }
        }
    }
}

private struct FragmentAreaHistogramCanvas: View {
    let fragments: [FragmentStats2D]

    var body: some View {
        Canvas { ctx, size in
            guard !fragments.isEmpty else { return }
            let padX: CGFloat = 8
            let padY: CGFloat = 8
            let w = size.width - 2 * padX
            let h = size.height - 2 * padY
            guard w > 10 && h > 10 else { return }

            let areas = fragments.map(\.area).filter { $0.isFinite && $0 >= 0 }
            guard let lo = areas.min(), let hi = areas.max() else { return }
            let nBins = min(12, max(4, Int(sqrt(Double(areas.count)) * 1.5)))
            var counts = [Int](repeating: 0, count: nBins)
            let span = hi - lo
            for a in areas {
                let bin = span > 1e-15 ? min(nBins - 1, max(0, Int((a - lo) / span * Double(nBins)))) : (nBins / 2)
                counts[bin] += 1
            }
            let maxC = max(1, counts.max() ?? 1)
            let bw = w / CGFloat(nBins)
            for i in 0..<nBins {
                let bh = h * CGFloat(counts[i]) / CGFloat(maxC)
                let rect = CGRect(x: padX + CGFloat(i) * bw + 1, y: padY + h - bh, width: max(1, bw - 2), height: bh)
                ctx.fill(Path(rect), with: .color(.orange.opacity(0.78)))
            }
        }
    }
}

private struct TopologyEvolutionCanvas: View {
    let points: [CrackTopologyEvolutionPoint2D]
    let paramLabel: String

    var body: some View {
        Canvas { ctx, size in
            guard points.count >= 2 else { return }
            let padL: CGFloat = 24, padR: CGFloat = 24, padT: CGFloat = 10, padB: CGFloat = 16
            let w = size.width - padL - padR
            let h = size.height - padT - padB
            guard w > 10 && h > 10 else { return }

            let mus = points.map(\.mu)
            guard let muLo = mus.min(), let muHi = mus.max(), muHi > muLo else { return }
            let frags = points.map { Double($0.summary.fragmentCount) }
            let maxFrag = max(1.0, frags.max() ?? 1.0)
            let spaces = points.map(\.summary.meanCrackSpacing).filter(\.isFinite)
            let maxSpace = max(1e-9, spaces.max() ?? 1.0)

            let box = CGRect(x: padL, y: padT, width: w, height: h)
            ctx.stroke(Path(box), with: .color(.secondary.opacity(0.35)), lineWidth: 0.7)

            // Fragment count (orange)
            var fragPath = Path()
            for (i, p) in points.enumerated() {
                let x = padL + w * CGFloat((p.mu - muLo) / (muHi - muLo))
                let y = padT + h * CGFloat(1.0 - Double(p.summary.fragmentCount) / maxFrag)
                if i == 0 { fragPath.move(to: CGPoint(x: x, y: y)) }
                else { fragPath.addLine(to: CGPoint(x: x, y: y)) }
            }
            ctx.stroke(fragPath, with: .color(.orange), lineWidth: 1.5)

            // Mean spacing (cyan)
            var spPath = Path()
            var started = false
            for p in points where p.summary.meanCrackSpacing.isFinite {
                let x = padL + w * CGFloat((p.mu - muLo) / (muHi - muLo))
                let y = padT + h * CGFloat(1.0 - p.summary.meanCrackSpacing / maxSpace)
                if !started { spPath.move(to: CGPoint(x: x, y: y)); started = true }
                else { spPath.addLine(to: CGPoint(x: x, y: y)) }
            }
            if started {
                ctx.stroke(spPath, with: .color(.cyan), lineWidth: 1.5)
            }

            ctx.draw(Text("N_frag").font(.system(size: 8.5)).foregroundStyle(.orange), at: CGPoint(x: padL + 18, y: padT + 6))
            ctx.draw(Text("λ").font(.system(size: 8.5)).foregroundStyle(.cyan), at: CGPoint(x: padL + w - 10, y: padT + 6))
            ctx.draw(Text(paramLabel).font(.system(size: 8.5)).foregroundStyle(.secondary), at: CGPoint(x: padL + w * 0.5, y: size.height - 6))
        }
    }
}
