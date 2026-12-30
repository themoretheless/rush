// Minimal numerical mock of cuBLAS, cuDNN, and NCCL C APIs for verifying
// Rush 2's dynamic-loaded assembly bindings (cublas.S, cudnn.S, nccl.S) end-to-end.
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

// ---- FP16 / BF16 / FP8 E4M3 conversion helpers ----
static float f16_to_f32(uint16_t h) {
    uint32_t s = (uint32_t)(h & 0x8000u) << 16;
    uint32_t e = (h >> 10) & 0x1Fu;
    uint32_t m = h & 0x3FFu;
    uint32_t f;
    if (e == 0) {
        if (m == 0) { f = s; }
        else {
            float v = (float)m / 1024.0f * (1.0f / 16384.0f);
            return s ? -v : v;
        }
    } else if (e == 31) {
        f = s | 0x7F800000u | (m << 13);
    } else {
        f = s | ((e - 15 + 127) << 23) | (m << 13);
    }
    float out; memcpy(&out, &f, 4); return out;
}

static uint16_t f32_to_f16(float x) {
    uint32_t f; memcpy(&f, &x, 4);
    uint16_t s = (uint16_t)((f >> 16) & 0x8000u);
    int e = (int)((f >> 23) & 0xFFu) - 127 + 15;
    uint32_t m = f & 0x7FFFFFu;
    if (e <= 0) return s;
    if (e >= 31) return (uint16_t)(s | 0x7C00u);
    return (uint16_t)(s | (e << 10) | (m >> 13));
}

static float bf16_to_f32(uint16_t b) {
    uint32_t f = (uint32_t)b << 16;
    float out; memcpy(&out, &f, 4); return out;
}

static uint16_t f32_to_bf16(float x) {
    uint32_t f; memcpy(&f, &x, 4);
    return (uint16_t)((f + 0x8000u) >> 16);
}

static float fp8e4m3_to_f32(uint8_t b) {
    uint32_t s = (uint32_t)(b & 0x80u) << 24;
    int e = (b >> 3) & 0x0F;
    int m = b & 0x07;
    if (e == 0) {
        float v = (float)m * (1.0f / 512.0f);
        return s ? -v : v;
    }
    if (e == 15 && m == 7) return NAN;
    uint32_t f = s | ((uint32_t)(e - 7 + 127) << 23) | ((uint32_t)m << 20);
    float out; memcpy(&out, &f, 4); return out;
}

static float read_elem(const void *buf, int idx, int dtype) {
    if (dtype == 0) return ((const float *)buf)[idx];
    if (dtype == 2) return f16_to_f32(((const uint16_t *)buf)[idx]);
    if (dtype == 14) return bf16_to_f32(((const uint16_t *)buf)[idx]);
    if (dtype == 28) return fp8e4m3_to_f32(((const uint8_t *)buf)[idx]);
    return 0.0f;
}

static void write_elem(void *buf, int idx, int dtype, float v) {
    if (dtype == 0) ((float *)buf)[idx] = v;
    else if (dtype == 2) ((uint16_t *)buf)[idx] = f32_to_f16(v);
    else if (dtype == 14) ((uint16_t *)buf)[idx] = f32_to_bf16(v);
}

// ---- cuBLAS mock ----
int cublasCreate_v2(void **h) { *h = malloc(8); return *h ? 0 : 1; }
int cublasDestroy_v2(void *h) { free(h); return 0; }
int cublasSetMathMode(void *h, int mode) { (void)h; (void)mode; return 0; }

// Column-major C[m, n] = alpha * A[m, k] * B[k, n] + beta * C[m, n]
int cublasGemmEx(void *handle, int transa, int transb, int m, int n, int k,
                 const void *alpha, const void *A, int Atype, int lda,
                 const void *B, int Btype, int ldb,
                 const void *beta, void *C, int Ctype, int ldc,
                 int computeType, int algo) {
    (void)handle; (void)computeType; (void)algo;
    float a = *(const float *)alpha;
    float b = *(const float *)beta;
    for (int j = 0; j < n; j++) {
        for (int i = 0; i < m; i++) {
            float acc = 0.0f;
            for (int p = 0; p < k; p++) {
                float av = read_elem(A, transa ? (p + i * lda) : (i + p * lda), Atype);
                float bv = read_elem(B, transb ? (j + p * ldb) : (p + j * ldb), Btype);
                acc += av * bv;
            }
            float prev = (b != 0.0f) ? read_elem(C, i + j * ldc, Ctype) : 0.0f;
            write_elem(C, i + j * ldc, Ctype, a * acc + b * prev);
        }
    }
    return 0;
}

