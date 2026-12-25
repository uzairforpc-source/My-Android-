#import "VulkanMetalBridge.h"
#import <Foundation/Foundation.h>
#import <QuartzCore/CAMetalLayer.h>
#import <Metal/Metal.h>
#import <UIKit/UIKit.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

#if defined(DROIDPOD_USE_MOLTENVK) && __has_include(<vulkan/vulkan.h>) && __has_include(<vulkan/vulkan_metal.h>)
#define DP_HAVE_MOLTENVK 1
#include <vulkan/vulkan.h>
#include <vulkan/vulkan_metal.h>
#else
#define DP_HAVE_MOLTENVK 0
#endif

struct dp_vulkan_ctx {
    __unsafe_unretained CAMetalLayer *metal_layer;
    id<MTLDevice> mtl_device;
    id<MTLCommandQueue> mtl_queue;
    id<MTLTexture> frame_texture;
    uint32_t frame_w;
    uint32_t frame_h;
    bool has_uploaded_frame;

    uint32_t width;
    uint32_t height;
    uint32_t target_hz;
    uint64_t presented_frames;
    dp_gfx_backend_t backend;
    bool initialized;
    char device_name[128];
    char api_version[64];

#if DP_HAVE_MOLTENVK
    VkInstance vk_instance;
    VkSurfaceKHR vk_surface;
    VkPhysicalDevice vk_physical_device;
    VkDevice vk_device;
    VkQueue vk_queue;
    uint32_t vk_queue_family;
    VkSwapchainKHR vk_swapchain;
    VkExtent2D vk_extent;
    VkFormat vk_format;
    VkImage *vk_images;
    uint32_t vk_image_count;
    VkCommandPool vk_cmd_pool;
    VkCommandBuffer vk_cmd_buffer;
    VkSemaphore vk_img_available;
    VkSemaphore vk_render_done;
    VkFence vk_fence;
#endif
};

#if DP_HAVE_MOLTENVK
static void dp_vk_destroy_swapchain(dp_vulkan_ctx_t *ctx) {
    if (!ctx || ctx->vk_device == VK_NULL_HANDLE) return;
    vkDeviceWaitIdle(ctx->vk_device);
    if (ctx->vk_images) {
        free(ctx->vk_images);
        ctx->vk_images = NULL;
    }
    ctx->vk_image_count = 0;
    if (ctx->vk_swapchain != VK_NULL_HANDLE) {
        vkDestroySwapchainKHR(ctx->vk_device, ctx->vk_swapchain, NULL);
        ctx->vk_swapchain = VK_NULL_HANDLE;
    }
}

