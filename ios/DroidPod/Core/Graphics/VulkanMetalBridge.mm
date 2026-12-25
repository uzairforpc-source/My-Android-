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

@interface DPVulkanCtx : NSObject {
@public
    __weak CAMetalLayer *metalLayer;
    id<MTLDevice> mtlDevice;
    id<MTLCommandQueue> mtlQueue;
    id<MTLTexture> frameTexture;
    uint32_t frameW;
    uint32_t frameH;
    bool hasUploadedFrame;

    uint32_t width;
    uint32_t height;
    uint32_t targetHz;
    uint64_t presentedFrames;
    dp_gfx_backend_t backend;
    bool initialized;
    char deviceName[128];
    char apiVersion[64];

#if DP_HAVE_MOLTENVK
    VkInstance vkInstance;
    VkSurfaceKHR vkSurface;
    VkPhysicalDevice vkPhysicalDevice;
    VkDevice vkDevice;
    VkQueue vkQueue;
    uint32_t vkQueueFamily;
    VkSwapchainKHR vkSwapchain;
    VkExtent2D vkExtent;
    VkFormat vkFormat;
    VkImage *vkImages;
    uint32_t vkImageCount;
    VkCommandPool vkCmdPool;
    VkCommandBuffer vkCmdBuffer;
    VkSemaphore vkImgAvailable;
    VkSemaphore vkRenderDone;
    VkFence vkFence;
#endif
}
@end

@implementation DPVulkanCtx
@end

static inline DPVulkanCtx *dp_unwrap(dp_vulkan_ctx_t *ctx) {
    return ctx ? (__bridge DPVulkanCtx *)(void *)ctx : nil;
}

#if DP_HAVE_MOLTENVK
static void dp_vk_destroy_swapchain(DPVulkanCtx *obj) {
    if (!obj || obj->vkDevice == VK_NULL_HANDLE) return;
    vkDeviceWaitIdle(obj->vkDevice);
    if (obj->vkImages) {
        free(obj->vkImages);
        obj->vkImages = NULL;
    }
    obj->vkImageCount = 0;
    if (obj->vkSwapchain != VK_NULL_HANDLE) {
        vkDestroySwapchainKHR(obj->vkDevice, obj->vkSwapchain, NULL);
        obj->vkSwapchain = VK_NULL_HANDLE;
    }
}

