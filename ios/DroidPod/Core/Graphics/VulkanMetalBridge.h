#ifndef VULKAN_METAL_BRIDGE_H
#define VULKAN_METAL_BRIDGE_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    DP_GFX_BACKEND_NONE = 0,
    DP_GFX_BACKEND_METAL_DIRECT = 1,
    DP_GFX_BACKEND_MOLTENVK = 2
} dp_gfx_backend_t;

typedef struct {
    dp_gfx_backend_t backend;
    bool initialized;
    bool supports_120hz;
    uint32_t target_hz;
    uint32_t drawable_width;
    uint32_t drawable_height;
    uint64_t presented_frames;
    char device_name[128];
    char api_version[64];
} dp_gfx_status_t;

typedef struct dp_vulkan_ctx dp_vulkan_ctx_t;

dp_vulkan_ctx_t *dp_vulkan_create(void *ca_metal_layer, uint32_t width, uint32_t height, uint32_t target_hz);
void dp_vulkan_destroy(dp_vulkan_ctx_t *ctx);
void dp_vulkan_resize(dp_vulkan_ctx_t *ctx, uint32_t width, uint32_t height);
void dp_vulkan_set_target_hz(dp_vulkan_ctx_t *ctx, uint32_t target_hz);
bool dp_vulkan_upload_rgba_frame(dp_vulkan_ctx_t *ctx, const uint8_t *rgba, uint32_t src_w, uint32_t src_h);
bool dp_vulkan_present_frame(dp_vulkan_ctx_t *ctx, float clear_r, float clear_g, float clear_b);
void dp_vulkan_get_status(dp_vulkan_ctx_t *ctx, dp_gfx_status_t *out_status);

#ifdef __cplusplus
}
#endif

#endif /* VULKAN_METAL_BRIDGE_H */
