package dev.amethyst.rt;

import java.lang.foreign.Arena;
import java.lang.foreign.FunctionDescriptor;
import java.lang.foreign.Linker;
import java.lang.foreign.MemorySegment;
import java.lang.foreign.SymbolLookup;
import java.lang.foreign.ValueLayout;
import java.lang.invoke.MethodHandle;

/**
 * Optional JDK 25 FFM sibling bridge gated behind {@code AMETHYST_ENABLE_FFM_NATIVE_ACCESS=1}.
 * Bound directly to the exact same C ABI symbols in {@code libamethyst_metal4_rt.dylib}.
 */
public final class SidecarFfmBridge implements SidecarBridge {
    private static final boolean AVAILABLE;
    private static final MethodHandle MH_PROBE;
    private static final MethodHandle MH_INIT_HOST;
    private static final MethodHandle MH_RECORD_SECTION;
    private static final MethodHandle MH_ON_WORLD_END;
    private static final MethodHandle MH_BENCH_NOOP;
    private static final MethodHandle MH_RECORD_BENCH;
    private static final MethodHandle MH_FLUSH_REPORT;

    static {
        boolean ok = false;
        MethodHandle mhProbe = null;
        MethodHandle mhInit = null;
        MethodHandle mhSec = null;
        MethodHandle mhWorld = null;
        MethodHandle mhNoop = null;
        MethodHandle mhRecBench = null;
        MethodHandle mhFlush = null;

        if ("1".equals(System.getenv("AMETHYST_ENABLE_FFM_NATIVE_ACCESS"))) {
            try {
                SymbolLookup lookup = SymbolLookup.libraryLookup("libamethyst_metal4_rt.dylib", Arena.global());
                Linker linker = Linker.nativeLinker();

                mhProbe = downcall(linker, lookup, "ame_probe",
                    FunctionDescriptor.of(ValueLayout.JAVA_BOOLEAN, ValueLayout.ADDRESS));
                mhInit = downcall(linker, lookup, "ame_m0_init_host",
                    FunctionDescriptor.of(ValueLayout.JAVA_BOOLEAN, ValueLayout.ADDRESS));
                mhSec = downcall(linker, lookup, "ame_m0_record_section_upload",
                    FunctionDescriptor.of(ValueLayout.JAVA_BOOLEAN, ValueLayout.ADDRESS));
                mhWorld = downcall(linker, lookup, "ame_m0_on_world_end",
                    FunctionDescriptor.of(ValueLayout.JAVA_BOOLEAN, ValueLayout.JAVA_LONG));
                mhNoop = downcall(linker, lookup, "ame_m0_bench_noop",
                    FunctionDescriptor.of(ValueLayout.JAVA_LONG, ValueLayout.JAVA_LONG));
                mhRecBench = downcall(linker, lookup, "ame_m0_record_bridge_bench",
                    FunctionDescriptor.ofVoid(ValueLayout.ADDRESS, ValueLayout.JAVA_INT, ValueLayout.JAVA_LONG, ValueLayout.JAVA_BOOLEAN));
                mhFlush = downcall(linker, lookup, "ame_m0_flush_report",
                    FunctionDescriptor.of(ValueLayout.JAVA_BOOLEAN, ValueLayout.ADDRESS));

                ok = (mhNoop != null && mhProbe != null && mhInit != null);
            } catch (Throwable ignored) {
                ok = false;
            }
        }

        AVAILABLE = ok;
        MH_PROBE = mhProbe;
        MH_INIT_HOST = mhInit;
        MH_RECORD_SECTION = mhSec;
        MH_ON_WORLD_END = mhWorld;
        MH_BENCH_NOOP = mhNoop;
        MH_RECORD_BENCH = mhRecBench;
        MH_FLUSH_REPORT = mhFlush;
    }

    private static MethodHandle downcall(Linker linker, SymbolLookup lookup, String symbol, FunctionDescriptor desc) {
        return lookup.find(symbol).map(addr -> linker.downcallHandle(addr, desc)).orElse(null);
    }

    @Override
    public String name() {
        return "ffm";
    }

    @Override
    public boolean isAvailable() {
        return AVAILABLE;
    }

