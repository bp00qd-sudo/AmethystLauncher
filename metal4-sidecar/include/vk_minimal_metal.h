#pragma once

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define VKAPI_ATTR
#define VKAPI_CALL
#define VKAPI_PTR

typedef uint32_t VkFlags;
typedef uint32_t VkBool32;
typedef uint64_t VkDeviceSize;
typedef int32_t  VkResult;
typedef uint32_t VkStructureType;

#define VK_SUCCESS 0
#define VK_INCOMPLETE 5
#define VK_ERROR_INITIALIZATION_FAILED (-3)
#define VK_ERROR_EXTENSION_NOT_PRESENT (-7)
#define VK_NULL_HANDLE 0

#if defined(__LP64__) || defined(_WIN64) || defined(__x86_64__) || defined(__aarch64__)
#define VK_DEFINE_HANDLE(obj) typedef struct obj##_T* obj;
#define VK_DEFINE_NON_DISPATCHABLE_HANDLE(obj) typedef struct obj##_T *obj;
#else
#define VK_DEFINE_HANDLE(obj) typedef struct obj##_T* obj;
#define VK_DEFINE_NON_DISPATCHABLE_HANDLE(obj) typedef uint64_t obj;
#endif

VK_DEFINE_HANDLE(VkInstance)
VK_DEFINE_HANDLE(VkPhysicalDevice)
VK_DEFINE_HANDLE(VkDevice)
VK_DEFINE_HANDLE(VkQueue)
VK_DEFINE_HANDLE(VkCommandBuffer)

VK_DEFINE_NON_DISPATCHABLE_HANDLE(VkDeviceMemory)
VK_DEFINE_NON_DISPATCHABLE_HANDLE(VkBuffer)
VK_DEFINE_NON_DISPATCHABLE_HANDLE(VkImage)
VK_DEFINE_NON_DISPATCHABLE_HANDLE(VkImageView)
VK_DEFINE_NON_DISPATCHABLE_HANDLE(VkBufferView)
VK_DEFINE_NON_DISPATCHABLE_HANDLE(VkSemaphore)
VK_DEFINE_NON_DISPATCHABLE_HANDLE(VkEvent)
VK_DEFINE_NON_DISPATCHABLE_HANDLE(VkSwapchainKHR)
VK_DEFINE_NON_DISPATCHABLE_HANDLE(VkSurfaceKHR)

typedef void (VKAPI_PTR *PFN_vkVoidFunction)(void);

typedef struct VkBaseInStructure {
    VkStructureType                 sType;
    const struct VkBaseInStructure* pNext;
} VkBaseInStructure;

typedef struct VkBaseOutStructure {
    VkStructureType            sType;
    struct VkBaseOutStructure* pNext;
} VkBaseOutStructure;

enum {
    VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO                  = 1,
    VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO                    = 3,
    VK_STRUCTURE_TYPE_SUBMIT_INFO                           = 4,
    VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO                  = 5,
    VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO                 = 9,
    VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO                    = 12,
    VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO                     = 14,
    VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO        = 1000127000,
    VK_STRUCTURE_TYPE_BIND_BUFFER_MEMORY_INFO               = 1000157000,
    VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR             = 1000001000,
    VK_STRUCTURE_TYPE_PRESENT_INFO_KHR                      = 1000001001,
    VK_STRUCTURE_TYPE_SUBMIT_INFO_2                         = 1000314004,
    VK_STRUCTURE_TYPE_EXPORT_METAL_OBJECT_CREATE_INFO_EXT   = 1000311000,
    VK_STRUCTURE_TYPE_EXPORT_METAL_OBJECTS_INFO_EXT         = 1000311001,
    VK_STRUCTURE_TYPE_EXPORT_METAL_DEVICE_INFO_EXT          = 1000311002,
    VK_STRUCTURE_TYPE_EXPORT_METAL_COMMAND_QUEUE_INFO_EXT   = 1000311003,
    VK_STRUCTURE_TYPE_EXPORT_METAL_BUFFER_INFO_EXT          = 1000311004,
    VK_STRUCTURE_TYPE_EXPORT_METAL_TEXTURE_INFO_EXT         = 1000311006,
    VK_STRUCTURE_TYPE_EXPORT_METAL_IO_SURFACE_INFO_EXT      = 1000311008,
    VK_STRUCTURE_TYPE_EXPORT_METAL_SHARED_EVENT_INFO_EXT    = 1000311010,
};

