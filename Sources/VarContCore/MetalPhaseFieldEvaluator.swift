import Foundation
import Metal
import Accelerate

/// Runtime availability and threshold configuration for Metal double-float GPU acceleration.
public enum MetalComputeSupport {
    /// Minimum element count at which Metal GPU acceleration outperforms multi-core M2 CPU by default.
    public static let defaultMinElements: Int = 20_000

    public static var isAvailable: Bool {
        MetalPhaseFieldContext.shared != nil
    }

    public static var deviceName: String {
        MetalPhaseFieldContext.shared?.device.name ?? "Unavailable"
    }
}

/// Thread-safe lazy single-initialization cache for Metal evaluators and assembly tables.
internal final class MetalLazyCache<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var cached: Value? = nil

    func getOrCreate(_ build: () -> Value) -> Value {
        lock.lock()
        defer { lock.unlock() }
        if let existing = cached { return existing }
        let created = build()
        cached = created
        return created
    }
}

/// Emulated double-float pair `(hi, lo)` matching Metal `struct df`.
private struct DFHost {
    var hi: Float
    var lo: Float

    static let zero = DFHost(hi: 0.0, lo: 0.0)
}

@inline(__always)
private func dfHost(_ x: Double) -> DFHost {
    let hi = Float(x)
    if !hi.isFinite {
        return DFHost(hi: hi, lo: 0.0)
    }
    return DFHost(hi: hi, lo: Float(x - Double(hi)))
}

/// Shared Metal device, command queue, and double-float (`mathMode = .safe`) compute pipelines.
private final class MetalPhaseFieldContext: @unchecked Sendable {
    static let shared: MetalPhaseFieldContext? = MetalPhaseFieldContext()

    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    let pso3DElem: MTLComputePipelineState
    let pso3DGather: MTLComputePipelineState
    let pso3DReduce: MTLComputePipelineState
    let pso5DElem: MTLComputePipelineState
    let pso5DGatherFilm: MTLComputePipelineState
    let pso5DGatherSub: MTLComputePipelineState
    let pso5DReduce: MTLComputePipelineState
    let pso6DElem: MTLComputePipelineState
    let pso8DElem: MTLComputePipelineState
    let psoGatherFilmPlate: MTLComputePipelineState
    let pso8DReduce: MTLComputePipelineState

