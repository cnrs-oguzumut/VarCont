import Foundation
import Accelerate

/// Macroscopic affine loading mode `E0` in `u(X) = mu * E0 * (X - Xc) + w(X)`.
public enum PhaseFieldLoadingKind: String, CaseIterable, Identifiable, Sendable, Codable {
    case uniaxialStress = "Uniaxial Stress (Poisson-Adjusted)"
    case uniaxialStrain = "Uniaxial Strain (E₁₁ = 1)"
    case equibiaxial = "Equibiaxial Tension (E₁₁ = E₂₂ = 1)"
    case pureShear = "Pure Shear (E₁₂ = 1)"
    case custom = "Custom Tensor E₀"

    public var id: String { rawValue }
}

/// Optional initial crack/defect seeding (used for irreversible crack propagation or AT1 seeding).
public enum PhaseFieldNotchKind: String, CaseIterable, Identifiable, Sendable, Codable {
    case none = "None (Homogeneous)"
    case edgeNotch = "Left Edge Notch"
    case centerNotch = "Center Crack"

    public var id: String { rawValue }
}

/// Irreversibility enforcement law when `irreversible == true`:
/// - `monotoneEverywhere`: strict pointwise `alpha_dot(x) >= 0` (`alpha^(k+1)(x) >= alpha^(k)(x)` everywhere).
/// - `crackSetThreshold`: relaxed crack-set lock (Bourdin–Francfort–Marigo / Degeiter & Salman Eq. 14) —
///   locks `alpha_lower(x) = alpha^(k)(x)` only once `alpha^(k)(x) >= crackLockThreshold` (default `0.95`), allowing
///   partially damaged cell interiors (`alpha < 0.95`) to elastically unload into polygonal/hexagonal cells.
public enum PhaseFieldIrreversibilityMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case monotoneEverywhere = "Pointwise (α̇ ≥ 0)"
    case crackSetThreshold = "Crack-Set (α ≥ 0.95)"

    public var id: String { rawValue }
}

/// 2D Vectorial Linear Elasticity + Phase-Field Fracture Model (AT2 & AT1) with Optional Winkler Substrate
/// on rectangular `Omega = [0, Lx] x [0, Ly]` discretized with C^0 Q1 bilinear quadrilaterals (`QuadMesh2D`).
///
/// Energy functional:
///   E[w, alpha; mu] = (1 / |Omega|) int_Omega [
///       g(alpha) * psi+(eps) + psi-(eps)
///     + (Gc / c_w) * (w(alpha) / ell + ell * |grad alpha|^2)
///     + 0.5 * k_s * |w|^2
///   ] dX1 dX2
///
/// with `g(alpha) = (1 - alpha)^2 + k_res`, `eps(u) = mu * E0 + eps(w)`,
/// and `k_s = lam2^(-2)` when Winkler substrate is enabled (`lam2 < inf`).
public struct PhaseFieldFracture2DModel: VariationalModel {
    public let material: ElasticMaterial2D
    public let pfKind: PhaseFieldModelKind
    public let gc: Double
    public let ell: Double
    public let kRes: Double
    public let lam2: Double
    public let kFound: Double
    public let irreversible: Bool
    public let irreversibilityMode: PhaseFieldIrreversibilityMode
    public let crackLockThreshold: Double
    public let notchKind: PhaseFieldNotchKind

    /// Macroscopic unit strain tensor `E0` in engineering Voigt `(E11, E22, Gamma12 = 2*E12)`.
    public let e0_11: Double
    public let e0_22: Double
    public let e0_g12: Double

    public let mesh: QuadMesh2D
    private let metricS: SparseSymmetricCSC
    private let kConstCoupled: SparseSymmetricCSC

    // MARK: - VariationalModel Conformance

    public let spatialDimension: Int = 2
    public var nFreeDOFs: Int { mesh.nFree }
    public var referenceElementCount: Int { mesh.nx }
    public var metricMatrix: SymmetricStiffness { .sparse(metricS) }
    public let formulation: FormulationKind = .phaseField2D
    public let parameterLabel: String = "ε̄"
    public let fieldLabel: String = "α"
    public let forceLabel: String = "σ"
    public let hasTrivialBranch: Bool
    public var supportsGoldstoneTranslation: Bool { mesh.hasPeriodicBC && mesh.meshJitter == 0.0 }
    public var hasPeriodicTransverseSymmetry: Bool { mesh.bcY == .periodic && mesh.meshJitter == 0.0 }
    public var periodicMultiplicityCap: Int { mesh.periodicMultiplicityCap }
    public var defaultGoldstonePinDOFs: [Int] { [] }

    public init(
        material: ElasticMaterial2D = ElasticMaterial2D(),
        pfKind: PhaseFieldModelKind = .at2,
        gc: Double = 0.5,
        ell: Double = 0.08,
        kRes: Double = 1e-6,
        lam2: Double = .infinity,
        irreversible: Bool = false,
        irreversibilityMode: PhaseFieldIrreversibilityMode = .monotoneEverywhere,
        crackLockThreshold: Double = 0.95,
        loadingKind: PhaseFieldLoadingKind = .uniaxialStress,
        customE0: (Double, Double, Double) = (1.0, 0.0, 0.0),
        notchKind: PhaseFieldNotchKind = .none,
        mesh: QuadMesh2D
    ) {
        self.material = material
        self.pfKind = pfKind
        let safeGc = max(1e-8, gc.isFinite ? gc : 0.5)
        let safeEll = max(1e-5, ell.isFinite ? ell : 0.08)
        let safeKRes = max(0.0, min(0.1, kRes.isFinite ? kRes : 1e-6))
        self.gc = safeGc
        self.ell = safeEll
        self.kRes = safeKRes
        self.lam2 = lam2
        let rawKf = (lam2.isFinite && lam2 > 0.0) ? (1.0 / (lam2 * lam2)) : 0.0
        self.kFound = rawKf.isFinite ? rawKf : 0.0
        self.irreversible = (pfKind == .at1) ? true : irreversible
        self.irreversibilityMode = irreversibilityMode
        self.crackLockThreshold = min(0.999, max(0.5, crackLockThreshold.isFinite ? crackLockThreshold : 0.95))
        self.notchKind = notchKind

        switch loadingKind {
        case .uniaxialStress:
            self.e0_11 = 1.0
            if material.split.isCubicAnisotropic {
                // Exact traction-free transverse response sigma_22 = 0, sigma_12 = 0 for cubic C*(phi)
                let c = material.cubicVoigt
                let det = c.c11 * c.c22 - c.c12 * c.c12
                if abs(det) > 1e-18 {
                    self.e0_22 = -(c.c22 * c.c01 - c.c12 * c.c02) / det
                    self.e0_g12 = -(-c.c12 * c.c01 + c.c11 * c.c02) / det
                } else {
                    self.e0_22 = -c.c01 / max(1e-12, c.c11)
                    self.e0_g12 = 0.0
                }
            } else {
                let nu = material.poissonNu
                if material.planeKind == .planeStress {
                    self.e0_22 = -nu
                } else {
                    self.e0_22 = -nu / max(1e-6, 1.0 - nu)
                }
                self.e0_g12 = 0.0
            }
        case .uniaxialStrain:
            self.e0_11 = 1.0; self.e0_22 = 0.0; self.e0_g12 = 0.0
        case .equibiaxial:
            self.e0_11 = 1.0; self.e0_22 = 1.0; self.e0_g12 = 0.0
        case .pureShear:
            self.e0_11 = 0.0; self.e0_22 = 0.0; self.e0_g12 = 2.0
        case .custom:
            self.e0_11 = customE0.0.isFinite ? customE0.0 : 1.0
            self.e0_22 = customE0.1.isFinite ? customE0.1 : 0.0
            self.e0_g12 = customE0.2.isFinite ? (2.0 * customE0.2) : 0.0
        }

        self.mesh = mesh
        self.metricS = mesh.buildCoupledMetric(ell: safeEll)

        // Constant coupled stiffness: (2 * Gc * ell / c_w) * L_alpha + (AT2: 2 * Gc / (c_w * ell) * M_alpha) + kFound * M_u
        var kc = SparseSymmetricCSC(pattern: mesh.patternCoupled)
        kc.addScaled(mesh.LAlphaCoupled, scale: (2.0 * safeGc * safeEll) / pfKind.cw)
        if pfKind == .at2 {
            kc.addScaled(mesh.MAlphaCoupled, scale: (2.0 * safeGc) / (pfKind.cw * safeEll))
        }
        if self.kFound > 0.0 {
            kc.addScaled(mesh.MuCoupled, scale: self.kFound)
        }
        self.kConstCoupled = kc

        // Determine whether the damaged homogeneous state z_hom(mu) = (0, alpha_hom(mu)) is an exact equilibrium
        // (catches nonzero boundary traction on `.natural` edges under Poisson effect or Miehe split!).
        if notchKind != .none {
            self.hasTrivialBranch = false
        } else if mesh.bcX != .natural && mesh.bcY != .natural {
            self.hasTrivialBranch = true
        } else {
            var isExact = true
            let rawThresh = Self.elasticThresholdMu(
                material: material, pfKind: pfKind, gc: safeGc, ell: safeEll,
                e0: (self.e0_11, self.e0_22, self.e0_g12)
            )
            let p0 = rawThresh.isFinite ? max(0.2, rawThresh * 1.5) : 0.5
            let probes = [p0, 1.0, 2.0]
            for muProbe in probes {
                let aHom = Self.homogeneousAlpha(
                    mu: muProbe, material: material, pfKind: pfKind, gc: safeGc, ell: safeEll,
                    e0: (self.e0_11, self.e0_22, self.e0_g12)
                )
                let ev = material.evaluate(e11: muProbe * self.e0_11, e22: muProbe * self.e0_22, g12: muProbe * self.e0_g12)
                let gVal = (1.0 - aHom) * (1.0 - aHom) + safeKRes
                let s11 = gVal * ev.sigPlus.0 + ev.sigMinus.0
                let s22 = gVal * ev.sigPlus.1 + ev.sigMinus.1
                let s12 = gVal * ev.sigPlus.2 + ev.sigMinus.2
                if mesh.bcX == .natural && (abs(s11) > 1e-11 || abs(s12) > 1e-11) {
                    isExact = false; break
                }
                if mesh.bcY == .natural && (abs(s22) > 1e-11 || abs(s12) > 1e-11) {
                    isExact = false; break
                }
            }
            self.hasTrivialBranch = isExact
        }
    }

