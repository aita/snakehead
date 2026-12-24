// SPDX-License-Identifier: MIT
#version 450
// The sky as one face of a cube map: sunlight scattered once by air, haze and ozone on its way
// to the eye, with an even glow for the light scattered more often. Lengths are in kilometres.
#extension GL_GOOGLE_include_directive : require
#include "cube.glsl"

layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 out_color;

const float GROUND = 6360.0;
const float TOP = 6460.0;
// what a kilometre at sea level scatters and absorbs, for red, green and blue
const vec3 AIR = vec3(5.802e-3, 13.558e-3, 33.1e-3);
const float HAZE = 5.0e-3;
const float HAZE_LOST = 5.6e-3;
const vec3 OZONE = vec3(0.650e-3, 1.881e-3, 0.085e-3);

float to_top(vec3 p, vec3 d) {
    float b = dot(p, d);
    return -b + sqrt(max(b * b - dot(p, p) + TOP * TOP, 0.0));
}

vec3 densities(vec3 p) {
    float h = max(length(p) - GROUND, 0.0);
    return vec3(exp(-h / 8.0), exp(-h / 1.2), max(0.0, 1.0 - abs(h - 25.0) / 15.0));
}

vec3 lost(vec3 depth) { return AIR * depth.x + HAZE_LOST * depth.y + OZONE * depth.z; }

vec3 sky(vec3 d) {
    vec3 sun = pass_sun.xyz;
    vec3 p = vec3(0.0, GROUND + 0.3, 0.0);
    float cosine = dot(d, sun);
    float air_phase = 3.0 / (16.0 * PI) * (1.0 + cosine * cosine);
    float g = 0.76;
    float haze_phase = (1.0 - g * g) / (4.0 * PI * pow(1.0 + g * g - 2.0 * g * cosine, 1.5));
    const int STEPS = 32;
    float far = to_top(p, d);
    vec3 depth = vec3(0.0), sum = vec3(0.0);
    float t = 0.0;
    for (int i = 0; i < STEPS; i++) {
        // shorter steps near the eye, where the air is thick
        float next = far * pow(float(i + 1) / float(STEPS), 2.5);
        float dt = next - t;
        vec3 q = p + d * (t + dt * 0.5);
        t = next;
        vec3 here = densities(q);
        depth += here * dt * 0.5;
        vec3 to_sun = vec3(0.0);
        float s = to_top(q, sun) / 8.0;
        for (int j = 0; j < 8; j++) to_sun += densities(q + sun * s * (float(j) + 0.5)) * s;
        vec3 light = exp(-lost(depth + to_sun));
        vec3 again = exp(-lost(depth)) * exp(-lost(to_sun) * 0.25) * 0.045;
        sum += dt * (light * (AIR * here.x * air_phase + HAZE * here.y * haze_phase)
                     + again * (AIR * here.x + HAZE * here.y));
        depth += here * dt * 0.5;
    }
    return sum * pass.z;
}

float value(vec2 p) {
    vec2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    vec4 h = fract(sin(vec4(dot(i, vec2(127.1, 311.7)), dot(i + vec2(1.0, 0.0), vec2(127.1, 311.7)),
                            dot(i + vec2(0.0, 1.0), vec2(127.1, 311.7)), dot(i + 1.0, vec2(127.1, 311.7)))) * 43758.5453);
    return mix(mix(h.x, h.y, f.x), mix(h.z, h.w, f.x), f.y);
}

// thin high clouds, drawn out along the wind
float clouds(vec3 d) {
    vec2 p = d.xz / (d.y + 0.12) * vec2(0.9, 2.2);
    p += 0.8 * vec2(value(p * 1.7), value(p * 1.7 + 9.0));
    float sum = 0.0, part = 0.5;
    for (int i = 0; i < 6; i++) {
        sum += part * value(p);
        p = p * 2.03 + 17.0;
        part *= 0.5;
    }
    return smoothstep(0.48, 0.85, sum) * smoothstep(0.02, 0.25, d.y);
}

void main() {
    vec3 d = face_direction(uv);
    vec3 color = sky(normalize(vec3(d.x, max(d.y, 0.004), d.z)));
    if (d.y > 0.0) {
        float cosine = max(dot(d, pass_sun.xyz), 0.0);
        vec3 lit = sky(normalize(pass_sun.xyz + vec3(0.0, 0.12, 0.0))) * (0.16 + 0.5 * pow(cosine, 6.0));
        color = mix(color, lit + color * 0.55, clouds(d) * 0.75);
    } else {
        color *= mix(1.0, 0.12, smoothstep(0.0, 0.25, -d.y));  // the dark ground
    }
    out_color = vec4(color, 1.0);
}
