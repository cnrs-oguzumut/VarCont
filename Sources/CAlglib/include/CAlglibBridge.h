#ifndef VC_WOLFE_BRIDGE_H
#define VC_WOLFE_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Callback invoked by the Wolfe L-BFGS optimizer to evaluate `f(z)` and `grad_z(z)`.
/// Set `*should_stop = 1` to request clean early termination.
typedef void (*vc_wolfe_fg_callback)(
    const double *z,
    int32_t n,
    double *out_f,
    double *out_grad,
    int32_t *should_stop,
    void *ctx
);

/// Optional callback invoked at each accepted inner optimization step (`z[0..<n]`).
typedef void (*vc_wolfe_step_callback)(
    const double *z,
    int32_t n,
    double f_val,
    void *ctx
);

/// Returns `1` when the optional local Wolfe L-BFGS backend is compiled in, `0` on public builds.
__attribute__((visibility("default")))
int32_t vc_wolfe_is_available(void);

/// Run Wolfe L-BFGS in transformed/unconstrained coordinates `z[0..<n]`.
///
/// - `z`: initial guess on input, last accepted iterate on output (length `n`).
/// - `corrections`: L-BFGS history depth `m` (clamped to `[1, n]`).
/// - `epsg`, `epsf`, `epsx`, `maxits`: optimizer stopping tolerances.
/// - `step_cb`: optional per-iteration callback at accepted iterates (pass `NULL` when unused).
/// - Returns `0` on success, non-zero if an error or exception occurred.
__attribute__((visibility("default")))
int32_t vc_wolfe_minlbfgs(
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
);

#ifdef __cplusplus
}
#endif

#endif /* VC_WOLFE_BRIDGE_H */
