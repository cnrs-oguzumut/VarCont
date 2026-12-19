import Foundation

// MARK: - Degradation & Dissipation Configuration Enums

/// Phase-field damage degradation family `g(α)` paired with a crack-surface dissipation `w(α)`.
public enum PhaseFieldDamageLawKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case standardQuadratic = "Standard Quadratic"
    case bordenCubic = "Borden Cubic (2016)"
    case wuPFCZM = "Wu PF-CZM (2017)"
    case lorentzHuDolbow = "Lorentz / Hu–Dolbow (2011/2020)"
    case kklQuartic = "KKL Quartic (2001)"
    case custom = "Custom Formula"

    public var id: String { rawValue }

    public var shortName: String {
        switch self {
        case .standardQuadratic: return "Quadratic"
        case .bordenCubic:       return "Borden Cubic"
        case .wuPFCZM:           return "Wu PF-CZM"
        case .lorentzHuDolbow:   return "Hu–Dolbow"
        case .kklQuartic:        return "KKL Quartic"
        case .custom:            return "Custom"
        }
    }

    public var citationSummary: String {
        switch self {
        case .standardQuadratic:
            return "Bourdin, Francfort & Marigo (2000): g(α) = (1 − α)²"
        case .bordenCubic:
            return "Borden et al. (CMAME 2016): g(α) = (s − 2)(1 − α)³ + (3 − s)(1 − α)²"
        case .wuPFCZM:
            return "Wu (JMPS 2017, PF-CZM): g(α) = (1 − α)^p / [(1 − α)^p + a₁ α (1 + a₂ α + a₃ α²)], w(α) = 2α − α²"
        case .lorentzHuDolbow:
            return "Lorentz et al. (2011) & Hu, Guilleminot & Dolbow (CMAME 2020 Eq. 24): g(α) = (1 − α)² / [(1 − α)² + m α (1 + p α)], w(α) = α"
        case .kklQuartic:
            return "Karma, Kessler & Levine (PRL 2001): g(α) = 4(1 − α)³ − 3(1 − α)⁴"
        case .custom:
            return "User-defined g(α) and w(α) with exact Jet2 automatic differentiation"
        }
    }

    /// Built-in presets that dictate `w(α)` directly instead of reading the AT1/AT2 selector.
    public var overridesDissipationKind: Bool {
        self == .wuPFCZM || self == .lorentzHuDolbow
    }

    public var supportsMetalGPU: Bool {
        self != .custom
    }
}

/// Softening curve shape for Wu's Phase-Field Regularized Cohesive Zone Model (PF-CZM, JMPS 2017).
public enum WuSofteningKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case linear = "Linear"
    case exponential = "Exponential"
    case hyperbolic = "Hyperbolic"
    case cornelissen = "Cornelissen (Concrete)"

    public var id: String { rawValue }

    /// Exact Wu (2017) parameters `(p, a2, a3)` paired with `a1 = (4 * E0 * Gc) / (pi * ell * sigma_c^2)`.
    @inlinable
    public var shapeConstants: (p: Double, a2: Double, a3: Double) {
        switch self {
        case .linear:
            return (2.0, -0.5, 0.0)
        case .exponential:
            return (2.5, pow(2.0, 5.0 / 3.0) - 3.0, 0.0)
        case .hyperbolic:
            return (4.0, pow(2.0, 7.0 / 3.0) - 4.5, 0.0)
        case .cornelissen:
            return (2.0, 1.3868, 0.6567)
        }
    }
}

/// Parameterization mode for the Lorentz / Hu–Dolbow rational degradation law.
public enum LorentzParamMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case physicalPsiC = "Critical Energy ψ_c (Hu–Dolbow)"
    case directM = "Direct Slope m (Lorentz)"

    public var id: String { rawValue }
}

/// Local dissipation function `w(α)` mode when using a Custom degradation law `g(α)`.
public enum PhaseFieldDissipationOverride: String, CaseIterable, Identifiable, Codable, Sendable {
    case followModelKind = "Match AT1 / AT2"
    case wuQuadratic = "Wu (2α − α²)"
    case customFormula = "Custom w(α)"

    public var id: String { rawValue }
}

/// Named scalar parameter for custom symbolic `g(α)` / `w(α)` expressions.
public struct DamageLawParameter: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var value: Double

    public init(id: UUID = UUID(), name: String, value: Double) {
        self.id = id
        self.name = name
        self.value = value
    }
}

/// Persistent configuration of phase-field degradation `g(α)` and dissipation `w(α)`.
public struct PhaseFieldDamageLawConfig: Codable, Sendable, Equatable {
    public static let standardQuadratic = PhaseFieldDamageLawConfig()

    public var kind: PhaseFieldDamageLawKind
    public var bordenS: Double
    public var wuSigmaC: Double
    public var wuSoftening: WuSofteningKind
    public var lorentzMode: LorentzParamMode
    public var lorentzPsiC: Double
    public var lorentzM: Double
    public var lorentzP: Double
    public var customGFormula: String
    public var customWMode: PhaseFieldDissipationOverride
    public var customWFormula: String
    public var customParameters: [DamageLawParameter]