    private init?() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue() else {
            return nil
        }
        let opts = MTLCompileOptions()
        if #available(macOS 15.0, *) {
            opts.mathMode = .safe
        } else {
            opts.fastMathEnabled = false
        }
        guard let lib = try? dev.makeLibrary(source: Self.mslSource, options: opts),
              let f3E = lib.makeFunction(name: "pf3d_elem_pass"),
              let f3G = lib.makeFunction(name: "pf3d_gather_pass"),
              let f3R = lib.makeFunction(name: "pf3d_reduce_scalars"),
              let f5E = lib.makeFunction(name: "pf5d_elem_pass"),
              let f5GF = lib.makeFunction(name: "pf5d_gather_film"),
              let f5GS = lib.makeFunction(name: "pf5d_gather_sub"),
              let f5R = lib.makeFunction(name: "pf5d_reduce_scalars"),
              let f6E = lib.makeFunction(name: "bk6d_elem_pass"),
              let f8E = lib.makeFunction(name: "bk8d_elem_pass"),
              let fGFP = lib.makeFunction(name: "bk_gather_film_plate"),
              let f8R = lib.makeFunction(name: "bk8d_reduce_scalars"),
              let p3E = try? dev.makeComputePipelineState(function: f3E),
              let p3G = try? dev.makeComputePipelineState(function: f3G),
              let p3R = try? dev.makeComputePipelineState(function: f3R),
              let p5E = try? dev.makeComputePipelineState(function: f5E),
              let p5GF = try? dev.makeComputePipelineState(function: f5GF),
              let p5GS = try? dev.makeComputePipelineState(function: f5GS),
              let p5R = try? dev.makeComputePipelineState(function: f5R),
              let p6E = try? dev.makeComputePipelineState(function: f6E),
              let p8E = try? dev.makeComputePipelineState(function: f8E),
              let pGFP = try? dev.makeComputePipelineState(function: fGFP),
              let p8R = try? dev.makeComputePipelineState(function: f8R) else {
            return nil
        }
        self.device = dev
        self.commandQueue = queue
        self.pso3DElem = p3E
        self.pso3DGather = p3G
        self.pso3DReduce = p3R
        self.pso5DElem = p5E
        self.pso5DGatherFilm = p5GF
        self.pso5DGatherSub = p5GS
        self.pso5DReduce = p5R
        self.pso6DElem = p6E
        self.pso8DElem = p8E
        self.psoGatherFilmPlate = pGFP
        self.pso8DReduce = p8R
    }

    private static let mslSource: String = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct df {
        float hi;
        float lo;
    };

    inline df df_make(float hi, float lo) {
        return { hi, lo };
    }

    inline df df_from(float a) {
        return { a, 0.0f };
    }

    inline df df_neg(df a) {
        return { -a.hi, -a.lo };
    }

    inline df two_sum(float a, float b) {
        float s = a + b;
        float bb = s - a;
        float err = (a - (s - bb)) + (b - bb);
        return { s, err };
    }

    inline df df_add(df a, df b) {
        df s = two_sum(a.hi, b.hi);
        df t = two_sum(a.lo, b.lo);
        s.lo += t.hi;
        s = two_sum(s.hi, s.lo);
        s.lo += t.lo;
        return two_sum(s.hi, s.lo);
    }

    inline df df_sub(df a, df b) {
        return df_add(a, df_neg(b));
    }

    inline df two_prod(float a, float b) {
        float p = a * b;
        float err = fma(a, b, -p);
        return { p, err };
    }

    inline df df_mul(df a, df b) {
        df p = two_prod(a.hi, b.hi);
        p.lo += fma(a.hi, b.lo, a.lo * b.hi);
        return two_sum(p.hi, p.lo);
    }

    inline df df_div(df a, df b) {
        if (b.hi == 0.0f) return { 0.0f, 0.0f };
        float q1 = a.hi / b.hi;
        df r = df_sub(a, df_mul(b, df_from(q1)));
        float q2 = r.hi / b.hi;
        df r2 = df_sub(r, df_mul(b, df_from(q2)));
        float q3 = r2.hi / b.hi;
        return df_add(two_sum(q1, q2), df_from(q3));
    }

    inline df df_sqrt(df a) {
        if (a.hi <= 0.0f) return { 0.0f, 0.0f };
        float x = sqrt(a.hi);
        df xdf = df_from(x);
        df ax = df_div(a, xdf);
        df s = df_add(xdf, ax);
        return { 0.5f * s.hi, 0.5f * s.lo };
    }

    inline df df_hypot(df a, df b) {
        float ax = fabs(a.hi);
        float bx = fabs(b.hi);
        float m = max(ax, bx);
        if (m == 0.0f) return { 0.0f, 0.0f };
        df mdf = df_from(m);
        df sa = df_div(a, mdf);
        df sb = df_div(b, mdf);
        df r = df_sqrt(df_add(df_mul(sa, sa), df_mul(sb, sb)));
        return df_mul(mdf, r);
    }

    inline int df_cmp(df a, df b) {
        if (a.hi > b.hi) return 1;
        if (a.hi < b.hi) return -1;
        if (a.lo > b.lo) return 1;
        if (a.lo < b.lo) return -1;
        return 0;
    }

    struct SplitOut {
        df psiPlus;
        df psiMinus;
        df sp11;
        df sp22;
        df sp12;
        df sn11;
        df sn22;
        df sn12;
    };

    // splitKind: 0 = isotropic, 1 = cubic (no split), 2 = amor, 3 = miehe (trig-free spectral)
    inline SplitOut eval_film_split(
        df e11, df e22, df g12,
        uint splitKind,
        df lameLam, df shearG, df bulkK2D,
        device const df* cVoigt
    ) {
        SplitOut out;
        df cZero = { 0.0f, 0.0f };
        df cHalf = { 0.5f, 0.0f };
        df cOne  = { 1.0f, 0.0f };
        df cTwo  = { 2.0f, 0.0f };

        if (splitKind == 0u) {
            df l2g = df_add(lameLam, df_mul(cTwo, shearG));
            df s11 = df_add(df_mul(l2g, e11), df_mul(lameLam, e22));
            df s22 = df_add(df_mul(lameLam, e11), df_mul(l2g, e22));
            df s12 = df_mul(shearG, g12);
            df sDot = df_add(df_add(df_mul(s11, e11), df_mul(s22, e22)), df_mul(s12, g12));
            out.psiPlus = df_mul(cHalf, sDot);
            out.psiMinus = cZero;
            out.sp11 = s11; out.sp22 = s22; out.sp12 = s12;
            out.sn11 = cZero; out.sn22 = cZero; out.sn12 = cZero;
            return out;
        }

        if (splitKind == 1u) {
            df c00 = cVoigt[0], c01 = cVoigt[1], c02 = cVoigt[2];
            df c11 = cVoigt[3], c12 = cVoigt[4], c22 = cVoigt[5];
            df s11 = df_add(df_add(df_mul(c00, e11), df_mul(c01, e22)), df_mul(c02, g12));
            df s22 = df_add(df_add(df_mul(c01, e11), df_mul(c11, e22)), df_mul(c12, g12));
            df s12 = df_add(df_add(df_mul(c02, e11), df_mul(c12, e22)), df_mul(c22, g12));
            df sDot = df_add(df_add(df_mul(s11, e11), df_mul(s22, e22)), df_mul(s12, g12));
            out.psiPlus = df_mul(cHalf, sDot);
            out.psiMinus = cZero;
            out.sp11 = s11; out.sp22 = s22; out.sp12 = s12;
            out.sn11 = cZero; out.sn22 = cZero; out.sn12 = cZero;
            return out;
        }

        if (splitKind == 2u) {
            df tr = df_add(e11, e22);
            df diff = df_sub(e11, e22);
            df trPos = (tr.hi > 0.0f || (tr.hi == 0.0f && tr.lo > 0.0f)) ? tr : cZero;
            df trNeg = (tr.hi < 0.0f || (tr.hi == 0.0f && tr.lo < 0.0f)) ? tr : cZero;
            df halfK = df_mul(cHalf, bulkK2D);
            df halfG = df_mul(cHalf, shearG);
            out.psiPlus = df_add(df_mul(halfK, df_mul(trPos, trPos)),
                                 df_mul(halfG, df_add(df_mul(diff, diff), df_mul(g12, g12))));
            out.psiMinus = df_mul(halfK, df_mul(trNeg, trNeg));
            df kTrPos = df_mul(bulkK2D, trPos);
            df gDiff = df_mul(shearG, diff);
            out.sp11 = df_add(kTrPos, gDiff);
            out.sp22 = df_sub(kTrPos, gDiff);
            out.sp12 = df_mul(shearG, g12);
            df kTrNeg = df_mul(bulkK2D, trNeg);
            out.sn11 = kTrNeg;
            out.sn22 = kTrNeg;
            out.sn12 = cZero;
            return out;
        }

        // 3 = Miehe (2D reduced spectral, trig-free)
        df m  = df_mul(cHalf, df_add(e11, e22));
        df rx = df_mul(cHalf, df_sub(e11, e22));
        df ry = df_mul(cHalf, g12);
        df rad = df_hypot(rx, ry);
        df l1 = df_add(m, rad);
        df l2 = df_sub(m, rad);
        df tr = df_add(e11, e22);

        float tolRad = 1e-14f * max(1.0f, fabs(m.hi));
        df p10, p11, p12;
        if (rad.hi > tolRad) {
            df inv2r = df_div(cHalf, rad);
            p10 = df_add(cHalf, df_mul(rx, inv2r));
            p11 = df_sub(cHalf, df_mul(rx, inv2r));
            p12 = df_mul(ry, inv2r);
        } else {
            p10 = cOne; p11 = cZero; p12 = cZero;
        }
        df p20 = p11, p21 = p10, p22 = df_neg(p12);

        df trP = (tr.hi > 0.0f || (tr.hi == 0.0f && tr.lo > 0.0f)) ? tr : cZero;
        df trN = (tr.hi < 0.0f || (tr.hi == 0.0f && tr.lo < 0.0f)) ? tr : cZero;
        df e1P = (l1.hi > 0.0f || (l1.hi == 0.0f && l1.lo > 0.0f)) ? l1 : cZero;
        df e2P = (l2.hi > 0.0f || (l2.hi == 0.0f && l2.lo > 0.0f)) ? l2 : cZero;
        df e1N = (l1.hi < 0.0f || (l1.hi == 0.0f && l1.lo < 0.0f)) ? l1 : cZero;
        df e2N = (l2.hi < 0.0f || (l2.hi == 0.0f && l2.lo < 0.0f)) ? l2 : cZero;

        df halfLam = df_mul(cHalf, lameLam);
        df twoG = df_mul(cTwo, shearG);
        out.psiPlus = df_add(df_mul(halfLam, df_mul(trP, trP)),
                             df_mul(shearG, df_add(df_mul(e1P, e1P), df_mul(e2P, e2P))));
        out.psiMinus = df_add(df_mul(halfLam, df_mul(trN, trN)),
                              df_mul(shearG, df_add(df_mul(e1N, e1N), df_mul(e2N, e2N))));

        df lamTrP = df_mul(lameLam, trP);
        df lamTrN = df_mul(lameLam, trN);
        out.sp11 = df_add(lamTrP, df_mul(twoG, df_add(df_mul(e1P, p10), df_mul(e2P, p20))));
        out.sp22 = df_add(lamTrP, df_mul(twoG, df_add(df_mul(e1P, p11), df_mul(e2P, p21))));
        out.sp12 = df_mul(twoG, df_add(df_mul(e1P, p12), df_mul(e2P, p22)));
        out.sn11 = df_add(lamTrN, df_mul(twoG, df_add(df_mul(e1N, p10), df_mul(e2N, p20))));
        out.sn22 = df_add(lamTrN, df_mul(twoG, df_add(df_mul(e1N, p11), df_mul(e2N, p21))));
        out.sn12 = df_mul(twoG, df_add(df_mul(e1N, p12), df_mul(e2N, p22)));
        return out;
    }

    struct SubSlipOut {
        df energy;
        df t1;
        df t2;
    };

    inline SubSlipOut eval_substrate_point_df(
        df w1, df w2,
        df wp1, df wp2, df pOld,
        df kFound, df tauY, df hardH
    ) {
        SubSlipOut out;
        df cZero = { 0.0f, 0.0f };
        df cHalf = { 0.5f, 0.0f };

        df we1 = df_sub(w1, wp1);
        df we2 = df_sub(w2, wp2);
        df r = df_hypot(we1, we2);
        df qTr = df_mul(kFound, r);
        df yieldCur = df_add(tauY, df_mul(hardH, pOld));
        df fTr = df_sub(qTr, yieldCur);

        if (fTr.hi < 0.0f || (fTr.hi == 0.0f && fTr.lo <= 0.0f) || r.hi <= 1e-18f) {
            df weSq = df_add(df_mul(we1, we1), df_mul(we2, we2));
            df pSq = df_mul(pOld, pOld);
            out.energy = df_add(df_add(df_mul(df_mul(cHalf, kFound), weSq),
                                       df_mul(df_mul(cHalf, hardH), pSq)),
                                df_mul(tauY, pOld));
            out.t1 = df_mul(kFound, we1);
            out.t2 = df_mul(kFound, we2);
            return out;
        }

        df invR = df_div({ 1.0f, 0.0f }, r);
        df n1 = df_mul(we1, invR);
        df n2 = df_mul(we2, invR);
        df denom = df_add(kFound, hardH);
        df dp = df_div(fTr, denom);
        df pNew = df_add(pOld, dp);
        df rElRaw = df_sub(r, dp);
        df rEl = (rElRaw.hi > 0.0f || (rElRaw.hi == 0.0f && rElRaw.lo > 0.0f)) ? rElRaw : cZero;
        df tauMag = df_add(tauY, df_mul(hardH, pNew));
        out.energy = df_add(df_add(df_mul(df_mul(cHalf, kFound), df_mul(rEl, rEl)),
                                   df_mul(df_mul(cHalf, hardH), df_mul(pNew, pNew))),
                            df_mul(tauY, pNew));
        out.t1 = df_mul(tauMag, n1);
        out.t2 = df_mul(tauMag, n2);
        return out;
    }

    struct DamageGEval {
        df g;
        df dg;
    };

    struct DamageWEval {
        df w;
        df dw;
    };

    // gKind: 0=standardQuadratic, 1=bordenCubic, 2=wuPFCZM, 3=lorentzHuDolbow, 4=kklQuartic
    inline DamageGEval eval_damage_g(
        df a,
        uint gKind,
        df kRes,
        df p0, df p1, df p2, df p3,
        df g1At0, df g2At0, df g2At1
    ) {
        DamageGEval out;
        df cZero  = { 0.0f, 0.0f };
        df cHalf  = { 0.5f, 0.0f };
        df cOne   = { 1.0f, 0.0f };
        df cTwo   = { 2.0f, 0.0f };
        df cThree = { 3.0f, 0.0f };
        df cFour  = { 4.0f, 0.0f };

        df oma = df_sub(cOne, a);
        df oma2 = df_mul(oma, oma);

        if (gKind == 0u) {
            out.g = df_add(oma2, kRes);
            out.dg = df_mul({ -2.0f, 0.0f }, oma);
            return out;
        }
        // Convex C^1/C^2 extension outside [0, 1] for all non-quadratic laws (prevents unbounded AL-LBFGS below zero or > 1)
        if (df_cmp(a, cZero) < 0) {
            df d2Ext = (g2At0.hi > 0.0f) ? g2At0 : cZero;
            df a2 = df_mul(a, a);
            df val = df_add(cOne, df_add(df_mul(g1At0, a), df_mul(cHalf, df_mul(d2Ext, a2))));
            df dval = df_add(g1At0, df_mul(d2Ext, a));
            out.g = df_add(val, kRes);
            out.dg = dval;
            return out;
        }
        if (df_cmp(a, cOne) > 0) {
            df d2Ext = (g2At1.hi > 0.0f) ? g2At1 : cZero;
            df d = df_sub(a, cOne);
            df val = df_mul(cHalf, df_mul(d2Ext, df_mul(d, d)));
            df dval = df_mul(d2Ext, d);
            out.g = df_add(val, kRes);
            out.dg = dval;
            return out;
        }
        if (gKind == 1u) {
            // Borden cubic on [0, 1]: (s - 2)(1 - a)^3 + (3 - s)(1 - a)^2
            df c3 = df_sub(p0, cTwo);
            df c2 = df_sub(cThree, p0);
            df val = df_add(df_mul(c3, df_mul(oma2, oma)), df_mul(c2, oma2));
            df dval = df_neg(df_add(df_mul(df_mul(cThree, c3), oma2), df_mul(df_mul(cTwo, c2), oma)));
            out.g = df_add(val, kRes);
            out.dg = dval;
            return out;
        }
        if (gKind == 4u) {
            // KKL quartic on [0, 1]: (1 - a)^3 * (4 - 3*(1 - a))
            df val = df_mul(df_mul(oma2, oma), df_sub(cFour, df_mul(cThree, oma)));
            df dval = df_mul(df_mul({ -12.0f, 0.0f }, a), oma2);
            out.g = df_add(val, kRes);
            out.dg = dval;
            return out;
        }
        if (df_cmp(a, cZero) <= 0) {
            out.g = df_add(cOne, kRes);
            out.dg = g1At0;
            return out;
        }
        if (df_cmp(a, cOne) >= 0) {
            out.g = kRes;
            out.dg = cZero;
            return out;
        }
        if (gKind == 2u) {
            // Wu PF-CZM: num = (1 - a)^p (p = 2, 2.5, or 4), q = a1 * a * (1 + a2*a + a3*a^2)
            df num, dnum;
            float pApprox = p3.hi;
            if (fabs(pApprox - 2.0f) < 1e-3f) {
                num = oma2;
                dnum = df_mul({ -2.0f, 0.0f }, oma);
            } else if (fabs(pApprox - 4.0f) < 1e-3f) {
                num = df_mul(oma2, oma2);
                dnum = df_mul({ -4.0f, 0.0f }, df_mul(oma2, oma));
            } else {
                df sOma = df_sqrt(oma);
                num = df_mul(oma2, sOma);
                dnum = df_mul({ -2.5f, 0.0f }, df_mul(oma, sOma));
            }
            df a2v = df_mul(a, a);
            df poly = df_add(cOne, df_add(df_mul(p1, a), df_mul(p2, a2v)));
            df dpoly = df_add(p1, df_mul(cTwo, df_mul(p2, a)));
            df q = df_mul(p0, df_mul(a, poly));
            df dq = df_mul(p0, df_add(poly, df_mul(a, dpoly)));
            df den = df_add(num, q);
            df den2 = df_mul(den, den);
            out.g = df_add(df_div(num, den), kRes);
            out.dg = df_div(df_sub(df_mul(dnum, q), df_mul(num, dq)), den2);
            return out;
        }
        // gKind == 3u: Lorentz / Hu-Dolbow: num = (1 - a)^2, q = m * a * (1 + p*a)
        {
            df num = oma2;
            df dnum = df_mul({ -2.0f, 0.0f }, oma);
            df poly = df_add(cOne, df_mul(p1, a));
            df q = df_mul(p0, df_mul(a, poly));
            df dq = df_mul(p0, df_add(poly, df_mul(p1, a)));
            df den = df_add(num, q);
            df den2 = df_mul(den, den);
            out.g = df_add(df_div(num, den), kRes);
            out.dg = df_div(df_sub(df_mul(dnum, q), df_mul(num, dq)), den2);
            return out;
        }
    }

    // wKind: 0 = AT2 (a^2), 1 = AT1 (a), 2 = Wu (2a - a^2)
    inline DamageWEval eval_damage_w(df a, uint wKind) {
        DamageWEval out;
        df cOne = { 1.0f, 0.0f };
        df cTwo = { 2.0f, 0.0f };
        if (wKind == 1u) {
            out.w = a;
            out.dw = cOne;
        } else if (wKind == 2u) {
            df a2 = df_mul(a, a);
            out.w = df_sub(df_mul(cTwo, a), a2);
            out.dw = df_mul(cTwo, df_sub(cOne, a));
        } else {
            out.w = df_mul(a, a);
            out.dw = df_mul(cTwo, a);
        }
        return out;
    }

    struct Params3D {
        uint nElems;
        uint nNodes;
        uint nFree;
        uint splitKind;      // 0: isotropic, 1: cubic, 2: amor, 3: miehe
        uint gKind;          // 0: stdQuad, 1: borden, 2: wu, 3: lorentz, 4: kkl
        uint polyActive;     // 0: uniform grain 0, 1: elemGrain lookup
        uint nlSub;          // 0: linear (or none), 1: nonlinear Huber/J2 slip
        uint hasSubHist;     // 0: none/zero, 1: read pHist
        uint hasCustomLift;  // 0: e0, 1: liftGPs
        uint hasDeltaU0;     // 0: zero, 1: duGPs
        uint wKind;          // 0: AT2, 1: AT1, 2: Wu (2a-a^2)
        uint nodesPerElem;   // 4: Q1 quad, 3: P1 triangle
        uint gpPerElem;      // 4: Q1 2x2 Gauss, 3: P1 Dunavant-3
        uint _pad1;

        df mu;
        df lameLam;
        df shearG;
        df bulkK2D;
        df kRes;
        df invCwEll;
        df ellOverCw;
        df kFound;
        df tauY;
        df hardH;
        df e0_11;
        df e0_22;
        df e0_g12;
        df dmgP0;
        df dmgP1;
        df dmgP2;
        df dmgP3;
        df dmgG1At0;
        df dmgG2At0;
        df dmgG2At1;
    };

    kernel void pf3d_elem_pass(
        device const int4* nodes [[buffer(0)]],
        device const int4* dofs [[buffer(1)]],        // (u1DOF, u2DOF, alphaDOF, unused) per node
        device const df* gpData [[buffer(2)]],        // 13 df per GP: wt, N(4), dNdx(4), dNdy(4)
        device const df* gcElem [[buffer(3)]],        // 1 df per elem
        device const uint* elemGrain [[buffer(4)]],   // 1 uint per elem
        device const df* grainVoigts [[buffer(5)]],   // 6 df per grain
        device const float* zHi [[buffer(6)]],
        device const float* zLo [[buffer(7)]],
        device const df* liftGPs [[buffer(8)]],       // 3 df per GP (optional dummy len >= 1)
        device const df* duGPs [[buffer(9)]],         // 2 df per GP (optional dummy len >= 1)
        device const float* histHi [[buffer(10)]],    // 3 * nGP SoA: wp1, wp2, p
        device const float* histLo [[buffer(11)]],
        device df* elemForces [[buffer(12)]],         // 12 df per elem: 4 corners * (u1, u2, a)
        device df* elemScalars [[buffer(13)]],        // 4 df per elem: eEl, eFr, eSub, sMac
        constant Params3D& P [[buffer(14)]],
        uint ei [[thread_position_in_grid]]
    ) {
        if (ei >= P.nElems) return;
        int4 nds = nodes[ei];
        int n[4] = { nds.x, nds.y, nds.z, nds.w };
        df u1[4], u2[4], aN[4];
        df f1[4], f2[4], fa[4];
        int npe = int(P.nodesPerElem);
        for (int i = 0; i < 4; ++i) {
            if (i < npe && n[i] >= 0) {
                int4 d = dofs[n[i]];
                u1[i] = (d.x >= 0) ? df_make(zHi[d.x], zLo[d.x]) : df{ 0.0f, 0.0f };
                u2[i] = (d.y >= 0) ? df_make(zHi[d.y], zLo[d.y]) : df{ 0.0f, 0.0f };
                aN[i] = (d.z >= 0) ? df_make(zHi[d.z], zLo[d.z]) : df{ 0.0f, 0.0f };
            } else {
                u1[i] = { 0.0f, 0.0f }; u2[i] = { 0.0f, 0.0f }; aN[i] = { 0.0f, 0.0f };
            }
            f1[i] = { 0.0f, 0.0f }; f2[i] = { 0.0f, 0.0f }; fa[i] = { 0.0f, 0.0f };
        }

        df gcE = gcElem[ei];
        uint gId = (P.polyActive != 0u) ? elemGrain[ei] : 0u;
        device const df* cVoigt = grainVoigts + gId * 6u;

        df eEl = { 0.0f, 0.0f }, eFr = { 0.0f, 0.0f }, eSub = { 0.0f, 0.0f }, sMac = { 0.0f, 0.0f };
        df cOne = { 1.0f, 0.0f }, cHalf = { 0.5f, 0.0f };
        uint nGP = P.nElems * P.gpPerElem;
        uint gpBase = ei * P.gpPerElem;

        for (uint g = 0u; g < P.gpPerElem; ++g) {
            uint flatGP = gpBase + g;
            uint off = flatGP * 13u;
            df wt = gpData[off + 0u];
            df N[4], dNx[4], dNy[4];
            for (int i = 0; i < 4; ++i) {
                N[i]   = gpData[off + 1u + uint(i)];
                dNx[i] = gpData[off + 5u + uint(i)];
                dNy[i] = gpData[off + 9u + uint(i)];
            }

            df w1v={0,0}, w2v={0,0}, w1x={0,0}, w1y={0,0}, w2x={0,0}, w2y={0,0}, av={0,0}, ax={0,0}, ay={0,0};
            for (int i = 0; i < 4; ++i) {
                w1v = df_add(w1v, df_mul(N[i], u1[i]));
                w2v = df_add(w2v, df_mul(N[i], u2[i]));
                w1x = df_add(w1x, df_mul(dNx[i], u1[i]));
                w1y = df_add(w1y, df_mul(dNy[i], u1[i]));
                w2x = df_add(w2x, df_mul(dNx[i], u2[i]));
                w2y = df_add(w2y, df_mul(dNy[i], u2[i]));
                av  = df_add(av,  df_mul(N[i], aN[i]));
                ax  = df_add(ax,  df_mul(dNx[i], aN[i]));
                ay  = df_add(ay,  df_mul(dNy[i], aN[i]));
            }

            df b0 = (P.hasCustomLift != 0u) ? liftGPs[flatGP * 3u + 0u] : P.e0_11;
            df b1 = (P.hasCustomLift != 0u) ? liftGPs[flatGP * 3u + 1u] : P.e0_22;
            df b2 = (P.hasCustomLift != 0u) ? liftGPs[flatGP * 3u + 2u] : P.e0_g12;

            df e11 = df_add(df_mul(P.mu, b0), w1x);
            df e22 = df_add(df_mul(P.mu, b1), w2y);
            df g12 = df_add(df_mul(P.mu, b2), df_add(w1y, w2x));

            SplitOut ev = eval_film_split(e11, e22, g12, P.splitKind, P.lameLam, P.shearG, P.bulkK2D, cVoigt);
            DamageGEval gEv = eval_damage_g(av, P.gKind, P.kRes, P.dmgP0, P.dmgP1, P.dmgP2, P.dmgP3, P.dmgG1At0, P.dmgG2At0, P.dmgG2At1);
            DamageWEval wEv = eval_damage_w(av, P.wKind);
            df gDeg = gEv.g;
            df dgDeg = gEv.dg;

            df sig11 = df_add(df_mul(gDeg, ev.sp11), ev.sn11);
            df sig22 = df_add(df_mul(gDeg, ev.sp22), ev.sn22);
            df sig12 = df_add(df_mul(gDeg, ev.sp12), ev.sn12);

            eEl = df_add(eEl, df_mul(wt, df_add(df_mul(gDeg, ev.psiPlus), ev.psiMinus)));
            df gradSq = df_add(df_mul(ax, ax), df_mul(ay, ay));
            df geomDens = df_add(df_mul(P.invCwEll, wEv.w), df_mul(P.ellOverCw, gradSq));
            eFr = df_add(eFr, df_mul(wt, df_mul(gcE, geomDens)));

            df subT1 = { 0.0f, 0.0f }, subT2 = { 0.0f, 0.0f };
            if (P.nlSub != 0u) {
                df du0x = (P.hasDeltaU0 != 0u) ? duGPs[flatGP * 2u + 0u] : df{ 0.0f, 0.0f };
                df du0y = (P.hasDeltaU0 != 0u) ? duGPs[flatGP * 2u + 1u] : df{ 0.0f, 0.0f };
                df wp1 = (P.hasSubHist != 0u) ? df_make(histHi[flatGP], histLo[flatGP]) : df{ 0.0f, 0.0f };
                df wp2 = (P.hasSubHist != 0u) ? df_make(histHi[nGP + flatGP], histLo[nGP + flatGP]) : df{ 0.0f, 0.0f };
                df pOld = (P.hasSubHist != 0u) ? df_make(histHi[2u * nGP + flatGP], histLo[2u * nGP + flatGP]) : df{ 0.0f, 0.0f };
                SubSlipOut sr = eval_substrate_point_df(
                    df_add(w1v, df_mul(P.mu, du0x)),
                    df_add(w2v, df_mul(P.mu, du0y)),
                    wp1, wp2, pOld, P.kFound, P.tauY, P.hardH
                );
                eSub = df_add(eSub, df_mul(wt, sr.energy));
                subT1 = sr.t1; subT2 = sr.t2;
                if (P.hasDeltaU0 != 0u) {
                    sMac = df_add(sMac, df_mul(wt, df_add(df_mul(subT1, du0x), df_mul(subT2, du0y))));
                }
            } else if (P.kFound.hi > 0.0f) {
                df wSq = df_add(df_mul(w1v, w1v), df_mul(w2v, w2v));
                eSub = df_add(eSub, df_mul(wt, df_mul(df_mul(cHalf, P.kFound), wSq)));
            }

            df sigBase = df_add(df_add(df_mul(sig11, b0), df_mul(sig22, b1)), df_mul(sig12, b2));
            sMac = df_add(sMac, df_mul(wt, sigBase));

            df dPsiDa = df_add(df_mul(dgDeg, ev.psiPlus), df_mul(df_mul(gcE, P.invCwEll), wEv.dw));
            for (int i = 0; i < 4; ++i) {
                df c1 = df_add(df_mul(sig11, dNx[i]), df_mul(sig12, dNy[i]));
                df c2 = df_add(df_mul(sig22, dNy[i]), df_mul(sig12, dNx[i]));
                if (P.nlSub != 0u) {
                    c1 = df_add(c1, df_mul(subT1, N[i]));
                    c2 = df_add(c2, df_mul(subT2, N[i]));
                }
                df ca = df_mul(dPsiDa, N[i]);
                f1[i] = df_add(f1[i], df_mul(wt, c1));
                f2[i] = df_add(f2[i], df_mul(wt, c2));
                fa[i] = df_add(fa[i], df_mul(wt, ca));
            }
        }

        uint outBase = ei * 12u;
        for (int i = 0; i < 4; ++i) {
            elemForces[outBase + uint(i) * 3u + 0u] = f1[i];
            elemForces[outBase + uint(i) * 3u + 1u] = f2[i];
            elemForces[outBase + uint(i) * 3u + 2u] = fa[i];
        }
        uint sBase = ei * 4u;
        elemScalars[sBase + 0u] = eEl;
        elemScalars[sBase + 1u] = eFr;
        elemScalars[sBase + 2u] = eSub;
        elemScalars[sBase + 3u] = sMac;
    }

    kernel void pf3d_gather_pass(
        device const uint* rowPtr [[buffer(0)]],
        device const uint* incSlot [[buffer(1)]],
        device const int4* dofs [[buffer(2)]],
        device const df* elemForces [[buffer(3)]],
        device float* gradHi [[buffer(4)]],
        device float* gradLo [[buffer(5)]],
        constant uint& nNodes [[buffer(6)]],
        uint nd [[thread_position_in_grid]]
    ) {
        if (nd >= nNodes) return;
        uint s = rowPtr[nd];
        uint e = rowPtr[nd + 1u];
        df g0 = { 0.0f, 0.0f }, g1 = { 0.0f, 0.0f }, g2 = { 0.0f, 0.0f };
        for (uint k = s; k < e; ++k) {
            uint off = incSlot[k] * 3u;
            g0 = df_add(g0, elemForces[off + 0u]);
            g1 = df_add(g1, elemForces[off + 1u]);
            g2 = df_add(g2, elemForces[off + 2u]);
        }
        int4 d = dofs[nd];
        if (d.x >= 0) { gradHi[d.x] = g0.hi; gradLo[d.x] = g0.lo; }
        if (d.y >= 0) { gradHi[d.y] = g1.hi; gradLo[d.y] = g1.lo; }
        if (d.z >= 0) { gradHi[d.z] = g2.hi; gradLo[d.z] = g2.lo; }
    }

    kernel void pf3d_reduce_scalars(
        device const df* elemScalars [[buffer(0)]], // 4 df per elem
        device df* groupPartials [[buffer(1)]],     // 4 df per threadgroup
        constant uint& nElems [[buffer(2)]],
        uint tid [[thread_position_in_threadgroup]],
        uint gid [[threadgroup_position_in_grid]],
        uint nGroups [[threadgroups_per_grid]],
        uint tgSize [[threads_per_threadgroup]]
    ) {
        threadgroup df shared0[256];
        threadgroup df shared1[256];
        threadgroup df shared2[256];
        threadgroup df shared3[256];

        df s0 = {0,0}, s1 = {0,0}, s2 = {0,0}, s3 = {0,0};
        uint totalStride = nGroups * tgSize;
        for (uint idx = gid * tgSize + tid; idx < nElems; idx += totalStride) {
            uint b = idx * 4u;
            s0 = df_add(s0, elemScalars[b + 0u]);
            s1 = df_add(s1, elemScalars[b + 1u]);
            s2 = df_add(s2, elemScalars[b + 2u]);
            s3 = df_add(s3, elemScalars[b + 3u]);
        }
        shared0[tid] = s0; shared1[tid] = s1; shared2[tid] = s2; shared3[tid] = s3;
        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint stride = tgSize >> 1; stride > 0u; stride >>= 1) {
            if (tid < stride) {
                shared0[tid] = df_add(shared0[tid], shared0[tid + stride]);
                shared1[tid] = df_add(shared1[tid], shared1[tid + stride]);
                shared2[tid] = df_add(shared2[tid], shared2[tid + stride]);
                shared3[tid] = df_add(shared3[tid], shared3[tid + stride]);
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }
        if (tid == 0u) {
            uint ob = gid * 4u;
            groupPartials[ob + 0u] = shared0[0];
            groupPartials[ob + 1u] = shared1[0];
            groupPartials[ob + 2u] = shared2[0];
            groupPartials[ob + 3u] = shared3[0];
        }
    }

    // MARK: - 5-DOF Coupled Bilayer Kernels

    struct SubJ2Out {
        df energy;
        df sig11;
        df sig22;
        df sig12;
    };

    // subLawMode: 0 = linearElastic (planeStrain or planeStress), 1 = J2 planeStrain, 2 = J2 planeStress
    inline SubJ2Out eval_j2_substrate_df(
        df e11, df e22, df g12,
        df ep11Old, df ep22Old, df gp12Old, df pOld,
        uint subLawMode,
        df subE, df subNu, df subMu, df subLam, df subK3D, df subYield, df subHard,
        df elC00, df elC01, df elC22
    ) {
        SubJ2Out out;
        df cZero = { 0.0f, 0.0f };
        df cHalf = { 0.5f, 0.0f };
        df cOne  = { 1.0f, 0.0f };
        df cTwo  = { 2.0f, 0.0f };
        df cThree = { 3.0f, 0.0f };

        if (subLawMode == 0u) {
            df s11 = df_add(df_mul(elC00, e11), df_mul(elC01, e22));
            df s22 = df_add(df_mul(elC01, e11), df_mul(elC00, e22));
            df s12 = df_mul(elC22, g12);
            out.energy = df_mul(cHalf, df_add(df_add(df_mul(s11, e11), df_mul(s22, e22)), df_mul(s12, g12)));
            out.sig11 = s11; out.sig22 = s22; out.sig12 = s12;
            return out;
        }

        df ee11 = df_sub(e11, ep11Old);
        df ee22 = df_sub(e22, ep22Old);
        df ge12 = df_sub(g12, gp12Old);
        df yieldCur = df_add(subYield, df_mul(subHard, pOld));

        if (subLawMode == 1u) {
            // Plane strain radial return
            df ee33 = df_add(ep11Old, ep22Old);
            df trE = df_add(e11, e22);
            df third = df_div(cOne, cThree);
            df thirdTr = df_mul(trE, third);
            df ph = df_mul(subK3D, trE);
            df twoMu = df_mul(cTwo, subMu);

            df s11 = df_mul(twoMu, df_sub(ee11, thirdTr));
            df s22 = df_mul(twoMu, df_sub(ee22, thirdTr));
            df s33 = df_mul(twoMu, df_sub(ee33, thirdTr));
            df s12 = df_mul(subMu, ge12);

            float sScale = max(max(fabs(s11.hi), fabs(s22.hi)), max(fabs(s33.hi), fabs(s12.hi)));
            df qTr = cZero;
            if (sScale > 0.0f) {
                df sDF = df_from(sScale);
                df u1 = df_div(s11, sDF), u2 = df_div(s22, sDF), u3 = df_div(s33, sDF), u12 = df_div(s12, sDF);
                df sumSq = df_add(df_add(df_mul(u1, u1), df_mul(u2, u2)),
                                  df_add(df_mul(u3, u3), df_mul(cTwo, df_mul(u12, u12))));
                qTr = df_mul(sDF, df_sqrt(df_mul({ 1.5f, 0.0f }, sumSq)));
            }
            df fTr = df_sub(qTr, yieldCur);

            if (fTr.hi < 0.0f || (fTr.hi == 0.0f && fTr.lo <= 0.0f) || qTr.hi <= 1e-18f) {
                df eEl = df_add(df_mul(df_mul(cHalf, subK3D), df_mul(trE, trE)),
                                df_div(df_mul(qTr, qTr), df_mul({ 6.0f, 0.0f }, subMu)));
                out.energy = df_add(eEl, df_add(df_mul(df_mul(cHalf, subHard), df_mul(pOld, pOld)),
                                                df_mul(subYield, pOld)));
                out.sig11 = df_add(s11, ph);
                out.sig22 = df_add(s22, ph);
                out.sig12 = s12;
                return out;
            }

            df threeMu = df_mul(cThree, subMu);
            df dp = df_div(fTr, df_add(threeMu, subHard));
            df pNew = df_add(pOld, dp);
            df q = df_add(subYield, df_mul(subHard, pNew));
            df beta = df_div(q, qTr);
            df eEl = df_add(df_mul(df_mul(cHalf, subK3D), df_mul(trE, trE)),
                            df_div(df_mul(q, q), df_mul({ 6.0f, 0.0f }, subMu)));
            out.energy = df_add(eEl, df_add(df_mul(df_mul(cHalf, subHard), df_mul(pNew, pNew)),
                                            df_mul(subYield, pNew)));
            out.sig11 = df_add(df_mul(beta, s11), ph);
            out.sig22 = df_add(df_mul(beta, s22), ph);
            out.sig12 = df_mul(beta, s12);
            return out;
        }

        // Plane stress Simo-Taylor 1D return mapping in normalized qHat = q / qTr
        df hPlus0 = df_div(subE, df_mul(cTwo, df_sub(cOne, subNu)));
        df sigPlusTr  = df_mul(hPlus0, df_add(ee11, ee22));
        df sigMinusTr = df_mul(subMu, df_sub(ee11, ee22));
        df sig12Tr    = df_mul(subMu, ge12);

        float sScale = max(fabs(sigPlusTr.hi), max(fabs(sigMinusTr.hi), fabs(sig12Tr.hi)));
        df qTr = cZero;
        df aHat = cZero, bHat = cZero;
        if (sScale > 0.0f) {
            df sDF = df_from(sScale);
            df uP = df_div(sigPlusTr, sDF);
            df uM = df_div(sigMinusTr, sDF);
            df u12 = df_div(sig12Tr, sDF);
            df aS = df_mul(uP, uP);
            df bS = df_mul(cThree, df_add(df_mul(uM, uM), df_mul(u12, u12)));
            df abS = df_add(aS, bS);
            df qS = df_sqrt(abS);
            qTr = df_mul(sDF, qS);
            if (abS.hi > 0.0f) {
                aHat = df_div(aS, abS);
                bHat = df_div(bS, abS);
            }
        }
        df fTr = df_sub(qTr, yieldCur);

        if (fTr.hi < 0.0f || (fTr.hi == 0.0f && fTr.lo <= 0.0f) || qTr.hi <= 1e-18f) {
            df s11 = df_add(sigPlusTr, sigMinusTr);
            df s22 = df_sub(sigPlusTr, sigMinusTr);
            df psiEl = df_mul(cHalf, df_add(df_add(df_mul(s11, ee11), df_mul(s22, ee22)), df_mul(sig12Tr, ge12)));
            out.energy = df_add(psiEl, df_add(df_mul(df_mul(cHalf, subHard), df_mul(pOld, pOld)),
                                              df_mul(subYield, pOld)));
            out.sig11 = s11; out.sig22 = s22; out.sig12 = sig12Tr;
            return out;
        }

        df invQTr = df_div(cOne, qTr);
        df yieldHat = df_mul(yieldCur, invQTr);
        df a1 = df_div(subE, df_mul(cThree, df_sub(cOne, subNu)));
        df a2 = df_mul(cTwo, subMu);
        df twoThirdsH = df_div(df_mul(cTwo, subHard), cThree);

        // Eval helper for normalized residual g(dg) = qHat(dg)*(1 - 2/3*H*dg) - yieldHat
        df dgLo = cZero;
        df minA = (df_cmp(a1, a2) < 0) ? a1 : a2;
        df minAY = df_mul(minA, yieldHat);
        df minAYSafe = (minAY.hi > 1e-18f) ? minAY : df{ 1e-18f, 0.0f };
        df dgHi = df_div(df_sub(cOne, yieldHat), minAYSafe);
        if (twoThirdsH.hi > 1e-30f) {
            df cap = df_div(cOne, twoThirdsH);
            if (df_cmp(dgHi, cap) > 0) dgHi = cap;
        }

        // Expand bracket if g(dgHi) > 0
        for (int bStep = 0; bStep < 40; ++bStep) {
            df d1 = df_add(cOne, df_mul(a1, dgHi));
            df d2 = df_add(cOne, df_mul(a2, dgHi));
            df q2 = df_add(df_div(aHat, df_mul(d1, d1)), df_div(bHat, df_mul(d2, d2)));
            df qH = df_sqrt(q2);
            df gHiVal = df_sub(df_mul(qH, df_sub(cOne, df_mul(twoThirdsH, dgHi))), yieldHat);
            if (gHiVal.hi <= 0.0f) break;
            dgHi = df_mul(cTwo, dgHi);
            if (twoThirdsH.hi > 1e-30f) {
                df cap = df_div(cOne, twoThirdsH);
                if (df_cmp(dgHi, cap) >= 0) { dgHi = cap; break; }
            }
        }

        df initDen = df_add(df_mul(df_mul(cThree, subMu), yieldCur), df_mul(subHard, qTr));
        df initDenSafe = (initDen.hi > 1e-18f) ? initDen : df{ 1e-18f, 0.0f };
        df dg = df_div(fTr, initDenSafe);
        if (df_cmp(dg, dgHi) > 0) dg = dgHi;
        if (df_cmp(dg, dgLo) <= 0 || df_cmp(dg, dgHi) >= 0) dg = df_mul(cHalf, df_add(dgLo, dgHi));

        df resD1 = cOne, resD2 = cOne, resQHat = cOne;
        float tolG = 1e-14f * max(1e-30f, yieldHat.hi);

        for (int it = 0; it < 24; ++it) {
            df d1 = df_add(cOne, df_mul(a1, dg));
            df d2 = df_add(cOne, df_mul(a2, dg));
            df d1_2 = df_mul(d1, d1), d2_2 = df_mul(d2, d2);
            df q2 = df_add(df_div(aHat, d1_2), df_div(bHat, d2_2));
            df qH = df_sqrt(q2);
            df factor = df_sub(cOne, df_mul(twoThirdsH, dg));
            df gVal = df_sub(df_mul(qH, factor), yieldHat);
            resD1 = d1; resD2 = d2; resQHat = qH;
            if (fabs(gVal.hi) <= tolG || it == 23) break;

            if (gVal.hi > 0.0f || (gVal.hi == 0.0f && gVal.lo > 0.0f)) {
                dgLo = dg;
            } else {
                dgHi = dg;
            }

            df t1 = df_div(df_mul(df_mul(cTwo, a1), aHat), df_mul(d1_2, d1));
            df t2 = df_div(df_mul(df_mul(cTwo, a2), bHat), df_mul(d2_2, d2));
            df dq = (qH.hi > 0.0f) ? df_div(df_neg(df_mul(cHalf, df_add(t1, t2))), qH) : cZero;
            df gpVal = df_sub(df_mul(dq, factor), df_mul(twoThirdsH, qH));

            df dgNext;
            if (fabs(gpVal.hi) > 1e-30f) {
                dgNext = df_sub(dg, df_div(gVal, gpVal));
            } else {
                dgNext = df_mul(cHalf, df_add(dgLo, dgHi));
            }
            if (!(df_cmp(dgNext, dgLo) > 0 && df_cmp(dgNext, dgHi) < 0) || !isfinite(dgNext.hi)) {
                dgNext = df_mul(cHalf, df_add(dgLo, dgHi));
            }
            dg = dgNext;
        }

        df q = df_mul(qTr, resQHat);
        df sigPlus  = df_div(sigPlusTr, resD1);
        df sigMinus = df_div(sigMinusTr, resD2);
        df sig12    = df_div(sig12Tr, resD2);
        df sig11    = df_add(sigPlus, sigMinus);
        df sig22    = df_sub(sigPlus, sigMinus);

        df dp = df_mul(df_div(cTwo, cThree), df_mul(dg, q));
        df pNew = df_add(pOld, dp);

        df numPsi = df_add(
            df_sub(df_add(df_mul(sig11, sig11), df_mul(sig22, sig22)),
                   df_mul(cTwo, df_mul(subNu, df_mul(sig11, sig22)))),
            df_mul(df_mul(cTwo, df_add(cOne, subNu)), df_mul(sig12, sig12))
        );
        df psiEl = df_div(numPsi, df_mul(cTwo, subE));
        out.energy = df_add(psiEl, df_add(df_mul(df_mul(cHalf, subHard), df_mul(pNew, pNew)),
                                          df_mul(subYield, pNew)));
        out.sig11 = sig11;
        out.sig22 = sig22;
        out.sig12 = sig12;
        return out;
    }

    struct Params5D {
        uint nElems;
        uint nFilmNodes;
        uint nSubNodes;
        uint nFilmDOFs;
        uint splitKind;      // 0: isotropic, 1: cubic, 2: amor, 3: miehe
        uint gKind;          // 0: stdQuad, 1: borden, 2: wu, 3: lorentz, 4: kkl
        uint polyActive;     // 0: uniform grain 0, 1: elemGrain lookup
        uint intPlastic;     // 0: linearElastic interface, 1: huber/elastoplastic
        uint hasIntHist;     // 0: none/zero, 1: read intHist
        uint subLawMode;     // 0: linearElastic, 1: J2 planeStrain, 2: J2 planeStress
        uint hasSubHist;     // 0: none/zero, 1: read subHist
        uint hasFilmLift;    // 0: e0, 1: filmLiftGPs
        uint hasSubLift;     // 0: e0, 1: subLiftGPs
        uint hasDeltaU0;     // 0: zero, 1: duGPs
        uint wKind;          // 0: AT2, 1: AT1, 2: Wu (2a-a^2)
        uint nodesPerElem;   // 4: Q1 quad, 3: P1 triangle
        uint gpPerElem;      // 4: Q1 2x2 Gauss, 3: P1 Dunavant-3
        uint _pad1;

        df mu;
        df lameLam;
        df shearG;
        df bulkK2D;
        df kRes;
        df invCwEll;
        df ellOverCw;
        df kInt;
        df intTauY;
        df intHardH;
        df etaEff;
        df areaRatio;
        df subE;
        df subNu;
        df subMu;
        df subLam;
        df subK3D;
        df subYield;
        df subHard;
        df subElC00;
        df subElC01;
        df subElC22;
        df e0_11;
        df e0_22;
        df e0_g12;
        df dmgP0;
        df dmgP1;
        df dmgP2;
        df dmgP3;
        df dmgG1At0;
        df dmgG2At0;
        df dmgG2At1;
    };

    kernel void pf5d_elem_pass(
        device const int4* filmNodes [[buffer(0)]],
        device const int4* filmDOFs [[buffer(1)]],      // (u1, u2, alpha, unused)
        device const int4* subNodes [[buffer(2)]],
        device const int4* subDOFs [[buffer(3)]],       // (u1Sub, u2Sub, unused, unused) offset by nFilmDOFs
        device const df* filmGP [[buffer(4)]],          // 13 df per GP
        device const df* subGP [[buffer(5)]],           // 13 df per GP
        device const df* gcElem [[buffer(6)]],
        device const uint* elemGrain [[buffer(7)]],
        device const df* grainVoigts [[buffer(8)]],
        device const float* zHi [[buffer(9)]],
        device const float* zLo [[buffer(10)]],
        device const df* filmLiftGPs [[buffer(11)]],
        device const df* subLiftGPs [[buffer(12)]],
        device const df* duGPs [[buffer(13)]],
        device const float* intHistHi [[buffer(14)]],   // 3 * nGP SoA
        device const float* intHistLo [[buffer(15)]],
        device const float* subHistHi [[buffer(16)]],   // 4 * nGP SoA
        device const float* subHistLo [[buffer(17)]],
        device df* elemFilmForces [[buffer(18)]],       // 12 df per elem: 4 * (wf1, wf2, a)
        device df* elemSubForces [[buffer(19)]],        // 8 df per elem: 4 * (ws1, ws2)
        device df* elemScalars [[buffer(20)]],          // 6 df per elem: eElF, eFr, eInt, eSub, sFilm, sSub
        constant Params5D& P [[buffer(21)]],
        uint ei [[thread_position_in_grid]]
    ) {
        if (ei >= P.nElems) return;
        int4 fN = filmNodes[ei];
        int4 sN = subNodes[ei];
        int fn[4] = { fN.x, fN.y, fN.z, fN.w };
        int sn[4] = { sN.x, sN.y, sN.z, sN.w };

        df wf1[4], wf2[4], aN[4], ws1[4], ws2[4];
        df f_wf1[4], f_wf2[4], f_a[4], f_ws1[4], f_ws2[4];
        int npe = int(P.nodesPerElem);
        for (int i = 0; i < 4; ++i) {
            if (i < npe && fn[i] >= 0) {
                int4 fd = filmDOFs[fn[i]];
                wf1[i] = (fd.x >= 0) ? df_make(zHi[fd.x], zLo[fd.x]) : df{ 0.0f, 0.0f };
                wf2[i] = (fd.y >= 0) ? df_make(zHi[fd.y], zLo[fd.y]) : df{ 0.0f, 0.0f };
                aN[i]  = (fd.z >= 0) ? df_make(zHi[fd.z], zLo[fd.z]) : df{ 0.0f, 0.0f };
            } else {
                wf1[i] = {0,0}; wf2[i] = {0,0}; aN[i] = {0,0};
            }
            if (i < npe && sn[i] >= 0) {
                int4 sd = subDOFs[sn[i]];
                int sIdx1 = (sd.x >= 0) ? (int(P.nFilmDOFs) + sd.x) : -1;
                int sIdx2 = (sd.y >= 0) ? (int(P.nFilmDOFs) + sd.y) : -1;
                ws1[i] = (sIdx1 >= 0) ? df_make(zHi[sIdx1], zLo[sIdx1]) : df{ 0.0f, 0.0f };
                ws2[i] = (sIdx2 >= 0) ? df_make(zHi[sIdx2], zLo[sIdx2]) : df{ 0.0f, 0.0f };
            } else {
                ws1[i] = {0,0}; ws2[i] = {0,0};
            }
            f_wf1[i] = {0,0}; f_wf2[i] = {0,0}; f_a[i] = {0,0}; f_ws1[i] = {0,0}; f_ws2[i] = {0,0};
        }

        df gcE = gcElem[ei];
        uint gId = (P.polyActive != 0u) ? elemGrain[ei] : 0u;
        device const df* cVoigt = grainVoigts + gId * 6u;

        df eElF={0,0}, eFr={0,0}, eInt={0,0}, eSub={0,0}, sFilm={0,0}, sSub={0,0};
        df cOne = { 1.0f, 0.0f }, cHalf = { 0.5f, 0.0f };
        uint nGP = P.nElems * P.gpPerElem;
        uint gpBase = ei * P.gpPerElem;

        for (uint g = 0u; g < P.gpPerElem; ++g) {
            uint flatGP = gpBase + g;
            uint off = flatGP * 13u;

            df fWt = filmGP[off + 0u];
            df sWt = subGP[off + 0u];
            df fN_[4], fNx[4], fNy[4];
            df sN_[4], sNx[4], sNy[4];
            for (int i = 0; i < 4; ++i) {
                fN_[i] = filmGP[off + 1u + uint(i)];
                fNx[i] = filmGP[off + 5u + uint(i)];
                fNy[i] = filmGP[off + 9u + uint(i)];
                sN_[i] = subGP[off + 1u + uint(i)];
                sNx[i] = subGP[off + 5u + uint(i)];
                sNy[i] = subGP[off + 9u + uint(i)];
            }

            df wf1v={0,0}, wf2v={0,0}, wf1x={0,0}, wf1y={0,0}, wf2x={0,0}, wf2y={0,0};
            df av={0,0}, ax={0,0}, ay={0,0};
            df ws1v={0,0}, ws2v={0,0}, ws1x={0,0}, ws1y={0,0}, ws2x={0,0}, ws2y={0,0};
            for (int i = 0; i < 4; ++i) {
                wf1v = df_add(wf1v, df_mul(fN_[i], wf1[i]));
                wf2v = df_add(wf2v, df_mul(fN_[i], wf2[i]));
                wf1x = df_add(wf1x, df_mul(fNx[i], wf1[i]));
                wf1y = df_add(wf1y, df_mul(fNy[i], wf1[i]));
                wf2x = df_add(wf2x, df_mul(fNx[i], wf2[i]));
                wf2y = df_add(wf2y, df_mul(fNy[i], wf2[i]));
                av   = df_add(av,   df_mul(fN_[i], aN[i]));
                ax   = df_add(ax,   df_mul(fNx[i], aN[i]));
                ay   = df_add(ay,   df_mul(fNy[i], aN[i]));

                ws1v = df_add(ws1v, df_mul(sN_[i], ws1[i]));
                ws2v = df_add(ws2v, df_mul(sN_[i], ws2[i]));
                ws1x = df_add(ws1x, df_mul(sNx[i], ws1[i]));
                ws1y = df_add(ws1y, df_mul(sNy[i], ws1[i]));
                ws2x = df_add(ws2x, df_mul(sNx[i], ws2[i]));
                ws2y = df_add(ws2y, df_mul(sNy[i], ws2[i]));
            }

            df bf0 = (P.hasFilmLift != 0u) ? filmLiftGPs[flatGP * 3u + 0u] : P.e0_11;
            df bf1 = (P.hasFilmLift != 0u) ? filmLiftGPs[flatGP * 3u + 1u] : P.e0_22;
            df bf2 = (P.hasFilmLift != 0u) ? filmLiftGPs[flatGP * 3u + 2u] : P.e0_g12;

            df e11F = df_add(df_mul(P.mu, bf0), wf1x);
            df e22F = df_add(df_mul(P.mu, bf1), wf2y);
            df g12F = df_add(df_mul(P.mu, bf2), df_add(wf1y, wf2x));

            SplitOut evF = eval_film_split(e11F, e22F, g12F, P.splitKind, P.lameLam, P.shearG, P.bulkK2D, cVoigt);
            DamageGEval gEv = eval_damage_g(av, P.gKind, P.kRes, P.dmgP0, P.dmgP1, P.dmgP2, P.dmgP3, P.dmgG1At0, P.dmgG2At0, P.dmgG2At1);
            DamageWEval wEv = eval_damage_w(av, P.wKind);
            df gDeg = gEv.g;
            df dgDeg = gEv.dg;

            df sf11 = df_add(df_mul(gDeg, evF.sp11), evF.sn11);
            df sf22 = df_add(df_mul(gDeg, evF.sp22), evF.sn22);
            df sf12 = df_add(df_mul(gDeg, evF.sp12), evF.sn12);

            eElF = df_add(eElF, df_mul(fWt, df_add(df_mul(gDeg, evF.psiPlus), evF.psiMinus)));
            df gradSq = df_add(df_mul(ax, ax), df_mul(ay, ay));
            df geomDens = df_add(df_mul(P.invCwEll, wEv.w), df_mul(P.ellOverCw, gradSq));
            eFr = df_add(eFr, df_mul(fWt, df_mul(gcE, geomDens)));
            sFilm = df_add(sFilm, df_mul(fWt, df_add(df_add(df_mul(sf11, bf0), df_mul(sf22, bf1)), df_mul(sf12, bf2))));

            df du0x = (P.hasDeltaU0 != 0u) ? duGPs[flatGP * 2u + 0u] : df{ 0.0f, 0.0f };
            df du0y = (P.hasDeltaU0 != 0u) ? duGPs[flatGP * 2u + 1u] : df{ 0.0f, 0.0f };
            df dw1 = df_add(df_sub(wf1v, ws1v), df_mul(P.mu, du0x));
            df dw2 = df_add(df_sub(wf2v, ws2v), df_mul(P.mu, du0y));

            df intT1, intT2;
            if (P.intPlastic == 0u) {
                eInt = df_add(eInt, df_mul(fWt, df_mul(df_mul(cHalf, P.kInt), df_add(df_mul(dw1, dw1), df_mul(dw2, dw2)))));
                intT1 = df_mul(P.kInt, dw1);
                intT2 = df_mul(P.kInt, dw2);
            } else {
                df iWp1 = (P.hasIntHist != 0u) ? df_make(intHistHi[flatGP], intHistLo[flatGP]) : df{ 0.0f, 0.0f };
                df iWp2 = (P.hasIntHist != 0u) ? df_make(intHistHi[nGP + flatGP], intHistLo[nGP + flatGP]) : df{ 0.0f, 0.0f };
                df iPOld = (P.hasIntHist != 0u) ? df_make(intHistHi[2u * nGP + flatGP], intHistLo[2u * nGP + flatGP]) : df{ 0.0f, 0.0f };
                SubSlipOut ir = eval_substrate_point_df(dw1, dw2, iWp1, iWp2, iPOld, P.kInt, P.intTauY, P.intHardH);
                eInt = df_add(eInt, df_mul(fWt, ir.energy));
                intT1 = ir.t1;
                intT2 = ir.t2;
            }
            if (P.hasDeltaU0 != 0u) {
                sFilm = df_add(sFilm, df_mul(fWt, df_add(df_mul(intT1, du0x), df_mul(intT2, du0y))));
            }

            df bs0 = (P.hasSubLift != 0u) ? subLiftGPs[flatGP * 3u + 0u] : P.e0_11;
            df bs1 = (P.hasSubLift != 0u) ? subLiftGPs[flatGP * 3u + 1u] : P.e0_22;
            df bs2 = (P.hasSubLift != 0u) ? subLiftGPs[flatGP * 3u + 2u] : P.e0_g12;
            df ep11O = (P.hasSubHist != 0u) ? df_make(subHistHi[flatGP], subHistLo[flatGP]) : df{ 0.0f, 0.0f };
            df ep22O = (P.hasSubHist != 0u) ? df_make(subHistHi[nGP + flatGP], subHistLo[nGP + flatGP]) : df{ 0.0f, 0.0f };
            df gp12O = (P.hasSubHist != 0u) ? df_make(subHistHi[2u * nGP + flatGP], subHistLo[2u * nGP + flatGP]) : df{ 0.0f, 0.0f };
            df pSOld = (P.hasSubHist != 0u) ? df_make(subHistHi[3u * nGP + flatGP], subHistLo[3u * nGP + flatGP]) : df{ 0.0f, 0.0f };

            SubJ2Out evS = eval_j2_substrate_df(
                df_add(df_mul(P.mu, bs0), ws1x),
                df_add(df_mul(P.mu, bs1), ws2y),
                df_add(df_mul(P.mu, bs2), df_add(ws1y, ws2x)),
                ep11O, ep22O, gp12O, pSOld,
                P.subLawMode, P.subE, P.subNu, P.subMu, P.subLam, P.subK3D, P.subYield, P.subHard,
                P.subElC00, P.subElC01, P.subElC22
            );
            eSub = df_add(eSub, df_mul(sWt, df_mul(P.etaEff, evS.energy)));
            sSub = df_add(sSub, df_mul(sWt, df_mul(P.areaRatio,
                df_add(df_add(df_mul(evS.sig11, bs0), df_mul(evS.sig22, bs1)), df_mul(evS.sig12, bs2)))));

            df ss11 = df_mul(P.etaEff, evS.sig11);
            df ss22 = df_mul(P.etaEff, evS.sig22);
            df ss12 = df_mul(P.etaEff, evS.sig12);
            df dPsiDa = df_add(df_mul(dgDeg, evF.psiPlus), df_mul(df_mul(gcE, P.invCwEll), wEv.dw));

            for (int i = 0; i < 4; ++i) {
                df fc0 = df_add(df_add(df_mul(sf11, fNx[i]), df_mul(sf12, fNy[i])), df_mul(intT1, fN_[i]));
                df fc1 = df_add(df_add(df_mul(sf22, fNy[i]), df_mul(sf12, fNx[i])), df_mul(intT2, fN_[i]));
                df fca = df_mul(dPsiDa, fN_[i]);
                f_wf1[i] = df_add(f_wf1[i], df_mul(fWt, fc0));
                f_wf2[i] = df_add(f_wf2[i], df_mul(fWt, fc1));
                f_a[i]   = df_add(f_a[i],   df_mul(fWt, fca));

                df sc0 = df_sub(df_mul(sWt, df_add(df_mul(ss11, sNx[i]), df_mul(ss12, sNy[i]))),
                                df_mul(fWt, df_mul(intT1, sN_[i])));
                df sc1 = df_sub(df_mul(sWt, df_add(df_mul(ss22, sNy[i]), df_mul(ss12, sNx[i]))),
                                df_mul(fWt, df_mul(intT2, sN_[i])));
                f_ws1[i] = df_add(f_ws1[i], sc0);
                f_ws2[i] = df_add(f_ws2[i], sc1);
            }
        }

        uint fOut = ei * 12u;
        uint sOut = ei * 8u;
        for (int i = 0; i < 4; ++i) {
            elemFilmForces[fOut + uint(i) * 3u + 0u] = f_wf1[i];
            elemFilmForces[fOut + uint(i) * 3u + 1u] = f_wf2[i];
            elemFilmForces[fOut + uint(i) * 3u + 2u] = f_a[i];
            elemSubForces[sOut + uint(i) * 2u + 0u]  = f_ws1[i];
            elemSubForces[sOut + uint(i) * 2u + 1u]  = f_ws2[i];
        }
        uint scBase = ei * 6u;
        elemScalars[scBase + 0u] = eElF;
        elemScalars[scBase + 1u] = eFr;
        elemScalars[scBase + 2u] = eInt;
        elemScalars[scBase + 3u] = eSub;
        elemScalars[scBase + 4u] = sFilm;
        elemScalars[scBase + 5u] = sSub;
    }

    kernel void pf5d_gather_film(
        device const uint* rowPtr [[buffer(0)]],
        device const uint* incSlot [[buffer(1)]],
        device const int4* filmDOFs [[buffer(2)]],
        device const df* elemFilmForces [[buffer(3)]],
        device float* gradHi [[buffer(4)]],
        device float* gradLo [[buffer(5)]],
        constant uint& nFilmNodes [[buffer(6)]],
        uint nd [[thread_position_in_grid]]
    ) {
        if (nd >= nFilmNodes) return;
        uint s = rowPtr[nd];
        uint e = rowPtr[nd + 1u];
        df g0 = { 0.0f, 0.0f }, g1 = { 0.0f, 0.0f }, g2 = { 0.0f, 0.0f };
        for (uint k = s; k < e; ++k) {
            uint off = incSlot[k] * 3u;
            g0 = df_add(g0, elemFilmForces[off + 0u]);
            g1 = df_add(g1, elemFilmForces[off + 1u]);
            g2 = df_add(g2, elemFilmForces[off + 2u]);
        }
        int4 d = filmDOFs[nd];
        if (d.x >= 0) { gradHi[d.x] = g0.hi; gradLo[d.x] = g0.lo; }
        if (d.y >= 0) { gradHi[d.y] = g1.hi; gradLo[d.y] = g1.lo; }
        if (d.z >= 0) { gradHi[d.z] = g2.hi; gradLo[d.z] = g2.lo; }
    }

    kernel void pf5d_gather_sub(
        device const uint* rowPtr [[buffer(0)]],
        device const uint* incSlot [[buffer(1)]],
        device const int4* subDOFs [[buffer(2)]],
        device const df* elemSubForces [[buffer(3)]],
        device float* gradHi [[buffer(4)]],
        device float* gradLo [[buffer(5)]],
        constant uint& nSubNodes [[buffer(6)]],
        constant uint& nFilmDOFs [[buffer(7)]],
        uint nd [[thread_position_in_grid]]
    ) {
        if (nd >= nSubNodes) return;
        uint s = rowPtr[nd];
        uint e = rowPtr[nd + 1u];
        df g0 = { 0.0f, 0.0f }, g1 = { 0.0f, 0.0f };
        for (uint k = s; k < e; ++k) {
            uint off = incSlot[k] * 2u;
            g0 = df_add(g0, elemSubForces[off + 0u]);
            g1 = df_add(g1, elemSubForces[off + 1u]);
        }
        int4 d = subDOFs[nd];
        if (d.x >= 0) {
            uint idx = nFilmDOFs + uint(d.x);
            gradHi[idx] = g0.hi; gradLo[idx] = g0.lo;
        }
        if (d.y >= 0) {
            uint idx = nFilmDOFs + uint(d.y);
            gradHi[idx] = g1.hi; gradLo[idx] = g1.lo;
        }
    }

    kernel void pf5d_reduce_scalars(
        device const df* elemScalars [[buffer(0)]], // 6 df per elem
        device df* groupPartials [[buffer(1)]],     // 6 df per threadgroup
        constant uint& nElems [[buffer(2)]],
        uint tid [[thread_position_in_threadgroup]],
        uint gid [[threadgroup_position_in_grid]],
        uint nGroups [[threadgroups_per_grid]],
        uint tgSize [[threads_per_threadgroup]]
    ) {
        threadgroup df sh0[256];
        threadgroup df sh1[256];
        threadgroup df sh2[256];
        threadgroup df sh3[256];
        threadgroup df sh4[256];
        threadgroup df sh5[256];

        df s0={0,0}, s1={0,0}, s2={0,0}, s3={0,0}, s4={0,0}, s5={0,0};
        uint totalStride = nGroups * tgSize;
        for (uint idx = gid * tgSize + tid; idx < nElems; idx += totalStride) {
            uint b = idx * 6u;
            s0 = df_add(s0, elemScalars[b + 0u]);
            s1 = df_add(s1, elemScalars[b + 1u]);
            s2 = df_add(s2, elemScalars[b + 2u]);
            s3 = df_add(s3, elemScalars[b + 3u]);
            s4 = df_add(s4, elemScalars[b + 4u]);
            s5 = df_add(s5, elemScalars[b + 5u]);
        }
        sh0[tid]=s0; sh1[tid]=s1; sh2[tid]=s2; sh3[tid]=s3; sh4[tid]=s4; sh5[tid]=s5;
        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint stride = tgSize >> 1; stride > 0u; stride >>= 1) {
            if (tid < stride) {
                sh0[tid] = df_add(sh0[tid], sh0[tid + stride]);
                sh1[tid] = df_add(sh1[tid], sh1[tid + stride]);
                sh2[tid] = df_add(sh2[tid], sh2[tid + stride]);
                sh3[tid] = df_add(sh3[tid], sh3[tid + stride]);
                sh4[tid] = df_add(sh4[tid], sh4[tid + stride]);
                sh5[tid] = df_add(sh5[tid], sh5[tid + stride]);
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }
        if (tid == 0u) {
            uint ob = gid * 6u;
            groupPartials[ob + 0u] = sh0[0];
            groupPartials[ob + 1u] = sh1[0];
            groupPartials[ob + 2u] = sh2[0];
            groupPartials[ob + 3u] = sh3[0];
            groupPartials[ob + 4u] = sh4[0];
            groupPartials[ob + 5u] = sh5[0];
        }
    }

    // =========================================================================
    // 6-DOF & 8-DOF FvK + MITC4 BUCKLING KERNELS
    // =========================================================================

    inline df df_exp_neg(df x) {
        float kf = rint(x.hi * 1.4426950408889634f);
        df LN2_DF = { 0.6931471824645996f, -1.904654299957768e-9f };
        df r = df_sub(x, df_mul(df_from(kf), LN2_DF));
        df rs = { 0.0625f * r.hi, 0.0625f * r.lo };
        df cOne = { 1.0f, 0.0f };
        df t = df_add(cOne, df_mul(rs, df_div(cOne, { 6.0f, 0.0f })));
        t = df_add(cOne, df_mul(rs, df_mul(t, df_div(cOne, { 5.0f, 0.0f }))));
        t = df_add(cOne, df_mul(rs, df_mul(t, { 0.25f, 0.0f })));
        t = df_add(cOne, df_mul(rs, df_mul(t, df_div(cOne, { 3.0f, 0.0f }))));
        t = df_add(cOne, df_mul(rs, df_mul(t, { 0.5f, 0.0f })));
        df y = df_add(cOne, df_mul(rs, t));
        y = df_mul(y, y);
        y = df_mul(y, y);
        y = df_mul(y, y);
        y = df_mul(y, y);
        int k = int(kf);
        return { ldexp(y.hi, k), ldexp(y.lo, k) };
    }

    struct OOPOut {
        df energy;
        df d1;
    };

    inline OOPOut eval_oop_foundation_df(
        df wz,
        uint oopKind,
        df kPerpGauge,
        df kPerp,
        df kPerpComp,
        df cohesiveGam,
        df cohesiveInvWc,
        df cohesiveKEff
    ) {
        df cHalf = { 0.5f, 0.0f };
        df cOne  = { 1.0f, 0.0f };
        df eVal = df_mul(cHalf, df_mul(kPerpGauge, df_mul(wz, wz)));
        df d1Val = df_mul(kPerpGauge, wz);

        if (kPerp.hi <= 0.0f || oopKind == 0u) {
            return { eVal, d1Val };
        }
        if (oopKind == 1u) {
            eVal = df_add(eVal, df_mul(cHalf, df_mul(kPerp, df_mul(wz, wz))));
            d1Val = df_add(d1Val, df_mul(kPerp, wz));
            return { eVal, d1Val };
        }
        if (oopKind == 2u) {
            df kEff = (wz.hi < 0.0f || (wz.hi == 0.0f && wz.lo < 0.0f)) ? kPerpComp : kPerp;
            eVal = df_add(eVal, df_mul(cHalf, df_mul(kEff, df_mul(wz, wz))));
            d1Val = df_add(d1Val, df_mul(kEff, wz));
            return { eVal, d1Val };
        }
        // oopKind == 3u: unilateralCohesiveDelam
        if (wz.hi < 0.0f || (wz.hi == 0.0f && wz.lo < 0.0f)) {
            eVal = df_add(eVal, df_mul(cHalf, df_mul(kPerpComp, df_mul(wz, wz))));
            d1Val = df_add(d1Val, df_mul(kPerpComp, wz));
            return { eVal, d1Val };
        }
        df u = df_mul(wz, cohesiveInvWc);
        if (u.hi > 13.0f) {
            return { df_add(eVal, cohesiveGam), d1Val };
        }
        df x = df_mul({ -0.5f, 0.0f }, df_mul(u, u));
        df expTerm, oneMinusExp;
        if (x.hi > -0.05f) {
            df h = df_add(cOne, df_mul(x, df_div(cOne, { 8.0f, 0.0f })));
            h = df_add(cOne, df_mul(x, df_mul(h, df_div(cOne, { 7.0f, 0.0f }))));
            h = df_add(cOne, df_mul(x, df_mul(h, df_div(cOne, { 6.0f, 0.0f }))));
            h = df_add(cOne, df_mul(x, df_mul(h, df_div(cOne, { 5.0f, 0.0f }))));
            h = df_add(cOne, df_mul(x, df_mul(h, { 0.25f, 0.0f })));
            h = df_add(cOne, df_mul(x, df_mul(h, df_div(cOne, { 3.0f, 0.0f }))));
            h = df_add(cOne, df_mul(x, df_mul(h, { 0.5f, 0.0f })));
            df expm1x = df_mul(x, h);
            oneMinusExp = df_neg(expm1x);
            expTerm = df_add(cOne, expm1x);
        } else {
            expTerm = df_exp_neg(x);
            oneMinusExp = df_sub(cOne, expTerm);
        }
        eVal = df_add(eVal, df_mul(cohesiveGam, oneMinusExp));
        d1Val = df_add(d1Val, df_mul(df_mul(cohesiveKEff, wz), expTerm));
        return { eVal, d1Val };
    }

    struct Params6D {
        uint nElems;
        uint nNodes;
        uint nFilmDOFs;
        uint nPlanarDOFs;
        uint splitKind;
        uint gKind;
        uint polyActive;
        uint degradeBending;
        uint oopKind;
        uint nlSub;
        uint hasSubHist;
        uint hasCustomLift;
        uint hasDeltaU0;
        uint wKind;

        df mu;
        df lameLam;
        df shearG;
        df bulkK2D;
        df kRes;
        df invCwEll;
        df ellOverCw;
        df kFound;
        df tauY;
        df hardH;
        df kPerpGauge;
        df kPerp;
        df kPerpComp;
        df cohesiveGam;
        df cohesiveInvWc;
        df cohesiveKEff;
        df wP;
        df wM;
        df e0_11;
        df e0_22;
        df e0_g12;
        df dmgP0;
        df dmgP1;
        df dmgP2;
        df dmgP3;
        df dmgG1At0;
        df dmgG2At0;
        df dmgG2At1;
    };

    struct Params8D {
        uint nElems;
        uint nFilmNodes;
        uint nSubNodes;
        uint nFilmDOFs;
        uint nPlanarDOFs;
        uint splitKind;
        uint gKind;
        uint polyActive;
        uint degradeBending;
        uint oopKind;
        uint intPlastic;
        uint hasIntHist;
        uint subLawMode;
        uint hasSubHist;
        uint hasFilmLift;
        uint hasSubLift;
        uint hasDeltaU0;
        uint wKind;

        df mu;
        df lameLam;
        df shearG;
        df bulkK2D;
        df kRes;
        df invCwEll;
        df ellOverCw;
        df kInt;
        df intTauY;
        df intHardH;
        df etaEff;
        df areaRatio;
        df subE;
        df subNu;
        df subMu;
        df subLam;
        df subK3D;
        df subYield;
        df subHard;
        df subElC00;
        df subElC01;
        df subElC22;
        df kPerpGauge;
        df kPerp;
        df kPerpComp;
        df cohesiveGam;
        df cohesiveInvWc;
        df cohesiveKEff;
        df wP;
        df wM;
        df e0_11;
        df e0_22;
        df e0_g12;
        df dmgP0;
        df dmgP1;
        df dmgP2;
        df dmgP3;
        df dmgG1At0;
        df dmgG2At0;
        df dmgG2At1;
    };

    kernel void bk6d_elem_pass(
        device const int4* filmNodes [[buffer(0)]],
        device const int4* filmDOFs [[buffer(1)]],
        device const int4* plateDOFs [[buffer(2)]],
        device const df* filmPlateGP [[buffer(3)]],      // 17 df per GP
        device const df* plateEdgeDeltas [[buffer(4)]],  // 8 df per elem
        device const df* gcElem [[buffer(5)]],
        device const uint* elemGrain [[buffer(6)]],
        device const df* grainData [[buffer(7)]],        // 13 df per grain
        device const float* zHi [[buffer(8)]],
        device const float* zLo [[buffer(9)]],
        device const df* liftGPs [[buffer(10)]],
        device const df* duGPs [[buffer(11)]],
        device const float* histHi [[buffer(12)]],
        device const float* histLo [[buffer(13)]],
        device df* elemFilmForces [[buffer(14)]],        // 12 df per elem
        device df* elemPlateForces [[buffer(15)]],       // 12 df per elem
        device df* elemScalars [[buffer(16)]],           // 6 df per elem
        constant Params6D& P [[buffer(17)]],
        uint ei [[thread_position_in_grid]]
    ) {
        if (ei >= P.nElems) return;
        df cZero = { 0.0f, 0.0f }, cHalf = { 0.5f, 0.0f }, cOne = { 1.0f, 0.0f };

        int4 nds = filmNodes[ei];
        int ndArr[4] = { nds.x, nds.y, nds.z, nds.w };
        df wf1[4], wf2[4], aN[4], wz[4], tx[4], ty[4];
        for (int i = 0; i < 4; ++i) {
            int nd = ndArr[i];
            int4 fd = filmDOFs[nd];
            wf1[i] = (fd.x >= 0) ? df_make(zHi[fd.x], zLo[fd.x]) : cZero;
            wf2[i] = (fd.y >= 0) ? df_make(zHi[fd.y], zLo[fd.y]) : cZero;
            aN[i]  = (fd.z >= 0) ? df_make(zHi[fd.z], zLo[fd.z]) : cZero;

            int4 pd = plateDOFs[nd];
            wz[i] = (pd.x >= 0) ? df_make(zHi[P.nPlanarDOFs + uint(pd.x)], zLo[P.nPlanarDOFs + uint(pd.x)]) : cZero;
            tx[i] = (pd.y >= 0) ? df_make(zHi[P.nPlanarDOFs + uint(pd.y)], zLo[P.nPlanarDOFs + uint(pd.y)]) : cZero;
            ty[i] = (pd.z >= 0) ? df_make(zHi[P.nPlanarDOFs + uint(pd.z)], zLo[P.nPlanarDOFs + uint(pd.z)]) : cZero;
        }

        uint gId = (P.polyActive != 0u) ? elemGrain[ei] : 0u;
        uint gBase = gId * 13u;
        df cB[6];
        for (uint k = 0; k < 6u; ++k) {
            cB[k] = grainData[gBase + 6u + k];
        }
        df kShE = grainData[gBase + 12u];
        df gcE = gcElem[ei];

        uint edBase = ei * 8u;
        df dx01 = plateEdgeDeltas[edBase + 0u], dy01 = plateEdgeDeltas[edBase + 1u];
        df dx32 = plateEdgeDeltas[edBase + 2u], dy32 = plateEdgeDeltas[edBase + 3u];
        df dx03 = plateEdgeDeltas[edBase + 4u], dy03 = plateEdgeDeltas[edBase + 5u];
        df dx12 = plateEdgeDeltas[edBase + 6u], dy12 = plateEdgeDeltas[edBase + 7u];

        df gamXiA = df_sub(df_mul(cHalf, df_sub(wz[1], wz[0])), df_add(df_mul(dx01, df_add(tx[0], tx[1])), df_mul(dy01, df_add(ty[0], ty[1]))));
        df gamXiC = df_sub(df_mul(cHalf, df_sub(wz[2], wz[3])), df_add(df_mul(dx32, df_add(tx[3], tx[2])), df_mul(dy32, df_add(ty[3], ty[2]))));
        df gamEtD = df_sub(df_mul(cHalf, df_sub(wz[3], wz[0])), df_add(df_mul(dx03, df_add(tx[0], tx[3])), df_mul(dy03, df_add(ty[0], ty[3]))));
        df gamEtB = df_sub(df_mul(cHalf, df_sub(wz[2], wz[1])), df_add(df_mul(dx12, df_add(tx[1], tx[2])), df_mul(dy12, df_add(ty[1], ty[2]))));

        df f_wf1[4], f_wf2[4], f_a[4], f_wz[4], f_tx[4], f_ty[4];
        for (int i = 0; i < 4; ++i) {
            f_wf1[i] = cZero; f_wf2[i] = cZero; f_a[i] = cZero;
            f_wz[i] = cZero;  f_tx[i] = cZero;  f_ty[i] = cZero;
        }
        df accXiA = cZero, accXiC = cZero, accEtD = cZero, accEtB = cZero;
        df eMem = cZero, eBend = cZero, ePerp = cZero, eFrac = cZero, eSub = cZero, sFilm = cZero;

        uint gpBase = ei * 4u;
        uint nTotalGP = P.nElems * 4u;
        for (uint g = 0u; g < 4u; ++g) {
            uint flatGP = gpBase + g;
            uint off = flatGP * 17u;
            df wt = filmPlateGP[off + 0u];
            df N_[4]  = { filmPlateGP[off + 1u],  filmPlateGP[off + 2u],  filmPlateGP[off + 3u],  filmPlateGP[off + 4u] };
            df dNx[4] = { filmPlateGP[off + 5u],  filmPlateGP[off + 6u],  filmPlateGP[off + 7u],  filmPlateGP[off + 8u] };
            df dNy[4] = { filmPlateGP[off + 9u],  filmPlateGP[off + 10u], filmPlateGP[off + 11u], filmPlateGP[off + 12u] };
            df inv00 = filmPlateGP[off + 13u], inv01 = filmPlateGP[off + 14u];
            df inv10 = filmPlateGP[off + 15u], inv11 = filmPlateGP[off + 16u];

            df wf1v = cZero, wf2v = cZero, av = cZero, wzVal = cZero;
            df w1x = cZero, w1y = cZero, w2x = cZero, w2y = cZero;
            df wzx = cZero, wzy = cZero, ax = cZero, ay = cZero;
            df kap0 = cZero, kap1 = cZero, kap2 = cZero;
            for (int i = 0; i < 4; ++i) {
                wf1v  = df_add(wf1v,  df_mul(N_[i], wf1[i]));
                wf2v  = df_add(wf2v,  df_mul(N_[i], wf2[i]));
                av    = df_add(av,    df_mul(N_[i], aN[i]));
                wzVal = df_add(wzVal, df_mul(N_[i], wz[i]));
                w1x   = df_add(w1x,   df_mul(dNx[i], wf1[i]));
                w1y   = df_add(w1y,   df_mul(dNy[i], wf1[i]));
                w2x   = df_add(w2x,   df_mul(dNx[i], wf2[i]));
                w2y   = df_add(w2y,   df_mul(dNy[i], wf2[i]));
                wzx   = df_add(wzx,   df_mul(dNx[i], wz[i]));
                wzy   = df_add(wzy,   df_mul(dNy[i], wz[i]));
                ax    = df_add(ax,    df_mul(dNx[i], aN[i]));
                ay    = df_add(ay,    df_mul(dNy[i], aN[i]));
                kap0  = df_add(kap0,  df_mul(dNx[i], tx[i]));
                kap1  = df_add(kap1,  df_mul(dNy[i], ty[i]));
                kap2  = df_add(kap2,  df_add(df_mul(dNy[i], tx[i]), df_mul(dNx[i], ty[i])));
            }

            DamageGEval gEv = eval_damage_g(av, P.gKind, P.kRes, P.dmgP0, P.dmgP1, P.dmgP2, P.dmgP3, P.dmgG1At0, P.dmgG2At0, P.dmgG2At1);
            DamageWEval wEv = eval_damage_w(av, P.wKind);
            df gDeg = gEv.g;
            df dgDeg = gEv.dg;
            df gBend = (P.degradeBending != 0u) ? gDeg : cOne;
            df dgBend = (P.degradeBending != 0u) ? dgDeg : cZero;

            df bf0 = (P.hasCustomLift != 0u) ? liftGPs[flatGP * 3u + 0u] : P.e0_11;
            df bf1 = (P.hasCustomLift != 0u) ? liftGPs[flatGP * 3u + 1u] : P.e0_22;
            df bf2 = (P.hasCustomLift != 0u) ? liftGPs[flatGP * 3u + 2u] : P.e0_g12;
            df e11 = df_add(df_add(df_mul(P.mu, bf0), w1x), df_mul(cHalf, df_mul(gBend, df_mul(wzx, wzx))));
            df e22 = df_add(df_add(df_mul(P.mu, bf1), w2y), df_mul(cHalf, df_mul(gBend, df_mul(wzy, wzy))));
            df g12 = df_add(df_add(df_mul(P.mu, bf2), df_add(w1y, w2x)), df_mul(gBend, df_mul(wzx, wzy)));

            SplitOut ev = eval_film_split(e11, e22, g12, P.splitKind, P.lameLam, P.shearG, P.bulkK2D, grainData + gBase);
            df sig11 = df_add(df_mul(gDeg, ev.sp11), ev.sn11);
            df sig22 = df_add(df_mul(gDeg, ev.sp22), ev.sn22);
            df sig12 = df_add(df_mul(gDeg, ev.sp12), ev.sn12);

            eMem  = df_add(eMem,  df_mul(wt, df_add(df_mul(gDeg, ev.psiPlus), ev.psiMinus)));
            sFilm = df_add(sFilm, df_mul(wt, df_add(df_add(df_mul(sig11, bf0), df_mul(sig22, bf1)), df_mul(sig12, bf2))));

            df gradA2 = df_add(df_mul(ax, ax), df_mul(ay, ay));
            df geomDens = df_add(df_mul(P.invCwEll, wEv.w), df_mul(P.ellOverCw, gradA2));
            eFrac = df_add(eFrac, df_mul(wt, df_mul(gcE, geomDens)));

            df mom0 = df_add(df_add(df_mul(cB[0], kap0), df_mul(cB[1], kap1)), df_mul(cB[2], kap2));
            df mom1 = df_add(df_add(df_mul(cB[1], kap0), df_mul(cB[3], kap1)), df_mul(cB[4], kap2));
            df mom2 = df_add(df_add(df_mul(cB[2], kap0), df_mul(cB[4], kap1)), df_mul(cB[5], kap2));
            df psiBend = df_mul(cHalf, df_add(df_add(df_mul(kap0, mom0), df_mul(kap1, mom1)), df_mul(kap2, mom2)));

            df wA = ((g >> 1u) == 0u) ? P.wP : P.wM;
            df wC = ((g >> 1u) == 0u) ? P.wM : P.wP;
            df wD = ((g & 1u) == 0u) ? P.wP : P.wM;
            df wB = ((g & 1u) == 0u) ? P.wM : P.wP;
            df gXi = df_add(df_mul(wA, gamXiA), df_mul(wC, gamXiC));
            df gEt = df_add(df_mul(wD, gamEtD), df_mul(wB, gamEtB));
            df gamX = df_add(df_mul(inv00, gXi), df_mul(inv01, gEt));
            df gamY = df_add(df_mul(inv10, gXi), df_mul(inv11, gEt));
            df psiShear = df_mul(df_mul(cHalf, kShE), df_add(df_mul(gamX, gamX), df_mul(gamY, gamY)));
            df gshX = df_mul(gBend, df_mul(kShE, gamX));
            df gshY = df_mul(gBend, df_mul(kShE, gamY));

            eBend = df_add(eBend, df_mul(wt, df_mul(gBend, df_add(psiBend, psiShear))));

            df fXi = df_mul(wt, df_add(df_mul(inv00, gshX), df_mul(inv10, gshY)));
            df fEt = df_mul(wt, df_add(df_mul(inv01, gshX), df_mul(inv11, gshY)));
            accXiA = df_add(accXiA, df_mul(wA, fXi));
            accXiC = df_add(accXiC, df_mul(wC, fXi));
            accEtD = df_add(accEtD, df_mul(wD, fEt));
            accEtB = df_add(accEtB, df_mul(wB, fEt));

            OOPOut fpOut = eval_oop_foundation_df(
                wzVal, P.oopKind, P.kPerpGauge, P.kPerp, P.kPerpComp, P.cohesiveGam, P.cohesiveInvWc, P.cohesiveKEff
            );
            ePerp = df_add(ePerp, df_mul(wt, fpOut.energy));

            df du0x = (P.hasDeltaU0 != 0u) ? duGPs[flatGP * 2u + 0u] : cZero;
            df du0y = (P.hasDeltaU0 != 0u) ? duGPs[flatGP * 2u + 1u] : cZero;
            df t1 = cZero, t2 = cZero;
            if (P.nlSub != 0u) {
                df wp1 = (P.hasSubHist != 0u) ? df_make(histHi[flatGP], histLo[flatGP]) : cZero;
                df wp2 = (P.hasSubHist != 0u) ? df_make(histHi[nTotalGP + flatGP], histLo[nTotalGP + flatGP]) : cZero;
                df pO  = (P.hasSubHist != 0u) ? df_make(histHi[2u * nTotalGP + flatGP], histLo[2u * nTotalGP + flatGP]) : cZero;
                SubSlipOut sr = eval_substrate_point_df(
                    df_add(wf1v, df_mul(P.mu, du0x)),
                    df_add(wf2v, df_mul(P.mu, du0y)),
                    wp1, wp2, pO, P.kFound, P.tauY, P.hardH
                );
                eSub = df_add(eSub, df_mul(wt, sr.energy));
                t1 = sr.t1; t2 = sr.t2;
                if (P.hasDeltaU0 != 0u) {
                    sFilm = df_add(sFilm, df_mul(wt, df_add(df_mul(t1, du0x), df_mul(t2, du0y))));
                }
            } else if (P.kFound.hi > 0.0f) {
                df wSq = df_add(df_mul(wf1v, wf1v), df_mul(wf2v, wf2v));
                eSub = df_add(eSub, df_mul(wt, df_mul(cHalf, df_mul(P.kFound, wSq))));
            }

            df fvkSS = df_add(df_mul(cHalf, df_add(df_mul(sig11, df_mul(wzx, wzx)), df_mul(sig22, df_mul(wzy, wzy)))),
                              df_mul(sig12, df_mul(wzx, wzy)));
            df dPsiDa = df_add(df_add(df_mul(dgDeg, ev.psiPlus),
                                      df_mul(dgBend, df_add(df_add(psiBend, psiShear), fvkSS))),
                               df_mul(df_mul(gcE, P.invCwEll), wEv.dw));
            df fvkX = df_mul(gBend, df_add(df_mul(sig11, wzx), df_mul(sig12, wzy)));
            df fvkY = df_mul(gBend, df_add(df_mul(sig12, wzx), df_mul(sig22, wzy)));

            for (int i = 0; i < 4; ++i) {
                df fu1 = df_add(df_add(df_mul(sig11, dNx[i]), df_mul(sig12, dNy[i])), df_mul(t1, N_[i]));
                df fu2 = df_add(df_add(df_mul(sig22, dNy[i]), df_mul(sig12, dNx[i])), df_mul(t2, N_[i]));
                df fwz = df_add(df_add(df_mul(fvkX, dNx[i]), df_mul(fvkY, dNy[i])), df_mul(fpOut.d1, N_[i]));
                df ftx = df_mul(gBend, df_add(df_mul(mom0, dNx[i]), df_mul(mom2, dNy[i])));
                df fty = df_mul(gBend, df_add(df_mul(mom1, dNy[i]), df_mul(mom2, dNx[i])));
                f_wf1[i] = df_add(f_wf1[i], df_mul(wt, fu1));
                f_wf2[i] = df_add(f_wf2[i], df_mul(wt, fu2));
                f_a[i]   = df_add(f_a[i],   df_mul(wt, df_mul(dPsiDa, N_[i])));
                f_wz[i]  = df_add(f_wz[i],  df_mul(wt, fwz));
                f_tx[i]  = df_add(f_tx[i],  df_mul(wt, ftx));
                f_ty[i]  = df_add(f_ty[i],  df_mul(wt, fty));
            }
        }

        // Exact adjoint MITC4 shear contribution
        f_wz[0] = df_add(f_wz[0], df_mul({ -0.5f, 0.0f }, df_add(accXiA, accEtD)));
        f_wz[1] = df_add(f_wz[1], df_sub(df_mul(cHalf, accXiA), df_mul(cHalf, accEtB)));
        f_wz[2] = df_add(f_wz[2], df_mul(cHalf, df_add(accXiC, accEtB)));
        f_wz[3] = df_add(f_wz[3], df_sub(df_mul(cHalf, accEtD), df_mul(cHalf, accXiC)));

        f_tx[0] = df_sub(f_tx[0], df_add(df_mul(dx01, accXiA), df_mul(dx03, accEtD)));
        f_tx[1] = df_sub(f_tx[1], df_add(df_mul(dx01, accXiA), df_mul(dx12, accEtB)));
        f_tx[2] = df_sub(f_tx[2], df_add(df_mul(dx32, accXiC), df_mul(dx12, accEtB)));
        f_tx[3] = df_sub(f_tx[3], df_add(df_mul(dx32, accXiC), df_mul(dx03, accEtD)));

        f_ty[0] = df_sub(f_ty[0], df_add(df_mul(dy01, accXiA), df_mul(dy03, accEtD)));
        f_ty[1] = df_sub(f_ty[1], df_add(df_mul(dy01, accXiA), df_mul(dy12, accEtB)));
        f_ty[2] = df_sub(f_ty[2], df_add(df_mul(dy32, accXiC), df_mul(dy12, accEtB)));
        f_ty[3] = df_sub(f_ty[3], df_add(df_mul(dy32, accXiC), df_mul(dy03, accEtD)));

        uint outBase = ei * 12u;
        for (int i = 0; i < 4; ++i) {
            elemFilmForces[outBase + uint(i) * 3u + 0u]  = f_wf1[i];
            elemFilmForces[outBase + uint(i) * 3u + 1u]  = f_wf2[i];
            elemFilmForces[outBase + uint(i) * 3u + 2u]  = f_a[i];
            elemPlateForces[outBase + uint(i) * 3u + 0u] = f_wz[i];
            elemPlateForces[outBase + uint(i) * 3u + 1u] = f_tx[i];
            elemPlateForces[outBase + uint(i) * 3u + 2u] = f_ty[i];
        }
        uint scBase = ei * 6u;
        elemScalars[scBase + 0u] = eMem;
        elemScalars[scBase + 1u] = eBend;
        elemScalars[scBase + 2u] = ePerp;
        elemScalars[scBase + 3u] = eFrac;
        elemScalars[scBase + 4u] = eSub;
        elemScalars[scBase + 5u] = sFilm;
    }

    kernel void bk8d_elem_pass(
        device const int4* filmNodes [[buffer(0)]],
        device const int4* filmDOFs [[buffer(1)]],
        device const int4* plateDOFs [[buffer(2)]],
        device const int4* subNodes [[buffer(3)]],
        device const int4* subDOFs [[buffer(4)]],
        device const df* filmPlateGP [[buffer(5)]],      // 17 df per GP
        device const df* plateEdgeDeltas [[buffer(6)]],  // 8 df per elem
        device const df* subGP [[buffer(7)]],            // 13 df per GP
        device const df* gcElem [[buffer(8)]],
        device const uint* elemGrain [[buffer(9)]],
        device const df* grainData [[buffer(10)]],       // 13 df per grain
        device const float* zHi [[buffer(11)]],
        device const float* zLo [[buffer(12)]],
        device const df* filmLiftGPs [[buffer(13)]],
        device const df* subLiftGPs [[buffer(14)]],
        device const df* duGPs [[buffer(15)]],
        device const float* intHistHi [[buffer(16)]],
        device const float* intHistLo [[buffer(17)]],
        device const float* subHistHi [[buffer(18)]],
        device const float* subHistLo [[buffer(19)]],
        device df* elemFilmForces [[buffer(20)]],        // 12 df per elem
        device df* elemPlateForces [[buffer(21)]],       // 12 df per elem
        device df* elemSubForces [[buffer(22)]],         // 8 df per elem
        device df* elemScalars [[buffer(23)]],           // 8 df per elem
        constant Params8D& P [[buffer(24)]],
        uint ei [[thread_position_in_grid]]
    ) {
        if (ei >= P.nElems) return;
        df cZero = { 0.0f, 0.0f }, cHalf = { 0.5f, 0.0f }, cOne = { 1.0f, 0.0f };

        int4 fNds = filmNodes[ei];
        int fnArr[4] = { fNds.x, fNds.y, fNds.z, fNds.w };
        int4 sNds = subNodes[ei];
        int snArr[4] = { sNds.x, sNds.y, sNds.z, sNds.w };

        df wf1[4], wf2[4], aN[4], wz[4], tx[4], ty[4], ws1[4], ws2[4];
        for (int i = 0; i < 4; ++i) {
            int fnd = fnArr[i];
            int4 fd = filmDOFs[fnd];
            wf1[i] = (fd.x >= 0) ? df_make(zHi[fd.x], zLo[fd.x]) : cZero;
            wf2[i] = (fd.y >= 0) ? df_make(zHi[fd.y], zLo[fd.y]) : cZero;
            aN[i]  = (fd.z >= 0) ? df_make(zHi[fd.z], zLo[fd.z]) : cZero;

            int4 pd = plateDOFs[fnd];
            wz[i] = (pd.x >= 0) ? df_make(zHi[P.nPlanarDOFs + uint(pd.x)], zLo[P.nPlanarDOFs + uint(pd.x)]) : cZero;
            tx[i] = (pd.y >= 0) ? df_make(zHi[P.nPlanarDOFs + uint(pd.y)], zLo[P.nPlanarDOFs + uint(pd.y)]) : cZero;
            ty[i] = (pd.z >= 0) ? df_make(zHi[P.nPlanarDOFs + uint(pd.z)], zLo[P.nPlanarDOFs + uint(pd.z)]) : cZero;

            int4 sd = subDOFs[snArr[i]];
            ws1[i] = (sd.x >= 0) ? df_make(zHi[P.nFilmDOFs + uint(sd.x)], zLo[P.nFilmDOFs + uint(sd.x)]) : cZero;
            ws2[i] = (sd.y >= 0) ? df_make(zHi[P.nFilmDOFs + uint(sd.y)], zLo[P.nFilmDOFs + uint(sd.y)]) : cZero;
        }

        uint gId = (P.polyActive != 0u) ? elemGrain[ei] : 0u;
        uint gBase = gId * 13u;
        df cB[6];
        for (uint k = 0; k < 6u; ++k) {
            cB[k] = grainData[gBase + 6u + k];
        }
        df kShE = grainData[gBase + 12u];
        df gcE = gcElem[ei];

        uint edBase = ei * 8u;
        df dx01 = plateEdgeDeltas[edBase + 0u], dy01 = plateEdgeDeltas[edBase + 1u];
        df dx32 = plateEdgeDeltas[edBase + 2u], dy32 = plateEdgeDeltas[edBase + 3u];
        df dx03 = plateEdgeDeltas[edBase + 4u], dy03 = plateEdgeDeltas[edBase + 5u];
        df dx12 = plateEdgeDeltas[edBase + 6u], dy12 = plateEdgeDeltas[edBase + 7u];

        df gamXiA = df_sub(df_mul(cHalf, df_sub(wz[1], wz[0])), df_add(df_mul(dx01, df_add(tx[0], tx[1])), df_mul(dy01, df_add(ty[0], ty[1]))));
        df gamXiC = df_sub(df_mul(cHalf, df_sub(wz[2], wz[3])), df_add(df_mul(dx32, df_add(tx[3], tx[2])), df_mul(dy32, df_add(ty[3], ty[2]))));
        df gamEtD = df_sub(df_mul(cHalf, df_sub(wz[3], wz[0])), df_add(df_mul(dx03, df_add(tx[0], tx[3])), df_mul(dy03, df_add(ty[0], ty[3]))));
        df gamEtB = df_sub(df_mul(cHalf, df_sub(wz[2], wz[1])), df_add(df_mul(dx12, df_add(tx[1], tx[2])), df_mul(dy12, df_add(ty[1], ty[2]))));

        df f_wf1[4], f_wf2[4], f_a[4], f_wz[4], f_tx[4], f_ty[4], f_ws1[4], f_ws2[4];
        for (int i = 0; i < 4; ++i) {
            f_wf1[i] = cZero; f_wf2[i] = cZero; f_a[i] = cZero;
            f_wz[i] = cZero;  f_tx[i] = cZero;  f_ty[i] = cZero;
            f_ws1[i] = cZero; f_ws2[i] = cZero;
        }
        df accXiA = cZero, accXiC = cZero, accEtD = cZero, accEtB = cZero;
        df eMem = cZero, eBend = cZero, ePerp = cZero, eFrac = cZero, eInt = cZero, eSub = cZero, sFilm = cZero, sSub = cZero;

        uint gpBase = ei * 4u;
        uint nTotalGP = P.nElems * 4u;
        for (uint g = 0u; g < 4u; ++g) {
            uint flatGP = gpBase + g;
            uint fOff = flatGP * 17u;
            df fWt = filmPlateGP[fOff + 0u];
            df N_[4]  = { filmPlateGP[fOff + 1u],  filmPlateGP[fOff + 2u],  filmPlateGP[fOff + 3u],  filmPlateGP[fOff + 4u] };
            df dNx[4] = { filmPlateGP[fOff + 5u],  filmPlateGP[fOff + 6u],  filmPlateGP[fOff + 7u],  filmPlateGP[fOff + 8u] };
            df dNy[4] = { filmPlateGP[fOff + 9u],  filmPlateGP[fOff + 10u], filmPlateGP[fOff + 11u], filmPlateGP[fOff + 12u] };
            df inv00 = filmPlateGP[fOff + 13u], inv01 = filmPlateGP[fOff + 14u];
            df inv10 = filmPlateGP[fOff + 15u], inv11 = filmPlateGP[fOff + 16u];

            uint sOff = flatGP * 13u;
            df sWt = subGP[sOff + 0u];
            df sN_[4] = { subGP[sOff + 1u], subGP[sOff + 2u], subGP[sOff + 3u], subGP[sOff + 4u] };
            df sNx[4] = { subGP[sOff + 5u], subGP[sOff + 6u], subGP[sOff + 7u], subGP[sOff + 8u] };
            df sNy[4] = { subGP[sOff + 9u], subGP[sOff + 10u], subGP[sOff + 11u], subGP[sOff + 12u] };

            df wf1v = cZero, wf2v = cZero, av = cZero, wzVal = cZero;
            df w1x = cZero, w1y = cZero, w2x = cZero, w2y = cZero;
            df wzx = cZero, wzy = cZero, ax = cZero, ay = cZero;
            df kap0 = cZero, kap1 = cZero, kap2 = cZero;
            df ws1v = cZero, ws2v = cZero, ws1x = cZero, ws1y = cZero, ws2x = cZero, ws2y = cZero;
            for (int i = 0; i < 4; ++i) {
                wf1v  = df_add(wf1v,  df_mul(N_[i], wf1[i]));
                wf2v  = df_add(wf2v,  df_mul(N_[i], wf2[i]));
                av    = df_add(av,    df_mul(N_[i], aN[i]));
                wzVal = df_add(wzVal, df_mul(N_[i], wz[i]));
                w1x   = df_add(w1x,   df_mul(dNx[i], wf1[i]));
                w1y   = df_add(w1y,   df_mul(dNy[i], wf1[i]));
                w2x   = df_add(w2x,   df_mul(dNx[i], wf2[i]));
                w2y   = df_add(w2y,   df_mul(dNy[i], wf2[i]));
                wzx   = df_add(wzx,   df_mul(dNx[i], wz[i]));
                wzy   = df_add(wzy,   df_mul(dNy[i], wz[i]));
                ax    = df_add(ax,    df_mul(dNx[i], aN[i]));
                ay    = df_add(ay,    df_mul(dNy[i], aN[i]));
                kap0  = df_add(kap0,  df_mul(dNx[i], tx[i]));
                kap1  = df_add(kap1,  df_mul(dNy[i], ty[i]));
                kap2  = df_add(kap2,  df_add(df_mul(dNy[i], tx[i]), df_mul(dNx[i], ty[i])));

                ws1v  = df_add(ws1v,  df_mul(sN_[i], ws1[i]));
                ws2v  = df_add(ws2v,  df_mul(sN_[i], ws2[i]));
                ws1x  = df_add(ws1x,  df_mul(sNx[i], ws1[i]));
                ws1y  = df_add(ws1y,  df_mul(sNy[i], ws1[i]));
                ws2x  = df_add(ws2x,  df_mul(sNx[i], ws2[i]));
                ws2y  = df_add(ws2y,  df_mul(sNy[i], ws2[i]));
            }

            DamageGEval gEv = eval_damage_g(av, P.gKind, P.kRes, P.dmgP0, P.dmgP1, P.dmgP2, P.dmgP3, P.dmgG1At0, P.dmgG2At0, P.dmgG2At1);
            DamageWEval wEv = eval_damage_w(av, P.wKind);
            df gDeg = gEv.g;
            df dgDeg = gEv.dg;
            df gBend = (P.degradeBending != 0u) ? gDeg : cOne;
            df dgBend = (P.degradeBending != 0u) ? dgDeg : cZero;

            df bf0 = (P.hasFilmLift != 0u) ? filmLiftGPs[flatGP * 3u + 0u] : P.e0_11;
            df bf1 = (P.hasFilmLift != 0u) ? filmLiftGPs[flatGP * 3u + 1u] : P.e0_22;
            df bf2 = (P.hasFilmLift != 0u) ? filmLiftGPs[flatGP * 3u + 2u] : P.e0_g12;
            df e11 = df_add(df_add(df_mul(P.mu, bf0), w1x), df_mul(cHalf, df_mul(gBend, df_mul(wzx, wzx))));
            df e22 = df_add(df_add(df_mul(P.mu, bf1), w2y), df_mul(cHalf, df_mul(gBend, df_mul(wzy, wzy))));
            df g12 = df_add(df_add(df_mul(P.mu, bf2), df_add(w1y, w2x)), df_mul(gBend, df_mul(wzx, wzy)));

            SplitOut ev = eval_film_split(e11, e22, g12, P.splitKind, P.lameLam, P.shearG, P.bulkK2D, grainData + gBase);
            df sig11 = df_add(df_mul(gDeg, ev.sp11), ev.sn11);
            df sig22 = df_add(df_mul(gDeg, ev.sp22), ev.sn22);
            df sig12 = df_add(df_mul(gDeg, ev.sp12), ev.sn12);

            eMem  = df_add(eMem,  df_mul(fWt, df_add(df_mul(gDeg, ev.psiPlus), ev.psiMinus)));
            sFilm = df_add(sFilm, df_mul(fWt, df_add(df_add(df_mul(sig11, bf0), df_mul(sig22, bf1)), df_mul(sig12, bf2))));

            df gradA2 = df_add(df_mul(ax, ax), df_mul(ay, ay));
            df geomDens = df_add(df_mul(P.invCwEll, wEv.w), df_mul(P.ellOverCw, gradA2));
            eFrac = df_add(eFrac, df_mul(fWt, df_mul(gcE, geomDens)));

            df mom0 = df_add(df_add(df_mul(cB[0], kap0), df_mul(cB[1], kap1)), df_mul(cB[2], kap2));
            df mom1 = df_add(df_add(df_mul(cB[1], kap0), df_mul(cB[3], kap1)), df_mul(cB[4], kap2));
            df mom2 = df_add(df_add(df_mul(cB[2], kap0), df_mul(cB[4], kap1)), df_mul(cB[5], kap2));
            df psiBend = df_mul(cHalf, df_add(df_add(df_mul(kap0, mom0), df_mul(kap1, mom1)), df_mul(kap2, mom2)));

            df wA = ((g >> 1u) == 0u) ? P.wP : P.wM;
            df wC = ((g >> 1u) == 0u) ? P.wM : P.wP;
            df wD = ((g & 1u) == 0u) ? P.wP : P.wM;
            df wB = ((g & 1u) == 0u) ? P.wM : P.wP;
            df gXi = df_add(df_mul(wA, gamXiA), df_mul(wC, gamXiC));
            df gEt = df_add(df_mul(wD, gamEtD), df_mul(wB, gamEtB));
            df gamX = df_add(df_mul(inv00, gXi), df_mul(inv01, gEt));
            df gamY = df_add(df_mul(inv10, gXi), df_mul(inv11, gEt));
            df psiShear = df_mul(df_mul(cHalf, kShE), df_add(df_mul(gamX, gamX), df_mul(gamY, gamY)));
            df gshX = df_mul(gBend, df_mul(kShE, gamX));
            df gshY = df_mul(gBend, df_mul(kShE, gamY));

            eBend = df_add(eBend, df_mul(fWt, df_mul(gBend, df_add(psiBend, psiShear))));

            df fXi = df_mul(fWt, df_add(df_mul(inv00, gshX), df_mul(inv10, gshY)));
            df fEt = df_mul(fWt, df_add(df_mul(inv01, gshX), df_mul(inv11, gshY)));
            accXiA = df_add(accXiA, df_mul(wA, fXi));
            accXiC = df_add(accXiC, df_mul(wC, fXi));
            accEtD = df_add(accEtD, df_mul(wD, fEt));
            accEtB = df_add(accEtB, df_mul(wB, fEt));

            OOPOut fpOut = eval_oop_foundation_df(
                wzVal, P.oopKind, P.kPerpGauge, P.kPerp, P.kPerpComp, P.cohesiveGam, P.cohesiveInvWc, P.cohesiveKEff
            );
            ePerp = df_add(ePerp, df_mul(fWt, fpOut.energy));

            df intT1 = cZero, intT2 = cZero;
            if (P.kInt.hi > 0.0f) {
                df du0x = (P.hasDeltaU0 != 0u) ? duGPs[flatGP * 2u + 0u] : cZero;
                df du0y = (P.hasDeltaU0 != 0u) ? duGPs[flatGP * 2u + 1u] : cZero;
                df dw1 = df_add(df_sub(wf1v, ws1v), df_mul(P.mu, du0x));
                df dw2 = df_add(df_sub(wf2v, ws2v), df_mul(P.mu, du0y));
                if (P.intPlastic == 0u) {
                    df dSq = df_add(df_mul(dw1, dw1), df_mul(dw2, dw2));
                    eInt = df_add(eInt, df_mul(fWt, df_mul(cHalf, df_mul(P.kInt, dSq))));
                    intT1 = df_mul(P.kInt, dw1);
                    intT2 = df_mul(P.kInt, dw2);
                } else {
                    df wp1 = (P.hasIntHist != 0u) ? df_make(intHistHi[flatGP], intHistLo[flatGP]) : cZero;
                    df wp2 = (P.hasIntHist != 0u) ? df_make(intHistHi[nTotalGP + flatGP], intHistLo[nTotalGP + flatGP]) : cZero;
                    df pO  = (P.hasIntHist != 0u) ? df_make(intHistHi[2u * nTotalGP + flatGP], intHistLo[2u * nTotalGP + flatGP]) : cZero;
                    SubSlipOut ir = eval_substrate_point_df(dw1, dw2, wp1, wp2, pO, P.kInt, P.intTauY, P.intHardH);
                    eInt = df_add(eInt, df_mul(fWt, ir.energy));
                    intT1 = ir.t1;
                    intT2 = ir.t2;
                }
                if (P.hasDeltaU0 != 0u) {
                    sFilm = df_add(sFilm, df_mul(fWt, df_add(df_mul(intT1, du0x), df_mul(intT2, du0y))));
                }
            }

            df bs0 = (P.hasSubLift != 0u) ? subLiftGPs[flatGP * 3u + 0u] : P.e0_11;
            df bs1 = (P.hasSubLift != 0u) ? subLiftGPs[flatGP * 3u + 1u] : P.e0_22;
            df bs2 = (P.hasSubLift != 0u) ? subLiftGPs[flatGP * 3u + 2u] : P.e0_g12;
            df ep11O = (P.hasSubHist != 0u) ? df_make(subHistHi[flatGP], subHistLo[flatGP]) : cZero;
            df ep22O = (P.hasSubHist != 0u) ? df_make(subHistHi[nTotalGP + flatGP], subHistLo[nTotalGP + flatGP]) : cZero;
            df gp12O = (P.hasSubHist != 0u) ? df_make(subHistHi[2u * nTotalGP + flatGP], subHistLo[2u * nTotalGP + flatGP]) : cZero;
            df spO   = (P.hasSubHist != 0u) ? df_make(subHistHi[3u * nTotalGP + flatGP], subHistLo[3u * nTotalGP + flatGP]) : cZero;

            SubJ2Out evS = eval_j2_substrate_df(
                df_add(df_mul(P.mu, bs0), ws1x),
                df_add(df_mul(P.mu, bs1), ws2y),
                df_add(df_mul(P.mu, bs2), df_add(ws1y, ws2x)),
                ep11O, ep22O, gp12O, spO,
                P.subLawMode,
                P.subE, P.subNu, P.subMu, P.subLam, P.subK3D, P.subYield, P.subHard,
                P.subElC00, P.subElC01, P.subElC22
            );
            eSub = df_add(eSub, df_mul(sWt, df_mul(P.etaEff, evS.energy)));
            sSub = df_add(sSub, df_mul(df_mul(sWt, P.areaRatio),
                                       df_add(df_add(df_mul(evS.sig11, bs0), df_mul(evS.sig22, bs1)), df_mul(evS.sig12, bs2))));

            df ss11 = df_mul(P.etaEff, evS.sig11);
            df ss22 = df_mul(P.etaEff, evS.sig22);
            df ss12 = df_mul(P.etaEff, evS.sig12);

            df fvkSS = df_add(df_mul(cHalf, df_add(df_mul(sig11, df_mul(wzx, wzx)), df_mul(sig22, df_mul(wzy, wzy)))),
                              df_mul(sig12, df_mul(wzx, wzy)));
            df dPsiDa = df_add(df_add(df_mul(dgDeg, ev.psiPlus),
                                      df_mul(dgBend, df_add(df_add(psiBend, psiShear), fvkSS))),
                               df_mul(df_mul(gcE, P.invCwEll), wEv.dw));
            df fvkX = df_mul(gBend, df_add(df_mul(sig11, wzx), df_mul(sig12, wzy)));
            df fvkY = df_mul(gBend, df_add(df_mul(sig12, wzx), df_mul(sig22, wzy)));

            for (int i = 0; i < 4; ++i) {
                df fu1 = df_add(df_add(df_mul(sig11, dNx[i]), df_mul(sig12, dNy[i])), df_mul(intT1, N_[i]));
                df fu2 = df_add(df_add(df_mul(sig22, dNy[i]), df_mul(sig12, dNx[i])), df_mul(intT2, N_[i]));
                df fwz = df_add(df_add(df_mul(fvkX, dNx[i]), df_mul(fvkY, dNy[i])), df_mul(fpOut.d1, N_[i]));
                df ftx = df_mul(gBend, df_add(df_mul(mom0, dNx[i]), df_mul(mom2, dNy[i])));
                df fty = df_mul(gBend, df_add(df_mul(mom1, dNy[i]), df_mul(mom2, dNx[i])));

                f_wf1[i] = df_add(f_wf1[i], df_mul(fWt, fu1));
                f_wf2[i] = df_add(f_wf2[i], df_mul(fWt, fu2));
                f_a[i]   = df_add(f_a[i],   df_mul(fWt, df_mul(dPsiDa, N_[i])));
                f_wz[i]  = df_add(f_wz[i],  df_mul(fWt, fwz));
                f_tx[i]  = df_add(f_tx[i],  df_mul(fWt, ftx));
                f_ty[i]  = df_add(f_ty[i],  df_mul(fWt, fty));

                df sc0 = df_sub(df_mul(sWt, df_add(df_mul(ss11, sNx[i]), df_mul(ss12, sNy[i]))),
                                df_mul(fWt, df_mul(intT1, sN_[i])));
                df sc1 = df_sub(df_mul(sWt, df_add(df_mul(ss22, sNy[i]), df_mul(ss12, sNx[i]))),
                                df_mul(fWt, df_mul(intT2, sN_[i])));
                f_ws1[i] = df_add(f_ws1[i], sc0);
                f_ws2[i] = df_add(f_ws2[i], sc1);
            }
        }

        // Exact adjoint MITC4 shear contribution
        f_wz[0] = df_add(f_wz[0], df_mul({ -0.5f, 0.0f }, df_add(accXiA, accEtD)));
        f_wz[1] = df_add(f_wz[1], df_sub(df_mul(cHalf, accXiA), df_mul(cHalf, accEtB)));
        f_wz[2] = df_add(f_wz[2], df_mul(cHalf, df_add(accXiC, accEtB)));
        f_wz[3] = df_add(f_wz[3], df_sub(df_mul(cHalf, accEtD), df_mul(cHalf, accXiC)));

        f_tx[0] = df_sub(f_tx[0], df_add(df_mul(dx01, accXiA), df_mul(dx03, accEtD)));
        f_tx[1] = df_sub(f_tx[1], df_add(df_mul(dx01, accXiA), df_mul(dx12, accEtB)));
        f_tx[2] = df_sub(f_tx[2], df_add(df_mul(dx32, accXiC), df_mul(dx12, accEtB)));
        f_tx[3] = df_sub(f_tx[3], df_add(df_mul(dx32, accXiC), df_mul(dx03, accEtD)));

        f_ty[0] = df_sub(f_ty[0], df_add(df_mul(dy01, accXiA), df_mul(dy03, accEtD)));
        f_ty[1] = df_sub(f_ty[1], df_add(df_mul(dy01, accXiA), df_mul(dy12, accEtB)));
        f_ty[2] = df_sub(f_ty[2], df_add(df_mul(dy32, accXiC), df_mul(dy12, accEtB)));
        f_ty[3] = df_sub(f_ty[3], df_add(df_mul(dy32, accXiC), df_mul(dy03, accEtD)));

        uint fOut = ei * 12u;
        uint sOut = ei * 8u;
        for (int i = 0; i < 4; ++i) {
            elemFilmForces[fOut + uint(i) * 3u + 0u]  = f_wf1[i];
            elemFilmForces[fOut + uint(i) * 3u + 1u]  = f_wf2[i];
            elemFilmForces[fOut + uint(i) * 3u + 2u]  = f_a[i];
            elemPlateForces[fOut + uint(i) * 3u + 0u] = f_wz[i];
            elemPlateForces[fOut + uint(i) * 3u + 1u] = f_tx[i];
            elemPlateForces[fOut + uint(i) * 3u + 2u] = f_ty[i];
            elemSubForces[sOut + uint(i) * 2u + 0u]   = f_ws1[i];
            elemSubForces[sOut + uint(i) * 2u + 1u]   = f_ws2[i];
        }
        uint scBase = ei * 8u;
        elemScalars[scBase + 0u] = eMem;
        elemScalars[scBase + 1u] = eBend;
        elemScalars[scBase + 2u] = ePerp;
        elemScalars[scBase + 3u] = eFrac;
        elemScalars[scBase + 4u] = eInt;
        elemScalars[scBase + 5u] = eSub;
        elemScalars[scBase + 6u] = sFilm;
        elemScalars[scBase + 7u] = sSub;
    }

    kernel void bk_gather_film_plate(
        device const uint* rowPtr [[buffer(0)]],
        device const uint* incSlot [[buffer(1)]],
        device const int4* filmDOFs [[buffer(2)]],
        device const int4* plateDOFs [[buffer(3)]],
        device const df* elemFilmForces [[buffer(4)]],
        device const df* elemPlateForces [[buffer(5)]],
        device float* gradHi [[buffer(6)]],
        device float* gradLo [[buffer(7)]],
        constant uint& nNodes [[buffer(8)]],
        constant uint& nPlanarDOFs [[buffer(9)]],
        uint nd [[thread_position_in_grid]]
    ) {
        if (nd >= nNodes) return;
        uint s = rowPtr[nd];
        uint e = rowPtr[nd + 1u];
        df f0={0,0}, f1={0,0}, f2={0,0};
        df p0={0,0}, p1={0,0}, p2={0,0};
        for (uint k = s; k < e; ++k) {
            uint off = incSlot[k] * 3u;
            f0 = df_add(f0, elemFilmForces[off + 0u]);
            f1 = df_add(f1, elemFilmForces[off + 1u]);
            f2 = df_add(f2, elemFilmForces[off + 2u]);
            p0 = df_add(p0, elemPlateForces[off + 0u]);
            p1 = df_add(p1, elemPlateForces[off + 1u]);
            p2 = df_add(p2, elemPlateForces[off + 2u]);
        }
        int4 fd = filmDOFs[nd];
        if (fd.x >= 0) { gradHi[fd.x] = f0.hi; gradLo[fd.x] = f0.lo; }
        if (fd.y >= 0) { gradHi[fd.y] = f1.hi; gradLo[fd.y] = f1.lo; }
        if (fd.z >= 0) { gradHi[fd.z] = f2.hi; gradLo[fd.z] = f2.lo; }

        int4 pd = plateDOFs[nd];
        if (pd.x >= 0) { uint idx = nPlanarDOFs + uint(pd.x); gradHi[idx] = p0.hi; gradLo[idx] = p0.lo; }
        if (pd.y >= 0) { uint idx = nPlanarDOFs + uint(pd.y); gradHi[idx] = p1.hi; gradLo[idx] = p1.lo; }
        if (pd.z >= 0) { uint idx = nPlanarDOFs + uint(pd.z); gradHi[idx] = p2.hi; gradLo[idx] = p2.lo; }
    }

    kernel void bk8d_reduce_scalars(
        device const df* elemScalars [[buffer(0)]], // 8 df per elem
        device df* groupPartials [[buffer(1)]],     // 8 df per threadgroup
        constant uint& nElems [[buffer(2)]],
        uint tid [[thread_position_in_threadgroup]],
        uint gid [[threadgroup_position_in_grid]],
        uint nGroups [[threadgroups_per_grid]],
        uint tgSize [[threads_per_threadgroup]]
    ) {
        threadgroup df sh0[256];
        threadgroup df sh1[256];
        threadgroup df sh2[256];
        threadgroup df sh3[256];
        threadgroup df sh4[256];
        threadgroup df sh5[256];
        threadgroup df sh6[256];
        threadgroup df sh7[256];

        df s0={0,0}, s1={0,0}, s2={0,0}, s3={0,0}, s4={0,0}, s5={0,0}, s6={0,0}, s7={0,0};
        uint totalStride = nGroups * tgSize;
        for (uint idx = gid * tgSize + tid; idx < nElems; idx += totalStride) {
            uint b = idx * 8u;
            s0 = df_add(s0, elemScalars[b + 0u]);
            s1 = df_add(s1, elemScalars[b + 1u]);
            s2 = df_add(s2, elemScalars[b + 2u]);
            s3 = df_add(s3, elemScalars[b + 3u]);
            s4 = df_add(s4, elemScalars[b + 4u]);
            s5 = df_add(s5, elemScalars[b + 5u]);
            s6 = df_add(s6, elemScalars[b + 6u]);
            s7 = df_add(s7, elemScalars[b + 7u]);
        }
        sh0[tid]=s0; sh1[tid]=s1; sh2[tid]=s2; sh3[tid]=s3;
        sh4[tid]=s4; sh5[tid]=s5; sh6[tid]=s6; sh7[tid]=s7;
        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint stride = tgSize >> 1; stride > 0u; stride >>= 1) {
            if (tid < stride) {
                sh0[tid] = df_add(sh0[tid], sh0[tid + stride]);
                sh1[tid] = df_add(sh1[tid], sh1[tid + stride]);
                sh2[tid] = df_add(sh2[tid], sh2[tid + stride]);
                sh3[tid] = df_add(sh3[tid], sh3[tid + stride]);
                sh4[tid] = df_add(sh4[tid], sh4[tid + stride]);
                sh5[tid] = df_add(sh5[tid], sh5[tid + stride]);
                sh6[tid] = df_add(sh6[tid], sh6[tid + stride]);
                sh7[tid] = df_add(sh7[tid], sh7[tid + stride]);
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }
        if (tid == 0u) {
            uint ob = gid * 8u;
            groupPartials[ob + 0u] = sh0[0];
            groupPartials[ob + 1u] = sh1[0];
            groupPartials[ob + 2u] = sh2[0];
            groupPartials[ob + 3u] = sh3[0];
            groupPartials[ob + 4u] = sh4[0];
            groupPartials[ob + 5u] = sh5[0];
            groupPartials[ob + 6u] = sh6[0];
            groupPartials[ob + 7u] = sh7[0];
        }
    }
    """#
}

// MARK: - Shared Upload Helpers

private func splitCode(for split: ElasticEnergySplit) -> UInt32? {
    switch split {
    case .isotropic: return 0
    case .cubic: return 1
    case .amor: return 2
    case .miehe: return 3
    case .cubicNoTension: return nil
    }
}

private func buildMeshCSRAndGPBuffers(
    device: MTLDevice,
    mesh: QuadMesh2D,
    includeAlpha: Bool
) -> (
    nodesBuf: MTLBuffer,
    dofsBuf: MTLBuffer,
    gpBuf: MTLBuffer,
    rowPtrBuf: MTLBuffer,
    incSlotBuf: MTLBuffer,
    liftBuf: MTLBuffer,
    duBuf: MTLBuffer
)? {
    let nElems = mesh.elements.count
    let nNodes = mesh.nNodes
    let npe = mesh.nodesPerElement
    let gpPerElem = mesh.gpPerElement
    let nGP = nElems * gpPerElem
    guard nElems > 0, nNodes > 0 else { return nil }

    guard let nodesBuf = device.makeBuffer(length: nElems * MemoryLayout<SIMD4<Int32>>.stride, options: .storageModeShared),
          let dofsBuf = device.makeBuffer(length: nNodes * MemoryLayout<SIMD4<Int32>>.stride, options: .storageModeShared),
          let gpBuf = device.makeBuffer(length: max(1, nGP) * 13 * MemoryLayout<DFHost>.stride, options: .storageModeShared),
          let rowPtrBuf = device.makeBuffer(length: (nNodes + 1) * MemoryLayout<UInt32>.stride, options: .storageModeShared),
          let incSlotBuf = device.makeBuffer(length: max(1, nElems * npe) * MemoryLayout<UInt32>.stride, options: .storageModeShared) else {
        return nil
    }

    let nPtr = nodesBuf.contents().bindMemory(to: SIMD4<Int32>.self, capacity: nElems)
    let gpPtr = gpBuf.contents().bindMemory(to: DFHost.self, capacity: max(1, nGP) * 13)
    var counts = [UInt32](repeating: 0, count: nNodes)

    for ei in 0..<nElems {
        let elem = mesh.elements[ei]
        let (a, b, c, d) = elem.nodes
        nPtr[ei] = SIMD4(Int32(a), Int32(b), Int32(c), Int32(d))
        counts[a] += 1; counts[b] += 1; counts[c] += 1
        if npe >= 4 && d >= 0 { counts[d] += 1 }

        let gpBase = ei * gpPerElem
        for g in 0..<gpPerElem {
            let gp = elem.gaussPoints[g]
            let off = (gpBase + g) * 13
            gpPtr[off + 0] = dfHost(gp.weight)
            gpPtr[off + 1] = dfHost(gp.n.0)
            gpPtr[off + 2] = dfHost(gp.n.1)
            gpPtr[off + 3] = dfHost(gp.n.2)
            gpPtr[off + 4] = dfHost(gp.n.3)
            gpPtr[off + 5] = dfHost(gp.dNdx.0)
            gpPtr[off + 6] = dfHost(gp.dNdx.1)
            gpPtr[off + 7] = dfHost(gp.dNdx.2)
            gpPtr[off + 8] = dfHost(gp.dNdx.3)
            gpPtr[off + 9] = dfHost(gp.dNdy.0)
            gpPtr[off + 10] = dfHost(gp.dNdy.1)
            gpPtr[off + 11] = dfHost(gp.dNdy.2)
            gpPtr[off + 12] = dfHost(gp.dNdy.3)
        }
    }

    let dPtr = dofsBuf.contents().bindMemory(to: SIMD4<Int32>.self, capacity: nNodes)
    if includeAlpha {
        for nd in 0..<nNodes {
            dPtr[nd] = SIMD4(Int32(mesh.u1DOF[nd]), Int32(mesh.u2DOF[nd]), Int32(mesh.alphaDOF[nd]), -1)
        }
    } else {
        for nd in 0..<nNodes {
            dPtr[nd] = SIMD4(Int32(mesh.u1SubDOF[nd]), Int32(mesh.u2SubDOF[nd]), -1, -1)
        }
    }

    let rPtr = rowPtrBuf.contents().bindMemory(to: UInt32.self, capacity: nNodes + 1)
    var acc: UInt32 = 0
    for nd in 0..<nNodes {
        rPtr[nd] = acc
        acc += counts[nd]
    }
    rPtr[nNodes] = acc

    var cursor = [UInt32](repeating: 0, count: nNodes)
    let iPtr = incSlotBuf.contents().bindMemory(to: UInt32.self, capacity: max(1, nElems * npe))
    for ei in 0..<nElems {
        let nds = mesh.elements[ei].nodes
        let slotBase = ei * 4
        let pos0 = Int(rPtr[nds.0] + cursor[nds.0]); cursor[nds.0] += 1; iPtr[pos0] = UInt32(slotBase + 0)
        let pos1 = Int(rPtr[nds.1] + cursor[nds.1]); cursor[nds.1] += 1; iPtr[pos1] = UInt32(slotBase + 1)
        let pos2 = Int(rPtr[nds.2] + cursor[nds.2]); cursor[nds.2] += 1; iPtr[pos2] = UInt32(slotBase + 2)
        if npe >= 4 && nds.3 >= 0 {
            let pos3 = Int(rPtr[nds.3] + cursor[nds.3]); cursor[nds.3] += 1; iPtr[pos3] = UInt32(slotBase + 3)
        }
    }

    let liftCount = (mesh.elemGPLiftingStrain != nil) ? nGP * 3 : 3
    let duCount = (mesh.elemGPInterfaceDeltaU0 != nil) ? nGP * 2 : 2
    guard let liftBuf = device.makeBuffer(length: liftCount * MemoryLayout<DFHost>.stride, options: .storageModeShared),
          let duBuf = device.makeBuffer(length: duCount * MemoryLayout<DFHost>.stride, options: .storageModeShared) else {
        return nil
    }
    let lPtr = liftBuf.contents().bindMemory(to: DFHost.self, capacity: liftCount)
    if let lift = mesh.elemGPLiftingStrain, lift.count == nGP {
        for idx in 0..<nGP {
            let v = lift[idx]
            lPtr[idx * 3 + 0] = dfHost(v.0)
            lPtr[idx * 3 + 1] = dfHost(v.1)
            lPtr[idx * 3 + 2] = dfHost(v.2)
        }
    } else {
        for i in 0..<liftCount { lPtr[i] = .zero }
    }

    let uPtr = duBuf.contents().bindMemory(to: DFHost.self, capacity: duCount)
    if let du = mesh.elemGPInterfaceDeltaU0, du.count == nGP {
        for idx in 0..<nGP {
            let v = du[idx]
            uPtr[idx * 2 + 0] = dfHost(v.0)
            uPtr[idx * 2 + 1] = dfHost(v.1)
        }
    } else {
        for i in 0..<duCount { uPtr[i] = .zero }
    }

    return (nodesBuf, dofsBuf, gpBuf, rowPtrBuf, incSlotBuf, liftBuf, duBuf)
}

@inline(__always)
private func uploadDoubleArrayAsSoADF(
    _ src: [Double],
    offset: Int,
    dstHi: UnsafeMutablePointer<Float>,
    dstLo: UnsafeMutablePointer<Float>,
    tmpHiD: inout [Double],
    tmpLoD: inout [Double]
) {
    let n = src.count
    guard n > 0 else { return }
    let pHi = dstHi + offset
    let pLo = dstLo + offset
    src.withUnsafeBufferPointer { sBuf in
        guard let sPtr = sBuf.baseAddress else { return }
        vDSP_vdpsp(sPtr, 1, pHi, 1, vDSP_Length(n))
        vDSP_vspdp(pHi, 1, &tmpHiD, 1, vDSP_Length(n))
        vDSP_vsubD(tmpHiD, 1, sPtr, 1, &tmpLoD, 1, vDSP_Length(n))
        vDSP_vdpsp(tmpLoD, 1, pLo, 1, vDSP_Length(n))
    }
}

@inline(__always)
private func sameArrayStorage(_ a: [Double], _ b: [Double]) -> Bool {
    guard a.count == b.count else { return false }
    if a.isEmpty { return true }
    let pa = a.withUnsafeBufferPointer { $0.baseAddress }
    let pb = b.withUnsafeBufferPointer { $0.baseAddress }
    return pa == pb
}

@inline(__always)
private func powerOfTwoThreadgroupSize(maxThreads: Int, cap: Int = 256) -> Int {
    let limit = max(1, min(cap, maxThreads))
    var p = 1
    while p * 2 <= limit { p *= 2 }
    return p
}

// MARK: - 3-DOF Metal Evaluator

internal final class MetalPhaseField3DEvaluator: @unchecked Sendable {
    private struct Params3DHost {
        var nElems: UInt32
        var nNodes: UInt32
        var nFree: UInt32
        var splitKind: UInt32
        var gKind: UInt32
        var polyActive: UInt32
        var nlSub: UInt32
        var hasSubHist: UInt32
        var hasCustomLift: UInt32
        var hasDeltaU0: UInt32
        var wKind: UInt32 = 0
        var nodesPerElem: UInt32 = 4
        var gpPerElem: UInt32 = 4
        var _pad1: UInt32 = 0

        var mu: DFHost
        var lameLam: DFHost
        var shearG: DFHost
        var bulkK2D: DFHost
        var kRes: DFHost
        var invCwEll: DFHost
        var ellOverCw: DFHost
        var kFound: DFHost
        var tauY: DFHost
        var hardH: DFHost
        var e0_11: DFHost
        var e0_22: DFHost
        var e0_g12: DFHost
        var dmgP0: DFHost
        var dmgP1: DFHost
        var dmgP2: DFHost
        var dmgP3: DFHost
        var dmgG1At0: DFHost
        var dmgG2At0: DFHost
        var dmgG2At1: DFHost
    }

    private let ctx: MetalPhaseFieldContext
    private let lock = NSLock()

    let nElems: Int
    let nNodes: Int
    let nFree: Int
    let gpPerElem: Int
    let splitCodeVal: UInt32
    let usesSubHist: Bool
    let nGroups: Int
    let tgRed: Int

    private let nodesBuf: MTLBuffer
    private let dofsBuf: MTLBuffer
    private let gpBuf: MTLBuffer
    private let rowPtrBuf: MTLBuffer
    private let incSlotBuf: MTLBuffer
    private let liftBuf: MTLBuffer
    private let duBuf: MTLBuffer
    private let gcElemBuf: MTLBuffer
    private let elemGrainBuf: MTLBuffer
    private let grainVoigtBuf: MTLBuffer

    private let zHiBuf: MTLBuffer
    private let zLoBuf: MTLBuffer
    private let histHiBuf: MTLBuffer
    private let histLoBuf: MTLBuffer
    private let elemForceBuf: MTLBuffer
    private let elemScalarBuf: MTLBuffer
    private let groupPartialBuf: MTLBuffer
    private let gradHiBuf: MTLBuffer
    private let gradLoBuf: MTLBuffer

    private var tmpHiD: [Double]
    private var tmpLoD: [Double]
    private var cachedHist: SubstratePlasticHistory? = nil
    private var baseParams: Params3DHost

    init?(model: PhaseFieldFracture2DModel) {
        guard let ctx = MetalPhaseFieldContext.shared,
              let sCode = splitCode(for: model.material.split),
              model.mesh.elements.count > 0,
              model.mesh.nFree > 0,
              let topo = buildMeshCSRAndGPBuffers(device: ctx.device, mesh: model.mesh, includeAlpha: true) else {
            return nil
        }

        let nElems = model.mesh.elements.count
        let nNodes = model.mesh.nNodes
        let nFree = model.mesh.nFree
        let gpPerElem = model.mesh.gpPerElement
        let nGP = nElems * gpPerElem
        let tgRed = powerOfTwoThreadgroupSize(maxThreads: ctx.pso3DReduce.maxTotalThreadsPerThreadgroup)
        let nGroups = min(256, max(1, (nElems + tgRed - 1) / tgRed))

        guard let gcBuf = ctx.device.makeBuffer(length: nElems * MemoryLayout<DFHost>.stride, options: .storageModeShared) else {
            return nil
        }
        let gPtr = gcBuf.contents().bindMemory(to: DFHost.self, capacity: nElems)
        for ei in 0..<nElems { gPtr[ei] = dfHost(model.gcElem[ei]) }

        let polyActive = model.hasPolycrystalElasticContrast
        let nGrains = max(1, polyActive ? model.grainMaterials.count : 1)
        let egCount = polyActive ? nElems : 1
        guard let egBuf = ctx.device.makeBuffer(length: egCount * MemoryLayout<UInt32>.stride, options: .storageModeShared),
              let gvBuf = ctx.device.makeBuffer(length: nGrains * 6 * MemoryLayout<DFHost>.stride, options: .storageModeShared) else {
            return nil
        }
        let egPtr = egBuf.contents().bindMemory(to: UInt32.self, capacity: egCount)
        if polyActive {
            for ei in 0..<nElems { egPtr[ei] = UInt32(model.elemGrain[ei]) }
        } else {
            egPtr[0] = 0
        }
        let gvPtr = gvBuf.contents().bindMemory(to: DFHost.self, capacity: nGrains * 6)
        let mats = polyActive ? model.grainMaterials : [model.material]
        for gIdx in 0..<nGrains {
            let v = mats[gIdx].cubicVoigt
            gvPtr[gIdx * 6 + 0] = dfHost(v.c00)
            gvPtr[gIdx * 6 + 1] = dfHost(v.c01)
            gvPtr[gIdx * 6 + 2] = dfHost(v.c02)
            gvPtr[gIdx * 6 + 3] = dfHost(v.c11)
            gvPtr[gIdx * 6 + 4] = dfHost(v.c12)
            gvPtr[gIdx * 6 + 5] = dfHost(v.c22)
        }

        let histLen = max(1, model.usesPlasticSubstrateHistory ? 3 * nGP : 1)
        guard let zHiBuf = ctx.device.makeBuffer(length: nFree * MemoryLayout<Float>.stride, options: .storageModeShared),
              let zLoBuf = ctx.device.makeBuffer(length: nFree * MemoryLayout<Float>.stride, options: .storageModeShared),
              let hHiBuf = ctx.device.makeBuffer(length: histLen * MemoryLayout<Float>.stride, options: .storageModeShared),
              let hLoBuf = ctx.device.makeBuffer(length: histLen * MemoryLayout<Float>.stride, options: .storageModeShared),
              let efBuf = ctx.device.makeBuffer(length: nElems * 12 * MemoryLayout<DFHost>.stride, options: .storageModePrivate),
              let esBuf = ctx.device.makeBuffer(length: nElems * 4 * MemoryLayout<DFHost>.stride, options: .storageModePrivate),
              let gpPartBuf = ctx.device.makeBuffer(length: nGroups * 4 * MemoryLayout<DFHost>.stride, options: .storageModeShared),
              let gHiBuf = ctx.device.makeBuffer(length: nFree * MemoryLayout<Float>.stride, options: .storageModeShared),
              let gLoBuf = ctx.device.makeBuffer(length: nFree * MemoryLayout<Float>.stride, options: .storageModeShared) else {
            return nil
        }

        self.ctx = ctx
        self.nElems = nElems
        self.nNodes = nNodes
        self.nFree = nFree
        self.gpPerElem = gpPerElem
        self.splitCodeVal = sCode
        self.usesSubHist = model.usesPlasticSubstrateHistory
        self.nGroups = nGroups
        self.tgRed = tgRed
        self.nodesBuf = topo.nodesBuf
        self.dofsBuf = topo.dofsBuf
        self.gpBuf = topo.gpBuf
        self.rowPtrBuf = topo.rowPtrBuf
        self.incSlotBuf = topo.incSlotBuf
        self.liftBuf = topo.liftBuf
        self.duBuf = topo.duBuf
        self.gcElemBuf = gcBuf
        self.elemGrainBuf = egBuf
        self.grainVoigtBuf = gvBuf
        self.zHiBuf = zHiBuf
        self.zLoBuf = zLoBuf
        self.histHiBuf = hHiBuf
        self.histLoBuf = hLoBuf
        self.elemForceBuf = efBuf
        self.elemScalarBuf = esBuf
        self.groupPartialBuf = gpPartBuf
        self.gradHiBuf = gHiBuf
        self.gradLoBuf = gLoBuf

        let bufCap = max(nFree, model.usesPlasticSubstrateHistory ? nGP : 1)
        self.tmpHiD = [Double](repeating: 0.0, count: bufCap)
        self.tmpLoD = [Double](repeating: 0.0, count: bufCap)

        let dmgDesc = model.damageLaw.gpuDescriptor
        let cwVal = model.damageLaw.cw
        self.baseParams = Params3DHost(
            nElems: UInt32(nElems),
            nNodes: UInt32(nNodes),
            nFree: UInt32(nFree),
            splitKind: sCode,
            gKind: dmgDesc.gKind,
            polyActive: polyActive ? 1 : 0,
            nlSub: model.hasNonlinearSubstrate ? 1 : 0,
            hasSubHist: 0,
            hasCustomLift: (model.mesh.elemGPLiftingStrain?.count == nGP) ? 1 : 0,
            hasDeltaU0: (model.mesh.elemGPInterfaceDeltaU0?.count == nGP) ? 1 : 0,
            wKind: dmgDesc.wKind,
            nodesPerElem: UInt32(model.mesh.nodesPerElement),
            gpPerElem: UInt32(gpPerElem),
            mu: .zero,
            lameLam: dfHost(model.material.lameLambda),
            shearG: dfHost(model.material.shearG),
            bulkK2D: dfHost(model.material.bulkK2D),
            kRes: dfHost(model.kRes),
            invCwEll: dfHost(1.0 / (cwVal * model.ell)),
            ellOverCw: dfHost(model.ell / cwVal),
            kFound: dfHost(model.kFound),
            tauY: dfHost(model.substrateYieldStress),
            hardH: dfHost(model.substrateHardeningH),
            e0_11: dfHost(model.e0_11),
            e0_22: dfHost(model.e0_22),
            e0_g12: dfHost(model.e0_g12),
            dmgP0: dfHost(dmgDesc.p0),
            dmgP1: dfHost(dmgDesc.p1),
            dmgP2: dfHost(dmgDesc.p2),
            dmgP3: dfHost(dmgDesc.p3),
            dmgG1At0: dfHost(dmgDesc.g1At0),
            dmgG2At0: dfHost(dmgDesc.g2At0),
            dmgG2At1: dfHost(dmgDesc.g2At1)
        )
    }

    func evaluate(
        zFree: [Double],
        mu: Double,
        substrateHistory: SubstratePlasticHistory?,
        gradAccum: inout [Double],
        cpuOverlap: (inout [Double]) -> Void
    ) -> (energyElastic: Double, energyFrac: Double, energySub: Double, sigmaMac: Double)? {
        guard zFree.count == nFree, gradAccum.count == nFree else { return nil }
        lock.lock()
        defer { lock.unlock() }

        let zHiPtr = zHiBuf.contents().bindMemory(to: Float.self, capacity: nFree)
        let zLoPtr = zLoBuf.contents().bindMemory(to: Float.self, capacity: nFree)
        uploadDoubleArrayAsSoADF(zFree, offset: 0, dstHi: zHiPtr, dstLo: zLoPtr, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)

        var params = baseParams
        params.mu = dfHost(mu)
        let nGP = nElems * gpPerElem
        if usesSubHist, let sh = substrateHistory,
           sh.wp1.count == nGP && sh.wp2.count == nGP && sh.p.count == nGP {
            params.hasSubHist = 1
            let hHi = histHiBuf.contents().bindMemory(to: Float.self, capacity: 3 * nGP)
            let hLo = histLoBuf.contents().bindMemory(to: Float.self, capacity: 3 * nGP)
            if let prev = cachedHist,
               sameArrayStorage(prev.wp1, sh.wp1),
               sameArrayStorage(prev.wp2, sh.wp2),
               sameArrayStorage(prev.p, sh.p) {
                // Already resident in shared MTLBuffer
            } else {
                uploadDoubleArrayAsSoADF(sh.wp1, offset: 0, dstHi: hHi, dstLo: hLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                uploadDoubleArrayAsSoADF(sh.wp2, offset: nGP, dstHi: hHi, dstLo: hLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                uploadDoubleArrayAsSoADF(sh.p, offset: 2 * nGP, dstHi: hHi, dstLo: hLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                cachedHist = sh
            }
        } else {
            params.hasSubHist = 0
        }

        guard let cb = ctx.commandQueue.makeCommandBuffer(),
              let enc = cb.makeComputeCommandEncoder() else {
            return nil
        }

        enc.setComputePipelineState(ctx.pso3DElem)
        enc.setBuffer(nodesBuf, offset: 0, index: 0)
        enc.setBuffer(dofsBuf, offset: 0, index: 1)
        enc.setBuffer(gpBuf, offset: 0, index: 2)
        enc.setBuffer(gcElemBuf, offset: 0, index: 3)
        enc.setBuffer(elemGrainBuf, offset: 0, index: 4)
        enc.setBuffer(grainVoigtBuf, offset: 0, index: 5)
        enc.setBuffer(zHiBuf, offset: 0, index: 6)
        enc.setBuffer(zLoBuf, offset: 0, index: 7)
        enc.setBuffer(liftBuf, offset: 0, index: 8)
        enc.setBuffer(duBuf, offset: 0, index: 9)
        enc.setBuffer(histHiBuf, offset: 0, index: 10)
        enc.setBuffer(histLoBuf, offset: 0, index: 11)
        enc.setBuffer(elemForceBuf, offset: 0, index: 12)
        enc.setBuffer(elemScalarBuf, offset: 0, index: 13)
        enc.setBytes(&params, length: MemoryLayout<Params3DHost>.stride, index: 14)
        let tgElem = min(256, ctx.pso3DElem.maxTotalThreadsPerThreadgroup)
        enc.dispatchThreads(
            MTLSize(width: nElems, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: tgElem, height: 1, depth: 1)
        )

        enc.setComputePipelineState(ctx.pso3DGather)
        enc.setBuffer(rowPtrBuf, offset: 0, index: 0)
        enc.setBuffer(incSlotBuf, offset: 0, index: 1)
        enc.setBuffer(dofsBuf, offset: 0, index: 2)
        enc.setBuffer(elemForceBuf, offset: 0, index: 3)
        enc.setBuffer(gradHiBuf, offset: 0, index: 4)
        enc.setBuffer(gradLoBuf, offset: 0, index: 5)
        var nNodesU = UInt32(nNodes)
        enc.setBytes(&nNodesU, length: MemoryLayout<UInt32>.stride, index: 6)
        let tgGather = min(256, ctx.pso3DGather.maxTotalThreadsPerThreadgroup)
        enc.dispatchThreads(
            MTLSize(width: nNodes, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: tgGather, height: 1, depth: 1)
        )

        enc.setComputePipelineState(ctx.pso3DReduce)
        enc.setBuffer(elemScalarBuf, offset: 0, index: 0)
        enc.setBuffer(groupPartialBuf, offset: 0, index: 1)
        var nElemsU = UInt32(nElems)
        enc.setBytes(&nElemsU, length: MemoryLayout<UInt32>.stride, index: 2)
        enc.dispatchThreadgroups(
            MTLSize(width: nGroups, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: tgRed, height: 1, depth: 1)
        )

        enc.endEncoding()
        cb.commit()

        // Overlap constant linear sparse matVec on CPU while GPU executes kernels
        cpuOverlap(&gradAccum)

        cb.waitUntilCompleted()
        guard cb.status == .completed else { return nil }

        let pPtr = groupPartialBuf.contents().bindMemory(to: DFHost.self, capacity: nGroups * 4)
        var eEl = 0.0, eFr = 0.0, eSub = 0.0, sMac = 0.0
        for g in 0..<nGroups {
            let b = g * 4
            eEl  += Double(pPtr[b + 0].hi) + Double(pPtr[b + 0].lo)
            eFr  += Double(pPtr[b + 1].hi) + Double(pPtr[b + 1].lo)
            eSub += Double(pPtr[b + 2].hi) + Double(pPtr[b + 2].lo)
            sMac += Double(pPtr[b + 3].hi) + Double(pPtr[b + 3].lo)
        }
        guard eEl.isFinite, eFr.isFinite, eSub.isFinite, sMac.isFinite else { return nil }

        let gHi = gradHiBuf.contents().bindMemory(to: Float.self, capacity: nFree)
        let gLo = gradLoBuf.contents().bindMemory(to: Float.self, capacity: nFree)
        tmpHiD.withUnsafeMutableBufferPointer { hiBuf in
            tmpLoD.withUnsafeMutableBufferPointer { loBuf in
                guard let hiPtr = hiBuf.baseAddress, let loPtr = loBuf.baseAddress else { return }
                vDSP_vspdp(gHi, 1, hiPtr, 1, vDSP_Length(nFree))
                vDSP_vspdp(gLo, 1, loPtr, 1, vDSP_Length(nFree))
                vDSP_vaddD(hiPtr, 1, loPtr, 1, hiPtr, 1, vDSP_Length(nFree))
                gradAccum.withUnsafeMutableBufferPointer { dst in
                    guard let dstPtr = dst.baseAddress else { return }
                    vDSP_vaddD(dstPtr, 1, hiPtr, 1, dstPtr, 1, vDSP_Length(nFree))
                }
            }
        }

        return (eEl, eFr, eSub, sMac)
    }
}

// MARK: - 5-DOF Coupled Bilayer Metal Evaluator

internal final class MetalBilayer5DEvaluator: @unchecked Sendable {
    private struct Params5DHost {
        var nElems: UInt32
        var nFilmNodes: UInt32
        var nSubNodes: UInt32
        var nFilmDOFs: UInt32
        var splitKind: UInt32
        var gKind: UInt32
        var polyActive: UInt32
        var intPlastic: UInt32
        var hasIntHist: UInt32
        var subLawMode: UInt32
        var hasSubHist: UInt32
        var hasFilmLift: UInt32
        var hasSubLift: UInt32
        var hasDeltaU0: UInt32
        var wKind: UInt32 = 0
        var nodesPerElem: UInt32 = 4
        var gpPerElem: UInt32 = 4
        var _pad1: UInt32 = 0

        var mu: DFHost
        var lameLam: DFHost
        var shearG: DFHost
        var bulkK2D: DFHost
        var kRes: DFHost
        var invCwEll: DFHost
        var ellOverCw: DFHost
        var kInt: DFHost
        var intTauY: DFHost
        var intHardH: DFHost
        var etaEff: DFHost
        var areaRatio: DFHost
        var subE: DFHost
        var subNu: DFHost
        var subMu: DFHost
        var subLam: DFHost
        var subK3D: DFHost
        var subYield: DFHost
        var subHard: DFHost
        var subElC00: DFHost
        var subElC01: DFHost
        var subElC22: DFHost
        var e0_11: DFHost
        var e0_22: DFHost
        var e0_g12: DFHost
        var dmgP0: DFHost
        var dmgP1: DFHost
        var dmgP2: DFHost
        var dmgP3: DFHost
        var dmgG1At0: DFHost
        var dmgG2At0: DFHost
        var dmgG2At1: DFHost
    }

    private let ctx: MetalPhaseFieldContext
    private let lock = NSLock()

    let nElems: Int
    let gpPerElem: Int
    let nFilmNodes: Int
    let nSubNodes: Int
    let nFilmDOFs: Int
    let nSubDOFs: Int
    let nFree: Int
    let usesIntHist: Bool
    let usesSubHist: Bool
    let nGroups: Int
    let tgRed: Int

    private let filmNodesBuf: MTLBuffer
    private let filmDOFsBuf: MTLBuffer
    private let filmGPBuf: MTLBuffer
    private let filmRowPtrBuf: MTLBuffer
    private let filmIncSlotBuf: MTLBuffer
    private let filmLiftBuf: MTLBuffer
    private let duBuf: MTLBuffer

    private let subNodesBuf: MTLBuffer
    private let subDOFsBuf: MTLBuffer
    private let subGPBuf: MTLBuffer
    private let subRowPtrBuf: MTLBuffer
    private let subIncSlotBuf: MTLBuffer
    private let subLiftBuf: MTLBuffer

    private let gcElemBuf: MTLBuffer
    private let elemGrainBuf: MTLBuffer
    private let grainVoigtBuf: MTLBuffer

    private let zHiBuf: MTLBuffer
    private let zLoBuf: MTLBuffer
    private let intHistHiBuf: MTLBuffer
    private let intHistLoBuf: MTLBuffer
    private let subHistHiBuf: MTLBuffer
    private let subHistLoBuf: MTLBuffer
    private let elemFilmForceBuf: MTLBuffer
    private let elemSubForceBuf: MTLBuffer
    private let elemScalarBuf: MTLBuffer
    private let groupPartialBuf: MTLBuffer
    private let gradHiBuf: MTLBuffer
    private let gradLoBuf: MTLBuffer

    private var tmpHiD: [Double]
    private var tmpLoD: [Double]
    private var cachedIntHist: SubstratePlasticHistory? = nil
    private var cachedSubHist: J2PlasticHistory2D? = nil
    private var baseParams: Params5DHost

    init?(model: BilayerFracture2DModel) {
        guard model.isMatchedConformal,
              model.film.mesh.elementTopology == model.subMesh.elementTopology,
              model.film.mesh.gpPerElement == model.subMesh.gpPerElement,
              let ctx = MetalPhaseFieldContext.shared,
              let sCode = splitCode(for: model.film.material.split),
              model.film.mesh.elements.count > 0,
              model.subMesh.elements.count == model.film.mesh.elements.count,
              model.nFreeDOFs > 0,
              let fTopo = buildMeshCSRAndGPBuffers(device: ctx.device, mesh: model.film.mesh, includeAlpha: true),
              let sTopo = buildMeshCSRAndGPBuffers(device: ctx.device, mesh: model.subMesh, includeAlpha: false) else {
            return nil
        }

        let nElems = model.film.mesh.elements.count
        let gpPerElem = model.film.mesh.gpPerElement
        let nGP = nElems * gpPerElem
        let nFree = model.nFreeDOFs
        let tgRed = powerOfTwoThreadgroupSize(maxThreads: ctx.pso5DReduce.maxTotalThreadsPerThreadgroup)
        let nGroups = min(256, max(1, (nElems + tgRed - 1) / tgRed))

        guard let gcBuf = ctx.device.makeBuffer(length: nElems * MemoryLayout<DFHost>.stride, options: .storageModeShared) else {
            return nil
        }
        let gPtr = gcBuf.contents().bindMemory(to: DFHost.self, capacity: nElems)
        for ei in 0..<nElems { gPtr[ei] = dfHost(model.film.gcElem[ei]) }

        let polyActive = model.film.hasPolycrystalElasticContrast
        let nGrains = max(1, polyActive ? model.film.grainMaterials.count : 1)
        let egCount = polyActive ? nElems : 1
        guard let egBuf = ctx.device.makeBuffer(length: egCount * MemoryLayout<UInt32>.stride, options: .storageModeShared),
              let gvBuf = ctx.device.makeBuffer(length: nGrains * 6 * MemoryLayout<DFHost>.stride, options: .storageModeShared) else {
            return nil
        }
        let egPtr = egBuf.contents().bindMemory(to: UInt32.self, capacity: egCount)
        if polyActive {
            for ei in 0..<nElems { egPtr[ei] = UInt32(model.film.elemGrain[ei]) }
        } else {
            egPtr[0] = 0
        }
        let gvPtr = gvBuf.contents().bindMemory(to: DFHost.self, capacity: nGrains * 6)
        let mats = polyActive ? model.film.grainMaterials : [model.film.material]
        for gIdx in 0..<nGrains {
            let v = mats[gIdx].cubicVoigt
            gvPtr[gIdx * 6 + 0] = dfHost(v.c00)
            gvPtr[gIdx * 6 + 1] = dfHost(v.c01)
            gvPtr[gIdx * 6 + 2] = dfHost(v.c02)
            gvPtr[gIdx * 6 + 3] = dfHost(v.c11)
            gvPtr[gIdx * 6 + 4] = dfHost(v.c12)
            gvPtr[gIdx * 6 + 5] = dfHost(v.c22)
        }

        let iHistLen = max(1, model.usesPlasticSubstrateHistory ? 3 * nGP : 1)
        let sHistLen = max(1, model.substrate.isPlastic ? 4 * nGP : 1)
        guard let zHiBuf = ctx.device.makeBuffer(length: nFree * MemoryLayout<Float>.stride, options: .storageModeShared),
              let zLoBuf = ctx.device.makeBuffer(length: nFree * MemoryLayout<Float>.stride, options: .storageModeShared),
              let ihHiBuf = ctx.device.makeBuffer(length: iHistLen * MemoryLayout<Float>.stride, options: .storageModeShared),
              let ihLoBuf = ctx.device.makeBuffer(length: iHistLen * MemoryLayout<Float>.stride, options: .storageModeShared),
              let shHiBuf = ctx.device.makeBuffer(length: sHistLen * MemoryLayout<Float>.stride, options: .storageModeShared),
              let shLoBuf = ctx.device.makeBuffer(length: sHistLen * MemoryLayout<Float>.stride, options: .storageModeShared),
              let effBuf = ctx.device.makeBuffer(length: nElems * 12 * MemoryLayout<DFHost>.stride, options: .storageModePrivate),
              let esfBuf = ctx.device.makeBuffer(length: nElems * 8 * MemoryLayout<DFHost>.stride, options: .storageModePrivate),
              let esBuf = ctx.device.makeBuffer(length: nElems * 6 * MemoryLayout<DFHost>.stride, options: .storageModePrivate),
              let gpPartBuf = ctx.device.makeBuffer(length: nGroups * 6 * MemoryLayout<DFHost>.stride, options: .storageModeShared),
              let gHiBuf = ctx.device.makeBuffer(length: nFree * MemoryLayout<Float>.stride, options: .storageModeShared),
              let gLoBuf = ctx.device.makeBuffer(length: nFree * MemoryLayout<Float>.stride, options: .storageModeShared) else {
            return nil
        }

        self.ctx = ctx
        self.nElems = nElems
        self.gpPerElem = gpPerElem
        self.nFilmNodes = model.film.mesh.nNodes
        self.nSubNodes = model.subMesh.nNodes
        self.nFilmDOFs = model.nFilmDOFs
        self.nSubDOFs = model.nSubDOFs
        self.nFree = nFree
        self.usesIntHist = model.usesPlasticSubstrateHistory
        self.usesSubHist = model.substrate.isPlastic
        self.nGroups = nGroups
        self.tgRed = tgRed

        self.filmNodesBuf = fTopo.nodesBuf
        self.filmDOFsBuf = fTopo.dofsBuf
        self.filmGPBuf = fTopo.gpBuf
        self.filmRowPtrBuf = fTopo.rowPtrBuf
        self.filmIncSlotBuf = fTopo.incSlotBuf
        self.filmLiftBuf = fTopo.liftBuf
        self.duBuf = fTopo.duBuf

        self.subNodesBuf = sTopo.nodesBuf
        self.subDOFsBuf = sTopo.dofsBuf
        self.subGPBuf = sTopo.gpBuf
        self.subRowPtrBuf = sTopo.rowPtrBuf
        self.subIncSlotBuf = sTopo.incSlotBuf
        self.subLiftBuf = sTopo.liftBuf

        self.gcElemBuf = gcBuf
        self.elemGrainBuf = egBuf
        self.grainVoigtBuf = gvBuf
        self.zHiBuf = zHiBuf
        self.zLoBuf = zLoBuf
        self.intHistHiBuf = ihHiBuf
        self.intHistLoBuf = ihLoBuf
        self.subHistHiBuf = shHiBuf
        self.subHistLoBuf = shLoBuf
        self.elemFilmForceBuf = effBuf
        self.elemSubForceBuf = esfBuf
        self.elemScalarBuf = esBuf
        self.groupPartialBuf = gpPartBuf
        self.gradHiBuf = gHiBuf
        self.gradLoBuf = gLoBuf

        let bufCap = max(nFree, max(iHistLen > 1 ? nGP : 1, sHistLen > 1 ? nGP : 1))
        self.tmpHiD = [Double](repeating: 0.0, count: bufCap)
        self.tmpLoD = [Double](repeating: 0.0, count: bufCap)

        let subLawMode: UInt32
        if !model.substrate.isPlastic {
            subLawMode = 0
        } else {
            subLawMode = (model.substrate.planeKind == .planeStrain) ? 1 : 2
        }
        let elV = model.substrate.elasticVoigt

        let dmgDesc = model.film.damageLaw.gpuDescriptor
        let cwVal = model.film.damageLaw.cw
        self.baseParams = Params5DHost(
            nElems: UInt32(nElems),
            nFilmNodes: UInt32(model.film.mesh.nNodes),
            nSubNodes: UInt32(model.subMesh.nNodes),
            nFilmDOFs: UInt32(model.nFilmDOFs),
            splitKind: sCode,
            gKind: dmgDesc.gKind,
            polyActive: polyActive ? 1 : 0,
            intPlastic: (model.interfacePlasticity != .linearElastic) ? 1 : 0,
            hasIntHist: 0,
            subLawMode: subLawMode,
            hasSubHist: 0,
            hasFilmLift: (model.film.mesh.elemGPLiftingStrain?.count == nGP) ? 1 : 0,
            hasSubLift: (model.subMesh.elemGPLiftingStrain?.count == nGP) ? 1 : 0,
            hasDeltaU0: (model.film.mesh.elemGPInterfaceDeltaU0?.count == nGP) ? 1 : 0,
            wKind: dmgDesc.wKind,
            nodesPerElem: UInt32(model.film.mesh.nodesPerElement),
            gpPerElem: UInt32(gpPerElem),
            mu: .zero,
            lameLam: dfHost(model.film.material.lameLambda),
            shearG: dfHost(model.film.material.shearG),
            bulkK2D: dfHost(model.film.material.bulkK2D),
            kRes: dfHost(model.film.kRes),
            invCwEll: dfHost(1.0 / (cwVal * model.film.ell)),
            ellOverCw: dfHost(model.film.ell / cwVal),
            kInt: dfHost(model.kInt),
            intTauY: dfHost(model.interfaceYieldStress),
            intHardH: dfHost(model.interfaceHardeningH),
            etaEff: dfHost(model.substrate.thicknessRatio * model.subAreaRatio),
            areaRatio: dfHost(model.subAreaRatio),
            subE: dfHost(model.substrate.youngE),
            subNu: dfHost(model.substrate.poissonNu),
            subMu: dfHost(model.substrate.shearMu),
            subLam: dfHost(model.substrate.lameLambda),
            subK3D: dfHost(model.substrate.bulkK3D),
            subYield: dfHost(model.substrate.yieldStress),
            subHard: dfHost(model.substrate.hardeningH),
            subElC00: dfHost(elV.c00),
            subElC01: dfHost(elV.c01),
            subElC22: dfHost(elV.c22),
            e0_11: dfHost(model.film.e0_11),
            e0_22: dfHost(model.film.e0_22),
            e0_g12: dfHost(model.film.e0_g12),
            dmgP0: dfHost(dmgDesc.p0),
            dmgP1: dfHost(dmgDesc.p1),
            dmgP2: dfHost(dmgDesc.p2),
            dmgP3: dfHost(dmgDesc.p3),
            dmgG1At0: dfHost(dmgDesc.g1At0),
            dmgG2At0: dfHost(dmgDesc.g2At0),
            dmgG2At1: dfHost(dmgDesc.g2At1)
        )
    }

    func evaluate(
        zFree: [Double],
        mu: Double,
        subPlasticHistory: J2PlasticHistory2D?,
        intSlipHistory: SubstratePlasticHistory?,
        gradAccum: inout [Double],
        cpuOverlap: (inout [Double]) -> Void
    ) -> (energyFilmEl: Double, energyFrac: Double, energyInt: Double, energySub: Double, sigmaFilm: Double, sigmaSub: Double)? {
        guard zFree.count == nFree, gradAccum.count == nFree else { return nil }
        lock.lock()
        defer { lock.unlock() }

        let zHiPtr = zHiBuf.contents().bindMemory(to: Float.self, capacity: nFree)
        let zLoPtr = zLoBuf.contents().bindMemory(to: Float.self, capacity: nFree)
        uploadDoubleArrayAsSoADF(zFree, offset: 0, dstHi: zHiPtr, dstLo: zLoPtr, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)

        var params = baseParams
        params.mu = dfHost(mu)
        let nGP = nElems * gpPerElem

        if usesIntHist, let ih = intSlipHistory,
           ih.wp1.count == nGP && ih.wp2.count == nGP && ih.p.count == nGP {
            params.hasIntHist = 1
            let ihHi = intHistHiBuf.contents().bindMemory(to: Float.self, capacity: 3 * nGP)
            let ihLo = intHistLoBuf.contents().bindMemory(to: Float.self, capacity: 3 * nGP)
            if let prev = cachedIntHist,
               sameArrayStorage(prev.wp1, ih.wp1),
               sameArrayStorage(prev.wp2, ih.wp2),
               sameArrayStorage(prev.p, ih.p) {
                // Already cached
            } else {
                uploadDoubleArrayAsSoADF(ih.wp1, offset: 0, dstHi: ihHi, dstLo: ihLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                uploadDoubleArrayAsSoADF(ih.wp2, offset: nGP, dstHi: ihHi, dstLo: ihLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                uploadDoubleArrayAsSoADF(ih.p, offset: 2 * nGP, dstHi: ihHi, dstLo: ihLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                cachedIntHist = ih
            }
        } else {
            params.hasIntHist = 0
        }

        if usesSubHist, let sh = subPlasticHistory,
           sh.ep11.count == nGP && sh.ep22.count == nGP && sh.gp12.count == nGP && sh.p.count == nGP {
            params.hasSubHist = 1
            let shHi = subHistHiBuf.contents().bindMemory(to: Float.self, capacity: 4 * nGP)
            let shLo = subHistLoBuf.contents().bindMemory(to: Float.self, capacity: 4 * nGP)
            if let prev = cachedSubHist,
               sameArrayStorage(prev.ep11, sh.ep11),
               sameArrayStorage(prev.ep22, sh.ep22),
               sameArrayStorage(prev.gp12, sh.gp12),
               sameArrayStorage(prev.p, sh.p) {
                // Already cached
            } else {
                uploadDoubleArrayAsSoADF(sh.ep11, offset: 0, dstHi: shHi, dstLo: shLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                uploadDoubleArrayAsSoADF(sh.ep22, offset: nGP, dstHi: shHi, dstLo: shLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                uploadDoubleArrayAsSoADF(sh.gp12, offset: 2 * nGP, dstHi: shHi, dstLo: shLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                uploadDoubleArrayAsSoADF(sh.p, offset: 3 * nGP, dstHi: shHi, dstLo: shLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                cachedSubHist = sh
            }
        } else {
            params.hasSubHist = 0
        }

        guard let cb = ctx.commandQueue.makeCommandBuffer(),
              let enc = cb.makeComputeCommandEncoder() else {
            return nil
        }

        enc.setComputePipelineState(ctx.pso5DElem)
        enc.setBuffer(filmNodesBuf, offset: 0, index: 0)
        enc.setBuffer(filmDOFsBuf, offset: 0, index: 1)
        enc.setBuffer(subNodesBuf, offset: 0, index: 2)
        enc.setBuffer(subDOFsBuf, offset: 0, index: 3)
        enc.setBuffer(filmGPBuf, offset: 0, index: 4)
        enc.setBuffer(subGPBuf, offset: 0, index: 5)
        enc.setBuffer(gcElemBuf, offset: 0, index: 6)
        enc.setBuffer(elemGrainBuf, offset: 0, index: 7)
        enc.setBuffer(grainVoigtBuf, offset: 0, index: 8)
        enc.setBuffer(zHiBuf, offset: 0, index: 9)
        enc.setBuffer(zLoBuf, offset: 0, index: 10)
        enc.setBuffer(filmLiftBuf, offset: 0, index: 11)
        enc.setBuffer(subLiftBuf, offset: 0, index: 12)
        enc.setBuffer(duBuf, offset: 0, index: 13)
        enc.setBuffer(intHistHiBuf, offset: 0, index: 14)
        enc.setBuffer(intHistLoBuf, offset: 0, index: 15)
        enc.setBuffer(subHistHiBuf, offset: 0, index: 16)
        enc.setBuffer(subHistLoBuf, offset: 0, index: 17)
        enc.setBuffer(elemFilmForceBuf, offset: 0, index: 18)
        enc.setBuffer(elemSubForceBuf, offset: 0, index: 19)
        enc.setBuffer(elemScalarBuf, offset: 0, index: 20)
        enc.setBytes(&params, length: MemoryLayout<Params5DHost>.stride, index: 21)
        let tgElem = min(256, ctx.pso5DElem.maxTotalThreadsPerThreadgroup)
        enc.dispatchThreads(
            MTLSize(width: nElems, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: tgElem, height: 1, depth: 1)
        )

        enc.setComputePipelineState(ctx.pso5DGatherFilm)
        enc.setBuffer(filmRowPtrBuf, offset: 0, index: 0)
        enc.setBuffer(filmIncSlotBuf, offset: 0, index: 1)
        enc.setBuffer(filmDOFsBuf, offset: 0, index: 2)
        enc.setBuffer(elemFilmForceBuf, offset: 0, index: 3)
        enc.setBuffer(gradHiBuf, offset: 0, index: 4)
        enc.setBuffer(gradLoBuf, offset: 0, index: 5)
        var nFilmNodesU = UInt32(nFilmNodes)
        enc.setBytes(&nFilmNodesU, length: MemoryLayout<UInt32>.stride, index: 6)
        let tgGF = min(256, ctx.pso5DGatherFilm.maxTotalThreadsPerThreadgroup)
        enc.dispatchThreads(
            MTLSize(width: nFilmNodes, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: tgGF, height: 1, depth: 1)
        )

        enc.setComputePipelineState(ctx.pso5DGatherSub)
        enc.setBuffer(subRowPtrBuf, offset: 0, index: 0)
        enc.setBuffer(subIncSlotBuf, offset: 0, index: 1)
        enc.setBuffer(subDOFsBuf, offset: 0, index: 2)
        enc.setBuffer(elemSubForceBuf, offset: 0, index: 3)
        enc.setBuffer(gradHiBuf, offset: 0, index: 4)
        enc.setBuffer(gradLoBuf, offset: 0, index: 5)
        var nSubNodesU = UInt32(nSubNodes)
        var nFilmDOFsU = UInt32(nFilmDOFs)
        enc.setBytes(&nSubNodesU, length: MemoryLayout<UInt32>.stride, index: 6)
        enc.setBytes(&nFilmDOFsU, length: MemoryLayout<UInt32>.stride, index: 7)
        let tgGS = min(256, ctx.pso5DGatherSub.maxTotalThreadsPerThreadgroup)
        enc.dispatchThreads(
            MTLSize(width: nSubNodes, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: tgGS, height: 1, depth: 1)
        )

        enc.setComputePipelineState(ctx.pso5DReduce)
        enc.setBuffer(elemScalarBuf, offset: 0, index: 0)
        enc.setBuffer(groupPartialBuf, offset: 0, index: 1)
        var nElemsU = UInt32(nElems)
        enc.setBytes(&nElemsU, length: MemoryLayout<UInt32>.stride, index: 2)
        enc.dispatchThreadgroups(
            MTLSize(width: nGroups, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: tgRed, height: 1, depth: 1)
        )

        enc.endEncoding()
        cb.commit()

        cpuOverlap(&gradAccum)

        cb.waitUntilCompleted()
        guard cb.status == .completed else { return nil }

        let pPtr = groupPartialBuf.contents().bindMemory(to: DFHost.self, capacity: nGroups * 6)
        var eElF = 0.0, eFr = 0.0, eInt = 0.0, eSub = 0.0, sFilm = 0.0, sSub = 0.0
        for g in 0..<nGroups {
            let b = g * 6
            eElF  += Double(pPtr[b + 0].hi) + Double(pPtr[b + 0].lo)
            eFr   += Double(pPtr[b + 1].hi) + Double(pPtr[b + 1].lo)
            eInt  += Double(pPtr[b + 2].hi) + Double(pPtr[b + 2].lo)
            eSub  += Double(pPtr[b + 3].hi) + Double(pPtr[b + 3].lo)
            sFilm += Double(pPtr[b + 4].hi) + Double(pPtr[b + 4].lo)
            sSub  += Double(pPtr[b + 5].hi) + Double(pPtr[b + 5].lo)
        }
        guard eElF.isFinite, eFr.isFinite, eInt.isFinite, eSub.isFinite, sFilm.isFinite, sSub.isFinite else {
            return nil
        }

        let gHi = gradHiBuf.contents().bindMemory(to: Float.self, capacity: nFree)
        let gLo = gradLoBuf.contents().bindMemory(to: Float.self, capacity: nFree)
        tmpHiD.withUnsafeMutableBufferPointer { hiBuf in
            tmpLoD.withUnsafeMutableBufferPointer { loBuf in
                guard let hiPtr = hiBuf.baseAddress, let loPtr = loBuf.baseAddress else { return }
                vDSP_vspdp(gHi, 1, hiPtr, 1, vDSP_Length(nFree))
                vDSP_vspdp(gLo, 1, loPtr, 1, vDSP_Length(nFree))
                vDSP_vaddD(hiPtr, 1, loPtr, 1, hiPtr, 1, vDSP_Length(nFree))
                gradAccum.withUnsafeMutableBufferPointer { dst in
                    guard let dstPtr = dst.baseAddress else { return }
                    vDSP_vaddD(dstPtr, 1, hiPtr, 1, dstPtr, 1, vDSP_Length(nFree))
                }
            }
        }

        return (eElF, eFr, eInt, eSub, sFilm, sSub)
    }
}

// MARK: - Shared Buckling Plate & OOP Helpers

private func oopFoundationCode(for kind: OutOfPlaneFoundationKind2D) -> UInt32 {
    switch kind {
    case .none: return 0
    case .bilateralWinkler: return 1
    case .unilateralContact: return 2
    case .unilateralCohesiveDelam: return 3
    }
}

private func buildBucklingPlateAndGrainBuffers(
    device: MTLDevice,
    model: BucklingFracture2DModel
) -> (
    plateDOFsBuf: MTLBuffer,
    filmPlateGPBuf: MTLBuffer,
    plateEdgeDeltasBuf: MTLBuffer,
    elemGrainBuf: MTLBuffer,
    grainDataBuf: MTLBuffer,
    gcElemBuf: MTLBuffer
)? {
    let fMesh = model.film.mesh
    let pMesh = model.plateMesh
    let nNodes = pMesh.nNodes
    let nElems = pMesh.elements.count
    guard nElems > 0, nNodes == fMesh.nNodes, pMesh.elements.count == nElems else { return nil }

    guard let plateDOFsBuf = device.makeBuffer(length: nNodes * MemoryLayout<SIMD4<Int32>>.stride, options: .storageModeShared),
          let fpGPBuf = device.makeBuffer(length: nElems * 4 * 17 * MemoryLayout<DFHost>.stride, options: .storageModeShared),
          let edgeBuf = device.makeBuffer(length: nElems * 8 * MemoryLayout<DFHost>.stride, options: .storageModeShared),
          let gcBuf = device.makeBuffer(length: nElems * MemoryLayout<DFHost>.stride, options: .storageModeShared) else {
        return nil
    }

    let pdPtr = plateDOFsBuf.contents().bindMemory(to: SIMD4<Int32>.self, capacity: nNodes)
    for nd in 0..<nNodes {
        pdPtr[nd] = SIMD4(Int32(pMesh.wDOF[nd]), Int32(pMesh.txDOF[nd]), Int32(pMesh.tyDOF[nd]), -1)
    }

    let gPtr = gcBuf.contents().bindMemory(to: DFHost.self, capacity: nElems)
    for ei in 0..<nElems { gPtr[ei] = dfHost(model.film.gcElem[ei]) }

    let gpPtr = fpGPBuf.contents().bindMemory(to: DFHost.self, capacity: nElems * 4 * 17)
    let edPtr = edgeBuf.contents().bindMemory(to: DFHost.self, capacity: nElems * 8)
    let gp1D = [-1.0 / sqrt(3.0), 1.0 / sqrt(3.0)]

    for ei in 0..<nElems {
        let pe = pMesh.elements[ei]
        let qElem = fMesh.elements[ei]
        let ex = qElem.ex
        let ey = qElem.ey
        let nds = qElem.nodes
        let wrapRightX = (fMesh.isStructured && fMesh.bcX == .periodic && ex == fMesh.nx - 1) ? fMesh.lx : 0.0
        let wrapTopY = (fMesh.isStructured && fMesh.bcY == .periodic && ey == fMesh.ny - 1) ? fMesh.ly : 0.0
        let cx0 = fMesh.nodeX[nds.0], cx1 = fMesh.nodeX[nds.1] + wrapRightX, cx2 = fMesh.nodeX[nds.2] + wrapRightX, cx3 = fMesh.nodeX[nds.3]
        let cy0 = fMesh.nodeY[nds.0], cy1 = fMesh.nodeY[nds.1], cy2 = fMesh.nodeY[nds.2] + wrapTopY, cy3 = fMesh.nodeY[nds.3] + wrapTopY

        let edOff = ei * 8
        edPtr[edOff + 0] = dfHost(0.25 * (cx1 - cx0))
        edPtr[edOff + 1] = dfHost(0.25 * (cy1 - cy0))
        edPtr[edOff + 2] = dfHost(0.25 * (cx2 - cx3))
        edPtr[edOff + 3] = dfHost(0.25 * (cy2 - cy3))
        edPtr[edOff + 4] = dfHost(0.25 * (cx3 - cx0))
        edPtr[edOff + 5] = dfHost(0.25 * (cy3 - cy0))
        edPtr[edOff + 6] = dfHost(0.25 * (cx2 - cx1))
        edPtr[edOff + 7] = dfHost(0.25 * (cy2 - cy1))

        var g = 0
        for eta in gp1D {
            let em = 1.0 - eta, ep = 1.0 + eta
            for xi in gp1D {
                let xm = 1.0 - xi, xp = 1.0 + xi
                let dNdXi0 = -0.25 * em, dNdXi1 = 0.25 * em, dNdXi2 = 0.25 * ep, dNdXi3 = -0.25 * ep
                let dNdEt0 = -0.25 * xm, dNdEt1 = -0.25 * xp, dNdEt2 = 0.25 * xp, dNdEt3 = 0.25 * xm
                let j00 = dNdXi0 * cx0 + dNdXi1 * cx1 + dNdXi2 * cx2 + dNdXi3 * cx3
                let j01 = dNdXi0 * cy0 + dNdXi1 * cy1 + dNdXi2 * cy2 + dNdXi3 * cy3
                let j10 = dNdEt0 * cx0 + dNdEt1 * cx1 + dNdEt2 * cx2 + dNdEt3 * cx3
                let j11 = dNdEt0 * cy0 + dNdEt1 * cy1 + dNdEt2 * cy2 + dNdEt3 * cy3
                let detJ = max(1e-18, j00 * j11 - j01 * j10)
                let invDet = 1.0 / detJ
                let inv00 =  j11 * invDet, inv01 = -j01 * invDet
                let inv10 = -j10 * invDet, inv11 =  j00 * invDet

                let gp = pe.gaussPoints[g]
                let off = (ei * 4 + g) * 17
                gpPtr[off + 0]  = dfHost(gp.weight)
                gpPtr[off + 1]  = dfHost(gp.n.0)
                gpPtr[off + 2]  = dfHost(gp.n.1)
                gpPtr[off + 3]  = dfHost(gp.n.2)
                gpPtr[off + 4]  = dfHost(gp.n.3)
                gpPtr[off + 5]  = dfHost(gp.dNdx.0)
                gpPtr[off + 6]  = dfHost(gp.dNdx.1)
                gpPtr[off + 7]  = dfHost(gp.dNdx.2)
                gpPtr[off + 8]  = dfHost(gp.dNdx.3)
                gpPtr[off + 9]  = dfHost(gp.dNdy.0)
                gpPtr[off + 10] = dfHost(gp.dNdy.1)
                gpPtr[off + 11] = dfHost(gp.dNdy.2)
                gpPtr[off + 12] = dfHost(gp.dNdy.3)
                gpPtr[off + 13] = dfHost(inv00)
                gpPtr[off + 14] = dfHost(inv01)
                gpPtr[off + 15] = dfHost(inv10)
                gpPtr[off + 16] = dfHost(inv11)
                g += 1
            }
        }
    }

    let polyActive = model.film.hasPolycrystalElasticContrast
    let nGrains = max(1, polyActive ? model.film.grainMaterials.count : 1)
    let egCount = polyActive ? nElems : 1
    guard let egBuf = device.makeBuffer(length: egCount * MemoryLayout<UInt32>.stride, options: .storageModeShared),
          let gdBuf = device.makeBuffer(length: nGrains * 13 * MemoryLayout<DFHost>.stride, options: .storageModeShared) else {
        return nil
    }
    let egPtr = egBuf.contents().bindMemory(to: UInt32.self, capacity: egCount)
    if polyActive {
        for ei in 0..<nElems { egPtr[ei] = UInt32(model.film.elemGrain[ei]) }
    } else {
        egPtr[0] = 0
    }
    let gdPtr = gdBuf.contents().bindMemory(to: DFHost.self, capacity: nGrains * 13)
    for gIdx in 0..<nGrains {
        let vm = (polyActive ? model.film.grainMaterials[gIdx] : model.film.material).cubicVoigt
        let vb = polyActive ? model.grainBendingVoigts[gIdx] : model.bendingVoigt
        let ks = polyActive ? model.grainEffectiveShears[gIdx] : model.effectiveShearModulus
        let base = gIdx * 13
        gdPtr[base + 0]  = dfHost(vm.c00)
        gdPtr[base + 1]  = dfHost(vm.c01)
        gdPtr[base + 2]  = dfHost(vm.c02)
        gdPtr[base + 3]  = dfHost(vm.c11)
        gdPtr[base + 4]  = dfHost(vm.c12)
        gdPtr[base + 5]  = dfHost(vm.c22)
        gdPtr[base + 6]  = dfHost(vb.c00)
        gdPtr[base + 7]  = dfHost(vb.c01)
        gdPtr[base + 8]  = dfHost(vb.c02)
        gdPtr[base + 9]  = dfHost(vb.c11)
        gdPtr[base + 10] = dfHost(vb.c12)
        gdPtr[base + 11] = dfHost(vb.c22)
        gdPtr[base + 12] = dfHost(ks)
    }

    return (plateDOFsBuf, fpGPBuf, edgeBuf, egBuf, gdBuf, gcBuf)
}

private func buildOOPParamValues(_ model: BucklingFracture2DModel) -> (
    oopKind: UInt32,
    kPerpGauge: DFHost,
    kPerp: DFHost,
    kPerpComp: DFHost,
    cohesiveGam: DFHost,
    cohesiveInvWc: DFHost,
    cohesiveKEff: DFHost,
    wP: DFHost,
    wM: DFHost
) {
    let oop = model.outOfPlane
    let k = max(0.0, oop.kPerp)
    let gam = max(1e-8, oop.cohesiveGamma)
    let wc = (k > 0.0) ? max(1e-8, sqrt(gam / k)) : 1.0
    let invWc = 1.0 / wc
    let kEff = gam * invWc * invWc
    let invSq3 = 1.0 / sqrt(3.0)
    return (
        oopFoundationCode(for: oop.foundationKind),
        dfHost(max(0.0, model.kPerpGauge)),
        dfHost(k),
        dfHost(max(1.0, oop.contactPenaltyRatio) * k),
        dfHost(gam),
        dfHost(invWc),
        dfHost(kEff),
        dfHost(0.5 * (1.0 + invSq3)),
        dfHost(0.5 * (1.0 - invSq3))
    )
}

// MARK: - 6-DOF Single-Layer FvK+MITC4 Buckling Metal Evaluator

internal final class MetalBuckling6DEvaluator: @unchecked Sendable {
    private struct Params6DHost {
        var nElems: UInt32
        var nNodes: UInt32
        var nFilmDOFs: UInt32
        var nPlanarDOFs: UInt32
        var splitKind: UInt32
        var gKind: UInt32
        var polyActive: UInt32
        var degradeBending: UInt32
        var oopKind: UInt32
        var nlSub: UInt32
        var hasSubHist: UInt32
        var hasCustomLift: UInt32
        var hasDeltaU0: UInt32
        var wKind: UInt32 = 0

        var mu: DFHost
        var lameLam: DFHost
        var shearG: DFHost
        var bulkK2D: DFHost
        var kRes: DFHost
        var invCwEll: DFHost
        var ellOverCw: DFHost
        var kFound: DFHost
        var tauY: DFHost
        var hardH: DFHost
        var kPerpGauge: DFHost
        var kPerp: DFHost
        var kPerpComp: DFHost
        var cohesiveGam: DFHost
        var cohesiveInvWc: DFHost
        var cohesiveKEff: DFHost
        var wP: DFHost
        var wM: DFHost
        var e0_11: DFHost
        var e0_22: DFHost
        var e0_g12: DFHost
        var dmgP0: DFHost
        var dmgP1: DFHost
        var dmgP2: DFHost
        var dmgP3: DFHost
        var dmgG1At0: DFHost
        var dmgG2At0: DFHost
        var dmgG2At1: DFHost
    }

    private let ctx: MetalPhaseFieldContext
    private let lock = NSLock()

    let nElems: Int
    let nNodes: Int
    let nPlanarDOFs: Int
    let nFree: Int
    let usesSubHist: Bool
    let nGroups: Int
    let tgRed: Int

    private let filmNodesBuf: MTLBuffer
    private let filmDOFsBuf: MTLBuffer
    private let filmRowPtrBuf: MTLBuffer
    private let filmIncSlotBuf: MTLBuffer
    private let liftBuf: MTLBuffer
    private let duBuf: MTLBuffer

    private let plateDOFsBuf: MTLBuffer
    private let filmPlateGPBuf: MTLBuffer
    private let plateEdgeDeltasBuf: MTLBuffer
    private let elemGrainBuf: MTLBuffer
    private let grainDataBuf: MTLBuffer
    private let gcElemBuf: MTLBuffer

    private let zHiBuf: MTLBuffer
    private let zLoBuf: MTLBuffer
    private let histHiBuf: MTLBuffer
    private let histLoBuf: MTLBuffer
    private let elemFilmForceBuf: MTLBuffer
    private let elemPlateForceBuf: MTLBuffer
    private let elemScalarBuf: MTLBuffer
    private let groupPartialBuf: MTLBuffer
    private let gradHiBuf: MTLBuffer
    private let gradLoBuf: MTLBuffer

    private var tmpHiD: [Double]
    private var tmpLoD: [Double]
    private var cachedHist: SubstratePlasticHistory? = nil
    private var baseParams: Params6DHost

    init?(model: BucklingFracture2DModel) {
        guard model.bilayer == nil,
              let ctx = MetalPhaseFieldContext.shared,
              let sCode = splitCode(for: model.film.material.split),
              model.film.mesh.elements.count > 0,
              model.plateMesh.nFree > 0,
              model.nFreeDOFs > 0,
              let fTopo = buildMeshCSRAndGPBuffers(device: ctx.device, mesh: model.film.mesh, includeAlpha: true),
              let pGeo = buildBucklingPlateAndGrainBuffers(device: ctx.device, model: model) else {
            return nil
        }

        let nElems = model.film.mesh.elements.count
        let nNodes = model.film.mesh.nNodes
        let nFree = model.nFreeDOFs
        let nGP = nElems * 4
        let tgRed = powerOfTwoThreadgroupSize(maxThreads: ctx.pso5DReduce.maxTotalThreadsPerThreadgroup)
        let nGroups = min(256, max(1, (nElems + tgRed - 1) / tgRed))
        let histLen = max(1, model.film.usesPlasticSubstrateHistory ? 3 * nGP : 1)

        guard let zHiBuf = ctx.device.makeBuffer(length: nFree * MemoryLayout<Float>.stride, options: .storageModeShared),
              let zLoBuf = ctx.device.makeBuffer(length: nFree * MemoryLayout<Float>.stride, options: .storageModeShared),
              let hHiBuf = ctx.device.makeBuffer(length: histLen * MemoryLayout<Float>.stride, options: .storageModeShared),
              let hLoBuf = ctx.device.makeBuffer(length: histLen * MemoryLayout<Float>.stride, options: .storageModeShared),
              let effBuf = ctx.device.makeBuffer(length: nElems * 12 * MemoryLayout<DFHost>.stride, options: .storageModePrivate),
              let epfBuf = ctx.device.makeBuffer(length: nElems * 12 * MemoryLayout<DFHost>.stride, options: .storageModePrivate),
              let esBuf = ctx.device.makeBuffer(length: nElems * 6 * MemoryLayout<DFHost>.stride, options: .storageModePrivate),
              let gpPartBuf = ctx.device.makeBuffer(length: nGroups * 6 * MemoryLayout<DFHost>.stride, options: .storageModeShared),
              let gHiBuf = ctx.device.makeBuffer(length: nFree * MemoryLayout<Float>.stride, options: .storageModeShared),
              let gLoBuf = ctx.device.makeBuffer(length: nFree * MemoryLayout<Float>.stride, options: .storageModeShared) else {
            return nil
        }

        self.ctx = ctx
        self.nElems = nElems
        self.nNodes = nNodes
        self.nPlanarDOFs = model.nPlanarDOFs
        self.nFree = nFree
        self.usesSubHist = model.film.usesPlasticSubstrateHistory
        self.nGroups = nGroups
        self.tgRed = tgRed

        self.filmNodesBuf = fTopo.nodesBuf
        self.filmDOFsBuf = fTopo.dofsBuf
        self.filmRowPtrBuf = fTopo.rowPtrBuf
        self.filmIncSlotBuf = fTopo.incSlotBuf
        self.liftBuf = fTopo.liftBuf
        self.duBuf = fTopo.duBuf

        self.plateDOFsBuf = pGeo.plateDOFsBuf
        self.filmPlateGPBuf = pGeo.filmPlateGPBuf
        self.plateEdgeDeltasBuf = pGeo.plateEdgeDeltasBuf
        self.elemGrainBuf = pGeo.elemGrainBuf
        self.grainDataBuf = pGeo.grainDataBuf
        self.gcElemBuf = pGeo.gcElemBuf

        self.zHiBuf = zHiBuf
        self.zLoBuf = zLoBuf
        self.histHiBuf = hHiBuf
        self.histLoBuf = hLoBuf
        self.elemFilmForceBuf = effBuf
        self.elemPlateForceBuf = epfBuf
        self.elemScalarBuf = esBuf
        self.groupPartialBuf = gpPartBuf
        self.gradHiBuf = gHiBuf
        self.gradLoBuf = gLoBuf

        let bufCap = max(nFree, model.film.usesPlasticSubstrateHistory ? nGP : 1)
        self.tmpHiD = [Double](repeating: 0.0, count: bufCap)
        self.tmpLoD = [Double](repeating: 0.0, count: bufCap)

        let oop = buildOOPParamValues(model)
        let film = model.film
        let dmgDesc = film.damageLaw.gpuDescriptor
        let cwVal = film.damageLaw.cw
        self.baseParams = Params6DHost(
            nElems: UInt32(nElems),
            nNodes: UInt32(nNodes),
            nFilmDOFs: UInt32(model.nFilmDOFs),
            nPlanarDOFs: UInt32(model.nPlanarDOFs),
            splitKind: sCode,
            gKind: dmgDesc.gKind,
            polyActive: film.hasPolycrystalElasticContrast ? 1 : 0,
            degradeBending: model.outOfPlane.degradeBending ? 1 : 0,
            oopKind: oop.oopKind,
            nlSub: film.hasNonlinearSubstrate ? 1 : 0,
            hasSubHist: 0,
            hasCustomLift: (film.mesh.elemGPLiftingStrain?.count == nGP) ? 1 : 0,
            hasDeltaU0: (film.mesh.elemGPInterfaceDeltaU0?.count == nGP) ? 1 : 0,
            wKind: dmgDesc.wKind,
            mu: .zero,
            lameLam: dfHost(film.material.lameLambda),
            shearG: dfHost(film.material.shearG),
            bulkK2D: dfHost(film.material.bulkK2D),
            kRes: dfHost(film.kRes),
            invCwEll: dfHost(1.0 / (cwVal * film.ell)),
            ellOverCw: dfHost(film.ell / cwVal),
            kFound: dfHost(film.kFound),
            tauY: dfHost(film.substrateYieldStress),
            hardH: dfHost(film.substrateHardeningH),
            kPerpGauge: oop.kPerpGauge,
            kPerp: oop.kPerp,
            kPerpComp: oop.kPerpComp,
            cohesiveGam: oop.cohesiveGam,
            cohesiveInvWc: oop.cohesiveInvWc,
            cohesiveKEff: oop.cohesiveKEff,
            wP: oop.wP,
            wM: oop.wM,
            e0_11: dfHost(film.e0_11),
            e0_22: dfHost(film.e0_22),
            e0_g12: dfHost(film.e0_g12),
            dmgP0: dfHost(dmgDesc.p0),
            dmgP1: dfHost(dmgDesc.p1),
            dmgP2: dfHost(dmgDesc.p2),
            dmgP3: dfHost(dmgDesc.p3),
            dmgG1At0: dfHost(dmgDesc.g1At0),
            dmgG2At0: dfHost(dmgDesc.g2At0),
            dmgG2At1: dfHost(dmgDesc.g2At1)
        )
    }

    func evaluate(
        zFree: [Double],
        mu: Double,
        intSlipHistory: SubstratePlasticHistory?,
        gradAccum: inout [Double],
        cpuOverlap: (inout [Double]) -> Void
    ) -> (eMem: Double, eBend: Double, ePerp: Double, eFrac: Double, eSub: Double, sigFilm: Double)? {
        guard zFree.count == nFree, gradAccum.count == nFree else { return nil }
        lock.lock()
        defer { lock.unlock() }

        let zHiPtr = zHiBuf.contents().bindMemory(to: Float.self, capacity: nFree)
        let zLoPtr = zLoBuf.contents().bindMemory(to: Float.self, capacity: nFree)
        uploadDoubleArrayAsSoADF(zFree, offset: 0, dstHi: zHiPtr, dstLo: zLoPtr, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)

        var params = baseParams
        params.mu = dfHost(mu)
        let nGP = nElems * 4
        if usesSubHist, let sh = intSlipHistory,
           sh.wp1.count == nGP && sh.wp2.count == nGP && sh.p.count == nGP {
            params.hasSubHist = 1
            let hHi = histHiBuf.contents().bindMemory(to: Float.self, capacity: 3 * nGP)
            let hLo = histLoBuf.contents().bindMemory(to: Float.self, capacity: 3 * nGP)
            if let prev = cachedHist,
               sameArrayStorage(prev.wp1, sh.wp1),
               sameArrayStorage(prev.wp2, sh.wp2),
               sameArrayStorage(prev.p, sh.p) {
                // Already cached
            } else {
                uploadDoubleArrayAsSoADF(sh.wp1, offset: 0, dstHi: hHi, dstLo: hLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                uploadDoubleArrayAsSoADF(sh.wp2, offset: nGP, dstHi: hHi, dstLo: hLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                uploadDoubleArrayAsSoADF(sh.p, offset: 2 * nGP, dstHi: hHi, dstLo: hLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                cachedHist = sh
            }
        } else {
            params.hasSubHist = 0
        }

        guard let cb = ctx.commandQueue.makeCommandBuffer(),
              let enc = cb.makeComputeCommandEncoder() else {
            return nil
        }

        enc.setComputePipelineState(ctx.pso6DElem)
        enc.setBuffer(filmNodesBuf, offset: 0, index: 0)
        enc.setBuffer(filmDOFsBuf, offset: 0, index: 1)
        enc.setBuffer(plateDOFsBuf, offset: 0, index: 2)
        enc.setBuffer(filmPlateGPBuf, offset: 0, index: 3)
        enc.setBuffer(plateEdgeDeltasBuf, offset: 0, index: 4)
        enc.setBuffer(gcElemBuf, offset: 0, index: 5)
        enc.setBuffer(elemGrainBuf, offset: 0, index: 6)
        enc.setBuffer(grainDataBuf, offset: 0, index: 7)
        enc.setBuffer(zHiBuf, offset: 0, index: 8)
        enc.setBuffer(zLoBuf, offset: 0, index: 9)
        enc.setBuffer(liftBuf, offset: 0, index: 10)
        enc.setBuffer(duBuf, offset: 0, index: 11)
        enc.setBuffer(histHiBuf, offset: 0, index: 12)
        enc.setBuffer(histLoBuf, offset: 0, index: 13)
        enc.setBuffer(elemFilmForceBuf, offset: 0, index: 14)
        enc.setBuffer(elemPlateForceBuf, offset: 0, index: 15)
        enc.setBuffer(elemScalarBuf, offset: 0, index: 16)
        enc.setBytes(&params, length: MemoryLayout<Params6DHost>.stride, index: 17)
        let tgElem = min(256, ctx.pso6DElem.maxTotalThreadsPerThreadgroup)
        enc.dispatchThreads(
            MTLSize(width: nElems, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: tgElem, height: 1, depth: 1)
        )

        enc.setComputePipelineState(ctx.psoGatherFilmPlate)
        enc.setBuffer(filmRowPtrBuf, offset: 0, index: 0)
        enc.setBuffer(filmIncSlotBuf, offset: 0, index: 1)
        enc.setBuffer(filmDOFsBuf, offset: 0, index: 2)
        enc.setBuffer(plateDOFsBuf, offset: 0, index: 3)
        enc.setBuffer(elemFilmForceBuf, offset: 0, index: 4)
        enc.setBuffer(elemPlateForceBuf, offset: 0, index: 5)
        enc.setBuffer(gradHiBuf, offset: 0, index: 6)
        enc.setBuffer(gradLoBuf, offset: 0, index: 7)
        var nNodesU = UInt32(nNodes)
        var nPlanarU = UInt32(nPlanarDOFs)
        enc.setBytes(&nNodesU, length: MemoryLayout<UInt32>.stride, index: 8)
        enc.setBytes(&nPlanarU, length: MemoryLayout<UInt32>.stride, index: 9)
        let tgGather = min(256, ctx.psoGatherFilmPlate.maxTotalThreadsPerThreadgroup)
        enc.dispatchThreads(
            MTLSize(width: nNodes, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: tgGather, height: 1, depth: 1)
        )

        enc.setComputePipelineState(ctx.pso5DReduce)
        enc.setBuffer(elemScalarBuf, offset: 0, index: 0)
        enc.setBuffer(groupPartialBuf, offset: 0, index: 1)
        var nElemsU = UInt32(nElems)
        enc.setBytes(&nElemsU, length: MemoryLayout<UInt32>.stride, index: 2)
        enc.dispatchThreadgroups(
            MTLSize(width: nGroups, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: tgRed, height: 1, depth: 1)
        )

        enc.endEncoding()
        cb.commit()

        cpuOverlap(&gradAccum)

        cb.waitUntilCompleted()
        guard cb.status == .completed else { return nil }

        let pPtr = groupPartialBuf.contents().bindMemory(to: DFHost.self, capacity: nGroups * 6)
        var eMem = 0.0, eBend = 0.0, ePerp = 0.0, eFrac = 0.0, eSub = 0.0, sFilm = 0.0
        for g in 0..<nGroups {
            let b = g * 6
            eMem  += Double(pPtr[b + 0].hi) + Double(pPtr[b + 0].lo)
            eBend += Double(pPtr[b + 1].hi) + Double(pPtr[b + 1].lo)
            ePerp += Double(pPtr[b + 2].hi) + Double(pPtr[b + 2].lo)
            eFrac += Double(pPtr[b + 3].hi) + Double(pPtr[b + 3].lo)
            eSub  += Double(pPtr[b + 4].hi) + Double(pPtr[b + 4].lo)
            sFilm += Double(pPtr[b + 5].hi) + Double(pPtr[b + 5].lo)
        }
        guard eMem.isFinite, eBend.isFinite, ePerp.isFinite, eFrac.isFinite, eSub.isFinite, sFilm.isFinite else {
            return nil
        }

        let gHi = gradHiBuf.contents().bindMemory(to: Float.self, capacity: nFree)
        let gLo = gradLoBuf.contents().bindMemory(to: Float.self, capacity: nFree)
        tmpHiD.withUnsafeMutableBufferPointer { hiBuf in
            tmpLoD.withUnsafeMutableBufferPointer { loBuf in
                guard let hiPtr = hiBuf.baseAddress, let loPtr = loBuf.baseAddress else { return }
                vDSP_vspdp(gHi, 1, hiPtr, 1, vDSP_Length(nFree))
                vDSP_vspdp(gLo, 1, loPtr, 1, vDSP_Length(nFree))
                vDSP_vaddD(hiPtr, 1, loPtr, 1, hiPtr, 1, vDSP_Length(nFree))
                gradAccum.withUnsafeMutableBufferPointer { dst in
                    guard let dstPtr = dst.baseAddress else { return }
                    vDSP_vaddD(dstPtr, 1, hiPtr, 1, dstPtr, 1, vDSP_Length(nFree))
                }
            }
        }

        return (eMem, eBend, ePerp, eFrac, eSub, sFilm)
    }
}

// MARK: - 8-DOF Coupled Bilayer FvK+MITC4 Buckling Metal Evaluator

internal final class MetalBuckling8DEvaluator: @unchecked Sendable {
    private struct Params8DHost {
        var nElems: UInt32
        var nFilmNodes: UInt32
        var nSubNodes: UInt32
        var nFilmDOFs: UInt32
        var nPlanarDOFs: UInt32
        var splitKind: UInt32
        var gKind: UInt32
        var polyActive: UInt32
        var degradeBending: UInt32
        var oopKind: UInt32
        var intPlastic: UInt32
        var hasIntHist: UInt32
        var subLawMode: UInt32
        var hasSubHist: UInt32
        var hasFilmLift: UInt32
        var hasSubLift: UInt32
        var hasDeltaU0: UInt32
        var wKind: UInt32 = 0

        var mu: DFHost
        var lameLam: DFHost
        var shearG: DFHost
        var bulkK2D: DFHost
        var kRes: DFHost
        var invCwEll: DFHost
        var ellOverCw: DFHost
        var kInt: DFHost
        var intTauY: DFHost
        var intHardH: DFHost
        var etaEff: DFHost
        var areaRatio: DFHost
        var subE: DFHost
        var subNu: DFHost
        var subMu: DFHost
        var subLam: DFHost
        var subK3D: DFHost
        var subYield: DFHost
        var subHard: DFHost
        var subElC00: DFHost
        var subElC01: DFHost
        var subElC22: DFHost
        var kPerpGauge: DFHost
        var kPerp: DFHost
        var kPerpComp: DFHost
        var cohesiveGam: DFHost
        var cohesiveInvWc: DFHost
        var cohesiveKEff: DFHost
        var wP: DFHost
        var wM: DFHost
        var e0_11: DFHost
        var e0_22: DFHost
        var e0_g12: DFHost
        var dmgP0: DFHost
        var dmgP1: DFHost
        var dmgP2: DFHost
        var dmgP3: DFHost
        var dmgG1At0: DFHost
        var dmgG2At0: DFHost
        var dmgG2At1: DFHost
    }

    private let ctx: MetalPhaseFieldContext
    private let lock = NSLock()

    let nElems: Int
    let nFilmNodes: Int
    let nSubNodes: Int
    let nFilmDOFs: Int
    let nSubDOFs: Int
    let nPlanarDOFs: Int
    let nFree: Int
    let usesIntHist: Bool
    let usesSubHist: Bool
    let nGroups: Int
    let tgRed: Int

    private let filmNodesBuf: MTLBuffer
    private let filmDOFsBuf: MTLBuffer
    private let filmRowPtrBuf: MTLBuffer
    private let filmIncSlotBuf: MTLBuffer
    private let filmLiftBuf: MTLBuffer
    private let duBuf: MTLBuffer

    private let plateDOFsBuf: MTLBuffer
    private let filmPlateGPBuf: MTLBuffer
    private let plateEdgeDeltasBuf: MTLBuffer
    private let elemGrainBuf: MTLBuffer
    private let grainDataBuf: MTLBuffer
    private let gcElemBuf: MTLBuffer

    private let subNodesBuf: MTLBuffer
    private let subDOFsBuf: MTLBuffer
    private let subGPBuf: MTLBuffer
    private let subRowPtrBuf: MTLBuffer
    private let subIncSlotBuf: MTLBuffer
    private let subLiftBuf: MTLBuffer

    private let zHiBuf: MTLBuffer
    private let zLoBuf: MTLBuffer
    private let intHistHiBuf: MTLBuffer
    private let intHistLoBuf: MTLBuffer
    private let subHistHiBuf: MTLBuffer
    private let subHistLoBuf: MTLBuffer
    private let elemFilmForceBuf: MTLBuffer
    private let elemPlateForceBuf: MTLBuffer
    private let elemSubForceBuf: MTLBuffer
    private let elemScalarBuf: MTLBuffer
    private let groupPartialBuf: MTLBuffer
    private let gradHiBuf: MTLBuffer
    private let gradLoBuf: MTLBuffer

    private var tmpHiD: [Double]
    private var tmpLoD: [Double]
    private var cachedIntHist: SubstratePlasticHistory? = nil
    private var cachedSubHist: J2PlasticHistory2D? = nil
    private var baseParams: Params8DHost

    init?(model: BucklingFracture2DModel) {
        guard let bi = model.bilayer,
              bi.isMatchedConformal,
              let ctx = MetalPhaseFieldContext.shared,
              let sCode = splitCode(for: model.film.material.split),
              model.film.mesh.elements.count > 0,
              bi.subMesh.elements.count == model.film.mesh.elements.count,
              model.plateMesh.nFree > 0,
              model.nFreeDOFs > 0,
              let fTopo = buildMeshCSRAndGPBuffers(device: ctx.device, mesh: model.film.mesh, includeAlpha: true),
              let sTopo = buildMeshCSRAndGPBuffers(device: ctx.device, mesh: bi.subMesh, includeAlpha: false),
              let pGeo = buildBucklingPlateAndGrainBuffers(device: ctx.device, model: model) else {
            return nil
        }

        let nElems = model.film.mesh.elements.count
        let nGP = nElems * 4
        let nFree = model.nFreeDOFs
        let tgRed = powerOfTwoThreadgroupSize(maxThreads: ctx.pso8DReduce.maxTotalThreadsPerThreadgroup)
        let nGroups = min(256, max(1, (nElems + tgRed - 1) / tgRed))
        let iHistLen = max(1, bi.usesPlasticSubstrateHistory ? 3 * nGP : 1)
        let sHistLen = max(1, bi.substrate.isPlastic ? 4 * nGP : 1)

        guard let zHiBuf = ctx.device.makeBuffer(length: nFree * MemoryLayout<Float>.stride, options: .storageModeShared),
              let zLoBuf = ctx.device.makeBuffer(length: nFree * MemoryLayout<Float>.stride, options: .storageModeShared),
              let ihHiBuf = ctx.device.makeBuffer(length: iHistLen * MemoryLayout<Float>.stride, options: .storageModeShared),
              let ihLoBuf = ctx.device.makeBuffer(length: iHistLen * MemoryLayout<Float>.stride, options: .storageModeShared),
              let shHiBuf = ctx.device.makeBuffer(length: sHistLen * MemoryLayout<Float>.stride, options: .storageModeShared),
              let shLoBuf = ctx.device.makeBuffer(length: sHistLen * MemoryLayout<Float>.stride, options: .storageModeShared),
              let effBuf = ctx.device.makeBuffer(length: nElems * 12 * MemoryLayout<DFHost>.stride, options: .storageModePrivate),
              let epfBuf = ctx.device.makeBuffer(length: nElems * 12 * MemoryLayout<DFHost>.stride, options: .storageModePrivate),
              let esfBuf = ctx.device.makeBuffer(length: nElems * 8 * MemoryLayout<DFHost>.stride, options: .storageModePrivate),
              let esBuf = ctx.device.makeBuffer(length: nElems * 8 * MemoryLayout<DFHost>.stride, options: .storageModePrivate),
              let gpPartBuf = ctx.device.makeBuffer(length: nGroups * 8 * MemoryLayout<DFHost>.stride, options: .storageModeShared),
              let gHiBuf = ctx.device.makeBuffer(length: nFree * MemoryLayout<Float>.stride, options: .storageModeShared),
              let gLoBuf = ctx.device.makeBuffer(length: nFree * MemoryLayout<Float>.stride, options: .storageModeShared) else {
            return nil
        }

        self.ctx = ctx
        self.nElems = nElems
        self.nFilmNodes = model.film.mesh.nNodes
        self.nSubNodes = bi.subMesh.nNodes
        self.nFilmDOFs = model.nFilmDOFs
        self.nSubDOFs = model.nSubDOFs
        self.nPlanarDOFs = model.nPlanarDOFs
        self.nFree = nFree
        self.usesIntHist = bi.usesPlasticSubstrateHistory
        self.usesSubHist = bi.substrate.isPlastic
        self.nGroups = nGroups
        self.tgRed = tgRed

        self.filmNodesBuf = fTopo.nodesBuf
        self.filmDOFsBuf = fTopo.dofsBuf
        self.filmRowPtrBuf = fTopo.rowPtrBuf
        self.filmIncSlotBuf = fTopo.incSlotBuf
        self.filmLiftBuf = fTopo.liftBuf
        self.duBuf = fTopo.duBuf

        self.plateDOFsBuf = pGeo.plateDOFsBuf
        self.filmPlateGPBuf = pGeo.filmPlateGPBuf
        self.plateEdgeDeltasBuf = pGeo.plateEdgeDeltasBuf
        self.elemGrainBuf = pGeo.elemGrainBuf
        self.grainDataBuf = pGeo.grainDataBuf
        self.gcElemBuf = pGeo.gcElemBuf

        self.subNodesBuf = sTopo.nodesBuf
        self.subDOFsBuf = sTopo.dofsBuf
        self.subGPBuf = sTopo.gpBuf
        self.subRowPtrBuf = sTopo.rowPtrBuf
        self.subIncSlotBuf = sTopo.incSlotBuf
        self.subLiftBuf = sTopo.liftBuf

        self.zHiBuf = zHiBuf
        self.zLoBuf = zLoBuf
        self.intHistHiBuf = ihHiBuf
        self.intHistLoBuf = ihLoBuf
        self.subHistHiBuf = shHiBuf
        self.subHistLoBuf = shLoBuf
        self.elemFilmForceBuf = effBuf
        self.elemPlateForceBuf = epfBuf
        self.elemSubForceBuf = esfBuf
        self.elemScalarBuf = esBuf
        self.groupPartialBuf = gpPartBuf
        self.gradHiBuf = gHiBuf
        self.gradLoBuf = gLoBuf

        let bufCap = max(nFree, max(iHistLen > 1 ? nGP : 1, sHistLen > 1 ? nGP : 1))
        self.tmpHiD = [Double](repeating: 0.0, count: bufCap)
        self.tmpLoD = [Double](repeating: 0.0, count: bufCap)

        let subLawMode: UInt32
        if !bi.substrate.isPlastic {
            subLawMode = 0
        } else {
            subLawMode = (bi.substrate.planeKind == .planeStrain) ? 1 : 2
        }
        let elV = bi.substrate.elasticVoigt
        let oop = buildOOPParamValues(model)
        let film = model.film
        let dmgDesc = film.damageLaw.gpuDescriptor
        let cwVal = film.damageLaw.cw

        self.baseParams = Params8DHost(
            nElems: UInt32(nElems),
            nFilmNodes: UInt32(film.mesh.nNodes),
            nSubNodes: UInt32(bi.subMesh.nNodes),
            nFilmDOFs: UInt32(model.nFilmDOFs),
            nPlanarDOFs: UInt32(model.nPlanarDOFs),
            splitKind: sCode,
            gKind: dmgDesc.gKind,
            polyActive: film.hasPolycrystalElasticContrast ? 1 : 0,
            degradeBending: model.outOfPlane.degradeBending ? 1 : 0,
            oopKind: oop.oopKind,
            intPlastic: (bi.interfacePlasticity != .linearElastic) ? 1 : 0,
            hasIntHist: 0,
            subLawMode: subLawMode,
            hasSubHist: 0,
            hasFilmLift: (film.mesh.elemGPLiftingStrain?.count == nGP) ? 1 : 0,
            hasSubLift: (bi.subMesh.elemGPLiftingStrain?.count == nGP) ? 1 : 0,
            hasDeltaU0: (film.mesh.elemGPInterfaceDeltaU0?.count == nGP) ? 1 : 0,
            wKind: dmgDesc.wKind,
            mu: .zero,
            lameLam: dfHost(film.material.lameLambda),
            shearG: dfHost(film.material.shearG),
            bulkK2D: dfHost(film.material.bulkK2D),
            kRes: dfHost(film.kRes),
            invCwEll: dfHost(1.0 / (cwVal * film.ell)),
            ellOverCw: dfHost(film.ell / cwVal),
            kInt: dfHost(bi.kInt),
            intTauY: dfHost(bi.interfaceYieldStress),
            intHardH: dfHost(bi.interfaceHardeningH),
            etaEff: dfHost(bi.substrate.thicknessRatio * bi.subAreaRatio),
            areaRatio: dfHost(bi.subAreaRatio),
            subE: dfHost(bi.substrate.youngE),
            subNu: dfHost(bi.substrate.poissonNu),
            subMu: dfHost(bi.substrate.shearMu),
            subLam: dfHost(bi.substrate.lameLambda),
            subK3D: dfHost(bi.substrate.bulkK3D),
            subYield: dfHost(bi.substrate.yieldStress),
            subHard: dfHost(bi.substrate.hardeningH),
            subElC00: dfHost(elV.c00),
            subElC01: dfHost(elV.c01),
            subElC22: dfHost(elV.c22),
            kPerpGauge: oop.kPerpGauge,
            kPerp: oop.kPerp,
            kPerpComp: oop.kPerpComp,
            cohesiveGam: oop.cohesiveGam,
            cohesiveInvWc: oop.cohesiveInvWc,
            cohesiveKEff: oop.cohesiveKEff,
            wP: oop.wP,
            wM: oop.wM,
            e0_11: dfHost(film.e0_11),
            e0_22: dfHost(film.e0_22),
            e0_g12: dfHost(film.e0_g12),
            dmgP0: dfHost(dmgDesc.p0),
            dmgP1: dfHost(dmgDesc.p1),
            dmgP2: dfHost(dmgDesc.p2),
            dmgP3: dfHost(dmgDesc.p3),
            dmgG1At0: dfHost(dmgDesc.g1At0),
            dmgG2At0: dfHost(dmgDesc.g2At0),
            dmgG2At1: dfHost(dmgDesc.g2At1)
        )
    }

    func evaluate(
        zFree: [Double],
        mu: Double,
        subPlasticHistory: J2PlasticHistory2D?,
        intSlipHistory: SubstratePlasticHistory?,
        gradAccum: inout [Double],
        cpuOverlap: (inout [Double]) -> Void
    ) -> (eMem: Double, eBend: Double, ePerp: Double, eFrac: Double, eInt: Double, eSub: Double, sigFilm: Double, sigSub: Double)? {
        guard zFree.count == nFree, gradAccum.count == nFree else { return nil }
        lock.lock()
        defer { lock.unlock() }

        let zHiPtr = zHiBuf.contents().bindMemory(to: Float.self, capacity: nFree)
        let zLoPtr = zLoBuf.contents().bindMemory(to: Float.self, capacity: nFree)
        uploadDoubleArrayAsSoADF(zFree, offset: 0, dstHi: zHiPtr, dstLo: zLoPtr, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)

        var params = baseParams
        params.mu = dfHost(mu)
        let nGP = nElems * 4

        if usesIntHist, let ih = intSlipHistory,
           ih.wp1.count == nGP && ih.wp2.count == nGP && ih.p.count == nGP {
            params.hasIntHist = 1
            let ihHi = intHistHiBuf.contents().bindMemory(to: Float.self, capacity: 3 * nGP)
            let ihLo = intHistLoBuf.contents().bindMemory(to: Float.self, capacity: 3 * nGP)
            if let prev = cachedIntHist,
               sameArrayStorage(prev.wp1, ih.wp1),
               sameArrayStorage(prev.wp2, ih.wp2),
               sameArrayStorage(prev.p, ih.p) {
                // Already cached
            } else {
                uploadDoubleArrayAsSoADF(ih.wp1, offset: 0, dstHi: ihHi, dstLo: ihLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                uploadDoubleArrayAsSoADF(ih.wp2, offset: nGP, dstHi: ihHi, dstLo: ihLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                uploadDoubleArrayAsSoADF(ih.p, offset: 2 * nGP, dstHi: ihHi, dstLo: ihLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                cachedIntHist = ih
            }
        } else {
            params.hasIntHist = 0
        }

        if usesSubHist, let sh = subPlasticHistory,
           sh.ep11.count == nGP && sh.ep22.count == nGP && sh.gp12.count == nGP && sh.p.count == nGP {
            params.hasSubHist = 1
            let shHi = subHistHiBuf.contents().bindMemory(to: Float.self, capacity: 4 * nGP)
            let shLo = subHistLoBuf.contents().bindMemory(to: Float.self, capacity: 4 * nGP)
            if let prev = cachedSubHist,
               sameArrayStorage(prev.ep11, sh.ep11),
               sameArrayStorage(prev.ep22, sh.ep22),
               sameArrayStorage(prev.gp12, sh.gp12),
               sameArrayStorage(prev.p, sh.p) {
                // Already cached
            } else {
                uploadDoubleArrayAsSoADF(sh.ep11, offset: 0, dstHi: shHi, dstLo: shLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                uploadDoubleArrayAsSoADF(sh.ep22, offset: nGP, dstHi: shHi, dstLo: shLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                uploadDoubleArrayAsSoADF(sh.gp12, offset: 2 * nGP, dstHi: shHi, dstLo: shLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                uploadDoubleArrayAsSoADF(sh.p, offset: 3 * nGP, dstHi: shHi, dstLo: shLo, tmpHiD: &tmpHiD, tmpLoD: &tmpLoD)
                cachedSubHist = sh
            }
        } else {
            params.hasSubHist = 0
        }

        guard let cb = ctx.commandQueue.makeCommandBuffer(),
              let enc = cb.makeComputeCommandEncoder() else {
            return nil
        }

        enc.setComputePipelineState(ctx.pso8DElem)
        enc.setBuffer(filmNodesBuf, offset: 0, index: 0)
        enc.setBuffer(filmDOFsBuf, offset: 0, index: 1)
        enc.setBuffer(plateDOFsBuf, offset: 0, index: 2)
        enc.setBuffer(subNodesBuf, offset: 0, index: 3)
        enc.setBuffer(subDOFsBuf, offset: 0, index: 4)
        enc.setBuffer(filmPlateGPBuf, offset: 0, index: 5)
        enc.setBuffer(plateEdgeDeltasBuf, offset: 0, index: 6)
        enc.setBuffer(subGPBuf, offset: 0, index: 7)
        enc.setBuffer(gcElemBuf, offset: 0, index: 8)
        enc.setBuffer(elemGrainBuf, offset: 0, index: 9)
        enc.setBuffer(grainDataBuf, offset: 0, index: 10)
        enc.setBuffer(zHiBuf, offset: 0, index: 11)
        enc.setBuffer(zLoBuf, offset: 0, index: 12)
        enc.setBuffer(filmLiftBuf, offset: 0, index: 13)
        enc.setBuffer(subLiftBuf, offset: 0, index: 14)
        enc.setBuffer(duBuf, offset: 0, index: 15)
        enc.setBuffer(intHistHiBuf, offset: 0, index: 16)
        enc.setBuffer(intHistLoBuf, offset: 0, index: 17)
        enc.setBuffer(subHistHiBuf, offset: 0, index: 18)
        enc.setBuffer(subHistLoBuf, offset: 0, index: 19)
        enc.setBuffer(elemFilmForceBuf, offset: 0, index: 20)
        enc.setBuffer(elemPlateForceBuf, offset: 0, index: 21)
        enc.setBuffer(elemSubForceBuf, offset: 0, index: 22)
        enc.setBuffer(elemScalarBuf, offset: 0, index: 23)
        enc.setBytes(&params, length: MemoryLayout<Params8DHost>.stride, index: 24)
        let tgElem = min(256, ctx.pso8DElem.maxTotalThreadsPerThreadgroup)
        enc.dispatchThreads(
            MTLSize(width: nElems, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: tgElem, height: 1, depth: 1)
        )

        enc.setComputePipelineState(ctx.psoGatherFilmPlate)
        enc.setBuffer(filmRowPtrBuf, offset: 0, index: 0)
        enc.setBuffer(filmIncSlotBuf, offset: 0, index: 1)
        enc.setBuffer(filmDOFsBuf, offset: 0, index: 2)
        enc.setBuffer(plateDOFsBuf, offset: 0, index: 3)
        enc.setBuffer(elemFilmForceBuf, offset: 0, index: 4)
        enc.setBuffer(elemPlateForceBuf, offset: 0, index: 5)
        enc.setBuffer(gradHiBuf, offset: 0, index: 6)
        enc.setBuffer(gradLoBuf, offset: 0, index: 7)
        var nFilmNodesU = UInt32(nFilmNodes)
        var nPlanarU = UInt32(nPlanarDOFs)
        enc.setBytes(&nFilmNodesU, length: MemoryLayout<UInt32>.stride, index: 8)
        enc.setBytes(&nPlanarU, length: MemoryLayout<UInt32>.stride, index: 9)
        let tgGFP = min(256, ctx.psoGatherFilmPlate.maxTotalThreadsPerThreadgroup)
        enc.dispatchThreads(
            MTLSize(width: nFilmNodes, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: tgGFP, height: 1, depth: 1)
        )

        if nSubDOFs > 0 {
            enc.setComputePipelineState(ctx.pso5DGatherSub)
            enc.setBuffer(subRowPtrBuf, offset: 0, index: 0)
            enc.setBuffer(subIncSlotBuf, offset: 0, index: 1)
            enc.setBuffer(subDOFsBuf, offset: 0, index: 2)
            enc.setBuffer(elemSubForceBuf, offset: 0, index: 3)
            enc.setBuffer(gradHiBuf, offset: 0, index: 4)
            enc.setBuffer(gradLoBuf, offset: 0, index: 5)
            var nSubNodesU = UInt32(nSubNodes)
            var nFilmDOFsU = UInt32(nFilmDOFs)
            enc.setBytes(&nSubNodesU, length: MemoryLayout<UInt32>.stride, index: 6)
            enc.setBytes(&nFilmDOFsU, length: MemoryLayout<UInt32>.stride, index: 7)
            let tgGS = min(256, ctx.pso5DGatherSub.maxTotalThreadsPerThreadgroup)
            enc.dispatchThreads(
                MTLSize(width: nSubNodes, height: 1, depth: 1),
                threadsPerThreadgroup: MTLSize(width: tgGS, height: 1, depth: 1)
            )
        }

        enc.setComputePipelineState(ctx.pso8DReduce)
        enc.setBuffer(elemScalarBuf, offset: 0, index: 0)
        enc.setBuffer(groupPartialBuf, offset: 0, index: 1)
        var nElemsU = UInt32(nElems)
        enc.setBytes(&nElemsU, length: MemoryLayout<UInt32>.stride, index: 2)
        enc.dispatchThreadgroups(
            MTLSize(width: nGroups, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: tgRed, height: 1, depth: 1)
        )

        enc.endEncoding()
        cb.commit()

        cpuOverlap(&gradAccum)

        cb.waitUntilCompleted()
        guard cb.status == .completed else { return nil }

        let pPtr = groupPartialBuf.contents().bindMemory(to: DFHost.self, capacity: nGroups * 8)
        var eMem = 0.0, eBend = 0.0, ePerp = 0.0, eFrac = 0.0, eInt = 0.0, eSub = 0.0, sFilm = 0.0, sSub = 0.0
        for g in 0..<nGroups {
            let b = g * 8
            eMem  += Double(pPtr[b + 0].hi) + Double(pPtr[b + 0].lo)
            eBend += Double(pPtr[b + 1].hi) + Double(pPtr[b + 1].lo)
            ePerp += Double(pPtr[b + 2].hi) + Double(pPtr[b + 2].lo)
            eFrac += Double(pPtr[b + 3].hi) + Double(pPtr[b + 3].lo)
            eInt  += Double(pPtr[b + 4].hi) + Double(pPtr[b + 4].lo)
            eSub  += Double(pPtr[b + 5].hi) + Double(pPtr[b + 5].lo)
            sFilm += Double(pPtr[b + 6].hi) + Double(pPtr[b + 6].lo)
            sSub  += Double(pPtr[b + 7].hi) + Double(pPtr[b + 7].lo)
        }
        guard eMem.isFinite, eBend.isFinite, ePerp.isFinite, eFrac.isFinite,
              eInt.isFinite, eSub.isFinite, sFilm.isFinite, sSub.isFinite else {
            return nil
        }

        let gHi = gradHiBuf.contents().bindMemory(to: Float.self, capacity: nFree)
        let gLo = gradLoBuf.contents().bindMemory(to: Float.self, capacity: nFree)
        tmpHiD.withUnsafeMutableBufferPointer { hiBuf in
            tmpLoD.withUnsafeMutableBufferPointer { loBuf in
                guard let hiPtr = hiBuf.baseAddress, let loPtr = loBuf.baseAddress else { return }
                vDSP_vspdp(gHi, 1, hiPtr, 1, vDSP_Length(nFree))
                vDSP_vspdp(gLo, 1, loPtr, 1, vDSP_Length(nFree))
                vDSP_vaddD(hiPtr, 1, loPtr, 1, hiPtr, 1, vDSP_Length(nFree))
                gradAccum.withUnsafeMutableBufferPointer { dst in
                    guard let dstPtr = dst.baseAddress else { return }
                    vDSP_vaddD(dstPtr, 1, hiPtr, 1, dstPtr, 1, vDSP_Length(nFree))
                }
            }
        }

        return (eMem, eBend, ePerp, eFrac, eInt, eSub, sFilm, sSub)
    }
}
