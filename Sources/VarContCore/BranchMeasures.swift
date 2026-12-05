import Foundation

/// Selectable bifurcation diagram axis measures (switchable instantaneously with zero recomputation).
public enum BifurcationMeasure: String, CaseIterable, Identifiable, Sendable, Codable {
    case mu = "Control Parameter"
    case energy = "Total Energy"
    case deltaEnergy = "Excess Energy ΔE"
    case force = "Conjugate Force (σ / P)"
    case ampS = "Strain Norm ‖w'‖_L²"
    case phiL1 = "L¹ Order Parameter φ_L¹"
    case normL2 = "Displacement Norm ‖w‖_L²"
    case kappaRaw = "Stability κ_raw = λ_min(K)"
    case kappaST21 = "Stability κ (ST21 h=10⁻³)"
    case kappaH1 = "Stability κ_H¹ = λ_min(K,S)"
    case morseIndex = "Morse Index n₋"
    case maxField = "Peak Field max(ε / η)"
    case minField = "Min Field min(ε / η)"
    case contrast = "Phase Contrast (max − min)"
    case leftField = "Left Boundary Field (s=0)"
    case rightField = "Right Boundary Field (s=1)"
    case midField = "Midpoint Field (s=0.5)"
    case betaS = "Dense Fraction β_S"
    case nuS = "Light Mass ν_S"
    case transverseNorm = "Transverse Variation ‖u_{,2}‖_L²"
    case maxDamage = "Peak Damage max(α)"
    case crackLength = "Crack Length Γ"
    case elasticEnergy = "Elastic Energy E_el"
    case fractureEnergy = "Fracture Energy E_frac"

    public var id: String { rawValue }

    public func shortLabel(for formulation: FormulationKind, paramLabel: String) -> String {
        let isEul = (formulation == .eulerian)
        let is2D = (formulation == .lagrangian2D)
        let isPF = (formulation == .phaseField2D)
        switch self {
        case .mu: return paramLabel
        case .energy: return isEul ? "J_α" : "E"
        case .deltaEnergy: return isEul ? "ΔJ_α" : "ΔE"
        case .force: return isEul ? "P" : "σ"
        case .ampS: return isPF ? "‖δz‖_S" : (is2D ? "‖∇w‖_L²" : "‖w'‖_L²")
        case .phiL1: return isPF ? "⟨α⟩" : "φ_L¹"
        case .normL2: return "‖w‖_L²"
        case .kappaRaw: return "κ_raw"
        case .kappaST21: return "κ (ST21)"
        case .kappaH1: return "κ_H¹"
        case .morseIndex: return "n₋"
        case .maxField: return isPF ? "max α" : (isEul ? "max η" : (is2D ? "max |∇u|" : "max ε"))
        case .minField: return isPF ? "min α" : (isEul ? "min η" : (is2D ? "min |∇u|" : "min ε"))
        case .contrast: return isPF ? "max α − min α" : (isEul ? "max η − min η" : (is2D ? "max|∇u|−min|∇u|" : "max ε − min ε"))
        case .leftField: return isPF ? "α(0)" : (isEul ? "η(0)" : (is2D ? "|∇u|(0)" : "ε(0)"))
        case .rightField: return isPF ? "α(L)" : (isEul ? "η(λ)" : (is2D ? "|∇u|(L)" : "ε(1)"))
        case .midField: return isPF ? "α(mid)" : (isEul ? "η(λ/2)" : (is2D ? "|∇u|(mid)" : "ε(1/2)"))
        case .betaS: return "β_S"
        case .nuS: return "ν_S"
        case .transverseNorm: return "‖u_{,2}‖_L²"
        case .maxDamage: return "max α"
        case .crackLength: return "Γ"
        case .elasticEnergy: return "E_el"
        case .fractureEnergy: return "E_frac"
        }
    }

    public func value(for pt: BranchPoint, ne: Int) -> Double {
        switch self {
        case .mu: return pt.mu
        case .energy: return pt.energy
        case .deltaEnergy: return pt.extra.dE
        case .force: return pt.extra.deviceForceP
        case .ampS: return pt.ampS
        case .phiL1: return pt.extra.phiL1
        case .normL2: return pt.extra.normL2
        case .kappaRaw: return pt.kappaRaw
        case .kappaST21: return pt.kappaRaw * Double(ne) / 1000.0
        case .kappaH1: return pt.kappaH1
        case .morseIndex: return pt.nNeg >= 0 ? Double(pt.nNeg) : .nan
        case .maxField: return pt.extra.maxField
        case .minField: return pt.extra.minField
        case .contrast: return pt.extra.maxField - pt.extra.minField
        case .leftField: return pt.extra.fieldLeft
        case .rightField: return pt.extra.fieldRight
        case .midField: return pt.extra.fieldMid
        case .betaS: return pt.extra.betaS
        case .nuS: return pt.extra.nuS
        case .transverseNorm: return pt.extra.transverseNormL2
        case .maxDamage: return pt.extra.maxDamage
        case .crackLength: return pt.extra.crackLength
        case .elasticEnergy: return pt.extra.elasticEnergy
        case .fractureEnergy: return pt.extra.fractureEnergy
        }
    }