static bool dp_vk_create_swapchain(dp_vulkan_ctx_t *ctx, uint32_t width, uint32_t height) {
    VkSurfaceCapabilitiesKHR caps;
    if (vkGetPhysicalDeviceSurfaceCapabilitiesKHR(ctx->vk_physical_device, ctx->vk_surface, &caps) != VK_SUCCESS) {
        return false;
    }

    uint32_t fmt_count = 0;
    vkGetPhysicalDeviceSurfaceFormatsKHR(ctx->vk_physical_device, ctx->vk_surface, &fmt_count, NULL);
    VkSurfaceFormatKHR chosen = { VK_FORMAT_B8G8R8A8_UNORM, VK_COLOR_SPACE_SRGB_NONLINEAR_KHR };
    if (fmt_count > 0) {
        VkSurfaceFormatKHR *fmts = (VkSurfaceFormatKHR *)calloc(fmt_count, sizeof(VkSurfaceFormatKHR));
        vkGetPhysicalDeviceSurfaceFormatsKHR(ctx->vk_physical_device, ctx->vk_surface, &fmt_count, fmts);
        chosen = fmts[0];
        for (uint32_t i = 0; i < fmt_count; i++) {
            if (fmts[i].format == VK_FORMAT_B8G8R8A8_UNORM) {
                chosen = fmts[i];
                break;
            }
        }
        free(fmts);
    }

    VkExtent2D extent = { width > 0 ? width : 1, height > 0 ? height : 1 };
    if (caps.currentExtent.width != UINT32_MAX && caps.currentExtent.width > 0) {
        extent = caps.currentExtent;
    } else {
        if (extent.width < caps.minImageExtent.width) extent.width = caps.minImageExtent.width;
        if (extent.width > caps.maxImageExtent.width) extent.width = caps.maxImageExtent.width;
        if (extent.height < caps.minImageExtent.height) extent.height = caps.minImageExtent.height;
        if (extent.height > caps.maxImageExtent.height) extent.height = caps.maxImageExtent.height;
    }

    uint32_t image_count = caps.minImageCount + 1;
    if (caps.maxImageCount > 0 && image_count > caps.maxImageCount) {
        image_count = caps.maxImageCount;
    }

    VkSwapchainCreateInfoKHR sc_info = {};
    sc_info.sType = VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR;
    sc_info.surface = ctx->vk_surface;
    sc_info.minImageCount = image_count;
    sc_info.imageFormat = chosen.format;
    sc_info.imageColorSpace = chosen.colorSpace;
    sc_info.imageExtent = extent;
    sc_info.imageArrayLayers = 1;
    sc_info.imageUsage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT;
    sc_info.imageSharingMode = VK_SHARING_MODE_EXCLUSIVE;
    sc_info.preTransform = caps.currentTransform;
    sc_info.compositeAlpha = VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR;
    sc_info.presentMode = VK_PRESENT_MODE_FIFO_KHR;
    sc_info.clipped = VK_TRUE;

    if (vkCreateSwapchainKHR(ctx->vk_device, &sc_info, NULL, &ctx->vk_swapchain) != VK_SUCCESS) {
        return false;
    }

    ctx->vk_extent = extent;
    ctx->vk_format = chosen.format;
    vkGetSwapchainImagesKHR(ctx->vk_device, ctx->vk_swapchain, &ctx->vk_image_count, NULL);
    if (ctx->vk_image_count > 0) {
        ctx->vk_images = (VkImage *)calloc(ctx->vk_image_count, sizeof(VkImage));
        vkGetSwapchainImagesKHR(ctx->vk_device, ctx->vk_swapchain, &ctx->vk_image_count, ctx->vk_images);
    }
    return ctx->vk_image_count > 0;
}

