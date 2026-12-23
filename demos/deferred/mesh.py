# SPDX-License-Identifier: MIT
"""Meshes made by code: a position and a normal for each vertex, and triangles."""

import math
from typing import Final

from vecmath import Vec3

FLOATS_PER_VERTEX: Final = 6


class Mesh:
    def __init__(self) -> None:
        self.vertices: list[float] = []  # x y z, then the normal's x y z
        self.indices: list[int] = []
        self.radius = 0.0  # of the sphere about the origin that holds every vertex

    def vertex(self, p: Vec3, n: Vec3) -> int:
        self.vertices.extend([p.x, p.y, p.z, n.x, n.y, n.z])
        self.radius = max(self.radius, p.length())
        return len(self.vertices) // FLOATS_PER_VERTEX - 1

    def face(self, corners: list[Vec3]) -> None:
        """A flat convex polygon, its corners counter-clockwise seen from outside."""
        n = (corners[1] - corners[0]).cross(corners[2] - corners[0]).normalized()
        first = self.vertex(corners[0], n)
        for p in corners[1:]:
            self.vertex(p, n)
        for i in range(1, len(corners) - 1):
            self.indices.extend([first, first + i, first + i + 1])

    def grid(self, first: int, columns: int, rows: int) -> None:
        """The quads between (columns + 1) x (rows + 1) vertices numbered from first, by rows."""
        w = columns + 1
        for r in range(rows):
            for c in range(columns):
                k = first + r * w + c
                self.indices.extend([k, k + 1, k + w, k + 1, k + w + 1, k + w])


def prism(sides: int, radius: float, top: float, bottom: float, bevel: float) -> Mesh:
    """An upright prism whose upper edge is cut by a bevel; it is open below."""
    m = Mesh()
    rim: list[Vec3] = []
    lid: list[Vec3] = []
    foot: list[Vec3] = []
    for i in range(sides):
        a = -2.0 * math.pi * (i + 0.5) / sides  # (counter-clockwise from above)
        x, z = math.cos(a), math.sin(a)
        rim.append(Vec3(x * radius, top - bevel, z * radius))
        lid.append(Vec3(x * (radius - bevel), top, z * (radius - bevel)))
        foot.append(Vec3(x * radius, bottom, z * radius))
    m.face(lid)
    for i in range(sides):
        j = (i + 1) % sides
        m.face([rim[i], rim[j], lid[j], lid[i]])
        m.face([foot[i], foot[j], rim[j], rim[i]])
    return m


def box(half: Vec3, bevel: float) -> Mesh:
    """A box with cut edges and corners: each corner of the plain box becomes three points."""
    m = Mesh()
    h, b = half, bevel

    def at(axis: int, u: float, v: float, side: float) -> Vec3:
        """The point of the face across axis at (u, v), each -1 or 1."""
        if axis == 0:
            return Vec3(side * h.x, u * (h.y - b), v * (h.z - b))
        if axis == 1:
            return Vec3(v * (h.x - b), side * h.y, u * (h.z - b))
        return Vec3(u * (h.x - b), v * (h.y - b), side * h.z)

    def corner(axis: int, s: list[float]) -> Vec3:
        return at(axis, s[(axis + 1) % 3], s[(axis + 2) % 3], s[axis])

    def add(points: list[Vec3]) -> None:
        n = (points[1] - points[0]).cross(points[2] - points[0])
        middle = points[0] + points[1] + points[2]
        m.face(points if n.dot(middle) > 0.0 else points[::-1])

    signs = [-1.0, 1.0]
    for axis in range(3):
        for side in signs:
            add([at(axis, -1.0, -1.0, side), at(axis, 1.0, -1.0, side),
                 at(axis, 1.0, 1.0, side), at(axis, -1.0, 1.0, side)])  # fmt: skip
        for p in signs:
            for q in signs:  # the edge along axis
                ends = [[0.0, 0.0, 0.0], [0.0, 0.0, 0.0]]
                for e in range(2):
                    ends[e][axis] = signs[e]
                    ends[e][(axis + 1) % 3] = p
                    ends[e][(axis + 2) % 3] = q
                i, j = (axis + 1) % 3, (axis + 2) % 3
                add([corner(i, ends[0]), corner(i, ends[1]),
                     corner(j, ends[1]), corner(j, ends[0])])  # fmt: skip
    for sx in signs:
        for sy in signs:
            for sz in signs:
                s = [sx, sy, sz]
                add([corner(0, s), corner(1, s), corner(2, s)])
    return m


def sphere(columns: int, rows: int) -> Mesh:
    """The unit sphere."""
    m = Mesh()
    for r in range(rows + 1):
        polar = math.pi * r / rows
        for c in range(columns + 1):
            turn = -2.0 * math.pi * c / columns
            n = Vec3(
                math.sin(polar) * math.cos(turn), -math.cos(polar), math.sin(polar) * math.sin(turn)
            )
            m.vertex(n, n)
    m.grid(0, columns, rows)
    return m


def torus(radius: float, tube_y: float, tube_r: float, columns: int, rows: int) -> Mesh:
    """A ring about the y axis whose section is an ellipse: tube_y tall, tube_r across."""
    m = Mesh()
    for r in range(rows + 1):
        s = 2.0 * math.pi * r / rows
        for c in range(columns + 1):
            turn = -2.0 * math.pi * c / columns
            out = Vec3(math.cos(turn), 0.0, math.sin(turn))
            p = out * (radius + tube_r * math.cos(s)) + Vec3(0.0, tube_y * math.sin(s), 0.0)
            n = out * (math.cos(s) / tube_r) + Vec3(0.0, math.sin(s) / tube_y, 0.0)
            m.vertex(p, n.normalized())
    m.grid(0, columns, rows)
    return m


def shard(length: float, width: float) -> Mesh:
    """A long thin crystal: two pyramids on one square, the one in front longer."""
    m = Mesh()
    tip = Vec3(0.0, 0.0, -length)
    tail = Vec3(0.0, 0.0, length * 0.45)
    ring = [
        Vec3(width, 0.0, 0.0),
        Vec3(0.0, width * 0.5, 0.0),
        Vec3(-width, 0.0, 0.0),
        Vec3(0.0, -width * 0.5, 0.0),
    ]
    for i in range(4):
        a, b = ring[i], ring[(i + 1) % 4]
        m.face([a, b, tail])
        m.face([b, a, tip])
    return m


def ground(half: float) -> Mesh:
    m = Mesh()
    m.face([Vec3(-half, 0.0, half), Vec3(half, 0.0, half),
            Vec3(half, 0.0, -half), Vec3(-half, 0.0, -half)])  # fmt: skip
    return m
