package dev.amethyst.rt.mixin;

import dev.amethyst.rt.M0SpikeCoordinator;
import net.minecraft.client.renderer.GameRenderer;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/**
 * Records the active backend after the first live world render.
 */
@Mixin(value = GameRenderer.class, remap = false)
public class GameRendererM0Mixin {
    @Inject(method = "renderLevel()V", at = @At("TAIL"), require = 0)
    private void amethyst$onRenderLevelEnd(CallbackInfo ci) {
        M0SpikeCoordinator.getInstance().onWorldRenderEnd();
    }
}
