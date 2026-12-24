// SPDX-License-Identifier: MIT
// For the passes that draw one face of a cube map.

layout(std140, set = 3, binding = 1) uniform Pass {
    vec4 pass;  // the face, the roughness it is for, the sunlight above the air
    vec4 pass_sun;
};

vec3 face_direction(vec2 uv) {
    vec2 p = uv * 2.0 - 1.0;
    switch (int(pass.x)) {
        case 0: return normalize(vec3(1.0, -p.y, -p.x));
        case 1: return normalize(vec3(-1.0, -p.y, p.x));
        case 2: return normalize(vec3(p.x, 1.0, p.y));
        case 3: return normalize(vec3(p.x, -1.0, -p.y));
        case 4: return normalize(vec3(p.x, -p.y, 1.0));
        default: return normalize(vec3(-p.x, -p.y, -1.0));
    }
}

// n points spread evenly over the unit square (Hammersley)
vec2 spread(uint i, uint n) {
    uint b = bitfieldReverse(i);
    return vec2((float(i) + 0.5) / float(n), float(b) * 2.3283064365386963e-10);
}

mat3 around(vec3 n) {
    vec3 up = abs(n.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
    vec3 t = normalize(cross(up, n));
    return mat3(t, cross(n, t), n);
}

const float PI = 3.14159265;

// a half vector as GGX of this alpha spreads them about z
vec3 ggx_half(vec2 u, float a) {
    float c2 = (1.0 - u.x) / (1.0 + (a * a - 1.0) * u.x);
    float s = sqrt(1.0 - c2);
    return vec3(s * cos(2.0 * PI * u.y), s * sin(2.0 * PI * u.y), sqrt(c2));
}
