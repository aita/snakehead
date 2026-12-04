// A port of Syoyo Fujita's aobench (https://github.com/syoyo/aobench), Copyright 2024 Syoyo Fujita,
// under the BSD 3-Clause License (snakehead/tools/bench_drafts/langs/LICENSE-AOBENCH).
#include "../c/mt.h"
#include <cmath>
#include <vector>
#include <numbers>
constexpr int NAO = 8;
struct Vec {
    double x, y, z;
    Vec operator+(Vec o) const { return {x + o.x, y + o.y, z + o.z}; }
    Vec operator-(Vec o) const { return {x - o.x, y - o.y, z - o.z}; }
    Vec scale(double s) const { return {x * s, y * s, z * s}; }
    double dot(Vec o) const { return x * o.x + y * o.y + z * o.z; }
    Vec cross(Vec o) const { return {y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x}; }
    Vec normalized() const { double l = std::sqrt(dot(*this)); if (l > 1.0e-17) return {x / l, y / l, z / l}; return *this; }
};
struct Ray { Vec org, dir; };
struct Sphere { Vec center; double radius; };
struct Plane { Vec p, n; };
struct Isect { double t; Vec p, n; bool hit; };
static MT rng;
static void ray_sphere(Isect &is, const Ray &r, const Sphere &s) {
    Vec rs = r.org - s.center;
    double b = rs.dot(r.dir), c = rs.dot(rs) - s.radius * s.radius, d = b * b - c;
    if (d > 0.0) { double t = -b - std::sqrt(d); if (0.0 < t && t < is.t) { is.t = t; is.hit = true; is.p = r.org + r.dir.scale(t); is.n = (is.p - s.center).normalized(); } }
}
static void ray_plane(Isect &is, const Ray &r, const Plane &pl) {
    double d = -pl.p.dot(pl.n), v = r.dir.dot(pl.n);
    if (std::abs(v) < 1.0e-17) return;
    double t = -(r.org.dot(pl.n) + d) / v;
    if (0.0 < t && t < is.t) { is.t = t; is.hit = true; is.p = r.org + r.dir.scale(t); is.n = pl.n; }
}
static std::pair<Vec, Vec> ortho_basis(Vec n) {
    Vec v;
    if (-0.6 < n.x && n.x < 0.6) v = {1, 0, 0}; else if (-0.6 < n.y && n.y < 0.6) v = {0, 1, 0};
    else if (-0.6 < n.z && n.z < 0.6) v = {0, 0, 1}; else v = {1, 0, 0};
    Vec b0 = v.cross(n).normalized();
    return {b0, n.cross(b0).normalized()};
}
static void trace(Isect &is, const Ray &r, const std::vector<Sphere> &sp, const Plane &pl) {
    is.t = 1.0e17; is.hit = false;
    for (auto &s : sp) ray_sphere(is, r, s);
    ray_plane(is, r, pl);
}
static double ambient_occlusion(Isect &is, Isect &occ, const std::vector<Sphere> &sp, const Plane &pl) {
    Vec p = is.p + is.n.scale(0.0001);
    auto [b0, b1] = ortho_basis(is.n);
    Vec b2 = is.n;
    double occlusion = 0.0;
    for (int k = 0; k < NAO * NAO; k++) {
        double theta = std::sqrt(mt_random(&rng)), phi = 2.0 * std::numbers::pi * mt_random(&rng);
        double x = std::cos(phi) * theta, y = std::sin(phi) * theta, z = std::sqrt(1.0 - theta * theta);
        Vec dir{x * b0.x + y * b1.x + z * b2.x, x * b0.y + y * b1.y + z * b2.y, x * b0.z + y * b1.z + z * b2.z};
        trace(occ, Ray{p, dir}, sp, pl);
        if (occ.hit) occlusion += 1.0;
    }
    return (NAO * NAO - occlusion) / (NAO * NAO);
}
static int clampi(double f) { long i = (long)(f * 255.5); return i < 0 ? 0 : i > 255 ? 255 : (int)i; }
int main(int argc, char **argv) {
    int size = argc > 1 ? atoi(argv[1]) : 32, nsub = argc > 2 ? atoi(argv[2]) : 2, w = size, h = size;
    std::vector<Sphere> sp{{{-2.0, 0.0, -3.5}, 0.5}, {{-0.5, 0.0, -3.0}, 0.5}, {{1.0, 0.0, -2.2}, 0.5}};
    Plane pl{{0.0, -0.5, 0.0}, {0.0, 1.0, 0.0}};
    mt_seed(&rng, 0);
    double start = now();
    std::vector<int> img;
    Vec origin{0, 0, 0}; Isect is{0, origin, origin, false}, occ = is;
    for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++) {
            double col = 0.0;
            for (int v = 0; v < nsub; v++)
                for (int u = 0; u < nsub; u++) {
                    double px = (x + (double)u / nsub - w / 2.0) / (w / 2.0), py = -(y + (double)v / nsub - h / 2.0) / (h / 2.0);
                    trace(is, Ray{origin, Vec{px, py, -1.0}.normalized()}, sp, pl);
                    if (is.hit) col += ambient_occlusion(is, occ, sp, pl);
                }
            img.push_back(clampi(col / (nsub * nsub)));
        }
    double elapsed = now() - start;
    long long total = 0, weighted = 0;
    for (size_t i = 0; i < img.size(); i++) { total += img[i]; weighted += (long long)(i + 1) * img[i]; }
    printf("aobench %dx%d, %dx%d subsamples\n%lld %lld\n%d %d %d\n", size, size, nsub, nsub, total, weighted, img[0], img[img.size() / 2], img.back());
    fprintf(stderr, "render: %.4f s\n", elapsed);
}
