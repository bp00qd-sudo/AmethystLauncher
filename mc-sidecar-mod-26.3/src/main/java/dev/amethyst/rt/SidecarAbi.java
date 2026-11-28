package dev.amethyst.rt;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Shared ABI constants, binary parsers, camera jitter helpers, and TLAS version
 * tracking matching {@code metal4-sidecar/include/amethyst_sidecar_abi.h}.
 */
public final class SidecarAbi {
    private SidecarAbi() {}

    public static final int ABI_VERSION = 1;

    public static final int PROBE_RESULT_BYTES = 176;
    public static final int HOST_SURFACE_INFO_BYTES = 40;
    public static final int SECTION_UPLOAD_DESC_BYTES = 72;

    public static final int RT_TIER_UNSUPPORTED = 0;
    public static final int RT_TIER_UPSCALER = 1;
    public static final int RT_TIER_FULL_RT = 2;

    public record ProbeResult(
        int abiVersion,
        int tier,
        boolean supportsApple9,
        boolean supportsMetal4,
        boolean supportsRaytracing,
        boolean supportsTemporalScaler,
        boolean supportsTemporalDenoisedScaler,
        boolean hasIncreasedMemoryEntitlement,
        float temporalMinScale,
        float temporalMaxScale,
        float denoisedMinScale,
        float denoisedMaxScale,
        long availMemBytes,
        long physFootprintBytes,
        long metalAllocatedBytes,
        String airCommit,
        String sidecarCommit,
        String moltenVkVersion
    ) {
        public static ProbeResult parse(byte[] raw) {
            if (raw == null || raw.length < PROBE_RESULT_BYTES) {
                throw new IllegalArgumentException("Expected at least " + PROBE_RESULT_BYTES + " bytes");
            }
            ByteBuffer bb = ByteBuffer.wrap(raw).order(ByteOrder.LITTLE_ENDIAN);
            int abi = bb.getInt(0);
            int tier = bb.getInt(4);
            boolean apple9 = bb.get(8) != 0;
            boolean metal4 = bb.get(9) != 0;
            boolean rt = bb.get(10) != 0;
            boolean tScaler = bb.get(11) != 0;
            boolean dScaler = bb.get(12) != 0;
            boolean incMem = bb.get(13) != 0;
            float tMin = bb.getFloat(16);
            float tMax = bb.getFloat(20);
            float dMin = bb.getFloat(24);
            float dMax = bb.getFloat(28);
            long avail = bb.getLong(32);
            long phys = bb.getLong(40);
            long mtlAlloc = bb.getLong(48);
            String air = readCString(raw, 56, 48);
            String sidecar = readCString(raw, 104, 48);
            String mvk = readCString(raw, 152, 24);
            return new ProbeResult(
                abi, tier, apple9, metal4, rt, tScaler, dScaler, incMem,
                tMin, tMax, dMin, dMax, avail, phys, mtlAlloc,
                air, sidecar, mvk
            );
        }

        private static String readCString(byte[] buf, int off, int maxLen) {
            int end = off;
            int limit = Math.min(buf.length, off + maxLen);
            while (end < limit && buf[end] != 0) {
                end++;
            }
            return new String(buf, off, end - off, StandardCharsets.US_ASCII);
        }
    }

    public record SectionUploadDesc(
        int sectionX,
        int sectionY,
        int sectionZ,
        int meshVersion,
        long vertexVkBuffer,
        long vertexOffset,
        long vertexSize,
        long indexVkBuffer,
        long indexOffset,
        long indexSize,
        long uploadSyncValue
    ) {}

    /**
     * Low-discrepancy Halton(2, 3) sub-pixel jitter sequence and 2D GUI isolation helper.
     */
    public static final class HaltonJitter {
        private HaltonJitter() {}

        public static float halton(int index, int base) {
            float f = 1.0f;
            float r = 0.0f;
            int i = Math.max(1, index);
            while (i > 0) {
                f /= (float) base;
                r += f * (float) (i % base);
                i /= base;
            }
            return r;
        }

        public static float[] computeJitterOffset(int frameIndex, int sequenceLength) {
            int seq = Math.max(1, sequenceLength);
            int idx = (Math.floorMod(frameIndex, seq)) + 1;
            float jx = halton(idx, 2) - 0.5f;
            float jy = halton(idx, 3) - 0.5f;
            return new float[] { jx, jy };
        }

        /**
         * Returns a clean un-jittered 2D GUI scale/translation matrix [m20, m21] (zero jitter)
         * when rendering 2D overlays on top of a jittered 3D projection.
         */
        public static float[] projectionJitterForPass(boolean isWorld3DPass, int frameIndex, int width, int height) {
            if (!isWorld3DPass || width <= 0 || height <= 0) {
                return new float[] { 0.0f, 0.0f };
            }
            float[] px = computeJitterOffset(frameIndex, 16);
            return new float[] { (2.0f * px[0]) / width, (-2.0f * px[1]) / height };
        }
    }

    /**
     * Tracks TLAS-ready section versions; terrain draw skipping is permitted only on
     * exact meshVersion equality to avoid missing geometry or stale occlusion.
     */
    public static final class ActiveTlasTracker {
        public record SectionKey(int x, int y, int z) {}

        private final Map<SectionKey, Integer> activeVersions = new ConcurrentHashMap<>();

        public void markReady(int sx, int sy, int sz, int meshVersion) {
            activeVersions.put(new SectionKey(sx, sy, sz), meshVersion);
        }

        public void evict(int sx, int sy, int sz) {
            activeVersions.remove(new SectionKey(sx, sy, sz));
        }

        public void clear() {
            activeVersions.clear();
        }

        public boolean shouldSkipTerrainDraw(int sx, int sy, int sz, int currentMeshVersion) {
            Integer active = activeVersions.get(new SectionKey(sx, sy, sz));
            return active != null && active == currentMeshVersion;
        }
    }
}
