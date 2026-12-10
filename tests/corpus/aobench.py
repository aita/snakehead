"""aobench: ambient occlusion of three spheres on a plane, by ray casting.

A port of Syoyo Fujita's aobench, the classic small renderer benchmark, to the
typed subset: a frozen dataclass with operators as a value type, a mutable
intersection record, math.sqrt/sin/cos, and CPython's random generator (so the
compiled program must draw the same rays). It prints checksums of the image
instead of writing it.

    python aobench.py [size] [subsamples]

Ported from Syoyo Fujita's aobench (https://github.com/syoyo/aobench): Copyright 2024 Syoyo
Fujita, under the BSD 3-Clause License (snakehead/tests/corpus/LICENSE-AOBENCH in this repository).
"""
from __future__ import annotations

import math
import random
import sys
import time
from dataclasses import dataclass
from typing import Final

NAO_SAMPLES: Final = 8


@dataclass(frozen=True)
class Vec:
    x: float
    y: float
    z: float

    def __add__(self, o: Vec) -> Vec:
        return Vec(self.x + o.x, self.y + o.y, self.z + o.z)

    def __sub__(self, o: Vec) -> Vec:
        return Vec(self.x - o.x, self.y - o.y, self.z - o.z)

    def scale(self, s: float) -> Vec:
        return Vec(self.x * s, self.y * s, self.z * s)

    def dot(self, o: Vec) -> float:
        return self.x * o.x + self.y * o.y + self.z * o.z

    def cross(self, o: Vec) -> Vec:
        return Vec(self.y * o.z - self.z * o.y,
                   self.z * o.x - self.x * o.z,
                   self.x * o.y - self.y * o.x)

    def normalized(self) -> Vec:
        length = math.sqrt(self.dot(self))
        if length > 1.0e-17:
            return Vec(self.x / length, self.y / length, self.z / length)
        return self


@dataclass(frozen=True)
class Ray:
    org: Vec
    dir: Vec


@dataclass(frozen=True)
class Sphere:
    center: Vec
    radius: float


@dataclass(frozen=True)
class Plane:
    p: Vec
    n: Vec


@dataclass
class Isect:
    t: float
    p: Vec
    n: Vec
    hit: bool


def ray_sphere_intersect(isect: Isect, ray: Ray, sphere: Sphere) -> None:
    rs = ray.org - sphere.center
    b = rs.dot(ray.dir)
    c = rs.dot(rs) - sphere.radius * sphere.radius
    d = b * b - c
    if d > 0.0:
        t = -b - math.sqrt(d)
        if 0.0 < t < isect.t:
            isect.t = t
            isect.hit = True
            isect.p = ray.org + ray.dir.scale(t)
            isect.n = (isect.p - sphere.center).normalized()


def ray_plane_intersect(isect: Isect, ray: Ray, plane: Plane) -> None:
    d = -plane.p.dot(plane.n)
    v = ray.dir.dot(plane.n)
    if abs(v) < 1.0e-17:
        return
    t = -(ray.org.dot(plane.n) + d) / v
    if 0.0 < t < isect.t:
        isect.t = t
        isect.hit = True
        isect.p = ray.org + ray.dir.scale(t)
        isect.n = plane.n


def ortho_basis(n: Vec) -> tuple[Vec, Vec]:
    if -0.6 < n.x < 0.6:
        v = Vec(1.0, 0.0, 0.0)
    elif -0.6 < n.y < 0.6:
        v = Vec(0.0, 1.0, 0.0)
    elif -0.6 < n.z < 0.6:
        v = Vec(0.0, 0.0, 1.0)
    else:
        v = Vec(1.0, 0.0, 0.0)
    b0 = v.cross(n).normalized()
    b1 = n.cross(b0).normalized()
    return b0, b1


def trace(isect: Isect, ray: Ray, spheres: list[Sphere], plane: Plane) -> None:
    isect.t = 1.0e17
    isect.hit = False
    for s in spheres:
        ray_sphere_intersect(isect, ray, s)
    ray_plane_intersect(isect, ray, plane)


def ambient_occlusion(isect: Isect, occ: Isect, spheres: list[Sphere], plane: Plane) -> float:
    p = isect.p + isect.n.scale(0.0001)
    b0, b1 = ortho_basis(isect.n)
    b2 = isect.n
    occlusion = 0.0
    for _ in range(NAO_SAMPLES * NAO_SAMPLES):
        theta = math.sqrt(random.random())
        phi = 2.0 * math.pi * random.random()
        x = math.cos(phi) * theta
        y = math.sin(phi) * theta
        z = math.sqrt(1.0 - theta * theta)
        dir = Vec(x * b0.x + y * b1.x + z * b2.x,
                  x * b0.y + y * b1.y + z * b2.y,
                  x * b0.z + y * b1.z + z * b2.z)
        trace(occ, Ray(p, dir), spheres, plane)
        if occ.hit:
            occlusion += 1.0
    return (NAO_SAMPLES * NAO_SAMPLES - occlusion) / (NAO_SAMPLES * NAO_SAMPLES)


def clamp(f: float) -> int:
    i = int(f * 255.5)
    if i < 0:
        i = 0
    if i > 255:
        i = 255
    return i


def render(w: int, h: int, nsub: int, spheres: list[Sphere], plane: Plane) -> list[int]:
    img: list[int] = []
    origin = Vec(0.0, 0.0, 0.0)
    isect = Isect(0.0, origin, origin, False)
    occ = Isect(0.0, origin, origin, False)
    for y in range(h):
        for x in range(w):
            col = 0.0
            for v in range(nsub):
                for u in range(nsub):
                    px = (x + u / nsub - w / 2.0) / (w / 2.0)
                    py = -(y + v / nsub - h / 2.0) / (h / 2.0)
                    trace(isect, Ray(origin, Vec(px, py, -1.0).normalized()), spheres, plane)
                    if isect.hit:
                        col += ambient_occlusion(isect, occ, spheres, plane)
            img.append(clamp(col / (nsub * nsub)))
    return img


def main() -> None:
    size = int(sys.argv[1]) if len(sys.argv) > 1 else 32
    nsub = int(sys.argv[2]) if len(sys.argv) > 2 else 2
    spheres = [Sphere(Vec(-2.0, 0.0, -3.5), 0.5),
               Sphere(Vec(-0.5, 0.0, -3.0), 0.5),
               Sphere(Vec(1.0, 0.0, -2.2), 0.5)]
    plane = Plane(Vec(0.0, -0.5, 0.0), Vec(0.0, 1.0, 0.0))
    random.seed(0)
    start = time.perf_counter()
    img = render(size, size, nsub, spheres, plane)
    elapsed = time.perf_counter() - start
    total = 0
    weighted = 0
    for i in range(len(img)):
        total += img[i]
        weighted += (i + 1) * img[i]
    print(f"aobench {size}x{size}, {nsub}x{nsub} subsamples")
    print(total, weighted)
    print(img[0], img[len(img) // 2], img[len(img) - 1])
    print(f"render: {elapsed:.4f} s", file=sys.stderr)


if __name__ == "__main__":
    main()
