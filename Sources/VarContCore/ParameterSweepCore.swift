import Foundation

// MARK: - Axis Spacing & Generation

public enum SweepSpacingKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case linear = "Linear"
    case logarithmic = "Log"
    case explicitList = "List"

    public var id: String { rawValue }
}

public enum SweepAxisError: Error, Equatable, Sendable, LocalizedError {
    case invalidBounds(String)
    case nonPositiveLogBound(String)
    case emptyList
    case invalidToken(String)

    public var errorDescription: String? {
        switch self {
        case .invalidBounds(let msg): return msg
        case .nonPositiveLogBound(let msg): return msg
        case .emptyList: return "Enter at least one numeric value."
        case .invalidToken(let tok): return "Invalid number '\(tok)'."
        }
    }
}

public enum SweepAxisGenerator {
    /// Parses a finite number in strict POSIX dot-decimal format (including scientific notation like `1e-6`).
    /// Comma decimal separators are rejected.
    public static func parsePOSIXDouble(_ raw: String) -> Double? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, let v = Double(s), v.isFinite else { return nil }
        return v
    }

    /// Generates numeric sweep values using POSIX parsing and exact endpoint snapping.
    /// For integer axes, linear/log sequences are rounded and deduplicated preserving order.
    public static func generate(
        spacing: SweepSpacingKind,
        start: Double,
        end: Double,
        count: Int,
        explicitText: String,
        isInteger: Bool = false
    ) -> Result<[Double], SweepAxisError> {
        let raw: [Double]
        switch spacing {
        case .linear:
            guard start.isFinite && end.isFinite else {
                return .failure(.invalidBounds("Start and end must be finite numbers."))
            }
            let n = max(1, count)
            if n == 1 {
                raw = [start]
            } else {
                var vals: [Double] = []
                vals.reserveCapacity(n)
                for i in 0..<n {
                    if i == 0 {
                        vals.append(start)
                    } else if i == n - 1 {
                        vals.append(end)
                    } else {
                        let t = Double(i) / Double(n - 1)
                        vals.append(start + t * (end - start))
                    }
                }
                raw = vals
            }
        case .logarithmic:
            guard start.isFinite && end.isFinite else {
                return .failure(.invalidBounds("Start and end must be finite numbers."))
            }
            guard start > 0.0 && end > 0.0 else {
                return .failure(.nonPositiveLogBound("Log spacing requires strictly positive start and end values."))
            }
            let n = max(1, count)
            if n == 1 {
                raw = [start]
            } else {
                let loLog = log10(start)
                let hiLog = log10(end)
                var vals: [Double] = []
                vals.reserveCapacity(n)
                for i in 0..<n {
                    if i == 0 {
                        vals.append(start)
                    } else if i == n - 1 {
                        vals.append(end)
                    } else {
                        let t = Double(i) / Double(n - 1)
                        let v = pow(10.0, loLog + t * (hiLog - loLog))
                        vals.append(v.isFinite ? v : end)
                    }
                }
                raw = vals
            }
        case .explicitList:
            let tokens = explicitText
                .components(separatedBy: CharacterSet(charactersIn: ",; \t\r\n"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !tokens.isEmpty else {
                return .failure(.emptyList)
            }
            var parsed: [Double] = []
            parsed.reserveCapacity(tokens.count)
            for tok in tokens {
                guard let v = parsePOSIXDouble(tok) else {
                    return .failure(.invalidToken(tok))
                }
                parsed.append(v)
            }
            if isInteger {
                return .success(parsed.map { $0.rounded() })
            }
            return .success(parsed)
        }

        if isInteger {
            return .success(deduplicateOrdered(raw.map { $0.rounded() }))
        }
        return .success(raw)
    }

    public static func deduplicateOrdered(_ values: [Double]) -> [Double] {
        var seen: Set<Double> = []
        var out: [Double] = []
        out.reserveCapacity(values.count)
        for v in values {
            let norm = (v == 0.0) ? 0.0 : v
            if seen.insert(norm).inserted {
                out.append(norm)
            }
        }
        return out
    }
}

// MARK: - Summary Metrics

public enum SweepSummaryMetric: String, CaseIterable, Identifiable, Codable, Sendable {
    case peakForce = "Peak Force / Stress"
    case muAtPeakForce = "Control Param at Peak"
    case firstBifurcationMu = "First Bifurcation μ_BP1"
    case damageOnsetMu = "Damage Onset μ (α ≥ 0.1)"
    case nucleationMu = "Nucleation μ (α ≥ 0.5)"
    case propagationOnsetMu = "Propagation Onset μ (ΔΓ)"
    case finalCrackLength = "Final Crack Length Γ"
    case peakCrackLength = "Peak Crack Length Γ"
    case finalMaxDamage = "Final Peak Damage max(α)"
    case minDeltaEnergy = "Min Excess Energy ΔE"
    case finalEnergy = "Final Total Energy E"
    case finalElasticEnergy = "Final Elastic Energy E_el"
    case finalFractureEnergy = "Final Fracture Energy E_frac"
    case finalFilmStress = "Final Film Stress σ_f"
    case maxAmpS = "Max Strain Norm ‖w'‖"
    case peakAbsWz = "Peak Buckling max|w_z|"
    case maxBendingEnergy = "Max Bending Energy E_bend"
    case finalIntactStress11 = "Final Intact ⟨σ₁₁⟩"
    case finalIntactVonMises = "Final Intact ⟨σ_vM⟩"
    case finalIntactAreaFraction = "Final Intact Fraction"
    case convergedStepPercent = "Converged Steps (%)"
    case branchCount = "Branch Count"
    case foldCount = "Fold Count"
    case maxwellCount = "Maxwell Points"
    case secondaryBifCount = "Secondary BPs"
    case elapsedSeconds = "Elapsed Time (s)"

    // 2D Crack-Network Topology & Fragmentation Metrics (final state)
    case finalFragmentCount = "Fragment Count"
    case meanFragmentArea = "Mean Fragment Area"
    case largestFragmentFraction = "Largest Fragment Fraction"
    case meanCrackSpacing = "Mean Crack Spacing λ"
    case crackTipCount = "Free Crack Tips"
    case tJunctionCount = "T-Junctions"
    case yJunctionCount = "Y-Junctions"
    case crackOrientationOrder = "Crack Order S₂"

    public var id: String { rawValue }

    public var csvColumnName: String {
        switch self {
        case .peakForce: return "peak_force"
        case .muAtPeakForce: return "mu_at_peak_force"
        case .firstBifurcationMu: return "first_bifurcation_mu"
        case .damageOnsetMu: return "damage_onset_mu"
        case .nucleationMu: return "nucleation_mu"
        case .propagationOnsetMu: return "propagation_onset_mu"
        case .finalCrackLength: return "final_crack_length"
        case .peakCrackLength: return "peak_crack_length"
        case .finalMaxDamage: return "final_max_damage"
        case .minDeltaEnergy: return "min_delta_energy"
        case .finalEnergy: return "final_energy"
        case .finalElasticEnergy: return "final_elastic_energy"
        case .finalFractureEnergy: return "final_fracture_energy"
        case .finalFilmStress: return "final_film_stress"
        case .maxAmpS: return "max_amp_s"
        case .peakAbsWz: return "peak_abs_wz"
        case .maxBendingEnergy: return "max_bending_energy"
        case .finalIntactStress11: return "final_intact_stress11"
        case .finalIntactVonMises: return "final_intact_von_mises"
        case .finalIntactAreaFraction: return "final_intact_area_fraction"
        case .convergedStepPercent: return "converged_step_pct"
        case .branchCount: return "branch_count"
        case .foldCount: return "fold_count"
        case .maxwellCount: return "maxwell_count"
        case .secondaryBifCount: return "secondary_bp_count"
        case .elapsedSeconds: return "elapsed_seconds"
        case .finalFragmentCount: return "fragment_count"
        case .meanFragmentArea: return "mean_fragment_area"
        case .largestFragmentFraction: return "largest_fragment_fraction"
        case .meanCrackSpacing: return "mean_crack_spacing"
        case .crackTipCount: return "crack_tip_count"
        case .tJunctionCount: return "t_junction_count"
        case .yJunctionCount: return "y_junction_count"
        case .crackOrientationOrder: return "crack_order_s2"
        }
    }

    public func shortLabel(for formulation: FormulationKind, paramLabel: String) -> String {
        let isEul = (formulation == .eulerian)
        let is1DPF = (formulation == .phaseField1D)
        switch self {
        case .peakForce: return isEul ? "P_peak" : "σ_peak"
        case .muAtPeakForce: return "\(paramLabel)(peak)"
        case .firstBifurcationMu: return "\(paramLabel)_BP1"
        case .damageOnsetMu: return "\(paramLabel)_onset"
        case .nucleationMu: return "\(paramLabel)_nuc"
        case .propagationOnsetMu: return "\(paramLabel)_prop"
        case .finalCrackLength: return is1DPF ? "N_c,f" : "Γ_final"
        case .peakCrackLength: return is1DPF ? "N_c,max" : "Γ_max"
        case .finalMaxDamage: return "max(α)_f"
        case .minDeltaEnergy: return isEul ? "ΔJ_min" : "ΔE_min"
        case .finalEnergy: return isEul ? "J_final" : "E_final"
        case .finalElasticEnergy: return "E_el,f"
        case .finalFractureEnergy: return "E_frac,f"
        case .finalFilmStress: return "σ_film,f"
        case .maxAmpS: return "max ‖w'‖"
        case .peakAbsWz: return "max|w_z|"
        case .maxBendingEnergy: return "E_bend,max"
        case .finalIntactStress11: return "⟨σ₁₁⟩_f"
        case .finalIntactVonMises: return "⟨σ_vM⟩_f"
        case .finalIntactAreaFraction: return "f_intact,f"
        case .convergedStepPercent: return "Conv %"
        case .branchCount: return "Branches"
        case .foldCount: return "Folds"
        case .maxwellCount: return "Maxwells"
        case .secondaryBifCount: return "2° BPs"
        case .elapsedSeconds: return "Time (s)"
        case .finalFragmentCount: return "N_frag"
        case .meanFragmentArea: return "⟨A_frag⟩"
        case .largestFragmentFraction: return "f_max"
        case .meanCrackSpacing: return "λ_crack"
        case .crackTipCount: return "N_tips"
        case .tJunctionCount: return "N_T"
        case .yJunctionCount: return "N_Y"
        case .crackOrientationOrder: return "S₂"
        }
    }

    public func isRelevant(for formulation: FormulationKind, hasBuckling: Bool, hasSubstrate: Bool) -> Bool {
        let isPF = (formulation == .phaseField2D || formulation == .phaseField1D)
        let isPF2D = (formulation == .phaseField2D)
        let isCont = (formulation == .lagrangian || formulation == .eulerian || formulation == .lagrangian2D)
        switch self {
        case .peakForce, .muAtPeakForce, .minDeltaEnergy, .finalEnergy, .branchCount, .foldCount, .elapsedSeconds:
            return true
        case .firstBifurcationMu, .maxwellCount, .secondaryBifCount, .maxAmpS:
            return isCont || isPF
        case .convergedStepPercent:
            return isPF2D
        case .damageOnsetMu, .nucleationMu, .propagationOnsetMu, .finalCrackLength, .peakCrackLength,
             .finalMaxDamage, .finalElasticEnergy, .finalFractureEnergy:
            return isPF
        case .finalFilmStress:
            return isPF && hasSubstrate
        case .peakAbsWz, .maxBendingEnergy:
            return isPF2D && hasBuckling
        case .finalIntactStress11, .finalIntactVonMises, .finalIntactAreaFraction,
             .finalFragmentCount, .meanFragmentArea, .largestFragmentFraction,
             .meanCrackSpacing, .crackTipCount, .tJunctionCount, .yJunctionCount,
             .crackOrientationOrder:
            return isPF2D
        }
    }

    public func value(from summary: SweepRunSummary) -> Double {
        switch self {
        case .peakForce: return summary.peakForce
        case .muAtPeakForce: return summary.muAtPeakForce
        case .firstBifurcationMu: return summary.firstBifurcationMu
        case .damageOnsetMu: return summary.damageOnsetMu
        case .nucleationMu: return summary.nucleationMu
        case .propagationOnsetMu: return summary.propagationOnsetMu
        case .finalCrackLength: return summary.finalCrackLength
        case .peakCrackLength: return summary.peakCrackLength
        case .finalMaxDamage: return summary.finalMaxDamage
        case .minDeltaEnergy: return summary.minDeltaEnergy
        case .finalEnergy: return summary.finalEnergy
        case .finalElasticEnergy: return summary.finalElasticEnergy
        case .finalFractureEnergy: return summary.finalFractureEnergy
        case .finalFilmStress: return summary.finalFilmStress
        case .maxAmpS: return summary.maxAmpS
        case .peakAbsWz: return summary.peakAbsWz
        case .maxBendingEnergy: return summary.maxBendingEnergy
        case .finalIntactStress11: return summary.finalIntactStress11
        case .finalIntactVonMises: return summary.finalIntactVonMises
        case .finalIntactAreaFraction: return summary.finalIntactAreaFraction
        case .convergedStepPercent: return summary.convergedStepPercent
        case .branchCount: return Double(summary.branchCount)
        case .foldCount: return Double(summary.foldCount)
        case .maxwellCount: return Double(summary.maxwellCount)
        case .secondaryBifCount: return Double(summary.secondaryBifCount)
        case .elapsedSeconds: return summary.elapsedSeconds
        case .finalFragmentCount: return Double(summary.finalFragmentCount)
        case .meanFragmentArea: return summary.meanFragmentArea
        case .largestFragmentFraction: return summary.largestFragmentFraction
        case .meanCrackSpacing: return summary.meanCrackSpacing
        case .crackTipCount: return Double(summary.crackTipCount)
        case .tJunctionCount: return Double(summary.tJunctionCount)
        case .yJunctionCount: return Double(summary.yJunctionCount)
        case .crackOrientationOrder: return summary.crackOrientationOrder
        }
    }
}

public struct SweepRunSummary: Codable, Sendable, Equatable {
    public var peakForce: Double = .nan
    public var muAtPeakForce: Double = .nan
    public var firstBifurcationMu: Double = .nan
    public var damageOnsetMu: Double = .nan
    public var nucleationMu: Double = .nan
    public var propagationOnsetMu: Double = .nan
    public var finalCrackLength: Double = .nan
    public var peakCrackLength: Double = .nan
    public var finalMaxDamage: Double = .nan
    public var minDeltaEnergy: Double = .nan
    public var finalEnergy: Double = .nan
    public var finalElasticEnergy: Double = .nan
    public var finalFractureEnergy: Double = .nan
    public var finalFilmStress: Double = .nan
    public var maxAmpS: Double = .nan
    public var peakAbsWz: Double = .nan
    public var maxBendingEnergy: Double = .nan
    public var finalIntactStress11: Double = .nan
    public var finalIntactVonMises: Double = .nan
    public var finalIntactAreaFraction: Double = .nan
    public var convergedStepPercent: Double = .nan
    public var branchCount: Int = 0
    public var foldCount: Int = 0
    public var maxwellCount: Int = 0
    public var secondaryBifCount: Int = 0
    public var pointCount: Int = 0
    public var elapsedSeconds: Double = 0.0
    public var finalFragmentCount: Int = 0
    public var meanFragmentArea: Double = .nan
    public var largestFragmentFraction: Double = .nan
    public var meanCrackSpacing: Double = .nan
    public var crackTipCount: Int = 0
    public var tJunctionCount: Int = 0
    public var yJunctionCount: Int = 0
    public var crackOrientationOrder: Double = .nan

    public init(
        peakForce: Double = .nan,
        muAtPeakForce: Double = .nan,
        firstBifurcationMu: Double = .nan,
        damageOnsetMu: Double = .nan,
        nucleationMu: Double = .nan,
        propagationOnsetMu: Double = .nan,
        finalCrackLength: Double = .nan,
        peakCrackLength: Double = .nan,
        finalMaxDamage: Double = .nan,
        minDeltaEnergy: Double = .nan,
        finalEnergy: Double = .nan,
        finalElasticEnergy: Double = .nan,
        finalFractureEnergy: Double = .nan,
        finalFilmStress: Double = .nan,
        maxAmpS: Double = .nan,
        peakAbsWz: Double = .nan,
        maxBendingEnergy: Double = .nan,
        finalIntactStress11: Double = .nan,
        finalIntactVonMises: Double = .nan,
        finalIntactAreaFraction: Double = .nan,
        convergedStepPercent: Double = .nan,
        branchCount: Int = 0,
        foldCount: Int = 0,
        maxwellCount: Int = 0,
        secondaryBifCount: Int = 0,
        pointCount: Int = 0,
        elapsedSeconds: Double = 0.0,
        finalFragmentCount: Int = 0,
        meanFragmentArea: Double = .nan,
        largestFragmentFraction: Double = .nan,
        meanCrackSpacing: Double = .nan,
        crackTipCount: Int = 0,
        tJunctionCount: Int = 0,
        yJunctionCount: Int = 0,
        crackOrientationOrder: Double = .nan
    ) {
        self.peakForce = peakForce
        self.muAtPeakForce = muAtPeakForce
        self.firstBifurcationMu = firstBifurcationMu
        self.damageOnsetMu = damageOnsetMu
        self.nucleationMu = nucleationMu
        self.propagationOnsetMu = propagationOnsetMu
        self.finalCrackLength = finalCrackLength
        self.peakCrackLength = peakCrackLength
        self.finalMaxDamage = finalMaxDamage
        self.minDeltaEnergy = minDeltaEnergy
        self.finalEnergy = finalEnergy
        self.finalElasticEnergy = finalElasticEnergy
        self.finalFractureEnergy = finalFractureEnergy
        self.finalFilmStress = finalFilmStress
        self.maxAmpS = maxAmpS
        self.peakAbsWz = peakAbsWz
        self.maxBendingEnergy = maxBendingEnergy
        self.finalIntactStress11 = finalIntactStress11
        self.finalIntactVonMises = finalIntactVonMises
        self.finalIntactAreaFraction = finalIntactAreaFraction
        self.convergedStepPercent = convergedStepPercent
        self.branchCount = branchCount
        self.foldCount = foldCount
        self.maxwellCount = maxwellCount
        self.secondaryBifCount = secondaryBifCount
        self.pointCount = pointCount
        self.elapsedSeconds = elapsedSeconds
        self.finalFragmentCount = finalFragmentCount
        self.meanFragmentArea = meanFragmentArea
        self.largestFragmentFraction = largestFragmentFraction
        self.meanCrackSpacing = meanCrackSpacing
        self.crackTipCount = crackTipCount
        self.tJunctionCount = tJunctionCount
        self.yJunctionCount = yJunctionCount
        self.crackOrientationOrder = crackOrientationOrder
    }

    private enum CodingKeys: String, CodingKey {
        case peakForce, muAtPeakForce, firstBifurcationMu, damageOnsetMu, nucleationMu, propagationOnsetMu
        case finalCrackLength, peakCrackLength, finalMaxDamage, minDeltaEnergy
        case finalEnergy, finalElasticEnergy, finalFractureEnergy, finalFilmStress, maxAmpS
        case peakAbsWz, maxBendingEnergy, finalIntactStress11, finalIntactVonMises
        case finalIntactAreaFraction, convergedStepPercent
        case branchCount, foldCount, maxwellCount, secondaryBifCount, pointCount, elapsedSeconds
        case finalFragmentCount, meanFragmentArea, largestFragmentFraction, meanCrackSpacing
        case crackTipCount, tJunctionCount, yJunctionCount, crackOrientationOrder
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        peakForce = try c.decodeIfPresent(Double.self, forKey: .peakForce) ?? .nan
        muAtPeakForce = try c.decodeIfPresent(Double.self, forKey: .muAtPeakForce) ?? .nan
        firstBifurcationMu = try c.decodeIfPresent(Double.self, forKey: .firstBifurcationMu) ?? .nan
        damageOnsetMu = try c.decodeIfPresent(Double.self, forKey: .damageOnsetMu) ?? .nan
        nucleationMu = try c.decodeIfPresent(Double.self, forKey: .nucleationMu) ?? .nan
        propagationOnsetMu = try c.decodeIfPresent(Double.self, forKey: .propagationOnsetMu) ?? .nan
        finalCrackLength = try c.decodeIfPresent(Double.self, forKey: .finalCrackLength) ?? .nan
        peakCrackLength = try c.decodeIfPresent(Double.self, forKey: .peakCrackLength) ?? .nan
        finalMaxDamage = try c.decodeIfPresent(Double.self, forKey: .finalMaxDamage) ?? .nan
        minDeltaEnergy = try c.decodeIfPresent(Double.self, forKey: .minDeltaEnergy) ?? .nan
        finalEnergy = try c.decodeIfPresent(Double.self, forKey: .finalEnergy) ?? .nan
        finalElasticEnergy = try c.decodeIfPresent(Double.self, forKey: .finalElasticEnergy) ?? .nan
        finalFractureEnergy = try c.decodeIfPresent(Double.self, forKey: .finalFractureEnergy) ?? .nan
        finalFilmStress = try c.decodeIfPresent(Double.self, forKey: .finalFilmStress) ?? .nan
        maxAmpS = try c.decodeIfPresent(Double.self, forKey: .maxAmpS) ?? .nan
        peakAbsWz = try c.decodeIfPresent(Double.self, forKey: .peakAbsWz) ?? .nan
        maxBendingEnergy = try c.decodeIfPresent(Double.self, forKey: .maxBendingEnergy) ?? .nan
        finalIntactStress11 = try c.decodeIfPresent(Double.self, forKey: .finalIntactStress11) ?? .nan
        finalIntactVonMises = try c.decodeIfPresent(Double.self, forKey: .finalIntactVonMises) ?? .nan
        finalIntactAreaFraction = try c.decodeIfPresent(Double.self, forKey: .finalIntactAreaFraction) ?? .nan
        convergedStepPercent = try c.decodeIfPresent(Double.self, forKey: .convergedStepPercent) ?? .nan
        branchCount = try c.decodeIfPresent(Int.self, forKey: .branchCount) ?? 0
        foldCount = try c.decodeIfPresent(Int.self, forKey: .foldCount) ?? 0
        maxwellCount = try c.decodeIfPresent(Int.self, forKey: .maxwellCount) ?? 0
        secondaryBifCount = try c.decodeIfPresent(Int.self, forKey: .secondaryBifCount) ?? 0
        pointCount = try c.decodeIfPresent(Int.self, forKey: .pointCount) ?? 0
        elapsedSeconds = try c.decodeIfPresent(Double.self, forKey: .elapsedSeconds) ?? 0.0
        finalFragmentCount = try c.decodeIfPresent(Int.self, forKey: .finalFragmentCount) ?? 0
        meanFragmentArea = try c.decodeIfPresent(Double.self, forKey: .meanFragmentArea) ?? .nan
        largestFragmentFraction = try c.decodeIfPresent(Double.self, forKey: .largestFragmentFraction) ?? .nan
        meanCrackSpacing = try c.decodeIfPresent(Double.self, forKey: .meanCrackSpacing) ?? .nan
        crackTipCount = try c.decodeIfPresent(Int.self, forKey: .crackTipCount) ?? 0
        tJunctionCount = try c.decodeIfPresent(Int.self, forKey: .tJunctionCount) ?? 0
        yJunctionCount = try c.decodeIfPresent(Int.self, forKey: .yJunctionCount) ?? 0
        crackOrientationOrder = try c.decodeIfPresent(Double.self, forKey: .crackOrientationOrder) ?? .nan
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        func enc(_ v: Double, _ k: CodingKeys) throws {
            try c.encode(v.isFinite ? v : nil, forKey: k)
        }
        try enc(peakForce, .peakForce)
        try enc(muAtPeakForce, .muAtPeakForce)
        try enc(firstBifurcationMu, .firstBifurcationMu)
        try enc(damageOnsetMu, .damageOnsetMu)
        try enc(nucleationMu, .nucleationMu)
        try enc(propagationOnsetMu, .propagationOnsetMu)
        try enc(finalCrackLength, .finalCrackLength)
        try enc(peakCrackLength, .peakCrackLength)
        try enc(finalMaxDamage, .finalMaxDamage)
        try enc(minDeltaEnergy, .minDeltaEnergy)
        try enc(finalEnergy, .finalEnergy)
        try enc(finalElasticEnergy, .finalElasticEnergy)
        try enc(finalFractureEnergy, .finalFractureEnergy)
        try enc(finalFilmStress, .finalFilmStress)
        try enc(maxAmpS, .maxAmpS)
        try enc(peakAbsWz, .peakAbsWz)
        try enc(maxBendingEnergy, .maxBendingEnergy)
        try enc(finalIntactStress11, .finalIntactStress11)
        try enc(finalIntactVonMises, .finalIntactVonMises)
        try enc(finalIntactAreaFraction, .finalIntactAreaFraction)
        try enc(convergedStepPercent, .convergedStepPercent)
        try c.encode(branchCount, forKey: .branchCount)
        try c.encode(foldCount, forKey: .foldCount)
        try c.encode(maxwellCount, forKey: .maxwellCount)
        try c.encode(secondaryBifCount, forKey: .secondaryBifCount)
        try c.encode(pointCount, forKey: .pointCount)
        try enc(elapsedSeconds, .elapsedSeconds)
        try c.encode(finalFragmentCount, forKey: .finalFragmentCount)
        try enc(meanFragmentArea, .meanFragmentArea)
        try enc(largestFragmentFraction, .largestFragmentFraction)
        try enc(meanCrackSpacing, .meanCrackSpacing)
        try c.encode(crackTipCount, forKey: .crackTipCount)
        try c.encode(tJunctionCount, forKey: .tJunctionCount)
        try c.encode(yJunctionCount, forKey: .yJunctionCount)
        try enc(crackOrientationOrder, .crackOrientationOrder)
    }
}

// MARK: - Lightweight Scalar Curve Cache

public struct SweepScalarPoint: Codable, Sendable, Equatable {
    public var mu: Double
    public var energy: Double
    public var ampS: Double
    public var kappaRaw: Double
    public var kappaH1: Double
    public var nNeg: Int
    public var extra: StateExtra

    public init(from pt: BranchPoint) {
        self.mu = pt.mu
        self.energy = pt.energy
        self.ampS = pt.ampS
        self.kappaRaw = pt.kappaRaw
        self.kappaH1 = pt.kappaH1
        self.nNeg = pt.nNeg
        self.extra = pt.extra
    }

    public init(
        mu: Double,
        energy: Double,
        ampS: Double,
        kappaRaw: Double,
        kappaH1: Double,
        nNeg: Int,
        extra: StateExtra
    ) {
        self.mu = mu
        self.energy = energy
        self.ampS = ampS
        self.kappaRaw = kappaRaw
        self.kappaH1 = kappaH1
        self.nNeg = nNeg
        self.extra = extra
    }

    private enum CodingKeys: String, CodingKey {
        case mu, energy, ampS, kappaRaw, kappaH1, nNeg, extra
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mu = try c.decodeIfPresent(Double.self, forKey: .mu) ?? .nan
        energy = try c.decodeIfPresent(Double.self, forKey: .energy) ?? .nan
        ampS = try c.decodeIfPresent(Double.self, forKey: .ampS) ?? .nan
        kappaRaw = try c.decodeIfPresent(Double.self, forKey: .kappaRaw) ?? .nan
        kappaH1 = try c.decodeIfPresent(Double.self, forKey: .kappaH1) ?? .nan
        nNeg = try c.decodeIfPresent(Int.self, forKey: .nNeg) ?? -1
        extra = try c.decode(StateExtra.self, forKey: .extra)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mu.isFinite ? mu : nil, forKey: .mu)
        try c.encode(energy.isFinite ? energy : nil, forKey: .energy)
        try c.encode(ampS.isFinite ? ampS : nil, forKey: .ampS)
        try c.encode(kappaRaw.isFinite ? kappaRaw : nil, forKey: .kappaRaw)
        try c.encode(kappaH1.isFinite ? kappaH1 : nil, forKey: .kappaH1)
        try c.encode(nNeg, forKey: .nNeg)
        try c.encode(extra, forKey: .extra)
    }

    public func value(for measure: BifurcationMeasure, ne: Int) -> Double {
        switch measure {
        case .mu: return mu
        case .energy: return energy
        case .deltaEnergy: return extra.dE
        case .force: return extra.deviceForceP
        case .ampS: return ampS
        case .phiL1: return extra.phiL1
        case .normL2: return extra.normL2
        case .kappaRaw: return kappaRaw
        case .kappaST21: return kappaRaw * Double(ne) / 1000.0
        case .kappaH1: return kappaH1
        case .morseIndex: return nNeg >= 0 ? Double(nNeg) : .nan
        case .maxField: return extra.maxField
        case .minField: return extra.minField
        case .contrast: return extra.maxField - extra.minField
        case .leftField: return extra.fieldLeft
        case .rightField: return extra.fieldRight
        case .midField: return extra.fieldMid
        case .betaS: return extra.betaS
        case .nuS: return extra.nuS
        case .transverseNorm: return extra.transverseNormL2
        case .maxDamage: return extra.maxDamage
        case .crackLength: return extra.crackLength
        case .elasticEnergy: return extra.elasticEnergy
        case .fractureEnergy: return extra.fractureEnergy
        case .filmStress: return extra.filmStress.isFinite ? extra.filmStress : extra.deviceForceP
        case .intactStress11: return extra.intactStress11
        case .intactStress22: return extra.intactStress22
        case .intactVonMises: return extra.intactVonMises
        case .intactStress11Std: return extra.intactStress11Std
        case .intactStress22Std: return extra.intactStress22Std
        case .intactVonMisesStd: return extra.intactVonMisesStd
        case .intactStress11Var: return extra.intactStress11Std.isFinite ? (extra.intactStress11Std * extra.intactStress11Std) : .nan
        case .intactStress22Var: return extra.intactStress22Std.isFinite ? (extra.intactStress22Std * extra.intactStress22Std) : .nan
        case .intactVonMisesVar: return extra.intactVonMisesStd.isFinite ? (extra.intactVonMisesStd * extra.intactVonMisesStd) : .nan
        case .intactAreaFraction: return extra.intactAreaFraction
        case .solverGradNorm: return extra.solverGradNorm
        case .maxAbsWz: return extra.maxAbsWz
        case .bendingEnergy: return extra.bendingEnergy
        }
    }
}

