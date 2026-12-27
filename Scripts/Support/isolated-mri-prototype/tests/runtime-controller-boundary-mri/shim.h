#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
void *fixture_runtime_new(void);
int fixture_runtime_begin(void *,void *,const int *,const char *,const char *);
int fixture_runtime_verify_cleanup_boundary(void *);
int fixture_runtime_retire(void *);
int fixture_runtime_unloadable(void *);
int fixture_runtime_transferred(void *);
int fixture_runtime_error(void *);
int fixture_runtime_state(void *);
const char *fixture_runtime_stage(void *);
void fixture_runtime_delete(void *);
uint64_t fixture_runtime_token(void);
#ifdef __cplusplus
}
#endif