    // MARK: - Analytical Homogeneous Branch & Elastic Threshold

    /// Exact AT1 elastic nucleation threshold `mu_e` where `psi+(mu_e * E0) = 3 * Gc / (16 * ell)`
    /// (returns `0.0` for AT2 since AT2 has no elastic threshold).
    public var elasticThresholdMu: Double {
        Self.elasticThresholdMu(
            material: material, pfKind: pfKind, gc: gc, ell: ell, e0: (e0_11, e0_22, e0_g12)
        )
    }

    private static func elasticThresholdMu(
        material: ElasticMaterial2D,
        pfKind: PhaseFieldModelKind,
        gc: Double,
        ell: Double,
        e0: (Double, Double, Double)
    ) -> Double {
        guard pfKind == .at1 else { return 0.0 }
        let psiUnit = material.evaluate(e11: e0.0, e22: e0.1, g12: e0.2).psiPlus
        guard psiUnit > 1e-18 else { return .infinity }
        // dE/dalpha = -2*(1 - 0)*psi+(mu E0) + (3*Gc)/(8*ell) = 0 => psi+(mu_e E0) = 3*Gc / (16*ell)
        return sqrt((3.0 * gc) / (16.0 * ell * psiUnit))
    }

    /// Exact homogeneous equilibrium damage `alpha_hom(mu) in [0, 1)` for affine strain `mu * E0`.
    public func homogeneousAlpha(mu: Double) -> Double {
        Self.homogeneousAlpha(
            mu: mu, material: material, pfKind: pfKind, gc: gc, ell: ell, e0: (e0_11, e0_22, e0_g12)
        )
    }

    private static func homogeneousAlpha(
        mu: Double,
        material: ElasticMaterial2D,
        pfKind: PhaseFieldModelKind,
        gc: Double,
        ell: Double,
        e0: (Double, Double, Double)
    ) -> Double {
        let ev = material.evaluate(e11: mu * e0.0, e22: mu * e0.1, g12: mu * e0.2)
        let psiP = max(0.0, ev.psiPlus)
        switch pfKind {
        case .at2:
            // -2*(1 - a)*psi+ + (Gc / ell)*a = 0 => a = psi+ / (psi+ + Gc / (2*ell))
            let denom = psiP + gc / (2.0 * ell)
            return denom > 1e-30 ? min(1.0 - 1e-12, psiP / denom) : 0.0
        case .at1:
            // -2*(1 - a)*psi+ + (3*Gc) / (8*ell) = 0 => a = max(0, 1 - 3*Gc / (16*ell*psi+))
            let thresh = (3.0 * gc) / (16.0 * ell)
            if psiP <= thresh { return 0.0 }
            return min(1.0 - 1e-12, 1.0 - thresh / psiP)
        }
    }

    /// Exact homogeneous energy density `E_hom(mu)` of `(w = 0, alpha = alpha_hom(mu))`.
    public func homogeneousEnergy(mu: Double) -> Double {
        let a = homogeneousAlpha(mu: mu)
        let ev = material.evaluate(e11: mu * e0_11, e22: mu * e0_22, g12: mu * e0_g12)
        let gVal = (1.0 - a) * (1.0 - a) + kRes
        let wAlpha = (pfKind == .at2) ? (a * a) : a
        return gVal * ev.psiPlus + ev.psiMinus + (gc / (pfKind.cw * ell)) * wAlpha
    }

    /// Exact homogeneous DOF state `z_hom(mu) = (w = 0, alpha = alpha_hom(mu))`.
    public func homogeneousState(mu: Double) -> [Double] {
        var z = [Double](repeating: 0.0, count: mesh.nFree)
        let aHom = homogeneousAlpha(mu: mu)
        if aHom != 0.0 {
            for da in mesh.alphaNodeToCoupled {
                z[da] = aHom
            }
        }
        return z
    }

    /// Build initial nodal damage lower bound (all zeros if `.none`, or `1.0` along the notch slit).
    public func initialNotchAlphaLowerBound() -> [Double] {
        var aMin = [Double](repeating: 0.0, count: mesh.nNodes)
        switch notchKind {
        case .none:
            break
        case .edgeNotch:
            let yMid = 0.5 * mesh.ly
            let xEnd = 0.25 * mesh.lx
            let halfBand = max(0.55 * mesh.hy, 0.25 * ell)
            for nd in 0..<mesh.nNodes {
                if mesh.nodeX[nd] <= xEnd + 1e-12 && abs(mesh.nodeY[nd] - yMid) <= halfBand {
                    aMin[nd] = 1.0
                }
            }
        case .centerNotch:
            let yMid = 0.5 * mesh.ly
            let xLo = 0.40 * mesh.lx
            let xHi = 0.60 * mesh.lx
            let halfBand = max(0.55 * mesh.hy, 0.25 * ell)
            for nd in 0..<mesh.nNodes {
                if mesh.nodeX[nd] >= xLo - 1e-12 && mesh.nodeX[nd] <= xHi + 1e-12 && abs(mesh.nodeY[nd] - yMid) <= halfBand {
                    aMin[nd] = 1.0
                }
            }
        }
        return aMin
    }

    // MARK: - VariationalModel Geometry & Symmetry Hooks

    public func dotS(_ a: [Double], _ b: [Double]) -> Double {
        metricS.bilinear(a, b)
    }

    public func normS(_ a: [Double]) -> Double {
        sqrt(max(0.0, metricS.bilinear(a, a)))
    }

    public func canonicalizeEigenvectorSign(_ v: inout [Double]) {
        mesh.canonicalizeSign(&v)
    }

    public func modeNumberEstimate(_ v: [Double]) -> Int {
        mesh.modeNumberEstimate(v)
    }

    public func translationModes(of wFree: [Double]) -> [[Double]] {
        mesh.translationModes(of: wFree)
    }

    public func reflect(_ wFree: [Double]) -> [Double]? {
        guard notchKind != .edgeNotch else { return nil }
        return mesh.reflect(wFree)
    }

