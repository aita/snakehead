// SPDX-License-Identifier: MIT
#version 450
// From light to the screen's colours: exposure, a film-like curve, sRGB, a dither.
#extension GL_GOOGLE_include_directive : require
#define FRAME_SET 3
#include "frame.glsl"

layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 out_color;
layout(set = 2, binding = 0) uniform sampler2D light_map;
layout(set = 2, binding = 1) uniform sampler2D bloom_map;

// a fit of the ACES film curve to one rational function (constants published by
// Krzysztof Narkowicz), applied
// to each channel of a slightly mixed colour, so a bright pure colour goes towards white
vec3 film(vec3 x) {
    x = mat3(0.88, 0.06, 0.06, 0.08, 0.86, 0.10, 0.04, 0.08, 0.84) * x;
    vec3 y = clamp(x * (2.51 * x + 0.03) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);
    return clamp(mix(vec3(luminance(y)), y, 1.12), 0.0, 1.0);
}

vec3 to_srgb(vec3 c) {
    return mix(c * 12.92, 1.055 * pow(max(c, vec3(1e-6)), vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
}

void main() {
    vec3 light = texture(light_map, uv).rgb;
    light = mix(light, texture(bloom_map, uv).rgb / 6.0, 0.10 * switches.w) * counts.z;
    vec2 off = uv - 0.5;
    light *= 1.0 - 0.55 * dot(off, off);
    vec3 color = to_srgb(film(light));
    out_color = vec4(color + (dither(gl_FragCoord.xy) - 0.5) / 255.0, 1.0);
}