    public init(
        kind: PhaseFieldDamageLawKind = .standardQuadratic,
        bordenS: Double = 0.1,
        wuSigmaC: Double = 1.0,
        wuSoftening: WuSofteningKind = .linear,
        lorentzMode: LorentzParamMode = .physicalPsiC,
        lorentzPsiC: Double = 0.5,
        lorentzM: Double = 5.0,
        lorentzP: Double = 1.0,
        customGFormula: String = "(1 - a)^2",
        customWMode: PhaseFieldDissipationOverride = .followModelKind,
        customWFormula: String = "a",
        customParameters: [DamageLawParameter] = []
    ) {
        self.kind = kind
        self.bordenS = bordenS
        self.wuSigmaC = wuSigmaC
        self.wuSoftening = wuSoftening
        self.lorentzMode = lorentzMode
        self.lorentzPsiC = lorentzPsiC
        self.lorentzM = lorentzM
        self.lorentzP = lorentzP
        self.customGFormula = customGFormula
        self.customWMode = customWMode
        self.customWFormula = customWFormula
        self.customParameters = customParameters
    }

    public var isDefault: Bool {
        kind == .standardQuadratic
    }

    /// True if this law fixes `w(α)` directly instead of following the AT1 / AT2 segmented selector.
    public var overridesDissipation: Bool {
        kind.overridesDissipationKind || (kind == .custom && customWMode != .followModelKind)
    }

    public var shortBadge: String {
        switch kind {
        case .standardQuadratic:
            return "Quad"
        case .bordenCubic:
            return String(format: "Borden s=%.2g", max(1e-4, min(3.0, bordenS)))
        case .wuPFCZM:
            return "Wu \(wuSoftening.rawValue)"
        case .lorentzHuDolbow:
            return lorentzMode == .physicalPsiC
                ? String(format: "Hu–Dolbow ψc=%.2g", max(1e-8, lorentzPsiC))
                : String(format: "Lorentz m=%.2g", max(1e-6, lorentzM))
        case .kklQuartic:
            return "KKL"
        case .custom:
            return "Custom"
        }
    }
}

// MARK: - GPU Parameter Descriptor & Validation Result

/// Blittable GPU descriptor shared between CPU `CompiledDamageLaw` and Metal double-float (`df`) kernels.
public struct DamageLawGPUDescriptor: Sendable, Equatable {
    /// 0 = Quadratic, 1 = Borden Cubic, 2 = Wu PF-CZM, 3 = Lorentz / Hu–Dolbow, 4 = KKL Quartic.
    public let gKind: UInt32
    /// 0 = AT2 (a^2), 1 = AT1 (a), 2 = Wu (2a - a^2).
    public let wKind: UInt32
    public let p0: Double
    public let p1: Double
    public let p2: Double
    public let p3: Double
    /// Exact derivatives at boundaries for C^2 continuation outside [0, 1] during Augmented-Lagrangian steps.
    public let g1At0: Double
    public let g2At0: Double
    public let g2At1: Double

    public static func standardQuadratic(pfKind: PhaseFieldModelKind) -> DamageLawGPUDescriptor {
        DamageLawGPUDescriptor(
            gKind: 0,
            wKind: (pfKind == .at1) ? 1 : 0,
            p0: 0, p1: 0, p2: 0, p3: 0,
            g1At0: -2.0, g2At0: 2.0, g2At1: 2.0
        )
    }
}

/// Mathematical admissibility & derived-parameter report for UI display and unit validation.
public struct DamageLawValidationResult: Sendable, Equatable {
    public struct DerivedItem: Sendable, Equatable, Identifiable {
        public var id: String { label }
        public let label: String
        public let value: String

        public init(label: String, value: String) {
            self.label = label
            self.value = value
        }
    }

    public let isValid: Bool
    public let cw: Double
    public let g0: Double
    public let g1: Double
    public let gPrime0: Double
    public let gPrime1: Double
    public let w0: Double
    public let w1: Double
    public let wPrime0: Double
    public let derivedParameters: [DerivedItem]
    public let ellMax: Double?
    public let errors: [String]
    public let warnings: [String]
}

// MARK: - Compiled Damage Law Evaluator (Exact Jet2 + Gauss-Legendre c_w)

/// Thread-safe compiled damage degradation & dissipation evaluator (`g(α), w(α)`) with exact 0th, 1st, and 2nd derivatives.
public struct CompiledDamageLaw: Sendable, Equatable {
    public enum ResolvedG: Sendable, Equatable {
        case standardQuadratic
        case bordenCubic(s: Double)
        case wuPFCZM(a1: Double, a2: Double, a3: Double, p: Double, softening: WuSofteningKind)
        case lorentzRational(m: Double, p: Double)
        case kklQuartic
        case custom(expr: CompiledExpression, jet0: Jet2, jet1: Jet2)
    }

    public enum ResolvedW: Sendable, Equatable {
        case at2Quadratic      // w(a) = a^2, cw = 2
        case at1Linear         // w(a) = a, cw = 8/3
        case wuQuadratic       // w(a) = 2a - a^2, cw = pi
        case custom(expr: CompiledExpression, cw: Double, jet0: Jet2, jet1: Jet2)
    }

