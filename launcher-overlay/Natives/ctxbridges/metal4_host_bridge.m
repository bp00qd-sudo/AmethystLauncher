#import "metal4_host_abi.h"
#import "../LauncherPreferences.h"
#import "../utils.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <pthread.h>
#include <string.h>
#include <strings.h>

// Exact byte-for-byte mirror of AmeHostSurfaceInfo in amethyst_sidecar_abi.h.
typedef struct AmeHostSurfaceInfoRaw {
    uint32_t abi_version;
    uint32_t reserved0;
    uint32_t output_width;
    uint32_t output_height;
    float    render_scale;
    uint32_t has_increased_mem_ent;
    void    *metal_layer;
    uint64_t jvm_max_heap_bytes;
} AmeHostSurfaceInfoRaw;

_Static_assert(sizeof(AmeHostSurfaceInfoRaw) == 40, "AmeHostSurfaceInfoRaw must match AmeHostSurfaceInfo (40 bytes)");

typedef bool (*AmeProbeFn)(AmeHostProbeResult *out_result);
typedef bool (*AmeM0InitHostFn)(const AmeHostSurfaceInfoRaw *host_info);

static pthread_mutex_t g_m4_host_lock = PTHREAD_MUTEX_INITIALIZER;
static void *g_m4_sidecar_handle = NULL;
static AmeProbeFn g_m4_probe_fn = NULL;
static AmeM0InitHostFn g_m4_init_host_fn = NULL;
static bool g_m4_probe_valid = false;
static AmeHostProbeResult g_m4_cached_probe;
static bool g_m4_observers_installed = false;
static dispatch_source_t g_m4_mem_pressure_src = nil;

static bool ame_m0_is_disabled_by_env(void) {
    const char *v = getenv("AMETHYST_DISABLE_METAL4_SIDECAR");
    return v && v[0] == '1';
}

const char *ame_resolve_vulkan_lib_name(void) {
    const char *driver = RENDERER_NAME_VULKAN;
    if (@available(iOS 26.0, *)) {
        NSString *pinnedDriver = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"libMoltenVK_142.dylib"];
        if ([NSFileManager.defaultManager fileExistsAtPath:pinnedDriver]) {
            driver = "libMoltenVK_142.dylib";
        }
    }
    const char *enableShim = getenv("AMETHYST_ENABLE_M0_VK_SHIM");
    const char *disableShim = getenv("AMETHYST_DISABLE_VK_SHIM");
    if (!enableShim || strcmp(enableShim, "1") != 0 || (disableShim && disableShim[0] == '1')) {
        return driver;
    }
    NSString *shimPath = [NSBundle.mainBundle.bundlePath
        stringByAppendingPathComponent:@"Frameworks/libamethyst_vulkan_shim.dylib"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:shimPath]) {
        return RENDERER_NAME_VULKAN_SHIM;
    }
    return driver;
}

void ame_m0_host_install_observers(void) {
    pthread_mutex_lock(&g_m4_host_lock);
    if (g_m4_observers_installed) {
        pthread_mutex_unlock(&g_m4_host_lock);
        return;
    }
    g_m4_observers_installed = true;
    pthread_mutex_unlock(&g_m4_host_lock);

    if (@available(iOS 11.0, *)) {
        [[NSNotificationCenter defaultCenter]
            addObserverForName:NSProcessInfoThermalStateDidChangeNotification
                        object:nil
                         queue:nil
                    usingBlock:^(NSNotification * _Nonnull note) {
            NSProcessInfoThermalState st = NSProcessInfo.processInfo.thermalState;
            NSLog(@"[Metal4Host] Thermal state changed -> %ld", (long)st);
        }];
    }

    dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
    g_m4_mem_pressure_src = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_MEMORYPRESSURE,
        0,
        DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL,
        q);
    if (g_m4_mem_pressure_src) {
        dispatch_source_set_event_handler(g_m4_mem_pressure_src, ^{
            unsigned long flags = dispatch_source_get_data(g_m4_mem_pressure_src);
            NSLog(@"[Metal4Host] Memory pressure signal flags=0x%lx", flags);
        });
        dispatch_resume(g_m4_mem_pressure_src);
    }
}

