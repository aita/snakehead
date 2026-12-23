#version 450
// SPDX-License-Identifier: MIT
layout(location = 0) in vec3 position;
layout(location = 1) in vec3 normal;
layout(location = 2) in uint index;
layout(location = 0) out vec3 world_normal;
layout(set = 1, binding = 0) uniform Frame { mat4 view_proj; vec4 turn; };
vec3 rotate(vec4 q, vec3 v) { return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }
void main() {
    world_normal = rotate(turn, normal);
    gl_Position = view_proj * vec4(rotate(turn, position) + vec3(float(index) * 2.6 - 1.3, 0.0, 0.0), 1.0);
}