    public let config: PhaseFieldDamageLawConfig
    public let pfKind: PhaseFieldModelKind
    public let gLaw: ResolvedG
    public let wLaw: ResolvedW
    public let cw: Double
    public let gpuDescriptor: DamageLawGPUDescriptor
    public let gCompileError: String?
    public let wCompileError: String?

    /// Precomputed 32-point Gauss-Legendre rule on `[0, 1]` for `c_w = 4 * int_0^1 sqrt(w(s)) ds`.
    private static let gl32Unit: [(x: Double, w: Double)] = {
        let n = 32
        var nodes: [(x: Double, w: Double)] = []
        nodes.reserveCapacity(n)
        for i in 1...(n / 2) {
            var z = cos(Double.pi * (Double(i) - 0.25) / (Double(n) + 0.5))
            var pp = 0.0
            for _ in 0..<24 {
                var p1 = 1.0
                var p2 = 0.0
                for j in 1...n {
                    let p3 = p2
                    p2 = p1
                    p1 = ((2.0 * Double(j) - 1.0) * z * p2 - (Double(j) - 1.0) * p3) / Double(j)
                }
                pp = Double(n) * (z * p1 - p2) / (z * z - 1.0)
                let zPrev = z
                z = zPrev - p1 / pp
                if abs(z - zPrev) <= 1e-16 { break }
            }
            let wgt = 2.0 / ((1.0 - z * z) * pp * pp)
            nodes.append((x: 0.5 * (1.0 - z), w: 0.5 * wgt))
            nodes.append((x: 0.5 * (1.0 + z), w: 0.5 * wgt))
        }
        return nodes.sorted { $0.x < $1.x }
    }()

    /// Replace Unicode `α` with ASCII `alpha` so users can paste formulas with `α` seamlessly.
    public static func normalizeFormula(_ raw: String) -> String {
        raw.replacingOccurrences(of: "α", with: "alpha")
    }

