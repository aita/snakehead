// n-body after the Computer Language Benchmarks Game's program, under its Revised BSD license:
// Copyright (c) 2004-2008 Brent Fulgham, 2005-2025 Isaac Gouy (snakehead/tools/bench_drafts/langs/LICENSE-BENCHMARKS-GAME).
#include "mt.h"
#include <math.h>
#define PI 3.141592653589793
#define SOLAR_MASS (4.0 * PI * PI)
#define DPY 365.24
typedef struct { double x, y, z, vx, vy, vz, mass; } Body;
static Body body(double x, double y, double z, double vx, double vy, double vz, double m) { return (Body){x, y, z, vx * DPY, vy * DPY, vz * DPY, m * SOLAR_MASS}; }
static double energy(Body *bs, int n) {
    double e = 0.0;
    for (int i = 0; i < n; i++) {
        Body *b = &bs[i];
        e += 0.5 * b->mass * (b->vx * b->vx + b->vy * b->vy + b->vz * b->vz);
        for (int j = i + 1; j < n; j++) { Body *b2 = &bs[j]; double dx = b->x - b2->x, dy = b->y - b2->y, dz = b->z - b2->z; e -= (b->mass * b2->mass) / sqrt(dx * dx + dy * dy + dz * dz); }
    }
    return e;
}
static void advance(Body *bs, int n, double dt) {
    for (int i = 0; i < n; i++) {
        Body *b = &bs[i];
        for (int j = i + 1; j < n; j++) {
            Body *b2 = &bs[j];
            double dx = b->x - b2->x, dy = b->y - b2->y, dz = b->z - b2->z, d2 = dx * dx + dy * dy + dz * dz;
            double mag = dt / (d2 * sqrt(d2)), bm = b->mass * mag, b2m = b2->mass * mag;
            b->vx -= dx * b2m; b->vy -= dy * b2m; b->vz -= dz * b2m;
            b2->vx += dx * bm; b2->vy += dy * bm; b2->vz += dz * bm;
        }
    }
    for (int i = 0; i < n; i++) { bs[i].x += dt * bs[i].vx; bs[i].y += dt * bs[i].vy; bs[i].z += dt * bs[i].vz; }
}
int main(int argc, char **argv) {
    long steps = argc > 1 ? atol(argv[1]) : 1000;
    Body bs[5] = {
        body(0, 0, 0, 0, 0, 0, 1.0),
        body(4.84143144246472090e+00, -1.16032004402742839e+00, -1.03622044471123109e-01, 1.66007664274403694e-03, 7.69901118419740425e-03, -6.90460016972063023e-05, 9.54791938424326609e-04),
        body(8.34336671824457987e+00, 4.12479856412430479e+00, -4.03523417114321381e-01, -2.76742510726862411e-03, 4.99852801234917238e-03, 2.30417297573763929e-05, 2.85885980666130812e-04),
        body(1.28943695621391310e+01, -1.51111514016986312e+01, -2.23307578892655734e-01, 2.96460137564761618e-03, 2.37847173959480950e-03, -2.96589568540237556e-05, 4.36624404335156298e-05),
        body(1.53796971148509165e+01, -2.59193146099879641e+01, 1.79258772950371181e-01, 2.68067772490389322e-03, 1.62824170038242295e-03, -9.51592254519715870e-05, 5.15138902046611451e-05)};
    double px = 0, py = 0, pz = 0;
    for (int i = 0; i < 5; i++) { px += bs[i].vx * bs[i].mass; py += bs[i].vy * bs[i].mass; pz += bs[i].vz * bs[i].mass; }
    bs[0].vx = -px / SOLAR_MASS; bs[0].vy = -py / SOLAR_MASS; bs[0].vz = -pz / SOLAR_MASS;
    printf("%.9f\n", energy(bs, 5));
    double start = now();
    for (long s = 0; s < steps; s++) advance(bs, 5, 0.01);
    double elapsed = now() - start;
    printf("%.9f\n", energy(bs, 5));
    fprintf(stderr, "time: %.4f s\n", elapsed);
    return 0;
}
