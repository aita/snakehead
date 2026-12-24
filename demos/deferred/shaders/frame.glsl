// SPDX-License-Identifier: MIT
// What every pass reads: renderer.py writes it once a frame (Renderer.write_frame).
// FRAME_SET is where SDL wants uniform buffers: 1 vertex, 3 fragment, 2 compute.

layout(std140, set = FRAME_SET, binding = 0) uniform Frame {
    mat4 view_proj;         // with this frame's jitter
    mat4 view;
    mat4 inverse_view;
    mat4 steady_view_proj;  // without the jitter, for motion vectors
    mat4 last_view_proj;    // the last frame's, without its jitter
    mat4 cascades[4];       // world to each shadow map
    vec4 cascade_ends;      // view distances
    vec4 cascade_texels;    // the size of a texel in the world
    vec4 eye;               // w: the near plane
    vec4 sun;               // towards it; w: seconds
    vec4 sun_color;
    vec4 screen;            // width, height, 1 / width, 1 / height
    vec4 lens;              // the projection's scales; the jitter (clip units)
    vec4 counts;            // lights, frame, exposure, history (0 none, 1 there, 2 to blend)
    vec4 switches;          // shadows, ambient occlusion, reflections, bloom
};

const uvec3 CLUSTERS = uvec3(16, 9, 24);
const uint CLUSTER_WORDS = 64u;  // a count, then the lights' numbers
const float CLUSTER_NEAR = 1.0;
const float CLUSTER_FAR = 160.0;

const float PI = 3.14159265;

// (depth is near / distance: 1 at the near plane, 0 infinitely far)
float distance_of(float depth) { return eye.w / max(depth, 1e-7); }

// the point of the view at uv (0, 0 above left) that is at this distance along the view
vec3 view_point(vec2 uv, float along) {
    vec2 clip = vec2(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0) - lens.zw;
    return vec3(clip / lens.xy, -1.0) * along;
}

vec2 clip_to_uv(vec2 clip) { return vec2(clip.x * 0.5 + 0.5, 0.5 - clip.y * 0.5); }

// a unit vector as two numbers: the octahedron folded flat
vec2 pack_normal(vec3 n) {
    n /= abs(n.x) + abs(n.y) + abs(n.z);
    vec2 side = vec2(n.x >= 0.0 ? 1.0 : -1.0, n.y >= 0.0 ? 1.0 : -1.0);
    return n.z >= 0.0 ? n.xy : (1.0 - abs(n.yx)) * side;
}

vec3 unpack_normal(vec2 e) {
    vec3 n = vec3(e, 1.0 - abs(e.x) - abs(e.y));
    float t = max(-n.z, 0.0);
    n.x += n.x >= 0.0 ? -t : t;
    n.y += n.y >= 0.0 ? -t : t;
    return normalize(n);
}

float luminance(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }

// noise whose neighbours differ as much as they can, another pattern each frame
float dither(vec2 pixel) {
    pixel += 5.588238 * mod(counts.y, 64.0);
    return fract(52.9829189 * fract(dot(pixel, vec2(0.06711056, 0.00583715))));
}

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
