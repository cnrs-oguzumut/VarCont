#ifndef CACCELERATE_LAPACK_H
#define CACCELERATE_LAPACK_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Computes the lowest `kCount` eigenvalues (and optionally eigenvectors) of an n-by-n
/// real symmetric banded matrix stored in column-major upper-banded format:
///   ab[j * (kd + 1) + (kd + i - j)] = A(i, j) for max(0, j - kd) <= i <= j.
/// NOTE: `ab` is overwritten in place by LAPACK.
/// `evalsOut` must have capacity >= `n`.
/// If `computeVectors != 0`, `evecsOut` must have capacity >= `n * kCount` (column-major:
/// eigenvector m is at evecsOut[m * n ... (m + 1) * n - 1]).
/// Returns LAPACK info (0 on success).
int32_t vc_dsbevx_upper(
    int32_t n,
    int32_t kd,
    double *ab,
    int32_t kCount,
    int32_t computeVectors,
    double *evalsOut,
    double *evecsOut,
    int32_t *mOut
);

/// Computes the lowest `kCount` generalized eigenvalues (and optionally eigenvectors)
/// of A x = lambda B x where A and B are real symmetric upper-banded (B SPD).
/// Both `ab` (ldab = ka + 1) and `bb` (ldbb = kb + 1) are overwritten in place.
/// `evalsOut` must have capacity >= `n`.
/// If `computeVectors != 0`, `evecsOut` must have capacity >= `n * kCount`.
int32_t vc_dsbgvx_upper(
    int32_t n,
    int32_t ka,
    int32_t kb,
    double *ab,
    double *bb,
    int32_t kCount,
    int32_t computeVectors,
    double *evalsOut,
    double *evecsOut,
    int32_t *mOut
);

/// Solves dense A x = b where A is n-by-n column-major (overwritten with LU).
/// `rhsInOut` has length `n` and is overwritten with `x`.
int32_t vc_dgesv(
    int32_t n,
    double *aColMajor,
    double *rhsInOut
);

/// Solves general banded A x = b with `kl` subdiagonals and `ku` superdiagonals.
/// `abColMajor` has ldab = 2*kl + ku + 1 and total length ldab * n:
///   A(i, j) is stored at abColMajor[j * ldab + (kl + ku + i - j)].
/// Overwritten with LU factors; `rhsInOut` (length n) overwritten with `x`.
int32_t vc_dgbsv(
    int32_t n,
    int32_t kl,
    int32_t ku,
    double *abColMajor,
    double *rhsInOut
);

/// Computes all eigenvalues and eigenvectors of a real symmetric tridiagonal matrix
/// (used for exact Golub-Welsch Gauss-Legendre quadrature nodes and weights).
/// `diag` (length n) is overwritten with eigenvalues in ascending order.
/// `offDiag` (length max(1, n-1)) is overwritten.
/// `evecsColMajor` (length n*n) receives eigenvectors column-by-column.
int32_t vc_dstev(
    int32_t n,
    double *diag,
    double *offDiag,
    double *evecsColMajor
);

#ifdef __cplusplus
}
#endif

#endif