    public static func resolve(
        config: PhaseFieldDamageLawConfig,
        pfKind: PhaseFieldModelKind,
        youngE: Double,
        gc: Double,
        ell: Double
    ) -> CompiledDamageLaw {
        let safeE = max(1e-9, youngE.isFinite ? youngE : 1.0)
        let safeGc = max(1e-10, gc.isFinite ? gc : 0.1)
        let safeEll = max(1e-6, ell.isFinite ? ell : 0.04)

        var paramDict: [String: Double] = [:]
        for item in config.customParameters {
            let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, item.value.isFinite else { continue }
            paramDict[trimmed] = item.value
        }

        let resolvedW: ResolvedW
        let wErr: String?
        switch config.kind {
        case .wuPFCZM:
            resolvedW = .wuQuadratic
            wErr = nil
        case .lorentzHuDolbow:
            resolvedW = .at1Linear
            wErr = nil
        case .standardQuadratic, .bordenCubic, .kklQuartic:
            resolvedW = (pfKind == .at1) ? .at1Linear : .at2Quadratic
            wErr = nil
        case .custom:
            switch config.customWMode {
            case .followModelKind:
                resolvedW = (pfKind == .at1) ? .at1Linear : .at2Quadratic
                wErr = nil
            case .wuQuadratic:
                resolvedW = .wuQuadratic
                wErr = nil
            case .customFormula:
                let normW = normalizeFormula(config.customWFormula)
                do {
                    let expr = try CompiledExpression(
                        source: normW,
                        variableNames: ["a", "alpha", "d"],
                        parameters: paramDict
                    )
                    var st = Array(repeating: Jet2(0), count: expr.maxStackDepth)
                    let j0 = expr.evaluateJet(0.0, stack: &st)
                    let j1 = expr.evaluateJet(1.0, stack: &st)
                    var cwVal = 0.0
                    for q in gl32Unit {
                        let t = q.x
                        let wq = expr.evaluateJet(t * t, stack: &st).v
                        if wq.isFinite && wq > 0.0 {
                            cwVal += q.w * t * sqrt(wq)
                        }
                    }
                    cwVal *= 8.0
                    let safeCw = (cwVal.isFinite && cwVal > 1e-8) ? cwVal : ((pfKind == .at1) ? (8.0 / 3.0) : 2.0)
                    resolvedW = .custom(
                        expr: expr,
                        cw: safeCw,
                        jet0: j0.isFinite ? j0 : Jet2(0.0, 0.0, 0.0),
                        jet1: j1.isFinite ? j1 : Jet2(1.0, 0.0, 0.0)
                    )
                    wErr = (j0.isFinite && j1.isFinite) ? nil : "Non-finite value or derivative at α = 0 or α = 1."
                } catch {
                    resolvedW = (pfKind == .at1) ? .at1Linear : .at2Quadratic
                    wErr = error.localizedDescription
                }
            }
        }

        let cwVal: Double
        let wKindCode: UInt32
        switch resolvedW {
        case .at2Quadratic:
            cwVal = 2.0
            wKindCode = 0
        case .at1Linear:
            cwVal = 8.0 / 3.0
            wKindCode = 1
        case .wuQuadratic:
            cwVal = Double.pi
            wKindCode = 2
        case .custom(_, let c, _, _):
            cwVal = c
            wKindCode = 0
        }

        let resolvedG: ResolvedG
        let gErr: String?
        let gpuDesc: DamageLawGPUDescriptor

        switch config.kind {
        case .standardQuadratic:
            resolvedG = .standardQuadratic
            gErr = nil
            gpuDesc = DamageLawGPUDescriptor(
                gKind: 0, wKind: wKindCode,
                p0: 0, p1: 0, p2: 0, p3: 0,
                g1At0: -2.0, g2At0: 2.0, g2At1: 2.0
            )

        case .bordenCubic:
            let s = min(3.0, max(1e-4, config.bordenS.isFinite ? config.bordenS : 0.1))
            resolvedG = .bordenCubic(s: s)
            gErr = nil
            gpuDesc = DamageLawGPUDescriptor(
                gKind: 1, wKind: wKindCode,
                p0: s, p1: 0, p2: 0, p3: 0,
                g1At0: -s, g2At0: 4.0 * s - 6.0, g2At1: 2.0 * (3.0 - s)
            )

        case .wuPFCZM:
            let sigC = max(1e-6, config.wuSigmaC.isFinite ? config.wuSigmaC : 1.0)
            let sc = config.wuSoftening.shapeConstants
            let a1 = max(1e-8, (4.0 * safeE * safeGc) / (Double.pi * safeEll * sigC * sigC))
            let a2 = sc.a2
            let a3 = sc.a3
            let p = sc.p
            let g1_0 = -a1
            let g2_0 = 2.0 * a1 * (a1 - p - a2)
            let g2_1: Double = (abs(p - 2.0) < 1e-12) ? (2.0 / max(1e-12, a1 * (1.0 + a2 + a3))) : 0.0
            resolvedG = .wuPFCZM(a1: a1, a2: a2, a3: a3, p: p, softening: config.wuSoftening)
            gErr = nil
            gpuDesc = DamageLawGPUDescriptor(
                gKind: 2, wKind: wKindCode,
                p0: a1, p1: a2, p2: a3, p3: p,
                g1At0: g1_0, g2At0: g2_0, g2At1: g2_1
            )

        case .lorentzHuDolbow:
            let p = max(1.0, config.lorentzP.isFinite ? config.lorentzP : 1.0)
            let m: Double
            if config.lorentzMode == .physicalPsiC {
                let psiC = max(1e-9, config.lorentzPsiC.isFinite ? config.lorentzPsiC : 0.5)
                let bigM = safeGc / (cwVal * safeEll)
                m = max(1e-8, bigM / psiC)
            } else {
                m = max(1e-8, config.lorentzM.isFinite ? config.lorentzM : 5.0)
            }
            let g1_0 = -m
            let g2_0 = 2.0 * m * (m - p - 2.0)
            let g2_1 = 2.0 / max(1e-12, m * (1.0 + p))
            resolvedG = .lorentzRational(m: m, p: p)
            gErr = nil
            gpuDesc = DamageLawGPUDescriptor(
                gKind: 3, wKind: wKindCode,
                p0: m, p1: p, p2: 0, p3: 0,
                g1At0: g1_0, g2At0: g2_0, g2At1: g2_1
            )

        case .kklQuartic:
            resolvedG = .kklQuartic
            gErr = nil
            gpuDesc = DamageLawGPUDescriptor(
                gKind: 4, wKind: wKindCode,
                p0: 0, p1: 0, p2: 0, p3: 0,
                g1At0: 0.0, g2At0: -12.0, g2At1: 0.0
            )

        case .custom:
            let normG = normalizeFormula(config.customGFormula)
            do {
                let expr = try CompiledExpression(
                    source: normG,
                    variableNames: ["a", "alpha", "d"],
                    parameters: paramDict
                )
                var st = Array(repeating: Jet2(0), count: expr.maxStackDepth)
                let j0 = expr.evaluateJet(0.0, stack: &st)
                let j1 = expr.evaluateJet(1.0, stack: &st)
                resolvedG = .custom(
                    expr: expr,
                    jet0: j0.isFinite ? j0 : Jet2(1.0, -2.0, 2.0),
                    jet1: j1.isFinite ? j1 : Jet2(0.0, 0.0, 2.0)
                )
                gErr = (j0.isFinite && j1.isFinite) ? nil : "Non-finite value or derivative at α = 0 or α = 1."
            } catch {
                resolvedG = .standardQuadratic
                gErr = error.localizedDescription
            }
            gpuDesc = DamageLawGPUDescriptor.standardQuadratic(pfKind: pfKind)
        }

        return CompiledDamageLaw(
            config: config,
            pfKind: pfKind,
            gLaw: resolvedG,
            wLaw: resolvedW,
            cw: cwVal,
            gpuDescriptor: gpuDesc,
            gCompileError: gErr,
            wCompileError: wErr
        )
    }

    public var isStandardQuadratic: Bool {
        if case .standardQuadratic = gLaw { return true }
        return false
    }