static bool dp_vk_init(dp_vulkan_ctx_t *ctx) {
    const char *inst_exts[] = {
        VK_KHR_SURFACE_EXTENSION_NAME,
        VK_EXT_METAL_SURFACE_EXTENSION_NAME
    };

    VkApplicationInfo app_info = {};
    app_info.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO;
    app_info.pApplicationName = "DroidPod";
    app_info.applicationVersion = VK_MAKE_VERSION(1, 2, 0);
    app_info.pEngineName = "DroidPod-MoltenVK";
    app_info.engineVersion = VK_MAKE_VERSION(1, 2, 0);
    app_info.apiVersion = VK_API_VERSION_1_2;

    VkInstanceCreateInfo ci = {};
    ci.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
    ci.pApplicationInfo = &app_info;
    ci.enabledExtensionCount = 2;
    ci.ppEnabledExtensionNames = inst_exts;

    if (vkCreateInstance(&ci, NULL, &ctx->vk_instance) != VK_SUCCESS) {
        return false;
    }

    VkMetalSurfaceCreateInfoEXT surf_info = {};
    surf_info.sType = VK_STRUCTURE_TYPE_METAL_SURFACE_CREATE_INFO_EXT;
    surf_info.pLayer = ctx->metal_layer;

    if (vkCreateMetalSurfaceEXT(ctx->vk_instance, &surf_info, NULL, &ctx->vk_surface) != VK_SUCCESS) {
        return false;
    }

    uint32_t gpu_count = 0;
    vkEnumeratePhysicalDevices(ctx->vk_instance, &gpu_count, NULL);
    if (gpu_count == 0) return false;
    VkPhysicalDevice *gpus = (VkPhysicalDevice *)calloc(gpu_count, sizeof(VkPhysicalDevice));
    vkEnumeratePhysicalDevices(ctx->vk_instance, &gpu_count, gpus);
    ctx->vk_physical_device = gpus[0];
    free(gpus);

    VkPhysicalDeviceProperties props;
    vkGetPhysicalDeviceProperties(ctx->vk_physical_device, &props);
    snprintf(ctx->device_name, sizeof(ctx->device_name), "%s (MoltenVK)", props.deviceName);
    snprintf(ctx->api_version, sizeof(ctx->api_version), "Vulkan %u.%u.%u",
             VK_VERSION_MAJOR(props.apiVersion),
             VK_VERSION_MINOR(props.apiVersion),
             VK_VERSION_PATCH(props.apiVersion));

    uint32_t qf_count = 0;
    vkGetPhysicalDeviceQueueFamilyProperties(ctx->vk_physical_device, &qf_count, NULL);
    VkQueueFamilyProperties *qfs = (VkQueueFamilyProperties *)calloc(qf_count, sizeof(VkQueueFamilyProperties));
    vkGetPhysicalDeviceQueueFamilyProperties(ctx->vk_physical_device, &qf_count, qfs);
    uint32_t chosen_qf = 0;
    bool found_qf = false;
    for (uint32_t i = 0; i < qf_count; i++) {
        VkBool32 can_present = VK_FALSE;
        vkGetPhysicalDeviceSurfaceSupportKHR(ctx->vk_physical_device, i, ctx->vk_surface, &can_present);
        if ((qfs[i].queueFlags & VK_QUEUE_GRAPHICS_BIT) && can_present) {
            chosen_qf = i;
            found_qf = true;
            break;
        }
    }
    free(qfs);
    if (!found_qf) return false;
    ctx->vk_queue_family = chosen_qf;

    float priority = 1.0f;
    VkDeviceQueueCreateInfo qci = {};
    qci.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO;
    qci.queueFamilyIndex = chosen_qf;
    qci.queueCount = 1;
    qci.pQueuePriorities = &priority;

    const char *dev_exts[] = { VK_KHR_SWAPCHAIN_EXTENSION_NAME };
    VkDeviceCreateInfo dci = {};
    dci.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO;
    dci.queueCreateInfoCount = 1;
    dci.pQueueCreateInfos = &qci;
    dci.enabledExtensionCount = 1;
    dci.ppEnabledExtensionNames = dev_exts;

    if (vkCreateDevice(ctx->vk_physical_device, &dci, NULL, &ctx->vk_device) != VK_SUCCESS) {
        return false;
    }
    vkGetDeviceQueue(ctx->vk_device, chosen_qf, 0, &ctx->vk_queue);

    VkCommandPoolCreateInfo cpci = {};
    cpci.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
    cpci.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
    cpci.queueFamilyIndex = chosen_qf;
    if (vkCreateCommandPool(ctx->vk_device, &cpci, NULL, &ctx->vk_cmd_pool) != VK_SUCCESS) {
        return false;
    }

    VkCommandBufferAllocateInfo cbai = {};
    cbai.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
    cbai.commandPool = ctx->vk_cmd_pool;
    cbai.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
    cbai.commandBufferCount = 1;
    if (vkAllocateCommandBuffers(ctx->vk_device, &cbai, &ctx->vk_cmd_buffer) != VK_SUCCESS) {
        return false;
    }

    VkSemaphoreCreateInfo sci = {};
    sci.sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO;
    vkCreateSemaphore(ctx->vk_device, &sci, NULL, &ctx->vk_img_available);
    vkCreateSemaphore(ctx->vk_device, &sci, NULL, &ctx->vk_render_done);

    VkFenceCreateInfo fci = {};
    fci.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO;
    fci.flags = VK_FENCE_CREATE_SIGNALED_BIT;
    vkCreateFence(ctx->vk_device, &fci, NULL, &ctx->vk_fence);

    if (!dp_vk_create_swapchain(ctx, ctx->width, ctx->height)) {
        return false;
    }

    ctx->backend = DP_GFX_BACKEND_MOLTENVK;
    ctx->initialized = true;
    return true;
}
#endif

