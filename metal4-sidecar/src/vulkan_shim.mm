#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unordered_map>
#include <vector>
#include <string>

#include "amethyst_sidecar_abi.h"
#include "vk_minimal_metal.h"

#define EXPORT __attribute__((visibility("default")))

extern "C" {
PFN_vkVoidFunction VKAPI_CALL vkGetInstanceProcAddr(VkInstance instance, const char *pName);
PFN_vkVoidFunction VKAPI_CALL vkGetDeviceProcAddr(VkDevice device, const char *pName);
VkResult VKAPI_CALL vkCreateInstance(
    const VkInstanceCreateInfo *pCreateInfo,
    const VkAllocationCallbacks *pAllocator,
    VkInstance *pInstance);
}

namespace {

typedef PFN_vkVoidFunction (*PFN_vkGetInstanceProcAddr_t)(VkInstance, const char*);
typedef PFN_vkVoidFunction (*PFN_vkGetDeviceProcAddr_t)(VkDevice, const char*);
typedef VkResult (*PFN_vkCreateInstance_t)(const VkInstanceCreateInfo*, const VkAllocationCallbacks*, VkInstance*);
typedef VkResult (*PFN_vkEnumerateInstanceExtensionProperties_t)(const char*, uint32_t*, VkExtensionProperties*);
typedef VkResult (*PFN_vkEnumerateInstanceLayerProperties_t)(uint32_t*, void*);
typedef VkResult (*PFN_vkEnumerateInstanceVersion_t)(uint32_t*);
typedef VkResult (*PFN_vkEnumerateDeviceExtensionProperties_t)(VkPhysicalDevice, const char*, uint32_t*, VkExtensionProperties*);
typedef VkResult (*PFN_vkCreateDevice_t)(VkPhysicalDevice, const VkDeviceCreateInfo*, const VkAllocationCallbacks*, VkDevice*);
typedef void     (*PFN_vkDestroyDevice_t)(VkDevice, const VkAllocationCallbacks*);
typedef VkResult (*PFN_vkAllocateMemory_t)(VkDevice, const VkMemoryAllocateInfo*, const VkAllocationCallbacks*, VkDeviceMemory*);
typedef void     (*PFN_vkFreeMemory_t)(VkDevice, VkDeviceMemory, const VkAllocationCallbacks*);
typedef VkResult (*PFN_vkCreateBuffer_t)(VkDevice, const VkBufferCreateInfo*, const VkAllocationCallbacks*, VkBuffer*);
typedef void     (*PFN_vkDestroyBuffer_t)(VkDevice, VkBuffer, const VkAllocationCallbacks*);
typedef VkResult (*PFN_vkBindBufferMemory_t)(VkDevice, VkBuffer, VkDeviceMemory, VkDeviceSize);
typedef VkResult (*PFN_vkBindBufferMemory2_t)(VkDevice, uint32_t, const VkBindBufferMemoryInfo*);
typedef VkResult (*PFN_vkCreateImage_t)(VkDevice, const VkImageCreateInfo*, const VkAllocationCallbacks*, VkImage*);
typedef void     (*PFN_vkDestroyImage_t)(VkDevice, VkImage, const VkAllocationCallbacks*);
typedef VkResult (*PFN_vkCreateSemaphore_t)(VkDevice, const VkSemaphoreCreateInfo*, const VkAllocationCallbacks*, VkSemaphore*);
typedef void     (*PFN_vkDestroySemaphore_t)(VkDevice, VkSemaphore, const VkAllocationCallbacks*);
typedef VkResult (*PFN_vkCreateSwapchainKHR_t)(VkDevice, const VkSwapchainCreateInfoKHR*, const VkAllocationCallbacks*, VkSwapchainKHR*);
typedef void     (*PFN_vkDestroySwapchainKHR_t)(VkDevice, VkSwapchainKHR, const VkAllocationCallbacks*);
typedef VkResult (*PFN_vkGetSwapchainImagesKHR_t)(VkDevice, VkSwapchainKHR, uint32_t*, VkImage*);
typedef VkResult (*PFN_vkAcquireNextImageKHR_t)(VkDevice, VkSwapchainKHR, uint64_t, VkSemaphore, void*, uint32_t*);
typedef VkResult (*PFN_vkQueueSubmit_t)(VkQueue, uint32_t, const VkSubmitInfo*, void*);
typedef VkResult (*PFN_vkQueueSubmit2_t)(VkQueue, uint32_t, const VkSubmitInfo2*, void*);
typedef VkResult (*PFN_vkQueuePresentKHR_t)(VkQueue, const VkPresentInfoKHR*);
typedef void     (*PFN_vkExportMetalObjectsEXT_t)(VkDevice, VkExportMetalObjectsInfoEXT*);
typedef VkResult (*PFN_vkMoltenVKConfig_t)(VkInstance, void*, size_t*);

struct MemoryEntry {
    void    *mtl_buffer = nullptr;
    uint64_t size       = 0;
};

struct BufferEntry {
    uint64_t size       = 0;
    uint64_t mem_offset = 0;
    uint64_t vk_memory  = 0;
    void    *mtl_buffer = nullptr;
};

struct ImageEntry {
    void    *mtl_texture  = nullptr;
    uint32_t width        = 0;
    uint32_t height       = 0;
    uint32_t vk_format    = 0;
    uint32_t usage        = 0;
    uint8_t  is_swapchain = 0;
};

struct SemaphoreEntry {
    void *mtl_shared_event = nullptr;
};

struct SwapchainState {
    std::vector<uint64_t> images;
    uint32_t current_index = 0;
    uint32_t width  = 0;
    uint32_t height = 0;
};

struct DeviceDispatch {
    VkDevice device = nullptr;
    PFN_vkGetDeviceProcAddr_t      getDeviceProcAddr = nullptr;
    PFN_vkDestroyDevice_t          destroyDevice = nullptr;
    PFN_vkAllocateMemory_t         allocateMemory = nullptr;
    PFN_vkFreeMemory_t             freeMemory = nullptr;
    PFN_vkCreateBuffer_t           createBuffer = nullptr;
    PFN_vkDestroyBuffer_t          destroyBuffer = nullptr;
    PFN_vkBindBufferMemory_t       bindBufferMemory = nullptr;
    PFN_vkBindBufferMemory2_t      bindBufferMemory2 = nullptr;
    PFN_vkBindBufferMemory2_t      bindBufferMemory2KHR = nullptr;
    PFN_vkCreateImage_t            createImage = nullptr;
    PFN_vkDestroyImage_t           destroyImage = nullptr;
    PFN_vkCreateSemaphore_t        createSemaphore = nullptr;
    PFN_vkDestroySemaphore_t       destroySemaphore = nullptr;
    PFN_vkCreateSwapchainKHR_t     createSwapchainKHR = nullptr;
    PFN_vkDestroySwapchainKHR_t    destroySwapchainKHR = nullptr;
    PFN_vkGetSwapchainImagesKHR_t  getSwapchainImagesKHR = nullptr;
    PFN_vkAcquireNextImageKHR_t    acquireNextImageKHR = nullptr;
    PFN_vkQueueSubmit_t            queueSubmit = nullptr;
    PFN_vkQueueSubmit2_t           queueSubmit2 = nullptr;
    PFN_vkQueueSubmit2_t           queueSubmit2KHR = nullptr;
    PFN_vkQueuePresentKHR_t        queuePresentKHR = nullptr;
    PFN_vkExportMetalObjectsEXT_t  exportMetalObjectsEXT = nullptr;
};

pthread_mutex_t g_mvk_lock = PTHREAD_MUTEX_INITIALIZER;
void *g_mvk_handle = nullptr;
PFN_vkGetInstanceProcAddr_t g_real_vkGetInstanceProcAddr = nullptr;
PFN_vkGetDeviceProcAddr_t   g_real_vkGetDeviceProcAddr   = nullptr;
PFN_vkCreateInstance_t      g_real_vkCreateInstance      = nullptr;
PFN_vkCreateDevice_t        g_real_vkCreateDevice        = nullptr;
PFN_vkEnumerateDeviceExtensionProperties_t g_real_enumDevExt = nullptr;

pthread_mutex_t g_state_lock = PTHREAD_MUTEX_INITIALIZER;
DeviceDispatch g_primary_dev{};
std::unordered_map<uint64_t, MemoryEntry>    g_memories;
std::unordered_map<uint64_t, BufferEntry>    g_buffers;
std::unordered_map<uint64_t, ImageEntry>     g_images;
std::unordered_map<uint64_t, SemaphoreEntry> g_semaphores;
std::unordered_map<uint64_t, SwapchainState> g_swapchains;
uint64_t g_last_color_image = 0;
uint64_t g_active_swapchain = 0;
uint64_t g_latest_sidecar_frame_id = 0;
AmeVkShimStats g_stats{};

id<MTLSharedEvent> g_shim_sync_event = nil;
uint64_t g_shim_sync_counter = 0;

bool ensure_mvk_loaded() {
    pthread_mutex_lock(&g_mvk_lock);
    if (!g_mvk_handle) {
        if (@available(iOS 26.0, *)) {
            g_mvk_handle = dlopen("@rpath/libMoltenVK_142.dylib", RTLD_LOCAL);
        }
        if (!g_mvk_handle) g_mvk_handle = dlopen("@rpath/libMoltenVK.dylib", RTLD_LOCAL);
        if (!g_mvk_handle) {
            NSLog(@"[VulkanShim] Failed to dlopen @rpath/libMoltenVK.dylib: %s", dlerror());
            pthread_mutex_unlock(&g_mvk_lock);
            return false;
        }
        g_real_vkGetInstanceProcAddr = (PFN_vkGetInstanceProcAddr_t)dlsym(g_mvk_handle, "vkGetInstanceProcAddr");
        g_real_vkGetDeviceProcAddr   = (PFN_vkGetDeviceProcAddr_t)dlsym(g_mvk_handle, "vkGetDeviceProcAddr");
        g_real_vkCreateInstance      = (PFN_vkCreateInstance_t)dlsym(g_mvk_handle, "vkCreateInstance");
        g_real_vkCreateDevice        = (PFN_vkCreateDevice_t)dlsym(g_mvk_handle, "vkCreateDevice");
        g_real_enumDevExt            = (PFN_vkEnumerateDeviceExtensionProperties_t)dlsym(g_mvk_handle, "vkEnumerateDeviceExtensionProperties");
        NSLog(@"[VulkanShim] Loaded MoltenVK handle=%p gipa=%p", g_mvk_handle, g_real_vkGetInstanceProcAddr);
    }
    pthread_mutex_unlock(&g_mvk_lock);
    return g_mvk_handle != nullptr && g_real_vkGetInstanceProcAddr != nullptr;
}

bool pnext_has_dedicated_image(const void *pNext) {
    const VkBaseInStructure *cur = (const VkBaseInStructure *)pNext;
    while (cur) {
        if (cur->sType == VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO) {
            const VkMemoryDedicatedAllocateInfo *ded = (const VkMemoryDedicatedAllocateInfo *)cur;
            if (ded->image != VK_NULL_HANDLE) return true;
        }
        cur = cur->pNext;
    }
    return false;
}

bool pnext_has_metal_export(const void *pNext, VkExportMetalObjectTypeFlagBitsEXT bit) {
    const VkBaseInStructure *cur = (const VkBaseInStructure *)pNext;
    while (cur) {
        if (cur->sType == VK_STRUCTURE_TYPE_EXPORT_METAL_OBJECT_CREATE_INFO_EXT) {
            const VkExportMetalObjectCreateInfoEXT *exp = (const VkExportMetalObjectCreateInfoEXT *)cur;
            if (exp->exportObjectType == bit) return true;
        }
        cur = cur->pNext;
    }
    return false;
}

VkResult shim_vkCreateDevice(
    VkPhysicalDevice physicalDevice,
    const VkDeviceCreateInfo *pCreateInfo,
    const VkAllocationCallbacks *pAllocator,
    VkDevice *pDevice)
{
    if (!ensure_mvk_loaded()) return VK_ERROR_INITIALIZATION_FAILED;
    PFN_vkCreateDevice_t real_create = g_real_vkCreateDevice;
    if (!real_create) return VK_ERROR_INITIALIZATION_FAILED;

    bool metalObjectsSupported = false;
    if (g_real_enumDevExt && physicalDevice) {
        uint32_t extCount = 0;
        if (g_real_enumDevExt(physicalDevice, nullptr, &extCount, nullptr) == VK_SUCCESS && extCount > 0) {
            std::vector<VkExtensionProperties> props(extCount);
            if (g_real_enumDevExt(physicalDevice, nullptr, &extCount, props.data()) == VK_SUCCESS) {
                for (const auto &ep : props) {
                    if (strcmp(ep.extensionName, VK_EXT_METAL_OBJECTS_EXTENSION_NAME) == 0) {
                        metalObjectsSupported = true;
                        break;
                    }
                }
            }
        }
    }

    std::vector<const char*> exts;
    bool hasMetalObjects = false;
    if (pCreateInfo && pCreateInfo->ppEnabledExtensionNames) {
        for (uint32_t i = 0; i < pCreateInfo->enabledExtensionCount; i++) {
            const char *name = pCreateInfo->ppEnabledExtensionNames[i];
            exts.push_back(name);
            if (name && strcmp(name, VK_EXT_METAL_OBJECTS_EXTENSION_NAME) == 0) {
                hasMetalObjects = true;
            }
        }
    }
    if (metalObjectsSupported && !hasMetalObjects) {
        exts.push_back(VK_EXT_METAL_OBJECTS_EXTENSION_NAME);
        hasMetalObjects = true;
    }

    VkDeviceCreateInfo modified = pCreateInfo ? *pCreateInfo : VkDeviceCreateInfo{};
    modified.enabledExtensionCount   = (uint32_t)exts.size();
    modified.ppEnabledExtensionNames = exts.empty() ? nullptr : exts.data();

    VkResult res = real_create(physicalDevice, &modified, pAllocator, pDevice);
    if (res != VK_SUCCESS) {
        return res;
    }

    VkDevice dev = *pDevice;
    DeviceDispatch disp{};
    disp.device = dev;
    PFN_vkGetDeviceProcAddr_t gdpa = g_real_vkGetDeviceProcAddr;
    auto load = [&](const char *name) -> PFN_vkVoidFunction {
        return gdpa ? gdpa(dev, name) : nullptr;
    };
    disp.getDeviceProcAddr     = gdpa;
    disp.destroyDevice         = (PFN_vkDestroyDevice_t)load("vkDestroyDevice");
    disp.allocateMemory        = (PFN_vkAllocateMemory_t)load("vkAllocateMemory");
    disp.freeMemory            = (PFN_vkFreeMemory_t)load("vkFreeMemory");
    disp.createBuffer          = (PFN_vkCreateBuffer_t)load("vkCreateBuffer");
    disp.destroyBuffer         = (PFN_vkDestroyBuffer_t)load("vkDestroyBuffer");
    disp.bindBufferMemory      = (PFN_vkBindBufferMemory_t)load("vkBindBufferMemory");
    disp.bindBufferMemory2     = (PFN_vkBindBufferMemory2_t)load("vkBindBufferMemory2");
    disp.bindBufferMemory2KHR  = (PFN_vkBindBufferMemory2_t)load("vkBindBufferMemory2KHR");
    disp.createImage           = (PFN_vkCreateImage_t)load("vkCreateImage");
    disp.destroyImage          = (PFN_vkDestroyImage_t)load("vkDestroyImage");
    disp.createSemaphore       = (PFN_vkCreateSemaphore_t)load("vkCreateSemaphore");
    disp.destroySemaphore      = (PFN_vkDestroySemaphore_t)load("vkDestroySemaphore");
    disp.createSwapchainKHR    = (PFN_vkCreateSwapchainKHR_t)load("vkCreateSwapchainKHR");
    disp.destroySwapchainKHR   = (PFN_vkDestroySwapchainKHR_t)load("vkDestroySwapchainKHR");
    disp.getSwapchainImagesKHR = (PFN_vkGetSwapchainImagesKHR_t)load("vkGetSwapchainImagesKHR");
    disp.acquireNextImageKHR   = (PFN_vkAcquireNextImageKHR_t)load("vkAcquireNextImageKHR");
    disp.queueSubmit           = (PFN_vkQueueSubmit_t)load("vkQueueSubmit");
    disp.queueSubmit2          = (PFN_vkQueueSubmit2_t)load("vkQueueSubmit2");
    disp.queueSubmit2KHR       = (PFN_vkQueueSubmit2_t)load("vkQueueSubmit2KHR");
    disp.queuePresentKHR       = (PFN_vkQueuePresentKHR_t)load("vkQueuePresentKHR");
    disp.exportMetalObjectsEXT = (PFN_vkExportMetalObjectsEXT_t)load("vkExportMetalObjectsEXT");

    std::string csv;
    for (size_t i = 0; i < exts.size(); i++) {
        if (i > 0) csv += ",";
        csv += (exts[i] ? exts[i] : "");
    }

    pthread_mutex_lock(&g_state_lock);
    g_primary_dev = disp;
    g_stats.abi_version = AME_SIDECAR_ABI_VERSION;
    g_stats.game_vk_device_ok = 1;
    g_stats.vk_ext_metal_objects_enabled = (hasMetalObjects && disp.exportMetalObjectsEXT != nullptr) ? 1 : 0;
    memset(g_stats.enabled_extensions_csv, 0, sizeof(g_stats.enabled_extensions_csv));
    strncpy(g_stats.enabled_extensions_csv, csv.c_str(), sizeof(g_stats.enabled_extensions_csv) - 1);
    pthread_mutex_unlock(&g_state_lock);

    NSLog(@"[VulkanShim] vkCreateDevice OK dev=%p VK_EXT_metal_objects=%d exts=[%s]",
          dev, g_stats.vk_ext_metal_objects_enabled, g_stats.enabled_extensions_csv);
    return res;
}

void shim_vkDestroyDevice(VkDevice device, const VkAllocationCallbacks *pAllocator) {
    PFN_vkDestroyDevice_t real_fn = g_primary_dev.destroyDevice;
    pthread_mutex_lock(&g_state_lock);
    g_memories.clear();
    g_buffers.clear();
    g_images.clear();
    g_semaphores.clear();
    g_swapchains.clear();
    g_last_color_image = 0;
    g_active_swapchain = 0;
    pthread_mutex_unlock(&g_state_lock);
    if (real_fn) real_fn(device, pAllocator);
}

VkResult shim_vkAllocateMemory(
    VkDevice device,
    const VkMemoryAllocateInfo *pAllocateInfo,
    const VkAllocationCallbacks *pAllocator,
    VkDeviceMemory *pMemory)
{
    PFN_vkAllocateMemory_t real_fn = g_primary_dev.allocateMemory;
    if (!real_fn) return VK_ERROR_INITIALIZATION_FAILED;

    bool tryExport = pAllocateInfo &&
                     !pnext_has_dedicated_image(pAllocateInfo->pNext) &&
                     !pnext_has_metal_export(pAllocateInfo->pNext, VK_EXPORT_METAL_OBJECT_TYPE_METAL_BUFFER_BIT_EXT) &&
                     g_primary_dev.exportMetalObjectsEXT != nullptr;

    VkResult res = VK_ERROR_INITIALIZATION_FAILED;
    if (tryExport) {
        VkExportMetalObjectCreateInfoEXT expInfo{};
        expInfo.sType = VK_STRUCTURE_TYPE_EXPORT_METAL_OBJECT_CREATE_INFO_EXT;
        expInfo.pNext = pAllocateInfo->pNext;
        expInfo.exportObjectType = VK_EXPORT_METAL_OBJECT_TYPE_METAL_BUFFER_BIT_EXT;

        VkMemoryAllocateInfo modInfo = *pAllocateInfo;
        modInfo.pNext = &expInfo;
        res = real_fn(device, &modInfo, pAllocator, pMemory);
        if (res != VK_SUCCESS) {
            tryExport = false;
            res = real_fn(device, pAllocateInfo, pAllocator, pMemory);
        }
    } else {
        res = real_fn(device, pAllocateInfo, pAllocator, pMemory);
    }

    if (res == VK_SUCCESS && pMemory && *pMemory != VK_NULL_HANDLE) {
        void *mtlBuf = nullptr;
        if (tryExport && g_primary_dev.exportMetalObjectsEXT) {
            VkExportMetalBufferInfoEXT bufExport{};
            bufExport.sType = VK_STRUCTURE_TYPE_EXPORT_METAL_BUFFER_INFO_EXT;
            bufExport.memory = *pMemory;
            VkExportMetalObjectsInfoEXT objsInfo{};
            objsInfo.sType = VK_STRUCTURE_TYPE_EXPORT_METAL_OBJECTS_INFO_EXT;
            objsInfo.pNext = &bufExport;
            g_primary_dev.exportMetalObjectsEXT(device, &objsInfo);
            mtlBuf = bufExport.mtlBuffer;
        }
        pthread_mutex_lock(&g_state_lock);
        MemoryEntry entry{};
        entry.mtl_buffer = mtlBuf;
        entry.size = pAllocateInfo ? pAllocateInfo->allocationSize : 0;
        g_memories[(uint64_t)(uintptr_t)(*pMemory)] = entry;
        if (mtlBuf) g_stats.allocated_metal_buffers++;
        pthread_mutex_unlock(&g_state_lock);
    }
    return res;
}

void shim_vkFreeMemory(VkDevice device, VkDeviceMemory memory, const VkAllocationCallbacks *pAllocator) {
    if (memory != VK_NULL_HANDLE) {
        pthread_mutex_lock(&g_state_lock);
        g_memories.erase((uint64_t)(uintptr_t)memory);
        pthread_mutex_unlock(&g_state_lock);
    }
    if (g_primary_dev.freeMemory) g_primary_dev.freeMemory(device, memory, pAllocator);
}

VkResult shim_vkCreateBuffer(
    VkDevice device,
    const VkBufferCreateInfo *pCreateInfo,
    const VkAllocationCallbacks *pAllocator,
    VkBuffer *pBuffer)
{
    PFN_vkCreateBuffer_t real_fn = g_primary_dev.createBuffer;
    if (!real_fn) return VK_ERROR_INITIALIZATION_FAILED;
    VkResult res = real_fn(device, pCreateInfo, pAllocator, pBuffer);
    if (res == VK_SUCCESS && pBuffer && *pBuffer != VK_NULL_HANDLE) {
        pthread_mutex_lock(&g_state_lock);
        BufferEntry be{};
        be.size = pCreateInfo ? pCreateInfo->size : 0;
        g_buffers[(uint64_t)(uintptr_t)(*pBuffer)] = be;
        pthread_mutex_unlock(&g_state_lock);
    }
    return res;
}

void shim_vkDestroyBuffer(VkDevice device, VkBuffer buffer, const VkAllocationCallbacks *pAllocator) {
    if (buffer != VK_NULL_HANDLE) {
        pthread_mutex_lock(&g_state_lock);
        g_buffers.erase((uint64_t)(uintptr_t)buffer);
        pthread_mutex_unlock(&g_state_lock);
    }
    if (g_primary_dev.destroyBuffer) g_primary_dev.destroyBuffer(device, buffer, pAllocator);
}

void record_buffer_bind_locked(VkBuffer buffer, VkDeviceMemory memory, VkDeviceSize offset) {
    uint64_t bkey = (uint64_t)(uintptr_t)buffer;
    uint64_t mkey = (uint64_t)(uintptr_t)memory;
    auto &be = g_buffers[bkey];
    be.vk_memory = mkey;
    be.mem_offset = offset;
    auto mit = g_memories.find(mkey);
    if (mit != g_memories.end()) {
        be.mtl_buffer = mit->second.mtl_buffer;
        if (be.size == 0) be.size = mit->second.size;
    }
    g_stats.bound_vk_buffers++;
}

VkResult shim_vkBindBufferMemory(VkDevice device, VkBuffer buffer, VkDeviceMemory memory, VkDeviceSize memoryOffset) {
    PFN_vkBindBufferMemory_t real_fn = g_primary_dev.bindBufferMemory;
    if (!real_fn) return VK_ERROR_INITIALIZATION_FAILED;
    VkResult res = real_fn(device, buffer, memory, memoryOffset);
    if (res == VK_SUCCESS) {
        pthread_mutex_lock(&g_state_lock);
        record_buffer_bind_locked(buffer, memory, memoryOffset);
        pthread_mutex_unlock(&g_state_lock);
    }
    return res;
}

VkResult shim_vkBindBufferMemory2(VkDevice device, uint32_t bindInfoCount, const VkBindBufferMemoryInfo *pBindInfos) {
    PFN_vkBindBufferMemory2_t real_fn = g_primary_dev.bindBufferMemory2 ?: g_primary_dev.bindBufferMemory2KHR;
    if (!real_fn) return VK_ERROR_INITIALIZATION_FAILED;
    VkResult res = real_fn(device, bindInfoCount, pBindInfos);
    if (res == VK_SUCCESS && pBindInfos) {
        pthread_mutex_lock(&g_state_lock);
        for (uint32_t i = 0; i < bindInfoCount; i++) {
            record_buffer_bind_locked(pBindInfos[i].buffer, pBindInfos[i].memory, pBindInfos[i].memoryOffset);
        }
        pthread_mutex_unlock(&g_state_lock);
    }
    return res;
}

VkResult shim_vkCreateImage(
    VkDevice device,
    const VkImageCreateInfo *pCreateInfo,
    const VkAllocationCallbacks *pAllocator,
    VkImage *pImage)
{
    PFN_vkCreateImage_t real_fn = g_primary_dev.createImage;
    if (!real_fn) return VK_ERROR_INITIALIZATION_FAILED;

    bool tryExport = pCreateInfo &&
                     !pnext_has_metal_export(pCreateInfo->pNext, VK_EXPORT_METAL_OBJECT_TYPE_METAL_TEXTURE_BIT_EXT) &&
                     g_primary_dev.exportMetalObjectsEXT != nullptr;

    VkResult res = VK_ERROR_INITIALIZATION_FAILED;
    if (tryExport) {
        VkExportMetalObjectCreateInfoEXT expInfo{};
        expInfo.sType = VK_STRUCTURE_TYPE_EXPORT_METAL_OBJECT_CREATE_INFO_EXT;
        expInfo.pNext = pCreateInfo->pNext;
        expInfo.exportObjectType = VK_EXPORT_METAL_OBJECT_TYPE_METAL_TEXTURE_BIT_EXT;
        VkImageCreateInfo modInfo = *pCreateInfo;
        modInfo.pNext = &expInfo;
        res = real_fn(device, &modInfo, pAllocator, pImage);
        if (res != VK_SUCCESS) {
            tryExport = false;
            res = real_fn(device, pCreateInfo, pAllocator, pImage);
        }
    } else {
        res = real_fn(device, pCreateInfo, pAllocator, pImage);
    }

    if (res == VK_SUCCESS && pImage && *pImage != VK_NULL_HANDLE) {
        void *mtlTex = nullptr;
        if (tryExport && g_primary_dev.exportMetalObjectsEXT) {
            VkExportMetalTextureInfoEXT texExport{};
            texExport.sType = VK_STRUCTURE_TYPE_EXPORT_METAL_TEXTURE_INFO_EXT;
            texExport.image = *pImage;
            texExport.plane = VK_IMAGE_ASPECT_COLOR_BIT;
            VkExportMetalObjectsInfoEXT objsInfo{};
            objsInfo.sType = VK_STRUCTURE_TYPE_EXPORT_METAL_OBJECTS_INFO_EXT;
            objsInfo.pNext = &texExport;
            g_primary_dev.exportMetalObjectsEXT(device, &objsInfo);
            mtlTex = texExport.mtlTexture;
        }
        pthread_mutex_lock(&g_state_lock);
        ImageEntry ie{};
        ie.mtl_texture = mtlTex;
        ie.width = pCreateInfo ? pCreateInfo->extent.width : 0;
        ie.height = pCreateInfo ? pCreateInfo->extent.height : 0;
        ie.vk_format = pCreateInfo ? pCreateInfo->format : 0;
        ie.usage = pCreateInfo ? pCreateInfo->usage : 0;
        ie.is_swapchain = 0;
        uint64_t ikey = (uint64_t)(uintptr_t)(*pImage);
        g_images[ikey] = ie;
        if (mtlTex) g_stats.created_metal_textures++;
        if (mtlTex && (ie.usage & VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT) && ie.width >= 256 && ie.height >= 256) {
            g_last_color_image = ikey;
        }
        pthread_mutex_unlock(&g_state_lock);
    }
    return res;
}

void shim_vkDestroyImage(VkDevice device, VkImage image, const VkAllocationCallbacks *pAllocator) {
    if (image != VK_NULL_HANDLE) {
        pthread_mutex_lock(&g_state_lock);
        uint64_t ikey = (uint64_t)(uintptr_t)image;
        g_images.erase(ikey);
        if (g_last_color_image == ikey) g_last_color_image = 0;
        pthread_mutex_unlock(&g_state_lock);
    }
    if (g_primary_dev.destroyImage) g_primary_dev.destroyImage(device, image, pAllocator);
}

VkResult shim_vkCreateSemaphore(
    VkDevice device,
    const VkSemaphoreCreateInfo *pCreateInfo,
    const VkAllocationCallbacks *pAllocator,
    VkSemaphore *pSemaphore)
{
    PFN_vkCreateSemaphore_t real_fn = g_primary_dev.createSemaphore;
    if (!real_fn) return VK_ERROR_INITIALIZATION_FAILED;

    bool tryExport = pCreateInfo &&
                     !pnext_has_metal_export(pCreateInfo->pNext, VK_EXPORT_METAL_OBJECT_TYPE_METAL_SHARED_EVENT_BIT_EXT) &&
                     g_primary_dev.exportMetalObjectsEXT != nullptr;

    VkResult res = VK_ERROR_INITIALIZATION_FAILED;
    if (tryExport) {
        VkExportMetalObjectCreateInfoEXT expInfo{};
        expInfo.sType = VK_STRUCTURE_TYPE_EXPORT_METAL_OBJECT_CREATE_INFO_EXT;
        expInfo.pNext = pCreateInfo->pNext;
        expInfo.exportObjectType = VK_EXPORT_METAL_OBJECT_TYPE_METAL_SHARED_EVENT_BIT_EXT;
        VkSemaphoreCreateInfo modInfo = *pCreateInfo;
        modInfo.pNext = &expInfo;
        res = real_fn(device, &modInfo, pAllocator, pSemaphore);
        if (res != VK_SUCCESS) {
            tryExport = false;
            res = real_fn(device, pCreateInfo, pAllocator, pSemaphore);
        }
    } else {
        res = real_fn(device, pCreateInfo, pAllocator, pSemaphore);
    }

    if (res == VK_SUCCESS && pSemaphore && *pSemaphore != VK_NULL_HANDLE) {
        void *mtlEvent = nullptr;
        if (tryExport && g_primary_dev.exportMetalObjectsEXT) {
            VkExportMetalSharedEventInfoEXT evExport{};
            evExport.sType = VK_STRUCTURE_TYPE_EXPORT_METAL_SHARED_EVENT_INFO_EXT;
            evExport.semaphore = *pSemaphore;
            VkExportMetalObjectsInfoEXT objsInfo{};
            objsInfo.sType = VK_STRUCTURE_TYPE_EXPORT_METAL_OBJECTS_INFO_EXT;
            objsInfo.pNext = &evExport;
            g_primary_dev.exportMetalObjectsEXT(device, &objsInfo);
            mtlEvent = evExport.mtlSharedEvent;
        }
        pthread_mutex_lock(&g_state_lock);
        SemaphoreEntry se{};
        se.mtl_shared_event = mtlEvent;
        g_semaphores[(uint64_t)(uintptr_t)(*pSemaphore)] = se;
        if (mtlEvent) {
            g_stats.created_shared_events++;
            if (!g_shim_sync_event) {
                g_shim_sync_event = (__bridge id<MTLSharedEvent>)mtlEvent;
            }
        }
        pthread_mutex_unlock(&g_state_lock);
    }
    return res;
}

void shim_vkDestroySemaphore(VkDevice device, VkSemaphore semaphore, const VkAllocationCallbacks *pAllocator) {
    if (semaphore != VK_NULL_HANDLE) {
        pthread_mutex_lock(&g_state_lock);
        g_semaphores.erase((uint64_t)(uintptr_t)semaphore);
        pthread_mutex_unlock(&g_state_lock);
    }
    if (g_primary_dev.destroySemaphore) g_primary_dev.destroySemaphore(device, semaphore, pAllocator);
}

VkResult shim_vkCreateSwapchainKHR(
    VkDevice device,
    const VkSwapchainCreateInfoKHR *pCreateInfo,
    const VkAllocationCallbacks *pAllocator,
    VkSwapchainKHR *pSwapchain)
{
    PFN_vkCreateSwapchainKHR_t real_fn = g_primary_dev.createSwapchainKHR;
    if (!real_fn) return VK_ERROR_INITIALIZATION_FAILED;
    VkResult res = real_fn(device, pCreateInfo, pAllocator, pSwapchain);
    if (res == VK_SUCCESS && pSwapchain && *pSwapchain != VK_NULL_HANDLE) {
        pthread_mutex_lock(&g_state_lock);
        uint64_t skey = (uint64_t)(uintptr_t)(*pSwapchain);
        auto &sc = g_swapchains[skey];
        sc.images.clear();
        sc.current_index = 0;
        sc.width  = pCreateInfo ? pCreateInfo->imageExtent.width : 0;
        sc.height = pCreateInfo ? pCreateInfo->imageExtent.height : 0;
        g_active_swapchain = skey;
        pthread_mutex_unlock(&g_state_lock);
    }
    return res;
}

void shim_vkDestroySwapchainKHR(VkDevice device, VkSwapchainKHR swapchain, const VkAllocationCallbacks *pAllocator) {
    if (swapchain != VK_NULL_HANDLE) {
        pthread_mutex_lock(&g_state_lock);
        uint64_t skey = (uint64_t)(uintptr_t)swapchain;
        g_swapchains.erase(skey);
        if (g_active_swapchain == skey) g_active_swapchain = 0;
        pthread_mutex_unlock(&g_state_lock);
    }
    if (g_primary_dev.destroySwapchainKHR) g_primary_dev.destroySwapchainKHR(device, swapchain, pAllocator);
}

VkResult shim_vkGetSwapchainImagesKHR(
    VkDevice device,
    VkSwapchainKHR swapchain,
    uint32_t *pSwapchainImageCount,
    VkImage *pSwapchainImages)
{
    PFN_vkGetSwapchainImagesKHR_t real_fn = g_primary_dev.getSwapchainImagesKHR;
    if (!real_fn) return VK_ERROR_INITIALIZATION_FAILED;
    VkResult res = real_fn(device, swapchain, pSwapchainImageCount, pSwapchainImages);
    if ((res == VK_SUCCESS || res == VK_INCOMPLETE) && pSwapchainImages && pSwapchainImageCount && *pSwapchainImageCount > 0) {
        pthread_mutex_lock(&g_state_lock);
        uint64_t skey = (uint64_t)(uintptr_t)swapchain;
        auto &sc = g_swapchains[skey];
        sc.images.clear();
        for (uint32_t i = 0; i < *pSwapchainImageCount; i++) {
            uint64_t ikey = (uint64_t)(uintptr_t)pSwapchainImages[i];
            sc.images.push_back(ikey);
            void *mtlTex = nullptr;
            if (g_primary_dev.exportMetalObjectsEXT) {
                VkExportMetalTextureInfoEXT texExport{};
                texExport.sType = VK_STRUCTURE_TYPE_EXPORT_METAL_TEXTURE_INFO_EXT;
                texExport.image = pSwapchainImages[i];
                texExport.plane = VK_IMAGE_ASPECT_COLOR_BIT;
                VkExportMetalObjectsInfoEXT objsInfo{};
                objsInfo.sType = VK_STRUCTURE_TYPE_EXPORT_METAL_OBJECTS_INFO_EXT;
                objsInfo.pNext = &texExport;
                g_primary_dev.exportMetalObjectsEXT(device, &objsInfo);
                mtlTex = texExport.mtlTexture;
            }
            ImageEntry ie{};
            ie.mtl_texture = mtlTex;
            ie.width = sc.width;
            ie.height = sc.height;
            ie.is_swapchain = 1;
            if (mtlTex) {
                id<MTLTexture> t = (__bridge id<MTLTexture>)mtlTex;
                ie.width = (uint32_t)t.width;
                ie.height = (uint32_t)t.height;
            }
            g_images[ikey] = ie;
        }
        g_active_swapchain = skey;
        pthread_mutex_unlock(&g_state_lock);
    }
    return res;
}

VkResult shim_vkAcquireNextImageKHR(
    VkDevice device,
    VkSwapchainKHR swapchain,
    uint64_t timeout,
    VkSemaphore semaphore,
    void *fence,
    uint32_t *pImageIndex)
{
    PFN_vkAcquireNextImageKHR_t real_fn = g_primary_dev.acquireNextImageKHR;
    if (!real_fn) return VK_ERROR_INITIALIZATION_FAILED;
    VkResult res = real_fn(device, swapchain, timeout, semaphore, fence, pImageIndex);
    if (res == VK_SUCCESS && pImageIndex) {
        pthread_mutex_lock(&g_state_lock);
        uint64_t skey = (uint64_t)(uintptr_t)swapchain;
        auto it = g_swapchains.find(skey);
        if (it != g_swapchains.end()) {
            it->second.current_index = *pImageIndex;
            g_active_swapchain = skey;
        }
        pthread_mutex_unlock(&g_state_lock);
    }
    return res;
}

VkResult shim_vkQueueSubmit(VkQueue queue, uint32_t submitCount, const VkSubmitInfo *pSubmits, void *fence) {
    PFN_vkQueueSubmit_t real_fn = g_primary_dev.queueSubmit;
    if (!real_fn) return VK_ERROR_INITIALIZATION_FAILED;
    pthread_mutex_lock(&g_state_lock);
    g_stats.queue_submit_count++;
    pthread_mutex_unlock(&g_state_lock);
    return real_fn(queue, submitCount, pSubmits, fence);
}

VkResult shim_vkQueueSubmit2(VkQueue queue, uint32_t submitCount, const VkSubmitInfo2 *pSubmits, void *fence) {
    PFN_vkQueueSubmit2_t real_fn = g_primary_dev.queueSubmit2 ?: g_primary_dev.queueSubmit2KHR;
    if (!real_fn) return VK_ERROR_INITIALIZATION_FAILED;
    pthread_mutex_lock(&g_state_lock);
    g_stats.queue_submit_count++;
    pthread_mutex_unlock(&g_state_lock);
    return real_fn(queue, submitCount, pSubmits, fence);
}

VkResult shim_vkQueuePresentKHR(VkQueue queue, const VkPresentInfoKHR *pPresentInfo) {
    PFN_vkQueuePresentKHR_t real_fn = g_primary_dev.queuePresentKHR;
    if (!real_fn) return VK_ERROR_INITIALIZATION_FAILED;

    pthread_mutex_lock(&g_state_lock);
    g_stats.present_frame_count++;
    if (g_latest_sidecar_frame_id > 0) {
        g_stats.last_present_frame_id = g_latest_sidecar_frame_id;
    }
    if (pPresentInfo && pPresentInfo->swapchainCount > 0 && pPresentInfo->pSwapchains && pPresentInfo->pImageIndices) {
        uint64_t skey = (uint64_t)(uintptr_t)pPresentInfo->pSwapchains[0];
        auto it = g_swapchains.find(skey);
        if (it != g_swapchains.end()) {
            it->second.current_index = pPresentInfo->pImageIndices[0];
            g_active_swapchain = skey;
        }
    }
    pthread_mutex_unlock(&g_state_lock);
    return real_fn(queue, pPresentInfo);
}

PFN_vkVoidFunction lookup_device_override(const char *pName) {
    if (!pName) return nullptr;
    if (strcmp(pName, "vkGetDeviceProcAddr") == 0)     return (PFN_vkVoidFunction)vkGetDeviceProcAddr;
    if (strcmp(pName, "vkDestroyDevice") == 0)         return (PFN_vkVoidFunction)shim_vkDestroyDevice;
    if (strcmp(pName, "vkAllocateMemory") == 0)        return (PFN_vkVoidFunction)shim_vkAllocateMemory;
    if (strcmp(pName, "vkFreeMemory") == 0)            return (PFN_vkVoidFunction)shim_vkFreeMemory;
    if (strcmp(pName, "vkCreateBuffer") == 0)          return (PFN_vkVoidFunction)shim_vkCreateBuffer;
    if (strcmp(pName, "vkDestroyBuffer") == 0)         return (PFN_vkVoidFunction)shim_vkDestroyBuffer;
    if (strcmp(pName, "vkBindBufferMemory") == 0)      return (PFN_vkVoidFunction)shim_vkBindBufferMemory;
    if (strcmp(pName, "vkBindBufferMemory2") == 0)     return (PFN_vkVoidFunction)shim_vkBindBufferMemory2;
    if (strcmp(pName, "vkBindBufferMemory2KHR") == 0)  return (PFN_vkVoidFunction)shim_vkBindBufferMemory2;
    if (strcmp(pName, "vkCreateImage") == 0)           return (PFN_vkVoidFunction)shim_vkCreateImage;
    if (strcmp(pName, "vkDestroyImage") == 0)          return (PFN_vkVoidFunction)shim_vkDestroyImage;
    if (strcmp(pName, "vkCreateSemaphore") == 0)       return (PFN_vkVoidFunction)shim_vkCreateSemaphore;
    if (strcmp(pName, "vkDestroySemaphore") == 0)      return (PFN_vkVoidFunction)shim_vkDestroySemaphore;
    if (strcmp(pName, "vkCreateSwapchainKHR") == 0)    return (PFN_vkVoidFunction)shim_vkCreateSwapchainKHR;
    if (strcmp(pName, "vkDestroySwapchainKHR") == 0)   return (PFN_vkVoidFunction)shim_vkDestroySwapchainKHR;
    if (strcmp(pName, "vkGetSwapchainImagesKHR") == 0) return (PFN_vkVoidFunction)shim_vkGetSwapchainImagesKHR;
    if (strcmp(pName, "vkAcquireNextImageKHR") == 0)   return (PFN_vkVoidFunction)shim_vkAcquireNextImageKHR;
    if (strcmp(pName, "vkQueueSubmit") == 0)           return (PFN_vkVoidFunction)shim_vkQueueSubmit;
    if (strcmp(pName, "vkQueueSubmit2") == 0)          return (PFN_vkVoidFunction)shim_vkQueueSubmit2;
    if (strcmp(pName, "vkQueueSubmit2KHR") == 0)       return (PFN_vkVoidFunction)shim_vkQueueSubmit2;
    if (strcmp(pName, "vkQueuePresentKHR") == 0)       return (PFN_vkVoidFunction)shim_vkQueuePresentKHR;
    return nullptr;
}

} // namespace