    /// Equivariant decomposition of a degenerate critical kernel on a Doubly-Periodic torus T²:
    /// - For a D₄ 4-spot axial degeneracy (`{(k,0), (0,k)}`), extracts canonical cosine-centered
    ///   `stripe 0°` (`cos(q_c x)`) and `square 45°` (`cos(q_c x) + cos(q_c y)`) nullvectors
    ///   with exact symmetry-verified Goldstone pin DOFs so both branches trace cleanly without drift.
    /// - For a 45°-rotated 4-spot degeneracy (`{(k,k), (k,-k)}`), extracts `stripe +45°` and `square 0°/90°`.
    /// - For a 2-spot axial degeneracy (e.g. uniaxial loading on T²), centers the cosine phase cleanly.
    public func decomposeDegenerateKernel(_ kernelVectors: [[Double]]) -> [(tag: String, vector: [Double], pinDOFs: [Int])]? {
        guard mesh.bcX == .periodic && mesh.bcY == .periodic && mesh.meshJitter == 0.0, kernelVectors.count >= 2 else {
            return nil
        }
        let nNodes = mesh.nNodes
        let nFree = mesh.nFree
        let nx = mesh.nx
        let ny = mesh.ny
        let aMap = mesh.alphaNodeToCoupled

        func dotAlpha(_ a: [Double], _ b: [Double]) -> Double {
            var s = 0.0
            for nd in 0..<nNodes {
                let d = aMap[nd]
                s += a[d] * b[d]
            }
            return s
        }

        // Orthonormalize kernel basis in the alpha-L2 inner product (keeps exact coupled (w, alpha) in ker K)
        var basis: [[Double]] = []
        for raw in kernelVectors {
            guard raw.count == nFree else { continue }
            var v = raw
            for b in basis {
                let c = dotAlpha(v, b)
                for i in 0..<nFree { v[i] -= c * b[i] }
            }
            let nrm = sqrt(max(0.0, dotAlpha(v, v)))
            if nrm > 1e-8 {
                let inv = 1.0 / nrm
                for i in 0..<nFree { v[i] *= inv }
                basis.append(v)
            }
        }
        guard basis.count >= 2 else { return nil }

        // Project a nodal target damage pattern phi[0..<nNodes] onto span(basis), returning (coupled vector, alpha-overlap fraction)
        func projectPattern(_ phi: [Double]) -> (vec: [Double], overlap: Double)? {
            var phiSq = 0.0
            for nd in 0..<nNodes { phiSq += phi[nd] * phi[nd] }
            guard phiSq > 1e-18 else { return nil }

            var out = [Double](repeating: 0.0, count: nFree)
            var projSq = 0.0
            for b in basis {
                var c = 0.0
                for nd in 0..<nNodes { c += phi[nd] * b[aMap[nd]] }
                projSq += c * c
                for i in 0..<nFree { out[i] += c * b[i] }
            }
            let overlap = sqrt(max(0.0, projSq / phiSq))
            guard overlap > 0.30 else { return nil }

            // Orient positive peak at domain center (Lx/2, Ly/2) for canonical visualization
            let cx = nx / 2
            let cy = ny / 2
            let centerNode = cx * mesh.nNodeY + cy
            if out[aMap[centerNode]] < 0.0 {
                for i in 0..<nFree { out[i] = -out[i] }
            }
            let sNorm = normS(out)
            guard sNorm > 1e-12 else { return nil }
            let invS = 1.0 / sNorm
            for i in 0..<nFree { out[i] *= invS }
            return (out, overlap)
        }

        // Exact symmetry-verified Goldstone pin DOFs at origin node (0, 0) when w(0,0) = 0 on the even-cosine subspace
        func symmetryPins(for vec: [Double], needX: Bool, needY: Bool) -> [Int] {
            var maxW = 0.0
            for nd in 0..<nNodes {
                let d1 = mesh.u1DOF[nd]
                let d2 = mesh.u2DOF[nd]
                if d1 >= 0 { maxW = max(maxW, abs(vec[d1])) }
                if d2 >= 0 { maxW = max(maxW, abs(vec[d2])) }
            }
            let tol = max(1e-10, 1e-6 * maxW)
            var pins: [Int] = []
            if needX, mesh.u1DOF[0] >= 0, abs(vec[mesh.u1DOF[0]]) <= tol {
                pins.append(mesh.u1DOF[0])
            }
            if needY, mesh.u2DOF[0] >= 0, abs(vec[mesh.u2DOF[0]]) <= tol {
                pins.append(mesh.u2DOF[0])
            }
            return pins
        }

        // Scan discrete torus Fourier power P(kx, ky) = sum_b |DFT(b_alpha)[kx, ky]|^2 for axial & diagonal modes
        let maxKx = max(1, nx / 2)
        let maxKy = max(1, ny / 2)
        let twoPi = 2.0 * Double.pi
        let halfLx = 0.5 * mesh.lx
        let halfLy = 0.5 * mesh.ly

        func modePower(kx: Int, ky: Int) -> Double {
            var p = 0.0
            let qx = twoPi * Double(kx) / mesh.lx
            let qy = twoPi * Double(ky) / mesh.ly
            for b in basis {
                var re = 0.0, im = 0.0
                for nd in 0..<nNodes {
                    let ang = qx * mesh.nodeX[nd] + qy * mesh.nodeY[nd]
                    let av = b[aMap[nd]]
                    re += av * cos(ang)
                    im += av * sin(ang)
                }
                p += re * re + im * im
            }
            return p
        }

        var bestAxialK = 1
        var bestAxialScore = -1.0
        var bestAxialPx = 0.0
        var bestAxialPy = 0.0
        let kMaxAxial = min(maxKx, maxKy)
        for k in 1...max(1, kMaxAxial) {
            let px = (k <= maxKx) ? modePower(kx: k, ky: 0) : 0.0
            let py = (k <= maxKy) ? modePower(kx: 0, ky: k) : 0.0
            let score = px + py
            if score > bestAxialScore {
                bestAxialScore = score
                bestAxialK = k
                bestAxialPx = px
                bestAxialPy = py
            }
        }
        // Also check rectangular domains where maxKx != maxKy
        if maxKx > kMaxAxial {
            for k in (kMaxAxial + 1)...maxKx {
                let px = modePower(kx: k, ky: 0)
                if px > bestAxialScore {
                    bestAxialScore = px; bestAxialK = k; bestAxialPx = px; bestAxialPy = 0.0
                }
            }
        }
        if maxKy > kMaxAxial {
            for k in (kMaxAxial + 1)...maxKy {
                let py = modePower(kx: 0, ky: k)
                if py > bestAxialScore {
                    bestAxialScore = py; bestAxialK = k; bestAxialPx = 0.0; bestAxialPy = py
                }
            }
        }

        // Check diagonal +/-45 deg modes (e.g., cubic crystal rotated by phi = 45 deg)
        var bestDiagK = 1
        var bestDiagScore = -1.0
        var bestDiagPPlus = 0.0
        var bestDiagPMinus = 0.0
        for k in 1...max(1, kMaxAxial) {
            let pp = modePower(kx: k, ky: k)
            let pm = modePower(kx: k, ky: -k)
            let score = pp + pm
            if score > bestDiagScore {
                bestDiagScore = score
                bestDiagK = k
                bestDiagPPlus = pp
                bestDiagPMinus = pm
            }
        }

        // Case 1: Axial D4 4-spot degeneracy (both (k,0) and (0,k) active in kernel)
        if bestAxialScore >= bestDiagScore && bestAxialPx > 0.20 * bestAxialScore && bestAxialPy > 0.20 * bestAxialScore {
            let qx = twoPi * Double(bestAxialK) / mesh.lx
            let qy = twoPi * Double(bestAxialK) / mesh.ly
            var phiX = [Double](repeating: 0.0, count: nNodes)
            var phiY = [Double](repeating: 0.0, count: nNodes)
            for nd in 0..<nNodes {
                phiX[nd] = cos(qx * (mesh.nodeX[nd] - halfLx))
                phiY[nd] = cos(qy * (mesh.nodeY[nd] - halfLy))
            }
            if let px = projectPattern(phiX), let py = projectPattern(phiY) {
                var vSq = zip(px.vec, py.vec).map(+)
                let sqNorm = normS(vSq)
                if sqNorm > 1e-12 {
                    let inv = 1.0 / sqNorm
                    for i in 0..<nFree { vSq[i] *= inv }
                    let pinsStripe = symmetryPins(for: px.vec, needX: true, needY: true)
                    let pinsSquare = symmetryPins(for: vSq, needX: true, needY: true)
                    return [
                        ("stripe 0°", px.vec, pinsStripe),
                        ("square 45°", vSq, pinsSquare)
                    ]
                }
            }
        }

        // Case 2: Rotated diagonal 4-spot degeneracy (both (k,k) and (k,-k) active in kernel)
        if bestDiagScore > bestAxialScore && bestDiagPPlus > 0.20 * bestDiagScore && bestDiagPMinus > 0.20 * bestDiagScore {
            let qx = twoPi * Double(bestDiagK) / mesh.lx
            let qy = twoPi * Double(bestDiagK) / mesh.ly
            var phiP = [Double](repeating: 0.0, count: nNodes)
            var phiM = [Double](repeating: 0.0, count: nNodes)
            for nd in 0..<nNodes {
                let dx = mesh.nodeX[nd] - halfLx
                let dy = mesh.nodeY[nd] - halfLy
                phiP[nd] = cos(qx * dx + qy * dy)
                phiM[nd] = cos(qx * dx - qy * dy)
            }
            if let pp = projectPattern(phiP), let pm = projectPattern(phiM) {
                var vSq = zip(pp.vec, pm.vec).map(+)
                let sqNorm = normS(vSq)
                if sqNorm > 1e-12 {
                    let inv = 1.0 / sqNorm
                    for i in 0..<nFree { vSq[i] *= inv }
                    let pinsStripe = symmetryPins(for: pp.vec, needX: true, needY: true)
                    let pinsSquare = symmetryPins(for: vSq, needX: true, needY: true)
                    return [
                        ("stripe +45°", pp.vec, pinsStripe),
                        ("square 0°/90°", vSq, pinsSquare)
                    ]
                }
            }
        }

        // Case 3: Single axial pair (2-spot degeneracy, e.g. uniaxial loading on T²)
        if bestAxialScore > 0.0 {
            let isX = bestAxialPx >= bestAxialPy
            var phi = [Double](repeating: 0.0, count: nNodes)
            if isX {
                let qx = twoPi * Double(bestAxialK) / mesh.lx
                for nd in 0..<nNodes { phi[nd] = cos(qx * (mesh.nodeX[nd] - halfLx)) }
            } else {
                let qy = twoPi * Double(bestAxialK) / mesh.ly
                for nd in 0..<nNodes { phi[nd] = cos(qy * (mesh.nodeY[nd] - halfLy)) }
            }
            if let proj = projectPattern(phi) {
                let pins = symmetryPins(for: proj.vec, needX: isX, needY: !isX)
                return [(isX ? "stripe 0°" : "stripe 90°", proj.vec, pins)]
            }
        }

        return nil
    }

    // MARK: - Coupled Zero-Allocation Assembly (E, R, K, R_mu, sigma_mac)