dp_vulkan_ctx_t *dp_vulkan_create(void *ca_metal_layer, uint32_t width, uint32_t height, uint32_t target_hz) {
    if (!ca_metal_layer) return NULL;
    dp_vulkan_ctx_t *ctx = (dp_vulkan_ctx_t *)calloc(1, sizeof(dp_vulkan_ctx_t));
    if (!ctx) return NULL;

    ctx->metal_layer = (__bridge CAMetalLayer *)ca_metal_layer;
    ctx->width = width > 0 ? width : 1;
    ctx->height = height > 0 ? height : 1;
    ctx->target_hz = (target_hz == 120) ? 120 : 60;

    ctx->mtl_device = MTLCreateSystemDefaultDevice();
    if (ctx->mtl_device) {
        ctx->metal_layer.device = ctx->mtl_device;
        ctx->metal_layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
        ctx->metal_layer.framebufferOnly = NO;
        ctx->metal_layer.drawableSize = CGSizeMake(ctx->width, ctx->height);
        ctx->mtl_queue = [ctx->mtl_device newCommandQueue];
        const char *devName = [[ctx->mtl_device name] UTF8String];
        snprintf(ctx->device_name, sizeof(ctx->device_name), "%s", devName ? devName : "Apple GPU");
        snprintf(ctx->api_version, sizeof(ctx->api_version), "Metal Direct");
        ctx->backend = DP_GFX_BACKEND_METAL_DIRECT;
        ctx->initialized = true;
    }

#if DP_HAVE_MOLTENVK
    if (!dp_vk_init(ctx)) {
        // Stay gracefully on Metal direct if swapchain/Vulkan initialization fails
        if (ctx->mtl_device) {
            ctx->backend = DP_GFX_BACKEND_METAL_DIRECT;
            ctx->initialized = true;
        }
    }
#endif

    return ctx;
}

void dp_vulkan_destroy(dp_vulkan_ctx_t *ctx) {
    if (!ctx) return;
#if DP_HAVE_MOLTENVK
    if (ctx->vk_device != VK_NULL_HANDLE) {
        dp_vk_destroy_swapchain(ctx);
        if (ctx->vk_fence != VK_NULL_HANDLE) vkDestroyFence(ctx->vk_device, ctx->vk_fence, NULL);
        if (ctx->vk_img_available != VK_NULL_HANDLE) vkDestroySemaphore(ctx->vk_device, ctx->vk_img_available, NULL);
        if (ctx->vk_render_done != VK_NULL_HANDLE) vkDestroySemaphore(ctx->vk_device, ctx->vk_render_done, NULL);
        if (ctx->vk_cmd_pool != VK_NULL_HANDLE) vkDestroyCommandPool(ctx->vk_device, ctx->vk_cmd_pool, NULL);
        vkDestroyDevice(ctx->vk_device, NULL);
    }
    if (ctx->vk_surface != VK_NULL_HANDLE && ctx->vk_instance != VK_NULL_HANDLE) {
        vkDestroySurfaceKHR(ctx->vk_instance, ctx->vk_surface, NULL);
    }
    if (ctx->vk_instance != VK_NULL_HANDLE) {
        vkDestroyInstance(ctx->vk_instance, NULL);
    }
#endif
    ctx->frame_texture = nil;
    ctx->mtl_queue = nil;
    ctx->mtl_device = nil;
    free(ctx);
}

