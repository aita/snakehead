// A port of Syoyo Fujita's aobench (https://github.com/syoyo/aobench), Copyright 2024 Syoyo Fujita,
// under the BSD 3-Clause License (snakehead/tools/bench_drafts/langs/LICENSE-AOBENCH).
#include "mt.h"
#include <math.h>
#define NAO 8
typedef struct { double x, y, z; } Vec;
static Vec add(Vec a, Vec b) { return (Vec){a.x + b.x, a.y + b.y, a.z + b.z}; }
static Vec sub(Vec a, Vec b) { return (Vec){a.x - b.x, a.y - b.y, a.z - b.z}; }
static Vec scale(Vec a, double s) { return (Vec){a.x * s, a.y * s, a.z * s}; }
static double dot(Vec a, Vec b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static Vec cross(Vec a, Vec b) { return (Vec){a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}; }
static Vec normalized(Vec a) { double l = sqrt(dot(a, a)); if (l > 1.0e-17) return (Vec){a.x / l, a.y / l, a.z / l}; return a; }
typedef struct { Vec org, dir; } Ray;
typedef struct { Vec center; double radius; } Sphere;
typedef struct { Vec p, n; } Plane;
typedef struct { double t; Vec p, n; int hit; } Isect;
static MT rng;
static void ray_sphere(Isect *is, Ray r, const Sphere *s) {
    Vec rs = sub(r.org, s->center);
    double b = dot(rs, r.dir), c = dot(rs, rs) - s->radius * s->radius, d = b * b - c;
    if (d > 0.0) {
        double t = -b - sqrt(d);
        if (0.0 < t && t < is->t) { is->t = t; is->hit = 1; is->p = add(r.org, scale(r.dir, t)); is->n = normalized(sub(is->p, s->center)); }
    }
}
static void ray_plane(Isect *is, Ray r, const Plane *pl) {
    double d = -dot(pl->p, pl->n), v = dot(r.dir, pl->n);
    if (fabs(v) < 1.0e-17) return;
    double t = -(dot(r.org, pl->n) + d) / v;
    if (0.0 < t && t < is->t) { is->t = t; is->hit = 1; is->p = add(r.org, scale(r.dir, t)); is->n = pl->n; }
}
static void ortho_basis(Vec n, Vec *b0, Vec *b1) {
    Vec v;
    if (-0.6 < n.x && n.x < 0.6) v = (Vec){1, 0, 0};
    else if (-0.6 < n.y && n.y < 0.6) v = (Vec){0, 1, 0};
    else if (-0.6 < n.z && n.z < 0.6) v = (Vec){0, 0, 1};
    else v = (Vec){1, 0, 0};
    *b0 = normalized(cross(v, n)); *b1 = normalized(cross(n, *b0));
}
static void trace(Isect *is, Ray r, const Sphere *sp, int ns, const Plane *pl) {
    is->t = 1.0e17; is->hit = 0;
    for (int i = 0; i < ns; i++) ray_sphere(is, r, &sp[i]);
    ray_plane(is, r, pl);
}
static double ambient_occlusion(Isect *is, Isect *occ, const Sphere *sp, int ns, const Plane *pl) {
    Vec p = add(is->p, scale(is->n, 0.0001)), b0, b1, b2 = is->n;
    ortho_basis(is->n, &b0, &b1);
    double occlusion = 0.0;
    for (int k = 0; k < NAO * NAO; k++) {
        double theta = sqrt(mt_random(&rng)), phi = 2.0 * M_PI * mt_random(&rng);
        double x = cos(phi) * theta, y = sin(phi) * theta, z = sqrt(1.0 - theta * theta);
        Vec dir = {x * b0.x + y * b1.x + z * b2.x, x * b0.y + y * b1.y + z * b2.y, x * b0.z + y * b1.z + z * b2.z};
        trace(occ, (Ray){p, dir}, sp, ns, pl);
        if (occ->hit) occlusion += 1.0;
    }
    return (NAO * NAO - occlusion) / (NAO * NAO);
}
static int clampi(double f) { long i = (long)(f * 255.5); if (i < 0) i = 0; if (i > 255) i = 255; return (int)i; }
int main(int argc, char **argv) {
    int size = argc > 1 ? atoi(argv[1]) : 32, nsub = argc > 2 ? atoi(argv[2]) : 2, w = size, h = size;
    Sphere sp[3] = {{{-2.0, 0.0, -3.5}, 0.5}, {{-0.5, 0.0, -3.0}, 0.5}, {{1.0, 0.0, -2.2}, 0.5}};
    Plane pl = {{0.0, -0.5, 0.0}, {0.0, 1.0, 0.0}};
    mt_seed(&rng, 0);
    double start = now();
    int *img = malloc(sizeof(int) * w * h); int n = 0;
    Vec origin = {0, 0, 0}; Isect is = {0, origin, origin, 0}, occ = is;
    for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++) {
            double col = 0.0;
            for (int v = 0; v < nsub; v++)
                for (int u = 0; u < nsub; u++) {
                    double px = (x + (double)u / nsub - w / 2.0) / (w / 2.0);
                    double py = -(y + (double)v / nsub - h / 2.0) / (h / 2.0);
                    trace(&is, (Ray){origin, normalized((Vec){px, py, -1.0})}, sp, 3, &pl);
                    if (is.hit) col += ambient_occlusion(&is, &occ, sp, 3, &pl);
                }
            img[n++] = clampi(col / (nsub * nsub));
        }
    double elapsed = now() - start;
    long long total = 0, weighted = 0;
    for (int i = 0; i < n; i++) { total += img[i]; weighted += (long long)(i + 1) * img[i]; }
    printf("aobench %dx%d, %dx%d subsamples\n%lld %lld\n%d %d %d\n", size, size, nsub, nsub, total, weighted, img[0], img[n / 2], img[n - 1]);
    fprintf(stderr, "render: %.4f s\n", elapsed);
    return 0;
}
