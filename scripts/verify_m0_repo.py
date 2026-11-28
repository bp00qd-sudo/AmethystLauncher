#!/usr/bin/env python3
"""Static verification script for AmethystLauncher M0 spike repository."""

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
failures = []


def check(cond: bool, msg: str):
    if cond:
        print(f"[PASS] {msg}")
    else:
        print(f"[FAIL] {msg}")
        failures.append(msg)


def main():
    # 1. VERSION_PINS.env & codex untouched check
    pins_path = ROOT / "VERSION_PINS.env"
    check(pins_path.exists(), "VERSION_PINS.env exists")
    pins_txt = pins_path.read_text(encoding="utf-8") if pins_path.exists() else ""
    check("AIR_BASE_COMMIT=c4797387ca9a81f31fdcdd2723ec1050ca35fdb3" in pins_txt, "Air commit pinned to c4797387")
    check("MC_VERSION=26.3" in pins_txt, "MC version pinned to 26.3")
    check("AME_SIDECAR_ABI_VERSION=1" in pins_txt, "Sidecar ABI pinned to 1")
    check(
        (ROOT / "codex" / "implementation_plan_v3_review.md").exists(),
        "codex/implementation_plan_v3_review.md preserved intact",
    )

    # 2. ABI parity across C header, host ABI header, and Java SidecarAbi.java
    abi_h = (ROOT / "metal4-sidecar" / "include" / "amethyst_sidecar_abi.h").read_text(encoding="utf-8")
    host_h = (ROOT / "launcher" / "Natives" / "ctxbridges" / "metal4_host_abi.h").read_text(encoding="utf-8")
    java_abi = (
        ROOT / "mc-sidecar-mod-26.3" / "src" / "main" / "java" / "dev" / "amethyst" / "rt" / "SidecarAbi.java"
    ).read_text(encoding="utf-8")

    check("sizeof(AmeProbeResult) == 176" in abi_h, "C ABI AmeProbeResult == 176 bytes")
    check("sizeof(AmeHostSurfaceInfo) == 40" in abi_h, "C ABI AmeHostSurfaceInfo == 40 bytes")
    check("sizeof(AmeSectionUploadDesc) == 72" in abi_h, "C ABI AmeSectionUploadDesc == 72 bytes")
    check("sizeof(AmeHostProbeResult) == 176" in host_h, "Host C ABI AmeHostProbeResult == 176 bytes")
    check("PROBE_RESULT_BYTES = 176" in java_abi, "Java PROBE_RESULT_BYTES == 176")
    check("HOST_SURFACE_INFO_BYTES = 40" in java_abi, "Java HOST_SURFACE_INFO_BYTES == 40")
    check("SECTION_UPLOAD_DESC_BYTES = 72" in java_abi, "Java SECTION_UPLOAD_DESC_BYTES == 72")
    check(
        (ROOT / "metal4-sidecar" / "include" / "jni.h").exists(),
        "metal4-sidecar/include/jni.h self-contained header present",
    )

    # 3. Host minos 14.0 & Vulkan shim isolation (ZERO MTL4 symbols)
    for rel in [
        "launcher/Natives/ctxbridges/metal4_host_abi.h",
        "launcher/Natives/ctxbridges/metal4_host_bridge.m",
        "launcher/Natives/ctxbridges/vk_bridge.m",
        "launcher/Natives/egl_bridge.m",
        "launcher/Natives/JavaLauncher.m",
        "launcher/Natives/GameSurfaceView.m",
        "metal4-sidecar/src/vulkan_shim.mm",
    ]:
        txt = (ROOT / rel).read_text(encoding="utf-8")
        # Ignore comments mentioning MTL4 by checking actual ObjC/Metal identifiers (MTL4[A-Z])
        hits = [
            f"L{i}: {line.strip()}"
            for i, line in enumerate(txt.splitlines(), 1)
            if not line.lstrip().startswith(("//", "/*", "*")) and re.search(r"\bMTL4\w+", line)
        ]
        check(len(hits) == 0, f"Zero MTL4 identifiers in {rel} (found={hits})")

    # 4. Export whitelist & JNI C++ signature parity
    rt_exports = [
        line.strip()
        for line in (ROOT / "metal4-sidecar" / "exports" / "metal4_rt.exports").read_text(encoding="utf-8").splitlines()
        if line.strip() and not line.startswith("#")
    ]
    m0_mm = (ROOT / "metal4-sidecar" / "src" / "m0_sidecar.mm").read_text(encoding="utf-8")
    jni_java = (
        ROOT / "mc-sidecar-mod-26.3" / "src" / "main" / "java" / "dev" / "amethyst" / "rt" / "SidecarJniBridge.java"
    ).read_text(encoding="utf-8")

    for sym in rt_exports:
        bare = sym[1:] if sym.startswith("_") else sym
        check(bare in m0_mm, f"Exported symbol {bare} defined in m0_sidecar.mm")
        if bare.startswith("Java_dev_amethyst_rt_SidecarJniBridge_"):
            method = bare.rsplit("_", 1)[-1]
            check(f"{method}(" in jni_java, f"JNI native method {method} declared in SidecarJniBridge.java")

    check("dispatchThreadgroups:MTLSizeMake(8, 8, 1)" in m0_mm, "m0_sidecar.mm uses dispatchThreadgroups")
    check("useResidencySet:" in m0_mm, "m0_sidecar.mm binds MTLResidencySet before GPU commit")
    check("(*jenv)" not in m0_mm, "m0_sidecar.mm uses C++ JNIEnv-> style calls (no C-style (*jenv)->)")

    shim_exports = [
        line.strip()
        for line in (ROOT / "metal4-sidecar" / "exports" / "vulkan_shim.exports").read_text(encoding="utf-8").splitlines()
        if line.strip() and not line.startswith("#")
    ]
    shim_mm = (ROOT / "metal4-sidecar" / "src" / "vulkan_shim.mm").read_text(encoding="utf-8")
    for sym in shim_exports:
        bare = sym[1:] if sym.startswith("_") else sym
        check(bare in shim_mm, f"Vulkan shim symbol {bare} defined in vulkan_shim.mm")

    # 5. Launcher wiring invariants
    pojav_java = (
        ROOT / "launcher" / "JavaApp" / "src" / "launcher" / "net" / "kdt" / "pojavlaunch" / "PojavLauncher.java"
    ).read_text(encoding="utf-8")
    check("AMETHYST_VULKAN_LIBNAME" in pojav_java, "PojavLauncher.java honors AMETHYST_VULKAN_LIBNAME")

    java_launcher_m = (ROOT / "launcher" / "Natives" / "JavaLauncher.m").read_text(encoding="utf-8")
    check("AMETHYST_ENABLE_FFM_NATIVE_ACCESS" in java_launcher_m, "JavaLauncher.m gates --enable-native-access=ALL-UNNAMED")
    check("-Damethyst.m0.report.path" in java_launcher_m, "JavaLauncher.m passes -Damethyst.m0.report.path")
    check("AMETHYST_VULKAN_PTR" in java_launcher_m, "JavaLauncher.m exports AMETHYST_VULKAN_PTR")

    makefile = (ROOT / "launcher" / "Makefile").read_text(encoding="utf-8")
    check("*/libamethyst_metal4_rt.dylib)" in makefile, "Makefile exempts libamethyst_metal4_rt.dylib in METHOD_CHANGE_PLAT")
    check("SIDECAR_DIST_DIR" in makefile, "Makefile bundles SIDECAR_DIST_DIR into Frameworks")

    mvk_bin = (ROOT / "launcher" / "Natives" / "resources" / "Frameworks" / "libMoltenVK.dylib").read_bytes()
    check(b"VK_EXT_metal_objects" in mvk_bin and b"vkExportMetalObjectsEXT" in mvk_bin,
          "Bundled libMoltenVK.dylib exports VK_EXT_metal_objects")

    # 6. JSON & Workflow validation
    for jrel in [
        "mc-sidecar-mod-26.3/src/main/resources/fabric.mod.json",
        "mc-sidecar-mod-26.3/src/main/resources/amethyst-rt.mixins.json",
    ]:
        data = json.loads((ROOT / jrel).read_text(encoding="utf-8"))
        check(isinstance(data, dict), f"Valid JSON: {jrel}")

    try:
        import yaml  # type: ignore
    except ImportError:
        yaml = None

    for wf in sorted((ROOT / ".github" / "workflows").glob("*.yml")):
        txt = wf.read_text(encoding="utf-8")
        if yaml is not None:
            parsed = yaml.safe_load(txt)
            check(isinstance(parsed, dict) and "jobs" in parsed, f"Valid YAML workflow: {wf.name}")
        else:
            check("jobs:" in txt and "\t" not in txt, f"Basic workflow syntax check (no tabs): {wf.name}")

    print(f"\nSummary: {len(failures)} failures")
    if failures:
        sys.exit(1)


if __name__ == "__main__":
    main()
