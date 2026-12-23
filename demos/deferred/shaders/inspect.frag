// SPDX-License-Identifier: MIT
#version 450
// Shows what one of the targets holds instead of the lit picture.
#extension GL_GOOGLE_include_directive : require
#define FRAME_SET 3
#include "frame.glsl"
layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 out_color;
layout(set = 2, binding = 0) uniform sampler2D albedo_map;
layout(set = 2, binding = 1) uniform sampler2D normal_map;
layout(set = 2, binding = 2) uniform sampler2D emissive_map;
layout(set = 2, binding = 3) uniform sampler2D depth_map;
layout(set = 2, binding = 4) uniform sampler2D open_map;
layout(set = 2, binding = 5) uniform sampler2D motion_map;
layout(set = 2, binding = 6) uniform sampler2DArray shadow_maps;
layout(std430, set = 2, binding = 7) readonly buffer Clusters { uint clusters[]; };
layout(std140, set = 3, binding = 1) uniform Pass { vec4 pass; };  // x: which

vec3 heat(float x) { return clamp(vec3(x * 3.0 - 1.0, 1.5 - abs(x * 3.0 - 1.5), 1.2 - x * 2.4), 0.0, 1.0); }

void main() {
    float depth = textureLod(depth_map, uv, 0.0).r;
    float along = distance_of(depth);
    vec4 surface = textureLod(normal_map, uv, 0.0);
    vec3 c = vec3(0.0);
    switch (int(pass.x)) {
        case 1: c = pow(textureLod(albedo_map, uv, 0.0).rgb, vec3(1.0 / 2.2)); break;
        case 2: c = depth > 0.0 ? unpack_normal(surface.xy) * 0.5 + 0.5 : vec3(0.0); break;
        case 3: c = vec3(surface.z, textureLod(albedo_map, uv, 0.0).a, 0.0); break;  // roughness, metallic
        case 4: c = pow(textureLod(emissive_map, uv, 0.0).rgb, vec3(1.0 / 2.2)); break;
        case 5: c = vec3(fract(log2(along)), 1.0 - along / 100.0, 1.0 - along / 25.0) * step(1e-9, depth); break;
        case 6: c = vec3(textureLod(open_map, uv, 0.0).r); break;
        case 7: c = vec3(textureLod(motion_map, uv, 0.0).xy * screen.xy / 16.0 + 0.5, 0.5); break;
        case 8: {  // how many lights each cluster lists
            float slice = along < CLUSTER_NEAR ? 0.0
                : log(along / CLUSTER_NEAR) / log(CLUSTER_FAR / CLUSTER_NEAR) * float(CLUSTERS.z);
            uvec3 k = uvec3(uv * vec2(CLUSTERS.xy), min(slice, float(CLUSTERS.z) - 1.0));
            uint found = clusters[(k.x + CLUSTERS.x * (k.y + CLUSTERS.y * k.z)) * CLUSTER_WORDS];
            c = heat(float(found) / 24.0) * (0.55 + 0.45 * surface.x) * step(1e-9, depth);
            break;
        }
        case 9: {  // the four shadow maps
            vec2 p = uv * 2.0;
            c = vec3(textureLod(shadow_maps, vec3(fract(p), floor(p.x) + 2.0 * floor(p.y)), 0.0).r);
            break;
        }
    }
    out_color = vec4(c, 1.0);
}
