package dev.amethyst.rt;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.file.Path;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicLong;

/**
 * Coordinates M0 sidecar verification inside the MC 26.3 client lifecycle.
 */
public final class M0SpikeCoordinator {
    private static final Logger LOGGER = LoggerFactory.getLogger("amethyst-rt");
    private static final M0SpikeCoordinator INSTANCE = new M0SpikeCoordinator();
    private static final int BENCH_ITERS = 10_000;

    private final SidecarJniBridge jniBridge = new SidecarJniBridge();
    private final SidecarFfmBridge ffmBridge = new SidecarFfmBridge();
    private final AtomicBoolean initialized = new AtomicBoolean(false);
    private final AtomicLong frameCounter = new AtomicLong(0);
    private final AtomicLong sectionSyncCounter = new AtomicLong(0);
    private final Map<SidecarAbi.ActiveTlasTracker.SectionKey, Integer> meshVersions = new ConcurrentHashMap<>();
    private final SidecarAbi.ActiveTlasTracker tlasTracker = new SidecarAbi.ActiveTlasTracker();

    private volatile boolean active = false;
    private volatile String reportPath;

    private M0SpikeCoordinator() {}

    public static M0SpikeCoordinator getInstance() {
        return INSTANCE;
    }

    public SidecarAbi.ActiveTlasTracker getTlasTracker() {
        return tlasTracker;
    }

    public void initialize() {
        if (!initialized.compareAndSet(false, true)) return;

        reportPath = System.getProperty(
            "amethyst.m0.report.path",
            Path.of("amethyst_m0_report.json").toAbsolutePath().toString()
        );

        SidecarBridge primary = jniBridge.isAvailable() ? jniBridge : null;
        if (primary == null) {
            LOGGER.info("[AmethystRT] Native sidecar unavailable (desktop or non-iOS26 host); M0 spike inactive.");
            return;
        }

        SidecarAbi.ProbeResult probe = primary.probe();
        primary.initHost(0, 0, 0.0f, Runtime.getRuntime().maxMemory());
        runBridgeBenchmark(jniBridge);
        if (ffmBridge.isAvailable()) {
            runBridgeBenchmark(ffmBridge);
        }

        active = (probe != null && probe.supportsMetal4());
        primary.flushReport(reportPath);

        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            try {
                jniBridge.flushReport(reportPath);
            } catch (Throwable ignored) {
            }
        }, "amethyst-m0-report-flush"));

        LOGGER.info("[AmethystRT] M0 initialized (active={}, tier={}, mvk={}, report={})",
            active, probe != null ? probe.tier() : -1,
            probe != null ? probe.moltenVkVersion() : "unknown", reportPath);
    }

    private void runBridgeBenchmark(SidecarBridge bridge) {
        long sink = 0x12345678L;
        long t0 = System.nanoTime();
        for (int i = 0; i < BENCH_ITERS; i++) {
            sink ^= bridge.benchNoop(sink + i);
        }
        long elapsed = System.nanoTime() - t0;
        boolean ok = (sink != 0L || elapsed >= 0L);
        jniBridge.recordBridgeBench(bridge.name(), BENCH_ITERS, elapsed, ok);
    }

    public void onWorldRenderEnd() {
        if (!active) return;
        long fid = frameCounter.incrementAndGet();
        jniBridge.onWorldEnd(fid);
        if ((fid % 120L) == 1L) {
            jniBridge.flushReport(reportPath);
        }
    }

    public void onSectionUploadReflective(int sx, int sy, int sz, Object vertexBuf, long vOff, long vSize,
                                          Object indexBuf, long iOff, long iSize) {
        if (!active) return;
        long vHandle = extractVkHandle(vertexBuf);
        if (vHandle == 0L || vSize <= 0L) return;
        long iHandle = extractVkHandle(indexBuf);
        SidecarAbi.ActiveTlasTracker.SectionKey key = new SidecarAbi.ActiveTlasTracker.SectionKey(sx, sy, sz);
        int meshVer = meshVersions.merge(key, 1, Integer::sum);
        long syncVal = sectionSyncCounter.incrementAndGet();
        SidecarAbi.SectionUploadDesc desc = new SidecarAbi.SectionUploadDesc(
            sx, sy, sz, meshVer,
            vHandle, Math.max(0L, vOff), vSize,
            iHandle, Math.max(0L, iOff), Math.max(0L, iSize),
            syncVal
        );
        if (jniBridge.recordSectionUpload(desc)) {
            tlasTracker.markReady(sx, sy, sz, meshVer);
            jniBridge.flushReport(reportPath);
        }
    }

    static long extractVkHandle(Object bufferObj) {
        if (bufferObj == null) return 0L;
        if (bufferObj instanceof Number n) return n.longValue();
        Class<?> cls = bufferObj.getClass();
        for (String method : new String[] { "handle", "vkBuffer", "getHandle", "buffer" }) {
            try {
                Method m = cls.getMethod(method);
                Object val = m.invoke(bufferObj);
                if (val instanceof Number n && n.longValue() != 0L) {
                    return n.longValue();
                }
            } catch (Throwable ignored) {
            }
        }
        for (Class<?> c = cls; c != null && c != Object.class; c = c.getSuperclass()) {
            for (Field f : c.getDeclaredFields()) {
                if (f.getType() == long.class) {
                    try {
                        f.setAccessible(true);
                        long val = f.getLong(bufferObj);
                        if (val != 0L) return val;
                    } catch (Throwable ignored) {
                    }
                }
            }
        }
        return 0L;
    }
}
