// SPDX-License-Identifier: MIT
#version 450
// The sky as a surface of one roughness mirrors it, for one face: a mean over GGX's half vectors.
#extension GL_GOOGLE_include_directive : require
#include "cube.glsl"
layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 out_color;
layout(set = 2, binding = 0) uniform samplerCube sky_map;

void main() {
    vec3 n = face_direction(uv);
    mat3 frame = around(n);
    float a = max(pass.y * pass.y, 1e-4);
    vec4 sum = vec4(0.0);
    const uint COUNT = 128u;
    for (uint i = 0u; i < COUNT; i++) {
        vec3 h = frame * ggx_half(spread(i, COUNT), a);
        vec3 l = 2.0 * dot(n, h) * h - n;
        float nl = dot(n, l);
        if (nl > 0.0) sum += vec4(textureLod(sky_map, l, 0.0).rgb, 1.0) * nl;
    }
    out_color = vec4(sum.rgb / sum.w, 1.0);
}
