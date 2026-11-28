#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalFX/MetalFX.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <os/proc.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <vector>

#include "amethyst_sidecar_abi.h"
#include "jni.h"

#define EXPORT __attribute__((visibility("default")))

#ifndef AME_AIR_COMMIT_STR
#define AME_AIR_COMMIT_STR "c4797387ca9a81f31fdcdd2723ec1050ca35fdb3"
#endif
#ifndef AME_SIDECAR_COMMIT_STR
#define AME_SIDECAR_COMMIT_STR "dev"
#endif
#ifndef AME_MVK_VERSION_STR
#define AME_MVK_VERSION_STR "1.4.2"
#endif

namespace {

typedef bool (*PFN_shim_lookup_buffer_t)(uint64_t, AmeVkShimBufferInfo*);
typedef bool (*PFN_shim_get_stats_t)(AmeVkShimStats*);
typedef bool (*PFN_shim_get_primary_color_target_t)(AmeVkShimImageInfo*);
typedef bool (*PFN_shim_get_current_swapchain_image_t)(AmeVkShimImageInfo*);
typedef bool (*PFN_shim_get_sync_event_t)(void**, uint64_t*);
typedef void (*PFN_shim_note_sidecar_frame_t)(uint64_t);

struct SectionRecord {
    bool     valid = false;
    int32_t  sx = 0, sy = 0, sz = 0;
    uint32_t mesh_version = 0;
    uint64_t vertex_vk_buffer = 0;
    uint64_t vertex_offset = 0;
    uint64_t vertex_size = 0;
    uint64_t index_vk_buffer = 0;
    uint64_t index_offset = 0;
    uint64_t index_size = 0;
    uint64_t upload_sync_value = 0;
    uint64_t mtl_vertex_mem_offset = 0;
    uint64_t mtl_index_mem_offset = 0;
    uint32_t vertex_crc32 = 0;
    uint32_t index_crc32 = 0;
    float    preview_xyz[3] = {0, 0, 0};
};

struct BenchRecord {
    bool     valid = false;
    uint32_t iterations = 0;
    uint64_t elapsed_ns = 0;
    bool     ok = false;
};

pthread_mutex_t g_m0_lock = PTHREAD_MUTEX_INITIALIZER;
AmeHostSurfaceInfo g_host_info{};
bool g_has_host_info = false;

id<MTLDevice>            g_device = nil;
id<MTL4CommandQueue>     g_q1 = nil;
id<MTL4CommandQueue>     g_q2 = nil;
id<MTL4CommandAllocator> g_alloc_q1[3] = {nil, nil, nil};
id<MTL4CommandAllocator> g_alloc_q2 = nil;
id<MTL4CommandBuffer>    g_cmd_q1 = nil;
id<MTL4CommandBuffer>    g_cmd_q2 = nil;
id<MTL4CounterHeap>      g_ts_heap = nil;
id<MTLResidencySet>      g_residency_set = nil;
id<MTLComputePipelineState> g_marker_pso = nil;
id<MTL4ArgumentTable>    g_marker_arg_table = nil;
id<MTLBuffer>            g_marker_param_buf = nil;
id<MTLBuffer>            g_q2_staging_buf = nil;
uint64_t                 g_q1_frame_idx = 0;
bool                     g_mtl4_inited = false;
NSString                *g_mtl4_init_error = nil;

SectionRecord g_initial_section{};
SectionRecord g_edited_section{};
BenchRecord   g_ffm_bench{};
BenchRecord   g_jni_bench{};

uint64_t g_last_world_end_frame_id = 0;
uint64_t g_last_marker_gpu_ticks = 0;
uint32_t g_marker_target_w = 0;
uint32_t g_marker_target_h = 0;
bool     g_marker_stamped_ok = false;
bool     g_marker_sync_event_ok = false;
uint64_t g_marker_sync_value = 0;
uint64_t g_marker_stamp_count = 0;

uint32_t crc32_bytes(const uint8_t *data, size_t len) {
    uint32_t crc = 0xFFFFFFFFu;
    for (size_t i = 0; i < len; i++) {
        crc ^= data[i];
        for (int b = 0; b < 8; b++) {
            uint32_t mask = -(crc & 1u);
            crc = (crc >> 1) ^ (0xEDB88320u & mask);
        }
    }
    return ~crc;
}

uint64_t read_phys_footprint() {
    task_vm_info_data_t vmInfo{};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vmInfo, &count) == KERN_SUCCESS) {
        return (uint64_t)vmInfo.phys_footprint;
    }
    return 0;
}