int cublasGemmStridedBatchedEx(void *handle, int transa, int transb, int m, int n, int k,
                 const void *alpha, const void *A, int Atype, int lda, long long strideA,
                 const void *B, int Btype, int ldb, long long strideB,
                 const void *beta, void *C, int Ctype, int ldc, long long strideC,
                 int batchCount, int computeType, int algo) {
    int esA = (Atype == 0) ? 4 : (Atype == 2 || Atype == 14) ? 2 : 1;
    int esB = (Btype == 0) ? 4 : (Btype == 2 || Btype == 14) ? 2 : 1;
    int esC = (Ctype == 0) ? 4 : 2;
    for (int bi = 0; bi < batchCount; bi++) {
        const char *ap = (const char *)A + bi * strideA * esA;
        const char *bp = (const char *)B + bi * strideB * esB;
        char *cp = (char *)C + bi * strideC * esC;
        int st = cublasGemmEx(handle, transa, transb, m, n, k, alpha, ap, Atype, lda, bp, Btype, ldb, beta, cp, Ctype, ldc, computeType, algo);
        if (st != 0) return st;
    }
    return 0;
}

// ---- cuDNN mock ----
typedef struct { int n, c, h, w; } FakeDesc;
typedef struct { int ph, pw, sh, sw, dh, dv; } FakeConv;
typedef struct { int mode; double coef; } FakeAct;

size_t cudnnGetVersion(void) { return 90300; }
int cudnnCreate(void **h) { *h = malloc(8); return *h ? 0 : 1; }
int cudnnDestroy(void *h) { free(h); return 0; }
int cudnnCreateTensorDescriptor(void **d) { *d = calloc(1, sizeof(FakeDesc)); return 0; }
int cudnnSetTensor4dDescriptor(void *d, int fmt, int dt, int n, int c, int h, int w) {
    (void)fmt; (void)dt; FakeDesc *p = (FakeDesc *)d; p->n = n; p->c = c; p->h = h; p->w = w; return 0;
}
int cudnnDestroyTensorDescriptor(void *d) { free(d); return 0; }
int cudnnCreateFilterDescriptor(void **d) { *d = calloc(1, sizeof(FakeDesc)); return 0; }
int cudnnSetFilter4dDescriptor(void *d, int dt, int fmt, int k, int c, int h, int w) {
    (void)dt; (void)fmt; FakeDesc *p = (FakeDesc *)d; p->n = k; p->c = c; p->h = h; p->w = w; return 0;
}
int cudnnDestroyFilterDescriptor(void *d) { free(d); return 0; }
int cudnnCreateConvolutionDescriptor(void **d) { *d = calloc(1, sizeof(FakeConv)); return 0; }
int cudnnSetConvolution2dDescriptor(void *d, int ph, int pw, int u, int v, int dh, int dv, int mode, int dt) {
    (void)mode; (void)dt; FakeConv *p = (FakeConv *)d; p->ph = ph; p->pw = pw; p->sh = u; p->sw = v; p->dh = dh; p->dv = dv; return 0;
}
int cudnnSetConvolutionMathType(void *d, int mt) { (void)d; (void)mt; return 0; }
int cudnnDestroyConvolutionDescriptor(void *d) { free(d); return 0; }
int cudnnCreateActivationDescriptor(void **d) { *d = calloc(1, sizeof(FakeAct)); return 0; }
int cudnnSetActivationDescriptor(void *d, int mode, int nan_prop, double coef) {
    (void)nan_prop; FakeAct *p = (FakeAct *)d; p->mode = mode; p->coef = coef; return 0;
}
int cudnnDestroyActivationDescriptor(void *d) { free(d); return 0; }

int cudnnConvolutionForward(void *h, const void *alpha, void *xd, const void *x,
                            void *wd, const void *w, void *cd, int algo,
                            void *ws, size_t wss, const void *beta, void *yd, void *y) {
    (void)h; (void)algo; (void)ws; (void)wss;
    FakeDesc *X = (FakeDesc *)xd, *W = (FakeDesc *)wd, *Y = (FakeDesc *)yd;
    FakeConv *C = (FakeConv *)cd;
    float a = *(const float *)alpha, b = *(const float *)beta;
    const float *xp = (const float *)x, *wp = (const float *)w;
    float *yp = (float *)y;
    for (int n = 0; n < X->n; n++)
        for (int k = 0; k < W->n; k++)
            for (int oh = 0; oh < Y->h; oh++)
                for (int ow = 0; ow < Y->w; ow++) {
                    float acc = 0.0f;
                    for (int c = 0; c < X->c; c++)
                        for (int kh = 0; kh < W->h; kh++)
                            for (int kw = 0; kw < W->w; kw++) {
                                int ih = oh * C->sh + kh * C->dh - C->ph;
                                int iw = ow * C->sw + kw * C->dv - C->pw;
                                if (ih >= 0 && ih < X->h && iw >= 0 && iw < X->w) {
                                    float xv = xp[((n * X->c + c) * X->h + ih) * X->w + iw];
                                    float wv = wp[((k * W->c + c) * W->h + kh) * W->w + kw];
                                    acc += xv * wv;
                                }
                            }
                    int yi = ((n * Y->c + k) * Y->h + oh) * Y->w + ow;
                    yp[yi] = a * acc + (b != 0.0f ? b * yp[yi] : 0.0f);
                }
    return 0;
}

