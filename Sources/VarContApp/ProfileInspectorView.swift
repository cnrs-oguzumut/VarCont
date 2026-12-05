import SwiftUI
import VarContCore

/// Bottom Spatial Profile & Deformed 1D Bar Inspector synced in real time with `HoverInspectionState`.
public struct ProfileInspectorView: View {
    @Bindable var vm: StudioViewModel

    public init(vm: StudioViewModel) {
        self.vm = vm
    }

    public var body: some View {
        VStack(spacing: 0) {
            let is2DScalar = vm.activeFormulation == .lagrangian2D
            let is2DPF = vm.activeFormulation == .phaseField2D
            let is2DActive = is2DScalar || is2DPF
            HStack(spacing: 10) {
                Label(
                    is2DPF ? "2D Fracture Field" : (is2DScalar ? "2D Field" : "Profile & Bar"),
                    systemImage: is2DActive ? "square.grid.3x3.fill" : "waveform.path"
                )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize()

                if let target = vm.inspection.active {
                    let pt = target.point
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Text(target.branchLabel)
                                .font(.caption.weight(.semibold))
                            Text("\(vm.activeParamLabel) = \(String(format: "%.5f", pt.mu))")
                            Text("\(vm.activeFormulation == .eulerian ? "J_α" : "E") = \(pt.energy.isFinite ? String(format: "%.5f", pt.energy) : "—")")
                            Text("\(vm.activeFormulation == .eulerian ? "P" : "σ") = \(pt.extra.deviceForceP.isFinite ? String(format: "%.5f", pt.extra.deviceForceP) : "—")")
                            if is2DPF {
                                Text("max α = \(pt.extra.maxDamage.isFinite ? String(format: "%.3f", pt.extra.maxDamage) : "—")")
                                Text("Γ = \(pt.extra.crackLength.isFinite ? String(format: "%.3f", pt.extra.crackLength) : "—")")
                            } else if is2DScalar {
                                Text("‖u_{,2}‖ = \(pt.extra.transverseNormL2.isFinite ? String(format: "%.3e", pt.extra.transverseNormL2) : "—")")
                            }
                            Text("κ = \(pt.kappaRaw.isFinite ? String(format: "%.3e", pt.kappaRaw) : "—")")
                            Text(pt.nNeg == 0 ? "Stable (0)" : (pt.nNeg < 0 ? "n₋ unchecked" : "Unstable (\(pt.nNeg))"))
                                .foregroundStyle(pt.nNeg == 0 ? Color.green : (pt.nNeg < 0 ? Color.secondary : Color.red))
                                .fontWeight(.semibold)
                        }
                        .font(.system(.caption, design: .monospaced))
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(is2DPF
                        ? "Hover or click a curve to inspect the 2D damage phase field α & deformed Q1 mesh"
                        : (is2DScalar
                            ? "Hover or click a curve to inspect its 2D GPU strain/displacement field"
                            : "Hover or click a curve to inspect its spatial profile"))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                }

                if !is2DActive {
                    Toggle("Overlay F", isOn: $vm.showStretchFInProfile)
                        .font(.caption)
                        .toggleStyle(.checkbox)
                        .fixedSize()
                        .help("Overlay deformation gradient F(X) = 1/η on the profile plot")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            if let target = vm.inspection.active,
               let model = vm.activeModel,
               let resolvedW: [Double] = (target.point.w.count == model.nFreeDOFs)
                    ? target.point.w
                    : (target.point.w.isEmpty ? model.homogeneousState(mu: target.point.mu) : nil) {
                let snapshot = model.spatialSnapshot(wFree: resolvedW, mu: target.point.mu)
                let spinodal = model.spinodalInterval1D

                switch snapshot {
                case .profile1D(let profile):
                    VStack(spacing: 4) {
                        ProfileCurveCanvas(
                            profile: profile,
                            spinodal: spinodal,
                            showStretchF: vm.showStretchFInProfile,
                            fieldLabel: model.fieldLabel
                        )
                        .frame(minHeight: 112)

                        DeformedBarStripView(profile: profile)
                            .frame(height: 30)
                            .padding(.horizontal, 48)
                            .padding(.bottom, 6)
                    }
                    .background(Color(nsColor: .textBackgroundColor))
                case .field2D(let snap):
                    let snapKey: Int = {
                        var hasher = Hasher()
                        hasher.combine(target.point.id)
                        hasher.combine(target.branchID)
                        hasher.combine(target.point.mu.bitPattern)
                        hasher.combine(snap.isPhaseField)
                        hasher.combine(snap.meshGeometryTag)
                        hasher.combine(snap.nx)
                        hasher.combine(snap.ny)
                        hasher.combine(snap.subdivisions)
                        hasher.combine(snap.lx.bitPattern)
                        hasher.combine(snap.ly.bitPattern)
                        return hasher.finalize()
                    }()
                    Field2DInspectorView(snapshot: snap, snapshotKey: snapKey, deformScale: $vm.field2DDeformScale)
                }
            } else {
                Text("No active equilibrium state selected.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
            }
        }
    }
}

private struct ProfileCurveCanvas: View {
    let profile: NodalProfile
    let spinodal: (Double, Double)?
    let showStretchF: Bool
    let fieldLabel: String

    var body: some View {
        Canvas { ctx, size in
            let xs = profile.isEulerian ? profile.coordY : profile.coordX
            let ys = profile.primaryField
            guard xs.count >= 2, ys.count == xs.count else { return }

            let padL: CGFloat = 58, padR: CGFloat = 20, padT: CGFloat = 12, padB: CGFloat = 22
            let rect = CGRect(
                x: padL, y: padT,
                width: max(40, size.width - padL - padR),
                height: max(30, size.height - padT - padB)
            )

            let finiteXs = xs.filter(\.isFinite)
            guard let xMin = finiteXs.min(), let xMaxRaw = finiteXs.max() else { return }
            let xMax = max(xMin + 1e-6, xMaxRaw)

            var finiteYs = ys.filter(\.isFinite)
            if showStretchF {
                finiteYs.append(contentsOf: profile.stretchF.filter(\.isFinite))
            }
            guard var yLo = finiteYs.min(), var yHi = finiteYs.max() else { return }
            let dy = max(0.2, max(yHi - yLo, max(abs(yLo), abs(yHi)) * 1e-6))
            yLo -= 0.1 * dy
            yHi += 0.1 * dy

            func pt(_ x: Double, _ y: Double) -> CGPoint {
                let fx = (x - xMin) / (xMax - xMin)
                let fy = (y - yLo) / (yHi - yLo)
                return CGPoint(x: rect.minX + fx * rect.width, y: rect.maxY - fy * rect.height)
            }

            // Spinodal horizontal band (W'' < 0)
            if let (sM, sP) = spinodal, sM.isFinite {
                let bandLo = max(yLo, sM)
                let bandHi = min(yHi, sP.isFinite ? sP : yHi)
                if bandHi > bandLo {
                    let topY = pt(xMin, bandHi).y
                    let botY = pt(xMin, bandLo).y
                    ctx.fill(
                        Path(CGRect(x: rect.minX, y: topY, width: rect.width, height: botY - topY)),
                        with: .color(Color.orange.opacity(0.11))
                    )
                }
            }

            // Frame & subtle midline
            ctx.stroke(Path(rect), with: .color(Color.primary.opacity(0.20)), lineWidth: 0.9)

            // Primary field curve eps(X) or eta(y) (breaks cleanly across any non-finite samples)
            var path = Path()
            var started = false
            for i in 0..<xs.count {
                guard xs[i].isFinite && ys[i].isFinite else {
                    started = false
                    continue
                }
                let p = pt(xs[i], ys[i])
                if !started {
                    path.move(to: p)
                    started = true
                } else {
                    path.addLine(to: p)
                }
            }
            ctx.stroke(path, with: .color(.blue), lineWidth: 2.0)

            // Optional stretch F overlay
            if showStretchF {
                var fPath = Path()
                var fStarted = false
                for i in 0..<min(xs.count, profile.stretchF.count) {
                    let fv = profile.stretchF[i]
                    guard xs[i].isFinite && fv.isFinite else {
                        fStarted = false
                        continue
                    }
                    let p = pt(xs[i], fv)
                    if !fStarted {
                        fPath.move(to: p)
                        fStarted = true
                    } else {
                        fPath.addLine(to: p)
                    }
                }
                ctx.stroke(fPath, with: .color(.teal), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }

            // Labels (right-aligned inside [0, padL - 6] so multi-digit values never clip on the left)
            ctx.draw(
                Text(String(format: "%.2f", yHi)).font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary),
                at: CGPoint(x: padL - 6, y: rect.minY + 4),
                anchor: .trailing
            )
            ctx.draw(
                Text(String(format: "%.2f", yLo)).font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary),
                at: CGPoint(x: padL - 6, y: rect.maxY - 4),
                anchor: .trailing
            )
            ctx.draw(Text(fieldLabel).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.blue), at: CGPoint(x: rect.minX + 6, y: rect.minY + 9), anchor: .leading)
            ctx.draw(Text(profile.isEulerian ? "y ∈ [0, λ]" : "X ∈ [0, 1]").font(.system(size: 9.5)).foregroundStyle(.secondary), at: CGPoint(x: rect.midX, y: rect.maxY + 11))
        }
    }
}