    public var isStandardQuadraticAT1OrAT2: Bool {
        guard isStandardQuadratic else { return false }
        switch wLaw {
        case .at1Linear, .at2Quadratic: return true
        default: return false
        }
    }

    public var supportsMetalGPU: Bool {
        config.kind != .custom && gCompileError == nil && wCompileError == nil
    }

    /// True if `w'(0) > 0`, which demands unilateral irreversibility `alpha_dot >= 0` / PDAS lower bound at `alpha = 0`.
    public var requiresIrreversibility: Bool {
        evalW(0.0).d1 > 1e-12
    }

    /// True if the undamaged homogeneous state `(alpha = 0)` remains locally locked until a finite elastic threshold `psi_thresh > 0`.
    public var hasElasticThreshold: Bool {
        let w0 = evalW(0.0)
        if w0.d1 > 1e-12 { return true }
        let g0 = evalG(0.0)
        return abs(w0.d1) <= 1e-12 && abs(g0.d1) <= 1e-12 && g0.d2 < -1e-12 && w0.d2 > 1e-12
    }

    public var shortBadge: String {
        config.shortBadge
    }

    /// Evaluate `(g(α), g'(α), g''(α))` without `k_res`, with exact C² continuation outside `[0, 1]`
    /// so Augmented-Lagrangian L-BFGS never encounters negative fractional powers or denominator poles.
    public func evalG(_ a: Double) -> Jet2 {
        switch gLaw {
        case .standardQuadratic:
            let oma = 1.0 - a
            return Jet2(oma * oma, -2.0 * oma, 2.0)

        case .bordenCubic(let s):
            if a == 0.0 {
                return Jet2(1.0, gpuDescriptor.g1At0, gpuDescriptor.g2At0)
            }
            if a < 0.0 {
                let d2Ext = max(0.0, gpuDescriptor.g2At0)
                let d1 = gpuDescriptor.g1At0 + d2Ext * a
                let v = 1.0 + gpuDescriptor.g1At0 * a + 0.5 * d2Ext * a * a
                return Jet2(v, d1, d2Ext)
            }
            if a == 1.0 {
                return Jet2(0.0, 0.0, gpuDescriptor.g2At1)
            }
            if a > 1.0 {
                let d = a - 1.0
                let d2Ext = max(0.0, gpuDescriptor.g2At1)
                return Jet2(0.5 * d2Ext * d * d, d2Ext * d, d2Ext)
            }
            let oma = 1.0 - a
            let oma2 = oma * oma
            let c3 = s - 2.0
            let c2 = 3.0 - s
            return Jet2(
                c3 * oma2 * oma + c2 * oma2,
                -3.0 * c3 * oma2 - 2.0 * c2 * oma,
                6.0 * c3 * oma + 2.0 * c2
            )

        case .wuPFCZM(let a1, let a2, let a3, let p, _):
            if a == 0.0 {
                return Jet2(1.0, gpuDescriptor.g1At0, gpuDescriptor.g2At0)
            }
            if a < 0.0 {
                let d2Ext = max(0.0, gpuDescriptor.g2At0)
                let d1 = gpuDescriptor.g1At0 + d2Ext * a
                let v = 1.0 + gpuDescriptor.g1At0 * a + 0.5 * d2Ext * a * a
                return Jet2(v, d1, d2Ext)
            }
            if a == 1.0 {
                return Jet2(0.0, 0.0, gpuDescriptor.g2At1)
            }
            if a > 1.0 {
                let d = a - 1.0
                let d2Ext = max(0.0, gpuDescriptor.g2At1)
                return Jet2(0.5 * d2Ext * d * d, d2Ext * d, d2Ext)
            }
            let oma = Jet2(1.0 - a, -1.0, 0.0)
            let num: Jet2
            if abs(p - 2.0) < 1e-12 {
                num = oma * oma
            } else if abs(p - 4.0) < 1e-12 {
                let sq = oma * oma
                num = sq * sq
            } else {
                num = Jet2.powConst(oma, p)
            }
            let aJ = Jet2.variable(a)
            let poly = Jet2.constant(1.0) + Jet2.constant(a2) * aJ + Jet2.constant(a3) * (aJ * aJ)
            let q = Jet2.constant(a1) * aJ * poly
            return num / (num + q)

        case .lorentzRational(let m, let p):
            if a == 0.0 {
                return Jet2(1.0, gpuDescriptor.g1At0, gpuDescriptor.g2At0)
            }
            if a < 0.0 {
                let d2Ext = max(0.0, gpuDescriptor.g2At0)
                let d1 = gpuDescriptor.g1At0 + d2Ext * a
                let v = 1.0 + gpuDescriptor.g1At0 * a + 0.5 * d2Ext * a * a
                return Jet2(v, d1, d2Ext)
            }
            if a == 1.0 {
                return Jet2(0.0, 0.0, gpuDescriptor.g2At1)
            }
            if a > 1.0 {
                let d = a - 1.0
                let d2Ext = max(0.0, gpuDescriptor.g2At1)
                return Jet2(0.5 * d2Ext * d * d, d2Ext * d, d2Ext)
            }
            let oma = Jet2(1.0 - a, -1.0, 0.0)
            let num = oma * oma
            let aJ = Jet2.variable(a)
            let q = Jet2.constant(m) * aJ * (Jet2.constant(1.0) + Jet2.constant(p) * aJ)
            return num / (num + q)

        case .kklQuartic:
            if a == 0.0 {
                return Jet2(1.0, 0.0, -12.0)
            }
            if a < 0.0 {
                // Concave g''(0) = -12 -> C^1 flat continuation g(a) = 1 guarantees bounded-below AL objective
                return Jet2(1.0, 0.0, 0.0)
            }
            if a >= 1.0 {
                return Jet2(0.0, 0.0, 0.0)
            }
            let oma = 1.0 - a
            let oma2 = oma * oma
            return Jet2(
                oma2 * oma * (4.0 - 3.0 * oma),
                -12.0 * a * oma2,
                -12.0 * oma * (1.0 - 3.0 * a)
            )

        case .custom(let expr, let jet0, let jet1):
            if a == 0.0 {
                return jet0
            }
            if a < 0.0 {
                let d2Ext = max(0.0, jet0.d2)
                let d1 = jet0.d1 + d2Ext * a
                let v = jet0.v + jet0.d1 * a + 0.5 * d2Ext * a * a
                return Jet2(v, d1, d2Ext)
            }
            if a == 1.0 {
                return jet1
            }
            if a > 1.0 {
                let da = a - 1.0
                let d2Ext = max(0.0, jet1.d2)
                let d1 = jet1.d1 + d2Ext * da
                let v = jet1.v + jet1.d1 * da + 0.5 * d2Ext * da * da
                return Jet2(v, d1, d2Ext)
            }
            var stack = Array(repeating: Jet2(0), count: expr.maxStackDepth)
            let j = expr.evaluateJet(a, stack: &stack)
            if j.isFinite { return j }
            if a < 0.5 { return jet0 }
            return jet1
        }
    }

