#pragma once

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define AME_SIDECAR_ABI_VERSION 1u

typedef enum {
    AME_RT_TIER_UNSUPPORTED = 0,
    AME_RT_TIER_UPSCALER    = 1,
    AME_RT_TIER_FULL_RT     = 2,
} AmeRtTier;

typedef struct {
    uint32_t abi_version;
    uint32_t tier; /* AmeRtTier */
    uint8_t  supports_apple9;
    uint8_t  supports_metal4;
    uint8_t  supports_raytracing;
    uint8_t  supports_temporal_scaler;
    uint8_t  supports_temporal_denoised_scaler;
    uint8_t  has_increased_mem_ent;
    uint8_t  reserved0[2];
    float    temporal_min_scale;
    float    temporal_max_scale;
    float    denoised_min_scale;
    float    denoised_max_scale;
    uint64_t avail_mem_bytes;
    uint64_t phys_footprint_bytes;
    uint64_t metal_allocated_bytes;
    char     air_commit[48];
    char     sidecar_commit[48];
    char     mvk_version[24];
} AmeProbeResult;

typedef struct {
    uint32_t abi_version;
    uint32_t reserved0;
    uint32_t output_width;
    uint32_t output_height;
    float    render_scale;
    uint32_t has_increased_mem_ent;
    void    *metal_layer;
    uint64_t jvm_max_heap_bytes;
} AmeHostSurfaceInfo;

typedef struct {
    int32_t  section_x;
    int32_t  section_y;
    int32_t  section_z;
    uint32_t mesh_version;
    uint64_t vertex_vk_buffer;
    uint64_t vertex_offset;
    uint64_t vertex_size;
    uint64_t index_vk_buffer;
    uint64_t index_offset;
    uint64_t index_size;
    uint64_t upload_sync_value;
} AmeSectionUploadDesc;

typedef struct {
    void    *mtl_buffer; /* __unsafe_unretained id<MTLBuffer> */
    uint64_t mem_offset;
    uint64_t buffer_size;
    uint64_t vk_memory;
    uint32_t valid;
    uint32_t reserved0;
} AmeVkShimBufferInfo;

typedef struct {
    void    *mtl_texture; /* __unsafe_unretained id<MTLTexture> */
    uint32_t width;
    uint32_t height;
    uint32_t vk_format;
    uint32_t usage;
    uint8_t  is_swapchain;
    uint8_t  valid;
    uint8_t  reserved0[2];
} AmeVkShimImageInfo;

typedef struct {
    void    *mtl_shared_event; /* __unsafe_unretained id<MTLSharedEvent> */
    uint32_t valid;
    uint32_t reserved0;
} AmeVkShimSemaphoreInfo;

typedef struct {
    uint32_t abi_version;
    uint8_t  game_vk_device_ok;
    uint8_t  vk_ext_metal_objects_enabled;
    uint8_t  reserved0[2];
    uint64_t allocated_metal_buffers;
    uint64_t bound_vk_buffers;
    uint64_t created_metal_textures;
    uint64_t created_shared_events;
    uint64_t queue_submit_count;
    uint64_t present_frame_count;
    uint64_t last_present_frame_id;
    char     enabled_extensions_csv[2048];
} AmeVkShimStats;

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L && !defined(__cplusplus)
_Static_assert(sizeof(AmeProbeResult) == 176, "AmeProbeResult size mismatch");
_Static_assert(sizeof(AmeHostSurfaceInfo) == 40, "AmeHostSurfaceInfo size mismatch");
_Static_assert(sizeof(AmeSectionUploadDesc) == 72, "AmeSectionUploadDesc size mismatch");
#endif

/* Exported by libamethyst_vulkan_shim.dylib */
bool ame_vk_shim_lookup_buffer(uint64_t vk_buffer, AmeVkShimBufferInfo *out_info);
bool ame_vk_shim_lookup_image(uint64_t vk_image, AmeVkShimImageInfo *out_info);
bool ame_vk_shim_lookup_semaphore(uint64_t vk_semaphore, AmeVkShimSemaphoreInfo *out_info);
bool ame_vk_shim_get_stats(AmeVkShimStats *out_stats);
bool ame_vk_shim_get_primary_color_target(AmeVkShimImageInfo *out_info);
bool ame_vk_shim_get_current_swapchain_image(AmeVkShimImageInfo *out_info);
bool ame_vk_shim_get_sync_event(void **out_mtl_shared_event, uint64_t *out_next_value);
void ame_vk_shim_note_sidecar_frame(uint64_t frame_id);

/* Exported by libamethyst_metal4_rt.dylib */
bool     ame_probe(AmeProbeResult *out_result);
bool     ame_m0_init_host(const AmeHostSurfaceInfo *host_info);
bool     ame_m0_record_section_upload(const AmeSectionUploadDesc *desc);
bool     ame_m0_on_world_end(uint64_t frame_id);
uint64_t ame_m0_bench_noop(uint64_t value);
void     ame_m0_record_bridge_bench(const char *bridge_kind, uint32_t iterations, uint64_t elapsed_ns, bool ok);
bool     ame_m0_flush_report(const char *output_path);

#ifdef __cplusplus
}
#endif
