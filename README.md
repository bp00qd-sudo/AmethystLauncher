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

## 当前阶段：M0 真实游戏 Spike（A18 · iOS 26）

1. 推送仓库至 GitHub 并触发 Actions（`launcher-ipa.yml` 自动联动编出含 Sidecar 的 `.ipa`/`.tipa`，`mc-sidecar-mod.yml` 产出 `amethyst-rt-m0-26.3-*.jar`）。
2. 将 `.ipa`/`.tipa` 侧载到 A18 真机，把 Mod `.jar` 放入实例 `mods/`，在启动器启用 **MC 26.3 + Vulkan** 启动游戏进入世界。
3. （可选）测试 FFM 在 TXM + `MirrorMappedCodeCache` 下稳定性时，在实例环境变量设置 `AMETHYST_ENABLE_FFM_NATIVE_ACCESS=1`。
4. 导出启动器沙盒 `Documents/m0_spike_report.json` 与 `latestlog.txt` 核验 4 项 M0 Go/No-Go 门控是否全部 `"PASS"`。