    /// Evaluate `(w(α), w'(α), w''(α))` with convex C¹/C² continuation outside `[0, 1]`.
    public func evalW(_ a: Double) -> Jet2 {
        switch wLaw {
        case .at2Quadratic:
            return Jet2(a * a, 2.0 * a, 2.0)
        case .at1Linear:
            return Jet2(a, 1.0, 0.0)
        case .wuQuadratic:
            return Jet2(2.0 * a - a * a, 2.0 * (1.0 - a), -2.0)
        case .custom(let expr, _, let jet0, let jet1):
            if a == 0.0 {
                return jet0
            }
            if a < 0.0 {
                let d2Ext = max(0.0, jet0.d2)
                let d1 = jet0.d1 + d2Ext * a
                let v = jet0.v + jet0.d1 * a + 0.5 * d2Ext * a * a
                return Jet2(v, d1, d2Ext)
            }
            if a == 1.0 {
                return jet1
            }
            if a > 1.0 {
                let da = a - 1.0
                let d2Ext = max(0.0, jet1.d2)
                let d1 = jet1.d1 + d2Ext * da
                let v = jet1.v + jet1.d1 * da + 0.5 * d2Ext * da * da
                return Jet2(v, d1, d2Ext)
            }
            var stack = Array(repeating: Jet2(0), count: expr.maxStackDepth)
            let j = expr.evaluateJet(a, stack: &stack)
            if j.isFinite { return j }
            if a < 0.5 { return jet0 }
            return jet1
        }
    }

    /// Homogeneous elastic energy density threshold `psi+_thresh` at which `alpha = 0` stops being
    /// locally optimal/stable (`0.0` when immediate softening occurs from `0+`; `.infinity` when barrier-protected).
    public func elasticThresholdPsi(gc: Double, ell: Double) -> Double {
        let bigM = gc / max(1e-18, cw * ell)
        let w0 = evalW(0.0)
        let g0 = evalG(0.0)
        if w0.d1 > 1e-12 {
            // Threshold g'(0)*psi+ + M*w'(0) = 0
            return (g0.d1 < -1e-12) ? ((bigM * w0.d1) / (-g0.d1)) : .infinity
        }
        if abs(w0.d1) <= 1e-12 && abs(g0.d1) <= 1e-12 && w0.d2 > 1e-12 && g0.d2 < -1e-12 {
            // 2nd-order threshold (e.g. KKL + AT2): g''(0)*psi+ + M*w''(0) = 0
            return (bigM * w0.d2) / (-g0.d2)
        }
        if abs(w0.d1) <= 1e-12 && g0.d1 >= -1e-12 {
            return .infinity
        }
        return 0.0
    }