    @Override
    public SidecarAbi.ProbeResult probe() {
        if (!AVAILABLE || MH_PROBE == null) return null;
        try (Arena arena = Arena.ofConfined()) {
            MemorySegment seg = arena.allocate(SidecarAbi.PROBE_RESULT_BYTES, 8);
            boolean ok = (boolean) MH_PROBE.invokeExact(seg);
            if (!ok) return null;
            return SidecarAbi.ProbeResult.parse(seg.toArray(ValueLayout.JAVA_BYTE));
        } catch (Throwable ignored) {
            return null;
        }
    }

    @Override
    public boolean initHost(int outputWidth, int outputHeight, float renderScale, long jvmMaxHeapBytes) {
        if (!AVAILABLE || MH_INIT_HOST == null) return false;
        try (Arena arena = Arena.ofConfined()) {
            MemorySegment seg = arena.allocate(SidecarAbi.HOST_SURFACE_INFO_BYTES, 8);
            seg.set(ValueLayout.JAVA_INT, 0, SidecarAbi.ABI_VERSION);
            seg.set(ValueLayout.JAVA_INT, 8, outputWidth);
            seg.set(ValueLayout.JAVA_INT, 12, outputHeight);
            seg.set(ValueLayout.JAVA_FLOAT, 16, renderScale);
            seg.set(ValueLayout.JAVA_LONG, 32, jvmMaxHeapBytes);
            return (boolean) MH_INIT_HOST.invokeExact(seg);
        } catch (Throwable ignored) {
            return false;
        }
    }

    @Override
    public boolean recordSectionUpload(SidecarAbi.SectionUploadDesc d) {
        if (!AVAILABLE || MH_RECORD_SECTION == null || d == null) return false;
        try (Arena arena = Arena.ofConfined()) {
            MemorySegment seg = arena.allocate(SidecarAbi.SECTION_UPLOAD_DESC_BYTES, 8);
            seg.set(ValueLayout.JAVA_INT, 0, d.sectionX());
            seg.set(ValueLayout.JAVA_INT, 4, d.sectionY());
            seg.set(ValueLayout.JAVA_INT, 8, d.sectionZ());
            seg.set(ValueLayout.JAVA_INT, 12, d.meshVersion());
            seg.set(ValueLayout.JAVA_LONG, 16, d.vertexVkBuffer());
            seg.set(ValueLayout.JAVA_LONG, 24, d.vertexOffset());
            seg.set(ValueLayout.JAVA_LONG, 32, d.vertexSize());
            seg.set(ValueLayout.JAVA_LONG, 40, d.indexVkBuffer());
            seg.set(ValueLayout.JAVA_LONG, 48, d.indexOffset());
            seg.set(ValueLayout.JAVA_LONG, 56, d.indexSize());
            seg.set(ValueLayout.JAVA_LONG, 64, d.uploadSyncValue());
            return (boolean) MH_RECORD_SECTION.invokeExact(seg);
        } catch (Throwable ignored) {
            return false;
        }
    }

    @Override
    public boolean onWorldEnd(long frameId) {
        if (!AVAILABLE || MH_ON_WORLD_END == null) return false;
        try {
            return (boolean) MH_ON_WORLD_END.invokeExact(frameId);
        } catch (Throwable ignored) {
            return false;
        }
    }

    @Override
    public long benchNoop(long value) {
        if (!AVAILABLE || MH_BENCH_NOOP == null) return 0L;
        try {
            return (long) MH_BENCH_NOOP.invokeExact(value);
        } catch (Throwable ignored) {
            return 0L;
        }
    }

    @Override
    public void recordBridgeBench(String bridgeKind, int iterations, long elapsedNs, boolean ok) {
        if (!AVAILABLE || MH_RECORD_BENCH == null) return;
        try (Arena arena = Arena.ofConfined()) {
            MemorySegment str = arena.allocateFrom(bridgeKind != null ? bridgeKind : "ffm");
            MH_RECORD_BENCH.invokeExact(str, iterations, elapsedNs, ok);
        } catch (Throwable ignored) {
        }
    }

    @Override
    public boolean flushReport(String outputPath) {
        if (!AVAILABLE || MH_FLUSH_REPORT == null || outputPath == null) return false;
        try (Arena arena = Arena.ofConfined()) {
            MemorySegment str = arena.allocateFrom(outputPath);
            return (boolean) MH_FLUSH_REPORT.invokeExact(str);
        } catch (Throwable ignored) {
            return false;
        }
    }
}
