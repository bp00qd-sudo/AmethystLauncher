# Amethyst iOS Metal 4 实施计划 v3 审核报告

**审核结论**　建议保留 MC Vulkan 主干与原生 Metal 旁路，修订 v3 后再批准 M1 至 M3。优先修改 M0 的通过条件。现有验收允许独立探测程序用自建纹理和信号量完成测试，游戏实际使用的区块缓冲、渲染目标和最终呈递仍可能接不通。

本次静态审核于 2026 年 11 月 28 日完成。行号对应《Amethyst (Air) iOS 接入 Metal 4 硬件光追与时域降噪超分》v3。本地 `launcher/` 当时只有 Git 元数据，源码核对采用 Air 上游提交 `c4797387ca9a81f31fdcdd2723ec1050ca35fdb3`。游戏渲染流程取自 MC 26.3 正式版客户端，MetalFX 接口按 iOS 26.0 SDK 核对。A18 的帧时间、热稳态和内存余量待真机测量。[原计划][plan] · [Air 源码基线][air] · [MC 26.3 官方客户端清单][mc]

## P1　影响实现的六项问题

### 1. 明确 MoltenVK 基线和 Vulkan Layer 的实际入口

**计划第 35、87、224 行。** 文中指定 MoltenVK 1.4.3。审核时上游最新正式标签为 v1.4.2，Air 源码也记录了 1.4.2。Air 的 `vk_init` 直接加载 MoltenVK，SDL 复用启动器持有的句柄，LWJGL 也被配置为加载同一库。把隐式 Layer 打包进 `Frameworks/` 后，仍需说明哪一段调用链负责启用它。[MoltenVK v1.4.2][mvk] · [Air 版本记录][air-version] · [宿主加载入口][vk-init] · [SDL 句柄复用][sdl] · [LWJGL 配置][lwjgl]

建议锁定实际使用的构建版本，在 SDL 与 LWJGL 共用的 Vulkan 分发路径接入互操作逻辑。M0 日志应显示游戏创建的设备已启用 `VK_EXT_metal_objects`，并记录一次可关联到游戏目标的资源创建调用。

### 2. 补全地形顶点和索引的导出路径

**计划第 219、225、226、256 行。** 计划仅列出对 `vkCreateImage` 和 `vkCreateSemaphore` 的拦截。Vulkan 规范要求在 `vkAllocateMemory` 时声明 `MTLBuffer` 导出，再以对应的 `VkDeviceMemory` 取得底层缓冲。MC 26.3 的原版区块编译和 GPU 上传分属不同阶段，`SectionRenderDispatcher.uploadTerrainBuffersToGpu` 将暂存的顶点和索引上传到共享缓冲。同一底层缓冲内，每个 Section（区块分段）还需要自己的偏移和长度。[Vulkan 规范 06793][vk-buffer] · [MC 26.3 客户端][mc]

建议跟踪内存分配、缓冲绑定、Section 范围及网格版本。让后台构建队列等待上传完成的 GPU 信号，再读取对应范围。用已知地形核对实际顶点和索引内容，并覆盖一次方块修改后的重新上传。

### 3. 将深度写回、实体绘制、HUD 和呈递安排到实际帧流程

**计划第 53、54、63、239、257 行。** MC 26.3 的世界渲染会清理颜色和深度，`GameRenderer.render` 在绘制 GUI 前还会清理主深度。`Minecraft.renderFrame` 已负责取得交换链图像、提交并呈递。若在世界清屏前写入地形深度，该结果会被清掉。若到 HUD 边界才获取深度，实体遮挡计算已错过时机。原版主深度格式为 `D32_FLOAT`。若主光线输出 `R32Float`，Metal 的普通纹理复制还要求两端像素格式和采样数匹配。[MC 26.3 客户端][mc] · [Apple 纹理复制接口][metal-copy]

建议在世界清屏后、实体绘制前写入地形深度，格式不同时通过渲染 Pass 写入深度附件。明确各队列交还颜色和深度的同步点，并让 MC 在高分辨率目标上绘制 HUD、承担最终呈递。用实体从墙前走到墙后的场景验证遮挡。

### 4. 为降噪版 MetalFX 单独设计动态分辨率

**计划第 66、121、243 行。** 普通时域超分的描述符提供 `inputContentPropertiesEnabled`，实例支持逐帧设置 `inputContentWidth` 和 `inputContentHeight`。iOS 26.0 降噪版的输入宽高由描述符在创建时确定，实例上的 `inputWidth` 和 `inputHeight` 为只读。设备报告的缩放范围只说明支持哪些比例。[普通时域超分描述符][temporal] · [降噪版描述符][denoised-desc] · [降噪版实例接口][denoised-base]

建议 M3 先以固定输入尺寸验收降噪。温控触发时，可切换已准备好的分辨率档位，或按新尺寸重建 scaler。验收应记录切换时的历史重置、最长帧时间和新旧资源同时存在时的内存峰值。

### 5. 按 Section 和网格版本决定是否跳过地形绘制

**计划第 16、130、236、256 行。** 快速跑图、修改方块或将光追视距从 8 个区块降至 6 个时，当前帧的顶层加速结构（TLAS）可能缺少可见 Section，或仍引用上一版几何。此时全局跳过原版地形绘制会出现缺块，旧几何也可能继续遮挡实体。

