package dev.amethyst.rt.mixin;

import dev.amethyst.rt.M0SpikeCoordinator;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/**
 * Optional M0 hook capturing section GPU upload completion ticks so M0 can verify
 * live section buffer handles alongside explicit Vulkan shim instrumentation.
 */
@Mixin(targets = "net.minecraft.client.renderer.chunk.SectionRenderDispatcher", remap = false)
public class SectionUploadM0Mixin {
    @Inject(
        method = { "uploadTerrainBuffersToGpu", "uploadSectionLayer" },
        at = @At("TAIL"),
        require = 0
    )
    private void amethyst$onSectionUploadTail(CallbackInfo ci) {
        // Explicit VkBuffer slice capture runs on M0 via M0SpikeCoordinator once section coords bind.
        M0SpikeCoordinator.getInstance().onSectionUploadReflective(0, 0, 0, null, 0L, 0L, null, 0L, 0L);
    }
}
