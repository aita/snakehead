#version 450
// SPDX-License-Identifier: MIT
layout(location = 0) in vec3 world_normal;
layout(location = 0) out vec4 color;
void main() {
    float light = max(dot(normalize(world_normal), normalize(vec3(0.5, 0.8, 0.6))), 0.0);
    color = vec4(pow(vec3(0.9, 0.45, 0.2) * (0.08 + light), vec3(1.0 / 2.2)), 1.0);
}
