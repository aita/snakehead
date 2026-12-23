// SPDX-License-Identifier: MIT
#version 450
// Lights the G-buffer: the sun, the point lights of the pixel's cluster, the ambient.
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
struct Light { vec4 position_reach; vec4 color; };
layout(std430, set = 2, binding = 4) readonly buffer Lights { Light lights[]; };
layout(std430, set = 2, binding = 5) readonly buffer Clusters { uint clusters[]; };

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

void main() {
    float depth = texelFetch(depth_map, ivec2(gl_FragCoord.xy), 0).r;
    vec3 ray = mat3(inverse_view) * view_point(uv, 1.0);
    if (depth == 0.0) {
        float up = normalize(ray).y;
        out_color = vec4(mix(vec3(0.5, 0.35, 0.25), vec3(0.05, 0.1, 0.25), clamp(up * 2.0, 0.0, 1.0)), 1.0);
        return;
    }
    vec4 albedo = texelFetch(albedo_map, ivec2(gl_FragCoord.xy), 0);
    vec4 packed_normal = texelFetch(normal_map, ivec2(gl_FragCoord.xy), 0);
    vec3 emissive = texelFetch(emissive_map, ivec2(gl_FragCoord.xy), 0).rgb;
    float along = distance_of(depth);
    Surface s;
    s.position = eye.xyz + ray * along;
    s.normal = unpack_normal(packed_normal.xy);
    s.to_eye = -normalize(ray);
    s.diffuse = albedo.rgb * (1.0 - albedo.a);
    s.f0 = mix(vec3(0.04), albedo.rgb, albedo.a);
    s.roughness = clamp(packed_normal.z, 0.045, 1.0);

    vec3 color = emissive;
    color += reflected(s, sun.xyz, 0.0) * sun_color.rgb;
    color += point_lights(s, along);
    color += (s.diffuse + s.f0 * 0.5) * mix(vec3(0.06, 0.05, 0.05), vec3(0.12, 0.16, 0.25), s.normal.y * 0.5 + 0.5);
    out_color = vec4(color, 1.0);
}