建议仅对当前帧 TLAS 已覆盖、且网格版本匹配的 Section 跳过原版绘制。其余可见 Section 继续走光栅路径。M3 验收应覆盖传送后的首帧、方块修改后的更新过程，以及内存压力触发淘汰的那一帧。

### 6. 为实体、透明粒子和手部保留正确的合成输入

**计划第 15、65、240、268 行。** 半透明粒子可能已与背景混色，且没有独立深度。实体像素若沿用身后地形的法线和材质，降噪器会按错误表面处理。高权重 `ReactiveMask` 能降低历史帧权重，当前帧的覆盖关系和表面属性仍要由渲染流程提供。Apple 的降噪接口支持单独的透明叠加纹理，用途包括粒子系统。[Reactive Mask 语义][reactive] · [透明叠加纹理][overlay]

建议定义不透明实体的覆盖标记及降噪属性来源，保留粒子的独立透明层，并明确第一人称手部的深度目标与合成顺序。用移动实体、贴墙粒子和手部交叠的场景同时检查遮挡、颜色与拖影。

## P2　性能与构建验收

- **计划第 117、123、124 行。** 将“砍掉 70%+ CPU 开销”和各 Pass 耗时列为 A18 待测目标。异步区块构建与渲染共享 GPU，仅用 `os_signpost` 包围 CPU 编码无法得到逐 Pass 的 GPU 执行时间。建议在相同场景开启和关闭后台构建，分别采集 GPU 时间戳、P95 帧时间和温控状态。[Metal 4 GPU 时间戳][gpu-time]
- **计划第 158 行。** 打包时拉取“最新 Sidecar”会让同一启动器提交在不同日期生成不同组合。建议绑定明确的 Sidecar 构建标识和 ABI 版本，并在 IPA 构建记录中保留实际使用的产物标识，便于复现真机结果。

## 建议写入计划的 M0 真机通过条件

1. **启动真实游戏。** 在 A18 上启动锁定版本的 MC 26.3，记录 Air 提交、MoltenVK 构建、游戏版本和当前图形后端。从游戏设备记录已启用的扩展。
2. **校验一个实际 Section。** 在已知位置取得顶点和索引缓冲，由 Sidecar 在上传完成后读出预期内容。日志保留 Section 坐标、网格版本、缓冲偏移、长度和同步值。
3. **让同一帧经过两个渲染端。** Sidecar 在游戏使用的目标上写入可识别标记，MC 随后绘制 HUD 并完成一次呈递。以画面和相同帧号的日志关联写入、等待、HUD 与呈递。
4. **归档运行结果。** 在 `m0_spike_report.json` 中保留上述证据，并附原计划要求的 FFM/JNI 压测、普通与降噪版 MetalFX 能力及缩放范围、侧载权限和内存基线。若只取得独立探测程序的结果，游戏互操作应继续标记为待验证。

[plan]: <C:/Users/Administrator/.gemini/antigravity/brain/1e736437-6652-4a8f-8f1d-728852667b3a/implementation_plan.md>
[air]: https://github.com/herbrine8403/Amethyst-iOS-MyRemastered/tree/c4797387ca9a81f31fdcdd2723ec1050ca35fdb3
[mc]: https://piston-meta.mojang.com/v1/packages/daeed026145a189ff7234dcd8ed5b916dc18fa9b/26.3.json
[mvk]: https://github.com/KhronosGroup/MoltenVK/releases/tag/v1.4.2
[air-version]: https://github.com/herbrine8403/Amethyst-iOS-MyRemastered/blob/c4797387ca9a81f31fdcdd2723ec1050ca35fdb3/Natives/JavaLauncher.m#L528
[vk-init]: https://github.com/herbrine8403/Amethyst-iOS-MyRemastered/blob/c4797387ca9a81f31fdcdd2723ec1050ca35fdb3/Natives/ctxbridges/vk_bridge.m#L190
[sdl]: https://github.com/herbrine8403/Amethyst-iOS-MyRemastered/blob/c4797387ca9a81f31fdcdd2723ec1050ca35fdb3/Natives/sdl3_hook.m#L2249
[lwjgl]: https://github.com/herbrine8403/Amethyst-iOS-MyRemastered/blob/c4797387ca9a81f31fdcdd2723ec1050ca35fdb3/Natives/JavaLauncher.m#L2060
[vk-buffer]: https://docs.vulkan.org/refpages/latest/refpages/source/VkExportMetalObjectsInfoEXT.html#VUID-VkExportMetalObjectsInfoEXT-pNext-06793
[metal-copy]: <https://developer.apple.com/documentation/metal/mtl4computecommandencoder/copy(sourcetexture:destinationtexture:)>
[temporal]: https://developer.apple.com/documentation/metalfx/mtlfxtemporalscalerdescriptor
[denoised-desc]: https://developer.apple.com/documentation/metalfx/mtlfxtemporaldenoisedscalerdescriptor
[denoised-base]: https://developer.apple.com/documentation/metalfx/mtlfxtemporaldenoisedscalerbase
[reactive]: https://developer.apple.com/documentation/metalfx/mtlfxtemporaldenoisedscalerbase/reactivemasktexture
[overlay]: https://developer.apple.com/documentation/metalfx/mtlfxtemporaldenoisedscalerbase/transparencyoverlaytexture
[gpu-time]: <https://developer.apple.com/documentation/metal/mtl4commandbuffer/writetimestamp(counterheap:index:)>
