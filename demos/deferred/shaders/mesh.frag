// SPDX-License-Identifier: MIT
#version 450
// Writes the G-buffer: what the surface is, not how it is lit.
#extension GL_GOOGLE_include_directive : require
#define FRAME_SET 3
#include "frame.glsl"

layout(location = 0) in vec3 in_normal;
layout(location = 1) in vec3 in_position;
layout(location = 2) in vec4 in_clip;
layout(location = 3) in vec4 in_last_clip;
layout(location = 4) flat in uint in_object;

struct Material {
    vec4 albedo_metallic;
    vec4 emissive_roughness;
    vec4 pattern;  // x: 1 tiles, 2 glows by its height; y: that height
};
layout(std430, set = 2, binding = 0) readonly buffer Materials { Material materials[]; };

layout(location = 0) out vec4 out_albedo;    // rgb, metallic
layout(location = 1) out vec4 out_normal;    // the packed normal, roughness
layout(location = 2) out vec4 out_emissive;
layout(location = 3) out vec2 out_motion;    // where the point was, in uv

// 1 on the lines of a grid, as wide as asked but no thinner than a pixel, and then fainter
float grid(vec2 p, float width) {
    vec2 pixel = fwidth(p);
    vec2 drawn = max(vec2(width), pixel);
    vec2 d = abs(fract(p - 0.5) - 0.5);
    vec2 line = (1.0 - smoothstep(drawn - pixel * 0.5, drawn + pixel, d)) * width / drawn;
    return max(line.x, line.y);
}

void main() {
    Material m = materials[in_object];
    vec3 albedo = m.albedo_metallic.rgb;
    vec3 emissive = m.emissive_roughness.rgb;
    float roughness = m.emissive_roughness.w;
    if (m.pattern.x == 1.0) {
        vec2 tile = in_position.xz / 4.0;
        float random = hash(floor(tile));
        float seam = grid(tile, 0.008);
        albedo *= mix(0.75 + 0.5 * random, 0.25, seam);
        roughness = mix(roughness + 0.22 * hash(floor(tile) + 7.0), 0.9, seam);
    } else if (m.pattern.x == 2.0) {
        emissive *= smoothstep(m.pattern.y, m.pattern.y + 1.0, in_position.y);
    }
    vec2 uv = clip_to_uv(in_clip.xy / in_clip.w);
    vec2 last_uv = clip_to_uv(in_last_clip.xy / in_last_clip.w);
    out_albedo = vec4(albedo, m.albedo_metallic.w);
    out_normal = vec4(pack_normal(normalize(in_normal)), roughness, 0.0);
    out_emissive = vec4(emissive, 1.0);
    out_motion = last_uv - uv;
}
