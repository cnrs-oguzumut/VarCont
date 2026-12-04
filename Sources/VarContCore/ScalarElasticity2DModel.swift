import Foundation
import Accelerate

/// Stage 1 — 2D Scalar Lagrangian Strain-Gradient Elasticity Model on `[0, Lx] x [0, Ly]`:
///
///   E[u; mu] = (1 / |Omega|) int_Omega [ f(g_x, g_y) + (lam1^2 / 2) |nabla^2 u|^2 + (1 / (2 lam2^2)) w^2 ] dX1 dX2
///
/// with out-of-plane anti-plane shear displacement
///   u(X1, X2) = gBar_x * (X1 - Lx/2) + gBar_y * (X2 - Ly/2) + w(X1, X2),
///   (gBar_x, gBar_y) = mu * (cos(theta), sin(theta)),
/// discretized via C^1 quadratic B-splines (`BSplineMesh2D`) and solved with sparse `LDLTTPP` + Sylvester inertia.
public struct ScalarElasticity2DModel: VariationalModel {
    public let lam1: Double
    public let lam2: Double
    public let kFound: Double
    public let loadingTheta: Double
    public let cosTheta: Double
    public let sinTheta: Double
    public let mesh: BSplineMesh2D
    public let potential2D: any Potential2DFunction

    public let spatialDimension: Int = 2
    public var nFreeDOFs: Int { mesh.nFree }
    public var referenceElementCount: Int { mesh.nx }
    public var metricMatrix: SymmetricStiffness { .sparse(mesh.S) }
    public let formulation: FormulationKind = .lagrangian2D
    public let parameterLabel: String = "γ̄"
    public let fieldLabel: String = "|∇u|"
    public let forceLabel: String = "σ"
    public let hasTrivialBranch: Bool
    public var supportsGoldstoneTranslation: Bool { kFound == 0.0 || mesh.transverseBC == .periodic }
    public var hasPeriodicTransverseSymmetry: Bool { mesh.transverseBC == .periodic }
    public var defaultGoldstonePinDOFs: [Int] {
        guard kFound == 0.0, mesh.nFreeX % 2 == 1 else { return [] }
        let midX = mesh.nFreeX / 2
        return (0..<mesh.nFreeY).map { midX * mesh.nFreeY + $0 }
    }

    /// Precomputed area-normalized constant linear stiffness `lam1^2 * B + kFound * M`.
    private let kConst: SparseSymmetricCSC

    public init(
        lam1: Double,
        lam2: Double = .infinity,
        loadingTheta: Double = 0.0,
        mesh: BSplineMesh2D,
        potential2D: any Potential2DFunction = ST21Isotropic2DPotential()
    ) {
        self.lam1 = max(1e-6, lam1.isFinite ? lam1 : 0.04)
        self.lam2 = lam2
        let rawKf = (lam2.isFinite && lam2 > 0.0) ? (1.0 / (lam2 * lam2)) : 0.0
        let kf = rawKf.isFinite ? rawKf : 0.0
        self.kFound = kf
        let safeTheta = loadingTheta.isFinite ? loadingTheta : 0.0
        self.loadingTheta = safeTheta
        self.cosTheta = cos(safeTheta)
        self.sinTheta = sin(safeTheta)
        self.mesh = mesh
        self.potential2D = potential2D

        // On `.natural` transverse faces, w == 0 is an exact equilibrium iff f_y(mu cos theta, mu sin theta) == 0.
        if mesh.transverseBC == .natural {
            var isExactTrivial = true
            for muProbe in [0.25, 0.75, 1.5] {
                let j = potential2D.evaluate(muProbe * cos(safeTheta), muProbe * sin(safeTheta))
                if !j.isFinite || abs(j.dy) > 1e-13 {
                    isExactTrivial = false
                    break
                }
            }
            self.hasTrivialBranch = isExactTrivial
        } else {
            self.hasTrivialBranch = true
        }

        var kc = SparseSymmetricCSC(pattern: mesh.pattern)
        kc.addScaled(mesh.B, scale: self.lam1 * self.lam1)
        if kf > 0.0 {
            kc.addScaled(mesh.M, scale: kf)
        }
        self.kConst = kc
    }

    // MARK: - VariationalModel Geometry & Symmetry Hooks

