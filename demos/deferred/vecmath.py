# SPDX-License-Identifier: MIT
"""Vectors, quaternions and 4x4 matrices.

They are frozen dataclasses of floats: Snakehead keeps such a value where it stands (a local, a
field), so the arithmetic of a frame allocates nothing. Under CPython they are objects.

The world is right-handed with y up; a view looks along its -z. Matrices are column vectors, as
GLSL reads them.
"""

import math
from dataclasses import dataclass


@dataclass(frozen=True)
class Vec3:
    x: float
    y: float
    z: float

    def __add__(self, o: "Vec3") -> "Vec3":
        return Vec3(self.x + o.x, self.y + o.y, self.z + o.z)

    def __sub__(self, o: "Vec3") -> "Vec3":
        return Vec3(self.x - o.x, self.y - o.y, self.z - o.z)

    def __mul__(self, k: float) -> "Vec3":
        return Vec3(self.x * k, self.y * k, self.z * k)

    def dot(self, o: "Vec3") -> float:
        return self.x * o.x + self.y * o.y + self.z * o.z

    def cross(self, o: "Vec3") -> "Vec3":
        return Vec3(
            self.y * o.z - self.z * o.y,
            self.z * o.x - self.x * o.z,
            self.x * o.y - self.y * o.x,
        )

    def length(self) -> float:
        return math.sqrt(self.dot(self))

    def normalized(self) -> "Vec3":
        n = self.length()
        return self * (1.0 / n) if n > 0.0 else self


@dataclass(frozen=True)
class Quat:
    x: float
    y: float
    z: float
    w: float

    def __mul__(self, o: "Quat") -> "Quat":
        """The rotation o, then this one."""
        return Quat(
            self.w * o.x + self.x * o.w + self.y * o.z - self.z * o.y,
            self.w * o.y - self.x * o.z + self.y * o.w + self.z * o.x,
            self.w * o.z + self.x * o.y - self.y * o.x + self.z * o.w,
            self.w * o.w - self.x * o.x - self.y * o.y - self.z * o.z,
        )


def rotation(axis: Vec3, angle: float) -> Quat:
    """The turn by angle (radians) about axis, a unit vector."""
    s = math.sin(angle * 0.5)
    return Quat(axis.x * s, axis.y * s, axis.z * s, math.cos(angle * 0.5))


NO_ROTATION = Quat(0.0, 0.0, 0.0, 1.0)
UP = Vec3(0.0, 1.0, 0.0)


@dataclass(frozen=True)
class Vec4:
    x: float
    y: float
    z: float
    w: float


@dataclass(frozen=True)
class Mat4:
    a: Vec4
    b: Vec4
    c: Vec4
    d: Vec4

    @staticmethod
    def identity() -> "Mat4":
        return Mat4(
            Vec4(1.0, 0.0, 0.0, 0.0),
            Vec4(0.0, 1.0, 0.0, 0.0),
            Vec4(0.0, 0.0, 1.0, 0.0),
            Vec4(0.0, 0.0, 0.0, 1.0),
        )

    def apply(self, v: Vec4) -> Vec4:
        a, b, c, d = self.a, self.b, self.c, self.d
        return Vec4(
            a.x * v.x + b.x * v.y + c.x * v.z + d.x * v.w,
            a.y * v.x + b.y * v.y + c.y * v.z + d.y * v.w,
            a.z * v.x + b.z * v.y + c.z * v.z + d.z * v.w,
            a.w * v.x + b.w * v.y + c.w * v.z + d.w * v.w,
        )

    def __mul__(self, o: "Mat4") -> "Mat4":
        return Mat4(self.apply(o.a), self.apply(o.b), self.apply(o.c), self.apply(o.d))


@dataclass(frozen=True)
class Basis:
    """Three axes at right angles: what a camera or a light looks along."""

    right: Vec3
    up: Vec3
    forward: Vec3


def looking(forward: Vec3) -> Basis:
    """The axes of a view along forward (not straight up or down) that keeps y up."""
    f = forward.normalized()
    r = f.cross(UP).normalized()
    return Basis(r, r.cross(f), f)


def view_matrix(eye: Vec3, basis: Basis) -> Mat4:
    r, u, f = basis.right, basis.up, basis.forward
    return Mat4(
        Vec4(r.x, u.x, -f.x, 0.0),
        Vec4(r.y, u.y, -f.y, 0.0),
        Vec4(r.z, u.z, -f.z, 0.0),
        Vec4(-r.dot(eye), -u.dot(eye), f.dot(eye), 1.0),
    )


def inverse_view(eye: Vec3, basis: Basis) -> Mat4:
    r, u, f = basis.right, basis.up, basis.forward
    return Mat4(
        Vec4(r.x, r.y, r.z, 0.0),
        Vec4(u.x, u.y, u.z, 0.0),
        Vec4(-f.x, -f.y, -f.z, 0.0),
        Vec4(eye.x, eye.y, eye.z, 1.0),
    )


def perspective(
    scale_x: float, scale_y: float, near: float, jitter_x: float, jitter_y: float
) -> Mat4:
    """A projection without a far plane and with the depth reversed: 1 at near, 0 infinitely
    far, which spreads a float depth buffer's precision evenly. The jitter is in clip units."""
    return Mat4(
        Vec4(scale_x, 0.0, 0.0, 0.0),
        Vec4(0.0, scale_y, 0.0, 0.0),
        Vec4(-jitter_x, -jitter_y, 0.0, -1.0),
        Vec4(0.0, 0.0, near, 0.0),
    )