public struct SweepScalarBranch: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var label: String
    public var depth: Int
    public var modeN: Int
    public var sign: Int
    public var stopReason: String
    public var foldCount: Int
    public var points: [SweepScalarPoint]

    public init(from branch: Branch) {
        self.id = branch.id
        self.label = branch.label
        self.depth = branch.depth
        self.modeN = branch.modeN
        self.sign = branch.sign
        self.stopReason = branch.stopReason
        self.foldCount = branch.folds.count
        self.points = branch.points.map { SweepScalarPoint(from: $0) }
    }

    public init(
        id: UUID = UUID(),
        label: String,
        depth: Int = 1,
        modeN: Int = 1,
        sign: Int = 1,
        stopReason: String = "",
        foldCount: Int = 0,
        points: [SweepScalarPoint]
    ) {
        self.id = id
        self.label = label
        self.depth = depth
        self.modeN = modeN
        self.sign = sign
        self.stopReason = stopReason
        self.foldCount = foldCount
        self.points = points
    }
}

public struct SweepBranchCurveXY: Sendable {
    public let label: String
    public let depth: Int
    public let points: [(x: Double, y: Double)]

    public init(label: String, depth: Int, points: [(x: Double, y: Double)]) {
        self.label = label
        self.depth = depth
        self.points = points
    }
}