#define VK_MAX_EXTENSION_NAME_SIZE 256
#define VK_EXT_METAL_OBJECTS_EXTENSION_NAME "VK_EXT_metal_objects"

#define VK_IMAGE_USAGE_TRANSFER_SRC_BIT             0x00000001
#define VK_IMAGE_USAGE_TRANSFER_DST_BIT             0x00000002
#define VK_IMAGE_USAGE_SAMPLED_BIT                  0x00000004
#define VK_IMAGE_USAGE_STORAGE_BIT                  0x00000008
#define VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT         0x00000010
#define VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT 0x00000020

#define VK_IMAGE_ASPECT_COLOR_BIT 0x00000001

typedef enum VkExportMetalObjectTypeFlagBitsEXT {
    VK_EXPORT_METAL_OBJECT_TYPE_METAL_DEVICE_BIT_EXT        = 0x00000001,
    VK_EXPORT_METAL_OBJECT_TYPE_METAL_COMMAND_QUEUE_BIT_EXT = 0x00000002,
    VK_EXPORT_METAL_OBJECT_TYPE_METAL_BUFFER_BIT_EXT        = 0x00000004,
    VK_EXPORT_METAL_OBJECT_TYPE_METAL_TEXTURE_BIT_EXT       = 0x00000008,
    VK_EXPORT_METAL_OBJECT_TYPE_METAL_IOSURFACE_BIT_EXT     = 0x00000010,
    VK_EXPORT_METAL_OBJECT_TYPE_METAL_SHARED_EVENT_BIT_EXT  = 0x00000020,
    VK_EXPORT_METAL_OBJECT_TYPE_FLAG_BITS_MAX_ENUM_EXT      = 0x7FFFFFFF
} VkExportMetalObjectTypeFlagBitsEXT;

typedef struct VkAllocationCallbacks VkAllocationCallbacks;
typedef struct VkDeviceQueueCreateInfo VkDeviceQueueCreateInfo;
typedef struct VkPhysicalDeviceFeatures VkPhysicalDeviceFeatures;
typedef struct VkInstanceCreateInfo VkInstanceCreateInfo;

typedef struct VkExtensionProperties {
    char     extensionName[VK_MAX_EXTENSION_NAME_SIZE];
    uint32_t specVersion;
} VkExtensionProperties;

typedef struct VkExtent3D {
    uint32_t width;
    uint32_t height;
    uint32_t depth;
} VkExtent3D;

typedef struct VkExtent2D {
    uint32_t width;
    uint32_t height;
} VkExtent2D;

typedef struct VkDeviceCreateInfo {
    VkStructureType                 sType;
    const void*                     pNext;
    VkFlags                         flags;
    uint32_t                        queueCreateInfoCount;
    const VkDeviceQueueCreateInfo*  pQueueCreateInfos;
    uint32_t                        enabledLayerCount;
    const char* const*              ppEnabledLayerNames;
    uint32_t                        enabledExtensionCount;
    const char* const*              ppEnabledExtensionNames;
    const VkPhysicalDeviceFeatures* pEnabledFeatures;
} VkDeviceCreateInfo;

typedef struct VkMemoryAllocateInfo {
    VkStructureType sType;
    const void*     pNext;
    VkDeviceSize    allocationSize;
    uint32_t        memoryTypeIndex;
} VkMemoryAllocateInfo;

typedef struct VkMemoryDedicatedAllocateInfo {
    VkStructureType sType;
    const void*     pNext;
    VkImage         image;
    VkBuffer        buffer;
} VkMemoryDedicatedAllocateInfo;

typedef struct VkBindBufferMemoryInfo {
    VkStructureType sType;
    const void*     pNext;
    VkBuffer        buffer;
    VkDeviceMemory  memory;
    VkDeviceSize    memoryOffset;
} VkBindBufferMemoryInfo;

typedef struct VkBufferCreateInfo {
    VkStructureType sType;
    const void*     pNext;
    VkFlags         flags;
    VkDeviceSize    size;
    VkFlags         usage;
    uint32_t        sharingMode;
    uint32_t        queueFamilyIndexCount;
    const uint32_t* pQueueFamilyIndices;
} VkBufferCreateInfo;

