package dev.amethyst.rt;

import com.mojang.blaze3d.systems.RenderSystem;
import com.mojang.renderpearl.api.device.DeviceInfo;
import com.mojang.renderpearl.api.device.GpuDevice;
import net.fabricmc.loader.api.FabricLoader;
import net.minecraft.SharedConstants;
import net.minecraft.client.Minecraft;
import org.lwjgl.Version;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.nio.file.Path;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Coordinates M0 sidecar verification inside the MC 26.3 client lifecycle.
 */
public final class M0SpikeCoordinator {
    private static final Logger LOGGER = LoggerFactory.getLogger("amethyst-rt");
    private static final M0SpikeCoordinator INSTANCE = new M0SpikeCoordinator();
    private static final int BENCH_ITERS = 10_000;
    private static final long NOOP_XOR = 0x9E3779B97F4A7C15L;

    private final SidecarJniBridge jniBridge = new SidecarJniBridge();
    private final SidecarFfmBridge ffmBridge = new SidecarFfmBridge();
    private final AtomicBoolean initialized = new AtomicBoolean();
    private boolean reportedWorldRender;

    private M0SpikeCoordinator() {}

    public static M0SpikeCoordinator getInstance() {
        return INSTANCE;
    }

    public void initialize() {
        if (!initialized.compareAndSet(false, true)) return;

        String reportPath = System.getProperty(
            "amethyst.m0.report.path",
            Path.of("amethyst_m0_report.json").toAbsolutePath().toString()
        );

        SidecarBridge primary = jniBridge.isAvailable() ? jniBridge : null;
        if (primary == null) {
            LOGGER.info("[AmethystM0a] Native sidecar unavailable");
            return;
        }

        SidecarAbi.ProbeResult probe;
        try {
            probe = primary.probe();
            primary.initHost(0, 0, 0.0f, Runtime.getRuntime().maxMemory());
            runBridgeBenchmark(jniBridge);
            if (ffmBridge.isAvailable()) {
                runBridgeBenchmark(ffmBridge);
            }
            primary.flushReport(reportPath);
        } catch (LinkageError error) {
            LOGGER.warn("[AmethystM0a] Native sidecar ABI unavailable", error);
            return;
        }

        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            try {
                jniBridge.flushReport(reportPath);
            } catch (Throwable ignored) {
            }
        }, "amethyst-m0-report-flush"));

        LOGGER.info("[AmethystM0a] Native capability query (metal4={}, tier={}, mvk={}, report={})",
            probe != null && probe.supportsMetal4(), probe != null ? probe.tier() : -1,
            probe != null ? probe.moltenVkVersion() : "unknown", reportPath);
    }

    private void runBridgeBenchmark(SidecarBridge bridge) {
        long sink = 0x12345678L;
        boolean ok = true;
        long t0 = System.nanoTime();
        for (int i = 0; i < BENCH_ITERS; i++) {
            long input = sink + i;
            long result = bridge.benchNoop(input);
            ok &= result == (input ^ NOOP_XOR);
            sink ^= result;
        }
        long elapsed = System.nanoTime() - t0;
        jniBridge.recordBridgeBench(bridge.name(), BENCH_ITERS, elapsed, ok);
        LOGGER.info("[AmethystM0a] Native ABI no-op (bridge={}, iterations={}, passed={})", bridge.name(), BENCH_ITERS, ok);
    }

    public void onWorldRenderEnd() {
        if (reportedWorldRender || Minecraft.getInstance().level == null) return;
        GpuDevice device = RenderSystem.tryGetDevice();
        if (device == null) return;

        DeviceInfo info = device.getDeviceInfo();
        LOGGER.info(
            "[AmethystM0a] Live world render (minecraft={}, backend={}, driver={}, gpu={}, java={}, "
                + "lwjgl={}, fabricLoader={}, fabricApi={}, sodium={}, vitrail={}, amethystRt={})",
            SharedConstants.getCurrentVersion().id(), info.backendName(), info.driverInfo(), info.name(),
            Runtime.version(), Version.getVersion(), modVersion("fabricloader"), modVersion("fabric-api"),
            modVersion("sodium"), modVersion("vitrail"), modVersion("amethyst-rt")
        );
        reportedWorldRender = true;
    }

    private static String modVersion(String id) {
        return FabricLoader.getInstance().getModContainer(id)
            .map(mod -> mod.getMetadata().getVersion().getFriendlyString())
            .orElse("missing");
    }
}