public struct SweepScalarTree: Codable, Sendable, Equatable {
    public var ne: Int
    public var branches: [SweepScalarBranch]
    public var trivialSamples: [SweepScalarPoint]
    public var elapsedSeconds: Double
    public var formulation: FormulationKind
    public var hasBuckling: Bool
    public var hasSubstrate: Bool
    public var firstBifurcationMu: Double
    public var maxwellCount: Int
    public var secondaryBifCount: Int

    public init(
        from tree: BifurcationTree,
        ne: Int,
        elapsedSeconds: Double? = nil,
        formulation: FormulationKind = .phaseField2D,
        hasBuckling: Bool = false,
        hasSubstrate: Bool = false
    ) {
        self.ne = ne
        self.branches = tree.branches.map { SweepScalarBranch(from: $0) }
        self.trivialSamples = tree.trivialSamples.map { SweepScalarPoint(from: $0) }
        self.elapsedSeconds = elapsedSeconds ?? tree.elapsedSeconds
        self.formulation = formulation
        self.hasBuckling = hasBuckling
        self.hasSubstrate = hasSubstrate
        self.firstBifurcationMu = tree.trivialBifurcations.map(\.muC).filter(\.isFinite).min() ?? .nan
        self.maxwellCount = tree.branches.reduce(0) { $0 + $1.maxwells.count }
        self.secondaryBifCount = tree.secondaryBifurcations.count
    }