bool ame_m0_host_ensure_loaded(void) {
    if (ame_m0_is_disabled_by_env()) {
        NSLog(@"[Metal4Host] Disabled by AMETHYST_DISABLE_METAL4_SIDECAR=1");
        return false;
    }

    ame_m0_host_install_observers();

    if (@available(iOS 26.0, *)) {
        pthread_mutex_lock(&g_m4_host_lock);
        if (g_m4_sidecar_handle != NULL && g_m4_probe_valid) {
            pthread_mutex_unlock(&g_m4_host_lock);
            return true;
        }

        NSString *rtPath = [NSBundle.mainBundle.bundlePath
            stringByAppendingPathComponent:@"Frameworks/libamethyst_metal4_rt.dylib"];
        if (![[NSFileManager defaultManager] fileExistsAtPath:rtPath]) {
            pthread_mutex_unlock(&g_m4_host_lock);
            NSLog(@"[Metal4Host] Sidecar not bundled at %@ (skipping)", rtPath);
            return false;
        }

        if (g_m4_sidecar_handle == NULL) {
            g_m4_sidecar_handle = dlopen(rtPath.UTF8String, RTLD_LOCAL);
            if (!g_m4_sidecar_handle) {
                const char *err = dlerror();
                pthread_mutex_unlock(&g_m4_host_lock);
                NSLog(@"[Metal4Host] dlopen(libamethyst_metal4_rt.dylib) failed: %s", err ?: "unknown");
                return false;
            }
        }

        g_m4_probe_fn = (AmeProbeFn)dlsym(g_m4_sidecar_handle, "ame_probe");
        g_m4_init_host_fn = (AmeM0InitHostFn)dlsym(g_m4_sidecar_handle, "ame_m0_init_host");
        if (!g_m4_probe_fn || !g_m4_init_host_fn) {
            pthread_mutex_unlock(&g_m4_host_lock);
            NSLog(@"[Metal4Host] Missing ABI symbols in libamethyst_metal4_rt.dylib");
            return false;
        }

        AmeHostProbeResult probe;
        memset(&probe, 0, sizeof(probe));
        bool ok = g_m4_probe_fn(&probe);
        if (ok && probe.abi_version == AME_SIDECAR_ABI_VERSION) {
            g_m4_cached_probe = probe;
            g_m4_probe_valid = true;
        }
        pthread_mutex_unlock(&g_m4_host_lock);

        NSLog(@"[Metal4Host] Sidecar loaded: ok=%d tier=%u apple9=%u metal4=%u rt=%u tscaler=%u denoiser=%u mvk=%s sidecar=%s",
              ok, probe.tier, probe.supports_apple9, probe.supports_metal4,
              probe.supports_raytracing, probe.supports_temporal_scaler,
              probe.supports_temporal_denoised_scaler, probe.mvk_version, probe.sidecar_commit);
        return ok && g_m4_probe_valid;
    } else {
        NSLog(@"[Metal4Host] OS < iOS 26.0 -> Metal 4 sidecar gated off cleanly");
        return false;
    }
}

bool ame_m0_host_get_probe(AmeHostProbeResult *out_result) {
    if (!out_result) return false;
    pthread_mutex_lock(&g_m4_host_lock);
    bool valid = g_m4_probe_valid;
    if (valid) {
        *out_result = g_m4_cached_probe;
    }
    pthread_mutex_unlock(&g_m4_host_lock);
    return valid;
}

bool ame_m0_host_init_layer(void *ca_metal_layer) {
    if (!ca_metal_layer) return false;
    if (!ame_m0_host_ensure_loaded()) return false;

    CAMetalLayer *layer = (__bridge CAMetalLayer *)ca_metal_layer;
    CGSize ds = layer.drawableSize;
    CGFloat scale = layer.contentsScale > 0 ? layer.contentsScale : 1.0;

    AmeHostSurfaceInfoRaw info;
    memset(&info, 0, sizeof(info));
    info.abi_version = AME_SIDECAR_ABI_VERSION;
    info.output_width = ds.width > 0 ? (uint32_t)ds.width : 0;
    info.output_height = ds.height > 0 ? (uint32_t)ds.height : 0;
    info.render_scale = (float)scale;
    info.has_increased_mem_ent = getEntitlementValue(@"com.apple.developer.kernel.increased-memory-limit") ? 1u : 0u;
    info.metal_layer = ca_metal_layer;
    info.jvm_max_heap_bytes = 0;

    pthread_mutex_lock(&g_m4_host_lock);
    AmeM0InitHostFn initFn = g_m4_init_host_fn;
    pthread_mutex_unlock(&g_m4_host_lock);

    if (!initFn) return false;
    bool ok = initFn(&info);
    NSLog(@"[Metal4Host] ame_m0_init_host(layer=%p %ux%u scale=%.2f incMem=%u) -> %d",
          ca_metal_layer, info.output_width, info.output_height, (double)scale,
          info.has_increased_mem_ent, ok);
    return ok;
}
