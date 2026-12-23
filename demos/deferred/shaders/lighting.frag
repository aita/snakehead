// SPDX-License-Identifier: MIT
#version 450
// Lights the G-buffer: the sun with its shadows, the point lights of the pixel's cluster, the
// sky's light, and mirrored rays that hit what the screen shows.
#extension GL_GOOGLE_include_directive : require
#define FRAME_SET 3
#include "frame.glsl"
#include "surface.glsl"

layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 out_color;

layout(set = 2, binding = 0) uniform sampler2D albedo_map;
layout(set = 2, binding = 1) uniform sampler2D normal_map;
layout(set = 2, binding = 2) uniform sampler2D emissive_map;
layout(set = 2, binding = 3) uniform sampler2D depth_map;
layout(set = 2, binding = 4) uniform sampler2D open_map;
layout(set = 2, binding = 5) uniform sampler2DArrayShadow shadow_maps;
layout(set = 2, binding = 6) uniform samplerCube sky_map;
layout(set = 2, binding = 7) uniform samplerCube environment_map;
layout(set = 2, binding = 8) uniform samplerCube irradiance_map;
layout(set = 2, binding = 9) uniform sampler2D reflectance_map;
layout(set = 2, binding = 10) uniform sampler2D history_map;
struct Light { vec4 position_reach; vec4 color; };
layout(std430, set = 2, binding = 11) readonly buffer Lights { Light lights[]; };
layout(std430, set = 2, binding = 12) readonly buffer Clusters { uint clusters[]; };

vec3 point_lights(Surface s, float along) {
    float slice = along < CLUSTER_NEAR ? 0.0
        : log(along / CLUSTER_NEAR) / log(CLUSTER_FAR / CLUSTER_NEAR) * float(CLUSTERS.z);
    uvec3 c = uvec3(uv * vec2(CLUSTERS.xy), min(slice, float(CLUSTERS.z) - 1.0));
    uint first = (c.x + CLUSTERS.x * (c.y + CLUSTERS.y * c.z)) * CLUSTER_WORDS;
    uint found = clusters[first];
    vec3 sum = vec3(0.0);
    for (uint i = 1u; i <= found; i++) {
        Light light = lights[clusters[first + i]];
        vec3 to = light.position_reach.xyz - s.position;
        float d2 = dot(to, to);
        float reach = light.position_reach.w;
        float edge = clamp(1.0 - (d2 * d2) / (reach * reach * reach * reach), 0.0, 1.0);
        float size = light.color.w;
        float fall = edge * edge / max(d2, size * size);
        sum += reflected(s, to / sqrt(d2), size / (2.0 * sqrt(d2) + 1e-3)) * light.color.rgb * fall;
    }
    return sum;
}

// how much of the sun reaches the point, 0 to 1: the mean of a disc of comparisons
float sunlit(vec3 position, vec3 normal, float along) {
    if (switches.x == 0.0) return 1.0;
    float noise = dither(gl_FragCoord.xy);
    // each cascade fades into the next over its last tenth
    int c = 0;
    while (c < 4 && along * (1.0 + 0.1 * noise) > cascade_ends[c]) c++;
    if (c == 4) return 1.0;
    float texel = cascade_texels[c];
    float slope = 1.0 - max(dot(normal, sun.xyz), 0.0);
    vec4 p = cascades[c] * vec4(position + normal * texel * (0.6 + 2.0 * slope), 1.0);
    vec2 middle = clip_to_uv(p.xy);
    float map_size = float(textureSize(shadow_maps, 0).x);
    float radius = max(0.05 / texel, 1.3) / map_size;
    float sum = 0.0;
    for (int i = 0; i < 12; i++) {
        float r = sqrt((float(i) + 0.5) / 12.0) * radius;
        float angle = float(i) * 2.399963 + noise * 2.0 * PI;
        sum += texture(shadow_maps, vec4(middle + r * vec2(cos(angle), sin(angle)), float(c), p.z));
    }
    return sum / 12.0;
}