    public init(
        ne: Int,
        branches: [SweepScalarBranch] = [],
        trivialSamples: [SweepScalarPoint] = [],
        elapsedSeconds: Double = 0.0,
        formulation: FormulationKind = .phaseField2D,
        hasBuckling: Bool = false,
        hasSubstrate: Bool = false,
        firstBifurcationMu: Double = .nan,
        maxwellCount: Int = 0,
        secondaryBifCount: Int = 0
    ) {
        self.ne = ne
        self.branches = branches
        self.trivialSamples = trivialSamples
        self.elapsedSeconds = elapsedSeconds
        self.formulation = formulation
        self.hasBuckling = hasBuckling
        self.hasSubstrate = hasSubstrate
        self.firstBifurcationMu = firstBifurcationMu
        self.maxwellCount = maxwellCount
        self.secondaryBifCount = secondaryBifCount
    }

    private enum CodingKeys: String, CodingKey {
        case ne, branches, trivialSamples, elapsedSeconds
        case formulation, hasBuckling, hasSubstrate
        case firstBifurcationMu, maxwellCount, secondaryBifCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ne = try c.decode(Int.self, forKey: .ne)
        branches = try c.decodeIfPresent([SweepScalarBranch].self, forKey: .branches) ?? []
        trivialSamples = try c.decodeIfPresent([SweepScalarPoint].self, forKey: .trivialSamples) ?? []
        elapsedSeconds = try c.decodeIfPresent(Double.self, forKey: .elapsedSeconds) ?? 0.0
        formulation = try c.decodeIfPresent(FormulationKind.self, forKey: .formulation) ?? .phaseField2D
        hasBuckling = try c.decodeIfPresent(Bool.self, forKey: .hasBuckling) ?? false
        hasSubstrate = try c.decodeIfPresent(Bool.self, forKey: .hasSubstrate) ?? false
        firstBifurcationMu = try c.decodeIfPresent(Double.self, forKey: .firstBifurcationMu) ?? .nan
        maxwellCount = try c.decodeIfPresent(Int.self, forKey: .maxwellCount) ?? 0
        secondaryBifCount = try c.decodeIfPresent(Int.self, forKey: .secondaryBifCount) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ne, forKey: .ne)
        try c.encode(branches, forKey: .branches)
        try c.encode(trivialSamples, forKey: .trivialSamples)
        try c.encode(elapsedSeconds.isFinite ? elapsedSeconds : 0.0, forKey: .elapsedSeconds)
        try c.encode(formulation, forKey: .formulation)
        try c.encode(hasBuckling, forKey: .hasBuckling)
        try c.encode(hasSubstrate, forKey: .hasSubstrate)
        try c.encode(firstBifurcationMu.isFinite ? firstBifurcationMu : nil, forKey: .firstBifurcationMu)
        try c.encode(maxwellCount, forKey: .maxwellCount)
        try c.encode(secondaryBifCount, forKey: .secondaryBifCount)
    }

    /// Primary trajectory points for plotting and onset metrics (falls back to `trivialSamples` when zero branches).
    public var primaryPoints: [SweepScalarPoint] {
        if let first = branches.first, !first.points.isEmpty {
            return first.points
        }
        return trivialSamples
    }

    public var totalFoldCount: Int {
        branches.reduce(0) { $0 + $1.foldCount }
    }

    public func curveXY(xMeasure: BifurcationMeasure, yMeasure: BifurcationMeasure) -> [(x: Double, y: Double)] {
        primaryPoints.compactMap { pt in
            let x = pt.value(for: xMeasure, ne: ne)
            let y = pt.value(for: yMeasure, ne: ne)
            return (x.isFinite && y.isFinite) ? (x, y) : nil
        }
    }

    /// Returns XY polylines for all branches (falling back to trivialSamples when zero branches exist).
    public func allBranchCurvesXY(
        xMeasure: BifurcationMeasure,
        yMeasure: BifurcationMeasure,
        includeTrivial: Bool = false
    ) -> [SweepBranchCurveXY] {
        func mapPts(_ pts: [SweepScalarPoint]) -> [(x: Double, y: Double)] {
            pts.compactMap { pt in
                let x = pt.value(for: xMeasure, ne: ne)
                let y = pt.value(for: yMeasure, ne: ne)
                return (x.isFinite && y.isFinite) ? (x, y) : nil
            }
        }
        var out: [SweepBranchCurveXY] = []
        if includeTrivial && !trivialSamples.isEmpty {
            let tPts = mapPts(trivialSamples)
            if !tPts.isEmpty {
                out.append(SweepBranchCurveXY(label: "Trivial", depth: 0, points: tPts))
            }
        }
        if branches.isEmpty {
            if !includeTrivial && !trivialSamples.isEmpty {
                let tPts = mapPts(trivialSamples)
                if !tPts.isEmpty {
                    out.append(SweepBranchCurveXY(label: "Trivial", depth: 0, points: tPts))
                }
            }
        } else {
            for br in branches {
                let bPts = mapPts(br.points)
                if !bPts.isEmpty {
                    out.append(SweepBranchCurveXY(label: br.label, depth: br.depth, points: bPts))
                }
            }
        }
        return out
    }
}