    public func value(for bp: SecondaryBifurcation, ne: Int) -> Double {
        switch self {
        case .mu: return bp.mu
        case .energy: return bp.energy
        case .deltaEnergy: return bp.extra.dE
        case .force: return bp.extra.deviceForceP
        case .ampS: return bp.ampS
        case .phiL1: return bp.extra.phiL1
        case .normL2: return bp.extra.normL2
        case .kappaRaw: return bp.kappaRaw
        case .kappaST21: return bp.kappaRaw * Double(ne) / 1000.0
        case .kappaH1: return bp.kappaH1
        case .morseIndex: return Double(bp.eigIndex)
        case .maxField: return bp.extra.maxField
        case .minField: return bp.extra.minField
        case .contrast: return bp.extra.maxField - bp.extra.minField
        case .leftField: return bp.extra.fieldLeft
        case .rightField: return bp.extra.fieldRight
        case .midField: return bp.extra.fieldMid
        case .betaS: return bp.extra.betaS
        case .nuS: return bp.extra.nuS
        case .transverseNorm: return bp.extra.transverseNormL2
        case .maxDamage: return bp.extra.maxDamage
        case .crackLength: return bp.extra.crackLength
        case .elasticEnergy: return bp.extra.elasticEnergy
        case .fractureEnergy: return bp.extra.fractureEnergy
        }
    }

    /// Exact measure value for a SecondaryBifurcation given the mesh.
    public func value(for bp: SecondaryBifurcation, mesh: HermiteMesh1D) -> Double {
        value(for: bp, ne: mesh.ne)
    }
}

/// Export utilities for CSV, JSON, and LaTeX tables.
public enum BranchExporter {

    private static func fmtCSV(_ v: Double) -> String {
        v.isFinite ? String(format: "%.10g", v) : ""
    }

