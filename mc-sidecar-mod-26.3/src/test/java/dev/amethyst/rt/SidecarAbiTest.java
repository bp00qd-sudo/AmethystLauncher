package dev.amethyst.rt;

import org.junit.jupiter.api.Test;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;

import static org.junit.jupiter.api.Assertions.*;

class SidecarAbiTest {
    @Test
    void probeResultLayoutMatchesCAbi176Bytes() {
        byte[] buf = new byte[SidecarAbi.PROBE_RESULT_BYTES];
        ByteBuffer bb = ByteBuffer.wrap(buf).order(ByteOrder.LITTLE_ENDIAN);
        bb.putInt(0, SidecarAbi.ABI_VERSION);
        bb.putInt(4, SidecarAbi.RT_TIER_FULL_RT);
        bb.put(8, (byte) 1);
        bb.put(9, (byte) 1);
        bb.put(10, (byte) 1);
        bb.put(11, (byte) 1);
        bb.put(12, (byte) 1);
        bb.put(13, (byte) 1);
        bb.putFloat(16, 0.5f);
        bb.putFloat(20, 1.0f);
        bb.putFloat(24, 0.5f);
        bb.putFloat(28, 1.0f);
        bb.putLong(32, 4_000_000_000L);
        bb.putLong(40, 512_000_000L);
        bb.putLong(48, 64_000_000L);

        byte[] air = "c4797387".getBytes(StandardCharsets.US_ASCII);
        System.arraycopy(air, 0, buf, 56, air.length);
        byte[] mvk = "1.4.2".getBytes(StandardCharsets.US_ASCII);
        System.arraycopy(mvk, 0, buf, 152, mvk.length);

        SidecarAbi.ProbeResult parsed = SidecarAbi.ProbeResult.parse(buf);
        assertEquals(1, parsed.abiVersion());
        assertEquals(SidecarAbi.RT_TIER_FULL_RT, parsed.tier());
        assertTrue(parsed.supportsApple9());
        assertTrue(parsed.supportsMetal4());
        assertTrue(parsed.supportsRaytracing());
        assertTrue(parsed.supportsTemporalScaler());
        assertTrue(parsed.supportsTemporalDenoisedScaler());
        assertTrue(parsed.hasIncreasedMemoryEntitlement());
        assertEquals(0.5f, parsed.denoisedMinScale(), 1e-6f);
        assertEquals(4_000_000_000L, parsed.availMemBytes());
        assertEquals("c4797387", parsed.airCommit());
        assertEquals("1.4.2", parsed.moltenVkVersion());
    }

    @Test
    void haltonJitterBoundsAndGuiMatrixIsolation() {
        for (int frame = 0; frame < 64; frame++) {
            float[] j3d = SidecarAbi.HaltonJitter.projectionJitterForPass(true, frame, 960, 540);
            float[] jGui = SidecarAbi.HaltonJitter.projectionJitterForPass(false, frame, 1920, 1080);

            assertEquals(0.0f, jGui[0], 0.0f, "2D GUI pass must never receive jitter");
            assertEquals(0.0f, jGui[1], 0.0f, "2D GUI pass must never receive jitter");
            assertTrue(Math.abs(j3d[0]) <= 1.0f / 960.0f + 1e-6f);
            assertTrue(Math.abs(j3d[1]) <= 1.0f / 540.0f + 1e-6f);
        }
    }

    @Test
    void activeTlasTrackerEnforcesVersionExactSkipAcrossTeleportEditsAndEviction() {
        SidecarAbi.ActiveTlasTracker tracker = new SidecarAbi.ActiveTlasTracker();

        // Teleport: unbuilt section must NEVER skip raster draw
        assertFalse(tracker.shouldSkipTerrainDraw(10, 4, -3, 1));

        // After Q2 BLAS/TLAS publishes meshVersion 1, matching version can skip
        tracker.markReady(10, 4, -3, 1);
        assertTrue(tracker.shouldSkipTerrainDraw(10, 4, -3, 1));

        // Block edit bumps MC section meshVersion -> 2; stale TLAS (v1) must NOT skip v2
        assertFalse(tracker.shouldSkipTerrainDraw(10, 4, -3, 2));

        // After Q2 publishes v2, skip resumes; LRU memory pressure eviction re-enables raster
        tracker.markReady(10, 4, -3, 2);
        assertTrue(tracker.shouldSkipTerrainDraw(10, 4, -3, 2));
        tracker.evict(10, 4, -3);
        assertFalse(tracker.shouldSkipTerrainDraw(10, 4, -3, 2));
    }
}
