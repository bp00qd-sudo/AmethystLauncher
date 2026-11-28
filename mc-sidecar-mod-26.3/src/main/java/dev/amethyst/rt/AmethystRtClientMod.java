package dev.amethyst.rt;

import net.fabricmc.api.ClientModInitializer;

public final class AmethystRtClientMod implements ClientModInitializer {
    @Override
    public void onInitializeClient() {
        M0SpikeCoordinator.getInstance().initialize();
    }
}
