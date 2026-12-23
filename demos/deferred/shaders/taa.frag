// SPDX-License-Identifier: MIT
#version 450
// Temporal antialiasing: each frame samples other points of the pixels, and most of a pixel's
// colour is what the last frames showed at the point it draws. What cannot be there any more
// (outside the colours round the pixel now) is pulled back to them.
#extension GL_GOOGLE_include_directive : require
#define FRAME_SET 3
#include "frame.glsl"
layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 out_color;
layout(set = 2, binding = 0) uniform sampler2D light_map;
layout(set = 2, binding = 1) uniform sampler2D history_map;
layout(set = 2, binding = 2) uniform sampler2D motion_map;
layout(set = 2, binding = 3) uniform sampler2D depth_map;

// colours squeezed to 0..1, so one very bright sample does not outweigh its neighbours, as
// brightness and two differences
vec3 squeeze(vec3 c) {
    c = max(c, vec3(0.0));
    c /= 1.0 + luminance(c);
    return vec3(dot(c, vec3(0.25, 0.5, 0.25)), dot(c, vec3(0.5, 0.0, -0.5)), dot(c, vec3(-0.25, 0.5, -0.25)));
}

vec3 release(vec3 y) {
    vec3 c = max(vec3(y.x + y.y - y.z, y.x + y.z, y.x - y.y - y.z), vec3(0.0));
    return c / max(1.0 - luminance(c), 1e-3);
}

// the history between its pixels, by the Catmull-Rom curve, which keeps it sharp
vec3 history(vec2 at) {
    vec2 p = at * screen.xy;
    vec2 middle = floor(p - 0.5) + 0.5;
    vec2 f = p - middle;
    vec2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
    vec2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
    vec2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
    vec2 w3 = f * f * (-0.5 + 0.5 * f);
    vec2 w12 = w1 + w2;
    vec2 p0 = (middle - 1.0) * screen.zw, p12 = (middle + w2 / w12) * screen.zw, p3 = (middle + 2.0) * screen.zw;
    vec4 sum = vec4(textureLod(history_map, vec2(p12.x, p0.y), 0.0).rgb, 1.0) * w12.x * w0.y;
    sum += vec4(textureLod(history_map, vec2(p0.x, p12.y), 0.0).rgb, 1.0) * w0.x * w12.y;
    sum += vec4(textureLod(history_map, p12, 0.0).rgb, 1.0) * w12.x * w12.y;
    sum += vec4(textureLod(history_map, vec2(p3.x, p12.y), 0.0).rgb, 1.0) * w3.x * w12.y;
    sum += vec4(textureLod(history_map, vec2(p12.x, p3.y), 0.0).rgb, 1.0) * w12.x * w3.y;
    return max(sum.rgb / sum.w, vec3(0.0));
}

void main() {
    ivec2 here = ivec2(gl_FragCoord.xy);
    ivec2 last = ivec2(screen.xy) - 1;
    vec3 now = squeeze(texelFetch(light_map, here, 0).rgb);
    if (counts.w < 2.0) {
        out_color = vec4(texelFetch(light_map, here, 0).rgb, 1.0);
        return;
    }
    vec3 mean = vec3(0.0), square = vec3(0.0);
    float nearest = -1.0;
    ivec2 front = here;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            ivec2 at = clamp(here + ivec2(x, y), ivec2(0), last);
            vec3 c = squeeze(texelFetch(light_map, at, 0).rgb);
            mean += c;
            square += c * c;
            float depth = texelFetch(depth_map, at, 0).r;
            if (depth > nearest) {
                nearest = depth;
                front = at;
            }
        }
    }
    mean /= 9.0;
    vec3 spread = sqrt(max(square / 9.0 - mean * mean, vec3(0.0)));

    // an edge moves with the object in front
    vec2 motion;
    if (nearest > 0.0) {
        motion = texelFetch(motion_map, front, 0).xy;
    } else {
        vec4 clip = last_view_proj * vec4(mat3(inverse_view) * view_point(uv + lens.zw * vec2(0.5, -0.5), 1.0), 0.0);
        motion = clip_to_uv(clip.xy / clip.w) - uv;
    }
    vec2 before = uv + motion;
    if (any(lessThan(before, vec2(0.0))) || any(greaterThan(before, vec2(1.0)))) {
        out_color = vec4(release(now), 1.0);
        return;
    }
    vec3 old = squeeze(history(before));
    vec3 off = old - mean;
    vec3 unit = abs(off) / max(spread * 1.25, vec3(1e-4));
    float most = max(unit.x, max(unit.y, unit.z));
    if (most > 1.0) old = mean + off / most;
    out_color = vec4(release(mix(old, now, 0.09)), 1.0);
}
