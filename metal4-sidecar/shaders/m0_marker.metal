#include <metal_stdlib>
using namespace metal;

struct M0MarkerParams {
    uint2 target_size;
    uint2 marker_origin;
    uint  marker_size;
    uint  frame_id;
};

kernel void m0_stamp_marker(
    texture2d<half, access::write> out_tex [[texture(0)]],
    constant M0MarkerParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= params.marker_size || gid.y >= params.marker_size) {
        return;
    }
    uint2 px = params.marker_origin + gid;
    if (px.x >= params.target_size.x || px.y >= params.target_size.y) {
        return;
    }

    // Deterministic 8x8 high-contrast corner checkerboard + frame-id progress bar
    uint2 cell = gid / 8u;
    bool checker = ((cell.x + cell.y) & 1u) != 0u;
    half3 color;
    if (gid.y >= params.marker_size - 12u) {
        uint bar_x = (params.frame_id * 3u) % params.marker_size;
        bool on_bar = (gid.x >= bar_x && gid.x < min(bar_x + 10u, params.marker_size));
        color = on_bar ? half3(0.1h, 1.0h, 0.25h) : half3(0.05h, 0.15h, 0.25h);
    } else {
        color = checker ? half3(0.0h, 0.95h, 0.85h) : half3(0.08h, 0.08h, 0.12h);
    }
    out_tex.write(half4(color, 1.0h), px);
}