static bool dp_vk_create_swapchain(DPVulkanCtx *obj, uint32_t width, uint32_t height) {
    VkSurfaceCapabilitiesKHR caps;
    if (vkGetPhysicalDeviceSurfaceCapabilitiesKHR(obj->vkPhysicalDevice, obj->vkSurface, &caps) != VK_SUCCESS) {
        return false;
    }

    uint32_t fmtCount = 0;
    vkGetPhysicalDeviceSurfaceFormatsKHR(obj->vkPhysicalDevice, obj->vkSurface, &fmtCount, NULL);
    VkSurfaceFormatKHR chosen = { VK_FORMAT_B8G8R8A8_UNORM, VK_COLOR_SPACE_SRGB_NONLINEAR_KHR };
    if (fmtCount > 0) {
        VkSurfaceFormatKHR *fmts = (VkSurfaceFormatKHR *)calloc(fmtCount, sizeof(VkSurfaceFormatKHR));
        vkGetPhysicalDeviceSurfaceFormatsKHR(obj->vkPhysicalDevice, obj->vkSurface, &fmtCount, fmts);
        chosen = fmts[0];
        for (uint32_t i = 0; i < fmtCount; i++) {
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

    uint32_t imageCount = caps.minImageCount + 1;
    if (caps.maxImageCount > 0 && imageCount > caps.maxImageCount) {
        imageCount = caps.maxImageCount;
    }

    VkSwapchainCreateInfoKHR scInfo = {};
    scInfo.sType = VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR;
    scInfo.surface = obj->vkSurface;
    scInfo.minImageCount = imageCount;
    scInfo.imageFormat = chosen.format;
    scInfo.imageColorSpace = chosen.colorSpace;
    scInfo.imageExtent = extent;
    scInfo.imageArrayLayers = 1;
    scInfo.imageUsage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT;
    scInfo.imageSharingMode = VK_SHARING_MODE_EXCLUSIVE;
    scInfo.preTransform = caps.currentTransform;
    scInfo.compositeAlpha = VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR;
    scInfo.presentMode = VK_PRESENT_MODE_FIFO_KHR;
    scInfo.clipped = VK_TRUE;

    if (vkCreateSwapchainKHR(obj->vkDevice, &scInfo, NULL, &obj->vkSwapchain) != VK_SUCCESS) {
        return false;
    }

    obj->vkExtent = extent;
    obj->vkFormat = chosen.format;
    vkGetSwapchainImagesKHR(obj->vkDevice, obj->vkSwapchain, &obj->vkImageCount, NULL);
    if (obj->vkImageCount > 0) {
        obj->vkImages = (VkImage *)calloc(obj->vkImageCount, sizeof(VkImage));
        vkGetSwapchainImagesKHR(obj->vkDevice, obj->vkSwapchain, &obj->vkImageCount, obj->vkImages);
    }
    return obj->vkImageCount > 0;
}

static bool dp_vk_init(DPVulkanCtx *obj) {
    CAMetalLayer *layer = obj->metalLayer;
    if (!layer) return false;

    const char *instExts[] = {
        VK_KHR_SURFACE_EXTENSION_NAME,
        VK_EXT_METAL_SURFACE_EXTENSION_NAME
    };

    VkApplicationInfo appInfo = {};
    appInfo.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO;
    appInfo.pApplicationName = "DroidPod";
    appInfo.applicationVersion = VK_MAKE_VERSION(1, 2, 0);
    appInfo.pEngineName = "DroidPod-MoltenVK";
    appInfo.engineVersion = VK_MAKE_VERSION(1, 2, 0);
    appInfo.apiVersion = VK_API_VERSION_1_2;

    VkInstanceCreateInfo ci = {};
    ci.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
    ci.pApplicationInfo = &appInfo;
    ci.enabledExtensionCount = 2;
    ci.ppEnabledExtensionNames = instExts;

    if (vkCreateInstance(&ci, NULL, &obj->vkInstance) != VK_SUCCESS) {
        return false;
    }

    VkMetalSurfaceCreateInfoEXT surfInfo = {};
    surfInfo.sType = VK_STRUCTURE_TYPE_METAL_SURFACE_CREATE_INFO_EXT;
    surfInfo.pLayer = layer;

    if (vkCreateMetalSurfaceEXT(obj->vkInstance, &surfInfo, NULL, &obj->vkSurface) != VK_SUCCESS) {
        return false;
    }

    uint32_t gpuCount = 0;
    vkEnumeratePhysicalDevices(obj->vkInstance, &gpuCount, NULL);
    if (gpuCount == 0) return false;
    VkPhysicalDevice *gpus = (VkPhysicalDevice *)calloc(gpuCount, sizeof(VkPhysicalDevice));
    vkEnumeratePhysicalDevices(obj->vkInstance, &gpuCount, gpus);
    obj->vkPhysicalDevice = gpus[0];
    free(gpus);

    VkPhysicalDeviceProperties props;
    vkGetPhysicalDeviceProperties(obj->vkPhysicalDevice, &props);
    snprintf(obj->deviceName, sizeof(obj->deviceName), "%s (MoltenVK)", props.deviceName);
    snprintf(obj->apiVersion, sizeof(obj->apiVersion), "Vulkan %u.%u.%u",
             VK_VERSION_MAJOR(props.apiVersion),
             VK_VERSION_MINOR(props.apiVersion),
             VK_VERSION_PATCH(props.apiVersion));

    uint32_t qfCount = 0;
    vkGetPhysicalDeviceQueueFamilyProperties(obj->vkPhysicalDevice, &qfCount, NULL);
    VkQueueFamilyProperties *qfs = (VkQueueFamilyProperties *)calloc(qfCount, sizeof(VkQueueFamilyProperties));
    vkGetPhysicalDeviceQueueFamilyProperties(obj->vkPhysicalDevice, &qfCount, qfs);
    uint32_t chosenQf = 0;
    bool foundQf = false;
    for (uint32_t i = 0; i < qfCount; i++) {
        VkBool32 canPresent = VK_FALSE;
        vkGetPhysicalDeviceSurfaceSupportKHR(obj->vkPhysicalDevice, i, obj->vkSurface, &canPresent);
        if ((qfs[i].queueFlags & VK_QUEUE_GRAPHICS_BIT) && canPresent) {
            chosenQf = i;
            foundQf = true;
            break;
        }
    }
    free(qfs);
    if (!foundQf) return false;
    obj->vkQueueFamily = chosenQf;

    float priority = 1.0f;
    VkDeviceQueueCreateInfo qci = {};
    qci.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO;
    qci.queueFamilyIndex = chosenQf;
    qci.queueCount = 1;
    qci.pQueuePriorities = &priority;

    const char *devExts[] = { VK_KHR_SWAPCHAIN_EXTENSION_NAME };
    VkDeviceCreateInfo dci = {};
    dci.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO;
    dci.queueCreateInfoCount = 1;
    dci.pQueueCreateInfos = &qci;
    dci.enabledExtensionCount = 1;
    dci.ppEnabledExtensionNames = devExts;

    if (vkCreateDevice(obj->vkPhysicalDevice, &dci, NULL, &obj->vkDevice) != VK_SUCCESS) {
        return false;
    }
    vkGetDeviceQueue(obj->vkDevice, chosenQf, 0, &obj->vkQueue);

    VkCommandPoolCreateInfo cpci = {};
    cpci.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
    cpci.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
    cpci.queueFamilyIndex = chosenQf;
    if (vkCreateCommandPool(obj->vkDevice, &cpci, NULL, &obj->vkCmdPool) != VK_SUCCESS) {
        return false;
    }

    VkCommandBufferAllocateInfo cbai = {};
    cbai.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
    cbai.commandPool = obj->vkCmdPool;
    cbai.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
    cbai.commandBufferCount = 1;
    if (vkAllocateCommandBuffers(obj->vkDevice, &cbai, &obj->vkCmdBuffer) != VK_SUCCESS) {
        return false;
    }

    VkSemaphoreCreateInfo sci = {};
    sci.sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO;
    vkCreateSemaphore(obj->vkDevice, &sci, NULL, &obj->vkImgAvailable);
    vkCreateSemaphore(obj->vkDevice, &sci, NULL, &obj->vkRenderDone);

    VkFenceCreateInfo fci = {};
    fci.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO;
    fci.flags = VK_FENCE_CREATE_SIGNALED_BIT;
    vkCreateFence(obj->vkDevice, &fci, NULL, &obj->vkFence);

    if (!dp_vk_create_swapchain(obj, obj->width, obj->height)) {
        return false;
    }

    obj->backend = DP_GFX_BACKEND_MOLTENVK;
    obj->initialized = true;
    return true;
}
#endif

dp_vulkan_ctx_t *dp_vulkan_create(void *ca_metal_layer, uint32_t width, uint32_t height, uint32_t target_hz) {
    if (!ca_metal_layer) return NULL;
    DPVulkanCtx *obj = [[DPVulkanCtx alloc] init];
    if (!obj) return NULL;

    CAMetalLayer *layer = (__bridge CAMetalLayer *)ca_metal_layer;
    obj->metalLayer = layer;
    obj->width = width > 0 ? width : 1;
    obj->height = height > 0 ? height : 1;
    obj->targetHz = (target_hz == 120) ? 120 : 60;

    obj->mtlDevice = MTLCreateSystemDefaultDevice();
    if (obj->mtlDevice) {
        layer.device = obj->mtlDevice;
        layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
        layer.framebufferOnly = NO;
        layer.drawableSize = CGSizeMake(obj->width, obj->height);
        obj->mtlQueue = [obj->mtlDevice newCommandQueue];
        const char *devName = [[obj->mtlDevice name] UTF8String];
        snprintf(obj->deviceName, sizeof(obj->deviceName), "%s", devName ? devName : "Apple GPU");
        snprintf(obj->apiVersion, sizeof(obj->apiVersion), "Metal Direct");
        obj->backend = DP_GFX_BACKEND_METAL_DIRECT;
        obj->initialized = true;
    }

#if DP_HAVE_MOLTENVK
    if (!dp_vk_init(obj)) {
        if (obj->mtlDevice) {
            obj->backend = DP_GFX_BACKEND_METAL_DIRECT;
            obj->initialized = true;
        }
    }
#endif

    return (dp_vulkan_ctx_t *)CFBridgingRetain(obj);
}

void dp_vulkan_destroy(dp_vulkan_ctx_t *ctx) {
    if (!ctx) return;
    DPVulkanCtx *obj = CFBridgingRelease((CFTypeRef)ctx);
#if DP_HAVE_MOLTENVK
    if (obj->vkDevice != VK_NULL_HANDLE) {
        dp_vk_destroy_swapchain(obj);
        if (obj->vkFence != VK_NULL_HANDLE) vkDestroyFence(obj->vkDevice, obj->vkFence, NULL);
        if (obj->vkImgAvailable != VK_NULL_HANDLE) vkDestroySemaphore(obj->vkDevice, obj->vkImgAvailable, NULL);
        if (obj->vkRenderDone != VK_NULL_HANDLE) vkDestroySemaphore(obj->vkDevice, obj->vkRenderDone, NULL);
        if (obj->vkCmdPool != VK_NULL_HANDLE) vkDestroyCommandPool(obj->vkDevice, obj->vkCmdPool, NULL);
        vkDestroyDevice(obj->vkDevice, NULL);
    }
    if (obj->vkSurface != VK_NULL_HANDLE && obj->vkInstance != VK_NULL_HANDLE) {
        vkDestroySurfaceKHR(obj->vkInstance, obj->vkSurface, NULL);
    }
    if (obj->vkInstance != VK_NULL_HANDLE) {
        vkDestroyInstance(obj->vkInstance, NULL);
    }
#endif
    obj->frameTexture = nil;
    obj->mtlQueue = nil;
    obj->mtlDevice = nil;
}

void dp_vulkan_resize(dp_vulkan_ctx_t *ctx, uint32_t width, uint32_t height) {
    DPVulkanCtx *obj = dp_unwrap(ctx);
    if (!obj || width == 0 || height == 0) return;
    if (obj->width == width && obj->height == height) return;
    obj->width = width;
    obj->height = height;
    CAMetalLayer *layer = obj->metalLayer;
    if (layer) {
        layer.drawableSize = CGSizeMake(width, height);
    }
#if DP_HAVE_MOLTENVK
    if (obj->backend == DP_GFX_BACKEND_MOLTENVK && obj->vkDevice != VK_NULL_HANDLE) {
        dp_vk_destroy_swapchain(obj);
        dp_vk_create_swapchain(obj, width, height);
    }
#endif
}

void dp_vulkan_set_target_hz(dp_vulkan_ctx_t *ctx, uint32_t target_hz) {
    DPVulkanCtx *obj = dp_unwrap(ctx);
    if (!obj) return;
    obj->targetHz = (target_hz == 120) ? 120 : 60;
}

bool dp_vulkan_upload_rgba_frame(dp_vulkan_ctx_t *ctx, const uint8_t *rgba, uint32_t src_w, uint32_t src_h) {
    DPVulkanCtx *obj = dp_unwrap(ctx);
    if (!obj || !rgba || src_w == 0 || src_h == 0 || !obj->mtlDevice) return false;
    if (!obj->frameTexture || obj->frameW != src_w || obj->frameH != src_h) {
        MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                        width:src_w
                                                                                       height:src_h
                                                                                    mipmapped:NO];
        desc.usage = MTLTextureUsageShaderRead;
        obj->frameTexture = [obj->mtlDevice newTextureWithDescriptor:desc];
        obj->frameW = src_w;
        obj->frameH = src_h;
    }
    if (!obj->frameTexture) return false;
    MTLRegion region = MTLRegionMake2D(0, 0, src_w, src_h);
    [obj->frameTexture replaceRegion:region mipmapLevel:0 withBytes:rgba bytesPerRow:src_w * 4];
    obj->hasUploadedFrame = true;
    return true;
}

bool dp_vulkan_present_frame(dp_vulkan_ctx_t *ctx, float clear_r, float clear_g, float clear_b) {
    DPVulkanCtx *obj = dp_unwrap(ctx);
    if (!obj || !obj->initialized) return false;

#if DP_HAVE_MOLTENVK
    if (obj->backend == DP_GFX_BACKEND_MOLTENVK && obj->vkSwapchain != VK_NULL_HANDLE) {
        vkWaitForFences(obj->vkDevice, 1, &obj->vkFence, VK_TRUE, UINT64_MAX);
        uint32_t imgIdx = 0;
        VkResult acq = vkAcquireNextImageKHR(obj->vkDevice, obj->vkSwapchain, UINT64_MAX,
                                             obj->vkImgAvailable, VK_NULL_HANDLE, &imgIdx);
        if (acq == VK_ERROR_OUT_OF_DATE_KHR) {
            dp_vk_destroy_swapchain(obj);
            dp_vk_create_swapchain(obj, obj->width, obj->height);
            return false;
        }
        if (acq != VK_SUCCESS && acq != VK_SUBOPTIMAL_KHR) return false;

        vkResetFences(obj->vkDevice, 1, &obj->vkFence);
        vkResetCommandBuffer(obj->vkCmdBuffer, 0);

        VkCommandBufferBeginInfo bi = {};
        bi.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
        vkBeginCommandBuffer(obj->vkCmdBuffer, &bi);

        VkImage image = obj->vkImages[imgIdx];
        VkImageMemoryBarrier toDst = {};
        toDst.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
        toDst.oldLayout = VK_IMAGE_LAYOUT_UNDEFINED;
        toDst.newLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
        toDst.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        toDst.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        toDst.image = image;
        toDst.subresourceRange = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 };
        toDst.dstAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
        vkCmdPipelineBarrier(obj->vkCmdBuffer, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
                             VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 1, &toDst);

        VkClearColorValue cc = { { clear_r, clear_g, clear_b, 1.0f } };
        VkImageSubresourceRange range = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 };
        vkCmdClearColorImage(obj->vkCmdBuffer, image, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &cc, 1, &range);

        VkImageMemoryBarrier toPresent = {};
        toPresent.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
        toPresent.oldLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
        toPresent.newLayout = VK_IMAGE_LAYOUT_PRESENT_SRC_KHR;
        toPresent.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        toPresent.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        toPresent.image = image;
        toPresent.subresourceRange = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 };
        toPresent.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
        vkCmdPipelineBarrier(obj->vkCmdBuffer, VK_PIPELINE_STAGE_TRANSFER_BIT,
                             VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0, 0, NULL, 0, NULL, 1, &toPresent);

        vkEndCommandBuffer(obj->vkCmdBuffer);

        VkPipelineStageFlags waitStage = VK_PIPELINE_STAGE_TRANSFER_BIT;
        VkSubmitInfo si = {};
        si.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
        si.waitSemaphoreCount = 1;
        si.pWaitSemaphores = &obj->vkImgAvailable;
        si.pWaitDstStageMask = &waitStage;
        si.commandBufferCount = 1;
        si.pCommandBuffers = &obj->vkCmdBuffer;
        si.signalSemaphoreCount = 1;
        si.pSignalSemaphores = &obj->vkRenderDone;
        if (vkQueueSubmit(obj->vkQueue, 1, &si, obj->vkFence) != VK_SUCCESS) {
            return false;
        }

        VkPresentInfoKHR pi = {};
        pi.sType = VK_STRUCTURE_TYPE_PRESENT_INFO_KHR;
        pi.waitSemaphoreCount = 1;
        pi.pWaitSemaphores = &obj->vkRenderDone;
        pi.swapchainCount = 1;
        pi.pSwapchains = &obj->vkSwapchain;
        pi.pImageIndices = &imgIdx;
        VkResult pres = vkQueuePresentKHR(obj->vkQueue, &pi);
        if (pres == VK_ERROR_OUT_OF_DATE_KHR) {
            dp_vk_destroy_swapchain(obj);
            dp_vk_create_swapchain(obj, obj->width, obj->height);
        }
        obj->presentedFrames++;
        return true;
    }