    public func evalState(wFree zFree: [Double], mu: Double, needJac: Bool = true) -> EvalState {
        let nFree = mesh.nFree
        guard mu.isFinite, zFree.count == nFree, zFree.allSatisfy(\.isFinite) else {
            return .invalid
        }

        let eBar11 = mu * e0_11
        let eBar22 = mu * e0_22
        let eBarG12 = mu * e0_g12

        var rFree = [Double](repeating: 0.0, count: nFree)
        var rMuFree = needJac ? [Double](repeating: 0.0, count: nFree) : []
        var kVals = needJac ? kConstCoupled.values : []

        let fracGradCoeff = (gc * ell) / pfKind.cw
        let fracLocCoeff = gc / (pfKind.cw * ell)

        // Linear constant contributions:
        //   R_const = kConstCoupled * zFree (+ AT1 constant term fracLocCoeff * nodalAreaWeights on alpha DOFs)
        let rConst = kConstCoupled.matVec(zFree)
        for i in 0..<nFree { rFree[i] = rConst[i] }
        if pfKind == .at1 {
            for nd in 0..<mesh.nNodes {
                rFree[mesh.alphaNodeToCoupled[nd]] += fracLocCoeff * mesh.nodalAreaWeights[nd]
            }
        }

        var energyElastic = 0.0
        var energyFrac = 0.0
        var energySub = 0.0
        var sigmaMac = 0.0
        var normW2 = 0.0

        var localU1 = (0.0, 0.0, 0.0, 0.0)
        var localU2 = (0.0, 0.0, 0.0, 0.0)
        var localA  = (0.0, 0.0, 0.0, 0.0)
        // Reusable 12-slot scratch arrays (avoid heap alloc inside element loop!)
        var b11 = [Double](repeating: 0.0, count: 12)
        var b22 = [Double](repeating: 0.0, count: 12)
        var bg12 = [Double](repeating: 0.0, count: 12)
        var naArr = [Double](repeating: 0.0, count: 12)

        for elem in mesh.elements {
            let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
            localU1 = (
                mesh.u1DOF[n0] >= 0 ? zFree[mesh.u1DOF[n0]] : 0.0,
                mesh.u1DOF[n1] >= 0 ? zFree[mesh.u1DOF[n1]] : 0.0,
                mesh.u1DOF[n2] >= 0 ? zFree[mesh.u1DOF[n2]] : 0.0,
                mesh.u1DOF[n3] >= 0 ? zFree[mesh.u1DOF[n3]] : 0.0
            )
            localU2 = (
                mesh.u2DOF[n0] >= 0 ? zFree[mesh.u2DOF[n0]] : 0.0,
                mesh.u2DOF[n1] >= 0 ? zFree[mesh.u2DOF[n1]] : 0.0,
                mesh.u2DOF[n2] >= 0 ? zFree[mesh.u2DOF[n2]] : 0.0,
                mesh.u2DOF[n3] >= 0 ? zFree[mesh.u2DOF[n3]] : 0.0
            )
            localA = (
                zFree[mesh.alphaDOF[n0]],
                zFree[mesh.alphaDOF[n1]],
                zFree[mesh.alphaDOF[n2]],
                zFree[mesh.alphaDOF[n3]]
            )

            let m = elem.activeCoupledDOFs.count

            for gp in elem.gaussPoints {
                let wt = gp.weight
                let w1Val = gp.n.0 * localU1.0 + gp.n.1 * localU1.1 + gp.n.2 * localU1.2 + gp.n.3 * localU1.3
                let w2Val = gp.n.0 * localU2.0 + gp.n.1 * localU2.1 + gp.n.2 * localU2.2 + gp.n.3 * localU2.3
                let w1x = gp.dNdx.0 * localU1.0 + gp.dNdx.1 * localU1.1 + gp.dNdx.2 * localU1.2 + gp.dNdx.3 * localU1.3
                let w1y = gp.dNdy.0 * localU1.0 + gp.dNdy.1 * localU1.1 + gp.dNdy.2 * localU1.2 + gp.dNdy.3 * localU1.3
                let w2x = gp.dNdx.0 * localU2.0 + gp.dNdx.1 * localU2.1 + gp.dNdx.2 * localU2.2 + gp.dNdx.3 * localU2.3
                let w2y = gp.dNdy.0 * localU2.0 + gp.dNdy.1 * localU2.1 + gp.dNdy.2 * localU2.2 + gp.dNdy.3 * localU2.3

                let aVal = gp.n.0 * localA.0 + gp.n.1 * localA.1 + gp.n.2 * localA.2 + gp.n.3 * localA.3
                let ax = gp.dNdx.0 * localA.0 + gp.dNdx.1 * localA.1 + gp.dNdx.2 * localA.2 + gp.dNdx.3 * localA.3
                let ay = gp.dNdy.0 * localA.0 + gp.dNdy.1 * localA.1 + gp.dNdy.2 * localA.2 + gp.dNdy.3 * localA.3

                let e11 = eBar11 + w1x
                let e22 = eBar22 + w2y
                let g12 = eBarG12 + w1y + w2x

                let ev = material.evaluate(e11: e11, e22: e22, g12: g12)
                let oneMinusA = 1.0 - aVal
                let gDeg = oneMinusA * oneMinusA + kRes
                let dgDeg = -2.0 * oneMinusA
                let ddgDeg = 2.0

                let sig11 = gDeg * ev.sigPlus.0 + ev.sigMinus.0
                let sig22 = gDeg * ev.sigPlus.1 + ev.sigMinus.1
                let sig12 = gDeg * ev.sigPlus.2 + ev.sigMinus.2

                energyElastic += wt * (gDeg * ev.psiPlus + ev.psiMinus)
                let wLoc = (pfKind == .at2) ? (aVal * aVal) : aVal
                energyFrac += wt * (fracLocCoeff * wLoc + fracGradCoeff * (ax * ax + ay * ay))
                let wSq = w1Val * w1Val + w2Val * w2Val
                normW2 += wt * wSq
                if kFound > 0.0 {
                    energySub += wt * (0.5 * kFound * wSq)
                }
                sigmaMac += wt * (sig11 * e0_11 + sig22 * e0_22 + sig12 * e0_g12)

                // Populate active slot shape helpers
                for a in 0..<m {
                    let slot = elem.activeCoupledSlots[a]
                    let comp = slot / 4
                    let corner = slot % 4
                    let dnx: Double
                    let dny: Double
                    let nv: Double
                    switch corner {
                    case 0: dnx = gp.dNdx.0; dny = gp.dNdy.0; nv = gp.n.0
                    case 1: dnx = gp.dNdx.1; dny = gp.dNdy.1; nv = gp.n.1
                    case 2: dnx = gp.dNdx.2; dny = gp.dNdy.2; nv = gp.n.2
                    default: dnx = gp.dNdx.3; dny = gp.dNdy.3; nv = gp.n.3
                    }
                    if comp == 0 {
                        b11[a] = dnx; b22[a] = 0.0; bg12[a] = dny; naArr[a] = 0.0
                    } else if comp == 1 {
                        b11[a] = 0.0; b22[a] = dny; bg12[a] = dnx; naArr[a] = 0.0
                    } else {
                        b11[a] = 0.0; b22[a] = 0.0; bg12[a] = 0.0; naArr[a] = nv
                    }
                }

                // Residual elastic + damage-coupling terms
                let dPsiDa = dgDeg * ev.psiPlus
                for a in 0..<m {
                    let dofA = elem.activeCoupledDOFs[a]
                    let slot = elem.activeCoupledSlots[a]
                    if slot < 8 {
                        rFree[dofA] += wt * (sig11 * b11[a] + sig22 * b22[a] + sig12 * bg12[a])
                    } else {
                        rFree[dofA] += wt * (dPsiDa * naArr[a])
                    }
                }

                if needJac {
                    let cEff = ev.cPlus.combined(scaleA: gDeg, with: ev.cMinus, scaleB: 1.0)
                    let ce0 = cEff.matVec(e0_11, e0_22, e0_g12)
                    let sigPlusDotE0 = ev.sigPlus.0 * e0_11 + ev.sigPlus.1 * e0_22 + ev.sigPlus.2 * e0_g12
                    let rMuAlphaCoeff = dgDeg * sigPlusDotE0

                    for a in 0..<m {
                        let dofA = elem.activeCoupledDOFs[a]
                        let slot = elem.activeCoupledSlots[a]
                        if slot < 8 {
                            rMuFree[dofA] += wt * (ce0.0 * b11[a] + ce0.1 * b22[a] + ce0.2 * bg12[a])
                        } else {
                            rMuFree[dofA] += wt * (rMuAlphaCoeff * naArr[a])
                        }
                    }

                    // Tangent stiffness K_uu, K_ua, K_aa (upper triangle scatter!)
                    let kAAElas = ddgDeg * ev.psiPlus
                    var sIdx = 0
                    for a in 0..<m {
                        let slotA = elem.activeCoupledSlots[a]
                        let isUA = slotA < 8
                        let cBa = isUA ? cEff.matVec(b11[a], b22[a], bg12[a]) : (0.0, 0.0, 0.0)
                        let sPa = isUA ? (ev.sigPlus.0 * b11[a] + ev.sigPlus.1 * b22[a] + ev.sigPlus.2 * bg12[a]) : 0.0
                        let nA = naArr[a]

                        for b in a..<m {
                            let kPos = elem.scatterCoupled[sIdx]
                            sIdx += 1
                            let slotB = elem.activeCoupledSlots[b]
                            let isUB = slotB < 8
                            if isUA && isUB {
                                kVals[kPos] += wt * (cBa.0 * b11[b] + cBa.1 * b22[b] + cBa.2 * bg12[b])
                            } else if isUA && !isUB {
                                kVals[kPos] += wt * (dgDeg * sPa * naArr[b])
                            } else if !isUA && isUB {
                                let sPb = ev.sigPlus.0 * b11[b] + ev.sigPlus.1 * b22[b] + ev.sigPlus.2 * bg12[b]
                                kVals[kPos] += wt * (dgDeg * nA * sPb)
                            } else {
                                kVals[kPos] += wt * (kAAElas * nA * naArr[b])
                            }
                        }
                    }
                }
            }
        }

        let totalEnergy = energyElastic + energyFrac + energySub
        let eHom = homogeneousEnergy(mu: mu)
        let crackLen = (mesh.area / gc) * energyFrac

        var maxAlpha = -Double.infinity
        var minAlpha = Double.infinity
        var meanAlpha = 0.0
        for nd in 0..<mesh.nNodes {
            let a = zFree[mesh.alphaNodeToCoupled[nd]]
            if a > maxAlpha { maxAlpha = a }
            if a < minAlpha { minAlpha = a }
            meanAlpha += a * mesh.nodalAreaWeights[nd]
        }

        var KOpt: SymmetricStiffness? = nil
        if needJac {
            guard kVals.allSatisfy(\.isFinite) && rMuFree.allSatisfy(\.isFinite) else { return .invalid }
            KOpt = .sparse(SparseSymmetricCSC(pattern: mesh.patternCoupled, values: kVals))
        }
        guard totalEnergy.isFinite, sigmaMac.isFinite, rFree.allSatisfy(\.isFinite) else { return .invalid }

        let extra = StateExtra(
            eHom: eHom,
            dE: totalEnergy - eHom,
            maxField: maxAlpha,
            minField: minAlpha,
            phiL1: meanAlpha,
            normL2: sqrt(max(0.0, normW2)),
            fieldLeft: zFree[mesh.alphaNodeToCoupled[mesh.nNodeY / 2]],
            fieldRight: zFree[mesh.alphaNodeToCoupled[(mesh.nNodeX - 1) * mesh.nNodeY + (mesh.nNodeY / 2)]],
            fieldMid: zFree[mesh.alphaNodeToCoupled[(mesh.nNodeX / 2) * mesh.nNodeY + (mesh.nNodeY / 2)]],
            lam: 1.0,
            p: mu,
            deviceForceP: sigmaMac,
            betaS: .nan,
            nuS: .nan,
            transverseNormL2: 0.0,
            maxDamage: maxAlpha,
            crackLength: crackLen,
            elasticEnergy: energyElastic + energySub,
            fractureEnergy: energyFrac
        )
        return EvalState(
            valid: true,
            energy: totalEnergy,
            force: sigmaMac,
            residual: rFree,
            stiffness: KOpt,
            residualMu: needJac ? rMuFree : nil,
            extra: extra
        )
    }