typedef struct VkImageCreateInfo {
    VkStructureType sType;
    const void*     pNext;
    VkFlags         flags;
    uint32_t        imageType;
    uint32_t        format;
    VkExtent3D      extent;
    uint32_t        mipLevels;
    uint32_t        arrayLayers;
    uint32_t        samples;
    uint32_t        tiling;
    VkFlags         usage;
    uint32_t        sharingMode;
    uint32_t        queueFamilyIndexCount;
    const uint32_t* pQueueFamilyIndices;
    uint32_t        initialLayout;
} VkImageCreateInfo;

typedef struct VkSemaphoreCreateInfo {
    VkStructureType sType;
    const void*     pNext;
    VkFlags         flags;
} VkSemaphoreCreateInfo;

typedef struct VkSwapchainCreateInfoKHR {
    VkStructureType sType;
    const void*     pNext;
    VkFlags         flags;
    VkSurfaceKHR    surface;
    uint32_t        minImageCount;
    uint32_t        imageFormat;
    uint32_t        imageColorSpace;
    VkExtent2D      imageExtent;
    uint32_t        imageArrayLayers;
    VkFlags         imageUsage;
    uint32_t        imageSharingMode;
    uint32_t        queueFamilyIndexCount;
    const uint32_t* pQueueFamilyIndices;
    uint32_t        preTransform;
    uint32_t        compositeAlpha;
    uint32_t        presentMode;
    VkBool32        clipped;
    VkSwapchainKHR  oldSwapchain;
} VkSwapchainCreateInfoKHR;

typedef struct VkSubmitInfo {
    VkStructureType        sType;
    const void*            pNext;
    uint32_t               waitSemaphoreCount;
    const VkSemaphore*     pWaitSemaphores;
    const VkFlags*         pWaitDstStageMask;
    uint32_t               commandBufferCount;
    const VkCommandBuffer* pCommandBuffers;
    uint32_t               signalSemaphoreCount;
    const VkSemaphore*     pSignalSemaphores;
} VkSubmitInfo;

typedef struct VkSemaphoreSubmitInfo {
    VkStructureType sType;
    const void*     pNext;
    VkSemaphore     semaphore;
    uint64_t        value;
    uint64_t        stageMask;
    uint32_t        deviceIndex;
} VkSemaphoreSubmitInfo;

typedef struct VkSubmitInfo2 {
    VkStructureType              sType;
    const void*                  pNext;
    VkFlags                      flags;
    uint32_t                     waitSemaphoreInfoCount;
    const VkSemaphoreSubmitInfo* pWaitSemaphoreInfos;
    uint32_t                     commandBufferInfoCount;
    const void*                  pCommandBufferInfos;
    uint32_t                     signalSemaphoreInfoCount;
    const VkSemaphoreSubmitInfo* pSignalSemaphoreInfos;
} VkSubmitInfo2;

typedef struct VkPresentInfoKHR {
    VkStructureType       sType;
    const void*           pNext;
    uint32_t              waitSemaphoreCount;
    const VkSemaphore*    pWaitSemaphores;
    uint32_t              swapchainCount;
    const VkSwapchainKHR* pSwapchains;
    const uint32_t*       pImageIndices;
    VkResult*             pResults;
} VkPresentInfoKHR;

typedef struct VkExportMetalObjectCreateInfoEXT {
    VkStructureType                    sType;
    const void*                        pNext;
    VkExportMetalObjectTypeFlagBitsEXT exportObjectType;
} VkExportMetalObjectCreateInfoEXT;

typedef struct VkExportMetalObjectsInfoEXT {
    VkStructureType sType;
    const void*     pNext;
} VkExportMetalObjectsInfoEXT;

typedef struct VkExportMetalBufferInfoEXT {
    VkStructureType sType;
    const void*     pNext;
    VkDeviceMemory  memory;
    void*           mtlBuffer;
} VkExportMetalBufferInfoEXT;

typedef struct VkExportMetalTextureInfoEXT {
    VkStructureType sType;
    const void*     pNext;
    VkImage         image;
    VkImageView     imageView;
    VkBufferView    bufferView;
    uint32_t        plane;
    void*           mtlTexture;
} VkExportMetalTextureInfoEXT;

typedef struct VkExportMetalSharedEventInfoEXT {
    VkStructureType sType;
    const void*     pNext;
    VkSemaphore     semaphore;
    VkEvent         event;
    void*           mtlSharedEvent;
} VkExportMetalSharedEventInfoEXT;

#ifdef __cplusplus
}
#endif
