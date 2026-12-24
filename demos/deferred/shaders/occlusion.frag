// SPDX-License-Identifier: MIT
#version 450
// Ambient occlusion from the depth buffer: how much of what stands near a point rises above its
// surface, from a spiral of samples turned at each pixel and frame.
#extension GL_GOOGLE_include_directive : require
#define FRAME_SET 3
#include "frame.glsl"
layout(location = 0) in vec2 uv;
layout(location = 0) out float out_open;
layout(set = 2, binding = 0) uniform sampler2D normal_map;
layout(set = 2, binding = 1) uniform sampler2D depth_map;

const float REACH = 1.3;
const int COUNT = 14;

void main() {
    float depth = textureLod(depth_map, uv, 0.0).r;
    if (depth == 0.0 || switches.y == 0.0) {
        out_open = 1.0;
        return;
    }
    float along = distance_of(depth);
    vec3 p = view_point(uv, along);
    vec3 n = mat3(view) * unpack_normal(textureLod(normal_map, uv, 0.0).xy);
    p += n * 0.002 * along;
    vec2 size = min(REACH * lens.xy * 0.5 / along, vec2(0.25));
    float turn = dither(gl_FragCoord.xy) * 2.0 * PI;
    float shift = dither(gl_FragCoord.yx + 31.0);
    float closed = 0.0;
    for (int i = 0; i < COUNT; i++) {
        float r = (float(i) + shift) / float(COUNT);
        float angle = turn + float(i) * 2.399963;
        vec2 at = uv + vec2(cos(angle), sin(angle)) * size * max(r * r, 0.01);
        vec3 q = view_point(at, distance_of(textureLod(depth_map, at, 0.0).r)) - p;
        float d2 = dot(q, q);
        float fade = max(1.0 - d2 / (REACH * REACH), 0.0);
        closed += fade * max(dot(q, n) / sqrt(d2 + 1e-6) - 0.08, 0.0);
    }
    out_open = pow(clamp(1.0 - closed * 2.2 / float(COUNT), 0.0, 1.0), 1.5);
}