// follows a mirrored ray through the depth buffer, for surfaces that face up (level: how much):
// the others mirror mostly what the screen does not show; the colour is the last frame's where it hits,
// and w how far to trust it
vec4 mirrored(vec3 position, vec3 direction, float level, float roughness) {
    if (switches.z == 0.0 || counts.w == 0.0 || roughness > 0.45 || level < 0.7) return vec4(0.0);
    float trust = smoothstep(0.45, 0.25, roughness) * smoothstep(0.7, 0.85, level);
    const int STEPS = 28;
    float reach = 26.0;
    float noise = dither(gl_FragCoord.xy + 17.0);
    float before = 0.0;
    for (int i = 0; i < STEPS; i++) {
        float t = (float(i) + noise) / float(STEPS);
        float far = 0.05 + reach * t * t;
        vec4 clip = view_proj * vec4(position + direction * far, 1.0);
        if (clip.w < eye.w) return vec4(0.0);
        vec2 at = clip_to_uv(clip.xy / clip.w);
        if (any(lessThan(at, vec2(0.0))) || any(greaterThan(at, vec2(1.0)))) return vec4(0.0);
        float behind = clip.w - distance_of(textureLod(depth_map, at, 0.0).r);
        if (behind > 0.0 && behind < (far - before) + 0.4) {
            for (int k = 0; k < 5; k++) {  // halve the step to find the surface
                float mid = 0.5 * (before + far);
                clip = view_proj * vec4(position + direction * mid, 1.0);
                at = clip_to_uv(clip.xy / clip.w);
                if (clip.w > distance_of(textureLod(depth_map, at, 0.0).r)) far = mid; else before = mid;
            }
            vec3 other = unpack_normal(textureLod(normal_map, at, 0.0).xy);
            if (dot(other, direction) > 0.1) return vec4(0.0);  // its far side is not on the screen
            vec4 last = last_view_proj * vec4(position + direction * far, 1.0);
            vec2 from = clip_to_uv(last.xy / last.w);
            vec2 edge = smoothstep(vec2(0.0), vec2(0.08), from) * smoothstep(vec2(0.0), vec2(0.08), 1.0 - from);
            vec3 color = textureLod(history_map, from, 0.0).rgb;
            color /= max(1.0, luminance(color) / 12.0);
            return vec4(color, trust * edge.x * edge.y * (1.0 - t * t));
        }
        before = far;
    }
    return vec4(0.0);
}

void main() {
    float depth = texelFetch(depth_map, ivec2(gl_FragCoord.xy), 0).r;
    vec3 ray = mat3(inverse_view) * view_point(uv, 1.0);
    vec3 toward = normalize(ray);
    if (depth == 0.0) {
        float disc = smoothstep(0.99985, 0.99993, dot(toward, sun.xyz));
        out_color = vec4(textureLod(sky_map, toward, 0.0).rgb + disc * sun_color.rgb * 60.0, 1.0);
        return;
    }
    vec4 albedo = texelFetch(albedo_map, ivec2(gl_FragCoord.xy), 0);
    vec4 packed_normal = texelFetch(normal_map, ivec2(gl_FragCoord.xy), 0);
    vec3 emissive = texelFetch(emissive_map, ivec2(gl_FragCoord.xy), 0).rgb;
    float along = distance_of(depth);
    Surface s;
    s.position = eye.xyz + ray * along;
    s.normal = unpack_normal(packed_normal.xy);
    s.to_eye = -toward;
    s.diffuse = albedo.rgb * (1.0 - albedo.a);
    s.f0 = mix(vec3(0.04), albedo.rgb, albedo.a);
    s.roughness = clamp(packed_normal.z, 0.045, 1.0);

    vec3 color = emissive;
    if (dot(s.normal, sun.xyz) > 0.0) {
        color += reflected(s, sun.xyz, 0.0) * sun_color.rgb * sunlit(s.position, s.normal, along);
    }
    color += point_lights(s, along);

    // the sky's light: from all sides for the matt part, from where the eye's ray is mirrored
    // for the shiny one
    float open = textureLod(open_map, uv, 0.0).r;
    float nv = max(dot(s.normal, s.to_eye), 0.0);
    vec3 mirror = reflect(toward, s.normal);
    vec3 shine = textureLod(environment_map, mirror, s.roughness * 5.0).rgb;
    shine *= clamp(pow(nv + open, exp2(-8.0 * s.roughness - 1.0)) - 1.0 + open, 0.0, 1.0);
    vec4 hit = mirrored(s.position + s.normal * 0.001 * along, mirror, s.normal.y, s.roughness);
    shine = mix(shine, hit.rgb, hit.w);
    vec2 scale = textureLod(reflectance_map, vec2(nv, s.roughness), 0.0).rg;
    vec3 share = s.f0 * scale.x + scale.y;
    color += shine * share;
    color += s.diffuse * (1.0 - share) * textureLod(irradiance_map, s.normal, 0.0).rgb * open;

    // haze that lies on the ground
    float slope = abs(ray.y) < 1e-4 ? 1e-4 : ray.y;
    float thick = 0.0035 * exp(-0.07 * eye.y) * (1.0 - exp(-0.07 * slope * along)) / (0.07 * slope);
    vec3 haze = textureLod(environment_map, vec3(toward.x, max(toward.y, 0.02), toward.z), 3.0).rgb;
    color = mix(haze, color, exp(-max(thick * length(ray) - 0.08, 0.0)));
    out_color = vec4(color, 1.0);
}
