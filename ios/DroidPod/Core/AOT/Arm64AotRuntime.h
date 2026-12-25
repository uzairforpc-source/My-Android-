#ifndef ARM64_AOT_RUNTIME_H
#define ARM64_AOT_RUNTIME_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    DP_EXEC_MODE_AOT_NATIVE = 0,
    DP_EXEC_MODE_TCI_FALLBACK = 1
} dp_exec_mode_t;

typedef struct {
    int32_t phase;      /* 0=down, 1=move, 2=up, 3=cancel */
    float norm_x;       /* 0.0 .. 1.0 */
    float norm_y;       /* 0.0 .. 1.0 */
    uint64_t timestamp_ns;
} dp_touch_event_t;

typedef struct {
    bool jit_available;
    bool aot_bundle_loaded;
    dp_exec_mode_t active_mode;
    uint32_t touch_events_queued;
    uint32_t syscalls_dispatched;
    char aot_frameworks_dir[512];
    char shared_dir[512];
    char system_overlay_dir[512];
} dp_runtime_status_t;

bool dp_runtime_detect_jit(void);
void dp_runtime_configure_paths(
    const char *frameworks_dir,
    const char *shared_dir,
    const char *overlay_upper_dir
);
bool dp_runtime_probe_aot_dylib(const char *dylib_path);
void dp_runtime_push_touch(int32_t phase, float norm_x, float norm_y);
int dp_runtime_drain_touches(dp_touch_event_t *out_events, int max_events);
int64_t dp_runtime_shim_syscall(int64_t nr, int64_t arg0, int64_t arg1, int64_t arg2);
void dp_runtime_get_status(dp_runtime_status_t *out_status);

#ifdef __cplusplus
}
#endif

#endif /* ARM64_AOT_RUNTIME_H */
