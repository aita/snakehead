// SPDX-License-Identifier: MIT
#version 450
// Half the size: thirteen samples as five overlapping boxes, so nothing flickers.
#extension GL_GOOGLE_include_directive : require
#define FRAME_SET 3
#include "frame.glsl"
layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 out_color;
layout(set = 2, binding = 0) uniform sampler2D from_map;
layout(std140, set = 3, binding = 1) uniform Pass { vec4 pass; };  // x: 1 for the first one

vec3 at(vec2 off) { return textureLod(from_map, uv + off / vec2(textureSize(from_map, 0)), 0.0).rgb; }

// the first time a box counts less the brighter it is: a single bright pixel does not blink
vec4 box(vec3 a, vec3 b, vec3 c, vec3 d, float weight) {
    vec3 mean = (a + b + c + d) * 0.25;
    if (pass.x == 1.0) weight /= 1.0 + luminance(mean) * 0.25;
    return vec4(mean, 1.0) * weight;
}

void main() {
    vec3 a = at(vec2(-2, -2)), b = at(vec2(0, -2)), c = at(vec2(2, -2));
    vec3 d = at(vec2(-2, 0)), e = at(vec2(0, 0)), f = at(vec2(2, 0));
    vec3 g = at(vec2(-2, 2)), h = at(vec2(0, 2)), i = at(vec2(2, 2));
    vec4 sum = box(at(vec2(-1, -1)), at(vec2(1, -1)), at(vec2(-1, 1)), at(vec2(1, 1)), 0.5);
    sum += box(a, b, d, e, 0.125) + box(b, c, e, f, 0.125) + box(d, e, g, h, 0.125) + box(e, f, h, i, 0.125);
    out_color = vec4(sum.rgb / sum.w, 1.0);
}
