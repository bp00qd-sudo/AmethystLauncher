#ifndef AMETHYST_METAL4_HOST_ABI_H
#define AMETHYST_METAL4_HOST_ABI_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define AME_SIDECAR_ABI_VERSION 1u

// Pure C mirror of AmeProbeResult in metal4-sidecar/include/amethyst_sidecar_abi.h.
// Zero Metal or Metal 4 framework types here so the iOS 14.0 host never pulls
// MTL4 headers or symbols.
typedef struct AmeHostProbeResult {
    uint32_t abi_version;
    uint32_t tier; /* 0=UNSUPPORTED, 1=UPSCALER, 2=FULL_RT */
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
} AmeHostProbeResult;

_Static_assert(sizeof(AmeHostProbeResult) == 176, "AmeHostProbeResult must match AmeProbeResult (176 bytes)");

// Ensures libamethyst_metal4_rt.dylib is dlopen'd on iOS 26+ and runs ame_probe().
// Returns false cleanly without failing on iOS < 26 or if the sidecar is absent.
bool ame_m0_host_ensure_loaded(void);

// Returns a copy of the cached probe result if loaded, else false.
bool ame_m0_host_get_probe(AmeHostProbeResult *out_result);

// Binds the host CAMetalLayer (passed as opaque pointer) and triggers
// ame_m0_init_host in libamethyst_metal4_rt.dylib (iOS 26+ only).
bool ame_m0_host_init_layer(void *ca_metal_layer);

// Installs low-memory & thermal state observers for telemetry logging.
void ame_m0_host_install_observers(void);

// Resolves which Vulkan library name should be loaded at runtime:
// returns "libamethyst_vulkan_shim.dylib" if bundled in Frameworks and not disabled
// via AMETHYST_DISABLE_VK_SHIM=1, otherwise falls back to "libMoltenVK.dylib".
const char *ame_resolve_vulkan_lib_name(void);

#ifdef __cplusplus
}
#endif

#endif // AMETHYST_METAL4_HOST_ABI_H