void dp_vulkan_resize(dp_vulkan_ctx_t *ctx, uint32_t width, uint32_t height) {
    if (!ctx || width == 0 || height == 0) return;
    if (ctx->width == width && ctx->height == height) return;
    ctx->width = width;
    ctx->height = height;
    ctx->metal_layer.drawableSize = CGSizeMake(width, height);
#if DP_HAVE_MOLTENVK
    if (ctx->backend == DP_GFX_BACKEND_MOLTENVK && ctx->vk_device != VK_NULL_HANDLE) {
        dp_vk_destroy_swapchain(ctx);
        dp_vk_create_swapchain(ctx, width, height);
    }
#endif
}

void dp_vulkan_set_target_hz(dp_vulkan_ctx_t *ctx, uint32_t target_hz) {
    if (!ctx) return;
    ctx->target_hz = (target_hz == 120) ? 120 : 60;
}

bool dp_vulkan_upload_rgba_frame(dp_vulkan_ctx_t *ctx, const uint8_t *rgba, uint32_t src_w, uint32_t src_h) {
    if (!ctx || !rgba || src_w == 0 || src_h == 0 || !ctx->mtl_device) return false;
    if (!ctx->frame_texture || ctx->frame_w != src_w || ctx->frame_h != src_h) {
        MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                        width:src_w
                                                                                       height:src_h
                                                                                    mipmapped:NO];
        desc.usage = MTLTextureUsageShaderRead;
        ctx->frame_texture = [ctx->mtl_device newTextureWithDescriptor:desc];
        ctx->frame_w = src_w;
        ctx->frame_h = src_h;
    }
    if (!ctx->frame_texture) return false;
    MTLRegion region = MTLRegionMake2D(0, 0, src_w, src_h);
    [ctx->frame_texture replaceRegion:region mipmapLevel:0 withBytes:rgba bytesPerRow:src_w * 4];
    ctx->has_uploaded_frame = true;
    return true;
}