int cudnnConvolutionBackwardData(void *h, const void *alpha, void *wd, const void *w,
                                 void *dyd, const void *dy, void *cd, int algo,
                                 void *ws, size_t wss, const void *beta, void *dxd, void *dx) {
    (void)h; (void)algo; (void)ws; (void)wss;
    FakeDesc *X = (FakeDesc *)dxd, *W = (FakeDesc *)wd, *Y = (FakeDesc *)dyd;
    FakeConv *C = (FakeConv *)cd;
    float a = *(const float *)alpha, b = *(const float *)beta;
    const float *wp = (const float *)w, *dyp = (const float *)dy;
    float *dxp = (float *)dx;
    int total = X->n * X->c * X->h * X->w;
    for (int i = 0; i < total; i++) dxp[i] = (b != 0.0f) ? b * dxp[i] : 0.0f;
    for (int n = 0; n < X->n; n++)
        for (int k = 0; k < W->n; k++)
            for (int oh = 0; oh < Y->h; oh++)
                for (int ow = 0; ow < Y->w; ow++) {
                    float g = a * dyp[((n * Y->c + k) * Y->h + oh) * Y->w + ow];
                    for (int c = 0; c < X->c; c++)
                        for (int kh = 0; kh < W->h; kh++)
                            for (int kw = 0; kw < W->w; kw++) {
                                int ih = oh * C->sh + kh * C->dh - C->ph;
                                int iw = ow * C->sw + kw * C->dv - C->pw;
                                if (ih >= 0 && ih < X->h && iw >= 0 && iw < X->w) {
                                    dxp[((n * X->c + c) * X->h + ih) * X->w + iw] += g * wp[((k * W->c + c) * W->h + kh) * W->w + kw];
                                }
                            }
                }
    return 0;
}

int cudnnConvolutionBackwardFilter(void *h, const void *alpha, void *xd, const void *x,
                                   void *dyd, const void *dy, void *cd, int algo,
                                   void *ws, size_t wss, const void *beta, void *dwd, void *dw) {
    (void)h; (void)algo; (void)ws; (void)wss;
    FakeDesc *X = (FakeDesc *)xd, *W = (FakeDesc *)dwd, *Y = (FakeDesc *)dyd;
    FakeConv *C = (FakeConv *)cd;
    float a = *(const float *)alpha, b = *(const float *)beta;
    const float *xp = (const float *)x, *dyp = (const float *)dy;
    float *dwp = (float *)dw;
    int total = W->n * W->c * W->h * W->w;
    for (int i = 0; i < total; i++) dwp[i] = (b != 0.0f) ? b * dwp[i] : 0.0f;
    for (int n = 0; n < X->n; n++)
        for (int k = 0; k < W->n; k++)
            for (int oh = 0; oh < Y->h; oh++)
                for (int ow = 0; ow < Y->w; ow++) {
                    float g = a * dyp[((n * Y->c + k) * Y->h + oh) * Y->w + ow];
                    for (int c = 0; c < X->c; c++)
                        for (int kh = 0; kh < W->h; kh++)
                            for (int kw = 0; kw < W->w; kw++) {
                                int ih = oh * C->sh + kh * C->dh - C->ph;
                                int iw = ow * C->sw + kw * C->dv - C->pw;
                                if (ih >= 0 && ih < X->h && iw >= 0 && iw < X->w) {
                                    dwp[((k * W->c + c) * W->h + kh) * W->w + kw] += g * xp[((n * X->c + c) * X->h + ih) * X->w + iw];
                                }
                            }
                }
    return 0;
}