    // MARK: - Decoupled Subproblem Evaluators for Fast Alternate Minimization + PDAS

    /// Evaluate the displacement subproblem `(R_u, K_uu)` at fixed nodal damage `alphaNodes` (`length == mesh.nNodes`).
    public func evalDisplacementSubproblem(
        uSub: [Double],
        alphaNodes: [Double],
        mu: Double
    ) -> (residual: [Double], stiffness: SparseSymmetricCSC, energy: Double) {
        let nU = mesh.nFreeU
        var rU = [Double](repeating: 0.0, count: nU)
        var kVals = [Double](repeating: 0.0, count: mesh.patternU.nnz)
        if kFound > 0.0 {
            let kSub = mesh.MuSub.values
            for i in 0..<kVals.count { kVals[i] = kFound * kSub[i] }
            let rSub = mesh.MuSub.matVec(uSub)
            for i in 0..<nU { rU[i] = kFound * rSub[i] }
        }

        let eBar11 = mu * e0_11
        let eBar22 = mu * e0_22
        let eBarG12 = mu * e0_g12
        var energyEl = 0.0
        var b11 = [Double](repeating: 0.0, count: 8)
        var b22 = [Double](repeating: 0.0, count: 8)
        var bg12 = [Double](repeating: 0.0, count: 8)

        for elem in mesh.elements {
            let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
            let lU1 = (
                mesh.u1SubDOF[n0] >= 0 ? uSub[mesh.u1SubDOF[n0]] : 0.0,
                mesh.u1SubDOF[n1] >= 0 ? uSub[mesh.u1SubDOF[n1]] : 0.0,
                mesh.u1SubDOF[n2] >= 0 ? uSub[mesh.u1SubDOF[n2]] : 0.0,
                mesh.u1SubDOF[n3] >= 0 ? uSub[mesh.u1SubDOF[n3]] : 0.0
            )
            let lU2 = (
                mesh.u2SubDOF[n0] >= 0 ? uSub[mesh.u2SubDOF[n0]] : 0.0,
                mesh.u2SubDOF[n1] >= 0 ? uSub[mesh.u2SubDOF[n1]] : 0.0,
                mesh.u2SubDOF[n2] >= 0 ? uSub[mesh.u2SubDOF[n2]] : 0.0,
                mesh.u2SubDOF[n3] >= 0 ? uSub[mesh.u2SubDOF[n3]] : 0.0
            )
            let lA = (alphaNodes[n0], alphaNodes[n1], alphaNodes[n2], alphaNodes[n3])
            let m = elem.activeUDOFs.count

            for gp in elem.gaussPoints {
                let wt = gp.weight
                let w1Val = gp.n.0 * lU1.0 + gp.n.1 * lU1.1 + gp.n.2 * lU1.2 + gp.n.3 * lU1.3
                let w2Val = gp.n.0 * lU2.0 + gp.n.1 * lU2.1 + gp.n.2 * lU2.2 + gp.n.3 * lU2.3
                let w1x = gp.dNdx.0 * lU1.0 + gp.dNdx.1 * lU1.1 + gp.dNdx.2 * lU1.2 + gp.dNdx.3 * lU1.3
                let w1y = gp.dNdy.0 * lU1.0 + gp.dNdy.1 * lU1.1 + gp.dNdy.2 * lU1.2 + gp.dNdy.3 * lU1.3
                let w2x = gp.dNdx.0 * lU2.0 + gp.dNdx.1 * lU2.1 + gp.dNdx.2 * lU2.2 + gp.dNdx.3 * lU2.3
                let w2y = gp.dNdy.0 * lU2.0 + gp.dNdy.1 * lU2.1 + gp.dNdy.2 * lU2.2 + gp.dNdy.3 * lU2.3
                let aVal = gp.n.0 * lA.0 + gp.n.1 * lA.1 + gp.n.2 * lA.2 + gp.n.3 * lA.3

                let ev = material.evaluate(e11: eBar11 + w1x, e22: eBar22 + w2y, g12: eBarG12 + w1y + w2x)
                let gDeg = (1.0 - aVal) * (1.0 - aVal) + kRes
                let sig11 = gDeg * ev.sigPlus.0 + ev.sigMinus.0
                let sig22 = gDeg * ev.sigPlus.1 + ev.sigMinus.1
                let sig12 = gDeg * ev.sigPlus.2 + ev.sigMinus.2

                energyEl += wt * (gDeg * ev.psiPlus + ev.psiMinus + 0.5 * kFound * (w1Val * w1Val + w2Val * w2Val))
                let cEff = ev.cPlus.combined(scaleA: gDeg, with: ev.cMinus, scaleB: 1.0)

                for a in 0..<m {
                    let slot = elem.activeUSlots[a]
                    let corner = slot % 4
                    let dnx: Double, dny: Double
                    switch corner {
                    case 0: dnx = gp.dNdx.0; dny = gp.dNdy.0
                    case 1: dnx = gp.dNdx.1; dny = gp.dNdy.1
                    case 2: dnx = gp.dNdx.2; dny = gp.dNdy.2
                    default: dnx = gp.dNdx.3; dny = gp.dNdy.3
                    }
                    if slot < 4 {
                        b11[a] = dnx; b22[a] = 0.0; bg12[a] = dny
                    } else {
                        b11[a] = 0.0; b22[a] = dny; bg12[a] = dnx
                    }
                    let dofA = elem.activeUDOFs[a]
                    rU[dofA] += wt * (sig11 * b11[a] + sig22 * b22[a] + sig12 * bg12[a])
                }

                var sIdx = 0
                for a in 0..<m {
                    let cBa = cEff.matVec(b11[a], b22[a], bg12[a])
                    for b in a..<m {
                        let kPos = elem.scatterU[sIdx]
                        sIdx += 1
                        kVals[kPos] += wt * (cBa.0 * b11[b] + cBa.1 * b22[b] + cBa.2 * bg12[b])
                    }
                }
            }
        }
        return (rU, SparseSymmetricCSC(pattern: mesh.patternU, values: kVals), energyEl)
    }