    public func dotS(_ a: [Double], _ b: [Double]) -> Double {
        mesh.dotS(a, b)
    }

    public func normS(_ a: [Double]) -> Double {
        mesh.normS(a)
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
        mesh.reflectX(wFree)
    }

    // MARK: - State Evaluation (Fast Trivial Shortcut + Zero-Allocation CSC Scatter)

    public func evalState(wFree: [Double], mu: Double, needJac: Bool = true) -> EvalState {
        guard mu.isFinite, wFree.count == mesh.nFree, wFree.allSatisfy(\.isFinite) else {
            return .invalid
        }
        let gBarX = mu * cosTheta
        let gBarY = mu * sinTheta

        let customPot = potential2D as? CustomExpression2DPotential
        var jetStack = customPot != nil ? Array(repeating: Jet2D(0.0), count: customPot!.expression.maxStackDepth) : []

        let homJet: Jet2D = {
            if let cp = customPot { return cp.evaluateWithScratch(gBarX, gBarY, stack: &jetStack) }
            return potential2D.evaluate(gBarX, gBarY)
        }()
        guard homJet.isFinite else { return .invalid }

        // Fast exact shortcut on the homogeneous trivial branch w == 0 (20x faster trivial spectrum scans):
        // Valid whenever boundary tractions vanish on transverse faces (periodic/dirichlet, or natural with f_y == 0
        // and d(f_y)/dmu == 0). Otherwise fall through to exact element assembly so R(0, mu) and R_mu(0, mu) match FD.
        var isTrivialZero = true
        for v in wFree {
            if v != 0.0 { isTrivialZero = false; break }
        }
        let naturalZeroTraction = (mesh.transverseBC != .natural)
            || (abs(homJet.dy) < 1e-15 && (!needJac || abs(homJet.dxy * cosTheta + homJet.dyy * sinTheta) < 1e-15))
        if isTrivialZero && naturalZeroTraction {
            let eHom = homJet.v
            let sigmaHom = cosTheta * homJet.dx + sinTheta * homJet.dy
            let gNorm = hypot(gBarX, gBarY)
            var KOpt: SymmetricStiffness? = nil
            var rMuOpt: [Double]? = nil
            if needJac {
                var kMat = kConst
                kMat.addScaled(mesh.Sxx, scale: homJet.dxx)
                if homJet.dxy != 0.0 {
                    kMat.addScaled(mesh.Sxy, scale: 2.0 * homJet.dxy)
                }
                kMat.addScaled(mesh.Syy, scale: homJet.dyy)
                guard kMat.values.allSatisfy(\.isFinite) else { return .invalid }
                KOpt = .sparse(kMat)
                rMuOpt = Array(repeating: 0.0, count: mesh.nFree)
            }
            let extra = StateExtra(
                eHom: eHom,
                dE: 0.0,
                maxField: gNorm,
                minField: gNorm,
                phiL1: 0.0,
                normL2: 0.0,
                fieldLeft: gNorm,
                fieldRight: gNorm,
                fieldMid: gNorm,
                lam: 1.0,
                p: mu,
                deviceForceP: sigmaHom,
                betaS: .nan,
                nuS: .nan,
                transverseNormL2: 0.0
            )
            return EvalState(
                valid: true,
                energy: eHom,
                force: sigmaHom,
                residual: Array(repeating: 0.0, count: mesh.nFree),
                stiffness: KOpt,
                residualMu: rMuOpt,
                extra: extra
            )
        }

        // General nonzero wFree assembly over 3x3 Gauss points per B-spline element
        let nFree = mesh.nFree
        var rFree = Array(repeating: 0.0, count: nFree)
        var rMuFree = needJac ? Array(repeating: 0.0, count: nFree) : []
        var kVals = needJac ? kConst.values : []

        var energyLoc = 0.0
        var sigmaLoc = 0.0
        var phiL1 = 0.0
        var maxGrad = -Double.infinity
        var minGrad = Double.infinity

        let elemAreaNorm = (mesh.hx * mesh.hy) * mesh.invArea
        let gWeights = mesh.gaussWeights
        var nxArr = [Double](repeating: 0.0, count: 9)
        var nyArr = [Double](repeating: 0.0, count: 9)

        for elem in mesh.elements {
            let m = elem.active.count
            let bxList = mesh.basisX[elem.xKind]
            let byList = mesh.basisY[elem.yKind]

            for gxIdx in 0..<BSplineMesh2D.nGauss1D {
                let bx = bxList[gxIdx]
                let wxG = gWeights[gxIdx]
                for gyIdx in 0..<BSplineMesh2D.nGauss1D {
                    let by = byList[gyIdx]
                    let wt = wxG * gWeights[gyIdx] * elemAreaNorm

                    var wxVal = 0.0
                    var wyVal = 0.0
                    for a in 0..<m {
                        let e = elem.active[a]
                        let (vx, dx, _) = BSplineMesh2D.pick1D(bx, e.localX)
                        let (vy, dy, _) = BSplineMesh2D.pick1D(by, e.localY)
                        let nxa = dx * vy
                        let nya = vx * dy
                        nxArr[a] = nxa
                        nyArr[a] = nya
                        let ca = wFree[e.dof]
                        wxVal += ca * nxa
                        wyVal += ca * nya
                    }

                    let gx = gBarX + wxVal
                    let gy = gBarY + wyVal
                    let jet: Jet2D = {
                        if let cp = customPot { return cp.evaluateWithScratch(gx, gy, stack: &jetStack) }
                        return potential2D.evaluate(gx, gy)
                    }()
                    guard jet.isFinite else { return .invalid }

                    energyLoc += wt * jet.v
                    sigmaLoc += wt * (cosTheta * jet.dx + sinTheta * jet.dy)
                    phiL1 += wt * hypot(wxVal, wyVal)
                    let gNorm = hypot(gx, gy)
                    if gNorm > maxGrad { maxGrad = gNorm }
                    if gNorm < minGrad { minGrad = gNorm }

                    let fxW = wt * jet.dx
                    let fyW = wt * jet.dy
                    for a in 0..<m {
                        let dofA = elem.active[a].dof
                        rFree[dofA] += fxW * nxArr[a] + fyW * nyArr[a]
                    }

                    if needJac {
                        let dFxDmuW = wt * (jet.dxx * cosTheta + jet.dxy * sinTheta)
                        let dFyDmuW = wt * (jet.dxy * cosTheta + jet.dyy * sinTheta)
                        let fxxW = wt * jet.dxx
                        let fxyW = wt * jet.dxy
                        let fyyW = wt * jet.dyy

                        var p = 0
                        for a in 0..<m {
                            let dofA = elem.active[a].dof
                            let nxa = nxArr[a]
                            let nya = nyArr[a]
                            rMuFree[dofA] += dFxDmuW * nxa + dFyDmuW * nya

                            for b in a..<m {
                                let idx = elem.scatterIndices[p]
                                p += 1
                                let nxb = nxArr[b]
                                let nyb = nyArr[b]
                                kVals[idx] += fxxW * nxa * nxb
                                    + fxyW * (nxa * nyb + nya * nxb)
                                    + fyyW * nya * nyb
                            }
                        }
                    }
                }
            }
        }

        // Add linear higher-gradient + Winkler elastic substrate energy & residual:
        // E_lin = 0.5 * w^T kConst w,  R_lin = kConst * w
        let kw = kConst.matVec(wFree)
        var eLin = 0.0
        for i in 0..<nFree {
            eLin += 0.5 * wFree[i] * kw[i]
            rFree[i] += kw[i]
        }

        let totalEnergy = energyLoc + eLin
        guard totalEnergy.isFinite && sigmaLoc.isFinite && rFree.allSatisfy(\.isFinite) else {
            return .invalid
        }

        var KOpt: SymmetricStiffness? = nil
        var rMuOpt: [Double]? = nil
        if needJac {
            guard kVals.allSatisfy(\.isFinite) && rMuFree.allSatisfy(\.isFinite) else {
                return .invalid
            }
            KOpt = .sparse(SparseSymmetricCSC(pattern: mesh.pattern, values: kVals))
            rMuOpt = rMuFree
        }

        // Sample boundary/midpoint field norms for quick scalar readouts
        let evL = mesh.evaluateField(atX: 0.0, y: 0.5 * mesh.ly, wFree: wFree)
        let evR = mesh.evaluateField(atX: mesh.lx, y: 0.5 * mesh.ly, wFree: wFree)
        let evM = mesh.evaluateField(atX: 0.5 * mesh.lx, y: 0.5 * mesh.ly, wFree: wFree)

        let extra = StateExtra(
            eHom: homJet.v,
            dE: totalEnergy - homJet.v,
            maxField: maxGrad,
            minField: minGrad,
            phiL1: phiL1,
            normL2: mesh.normL2(wFree),
            fieldLeft: hypot(gBarX + evL.wx, gBarY + evL.wy),
            fieldRight: hypot(gBarX + evR.wx, gBarY + evR.wy),
            fieldMid: hypot(gBarX + evM.wx, gBarY + evM.wy),
            lam: 1.0,
            p: mu,
            deviceForceP: sigmaLoc,
            betaS: .nan,
            nuS: .nan,
            transverseNormL2: mesh.transverseGradNormL2(wFree)
        )

        return EvalState(
            valid: true,
            energy: totalEnergy,
            force: sigmaLoc,
            residual: rFree,
            stiffness: KOpt,
            residualMu: rMuOpt,
            extra: extra
        )
    }