bool dp_vulkan_present_frame(dp_vulkan_ctx_t *ctx, float clear_r, float clear_g, float clear_b) {
    if (!ctx || !ctx->initialized) return false;

#if DP_HAVE_MOLTENVK
    if (ctx->backend == DP_GFX_BACKEND_MOLTENVK && ctx->vk_swapchain != VK_NULL_HANDLE) {
        vkWaitForFences(ctx->vk_device, 1, &ctx->vk_fence, VK_TRUE, UINT64_MAX);
        uint32_t img_idx = 0;
        VkResult acq = vkAcquireNextImageKHR(ctx->vk_device, ctx->vk_swapchain, UINT64_MAX,
                                             ctx->vk_img_available, VK_NULL_HANDLE, &img_idx);
        if (acq == VK_ERROR_OUT_OF_DATE_KHR) {
            dp_vk_destroy_swapchain(ctx);
            dp_vk_create_swapchain(ctx, ctx->width, ctx->height);
            return false;
        }
        if (acq != VK_SUCCESS && acq != VK_SUBOPTIMAL_KHR) return false;

        vkResetFences(ctx->vk_device, 1, &ctx->vk_fence);
        vkResetCommandBuffer(ctx->vk_cmd_buffer, 0);

        VkCommandBufferBeginInfo bi = {};
        bi.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
        vkBeginCommandBuffer(ctx->vk_cmd_buffer, &bi);

        VkImage image = ctx->vk_images[img_idx];
        VkImageMemoryBarrier to_dst = {};
        to_dst.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
        to_dst.oldLayout = VK_IMAGE_LAYOUT_UNDEFINED;
        to_dst.newLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
        to_dst.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        to_dst.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        to_dst.image = image;
        to_dst.subresourceRange = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 };
        to_dst.dstAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
        vkCmdPipelineBarrier(ctx->vk_cmd_buffer, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
                             VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 1, &to_dst);

        VkClearColorValue cc = { { clear_r, clear_g, clear_b, 1.0f } };
        VkImageSubresourceRange range = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 };
        vkCmdClearColorImage(ctx->vk_cmd_buffer, image, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &cc, 1, &range);

        VkImageMemoryBarrier to_present = {};
        to_present.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
        to_present.oldLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
        to_present.newLayout = VK_IMAGE_LAYOUT_PRESENT_SRC_KHR;
        to_present.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        to_present.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        to_present.image = image;
        to_present.subresourceRange = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 };
        to_present.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
        vkCmdPipelineBarrier(ctx->vk_cmd_buffer, VK_PIPELINE_STAGE_TRANSFER_BIT,
                             VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0, 0, NULL, 0, NULL, 1, &to_present);

        vkEndCommandBuffer(ctx->vk_cmd_buffer);

        VkPipelineStageFlags wait_stage = VK_PIPELINE_STAGE_TRANSFER_BIT;
        VkSubmitInfo si = {};
        si.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
        si.waitSemaphoreCount = 1;
        si.pWaitSemaphores = &ctx->vk_img_available;
        si.pWaitDstStageMask = &wait_stage;
        si.commandBufferCount = 1;
        si.pCommandBuffers = &ctx->vk_cmd_buffer;
        si.signalSemaphoreCount = 1;
        si.pSignalSemaphores = &ctx->vk_render_done;
        if (vkQueueSubmit(ctx->vk_queue, 1, &si, ctx->vk_fence) != VK_SUCCESS) {
            return false;
        }

        VkPresentInfoKHR pi = {};
        pi.sType = VK_STRUCTURE_TYPE_PRESENT_INFO_KHR;
        pi.waitSemaphoreCount = 1;
        pi.pWaitSemaphores = &ctx->vk_render_done;
        pi.swapchainCount = 1;
        pi.pSwapchains = &ctx->vk_swapchain;
        pi.pImageIndices = &img_idx;
        VkResult pres = vkQueuePresentKHR(ctx->vk_queue, &pi);
        if (pres == VK_ERROR_OUT_OF_DATE_KHR) {
            dp_vk_destroy_swapchain(ctx);
            dp_vk_create_swapchain(ctx, ctx->width, ctx->height);
        }
        ctx->presented_frames++;
        return true;
    }
#endif

    if (!ctx->mtl_queue) return false;
    @autoreleasepool {
        id<CAMetalDrawable> drawable = [ctx->metal_layer nextDrawable];
        if (!drawable) return false;
        id<MTLCommandBuffer> cmd = [ctx->mtl_queue commandBuffer];
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = drawable.texture;
        pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        pass.colorAttachments[0].clearColor = MTLClearColorMake(clear_r, clear_g, clear_b, 1.0);
        id<MTLRenderCommandEncoder> enc = [cmd renderCommandEncoderWithDescriptor:pass];
        [enc endEncoding];
        [cmd presentDrawable:drawable];
        [cmd commit];
        ctx->presented_frames++;
        return true;
    }
}

void dp_vulkan_get_status(dp_vulkan_ctx_t *ctx, dp_gfx_status_t *out_status) {
    if (!out_status) return;
    memset(out_status, 0, sizeof(dp_gfx_status_t));
    if (!ctx) return;

    NSInteger maxHz = [UIScreen mainScreen].maximumFramesPerSecond;
    out_status->backend = ctx->backend;
    out_status->initialized = ctx->initialized;
    out_status->supports_120hz = (maxHz >= 120);
    out_status->target_hz = ctx->target_hz;
    out_status->drawable_width = ctx->width;
    out_status->drawable_height = ctx->height;
    out_status->presented_frames = ctx->presented_frames;
    strncpy(out_status->device_name, ctx->device_name, sizeof(out_status->device_name) - 1);
    strncpy(out_status->api_version, ctx->api_version, sizeof(out_status->api_version) - 1);
}
