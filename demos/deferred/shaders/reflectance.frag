// SPDX-License-Identifier: MIT
#version 450
// How much of an even light GGX reflects: x the cosine to the eye, y the roughness; the result
// scales f0 (red) and adds to it (green).
#extension GL_GOOGLE_include_directive : require
#include "cube.glsl"
layout(location = 0) in vec2 uv;
layout(location = 0) out vec2 out_scale;

void main() {
    float nv = max(uv.x, 1e-3);
    float a = max(uv.y * uv.y, 1e-3);
    float a2 = a * a;
    vec3 v = vec3(sqrt(1.0 - nv * nv), 0.0, nv);
    vec2 sum = vec2(0.0);
    const uint COUNT = 256u;
    for (uint i = 0u; i < COUNT; i++) {
        vec3 h = ggx_half(spread(i, COUNT), a);
        float vh = max(dot(v, h), 0.0);
        float nl = 2.0 * vh * h.z - v.z;
        if (nl <= 0.0) continue;
        float smith = 0.5 / (nl * sqrt(nv * nv * (1.0 - a2) + a2) + nv * sqrt(nl * nl * (1.0 - a2) + a2));
        float weight = smith * 4.0 * vh * nl / max(h.z, 1e-4);
        float f = pow(1.0 - vh, 5.0);
        sum += vec2(1.0 - f, f) * weight;
    }
    out_scale = sum / float(COUNT);
}
