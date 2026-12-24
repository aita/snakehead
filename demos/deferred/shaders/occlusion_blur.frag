// SPDX-License-Identifier: MIT
#version 450
// The mean of 4 x 4 pixels of the occlusion that lie on one surface.
#extension GL_GOOGLE_include_directive : require
#define FRAME_SET 3
#include "frame.glsl"
layout(location = 0) in vec2 uv;
layout(location = 0) out float out_open;
layout(set = 2, binding = 0) uniform sampler2D open_map;
layout(set = 2, binding = 1) uniform sampler2D depth_map;

void main() {
    float along = distance_of(textureLod(depth_map, uv, 0.0).r);
    vec2 sum = vec2(0.0);
    for (int y = -2; y < 2; y++) {
        for (int x = -2; x < 2; x++) {
            vec2 at = uv + (vec2(x, y) + 0.5) * screen.zw;
            float other = distance_of(textureLod(depth_map, at, 0.0).r);
            float weight = max(1.0 - abs(other - along) / (0.04 * along), 0.0) + 1e-4;
            sum += vec2(textureLod(open_map, at, 0.0).r, 1.0) * weight;
        }
    }
    out_open = sum.x / sum.y;
}