#endif

    CAMetalLayer *layer = obj->metalLayer;
    if (!obj->mtlQueue || !layer) return false;
    @autoreleasepool {
        id<CAMetalDrawable> drawable = [layer nextDrawable];
        if (!drawable) return false;
        id<MTLCommandBuffer> cmd = [obj->mtlQueue commandBuffer];
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = drawable.texture;
        pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        pass.colorAttachments[0].clearColor = MTLClearColorMake(clear_r, clear_g, clear_b, 1.0);
        id<MTLRenderCommandEncoder> enc = [cmd renderCommandEncoderWithDescriptor:pass];
        [enc endEncoding];
        [cmd presentDrawable:drawable];
        [cmd commit];
        obj->presentedFrames++;
        return true;
    }
}

void dp_vulkan_get_status(dp_vulkan_ctx_t *ctx, dp_gfx_status_t *out_status) {
    if (!out_status) return;
    memset(out_status, 0, sizeof(dp_gfx_status_t));
    DPVulkanCtx *obj = dp_unwrap(ctx);
    if (!obj) return;

    NSInteger maxHz = [UIScreen mainScreen].maximumFramesPerSecond;
    out_status->backend = obj->backend;
    out_status->initialized = obj->initialized;
    out_status->supports_120hz = (maxHz >= 120);
    out_status->target_hz = obj->targetHz;
    out_status->drawable_width = obj->width;
    out_status->drawable_height = obj->height;
    out_status->presented_frames = obj->presentedFrames;
    strncpy(out_status->device_name, obj->deviceName, sizeof(out_status->device_name) - 1);
    strncpy(out_status->api_version, obj->apiVersion, sizeof(out_status->api_version) - 1);
}