// MARK: - Summary Extraction

public enum SweepSummaryExtractor {
    public static func extract(
        from tree: BifurcationTree,
        ne: Int,
        elapsedSeconds: Double,
        formulation: FormulationKind = .phaseField2D,
        hasBuckling: Bool = false,
        hasSubstrate: Bool = false
    ) -> SweepRunSummary {
        extract(from: SweepScalarTree(
            from: tree,
            ne: ne,
            elapsedSeconds: elapsedSeconds,
            formulation: formulation,
            hasBuckling: hasBuckling,
            hasSubstrate: hasSubstrate
        ))
    }

    public static func extract(
        from scalar: SweepScalarTree,
        formulation: FormulationKind? = nil,
        hasBuckling: Bool? = nil,
        hasSubstrate: Bool? = nil,
        finalTopology: CrackTopologySummary2D? = nil
    ) -> SweepRunSummary {
        let effForm = formulation ?? scalar.formulation
        let effBuck = hasBuckling ?? scalar.hasBuckling
        let effSub = hasSubstrate ?? scalar.hasSubstrate
        let isPF = (effForm == .phaseField2D || effForm == .phaseField1D)

        let primary = scalar.primaryPoints
        let allPoints: [SweepScalarPoint] = scalar.branches.isEmpty
            ? scalar.trivialSamples
            : scalar.branches.flatMap(\.points)

        var s = SweepRunSummary(
            firstBifurcationMu: scalar.firstBifurcationMu,
            branchCount: scalar.branches.count,
            foldCount: scalar.totalFoldCount,
            maxwellCount: scalar.maxwellCount,
            secondaryBifCount: scalar.secondaryBifCount,
            pointCount: allPoints.count,
            elapsedSeconds: scalar.elapsedSeconds
        )

        // Peak force / stress by maximum magnitude (handles pure compression where force <= 0).
        var bestForceMag = -1.0
        var minDE = Double.infinity
        var peakGamma = -Double.infinity
        var peakWz = -Double.infinity
        var maxBend = -Double.infinity
        var maxAmp = -Double.infinity
        var convTotal = 0
        var convPassed = 0

        for pt in allPoints {
            let f = pt.extra.deviceForceP
            if f.isFinite {
                let mag = abs(f)
                if mag > bestForceMag {
                    bestForceMag = mag
                    s.peakForce = f
                    s.muAtPeakForce = pt.mu
                }
            }
            if pt.extra.dE.isFinite && pt.extra.dE < minDE {
                minDE = pt.extra.dE
            }
            if pt.ampS.isFinite && pt.ampS > maxAmp {
                maxAmp = pt.ampS
            }
            if isPF && pt.extra.crackLength.isFinite && pt.extra.crackLength > peakGamma {
                peakGamma = pt.extra.crackLength
            }
            if effBuck && pt.extra.maxAbsWz.isFinite && pt.extra.maxAbsWz > peakWz {
                peakWz = pt.extra.maxAbsWz
            }
            if effBuck && pt.extra.bendingEnergy.isFinite && pt.extra.bendingEnergy > maxBend {
                maxBend = pt.extra.bendingEnergy
            }
            if pt.extra.solverConverged.isFinite {
                convTotal += 1
                if pt.extra.solverConverged >= 0.5 {
                    convPassed += 1
                }
            }
        }

        if minDE.isFinite { s.minDeltaEnergy = minDE }
        if maxAmp.isFinite { s.maxAmpS = maxAmp }
        if isPF && peakGamma.isFinite { s.peakCrackLength = peakGamma }
        if effBuck && peakWz.isFinite { s.peakAbsWz = peakWz }
        if effBuck && maxBend.isFinite { s.maxBendingEnergy = maxBend }
        // Keep .nan when no point reports finite solverConverged (5 of 6 solver paths).
        if convTotal > 0 {
            s.convergedStepPercent = 100.0 * Double(convPassed) / Double(convTotal)
        }

        // Final-state scalars from primary trajectory
        if let last = primary.last {
            if last.energy.isFinite { s.finalEnergy = last.energy }
            if isPF {
                if last.extra.crackLength.isFinite { s.finalCrackLength = last.extra.crackLength }
                if last.extra.maxDamage.isFinite { s.finalMaxDamage = last.extra.maxDamage }
                if last.extra.elasticEnergy.isFinite { s.finalElasticEnergy = last.extra.elasticEnergy }
                if last.extra.fractureEnergy.isFinite { s.finalFractureEnergy = last.extra.fractureEnergy }
                if effSub {
                    let fs = last.extra.filmStress.isFinite ? last.extra.filmStress : last.extra.deviceForceP
                    if fs.isFinite { s.finalFilmStress = fs }
                }
            }
            if effForm == .phaseField2D {
                if last.extra.intactStress11.isFinite { s.finalIntactStress11 = last.extra.intactStress11 }
                if last.extra.intactVonMises.isFinite { s.finalIntactVonMises = last.extra.intactVonMises }
                if last.extra.intactAreaFraction.isFinite { s.finalIntactAreaFraction = last.extra.intactAreaFraction }
            }
        }

        // Onset / nucleation crossings only for Phase-Field formulations
        if isPF {
            s.damageOnsetMu = firstCrossingMu(points: primary, threshold: 0.1) { $0.extra.maxDamage }
            s.nucleationMu = firstCrossingMu(points: primary, threshold: 0.5) { $0.extra.maxDamage }

            if let firstFiniteGamma = primary.first(where: { $0.extra.crackLength.isFinite })?.extra.crackLength {
                let minDelta = (effForm == .phaseField1D) ? 0.15 : 0.05
                let propThreshold = firstFiniteGamma + max(minDelta, 0.05 * abs(firstFiniteGamma))
                s.propagationOnsetMu = firstCrossingMu(points: primary, threshold: propThreshold) { $0.extra.crackLength }
            }
        }

        if let topo = finalTopology {
            s.finalFragmentCount = topo.fragmentCount
            s.meanFragmentArea = topo.meanFragmentArea
            s.largestFragmentFraction = topo.largestFragmentFraction
            s.meanCrackSpacing = topo.meanCrackSpacing
            s.crackTipCount = topo.freeTipCount
            s.tJunctionCount = topo.tJunctionCount
            s.yJunctionCount = topo.yJunctionCount
            s.crackOrientationOrder = topo.orientationOrderS2
        }

        return s
    }