    private static func escapeLaTeX(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count + 8)
        for ch in s {
            switch ch {
            case "\\": out += "\\textbackslash{}"
            case "{": out += "\\{"
            case "}": out += "\\}"
            case "$": out += "\\$"
            case "&": out += "\\&"
            case "%": out += "\\%"
            case "#": out += "\\#"
            case "_": out += "\\_"
            case "^": out += "\\^{}"
            case "~": out += "\\~{}"
            case "→": out += "$\\to$"
            case "−": out += "$-$"
            case "α̇": out += "$\\dot{\\alpha}$"
            case "α": out += "$\\alpha$"
            case "≥": out += "$\\ge$"
            case "≤": out += "$\\le$"
            case "°": out += "$^\\circ$"
            case "±": out += "$\\pm$"
            case "×": out += "$\\times$"
            default: out.append(ch)
            }
        }
        return out
    }

    public static func exportCSV(tree: BifurcationTree, ne: Int) -> String {
        var lines: [String] = [
            "branch_label,depth,mode_n,sign,mu,energy,dE,force,amp_S,phi_L1,norm_L2,kappa_raw,kappa_ST21,kappa_H1,n_neg,is_fold,max_field,min_field,field_left,field_right,field_mid,beta_S,nu_S,transverse_norm_L2,max_damage,crack_length,elastic_energy,fracture_energy"
        ]
        for br in tree.branches {
            let safeLabel = br.label.replacingOccurrences(of: ",", with: ";")
            for pt in br.points {
                let row = [
                    safeLabel,
                    "\(br.depth)",
                    "\(br.modeN)",
                    "\(br.sign)",
                    fmtCSV(pt.mu),
                    fmtCSV(pt.energy),
                    fmtCSV(pt.extra.dE),
                    fmtCSV(pt.extra.deviceForceP),
                    fmtCSV(pt.ampS),
                    fmtCSV(pt.extra.phiL1),
                    fmtCSV(pt.extra.normL2),
                    fmtCSV(pt.kappaRaw),
                    fmtCSV(pt.kappaRaw * Double(ne) / 1000.0),
                    fmtCSV(pt.kappaH1),
                    pt.nNeg >= 0 ? "\(pt.nNeg)" : "",
                    pt.isFold ? "1" : "0",
                    fmtCSV(pt.extra.maxField),
                    fmtCSV(pt.extra.minField),
                    fmtCSV(pt.extra.fieldLeft),
                    fmtCSV(pt.extra.fieldRight),
                    fmtCSV(pt.extra.fieldMid),
                    fmtCSV(pt.extra.betaS),
                    fmtCSV(pt.extra.nuS),
                    fmtCSV(pt.extra.transverseNormL2),
                    fmtCSV(pt.extra.maxDamage),
                    fmtCSV(pt.extra.crackLength),
                    fmtCSV(pt.extra.elasticEnergy),
                    fmtCSV(pt.extra.fractureEnergy)
                ].joined(separator: ",")
                lines.append(row)
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func exportLaTeXSummary(tree: BifurcationTree, paramSymbol: String = "\\mu") -> String {
        var out = """
        \\begin{table}[h]
        \\centering
        \\begin{tabular}{lcccccl}
        \\hline
        Branch & Depth & Mode & Folds ($\(paramSymbol)$) & Maxwells ($\(paramSymbol)$) & $\\min \\Delta E$ & Status \\\\
        \\hline

        """
        for br in tree.branches {
            let foldsStr = br.folds.isEmpty ? "---" : br.folds.map { String(format: "%.6f", $0.mu) }.joined(separator: ", ")
            let maxStr = br.maxwells.isEmpty ? "---" : br.maxwells.map { String(format: "%.6f", $0.mu) }.joined(separator: ", ")
            let minDE = br.points.map(\.extra.dE).filter(\.isFinite).min() ?? 0.0
            let safeLabel = escapeLaTeX(br.label)
            let safeStop = escapeLaTeX(br.stopReason)
            out += "\(safeLabel) & \(br.depth) & \(br.modeN) & \(foldsStr) & \(maxStr) & \(String(format: "%.6f", minDE)) & \(safeStop) \\\\\n"
        }
        out += """
        \\hline
        \\end{tabular}
        \\caption{VarCont bifurcation tree summary (\(tree.branches.count) branches, \(tree.secondaryBifurcations.count) secondary bifurcation points).}
        \\end{table}
        """
        return out
    }

    public struct JSONReceipt: Codable, Sendable {
        public struct BranchSummary: Codable, Sendable {
            public let label: String
            public let depth: Int
            public let modeN: Int
            public let sign: Int
            public let nPoints: Int
            public let muStart: Double
            public let muEnd: Double
            public let folds: [Double]
            public let maxwells: [Double]
            public let minDeltaE: Double
            public let reconnected: Bool
            public let stopReason: String
        }
        public struct SecondaryBPSummary: Codable, Sendable {
            public let parentBranch: String
            public let depth: Int
            public let mu: Double
            public let energy: Double
            public let fredholmRatio: Double
            public let modeN: Int
        }
        public let elapsedSeconds: Double
        public let trivialBifurcations: [Double]
        public let branches: [BranchSummary]
        public let secondaryBifurcations: [SecondaryBPSummary]
    }

    public static func exportJSON(tree: BifurcationTree) throws -> Data {
        let receipt = JSONReceipt(
            elapsedSeconds: tree.elapsedSeconds,
            trivialBifurcations: tree.trivialBifurcations.map(\.muC),
            branches: tree.branches.map { br in
                JSONReceipt.BranchSummary(
                    label: br.label,
                    depth: br.depth,
                    modeN: br.modeN,
                    sign: br.sign,
                    nPoints: br.points.count,
                    muStart: br.muStart,
                    muEnd: br.points.last?.mu ?? br.muStart,
                    folds: br.folds.map(\.mu),
                    maxwells: br.maxwells.map(\.mu),
                    minDeltaE: br.points.map(\.extra.dE).filter(\.isFinite).min() ?? 0.0,
                    reconnected: br.reconnected,
                    stopReason: br.stopReason
                )
            },
            secondaryBifurcations: tree.secondaryBifurcations.map { bp in
                JSONReceipt.SecondaryBPSummary(
                    parentBranch: bp.parentBranchLabel,
                    depth: bp.depth,
                    mu: bp.mu,
                    energy: bp.energy,
                    fredholmRatio: bp.fredholmRatio,
                    modeN: bp.modeN
                )
            }
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "Inf",
            negativeInfinity: "-Inf",
            nan: "NaN"
        )
        return try enc.encode(receipt)
    }
}
