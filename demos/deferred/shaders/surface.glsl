// SPDX-License-Identifier: MIT
// How a surface reflects: GGX with the height-correlated Smith term, Schlick's Fresnel, Lambert.

struct Surface {
    vec3 position;   // in the world
    vec3 normal;
    vec3 to_eye;
    vec3 diffuse;    // its albedo, none for a metal
    vec3 f0;         // its reflectance seen head-on
    float roughness; // as painted: alpha is its square
};

vec3 fresnel(vec3 f0, float cosine) {
    float k = 1.0 - cosine;
    float k2 = k * k;
    return f0 + (1.0 - f0) * (k2 * k2 * k);
}

// radiance to the eye for light of irradiance 1 (across the ray) from l; widen spreads the
// highlight of a light that is not a point
vec3 reflected(Surface s, vec3 l, float widen) {
    float nl = dot(s.normal, l);
    if (nl <= 0.0) return vec3(0.0);
    float nv = max(dot(s.normal, s.to_eye), 1e-3);
    vec3 h = normalize(l + s.to_eye);
    float nh = max(dot(s.normal, h), 0.0);
    float lh = max(dot(l, h), 0.0);
    float a = clamp(s.roughness * s.roughness + widen, 0.002, 1.0);
    float a2 = a * a;
    float d = nh * nh * (a2 - 1.0) + 1.0;
    float narrow = s.roughness * s.roughness / a;  // keeps the energy of a widened highlight
    float ggx = a2 / (PI * d * d) * narrow * narrow;
    float smith = 0.5 / (nl * sqrt(nv * nv * (1.0 - a2) + a2) + nv * sqrt(nl * nl * (1.0 - a2) + a2));
    vec3 f = fresnel(s.f0, lh);
    return (s.diffuse / PI * (1.0 - f) + ggx * smith * f) * nl;
}
