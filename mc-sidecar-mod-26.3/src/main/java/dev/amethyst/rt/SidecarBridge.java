package dev.amethyst.rt;

public interface SidecarBridge {
    String name();

    boolean isAvailable();

    SidecarAbi.ProbeResult probe();

    boolean initHost(int outputWidth, int outputHeight, float renderScale, long jvmMaxHeapBytes);

    boolean recordSectionUpload(SidecarAbi.SectionUploadDesc desc);

    boolean onWorldEnd(long frameId);

    long benchNoop(long value);

    void recordBridgeBench(String bridgeKind, int iterations, long elapsedNs, boolean ok);

    boolean flushReport(String outputPath);
}
