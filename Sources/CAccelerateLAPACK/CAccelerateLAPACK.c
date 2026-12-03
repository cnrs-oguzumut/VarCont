#ifndef ACCELERATE_NEW_LAPACK
#define ACCELERATE_NEW_LAPACK 1
#endif
#include <Accelerate/Accelerate.h>
#include <stdlib.h>
#include "CAccelerateLAPACK.h"

int32_t vc_dsbevx_upper(
    int32_t n,
    int32_t kd,
    double *ab,
    int32_t kCount,
    int32_t computeVectors,
    double *evalsOut,
    double *evecsOut,
    int32_t *mOut
) {
    if (n <= 0 || kCount <= 0) {
        if (mOut) *mOut = 0;
        return 0;
    }
    if (!ab || !evalsOut || (computeVectors && !evecsOut)) {
        if (mOut) *mOut = 0;
        return -1;
    }
    __LAPACK_int ln = (__LAPACK_int)n;
    __LAPACK_int lkd = (__LAPACK_int)kd;
    __LAPACK_int ldab = lkd + 1;
    __LAPACK_int il = 1;
    __LAPACK_int iu = (__LAPACK_int)(kCount > n ? n : kCount);
    double vl = 0.0;
    double vu = 0.0;
    char sfminChar = 'S';
    double abstol = 2.0 * dlamch_(&sfminChar);
    __LAPACK_int m = 0;
    __LAPACK_int info = 0;

    char jobz = computeVectors ? 'V' : 'N';
    char range = 'I';
    char uplo = 'U';

    __LAPACK_int ldq = computeVectors ? ln : 1;
    __LAPACK_int ldz = computeVectors ? ln : 1;
    double qDummy = 0.0;
    double zDummy = 0.0;
    double *q = computeVectors ? (double *)malloc((size_t)ln * (size_t)ln * sizeof(double)) : &qDummy;
    double *z = computeVectors ? evecsOut : &zDummy;

    double *work = (double *)malloc((size_t)(7 * ln) * sizeof(double));
    __LAPACK_int *iwork = (__LAPACK_int *)malloc((size_t)(5 * ln) * sizeof(__LAPACK_int));
    __LAPACK_int *ifail = (__LAPACK_int *)malloc((size_t)ln * sizeof(__LAPACK_int));

    if (!q || !work || !iwork || !ifail) {
        if (computeVectors && q) free(q);
        free(work);
        free(iwork);
        free(ifail);
        return -999;
    }

    dsbevx_(
        &jobz, &range, &uplo,
        &ln, &lkd,
        ab, &ldab,
        q, &ldq,
        &vl, &vu,
        &il, &iu,
        &abstol,
        &m,
        evalsOut,
        z, &ldz,
        work, iwork, ifail,
        &info
    );

    if (mOut) *mOut = (int32_t)m;
    if (computeVectors) free(q);
    free(work);
    free(iwork);
    free(ifail);
    return (int32_t)info;
}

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
) {
    if (n <= 0 || kCount <= 0) {
        if (mOut) *mOut = 0;
        return 0;
    }
    if (!ab || !bb || !evalsOut || (computeVectors && !evecsOut)) {
        if (mOut) *mOut = 0;
        return -1;
    }
    __LAPACK_int ln = (__LAPACK_int)n;
    __LAPACK_int lka = (__LAPACK_int)ka;
    __LAPACK_int lkb = (__LAPACK_int)kb;
    __LAPACK_int ldab = lka + 1;
    __LAPACK_int ldbb = lkb + 1;
    __LAPACK_int il = 1;
    __LAPACK_int iu = (__LAPACK_int)(kCount > n ? n : kCount);
    double vl = 0.0;
    double vu = 0.0;
    char sfminChar = 'S';
    double abstol = 2.0 * dlamch_(&sfminChar);
    __LAPACK_int m = 0;
    __LAPACK_int info = 0;

    char jobz = computeVectors ? 'V' : 'N';
    char range = 'I';
    char uplo = 'U';

    __LAPACK_int ldq = computeVectors ? ln : 1;
    __LAPACK_int ldz = computeVectors ? ln : 1;
    double qDummy = 0.0;
    double zDummy = 0.0;
    double *q = computeVectors ? (double *)malloc((size_t)ln * (size_t)ln * sizeof(double)) : &qDummy;
    double *z = computeVectors ? evecsOut : &zDummy;

    double *work = (double *)malloc((size_t)(7 * ln) * sizeof(double));
    __LAPACK_int *iwork = (__LAPACK_int *)malloc((size_t)(5 * ln) * sizeof(__LAPACK_int));
    __LAPACK_int *ifail = (__LAPACK_int *)malloc((size_t)ln * sizeof(__LAPACK_int));

    if (!q || !work || !iwork || !ifail) {
        if (computeVectors && q) free(q);
        free(work);
        free(iwork);
        free(ifail);
        return -999;
    }

    dsbgvx_(
        &jobz, &range, &uplo,
        &ln, &lka, &lkb,
        ab, &ldab,
        bb, &ldbb,
        q, &ldq,
        &vl, &vu,
        &il, &iu,
        &abstol,
        &m,
        evalsOut,
        z, &ldz,
        work, iwork, ifail,
        &info
    );

    if (mOut) *mOut = (int32_t)m;
    if (computeVectors) free(q);
    free(work);
    free(iwork);
    free(ifail);
    return (int32_t)info;
}