    /// Assemble the strictly convex quadratic damage subproblem `0.5 * a^T H_a a - f_a^T a` at fixed `uSub`.
    /// Note: `R_alpha(a) = H_a * a - f_a` is exact for BOTH AT2 and AT1!
    public func assembleDamageQuadraticSubproblem(
        uSub: [Double],
        mu: Double
    ) -> (H: SparseSymmetricCSC, rhs: [Double]) {
        let nA = mesh.nNodes
        let fracGradCoeff = (2.0 * gc * ell) / pfKind.cw
        let fracLocCoeff = gc / (pfKind.cw * ell)

        var hVals = [Double](repeating: 0.0, count: mesh.patternAlpha.nnz)
        let lVals = mesh.LAlpha.values
        let mVals = mesh.MAlpha.values
        if pfKind == .at2 {
            let loc2 = 2.0 * fracLocCoeff
            for i in 0..<hVals.count {
                hVals[i] = fracGradCoeff * lVals[i] + loc2 * mVals[i]
            }
        } else {
            for i in 0..<hVals.count {
                hVals[i] = fracGradCoeff * lVals[i]
            }
        }

        var rhs = [Double](repeating: 0.0, count: nA)
        if pfKind == .at1 {
            for nd in 0..<nA {
                rhs[nd] = -fracLocCoeff * mesh.nodalAreaWeights[nd]
            }
        }

        let eBar11 = mu * e0_11
        let eBar22 = mu * e0_22
        let eBarG12 = mu * e0_g12

        for elem in mesh.elements {
            let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
            let lU1 = (
                mesh.u1SubDOF[n0] >= 0 ? uSub[mesh.u1SubDOF[n0]] : 0.0,
                mesh.u1SubDOF[n1] >= 0 ? uSub[mesh.u1SubDOF[n1]] : 0.0,
                mesh.u1SubDOF[n2] >= 0 ? uSub[mesh.u1SubDOF[n2]] : 0.0,
                mesh.u1SubDOF[n3] >= 0 ? uSub[mesh.u1SubDOF[n3]] : 0.0
            )
            let lU2 = (
                mesh.u2SubDOF[n0] >= 0 ? uSub[mesh.u2SubDOF[n0]] : 0.0,
                mesh.u2SubDOF[n1] >= 0 ? uSub[mesh.u2SubDOF[n1]] : 0.0,
                mesh.u2SubDOF[n2] >= 0 ? uSub[mesh.u2SubDOF[n2]] : 0.0,
                mesh.u2SubDOF[n3] >= 0 ? uSub[mesh.u2SubDOF[n3]] : 0.0
            )

            for gp in elem.gaussPoints {
                let wt = gp.weight
                let w1x = gp.dNdx.0 * lU1.0 + gp.dNdx.1 * lU1.1 + gp.dNdx.2 * lU1.2 + gp.dNdx.3 * lU1.3
                let w1y = gp.dNdy.0 * lU1.0 + gp.dNdy.1 * lU1.1 + gp.dNdy.2 * lU1.2 + gp.dNdy.3 * lU1.3
                let w2x = gp.dNdx.0 * lU2.0 + gp.dNdx.1 * lU2.1 + gp.dNdx.2 * lU2.2 + gp.dNdx.3 * lU2.3
                let w2y = gp.dNdy.0 * lU2.0 + gp.dNdy.1 * lU2.1 + gp.dNdy.2 * lU2.2 + gp.dNdy.3 * lU2.3

                let psiP = material.evaluate(e11: eBar11 + w1x, e22: eBar22 + w2y, g12: eBarG12 + w1y + w2x).psiPlus
                let twoPsiP = 2.0 * psiP
                let nArr = [gp.n.0, gp.n.1, gp.n.2, gp.n.3]

                for a in 0..<4 {
                    rhs[elem.activeAlphaDOFs[a]] += wt * twoPsiP * nArr[elem.activeAlphaCorners[a]]
                }
                var sIdx = 0
                for a in 0..<4 {
                    let nAVal = nArr[elem.activeAlphaCorners[a]]
                    for b in a..<4 {
                        hVals[elem.scatterAlpha[sIdx]] += wt * twoPsiP * nAVal * nArr[elem.activeAlphaCorners[b]]
                        sIdx += 1
                    }
                }
            }
        }
        return (SparseSymmetricCSC(pattern: mesh.patternAlpha, values: hVals), rhs)
    }

    // MARK: - Fast Multi-Core Parallel Energy+Gradient & Block-SPD Preconditioner (for L-BFGS)

    /// Lightweight energy + gradient output (zero Jacobian assembly, parallelized across CPU cores for large meshes).
    public struct GradientEval: Sendable {
        public let valid: Bool
        public let energy: Double
        public let force: Double
        public let gradient: [Double]
        public let elasticEnergy: Double
        public let fractureEnergy: Double
        public let substrateEnergy: Double
        public let normW2: Double
    }

    /// Evaluate exact energy `E(z; mu)` and gradient `grad E(z; mu)` with zero Jacobian assembly.
    /// Automatically uses multi-core `DispatchQueue.concurrentPerform` chunked assembly for `>= 512` elements
    /// so `64x64`–`1024x1024` Q1 meshes scale cleanly across Apple Silicon performance cores.
    public func evalEnergyAndGradient(zFree: [Double], mu: Double) -> GradientEval {
        let nFree = mesh.nFree
        guard mu.isFinite, zFree.count == nFree, zFree.allSatisfy(\.isFinite) else {
            return GradientEval(valid: false, energy: .nan, force: .nan, gradient: [],
                                elasticEnergy: .nan, fractureEnergy: .nan, substrateEnergy: .nan, normW2: .nan)
        }

        let eBar11 = mu * e0_11
        let eBar22 = mu * e0_22
        let eBarG12 = mu * e0_g12
        let fracGradCoeff = (gc * ell) / pfKind.cw
        let fracLocCoeff = gc / (pfKind.cw * ell)

        // Constant linear stiffness contribution: kConstCoupled * zFree (+ AT1 constant alpha force)
        var grad = kConstCoupled.matVec(zFree)
        if pfKind == .at1 {
            for nd in 0..<mesh.nNodes {
                grad[mesh.alphaNodeToCoupled[nd]] += fracLocCoeff * mesh.nodalAreaWeights[nd]
            }
        }

        let nElems = mesh.elements.count
        let useParallel = nElems >= 512
        let nChunks = useParallel ? min(max(2, ProcessInfo.processInfo.activeProcessorCount), max(2, nElems / 128)) : 1

        struct ChunkResult: Sendable {
            var grad: [Double]
            var energyElastic: Double = 0.0
            var energyFrac: Double = 0.0
            var energySub: Double = 0.0
            var sigmaMac: Double = 0.0
            var normW2: Double = 0.0
        }

        let evalChunk: @Sendable (Int, Int) -> ChunkResult = { startIdx, endIdx in
            var gLoc = [Double](repeating: 0.0, count: nFree)
            var eEl = 0.0, eFr = 0.0, eSub = 0.0, sMac = 0.0, nW2 = 0.0
            let elems = self.mesh.elements
            let u1DOF = self.mesh.u1DOF
            let u2DOF = self.mesh.u2DOF
            let aDOF = self.mesh.alphaDOF
            let mat = self.material
            let pfK = self.pfKind
            let kR = self.kRes
            let kF = self.kFound
            let e011 = self.e0_11, e022 = self.e0_22, e0g12 = self.e0_g12

            for ei in startIdx..<endIdx {
                let elem = elems[ei]
                let n0 = elem.nodes.0, n1 = elem.nodes.1, n2 = elem.nodes.2, n3 = elem.nodes.3
                let u10 = u1DOF[n0] >= 0 ? zFree[u1DOF[n0]] : 0.0
                let u11 = u1DOF[n1] >= 0 ? zFree[u1DOF[n1]] : 0.0
                let u12 = u1DOF[n2] >= 0 ? zFree[u1DOF[n2]] : 0.0
                let u13 = u1DOF[n3] >= 0 ? zFree[u1DOF[n3]] : 0.0
                let u20 = u2DOF[n0] >= 0 ? zFree[u2DOF[n0]] : 0.0
                let u21 = u2DOF[n1] >= 0 ? zFree[u2DOF[n1]] : 0.0
                let u22 = u2DOF[n2] >= 0 ? zFree[u2DOF[n2]] : 0.0
                let u23 = u2DOF[n3] >= 0 ? zFree[u2DOF[n3]] : 0.0
                let a0 = zFree[aDOF[n0]], a1 = zFree[aDOF[n1]], a2 = zFree[aDOF[n2]], a3 = zFree[aDOF[n3]]
                let m = elem.activeCoupledDOFs.count

                for gp in elem.gaussPoints {
                    let wt = gp.weight
                    let w1Val = gp.n.0 * u10 + gp.n.1 * u11 + gp.n.2 * u12 + gp.n.3 * u13
                    let w2Val = gp.n.0 * u20 + gp.n.1 * u21 + gp.n.2 * u22 + gp.n.3 * u23
                    let w1x = gp.dNdx.0 * u10 + gp.dNdx.1 * u11 + gp.dNdx.2 * u12 + gp.dNdx.3 * u13
                    let w1y = gp.dNdy.0 * u10 + gp.dNdy.1 * u11 + gp.dNdy.2 * u12 + gp.dNdy.3 * u13
                    let w2x = gp.dNdx.0 * u20 + gp.dNdx.1 * u21 + gp.dNdx.2 * u22 + gp.dNdx.3 * u23
                    let w2y = gp.dNdy.0 * u20 + gp.dNdy.1 * u21 + gp.dNdy.2 * u22 + gp.dNdy.3 * u23

                    let aVal = gp.n.0 * a0 + gp.n.1 * a1 + gp.n.2 * a2 + gp.n.3 * a3
                    let ax = gp.dNdx.0 * a0 + gp.dNdx.1 * a1 + gp.dNdx.2 * a2 + gp.dNdx.3 * a3
                    let ay = gp.dNdy.0 * a0 + gp.dNdy.1 * a1 + gp.dNdy.2 * a2 + gp.dNdy.3 * a3

                    let ev = mat.evaluate(e11: eBar11 + w1x, e22: eBar22 + w2y, g12: eBarG12 + w1y + w2x)
                    let oneMinusA = 1.0 - aVal
                    let gDeg = oneMinusA * oneMinusA + kR
                    let dgDeg = -2.0 * oneMinusA

                    let sig11 = gDeg * ev.sigPlus.0 + ev.sigMinus.0
                    let sig22 = gDeg * ev.sigPlus.1 + ev.sigMinus.1
                    let sig12 = gDeg * ev.sigPlus.2 + ev.sigMinus.2

                    eEl += wt * (gDeg * ev.psiPlus + ev.psiMinus)
                    let wLoc = (pfK == .at2) ? (aVal * aVal) : aVal
                    eFr += wt * (fracLocCoeff * wLoc + fracGradCoeff * (ax * ax + ay * ay))
                    let wSq = w1Val * w1Val + w2Val * w2Val
                    nW2 += wt * wSq
                    if kF > 0.0 { eSub += wt * (0.5 * kF * wSq) }
                    sMac += wt * (sig11 * e011 + sig22 * e022 + sig12 * e0g12)

                    let dPsiDa = dgDeg * ev.psiPlus
                    for a in 0..<m {
                        let dofA = elem.activeCoupledDOFs[a]
                        let slot = elem.activeCoupledSlots[a]
                        let comp = slot / 4
                        let corner = slot % 4
                        let dnx: Double
                        let dny: Double
                        let nv: Double
                        switch corner {
                        case 0: dnx = gp.dNdx.0; dny = gp.dNdy.0; nv = gp.n.0
                        case 1: dnx = gp.dNdx.1; dny = gp.dNdy.1; nv = gp.n.1
                        case 2: dnx = gp.dNdx.2; dny = gp.dNdy.2; nv = gp.n.2
                        default: dnx = gp.dNdx.3; dny = gp.dNdy.3; nv = gp.n.3
                        }
                        if comp == 0 {
                            gLoc[dofA] += wt * (sig11 * dnx + sig12 * dny)
                        } else if comp == 1 {
                            gLoc[dofA] += wt * (sig22 * dny + sig12 * dnx)
                        } else {
                            gLoc[dofA] += wt * (dPsiDa * nv)
                        }
                    }
                }
            }
            return ChunkResult(grad: gLoc, energyElastic: eEl, energyFrac: eFr, energySub: eSub, sigmaMac: sMac, normW2: nW2)
        }

        var energyElastic = 0.0
        var energyFrac = 0.0
        var energySub = 0.0
        var sigmaMac = 0.0
        var normW2 = 0.0

        if nChunks == 1 {
            let r = evalChunk(0, nElems)
            for i in 0..<nFree { grad[i] += r.grad[i] }
            energyElastic = r.energyElastic
            energyFrac = r.energyFrac
            energySub = r.energySub
            sigmaMac = r.sigmaMac
            normW2 = r.normW2
        } else {
            let chunkSize = (nElems + nChunks - 1) / nChunks
            let buf = UnsafeMutablePointer<ChunkResult>.allocate(capacity: nChunks)
            buf.initialize(repeating: ChunkResult(grad: []), count: nChunks)
            defer {
                buf.deinitialize(count: nChunks)
                buf.deallocate()
            }
            nonisolated(unsafe) let base = buf
            DispatchQueue.concurrentPerform(iterations: nChunks) { c in
                let s = c * chunkSize
                let e = min(nElems, s + chunkSize)
                if s < e {
                    (base + c).pointee = evalChunk(s, e)
                }
            }
            for c in 0..<nChunks {
                let r = (buf + c).pointee
                if r.grad.count == nFree {
                    for i in 0..<nFree { grad[i] += r.grad[i] }
                }
                energyElastic += r.energyElastic
                energyFrac += r.energyFrac
                energySub += r.energySub
                sigmaMac += r.sigmaMac
                normW2 += r.normW2
            }
        }

        let totalEnergy = energyElastic + energyFrac + energySub
        guard totalEnergy.isFinite && sigmaMac.isFinite && grad.allSatisfy(\.isFinite) else {
            return GradientEval(valid: false, energy: .nan, force: .nan, gradient: [],
                                elasticEnergy: .nan, fractureEnergy: .nan, substrateEnergy: .nan, normW2: .nan)
        }
        return GradientEval(
            valid: true,
            energy: totalEnergy,
            force: sigmaMac,
            gradient: grad,
            elasticEnergy: energyElastic,
            fractureEnergy: energyFrac,
            substrateEnergy: energySub,
            normW2: normW2
        )
    }

