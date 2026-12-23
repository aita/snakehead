// SPDX-License-Identifier: MIT
#version 450
// The display's rectangles, placed in pixels.
#extension GL_GOOGLE_include_directive : require
#define FRAME_SET 1
#include "frame.glsl"
layout(location = 0) in vec2 position;
layout(location = 1) in vec2 texel;
layout(location = 2) in uint color;
layout(location = 0) out vec2 out_texel;
layout(location = 1) out vec4 out_color;
void main() {
    out_texel = texel;
    out_color = unpackUnorm4x8(color);
    vec2 p = position * screen.zw;
    gl_Position = vec4(p.x * 2.0 - 1.0, 1.0 - p.y * 2.0, 0.0, 1.0);
}
