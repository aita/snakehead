# SPDX-License-Identifier: MIT
"""The scene: some ten thousand objects, each a Python object that moves itself every frame.

A sea of columns rises and falls in waves round a machine of turning rings; crystals stream about
it, spheres circle, and hundreds of small lamps drift over the columns.
"""

import math
import random
from typing import Final

from gpu import Floats
from mesh import Mesh, box, ground, prism, shard, sphere, torus
from vecmath import NO_ROTATION, UP, Vec3, rotation

# the meshes, in the order the scene's list keeps its objects
COLUMN: Final = 0
SHARD: Final = 1
BALL: Final = 2
LAMP: Final = 3
RING: Final = 4
BLOCK: Final = 5
GROUND: Final = 6

FLOATS_PER_TRANSFORM: Final = 8
FLOATS_PER_MATERIAL: Final = 12
FLOATS_PER_LIGHT: Final = 8

TILES: Final = 1.0  # Material.pattern
CREST: Final = 2.0


class Material:
    def __init__(self, albedo: Vec3, metallic: float, roughness: float) -> None:
        self.albedo = albedo
        self.metallic = metallic
        self.roughness = roughness
        self.emissive = Vec3(0.0, 0.0, 0.0)
        self.pattern = 0.0
        self.height = 0.0  # where a CREST begins to glow


class Thing:
    """An object of the scene: a mesh, its material, where it is and how it is turned."""

    def __init__(self, mesh: int, material: Material, position: Vec3) -> None:
        self.mesh = mesh
        self.material = material
        self.position = position
        self.rotation = NO_ROTATION
        self.scale = 1.0

    def update(self, t: float) -> None:
        """Moves it to where it is at t seconds."""


class Column(Thing):
    """One column of the sea: the sum of a ring wave and two that cross it."""

    def __init__(self, material: Material, x: float, z: float) -> None:
        super().__init__(COLUMN, material, Vec3(x, 0.0, z))
        self.away = math.hypot(x, z)
        self.calm = min(1.0, max(0.0, (self.away - 6.0) / 9.0))  # still beside the machine
        self.phase_a = x * 0.21 + z * 0.13
        self.phase_b = z * 0.27 - x * 0.09

    def update(self, t: float) -> None:
        ring = math.sin(self.away * 0.45 - t * 1.6)
        cross = math.sin(self.phase_a + t * 0.7) + math.sin(self.phase_b - t * 0.9)
        p = self.position
        self.position = Vec3(p.x, self.calm * (0.75 * ring + 0.45 * cross), p.z)


class Crystal(Thing):
    """One crystal of the stream: it runs round the machine and winds about the stream's middle,
    its tip ahead."""

    def __init__(self, material: Material, radius: float, start: float, wind: float) -> None:
        super().__init__(SHARD, material, Vec3(0.0, 0.0, 0.0))
        self.radius = radius  # from the stream's middle
        self.start = start
        self.wind = wind
        self.speed = 0.16 + 0.05 * random.random()
        self.roll = 1.0 + 3.0 * random.random()
        self.scale = 0.5 + 0.8 * random.random()

    def at(self, turn: float, wind: float) -> Vec3:
        away = 17.0 + 4.0 * math.sin(turn * 2.0 + 0.6) + self.radius * math.cos(wind)
        height = 8.5 + 3.0 * math.sin(turn * 3.0) + self.radius * 0.7 * math.sin(wind)
        return Vec3(math.cos(turn) * away, height, math.sin(turn) * away)

    def update(self, t: float) -> None:
        turn = self.start + t * self.speed
        wind = self.wind + t * 0.5
        self.position = self.at(turn, wind)
        ahead = self.at(turn + 0.02, wind + 0.02 * 0.5 / self.speed) - self.position
        yaw = math.atan2(-ahead.x, -ahead.z)
        pitch = math.atan2(ahead.y, math.sqrt(ahead.x * ahead.x + ahead.z * ahead.z))
        self.rotation = (
            rotation(UP, yaw)
            * rotation(Vec3(1.0, 0.0, 0.0), pitch)
            * rotation(Vec3(0.0, 0.0, 1.0), t * self.roll)
        )


class Ball(Thing):
    """A sphere on one of the arms of a spiral."""

    def __init__(self, material: Material, away: float, start: float, scale: float) -> None:
        super().__init__(BALL, material, Vec3(0.0, 0.0, 0.0))
        self.away = away
        self.start = start
        self.scale = scale

    def update(self, t: float) -> None:
        turn = self.start + t * 1.4 / math.sqrt(self.away)
        height = 3.6 + 0.8 * math.sin(self.start * 5.0 + t * 1.1)
        self.position = Vec3(math.cos(turn) * self.away, height, math.sin(turn) * self.away)


