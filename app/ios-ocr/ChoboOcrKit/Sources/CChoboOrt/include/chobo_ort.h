// Minimal C shim over the ONNX Runtime C API for the chobo OCR (single float input "x", first output).
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct chobo_ort_session chobo_ort_session;
typedef struct chobo_ort_value chobo_ort_value;

/// Creates the process-wide ORT environment once, with telemetry events disabled. 0 = ok.
int chobo_ort_init(char* err, int errlen);
const char* chobo_ort_version(void);
/// CPU session, ORT_SEQUENTIAL, all graph optimisations, no CPU arena, no spinning.
chobo_ort_session* chobo_ort_open(const char* path, int threads, char* err, int errlen);
void chobo_ort_close(chobo_ort_session*);
/// Last dimension of output 0 (number of classes for the recogniser), -1 if dynamic/unknown.
int64_t chobo_ort_output_last_dim(chobo_ort_session*);
/// Runs with input "x" (float32, shape[ndim]); returns the first output (caller releases it).
chobo_ort_value* chobo_ort_run(chobo_ort_session*, const float* x, const int64_t* shape, int ndim, char* err, int errlen);
/// Output data (float32) and shape (up to 8 dims); valid until chobo_ort_release.
const float* chobo_ort_value_data(chobo_ort_value*, int64_t* shape, int* ndim);
void chobo_ort_release(chobo_ort_value*);
#ifdef __cplusplus
}
#endif
