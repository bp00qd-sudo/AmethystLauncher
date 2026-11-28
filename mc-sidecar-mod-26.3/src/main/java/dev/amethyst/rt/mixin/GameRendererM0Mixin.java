package dev.amethyst.rt.mixin;

import dev.amethyst.rt.M0SpikeCoordinator;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/**
 * Optional M0 hook at world render completion (before GUI overlay pass).
 * {@code require = 0} keeps startup non-fatal if upstream method names shift.
 */
@Mixin(targets = "net.minecraft.client.renderer.GameRenderer", remap = false)
public class GameRendererM0Mixin {
    @Inject(method = "renderLevel", at = @At("TAIL"), require = 0)
    private void amethyst$onRenderLevelEnd(CallbackInfo ci) {
        M0SpikeCoordinator.getInstance().onWorldRenderEnd();
    }
}