class Lamp(Thing):
    """A small glowing sphere that lights what is within its reach."""

    def __init__(self, color: Vec3, home: Vec3, size: float, power: float, reach: float) -> None:
        material = Material(Vec3(0.0, 0.0, 0.0), 0.0, 1.0)
        material.emissive = color * (power / (size * 22.0))
        super().__init__(LAMP, material, home)
        self.color = color * power
        self.home = home
        self.reach = reach
        self.scale = size
        self.phase = random.random() * 2.0 * math.pi
        self.drift = 0.0 if home.x == 0.0 else 2.5

    def update(self, t: float) -> None:
        h, a = self.home, t * 0.4 + self.phase
        self.position = Vec3(
            h.x + self.drift * math.sin(a),
            h.y + 0.2 * self.drift * math.sin(a * 2.3),
            h.z + self.drift * math.cos(a * 0.8),
        )


class Ring(Thing):
    """One ring of the machine: each turns about an axis of its own."""

    def __init__(self, material: Material, scale: float, tilt: float, speed: float) -> None:
        super().__init__(RING, material, Vec3(0.0, 7.5, 0.0))
        self.scale = scale
        self.tilt = tilt
        self.speed = speed

    def update(self, t: float) -> None:
        spin = rotation(UP, t * self.speed)
        self.rotation = spin * rotation(Vec3(1.0, 0.0, 0.0), self.tilt + t * self.speed * 0.7)


def pick(low: float, high: float) -> float:
    return low + (high - low) * random.random()


def palette(k: float) -> Vec3:
    """The lamps' colours: teal, blue, violet, rose and amber, as k goes from 0 to 1."""
    stops = [
        Vec3(0.05, 0.9, 0.75),
        Vec3(0.1, 0.35, 1.0),
        Vec3(0.55, 0.15, 1.0),
        Vec3(1.0, 0.15, 0.4),
        Vec3(1.0, 0.5, 0.1),
    ]
    at = min(max(k, 0.0), 0.999) * (len(stops) - 1)
    i = int(at)
    return stops[i] * (1.0 - (at - i)) + stops[i + 1] * (at - i)