int32_t vc_dgesv(
    int32_t n,
    double *aColMajor,
    double *rhsInOut
) {
    if (n <= 0) return 0;
    if (!aColMajor || !rhsInOut) return -1;
    __LAPACK_int ln = (__LAPACK_int)n;
    __LAPACK_int nrhs = 1;
    __LAPACK_int info = 0;
    __LAPACK_int *ipiv = (__LAPACK_int *)malloc((size_t)ln * sizeof(__LAPACK_int));
    if (!ipiv) return -999;

    dgesv_(&ln, &nrhs, aColMajor, &ln, ipiv, rhsInOut, &ln, &info);
    free(ipiv);
    return (int32_t)info;
}

int32_t vc_dgbsv(
    int32_t n,
    int32_t kl,
    int32_t ku,
    double *abColMajor,
    double *rhsInOut
) {
    if (n <= 0) return 0;
    if (!abColMajor || !rhsInOut) return -1;
    __LAPACK_int ln = (__LAPACK_int)n;
    __LAPACK_int lkl = (__LAPACK_int)kl;
    __LAPACK_int lku = (__LAPACK_int)ku;
    __LAPACK_int ldab = 2 * lkl + lku + 1;
    __LAPACK_int nrhs = 1;
    __LAPACK_int info = 0;
    __LAPACK_int *ipiv = (__LAPACK_int *)malloc((size_t)ln * sizeof(__LAPACK_int));
    if (!ipiv) return -999;

    dgbsv_(&ln, &lkl, &lku, &nrhs, abColMajor, &ldab, ipiv, rhsInOut, &ln, &info);
    free(ipiv);
    return (int32_t)info;
}

int32_t vc_dstev(
    int32_t n,
    double *diag,
    double *offDiag,
    double *evecsColMajor
) {
    if (n <= 0) return 0;
    if (!diag || (n > 1 && !offDiag) || !evecsColMajor) return -1;
    __LAPACK_int ln = (__LAPACK_int)n;
    __LAPACK_int ldz = ln;
    __LAPACK_int info = 0;
    char jobz = 'V';
    size_t workLen = (size_t)(ln > 1 ? 2 * ln - 2 : 1);
    double *work = (double *)malloc(workLen * sizeof(double));
    if (!work) return -999;

    dstev_(&jobz, &ln, diag, offDiag, evecsColMajor, &ldz, work, &info);
    free(work);
    return (int32_t)info;
}