    /// Assemble the strictly SPD block-diagonal Hessian preconditioner `P = diag(K_uu, H_aa)` for MTM / Preconditioned L-BFGS.
    /// - When `undamaged == true`: builds the constant reference Hessian `K_uu(alpha = 0)` and Helmholtz damage operator
    ///   `H_aa^0 = (2 Gc / (cw ell)) M_alpha + (2 Gc ell / cw) L_alpha` (factored once at t = 0!).
    /// - When `undamaged == false`: builds the exact state-dependent SPD blocks `K_uu(z, mu)` and `H_aa(z, mu)` plus
    ///   optional Augmented-Lagrangian active diagonal weights `alphaDiagExtra[nd]` (`w_nd * gamma`).
    public func assembleBlockSPDPreconditioner(
        zFree: [Double],
        mu: Double,
        undamaged: Bool,
        alphaDiagExtra: [Double]? = nil
    ) -> (kU: SparseSymmetricCSC, hAlpha: SparseSymmetricCSC) {
        let nU = mesh.nFreeU
        let nA = mesh.nNodes
        if undamaged {
            let zeroU = [Double](repeating: 0.0, count: nU)
            let zeroA = [Double](repeating: 0.0, count: nA)
            let (_, kU, _) = evalDisplacementSubproblem(uSub: zeroU, alphaNodes: zeroA, mu: max(1e-3, abs(mu)))
            // Reference Helmholtz operator: strictly SPD for both AT2 and AT1!
            let fracGradCoeff = (2.0 * gc * ell) / pfKind.cw
            let fracLocCoeff = (2.0 * gc) / (pfKind.cw * ell)
            var hVals = [Double](repeating: 0.0, count: mesh.patternAlpha.nnz)
            let lVals = mesh.LAlpha.values
            let mVals = mesh.MAlpha.values
            for i in 0..<hVals.count {
                hVals[i] = fracGradCoeff * lVals[i] + fracLocCoeff * mVals[i]
            }
            if let extra = alphaDiagExtra, extra.count == nA {
                for nd in 0..<nA where extra[nd] > 0.0 {
                    hVals[mesh.patternAlpha.diagOffsets[nd]] += extra[nd]
                }
            }
            return (kU, SparseSymmetricCSC(pattern: mesh.patternAlpha, values: hVals))
        } else {
            var uSub = [Double](repeating: 0.0, count: nU)
            for iu in 0..<nU { uSub[iu] = zFree[mesh.uSubToCoupled[iu]] }
            var aNodes = [Double](repeating: 0.0, count: nA)
            for nd in 0..<nA {
                // Keep alpha clamped to [0, 1] inside preconditioner so K_uu stays strictly SPD
                aNodes[nd] = min(1.0, max(0.0, zFree[mesh.alphaNodeToCoupled[nd]]))
            }
            let (_, kU, _) = evalDisplacementSubproblem(uSub: uSub, alphaNodes: aNodes, mu: mu)
            var (hAlpha, _) = assembleDamageQuadraticSubproblem(uSub: uSub, mu: mu)
            // Ensure AT1 Helmholtz block is strictly SPD even when psi+ == 0 at mu == 0 on Natural/Periodic meshes
            if pfKind == .at1 {
                let floorCoeff = (1e-2 * gc) / (pfKind.cw * ell)
                for nd in 0..<nA {
                    hAlpha.values[mesh.patternAlpha.diagOffsets[nd]] += floorCoeff * mesh.nodalAreaWeights[nd]
                }
            }
            if let extra = alphaDiagExtra, extra.count == nA {
                for nd in 0..<nA where extra[nd] > 0.0 {
                    hAlpha.values[mesh.patternAlpha.diagOffsets[nd]] += extra[nd]
                }
            }
            return (kU, hAlpha)
        }
    }

    /// Build a lightweight `StateExtra` from a `GradientEval` without needing Jacobian assembly.
    public func stateExtra(from eval: GradientEval, zFree: [Double], mu: Double) -> StateExtra {
        let eHom = homogeneousEnergy(mu: mu)
        var maxA = -Double.infinity
        var minA = Double.infinity
        var meanA = 0.0
        for nd in 0..<mesh.nNodes {
            let a = zFree[mesh.alphaNodeToCoupled[nd]]
            if a > maxA { maxA = a }
            if a < minA { minA = a }
            meanA += a * mesh.nodalAreaWeights[nd]
        }
        let midNode = (mesh.nNodeX / 2) * mesh.nNodeY + (mesh.nNodeY / 2)
        let leftNode = (mesh.nNodeY / 2)
        let rightNode = (mesh.nNodeX - 1) * mesh.nNodeY + (mesh.nNodeY / 2)
        let crackLen = (eval.fractureEnergy * mesh.area) / max(1e-12, gc)
        return StateExtra(
            eHom: eHom,
            dE: eval.energy - eHom,
            maxField: maxA.isFinite ? maxA : 0.0,
            minField: minA.isFinite ? minA : 0.0,
            phiL1: meanA,
            normL2: sqrt(max(0.0, eval.normW2)),
            fieldLeft: zFree[mesh.alphaNodeToCoupled[leftNode]],
            fieldRight: zFree[mesh.alphaNodeToCoupled[rightNode]],
            fieldMid: zFree[mesh.alphaNodeToCoupled[midNode]],
            lam: 1.0,
            p: mu,
            deviceForceP: eval.force,
            betaS: .nan,
            nuS: .nan,
            transverseNormL2: 0.0,
            maxDamage: maxA.isFinite ? maxA : 0.0,
            crackLength: crackLen,
            elasticEnergy: eval.elasticEnergy + eval.substrateEnergy,
            fractureEnergy: eval.fractureEnergy
        )
    }