bool check_increased_memory_entitlement() {
    typedef void *(*PFN_SecTaskCreateFromSelf)(CFAllocatorRef);
    typedef CFTypeRef (*PFN_SecTaskCopyValueForEntitlement)(void*, CFStringRef, CFErrorRef*);
    auto fnCreate = (PFN_SecTaskCreateFromSelf)dlsym(RTLD_DEFAULT, "SecTaskCreateFromSelf");
    auto fnCopy   = (PFN_SecTaskCopyValueForEntitlement)dlsym(RTLD_DEFAULT, "SecTaskCopyValueForEntitlement");
    if (!fnCreate || !fnCopy) {
        return g_has_host_info ? (g_host_info.has_increased_mem_ent != 0) : false;
    }
    void *task = fnCreate(kCFAllocatorDefault);
    if (!task) return false;
    CFTypeRef val = fnCopy(task, CFSTR("com.apple.developer.kernel.increased-memory-limit"), nullptr);
    bool ok = false;
    if (val) {
        if (CFGetTypeID(val) == CFBooleanGetTypeID()) {
            ok = CFBooleanGetValue((CFBooleanRef)val);
        }
        CFRelease(val);
    }
    CFRelease((CFTypeRef)task);
    return ok;
}

float query_scale_selector(Class cls, SEL sel1, SEL sel2, id<MTLDevice> dev, float fallback) {
    if ([cls respondsToSelector:sel1]) {
        float (*fn)(id, SEL, id<MTLDevice>) = (float(*)(id, SEL, id<MTLDevice>))[cls methodForSelector:sel1];
        return fn(cls, sel1, dev);
    }
    if ([cls respondsToSelector:sel2]) {
        float (*fn)(id, SEL, id<MTLDevice>) = (float(*)(id, SEL, id<MTLDevice>))[cls methodForSelector:sel2];
        return fn(cls, sel2, dev);
    }
    return fallback;
}

bool query_bool_selector(Class cls, SEL sel, id<MTLDevice> dev) {
    if (![cls respondsToSelector:sel]) return false;
    BOOL (*fn)(id, SEL, id<MTLDevice>) = (BOOL(*)(id, SEL, id<MTLDevice>))[cls methodForSelector:sel];
    return fn(cls, sel, dev) != NO;
}

bool ensure_mtl4_runtime() {
    if (g_mtl4_inited) return g_q1 != nil;
    g_mtl4_inited = true;

    if (!g_device) g_device = MTLCreateSystemDefaultDevice();
    if (!g_device) {
        g_mtl4_init_error = @"MTLCreateSystemDefaultDevice returned nil";
        return false;
    }
    if (![g_device supportsFamily:MTLGPUFamilyMetal4]) {
        g_mtl4_init_error = @"Device does not support MTLGPUFamilyMetal4";
        return false;
    }

    NSError *err = nil;
    g_q1 = [g_device newMTL4CommandQueue];
    g_q2 = [g_device newMTL4CommandQueue];
    if (!g_q1 || !g_q2) {
        g_mtl4_init_error = @"newMTL4CommandQueue failed";
        return false;
    }

    for (int i = 0; i < 3; i++) {
        MTL4CommandAllocatorDescriptor *ad = [MTL4CommandAllocatorDescriptor new];
        ad.label = [NSString stringWithFormat:@"AmeQ1Alloc%d", i];
        g_alloc_q1[i] = [g_device newCommandAllocatorWithDescriptor:ad error:&err];
        if (!g_alloc_q1[i]) {
            g_mtl4_init_error = err.localizedDescription ?: @"newCommandAllocator failed";
            return false;
        }
    }
    {
        MTL4CommandAllocatorDescriptor *ad = [MTL4CommandAllocatorDescriptor new];
        ad.label = @"AmeQ2Alloc";
        g_alloc_q2 = [g_device newCommandAllocatorWithDescriptor:ad error:&err];
    }

    g_cmd_q1 = [g_device newCommandBuffer];
    g_cmd_q2 = [g_device newCommandBuffer];

    MTL4CounterHeapDescriptor *hd = [MTL4CounterHeapDescriptor new];
    hd.type = MTL4CounterHeapTypeTimestamp;
    hd.count = 8;
    hd.label = @"AmeM0TimestampHeap";
    g_ts_heap = [g_device newCounterHeapWithDescriptor:hd error:&err];

    MTL4ArgumentTableDescriptor *atd = [MTL4ArgumentTableDescriptor new];
    atd.maxBufferBindCount = 2;
    atd.maxTextureBindCount = 2;
    g_marker_arg_table = [g_device newArgumentTableWithDescriptor:atd error:&err];

    g_marker_param_buf = [g_device newBufferWithLength:64 options:MTLResourceStorageModeShared];
    g_q2_staging_buf   = [g_device newBufferWithLength:256 * 1024 options:MTLResourceStorageModeShared];

    MTLResidencySetDescriptor *rsd = [MTLResidencySetDescriptor new];
    rsd.initialCapacity = 16;
    rsd.label = @"AmeM0Residency";
    g_residency_set = [g_device newResidencySetWithDescriptor:rsd error:&err];
    if (g_residency_set) {
        if (g_marker_param_buf) [g_residency_set addAllocation:g_marker_param_buf];
        if (g_q2_staging_buf)   [g_residency_set addAllocation:g_q2_staging_buf];
        [g_residency_set commit];
    }

    NSString *metallibPath = [NSBundle.mainBundle pathForResource:@"m0_marker" ofType:@"metallib"];
    if (!metallibPath) {
        metallibPath = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"m0_marker.metallib"];
    }
    id<MTLLibrary> lib = nil;
    if (metallibPath && [NSFileManager.defaultManager fileExistsAtPath:metallibPath]) {
        lib = [g_device newLibraryWithURL:[NSURL fileURLWithPath:metallibPath] error:&err];
    }
    if (lib) {
        id<MTLFunction> fn = [lib newFunctionWithName:@"m0_stamp_marker"];
        if (fn) {
            g_marker_pso = [g_device newComputePipelineStateWithFunction:fn error:&err];
        }
    }
    if (!g_marker_pso) {
        g_mtl4_init_error = err.localizedDescription ?: @"Failed to load m0_marker.metallib";
    }
    return g_q1 != nil;
}

