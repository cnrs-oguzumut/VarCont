import SwiftUI
import VarContCore

/// Right Inspector: Tab 1 = Collapsible Recursive Bifurcation Tree (Depth 0 -> 1 -> 2 -> 3)
/// with 1-click Trace + / Trace - / Pin controls; Tab 2 = Exact Fold, Maxwell & Secondary BP Receipts.
public struct BifurcationTreeView: View {
    @Bindable var vm: StudioViewModel

    public init(vm: StudioViewModel) {
        self.vm = vm
    }

    public var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $vm.rightInspectorTab) {
                Text("Bifurcation Tree").tag(0)
                Text("Exact Receipts").tag(1)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .padding(10)

            Divider()

            if vm.rightInspectorTab == 0 {
                treeTab
            } else {
                receiptsTab
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Tab 1: Bifurcation Tree

    private var treeTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Traced Branches (grouped by depth)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("Traced Branches (\(vm.tree.branches.count))", systemImage: "point.3.connected.trianglepath.dotted")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                        Spacer()
                        if !vm.hiddenBranchIDs.isEmpty {
                            Button("Show All") { vm.hiddenBranchIDs.removeAll() }
                                .font(.caption2)
                                .buttonStyle(.plain)
                                .foregroundStyle(.tint)
                        }
                    }

                    if vm.tree.branches.isEmpty {
                        Text("Run continuation to trace primary and recursive secondary branches.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(Array(vm.tree.branches.enumerated()), id: \.element.id) { idx, br in
                            branchRow(index: idx, branch: br)
                        }
                    }
                }

                Divider()

                // Detected Secondary / Higher-Order BPs with 1-click Trace buttons
                VStack(alignment: .leading, spacing: 6) {
                    Label("Secondary BPs (\(vm.tree.secondaryBifurcations.count))", systemImage: "star.square.on.square")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    if vm.tree.secondaryBifurcations.isEmpty {
                        Text("No secondary bifurcations detected on current branches.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(Array(vm.tree.secondaryBifurcations.enumerated()), id: \.element.id) { idx, bp in
                            secondaryBPRow(index: idx, bp: bp)
                        }
                    }
                }

                Divider()

                // Trivial Bifurcation Points (Depth 0 -> 1)
                if !vm.tree.trivialBifurcations.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Trivial BPs (\(vm.tree.trivialBifurcations.count))", systemImage: "circle.dotted")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)

                        ForEach(vm.tree.trivialBifurcations) { bif in
                            trivialBPRow(bif: bif)
                        }
                    }
                }
            }
            .padding(12)
        }
    }

    private func branchRow(index: Int, branch br: Branch) -> some View {
        let isHidden = vm.hiddenBranchIDs.contains(br.id)
        let color = Color(nsColor: ScientificPalette.nsColor(branchIndex: index, depth: br.depth, colorByDepth: vm.colorByDepth))
        let hasStable = br.points.contains { $0.nNeg == 0 }
        let allUnchecked = !br.points.isEmpty && br.points.allSatisfy { $0.nNeg < 0 }

        return HStack(spacing: 7) {
            if br.depth >= 2 {
                Image(systemName: "arrow.turn.down.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.leading, CGFloat((br.depth - 1) * 8))
            }

            Button {
                vm.toggleBranchVisibility(br.id)
            } label: {
                Image(systemName: isHidden ? "eye.slash" : "eye.fill")
                    .font(.caption)
                    .foregroundStyle(isHidden ? .tertiary : .secondary)
            }
            .buttonStyle(.plain)

            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
                .opacity(isHidden ? 0.3 : 1.0)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(br.label)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(isHidden ? .secondary : .primary)
                        .lineLimit(1)
                    Text("D\(br.depth)")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(color.opacity(0.16))
                        .foregroundStyle(color)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                }
                Text("\(br.points.count) pts · \(br.folds.count) folds · \(br.maxwells.count) GEM · \(allUnchecked ? "n₋ unchecked" : (hasStable ? "has stable" : "unstable"))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .background(
            vm.inspection.pinned?.branchID == br.id
                ? Color.accentColor.opacity(0.10)
                : Color(nsColor: .controlBackgroundColor).opacity(0.45)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture {
            if !br.points.isEmpty {
                let mid = br.points.count / 2
                vm.focusOnPoint(br.points[mid], branchID: br.id, label: br.label)
            }
        }
    }

    private func secondaryBPRow(index: Int, bp: SecondaryBifurcation) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Image(systemName: "square.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(.orange)
                Text("S\(index + 1) on \(bp.parentBranchLabel)")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text("D\(bp.depth)")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.orange)
            }
            HStack(spacing: 8) {
                Text("\(vm.activeParamLabel)=\(String(format: "%.5f", bp.mu))")
                Text("n≈\(bp.modeN)")
                Text("Fred=\(String(format: "%.1e", bp.fredholmRatio))")
            }
            .font(.system(.caption2, design: .monospaced))
            .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                Button("Inspect") {
                    vm.focusOnSecondaryBP(bp, index: index)
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)

                Button("Trace +") {
                    vm.traceSecondaryBP(bp, sign: 1)
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)
                .disabled(vm.isSolving)

                Button("Trace −") {
                    vm.traceSecondaryBP(bp, sign: -1)
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)
                .disabled(vm.isSolving)

                Spacer()
                if !bp.tracedChildBranchIDs.isEmpty {
                    Text("\(bp.tracedChildBranchIDs.count) traced")
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
            }
        }
        .padding(7)
        .background(Color.orange.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.orange.opacity(0.22), lineWidth: 0.8))
        .contentShape(Rectangle())
        .onTapGesture {
            vm.focusOnSecondaryBP(bp, index: index)
        }
    }

    private func trivialBPRow(bif: BifurcationPoint) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                let tagPart = bif.symmetryTag.map { " · \($0)" } ?? ""
                Text("n = \(bif.modeN)\(tagPart) (\(bif.direction > 0 ? "entry" : "exit"))")
                    .font(.caption.weight(.medium))
                Text("\(vm.activeParamLabel) = \(String(format: "%.6f", bif.muC))")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("+v") { vm.traceTrivialBP(bif, sign: 1, pinMidpoint: false) }
                .controlSize(.mini)
                .buttonStyle(.bordered)
                .disabled(vm.isSolving)
            Button("−v") { vm.traceTrivialBP(bif, sign: -1, pinMidpoint: false) }
                .controlSize(.mini)
                .buttonStyle(.bordered)
                .disabled(vm.isSolving)
            if bif.modeN % 2 == 0 && !(vm.activeModel?.defaultGoldstonePinDOFs.isEmpty ?? true) {
                Button("Pin") { vm.traceTrivialBP(bif, sign: -1, pinMidpoint: true) }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                    .disabled(vm.isSolving)
                    .help("Trace −v with midpoint pin w(0.5)=0 for interior Goldstone modes")
            }
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }

    // MARK: - Tab 2: Exact Numerical Receipts (Folds, Maxwells, Secondary BPs)

    private var receiptsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Folds Table
                VStack(alignment: .leading, spacing: 5) {
                    Label("Refined Fold / Limit Points (▲)", systemImage: "triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    let allFolds: [(Branch, BranchPoint)] = vm.tree.branches.flatMap { br in br.folds.map { (br, $0) } }
                    if allFolds.isEmpty {
                        Text("None detected.").font(.caption).foregroundStyle(.tertiary)
                    } else {
                        ForEach(allFolds, id: \.1.id) { br, fp in
                            Button {
                                vm.focusOnPoint(fp, branchID: br.id, label: "\(br.label) [Fold]")
                            } label: {
                                HStack {
                                    Text(br.label).font(.caption.weight(.medium)).lineLimit(1)
                                    Spacer()
                                    Text("\(vm.activeParamLabel)=\(String(format: "%.6f", fp.mu))")
                                    Text("E=\(String(format: "%.5f", fp.energy))")
                                }
                                .font(.system(.caption2, design: .monospaced))
                                .padding(5)
                                .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Divider()

                // Maxwell Points Table
                VStack(alignment: .leading, spacing: 5) {
                    Label("Refined Maxwell / GEM Points (◆)", systemImage: "diamond.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    let allMaxwells: [(Branch, BranchPoint)] = vm.tree.branches.flatMap { br in br.maxwells.map { (br, $0) } }
                    if allMaxwells.isEmpty {
                        Text("None detected.").font(.caption).foregroundStyle(.tertiary)
                    } else {
                        ForEach(allMaxwells, id: \.1.id) { br, mp in
                            Button {
                                vm.focusOnPoint(mp, branchID: br.id, label: "\(br.label) [Maxwell]")
                            } label: {
                                HStack {
                                    Text(br.label).font(.caption.weight(.medium)).lineLimit(1)
                                    Spacer()
                                    Text("\(vm.activeParamLabel)=\(String(format: "%.6f", mp.mu))")
                                    Text("E=\(String(format: "%.5f", mp.energy))")
                                }
                                .font(.system(.caption2, design: .monospaced))
                                .padding(5)
                                .background(Color.green.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Divider()

                // Secondary Bifurcation Points Table
                VStack(alignment: .leading, spacing: 5) {
                    Label("Secondary Bifurcation Points (■)", systemImage: "square.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    if vm.tree.secondaryBifurcations.isEmpty {
                        Text("None detected.").font(.caption).foregroundStyle(.tertiary)
                    } else {
                        ForEach(Array(vm.tree.secondaryBifurcations.enumerated()), id: \.element.id) { idx, bp in
                            Button {
                                vm.focusOnSecondaryBP(bp, index: idx)
                            } label: {
                                HStack {
                                    Text("S\(idx + 1) \(bp.parentBranchLabel)").font(.caption.weight(.medium)).lineLimit(1)
                                    Spacer()
                                    Text("\(vm.activeParamLabel)=\(String(format: "%.6f", bp.mu))")
                                    Text("n≈\(bp.modeN)")
                                }
                                .font(.system(.caption2, design: .monospaced))
                                .padding(5)
                                .background(Color.orange.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Divider()

                // Branch Summary (min dE & reconnection)
                VStack(alignment: .leading, spacing: 5) {
                    Label("Branch Energy Extrema", systemImage: "chart.bar.xaxis")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    ForEach(vm.tree.branches) { br in
                        let minDE = br.points.map(\.extra.dE).min() ?? 0.0
                        let muEnd = br.points.last?.mu ?? br.muStart
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(br.label).font(.caption.weight(.semibold))
                                Spacer()
                                Text(br.stopReason).font(.caption2).foregroundStyle(.secondary)
                            }
                            Text("min ΔE = \(String(format: "%.6f", minDE)) · μ_end = \(String(format: "%.5f", muEnd))")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(5)
                        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            .padding(12)
        }
    }
}