    // MARK: - 2D Field Snapshot for Metal FEM Renderer

    public func spatialSnapshot(wFree zFree: [Double], mu: Double) -> SpatialSnapshot {
        .field2D(fieldSnapshot2D(zFree: zFree, mu: mu))
    }

    public func fieldSnapshot2D(zFree: [Double], mu: Double) -> FieldSnapshot2D {
        let gnx = mesh.nx + 1
        let gny = mesh.ny + 1
        let nPts = gnx * gny

        let zUse = (zFree.count == mesh.nFree) ? zFree : homogeneousState(mu: mu)
        let xs = (0..<gnx).map { Double($0) * mesh.hx }
        let ys = (0..<gny).map { Double($0) * mesh.hy }
        let (w1G, w2G, aG) = mesh.extractDisplayGridFields(zUse)
        let explicitVerts: (vertexX: [Double], vertexY: [Double])? = (mesh.meshJitter > 0.0)
            ? mesh.extractDisplayGridCoordinates()
            : nil

        let xc = 0.5 * mesh.lx
        let yc = 0.5 * mesh.ly
        let eBar11 = mu * e0_11
        let eBar22 = mu * e0_22
        let eBar12 = 0.5 * mu * e0_g12

        var u1G = [Double](repeating: 0.0, count: nPts)
        var u2G = [Double](repeating: 0.0, count: nPts)
        var wMag = [Double](repeating: 0.0, count: nPts)
        var uMag = [Double](repeating: 0.0, count: nPts)
        var maxAbsU1 = 0.0
        var maxAbsU2 = 0.0
        for iy in 0..<gny {
            let row = iy * gnx
            for ix in 0..<gnx {
                let idx = row + ix
                let px = explicitVerts?.vertexX[idx] ?? xs[ix]
                let py = explicitVerts?.vertexY[idx] ?? ys[iy]
                let dx = px - xc
                let dy = py - yc
                let u1 = eBar11 * dx + eBar12 * dy + w1G[idx]
                let u2 = eBar12 * dx + eBar22 * dy + w2G[idx]
                u1G[idx] = u1
                u2G[idx] = u2
                let aU1 = abs(u1), aU2 = abs(u2)
                if aU1 > maxAbsU1 { maxAbsU1 = aU1 }
                if aU2 > maxAbsU2 { maxAbsU2 = aU2 }
                wMag[idx] = hypot(w1G[idx], w2G[idx])
                uMag[idx] = hypot(u1, u2)
            }
        }

        // Nodal area-averaged von Mises stress and psi+ across adjacent Q1 elements on unique nodes
        // (avoids one-sided stress averaging across periodic seams, includes exact plane-strain sigma_33,
        // and uses exact isoparametric centroid gradients on both uniform and jittered quads).
        var vmNodeSum = [Double](repeating: 0.0, count: mesh.nNodes)
        var psiNodeSum = [Double](repeating: 0.0, count: mesh.nNodes)
        var nodeCounts = [Double](repeating: 0.0, count: mesh.nNodes)

        for elem in mesh.elements {
            let r0 = elem.ey * gnx
            let r1 = (elem.ey + 1) * gnx
            let i00 = r0 + elem.ex
            let i10 = r0 + elem.ex + 1
            let i11 = r1 + elem.ex + 1
            let i01 = r1 + elem.ex

            let gx = elem.centroidGradX
            let gy = elem.centroidGradY
            let w1x = gx.0 * w1G[i00] + gx.1 * w1G[i10] + gx.2 * w1G[i11] + gx.3 * w1G[i01]
            let w1y = gy.0 * w1G[i00] + gy.1 * w1G[i10] + gy.2 * w1G[i11] + gy.3 * w1G[i01]
            let w2x = gx.0 * w2G[i00] + gx.1 * w2G[i10] + gx.2 * w2G[i11] + gx.3 * w2G[i01]
            let w2y = gy.0 * w2G[i00] + gy.1 * w2G[i10] + gy.2 * w2G[i11] + gy.3 * w2G[i01]
            let aC = 0.25 * (aG[i00] + aG[i10] + aG[i11] + aG[i01])

            let e11 = eBar11 + w1x
            let e22 = eBar22 + w2y
            let g12 = (2.0 * eBar12) + w1y + w2x
            let ev = material.evaluate(e11: e11, e22: e22, g12: g12)
            let gDeg = (1.0 - aC) * (1.0 - aC) + kRes
            let s11 = gDeg * ev.sigPlus.0 + ev.sigMinus.0
            let s22 = gDeg * ev.sigPlus.1 + ev.sigMinus.1
            let s12 = gDeg * ev.sigPlus.2 + ev.sigMinus.2
            let vm: Double
            if material.planeKind == .planeStrain {
                let s33: Double
                if material.split == .cubic {
                    // Out-of-plane cubic plane-strain stress: sigma_33 = g(a) * c12 * (e11 + e22)
                    s33 = gDeg * material.cubicC12 * (e11 + e22)
                } else if material.split == .cubicNoTension {
                    let eMinus = material.cubicCompliance.matVec(ev.sigMinus.0, ev.sigMinus.1, ev.sigMinus.2)
                    let trMinus = eMinus.0 + eMinus.1
                    let trPlus = (e11 + e22) - trMinus
                    s33 = material.cubicC12 * (gDeg * trPlus + trMinus)
                } else {
                    s33 = material.poissonNu * (s11 + s22)
                }
                let d12 = s11 - s22
                let d23 = s22 - s33
                let d31 = s33 - s11
                vm = sqrt(max(0.0, 0.5 * (d12 * d12 + d23 * d23 + d31 * d31) + 3.0 * s12 * s12))
            } else {
                vm = sqrt(max(0.0, s11 * s11 - s11 * s22 + s22 * s22 + 3.0 * s12 * s12))
            }

            let nds = elem.nodes
            vmNodeSum[nds.0] += vm; psiNodeSum[nds.0] += ev.psiPlus; nodeCounts[nds.0] += 1.0
            vmNodeSum[nds.1] += vm; psiNodeSum[nds.1] += ev.psiPlus; nodeCounts[nds.1] += 1.0
            vmNodeSum[nds.2] += vm; psiNodeSum[nds.2] += ev.psiPlus; nodeCounts[nds.2] += 1.0
            vmNodeSum[nds.3] += vm; psiNodeSum[nds.3] += ev.psiPlus; nodeCounts[nds.3] += 1.0
        }
        var vmG = [Double](repeating: 0.0, count: nPts)
        var psiG = [Double](repeating: 0.0, count: nPts)
        for iy in 0..<gny {
            let uy = (mesh.bcY == .periodic) ? (iy % mesh.nNodeY) : iy
            let row = iy * gnx
            for ix in 0..<gnx {
                let ux = (mesh.bcX == .periodic) ? (ix % mesh.nNodeX) : ix
                let nd = ux * mesh.nNodeY + uy
                let c = max(1.0, nodeCounts[nd])
                vmG[row + ix] = vmNodeSum[nd] / c
                psiG[row + ix] = psiNodeSum[nd] / c
            }
        }

        let meshLabel = mesh.meshJitter > 0.0
            ? String(format: "C⁰ Q1 Jitter %.0f%%", mesh.meshJitter * 100.0)
            : "C⁰ Q1 FEM"
        let geomTag = mesh.meshJitter > 0.0
            ? String(format: "j%.4f_%llu", mesh.meshJitter, mesh.meshJitterSeed)
            : ""

        // Fill base gx/gy with w1/w2 so the Metal quiver pass renders displacement fluctuation vectors
        return FieldSnapshot2D(
            nx: mesh.nx,
            ny: mesh.ny,
            subdivisions: 1,
            lx: mesh.lx,
            ly: mesh.ly,
            xs: xs,
            ys: ys,
            w: wMag,
            u: uMag,
            gx: w1G,
            gy: w2G,
            gradNorm: wMag,
            minEllipticity: [Double](repeating: 1.0, count: nPts),
            u1: u1G,
            u2: u2G,
            w1: w1G,
            w2: w2G,
            alpha: aG,
            vonMises: vmG,
            psiPlus: psiG,
            vertexX: explicitVerts?.vertexX,
            vertexY: explicitVerts?.vertexY,
            maxAbsU1: maxAbsU1,
            maxAbsU2: maxAbsU2,
            meshKindLabel: meshLabel,
            meshGeometryTag: geomTag
        )
    }

    /// Map a nodal scalar field (`count == mesh.nNodes`, e.g. conic mode `delta_alpha* >= 0`)
    /// onto the `(mesh.nx + 1) * (mesh.ny + 1)` display grid with exact periodic seam wraparound.
    public func extractAlphaDisplayGrid(_ alphaNodes: [Double]) -> [Double] {
        let gnx = mesh.nx + 1
        let gny = mesh.ny + 1
        var out = [Double](repeating: 0.0, count: gnx * gny)
        guard alphaNodes.count == mesh.nNodes else { return out }
        for iy in 0..<gny {
            let uy = (mesh.bcY == .periodic) ? (iy % mesh.nNodeY) : iy
            let row = iy * gnx
            for ix in 0..<gnx {
                let ux = (mesh.bcX == .periodic) ? (ix % mesh.nNodeX) : ix
                let nd = ux * mesh.nNodeY + uy
                out[row + ix] = alphaNodes[nd]
            }
        }
        return out
    }
}