bool read_mtl_buffer_slice(id<MTLBuffer> buf, uint64_t offset, uint64_t size, std::vector<uint8_t> &out_bytes) {
    if (!buf || size == 0 || offset + size > buf.length) return false;
    uint64_t sample_len = size < (64 * 1024) ? size : (64 * 1024);
    out_bytes.resize((size_t)sample_len);

    if (buf.storageMode != MTLStorageModePrivate && buf.contents != nullptr) {
        const uint8_t *src = (const uint8_t *)buf.contents + offset;
        memcpy(out_bytes.data(), src, (size_t)sample_len);
        return true;
    }

    if (!ensure_mtl4_runtime() || !g_q2 || !g_alloc_q2 || !g_cmd_q2 || !g_q2_staging_buf) return false;
    if (sample_len > g_q2_staging_buf.length) sample_len = g_q2_staging_buf.length;
    out_bytes.resize((size_t)sample_len);

    id<MTLSharedEvent> ev = [g_device newSharedEvent];
    [g_alloc_q2 reset];
    [g_cmd_q2 beginCommandBufferWithAllocator:g_alloc_q2];
    if (g_residency_set) {
        [g_residency_set addAllocation:buf];
        [g_residency_set commit];
        [g_cmd_q2 useResidencySet:g_residency_set];
    }
    id<MTL4ComputeCommandEncoder> enc = [g_cmd_q2 computeCommandEncoder];
    [enc copyFromBuffer:buf sourceOffset:(NSUInteger)offset toBuffer:g_q2_staging_buf destinationOffset:0 size:(NSUInteger)sample_len];
    [enc endEncoding];
    [g_cmd_q2 endCommandBuffer];
    id<MTL4CommandBuffer> cmds[1] = { g_cmd_q2 };
    [g_q2 commit:cmds count:1];
    [g_q2 signalEvent:ev value:1];

    uint64_t deadline = 0;
    while (ev.signaledValue < 1 && deadline < 2000) {
        usleep(100);
        deadline++;
    }
    if (ev.signaledValue < 1) return false;
    memcpy(out_bytes.data(), g_q2_staging_buf.contents, (size_t)sample_len);
    return true;
}

} // namespace

