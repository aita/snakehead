// SPDX-License-Identifier: MIT
#version 450
// The G-buffer's vertices: a mesh drawn many times, each at the transform its index names.
#extension GL_GOOGLE_include_directive : require
#define FRAME_SET 1
#include "frame.glsl"

layout(location = 0) in vec3 position;
layout(location = 1) in vec3 normal;
layout(location = 2) in uint object;

// position and scale, then a quaternion, for each object
layout(std430, set = 0, binding = 0) readonly buffer Transforms { vec4 transforms[]; };
layout(std430, set = 0, binding = 1) readonly buffer LastTransforms { vec4 last_transforms[]; };

layout(location = 0) out vec3 out_normal;
layout(location = 1) out vec3 out_position;
layout(location = 2) out vec4 out_clip;
layout(location = 3) out vec4 out_last_clip;
layout(location = 4) flat out uint out_object;

vec3 rotate(vec4 q, vec3 v) { return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }

void main() {
    vec4 place = transforms[object * 2u];
    vec4 turn = transforms[object * 2u + 1u];
    vec4 last_place = last_transforms[object * 2u];
    vec4 last_turn = last_transforms[object * 2u + 1u];
    vec4 world = vec4(rotate(turn, position * place.w) + place.xyz, 1.0);
    vec4 last_world = vec4(rotate(last_turn, position * last_place.w) + last_place.xyz, 1.0);
    out_normal = rotate(turn, normal);
    out_position = world.xyz;
    out_clip = steady_view_proj * world;
    out_last_clip = last_view_proj * last_world;
    out_object = object;
    gl_Position = view_proj * world;
}
