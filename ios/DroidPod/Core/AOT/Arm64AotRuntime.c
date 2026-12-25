#include "Arm64AotRuntime.h"
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

/* Linux ARM64 (aarch64) syscall numbers used by the clean-room shim */
#define DP_LNX_NR_OPENAT        56
#define DP_LNX_NR_CLOSE         57
#define DP_LNX_NR_READ          63
#define DP_LNX_NR_WRITE         64
#define DP_LNX_NR_CLOCK_GETTIME 113
#define DP_LNX_NR_GETUID        174
#define DP_LNX_NR_GETEUID       175
#define DP_LNX_NR_GETPID        172

#define DP_TOUCH_RING_CAP 64

static dp_runtime_status_t g_status = {0};
static dp_touch_event_t g_touch_ring[DP_TOUCH_RING_CAP];
static uint32_t g_touch_head = 0;
static uint32_t g_touch_tail = 0;

/* Public csops signature for passive CS_DEBUGGED detection (no private entitlements) */
#if defined(__APPLE__) && TARGET_OS_IPHONE
extern int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);
#define DP_CS_OPS_STATUS 0
#define DP_CS_DEBUGGED   0x10000000u
#endif

static uint64_t dp_now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}

bool dp_runtime_detect_jit(void) {
#if defined(__APPLE__) && TARGET_OS_IPHONE
    uint32_t flags = 0;
    if (csops(getpid(), DP_CS_OPS_STATUS, &flags, sizeof(flags)) == 0) {
        return (flags & DP_CS_DEBUGGED) != 0;
    }
    return false;
#else
    return false;
#endif
}

void dp_runtime_configure_paths(
    const char *frameworks_dir,
    const char *shared_dir,
    const char *overlay_upper_dir
) {
    if (frameworks_dir) {
        strncpy(g_status.aot_frameworks_dir, frameworks_dir, sizeof(g_status.aot_frameworks_dir) - 1);
        g_status.aot_frameworks_dir[sizeof(g_status.aot_frameworks_dir) - 1] = '\0';
    }
    if (shared_dir) {
        strncpy(g_status.shared_dir, shared_dir, sizeof(g_status.shared_dir) - 1);
        g_status.shared_dir[sizeof(g_status.shared_dir) - 1] = '\0';
    }
    if (overlay_upper_dir) {
        strncpy(g_status.system_overlay_dir, overlay_upper_dir, sizeof(g_status.system_overlay_dir) - 1);
        g_status.system_overlay_dir[sizeof(g_status.system_overlay_dir) - 1] = '\0';
    }
    g_status.jit_available = dp_runtime_detect_jit();
    g_status.active_mode = g_status.aot_bundle_loaded ? DP_EXEC_MODE_AOT_NATIVE : DP_EXEC_MODE_TCI_FALLBACK;
}

bool dp_runtime_probe_aot_dylib(const char *dylib_path) {
    if (!dylib_path || dylib_path[0] == '\0') return false;
    struct stat st;
    if (stat(dylib_path, &st) != 0) return false;

    void *handle = dlopen(dylib_path, RTLD_LAZY | RTLD_LOCAL);
    if (!handle) return false;

    /* Look for optional clean-room DroidPod AOT entrypoint */
    void *entry = dlsym(handle, "droidpod_aot_register");
    g_status.aot_bundle_loaded = true;
    g_status.active_mode = DP_EXEC_MODE_AOT_NATIVE;
    return entry != NULL || handle != NULL;
}

void dp_runtime_push_touch(int32_t phase, float norm_x, float norm_y) {
    uint32_t next_head = (g_touch_head + 1) % DP_TOUCH_RING_CAP;
    if (next_head == g_touch_tail) {
        g_touch_tail = (g_touch_tail + 1) % DP_TOUCH_RING_CAP;
    }
    g_touch_ring[g_touch_head].phase = phase;
    g_touch_ring[g_touch_head].norm_x = norm_x;
    g_touch_ring[g_touch_head].norm_y = norm_y;
    g_touch_ring[g_touch_head].timestamp_ns = dp_now_ns();
    g_touch_head = next_head;
    g_status.touch_events_queued++;
}

int dp_runtime_drain_touches(dp_touch_event_t *out_events, int max_events) {
    if (!out_events || max_events <= 0) return 0;
    int count = 0;
    while (g_touch_tail != g_touch_head && count < max_events) {
        out_events[count++] = g_touch_ring[g_touch_tail];
        g_touch_tail = (g_touch_tail + 1) % DP_TOUCH_RING_CAP;
    }
    return count;
}

static bool redirect_guest_path(const char *guest_path, char *out_path, size_t out_cap) {
    if (!guest_path || !out_path || out_cap == 0) return false;
    if (strncmp(guest_path, "/sdcard/iOS-Shared/", 19) == 0 && g_status.shared_dir[0] != '\0') {
        snprintf(out_path, out_cap, "%s/%s", g_status.shared_dir, guest_path + 19);
        return true;
    }
    if (strncmp(guest_path, "/mnt/shared/", 12) == 0 && g_status.shared_dir[0] != '\0') {
        snprintf(out_path, out_cap, "%s/%s", g_status.shared_dir, guest_path + 12);
        return true;
    }
    if (strncmp(guest_path, "/system/", 8) == 0 && g_status.system_overlay_dir[0] != '\0') {
        snprintf(out_path, out_cap, "%s/%s", g_status.system_overlay_dir, guest_path + 1);
        return true;
    }
    snprintf(out_path, out_cap, "%s", guest_path);
    return true;
}

int64_t dp_runtime_shim_syscall(int64_t nr, int64_t arg0, int64_t arg1, int64_t arg2) {
    g_status.syscalls_dispatched++;
    switch (nr) {
        case DP_LNX_NR_GETUID:
        case DP_LNX_NR_GETEUID:
            return 0; /* Container root identity */
        case DP_LNX_NR_GETPID:
            return (int64_t)getpid();
        case DP_LNX_NR_CLOCK_GETTIME: {
            if (arg1 == 0) return -EFAULT;
            struct timespec *ts = (struct timespec *)(uintptr_t)arg1;
            clockid_t cid = (arg0 == 1) ? CLOCK_MONOTONIC : CLOCK_REALTIME;
            return (clock_gettime(cid, ts) == 0) ? 0 : -errno;
        }
        case DP_LNX_NR_OPENAT: {
            const char *path = (const char *)(uintptr_t)arg1;
            if (!path) return -EINVAL;
            char host_path[1024];
            if (!redirect_guest_path(path, host_path, sizeof(host_path))) return -ENOENT;
            int fd = open(host_path, (int)arg2, 0644);
            return fd >= 0 ? fd : -errno;
        }
        case DP_LNX_NR_CLOSE:
            return (close((int)arg0) == 0) ? 0 : -errno;
        case DP_LNX_NR_READ: {
            ssize_t n = read((int)arg0, (void *)(uintptr_t)arg1, (size_t)arg2);
            return n >= 0 ? (int64_t)n : -errno;
        }
        case DP_LNX_NR_WRITE: {
            ssize_t n = write((int)arg0, (const void *)(uintptr_t)arg1, (size_t)arg2);
            return n >= 0 ? (int64_t)n : -errno;
        }
        default:
            return -ENOSYS;
    }
}

void dp_runtime_get_status(dp_runtime_status_t *out_status) {
    if (!out_status) return;
    g_status.jit_available = dp_runtime_detect_jit();
    *out_status = g_status;
}