extern "C" {

EXPORT bool ame_probe(AmeProbeResult *out_result) {
    @autoreleasepool {
        if (!out_result) return false;
        memset(out_result, 0, sizeof(*out_result));
        out_result->abi_version = AME_SIDECAR_ABI_VERSION;

        if (!g_device) g_device = MTLCreateSystemDefaultDevice();
        if (!g_device) return false;

        out_result->supports_apple9    = [g_device supportsFamily:MTLGPUFamilyApple9] ? 1 : 0;
        out_result->supports_metal4    = [g_device supportsFamily:MTLGPUFamilyMetal4] ? 1 : 0;
        out_result->supports_raytracing = g_device.supportsRaytracing ? 1 : 0;

        Class tempCls = NSClassFromString(@"MTLFXTemporalScalerDescriptor");
        Class denCls  = NSClassFromString(@"MTLFXTemporalDenoisedScalerDescriptor");
        if (tempCls) {
            bool baseOk = query_bool_selector(tempCls, @selector(supportsDevice:), g_device);
            bool m4Ok   = query_bool_selector(tempCls, @selector(supportsMetal4FX:), g_device);
            out_result->supports_temporal_scaler = (baseOk || m4Ok) ? 1 : 0;
            out_result->temporal_min_scale = query_scale_selector(
                tempCls, @selector(supportedInputContentMinScaleForDevice:),
                @selector(supportedInputContentMinScale:), g_device, 0.0f);
            out_result->temporal_max_scale = query_scale_selector(
                tempCls, @selector(supportedInputContentMaxScaleForDevice:),
                @selector(supportedInputContentMaxScale:), g_device, 0.0f);
        }
        if (denCls) {
            bool baseOk = query_bool_selector(denCls, @selector(supportsDevice:), g_device);
            bool m4Ok   = query_bool_selector(denCls, @selector(supportsMetal4FX:), g_device);
            out_result->supports_temporal_denoised_scaler = (baseOk || m4Ok) ? 1 : 0;
            out_result->denoised_min_scale = query_scale_selector(
                denCls, @selector(supportedInputContentMinScaleForDevice:),
                @selector(supportedInputContentMinScale:), g_device, 0.0f);
            out_result->denoised_max_scale = query_scale_selector(
                denCls, @selector(supportedInputContentMaxScaleForDevice:),
                @selector(supportedInputContentMaxScale:), g_device, 0.0f);
        }

        if (out_result->supports_apple9 && out_result->supports_metal4 && out_result->supports_temporal_denoised_scaler) {
            out_result->tier = AME_RT_TIER_FULL_RT;
        } else if (out_result->supports_metal4 && out_result->supports_temporal_scaler) {
            out_result->tier = AME_RT_TIER_UPSCALER;
        } else {
            out_result->tier = AME_RT_TIER_UNSUPPORTED;
        }

        out_result->has_increased_mem_ent = check_increased_memory_entitlement() ? 1 : 0;
        out_result->avail_mem_bytes       = (uint64_t)os_proc_available_memory();
        out_result->phys_footprint_bytes  = read_phys_footprint();
        out_result->metal_allocated_bytes = (uint64_t)g_device.currentAllocatedSize;

        strncpy(out_result->air_commit, AME_AIR_COMMIT_STR, sizeof(out_result->air_commit) - 1);
        strncpy(out_result->sidecar_commit, AME_SIDECAR_COMMIT_STR, sizeof(out_result->sidecar_commit) - 1);
        strncpy(out_result->mvk_version, AME_MVK_VERSION_STR, sizeof(out_result->mvk_version) - 1);
        return true;
    }
}

EXPORT bool ame_m0_init_host(const AmeHostSurfaceInfo *host_info) {
    @autoreleasepool {
        if (!host_info || host_info->abi_version != AME_SIDECAR_ABI_VERSION) return false;
        pthread_mutex_lock(&g_m0_lock);
        g_host_info.abi_version = host_info->abi_version;
        if (host_info->output_width > 0) g_host_info.output_width = host_info->output_width;
        if (host_info->output_height > 0) g_host_info.output_height = host_info->output_height;
        if (host_info->render_scale > 0.0f) g_host_info.render_scale = host_info->render_scale;
        if (host_info->has_increased_mem_ent != 0) g_host_info.has_increased_mem_ent = host_info->has_increased_mem_ent;
        if (host_info->metal_layer != nullptr) g_host_info.metal_layer = host_info->metal_layer;
        if (host_info->jvm_max_heap_bytes != 0) g_host_info.jvm_max_heap_bytes = host_info->jvm_max_heap_bytes;
        g_has_host_info = true;
        ensure_mtl4_runtime();
        pthread_mutex_unlock(&g_m0_lock);
        return true;
    }
}

EXPORT bool ame_m0_record_section_upload(const AmeSectionUploadDesc *desc) {
    @autoreleasepool {
        if (!desc || desc->vertex_vk_buffer == 0 || desc->vertex_size == 0) return false;

        auto fnLookup = (PFN_shim_lookup_buffer_t)dlsym(RTLD_DEFAULT, "ame_vk_shim_lookup_buffer");
        if (!fnLookup) return false;

        AmeVkShimBufferInfo vInfo{}, iInfo{};
        if (!fnLookup(desc->vertex_vk_buffer, &vInfo) || !vInfo.valid || !vInfo.mtl_buffer) {
            return false;
        }

        id<MTLBuffer> vBuf = (__bridge id<MTLBuffer>)vInfo.mtl_buffer;
        std::vector<uint8_t> vBytes;
        if (!read_mtl_buffer_slice(vBuf, vInfo.mem_offset + desc->vertex_offset, desc->vertex_size, vBytes)) {
            return false;
        }

        SectionRecord rec{};
        rec.valid = true;
        rec.sx = desc->section_x;
        rec.sy = desc->section_y;
        rec.sz = desc->section_z;
        rec.mesh_version = desc->mesh_version;
        rec.vertex_vk_buffer = desc->vertex_vk_buffer;
        rec.vertex_offset = desc->vertex_offset;
        rec.vertex_size = desc->vertex_size;
        rec.index_vk_buffer = desc->index_vk_buffer;
        rec.index_offset = desc->index_offset;
        rec.index_size = desc->index_size;
        rec.upload_sync_value = desc->upload_sync_value;
        rec.mtl_vertex_mem_offset = vInfo.mem_offset;
        rec.vertex_crc32 = crc32_bytes(vBytes.data(), vBytes.size());
        if (vBytes.size() >= sizeof(float) * 3) {
            memcpy(rec.preview_xyz, vBytes.data(), sizeof(float) * 3);
        }

        if (desc->index_vk_buffer != 0 && desc->index_size > 0 && fnLookup(desc->index_vk_buffer, &iInfo) && iInfo.valid && iInfo.mtl_buffer) {
            id<MTLBuffer> iBuf = (__bridge id<MTLBuffer>)iInfo.mtl_buffer;
            std::vector<uint8_t> iBytes;
            if (read_mtl_buffer_slice(iBuf, iInfo.mem_offset + desc->index_offset, desc->index_size, iBytes)) {
                rec.mtl_index_mem_offset = iInfo.mem_offset;
                rec.index_crc32 = crc32_bytes(iBytes.data(), iBytes.size());
            }
        }

        pthread_mutex_lock(&g_m0_lock);
        if (!g_initial_section.valid) {
            g_initial_section = rec;
            NSLog(@"[M0Sidecar] Initial Section(%d,%d,%d) v=%u vOff=%llu vSize=%llu crc=0x%08x",
                  rec.sx, rec.sy, rec.sz, rec.mesh_version, rec.vertex_offset, rec.vertex_size, rec.vertex_crc32);
        } else if (!g_edited_section.valid &&
                   rec.sx == g_initial_section.sx &&
                   rec.sy == g_initial_section.sy &&
                   rec.sz == g_initial_section.sz &&
                   (rec.mesh_version > g_initial_section.mesh_version || rec.vertex_crc32 != g_initial_section.vertex_crc32)) {
            g_edited_section = rec;
            NSLog(@"[M0Sidecar] Re-uploaded Section(%d,%d,%d) v=%u -> v=%u crc=0x%08x -> 0x%08x",
                  rec.sx, rec.sy, rec.sz, g_initial_section.mesh_version, rec.mesh_version,
                  g_initial_section.vertex_crc32, rec.vertex_crc32);
        }
        pthread_mutex_unlock(&g_m0_lock);
        return true;
    }
}

EXPORT bool ame_m0_on_world_end(uint64_t frame_id) {
    @autoreleasepool {
        auto fnTarget   = (PFN_shim_get_primary_color_target_t)dlsym(RTLD_DEFAULT, "ame_vk_shim_get_primary_color_target");
        auto fnSync     = (PFN_shim_get_sync_event_t)dlsym(RTLD_DEFAULT, "ame_vk_shim_get_sync_event");
        auto fnNote     = (PFN_shim_note_sidecar_frame_t)dlsym(RTLD_DEFAULT, "ame_vk_shim_note_sidecar_frame");
        if (!fnTarget || !fnSync || !fnNote) return false;

        AmeVkShimImageInfo img{};
        if (!fnTarget(&img) || !img.valid || !img.mtl_texture) return false;

        void *rawEvent = nullptr;
        uint64_t sigVal = 0;
        if (!fnSync(&rawEvent, &sigVal) || !rawEvent) return false;

        pthread_mutex_lock(&g_m0_lock);
        if (!ensure_mtl4_runtime() || !g_marker_pso || !g_marker_arg_table || !g_marker_param_buf) {
            pthread_mutex_unlock(&g_m0_lock);
            return false;
        }

        id<MTLTexture> tex = (__bridge id<MTLTexture>)img.mtl_texture;
        id<MTLSharedEvent> ev = (__bridge id<MTLSharedEvent>)rawEvent;

        struct {
            uint32_t target_w, target_h;
            uint32_t origin_x, origin_y;
            uint32_t marker_size;
            uint32_t frame_id;
        } params = {
            (uint32_t)tex.width, (uint32_t)tex.height,
            16u, 16u, 64u, (uint32_t)(frame_id & 0xFFFFFFFFu)
        };
        memcpy(g_marker_param_buf.contents, &params, sizeof(params));

        uint32_t slot = (uint32_t)(g_q1_frame_idx % 3);
        g_q1_frame_idx++;
        id<MTL4CommandAllocator> alloc = g_alloc_q1[slot];
        [alloc reset];
        [g_cmd_q1 beginCommandBufferWithAllocator:alloc];
        if (g_ts_heap) [g_cmd_q1 writeTimestampIntoHeap:g_ts_heap atIndex:0];

        if (g_residency_set) {
            [g_residency_set addAllocation:tex];
            [g_residency_set commit];
            [g_cmd_q1 useResidencySet:g_residency_set];
        }

        [g_marker_arg_table setTexture:tex.gpuResourceID atIndex:0];
        [g_marker_arg_table setAddress:g_marker_param_buf.gpuAddress atIndex:0];

        id<MTL4ComputeCommandEncoder> enc = [g_cmd_q1 computeCommandEncoder];
        [enc setComputePipelineState:g_marker_pso];
        [enc setArgumentTable:g_marker_arg_table];
        [enc dispatchThreadgroups:MTLSizeMake(8, 8, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
        [enc endEncoding];

        if (g_ts_heap) [g_cmd_q1 writeTimestampIntoHeap:g_ts_heap atIndex:1];
        [g_cmd_q1 endCommandBuffer];

        id<MTL4CommandBuffer> cmds[1] = { g_cmd_q1 };
        [g_q1 commit:cmds count:1];
        [g_q1 signalEvent:ev value:sigVal];

        if (g_ts_heap && (frame_id % 30 == 1)) {
            NSData *tsData = [g_ts_heap resolveCounterRange:NSMakeRange(0, 2)];
            if (tsData && tsData.length >= sizeof(uint64_t) * 2) {
                const uint64_t *ts = (const uint64_t *)tsData.bytes;
                if (ts[1] >= ts[0]) g_last_marker_gpu_ticks = ts[1] - ts[0];
            }
        }

        fnNote(frame_id);
        g_last_world_end_frame_id = frame_id;
        g_marker_target_w = (uint32_t)tex.width;
        g_marker_target_h = (uint32_t)tex.height;
        g_marker_stamped_ok = true;
        g_marker_sync_event_ok = true;
        g_marker_sync_value = sigVal;
        g_marker_stamp_count++;
        pthread_mutex_unlock(&g_m0_lock);
        return true;
    }
}

EXPORT uint64_t ame_m0_bench_noop(uint64_t value) {
    return value ^ 0x9E3779B97F4A7C15ULL;
}

EXPORT void ame_m0_record_bridge_bench(const char *bridge_kind, uint32_t iterations, uint64_t elapsed_ns, bool ok) {
    pthread_mutex_lock(&g_m0_lock);
    BenchRecord rec{ true, iterations, elapsed_ns, ok };
    if (bridge_kind && strcmp(bridge_kind, "ffm") == 0) {
        g_ffm_bench = rec;
    } else {
        g_jni_bench = rec;
    }
    pthread_mutex_unlock(&g_m0_lock);
}

EXPORT bool ame_m0_flush_report(const char *output_path) {
    @autoreleasepool {
        if (!output_path || output_path[0] == '\0') {
            output_path = getenv("AMETHYST_M0_REPORT_PATH");
        }
        if (!output_path || output_path[0] == '\0') return false;

        AmeProbeResult probe{};
        ame_probe(&probe);

        AmeVkShimStats stats{};
        auto fnStats = (PFN_shim_get_stats_t)dlsym(RTLD_DEFAULT, "ame_vk_shim_get_stats");
        if (fnStats) fnStats(&stats);

        pthread_mutex_lock(&g_m0_lock);
        bool gate1_game_vk = (stats.game_vk_device_ok == 1) &&
                             (stats.vk_ext_metal_objects_enabled == 1) &&
                             (stats.created_metal_textures > 0);
        bool gate2_section = g_initial_section.valid;
        bool gate3_frame   = g_marker_stamped_ok && g_marker_sync_event_ok &&
                             (stats.present_frame_count > 0) &&
                             (stats.last_present_frame_id > 0);
        const char *interopStatus = (gate1_game_vk && gate2_section && gate3_frame) ? "PASS" : "PENDING";

        NSDictionary *report = @{
            @"abi_version": @(AME_SIDECAR_ABI_VERSION),
            @"game_interop_status": @(interopStatus),
            @"provenance": @{
                @"air_commit": @(probe.air_commit),
                @"sidecar_commit": @(probe.sidecar_commit),
                @"moltenvk_version": @(probe.mvk_version),
                @"mtl4_init_error": g_mtl4_init_error ?: @""
            },
            @"capabilities": @{
                @"tier": @(probe.tier),
                @"supports_apple9": @(probe.supports_apple9 == 1),
                @"supports_metal4": @(probe.supports_metal4 == 1),
                @"supports_raytracing": @(probe.supports_raytracing == 1),
                @"supports_temporal_scaler": @(probe.supports_temporal_scaler == 1),
                @"supports_temporal_denoised_scaler": @(probe.supports_temporal_denoised_scaler == 1),
                @"temporal_min_scale": @(probe.temporal_min_scale),
                @"temporal_max_scale": @(probe.temporal_max_scale),
                @"denoised_min_scale": @(probe.denoised_min_scale),
                @"denoised_max_scale": @(probe.denoised_max_scale)
            },
            @"memory_and_entitlements": @{
                @"has_increased_memory_limit": @(probe.has_increased_mem_ent == 1),
                @"os_proc_available_memory_bytes": @(probe.avail_mem_bytes),
                @"phys_footprint_bytes": @(probe.phys_footprint_bytes),
                @"metal_current_allocated_bytes": @(probe.metal_allocated_bytes),
                @"jvm_max_heap_bytes": @(g_host_info.jvm_max_heap_bytes)
            },
            @"bridge_benchmark": @{
                @"ffm": @{
                    @"tested": @(g_ffm_bench.valid),
                    @"ok": @(g_ffm_bench.ok),
                    @"iterations": @(g_ffm_bench.iterations),
                    @"elapsed_ns": @(g_ffm_bench.elapsed_ns)
                },
                @"jni": @{
                    @"tested": @(g_jni_bench.valid),
                    @"ok": @(g_jni_bench.ok),
                    @"iterations": @(g_jni_bench.iterations),
                    @"elapsed_ns": @(g_jni_bench.elapsed_ns)
                }
            },
            @"vulkan_shim": @{
                @"game_vk_device_ok": @(stats.game_vk_device_ok == 1),
                @"vk_ext_metal_objects_enabled": @(stats.vk_ext_metal_objects_enabled == 1),
                @"allocated_metal_buffers": @(stats.allocated_metal_buffers),
                @"bound_vk_buffers": @(stats.bound_vk_buffers),
                @"created_metal_textures": @(stats.created_metal_textures),
                @"created_shared_events": @(stats.created_shared_events),
                @"queue_submit_count": @(stats.queue_submit_count),
                @"present_frame_count": @(stats.present_frame_count),
                @"last_present_frame_id": @(stats.last_present_frame_id),
                @"enabled_extensions": @(stats.enabled_extensions_csv)
            },
            @"section_validation": @{
                @"initial": @{
                    @"valid": @(g_initial_section.valid),
                    @"section": @[@(g_initial_section.sx), @(g_initial_section.sy), @(g_initial_section.sz)],
                    @"mesh_version": @(g_initial_section.mesh_version),
                    @"vertex_offset": @(g_initial_section.vertex_offset),
                    @"vertex_size": @(g_initial_section.vertex_size),
                    @"mtl_vertex_mem_offset": @(g_initial_section.mtl_vertex_mem_offset),
                    @"vertex_crc32": [NSString stringWithFormat:@"0x%08x", g_initial_section.vertex_crc32],
                    @"index_crc32": [NSString stringWithFormat:@"0x%08x", g_initial_section.index_crc32],
                    @"upload_sync_value": @(g_initial_section.upload_sync_value),
                    @"preview_xyz": @[@(g_initial_section.preview_xyz[0]), @(g_initial_section.preview_xyz[1]), @(g_initial_section.preview_xyz[2])]
                },
                @"after_block_edit": @{
                    @"valid": @(g_edited_section.valid),
                    @"section": @[@(g_edited_section.sx), @(g_edited_section.sy), @(g_edited_section.sz)],
                    @"mesh_version": @(g_edited_section.mesh_version),
                    @"vertex_crc32": [NSString stringWithFormat:@"0x%08x", g_edited_section.vertex_crc32]
                }
            },
            @"same_frame_roundtrip": @{
                @"marker_stamped_ok": @(g_marker_stamped_ok),
                @"marker_sync_event_ok": @(g_marker_sync_event_ok),
                @"marker_stamp_count": @(g_marker_stamp_count),
                @"last_world_end_frame_id": @(g_last_world_end_frame_id),
                @"last_present_frame_id": @(stats.last_present_frame_id),
                @"marker_sync_value": @(g_marker_sync_value),
                @"target_size": @[@(g_marker_target_w), @(g_marker_target_h)],
                @"last_marker_gpu_ticks": @(g_last_marker_gpu_ticks)
            }
        };
        pthread_mutex_unlock(&g_m0_lock);

        NSError *err = nil;
        NSData *json = [NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted error:&err];
        if (!json) return false;

        int fd = open(output_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (fd < 0) return false;
        ssize_t written = write(fd, json.bytes, json.length);
        fsync(fd);
        close(fd);
        return written == (ssize_t)json.length;
    }
}

/* JNI sibling bindings sharing the exact same C ABI */
EXPORT jboolean Java_dev_amethyst_rt_SidecarJniBridge_nativeProbe(JNIEnv *env, jclass cls, jbyteArray outBytes) {
    (void)cls;
    AmeProbeResult res{};
    if (!ame_probe(&res)) return 0;
    if (env && outBytes) {
        jsize len = env->GetArrayLength(outBytes);
        if (len >= (jsize)sizeof(res)) {
            env->SetByteArrayRegion(outBytes, 0, sizeof(res), (const jbyte *)&res);
        }
    }
    return 1;
}

EXPORT jboolean Java_dev_amethyst_rt_SidecarJniBridge_nativeInitHost(
    JNIEnv *env, jclass cls, jint outW, jint outH, jfloat scale, jlong maxHeap)
{
    (void)env; (void)cls;
    AmeHostSurfaceInfo info{};
    info.abi_version = AME_SIDECAR_ABI_VERSION;
    info.output_width = (uint32_t)outW;
    info.output_height = (uint32_t)outH;
    info.render_scale = scale;
    info.jvm_max_heap_bytes = (uint64_t)maxHeap;
    return ame_m0_init_host(&info) ? 1 : 0;
}

EXPORT jboolean Java_dev_amethyst_rt_SidecarJniBridge_nativeRecordSectionUpload(
    JNIEnv *env, jclass cls,
    jint sx, jint sy, jint sz, jint meshVer,
    jlong vBuf, jlong vOff, jlong vSize,
    jlong iBuf, jlong iOff, jlong iSize, jlong syncVal)
{
    (void)env; (void)cls;
    AmeSectionUploadDesc d{};
    d.section_x = sx;
    d.section_y = sy;
    d.section_z = sz;
    d.mesh_version = (uint32_t)meshVer;
    d.vertex_vk_buffer = (uint64_t)vBuf;
    d.vertex_offset = (uint64_t)vOff;
    d.vertex_size = (uint64_t)vSize;
    d.index_vk_buffer = (uint64_t)iBuf;
    d.index_offset = (uint64_t)iOff;
    d.index_size = (uint64_t)iSize;
    d.upload_sync_value = (uint64_t)syncVal;
    return ame_m0_record_section_upload(&d) ? 1 : 0;
}

EXPORT jboolean Java_dev_amethyst_rt_SidecarJniBridge_nativeOnWorldEnd(JNIEnv *env, jclass cls, jlong frameId) {
    (void)env; (void)cls;
    return ame_m0_on_world_end((uint64_t)frameId) ? 1 : 0;
}

EXPORT jlong Java_dev_amethyst_rt_SidecarJniBridge_nativeBenchNoop(JNIEnv *env, jclass cls, jlong val) {
    (void)env; (void)cls;
    return (jlong)ame_m0_bench_noop((uint64_t)val);
}

EXPORT void Java_dev_amethyst_rt_SidecarJniBridge_nativeRecordBridgeBench(
    JNIEnv *env, jclass cls, jstring kind, jint iterations, jlong elapsedNs, jboolean ok)
{
    (void)cls;
    const char *ckind = (env && kind) ? env->GetStringUTFChars(kind, nullptr) : "jni";
    ame_m0_record_bridge_bench(ckind, (uint32_t)iterations, (uint64_t)elapsedNs, ok != 0);
    if (env && kind && ckind) env->ReleaseStringUTFChars(kind, ckind);
}

EXPORT jboolean Java_dev_amethyst_rt_SidecarJniBridge_nativeFlushReport(JNIEnv *env, jclass cls, jstring path) {
    (void)cls;
    if (!env || !path) return ame_m0_flush_report(nullptr) ? 1 : 0;
    const char *cpath = env->GetStringUTFChars(path, nullptr);
    bool ok = ame_m0_flush_report(cpath);
    if (cpath) env->ReleaseStringUTFChars(path, cpath);
    return ok ? 1 : 0;
}

} // extern "C"