    /// Solve homogeneous equilibrium `g'(α) ψ+ + (G_c / (c_w ℓ)) w'(α) = 0` on `[0, 1)`
    /// together with flags indicating whether `α = 0` is threshold-locked or immediately unstable.
    public func homogeneousAlpha(
        psiPlus: Double,
        gc: Double,
        ell: Double
    ) -> (alpha: Double, belowThreshold: Bool, immediateLocalInstability: Bool) {
        let psiP = max(0.0, psiPlus)
        let bigM = gc / max(1e-18, cw * ell)

        // Exact analytical fast paths for Standard Quadratic AT1/AT2
        if case .standardQuadratic = gLaw {
            switch wLaw {
            case .at2Quadratic:
                let denom = psiP + gc / (2.0 * ell)
                let a = (denom > 1e-30) ? min(1.0 - 1e-12, psiP / denom) : 0.0
                return (a, false, false)
            case .at1Linear:
                let thresh = (3.0 * gc) / (16.0 * ell)
                if psiP <= thresh {
                    return (0.0, true, false)
                }
                return (min(1.0 - 1e-12, 1.0 - thresh / psiP), false, false)
            default:
                break
            }
        }

        let g0 = evalG(0.0)
        let w0 = evalW(0.0)
        let r0 = g0.d1 * psiP + bigM * w0.d1
        let rPrime0 = g0.d2 * psiP + bigM * w0.d2

        if w0.d1 > 1e-12 {
            if r0 >= -1e-15 * max(1.0, bigM * w0.d1) {
                return (0.0, true, false)
            }
        } else if abs(w0.d1) <= 1e-12 && abs(g0.d1) <= 1e-12 {
            if rPrime0 >= 0.0 {
                return (0.0, true, false)
            }
        }

        @inline(__always)
        func residual(_ a: Double) -> Double {
            evalG(a).d1 * psiP + bigM * evalW(a).d1
        }

        let immediateUnstable = (rPrime0 < -1e-12 * max(1.0, psiP + bigM))
        let nSamples = 64
        let aMax = 1.0 - 1e-10
        var prevA = 0.0
        var prevR = residual(0.0)

        for i in 1...nSamples {
            let curA = aMax * Double(i) / Double(nSamples)
            let curR = residual(curA)
            // Stable homogeneous equilibrium branch corresponds to R crossing from <= 0 to > 0 (dR/dalpha > 0)
            if prevR <= 0.0 && curR > 0.0 {
                var lo = prevA
                var hi = curA
                for _ in 0..<48 {
                    let mid = 0.5 * (lo + hi)
                    if residual(mid) <= 0.0 {
                        lo = mid
                    } else {
                        hi = mid
                    }
                    if hi - lo <= 1e-13 { break }
                }
                let root = min(1.0 - 1e-12, 0.5 * (lo + hi))
                // Only first-order threshold laws (w'(0) > 0) with R'(0) < 0 snap off alpha = 0 without a continuous branch from 0+;
                // smooth / 2nd-order threshold laws (w'(0) == 0, e.g. KKL+AT2 or Borden+AT2) follow their continuous stable root.
                let firstOrderSnap = (w0.d1 > 1e-12) && immediateUnstable
                return (root, false, firstOrderSnap)
            }
            prevA = curA
            prevR = curR
        }

        // Purely softening at fixed strain (R <= 0 across [0, 1)): equilibrium snaps immediately above threshold
        if immediateUnstable {
            return (0.0, false, true)
        }
        return (1.0 - 1e-12, false, true)
    }