    // MARK: - 2D Field Snapshot for Metal FEM Rendering

    public func spatialSnapshot(wFree: [Double], mu: Double) -> SpatialSnapshot {
        .field2D(fieldSnapshot2D(wFree: wFree, mu: mu, subdivisions: 2))
    }

    /// Sample `(w, u, gx, gy, |nabla u|, lambda_min(nabla^2_g f))` on a regular sub-element grid
    /// (`subdivisions = 2` gives 2x2 sub-quads = 8 triangles per B-spline cell for smooth C^1 shading).
    public func fieldSnapshot2D(wFree: [Double], mu: Double, subdivisions: Int = 2) -> FieldSnapshot2D {
        let sub = max(1, subdivisions)
        let gridNx = mesh.nx * sub + 1
        let gridNy = mesh.ny * sub + 1
        let count = gridNx * gridNy

        var xs = [Double](repeating: 0.0, count: gridNx)
        var ys = [Double](repeating: 0.0, count: gridNy)
        for ix in 0..<gridNx { xs[ix] = mesh.lx * Double(ix) / Double(gridNx - 1) }
        for iy in 0..<gridNy { ys[iy] = mesh.ly * Double(iy) / Double(gridNy - 1) }

        var wArr = [Double](repeating: 0.0, count: count)
        var uArr = [Double](repeating: 0.0, count: count)
        var gxArr = [Double](repeating: 0.0, count: count)
        var gyArr = [Double](repeating: 0.0, count: count)
        var gnArr = [Double](repeating: 0.0, count: count)
        var ellArr = [Double](repeating: 0.0, count: count)

        let gBarX = mu * cosTheta
        let gBarY = mu * sinTheta
        let halfLx = 0.5 * mesh.lx
        let halfLy = 0.5 * mesh.ly

        let customPot = potential2D as? CustomExpression2DPotential
        var jetStack = customPot != nil ? Array(repeating: Jet2D(0.0), count: customPot!.expression.maxStackDepth) : []

        for iy in 0..<gridNy {
            let y = ys[iy]
            let rowOff = iy * gridNx
            for ix in 0..<gridNx {
                let x = xs[ix]
                let ev = mesh.evaluateField(atX: x, y: y, wFree: wFree)
                let gx = gBarX + ev.wx
                let gy = gBarY + ev.wy
                let jet: Jet2D = {
                    if let cp = customPot { return cp.evaluateWithScratch(gx, gy, stack: &jetStack) }
                    return potential2D.evaluate(gx, gy)
                }()
                let idx = rowOff + ix
                wArr[idx] = ev.w
                uArr[idx] = gBarX * (x - halfLx) + gBarY * (y - halfLy) + ev.w
                gxArr[idx] = gx
                gyArr[idx] = gy
                gnArr[idx] = hypot(gx, gy)
                ellArr[idx] = jet.minHessianEigenvalue
            }
        }

        return FieldSnapshot2D(
            nx: mesh.nx,
            ny: mesh.ny,
            subdivisions: sub,
            lx: mesh.lx,
            ly: mesh.ly,
            xs: xs,
            ys: ys,
            w: wArr,
            u: uArr,
            gx: gxArr,
            gy: gyArr,
            gradNorm: gnArr,
            minEllipticity: ellArr
        )
    }
}
