// SPDX-License-Identifier: MIT
#version 450
// Twice the size: a soft 3 x 3 tent, added to what the target holds.
layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 out_color;
layout(set = 2, binding = 0) uniform sampler2D from_map;

void main() {
    vec2 t = 1.0 / vec2(textureSize(from_map, 0));
    vec3 sum = textureLod(from_map, uv, 0.0).rgb * 4.0;
    for (int k = -1; k <= 1; k += 2) {
        sum += 2.0 * textureLod(from_map, uv + vec2(k, 0) * t, 0.0).rgb;
        sum += 2.0 * textureLod(from_map, uv + vec2(0, k) * t, 0.0).rgb;
        sum += textureLod(from_map, uv + vec2(k, k) * t, 0.0).rgb;
        sum += textureLod(from_map, uv + vec2(k, -k) * t, 0.0).rgb;
    }
    out_color = vec4(sum / 16.0, 1.0);
}