    /// Validate mathematical admissibility, compute derived parameters & `ell_max` upper bound.
    public func validate(youngE: Double, gc: Double, ell: Double) -> DamageLawValidationResult {
        let safeE = max(1e-9, youngE.isFinite ? youngE : 1.0)
        let safeGc = max(1e-10, gc.isFinite ? gc : 0.1)
        let safeEll = max(1e-6, ell.isFinite ? ell : 0.04)

        var errors: [String] = []
        var warnings: [String] = []
        if let gCompileError { errors.append("g(α): \(gCompileError)") }
        if let wCompileError { errors.append("w(α): \(wCompileError)") }

        let g0 = evalG(0.0)
        let g1 = evalG(1.0)
        let w0 = evalW(0.0)
        let w1 = evalW(1.0)

        if !g0.isFinite || abs(g0.v - 1.0) > 1e-3 {
            errors.append(String(format: "Expected g(0) = 1 (got %.4g).", g0.v))
        }
        if !g1.isFinite || abs(g1.v) > 1e-3 {
            errors.append(String(format: "Expected g(1) = 0 (got %.4g).", g1.v))
        }
        if !w0.isFinite || abs(w0.v) > 1e-3 {
            errors.append(String(format: "Expected w(0) = 0 (got %.4g).", w0.v))
        }
        if !w1.isFinite || abs(w1.v - 1.0) > 1e-3 {
            errors.append(String(format: "Expected w(1) = 1 (got %.4g).", w1.v))
        }
        if g1.d1.isFinite && abs(g1.d1) > 1e-3 {
            warnings.append(String(format: "g'(1) = %.3g ≠ 0 (spurious crack-tip residual force).", g1.d1))
        }

        // Check monotonicity & positivity on (0, 1)
        var nonMonoG = false
        var nonMonoW = false
        var negW = false
        for i in 1..<50 {
            let s = Double(i) / 50.0
            let gs = evalG(s)
            let ws = evalW(s)
            if !gs.isFinite || !ws.isFinite {
                errors.append(String(format: "Non-finite value at α = %.2f.", s))
                break
            }
            if gs.d1 > 1e-5 { nonMonoG = true }
            if ws.d1 < -1e-5 { nonMonoW = true }
            if ws.v < -1e-6 { negW = true }
        }
        if negW {
            errors.append("w(α) < 0 on part of (0, 1): local dissipation must be non-negative.")
        }
        if nonMonoG {
            warnings.append("g'(α) > 0 on part of (0, 1): degradation is non-monotone.")
        }
        if nonMonoW {
            warnings.append("w'(α) < 0 on part of (0, 1): local dissipation is non-monotone.")
        }

        var derived: [DamageLawValidationResult.DerivedItem] = []
        var ellMaxOut: Double? = nil

        switch gLaw {
        case .standardQuadratic:
            derived.append(.init(label: "c_w", value: String(format: "%.6g", cw)))
            let psiT = elasticThresholdPsi(gc: safeGc, ell: safeEll)
            if psiT > 0.0 && psiT.isFinite {
                let sigE = sqrt(2.0 * safeE * psiT)
                derived.append(.init(label: "Elastic limit σ_e", value: String(format: "%.4g", sigE)))
            }
        case .bordenCubic(let s):
            derived.append(.init(label: "Slope s = -g'(0)", value: String(format: "%.4g", s)))
            derived.append(.init(label: "c_w", value: String(format: "%.6g", cw)))
            if s < 0.05 {
                warnings.append("Very small Borden slope s makes nucleation strongly brittle/snap-back.")
            }
        case .wuPFCZM(let a1, let a2, let a3, let p, _):
            let bigM = safeGc / (Double.pi * safeEll)
            let psiC = bigM * 2.0 / a1 // exact (sigma_c^2 / (2 * E0))
            let a1Min = max(1.0, p + a2 + 0.5)
            let ellMax = (2.0 * safeGc) / (Double.pi * psiC * a1Min)
            ellMaxOut = ellMax
            derived.append(.init(label: "a₁", value: String(format: "%.4g", a1)))
            derived.append(.init(label: "a₂, a₃, p", value: String(format: "%.4g, %.4g, %.2g", a2, a3, p)))
            derived.append(.init(label: "c_w", value: "π (3.14159)"))
            derived.append(.init(label: "ℓ_max", value: String(format: "%.4g", ellMax)))
            if a1 < a1Min || safeEll > ellMax {
                warnings.append(String(format: "ℓ = %.4g exceeds Wu PF-CZM bound ℓ_max ≈ %.4g (raise σ_c or lower ℓ).", safeEll, ellMax))
            }
        case .lorentzRational(let m, let p):
            let bigM = safeGc / (cw * safeEll)
            let psiC = bigM / m
            let sigU = sqrt(2.0 * safeE * psiC)
            let ellMax = safeGc / (cw * (p + 2.0) * psiC)
            ellMaxOut = ellMax
            derived.append(.init(label: "m = M/ψ_c", value: String(format: "%.4g", m)))
            derived.append(.init(label: "σ_u = √(2Eψ_c)", value: String(format: "%.4g", sigU)))
            derived.append(.init(label: "c_w", value: "8/3 (2.66667)"))
            derived.append(.init(label: "ℓ_max (Eq. A.7)", value: String(format: "%.4g", ellMax)))
            if m < p + 2.0 || safeEll > ellMax {
                warnings.append(String(format: "m = %.3g < p + 2 = %.3g (ℓ > ℓ_max = %.4g; Hu–Dolbow Eq. A.7 violated).", m, p + 2.0, ellMax))
            }
        case .kklQuartic:
            derived.append(.init(label: "g''(0)", value: "-12"))
            derived.append(.init(label: "c_w", value: String(format: "%.6g", cw)))
            if requiresIrreversibility {
                warnings.append("KKL (g'(0)=0) paired with AT1 (w'(0)=1) has an infinite nucleation barrier at α = 0 unless seeded.")
            } else {
                let psiT = elasticThresholdPsi(gc: safeGc, ell: safeEll)
                if psiT.isFinite && psiT > 0.0 {
                    derived.append(.init(label: "Spinodal σ_c", value: String(format: "%.4g", sqrt(2.0 * safeE * psiT))))
                }
            }
        case .custom:
            derived.append(.init(label: "c_w (32-pt GL)", value: String(format: "%.6g", cw)))
            let psiT = elasticThresholdPsi(gc: safeGc, ell: safeEll)
            if !psiT.isFinite {
                warnings.append("No finite threshold from α = 0 (g'(0) = 0 with w'(0) > 0).")
            } else if psiT > 0.0 {
                derived.append(.init(label: "Threshold σ_e", value: String(format: "%.4g", sqrt(2.0 * safeE * psiT))))
            }
        }

        return DamageLawValidationResult(
            isValid: errors.isEmpty,
            cw: cw,
            g0: g0.v,
            g1: g1.v,
            gPrime0: g0.d1,
            gPrime1: g1.d1,
            w0: w0.v,
            w1: w1.v,
            wPrime0: w0.d1,
            derivedParameters: derived,
            ellMax: ellMaxOut,
            errors: errors,
            warnings: warnings
        )
    }
}