extern "C" {

EXPORT PFN_vkVoidFunction VKAPI_CALL vkGetInstanceProcAddr(VkInstance instance, const char *pName) {
    if (!ensure_mvk_loaded() || !pName) return nullptr;
    if (strcmp(pName, "vkGetInstanceProcAddr") == 0) return (PFN_vkVoidFunction)vkGetInstanceProcAddr;
    if (strcmp(pName, "vkGetDeviceProcAddr") == 0)   return (PFN_vkVoidFunction)vkGetDeviceProcAddr;
    if (strcmp(pName, "vkCreateInstance") == 0)      return (PFN_vkVoidFunction)vkCreateInstance;
    if (strcmp(pName, "vkCreateDevice") == 0)        return (PFN_vkVoidFunction)shim_vkCreateDevice;

    PFN_vkVoidFunction real = g_real_vkGetInstanceProcAddr(instance, pName);
    if (!real) return nullptr;
    if (PFN_vkVoidFunction ov = lookup_device_override(pName)) return ov;
    return real;
}

EXPORT PFN_vkVoidFunction VKAPI_CALL vkGetDeviceProcAddr(VkDevice device, const char *pName) {
    if (!ensure_mvk_loaded() || !pName) return nullptr;
    PFN_vkVoidFunction real = g_real_vkGetDeviceProcAddr ? g_real_vkGetDeviceProcAddr(device, pName) : nullptr;
    if (!real) return nullptr;
    if (PFN_vkVoidFunction ov = lookup_device_override(pName)) return ov;
    return real;
}

EXPORT VkResult VKAPI_CALL vkCreateInstance(
    const VkInstanceCreateInfo *pCreateInfo,
    const VkAllocationCallbacks *pAllocator,
    VkInstance *pInstance)
{
    if (!ensure_mvk_loaded() || !g_real_vkCreateInstance) return VK_ERROR_INITIALIZATION_FAILED;
    return g_real_vkCreateInstance(pCreateInfo, pAllocator, pInstance);
}

EXPORT VkResult VKAPI_CALL vkEnumerateInstanceExtensionProperties(
    const char *pLayerName, uint32_t *pPropertyCount, VkExtensionProperties *pProperties)
{
    if (!ensure_mvk_loaded()) return VK_ERROR_INITIALIZATION_FAILED;
    auto fn = (PFN_vkEnumerateInstanceExtensionProperties_t)dlsym(g_mvk_handle, "vkEnumerateInstanceExtensionProperties");
    return fn ? fn(pLayerName, pPropertyCount, pProperties) : VK_ERROR_INITIALIZATION_FAILED;
}

EXPORT VkResult VKAPI_CALL vkEnumerateInstanceLayerProperties(uint32_t *pPropertyCount, void *pProperties) {
    if (!ensure_mvk_loaded()) return VK_ERROR_INITIALIZATION_FAILED;
    auto fn = (PFN_vkEnumerateInstanceLayerProperties_t)dlsym(g_mvk_handle, "vkEnumerateInstanceLayerProperties");
    return fn ? fn(pPropertyCount, pProperties) : VK_ERROR_INITIALIZATION_FAILED;
}

EXPORT VkResult VKAPI_CALL vkEnumerateInstanceVersion(uint32_t *pApiVersion) {
    if (!ensure_mvk_loaded()) return VK_ERROR_INITIALIZATION_FAILED;
    auto fn = (PFN_vkEnumerateInstanceVersion_t)dlsym(g_mvk_handle, "vkEnumerateInstanceVersion");
    if (fn) return fn(pApiVersion);
    if (pApiVersion) *pApiVersion = (1u << 22);
    return VK_SUCCESS;
}

EXPORT VkResult VKAPI_CALL vkGetMoltenVKConfigurationMVK(VkInstance ignored, void *pConfiguration, size_t *pConfigurationSize) {
    if (!ensure_mvk_loaded()) return VK_ERROR_INITIALIZATION_FAILED;
    auto fn = (PFN_vkMoltenVKConfig_t)dlsym(g_mvk_handle, "vkGetMoltenVKConfigurationMVK");
    return fn ? fn(ignored, pConfiguration, pConfigurationSize) : VK_ERROR_EXTENSION_NOT_PRESENT;
}

EXPORT VkResult VKAPI_CALL vkSetMoltenVKConfigurationMVK(VkInstance ignored, void *pConfiguration, size_t *pConfigurationSize) {
    if (!ensure_mvk_loaded()) return VK_ERROR_INITIALIZATION_FAILED;
    auto fn = (PFN_vkMoltenVKConfig_t)dlsym(g_mvk_handle, "vkSetMoltenVKConfigurationMVK");
    return fn ? fn(ignored, pConfiguration, pConfigurationSize) : VK_ERROR_EXTENSION_NOT_PRESENT;
}

EXPORT bool ame_vk_shim_lookup_buffer(uint64_t vk_buffer, AmeVkShimBufferInfo *out_info) {
    if (!out_info) return false;
    memset(out_info, 0, sizeof(*out_info));
    pthread_mutex_lock(&g_state_lock);
    auto it = g_buffers.find(vk_buffer);
    if (it != g_buffers.end() && it->second.mtl_buffer != nullptr) {
        out_info->mtl_buffer  = it->second.mtl_buffer;
        out_info->mem_offset  = it->second.mem_offset;
        out_info->buffer_size = it->second.size;
        out_info->vk_memory   = it->second.vk_memory;
        out_info->valid       = 1;
    }
    pthread_mutex_unlock(&g_state_lock);
    return out_info->valid == 1;
}

EXPORT bool ame_vk_shim_lookup_image(uint64_t vk_image, AmeVkShimImageInfo *out_info) {
    if (!out_info) return false;
    memset(out_info, 0, sizeof(*out_info));
    pthread_mutex_lock(&g_state_lock);
    auto it = g_images.find(vk_image);
    if (it != g_images.end() && it->second.mtl_texture != nullptr) {
        out_info->mtl_texture  = it->second.mtl_texture;
        out_info->width        = it->second.width;
        out_info->height       = it->second.height;
        out_info->vk_format    = it->second.vk_format;
        out_info->usage        = it->second.usage;
        out_info->is_swapchain = it->second.is_swapchain;
        out_info->valid        = 1;
    }
    pthread_mutex_unlock(&g_state_lock);
    return out_info->valid == 1;
}

EXPORT bool ame_vk_shim_lookup_semaphore(uint64_t vk_semaphore, AmeVkShimSemaphoreInfo *out_info) {
    if (!out_info) return false;
    memset(out_info, 0, sizeof(*out_info));
    pthread_mutex_lock(&g_state_lock);
    auto it = g_semaphores.find(vk_semaphore);
    if (it != g_semaphores.end() && it->second.mtl_shared_event != nullptr) {
        out_info->mtl_shared_event = it->second.mtl_shared_event;
        out_info->valid = 1;
    }
    pthread_mutex_unlock(&g_state_lock);
    return out_info->valid == 1;
}

EXPORT bool ame_vk_shim_get_stats(AmeVkShimStats *out_stats) {
    if (!out_stats) return false;
    pthread_mutex_lock(&g_state_lock);
    g_stats.abi_version = AME_SIDECAR_ABI_VERSION;
    *out_stats = g_stats;
    pthread_mutex_unlock(&g_state_lock);
    return true;
}

EXPORT bool ame_vk_shim_get_primary_color_target(AmeVkShimImageInfo *out_info) {
    if (!out_info) return false;
    memset(out_info, 0, sizeof(*out_info));
    pthread_mutex_lock(&g_state_lock);
    if (g_last_color_image != 0) {
        auto it = g_images.find(g_last_color_image);
        if (it != g_images.end() && it->second.mtl_texture != nullptr) {
            out_info->mtl_texture  = it->second.mtl_texture;
            out_info->width        = it->second.width;
            out_info->height       = it->second.height;
            out_info->vk_format    = it->second.vk_format;
            out_info->usage        = it->second.usage;
            out_info->is_swapchain = it->second.is_swapchain;
            out_info->valid        = 1;
        }
    }
    pthread_mutex_unlock(&g_state_lock);
    if (out_info->valid) return true;
    return ame_vk_shim_get_current_swapchain_image(out_info);
}

EXPORT bool ame_vk_shim_get_current_swapchain_image(AmeVkShimImageInfo *out_info) {
    if (!out_info) return false;
    memset(out_info, 0, sizeof(*out_info));
    pthread_mutex_lock(&g_state_lock);
    auto sit = g_swapchains.find(g_active_swapchain);
    if (sit != g_swapchains.end() && !sit->second.images.empty()) {
        uint32_t idx = sit->second.current_index % (uint32_t)sit->second.images.size();
        uint64_t ikey = sit->second.images[idx];
        auto iit = g_images.find(ikey);
        if (iit != g_images.end() && iit->second.mtl_texture != nullptr) {
            out_info->mtl_texture  = iit->second.mtl_texture;
            out_info->width        = iit->second.width;
            out_info->height       = iit->second.height;
            out_info->vk_format    = iit->second.vk_format;
            out_info->usage        = iit->second.usage;
            out_info->is_swapchain = 1;
            out_info->valid        = 1;
        }
    }
    pthread_mutex_unlock(&g_state_lock);
    return out_info->valid == 1;
}

EXPORT bool ame_vk_shim_get_sync_event(void **out_mtl_shared_event, uint64_t *out_next_value) {
    if (!out_mtl_shared_event || !out_next_value) return false;
    pthread_mutex_lock(&g_state_lock);
    if (!g_shim_sync_event) {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (dev) g_shim_sync_event = [dev newSharedEvent];
    }
    if (g_shim_sync_event) {
        *out_mtl_shared_event = (__bridge void *)g_shim_sync_event;
        *out_next_value = ++g_shim_sync_counter;
        pthread_mutex_unlock(&g_state_lock);
        return true;
    }
    pthread_mutex_unlock(&g_state_lock);
    return false;
}

EXPORT void ame_vk_shim_note_sidecar_frame(uint64_t frame_id) {
    pthread_mutex_lock(&g_state_lock);
    g_latest_sidecar_frame_id = frame_id;
    pthread_mutex_unlock(&g_state_lock);
}

} // extern "C"