int cudnnSoftmaxForward(void *h, int algo, int mode, const void *alpha, void *xd, const void *x,
                        const void *beta, void *yd, void *y) {
    (void)h; (void)algo; (void)mode; (void)yd;
    FakeDesc *X = (FakeDesc *)xd;
    float a = *(const float *)alpha, b = *(const float *)beta;
    const float *xp = (const float *)x; float *yp = (float *)y;
    int rows = X->n * X->c * X->h, cols = X->w;
    for (int r = 0; r < rows; r++) {
        float m = -INFINITY, s = 0.0f;
        for (int c = 0; c < cols; c++) if (xp[r * cols + c] > m) m = xp[r * cols + c];
        for (int c = 0; c < cols; c++) s += expf(xp[r * cols + c] - m);
        for (int c = 0; c < cols; c++) {
            float v = expf(xp[r * cols + c] - m) / s;
            yp[r * cols + c] = a * v + (b != 0.0f ? b * yp[r * cols + c] : 0.0f);
        }
    }
    return 0;
}

int cudnnActivationForward(void *h, void *ad, const void *alpha, void *xd, const void *x,
                           const void *beta, void *yd, void *y) {
    (void)h; (void)yd;
    FakeDesc *X = (FakeDesc *)xd; FakeAct *A = (FakeAct *)ad;
    float a = *(const float *)alpha, b = *(const float *)beta;
    const float *xp = (const float *)x; float *yp = (float *)y;
    int n = X->n * X->c * X->h * X->w;
    for (int i = 0; i < n; i++) {
        float v = xp[i];
        if (A->mode == 1) v = v > 0.0f ? v : 0.0f;
        else if (A->mode == 0) v = 1.0f / (1.0f + expf(-v));
        else if (A->mode == 2) v = tanhf(v);
        yp[i] = a * v + (b != 0.0f ? b * yp[i] : 0.0f);
    }
    return 0;
}

// ---- NCCL mock ----
typedef struct { uint8_t internal[128]; } FakeNcclUid;
typedef struct { int rank, nranks; } FakeNcclComm;

int ncclGetVersion(int *v) { *v = 22304; return 0; }
int ncclGetUniqueId(FakeNcclUid *id) {
    for (int i = 0; i < 128; i++) id->internal[i] = (uint8_t)(i + 1);
    return 0;
}
int ncclCommInitRank(void **comm, int nranks, FakeNcclUid uid, int rank) {
    (void)uid;
    FakeNcclComm *c = (FakeNcclComm *)malloc(sizeof(FakeNcclComm));
    c->rank = rank; c->nranks = nranks;
    *comm = c;
    return 0;
}
int ncclCommInitAll(void **comms, int ndev, const int *devlist) {
    (void)devlist;
    for (int i = 0; i < ndev; i++) {
        FakeNcclComm *c = (FakeNcclComm *)malloc(sizeof(FakeNcclComm));
        c->rank = i; c->nranks = ndev;
        comms[i] = c;
    }
    return 0;
}
int ncclCommDestroy(void *comm) { free(comm); return 0; }
int ncclGroupStart(void) { return 0; }
int ncclGroupEnd(void) { return 0; }

int ncclAllReduce(const void *s, void *r, size_t count, int dt, int op, void *comm, void *stream) {
    (void)comm; (void)stream; (void)dt;
    const float *sp = (const float *)s; float *rp = (float *)r;
    for (size_t i = 0; i < count; i++) {
        if (op == 0) rp[i] = sp[i] * 2.0f;       // simulated 2-rank sum
        else if (op == 4) rp[i] = sp[i];         // simulated avg
        else rp[i] = sp[i];
    }
    return 0;
}

int ncclBroadcast(const void *s, void *r, size_t count, int dt, int root, void *comm, void *stream) {
    (void)dt; (void)root; (void)comm; (void)stream;
    memcpy(r, s, count * sizeof(float));
    return 0;
}

int ncclAllGather(const void *s, void *r, size_t sendcount, int dt, void *comm, void *stream) {
    (void)dt; (void)stream;
    FakeNcclComm *c = (FakeNcclComm *)comm;
    int nr = c ? c->nranks : 1;
    for (int k = 0; k < nr; k++) memcpy((char *)r + k * sendcount * sizeof(float), s, sendcount * sizeof(float));
    return 0;
}

int ncclReduceScatter(const void *s, void *r, size_t recvcount, int dt, int op, void *comm, void *stream) {
    (void)dt; (void)op; (void)comm; (void)stream;
    memcpy(r, s, recvcount * sizeof(float));
    return 0;
}

int ncclSend(const void *s, size_t count, int dt, int peer, void *comm, void *stream) {
    (void)s; (void)count; (void)dt; (void)peer; (void)comm; (void)stream; return 0;
}
int ncclRecv(void *r, size_t count, int dt, int peer, void *comm, void *stream) {
    (void)r; (void)count; (void)dt; (void)peer; (void)comm; (void)stream; return 0;
}