class Scene:
    def __init__(self, objects: int, lamps: int) -> None:
        random.seed(7)
        self.meshes: list[Mesh] = [
            prism(6, 0.56, 1.5, -1.5, 0.05),
            shard(0.55, 0.13),
            sphere(32, 16),
            sphere(12, 8),
            torus(1.0, 0.075, 0.035, 96, 12),
            box(Vec3(0.8, 1.7, 0.55), 0.02),
            ground(500.0),
        ]
        self.things: list[Thing] = []
        self.lamps: list[Lamp] = []
        # each mesh's objects stand together, so each is one draw: where each mesh's begin
        self.first: list[int] = [0]
        crystals = objects * 3 // 10
        balls = objects // 50
        self.add_columns(objects - crystals - balls - lamps - 47)
        self.add_crystals(crystals)
        self.add_balls(balls)
        self.add_lamps(lamps)
        self.add_machine()
        self.add_surroundings()
        for mesh in range(len(self.meshes)):
            n = 0
            for thing in self.things:
                if thing.mesh == mesh:
                    n += 1
            self.first.append(self.first[mesh] + n)

    def add_columns(self, count: int) -> None:
        """Columns on a honeycomb, from the machine outwards."""
        step = 1.0
        places: list[tuple[float, float, float]] = []
        side = int(math.sqrt(count)) + 12
        for row in range(-side, side + 1):
            for i in range(-side, side + 1):
                x = (i + 0.5 * (row % 2)) * step
                z = row * step * math.sqrt(0.75)
                away = math.hypot(x, z)
                places.append((away, x, z))
        places.sort()
        for away, x, z in places[:count]:
            shade = pick(0.7, 1.0)
            material = Material(Vec3(0.30, 0.31, 0.34) * shade, 0.9, pick(0.22, 0.42))
            if random.random() < 0.12:
                material = Material(Vec3(0.85, 0.55, 0.28) * shade, 1.0, pick(0.15, 0.3))
            material.emissive = palette(0.5 + 0.5 * math.sin(x * 0.09 + z * 0.05)) * 0.9
            material.pattern = CREST
            material.height = 2.55
            self.things.append(Column(material, x, z))

    def add_crystals(self, count: int) -> None:
        for _ in range(count):
            warm = random.random()
            color = Vec3(0.95, 0.75 + 0.2 * warm, 0.5 + 0.45 * warm)
            material = Material(color, 1.0, pick(0.12, 0.35))
            radius = 3.2 * math.sqrt(random.random())
            turn, wind = pick(0.0, 2.0 * math.pi), pick(0.0, 2.0 * math.pi)
            self.things.append(Crystal(material, radius, turn, wind))

    def add_balls(self, count: int) -> None:
        for i in range(count):
            k = i / count
            metal = 1.0 if i % 2 == 0 else 0.0
            color = Vec3(0.9, 0.9, 0.92) if i % 2 == 0 else palette(k) * 0.8 + Vec3(0.1, 0.1, 0.1)
            material = Material(color, metal, 0.05 + 0.7 * ((i * 7) % 10) / 10.0)
            arm = i % 4 * math.pi / 2.0
            self.things.append(Ball(material, 8.0 + 26.0 * k, arm + k * 4.0, pick(0.35, 0.75)))

    def add_lamps(self, count: int) -> None:
        for i in range(count):
            away = 6.0 + 38.0 * math.sqrt((i + 0.5) / count)
            turn = i * 2.399963  # the golden angle spreads them evenly
            home = Vec3(math.cos(turn) * away, pick(2.4, 4.0), math.sin(turn) * away)
            color = palette(0.5 + 0.5 * math.sin(turn + away * 0.1))
            self.add_lamp(Lamp(color, home, pick(0.07, 0.13), pick(3.0, 8.0), 6.5))
        # the heart of the machine
        self.add_lamp(Lamp(Vec3(1.0, 0.55, 0.2), Vec3(0.0, 7.5, 0.0), 0.9, 160.0, 34.0))

    def add_lamp(self, lamp: Lamp) -> None:
        self.lamps.append(lamp)
        self.things.append(lamp)

    def add_machine(self) -> None:
        for i in range(6):
            bronze = Vec3(0.95, 0.62, 0.36) if i % 2 == 0 else Vec3(0.75, 0.78, 0.82)
            material = Material(bronze, 1.0, 0.16 + 0.03 * i)
            self.things.append(Ring(material, 1.7 + 0.5 * i, i * 0.6, 0.9 - 0.27 * i))

    def add_surroundings(self) -> None:
        def block(material: Material, x: float, y: float, z: float, size: float) -> None:
            thing = Thing(BLOCK, material, Vec3(x, y, z))
            thing.scale = size
            thing.rotation = rotation(UP, pick(0.0, 1.5))
            self.things.append(thing)

        for i in range(40):  # a broken wall of great blocks far out
            # (none stands before the low sun: renderer.py's set_sun)
            turn = 4.65 + (i + pick(-0.3, 0.3)) / 40.0 * 5.0
            away = pick(60.0, 95.0)
            size = pick(3.0, 9.0)
            material = Material(Vec3(0.32, 0.3, 0.29) * pick(0.6, 1.0), 0.0, pick(0.5, 0.8))
            block(
                material,
                math.cos(turn) * away,
                size * pick(0.6, 1.5) - 1.0,
                math.sin(turn) * away,
                size,
            )
        floor = Material(Vec3(0.09, 0.09, 0.1), 0.0, 0.12)
        floor.pattern = TILES
        self.things.append(Thing(GROUND, floor, Vec3(0.0, -1.0, 0.0)))

    def update(self, t: float) -> None:
        for thing in self.things:
            thing.update(t)

    # --- what the shaders read, written straight into memory the GPU copies from

    def write_transforms(self, out: Floats) -> None:
        things = self.things
        for i in range(len(things)):
            thing = things[i]
            p, r = thing.position, thing.rotation
            k = i * FLOATS_PER_TRANSFORM
            out[k] = p.x
            out[k + 1] = p.y
            out[k + 2] = p.z
            out[k + 3] = thing.scale
            out[k + 4] = r.x
            out[k + 5] = r.y
            out[k + 6] = r.z
            out[k + 7] = r.w

    def write_materials(self, out: Floats) -> None:
        for i, thing in enumerate(self.things):
            m = thing.material
            k = i * FLOATS_PER_MATERIAL
            row = [
                m.albedo.x, m.albedo.y, m.albedo.z, m.metallic,
                m.emissive.x, m.emissive.y, m.emissive.z, m.roughness,
                m.pattern, m.height, 0.0, 0.0,
            ]  # fmt: skip
            for j, x in enumerate(row):
                out[k + j] = x

    def write_lights(self, out: Floats) -> None:
        for i, lamp in enumerate(self.lamps):
            p, c = lamp.position, lamp.color
            k = i * FLOATS_PER_LIGHT
            out[k] = p.x
            out[k + 1] = p.y
            out[k + 2] = p.z
            out[k + 3] = lamp.reach
            out[k + 4] = c.x
            out[k + 5] = c.y
            out[k + 6] = c.z
            out[k + 7] = lamp.scale
