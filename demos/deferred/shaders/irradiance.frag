// SPDX-License-Identifier: MIT
#version 450
// The sky's light on a matt surface that faces each way (over pi), for one face.
#extension GL_GOOGLE_include_directive : require
#include "cube.glsl"
layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 out_color;
layout(set = 2, binding = 0) uniform samplerCube sky_map;

void main() {
    mat3 frame = around(face_direction(uv));
    vec3 sum = vec3(0.0);
    const uint COUNT = 512u;
    for (uint i = 0u; i < COUNT; i++) {
        vec2 u = spread(i, COUNT);
        float r = sqrt(u.x);
        vec3 l = vec3(r * cos(2.0 * PI * u.y), r * sin(2.0 * PI * u.y), sqrt(1.0 - u.x));
        sum += textureLod(sky_map, frame * l, 0.0).rgb;
    }
    out_color = vec4(sum / float(COUNT), 1.0);
}
