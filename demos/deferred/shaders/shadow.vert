// SPDX-License-Identifier: MIT
#version 450
// An object seen from the sun, for one cascade.
layout(location = 0) in vec3 position;
layout(location = 1) in vec3 normal;
layout(location = 2) in uint object;
layout(std430, set = 0, binding = 0) readonly buffer Transforms { vec4 transforms[]; };
layout(std140, set = 1, binding = 0) uniform Cascade { mat4 to_map; };

vec3 rotate(vec4 q, vec3 v) { return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }

void main() {
    vec4 place = transforms[object * 2u];
    vec4 turn = transforms[object * 2u + 1u];
    gl_Position = to_map * vec4(rotate(turn, position * place.w) + place.xyz, 1.0);
}