    /// Returns linearly interpolated `mu` where `getter(pt)` first crosses from `< threshold` to `>= threshold`.
    /// If the very first finite sample already satisfies `>= threshold` (e.g., pre-notched/pinhole mesh),
    /// returns `.nan` instead of falsely reporting `muStart`.
    private static func firstCrossingMu(
        points: [SweepScalarPoint],
        threshold: Double,
        getter: (SweepScalarPoint) -> Double
    ) -> Double {
        var prevMu: Double? = nil
        var prevVal: Double? = nil

        for pt in points {
            let v = getter(pt)
            guard v.isFinite && pt.mu.isFinite else { continue }
            if prevVal == nil {
                if v >= threshold {
                    return .nan
                }
                prevMu = pt.mu
                prevVal = v
                continue
            }
            let v0 = prevVal!
            let m0 = prevMu!
            if v >= threshold {
                let dv = v - v0
                if abs(dv) <= 1e-15 {
                    return pt.mu
                }
                let t = min(1.0, max(0.0, (threshold - v0) / dv))
                return m0 + t * (pt.mu - m0)
            }
            prevMu = pt.mu
            prevVal = v
        }
        return .nan
    }
}

// MARK: - Ensemble Aggregation

public struct SweepEnsembleBandPoint: Codable, Sendable, Equatable {
    public var x: Double
    public var meanY: Double
    public var stdY: Double
    public var minY: Double
    public var maxY: Double
    public var sampleCount: Int

    public init(x: Double, meanY: Double, stdY: Double, minY: Double, maxY: Double, sampleCount: Int) {
        self.x = x
        self.meanY = meanY
        self.stdY = stdY
        self.minY = minY
        self.maxY = maxY
        self.sampleCount = sampleCount
    }
}

public struct SweepEnsembleBand: Codable, Sendable, Equatable {
    public var parameterizedByProgress: Bool
    public var points: [SweepEnsembleBandPoint]

    public init(parameterizedByProgress: Bool, points: [SweepEnsembleBandPoint]) {
        self.parameterizedByProgress = parameterizedByProgress
        self.points = points
    }
}

public struct SweepMetricStats: Codable, Sendable, Equatable {
    public var mean: Double
    public var std: Double
    public var min: Double
    public var max: Double
    public var count: Int

    public init(mean: Double, std: Double, min: Double, max: Double, count: Int) {
        self.mean = mean
        self.std = std
        self.min = min
        self.max = max
        self.count = count
    }
}

