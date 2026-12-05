#include "include/CAlglibBridge.h"
#include <algorithm>
#include <cmath>
#include <cstring>

#if __has_include("alglib/optimization.h")
#define VARCONT_HAS_WOLFE_BACKEND 1
#include "alglib/optimization.h"
#else
#define VARCONT_HAS_WOLFE_BACKEND 0
#endif

extern "C" int32_t vc_wolfe_is_available(void) {
    return VARCONT_HAS_WOLFE_BACKEND;
}

#if VARCONT_HAS_WOLFE_BACKEND
namespace {

struct BridgeContext {
    vc_wolfe_fg_callback cb;
    vc_wolfe_step_callback step_cb;
    void *user_ctx;
    alglib::minlbfgsstate *state;
    int32_t n;
    int32_t stopped;
};

static void wolfe_step_trampoline(
    const alglib::real_1d_array &z,
    double func,
    void *ptr
) {
    auto *b = static_cast<BridgeContext *>(ptr);
    if (b->step_cb) {
        b->step_cb(z.getcontent(), b->n, func, b->user_ctx);
    }
}

static void wolfe_eval_trampoline(
    const alglib::real_1d_array &z,
    double &func,
    alglib::real_1d_array &grad,
    void *ptr
) {
    auto *b = static_cast<BridgeContext *>(ptr);
    int32_t should_stop = 0;
    double f_val = 0.0;
    b->cb(z.getcontent(), b->n, &f_val, grad.getcontent(), &should_stop, b->user_ctx);
    func = f_val;
    if (should_stop && !b->stopped) {
        b->stopped = 1;
        alglib::minlbfgsrequesttermination(*b->state);
    }
}

} // namespace
#endif

extern "C" int32_t vc_wolfe_minlbfgs(
    int32_t n,
    double *z,
    int32_t corrections,
    double epsg,
    double epsf,
    double epsx,
    int32_t maxits,
    vc_wolfe_fg_callback cb,
    vc_wolfe_step_callback step_cb,
    void *ctx,
    int32_t *out_iters,
    int32_t *out_nfev,
    int32_t *out_term_type
) {
#if !VARCONT_HAS_WOLFE_BACKEND
    (void)n; (void)z; (void)corrections; (void)epsg; (void)epsf; (void)epsx; (void)maxits; (void)cb; (void)step_cb; (void)ctx;
    if (out_iters) *out_iters = 0;
    if (out_nfev) *out_nfev = 0;
    if (out_term_type) *out_term_type = -1;
    return -3;
#else
    if (n <= 0 || z == nullptr || cb == nullptr) {
        return -1;
    }
    try {
        alglib::real_1d_array z_arr;
        z_arr.setcontent(static_cast<alglib::ae_int_t>(n), z);

        alglib::ae_int_t m = static_cast<alglib::ae_int_t>(std::max<int32_t>(1, std::min<int32_t>(corrections, n)));
        alglib::minlbfgsstate state;
        alglib::minlbfgsreport rep;

        alglib::minlbfgscreate(m, z_arr, state);
        alglib::minlbfgssetcond(state, epsg, epsf, epsx, static_cast<alglib::ae_int_t>(std::max<int32_t>(1, maxits)));
        if (step_cb != nullptr) {
            alglib::minlbfgssetxrep(state, true);
        }

        BridgeContext bctx{cb, step_cb, ctx, &state, n, 0};

        alglib::minlbfgsoptimize(
            state,
            wolfe_eval_trampoline,
            step_cb ? wolfe_step_trampoline : nullptr,
            &bctx
        );
        alglib::minlbfgsresults(state, z_arr, rep);

        // Always copy the last accepted Wolfe iterate from z_arr.
        std::memcpy(z, z_arr.getcontent(), static_cast<size_t>(n) * sizeof(double));

        if (out_iters) *out_iters = static_cast<int32_t>(rep.iterationscount);
        if (out_nfev) *out_nfev = static_cast<int32_t>(rep.nfev);
        if (out_term_type) *out_term_type = static_cast<int32_t>(rep.terminationtype);
        return 0;
    } catch (...) {
        if (out_iters) *out_iters = 0;
        if (out_nfev) *out_nfev = 0;
        if (out_term_type) *out_term_type = -99;
        return -2;
    }
#endif
}
