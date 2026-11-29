package dev.amethyst.rt;

/**
 * Default zero-flag JNI bridge to {@code libamethyst_metal4_rt.dylib}.
 */
public final class SidecarJniBridge implements SidecarBridge {
    private static final boolean LOADED;

    static {
        boolean ok = false;
        try {
            System.loadLibrary("amethyst_metal4_rt");
            ok = true;
        } catch (UnsatisfiedLinkError | SecurityException | IllegalCallerException ignored) {
            ok = false;
        }
        LOADED = ok;
    }

    private static native boolean nativeProbe(byte[] outBytes);

    private static native boolean nativeInitHost(int outW, int outH, float scale, long maxHeap);

    private static native boolean nativeRecordSectionUpload(
        int sx, int sy, int sz, int meshVer,
        long vBuf, long vOff, long vSize,
        long iBuf, long iOff, long iSize, long syncVal
    );

    private static native boolean nativeOnWorldEnd(long frameId);

    private static native long nativeBenchNoop(long val);

    private static native void nativeRecordBridgeBench(String kind, int iterations, long elapsedNs, boolean ok);

    private static native boolean nativeFlushReport(String path);

    @Override
    public String name() {
        return "jni";
    }

    @Override
    public boolean isAvailable() {
        return LOADED;
    }

    @Override
    public SidecarAbi.ProbeResult probe() {
        if (!LOADED) return null;
        byte[] raw = new byte[SidecarAbi.PROBE_RESULT_BYTES];
        if (!nativeProbe(raw)) return null;
        return SidecarAbi.ProbeResult.parse(raw);
    }

    @Override
    public boolean initHost(int outputWidth, int outputHeight, float renderScale, long jvmMaxHeapBytes) {
        return LOADED && nativeInitHost(outputWidth, outputHeight, renderScale, jvmMaxHeapBytes);
    }

    @Override
    public boolean recordSectionUpload(SidecarAbi.SectionUploadDesc d) {
        if (!LOADED || d == null) return false;
        return nativeRecordSectionUpload(
            d.sectionX(), d.sectionY(), d.sectionZ(), d.meshVersion(),
            d.vertexVkBuffer(), d.vertexOffset(), d.vertexSize(),
            d.indexVkBuffer(), d.indexOffset(), d.indexSize(), d.uploadSyncValue()
        );
    }

    @Override
    public boolean onWorldEnd(long frameId) {
        return LOADED && nativeOnWorldEnd(frameId);
    }

    @Override
    public long benchNoop(long value) {
        return LOADED ? nativeBenchNoop(value) : 0L;
    }

    @Override
    public void recordBridgeBench(String bridgeKind, int iterations, long elapsedNs, boolean ok) {
        if (LOADED) {
            nativeRecordBridgeBench(bridgeKind, iterations, elapsedNs, ok);
        }
    }

    @Override
    public boolean flushReport(String outputPath) {
        return LOADED && nativeFlushReport(outputPath);
    }
}