public enum SweepEnsembleAggregator {
    /// Aggregates single-branch curves into a mean ± 1σ band.
    /// - Returns `nil` if empty or if any tree has `branches.count > 1` (multi-branch continuation).
    /// - Handles ascending AND descending monotonic `x` natively (compression buckling, reverse sweeps).
    /// - Never extrapolates beyond a run's actual `[minX, maxX]` (for adaptive load stepping).
    /// - Falls back to normalized progress `s ∈ [0, 1]` for non-monotonic trajectories (e.g., `.cyclic`).
    public static func aggregateCurves(
        trees: [SweepScalarTree],
        xMeasure: BifurcationMeasure,
        yMeasure: BifurcationMeasure,
        nSamples: Int = 200
    ) -> SweepEnsembleBand? {
        guard !trees.isEmpty else { return nil }
        guard trees.allSatisfy({ $0.branches.count <= 1 }) else { return nil }

        let curves: [[(x: Double, y: Double)]] = trees.map { $0.curveXY(xMeasure: xMeasure, yMeasure: yMeasure) }
            .filter { $0.count >= 2 }
        guard !curves.isEmpty else { return nil }

        let samples = max(2, nSamples)
        let directions = curves.map { monotonicityDirection($0) }
        let firstDir = directions[0]
        let sameMonotonicDir = (firstDir != 0) && directions.allSatisfy { $0 == firstDir }

        if sameMonotonicDir {
            // Normalize descending sweeps (e.g., compression buckling or reverse 1D) to ascending x
            // and enforce exact non-decreasing order to guard against tiny floating-point jitter.
            let ascCurves: [[(x: Double, y: Double)]] = curves.map { c in
                var out = (firstDir < 0) ? Array(c.reversed()) : c
                if out.count >= 2 {
                    for i in 1..<out.count where out[i].x < out[i - 1].x {
                        out[i].x = out[i - 1].x
                    }
                }
                return out
            }
            let globalLo = ascCurves.map { $0.first!.x }.min()!
            let globalHi = ascCurves.map { $0.last!.x }.max()!
            guard globalHi > globalLo + 1e-15 else { return nil }

            var out: [SweepEnsembleBandPoint] = []
            out.reserveCapacity(samples)

            for i in 0..<samples {
                let t = Double(i) / Double(samples - 1)
                let xQuery = (i == 0) ? globalLo : ((i == samples - 1) ? globalHi : (globalLo + t * (globalHi - globalLo)))

                var welford = WelfordStats()
                for c in ascCurves {
                    // Never extrapolate past this run's actual range.
                    guard xQuery >= c.first!.x - 1e-12 && xQuery <= c.last!.x + 1e-12 else { continue }
                    if let yInterp = interpolateAscending(c, at: xQuery), yInterp.isFinite {
                        welford.add(yInterp)
                    }
                }
                if let stats = welford.finalize() {
                    out.append(SweepEnsembleBandPoint(
                        x: xQuery,
                        meanY: stats.mean,
                        stdY: stats.std,
                        minY: stats.min,
                        maxY: stats.max,
                        sampleCount: stats.count
                    ))
                }
            }
            return out.isEmpty ? nil : SweepEnsembleBand(parameterizedByProgress: false, points: out)
        } else {
            // Non-monotonic, mixed-direction, or vertical-plateau trajectories:
            // parameterize by normalized cumulative |Δx| path length (falling back to index if Σ|Δx| ≈ 0).
            let arcCurves: [[(s: Double, x: Double, y: Double)]] = curves.map { c in
                var cum = Array(repeating: 0.0, count: c.count)
                for i in 1..<c.count {
                    cum[i] = cum[i - 1] + abs(c[i].x - c[i - 1].x)
                }
                let total = cum.last ?? 0.0
                if total > 1e-12 {
                    return (0..<c.count).map { (s: cum[$0] / total, x: c[$0].x, y: c[$0].y) }
                } else {
                    let denom = Double(max(1, c.count - 1))
                    return (0..<c.count).map { (s: Double($0) / denom, x: c[$0].x, y: c[$0].y) }
                }
            }

            var out: [SweepEnsembleBandPoint] = []
            out.reserveCapacity(samples)

            for i in 0..<samples {
                let s = Double(i) / Double(samples - 1)
                var wx = WelfordStats()
                var wy = WelfordStats()
                for ac in arcCurves {
                    let (xv, yv) = interpolateByProgress(ac, at: s)
                    if xv.isFinite && yv.isFinite {
                        wx.add(xv)
                        wy.add(yv)
                    }
                }
                if let sx = wx.finalize(), let sy = wy.finalize() {
                    out.append(SweepEnsembleBandPoint(
                        x: sx.mean,
                        meanY: sy.mean,
                        stdY: sy.std,
                        minY: sy.min,
                        maxY: sy.max,
                        sampleCount: sy.count
                    ))
                }
            }
            return out.isEmpty ? nil : SweepEnsembleBand(parameterizedByProgress: true, points: out)
        }
    }

    public static func aggregateSummaries(_ summaries: [SweepRunSummary]) -> [SweepSummaryMetric: SweepMetricStats] {
        var result: [SweepSummaryMetric: SweepMetricStats] = [:]
        for metric in SweepSummaryMetric.allCases {
            var w = WelfordStats()
            for s in summaries {
                let v = metric.value(from: s)
                if v.isFinite { w.add(v) }
            }
            if let stats = w.finalize() {
                result[metric] = stats
            }
        }
        return result
    }

    /// Returns `+1` if strictly ascending (no vertical plateaus), `-1` if descending, or `0` if non-monotonic / has vertical x-plateau.
    private static func monotonicityDirection(_ curve: [(x: Double, y: Double)]) -> Int {
        guard curve.count >= 2 else { return 0 }
        var hasInc = false
        var hasDec = false
        let tol = 1e-12
        var consecutiveVertical = 0
        for i in 1..<curve.count {
            let dx = curve[i].x - curve[i - 1].x
            let dy = curve[i].y - curve[i - 1].y
            if abs(dx) <= tol {
                if abs(dy) > tol {
                    consecutiveVertical += 1
                    if consecutiveVertical >= 2 { return 0 }
                }
            } else {
                consecutiveVertical = 0
                if dx > tol { hasInc = true }
                else if dx < -tol { hasDec = true }
            }
            if hasInc && hasDec { return 0 }
        }
        if hasInc { return 1 }
        if hasDec { return -1 }
        return 0
    }

    private static func interpolateAscending(_ curve: [(x: Double, y: Double)], at x: Double) -> Double? {
        if x <= curve.first!.x { return curve.first!.y }
        if x >= curve.last!.x { return curve.last!.y }
        var lo = 0
        var hi = curve.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) >> 1
            if curve[mid].x <= x {
                lo = mid
            } else {
                hi = mid
            }
        }
        let x0 = curve[lo].x
        let x1 = curve[hi].x
        let dx = x1 - x0
        if abs(dx) <= 1e-15 { return curve[lo].y }
        let t = min(1.0, max(0.0, (x - x0) / dx))
        return curve[lo].y + t * (curve[hi].y - curve[lo].y)
    }

    private static func interpolateByProgress(_ ac: [(s: Double, x: Double, y: Double)], at s: Double) -> (Double, Double) {
        if ac.count == 1 || s <= ac.first!.s { return (ac.first!.x, ac.first!.y) }
        if s >= ac.last!.s { return (ac.last!.x, ac.last!.y) }
        var lo = 0
        var hi = ac.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) >> 1
            if ac[mid].s <= s { lo = mid } else { hi = mid }
        }
        let ds = ac[hi].s - ac[lo].s
        if abs(ds) <= 1e-15 { return (ac[lo].x, ac[lo].y) }
        let t = min(1.0, max(0.0, (s - ac[lo].s) / ds))
        return (ac[lo].x + t * (ac[hi].x - ac[lo].x), ac[lo].y + t * (ac[hi].y - ac[lo].y))
    }

    private struct WelfordStats {
        var count: Int = 0
        var mean: Double = 0.0
        var m2: Double = 0.0
        var minVal: Double = Double.infinity
        var maxVal: Double = -Double.infinity

        mutating func add(_ x: Double) {
            count += 1
            let delta = x - mean
            mean += delta / Double(count)
            let delta2 = x - mean
            m2 += delta * delta2
            if x < minVal { minVal = x }
            if x > maxVal { maxVal = x }
        }

        func finalize() -> SweepMetricStats? {
            guard count > 0 else { return nil }
            let std = count >= 2 ? sqrt(max(0.0, m2 / Double(count - 1))) : 0.0
            return SweepMetricStats(mean: mean, std: std, min: minVal, max: maxVal, count: count)
        }
    }
}

// MARK: - RFC-4180 POSIX CSV Formatting & Parsing

public struct SweepSummaryCSVRow: Sendable {
    public var runIndex: Int
    public var label: String
    public var status: String
    public var parameterValues: [String]
    public var summary: SweepRunSummary?

    public init(runIndex: Int, label: String, status: String, parameterValues: [String], summary: SweepRunSummary?) {
        self.runIndex = runIndex
        self.label = label
        self.status = status
        self.parameterValues = parameterValues
        self.summary = summary
    }
}

public struct SweepCurveCSVRun: Sendable {
    public var runIndex: Int
    public var label: String
    public var parameterValues: [String]
    public var tree: SweepScalarTree

    public init(runIndex: Int, label: String, parameterValues: [String], tree: SweepScalarTree) {
        self.runIndex = runIndex
        self.label = label
        self.parameterValues = parameterValues
        self.tree = tree
    }
}

public struct SweepParsedCSVTable: Sendable, Equatable {
    public var headers: [String]
    public var rows: [[String]]

    public init(headers: [String], rows: [[String]]) {
        self.headers = headers
        self.rows = rows
    }
}