/// Visual 1D deformed bar with material marker beads colored by local strain ε(X) or anti-strain η(y).
private struct DeformedBarStripView: View {
    let profile: NodalProfile

    var body: some View {
        Canvas { ctx, size in
            let ys = profile.coordY
            let xs = profile.coordX
            let field = profile.primaryField
            guard ys.count >= 2, xs.count == ys.count, field.count == ys.count else { return }

            let finiteYs = ys.filter(\.isFinite)
            let finiteField = field.filter(\.isFinite)
            guard let yLo = finiteYs.min(), let yHiRaw = finiteYs.max(),
                  let fLo = finiteField.min(), let fHiRaw = finiteField.max() else { return }
            let ySpan = max(1e-6, yHiRaw - yLo)
            let fSpan = fHiRaw - fLo
            let midY = size.height * 0.5

            // Draw bar body colored piecewise by local field intensity
            for i in 0..<(ys.count - 1) {
                guard ys[i].isFinite, ys[i + 1].isFinite, field[i].isFinite, field[i + 1].isFinite else { continue }
                let x0 = CGFloat((ys[i] - yLo) / ySpan) * size.width
                let x1 = CGFloat((ys[i + 1] - yLo) / ySpan) * size.width
                let fMid = 0.5 * (field[i] + field[i + 1])
                let t = fSpan > 1e-12 ? min(1.0, max(0.0, (fMid - fLo) / fSpan)) : 0.5
                let col = Color(
                    red: 0.12 + 0.80 * t,
                    green: 0.45 - 0.18 * t,
                    blue: 0.82 - 0.68 * t
                )
                let segRect = CGRect(x: min(x0, x1), y: midY - 6, width: max(1.0, abs(x1 - x0)), height: 12)
                ctx.fill(Path(segRect), with: .color(col))
            }

            // Material marker beads spaced uniformly in reference coordinate X in [0, 1]
            // Uses exact monotone binary-search interpolation on profile.coordX for BOTH Lagrangian
            // (including graded meshes beta > 0) and Eulerian formulations.
            let nBeads = 28
            for b in 0...nBeads {
                let xTarget = Double(b) / Double(nBeads)
                var lo = 0
                var hi = xs.count - 2
                while lo < hi {
                    let mid = (lo + hi) / 2
                    if xs[mid + 1] < xTarget { lo = mid + 1 } else { hi = mid }
                }
                guard xs[lo].isFinite, xs[lo + 1].isFinite, ys[lo].isFinite, ys[lo + 1].isFinite else { continue }
                let denom = max(1e-12, xs[lo + 1] - xs[lo])
                let frac = min(1.0, max(0.0, (xTarget - xs[lo]) / denom))
                let yBead = ys[lo] + frac * (ys[lo + 1] - ys[lo])
                let px = CGFloat((yBead - yLo) / ySpan) * size.width
                let bead = CGRect(x: px - 2.3, y: midY - 2.3, width: 4.6, height: 4.6)
                ctx.fill(Path(ellipseIn: bead), with: .color(.white.opacity(0.92)))
                ctx.stroke(Path(ellipseIn: bead), with: .color(.black.opacity(0.45)), lineWidth: 0.7)
            }

            // Rounded bar frame
            ctx.stroke(
                Path(roundedRect: CGRect(x: 0, y: midY - 6, width: size.width, height: 12), cornerRadius: 3),
                with: .color(Color.primary.opacity(0.35)),
                lineWidth: 1.0
            )
        }
    }
}
