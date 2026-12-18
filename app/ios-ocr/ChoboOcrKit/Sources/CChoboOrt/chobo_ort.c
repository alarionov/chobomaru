#include "chobo_ort.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ort/onnxruntime_c_api.h"   // headers of the ORT build that is linked (1.28.0)

static const OrtApi* g_api;
static OrtEnv* g_env;

struct chobo_ort_session { OrtSession* s; OrtMemoryInfo* mem; };
struct chobo_ort_value { OrtValue* v; };

static int fail(OrtStatus* st, char* err, int errlen) {
    if (!st) return 0;
    if (err && errlen > 0) snprintf(err, (size_t)errlen, "%s", g_api->GetErrorMessage(st));
    g_api->ReleaseStatus(st);
    return 1;
}

int chobo_ort_init(char* err, int errlen) {
    if (g_env) return 0;
    g_api = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    if (!g_api) { if (err) snprintf(err, (size_t)errlen, "ORT API version %d unavailable", ORT_API_VERSION); return 1; }
    if (fail(g_api->CreateEnv(ORT_LOGGING_LEVEL_ERROR, "chobo_ocr", &g_env), err, errlen)) return 1;
    // Telemetry: a no-op outside Windows builds; switched off anyway (the iOS 1.28 package links no network code).
    if (fail(g_api->DisableTelemetryEvents(g_env), err, errlen)) return 1;
    return 0;
}

const char* chobo_ort_version(void) { return OrtGetApiBase()->GetVersionString(); }

chobo_ort_session* chobo_ort_open(const char* path, int threads, char* err, int errlen) {
    if (chobo_ort_init(err, errlen)) return NULL;
    OrtSessionOptions* so = NULL;
    if (fail(g_api->CreateSessionOptions(&so), err, errlen)) return NULL;
    chobo_ort_session* r = calloc(1, sizeof *r);
    int bad = fail(g_api->SetIntraOpNumThreads(so, threads), err, errlen)
           || fail(g_api->SetInterOpNumThreads(so, 1), err, errlen)
           || fail(g_api->SetSessionExecutionMode(so, ORT_SEQUENTIAL), err, errlen)
           || fail(g_api->SetSessionGraphOptimizationLevel(so, ORT_ENABLE_ALL), err, errlen)
           || fail(g_api->DisableCpuMemArena(so), err, errlen)
           || fail(g_api->AddSessionConfigEntry(so, "session.intra_op.allow_spinning", "0"), err, errlen)
           || fail(g_api->SetSessionLogSeverityLevel(so, 3), err, errlen)
           || fail(g_api->CreateSession(g_env, path, so, &r->s), err, errlen)
           || fail(g_api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &r->mem), err, errlen);
    g_api->ReleaseSessionOptions(so);
    if (bad) { chobo_ort_close(r); return NULL; }
    return r;
}

void chobo_ort_close(chobo_ort_session* r) {
    if (!r) return;
    if (r->s) g_api->ReleaseSession(r->s);
    if (r->mem) g_api->ReleaseMemoryInfo(r->mem);
    free(r);
}

int64_t chobo_ort_output_last_dim(chobo_ort_session* r) {
    OrtTypeInfo* ti = NULL; const OrtTensorTypeAndShapeInfo* tsi = NULL; size_t n = 0; int64_t dims[8];
    int64_t out = -1;
    if (g_api->SessionGetOutputTypeInfo(r->s, 0, &ti)) return -1;
    if (!g_api->CastTypeInfoToTensorInfo(ti, &tsi) && tsi && !g_api->GetDimensionsCount(tsi, &n) && n > 0 && n <= 8
        && !g_api->GetDimensions(tsi, dims, n))
        out = dims[n - 1];
    g_api->ReleaseTypeInfo(ti);
    return out;
}

chobo_ort_value* chobo_ort_run(chobo_ort_session* r, const float* x, const int64_t* shape, int ndim, char* err, int errlen) {
    size_t n = 1;
    for (int i = 0; i < ndim; i++) n *= (size_t)shape[i];
    OrtValue* in = NULL;
    if (fail(g_api->CreateTensorWithDataAsOrtValue(r->mem, (void*)x, n * sizeof(float), shape, (size_t)ndim,
                                                    ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &in), err, errlen)) return NULL;
    char* out_name = NULL; OrtAllocator* alloc = NULL;
    (void)g_api->GetAllocatorWithDefaultOptions(&alloc);
    if (fail(g_api->SessionGetOutputName(r->s, 0, alloc, &out_name), err, errlen)) { g_api->ReleaseValue(in); return NULL; }
    const char* in_names[1] = {"x"};
    const char* out_names[1] = {out_name};
    OrtValue* out = NULL;
    OrtStatus* st = g_api->Run(r->s, NULL, in_names, (const OrtValue* const*)&in, 1, out_names, 1, &out);
    (void)g_api->AllocatorFree(alloc, out_name);
    g_api->ReleaseValue(in);
    if (fail(st, err, errlen)) return NULL;
    chobo_ort_value* v = calloc(1, sizeof *v);
    v->v = out;
    return v;
}

const float* chobo_ort_value_data(chobo_ort_value* v, int64_t* shape, int* ndim) {
    OrtTensorTypeAndShapeInfo* info = NULL; size_t n = 0; void* p = NULL;
    *ndim = 0;
    if (g_api->GetTensorTypeAndShape(v->v, &info)) return NULL;
    if (!g_api->GetDimensionsCount(info, &n) && n <= 8 && !g_api->GetDimensions(info, shape, n)) *ndim = (int)n;
    g_api->ReleaseTensorTypeAndShapeInfo(info);
    if (g_api->GetTensorMutableData(v->v, &p)) return NULL;
    return (const float*)p;
}

void chobo_ort_release(chobo_ort_value* v) {
    if (!v) return;
    if (v->v) g_api->ReleaseValue(v->v);
    free(v);
}
