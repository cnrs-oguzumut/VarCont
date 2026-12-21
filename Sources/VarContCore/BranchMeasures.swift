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
    case filmStress = "Film Stress σ_film"
    case intactStress11 = "XRD Intact Stress ⟨σ₁₁⟩"
    case intactStress22 = "XRD Intact Stress ⟨σ₂₂⟩"
    case intactVonMises = "XRD Intact Stress ⟨σ_vM⟩"
    case intactStress11Std = "XRD Stress Std(σ₁₁)"
    case intactStress22Std = "XRD Stress Std(σ₂₂)"
    case intactVonMisesStd = "XRD Stress Std(σ_vM)"
    case intactStress11Var = "XRD Stress Var(σ₁₁)"
    case intactStress22Var = "XRD Stress Var(σ₂₂)"
    case intactVonMisesVar = "XRD Stress Var(σ_vM)"
    case intactAreaFraction = "Intact Area Fraction f_intact"
    case solverGradNorm = "Solver Grad Norm ‖g‖_P"
    case maxAbsWz = "Peak Buckling max |w_z|"
    case bendingEnergy = "Bending Energy E_bend"

    public var id: String { rawValue }

    public func shortLabel(for formulation: FormulationKind, paramLabel: String) -> String {
        let isEul = (formulation == .eulerian)
        let is2D = (formulation == .lagrangian2D)
        let isPF = (formulation == .phaseField2D || formulation == .phaseField1D)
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
        case .filmStress: return "σ_f"
        case .intactStress11: return "⟨σ₁₁⟩_intact"
        case .intactStress22: return "⟨σ₂₂⟩_intact"
        case .intactVonMises: return "⟨σ_vM⟩_intact"
        case .intactStress11Std: return "Std(σ₁₁)"
        case .intactStress22Std: return "Std(σ₂₂)"
        case .intactVonMisesStd: return "Std(σ_vM)"
        case .intactStress11Var: return "Var(σ₁₁)"
        case .intactStress22Var: return "Var(σ₂₂)"
        case .intactVonMisesVar: return "Var(σ_vM)"
        case .intactAreaFraction: return "f_intact"
        case .solverGradNorm: return "‖g‖_P"
        case .maxAbsWz: return "max |w_z|"
        case .bendingEnergy: return "E_bend"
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
        case .filmStress: return pt.extra.filmStress.isFinite ? pt.extra.filmStress : pt.extra.deviceForceP
        case .intactStress11: return pt.extra.intactStress11
        case .intactStress22: return pt.extra.intactStress22
        case .intactVonMises: return pt.extra.intactVonMises
        case .intactStress11Std: return pt.extra.intactStress11Std
        case .intactStress22Std: return pt.extra.intactStress22Std
        case .intactVonMisesStd: return pt.extra.intactVonMisesStd
        case .intactStress11Var: return pt.extra.intactStress11Std.isFinite ? (pt.extra.intactStress11Std * pt.extra.intactStress11Std) : .nan
        case .intactStress22Var: return pt.extra.intactStress22Std.isFinite ? (pt.extra.intactStress22Std * pt.extra.intactStress22Std) : .nan
        case .intactVonMisesVar: return pt.extra.intactVonMisesStd.isFinite ? (pt.extra.intactVonMisesStd * pt.extra.intactVonMisesStd) : .nan
        case .intactAreaFraction: return pt.extra.intactAreaFraction
        case .solverGradNorm: return pt.extra.solverGradNorm
        case .maxAbsWz: return pt.extra.maxAbsWz
        case .bendingEnergy: return pt.extra.bendingEnergy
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
        case .filmStress: return bp.extra.filmStress.isFinite ? bp.extra.filmStress : bp.extra.deviceForceP
        case .intactStress11: return bp.extra.intactStress11
        case .intactStress22: return bp.extra.intactStress22
        case .intactVonMises: return bp.extra.intactVonMises
        case .intactStress11Std: return bp.extra.intactStress11Std
        case .intactStress22Std: return bp.extra.intactStress22Std
        case .intactVonMisesStd: return bp.extra.intactVonMisesStd
        case .intactStress11Var: return bp.extra.intactStress11Std.isFinite ? (bp.extra.intactStress11Std * bp.extra.intactStress11Std) : .nan
        case .intactStress22Var: return bp.extra.intactStress22Std.isFinite ? (bp.extra.intactStress22Std * bp.extra.intactStress22Std) : .nan
        case .intactVonMisesVar: return bp.extra.intactVonMisesStd.isFinite ? (bp.extra.intactVonMisesStd * bp.extra.intactVonMisesStd) : .nan
        case .intactAreaFraction: return bp.extra.intactAreaFraction
        case .solverGradNorm: return bp.extra.solverGradNorm
        case .maxAbsWz: return bp.extra.maxAbsWz
        case .bendingEnergy: return bp.extra.bendingEnergy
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
        v.isFinite ? String(format: "%.12g", v) : ""
    }

    private static func csvEscape(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") || s.contains("\r") {
            let escaped = s.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        return s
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

    public static func exportCSV(tree: BifurcationTree, ne: Int, includeTrivial: Bool = false, includeBuckling: Bool = false) -> String {
        let hasFilmStress = tree.branches.contains { $0.points.contains { $0.extra.filmStress.isFinite } }
            || tree.trivialSamples.contains { $0.extra.filmStress.isFinite }
        let hasIntactStress = tree.branches.contains {
            $0.points.contains {
                $0.extra.intactStress11.isFinite || $0.extra.intactStress22.isFinite
                    || $0.extra.intactVonMises.isFinite
                    || $0.extra.intactStress11Std.isFinite || $0.extra.intactStress22Std.isFinite
                    || $0.extra.intactVonMisesStd.isFinite
                    || $0.extra.intactAreaFraction.isFinite
            }
        } || tree.trivialSamples.contains {
            $0.extra.intactStress11.isFinite || $0.extra.intactStress22.isFinite
                || $0.extra.intactVonMises.isFinite
                || $0.extra.intactStress11Std.isFinite || $0.extra.intactStress22Std.isFinite
                || $0.extra.intactVonMisesStd.isFinite
                || $0.extra.intactAreaFraction.isFinite
        }
        let hasBuckling = includeBuckling
            || tree.branches.contains { $0.points.contains { $0.extra.maxAbsWz != 0.0 || $0.extra.bendingEnergy != 0.0 } }
            || tree.trivialSamples.contains { $0.extra.maxAbsWz != 0.0 || $0.extra.bendingEnergy != 0.0 }
        let hasSolverGradNorm = tree.branches.contains { $0.points.contains { $0.extra.solverGradNorm.isFinite || $0.extra.solverConverged.isFinite || $0.extra.solverIters.isFinite } }
            || tree.trivialSamples.contains { $0.extra.solverGradNorm.isFinite || $0.extra.solverConverged.isFinite || $0.extra.solverIters.isFinite }
        var header = "branch_label,depth,mode_n,sign,mu,energy,dE,force,amp_S,phi_L1,norm_L2,kappa_raw,kappa_ST21,kappa_H1,n_neg,is_fold,max_field,min_field,field_left,field_right,field_mid,beta_S,nu_S,transverse_norm_L2,max_damage,crack_length,elastic_energy,fracture_energy"
        if hasFilmStress { header += ",film_stress" }
        if hasIntactStress { header += ",sigma11_intact,sigma22_intact,intact_area_frac,sigma_vm_intact,sigma11_intact_std,sigma22_intact_std,sigma_vm_intact_std,sigma11_intact_var,sigma22_intact_var,sigma_vm_intact_var" }
        if hasBuckling { header += ",max_abs_wz,bending_energy" }
        if hasSolverGradNorm { header += ",solver_grad_norm,solver_kkt_grad_norm,solver_max_viol,solver_iters,solver_converged" }
        var lines: [String] = [header]
        lines.reserveCapacity(tree.branches.reduce(tree.trivialSamples.count + 1) { $0 + $1.points.count })

        func appendPointRow(label: String, depth: Int, modeN: Int, sign: Int, pt: BranchPoint) {
            let safeLabel = csvEscape(label.replacingOccurrences(of: ",", with: ";"))
            var cols = [
                safeLabel,
                "\(depth)",
                "\(modeN)",
                "\(sign)",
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
            ]
            if hasFilmStress {
                cols.append(fmtCSV(pt.extra.filmStress))
            }
            if hasIntactStress {
                cols.append(fmtCSV(pt.extra.intactStress11))
                cols.append(fmtCSV(pt.extra.intactStress22))
                cols.append(fmtCSV(pt.extra.intactAreaFraction))
                cols.append(fmtCSV(pt.extra.intactVonMises))
                cols.append(fmtCSV(pt.extra.intactStress11Std))
                cols.append(fmtCSV(pt.extra.intactStress22Std))
                cols.append(fmtCSV(pt.extra.intactVonMisesStd))
                let v11 = pt.extra.intactStress11Std.isFinite ? pt.extra.intactStress11Std * pt.extra.intactStress11Std : .nan
                let v22 = pt.extra.intactStress22Std.isFinite ? pt.extra.intactStress22Std * pt.extra.intactStress22Std : .nan
                let vVM = pt.extra.intactVonMisesStd.isFinite ? pt.extra.intactVonMisesStd * pt.extra.intactVonMisesStd : .nan
                cols.append(fmtCSV(v11))
                cols.append(fmtCSV(v22))
                cols.append(fmtCSV(vVM))
            }
            if hasBuckling {
                cols.append(fmtCSV(pt.extra.maxAbsWz))
                cols.append(fmtCSV(pt.extra.bendingEnergy))
            }
            if hasSolverGradNorm {
                cols.append(fmtCSV(pt.extra.solverGradNorm))
                cols.append(fmtCSV(pt.extra.solverKKTGradNorm))
                cols.append(fmtCSV(pt.extra.solverMaxViol))
                cols.append(fmtCSV(pt.extra.solverIters))
                cols.append(fmtCSV(pt.extra.solverConverged))
            }
            lines.append(cols.joined(separator: ","))
        }

        if includeTrivial {
            for pt in tree.trivialSamples {
                appendPointRow(label: "Trivial (Homogeneous)", depth: 0, modeN: 0, sign: 0, pt: pt)
            }
        }
        for br in tree.branches {
            for pt in br.points {
                appendPointRow(label: br.label, depth: br.depth, modeN: br.modeN, sign: br.sign, pt: pt)
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Export any 2D spatial snapshot (Phase-Field Fracture or 2D Scalar) as an Autoplot-ready RFC-4180 CSV grid.
    public static func exportFieldSnapshot2DCSV(snapshot: FieldSnapshot2D, deformScale: Double = 0.0) -> String {
        let gnx = snapshot.gridNx
        let gny = snapshot.gridNy
        var lines: [String] = []
        lines.reserveCapacity(gnx * gny + 1)

        if snapshot.isPhaseField {
            let hasPSub = (snapshot.substratePlasticStrain != nil)
            let hasVMSub = (snapshot.substrateVonMises != nil)
            let hasWz = (snapshot.wz != nil)
            let hasSigMin = (snapshot.minPrincipalStress != nil)
            let hasGrainOrient = (snapshot.grainOrientation != nil)
            let hasGrainMod = (snapshot.grainModulus != nil)
            let hasEsc = (snapshot.escapeEigenmode != nil)
            var header = "ix,iy,x,y,x_deformed,y_deformed,alpha,u1,u2,w1,w2,psi_plus,sigma_vm,conic_delta_alpha"
            if hasPSub { header += ",p_sub" }
            if hasVMSub { header += ",sigma_sub" }
            if hasWz { header += ",w_z" }
            if hasSigMin { header += ",sigma_min" }
            if hasGrainOrient { header += ",grain_orientation" }
            if hasGrainMod { header += ",grain_modulus" }
            if hasEsc { header += ",escape_eigenmode" }
            lines.append(header)
            let alphas = snapshot.alpha ?? []
            let u1s = snapshot.u1 ?? []
            let u2s = snapshot.u2 ?? []
            let w1s = snapshot.w1 ?? []
            let w2s = snapshot.w2 ?? []
            let psiP = snapshot.psiPlus ?? []
            let vms = snapshot.vonMises ?? []
            let conic = snapshot.conicMode ?? []
            let escMode = snapshot.escapeEigenmode ?? []
            let pSub = snapshot.substratePlasticStrain ?? []
            let vmSub = snapshot.substrateVonMises ?? []
            let wzs = snapshot.wz ?? []
            let sigMins = snapshot.minPrincipalStress ?? []
            let grainOrients = snapshot.grainOrientation ?? []
            let grainMods = snapshot.grainModulus ?? []
            let cellNx = max(1, gnx - 1)
            let cellNy = max(1, gny - 1)
            let vx = snapshot.vertexX
            let vy = snapshot.vertexY
            if snapshot.isUnstructured {
                let nV = snapshot.vertexCount
                lines.reserveCapacity(nV + 1)
                var nodalOrient = [Double](repeating: 0.0, count: hasGrainOrient ? nV : 0)
                var nodalMod = [Double](repeating: 0.0, count: hasGrainMod ? nV : 0)
                if (hasGrainOrient || hasGrainMod), let tris = snapshot.triIndices {
                    var counts = [Int](repeating: 0, count: nV)
                    let nE = tris.count / 3
                    for e in 0..<nE {
                        let base = 3 * e
                        let oVal = (hasGrainOrient && e < grainOrients.count) ? grainOrients[e] : 0.0
                        let mVal = (hasGrainMod && e < grainMods.count) ? grainMods[e] : 0.0
                        for c in 0..<3 {
                            let nd = Int(tris[base + c])
                            if nd >= 0 && nd < nV {
                                if hasGrainOrient { nodalOrient[nd] += oVal }
                                if hasGrainMod { nodalMod[nd] += mVal }
                                counts[nd] += 1
                            }
                        }
                    }
                    for nd in 0..<nV where counts[nd] > 1 {
                        let inv = 1.0 / Double(counts[nd])
                        if hasGrainOrient { nodalOrient[nd] *= inv }
                        if hasGrainMod { nodalMod[nd] *= inv }
                    }
                } else if (hasGrainOrient || hasGrainMod), let quads = snapshot.quadIndices {
                    var counts = [Int](repeating: 0, count: nV)
                    let nE = quads.count / 4
                    for e in 0..<nE {
                        let base = 4 * e
                        let oVal = (hasGrainOrient && e < grainOrients.count) ? grainOrients[e] : 0.0
                        let mVal = (hasGrainMod && e < grainMods.count) ? grainMods[e] : 0.0
                        for c in 0..<4 {
                            let nd = Int(quads[base + c])
                            if nd >= 0 && nd < nV {
                                if hasGrainOrient { nodalOrient[nd] += oVal }
                                if hasGrainMod { nodalMod[nd] += mVal }
                                counts[nd] += 1
                            }
                        }
                    }
                    for nd in 0..<nV where counts[nd] > 1 {
                        let inv = 1.0 / Double(counts[nd])
                        if hasGrainOrient { nodalOrient[nd] *= inv }
                        if hasGrainMod { nodalMod[nd] *= inv }
                    }
                }
                for idx in 0..<nV {
                    let x = (vx != nil && idx < vx!.count) ? vx![idx] : 0.0
                    let y = (vy != nil && idx < vy!.count) ? vy![idx] : 0.0
                    let u1v = idx < u1s.count ? u1s[idx] : 0.0
                    let u2v = idx < u2s.count ? u2s[idx] : 0.0
                    let xDef = x + deformScale * u1v
                    let yDef = y + deformScale * u2v
                    let av = idx < alphas.count ? fmtCSV(alphas[idx]) : ""
                    let u1Str = idx < u1s.count ? fmtCSV(u1v) : ""
                    let u2Str = idx < u2s.count ? fmtCSV(u2v) : ""
                    let w1Str = idx < w1s.count ? fmtCSV(w1s[idx]) : ""
                    let w2Str = idx < w2s.count ? fmtCSV(w2s[idx]) : ""
                    let psiStr = idx < psiP.count ? fmtCSV(psiP[idx]) : ""
                    let vmStr = idx < vms.count ? fmtCSV(vms[idx]) : ""
                    let cStr = idx < conic.count ? fmtCSV(conic[idx]) : ""
                    var rowStr = "\(idx),0,\(fmtCSV(x)),\(fmtCSV(y)),\(fmtCSV(xDef)),\(fmtCSV(yDef)),\(av),\(u1Str),\(u2Str),\(w1Str),\(w2Str),\(psiStr),\(vmStr),\(cStr)"
                    if hasPSub {
                        let psStr = idx < pSub.count ? fmtCSV(pSub[idx]) : ""
                        rowStr += ",\(psStr)"
                    }
                    if hasVMSub {
                        let vmsStr = idx < vmSub.count ? fmtCSV(vmSub[idx]) : ""
                        rowStr += ",\(vmsStr)"
                    }
                    if hasWz {
                        let wzStr = idx < wzs.count ? fmtCSV(wzs[idx]) : ""
                        rowStr += ",\(wzStr)"
                    }
                    if hasSigMin {
                        let smStr = idx < sigMins.count ? fmtCSV(sigMins[idx]) : ""
                        rowStr += ",\(smStr)"
                    }
                    if hasGrainOrient {
                        rowStr += ",\(fmtCSV(nodalOrient[idx]))"
                    }
                    if hasGrainMod {
                        rowStr += ",\(fmtCSV(nodalMod[idx]))"
                    }
                    if hasEsc {
                        let eStr = idx < escMode.count ? fmtCSV(escMode[idx]) : ""
                        rowStr += ",\(eStr)"
                    }
                    lines.append(rowStr)
                }
            } else {
                for iy in 0..<gny {
                    let row = iy * gnx
                    let yFallback = iy < snapshot.ys.count ? snapshot.ys[iy] : (snapshot.ly * Double(iy) / Double(max(1, gny - 1)))
                    for ix in 0..<gnx {
                        let idx = row + ix
                        let xFallback = ix < snapshot.xs.count ? snapshot.xs[ix] : (snapshot.lx * Double(ix) / Double(max(1, gnx - 1)))
                        let x = (vx != nil && idx < vx!.count) ? vx![idx] : xFallback
                        let y = (vy != nil && idx < vy!.count) ? vy![idx] : yFallback
                        let u1v = idx < u1s.count ? u1s[idx] : 0.0
                        let u2v = idx < u2s.count ? u2s[idx] : 0.0
                        let xDef = x + deformScale * u1v
                        let yDef = y + deformScale * u2v
                        let av = idx < alphas.count ? fmtCSV(alphas[idx]) : ""
                        let u1Str = idx < u1s.count ? fmtCSV(u1v) : ""
                        let u2Str = idx < u2s.count ? fmtCSV(u2v) : ""
                        let w1Str = idx < w1s.count ? fmtCSV(w1s[idx]) : ""
                        let w2Str = idx < w2s.count ? fmtCSV(w2s[idx]) : ""
                        let psiStr = idx < psiP.count ? fmtCSV(psiP[idx]) : ""
                        let vmStr = idx < vms.count ? fmtCSV(vms[idx]) : ""
                        let cStr = idx < conic.count ? fmtCSV(conic[idx]) : ""
                        var rowStr = "\(ix),\(iy),\(fmtCSV(x)),\(fmtCSV(y)),\(fmtCSV(xDef)),\(fmtCSV(yDef)),\(av),\(u1Str),\(u2Str),\(w1Str),\(w2Str),\(psiStr),\(vmStr),\(cStr)"
                        if hasPSub {
                            let psStr = idx < pSub.count ? fmtCSV(pSub[idx]) : ""
                            rowStr += ",\(psStr)"
                        }
                        if hasVMSub {
                            let vmsStr = idx < vmSub.count ? fmtCSV(vmSub[idx]) : ""
                            rowStr += ",\(vmsStr)"
                        }
                        if hasWz {
                            let wzStr = idx < wzs.count ? fmtCSV(wzs[idx]) : ""
                            rowStr += ",\(wzStr)"
                        }
                        if hasSigMin {
                            let smStr = idx < sigMins.count ? fmtCSV(sigMins[idx]) : ""
                            rowStr += ",\(smStr)"
                        }
                        if hasGrainOrient {
                            let cIdx = min(iy, cellNy - 1) * cellNx + min(ix, cellNx - 1)
                            let goStr = cIdx < grainOrients.count ? fmtCSV(grainOrients[cIdx]) : ""
                            rowStr += ",\(goStr)"
                        }
                        if hasGrainMod {
                            let cIdx = min(iy, cellNy - 1) * cellNx + min(ix, cellNx - 1)
                            let gmStr = cIdx < grainMods.count ? fmtCSV(grainMods[cIdx]) : ""
                            rowStr += ",\(gmStr)"
                        }
                        if hasEsc {
                            let eStr = idx < escMode.count ? fmtCSV(escMode[idx]) : ""
                            rowStr += ",\(eStr)"
                        }
                        lines.append(rowStr)
                    }
                }
            }
        } else {
            lines.append("ix,iy,x,y,u,w,gx,gy,grad_norm,min_ellipticity")
            for iy in 0..<gny {
                let row = iy * gnx
                let y = iy < snapshot.ys.count ? snapshot.ys[iy] : (snapshot.ly * Double(iy) / Double(max(1, gny - 1)))
                for ix in 0..<gnx {
                    let idx = row + ix
                    let x = ix < snapshot.xs.count ? snapshot.xs[ix] : (snapshot.lx * Double(ix) / Double(max(1, gnx - 1)))
                    let uStr = idx < snapshot.u.count ? fmtCSV(snapshot.u[idx]) : ""
                    let wStr = idx < snapshot.w.count ? fmtCSV(snapshot.w[idx]) : ""
                    let gxStr = idx < snapshot.gx.count ? fmtCSV(snapshot.gx[idx]) : ""
                    let gyStr = idx < snapshot.gy.count ? fmtCSV(snapshot.gy[idx]) : ""
                    let gnStr = idx < snapshot.gradNorm.count ? fmtCSV(snapshot.gradNorm[idx]) : ""
                    let ellStr = idx < snapshot.minEllipticity.count ? fmtCSV(snapshot.minEllipticity[idx]) : ""
                    lines.append("\(ix),\(iy),\(fmtCSV(x)),\(fmtCSV(y)),\(uStr),\(wStr),\(gxStr),\(gyStr),\(gnStr),\(ellStr)")
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Export a 1D spatial nodal profile as an Autoplot-ready RFC-4180 CSV table.
    public static func exportProfile1DCSV(profile: NodalProfile) -> String {
        let count = profile.coordX.count
        let isPF = profile.isPhaseField1D
        let hasSubW = (profile.substrateW != nil)
        let hasSubP = (profile.substratePlasticStrain != nil)
        let hasIntSlip = (profile.interfaceSlip != nil)
        let hasGc = (profile.gcField != nil)

        var header = "index,X_ref,y_eulerian,primary_field,displacement_w,stretch_F"
        if isPF { header += ",alpha" }
        if hasSubW { header += ",w_sub,eps_sub" }
        if hasSubP { header += ",p_sub" }
        if hasIntSlip { header += ",p_int" }
        if hasGc { header += ",gc" }
        var lines: [String] = [header]
        lines.reserveCapacity(count + 1)
        for i in 0..<count {
            let x = fmtCSV(profile.coordX[i])
            let y = i < profile.coordY.count ? fmtCSV(profile.coordY[i]) : ""
            let f = i < profile.primaryField.count ? fmtCSV(profile.primaryField[i]) : ""
            let w = i < profile.displacementW.count ? fmtCSV(profile.displacementW[i]) : ""
            let s = i < profile.stretchF.count ? fmtCSV(profile.stretchF[i]) : ""
            var row = "\(i),\(x),\(y),\(f),\(w),\(s)"
            if isPF {
                let av = (profile.alpha != nil && i < profile.alpha!.count) ? fmtCSV(profile.alpha![i]) : ""
                row += ",\(av)"
            }
            if hasSubW {
                let ws = (profile.substrateW != nil && i < profile.substrateW!.count) ? fmtCSV(profile.substrateW![i]) : ""
                let es = (profile.substrateStrain != nil && i < profile.substrateStrain!.count) ? fmtCSV(profile.substrateStrain![i]) : ""
                row += ",\(ws),\(es)"
            }
            if hasSubP {
                let ps = (profile.substratePlasticStrain != nil && i < profile.substratePlasticStrain!.count) ? fmtCSV(profile.substratePlasticStrain![i]) : ""
                row += ",\(ps)"
            }
            if hasIntSlip {
                let pi = (profile.interfaceSlip != nil && i < profile.interfaceSlip!.count) ? fmtCSV(profile.interfaceSlip![i]) : ""
                row += ",\(pi)"
            }
            if hasGc {
                let gcv = (profile.gcField != nil && i < profile.gcField!.count) ? fmtCSV(profile.gcField![i]) : ""
                row += ",\(gcv)"
            }
            lines.append(row)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Export 2D Phase-Field Fourier growth-rate map `sigma(qx, qy)` as an Autoplot-ready CSV table.
    public static func exportPhaseFieldStabilityMapCSV(map: PhaseFieldGrowthRateMap2D) -> String {
        let gN = max(2, map.gridN)
        var lines: [String] = ["ix,iy,qx,qy,q_mag,theta_deg,growth_rate"]
        lines.reserveCapacity(gN * gN + 1)
        for iy in 0..<gN {
            let qy = -map.qMax + (2.0 * map.qMax) * Double(iy) / Double(gN - 1)
            let row = iy * gN
            for ix in 0..<gN {
                let qx = -map.qMax + (2.0 * map.qMax) * Double(ix) / Double(gN - 1)
                let idx = row + ix
                let qMag = hypot(qx, qy)
                let thDeg = atan2(qy, qx) * 180.0 / Double.pi
                let sig = idx < map.sigmaGrid.count ? map.sigmaGrid[idx] : .nan
                lines.append("\(ix),\(iy),\(fmtCSV(qx)),\(fmtCSV(qy)),\(fmtCSV(qMag)),\(fmtCSV(thDeg)),\(fmtCSV(sig))")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Export 2D Scalar spinodal map `lambda_min(gx, gy)` as an Autoplot-ready CSV table.
    public static func exportSpinodalMap2DCSV(gridN: Int, gMin: Double, gMax: Double, minEllipticity: [Double]) -> String {
        let gN = max(2, gridN)
        var lines: [String] = ["ix,iy,gx,gy,min_ellipticity"]
        lines.reserveCapacity(gN * gN + 1)
        for iy in 0..<gN {
            let gy = gMin + (gMax - gMin) * Double(iy) / Double(gN - 1)
            let row = iy * gN
            for ix in 0..<gN {
                let gx = gMin + (gMax - gMin) * Double(ix) / Double(gN - 1)
                let idx = row + ix
                let ell = idx < minEllipticity.count ? minEllipticity[idx] : .nan
                lines.append("\(ix),\(iy),\(fmtCSV(gx)),\(fmtCSV(gy)),\(fmtCSV(ell))")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Export recorded inner minimization convergence history (iterations, energy, grad norm, violations, damage).
    public static func exportInnerMinimizationCSV(records: [InnerIterationRecord]) -> String {
        var lines: [String] = [
            "step_id,load_step,mu,outer_pass,inner_iter,cumul_iter,func_evals,energy,al_energy,grad_norm,max_violation,gamma_al,max_alpha,mean_alpha"
        ]
        lines.reserveCapacity(records.count + 1)
        for r in records {
            lines.append([
                "\(r.id)",
                "\(r.loadStep)",
                fmtCSV(r.mu),
                "\(r.outerPass)",
                "\(r.innerIter)",
                "\(r.cumulIter)",
                "\(r.funcEvals)",
                fmtCSV(r.energy),
                fmtCSV(r.alEnergy),
                fmtCSV(r.gradNorm),
                fmtCSV(r.maxViolation),
                fmtCSV(r.gammaAL),
                fmtCSV(r.maxAlpha),
                fmtCSV(r.meanAlpha)
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Export per-load-step L-BFGS convergence diagnostics (`lbfgs_convergence.csv`) verifying whether each accepted step met `gradTol` and `alTol`.
    public static func exportLBFGSConvergenceCSV(
        tree: BifurcationTree,
        gradTol: Double = .nan,
        alTol: Double = .nan
    ) -> String {
        var lines: [String] = [
            "branch_label,step,mu,energy,force,max_alpha,grad_norm_P,kkt_grad_norm_P,grad_tol,max_viol,al_tol,iters,converged"
        ]
        for br in tree.branches {
            let safeLabel = csvEscape(br.label.replacingOccurrences(of: ",", with: ";"))
            for (stepIdx, pt) in br.points.enumerated() where (pt.extra.solverGradNorm.isFinite || pt.extra.solverConverged.isFinite || pt.extra.solverIters.isFinite) {
                lines.append([
                    safeLabel,
                    "\(stepIdx)",
                    fmtCSV(pt.mu),
                    fmtCSV(pt.energy),
                    fmtCSV(pt.extra.deviceForceP),
                    fmtCSV(pt.extra.maxDamage),
                    fmtCSV(pt.extra.solverGradNorm),
                    fmtCSV(pt.extra.solverKKTGradNorm),
                    fmtCSV(gradTol),
                    fmtCSV(pt.extra.solverMaxViol),
                    fmtCSV(alTol),
                    fmtCSV(pt.extra.solverIters),
                    fmtCSV(pt.extra.solverConverged)
                ].joined(separator: ","))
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