public enum SweepCSVParseError: Error, Equatable, Sendable, LocalizedError {
    case emptyInput
    case unterminatedQuote(line: Int)
    case columnCountMismatch(line: Int, expected: Int, actual: Int)

    public var errorDescription: String? {
        switch self {
        case .emptyInput: return "CSV file is empty."
        case .unterminatedQuote(let line): return "Unterminated quoted field on line \(line)."
        case .columnCountMismatch(let line, let expected, let actual):
            return "Line \(line): expected \(expected) columns, found \(actual)."
        }
    }
}

public enum SweepCSVFormatter {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    public static func formatDouble(_ v: Double) -> String {
        v.isFinite ? String(format: "%.10g", locale: posixLocale, v) : ""
    }

    public static func escapeField(_ raw: String) -> String {
        if raw.contains(",") || raw.contains("\"") || raw.contains("\n") || raw.contains("\r") {
            return "\"" + raw.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return raw
    }

    public static func summaryCSV(
        parameterColumns: [String],
        rows: [SweepSummaryCSVRow],
        metrics: [SweepSummaryMetric] = SweepSummaryMetric.allCases
    ) -> String {
        var lines: [String] = []
        lines.reserveCapacity(rows.count + 1)

        var header = ["run_index", "run_label", "status"]
        header.append(contentsOf: parameterColumns)
        header.append(contentsOf: metrics.map(\.csvColumnName))
        lines.append(header.map(escapeField).joined(separator: ","))

        for row in rows {
            var cols = [String(row.runIndex), row.label, row.status]
            for i in 0..<parameterColumns.count {
                cols.append(i < row.parameterValues.count ? row.parameterValues[i] : "")
            }
            for m in metrics {
                if let s = row.summary {
                    cols.append(formatDouble(m.value(from: s)))
                } else {
                    cols.append("")
                }
            }
            lines.append(cols.map(escapeField).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func curvesCSV(
        parameterColumns: [String],
        runs: [SweepCurveCSVRun],
        measures: [BifurcationMeasure] = [
            .mu, .force, .energy, .deltaEnergy, .maxDamage, .crackLength,
            .elasticEnergy, .fractureEnergy, .filmStress, .maxAbsWz, .bendingEnergy,
            .intactStress11, .intactVonMises, .intactAreaFraction, .solverGradNorm
        ]
    ) -> String {
        var lines: [String] = []
        var header = ["run_index", "run_label"]
        header.append(contentsOf: parameterColumns)
        header.append(contentsOf: ["branch_index", "branch_label", "depth", "mode_n", "sign", "step_index"])
        header.append(contentsOf: measures.map { measureCSVColumn($0) })
        lines.append(header.map(escapeField).joined(separator: ","))

        for run in runs {
            let paramCols = (0..<parameterColumns.count).map { $0 < run.parameterValues.count ? run.parameterValues[$0] : "" }
            if run.tree.branches.isEmpty {
                for (stepIdx, pt) in run.tree.trivialSamples.enumerated() {
                    var cols = [String(run.runIndex), run.label]
                    cols.append(contentsOf: paramCols)
                    cols.append(contentsOf: ["-1", "Trivial", "0", "0", "0", String(stepIdx)])
                    cols.append(contentsOf: measures.map { formatDouble(pt.value(for: $0, ne: run.tree.ne)) })
                    lines.append(cols.map(escapeField).joined(separator: ","))
                }
            } else {
                for (brIdx, br) in run.tree.branches.enumerated() {
                    for (stepIdx, pt) in br.points.enumerated() {
                        var cols = [String(run.runIndex), run.label]
                        cols.append(contentsOf: paramCols)
                        cols.append(contentsOf: [
                            String(brIdx),
                            br.label,
                            String(br.depth),
                            String(br.modeN),
                            String(br.sign),
                            String(stepIdx)
                        ])
                        cols.append(contentsOf: measures.map { formatDouble(pt.value(for: $0, ne: run.tree.ne)) })
                        lines.append(cols.map(escapeField).joined(separator: ","))
                    }
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func measureCSVColumn(_ m: BifurcationMeasure) -> String {
        switch m {
        case .mu: return "mu"
        case .energy: return "energy"
        case .deltaEnergy: return "delta_energy"
        case .force: return "force"
        case .ampS: return "amp_s"
        case .phiL1: return "phi_l1"
        case .normL2: return "norm_l2"
        case .kappaRaw: return "kappa_raw"
        case .kappaST21: return "kappa_st21"
        case .kappaH1: return "kappa_h1"
        case .morseIndex: return "morse_index"
        case .maxField: return "max_field"
        case .minField: return "min_field"
        case .contrast: return "contrast"
        case .leftField: return "left_field"
        case .rightField: return "right_field"
        case .midField: return "mid_field"
        case .betaS: return "beta_s"
        case .nuS: return "nu_s"
        case .transverseNorm: return "transverse_norm"
        case .maxDamage: return "max_damage"
        case .crackLength: return "crack_length"
        case .elasticEnergy: return "elastic_energy"
        case .fractureEnergy: return "fracture_energy"
        case .filmStress: return "film_stress"
        case .intactStress11: return "intact_stress11"
        case .intactStress22: return "intact_stress22"
        case .intactVonMises: return "intact_von_mises"
        case .intactStress11Std: return "intact_stress11_std"
        case .intactStress22Std: return "intact_stress22_std"
        case .intactVonMisesStd: return "intact_von_mises_std"
        case .intactStress11Var: return "intact_stress11_var"
        case .intactStress22Var: return "intact_stress22_var"
        case .intactVonMisesVar: return "intact_von_mises_var"
        case .intactAreaFraction: return "intact_area_fraction"
        case .solverGradNorm: return "solver_grad_norm"
        case .maxAbsWz: return "max_abs_wz"
        case .bendingEnergy: return "bending_energy"
        }
    }

    /// Parses RFC-4180 CSV text (strips UTF-8 BOM, normalizes CRLF/CR, ignores trailing blank lines).
    public static func parseCustomTableCSV(_ text: String) -> Result<SweepParsedCSVTable, SweepCSVParseError> {
        var clean = text
        if clean.hasPrefix("\u{FEFF}") {
            clean.removeFirst()
        }
        clean = clean.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var rows: [(line: Int, fields: [String])] = []
        var currentRow: [String] = []
        var currentField = ""
        var inQuotes = false
        var lineNumber = 1
        var rowStartLine = 1

        let chars = Array(clean)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        currentField.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    if ch == "\n" { lineNumber += 1 }
                    currentField.append(ch)
                }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == "," {
                    currentRow.append(currentField)
                    currentField = ""
                } else if ch == "\n" {
                    currentRow.append(currentField)
                    currentField = ""
                    if !(currentRow.count == 1 && currentRow[0].trimmingCharacters(in: .whitespaces).isEmpty) {
                        rows.append((line: rowStartLine, fields: currentRow))
                    }
                    currentRow = []
                    lineNumber += 1
                    rowStartLine = lineNumber
                } else {
                    currentField.append(ch)
                }
            }
            i += 1
        }

        if inQuotes {
            return .failure(.unterminatedQuote(line: rowStartLine))
        }
        if !currentField.isEmpty || !currentRow.isEmpty {
            currentRow.append(currentField)
            if !(currentRow.count == 1 && currentRow[0].trimmingCharacters(in: .whitespaces).isEmpty) {
                rows.append((line: rowStartLine, fields: currentRow))
            }
        }

        guard let headerRow = rows.first else {
            return .failure(.emptyInput)
        }
        let headers = headerRow.fields.map { $0.trimmingCharacters(in: .whitespaces) }
        guard !headers.isEmpty else {
            return .failure(.emptyInput)
        }

        var dataRows: [[String]] = []
        dataRows.reserveCapacity(max(0, rows.count - 1))
        for row in rows.dropFirst() {
            if row.fields.count != headers.count {
                return .failure(.columnCountMismatch(line: row.line, expected: headers.count, actual: row.fields.count))
            }
            dataRows.append(row.fields.map { $0.trimmingCharacters(in: .whitespaces) })
        }
        return .success(SweepParsedCSVTable(headers: headers, rows: dataRows))
    }
}
