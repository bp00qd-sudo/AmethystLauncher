# Amethyst iOS Metal 4 Hardware Ray Tracing & MetalFX Monorepo

基于 **MC 26.3+ Vulkan 主干 + 原生 Metal 4 Sidecar（硬件光追 / `MTL4FXTemporalDenoisedScaler`）+ 地形主光线直出 G-Buffer** 架构的 iOS 26+ 工作区（面向 A18 标准版 60Hz / 8GB 及以上 Apple9+ 设备，使用 GitHub Actions `macos-26` 编译）。

## 锁定基线 (`VERSION_PINS.env`)

| 组件 | 锁定版本 / Commit |
| :--- | :--- |
| 启动器基线 (`launcher/`) | `herbrine8403/Amethyst-iOS-MyRemastered` @ `c4797387ca9a81f31fdcdd2723ec1050ca35fdb3` |
| Vulkan 驱动基线 | `MoltenVK v1.4.2` |
| Minecraft 目标版本 | `26.3`（Fabric Loader `0.19.5`） |
| Sidecar ABI 版本 | `AME_SIDECAR_ABI_VERSION=1` |

## 目录结构

- `launcher/` — Air iOS 启动器基线（含 `Prisma` 后台驻车、Vulkan Dispatch Shim 路由、`@available(iOS 26)` 隔离探测）
- `metal4-sidecar/` — 原生旁路库：
  - `libamethyst_vulkan_shim.dylib`（`minos 14.0`，零 `MTL4` 符号，包装 MoltenVK v1.4.2 并注入 `VK_EXT_metal_objects`）
  - `libamethyst_metal4_rt.dylib`（`minos 26.0`，Metal 4 硬件探测、M0 真实游戏互操作探针、FFM/JNI 双桥接）
  - `shaders/m0_marker.metal` -> `m0_marker.metallib`（`-std=metal4.0`）
- `mc-sidecar-mod-26.3/` — MC 26.3 极薄 Fabric/Mixin 桥 + JUnit 5 单元测试
- `.github/workflows/` — 3 条确定性 CI 流水线（`metal4-sidecar.yml`、`mc-sidecar-mod.yml`、`launcher-ipa.yml`）
- `codex/` — 架构审核记录（只读保留）

## M0a 真机验证

CI 在 `macos-26` 上使用 Xcode 26.2 和 iOS 26.2 SDK。`metal4-sidecar` 工作流上传独立的未签名诊断 IPA。`launcher-ipa` 构建 Air overlay，iOS 26 的 Vulkan 路径选择随包分发的 MoltenVK v1.4.2。`mc-sidecar-mod` 构建 Minecraft 26.3 诊断模组。

在 macOS 上可以独立构建探针。

```sh
bash scripts/select_xcode_26_2.sh
python3 scripts/m0a_baseline.py --download depends/m0a
bash metal4-sidecar/m0a/build_ios.sh artifacts/m0a depends/m0a/MoltenVK-ios.tar
```

将探针按验收使用的签名方式安装到 iPhone 16。分别运行 MetalFX、Vulkan 流水提交和 Vulkan 等待完成三个探针，导出每份报告。MetalFX 记录 2× 与 3× 尺寸、深度格式和缩放／插帧输出。Vulkan 检查颜色和深度读回、跨帧复用、提交失败和释放等待。

在同一设备安装启动器，以 Fabric Loader 0.19.5 创建 Minecraft 26.3 实例，把 Fabric API 0.166.2+26.3、Sodium 0.9.2、Vitrail 0.13.0-beta 和诊断模组放入 `mods/`。记录 iOS 小版本、签名和 entitlement。进世界后保存 `latestlog.txt` 中的 `[AmethystM0a] Live world render`、`[AmethystM0a] Native ABI no-op` 以及 `Documents/amethyst_m0_report.json`。运行时后端由 RenderPearl 上报，JNI 证据来自返回值校验。GPU 交接证据由独立探针产生。

Air 当前打包 iOS 移植版 LWJGL 3.4.1。计划要求的 3.4.3 iOS SDL、Vulkan、shaderc 和 SPIRV-Cross ABI 待移植并验证。M0a 还需验证 Java 25 在固定签名及 JIT 配置下实际进入 Vulkan 世界，以及探针在真机上完成 GPU 检查。启动器可导入光影资源，内置太阳遮挡着色器随包分发。游戏内的 Metal 呈现、光照附件生产和 Vitrail `final` 交接待接入。
